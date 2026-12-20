class_name GameLogic
extends RefCounted

# Primitive rules functions. Every function:
#   - Takes GameState (mutated in place) plus action-specific args
#   - Returns Array[GameEvent] describing exactly what changed
#   - Never touches Godot nodes, autoloads, or the event bus
#   - Calls other primitives and folds their events in with append_array
#
# The caller (stack resolver) is responsible for emitting the returned events.
# See CLAUDE.md — architecture invariants.


# ── create_token ───────────────────────────────────────────────────────────────
# Register a brand-new token CardInstance and return its instance_id (or "" if
# the def is unknown / isn't a token). The instance starts in NO zone — the
# caller puts it into play (StackResolver._put_token_into_play), which is what
# fires its enter-play triggers and uniqueness checks.
#
# The token has no deck of origin, so `owner` is set to the player whose effect
# created it: party, graveyard-side and control-change logic all key off owner
# and controller, and a later control change (Infernal) moves it without
# changing owner, exactly like any other card.
static func create_token(state: GameState, controller: String,
		token_def_id: String, db) -> String:
	if not db:
		return ""
	var def := db.get_def(token_def_id) as CardDef
	if not def or not def.is_token:
		push_warning("create_token: '%s' is not a known token def" % token_def_id)
		return ""
	state.token_counter += 1
	var inst_id := "%s_token_%d" % [controller, state.token_counter]
	var inst := CardInstance.create(inst_id, token_def_id, controller, "")
	inst.is_token       = true
	inst.created_on_turn = state.turn_number
	state.cards[inst_id] = inst
	return inst_id


# ── move_card ──────────────────────────────────────────────────────────────────
# Move a card from one zone to another. All zone changes go through here —
# never mutate zone.card_ids or card.zone_id directly elsewhere.
#
# Handles attachment bookkeeping: if the card is currently an attachment,
# removes it from its host's attachments list. If it's moving TO "attached",
# the caller is responsible for setting card.attached_to and adding the
# instance_id to the new host's attachments list before calling this.
# (Attachment setup is intentionally kept in the caller so move_card stays
# a generic primitive with no knowledge of attachment semantics.)
#
# Also handles graveyard entry: cards entering the graveyard are readied
# (damage tokens removed, exhausted state cleared) per WoW TCG rules.
static func move_card(state: GameState, card_id: String, to_zone_id: String) -> Array[GameEvent]:
	var card := state.get_card(card_id)
	if not card:
		return []

	var events: Array[GameEvent] = []
	var from_zone_id := card.zone_id

	# A token that leaves play ceases to exist — it never reaches a graveyard, a
	# hand or a deck, whatever sent it there (destroyed, bounced by Withdraw,
	# discarded). Redirecting here rather than at each removal effect means the
	# rule holds by construction for every present and future one.
	#
	# This is purely a change of DESTINATION: a destroy still emits
	# card_destroyed before calling move_card, so "when [this] is destroyed" and
	# "when an ally is destroyed" triggers fire on tokens exactly as on real
	# cards (see GameLogic.destroy_card / StackResolver._destroy_card_trigger).
	#
	# The instance stays in state.cards rather than being deleted — the RFG zone
	# is the void here (nothing in the engine reads it as a resource), and
	# keeping it means the renderer can animate it away and no stale instance_id
	# reference can crash a lookup.
	if card.is_token:
		var was_in_play := state.is_in_play(card_id)
		var dest_zone := state.zones.get(to_zone_id) as Zone
		var goes_to_play: bool = dest_zone != null \
			and dest_zone.zone_type in GameState.PLAY_ZONE_TYPES
		if was_in_play and not goes_to_play:
			to_zone_id = card.owner + "_rfg"

	# Forbidden Knowledge's rfg_by link ties a removed card to the copy that
	# removed it. A card LEAVING the RFG zone (the replaced draw putting it into a
	# hand) is no longer one of that copy's removed cards, so it drops the link on
	# the way out.
	if card.rfg_by != "":
		var leaving := state.zones.get(from_zone_id) as Zone
		var arriving := state.zones.get(to_zone_id) as Zone
		if leaving != null and leaving.zone_type == "rfg" \
				and (arriving == null or arriving.zone_type != "rfg"):
			card.rfg_by = ""

	# If leaving an attachment relationship, clean up the host's list.
	if card.attached_to != "" and to_zone_id != "attached":
		var host := state.get_card(card.attached_to)
		if host:
			host.attachments.erase(card_id)
		card.attached_to = ""

	# Remove from source zone.
	var from_zone := state.zones.get(from_zone_id) as Zone
	if from_zone:
		from_zone.card_ids.erase(card_id)

	# Add to destination zone.
	var to_zone := state.zones.get(to_zone_id) as Zone
	if to_zone:
		to_zone.card_ids.append(card_id)
	card.zone_id = to_zone_id

	events.append(GameEvent.card_moved(card_id, from_zone_id, to_zone_id))

	# Rule 400.5 / 410.6c: a host leaving play takes its attachments with it —
	# each attachment is destroyed by the game (moves within play, e.g. a
	# control change to the other ally_row, keep attachments attached).
	if not card.attachments.is_empty():
		var new_zone := state.zones.get(to_zone_id) as Zone
		if new_zone == null or not (new_zone.zone_type in GameState.PLAY_ZONE_TYPES):
			for att_id in card.attachments.duplicate():
				var att := state.get_card(att_id)
				if att:
					_record_ally_destroyed(state, att_id)
					events.append(GameEvent.card_destroyed(att_id, card_id))
					events.append_array(move_card(state, att_id, att.owner + "_graveyard"))
			card.attachments.clear()

	# Cards leaving play (rule 400.6a — to a graveyard, a hand via Withdraw, the
	# deck, or RFG): all continuous effects end, so the card is reset to a fresh
	# state and starts clean if it ever re-enters play. This clears exhaustion,
	# damage, buffs (including "this turn" buffs that would otherwise linger —
	# e.g. an attack buff that survives a Finkle Einhorn recursion), granted
	# keywords, counters, and per-turn/summon flags.
	# No hp_changed event here — deal_damage already emitted it before calling
	# move_card, and the card is leaving play so no renderer update is needed.
	var dest_zone := state.zones.get(to_zone_id) as Zone
	var src_zone  := state.zones.get(from_zone_id) as Zone
	if dest_zone and not (dest_zone.zone_type in GameState.PLAY_ZONE_TYPES) \
			and src_zone and src_zone.zone_type in GameState.PLAY_ZONE_TYPES:
		if card.is_exhausted:
			card.is_exhausted = false
			events.append(GameEvent.card_readied(card_id))
		card.damage_taken = 0
		card.active_buffs.clear()
		card.granted_keywords.clear()
		card.counters.clear()
		card.chosen_x = 0
		card.just_summoned = false
		card.used_this_turn = false
		# Control is a property of cards IN PLAY (401.1/401.3 both scope it that
		# way) — text about cards in any other zone refers to their OWNERS
		# (401.2). So a card that leaves play stops being controlled by whoever
		# took it and belongs to its owner again, wherever it lands.
		#
		# The borrowed-control sweep below already did this for a Nyn'jah /
		# Helwen LINK, but a PERMANENT control change (Staff of Dominance) sets
		# no link — so a stolen ally bounced back to its owner's hand kept the
		# thief as its controller and its owner could no longer play it. One
		# reset here covers every route out of play and every future steal.
		if card.controller != card.owner:
			var old_ctrl := card.controller
			card.controller = card.owner
			events.append(GameEvent.control_changed(card_id, old_ctrl, card.owner))

	# Nyn'jah: "You control that equipment while Nyn'jah remains in your party."
	# Borrowed control is conditional, so the link is re-checked after every zone
	# move — the same place the 400.5 attachment sweep lives, and for the same
	# reason: it makes the rule hold by construction for every present and future
	# way a card can leave play or change controller (destroyed, bounced, exiled,
	# taken over by Infernal), instead of one hook per removal effect.
	events.append_array(_check_borrowed_control(state, card))

	# Uniqueness re-check queue (414.3 / 414.3a / 414.3b). A card that has just
	# arrived in a play ROW may put its controller over a slot's capacity, over
	# pet capacity, or onto a second same-named Unique card — and it makes no
	# difference how it got there, which is why the queue is fed here rather than
	# at each effect that puts cards into play. Only the two rows where those
	# rules apply are queued (414.1); the resource row and the attached zone can
	# never violate any of them. The checks themselves need a database, which a
	# primitive has none of, so this records WHAT to look at and
	# StackResolver.drain_uniqueness_checks does the looking.
	if to_zone_id != from_zone_id \
			and (to_zone_id.ends_with("_ally_row") or to_zone_id.ends_with("_hero_row")) \
			and card_id not in state.pending_uniqueness_ids:
		state.pending_uniqueness_ids.append(card_id)

	return events


# ESTABLISH a borrowed-control link (rule 401.3) — the one place a card is
# recorded as HELD by a thief, the mirror of _check_borrowed_control below,
# which is the one place a link is broken. Every steal goes through here
# (Nyn'jah's equipment, Helwen's ally, Mind Control's host), so the invariant
# that makes the whole family work is enforced in one spot rather than at each
# effect:
#
#   A card has AT MOST ONE claimant, and `stolen_by` and the holder's
#   `stolen_ids` always agree.
#
# That matters as soon as a card can be stolen from a THIEF — P1's Nyn'jah takes
# P2's weapon, P2's own Nyn'jah takes it straight back — because the second steal
# must RELEASE the first thief's claim. Without that release both thieves believe
# they hold it, and the first one to leave play then walks the stale entry and
# severs the *live* link (it has no way to tell whose claim it is looking at).
# The claim is released here rather than at the reversion end because only the
# new steal knows the old one is over: the card never moved out of play, so
# nothing else fires. Chains of any length collapse to a single claimant by
# induction — each steal releases exactly its predecessor.
#
# The CONTROLLER change, the move into the new controller's row and the
# control_changed event stay with the caller: the destination row and whether
# `just_summoned` is set differ per card, while the link bookkeeping does not.
static func set_borrowed_control(state: GameState, card_id: String,
		thief_id: String, condition: String = "in_party") -> void:
	var held := state.get_card(card_id)
	var thief := state.get_card(thief_id)
	if not held or not thief:
		return

	# Release the previous claimant, if any — including the degenerate case of
	# the same thief re-taking a card it already holds, where the erase below is
	# undone by the append and the net effect is a condition refresh.
	if held.stolen_by != "":
		var prev := state.get_card(held.stolen_by)
		if prev:
			prev.stolen_ids.erase(card_id)

	held.stolen_by = thief_id
	held.stolen_condition = condition
	if card_id not in thief.stolen_ids:
		thief.stolen_ids.append(card_id)


# Re-check the borrowed-control links touching `card` after it moved.
# Two directions, both settled here so no caller has to know about either:
#   • `card` is a THIEF — every card it holds reverts to its owner unless the
#     thief is still in play AND still shares a controller with what it took
#     (leaving play or losing control of the thief both break "in your party").
#   • `card` is a STOLEN card that left play — the link is simply forgotten.
static func _check_borrowed_control(state: GameState, card: CardInstance) -> Array[GameEvent]:
	var events: Array[GameEvent] = []

	if card.stolen_by != "" and not state.is_in_play(card.instance_id):
		var thief := state.get_card(card.stolen_by)
		if thief:
			thief.stolen_ids.erase(card.instance_id)
		card.stolen_by = ""
		# It left play, so control is moot — but reset it so the card can never
		# come back under the wrong player (400.6a's "starts clean").
		card.controller = card.owner

	if card.stolen_ids.is_empty():
		return events

	var thief_in_play := state.is_in_play(card.instance_id)
	for held_id in card.stolen_ids.duplicate():
		var held := state.get_card(held_id)
		if not held:
			card.stolen_ids.erase(held_id)
			continue
		var link_intact := thief_in_play and held.controller == card.controller
		# Helwen: "While Helwen remains EXHAUSTED, you control target ally." The
		# extra condition rides on the stolen card (stolen_condition) rather than
		# being read off the thief's def, so this primitive needs no database —
		# and readying the thief by ANY route (the ready step, Galway's power,
		# Dragonkin Menace) breaks the link, because ready_card re-checks here.
		if link_intact and held.stolen_condition == "source_exhausted" \
				and not card.is_exhausted:
			link_intact = false
		if link_intact:
			continue
		card.stolen_ids.erase(held_id)
		held.stolen_by = ""
		held.stolen_condition = "in_party"
		var old_ctrl := held.controller
		held.controller = held.owner
		if state.is_in_play(held_id) and old_ctrl != held.owner:
			# Back to the OWNER's copy of whatever row it is sitting in —
			# equipment to the hero row (Nyn'jah), an ally to the ally row
			# (Helwen). Reading the current zone rather than assuming keeps the
			# two cases in one branch.
			var held_zone := state.zones.get(held.zone_id) as Zone
			var row: String = held_zone.zone_type if held_zone else "ally_row"
			events.append_array(move_card(state, held_id, held.owner + "_" + row))
			events.append(GameEvent.control_changed(held_id, old_ctrl, held.owner))
	return events


# Silent variant for setup time (starting hand, hero placement). Same zone
# bookkeeping as move_card but emits no events — callers handle UI separately.
static func move_card_silent(state: GameState, card_id: String, to_zone_id: String) -> void:
	var card := state.get_card(card_id)
	if not card:
		return
	var from_zone := state.zones.get(card.zone_id) as Zone
	if from_zone:
		from_zone.card_ids.erase(card_id)
	var to_zone := state.zones.get(to_zone_id) as Zone
	if to_zone:
		to_zone.card_ids.append(card_id)
	card.zone_id = to_zone_id


# ── deal_damage ────────────────────────────────────────────────────────────────
# Apply damage to an in-play card and emit the relevant events.
# Does NOT destroy the card — call check_destroyed afterwards when ready.
# This keeps damage and destruction as separate steps, which is required for
# simultaneous combat (both hits land before either fatality is checked).
#
# INVARIANT: effect resolutions never call this directly — they hand packets to
# StackResolver.defer_packets (the prevention pipeline, rule 717.2c), which is
# what makes every new damage effect armor-preventable by construction. The
# only sanctioned direct callers are the pipeline itself (_apply_packet_group)
# and _do_combat_conclusion (combat runs its own prevention point first).
# `opts` is the packet's prevention context — see `prevent` below. Callers that
# don't care omit it entirely (the default is "ordinary preventable damage").
static func deal_damage(state: GameState, source_id: String, target_id: String,
		amount: int, db, opts: Dictionary = {}) -> Array[GameEvent]:
	if amount <= 0:
		return []

	var target := state.get_card(target_id)
	if not target or not state.is_in_play(target_id):
		return []

	var events: Array[GameEvent] = []

	# Rule 717.2: every prevention effect in the game is applied here, in one
	# place, before any damage is placed.
	var pr := prevent(state, db, source_id, target_id, amount, opts)
	events.append_array(pr.get("events", []) as Array)
	amount = int(pr.get("amount", 0))
	if amount <= 0:
		return events
	var target_ps := state.players.get(target.controller) as PlayerState

	var old_hp := state.get_current_hp(target_id, db)

	# Rules 405.2 / 405.3: "A character can be DEALT damage in excess of its
	# health, but damage can't be PUT on a character in excess of its health."
	# So the two numbers here are genuinely different and both matter:
	#   placed — what lands as damage counters, capped at remaining health
	#            (damage on a character past fatal is meaningless; put_damage
	#            has its own separately-capped path for the "put" case);
	#   dealt  — what the packet actually DEALT, uncapped. This is the number
	#            every "for each damage dealt" effect reads (Steal Essence's
	#            drain, Mind Spike's discard, Skorn's reflect, whelp bounce,
	#            the turn event log), so overkill counts in full as printed.
	# Only PREVENTION reduces `dealt` (717.2b, applied above) — a fully
	# prevented packet ceases to exist and returned already.
	var dealt := amount
	var placed: int = min(amount, old_hp)
	target.damage_taken += placed
	var new_hp := state.get_current_hp(target_id, db)
	var max_hp := state.get_max_hp(target_id, db)

	# Turn event log (turn-history conditions — Thysta Spiritlasher's "if no
	# damage was dealt this turn", Torek's Assault's "opposing hero damaged by
	# an ally in your party this turn"; see game_logic/turn_state_flags.md).
	# Recorded here and nowhere else, deliberately paired with the damage_dealt
	# event so log truth == event truth. The amount is the DEALT amount, not the
	# placed one (405.2, above), and it is recorded AFTER prevention, so damage
	# absorbed in full doesn't count (717.2b).
	# The controller/zone facts are SNAPSHOTTED now — by the time a condition
	# scans the log the source may be in a graveyard or under new control
	# (Infernal), and re-deriving from the id would answer a different question.
	# Every damage source funnels through here, so new effects feed the log by
	# construction. put_damage (405.3 self-damage costs) is a separate primitive
	# and correctly does not record — same call made for Berserking's counters.
	var source_card := state.get_card(source_id)
	var source_zone: Zone = null
	if source_card:
		source_zone = state.zones.get(source_card.zone_id) as Zone
	var target_zone := state.zones.get(target.zone_id) as Zone
	state.record("damage_dealt", {
		"source_id":         source_id,
		"target_id":         target_id,
		"amount":            dealt,
		"source_controller": source_card.controller if source_card else "",
		"target_controller": target.controller,
		"source_is_ally":    source_zone != null and source_zone.zone_type == "ally_row",
		"target_is_hero":    target_ps != null and target_ps.hero_instance_id == target_id,
		# Snapshot, not re-derived: a watcher that reads this entry (Skorn) runs
		# after destruction, when the damaged ally is already in a graveyard and
		# its zone can no longer say "ally".
		"target_is_ally":    target_zone != null and target_zone.zone_type == "ally_row",
		# 408.3b's combat-damage flag. The packet already carries it (the opt is
		# set on both packets of _do_combat_conclusion, and Brother Rhone and
		# Katsin already read it), and it already reaches the damage_dealt EVENT
		# below — it simply was not logged. The Poison pair (Deadly / Crippling,
		# "target ... that was dealt combat damage by your hero this turn") is
		# the first turn-HISTORY condition that needs it: unlike Feral Rage,
		# which asks at the combat conclusion and so can read the packet
		# directly, an attach target is judged whenever the spell is played,
		# arbitrarily later in the turn. See game_logic/turn_state_flags.md.
		"is_combat":         bool(opts.get("combat", false)),
	})

	# Provenance for observers (StatTracker's hero combat / ability damage split).
	# Snapshotted like the log entry above, and for the same reason: by the time
	# anything reads it the source may have left play or changed control.
	var source_ps := state.players.get(source_card.controller) as PlayerState if source_card else null
	events.append(GameEvent.damage_dealt(source_id, target_id, dealt, {
		"source_controller": source_card.controller if source_card else "",
		"source_is_hero":    source_ps != null and source_ps.hero_instance_id == source_id,
		"source_is_ally":    source_zone != null and source_zone.zone_type == "ally_row",
		"combat":            bool(opts.get("combat", false)),
		"from_ability":      bool(opts.get("from_ability", false)),
	}))
	events.append(GameEvent.hp_changed(target_id, old_hp, new_hp, max_hp))

	# Berserking: "Ongoing: When your hero is dealt damage, put a berserk counter
	# on Berserking." One counter per damage EVENT (the card says "is dealt
	# damage", not "for each damage"), regardless of source or amount. Only
	# damage that is DEALT counts — put_damage (405.3) has its own path.
	if target_ps and target_ps.hero_instance_id == target_id:
		events.append_array(_add_berserk_counters(state, target.controller, db))

	return events


# ── prevent ───────────────────────────────────────────────────────────────────
# The ONE place damage prevention is applied (rule 717.2). Takes the amount a
# packet WOULD deal and returns what actually reaches the target, together with
# the damage_prevented events for whatever was absorbed:
#
#     {"amount": int, "events": Array[GameEvent]}
#
# An UNPREVENTABLE packet (Lionheart Helm, Annihilator) is returned unchanged
# with no events — and, importantly, consumes nothing: an armor pool built for
# this packet survives unspent, and a shield like Brother Rhone still blocks the
# next attacker. "Can't be prevented" removes the prevention, not the shield.
#
# `opts` (all optional):
#   unpreventable — explicit override. When absent it is DERIVED from the source
#                   (is_damage_unpreventable, non-combat), so a new damage effect
#                   respects Lionheart Helm by construction. Combat passes it
#                   explicitly because it must be read before the combat step's
#                   weapon associations are cleared (303.2a).
#   combat_attack — true only for the attacker→defender packet of a combat
#                   conclusion; what Brother Rhone's shield keys off.
static func prevent(state: GameState, db, source_id: String, target_id: String,
		amount: int, opts: Dictionary = {}) -> Dictionary:
	var events: Array[GameEvent] = []
	if amount <= 0:
		return {"amount": amount, "events": events}

	var unpreventable: bool = bool(opts.get("unpreventable",
		is_damage_unpreventable(state, db, source_id, false)))
	if unpreventable:
		return {"amount": amount, "events": events}

	var target := state.get_card(target_id)
	if not target:
		return {"amount": amount, "events": events}

	# (a) Character-side prevention shields (Brother Rhone). Automatic and free —
	# no decision point and no cost, unlike armor. Rhone's clause is
	# self-referential ("dealt to Brother Rhone"), so the flag is read off the
	# TARGET's own def.
	if bool(opts.get("combat_attack", false)) \
			and blocks_all_combat_damage(state, db, source_id, target_id):
		events.append(GameEvent.damage_prevented(target_id, amount, 0, target.controller))
		return {"amount": 0, "events": events}

	# (a2) Instance-scoped prevention shields granted by an effect (Bestial
	# Wrath: "Prevent all damage that would be dealt to it this turn"). Unlike
	# Rhone's shield this is not printed on the target's def but granted as a
	# Buff on the target INSTANCE, and it is source-agnostic and duration-bound:
	# every source, combat or not, attacker or not, until the end-of-turn buff
	# sweep clears it. Like every shield it is skipped entirely for
	# unpreventable damage, which returned above without consuming anything.
	# Blessing of Protection: "Prevent all damage that would be dealt TO and dealt
	# BY attached character." Bestial Wrath's all-sources shield widened to both
	# ends of the packet like Katsin's, but not combat-only — so the SOURCE's
	# attachments are checked as well as the target's.
	if _has_prevent_all_shield(target) \
			or has_attached_total_shield(state, db, target) \
			or has_attached_total_shield(state, db, state.get_card(source_id)):
		events.append(GameEvent.damage_prevented(target_id, amount, 0, target.controller))
		return {"amount": 0, "events": events}

	# (a3) Katsin Bloodoath: "Prevent all combat damage that would be dealt TO and
	# dealt BY target friendly ally this turn." Bestial Wrath's instance-scoped
	# grant narrowed to COMBAT damage but widened to both directions — which is
	# why the SOURCE is checked as well as the target. "combat" is set on both
	# packets of the conclusion (the attacker's and the defender's retaliation),
	# so a shielded ally neither takes nor deals combat damage, while every
	# non-combat source (abilities, powers, totems, end-of-turn burns) still
	# lands. Skipped for unpreventable damage, which returned above.
	if bool(opts.get("combat", false)) \
			and (_has_prevent_combat_shield(target)
				or _has_prevent_combat_shield(state.get_card(source_id))):
		events.append(GameEvent.damage_prevented(target_id, amount, 0, target.controller))
		return {"amount": 0, "events": events}

	# (a3a) Kayleitha: "While Kayleitha is stealthed, prevent all combat damage
	# that would be dealt to HER this turn." Katsin's grant above narrowed on one
	# axis and CONDITIONED on another.
	#
	# Narrowed: the SOURCE is deliberately not checked, because the card says
	# "dealt to her" and says nothing about what she deals — so unlike a Katsin
	# target she still RETALIATES in full, which is most of the difference between
	# the two cards in play.
	#
	# Conditioned: "while ... stealthed" is a LIVE condition, asked per packet
	# rather than at announcement, so breaking stealth (connecting with the hero —
	# destroy_self_on_hero_damage) silences the shield mid-turn, and regaining it
	# switches the shield back on. The answer rides in on `opts` because stealth is
	# read through StackResolver._has_keyword — the ONE funnel covering a printed
	# keyword, a `hero_keyword` aura, a timed grant, a form grant and an attachment
	# grant alike — which the primitives must not call. A caller handing the answer
	# down is the same route `unpreventable` already takes, and it is asked at the
	# moment the packet is dealt, which is the moment the condition is about. A
	# caller that omits it simply has no such shield in play.
	if bool(opts.get("combat", false)) and bool(opts.get("target_stealthed", false)) \
			and _has_prevent_combat_stealth_shield(target):
		events.append(GameEvent.damage_prevented(target_id, amount, 0, target.controller))
		return {"amount": 0, "events": events}

	# (a4) Soul Link: "Prevent the next 1 damage that would be dealt to your hero
	# this turn." A COUNTED shield rather than an all-or-nothing one, so unlike
	# the shields above it absorbs part of a packet and is consumed point by
	# point. It rides the hero INSTANCE as a `prevent_damage_amount` Buff
	# (turns:1), so the end-of-turn sweep gives "this turn" for free and it times
	# correctly when the power is used on the opponent's turn. Applied BEFORE the
	# armor pool: it is free and automatic, so spending it first is what keeps a
	# player from exhausting armor they didn't need (the prevention point also
	# nets it out — see StackResolver._prevention_offer). Skipped entirely for
	# unpreventable damage, which returned above without consuming anything.
	# (a3b) Devotion Aura: "If a hero or ally in your party would be dealt damage,
	# prevent 1 of that damage." The engine's first blanket party-wide damage
	# REDUCTION — armor (717.2c) is hero-only and Rhone's shield is one card and
	# combat-only, while this trims every packet aimed at the controller's hero or
	# any of its allies, from any source, and never depletes.
	#
	# Applied BEFORE the counted shields and the armor pool below: it is free and
	# unlimited, so spending it first means the depleting resources absorb only the
	# remainder, which is never worse for its controller (the same auto-choice made
	# for Holy Shield's scoped-before-unscoped order). StackResolver's
	# _prevention_offer nets it out too, so a packet the aura fully covers never
	# opens an armor point.
	#
	# A packet reduced to 0 CEASES TO EXIST (717.2b) — deal_damage returns before
	# recording anything — so no damage_dealt event and no turn-log entry, and
	# every damage watcher in the game (Skorn, Cold Blood, Berserking's counters,
	# whelp bounce, discard_per_damage, Thysta's "if no damage was dealt this
	# turn") correctly sees nothing. Unpreventable damage returned long ago and is
	# untouched by this.
	# Defensive Stance's two reductions are netted in here for the same reasons and
	# at the same point: free, non-depleting, and spent before the counted shields
	# and the armor pool. Both halves are asked in one call — a hero attacking
	# another hero under two Stances gets each player's own half.
	var reduction := party_damage_reduction(state, db, target_id) \
		+ hero_damage_reduction(state, db, source_id, target_id)
	if reduction > 0:
		var trimmed: int = min(reduction, amount)
		amount -= trimmed
		events.append(GameEvent.damage_prevented(
			target_id, trimmed, 0, target.controller))
		if amount <= 0:
			return {"amount": 0, "events": events}

	#
	# Holy Shield adds a SOURCE SCOPE and a REFLECT to the same mechanism: its
	# grant covers damage from one named character only, and every point it
	# prevents comes straight back at that character as holy damage. The reflect
	# is NOT dealt here — dealing damage from inside the prevention pipeline is
	# re-entrant — it is queued on GameState.pending_shield_reflects and drained
	# by StackResolver at the two points damage has finished landing
	# (_apply_packet_group and _do_combat_conclusion), the same two Skorn and
	# Cold Blood sweep at. Unpreventable damage returned long before this, so it
	# consumes no shield and reflects nothing (717).
	var consumed := consume_granted_shield(target, amount, source_id)
	var shielded := int(consumed.get("spent", 0))
	if shielded > 0:
		amount -= shielded
		for r in consumed.get("reflects", []) as Array:
			state.pending_shield_reflects.append(r)
		events.append(GameEvent.damage_prevented(
			target_id, shielded, granted_shield(target, source_id),
			target.controller))
		if amount <= 0:
			return {"amount": 0, "events": events}

	# (b) Rule 717.2c: exhausted armor prevents damage dealt to the controller's
	# HERO. The pool (PlayerState.damage_prevention) was built at the prevention
	# point (StackResolver.choose_prevention) opened right before this packet.
	var target_ps := state.players.get(target.controller) as PlayerState
	if target_ps and target_ps.hero_instance_id == target_id \
			and target_ps.damage_prevention > 0:
		var absorbed: int = min(amount, target_ps.damage_prevention)
		target_ps.damage_prevention -= absorbed
		amount -= absorbed
		events.append(GameEvent.damage_prevented(
			target_id, absorbed, target_ps.damage_prevention, target.controller))

	return {"amount": amount, "events": events}


# A "prevent all damage dealt to this character" grant sitting on the instance
# (Bestial Wrath's `prevent_all_damage` Buff). Read live off active_buffs, so it
# expires with the normal end-of-turn sweep and is cleared by leaving play
# (400.6a) with no bookkeeping of its own. Not a def flag — a future card with
# the same clause reuses the same buff stat and needs no code here.
static func _has_prevent_all_shield(target: CardInstance) -> bool:
	if target == null:
		return false
	for buff in target.active_buffs:
		if (buff as Buff).stat == "prevent_all_damage":
			return true
	return false


# Soul Link's counted shield: the total "prevent the next N damage" still
# banked on a character (summed across copies/uses). Read live off active_buffs,
# so it expires with the normal end-of-turn sweep with no bookkeeping of its own.
#
# `source_id` is Holy Shield's addition: that card's shield covers damage from
# ONE named character only ("...that would be dealt to your hero BY target hero
# or ally"), so it rides a SCOPED stat — `prevent_damage_amount_from:<id>:<type>`
# — and is counted only when the packet's source matches. The id is carried IN
# the stat name because Buff.amount is an int and what this has to carry is an
# instance id; Mocking Blow's `can_attack_only:<id>` is the same trick.
# Callers with no source in hand pass "" and see the unscoped shields alone,
# which is what keeps a scoped grant from being netted out of an armor
# prevention offer for a packet it could never cover.
static func granted_shield(target: CardInstance, source_id: String = "") -> int:
	if target == null:
		return 0
	var total := 0
	for buff in target.active_buffs:
		var b := buff as Buff
		if b.stat == "prevent_damage_amount":
			total += b.amount
		elif source_id != "" and _shield_scope_matches(b, source_id):
			total += b.amount
	return total


# Does this buff's scoped stat name a shield against `source_id`?
# Stat form: prevent_damage_amount_from:<source instance id>:<reflect dmg type>
static func _shield_scope_matches(b: Buff, source_id: String) -> bool:
	if not b.stat.begins_with("prevent_damage_amount_from:"):
		return false
	return b.stat.split(":")[1] == source_id


# The reflect damage type carried by a scoped shield buff ("" when none).
static func _shield_reflect_type(b: Buff) -> String:
	var parts := b.stat.split(":")
	return parts[2] if parts.size() > 2 else ""


# Spend up to `amount` of that banked shield and report both how much was
# actually spent and what the spend REFLECTS (Holy Shield: "When damage is
# prevented this way, your hero deals that amount of holy damage to that
# character"). Exhausted grants are dropped so nothing stale is left for the
# buff sweep to carry.
#
# SCOPED grants are spent FIRST. Both kinds prevent identically, so spending the
# reflecting one first is never worse for its controller — and a scoped grant is
# the perishable one, being useless against every other source. Rule-wise the
# affected player would choose; auto-choosing the strictly-better order is the
# same call made for Augustus' auto-chosen rfg_allies.
static func consume_granted_shield(target: CardInstance, amount: int,
		source_id: String = "") -> Dictionary:
	var out := {"spent": 0, "reflects": []}
	if target == null or amount <= 0:
		return out
	var spent := 0
	var reflects: Array = []
	var survivors: Array[Buff] = []

	# Pass 1 — scoped grants matching this packet's source.
	if source_id != "":
		for buff in target.active_buffs:
			var b := buff as Buff
			if spent < amount and _shield_scope_matches(b, source_id):
				var take: int = min(b.amount, amount - spent)
				spent += take
				b.amount -= take
				var rtype := _shield_reflect_type(b)
				if take > 0 and rtype != "":
					reflects.append({
						"target": source_id, "amount": take, "dmg_type": rtype,
						"controller": target.controller,
					})

	# Pass 2 — unscoped grants (Soul Link), plus every survivor.
	for buff in target.active_buffs:
		var b2 := buff as Buff
		if b2.stat == "prevent_damage_amount" and spent < amount:
			var take2: int = min(b2.amount, amount - spent)
			spent += take2
			b2.amount -= take2
		if b2.amount <= 0:
			continue
		survivors.append(b2)
	target.active_buffs = survivors
	out["spent"] = spent
	out["reflects"] = reflects
	return out


# A "prevent all COMBAT damage dealt to and by this character" grant sitting on
# the instance (Katsin Bloodoath's `prevent_combat_damage` Buff). Same live read
# and same automatic expiry as the shield above; it is checked against BOTH ends
# of a combat packet, since the clause covers damage the character deals as well
# as damage dealt to it.
# Kayleitha's stealth-gated combat shield. The STEALTH half is deliberately not
# asked here — only whether the grant is present; see branch (a3a) for why the
# condition itself arrives through `opts`.
static func _has_prevent_combat_stealth_shield(card: CardInstance) -> bool:
	if card == null:
		return false
	for buff in card.active_buffs:
		if (buff as Buff).stat == "prevent_combat_damage_if_stealthed":
			return true
	return false


static func _has_prevent_combat_shield(card: CardInstance) -> bool:
	if card == null:
		return false
	for buff in card.active_buffs:
		if (buff as Buff).stat == "prevent_combat_damage":
			return true
	return false


# True when a character-side shield would prevent ALL of the combat damage
# `source_id` deals to `target_id` as its attacker (Brother Rhone). Pure — no
# state is touched — so the AI can probe it when picking a protector
# (BaseAI.blocks_for_free); `prevent` above is the enforcement site. A new
# shield card added here is answered by both at once.
static func blocks_all_combat_damage(state: GameState, db, source_id: String,
		target_id: String) -> bool:
	# Rhone's clause is self-referential ("dealt to Brother Rhone"), so the flag
	# is read off the TARGET's own def, and only ATTACKING allies are stopped.
	return _has_effect_flag(state, db, target_id,
			"prevent_combat_damage_from_attacking_allies") \
		and _is_ally_card(state, source_id)


# Devotion Aura: how much every damage packet aimed at `target_id` is trimmed by
# "If a hero or ally in your party would be dealt damage, prevent N of that
# damage" auras its controller has in play.
#
# Read LIVE off that controller's hero_row, so the reduction covers characters
# that arrive after the aura and lifts the instant it leaves play. "In your
# party" is the controller's HERO plus its ally_row (the heal_party convention),
# so an in-play ability, an attachment and equipment are never trimmed — and it
# is controller-scoped, so the opponent's party is untouched.
#
# Copies are summed. Aura (1) makes that impossible for one player today, but
# summing is what stays correct if a future effect ever raises the capacity,
# where taking the max would silently under-count.
#
# Public because the AI reads it too: BaseAI.combat_kills asks it so every trade
# and protector decision counts the reduction, the same way it asks
# blocks_all_combat_damage for Brother Rhone.
static func party_damage_reduction(state: GameState, db, target_id: String) -> int:
	if not db or target_id == "":
		return 0
	var target := state.get_card(target_id)
	if not target:
		return 0
	# "A hero or ally in your party" — the controller's own hero, or a card in
	# its ally_row (totems included, 305.3a).
	var ps := state.players.get(target.controller) as PlayerState
	if not ps:
		return 0
	var zone := state.zones.get(target.zone_id) as Zone
	var is_party_member := (ps.hero_instance_id == target_id) \
		or (zone != null and zone.zone_type == "ally_row")
	if not is_party_member:
		return 0
	var total := 0
	for card in state.cards_in_zone(target.controller + "_hero_row"):
		var def := db.get_def(card.card_def_id) as CardDef
		if not def:
			continue
		for seg in def.effects.split("|"):
			var parts := seg.strip_edges().split(":")
			if parts[0].strip_edges() == "party_damage_reduction" and parts.size() > 1:
				total += int(parts[1])
	return total


# Defensive Stance: "If your hero would DEAL damage, prevent 1 of that damage.
# If your hero would BE DEALT damage, prevent 1 of that damage."
#
# Both halves in one call, because a packet can be covered by both at once — a
# hero attacking another hero under two Stances gets each player's own half,
# one preventing what it deals and the other what it receives.
#
# These are PREVENTION, not Berserker Stance's replacement bonuses with the sign
# flipped, and two things follow: unpreventable damage bypasses them entirely
# (prevent short-circuits above), and a packet trimmed to 0 ceases to exist
# (717.2b), blinding every damage watcher to chip damage in that direction.
#
# DEALT is keyed on the SOURCE being that player's hero (Lionheart Helm's read),
# RECEIVED on the TARGET being that player's hero (Devotion Aura's read,
# narrowed from the whole party to the hero alone) — so an ally of theirs and
# the opponent's hero both contribute 0. Read live off each player's hero_row;
# copies sum.
static func hero_damage_reduction(state: GameState, db, source_id: String,
		target_id: String) -> int:
	if not db:
		return 0
	var total := 0
	for pid in state.players:
		var ps := state.players.get(pid) as PlayerState
		if not ps:
			continue
		var deals: bool = ps.hero_instance_id != "" and ps.hero_instance_id == source_id
		var takes: bool = ps.hero_instance_id != "" and ps.hero_instance_id == target_id
		if not deals and not takes:
			continue
		for card in state.cards_in_zone(str(pid) + "_hero_row"):
			var def := state.effective_def(card.instance_id, db) as CardDef
			if not def:
				continue
			for seg in def.effects.split("|"):
				var parts := seg.strip_edges().split(":")
				if parts.size() < 2:
					continue
				var key := parts[0].strip_edges()
				if deals and key == "hero_damage_dealt_reduction":
					total += int(parts[1])
				elif takes and key == "hero_damage_received_reduction":
					total += int(parts[1])
	return total


# Blessing of Protection: "Prevent all damage that would be dealt TO and dealt
# BY attached character." Bestial Wrath's all-sources shield widened to both ends
# of the packet like Katsin's, but NOT combat-only — so it is read off the
# card's own attachments rather than off a Buff, and lifts the instant the
# attachment leaves play (400.5 does that for free when the host does).
static func has_attached_total_shield(state: GameState, db, card: CardInstance) -> bool:
	if card == null or not db:
		return false
	for aid in card.attachments:
		var att := state.get_card(aid)
		if not att:
			continue
		var def := db.get_def(att.card_def_id) as CardDef
		if not def:
			continue
		for seg in def.effects.split("|"):
			if seg.strip_edges().split(":")[0].strip_edges() \
					== "attached_prevent_all_damage_both_ways":
				return true
	return false


# "Damage dealt by your hero can't be prevented" (Lionheart Helm) and its
# combat-and-weapon-scoped cousin (Annihilator). Both are read live off the
# SOURCE's controller's hero_row — the source must BE that player's hero.
#
# `is_combat` gates the weapon form: Annihilator only makes combat damage dealt
# WITH IT unpreventable, so the hero must have struck with that very weapon this
# combat (303.2b associations, GameState.combat_struck_weapons).
static func is_damage_unpreventable(state: GameState, db, source_id: String,
		is_combat: bool) -> bool:
	if not db or source_id == "":
		return false
	var source := state.get_card(source_id)
	if not source:
		return false
	var ps := state.players.get(source.controller) as PlayerState
	if not ps or ps.hero_instance_id != source_id:
		return false   # only "your hero" — ally/totem/equipment damage is unaffected
	# Under Dual Wield (406.6) several weapons may be associated with one wielder,
	# but 303.2b folds them all into ONE combat damage packet — so if ANY struck
	# weapon carries the flag, the whole packet is unpreventable, the other
	# weapon's contribution included. See data/rules_deviations.md "Annihilator
	# under Dual Wield". Read live off the hero row below, so the clause is a
	# static power on a card IN PLAY: destroying the weapon after the strike
	# makes the damage preventable again even though the association survives.
	var struck: Array = state.combat_struck_weapons.get(source_id, [])
	for card in state.cards_in_zone(source.controller + "_hero_row"):
		var def: CardDef = db.get_def(card.card_def_id)
		if not def or def.effects == "":
			continue
		var flags := def.effects.split("|")
		if "hero_damage_unpreventable" in flags:
			return true
		if is_combat and "combat_damage_unpreventable" in flags \
				and card.instance_id in struck:
			return true
	return false


# True when the card's def carries `flag` as a standalone effects segment.
static func _has_effect_flag(state: GameState, db, card_id: String,
		flag: String) -> bool:
	if not db:
		return false
	var card := state.get_card(card_id)
	if not card:
		return false
	# Through the effective def (700.3): the flags asked about here are the
	# card's own POWERS (Brother Rhone's shield), so a card that has lost its
	# powers no longer has them.
	var def: CardDef = state.effective_def(card_id, db)
	if not def or def.effects == "":
		return false
	return flag in def.effects.split("|")


static func _is_ally_card(state: GameState, card_id: String) -> bool:
	var card := state.get_card(card_id)
	if not card:
		return false
	var zone := state.zones.get(card.zone_id) as Zone
	return zone != null and zone.zone_type == "ally_row"


# Fires the `berserk_counter_on_hero_damage` flag on every in-play card the
# player controls (Berserking). Returns the counter_changed events.
static func _add_berserk_counters(state: GameState, player_id: String,
		db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if not db:
		return events
	for card in state.cards_in_zone(player_id + "_hero_row"):
		# effective_def, not get_def: a blanked source (Polymorph, 700.3) has no
		# text box, so it accumulates nothing — and BOTH read sides (the combat
		# trigger collection and _pending_berserk_atk) already ask this way.
		var def: CardDef = state.effective_def(card.instance_id, db)
		if not def or def.effects == "":
			continue
		if not ("berserk_counter_on_hero_damage" in def.effects.split("|")):
			continue
		var n: int = int(card.counters.get("berserk", 0)) + 1
		card.counters["berserk"] = n
		events.append(GameEvent.counter_changed(card.instance_id, "berserk", n - 1, n))
	return events


# ── put_damage ─────────────────────────────────────────────────────────────────
# Rule 405.3: damage "put on" a character (as opposed to "dealt") can't be
# prevented or replaced, and can never exceed the target's remaining health
# (if it would put more than fatal damage, put exactly fatal damage instead).
# Used for self-inflicted activated-power costs (e.g. Acolyte Demia).
static func put_damage(state: GameState, target_id: String, amount: int, db) -> Array[GameEvent]:
	if amount <= 0:
		return []
	var target := state.get_card(target_id)
	if not target or not state.is_in_play(target_id):
		return []

	var old_hp := state.get_current_hp(target_id, db)
	var actual: int = min(amount, old_hp)
	if actual <= 0:
		return []
	target.damage_taken += actual
	var new_hp := state.get_current_hp(target_id, db)
	var max_hp := state.get_max_hp(target_id, db)

	return [
		GameEvent.damage_dealt(target_id, target_id, actual),
		GameEvent.hp_changed(target_id, old_hp, new_hp, max_hp),
	]


# ── ally_destroyed turn-log entry ──────────────────────────────────────────────
# Co-located with every GameEvent.card_destroyed construction (see
# game_logic/turn_state_flags.md). Snapshot fields are frozen here because none
# of them survives to read time: the card is in a graveyard (zone lookup can no
# longer say "ally"), a token is on its way to RFG, and control may change.
static func _record_ally_destroyed(state: GameState, card_id: String) -> void:
	var card := state.get_card(card_id)
	if not card:
		return
	var zone := state.zones.get(card.zone_id) as Zone
	state.record("ally_destroyed", {
		"card_id": card_id,
		"controller": card.controller,
		"owner": card.owner,
		"is_ally": zone != null and zone.zone_type == "ally_row",
		"is_token": card.is_token,
		# Corruption ("When attached character is destroyed, its controller
		# discards a card"). Rule 400.5 destroys a host's attachments inside the
		# very move_card that follows this entry, so a live board scan at sweep
		# time would find nothing — the ids are frozen HERE, while they are still
		# attached. Ids only: the primitives have no db to resolve them with.
		"attachments": card.attachments.duplicate(),
	})


# ── check_destroyed ────────────────────────────────────────────────────────────
# State-based check: if the card is in play with HP <= 0, destroy it.
# Heroes are a special case — their death triggers game_over and they do NOT
# move to the graveyard (the stack resolver handles game_over separately).
# Returns [] if the card is alive or not in play.
static func check_destroyed(state: GameState, card_id: String,
		source_id: String = "", db = null) -> Array[GameEvent]:
	var card := state.get_card(card_id)
	if not card or not state.is_in_play(card_id):
		return []
	if state.get_current_hp(card_id, db) > 0:
		return []
	var zone := state.zones.get(card.zone_id) as Zone
	if zone and zone.zone_type == "hero_row":
		# Hero death is handled at the resolver level (game_over event).
		# check_destroyed must not move the hero — return empty and let the
		# resolver emit game_over directly.
		return []
	# Only CHARACTERS have health. An attachment (zone "attached"), an ongoing
	# ability or any other non-ally-row card in play has max HP 0, so without
	# this guard it would read as "at 0 HP" and be destroyed by a stray damage
	# packet. Such cards are removed by destroy effects, not by damage.
	if not zone or zone.zone_type != "ally_row":
		return []
	# Dramla Lifebender (716). Fatal DAMAGE (410.6a) is a destruction like any
	# other, so it is replaced too — see destroy_card for the by_game exception,
	# which cannot arise here (the game never kills by damage).
	if db != null and state.graveyard_move_replaced(card_id, db):
		return replace_destroy_with_rfg(state, card_id, source_id)
	var events: Array[GameEvent] = []
	_record_ally_destroyed(state, card_id)
	events.append(GameEvent.card_destroyed(card_id, source_id))
	events.append_array(move_card(state, card_id, card.owner + "_graveyard"))
	return events


# ── heal ──────────────────────────────────────────────────────────────────────
# Remove damage from a card, up to its max HP. Does nothing if already at
# full health. Healing cannot bring a card above max HP.
static func heal(state: GameState, target_id: String, amount: int, db, source_id: String = "") -> Array[GameEvent]:
	if amount <= 0:
		return []

	var target := state.get_card(target_id)
	if not target or not state.is_in_play(target_id) or target.damage_taken == 0:
		return []
	# Mortal Strike: "That character can't be healed this turn." A restriction
	# Buff (stat `cannot_be_healed`, duration turns:1) placed by the damage
	# riders, so the end-of-turn sweep gives "this turn" for free and leaving
	# play clears it. Checked HERE because heal() is the one choke point every
	# heal in the game goes through — combat-free abilities, activated powers,
	# enter-play triggers, party sweeps and turn-start triggers alike — so a new
	# healing effect respects the lock by construction. The heal is not
	# redirected or reduced: it simply does not happen (no event, no partial).
	if is_heal_blocked(target):
		return []

	# Hide of the Wild: "If your hero would heal damage, it heals that amount of
	# damage plus 1 instead." A REPLACEMENT effect on healing — Chromatic Cloak's
	# shape, on the other side of the ledger — so it is applied HERE, in the one
	# choke point every heal goes through, and covers abilities, activated
	# powers, combat triggers, party sweeps and turn-start triggers by
	# construction. Gated on the HERO being the healer, which is why the source
	# of a "your hero heals..." effect must be passed as that hero (see
	# hero_heal_bonus in docs/reference/effects.md): a heal a card performs itself (Lady Courtney
	# Noel, Healing Stream Totem, Maxum Ironbrew) is deliberately NOT boosted.
	# Applied BEFORE the damage cap below, so the +1 is real only when there is
	# damage for it to remove — "heals that amount plus 1" can never overheal.
	amount += hero_heal_bonus(state, source_id, db)

	var events: Array[GameEvent] = []
	var old_hp := state.get_current_hp(target_id, db)

	target.damage_taken = max(target.damage_taken - amount, 0)
	var new_hp := state.get_current_hp(target_id, db)

	if new_hp != old_hp:
		events.append(GameEvent.hp_changed(target_id, old_hp, new_hp, state.get_max_hp(target_id, db), source_id))

	return events


# The total "+N to each heal your hero performs" in play for the healer (Hide of
# the Wild, `hero_heal_bonus:N`). `source_id` must BE a player's hero instance —
# an ally, totem or equipment healing on its own behalf gets nothing, which is
# the printed restriction ("if YOUR HERO would heal"). Read live off that
# player's hero_row and ally_row (the aura is armor today, but nothing about the
# read cares), never cached, so it lifts the instant the source leaves play, and
# summed per copy.
static func hero_heal_bonus(state: GameState, source_id: String, db) -> int:
	if not db or source_id == "":
		return 0
	var src := state.get_card(source_id)
	if src == null:
		return 0
	var ps := state.players.get(src.controller) as PlayerState
	if ps == null or ps.hero_instance_id != source_id:
		return 0
	var bonus := 0
	for zone_suffix in ["_hero_row", "_ally_row"]:
		for card in state.cards_in_zone(src.controller + zone_suffix):
			var def := state.effective_def(card.instance_id, db)
			if def == null or def.effects == "":
				continue
			for entry in def.effects.split("|"):
				var parts := entry.strip_edges().split(":")
				if parts[0].strip_edges() == "hero_heal_bonus" and parts.size() > 1:
					bonus += int(parts[1])
	return bonus


# Is this character under a "can't be healed" restriction (Mortal Strike)?
# A live read of the instance's buffs — never cached, so it lifts with the
# end-of-turn sweep or the moment the card leaves play.
static func is_heal_blocked(target: CardInstance) -> bool:
	if not target:
		return false
	for buff in target.active_buffs:
		if (buff as Buff).stat == "cannot_be_healed":
			return true
	return false


# ── exhaust_card ───────────────────────────────────────────────────────────────
# Exhaust a card. No-op if already exhausted.
static func exhaust_card(state: GameState, card_id: String) -> Array[GameEvent]:
	var card := state.get_card(card_id)
	if not card or card.is_exhausted or not state.is_in_play(card_id):
		return []
	card.is_exhausted = true
	return [GameEvent.card_exhausted(card_id)]


# ── ready_card ─────────────────────────────────────────────────────────────────
# Ready a card. No-op if already ready.
static func ready_card(state: GameState, card_id: String) -> Array[GameEvent]:
	var card := state.get_card(card_id)
	if not card or not card.is_exhausted or not state.is_in_play(card_id):
		return []
	card.is_exhausted = false
	var events: Array[GameEvent] = [GameEvent.card_readied(card_id)]
	# Helwen: a borrowed-control link conditioned on the thief staying EXHAUSTED
	# ends the moment it readies — however it readied. Re-checked here for the
	# same reason move_card re-checks it: one hook makes the rule hold for every
	# present and future way a card can ready.
	events.append_array(_check_borrowed_control(state, card))
	return events


# ── destroy_card ──────────────────────────────────────────────────────────────
# Rule 415.9d: move a card from play to its owner's graveyard. No damage dealt.
# Only cards in play can be destroyed. Does NOT fire damage events.
# Use this for effects that say "destroy target ally/equipment/ability".
# Dramla Lifebender's rule 716 replacement. The card is removed from the game
# instead of being destroyed — so NO `card_destroyed` event and NO
# `ally_destroyed` turn-log entry: nothing was destroyed, which is why
# `on_destroyed` triggers never fire and every 709.2f "if you do" rider (Grunt
# Baranka, Fire Nova Totem) fails. It still reaches its OWNER's zone (415.7a).
static func replace_destroy_with_rfg(state: GameState, card_id: String,
		source_id: String = "") -> Array[GameEvent]:
	var card := state.get_card(card_id)
	if not card:
		return []
	var events: Array[GameEvent] = [
		GameEvent.make("destroy_replaced",
			{"card_id": card_id, "source": source_id})]
	events.append_array(move_card(state, card_id, card.owner + "_rfg"))
	events.append(GameEvent.make("card_removed_from_game",
		{"card_id": card_id, "player": card.owner, "source": source_id}))
	return events


static func destroy_card(state: GameState, card_id: String,
		source_id: String = "", db = null, by_game: bool = false) -> Array[GameEvent]:
	var card := state.get_card(card_id)
	if not card or not state.is_in_play(card_id):
		return []
	# Dramla Lifebender (rule 716): "If an ally would be put into your graveyard
	# from play, remove it from the game instead." Destruction BY THE GAME (103.3
	# — the pet and Unique uniqueness sacrifices) is NOT replaced, which is what
	# `by_game` carries.
	if not by_game and db != null and state.graveyard_move_replaced(card_id, db):
		return replace_destroy_with_rfg(state, card_id, source_id)
	var events: Array[GameEvent] = []
	_record_ally_destroyed(state, card_id)
	events.append(GameEvent.card_destroyed(card_id, source_id))
	events.append_array(move_card(state, card_id, card.owner + "_graveyard"))
	return events


# ── draw_one / mark_decked ────────────────────────────────────────────────────
# THE single "a player is required to draw a card" primitive. Every draw in the
# engine goes through here so the decked rule can't be forgotten at a new site.
#
# Rule 410.6b: a player required to draw from an empty deck becomes DECKED, and
# 102.1a makes him lose the game immediately. Emptying the deck is NOT itself a
# loss — only the next required draw is. Effects that merely LOOK at the deck
# (reveal_pick) are not draws and must not call this.
#
# Brain Freeze ("Players can't draw cards this turn") is enforced HERE, ahead of
# everything else, for the same reason: one lock at the one primitive covers the
# draw step, every draw effect, and every future one. A prohibition means the
# draw event never happens — so a locked player with an EMPTY deck was never
# "required to draw a card from an empty deck" and does NOT become decked.
# Brain Freeze can therefore never win the game on its own; see
# data/rules_deviations.md "Brain Freeze".
static func draw_one(state: GameState, player_id: String, db = null) -> Array[GameEvent]:
	# Brain Freeze wins over everything below: a PROHIBITION means the draw event
	# never happens at all, so there is nothing left to replace and nobody can be
	# decked by it.
	if state.draws_locked_this_turn:
		return [GameEvent.make("draw_blocked", {"player": player_id})]
	# Forbidden Knowledge (rule 717): "If you would draw a card, choose a card you
	# removed and put it into your hand instead." Asked BEFORE the deck is looked
	# at, which is the whole of the FAQ's "you don't lose the game if you run out
	# of cards you removed": with an empty pool the draw is still REPLACED,
	# nothing happens, and nobody is decked. The copy leaving play ends that,
	# because this read is live.
	if db != null and _has_draw_replacer_in_play(state, player_id, db):
		# A pick already open? A multi-card draw is several replaced draws, so
		# queue this one and let choose_forbidden_pick drain them one at a time.
		if state.pending_fk_pick_player != "":
			state.pending_fk_pick_remaining += 1
			return []
		var fk_events: Array[GameEvent] = [
			GameEvent.make("draw_replaced", {"player": player_id})]
		var cands := forbidden_pick_candidates(state, player_id, db)
		if cands.is_empty():
			# Replaced into nothing. NOT a decking: the draw event never happened,
			# so 410.6b never runs — the FAQ's "you don't lose the game if you run
			# out of cards you removed".
			return fk_events
		state.pending_fk_pick_player = player_id
		state.pending_fk_pick_ids = cands.duplicate()
		fk_events.append(GameEvent.make("forbidden_pick_opened",
			{"player": player_id, "card_ids": cands.duplicate()}))
		return fk_events
	var deck := state.zones.get(player_id + "_deck") as Zone
	if not deck or deck.card_ids.is_empty():
		var events: Array[GameEvent] = [
			GameEvent.make("deck_empty", {"player": player_id})]
		events.append_array(mark_decked(state, player_id))
		return events
	return move_card(state, deck.card_ids[0], player_id + "_hand")


# True when `def` carries Forbidden Knowledge's draw replacement. Public because
# test_deck_manager pins the recipe through it — the key fails silently.
static func has_draw_replacer(def: CardDef) -> bool:
	if def == null:
		return false
	for seg in def.effects.split("|"):
		if seg.strip_edges().split(":")[0].strip_edges() == "draw_replace_from_rfg":
			return true
	return false


# Does this player control an in-play Forbidden Knowledge? Read LIVE (and
# through effective_def, so a blanked copy replaces nothing), which is what
# makes the replacement lift the instant the copy leaves play — and the next
# required draw then decks its player normally, as the FAQ says.
static func _has_draw_replacer_in_play(state: GameState, player_id: String, db) -> bool:
	if not db:
		return false
	for zone_suffix in ["_hero_row", "_ally_row"]:
		for card in state.cards_in_zone(player_id + zone_suffix):
			if has_draw_replacer(state.effective_def(card.instance_id, db)):
				return true
	return false


# The cards THIS player may pick from instead of drawing: cards in their own RFG
# zone that were removed by a Forbidden Knowledge copy still in play under their
# control. `rfg_by` is what ties a removed card to the copy that removed it, so
# the FAQ's "only the cards you removed with THAT copy" holds — and with two
# copies out the pools are simply offered as a UNION.
static func forbidden_pick_candidates(state: GameState, player_id: String,
		db) -> Array[String]:
	var out: Array[String] = []
	if not db:
		return out
	var live: Array[String] = []
	for zone_suffix in ["_hero_row", "_ally_row"]:
		for card in state.cards_in_zone(player_id + zone_suffix):
			if has_draw_replacer(state.effective_def(card.instance_id, db)):
				live.append(card.instance_id)
	if live.is_empty():
		return out
	for card in state.cards_in_zone(player_id + "_rfg"):
		if card.rfg_by in live:
			out.append(card.instance_id)
	return out


# "Remove your deck from the game." Every card goes to its OWNER's RFG zone
# (415.7a) marked with the instance id of the copy that removed it. Removing is
# neither a draw nor a reveal, so 410.6b never enters into it and an empty deck
# is a harmless no-op.
static func remove_deck_from_game(state: GameState, player_id: String,
		source_id: String) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var deck := state.zones.get(player_id + "_deck") as Zone
	if not deck:
		return events
	for cid in deck.card_ids.duplicate():
		var card := state.get_card(cid)
		if not card:
			continue
		card.rfg_by = source_id
		events.append_array(move_card(state, cid, card.owner + "_rfg"))
		events.append(GameEvent.make("card_removed_from_game",
			{"card_id": cid, "player": player_id, "source": source_id}))
	return events


# Mark a player decked and end the game (102.1a). If every player in the game is
# decked at that moment, it's a draw — otherwise the other player wins.
static func mark_decked(state: GameState, player_id: String) -> Array[GameEvent]:
	if player_id in state.decked_players:
		return []
	state.decked_players.append(player_id)
	var events: Array[GameEvent] = [GameEvent.player_decked(player_id)]
	var alive: Array[String] = []
	for pid in state.players:
		if not (pid in state.decked_players):
			alive.append(pid)
	if alive.is_empty():
		events.append(GameEvent.game_drawn(state.decked_players.duplicate(), "decked"))
	else:
		events.append(GameEvent.game_over(alive[0], player_id, "decked"))
	return events


# ── shuffle_hand_into_deck_and_draw ───────────────────────────────────────────
# Moonshadow-style effect: put all hand cards back into the deck face-down,
# shuffle, then draw the same number.  Net hand size stays the same unless the
# deck runs out.
static func shuffle_hand_into_deck_and_draw(state: GameState,
		player_id: String, db = null) -> Array[GameEvent]:
	var hand := state.cards_in_zone(player_id + "_hand").duplicate()
	var draw_count := hand.size()
	var events: Array[GameEvent] = []
	# Return hand cards to the deck with events so the renderer clears them.
	for card in hand:
		events.append_array(move_card(state, card.instance_id, player_id + "_deck"))
	# Shuffle the deck in-place.
	state.zones[player_id + "_deck"].card_ids.shuffle()
	events.append(GameEvent.make("deck_shuffled", {"player": player_id}))
	# Draw the same number of cards (a required draw — 410.6b applies).
	for _i in range(draw_count):
		events.append_array(draw_one(state, player_id, db))
	return events


# ── shuffle_graveyard_into_deck ───────────────────────────────────────────────
# Blueleaf Tubers: "Shuffle your graveyard into your deck." Every card in a
# player's graveyard is owned by that player (415.9d puts a destroyed card in its
# OWNER's graveyard), so this needs no per-card owner check — the whole zone goes
# home. Not a draw and not a search: nobody looks at anything, so 410.6b can't
# fire here and no reveal is owed.
static func shuffle_graveyard_into_deck(state: GameState,
		player_id: String) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	for card in state.cards_in_zone(player_id + "_graveyard").duplicate():
		events.append_array(move_card(state, card.instance_id, player_id + "_deck"))
	var deck := state.zones.get(player_id + "_deck") as Zone
	if deck:
		deck.card_ids.shuffle()
	# Emitted even on an empty graveyard: shuffling a deck nobody added to is
	# still a shuffle, and the order genuinely changes.
	events.append(GameEvent.make("deck_shuffled", {"player": player_id}))
	return events


# ── shuffle_cards_into_deck ───────────────────────────────────────────────────
# Poison Water: "Shuffle any number of cards from your graveyard into your deck."
# The chosen-subset flavour of shuffle_graveyard_into_deck above — same owner
# reasoning (415.9d: every card in a player's graveyard is owned by that player,
# so no per-card owner check is needed), same "not a draw and not a search", and
# the same unconditional deck_shuffled event: shuffling on an EMPTY pick is
# still a shuffle, and the deck order genuinely changes.
static func shuffle_cards_into_deck(state: GameState, player_id: String,
		card_ids: Array) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	for cid in card_ids:
		events.append_array(move_card(state, cid, player_id + "_deck"))
	var deck := state.zones.get(player_id + "_deck") as Zone
	if deck:
		deck.card_ids.shuffle()
	events.append(GameEvent.make("deck_shuffled", {"player": player_id}))
	return events


# ── discard_card ───────────────────────────────────────────────────────────────
# Rule 415.9e: reveal a card from hand, then put it into its owner's graveyard.
# Only works on cards in hand. Use this for effects that say "discard a card".
static func discard_card(state: GameState, card_id: String) -> Array[GameEvent]:
	var card := state.get_card(card_id)
	if not card:
		return []
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand":
		return []
	var events: Array[GameEvent] = []
	# "Reveal" — opponents see it; renderer can animate a brief face-up flash.
	events.append(GameEvent.make("card_revealed", {"card": card_id, "reason": "discard"}))
	events.append_array(move_card(state, card_id, card.owner + "_graveyard"))
	return events


# ── add_buff / remove_buffs_from_source ───────────────────────────────────────
static func add_buff(state: GameState, target_id: String, buff: Buff) -> Array[GameEvent]:
	var target := state.get_card(target_id)
	if not target:
		return []
	target.active_buffs.append(buff)
	return [GameEvent.buff_added(target_id, buff.buff_id)]

static func remove_buffs_from_source(state: GameState, target_id: String,
		source_id: String) -> Array[GameEvent]:
	var target := state.get_card(target_id)
	if not target:
		return []
	var events: Array[GameEvent] = []
	var remaining: Array[Buff] = []
	for b in target.active_buffs:
		if b.source_id == source_id:
			events.append(GameEvent.buff_removed(target_id, b.buff_id))
		else:
			remaining.append(b)
	target.active_buffs = remaining
	return events


# ── set_counter ───────────────────────────────────────────────────────────────
# Set a named counter on a card to a new value. Removing a counter entirely
# is done by setting it to 0 (callers may then check and destroy the card).
static func set_counter(state: GameState, card_id: String,
		counter_name: String, new_value: int) -> Array[GameEvent]:
	var card := state.get_card(card_id)
	if not card:
		return []
	var old_value: int = card.counters.get(counter_name, 0)
	if old_value == new_value:
		return []
	if new_value <= 0:
		card.counters.erase(counter_name)
	else:
		card.counters[counter_name] = new_value
	return [GameEvent.counter_changed(card_id, counter_name, old_value, new_value)]
