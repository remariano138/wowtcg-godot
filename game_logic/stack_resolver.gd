class_name StackResolver
extends RefCounted

# Priority and chain (interrupt stack) management — rule 410.
#
# Entry points (called by both Human input and AI — same API for both):
#   submit_action(state, action, db) — propose an action; pushes to chain if legal
#   pass_priority(state, db)         — pass; resolves top of chain when all pass
#
# Architecture invariants (same as GameLogic primitives):
#   - Never touches Godot nodes or the event bus
#   - Returns Array[GameEvent]; caller emits
#   - All state mutations go through GameLogic primitives where possible
#
# Rule 410 summary implemented here:
#   - Proposer KEEPS priority after adding to chain (410.1).
#   - All players pass in succession → topmost link resolves → turn player
#     gets priority in a new window (410.4a).
#   - Chain empty + all pass → window closes, phase advances (410.4b).
#   - PPP (pre-priority processing, 410.5-410.6) is stubbed — will be
#     filled in when we implement fatal-damage destruction, uniqueness
#     checks, etc.


# ── Entry points ───────────────────────────────────────────────────────────────

static func submit_action(state: GameState, action: PendingAction,
		db = null) -> Array[GameEvent]:
	if not can_submit(state, action, db):
		return []

	var events: Array[GameEvent] = []

	# Rule 409.1 / 412.1a: card moves from hand to chain on submission.
	# Resource costs are paid at submission time (before chain), not at resolution.
	match action.action_type:
		"play_ally", "play_instant", "play_ability", "play_equipment":
			var card_id: String = action.params.get("card_id", "")
			if card_id != "":
				# Remember where the card came from so a retraction puts it
				# back there (Dramla: a graveyard play returns to the graveyard).
				var from_card := state.get_card(card_id)
				if from_card and from_card.zone_id.ends_with("_graveyard"):
					action.params["_from_zone"] = from_card.zone_id
				events.append_array(GameLogic.move_card(state, card_id, "chain"))
				# Nature's Swiftness: "you pay (5) less to play your next card this
				# turn." The discount is read by _pay_cost's get_play_cost below,
				# then consumed here, because the play cost is paid on chain entry
				# (412.2). Stashing the spent amount on the action lets retract_last
				# put it back (and recompute the refund at the discounted cost); a
				# card that RESOLVES — or fizzles — keeps it spent: it was played.
				var ncd_ps := state.players.get(action.source_player) as PlayerState
				var ncd_spent: int = ncd_ps.next_card_cost_mod if ncd_ps else 0
				# Magiskull Cuffs' grant is restricted to "your next ABILITY", so a
				# card of another type must neither benefit from it (GameState's
				# _next_card_discount makes the same check) nor consume it — the
				# grant waits for a matching card, or expires with the turn.
				if ncd_spent != 0 and ncd_ps and ncd_ps.next_card_cost_mod_type != "":
					var ncd_def := db.get_def(state.get_card(card_id).card_def_id) as CardDef if db else null
					if not ncd_def or not GameState.discount_type_matches(ncd_def, ncd_ps.next_card_cost_mod_type):
						ncd_spent = 0
				# Shield Bash: "You may exhaust one of your Shields RATHER THAN
				# pay [the] cost." An ALTERNATIVE cost, so it replaces _pay_cost
				# entirely — and, being an exhaust rather than a destroy, it is
				# undoable, so the announcement stays retractable.
				var alt_shield: String = action.params.get("alt_cost_id", "")
				if alt_shield != "" and state.is_in_play(alt_shield):
					events.append_array(GameLogic.exhaust_card(state, alt_shield))
					ncd_spent = 0   # no resource cost was paid, so none was discounted
				else:
					events.append_array(_pay_cost(state, card_id, action.source_player, db,
						int(action.params.get("x_value", 0))))
				if ncd_spent != 0 and ncd_ps:
					ncd_ps.next_card_cost_mod = 0
					action.params["_next_card_cost_mod"] = ncd_spent
					action.params["_next_card_cost_mod_type"] = ncd_ps.next_card_cost_mod_type
					ncd_ps.next_card_cost_mod_type = ""
					events.append(GameEvent.next_card_discount_spent(
						action.source_player, card_id, ncd_spent))
				# Sever the Cord: "As an additional cost to play [this], destroy an
				# ally in your party." Paid HERE, on chain entry (412.2) — not at
				# resolution like the activated-power sacrifice_ally cost. The
				# opponent may still answer the link (bounce or kill the target),
				# and the sacrifice has been spent for nothing; that asymmetry is
				# the card. Because a destroyed ally can't be un-destroyed, the
				# announcement is marked non-retractable (see can_retract).
				var sac_def := db.get_def(state.get_card(card_id).card_def_id) as CardDef if db else null
				if sac_def and play_cost_sacrifices_ally(sac_def):
					var sac_id: String = action.params.get("sacrifice_id", "")
					if sac_id != "" and state.is_in_play(sac_id):
						events.append_array(
							_destroy_card_trigger(state, sac_id, card_id, db))
					action.params["_cost_paid_irreversibly"] = true
				# Dark Pact: "As an additional cost to play Dark Pact, destroy one
				# of your Pets." Same announcement-time (412.2) sacrifice as Sever
				# the Cord, but the destroyed card IS the whole point rather than
				# a cost alongside a separate target — its printed cost is read
				# back at resolution (the CardInstance survives in the graveyard)
				# to size the draw.
				if sac_def and play_cost_sacrifices_pet(sac_def):
					var pet_sac_id: String = action.params.get("sacrifice_id", "")
					if pet_sac_id != "" and state.is_in_play(pet_sac_id):
						events.append_array(
							_destroy_card_trigger(state, pet_sac_id, card_id, db))
					action.params["_cost_paid_irreversibly"] = true
				# Life Tap: "As an additional cost to play Life Tap, put 2 damage
				# on your hero." Sever the Cord's announcement-time (412.2) cost
				# paid in HEALTH instead of a body — nothing is announced (the
				# card names your hero), so there is no pick to validate here.
				# Rule 405.3: PUT damage, so GameLogic.put_damage is the right
				# primitive — unpreventable, watcher-silent, capped at exactly
				# fatal. Exactly fatal is legal and ends the game, and a hero's
				# death is state-based rather than a destruction, so the check is
				# run here (check_destroyed deliberately refuses to move a hero).
				# Non-retractable: healing is not un-paying.
				if sac_def and play_cost_puts_damage_on_hero(sac_def):
					var lt_ps := state.players.get(action.source_player) as PlayerState
					var lt_hero: String = lt_ps.hero_instance_id if lt_ps else ""
					if lt_hero != "":
						events.append_array(GameLogic.put_damage(state, lt_hero,
							play_cost_hero_damage_amount(sac_def), db))
						events.append_array(
							_hero_state_based_death(state, action.source_player, db))
					action.params["_cost_paid_irreversibly"] = true
				# Eviscerate: "As an additional cost to play Eviscerate, remove up
				# to five Combo cards in your graveyard from the game." Sever the
				# Cord's announcement-time (412.2) cost paid in graveyard CARDS,
				# announced as `cost_ids` — its own pick, because the effect's
				# board target rides `target_id`. "Up to" includes zero, so this
				# can never make the card unplayable. Each pick is re-checked here
				# rather than trusted, and the COUNT is captured onto the action
				# because resolution can no longer see the cards (Mezzik
				# Darkspark's `_sac_atk`). A card removed from the game can't be
				# put back, so the announcement is non-retractable.
				if sac_def and not play_cost_rfg_graveyard_spec(sac_def).is_empty():
					var ev_removed := 0
					for ev_id: String in action.params.get("cost_ids", []):
						var ev_card := state.get_card(ev_id)
						if not ev_card:
							continue
						var ev_zone := state.zones.get(ev_card.zone_id) as Zone
						if not ev_zone or ev_zone.zone_type != "graveyard":
							continue
						events.append_array(GameLogic.move_card(
							state, ev_id, ev_card.owner + "_rfg"))
						events.append(GameEvent.card_removed_from_game(
							ev_id, action.source_player))
						ev_removed += 1
					action.params["_gy_cost_removed"] = ev_removed
					action.params["_cost_paid_irreversibly"] = true
				# Stat tracking: a card was played from hand (excludes resources,
				# which are a separate branch below). See StatTracker.
				events.append(GameEvent.card_played(action.source_player, card_id))
		"propose_combat":
			# Rule 600.3 (Winter's Grasp): "…unless their controller pays (1) for
			# each attacker." The CR calls this "an additional cost to adding an
			# effect to the chain proposing that character as an attacker", so it
			# is paid HERE, on chain entry, with every other 412.2 cost. Unlike
			# Sever the Cord's sacrifice it is refundable (resources can be
			# un-exhausted), so the announcement stays retractable. A proposal
			# that FIZZLES at the 601.3 re-check keeps the tax paid — a cost is
			# not refunded because the link did nothing.
			var atk_tax := attack_tax(state, action.params.get("attacker_id", ""),
					action.params.get("defender_id", ""), db)
			if atk_tax > 0:
				events.append_array(_pay_resources(state, action.source_player, atk_tax, db))
				action.params["_attack_tax"] = atk_tax
				events.append(GameEvent.make("attack_tax_paid", {
					"player":      action.source_player,
					"attacker_id": action.params.get("attacker_id", ""),
					"amount":      atk_tax,
				}))
		"place_resource":
			var card_id: String = action.params.get("card_id", "")
			if card_id != "":
				# The card is placed face down as it goes ON the chain (412.1a),
				# not when it resolves: it is hidden information from the moment
				# it leaves the hand, and a UI that renders the chain link from
				# state would otherwise show its face to both players.
				var res_card := state.get_card(card_id)
				if res_card:
					res_card.face_down = not bool(action.params.get("face_up", false))
				events.append_array(GameLogic.move_card(state, card_id, "chain"))
			var ps := state.players.get(action.source_player) as PlayerState
			if ps:
				ps.resource_placed_this_turn = true
		"use_quest":
			# Pay the quest's resource cost from the player's resource row.
			# The quest itself does NOT exhaust — it flips face-down on resolution
			# (or was already destroyed here as its cost, see below).
			var quest_id: String = action.params.get("quest_id", "")
			if quest_id != "" and db:
				var q_card := state.get_card(quest_id)
				if q_card:
					var def := db.get_def(q_card.card_def_id) as CardDef
					if def:
						# Lazy Peons: "Exhaust Lazy Peons to complete this
						# quest." A 412.2 cost like the ally exhaust below, paid
						# BEFORE the resource cost so the quest can never end up
						# paying for its own completion. Refundable, so unlike
						# Into the Maw of Madness the announcement stays
						# retractable.
						if quest_cost_exhausts_self(def):
							events.append_array(GameLogic.exhaust_card(state, quest_id))
						events.append_array(_pay_resources(state, action.source_player, max(def.cost, 0) as int, db))
						# Rule 412.2: the "exhaust N allies" extra cost (The Love
						# Potion) is paid on chain entry too, so the same allies
						# can't pay for two announcements at once. Refunded by
						# retract_last if the completion is taken back.
						if get_quest_ally_exhaust_requirement(def) > 0:
							for aid in action.params.get("ally_ids", []):
								events.append_array(GameLogic.exhaust_card(state, str(aid)))
						# "Destroy this quest to complete it" (Into the Maw of
						# Madness) is a 412.2 cost too, so the quest hits the
						# graveyard NOW and only the reward rides the chain: an
						# opponent who interrupts the link cancels the draw and
						# the cost stays paid. Un-destroying is impossible, so
						# the announcement can't be taken back (can_retract).
						if quest_cost_destroys_self(def):
							events.append_array(_destroy_card_trigger(
									state, quest_id, quest_id, db))
							action.params["_cost_paid_irreversibly"] = true
		"use_ally_power":
			# Pay the ally power's resource cost at submission time, same as play_ally.
			var ap_card_id: String = action.params.get("card_id", "")
			if ap_card_id != "" and db:
				var ap_card := state.get_card(ap_card_id)
				var ap_def  := action_power_def(state, action.params, db) if ap_card else null
				var ap_data := _ally_activated_power(ap_def) if ap_def else {}
				var ap_cost := power_resource_cost(ap_data,
					int(action.params.get("x_value", 0)))
				if ap_cost > 0:
					events.append_array(_pay_resources(state, action.source_player, ap_cost, db))
				# Rule 412.2: the [Activate] tap symbol, the once-per-turn mark and
				# the "exhaust your hero" extra cost are paid HERE, on chain entry —
				# not at resolution. Deferring them left the source and the hero
				# READY while the power sat on the chain, so a second copy of the
				# same power (or Rod of the Ogre Magi + The Hammer of Grace off one
				# hero) validated and both resolved off a single exhaust.
				events.append_array(_pay_activate_costs(state, ap_card_id,
					action.source_player, ap_data))
				# Rule 707.1e: the sacrifice-style costs are part of ANNOUNCEMENT too —
				# paid here, before the link is added (707.1f). Paying them at
				# resolution left a source visibly in play with its own "destroy this"
				# power on the chain, and let an opponent waste removal on a body that
				# was already committed to dying.
				events.append_array(_pay_sacrifice_costs(state, ap_card_id,
					action, ap_data, db))
		"activate_power":
			# Pay the hero power's resource cost; mark power as used.
			var hero_id: String = action.params.get("hero_id", "")
			if hero_id != "" and db:
				var h_card := state.get_card(hero_id)
				if h_card:
					var def := db.get_def(h_card.card_def_id) as CardDef
					if def and def.cost > 0:
						events.append_array(_pay_resources(state, action.source_player, def.cost, db))
					elif def and _power_effect_is(def, "heal_x_from_target"):
						var x_val: int = action.params.get("x_value", 0)
						if x_val > 0:
							events.append_array(_pay_resources(state, action.source_player, x_val, db))
					elif def and _power_effect_is(def, "radak_pet_sacrifice"):
						# Pay X resources and destroy the chosen Pet as costs.
						var pet_id: String = action.params.get("pet_id", "")
						var x_val: int = action.params.get("x_value", 0)
						if x_val > 0:
							events.append_array(_pay_resources(state, action.source_player, x_val, db))
						if pet_id != "" and state.is_in_play(pet_id):
							events.append_array(_destroy_card_trigger(state, pet_id, hero_id, db))
			var ps := state.players.get(action.source_player) as PlayerState
			if ps:
				ps.has_used_hero_power = true
			events.append(GameEvent.hero_power_used(action.source_player, hero_id))
		"choose_enter_play_target":
			# Rule 501.1 / 410: the enter-play trigger's target is chosen AS it goes
			# on the chain; a real priority window then opens so the opponent can
			# respond (e.g. sacrifice the targeted ally to its own power before Ghank
			# destroys it). Capture the effect onto the chain link and CLEAR the
			# pending marker NOW — leaving it set would make can_submit's guard
			# (see below) block every response, collapsing the window (the bug this
			# fixes; identical in spirit to the old Searing Totem no-window issue).
			# _resolve_choose_enter_play_target reads the effect from here, not state.
			action.params["_effect_dict"] = state.pending_enter_play_effect.duplicate()
			state.pending_enter_play_effect = {}
			# The choice may have been answered off-priority (can_submit lets its
			# owner do that — an Instant Ally's trigger resolves with priority
			# already handed back to the turn player). Whoever adds a link holds
			# priority afterwards (410.1), so move it here rather than leaving the
			# window open for a player who has nothing to respond to yet.
			state.priority_player = action.source_player

	state.pending_actions.push_back(action)
	state.consecutive_passes = 0
	# Rule 410.1: proposer keeps priority (NOT flipped to opponent).

	var proposed_payload := {
		"action_type": action.action_type,
		"player":      action.source_player,
		"card_id":     action.params.get("card_id", ""),
		"face_up":     action.params.get("face_up", true),
		"attacker_id": action.params.get("attacker_id", ""),
		"defender_id": action.params.get("defender_id", ""),
	}
	events.append(GameEvent.make("action_proposed", proposed_payload))

	# Rule 412.1a: the card is PLAYED as it is announced onto the chain — so
	# everything watching a play fires HERE, not at the played card's resolution.
	# Rule 412.1: PLAYING a card is announcing an ally, an ability or an
	# equipment onto the chain. Placing a resource is explicitly NOT a play
	# (412.1b) and completing a quest is using a power, so neither is here.
	# Mind Control ("when you play a CARD") is what widened this past the two
	# ability types — the Form break below stays ability-only, since its printed
	# text says "a non-Feral ABILITY".
	if db and action.action_type in ["play_instant", "play_ability",
			"play_ally", "play_equipment"]:
		var played := state.get_card(action.params.get("card_id", ""))
		var played_def: CardDef = null
		if played:
			played_def = db.get_def(played.card_def_id) as CardDef
		if played_def:
			# Forms: "Destroy this card when you play a non-Feral ability"
			# (Shadowform's inverted condition too). The destroy is immediate —
			# see data/rules_deviations.md "Form break timing".
			if action.action_type in ["play_instant", "play_ability"]:
				var break_events := _check_form_break_ability(
					state, action.source_player, played_def, db)
				if not break_events.is_empty():
					# A destroyed Form can't be un-destroyed, so the announcement
					# can no longer be taken back (Sever the Cord's mark).
					action.params["_cost_paid_irreversibly"] = true
				events.append_array(break_events)
			# Spiritual Healing: "When you play a Holy ability, …". Per 708.1 the
			# effect goes on the chain during this same PPP, i.e. ON TOP of the
			# card that triggered it — so it resolves FIRST, and survives that
			# card being interrupted (711).
			collect_play_triggers(state, played_def, action.source_player, db)
			events.append_array(advance_play_triggers(state, db))
	return events


# Uniqueness (414.3 slots / 414.3a Unique names / 414.3b Pets and Form-Aspect
# tags) is a STATE-based condition: it asks what a player controls in play, not
# how it got there. So instead of a check bolted onto each effect that puts a
# card into play, GameLogic.move_card queues every card that arrives in a play
# ROW and this drains the queue — one mechanism covering a card resolving off the
# chain, a token being minted, an enter-play effect, and a control change
# (Infernal, Nyn'jah's steal and the reversion when she leaves play).
#
# Drained at the priority gate, which is the state-based-check moment: nothing
# can happen between a violation appearing and the next call here. A choice
# already pending stops the drain — the queue keeps its entries and is looked at
# again once that choice resolves, so several violations queue up and are
# answered one at a time.
static func drain_uniqueness_checks(state: GameState, db = null) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if not db:
		return events
	while not state.pending_uniqueness_ids.is_empty():
		if state.pending_pet_sacrifice_player != "" \
				or state.pending_equip_sacrifice_player != "" \
				or state.pending_unique_sacrifice_player != "" \
				or state.pending_form_sacrifice_player != "":
			break
		var card_id: String = state.pending_uniqueness_ids.pop_front()
		# Each check is self-guarding (wrong card type / no violation → no
		# events), so the queue carries no per-card knowledge of which rule
		# could possibly apply to what.
		events.append_array(_check_equipment_uniqueness(state, card_id, db))
		events.append_array(_check_unique_uniqueness(state, card_id, db))
		events.append_array(_check_form_uniqueness(state, card_id, db))
	# Wielding (406 / 414.3b / 414.3c) and PETS (414.3b) are per-PLAYER questions,
	# not per-card ones: rule 406.2b makes a board violate when the hero LOSES a
	# wielding keyword, and a conditional pet-capacity source (Goldenmoon) makes
	# one when it LEAVES play — nothing entered play in either case, so no queue
	# entry exists to hang the check on. The rulebook's own 414.1 example is
	# exactly that: Goldenmoon takes fatal damage, and destroying her is what puts
	# the surviving pets over capacity. Asked unconditionally here instead — the
	# drain IS the state-based moment, and both scans are cheap and self-guarding
	# (a pet ARRIVING is covered too: it queues its id, and this sweep runs in the
	# same call).
	for pid in state.players:
		if state.pending_pet_sacrifice_player != "" \
				or state.pending_equip_sacrifice_player != "" \
				or state.pending_unique_sacrifice_player != "" \
				or state.pending_form_sacrifice_player != "":
			break
		events.append_array(check_wielding(state, pid, db))
		events.append_array(check_pets(state, pid, db))
	return events


static func pass_priority(state: GameState, db = null) -> Array[GameEvent]:
	# The drain brackets the pass: leading, to catch anything a direct-call
	# choice queued since the last gate; trailing, because the resolution this
	# pass may have triggered is where cards usually enter play — which keeps the
	# prompt in the same call as the play that caused it, exactly as the old
	# per-resolution checks did.
	var events: Array[GameEvent] = []
	events.append_array(revalidate_death_trigger(state, db))
	events.append_array(drain_plague_queue(state, db))
	events.append_array(drain_uniqueness_checks(state, db))
	events.append_array(drain_state_based_deaths(state, db))
	events.append_array(drain_attachment_host_checks(state, db))
	events.append_array(_pass_priority(state, db))
	events.append_array(drain_uniqueness_checks(state, db))
	events.append_array(drain_state_based_deaths(state, db))
	events.append_array(drain_attachment_host_checks(state, db))
	return events


# Rule 410.6c: during PPP, each attachment checks whether it is still attached
# to a host matching its ATTACH DESCRIPTION (400.6). If not, the game destroys
# it. This is separate from 400.5, which is about a host LEAVING play — here the
# host is still in play but has stopped matching.
#
# The case that made this necessary is the one the errata calls out by name:
# "You can Polymorph a Totem, but the Polymorph is destroyed by the game during
# PPP before the next player gets priority." A Totem is an ally only BECAUSE OF
# A POWER (305.3a — "totems are ability allies"), so blanking its text box
# (700.3) stops it being an ally, Polymorph's "attach to target ally" no longer
# matches, and the Polymorph goes to its owner's graveyard. Net effect: a wasted
# card and one round of the totem being unable to attack, after which it gets
# its powers back. Nothing else in the pool can currently stop matching its
# description this way, so this sweep is a no-op on every other board.
#
# Drained at the priority gate beside the uniqueness queue and the state-based
# deaths, so nobody can act in between.
static func drain_attachment_host_checks(state: GameState, db = null) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if not db:
		return events
	for att in state.cards_in_zone("attached").duplicate():
		if att.attached_to == "":
			continue
		if _attach_host_matches(state, att, db):
			continue
		events.append_array(_destroy_card_trigger(
			state, att.instance_id, att.attached_to, db))
	return events


# Does this attachment's host still match its attach description (400.6)?
# Unknown or unrestricted descriptions answer TRUE — this sweep exists to catch
# a host that has genuinely stopped qualifying, never to second-guess a target
# that was legal when it was announced.
static func _attach_host_matches(state: GameState, att: CardInstance, db) -> bool:
	var host := state.get_card(att.attached_to)
	if not host or not state.is_in_play(att.attached_to):
		return true   # 400.5 handles a host that left play; not this sweep's job.
	var att_def := db.get_def(att.card_def_id) as CardDef
	if not att_def:
		return true
	var parts := attach_parts(att_def)
	var kind: String = parts[1].strip_edges() if parts.size() > 1 else ""
	match kind:
		"ally", "opposing_hero_or_ally", "hero_or_ally", "friendly_hero_or_ally":
			# A hero always qualifies where heroes are allowed.
			if _is_hero(state, host.instance_id):
				return kind != "ally"
			return _is_ally_by_powers(state, host.instance_id, db)
		_:
			return true


# "Is this card an ally?", asked the way 410.6c has to ask it — through the
# card's CURRENT powers rather than its zone.
#
# An ally_row card whose printed card type is Ally is an ally whatever happens
# to its text box: the Polymorph errata is explicit that "Polymorph doesn't
# change or remove the attached ally's card type". A TOTEM is different — its
# printed type is Ability and it is an ally only by the power that says so
# (305.3a) — so a blanked one stops being one.
static func _is_ally_by_powers(state: GameState, card_id: String, db) -> bool:
	if not _is_ally(state, card_id):
		return false
	var card := state.get_card(card_id)
	var printed := db.get_def(card.card_def_id) as CardDef if card else null
	if not printed:
		return false
	if printed.card_type == "Ally":
		return true
	return is_totem_def(state.effective_def(card_id, db))

# Rule 118.4 / 704: an in-play ally at 0 or fewer health is destroyed by the
# game, whatever put it there. Damage and destroy effects already run their own
# check at the moment they land, and a card LEAVING play sweeps the boards it
# was buffing (`_check_aura_loss_deaths`). This is the catch-all for the routes
# neither covers — a conditional max-health grant switching OFF while the card
# sits there: Kailis Truearc's `buff_while_party_size` ends the moment the party
# drops below four, and the ally that took it there may have been bounced,
# exiled or taken by a control change rather than destroyed.
#
# Drained at the priority gate, the same state-based-check moment the uniqueness
# queue uses, so nothing can act between the grant lapsing and the death. Cards
# at full effective health are untouched, so this is a no-op in the overwhelming
# majority of passes.
static func drain_state_based_deaths(state: GameState, db = null) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if not db:
		return events
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_ally_row"):
			# Only a card carrying DAMAGE can die this way. A card whose max
			# health is 0 to begin with (a Totem def with no health column) was
			# never reduced to 0 by anything and must not be swept off the board.
			if card.damage_taken > 0 \
					and state.get_current_hp(card.instance_id, db) <= 0:
				events.append_array(
					_check_destroyed_trigger(state, card.instance_id, "", db))
		# A HERO can die this way too, and it ends the game. Last Stand ("Ongoing:
		# Your hero has +20 health") is the case: losing the aura shrinks the
		# hero's max health under the damage it is already carrying, with nothing
		# having been destroyed and no damage dealt. The ally loop above cannot
		# see it — a hero is not in the ally_row — and check_destroyed
		# deliberately refuses to move a hero, so the game_over must be emitted
		# here, exactly as _destroy_card_trigger does for an explicit destroy.
		events.append_array(_hero_state_based_death(state, pid, db))
	return events


# Is this player's hero at 0 or fewer effective health with nothing having
# destroyed it? Returns the game_over that state-based death produces (102.1a),
# or [] when the hero is fine. Shared by drain_state_based_deaths (the priority
# gate) and _check_aura_loss_deaths (a max-health aura's source leaving play).
# The damage guard mirrors the ally sweep's: only a hero actually CARRYING
# damage can die this way, so a hero whose def somehow reads 0 max health is
# never swept off the board.
static func _hero_state_based_death(state: GameState, player_id: String,
		db) -> Array[GameEvent]:
	var ps := state.players.get(player_id) as PlayerState
	if not ps or ps.hero_instance_id == "" or not state.is_in_play(ps.hero_instance_id):
		return []
	var hero := state.get_card(ps.hero_instance_id)
	if not hero or hero.damage_taken <= 0:
		return []
	if state.get_current_hp(ps.hero_instance_id, db) > 0:
		return []
	var winner := _other_player(state, player_id)
	return [GameEvent.game_over(winner, player_id)]


static func _pass_priority(state: GameState, db = null) -> Array[GameEvent]:
	# A pending enters-play target choice (Bhenn, Taz'dingo, Sister Rot…) must be
	# answered — submitted via choose_enter_play_target, or declined via
	# decline_enter_play_effect where the effect is optional — before priority can
	# move. can_submit already blocks every other action; without this, a pass
	# would still flip priority away from the player who owes the choice (and the
	# scene's drain loop would bounce passes around it).
	if not state.pending_enter_play_effect.is_empty():
		return []
	# A pending discard-or-give-control choice (Infernal) must be resolved via
	# choose_control_discard / decline_control_discard before priority can move.
	if state.pending_control_discard_player != "":
		return []
	# Nightbloom's optional "put a card from your hand into your resource row"
	# choice — resolve it via choose_hand_resource / decline_hand_resource.
	if state.pending_resource_place_player != "":
		return []
	# Seraph the Exalted's mandatory "put an ally card from your hand into play"
	# choice — resolve it via choose_hand_play() before priority can move.
	if state.pending_hand_play_player != "":
		return []
	# A pending reveal-and-pick choice is mandatory — resolve it via
	# choose_reveal_pick() before priority can move.
	if state.pending_reveal_pick_player != "":
		return []
	# A pending strike decision (602.1 / 602.3) must be resolved via
	# choose_strike() before priority can move.
	if state.pending_strike_player != "":
		return []
	# A pending ready-on-attack decision (Windseer Tarus) must be resolved via
	# choose_ready_on_attack() before priority can move.
	if state.pending_ready_player != "":
		return []
	# A pending ready-on-strike decision (Windfury Weapon) must be resolved via
	# choose_ready_on_strike() before priority can move.
	if state.pending_strike_ready_player != "":
		return []
	# A pending Green Whelp Armor bounce decision must be resolved via
	# choose_whelp_bounce() before priority can move.
	if state.pending_whelp_bounce_player != "":
		return []
	# Vestia Abiectus: the optional return must be answered via
	# choose_vestia_return() before priority can move (a conclusion point, not a link).
	if state.pending_vestia_return_player != "":
		return []
	# Helwen's optional ready must be answered via choose_stay_exhausted()
	# before priority can move (501.1a — a ready-step choice, not a link).
	if state.pending_ready_choice_player != "":
		return []
	# A pending Feral Rage draw offer must be resolved (or declined) via
	# choose_feral_rage() before priority can move.
	if state.pending_feral_rage_player != "":
		return []
	# The Shatterer's two points (the victim's payment, then the striker's pick)
	# must be answered via choose_weapon_break_pay() / choose_weapon_break()
	# before priority can move.
	if state.pending_weapon_break_payer != "" \
			or state.pending_weapon_break_chooser != "":
		return []
	# 708.1b: no player gets priority until every waiting triggered effect has
	# been added to the chain, so the ordering choice blocks passing outright.
	if state.pending_trigger_order_player != "":
		return []
	# Wisp's "you may pay (1)" offer must be resolved (or declined) via
	# choose_gy_return() before priority can move.
	if state.pending_gy_return_player != "":
		return []
	# Forbidden Knowledge replaced a draw: the pick must be made via
	# choose_forbidden_pick() before priority can move.
	if state.pending_fk_pick_player != "":
		return []
	# A pending Track Humanoids look must be resolved via
	# choose_track_placement() before priority can move.
	if state.pending_track_look_player != "":
		return []
	# A pending Stoneform destroy choice must be resolved via
	# choose_stoneform_destroy() before priority can move.
	if state.pending_stoneform_player != "":
		return []
	# A pending upkeep (Rain of Fire: "pay (4) or destroy Rain of Fire") must be
	# resolved via choose_upkeep() before priority can move.
	if state.pending_upkeep_player != "":
		return []
	# A pending Galway Steamwhistle weapon-ready pick must be resolved via
	# choose_weapon_ready() before priority can move.
	if state.pending_weapon_ready_player != "":
		return []
	# A pending Form pay-return decision must be resolved via
	# choose_form_return() before priority can move.
	if state.pending_form_return_player != "":
		return []
	# A pending start-of-turn trigger target choice (Searing Totem) must be
	# resolved via choose_trigger_target() before priority can move.
	if state.pending_trigger_target_player != "":
		return []
	# A pending death-triggered target choice (Boneshanks) must be resolved via
	# choose_death_target() before priority can move.
	if state.pending_death_target_player != "":
		return []
	# A pending Operation Recombobulation fetch must be resolved (or declined) via
	# choose_recombobulation() before priority can move.
	if state.pending_recomb_player != "":
		return []
	# A pending Circle of Life deck search must be resolved (or declined) via
	# choose_circle_of_life() before priority can move.
	if state.pending_circle_player != "":
		return []
	# A pending Herod's Shoulder deck search must be resolved (or declined) via
	# choose_deck_search_to_top() before priority can move.
	if state.pending_deck_search_player != "":
		return []
	# A pending armor-prevention decision (717.2c) must be resolved via
	# choose_prevention() before priority can move.
	if state.pending_prevention_player != "":
		return []
	# A pending quest reward choice (Hidden Enemies etc.) or one of its
	# sub-choices must be resolved via the choose_quest_* calls first.
	if _quest_choice_pending(state):
		return []
	# Psychic Scream: each opponent's bounce picks are a direct-call point.
	if state.pending_scream_player != "":
		return []
	# Shield Bash: the optional interrupt choice must be answered first.
	if state.pending_shield_interrupt_player != "":
		return []
	# Rule 600.2: a character that "must attack this turn if able" locks its
	# controller's sorcery-speed pass — they can't pass priority while the chain
	# is empty during their non-combat action phase if they could legally propose
	# a combat with it. Not an ordering rule: everything else is still open to
	# them in any order, they simply can't leave the phase with the attack
	# unmade. Checked live, so exhausting/killing/freezing the character — or
	# leaving it no legal defender — lifts the lock by itself.
	if must_attack_blocks_pass(state, state.priority_player, db):
		return []
	state.consecutive_passes += 1
	var events: Array[GameEvent] = []

	# All players passed in succession.
	if state.consecutive_passes >= 2:
		if state.pending_actions.is_empty():
			# Safety: can't close the window while an enters-play effect needs a target.
			if not state.pending_enter_play_effect.is_empty():
				state.consecutive_passes = 0
				state.priority_player    = _pending_effect_controller(state)
				return []   # stall — scene must handle enter_play_target_required
			# Rule 602.1/602.3: combat window transitions take priority over phase advance.
			state.consecutive_passes = 0
			state.priority_player    = state.turn_player
			# Rule 602.1 / 602.3 / 708.1: combat triggered effects are drained one
			# at a time, exactly like start-of-turn triggers. The chain is empty
			# and everyone has passed, so the link that was on it has fully
			# resolved — announce the next trigger and keep the WINDOW open rather
			# than moving on to the protect point / conclusion.
			if (state.combat_attack_window or state.combat_defend_window) \
					and not state.pending_combat_triggers.is_empty():
				var next_combat := advance_combat_triggers(state, db)
				if not next_combat.is_empty():
					events.append_array(next_combat)
					return events
			if state.combat_attack_window:
				state.combat_attack_window = false
				events.append_array(_close_attack_window(state, db))
				return events
			if state.combat_defend_window:
				state.combat_defend_window = false
				# Rule 717.2c: as the combat damage packets would land, each hero's
				# controller may exhaust DEF armor first. The conclusion runs from
				# choose_prevention once every armor decision is made.
				var prevention := _combat_prevention_offers(state, db)
				if not prevention.is_empty():
					events.append_array(_open_prevention(state, prevention, "combat"))
					return events
				events.append_array(_do_combat_conclusion(state, db))
				return events
			# NOTE: start-of-turn triggers are NOT re-drained here. Per 708.1a/b
			# every one of them went on the chain in a single PPP back in
			# _enter_ready, before anybody got priority, so an empty chain here
			# really does mean the ready step is over. (This used to announce
			# them one at a time — see data/rules_deviations.md, where that is
			# now recorded as RESOLVED.)

			# Rule 410.4b: chain empty → window closes, phase advances.
			_clear_damage_prevention(state)   # window over — unspent block expires
			events.append(GameEvent.make("priority_window_closed", {
				"phase": state.phase,
			}))
			return events

		# Rule 410.4a: topmost link resolves; turn player gets priority.
		# Damage inside the resolution goes through the packet pipeline
		# (defer_packets) — a preventable hero packet opens the prevention
		# point mid-resolution and the packets land from choose_prevention.
		var top: PendingAction = state.pending_actions.pop_back()
		state.consecutive_passes = 0
		# PPP stub: in a future phase, run pre-priority checks (410.5) here
		# before the turn player gets priority post-resolution.
		# UI-only breadcrumb: which card this link belongs to, so a choice the
		# resolution opens (a reveal, a deck search) can name its origin.
		events.append(GameEvent.make("link_resolving", {
			"action_type": top.action_type,
			"source_id":   link_source_id(top),
		}))
		var before_resolve := events.size()
		events.append_array(_resolve(state, top, db))
		# A link that resolved into NOTHING must still announce itself. Callers
		# that drive the game off the returned events — the playtest scene's drain
		# loop breaks on an empty array — otherwise see "nothing happened" and
		# stop, parking priority on whoever owes the next pass with nothing left
		# to re-drive them (a hard freeze). Every fizzle path is covered here, so
		# a new effect cannot reintroduce it.
		if events.size() == before_resolve:
			events.append(GameEvent.make("action_fizzled", {
				"action_type": top.action_type,
				"card_id":     top.params.get("card_id", ""),
				"reason":      "resolved_with_no_effect",
			}))
		state.priority_player = state.turn_player
		# Rule 708.1: play triggers are drained one at a time like the other two
		# queues, but the chain is NOT empty while they drain (the card that
		# triggered them is still on it), so the next one is announced here —
		# right after a link resolves — rather than in the chain-empty branch.
		if not state.pending_play_triggers.is_empty():
			events.append_array(advance_play_triggers(state, db))
		# A pending enters-play target choice is a MANDATORY choice belonging to
		# the effect's controller — hand priority there so the choice can be
		# submitted (can_submit blocks everything else anyway). Matters when the
		# effect's controller is NOT the turn player (e.g. a combat instant like
		# Quick Strike played by the defending player during a combat window).
		if not state.pending_enter_play_effect.is_empty():
			state.priority_player = _pending_effect_controller(state)
		return events

	# Not yet all passed — pass priority clockwise (2-player: flip).
	state.priority_player = _other_player(state, state.priority_player)
	events.append(GameEvent.make("priority_passed", {
		"player": state.priority_player,
	}))
	return events


# ── Validation ─────────────────────────────────────────────────────────────────

static func can_submit(state: GameState, action: PendingAction,
		db = null) -> bool:
	# Pending enters-play target choice blocks everything except resolving it.
	# The choice is owed by the ENTERING ALLY'S CONTROLLER, who is not necessarily
	# the priority player: an Instant Ally (Bhenn Checks-the-Sky) flashed in during
	# the opponent's turn resolves with priority handed back to the turn player,
	# and every other action — including a pass, blocked in _pass_priority — is
	# locked out until this is answered. Requiring priority here would therefore
	# deadlock the game: nothing could be submitted and nobody could pass. So the
	# owed player may answer it whenever it is pending, and submit_action moves
	# priority to them as the link goes on the chain (see there).
	var owes_enter_play := not state.pending_enter_play_effect.is_empty()
	if owes_enter_play:
		if action.action_type != "choose_enter_play_target":
			return false
		if action.source_player != pending_enter_play_controller(state):
			return false

	# Must be the acting player's priority — except for the choice above, which
	# its owner may answer off-priority (that is the whole point of the block).
	if not owes_enter_play and action.source_player != state.priority_player:
		return false

	# Pet uniqueness violation blocks everything until resolved via choose_pet_sacrifice().
	if state.pending_pet_sacrifice_player != "":
		return false

	# Equipment slot uniqueness violation blocks everything until resolved via
	# choose_equipment_sacrifice().
	if state.pending_equip_sacrifice_player != "":
		return false

	# Name-based (Unique tag) uniqueness violation blocks everything until resolved
	# via choose_unique_sacrifice().
	if state.pending_unique_sacrifice_player != "":
		return false

	# Form (1) tag-count uniqueness violation blocks everything until resolved via
	# choose_form_sacrifice().
	if state.pending_form_sacrifice_player != "":
		return false

	# Form pay-return choice blocks everything until resolved via choose_form_return().
	if state.pending_form_return_player != "":
		return false

	# Infernal-style discard-or-give-control choice blocks everything until
	# resolved via choose_control_discard() / decline_control_discard().
	if state.pending_control_discard_player != "":
		return false

	# Nightbloom's optional resource placement blocks everything until resolved
	# via choose_hand_resource() / decline_hand_resource().
	if state.pending_resource_place_player != "":
		return false
	# Seraph the Exalted's mandatory hand-to-play choice blocks everything until
	# resolved via choose_hand_play().
	if state.pending_hand_play_player != "":
		return false

	# Reveal-and-pick quest reward blocks everything until resolved via
	# choose_reveal_pick().
	if state.pending_reveal_pick_player != "":
		return false

	# Strike point (602.1 / 602.3) blocks everything until resolved via choose_strike().
	if state.pending_strike_player != "":
		return false

	# Ready-on-attack point (Windseer Tarus) blocks everything until resolved via
	# choose_ready_on_attack().
	if state.pending_ready_player != "":
		return false

	# Ready-on-strike point (Windfury Weapon) blocks everything until resolved via
	# choose_ready_on_strike().
	if state.pending_strike_ready_player != "":
		return false

	# Green Whelp Armor bounce point blocks everything until resolved via
	# choose_whelp_bounce().
	if state.pending_whelp_bounce_player != "":
		return false

	# Vestia Abiectus' optional return blocks everything until answered via
	# choose_vestia_return().
	if state.pending_vestia_return_player != "":
		return false

	# Helwen's optional ready blocks everything until answered via
	# choose_stay_exhausted().
	if state.pending_ready_choice_player != "":
		return false

	# Feral Rage's draw offer blocks everything until resolved (or declined) via
	# choose_feral_rage().
	if state.pending_feral_rage_player != "":
		return false
	# The Shatterer's payment / weapon pick block everything until answered via
	# choose_weapon_break_pay() / choose_weapon_break().
	if state.pending_weapon_break_payer != "" \
			or state.pending_weapon_break_chooser != "":
		return false

	# 708.1a's ordering choice blocks everything until answered via
	# choose_trigger_order() — 708.1b, nobody acts mid-announcement.
	if state.pending_trigger_order_player != "":
		return false

	# Wisp's "you may pay (1)" offer blocks everything until resolved (or
	# declined) via choose_gy_return().
	if state.pending_gy_return_player != "":
		return false

	# Forbidden Knowledge's replaced draw blocks everything until the card is
	# picked via choose_forbidden_pick().
	if state.pending_fk_pick_player != "":
		return false

	# Track Humanoids' look blocks everything until resolved via
	# choose_track_placement().
	if state.pending_track_look_player != "":
		return false

	# Stoneform's destroy choice blocks everything until resolved via
	# choose_stoneform_destroy().
	if state.pending_stoneform_player != "":
		return false

	# Rain of Fire's upkeep ("pay (4) or destroy [this]") blocks everything until
	# resolved via choose_upkeep().
	if state.pending_upkeep_player != "":
		return false

	# Galway Steamwhistle's weapon-ready pick blocks everything until resolved
	# via choose_weapon_ready().
	if state.pending_weapon_ready_player != "":
		return false

	# Start-of-turn trigger target choice blocks everything until resolved via
	# choose_trigger_target().
	if state.pending_trigger_target_player != "":
		return false

	# Death-triggered target choice (Boneshanks) blocks everything until resolved
	# via choose_death_target().
	if state.pending_death_target_player != "":
		return false

	# Operation Recombobulation's optional graveyard fetch blocks everything until
	# resolved (or declined) via choose_recombobulation().
	if state.pending_recomb_player != "":
		return false

	# Circle of Life's optional deck search blocks everything until resolved (or
	# declined) via choose_circle_of_life().
	if state.pending_circle_player != "":
		return false

	# Herod's Shoulder's optional enter-play deck search blocks everything until
	# resolved (or declined) via choose_deck_search_to_top().
	if state.pending_deck_search_player != "":
		return false

	# Armor prevention point (717.2c) blocks everything until resolved via
	# choose_prevention().
	if state.pending_prevention_player != "":
		return false

	# Quest reward choice (Hidden Enemies etc.) and its sub-choices block
	# everything until resolved via the choose_quest_* calls.
	if _quest_choice_pending(state):
		return false

	# Psychic Scream: choose_scream_bounce() must answer first.
	if state.pending_scream_player != "":
		return false

	# Shield Bash: choose_shield_interrupt() must answer first.
	if state.pending_shield_interrupt_player != "":
		return false

	# Dramla Lifebender (FAQ): "The second power stops you from paying destroy
	# costs." Rule 403.1 — any part of a cost that would be replaced can't be
	# paid, so an ally-destroying cost whose ally would go to RFG instead makes
	# the whole announcement illegal.
	if _destroy_cost_replaced(state, action, db):
		return false

	match action.action_type:
		"play_ally":
			return _can_play_non_instant(state, action, db)
		"play_equipment":
			return _can_play_equipment(state, action, db)
		"play_ability":
			return _can_play_ability(state, action, db)
		"play_instant":
			return _can_play_instant(state, action, db)
		"place_resource":
			return _can_place_resource(state, action, db)
		"propose_combat":
			return _can_propose_combat(state, action, db)
		"use_quest":
			return _can_use_quest(state, action, db)
		"activate_power":
			return _can_activate_power(state, action, db)
		"use_ally_power":
			return _can_use_ally_power(state, action, db)
		"choose_enter_play_target":
			return _can_choose_enter_play_target(state, action, db)

	return false   # unknown action type


static func _can_play_non_instant(state: GameState, action: PendingAction,
		db = null) -> bool:
	var card_id: String = action.params.get("card_id", "")
	var card := state.get_card(card_id)
	if not card:
		return false
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone:
		return false
	if zone.zone_type == "graveyard":
		# Dramla Lifebender: "You can play ally cards from your graveyard." Only
		# while she is in play, only from your OWN graveyard; otherwise the play
		# is identical to one from hand (costs, timing — FAQ).
		if not can_play_from_graveyard(state, card_id, action.source_player, db):
			return false
	elif zone.zone_type != "hand" or card.controller != action.source_player:
		return false
	# Card must actually be an Ally — Abilities and Instants have their own action types.
	var def: CardDef = null
	if db:
		def = db.get_def(card.card_def_id) as CardDef
		if def and def.card_type != "Ally":
			return false
	# Instant Ally (e.g. Tristan Rapidstrike): the Instant tag overrides non-instant
	# timing (rule 409.1) — playable any time its controller has priority, including
	# combat windows, the opponent's turn, and in response to a non-empty chain.
	# It still resolves as a normal ally (enters the ally_row with summoning sickness,
	# which does NOT prevent protecting — 601.2a restricts attackers only).
	if def == null or not def.is_instant:
		# Rule 502.1 / 1199: non-instants require the NON-COMBAT action phase — illegal
		# during attack or defend windows even though phase == "action" and chain is empty.
		if state.phase != "action":
			return false
		if state.combat_attack_window or state.combat_defend_window:
			return false
		if state.turn_player != action.source_player:
			return false
		if not state.pending_actions.is_empty():
			return false
	# Rule 412.2: player must be able to afford the cost.
	if db and state.get_play_cost(card_id, db) > state.get_available_resources(action.source_player):
		return false
	return true


# Equipment (armor/item/weapon) — same action-phase timing as an ally, but the
# card type must be Equipment and it enters the hero row (rule 304.1 / 303.1).
# Dramla Lifebender's first power. The card must be an ALLY card in the
# player's own graveyard while that player controls an in-play Dramla.
# Totem cards (ally cards per 305.3a) are deliberately not offered — they are
# played through play_ability; see data/rules_deviations.md "Dramla Lifebender".
static func can_play_from_graveyard(state: GameState, card_id: String,
		player_id: String, db) -> bool:
	var card := state.get_card(card_id)
	if not card or not db or card.zone_id != player_id + "_graveyard":
		return false
	var def := db.get_def(card.card_def_id) as CardDef
	if not def or def.card_type != "Ally":
		return false
	return state.player_has_power_flag(player_id, GameState.DRAMLA_PLAY_FLAG, db)


static func _can_play_equipment(state: GameState, action: PendingAction,
		db = null) -> bool:
	var card_id: String = action.params.get("card_id", "")
	var card := state.get_card(card_id)
	if not card:
		return false
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand":
		return false
	if card.controller != action.source_player:
		return false
	var eq_play_def := db.get_def(card.card_def_id) as CardDef if db else null
	# Instant Armor (Sun-Gilded Shouldercaps): the Instant tag overrides the
	# non-instant timing (rule 409.1), exactly as for an Instant Ally.
	if eq_play_def == null or not eq_play_def.is_instant:
		# Rule 502.1 / 1199: only the non-combat action phase, chain empty, your turn.
		if state.phase != "action":
			return false
		if state.combat_attack_window or state.combat_defend_window:
			return false
		if state.turn_player != action.source_player:
			return false
		if not state.pending_actions.is_empty():
			return false
	if db:
		var def := db.get_def(card.card_def_id) as CardDef
		if not def or def.card_type != "Equipment":
			return false
	# Rule 412.2: player must be able to afford the cost.
	if db and state.get_play_cost(card_id, db) > state.get_available_resources(action.source_player):
		return false
	return true


static func _can_play_instant(state: GameState, action: PendingAction,
		db = null) -> bool:
	var card_id: String = action.params.get("card_id", "")
	var card := state.get_card(card_id)
	if not card:
		return false
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand":
		return false
	if card.controller != action.source_player:
		return false
	# Instants can be played any time you have priority (409.1 / 410.2).
	if db and not _can_afford_play(state, action, card_id, db):
		return false
	# Validate target for targeted effects.
	if db:
		var def := db.get_def(card.card_def_id) as CardDef
		# Modal (707.1c): the chosen mode must be announced with the play.
		if def and is_modal_def(def) and selected_mode(def, action) == "":
			return false
		# Multi-modal "choose one or more" (Totemic Call): at least one mode,
		# each one available, and a target only if a targeted mode was chosen.
		if def and is_multi_modal_def(def) \
				and not _multi_modal_announce_ok(state, def, action, db):
			return false
		# Sever the Cord: the sacrificed ally is announced with the play (412.2).
		if def and not _play_cost_sacrifice_ok(state, def, action):
			return false
		# Dark Pact: the sacrificed Pet is announced with the play (412.2).
		if def and not _play_cost_sacrifice_pet_ok(state, def, action, db):
			return false
		# Eviscerate: the exiled Combo cards ride the play as `cost_ids` (412.2).
		if def and not _play_cost_rfg_ok(state, def, action, db):
			return false
		# Skewer: the CHOSEN source ally rides the play as `source_id`.
		if def and not _ally_atk_source_ok(state, def, action, db):
			return false
		# Graveyard-search instant (Cold Snap: "Put up to X Frost ability cards
		# with different names from your graveyard into your hand"). Same gate as
		# the sorcery-speed twin above.
		var gy_verdict := _graveyard_play_ok(state, action, def, db)
		if gy_verdict != GY_PLAY_NA:
			return gy_verdict == GY_PLAY_OK
		if def and is_modal_def(def):
			# Mode-aware targeting: ONLY the chosen mode's requirement applies,
			# so Escape Artist's interrupt half announces a chain link while its
			# remove-attackers half announces nothing at all.
			return _modal_target_ok(state, def, action, card_id, db)
		# Counterspell: "Interrupt target ability card." A top-level interrupt
		# announces a LINK on the chain, so it is validated against the interrupt
		# pool instead of the in-play _is_legal_target path below.
		if def and is_plain_interrupt_def(def):
			if action.params.get("_skip_target_check", false):
				return not get_interrupt_candidates(state, db, action.source_player,
						false).is_empty()
			return _is_interrupt_target(state, db, action.source_player,
					action.params.get("target_id", ""), card_id,
					interrupt_requires_hero_target(interrupt_segment(def, action)))
		if def and _has_effect_flag_prefix(def, "multi_shot"):
			if not _can_play_multi_shot(state, action, db): return false
		elif def and is_divided_damage_def(def):
			# Lightning Storm: X ally picks (repeats allowed) announced as target_ids.
			if not _can_play_divided_damage(state, action, db): return false
		elif def and is_atk_swing_def(def):
			# Ravenous Bite: two mandatory ally targets announced with the play.
			if not _can_play_atk_swing(state, action, db): return false
		elif def and is_damage_and_heal_def(def):
			# Shock and Soothe: two mandatory, DISTINCT hero-or-ally targets.
			if not _can_play_damage_and_heal(state, action, db): return false
		elif def and is_choose_destroy_def(def):
			# Crushing Blow: "choose one or both" — two independently optional
			# targets, at least one required.
			if not _can_play_choose_destroy(state, def, action, db): return false
		elif def and is_cleave_def(def):
			# Cleave: up to two distinct ally targets, weapon-derived amount.
			if not _can_play_cleave(state, action, db): return false
		elif def and is_two_target_weapon_damage_def(def):
			# Jackknife: up to two distinct hero-or-ally targets.
			if not _can_play_two_target_damage(state, action, db): return false
		elif def and is_destroy_targets_per_cost_def(def):
			# Expose Armor: "Destroy X target armor, where X is the number of
			# Combo cards removed" - exactly X distinct armor targets, X being
			# the size of the additional cost announced alongside (707.1d).
			if not _can_play_destroy_targets_per_cost(state, def, action, db):
				return false
		elif def and _instant_needs_target(def):
			var target_id: String = action.params.get("target_id", "")
			if not _is_legal_target(state, target_id, db, false, action.source_player):
				return false
			if _instant_targets_attacker_only(def):
				# Point Blank: "target attacker" — whoever is currently attacking
				# (602.1). The "if your hero is defending" half is an EFFECT
				# condition, not a use restriction, so it is deliberately not
				# checked here; see hero_defending_condition_ok.
				if not _is_combat_attacker(state, target_id):
					return false
			elif _instant_targets_protecting_ally_only(def):
				if not _is_protecting_ally(state, target_id, db):
					return false
			elif _instant_targets_ally_only(def):
				var t_zone := state.zones.get(state.get_card(target_id).zone_id) as Zone
				if not t_zone or t_zone.zone_type != "ally_row":
					return false
				# Fall Back: "from your party" — friendly allies only.
				if _instant_targets_friendly_ally_only(def) \
						and state.get_card(target_id).controller != action.source_player:
					return false
				# Fear: "target OPPOSING ally" — the caster's own are illegal.
				if _instant_targets_opposing_ally_only(def) \
						and state.get_card(target_id).controller == action.source_player:
					return false
				# Coup de Grâce: target ally must be exhausted.
				if _destroy_requires_exhausted(def) \
						and not state.get_card(target_id).is_exhausted:
					return false
				# Execute: target ally must have damage on it.
				if _destroy_requires_damaged(def) \
						and state.get_card(target_id).damage_taken <= 0:
					return false
				# Bestial Wrath: "target Pet" -- an ally, and a Pet specifically.
				if _instant_targets_pet_only(def) and not _is_pet(state, target_id, db):
					return false
				# Trophy Kill / Prey on the Weak: printed-cost band.
				if not _destroy_cost_band_ok(state, def, target_id, db):
					return false
			elif _attach_targets_hero_only(def):
				if not _is_hero(state, target_id):
					return false
			elif _attach_targets_friendly_only(def):
				# Blessing of Protection: "target hero or ally in your party."
				if not _is_hero_or_ally(state, target_id, db) \
						or state.get_card(target_id).controller != action.source_player:
					return false
			elif _attach_targets_opposing_only(def):
				# Marked for Death: "target opposing hero or ally."
				if not _is_hero_or_ally(state, target_id, db) \
						or state.get_card(target_id).controller == action.source_player:
					return false
			elif _attach_targets_weapon_only(def):
				if not _is_melee_weapon(state, target_id, db) \
						or state.get_card(target_id).controller != action.source_player:
					return false
			elif destroy_target_kind(def) == "ability":
				# Purge: friendly-attached abilities are excluded (see
				# _is_destroyable_ability).
				if not _is_destroyable_ability(state, def, target_id,
						action.source_player, db):
					return false
			elif destroy_target_kind(def) == "equipment":
				if not _is_in_play_equipment(state, target_id, db):
					return false
			elif destroy_target_kind(def) == "armor":
				# Sunder Armor: equipment narrowed to ARMOR (_is_destroyable_armor).
				if not _is_destroyable_armor(state, target_id, db):
					return false
			elif destroy_target_kind(def) == "resource":
				# Lobotomize: "Destroy target resource."
				if not _is_destroyable_resource(state, target_id):
					return false
			elif _instant_targets_hero_or_ally_only(def):
				# "target hero or ally" — never an in-play ability/equipment.
				if not _is_hero_or_ally(state, target_id, db):
					return false
				# Backstab: "target EXHAUSTED hero or ally."
				if target_must_be_exhausted(def) \
						and not state.get_card(target_id).is_exhausted:
					return false
			# Deadly / Crippling Poison: "...that was dealt combat damage by your
			# hero this turn." A rider on whatever kind the card announces, so it
			# is checked outside the kind chain above.
			if attach_requires_combat_damaged_by_hero(def) \
					and not combat_damaged_by_hero_this_turn(
						state, action.source_player, target_id):
				return false
			# Mind Control: "…with cost X" — the announced X must equal the
			# target's printed cost. A rider on the attach, so it is checked
			# outside the kind chain like the Poison pair's above.
			if not _attach_cost_x_ok(state, def, action, db):
				return false
		# Shield Bash's alternative cost is announced with the play and is not
		# about the target at all, so it is checked outside the target block.
		if def and not _shield_alt_cost_ok(state, def, action, db):
			return false
	return true


# Non-instant ability (e.g. Vanquish): action-phase timing like an ally, effect+graveyard
# resolution like an instant.
static func _can_play_ability(state: GameState, action: PendingAction,
		db = null) -> bool:
	var card_id: String = action.params.get("card_id", "")
	var card := state.get_card(card_id)
	if not card: return false
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand": return false
	if card.controller != action.source_player: return false
	# Instant Ability (e.g. Searing Totem): the Instant tag overrides non-instant
	# timing (rule 409.1) — playable any time its controller has priority. A
	# non-instant Ability keeps action-phase / turn-player / empty-chain timing.
	var play_def := db.get_def(card.card_def_id) as CardDef if db else null
	if play_def == null or not play_def.is_instant:
		if state.phase != "action": return false
		if state.combat_attack_window or state.combat_defend_window: return false
		if state.turn_player != action.source_player: return false
		if not state.pending_actions.is_empty(): return false
	if db and not _can_afford_play(state, action, card_id, db):
		return false
	if db:
		var def := db.get_def(card.card_def_id) as CardDef
		# Modal (707.1c): the chosen mode must be announced with the play.
		if def and is_modal_def(def) and selected_mode(def, action) == "":
			return false
		# Multi-modal "choose one or more" (Totemic Call): at least one mode,
		# each one available, and a target only if a targeted mode was chosen.
		if def and is_multi_modal_def(def) \
				and not _multi_modal_announce_ok(state, def, action, db):
			return false
		# Sever the Cord: the sacrificed ally is announced with the play (412.2).
		# (Here for the sorcery-speed twin of the instant path above; a future
		# non-instant card with the same cost gets it for free.)
		if def and not _play_cost_sacrifice_ok(state, def, action):
			return false
		# Dark Pact: the sacrificed Pet is announced with the play (412.2).
		if def and not _play_cost_sacrifice_pet_ok(state, def, action, db):
			return false
		# Eviscerate: the exiled Combo cards ride the play as `cost_ids` (here for
		# the sorcery-speed twin of the instant path above).
		if def and not _play_cost_rfg_ok(state, def, action, db):
			return false
		# Skewer: the CHOSEN source ally rides the play as `source_id` (here for
		# the sorcery-speed twin of the instant path above).
		if def and not _ally_atk_source_ok(state, def, action, db):
			return false
		# Graveyard-search abilities (Ancestral Spirit's reanimate, Call the
		# Spirit's fetch, Cannibalize's exile): the target(s) are CARDS in a
		# graveyard, announced with the play. One shared gate with the instant
		# path — see _graveyard_play_ok.
		var gy_verdict := _graveyard_play_ok(state, action, def, db)
		if gy_verdict != GY_PLAY_NA:
			return gy_verdict == GY_PLAY_OK
		# Counterspell's shape at sorcery speed (here for the twin of the instant
		# path above; no shipped card uses it yet, but a non-instant interrupt
		# would otherwise fall through to the in-play target check).
		if def and is_plain_interrupt_def(def):
			if action.params.get("_skip_target_check", false):
				return not get_interrupt_candidates(state, db, action.source_player,
						false).is_empty()
			return _is_interrupt_target(state, db, action.source_player,
					action.params.get("target_id", ""), card_id,
					interrupt_requires_hero_target(interrupt_segment(def, action)))
		# Mode-aware targeting (see the instant path / _modal_target_ok).
		if def and is_modal_def(def):
			return _modal_target_ok(state, def, action, card_id, db)
		if def and _has_effect_flag_prefix(def, "chain_lightning"):
			if not _can_play_chain_lightning(state, action, db): return false
		elif def and is_divided_damage_def(def):
			# Lightning Storm: X ally picks (repeats allowed) announced as target_ids.
			if not _can_play_divided_damage(state, action, db): return false
		elif def and is_atk_swing_def(def):
			# Ravenous Bite: two mandatory ally targets announced with the play.
			if not _can_play_atk_swing(state, action, db): return false
		elif def and is_damage_and_heal_def(def):
			# Shock and Soothe: two mandatory, DISTINCT hero-or-ally targets.
			if not _can_play_damage_and_heal(state, action, db): return false
		elif def and is_choose_destroy_def(def):
			# Crushing Blow: "choose one or both" — two independently optional
			# targets, at least one required.
			if not _can_play_choose_destroy(state, def, action, db): return false
		elif def and is_cleave_def(def):
			# Cleave: up to two distinct ally targets, weapon-derived amount.
			if not _can_play_cleave(state, action, db): return false
		elif def and is_two_target_weapon_damage_def(def):
			# Jackknife: up to two distinct hero-or-ally targets.
			if not _can_play_two_target_damage(state, action, db): return false
		elif def and is_destroy_targets_per_cost_def(def):
			# Expose Armor: "Destroy X target armor, where X is the number of
			# Combo cards removed" - exactly X distinct armor targets, X being
			# the size of the additional cost announced alongside (707.1d).
			if not _can_play_destroy_targets_per_cost(state, def, action, db):
				return false
		elif def and _instant_needs_target(def):
			var target_id: String = action.params.get("target_id", "")
			if not _is_legal_target(state, target_id, db, false, action.source_player): return false
			if _instant_targets_attacker_only(def):
				# Point Blank, on the non-instant ability path (see the twin in
				# _can_play_instant). The "if your hero is defending" half is an
				# effect condition, not a use restriction, so it is not checked here.
				if not _is_combat_attacker(state, target_id): return false
			elif _instant_targets_protecting_ally_only(def):
				if not _is_protecting_ally(state, target_id, db): return false
			elif _instant_targets_ally_only(def):
				var t_card := state.get_card(target_id)
				if t_card:
					var t_zone := state.zones.get(t_card.zone_id) as Zone
					if not t_zone or t_zone.zone_type != "ally_row": return false
					# Fall Back: "from your party" — friendly allies only.
					if _instant_targets_friendly_ally_only(def) \
							and t_card.controller != action.source_player:
						return false
					# Fear: "target OPPOSING ally" — the caster's own are illegal.
					if _instant_targets_opposing_ally_only(def) \
							and t_card.controller == action.source_player:
						return false
					# Coup de Grâce: target ally must be exhausted.
					if _destroy_requires_exhausted(def) and not t_card.is_exhausted:
						return false
					# Execute: target ally must have damage on it.
					if _destroy_requires_damaged(def) and t_card.damage_taken <= 0:
						return false
					# Bestial Wrath: "target Pet" -- an ally, and a Pet specifically.
					if _instant_targets_pet_only(def) and not _is_pet(state, target_id, db):
						return false
					# Trophy Kill / Prey on the Weak: printed-cost band.
					if not _destroy_cost_band_ok(state, def, target_id, db):
						return false
			elif _attach_targets_hero_only(def):
				if not _is_hero(state, target_id): return false
			elif _attach_targets_friendly_only(def):
				# Blessing of Protection: "target hero or ally in your party."
				if not _is_hero_or_ally(state, target_id, db) \
						or state.get_card(target_id).controller != action.source_player:
					return false
			elif _attach_targets_opposing_only(def):
				# Marked for Death: "target opposing hero or ally." (Sorcery-speed
				# twin of the instant path above — a future non-instant attachment
				# with the same kind gets it for free.)
				if not _is_hero_or_ally(state, target_id, db) \
						or state.get_card(target_id).controller == action.source_player:
					return false
			elif _attach_targets_weapon_only(def):
				if not _is_melee_weapon(state, target_id, db) \
						or state.get_card(target_id).controller != action.source_player:
					return false
			elif destroy_target_kind(def) == "ability":
				if not _is_destroyable_ability(state, def, target_id,
						action.source_player, db): return false
			elif destroy_target_kind(def) == "equipment":
				if not _is_in_play_equipment(state, target_id, db): return false
			elif destroy_target_kind(def) == "armor":
				if not _is_destroyable_armor(state, target_id, db): return false
			elif destroy_target_kind(def) == "resource":
				if not _is_destroyable_resource(state, target_id): return false
			elif _instant_targets_hero_or_ally_only(def):
				# "target hero or ally" — never an in-play ability/equipment.
				if not _is_hero_or_ally(state, target_id, db): return false
				# Backstab's rider, here for the sorcery-speed twin of the
				# instant path above.
				if target_must_be_exhausted(def) \
						and not state.get_card(target_id).is_exhausted:
					return false
			# The Poison pair's rider, sorcery-speed twin of the instant path.
			if attach_requires_combat_damaged_by_hero(def) \
					and not combat_damaged_by_hero_this_turn(
						state, action.source_player, target_id):
				return false
			# Mind Control's "…with cost X" rider (sorcery-speed twin).
			if not _attach_cost_x_ok(state, def, action, db):
				return false
		if def and not _shield_alt_cost_ok(state, def, action, db):
			return false
	return true


# Timing-only check (no target required). Used by the renderer to decide whether to
# highlight the card green in hand before the player has chosen a target.
static func can_play_ability_no_target_check(state: GameState,
		card_id: String, player_id: String, db) -> bool:
	var card := state.get_card(card_id)
	if not card: return false
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand": return false
	if card.controller != player_id: return false
	# Instant Ability: priority-only timing (mirrors _can_play_ability above).
	var play_def := db.get_def(card.card_def_id) as CardDef if db else null
	if play_def == null or not play_def.is_instant:
		if state.phase != "action": return false
		if state.combat_attack_window or state.combat_defend_window: return false
		if state.turn_player != player_id: return false
		if not state.pending_actions.is_empty(): return false
	else:
		if state.priority_player != player_id: return false
	# X-cost cards probe at the minimum announceable X (1).
	var probe_x := 1 if play_def and play_def.cost_x else 0
	# Shield Bash: a ready Shield pays for it INSTEAD of resources, so it stays
	# lit on an empty resource row while one is up.
	var alt_ok := play_def != null and has_shield_alt_cost(play_def) \
		and not get_shield_alt_cost_candidates(state, player_id, db).is_empty()
	if db and not alt_ok \
			and state.get_play_cost(card_id, db, probe_x) > state.get_available_resources(player_id):
		return false
	if db and play_def and not _targeted_play_has_legal_target(state, play_def, db, player_id):
		return false
	return true


# Timing-only check (no target required) for targeted instants (Quick Strike).
# Used by the renderer to highlight the card green in hand before the player
# has chosen a target. Instant timing: any priority window, no phase/turn gate.
static func can_play_instant_no_target_check(state: GameState,
		card_id: String, player_id: String, db) -> bool:
	if state.priority_player != player_id: return false
	if not state.pending_enter_play_effect.is_empty(): return false
	if state.pending_pet_sacrifice_player != "": return false
	if state.pending_equip_sacrifice_player != "": return false
	if state.pending_unique_sacrifice_player != "": return false
	if state.pending_form_sacrifice_player != "": return false
	if state.pending_form_return_player != "": return false
	var card := state.get_card(card_id)
	if not card: return false
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand": return false
	if card.controller != player_id: return false
	if db:
		var def := db.get_def(card.card_def_id) as CardDef
		# X-cost cards probe at the minimum announceable X (1).
		var probe_x := 1 if def and def.cost_x else 0
		# Shield Bash: a ready Shield pays for it instead of resources.
		var alt_ok2 := def != null and has_shield_alt_cost(def) \
			and not get_shield_alt_cost_candidates(state, player_id, db).is_empty()
		if not alt_ok2 \
				and state.get_play_cost(card_id, db, probe_x) > state.get_available_resources(player_id):
			return false
		if def and not _targeted_play_has_legal_target(state, def, db, player_id):
			return false
	return true


# Cost affordability for a play_* submission (rule 412.2). X-cost cards
# (CardDef.cost_x — Aimed Shot "1+X") must announce "x_value" >= 1 with the
# play; the total cost is cost_base + X.
static func _can_afford_play(state: GameState, action: PendingAction,
		card_id: String, db) -> bool:
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	# Shield Bash: an announced Shield is paid INSTEAD of the resource cost, so
	# affordability is about the shield, not the resources. Its legality (ready,
	# ours, actually a Shield) is checked by _shield_alt_cost_ok at the gate.
	if def and has_shield_alt_cost(def) \
			and str(action.params.get("alt_cost_id", "")) != "":
		return true
	var x := int(action.params.get("x_value", 0))
	# The floor exists for a FREE X, where 0 would buy nothing. Mind Control's X
	# is DERIVED from the announced target's printed cost, and a 0-cost ally (a
	# token) is a perfectly legal target — see attach_cost_matches_target.
	if def and def.cost_x and x < 1 and not attach_cost_matches_target(def):
		return false
	return state.get_play_cost(card_id, db, x) \
			<= state.get_available_resources(action.source_player)


# A card that targets can't be announced without at least one legal target
# (rule 706.2) — so the highlight probes must go dark when none exists.
# First to Fall (`destroy_target:protecting_ally`): only the current
# combat_protector qualifies, and only if it's an ally. Ally-only targets
# (Exhaustion, Vanquish): some ally must be in play and targetable.
# Hero-or-ally targets always have a target (heroes are always in play).
static func _targeted_play_has_legal_target(state: GameState, def: CardDef, db,
		player_id: String = "") -> bool:
	# Ancestral Spirit: needs at least one affordable ally card in the caster's
	# graveyard (dynamic cost cap). player_id is the caster when known.
	if _ability_reanimates_from_graveyard(def):
		var scan_pid := player_id if player_id != "" else state.turn_player
		var req := get_graveyard_search_requirement(def)
		return not get_graveyard_search_candidates(state, scan_pid, req, db).is_empty()
	# Call the Spirit: same, minus the cost cap — one ally card in the caster's
	# own graveyard is all it needs, and with none the card goes dark. Cold Snap
	# fetches "up to X", and up-to includes zero, so like Cannibalize it stays
	# playable (and lit) with an empty graveyard.
	if _ability_fetches_from_graveyard(def):
		var f_pid := player_id if player_id != "" else state.turn_player
		var f_req := get_graveyard_search_requirement(def)
		if int(f_req.get("min_count", 1)) <= 0:
			return true
		return not get_graveyard_search_candidates(state, f_pid, f_req, db).is_empty()
	# Sever the Cord: an additional cost that can't be paid makes the card
	# unplayable (412.2) — it goes dark with no ally in the caster's party.
	if play_cost_sacrifices_ally(def):
		var sac_pid := player_id if player_id != "" else state.turn_player
		if get_play_sacrifice_candidates(state, sac_pid).is_empty():
			return false
	# Dark Pact: the additional cost (destroy one of your Pets) can't be paid
	# without a Pet in the caster's party — the card goes dark.
	if play_cost_sacrifices_pet(def):
		var pet_sac_pid := player_id if player_id != "" else state.turn_player
		if get_play_pet_sacrifice_candidates(state, pet_sac_pid, db).is_empty():
			return false
	# Deadly / Crippling Poison: "...that was dealt combat damage by your hero
	# this turn." Nothing your hero has connected with means nothing to attach
	# to, so the card goes dark — which is most turns, and is the restriction.
	if attach_requires_combat_damaged_by_hero(def):
		var poison_pid := player_id if player_id != "" else state.turn_player
		if not _any_combat_damaged_by_hero(state, poison_pid, db):
			return false
	# Skewer: "Choose an ally in your party" is not a cost, but it is equally
	# unsatisfiable with an empty party — the card goes dark.
	if is_ally_atk_damage_def(def):
		var src_pid := player_id if player_id != "" else state.turn_player
		if get_ally_atk_source_candidates(state, src_pid, db,
				ally_atk_source_is_pet_target(def)).is_empty():
			return false
	# Modal (707.1c): the card is playable while ANY of its modes can be legally
	# chosen. A mode that announces no target always can (Escape Artist's
	# remove-attackers half), so the card never goes dark for want of a chain
	# link to interrupt — playing it into an empty chain is legal and simply
	# does nothing, exactly as the printed text allows.
	if is_modal_def(def) and has_targetless_mode(def):
		return true
	# Counterspell: a plain interrupt has no targetless fallback, so with nothing
	# on the chain to interrupt it goes DARK (706.2) — the one place it differs
	# from Escape Artist, which stays lit on its remove-attackers half.
	if is_plain_interrupt_def(def):
		var i_pid := player_id if player_id != "" else state.turn_player
		return not get_interrupt_candidates(state, db, i_pid, false).is_empty()
	if not _instant_needs_target(def):
		return true
	# Shock and Soothe: needs TWO distinct legal hero-or-ally targets.
	if is_damage_and_heal_def(def):
		return _has_two_legal_hero_or_ally_targets(state, db)
	# Crushing Blow: lit while EITHER pool (armor / weapon) has a candidate.
	if is_choose_destroy_def(def):
		return _any_choose_destroy_candidate(state, def, db, player_id)
	# Cleave: lit while at least one legal ally target exists (a weapon is not
	# required to ANNOUNCE it — with no Melee weapon it just deals its flat 1).
	if is_cleave_def(def):
		for cl_pid in ["p1", "p2"]:
			var cl_zone := state.zones.get(cl_pid + "_ally_row") as Zone
			if not cl_zone:
				continue
			for cl_cid in cl_zone.card_ids:
				if _is_legal_target(state, cl_cid, db, false, player_id):
					return true
		return false
	# Point Blank: dark whenever nobody is attacking (706.2). It stays LIT
	# during the attack window, where it is legal but would fizzle — that is
	# a `mute_when` matter, not a legality one.
	# Backstab: "target EXHAUSTED hero or ally" — a hero is always in play, so the
	# hero-or-ally default below would never dark this card. Checked FIRST
	# because the rider narrows whatever pool the card announces, and today that
	# pool is the hero-or-ally one.
	if target_must_be_exhausted(def):
		return _any_exhausted_character(state, db)
	if _instant_targets_attacker_only(def):
		if not _is_combat_attacker(state, state.combat_attacker):
			return false
		return _is_legal_target(state, state.combat_attacker, db, false, player_id)
	if _instant_targets_protecting_ally_only(def):
		return _is_protecting_ally(state, state.combat_protector, db) \
				and _is_legal_target(state, state.combat_protector, db, false, player_id)
	# Mind Control: "Attach to target ally with cost X." X is the target's own
	# printed cost, so the card goes dark unless some ally in play is one the
	# caster can actually AFFORD — Chipper Ironbane's probe, on a hand card.
	if attach_cost_matches_target(def):
		var mc_budget := state.get_available_resources(player_id) 			if player_id != "" else 99
		for mc_pid in state.players:
			for mc_ally in state.cards_in_zone(mc_pid + "_ally_row"):
				if not _is_legal_target(state, mc_ally.instance_id, db, false, player_id):
					continue
				var mc_def := db.get_def(mc_ally.card_def_id) as CardDef if db else null
				if mc_def == null:
					continue
				if def.cost_base + printed_cost(mc_def) <= mc_budget:
					return true
		return false
	if _instant_targets_ally_only(def):
		# Fall Back (friendly-only) with a known caster: only their party counts.
		var scan := ["p1", "p2"]
		if _instant_targets_friendly_ally_only(def) and player_id != "":
			scan = [player_id]
		# Fear (opposing-only): the mirror — everyone EXCEPT the caster. So the
		# card goes dark when the opponent's board is empty, even with allies of
		# our own in play.
		elif _instant_targets_opposing_ally_only(def) and player_id != "":
			scan = []
			for pid in state.players:
				if pid != player_id:
					scan.append(pid)
		var need_exhausted := _destroy_requires_exhausted(def)
		var need_damaged := _destroy_requires_damaged(def)
		var need_pet := _instant_targets_pet_only(def)
		for pid in scan:
			var zone := state.zones.get(pid + "_ally_row") as Zone
			if zone:
				for cid in zone.card_ids:
					if not _is_legal_target(state, cid, db, false, player_id):
						continue
					# Coup de Grâce: only exhausted allies qualify.
					if need_exhausted and not state.get_card(cid).is_exhausted:
						continue
					# Execute goes dark when no ally in play carries damage.
					if need_damaged and state.get_card(cid).damage_taken <= 0:
						continue
					# Bestial Wrath goes dark when no Pet is in play at all.
					if need_pet and not _is_pet(state, cid, db):
						continue
					# Trophy Kill / Prey on the Weak go dark when no ally in play
					# falls inside the printed-cost band.
					if not _destroy_cost_band_ok(state, def, cid, db):
						continue
					return true
		return false
	# Windfury Weapon: at least one Melee weapon the caster controls must exist.
	if _attach_targets_weapon_only(def):
		var wscan := ["p1", "p2"] if player_id == "" else [player_id]
		for pid in wscan:
			for card in state.cards_in_zone(pid + "_hero_row"):
				if _is_melee_weapon(state, card.instance_id, db):
					return true
		return false
	# Burn Away / Shattering Blow: some in-play ability / equipment card must
	# be a legal target.
	if destroy_target_kind(def) in ["ability", "equipment", "armor", "resource"]:
		var d_kind := destroy_target_kind(def)
		for cid in get_destroy_kind_candidates(state, db, d_kind):
			if not _is_legal_target(state, cid, db, false, player_id):
				continue
			# Purge goes dark when every in-play ability is attached to one of
			# the caster's own characters.
			if d_kind == "ability" \
					and not _is_destroyable_ability(state, def, cid, player_id, db):
				continue
			return true
		return false
	return true


# Ancestral Spirit: a hand Ability whose target is an ally card in the caster's
# graveyard (a `graveyard_to_play` requirement segment). Distinct from the same
# segment on a Quest reward (Finkle Einhorn) — a Quest never routes through the
# ability play path, so this only ever fires for reanimate abilities.
static func _ability_reanimates_from_graveyard(def: CardDef) -> bool:
	if not def or def.effects == "":
		return false
	var req := get_graveyard_search_requirement(def)
	return req.get("dest", "") == "play"


# Call the Spirit: a hand Ability whose target is an ally card in the caster's
# graveyard, fetched to hand (a `graveyard_to_hand` requirement segment). The
# same segment also appears on a hero power (Sen'zir) and on quest rewards,
# neither of which routes through the ability play path — but an
# `activated_power` segment is excluded explicitly, exactly as for the exile
# flavour below, so a future ally carrying both can't be mistaken for a spell.
#
# It also covers a DECK search to hand (Premeditation's `deck_to_hand`), which
# is deliberate: the destination is what the announcement and the gate care
# about, and get_graveyard_search_candidates already reads `source` to decide
# WHICH zone to look in. The AI is the one caller that must tell them apart
# (a deck search has no X to buy) — see BaseAI._deck_search_action.
static func _ability_fetches_from_graveyard(def: CardDef) -> bool:
	if not def or def.effects == "":
		return false
	if _has_effect_flag_prefix(def, "activated_power"):
		return false
	return get_graveyard_search_requirement(def).get("dest", "") == "hand"


# Cannibalize: a hand Ability that exiles cards OUT of graveyards (a
# `graveyard_to_rfg` requirement segment). The same segment also appears on
# activated powers (Ophelia Barrows) and quest rewards, neither of which routes
# through the ability play path — but an `activated_power` segment is checked
# for explicitly so a future ally with both can't be mistaken for a hand spell.
static func _ability_removes_from_graveyard(def: CardDef) -> bool:
	if not def or def.effects == "":
		return false
	if _has_effect_flag_prefix(def, "activated_power"):
		return false
	return get_graveyard_search_requirement(def).get("dest", "") == "rfg"


# Return codes for _graveyard_play_ok below.
const GY_PLAY_NA   := 0   # not a graveyard-search spell — the caller carries on
const GY_PLAY_OK   := 1   # validated; the caller may return true immediately
const GY_PLAY_FAIL := 2

# The ONE submission gate for a hand Ability whose targets live in a GRAVEYARD
# rather than on the board — reanimate (Ancestral Spirit), fetch to hand (Call
# the Spirit, Cold Snap) or exile (Cannibalize) — shared by the instant and
# sorcery-speed play paths so the two can't drift apart.
#
# A mandatory single pick (min 1) rides `target_id` and makes the card unplayable
# with an empty pool (706.2). "Any number" (min 0) and "up to X" ride `target_ids`
# and are perfectly playable with nothing to pick, so the empty pool is NOT a gate
# there — the ceiling is asked of graveyard_max_count, which is where the X lives.
static func _graveyard_play_ok(state: GameState, action: PendingAction,
		def: CardDef, db) -> int:
	if not def:
		return GY_PLAY_NA
	if not (_ability_reanimates_from_graveyard(def) \
			or _ability_fetches_from_graveyard(def) \
			or _ability_removes_from_graveyard(def)):
		return GY_PLAY_NA
	var req := get_graveyard_search_requirement(def)
	var cands := get_graveyard_search_candidates(state, action.source_player, req, db)
	var min_count := int(req.get("min_count", 1))
	if min_count > 0 and cands.size() < min_count:
		return GY_PLAY_FAIL
	if action.params.get("_skip_target_check", false):
		return GY_PLAY_OK
	if not graveyard_pick_is_multi(req):
		return GY_PLAY_OK if action.params.get("target_id", "") in cands \
				else GY_PLAY_FAIL
	var picks: Array = action.params.get("target_ids", [])
	var ceiling := graveyard_max_count(req, int(action.params.get("x_value", 0)))
	if picks.size() < min_count or picks.size() > ceiling:
		return GY_PLAY_FAIL
	var seen := {}
	for pick_id in picks:
		if seen.has(pick_id) or not (pick_id in cands):
			return GY_PLAY_FAIL
		seen[pick_id] = true
	# Cold Snap: "…with different names…" — a constraint on the chosen set.
	if req.get("distinct_names", false) \
			and not graveyard_picks_names_distinct(state, picks, db):
		return GY_PLAY_FAIL
	return GY_PLAY_OK


# Cannibalize: "…heals 2 damage from itself for each card removed."
# 0 when the card has no such rider.
static func rfg_heal_per_card(def: CardDef) -> int:
	if not def or def.effects == "":
		return 0
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts.size() >= 2 and parts[0].strip_edges() == "rfg_heal_per_card":
			return int(parts[1])
	return 0


static func _instant_needs_target(def: CardDef) -> bool:
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0] in ["destroy_target", "deal_damage_to_target", "exhaust_target",
				"return_to_hand", "attach", "atk_swing", "choose_destroy", "cleave_weapon_atk",
					"two_target_damage_if_weapon",
				"deal_damage_and_heal",
				"grant_keyword_target", "divided_damage", "buff_atk_target",
				"ally_atk_damage", "heal_target", "deal_damage_weapon_atk",
				# Holy Shield: the target is the character WARDED AGAINST, not the
				# one shielded (that is always the caster's own hero).
				"prevent_hero_damage_from_target",
				# Counterspell: a top-level interrupt announces a chain LINK.
				# Validated by its own pool, not by _is_legal_target — see the
				# interrupt branch in _can_play_instant.
				"interrupt_ability"]:
			return true
		# Modal (707.1c): targeted when any mode's inner effect targets.
		if parts[0] == "mode" and parts.size() > 1 \
				and parts[1] in MODE_TARGETED_EFFECTS:
			return true
	return false


# ── Modal links (rule 707.1c — "Choose one:") ──────────────────────────────────
# Each `mode:` effects segment wraps ONE standard effect segment, e.g. Natural
# Selection: `mode:deal_damage_to_target:3:nature|mode:heal_target:3`. The
# chosen mode is announced at play time on the action (params.mode, an index
# into modal_modes), like a target — validation and resolution then see ONLY
# the chosen mode's inner effect, so the engine receives "deal 3" OR "heal 3",
# never the choice itself.
#
# Targeting is MODE-AWARE (Escape Artist): what the play must announce is read
# off the CHOSEN mode, not off the def, so one card can mix a targeted mode with
# a targetless one ("interrupt target ability card…" / "…remove all attackers
# from combat"). MODE_TARGETED_EFFECTS is the registry — a mode whose inner
# effect isn't listed announces no target at all. The hero-or-ally kinds are
# validated by the shared _instant_needs_target path; `interrupt_ability` has its
# own pool (see get_interrupt_candidates), which is what mode_target_kind is for.
static func modal_modes(def: CardDef) -> Array:
	var modes: Array = []
	if not def:
		return modes
	for seg in def.effects.split("|"):
		var s := seg.strip_edges()
		if s.begins_with("mode:"):
			modes.append(s.substr(5))
	return modes


static func is_modal_def(def: CardDef) -> bool:
	return not modal_modes(def).is_empty()


# The inner effect segment picked by the action's `mode` param; "" when the
# def isn't modal or the index is missing/out of range.
static func selected_mode(def: CardDef, action: PendingAction) -> String:
	var modes := modal_modes(def)
	var idx := int(action.params.get("mode", -1))
	if idx >= 0 and idx < modes.size():
		return modes[idx]
	return ""


# Inner effects of a `mode:` segment that announce a target with the play.
# Anything else is a targetless mode (Escape Artist's remove_attackers half).
const MODE_TARGETED_EFFECTS: Array = ["destroy_target", "deal_damage_to_target",
	"exhaust_target", "heal_target", "interrupt_ability"]


# The target KIND a single mode's inner effect announces: "" for a targetless
# mode, "interrupt_ability" for Escape Artist's counterspell half, and
# "hero_or_ally" for the shipped damage/heal/destroy/exhaust modes (whose
# validation is the generic _instant_needs_target path).
static func mode_target_kind(mode_effect: String) -> String:
	var head := mode_effect.split(":")[0].strip_edges()
	if head == "interrupt_ability":
		return "interrupt_ability"
	if head in MODE_TARGETED_EFFECTS:
		return "hero_or_ally"
	return ""


# Target validation for a modal play (both the instant and the sorcery-speed
# path). The chosen mode must be announced (707.1c), and only THAT mode's target
# requirement is checked — a targetless mode needs nothing, an interrupt mode
# needs a legal chain link, everything else the shipped hero-or-ally check.
# Also answers the highlight probes, which pass `_skip_target_check` because
# they run before any mode has been picked.
static func _modal_target_ok(state: GameState, def: CardDef,
		action: PendingAction, card_id: String, db) -> bool:
	if action.params.get("_skip_target_check", false):
		return true
	var mode := selected_mode(def, action)
	if mode == "":
		return false
	match mode_target_kind(mode):
		"interrupt_ability":
			return _is_interrupt_target(state, db, action.source_player,
					action.params.get("target_id", ""), card_id,
					interrupt_requires_hero_target(mode))
		"hero_or_ally":
			var mt: String = action.params.get("target_id", "")
			return _is_legal_target(state, mt, db, false, action.source_player) and _is_hero_or_ally(state, mt, db)
	return true   # targetless mode (Escape Artist's remove_attackers half)


# Does this def have a mode that can be chosen without announcing a target?
# Such a mode is always legally choosable (707.1c), which is what keeps Escape
# Artist playable — and highlighted — with nothing on the chain to interrupt.
static func has_targetless_mode(def: CardDef) -> bool:
	for mode in modal_modes(def):
		if mode_target_kind(mode) == "":
			return true
	return false


# ── Multi-modal links: "Choose one or more" (rule 707.1c) ──────────────────────
# Totemic Call (azeroth_117): "Choose one or more: If you have an Air Totem,
# ready your hero and one of your Melee weapons; or if you have an Earth Totem,
# allies in your party have +1 ATK this turn; or if you have a Fire Totem, your
# hero deals 2 fire damage to target hero or ally; or if you have a Water Totem,
# draw two cards."
#
# Deliberately a SEPARATE grammar from `mode:` above rather than a flag on it.
# Two reasons. (1) A single-choice modal announces ONE mode as an int and every
# reader of `selected_mode` assumes that — widening it would have touched the
# AI's chain scanners (Brain Freeze, Mortal Strike) and Escape Artist's
# interrupt plumbing for no gain. (2) Each mode here carries its OWN
# availability CONDITION, which no `mode:` segment has; putting the condition in
# the segment is what keeps the card self-describing rather than hardcoded.
#
# Grammar: `mode_if_totem:ELEMENT:EFFECT[:ARGS]`. The inner effect is an
# ordinary top-level effects segment, so resolution reuses the SAME dispatch
# loop as a non-modal play — it is handed the chosen modes as its entry list.
#
# WHICH modes are chosen is announced with the play (707.1c) as `params.modes`,
# an Array of indices into totem_modes(). At least one must be chosen ("one or
# more"), so a player controlling NO totem cannot announce the card at all and
# the highlight probe darks it.
static func totem_modes(def: CardDef) -> Array:
	var modes: Array = []
	if not def:
		return modes
	for seg in def.effects.split("|"):
		var s := seg.strip_edges()
		if s.begins_with("mode_if_totem:"):
			var rest := s.substr(14)
			var cut := rest.find(":")
			if cut > 0:
				modes.append({
					"element": rest.substr(0, cut).strip_edges(),
					"effect":  rest.substr(cut + 1).strip_edges(),
				})
	return modes


static func is_multi_modal_def(def: CardDef) -> bool:
	return not totem_modes(def).is_empty()


# Does this player control a Totem of the given ELEMENT? Live read of their
# ally_row — a Totem is an ability ALLY (305.3a) and enters the ally_row, so
# that is the one zone to scan. Read through effective_def (700.3): a
# Polymorphed totem has a blank text box and is no longer a Totem of anything.
static func player_controls_totem(state: GameState, player_id: String,
		element: String, db) -> bool:
	if not db or player_id == "" or element == "":
		return false
	for card in state.cards_in_zone(player_id + "_ally_row"):
		var def := state.effective_def(card.instance_id, db) as CardDef
		if not def:
			continue
		for seg in def.effects.split("|"):
			var parts := seg.strip_edges().split(":")
			if parts[0].strip_edges() == "totem" and parts.size() > 1 \
					and parts[1].strip_edges() == element:
				return true
	return false


# Mode indices this player could legally choose right now (707.1c — an
# unavailable mode can't be picked, the Quest reward choices' rule).
static func available_totem_modes(state: GameState, def: CardDef,
		player_id: String, db) -> Array[int]:
	var result: Array[int] = []
	var modes := totem_modes(def)
	for i in modes.size():
		if player_controls_totem(state, player_id, String(modes[i].get("element", "")), db):
			result.append(i)
	return result


# The announced mode indices, de-duplicated and in printed order — so the modes
# always RESOLVE in the card's own order (Air, Earth, Fire, Water) whatever
# order the interface collected them in.
static func selected_mode_indices(def: CardDef, action: PendingAction) -> Array[int]:
	var result: Array[int] = []
	var raw = action.params.get("modes", [])
	if typeof(raw) != TYPE_ARRAY:
		return result
	var count := totem_modes(def).size()
	for i in count:
		for entry in raw:
			if int(entry) == i:
				result.append(i)
				break
	return result


# The inner effect segments of the announced modes, in printed order.
static func selected_totem_mode_effects(def: CardDef,
		action: PendingAction) -> Array[String]:
	var result: Array[String] = []
	var modes := totem_modes(def)
	for i in selected_mode_indices(def, action):
		result.append(String(modes[i].get("effect", "")))
	return result


# Does the announced set of modes include one that announces a TARGET? Only the
# fire mode does on Totemic Call, which is exactly what the errata says ("you
# target a hero or ally only if you choose the fire mode").
static func multi_modal_needs_target(def: CardDef, action: PendingAction) -> bool:
	for effect in selected_totem_mode_effects(def, action):
		if mode_target_kind(effect) != "":
			return true
	return false


# Announcement validation for a multi-modal play (707.1c/d). Shared by the
# instant and sorcery-speed paths, and by the highlight probes, which pass
# `_skip_target_check` because they run before any mode has been picked — for
# them the question is only "is at least one mode available?", which is what
# makes the card go dark with no totem in play.
static func _multi_modal_announce_ok(state: GameState, def: CardDef,
		action: PendingAction, db) -> bool:
	var available := available_totem_modes(state, def, action.source_player, db)
	if available.is_empty():
		return false            # nothing choosable — "one or more" can't be met
	if action.params.get("_skip_target_check", false):
		return true
	var chosen := selected_mode_indices(def, action)
	if chosen.is_empty():
		return false            # 707.1c: at least one mode must be chosen
	for i in chosen:
		if i not in available:
			return false        # a mode whose totem you don't control
	# Only a targeted mode announces a target (707.1d), and it is the ordinary
	# hero-or-ally pool.
	if multi_modal_needs_target(def, action):
		var tid: String = action.params.get("target_id", "")
		return _is_legal_target(state, tid, db, false, action.source_player) and _is_hero_or_ally(state, tid, db)
	return true



# ── Interrupting links (rule 711 — Escape Artist) ─────────────────────────────
# "Interrupt target ability card that's targeting your hero." The target is a
# LINK on the chain, not a card in play, so it gets its own pool rather than
# going through _is_legal_target (which asks about in-play characters).
#
# 711.3: a card can be targeted for interruption only while it's ON the chain,
# and only if it got there by being PLAYED — a card *placed* on the chain (412.1,
# a resource) can't be. That falls out of requiring a backing pending_action of
# a play_* type: place_resource is excluded by construction.
# `require_hero_target` is Escape Artist's "…that's targeting your hero" clause,
# a RIDER on that card's mode (`mode:interrupt_ability:targets_your_hero`) rather
# than a property of interrupting: Counterspell (`azeroth_51`) is the same
# effect with the clause absent, so the restriction has to be a parameter of the
# pool, not baked into it. Ask through interrupt_requires_hero_target(segment)
# so the flag can never disagree between submission, the highlight probe and the
# resolution re-check.
# `played_by` is Shield Bash's filter: "an ability card played by ITS
# CONTROLLER", i.e. by the controller of the hero the spell damaged. "" means
# no such narrowing (Counterspell / Escape Artist).
static func get_interrupt_candidates(state: GameState, db,
		player_id: String, require_hero_target: bool = true,
		played_by: String = "") -> Array:
	var result: Array = []
	if not db:
		return result
	var ps := state.players.get(player_id) as PlayerState
	var hero_id: String = ps.hero_instance_id if ps else ""
	if require_hero_target and hero_id == "":
		return result
	for link in state.pending_actions:
		var pa := link as PendingAction
		if not (pa.action_type in ["play_instant", "play_ability"]):
			continue
		var cid: String = pa.params.get("card_id", "")
		if cid == "":
			continue
		var card := state.get_card(cid)
		if not card:
			continue
		var zone := state.zones.get(card.zone_id) as Zone
		if not zone or zone.zone_type != "chain":
			continue
		# "ability card" — a type line of "Ability" or "Instant Ability" (the
		# Instant prefix is stripped into is_instant), so an Instant Ally on the
		# chain is not a candidate.
		var def := db.get_def(card.card_def_id) as CardDef
		if not def or def.card_type != "Ability":
			continue
		if require_hero_target and not _link_targets_hero(pa, hero_id):
			continue
		if played_by != "" and pa.source_player != played_by:
			continue
		result.append(cid)
	return result


# Does this link announce `hero_id` in any of its target slots? Every announced
# target rides the params, so one scan covers single-target spells, the
# multi-slot ones (Multi-Shot, Ravenous Bite, Shock and Soothe) and the
# id-list ones (Chain Lightning, Lightning Storm).
static func _link_targets_hero(pa: PendingAction, hero_id: String) -> bool:
	for key in ["target_id", "target_id_2", "target_id_3", "heal_target_id"]:
		if str(pa.params.get(key, "")) == hero_id:
			return true
	for tid in pa.params.get("target_ids", []):
		if str(tid) == hero_id:
			return true
	return false


# The one predicate behind submission, the highlight probe and the resolution
# re-check (711/706): is `target_id` a link `player_id` may interrupt right now?
# `source_card_id` is the interrupting card, excluded because a link can't
# interrupt itself (711.2).
static func _is_interrupt_target(state: GameState, db, player_id: String,
		target_id: String, source_card_id: String,
		require_hero_target: bool = true) -> bool:
	if target_id == "" or target_id == source_card_id:
		return false
	return target_id in get_interrupt_candidates(state, db, player_id,
			require_hero_target)


# Escape Artist's "…that's targeting your hero" rider, read off ONE interrupt
# segment ("interrupt_ability" -> false, "interrupt_ability:targets_your_hero"
# -> true). Counterspell's bare segment carries no rider, so it may interrupt
# any ability card on the chain.
static func interrupt_requires_hero_target(segment: String) -> bool:
	for part in segment.split(":"):
		if part.strip_edges() == "targets_your_hero":
			return true
	return false


# The interrupt segment this play would resolve: the CHOSEN mode's inner effect
# for a modal card (Escape Artist), the top-level segment for a plain one
# (Counterspell), "" when the play isn't an interrupt at all. The one place the
# two shapes are reconciled — submission, the highlight probe, the router's
# target list and the resolution re-check all ask it, so none of them can
# disagree about whether a hero rider applies.
static func interrupt_segment(def: CardDef, action: PendingAction) -> String:
	if not def:
		return ""
	if is_modal_def(def):
		var mode := selected_mode(def, action)
		return mode if mode.split(":")[0].strip_edges() == "interrupt_ability" else ""
	for entry in def.effects.split("|"):
		var s := entry.strip_edges()
		if s.split(":")[0].strip_edges() == "interrupt_ability":
			return s
	return ""


# Does this def interrupt from a TOP-LEVEL segment (Counterspell) rather than
# from a mode? Used by the paths that run before any mode is chosen — the
# highlight probe and the router's targeting flow.
static func is_plain_interrupt_def(def: CardDef) -> bool:
	if not def or is_modal_def(def):
		return false
	for entry in def.effects.split("|"):
		if entry.strip_edges().split(":")[0].strip_edges() == "interrupt_ability":
			return true
	return false


# Interrupt the link backed by `card_id` (rule 711.1): it leaves the chain
# without resolving and, being a card, goes to its OWNER's graveyard. 711.2 —
# the whole text is interrupted (nothing it announced happens) and costs already
# paid are not refunded, which is why nothing here touches resources or undoes
# an announcement cost. Priority afterwards is handled by the caller's normal
# post-resolution path (pass_priority hands it to the turn player).
static func _interrupt_link(state: GameState, card_id: String,
		source_card_id: String, db = null) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var idx := -1
	for i in state.pending_actions.size():
		var pa := state.pending_actions[i] as PendingAction
		if str(pa.params.get("card_id", "")) == card_id:
			idx = i
			break
	if idx < 0:
		return events
	var link := state.pending_actions[idx] as PendingAction
	state.pending_actions.remove_at(idx)
	events.append(GameEvent.link_interrupted(card_id, source_card_id,
			link.source_player))
	var card := state.get_card(card_id)
	if card:
		events.append_array(GameLogic.move_card(state, card_id,
				card.owner + "_graveyard"))
	return events


# Point Blank: "target ATTACKER" (dark_portal_37). A target-narrowing rider on
# an ordinary deal_damage_to_target, not a target kind of its own — so the
# packet pipeline, the replacement effects (Chromatic Cloak's ability +1,
# Aspect of the Hawk's ranged +1) and the AI's damage math are all inherited.
# Per 602.1 a proposed attacker BECOMES an attacker as the combat step starts,
# so the pool is non-empty from the attack window onward; our combats are
# 1-on-1, so "target attacker" is the single `combat_attacker`.
static func _instant_targets_attacker_only(def: CardDef) -> bool:
	return _has_effect_flag(def, "target_attacker")


static func _is_combat_attacker(state: GameState, target_id: String) -> bool:
	return target_id != "" and state.combat_attacker == target_id


# Point Blank's "If your hero is defending" clause. Rule 602.3: defending exists
# only AFTER the protect point, so the defend window must be open with this
# player's hero as the settled defender — during the attack window the hero is
# merely a PROPOSED defender and the clause is false. Blink's `hero_defending`
# condition, and like it this is checked at RESOLUTION only (709.2c: "if some of
# the link is impossible to perform, only as much as possible is performed" —
# here, nothing).
#
# The card is therefore perfectly LEGAL to play outside a defend window and
# simply fizzles. That is not a nicety: 707.1's announcement sequence checks
# modes, X, targets and costs and never asks whether the effect will accomplish
# anything, and a future "when you play a <class> ability" payoff would make a
# deliberately fizzling play worth something. Refusing the announcement instead
# would be an engine-only use restriction the card doesn't print — the exact
# mistake data/rules_deviations.md records under "RESOLVED — For the Horde! /
# Rayder / Ryn Dreamstrider off-turn lockout". The convenience half lives in
# the `mute_when:hero_not_defending` token instead.
#
# A hero that stepped in as PROTECTOR qualifies: 602.2 makes the protector the
# proposed defender, which 602.3 then makes the defender.
static func hero_defending_condition_ok(state: GameState, def: CardDef,
		player_id: String) -> bool:
	if not _has_effect_flag(def, "require_hero_defending"):
		return true
	var ps := state.players.get(player_id) as PlayerState
	if not ps or ps.hero_instance_id == "":
		return false
	if not state.combat_defend_window:
		return false
	return state.combat_defender == ps.hero_instance_id


static func _instant_targets_ally_only(def: CardDef) -> bool:
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0] in ["destroy_target", "exhaust_target", "return_to_hand", "attach",
				"grant_keyword_target", "buff_atk_target", "ally_atk_damage"] \
				and parts.size() > 1 \
				and parts[1] in ["ally", "friendly_ally", "opposing_ally",
					"exhausted_ally", "damaged_ally", "pet"]:
			return true
		# Ravenous Bite: BOTH announced targets are allies (parts[1..] are the
		# signed amounts, not a target kind).
		if parts[0] == "atk_swing":
			return true
		# Lightning Storm: every announced target is an ally (parts[1] is the
		# literal "X" damage pool, not a target kind).
		if parts[0] == "divided_damage":
			return true
	return false


# Whether a targeted def's printed target is a CHARACTER ("target hero or ally"
# — Quick Strike, Natural Selection's heal, Bash, Fireball). _is_legal_target
# alone only asks "is it in play", which let a click land on an in-play ability
# (an attachment, an ongoing ability, an equipment) — a card with no health that
# can't receive damage at all. This is the hero-or-ally counterpart of
# _instant_targets_ally_only and is checked LAST in the target-kind chain, so
# the narrower kinds (ally / friendly_ally / weapon / hero) keep priority.
static func _instant_targets_hero_or_ally_only(def: CardDef) -> bool:
	if def == null:
		return false
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0] in ["deal_damage_to_target", "heal_target",
				"deal_damage_weapon_atk", "prevent_hero_damage_from_target"]:
			return true
		if parts[0] in ["exhaust_target", "attach", "grant_keyword_target"] \
				and parts.size() > 1 and parts[1] == "hero_or_ally":
			return true
	return false


# Healing Touch (`heal_target:N`): the heal amount of a TOP-LEVEL heal segment,
# 0 when the def has none. Deliberately matches only parts[0] — an activated
# power (`activated_power:1:heal_target:2:…`, The Hammer of Grace), an
# enter-play trigger (`on_enter:heal_target:2`, Ra'chee) and a modal mode
# (`mode:heal_target:3`, Natural Selection) all carry the same word further
# along their own segment and are NOT this. Used by the AI to recognise the
# card as a friendly-only heal.
static func _heal_target_amount(def: CardDef) -> int:
	if def == null:
		return 0
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "heal_target" and parts.size() > 1:
			return int(parts[1])
	return 0


# WHO IS HEALING — the ONE place a heal's source is decided.
#
# `heal_target` and `heal_party` are each reached from four different shapes (a
# top-level hand segment, a modal mode, an `on_enter` trigger and an
# `activated_power`), and the printed text does NOT agree across them about the
# healer: Healing Touch and The Hammer of Grace say "YOUR HERO heals", while
# Freya Lightsworn, Ra'chee and Seva Shadowdancer say the CARD ITSELF heals.
# That distinction is not cosmetic — Hide of the Wild's `hero_heal_bonus` keys
# on the hero being the healer, so getting it wrong silently adds or drops a
# point of healing.
#
# So the source rides the recipe rather than being inferred from the shape:
# the default is the controller's HERO, and a card whose text names itself
# carries the bare `heal_source:self` rider segment. That default is the
# INVERSE of `hero_deals_damage` (Ritual Sacrifice), where the card is the
# default and the rider names the hero — deliberately, because the two idioms
# run opposite ways: damage is usually dealt by the card, healing is usually
# done by "your hero", and in each case the rider names the minority. A
# top-level hand ability has no in-play card to be a source at all, which is
# what settles it.
#
# CONTRACT: every heal whose card text names a healer must pass this function's
# result to GameLogic.heal as `source_id`. A heal that names nobody (a combat
# trigger cleaning its own card, an attachment) keeps its own key and its own
# source, and never reaches here.
static func heal_source_id(def: CardDef, state: GameState, card_id: String,
		controller: String) -> String:
	if def != null:
		for entry in def.effects.split("|"):
			var parts := entry.strip_edges().split(":")
			if parts[0].strip_edges() == "heal_source" \
					and parts.size() > 1 and parts[1].strip_edges() == "self":
				return card_id
	var hero := state.get_hero(controller)
	return hero.instance_id if hero else card_id


# Prayer of Healing (`heal_party:N`): the amount of a TOP-LEVEL party-heal
# segment, 0 when the def has none. Deliberately matches only parts[0] — an
# activated power (`activated_power:0:heal_party:1`, Lady Courtney Noel) and an
# enter-play trigger (`on_enter:heal_party:2`, Stylean Silversteel) carry the
# same word further along their own segment and are NOT this. Used by the AI to
# recognise the card as a friendly-only sweep worth holding on an undamaged
# board.
static func _top_level_heal_party_amount(def: CardDef) -> int:
	if def == null:
		return 0
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "heal_party" and parts.size() > 1:
			return int(parts[1])
	return 0


# ── Ravenous Bite (azeroth_44) — `atk_swing:A1:A2` ────────────────────────────
# "Target ally has +3 ATK this turn. Target ally has -3 ATK this turn." Two
# INDEPENDENT ally targets announced in order with the play (target_id gets A1,
# target_id_2 gets A2). Not modal and not Chain Lightning's "up to N" list:
# both picks are mandatory, both must be legal (706 — Untargetable allies are
# excluded from BOTH slots, unlike Multi-Shot), and the same ally may be picked
# twice (the two grants then cancel out on the board, which is legal and
# occasionally forced when only one ally is in play).
static func atk_swing_amounts(def: CardDef) -> Array:
	var amounts: Array = []
	if not def:
		return amounts
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0] == "atk_swing":
			for i in range(1, parts.size()):
				amounts.append(int(parts[i]))
			break
	return amounts


static func is_atk_swing_def(def: CardDef) -> bool:
	return def != null and _has_effect_flag_prefix(def, "atk_swing")


# Both announced targets must be legal allies (706). Used at submission; each
# target is re-checked independently at resolution.
static func _can_play_atk_swing(state: GameState, action: PendingAction, db) -> bool:
	for key in ["target_id", "target_id_2"]:
		var tid: String = action.params.get(key, "")
		if not _is_legal_target(state, tid, db, false, action.source_player) or not _is_ally(state, tid):
			return false
	return true


# ── Crushing Blow (dark_portal_120) — `choose_destroy:armor:weapon` ───────────
# "Choose one or both: Destroy target armor; or destroy target weapon." Two
# INDEPENDENT, individually OPTIONAL targets announced with the play — target_id
# for the armor half (kinds[0]), target_id_2 for the weapon half (kinds[1]),
# either of which may be "" to skip that half. At least one must be chosen
# (707.1c — "one or both"). Each half is a real target of its OWN kind (706),
# re-checked independently at resolution (709.2a) — killing/bouncing one target
# in response fizzles only that half, Ravenous Bite's shape with the mandatory
# halves made individually optional. Either player's armor/weapon is legal (no
# "opposing" clause).
static func choose_destroy_kinds(def: CardDef) -> Array:
	var kinds: Array = []
	if not def:
		return kinds
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0] == "choose_destroy":
			for i in range(1, parts.size()):
				kinds.append(parts[i].strip_edges().to_lower())
			break
	return kinds


static func is_choose_destroy_def(def: CardDef) -> bool:
	return def != null and _has_effect_flag_prefix(def, "choose_destroy")


# Is target_id a legal destroy target of the given KIND ("armor"/"weapon")?
static func _is_destroyable_kind(state: GameState, target_id: String,
		kind: String, db) -> bool:
	match kind:
		"armor":
			return _is_destroyable_armor(state, target_id, db)
		"weapon":
			return _is_weapon_equipment(state, target_id, db)
	return false


# At least one of target_id (kinds[0]) / target_id_2 (kinds[1]) must be
# announced and a legal target of its own kind; an empty slot is a legal skip.
static func _can_play_choose_destroy(state: GameState, def: CardDef,
		action: PendingAction, db) -> bool:
	var kinds := choose_destroy_kinds(def)
	if kinds.is_empty():
		return false
	var slot_keys := ["target_id", "target_id_2"]
	var any_chosen := false
	for i in kinds.size():
		if i >= slot_keys.size():
			break
		var tid: String = action.params.get(slot_keys[i], "")
		if tid == "":
			continue
		any_chosen = true
		if not _is_legal_target(state, tid, db, false, action.source_player) \
				or not _is_destroyable_kind(state, tid, kinds[i], db):
			return false
	return any_chosen


# Highlight probe: lit while ANY of the card's kinds has a legal candidate
# anywhere on the board (706-filtered) — dark only when both pools are empty.
static func _any_choose_destroy_candidate(state: GameState, def: CardDef, db,
		player_id := "") -> bool:
	for kind in choose_destroy_kinds(def):
		for cid in get_destroy_kind_candidates(state, db, kind):
			if _is_legal_target(state, cid, db, false, player_id):
				return true
	return false


# Destroys whichever of the two announced halves are still legal at resolution
# (706 / glossary 4217 — a target that left play or became Untargetable in the
# response window fizzles only its own half); a skipped ("") slot never fires.
static func _apply_choose_destroy(state: GameState, action: PendingAction,
		def: CardDef, source_id: String, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var kinds := choose_destroy_kinds(def)
	var keys := ["target_id", "target_id_2"]
	for i in kinds.size():
		if i >= keys.size():
			break
		var tid: String = action.params.get(keys[i], "")
		if tid == "":
			continue
		if _is_legal_target(state, tid, db, false, action.source_player) \
				and _is_destroyable_kind(state, tid, kinds[i], db):
			events.append_array(_destroy_card_trigger(state, tid, source_id, db))
	return events


# -- Expose Armor (azeroth_98) - `destroy_targets_per_cost_removed:armor` ------
#
# "As an additional cost to play Expose Armor, remove up to five Combo cards in
# your graveyard from the game. Destroy X target armor, where X is the number of
# Combo cards removed."
#
# EVISCERATE'S TWIN. The cost half is that card's verbatim - the same
# `play_cost_rfg_graveyard:Combo:5` segment, the same `cost_ids` param, paid at
# ANNOUNCEMENT (412.2) and marked non-retractable - so nothing here touches it.
# What is new is what the removed count BUYS: Eviscerate spends it on the AMOUNT
# of one packet (`damage_per_cost_removed`), this spends it on the NUMBER OF
# TARGETS. That is rule 707.1d's "variable number of targets", and both clauses
# of that rule are the card:
#
#   * "you must FIRST choose that number and then choose those targets" - the
#     graveyard picks come before board targeting, which is the order the router
#     already used for Eviscerate (there, to show the cursor the real damage).
#   * "The link can't be added unless legal choices can be made for ALL of its
#     targets" - so X is CAPPED BY THE BOARD, and that is the real difference in
#     play. Eviscerate always exiles the maximum, a card in a graveyard doing no
#     work for anyone; here exiling more Combo cards than there is armor to break
#     is an ILLEGAL announcement, so this card can never over-spend the
#     graveyard. `expose_max_targets` is the ONE read of that cap, shared by the
#     browser's ceiling and the AI.
#
# The picks ride `target_ids` (never `target_id`) and must be DISTINCT: per 706.1
# a card may be chosen "only once for each instance of the word target", which is
# Multi-Shot's and Cleave's rule too. Lightning Storm's `target_ids` allows
# repeats only because it DIVIDES an amount - one entry per point of damage, an
# encoding rather than several targets.
#
# X = 0 IS A LEGAL ANNOUNCEMENT and does nothing: "up to five" includes zero, and
# 707.1d is satisfied vacuously by a link with no targets to choose. Refusing it
# would be an engine-only use restriction the card doesn't print - the For the
# Horde! / Point Blank deviation - so the card stays playable at any X and the
# convenience half lives in `mute_when:no_armor_in_play+no_rfg_cost_cards`
# instead. The highlight probe therefore never darks it (`_instant_needs_target`
# deliberately does not list this key, so the probe returns true above).
static func destroy_targets_per_cost_kind(def: CardDef) -> String:
	if not def:
		return ""
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "destroy_targets_per_cost_removed" \
				and parts.size() > 1:
			return parts[1].strip_edges().to_lower()
	return ""


static func is_destroy_targets_per_cost_def(def: CardDef) -> bool:
	return destroy_targets_per_cost_kind(def) != ""


# The most targets this play could legally announce right now - the printed cost
# maximum, what the graveyard can actually pay, and (707.1d) how many legal
# targets of the kind exist on the board. Zero is a legal answer; the card is
# then still announceable and simply does nothing.
static func expose_max_targets(state: GameState, player_id: String,
		def: CardDef, db) -> int:
	var kind := destroy_targets_per_cost_kind(def)
	if kind == "":
		return 0
	var spec := play_cost_rfg_graveyard_spec(def)
	if spec.is_empty():
		return 0
	var cap: int = int(spec.get("max", 0))
	var payable: int = get_play_rfg_cost_candidates(state, player_id, def, db).size()
	if payable < cap:
		cap = payable
	var legal := 0
	for cid in get_destroy_kind_candidates(state, db, kind):
		if _is_legal_target(state, cid, db, false, player_id) \
				and _is_destroyable_kind(state, cid, kind, db):
			legal += 1
	return legal if legal < cap else cap


# Submission gate: exactly one target per Combo card announced (707.1d - X is
# the number REMOVED, not a free choice), every one DISTINCT, legal (706) and of
# the card's own kind. `_expose_probe` relaxes ONLY the count, so the router and
# the AI can test a partial list one click at a time; a real submission never
# carries it. The cost picks themselves are validated by _play_cost_rfg_ok, which
# both play paths already call - this gate only reads their COUNT.
static func _can_play_destroy_targets_per_cost(state: GameState, def: CardDef,
		action: PendingAction, db) -> bool:
	var kind := destroy_targets_per_cost_kind(def)
	if kind == "":
		return false
	if action.params.get("_skip_target_check", false):
		return true
	var want: int = (action.params.get("cost_ids", []) as Array).size()
	var picks: Array = action.params.get("target_ids", [])
	if picks.size() > want:
		return false
	if picks.size() != want and not bool(action.params.get("_expose_probe", false)):
		return false
	var seen := {}
	for tid in picks:
		if seen.has(tid):
			return false
		seen[tid] = true
		if not _is_legal_target(state, tid, db, false, action.source_player) \
				or not _is_destroyable_kind(state, tid, kind, db):
			return false
	return true


# Resolution: every announced target is re-checked ON ITS OWN (706 / glossary
# 4217), so armor destroyed, bounced or made Untargetable in the response window
# fizzles only its own slot and the rest still go - Crushing Blow's per-half
# rule, applied over a list. The cost was paid at announcement either way.
static func _apply_destroy_targets_per_cost(state: GameState, action: PendingAction,
		def: CardDef, source_id: String, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var kind := destroy_targets_per_cost_kind(def)
	for tid: String in action.params.get("target_ids", []):
		if _is_legal_target(state, tid, db, false, action.source_player) \
				and _is_destroyable_kind(state, tid, kind, db):
			events.append_array(_destroy_card_trigger(state, tid, source_id, db))
	return events


# ── Shock and Soothe (dark_portal_100) — `deal_damage_and_heal` as a hand card ─
# "Your hero deals 3 nature damage to target hero or ally and heals 3 damage
# from ANOTHER target hero or ally." Same effect key as the Grennan hero power /
# Hierophant Caydiem ally power (params: target_id = damage, heal_target_id =
# heal), now reachable from the play_instant / play_ability paths. Both slots are
# real targets (706 — Untargetable blocks either), they must be DISTINCT
# ("another"), and each is re-checked independently at resolution, so killing or
# bouncing one in response fizzles only that half.
static func is_damage_and_heal_def(def: CardDef) -> bool:
	return def != null and _has_effect_flag_prefix(def, "deal_damage_and_heal")


static func _can_play_damage_and_heal(state: GameState, action: PendingAction, db) -> bool:
	var dmg_id:  String = action.params.get("target_id", "")
	var heal_id: String = action.params.get("heal_target_id", "")
	if dmg_id == heal_id:
		return false
	for tid in [dmg_id, heal_id]:
		if not _is_legal_target(state, tid, db, false, action.source_player) or not _is_hero_or_ally(state, tid, db):
			return false
	return true


# ── Lightning Storm (dark_portal_98) — `divided_damage:X:TYPE:ally` ───────────
# "Your hero deals X nature damage divided as you choose to any number of
# target allies." (cost "2+X", so the announced X is BOTH the price and the
# damage pool — see _can_afford_play / GameState.get_play_cost, which already
# apply Elemental Focus' discount to `cost_base + X`, so a discount lets the
# player announce a bigger X for the same resources.)
#
# The division is announced as `target_ids`: a list of exactly X ally ids in
# pick order, WITH repeats allowed — one entry per point of damage, which is
# what makes "divided as you choose" a plain click sequence (X clicks) instead
# of a bespoke allocation widget. Every entry is a real target (706 —
# Untargetable allies are excluded, unlike Multi-Shot's select-don't-target
# exception), and the pool is allies only: heroes are never legal.
#
# At resolution the picks are tallied per ally and each distinct target takes
# ONE packet of its total, in first-pick order (see the `divided_damage` branch
# of _resolve_play_instant) — so replacement effects and per-damage riders see
# one 3-damage hit rather than three 1-damage hits.
static func is_divided_damage_def(def: CardDef) -> bool:
	return def != null and _has_effect_flag_prefix(def, "divided_damage")


static func divided_damage_type(def: CardDef) -> String:
	if not def:
		return ""
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "divided_damage" and parts.size() > 2:
			return parts[2].to_lower().strip_edges()
	return ""


# Announced picks must all be legal allies, and there must be exactly X of them
# (every point of the pool is spent — the card divides X, it doesn't waste it).
# `_divided_probe` relaxes ONLY the count, for the UI/AI to test one click at a
# time while the list is still being built; a real submission never carries it.
static func _can_play_divided_damage(state: GameState, action: PendingAction, db) -> bool:
	var x := int(action.params.get("x_value", 0))
	if x < 1:
		return false
	var picks: Array = action.params.get("target_ids", [])
	if picks.is_empty() or picks.size() > x:
		return false
	if picks.size() != x and not bool(action.params.get("_divided_probe", false)):
		return false
	for tid in picks:
		if not _is_legal_target(state, tid, db, false, action.source_player) or not _is_ally(state, tid):
			return false
	return true


# Two distinct legal hero-or-ally targets must exist for the card to be
# announceable (706.2) — drives the hand highlight probe. Two heroes are always
# in play, so this only goes dark in exotic Untargetable states.
static func _has_two_legal_hero_or_ally_targets(state: GameState, db) -> bool:
	var seen := 0
	for pid in ["p1", "p2"]:
		for card: CardInstance in state.cards_in_play(pid):
			if _is_hero_or_ally(state, card.instance_id, db) \
					and _is_legal_target(state, card.instance_id, db):
				seen += 1
				if seen >= 2:
					return true
	return false


# Coup de Grâce (`destroy_target:exhausted_ally`): "Destroy target exhausted
# ally." A subset of the ally-only restriction — the target ally must also be
# exhausted. Checked at submission and re-checked at resolution (706).
static func _destroy_requires_exhausted(def: CardDef) -> bool:
	return destroy_target_kind(def) == "exhausted_ally"


# -- Execute (azeroth_141) -- `destroy_target:damaged_ally` -------------------
# "Destroy target ally with damage on it." Coup de Grace's `exhausted_ally`
# narrowing with the STATE changed from exhausted to damaged -- a third
# narrowing of the ally-only branch beside `exhausted_ally` and `undead_ally`,
# so submission, the resolution re-check and the router's can_submit-filtered
# target list all share one predicate.
#
# "Damage on it" is DAMAGE COUNTERS, not missing health: any single point makes
# it legal, and it is not a threshold -- so a 1-damage ping off a Searing Totem
# arms a 1-cost hard removal on anything. HEALING TAKES IT BACK, which is what
# an opponent can actually do about it (Lady Courtney Noel, Healing Stream
# Totem, Maxum Ironbrew's own defend trigger), and a target healed to full in
# the response window FIZZLES the destroy (706 / glossary 4217, the card still
# spent) exactly as a Coup de Grace target that readies does.
#
# Read off the INSTANCE (`damage_taken`), so a blanked card (Polymorph) is still
# damaged -- 700.3 empties the text box, not the damage counters on the card.
# Either party's allies are legal ("target ally with damage on it", no
# "opposing" clause), so a human may finish their own.
static func _destroy_requires_damaged(def: CardDef) -> bool:
	return destroy_target_kind(def) == "damaged_ally"


static func _is_damaged_ally(state: GameState, target_id: String, db) -> bool:
	var card := state.get_card(target_id)
	return card != null and card.damage_taken > 0 \
			and _is_ally(state, target_id) \
			and _is_legal_target(state, target_id, db)


static func _is_exhausted_ally(state: GameState, target_id: String, db) -> bool:
	var card := state.get_card(target_id)
	return card != null and card.is_exhausted \
			and _is_ally(state, target_id) \
			and _is_legal_target(state, target_id, db)


# Backstab (`deal_damage_weapon_atk:3:melee|target_must_be_exhausted`): "target
# EXHAUSTED hero or ally." Coup de Grâce's restriction as a generic RIDER rather
# than as a target kind, and reaching a HERO too — so it narrows whatever pool
# the card already announces instead of replacing it.
#
# Checked at submission, in the highlight probe, and RE-CHECKED at resolution,
# which is the interesting half: a target that READIES in the response window is
# no longer legal and the spell fizzles, card still spent (706 / glossary 4217).
static func target_must_be_exhausted(def: CardDef) -> bool:
	return def != null and _has_effect_flag(def, "target_must_be_exhausted")


# Is this character exhausted AND a legal target right now? The one read behind
# the rider's three call sites, so they cannot disagree.
static func _is_exhausted_character(state: GameState, target_id: String, db) -> bool:
	var card := state.get_card(target_id)
	return card != null and card.is_exhausted \
			and _is_hero_or_ally(state, target_id, db) \
			and _is_legal_target(state, target_id, db)


# Whether ANY legal exhausted hero or ally exists on the board (either party) —
# the no-target probe for the rider above, so Backstab darks on a fully ready
# board (706.2).
static func _any_exhausted_character(state: GameState, db) -> bool:
	for pid: String in state.players:
		var ps := state.players.get(pid) as PlayerState
		if ps and ps.hero_instance_id != "" \
				and _is_exhausted_character(state, ps.hero_instance_id, db):
			return true
		for ally: CardInstance in state.cards_in_zone(pid + "_ally_row"):
			if _is_exhausted_character(state, ally.instance_id, db):
				return true
	return false


# Whether ANY legal exhausted-ally target exists on the board (either party).
# Backs the no-target probes for Coup de Grâce and for Lhurg Venomblade's
# `exhausted_ally` power target kind, so neither lights up with nothing to kill.
static func _any_exhausted_ally(state: GameState, db) -> bool:
	for pid: String in state.players:
		for ally: CardInstance in state.cards_in_zone(pid + "_ally_row"):
			if _is_exhausted_ally(state, ally.instance_id, db):
				return true
	return false


# Wyneth Harridan ("(3), [Activate] -> Destroy target Undead ally"): the
# `undead_ally` power target kind. Lhurg Venomblade's `exhausted_ally` pool with
# the filter changed from a STATE to a RACE — matched as a substring of the
# ally's `tags` OR its `card_subtype`, since the two CSV conventions differ (a
# real ally carries "Undead Priest" in tags, a TOKEN carries its race in
# subtype). Read through effective_def, so a blanked card (Polymorph) keeps its
# printed race — 700.3 empties the text box, not the type line. Either party's
# allies are legal (the printed text says simply "target Undead ally").
static func _is_undead_ally(state: GameState, target_id: String, db) -> bool:
	if not _is_ally(state, target_id) or not _is_legal_target(state, target_id, db):
		return false
	var def := state.effective_def(target_id, db) if db else null
	if not def:
		return false
	return "Undead" in def.tags or "Undead" in def.card_subtype


# Whether ANY legal Undead ally is in play (either party). Backs the no-target
# highlight probe, so Wyneth goes dark on a board with nothing to kill.
static func _any_undead_ally(state: GameState, db) -> bool:
	for pid: String in state.players:
		for ally: CardInstance in state.cards_in_zone(pid + "_ally_row"):
			if _is_undead_ally(state, ally.instance_id, db):
				return true
	return false


# True when at least one ally in play, either party, is a legal target (706).
# Backs the no-target highlight probe for "ally"-kind activated powers.
static func _any_legal_ally_target(state: GameState, db) -> bool:
	for pid: String in state.players:
		for ally: CardInstance in state.cards_in_zone(pid + "_ally_row"):
			if _is_legal_target(state, ally.instance_id, db):
				return true
	return false


# ── Sacrifice-an-ally play cost (Sever the Cord) ──────────────────────────────
#
# "As an additional cost to play Sever the Cord, destroy an ally in your party."
# The activated-power `sacrifice_ally` EXTRACOST pays at RESOLUTION (a source
# killed in response no-ops the cost); this is the HAND-CARD form and pays at
# ANNOUNCEMENT (rule 412.2, like The Love Potion's exhaust_allies) — which is
# the whole point of the card: bounce or kill the target in response and the
# sacrifice has still been spent, for nothing.
#
# The sacrifice rides the play as `sacrifice_id` (its own pick, never target_id
# — the effect targets a different ally). Announcing the sacrifice as the
# destroy target too is LEGAL, since targets are chosen before costs are paid;
# it simply fizzles at resolution (706).
static func play_cost_sacrifices_ally(def: CardDef) -> bool:
	return def != null and _has_effect_flag_prefix(def, "play_cost_sacrifice_ally")


# Allies in `player_id`'s party that may pay the cost — any ally_row card,
# ready or exhausted, totems included (305.3a: a Totem is an ally).
static func get_play_sacrifice_candidates(state: GameState, player_id: String) -> Array:
	var result: Array = []
	for ally: CardInstance in state.cards_in_zone(player_id + "_ally_row"):
		result.append(ally.instance_id)
	return result


# Submission gate: the announced sacrifice must be one of them. The highlight
# probe (`_skip_target_check`) only asks that SOME ally could pay.
static func _play_cost_sacrifice_ok(state: GameState, def: CardDef,
		action: PendingAction) -> bool:
	if not play_cost_sacrifices_ally(def):
		return true
	var cands := get_play_sacrifice_candidates(state, action.source_player)
	if action.params.get("_skip_target_check", false):
		return not cands.is_empty()
	return action.params.get("sacrifice_id", "") in cands


# ── Put-damage-on-your-hero play cost (Life Tap) ───────────────────
#
# "As an additional cost to play Life Tap, put 2 damage on your hero."
# Sever the Cord's announcement-time (412.2) additional cost with the currency
# changed from a destroyed ally to the caster's own HEALTH — so unlike every
# sacrifice cost there is nothing to pick and nothing to announce: the card
# names YOUR HERO, a hero is always in play, and the cost is therefore always
# payable. No submission gate, no candidate pool, and the highlight probe never
# darks the card.
#
# Rule 405.3 is the whole cost: *put*, not dealt, so it is unpreventable (armor,
# Devotion Aura's reduction and every counted shield do nothing about it), feeds
# no damage watcher (Skorn, Cold Blood, Berserking's counters, Thysta's "if no
# damage was dealt this turn" — which then FIRES), and it can be exactly fatal:
# playing this at or below the cost is a state-based loss (118.4/704), which is
# why the payment site runs the hero death check itself.
#
# Paid at ANNOUNCEMENT, so interrupting the link (711) or otherwise answering it
# leaves the damage paid for nothing — and because health can be healed but a
# payment can't be un-made, the announcement is marked non-retractable.
static func play_cost_puts_damage_on_hero(def: CardDef) -> bool:
	return def != null and _has_effect_flag_prefix(def, "play_cost_put_damage_hero")


# How much. 0 when the def carries no such segment.
static func play_cost_hero_damage_amount(def: CardDef) -> int:
	if not def:
		return 0
	for segment in def.effects.split("|"):
		var parts := segment.strip_edges().split(":")
		if parts[0] == "play_cost_put_damage_hero":
			return int(parts[1]) if parts.size() > 1 else 0
	return 0


# ── Exile-Combo-cards-from-your-graveyard play cost (Eviscerate) ──────────────
#
# "As an additional cost to play Eviscerate, remove up to five Combo cards in
# your graveyard from the game. Your hero deals X melee damage to target hero or
# ally, where X is 2 plus the number of Combo cards removed."
#
# Sever the Cord's announcement-time (412.2) additional cost with the currency
# changed from a body in play to CARDS IN YOUR OWN GRAVEYARD, and the engine's
# first additional cost that is a MULTI-pick. Two things follow from that.
#
#  * The picks ride their own `cost_ids` param, never `target_ids` — the effect
#    announces a board target of its own (`target_id`), which is exactly why this
#    is a `play_cost_*` rider rather than a `graveyard_to_rfg:` requirement
#    segment: that segment routes its picks into `target_ids` and would collide.
#  * "UP TO five" includes zero, so the cost is ALWAYS payable — no submission
#    gate on the pool being non-empty, and the highlight probe never darks the
#    card (contrast Sever the Cord, unplayable with an empty party).
#
# Paid at ANNOUNCEMENT, so interrupting the link (711) or otherwise answering it
# leaves the cards exiled for nothing; a card removed from the game can't be put
# back, so the announcement is marked non-retractable (`_cost_paid_irreversibly`).
#
# Format: play_cost_rfg_graveyard:TAG:MAX. TAG is matched as a SUBSTRING of the
# type-line tags column — the `gy_tag` / `form_break` / `ability_cost_mod_by_tag`
# convention — so "Combo" matches "Combat Combo", "Assassination Combo" and
# "Feral Combo" alike, and never "Assassination Finishing Move".
static func play_cost_rfg_graveyard_spec(def: CardDef) -> Dictionary:
	if not def:
		return {}
	for segment in def.effects.split("|"):
		var parts := segment.strip_edges().split(":")
		if parts[0].strip_edges() == "play_cost_rfg_graveyard" and parts.size() >= 3:
			return {"tag": parts[1].strip_edges(), "max": int(parts[2])}
	return {}


# Cards in the caster's OWN graveyard that may pay it — "Combo cards in YOUR
# graveyard", so the opponent's pile is never legal.
static func get_play_rfg_cost_candidates(state: GameState, player_id: String,
		def: CardDef, db) -> Array:
	var result: Array = []
	var spec := play_cost_rfg_graveyard_spec(def)
	if spec.is_empty() or not db:
		return result
	var tag: String = spec.get("tag", "")
	for card: CardInstance in state.cards_in_zone(player_id + "_graveyard"):
		var c_def := db.get_def(card.card_def_id) as CardDef
		if not c_def:
			continue
		if tag != "" and not (tag in c_def.tags):
			continue
		result.append(card.instance_id)
	return result


# Submission gate: every announced pick must be a DISTINCT candidate and there
# may be at most MAX of them. Zero picks is always legal ("up to"), so the
# highlight probe (`_skip_target_check`) never refuses the card.
static func _play_cost_rfg_ok(state: GameState, def: CardDef,
		action: PendingAction, db) -> bool:
	var spec := play_cost_rfg_graveyard_spec(def)
	if spec.is_empty():
		return true
	if action.params.get("_skip_target_check", false):
		return true
	var picks: Array = action.params.get("cost_ids", [])
	if picks.size() > int(spec.get("max", 0)):
		return false
	var cands := get_play_rfg_cost_candidates(state, action.source_player, def, db)
	var seen := {}
	for pick_id in picks:
		if seen.has(pick_id) or not (pick_id in cands):
			return false
		seen[pick_id] = true
	return true


# Eviscerate: "…where X is 2 plus the number of Combo cards REMOVED." The payoff
# rider on the damage effect (0 when the def carries none), so the damage itself
# stays an ordinary `deal_damage_to_target` and inherits the targeting, the
# packet pipeline and the replacement effects unchanged. The count is captured
# onto the action as the cost is paid (`_gy_cost_removed`) — Mezzik Darkspark's
# `_sac_atk` trick, since by resolution the cards are already out of the game.
static func damage_per_cost_removed(def: CardDef) -> int:
	if not def:
		return 0
	for segment in def.effects.split("|"):
		var parts := segment.strip_edges().split(":")
		if parts[0].strip_edges() == "damage_per_cost_removed":
			return int(parts[1]) if parts.size() > 1 else 0
	return 0


# ── Sacrifice-a-Pet play cost (Dark Pact) ──────────────────────────────────────
#
# "As an additional cost to play Dark Pact, destroy one of your Pets. Draw X
# cards, where X is the cost of the Pet you destroyed." Sever the Cord's
# announcement-time (412.2) sacrifice narrowed to Pets, with no separate
# target — the sacrifice IS the entire cost and the card's only pick, so it
# rides as `sacrifice_id` (never `target_id`, matching the convention) and the
# card is unplayable with no Pet in play (the highlight probe goes dark).
static func play_cost_sacrifices_pet(def: CardDef) -> bool:
	return def != null and _has_effect_flag_prefix(def, "play_cost_sacrifice_pet")


# Pets in `player_id`'s party that may pay the cost (rule 414.3b subtype).
static func get_play_pet_sacrifice_candidates(state: GameState, player_id: String,
		db) -> Array:
	var result: Array = []
	if db == null:
		return result
	for ally: CardInstance in state.cards_in_zone(player_id + "_ally_row"):
		var def := db.get_def(ally.card_def_id) as CardDef
		if def and def.card_subtype == "Pet":
			result.append(ally.instance_id)
	return result


static func _play_cost_sacrifice_pet_ok(state: GameState, def: CardDef,
		action: PendingAction, db) -> bool:
	if not play_cost_sacrifices_pet(def):
		return true
	var cands := get_play_pet_sacrifice_candidates(state, action.source_player, db)
	if action.params.get("_skip_target_check", false):
		return not cands.is_empty()
	return action.params.get("sacrifice_id", "") in cands


# The draw amount for `draw:x_from_sacrifice` (Dark Pact): the PRINTED cost of
# the Pet just destroyed to pay the cost. The CardInstance survives in its
# owner's graveyard (only its zone changed), so this reads live off the same
# `sacrifice_id` the announcement destroyed — no need to stash the amount.
static func _sacrifice_pet_draw_amount(state: GameState, sacrifice_id: String, db) -> int:
	if db == null or sacrifice_id == "":
		return 0
	var card := state.get_card(sacrifice_id)
	if not card:
		return 0
	var def := db.get_def(card.card_def_id) as CardDef
	return printed_cost(def)


# ── Skewer (azeroth_155) — `ally_atk_damage:ally` ─────────────────────────────
# "Choose an ally in your party. It deals damage equal to its ATK to target
# ally."
#
# Two picks, of two DIFFERENT kinds:
#   * the SOURCE ally is *chosen*, not targeted ("choose an ally in your
#     party") — so Untargetable (706) does not restrict it, and it rides the
#     play as its own `source_id` param, never target_id (Sever the Cord's
#     sacrifice_id shape).
#   * the VICTIM is a real target ("target ally"), either party's, so all the
#     ally-only machinery (_instant_needs_target / _instant_targets_ally_only /
#     the highlight probe / the router's can_submit-filtered target list)
#     covers it with no new code.
#
# The amount is the source's ATK read LIVE at RESOLUTION (709.2b — nothing here
# is locked in at announcement but the two picks), which is the card's whole
# trick: announced while your ally is already attacking (602.1 — a proposed
# attacker becomes an attacker and starts attacking as the combat step starts,
# i.e. from the attack window onward), a "+N ATK while attacking" aura (Zorm
# Stonefury) is counted, and an aura that dies in the response window is not.
# The damage is dealt by the ALLY, not by your hero — so it is NOT tagged
# `from_ability` (Chromatic Cloak boosts hero ability damage only), and its type
# is MELEE, not the source ally's printed damage type: per 408.3a a packet takes
# the source character's types only when it is created during combat conclusion,
# and this one is created by a modifier that names no type.
static func is_ally_atk_damage_def(def: CardDef) -> bool:
	return def != null and _has_effect_flag_prefix(def, "ally_atk_damage")


# Allies that may be chosen as the damage source — any card in the caster's own
# ally_row, ready or exhausted, totems included (305.3a), and the announced
# target itself if the player insists (an ally can be told to skewer itself:
# both picks are legal separately and the card never says "another").
static func get_ally_atk_source_candidates(state: GameState, player_id: String,
		db = null, pet_target: bool = false) -> Array:
	var result: Array = []
	for ally: CardInstance in state.cards_in_zone(player_id + "_ally_row"):
		# Kill Command (`ally_atk_damage:pet`): the source is a real TARGET and
		# must be a Pet, so 706 applies (Untargetable Pets are out).
		if pet_target and (db == null or not _is_pet(state, ally.instance_id, db)
				or not _is_legal_target(state, ally.instance_id, db, false, player_id)):
			continue
		result.append(ally.instance_id)
	return result


# Kill Command (outland_30): "Target Pet in your party deals melee damage equal
# to its ATK to target ally." Skewer's mechanism with the source turned from a
# CHOICE into a TARGET restricted to Pets — `ally_atk_damage:pet`. Re-checked at
# resolution (706 / 4217): a Pet that left play, stopped being a Pet or became
# Untargetable fizzles the whole effect.
static func ally_atk_source_is_pet_target(def: CardDef) -> bool:
	if def == null or def.effects == "":
		return false
	for entry in def.effects.split("|"):
		var p := entry.strip_edges().split(":")
		if p.size() > 1 and p[0] == "ally_atk_damage" and p[1] == "pet":
			return true
	return false


# Submission gate for the chosen source. The highlight probe
# (`_skip_target_check`) only asks that SOME ally could be chosen — with an
# empty party the card is unplayable (there is nothing to choose).
static func _ally_atk_source_ok(state: GameState, def: CardDef,
		action: PendingAction, db = null) -> bool:
	if not is_ally_atk_damage_def(def):
		return true
	var cands := get_ally_atk_source_candidates(state, action.source_player, db,
			ally_atk_source_is_pet_target(def))
	if action.params.get("_skip_target_check", false):
		return not cands.is_empty()
	return action.params.get("source_id", "") in cands


# ── Cost-banded destroy (Trophy Kill / Prey on the Weak) ──────────────────────
# `target_cost_min:N` / `target_cost_max:N` are RIDERS on an existing
# `destroy_target:ally` segment, not a new target kind — the target is an
# ordinary ally in every other respect, so all the ally-only machinery
# (targeting, friendly-only, the router's can_submit-filtered target list)
# applies unchanged:
#   Trophy Kill      (dark_portal_40, 3): destroy_target:ally|target_cost_min:4
#   Prey on the Weak (dark_portal_85, 2): destroy_target:ally|target_cost_max:4
# Both bands are INCLUSIVE ("4 or more" / "4 or less"), so a cost-4 ally is a
# legal target for either card. Enforced at submission, in the highlight probe
# (the card goes dark when no ally is in the band) and re-checked at resolution
# (706 / glossary 4217 — a target that left play fizzles the destroy).
static func destroy_cost_band(def: CardDef) -> Dictionary:
	var band := {}
	if not def or def.effects == "":
		return band
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts.size() > 1 and parts[0] in ["target_cost_min", "target_cost_max"]:
			band[parts[0].substr(12)] = int(parts[1])
	return band


# The cost a cost band is measured against is the target's PRINTED cost (the
# number in the card's corner), not `get_play_cost` — an in-play ally was paid
# for long ago, and cost-modifying effects apply to cards being PLAYED. For a
# hypothetical "1+X" ally the fixed part is the printed number.
static func printed_cost(def: CardDef) -> int:
	if not def:
		return 0
	if def.cost_x:
		return def.cost_base
	return max(def.cost, 0)


static func _destroy_cost_band_ok(state: GameState, def: CardDef,
		target_id: String, db) -> bool:
	var band := destroy_cost_band(def)
	if band.is_empty():
		return true
	var card := state.get_card(target_id)
	if not card or db == null:
		return false
	var t_def := db.get_def(card.card_def_id) as CardDef
	var cost := printed_cost(t_def)
	if band.has("min") and cost < int(band["min"]):
		return false
	if band.has("max") and cost > int(band["max"]):
		return false
	return true


# Fall Back (`return_to_hand:friendly_ally`), Into the Fray
# (`grant_keyword_target:friendly_ally:ferocity`): "…target ally in your party."
# A subset of the ally-only restriction — the target ally must also be
# controlled by the caster.
static func _instant_targets_friendly_ally_only(def: CardDef) -> bool:
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0] in ["destroy_target", "exhaust_target", "return_to_hand", "attach",
				"grant_keyword_target"] \
				and parts.size() > 1 and parts[1] == "friendly_ally":
			return true
	return false


# Fear (`return_to_hand:opposing_ally`): "…target OPPOSING ally." The exact
# mirror of the friendly-only narrowing above, and like it a subset of the
# ally-only restriction rather than a target kind of its own — so every ally-only
# path (_instant_needs_target, _instant_targets_ally_only, the highlight probe,
# the router's can_submit-filtered target list) covers it with no new UI code.
#
# Like `friendly_ally` and unlike the other narrowings, this one cannot be judged
# from the def alone: it needs to know who is casting. Each call site passes the
# caster, and the RESOLUTION re-check reads it off the spell card's controller —
# so an effect that changes control of the target mid-chain (Infernal, Helwen,
# Staff of Dominance) correctly fizzles the bounce (706 / 4217).
# The target kind of a def's `return_to_hand` segment ("" if it has none):
# "ally" (Withdraw), "friendly_ally" (Fall Back) or "opposing_ally" (Fear).
# Public so the AI can branch on it without re-parsing the effects string.
static func return_to_hand_kind(def: CardDef) -> String:
	if def == null:
		return ""
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "return_to_hand":
			return parts[1].strip_edges() if parts.size() > 1 else "ally"
	return ""


static func _instant_targets_opposing_ally_only(def: CardDef) -> bool:
	if def == null:
		return false
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0] in ["destroy_target", "exhaust_target", "return_to_hand", "attach",
				"grant_keyword_target"] \
				and parts.size() > 1 and parts[1] == "opposing_ally":
			return true
	return false


# Bestial Wrath (`buff_atk_target:pet:3`): "Target Pet …". A subset of the
# ally-only restriction — a Pet is an ally_row card whose def's card_subtype is
# "Pet" (the same read the 414.3b pet-uniqueness check uses), so this narrows
# the ally-only branch the way Coup de Grâce's exhausted check does rather than
# forming a target kind of its own. Either party's Pets qualify: the printed
# text says simply "target Pet".
static func _instant_targets_pet_only(def: CardDef) -> bool:
	if def == null:
		return false
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts.size() > 1 and parts[1].strip_edges() == "pet" \
				and parts[0] in ["destroy_target", "exhaust_target", "return_to_hand",
					"attach", "grant_keyword_target", "buff_atk_target"]:
			return true
	return false


# True when `card_id` is an in-play Pet (rule 414.3b subtype).
static func _is_pet(state: GameState, card_id: String, db) -> bool:
	if db == null or not _is_ally(state, card_id):
		return false
	var card := state.get_card(card_id)
	if not card:
		return false
	var def := db.get_def(card.card_def_id) as CardDef
	return def != null and def.card_subtype == "Pet"


# Arcane Intellect: `attach:hero` — the attachment may only target a hero.
static func _attach_targets_hero_only(def: CardDef) -> bool:
	var parts := attach_parts(def)
	return parts.size() > 1 and parts[1] == "hero"


# Blessing of Protection: `attach:friendly_hero_or_ally` — "Attach to target
# hero or ally in your party." The mirror of the opposing kind below.
static func _attach_targets_friendly_only(def: CardDef) -> bool:
	var parts := attach_parts(def)
	return parts.size() > 1 and parts[1] == "friendly_hero_or_ally"


# Marked for Death: `attach:opposing_hero_or_ally` — "Attach to target opposing
# hero or ally." A hero-or-ally attach narrowed to characters an OPPONENT of the
# caster controls. Every other attach kind so far allows a friendly target, so
# this is the one that has to ask who the caster is; the check lives at each
# call site (which knows the caster) rather than here.
static func _attach_targets_opposing_only(def: CardDef) -> bool:
	var parts := attach_parts(def)
	return parts.size() > 1 and parts[1] == "opposing_hero_or_ally"


# ── The Poison pair (Deadly azeroth_95 / Crippling azeroth_94) ────────────
# `attach_target_combat_damaged_by_hero` — "Attach to target hero or ally THAT
# WAS DEALT COMBAT DAMAGE BY YOUR HERO THIS TURN."
#
# A bare RIDER, not an attach kind: the kind stays `hero_or_ally`, so the pool,
# the targeting flow and the 400.2 re-check are all the ordinary ones and this
# only narrows what is legal within them. That is why it is checked alongside
# the kind chain rather than inside it.
#
# It is a turn-HISTORY condition, answered from the turn event log's
# `damage_dealt` entries (see game_logic/turn_state_flags.md) — which is what
# added `is_combat` to that entry. Feral Rage needs the same fact but asks at
# the combat conclusion, where the packet is in hand; an attach target is judged
# whenever the spell is PLAYED, arbitrarily later in the turn, so only the log
# can answer it.
#
# Three clauses, all doing work:
#   "COMBAT damage"  — is_combat, so an ability, a power or a totem ping does
#                      NOT open a target up (that is the whole cost of the card).
#   "by YOUR HERO"   — source_id is the CASTER's own hero, so damage from one of
#                      your allies doesn't count either, and neither does the
#                      opponent's hero damaging its own board.
#   "THIS TURN"      — free: the log is cleared at every turn start.
# 405.2 overkill and 717.2b prevention are inherited from the entry: damage
# absorbed in full was never dealt and marks nothing.
static func attach_requires_combat_damaged_by_hero(def: CardDef) -> bool:
	return _has_effect_flag(def, "attach_target_combat_damaged_by_hero")


# Was `target_id` dealt combat damage by `player_id`'s hero this turn? The ONE
# read behind the two submission gates, the highlight probe and the 400.2
# re-check, so none of them can disagree about what the card may attach to.
static func combat_damaged_by_hero_this_turn(state: GameState,
		player_id: String, target_id: String) -> bool:
	var ps := state.players.get(player_id) as PlayerState
	if not ps or ps.hero_instance_id == "":
		return false
	for e in state.turn_events_of("damage_dealt"):
		if bool(e.get("is_combat", false)) \
				and str(e.get("source_id", "")) == ps.hero_instance_id \
				and str(e.get("target_id", "")) == target_id:
			return true
	return false


# Is ANY character a legal attach target for this rider right now? Drives the
# highlight probe, so a Poison in hand goes dark until your hero has actually
# connected in combat this turn — which is most of the time, and exactly the
# restriction the card prints.
static func _any_combat_damaged_by_hero(state: GameState, player_id: String,
		db) -> bool:
	for e in state.turn_events_of("damage_dealt"):
		if not bool(e.get("is_combat", false)):
			continue
		var tid := str(e.get("target_id", ""))
		if combat_damaged_by_hero_this_turn(state, player_id, tid) \
				and _is_legal_target(state, tid, db, false, player_id) \
				and _is_hero_or_ally(state, tid, db):
			return true
	return false


# Windfury Weapon: `attach:melee_weapon` — "Attach to one of your Melee weapons."
# The attachment may only target a Melee weapon (equipment in a hero row).
static func _attach_targets_weapon_only(def: CardDef) -> bool:
	var parts := attach_parts(def)
	return parts.size() > 1 and parts[1] == "melee_weapon"


# The ATK of the best Melee weapon a player controls, or 0 with none in play
# (Mortal Strike: "1 plus the ATK of ONE of your Melee weapons"). Read LIVE off
# the hero row at resolution, so an ATK aura on the weapon counts and one
# answered in the response window does not; a weapon destroyed in that window
# drops out of the pool entirely and the spell simply deals its flat part.
#
# WHICH weapon is auto-picked (the best) rather than chosen — see
# data/rules_deviations.md "Mortal Strike".
#
# Ready state is deliberately NOT checked — the card says "one of your Melee
# weapons", not a ready or struck one, so an exhausted weapon still supplies its
# ATK (this is not a strike, 303.2b never enters into it).
#
# Public: the AI's lethal math and the UI's targeting cursor must agree with the
# resolution about what the spell deals, so all three ask this.
static func best_melee_weapon_atk(state: GameState, player_id: String, db) -> int:
	return best_weapon_atk(state, player_id, db)


# The general read behind it. `subtype` "" means "one of your MELEE weapons"
# (Mortal Strike, Slam, Cleave, Sinister Strike); a named subtype means "one of
# your <Daggers>" (Backstab), matched case-insensitively against the equipment's
# printed `card_subtype` — the column that carries "Dagger" / "Sword" / "Axe".
#
# A named subtype REPLACES the Melee filter rather than narrowing it: the card
# says "your Daggers", not "your Melee Daggers", so the weapon TYPE is the whole
# question and any weapon of that type qualifies. Every Dagger printed so far is
# Melee, which is why the distinction is invisible today — it is written this way
# because it is what the card says, not because a case exists.
#
# The pool is weapons only either way (rule 303 — in-play Equipment carrying a
# `strike_cost:` segment), so armor and an Item never contribute.
static func best_weapon_atk(state: GameState, player_id: String, db,
		subtype: String = "") -> int:
	if db == null:
		return 0
	var want := subtype.strip_edges().to_lower()
	var best := 0
	for card in state.cards_in_zone(player_id + "_hero_row"):
		if want == "":
			if not _is_melee_weapon(state, card.instance_id, db):
				continue
		else:
			if not _is_weapon_equipment(state, card.instance_id, db):
				continue
			var w_def := db.get_def(card.card_def_id) as CardDef
			if not w_def or w_def.card_subtype.strip_edges().to_lower() != want:
				continue
		best = max(best, state.get_atk(card.instance_id, db))
	return best


# Backstab: the `weapon_subtype:Dagger` rider — which weapon type the amount is
# read off. "" (no rider) keeps the printed "one of your Melee weapons".
static func weapon_subtype_filter(def: CardDef) -> String:
	return _effect_flag_arg(def, "weapon_subtype")


# The full damage a `deal_damage_weapon_atk` spell would deal for this player
# right now: the segment's flat part plus best_melee_weapon_atk. Returns 0 when
# the def carries no such segment.
static func weapon_atk_damage_amount(state: GameState, def: CardDef,
		player_id: String, db) -> int:
	if def == null or def.effects == "":
		return 0
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() != "deal_damage_weapon_atk":
			continue
		var base := int(parts[1]) if parts.size() > 1 else 0
		return base + best_weapon_atk(state, player_id, db,
				weapon_subtype_filter(def))
	return 0


# ── Cleave (azeroth_138) — `cleave_weapon_atk:BASE:DMG_TYPE` ──────────────────
# "Your hero deals X melee damage to each of up to two target allies, where X
# is 1 plus the ATK of one of your Melee weapons." Mortal Strike's weapon-
# derived amount (best_melee_weapon_atk, read LIVE at resolution — 709.2b, so a
# weapon destroyed in the response window shrinks or zeroes the spell, same
# fragility as Mortal Strike) applied to Multi-Shot's "up to N, same amount
# each" multi-target shape, narrowed on two axes: only 2 slots (not 3), and the
# pool is ALLIES only (not "heroes and/or allies") — a hero is never a legal
# target here.
static func cleave_damage_amount(state: GameState, def: CardDef,
		player_id: String, db) -> int:
	if def == null or def.effects == "":
		return 0
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() != "cleave_weapon_atk":
			continue
		var base := int(parts[1]) if parts.size() > 1 else 0
		return base + best_melee_weapon_atk(state, player_id, db)
	return 0


static func is_cleave_def(def: CardDef) -> bool:
	return def != null and _has_effect_flag_prefix(def, "cleave_weapon_atk")


# ── Jackknife (outland_69) — `two_target_damage_if_weapon:AMOUNT:TYPE:SUBTYPE` ──
# "Target up to two heroes and/or allies. Your hero deals 3 melee damage to the
# first target. If you have a Dagger, your hero deals 3 melee damage to the
# second target." Two ordered, DISTINCT hero-or-ally targets (target_id
# mandatory, target_id_2 optional — "up to two"; 706.1 forbids naming a card
# twice). The Dagger clause is an EFFECT condition read at RESOLUTION (709.2c):
# a Dagger destroyed in the response window drops the second hit only. Any
# Dagger counts, ready or exhausted — the card says "have", not "strike with".
static func is_two_target_weapon_damage_def(def: CardDef) -> bool:
	return def != null and _has_effect_flag_prefix(def, "two_target_damage_if_weapon")


static func controls_weapon_subtype(state: GameState, player_id: String, db,
		subtype: String) -> bool:
	if db == null:
		return false
	var want := subtype.strip_edges().to_lower()
	for card in state.cards_in_zone(player_id + "_hero_row"):
		if not _is_weapon_equipment(state, card.instance_id, db):
			continue
		var w_def := db.get_def(card.card_def_id) as CardDef
		if w_def and w_def.card_subtype.strip_edges().to_lower() == want:
			return true
	return false


static func _can_play_two_target_damage(state: GameState, action: PendingAction, db) -> bool:
	var t1: String = action.params.get("target_id",   "")
	var t2: String = action.params.get("target_id_2", "")
	if action.params.get("target_id_3", "") != "":
		return false
	if t1 == "":
		return false
	if not _is_hero_or_ally(state, t1, db) \
			or not _is_legal_target(state, t1, db, false, action.source_player):
		return false
	if t2 != "":
		if t2 == t1:
			return false
		if not _is_hero_or_ally(state, t2, db) \
				or not _is_legal_target(state, t2, db, false, action.source_player):
			return false
	return true


# Up to 2 distinct, legal ALLY targets (target_id mandatory — "up to two" reads
# as 1 or 2 per Lightning Storm's / Multi-Shot's "at least one" convention;
# target_id_2 optional). Ordinary targets, not Multi-Shot's select-don't-target
# exception — the printed text gives no reason to depart from plain 706.
static func _can_play_cleave(state: GameState, action: PendingAction, db) -> bool:
	var t1: String = action.params.get("target_id",   "")
	var t2: String = action.params.get("target_id_2", "")
	if action.params.get("target_id_3", "") != "":
		return false   # only two slots exist — "up to TWO"
	if t1 == "":
		return false
	if not _is_ally(state, t1) or not _is_legal_target(state, t1, db, false, action.source_player):
		return false
	if t2 != "":
		if t2 == t1:
			return false
		if not _is_ally(state, t2) or not _is_legal_target(state, t2, db, false, action.source_player):
			return false
	return true


# True if target_id is an in-play Melee weapon (Equipment with a weapon segment
# and dmg_type "Melee"). Used by Windfury Weapon's attach target check.
static func _is_melee_weapon(state: GameState, target_id: String, db) -> bool:
	if not db or not state.is_in_play(target_id):
		return false
	var card := state.get_card(target_id)
	if not card:
		return false
	var def := db.get_def(card.card_def_id) as CardDef
	if not def or def.card_type != "Equipment":
		return false
	if _weapon_info(def).is_empty():
		return false
	return def.dmg_type.to_lower() == "melee"


# Rule 400: an attachment carries an `attach:TARGETS[:exhaust_it]` segment
# ("Attach to target <TARGETS>"). Returns the parsed segment, or an empty
# array for non-attachments.
static func attach_parts(def: CardDef) -> PackedStringArray:
	if not def:
		return PackedStringArray()
	for seg in def.effects.split("|"):
		var p := seg.strip_edges().split(":")
		if p[0] == "attach":
			return p
	return PackedStringArray()


static func is_attachment_def(def: CardDef) -> bool:
	return attach_parts(def).size() > 0


# First to Fall: "Destroy target protecting ally." (`destroy_target:protecting_ally`).
# The only legal target is the single ally currently protecting this combat —
# `state.combat_protector` — so the card is only playable in a defend window where
# an opponent has protected with an ally (never the attack window, where no one is
# protecting yet). A protecting HERO (Draconian Deflector) is not a legal target.
static func _instant_targets_protecting_ally_only(def: CardDef) -> bool:
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0] == "destroy_target" \
				and parts.size() > 1 and parts[1] == "protecting_ally":
			return true
	return false


static func _is_protecting_ally(state: GameState, target_id: String, db = null) -> bool:
	return target_id != "" and target_id == state.combat_protector \
			and state.is_in_play(target_id) and _is_ally(state, target_id)


# Burn Away ("Destroy target ability.") / Shattering Blow ("Destroy target
# equipment."): `destroy_target:ability` / `destroy_target:equipment`. Returns
# the destroy_target kind of a def ("ally", "ability", "equipment", "armor",
# "protecting_ally") or "" for non-destroy defs. Shared by the router and AI.
static func destroy_target_kind(def: CardDef) -> String:
	if not def:
		return ""
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0] == "destroy_target" and parts.size() > 1:
			return parts[1]
	return ""


# ── Shred Soul (dark_portal_114) — `rfg_instead` ──────────────────────────────
# "Remove target ally from the game." A RIDER on a `destroy_target:ally`
# segment, not a target kind of its own: the announce, the 706 re-check, the
# highlight probe, the router's target list and the AI's threat/worth math are
# all exactly Vanquish's, so the whole path is inherited and only the final
# removal differs. What differs is the DESTINATION — the ally goes to its
# owner's RFG zone (415.7a) instead of the graveyard, and it is NOT destroyed:
# no `card_destroyed`, so `on_destroyed` triggers (Boneshanks) never fire and
# "when an ally is destroyed" watchers see nothing, and no graveyard card is
# left for recursion (Ophelia, Augustus, Cannibalize) to find.
static func _destroy_removes_from_game(def: CardDef) -> bool:
	return def != null and _has_effect_flag(def, "rfg_instead")


# An in-play ability CARD (rule 300.1): an ongoing ability in a hero row, a
# Totem in an ally row, or an attachment in the "attached" zone. A face-down
# resource is a resource, not an ability — resource_row never qualifies.
static func _is_in_play_ability(state: GameState, target_id: String, db) -> bool:
	if not db:
		return false
	var card := state.get_card(target_id)
	if not card:
		return false
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or not (zone.zone_type in ["hero_row", "ally_row", "attached"]):
		return false
	var def := db.get_def(card.card_def_id) as CardDef
	return def != null and def.card_type == "Ability"


# Purge ("Destroy target ability unless it's attached to a friendly hero or
# ally."): an `except_friendly_attached` flag riding a `destroy_target:ability`
# segment. Narrows Burn Away's target pool — the caster's OWN characters'
# attachments are off-limits, which notably means Purge can't strip an
# opponent's Entangling Roots off your own ally.
static func _destroy_excludes_friendly_attached(def: CardDef) -> bool:
	return _has_effect_flag(def, "except_friendly_attached")


# Whether an in-play ability is an attachment whose HOST is a hero or ally
# controlled by player_id. "Friendly" is judged on the HOST's controller, not
# the attachment's — an opponent's Entangling Roots on your ally is friendly-
# attached (and so protected from your Purge). An attachment on a weapon
# (Windfury Weapon) is not on a hero or ally, so it stays targetable.
static func _is_friendly_attached_ability(state: GameState, target_id: String,
		player_id: String, db) -> bool:
	var card := state.get_card(target_id)
	if not card or card.attached_to == "":
		return false
	var host := state.get_card(card.attached_to)
	if not host or host.controller != player_id:
		return false
	return _is_hero_or_ally(state, host.instance_id, db)


# Full `destroy_target:ability` target check for a given caster: an in-play
# ability card, minus Purge's friendly-attachment exclusion. player_id "" skips
# the exclusion (caster-agnostic probes).
static func _is_destroyable_ability(state: GameState, def: CardDef,
		target_id: String, player_id: String, db) -> bool:
	if not _is_in_play_ability(state, target_id, db):
		return false
	if player_id != "" and _destroy_excludes_friendly_attached(def) \
			and _is_friendly_attached_ability(state, target_id, player_id, db):
		return false
	return true


# An in-play equipment card (armor or weapon — equipment only lives in the
# hero row, rule 304.1).
static func _is_in_play_equipment(state: GameState, target_id: String, db) -> bool:
	if not db:
		return false
	var card := state.get_card(target_id)
	if not card:
		return false
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hero_row":
		return false
	var def := db.get_def(card.card_def_id) as CardDef
	return def != null and def.card_type == "Equipment"


# ── Sunder Armor (azeroth_149) — `destroy_target:armor` ───────────────────
# "Destroy target armor." Shattering Blow's equipment pool narrowed to ARMOR:
# an in-play Equipment whose card_subtype is one of ARMOR_SUBTYPES (rule 304 —
# the printed type line reads "Armor — <subtype>"). A weapon (Sword, Axe…) and
# an Item (Ramstein's Lightning Bolts) are Equipment but are NOT armor, so
# neither is ever a legal target — the same predicate Gartok's attack-exhaust
# pool reads, so the two can never disagree about what counts as armor. Either
# player's armor is legal (the printed text carries no "opposing" clause).
static func _is_destroyable_armor(state: GameState, target_id: String, db) -> bool:
	return _is_in_play_equipment(state, target_id, db) \
			and _is_armor_equipment(state, target_id, db)


# ── The Immovable Object / The Unstoppable Force (dark_portal_254 / 285) ──
# "Destroy <self> -> Destroy all <weapons|armor> named <NAME>." A matched pair:
# each is the other's answer, and each pays for it with itself. The name and the
# kind ride a rider segment beside the activated_power, so the fixed-position
# power grammar doesn't grow a name field:
#
#     destroy_named:<NAME>:<KIND>          KIND is "weapon" or "armor"
#
# Returns {} when the def carries no such rider.
static func destroy_named_spec(def: CardDef) -> Dictionary:
	if not def:
		return {}
	for seg in def.effects.split("|"):
		var p := seg.strip_edges().split(":")
		if p[0] == "destroy_named" and p.size() > 2:
			return {"name": p[1].strip_edges(), "kind": p[2].strip_edges().to_lower()}
	return {}


# An in-play WEAPON (rule 303): Equipment carrying a strike_cost segment. The
# mirror of _is_armor_equipment — between armor, weapons and Items, those two
# predicates and "neither" cover every Equipment card (rule 304).
static func _is_weapon_equipment(state: GameState, card_id: String, db) -> bool:
	if not _is_in_play_equipment(state, card_id, db):
		return false
	var card := state.get_card(card_id)
	if not card:
		return false
	var def := db.get_def(card.card_def_id) as CardDef
	return def != null and not _weapon_info(def).is_empty()


# Def-level weapon check (rule 303): carries a strike_cost segment. Unlike
# _is_weapon_equipment this asks nothing about being in play — it's what a
# deck/graveyard search for "a weapon card" (Herod's Shoulder) needs.
static func is_weapon_card_def(def: CardDef) -> bool:
	return def != null and not _weapon_info(def).is_empty()


# The `on_enter:search_deck_to_top:CARD_TYPE` segment's CARD_TYPE, or "" when
# absent (Herod's Shoulder: "search your deck for a weapon card…").
static func get_enter_play_deck_search_type(def: CardDef) -> String:
	if not def or def.effects == "":
		return ""
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts.size() >= 3 and parts[0].strip_edges() == "on_enter" \
				and parts[1].strip_edges() == "search_deck_to_top":
			return parts[2].strip_edges()
	return ""


# Every in-play card matching a destroy_named spec, BOTH players' — the printed
# text carries no "opposing" clause, so a player firing one of the pair breaks
# their own copy of the other card too. Nothing is TARGETED (the text says
# "all ... named X", not "target"), so rule 706 Untargetable is irrelevant here
# and _is_legal_target is deliberately not consulted. Returned in a fixed order
# (the firing controller's side first) so destruction triggers resolve
# deterministically.
static func get_named_destroy_targets(state: GameState, db, spec: Dictionary,
		controller: String) -> Array[String]:
	var out: Array[String] = []
	if spec.is_empty() or not db:
		return out
	var want_name: String = str(spec.get("name", ""))
	var kind: String = str(spec.get("kind", ""))
	if want_name == "":
		return out
	for pid in [controller, _other_player(state, controller)]:
		for inst in state.cards_in_zone(pid + "_hero_row"):
			var d := db.get_def(inst.card_def_id) as CardDef
			if not d or d.card_name.strip_edges() != want_name:
				continue
			var ok := false
			match kind:
				"weapon":
					ok = _is_weapon_equipment(state, inst.instance_id, db)
				"armor":
					ok = _is_armor_equipment(state, inst.instance_id, db)
				_:
					ok = _is_in_play_equipment(state, inst.instance_id, db)
			if ok:
				out.append(inst.instance_id)
	return out


# All in-play cards that match a destroy_target kind of "ability", "equipment"
# or "armor" (both players). Candidates only — callers still filter through
# can_submit / _is_legal_target (706 Untargetable).
static func get_destroy_kind_candidates(state: GameState, db, kind: String) -> Array:
	var result: Array = []
	var zone_ids: Array = ["p1_hero_row", "p2_hero_row"]
	if kind == "ability":
		zone_ids += ["p1_ally_row", "p2_ally_row", "attached"]
	elif kind == "resource":
		# Lobotomize: "Destroy target resource." The resource row is a play zone
		# (400.1), so a resource is an ordinary in-play card and an ordinary
		# target — face UP (a quest, a location) or face DOWN, either player's.
		zone_ids = ["p1_resource_row", "p2_resource_row"]
	for zone_id in zone_ids:
		for card in state.cards_in_zone(zone_id):
			var matches := false
			match kind:
				"ability":
					matches = _is_in_play_ability(state, card.instance_id, db)
				"armor":
					matches = _is_destroyable_armor(state, card.instance_id, db)
				"weapon":
					# Crushing Blow: equipment narrowed to WEAPON (_is_weapon_equipment).
					matches = _is_weapon_equipment(state, card.instance_id, db)
				"resource":
					matches = _is_destroyable_resource(state, card.instance_id)
				_:
					matches = _is_in_play_equipment(state, card.instance_id, db)
			if matches:
				result.append(card.instance_id)
	return result


# ── Lobotomize (azeroth_100) — `destroy_target:resource` ────────────────────
# The engine's first effect that targets a RESOURCE. Nothing new is needed to
# reach one: the resource row is a PLAY zone (GameState.PLAY_ZONE_TYPES), so a
# resource is already in play, already a legal target of a link, and already
# destroyable by the ordinary _destroy_card_trigger path — it reaches its
# OWNER's graveyard (415.9d) and fires any on_destroyed trigger like anything
# else. Either player's is legal ("target resource", no "opposing" clause), so
# a human may blow up their own.
#
# The one nuance is 706 vs a FACE-DOWN resource, and it is handled in
# _is_legal_target rather than here (202.2 — a face-down card has no
# characteristics, so it cannot have the Untargetable keyword). This predicate,
# like every other get_destroy_kind_candidates arm, answers "is it that KIND of
# card" only; callers filter legality through can_submit / _is_legal_target.
static func _is_destroyable_resource(state: GameState, target_id: String) -> bool:
	var card := state.get_card(target_id)
	if not card:
		return false
	var zone := state.zones.get(card.zone_id) as Zone
	return zone != null and zone.zone_type == "resource_row"


# Whether an in-play card is a legal "hero or ally" target: a hero (card_type
# "Hero") or an ally-row card. Excludes equipment (also hero_row) and
# resources/graveyard/etc.
static func _is_hero_or_ally(state: GameState, target_id: String, db) -> bool:
	if not state.is_in_play(target_id):
		return false
	if _is_ally(state, target_id):
		return true
	if db:
		var card := state.get_card(target_id)
		var def := db.get_def(card.card_def_id) as CardDef if card else null
		if def and def.card_type == "Hero":
			return true
	return false


# Whether a card can be chosen as (or remain) a link target (rule 706): it must
# be in play and — unless the caller opts out — must not have the Untargetable
# keyword (glossary ~4215: "This card can't be targeted", in play only).
# allow_untargetable is for card-specific slots that select rather than target
# (e.g. Chain Lightning's 2nd/3rd targets). Combat is NOT targeting (601.2b)
# and non-targeted effects (AoE) never go through this check.
static func _is_legal_target(state: GameState, target_id: String, db,
		allow_untargetable := false, by_player := "") -> bool:
	if target_id == "" or not state.is_in_play(target_id):
		return false
	if not allow_untargetable:
		var card := state.get_card(target_id)
		# Rule 202.2: a FACE-DOWN card has no characteristics at all — no name,
		# no text box — so it cannot have the Untargetable keyword, whatever is
		# printed on the card underneath. This only comes up for a face-down
		# RESOURCE (Lobotomize's pool); without it a face-down "Lowdown" Luppo
		# Shadefizzle would be an untargetable resource, which is both wrong and
		# a hidden-information leak (the legal pool would silently differ).
		if card and not card.face_down \
				and _has_keyword(card, "untargetable", db, state):
			return false
	if by_player != "" and target_locked_from(state, target_id, by_player, db):
		return false
	return true


# ── Veil of Night (azeroth_104) — "can't be targeted by opponents this turn" ──
# NOT the Untargetable keyword. That one (glossary ~4215, Shadowmeld's grant) is
# absolute — it blocks the card's OWN controller too, so it turns off your own
# Flash Heal and your own Soul Link. This is scoped: only an OPPONENT of the
# card's controller is stopped, so the protected hero can still be healed,
# shielded and buffed by its own player. Hence a restriction Buff rather than a
# `grant_untargetable` one, and hence the `by_player` argument threaded into
# _is_legal_target — 706 legality is no longer a property of the target alone.
#
# Read live off the target's CURRENT controller, so a control change (Infernal,
# Helwen, Staff of Dominance) moves who is locked out with it.
#
# The Buff has duration `turns`:1, so the end-of-turn sweep gives "this turn"
# for free — correct even when the card is played on the opponent's turn, which
# instant speed makes the common case.
#
# Stronghold Gauntlets (azeroth_300) is the AURA flavour of the same lock, and
# the reason this takes an optional trailing `db`: "your weapons … can't be
# targeted by opponents" is a continuous modifier on cards OTHER than its
# source, so there is no Buff to hang on them — it is read live off the TARGET's
# own controller's hero_row, exactly like the `weapon_atk_bonus` half of the
# same card. Being live is what makes it cover weapons equipped after the
# gauntlets and lift the instant they leave play. `db` is optional so a call
# site without one degrades to the Buff check rather than crashing (the
# get_strike_cost precedent).
static func target_locked_from(state: GameState, target_id: String,
		by_player: String, db = null) -> bool:
	if by_player == "":
		return false
	var card := state.get_card(target_id)
	if not card or card.controller == by_player:
		return false
	if card.has_restriction("untargetable_by_opponents"):
		return true
	return _weapon_targeting_locked(state, target_id, db)


# Stronghold Gauntlets' half: is this card a WEAPON whose controller has an
# in-play `weapon_untargetable_by_opponents` source? Read through effective_def,
# so a blanked source (Polymorph, 700.3) grants nothing. Armor and an Item are
# Equipment but are not weapons (rule 303), so neither is protected — and
# neither is the gauntlets' own controller's HERO, which is not a weapon either.
static func _weapon_targeting_locked(state: GameState, target_id: String,
		db) -> bool:
	if not db:
		return false
	var card := state.get_card(target_id)
	if not card or not _is_weapon_equipment(state, target_id, db):
		return false
	for c in state.cards_in_zone(card.controller + "_hero_row"):
		var a_def: CardDef = state.effective_def(c.instance_id, db)
		if not a_def or a_def.effects == "":
			continue
		for seg in a_def.effects.split("|"):
			if seg.strip_edges().split(":")[0].strip_edges() \
					== "weapon_untargetable_by_opponents":
				return true
	return false


# Chain Lightning (azeroth_106): up to 3 announced targets, in printed order.
# target_id (mandatory), target_id_2 / target_id_3 (optional "may" targets).
static func _chain_lightning_targets(action: PendingAction) -> Array[String]:
	var result: Array[String] = []
	var t1: String = action.params.get("target_id", "")
	var t2: String = action.params.get("target_id_2", "")
	var t3: String = action.params.get("target_id_3", "")
	if t1 != "":
		result.append(t1)
	if t2 != "":
		result.append(t2)
	if t3 != "":
		result.append(t3)
	return result


# Validates a Chain Lightning target announcement (card-specific — see the
# chain_lightning entry in docs/reference/effects.md).
# 1st target: must be a legal hero-or-ally target and may NOT be Untargetable
# (card-specific override of the normal Untargetable rule). 2nd/3rd targets:
# must be a legal hero-or-ally target, distinct from all previously chosen
# targets for this cast, but MAY be Untargetable. target_id_3 requires
# target_id_2 to also be set (can't skip "another" in the printed order).
static func _can_play_chain_lightning(state: GameState, action: PendingAction, db) -> bool:
	var target_id:   String = action.params.get("target_id",   "")
	var target_id_2: String = action.params.get("target_id_2", "")
	var target_id_3: String = action.params.get("target_id_3", "")
	if target_id == "":
		return false
	if not _is_hero_or_ally(state, target_id, db):
		return false
	if not _is_legal_target(state, target_id, db, false, action.source_player):
		return false
	if target_id_3 != "" and target_id_2 == "":
		return false
	if target_id_2 != "":
		if target_id_2 == target_id:
			return false
		if not _is_hero_or_ally(state, target_id_2, db):
			return false
		# allow_untargetable: this slot selects rather than targets
		# (card-specific exception — see comment above).
		if not _is_legal_target(state, target_id_2, db, true):
			return false
	if target_id_3 != "":
		if target_id_3 == target_id or target_id_3 == target_id_2:
			return false
		if not _is_hero_or_ally(state, target_id_3, db):
			return false
		# allow_untargetable: this slot selects rather than targets
		# (card-specific exception — see comment above).
		if not _is_legal_target(state, target_id_3, db, true):
			return false
	return true


# Validates a Multi-Shot announcement (azeroth_41 — see multi_shot in
# docs/reference/effects.md). "Your hero
# deals N ranged damage to each of up to three target heroes and/or allies."
# Up to 3 distinct hero-or-ally targets in announce order (target_id mandatory;
# target_id_2/_3 optional, _3 requires _2). Unlike Chain Lightning, ALL three
# slots select rather than target — every slot MAY be Untargetable
# (allow_untargetable, card-specific 706 exception).
static func _can_play_multi_shot(state: GameState, action: PendingAction, db) -> bool:
	var t1: String = action.params.get("target_id",   "")
	var t2: String = action.params.get("target_id_2", "")
	var t3: String = action.params.get("target_id_3", "")
	if t1 == "":
		return false
	if not _is_hero_or_ally(state, t1, db):
		return false
	if not _is_legal_target(state, t1, db, false, action.source_player):
		return false
	if t3 != "" and t2 == "":
		return false
	if t2 != "":
		if t2 == t1:
			return false
		if not _is_hero_or_ally(state, t2, db):
			return false
		if not _is_legal_target(state, t2, db, false, action.source_player):
			return false
	if t3 != "":
		if t3 == t1 or t3 == t2:
			return false
		if not _is_hero_or_ally(state, t3, db):
			return false
		if not _is_legal_target(state, t3, db, false, action.source_player):
			return false
	return true


static func _can_place_resource(state: GameState, action: PendingAction,
		db = null) -> bool:
	var card_id: String = action.params.get("card_id", "")
	var card := state.get_card(card_id)
	if not card:
		return false
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand":
		return false
	if card.controller != action.source_player:
		return false
	# Rule 412.1a: turn player's NON-COMBAT action phase only, chain empty.
	if state.phase != "action":
		return false
	if state.combat_attack_window or state.combat_defend_window:
		return false
	if state.turn_player != action.source_player:
		return false
	if not state.pending_actions.is_empty():
		return false
	# Rule 412.1: once per turn.
	var ps := state.players.get(action.source_player) as PlayerState
	if ps and ps.resource_placed_this_turn:
		return false
	# Face-up placement (quests/locations only — rule 412.1b).
	var face_up: bool = action.params.get("face_up", false)
	if face_up and db:
		var def: CardDef = db.get_def(card.card_def_id)
		if def and def.card_type != "Quest" and def.card_type != "Location":
			return false
	return true


# ── Resolution ─────────────────────────────────────────────────────────────────

# The card a chain link belongs to: the played card, the power's source, the
# hero for a flip, the quest, or a trigger's source card. "" when none.
static func link_source_id(action: PendingAction) -> String:
	for key in ["card_id", "quest_id", "hero_id", "source_card_id", "source_id"]:
		var v: String = str(action.params.get(key, ""))
		if v != "":
			return v
	return ""


static func _resolve(state: GameState, action: PendingAction,
		db = null) -> Array[GameEvent]:
	match action.action_type:
		"play_ally":
			return _resolve_play_ally(state, action, db)
		"play_equipment":
			return _resolve_play_equipment(state, action, db)
		"play_ability":
			if db and _is_ongoing_ability(state, action.params.get("card_id", ""), db):
				return _resolve_play_ongoing_ability(state, action, db)
			return _resolve_play_instant(state, action, db)   # non-ongoing: apply effect → graveyard
		"play_instant":
			return _resolve_play_instant(state, action, db)
		"resolve_play_trigger":
			return _resolve_play_trigger(state, action, db)
		"place_resource":
			return _resolve_place_resource(state, action, db)
		"propose_combat":
			return _resolve_propose_combat(state, action, db)
		"use_quest":
			return _resolve_use_quest(state, action, db)
		"activate_power":
			return _resolve_activate_power(state, action, db)
		"use_ally_power":
			return _resolve_use_ally_power(state, action, db)
		"choose_enter_play_target":
			return _resolve_choose_enter_play_target(state, action, db)
		"resolve_turn_start_trigger":
			return _resolve_turn_start_trigger(state, action, db)
		"resolve_turn_end_trigger":
			return _resolve_turn_end_trigger(state, action, db)
		"resolve_combat_trigger":
			return _resolve_combat_trigger(state, action, db)

	# Unknown action type — should not happen if can_submit gate is correct.
	return [GameEvent.make("action_fizzled", {
		"action_type": action.action_type,
		"reason":      "unknown_action_type",
	})]


static func _resolve_play_ally(state: GameState,
		action: PendingAction, db = null) -> Array[GameEvent]:
	var card_id: String = action.params.get("card_id", "")
	var card := state.get_card(card_id)

	# Re-validate: card must still be in the chain zone.
	# If it was interrupted/removed, it fizzles and goes to graveyard (rule 711.1).
	if not card:
		return [GameEvent.make("action_fizzled", {
			"action_type": "play_ally", "reason": "card_not_found",
		})]
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "chain":
		var fizzle_events: Array[GameEvent] = []
		fizzle_events.append(GameEvent.make("action_fizzled", {
			"action_type": "play_ally", "reason": "card_left_chain",
		}))
		if zone and zone.zone_type != "graveyard":
			fizzle_events.append_array(GameLogic.move_card(state, card_id, card.owner + "_graveyard"))
		return fizzle_events

	return _bring_ally_into_play(state, card_id, db)


# Create an ally token and put it into play under `controller` (Mya's Mechanical
# Dragonling, Tooga's Quest's Tooga). Non-targeted and mandatory, so it fires
# inline — no choice, nothing to put on the chain.
#
# The token goes in through _bring_ally_into_play like any other ally, so it
# gets summoning sickness, its own on_enter triggers, Watcher Mal'wi-style
# reactions, and the Pet/Unique uniqueness checks (Tooga is Unique — a second
# copy triggers the normal sacrifice choice).
# Public entry point for callers outside this file (TurnManager's end-of-turn
# token creation — King Magni Bronzebeard).
static func put_token_into_play(state: GameState, controller: String,
		token_def_id: String, count: int, db) -> Array[GameEvent]:
	return _put_token_into_play(state, controller, token_def_id, count, db)


static func _put_token_into_play(state: GameState, controller: String,
		token_def_id: String, count: int, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	for _i in max(count, 1):
		var tid := GameLogic.create_token(state, controller, token_def_id, db)
		if tid == "":
			continue
		events.append(GameEvent.make("token_created", {
			"card": tid, "def": token_def_id, "player": controller,
		}))
		events.append_array(_bring_ally_into_play(state, tid, db))
	return events


# "When an opposing ally enters play, …" watchers. Any in-play card an OPPONENT
# of the entering ally controls with one of these flags reacts here:
#
#   damage_opposing_ally_on_enter:AMOUNT:DMG_TYPE — Watcher Mal'wi (ping it)
#   exhaust_opposing_ally_on_enter                — Stone Guard Rashun
#
# Resolved immediately, not via the chain — see data/rules_deviations.md
# "Watcher Mal'wi".
#
# Rule 305.3a: "Totems are ability allies and count as both in all zones" — so a
# Totem entering play IS an ally entering play and must trigger these. A Totem
# does NOT come through _bring_ally_into_play (it resolves via
# _resolve_play_ongoing_ability straight into the ally_row), which is why this
# lives in its own function called from BOTH entry paths. Tokens need no special
# handling — _put_token_into_play brings them in through _bring_ally_into_play
# like any other ally.
static func fire_opposing_ally_enter_watchers(state: GameState, card_id: String,
		db = null) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var card := state.get_card(card_id)
	if not card or not db:
		return events

	for other_pid in state.players:
		if other_pid == card.controller:
			continue
		for watcher in state.cards_in_play(other_pid):
			var wdef := state.effective_def(watcher.instance_id, db)
			if not wdef or wdef.effects == "":
				continue
			for seg in wdef.effects.split("|"):
				var wp := seg.strip_edges().split(":")
				match wp[0].strip_edges():
					"damage_opposing_ally_on_enter":
						if not state.is_in_play(card_id):
							break   # entering ally already destroyed by an earlier watcher
						# wp[2] is the damage type (ranged) — flavor only; deal_damage
						# doesn't track a combat/effect damage type. Packet pipeline
						# (the target is always an ally, so no prevention point opens,
						# but the invariant holds: effects never deal directly).
						var amt := int(wp[1]) if wp.size() > 1 else 1
						events.append_array(defer_packets(state, db, [{
							"source": watcher.instance_id, "target": card_id,
							"amount": amt,
						}]))
					"exhaust_opposing_ally_on_enter":
						# Stone Guard Rashun: "When an opposing ally enters play,
						# exhaust it." Mandatory, no cost, no choice, no target —
						# fires inline. exhaust_card no-ops if an earlier watcher
						# already killed the entering ally or exhausted it, so
						# stacked copies are harmless.
						if not state.is_in_play(card_id):
							break
						events.append_array(GameLogic.exhaust_card(state, card_id))
	return events


# Move an ally into its controller's ally_row and fire its enter-play effects.
# Shared by normal play (_resolve_play_ally) and effects that put an ally into
# play from elsewhere (e.g. Finkle Einhorn's graveyard reward) — the on_enter
# triggers fire identically regardless of where the ally came from.
static func _bring_ally_into_play(state: GameState, card_id: String,
		db = null) -> Array[GameEvent]:
	var card := state.get_card(card_id)
	if not card:
		return []

	var events: Array[GameEvent] = []
	var target_zone_id: String = card.controller + "_ally_row"
	events.append_array(GameLogic.move_card(state, card_id, target_zone_id))
	card.just_summoned = true

	# Check for on_enter triggered effects.
	if db:
		var def := db.get_def(card.card_def_id) as CardDef
		if def and def.effects != "":
			for entry in def.effects.split("|"):
				var parts := entry.strip_edges().split(":")
				if parts.is_empty() or parts[0].strip_edges() != "on_enter":
					continue
				var effect_key := parts[1].strip_edges() if parts.size() > 1 else ""
				match effect_key:
					"draw":
						var n := int(parts[2]) if parts.size() > 2 else 1
						for _i in n:
							events.append_array(_draw_one(state, card.controller, db))
					"ready_hero_and_weapon":
						# Rak Skyfury: "When Rak Skyfury enters play, ready your
						# hero and one of your weapons." Galway Steamwhistle's
						# activated power reached from an enter-play trigger, and
						# ANY weapon (contrast Totemic Call's Air mode, which
						# says "Melee weapons"). Non-targeted, mandatory and
						# choiceless at this point, so it fires INLINE beside
						# create_token rather than going on the chain — and
						# unlike the optional enter-play triggers there is
						# nothing to decline.
						#
						# The hero readies unconditionally (a no-op if already
						# ready). WHICH weapon is the one real decision and it
						# belongs to the resolution of THIS effect (709.2b), so
						# it goes through the shared choice point: two or more
						# exhausted weapons prompt, exactly one readies with no
						# prompt, none opens nothing at all.
						var rs_hero := state.get_hero(card.controller)
						if rs_hero:
							events.append_array(GameLogic.ready_card(
								state, rs_hero.instance_id))
						events.append_array(_open_weapon_ready_choice(
							state, card.controller, card_id, db))
					"create_token":
						# Mya, Dragonling Wrangler: "When Mya enters play, put a
						# Mechanical Dragonling ally token with 1 ATK and 1 health
						# into play." No target, no choice — fires inline.
						var token_def_id := parts[2].strip_edges() if parts.size() > 2 else ""
						var token_n := int(parts[3]) if parts.size() > 3 else 1
						if token_def_id != "":
							events.append_array(_put_token_into_play(
								state, card.controller, token_def_id, token_n, db))
					"reveal_pick":
						# Overseer Oilfist: "When Overseer Oilfist enters play,
						# reveal the top four cards of your deck. Put a revealed
						# equipment card into your hand and the rest on the bottom
						# of your deck." Big Game Hunter's quest reward reached from
						# an enter-play trigger — the shared _reveal_pick helper
						# opens the same mandatory post-resolution choice
						# (choose_reveal_pick), so the browser UI, the blocking
						# gates and the AI's pick quality all come along for free.
						# Revealing is NOT a draw (410.6b): a short deck reveals
						# only what it has and an empty one is a harmless no-op.
						# Nothing is targeted and nothing is optional, so it fires
						# inline like the other non-targeted on_enter effects.
						var want := parts[2].strip_edges() if parts.size() > 2 else "Any"
						var reveal_count := int(parts[3]) if parts.size() > 3 else 1
						events.append_array(_reveal_pick(state, card.controller,
								want, reveal_count, db))
					"discard_opponent":
						var n := int(parts[2]) if parts.size() > 2 else 1
						var opp := _other_player(state, card.controller)
						var opp_hand := state.cards_in_zone(opp + "_hand")
						if not opp_hand.is_empty():
							state.pending_discard_player = opp
							state.pending_discard_count  = n
							events.append(GameEvent.discard_choice_opened(opp, n, "card_effect"))
					"heal_party":
						# Stylean Silversteel: "When [this] enters play, she heals
						# N damage from each hero and ally in your party." Non-
						# targeted — the entering card is already in the ally_row,
						# so it's included. Fires inline (no choice, no chain).
						var heal_n := int(parts[2]) if parts.size() > 2 else 0
						var heal_n_src := heal_source_id(def, state, card_id, card.controller)
						for party_ally in state.cards_in_zone(card.controller + "_ally_row"):
							events.append_array(GameLogic.heal(state, party_ally.instance_id, heal_n, db, heal_n_src))
						var party_hero2 := state.get_hero(card.controller)
						if party_hero2:
							events.append_array(GameLogic.heal(state, party_hero2.instance_id, heal_n, db, heal_n_src))
					"deal_damage_to_target":
						var amount := int(parts[2]) if parts.size() > 2 else 0
						var dmg_type := parts[3].to_lower().strip_edges() if parts.size() > 3 else ""
						state.pending_enter_play_effect = {
							"card_id": card_id,
							"effect": "deal_damage_to_target:%d:%s" % [amount, dmg_type],
							"dmg_type": dmg_type,
							"amount": amount,
						}
						events.append(GameEvent.enter_play_target_required(
							card_id, dmg_type, amount))
					"deal_damage_to_hero":
						# Waz'luk: "When [this] enters play, he deals N fire damage to
						# target HERO." Taz'dingo's mandatory targeted enter-play burn
						# with the pool narrowed to heroes — either party's, so a human
						# may point it at their own. A hero is always in play, so the
						# trigger can never fizzle for want of a target.
						var hero_amount := int(parts[2]) if parts.size() > 2 else 0
						var hero_dmg_type := parts[3].to_lower().strip_edges() if parts.size() > 3 else ""
						state.pending_enter_play_effect = {
							"card_id": card_id,
							"effect": "deal_damage_to_hero:%d:%s" % [hero_amount, hero_dmg_type],
							"dmg_type": hero_dmg_type,
							"amount": hero_amount,
						}
						events.append(GameEvent.enter_play_target_required(
							card_id, hero_dmg_type, hero_amount))
					"heal_target":
						# Ra'chee: "When [this] enters play, he heals N damage from
						# target hero or ally." Taz'dingo's mandatory targeted
						# enter-play shape with the burn swapped for a heal, on the
						# same generic hero-or-ally pool — either party's, so a human
						# may heal the opponent's. A hero is always in play, so the
						# trigger can never fizzle for want of a target, and an
						# undamaged target is a legal no-op rather than a reason to
						# withhold it.
						var heal_amount := int(parts[2]) if parts.size() > 2 else 0
						state.pending_enter_play_effect = {
							"card_id": card_id,
							"effect": "heal_target:%d" % heal_amount,
							"dmg_type": "heal",
							"amount": heal_amount,
						}
						events.append(GameEvent.enter_play_target_required(
							card_id, "heal", heal_amount))
					"destroy_exhausted_damaged_ally":
						# Ghank: "When [this] enters play, you may destroy target
						# exhausted ally with damage on it." Optional — the choice
						# only opens when a legal target exists (no target → the
						# trigger silently doesn't fire).
						if not get_enter_play_destroy_targets(state, db).is_empty():
							state.pending_enter_play_effect = {
								"card_id": card_id,
								"effect": "destroy_exhausted_damaged_ally",
								"dmg_type": "destroy",
								"amount": 0,
								"optional": true,
							}
							events.append(GameEvent.enter_play_target_required(
								card_id, "destroy", 0))
					"destroy_armor":
						# Hur Shieldsmasher: "When [this] enters play, you may
						# destroy target armor." Optional, same pattern as Ghank.
						if not get_enter_play_equipment_targets(state, db, false).is_empty():
							state.pending_enter_play_effect = {
								"card_id": card_id,
								"effect": "destroy_armor",
								"dmg_type": "destroy",
								"amount": 0,
								"optional": true,
							}
							events.append(GameEvent.enter_play_target_required(
								card_id, "destroy", 0))
					"destroy_armor_or_weapon":
						# Zygore Bladebreaker: "When [this] enters play, you may
						# destroy target armor or weapon." Optional; any equipment.
						if not get_enter_play_equipment_targets(state, db, true).is_empty():
							state.pending_enter_play_effect = {
								"card_id": card_id,
								"effect": "destroy_armor_or_weapon",
								"dmg_type": "destroy",
								"amount": 0,
								"optional": true,
							}
							events.append(GameEvent.enter_play_target_required(
								card_id, "destroy", 0))
					"destroy_ability":
						# Sister Rot: "When [this] enters play, you may destroy
						# target ability." Optional; Burn Away's pool (ongoing
						# abilities, totems, attachments — either party).
						if not get_enter_play_ability_targets(state, db).is_empty():
							state.pending_enter_play_effect = {
								"card_id": card_id,
								"effect": "destroy_ability",
								"dmg_type": "destroy",
								"amount": 0,
								"optional": true,
							}
							events.append(GameEvent.enter_play_target_required(
								card_id, "destroy", 0))
					"return_to_hand_ally":
						# Karkas Deathhowl: "When [this] enters play, you may put
						# target ally into its owner's hand." Optional; any in-play
						# ally either party — the SOURCE included, since she is in
						# play by the time her own trigger fires and the printed
						# text says simply "target ally".
						if not get_death_target_targets(state, db).is_empty():
							state.pending_enter_play_effect = {
								"card_id": card_id,
								"effect": "return_to_hand_ally",
								"dmg_type": "bounce",
								"amount": 0,
								"optional": true,
							}
							events.append(GameEvent.enter_play_target_required(
								card_id, "bounce", 0))
					"exhaust_ally":
						# Bhenn Checks-the-Sky: "When [this] enters play, you may
						# exhaust target ally." Optional; any in-play ally either
						# party — the SOURCE included, since she is in play by the
						# time her own trigger fires and the printed text says
						# simply "target ally" (Karkas' pool).
						if not get_death_target_targets(state, db).is_empty():
							state.pending_enter_play_effect = {
								"card_id": card_id,
								"effect": "exhaust_ally",
								"dmg_type": "exhaust",
								"amount": 0,
								"optional": true,
							}
							events.append(GameEvent.enter_play_target_required(
								card_id, "exhaust", 0))
					"ready_ally_cost_max":
						# Broan Charges-the-Fight: "When [this] enters play, you may
						# ready target ally with cost 2 or less." Bhenn's optional
						# shape with a ready and a printed-cost cap (parts[2]).
						var ready_cap := int(parts[2]) if parts.size() > 2 else 2
						if not get_enter_play_ready_targets(state, db, ready_cap).is_empty():
							state.pending_enter_play_effect = {
								"card_id": card_id,
								"effect": "ready_ally_cost_max",
								"dmg_type": "ready",
								"amount": ready_cap,
								"optional": true,
							}
							events.append(GameEvent.enter_play_target_required(
								card_id, "ready", ready_cap))
					"graveyard_to_hand_ally":
						# Dark Cleric Jocasta: "When Dark Cleric Jocasta enters play,
						# you may put target ally card from your graveyard into your
						# hand." Call the Spirit's fetch reached from an enter-play
						# trigger — and the FIRST enter-play target that lives in a
						# GRAVEYARD rather than in play, which is why the pool is
						# get_graveyard_search_candidates and not one of the in-play
						# pools above. Optional; an empty graveyard opens no prompt.
						if not get_enter_play_graveyard_targets(
								state, db, card.controller).is_empty():
							state.pending_enter_play_effect = {
								"card_id": card_id,
								"effect": "graveyard_to_hand_ally",
								"dmg_type": "graveyard",
								"amount": 0,
								"optional": true,
							}
							events.append(GameEvent.enter_play_target_required(
								card_id, "graveyard", 0))
					"steal_equipment":
						# Nyn'jah: "When Nyn'jah enters play, you may ready target
						# opposing equipment. You control that equipment while
						# Nyn'jah remains in your party." Optional; the pool is
						# OPPOSING equipment only (Hur's pool, narrowed by
						# controller), so no target → the trigger doesn't fire.
						if not get_enter_play_steal_targets(
								state, db, card.controller).is_empty():
							state.pending_enter_play_effect = {
								"card_id": card_id,
								"effect": "steal_equipment",
								"dmg_type": "steal",
								"amount": 0,
								"optional": true,
							}
							events.append(GameEvent.enter_play_target_required(
								card_id, "steal", 0))

	events.append_array(fire_opposing_ally_enter_watchers(state, card_id, db))

	# Pet (414.3b) and Unique-name (414.3a) uniqueness are NOT checked here: the
	# ally is in a play row now, so move_card has queued it and
	# drain_uniqueness_checks will look at it before priority moves again.

	return events


static func _resolve_play_equipment(state: GameState,
		action: PendingAction, db = null) -> Array[GameEvent]:
	var card_id: String = action.params.get("card_id", "")
	var card := state.get_card(card_id)
	if not card:
		return [GameEvent.make("action_fizzled", {
			"action_type": "play_equipment", "reason": "card_not_found",
		})]
	# Re-validate: card must still be on the chain (711.1); otherwise it fizzles.
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "chain":
		var fizzle_events: Array[GameEvent] = []
		fizzle_events.append(GameEvent.make("action_fizzled", {
			"action_type": "play_equipment", "reason": "card_left_chain",
		}))
		if zone and zone.zone_type != "graveyard":
			fizzle_events.append_array(GameLogic.move_card(state, card_id, card.owner + "_graveyard"))
		return fizzle_events

	var events: Array[GameEvent] = []
	# Staff of Dominance: "Staff of Dominance enters play exhausted." Rule 710.1b
	# — processed DURING entry, not as a ready entry followed by an exhaust, so
	# the flag is set before the move rather than exhausted after it. Combined
	# with an [Activate] power this is a full turn's delay: the card can't be
	# used until its controller's next ready step. Same flag Lazy Peons uses on
	# the resource-row path.
	var eq_def := db.get_def(card.card_def_id) as CardDef if db else null
	if eq_def and enters_play_exhausted(eq_def):
		card.is_exhausted = true
	# Rule 304.1 / 303.1: equipment enters play in its controller's hero row.
	events.append_array(GameLogic.move_card(state, card_id, card.controller + "_hero_row"))

	# Slot (414.3) and Unique-name (414.3a) uniqueness are checked from the
	# move_card queue — see drain_uniqueness_checks.

	# Herod's Shoulder: "When [this] enters play, you may search your deck for
	# a weapon card and reveal it. If you do, shuffle your deck and put that
	# card on top." Optional and non-targeted (a deck search is a CHOICE, not a
	# target — 706 is irrelevant), so it opens the same direct-call point
	# Circle of Life's deck search uses rather than going on the chain.
	if eq_def:
		var search_type := get_enter_play_deck_search_type(eq_def)
		if search_type != "":
			events.append_array(_open_deck_search_to_top(state, card.controller, search_type, db))

		# Will of Arlokk: "When Will of Arlokk enters play, your hero heals 3
		# damage from target hero or ally." Ra'chee's mandatory targeted
		# enter-play heal reached from EQUIPMENT instead of an ally — the
		# choose_enter_play_target machinery (pending_enter_play_effect, the
		# chain-entry capture in submit_action, the 706 re-check at resolution)
		# is entirely agnostic about which row the source sits in, so this is
		# the only new code the card needs. A hero is always in play, so the
		# trigger can never fizzle for want of a target.
		for entry in eq_def.effects.split("|"):
			var parts := entry.strip_edges().split(":")
			if parts.size() >= 2 and parts[0].strip_edges() == "on_enter" \
					and parts[1].strip_edges() == "heal_target":
				var heal_amount := int(parts[2]) if parts.size() > 2 else 0
				state.pending_enter_play_effect = {
					"card_id": card_id,
					"effect": "heal_target:%d" % heal_amount,
					"dmg_type": "heal",
					"amount": heal_amount,
				}
				events.append(GameEvent.enter_play_target_required(
					card_id, "heal", heal_amount))
				break

		# Sun-Gilded Shouldercaps: "When [this] enters play, you may exhaust
		# target ally." Bhenn Checks-the-Sky's optional enter-play exhaust reached
		# from EQUIPMENT: same pool (any in-play ally, either party), same optional
		# choice point, and no legal target opens no prompt.
		for entry2 in eq_def.effects.split("|"):
			var parts2 := entry2.strip_edges().split(":")
			if parts2.size() >= 2 and parts2[0].strip_edges() == "on_enter" 					and parts2[1].strip_edges() == "exhaust_ally" 					and state.pending_enter_play_effect.is_empty() 					and not get_death_target_targets(state, db).is_empty():
				state.pending_enter_play_effect = {
					"card_id": card_id,
					"effect": "exhaust_ally",
					"dmg_type": "exhaust",
					"amount": 0,
					"optional": true,
				}
				events.append(GameEvent.enter_play_target_required(
					card_id, "exhaust", 0))
				break

		# Predatory Gloves: "When Predatory Gloves enters play, target opponent
		# discards a card and you draw a card."
		events.append_array(_fire_enter_play_discard_draw(state, card_id, eq_def, db))

	return events


# ── Predatory Gloves (outland_203) ───────────────────────────────────────────
# "When Predatory Gloves enters play, target opponent discards a card and you
# draw a card."
#
# Recipe `on_enter:discard_opponent_draw:DISCARD:DRAW` — Mugger's Belt's payload
# reached from an ENTER-PLAY trigger instead of from the combat conclusion, so
# the card pays off the turn it lands and never again, where the belt pays off
# every time the hero connects.
#
# MANDATORY and CHOICELESS, so it resolves INLINE here rather than going on the
# chain (the Watcher Mal'wi / create_token convention) — nothing is announced,
# and "target opponent" is auto-chosen because a duel has exactly one, the same
# deviation Hypnotic Blade's `discard_opponent` already carries. 706 Untargetable
# is therefore irrelevant and the trigger can never fizzle.
#
# The two clauses are joined by "and", NOT by an "if you do" (709.2f): an
# EMPTY opposing hand makes the discard a no-op and the DRAW still happens, so
# the card is never dead. The discard reuses the ordinary pending-discard
# machinery (the Mias the Putrid pattern) and accumulates rather than replacing
# a count already pending (`_fire_shadow_bolt`'s precedent); the draw goes
# through GameLogic.draw_one, so the decked rule (410.6b), Brain Freeze's lock
# (415.9f) and Forbidden Knowledge's replacement all apply to it.
static func _fire_enter_play_discard_draw(state: GameState, card_id: String,
		eq_def: CardDef, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if not eq_def:
		return events
	var card := state.get_card(card_id)
	if not card:
		return events
	for entry in eq_def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts.size() < 2 or parts[0].strip_edges() != "on_enter":
			continue
		if parts[1].strip_edges() != "discard_opponent_draw":
			continue
		var n_discard := int(parts[2]) if parts.size() > 2 else 1
		var n_draw := int(parts[3]) if parts.size() > 3 else 1
		var discarder := _other_player(state, card.controller)
		if n_discard > 0 and discarder != "" 				and not state.cards_in_zone(discarder + "_hand").is_empty():
			if state.pending_discard_player == discarder:
				state.pending_discard_count += n_discard
			else:
				state.pending_discard_player = discarder
				state.pending_discard_count = n_discard
			events.append(GameEvent.discard_choice_opened(discarder,
					state.pending_discard_count, "card_effect"))
		for _i in range(n_draw):
			events.append_array(_draw_one(state, card.controller, db))
		break
	return events


# Rule 305.2a: an ability is ongoing if the bold word "Ongoing" appears in its
# text box. We tag that in the effects string with a leading "ongoing" segment.
static func _is_ongoing_ability(state: GameState, card_id: String, db) -> bool:
	var card := state.get_card(card_id)
	if not card:
		return false
	var def := db.get_def(card.card_def_id) as CardDef
	if not def:
		return false
	return is_ongoing_def(def)


# Static def-only variant of _is_ongoing_ability — used by the renderer / AI
# action-type dispatch, which have a CardDef but no live card_id.
static func is_ongoing_def(def: CardDef) -> bool:
	if not def:
		return false
	for seg in def.effects.split("|"):
		if seg.strip_edges() == "ongoing":
			return true
	return false


# ── Forms (rule 414.3b tag-count uniqueness + glossary Bear/Cat Form) ─────────
#
# A Form is an ongoing Ability with a `form:N` effects segment (the "Form (N)"
# type-line tag — all current Forms are Form (1)). A player may control at most
# N in-play cards with the tag; violations mirror the Pet/Unique sacrifice flow.
# Druid Feral Forms also carry `form_break:TAG` — "Destroy this card when you
# strike with a weapon or play a non-TAG ability." (Bear/Cat form: TAG = Feral;
# a future Moonkin Form would use form_break:Balance.) Shadowform's INVERTED
# condition — "when you play a Holy ability" — is `form_break_on:Holy`: it
# breaks on a MATCHING tag instead of a non-matching one, and only on ability
# plays (its printed text doesn't mention weapon strikes). Travel Form would
# carry `form:1` alone.
# What the form GRANTS is not on the card at all: it is keyed on the form NAME
# in GameState.FORM_GRANTS, so `form_state:bear` alone carries protector and
# the Feral break. See that table.

# `form:N` → N; -1 when the def carries no Form tag.
# Type-line slot tags with tag-count uniqueness (rule 414.3b): Form (N) on the
# Druid forms, Aspect (N) on the Hunter aspects. Each tag is its OWN slot — a
# player may control one Form and one Aspect at the same time — so every check
# below is keyed on the tag, never on "is it a slot card at all".
# Rule 414.3b tag-count uniqueness: each entry is an INDEPENDENT slot, so a
# player may control one Form AND one Aspect AND one Aura at once — the check
# counts only in-play cards sharing the ENTERING card's tag.
const SLOT_TAGS := ["form", "aspect", "aura", "stance"]


# The entering card's slot tag ("form"/"aspect") and capacity, or {} when the
# card carries no slot tag at all.
static func slot_tag_spec(def: CardDef) -> Dictionary:
	if not def:
		return {}
	for seg in def.effects.split("|"):
		var p := seg.strip_edges().split(":")
		if p[0] in SLOT_TAGS:
			return {"tag": p[0], "count": int(p[1]) if p.size() > 1 else 1}
	return {}


# Capacity for a specific slot tag, or -1 when the def doesn't carry that tag.
static func slot_count_for(def: CardDef, tag: String) -> int:
	var spec := slot_tag_spec(def)
	if spec.is_empty() or spec["tag"] != tag:
		return -1
	return int(spec["count"])


static func form_slot_count(def: CardDef) -> int:
	return slot_count_for(def, "form")


static func is_form_def(def: CardDef) -> bool:
	return form_slot_count(def) >= 0


# The `form_break` tag: the Form is destroyed when its controller strikes with a
# weapon or plays an ability WITHOUT this tag. "" = no such break condition.
#
# Derived from the FORM NAME first (GameState.FORM_GRANTS), because breaking on
# a non-Feral ability is part of what bear form and cat form ARE — it is in the
# glossary reminder text printed on every card that grants one, not in any
# card's own text. A card grants the break by declaring `form_state:bear` and
# nothing more.
#
# The explicit `form_break:TAG` segment remains as a fallback for an UNNAMED
# form (one carrying the Form (1) slot tag but no `form_state`), which the table
# cannot describe. A named form's table entry wins.
static func form_break_tag(def: CardDef) -> String:
	if not def:
		return ""
	for form_name in GameState.def_form_states(def):
		var tag := str(GameState.form_grants(form_name).get("break_tag", ""))
		if tag != "":
			return tag
	for seg in def.effects.split("|"):
		var p := seg.strip_edges().split(":")
		if p[0] == "form_break" and p.size() > 1:
			return p[1].strip_edges()
	return ""


# `form_break_on:TAG` → TAG; "" when the def has no inverted break condition.
# The mirror of form_break_tag: Bear/Cat Form break on a NON-matching ability,
# Shadowform breaks on a MATCHING one ("when you play a Holy ability"). A def
# carries at most one of the two; form_break_on wins where both appear.
static func form_break_on_tag(def: CardDef) -> String:
	if not def:
		return ""
	for seg in def.effects.split("|"):
		var p := seg.strip_edges().split(":")
		if p[0] == "form_break_on" and p.size() > 1:
			return p[1].strip_edges()
	return ""


# Rule 305.3: a Totem is an ability ally that enters the ally_row, can't be
# proposed as an attacker, and can be attacked/targeted like an ally. We tag it
# with a "totem[:element]" segment in the effects string.
static func is_totem_def(def: CardDef) -> bool:
	if not def:
		return false
	return def.is_totem()


# Rule 305.3a: "Totems are ability allies and count as both IN ALL ZONES." So a
# Totem CARD sitting in a graveyard (or a deck) is an ally card for every effect
# that looks for one — the rulebook's own worked example is Resurrection, i.e.
# Finkle Einhorn / Ancestral Spirit's effect verbatim. Its printed card_type is
# "Ability" / "Instant Ability", so a bare `card_type == "Ally"` test misses it;
# ask this instead anywhere the question is "is this an ally CARD".
# NOT for in-play ally-row scans — those already read the zone, where a totem is
# present by construction.
static func is_ally_card_def(def: CardDef) -> bool:
	if not def:
		return false
	return def.is_ally_card()


static func _resolve_play_ongoing_ability(state: GameState,
		action: PendingAction, db = null) -> Array[GameEvent]:
	var card_id: String = action.params.get("card_id", "")
	var card := state.get_card(card_id)
	if not card:
		return [GameEvent.make("action_fizzled", {
			"action_type": "play_ability", "reason": "card_not_found",
		})]
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "chain":
		var fizzle_events: Array[GameEvent] = []
		fizzle_events.append(GameEvent.make("action_fizzled", {
			"action_type": "play_ability", "reason": "card_left_chain",
		}))
		if zone and zone.zone_type != "graveyard":
			fizzle_events.append_array(GameLogic.move_card(state, card_id, card.owner + "_graveyard"))
		return fizzle_events

	var events: Array[GameEvent] = []
	var def := db.get_def(card.card_def_id) as CardDef if db else null
	# NOTE: the Form break for playing a non-Feral ability is NOT here — it fires
	# at ANNOUNCEMENT (submit_action), which is when a card is played (412.1a),
	# and covers every ongoing route (attachment, totem, hero-row) from there.
	# Rule 400.2: a targeted attachment resolves by entering play attached to
	# its announced target.
	if def and is_attachment_def(def):
		events.append_array(_resolve_attach(state, action, card, def, db))
		return events
	# Rule 305.3: a Totem is an ability ALLY — it enters the controller's ally_row
	# (so it can be attacked/targeted like an ally), not the hero row. It carries
	# summoning sickness like any other ally (irrelevant to attacking — totems
	# can't attack — but it means it isn't ready to be tapped for anything else).
	if def and is_totem_def(def):
		events.append_array(GameLogic.move_card(state, card_id, card.controller + "_ally_row"))
		card.just_summoned = true
		# 305.3a — a Totem is an ability ally, so an opposing Totem entering play
		# triggers "when an opposing ally enters play" watchers (Watcher Mal'wi,
		# Stone Guard Rashun) exactly as an ordinary ally does.
		events.append_array(fire_opposing_ally_enter_watchers(state, card_id, db))
		return events
	# On-play effect segments resolved in printed order BEFORE the ongoing part
	# settles into play (Bash: "Exhaust target hero or ally." / Claw: "Your hero
	# deals 3 melee damage to target hero or ally." — then "Ongoing: …").
	var target_id: String = action.params.get("target_id", "")
	if def and def.effects != "":
		for entry in def.effects.split("|"):
			var parts := entry.strip_edges().split(":")
			match parts[0].strip_edges():
				"exhaust_target":
					# 706 re-check at resolution; exhaust_card no-ops when the
					# target is already exhausted. Aimed at a proposed attacker
					# on the chain, the 601.3 recheck then fizzles the proposal.
					if _exhaust_target_ok(state, parts, target_id, db, action.source_player):
						events.append_array(GameLogic.exhaust_card(state, target_id))
				"destroy_target":
					# Jar Soul: "Remove target ally from the game." The on-play half of
					# an ongoing Ability (Shred Soul's rfg_instead on an ally target).
					# 706 / glossary 4217 re-check: a target that left play or became
					# Untargetable fizzles this half only.
					if parts.size() > 1 and parts[1].strip_edges() == "ally" 			and _is_ally(state, target_id) 			and _is_legal_target(state, target_id, db, false, action.source_player):
						if _destroy_removes_from_game(def):
							var jr_card := state.get_card(target_id)
							events.append_array(GameLogic.move_card(
									state, target_id, jr_card.owner + "_rfg"))
							events.append(GameEvent.card_removed_from_game(
									target_id, jr_card.owner))
						else:
							events.append_array(
								_destroy_card_trigger(state, target_id, card_id, db))
				"rfg_own_deck":
					# Forbidden Knowledge: "Remove your deck from the game." The
					# on-play half of an ongoing Ability, and the setup for its
					# ongoing draw replacement — every card goes to the
					# controller's own RFG zone (415.7a) marked as removed by
					# THIS copy (CardInstance.rfg_by), which is what makes the
					# FAQ's "only the cards you removed with that copy" hold.
					# Mandatory, non-targeted and choiceless, so nothing is
					# announced and 706 is irrelevant; an empty deck is a legal
					# no-op. It is not a draw and nothing is revealed, so the
					# decking rule (410.6b) never enters into it here — see
					# GameLogic.draw_one for the half that does.
					events.append_array(GameLogic.remove_deck_from_game(
						state, action.source_player, card_id))
				"hero_atk_this_turn":
					# Maul: "Your hero has +N ATK this turn." The on-play half of
					# a Form card, and the untargeted twin of Ravenous Bite's
					# pump: a Buff (stat `atk`, duration `turns`:1) on the
					# CASTER's own hero, so the end-of-turn sweep gives "this
					# turn" for free — correct even when cast on the opponent's
					# turn — and get_atk section (1) reads it live.
					# Unconditional, NOT Cat Form's `hero_atk_while_attacking`:
					# it counts while defending and while protecting too. Nothing
					# is announced (no target, no choice), so 706 is irrelevant
					# and the pump can never fizzle; a hero is always in play.
					# It also makes an otherwise 0-ATK hero a legal attacker,
					# since that gate probes get_atk live.
					var hat_amount := int(parts[1]) if parts.size() > 1 else 0
					var hat_ps := state.players.get(action.source_player) as PlayerState
					var hat_hero: String = hat_ps.hero_instance_id if hat_ps else ""
					if hat_amount != 0 and hat_hero != "":
						var hat_card := state.get_card(hat_hero)
						if hat_card:
							hat_card.active_buffs.append(Buff.make(
								"maul_hero_atk_this_turn", card_id, "atk",
								hat_amount, "turns", 1))
							events.append(GameEvent.atk_swing_applied(
								hat_hero, card_id, hat_amount))
				"deal_damage_to_target":
					# Same semantics as the play_instant branch: the HERO is the
					# damage source, packets go through the prevention pipeline.
					var amount := int(parts[1]) if parts.size() > 1 else 0
					var ps := state.players.get(action.source_player) as PlayerState
					var hero_id: String = ps.hero_instance_id if ps else ""
					if hero_id != "" and amount > 0 \
							and _is_legal_target(state, target_id, db, false, action.source_player):
						events.append_array(defer_packets(state, db, [{
							"source": hero_id, "target": target_id,
							"amount": amount,
							"dmg_type": parts[2].to_lower().strip_edges() if parts.size() > 2 else "",
							"from_ability": true,
						}]))
				"untargetable_by_opponents_this_turn":
					# Veil of Night (azeroth_104): "Your hero can't be targeted
					# by opponents this turn." The on-play half of an ongoing
					# card, Maul's slot — and deliberately NOT the Untargetable
					# keyword: that one is absolute and would blank the caster's
					# OWN heals and shields on their own hero. See
					# target_locked_from for the scoping.
					#
					# Nothing is announced (no target, no choice), so 706 is
					# irrelevant to this half and it can never fizzle — a hero is
					# always in play. Duration `turns`:1, so the end-of-turn
					# sweep gives "this turn" for free, which is correct even
					# when the card is flashed in on the OPPONENT's turn — the
					# common case, since that is when their links are aimed at
					# your hero. Priority is LIFO, so a Veil played in RESPONSE
					# to such a link resolves first and the link beneath it then
					# fizzles at its own 706 re-check (glossary 4217) with the
					# card still spent — a hard counter, not an interrupt (711).
					var vn_ps := state.players.get(action.source_player) as PlayerState
					var vn_hero: String = vn_ps.hero_instance_id if vn_ps else ""
					var vn_card := state.get_card(vn_hero) if vn_hero != "" else null
					if vn_card:
						vn_card.active_buffs.append(Buff.make(
							"veil_of_night_untargetable", card_id,
							"untargetable_by_opponents", 1, "turns", 1))
						events.append(GameEvent.make("target_lock_applied", {
							"card_id": vn_hero, "source_id": card_id,
							"player": action.source_player,
						}))
				"destroy_own_hero_attachments":
					# Stoneform: "Destroy any number of abilities attached to
					# your hero." A CHOICE, not a target — nothing is announced,
					# so 706 is irrelevant. An empty pool opens no choice point
					# at all (same convention as Bhenn's "no legal target —
					# no prompt"); a non-empty one is a direct-call point
					# resolved via choose_stoneform_destroy(), which
					# can_submit/pass_priority hard-block on.
					var sf_candidates := get_stoneform_destroy_candidates(
							state, action.source_player, db)
					if not sf_candidates.is_empty():
						state.pending_stoneform_player = action.source_player
						state.pending_stoneform_source = card_id
						events.append(GameEvent.stoneform_destroy_required(
								action.source_player, card_id, sf_candidates))
	# Rule 305.2c: any other non-attaching ongoing ability enters play in its
	# controller's hero row and remains there (providing its continuous
	# effect) until removed from play — it does not resolve-and-graveyard
	# like a non-ongoing ability.
	events.append_array(GameLogic.move_card(state, card_id, card.controller + "_hero_row"))
	# Blood Fury: "Blood Fury enters play WITH X fury counters on it." The
	# counters are part of the card entering play, so they are placed right
	# after the move rather than as an on-play effect — nothing can respond
	# between the two, and a reader that finds the card in the hero row always
	# finds its counters with it. X is the value announced with the play
	# (707.1), locked in at announcement like every other X.
	events.append_array(_apply_enters_with_counters(state, card_id, def,
			int(action.params.get("x_value", 0))))
	# Form/Aspect (1) tag-count uniqueness (414.3b) is checked from the move_card
	# queue — see drain_uniqueness_checks.
	return events


# `enters_with_counters:NAME:AMOUNT` — counters placed on a card as it enters
# play. AMOUNT is either a literal number or the token `X`, in which case it is
# the x_value announced with the play (Blood Fury, "4+X"). X is not re-derived
# here: an X-cost card can't be announced with X < 1 (_can_afford_play), and the
# resources were paid at announcement, so what entered play must match what was
# bought. Emits counter_changed so the badge tracks it like a berserk counter.
static func _apply_enters_with_counters(state: GameState, card_id: String,
		def: CardDef, x_value: int) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if not def or def.effects == "":
		return events
	var card := state.get_card(card_id)
	if not card:
		return events
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() != "enters_with_counters" or parts.size() < 3:
			continue
		var name := parts[1].strip_edges()
		var raw := parts[2].strip_edges()
		var amount: int = max(x_value, 0) if raw.to_upper() == "X" else int(raw)
		if name == "" or amount <= 0:
			continue
		var old_val := int(card.counters.get(name, 0))
		card.counters[name] = old_val + amount
		events.append(GameEvent.counter_changed(card_id, name, old_val,
				int(card.counters[name])))
	return events


# Resolution-side target check for exhaust_target: `exhaust_target:ally`
# (Exhaustion) accepts allies only; `exhaust_target:hero_or_ally` (Bash) also
# accepts heroes. Both re-check 706 legality.
static func _exhaust_target_ok(state: GameState, parts: PackedStringArray,
		target_id: String, db, by_player: String = "") -> bool:
	if not _is_legal_target(state, target_id, db, false, by_player):
		return false
	if parts.size() > 1 and parts[1] == "hero_or_ally":
		return _is_ally(state, target_id) or _is_hero(state, target_id)
	return _is_ally(state, target_id)


# ── Waylay (azeroth_105) — `stealth_damage_target_health` ─────────────────
# "If your hero is stealthed, it deals damage to that ally equal to that ally's
# health." Two reads, both of which are the WHOLE card:
#
# (1) "IS STEALTHED" is the ordinary Stealth keyword (glossary 4081, and the
#     rulebook's own "If your hero has Stealth" wording), so this asks the ONE
#     _has_keyword funnel — a printed keyword, Stealth's `hero_keyword` aura, a
#     timed grant and a form's grant all satisfy it, and no gate can disagree
#     with the rule. Public, because the AI asks the same question.
static func hero_is_stealthed(state: GameState, player_id: String, db) -> bool:
	var hero := state.get_hero(player_id)
	return hero != null and _has_keyword(hero, "stealth", db, state)


# (2) "EQUAL TO THAT ALLY'S HEALTH" is its HEALTH, not its remaining health —
#     the glossary defines the two separately ("Health: the number in the lower
#     right corner" vs "Remaining Health: the difference between its health and
#     the amount of damage that character has"), and this card says the former.
#     So it is get_max_hp (printed health plus every aura and attachment
#     currently modifying it), read LIVE at resolution.
#
# The consequence is the point of the card: the amount always equals or exceeds
# what is needed, so a stealthed hero KILLS the ally outright whatever state it
# is in — and against an already-damaged ally the excess is dealt in full
# (405.2 overkill), which a damage watcher (Skorn, whelp bounce) will see.
static func waylay_damage_amount(state: GameState, target_id: String, db) -> int:
	return max(state.get_max_hp(target_id, db), 0)


# The `grant_keyword_target:KIND:KEYWORD` segment split into parts, or an empty
# array when the def has none. Public accessor for the AI / UI.
static func grant_keyword_parts(def: CardDef) -> PackedStringArray:
	if not def or def.effects == "":
		return PackedStringArray()
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "grant_keyword_target":
			return parts
	return PackedStringArray()


# Resolution-side target check for `grant_keyword_target:KIND:KEYWORD`.
# `ally` (Sneak) accepts any ally either party; `friendly_ally` (Into the Fray —
# "target ally in your party") additionally requires the caster's control.
# Both re-check 706 legality.
static func _grant_keyword_target_ok(state: GameState, parts: PackedStringArray,
		target_id: String, caster: String, db) -> bool:
	if not _is_legal_target(state, target_id, db, false, caster):
		return false
	if not _is_ally(state, target_id):
		return false
	if parts.size() > 1 and parts[1] == "friendly_ally":
		var t := state.get_card(target_id)
		return t != null and t.controller == caster
	return true


static func _is_hero(state: GameState, card_id: String) -> bool:
	for pid in state.players:
		var ps := state.players.get(pid) as PlayerState
		if ps and ps.hero_instance_id == card_id:
			return true
	return false


# Rule 400.2 / 707.1d: a targeted attachment enters play attached to its
# announced target. The target is re-checked at resolution (706 / glossary
# 4217): if it left play, became Untargetable, or stopped matching the attach
# description, the attachment is put into its owner's graveyard instead.
# The attached card stays in play (zone "attached", rule 400.5) providing its
# Ongoing effect until its host leaves play (GameLogic.move_card destroys it).
static func _resolve_attach(state: GameState, action: PendingAction,
		card: CardInstance, def: CardDef, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var target_id: String = action.params.get("target_id", "")
	var parts := attach_parts(def)
	var target_ok := _is_legal_target(state, target_id, db, false, action.source_player)
	if target_ok and parts.size() > 1 and parts[1] == "ally":
		target_ok = _is_ally(state, target_id)
	elif target_ok and parts.size() > 1 and parts[1] == "hero_or_ally":
		target_ok = _is_hero_or_ally(state, target_id, db)
	elif target_ok and parts.size() > 1 and parts[1] == "hero":
		# Arcane Intellect: "Attach to target hero" — heroes only.
		target_ok = _is_hero(state, target_id)
	elif target_ok and parts.size() > 1 and parts[1] == "friendly_hero_or_ally":
		# Blessing of Protection — re-checked per 400.2: a target that changed
		# control away from the caster no longer matches "in your party".
		target_ok = _is_hero_or_ally(state, target_id, db) \
				and state.get_card(target_id).controller == card.controller
	elif target_ok and parts.size() > 1 and parts[1] == "opposing_hero_or_ally":
		# Marked for Death: "Attach to target opposing hero or ally." Re-checked
		# per 400.2 — a target that left play, became Untargetable, or CHANGED
		# CONTROL to the caster (Infernal, Nyn'jah) no longer matches the attach
		# description, so the attachment goes to its owner's graveyard.
		target_ok = _is_hero_or_ally(state, target_id, db) \
				and state.get_card(target_id).controller != card.controller
	elif target_ok and parts.size() > 1 and parts[1] == "melee_weapon":
		# Windfury Weapon: "Attach to one of your Melee weapons" — the target must
		# still be a Melee weapon controlled by the caster (400.2 re-check).
		target_ok = _is_melee_weapon(state, target_id, db) \
				and state.get_card(target_id).controller == card.controller
	# The Poison pair's rider, re-checked per 400.2 like every other part of an
	# attach description. It can never actually flip: the log is append-only
	# within a turn and cleared at turn start, and a link always resolves in the
	# turn it was announced — so this is uniformity, not a live hazard.
	if target_ok and attach_requires_combat_damaged_by_hero(def):
		target_ok = combat_damaged_by_hero_this_turn(
				state, card.controller, target_id)
	# Mind Control: "…with cost X", re-checked per 400.2 like every other part
	# of an attach description. Printed cost can't change, so in practice this
	# only bites when the announced target left play and a DIFFERENT card came
	# back under the same instance id — uniformity, not a live hazard.
	if target_ok and attach_cost_matches_target(def):
		target_ok = _attach_cost_x_ok(state, def, action, db)
	if not target_ok:
		events.append(GameEvent.make("action_fizzled", {
			"action_type": "play_ability", "reason": "attach_target_gone",
		}))
		events.append_array(GameLogic.move_card(state, card.instance_id, card.owner + "_graveyard"))
		return events
	var host := state.get_card(target_id)
	# Both sides of the relationship are set BEFORE move_card — see move_card's
	# contract (attachment setup lives in the caller).
	card.attached_to = target_id
	host.attachments.append(card.instance_id)
	events.append_array(GameLogic.move_card(state, card.instance_id, "attached"))
	events.append(GameEvent.card_attached(card.instance_id, target_id))
	# Mind Control: "Ongoing: You control attached ally." The engine's first
	# attachment that takes control of its own HOST, and it needed no new
	# mechanism — the borrowed-control LINK (CardInstance.stolen_by /
	# stolen_ids, Nyn'jah's shape) already means "this card holds that one while
	# the two are still in play together", and here the holder simply happens to
	# be an attachment rather than an ally. So the default `in_party` condition
	# is exactly right and GameLogic._check_borrowed_control needs no new arm:
	#
	#   • Destroy the ATTACHMENT (which its own play trigger does, every time
	#     its controller plays a card) and the move out of play breaks the link
	#     — the ally goes back to its owner's ally_row.
	#   • Destroy, bounce or exile the HOST and 400.5 takes the attachment with
	#     it; the host's own move already reset its controller.
	#
	# Control changes per 401.3: the ally moves to the new controller's ally_row
	# and is set `just_summoned`, so it can't attack the turn it changes hands.
	# Ownership never changes, so it returns to — and dies to the graveyard of —
	# its OWNER (415.9d), and a stolen Pet counts against the NEW controller's
	# capacity (the move queues the state-based check). Damage on it STAYS on it
	# when control reverts: a control change is a move WITHIN play, so 400.6a's
	# reset never runs.
	if _has_effect_flag(def, "attached_control_host") \
			and host.controller != card.controller:
		var mc_old := host.controller
		host.controller       = card.controller
		host.just_summoned    = true
		GameLogic.set_borrowed_control(state, target_id, card.instance_id)
		events.append_array(GameLogic.move_card(
				state, target_id, card.controller + "_ally_row"))
		events.append(GameEvent.control_changed(target_id, mc_old, card.controller))
	# "Attach to target ally and exhaust it." (Entangling Roots) — the exhaust
	# is part of the attach resolution, not a separate link.
	if "exhaust_it" in parts:
		events.append_array(GameLogic.exhaust_card(state, target_id))
	# Fireball: "Attach to target hero or ally, and your hero deals 4 fire
	# damage to it." The damage is part of the attach resolution, dealt by the
	# controller's HERO to the fresh host (packet pipeline — armor-preventable,
	# and fire-typed so World in Flames doubling applies). If it kills an ally
	# host, the attachment dies with it (400.5) inside the packet group's
	# destroy check.
	for seg in def.effects.split("|"):
		var dp := seg.strip_edges().split(":")
		if dp[0] == "attach_draw":
			# Arcane Intellect: "Attach to target hero, and its controller draws
			# a card." The draw belongs to the HOST's controller (normally the
			# caster, but the printed text follows the attached hero).
			var draw_n := int(dp[1]) if dp.size() > 1 else 1
			for _i in draw_n:
				events.append_array(_draw_one(state, host.controller, db))
		if dp[0] == "attach_discard_controller":
			# Shadow Word: Pain: "Attach to target hero or ally, and its
			# controller discards a card." Like attach_draw the discard follows
			# the HOST's controller, not the caster — attaching to your own
			# character makes YOU discard. Reuses the Mias pending-discard
			# machinery; no-op on an empty hand.
			var disc_n := int(dp[1]) if dp.size() > 1 else 1
			var disc_who: String = host.controller
			if disc_n > 0 and not state.cards_in_zone(disc_who + "_hand").is_empty():
				state.pending_discard_player = disc_who
				state.pending_discard_count  = disc_n
				events.append(GameEvent.discard_choice_opened(
					disc_who, disc_n, "card_effect"))
		if dp[0] == "attach_counters":
			# Cyclone: "Attach to target hero or ally, and put three wind
			# counters on Cyclone." Blood Fury's enters_with_counters shape on
			# the attach path — the counters are part of the card entering play
			# (nothing can respond between the move and the placement), so a
			# reader that finds the attachment always finds its counters with
			# it. They live on the ATTACHMENT, not on the host, which is what
			# the countdown trigger reads and what the badge shows.
			var ctr_name: String = dp[1].strip_edges() if dp.size() > 1 else ""
			var ctr_amt := int(dp[2]) if dp.size() > 2 else 0
			if ctr_name != "" and ctr_amt > 0:
				var ctr_old := int(card.counters.get(ctr_name, 0))
				card.counters[ctr_name] = ctr_old + ctr_amt
				events.append(GameEvent.counter_changed(card.instance_id,
						ctr_name, ctr_old, int(card.counters[ctr_name])))
		if dp[0] == "attach_heal":
			# Primal Mending: "Attach to target ally, and your hero heals N
			# damage from it." attach_deal_damage's mirror — the CASTER's hero
			# is the healer and the fresh host is the target, so attaching to an
			# opposing ally repairs THEIRS (the printed text says simply "target
			# ally"). The heal lands inline: there is no packet pipeline and
			# nothing to prevent. An undamaged host is a legal no-op, so unlike
			# the damage rider this can never kill the host and therefore never
			# takes the attachment down with it (400.5).
			var heal_amt := int(dp[1]) if dp.size() > 1 else 0
			var heal_hero := state.get_hero(card.controller)
			if heal_hero and heal_amt > 0:
				events.append_array(GameLogic.heal(
					state, target_id, heal_amt, db, heal_hero.instance_id))
		if dp[0] == "attach_deal_damage":
			var dmg_amt := int(dp[1]) if dp.size() > 1 else 0
			var att_hero := state.get_hero(card.controller)
			if att_hero and dmg_amt > 0:
				events.append_array(defer_packets(state, db, [{
					"source": att_hero.instance_id, "target": target_id,
					"amount": dmg_amt,
					"dmg_type": dp[2].to_lower().strip_edges() if dp.size() > 2 else "",
					"from_ability": true,
				}]))
	return events


static func _resolve_play_instant(state: GameState,
		action: PendingAction, db = null) -> Array[GameEvent]:
	var card_id:   String = action.params.get("card_id",   "")
	var target_id: String = action.params.get("target_id", "")
	var events: Array[GameEvent] = []
	events.append(GameEvent.make("instant_resolved", {
		"card_id": card_id, "player": action.source_player,
	}))
	# Dispatch effects from the card definition.
	if db:
		var card := state.get_card(card_id)
		var def  := db.get_def(card.card_def_id) as CardDef if card else null
		if def and def.effects != "":
			# Modal (707.1c): resolve ONLY the chosen mode's inner segment —
			# the dispatch below never sees the modes that weren't picked.
			var entries := def.effects.split("|")
			if is_modal_def(def):
				entries = PackedStringArray([selected_mode(def, action)])
			elif is_multi_modal_def(def):
				# Multi-modal (Totemic Call): resolve the chosen modes' inner
				# segments, in the card's PRINTED order, through this very same
				# dispatch — so each mode is an ordinary effects segment and
				# needs no modal-specific resolution code.
				#
				# Two re-checks, and they behave DIFFERENTLY on purpose.
				#
				# (a) The TARGET, per the card's own ERRATA: "if that target is
				#     illegal as this card tries to resolve, the ENTIRE card is
				#     interrupted." So an illegal fire target takes the whole
				#     play down — the draw and the ATK buff included — rather
				#     than fizzling its own half the way Ravenous Bite's two
				#     independent targets do. That is a real exception to the
				#     usual 706 / 4217 per-half fizzle, which is why it is
				#     checked HERE, before anything resolves.
				# (b) Each mode's TOTEM condition (709.2c — only as much as
				#     possible is performed). The condition is part of the mode
				#     ("IF you have an Air Totem, ..."), so a totem destroyed in
				#     the response window silences that mode alone and leaves
				#     the others to resolve. Read live off the board.
				var mm_effects := selected_totem_mode_effects(def, action)
				var mm_indices := selected_mode_indices(def, action)
				var mm_modes   := totem_modes(def)
				if multi_modal_needs_target(def, action) \
						and not (_is_legal_target(state, target_id, db, false, action.source_player)
							and _is_hero_or_ally(state, target_id, db)):
					events.append(GameEvent.make("action_fizzled", {
						"card_id": card_id, "reason": "multi_modal_target_gone",
					}))
					mm_effects = []
					mm_indices = []
				var kept: Array[String] = []
				for i in mm_indices.size():
					var element := String(mm_modes[mm_indices[i]].get("element", ""))
					if player_controls_totem(state, action.source_player, element, db):
						kept.append(mm_effects[i])
					else:
						events.append(GameEvent.make("mode_fizzled", {
							"card_id": card_id, "element": element,
						}))
				entries = PackedStringArray(kept)
			for entry in entries:
				var parts := entry.strip_edges().split(":")
				match parts[0].strip_edges():
					"destroy_target":
						# Re-check at resolution (rule 706 / glossary 4217): the
						# effect fizzles if the target left play OR became
						# Untargetable after the announce. For "protecting_ally"
						# (First to Fall) the target must also still be the ally
						# protecting this combat (combat_protector), which is why
						# destroying it in the defend window ends the combat with no
						# damage (603.1b) rather than passing the attack through.
						var dt_ok := _is_legal_target(state, target_id, db, false, action.source_player)
						if dt_ok and parts.size() > 1:
							match parts[1]:
								"protecting_ally":
									dt_ok = _is_protecting_ally(state, target_id, db)
								"exhausted_ally":
									# Coup de Grâce: re-check ally + exhausted (706 /
									# glossary 4217) — fizzles if it left play or readied.
									dt_ok = _is_exhausted_ally(state, target_id, db)
								"damaged_ally":
									# Execute: re-check ally + damaged. A target
									# HEALED to full in the response window fizzles
									# the destroy, card still spent -- the twin of
									# Coup de Grace's readying-in-response case.
									dt_ok = _is_damaged_ally(state, target_id, db)
								"ability":
									# Purge also re-checks the friendly-attachment
									# exclusion: a host that changed control (or an
									# attachment that moved) can fizzle the destroy.
									dt_ok = _is_destroyable_ability(state, def,
											target_id, action.source_player, db)
								"equipment":
									dt_ok = _is_in_play_equipment(state, target_id, db)
								"armor":
									# Sunder Armor: re-check equipment + armor
									# subtype (706 / glossary 4217).
									dt_ok = _is_destroyable_armor(state, target_id, db)
								"resource":
									# Lobotomize: re-check that it is still a
									# resource — a quest completed in the response
									# window flips face down but STAYS a resource,
									# while one spent to pay for that response is
									# merely exhausted, so neither saves it. Only
									# leaving the resource row does.
									dt_ok = _is_destroyable_resource(state, target_id)
						# Trophy Kill / Prey on the Weak: the printed-cost band is
						# re-checked at resolution too — a target that left play and
						# came back, or one swapped out from under the announce,
						# fizzles the destroy (706 / glossary 4217).
						if dt_ok and not _destroy_cost_band_ok(state, def, target_id, db):
							dt_ok = false
						if dt_ok:
							# Shred Soul (`rfg_instead`): remove from the game
							# instead of destroying — see _destroy_removes_from_game.
							if _destroy_removes_from_game(def):
								var rfg_card := state.get_card(target_id)
								events.append_array(GameLogic.move_card(
										state, target_id, rfg_card.owner + "_rfg"))
								events.append(GameEvent.card_removed_from_game(
										target_id, rfg_card.owner))
							else:
								events.append_array(
									_destroy_card_trigger(state, target_id, card_id, db))
					"interrupt_controller_ability_if_hero":
						# Shield Bash: "If you targeted a hero, you may interrupt
						# an ability card played by its controller."
						#
						# A CHOICE, not a target — the card says "AN ability
						# card" where Counterspell says "TARGET ability card" —
						# so it is made at RESOLUTION (709.2b) and the pool is
						# read LIVE: a link announced in the response window is
						# a candidate, and one already interrupted or resolved
						# is not. Nothing was announced for this half, so 706 is
						# irrelevant to it and it can never fizzle.
						#
						# Gated on the DAMAGE target having been a hero, checked
						# here rather than at announcement: aiming at an ally is
						# a perfectly legal play that simply skips this clause.
						# The pool is that hero's CONTROLLER's links (not the
						# caster's), so it can never counter your own spell.
						#
						# Optional ("you may"), hence a direct-call point rather
						# than an inline resolution — and an empty pool opens no
						# point at all.
						if _is_hero(state, target_id):
							var sb_victim := state.get_card(target_id)
							var sb_ctrl: String = sb_victim.controller if sb_victim else ""
							var sb_pool := get_interrupt_candidates(
									state, db, action.source_player, false, sb_ctrl)
							if sb_ctrl != "" and not sb_pool.is_empty():
								state.pending_shield_interrupt_player = action.source_player
								state.pending_shield_interrupt_source = card_id
								state.pending_shield_interrupt_ids.clear()
								for sb_id in sb_pool:
									state.pending_shield_interrupt_ids.append(sb_id as String)
								events.append(GameEvent.shield_interrupt_opened(
										action.source_player, card_id, sb_pool))
					"stealth_ramp_resource":
						# Lobotomize (azeroth_100): "…If your hero is stealthed,
						# put the top card of your deck into your resource row
						# face down and exhausted."
						#
						# A SEPARATE clause, not a rider on the destroy — the
						# card prints no "if you do", so the ramp happens whether
						# or not the destroy resolved (a resource bounced or
						# already destroyed in the response window fizzles that
						# half alone). It is therefore its own top-level segment
						# rather than living inside the destroy_target arm the
						# way Waylay's rider lives inside exhaust_target, where
						# both halves hang on the ONE announced target.
						#
						# "IS STEALTHED" is an EFFECT CONDITION, not a use
						# restriction (Point Blank's rule), so it is checked at
						# RESOLUTION (709.2c) and nowhere in the play gate: the
						# card is legal un-stealthed and simply destroys the
						# resource, and losing stealth in the response window
						# costs the ramp but not the destroy. It asks the ONE
						# _has_keyword funnel via hero_is_stealthed, so Stealth's
						# aura, Veil of Night's, a timed grant and a form's grant
						# all satisfy it.
						#
						# The ramp itself is rule 412.1c — an ADDITIONAL resource,
						# so it does not consume the turn's one-per-turn placement
						# — and it is NOT a draw (410.6b): nobody looks at the
						# card before it lands face down, so an empty deck is a
						# harmless no-op, never a decking loss. Shared with Anger
						# Management via _put_top_deck_card_as_resource.
						#
						# Note the two halves point in opposite directions: the
						# destroy is a resource off THEIR row and the ramp is one
						# onto YOURS, so stealthed the card is a two-point swing.
						if hero_is_stealthed(state, action.source_player, db):
							events.append_array(_put_top_deck_card_as_resource(
									state, action.source_player))
					"atk_swing":
						# Ravenous Bite: "Target ally has +3 ATK this turn.
						# Target ally has -3 ATK this turn." The two announced
						# targets resolve INDEPENDENTLY in printed order — each
						# is re-checked (706 / glossary 4217, plus still-an-ally)
						# on its own, so killing or bouncing one target in
						# response fizzles only that half of the card. Picking
						# the same ally for both slots nets 0, as printed.
						events.append_array(_apply_atk_swing(state, action, def, card_id, db))
					"choose_destroy":
						# Crushing Blow: "Choose one or both: Destroy target armor;
						# or destroy target weapon." Each announced half resolves
						# independently — see _apply_choose_destroy.
						events.append_array(
							_apply_choose_destroy(state, action, def, card_id, db))
					"destroy_targets_per_cost_removed":
						# Expose Armor: "Destroy X target armor, where X is the
						# number of Combo cards removed." X was fixed at announcement
						# by the additional cost, so resolution has nothing to
						# recompute - it just re-checks each announced target on its
						# own. See _apply_destroy_targets_per_cost.
						events.append_array(_apply_destroy_targets_per_cost(
							state, action, def, card_id, db))
					"exhaust_target":
						# "Exhaust target ally." (Exhaustion) or "Exhaust target hero
						# or ally." (hero_or_ally variant). Re-check at resolution
						# (706): fizzles if the target left play / became Untargetable.
						# exhaust_card no-ops if it's already exhausted. Played in
						# response to a combat proposal and aimed at the attacker, the
						# 601.3 recheck then fizzles the proposal (attacker not ready).
						if _exhaust_target_ok(state, parts, target_id, db, action.source_player):
							events.append_array(GameLogic.exhaust_card(state, target_id))
							# Gouge: "It can't ready during its controller's next
							# ready step." Flag the target — consumed at that ready
							# step (TurnManager._enter_ready). Applies even if the
							# target was already exhausted.
							if _has_effect_flag(def, "gouge_cant_ready"):
								state.get_card(target_id).counters["gouge_skip_ready"] = 1
								events.append(GameEvent.make("card_ready_locked",
										{"card_id": target_id, "source_id": card_id}))
							# Waylay: "If your hero is stealthed, it deals damage
							# to that ally equal to that ally's health."
							#
							# An EFFECT CONDITION, not a use restriction (Point
							# Blank's rule), so it is checked HERE at resolution
							# (709.2c — only as much as possible is performed)
							# and nowhere in the play gate: the card is legal at
							# any priority and simply exhausts for 2 when the
							# hero isn't stealthed. Losing stealth in the
							# response window therefore costs the damage but not
							# the exhaust.
							#
							# Both halves hang on the ONE announced target ("that
							# ally"), which is why this lives inside the
							# _exhaust_target_ok branch: a target that left play
							# or became Untargetable takes the whole card down.
							# It is NOT gated on the exhaust having DONE
							# anything, though — there is no "if you do", so an
							# already-exhausted ally still takes the damage.
							#
							# The HERO is the source ("it deals"), so the packet
							# is tagged from_ability (Chromatic Cloak's +1,
							# Berserker Stance's unconditional bonus) and
							# Lionheart Helm makes it unpreventable. It carries
							# NO damage type: per 408.3a a packet created outside
							# combat conclusion has the types its modifier
							# specifies, and this modifier specifies none (the
							# "melee if unspecified" default is combat-conclusion
							# only) — so World in Flames, Shadowform and Aspect
							# of the Hawk all look straight past it.
							#
							# It also BREAKS Stealth: the damage records a
							# damage_dealt turn-log entry, which is exactly what
							# destroy_self_on_hero_damage sweeps for, so the
							# combo is a one-shot by construction.
							if _has_effect_flag(def, "stealth_damage_target_health") \
									and hero_is_stealthed(state, action.source_player, db):
								var wl_ps := state.players.get(action.source_player) as PlayerState
								var wl_hero: String = wl_ps.hero_instance_id if wl_ps else ""
								var wl_amount := waylay_damage_amount(state, target_id, db)
								if wl_hero != "" and wl_amount > 0:
									events.append_array(defer_packets(state, db, [{
										"source": wl_hero, "target": target_id,
										"amount": wl_amount,
										"dmg_type": "",
										"from_ability": true,
									}]))
						# Intercept: "...and your hero deals 1 melee damage to
						# it." Unconditional (no "if" clause, unlike Waylay's
						# stealth gate) - the exhaust and the damage both hang on
						# the ONE announced target, so this lives in the same
						# _exhaust_target_ok branch: a target that left play or
						# became Untargetable takes the whole card down. Hero-
						# sourced, so the packet is tagged from_ability
						# (Chromatic Cloak's +1) and carries the printed dmg_type.
						var ex_dmg := _exhaust_deal_damage_spec(def)
						if ex_dmg.size() == 2:
							var ex_ps := state.players.get(action.source_player) as PlayerState
							var ex_hero: String = ex_ps.hero_instance_id if ex_ps else ""
							if ex_hero != "":
								events.append_array(defer_packets(state, db, [{
									"source": ex_hero, "target": target_id,
									"amount": int(ex_dmg[0]),
									"dmg_type": String(ex_dmg[1]),
									"from_ability": true,
								}]))
					"grant_keyword_target":
						# "Target ally has <keyword> this turn." — Sneak
						# (elusive, any ally) / Into the Fray (ferocity, your
						# party only). Buff-granted with duration turns:1 so the
						# normal end-of-turn sweep expires it and leaving play
						# clears it; read by _has_keyword ("grant_<keyword>").
						# Re-check at resolution (706 / glossary 4217): fizzles
						# if the target left play or became Untargetable.
						if _grant_keyword_target_ok(state, parts, target_id,
								action.source_player, db):
							var gk_word := parts[2].strip_edges() if parts.size() > 2 else ""
							if gk_word != "":
								state.get_card(target_id).active_buffs.append(
									Buff.make("granted_" + gk_word, card_id,
										"grant_" + gk_word, 1, "turns", 1))
								events.append(GameEvent.keyword_granted(
									target_id, gk_word, card_id))
					"buff_atk_target":
						# Bestial Wrath: "Target Pet has +3 ATK this turn.
						# Prevent all damage that would be dealt to it this turn."
						# Both clauses hang off the ONE announced target ("it"),
						# so the shield rides here as a rider flag rather than as
						# its own segment with its own target.
						#
						# Re-check at resolution (706 / glossary 4217): fizzles
						# whole if the target left play, became Untargetable or
						# stopped being a Pet. Both grants are Buffs with
						# duration turns:1, so the end-of-turn sweep gives "this
						# turn" for free (correct even when cast on the
						# opponent's turn) and leaving play clears them.
						if _is_legal_target(state, target_id, db, false, action.source_player) \
								and _is_pet(state, target_id, db):
							var bw_amount := int(parts[2]) if parts.size() > 2 else 0
							var bw_target := state.get_card(target_id)
							if bw_amount != 0:
								bw_target.active_buffs.append(
									Buff.make("buff_atk_target", card_id,
										"atk", bw_amount, "turns", 1))
								events.append(GameEvent.make("atk_buffed",
									{"card_id": target_id, "amount": bw_amount,
									 "source_id": card_id}))
							# "Prevent all damage that would be dealt to it this
							# turn." Enforced in GameLogic.prevent, which reads
							# this buff off the TARGET (Brother Rhone's shield
							# slot, but instance-scoped and source-agnostic).
							# Unpreventable damage (Lionheart Helm, Annihilator)
							# still lands: 717 short-circuits before any shield.
							if _has_effect_flag(def, "prevent_all_damage_this_turn"):
								bw_target.active_buffs.append(
									Buff.make("prevent_all_damage", card_id,
										"prevent_all_damage", 1, "turns", 1))
								events.append(GameEvent.make("damage_shield_granted",
									{"card_id": target_id, "source_id": card_id}))
					"return_to_hand":
						# "Put target ally into its owner's hand." (Withdraw), or
						# "...from your party" friendly-only (Fall Back).
						# Re-check at resolution (706): fizzles if the ally left
						# play / became Untargetable. move_card destroys any
						# attachments on it (400.5) and, if it was a proposed
						# attacker/defender on the chain, the proposal's 601.3
						# recheck fizzles the combat.
						# Fear adds "target OPPOSING ally". The side test reads the
						# SPELL's controller live, so an effect that changes control
						# of the target while the link waits (Infernal, Helwen,
						# Staff of Dominance) fizzles the bounce in either direction
						# — an ally that became ours is no longer "opposing", and
						# one that became theirs is no longer "in your party".
						# A TOKEN ceases to exist rather than reaching a hand
						# (move_card's token branch).
						var rth_kind: String = parts[1] if parts.size() > 1 else "ally"
						var rth_target := state.get_card(target_id)
						var rth_caster := state.get_card(card_id)
						var rth_side_ok := true
						if rth_kind == "friendly_ally" or rth_kind == "opposing_ally":
							if rth_target == null or rth_caster == null:
								rth_side_ok = false
							elif rth_kind == "friendly_ally":
								rth_side_ok = rth_target.controller == rth_caster.controller
							else:
								rth_side_ok = rth_target.controller != rth_caster.controller
						if _is_legal_target(state, target_id, db, false, action.source_player) \
								and _is_ally(state, target_id) and rth_side_ok:
							var rth_card := state.get_card(target_id)
							events.append_array(GameLogic.move_card(
								state, target_id, rth_card.owner + "_hand"))
							events.append(GameEvent.card_returned_to_hand(
								target_id, card_id))
					"prevent_hero_damage_from_target":
						# Holy Shield: "Prevent the next 5 damage that would be
						# dealt to your hero BY target hero or ally this turn. When
						# damage is prevented this way, your hero deals that amount
						# of holy damage to that character."
						#
						# Soul Link's COUNTED shield with a source SCOPE and a
						# reflect. Note what the target is: NOT the character being
						# shielded (that is always the caster's own hero, named by
						# the card, so that half can never fizzle) but the character
						# being warded AGAINST. The grant therefore rides the HERO
						# as a scoped `prevent_damage_amount_from:<id>:<type>` Buff
						# (duration turns:1 — the end-of-turn sweep gives "this
						# turn" for free, correct when cast on the opponent's turn,
						# which is the only turn it usually matters), spent point by
						# point in GameLogic.prevent branch (a4) and netted out of
						# the armor prevention offer for a matching packet only.
						#
						# Rule 706 / glossary 4217: re-checked here — a warded-
						# against character that left play or became Untargetable
						# fizzles the whole thing, and the card is still spent.
						# Either party's characters are legal ("target hero or
						# ally"), so a human may ward against their own.
						#
						# It shields the HERO only — an ally this player controls is
						# never covered, which is the card's real limit and why it
						# belongs in a deck whose hero PROTECTS (602.2) and so eats
						# the attacks on purpose. Unpreventable damage (Lionheart
						# Helm, Chastise) bypasses it, consumes none of it, and
						# therefore reflects nothing (717).
						var hs_amount := int(parts[1]) if parts.size() > 1 else 0
						var hs_type := parts[2].to_lower().strip_edges() if parts.size() > 2 else ""
						if hs_amount > 0 and _is_legal_target(state, target_id, db, false, action.source_player) \
								and _is_hero_or_ally(state, target_id, db):
							var hs_hero := state.get_hero(action.source_player)
							if hs_hero:
								hs_hero.active_buffs.append(Buff.make(
									"holy_shield", card_id,
									"prevent_damage_amount_from:%s:%s" % [target_id, hs_type],
									hs_amount, "turns", 1))
								events.append(GameEvent.make("damage_shield_granted", {
									"target": hs_hero.instance_id, "source": card_id,
									"kind": "counted", "amount": hs_amount,
									"from": target_id,
								}))
					"heal_target":
						# "Your hero heals N damage from target hero or ally."
						# Reached BOTH as a top-level segment (Healing Touch,
						# `heal_target:10`) and as a modal mode (Natural
						# Selection) — the modal dispatch above collapses to the
						# chosen mode's inner segment, so one arm serves both.
						# Either party's characters are legal ("target hero or
						# ally", no "friendly"), so a human may repair the
						# opponent's board. Re-check at resolution (706 /
						# glossary 4217): fizzles if the target left play or
						# became Untargetable. heal() no-ops on an undamaged
						# target, which is a legal (wasteful) play, not an
						# illegal one.
						# The HERO is the healer as printed ("YOUR HERO heals N
						# damage from target hero or ally"), so it is passed as the
						# heal's source — which is what Hide of the Wild's
						# hero_heal_bonus keys on.
						var heal_amount := int(parts[1]) if parts.size() > 1 else 0
						var ht_src := heal_source_id(def, state, card_id, card.controller)
						if heal_amount > 0 and _is_legal_target(state, target_id, db, false, action.source_player):
							events.append_array(GameLogic.heal(
								state, target_id, heal_amount, db, ht_src))
					"heal_party":
						# Prayer of Healing: "Your hero heals N damage from each
						# hero and ally in your party." Lady Courtney Noel's party
						# sweep reached from a HAND card instead of an activated
						# power — the same live read of the caster's own hero plus
						# their ally_row (totems included, 305.3a), the opponent
						# untouched. Non-targeted and friendly-only, so nothing is
						# announced, 706 Untargetable is irrelevant and it can NEVER
						# fizzle; the party is read live at RESOLUTION, so an ally
						# that arrived in the response window is healed and one that
						# left is not. The HERO is the healer as printed, but a heal
						# lands inline (no packet pipeline, nothing to prevent and no
						# `from_ability` tag to boost), so that only matters to a
						# future "when your hero heals" watcher. heal() no-ops on an
						# undamaged character and emits nothing, and a
						# `cannot_be_healed` lock (Mortal Strike) empties that
						# character's share alone.
						var party_n := int(parts[1]) if parts.size() > 1 else 0
						if party_n > 0:
							var party_pid := card.controller
							var ph_hero := state.get_hero(party_pid)
							var ph_src := heal_source_id(def, state, card_id, party_pid)
							for ph_ally in state.cards_in_zone(party_pid + "_ally_row"):
								events.append_array(GameLogic.heal(
									state, ph_ally.instance_id, party_n, db, ph_src))
							if ph_hero:
								events.append_array(GameLogic.heal(
									state, ph_hero.instance_id, party_n, db, ph_src))
					"deal_damage_to_target":
						# "Your hero deals N <type> damage to target hero or ally."
						# (Quick Strike). Target is announced at play time (rule 601-style;
						# gives humans cancellable targeting). The HERO is the damage
						# source per the card text, not this ability card. If the target
						# left play before resolution, the damage fizzles (711.1) and the
						# card still goes to the graveyard below.
						# AMOUNT literal "X" (Aimed Shot, cost 1+X): the announced
						# x_value paid at submission is the damage dealt.
						var amount: int
						if parts.size() > 1 and parts[1].strip_edges() == "X":
							amount = int(action.params.get("x_value", 0))
						else:
							amount = int(parts[1]) if parts.size() > 1 else 0
						# Eviscerate: "…X is 2 plus the number of Combo cards
						# removed." The removal is an additional cost paid at
						# ANNOUNCEMENT, so what is added here is the count captured
						# on the action then — a card recovered from RFG in the
						# response window can't shrink a price already paid.
						amount += damage_per_cost_removed(def) \
								* int(action.params.get("_gy_cost_removed", 0))
						var ps := state.players.get(action.source_player) as PlayerState
						var hero_id: String = ps.hero_instance_id if ps else ""
						# Point Blank: the "if your hero is defending" clause is
						# evaluated HERE (709.2c) — cast outside a defend window
						# it resolves into nothing, and the card is still spent.
						# The target must also still BE the attacker: something
						# that walked out of combat in the response window
						# (Avanthera, Blink) is no longer a legal "attacker".
						var pb_ok := hero_defending_condition_ok(
								state, def, action.source_player)
						if pb_ok and _instant_targets_attacker_only(def) \
								and not _is_combat_attacker(state, target_id):
							pb_ok = false
						if hero_id != "" and amount > 0 and pb_ok \
								and _is_legal_target(state, target_id, db, false, action.source_player):
							# Shadow Bolt: "When that character is destroyed this
							# turn, its controller discards a card." The mark is
							# placed BEFORE the damage lands, which is what makes
							# the spell's OWN kill fire it — the delayed trigger
							# exists from the moment the spell resolves, and the
							# damage is then just the first thing that can satisfy
							# it. See _mark_destroy_discard.
							if _has_effect_flag_prefix(def, "mark_destroy_discard"):
								events.append_array(_mark_destroy_discard(state, target_id))
							# Packet pipeline (717.2c): the paired riders — drain
							# heal (Steal Essence), discard-per-damage (Mind
							# Spike/Blast), restriction riders (Frostbolt / Frost
							# Shock) — travel WITH the packet so they run after the
							# prevention point, reading the damage actually dealt.
							events.append_array(defer_packets(state, db, [{
								"source": hero_id, "target": target_id,
								"amount": amount,
								"dmg_type": parts[2].to_lower().strip_edges() if parts.size() > 2 else "",
								"drain_heal_per": _drain_heal_per_damage(def),
								"drain_heal_to": hero_id,
								"discard_per": _discard_per_damage(def),
								"riders": parts[3] if parts.size() > 3 else "",
								"from_ability": true,
								# Chastise: "That damage can't be prevented." The
								# first card to print unpreventability on the
								# DAMAGE rather than have it derived from the
								# source (Lionheart Helm / Annihilator), so it
								# rides the packet. Per 717 it short-circuits
								# before every shield and consumes none of them.
								"unpreventable": _has_effect_flag(
										def, "damage_unpreventable"),
								# Shiv: "That damage counts as combat damage."
								# A bare rider on an ordinary targeted burn, and
								# the first time a packet created OUTSIDE the
								# combat conclusion carries the `combat` opt. It
								# is not a replacement effect and changes neither
								# the amount nor the type (408.3a still gives it
								# `melee` from the segment) — it changes only what
								# the damage COUNTS AS, which is read in exactly
								# two places and both cut in opposite directions:
								# the turn log's `is_combat` (so the Poison pair's
								# "dealt combat damage by your hero this turn"
								# attach line is satisfied without ever attacking,
								# which is the card), and the combat-ONLY
								# prevention shields (Katsin Bloodoath, Kayleitha),
								# which can now eat a ping they would otherwise
								# look straight past. 602 is untouched: nothing
								# here is a combat STEP, so no attacker, no
								# defender, and no conclusion trigger fires.
								"combat": _has_effect_flag(
										def, "counts_as_combat_damage"),
							}]))
					"deal_damage_weapon_atk":
						# Mortal Strike: "Your hero deals X melee damage to target
						# hero or ally, where X is 1 plus the ATK of one of your
						# Melee weapons. That character can't be healed this turn."
						# Quick Strike's branch with the amount read LIVE off the
						# board instead of printed (Skewer's trick, but off a
						# WEAPON rather than an ally): field 1 is the flat part,
						# field 2 the damage type.
						#
						# WHICH Melee weapon is a choice the printed card leaves
						# open; picking a weaker one is never advantageous, so the
						# best is taken automatically rather than opening a choice
						# point (same reasoning as Augustus' auto-chosen
						# rfg_allies — see data/rules_deviations.md). With NO Melee
						# weapon in play there is nothing to add and X is the flat
						# part alone (709.2c — as much as possible happens), so the
						# card stays castable purely for the heal lock.
						#
						# The HERO is the source per the card text, so the packet
						# is `from_ability` (Chromatic Cloak boosts it) and carries
						# the printed type. The no-heal clause rides as a packet
						# RIDER, so like Frostbolt's restrictions it lands only on
						# a target that SURVIVED — a dead character can't be healed
						# anyway.
						#
						# Backstab narrows both halves with its own riders:
						# `weapon_subtype:Dagger` reads the amount off Daggers
						# alone, and `target_must_be_exhausted` is re-checked HERE
						# as well as at announcement — a target that READIES in the
						# response window is no longer legal and the spell fizzles,
						# card still spent (706 / glossary 4217).
						var mw_base := int(parts[1]) if parts.size() > 1 else 0
						var mw_ps := state.players.get(action.source_player) as PlayerState
						var mw_hero: String = mw_ps.hero_instance_id if mw_ps else ""
						var mw_amount := mw_base + best_weapon_atk(
								state, action.source_player, db,
								weapon_subtype_filter(def))
						var mw_target_ok := _is_legal_target(state, target_id, db, false, action.source_player) \
								and (not target_must_be_exhausted(def) \
									or _is_exhausted_character(state, target_id, db))
						if mw_hero != "" and mw_amount > 0 and mw_target_ok:
							events.append_array(defer_packets(state, db, [{
								"source": mw_hero, "target": target_id,
								"amount": mw_amount,
								"dmg_type": parts[2].to_lower().strip_edges() if parts.size() > 2 else "",
								"riders": "cannot_be_healed" if _has_effect_flag_prefix(
										def, "cant_be_healed_this_turn") else "",
								"from_ability": true,
							}]))
					"ally_atk_damage":
						# Skewer: "Choose an ally in your party. It deals damage
						# equal to its ATK to target ally." The chosen source
						# (source_id) and the announced target (target_id) are
						# BOTH re-checked here: the source must still be an ally
						# in the caster's party (it deals the damage — gone, no
						# damage happens at all, 709.2c), the target per 706 /
						# glossary 4217. The ATK is read LIVE, which is the card's
						# trick: a "while attacking" bonus (Zorm Stonefury) counts
						# exactly while the source is attacking (602.1 — from the
						# attack window onward), and an aura killed in the response
						# window no longer does. The ALLY deals the damage, not
						# your hero, so the packet is NOT `from_ability`. Its type is
						# MELEE (408.3a): only a combat-conclusion packet takes the
						# source character's printed damage type — this one is created
						# outside combat by a modifier that names no type, so it is
						# plain melee damage whatever icon the chosen ally prints.
						var sk_source: String = action.params.get("source_id", "")
						var sk_src := state.get_card(sk_source)
						var sk_src_ok := sk_src != null \
								and _is_ally(state, sk_source) \
								and sk_src.controller == action.source_player
						# Kill Command: the Pet is a TARGET — still a Pet, still legal.
						if sk_src_ok and ally_atk_source_is_pet_target(def):
							sk_src_ok = _is_pet(state, sk_source, db) \
									and _is_legal_target(state, sk_source, db, false, action.source_player)
						if sk_src_ok and _is_legal_target(state, target_id, db, false, action.source_player) \
								and _is_ally(state, target_id):
							var sk_amount := state.get_atk(sk_source, db)
							if sk_amount > 0:
								events.append_array(defer_packets(state, db, [{
									"source": sk_source, "target": target_id,
									"amount": sk_amount,
									"dmg_type": "melee",
								}]))
					"deal_damage_and_heal":
						# Shock and Soothe: "Your hero deals N <type> damage to
						# target hero or ally and heals M damage from another
						# target hero or ally." Recipe
						# deal_damage_and_heal:DMG:TYPE:HEAL — same key as the
						# Grennan hero power. The two announced targets resolve
						# INDEPENDENTLY, each re-checked (706 / glossary 4217),
						# so answering one of them in response fizzles only that
						# half. The heal is unconditional (not per-damage) and
						# lands inline; the damage packet goes through the
						# prevention pipeline (`from_ability` — Chromatic Cloak's
						# +1 applies, World in Flames doubles a fire version).
						var dh_dmg  := int(parts[1]) if parts.size() > 1 else 0
						var dh_heal := int(parts[3]) if parts.size() > 3 else 0
						var dh_ps := state.players.get(action.source_player) as PlayerState
						var dh_hero: String = dh_ps.hero_instance_id if dh_ps else ""
						var dh_heal_id: String = action.params.get("heal_target_id", "")
						if dh_hero != "":
							if dh_heal > 0 and _is_legal_target(state, dh_heal_id, db, false, action.source_player):
								events.append_array(GameLogic.heal(
									state, dh_heal_id, dh_heal, db, dh_hero))
							if dh_dmg > 0 and _is_legal_target(state, target_id, db, false, action.source_player):
								events.append_array(defer_packets(state, db, [{
									"source": dh_hero, "target": target_id,
									"amount": dh_dmg,
									"dmg_type": parts[2].to_lower().strip_edges() if parts.size() > 2 else "",
									"from_ability": true,
								}]))
					"chain_lightning":
						# "Your hero deals A1 <type> damage to target hero or ally. Your
						# hero may deal A2 <type> damage to another hero or ally. Your
						# hero may deal A3 <type> damage to another hero or ally."
						# (Chain Lightning). Up to 3 targets are announced at play time
						# (target_id/target_id_2/target_id_3); each wave resolves in
						# printed order, with its own destruction/game-over check before
						# the next wave — a target destroyed by an earlier wave simply
						# can't be hit again (711.1), it doesn't invalidate the cast.
						var cl_amounts: Array[int] = [
							int(parts[1]) if parts.size() > 1 else 0,
							int(parts[2]) if parts.size() > 2 else 0,
							int(parts[3]) if parts.size() > 3 else 0,
						]
						var cl_ps := state.players.get(action.source_player) as PlayerState
						var cl_hero_id: String = cl_ps.hero_instance_id if cl_ps else ""
						var cl_targets := _chain_lightning_targets(action)
						if cl_hero_id != "":
							var cl_packets: Array = []
							for i in cl_targets.size():
								var cl_target_id: String = cl_targets[i]
								var cl_amount: int = cl_amounts[i] if i < cl_amounts.size() else 0
								# Rule 706 re-check per wave. Waves 2/3 select rather
								# than target (card-specific exception), so only the
								# 1st wave also fizzles on became-Untargetable.
								if cl_amount <= 0 \
										or not _is_legal_target(state, cl_target_id, db, i > 0):
									continue
								cl_packets.append({"source": cl_hero_id,
									"target": cl_target_id, "amount": cl_amount,
									"from_ability": true})
							# Packet pipeline: waves land in printed order with their
							# own destroy check; a target killed by an earlier wave
							# is skipped at land time (711.1).
							events.append_array(defer_packets(state, db, cl_packets))
					"divided_damage":
						# "Your hero deals X nature damage divided as you choose to
						# any number of target allies." (Lightning Storm). The X
						# picks announced in `target_ids` (one per point, repeats
						# allowed) are tallied per ally and land as ONE packet each,
						# in first-pick order — so a triple-picked ally takes a
						# single 3-damage hit, and the replacement effects
						# (Chromatic Cloak, World in Flames) apply once per target
						# rather than once per point.
						# Each target is re-checked on its own (706 / glossary
						# 4217): killing or bouncing one in response fizzles only
						# that ally's share, the rest of the division still lands.
						var dd_type := parts[2].to_lower().strip_edges() if parts.size() > 2 else ""
						var dd_ps := state.players.get(action.source_player) as PlayerState
						var dd_hero: String = dd_ps.hero_instance_id if dd_ps else ""
						if dd_hero != "":
							var dd_order: Array[String] = []
							var dd_tally := {}
							for dd_tid in action.params.get("target_ids", []):
								if not dd_tally.has(dd_tid):
									dd_order.append(dd_tid)
									dd_tally[dd_tid] = 0
								dd_tally[dd_tid] += 1
							var dd_packets: Array = []
							for dd_tid in dd_order:
								if not _is_legal_target(state, dd_tid, db, false, action.source_player) \
										or not _is_ally(state, dd_tid):
									continue
								dd_packets.append({"source": dd_hero, "target": dd_tid,
									"amount": int(dd_tally[dd_tid]), "dmg_type": dd_type,
									"from_ability": true})
							events.append_array(defer_packets(state, db, dd_packets))
					"multi_shot":
						# "Your hero deals N ranged damage to each of up to three
						# target heroes and/or allies." (Multi-Shot). Recipe
						# multi_shot:N:TYPE. Up to 3 targets announced at play time
						# (target_id/_2/_3); each takes the same N damage, resolved in
						# printed order with its own destruction/game-over check (a
						# target killed by an earlier wave just can't be hit again,
						# 711.1). All slots select rather than target, so every wave
						# allows an Untargetable target (706 exception — see the untargetable
						# keyword entry in docs/reference/effects.md).
						var ms_amount := int(parts[1]) if parts.size() > 1 else 0
						var ms_ps := state.players.get(action.source_player) as PlayerState
						var ms_hero_id: String = ms_ps.hero_instance_id if ms_ps else ""
						var ms_targets := _chain_lightning_targets(action)
						if ms_hero_id != "" and ms_amount > 0:
							var ms_packets: Array = []
							for ms_target_id in ms_targets:
								if not _is_legal_target(state, ms_target_id, db, false, action.source_player):
									continue
								ms_packets.append({"source": ms_hero_id,
									"target": ms_target_id, "amount": ms_amount,
									"from_ability": true})
							events.append_array(defer_packets(state, db, ms_packets))
					"cleave_weapon_atk":
						# Cleave: "Your hero deals X melee damage to each of up to
						# two target allies, where X is 1 plus the ATK of one of
						# your Melee weapons." X is read LIVE at resolution
						# (709.2b) via best_melee_weapon_atk, same as Mortal
						# Strike — a weapon destroyed in the response window
						# shrinks or zeroes X, and with none at all the spell
						# still deals its flat part. Each target resolves
						# independently in announced order with its own 706/
						# 709.2a re-check and its own destroy/game-over check
						# (711.1) — a target killed by the first wave just can't
						# be hit by the second.
						var cl_dmg_type := parts[2].to_lower().strip_edges() \
							if parts.size() > 2 else "melee"
						var cl_amount := (int(parts[1]) if parts.size() > 1 else 0) \
							+ best_melee_weapon_atk(state, action.source_player, db)
						var cl_ps := state.players.get(action.source_player) as PlayerState
						var cl_hero_id: String = cl_ps.hero_instance_id if cl_ps else ""
						if cl_hero_id != "" and cl_amount > 0:
							var cl_packets: Array = []
							for cl_target_id in _chain_lightning_targets(action):
								if not _is_legal_target(state, cl_target_id, db, false, action.source_player) \
										or not _is_ally(state, cl_target_id):
									continue
								cl_packets.append({"source": cl_hero_id,
									"target": cl_target_id, "amount": cl_amount,
									"dmg_type": cl_dmg_type, "from_ability": true})
							events.append_array(defer_packets(state, db, cl_packets))
					"two_target_damage_if_weapon":
						# Jackknife: first target always takes the hit; the second
						# only if the caster has a weapon of the named subtype NOW
						# (709.2c — read at resolution). Each target re-checked
						# on its own (706 / 4217).
						var jk_amount := int(parts[1]) if parts.size() > 1 else 0
						var jk_type := parts[2].to_lower().strip_edges() \
							if parts.size() > 2 else "melee"
						var jk_sub := parts[3].strip_edges() if parts.size() > 3 else ""
						var jk_ps := state.players.get(action.source_player) as PlayerState
						var jk_hero: String = jk_ps.hero_instance_id if jk_ps else ""
						if jk_hero != "" and jk_amount > 0:
							var jk_targets := _chain_lightning_targets(action)
							var jk_packets: Array = []
							for jk_i in jk_targets.size():
								if jk_i == 1 and not controls_weapon_subtype(
										state, action.source_player, db, jk_sub):
									break
								var jk_t: String = jk_targets[jk_i]
								if not _is_hero_or_ally(state, jk_t, db) \
										or not _is_legal_target(state, jk_t, db, false, action.source_player):
									continue
								jk_packets.append({"source": jk_hero, "target": jk_t,
									"amount": jk_amount, "dmg_type": jk_type,
									"from_ability": true})
							events.append_array(defer_packets(state, db, jk_packets))
					"interrupt_ability":
						# "Interrupt target ability card." (Counterspell, rule
						# 711; Escape Artist's mode adds "…that's targeting your
						# hero", carried as the `targets_your_hero` rider.)
						# Re-checked at resolution like every other target (706 /
						# glossary 4217): the link may have been interrupted by
						# something else — or, where the rider applies, retargeted
						# off our hero — in which case this fizzles. Costs the
						# interrupted link paid are NOT refunded (711.2).
						if _is_interrupt_target(state, db, action.source_player,
								target_id, card_id,
								interrupt_requires_hero_target(entry.strip_edges())):
							events.append_array(_interrupt_link(state, target_id,
									card_id, db))
						else:
							events.append(GameEvent.make("action_fizzled", {
								"card_id": card_id, "reason": "interrupt_target_gone",
							}))
					"remove_attackers":
						# "If your hero is defending, remove all attackers from combat."
						# (Blink). Condition token (parts[1]) picks WHO must be
						# defending: "hero_defending" = the caster's hero is the
						# current defender (602.3 — defending exists only after the
						# protect point, so the defend window must be open; during
						# the attack window the hero is merely a PROPOSED defender
						# and the clause is a no-op). Rule 602.4: removing the
						# attacker doesn't end the combat step immediately — the
						# window plays out, and the conclusion's 603.1b check then
						# deals no damage. The attacker stays exhausted (it
						# exhausted when the attack was proposed). Our combats are
						# 1-on-1, so "all attackers" = the single attacker.
						var ra_cond := parts[1].strip_edges() if parts.size() > 1 else "hero_defending"
						var ra_ps := state.players.get(action.source_player) as PlayerState
						var ra_hero: String = ra_ps.hero_instance_id if ra_ps else ""
						if ra_cond == "hero_defending" \
								and state.combat_defend_window \
								and state.combat_attacker != "" \
								and state.combat_defender == ra_hero:
							var removed := state.combat_attacker
							state.combat_attacker = ""
							events.append(GameEvent.attacker_removed_from_combat(
								removed, card_id))
					"each_opponent_bounce_allies":
						# Psychic Scream: "Each opponent puts three allies from
						# his party into their owners' hands." Non-targeted, and
						# the PICKS belong to each opponent — see
						# _open_scream_bounce. With no opposing ally anywhere it
						# legally resolves into nothing.
						events.append_array(_open_scream_bounce(
								state, action.source_player, card_id,
								int(parts[1]) if parts.size() > 1 else 1))
					"exhaust_all_opposing":
						# "Exhaust all opposing heroes and allies." (War Stomp).
						# Non-targeted mass exhaust — hits Untargetable characters
						# (706 restricts targets of links only) and needs no
						# announce. exhaust_card no-ops on already-exhausted cards.
						# Played in response to an opposing combat proposal on the
						# chain, exhausting the attacker fizzles the proposal via
						# the 601.3 recheck — same interrupt as Exhaustion/Bash,
						# but board-wide. The `requires_hero_race` segment on the
						# same card is deck legality only (100.2b, DeckManager).
						var ws_opp := _other_player(state, action.source_player)
						var ws_opp_ps := state.players.get(ws_opp) as PlayerState
						if ws_opp_ps and ws_opp_ps.hero_instance_id != "":
							events.append_array(GameLogic.exhaust_card(
								state, ws_opp_ps.hero_instance_id))
						for ws_ally in state.cards_in_zone(ws_opp + "_ally_row"):
							events.append_array(GameLogic.exhaust_card(
								state, ws_ally.instance_id))
					"rapid_fire_ready_on_strike":
						# Rapid Fire: "Whenever you strike with a Ranged weapon this
						# turn, you may pay (1). If you do, ready that weapon and your
						# hero." A player-wide, this-turn grant (not an attachment like
						# Windfury Weapon), so it is tracked on PlayerState and cleared
						# at the start of every turn. Deliberately NOT once per turn —
						# "whenever" is the whole point of the card, so the strike-ready
						# point skips Windfury's once-per-turn gate on this path.
						# Forward-looking only: strikes already made this turn are past.
						var rf_cost := int(parts[1]) if parts.size() > 1 else 0
						var rf_ps := state.players.get(action.source_player) as PlayerState
						if rf_ps:
							# Cheapest grant wins if somehow granted twice.
							if rf_ps.rapid_fire_ready_cost < 0 \
									or rf_cost < rf_ps.rapid_fire_ready_cost:
								rf_ps.rapid_fire_ready_cost = rf_cost
							events.append(GameEvent.rapid_fire_gained(
								action.source_player, rf_cost))
					"next_card_cost_mod":
						# Nature's Swiftness: "You pay (5) less to play your next
						# card this turn." Recipe `next_card_cost_mod:-5`. A
						# one-shot, player-wide, this-turn grant (like Rapid Fire's
						# and Cold Blood's), so it lives on PlayerState and is
						# cleared at the start of every turn. It is read live inside
						# GameState.get_play_cost — the choke point every cost path
						# uses — and consumed by the next card that reaches the
						# chain (412.2, see submit_action). Forward-looking: cards
						# already played this turn are past. The BEST (largest)
						# discount wins if somehow granted twice; they don't stack,
						# since each grant is about "your next card".
						# "Restoration Hero Required" is the Talent-spec restriction
						# the deck authorizer enforces via rule 100.2c, not a gate
						# here.
						var ncd_amt := int(parts[1]) if parts.size() > 1 else 0
						var ncd_ps3 := state.players.get(action.source_player) as PlayerState
						if ncd_ps3 and ncd_amt != 0:
							if ncd_amt < ncd_ps3.next_card_cost_mod:
								ncd_ps3.next_card_cost_mod = ncd_amt
								# This grant names "your next CARD", so it carries
								# no type filter and clears any (Magiskull Cuffs')
								# narrower one it just outbid.
								ncd_ps3.next_card_cost_mod_type = ""
							events.append(GameEvent.next_card_discount_gained(
								action.source_player, ncd_amt))
					"weapon_atk_this_turn":
						# Heroic Strike: "Your weapons have +3 ATK this turn."
						# Elendril's grant untyped — Melee and Ranged alike (the
						# card says "weapons", not "Ranged weapons"). Player-wide,
						# this-turn, so it lives on PlayerState
						# (weapon_atk_bonus_this_turn), applied live in
						# GameState.get_atk and cleared at the start of every turn.
						# Nothing is announced, so it can never fizzle.
						var wa_amount := int(parts[1]) if parts.size() > 1 else 0
						var wa_ps := state.players.get(action.source_player) as PlayerState
						if wa_ps and wa_amount != 0:
							wa_ps.weapon_atk_bonus_this_turn += wa_amount
							events.append(GameEvent.ranged_weapon_bonus_gained(
								action.source_player, wa_amount))
					"hero_damage_destroys_ally_this_turn":
						# Cold Blood: "When your hero deals damage to an ally this
						# turn, destroy that ally." A player-wide, this-turn grant
						# (like Rapid Fire's), so it is tracked on PlayerState and
						# cleared at the start of every turn. ANY damage counts, not
						# just combat — so rather than a new hook per damage source
						# it is evaluated off the turn event log (see
						# game_logic/turn_state_flags.md), which every damage source
						# already feeds by construction. Storing the log index makes
						# the trigger forward-looking, as printed: an ally the hero
						# damaged EARLIER this turn is not retroactively doomed.
						var cb_ps := state.players.get(action.source_player) as PlayerState
						if cb_ps:
							# Earliest grant wins if somehow granted twice this turn.
							if cb_ps.cold_blood_from_index < 0:
								cb_ps.cold_blood_from_index = state.turn_events.size()
							events.append(GameEvent.make("cold_blood_gained",
								{"player_id": action.source_player, "source_id": card_id}))
					"no_draws_this_turn":
						# Brain Freeze: "Players can't draw cards this turn."
						# Board-wide and SYMMETRIC — the printed text says
						# "players", plural, with no controller clause, so the
						# lock covers its own caster too. Nothing is announced
						# (no target, no choice), so 706 Untargetable is
						# irrelevant and it can never fizzle.
						#
						# The lock lives on GameState and is enforced at the ONE
						# draw primitive (GameLogic.draw_one), so it covers the
						# draw step, every draw effect shipped, and every future
						# one by construction. Per rule 415.9f it is a lock on
						# DRAWING alone: an event that puts a card into a hand
						# from a deck is a draw only if it says "drawn", so a
						# graveyard fetch (Call the Spirit), a reveal-pick
						# (Eagle Eye) and a "look at" (Track Humanoids) all
						# still work.
						#
						# A prohibition means the draw event never happens, so a
						# locked player with an empty deck is NOT decked — see
						# GameLogic.draw_one and data/rules_deviations.md.
						#
						# "This turn" is free: the flag is cleared at every turn
						# start with the turn event log. Instant speed is the
						# card — it is flashed in on top of a draw link already
						# on the chain, which resolves into nothing while its
						# controller has already paid for it.
						state.draws_locked_this_turn = true
						events.append(GameEvent.draws_locked(action.source_player))
					"ready_hero_and_melee_weapon":
						# Totemic Call, Air mode: "ready your hero and one of
						# your Melee weapons." Galway Steamwhistle's power with
						# the weapon pool narrowed to Melee. Both halves are
						# CHOICES, not targets — nothing is announced, so 706 is
						# irrelevant — and WHICH weapon belongs to RESOLUTION
						# (709.2b: 707.1 locks in only X, modes and targets).
						# The hero readies unconditionally (a no-op if already
						# ready); the weapon half opens a choice point only on a
						# real decision (two or more), readies a lone candidate
						# outright, and opens nothing with none.
						var rw_hero := state.get_hero(action.source_player)
						if rw_hero:
							events.append_array(GameLogic.ready_card(
								state, rw_hero.instance_id))
						events.append_array(_open_weapon_ready_choice(
							state, action.source_player, card_id, db, true))
					"party_allies_atk_this_turn":
						# Totemic Call, Earth mode: "allies in your party have
						# +1 ATK this turn." Rayder's player-side grant with the
						# "while attacking" condition dropped — so it counts
						# while defending, protecting and retaliating too.
						# Tracked per-PLAYER rather than as a Buff on each ally
						# (Rayder's convention), which is what makes it cover
						# allies that enter play later this turn; cleared by the
						# end-of-turn sweep, so "this turn" is free and correct
						# even when cast on the opponent's turn.
						var pa_amount := int(parts[1]) if parts.size() > 1 else 1
						var pa_ps := state.players.get(action.source_player) as PlayerState
						if pa_ps:
							pa_ps.party_atk_buffs_this_turn.append({
								"amount": pa_amount, "alignment": "",
								"while_attacking": false,
							})
							events.append(GameEvent.party_atk_buff_added(
								action.source_player, pa_amount, ""))
					"draw":
						# "Draw a card." (Arcane Shot) — unconditional, no target needed.
						# Dark Pact's `draw:x_from_sacrifice`: X is the printed cost of
						# the Pet destroyed to pay the cost (announced as
						# `sacrifice_id`, paid at chain entry — see submit_action).
						var draw_n := 1
						if parts.size() > 1 and parts[1].strip_edges() == "x_from_sacrifice":
							draw_n = _sacrifice_pet_draw_amount(state,
								action.params.get("sacrifice_id", ""), db)
						elif parts.size() > 1:
							draw_n = int(parts[1])
						for _i in draw_n:
							events.append_array(_draw_one(state, action.source_player, db))
					"reveal_pick":
						# Eagle Eye: "Look at the top four cards of your deck. Put
						# one into your hand and the rest on the bottom of your
						# deck." The quest-reward reveal-pick machinery reached from
						# a HAND card — same segment grammar, same flags, same
						# _reveal_pick helper, so the browser UI and the AI's pick
						# quality come along unchanged. Looking at the deck is not a
						# draw (410.6b), so an empty deck is a harmless no-op rather
						# than a loss. The pending choice hard-blocks can_submit /
						# pass_priority until it is answered, exactly as on a quest.
						var rp_type := parts[1].strip_edges() if parts.size() > 1 else "Any"
						var rp_n := int(parts[2]) if parts.size() > 2 else 1
						var rp_chooser := action.source_player
						var rp_to_top := false
						var rp_private := false
						for rp_i in range(3, parts.size()):
							match parts[rp_i].strip_edges():
								"opponent":
									rp_chooser = _other_player(state, action.source_player)
								"to_top":
									rp_to_top = true
								"private":
									rp_private = true
						events.append_array(_reveal_pick(state, action.source_player,
								rp_type, rp_n, db, rp_chooser, rp_to_top, rp_private))
					"graveyard_to_hand":
						# Call the Spirit: "Put target ally card from your graveyard
						# into your hand." Ancestral Spirit's announce-a-graveyard-
						# card shape with the destination changed — the single target
						# was announced at play time and is re-checked here (706-style:
						# still an ally card in the caster's graveyard), so a target
						# exiled in response (Cannibalize, Ophelia) fizzles the fetch.
						# Nothing enters play, so there is no controller change and no
						# enter-play trigger.
						# Cold Snap fetches SEVERAL ("up to X … with different
						# names"), announced as `target_ids`; the count and the
						# distinct-name constraint were both settled at
						# announcement, so all that is left here is the per-card
						# re-check — one card exiled in response drops out on its
						# own without fizzling the rest.
						var gh_req := get_graveyard_search_requirement(def)
						var gh_cands := get_graveyard_search_candidates(
								state, action.source_player, gh_req, db)
						var gh_picks: Array = action.params.get("target_ids", []) \
								if graveyard_pick_is_multi(gh_req) else [target_id]
						for gh_id in gh_picks:
							if not (gh_id in gh_cands):
								continue
							events.append_array(GameLogic.move_card(
									state, gh_id, action.source_player + "_hand"))
							events.append(GameEvent.card_returned_from_graveyard(
									gh_id, action.source_player))
					"deck_to_hand":
						# Premeditation: "Search your deck for up to two Combo
						# cards, reveal them, and put them into your hand." The
						# Missing Diplomat's quest-reward deck search reached from
						# a HAND card instead — same announce-then-re-check shape
						# as the graveyard fetch above, on the deck rather than a
						# graveyard, and the same shuffle afterwards (413.2). "Up
						# to two" includes zero, so an empty search is legal
						# (413.3) and the card never darks for want of a find.
						# "Your deck" is the LINK's controller, pinned at
						# announcement — never re-read off a source that may have
						# changed hands mid-chain (401.3).
						events.append_array(_deck_to_hand(state, action.source_player,
								action.params.get("target_ids", [])))
					"graveyard_to_play":
						# Ancestral Spirit: "Put target ally card from your graveyard
						# into play if its cost <= the number of resources you have.
						# That ally enters play with damage equal to its health − 1."
						# The single target was announced at play time. Re-check at
						# resolution (rule 706-style): it must still be an ally card in
						# the caster's graveyard whose cost is within the (current)
						# resource cap, else the reanimation fizzles (711.1). Optional
						# 7th recipe field = damage-on-enter mode.
						var rz_req := get_graveyard_search_requirement(def)
						var rz_cands := get_graveyard_search_candidates(
								state, action.source_player, rz_req, db)
						if target_id in rz_cands:
							var rz_card := state.get_card(target_id)
							if rz_card:
								rz_card.controller = action.source_player
								events.append_array(
										_bring_ally_into_play(state, target_id, db))
								# "…enters play with damage on it equal to its health
								# −1." A starting condition, not dealt damage — set
								# directly (no source, no prevention, and health−1
								# never destroys it). Read max HP AFTER it's in play so
								# any live auras/buffs are included.
								if rz_req.get("damage_mode", "") == "health_minus_1" \
										and state.is_in_play(target_id):
									var rz_hp := state.get_max_hp(target_id, db)
									rz_card.damage_taken = max(rz_hp - 1, 0)
									events.append(GameEvent.make(
										"card_entered_with_damage", {
											"card_id": target_id,
											"damage": rz_card.damage_taken,
										}))
					"graveyard_to_rfg":
						# Cannibalize: "Remove any number of ally cards in
						# graveyards from the game. Your hero heals 2 damage from
						# itself for each card removed." The cards were announced
						# with the play as `target_ids`; each is re-checked here
						# (706-style) and skipped if it already left its graveyard,
						# so the heal scales with what was ACTUALLY removed — the
						# "for each card removed" rider, not the announced count.
						var gr_removed := 0
						for gr_id in action.params.get("target_ids", []):
							var gr_card := state.get_card(gr_id)
							if not gr_card:
								continue
							var gr_zone := state.zones.get(gr_card.zone_id) as Zone
							if not gr_zone or gr_zone.zone_type != "graveyard":
								continue
							events.append_array(GameLogic.move_card(
									state, gr_id, gr_card.owner + "_rfg"))
							events.append(GameEvent.card_removed_from_game(
									gr_id, action.source_player))
							gr_removed += 1
						var gr_heal := rfg_heal_per_card(def)
						if gr_removed > 0 and gr_heal > 0:
							var gr_ps := state.players.get(action.source_player) as PlayerState
							var gr_hero: String = gr_ps.hero_instance_id if gr_ps else ""
							if gr_hero != "":
								# "Your hero heals 2 ... for each card removed" — the
								# hero is the healer (hero_heal_bonus).
								events.append_array(GameLogic.heal(state, gr_hero,
										gr_heal * gr_removed, db, gr_hero))
					"deal_damage_aoe_opponent":
						# "Your hero deals N <type> damage to each opposing hero and
						# ally." (Flamestrike) — no target needed, hits every
						# character the opponent controls. Optional 4th field is a
						# `+`-joined restriction rider (Frostbolt's grammar) applied
						# per-packet via `_apply_damage_riders`, so it only lands on
						# a character actually dealt damage (Frost Nova: "A character
						# dealt damage this way can't attack this turn").
						var aoe_amount := int(parts[1]) if parts.size() > 1 else 0
						var ps2 := state.players.get(action.source_player) as PlayerState
						var hero_id2: String = ps2.hero_instance_id if ps2 else ""
						var opp2 := _other_player(state, action.source_player)
						var opp_targets: Array[String] = []
						var opp_ps2 := state.players.get(opp2) as PlayerState
						if opp_ps2 and opp_ps2.hero_instance_id != "":
							opp_targets.append(opp_ps2.hero_instance_id)
						for opp_ally in state.cards_in_zone(opp2 + "_ally_row"):
							opp_targets.append(opp_ally.instance_id)
						if hero_id2 != "" and aoe_amount > 0:
							var aoe_riders := parts[3].strip_edges() if parts.size() > 3 else ""
							var aoe_packets: Array = []
							for t_id in opp_targets:
								aoe_packets.append({"source": hero_id2,
									"target": t_id, "amount": aoe_amount,
									"dmg_type": parts[2].to_lower().strip_edges() if parts.size() > 2 else "",
									"from_ability": true, "riders": aoe_riders})
							events.append_array(defer_packets(state, db, aoe_packets))
	# Move used instant to its owner's graveyard (card is currently in chain zone)
	# — unless the card exiles ITSELF as part of its own text (Cold Snap: "Remove
	# Cold Snap from the game"), in which case it goes to its OWNER's RFG zone
	# (415.7a) instead and no later copy can ever fetch it back.
	var card2 := state.get_card(card_id)
	if card2:
		var self_def := db.get_def(card2.card_def_id) as CardDef if db else null
		if self_def and ability_rfg_self_on_resolve(self_def):
			events.append_array(GameLogic.move_card(state, card_id, card2.owner + "_rfg"))
			events.append(GameEvent.card_removed_from_game(card_id, action.source_player))
		else:
			events.append_array(GameLogic.move_card(state, card_id, card2.owner + "_graveyard"))
	# NOTE: the Form break for playing a non-Feral ability is NOT here — it fires
	# at ANNOUNCEMENT (submit_action), which is when a card is played (412.1a).
	return events


static func _resolve_place_resource(state: GameState,
		action: PendingAction, db = null) -> Array[GameEvent]:
	var card_id: String = action.params.get("card_id", "")
	var face_up: bool   = action.params.get("face_up", false)
	var card := state.get_card(card_id)
	if not card:
		return [GameEvent.make("action_fizzled", {
			"action_type": "place_resource", "reason": "card_not_found",
		})]
	var events: Array[GameEvent] = []
	card.face_down = not face_up
	events.append_array(GameLogic.move_card(state, card_id, card.controller + "_resource_row"))
	events.append(GameEvent.make("resource_placed", {
		"card_id": card_id, "player": card.controller, "face_up": face_up,
	}))
	# Rule 710.1b: "Lazy Peons enters play exhausted" — set during entry, so the
	# card never counts as an available resource on the turn it is placed.
	# FACE-UP ONLY (rule 202.2): a face-down resource has no characteristics at
	# all — no name, no text box — so its printed "enters play exhausted" clause
	# simply isn't there to apply. Placed face down, Lazy Peons is an ordinary
	# ready resource (and can't be completed, having no text either).
	if db and face_up:
		var res_def := db.get_def(card.card_def_id) as CardDef
		if res_def and enters_play_exhausted(res_def):
			events.append_array(GameLogic.exhaust_card(state, card_id))
	return events


# Exhaust resources to pay a card's play cost (rule 412.2).
# Auto-selects ready resources; face-up/face-down both valid.
# x = announced X for X-cost cards (0 otherwise).
# Resources in the order costs consume them, each group keeping row order:
#   1. face-up quests whose completion DESTROYS them (Into the Maw of Madness)
#   2. face-down cards
#   3. every other face-up card (ordinary quests)
#   4. face-up quests whose completion cost IS exhausting them (Lazy Peons)
# Any ready resource is worth exactly (1), so for a plain resource which one a
# cost exhausts is game-irrelevant — groups 2 and 3 are ordered for the
# renderer's resource stacking (identical face-down cards render as one pile per
# ready/exhausted pose; draining the face-down pile first keeps the zone at two
# big piles instead of fragmenting it), and spending anonymous resources before
# named quests is the natural order anyway.
#
# Groups 1 and 4 are NOT cosmetic: the player never picks which resource pays, so
# the order is the only thing standing between an automatic cost and a quest it
# would silently ruin. A quest that destroys itself on completion is best spent
# already (its exhaust is free); a quest completed BY exhausting it must survive
# every other payment or its text is gone.
static func _resource_pay_order(state: GameState, player_id: String,
		db = null) -> Array:
	var first: Array = []   # face-up quests that WANT to be spent (Maw of Madness)
	var down:  Array = []
	var up:    Array = []
	var last:  Array = []   # face-up quests whose completion cost IS their exhaust
	for res_card in state.cards_in_zone(player_id + "_resource_row"):
		if res_card.face_down:
			down.append(res_card)
			continue
		var def := db.get_def(res_card.card_def_id) as CardDef if db else null
		if def and quest_cost_exhausts_self(def):
			# Lazy Peons: exhausting it IS the completion cost, so an automatic
			# cost that spends it silently destroys the card's whole text. It
			# goes dead last — the player only loses the quest when there is
			# literally nothing else left to pay with.
			last.append(res_card)
		elif def and quest_cost_destroys_self(def):
			# Into the Maw of Madness: completing it DESTROYS it, so it is the
			# one resource the player is happiest to have already spent. Paying
			# with it first means completing the quest costs a resource that was
			# exhausted anyway, instead of a fresh one.
			first.append(res_card)
		else:
			up.append(res_card)
	return first + down + up + last


# Refunds (retract_last) ready in the exact reverse — face-up first — so a
# pay-then-retract round trip is a no-op on which cards ended up exhausted.
static func _resource_refund_order(state: GameState, player_id: String,
		db = null) -> Array:
	var order := _resource_pay_order(state, player_id, db)
	order.reverse()
	return order


static func _pay_cost(state: GameState, card_id: String,
		player_id: String, db, x: int = 0) -> Array[GameEvent]:
	if not db:
		return []
	var cost: int = state.get_play_cost(card_id, db, x)
	if cost <= 0:
		return []
	var events: Array[GameEvent] = []
	for res_card in _resource_pay_order(state, player_id, db):
		if cost <= 0:
			break
		if not res_card.is_exhausted:
			events.append_array(GameLogic.exhaust_card(state, res_card.instance_id))
			cost -= 1
	return events


# Pay an arbitrary resource cost (used for activated powers whose cost isn't the card's play cost).
static func _pay_resource_cost(state: GameState, player_id: String,
		amount: int, db = null) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var remaining := amount
	for res_card in _resource_pay_order(state, player_id, db):
		if remaining <= 0:
			break
		if not res_card.is_exhausted:
			events.append_array(GameLogic.exhaust_card(state, res_card.instance_id))
			remaining -= 1
	return events


# Parse the first "activated_power" segment from a CardDef's effects string.
# Returns {} if none found.
# ── Dramla Lifebender: unpayable destroy costs (403.1) ────────────────────────
# Collects the allies an announcement would destroy AS A COST and asks whether
# any of them would be removed from the game instead. For a no-target
# highlight probe (no sacrifice named yet) the cost is unpayable when EVERY
# candidate ally in the player's party would be replaced.
static func _destroy_cost_replaced(state: GameState, action: PendingAction, db) -> bool:
	if not db:
		return false
	var named: Array = []
	var needs_party_sacrifice := false
	var pid := action.source_player
	match action.action_type:
		"play_ally", "play_instant", "play_ability", "play_equipment":
			var c := state.get_card(action.params.get("card_id", ""))
			var d := db.get_def(c.card_def_id) as CardDef if c else null
			if d and (play_cost_sacrifices_ally(d) or play_cost_sacrifices_pet(d)):
				needs_party_sacrifice = true
				named.append(action.params.get("sacrifice_id", ""))
		"use_ally_power":
			var src_id: String = action.params.get("card_id", "")
			var pdef := action_power_def(state, action.params, db) if src_id != "" else null
			var ap := _ally_activated_power(pdef) if pdef else {}
			var ec: String = ap.get("extra_cost", "")
			if power_has_extra_cost(ec, "sacrifice_self") 					or power_has_extra_cost(ec, "activate_sacrifice_self"):
				named.append(src_id)
			if power_has_extra_cost(ec, "sacrifice_ally"):
				needs_party_sacrifice = true
				if power_sacrifice_is_separate(ap):
					named.append(action.params.get("sacrifice_id", ""))
				else:
					named.append(action.params.get("target_id", ""))
		"activate_power":
			var h := state.get_card(action.params.get("hero_id", ""))
			var hd := db.get_def(h.card_def_id) as CardDef if h else null
			if hd and _power_effect_is(hd, "radak_pet_sacrifice"):
				needs_party_sacrifice = true
				named.append(action.params.get("pet_id", ""))
	for id in named:
		if str(id) != "" and state.graveyard_move_replaced(str(id), db):
			return true
	if needs_party_sacrifice and named.all(func(i): return str(i) == ""):
		var party := state.cards_in_zone(pid + "_ally_row")
		if party.is_empty():
			return false   # the card's own gate already refuses an empty party
		for a in party:
			if not state.graveyard_move_replaced(a.instance_id, db):
				return false
		return true
	return false


static func _ally_activated_power(def: CardDef) -> Dictionary:
	for segment in def.effects.split("|"):
		var parts := segment.split(":")
		if parts[0] == "activated_power":
			# extra_cost may itself carry a colon-separated amount (e.g.
			# "put_damage_self:1"), so rejoin everything past field 6.
			var extra_parts := parts.slice(6) if parts.size() > 6 else PackedStringArray()
			# "Chipper" Ironbane: the printed cost is X, announced with the power
			# as x_value (like Aimed Shot's X-cost play). resource_cost stays 0 —
			# call power_resource_cost(ap, x_value) rather than reading the field
			# directly, so every pay/refund/afford site agrees on the real price.
			var cost_is_x: bool = parts.size() > 1 and parts[1].strip_edges() == "X"
			return {
				"cost_x":        cost_is_x,
				"resource_cost": 0 if cost_is_x else (int(parts[1]) if parts.size() > 1 else 0),
				"effect":        parts[2] if parts.size() > 2 else "",
				"amount":        int(parts[3]) if parts.size() > 3 else 0,
				# Mezzik Darkspark's AMOUNT is not a number but the token
				# `sac_atk` — "X is the ATK of the destroyed ally", read at
				# resolution from the ally the sacrifice_ally cost eats. Kept as
				# the raw field so `amount` stays an int for every other power
				# (int("sac_atk") is 0, which is also the correct fallback if the
				# sacrifice no-opped).
				"amount_raw":    parts[3] if parts.size() > 3 else "",
				"dmg_type":      parts[4] if parts.size() > 4 else "",
				"targets":       parts[5] if parts.size() > 5 else "",
				"extra_cost":    ":".join(extra_parts) if extra_parts.size() > 0 else "",
			}
	return {}


# Field Repair Bot 74A: "Friendly heroes have '1, [Activate] -> Put an
# equipment card from your graveyard into your hand.'" — a static grant of an
# ENTIRE activated power to the controller's hero, not to the granting card
# itself. Rather than a separate copy of the ally-power machinery, the granted
# power's recipe rides an ordinary `activated_power` segment on the granting
# card, marked with the `hero_grants_only` extra-cost token so the card itself
# can never activate it directly (the [Activate] tap belongs to the HERO).
#
# The def a source card's activated power should be read off: its own
# effective def when it carries a real (non-granted) power, or — for a hero
# with none of its own — whichever friendly in-play card grants it one. Read
# live off the board, so the grant starts the moment the source lands and
# lifts the instant it leaves, with nothing stored on the hero itself. Returns
# null when card_id has no activatable power at all (including a
# `hero_grants_only` card asked about on its own behalf — Field Repair Bot
# itself is never directly activatable).
static func power_source_def(state: GameState, card_id: String, db) -> CardDef:
	var def := state.effective_def(card_id, db)
	if not def:
		return null
	var ap := _ally_activated_power(def)
	var grants_only := power_has_extra_cost(ap.get("extra_cost", ""), "hero_grants_only")
	if not ap.is_empty() and not grants_only:
		return def
	var card := state.get_card(card_id)
	if card:
		var ps := state.players.get(card.controller) as PlayerState
		if ps and ps.hero_instance_id == card_id:
			for zone_suffix in ["_hero_row", "_ally_row"]:
				for other in state.cards_in_zone(card.controller + zone_suffix):
					if other.instance_id == card_id:
						continue
					var g_def := state.effective_def(other.instance_id, db)
					if not g_def:
						continue
					var g_ap := _ally_activated_power(g_def)
					if not g_ap.is_empty() and power_has_extra_cost(
							g_ap.get("extra_cost", ""), "hero_grants_only"):
						return g_def
			return def   # hero's own (powerless) def — the ordinary "no power" case
	return null if grants_only else def


# Blessing of Wisdom: "Attached character has '[Activate] -> Draw a card.'" —
# an attachment granting its HOST an entire activated power. The power's recipe
# rides an ordinary `activated_power` segment on the attachment, marked with the
# `attached_grants_only` token (the Blessing itself, sitting in the shared
# `attached` zone, is never a source). Unlike Field Repair Bot's hero grant the
# host may ALSO have a printed power of its own, so the granted one is never
# inferred: the action names it with `granted_by` = the attachment's id, and the
# UI offers it as its own "Activate <name>" entry. Every cost is the HOST's —
# the [Activate] tap exhausts the host, and an ally host is summoning-sickness
# gated — because the power is the host's.
static func attachment_grants_power_to(state: GameState, grant_id: String,
		host_id: String, db) -> bool:
	var g := state.get_card(grant_id)
	if g == null or g.attached_to != host_id or g.zone_id != "attached":
		return false
	var g_def := state.effective_def(grant_id, db)
	if g_def == null:
		return false
	var ap := _ally_activated_power(g_def)
	return not ap.is_empty() and power_has_extra_cost(ap.get("extra_cost", ""),
		"attached_grants_only")


# Every attachment currently granting host_id a power (Blessing of Wisdom),
# in attachment order. Copies each give their own, separately usable, power —
# though sharing the host's one [Activate] tap, only one can be used per ready.
static func granted_power_sources(state: GameState, host_id: String, db) -> Array[String]:
	var out: Array[String] = []
	var host := state.get_card(host_id)
	if host == null:
		return out
	for gid in host.attachments:
		if attachment_grants_power_to(state, gid, host_id, db):
			out.append(gid)
	return out


# The def a use_ally_power action's power is read off: the attachment named by
# `granted_by` when there is one, else the source's own (power_source_def).
# The attachment is read by its PRINTED def and wherever it now is — per 707.3
# the link resolves even if the Blessing left play in the response window; its
# legality at announcement is _can_use_ally_power's job.
static func action_power_def(state: GameState, params: Dictionary, db) -> CardDef:
	var gid: String = str(params.get("granted_by", ""))
	if gid == "":
		return power_source_def(state, params.get("card_id", ""), db)
	var g := state.get_card(gid)
	if g == null or db == null:
		return null
	return db.get_def(g.card_def_id) as CardDef


# The resource cost an activated power actually charges. Fixed for every power
# printed so far; for an X-cost power ("Chipper" Ironbane) it's the x_value
# announced with the action. The ONE place the two cases are reconciled — pay
# (submit_action), refund (retract_last), affordability (_can_use_ally_power)
# and the UI's enable/highlight probes all go through it.
static func power_resource_cost(ap: Dictionary, x_value: int) -> int:
	if bool(ap.get("cost_x", false)):
		return max(x_value, 0)
	return int(ap.get("resource_cost", 0))


# TRUE when a power's X is the player's to choose freely (Seva Shadowdancer),
# as opposed to derived from the announced target's printed cost ("Chipper"
# Ironbane, Staff of Dominance — see power_cost_matches_target). The two are
# told apart by the AMOUNT field: a free X is the power's PAYLOAD as well as
# its price, so it is written there as the literal `X`.
static func power_x_is_free(ap: Dictionary) -> bool:
	return bool(ap.get("cost_x", false)) \
		and str(ap.get("amount_raw", "")).strip_edges() == "X"


# Seva Shadowdancer: "(X), [Activate] -> [she] heals X damage from target hero
# or ally." The activated-power grammar is fixed-position, so the AMOUNT field
# carries the literal token `X` (the `enters_with_counters:fury:X` convention)
# and the real amount is the x_value announced with the action. `amount` stays
# an int for every other power — int("X") is 0, which is also the correct
# fallback — so this is the ONE place the two cases are reconciled, exactly as
# power_resource_cost is for the price.
#
# Unlike "Chipper" Ironbane's and Staff of Dominance's X, Seva's is a FREE
# choice bounded only by what her controller can pay, so power_cost_matches_
# target deliberately never applies to her (it is gated on the `ally` and
# `ability_or_equipment` target kinds; hers is `hero_or_ally`).
static func power_heal_amount(ap: Dictionary, x_value: int) -> int:
	if str(ap.get("amount_raw", "")).strip_edges() == "X":
		return max(x_value, 0)
	return int(ap.get("amount", 0))


# "Chipper" Ironbane: "(X), Destroy [this] -> Destroy target ability or
# equipment with cost X." X is not a free choice — any legal announce has
# X == the target's PRINTED cost (never a modified one: an in-play card was
# paid for long ago, exactly as with Trophy Kill's cost band). So the power is
# really "pick a target you can afford, pay its cost", and the UI derives X
# from the target instead of asking for it.
static func power_cost_matches_target(ap: Dictionary, state: GameState,
		target_id: String, x_value: int, db) -> bool:
	if not bool(ap.get("cost_x", false)):
		return true
	var card := state.get_card(target_id)
	if not card or db == null:
		return false
	var t_def := db.get_def(card.card_def_id) as CardDef
	return t_def != null and x_value == printed_cost(t_def)


# ── Mind Control (azeroth_81) — `attach_cost_matches_target` ─────────────────
# "Attach to target ally with cost X." The X-cost hand-card twin of "Chipper"
# Ironbane's and Staff of Dominance's rule (power_cost_matches_target): X is not
# a free choice, so any legal announcement has X == the TARGET's printed cost,
# and the interface derives X from the click rather than opening the X dialog.
#
# The cost measured is the target's PRINTED cost (`printed_cost` — `cost_base`
# for a hypothetical X-cost ally), never `get_play_cost`: an in-play ally was
# paid for long ago and cost modifiers apply to cards being PLAYED. Trophy
# Kill's cost band reads it the same way.
#
# X = 0 is a legal announcement (a token, or any 0-cost ally), which is why
# _can_afford_play's "X must be at least 1" floor is lifted for these cards —
# that floor exists for a FREE X, where 0 would buy nothing.
static func attach_cost_matches_target(def: CardDef) -> bool:
	return def != null and _has_effect_flag(def, "attach_cost_matches_target")


static func _attach_cost_x_ok(state: GameState, def: CardDef,
		action: PendingAction, db) -> bool:
	if not attach_cost_matches_target(def):
		return true
	var card := state.get_card(action.params.get("target_id", ""))
	if not card or db == null:
		return false
	var t_def := db.get_def(card.card_def_id) as CardDef
	return t_def != null \
		and int(action.params.get("x_value", 0)) == printed_cost(t_def)


# ── Shield Bash (azeroth_147) — `alt_cost_exhaust_shield` ────────────────────
# "You may exhaust one of your Shields rather than pay Shield Bash's cost."
#
# The engine's first ALTERNATIVE cost — every other additional-payment rider
# (Sever the Cord, Life Tap, Eviscerate) is paid ALONGSIDE the resource cost,
# where this one is paid INSTEAD of it. Like all of them it is settled at
# ANNOUNCEMENT (412.2): the shield exhausts as the card goes on the chain, and
# because an exhaust is undoable the announcement stays RETRACTABLE (contrast
# Sever the Cord's destroyed ally, which sets `_cost_paid_irreversibly`).
#
# "One of your Shields" is an in-play Equipment whose printed `card_subtype` is
# Shield, controlled by the caster and READY — you cannot exhaust an exhausted
# card. Read through effective_def so a blanked source (Polymorph, 700.3) keeps
# its printed subtype: 700.3 empties the text box, not the type line.
#
# The route taken rides the action as `alt_cost_id`; empty means "pay normally",
# so every existing cost path is untouched by default.
static func has_shield_alt_cost(def: CardDef) -> bool:
	return def != null and _has_effect_flag(def, "alt_cost_exhaust_shield")


static func get_shield_alt_cost_candidates(state: GameState, player_id: String,
		db) -> Array[String]:
	var result: Array[String] = []
	if db == null or player_id == "":
		return result
	for card in state.cards_in_zone(player_id + "_hero_row"):
		if card.is_exhausted:
			continue
		var def := state.effective_def(card.instance_id, db) as CardDef
		if def == null or def.card_type != "Equipment":
			continue
		if def.card_subtype.strip_edges().to_lower() == "shield":
			result.append(card.instance_id)
	return result


# Is the announced alternative cost legal? "" means the player is paying the
# resource cost normally, which this says nothing about.
static func _shield_alt_cost_ok(state: GameState, def: CardDef,
		action: PendingAction, db) -> bool:
	var alt_id: String = action.params.get("alt_cost_id", "")
	if alt_id == "":
		return true
	if not has_shield_alt_cost(def):
		return false
	return alt_id in get_shield_alt_cost_candidates(
			state, action.source_player, db)


# Parse the "equipment:SLOT:DEF[:CAPACITY]" segment from a CardDef's effects string.
# Returns {} if the card isn't equipment (per its recipe).
static func _equipment_info(def: CardDef) -> Dictionary:
	for segment in def.effects.split("|"):
		var parts := segment.split(":")
		if parts[0] == "equipment":
			return {
				"slot": (parts[1].strip_edges() if parts.size() > 1 else "").to_lower(),
				"def":  int(parts[2]) if parts.size() > 2 else 0,
				# Rule 414.3b: the number in parentheses on the type line — how many
				# cards with that slot tag a player may control. Every armor/weapon
				# slot printed so far is "(1)", so the field is optional and defaults
				# to 1; Ramstein's Lightning Bolts is Trinket (2).
				"capacity": max(1, int(parts[3])) if parts.size() > 3 else 1,
			}
	return {}


# ── Weapons and striking (rules 303, 602.1, 602.3) ────────────────────────────
#
# Effects segment "strike_cost:STRIKE_COST" marks an Equipment card as a weapon
# (alongside its "equipment:SLOT:DEF" segment, which drives play + slot
# uniqueness). The weapon's ATK is the CSV atk column; damage type is the CSV
# dmg_type column ("Melee" gates Gorebelly's strike discount).
#
# Striking (303.2) doesn't use the chain: at exactly two moments — as the
# combat step starts for the attacking player (602.1) and as the defender
# enters combat for the defending player (602.3) — a hero's controller may
# exhaust a weapon + pay its strike cost to associate it with that hero for
# the combat. While associated, the hero gets +weapon ATK (303.2b, live in
# GameState.get_atk). Only heroes are wielders; the hero may be exhausted;
# one weapon per combat (303.2c).

# Parse the "strike_cost:STRIKE_COST" segment. Returns {} if the card isn't a weapon.
static func _weapon_info(def: CardDef) -> Dictionary:
	if not def:
		return {}
	for segment in def.effects.split("|"):
		var parts := segment.split(":")
		if parts[0] == "strike_cost":
			return {"strike_cost": int(parts[1]) if parts.size() > 1 else 0}
	return {}


# Effective strike cost for player_id (applies the pending melee discount and
# any live strike-cost auras). `db` is optional so the aura is skipped rather
# than crashing on the few probe call sites that have no database handy.
static func get_strike_cost(state: GameState, player_id: String, def: CardDef,
		db = null) -> int:
	var info := _weapon_info(def)
	if info.is_empty():
		return -1
	var cost: int = info.get("strike_cost", 0)
	var ps := state.players.get(player_id) as PlayerState
	# Every modifier is summed FIRST and the total floored ONCE. Flooring the
	# melee discount on its own would let an opposing strike-cost tax (Margaret
	# Fowl) charge for a strike the sum had already reduced to free: strike 2,
	# Gorebelly's -3, Fowl's +1 is 0, not 1.
	if ps and ps.melee_strike_discount > 0 and def.dmg_type.to_lower() == "melee":
		cost -= ps.melee_strike_discount
	cost += _strike_cost_aura(state, player_id, db, def.dmg_type)
	return max(0, cost)


# Margaret Fowl (dark_portal_179): "You pay 1 less to strike with weapons.
# Opponents pay 1 more to strike with weapons." (`strike_cost_mod:SELF:OPPOSING`)
# Read LIVE off every in-play card of both players — never cached, so it covers
# weapons equipped after the aura and lifts the instant the source leaves play.
# Unlike Gorebelly's melee discount this applies to ANY weapon (the card says
# "weapons") and is not consumed by striking. Stacks per copy.
#
# The optional 4th field is a weapon dmg_type FILTER — Warpwood Binding
# (outland_207) is "You pay (1) less to strike with RANGED weapons"
# (`strike_cost_mod:-1:0:Ranged`). A segment with only three fields is unfiltered
# and means "weapons" as printed (Margaret Fowl, Edgemaster's Handguards), so the
# field is the minority case and nothing existing changes meaning. Matched
# case-insensitively against the WEAPON's own `dmg_type`, the same read the
# Melee/Ranged split already uses (Gorebelly's discount, 406.6's no-mixing rule).
static func _strike_cost_aura(state: GameState, player_id: String, db,
		weapon_type: String = "") -> int:
	if not db:
		return 0
	var wtype := weapon_type.to_lower()
	var total := 0
	for pid in state.players.keys():
		var is_self: bool = (pid == player_id)
		for zone_suffix in ["_ally_row", "_hero_row"]:
			for card in state.cards_in_zone(pid + zone_suffix):
				var cdef := state.effective_def(card.instance_id, db)
				if not cdef:
					continue
				for segment in cdef.effects.split("|"):
					var parts := segment.split(":")
					if parts[0] != "strike_cost_mod" or parts.size() < 3:
						continue
					if parts.size() >= 4 and parts[3].strip_edges() != "":
						if parts[3].strip_edges().to_lower() != wtype:
							continue
					total += int(parts[1]) if is_self else int(parts[2])
	return total


# Weapons player_id could strike with right now for the given wielder:
# ready weapons in the hero row whose (discounted) strike cost is affordable.
# Empty if the wielder isn't that player's hero or already struck this combat
# (303.2c — one weapon per combat).
static func get_strikeable_weapons(state: GameState, player_id: String,
		wielder_id: String, db) -> Array[String]:
	var result: Array[String] = []
	if not db:
		return result
	var ps := state.players.get(player_id) as PlayerState
	# Only heroes are wielders (303.2), and only the hero's own controller strikes.
	if not ps or ps.hero_instance_id != wielder_id:
		return result
	# 303.2c caps a hero at one weapon per combat; rule 406.6 raises that cap for
	# the wielding keywords (Dual Wield: two Melee weapons). Two consequences of
	# 406.6 beyond the number: a player may never mix a Melee and a Ranged strike
	# in one combat, and a weapon already struck this combat is not a second
	# weapon — "strike with two Melee weapons", so a weapon readied mid-combat
	# (Windfury) still doesn't come round again.
	var struck: Array = state.combat_struck_weapons.get(wielder_id, [])
	var limits := get_wielding_limits(state, player_id, db)
	var required_type := ""
	if not struck.is_empty():
		var first := state.get_card(str(struck[0]))
		var first_def := (db.get_def(first.card_def_id) as CardDef) if first else null
		required_type = first_def.dmg_type.to_lower() if first_def else ""
		# Only the Melee cap is raised by anything shipped; Ranged stays at 1
		# until a Ranged Dual Wield dial exists (see WIELDING_GRANTS).
		var cap := int(limits.get("melee_strikes", BASE_MELEE_STRIKES)) \
			if required_type == "melee" else BASE_MELEE_STRIKES
		if struck.size() >= cap:
			return result
	var available := state.get_available_resources(player_id)
	for card in state.cards_in_zone(player_id + "_hero_row"):
		if card.is_exhausted:
			continue
		if card.instance_id in struck:
			continue
		var def := db.get_def(card.card_def_id) as CardDef
		if required_type != "" and (not def or def.dmg_type.to_lower() != required_type):
			continue
		var cost := get_strike_cost(state, player_id, def, db)
		if cost >= 0 and cost <= available:
			result.append(card.instance_id)
	return result


# Opens a strike point for the wielder's controller if any strike is possible.
# Returns [] (and leaves state untouched) when there's nothing to offer, so
# callers fall through to opening the attack/defend window directly.
static func _open_strike_point(state: GameState, wielder_id: String,
		side: String, db) -> Array[GameEvent]:
	var wielder := state.get_card(wielder_id)
	if not wielder:
		return []
	var weapons := get_strikeable_weapons(state, wielder.controller, wielder_id, db)
	if weapons.is_empty():
		return []
	state.pending_strike_player     = wielder.controller
	state.pending_strike_weapon_ids = weapons
	state.pending_strike_side      = side
	return [GameEvent.strike_point_opened(wielder.controller, wielder_id, weapons, side)]


# Entry point for the strike decision (NOT chain-based — called directly by the
# scene, like choose_protector). weapon_id == "" means decline to strike.
# Pays the cost (exhaust weapon + resources, 303.2), records the association,
# then opens the window the strike point was holding up.
static func choose_strike(state: GameState, weapon_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_strike_player == "":
		return []
	var player_id := state.pending_strike_player
	var side      := state.pending_strike_side
	var offered   := state.pending_strike_weapon_ids
	state.pending_strike_player     = ""
	state.pending_strike_weapon_ids = []
	state.pending_strike_side       = ""

	var events: Array[GameEvent] = []
	var wielder_id := state.combat_attacker if side == "attack" else state.combat_defender
	if weapon_id != "" and weapon_id in offered and state.is_in_play(weapon_id) \
			and state.is_in_play(wielder_id) and db:
		var weapon := state.get_card(weapon_id)
		var def := db.get_def(weapon.card_def_id) as CardDef
		var cost := get_strike_cost(state, player_id, def, db)
		if cost >= 0 and cost <= state.get_available_resources(player_id) \
				and not weapon.is_exhausted:
			var ps := state.players.get(player_id) as PlayerState
			if ps and ps.melee_strike_discount > 0 and def.dmg_type.to_lower() == "melee":
				ps.melee_strike_discount = 0   # "the next time" — consumed
			events.append_array(GameLogic.exhaust_card(state, weapon_id))
			if cost > 0:
				events.append_array(_pay_resources(state, player_id, cost, db))
			var struck: Array = state.combat_struck_weapons.get(wielder_id, [])
			struck.append(weapon_id)
			state.combat_struck_weapons[wielder_id] = struck
			events.append(GameEvent.weapon_struck(player_id, wielder_id, weapon_id, cost))
			# "Destroy this card when you strike with a weapon" — the striking
			# player's Forms break now (their pay-return trigger may open).
			events.append_array(_check_form_break_strike(state, player_id, db))
			# Windfury Weapon: "When you strike with attached weapon for the first
			# time each turn, you may pay 1. If you do, ready that weapon and your
			# hero." Opens a pending choice BEFORE the held window (like the
			# ready-on-attack point). Resolved via choose_ready_on_strike().
			var sr := _open_strike_ready_point(state, weapon_id, side, db)
			if not sr.is_empty():
				events.append_array(sr)
				return events
			# Rule 406.6: with Dual Wield the hero may strike again this combat.
			# Re-opening the point (rather than offering both weapons at once) is
			# the same shape as the prevention point re-opening per armor — each
			# strike is its own decision, and each is paid for separately.
			events.append_array(_after_strike_resolved(state, side, db))
			return events

	# Declined (or an illegal pick): open the window this point was holding up.
	# Never re-open here, or a decline would loop forever.
	events.append_array(_open_combat_window(state, side, db))
	return events


# After a strike has been fully resolved (including any ready-on-strike point),
# offer another one if rule 406.6 allows it, else open the held combat window.
static func _after_strike_resolved(state: GameState, side: String,
		db) -> Array[GameEvent]:
	var wielder_id := state.combat_attacker if side == "attack" else state.combat_defender
	var again := _open_strike_point(state, wielder_id, side, db)
	if not again.is_empty():
		return again
	return _open_combat_window(state, side, db)


# Opens a ready-on-strike point for the striking player. Two independent sources
# grant the same offer:
#   • Windfury Weapon — a `ready_on_strike:COST` ATTACHMENT on the struck weapon,
#     "for the first time each turn": gated by the weapon's
#     `windfury_struck_this_turn` counter, marked fired whether or not they pay.
#   • Rapid Fire — a this-turn grant on the striking PLAYER covering every Ranged
#     weapon (PlayerState.rapid_fire_ready_cost), "whenever": deliberately NOT
#     gated, so repeat strikes each get the offer. That is the card's entire
#     purpose, so it must not consume or check Windfury's counter.
# The two stay independent: a Windfury-attached Ranged weapon under Rapid Fire
# gets Windfury's (free of the gate) first offer and a Rapid Fire offer on every
# later strike. The cheaper cost is offered when both apply to the same strike.
# Only offered when the controller can afford it. Returns [] when nothing to
# offer, so choose_strike falls through to opening the combat window. Resolved
# immediately (not on the chain) — see data/rules_deviations.md "Windfury Weapon".
static func _open_strike_ready_point(state: GameState, weapon_id: String,
		side: String, db) -> Array[GameEvent]:
	if not db:
		return []
	var weapon := state.get_card(weapon_id)
	if not weapon:
		return []
	var cost := -1
	for att_id in weapon.attachments:
		var att := state.get_card(att_id)
		if not att:
			continue
		var adef := db.get_def(att.card_def_id) as CardDef
		if not adef or adef.effects == "":
			continue
		for seg in adef.effects.split("|"):
			var p := seg.strip_edges().split(":")
			if p[0].strip_edges() == "ready_on_strike":
				var c := int(p[1]) if p.size() > 1 else 0
				if cost < 0 or c < cost:
					cost = c
	if cost >= 0:
		# "for the first time each turn" — the ATTACHMENT offer is once per turn
		# per weapon. Fired whether or not they pay.
		if int(weapon.counters.get("windfury_struck_this_turn", 0)) > 0:
			cost = -1
		else:
			weapon.counters["windfury_struck_this_turn"] = 1
	# Rapid Fire: any Ranged weapon this player strikes with, ungated.
	var rf_ps := state.players.get(weapon.controller) as PlayerState
	if rf_ps and rf_ps.rapid_fire_ready_cost >= 0:
		var wdef := db.get_def(weapon.card_def_id) as CardDef
		if wdef and wdef.dmg_type.to_lower() == "ranged":
			if cost < 0 or rf_ps.rapid_fire_ready_cost < cost:
				cost = rf_ps.rapid_fire_ready_cost
	if cost < 0:
		return []
	if state.get_available_resources(weapon.controller) < cost:
		return []
	state.pending_strike_ready_player    = weapon.controller
	state.pending_strike_ready_weapon_id = weapon_id
	state.pending_strike_ready_cost      = cost
	state.pending_strike_ready_side      = side
	return [GameEvent.ready_on_strike_opened(weapon.controller, weapon_id, cost)]


# Entry point for the ready-on-strike decision (NOT chain-based — called directly
# by the scene, like choose_ready_on_attack). pay == false means decline. Pays
# the cost, readies the struck weapon AND the striking hero, then opens the held
# combat window (the one choose_strike was holding up).
static func choose_ready_on_strike(state: GameState, pay: bool,
		db = null) -> Array[GameEvent]:
	if state.pending_strike_ready_player == "":
		return []
	var player_id := state.pending_strike_ready_player
	var weapon_id := state.pending_strike_ready_weapon_id
	var cost      := state.pending_strike_ready_cost
	var side      := state.pending_strike_ready_side
	state.pending_strike_ready_player    = ""
	state.pending_strike_ready_weapon_id = ""
	state.pending_strike_ready_cost      = 0
	state.pending_strike_ready_side      = ""

	var events: Array[GameEvent] = []
	if pay and state.is_in_play(weapon_id) \
			and state.get_available_resources(player_id) >= cost:
		if cost > 0:
			events.append_array(_pay_resources(state, player_id, cost, db))
		events.append_array(GameLogic.ready_card(state, weapon_id))
		var ps := state.players.get(player_id) as PlayerState
		if ps and ps.hero_instance_id != "" and state.is_in_play(ps.hero_instance_id):
			events.append_array(GameLogic.ready_card(state, ps.hero_instance_id))
		events.append(GameEvent.readied_on_strike(player_id, weapon_id, cost))

	# A strike happened to get here, so 406.6 may allow another one before the
	# combat window this point was holding up finally opens.
	events.append_array(_after_strike_resolved(state, side, db))
	return events


# ── Armor DEF (rule 717.2c) ───────────────────────────────────────────────────
# The ONE place an in-play equipment's DEF is read. Printed DEF (the `equipment:`
# segment's second field) plus every aura raising it — currently Natural
# Defenses' `armor_def_in_form:FORM:N`. Route new DEF readers through here: the
# prevention pool gate, the amount actually prevented and the AI all ask this,
# so they can never disagree about what a piece of armor is worth.
#
# Never cached: the bonus tracks the form appearing and breaking mid-combat, and
# lifts the instant the aura leaves play.
#
# Consequence worth knowing: the aura can lift a DEF 0 armor (Mooncloth Robe,
# Chromatic Cloak) to DEF 1, which makes it an exhaustable shielder for the
# first time — get_ready_def_armor's "> 0" gate reads this function, so that
# falls out rather than being special-cased.
static func get_armor_def(state: GameState, card_id: String, db) -> int:
	if not db:
		return 0
	var card := state.get_card(card_id)
	if not card:
		return 0
	var def := db.get_def(card.card_def_id) as CardDef
	if not def or def.card_type != "Equipment":
		return 0
	var value := int(_equipment_info(def).get("def", 0))
	value += _armor_def_aura(state, card, db)
	return max(value, 0)


# Natural Defenses (azeroth_26): "Ongoing: Each of your armor has +N DEF while
# your hero is in FORM." Controller-scoped ("YOUR armor", so the opponent's is
# never touched) and restricted to ARMOR — a weapon and an Item are Equipment
# but not armor, so neither is lifted off DEF 0 into the shielder pool. The form
# gate is read live through hero_is_in_form, so breaking the form drops the
# bonus with no bookkeeping. Stacks per copy.
#
# Stoneform (dark_portal_132): "Ongoing: Each of your armor has +1 DEF" —
# `armor_def_bonus:N`, the unconditional twin with no form gate. Same
# controller/armor restriction, read in the same scan.
static func _armor_def_aura(state: GameState, card: CardInstance, db) -> int:
	if not _is_armor_equipment(state, card.instance_id, db):
		return 0
	var bonus := 0
	for src in state.cards_in_zone(card.controller + "_hero_row"):
		var src_def := db.get_def(src.card_def_id) as CardDef
		if not src_def or src_def.effects == "":
			continue
		for seg in src_def.effects.split("|"):
			var parts := seg.strip_edges().split(":")
			var key := parts[0].strip_edges()
			if key == "armor_def_in_form" and parts.size() >= 3:
				if hero_is_in_form(state, card.controller, parts[1].strip_edges(), db):
					bonus += int(parts[2])
			elif key == "armor_def_bonus" and parts.size() >= 2:
				bonus += int(parts[1])
	return bonus


# Stoneform's pool: the caster's own hero's current in-play attachments (rule
# 400.5 — an attachment is destroyed the instant its host leaves play, so
# every id here is guaranteed live). A CHOICE, not a target — nothing is
# announced, so 706 Untargetable does not apply.
static func get_stoneform_destroy_candidates(state: GameState, player_id: String,
		db) -> Array[String]:
	var result: Array[String] = []
	if not db:
		return result
	var ps := state.players.get(player_id) as PlayerState
	if not ps or ps.hero_instance_id == "":
		return result
	var hero := state.get_card(ps.hero_instance_id)
	if not hero:
		return result
	for aid in hero.attachments:
		if state.is_in_play(aid):
			result.append(aid)
	return result


# Entry point: the caster picked the subset of their hero's attachments to
# destroy. Direct call (NOT the chain), like the whelp bounce;
# can_submit / pass_priority hard-block while pending. An EMPTY array is a
# legal answer ("any number" includes zero, matching Poison Water's pick).
static func choose_stoneform_destroy(state: GameState, card_ids: Array,
		db) -> Array[GameEvent]:
	if state.pending_stoneform_player == "":
		return []
	var player_id := state.pending_stoneform_player
	var source_id := state.pending_stoneform_source
	var pool := get_stoneform_destroy_candidates(state, player_id, db)
	var picked: Array[String] = []
	for cid in card_ids:
		# Re-checked at run time: a card that left the attachment list (its
		# host destroyed some other way) while this point was open is simply
		# dropped, and a duplicate id can't destroy the same card twice.
		if cid in pool and cid not in picked:
			picked.append(cid)
	state.pending_stoneform_player = ""
	state.pending_stoneform_source = ""
	var events: Array[GameEvent] = []
	for cid in picked:
		events.append_array(_destroy_card_trigger(state, cid, source_id, db))
	events.append(GameEvent.stoneform_destroy_resolved(player_id, picked))
	return events


# ── Armor damage prevention (rule 717.2c) ─────────────────────────────────────
#
# Each ready equipment with DEF > 0 generates an optional prevention modifier:
# when a preventable damage packet would be dealt to its controller's hero
# (heroes are the only shielders), the controller may exhaust it to reduce the
# packet by its DEF — and may keep exhausting further armor while the packet
# still has damage left. None of this uses the chain: the decision point opens
# at the moment the packet would land (combat conclusion / just before a
# hero-damaging chain link resolves) and is resolved via choose_prevention()
# (direct call, like the strike point). Excess DEF beyond the packet is wasted;
# armor can't be exhausted for future damage. No summoning-sickness check
# ("regardless of how long it's been under your control").

# Ready DEF>0 equipment in player's hero_row — the exhaustable shielder pool.
static func get_ready_def_armor(state: GameState, player_id: String,
		db) -> Array[String]:
	var ids: Array[String] = []
	if not db:
		return ids
	for card in state.cards_in_zone(player_id + "_hero_row"):
		if card.is_exhausted:
			continue
		if get_armor_def(state, card.instance_id, db) > 0:
			ids.append(card.instance_id)
	return ids


# An offer dict for a packet about to hit `target_id`, or {} when the target
# isn't an in-play hero / no damage / its controller has no ready DEF armor.
static func _prevention_offer(state: GameState, db, target_id: String,
		amount: int, source_id: String, unpreventable: bool = false,
		is_combat: bool = false) -> Dictionary:
	if amount <= 0 or not state.is_in_play(target_id):
		return {}
	if unpreventable:
		return {}   # Lionheart Helm / Annihilator: never offer a point that can't help
	var card := state.get_card(target_id)
	if not card:
		return {}
	if GameLogic._has_prevent_all_shield(card) \
			or GameLogic.has_attached_total_shield(state, db, card) \
			or GameLogic.has_attached_total_shield(state, db, state.get_card(source_id)):
		return {}   # already fully shielded: never offer a point that can't help
	# Katsin Bloodoath's shield covers COMBAT damage only, and covers what the
	# shielded ally DEALS as well as what it takes — so a hero being attacked by
	# a shielded ally is never offered a point either: the packet can't land.
	if is_combat and (GameLogic._has_prevent_combat_shield(card)
			or GameLogic._has_prevent_combat_shield(state.get_card(source_id))):
		return {}

	# Kayleitha's shield is combat-only and one-way (what she is DEALT), and it is
	# live-gated on stealth — so the point is suppressed only while she actually
	# IS stealthed. Un-stealthed the packet lands in full and her armor is still
	# worth offering, which is exactly the difference from the shields above.
	if is_combat and GameLogic._has_prevent_combat_stealth_shield(card) \
			and _has_keyword(card, "stealth", db, state):
		return {}
	var ps := state.players.get(card.controller) as PlayerState
	if not ps or ps.hero_instance_id != target_id:
		return {}   # only heroes are shielders (717.2c)
	# Soul Link's counted shield is free, automatic and spent BEFORE the armor
	# pool (GameLogic.prevent), so the point is offered only for what the shield
	# does not already cover — and not at all when it covers the whole packet.
	# Holy Shield's grant is scoped to one source, so `source_id` is passed:
	# a shield warding against somebody else must NOT suppress an armor point for
	# a packet it could never cover.
	# Devotion Aura trims every packet aimed at the party and never depletes, so
	# it is netted out first — an armor point must never open for damage the aura
	# already covers.
	# Defensive Stance's two reductions are netted out for the same reason and
	# in the same place — free, non-depleting, and spent before the armor pool.
	amount -= GameLogic.party_damage_reduction(state, db, target_id) \
		+ GameLogic.hero_damage_reduction(state, db, source_id, target_id)
	if amount <= 0:
		return {}
	amount -= GameLogic.granted_shield(card, source_id)
	if amount <= 0:
		return {}
	if get_ready_def_armor(state, card.controller, db).is_empty():
		return {}
	return {"player": card.controller, "amount": amount,
			"source": source_id, "target": target_id}


# Prevention offers for the combat packets about to land (computed when the
# defend window closes, BEFORE _do_combat_conclusion). Mirrors the conclusion's
# own damage math — get_atk both ways, Long-Range zeroing the retaliation.
static func _combat_prevention_offers(state: GameState, db) -> Array:
	var offers: Array = []
	var attacker_id := state.combat_attacker
	var defender_id := state.combat_defender
	if db == null or not state.is_in_play(attacker_id) \
			or not state.is_in_play(defender_id):
		return offers
	var attacker := state.get_card(attacker_id)
	var atk_dmg := state.get_atk(attacker_id, db)
	var def_dmg := state.get_atk(defender_id, db)
	if _has_keyword(attacker, "long_range", db, state) \
			or _struck_weapon_grants_long_range(state, attacker_id, db):
		def_dmg = 0
	atk_dmg = _combat_replacements(state, db, attacker_id, atk_dmg, defender_id)
	def_dmg = _combat_replacements(state, db, defender_id, def_dmg, attacker_id)
	var defender_offer := _prevention_offer(state, db, defender_id, atk_dmg, attacker_id,
		GameLogic.is_damage_unpreventable(state, db, attacker_id, true), true)
	if not defender_offer.is_empty():
		offers.append(defender_offer)
	var attacker_offer := _prevention_offer(state, db, attacker_id, def_dmg, defender_id,
		GameLogic.is_damage_unpreventable(state, db, defender_id, true), true)
	if not attacker_offer.is_empty():
		offers.append(attacker_offer)
	return offers


# ── Deferred packet groups (rule 717.2c for non-chain damage sources) ─────────
# Totem start-of-turn triggers, Infernal's end-of-turn burn, on_destroyed AoE:
# the effect hands ALL of its packets here INSTEAD of dealing them. If any
# packet would hit a hero whose controller has ready DEF armor, the prevention
# point opens first; otherwise the group lands immediately (identical to
# dealing directly). `after` names an optional follow-up hook run once the
# group has landed ("totem_next" → open the next queued totem trigger).
# `recursive_destroy` false uses the non-recursive destroy check (death-AoE
# secondary kills don't chain further on_destroyed effects).
# A packet may also carry `unpreventable` (Chastise) — see _apply_packet_group.
static func defer_packets(state: GameState, db, packets: Array,
		after: String = "", recursive_destroy: bool = true) -> Array[GameEvent]:
	# World in Flames / Chromatic Cloak (717-style replacements): applied as the
	# packets enter the pipeline, so prevention offers and per-damage riders
	# (discard_per, drain heal) all see the modified amount. The flat bonuses
	# (Cloak's ability +1, Shadowform's shadow +1) apply
	# BEFORE the doubling — with both in play the controller would pick that
	# order anyway ((X+1)*2 > X*2+1); see data/rules_deviations.md
	# "Replacement-effect order".
	for p in packets:
		p["amount"] = _ability_bonus_amount(state, db, p)
		p["amount"] = _typed_damage_bonus_amount(state, db, p)
		p["amount"] = _unconditional_dealt_bonus_amount(state, db, p)
		p["amount"] = _fire_doubled_amount(state, db, p)
		p["amount"] = _unconditional_received_bonus_amount(
			state, db, str(p.get("target", "")), int(p["amount"]))
	state.pending_prevention_deferred.append({
		"packets": packets, "after": after,
		"recursive_destroy": recursive_destroy,
	})
	# A point (or an earlier group) already in flight — this group waits; the
	# "packets" resume in choose_prevention drains the queue.
	if state.pending_prevention_player != "" \
			or not state.pending_prevention_offers.is_empty() \
			or state.pending_prevention_resume != "" \
			or state.pending_prevention_deferred.size() > 1:
		return []
	return _open_or_apply_next_group(state, db)


# Preview-only (UI): what a hero-sourced damage packet would ACTUALLY deal right
# now, after the 717-style replacement effects defer_packets applies (Chromatic
# Cloak's ability +1, Shadowform/Aspect's typed +N, World in Flames' doubling),
# in the same fixed order. Used by the targeting cursor so the player sees the
# real number rather than the printed one; the authoritative amount is still
# computed in defer_packets at resolution.
static func preview_hero_damage_amount(state: GameState, db, player_id: String,
		amount: int, dmg_type: String, from_ability: bool, target_id: String = "") -> int:
	if amount <= 0 or db == null or state == null:
		return amount
	var ps := state.players.get(player_id) as PlayerState
	if not ps or ps.hero_instance_id == "":
		return amount
	var p := {
		"source": ps.hero_instance_id,
		"amount": amount,
		"dmg_type": dmg_type,
		"from_ability": from_ability,
	}
	p["amount"] = _ability_bonus_amount(state, db, p)
	p["amount"] = _typed_damage_bonus_amount(state, db, p)
	p["amount"] = _unconditional_dealt_bonus_amount(state, db, p)
	p["amount"] = _fire_doubled_amount(state, db, p)
	if target_id != "":
		p["amount"] = _unconditional_received_bonus_amount(state, db, target_id, int(p["amount"]))
	return int(p["amount"])


# World in Flames (azeroth_61): "Ongoing: If your hero would deal fire damage,
# it deals double that amount of damage instead." Only packets that carry a
# "dmg_type" field can qualify — packet sites whose source can be a hero pass
# their printed type along; combat damage comes through _combat_replacements,
# typed off the weapon the hero struck (303.2b). Live scan of the source hero's
# controller's in-play cards; doubling applies once per copy (two → ×4).
static func _fire_doubled_amount(state: GameState, db, p: Dictionary) -> int:
	var amount := int(p.get("amount", 0))
	if amount <= 0 or db == null \
			or str(p.get("dmg_type", "")).to_lower() != "fire":
		return amount
	var source_id := str(p.get("source", ""))
	if not _is_hero(state, source_id):
		return amount
	var controller: String = state.get_card(source_id).controller
	for card in state.cards_in_play(controller):
		var def := db.get_def(card.card_def_id) as CardDef
		if not def or def.effects == "":
			continue
		for seg in def.effects.split("|"):
			if seg.strip_edges() == "hero_fire_damage_doubled":
				amount *= 2
	return amount


# Shadowform (azeroth_88): "Ongoing: If your hero would deal shadow damage, it
# deals that amount of damage plus 1 instead." The damage-TYPE analogue of
# Chromatic Cloak's `from_ability` bonus, keyed on the per-packet "dmg_type"
# field the same way World in Flames' doubling is — so it covers every source
# the hero can be (abilities, hero powers, attachment burns). Combat damage has
# its own conclusion path and reaches this through _combat_replacements, which
# builds the packet from the struck weapon's type (Aspect of the Hawk + a Ranged
# weapon).
# Live scan of the source hero's controller's in-play cards; +N per copy.
static func _typed_damage_bonus_amount(state: GameState, db, p: Dictionary) -> int:
	var amount := int(p.get("amount", 0))
	var dmg_type := str(p.get("dmg_type", "")).to_lower()
	if amount <= 0 or db == null or dmg_type == "":
		return amount
	var source_id := str(p.get("source", ""))
	if not _is_hero(state, source_id):
		return amount
	var controller: String = state.get_card(source_id).controller
	for card in state.cards_in_play(controller):
		var def := db.get_def(card.card_def_id) as CardDef
		if not def or def.effects == "":
			continue
		for seg in def.effects.split("|"):
			var parts := seg.strip_edges().split(":")
			if parts[0].strip_edges() != "hero_damage_bonus_by_type":
				continue
			if parts.size() > 1 and parts[1].to_lower().strip_edges() == dmg_type:
				amount += int(parts[2]) if parts.size() > 2 else 1
	return amount


# Berserker Stance (azeroth_136): "Ongoing: If your hero would deal damage, it
# deals that amount of damage plus 1 instead." The unconditional sibling of
# Chromatic Cloak's `from_ability` bonus and Shadowform's typed one — no
# `from_ability` tag and no `dmg_type` match required, so it is the first
# dealt-side replacement that also covers COMBAT damage (which is neither
# ability-tagged nor typed the way Shadowform needs). That's why it is wired
# into _combat_replacements / preview_combat_damage_amount as well as
# defer_packets / preview_hero_damage_amount — every hero-sourced packet, no
# exceptions. Live scan of the source hero's controller's in-play cards; +N per
# copy. Order: after the typed/ability flat bonuses, before World in Flames'
# doubling — see "Replacement-effect order" in data/rules_deviations.md.
static func _unconditional_dealt_bonus_amount(state: GameState, db, p: Dictionary) -> int:
	var amount := int(p.get("amount", 0))
	if amount <= 0 or db == null:
		return amount
	var source_id := str(p.get("source", ""))
	if not _is_hero(state, source_id):
		return amount
	var controller: String = state.get_card(source_id).controller
	for card in state.cards_in_play(controller):
		var def := db.get_def(card.card_def_id) as CardDef
		if not def or def.effects == "":
			continue
		for seg in def.effects.split("|"):
			var parts := seg.strip_edges().split(":")
			if parts[0].strip_edges() == "hero_damage_dealt_bonus":
				amount += int(parts[1]) if parts.size() > 1 else 1
	return amount


# Berserker Stance (azeroth_136): "If your hero would be dealt damage, it is
# dealt that amount of damage plus 1 instead." The TARGET-side twin of the
# dealt-side bonus above — applies to any damage the stance holder's hero
# takes, from any source (combat, abilities, powers, totems, AoE), before
# prevention: rule 717's shields/armor act on "the amount that would be
# dealt", and a replacement effect changing that amount runs first (the same
# fixed ordering as every other bonus/doubling aura in this file). Called at
# the very top of GameLogic.deal_damage — the one choke point every damage
# source in the game already funnels through — so armor, Brother Rhone,
# Devotion Aura and every counted shield all see the INCREASED amount, exactly
# like a bigger attacker would produce. put_damage (405.3 cost payments) is a
# separate primitive and deliberately untouched — "put" damage is not "dealt"
# damage (see the comment on Berserking's counters for the same distinction).
# Live scan of the target hero's controller's in-play cards; +N per copy.
static func _unconditional_received_bonus_amount(state: GameState, db, target_id: String,
		amount: int) -> int:
	if amount <= 0 or db == null:
		return amount
	if not _is_hero(state, target_id):
		return amount
	var controller: String = state.get_card(target_id).controller
	for card in state.cards_in_play(controller):
		var def := db.get_def(card.card_def_id) as CardDef
		if not def or def.effects == "":
			continue
		for seg in def.effects.split("|"):
			var parts := seg.strip_edges().split(":")
			if parts[0].strip_edges() == "hero_damage_received_bonus":
				amount += int(parts[1]) if parts.size() > 1 else 1
	return amount


# Chromatic Cloak (azeroth_282): "If your hero would deal damage with an
# ability, it deals that amount of damage plus 1 instead." Only packets tagged
# `from_ability` qualify — the ability-resolution packet sites (instants,
# ongoing-ability on-play damage, attachments incl. Fireball's turn-start burn)
# set the flag; hero POWERS, ally powers, totems, and combat damage never do.
# Live scan of the source hero's controller's in-play cards; +1 per copy.
static func _ability_bonus_amount(state: GameState, db, p: Dictionary) -> int:
	var amount := int(p.get("amount", 0))
	if amount <= 0 or db == null or not p.get("from_ability", false):
		return amount
	var source_id := str(p.get("source", ""))
	if not _is_hero(state, source_id):
		return amount
	var controller: String = state.get_card(source_id).controller
	for card in state.cards_in_play(controller):
		var def := db.get_def(card.card_def_id) as CardDef
		if not def or def.effects == "":
			continue
		for seg in def.effects.split("|"):
			var parts := seg.strip_edges().split(":")
			if parts[0].strip_edges() == "hero_ability_damage_bonus":
				amount += int(parts[1]) if parts.size() > 1 else 1
	return amount


# Drain the deferred-group queue: groups with no preventable hero packet land
# immediately; the first group that has one opens the prevention point (the
# group stays at the front of the queue until its offers are decided).
static func _open_or_apply_next_group(state: GameState, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if state.pending_prevention_player != "":
		return events   # a point is already open — the queue drains after it
	while not state.pending_prevention_deferred.is_empty():
		var group: Dictionary = state.pending_prevention_deferred[0]
		var offers: Array = []
		for p in group.get("packets", []):
			# A packet may declare itself unpreventable (Chastise's "that damage
			# can't be prevented"), on top of the source-derived auras (Lionheart
			# Helm). Either way the point is never offered — it couldn't help.
			var o := _prevention_offer(state, db,
				p.get("target", ""), int(p.get("amount", 0)), p.get("source", ""),
				bool(p.get("unpreventable", false))
					or GameLogic.is_damage_unpreventable(state, db, p.get("source", ""), false),
				# Shiv: a packet that counts as combat damage must ask the
				# combat-only shields here too, or the point would be offered for
				# damage Katsin's or Kayleitha's grant is about to eat whole.
				bool(p.get("combat", false)))
			if not o.is_empty():
				offers.append(o)
		if offers.is_empty():
			state.pending_prevention_deferred.pop_front()
			events.append_array(_apply_packet_group(state, db, group))
			# A destroy trigger inside the group may have deferred ANOTHER group
			# and opened its point (reentrant defer_packets) — stop draining.
			if state.pending_prevention_player != "":
				return events
			continue
		events.append_array(_open_prevention(state, offers, "packets"))
		return events
	return events


# Land every packet of a group (deal_damage consumes any prevention pool built
# at the point), run the packet's per-damage hooks, do a per-target destroy /
# game-over check, then run the group's after-hook. Excess DEF is wasted (pool
# cleared with the group).
#
# Optional per-packet hook fields (all read the damage actually DEALT — armor
# prevention reduces it, but 405.2 overkill does NOT — a character can be dealt
#  damage in excess of its health, so a killing blow counts in full; a fully prevented
# packet ceases to exist, 717.2b, and fires none of them):
#   drain_heal_per / drain_heal_to — heal N × dealt from a card (Steal Essence)
#   discard_per — the damaged character's controller discards N × dealt
#                 (Mind Spike / Mind Blast / Dark Cleric Ismantal)
#   riders — "+"-joined restriction rider(s) placed on a SURVIVING target
#            (Frostbolt / Frost Shock; applied even at 0 dealt — the rider is a
#            separate sentence on the card, not conditioned on damage)
static func _apply_packet_group(state: GameState, db,
		group: Dictionary) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var recursive: bool = group.get("recursive_destroy", true)
	# Skorn's watchers must be sampled BEFORE any of this group's packets land —
	# see collect_skorn_watchers (703.3c). A packet that kills her is exactly the
	# case the snapshot exists for.
	var skorn_watchers := collect_skorn_watchers(state, db)
	for p in group.get("packets", []):
		var target_id: String = p.get("target", "")
		var source_id: String = p.get("source", "")
		if not state.is_in_play(target_id):
			continue
		# `from_ability` is forwarded purely as provenance for the damage_dealt
		# event (StatTracker's ability-damage split) — the Chromatic Cloak bonus
		# it also drives was already applied when the packet was built.
		var dd_opts := {"from_ability": bool(p.get("from_ability", false))}
		# Only set when TRUE: GameLogic.prevent derives unpreventability from the
		# source when the opt is absent, so passing an explicit false would
		# silently override Lionheart Helm / Annihilator.
		if bool(p.get("unpreventable", false)):
			dd_opts["unpreventable"] = true
		# Shiv: "That damage counts as combat damage." Only set when TRUE, like
		# `unpreventable` above — the combat conclusion has its own path, so a
		# deferred packet is non-combat unless its builder said otherwise.
		# `target_stealthed` rides along for the same reason it does in combat:
		# Kayleitha's shield is gated on stealth, which is read through
		# _has_keyword (the ONE funnel) and which the primitives must not call.
		# It is asked HERE, at the moment the packet is dealt, so it agrees with
		# what _prevention_offer suppressed when the group's offers were built.
		var is_combat_packet := bool(p.get("combat", false))
		# Trigger key facts, captured BEFORE the packet lands — the victim's zone
		# and role change the moment it dies (the combat conclusion samples the
		# same two for the same reason).
		var t_was_ally := is_combat_packet and _is_ally(state, target_id)
		var t_was_hero := is_combat_packet and _is_hero(state, target_id)
		if is_combat_packet:
			dd_opts["combat"] = true
			dd_opts["target_stealthed"] = _has_keyword(
				state.get_card(target_id), "stealth", db, state)
		var dd_events := GameLogic.deal_damage(
			state, source_id, target_id, int(p.get("amount", 0)), db, dd_opts)
		events.append_array(dd_events)
		var drain_per := int(p.get("drain_heal_per", 0))
		if drain_per > 0:
			var dealt := 0
			for de in dd_events:
				if (de as GameEvent).event_type == "damage_dealt":
					dealt += int((de as GameEvent).payload.get("amount", 0))
			if dealt > 0:
				events.append_array(GameLogic.heal(
					state, str(p.get("drain_heal_to", "")), dealt * drain_per,
					db, source_id))
		events.append_array(_apply_discard_per_damage(
			state, target_id, dd_events, int(p.get("discard_per", 0))))
		var t_card := state.get_card(target_id)
		if t_card and state.is_in_play(target_id) \
				and state.get_current_hp(target_id, db) <= 0:
			var t_zone := state.zones.get(t_card.zone_id) as Zone
			if t_zone and t_zone.zone_type == "hero_row":
				events.append(GameEvent.game_over(
					_other_player(state, t_card.controller), t_card.controller))
			elif recursive:
				events.append_array(_check_destroyed_trigger(state, target_id, source_id, db))
			else:
				events.append_array(GameLogic.check_destroyed(state, target_id, source_id, db))
		elif str(p.get("riders", "")) != "" and state.is_in_play(target_id):
			events.append_array(_apply_damage_riders(
				state, target_id, source_id, str(p.get("riders", ""))))
		# Shiv: a packet flagged "counts as combat damage" (408.3b) IS combat
		# damage, so the hero-sourced conclusion triggers that ask only for
		# combat damage fire off it too. Fired here, after this packet's own
		# destruction check, which is the conclusion's own ordering.
		if is_combat_packet:
			events.append_array(_fire_flagged_combat_damage_triggers(
				state, source_id, target_id, t_was_ally, t_was_hero,
				dd_events, db))
	_clear_damage_prevention(state)   # 717.2c: excess DEF beyond the packet is wasted
	# Cold Blood: any ally this group's hero damage landed on is destroyed.
	events.append_array(_fire_cold_blood(state, db))
	# Stealth: a hero that dealt damage in this group breaks its own stealth.
	events.append_array(_fire_stealth_break(state, db))
	# Operation Recombobulation: any opposing non-token ally that died in this
	# group (including to Cold Blood just above) offers its owner a fetch.
	events.append_array(_fire_recombobulation(state, db))
	events.append_array(_fire_circle_of_life(state, db))
	events.append_array(_fire_shadow_bolt(state, db))
	events.append_array(_fire_corruption(state, db))
	# Holy Shield: every point its scoped shield prevented in this group comes
	# back at the character it was warding against.
	events.append_array(_drain_shield_reflects(state, db))
	# Skorn: any ally this group damaged reflects that amount onto its own
	# party's hero. Fired last, so the destroy bookkeeping above is settled
	# first — neither end of the reflect has to still be on the board, the
	# victim coming from the log's snapshot and the watchers from the one taken
	# before the packets landed (703.3c), so a burn that killed Skorn herself
	# still pays out.
	events.append_array(_fire_skorn(state, db, skorn_watchers))
	return events


# Queue prevention offers and open the first decision point. `resume` names
# what choose_prevention continues once every offer is decided: "combat" →
# _do_combat_conclusion, "packets" → land the front deferred packet group.
static func _open_prevention(state: GameState, offers: Array,
		resume: String) -> Array[GameEvent]:
	state.pending_prevention_offers = offers
	state.pending_prevention_resume = resume
	return _next_prevention_offer(state)


static func _next_prevention_offer(state: GameState) -> Array[GameEvent]:
	if state.pending_prevention_offers.is_empty():
		return []
	var offer: Dictionary = state.pending_prevention_offers.pop_front()
	state.pending_prevention_player = offer.get("player", "")
	state.pending_prevention_amount = int(offer.get("amount", 0))
	state.pending_prevention_source = offer.get("source", "")
	state.pending_prevention_target = offer.get("target", "")
	return [GameEvent.prevention_opened(
		state.pending_prevention_player, state.pending_prevention_amount,
		state.pending_prevention_source, state.pending_prevention_target)]


# Entry point for the prevention decision (direct call, like choose_strike).
# armor_id != "": exhaust that armor, add its DEF to the controller's
# prevention pool (consumed by GameLogic.deal_damage when the packet lands),
# and — if the packet still has damage left and more ready armor exists — keep
# the point open ("you may exhaust another equipment, and so on" — 717.2c).
# armor_id == "" (or an invalid pick): take the remaining damage. Once every
# queued offer is decided, resumes what the point interrupted.
static func choose_prevention(state: GameState, armor_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_prevention_player == "":
		return []
	var player_id := state.pending_prevention_player
	var events: Array[GameEvent] = []

	if armor_id != "" and armor_id in get_ready_def_armor(state, player_id, db):
		var def_value := get_armor_def(state, armor_id, db)
		events.append_array(GameLogic.exhaust_card(state, armor_id))
		var ps := state.players.get(player_id) as PlayerState
		ps.damage_prevention += def_value
		state.pending_prevention_amount = max(
			state.pending_prevention_amount - def_value, 0)
		events.append(GameEvent.armor_prevention_used(
			player_id, armor_id, def_value, ps.damage_prevention))
		if state.pending_prevention_amount > 0 \
				and not get_ready_def_armor(state, player_id, db).is_empty():
			events.append(GameEvent.prevention_opened(
				player_id, state.pending_prevention_amount,
				state.pending_prevention_source, state.pending_prevention_target))
			return events

	# This offer is decided — next queued offer, or resume what was interrupted.
	state.pending_prevention_player = ""
	state.pending_prevention_amount = 0
	state.pending_prevention_source = ""
	state.pending_prevention_target = ""
	var next := _next_prevention_offer(state)
	if not next.is_empty():
		events.append_array(next)
		return events

	var resume := state.pending_prevention_resume
	state.pending_prevention_resume = ""
	match resume:
		"combat":
			# _do_combat_conclusion consumes the pools via deal_damage and clears
			# any leftover (excess DEF is wasted — 717.2c).
			events.append_array(_do_combat_conclusion(state, db))
		"packets":
			if not state.pending_prevention_deferred.is_empty():
				var group: Dictionary = state.pending_prevention_deferred.pop_front()
				events.append_array(_apply_packet_group(state, db, group))
			events.append_array(_open_or_apply_next_group(state, db))
	return events


# drain_heal_per_damage:N — paired with a deal_damage_to_target segment
# (Steal Essence): the casting hero heals N for each damage actually dealt.
static func _drain_heal_per_damage(def: CardDef) -> int:
	for segment in def.effects.split("|"):
		var parts := segment.strip_edges().split(":")
		if parts[0] == "drain_heal_per_damage":
			return int(parts[1]) if parts.size() > 1 else 1
	return 0


# exhaust_deal_damage:AMOUNT:DMG_TYPE — paired with an exhaust_target segment
# (Intercept `dark_portal_121`, 1, Instant Ability — Fury, Warrior: "Exhaust
# target hero or ally, and your hero deals 1 melee damage to it"). A bare
# rider on the exhaust, unconditional (no "if" gate — contrast Waylay's
# stealth-only damage on the same segment). Returns [amount, dmg_type] or an
# empty array when the def carries no such rider.
static func _exhaust_deal_damage_spec(def: CardDef) -> Array:
	for segment in def.effects.split("|"):
		var parts := segment.strip_edges().split(":")
		if parts[0] == "exhaust_deal_damage" and parts.size() > 2:
			return [int(parts[1]), parts[2]]
	return []


# discard_per_damage:N — paired with a deal_damage_to_target segment (Mind Spike,
# Mind Blast) or an activated_power:deal_damage_to_target power (Dark Cleric
# Ismantal): the DAMAGED character's controller discards N cards for each damage
# actually dealt. Reuses the pending-discard machinery (choose_discard).
static func _discard_per_damage(def: CardDef) -> int:
	for segment in def.effects.split("|"):
		var parts := segment.strip_edges().split(":")
		if parts[0] == "discard_per_damage":
			return int(parts[1]) if parts.size() > 1 else 1
	return 0


# Sets up a pending discard for the controller of a character that was just dealt
# `dmg_events` worth of damage. `per` cards per damage point. No-op if the
# controller's hand is empty. Returns the events to append (the choice-opened).
# AI scores these cards for the damage only, not the discard — see
# data/rules_deviations.md "Mind Spike / Mind Blast / Dark Cleric Ismantal".
static func _apply_discard_per_damage(state: GameState, target_id: String,
		dmg_events: Array, per: int) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if per <= 0:
		return events
	var dealt := 0
	for de in dmg_events:
		if (de as GameEvent).event_type == "damage_dealt":
			dealt += int((de as GameEvent).payload.get("amount", 0))
	if dealt <= 0:
		return events
	var t_card := state.get_card(target_id)
	if not t_card:
		return events
	var discarder: String = t_card.controller
	var count := dealt * per
	if state.cards_in_zone(discarder + "_hand").is_empty():
		return events
	state.pending_discard_player = discarder
	state.pending_discard_count  = count
	events.append(GameEvent.discard_choice_opened(discarder, count, "card_effect"))
	return events


static func _has_effect_flag_prefix(def: CardDef, prefix: String) -> bool:
	for segment in def.effects.split("|"):
		if segment.strip_edges().split(":")[0] == prefix:
			return true
	return false


# Leftover prevention pool expires once its packet has landed (excess DEF is
# wasted — 717.2c).
static func _clear_damage_prevention(state: GameState) -> void:
	for pid in state.players:
		var ps := state.players[pid] as PlayerState
		if ps:
			ps.damage_prevention = 0


# ── Ally activated power — validation ─────────────────────────────────────────

static func _can_use_ally_power(state: GameState, action: PendingAction,
		db = null) -> bool:
	# Requires priority and action phase. A non-empty chain is allowed: activated ally
	# powers are instant-speed (rule 701.3) and may respond to something already on the
	# chain (e.g. Freya Lightsworn healing in response to Ta'zo's damage power).
	# No "turn_player" restriction either — ally powers without "use only on your turn"
	# work on either player's turn (e.g. Grimdron blocking in an opponent's window).
	# Powers are instant-speed (rule 701): usable in ANY priority window, not only
	# the action phase. Do NOT gate on state.phase here — that wrongly blocked
	# powers during the ready/draw/end priority windows (e.g. Kavai during the
	# opponent's ready step). "Use only on your turn" narrows the TURN and nothing
	# else (701.1); only the printed *Basic* keyword (701.1a) would add the phase
	# and empty-chain gates, and no card in the pool has it.
	if state.priority_player != action.source_player:
		return false
	var card_id: String = action.params.get("card_id", "")
	var card := state.get_card(card_id)
	if not card or card.controller != action.source_player:
		return false
	var zone := state.zones.get(card.zone_id) as Zone
	# Allies use their power from the ally row; equipment (e.g. Mooncloth Robe)
	# from the hero row. Both are validated through this same path.
	if not zone or not (zone.zone_type in ["ally_row", "hero_row"]):
		return false
	if not db:
		return false
	# The SOURCE's own power, read off the effective def (700.3: a card that has
	# lost its powers has no activated power to use) — or, for a hero with none
	# of its own, one a friendly in-play card grants it (Field Repair Bot 74A).
	var def := power_source_def(state, card.instance_id, db)
	# Blessing of Wisdom: a power GRANTED by an attachment, named explicitly on
	# the action (`granted_by`) so the host's own printed power and the granted
	# one stay two distinct choices. The grant must be live at announcement.
	if str(action.params.get("granted_by", "")) != "":
		if not attachment_grants_power_to(state, action.params.get("granted_by", ""),
				card.instance_id, db):
			return false
		def = action_power_def(state, action.params, db)
	if not def:
		return false
	var ap := _ally_activated_power(def)
	if ap.is_empty():
		return false
	# "Use only on your turn" (e.g. Acolyte Demia) — the shared turn-player gate,
	# same convention as hero powers and quests. Per rule 701.1 this restricts the
	# TURN ONLY: the power stays instant-speed, so it is still legal in a combat
	# window and in response to a link on the chain. See requires_turn_player.
	if requires_turn_player(def):
		if state.turn_player != action.source_player:
			return false
	# "Use only if your hero has no damage on it" (Clarity of Thought). A use
	# restriction like the turn gate above: checked HERE and nowhere else, so
	# damage taken while the link waits doesn't fizzle it. The hero is the
	# ACTION's controller's, read live — so it also darks the highlight probe
	# while the hero is damaged. See requires_hero_undamaged.
	if requires_hero_undamaged(def):
		var cu_hero := state.get_hero(action.source_player)
		if cu_hero == null or cu_hero.damage_taken > 0:
			return false
	var extra_cost_str: String = ap.get("extra_cost", "")
	var once_per_turn: bool = power_has_extra_cost(extra_cost_str, "once_per_turn")
	# put_damage_self (e.g. Acolyte Demia) has no [Activate] tap symbol either —
	# its cost is just the resource + self-damage, so it's a plain payment power
	# (701.2), not an activated power (701.3). No summoning sickness, no exhaust.
	var no_activate_symbol: bool = _power_has_no_activate_symbol(extra_cost_str)
	if once_per_turn:
		# No [Activate] tap symbol on this power (rule 701.3/3216): it isn't gated
		# by summoning sickness or the card's exhausted state, only by its own
		# printed "once per turn" text.
		if card.used_this_turn:
			return false
	elif not no_activate_symbol:
		# Rule 701.3: summoning sickness applies to activated powers for allies.
		# Equipment are not characters and never carry summoning sickness, so this
		# only ever gates allies (equipment never sets just_summoned).
		if card.just_summoned:
			return false
		if card.is_exhausted:
			return false
	var ap_x := int(action.params.get("x_value", 0))
	var skip_x: bool = action.params.get("_skip_target_check", false)
	# Seva Shadowdancer's X is a FREE choice — the price AND the heal — unlike
	# "Chipper" Ironbane's and Staff of Dominance's, which are derived from the
	# target's printed cost. So it needs a floor of its own, and the floor is 1:
	# X = 0 is a legal announcement by the printed card and simply heals nothing,
	# but a power that costs and does nothing is never a play a person means to
	# make. See data/rules_deviations.md "Seva Shadowdancer". The no-target
	# highlight probe asks affordability at X = 1 (the hand X-cost convention),
	# since it runs before any X has been chosen.
	if power_x_is_free(ap):
		if skip_x:
			ap_x = max(ap_x, 1)
		elif ap_x < 1:
			return false
	if state.get_available_resources(action.source_player) < power_resource_cost(ap, ap_x):
		return false
	# Extra, card-specific costs baked into the power (e.g. Mooncloth Robe also
	# exhausts your hero). If the hero can't pay, the power can't be used.
	if not _can_pay_extra_power_cost(state, action.source_player, ap.get("extra_cost", ""), db):
		return false
	# Targeted effects require a valid in-play target. `_skip_target_check` (used
	# by has_any_legal_play / highlight probes, mirroring the instant/quest
	# no-target-check helpers) validates everything EXCEPT the specific target,
	# since the target is picked interactively after the power is chosen.
	var skip_target: bool = action.params.get("_skip_target_check", false)
	var targets_kind: String = ap.get("targets", "")
	# Two-pick powers (Gertha, The Old Crone: destroy_ally; Besh'iah:
	# destroy_ability). Beyond the power's own destroy target (validated by the
	# kind-specific blocks below), the sacrifice_ally cost picks one of the source
	# player's OWN allies, named separately in sacrifice_id — Bizzik, whose
	# sacrifice IS his only target, rides target_id instead and doesn't reach this
	# branch. Required at submission; the no-target probe omits it, like the
	# destroy target itself. The gate is the COST, not the effect, so the two
	# cards share it and a future sacrifice power inherits it.
	if power_sacrifice_is_separate(ap) and not skip_target:
		var sac_id: String = action.params.get("sacrifice_id", "")
		var sac_card := state.get_card(sac_id)
		if not _is_ally(state, sac_id) or not sac_card \
				or sac_card.controller != action.source_player:
			return false
		# Mustang Sally: "Destroy an ally in your party OTHER THAN Mustang Sally".
		if power_has_extra_cost(ap.get("extra_cost", ""), "sacrifice_not_self") \
				and sac_id == card_id:
			return false
	# The no-target probe: with `sacrifice_not_self` the party must hold some
	# ally besides the source to pay with.
	if power_sacrifice_is_separate(ap) and skip_target \
			and power_has_extra_cost(ap.get("extra_cost", ""), "sacrifice_not_self"):
		var other_sac := false
		for o in state.cards_in_zone(action.source_player + "_ally_row"):
			if o.instance_id != card_id:
				other_sac = true
				break
		if not other_sac:
			return false
	# Graveyard-card-targeted powers (Ophelia Barrows: graveyard_ally / Field
	# Repair Bot 74A: graveyard_equipment): even the no-target probe requires a
	# legal candidate in some graveyard (per the card's paired requirement
	# segment); a chosen target must be one of them.
	if targets_kind in ["graveyard_ally", "graveyard_equipment"]:
		var gy_req := get_graveyard_search_requirement(def)
		if gy_req.is_empty():
			return false
		var gy_cands := get_graveyard_search_candidates(state, action.source_player, gy_req, db)
		if gy_cands.is_empty():
			return false
		if skip_target:
			return true
		return action.params.get("target_id", "") in gy_cands
	# Kavai the Wanderer: "Destroy target ability or equipment." Even the
	# no-target probe requires at least one in-play candidate of either kind
	# (no false green with nothing to destroy).
	if targets_kind == "ability_or_equipment":
		var d_cands := get_destroy_kind_candidates(state, db, "ability") \
			+ get_destroy_kind_candidates(state, db, "equipment")
		if d_cands.is_empty():
			return false
		# "Chipper" Ironbane: X must equal the target's printed cost, so the
		# no-target probe needs a candidate the player can actually AFFORD —
		# otherwise he'd stay green with only an unpayable target on the board.
		if bool(ap.get("cost_x", false)):
			var avail := state.get_available_resources(action.source_player)
			var any_affordable := false
			for cid in d_cands:
				var c_card := state.get_card(cid)
				var c_def := db.get_def(c_card.card_def_id) as CardDef if c_card else null
				if c_def and printed_cost(c_def) <= avail:
					any_affordable = true
					break
			if not any_affordable:
				return false
		if skip_target:
			return true
		var d_tid: String = action.params.get("target_id", "")
		if not power_cost_matches_target(ap, state, d_tid, ap_x, db):
			return false
		return d_tid in d_cands and _is_legal_target(state, d_tid, db, false, action.source_player)
	# Lafiel ("Destroy target ability") / Moira Darkheart ("Destroy target armor
	# or weapon" — exactly the equipment pool, since every Equipment card is one
	# or the other). Same shape one kind narrower; the no-target probe still
	# requires an in-play candidate of that kind. No Purge-style friendly-
	# attachment exclusion on `ability` — neither printed text has that clause.
	if targets_kind in ["ability", "equipment"]:
		var a_cands := get_destroy_kind_candidates(state, db, targets_kind)
		if a_cands.is_empty():
			return false
		if skip_target:
			return true
		var a_tid: String = action.params.get("target_id", "")
		return a_tid in a_cands and _is_legal_target(state, a_tid, db, false, action.source_player)
	# Milo the Unmerciful ("[Activate] -> Exhaust target armor"): the armor
	# destroy-kind pool reused as an activated-power target kind. Either party's
	# armor is legal (no "opposing" clause, same as Sunder Armor / Gartok), and
	# even the no-target probe requires an armor candidate to exist anywhere —
	# no false green with nothing to exhaust.
	if targets_kind == "armor":
		var arm_cands := get_destroy_kind_candidates(state, db, "armor")
		if arm_cands.is_empty():
			return false
		if skip_target:
			return true
		var arm_tid: String = action.params.get("target_id", "")
		return arm_tid in arm_cands and _is_legal_target(state, arm_tid, db, false, action.source_player)
	# Lhurg Venomblade ("[Activate] -> Destroy target exhausted ally"): Coup de
	# Grâce's pool as an activated-power target kind, sharing its predicate. Even
	# the no-target probe requires an exhausted ally to exist somewhere (either
	# party) — no false green with nothing to kill.
	if targets_kind == "exhausted_ally":
		if not _any_exhausted_ally(state, db):
			return false
		if skip_target:
			return true
		return _is_exhausted_ally(state, action.params.get("target_id", ""), db)
	# Wyneth Harridan ("[Activate] -> Destroy target Undead ally"): the same
	# shape with a RACE filter instead of a state one. The probe requires an
	# Undead ally to exist somewhere (either party) — no false green.
	if targets_kind == "undead_ally":
		if not _any_undead_ally(state, db):
			return false
		if skip_target:
			return true
		return _is_undead_ally(state, action.params.get("target_id", ""), db)
	# Avanthera: "(1) -> If Avanthera is in combat, remove her from combat."
	# The "if" clause is a legality gate on USING the power, not a condition
	# checked at resolution — and rule 602.3b is what it means: a character is in
	# combat only while there is an opposing attacker or defender, which per
	# 602.1 ("becomes an attacker ... but is NOT YET in combat (602.3)") begins
	# as the DEFEND window opens. So the attack window is deliberately excluded;
	# see is_in_combat(). Non-targeted, so the highlight probe reaches this too
	# and she goes dark whenever the power would do nothing.
	if String(ap.get("effect", "")) == "remove_self_from_combat" \
			and not is_in_combat(state, card_id):
		return false
	# An "ally"-kind power needs an ally in play to point at — a hero is never a
	# legal target for one, so on a board with no ally the no-target highlight
	# probe must go dark rather than green (Lynda Steele, Gertha, Augustus).
	# "hero_or_ally" needs no such gate: a hero is always in play.
	if targets_kind == "ally" and not _any_legal_ally_target(state, db):
		return false
	# Mustang Sally (`target_cost_max:4` rider on a destroy_ally power): the
	# printed-cost band of Trophy Kill / Prey on the Weak. The probe needs an
	# ally inside the band; a real announce needs the target inside it.
	if targets_kind == "ally" and not destroy_cost_band(def).is_empty():
		if skip_target:
			var band_hit := false
			for pid in state.players:
				for b_ally in state.cards_in_zone(pid + "_ally_row"):
					if _destroy_cost_band_ok(state, def, b_ally.instance_id, db) \
							and _is_legal_target(state, b_ally.instance_id, db, false, action.source_player):
						band_hit = true
			if not band_hit:
				return false
		elif not _destroy_cost_band_ok(state, def, action.params.get("target_id", ""), db):
			return false
	# A "friendly_ally" power needs an ally in the SOURCE PLAYER's own party to
	# point at. On an ALLY body (Bizzik, Katsin) the pool is never empty while
	# the source is in play, so this never bit before — but on EQUIPMENT
	# (Emerald-Scale Greaves) an empty party is perfectly possible, and without
	# this the card would stay green with nothing to ready.
	if targets_kind == "friendly_ally":
		var any_friendly := false
		for f_ally: CardInstance in state.cards_in_zone(action.source_player + "_ally_row"):
			if _is_legal_target(state, f_ally.instance_id, db, false, action.source_player):
				any_friendly = true
				break
		if not any_friendly:
			return false
	# Staff of Dominance: "Gain control of target ally with cost X." As with
	# "Chipper" Ironbane, X is not a free choice — it must equal the target's
	# PRINTED cost, so the power is really "pick an ally you can afford, then pay
	# its cost". The no-target highlight probe therefore also needs an AFFORDABLE
	# candidate to exist, or the card would stay lit with only unpayable allies
	# on the board.
	if targets_kind == "ally" and bool(ap.get("cost_x", false)):
		var avail_x := state.get_available_resources(action.source_player)
		if skip_target:
			for pid in state.players:
				for enemy in state.cards_in_zone(pid + "_ally_row"):
					var e_def := db.get_def(enemy.card_def_id) as CardDef
					if e_def and printed_cost(e_def) <= avail_x \
							and _is_legal_target(state, enemy.instance_id, db, false, action.source_player):
						return true
			return false
		if not power_cost_matches_target(ap, state,
				action.params.get("target_id", ""), ap_x, db):
			return false
	if skip_target:
		return true
	# Soul Link: "Put 1 damage on AN ALLY in your party" — a CHOICE, not a target
	# (the printed text says "an ally", not "target ally"), so rule 706 does not
	# apply: an Untargetable ally in your own party is perfectly choosable, and
	# nothing is announced for an opponent to answer with a 4217 fizzle. The pool
	# is the source player's own ally_row read live, totems included (305.3a).
	# Kept as its own kind rather than as a flag on `friendly_ally`, so a card
	# that really does say "target ally in your party" (Into the Fray, Bizzik)
	# keeps the 706 check it is entitled to.
	if targets_kind == "chosen_friendly_ally":
		var chosen_id: String = action.params.get("target_id", "")
		var chosen := state.get_card(chosen_id)
		return _is_ally(state, chosen_id) and chosen != null \
			and chosen.controller == action.source_player
	if targets_kind in ["hero_or_ally", "ally", "friendly_ally"]:
		var target_id: String = action.params.get("target_id", "")
		if not _is_legal_target(state, target_id, db, false, action.source_player):
			return false
		# Every one of these kinds is a CHARACTER target — an in-play ability or
		# equipment is never legal, whatever zone it happens to sit in.
		if not _is_hero_or_ally(state, target_id, db):
			return false
		# "ally" powers (Elder Moorf buff, Augustus destroy) may only target
		# allies, not heroes. "friendly_ally" (Bizzik's sacrifice cost) further
		# requires the ally be in the source player's own party.
		if targets_kind in ["ally", "friendly_ally"] and not _is_ally(state, target_id):
			return false
		if targets_kind == "friendly_ally":
			var t_card := state.get_card(target_id)
			if not t_card or t_card.controller != action.source_player:
				return false
	elif targets_kind == "hero_or_ally_two":
		# Hierophant Caydiem: damage target_id, heal a different heal_target_id
		# (rule 706.1 — "another target" can't repeat the first).
		var target_id2: String = action.params.get("target_id", "")
		var heal_target_id: String = action.params.get("heal_target_id", "")
		for hid in [target_id2, heal_target_id]:
			if not _is_legal_target(state, hid, db, false, action.source_player) \
					or not _is_hero_or_ally(state, hid, db):
				return false
		if heal_target_id == target_id2:
			return false
	return true


# Rule 602.3b: "An attacker or defender is IN COMBAT while there's an opposing
# attacker or defender." Being an attacker is NOT enough — 602.1 is explicit
# that a proposed attacker "becomes an attacker, and starts attacking, but is
# not yet in combat (602.3)". Both combatants enter combat together as the
# defend window opens, so this is true exactly while that window is up and both
# sides are still present (something removed from combat by 602.4 clears its
# slot, and the survivor stops being in combat with it).
#
# The ONE read behind Avanthera's power — its legality gate, the highlight
# probe and the AI hook all ask it, so they cannot disagree about when she is
# in combat.
static func is_in_combat(state: GameState, card_id: String) -> bool:
	if card_id == "" or not state.combat_defend_window:
		return false
	if state.combat_attacker == "" or state.combat_defender == "":
		return false
	return card_id == state.combat_attacker or card_id == state.combat_defender


# Whether an in-play card sits in an ally row (i.e. is an ally on the board).
static func _is_ally(state: GameState, card_id: String) -> bool:
	var card := state.get_card(card_id)
	if not card:
		return false
	var zone := state.zones.get(card.zone_id) as Zone
	return zone != null and zone.zone_type == "ally_row"


# Whether a power's extra cost token can currently be paid.
static func _can_pay_extra_power_cost(state: GameState, player_id: String,
		extra_cost: String, db = null) -> bool:
	for entry in power_extra_costs(extra_cost):
		if not _can_pay_one_extra_power_cost(state, player_id, entry, db):
			return false
	return true


# One `+`-separated token of the EXTRACOST field (see power_extra_costs).
static func _can_pay_one_extra_power_cost(state: GameState, player_id: String,
		entry: String, db = null) -> bool:
	var token := entry.split(":")[0]
	match token:
		"", null:
			return true
		"exhaust_hero":
			var ps := state.players.get(player_id) as PlayerState
			var hero_id: String = ps.hero_instance_id if ps else ""
			if hero_id == "":
				return false
			var hero := state.get_card(hero_id)
			return hero != null and not hero.is_exhausted
		"put_damage_self", "activate_put_damage_self":
			# Rule 405.3: damage put on a character can't exceed its remaining
			# health, but it CAN be exactly fatal — always payable while the
			# source is in play (checked by the caller). activate_put_damage_self
			# (Kena Shadowbrand) is the same self-damage cost but keeps the
			# [Activate] tap symbol (the source also exhausts).
			return true
		"rfg_allies":
			# Augustus Corpsemonger: remove N ally cards in your graveyard from
			# the game. Payable only if the graveyard holds at least N of them.
			var need := int(entry.split(":")[1]) if entry.split(":").size() > 1 else 0
			return _count_graveyard_allies(state, player_id, db) >= need
		"put_damage_ally":
			# Soul Link: put 1 damage on an ally in your party as a cost. Rule
			# 405.3 — the damage can be exactly fatal, so ANY ally you control
			# can pay it; only an empty party makes the power unusable. Which
			# ally is the power's own chosen_friendly_ally pick — a choice, not
			# a target, so an Untargetable ally of yours can pay it.
			return not state.cards_in_zone(player_id + "_ally_row").is_empty()
		"sacrifice_ally":
			# Bizzik Sparkcog: destroy an ally in your party as a cost. Payable
			# while you control at least one ally (Bizzik himself qualifies).
			return not state.cards_in_zone(player_id + "_ally_row").is_empty()
		"sacrifice_self", "activate_sacrifice_self":
			# Kavai the Wanderer / Staff of Dominance: destroy the power's source
			# itself as a cost. Always payable while the source is in play
			# (checked by the caller).
			return true
	return true


# Count ally cards sitting in player_id's graveyard (Augustus Corpsemonger cost).
static func _count_graveyard_allies(state: GameState, player_id: String, db) -> int:
	var n := 0
	if not db:
		return 0
	for card in state.cards_in_zone(player_id + "_graveyard"):
		var def := db.get_def(card.card_def_id) as CardDef
		# 305.3a — a Totem card in a graveyard is an ally card.
		if is_ally_card_def(def):
			n += 1
	return n


# ── Ally activated power — resolution ─────────────────────────────────────────

static func _resolve_use_ally_power(state: GameState, action: PendingAction,
		db = null) -> Array[GameEvent]:
	var card_id: String = action.params.get("card_id", "")
	var card := state.get_card(card_id)
	if not card:
		return [GameEvent.make("action_fizzled",
			{"action_type": "use_ally_power", "reason": "card_not_found"})]
	var def := action_power_def(state, action.params, db)
	if not def:
		return []
	var ap := _ally_activated_power(def)
	if ap.is_empty():
		return []

	var events: Array[GameEvent] = []
	# EVERY cost of this power was paid at ANNOUNCEMENT (rule 707.1e), on chain
	# entry: the resource cost, the [Activate] tap symbol, the once-per-turn mark
	# and the exhaust_hero extra cost in _pay_activate_costs, and the
	# sacrifice-style costs (sacrifice_self, sacrifice_ally, put_damage_self,
	# put_damage_ally, rfg_allies) in _pay_sacrifice_costs. NOTHING is paid here.
	#
	# So the source is frequently ALREADY GONE by now — a sacrifice_self power
	# destroyed it as it was announced. That is why this function has no
	# is_in_play guard on the source: per 707.3 an effect exists independently of
	# its source, so the link resolves in full either way.
	#
	# Mezzik Darkspark's X was captured as the sacrifice died and rides the action.
	var sac_atk: int = int(action.params.get("_sac_atk", 0))
	events.append(GameEvent.make("ally_power_used",
		{"ally_id": card_id, "player": action.source_player,
			"target_id": action.params.get("target_id", "")}))

	match ap.get("effect", ""):
		"draw":
			var n: int = int(ap.get("amount", 1))
			for _i in n:
				events.append_array(_draw_one(state, card.controller, db))
		"hero_grant_keyword":
			# Moonstrider Boots: "(1), [Activate] -> Your hero has stealth this
			# turn." Warrax's timed keyword grant reached from an EQUIPMENT
			# activated power instead of from a hero flip, and that is the whole
			# difference: the Buff is identical (stat "grant_<kw>", duration
			# turns:1, read by the ONE _has_keyword funnel, so 602.2a's stealth
			# gate at the top of get_legal_protectors needed no combat code), and
			# the end-of-turn sweep gives "this turn" for free -- correct even
			# when used on the OPPONENT's turn.
			#
			# Non-targeted and choiceless -- the card names "your hero", which is
			# always in play -- so nothing is announced, 706 Untargetable is
			# irrelevant, and it can never fizzle. Per 707.3 the source is not
			# re-checked either: destroying the boots in the response window does
			# NOT take the grant back.
			#
			# "Your hero" is the LINK's controller (action.source_player, pinned
			# at announcement), deliberately never re-read off the source card --
			# an effect belongs to whoever controlled its source when it was
			# created, so neither a dead source (707.3) nor one that changed
			# control mid-chain (401.3) may move the grant to another player's
			# hero.
			#
			# The KEYWORD rides the DMG_TYPE slot (field 4) -- the power
			# grammar's existing string argument -- so no new field was needed
			# and AMOUNT stays an int for every other power.
			var hgk_kw: String = str(ap.get("dmg_type", "")).strip_edges()
			var hgk_ps := state.players.get(action.source_player) as PlayerState
			var hgk_hero_id: String = hgk_ps.hero_instance_id if hgk_ps else ""
			var hgk_hero := state.get_card(hgk_hero_id)
			if hgk_kw != "" and hgk_hero:
				hgk_hero.active_buffs.append(Buff.make(
					"hero_grant_" + hgk_kw, hgk_hero_id,
					"grant_" + hgk_kw, 1, "turns", 1))
				events.append(GameEvent.keyword_granted(
					hgk_hero_id, hgk_kw, card_id))
		"next_ability_cost_mod", "next_pet_cost_mod":
			# Jar Soul's "next Pet" is the same grant with the filter "Pet"
			# (an Ally whose subtype is Pet — GameState.discount_type_matches).
			# Magiskull Cuffs: "[Activate] -> You pay (1) less to play your next
			# ability this turn." Nature's Swiftness' one-shot, player-wide,
			# this-turn discount reached from an [Activate] tap power instead of
			# from a hand card, and RESTRICTED to Ability cards — so it lives on
			# the same PlayerState pair (next_card_cost_mod plus the type filter
			# next_card_cost_mod_type) and is read in the same one choke point,
			# GameState.get_play_cost, which every cost path already goes through
			# (affordability gating, payment, refund, the AI's cost math, the
			# router's preview).
			#
			# The TYPE is a filter on BOTH ends: a non-ability play neither
			# benefits from the grant nor consumes it (see submit_action), so the
			# grant waits for the next ABILITY or expires with the turn. "Ability"
			# is the parsed CardDef.card_type, so an INSTANT Ability counts (its
			# type line parses to Ability) while an ally, equipment or quest never
			# does.
			#
			# The AMOUNT is printed as a positive "pay (1) less" and stored as the
			# negative delta the discount field holds. Forward-looking like every
			# grant of this shape: abilities already played this turn are past.
			# The BEST (largest) discount wins if granted twice; they don't stack,
			# each grant being about "your next ability". Nothing is announced, so
			# 706 is irrelevant and the power can never fizzle.
			var nac_amt: int = -abs(int(ap.get("amount", 1)))
			var nac_ps := state.players.get(card.controller) as PlayerState
			if nac_ps and nac_amt != 0:
				if nac_amt < nac_ps.next_card_cost_mod:
					nac_ps.next_card_cost_mod = nac_amt
					nac_ps.next_card_cost_mod_type = \
						"Pet" if ap.get("effect", "") == "next_pet_cost_mod" else "Ability"
				events.append(GameEvent.next_card_discount_gained(
					card.controller, nac_amt))
		"hand_to_deck_draw":
			# Ilandre Moonspear: "[Activate] → Put your hand on the bottom of
			# your deck, then draw that many cards." Same effect as Crown of the
			# Earth's reward mode; the count is taken from the hand at
			# resolution, so a hand emptied in response makes it a no-op.
			events.append_array(_hand_to_deck_draw(state, card.controller, db))
		"discard_opponent":
			# Hypnotic Blade: "Target player discards a card." The target is
			# auto-chosen as the opponent (discarding yourself is never useful in
			# a duel — see data/rules_deviations.md "Hypnotic Blade"). Reuses the
			# Mias the Putrid pending-discard machinery.
			var disc_n: int = int(ap.get("amount", 1))
			var disc_opp := _other_player(state, card.controller)
			if not state.cards_in_zone(disc_opp + "_hand").is_empty():
				state.pending_discard_player = disc_opp
				state.pending_discard_count  = disc_n
				events.append(GameEvent.discard_choice_opened(disc_opp, disc_n, "card_effect"))
		"gain_control_ally":
			# Staff of Dominance: "(X), [Activate], Destroy Staff of Dominance ->
			# Gain control of target ally with cost X."
			#
			# PERMANENT control (401.3), unlike Helwen's and Nyn'jah's borrowed
			# links: the printed text names no sustaining condition, and the staff
			# destroys itself paying for it, so there is nothing left to hang a
			# condition on. No stolen_by / stolen_condition here — nothing will
			# ever hand this ally back.
			#
			# The ally moves to the new controller's ally row and is newly under
			# their control, so it is summoning sick and can't attack this turn;
			# ownership never changes, so it still reaches its OWNER's graveyard
			# when destroyed (415.9d) and a Pet counts against the NEW
			# controller's capacity (the move queues that check).
			var gc_target: String = action.params.get("target_id", "")
			# 706 / 4217 re-check: an ally destroyed, bounced or made Untargetable
			# in the response window fizzles the steal — and the staff is destroyed
			# either way, since the cost was paid above.
			if not _is_legal_target(state, gc_target, db, false, action.source_player) \
					or not _is_ally(state, gc_target):
				return events
			var gc_ally := state.get_card(gc_target)
			if gc_ally.controller == action.source_player:
				return events   # already ours — legal, and a waste of the staff
			var gc_old := gc_ally.controller
			gc_ally.controller    = action.source_player
			gc_ally.just_summoned = true
			events.append_array(GameLogic.move_card(
				state, gc_target, action.source_player + "_ally_row"))
			events.append(GameEvent.control_changed(gc_target, gc_old, action.source_player))
		"control_ally_while_exhausted":
			# Helwen: "[Activate] -> While Helwen remains exhausted, you control
			# target ally." The [Activate] tap symbol exhausted her at
			# ANNOUNCEMENT (412.2), so the "while exhausted" condition is already
			# true when this resolves — and per 401.3 the ally moves to the new
			# controller's ally row and is newly under their control (summoning
			# sick, so it can't attack the turn it changes hands).
			#
			# Borrowed control is a LINK, not a permanent flip: Nyn'jah's
			# stolen_by / stolen_ids relationship with a stricter condition
			# (stolen_condition "source_exhausted"), re-checked by
			# GameLogic._check_borrowed_control after every zone move AND after
			# every ready. So control returns to the OWNER the moment Helwen
			# readies, leaves play by any route, or stops sharing a controller
			# with what she took.
			var hw_target: String = action.params.get("target_id", "")
			var hw_thief := state.get_card(card_id)
			# 706 / 4217 re-check: an ally destroyed, bounced, made Untargetable
			# or already taken over in the response window fizzles the steal.
			if not _is_legal_target(state, hw_target, db, false, action.source_player) \
					or not _is_ally(state, hw_target):
				return events
			if not hw_thief or not state.is_in_play(card_id):
				return events   # 709.2c — no party to take it into
			# Readied in response (Galway, Dragonkin Menace): "while Helwen
			# remains exhausted" is already false, so there is no window in which
			# control could be held. 709.2c — as much as possible happens, and
			# that is nothing.
			if not hw_thief.is_exhausted:
				return events
			var hw_ally := state.get_card(hw_target)
			if hw_ally.controller == hw_thief.controller:
				return events   # already ours: nothing to change (a legal, wasted use)
			var hw_old := hw_ally.controller
			hw_ally.controller      = hw_thief.controller
			hw_ally.just_summoned   = true
			GameLogic.set_borrowed_control(state, hw_target, card_id, "source_exhausted")
			events.append_array(GameLogic.move_card(
				state, hw_target, hw_thief.controller + "_ally_row"))
			events.append(GameEvent.control_changed(hw_target, hw_old, hw_thief.controller))
			# The stolen ally may be a Pet — it counts against the NEW
			# controller's pet capacity exactly as if one had entered play. The
			# move above queued the check; the drain at the end of this
			# resolution's pass_priority opens the choice.
		"graveyard_to_hand_ally", "graveyard_to_hand_equipment":
			# Medoc Spiritwarden: "[Activate] -> Put target ally card from your
			# graveyard into your hand." Call the Spirit's fetch on a repeatable
			# body, and Ophelia Barrows' graveyard-targeted power with the exile
			# swapped for a return to hand. Re-checked at resolution: the card
			# must still be in a graveyard (a card exiled by Cannibalize /
			# Ophelia in the response window fizzles the fetch, and the tap is
			# still spent). "YOUR graveyard" is enforced by the paired
			# `graveyard_to_hand:Ally:1:1:own` requirement segment at
			# announcement, and re-asserted here off the LINK's controller
			# (action.source_player) rather than off the source card — an
			# effect belongs to whoever controlled its source when it was
			# created, so neither a dead source (707.3) nor one that changed
			# control mid-chain may move the fetch to another player's hand.
			#
			# Field Repair Bot 74A ("...graveyard into your hand") shares the
			# exact same resolution — it is granted to the hero (see
			# power_source_def / hero_grants_only), with `graveyard_to_hand:
			# Equipment:1:1:own` as its own paired requirement segment, and the
			# card type filter has already done its job by candidate time.
			var g2h_tid: String = action.params.get("target_id", "")
			var g2h_card := state.get_card(g2h_tid)
			# "YOUR graveyard" is the zone, checked exactly the way
			# get_graveyard_search_candidates builds the pool (by zone id, not by
			# the owner field) so the announce gate and this re-check can never
			# disagree about what was legal.
			if g2h_card and g2h_card.zone_id == action.source_player + "_graveyard":
				events.append_array(GameLogic.move_card(
					state, g2h_tid, action.source_player + "_hand"))
		"look_top_card_to_graveyard":
			# Gustaf Trueshot: "(1) -> Look at the top card of your deck. You may
			# put it into your graveyard." Track Humanoids' look with the
			# destination changed, so it shares the whole choice point (see
			# choose_track_placement) — pending_track_look_dest is the only
			# difference. LOOKING IS NOT A DRAW (410.6b): nothing calls
			# draw_one, so an empty deck opens no choice at all and this can
			# never deck its controller. WHICH card is looked at is read at
			# RESOLUTION (709.2b), so a draw or a mill in the response window
			# changes what the controller sees.
			var gt_deck := state.zones.get(action.source_player + "_deck") as Zone
			if gt_deck and not gt_deck.card_ids.is_empty():
				state.pending_track_look_player  = action.source_player
				state.pending_track_look_card_id = gt_deck.card_ids[0]
				state.pending_track_look_dest    = "graveyard"
				events.append(GameEvent.track_look_opened(
					action.source_player, gt_deck.card_ids[0], "graveyard"))
		"look_top_card_to_hand":
			# Gift of the Elven Magi: "Look at the top card of your deck. If it's
			# an ability card, you may reveal it and put it into your hand."
			# Gustaf Trueshot's look with a third destination, so it shares the
			# whole choice point (see choose_track_placement) — the only
			# card-specific part is the ABILITY GATE, and that lives in
			# track_look_take_allowed so the open, the AI and the re-check inside
			# choose_track_placement can never disagree about what is takeable.
			#
			# The choice opens even when the top card is NOT an ability (the
			# reveal-pick convention — Overseer Oilfist): the LOOK is most of what
			# was paid for, so the player still sees the card and acknowledges with
			# a decline. LOOKING IS NOT A DRAW (410.6b): nothing calls draw_one, so
			# an empty deck opens no choice at all and this can never deck its
			# controller. WHICH card is looked at is read at RESOLUTION (709.2b),
			# so a draw or a mill in the response window changes what is seen.
			var gm_deck := state.zones.get(action.source_player + "_deck") as Zone
			if gm_deck and not gm_deck.card_ids.is_empty():
				state.pending_track_look_player  = action.source_player
				state.pending_track_look_card_id = gm_deck.card_ids[0]
				state.pending_track_look_dest    = "hand"
				events.append(GameEvent.track_look_opened(
					action.source_player, gm_deck.card_ids[0], "hand"))
		"rfg_graveyard_ally":
			# Ophelia Barrows: "Remove target ally card in any graveyard from the
			# game. If you do, [she] heals 1 damage from herself." Re-check the
			# target is still in a graveyard at resolution (fizzle otherwise); the
			# self-heal only fires when the removal actually happens ("if you do").
			var gy_tid: String = action.params.get("target_id", "")
			var gy_card := state.get_card(gy_tid)
			var gy_zone: Zone = state.zones.get(gy_card.zone_id) if gy_card else null
			if gy_card and gy_zone and gy_zone.zone_type == "graveyard":
				events.append_array(GameLogic.move_card(state, gy_tid, gy_card.owner + "_rfg"))
				events.append(GameEvent.card_removed_from_game(gy_tid, action.source_player))
				events.append_array(GameLogic.heal(
					state, card_id, int(ap.get("amount", 1)), db, card_id))
		"destroy_ally":
			# Augustus Corpsemonger: "Destroy target ally." Re-check at resolution
			# (rule 706 / glossary 4217) — fizzle if the target left play or
			# became Untargetable after the announce. Lhurg Venomblade narrows the
			# same effect with TARGETS=exhausted_ally, so the re-check tightens to
			# match: an ally that READIED in response fizzles the destroy, exactly
			# as with Coup de Grâce.
			var destroy_id: String = action.params.get("target_id", "")
			var destroy_ok := _is_legal_target(state, destroy_id, db, false, action.source_player) \
					and _is_ally(state, destroy_id)
			if destroy_ok and ap.get("targets", "") == "exhausted_ally":
				destroy_ok = _is_exhausted_ally(state, destroy_id, db)
			# Wyneth Harridan: the race is re-checked too (706 / 4217) — an ally
			# that stopped being Undead, left play or became Untargetable in the
			# response window fizzles the destroy, the tap still spent.
			if destroy_ok and ap.get("targets", "") == "undead_ally":
				destroy_ok = _is_undead_ally(state, destroy_id, db)
			# Mustang Sally: the cost band is re-checked too (706 / 4217).
			if destroy_ok and not _destroy_cost_band_ok(state, def, destroy_id, db):
				destroy_ok = false
			if destroy_ok:
				events.append_array(_destroy_card_trigger(state, destroy_id, card_id, db))
		"destroy_ability_or_equipment":
			# Kavai the Wanderer: "Destroy target ability or equipment." Re-check
			# at resolution (706) — fizzles if the target left play (e.g. an
			# attachment that died with its host, including one attached to Kavai
			# herself, destroyed by her own sacrifice cost above) or became
			# Untargetable after the announce.
			var dae_id: String = action.params.get("target_id", "")
			if _is_legal_target(state, dae_id, db, false, action.source_player) \
					and (_is_in_play_ability(state, dae_id, db) \
						or _is_in_play_equipment(state, dae_id, db)):
				events.append_array(_destroy_card_trigger(state, dae_id, card_id, db))
		"destroy_ability":
			# Lafiel: "2, [Activate] -> Destroy target ability." Re-check at
			# resolution (706 / glossary 4217) — fizzles if the ability left
			# play (e.g. an attachment that died with its host) or became
			# Untargetable after the announce.
			var da_id: String = action.params.get("target_id", "")
			if _is_legal_target(state, da_id, db, false, action.source_player) \
					and _is_in_play_ability(state, da_id, db):
				events.append_array(_destroy_card_trigger(state, da_id, card_id, db))
		"destroy_equipment":
			# Moira Darkheart: "1, Destroy Moira Darkheart -> Destroy target
			# armor or weapon." Re-check at resolution (706 / glossary 4217) —
			# fizzles if the equipment left play or became Untargetable after
			# the announce. Her own sacrifice cost is paid above, so a Moira
			# killed in response no-ops the cost and the destroy still resolves.
			var de_id: String = action.params.get("target_id", "")
			if _is_legal_target(state, de_id, db, false, action.source_player) \
					and _is_in_play_equipment(state, de_id, db):
				events.append_array(_destroy_card_trigger(state, de_id, card_id, db))
		"exhaust_target":
			# Galahandra, Keeper of the Silent Grove: "1, [Activate] -> Exhaust
			# target ally." Re-check at resolution (706): fizzles if the ally
			# left play / became Untargetable. exhaust_card no-ops if already
			# exhausted. Same interrupt role as Exhaustion (azeroth_159), but
			# as a repeatable ally power instead of a one-shot instant.
			# Milo the Unmerciful narrows the same effect to TARGETS=armor — the
			# re-check tightens to match, so armor destroyed or made Untargetable
			# in the response window fizzles the exhaust too.
			var exhaust_id: String = action.params.get("target_id", "")
			var exhaust_ok := _is_legal_target(state, exhaust_id, db, false, action.source_player)
			if exhaust_ok:
				if ap.get("targets", "") == "armor":
					exhaust_ok = _is_armor_equipment(state, exhaust_id, db)
				else:
					exhaust_ok = _is_ally(state, exhaust_id)
			if exhaust_ok:
				events.append_array(GameLogic.exhaust_card(state, exhaust_id))
		"deal_damage_aoe":
			var amount: int = int(ap.get("amount", 0))
			var opp := _other_player(state, card.controller)
			var packets: Array = []
			var opp_ps := state.players.get(opp) as PlayerState
			if opp_ps and opp_ps.hero_instance_id != "":
				packets.append({"source": card_id,
					"target": opp_ps.hero_instance_id, "amount": amount})
			for ally in state.cards_in_zone(opp + "_ally_row"):
				packets.append({"source": card_id,
					"target": ally.instance_id, "amount": amount})
			events.append_array(defer_packets(state, db, packets))
		"destroy_all_named":
			# The Immovable Object / The Unstoppable Force: "Destroy <self> ->
			# Destroy all <weapons|armor> named <NAME>." Non-targeted and
			# mandatory — nothing is announced, so 706 Untargetable is
			# irrelevant — and symmetric: BOTH players' matching cards go, the
			# controller's own included. The self-destroy is the sacrifice_self
			# cost paid just above, so a source killed in response no-ops the
			# cost and this still resolves; the pool is read LIVE here, so a
			# matching card that arrived in the response window is caught and
			# one that left is not. Each destruction goes through
			# _destroy_card_trigger, so on_destroyed triggers fire normally.
			var dn_spec := destroy_named_spec(def)
			for dn_id in get_named_destroy_targets(state, db, dn_spec, card.controller):
				events.append_array(_destroy_card_trigger(state, dn_id, card_id, db))
		"deal_damage_aoe_all":
			# "Your hero deals N <type> damage to each hero and ally."
			# (Ramstein's Lightning Bolts.) Symmetric and non-targeted: it hits
			# BOTH players' heroes and every ally on the board, the controller's
			# own included — so 706 Untargetable is irrelevant (it restricts
			# targets of links). The source is the controller's HERO as printed,
			# not the item, which is what makes it inherit Lionheart Helm's
			# unpreventable aura and feed Cold Blood's "your hero deals damage to
			# an ally" trigger. Not tagged from_ability — an equipment power is
			# not an ability, so Chromatic Cloak doesn't boost it.
			var aoe_all_amount: int = int(ap.get("amount", 0))
			var aoe_ps := state.players.get(card.controller) as PlayerState
			var aoe_hero: String = aoe_ps.hero_instance_id if aoe_ps else ""
			if aoe_hero != "" and aoe_all_amount > 0:
				var aoe_all_packets: Array = []
				# Controller's side first, then the opponent's — a fixed order so
				# sequential prevention points are deterministic.
				for pid in [card.controller, _other_player(state, card.controller)]:
					var side_ps := state.players.get(pid) as PlayerState
					if side_ps and side_ps.hero_instance_id != "":
						aoe_all_packets.append({"source": aoe_hero,
							"target": side_ps.hero_instance_id,
							"amount": aoe_all_amount,
							"dmg_type": str(ap.get("dmg_type", ""))})
					for side_ally in state.cards_in_zone(pid + "_ally_row"):
						aoe_all_packets.append({"source": aoe_hero,
							"target": side_ally.instance_id,
							"amount": aoe_all_amount,
							"dmg_type": str(ap.get("dmg_type", ""))})
				events.append_array(defer_packets(state, db, aoe_all_packets))
		"deal_damage_to_target":
			var amount: int = int(ap.get("amount", 0))
			# Mezzik Darkspark: AMOUNT is the token `sac_atk`, not a number —
			# "X is the ATK of the destroyed ally", captured above as the
			# sacrifice cost was paid. A sacrifice killed in response leaves it
			# at 0, so the power resolves and deals nothing (709.2c).
			if str(ap.get("amount_raw", "")) == "sac_atk":
				amount = sac_atk
			var target_id: String = action.params.get("target_id", "")
			# Rule 706 re-check: fizzle if the target left play or became Untargetable.
			if _is_legal_target(state, target_id, db, false, action.source_player) and amount > 0:
				# WHO deals the damage is printed on the card and is not always
				# the power's source. Mezzik Darkspark says "Mezzik Darkspark
				# deals X shadow damage" (the ALLY is the source); Ritual
				# Sacrifice says "YOUR HERO deals 1 shadow damage", so it carries
				# the `hero_deals_damage` rider and the packet comes from the
				# controller's hero instead. That is not cosmetic: it decides
				# whether Lionheart Helm's unpreventability, World in Flames'
				# fire doubling and Shadowform's typed bonus (all of which
				# require the HERO to be the source) see the packet at all.
				var dmg_source := card_id
				var from_ability := false
				if _has_effect_flag(def, "hero_deals_damage"):
					var dmg_hero := state.get_hero(card.controller)
					if dmg_hero:
						dmg_source = dmg_hero.instance_id
						# Chromatic Cloak's condition is "deal damage with an
						# ABILITY", so the tag follows the SOURCE CARD's type,
						# not the rider — an equipment or ally power that says
						# "your hero deals..." is still not an ability.
						from_ability = def.card_type == "Ability"
				# Packet pipeline — the paired discard_per_damage rider (Dark
				# Cleric Ismantal) travels with the packet.
				events.append_array(defer_packets(state, db, [{
					"source": dmg_source, "target": target_id, "amount": amount,
					"dmg_type": str(ap.get("dmg_type", "")),
					"from_ability": from_ability,
					"discard_per": _discard_per_damage(def),
				}]))
		"put_hand_card_as_resource":
			# Nightbloom: "(1), [Activate] -> You may put a card from your hand
			# into your resource row face down and exhausted." Which card is a
			# resolution choice (709.2b — 707.1 locks in only X, modes and
			# targets), so it opens a direct-call choice point here rather than
			# being announced; an instant that DRAWS in response can supply the
			# card. Optional, so it is declinable, and an empty hand simply does
			# nothing (no choice opens).
			if not state.cards_in_zone(card.controller + "_hand").is_empty():
				state.pending_resource_place_player = card.controller
				state.pending_resource_place_source = card_id
				events.append(GameEvent.make("resource_place_choice_opened",
					{"player": card.controller, "source": card_id}))
		"put_hand_ally_into_play":
			# Seraph the Exalted: "[Activate] -> Put an ally card from your hand
			# into play if its cost is less than or equal to the number of
			# resources you have." WHICH ally is a resolution choice (709.2b —
			# 707.1 locks in only X, modes and targets), so nothing was
			# announced and the pool is read LIVE here: a card drawn in the
			# response window is eligible, one discarded is not. MANDATORY (no
			# "may"), so there is no decline; an empty pool opens no choice.
			var hp_ids := get_hand_play_candidates(state, card.controller, db)
			if not hp_ids.is_empty():
				state.pending_hand_play_player = card.controller
				state.pending_hand_play_source = card_id
				state.pending_hand_play_ids = hp_ids
				events.append(GameEvent.make("hand_play_choice_opened",
					{"player": card.controller, "source": card_id,
					 "card_ids": hp_ids}))
		"heal_target":
			# The Hammer of Grace: "your hero heals 2 damage from target hero or
			# ally" — the HERO is the healer as printed, so it is the heal's
			# source (Hide of the Wild's hero_heal_bonus keys on that). A power
			# whose text says the SOURCE heals (Lady Courtney Noel, Ophelia
			# Barrows) uses its own key and keeps the card as the source.
			var amount := power_heal_amount(ap, int(action.params.get("x_value", 0)))
			var target_id: String = action.params.get("target_id", "")
			var hgt_src := heal_source_id(def, state, card_id, card.controller)
			if _is_legal_target(state, target_id, db, false, action.source_player):
				events.append_array(GameLogic.heal(state, target_id, amount, db, hgt_src))
		"cant_protect_target":
			# Jin'lak Nightfang: "(3) -> Target hero or ally can't protect this
			# turn." Frost Shock's `cannot_protect` rider reused as a power
			# effect — the same restriction Buff (turns:1), so the end-of-turn
			# sweep gives "this turn" expiry for free and it times correctly
			# when the power is used during the opponent's turn. Rule 706
			# re-check: fizzles if the target left play or became Untargetable.
			var cp_target: String = action.params.get("target_id", "")
			if _is_legal_target(state, cp_target, db, false, action.source_player) \
					and _is_hero_or_ally(state, cp_target, db):
				events.append_array(_apply_damage_riders(
					state, cp_target, card_id, "cannot_protect"))
		"grant_keyword_target":
			# Parren Shadowshot: "(1), [Activate] -> Target hero or ally has
			# long-range this turn." The keyword rides the DMG_TYPE slot. The same
			# Buff shape as the hand-card grant (stat "grant_<kw>", turns:1), read
			# by the ONE _has_keyword funnel, so the end-of-turn sweep gives "this
			# turn" and combat's long_range read needs no new code. 706 re-check.
			var gk_target: String = action.params.get("target_id", "")
			var gk_kw := String(ap.get("dmg_type", ""))
			var gk_card := state.get_card(gk_target)
			if gk_kw != "" and gk_card 					and _is_legal_target(state, gk_target, db, false, action.source_player) 					and _is_hero_or_ally(state, gk_target, db):
				gk_card.active_buffs.append(Buff.make(
					"power_grant_" + gk_kw, card_id, "grant_" + gk_kw, 1, "turns", 1))
				events.append(GameEvent.keyword_granted(gk_target, gk_kw, card_id))
		"ready_ally_target":
			# Emerald-Scale Greaves: "(2), Destroy Emerald-Scale Greaves -> Ready
			# target friendly ally." The engine's first power that readies a TARGET
			# (Dragonkin Menace's `ready_party_character` is a CHOICE, so 706 never
			# applies to it, and Galway Steamwhistle's weapon pick is a resolution
			# choice too). "Friendly ally" is the caster's own ally_row read live,
			# totems included (305.3a); the opponent's allies are never legal.
			# Rule 706 / glossary 4217 re-check: an ally that left play, became
			# Untargetable or CHANGED CONTROL in the response window fizzles the
			# ready, with the greaves already destroyed (the sacrifice_self cost is
			# paid at ANNOUNCEMENT, 707.1e). Readying an already-ready ally is a
			# legal no-op — GameLogic.ready_card returns [] out of play or ready —
			# so the announcement is never illegal merely for being pointless.
			var ra_target: String = action.params.get("target_id", "")
			var ra_card := state.get_card(ra_target)
			if _is_legal_target(state, ra_target, db, false, action.source_player) 					and _is_ally(state, ra_target) 					and ra_card and ra_card.controller == action.source_player:
				events.append_array(GameLogic.ready_card(state, ra_target))
		"prevent_combat_damage_target":
			# Katsin Bloodoath: "(3) -> Prevent all combat damage that would be
			# dealt to and dealt by target friendly ally this turn." Bestial
			# Wrath's instance-scoped shield Buff (turns:1, so the end-of-turn
			# sweep gives "this turn" for free and it times correctly when used on
			# the opponent's turn), narrowed to COMBAT damage but covering both
			# directions — GameLogic.prevent checks the buff on the packet's SOURCE
			# as well as its target. "Friendly ally" is the caster's own ally_row,
			# the source herself included. Rule 706 re-check: fizzles if the target
			# left play, became Untargetable or changed control.
			var pc_target: String = action.params.get("target_id", "")
			var pc_card := state.get_card(pc_target)
			if _is_legal_target(state, pc_target, db, false, action.source_player) and _is_ally(state, pc_target) \
					and pc_card and pc_card.controller == action.source_player:
				pc_card.active_buffs.append(Buff.make(
					"prevent_combat_damage", card_id,
					"prevent_combat_damage", 1, "turns", 1))
				events.append(GameEvent.make("damage_shield_granted", {
					"target": pc_target, "source": card_id, "kind": "combat",
				}))
		"prevent_next_damage_target":
			# Korthas Greybeard: "[Activate] -> Prevent the next 1 damage that
			# would be dealt to target hero or ally this turn." (ERRATA — the
			# printed card omits "this turn".) Graccus' counted shield reached
			# from an ally activated power instead of a hero flip, which is only
			# an ECONOMY difference: his is once per GAME for 3 points, hers is
			# 1 point every time she readies. Everything else is inherited whole
			# — the same `prevent_damage_amount` Buff (duration turns:1, so the
			# end-of-turn sweep gives "this turn" for free, correct even when
			# used on the OPPONENT's turn, which is the only turn it usually
			# matters, and leaving play clears it), spent point by point in
			# GameLogic.prevent branch (a4) BEFORE the armor pool, netted out of
			# the armor prevention point by _prevention_offer, bypassed WITHOUT
			# being consumed by unpreventable damage (717 short-circuits before
			# every shield), and ignored entirely by a destroy effect.
			# Either party's characters are legal ("target hero or ally", no
			# "friendly" clause), so a human may shield the opponent's board;
			# re-checked at resolution (706 / 4217 — a target that left play or
			# became Untargetable fizzles the shield, and the tap is still
			# spent). The grants STACK, one per ready.
			var pt_target: String = action.params.get("target_id", "")
			if _is_legal_target(state, pt_target, db, false, action.source_player) \
					and _is_hero_or_ally(state, pt_target, db):
				var pt_amount: int = int(ap.get("amount", 1))
				state.get_card(pt_target).active_buffs.append(Buff.make(
					"prevent_next_damage", card_id,
					"prevent_damage_amount", pt_amount, "turns", 1))
				events.append(GameEvent.make("damage_shield_granted", {
					"target": pt_target, "source": card_id,
					"kind": "counted", "amount": pt_amount,
				}))
		"prevent_next_hero_damage":
			# Soul Link: "-> Prevent the next 1 damage that would be dealt to
			# your hero this turn." Katsin's instance-scoped shield Buff made
			# COUNTED instead of absolute: a `prevent_damage_amount` grant on the
			# controller's own HERO, spent point by point in GameLogic.prevent
			# (before the armor pool) and expiring with the end-of-turn sweep, so
			# "this turn" is correct even when the power is used on the
			# opponent's turn. Nothing is announced and nothing is targeted by
			# this half — the hero is named by the card, so 706 is irrelevant and
			# it can never fizzle; the chosen ally belongs to the COST.
			# The grants STACK, which is the point: the power is repeatable, so
			# the shield is as big as the party's health can pay for.
			var sl_hero := state.get_hero(card.controller)
			if sl_hero:
				sl_hero.active_buffs.append(Buff.make(
					"prevent_next_damage", card_id,
					"prevent_damage_amount", int(ap.get("amount", 1)), "turns", 1))
				events.append(GameEvent.make("damage_shield_granted", {
					"target": sl_hero.instance_id, "source": card_id,
					"kind": "counted",
					"amount": int(ap.get("amount", 1)),
				}))
		"must_attack_target":
			# Lynda Steele: "(1) -> Target ally must attack this turn if able."
			# Rule 600.2 — a pass-priority lock on the target's CONTROLLER, not a
			# restriction on what it may attack (that is Mocking Blow's second
			# clause). Placed as a `must_attack` restriction Buff with turns:1, so
			# the end-of-turn sweep gives "this turn" expiry for free and times
			# correctly when the power is used during the opponent's turn — which
			# is the only turn it does anything, since the lock bites during the
			# TARGET's controller's action phase. Rule 706 re-check: fizzles if the
			# target left play or became Untargetable.
			var ma_target: String = action.params.get("target_id", "")
			if _is_legal_target(state, ma_target, db, false, action.source_player) and _is_ally(state, ma_target):
				events.append_array(_apply_damage_riders(
					state, ma_target, card_id, "must_attack"))
		"heal_party":
			# Lady Courtney Noel: "[Activate] -> [she] heals N damage from each hero
			# and ally in your party." Non-targeted and friendly-only, so 706
			# Untargetable is irrelevant and nothing is announced; the source is the
			# power's own card. Same party sweep as Healing Stream Totem's
			# heal_party_each_turn, read live at resolution — allies that arrived
			# after the announce are healed, and the source heals itself too.
			var party_amount: int = int(ap.get("amount", 0))
			var party_pid := card.controller
			var pp_src := heal_source_id(def, state, card_id, party_pid)
			for party_ally in state.cards_in_zone(party_pid + "_ally_row"):
				events.append_array(GameLogic.heal(
					state, party_ally.instance_id, party_amount, db, pp_src))
			var party_hero := state.get_hero(party_pid)
			if party_hero:
				events.append_array(GameLogic.heal(
					state, party_hero.instance_id, party_amount, db, pp_src))
		"ready_hero_and_weapon":
			# Galway Steamwhistle: "[Activate] -> Ready your hero and one of your
			# weapons." Both halves are CHOICES, not targets — nothing is
			# announced, so 706 Untargetable is irrelevant — and the weapon pick
			# belongs to RESOLUTION (709.2b): 707.1 locks in only X, modes and
			# targets. The hero readies unconditionally (a no-op if already
			# ready); the weapon half opens a direct-call choice point only when
			# there is a real decision to make.
			var galway_pid := card.controller
			var galway_hero := state.get_hero(galway_pid)
			if galway_hero:
				events.append_array(GameLogic.ready_card(state, galway_hero.instance_id))
			events.append_array(_open_weapon_ready_choice(state, galway_pid, card_id, db))
		"remove_attacking_allies":
			# ── Ghost Wolf (azeroth_110) ──────────────────────────────────────
			# "Ongoing: Exhaust your hero -> If your hero is defending, remove all
			# attacking allies from combat."
			#
			# Blink's `remove_attackers:hero_defending` narrowed to ALLIES: an
			# attacking HERO is not removed, which is the card's real limit.
			# Non-targeted and choiceless, so nothing is announced, 706
			# Untargetable is irrelevant and it can never fizzle for want of a
			# target.
			#
			# "If your hero is defending" is an EFFECT CONDITION, not a use
			# restriction — Point Blank's rule, and the reason it is checked HERE
			# and nowhere in _can_use_ally_power: 707.1's announcement sequence
			# checks modes, X, targets and costs and never asks whether an effect
			# will accomplish anything, so the power is legal at any priority and
			# simply resolves into nothing (709.2c), with the hero-exhaust cost
			# already spent. Gating the announcement instead would be an
			# engine-only restriction the card doesn't print (the For the Horde! /
			# Rayder deviation). The convenience half lives in the
			# `mute_when:hero_not_defending_vs_ally` token and in the AI hook.
			#
			# Per 602.3 defending exists only AFTER the protect point, so this is
			# true in the DEFEND window alone — during the attack window the hero
			# is merely a PROPOSED defender. A hero that stepped in as PROTECTOR
			# qualifies (602.2 -> 602.3).
			#
			# Rule 602.4: this does NOT end the combat step. The window plays out
			# and the conclusion's 603.1b check then deals no damage in EITHER
			# direction; the attacker stays exhausted (602.1) and doesn't ready.
			var gw_ps := state.players.get(card.controller) as PlayerState
			var gw_hero: String = gw_ps.hero_instance_id if gw_ps else ""
			if state.combat_defend_window and gw_hero != "" \
					and state.combat_defender == gw_hero:
				for gw_att in _attacking_ally_ids(state):
					if gw_att == state.combat_attacker:
						state.combat_attacker = ""
					events.append(GameEvent.attacker_removed_from_combat(
						gw_att, card_id))
		"remove_self_from_combat":
			# ── Avanthera (dark_portal_154) ───────────────────────────────────
			# "(1) -> If Avanthera is in combat, remove her from combat."
			#
			# Blink's `remove_attackers` pointed at the SOURCE instead of at the
			# opposing side, and reachable from either combat ROLE — she gets out
			# of a fight she is losing whether she attacked into it or was
			# attacked. Nothing is announced (no target, no choice), so 706
			# Untargetable is irrelevant and it can never fizzle for want of a
			# target.
			#
			# Re-checked here rather than trusted from announcement: the "if" is a
			# condition of the effect as well as a use gate, and the defend window
			# is a real priority window (709.2a — a Withdraw or a kill in response
			# takes her out of combat first, and the link then does nothing).
			#
			# Rule 602.4: this does NOT end the combat step. The window plays out
			# normally, and the conclusion's 603.1b check then deals no damage in
			# EITHER direction — which is the card: the opponent has already paid
			# for the attack, exhausted the attacker (602.1) and spent whatever
			# they committed to the fight, and it all evaporates. An attacker left
			# with no defender also doesn't ready (603.1b). She stays exhausted
			# herself if she was the attacker; the exhaust was paid at 602.1 and
			# leaving combat is not a ready effect.
			if is_in_combat(state, card_id):
				var av_role := "attacker" if card_id == state.combat_attacker else "defender"
				if av_role == "attacker":
					state.combat_attacker = ""
				else:
					state.combat_defender = ""
				events.append(GameEvent.card_removed_from_combat(
					card_id, card_id, av_role))
		"buff_atk_self":
			# ── Warmaster Hork (dark_portal_241) ──────────────────────────────
			# "(2) -> Warmaster Hork has +1 ATK this turn." Elder Moorf's
			# `buff_atk_target` pump aimed at the SOURCE instead of at a target:
			# nothing is announced, so 706 Untargetable is irrelevant and the
			# power can never fizzle for want of a target. The grant is a Buff
			# (stat `atk`, duration `turns`:1), so the end-of-turn sweep gives
			# "this turn" for free (correct even when used on the opponent's
			# turn) and leaving play clears it. Paired with `no_activate` it is
			# repeatable, so the buffs simply STACK — each use adds its own.
			# A source killed in response is out of play by resolution, so the
			# link resolves and only as much as possible happens (709.2c) —
			# nothing, which is why the in-play check is here and not implied.
			var self_amount: int = int(ap.get("amount", 0))
			if self_amount != 0 and state.is_in_play(card_id):
				events.append_array(GameLogic.add_buff(state, card_id,
					Buff.make("hork_atk", card_id, "atk", self_amount, "turns", 1)))
		"buff_atk_target":
			# Elder Moorf: "Target ally has +X ATK this turn."
			var amount: int = int(ap.get("amount", 0))
			var target_id: String = action.params.get("target_id", "")
			var target := state.get_card(target_id)
			if target and _is_legal_target(state, target_id, db, false, action.source_player) \
					and _is_ally(state, target_id):
				var buff := Buff.make("moorf_atk", card_id, "atk", amount, "turns", 1)
				events.append_array(GameLogic.add_buff(state, target_id, buff))
		"party_buff_atk_attacking":
			# Rayder: "Allies in your party have +X ATK while attacking this
			# turn." Tracked player-side (not per-card) so it also covers
			# allies that enter play later this turn.
			var amount: int = int(ap.get("amount", 0))
			var ps := state.players.get(card.controller) as PlayerState
			if ps:
				ps.party_atk_buffs_this_turn.append({"amount": amount, "alignment": ""})
				events.append(GameEvent.party_atk_buff_added(card.controller, amount, ""))
		"buff_atk_target_attacking":
			# Ryn Dreamstrider: "Target hero or ally has +X ATK while attacking this turn."
			var amount: int = int(ap.get("amount", 0))
			var target_id: String = action.params.get("target_id", "")
			if _is_legal_target(state, target_id, db, false, action.source_player):
				var buff := Buff.make("ryn_atk", card_id, "atk", amount,
						"turns", 1, "while_attacking")
				events.append_array(GameLogic.add_buff(state, target_id, buff))
		"deal_damage_and_heal":
			# Hierophant Caydiem: deals AMOUNT damage to target_id and heals
			# AMOUNT from a different heal_target_id. The heal is unconditional
			# (not per-damage), so it lands inline; the damage packet goes
			# through the prevention pipeline.
			var amount: int = int(ap.get("amount", 0))
			var target_id: String = action.params.get("target_id", "")
			var heal_target_id: String = action.params.get("heal_target_id", "")
			if _is_legal_target(state, heal_target_id, db, false, action.source_player):
				events.append_array(GameLogic.heal(state, heal_target_id, amount, db, card_id))
			if _is_legal_target(state, target_id, db, false, action.source_player):
				events.append_array(defer_packets(state, db, [{
					"source": card_id, "target": target_id, "amount": amount,
				}]))

	return events


# ── Combat — validation ────────────────────────────────────────────────────────

static func _can_propose_combat(state: GameState, action: PendingAction,
		db = null) -> bool:
	# Rule 601.1: non-combat action phase only, chain empty, turn player.
	if state.phase != "action":
		return false
	if state.combat_attack_window or state.combat_defend_window or state.in_protect_point:
		return false
	if state.turn_player != action.source_player:
		return false
	if not state.pending_actions.is_empty():
		return false
	var attacker_id: String = action.params.get("attacker_id", "")
	var defender_id: String = action.params.get("defender_id", "")
	var attacker := state.get_card(attacker_id)
	var defender := state.get_card(defender_id)
	if not attacker or not defender:
		return false
	# Attacker must be controlled by the acting player.
	if attacker.controller != action.source_player:
		return false
	# Attacker must be in play (ally_row or hero_row).
	if not state.is_in_play(attacker_id):
		return false
	# Rule 601.2a: attacker must be ready.
	if attacker.is_exhausted:
		return false
	# Rule 601.2a / 302.2: ally summoning sickness (heroes immune per 301.3).
	var att_zone := state.zones.get(attacker.zone_id) as Zone
	if att_zone and att_zone.zone_type == "ally_row":
		if attacker.just_summoned and not _has_keyword(attacker, "ferocity", db, state):
			return false
		# "Opposing allies can't attack." (Lady Jaina) — locks allies only, not heroes.
		if _allies_attack_locked(state, attacker.controller, db):
			return false
	# Rule 305.3a: Totems can't be proposed as attackers.
	if db and is_totem_def(state.effective_def(attacker.instance_id, db)):
		return false
	# "can't attack" allies (e.g. Guardian Steelhorn) can never propose combat.
	if _has_keyword(attacker, "cant_attack", db, state):
		return false
	# "Can't attack this turn" restriction buff (e.g. Litori Frostburn).
	if attacker.has_restriction("cannot_attack"):
		return false
	# "Ongoing: Attached ally can't attack or protect." (Polymorph) — a live read
	# of the card's attachments rather than a buff, so it lifts the instant the
	# attachment leaves play.
	if db and state.has_attachment_flag(attacker_id, "attached_cannot_attack", db):
		return false
	# Defender must be controlled by the opponent.
	if defender.controller == action.source_player:
		return false
	# Defender must be in play.
	if not state.is_in_play(defender_id):
		return false
	# Rule 601.2b: defender must not be Elusive.
	if _has_keyword(defender, "elusive", db, state):
		return false
	# Taunt check: if any legal defender has sarmoth_taunt, only that card is valid.
	if defender_id not in get_legal_defenders(state, attacker_id, db):
		return false
	return true


# ── Combat — query helpers (called by AI and InputRouter) ─────────────────────

# Returns instance_ids of all legal attackers the player can propose right now.
# Does NOT check phase/chain — callers apply that context.
static func get_legal_attackers(state: GameState, player_id: String, db) -> Array[String]:
	var result: Array[String] = []
	# Hero (rule 301.3: no summoning sickness; still must be ready per 601.2a).
	#
	# NOTE: there is deliberately NO "must have ATK > 0" gate here. Nothing in
	# the printed rules conditions being ABLE TO ATTACK on being able to deal
	# damage, and that matters twice over: a 0-ATK hero may legally be proposed
	# as an attacker (601.2), and rule 600.2's "must attack IF ABLE" therefore
	# BINDS it - Mocking Blow / Lynda Steele really can force a defenceless hero
	# to throw itself at the board and eat the retaliation.
	# `get_must_attack_ids` reads this list, so gating it here would silently
	# make the compulsion dodgeable, and would also soft-lock a compelled human
	# (the UI highlight reads this list, while `_can_propose_combat` - which
	# never had the gate - would happily accept the proposal).
	# "That attack accomplishes nothing" is a JUDGEMENT, not a rule: it lives in
	# `BaseAI.productive_attackers`, which every AI line that VOLUNTEERS an
	# attack filters through. Only `_least_bad_attack` (the 600.2 compliance
	# path) reads the raw list.
	var ps := state.players.get(player_id) as PlayerState
	if ps and ps.hero_instance_id != "":
		var hero := state.get_card(ps.hero_instance_id)
		if hero and not hero.is_exhausted \
				and not _has_keyword(hero, "cant_attack", db, state) \
				and not hero.has_restriction("cannot_attack") \
				and not state.has_attachment_flag(
					hero.instance_id, "attached_cannot_attack", db):
			result.append(hero.instance_id)
	# "Opposing allies can't attack." (Lady Jaina) locks ALL of this player's
	# allies — evaluated once here, applied in the ally loop below.
	var allies_locked := _allies_attack_locked(state, player_id, db)
	# Allies (rule 302.2: just_summoned unless Ferocity).
	for card in state.cards_in_zone(player_id + "_ally_row"):
		if allies_locked:
			continue
		if card.is_exhausted:
			continue
		# Rule 305.3a: Totems can't be proposed as attackers.
		if db and is_totem_def(state.effective_def(card.instance_id, db)):
			continue
		if card.just_summoned and not _has_keyword(card, "ferocity", db, state):
			continue
		# "can't attack" allies (e.g. Guardian Steelhorn) are never legal attackers.
		if _has_keyword(card, "cant_attack", db, state):
			continue
		if card.has_restriction("cannot_attack"):
			continue
		# Polymorph — see _can_propose_combat.
		if db and state.has_attachment_flag(
				card.instance_id, "attached_cannot_attack", db):
			continue
		# Rule 600.3 (Winter's Grasp): an ally whose controller can't pay the
		# attack tax for any legal defender can't be proposed at all — offering
		# it would light up an attacker with nothing it may attack. A board with
		# no such aura short-circuits, so nothing else changes.
		if _owes_unpayable_attack_tax(state, card.instance_id, db):
			continue
		result.append(card.instance_id)
	return result


# The opposing characters this attacker could be proposed against before the
# 601.2c narrowing and before Winter's Grasp's affordability filter: the
# non-elusive opposing hero and allies (601.2b), minus Wing Clip's per-defender
# prohibition. Shared by get_legal_defenders (the announcement gate) and
# _attacker_narrowed_away_from (the 601.3 re-check), so the two can't disagree
# about what "such a proposal can't be made" means in 601.2c's fallback.
static func _defender_candidates(state: GameState, attacker: CardInstance,
		db) -> Array[String]:
	var opp := _other_player(state, attacker.controller)
	var result: Array[String] = []
	for card in state.cards_in_zone(opp + "_ally_row"):
		if not _has_keyword(card, "elusive", db, state):
			result.append(card.instance_id)
	var ps := state.players.get(opp) as PlayerState
	if ps and ps.hero_instance_id != "":
		var hero := state.get_card(ps.hero_instance_id)
		if hero and not _has_keyword(hero, "elusive", db, state):
			result.append(hero.instance_id)
	# Wing Clip: a PROHIBITION on one defender, subtracted first. Doing it before
	# the 601.2c narrowing is what makes "can't" beat "can only" — a narrowing
	# onto a barred character then comes out empty, and 601.2c's own fallback
	# hands back the rest of the list rather than forbidding combat.
	var allowed: Array[String] = []
	for id in result:
		if not _attacker_barred_from(attacker, id):
			allowed.append(id)
	return allowed


# Returns instance_ids of all legal defenders the given attacker can target.
static func get_legal_defenders(state: GameState, attacker_id: String, db) -> Array[String]:
	var attacker := state.get_card(attacker_id)
	if not attacker:
		return []
	var result := _defender_candidates(state, attacker, db)
	# Rules 601.2c / 601.2d — "can attack only [character] if able". Two sources
	# feed ONE specified-defender set (see the block comment above
	# _can_attack_only_ids): the board-side `sarmoth_taunt` aura, and
	# `can_attack_only:<id>` restriction buffs on this attacker (Mocking Blow).
	# Narrowing to the union rather than applying them in turn is what makes the
	# rulebook's 601.2d example — Sarmoth + Mocking Blow → "can attack only
	# Sarmoth or Warrax" — resolve correctly.
	# Rule 600.3 (Winter's Grasp): the tax is an additional cost to ANNOUNCING the
	# proposal, so a defender whose tax we can't pay is not a legal defender at
	# all. Filtered here, BEFORE the 601.2c narrowing below, so an unaffordable
	# specified defender falls back to the rest of the list rather than forbidding
	# combat outright. Only the announcement is gated — _resolve_propose_combat's
	# 601.3 re-check deliberately doesn't ask again, since by then the tax has
	# been paid and the resources are gone.
	if db:
		var tax_avail := state.get_available_resources(attacker.controller)
		var affordable: Array[String] = []
		for id in result:
			if attack_tax(state, attacker_id, id, db) <= tax_avail:
				affordable.append(id)
		result = affordable
	return _narrow_to_specified_defenders(state, attacker, result, db)


# Rules 601.2c / 601.2d applied to a candidate list: narrow it to the specified
# defenders, or hand it back untouched when that narrowing would be empty.
static func _narrow_to_specified_defenders(state: GameState, attacker: CardInstance,
		candidates: Array[String], db) -> Array[String]:
	var specified: Array[String] = _can_attack_only_ids(attacker)
	if db:
		for id in candidates:
			var c := state.get_card(id)
			if c and _has_effect_flag(state.effective_def(c.instance_id, db), "sarmoth_taunt") \
					and id not in specified:
				specified.append(id)
	if specified.is_empty():
		return candidates
	# Only the specified characters that are legal defenders anyway count.
	var narrowed: Array[String] = []
	for id in candidates:
		if id in specified:
			narrowed.append(id)
	# 601.2c: "However, if such a proposal can't be made (because there are
	# no such characters in play, or all such characters are Elusive, for
	# example), any other legal defender can be proposed." So an empty
	# narrowing falls back to the full list instead of forbidding combat.
	if narrowed.is_empty():
		return candidates
	return narrowed


# Rule 601.2c/d as a PROHIBITION question, for the 601.3 re-check: is this
# attacker narrowed to a set the named defender is not in?
#
# This is what makes Mocking Blow (and a Sarmoth arriving mid-chain) an
# INTERRUPT rather than a modifier that only bites on the NEXT proposal: 601.3
# rechecks the whole legality of the proposed combat as the proposal resolves,
# and 601.2a requires the attacker to "be able to attack the proposed defender".
# Played in response to a proposal naming anything but a specified defender, the
# proposal is interrupted (711) and the attacker never exhausts — Litori
# Frostburn's timing, and the mirror of _attacker_barred_from's Wing Clip case.
#
# Deliberately builds its own candidate pool instead of calling
# get_legal_defenders: that one also applies Winter's Grasp's affordability
# filter, and by resolution the tax has been PAID and the resources are gone, so
# re-asking it would fizzle a proposal that was legally announced (see the tax
# comment in get_legal_defenders).
static func _attacker_narrowed_away_from(state: GameState, attacker: CardInstance,
		defender_id: String, db) -> bool:
	if not attacker or defender_id == "":
		return false
	# Almost every board has neither, so the whole re-check short-circuits.
	if _can_attack_only_ids(attacker).is_empty() and not _any_taunt_in_play(state, db):
		return false
	var candidates := _defender_candidates(state, attacker, db)
	return defender_id not in _narrow_to_specified_defenders(
			state, attacker, candidates, db)


static func _any_taunt_in_play(state: GameState, db) -> bool:
	if not db:
		return false
	for pid in state.players.keys():
		for card in state.cards_in_play(pid):
			if _has_effect_flag(state.effective_def(card.instance_id, db), "sarmoth_taunt"):
				return true
	return false


# Returns instance_ids of all characters that can protect this combat (rule 602.2).
# The defending player chooses whether to use one of these — it is NOT mandatory.
static func get_legal_protectors(state: GameState, attacker_id: String,
		defender_id: String, db) -> Array[String]:
	var defender := state.get_card(defender_id)
	if not defender:
		return []
	# Stealth (602.2a): "While an attacker has Stealth, characters can't protect."
	var attacker := state.get_card(attacker_id)
	if attacker and _has_keyword(attacker, "stealth", db, state):
		return []
	var defending_player := defender.controller
	# "Opposing heroes and allies can't protect." (Hannah the Unstoppable):
	# if the defending player's opponent controls this aura, no character the
	# defending player controls may protect — evaluated live, never cached.
	if _protect_locked(state, defending_player, db):
		return []
	var defender_zone := state.zones.get(defender.zone_id) as Zone
	var defender_is_hero := defender_zone and defender_zone.zone_type == "hero_row"
	var result: Array[String] = []
	for zone_suffix in ["_ally_row", "_hero_row"]:
		for card in state.cards_in_zone(defending_player + zone_suffix):
			if card.instance_id == defender_id:
				continue  # 602.2b: a proposed defender can't protect itself
			if card.is_exhausted:
				continue  # must be ready (will be exhausted when it protects)
			# "Can't protect this turn" restriction buff (Frost Shock).
			if card.has_restriction("cannot_protect"):
				continue
			# "Ongoing: Attached ally can't attack or protect." (Polymorph).
			if db and state.has_attachment_flag(
					card.instance_id, "attached_cannot_protect", db):
				continue
			if _has_keyword(card, "protector", db, state):
				result.append(card.instance_id)
				continue
			# Old Bones-style restricted grant: "can protect your hero" — only
			# usable when the hero is the proposed defender, not for allies.
			if defender_is_hero and db:
				var cdef := state.effective_def(card.instance_id, db)
				if cdef and _has_effect_flag(cdef, "protect_hero_only"):
					result.append(card.instance_id)
	return result


# "Opposing allies can't attack." (Lady Jaina Proudmoore): true when the given
# player's OPPONENT controls an in-play card carrying the opposing_allies_cant_attack
# effect flag. A continuous static effect — evaluated live, never cached — that
# stops the player's allies (not their hero) from being proposed as attackers.
static func _allies_attack_locked(state: GameState, player_id: String, db) -> bool:
	if not db:
		return false
	var opp := _other_player(state, player_id)
	for zone_suffix in ["_ally_row", "_hero_row"]:
		for card in state.cards_in_zone(opp + zone_suffix):
			if _has_effect_flag(state.effective_def(card.instance_id, db), "opposing_allies_cant_attack"):
				return true
	return false


# "Opposing heroes and allies can't protect." (Hannah the Unstoppable): true when
# the given player's OPPONENT controls an in-play card carrying the
# opposing_cant_protect effect flag. A continuous static effect — evaluated live,
# never cached — that stops the player from protecting with any character.
# Rule 600.3 — "can't attack unless its controller [pays a cost]" (Winter's
# Grasp `azeroth_60`: "Ongoing: Opposing allies can't attack heroes or allies in
# your party unless their controller pays (1) for each attacker"). The CR is
# explicit that this "is an additional cost to adding an effect to the chain
# proposing that character as an attacker", so it is paid at ANNOUNCEMENT with
# every other 412.2 cost — and, being resources rather than a destroyed
# permanent, it is refundable by retract_last.
#
# Two scopes, both read live off the board so the tax lifts the instant the aura
# leaves play: the ATTACKER must be an ally (an attacking hero is never taxed —
# the printed text says "opposing allies"), and the DEFENDER must belong to the
# aura's controller ("heroes or allies in YOUR party"). In a duel the second is
# every legal defender such an ally has, which is what makes the card total; the
# check is written against the defender's controller anyway, so a card taxing
# only part of the board would need no new code. Stacks per copy — each aura is
# its own continuous effect and all of them have to be satisfied.
static func attack_tax(state: GameState, attacker_id: String,
		defender_id: String, db) -> int:
	if not db:
		return 0
	var attacker := state.get_card(attacker_id)
	var defender := state.get_card(defender_id)
	if not attacker or not defender:
		return 0
	var att_zone := state.zones.get(attacker.zone_id) as Zone
	if not att_zone or att_zone.zone_type != "ally_row":
		return 0
	var taxer := defender.controller
	if taxer == attacker.controller:
		return 0
	var total := 0
	for zone_suffix in ["_ally_row", "_hero_row"]:
		for card in state.cards_in_zone(taxer + zone_suffix):
			var n := int(_effect_flag_arg(
					state.effective_def(card.instance_id, db), "opposing_allies_attack_tax"))
			total += max(n, 0)
	return total


# True when an attack tax applies to this ally and its controller can't pay it
# for ANY legal defender — so the ally can't be proposed at all (600.3). The
# cheap board pre-check keeps the common case (no aura in play) from paying for
# a get_legal_defenders call per ally.
static func _owes_unpayable_attack_tax(state: GameState, attacker_id: String,
		db) -> bool:
	if not db:
		return false
	var attacker := state.get_card(attacker_id)
	if not attacker:
		return false
	var opp := _other_player(state, attacker.controller)
	var taxed := false
	for zone_suffix in ["_ally_row", "_hero_row"]:
		for card in state.cards_in_zone(opp + zone_suffix):
			if _effect_flag_arg(state.effective_def(card.instance_id, db),
					"opposing_allies_attack_tax") != "":
				taxed = true
				break
	if not taxed:
		return false
	return get_legal_defenders(state, attacker_id, db).is_empty()


static func _protect_locked(state: GameState, player_id: String, db) -> bool:
	if not db:
		return false
	var opp := _other_player(state, player_id)
	for zone_suffix in ["_ally_row", "_hero_row"]:
		for card in state.cards_in_zone(opp + zone_suffix):
			if _has_effect_flag(state.effective_def(card.instance_id, db), "opposing_cant_protect"):
				return true
	return false


# Apply a damaged-target restriction rider (Frostbolt / Frost Shock). field is a
# "+"-joined list of restriction names (e.g. "cannot_attack+cannot_protect").
# Each becomes a restriction Buff lasting until the end of this turn (turns:1),
# reusing the same machinery as Litori Frostburn's target_cant_attack flip.
# Ravenous Bite: place each announced target's signed "this turn" ATK buff.
# Duration "turns":1 rides the existing end-of-turn buff sweep (the same one
# that clears Litori's cannot_attack), so "this turn" expiry is automatic and
# times correctly when the card is cast during the opponent's turn.
static func _apply_atk_swing(state: GameState, action: PendingAction,
		def: CardDef, source_id: String, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var amounts := atk_swing_amounts(def)
	var keys := ["target_id", "target_id_2"]
	for i in amounts.size():
		if i >= keys.size():
			break
		var tid: String = action.params.get(keys[i], "")
		var amount: int = amounts[i]
		# Per-target re-check (706): this half fizzles alone if its ally left
		# play or became Untargetable after the announce.
		if not _is_legal_target(state, tid, db, false, action.source_player) or not _is_ally(state, tid):
			continue
		var target := state.get_card(tid)
		target.active_buffs.append(Buff.make(
			"ravenous_bite_atk_this_turn", source_id, "atk", amount, "turns", 1))
		events.append(GameEvent.atk_swing_applied(tid, source_id, amount))
	return events


static func _apply_damage_riders(state: GameState, target_id: String,
		source_id: String, field: String) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var target := state.get_card(target_id)
	if not target:
		return events
	for restriction in field.split("+"):
		var r := restriction.strip_edges()
		if r == "":
			continue
		# Rule 601.2c: "can attack only your hero if able" (Mocking Blow's second
		# clause). The narrowed-to character rides IN the stat name rather than in
		# the amount — Buff.amount is an int, and what this restriction has to
		# carry is an instance id. On every path that reaches here the packet's
		# `source` IS the caster's hero ("YOUR hero deals ... damage"), so the
		# rider needs nothing announced alongside it. Several such buffs stack as
		# a UNION of specified defenders, which is exactly 601.2d.
		# Wing Clip: "Target hero or ally can't attack YOUR HERO this turn."
		# The mirror of can_attack_only_source below — that one NARROWS the legal
		# defenders to a set, this one EXCLUDES one from it, so the target may
		# still attack the caster's allies. Same trick with the id in the stat
		# name (Buff.amount is an int), and on every path that reaches here the
		# packet's `source` IS the caster's hero ("YOUR hero deals ... damage"),
		# so nothing extra is announced. A prohibition beats a narrowing: see
		# _attacker_barred_from and its two call sites.
		if r == "cannot_attack_source":
			if source_id == "":
				continue
			target.active_buffs.append(Buff.make(
				"wing_clip_cannot_attack", source_id,
				"cannot_attack:" + source_id, 1, "turns", 1))
			events.append(GameEvent.cant_attack_applied(target_id, source_id))
			continue
		if r == "can_attack_only_source":
			if source_id == "":
				continue
			target.active_buffs.append(Buff.make(
				"mocking_blow_can_attack_only", source_id,
				"can_attack_only:" + source_id, 1, "turns", 1))
			events.append(GameEvent.can_attack_only_applied(
				target_id, source_id, source_id))
			continue
		target.active_buffs.append(Buff.make(
			"frost_" + r + "_this_turn", source_id, r, 1, "turns", 1))
		if r == "cannot_attack":
			events.append(GameEvent.cant_attack_applied(target_id, source_id))
		elif r == "cannot_protect":
			events.append(GameEvent.cant_protect_applied(target_id, source_id))
		elif r == "must_attack":
			events.append(GameEvent.must_attack_applied(target_id, source_id))
		elif r == "cannot_be_healed":
			events.append(GameEvent.cant_be_healed_applied(target_id, source_id))
	return events


# ── "must attack" / "can attack only" (rules 600.2, 601.2c-d) ─────────────────
#
# The engine's only MANDATORY combat modifiers. Every other restriction so far
# (cannot_attack, cannot_protect, Gouge's ready lock) REMOVES legality; these two
# constrain what their controller may do with what remains:
#
#   must_attack (600.2)      — a pass-priority lock, NOT an action ordering rule.
#                              The controller may do anything else first, in any
#                              order; what they can't do is pass priority at
#                              sorcery speed (empty chain, their own non-combat
#                              action phase) while a legal combat COULD be
#                              proposed with this character. "If able" is
#                              therefore free: exhaust it, kill it, freeze it or
#                              leave it no legal defender and the lock lifts.
#   can_attack_only (601.2c) — narrows the legal DEFENDERS to a named set, with
#                              a fallback: if no such proposal can be made (all
#                              elusive / not in play), any legal defender is
#                              legal again.
#
# Sarmoth's `sarmoth_taunt` is the board-side flavour of the SAME 601.2c/d
# modifier class ("opposing heroes and allies can attack only this ally if
# able"), so both feed one specified-defender set in `get_legal_defenders`
# rather than each narrowing the list in turn — which is what makes the
# rulebook's own worked example (601.2d: Sarmoth + Mocking Blow → "can attack
# only Sarmoth or Warrax") come out right instead of one silently eating the
# other.

# The instance ids this attacker is narrowed to by its own `can_attack_only`
# buffs, ignoring whether those characters are legal defenders right now (the
# 601.2c "if able" fallback is applied by the caller).
# Rule 601.2-style PROHIBITION: the characters this attacker may NOT be proposed
# against (Wing Clip's `cannot_attack:<id>` restriction buffs). The mirror of
# _can_attack_only_ids, which narrows the pool instead of subtracting from it.
#
# Read by BOTH get_legal_defenders (the announcement gate) and the 601.3 re-check
# in _resolve_propose_combat, so the two can never disagree — and it is that
# second call site that makes Wing Clip an INTERRUPT: cast in response to a
# proposal naming the caster's hero, the named defender is no longer legal when
# the proposal resolves, so combat never starts and the attacker never exhausts
# (Litori Frostburn's timing, narrowed to one defender instead of all of them).
static func _attacker_barred_from(attacker: CardInstance, defender_id: String) -> bool:
	if not attacker or defender_id == "":
		return false
	for b in attacker.active_buffs:
		if b.amount > 0 and b.stat == "cannot_attack:" + defender_id:
			return true
	return false


static func _can_attack_only_ids(attacker: CardInstance) -> Array[String]:
	var ids: Array[String] = []
	if not attacker:
		return ids
	for b in attacker.active_buffs:
		if b.amount > 0 and b.stat.begins_with("can_attack_only:"):
			var id := b.stat.substr("can_attack_only:".length())
			if id != "" and id not in ids:
				ids.append(id)
	return ids


# Rule 600.2: the ids of characters `player_id` controls that MUST attack right
# now — i.e. carry a `must_attack` modifier AND have at least one legal combat
# available. Empty while none does, so this is a no-op in almost every pass.
#
# Deliberately does NOT check phase or chain state: it answers "which of my
# characters are able to attack", and the callers (the pass gate, the pass-button
# label, the AI) supply the sorcery-speed context.
static func get_must_attack_ids(state: GameState, player_id: String,
		db = null) -> Array[String]:
	var result: Array[String] = []
	for attacker_id in get_legal_attackers(state, player_id, db):
		var card := state.get_card(attacker_id)
		if not card or not card.has_restriction("must_attack"):
			continue
		var defenders := get_legal_defenders(state, attacker_id, db)
		if defenders.is_empty():
			continue
		# Rule 600.3: a character under BOTH a "must attack if able" modifier and
		# a "can't attack unless its controller pays" one "is unable to attack
		# (and consequently need not attack) unless its controller CHOOSES to pay
		# that cost." So a tax releases the lock — a player is never compelled to
		# spend resources. Only a defender it could attack for FREE keeps the
		# must-attack binding; an affordable tax is still merely an option.
		var free_defender := false
		for def_id in defenders:
			if attack_tax(state, attacker_id, def_id, db) <= 0:
				free_defender = true
				break
		if free_defender:
			result.append(attacker_id)
	return result


# True when rule 600.2 forbids `player_id` from passing priority right now: one
# of their characters must attack if able, and it is able. Only sorcery speed is
# locked — the modifier says nothing about a player's priority during a combat
# window, in response to a link, or on the opponent's turn.
static func must_attack_blocks_pass(state: GameState, player_id: String,
		db = null) -> bool:
	if state.phase != "action":
		return false
	if state.combat_attack_window or state.combat_defend_window or state.in_protect_point:
		return false
	if state.turn_player != player_id:
		return false
	if not state.pending_actions.is_empty():
		return false
	return not get_must_attack_ids(state, player_id, db).is_empty()


static func _has_effect_flag(def: CardDef, flag: String) -> bool:
	if not def:
		return false
	for segment in def.effects.split("|"):
		if segment.strip_edges() == flag:
			return true
	return false


# The single argument of a one-argument effects segment ("gy_tag:Frost" -> "Frost").
# "" when the def carries no such segment.
static func _effect_flag_arg(def: CardDef, key: String) -> String:
	if not def:
		return ""
	for segment in def.effects.split("|"):
		var parts := segment.strip_edges().split(":")
		if parts.size() >= 2 and parts[0].strip_edges() == key:
			return parts[1].strip_edges()
	return ""


# The weapons a wielder struck with this combat that are STILL ASSOCIATED with
# it (rule 303.2a). THE ONE READ for "did this hero deal combat damage WITH
# weapon X" — every named-weapon conclusion trigger goes through it.
#
# Nothing ever removes an id from `combat_struck_weapons` (the resolver clears
# the whole dictionary at the conclusion), so the raw list is a record of what
# was struck, NOT of what is still associated. 303.2a ends the association as
# the weapon "becomes a different card (415.9a), changes controllers, stops
# being a weapon, or if that wielder is removed from combat" — so a weapon
# destroyed in the attack or defend window is no longer part of the strike
# modifier by the time the combat concludes, and the hero is not dealing damage
# with it. `GameState._is_associated_weapon` is the predicate `get_atk` (3b) and
# `_combat_damage_type` already use for the +ATK and the damage type; this is
# the same question asked on behalf of the triggers.
#
# Rule 703.3 says the same thing from the other end: the destroyed weapon's
# triggered power is inactive out of play, so it could not trigger anyway.
# (Not 707.3 — that protects an effect ALREADY on the chain; nothing was ever
# put there here.) So destroying a struck weapon mid-combat answers the trigger
# as well as the +ATK, which is the counterplay the response window is for.
static func _associated_struck_weapons(state: GameState, wielder_id: String,
		db) -> Array:
	var result: Array = []
	if db == null or wielder_id == "":
		return result
	var wielder := state.get_card(wielder_id)
	if wielder == null:
		return result
	for weapon_id in state.combat_struck_weapons.get(wielder_id, []) as Array:
		if state._is_associated_weapon(str(weapon_id), wielder.controller, db):
			result.append(weapon_id)
	return result


# True if a weapon struck by wielder_id this combat carries the
# "strike_grants_long_range" effects flag (Ancient Bone Bow). 303.2a applies
# here too: Long-Range is half of the same strike modifier as the +ATK, so a
# weapon that stopped being associated takes the keyword back with it.
static func _struck_weapon_grants_long_range(state: GameState, wielder_id: String, db) -> bool:
	if not db or wielder_id == "":
		return false
	for weapon_id in _associated_struck_weapons(state, wielder_id, db):
		var def := db.get_def(state.get_card(weapon_id).card_def_id) as CardDef
		if def and "strike_grants_long_range" in def.effects.split("|"):
			return true
	return false


# Combat damage TYPE for a character (rule 303.2b). A hero's combat damage takes
# the type of the weapon it struck with this combat (Blackcrow → ranged); with no
# struck weapon — and for allies, whose printed dmg_type is their own — it is the
# card's printed type. Only used to feed the typed replacement effects below.
static func _combat_damage_type(state: GameState, wielder_id: String, db) -> String:
	if not db or wielder_id == "":
		return ""
	var w_card := state.get_card(wielder_id)
	for weapon_id in state.combat_struck_weapons.get(wielder_id, []) as Array:
		# 303.2a — the damage type is half of the same strike modifier as the
		# +ATK, so a weapon that stopped being associated (destroyed in the
		# defend window, control changed) takes its type back with it.
		if w_card == null or not state._is_associated_weapon(
				str(weapon_id), w_card.controller, db):
			continue
		var wdef := db.get_def(state.get_card(weapon_id).card_def_id) as CardDef
		if wdef and wdef.dmg_type != "":
			return wdef.dmg_type
	var card := state.get_card(wielder_id)
	if not card:
		return ""
	var def := db.get_def(card.card_def_id) as CardDef
	return def.dmg_type if def else ""


# Aspect of the Hawk / Shadowform / World in Flames on COMBAT damage. These read
# "if your hero would deal <type> damage" with no ability or non-combat clause,
# so a hero striking a Ranged weapon under Aspect of the Hawk deals +1 — combat
# damage simply has its own path instead of defer_packets, so the replacements
# have to be applied here too. Same fixed order as defer_packets (flat typed
# bonus, then the doubling); Chromatic Cloak's `from_ability` bonus deliberately
# does NOT apply — combat damage is not dealt with an ability.
static func _combat_replacements(state: GameState, db, source_id: String,
		amount: int, target_id: String = "") -> int:
	return preview_combat_damage_amount(state, db, source_id, amount, "", target_id)


# Same thing for the UI, with the weapon named up front: at the attack-targeting
# cursor the strike hasn't happened yet, so combat_struck_weapons is empty and
# the damage type has to come from the weapon the player picked "Attack" from.
# `assume_weapon` "" falls back to the real struck-weapon association, which is
# what the authoritative conclusion path uses. `target_id` ("" when not yet
# known, e.g. the pre-target-selection cursor) applies Berserker Stance's
# RECEIVED-side bonus — see _unconditional_received_bonus_amount — after every
# dealt-side replacement, since it acts on "the amount that would be dealt to"
# the target, which is the fully source-resolved amount.
static func preview_combat_damage_amount(state: GameState, db, source_id: String,
		amount: int, assume_weapon: String = "", target_id: String = "") -> int:
	if amount <= 0 or db == null:
		return amount
	# Dealt-side replacements (typed bonus, unconditional bonus, doubling) only
	# read "if your hero would deal damage" auras — an ally attacker (Morik vs
	# a Berserker Stance hero) never qualifies for these.
	if _is_hero(state, source_id):
		var dmg_type := ""
		if assume_weapon != "":
			var w := state.get_card(assume_weapon)
			if w:
				var wdef := db.get_def(w.card_def_id) as CardDef
				if wdef:
					dmg_type = wdef.dmg_type
		if dmg_type == "":
			dmg_type = _combat_damage_type(state, source_id, db)
		var p := {"source": source_id, "amount": amount, "dmg_type": dmg_type}
		p["amount"] = _typed_damage_bonus_amount(state, db, p)
		p["amount"] = _unconditional_dealt_bonus_amount(state, db, p)
		p["amount"] = _fire_doubled_amount(state, db, p)
		amount = int(p["amount"])
	# Received-side (Berserker Stance's "if your hero would be dealt damage")
	# reads the TARGET, independent of what the source is — an ally attacker's
	# combat damage is boosted just the same as a hero's.
	if target_id != "":
		amount = _unconditional_received_bonus_amount(state, db, target_id, amount)
	return amount


# `self_keyword_while_form:KEYWORD` - the keyword a card grants ITSELF while its
# controller controls a Form, or "" when the def has none.
static func self_keyword_while_form(def: CardDef) -> String:
	if not def or def.effects == "":
		return ""
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "self_keyword_while_form" and parts.size() > 1:
			return parts[1].strip_edges().to_lower()
	return ""


# Does `player_id` control a Form in play? A Form is a card carrying the Form (N)
# slot tag (is_form_def), in the hero row, read through effective_def.
static func controls_form(state: GameState, player_id: String, db) -> bool:
	for c in state.cards_in_zone(player_id + "_hero_row"):
		if is_form_def(state.effective_def(c.instance_id, db)):
			return true
	return false


static func _has_keyword(card: CardInstance, keyword: String, db,
		state: GameState = null) -> bool:
	if keyword in card.granted_keywords:
		return true
	# Buff-granted keywords with a duration (Hidden Enemies: "Target ally has
	# ferocity this turn") — a Buff with stat "grant_<keyword>". Expires with
	# the normal end-of-turn buff sweep and clears on leaving play, which plain
	# granted_keywords (recomputed continuous grants) don't do per-turn.
	for b in card.active_buffs:
		if b.stat == "grant_" + keyword and b.amount > 0:
			return true
	# "Ongoing: All allies have <keyword>." (Lust for Battle, From the Shadows).
	# A board-wide continuous grant, so it can't live on the card the way the
	# two grants above do — it is read LIVE here, from whatever aura cards are
	# in play at this instant. That is what makes it cover BOTH parties' allies
	# and allies that entered play after the aura resolved, and makes the grant
	# lift the moment the aura leaves play. `state` is optional only because a
	# handful of def-only probes have no state to give; every gate site that
	# governs an aura-granted keyword passes it.
	if state != null and _ally_keyword_aura(state, keyword, db) \
			and _is_ally(state, card.instance_id):
		return true
	# "Ongoing: Your Pets have <keyword>." (Protect the Master). The same live
	# read as the aura above, but controller-relative and narrowed to Pets — so
	# it only ever grants to Pets in the aura controller's own party.
	if state != null and _is_pet(state, card.instance_id, db) \
			and _pet_keyword_aura(state, card.controller, keyword, db):
		return true
	# "<Race>s in your party have <keyword>." (King Magni Bronzebeard). The same
	# live read again, controller-relative like the Pet one, but narrowed by RACE
	# instead of by subtype — and "party" is the hero AND the ally row, so a
	# DWARF HERO is granted it too (the heal_party convention).
	if state != null and _race_keyword_aura(
			state, card.controller, card.instance_id, keyword, db):
		return true
	# "Your hero has <keyword>." (Sentry Gwynn). The same live read again, but the
	# recipient is the aura controller's own HERO — so an ally of theirs, and the
	# opponent's hero, are never granted anything. Live, so it lifts the instant
	# the source leaves play.
	if state != null and _is_hero(state, card.instance_id) \
			and _hero_keyword_aura(state, card.controller, keyword, db):
		return true
	# "Your hero is in bear form. (Has protector.)" — a keyword the hero has by
	# virtue of the FORM it is in, read off GameState.FORM_GRANTS by NAME rather
	# than off a segment on the Form card. Live like every grant above, so it
	# lifts the instant the Form breaks or leaves play. This is what replaced the
	# bare `hero_has_protector` flag and its separate branch in
	# get_legal_protectors — bear form's protector now arrives through the one
	# funnel every other keyword uses.
	if state != null and _is_hero(state, card.instance_id) \
			and state.hero_form_keyword(card.controller, keyword, db):
		return true
	# "Ongoing: Attached ally has <keyword>." (Lessons in Lurking). An ATTACHMENT
	# grant, so it lives neither on the card (like a Buff) nor on a card in a row
	# (like the auras above) — it is read live off the host's own attachments, and
	# lifts the instant the attachment leaves play, which killing the host does for
	# free (400.5). Deliberately NOT gated on the recipient being an ally: the
	# attach description is what restricts the host, and a future
	# `attach:hero_or_ally` card printing the same clause needs no new branch.
	if state != null and db and state.attachment_grants_keyword(
			card.instance_id, keyword, db):
		return true
	# "<This> has <keyword> while you control a Form." (Snig Feralsnout). A
	# conditional self-grant, read live off the card's own effective def (a
	# blanked card loses it - 700.1/700.3) and the controller's board, so it
	# lifts the instant the Form leaves play.
	if state != null and db:
		var sk_kw := self_keyword_while_form(state.effective_def(card.instance_id, db))
		if sk_kw == keyword and controls_form(state, card.controller, db):
			return true
	# The card's OWN printed keywords. Rule 700.1 makes a keyword a power, so
	# this is the one branch Polymorph silences — read off the effective def
	# (700.3). Every grant above is deliberately left alone: the errata is
	# explicit that a blanked card "can later gain powers".
	if db and state != null:
		var def := state.effective_def(card.instance_id, db)
		if def and keyword in def.keywords:
			return true
	elif db:
		var pdef := db.get_def(card.card_def_id) as CardDef
		if pdef and keyword in pdef.keywords:
			return true
	return false


# True when EITHER player controls an in-play card granting `keyword` to all
# allies (`all_allies_keyword:<keyword>`). "All allies" is board-wide, so unlike
# _allies_attack_locked / _protect_locked this scans both players' rows and is
# not relative to a controller — a Horde Lust for Battle gives the Alliance
# player's allies ferocity too. Evaluated live, never cached.
static func _ally_keyword_aura(state: GameState, keyword: String, db) -> bool:
	if not db or keyword == "":
		return false
	for pid in state.players:
		for zone_suffix in ["_hero_row", "_ally_row"]:
			for card in state.cards_in_zone(pid + zone_suffix):
				var def := state.effective_def(card.instance_id, db)
				if not def or def.effects == "":
					continue
				for entry in def.effects.split("|"):
					var parts := entry.strip_edges().split(":")
					if parts[0].strip_edges() == "all_allies_keyword" \
							and parts.size() > 1 and parts[1].strip_edges() == keyword:
						return true
	return false


# True when `player_id` controls an in-play card granting `keyword` to their own
# Pets (`friendly_pets_keyword:<keyword>` — Protect the Master). Unlike
# _ally_keyword_aura this is controller-relative: only the aura controller's
# rows are scanned, so an opposing Pet is never granted anything. Evaluated
# live, never cached.
static func _pet_keyword_aura(state: GameState, player_id: String,
		keyword: String, db) -> bool:
	if not db or keyword == "" or player_id == "":
		return false
	for zone_suffix in ["_hero_row", "_ally_row"]:
		for card in state.cards_in_zone(player_id + zone_suffix):
			var def := state.effective_def(card.instance_id, db)
			if not def or def.effects == "":
				continue
			for entry in def.effects.split("|"):
				var parts := entry.strip_edges().split(":")
				if parts[0].strip_edges() == "friendly_pets_keyword" \
						and parts.size() > 1 and parts[1].strip_edges() == keyword:
					return true
	return false


# True when `player_id` controls an in-play card granting `keyword` to every
# card of a given RACE in their party (`friendly_race_keyword:<race>:<keyword>` —
# King Magni Bronzebeard's "Dwarves in your party have protector").
#
# Controller-relative like _pet_keyword_aura, so an opposing Dwarf is never
# granted anything. Two things differ from that one:
#
#   * The filter is a RACE, matched as a substring of the recipient's tags or
#     subtype — the two CSV conventions differ (a real ally carries "Dwarf
#     Warrior" in `tags`, a TOKEN carries it in `subtype`), so both are read,
#     exactly as _play_trigger_watches does.
#   * "In your party" is the hero AND the ally row (the heal_party / party-size
#     convention), so a Dwarf HERO qualifies — and so does the source itself
#     when it is of that race, which Magni is.
#
# Evaluated live, never cached: it covers allies that arrive after the aura and
# lifts the instant the source leaves play.
static func _race_keyword_aura(state: GameState, player_id: String,
		card_id: String, keyword: String, db) -> bool:
	if not db or keyword == "" or player_id == "":
		return false
	# The recipient must be IN that player's party — their hero or their ally row.
	var recipient := state.get_card(card_id)
	if not recipient:
		return false
	var ps := state.players.get(player_id) as PlayerState
	var in_party := (ps != null and ps.hero_instance_id == card_id) \
		or recipient.zone_id == player_id + "_ally_row"
	if not in_party:
		return false
	var r_def := state.effective_def(recipient.instance_id, db)
	if not r_def:
		return false
	for zone_suffix in ["_hero_row", "_ally_row"]:
		for card in state.cards_in_zone(player_id + zone_suffix):
			var def := state.effective_def(card.instance_id, db)
			if not def or def.effects == "":
				continue
			for entry in def.effects.split("|"):
				var parts := entry.strip_edges().split(":")
				if parts[0].strip_edges() != "friendly_race_keyword" or parts.size() < 3:
					continue
				if parts[2].strip_edges() != keyword:
					continue
				var race: String = parts[1].strip_edges()
				if race != "" and (race in r_def.tags or race in r_def.card_subtype):
					return true
	return false


# True when `player_id` controls an in-play card granting `keyword` to their own
# HERO (`hero_keyword:<keyword>` — Sentry Gwynn). Controller-relative like
# _pet_keyword_aura, and narrowed to the hero: the source may be an ally, an
# ongoing ability or equipment, but the grant only ever reaches the one hero.
# Evaluated live, never cached.
static func _hero_keyword_aura(state: GameState, player_id: String,
		keyword: String, db) -> bool:
	if not db or keyword == "" or player_id == "":
		return false
	var sources: Array[CardInstance] = []
	for zone_suffix in ["_hero_row", "_ally_row"]:
		sources.append_array(state.cards_in_zone(player_id + zone_suffix))
	# ATTACHMENTS grant too (Rockbiter Weapon: "Ongoing: ... Your hero has
	# protector"). An attachment lives in the shared "attached" zone rather than
	# in a row, so without this it would be a completely silent no-op. Filtered
	# on the ATTACHMENT's own controller — "your hero" is the caster's, which is
	# what _resolve_attach sets and what follows the attachment if control of it
	# ever changes; the HOST has no say in it, so an attachment of ours sitting
	# on an opposing weapon would still grant to OUR hero. Same scan shape as
	# GameState._marked_target_atk_aura. Rule 400.5 does the cleanup for free:
	# a host that leaves play takes the attachment, and the grant, with it.
	for att in state.cards_in_zone("attached"):
		if att.controller == player_id:
			sources.append(att)
	for card in sources:
		var def := state.effective_def(card.instance_id, db)
		if not def or def.effects == "":
			continue
		for entry in def.effects.split("|"):
			var parts := entry.strip_edges().split(":")
			if parts[0].strip_edges() == "hero_keyword" \
					and parts.size() > 1 and parts[1].strip_edges() == keyword:
				return true
			# Prowl (outland_25): "Your hero has stealth while in cat form" =
			# `hero_keyword_in_form:FORMS:KEYWORD`, FORMS a `+`-joined list. The
			# form is read LIVE off the form name (hero_form_states), so the grant
			# lifts the instant the form leaves play.
			if parts[0].strip_edges() == "hero_keyword_in_form" \
					and parts.size() > 2 and parts[2].strip_edges() == keyword:
				var forms := state.hero_form_states(player_id, db)
				for f in parts[1].strip_edges().split("+"):
					if f.strip_edges().to_lower() in forms:
						return true
	return false


# ── Combat window helpers ──────────────────────────────────────────────────────

# Called when the Attack Window closes (both players passed, chain empty).
# Runs the protect point or opens the Defend Window.
static func _close_attack_window(state: GameState, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	# Rule 602.2: if either combatant left play during the window, go to conclusion.
	if not state.is_in_play(state.combat_attacker) \
			or not state.is_in_play(state.combat_defender):
		events.append_array(_do_combat_conclusion(state, db))
		return events
	# Protect point — still not using the chain (rule 602.2).
	var protectors := get_legal_protectors(state, state.combat_attacker, state.combat_defender, db)
	if not protectors.is_empty():
		state.in_protect_point = true
		events.append(GameEvent.protect_point_opened(
			state.combat_attacker, state.combat_defender, protectors))
	else:
		events.append_array(_open_defend_window(state, db))
	return events


# Opens the Defend Window (rule 602.3): the proposed defender becomes the defender
# and both players get another priority window before damage. If the defender is
# a hero whose controller can strike with a weapon, the defending strike point
# opens first (602.3 — "at this time and only at this time", no chain).
static func _open_defend_window(state: GameState, db = null) -> Array[GameEvent]:
	# If either combatant left play, skip straight to conclusion.
	if not state.is_in_play(state.combat_attacker) \
			or not state.is_in_play(state.combat_defender):
		return _do_combat_conclusion(state, db)
	# Rule 602.3: the proposed defender becomes the defender NOW, so "when this
	# defends" powers (Grunt Baranka) trigger here — "immediately after the
	# protect point", as the rulebook's own example for her puts it. The effects
	# go on the chain as the defend window opens, below.
	_collect_combat_triggers(state, db, "defend")
	# 602.3: the protect point is over, so combat_defender is now the SETTLED
	# defender. Barman Shanker's errata'd bonus keys on this.
	state.combat_defender_settled = true
	var strike := _open_strike_point(state, state.combat_defender, "defend", db)
	if not strike.is_empty():
		return strike
	return _open_combat_window(state, "defend", db)


# Open an attack or defend window and add any waiting triggered effects to the
# chain (602.1 / 602.3 — both say exactly that). The ONE place a combat window
# opens: the strike point, the ready-on-strike point, the ready-on-attack point
# and the attack-exhaust point all hold a window up and then hand it here, so a
# combat trigger can never be skipped by whichever of them happened to fire.
static func _open_combat_window(state: GameState, side: String,
		db = null) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if side == "attack":
		state.combat_attack_window = true
		events.append(GameEvent.attack_window_opened(
			state.combat_attacker, state.combat_defender))
	else:
		state.combat_defend_window = true
		events.append(GameEvent.defend_window_opened(
			state.combat_attacker, state.combat_defender))
	# Drained one at a time — pass_priority announces the next once this link has
	# resolved, and closes the window only when the queue is empty.
	events.append_array(advance_combat_triggers(state, db))
	return events


# ── Combat — resolution ────────────────────────────────────────────────────────

static func _resolve_propose_combat(state: GameState, action: PendingAction,
		db = null) -> Array[GameEvent]:
	var attacker_id: String = action.params.get("attacker_id", "")
	var defender_id: String = action.params.get("defender_id", "")
	var attacker := state.get_card(attacker_id)
	var defender := state.get_card(defender_id)

	# Rule 601.3: recheck legality as proposal resolves.
	# If either combatant is gone or now illegal, proposal fizzles — NO exhaust.
	# A "can't attack this turn" modifier applied in response (e.g. Litori
	# Frostburn) makes the proposal illegal here — the attacker never exhausts
	# and combat never starts. Once the combat step HAS started (attack window
	# open), the same modifier is too late to stop it (602.1: the attacker is
	# already attacking; "can't attack" is not a remove-from-combat effect).
	if not attacker or not defender \
			or not state.is_in_play(attacker_id) \
			or not state.is_in_play(defender_id) \
			or attacker.is_exhausted \
			or _has_keyword(attacker, "cant_attack", db, state) \
			or attacker.has_restriction("cannot_attack") \
			or _attacker_barred_from(attacker, defender_id) \
			or _attacker_narrowed_away_from(state, attacker, defender_id, db) \
			or _has_keyword(defender, "elusive", db, state):
		return [GameEvent.make("action_fizzled", {
			"action_type": "propose_combat", "reason": "illegal_at_resolution",
		})]

	# Rule 602.1: combat step starts — attacker exhausts now, then Attack Window opens.
	var events: Array[GameEvent] = []
	state.combat_attacker = attacker_id
	state.combat_defender = defender_id
	# 602.1: this is the PROPOSED defender — the protect point hasn't happened
	# yet, so nothing that keys on a settled defender (Barman Shanker) is on.
	state.combat_defender_settled = false
	events.append_array(GameLogic.exhaust_card(state, attacker_id))
	events.append(GameEvent.combat_started(attacker_id, defender_id))
	# Turn event log: "that haven't attacked this turn" (The Relics of Wakening).
	# Recorded HERE and not at proposal time, because per 602.1 a proposed
	# attacker only BECOMES an attacker as the proposal resolves — a proposal
	# fizzled by the 601.3 recheck above never made anything attack. The
	# controller/row facts are snapshotted (log rule 2): by read time the card
	# may be in a graveyard or under new control.
	var atk_zone := state.zones.get(attacker.zone_id) as Zone
	state.record("character_attacked", {
		"card_id":    attacker_id,
		"controller": attacker.controller,
		"is_ally":    atk_zone != null and atk_zone.zone_type == "ally_row",
	})
	# Rule 602.1: "when this attacks" powers TRIGGER now (Morik, Donna Calister,
	# Berserking), but the effects they create are added to the chain as the
	# attack window opens, below — they are respondable links, not inline
	# resolutions. See the combat-trigger framework section.
	_collect_combat_triggers(state, db, "attack")
	# Rule 602.1: the attacking player can strike with weapons now (and only
	# now), before the attack window opens. Doesn't use the chain.
	var strike := _open_strike_point(state, attacker_id, "attack", db)
	if not strike.is_empty():
		events.append_array(strike)
		return events
	# Windseer Tarus: "When [this] attacks for the first time each turn, you may
	# pay X. If you do, ready him." Opens a pending choice mirroring the strike
	# point, before the attack window (the trigger fires as the combat step starts).
	# Resolved immediately, not via the chain — see data/rules_deviations.md
	# "Windseer Tarus".
	var ready_pt := _open_ready_on_attack_point(state, attacker_id, db)
	if not ready_pt.is_empty():
		events.append_array(ready_pt)
		return events
	events.append_array(_open_combat_window(state, "attack", db))
	return events



# Opens a ready-on-attack point (Windseer Tarus) for the attacker's controller if
# the attacker has the `ready_on_attack:COST` flag, this is its first attack this
# turn, and the controller can afford COST. Marks the once-per-turn trigger as
# fired (whether or not the player ends up paying). Returns [] when nothing to
# offer, so the caller falls through to opening the attack window directly.
static func _open_ready_on_attack_point(state: GameState, attacker_id: String,
		db) -> Array[GameEvent]:
	if not db:
		return []
	var atk := state.get_card(attacker_id)
	if not atk:
		return []
	var def := state.effective_def(atk.instance_id, db)
	var cost := -1
	if def and def.effects != "":
		for seg in def.effects.split("|"):
			var p := seg.strip_edges().split(":")
			if p[0].strip_edges() == "ready_on_attack":
				cost = int(p[1]) if p.size() > 1 else 0
				break
	# Windfury Totem (`party_ready_on_attack:COST`): "When each hero or ally in
	# your party attacks for the first time each turn, you may pay X. If you do,
	# ready that character." A party-wide grant — falls back to the controller's
	# in-play totem when the attacker has no own `ready_on_attack` flag. Both
	# share the `attacked_this_turn` gate below, so a character covered by BOTH
	# (e.g. Windseer Tarus under a Windfury Totem) still gets only ONE ready per
	# turn — it can attack + ready once, never twice over.
	if cost < 0:
		cost = _party_ready_on_attack_cost(state, atk.controller, db)
	if cost < 0:
		return []
	# "for the first time each turn" — only offer once per turn.
	if int(atk.counters.get("attacked_this_turn", 0)) > 0:
		return []
	atk.counters["attacked_this_turn"] = 1
	if state.get_available_resources(atk.controller) < cost:
		return []
	state.pending_ready_player  = atk.controller
	state.pending_ready_card_id = attacker_id
	state.pending_ready_cost    = cost
	return [GameEvent.ready_on_attack_opened(atk.controller, attacker_id, cost)]


# Windfury Totem: the lowest `party_ready_on_attack:COST` among controller's
# in-play cards (a party-wide "ready that character on its first attack" grant),
# or -1 when the controller has none in play. Read live — the grant lifts the
# moment the totem leaves play.
static func _party_ready_on_attack_cost(state: GameState, controller: String,
		db) -> int:
	if not db:
		return -1
	var best := -1
	for card in state.cards_in_play(controller):
		var d := state.effective_def(card.instance_id, db)
		if not d or d.effects == "":
			continue
		for seg in d.effects.split("|"):
			var p := seg.strip_edges().split(":")
			if p[0].strip_edges() == "party_ready_on_attack":
				var c := int(p[1]) if p.size() > 1 else 0
				if best < 0 or c < best:
					best = c
	return best


# Entry point for the ready-on-attack decision (NOT chain-based — called directly
# by the scene, like choose_strike). pay == false means decline. Pays the cost and
# readies the attacker (it stays the combat_attacker, so this combat proceeds; it's
# ready again afterward to attack a second time), then opens the held attack window.
static func choose_ready_on_attack(state: GameState, pay: bool,
		db = null) -> Array[GameEvent]:
	if state.pending_ready_player == "":
		return []
	var player_id := state.pending_ready_player
	var card_id   := state.pending_ready_card_id
	var cost      := state.pending_ready_cost
	state.pending_ready_player  = ""
	state.pending_ready_card_id = ""
	state.pending_ready_cost    = 0

	var events: Array[GameEvent] = []
	if pay and state.is_in_play(card_id) \
			and state.get_available_resources(player_id) >= cost:
		if cost > 0:
			events.append_array(_pay_resources(state, player_id, cost, db))
		events.append_array(GameLogic.ready_card(state, card_id))
		events.append(GameEvent.readied_on_attack(player_id, card_id, cost))

	# Open the attack window this ready point was holding up. Any attack-exhaust
	# trigger the attacker also carries is queued on pending_combat_triggers and
	# is announced from there (a card carrying both flags gets the payment point
	# first, then the targeted trigger on the chain).
	events.append_array(_open_combat_window(state, "attack", db))
	return events


# Armor subtypes (rule 304 — the printed type line reads "Armor — <subtype>").
# Every Equipment card is armor, a weapon or an item; the subtype is what tells
# them apart, so a weapon (Sword, Axe…) and an item (Item) are never armor.
const ARMOR_SUBTYPES := ["cloth", "leather", "mail", "plate", "shield"]


static func _is_armor_equipment(state: GameState, card_id: String, db) -> bool:
	if not _is_in_play_equipment(state, card_id, db):
		return false
	var card := state.get_card(card_id)
	if not card:
		return false
	var def := db.get_def(card.card_def_id) as CardDef
	if not def:
		return false
	return def.card_subtype.strip_edges().to_lower() in ARMOR_SUBTYPES


# Entry point for the protect-point decision (NOT chain-based — called directly
# by the scene after the defending player makes their choice).
# protector_id == "" means the defending player chose to skip protection.
static func choose_protector(state: GameState, protector_id: String,
		db = null) -> Array[GameEvent]:
	if not state.in_protect_point:
		return []
	state.in_protect_point = false

	var events: Array[GameEvent] = []
	var defender := state.get_card(state.combat_defender)
	var defending_player := defender.controller if defender else ""

	if protector_id != "" and state.is_in_play(protector_id):
		# Rule 602.2: exhaust the protector; it becomes the new defender.
		events.append_array(GameLogic.exhaust_card(state, protector_id))
		state.combat_defender = protector_id
		state.combat_protector = protector_id
		events.append(GameEvent.protect_chosen(protector_id, defending_player))
	else:
		events.append(GameEvent.protect_chosen("", defending_player))

	# Rule 602.3: protect point concludes, now open the Defend Window.
	events.append_array(_open_defend_window(state, db))
	return events


# Rule 603: simultaneous damage + PPP + win check.
static func _do_combat_conclusion(state: GameState, db = null) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var attacker_id := state.combat_attacker
	var defender_id := state.combat_defender

	var attacker := state.get_card(attacker_id) if attacker_id != "" else null
	var defender := state.get_card(defender_id) if defender_id != "" else null

	# Rule 603.1b: if either side is gone, no damage.
	if not attacker or not defender \
			or not state.is_in_play(attacker_id) \
			or not state.is_in_play(defender_id):
		# Announce WHY nothing happened: the combat is cancelled, not resolved.
		# The renderer uses this (and the cancelled flag below) to show a notice
		# and skip the attack animation.
		var reason := "defender_gone"
		if attacker_id == "":
			reason = "attacker_removed"   # Blink & co. cleared combat_attacker
		elif not attacker or not state.is_in_play(attacker_id):
			reason = "attacker_gone"
		elif defender_id == "":
			# Avanthera removed HERSELF from combat as the defender (602.4) —
			# the character is still in play, so "left play" would be a lie.
			reason = "defender_removed"
		state.combat_attacker = ""
		state.combat_defender = ""
		state.combat_protector = ""
		state.combat_defender_settled = false
		state.combat_struck_weapons.clear()   # 303.2a — associations end with the combat step
		state.combat_atk_bonus.clear()        # "this combat" grants end too (Berserking)
		state.pending_combat_triggers.clear() # undrained triggers die with the step
		events.append(GameEvent.combat_cancelled(attacker_id, defender_id, reason))
		events.append(GameEvent.combat_concluded(attacker_id, defender_id, 0, 0, true))
		_clear_damage_prevention(state)   # threat gone — unspent block expires
		return events

	# Rule 603.1: both deal damage simultaneously.
	# Capture ATK values BEFORE applying any damage to either side, and before
	# clearing combat_attacker below — "while attacking" modifiers (Zorm,
	# Rayder, For the Horde!) key off state.combat_attacker in get_atk, so it
	# must still be set while these are computed.
	var atk_dmg := state.get_atk(attacker_id, db)   # to defender
	var def_dmg := state.get_atk(defender_id, db)   # to attacker (0 for heroes, per 205.1)
	# Rule glossary "Long-Range": while attacking, defenders can't deal combat damage.
	# Ancient Bone Bow grants long-range for the combat when the wielder strikes it.
	if _has_keyword(attacker, "long_range", db, state) \
			or _struck_weapon_grants_long_range(state, attacker_id, db):
		def_dmg = 0
	# Typed replacement effects on combat damage (Aspect of the Hawk's ranged +1
	# on a struck Blackcrow, Shadowform, World in Flames). Read BEFORE the struck-
	# weapon associations are cleared below — the damage type comes from them.
	atk_dmg = _combat_replacements(state, db, attacker_id, atk_dmg, defender_id)
	def_dmg = _combat_replacements(state, db, defender_id, def_dmg, attacker_id)
	# Annihilator: "can't be prevented" is scoped to the weapon the hero STRUCK
	# with this combat, so both sides must be read before the associations are
	# cleared below (303.2a).
	var atk_unpreventable := GameLogic.is_damage_unpreventable(state, db, attacker_id, true)
	var def_unpreventable := GameLogic.is_damage_unpreventable(state, db, defender_id, true)
	# Thrash Blade names ITSELF ("deals combat damage WITH Thrash Blade"), so —
	# like the unpreventability reads just above — the struck-weapon ids must be
	# captured before the associations are cleared below (303.2a).
	#
	# Filtered through `_associated_struck_weapons` HERE, once, rather than in
	# each of the five consumers: a weapon destroyed in the attack or defend
	# window stopped being associated when it left play (303.2a) and its trigger
	# went inactive with it (703.3), so the hero did not deal combat damage
	# "with" it. Doing it at the capture point is what stops the next named-weapon
	# trigger from silently reintroducing the bug.
	var atk_struck_weapons: Array = _associated_struck_weapons(state, attacker_id, db)
	var def_struck_weapons: Array = _associated_struck_weapons(state, defender_id, db)
	state.combat_attacker = ""
	state.combat_defender = ""
	state.combat_protector = ""
	state.combat_defender_settled = false
	state.combat_struck_weapons.clear()   # 303.2a — associations end with the combat step
	state.combat_atk_bonus.clear()        # "this combat" grants end too (Berserking)
	state.pending_combat_triggers.clear() # undrained triggers die with the step
	events.append(GameEvent.combat_concluded(attacker_id, defender_id, atk_dmg, def_dmg))

	# Trigger key facts, captured BEFORE damage lands (a combatant's zone / role
	# may change once damage is applied).
	var attacker_was_ally := _is_ally(state, attacker_id)
	var defender_was_ally := _is_ally(state, defender_id)
	var defender_ps := state.players.get(defender.controller) as PlayerState
	var defender_is_hero := defender_ps != null \
			and defender_ps.hero_instance_id == defender_id
	# The Shatterer's victim must be a HERO, and the hero can be either combatant
	# (it fires on a defending hero's retaliation too), so both roles are sampled.
	var attacker_ps := state.players.get(attacker.controller) as PlayerState
	var attacker_is_hero := attacker_ps != null \
			and attacker_ps.hero_instance_id == attacker_id
	# Brigg: "…deals combat damage to an ally WITH DAMAGE ON IT". The condition
	# describes the ally as the damage is dealt, i.e. damage it already carried —
	# Brigg's own combat damage does not qualify it. That has to be sampled here,
	# before the packets land, or every ally Brigg hits would trivially satisfy it
	# and the clause would mean nothing. See data/rules_deviations.md "Brigg".
	var attacker_was_damaged := attacker.damage_taken > 0
	var defender_was_damaged := defender.damage_taken > 0
	# Thorns: the reflect grants must be sampled BEFORE the packets land. 400.5
	# destroys an attachment along with a host that leaves play, so a host killed
	# by the very hit that triggered the reflect would otherwise have no Thorns
	# left to read by the time the trigger fires.
	var attacker_thorns := state.attachment_reflect_specs(attacker_id, db)
	var defender_thorns := state.attachment_reflect_specs(defender_id, db)
	# Skorn: her watchers are sampled here for the same reason, and 703.3c is
	# explicit about it — a Skorn killed by the very combat damage that triggered
	# her power still reflects it, her own damage included. See
	# collect_skorn_watchers.
	var skorn_watchers := collect_skorn_watchers(state, db)

	# Apply both damage packets first (deal_damage no longer auto-destroys),
	# then check fatalities on both after — true simultaneity.
	# combat_attack marks the attacker→defender packet — Brother Rhone's shield
	# only stops damage from ATTACKING allies, never a defender's retaliation.
	# "combat" marks BOTH packets (the retaliation is combat damage too, and the
	# stats care about that); "combat_attack" marks only the attacker→defender
	# one, which is the narrower fact Brother Rhone's shield keys on.
	# Kayleitha: "While Kayleitha is stealthed, prevent all combat damage that
	# would be dealt to her this turn." The shield is applied in
	# GameLogic.prevent, which must not call _has_keyword (the ONE stealth
	# funnel) from the primitives — so the answer is read HERE, live, at the
	# moment the packets are dealt, and handed down on `opts` exactly as
	# `unpreventable` is. Each packet carries the answer for its OWN target.
	var atk_tgt_stealthed := _has_keyword(defender, "stealth", db, state)
	var def_tgt_stealthed := _has_keyword(attacker, "stealth", db, state)
	var atk_events := GameLogic.deal_damage(state, attacker_id, defender_id, atk_dmg, db,
		{"unpreventable": atk_unpreventable, "combat_attack": true, "combat": true,
		"target_stealthed": atk_tgt_stealthed})
	events.append_array(atk_events)
	var def_events := GameLogic.deal_damage(state, defender_id, attacker_id, def_dmg, db,
		{"unpreventable": def_unpreventable, "combat": true,
		"target_stealthed": def_tgt_stealthed})
	events.append_array(def_events)
	_clear_damage_prevention(state)   # combat over — unspent block expires

	# Did the attacker actually LAND combat damage on the hero? (armor DEF / block
	# may have absorbed all of it — then the trigger doesn't fire.)
	var hero_dmg_landed := 0
	for ev in atk_events:
		if ev.event_type == "damage_dealt" and ev.payload.get("target", "") == defender_id:
			hero_dmg_landed += int(ev.payload.get("amount", 0))

	# PPP: state-based destruction check after both packets have landed.
	for cid in [defender_id, attacker_id]:
		var card := state.get_card(cid)
		if not card or not state.is_in_play(cid):
			continue
		if state.get_current_hp(cid, db) > 0:
			continue
		var zone := state.zones.get(card.zone_id) as Zone
		if zone and zone.zone_type == "hero_row":
			events.append(GameEvent.game_over(
				_other_player(state, card.controller), card.controller))
		else:
			# The killer is the OTHER combatant — the one whose packet landed on
			# this card — not whoever initiated the combat. Passing attacker_id
			# for both made an attacker that died to the retaliation read as
			# "destroyed by <itself>" in the log.
			var killer := attacker_id if cid == defender_id else defender_id
			events.append_array(_check_destroyed_trigger(state, cid, killer, db))

	# Skorn: consume the log entries for THIS combat's damage now, while the
	# pre-damage watcher snapshot is still the right answer (703.3c) and the
	# destroy bookkeeping above is settled. The packets are deferred at the very
	# end of the conclusion, not here — a deferred group can open an armor
	# prevention point, and the choice points below must not have to share one.
	# Consuming here is also what stops a nested defer_packets (Thorns, Holy
	# Shield's reflect, Flame Wrath) sweeping these entries with a watcher list
	# taken after the deaths.
	var skorn_reflects := collect_skorn_reflects(state, db, skorn_watchers)

	# Green Whelp Armor (rule 305.2 triggered equipment power): when an attacking
	# ally deals combat damage to the wielder's hero, the wielder MAY pay to bounce
	# that ally to its owner's hand. Opened here at conclusion; resolved directly
	# via choose_whelp_bounce() (like the strike point). Both hero and attacker must
	# still be in play, and the wielder must be able to afford the cost.
	events.append_array(_maybe_open_whelp_bounce(
		state, attacker_id, defender_id, defender.controller if defender else "",
		attacker_was_ally, defender_is_hero, hero_dmg_landed, db))

	# Feral Rage (rule 703): "When your hero is dealt combat damage while in bear
	# form, you may pay (1). If you do, draw a card." Scans BOTH packets — the
	# card has no role clause, so an attacking hero taking the defender's
	# retaliation qualifies just as a defending or protecting one does.
	events.append_array(_maybe_open_feral_rage(state, atk_events, def_events, db))

	# Randipan / Samuel Grey (rule 703): "When [this] deals combat damage to a
	# defending hero, ..." — fires only when the attacker's combat damage
	# actually LANDED on a defending hero (armor DEF/block absorbing all of it,
	# or a protecting ally taking the hit, means no trigger). Still fires if
	# the attacker died to a defensive weapon strike — the damage was dealt.
	events.append_array(_fire_combat_damage_to_hero_triggers(
		state, attacker_id, defender.controller if defender else "",
		defender_is_hero, hero_dmg_landed, db))

	# Najan Spiritbinder: "When [this] deals combat damage to a hero, you may
	# destroy target ability." See _fire_combat_dmg_hero_destroy_ability.
	events.append_array(_fire_combat_dmg_hero_destroy_ability(
		state, attacker_id, defender_id, atk_events, def_events, db))

	# Devilsaur Leggings (rule 305.2 triggered equipment power): "When your hero
	# deals combat damage to an ally, destroy that ally." Fires when the
	# wielder's hero dealt ≥1 combat damage to an ally this combat — as the
	# attacker hitting an ally defender, or as a protecting defender retaliating
	# onto an attacking ally. Mandatory (no cost/choice); a no-op if the ally
	# already died to the combat damage (the card matters when the ally survives).
	events.append_array(_fire_hero_combat_dmg_destroys_ally(
		state, attacker_id, defender_id, attacker_was_ally, defender_was_ally,
		atk_events, def_events, db))

	# Cold Blood ("When your hero deals damage to an ally this turn, destroy that
	# ally") — the same trigger point, but sourced from the turn event log, so it
	# covers a hero attacking an ally and a hero retaliating onto an attacking
	# ally without needing either case spelled out here. Both combat packets have
	# landed by now, so a defender that killed the hero's target still retaliated.
	events.append_array(_fire_cold_blood(state, db))

	# Stealth: "Destroy this card when your hero deals damage." The same log read,
	# so a hero that connected in this combat — attacking, retaliating or as a
	# protector — pays for the unblockable swing it just took.
	events.append_array(_fire_stealth_break(state, db))

	# Iceblade Hacker (rule 305.2 triggered equipment power): "When your hero
	# deals combat damage to an ally, that ally can't ready during its
	# controller's next ready step." Same trigger point as Devilsaur Leggings,
	# but applies the gouge ready-lock instead of a destroy — so it matters
	# when the ally SURVIVES the combat damage.
	events.append_array(_fire_hero_combat_dmg_locks_ally_ready(
		state, attacker_id, defender_id, attacker_was_ally, defender_was_ally,
		atk_events, def_events, db))

	# Wraith Scythe (rule 305.2 triggered equipment power): "When your hero
	# deals combat damage, it heals that amount of damage from itself." Devilsaur
	# Leggings' trigger point with BOTH of its restrictions dropped: the card
	# names no weapon (so it fires whatever the hero struck with, or nothing at
	# all) and names no victim (so damage to a hero counts as much as damage to
	# an ally). Runs AFTER the state-based destruction check above on purpose —
	# combat damage is simultaneous, so a hero that died to the retaliation is
	# already gone and heals nothing.
	events.append_array(_fire_hero_combat_dmg_heals_hero(
		state, attacker_id, defender_id, atk_events, def_events, db))

	# Thrash Blade (rule 305.2 triggered equipment power): "When your hero deals
	# combat damage with Thrash Blade for the first time on each of your turns,
	# ready Thrash Blade and your hero." Wraith Scythe's trigger point narrowed
	# to a NAMED weapon (like Annihilator's unpreventability) and gated once per
	# turn — see _fire_weapon_combat_dmg_readies.
	events.append_array(_fire_weapon_combat_dmg_readies(
		state, attacker_id, defender_id, atk_struck_weapons, def_struck_weapons,
		atk_events, def_events, db))

	# The Shatterer (rule 305.2 triggered equipment power): "When your hero deals
	# combat damage with The Shatterer to a hero, destroy one of that hero's
	# controller's weapons unless he pays (2)." Thrash Blade's named-weapon read
	# (combat_struck_weapons, not the generic _hero_wields_flag scan) with the
	# victim narrowed to a HERO — so it needs both roles' hero-ness, sampled with
	# the rest of the trigger facts above.
	events.append_array(_fire_weapon_combat_dmg_break(
		state, attacker_id, defender_id, atk_struck_weapons, def_struck_weapons,
		attacker_is_hero, defender_is_hero, atk_events, def_events, db))

	# Brain Hacker (rule 305.2 triggered equipment power): "When your hero deals
	# combat damage with Brain Hacker to a hero, that hero's controller discards
	# a card." The Shatterer's named-weapon read with the effect swapped for a
	# mandatory, choiceless discard — resolves inline through the ordinary
	# pending-discard machinery rather than a direct-call point.
	events.append_array(_fire_named_weapon_hero_discard(
		state, attacker_id, defender_id, atk_struck_weapons, def_struck_weapons,
		attacker_is_hero, defender_is_hero, atk_events, def_events, db))

	# Mugger's Belt (rule 305.2 triggered equipment power): "When your hero deals
	# combat damage to a hero, that hero's controller discards a card and you
	# draw a card." Brain Hacker's discard with the NAMED-WEAPON clause dropped —
	# the card names no weapon, so this is the generic _hero_wields_flag-style
	# hero_row scan (Wraith Scythe's read) and fires off a bare hero swing too —
	# plus a draw for the wielder. Victim must still be a HERO; no role clause.
	events.append_array(_fire_hero_combat_dmg_hero_discard_draw(
		state, attacker_id, defender_id,
		attacker_is_hero, defender_is_hero, atk_events, def_events, db))

	# Flame Wrath (rule 305.2 triggered equipment power): "When your hero deals
	# combat damage with Flame Wrath, your hero deals 1 fire damage to each
	# opposing hero and ally." Brain Hacker's named-weapon read with the victim
	# clause DROPPED (Wraith Scythe's breadth — damage to an ally counts as much
	# as damage to a hero) and the effect swapped for Rain of Fire's opposing-side
	# burn.
	events.append_array(_fire_named_weapon_aoe_opposing(
		state, attacker_id, defender_id, atk_struck_weapons, def_struck_weapons,
		atk_events, def_events, db))

	# Anger Management (rule 703 triggered ability power): "Ongoing: When your
	# hero deals combat damage with a weapon to a hero, put the top card of your
	# deck into your resource row face down and exhausted." The Shatterer's
	# struck-weapon read loosened from a NAMED weapon to ANY weapon (Wraith
	# Scythe's breadth), with the victim still narrowed to a HERO — mandatory and
	# choiceless, so it resolves inline like Brain Hacker rather than opening a
	# direct-call point.
	events.append_array(_fire_hero_weapon_dmg_ramp(
		state, attacker_id, defender_id, atk_struck_weapons, def_struck_weapons,
		attacker_is_hero, defender_is_hero, atk_events, def_events, db))

	# Brigg (rule 703 triggered ally power): "When Brigg deals combat damage to
	# an ally with damage on it, destroy that ally." Devilsaur Leggings' shape
	# with the source being the ALLY itself rather than the wielder's hero, and
	# gated on damage the target already carried (sampled before the packets).
	events.append_array(_fire_combat_dmg_destroys_damaged_ally(
		state, attacker_id, defender_id, attacker_was_ally, defender_was_ally,
		attacker_was_damaged, defender_was_damaged, atk_events, def_events, db))

	# Zy'lah Manslayer (rule 703 triggered ally power): "When Zy'lah Manslayer
	# deals combat damage to an ally, ready her." Brigg's shape without the
	# "with damage on it" condition, and pointed at the SOURCE rather than the
	# victim — so the victim dying to the hit is irrelevant, while a source that
	# died to the other packet readies nothing (ready_card no-ops out of play).
	events.append_array(_fire_combat_dmg_readies_self(
		state, attacker_id, defender_id, attacker_was_ally, defender_was_ally,
		atk_events, def_events, db))

	# Thorns (rule 400 attachment power): "When attached character is dealt combat
	# damage, it deals 1 nature damage to the source of that combat damage."
	# Mandatory, free, no choice and no announced target, so it resolves inline
	# rather than on the chain, beside the other conclusion triggers.
	events.append_array(_fire_thorns_reflects(
		state, attacker_id, defender_id, attacker_thorns, defender_thorns,
		atk_events, def_events, db))

	# Vestia Abiectus (rule 703 triggered ally power): "When Vestia Abiectus deals
	# combat damage, you may put an ability you control into its owner's hand."
	# Zy'lah's shape with BOTH of Brigg's restrictions gone (no victim clause, so a
	# hero counts; no role clause, so retaliating counts) and the effect OPTIONAL,
	# which is why it opens a direct-call point instead of resolving inline.
	events.append_array(_fire_combat_dmg_return_own_ability(
		state, attacker_id, defender_id, atk_events, def_events, db))

	# Holy Shield: combat damage its scoped shield prevented comes back at the
	# attacker. Both packets have landed by now, so the reflect is settled after
	# the trade rather than in the middle of it.
	events.append_array(_drain_shield_reflects(state, db))

	# Skorn: "When an ally is dealt damage, [she] deals that amount of shadow
	# damage to target hero in that ally's party." Off the turn event log, so a
	# trade reflects BOTH allies' damage — attacker and defender packets have
	# both landed by now — without either combat role being spelled out here.
	# The watchers come from the pre-damage snapshot, so a Skorn that died in
	# this very combat still pays (703.3c / 707.3).
	if not skorn_reflects.is_empty():
		events.append_array(defer_packets(state, db, skorn_reflects))

	return events


# on_combat_damage_destroys_damaged_ally ally flag (Brigg). See the call site in
# _do_combat_conclusion. Mirrors _fire_hero_combat_dmg_destroys_ally, with two
# differences: the flag is read off the SOURCE card's own def (it is an ally
# power, not an equipment the hero wields), and the victim must have carried
# damage BEFORE this combat's packets landed — `*_was_damaged` is sampled ahead
# of the damage for exactly that reason.
#
# Like the Devilsaur trigger this is mandatory (no cost, no choice) and is a
# no-op when the victim already died to the combat damage — the card matters
# when a damaged ally SURVIVES the hit. It fires in both combat roles, since the
# printed text says "deals combat damage", not "attacks": Brigg attacking into
# an ally defender, and Brigg as a defender retaliating onto an attacking ally.
static func _fire_combat_dmg_destroys_damaged_ally(state: GameState,
		attacker_id: String, defender_id: String,
		attacker_was_ally: bool, defender_was_ally: bool,
		attacker_was_damaged: bool, defender_was_damaged: bool,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	# Source attacking → ally defender that already had damage on it.
	if defender_was_ally and defender_was_damaged \
			and _card_has_flag(state, attacker_id, "on_combat_damage_destroys_damaged_ally", db) \
			and _combat_dmg_landed(atk_events, defender_id) > 0 \
			and state.is_in_play(defender_id):
		events.append_array(_destroy_card_trigger(state, defender_id, attacker_id, db))
	# Source defending → retaliation onto an attacking ally that already had damage.
	if attacker_was_ally and attacker_was_damaged \
			and _card_has_flag(state, defender_id, "on_combat_damage_destroys_damaged_ally", db) \
			and _combat_dmg_landed(def_events, attacker_id) > 0 \
			and state.is_in_play(attacker_id):
		events.append_array(_destroy_card_trigger(state, attacker_id, defender_id, db))
	return events


# on_combat_damage_readies_self ally flag (Zy'lah Manslayer). See the call site
# in _do_combat_conclusion. Brigg's _fire_combat_dmg_destroys_damaged_ally with
# two differences: there is no "with damage on it" clause (any ally she lands
# combat damage on triggers it, dead or alive — so nothing is sampled ahead of
# the packets), and the effect is aimed at the SOURCE, not the victim.
#
# Mandatory, free, no choice and no target, so nothing goes on the chain. Fires
# in both combat roles — the printed text says "deals combat damage", not
# "attacks": Zy'lah attacking into an ally defender, and Zy'lah as a defender
# (directly attacked, or having stepped in with her own Protector) retaliating
# onto an attacking ally. The latter is the card: protecting exhausts her
# (602.2) and the retaliation readies her to protect again.
#
# A source killed by the other packet readies nothing — GameLogic.ready_card
# no-ops on a card that is no longer in play, so no explicit guard is needed.
static func _fire_combat_dmg_readies_self(state: GameState,
		attacker_id: String, defender_id: String,
		attacker_was_ally: bool, defender_was_ally: bool,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	# Source attacking → ally defender.
	if defender_was_ally \
			and _card_has_flag(state, attacker_id, "on_combat_damage_readies_self", db) \
			and _combat_dmg_landed(atk_events, defender_id) > 0:
		events.append_array(GameLogic.ready_card(state, attacker_id))
	# Source defending → retaliation onto an attacking ally.
	if attacker_was_ally \
			and _card_has_flag(state, defender_id, "on_combat_damage_readies_self", db) \
			and _combat_dmg_landed(def_events, attacker_id) > 0:
		events.append_array(GameLogic.ready_card(state, defender_id))
	return events


# True when the card itself carries `flag` in its own def's effects recipe (an
# ally's own triggered power), as opposed to _hero_wields_flag's "a hero whose
# controller has an equipment carrying the flag".
static func _card_has_flag(state: GameState, card_id: String, flag: String,
		db) -> bool:
	if db == null:
		return false
	var card := state.get_card(card_id)
	if not card:
		return false
	return _has_effect_flag(state.effective_def(card_id, db), flag)


# hero_combat_dmg_locks_ally_ready equipment flag (Iceblade Hacker). See the
# call site in _do_combat_conclusion. Mirrors _fire_hero_combat_dmg_destroys_ally
# but sets the gouge_skip_ready counter (consumed at the ally controller's next
# ready step — TurnManager._enter_ready) instead of destroying the ally.
static func _fire_hero_combat_dmg_locks_ally_ready(state: GameState,
		attacker_id: String, defender_id: String,
		attacker_was_ally: bool, defender_was_ally: bool,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	# Hero as attacker → ally defender.
	if defender_was_ally \
			and _hero_wields_flag(state, attacker_id, "hero_combat_dmg_locks_ally_ready", db) \
			and _combat_dmg_landed(atk_events, defender_id) > 0 \
			and state.is_in_play(defender_id):
		state.get_card(defender_id).counters["gouge_skip_ready"] = 1
		events.append(GameEvent.make("card_ready_locked",
				{"card_id": defender_id, "source_id": attacker_id}))
	# Hero as protecting defender → retaliation onto the attacking ally.
	if attacker_was_ally \
			and _hero_wields_flag(state, defender_id, "hero_combat_dmg_locks_ally_ready", db) \
			and _combat_dmg_landed(def_events, attacker_id) > 0 \
			and state.is_in_play(attacker_id):
		state.get_card(attacker_id).counters["gouge_skip_ready"] = 1
		events.append(GameEvent.make("card_ready_locked",
				{"card_id": attacker_id, "source_id": defender_id}))
	return events


# hero_combat_dmg_heals_hero equipment flag (Wraith Scythe). See the call site
# in _do_combat_conclusion. Mirrors _fire_hero_combat_dmg_destroys_ally, but
# both of that trigger's conditions are gone: the victim's card type is
# irrelevant (the card says "deals combat damage", full stop) and so is which
# weapon — if any — the hero struck with, since unlike Annihilator the text
# doesn't name this card. The heal is the damage actually DEALT (prevention
# reduces it, 717.2b; 405.2 overkill counts in full), read off the packets'
# damage_dealt events. Mandatory, free, no target and no choice, so nothing goes
# on the chain; GameLogic.heal no-ops on an undamaged or out-of-play hero and on
# one under a "can't be healed" lock (Mortal Strike).
static func _fire_hero_combat_dmg_heals_hero(state: GameState,
		attacker_id: String, defender_id: String,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	# Hero as attacker → damage it dealt to the defender (hero or ally).
	if _hero_wields_flag(state, attacker_id, "hero_combat_dmg_heals_hero", db):
		events.append_array(GameLogic.heal(state, attacker_id,
				_combat_dmg_landed(atk_events, defender_id), db, attacker_id))
	# Hero as defender (attacked directly or protecting) → its retaliation.
	if _hero_wields_flag(state, defender_id, "hero_combat_dmg_heals_hero", db):
		events.append_array(GameLogic.heal(state, defender_id,
				_combat_dmg_landed(def_events, attacker_id), db, defender_id))
	return events


# weapon_combat_dmg_readies_self_and_hero equipment flag (Thrash Blade): "When
# your hero deals combat damage with [this weapon] for the first time on each
# of your turns, ready [this weapon] and your hero." Unlike
# _fire_hero_combat_dmg_heals_hero (any weapon or none) this names ITSELF, so
# the check is the same "was this specific card among the weapons struck this
# combat" read Annihilator's `combat_damage_unpreventable` uses
# (combat_struck_weapons), not the generic _hero_wields_flag scan.
#
# "On each of your turns" is the once-per-turn gate — a bookkeeping counter on
# the weapon (cleared at the controller's ready step, TurnManager._enter_ready)
# — AND restricts the trigger to the wielder's own turn: combat only happens
# during the turn player's action phase, so the hero-as-attacker branch is the
# one this ever fires from in practice, but the check is written generically
# (state.turn_player == wielder's controller) rather than assuming the role.
#
# Mandatory, free, no target, no choice — nothing goes on the chain. Readying
# an already-ready weapon/hero is a harmless no-op (GameLogic.ready_card).
static func _fire_weapon_combat_dmg_readies(state: GameState,
		attacker_id: String, defender_id: String,
		atk_struck_weapons: Array, def_struck_weapons: Array,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	# Hero as attacker → damage it dealt this combat.
	events.append_array(_maybe_ready_from_weapon_combat_dmg(
			state, attacker_id, atk_struck_weapons,
			_combat_dmg_landed(atk_events, defender_id), db))
	# Hero as defender (attacked directly or protecting) → its retaliation.
	events.append_array(_maybe_ready_from_weapon_combat_dmg(
			state, defender_id, def_struck_weapons,
			_combat_dmg_landed(def_events, attacker_id), db))
	return events


static func _maybe_ready_from_weapon_combat_dmg(state: GameState,
		hero_id: String, struck_weapons: Array, dmg_landed: int, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if dmg_landed <= 0:
		return events
	var hero := state.get_card(hero_id)
	if not hero:
		return events
	var ps := state.players.get(hero.controller) as PlayerState
	if not ps or ps.hero_instance_id != hero_id or state.turn_player != hero.controller:
		return events
	for weapon_id in struck_weapons:
		var weapon := state.get_card(weapon_id)
		if not weapon:
			continue
		var wdef := state.effective_def(weapon_id, db) as CardDef
		if not wdef or not _has_effect_flag(wdef, "weapon_combat_dmg_readies_self_and_hero"):
			continue
		if int(weapon.counters.get("weapon_dmg_readied_this_turn", 0)) > 0:
			continue
		weapon.counters["weapon_dmg_readied_this_turn"] = 1
		events.append_array(GameLogic.ready_card(state, weapon_id))
		events.append_array(GameLogic.ready_card(state, hero_id))
	return events


# ── The Shatterer (azeroth_334) ───────────────────────────────────────────────
# "When your hero deals combat damage with The Shatterer to a hero, destroy one
# of that hero's controller's weapons unless he pays (2)."
#
# Recipe `weapon_combat_dmg_break_weapon:COST` — the cost is an argument, so a
# differently-priced version is data only.
#
# A combat CONCLUSION trigger (rule 703), like Thrash Blade / Wraith Scythe — not
# a 602.1/602.3 chain trigger. It takes two of that family's restrictions and
# leaves the third off:
#   * NAMED WEAPON ("with The Shatterer") — the same "was this specific card
#     among the weapons struck this combat" read Annihilator's unpreventability
#     and Thrash Blade's ready use (combat_struck_weapons), NOT the generic
#     _hero_wields_flag scan. A hero striking a different weapon while a
#     Shatterer sits in the row triggers nothing.
#   * HERO victim ("to a hero") — damage to an ally never fires it, which is
#     Iceblade Hacker's clause inverted.
#   * NO ROLE CLAUSE — "deals combat damage", full stop, so a DEFENDING hero
#     retaliating with a struck Shatterer fires it exactly as an attacking one.
# It also requires damage actually DEALT: a swing prevented in full was never
# dealt (717.2b) and breaks nothing.
#
# "Unless he pays (2)" is the CR glossary "Unless": *that player may pay (2); if
# he does not, destroy the weapon.* So the VICTIM is offered the payment first
# and only a decline reaches the destruction — and being unable to pay is not a
# choice at all, so an unaffordable cost opens no payment point and goes straight
# to the destruction (Feral Rage's "the offer never opens when it can't be
# afforded", except that here the failure has a consequence).
#
# "One of that hero's controller's weapons" is a CHOICE, not a target — nothing
# is announced, so 706 Untargetable is irrelevant and it can never fizzle for
# want of a target. The card does not say "its controller chooses", so the pick
# belongs to the effect's controller: the STRIKER. It is skipped entirely when
# the victim controls exactly one weapon (a pick between one thing is not a
# decision), and with NO weapon on the victim's side nothing happens at all —
# there is nothing to destroy, hence nothing worth paying for and no payment
# point either.
#
# Both heroes can qualify from one combat (each striking a Shatterer at the
# other), so offers QUEUE and are drained one at a time. Per 707.3 the source is
# not re-checked: destroying the Shatterer in between changes nothing — and it is
# itself a legal pick, so a Shatterer can break a Shatterer.
#
# Both points are direct calls, NOT chain links — see data/rules_deviations.md
# "The Shatterer", which also records the two readings the printed text leaves
# open (the payment is asked first; the STRIKER picks the weapon).
static func _fire_weapon_combat_dmg_break(state: GameState,
		attacker_id: String, defender_id: String,
		atk_struck_weapons: Array, def_struck_weapons: Array,
		attacker_is_hero: bool, defender_is_hero: bool,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	# Hero as attacker → damage it dealt to a defending hero.
	_queue_weapon_break(state, attacker_id, defender_id, atk_struck_weapons,
			defender_is_hero, _combat_dmg_landed(atk_events, defender_id), db)
	# Hero as defender (attacked directly or protecting) → its retaliation onto
	# an attacking hero.
	_queue_weapon_break(state, defender_id, attacker_id, def_struck_weapons,
			attacker_is_hero, _combat_dmg_landed(def_events, attacker_id), db)
	return _open_next_weapon_break(state, db)


# Queues one Shatterer offer if this striker landed combat damage on a hero with
# a struck weapon carrying the flag. The weapon POOL is deliberately not read
# here — it is read live as the point opens, so a weapon destroyed by an earlier
# offer in the same queue is already gone from the next one.
static func _queue_weapon_break(state: GameState, striker_id: String,
		victim_id: String, struck_weapons: Array, victim_is_hero: bool,
		dmg_landed: int, db) -> void:
	if dmg_landed <= 0 or not victim_is_hero:
		return
	var striker := state.get_card(striker_id)
	var victim := state.get_card(victim_id)
	if not striker or not victim:
		return
	var ps := state.players.get(striker.controller) as PlayerState
	if not ps or ps.hero_instance_id != striker_id:
		return   # "your HERO deals combat damage"
	for weapon_id in struck_weapons:
		var wdef := state.effective_def(weapon_id, db) as CardDef
		if not wdef:
			continue
		var args := _effect_args(wdef, "weapon_combat_dmg_break_weapon")
		if args.is_empty():
			continue
		state.pending_weapon_break_queue.append({
			"payer":   victim.controller,
			"chooser": striker.controller,
			"cost":    int(args[0]),
		})


# Every in-play WEAPON `player_id` controls — the pool at stake. Read LIVE each
# time a point opens, so a weapon that left play meanwhile simply isn't in it.
static func get_weapon_break_candidates(state: GameState, player_id: String,
		db) -> Array:
	var out: Array = []
	if db == null or player_id == "":
		return out
	for card in state.cards_in_zone(player_id + "_hero_row"):
		if _is_weapon_equipment(state, card.instance_id, db):
			out.append(card.instance_id)
	return out


# Peek the front queued Shatterer offer and open the appropriate point. An empty
# weapon pool drops the offer outright (nothing to destroy → nothing to pay for);
# an unaffordable cost skips the payment point and goes straight to the pick.
static func _open_next_weapon_break(state: GameState, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if state.pending_weapon_break_payer != "" \
			or state.pending_weapon_break_chooser != "":
		return events   # one at a time
	while not state.pending_weapon_break_queue.is_empty():
		var entry: Dictionary = state.pending_weapon_break_queue[0]
		var payer := str(entry.get("payer", ""))
		var chooser := str(entry.get("chooser", ""))
		var cost := int(entry.get("cost", 0))
		var ids := get_weapon_break_candidates(state, payer, db)
		if ids.is_empty():
			state.pending_weapon_break_queue.pop_front()
			continue
		if state.get_available_resources(payer) < cost:
			# Can't pay — not a choice (glossary "Unless"). Straight to the pick.
			state.pending_weapon_break_queue.pop_front()
			events.append_array(_open_weapon_break_choice(state, chooser, ids, db))
			if state.pending_weapon_break_chooser != "":
				return events
			continue   # a lone weapon was destroyed inline — take the next offer
		state.pending_weapon_break_payer = payer
		state.pending_weapon_break_chooser = chooser
		state.pending_weapon_break_cost = cost
		state.pending_weapon_break_ids = ids
		events.append(GameEvent.weapon_break_pay_opened(payer, "", cost, ids))
		return events
	return events


# Hands the striker the "which weapon" pick — or, with exactly one candidate,
# destroys it inline.
static func _open_weapon_break_choice(state: GameState, chooser: String,
		ids: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if ids.is_empty():
		return events
	if ids.size() == 1:
		events.append_array(_destroy_weapon_break(state, chooser, str(ids[0]), db))
		return events
	state.pending_weapon_break_chooser = chooser
	state.pending_weapon_break_ids = ids
	events.append(GameEvent.weapon_break_choice_opened(chooser, "", ids))
	return events


static func _destroy_weapon_break(state: GameState, chooser: String,
		weapon_id: String, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if not state.is_in_play(weapon_id):
		return events
	events.append(GameEvent.weapon_break_resolved(chooser, weapon_id))
	events.append_array(_destroy_card_trigger(state, weapon_id, "", db))
	return events


# Entry point for the Shatterer payment (NOT chain-based — called directly by
# the scene, like choose_whelp_bounce). pay == false declines, which is what
# reaches the destruction.
static func choose_weapon_break_pay(state: GameState, pay: bool,
		db = null) -> Array[GameEvent]:
	if state.pending_weapon_break_payer == "":
		return []
	var payer := state.pending_weapon_break_payer
	var chooser := state.pending_weapon_break_chooser
	var cost := state.pending_weapon_break_cost
	state.pending_weapon_break_queue.pop_front()
	state.pending_weapon_break_payer = ""
	state.pending_weapon_break_chooser = ""
	state.pending_weapon_break_cost = 0
	state.pending_weapon_break_ids = []

	var events: Array[GameEvent] = []
	if pay and state.get_available_resources(payer) >= cost:
		events.append_array(_pay_resources(state, payer, cost, db))
		events.append(GameEvent.weapon_break_paid(payer, cost))
	else:
		# Re-read the pool rather than trusting the ids the point opened with.
		events.append_array(_open_weapon_break_choice(
				state, chooser, get_weapon_break_candidates(state, payer, db), db))
	if state.pending_weapon_break_chooser == "":
		events.append_array(_open_next_weapon_break(state, db))
	return events


# Entry point for the striker's "which weapon" pick. Mandatory — there is no
# decline, the payment window was the only way out — so an id outside the pool
# is refused rather than treated as a pass.
static func choose_weapon_break(state: GameState, weapon_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_weapon_break_chooser == "":
		return []
	if not state.pending_weapon_break_ids.has(weapon_id):
		return []
	var chooser := state.pending_weapon_break_chooser
	state.pending_weapon_break_chooser = ""
	state.pending_weapon_break_ids = []
	var events := _destroy_weapon_break(state, chooser, weapon_id, db)
	events.append_array(_open_next_weapon_break(state, db))
	return events


# ── Brain Hacker (azeroth_316) ────────────────────────────────────────────────
# "When your hero deals combat damage with Brain Hacker to a hero, that hero's
# controller discards a card."
#
# Recipe `hero_combat_dmg_named_weapon_discard:N` — The Shatterer's named-weapon
# read (combat_struck_weapons, NOT the generic _hero_wields_flag scan) with the
# victim narrowed to a HERO (Iceblade Hacker's ally clause inverted) and NO ROLE
# CLAUSE — "deals combat damage", full stop, so a defending hero retaliating with
# a struck Brain Hacker fires it exactly as an attacking one. Requires damage
# actually DEALT (717.2b — a swing prevented in full was never dealt and
# discards nothing).
#
# Unlike The Shatterer this is MANDATORY and CHOICELESS — no payment, no pick —
# so it resolves inline through the ordinary pending-discard machinery (the Mias
# the Putrid pattern) rather than opening a direct-call point. Two triggers
# landing on the SAME discarder in one combat (a mutual Brain Hacker trade is
# impossible — one hero, one struck weapon per combat — but a future card could
# still stack) accumulate their counts rather than the second silently
# replacing the first, following Shadow Bolt's `_fire_shadow_bolt` precedent.
static func _fire_named_weapon_hero_discard(state: GameState,
		attacker_id: String, defender_id: String,
		atk_struck_weapons: Array, def_struck_weapons: Array,
		attacker_is_hero: bool, defender_is_hero: bool,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	events.append_array(_queue_named_weapon_discard(state, attacker_id, defender_id,
			atk_struck_weapons, defender_is_hero,
			_combat_dmg_landed(atk_events, defender_id), db))
	events.append_array(_queue_named_weapon_discard(state, defender_id, attacker_id,
			def_struck_weapons, attacker_is_hero,
			_combat_dmg_landed(def_events, attacker_id), db))
	return events


# One striker's half of the discard — did it land combat damage on a hero with a
# struck weapon carrying the flag?
static func _queue_named_weapon_discard(state: GameState, striker_id: String,
		victim_id: String, struck_weapons: Array, victim_is_hero: bool,
		dmg_landed: int, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if dmg_landed <= 0 or not victim_is_hero:
		return events
	var striker := state.get_card(striker_id)
	var victim := state.get_card(victim_id)
	if not striker or not victim:
		return events
	var ps := state.players.get(striker.controller) as PlayerState
	if not ps or ps.hero_instance_id != striker_id:
		return events   # "your HERO deals combat damage"
	var discarder: String = victim.controller
	if discarder == "" or state.cards_in_zone(discarder + "_hand").is_empty():
		return events
	for weapon_id in struck_weapons:
		var wdef := state.effective_def(weapon_id, db) as CardDef
		if not wdef:
			continue
		var args := _effect_args(wdef, "hero_combat_dmg_named_weapon_discard")
		if args.is_empty():
			continue
		var n := int(args[0]) if args.size() > 0 else 1
		if state.pending_discard_player == discarder:
			state.pending_discard_count += n
		else:
			state.pending_discard_player = discarder
			state.pending_discard_count = n
		events.append(GameEvent.discard_choice_opened(discarder,
				state.pending_discard_count, "card_effect"))
	return events


# ── Mugger's Belt (dark_portal_256) ───────────────────────────────────────────
# "When your hero deals combat damage to a hero, that hero's controller discards
# a card and you draw a card."
#
# Recipe `hero_combat_dmg_hero_discard_draw:DISCARD:DRAW` — Brain Hacker's
# discard with its NAMED-WEAPON clause dropped: the text names no weapon, so
# this is the generic `_hero_wields_flag` scan (Wraith Scythe's / Devilsaur
# Leggings' read) rather than `combat_struck_weapons`, and it fires off a
# weapon strike, a bare hero swing or a weapon the hero never struck alike.
# The victim clause STAYS — the damage must land on a HERO (Iceblade Hacker's
# ally clause inverted) — and there is NO ROLE CLAUSE, so a defending hero
# retaliating fires it exactly as an attacking one. Requires damage actually
# DEALT (717.2b — a swing prevented in full was never dealt and does nothing);
# 405.2 overkill still counts as damage dealt.
#
# MANDATORY and CHOICELESS on both halves — no payment, no pick — so it resolves
# inline through the ordinary pending-discard machinery (the Mias the Putrid
# pattern) rather than opening a direct-call point. The discard is a no-op
# against an empty hand, and the DRAW happens either way: the two clauses are
# joined by "and", not by an "if you do" (709.2f), so an empty-handed opponent
# does not cost the wielder its card. The draw goes through GameLogic.draw_one,
# so the decked rule (410.6b) and Brain Freeze's lock both apply.
#
# Copies stack (one discard + one draw each), and two triggers landing on the
# same discarder accumulate their counts rather than the second replacing the
# first — `_fire_shadow_bolt`'s precedent. Per 707.3 the source is not
# re-checked once the damage has landed.
static func _fire_hero_combat_dmg_hero_discard_draw(state: GameState,
		attacker_id: String, defender_id: String,
		attacker_is_hero: bool, defender_is_hero: bool,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	events.append_array(_queue_belt_discard_draw(state, attacker_id, defender_id,
			defender_is_hero, _combat_dmg_landed(atk_events, defender_id), db))
	events.append_array(_queue_belt_discard_draw(state, defender_id, attacker_id,
			attacker_is_hero, _combat_dmg_landed(def_events, attacker_id), db))
	return events


# One striker's half — did its controller's HERO land combat damage on a hero
# while wearing equipment carrying the flag?
static func _queue_belt_discard_draw(state: GameState, striker_id: String,
		victim_id: String, victim_is_hero: bool, dmg_landed: int,
		db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if dmg_landed <= 0 or not victim_is_hero:
		return events
	var striker := state.get_card(striker_id)
	var victim := state.get_card(victim_id)
	if not striker or not victim:
		return events
	var ps := state.players.get(striker.controller) as PlayerState
	if not ps or ps.hero_instance_id != striker_id:
		return events   # "your HERO deals combat damage"
	var discarder: String = victim.controller
	for eq in state.cards_in_zone(striker.controller + "_hero_row"):
		var edef := state.effective_def(eq.instance_id, db) as CardDef
		if not edef or edef.card_type != "Equipment":
			continue
		var args := _effect_args(edef, "hero_combat_dmg_hero_discard_draw")
		if args.is_empty():
			continue
		var n_discard := int(args[0]) if args.size() > 0 else 1
		var n_draw := int(args[1]) if args.size() > 1 else 1
		# Discard: a no-op against an empty hand, and never a reason to skip the
		# draw — the clauses are joined by "and", not "if you do".
		if n_discard > 0 and discarder != "" \
				and not state.cards_in_zone(discarder + "_hand").is_empty():
			if state.pending_discard_player == discarder:
				state.pending_discard_count += n_discard
			else:
				state.pending_discard_player = discarder
				state.pending_discard_count = n_discard
			events.append(GameEvent.discard_choice_opened(discarder,
					state.pending_discard_count, "card_effect"))
		for _i in range(n_draw):
			events.append_array(_draw_one(state, striker.controller, db))
	return events


# ── Flame Wrath (azeroth_321) ─────────────────────────────────────────────────
# "When your hero deals combat damage with Flame Wrath, your hero deals 1 fire
# damage to each opposing hero and ally."
#
# Recipe `hero_combat_dmg_named_weapon_aoe_opposing:AMOUNT:DMG_TYPE` — Brain
# Hacker's named-weapon read (`combat_struck_weapons`, NOT the generic
# `_hero_wields_flag` scan, so striking a different weapon while a Flame Wrath
# sits in the row triggers nothing) with that card's victim clause DROPPED:
# the text says "deals combat damage", full stop, so damage to an ALLY defender
# fires it exactly as damage to a hero — Wraith Scythe's breadth. No role clause
# either, so a DEFENDING hero retaliating with a struck Flame Wrath fires it too.
# Damage must actually be DEALT (717.2b — a swing prevented in full was never
# dealt and burns nothing); 405.2 overkill still counts as damage dealt.
#
# The effect is Rain of Fire's `end_of_turn_hero_damage_opposing` sweep: the
# board is read HERE, at the conclusion, so an ally that arrived this combat is
# hit and one that died to the combat damage is not, and the controller's own
# side is never touched ("each OPPOSING hero and ally"). Non-targeted, so nothing
# is announced and 706 Untargetable is irrelevant.
#
# The source is the striker's HERO as printed, so World in Flames' fire doubling
# and Shadowform-style typed bonuses see it — but the packets are NOT tagged
# `from_ability`: an equipment power is not an ability, so Chromatic Cloak does
# not boost them (Ramstein's Lightning Bolts' reasoning). They go through
# `defer_packets`, so armor prevention opens normally in a fixed order (opposing
# allies first, then their hero).
#
# Mandatory, free, no target and no choice, so it resolves inline rather than on
# the chain, beside the other conclusion triggers.
static func _fire_named_weapon_aoe_opposing(state: GameState,
		attacker_id: String, defender_id: String,
		atk_struck_weapons: Array, def_struck_weapons: Array,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	events.append_array(_named_weapon_aoe_half(state, attacker_id,
			atk_struck_weapons, _combat_dmg_landed(atk_events, defender_id), db))
	events.append_array(_named_weapon_aoe_half(state, defender_id,
			def_struck_weapons, _combat_dmg_landed(def_events, attacker_id), db))
	return events


# One striker's half — did its controller's HERO land combat damage with a
# struck weapon carrying the flag? Copies stack, one sweep each.
static func _named_weapon_aoe_half(state: GameState, striker_id: String,
		struck_weapons: Array, dmg_landed: int, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if dmg_landed <= 0:
		return events
	var striker := state.get_card(striker_id)
	if not striker:
		return events
	var ps := state.players.get(striker.controller) as PlayerState
	if not ps or ps.hero_instance_id != striker_id:
		return events   # "your HERO deals combat damage"
	var foe := ""
	for pid in state.players:
		if pid != striker.controller:
			foe = pid
			break
	if foe == "":
		return events
	for weapon_id in struck_weapons:
		var wdef := state.effective_def(weapon_id, db) as CardDef
		if not wdef:
			continue
		var args := _effect_args(wdef, "hero_combat_dmg_named_weapon_aoe_opposing")
		if args.is_empty():
			continue
		var amount := int(args[0])
		var dmg_type := str(args[1]).strip_edges() if args.size() > 1 else ""
		if amount <= 0:
			continue
		var packets: Array = []
		for target in state.cards_in_zone(foe + "_ally_row").duplicate():
			packets.append({"source": striker_id, "target": target.instance_id,
				"amount": amount, "dmg_type": dmg_type})
		var foe_hero := state.get_hero(foe)
		if foe_hero:
			packets.append({"source": striker_id, "target": foe_hero.instance_id,
				"amount": amount, "dmg_type": dmg_type})
		if not packets.is_empty():
			events.append_array(defer_packets(state, db, packets))
	return events


# ── Anger Management (dark_portal_115) ────────────────────────────────────────
# "Arms Hero Required. Ongoing: When your hero deals combat damage with a
# weapon to a hero, put the top card of your deck into your resource row face
# down and exhausted."
#
# Recipe `hero_combat_dmg_weapon_ramp` on an ongoing Ability living in the
# hero_row (Sacred Duty / on_hero_defend_heal's board-scope shape — the source
# watches its controller's hero rather than being the weapon itself). The
# struck-weapon read is The Shatterer's / Brain Hacker's `combat_struck_weapons`
# check loosened from a NAMED weapon to ANY weapon — "with A weapon", not "with
# Anger Management" — so it fires off whichever weapon the hero struck, same
# breadth as Wraith Scythe's "no weapon clause" read the other direction. The
# victim must be a HERO (Iceblade Hacker's ally clause inverted) and there is
# NO ROLE CLAUSE, so a defending hero retaliating with a struck weapon fires it
# exactly as an attacking one. Damage must actually be DEALT (717.2b — a swing
# prevented in full was never dealt and ramps nothing).
#
# Mandatory and choiceless (no "may", no pick — "put", not "you may put"), so
# it resolves INLINE rather than opening a direct-call point, Brain Hacker's
# shape. "Put the top card ... into your resource row" is a rule 412.1c
# ADDITIONAL resource — it does not consume the turn's one-per-turn placement
# — and it is not a draw (410.6b): nobody looks at the card before it lands
# face down, so an empty deck is a harmless no-op, never a decking loss.
static func _fire_hero_weapon_dmg_ramp(state: GameState,
		attacker_id: String, defender_id: String,
		atk_struck_weapons: Array, def_struck_weapons: Array,
		attacker_is_hero: bool, defender_is_hero: bool,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	events.append_array(_queue_weapon_dmg_ramp(state, attacker_id, defender_id,
			not atk_struck_weapons.is_empty(), defender_is_hero,
			_combat_dmg_landed(atk_events, defender_id), db))
	events.append_array(_queue_weapon_dmg_ramp(state, defender_id, attacker_id,
			not def_struck_weapons.is_empty(), attacker_is_hero,
			_combat_dmg_landed(def_events, attacker_id), db))
	return events


# One striker's half — did it land combat damage on a hero while having struck
# a weapon this combat? Every in-play card carrying the flag in the striker's
# controller's hero_row fires (copies stack, one ramp each).
static func _queue_weapon_dmg_ramp(state: GameState, striker_id: String,
		victim_id: String, struck_a_weapon: bool, victim_is_hero: bool,
		dmg_landed: int, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if not struck_a_weapon or not victim_is_hero or dmg_landed <= 0:
		return events
	var striker := state.get_card(striker_id)
	if not striker:
		return events
	var ps := state.players.get(striker.controller) as PlayerState
	if not ps or ps.hero_instance_id != striker_id:
		return events   # "your HERO deals combat damage"
	for card in state.cards_in_zone(striker.controller + "_hero_row"):
		var cdef := state.effective_def(card.instance_id, db) as CardDef
		if cdef and _has_effect_flag_prefix(cdef, "hero_combat_dmg_weapon_ramp"):
			events.append_array(_put_top_deck_card_as_resource(state, striker.controller))
	return events


# Rule 412.1c additional resource: the top card of the deck, unseen, face down
# and exhausted. Not a draw (410.6b) — an empty deck is a harmless no-op.
static func _put_top_deck_card_as_resource(state: GameState,
		player_id: String) -> Array[GameEvent]:
	var deck := state.zones.get(player_id + "_deck") as Zone
	if not deck or deck.card_ids.is_empty():
		return []
	var card_id: String = deck.card_ids[0]
	var card := state.get_card(card_id)
	if not card:
		return []
	card.face_down = true
	var events: Array[GameEvent] = GameLogic.move_card(state, card_id, player_id + "_resource_row")
	card.is_exhausted = true
	events.append(GameEvent.make("resource_placed", {
		"card_id": card_id, "player": player_id, "face_up": false,
		"exhausted": true, "source": "",
	}))
	return events


# attached_combat_damage_reflect attachment grant (Thorns). See the call site in
# _do_combat_conclusion. The host's grants are SAMPLED before the packets land
# (400.5 — a host that dies to the triggering hit takes its Thorns with it), and
# the reflect then fires even when the host is gone: per 707.3 an effect exists
# independently of its source, and the condition ("is dealt combat damage") was
# met while it stood.
#
# BOTH combat roles qualify — the card has no role clause, so a host that
# attacked and ate the retaliation reflects exactly as one that was attacked or
# that protected. The victim is the SOURCE of that combat damage, i.e. the other
# combatant, which is not an announced target, so 706 Untargetable is irrelevant
# and the reflect can never fizzle for want of one.
#
# The amount is FLAT (1 for any size of hit), but the trigger requires damage
# actually DEALT — a swing prevented in full was never dealt (717.2b) and
# reflects nothing. Copies stack, one packet each.
#
# The HOST deals the damage ("it deals"), not the caster's hero — but the packet
# IS ability damage, so it is tagged `from_ability`: Chromatic Cloak's "if your
# hero would deal damage with an ability" then applies exactly when Thorns is on
# that hero (the source is the hero) and not when it is on an ally (the source is
# the ally, and _ability_bonus_amount requires a hero source). Packets go through
# defer_packets, so armor prevention opens normally on the character reflected at.
static func _fire_thorns_reflects(state: GameState,
		attacker_id: String, defender_id: String,
		attacker_thorns: Array, defender_thorns: Array,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	if db == null:
		return []
	var packets: Array = []
	# Defender was dealt the attacker's combat damage → reflect at the attacker.
	if _combat_dmg_landed(atk_events, defender_id) > 0:
		for spec in defender_thorns:
			packets.append(_thorns_packet(state, defender_id, attacker_id, spec))
	# Attacker was dealt the defender's retaliation → reflect at the defender.
	if _combat_dmg_landed(def_events, attacker_id) > 0:
		for spec in attacker_thorns:
			packets.append(_thorns_packet(state, attacker_id, defender_id, spec))
	packets = packets.filter(func(p): return p != null)
	if packets.is_empty():
		return []
	return defer_packets(state, db, packets)


# One Thorns packet, or null when there is nothing to hit. 408.2b: a victim that
# has left play since the combat damage landed gets no packet — it may have died
# to that very hit, which is the common case.
static func _thorns_packet(state: GameState, host_id: String, victim_id: String,
		spec: Dictionary):
	var amount := int(spec.get("amount", 0))
	if amount <= 0 or victim_id == "" or not state.is_in_play(victim_id):
		return null
	return {
		"source": host_id, "target": victim_id, "amount": amount,
		"dmg_type": str(spec.get("dmg_type", "")), "from_ability": true,
	}


# hero_combat_dmg_destroys_ally equipment flag (Devilsaur Leggings). See the
# call site in _do_combat_conclusion.
static func _fire_hero_combat_dmg_destroys_ally(state: GameState,
		attacker_id: String, defender_id: String,
		attacker_was_ally: bool, defender_was_ally: bool,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	# Hero as attacker → ally defender.
	if defender_was_ally \
			and _hero_wields_flag(state, attacker_id, "hero_combat_dmg_destroys_ally", db) \
			and _combat_dmg_landed(atk_events, defender_id) > 0 \
			and state.is_in_play(defender_id):
		events.append_array(_destroy_card_trigger(state, defender_id, attacker_id, db))
	# Hero as protecting defender → retaliation onto the attacking ally.
	if attacker_was_ally \
			and _hero_wields_flag(state, defender_id, "hero_combat_dmg_destroys_ally", db) \
			and _combat_dmg_landed(def_events, attacker_id) > 0 \
			and state.is_in_play(attacker_id):
		events.append_array(_destroy_card_trigger(state, attacker_id, defender_id, db))
	return events


# Cold Blood: "When your hero deals damage to an ally this turn, destroy that
# ally." Evaluated off the turn event log rather than hooked into each damage
# source — every damage packet in the game records a `damage_dealt` entry in
# GameLogic.deal_damage (see game_logic/turn_state_flags.md), so this one sweep
# covers combat, abilities, hero/ally powers, totems and end-of-turn burns by
# construction. Called from the two points where damage has just landed:
# _apply_packet_group (the prevention pipeline) and _do_combat_conclusion
# (beside Devilsaur Leggings' trigger, so combat's simultaneous damage has both
# hits placed before anything is destroyed).
#
# Only entries from the grant's own index on are considered, so the trigger is
# forward-looking as printed. Re-scanning already-handled entries is harmless:
# the ally is out of play by then. The destroy is mandatory (no cost, no choice,
# nothing on the chain) and applies to ANY ally the hero damages, the
# controller's own included — the card says "an ally", not "an opposing ally".
static func _fire_cold_blood(state: GameState, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	for pid in state.players:
		var ps := state.players[pid] as PlayerState
		if not ps or ps.cold_blood_from_index < 0 or ps.hero_instance_id == "":
			continue
		var i := ps.cold_blood_from_index
		while i < state.turn_events.size():
			var entry: Dictionary = state.turn_events[i]
			i += 1
			if entry.get("type", "") != "damage_dealt":
				continue
			if entry.get("source_id", "") != ps.hero_instance_id:
				continue
			var victim_id: String = entry.get("target_id", "")
			if not _is_ally(state, victim_id):
				continue
			events.append_array(_destroy_card_trigger(
				state, victim_id, ps.hero_instance_id, db))
	return events


# Stealth (azeroth_103): "Ongoing: Your hero is stealthed. (Can't protect against
# it. Destroy this card when your hero deals damage.)"
# Recipe flag: `destroy_self_on_hero_damage`.
#
# The keyword half is Shadowmeld's `hero_keyword:stealth` aura and needed no code
# at all — 602.2a is already a live `_has_keyword` read in get_legal_protectors.
# This is the BREAK: the price of an unblockable attack is that the card pays for
# itself the moment the hero connects.
#
# Read off the turn event log for the same reason Cold Blood and Skorn are: every
# damage packet in the game records a `damage_dealt` entry in GameLogic.deal_damage,
# so one sweep covers combat, abilities, hero/ally/equipment powers, totems,
# attachment burns and end-of-turn burns by construction — there is no "your hero
# dealt damage" hook to miss. Called from the two points where damage has just
# landed: _apply_packet_group (the prevention pipeline) and _do_combat_conclusion.
#
# "Deals damage" is damage actually DEALT (717.2b — a hit absorbed in full by
# armor was never dealt, so it does NOT break stealth), to ANYTHING: an ally, the
# opposing hero, or the controller's own board. `put_damage` (405.3 self-costs)
# never records, so paying Soul Link or Life Tap leaves it standing.
#
# The cursor is board-global and advanced past everything scanned WHETHER OR NOT a
# watcher is in play, which is what makes the break forward-looking as printed: a
# Stealth played after the hero already swung this turn is not retroactively
# destroyed. It is scoped per player through `source_id`, so an opposing hero's
# damage never breaks it (contrast Skorn, which is symmetric).
#
# The destroy goes through _destroy_card_trigger, so the card's own
# `on_destroyed:pay_return_hand:2` clause opens exactly as it does for a Form.
static func _fire_stealth_break(state: GameState, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	while state.hero_damage_watch_index < state.turn_events.size():
		var entry: Dictionary = state.turn_events[state.hero_damage_watch_index]
		state.hero_damage_watch_index += 1
		if entry.get("type", "") != "damage_dealt":
			continue
		if int(entry.get("amount", 0)) <= 0:
			continue
		var source_id: String = str(entry.get("source_id", ""))
		if source_id == "":
			continue
		# "YOUR hero" — the damage must have come from the watcher's OWN hero, so
		# the entry's source is matched against each player's hero instance.
		for pid in state.players:
			var ps := state.players[pid] as PlayerState
			if not ps or ps.hero_instance_id != source_id:
				continue
			# Live board scan: only cards in play right now break, and a copy that
			# already left play is never asked.
			for card in state.cards_in_play(pid):
				var def := state.effective_def(card.instance_id, db)
				if not def:
					continue
				if _has_effect_flag(def, "destroy_self_on_hero_damage"):
					events.append_array(_destroy_card_trigger(
							state, card.instance_id, source_id, db))
				elif _has_effect_flag(def, "return_self_on_hero_damage"):
					# Prowl (outland_25): "When your hero deals damage, put Prowl
					# into its owner's hand." Same sweep and scope as Stealth's
					# break, but a bounce — not a destruction, so no on_destroyed
					# trigger and no ally_destroyed log entry. Owner's hand (415.9d).
					events.append_array(GameLogic.move_card(
							state, card.instance_id, card.owner + "_hand"))
					events.append(GameEvent.card_returned_to_hand(
							card.instance_id, source_id))
	return events


# Skorn, Mistress of Shadow (azeroth_259): "When an ally is dealt damage, Skorn
# deals that amount of shadow damage to target hero in that ally's party."
# Recipe flag: `ally_damaged_reflect_hero:DMG_TYPE`.
#
# Read off the turn event log for the same reason Cold Blood is: every damage
# packet in the game records a `damage_dealt` entry in GameLogic.deal_damage, so
# one sweep covers combat, abilities, hero/ally/equipment powers, totems,
# attachment burns and end-of-turn burns by construction — there is no
# "damage an ally" hook to miss. Called from the two points where damage has
# just landed: _apply_packet_group (the prevention pipeline) and
# _do_combat_conclusion (after both simultaneous hits are placed, so a trade
# reflects BOTH allies' damage).
#
# "An ally" is literal and symmetric — either party's allies, the controller's
# own and Skorn herself included — and "target hero in that ally's party" is
# therefore the DAMAGED ally's controller's hero. Damaging your own ally pings
# your own hero; that self-punishment is the card. In a duel each party has
# exactly one hero, so the target is forced and auto-chosen, and the whole
# trigger is mandatory, free and choiceless — it resolves inline rather than on
# the chain (see data/rules_deviations.md "Skorn, Mistress of Shadow").
#
# The amount is the damage actually DEALT (405.2 — overkill counts in full,
# prevention does not), read from the entry rather than from the ally's
# damage counters, which is what makes a killing blow reflect its true size.
# `target_is_ally` is the entry's snapshot: by now the ally may already be in a
# graveyard, where its zone can no longer answer the question.
#
# The cursor is advanced past everything scanned BEFORE any damage is dealt, so
# each damage event fires each in-play Skorn exactly once and her own reflected
# packet — which targets a hero, not an ally — can never re-enter the sweep.
# Holy Shield: "When damage is prevented this way, your hero deals that amount
# of holy damage to that character." GameLogic.prevent queues the reflects
# rather than dealing them — it runs INSIDE the prevention pipeline of a packet
# that has not landed yet, and dealing damage from there is re-entrant — so this
# drains the queue at the two points damage has finished landing
# (_apply_packet_group and _do_combat_conclusion), the same two Skorn and Cold
# Blood sweep at.
#
# The reflect is dealt by the shielded player's HERO, as printed, and tagged
# `from_ability` (Chromatic Cloak's "deal damage with an ability" — the effect
# is Holy Shield's), carrying the shield's own damage type so a typed bonus
# (Shadowform's shape) can see it. It goes through defer_packets like any other
# damage, so armor prevention opens normally on the character being reflected
# at — and a reflect that is itself prevented by a second shield simply queues
# again, which terminates because shields deplete.
#
# A character that has left play since the prevention gets nothing (408.2b);
# the queue is drained regardless so nothing stale survives into a later group.
static func _drain_shield_reflects(state: GameState, db) -> Array[GameEvent]:
	if state.pending_shield_reflects.is_empty():
		return []
	var queued: Array = state.pending_shield_reflects.duplicate()
	state.pending_shield_reflects.clear()
	var packets: Array = []
	for r in queued:
		var victim: String = str(r.get("target", ""))
		var amount := int(r.get("amount", 0))
		if amount <= 0 or not state.is_in_play(victim):
			continue
		var hero := state.get_hero(str(r.get("controller", "")))
		if not hero or not state.is_in_play(hero.instance_id):
			continue
		packets.append({
			"source": hero.instance_id, "target": victim, "amount": amount,
			"dmg_type": str(r.get("dmg_type", "")), "from_ability": true,
		})
	if packets.is_empty():
		return []
	return defer_packets(state, db, packets)


# Skorn's watcher snapshot. Rule 703.3 makes a triggered power active while its
# card is face up in play, and 703.3c is explicit that a power which becomes
# INACTIVE at the same time as the trigger event it watches for still triggers —
# so the watchers must be sampled at the moment the damage is DEALT, not after
# the destruction bookkeeping. Combat damage is simultaneous (603.1) and fatal
# damage leads to a state-based destruction that happens afterwards, so a Skorn
# killed by the very hit that triggered her power still reflects it (and "an
# ally" includes herself, so she reflects her OWN damage too). Per 707.3 the
# effect is then independent of its source, which is why the reflect packets are
# built from this snapshot rather than from the board.
#
# This is Thorns' rule, for the same reason — see `attacker_thorns` in
# _do_combat_conclusion.
static func collect_skorn_watchers(state: GameState, db) -> Array:
	var watchers: Array = []
	if db == null:
		return watchers
	for pid in state.players:
		for card in state.cards_in_play(pid):
			var def := state.effective_def(card.instance_id, db)
			if not def or def.effects == "":
				continue
			for segment in def.effects.split("|"):
				var parts := segment.strip_edges().split(":")
				if parts[0].strip_edges() != "ally_damaged_reflect_hero":
					continue
				watchers.append({
					"source": card.instance_id,
					"dmg_type": parts[1].strip_edges() if parts.size() > 1 else "shadow",
				})
	return watchers


# `watchers` is collect_skorn_watchers' snapshot, taken before the damage this
# sweep is reacting to landed (see that function). The VICTIM is read from the
# turn event log's snapshot for the same reason — by now it may be in a
# graveyard — so neither end of the reflect needs to still be on the board.
static func _fire_skorn(state: GameState, db, watchers: Array) -> Array[GameEvent]:
	var pending := collect_skorn_reflects(state, db, watchers)
	if pending.is_empty():
		return []
	return defer_packets(state, db, pending)


# The sweep half of _fire_skorn, split out so a caller can CONSUME the log
# entries at the right moment (with the right watcher snapshot) and defer the
# packets later — see _do_combat_conclusion, where other conclusion triggers
# call defer_packets in between and would otherwise consume the combat-damage
# entries themselves, with a watcher list taken after the deaths.
static func collect_skorn_reflects(state: GameState, db, watchers: Array) -> Array:
	if db == null or watchers.is_empty():
		# Still advance the cursor: the entries were offered to whatever was in
		# play at the time, so a Skorn arriving later must not fire on them.
		state.damage_watch_index = state.turn_events.size()
		return []
	var pending: Array = []
	while state.damage_watch_index < state.turn_events.size():
		var entry: Dictionary = state.turn_events[state.damage_watch_index]
		state.damage_watch_index += 1
		if entry.get("type", "") != "damage_dealt":
			continue
		if not bool(entry.get("target_is_ally", false)):
			continue
		var amount := int(entry.get("amount", 0))
		if amount <= 0:
			continue
		var victim_controller: String = str(entry.get("target_controller", ""))
		var vps := state.players.get(victim_controller) as PlayerState
		if not vps or vps.hero_instance_id == "" \
				or not state.is_in_play(vps.hero_instance_id):
			continue
		for w in watchers:
			pending.append({
				"source": str(w.get("source", "")),
				"target": vps.hero_instance_id,
				"amount": amount,
				"dmg_type": str(w.get("dmg_type", "shadow")),
			})
	return pending


# Operation Recombobulation: "When an opposing non-token ally is destroyed this
# turn, you may put an ally card from your graveyard into your hand." Read off
# the turn event log rather than hooked into each removal effect — every
# destruction in the game records an `ally_destroyed` entry where
# GameEvent.card_destroyed is built (see game_logic/turn_state_flags.md), so this
# one sweep covers combat, damage, destroy effects, sacrifice costs and
# state-based deaths by construction. Called from the three points a
# destruction can have just happened: the two resolver destroy wrappers and
# _apply_packet_group (whose non-recursive branch destroys without a wrapper).
#
# Only entries from the grant's own index on count — the trigger is
# forward-looking as printed — and the index is advanced past everything scanned,
# so each death fires the reward at most once. "Opposing" and "non-token" are
# read from the entry's frozen snapshot, not re-derived: by now the ally is in a
# graveyard (or, if it was a token, gone).
static func _fire_recombobulation(state: GameState, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	for pid in state.players:
		var ps := state.players[pid] as PlayerState
		if not ps or ps.recomb_from_index < 0:
			continue
		var i := ps.recomb_from_index
		while i < state.turn_events.size():
			var entry: Dictionary = state.turn_events[i]
			i += 1
			if entry.get("type", "") != "ally_destroyed":
				continue
			if not bool(entry.get("is_ally", false)):
				continue
			if bool(entry.get("is_token", false)):
				continue
			if str(entry.get("controller", "")) == pid:
				continue   # "an OPPOSING ally"
			state.pending_recomb_queue.append(pid)
		ps.recomb_from_index = state.turn_events.size()
	events.append_array(_open_next_recomb(state, db))
	return events


# ── Shadow Bolt (azeroth_132) ─────────────────────────────────────────────────
# "Your hero deals 3 shadow damage to target hero or ally. When that character is
# destroyed this turn, its controller discards a card."
#
# A DELAYED trigger, not a rider on the damage: the second sentence has its own
# trigger event ("is destroyed"), its own duration ("this turn") and no clause
# tying the destruction to this spell — ANY destruction of that character, by any
# player and any means, satisfies it. So it is not implemented on the damage
# packet (which would only ever cover the spell's own kill) but as a MARK on the
# character, swept off the same `ally_destroyed` turn-log entries as
# Recombobulation and Circle of Life above — which is what makes combat, other
# removal spells, sacrifice costs and state-based deaths all count for free.
#
# The mark is placed as the spell resolves and BEFORE its damage lands, so a
# target the 3 damage kills outright fires it too.
#
# No cursor is needed, unlike the two sweeps above: a character is destroyed
# once, so each mark is CONSUMED as it fires and a re-scan of old entries is
# harmless. The whole list is cleared at every turn start ("this turn").
static func _mark_destroy_discard(state: GameState, target_id: String) -> Array[GameEvent]:
	if target_id == "" or target_id in state.destroy_discard_marks:
		return []
	state.destroy_discard_marks.append(target_id)
	return [GameEvent.make("destroy_discard_marked", {"target": target_id})]


static func _fire_shadow_bolt(state: GameState, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if state.destroy_discard_marks.is_empty():
		return events
	for entry_v in state.turn_events:
		var entry: Dictionary = entry_v
		if entry.get("type", "") != "ally_destroyed":
			continue
		var dead_id := str(entry.get("card_id", ""))
		if not dead_id in state.destroy_discard_marks:
			continue
		state.destroy_discard_marks.erase(dead_id)
		# "ITS controller" — the controller at the moment it died, read from the
		# entry's frozen snapshot (by now the card is in a graveyard, and control
		# may have changed on the way there).
		var owner_id := str(entry.get("controller", ""))
		if owner_id == "" or state.cards_in_zone(owner_id + "_hand").is_empty():
			continue   # no-op against an empty hand
		# Reuses the Mias the Putrid pending-discard machinery. Two marks firing
		# on one player in one event stack their counts rather than the second
		# silently replacing the first.
		if state.pending_discard_player == owner_id:
			state.pending_discard_count += 1
		else:
			state.pending_discard_player = owner_id
			state.pending_discard_count = 1
		events.append(GameEvent.discard_choice_opened(owner_id,
			state.pending_discard_count, "card_effect"))
	return events


# ── Corruption (azeroth_120) ──────────────────────────────────────────────────
# "Attach to target hero or ally. Ongoing: ... When attached character is
# destroyed, its controller discards a card."
#
# Shadow Bolt's question with a different LIFETIME: that card marks a character
# for the rest of the turn, this one watches for exactly as long as the
# attachment sits on the host — so it cannot reuse `destroy_discard_marks` (a
# this-turn list) and takes its own board-global cursor beside Circle of Life's.
#
# Read off the same `ally_destroyed` turn-log entries as the two sweeps above,
# so combat, removal spells, sacrifice costs, AoE and state-based deaths all
# feed it by construction, from the same three sweep points.
#
# The one hazard is rule 400.5: a host leaving play takes its attachments with
# it, INSIDE the very move_card that follows the log entry — so a live scan of
# the board here would find nothing. The entry therefore carries a SNAPSHOT of
# the host's attachment ids, frozen in GameLogic._record_ally_destroyed while
# they were still attached; the defs are resolved here (the cards are in a
# graveyard by now, so db.get_def is the right read — nothing in play to blank).
#
# "ITS controller" is the frozen controller snapshot, not a re-read: by now the
# card is in a graveyard and control may have changed on the way there.
#
# A HERO host is possible (attach:hero_or_ally) but never reaches this sweep:
# a hero is not recorded as destroyed — its death ends the game instead.
static func _fire_corruption(state: GameState, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null:
		return events
	var i := state.attach_destroy_watch_index
	while i < state.turn_events.size():
		var entry: Dictionary = state.turn_events[i]
		i += 1
		if entry.get("type", "") != "ally_destroyed":
			continue
		var count := 0
		for att_v in entry.get("attachments", []):
			var att := state.get_card(str(att_v))
			if not att:
				continue
			var att_def := db.get_def(att.card_def_id) as CardDef
			if not att_def:
				continue
			var n := _effect_flag_arg(att_def, "attached_destroyed_discard")
			if n == "":
				continue
			count += int(n)
		if count <= 0:
			continue
		var owner_id := str(entry.get("controller", ""))
		if owner_id == "" or state.cards_in_zone(owner_id + "_hand").is_empty():
			continue   # no-op against an empty hand
		# Reuses the Mias the Putrid pending-discard machinery. Several
		# Corruptions on one host, or two hosts dying at once, stack their
		# counts rather than the second silently replacing the first.
		if state.pending_discard_player == owner_id:
			state.pending_discard_count += count
		else:
			state.pending_discard_player = owner_id
			state.pending_discard_count = count
		events.append(GameEvent.discard_choice_opened(owner_id,
			state.pending_discard_count, "card_effect"))
	state.attach_destroy_watch_index = state.turn_events.size()
	return events


# ── Circle of Life (azeroth_19) ───────────────────────────────────────────────
# "Ongoing: When an ally is destroyed, its controller may search his deck for an
# ally card with the same name and put it into play exhausted."
#
# Read off the same `ally_destroyed` turn-log entries as Recombobulation above,
# so every destruction in the game — combat, damage, destroy effects, sacrifice
# costs, state-based deaths — feeds it by construction, and called from the same
# three sweep points. Two things differ from that card:
#
#   - The cursor is BOARD-GLOBAL (GameState.ally_destroy_watch_index), Skorn's
#     shape rather than Recombobulation's per-player grant index: this is a
#     static power on whatever is in play, not a this-turn grant with an owner.
#     Every in-play copy fires for an entry before the cursor advances past it,
#     so two Circles queue two searches for one death and each death pays each
#     copy exactly once.
#   - The trigger is SYMMETRIC and the beneficiary is not the card's controller:
#     "ITS controller" is whoever controlled the ally that died, so a Circle in
#     play refills the opponent's board off the opponent's deck too.
#
# The name is snapshotted onto the queue: the dead card's instance still holds
# its card_def_id (that never changes, unlike its zone), but by the time the
# choice is ANSWERED the card may have moved again, so the queue carries the
# name rather than the corpse.
static func _fire_circle_of_life(state: GameState, db) -> Array[GameEvent]:
	if db == null:
		return []
	var watchers := 0
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_hero_row"):
			var w_def := state.effective_def(card.instance_id, db)
			if w_def and _has_effect_flag(w_def, "recursion_on_ally_death_same_name"):
				watchers += 1
	if watchers == 0:
		# Nothing is watching, but the cursor still advances: a Circle played
		# LATER this turn must not fetch for allies that died before it existed.
		state.ally_destroy_watch_index = state.turn_events.size()
		return []
	var i := state.ally_destroy_watch_index
	while i < state.turn_events.size():
		var entry: Dictionary = state.turn_events[i]
		i += 1
		if entry.get("type", "") != "ally_destroyed":
			continue
		if not bool(entry.get("is_ally", false)):
			continue
		# No "non-token" clause on this card, unlike Recombobulation — a token
		# simply matches no deck card by name, since tokens aren't deckable.
		var dead := state.get_card(str(entry.get("card_id", "")))
		if not dead:
			continue
		var dead_def := db.get_def(dead.card_def_id) as CardDef
		if not dead_def:
			continue
		var pid2 := str(entry.get("controller", ""))
		for _w in watchers:
			state.pending_circle_queue.append({
				"player": pid2, "card_name": dead_def.card_name,
			})
	state.ally_destroy_watch_index = state.turn_events.size()
	return _open_next_circle(state, db)


# Peek the front queued Circle of Life search and open it. Skips queued entries
# whose player has no matching ally card left in his deck — the trigger simply
# does nothing rather than opening an empty search.
static func _open_next_circle(state: GameState, db) -> Array[GameEvent]:
	if state.pending_circle_player != "":
		return []   # one at a time
	while not state.pending_circle_queue.is_empty():
		var entry: Dictionary = state.pending_circle_queue[0]
		var pid := str(entry.get("player", ""))
		var nm  := str(entry.get("card_name", ""))
		var candidates := get_circle_candidates(state, pid, nm, db)
		if candidates.is_empty():
			state.pending_circle_queue.pop_front()
			continue
		state.pending_circle_player = pid
		state.pending_circle_name   = nm
		return [GameEvent.circle_choice_opened(pid, nm, candidates)]
	state.pending_circle_player = ""
	state.pending_circle_name   = ""
	return []


# Resolve the open Circle of Life search: put the chosen ally card from that
# player's own deck into play EXHAUSTED, then shuffle the deck (413.2) and open
# the next queued search. card_id "" declines — both because the card says "may"
# and because 413.3 lets a player searching a non-public zone for a card of a
# specified description fail to find it. Direct call — no chain, no priority
# pass (see data/rules_deviations.md "Circle of Life").
static func choose_circle_of_life(state: GameState, card_id: String, db) -> Array[GameEvent]:
	if state.pending_circle_player == "" or state.pending_circle_queue.is_empty():
		return []
	var entry: Dictionary = state.pending_circle_queue.pop_front()
	var pid := str(entry.get("player", ""))
	var nm  := str(entry.get("card_name", ""))
	state.pending_circle_player = ""
	state.pending_circle_name   = ""
	var events: Array[GameEvent] = []
	if card_id == "":
		events.append(GameEvent.circle_declined(pid, nm))
	elif card_id in get_circle_candidates(state, pid, nm, db):
		# Re-checked against the live pool: still an ally card of that name in
		# this player's deck.
		var card := state.get_card(card_id)
		# Rule 710.1b: "enters play exhausted" is processed DURING entry — the
		# card does not enter ready and then exhaust — so the flag is set before
		# _bring_ally_into_play moves it, not with GameLogic.exhaust_card after.
		if card:
			card.is_exhausted = true
		events.append_array(_bring_ally_into_play(state, card_id, db))
		events.append(GameEvent.circle_put_into_play(pid, card_id, nm))
	# Rule 413.2: the owner shuffles his deck after the search — whether or not
	# a card was found, since the search happened either way.
	state.zones[pid + "_deck"].card_ids.shuffle()
	events.append(GameEvent.deck_shuffled(pid))
	events.append_array(_open_next_circle(state, db))
	return events


# Ally CARDS named `card_name` in this player's own DECK — Circle of Life's
# search pool. Card type, not zone, asked through the shared predicate, so a
# Totem card counts (305.3a, "totems are ally cards in all zones").
static func get_circle_candidates(state: GameState, player_id: String,
		card_name: String, db) -> Array[String]:
	var result: Array[String] = []
	if db == null or card_name == "":
		return result
	for card in state.cards_in_zone(player_id + "_deck"):
		var def := db.get_def(card.card_def_id) as CardDef
		if def and def.card_name == card_name and is_ally_card_def(def):
			result.append(card.instance_id)
	return result


# ── Enter-play deck search, put on top (Herod's Shoulder) ─────────────────────
# "When [this] enters play, you may search your deck for a CARD_TYPE card and
# reveal it. If you do, shuffle your deck and put that card on top."
# One-shot (fires once per entry — not a repeating turn-log watcher like Circle
# of Life, so no queue), direct call (no chain, no priority pass — like the
# Circle of Life search). "" declines, and rule 413.3 lets a search of a
# non-public zone fail to find even with candidates present; either way rule
# 413.2 shuffles the deck.

# CARD_TYPE cards in this player's own DECK. "Weapon" asks the def-level weapon
# predicate (a strike_cost segment — rule 303) rather than the printed card
# type column, since a weapon's type line reads "Weapon" already but this stays
# consistent with how every other typed search (`is_ally_card_def`) works.
static func get_deck_search_to_top_candidates(state: GameState, player_id: String,
		card_type: String, db) -> Array[String]:
	var result: Array[String] = []
	if db == null or card_type == "":
		return result
	for card in state.cards_in_zone(player_id + "_deck"):
		var def := db.get_def(card.card_def_id) as CardDef
		if not def:
			continue
		var matches: bool = (card_type == "Weapon" and is_weapon_card_def(def)) \
			or (card_type == "Ally" and is_ally_card_def(def)) \
			or def.card_type == card_type
		if matches:
			result.append(card.instance_id)
	return result


# Open the search if the player's deck holds at least one matching card —
# with none, "you may search and reveal it" can never do anything, so (as
# with Circle of Life's queue) the choice simply doesn't open rather than
# asking the player to acknowledge an empty search.
static func _open_deck_search_to_top(state: GameState, player_id: String,
		card_type: String, db) -> Array[GameEvent]:
	if db == null or card_type == "":
		return []
	var candidates := get_deck_search_to_top_candidates(state, player_id, card_type, db)
	if candidates.is_empty():
		return []
	state.pending_deck_search_player = player_id
	state.pending_deck_search_type   = card_type
	return [GameEvent.deck_search_opened(player_id, card_type, candidates)]


# Resolve the open search: card_id "" declines (or fails to find — 413.3);
# otherwise the chosen card is revealed and put on top after the shuffle
# (413.2 — the deck is shuffled either way, since the search happened either
# way). Re-checked against the live pool: still a matching card in this
# player's own deck.
static func choose_deck_search_to_top(state: GameState, card_id: String,
		db) -> Array[GameEvent]:
	if state.pending_deck_search_player == "":
		return []
	var pid := state.pending_deck_search_player
	var card_type := state.pending_deck_search_type
	state.pending_deck_search_player = ""
	state.pending_deck_search_type   = ""
	var events: Array[GameEvent] = []
	var deck_zone := state.zones.get(pid + "_deck") as Zone
	var found := card_id != "" and card_id in get_deck_search_to_top_candidates(state, pid, card_type, db)
	if found:
		events.append(GameEvent.card_revealed_from_deck(card_id, pid))
	if deck_zone:
		deck_zone.card_ids.shuffle()
		if found:
			deck_zone.card_ids.erase(card_id)
			deck_zone.card_ids.push_front(card_id)
	events.append(GameEvent.deck_shuffled(pid))
	return events


# Peek the front queued Recombobulation fetch and open it. Skips queued entries
# whose owner has no ally card left in his graveyard (nothing to fetch — the
# trigger simply does nothing rather than opening an empty choice).
static func _open_next_recomb(state: GameState, db) -> Array[GameEvent]:
	if state.pending_recomb_player != "":
		return []   # one at a time
	while not state.pending_recomb_queue.is_empty():
		var pid: String = state.pending_recomb_queue[0]
		var candidates := get_recomb_candidates(state, pid, db)
		if candidates.is_empty():
			state.pending_recomb_queue.pop_front()
			continue
		state.pending_recomb_player = pid
		return [GameEvent.recomb_choice_opened(pid, candidates)]
	state.pending_recomb_player = ""
	return []


# Resolve the open Recombobulation fetch: put the chosen ally card from the
# completer's own graveyard into his hand, then open the next queued fetch.
# card_id "" declines ("you MAY"). Direct call — no chain, no priority pass.
static func choose_recombobulation(state: GameState, card_id: String, db) -> Array[GameEvent]:
	if state.pending_recomb_player == "" or state.pending_recomb_queue.is_empty():
		return []
	var pid: String = state.pending_recomb_queue.pop_front()
	state.pending_recomb_player = ""
	var events: Array[GameEvent] = []
	if card_id == "":
		events.append(GameEvent.recomb_declined(pid))
	elif card_id in get_recomb_candidates(state, pid, db):
		# Re-checked against the live candidate list: the card must still be an
		# ally card in this player's graveyard.
		events.append_array(GameLogic.move_card(state, card_id, pid + "_hand"))
		events.append(GameEvent.card_returned_from_graveyard(card_id, pid))
	events.append_array(_open_next_recomb(state, db))
	return events


# Ally cards in this player's OWN graveyard — the fetch pool ("an ally card from
# YOUR graveyard"). Card type, not zone: a Totem card in the graveyard is an
# Ability, and an ally token never reaches a graveyard at all.
static func get_recomb_candidates(state: GameState, player_id: String, db) -> Array[String]:
	var result: Array[String] = []
	if db == null:
		return result
	for card in state.cards_in_zone(player_id + "_graveyard"):
		var cdef := db.get_def(card.card_def_id) as CardDef
		# 305.3a — a Totem card in a graveyard is an ally card.
		if is_ally_card_def(cdef):
			result.append(card.instance_id)
	return result


# Total combat damage from a deal_damage event list that landed on target_id.
# ── "Counts as combat damage" outside the combat step (408.3b) ────────────────
# Rule 408.3b gives a packet a combat damage flag "if the packet was created
# during combat conclusion, OR if a modifier specifies that it 'counts as combat
# damage'", and the glossary (Combat Damage, 603.1) says the same: any other
# damage is not combat damage. So a Shiv packet is combat damage for every
# purpose, not merely for the turn log and the combat-only shields — and a
# triggered power whose condition is "when your hero deals combat damage" is one
# of those purposes.
#
# WHICH triggers that covers is decided by what else their text demands, and the
# split is the whole of this function:
#   FIRES — the weapon-agnostic, hero-sourced ones: Mugger's Belt (to a hero),
#           Wraith Scythe (any victim), Devilsaur Leggings and Iceblade Hacker
#           (to an ally). None names a weapon and none names a combat ROLE, so
#           a packet dealt outside the combat step satisfies them in full.
#   DOESN'T — anything naming a weapon (Brain Hacker, The Shatterer, Flame
#           Wrath, Thrash Blade, Anger Management), since the damage is not
#           dealt "with" a weapon; anything sourced from an ALLY's own power
#           (Brigg, Zy'lah, Plagueborn Meatwall, Vestia, Maxum, Randipan /
#           Samuel Grey), the source here being the hero; and Green Whelp
#           Armor, which needs an ATTACKING ally. Rule 602 is untouched — there
#           is no attacker, no defender and no conclusion.
#   NOT MODELLED — Feral Rage, the one trigger keyed on a hero BEING dealt
#           combat damage. Reaching it would mean opening a pay/decline point
#           in the middle of a packet group (which may still have armor
#           prevention points of its own to drain), for the sake of a player
#           pointing a Shiv at their own bear-form hero.
#
# The per-side functions are reused as-is rather than reimplemented: the packet
# source stands in for the attacker and its target for the defender, and the
# empty def_events array makes each one's "other direction" branch a no-op, so
# there is exactly one copy of each trigger's condition.
static func _fire_flagged_combat_damage_triggers(state: GameState,
		source_id: String, target_id: String,
		target_was_ally: bool, target_was_hero: bool,
		dd_events: Array, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if db == null or not _is_hero(state, source_id):
		return events
	var none: Array[GameEvent] = []
	events.append_array(_fire_hero_combat_dmg_hero_discard_draw(
		state, source_id, target_id, false, target_was_hero, dd_events, none, db))
	events.append_array(_fire_hero_combat_dmg_heals_hero(
		state, source_id, target_id, dd_events, none, db))
	events.append_array(_fire_hero_combat_dmg_destroys_ally(
		state, source_id, target_id, false, target_was_ally, dd_events, none, db))
	events.append_array(_fire_hero_combat_dmg_locks_ally_ready(
		state, source_id, target_id, false, target_was_ally, dd_events, none, db))
	return events


static func _combat_dmg_landed(dmg_events: Array, target_id: String) -> int:
	var total := 0
	for ev in dmg_events:
		if (ev as GameEvent).event_type == "damage_dealt" \
				and (ev as GameEvent).payload.get("target", "") == target_id:
			total += int((ev as GameEvent).payload.get("amount", 0))
	return total


# True when card_id is a hero AND its controller has an in-play equipment
# carrying `flag` in its hero_row (a triggered/ongoing equipment power, no
# ready/exhaust requirement).
static func _hero_wields_flag(state: GameState, card_id: String,
		flag: String, db) -> bool:
	if db == null:
		return false
	var card := state.get_card(card_id)
	if not card:
		return false
	var ps := state.players.get(card.controller) as PlayerState
	if not ps or ps.hero_instance_id != card_id:
		return false
	for eq in state.cards_in_zone(card.controller + "_hero_row"):
		var edef := db.get_def(eq.card_def_id) as CardDef
		if edef and edef.card_type == "Equipment" and _has_effect_flag_prefix(edef, flag):
			return true
	return false


# on_combat_damage_to_hero:EFFECT[:N] triggered powers, checked at combat
# conclusion. EFFECT `draw` draws N for the attacker's controller (Randipan);
# `discard_controller` makes the damaged hero's controller discard N via the
# standard pending-discard machinery (Samuel Grey) — no-op on an empty hand.
static func _fire_combat_damage_to_hero_triggers(state: GameState,
		attacker_id: String, hero_controller: String,
		defender_is_hero: bool, hero_dmg_landed: int, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if not defender_is_hero or hero_dmg_landed <= 0 or db == null:
		return events
	var attacker := state.get_card(attacker_id)
	if not attacker:
		return events
	var def := state.effective_def(attacker.instance_id, db)
	if not def or def.effects == "":
		return events
	for segment in def.effects.split("|"):
		var parts := segment.strip_edges().split(":")
		if parts[0] != "on_combat_damage_to_hero":
			continue
		var effect := parts[1].strip_edges() if parts.size() > 1 else ""
		var n := int(parts[2]) if parts.size() > 2 else 1
		match effect:
			"draw":
				for _i in n:
					events.append_array(_draw_one(state, attacker.controller, db))
			"discard_controller":
				if hero_controller != "" \
						and not state.cards_in_zone(hero_controller + "_hand").is_empty():
					state.pending_discard_player = hero_controller
					state.pending_discard_count  = n
					events.append(GameEvent.discard_choice_opened(
						hero_controller, n, "card_effect"))
	return events


# ── Najan Spiritbinder (outland_178) ──────────────────────────────────────────
# "When Najan Spiritbinder deals combat damage to a hero, you may destroy target
# ability." A combat CONCLUSION trigger (rule 703) with Vestia's breadth: no role
# clause (attacking, or retaliating as a defender/protector), so both packets are
# scanned; the victim must be a HERO and the damage must have actually LANDED
# (717.2b). The effect is Sister Rot's — optional, Burn Away's pool, announced as
# a chain link with the target chosen — so it reuses the enter-play targeted
# point (pending_enter_play_effect) whole: UI, AI, 706 re-check and a real
# response window all come along. No legal ability in play → no point opens.
# Per 707.3 the source is not re-checked, so a Najan killed by the other packet
# still gets her choice.
static func _fire_combat_dmg_hero_destroy_ability(state: GameState,
		attacker_id: String, defender_id: String,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	if db == null or not state.pending_enter_play_effect.is_empty():
		return []
	var flag := "on_combat_damage_to_hero_destroy_ability"
	var source_id := ""
	if _card_has_flag(state, attacker_id, flag, db) and _is_hero(state, defender_id) \
			and _combat_dmg_landed(atk_events, defender_id) > 0:
		source_id = attacker_id
	elif _card_has_flag(state, defender_id, flag, db) and _is_hero(state, attacker_id) \
			and _combat_dmg_landed(def_events, attacker_id) > 0:
		source_id = defender_id
	if source_id == "" or get_enter_play_ability_targets(state, db).is_empty():
		return []
	state.pending_enter_play_effect = {
		"card_id": source_id,
		"effect": "destroy_ability",
		"dmg_type": "destroy",
		"amount": 0,
		"optional": true,
	}
	return [GameEvent.enter_play_target_required(source_id, "destroy", 0)]


# Opens the Green Whelp Armor bounce point if all conditions hold. Returns the
# whelp_bounce_opened event (or []). See _do_combat_conclusion.
static func _maybe_open_whelp_bounce(state: GameState, attacker_id: String,
		defender_id: String, hero_controller: String, attacker_was_ally: bool,
		defender_is_hero: bool, hero_dmg_landed: int, db) -> Array[GameEvent]:
	if not attacker_was_ally or not defender_is_hero or hero_dmg_landed <= 0:
		return []
	if hero_controller == "" or not state.is_in_play(attacker_id) \
			or not state.is_in_play(defender_id):
		return []
	# Wielder must control an in-play Green Whelp Armor in their hero_row.
	var has_armor := false
	for card in state.cards_in_zone(hero_controller + "_hero_row"):
		if _has_effect_flag_prefix(db.get_def(card.card_def_id) as CardDef, "whelp_bounce"):
			has_armor = true
			break
	if not has_armor:
		return []
	var cost := 2
	if state.get_available_resources(hero_controller) < cost:
		return []
	state.pending_whelp_bounce_player  = hero_controller
	state.pending_whelp_bounce_ally_id = attacker_id
	state.pending_whelp_bounce_cost    = cost
	return [GameEvent.whelp_bounce_opened(hero_controller, attacker_id, cost)]


# Entry point for the Green Whelp Armor bounce decision (NOT chain-based — called
# directly by the scene, like choose_strike). pay == false means decline. If paid,
# spends the resources and moves the attacking ally to its owner's hand.
static func choose_whelp_bounce(state: GameState, pay: bool,
		db = null) -> Array[GameEvent]:
	if state.pending_whelp_bounce_player == "":
		return []
	var player_id := state.pending_whelp_bounce_player
	var ally_id   := state.pending_whelp_bounce_ally_id
	var cost      := state.pending_whelp_bounce_cost
	state.pending_whelp_bounce_player  = ""
	state.pending_whelp_bounce_ally_id = ""
	state.pending_whelp_bounce_cost    = 0

	var events: Array[GameEvent] = []
	if pay and state.is_in_play(ally_id) \
			and state.get_available_resources(player_id) >= cost:
		events.append_array(_pay_resources(state, player_id, cost, db))
		var ally := state.get_card(ally_id)
		var owner := ally.owner if ally else ""
		events.append_array(GameLogic.move_card(state, ally_id, owner + "_hand"))
		events.append(GameEvent.whelp_bounce_resolved(player_id, ally_id))
	return events


# ── Vestia Abiectus (dark_portal_194) ─────────────────────────────────────────
# "When Vestia Abiectus deals combat damage, you may put an ability you control
# into its owner's hand."
#
# A combat CONCLUSION trigger (rule 703), like Brigg / Zy'lah / Wraith Scythe —
# not a 602.1/602.3 chain trigger. Its breadth is Wraith Scythe's: the text says
# "deals combat damage" with NO victim clause (a hero counts as much as an ally)
# and NO role clause (she qualifies attacking, and retaliating while defending or
# protecting), so both packets are scanned.
#
# "An ability you control" is a CHOICE, not a target — nothing is announced, so
# 706 Untargetable is irrelevant. The card is OPTIONAL ("you may"), so it opens a
# direct-call point rather than resolving inline like the mandatory conclusion
# triggers around it (see data/rules_deviations.md "Vestia Abiectus").

# Every in-play Ability card `player_id` CONTROLS. get_destroy_kind_candidates's
# "ability" pool already sweeps both hero rows, both ally rows (totems are
# ability allies, 305.3a) and the shared "attached" zone; the only narrowing here
# is the controller.
#
# An ATTACHMENT you control counts even when its host is an OPPOSING ally —
# _resolve_attach sets the attachment's controller to the caster, and the host is
# irrelevant to who controls it. That is the whole recycling loop (Entangling
# Roots goes down on their ally, then comes home to be replayed).
static func get_vestia_return_candidates(state: GameState, db,
		player_id: String) -> Array:
	var result: Array = []
	for cid in get_destroy_kind_candidates(state, db, "ability"):
		var card := state.get_card(cid)
		if card and card.controller == player_id:
			result.append(cid)
	return result


# Opens the point if Vestia dealt combat damage this conclusion and her
# controller actually controls an ability. Returns the opened event (or []).
# Only ONE point is opened per conclusion: the engine's combat model has a single
# attacker and a single defender, so at most one of the two can be a Vestia.
static func _fire_combat_dmg_return_own_ability(state: GameState,
		attacker_id: String, defender_id: String,
		atk_events: Array, def_events: Array, db) -> Array[GameEvent]:
	if db == null:
		return []
	# Already answering another mandatory choice — don't stack a second one.
	if state.pending_vestia_return_player != "":
		return []
	var source_id := ""
	# Source attacking → damage it dealt to the defender (hero or ally).
	var atk_fires: bool = _card_has_flag(state, attacker_id, "on_combat_damage_return_own_ability", db)
	var def_fires: bool = _card_has_flag(state, defender_id, "on_combat_damage_return_own_ability", db)
	if atk_fires and _combat_dmg_landed(atk_events, defender_id) > 0:
		source_id = attacker_id
	# Source defending (attacked directly or protecting) → its retaliation.
	elif def_fires and _combat_dmg_landed(def_events, attacker_id) > 0:
		source_id = defender_id
	if source_id == "":
		return []
	# Per 707.3 the source is not re-checked — she may have died to the other
	# packet and the effect still happens — so the CONTROLLER is snapshotted off
	# the card rather than re-read from a board position she may no longer hold.
	var src := state.get_card(source_id)
	if src == null:
		return []
	var controller: String = src.controller
	var pool := get_vestia_return_candidates(state, db, controller)
	if pool.is_empty():
		return []   # nothing to choose — no point opens at all
	state.pending_vestia_return_player = controller
	state.pending_vestia_return_source = source_id
	state.pending_vestia_return_ids    = pool
	return [GameEvent.vestia_return_opened(controller, source_id, pool)]


# Entry point for the Vestia Abiectus return decision (NOT chain-based — called
# directly by the scene, like choose_whelp_bounce). `card_id` "" declines, which
# is always legal ("you MAY").
#
# The pick is re-checked against a LIVE pool rather than against the queued ids:
# nothing can resolve while this point is open (it hard-blocks priority), but the
# guard keeps a direct caller from returning something it doesn't control.
# The card goes to its OWNER's hand, not the controller's — a stolen ability
# goes home (415.9d's convention).
static func choose_vestia_return(state: GameState, card_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_vestia_return_player == "":
		return []
	var player_id := state.pending_vestia_return_player
	state.pending_vestia_return_player = ""
	state.pending_vestia_return_source = ""
	state.pending_vestia_return_ids    = []

	var events: Array[GameEvent] = []
	if card_id == "":
		return events   # declined
	if not get_vestia_return_candidates(state, db, player_id).has(card_id):
		return events
	var card := state.get_card(card_id)
	var owner: String = card.owner if card else player_id
	events.append_array(GameLogic.move_card(state, card_id, owner + "_hand"))
	events.append(GameEvent.vestia_return_resolved(player_id, card_id))
	return events


# ── Feral Rage (azeroth_21) ───────────────────────────────────────────────────
# "Ongoing: When your hero is dealt combat damage while in bear form, you may
# pay (1). If you do, draw a card."
#
# Recipe `combat_damage_in_form_draw:FORM:COST` — the form and the cost are
# arguments, so a cat-form or a differently-priced version is data only.
#
# Opened at combat conclusion, the whelp bounce's point, because "combat damage"
# is the whole condition and the turn event log does not record whether a packet
# was combat damage. Both packets are scanned, not just the attacker's: the card
# says "is DEALT combat damage" with no role clause, so it fires for a hero
# defending, a hero that stepped in as protector, AND an attacking hero taking
# the defender's retaliation. Damage prevented in full was never dealt (717.2b),
# so a hit fully absorbed by armor triggers nothing.
#
# One offer PER IN-PLAY COPY (the power is on each card), and the amount of
# damage is irrelevant — one hit is one offer, whether it was for 1 or for 10.
static func _maybe_open_feral_rage(state: GameState, atk_events: Array,
		def_events: Array, db) -> Array[GameEvent]:
	if db == null:
		return []
	# Damage actually landed on each player's own hero, from either packet.
	var hit: Dictionary = {}
	for ev_list in [atk_events, def_events]:
		for ev in ev_list:
			if (ev as GameEvent).event_type != "damage_dealt":
				continue
			if int((ev as GameEvent).payload.get("amount", 0)) <= 0:
				continue
			var tid := str((ev as GameEvent).payload.get("target", ""))
			var target := state.get_card(tid)
			if not target:
				continue
			var ps := state.players.get(target.controller) as PlayerState
			if ps and ps.hero_instance_id == tid:
				hit[target.controller] = true
	for pid in hit:
		if not state.is_in_play(str(state.players[pid].hero_instance_id)):
			continue   # hero died to the hit — the game is over, nothing to draw into
		for card in state.cards_in_zone(str(pid) + "_hero_row"):
			var def := db.get_def(card.card_def_id) as CardDef
			if not def:
				continue
			var args := _effect_args(def, "combat_damage_in_form_draw")
			if args.is_empty():
				continue
			var form: String = str(args[0]) if args.size() > 0 else ""
			# "While in bear form" is read HERE, as the damage is dealt — a form
			# broken later in the turn does not retract an offer already open.
			if not hero_is_in_form(state, str(pid), form, db):
				continue
			var cost := int(args[1]) if args.size() > 1 else 0
			if state.get_available_resources(str(pid)) < cost:
				continue   # unaffordable — the point never opens
			state.pending_feral_rage_queue.append(str(pid))
	return _open_next_feral_rage(state, db)


# Peek the front queued Feral Rage offer and open it. Re-checks affordability:
# an earlier offer in the same queue may have spent the resources.
static func _open_next_feral_rage(state: GameState, db) -> Array[GameEvent]:
	if state.pending_feral_rage_player != "":
		return []   # one at a time
	while not state.pending_feral_rage_queue.is_empty():
		var pid: String = state.pending_feral_rage_queue[0]
		var cost := _feral_rage_cost(state, pid, db)
		if cost < 0 or state.get_available_resources(pid) < cost:
			state.pending_feral_rage_queue.pop_front()
			continue
		state.pending_feral_rage_player = pid
		state.pending_feral_rage_cost   = cost
		return [GameEvent.feral_rage_opened(pid, cost)]
	state.pending_feral_rage_player = ""
	state.pending_feral_rage_cost   = 0
	return []


# The cheapest in-play Feral Rage cost for this player; -1 if none is in play
# (the card left play between the hit and the offer).
static func _feral_rage_cost(state: GameState, player_id: String, db) -> int:
	if db == null:
		return -1
	var best := -1
	for card in state.cards_in_zone(player_id + "_hero_row"):
		var def := db.get_def(card.card_def_id) as CardDef
		if not def:
			continue
		var args := _effect_args(def, "combat_damage_in_form_draw")
		if args.is_empty():
			continue
		var cost := int(args[1]) if args.size() > 1 else 0
		if best < 0 or cost < best:
			best = cost
	return best


# Entry point for the Feral Rage draw decision (NOT chain-based — called
# directly by the scene, like choose_whelp_bounce). pay == false declines.
# "If you do" (709.2f): the draw happens only because the payment did.
static func choose_feral_rage(state: GameState, pay: bool,
		db = null) -> Array[GameEvent]:
	if state.pending_feral_rage_player == "":
		return []
	var player_id := state.pending_feral_rage_player
	var cost      := state.pending_feral_rage_cost
	state.pending_feral_rage_queue.pop_front()
	state.pending_feral_rage_player = ""
	state.pending_feral_rage_cost   = 0

	var events: Array[GameEvent] = []
	if pay and state.get_available_resources(player_id) >= cost:
		events.append_array(_pay_resources(state, player_id, cost, db))
		events.append_array(_draw_one(state, player_id, db))
		events.append(GameEvent.feral_rage_resolved(player_id))
	else:
		events.append(GameEvent.feral_rage_declined(player_id))
	events.append_array(_open_next_feral_rage(state, db))
	return events


# The `:`-separated arguments of the named effects segment, [] if the def has no
# such segment. (The KEY itself is dropped — args[0] is the first argument.)
static func _effect_args(def: CardDef, key: String) -> Array:
	if not def or def.effects == "":
		return []
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == key:
			var out: Array = []
			for i in range(1, parts.size()):
				out.append(parts[i].strip_edges())
			return out
	return []


# ── Graveyard search (generic query API) ──────────────────────────────────────
#
# Effects segments: graveyard_to_hand:TYPE:MIN:MAX:OWNER[:MAX_COST]
#                    graveyard_to_rfg:TYPE:MIN:MAX:OWNER[:MAX_COST]
#   TYPE     — card_type filter ("Ally", "Ability", …) or "any"
#   MIN/MAX  — how many cards must/may be chosen (min=max for exact counts)
#   OWNER    — whose graveyard(s): "own", "opponent", or "both"
#   MAX_COST — optional printed-cost ceiling (omit or -1 for no limit)
# _to_hand returns the chosen cards to the controller's hand;
# _to_rfg removes them from the game (rule 415.7 — owner's RFG zone).

# Parse the graveyard-search requirement off a card def. {} if the def has none.
static func get_graveyard_search_requirement(def: CardDef) -> Dictionary:
	if not def or def.effects == "":
		return {}
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		var key := parts[0].strip_edges()
		if parts.size() >= 5 and (key == "graveyard_to_hand" or key == "graveyard_to_rfg" \
				or key == "graveyard_to_play"):
			var dest := "hand"
			if key == "graveyard_to_rfg":
				dest = "rfg"
			elif key == "graveyard_to_play":
				dest = "play"
			# MAX_COST may be the literal token "resources" (Ancestral Spirit:
			# "cost less than or equal to the number of resources you have") — a
			# dynamic cap resolved against the searching player's total resource
			# count at candidate time, not a fixed number. An optional 7th field
			# is a damage-on-enter mode for `graveyard_to_play` (Ancestral Spirit:
			# "health_minus_1" — enters with damage = its health − 1).
			var cost_field := parts[5].strip_edges() if parts.size() >= 6 else ""
			var dyn_cost := cost_field == "resources"
			# MAX may be the literal token "X" (Cold Snap: "up to X … cards") —
			# resolved against the x_value announced with the play, exactly as the
			# COST is. Read it through graveyard_max_count, never off the field.
			var max_field := parts[3].strip_edges()
			var dyn_max := max_field == "X"
			return {
				"card_type":    parts[1].strip_edges(),
				"min_count":    int(parts[2]),
				"max_count":    0 if dyn_max else int(max_field),
				"max_count_x":  dyn_max,
				"owner":        parts[4].strip_edges(),
				"max_cost":     -1 if (dyn_cost or cost_field == "") else int(cost_field),
				"max_cost_dynamic": dyn_cost,
				"damage_mode":  parts[6].strip_edges() if parts.size() >= 7 else "",
				# Riders carried on their own segments rather than as extra
				# positional fields (Cold Snap): a type-line TAG filter narrowing
				# the pool, and a constraint that the chosen SET hold no two cards
				# of the same name.
				"tag_filter":     _effect_flag_arg(def, "gy_tag"),
				"distinct_names": _has_effect_flag(def, "gy_distinct_names"),
				"dest":         dest,
				"source":       "graveyard",
			}
		# Deck search (The Missing Diplomat): deck_to_hand:TYPE:MIN:MAX[:MAX_COST].
		# Always searches the completer's own deck; the deck is shuffled afterward
		# (rule 413.2). MIN 0 means the reward may find nothing (rule 413.3) — the
		# quest still completes, it just does nothing.
		if parts.size() >= 4 and key == "deck_to_hand":
			return {
				"card_type": parts[1].strip_edges(),
				"min_count": int(parts[2]),
				"max_count": int(parts[3]),
				"owner":     "own",
				"max_cost":  int(parts[4]) if parts.size() >= 5 else -1,
				# Same riders as the graveyard flavour above (Premeditation:
				# "Search your deck for up to two COMBO cards"). Carried on their
				# own segments rather than as extra positional fields, so a deck
				# search and a graveyard search narrow their pool the same way.
				"tag_filter":     _effect_flag_arg(def, "gy_tag"),
				"distinct_names": _has_effect_flag(def, "gy_distinct_names"),
				"dest":      "hand",
				"source":    "deck",
			}
	return {}


# Minimum ally-row party size required to complete a quest (e.g. The Defias
# Brotherhood: "require_ally_count:4"). Returns 0 if the quest has no such gate.
static func get_quest_ally_count_requirement(def: CardDef) -> int:
	if not def or def.effects == "":
		return 0
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts.size() >= 2 and parts[0].strip_edges() == "require_ally_count":
			return int(parts[1])
	return 0


# Counterattack!-style condition: an OPPONENT's party must hold strictly more
# allies than the completer's. The mirror of require_ally_count (The Defias
# Brotherhood) — same "While …, pay (N) to complete this quest" wording, so like
# that gate it is checked at ANNOUNCEMENT only: it restricts using the completion
# power, it is not a target, and nothing re-checks it at resolution.
# "Allies in a party" is the ally_row, totems included (305.3a).
static func quest_requires_opponent_more_allies(def: CardDef) -> bool:
	if not def or def.effects == "":
		return false
	for entry in def.effects.split("|"):
		if entry.strip_edges() == "require_opponent_more_allies":
			return true
	return false


# Extra completion COST paid in exhausted allies (The Love Potion: "Exhaust two
# allies in your party and pay (1) to complete this quest"). Returns 0 when the
# quest has no such cost. The allies are announced WITH the completion (like the
# graveyard-target rewards) and exhausted on chain entry — rule 412.2, same
# timing as an [Activate] tap.
static func get_quest_ally_exhaust_requirement(def: CardDef) -> int:
	if not def or def.effects == "":
		return 0
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts.size() >= 2 and parts[0].strip_edges() == "exhaust_allies":
			return int(parts[1])
	return 0


# Completion COST paid by destroying the quest itself (Into the Maw of Madness:
# "Destroy Into the Maw of Madness to complete this quest"). Unlike the
# sacrifice_self EXTRACOST on an activated power — which is deliberately paid at
# resolution so a source killed in response no-ops it — this is a hand-card-style
# additional cost paid at ANNOUNCEMENT (rule 412.2, like The Love Potion's
# exhaust): the quest is already in the graveyard while the reward sits on the
# chain, so an opponent interrupting the link cancels the reward and the cost
# stays paid. It also makes the announcement non-retractable (see can_retract) —
# a destroyed card can't be un-destroyed.
#
# Note the quest is a RESOURCE while it sits face-up in the resource row, so this
# cost is permanently -1 resource on top of the card itself.
static func quest_cost_destroys_self(def: CardDef) -> bool:
	if not def or def.effects == "":
		return false
	for entry in def.effects.split("|"):
		if entry.strip_edges() == "complete_cost_destroy_self":
			return true
	return false


# Lazy Peons: "Exhaust Lazy Peons to complete this quest." The completion cost
# is exhausting the quest ITSELF, so it is paid at announcement (rule 412.2)
# exactly like Into the Maw of Madness' destroy — but it is refundable, so the
# announcement stays retractable. The quest must be READY to be completable,
# which is what makes the resource pay order matter: see _resource_pay_order,
# where such a quest is spent dead last.
static func quest_cost_exhausts_self(def: CardDef) -> bool:
	return _def_has_flag(def, "complete_cost_exhaust_self")


# Rule 710.1b: "enters play exhausted" is processed DURING entry, not as a ready
# entry followed by an exhaust. For a resource that means the card provides
# nothing on the turn it is placed (Lazy Peons).
static func enters_play_exhausted(def: CardDef) -> bool:
	return _def_has_flag(def, "enters_play_exhausted")


static func _def_has_flag(def: CardDef, flag: String) -> bool:
	if not def or def.effects == "":
		return false
	for entry in def.effects.split("|"):
		if entry.strip_edges() == flag:
			return true
	return false


# Allies that could pay an "exhaust N allies" quest cost: every READY card in the
# player's ally row (totems included — they are allies in the party).
static func get_quest_exhaust_candidates(state: GameState,
		player_id: String) -> Array[String]:
	var result: Array[String] = []
	for card in state.cards_in_zone(player_id + "_ally_row"):
		if not card.is_exhausted:
			result.append(card.instance_id)
	return result


# Torek's Assault-style condition: an opposing hero must have been dealt
# damage this turn by an ally in the quest controller's party.
static func quest_requires_hero_damaged_by_ally(def: CardDef) -> bool:
	if not def or def.effects == "":
		return false
	for entry in def.effects.split("|"):
		if entry.strip_edges() == "require_hero_damaged_by_ally":
			return true
	return false


# "Use only on your turn" (rule 701.1) — the ONE turn-player gate, shared by
# quests, hero powers, ally powers and equipment powers.
#
# Per 701.1 that printed restriction means exactly "your turn" and NOTHING more:
# the power stays instant-speed, so it is legal in a combat window and in
# response to a link already on the chain. The stricter "non-combat action phase
# + priority + empty chain" reading is the separate *Basic* restriction (701.1a),
# which is a printed keyword no card in the pool carries — so it deliberately has
# no flag here. Do not re-add a phase or empty-chain check to this gate.
#
# The same flag also carries an engine-only restriction (NOT in the printed
# rules — see data/rules_deviations.md) for cards whose effect can only ever
# matter on the controller's own turn (For the Horde!, Rayder, Ryn Dreamstrider);
# restricting them to the turn player lets Turbo and the AI skip them off-turn.
static func requires_turn_player(def: CardDef) -> bool:
	if not def or def.effects == "":
		return false
	for entry in def.effects.split("|"):
		if entry.strip_edges() == "require_turn_player":
			return true
	return false


# "During an opponent's turn" (Dragonkin Menace) — the mirror of
# require_turn_player, and a real printed restriction rather than an engine-only
# lockout. Like that gate it restricts the TURN and nothing else: the completion
# stays instant-speed, so it is legal in the opponent's combat windows and in
# response to a link already on the chain — which is the whole card, since a
# character readied outside your own turn is one that can protect again.
static func requires_opponent_turn(def: CardDef) -> bool:
	if not def or def.effects == "":
		return false
	for entry in def.effects.split("|"):
		if entry.strip_edges() == "require_opponent_turn":
			return true
	return false


# "Use only if your hero has no damage on it" (Clarity of Thought) — a USE
# restriction in the require_turn_player family (701.1), not an effect condition.
# Two consequences follow from that, and both are deliberate:
#   * It is checked at ANNOUNCEMENT only (_can_use_ally_power), never re-checked
#     at resolution — damage landing on the hero in the response window does NOT
#     fizzle the draw, exactly as the turn is not re-checked for a
#     require_turn_player power. Contrast Thangal's require_form_state, which IS
#     re-checked because the form is what the effect reads (709.2a); a draw reads
#     nothing about the hero.
#   * It restricts nothing else — the power stays instant-speed, so an undamaged
#     hero may draw in a combat window or in response to a link.
# "No damage ON IT" is damage counters, not missing health: a hero healed back to
# full qualifies again, which is what makes this pair with the Priest heals.
static func requires_hero_undamaged(def: CardDef) -> bool:
	if not def or def.effects == "":
		return false
	for entry in def.effects.split("|"):
		if entry.strip_edges() == "require_hero_undamaged":
			return true
	return false


# Back-compat alias — quests reach the same gate.
static func quest_requires_turn_player(def: CardDef) -> bool:
	return requires_turn_player(def)


# ── Form state ("your hero is in bear form") ──────────────────────────────────
# A Form card prints what form its controller's hero is IN (Bear Form: "Your
# hero is in bear form"; Cat Form: "…in cat form"), which is a separate axis
# from the `form:N` slot tag (uniqueness). What the form GRANTS is the third
# axis, and it hangs off THIS one: GameState.FORM_GRANTS maps the form name to
# its keywords and ATK bonus, so declaring the state is the whole recipe.
# Cards that key on the form by name — Thangal's "Use only while he's in bear
# form" — must read the state, never a grant: two forms could grant the same
# thing, and now a grant is not even on the card to read.
# `form_state:NAME` marks the Form; `require_form_state:NAME` gates the reader.

# The form name a card declares its controller's hero to be in ("" if none).
static func form_state_of(def: CardDef) -> String:
	if not def or def.effects == "":
		return ""
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts.size() > 1 and parts[0].strip_edges() == "form_state":
			return parts[1].strip_edges().to_lower()
	return ""


# The form name a power requires its user's hero to be in ("" = no restriction).
static func requires_form_state(def: CardDef) -> String:
	if not def or def.effects == "":
		return ""
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts.size() > 1 and parts[0].strip_edges() == "require_form_state":
			return parts[1].strip_edges().to_lower()
	return ""


# Is player_id's hero currently in the named form? Read LIVE off that player's
# hero_row, so it lifts the instant the Form leaves play (a form break, a
# destroy, a second Form sacrificed to the 414.3b slot check).
# Delegates to GameState.hero_form_states — the ONE implementation of this read.
# A continuous modifier (Predatory Strikes' ATK aura) has to ask the same
# question from inside get_atk, and GameState must not depend on the resolver,
# so the scan lives there and this is the resolver-side name for it.
static func hero_is_in_form(state: GameState, player_id: String,
		form_name: String, db) -> bool:
	if not db or form_name == "":
		return false
	return form_name.to_lower() in state.hero_form_states(player_id, db)


# All graveyard cards matching a requirement, from player_id's point of view.
static func get_graveyard_search_candidates(state: GameState, player_id: String,
		req: Dictionary, db) -> Array[String]:
	var result: Array[String] = []
	if req.is_empty() or not db:
		return result
	# Deck-search rewards (The Missing Diplomat) look through the completer's own
	# deck rather than a graveyard. Same type/cost filtering below.
	var zone_suffix := "_graveyard"
	if req.get("source", "graveyard") == "deck":
		zone_suffix = "_deck"
	var owner: String = req.get("owner", "own")
	var gy_players: Array[String] = []
	if owner == "own" or owner == "both":
		gy_players.append(player_id)
	if owner == "opponent" or owner == "both":
		gy_players.append(_other_player(state, player_id))
	var type_filter: String = req.get("card_type", "any")
	var max_cost: int = req.get("max_cost", -1)
	var tag_filter: String = req.get("tag_filter", "")
	# Dynamic cost cap (Ancestral Spirit): "cost <= the number of resources you
	# have" — the searching player's total resource count (rule wording counts
	# resources controlled, exhausted or not).
	if req.get("max_cost_dynamic", false):
		max_cost = state.get_total_resources(player_id)
	for gy_player in gy_players:
		for card in state.cards_in_zone(gy_player + zone_suffix):
			var def := db.get_def(card.card_def_id) as CardDef
			if not def:
				continue
			# "any" / "Any" both mean no type filter — reveal_pick's grammar
			# capitalises it and Premeditation's deck search reuses that spelling.
			if type_filter.to_lower() != "any" and type_filter != "":
				# 305.3a — a Totem card counts as an ally card in every zone.
				var type_ok := def.card_type == type_filter \
						or def.card_subtype == type_filter \
						or (type_filter == "Ally" and is_ally_card_def(def))
				if not type_ok:
					continue
			if max_cost >= 0 and def.cost > max_cost:
				continue
			# Type-line TAG filter (Cold Snap: "Frost ability cards"). Substring
			# on the tags column, the convention `form_break` and
			# `ability_cost_mod_by_tag` already use — so "Frost Talent" matches
			# "Frost" and a future "Frost Combo" would too.
			if tag_filter != "" and not (tag_filter in def.tags):
				continue
			result.append(card.instance_id)
	return result


# How many cards this search may take. `max_count` is a printed number for every
# card but Cold Snap, whose "up to X" is the X announced with the play — the ONE
# place the fixed and X cases are reconciled, so the submission gate, the router's
# browser and the AI can't disagree about the ceiling.
static func graveyard_max_count(req: Dictionary, x_value: int = 0) -> int:
	if req.get("max_count_x", false):
		return max(x_value, 0)
	return int(req.get("max_count", 1))


# True when this search announces its picks as `target_ids` (a list) rather than
# as a single `target_id`. "Any number" (Cannibalize, min 0) and "up to X"
# (Cold Snap) are lists; the mandatory single pick (Ancestral Spirit's reanimate,
# Call the Spirit's fetch) is not.
static func graveyard_pick_is_multi(req: Dictionary) -> bool:
	if req.is_empty():
		return false
	if req.get("max_count_x", false):
		return true
	return int(req.get("min_count", 1)) == 0 or int(req.get("max_count", 1)) > 1


# Cold Snap: "…cards with DIFFERENT names…" — a constraint on the chosen SET, not
# on the pool, so it is checked at announcement over the picks rather than filtered
# out of the candidates. Names can't change, so resolution needs no re-check.
static func graveyard_picks_names_distinct(state: GameState, ids: Array, db) -> bool:
	if not db:
		return true
	var seen := {}
	for cid in ids:
		var card := state.get_card(cid)
		var def := db.get_def(card.card_def_id) as CardDef if card else null
		if not def:
			continue
		if seen.has(def.card_name):
			return false
		seen[def.card_name] = true
	return true


# Cold Snap: "Remove Cold Snap from the game." The spell exiles ITSELF as part of
# its own resolution instead of going to the graveyard — so a later copy can never
# fetch it back. A rider on the play, not an effect segment of its own.
static func ability_rfg_self_on_resolve(def: CardDef) -> bool:
	return _has_effect_flag(def, "rfg_self")


# Probe: could this quest be completed if valid graveyard targets were supplied?
# Used by UI highlights and AI before the player has chosen targets.
static func can_use_quest_no_target_check(state: GameState, quest_id: String,
		player_id: String, db) -> bool:
	var probe := PendingAction.make("use_quest", player_id,
			{"quest_id": quest_id, "_skip_target_check": true})
	return can_submit(state, probe, db)


# ── Quest completion ───────────────────────────────────────────────────────────

static func _can_use_quest(state: GameState, action: PendingAction,
		db = null) -> bool:
	# Quest completion is an activated power — usable any time player has priority.
	if action.source_player != state.priority_player:
		return false
	var quest_id: String = action.params.get("quest_id", "")
	var card := state.get_card(quest_id)
	if not card or card.controller != action.source_player:
		return false
	# Must be a face-up (not yet completed) quest in the resource row.
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "resource_row":
		return false
	if card.face_down:
		return false
	# Can't chain this quest's completion with itself while it's already pending.
	for pending in state.pending_actions:
		var p_action := pending as PendingAction
		if p_action and p_action.action_type == "use_quest" \
				and p_action.params.get("quest_id", "") == quest_id:
			return false
	if not db:
		return true
	var def := db.get_def(card.card_def_id) as CardDef
	if not def or def.card_type != "Quest":
		return false
	# Lazy Peons: exhausting the quest IS the completion cost, so an already
	# exhausted copy can't be completed (and it enters play exhausted, so it is
	# never completable on the turn it is placed).
	if quest_cost_exhausts_self(def) and card.is_exhausted:
		return false
	# Check additional resource cost (e.g. "Pay 1" on A Donation of Wool).
	var resource_cost: int = max(def.cost, 0)
	if resource_cost > state.get_available_resources(action.source_player):
		return false
	# Extra cost in exhausted allies (The Love Potion). The allies are announced
	# with the completion and must all be ready allies in the completer's party.
	var exhaust_req := get_quest_ally_exhaust_requirement(def)
	if exhaust_req > 0:
		var exhaust_candidates := get_quest_exhaust_candidates(state, action.source_player)
		if exhaust_candidates.size() < exhaust_req:
			return false
		if not action.params.get("_skip_target_check", false):
			var ally_ids: Array = action.params.get("ally_ids", [])
			if ally_ids.size() != exhaust_req:
				return false
			for aid in ally_ids:
				if aid not in exhaust_candidates or ally_ids.count(aid) > 1:
					return false
	# Party-size gating condition (e.g. The Defias Brotherhood: 4+ allies).
	var ally_req := get_quest_ally_count_requirement(def)
	if ally_req > 0 \
			and state.cards_in_zone(action.source_player + "_ally_row").size() < ally_req:
		return false
	# Counterattack!: "While there are more allies in an opponent's party than in
	# yours" — strictly more, so an equal board doesn't qualify. In a duel there
	# is exactly one opponent, so nothing is chosen.
	if quest_requires_opponent_more_allies(def):
		var own_allies := state.cards_in_zone(action.source_player + "_ally_row").size()
		var opp_id := _other_player(state, action.source_player)
		if state.cards_in_zone(opp_id + "_ally_row").size() <= own_allies:
			return false
	# Torek's Assault-style condition: opposing hero damaged by our ally this
	# turn. Read from the turn event log (see game_logic/turn_state_flags.md);
	# the snapshot fields answer "was the source OUR ally at the moment the
	# damage landed", which stays true even if that ally has since died or
	# changed control.
	if quest_requires_hero_damaged_by_ally(def):
		var found := false
		for e in state.turn_events_of("damage_dealt"):
			if e.get("target_is_hero", false) \
					and e.get("source_is_ally", false) \
					and e.get("source_controller", "") == action.source_player \
					and e.get("target_controller", "") != action.source_player:
				found = true
				break
		if not found:
			return false
	# Engine-only deviation — see data/rules_deviations.md.
	if quest_requires_turn_player(def) and state.turn_player != action.source_player:
		return false
	# Dragonkin Menace: "During an opponent's turn" — the printed mirror of the
	# gate above.
	if requires_opponent_turn(def) and state.turn_player == action.source_player:
		return false
	# Graveyard-target rewards: targets are announced with the completion (rule 601-style
	# targeting) and must be legal now. Blocked entirely when too few candidates exist.
	var gy_req := get_graveyard_search_requirement(def)
	if not gy_req.is_empty():
		var candidates := get_graveyard_search_candidates(state, action.source_player, gy_req, db)
		if candidates.size() < int(gy_req.get("min_count", 1)):
			return false
		if action.params.get("_skip_target_check", false):
			return true
		var targets: Array = action.params.get("target_ids", [])
		if targets.size() < int(gy_req.get("min_count", 1)) \
				or targets.size() > int(gy_req.get("max_count", 1)):
			return false
		for tid in targets:
			if tid not in candidates or targets.count(tid) > 1:
				return false
	return true


static func _resolve_use_quest(state: GameState, action: PendingAction,
		db = null) -> Array[GameEvent]:
	var quest_id: String = action.params.get("quest_id", "")
	var card := state.get_card(quest_id)
	var q_def0 := db.get_def(card.card_def_id) as CardDef if (card and db) else null
	# A quest whose completion cost was destroying ITSELF (Into the Maw of Madness)
	# is already in the graveyard by now — it was paid at announcement (412.2), so
	# the "already used" guard and the face-down flip below are both meaningless
	# for it. What still resolves off the chain is the reward.
	var destroy_self := q_def0 != null and quest_cost_destroys_self(q_def0)
	if not card or (card.face_down and not destroy_self):
		return [GameEvent.make("action_fizzled", {
			"action_type": "use_quest", "reason": "quest_already_used",
		})]

	var events: Array[GameEvent] = []

	# Flip the quest face-down — it becomes a blank resource (no longer completable).
	if not destroy_self:
		card.face_down = true
	events.append(GameEvent.make("quest_completed", {
		"quest_id": quest_id,
		"player":   action.source_player,
	}))

	# Apply effects from the CardDef's effects string.
	if db:
		var def := db.get_def(card.card_def_id) as CardDef
		if def:
			# "Choose one … you may choose both" quests (qmode: segments) open a
			# mandatory reward choice instead of applying segments directly.
			if is_choice_quest_def(def):
				events.append_array(_open_quest_choice(
						state, action.source_player, quest_id, def, db))
			else:
				events.append_array(_apply_quest_reward(state, action.source_player, def.effects, db,
						action.params.get("target_ids", []), quest_id))

	return events


# Parse and execute a quest reward string. Format: "key:value" entries, pipe-separated.
# Effects that require player input (discard_from_hand) set pending state and emit
# a choice event; the caller must handle that event before continuing.
static func _apply_quest_reward(state: GameState, player_id: String,
		effects_str: String, db, target_ids: Array = [],
		quest_id: String = "") -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if effects_str == "":
		return events
	for entry in effects_str.split("|"):
		var parts := entry.strip_edges().split(":")
		# Argument-less reward segments are handled before the size guard below,
		# which exists so the flag segments that live alongside a reward
		# (require_turn_player, complete_cost_destroy_self…) are skipped here.
		if parts[0].strip_edges() == "shuffle_graveyard_into_deck":
			# Blueleaf Tubers: "Reward: Shuffle your graveyard into your deck."
			events.append_array(
				GameLogic.shuffle_graveyard_into_deck(state, player_id))
			continue
		if parts[0].strip_edges() == "ready_party_character":
			# Dragonkin Menace: "Reward: Ready a hero or ally in your party."
			# Opens a mandatory choice unless the party holds nothing exhausted.
			events.append_array(_open_quest_ready_choice(state, player_id, quest_id))
			continue
		if parts[0].strip_edges() == "ready_unattacked_allies":
			# The Relics of Wakening: "Reward: Ready all allies in your party
			# that haven't attacked this turn." Mandatory, free, non-targeted and
			# choiceless, so it resolves inline and nothing is announced.
			events.append_array(_ready_unattacked_allies(state, player_id))
			continue
		if parts.size() < 2:
			continue
		match parts[0].strip_edges():
			"party_buff_atk_attacking":
				# For the Horde!: "Horde allies in your party have +X ATK
				# while attacking this turn." Tracked player-side (not
				# per-card) so it also covers Horde allies that enter play
				# later this turn.
				var amount := int(parts[1])
				var ps := state.players.get(player_id) as PlayerState
				if ps:
					ps.party_atk_buffs_this_turn.append({"amount": amount, "alignment": "Horde"})
					events.append(GameEvent.party_atk_buff_added(player_id, amount, "Horde"))
			"draw":
				var n := int(parts[1])
				for _i in n:
					events.append_array(_draw_one(state, player_id, db))
			"create_token":
				# Tooga's Quest: "Reward: Put a unique Turtle ally token named
				# Tooga with 1 ATK and 1 health into play." The delayed half of
				# the reward ("at the start of your next turn, remove Tooga from
				# the game — if you do, draw two cards") rides on the TOKEN as a
				# rfg_self_next_turn segment, so it simply doesn't happen if the
				# token is gone by then. See TurnManager._apply_start_of_turn_effects.
				var q_token_id := parts[1].strip_edges()
				var q_token_n := int(parts[2]) if parts.size() > 2 else 1
				if q_token_id != "":
					events.append_array(_put_token_into_play(
						state, player_id, q_token_id, q_token_n, db))
			"recursion_on_opposing_ally_death":
				# Operation Recombobulation (dark_portal_292): "Reward: When an
				# opposing non-token ally is destroyed this turn, you may put an ally
				# card from your graveyard into your hand." Cold Blood's grant shape —
				# store the turn-event-log index the reward became active at, so the
				# trigger is forward-looking as printed and every death this turn is
				# then read off the log's `ally_destroyed` entries
				# (see game_logic/turn_state_flags.md). Re-completing sets the index
				# only if not already active, so a second quest can't rewind past
				# deaths the first one already handled.
				var rc_ps := state.players.get(player_id) as PlayerState
				if rc_ps and rc_ps.recomb_from_index < 0:
					rc_ps.recomb_from_index = state.turn_events.size()
			"discard_from_hand":
				var n := int(parts[1])
				state.pending_discard_player = player_id
				state.pending_discard_count  = n
				events.append(GameEvent.discard_choice_opened(player_id, n))
			"graveyard_to_hand":
				# Targets were validated at announcement; re-check they are still
				# in a graveyard at resolution (fizzle per-card otherwise).
				for tid in target_ids:
					var t_card := state.get_card(tid)
					if not t_card:
						continue
					var t_zone := state.zones.get(t_card.zone_id) as Zone
					if not t_zone or t_zone.zone_type != "graveyard":
						continue
					events.append_array(GameLogic.move_card(state, tid, player_id + "_hand"))
					events.append(GameEvent.card_returned_from_graveyard(tid, player_id))
			"graveyard_to_play":
				# Finkle Einhorn: put a chosen ally from graveyard directly into
				# play. Re-check each target is still in a graveyard, set its
				# controller to the completer, then bring it into play so its
				# enter-play triggers fire exactly as if played from hand.
				for tid in target_ids:
					var t_card := state.get_card(tid)
					if not t_card:
						continue
					var t_zone := state.zones.get(t_card.zone_id) as Zone
					if not t_zone or t_zone.zone_type != "graveyard":
						continue
					t_card.controller = player_id
					events.append_array(_bring_ally_into_play(state, tid, db))
			"graveyard_to_rfg":
				# Same re-check as graveyard_to_hand; cards go to their owner's
				# RFG zone (rule 415.7a) instead of the hand.
				for tid in target_ids:
					var t_card := state.get_card(tid)
					if not t_card:
						continue
					var t_zone := state.zones.get(t_card.zone_id) as Zone
					if not t_zone or t_zone.zone_type != "graveyard":
						continue
					events.append_array(GameLogic.move_card(state, tid, t_card.owner + "_rfg"))
					events.append(GameEvent.card_removed_from_game(tid, player_id))
			"reveal_pick":
				# Big Game Hunter / Kibler's Exotic Pets / Zapped Giants: reveal the
				# top N cards; the controller puts a revealed card of the required
				# type into hand and the rest go to the bottom of the deck. The pick
				# is a mandatory post-resolution choice (choose_reveal_pick) when at
				# least one matching card is revealed.
				var want_type := parts[1].strip_edges()
				var reveal_n := int(parts[2]) if parts.size() > 2 else 1
				# Optional trailing flags, order-independent:
				#   "opponent" — the OTHER player makes the pick (The Princess
				#                Trapped); default is the controller.
				#   "to_top"   — the picked card goes back on TOP of the deck instead
				#                of into hand (It's a Secret to Everybody).
				#   "private"  — a "look at", not a reveal: only the chooser sees the
				#                cards (It's a Secret to Everybody).
				var chooser := player_id
				var to_top := false
				var is_private := false
				for i in range(3, parts.size()):
					match parts[i].strip_edges():
						"opponent":
							chooser = "p2" if player_id == "p1" else "p1"
						"to_top":
							to_top = true
						"private":
							is_private = true
				events.append_array(_reveal_pick(state, player_id, want_type, reveal_n,
						db, chooser, to_top, is_private))
			"deck_to_hand":
				# The Missing Diplomat: search your deck, reveal the chosen ally,
				# put it into your hand. Re-check each target is still in the
				# player's deck at resolution (fizzle per-card otherwise). Rule
				# 413.2/415.3b: the owner shuffles the deck after the search — do
				# so even if no card was found (the deck was still searched).
				events.append_array(_deck_to_hand(state, player_id, target_ids))
	return events


# Deck search (rule 413) — the ONE implementation, shared by the quest reward
# (The Missing Diplomat) and the hand ability (Premeditation), so the two can't
# drift apart. The chosen cards were announced with the play/completion and are
# re-checked here: one that already left the deck simply drops out.
#
# 413.2: the owner SHUFFLES the deck after searching it, and does so even when
# the search found nothing — the deck was still looked through. 413.3: a search
# of a hidden zone for a description may legally fail to find, which is why
# MIN 0 makes the card perfectly playable with nothing to take.
#
# The cards are REVEALED as they are taken (`card_revealed_from_deck`), so the
# rest of the deck stays hidden but what was fetched is public information.
static func _deck_to_hand(state: GameState, player_id: String,
		picks: Array) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	for tid: String in picks:
		var t_card := state.get_card(tid)
		if not t_card:
			continue
		var t_zone := state.zones.get(t_card.zone_id) as Zone
		if not t_zone or t_zone.zone_type != "deck":
			continue
		events.append(GameEvent.card_revealed_from_deck(tid, player_id))
		events.append_array(GameLogic.move_card(state, tid, player_id + "_hand"))
	var deck_zone := state.zones.get(player_id + "_deck") as Zone
	if deck_zone:
		deck_zone.card_ids.shuffle()
		events.append(GameEvent.make("deck_shuffled", {"player": player_id}))
	return events


# Reveal the top N cards of the player's deck for a "reveal_pick" quest reward.
# Cards stay physically at the top of the deck; if any match `want_type`, set the
# pending choice and emit reveal_pick_opened (the scene resolves it via
# choose_reveal_pick). If none match, all revealed cards go straight to the
# bottom of the deck with no choice.
# `chooser` is who makes the pick — the owner unless the card says otherwise
# (The Princess Trapped: "Target opponent chooses one"). `want_type` "Any"
# makes every revealed card selectable.
static func _reveal_pick(state: GameState, player_id: String, want_type: String,
		n: int, db, chooser: String = "", to_top: bool = false,
		is_private: bool = false) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var deck := state.zones.get(player_id + "_deck") as Zone
	if not deck or deck.card_ids.is_empty():
		events.append(GameEvent.make("deck_empty", {"player": player_id}))
		return events
	var count: int = min(n, deck.card_ids.size())
	var revealed: Array[String] = []
	for i in count:
		revealed.append(deck.card_ids[i])
	var selectable: Array[String] = []
	for cid in revealed:
		events.append(GameEvent.card_revealed_from_deck(cid, player_id))
		var c := state.get_card(cid)
		var d := db.get_def(c.card_def_id) as CardDef if c and db else null
		var type_matches := d != null and (
			(want_type == "Ally" and is_ally_card_def(d)) or d.card_type == want_type)
		if want_type == "Any" or type_matches:
			selectable.append(cid)
	# Always open the choice — even when nothing matches, the controller still
	# gets to SEE the revealed cards before they go to the bottom of the deck
	# (they acknowledge with an empty pick via choose_reveal_pick). selectable
	# may be empty; the resolver then sends every revealed card to the bottom.
	state.pending_reveal_pick_player = player_id
	state.pending_reveal_pick_chooser = chooser if chooser != "" else player_id
	state.pending_reveal_pick_ids = selectable
	state.pending_reveal_pick_all = revealed
	state.pending_reveal_pick_to_top = to_top
	state.pending_reveal_pick_private = is_private
	events.append(GameEvent.reveal_pick_opened(player_id, selectable, revealed,
			want_type, state.pending_reveal_pick_chooser, to_top, is_private))
	return events


# Entry point: the controller has chosen which revealed card to keep. The picked
# card goes to hand; every other revealed card goes to the bottom of the deck in
# revealed order. Called directly by the scene (not via submit_action), like
# choose_pet_sacrifice. card_id must be one of the selectable (matching) cards,
# OR "" when nothing matched (pending_reveal_pick_ids empty) — the player merely
# acknowledges and every revealed card goes to the bottom.
static func choose_reveal_pick(state: GameState, card_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_reveal_pick_player == "":
		return []
	var no_pick := state.pending_reveal_pick_ids.is_empty()
	if no_pick:
		if card_id != "":
			return []   # nothing was selectable — only the empty acknowledgement is valid
	elif card_id not in state.pending_reveal_pick_ids:
		return []   # must pick a card of the required type
	var player_id := state.pending_reveal_pick_player
	var revealed := state.pending_reveal_pick_all.duplicate()
	var to_top := state.pending_reveal_pick_to_top
	# Clear pending state up front so subsequent moves can't re-enter this path.
	state.pending_reveal_pick_player = ""
	state.pending_reveal_pick_chooser = ""
	state.pending_reveal_pick_ids = []
	state.pending_reveal_pick_all = []
	state.pending_reveal_pick_to_top = false
	state.pending_reveal_pick_private = false

	var events: Array[GameEvent] = []
	if not no_pick:
		# to_top (It's a Secret to Everybody): the picked card simply STAYS where
		# it is — the revealed cards never left the top of the deck, so once the
		# others are pushed to the bottom below it is back on top by itself.
		if not to_top:
			events.append_array(GameLogic.move_card(state, card_id, player_id + "_hand"))
		events.append(GameEvent.make("reveal_pick_resolved", {
			"player": player_id, "card_id": card_id, "to_top": to_top,
		}))
	for cid: String in revealed:
		if cid == card_id:
			continue
		events.append_array(GameLogic.move_card(state, cid, player_id + "_deck"))
	return events


# ── Quest reward choice ("Choose one … you may choose both") ──────────────────
# Hidden Enemies / A New Plague / Thwarting Kolkar Aggression / Crown of the
# Earth. Recipe: two `qmode:EFFECT[:ARGS]` segments (printed order) plus a
# `qchoice_both_race:RACE` segment — when the completer's HERO has that race
# (substring of the hero def's tags, same match as requires_hero_race) AND both
# modes are currently available, the completer may choose both, in either
# order. The pick and every sub-choice are direct calls (NOT the chain), like
# the reveal pick; can_submit / pass_priority hard-block while pending.

static func _quest_choice_pending(state: GameState) -> bool:
	return state.pending_quest_choice_player != "" \
		or state.pending_quest_ally_grant_player != "" \
		or state.pending_plague_destroy_player != "" \
		or state.pending_plague_destroy_source != "" \
		or state.pending_quest_facedown_player != "" \
		or state.pending_quest_ready_player != "" \
		or state.pending_quest_shuffle_player != ""


# Inner mode strings ("draw:1", "ally_ferocity_this_turn", …) in printed order.
static func get_quest_reward_modes(def: CardDef) -> Array[String]:
	var modes: Array[String] = []
	if not def or def.effects == "":
		return modes
	for entry in def.effects.split("|"):
		var seg := entry.strip_edges()
		if seg.begins_with("qmode:"):
			modes.append(seg.trim_prefix("qmode:"))
	return modes


static func is_choice_quest_def(def: CardDef) -> bool:
	return not get_quest_reward_modes(def).is_empty()


# The `qchoice_both_race:RACE` segment's race, or "" when absent.
static func quest_choice_both_race(def: CardDef) -> String:
	if not def or def.effects == "":
		return ""
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "qchoice_both_race" and parts.size() > 1:
			return parts[1].strip_edges()
	return ""


# Does the player's HERO have the given race? The race lives in the hero def's
# tags column ("Orc Shaman", "Night Elf Priest") — substring match, same as the
# deck authorizer's requires_hero_race check (covers multi-word races).
static func hero_has_race(state: GameState, player_id: String, race: String,
		db) -> bool:
	if race == "" or not db:
		return false
	var hero := state.get_hero(player_id)
	if not hero:
		return false
	var def := db.get_def(hero.card_def_id) as CardDef
	return def != null and race in def.tags


# Can this reward mode currently do anything / be legally chosen? Modes that
# need a target or a condition are unavailable (greyed out) when it can't be
# met — a deviation from "choose and fizzle", see data/rules_deviations.md
# "Quest reward choices".
static func quest_mode_available(state: GameState, player_id: String,
		mode: String, db) -> bool:
	var key := mode.split(":")[0].strip_edges()
	match key:
		"ally_ferocity_this_turn", "ally_cant_attack_this_turn":
			return not get_quest_ally_grant_targets(state, db).is_empty()
		"each_player_destroys_ally":
			# "If an ally is in your party" — the completer must have one.
			return not state.cards_in_zone(player_id + "_ally_row").is_empty()
		"opponent_quest_face_down":
			return not _face_up_quests(state, _other_player(state, player_id), db).is_empty()
		"ready_equipment":
			# A Refugee's Quandary: "Ready one of your equipment." Unavailable
			# with nothing of the completer's exhausted — readying a ready card
			# is a no-op, so there would be nothing to choose. That also knocks
			# out the Gnome "choose both", leaving the draw alone.
			return not get_quest_ready_candidates(
					state, player_id, db, "equipment").is_empty()
		_:
			# draw / hand_to_deck_draw / shuffle_graveyard_pick — always
			# available. Poison Water's shuffle is "any NUMBER of cards",
			# and zero is a number: the mode is legally choosable on an empty
			# graveyard, it simply does nothing. Marking it unavailable there
			# would also silently knock out the Tauren "choose both".
			return true


# Legal targets for Hidden Enemies' ferocity grant: any in-play ally, either
# party (the printed text says just "target ally"), 706 Untargetable respected.
static func get_quest_ally_grant_targets(state: GameState, db) -> Array[String]:
	var targets: Array[String] = []
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_ally_row"):
			if _is_legal_target(state, card.instance_id, db):
				targets.append(card.instance_id)
	return targets


# The quest-ready pool, in two flavours — ONE choice point, two rewards:
#   "character" — Dragonkin Menace, "a hero or ally in your party": the
#                 completer's own hero plus every card in their ally_row
#                 (totems included, 305.3a).
#   "equipment" — A Refugee's Quandary, "one of your equipment": every in-play
#                 Equipment the completer controls in their own hero_row.
#                 Rule 304 makes armor, weapons and Items ALL Equipment, so all
#                 three are offered; the hero and their allies never are.
# Both are a CHOICE, not a target: nothing is announced, so 706 Untargetable does
# not apply and an Untargetable card is perfectly eligible. Only EXHAUSTED cards
# are offered in either flavour — readying a ready card is a no-op, so a board
# with nothing exhausted is no decision at all (and, for a qmode reward, an
# unavailable mode). Read LIVE at resolution, so a card exhausted or destroyed
# while an earlier mode resolved is accounted for.
static func get_quest_ready_candidates(state: GameState, player_id: String,
		db = null, kind: String = "character") -> Array[String]:
	var result: Array[String] = []
	if kind == "equipment":
		for card in state.cards_in_zone(player_id + "_hero_row"):
			if card.is_exhausted \
					and _is_in_play_equipment(state, card.instance_id, db):
				result.append(card.instance_id)
		return result
	var hero := state.get_hero(player_id)
	if hero and hero.is_exhausted:
		result.append(hero.instance_id)
	for card in state.cards_in_zone(player_id + "_ally_row"):
		if card.is_exhausted:
			result.append(card.instance_id)
	return result


# The pool for whichever quest-ready choice is currently open — the one read the
# UI and the AI make, so neither has to know which reward opened the point
# (get_active_death_target_targets' convention).
static func get_active_quest_ready_candidates(state: GameState,
		db = null) -> Array[String]:
	if state.pending_quest_ready_player == "":
		return []
	return get_quest_ready_candidates(state, state.pending_quest_ready_player,
			db, state.pending_quest_ready_kind)


# Open the ready choice as the reward resolves (709.2b — the choice belongs to
# resolution, not to the announcement). Nothing exhausted in the party → the
# reward simply does nothing and no choice point opens.
# The Relics of Wakening (`dark_portal_296`): "Reward: Ready all allies in your
# party that haven't attacked this turn."
#
# "Allies in your party" is the completer's ally_row read LIVE at resolution, so
# a totem qualifies (305.3a) while the HERO never does, and an ally that arrived
# after the quest was announced is readied too. "Haven't attacked this turn" is a
# turn-HISTORY condition and is answered from the turn event log's
# `character_attacked` entries (see game_logic/turn_state_flags.md) — the
# `attacked_this_turn` counter next to it is NOT that record: it is only ever set
# when a ready_on_attack source exists.
#
# Non-targeted, mandatory and choiceless, so nothing is announced (706 is
# irrelevant) and it can never fizzle. GameLogic.ready_card no-ops on an
# already-ready card, so an untouched party is a legal no-op rather than an
# illegal completion. Ready-step locks (Earthbind Totem, Entangling Roots, Gouge)
# deliberately do NOT gate this: they block the READY STEP, not ready effects.
static func _ready_unattacked_allies(state: GameState,
		player_id: String) -> Array[GameEvent]:
	var attacked := {}
	for e in state.turn_events_of("character_attacked"):
		attacked[e.get("card_id", "")] = true
	var events: Array[GameEvent] = []
	for card in state.cards_in_zone(player_id + "_ally_row"):
		if attacked.has(card.instance_id):
			continue
		events.append_array(GameLogic.ready_card(state, card.instance_id))
	return events


static func _open_quest_ready_choice(state: GameState, player_id: String,
		quest_id: String, kind: String = "character",
		db = null) -> Array[GameEvent]:
	if get_quest_ready_candidates(state, player_id, db, kind).is_empty():
		return []
	state.pending_quest_ready_player = player_id
	state.pending_quest_ready_source = quest_id
	state.pending_quest_ready_kind   = kind
	return [GameEvent.quest_ready_target_required(quest_id, player_id, kind)]


# Entry point: the completer picked the character in their party to ready.
# Direct call (NOT the chain) like every other quest sub-choice; can_submit /
# pass_priority hard-block while pending.
static func choose_quest_ready_target(state: GameState, card_id: String,
		db) -> Array[GameEvent]:
	if state.pending_quest_ready_player == "":
		return []
	if card_id not in get_active_quest_ready_candidates(state, db):
		return []
	state.pending_quest_ready_player = ""
	state.pending_quest_ready_source = ""
	state.pending_quest_ready_kind   = ""
	var events: Array[GameEvent] = GameLogic.ready_card(state, card_id)
	events.append_array(_run_quest_mode_queue(state, db))
	return events


# Galway Steamwhistle's pool: "one of your weapons" — every weapon card the
# player controls in their own hero_row (any weapon, not just Melee: the card
# says "weapons"). A CHOICE, not a target, so 706 Untargetable does not apply.
# Only EXHAUSTED weapons are offered: readying a ready weapon is a no-op, so a
# board of ready weapons is no decision at all. Read live at resolution, so a
# weapon destroyed or struck-with in the response window is accounted for.
static func get_weapon_ready_candidates(state: GameState, player_id: String,
		db, melee_only: bool = false) -> Array[String]:
	var result: Array[String] = []
	if not db:
		return result
	for card in state.cards_in_zone(player_id + "_hero_row"):
		if not card.is_exhausted:
			continue
		var def := db.get_def(card.card_def_id) as CardDef
		if not def or def.card_type != "Equipment":
			continue
		if _weapon_info(def).is_empty():
			continue
		# Totemic Call's Air mode narrows the pool to MELEE weapons; Galway
		# Steamwhistle's says simply "weapons" and takes any.
		if melee_only and not _is_melee_weapon(state, card.instance_id, db):
			continue
		result.append(card.instance_id)
	return result


# Open the weapon-ready choice as the power resolves (709.2b). No exhausted
# weapon → the clause simply does nothing and no choice point opens; exactly
# one → it readies immediately rather than prompting for a forced pick.
static func _open_weapon_ready_choice(state: GameState, player_id: String,
		source_id: String, db, melee_only: bool = false) -> Array[GameEvent]:
	var weapons := get_weapon_ready_candidates(state, player_id, db, melee_only)
	if weapons.is_empty():
		return []
	if weapons.size() == 1:
		return GameLogic.ready_card(state, weapons[0])
	state.pending_weapon_ready_player     = player_id
	state.pending_weapon_ready_source     = source_id
	state.pending_weapon_ready_ids        = weapons
	state.pending_weapon_ready_melee_only = melee_only
	return [GameEvent.weapon_ready_required(source_id, player_id, weapons)]


# Entry point: the controller picked which weapon readies. Direct call (NOT the
# chain), like the strike point; can_submit / pass_priority hard-block while
# pending, so an unanswered choice can't be skipped.
static func choose_weapon_ready(state: GameState, weapon_id: String,
		db) -> Array[GameEvent]:
	if state.pending_weapon_ready_player == "":
		return []
	if weapon_id not in get_weapon_ready_candidates(
			state, state.pending_weapon_ready_player, db,
			state.pending_weapon_ready_melee_only):
		return []
	state.pending_weapon_ready_player     = ""
	state.pending_weapon_ready_source     = ""
	state.pending_weapon_ready_ids        = []
	state.pending_weapon_ready_melee_only = false
	return GameLogic.ready_card(state, weapon_id)


# Poison Water's pool: every card in the completer's OWN graveyard, any type.
# A CHOICE, not a target — nothing is announced, so 706 Untargetable does not
# apply (and a card in a graveyard is not in play to begin with).
static func get_quest_shuffle_candidates(state: GameState,
		player_id: String) -> Array[String]:
	var result: Array[String] = []
	for card in state.cards_in_zone(player_id + "_graveyard"):
		result.append(card.instance_id)
	return result


# Entry point: the completer picked the subset of their graveyard to shuffle
# back. Direct call (NOT the chain) like every other quest sub-choice;
# can_submit / pass_priority hard-block while pending. An EMPTY array is a legal
# answer ("any number" includes zero) and still shuffles the deck.
static func choose_quest_graveyard_shuffle(state: GameState, card_ids: Array,
		db) -> Array[GameEvent]:
	if state.pending_quest_shuffle_player == "":
		return []
	var player_id := state.pending_quest_shuffle_player
	var pool := get_quest_shuffle_candidates(state, player_id)
	var picked: Array[String] = []
	for cid in card_ids:
		# Re-checked at run time: a card that left the graveyard while an
		# earlier mode resolved is simply dropped, and a duplicate id can't
		# move the same card twice.
		if cid in pool and cid not in picked:
			picked.append(cid)
	state.pending_quest_shuffle_player = ""
	state.pending_quest_shuffle_source = ""
	var events: Array[GameEvent] = GameLogic.shuffle_cards_into_deck(
			state, player_id, picked)
	events.append_array(_run_quest_mode_queue(state, db))
	return events


# A player's face-up Quest cards in their resource row (Kolkar candidates).
static func _face_up_quests(state: GameState, player_id: String,
		db) -> Array[String]:
	var result: Array[String] = []
	for card in state.cards_in_zone(player_id + "_resource_row"):
		if card.face_down:
			continue
		var def := db.get_def(card.card_def_id) as CardDef if db else null
		if def and def.card_type == "Quest":
			result.append(card.instance_id)
	return result


# Open the reward choice as the quest resolves. Every qmode quest carries a
# draw mode, so at least one mode is always available.
static func _open_quest_choice(state: GameState, player_id: String,
		quest_id: String, def: CardDef, db) -> Array[GameEvent]:
	var modes: Array = []
	var available_count := 0
	for mode in get_quest_reward_modes(def):
		var avail := quest_mode_available(state, player_id, mode, db)
		modes.append({"mode": mode, "available": avail})
		if avail:
			available_count += 1
	var can_both := available_count >= 2 \
		and hero_has_race(state, player_id, quest_choice_both_race(def), db)
	state.pending_quest_choice_player   = player_id
	state.pending_quest_choice_quest    = quest_id
	state.pending_quest_choice_modes    = modes
	state.pending_quest_choice_can_both = can_both
	return [GameEvent.quest_choice_opened(player_id, quest_id, modes, can_both)]


# Entry point: the completer picked their reward mode(s), in resolution order.
# chosen = 1 mode string, or 2 distinct ones when can_both. Direct call.
static func choose_quest_modes(state: GameState, chosen: Array,
		db) -> Array[GameEvent]:
	if state.pending_quest_choice_player == "":
		return []
	if chosen.is_empty() or chosen.size() > 2:
		return []
	if chosen.size() == 2 and (not state.pending_quest_choice_can_both
			or chosen[0] == chosen[1]):
		return []
	for m in chosen:
		var found := false
		for entry in state.pending_quest_choice_modes:
			if entry.get("mode", "") == m and entry.get("available", false):
				found = true
				break
		if not found:
			return []
	var player_id := state.pending_quest_choice_player
	var quest_id  := state.pending_quest_choice_quest
	state.pending_quest_choice_player   = ""
	state.pending_quest_choice_quest    = ""
	state.pending_quest_choice_modes    = []
	state.pending_quest_choice_can_both = false
	for m in chosen:
		state.quest_mode_queue.append(
			{"player": player_id, "quest_id": quest_id, "mode": m})
	return _run_quest_mode_queue(state, db)


# "Put your hand on the bottom of your deck, then draw that many cards."
# Shared by Crown of the Earth's quest reward mode and Ilandre Moonspear's
# [Activate] power. Bottom in current hand order (move_card appends to the
# deck's end = bottom), then draw the same count — the draws happen AFTER the
# hand is gone, so an empty hand is a legal no-op and a short deck can deck the
# player (410.6b, via _draw_one).
static func _hand_to_deck_draw(state: GameState, player_id: String,
		db = null) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var hand_ids: Array[String] = []
	for c in state.cards_in_zone(player_id + "_hand"):
		hand_ids.append(c.instance_id)
	for cid in hand_ids:
		events.append_array(GameLogic.move_card(state, cid, player_id + "_deck"))
	events.append(GameEvent.hand_returned_to_deck(player_id, hand_ids.size()))
	for _i in hand_ids.size():
		events.append_array(_draw_one(state, player_id, db))
	return events


# Run queued reward modes front-first until the queue is empty or a mode opens
# a sub-choice (the choose_* resolver for that sub-choice re-enters here).
static func _run_quest_mode_queue(state: GameState, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	while not state.quest_mode_queue.is_empty():
		var entry: Dictionary = state.quest_mode_queue.pop_front()
		var player_id: String = entry.get("player", "")
		var quest_id: String  = entry.get("quest_id", "")
		var mode: String      = entry.get("mode", "")
		var parts := mode.split(":")
		match parts[0].strip_edges():
			"draw":
				var n := int(parts[1]) if parts.size() > 1 else 1
				for _i in n:
					events.append_array(_draw_one(state, player_id, db))
			"hand_to_deck_draw":
				events.append_array(_hand_to_deck_draw(state, player_id, db))
			"shuffle_graveyard_pick":
				# Poison Water. WHICH cards is a resolution choice (709.2b), so
				# the pool is read here, not at completion. An empty graveyard
				# opens no choice point at all — there is nothing to pick from
				# and nothing to shuffle back.
				if get_quest_shuffle_candidates(state, player_id).is_empty():
					continue
				state.pending_quest_shuffle_player = player_id
				state.pending_quest_shuffle_source = quest_id
				events.append(GameEvent.quest_shuffle_required(quest_id, player_id,
						get_quest_shuffle_candidates(state, player_id)))
				return events
			"ally_ferocity_this_turn", "ally_cant_attack_this_turn":
				# Hidden Enemies' ferocity grant and The Perfect Stout's attack
				# lock: one choice point, one pool, two grants — the kind rides
				# on the pending state, so the UI and the AI need know nothing
				# about which reward opened it.
				# Re-check at run time (the board may have changed while an
				# earlier mode resolved) — no legal ally left, the mode fizzles.
				if get_quest_ally_grant_targets(state, db).is_empty():
					continue
				var grant_kind := "ferocity" \
						if parts[0].strip_edges() == "ally_ferocity_this_turn" \
						else "cannot_attack"
				state.pending_quest_ally_grant_player = player_id
				state.pending_quest_ally_grant_source = quest_id
				state.pending_quest_ally_grant_kind   = grant_kind
				events.append(GameEvent.quest_ally_grant_target_required(
						quest_id, player_id, grant_kind))
				return events
			"ready_equipment":
				# A Refugee's Quandary: "Ready one of your equipment." WHICH one
				# is a resolution choice (709.2b), so the pool is read here and
				# not at completion — equipment exhausted for armor prevention
				# or an [Activate] power since the quest went on the chain is
				# offered, and one destroyed meanwhile is not. Re-checked at run
				# time like every other mode: nothing exhausted left (an earlier
				# mode readied it, or it left play) and the mode simply fizzles.
				events.append_array(_open_quest_ready_choice(
						state, player_id, quest_id, "equipment", db))
				if state.pending_quest_ready_player != "":
					return events
			"each_player_destroys_ally":
				# "If an ally is in your party" — re-check the completer's
				# condition at run time; without it the whole mode no-ops.
				if state.cards_in_zone(player_id + "_ally_row").is_empty():
					continue
				# Every player with an ally sacrifices one of their own; the
				# completer picks first, then the opponent.
				state.pending_plague_destroy_queue.clear()
				var opp := _other_player(state, player_id)
				for pid in [player_id, opp]:
					if not state.cards_in_zone(pid + "_ally_row").is_empty():
						state.pending_plague_destroy_queue.append(pid)
				state.pending_plague_destroy_player = state.pending_plague_destroy_queue[0]
				state.pending_plague_destroy_source = quest_id
				events.append(GameEvent.plague_destroy_required(
						state.pending_plague_destroy_player, quest_id))
				return events
			"opponent_quest_face_down":
				# "Target player" is auto-chosen as the opponent (see
				# data/rules_deviations.md "Thwarting Kolkar Aggression"); the
				# TARGET player picks which of their face-up quests flips.
				var t_player := _other_player(state, player_id)
				var candidates := _face_up_quests(state, t_player, db)
				if candidates.is_empty():
					continue   # nothing to flip — the mode fizzles
				state.pending_quest_facedown_player = t_player
				state.pending_quest_facedown_ids    = candidates
				events.append(GameEvent.quest_facedown_required(t_player, candidates))
				return events
	return events


# Entry point: the completer picked the ally that receives this reward's
# this-turn grant — Hidden Enemies' ferocity, or The Perfect Stout's attack
# lock. Both are Buff-based, so the end-of-turn sweep gives "this turn" for
# free (correct even when the quest is completed on the opponent's turn) and
# leaving play clears them:
#   ferocity      — stat "grant_ferocity", read by _has_keyword
#   cannot_attack — Litori Frostburn's restriction, read by get_legal_attackers
# Either party's allies are legal in both cases ("target ally", no "opposing"
# clause), so a human may lock down their own — and the ferocity grant is the
# one you WANT on your own board, which is why the choice is the completer's.
static func choose_quest_ally_grant_target(state: GameState, target_id: String,
		db) -> Array[GameEvent]:
	if state.pending_quest_ally_grant_player == "":
		return []
	if target_id not in get_quest_ally_grant_targets(state, db):
		return []
	var source_id := state.pending_quest_ally_grant_source
	var kind      := state.pending_quest_ally_grant_kind
	state.pending_quest_ally_grant_player = ""
	state.pending_quest_ally_grant_source = ""
	state.pending_quest_ally_grant_kind   = ""
	var card := state.get_card(target_id)
	var events: Array[GameEvent] = []
	if kind == "cannot_attack":
		card.active_buffs.append(
			Buff.make("quest_cant_attack", source_id, "cannot_attack", 1, "turns", 1))
		events.append(GameEvent.cant_attack_applied(target_id, source_id))
	else:
		card.active_buffs.append(
			Buff.make("quest_ferocity", source_id, "grant_ferocity", 1, "turns", 1))
		events.append(GameEvent.ferocity_granted(target_id, source_id))
	events.append_array(_run_quest_mode_queue(state, db))
	return events


# ── Psychic Scream (azeroth_85) — `each_opponent_bounce_allies:N` ─────────────
# "Each opponent puts three allies from his party into their owners' hands."
#
# A New Plague's `each_player_destroys_ally` with three changes, and each one is
# the card:
#
#   • The destroy becomes a BOUNCE — so the ally is not gone, it is back in a
#     hand to be replayed. That makes this a tempo blowout rather than removal,
#     and it is why it costs 6.
#   • "EACH OPPONENT", not each player — the caster's own party is untouched, so
#     unlike the Plague this is one-sided.
#   • THREE allies, not one, and "three" is a MAXIMUM: a party of two loses both
#     and the queue moves on. So the whole point is answering a board that has
#     over-committed.
#
# WHO CHOOSES is the subtle half. "Each opponent puts three allies from HIS
# party" — the opponent's party, the opponent's pick, so this opens a direct-call
# choice point for THEM (the Plague's shape), not for the caster. Nothing is
# targeted: 706 Untargetable is irrelevant, an Untargetable ally is perfectly
# choosable, and the card can never fizzle.
#
# The party is read LIVE at each pick, so an ally that arrived in the response
# window is choosable and one killed by an earlier pick's death trigger is not.
# Bouncing goes through GameLogic.move_card to the OWNER's hand (415.9d), so
# 400.6a resets damage/exhaust/buffs, 400.5 destroys the ally's attachments, a
# combat proposal it was part of fizzles (601.3), and a TOKEN ceases to exist
# instead of reaching a hand — three allies bounced is three tokens killed
# outright.
#
# Not a hand-size check: 503.2a is a wrap-up step, so an opponent may legally be
# pushed over their maximum and discards at the end of their own turn.
# The N of `each_opponent_bounce_allies:N`; 0 when the def doesn't carry it.
static func scream_bounce_count(def: CardDef) -> int:
	if not def or def.effects == "":
		return 0
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "each_opponent_bounce_allies":
			return int(parts[1]) if parts.size() > 1 else 1
	return 0


static func get_scream_bounce_candidates(state: GameState,
		player_id: String) -> Array[String]:
	var result: Array[String] = []
	for card in state.cards_in_zone(player_id + "_ally_row"):
		result.append(card.instance_id)
	return result


# Open the point for the front player of the queue, skipping any whose party is
# already empty. Clears the pending state once the queue drains.
static func _advance_scream_queue(state: GameState) -> Array[GameEvent]:
	while not state.pending_scream_queue.is_empty():
		var pid: String = state.pending_scream_queue[0]
		if get_scream_bounce_candidates(state, pid).is_empty():
			state.pending_scream_queue.pop_front()
			state.pending_scream_remaining = 0
			continue
		state.pending_scream_player = pid
		return [GameEvent.scream_bounce_required(pid,
				state.pending_scream_source, state.pending_scream_remaining)]
	state.pending_scream_player = ""
	state.pending_scream_source = ""
	state.pending_scream_remaining = 0
	return []


# Entry point: the pending player picked one ally in their OWN party to put into
# its owner's hand. Direct call, NOT the chain — can_submit / pass_priority
# hard-block while pending.
static func choose_scream_bounce(state: GameState, ally_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_scream_player == "":
		return []
	var player_id := state.pending_scream_player
	var card := state.get_card(ally_id)
	if not card or card.zone_id != player_id + "_ally_row":
		return []
	var events: Array[GameEvent] = []
	events.append_array(GameLogic.move_card(state, ally_id, card.owner + "_hand"))
	events.append(GameEvent.make("card_returned_to_hand", {
		"card_id": ally_id, "player": card.owner,
		"source_id": state.pending_scream_source,
	}))
	state.pending_scream_remaining -= 1
	if state.pending_scream_remaining <= 0:
		state.pending_scream_queue.pop_front()
		if not state.pending_scream_queue.is_empty():
			state.pending_scream_remaining = int(
					state.pending_scream_count_per_player)
	state.pending_scream_player = ""
	events.append_array(_advance_scream_queue(state))
	return events


# Open the whole effect: every OPPONENT of the caster with at least one ally in
# their party, in turn order after the caster.
static func _open_scream_bounce(state: GameState, caster: String,
		source_id: String, count: int) -> Array[GameEvent]:
	state.pending_scream_queue.clear()
	for pid in state.players:
		if pid != caster and not get_scream_bounce_candidates(state, pid).is_empty():
			state.pending_scream_queue.append(pid)
	if state.pending_scream_queue.is_empty():
		return []   # no opposing ally anywhere — the card legally does nothing
	state.pending_scream_source = source_id
	state.pending_scream_count_per_player = count
	state.pending_scream_remaining = count
	return _advance_scream_queue(state)

# Entry point: Shield Bash — the caster picked an ability card on the chain to
# interrupt (711), or "" to decline. Direct call, NOT the chain; can_submit /
# pass_priority hard-block while pending.
#
# The pool is re-checked rather than trusted from the ids the point carried: the
# choice resolves inline, so nothing can have moved, but re-asking keeps this
# honest if a future caller opens the point differently.
static func choose_shield_interrupt(state: GameState, link_card_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_shield_interrupt_player == "":
		return []
	var source_id := state.pending_shield_interrupt_source
	var events: Array[GameEvent] = []
	if link_card_id != "" and link_card_id in state.pending_shield_interrupt_ids:
		# 711.1: the whole text is interrupted and the card goes to its OWNER's
		# graveyard. 711.2: costs it already paid are NOT refunded.
		events.append_array(_interrupt_link(state, link_card_id, source_id, db))
	state.pending_shield_interrupt_player = ""
	state.pending_shield_interrupt_source = ""
	state.pending_shield_interrupt_ids.clear()
	return events


# Entry point: A New Plague — the pending player picked the ally in their own
# party to destroy. Advances to the next queued player, then the mode queue.
static func choose_plague_destroy(state: GameState, ally_id: String,
		db) -> Array[GameEvent]:
	if state.pending_plague_destroy_player == "":
		return []
	var player_id := state.pending_plague_destroy_player
	var card := state.get_card(ally_id)
	if not card or card.zone_id != player_id + "_ally_row":
		return []
	var events: Array[GameEvent] = []
	state.pending_plague_destroy_player = ""
	events.append_array(_destroy_card_trigger(
			state, ally_id, state.pending_plague_destroy_source, db))
	state.pending_plague_destroy_queue.pop_front()
	events.append_array(drain_plague_queue(state, db))
	return events


# Open the next queued A New Plague sacrifice, or finish the mode when the queue
# has drained. Split out of choose_plague_destroy because the destruction it
# just performed can open a choice point of its own — an on_destroyed TARGETED
# death trigger (Erytheis, Boneshanks, Vexra Darkfall) — and that choice belongs
# to the destruction, so it must be answered BEFORE the next player is asked for
# theirs. Opening both at once put two direct-call choice points on the board
# simultaneously: the scene started death targeting and then clobbered the
# router with the plague highlight, so the cursor read as the death trigger's
# while the click resolved the plague sacrifice.
#
# While a death choice is open the queue is simply left PAUSED (the pending
# player cleared, the queue and source kept), which `_quest_choice_pending`
# reads as still-pending so nothing else slips through. It is resumed from
# choose_death_target / revalidate_death_trigger, and again from the leading
# drain in pass_priority as a backstop.
static func drain_plague_queue(state: GameState, db) -> Array[GameEvent]:
	if state.pending_plague_destroy_source == "":
		return []
	if state.pending_plague_destroy_player != "":
		return []
	# A death trigger from the destruction we just performed owns the board.
	if state.pending_death_target_player != "":
		return []
	var events: Array[GameEvent] = []
	# Next player with an ally still in party picks theirs (a chained death
	# trigger may have emptied their board in the meantime — then skip).
	while not state.pending_plague_destroy_queue.is_empty():
		var next_pid: String = state.pending_plague_destroy_queue[0]
		if state.cards_in_zone(next_pid + "_ally_row").is_empty():
			state.pending_plague_destroy_queue.pop_front()
			continue
		state.pending_plague_destroy_player = next_pid
		events.append(GameEvent.plague_destroy_required(
				next_pid, state.pending_plague_destroy_source))
		return events
	state.pending_plague_destroy_player = ""
	state.pending_plague_destroy_source = ""
	events.append_array(_run_quest_mode_queue(state, db))
	return events


# Entry point: Thwarting Kolkar Aggression — the TARGET player picked which of
# their face-up quests turns face down (no completion, no reward — the quest
# simply becomes the same spent face-down resource a completed quest is).
static func choose_quest_facedown(state: GameState, quest_id: String,
		db) -> Array[GameEvent]:
	if state.pending_quest_facedown_player == "":
		return []
	if quest_id not in state.pending_quest_facedown_ids:
		return []
	var player_id := state.pending_quest_facedown_player
	state.pending_quest_facedown_player = ""
	state.pending_quest_facedown_ids    = []
	var card := state.get_card(quest_id)
	card.face_down = true
	var events: Array[GameEvent] = [
		GameEvent.quest_turned_face_down(quest_id, player_id)]
	events.append_array(_run_quest_mode_queue(state, db))
	return events


# Entry point: player (or AI) has chosen a card to discard.
static func choose_discard(state: GameState, card_id: String,
		_db = null) -> Array[GameEvent]:
	if state.pending_discard_count <= 0 or state.pending_discard_player == "":
		return []
	var card := state.get_card(card_id)
	if not card:
		return []
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand":
		return []
	if card.controller != state.pending_discard_player:
		return []

	var events: Array[GameEvent] = []
	events.append_array(GameLogic.discard_card(state, card_id))
	state.pending_discard_count -= 1
	# A discard the player cannot pay is simply not paid: if the hand ran dry the
	# remaining discards are dropped, exactly as an empty hand opens no discard at
	# all (see the `_open_discard` guard). Without this the choice point stays
	# pending forever and hard-blocks can_submit / pass_priority.
	if state.cards_in_zone(state.pending_discard_player + "_hand").is_empty():
		state.pending_discard_count = 0
	if state.pending_discard_count <= 0:
		state.pending_discard_player = ""
		state.pending_discard_count  = 0
	else:
		# More discards still needed — reopen choice.
		events.append(GameEvent.discard_choice_opened(
			state.pending_discard_player, state.pending_discard_count))
	return events


# ── Discard-or-give-control choice (Infernal) ─────────────────────────────────
# "At the start of your turn, discard a card, or target opponent gains control
# of [this]." Called directly by the scene (not via submit_action), like
# choose_pet_sacrifice — but unlike a mandatory discard, the player may decline.

# Player chose to discard a hand card and keep control of the source.
static func choose_control_discard(state: GameState, card_id: String,
		_db = null) -> Array[GameEvent]:
	if state.pending_control_discard_player == "" \
			or state.pending_control_discard_ids.is_empty():
		return []
	var card := state.get_card(card_id)
	if not card or card.controller != state.pending_control_discard_player:
		return []
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand":
		return []

	var events: Array[GameEvent] = []
	events.append_array(GameLogic.discard_card(state, card_id))
	state.pending_control_discard_ids.pop_front()
	_advance_control_discard_queue(state, events)
	return events


# Player declined to discard — the opponent gains control of the source
# (rule 401.3: the new controller moves it to his ally row). just_summoned is
# set because an ally can't attack or use powers unless it has been under its
# controller's control continuously since the start of their turn.
static func decline_control_discard(state: GameState,
		db = null) -> Array[GameEvent]:
	if state.pending_control_discard_player == "" \
			or state.pending_control_discard_ids.is_empty():
		return []
	var events: Array[GameEvent] = []
	var source_id: String = state.pending_control_discard_ids.pop_front()
	var source := state.get_card(source_id)
	if source and state.is_in_play(source_id):
		var old_ctrl := source.controller
		var new_ctrl := _other_player(state, old_ctrl)
		source.controller = new_ctrl
		source.just_summoned = true
		events.append_array(GameLogic.move_card(state, source_id, new_ctrl + "_ally_row"))
		events.append(GameEvent.control_changed(source_id, old_ctrl, new_ctrl))
		# The source may be a Pet (Infernal is) — the new controller's pet
		# capacity can now be violated exactly as if a second pet entered play.
		# The move above queued it; drain it now rather than waiting for the next
		# gate, since this is a direct call and no resolution follows it.
		events.append_array(drain_uniqueness_checks(state, db))
	_advance_control_discard_queue(state, events)
	return events


static func _advance_control_discard_queue(state: GameState,
		events: Array[GameEvent]) -> void:
	if state.pending_control_discard_ids.is_empty():
		state.pending_control_discard_player = ""
	else:
		events.append(GameEvent.control_discard_choice_opened(
			state.pending_control_discard_player,
			state.pending_control_discard_ids[0]))


# ── Helwen's optional ready (azeroth_126) ─────────────────────────────────────
# "You may choose not to ready Helwen during your ready step."
#
# The ready step's automatic actions do NOT use the chain (501.1a), so this is a
# direct call like the strike point, not a link — `can_submit` / `pass_priority`
# are hard-blocked while it is pending. TurnManager leaves such a card EXHAUSTED
# and queues it, so "stay exhausted" is the default and answering `true` is what
# readies it; the borrowed-control link she may be holding therefore survives the
# whole decision and only breaks if the controller actually readies her.
#
# Drained one card at a time — several copies each get their own question.
static func choose_stay_exhausted(state: GameState, do_ready: bool,
		db = null) -> Array[GameEvent]:
	if state.pending_ready_choice_player == "" \
			or state.pending_ready_choice_ids.is_empty():
		return []
	var events: Array[GameEvent] = []
	var player_id := state.pending_ready_choice_player
	var card_id: String = state.pending_ready_choice_ids.pop_front()
	if do_ready:
		# ready_card re-checks borrowed control, so a link conditioned on this
		# card staying exhausted ends right here and the ally goes home.
		events.append_array(GameLogic.ready_card(state, card_id))
	events.append(GameEvent.ready_choice_resolved(player_id, card_id, do_ready))
	if state.pending_ready_choice_ids.is_empty():
		state.pending_ready_choice_player = ""
	else:
		events.append(GameEvent.ready_choice_opened(
			player_id, state.pending_ready_choice_ids[0]))
	return events


# Nightbloom's resolution choice: put the chosen hand card into its controller's
# resource row FACE DOWN and EXHAUSTED. Direct call — no chain, no priority pass
# (`can_submit` / `pass_priority` are hard-blocked while it is pending).
#
# Rule 412.1c: a resource put into the row by an EFFECT is an additional
# resource and does not count toward the one-per-turn placement (412.1), so
# `resource_placed_this_turn` is deliberately untouched — the controller can
# still make their normal placement this turn, or already have made it.
static func choose_hand_resource(state: GameState, card_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_resource_place_player == "":
		return []
	var card := state.get_card(card_id)
	if not card or card.controller != state.pending_resource_place_player:
		return []
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand":
		return []
	var player := state.pending_resource_place_player
	var source := state.pending_resource_place_source
	state.pending_resource_place_player = ""
	state.pending_resource_place_source = ""
	var events: Array[GameEvent] = []
	# 412.1b: anything other than a quest or location can only be placed face
	# down, and the printed text says face down regardless — so no choice here.
	card.face_down = true
	events.append_array(GameLogic.move_card(state, card_id, player + "_resource_row"))
	card.is_exhausted = true
	events.append(GameEvent.make("resource_placed", {
		"card_id": card_id, "player": player, "face_up": false,
		"exhausted": true, "source": source,
	}))
	return events


# Seraph the Exalted's pool: ally CARDS in the player's own hand whose PRINTED
# cost is <= the number of resources they have. The ONE place the pool is
# defined, so the resolution that opens the choice, `choose_hand_play`'s
# re-check, the router's highlight list and the AI can't disagree.
#
# "Ally card" is CardDef.is_ally_card, so a Totem card counts (305.3a) and an
# Instant Ally does too. The cost measured is the PRINTED cost (`cost_base` for
# a hypothetical X-cost ally) — nothing is being PLAYED, so cost modifiers like
# Diplomacy's aura don't apply. "The number of resources you have" is the total
# resource count, exhausted or not (Ancestral Spirit's identical wording, see
# get_graveyard_search_candidates' max_cost_dynamic).
static func get_hand_play_candidates(state: GameState, player_id: String,
		db) -> Array[String]:
	var out: Array[String] = []
	if not db:
		return out
	var cap := state.get_total_resources(player_id)
	for card in state.cards_in_zone(player_id + "_hand"):
		var def := db.get_def(card.card_def_id) as CardDef
		if not def or not def.is_ally_card():
			continue
		var printed: int = def.cost_base if def.cost_x else def.cost
		if printed > cap:
			continue
		out.append(card.instance_id)
	return out


# Seraph the Exalted's resolution choice: put the chosen ally card from hand
# straight into play. Direct call — no chain, no priority pass (`can_submit` /
# `pass_priority` are hard-blocked while it is pending), and MANDATORY, so there
# is no decline counterpart.
#
# Nothing is PAID: the ally is put into play, not played, so there is no cost,
# no affordability check and no cost aura. It enters through the ordinary entry
# path, so summoning sickness, its own on_enter triggers, the uniqueness queue
# and the opposing-ally-enters watchers all apply as for any other entry.
static func choose_hand_play(state: GameState, card_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_hand_play_player == "":
		return []
	# Re-check the pool live rather than trusting the queued ids: the card must
	# still be an eligible ally card in that player's hand.
	if card_id not in get_hand_play_candidates(state,
			state.pending_hand_play_player, db):
		return []
	var player := state.pending_hand_play_player
	var source := state.pending_hand_play_source
	state.pending_hand_play_player = ""
	state.pending_hand_play_source = ""
	state.pending_hand_play_ids = []
	var events: Array[GameEvent] = []
	events.append(GameEvent.make("hand_play_resolved", {
		"card_id": card_id, "player": player, "source": source,
	}))
	events.append_array(_bring_ally_into_play(state, card_id, db))
	return events


# Player declined Nightbloom's optional placement ("You MAY put a card...").
static func decline_hand_resource(state: GameState,
		_db = null) -> Array[GameEvent]:
	if state.pending_resource_place_player == "":
		return []
	var player := state.pending_resource_place_player
	var source := state.pending_resource_place_source
	state.pending_resource_place_player = ""
	state.pending_resource_place_source = ""
	return [GameEvent.make("resource_place_declined",
		{"player": player, "source": source})]


static func choose_pet_sacrifice(state: GameState, card_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_pet_sacrifice_player == "":
		return []
	if card_id not in state.pending_pet_sacrifice_ids:
		return []
	var card := state.get_card(card_id)
	if not card or card.controller != state.pending_pet_sacrifice_player:
		return []
	return _resolve_choose_pet_sacrifice(state,
		PendingAction.make("choose_pet_sacrifice", state.pending_pet_sacrifice_player,
			{"card_id": card_id}),
		db)


static func _draw_one(state: GameState, player_id: String,
		db = null) -> Array[GameEvent]:
	# Decked rule (410.6b/102.1a) lives in the primitive — see GameLogic.draw_one,
	# which also holds Forbidden Knowledge's replacement (it needs `db`).
	return GameLogic.draw_one(state, player_id, db)


# Exhaust N ready resources for a player (generic cost payment without a card reference).
static func _pay_resources(state: GameState, player_id: String,
		cost: int, db = null) -> Array[GameEvent]:
	if cost <= 0:
		return []
	var events: Array[GameEvent] = []
	for res_card in _resource_pay_order(state, player_id, db):
		if cost <= 0:
			break
		if not res_card.is_exhausted:
			events.append_array(GameLogic.exhaust_card(state, res_card.instance_id))
			cost -= 1
	return events


# ── Activated-power extra costs ───────────────────────────────────────────────
#
# The EXTRACOST field is a `+`-joined list of tokens, each of which may carry its
# own `:`-separated argument ("put_damage_self:1"). Independent axes compose:
# WHAT the power costs beyond resources (sacrifice_ally, exhaust_hero, …) is one
# token, and whether the printed cost carries an [Activate] tap symbol is
# another (no_activate). Besh'iah is `sacrifice_ally+no_activate` — Gertha's
# cost with the tap symbol dropped. Always ask through these helpers rather than
# comparing the raw field, or a card with two tokens matches neither.

static func power_extra_costs(extra_cost: String) -> PackedStringArray:
	if extra_cost == "":
		return PackedStringArray()
	return extra_cost.split("+", false)


# Whether the power carries `token`, with or without a `:`-argument.
static func power_has_extra_cost(extra_cost: String, token: String) -> bool:
	for t in power_extra_costs(extra_cost):
		if t == token or t.begins_with(token + ":"):
			return true
	return false


# The `:`-argument of `token` ("put_damage_self:1" → 1), or `fallback`.
static func power_extra_cost_arg(extra_cost: String, token: String, fallback: int) -> int:
	for t in power_extra_costs(extra_cost):
		if t.begins_with(token + ":"):
			return int(t.split(":")[1])
	return fallback


# Whether an activated power's extra cost means the printed cost carries NO
# [Activate] tap symbol — the source neither exhausts nor cares about being
# exhausted (Acolyte Demia's put_damage_self, Hierophant Caydiem's no_activate,
# Kavai / Mana Agate's sacrifice_self). Note activate_put_damage_self (Kena
# Shadowbrand) is deliberately NOT in this set: it KEEPS the tap symbol.
static func _power_has_no_activate_symbol(extra_cost: String) -> bool:
	# NOTE activate_sacrifice_self (Staff of Dominance) is deliberately absent:
	# it is the same self-destroy cost but the printed cost KEEPS the [Activate]
	# tap symbol, so the source must be READY to use it and exhausts at
	# announcement — which, paired with enters_play_exhausted, is a full turn of
	# delay. Same split as activate_put_damage_self (Kena) vs put_damage_self.
	return power_has_extra_cost(extra_cost, "put_damage_self") \
		or power_has_extra_cost(extra_cost, "no_activate") \
		or power_has_extra_cost(extra_cost, "sacrifice_self")


# UI convenience, with no rules meaning: powers a player naturally uses SEVERAL
# times in one priority window, so the interface asks "how many?" once instead of
# making them click through N identical activations. Each count still becomes N
# separate announcements on the chain, each paying its own cost — the engine
# never sees a "repeat" concept.
#
# Soul Link is the case: 1 damage on an ally buys 1 point of shield, and the
# damage heading for your hero is rarely exactly 1.
# Ophelia Barrows is the graveyard flavour: 1 resource exiles one ally card and
# heals her 1, so "how much do I want to heal?" is the real question and the
# count is asked BEFORE the browser opens — it then takes exactly that many
# cards. Soul Link asks after the ally is picked, because there the ceiling
# depends on which ally pays. Both submit N separate announcements.
const REPEATABLE_COUNT_POWERS: Array = ["prevent_next_hero_damage",
	"rfg_graveyard_ally"]

static func power_repeats_by_count(def: CardDef) -> bool:
	if def == null:
		return false
	var ap := _ally_activated_power(def)
	return not ap.is_empty() and ap.get("effect", "") in REPEATABLE_COUNT_POWERS


# Whether the sacrifice_ally cost is picked SEPARATELY from the power's own
# target, i.e. the power needs a `sacrifice_id` param on top of `target_id`.
# Bizzik Sparkcog's sacrifice IS his only target (targets=friendly_ally), so it
# rides target_id; Gertha (targets=ally) and Besh'iah (targets=ability) each
# destroy something else with the effect, so the sacrifice is its own pick.
static func power_sacrifice_is_separate(ap: Dictionary) -> bool:
	return power_has_extra_cost(ap.get("extra_cost", ""), "sacrifice_ally") \
		and ap.get("targets", "") != "friendly_ally"


# Pay an activated power's exhaust-style costs (rule 412.2 — paid on chain entry,
# alongside the resource cost, NOT at resolution): the [Activate] tap symbol on
# the source, the once-per-turn mark, and the "exhaust your hero" extra cost.
# `_can_use_ally_power` has already verified all of these are payable.
# The remaining extra costs (put_damage_self, sacrifice_ally, sacrifice_self,
# rfg_allies) stay at resolution — see _resolve_use_ally_power, where a source
# killed in response no-ops the cost but still resolves the effect.
static func _pay_activate_costs(state: GameState, card_id: String,
		player_id: String, ap: Dictionary) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var extra_cost: String = ap.get("extra_cost", "")
	var card := state.get_card(card_id)
	if power_has_extra_cost(extra_cost, "once_per_turn"):
		if card:
			card.used_this_turn = true
	elif not _power_has_no_activate_symbol(extra_cost):
		events.append_array(GameLogic.exhaust_card(state, card_id))
	if power_has_extra_cost(extra_cost, "exhaust_hero"):
		var ps := state.players.get(player_id) as PlayerState
		var hero_id: String = ps.hero_instance_id if ps else ""
		if hero_id != "":
			events.append_array(GameLogic.exhaust_card(state, hero_id))
	return events


# Sacrifice-style extra costs, paid at ANNOUNCEMENT (rule 707.1e — "You must
# then pay costs in any order", inside the announcement sequence, BEFORE 707.1f
# adds the link to the chain). Called from submit_action right after
# _pay_activate_costs, which handles the exhaust-style costs.
#
# These used to be paid at RESOLUTION, which let an opponent see a source sitting
# in play with its own "destroy this" power already on the chain, and let them
# waste removal on a body that was already committed to dying. Both are now
# impossible: the source is in its owner's graveyard before anyone gets priority.
#
# Consequences of paying here, all of them intended:
#   • The announcement becomes NON-RETRACTABLE (`_cost_paid_irreversibly`, the
#     mark Sever the Cord already used) — a destroyed card can't be un-destroyed,
#     and 707.2's rewind is about failing to finish announcing, not about a
#     voluntary take-back.
#   • Per 707.3 the effect exists independently of its source, so the link still
#     resolves in full with the source in the graveyard. _resolve_use_ally_power
#     deliberately has no is_in_play guard on the source for exactly this reason.
#   • Mezzik Darkspark's X ("the ATK of the destroyed ally") is captured HERE, as
#     the ally dies, and rides the action as `_sac_atk` — the ally is gone by
#     resolution, so it cannot be read there.
#   • Destroying the source can fire its own on_destroyed trigger (Boneshanks)
#     during submission. That queues a choice which the priority gate drains, the
#     same as any other destruction.
static func _pay_sacrifice_costs(state: GameState, card_id: String,
		action: PendingAction, ap: Dictionary, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var extra_cost: String = ap.get("extra_cost", "")
	var paid := false

	if power_has_extra_cost(extra_cost, "put_damage_self") \
			or power_has_extra_cost(extra_cost, "activate_put_damage_self"):
		# Rule 405.3: put (not deal) damage on the source itself (Acolyte Demia;
		# Kena Shadowbrand). Can be exactly fatal — check destruction after paying.
		var put_amount := power_extra_cost_arg(extra_cost, "put_damage_self",
			power_extra_cost_arg(extra_cost, "activate_put_damage_self", 1))
		events.append_array(GameLogic.put_damage(state, card_id, put_amount, db))
		events.append_array(_check_destroyed_trigger(state, card_id, card_id, db))
		paid = true
	elif power_has_extra_cost(extra_cost, "rfg_allies"):
		# Augustus Corpsemonger: remove N ally cards in your graveyard from the
		# game (rule 415.7a — owner's RFG zone). The specific cards are auto-
		# chosen in graveyard order (see data/rules_deviations.md).
		var rfg_n := power_extra_cost_arg(extra_cost, "rfg_allies", 0)
		var taken := 0
		for gy_card in state.cards_in_zone(action.source_player + "_graveyard"):
			if taken >= rfg_n:
				break
			if is_ally_card_def(db.get_def(gy_card.card_def_id) as CardDef if db else null):
				events.append_array(GameLogic.move_card(
					state, gy_card.instance_id, gy_card.owner + "_rfg"))
				events.append(GameEvent.make("card_removed_from_game",
					{"card": gy_card.instance_id}))
				taken += 1
		paid = true
	elif power_has_extra_cost(extra_cost, "put_damage_ally"):
		# Soul Link: put N damage on a CHOSEN ally in your party (405.3 — put,
		# not dealt: unpreventable, invisible to damage watchers, and permitted
		# to be exactly fatal).
		var pda_id: String = action.params.get("target_id", "")
		var pda_amount := power_extra_cost_arg(extra_cost, "put_damage_ally", 1)
		if _is_ally(state, pda_id):
			events.append_array(GameLogic.put_damage(state, pda_id, pda_amount, db))
			events.append_array(_check_destroyed_trigger(state, pda_id, card_id, db))
		paid = true
	elif power_has_extra_cost(extra_cost, "sacrifice_ally"):
		# Destroy a chosen ally in your party as a cost. Bizzik Sparkcog's
		# sacrifice IS its only target, so it rides target_id (may be Bizzik
		# himself); Gertha, The Old Crone and Besh'iah name it separately in
		# sacrifice_id because their target_id is what the EFFECT destroys.
		#
		# Naming the sacrifice as the effect's target too is a legal announcement
		# (707.1d picks targets before 707.1e pays costs) and simply fizzles at
		# resolution — the same ruling Sever the Cord carries.
		var sac_id: String = action.params.get("sacrifice_id",
			action.params.get("target_id", ""))
		if _is_ally(state, sac_id):
			# Mezzik Darkspark: "X is the ATK of the destroyed ally." Read LIVE
			# off the sacrifice the instant before it dies and stashed on the
			# action, since resolution can no longer see it.
			action.params["_sac_atk"] = state.get_atk(sac_id, db)
			events.append_array(_destroy_card_trigger(state, sac_id, card_id, db))
		paid = true
	elif power_has_extra_cost(extra_cost, "sacrifice_self") \
			or power_has_extra_cost(extra_cost, "activate_sacrifice_self"):
		# Kavai the Wanderer / Confessor Mildred / Moira Darkheart / Mana Agate /
		# Staff of Dominance: destroy the source itself as a cost. The source may
		# be an ally or an ongoing ability / equipment in the hero row.
		# _pay_activate_costs has already exhausted it where the printed cost
		# carries the [Activate] symbol (activate_sacrifice_self), which is the
		# right order: it must be READY to tap, and is then destroyed.
		if state.is_in_play(card_id):
			events.append_array(_destroy_card_trigger(state, card_id, card_id, db))
		paid = true

	if paid:
		# A destroyed permanent, exiled graveyard cards and put damage are all
		# irreversible, so the announcement can no longer be taken back.
		action.params["_cost_paid_irreversibly"] = true
	return events


# Undo _pay_activate_costs when the power is retracted off the chain. Safe to
# ready unconditionally: submission validated that the source (and the hero, for
# exhaust_hero) were READY, so those exhausts were ours to undo.
static func _refund_activate_costs(state: GameState, card_id: String,
		player_id: String, ap: Dictionary) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	var extra_cost: String = ap.get("extra_cost", "")
	var card := state.get_card(card_id)
	if power_has_extra_cost(extra_cost, "once_per_turn"):
		if card:
			card.used_this_turn = false
	elif not _power_has_no_activate_symbol(extra_cost):
		events.append_array(GameLogic.ready_card(state, card_id))
	if power_has_extra_cost(extra_cost, "exhaust_hero"):
		var ps := state.players.get(player_id) as PlayerState
		var hero_id: String = ps.hero_instance_id if ps else ""
		if hero_id != "":
			events.append_array(GameLogic.ready_card(state, hero_id))
	return events


# ── Retract ────────────────────────────────────────────────────────────────────

# Cancel the last chain entry — only legal while the proposer still has priority
# and has not yet passed (consecutive_passes == 0).  Returns [] if not retractable.
static func can_retract(state: GameState, player_id: String) -> bool:
	if state.pending_actions.is_empty():
		return false
	if state.priority_player != player_id:
		return false
	if state.consecutive_passes != 0:
		return false
	var top: PendingAction = state.pending_actions.back()
	if top.source_player != player_id:
		return false
	# A triggered effect is put on the chain by the GAME (708.1), not announced by
	# its controller — there is nothing to take back, and letting the turn player
	# "retract" their own Morik or Searing Totem link would delete the trigger.
	if top.action_type in ["resolve_turn_start_trigger", "resolve_turn_end_trigger",
			"resolve_combat_trigger", "resolve_play_trigger"]:
		return false
	# An additional cost paid in destroyed permanents (Sever the Cord's
	# sacrifice) can't be refunded, so the announcement can't be taken back.
	return not top.params.get("_cost_paid_irreversibly", false)


static func retract_last(state: GameState, player_id: String,
		db = null) -> Array[GameEvent]:
	if not can_retract(state, player_id):
		return []

	var top: PendingAction = state.pending_actions.pop_back()
	var events: Array[GameEvent] = []

	# Move card back from chain zone to player's hand. ONLY for actions that put a
	# card on the chain from hand — use_ally_power also carries a "card_id" param,
	# but that's the in-play SOURCE of the power (an ally or equipment), which must
	# stay on the board.
	var card_id: String = top.params.get("card_id", "") \
		if top.action_type in ["play_ally", "play_instant", "play_ability",
			"play_equipment", "place_resource"] else ""
	if card_id != "":
		# A retracted resource placement is face-up in hand again (its owner may
		# now play it normally) — undo the face-down set on chain entry.
		if top.action_type == "place_resource":
			var back_card := state.get_card(card_id)
			if back_card:
				back_card.face_down = false
		events.append_array(GameLogic.move_card(state, card_id,
				str(top.params.get("_from_zone", player_id + "_hand"))))

	# Refund resources exhausted at submission time (rule 412.2 costs are paid on
	# chain entry, so retraction must undo them — mirrors _pay_cost exactly).
	if top.action_type == "use_ally_power" and db:
		var ap_card_id2: String = top.params.get("card_id", "")
		if ap_card_id2 != "":
			var ap_card2 := state.get_card(ap_card_id2)
			var ap_def2  := action_power_def(state, top.params, db) if ap_card2 else null
			var ap_data2 := _ally_activated_power(ap_def2) if ap_def2 else {}
			var ap_cost2 := power_resource_cost(ap_data2,
				int(top.params.get("x_value", 0)))
			for res_card in _resource_refund_order(state, player_id, db):
				if ap_cost2 <= 0:
					break
				if res_card.is_exhausted:
					events.append_array(GameLogic.ready_card(state, res_card.instance_id))
					ap_cost2 -= 1
			# Also undo the exhaust-style costs paid on chain entry.
			events.append_array(_refund_activate_costs(state, ap_card_id2,
				player_id, ap_data2))
	# Nature's Swiftness' one-shot discount was consumed on chain entry — put it
	# back BEFORE the refund below recomputes the cost, so we refund exactly the
	# resources that were exhausted (the discounted cost), not the printed one.
	var ncd_back: int = int(top.params.get("_next_card_cost_mod", 0))
	if ncd_back != 0:
		var ncd_ps2 := state.players.get(player_id) as PlayerState
		if ncd_ps2:
			ncd_ps2.next_card_cost_mod = ncd_back
			ncd_ps2.next_card_cost_mod_type = String(
				top.params.get("_next_card_cost_mod_type", ""))
	# Shield Bash: the Shield was exhausted INSTEAD of paying resources, so
	# readying it back is the whole refund — the resource loop below must not
	# also run, or retraction would hand back resources that were never spent.
	var alt_back: String = top.params.get("alt_cost_id", "")
	if alt_back != "" and state.is_in_play(alt_back):
		events.append_array(GameLogic.ready_card(state, alt_back))
	elif top.action_type in ["play_ally", "play_instant", "play_ability"] and db and card_id != "":
		var cost: int = state.get_play_cost(card_id, db, int(top.params.get("x_value", 0)))
		for res_card in _resource_refund_order(state, player_id, db):
			if cost <= 0:
				break
			if res_card.is_exhausted:
				events.append_array(GameLogic.ready_card(state, res_card.instance_id))
				cost -= 1

	# Quest completion: undo the resource cost and the "exhaust N allies" extra
	# cost (The Love Potion), both paid on chain entry.
	if top.action_type == "use_quest" and db:
		var q_card2 := state.get_card(top.params.get("quest_id", ""))
		var q_def2  := db.get_def(q_card2.card_def_id) as CardDef if q_card2 else null
		if q_def2:
			# Lazy Peons' self-exhaust cost, paid on chain entry. Readied BEFORE
			# the resource refund below so the refund loop (which walks the pay
			# order in reverse, i.e. such a quest first) can't spend its one
			# ready-back on the quest and leave a genuinely-paid resource down.
			if quest_cost_exhausts_self(q_def2):
				events.append_array(GameLogic.ready_card(state,
					top.params.get("quest_id", "")))
			var q_cost: int = max(q_def2.cost, 0)
			for res_card in _resource_refund_order(state, player_id, db):
				if q_cost <= 0:
					break
				if res_card.is_exhausted:
					events.append_array(GameLogic.ready_card(state, res_card.instance_id))
					q_cost -= 1
			if get_quest_ally_exhaust_requirement(q_def2) > 0:
				for aid in top.params.get("ally_ids", []):
					events.append_array(GameLogic.ready_card(state, str(aid)))

	# Rule 600.3: the attack tax (Winter's Grasp) was paid on chain entry too.
	var atk_tax_back := int(top.params.get("_attack_tax", 0))
	if atk_tax_back > 0:
		for res_card in _resource_refund_order(state, player_id, db):
			if atk_tax_back <= 0:
				break
			if res_card.is_exhausted:
				events.append_array(GameLogic.ready_card(state, res_card.instance_id))
				atk_tax_back -= 1

	# Undo resource_placed_this_turn flag if a place_resource was retracted.
	if top.action_type == "place_resource":
		var ps := state.players.get(player_id) as PlayerState
		if ps:
			ps.resource_placed_this_turn = false

	events.append(GameEvent.make("action_retracted", {
		"action_type": top.action_type,
		"player":      player_id,
		# Which card came back, where the action had one (StatTracker undoes the
		# resource count off this; "" for the card-less action types).
		"card_id":     card_id,
	}))
	return events


# ── Hero power ─────────────────────────────────────────────────────────────────

static func _can_activate_power(state: GameState, action: PendingAction,
		db = null) -> bool:
	# Hero powers are instants by default (rule 701.3) — usable any time player has
	# priority, INCLUDING in response to something already on the chain (so a player
	# can react to e.g. Ta'zo's damage power). Powers with "require_turn_player"
	# ("Use only on your turn", 701.1) additionally require the turn player — and
	# nothing else; they stay instant-speed. See requires_turn_player.
	if state.priority_player != action.source_player:
		return false
	var ps := state.players.get(action.source_player) as PlayerState
	if not ps or ps.has_used_hero_power:
		return false
	# Hero must be alive (in hero_row).
	var hero_id: String = action.params.get("hero_id", "")
	var hero := state.get_card(hero_id)
	if not hero or not state.is_in_play(hero_id):
		return false
	if not db:
		return true
	var def := db.get_def(hero.card_def_id) as CardDef
	if not def or def.card_type != "Hero":
		return false
	# "Use only on your turn" (rule 701.1): turn player ONLY — the power stays
	# instant-speed. See requires_turn_player.
	if requires_turn_player(def):
		if state.turn_player != action.source_player:
			return false
	# "Use only while he's in bear form" (Thangal). Not a turn or speed
	# restriction — the power stays instant-speed, it simply requires the form
	# to be up. Re-checked at resolution, so breaking the form in the response
	# window fizzles the power with the cost already paid.
	var need_form := requires_form_state(def)
	if need_form != "" and not hero_is_in_form(state, action.source_player, need_form, db):
		return false
	# Must be able to afford the cost.
	var cost: int = max(def.cost, 0)
	if cost > state.get_available_resources(action.source_player):
		return false
	# If this power targets something, the target must be valid.
	var target_id: String = action.params.get("target_id", "")
	var is_gy_power := _power_effect_is(def, "graveyard_to_hand")
	if target_id != "" and not is_gy_power:
		if not _is_legal_target(state, target_id, db, false, action.source_player):
			return false
	if is_gy_power:
		var gy_req := get_graveyard_search_requirement(def)
		if gy_req.is_empty():
			return false
		var gy_candidates := get_graveyard_search_candidates(state, action.source_player, gy_req, db)
		if gy_candidates.size() < int(gy_req.get("min_count", 1)):
			return false
		if target_id != "" and target_id not in gy_candidates:
			return false
	if _power_effect_is(def, "deal_damage_and_heal"):
		# target_id = damage target, heal_target_id = heal target; both must be in play and different.
		if target_id != "":
			var heal_target_id: String = action.params.get("heal_target_id", "")
			# Heals are targeted too ("target hero or ally") — Untargetable blocks them.
			if not _is_legal_target(state, heal_target_id, db, false, action.source_player):
				return false
			if heal_target_id == target_id:
				return false
	# prevent_next_damage_target (Graccus): "target hero or ally" — an in-play
	# ability, an attachment and equipment are never legal. A hero is always in
	# play, so the no-target highlight probe never darks the power.
	if _power_effect_is(def, "prevent_next_damage_target"):
		if target_id != "" and not _is_hero_or_ally(state, target_id, db):
			return false
	# destroy_exhausted_ally: target must be an exhausted ally (not a hero).
	if _power_effect_is(def, "destroy_exhausted_ally"):
		if target_id == "":
			# Pre-targeting probe: pass if any exhausted enemy ally exists.
			var opp3 := "p2" if action.source_player == "p1" else "p1"
			var has_exhausted_ally := false
			for tc: CardInstance in state.cards_in_play(opp3):
				var tz := state.zones.get(tc.zone_id) as Zone
				if tz and tz.zone_type == "ally_row" and tc.is_exhausted:
					has_exhausted_ally = true
					break
			if not has_exhausted_ally:
				return false
		else:
			var t_card := state.get_card(target_id)
			if not t_card or not t_card.is_exhausted:
				return false
			var t_zone := state.zones.get(t_card.zone_id) as Zone
			if not t_zone or t_zone.zone_type != "ally_row":
				return false
	# deal_7_minus_hand_to_hero: target must be a hero (in hero_row).
	if _power_effect_is(def, "deal_7_minus_hand_to_hero"):
		if target_id == "":
			# Pre-targeting probe: pass if there's at least one enemy hero alive.
			var opp2 := "p2" if action.source_player == "p1" else "p1"
			var ps2 := state.players.get(opp2) as PlayerState
			if not ps2 or ps2.hero_instance_id == "" or not state.is_in_play(ps2.hero_instance_id):
				return false
		else:
			var t_card2 := state.get_card(target_id)
			if not t_card2:
				return false
			var t_zone2 := state.zones.get(t_card2.zone_id) as Zone
			if not t_zone2 or t_zone2.zone_type != "hero_row":
				return false
	# deal_x_damage_to_ally: target must be an ally, x_value >= 1, hero must survive the self-damage.
	if _power_effect_is(def, "deal_x_damage_to_ally"):
		if target_id == "":
			# Pre-targeting probe (context menu): check hero can survive x=1 and a valid target exists.
			if state.get_current_hp(hero_id, db) <= 1:
				return false
			var opp := "p2" if action.source_player == "p1" else "p1"
			var has_target := false
			for tc: CardInstance in state.cards_in_play(opp):
				var tz := state.zones.get(tc.zone_id) as Zone
				if tz and tz.zone_type == "ally_row":
					has_target = true
					break
			if not has_target:
				return false
		else:
			var t_card := state.get_card(target_id)
			if not t_card:
				return false
			var t_zone := state.zones.get(t_card.zone_id) as Zone
			if not t_zone or t_zone.zone_type != "ally_row":
				return false
			var x_value: int = action.params.get("x_value", 0)
			if x_value < 1:
				return false
			if x_value >= state.get_current_hp(hero_id, db):
				return false
	if _power_effect_is(def, "heal_x_from_target"):
		if target_id == "":
			# Pre-targeting probe: need at least 1 resource and a valid target in play.
			if state.get_available_resources(action.source_player) < 1:
				return false
		else:
			if not state.is_in_play(target_id):
				return false
			var x_value: int = action.params.get("x_value", 0)
			if x_value < 1:
				return false
			if x_value > state.get_available_resources(action.source_player):
				return false
	if _power_effect_is(def, "radak_pet_sacrifice"):
		var pet_id: String = action.params.get("pet_id", "")
		if pet_id == "" and target_id == "":
			# Pre-targeting probe: need at least one Pet whose cost we can afford.
			var affordable_pet := false
			var avail := state.get_available_resources(action.source_player)
			for c in state.cards_in_zone(action.source_player + "_ally_row"):
				var d := db.get_def(c.card_def_id) as CardDef
				if d and d.card_subtype == "Pet" and d.cost >= 1 and d.cost <= avail:
					affordable_pet = true
					break
			if not affordable_pet:
				return false
		elif pet_id != "" and target_id == "":
			# Phase 1→2 probe: pet must be owned, in play, and its cost must be affordable.
			if not state.is_in_play(pet_id):
				return false
			var pet_card := state.get_card(pet_id)
			if not pet_card or pet_card.controller != action.source_player:
				return false
			var pet_def := db.get_def(pet_card.card_def_id) as CardDef
			if not pet_def or pet_def.card_subtype != "Pet":
				return false
			if pet_def.cost < 1 or pet_def.cost > state.get_available_resources(action.source_player):
				return false
		else:
			# Full action: validate pet, resource cost, and damage target.
			if not state.is_in_play(pet_id) or not state.is_in_play(target_id):
				return false
			var pet_card2 := state.get_card(pet_id)
			if not pet_card2 or pet_card2.controller != action.source_player:
				return false
			var pet_def2 := db.get_def(pet_card2.card_def_id) as CardDef
			if not pet_def2 or pet_def2.card_subtype != "Pet":
				return false
			var x_value: int = action.params.get("x_value", 0)
			if x_value < 1 or x_value != pet_def2.cost:
				return false
			if x_value > state.get_available_resources(action.source_player):
				return false
	return true


static func _power_effect_is(def: CardDef, effect_key: String) -> bool:
	for entry in def.effects.split("|"):
		if entry.strip_edges().split(":")[0].strip_edges() == effect_key:
			return true
	return false


static func _resolve_activate_power(state: GameState, action: PendingAction,
		db = null) -> Array[GameEvent]:
	var hero_id:   String = action.params.get("hero_id",   "")
	var target_id: String = action.params.get("target_id", "")
	var hero := state.get_card(hero_id)
	if not hero or not db:
		return []
	var def := db.get_def(hero.card_def_id) as CardDef
	if not def:
		return []

	var events: Array[GameEvent] = []
	# "Use only while he's in bear form" is re-checked here (709.2a): the form
	# may have broken in the response window. The power then does nothing and
	# the cost stays paid — the flip is not undone.
	var res_form := requires_form_state(def)
	if res_form != "" and not hero_is_in_form(state, action.source_player, res_form, db):
		return [GameEvent.make("action_fizzled", {
			"action_type": action.action_type,
			"reason":      "form_state_lost",
		})]
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts.is_empty() or parts[0] == "":
			continue
		match parts[0].strip_edges():
			"ready_hero":
				# Thangal: "Ready Thangal." No target and no choice — the source
				# hero readies itself. A no-op if it is already ready.
				events.append_array(GameLogic.ready_card(state, hero_id))
			"hero_grant_keyword":
				# Warrax: "Warrax has protector this turn." Non-targeted and
				# choiceless — the SOURCE hero grants itself the keyword — so
				# nothing is announced, 706 is irrelevant, and it can never
				# fizzle (a hero is always in play).
				#
				# Same Buff shape as grant_keyword_target (stat "grant_<kw>",
				# duration turns:1), so _has_keyword reads it with no new code:
				# that read is deliberately not ally-gated, and
				# get_legal_protectors asks it of every card in the hero row,
				# the hero instance included. The end-of-turn sweep therefore
				# gives "this turn" for free — correct even when flipped on the
				# opponent's turn, which is the whole point of the card.
				var hk_kw := parts[1].strip_edges() if parts.size() > 1 else ""
				var hk_hero := state.get_card(hero_id)
				if hk_kw != "" and hk_hero:
					hk_hero.active_buffs.append(Buff.make(
						"hero_grant_" + hk_kw, hero_id,
						"grant_" + hk_kw, 1, "turns", 1))
					events.append(GameEvent.keyword_granted(hero_id, hk_kw, hero_id))
			"hero_prevent_combat_damage_if_stealthed":
				# Kayleitha: "While Kayleitha is stealthed, prevent all combat
				# damage that would be dealt to her this turn." Non-targeted and
				# choiceless — she names herself — so nothing is announced, 706 is
				# irrelevant, and it can never fizzle (a hero is always in play).
				#
				# Katsin Bloodoath's instance-scoped shield Buff (turns:1, so the
				# end-of-turn sweep gives "this turn" for free and it times
				# correctly when flipped on the OPPONENT's turn — the only turn it
				# usually matters), narrowed to what she is DEALT (she still
				# retaliates in full) and gated on stealth.
				#
				# The stealth condition is deliberately NOT checked here: "while"
				# is a live condition on each packet, not a use restriction, so
				# the grant lands whatever her state is now and GameLogic.prevent
				# branch (a3a) asks the question as each packet is dealt. Flipping
				# un-stealthed is therefore legal and simply does nothing until
				# stealth arrives — 707.1 never asks whether an effect will
				# accomplish anything.
				var ks_hero := state.get_card(hero_id)
				if ks_hero:
					ks_hero.active_buffs.append(Buff.make(
						"prevent_combat_damage_if_stealthed", hero_id,
						"prevent_combat_damage_if_stealthed", 1, "turns", 1))
					events.append(GameEvent.make("damage_shield_granted", {
						"target": hero_id, "source": hero_id,
						"kind": "combat_if_stealthed",
					}))
			"deal_damage_to_target":
				# Format: deal_damage_to_target:AMOUNT:DMG_TYPE
				# Rule 706 re-check: fizzle if the target left play or became Untargetable.
				if not _is_legal_target(state, target_id, db, false, action.source_player):
					continue
				var amount := int(parts[1]) if parts.size() > 1 else 0
				events.append_array(defer_packets(state, db, [{
					"source": hero_id, "target": target_id, "amount": amount,
					"dmg_type": parts[2].to_lower().strip_edges() if parts.size() > 2 else "",
				}]))
			"deal_7_minus_hand_to_hero":
				# Format: deal_7_minus_hand_to_hero:DMG_TYPE
				# Damage = max(7 - hand size of target hero's controller, 0).
				if _is_legal_target(state, target_id, db, false, action.source_player):
					var t_card := state.get_card(target_id)
					var hand_size := state.cards_in_zone(t_card.controller + "_hand").size()
					var amount2: int = max(7 - hand_size, 0)
					if amount2 > 0:
						events.append_array(defer_packets(state, db, [{
							"source": hero_id, "target": target_id, "amount": amount2,
							# The printed type must travel with the packet — it is
							# what Shadowform / World in Flames key off.
							"dmg_type": parts[1].to_lower().strip_edges() if parts.size() > 1 else "",
						}]))
			"deal_x_damage_to_ally":
				# Format: deal_x_damage_to_ally:DMG_TYPE
				# x_value is chosen by the player; paid as self-damage before the
				# effect resolves. Both packets are DEALT (not put), so both go
				# through the prevention pipeline — the self-damage on the own
				# hero is preventable with own DEF armor (717.2c).
				var x_value: int = action.params.get("x_value", 0)
				if x_value >= 1 and _is_legal_target(state, target_id, db, false, action.source_player):
					# Only the OUTGOING packet carries the printed damage type:
					# the self-damage is the power's cost ("put X damage on her"),
					# not shadow damage the hero deals, so Shadowform must not
					# inflate what Dizdemona pays.
					events.append_array(defer_packets(state, db, [
						{"source": hero_id, "target": hero_id, "amount": x_value},
						{"source": hero_id, "target": target_id, "amount": x_value,
							"dmg_type": parts[1].to_lower().strip_edges() if parts.size() > 1 else ""},
					]))
			"target_cant_attack":
				# Litori Frostburn: "Target hero or ally can't attack this turn."
				# Rule 706 re-check: fizzle if the target left play or became Untargetable.
				# Does NOT remove an existing attacker from combat (602.4) — its bite
				# is via the 601.3 legality recheck when played in response to a
				# combat proposal still on the chain.
				if _is_legal_target(state, target_id, db, false, action.source_player):
					var ca_card := state.get_card(target_id)
					ca_card.active_buffs.append(Buff.make(
						"cant_attack_this_turn", hero_id, "cannot_attack", 1, "turns", 1))
					events.append(GameEvent.cant_attack_applied(target_id, hero_id))
			"prevent_next_damage_target":
				# Graccus: "(3), Flip Graccus -> Prevent the next 3 damage that
				# would be dealt to target hero or ally this turn." Soul Link's
				# COUNTED shield (a `prevent_damage_amount` Buff spent point by
				# point in GameLogic.prevent, before the armor pool) with the
				# recipient turned into a real TARGET: Soul Link names your own
				# hero and so can never fizzle, while this one announces a
				# character and is re-checked at resolution (706 / 4217 — a
				# target that left play or became Untargetable fizzles the
				# shield, and the flip is still spent).
				# Duration `turns`:1, so the end-of-turn sweep gives "this turn"
				# for free and it times correctly when flipped on the OPPONENT's
				# turn, which is the only turn it usually matters; leaving play
				# clears it. Either party's characters are legal ("target hero or
				# ally"), so a human may shield the opponent's board. The shield
				# is bypassed WITHOUT being consumed by unpreventable damage
				# (717 short-circuits before every shield), and a destroy effect
				# ignores it — it prevents damage only.
				if _is_legal_target(state, target_id, db, false, action.source_player) \
						and _is_hero_or_ally(state, target_id, db):
					var pn_amount := int(parts[1]) if parts.size() > 1 else 1
					var pn_card := state.get_card(target_id)
					pn_card.active_buffs.append(Buff.make(
						"prevent_next_damage", hero_id,
						"prevent_damage_amount", pn_amount, "turns", 1))
					events.append(GameEvent.make("damage_shield_granted", {
						"target": target_id, "source": hero_id,
						"kind": "counted", "amount": pn_amount,
					}))
			"heal_x_from_target":
				# X resources are already paid at submission. Heal X from target.
				var x_value: int = action.params.get("x_value", 0)
				if x_value >= 1 and _is_legal_target(state, target_id, db, false, action.source_player):
					events.append_array(GameLogic.heal(state, target_id, x_value, db,
						heal_source_id(def, state, hero_id, action.source_player)))
			"graveyard_to_hand":
				# Format: graveyard_to_hand:TYPE:MIN:MAX:OWNER[:MAX_COST] (hero-power use).
				# Re-check the target is still in a graveyard at resolution.
				if target_id != "":
					var gy_card := state.get_card(target_id)
					if gy_card:
						var gy_zone := state.zones.get(gy_card.zone_id) as Zone
						if gy_zone and gy_zone.zone_type == "graveyard":
							events.append_array(GameLogic.move_card(state, target_id, action.source_player + "_hand"))
							events.append(GameEvent.card_returned_from_graveyard(target_id, action.source_player))
			"radak_pet_sacrifice":
				# Pet already destroyed at submission. Deal x_value shadow damage to target.
				var x_value: int = action.params.get("x_value", 0)
				if x_value >= 1 and _is_legal_target(state, target_id, db, false, action.source_player):
					events.append_array(defer_packets(state, db, [{
						"source": hero_id, "target": target_id, "amount": x_value,
						"dmg_type": parts[1].to_lower().strip_edges() if parts.size() > 1 else "",
					}]))
			"melee_strike_discount":
				# Gorebelly: "You pay (3) less the next time you strike with a
				# Melee weapon this turn." Consumed by the next melee strike;
				# cleared at the start of every turn.
				var disc_amount := int(parts[1]) if parts.size() > 1 else 0
				var disc_ps := state.players.get(action.source_player) as PlayerState
				if disc_ps and disc_amount > 0:
					disc_ps.melee_strike_discount += disc_amount
					events.append(GameEvent.strike_discount_gained(
						action.source_player, disc_amount))
			"ranged_weapon_atk_bonus":
				# Elendril: "Your Ranged weapons have +3 ATK this turn." Player-
				# tracked (PlayerState.ranged_weapon_atk_bonus), applied in
				# GameState.get_atk; cleared at the start of every turn.
				var rw_amount := int(parts[1]) if parts.size() > 1 else 0
				var rw_ps := state.players.get(action.source_player) as PlayerState
				if rw_ps and rw_amount != 0:
					rw_ps.ranged_weapon_atk_bonus += rw_amount
					events.append(GameEvent.ranged_weapon_bonus_gained(
						action.source_player, rw_amount))
			"shuffle_hand_draw":
				events.append_array(
					GameLogic.shuffle_hand_into_deck_and_draw(state, action.source_player, db))
			"destroy_exhausted_ally":
				if _is_legal_target(state, target_id, db, false, action.source_player):
					events.append_array(_destroy_card_trigger(state, target_id, hero_id, db))
			"deal_damage_and_heal":
				# Format: deal_damage_and_heal:DMG_AMOUNT:DMG_TYPE:HEAL_AMOUNT
				# The heal is unconditional (not per-damage), so it lands
				# inline; the damage packet goes through the prevention pipeline.
				var dmg_amount  := int(parts[1]) if parts.size() > 1 else 0
				var heal_amount := int(parts[3]) if parts.size() > 3 else 0
				var heal_target_id: String = action.params.get("heal_target_id", "")
				if _is_legal_target(state, heal_target_id, db, false, action.source_player):
					events.append_array(GameLogic.heal(state, heal_target_id, heal_amount, db, hero_id))
				if _is_legal_target(state, target_id, db, false, action.source_player):
					events.append_array(defer_packets(state, db, [{
						"source": hero_id, "target": target_id, "amount": dmg_amount,
						"dmg_type": parts[2].to_lower().strip_edges() if parts.size() > 2 else "",
					}]))
	return events


# ── Enters-play targeted effect ────────────────────────────────────────────────

static func _can_choose_enter_play_target(state: GameState, action: PendingAction,
		db = null) -> bool:
	if state.pending_enter_play_effect.is_empty():
		return false
	var source_id: String = action.params.get("source_card_id", "")
	if source_id != state.pending_enter_play_effect.get("card_id", ""):
		return false
	var source_card := state.get_card(source_id)
	if not source_card or source_card.controller != action.source_player:
		return false
	# Only one choose_enter_play_target can be on the chain at a time.
	for a in state.pending_actions:
		if (a as PendingAction).action_type == "choose_enter_play_target":
			return false
	var target_id: String = action.params.get("target_id", "")
	# Dark Cleric Jocasta targets a card in a GRAVEYARD, not in play, so the
	# in-play gate below would reject every legal target. Its own pool is the
	# whole check.
	if String(state.pending_enter_play_effect.get("effect", "")) == "graveyard_to_hand_ally":
		return target_id in get_enter_play_graveyard_targets(
			state, db, source_card.controller)
	if not _is_legal_target(state, target_id, db, false, action.source_player):
		return false
	# Taz'dingo: "deals N damage to target hero or ally" — a CHARACTER target.
	# _is_legal_target alone only asks "is it in play", which let the click land
	# on an in-play ability (an attachment such as Shadow Word: Pain, an ongoing
	# ability, a totem's host row card) or equipment — none of which can be dealt
	# damage.
	if String(state.pending_enter_play_effect.get("effect", "")).begins_with("deal_damage_to_target") \
			and not _is_hero_or_ally(state, target_id, db):
		return false
	# Waz'luk: "deals N damage to target HERO" — the character pool narrowed to
	# heroes (either party's). An ally, an ability or an equipment is never legal.
	if String(state.pending_enter_play_effect.get("effect", "")).begins_with("deal_damage_to_hero") \
			and not _is_hero(state, target_id):
		return false
	# Ra'chee: "heals N damage from target hero or ally" — a CHARACTER target,
	# same pool as Taz'dingo's burn (either party's). An in-play ability or
	# equipment can't be healed.
	if String(state.pending_enter_play_effect.get("effect", "")).begins_with("heal_target") \
			and not _is_hero_or_ally(state, target_id, db):
		return false
	# Effect-specific target restriction (Ghank): only an exhausted ally with
	# damage on it is a legal target.
	if String(state.pending_enter_play_effect.get("effect", "")) == "destroy_exhausted_damaged_ally" \
			and target_id not in get_enter_play_destroy_targets(state, db):
		return false
	if String(state.pending_enter_play_effect.get("effect", "")) == "destroy_armor" \
			and target_id not in get_enter_play_equipment_targets(state, db, false):
		return false
	if String(state.pending_enter_play_effect.get("effect", "")) == "destroy_armor_or_weapon" \
			and target_id not in get_enter_play_equipment_targets(state, db, true):
		return false
	if String(state.pending_enter_play_effect.get("effect", "")) == "destroy_ability" \
			and target_id not in get_enter_play_ability_targets(state, db):
		return false
	# Karkas Deathhowl / Bhenn Checks-the-Sky: any in-play ally, the source included.
	if String(state.pending_enter_play_effect.get("effect", "")) in \
			["return_to_hand_ally", "exhaust_ally"] \
			and target_id not in get_death_target_targets(state, db):
		return false
	# Broan Charges-the-Fight: any in-play ally with printed cost <= the cap.
	if String(state.pending_enter_play_effect.get("effect", "")) == "ready_ally_cost_max" \
			and target_id not in get_enter_play_ready_targets(state, db,
				int(state.pending_enter_play_effect.get("amount", 2))):
		return false
	# Nyn'jah: "target OPPOSING equipment" — the pool is controller-relative.
	if String(state.pending_enter_play_effect.get("effect", "")) == "steal_equipment" \
			and target_id not in get_enter_play_steal_targets(
				state, db, source_card.controller):
		return false
	return true


# Legal targets for Ghank's enter-play trigger: any in-play ally (either party)
# that is BOTH exhausted and has at least 1 damage on it, subject to the
# standard targeting restrictions (untargetable).
static func get_enter_play_destroy_targets(state: GameState, db) -> Array[String]:
	var result: Array[String] = []
	for pid in state.players:
		for ally in state.cards_in_zone(pid + "_ally_row"):
			if ally.is_exhausted and ally.damage_taken > 0 \
					and _is_legal_target(state, ally.instance_id, db):
				result.append(ally.instance_id)
	return result


# Legal targets for Hur Shieldsmasher / Zygore Bladebreaker's enter-play
# triggers: in-play equipment (either party), subject to the standard
# targeting restrictions (untargetable). include_weapons false → armor only
# (Hur); true → any equipment, armor or weapon (Zygore).
static func get_enter_play_equipment_targets(state: GameState, db,
		include_weapons: bool) -> Array[String]:
	var result: Array[String] = []
	for eq_id in get_destroy_kind_candidates(state, db, "equipment"):
		if not _is_legal_target(state, eq_id, db):
			continue
		if not include_weapons:
			var card := state.get_card(eq_id)
			var def := db.get_def(card.card_def_id) as CardDef if card else null
			if not _weapon_info(def).is_empty():
				continue
		result.append(eq_id)
	return result


# Legal targets for Nyn'jah's enter-play trigger: in-play equipment — armor,
# weapons and items alike (Zygore's pool) — controlled by an OPPONENT of
# `controller`, subject to the standard targeting restrictions (untargetable).
# "Ready target opposing equipment" does not require the equipment to BE
# exhausted: readying a ready card is simply a no-op and the control clause is
# what the card is played for, so a ready weapon is a legal target.
static func get_enter_play_steal_targets(state: GameState, db,
		controller: String) -> Array[String]:
	var result: Array[String] = []
	for eq_id in get_enter_play_equipment_targets(state, db, true):
		var card := state.get_card(eq_id)
		if card and card.controller != controller:
			result.append(eq_id)
	return result


# Legal targets for Sister Rot's enter-play trigger: in-play ability cards
# (either party) — Burn Away's pool (ongoing abilities in a hero row, totems in
# an ally row, attachments), subject to the standard targeting restrictions.
static func get_enter_play_ability_targets(state: GameState, db) -> Array[String]:
	var result: Array[String] = []
	for ab_id in get_destroy_kind_candidates(state, db, "ability"):
		if _is_legal_target(state, ab_id, db):
			result.append(ab_id)
	return result


# Legal targets for Dark Cleric Jocasta's enter-play trigger: ally CARDS in
# `controller`'s OWN graveyard (Call the Spirit's pool). Asked through
# get_graveyard_search_candidates, so a Totem card counts as an ally card per
# 305.3a. Unlike every other enter-play pool these targets are NOT in play, so
# _is_legal_target is deliberately not applied — Untargetable is a keyword on an
# in-play card, and a card in a graveyard has no such state.
static func get_enter_play_graveyard_targets(state: GameState, db,
		controller: String) -> Array[String]:
	return get_graveyard_search_candidates(
		state, controller, {"card_type": "Ally", "owner": "own"}, db)


# Decline an OPTIONAL pending enters-play effect ("you may ..." — Ghank).
# Direct call from the scene (Esc / AI decline) — mandatory effects (Taz'dingo)
# can't be declined and are left untouched.
static func decline_enter_play_effect(state: GameState) -> Array[GameEvent]:
	if state.pending_enter_play_effect.is_empty() \
			or not state.pending_enter_play_effect.get("optional", false):
		return []
	var card_id: String = state.pending_enter_play_effect.get("card_id", "")
	state.pending_enter_play_effect = {}
	return [GameEvent.make("enter_play_effect_declined", {"card_id": card_id})]


# A link that resolves into NOTHING must still say so. Every 706 / 709.2a
# re-check below fizzles by returning an empty array, and an empty array is
# indistinguishable to a caller from "nothing happened, don't bother re-drawing"
# — the playtest scene's drain loop breaks on exactly that, which parked priority
# on the player who owed the next pass with nothing left to re-drive it (a hard
# freeze: an enters-play ping whose target was sacrificed in response). So the
# fizzle is announced here, once, for every branch.
static func _resolve_choose_enter_play_target(state: GameState, action: PendingAction,
		db = null) -> Array[GameEvent]:
	var events := _resolve_choose_enter_play_target_inner(state, action, db)
	if events.is_empty():
		events.append(GameEvent.make("action_fizzled", {
			"action_type": action.action_type,
			"card_id":     action.params.get("source_card_id", ""),
			"target_id":   action.params.get("target_id", ""),
			"reason":      "enter_play_target_gone",
		}))
	return events


static func _resolve_choose_enter_play_target_inner(state: GameState,
		action: PendingAction, db = null) -> Array[GameEvent]:
	var source_id: String = action.params.get("source_card_id", "")
	var target_id: String = action.params.get("target_id", "")
	# The effect was captured onto the chain link at submission (submit_action),
	# where pending_enter_play_effect was cleared so the priority window is real.
	var effect_dict: Dictionary = action.params.get("_effect_dict", {})

	var events: Array[GameEvent] = []
	var effect_str: String = effect_dict.get("effect", "")
	var parts := effect_str.split(":")
	if parts.is_empty():
		return events
	match parts[0]:
		"deal_damage_to_target":
			# Rule 706 re-check: fizzle if the target left play or became
			# Untargetable — and it must still be a hero or ally.
			if not _is_legal_target(state, target_id, db, false, action.source_player) \
					or not _is_hero_or_ally(state, target_id, db):
				return events
			var amount := int(parts[1]) if parts.size() > 1 else 0
			events.append_array(defer_packets(state, db, [{
				"source": source_id, "target": target_id, "amount": amount,
			}]))
		"deal_damage_to_hero":
			# Waz'luk — 706 re-check: fizzle if the target left play or became
			# Untargetable, and it must still be a hero. The SOURCE is the ally,
			# not the controller's hero, so the packet is NOT tagged from_ability
			# (no Chromatic Cloak) and World in Flames doesn't see it either; it
			# goes through defer_packets, so armor prevention opens normally.
			if not _is_legal_target(state, target_id, db, false, action.source_player) \
					or not _is_hero(state, target_id):
				return events
			var hero_amount := int(parts[1]) if parts.size() > 1 else 0
			var hero_dmg_type := parts[2] if parts.size() > 2 else ""
			events.append_array(defer_packets(state, db, [{
				"source": source_id, "target": target_id, "amount": hero_amount,
				"dmg_type": hero_dmg_type,
			}]))
		"heal_target":
			# Ra'chee — 706 re-check: fizzle if the target left play or became
			# Untargetable, and it must still be a hero or ally. The heal lands
			# inline (GameLogic.heal no-ops and emits nothing on an undamaged
			# target); per 707.3 the SOURCE is not re-checked, so killing Ra'chee
			# in the response window does not stop it.
			if not _is_legal_target(state, target_id, db, false, action.source_player) \
					or not _is_hero_or_ally(state, target_id, db):
				return events
			var heal_amount := int(parts[1]) if parts.size() > 1 else 0
			# WHO heals is read off the SOURCE card's own recipe, not assumed
			# from the shape — Ra'chee says "HE heals" (heal_source:self) while a
			# future "your hero heals" enter-play trigger would not. See
			# heal_source_id.
			var oe_card := state.get_card(source_id)
			var oe_def := db.get_def(oe_card.card_def_id) as CardDef if oe_card and db else null
			var oe_src := source_id
			if oe_card:
				oe_src = heal_source_id(oe_def, state, source_id, oe_card.controller)
			events.append_array(GameLogic.heal(state, target_id, heal_amount, db, oe_src))
		"destroy_exhausted_damaged_ally":
			# Ghank — 706 re-check: fizzle unless the target is STILL an
			# exhausted, damaged, targetable ally at resolution.
			var tgt := state.get_card(target_id)
			if _is_legal_target(state, target_id, db, false, action.source_player) and _is_ally(state, target_id) \
					and tgt and tgt.is_exhausted and tgt.damage_taken > 0:
				events.append_array(_destroy_card_trigger(state, target_id, source_id, db))
		"destroy_armor":
			# Hur Shieldsmasher — 706 re-check: fizzle unless still legal armor.
			if target_id in get_enter_play_equipment_targets(state, db, false):
				events.append_array(_destroy_card_trigger(state, target_id, source_id, db))
		"destroy_armor_or_weapon":
			# Zygore Bladebreaker — 706 re-check: fizzle unless still legal equipment.
			if target_id in get_enter_play_equipment_targets(state, db, true):
				events.append_array(_destroy_card_trigger(state, target_id, source_id, db))
		"destroy_ability":
			# Sister Rot — 706 re-check: fizzle unless still a legal in-play ability.
			if target_id in get_enter_play_ability_targets(state, db):
				events.append_array(_destroy_card_trigger(state, target_id, source_id, db))
		"return_to_hand_ally":
			# Karkas Deathhowl — 706 re-check: fizzle unless the target is still a
			# legal in-play ally. move_card resets damage/exhaust/buffs (400.6a),
			# destroys its attachments (400.5) and fizzles a combat proposal it was
			# part of (601.3); a token ceases to exist instead of reaching a hand.
			if target_id in get_death_target_targets(state, db):
				var rth := state.get_card(target_id)
				events.append_array(GameLogic.move_card(
					state, target_id, rth.owner + "_hand"))
				events.append(GameEvent.card_returned_to_hand(target_id, source_id))
		"exhaust_ally":
			# Bhenn Checks-the-Sky — 706 re-check: fizzle unless the target is
			# still a legal in-play ally. exhaust_card no-ops on an already-
			# exhausted ally. Aimed at an attacking ally while its combat
			# proposal is still on the chain, this fizzles the proposal at the
			# 601.3 recheck — Exhaustion's interrupt on an Instant Ally body.
			if target_id in get_death_target_targets(state, db):
				events.append_array(GameLogic.exhaust_card(state, target_id))
		"ready_ally_cost_max":
			# Broan — 706 re-check: fizzle unless still a legal ally within the
			# printed-cost cap. ready_card no-ops on an already-ready ally.
			if target_id in get_enter_play_ready_targets(state, db,
					int(effect_dict.get("amount", 2))):
				events.append_array(GameLogic.ready_card(state, target_id))
		"graveyard_to_hand_ally":
			# Dark Cleric Jocasta — 706 re-check: fizzle unless the target is STILL
			# an ally card in the source controller's graveyard. A card exiled
			# (Cannibalize, Ophelia) or otherwise moved out of the graveyard in the
			# response window is gone from the pool. The source is NOT re-checked
			# (707.3): killing Jocasta in that window does not stop the fetch.
			# "YOUR graveyard" is the LINK's controller — the player who announced
			# it, which _can_choose_enter_play_target pinned to Jocasta's controller
			# at announcement. Never re-read off the source card: an effect belongs
			# to whoever controlled its source when it was created, so a source that
			# died (707.3) or changed control mid-chain must not move the fetch to
			# another player's graveyard.
			var fetch_ctrl: String = action.source_player
			if target_id in get_enter_play_graveyard_targets(state, db, fetch_ctrl):
				events.append_array(GameLogic.move_card(
					state, target_id, fetch_ctrl + "_hand"))
				events.append(GameEvent.card_returned_from_graveyard(target_id, fetch_ctrl))
		"steal_equipment":
			# Nyn'jah — 706 re-check: fizzle unless the target is still a legal
			# in-play equipment controlled by an opponent (an equipment that was
			# destroyed, became Untargetable, or already changed hands in the
			# response window is no longer a legal target).
			var thief := state.get_card(source_id)
			if not thief or not state.is_in_play(source_id):
				return events   # 709.2c: no party to take it into
			if target_id not in get_enter_play_steal_targets(state, db, thief.controller):
				return events
			var eq := state.get_card(target_id)
			# "Ready target opposing equipment" — a no-op on a ready one.
			events.append_array(GameLogic.ready_card(state, target_id))
			# "You control that equipment while Nyn'jah remains in your party"
			# (rule 401.3). Per the FAQ the equipment moves to the new
			# controller's hero row and functions normally there, whatever its
			# faction/class icons — nothing in the engine gates an IN-PLAY card
			# on deckbuilding restrictions, so that falls out for free.
			var old_ctrl := eq.controller
			eq.controller = thief.controller
			GameLogic.set_borrowed_control(state, target_id, source_id)
			events.append_array(GameLogic.move_card(
				state, target_id, thief.controller + "_hero_row"))
			events.append(GameEvent.control_changed(target_id, old_ctrl, thief.controller))
			# 414.3: it counts against the new controller's slots like any other
			# equipment — the same sacrifice choice a second Melee weapon opens,
			# and a stolen card destroyed that way goes to its OWNER's graveyard.
			# The move above queued it; the drain at the end of this resolution's
			# pass_priority opens the choice.
	return events


# ── "At the start of [this] turn" triggered effects (rule 500.2 / 501.1a) ─────
# Every start-of-turn trigger goes through here — Searing Totem's ping,
# Infernal's discard-or-control, party heals, Fireball's attached burn, Spirit
# Bond, Tooga's self-removal, plain self-heals. There are no inline start-of-turn
# effects any more: a triggered power does NOT resolve as the step's automatic
# actions run (501.1a: "None of this uses the chain" covers those actions, not
# the effects they trigger). Per 500.2 / 708.1 the effect is added to the chain
# during PPP, so a normal priority window opens before it resolves and either
# player may respond.
#
# The queue is built by TurnManager._collect_turn_start_triggers and every
# trigger in it is added to the chain in ONE PPP — 708.1a, and 708.1b: "no
# player gets priority until all waiting triggered effects have been added to
# the chain".
#
#   advance_turn_start_triggers  loops until the queue is empty:
#       the player currently adding has 2+ triggers left?
#           yes → pending_trigger_order_player set, trigger_order_required
#                 emitted; he answers via choose_trigger_order (direct call)
#       front trigger needs a target?
#           yes → pending_trigger_target_player set, trigger_target_required
#                 emitted; the controller answers via choose_trigger_target
#           no  → pushed straight onto the chain
#     → queue empty → ONE priority window opens (turn player first, rule 410)
#     → links resolve top-down (_resolve_turn_start_trigger), a window between
#       each, as for any other stack of links.
#
# Both choice points hard-block can_submit and pass_priority, so the whole
# announcement sequence really is uninterruptible as 708.1b requires.
#
# THE ORDER IS LIFO AND THAT IS THE POINT. The turn player's triggers are added
# first, so they sit at the BOTTOM of the chain and resolve LAST; the opponent's
# go on top and resolve FIRST. That is the rulebook's own worked example at
# 708.1a (Voss Treebender vs Donna Calister: "your effect is added to the chain
# first … Donna's effect resolves first"). Within one player it is the same
# inversion, which is exactly why 708.1a hands him the choice — see
# choose_trigger_order.
#
# 707.1 is the complete list of what is chosen at ANNOUNCEMENT: X, modes and
# targets. Nothing else. Infernal's "discard a card, or…", Rain of Fire's
# payment and Wisp's are therefore NOT decided here — they are 709.2b resolution
# choices, made as the link resolves, which is why an instant that draws in
# response can still save an empty hand.

# Trigger keys that announce a target (707.1d). Everything else goes on the chain
# with no announcement choices at all.
const TARGETED_TURN_START_TRIGGERS := ["ongoing_damage_each_turn"]


# Is a queued trigger's source still where its power functions? 703.3 for an
# in-play source, 703.3a for one in a graveyard (Wisp) — the zone was recorded
# when the trigger was collected, so this cannot confuse the two. A source that
# has moved since the step started never gets its link added (707.1: the effect
# is created by a power on that card).
static func _trigger_source_active(state: GameState, trigger: Dictionary) -> bool:
	var source_id: String = trigger.get("card_id", "")
	if String(trigger.get("zone", "play")) == "graveyard":
		var card := state.get_card(source_id)
		if card == null:
			return false
		return card.zone_id == String(trigger.get("controller", "")) + "_graveyard"
	return state.is_in_play(source_id)


# Add EVERY waiting trigger to the chain, in 708.1a order, stopping only for the
# announcement choices each one owes (the adding player's ordering choice, and a
# targeted trigger's target). Skips any trigger whose source has left the zone
# its power works in, and any targeted trigger with no legal target (707.1d /
# 708.2 — the link can't be added, so the effect ceases to exist). Returns the
# choice event when one is owed, otherwise the announcement events plus the
# window that opens once the queue is empty.
static func advance_turn_start_triggers(state: GameState, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	while not state.pending_turn_start_triggers.is_empty():
		# 708.1a: the adding player is the turn player while he has any left,
		# then the next player clockwise. Anything queued for a LATER player
		# cannot jump ahead, which is what keeps the two groups in order.
		var adding := _trigger_adding_player(state)
		var own_ids := _orderable_trigger_ids(state, adding)
		if own_ids.size() >= 2 and not state.pending_trigger_front_settled:
			state.pending_trigger_order_player = adding
			state.pending_trigger_order_ids    = own_ids
			state.priority_player              = adding
			events.append(GameEvent.trigger_order_required(adding, own_ids))
			return events
		var idx := _next_trigger_index(state, adding)
		if idx < 0:
			break
		var trigger: Dictionary = state.pending_turn_start_triggers[idx]
		if not _trigger_source_active(state, trigger):
			state.pending_turn_start_triggers.remove_at(idx)
			state.pending_trigger_front_settled = false
			continue
		var key: String = trigger.get("key", "")
		if TARGETED_TURN_START_TRIGGERS.has(key):
			# 707.1d / 708.2: no legal target → the link can't be added at all.
			if get_turn_start_trigger_targets(state, db,
					String(trigger.get("controller", ""))).is_empty():
				state.pending_turn_start_triggers.remove_at(idx)
				state.pending_trigger_front_settled = false
				continue
			state.pending_trigger_target_player = String(trigger.get("controller", ""))
			state.pending_trigger_kind = "turn_start"
			# The choice belongs to the trigger's controller, who may not be the
			# turn player (an opposing Searing Totem also fires now).
			state.priority_player = state.pending_trigger_target_player
			events.append(GameEvent.trigger_target_required(
				trigger.get("card_id", ""), state.pending_trigger_target_player,
				key, trigger.get("args", [])))
			return events
		# Targetless — straight onto the chain.
		state.pending_turn_start_triggers.remove_at(idx)
		state.pending_trigger_front_settled = false
		events.append_array(_announce_turn_start_trigger(state, trigger, "", db))
	_clear_pending_trigger_target(state)
	state.pending_trigger_order_player   = ""
	state.pending_trigger_order_ids      = []
	state.pending_trigger_front_settled  = false
	# 708.1b satisfied — every waiting effect is on the chain. NOW a window
	# opens, and only one, however many links went on. (Harmless when nothing
	# was queued at all: _enter_ready has already opened the same window.)
	state.consecutive_passes = 0
	state.priority_player    = state.turn_player   # rule 410
	return events


# Which player is currently adding his triggers (708.1a): the turn player while
# any of his remain, then the next clockwise.
static func _trigger_adding_player(state: GameState) -> String:
	for trigger in state.pending_turn_start_triggers:
		if String(trigger.get("controller", "")) == state.turn_player:
			return state.turn_player
	if state.pending_turn_start_triggers.is_empty():
		return state.turn_player
	return String(state.pending_turn_start_triggers[0].get("controller", ""))


# The source ids of `player`'s waiting triggers, in queue order — the pool his
# 708.1a ordering choice picks from. Sources that are no longer active are left
# out, so he is never asked to order an effect that will not be added.
static func _orderable_trigger_ids(state: GameState, player: String) -> Array:
	var ids: Array = []
	for trigger in state.pending_turn_start_triggers:
		if String(trigger.get("controller", "")) != player:
			continue
		if not _trigger_source_active(state, trigger):
			continue
		ids.append(String(trigger.get("card_id", "")))
	return ids


# Index of the next trigger to add for `player` — the front of his group.
static func _next_trigger_index(state: GameState, player: String) -> int:
	for i in range(state.pending_turn_start_triggers.size()):
		if String(state.pending_turn_start_triggers[i].get("controller", "")) == player:
			return i
	return -1


# Answer the 708.1a ordering choice: `card_id` is the trigger this player wants
# added to the chain NEXT. Expressing the ordering as a repeated "pick the next
# one" is exactly equivalent to naming a full order up front, and it means the
# point never opens for a player with only one trigger left — there is no
# decision there. Because the chain is LIFO, the trigger picked FIRST here
# resolves LAST of his; the UI says so rather than making the player derive it.
static func choose_trigger_order(state: GameState, card_id: String,
		db) -> Array[GameEvent]:
	if state.pending_trigger_order_player == "":
		return []
	var player := state.pending_trigger_order_player
	if not state.pending_trigger_order_ids.has(card_id):
		return []
	# Move the chosen trigger to the front of that player's group. Only his own
	# group is reordered, so the 708.1a player order is untouched.
	var idx := -1
	for i in range(state.pending_turn_start_triggers.size()):
		var t: Dictionary = state.pending_turn_start_triggers[i]
		if String(t.get("controller", "")) == player \
				and String(t.get("card_id", "")) == card_id:
			idx = i
			break
	if idx < 0:
		return []
	var chosen: Dictionary = state.pending_turn_start_triggers[idx]
	state.pending_turn_start_triggers.remove_at(idx)
	state.pending_turn_start_triggers.insert(_next_trigger_index_or_end(state, player), chosen)
	state.pending_trigger_order_player  = ""
	state.pending_trigger_order_ids     = []
	state.pending_trigger_front_settled = true
	var events: Array[GameEvent] = [GameEvent.make("trigger_order_chosen", {
		"player": player, "card_id": card_id,
	})]
	events.append_array(advance_turn_start_triggers(state, db))
	return events


static func _next_trigger_index_or_end(state: GameState, player: String) -> int:
	var idx := _next_trigger_index(state, player)
	return state.pending_turn_start_triggers.size() if idx < 0 else idx


# Answer the active trigger's target choice (Searing Totem). 706 is checked here
# (at announcement) and again at resolution (709.2a), so a target that leaves
# play or becomes Untargetable inside the window fizzles the link.
static func choose_trigger_target(state: GameState, target_id: String,
		db) -> Array[GameEvent]:
	if state.pending_trigger_target_player == "":
		return []
	# The pool is asked by KIND, so an "armor" trigger (Gartok) is validated
	# against armor rather than against the character pool _is_legal_target alone
	# would admit.
	if not (target_id in get_active_trigger_targets(state, db)):
		return []
	# The start-of-turn, play and combat queues share this one choice point (and
	# with it the whole UI and AI flow); pending_trigger_kind is what says which.
	if state.pending_trigger_kind == "combat":
		if state.pending_combat_triggers.is_empty():
			return []
		var combat_trigger: Dictionary = state.pending_combat_triggers.pop_front()
		_clear_pending_trigger_target(state)
		return _announce_combat_trigger(state, combat_trigger, target_id, db)
	if state.pending_trigger_kind == "play":
		if state.pending_play_triggers.is_empty():
			return []
		var play_trigger: Dictionary = state.pending_play_triggers.pop_front()
		_clear_pending_trigger_target(state)
		return _announce_play_trigger(state, play_trigger, target_id)
	if state.pending_turn_start_triggers.is_empty():
		return []
	# The awaiting trigger is the front of the ANNOUNCING player's group, not
	# necessarily the front of the whole queue (his opponent's may sit ahead of
	# it once his own group is exhausted).
	var idx := _next_trigger_index(state, state.pending_trigger_target_player)
	if idx < 0:
		_clear_pending_trigger_target(state)
		return []
	var trigger: Dictionary = state.pending_turn_start_triggers[idx]
	state.pending_turn_start_triggers.remove_at(idx)
	_clear_pending_trigger_target(state)
	state.pending_trigger_front_settled = false
	var events := _announce_turn_start_trigger(state, trigger, target_id, db)
	# 708.1b: keep adding — nobody gets priority until the queue is empty.
	events.append_array(advance_turn_start_triggers(state, db))
	return events


# Put a trigger on the chain as a `resolve_turn_start_trigger` link. It does NOT
# open a priority window: 708.1b forbids anyone getting priority until every
# waiting effect has been added, so the ONE window is opened by
# advance_turn_start_triggers once the queue is empty.
static func _announce_turn_start_trigger(state: GameState, trigger: Dictionary,
		target_id: String, _db) -> Array[GameEvent]:
	var source_id: String = trigger.get("card_id", "")
	var controller: String = trigger.get("controller", "")
	var params := {
		"card_id":   source_id,
		"target_id": target_id,
		"key":       trigger.get("key", ""),
		"args":      trigger.get("args", []),
	}
	# 709.2d: information a link needs that isn't locked in at announcement is
	# read from the source's LAST KNOWN state if the source has moved by the time
	# it resolves. Fireball's "attached character" is the rulebook's own example
	# (bounce Fireball in response — the burn still hits what it was attached
	# to), so the host is captured here rather than re-read at resolution.
	var source := state.get_card(source_id)
	if source:
		params["host_id"] = source.attached_to
		# Curse of Agony's count, for the same reason: a source that leaves
		# play is reset on the way out (400.6a), so its LAST KNOWN counters
		# ride the link.
		params["source_counters"] = source.counters.duplicate()
	# The ready step and the end step share this queue, this announcement path,
	# the 708.1a ordering choice and the 707.3 semantics. `moment` is the only
	# thing that distinguishes them downstream: it picks the link's action type,
	# and with it which resolve dispatch runs. A queue entry with no `moment`
	# is a start-of-turn trigger (the ready step's collector predates the field).
	var action_type := "resolve_turn_start_trigger"
	if String(trigger.get("moment", "turn_start")) == "turn_end":
		action_type = "resolve_turn_end_trigger"
	var link := PendingAction.make(action_type, controller, params)
	state.pending_actions.push_back(link)
	return [GameEvent.make("action_proposed", {
		"action_type": action_type,
		"player":      controller,
		"card_id":     source_id,
	})]


# Resolve a start-of-turn trigger. One dispatch for every start-of-turn effect in
# the game.
#
# The SOURCE is deliberately not required to still be in play: 707.3 — "once an
# effect has been created, it exists independently of its source. Removing or
# modifying the source won't interrupt the effect." Killing the Searing Totem in
# the response window is too late; the ping still lands. Where a specific clause
# is genuinely impossible without the source (Infernal's control change — a card
# in a graveyard has no controller to give), 709.2c applies instead: the link
# still resolves, and only as much as possible is performed.
static func _resolve_turn_start_trigger(state: GameState, action: PendingAction,
		db = null) -> Array[GameEvent]:
	var source_id: String = action.params.get("card_id", "")
	var target_id: String = action.params.get("target_id", "")
	var key: String       = action.params.get("key", "")
	var args: Array       = action.params.get("args", [])
	var source := state.get_card(source_id)
	var controller: String = action.source_player
	var events: Array[GameEvent] = []

	match key:
		# Searing Totem: "the totem's controller deals AMOUNT damage to target
		# hero or ally." 709.2a re-check — a target that left play or became
		# Untargetable in the window makes the link fizzle.
		"ongoing_damage_each_turn":
			var amount := int(args[0]) if args.size() > 0 else 0
			var dmg_type: String = String(args[1]).to_lower() if args.size() > 1 else ""
			if amount <= 0 or not state.is_in_play(target_id) \
					or not _is_legal_target(state, target_id, db, false, action.source_player):
				events.append(GameEvent.make("action_fizzled", {
					"action_type": "resolve_turn_start_trigger",
					"reason": "target_gone",
				}))
				return events
			events.append_array(defer_packets(state, db, [{
				"source": source_id, "target": target_id,
				"amount": amount, "dmg_type": dmg_type,
			}]))

		# Izza Spindleflame: "At the start of each turn, Izza deals 1 fire damage
		# to each hero." Non-targeted (706 irrelevant), symmetric, ALLY-sourced
		# (not from_ability, no World in Flames doubling). Turn player's hero
		# first so armor prevention offers open in a fixed order. Per 707.3 the
		# source is not re-checked.
		"damage_each_hero_each_turn":
			var ih_amt := int(args[0]) if args.size() > 0 else 1
			var ih_type: String = String(args[1]).to_lower() if args.size() > 1 else ""
			var ih_packets: Array = []
			var ih_order: Array = [state.turn_player]
			for ih_pid in state.players:
				if ih_pid != state.turn_player:
					ih_order.append(ih_pid)
			for ih_pid in ih_order:
				var ih_hero := state.get_hero(ih_pid)
				if ih_amt > 0 and ih_hero:
					ih_packets.append({"source": source_id,
						"target": ih_hero.instance_id,
						"amount": ih_amt, "dmg_type": ih_type})
			events.append_array(defer_packets(state, db, ih_packets))

		# Healing Stream Totem / Wazzuli Wildmender: heal AMOUNT from the
		# controller's hero and every ally in their party. The party is read at
		# RESOLUTION, so an ally that arrived in the window is healed too.
		"heal_party_each_turn", "heal_party_at_turn_start":
			var heal_amt := int(args[0]) if args.size() > 0 else 1
			for ally in state.cards_in_zone(controller + "_ally_row"):
				events.append_array(GameLogic.heal(
					state, ally.instance_id, heal_amt, db, source_id))
			var party_hero := state.get_hero(controller)
			if party_hero:
				events.append_array(GameLogic.heal(
					state, party_hero.instance_id, heal_amt, db, source_id))

		# Plain self-heal ("[this] heals N damage from itself").
		"heal_at_turn_start", "heal_at_each_turn_start":
			var self_amt := int(args[0]) if args.size() > 0 else 1
			if source:
				events.append_array(GameLogic.heal(
					state, source_id, self_amt, db, source_id))

		# Fireball: "your hero deals N fire damage to attached character." The
		# host was locked in at announcement (709.2d).
		# Rake: Fireball's burn gated on a named form (args[0]). The form is a
		# TRIGGER condition checked at collection (703.1), so here it's Fireball.
		"attached_damage_turn_start", "attached_damage_turn_start_in_form":
			var off := 1 if key == "attached_damage_turn_start_in_form" else 0
			var burn_amt := int(args[off]) if args.size() > off else 1
			var burn_type: String = String(args[off + 1]).to_lower() if args.size() > off + 1 else ""
			var host_id: String = action.params.get("host_id", "")
			var caster_hero := state.get_hero(controller)
			if caster_hero and host_id != "" and state.is_in_play(host_id):
				events.append_array(defer_packets(state, db, [{
					"source": caster_hero.instance_id, "target": host_id,
					"amount": burn_amt, "dmg_type": burn_type,
					"from_ability": true,
				}]))

		# Curse of Agony: "put an agony counter on Curse of Agony, then your hero
		# deals 1 shadow damage to attached character for each agony counter on
		# Curse of Agony." An ESCALATING clock — 1, then 2, then 3 — because the
		# counter is added at RESOLUTION, immediately before the damage, and
		# "then" means the new counter always counts. The host was locked in at
		# announcement (709.2d), exactly as for Fireball. 709.2c: a Curse that
		# left play in the response window takes no counter, but the damage is
		# still dealt for the count it last carried (707.3 — the effect exists
		# independently of its source; see data/rules_deviations.md "Curse of
		# Agony"). The hero is the source, so the packet is from_ability.
		"attached_damage_turn_start_escalating":
			var ag_name: String = String(args[0]) if args.size() > 0 else "agony"
			var ag_per := int(args[1]) if args.size() > 1 else 1
			var ag_type: String = String(args[2]).to_lower() if args.size() > 2 else ""
			var ag_count := 0
			if source and state.is_in_play(source_id):
				ag_count = int(source.counters.get(ag_name, 0))
				source.counters[ag_name] = ag_count + 1
				events.append(GameEvent.counter_changed(source_id, ag_name,
						ag_count, ag_count + 1))
				ag_count += 1
			else:
				# Left play in the response window: no counter to put on it,
				# the last known count still deals.
				ag_count = int((action.params.get("source_counters", {}) as Dictionary).get(ag_name, 0))
			var ag_host: String = action.params.get("host_id", "")
			var ag_hero := state.get_hero(controller)
			if ag_hero and ag_host != "" and state.is_in_play(ag_host) \
					and ag_count * ag_per > 0:
				events.append_array(defer_packets(state, db, [{
					"source": ag_hero.instance_id, "target": ag_host,
					"amount": ag_count * ag_per, "dmg_type": ag_type,
					"from_ability": true,
				}]))

		# Spirit Bond: "if you have a Pet, your hero heals N damage from itself
		# and each of your Pets." The Pet condition is a 709.2d read at
		# resolution — losing your last Pet in the window turns it off.
		"turn_start_heal_hero_and_pets":
			var pet_heal := int(args[0]) if args.size() > 0 else 2
			var pets: Array = []
			for ally in state.cards_in_zone(controller + "_ally_row"):
				var adef := db.get_def(ally.card_def_id) as CardDef if db else null
				if adef and adef.card_subtype == "Pet":
					pets.append(ally)
			if not pets.is_empty():
				var sb_hero := state.get_hero(controller)
				# "YOUR HERO heals N damage from itself and each of your Pets" —
				# the hero is the healer, so it is the source (hero_heal_bonus).
				var sb_src: String = sb_hero.instance_id if sb_hero else source_id
				if sb_hero:
					events.append_array(GameLogic.heal(
						state, sb_hero.instance_id, pet_heal, db, sb_src))
				for pet in pets:
					events.append_array(GameLogic.heal(
						state, pet.instance_id, pet_heal, db, sb_src))

		# Tooga: "remove [this] from the game. If you do, draw N cards." The
		# source must still be in play for the removal to happen — and the draw
		# is the "if you do" rider, so it only happens because the removal did.
		# Killing Tooga in the response window denies the draw (709.2c: only as
		# much as possible is performed).
		"rfg_self_next_turn":
			if source and state.is_in_play(source_id) \
					and state.turn_number > source.created_on_turn:
				events.append_array(GameLogic.move_card(
					state, source_id, source.owner + "_rfg"))
				events.append(GameEvent.card_removed_from_game(source_id, controller))
				var rider: String = String(args[0]) if args.size() > 0 else ""
				if rider == "draw":
					var draw_n := int(args[1]) if args.size() > 1 else 1
					for _i in draw_n:
						events.append_array(GameLogic.draw_one(state, controller))

		# Infernal: "discard a card, or target opponent gains control of [this]."
		# 709.2b: the choice is made HERE, as the link resolves — not at
		# announcement (707.1 locks in only X, modes and targets, and a discard
		# is none of those). So a player who drew in response has the card
		# available to discard, and an empty hand at announcement is not yet a
		# lost Infernal.
		#
		# If the source has left play the control clause is impossible; 709.2c
		# performs only as much as possible, which here is nothing at all — so
		# sacrificing the Infernal in response escapes it entirely, and there is
		# no reason to open the choice.
		"turn_start_discard_or_give_control":
			if source and state.is_in_play(source_id):
				state.pending_control_discard_player = controller
				state.pending_control_discard_ids.append(source_id)
				events.append(GameEvent.control_discard_choice_opened(
					controller, source_id))

		# Track Humanoids: "look at the top card of your deck. You may put it on
		# the bottom of your deck."
		#
		# Looking is NOT a draw (410.6b): an empty deck is a harmless no-op and
		# can never deck the controller — which is why nothing here goes near
		# GameLogic.draw_one. The card also never leaves the deck: "keep it on
		# top" is literally not moving it, so only the bottom branch does any
		# work (see choose_track_placement).
		#
		# WHICH card is looked at is read at RESOLUTION (709.2b — 707.1 locks in
		# only X, modes and targets), so a mill or a draw in the response window
		# changes what the controller sees.
		# Rain of Fire: "At the start of your turn, pay (COST) or destroy [this]."
		# The engine's first UPKEEP — a recurring cost the card charges its own
		# controller to stay in play.
		#
		# 709.2b: the payment is made HERE, as the link resolves — 707.1 locks in
		# only X, modes and targets, and a payment is none of those. So resources
		# readied or freed in the response window can still pay it, exactly as
		# with Infernal's discard.
		#
		# UNAFFORDABLE IS NOT A CHOICE. "Pay or destroy" offers a decision only to
		# a player who could actually pay; with too few resources the card is
		# simply destroyed and no point opens — the same reasoning that keeps
		# Feral Rage's offer shut when it can't be afforded, except that here the
		# failure has a consequence.
		#
		# 709.2c: if the source left play in the response window there is nothing
		# to pay for and nothing to destroy, so the link resolves into nothing.
		# Sacrificing it in response is therefore a clean escape from the upkeep,
		# just as it is from Infernal's control clause.
		"turn_start_pay_or_destroy":
			if source and state.is_in_play(source_id):
				var upkeep_cost := int(args[0]) if args.size() > 0 else 0
				if state.get_available_resources(controller) < upkeep_cost:
					events.append_array(_destroy_card_trigger(
						state, source_id, source_id, db))
				else:
					state.pending_upkeep_player  = controller
					state.pending_upkeep_card_id = source_id
					state.pending_upkeep_cost    = upkeep_cost
					state.pending_upkeep_kind    = "resources"
					events.append(GameEvent.upkeep_choice_opened(
						controller, source_id, upkeep_cost, "resources"))

		# Crippling Poison: "At the start of EACH turn, exhaust attached character
		# unless its controller pays (3)." Rain of Fire's upkeep with BOTH ends
		# moved off the source, which is the whole novelty:
		#
		#   WHO PAYS  — "ITS controller" is the attached CHARACTER's controller,
		#               normally the opponent. Every earlier pay/decline point in
		#               the engine is offered to the source's own controller, so
		#               this is the first that taxes the other player.
		#   WHAT HAPPENS — declining EXHAUSTS the host rather than destroying the
		#               source, which is what pending_upkeep_consequence carries.
		#               The Poison itself is never at risk: it sits there and
		#               asks again every single turn until something removes it.
		#
		# Per the CR glossary "Unless" (The Shatterer's ordering) the PAYMENT is
		# offered first and only a decline reaches the exhaust — and being unable
		# to pay is not a choice, so an unaffordable cost opens no point at all
		# and goes straight to the exhaust.
		#
		# 709.2b: the payment belongs to RESOLUTION, so resources freed in the
		# response window can still pay it. 709.2c: an attachment that left play
		# in that window (or whose host did — 400.5 takes it along) has nothing
		# to exhaust and nothing worth paying for, hence the is_in_play guard and
		# the host re-read.
		#
		# An ALREADY-EXHAUSTED host opens no point at all: exhausting it is a
		# legal no-op, so the consequence of declining is nothing and paying
		# would buy nothing — the choice is not a choice. Resolving it as an
		# automatic decline is the same rules outcome and spares both players a
		# prompt every single turn the host stays tapped (and it matches what
		# BaseAI.choose_upkeep already answered here).
		"attached_exhaust_each_turn_unless_pay":
			if source and state.is_in_play(source_id) and source.attached_to != "":
				var cp_host := state.get_card(source.attached_to)
				if cp_host and state.is_in_play(cp_host.instance_id) and not cp_host.is_exhausted:
					var cp_cost := int(args[0]) if args.size() > 0 else 0
					var cp_payer := cp_host.controller
					if state.get_available_resources(cp_payer) < cp_cost:
						events.append_array(
							GameLogic.exhaust_card(state, cp_host.instance_id))
					else:
						state.pending_upkeep_player      = cp_payer
						state.pending_upkeep_card_id     = source_id
						state.pending_upkeep_cost        = cp_cost
						state.pending_upkeep_kind        = "resources"
						state.pending_upkeep_consequence = "exhaust_host"
						state.pending_upkeep_target_id   = cp_host.instance_id
						events.append(GameEvent.upkeep_choice_opened(
							cp_payer, source_id, cp_cost, "resources",
							"exhaust_host", cp_host.instance_id))

		# Last Stand: "At the start of your turn, discard two cards or destroy
		# Last Stand." Rain of Fire's upkeep paid in CARDS instead of resources —
		# same choice point, same 709.2b timing (the payment is neither X, a mode
		# nor a target, so it belongs to resolution), and the same 709.2c escape:
		# a source sacrificed in the response window has nothing to pay for and
		# nothing to destroy.
		#
		# Unaffordable is not a choice: with fewer cards in hand than the cost
		# the card is simply destroyed and no point opens at all. The hand cannot
		# change between opening and answering, since the point hard-blocks
		# can_submit / pass_priority.
		"turn_start_discard_or_destroy":
			if source and state.is_in_play(source_id):
				var discard_n := int(args[0]) if args.size() > 0 else 1
				if state.cards_in_zone(controller + "_hand").size() < discard_n:
					events.append_array(_destroy_card_trigger(
						state, source_id, source_id, db))
				else:
					state.pending_upkeep_player  = controller
					state.pending_upkeep_card_id = source_id
					state.pending_upkeep_cost    = discard_n
					state.pending_upkeep_kind    = "discard"
					events.append(GameEvent.upkeep_choice_opened(
						controller, source_id, discard_n, "discard"))

		# Wisp: "At the start of your turn, if Wisp is in your graveyard, you may
		# pay (1). If you do, put Wisp into your hand." The one trigger whose
		# source is NOT in play — 703.3a keeps the power active in the graveyard —
		# so the guard is a graveyard check rather than is_in_play.
		#
		# The payment is a 709.2b RESOLUTION choice (707.1 locks in only X, modes
		# and targets), so resources freed inside the response window can still
		# pay it — Infernal's discard is the identical call. Unaffordable opens
		# no point at all (Feral Rage's rule), and unlike Rain of Fire's upkeep
		# DECLINING COSTS NOTHING: the card stays in the graveyard and the offer
		# comes back next turn.
		#
		# 709.2c: a Wisp that left the graveyard in the response window (exiled
		# by Cannibalize or Ophelia) has nothing to return, so the link resolves
		# and only as much as possible happens — which is nothing.
		"graveyard_turn_start_pay_to_hand":
			var gy_cost := int(args[0]) if args.size() > 0 else 0
			var in_gy := source != null \
					and source.zone_id == controller + "_graveyard"
			if in_gy and state.get_available_resources(controller) >= gy_cost:
				state.pending_gy_return_player  = controller
				state.pending_gy_return_card_id = source_id
				state.pending_gy_return_cost    = gy_cost
				events.append(GameEvent.gy_return_opened(
					controller, source_id, gy_cost))

		# Fire Nova Totem: "At the start of your turn, destroy Fire Nova Totem. If
		# you do, it deals AMOUNT DMG_TYPE damage to each opposing hero and ally."
		#
		# A one-shot FUSE, not a repeating ping: the totem spends itself to fire.
		# Like every start-of-turn trigger it goes on the chain as a
		# resolve_turn_start_trigger link, so the destroy happens HERE, at
		# resolution — which gives the opponent exactly one window, every turn, to
		# answer it before it goes off.
		#
		# 709.2f gates the burn on the destroy having actually been PERFORMED —
		# Grunt Baranka's rule, and it does real work in both directions: a source
		# already gone from the response window destroys nothing and therefore
		# deals nothing (709.2c), and so does one whose destruction was REPLACED by
		# a removal from the game. Bouncing or exiling it is as good an answer as
		# killing it.
		#
		# The damage is dealt by the TOTEM ("IT deals"), not by the controller's
		# hero — so it is NOT tagged from_ability (Chromatic Cloak wants a hero
		# source) and World in Flames' fire doubling does not see it either.
		# Infernal's end-of-turn burn is the same reading; Rain of Fire's is the
		# hero-sourced one. Packets carry the printed dmg_type and go through
		# defer_packets, so armor prevention opens normally in a fixed order
		# (opposing allies first, then their hero).
		#
		# The board is read at RESOLUTION, so an ally that arrived in the response
		# window is hit and one that left is not.
		# "At the start of your turn, destroy Shadowmeld." — Fire Nova Totem's
		# self-destroy with the burn rider removed, so it is a pure EXPIRY: the
		# card pays for its own ongoing grant by leaving play. Mandatory, free,
		# targetless and choiceless, but still a respondable chain link like every
		# other start-of-turn trigger (500.2 / 708.1), which is what gives the
		# opponent their one window to act while the grant is still up.
		#
		# 709.2c: a source that already left play in the response window has
		# nothing to destroy, so the link resolves into nothing — and the grant is
		# gone either way, since every aura read is live off the board.
		#
		# The destroy goes through _destroy_card_trigger, so on_destroyed triggers
		# and the ally_destroyed turn-log entry behave as for any destruction, and
		# the card reaches its OWNER's graveyard (415.9d).
		"turn_start_destroy_self":
			if not source or not state.is_in_play(source_id):
				return events   # 709.2c — nothing left to destroy
			events.append_array(_destroy_card_trigger(state, source_id, source_id, db))
		"turn_start_remove_counter_destroy":
			# Cyclone: "At the start of your turn, remove a wind counter from
			# Cyclone. If you removed the last one, destroy Cyclone." A pure
			# COUNTDOWN, so the effect is its own duration — the ongoing
			# restrictions on the host last exactly as many of the controller's
			# ready steps as there were counters. 709.2c: a source that left
			# play in the response window has no counter to remove and nothing
			# to destroy, so the link resolves into nothing (and the grant
			# lifted anyway — the restrictions are read live off the host's
			# attachments). 709.2f gates the destroy on the removal having
			# actually been PERFORMED: with no counter left there is nothing to
			# remove, so nothing is destroyed either.
			if not source or not state.is_in_play(source_id):
				return events
			var cyc_name: String = String(args[0]) if args.size() > 0 else ""
			if cyc_name == "":
				return events
			var cyc_old := int(source.counters.get(cyc_name, 0))
			if cyc_old <= 0:
				return events
			source.counters[cyc_name] = cyc_old - 1
			events.append(GameEvent.counter_changed(source_id, cyc_name,
					cyc_old, cyc_old - 1))
			if cyc_old - 1 <= 0:
				source.counters.erase(cyc_name)
				events.append_array(_destroy_card_trigger(state, source_id, source_id, db))
		"turn_start_destroy_self_damage_opposing":
			if not source or not state.is_in_play(source_id):
				return events   # 709.2c — no destroy to perform, so no burn either
			var nova_amt := int(args[0]) if args.size() > 0 else 0
			var nova_type: String = String(args[1]).to_lower() if args.size() > 1 else ""
			var nova_destroy := _destroy_card_trigger(state, source_id, source_id, db)
			events.append_array(nova_destroy)
			var nova_destroyed := false
			for ev in nova_destroy:
				if ev.event_type == "card_destroyed" \
						and String(ev.payload.get("card", "")) == source_id:
					nova_destroyed = true
					break
			if not nova_destroyed or nova_amt <= 0:
				return events
			var nova_foe := ""
			for pid in state.players:
				if pid != controller:
					nova_foe = pid
					break
			if nova_foe == "":
				return events
			var nova_packets: Array = []
			for nova_target in state.cards_in_zone(nova_foe + "_ally_row").duplicate():
				nova_packets.append({
					"source": source_id, "target": nova_target.instance_id,
					"amount": nova_amt, "dmg_type": nova_type,
				})
			var nova_hero := state.get_hero(nova_foe)
			if nova_hero:
				nova_packets.append({
					"source": source_id, "target": nova_hero.instance_id,
					"amount": nova_amt, "dmg_type": nova_type,
				})
			events.append_array(defer_packets(state, db, nova_packets))

		"turn_start_look_top_card":
			var t_deck := state.zones.get(controller + "_deck") as Zone
			if t_deck and not t_deck.card_ids.is_empty():
				state.pending_track_look_player  = controller
				state.pending_track_look_card_id = t_deck.card_ids[0]
				state.pending_track_look_dest    = "bottom"
				events.append(GameEvent.track_look_opened(
					controller, t_deck.card_ids[0], "bottom"))
			else:
				events.append(GameEvent.make("deck_empty", {"player": controller}))

	return events



# Resolve an end-of-turn trigger. The twin of _resolve_turn_start_trigger above,
# and one dispatch for every end-of-turn effect in the game.
#
# These arms used to run INLINE in TurnManager._enter_end, which is precisely the
# bug the trigger-queue framework exists to prevent: an inline effect can never
# be answered. They are chain links now, so the opponent gets a real window
# before each one — long enough to destroy Primal Mending's host before it heals,
# or Infernal before its burn goes out.
#
# Two rules shape every arm, and they pull in opposite directions:
#
#   707.3 — the SOURCE is not re-checked. Once the effect is on the chain it
#   exists independently of the card that made it, so killing Venomstrike or
#   Infernal in the response window does NOT stop what is already queued. Where a
#   clause is genuinely impossible without the source, 709.2c applies instead:
#   the link resolves and only as much as possible happens.
#
#   709.2b — the PAYLOAD is read at resolution, live. Venomstrike's victim list,
#   Infernal's and Rain of Fire's target board, and Primal Mending's host are all
#   read here, so an ally that arrived in the response window is included and one
#   that left is not.
#
# What is NOT read here is any "if" clause: a power only triggers when its
# condition holds (703.1), so those were judged as the queue was built and are
# never asked again — see TurnManager._end_trigger_condition_met.
static func _resolve_turn_end_trigger(state: GameState, action: PendingAction,
		db = null) -> Array[GameEvent]:
	var source_id: String = action.params.get("card_id", "")
	var key: String       = action.params.get("key", "")
	var args: Array       = action.params.get("args", [])
	var controller: String = action.source_player
	var source := state.get_card(source_id)
	var events: Array[GameEvent] = []
	if not db:
		return events

	match key:
		"ready_self_at_turn_end":
			# 709.2c: no source left to ready.
			if source:
				events.append_array(GameLogic.ready_card(state, source_id))

		"end_of_turn_damage_opposing":
			# Infernal: "At the end of your turn, [this] deals AMOUNT DMG_TYPE
			# damage to each opposing hero and ally."
			#
			# Non-targeted, so 706 Untargetable is irrelevant and nothing was
			# announced. The board is read HERE (709.2b), so an ally that arrived
			# in the response window is hit and one that left is not; the
			# controller's own side is never touched.
			#
			# The source is the ALLY, so packets are NOT tagged from_ability (no
			# Chromatic Cloak) and World in Flames' fire doubling does not see
			# them either — that keys on the HERO being the source, which is what
			# Rain of Fire's arm below has instead. Per 707.3 killing Infernal in
			# the response window does not stop the burn.
			var amount := int(args[0]) if args.size() > 0 else 1
			var dmg_type := String(args[1]) if args.size() > 1 else ""
			var opp := _other_player(state, controller)
			if opp == "":
				return events
			var packets: Array = []
			for target in state.cards_in_zone(opp + "_ally_row").duplicate():
				packets.append({"source": source_id,
					"target": target.instance_id, "amount": amount,
					"dmg_type": dmg_type})
			var opp_hero := state.get_hero(opp)
			if opp_hero:
				packets.append({"source": source_id,
					"target": opp_hero.instance_id, "amount": amount,
					"dmg_type": dmg_type})
			# Through defer_packets, so each victim's controller gets the armor
			# prevention point (717.2c) in a fixed order — allies, then hero.
			events.append_array(defer_packets(state, db, packets))

		"end_of_turn_hero_damage_opposing":
			# Rain of Fire: "At the end of your turn, YOUR HERO deals AMOUNT
			# DMG_TYPE damage to each opposing hero and ally."
			#
			# Infernal's arm with the SOURCE changed, and the source is the whole
			# difference between the two keys: the packets come from the
			# controller's HERO and are tagged from_ability (an in-play Ability is
			# dealing the damage — Fireball's ongoing burn is the precedent), so
			# Chromatic Cloak's +1 applies, and they carry the printed dmg_type,
			# so a fire version also doubles under World in Flames.
			#
			# 709.2c: the hero is re-read here rather than captured, and with no
			# hero there is nothing to deal the damage.
			var hero_amount := int(args[0]) if args.size() > 0 else 1
			var hero_type := String(args[1]) if args.size() > 1 else ""
			var own_hero := state.get_hero(controller)
			var foe := _other_player(state, controller)
			if not own_hero or foe == "":
				return events
			var hero_packets: Array = []
			for target in state.cards_in_zone(foe + "_ally_row").duplicate():
				hero_packets.append({
					"source": own_hero.instance_id,
					"target": target.instance_id,
					"amount": hero_amount, "dmg_type": hero_type,
					"from_ability": true,
				})
			var foe_hero := state.get_hero(foe)
			if foe_hero:
				hero_packets.append({
					"source": own_hero.instance_id,
					"target": foe_hero.instance_id,
					"amount": hero_amount, "dmg_type": hero_type,
					"from_ability": true,
				})
			events.append_array(defer_packets(state, db, hero_packets))

		"end_of_turn_destroy_if_no_damage_dealt":
			# Outrider Zarg: "At the end of your turn, if [this] dealt no damage
			# this turn, destroy him." The "if" was settled when the power
			# triggered (703.1), so nothing is re-checked here — dealing damage
			# in the response window cannot save him, which is correct: by then
			# the turn's end step has already passed judgement.
			#
			# 709.2c: a Zarg that left play in the window has nothing to destroy.
			# Through _destroy_card_trigger so on_destroyed triggers and the
			# `ally_destroyed` turn-log entry behave as for any destruction.
			if source and state.is_in_play(source_id):
				events.append_array(_destroy_card_trigger(
					state, source_id, source_id, db))

		"end_of_turn_damage_hero_if_none_dealt":
			# Thysta Spiritlasher: "At the end of each player's turn, if no damage
			# was dealt this turn, [this] deals AMOUNT DMG_TYPE damage to that
			# player's hero." "That player" is the player whose turn is ending —
			# the TURN PLAYER, whoever controls Thysta — so on her controller's
			# own idle turn she burns their hero: the clock is symmetric.
			#
			# The "if no damage" clause was settled at trigger time (703.1) and is
			# deliberately NOT re-read here. That matters now that these are chain
			# links: an Infernal burn resolving first would otherwise silence a
			# Thysta that had already correctly triggered.
			var t_amount := int(args[0]) if args.size() > 0 else 1
			var t_type := String(args[1]) if args.size() > 1 else ""
			var t_hero := state.get_hero(state.turn_player)
			if not t_hero:
				return events
			events.append_array(defer_packets(state, db, [{
				"source": source_id,
				"target": t_hero.instance_id,
				"amount": t_amount,
				"dmg_type": t_type,
			}]))

		"end_of_turn_damage_own_victims":
			# Venomstrike: "At the end of each turn, [this] deals AMOUNT DMG_TYPE
			# damage to each hero and ally it dealt damage to this turn."
			#
			# The victim list is turn HISTORY, read off the log's damage_dealt
			# entries filtered to this card as source — so it covers combat
			# damage, ability and power damage and any future way it deals
			# damage, by construction. Read HERE (709.2b), so a victim damaged
			# during the end phase's own windows is included.
			#
			# 703.3 was settled at collection: a Venomstrike destroyed earlier in
			# the turn was never in cards_in_play and never triggered. Killing him
			# in the response window AFTER this is on the chain is a different
			# matter and does nothing (707.3).
			var v_amount := int(args[0]) if args.size() > 0 else 1
			var v_type := String(args[1]) if args.size() > 1 else ""
			var v_packets: Array = []
			var seen := {}
			for log_entry in state.turn_events_of("damage_dealt"):
				if String(log_entry.get("source_id", "")) != source_id:
					continue
				var victim := String(log_entry.get("target_id", ""))
				if victim == "" or seen.has(victim):
					continue
				seen[victim] = true
				# 408.2b: no packet is created for a character no longer in play —
				# an ally he killed in combat isn't burned again.
				if not state.is_in_play(victim):
					continue
				v_packets.append({
					"source": source_id,
					"target": victim,
					"amount": v_amount,
					"dmg_type": v_type,
				})
			# One deferred group, so several victims' armor prevention offers open
			# in a fixed order (first damaged first).
			if not v_packets.is_empty():
				events.append_array(defer_packets(state, db, v_packets))

		"end_of_turn_create_token":
			# King Magni Bronzebeard: "At the end of each turn, put an Alliance
			# Dwarf Warrior ally token with 1 ATK and 1 health into play."
			#
			# The token enters the SOURCE's controller's party ("into play", with
			# no other player named), through put_token_into_play →
			# _bring_ally_into_play like any other entry — so summoning sickness,
			# the uniqueness queue and the opposing-ally-enters watchers (Stone
			# Guard Rashun) all apply. Arriving in the END phase it is
			# summoning-sick either way and attacks on its controller's next turn.
			#
			# Per 707.3 killing Magni in the response window does NOT stop the
			# token: the effect is already on the chain. (703.3 is what stops a
			# Magni destroyed EARLIER in the turn from triggering at all.)
			var token_def := String(args[0]) if args.size() > 0 else ""
			var token_count := int(args[1]) if args.size() > 1 else 1
			if token_def == "" or token_count <= 0:
				return events
			events.append_array(put_token_into_play(
				state, controller, token_def, token_count, db))

		"end_of_turn_destroy_self":
			# Blessing of Protection: "At end of turn, destroy Blessing of
			# Protection." Cast at instant speed, so usually on the OPPONENT's
			# turn — hence an each-turn trigger.
			#
			# 709.2c: a Blessing already gone has nothing to destroy. Note its
			# shield is still standing while this link waits, because "this turn"
			# buffs no longer expire until the wrap-up step — see _next_turn.
			if source and state.is_in_play(source_id):
				events.append_array(_destroy_card_trigger(
					state, source_id, source_id, db))

		"attached_heal_turn_end":
			# Primal Mending: "Ongoing: At the end of each turn, your hero heals N
			# damage from attached ally."
			#
			# "Your hero" is the ATTACHMENT's controller's hero — the healer,
			# which is what Hide of the Wild's hero_heal_bonus keys on — and the
			# recipient is whatever it is attached to, which may be an OPPOSING
			# ally (the attach text says simply "target ally").
			#
			# Both are read HERE, which is the whole point of the link being
			# respondable: destroy the HOST in the response window and 400.5 takes
			# the attachment with it, so there is nothing left to heal and the
			# link resolves into nothing (709.2c). Destroying the ATTACHMENT alone
			# does the same. The heal lands inline — nothing to prevent — no-ops
			# on a host healed to full meanwhile, and is emptied entirely by a
			# cannot_be_healed lock (Mortal Strike).
			var heal_amt := int(args[0]) if args.size() > 0 else 1
			if heal_amt <= 0 or not source or not state.is_in_play(source_id):
				return events
			if source.attached_to == "":
				return events
			var heal_host := state.get_card(source.attached_to)
			var heal_hero := state.get_hero(controller)
			if not heal_host or not heal_hero:
				return events
			events.append_array(GameLogic.heal(
				state, heal_host.instance_id, heal_amt, db,
				heal_hero.instance_id))

	return events


# Is the currently looked-at card allowed to be TAKEN? The one gate behind the
# open, the AI's decision and choose_track_placement's re-check, so the three
# can never disagree about what "you may" is being offered for.
#
# Only the `hand` flavour (Gift of the Elven Magi) restricts it: "If it's an
# ABILITY card, you may reveal it and put it into your hand." The match is on
# the parsed CardDef.card_type, so an Instant Ability qualifies (it parses to
# `Ability`) while an Instant ALLY never does. The other two destinations are
# unconditional — Track Humanoids and Gustaf Trueshot may bury or bin anything.
static func track_look_take_allowed(state: GameState, db) -> bool:
	if state.pending_track_look_player == "":
		return false
	if state.pending_track_look_dest != "hand":
		return true
	if db == null:
		return false
	# pending_track_look_card_id is an INSTANCE id (the card is still in the
	# deck), so it has to be resolved to its def before the type is read.
	var inst := state.get_card(state.pending_track_look_card_id)
	if inst == null:
		return false
	var def = db.get_def(inst.card_def_id)
	return def != null and def.card_type == "Ability"


# Entry point: the controller has decided where the looked-at card goes.
# `move_it` true sends it to the pending DESTINATION — the bottom of their deck
# (Track Humanoids), their graveyard (Gustaf Trueshot) or their hand (Gift of
# the Elven Magi); false leaves it exactly where it is (on top — the card never
# left the deck, so "keep" is a no-op). Called directly by the scene, NOT via
# submit_action — like choose_whelp_bounce.
#
# The resolved event deliberately does NOT name the card: this is a "look at",
# so the card is private information and the shared game log must not leak it
# (the same reasoning as It's a Secret to Everybody's `private` reveal-pick).
# Where it WENT is public in the bottom/graveyard flavours — a card arriving in
# a graveyard is open information anyway — so only the identity is withheld.
#
# The `hand` flavour is the exception, and it is the printed text that makes it
# one: "you may REVEAL it and put it into your hand". Taking the card reveals
# it, so THAT is public and the event names it; declining leaves it private and
# names nothing. `revealed` on the event is what the log reads.
static func choose_track_placement(state: GameState, move_it: bool,
		db = null) -> Array[GameEvent]:
	if state.pending_track_look_player == "":
		return []
	var player_id := state.pending_track_look_player
	var card_id   := state.pending_track_look_card_id
	var dest      := state.pending_track_look_dest
	state.pending_track_look_player  = ""
	state.pending_track_look_card_id = ""
	state.pending_track_look_dest    = "bottom"
	var events: Array[GameEvent] = []
	# Re-check that the card is still on top: a mill or a draw could not have
	# happened while this point was open (it hard-blocks priority), but the
	# guard keeps the move honest if a future effect ever resolves in between.
	var deck := state.zones.get(player_id + "_deck") as Zone
	var still_on_top: bool = deck != null and not deck.card_ids.is_empty() \
			and deck.card_ids[0] == card_id
	# Re-check the take gate as well (Gift of the Elven Magi's "if it's an
	# ability card"): the scene only offers the button when it is legal, but a
	# direct caller must not be able to launder a non-ability card into a hand.
	var take_ok := true
	if move_it and dest == "hand":
		var taken := state.get_card(card_id)
		var taken_def = db.get_def(taken.card_def_id) if (db != null and taken != null) else null
		take_ok = taken_def != null and taken_def.card_type == "Ability"
	if move_it and still_on_top and take_ok:
		if dest == "hand":
			# Gift of the Elven Magi. Putting a card into a hand from the DECK is
			# not a DRAW (415.9f) — nothing says the card is drawn — so Brain
			# Freeze's lock never stops it and it can never deck its controller.
			events.append_array(GameLogic.move_card(state, card_id, player_id + "_hand"))
		elif dest == "graveyard":
			# Gustaf Trueshot. Putting a card into a graveyard from the DECK is
			# not a discard and not a destruction — nothing was in play and
			# nothing was in hand — so no on_destroyed trigger and no
			# ally_destroyed log entry: it is a plain zone move (415.9d still
			# sends it to its owner's graveyard, and every card in a player's
			# deck is owned by that player).
			events.append_array(GameLogic.move_card(state, card_id, player_id + "_graveyard"))
		else:
			# move_card appends, so re-adding it to the same zone puts it at the
			# bottom (the Blueleaf Tubers / reveal-pick convention).
			events.append_array(GameLogic.move_card(state, card_id, player_id + "_deck"))
	# "You may REVEAL it and put it into your hand" — taking it is a reveal, so
	# the identity becomes public; every other outcome stays a private look.
	var took: bool = move_it and still_on_top and take_ok
	events.append(GameEvent.track_look_resolved(
			player_id, move_it and take_ok, dest,
			card_id if (took and dest == "hand") else ""))
	return events


# Entry point for the upkeep decision (Rain of Fire: "At the start of your turn,
# pay (4) or destroy Rain of Fire"). `pay` false declines. Called directly by the
# scene, NOT via submit_action — like choose_feral_rage / choose_whelp_bounce.
#
# The point only ever opens when the cost was affordable (see the
# `turn_start_pay_or_destroy` arm), but affordability is re-checked here anyway:
# nothing can resolve while this point holds priority, so the guard is belt and
# braces, and it makes an unaffordable `pay` fall through to the destroy rather
# than silently keeping the card for free.
#
# Declining destroys the card through _destroy_card_trigger, so `on_destroyed`
# triggers and the `ally_destroyed` turn-log entry behave as for any other
# destruction, and the card reaches its OWNER's graveyard (415.9d).
static func choose_upkeep(state: GameState, pay: bool,
		db = null) -> Array[GameEvent]:
	if state.pending_upkeep_player == "":
		return []
	var player_id := state.pending_upkeep_player
	var card_id   := state.pending_upkeep_card_id
	var cost      := state.pending_upkeep_cost
	var kind      := state.pending_upkeep_kind
	var consequence := state.pending_upkeep_consequence
	var target_id   := state.pending_upkeep_target_id
	state.pending_upkeep_player      = ""
	state.pending_upkeep_card_id     = ""
	state.pending_upkeep_cost        = 0
	state.pending_upkeep_kind        = "resources"
	state.pending_upkeep_consequence = "destroy_source"
	state.pending_upkeep_target_id   = ""

	var events: Array[GameEvent] = []
	# Last Stand pays in CARDS. Paying opens the ordinary pending discard (the
	# Mias the Putrid machinery), which hard-blocks priority until the player has
	# picked — WHICH cards go is their choice, made after the decision to pay,
	# and the source survives either way once the cost is committed.
	var affordable: bool = state.cards_in_zone(player_id + "_hand").size() >= cost \
			if kind == "discard" \
			else state.get_available_resources(player_id) >= cost
	if pay and affordable:
		if kind == "discard":
			state.pending_discard_player = player_id
			state.pending_discard_count  = cost
			events.append(GameEvent.discard_choice_opened(player_id, cost, "upkeep"))
		else:
			events.append_array(_pay_resources(state, player_id, cost, db))
		events.append(GameEvent.upkeep_paid(player_id, card_id, cost))
	else:
		# Crippling Poison exhausts the HOST instead of destroying the source —
		# the Poison itself is never at risk, which is why it can ask again every
		# turn. Both branches re-check that the card is still in play (709.2c).
		if consequence == "exhaust_host":
			if state.is_in_play(target_id):
				events.append_array(GameLogic.exhaust_card(state, target_id))
		elif state.is_in_play(card_id):
			events.append_array(_destroy_card_trigger(state, card_id, card_id, db))
		events.append(GameEvent.upkeep_declined(player_id, card_id))
	return events


# Answer Wisp's "you may pay (1). If you do, put Wisp into your hand." offer —
# a direct call, NOT the chain, opened from the trigger's resolution.
#
# "If you do" is 709.2f: the return happens only because the payment did, so an
# unaffordable `pay` falls through to the decline rather than returning the card
# for free (belt and braces — the point hard-blocks priority, so nothing can
# have spent the resources since it opened). The card is re-checked as still
# being in the graveyard for the same reason.
#
# Declining is free and non-destructive, which is what makes this a recurring
# engine rather than an upkeep: the Wisp stays put and asks again next turn.
static func choose_gy_return(state: GameState, pay: bool,
		db = null) -> Array[GameEvent]:
	if state.pending_gy_return_player == "":
		return []
	var player_id := state.pending_gy_return_player
	var card_id   := state.pending_gy_return_card_id
	var cost      := state.pending_gy_return_cost
	state.pending_gy_return_player  = ""
	state.pending_gy_return_card_id = ""
	state.pending_gy_return_cost    = 0

	var events: Array[GameEvent] = []
	var card := state.get_card(card_id)
	var in_gy: bool = card != null and card.zone_id == player_id + "_graveyard"
	if pay and in_gy and state.get_available_resources(player_id) >= cost:
		events.append_array(_pay_resources(state, player_id, cost, db))
		events.append_array(GameLogic.move_card(state, card_id, player_id + "_hand"))
		events.append(GameEvent.gy_return_resolved(player_id, card_id, true))
	else:
		events.append(GameEvent.gy_return_resolved(player_id, card_id, false))
	return events


# ── Forbidden Knowledge (azeroth_124) — the replaced draw ─────────────────────
# "Ongoing: If you would draw a card, choose a card you removed and put it into
# your hand instead." The replacement itself lives in GameLogic.draw_one (the
# one required-draw primitive, so every draw in the game is covered by
# construction); this is the CHOICE it opens — a direct call, NOT the chain,
# with can_submit and pass_priority hard-blocked while it is pending.
#
# The pool is read LIVE here rather than trusted from the snapshot the point
# carried: a card exiled out of the RFG zone, or a copy of Forbidden Knowledge
# destroyed, between the draw and the answer simply drops out of it.
# `card_id` must be one of the candidates — the pick is MANDATORY (the draw was
# already replaced, so there is nothing to decline); an empty pool never opens
# a point at all.
static func get_forbidden_pick_candidates(state: GameState, db) -> Array[String]:
	if state.pending_fk_pick_player == "":
		return []
	return GameLogic.forbidden_pick_candidates(
		state, state.pending_fk_pick_player, db)


static func choose_forbidden_pick(state: GameState, card_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_fk_pick_player == "":
		return []
	var player_id := state.pending_fk_pick_player
	var cands := get_forbidden_pick_candidates(state, db)
	if not (card_id in cands):
		return []
	state.pending_fk_pick_player = ""
	state.pending_fk_pick_ids = []

	var events: Array[GameEvent] = []
	# Put it into your hand INSTEAD of drawing — a replaced draw, not a draw
	# (415.9f), so nothing that watches for drawing sees it.
	events.append_array(GameLogic.move_card(state, card_id, player_id + "_hand"))
	events.append(GameEvent.make("forbidden_pick_resolved",
		{"player": player_id, "card_id": card_id}))

	# Drain the rest of a multi-card draw, one pick at a time. Each queued draw
	# is its own replacement, so it too gets nothing when the pool has run dry.
	while state.pending_fk_pick_remaining > 0:
		state.pending_fk_pick_remaining -= 1
		var next_cands := GameLogic.forbidden_pick_candidates(state, player_id, db)
		if next_cands.is_empty():
			continue
		state.pending_fk_pick_player = player_id
		state.pending_fk_pick_ids = next_cands.duplicate()
		events.append(GameEvent.make("forbidden_pick_opened",
			{"player": player_id, "card_ids": next_cands.duplicate()}))
		break
	return events


# Legal targets for a targeted start-of-turn trigger: every hero and ally in play
# ("target hero or ally"), subject to the standard targeting restrictions (706).
# by_player is the player who will ANNOUNCE this target — Veil of Night's lock
# is scoped to opponents, so a pool asked without it is the pre-Veil pool.
static func get_turn_start_trigger_targets(state: GameState, db,
		by_player: String = "") -> Array[String]:
	var result: Array[String] = []
	for pid in state.players:
		var ps := state.players.get(pid) as PlayerState
		if ps and ps.hero_instance_id != "" \
				and _is_legal_target(state, ps.hero_instance_id, db, false, by_player):
			result.append(ps.hero_instance_id)
		for ally in state.cards_in_zone(pid + "_ally_row"):
			if _is_legal_target(state, ally.instance_id, db, false, by_player):
				result.append(ally.instance_id)
	return result


# ── Play-triggered effects (rule 708.1) ───────────────────────────────────────
#
# The third member of the trigger-queue family, after start-of-turn and combat.
# An ongoing power that watches its own controller PLAYING a card — Spiritual
# Healing: "When you play a Holy ability, your hero heals 2 damage from target
# hero or ally."
#
# TIMING IS THE WHOLE POINT, and it is what makes this a chain link rather than
# an inline effect. Per 412.1a a card is PLAYED when it is announced onto the
# chain, and per 708.1 the effect the trigger creates is added to the chain
# during that same PPP — so it goes on TOP of the card that triggered it and
# therefore RESOLVES FIRST. Two consequences worth holding onto:
#
#   * Play Smite with a Spiritual Healing out and the HEAL happens before the
#     damage, off the one card.
#   * Interrupting the triggering card (Counterspell, 711) does NOT take the
#     trigger with it: the effect exists independently of what created it
#     (707.3), and by then it is a separate link sitting above the dead one.
#
# The chain is NOT empty while this queue drains (the triggering card is still
# on it), which is exactly why it cannot reuse the start-of-turn queue's
# chain-empty drain point — it is advanced as the play is announced, and again
# after each of its own links resolves (see pass_priority).
#
# Everything else is the start-of-turn framework's: entries are
# {card_id, controller, key, args} so the queue carries no per-card knowledge,
# targets are announced through the SHARED choice point
# (pending_trigger_target_player + pending_trigger_kind), and the dispatch is one
# match in _resolve_play_trigger.

# Every play-trigger key, mapped to the card-TYPE gate it applies. The watched
# tag is field 1 of the segment and is matched as a SUBSTRING of the played
# card's subtype/tags — the convention form_break / gy_tag /
# ability_cost_mod_by_tag already use — so "Holy" matches a "Holy Talent" card,
# and Spiritual Healing (itself a Holy Talent ability) therefore triggers any
# OTHER copy in play. That is correct: the card says "a Holy ability", with no
# exclusion.
const PLAY_TRIGGERS := {
	"on_play_ability_heal": {"card_type": "Ability"},
	# Lok'delar: "When you play a <Hunter icon> ability…". Field 1 is a CLASS,
	# not a type-line tag — the first trigger to watch that axis, hence "match".
	"on_play_ability_ranged_atk": {"card_type": "Ability", "match": "class"},
	# Mind Control: "When you play a CARD, destroy Mind Control." The first
	# entry with NO card-type gate at all — an ally, an equipment and an ability
	# all trigger it (rule 412.1; placing a resource is not a play, and neither
	# is completing a quest). It does NOT fire on Mind Control itself: per 703.3
	# a triggered power is active only while its card is face up IN PLAY, and at
	# the moment it is announced the card is still on the chain.
	"on_play_any_destroy_self": {},
}

# Play-trigger keys that announce a target (707.1d).
const TARGETED_PLAY_TRIGGERS := ["on_play_ability_heal"]


# Queue every play trigger the CONTROLLER has in play for a card they just
# announced. Controller-scoped ("when YOU play"), so an opponent's copy never
# fires; read live off the board, so a watcher that arrived this turn counts and
# one that has left does not. Several copies queue several triggers.
static func collect_play_triggers(state: GameState, played_def: CardDef,
		controller: String, db) -> void:
	if not db or not played_def:
		return
	for card in state.cards_in_play(controller):
		var def := state.effective_def(card.instance_id, db)
		if not def or def.effects == "":
			continue
		for seg in def.effects.split("|"):
			var parts: PackedStringArray = seg.strip_edges().split(":")
			var key: String = parts[0].strip_edges()
			if not PLAY_TRIGGERS.has(key):
				continue
			# Field 1 is the watched tag, field 2 on are the effect's own args.
			var tag: String = parts[1].strip_edges() if parts.size() > 1 else ""
			if not _play_trigger_watches(played_def, key, tag):
				continue
			var args: Array = []
			for i in range(2, parts.size()):
				args.append(parts[i].strip_edges())
			state.pending_play_triggers.append({
				"card_id": card.instance_id, "controller": controller,
				"key": key, "args": args,
			})


# Does a played card match a trigger's condition? The card TYPE gate comes from
# the registry ("a Holy ABILITY" — an ally or equipment sharing the tag is not
# one), the tag itself is the substring read described on PLAY_TRIGGERS.
static func _play_trigger_watches(played_def: CardDef, key: String,
		tag: String) -> bool:
	var spec: Dictionary = PLAY_TRIGGERS.get(key, {})
	var want_type: String = str(spec.get("card_type", ""))
	if want_type != "" and played_def.card_type != want_type:
		return false
	if tag == "":
		return true
	# Lok'delar watches the CLASS ICON, not a type-line tag. That is a parsed
	# read, not a substring one: a single-class card stores the full name
	# ("Hunter") while a multi-class card stores abbreviations ("DrHuRo"), and
	# both must count. CardDef owns the format. A card with NO class restriction
	# belongs to no class, so a neutral ability never triggers it.
	if str(spec.get("match", "tag")) == "class":
		return played_def.has_class(tag)
	return tag in played_def.card_subtype or tag in played_def.tags


# Announce the next queued play trigger. Skips any whose source has left play
# (707.1 — a power on a card that is gone never triggers in the first place) and
# any targeted trigger with no legal target (707.1d — the link can't be added at
# all; for the hero-or-ally pool that only happens if every character in play is
# Untargetable). Returns the choice event when a target is needed, the
# announcement events when it isn't, or [] once the queue is empty.
static func advance_play_triggers(state: GameState, db) -> Array[GameEvent]:
	while not state.pending_play_triggers.is_empty():
		var trigger: Dictionary = state.pending_play_triggers[0]
		var source_id: String = trigger.get("card_id", "")
		if not state.is_in_play(source_id):
			state.pending_play_triggers.pop_front()
			continue
		var key: String = trigger.get("key", "")
		if TARGETED_PLAY_TRIGGERS.has(key):
			if get_turn_start_trigger_targets(state, db,
					String(trigger.get("controller", ""))).is_empty():
				state.pending_play_triggers.pop_front()
				continue
			state.pending_trigger_target_player = String(trigger.get("controller", ""))
			state.pending_trigger_kind = "play"
			state.priority_player = state.pending_trigger_target_player
			return [GameEvent.trigger_target_required(
				source_id, state.pending_trigger_target_player, key,
				trigger.get("args", []))]
		state.pending_play_triggers.pop_front()
		return _announce_play_trigger(state, trigger, "")
	return []


# Put a play trigger on the chain as a `resolve_play_trigger` link. Unlike the
# start-of-turn twin this goes on top of a NON-empty chain, which is the point:
# the card that triggered it is directly underneath and resolves after it.
static func _announce_play_trigger(state: GameState, trigger: Dictionary,
		target_id: String) -> Array[GameEvent]:
	var source_id: String = trigger.get("card_id", "")
	var controller: String = trigger.get("controller", "")
	var link := PendingAction.make("resolve_play_trigger", controller, {
		"card_id":   source_id,
		"target_id": target_id,
		"key":       trigger.get("key", ""),
		"args":      trigger.get("args", []),
	})
	state.pending_actions.push_back(link)
	state.consecutive_passes = 0
	# Rule 410.1: whoever adds a link to the chain keeps priority. Unlike the
	# start-of-turn twin (where the ready step hands priority to the turn player)
	# this link is added mid-window by the trigger's controller, who may be the
	# NON-turn player answering with an instant on the opponent's turn.
	state.priority_player = controller
	return [GameEvent.make("action_proposed", {
		"action_type": "resolve_play_trigger",
		"player":      controller,
		"card_id":     source_id,
	})]


# Resolve a play trigger. One dispatch for every "when you play …" effect.
#
# Per 707.3 the SOURCE is not re-checked: destroying the Spiritual Healing in the
# response window does not stop the heal. The TARGET is re-checked (709.2a /
# 706), so one that left play or became Untargetable fizzles the link — but an
# UNDAMAGED target is a legal no-op, not a fizzle (GameLogic.heal emits nothing),
# which is why the link can never fizzle for want of something to do.
static func _resolve_play_trigger(state: GameState, action: PendingAction,
		db = null) -> Array[GameEvent]:
	var target_id: String = action.params.get("target_id", "")
	var key: String       = action.params.get("key", "")
	var args: Array       = action.params.get("args", [])
	var controller: String = action.source_player
	var events: Array[GameEvent] = []
	match key:
		"on_play_ability_heal":
			# "YOUR HERO heals N damage from target hero or ally" — the healer is
			# the controller's hero, read from PlayerState rather than off the
			# source card, which may well be gone by now (707.3).
			if not _is_legal_target(state, target_id, db, false, action.source_player):
				return [GameEvent.make("action_fizzled", {
					"action_type": "resolve_play_trigger",
					"reason": "target_gone",
				})]
			var ps := state.players.get(controller) as PlayerState
			var hero_id: String = ps.hero_instance_id if ps else ""
			var amount: int = int(args[0]) if args.size() > 0 else 0
			if hero_id != "" and amount > 0:
				events.append_array(GameLogic.heal(
					state, target_id, amount, db, hero_id))
		"on_play_any_destroy_self":
			# Mind Control: "When you play a card, destroy Mind Control." The
			# price of the steal, and the whole reason the card is playable at
			# all — control lasts exactly until its controller next plays
			# anything, so a turn spent holding the ally is a turn spent doing
			# nothing else.
			#
			# Mandatory, free, targetless and choiceless, so nothing is
			# announced and 706 is irrelevant; it cannot fizzle for want of a
			# target. Unlike every other play trigger the SOURCE is what the
			# effect acts on, so 707.3 cuts the other way here: a Mind Control
			# already gone when the link resolves has nothing to destroy and the
			# link resolves into nothing (709.2c) — but control reverted anyway,
			# since GameLogic._check_borrowed_control ran on the way out. So
			# answering the attachment in the response window buys the opponent
			# nothing that letting it resolve wouldn't.
			#
			# The destroy goes through _destroy_card_trigger, so on_destroyed
			# triggers and the ally_destroyed turn-log entry behave as for any
			# destruction, the card reaches its OWNER's graveyard (415.9d), and
			# 400.5 detaches it from the host.
			var mc_source: String = action.params.get("card_id", "")
			if state.is_in_play(mc_source):
				events.append_array(
					_destroy_card_trigger(state, mc_source, mc_source, db))
		"on_play_ability_ranged_atk":
			# Lok'delar: "…your Ranged weapons have +1 ATK this turn." Elendril's
			# flip effect reused verbatim — a player-tracked grant applied to
			# Ranged weapons in GameState.get_atk (2b) and cleared at the start of
			# every turn, so "this turn" costs nothing and is correct even when
			# the ability is played on the opponent's turn. Nothing is announced
			# (no target, no choice), so 706 is irrelevant and it can never
			# fizzle; per 707.3 the source is not re-checked, so destroying the
			# stave in the response window does NOT take the bonus back. Grants
			# stack: each qualifying ability played adds another +1, and a second
			# Lok'delar queues its own trigger.
			var rw_ps := state.players.get(controller) as PlayerState
			var rw_amount: int = int(args[0]) if args.size() > 0 else 0
			if rw_ps and rw_amount != 0:
				rw_ps.ranged_weapon_atk_bonus += rw_amount
				events.append(GameEvent.ranged_weapon_bonus_gained(
					controller, rw_amount))
	return events


# ── Combat-step triggered effects (rules 602.1 / 602.3 / 708.1) ───────────────
#
# The combat-step twin of the start-of-turn trigger framework above, and it works
# the same way for the same reason. 602.1 and 602.3 each end with the identical
# sentence: "a priority window … opens. ANY WAITING TRIGGERED EFFECTS ARE ADDED
# TO THE CHAIN, and then the turn player gets priority." So a "when this attacks"
# / "when this defends" power triggers as the step reaches that point, but the
# effect it creates goes on the chain and is RESPONDABLE — it does not resolve
# inline as the step passes through.
#
# The rulebook's own worked example for this is Grunt Baranka (602.3):
#
#   "You attack Grunt Baranka with High Overlord Saurfang. Immediately after the
#    protect point, both powers trigger. Saurfang's effect is added to the chain
#    first because it's your turn, so Baranka's resolves first."
#
# — which only makes sense with both effects on the chain, in 708.1a order, with
# a window in between. That example is why this queue exists at all; before it,
# every combat trigger in the engine resolved inline as a documented deviation.
#
#   attack/defend window opens (flag set, *_window_opened emitted)
#     → _collect_combat_triggers builds the queue in 708.1a order
#     → advance_combat_triggers announces the FRONT trigger onto the chain
#     → normal priority window; either player may respond
#     → link resolves (_resolve_combat_trigger)
#     → chain empties, both pass → pass_priority calls advance_* for the NEXT
#       trigger, and only closes the window once the queue is empty
#
# Draining one at a time (rather than 708.1a's "add every waiting trigger in one
# PPP") matches what the start-of-turn queue already does — see
# data/rules_deviations.md "Start-of-turn trigger order". It preserves the
# example's resolution ORDER (the turn player's trigger is announced first and so
# resolves last only when both are on the chain at once; announced sequentially,
# the turn player's still resolves first) — see data/rules_deviations.md
# "Combat trigger order".
#
# Adding a combat trigger: add the effects key to COMBAT_ATTACK_TRIGGERS (fires
# when the flagged card is the ATTACKER) or COMBAT_DEFEND_TRIGGERS (fires when it
# is the DEFENDER), plus a match arm in _resolve_combat_trigger. It is then
# respondable and 707.3-correct for free. Do NOT resolve a combat trigger inline
# in _resolve_propose_combat / _open_defend_window — that is the bug this
# framework replaced.
#
# NOT part of this framework, deliberately:
#   • The strike points (602.1 / 602.3) and the protect point (602.2). The rules
#     say of each, in so many words, "none of this uses the chain". They are not
#     triggered effects at all.
#   • "You may pay COST" attack points (Windseer Tarus, Windfury Totem). These
#     ARE triggered effects and belong on the chain too, but each carries a
#     direct-call PAYMENT choice with its own UI and AI flow; they stay as they
#     are for now and remain listed in data/rules_deviations.md. (The optional
#     targeted attack-exhaust triggers — Chops / Voss / Gartok — used to be
#     listed here too; they are on the chain now, which is what added the
#     `target` and `optional` fields to the registry.)

# The registry. `moment` is when the power triggers — "attack" (602.1, as the
# combat step starts) or "defend" (602.3, as the defender becomes a defender).
# `scope` is WHICH card carries the power:
#   "self"  — the card in that combat role itself ("when THIS attacks/defends")
#   "board" — any in-play card watching the combat from the side ("when your hero
#             attacks", "when an OPPOSING hero or ally attacks"). The per-key
#             condition then lives in _combat_trigger_watches.
# `target` is the POOL the trigger announces a target from, absent for the
# targetless majority: "character" (any hero or ally) or "armor" (Gartok's
# "target armor"). `optional` marks a "you MAY" trigger, which may be declined at
# the announcement point. Both are read generically — a new targeted or optional
# combat trigger needs no UI and no AI code for either.
const COMBAT_TRIGGERS := {
	# Morik: "When Morik attacks, each player draws a card."
	"on_attack_draw_each_player":                   {"moment": "attack", "scope": "self"},
	# Elithys Firestorm: "When she attacks, she deals 1 fire damage to each
	# other hero and ally."
	"on_attack_damage_each_other":                  {"moment": "attack", "scope": "self"},
	# Berserking: "When your hero attacks, remove all berserk counters…"
	"berserk_atk_on_hero_attack":                   {"moment": "attack", "scope": "board"},
	# Call of the Wild: "When your hero attacks, it deals 1 melee damage to target
	# opposing hero." Berserking's watcher (same condition) with a burn effect.
	"hero_attack_damage_opposing_hero":             {"moment": "attack", "scope": "board"},
	# Donna Calister: "When an opposing hero or ally attacks, ready Donna Calister."
	"ready_on_opposing_attack":                     {"moment": "attack", "scope": "board"},
	# Chops / Voss Treebender: "When [this] attacks, you may exhaust target hero
	# or ally." The engine's first TARGETED and first OPTIONAL combat trigger —
	# everything about both is generic (see `target` / `optional` above), so the
	# pair is a registry entry plus one arm in _resolve_combat_trigger.
	"on_attack_exhaust_target":                     {"moment": "attack", "scope": "self",
		"target": "character", "optional": true},
	# Gartok Skullsplitter: "When [this] attacks, you may exhaust target armor."
	# The same trigger with only the POOL changed, which is exactly what the
	# `target` field is for.
	"on_attack_exhaust_armor":                      {"moment": "attack", "scope": "self",
		"target": "armor", "optional": true},
	# Grunt Baranka: "When Grunt Baranka defends against an ally, destroy her…"
	"on_defend_vs_ally_destroy_self_and_attackers": {"moment": "defend", "scope": "self"},
	# Plagueborn Meatwall: "When he defends against an ally, remove all damage
	# from him, and he deals that much melee damage to each attacking ally."
	"on_defend_vs_ally_reflect_damage":             {"moment": "defend", "scope": "self"},
	# Truesilver Breastplate: "When your hero defends, it heals 1 damage from
	# itself." The defend-side twin of Berserking's board watcher — the source is
	# an equipment in the hero row watching its controller's HERO, not the card
	# in the defending role, so it is scope "board" rather than "self".
	"on_hero_defend_heal":                          {"moment": "defend", "scope": "board"},
	# Sacred Duty: "When your hero protects, it heals 1 damage from itself."
	# Truesilver Breastplate's watcher narrowed by one word — "protects" is
	# strictly narrower than "defends" (602.2 vs 602.3), so a hero that was
	# ATTACKED DIRECTLY does not qualify. Same moment: the protect point settles
	# the defender and _open_defend_window collects the queue immediately after.
	"on_hero_protect_heal":                         {"moment": "defend", "scope": "board"},
	# Maxum Ironbrew: "When Maxum Ironbrew defends, he heals 2 damage from
	# himself." Truesilver Breastplate's heal with the recipient changed from the
	# controller's hero to the SOURCE ITSELF, which is what makes it scope "self"
	# - the card in the defending role IS the card carrying the power. There is no
	# condition beyond that scope ("when he defends", full stop), so unlike Grunt
	# Baranka and Plagueborn Meatwall an attacking HERO triggers it too, and it is
	# deliberately absent from _combat_trigger_watches.
	"on_defend_heal_self":                          {"moment": "defend", "scope": "self"},
}


# Does this card's power actually trigger off the current combat? The trigger
# CONDITION — everything the card text says between "when" and the comma — checked
# once, as the queue is built, which is when the power triggers (708.1). A key
# with no extra condition beyond its scope simply isn't listed here.
static func _combat_trigger_watches(state: GameState, watcher: CardInstance,
		key: String) -> bool:
	var attacker := state.get_card(state.combat_attacker)
	if not attacker:
		return false
	match key:
		# Grunt Baranka: "When [she] defends against an ALLY". An attacking HERO
		# never triggers her — which is the card's real limit, since a hero attack
		# is exactly what a 2/2 Protector otherwise wants to stop.
		"on_defend_vs_ally_destroy_self_and_attackers":
			return _is_ally(state, state.combat_attacker)
		# Plagueborn Meatwall: same "against an ALLY" clause — an attacking hero
		# never triggers the reflect, so the damage stays on him.
		"on_defend_vs_ally_reflect_damage":
			return _is_ally(state, state.combat_attacker)
		# "When YOUR HERO attacks" — the attacker must be this player's own hero.
		"berserk_atk_on_hero_attack", "hero_attack_damage_opposing_hero":
			var ps := state.players.get(watcher.controller) as PlayerState
			return ps != null and ps.hero_instance_id == state.combat_attacker
		# "When an OPPOSING hero or ally attacks" — any attack by the other side.
		"ready_on_opposing_attack":
			return attacker.controller != watcher.controller
		# Truesilver Breastplate: "When YOUR HERO defends" — the defender must be
		# this player's own hero. Per 602.3 the defender is settled after the
		# protect point, so a hero that STEPPED IN as protector counts exactly as
		# one that was attacked directly; a hero that is ATTACKING never does.
		"on_hero_defend_heal":
			var d_ps := state.players.get(watcher.controller) as PlayerState
			return d_ps != null and d_ps.hero_instance_id == state.combat_defender
		# Sacred Duty: "When YOUR HERO PROTECTS" — strictly narrower than
		# Truesilver's "defends". A hero becomes the defender by two routes (602.2
		# stepping in as protector, or having been proposed as the defender at
		# 601.2), and only the FIRST is protecting. `combat_protector` is set in
		# choose_protector exactly when a protector steps in and cleared at every
		# conclusion (the cancelled path included), so reading it is the whole
		# condition — a hero attacked directly heals nothing.
		"on_hero_protect_heal":
			var p_ps := state.players.get(watcher.controller) as PlayerState
			return p_ps != null and p_ps.hero_instance_id != "" \
				and p_ps.hero_instance_id == state.combat_protector
	return true


# Build the queue for one combat moment. Nothing fires here — the powers trigger,
# and the effects they create are announced onto the chain by
# advance_combat_triggers as the window opens (708.1).
#
# Order is 708.1a: the turn player's triggers first, then the opponent's; within
# a player, board order (the same stand-in for "that player chooses the order"
# the start-of-turn queue uses).
static func _collect_combat_triggers(state: GameState, db, moment: String) -> void:
	state.pending_combat_triggers.clear()
	if not db:
		return
	var role_card_id := state.combat_attacker if moment == "attack" else state.combat_defender
	var collected: Array = []
	var ordered_pids: Array = [state.turn_player]
	for pid in state.players:
		if pid != state.turn_player:
			ordered_pids.append(pid)
	for pid in ordered_pids:
		for card in state.cards_in_play(pid):
			var def := state.effective_def(card.instance_id, db)
			if not def or def.effects == "":
				continue
			for entry in def.effects.split("|"):
				var parts := entry.strip_edges().split(":")
				var key := parts[0].strip_edges()
				var spec: Dictionary = COMBAT_TRIGGERS.get(key, {})
				if spec.is_empty() or spec.get("moment", "") != moment:
					continue
				if spec.get("scope", "self") == "self" and card.instance_id != role_card_id:
					# "When THIS attacks/defends" — only the card in that role.
					continue
				if not _combat_trigger_watches(state, card, key):
					continue
				var args: Array = []
				for i in range(1, parts.size()):
					args.append(parts[i].strip_edges())
				collected.append({
					"card_id":    card.instance_id,
					"controller": card.controller,
					"key":        key,
					"args":       args,
				})
	state.pending_combat_triggers = collected


# Announce the next queued combat trigger onto the chain. Skips any whose source
# has left play (707.1 — a power on a card that is gone never triggers) and any
# whose trigger condition no longer holds. A TARGETED trigger stops first for its
# target (707.1d) at the shared trigger-target choice point, which hard-blocks
# can_submit and pass_priority until it is answered; a targeted trigger with no
# legal target is dropped (707.1d / 708.2 — the link can't be added, so the
# effect ceases to exist), which is also why an optional one with an empty pool
# never opens a point that offers nothing but "decline". Returns [] once the
# queue is empty.
static func advance_combat_triggers(state: GameState, db) -> Array[GameEvent]:
	while not state.pending_combat_triggers.is_empty():
		var trigger: Dictionary = state.pending_combat_triggers[0]
		var key: String = trigger.get("key", "")
		if not state.is_in_play(String(trigger.get("card_id", ""))):
			state.pending_combat_triggers.pop_front()
			continue
		var pool_kind := String(COMBAT_TRIGGERS.get(key, {}).get("target", ""))
		if pool_kind != "":
			var controller := String(trigger.get("controller", ""))
			if get_trigger_targets_of_kind(state, db, pool_kind, controller).is_empty():
				state.pending_combat_triggers.pop_front()
				continue
			state.pending_trigger_target_player = controller
			state.pending_trigger_kind          = "combat"
			state.pending_trigger_target_kind   = pool_kind
			state.pending_trigger_optional      = bool(
				COMBAT_TRIGGERS.get(key, {}).get("optional", false))
			# The choice belongs to the trigger's controller, who need not be the
			# turn player (Donna Calister's twin would fire on the other side).
			state.priority_player = controller
			return [GameEvent.trigger_target_required(
				trigger.get("card_id", ""), controller, key,
				trigger.get("args", []))]
		state.pending_combat_triggers.pop_front()
		return _announce_combat_trigger(state, trigger, "", db)
	return []


# Decline the pending target choice of an OPTIONAL trigger ("you may exhaust
# target hero or ally"). The trigger is dropped without a link being added — per
# 707.1 the announcement sequence is abandoned, so nothing of it happens — and
# the queue carries on. Refused for a mandatory trigger, whose only way out of
# the point is to pick a target.
static func decline_trigger_target(state: GameState, db) -> Array[GameEvent]:
	if state.pending_trigger_target_player == "" or not state.pending_trigger_optional:
		return []
	if state.pending_trigger_kind != "combat" or state.pending_combat_triggers.is_empty():
		return []
	state.pending_combat_triggers.pop_front()
	_clear_pending_trigger_target(state)
	var events := advance_combat_triggers(state, db)
	if events.is_empty():
		# Nothing else was waiting, so the window this point was opened inside is
		# simply live again — hand priority back to the turn player (rule 410),
		# which the announcement path does for itself.
		state.consecutive_passes = 0
		state.priority_player    = state.turn_player
	return events


# Clear the shared trigger-target choice point back to its defaults. One place,
# so a new pool kind or flag can't be left set for the next trigger in the queue.
static func _clear_pending_trigger_target(state: GameState) -> void:
	state.pending_trigger_target_player = ""
	state.pending_trigger_target_kind   = "character"
	state.pending_trigger_optional      = false


# The legal targets of whichever trigger is currently awaiting a target — the ONE
# pool read behind the router's target list, its click handler and the AI, so none
# of them needs to know which queue or which trigger opened the point.
static func get_active_trigger_targets(state: GameState, db) -> Array[String]:
	return get_trigger_targets_of_kind(state, db, state.pending_trigger_target_kind,
		state.pending_trigger_target_player)


# A trigger target pool by kind. "character" (the default, and every turn-start
# and play trigger): any hero or ally in play, 706-legal. "armor" (Gartok
# Skullsplitter): every in-play ARMOR card of either player, 706-legal.
static func get_trigger_targets_of_kind(state: GameState, db, kind: String,
		by_player: String) -> Array[String]:
	if kind == "armor":
		var ids: Array[String] = []
		for cid in get_destroy_kind_candidates(state, db, "armor"):
			if _is_legal_target(state, cid, db, false, by_player):
				ids.append(cid)
		return ids
	return get_turn_start_trigger_targets(state, db, by_player)


# Put a combat trigger on the chain as a `resolve_combat_trigger` link and hand
# priority to the turn player (rule 410 / 602.1 / 602.3).
static func _announce_combat_trigger(state: GameState, trigger: Dictionary,
		target_id: String, _db) -> Array[GameEvent]:
	var source_id: String  = trigger.get("card_id", "")
	var controller: String = trigger.get("controller", "")
	var params := {
		"card_id":   source_id,
		"key":       trigger.get("key", ""),
		"args":      trigger.get("args", []),
		"target_id": target_id,
	}
	# 709.2d: what the link needs that isn't re-readable at resolution is captured
	# now. Baranka's "all attacking allies" is deliberately NOT captured — 707.3
	# aside, "attacking" is a live role, and an attacker removed from combat in
	# the response window is no longer attacking anything.
	var link := PendingAction.make("resolve_combat_trigger", controller, params)
	state.pending_actions.push_back(link)
	state.consecutive_passes = 0
	state.priority_player    = state.turn_player   # rule 410
	return [GameEvent.make("action_proposed", {
		"action_type": "resolve_combat_trigger",
		"player":      controller,
		"card_id":     source_id,
	})]


# Resolve a combat trigger. One dispatch for every combat-step triggered effect.
#
# As with start-of-turn triggers, the SOURCE is deliberately not required to still
# be in play (707.3 — an effect exists independently of its source). Killing Morik
# in the response window does not stop the draws. Where a clause is genuinely
# impossible without the source, 709.2c applies: the link resolves and only as
# much as possible happens.
static func _resolve_combat_trigger(state: GameState, action: PendingAction,
		db = null) -> Array[GameEvent]:
	var source_id: String  = action.params.get("card_id", "")
	var key: String        = action.params.get("key", "")
	var args: Array        = action.params.get("args", [])
	var target_id: String  = action.params.get("target_id", "")
	var controller: String = action.source_player
	var events: Array[GameEvent] = []

	match key:
		# Chops / Voss Treebender ("target hero or ally") and Gartok
		# Skullsplitter ("target armor"): "When [this] attacks, you may exhaust
		# [target]." Only the POOL differs, so one arm serves both — the pool was
		# already enforced at announcement and is re-checked here.
		#
		# TIMING is what the card is for, and going on the chain does not change
		# it: the link resolves INSIDE the attack window, which is still before
		# the protect point (602.2), so exhausting a ready Protector denies the
		# protect exactly as it did when this resolved inline. Exhausting the
		# proposed DEFENDER does NOT stop the combat — 601.3 has already passed
		# and exhaustion is not a remove-from-combat effect.
		#
		# Re-checked at resolution (706 / glossary 4217): a target that left play
		# or became Untargetable in the response window fizzles the exhaust, and
		# one that was READIED meanwhile is simply exhausted again (a no-op on an
		# already-exhausted target, which is legal and not a reason to withhold
		# it). Per 707.3 the SOURCE is not re-checked — killing Voss in the
		# window does not stop the exhaust, which is the whole gain from putting
		# it on the chain.
		"on_attack_exhaust_target", "on_attack_exhaust_armor":
			var pool_kind := String(COMBAT_TRIGGERS.get(key, {}).get("target", ""))
			if target_id != "" and target_id in get_trigger_targets_of_kind(
					state, db, pool_kind, controller):
				events.append_array(GameLogic.exhaust_card(state, target_id))
				events.append(GameEvent.attack_exhaust_resolved(
					controller, source_id, target_id))

		# Morik: "When Morik attacks, each player draws a card." Draws go in turn
		# order — the attacker's controller first, then the opponent — through
		# GameLogic.draw_one, so the decked rule (410.6b) applies to this forced
		# draw like any other.
		"on_attack_draw_each_player":
			var amount := int(args[0]) if args.size() > 0 else 1
			if amount <= 0:
				return events
			for pid in [controller, _other_player(state, controller)]:
				if pid == "":
					continue
				for _i in range(amount):
					events.append_array(_draw_one(state, pid, db))

		# Elithys Firestorm: "When Elithys Firestorm attacks, she deals 1 fire
		# damage to each other hero and ally." Morik's on-attack trigger with a
		# board sweep instead of a draw, and Ramstein's deal_damage_aoe_all with
		# the SOURCE excluded — "each OTHER hero and ally", so everything in play
		# but herself, the controller's own hero and allies included and the
		# defender among them. Non-targeted and symmetric, so nothing is
		# announced and 706 Untargetable is irrelevant.
		#
		# The board is read LIVE at resolution (an ally that arrived in the
		# response window is hit, one that left is not), controller's side first
		# so sequential armor prevention points are deterministic. The source is
		# the ALLY, so the packets are NOT tagged from_ability (no Chromatic
		# Cloak) and World in Flames' fire doubling — which keys on the hero
		# being the source — does not see them either; they carry the segment's
		# dmg_type and go through defer_packets, so armor prevention opens
		# normally. Per 707.3 killing her in the response window does not stop
		# the burn, and by then she is simply not in play to be excluded.
		"on_attack_damage_each_other":
			var each_amount := int(args[0]) if args.size() > 0 else 1
			var each_type   := String(args[1]) if args.size() > 1 else ""
			if each_amount > 0:
				var each_packets: Array = []
				for pid in [controller, _other_player(state, controller)]:
					if pid == "":
						continue
					var each_ps := state.players.get(pid) as PlayerState
					if each_ps and each_ps.hero_instance_id != "" \
							and each_ps.hero_instance_id != source_id:
						each_packets.append({"source": source_id,
							"target": each_ps.hero_instance_id,
							"amount": each_amount, "dmg_type": each_type})
					for each_ally in state.cards_in_zone(pid + "_ally_row"):
						if each_ally.instance_id == source_id:
							continue   # "each OTHER hero and ally"
						each_packets.append({"source": source_id,
							"target": each_ally.instance_id,
							"amount": each_amount, "dmg_type": each_type})
				events.append_array(defer_packets(state, db, each_packets))

		# Berserking: "remove all berserk counters from Berserking. Your hero has
		# +1 ATK this combat for each counter you removed." The counters are read
		# at RESOLUTION (709.2b) — damage dealt to the hero in the response window
		# adds a counter that this link then cashes in. `combat_atk_bonus` is
		# cleared with the combat step, so the grant lasts exactly "this combat".
		"berserk_atk_on_hero_attack":
			var per := int(args[0]) if args.size() > 0 else 1
			var berserk_src := state.get_card(source_id)
			var ps := state.players.get(controller) as PlayerState
			if per > 0 and berserk_src and ps and ps.hero_instance_id != "":
				var removed := int(berserk_src.counters.get("berserk", 0))
				if removed > 0:
					berserk_src.counters.erase("berserk")
					events.append(GameEvent.counter_changed(
						source_id, "berserk", removed, 0))
					state.combat_atk_bonus[ps.hero_instance_id] = \
						int(state.combat_atk_bonus.get(ps.hero_instance_id, 0)) \
						+ per * removed

		# Call of the Wild: "When your hero attacks, it deals 1 melee damage to
		# target opposing hero." "Target opposing hero" is auto-chosen — a duel has
		# exactly one (same deviation as "target opponent"). It is still a real
		# target, so 706 is checked at resolution: an Untargetable or Veil-locked
		# hero fizzles it. The HERO deals it, tagged from_ability (an ongoing
		# Ability's power — Chromatic Cloak applies), through defer_packets.
		"hero_attack_damage_opposing_hero":
			var cw_amount := int(args[0]) if args.size() > 0 else 1
			var cw_type   := String(args[1]) if args.size() > 1 else "melee"
			var cw_ps  := state.players.get(controller) as PlayerState
			var cw_opp := state.players.get(_other_player(state, controller)) as PlayerState
			if cw_amount > 0 and cw_ps and cw_opp and cw_ps.hero_instance_id != "" \
					and cw_opp.hero_instance_id != "" \
					and _is_legal_target(state, cw_opp.hero_instance_id, db, false, controller):
				events.append_array(defer_packets(state, db, [{
					"source": cw_ps.hero_instance_id,
					"target": cw_opp.hero_instance_id,
					"amount": cw_amount, "dmg_type": cw_type,
					"from_ability": true}]))

		# Donna Calister: "When an opposing hero or ally attacks, ready Donna
		# Calister." Resolves during the ATTACK window, which closes before the
		# protect point (602.2) — so she is ready in time to protect this same
		# combat, which is the entire point of the card.
		"ready_on_opposing_attack":
			if state.is_in_play(source_id):
				events.append_array(GameLogic.ready_card(state, source_id))

		# Grunt Baranka: "When Grunt Baranka defends against an ally, destroy her.
		# If you do, destroy all attacking allies."
		#
		# 709.2f is the whole card: "destroy her" is an ACTION, and the following
		# "if you do" sentence checks whether that action was actually performed.
		# The rulebook's example is Dramla Lifebender, whose replacement effect
		# removes her from the game instead of destroying her — "Baranka's 'if you
		# do' is not satisfied, and so the attacking ally is not destroyed." So the
		# rider is gated on a real card_destroyed event for her, not on her merely
		# being gone: a replaced destruction, or a Baranka already killed in the
		# response window, both leave the attackers alive.
		"on_defend_vs_ally_destroy_self_and_attackers":
			if not state.is_in_play(source_id):
				return events   # 709.2c — the destroy can't happen, so neither can the rider
			var destroy_events := _destroy_card_trigger(state, source_id, source_id, db)
			events.append_array(destroy_events)
			var destroyed := false
			for ev in destroy_events:
				if ev.event_type == "card_destroyed" \
						and String(ev.payload.get("card", "")) == source_id:
					destroyed = true
					break
			if not destroyed:
				return events
			# "All attacking allies" — read LIVE at resolution, so an attacker
			# removed from combat or already dead in the response window is not
			# destroyed. One attacker per combat in this engine's combat model.
			for attacker_id in _attacking_ally_ids(state):
				events.append_array(_destroy_card_trigger(state, attacker_id, source_id, db))

		# Plagueborn Meatwall: "When Plagueborn Meatwall defends against an ally,
		# remove all damage from Plagueborn Meatwall, and he deals that much melee
		# damage to each attacking ally."
		#
		# Two clauses, and the SECOND is measured by the FIRST: X is the damage
		# actually REMOVED, read at resolution (709.2b) — so damage he took in the
		# response window counts, and an undamaged Meatwall reflects nothing at
		# all (408.2a: a packet of 0 or less is never created). Removing damage IS
		# healing per 407.1, so it goes through GameLogic.heal — the one choke
		# point — and a "can't be healed" lock (Mortal Strike) therefore removes
		# nothing and leaves X at 0. See data/rules_deviations.md "Plagueborn
		# Meatwall".
		#
		# The whole thing resolves DURING the defend window, before the combat
		# conclusion — that is what the chain placement of a 602.3 trigger means,
		# and it is the card: an attacker killed by the reflect is gone by the
		# time the conclusion runs, which then cancels under 603.1b and deals no
		# damage in either direction.
		"on_defend_vs_ally_reflect_damage":
			if not state.is_in_play(source_id):
				return events   # 709.2c — no damage to remove, so nothing to deal
			var mw_card := state.get_card(source_id)
			var mw_before: int = mw_card.damage_taken
			events.append_array(GameLogic.heal(state, source_id, mw_before, db, source_id))
			var mw_removed: int = mw_before - mw_card.damage_taken
			if mw_removed <= 0:
				return events
			# "Each attacking ally" — read LIVE at resolution, so an attacker
			# removed from combat or already dead in the response window takes
			# nothing. One attacker per combat in this engine's combat model.
			var mw_type: String = args[0] if args.size() > 0 else "melee"
			var mw_packets: Array = []
			for attacker_id in _attacking_ally_ids(state):
				mw_packets.append({
					"source": source_id, "target": attacker_id,
					"amount": mw_removed, "dmg_type": mw_type,
				})
			if not mw_packets.is_empty():
				events.append_array(defer_packets(state, db, mw_packets))

		# Truesilver Breastplate: "When your hero defends, it heals 1 damage from
		# itself." A 602.3 trigger like the two above, so the heal resolves INSIDE
		# the defend window — before the combat conclusion, not after it. That
		# ordering is the card: the point of healing is to survive the hit that is
		# about to land, and it means the heal is capped by damage the hero was
		# already carrying, never by the damage it is about to take.
		#
		# "YOUR hero" is the LINK's controller (pinned at announcement), and the
		# hero is re-read from PlayerState rather than from the source card, so
		# an equipment destroyed in the response window still heals — per 707.3
		# the source is not re-checked. The hero itself is checked: an undamaged
		# hero is a legal no-op (GameLogic.heal emits nothing), and a "can't be
		# healed" lock (Mortal Strike) empties it, since heal is the one choke
		# point every heal in the game goes through.
		"on_hero_defend_heal":
			var ts_amount := int(args[0]) if args.size() > 0 else 1
			var ts_ps := state.players.get(controller) as PlayerState
			if ts_amount > 0 and ts_ps and ts_ps.hero_instance_id != "" \
					and state.is_in_play(ts_ps.hero_instance_id):
				# "IT heals 1 damage from itself" — the HERO is the healer, not
				# the breastplate, so the hero is the source (hero_heal_bonus).
				events.append_array(GameLogic.heal(
					state, ts_ps.hero_instance_id, ts_amount, db,
					ts_ps.hero_instance_id))
		# Sacred Duty: identical heal, only the trigger CONDITION differs (see
		# _combat_trigger_watches). Same timing consequence as Truesilver's: the
		# link resolves INSIDE the defend window, before the conclusion, so the
		# heal is capped by damage the hero was already carrying and never by the
		# hit it is about to take from the attack it just stepped in front of.
		# Per 707.3 the source is not re-checked — destroying Sacred Duty in the
		# response window does not stop the heal — which is why the hero is re-read
		# from PlayerState rather than off the source card.
		"on_hero_protect_heal":
			var sd_amount := int(args[0]) if args.size() > 0 else 1
			var sd_ps := state.players.get(controller) as PlayerState
			if sd_amount > 0 and sd_ps and sd_ps.hero_instance_id != "" \
					and state.is_in_play(sd_ps.hero_instance_id):
				# "it heals 1 damage from itself" — the HERO heals, so it is the
				# source (hero_heal_bonus).
				events.append_array(GameLogic.heal(
					state, sd_ps.hero_instance_id, sd_amount, db,
					sd_ps.hero_instance_id))
		# Maxum Ironbrew: "When Maxum Ironbrew defends, he heals 2 damage from
		# himself." Truesilver's heal aimed at the SOURCE instead of at the hero, so
		# the two differ only in who is healed - and that is what makes 707.3 bite
		# the other way here. Truesilver re-reads the hero from PlayerState precisely
		# BECAUSE its source may be gone; this card's source IS the recipient, so a
		# Maxum killed in the response window has nothing left to heal and the link
		# resolves into nothing (709.2c - as much as possible happens).
		#
		# The timing is the card's real limit, and it is inherited whole: the link
		# resolves INSIDE the defend window, and per 602.3 the combat concludes only
		# as that window CLOSES, so the heal lands strictly BEFORE combat damage
		# (603.1). It is therefore capped by damage he was ALREADY carrying and can
		# never soak the hit he is about to take - an undamaged Maxum heals nothing.
		# An undamaged recipient is a legal no-op (GameLogic.heal emits nothing) and
		# a "can't be healed" lock (Mortal Strike) empties it, heal being the one
		# choke point every heal in the game goes through.
		"on_defend_heal_self":
			var mx_amount := int(args[0]) if args.size() > 0 else 1
			if mx_amount > 0 and state.is_in_play(source_id):
				events.append_array(GameLogic.heal(
					state, source_id, mx_amount, db, source_id))

	return events


# Every ally currently ATTACKING (602.3b). The engine's combat model has a single
# attacker, so this is at most one card — it is a list because the cards that read
# it say "all attacking allies", and a future multi-attacker model changes only
# this function.
static func _attacking_ally_ids(state: GameState) -> Array[String]:
	var result: Array[String] = []
	if state.combat_attacker != "" and state.is_in_play(state.combat_attacker) \
			and _is_ally(state, state.combat_attacker):
		result.append(state.combat_attacker)
	return result


# ── Helpers ────────────────────────────────────────────────────────────────────

static func _other_player(state: GameState, player_id: String) -> String:
	for pid in state.players:
		if pid != player_id:
			return pid
	return player_id


# Controller of the source card of the pending enters-play effect.
# Falls back to the turn player if the source card can't be resolved.
static func _pending_effect_controller(state: GameState) -> String:
	var src := state.get_card(state.pending_enter_play_effect.get("card_id", ""))
	return src.controller if src else state.turn_player


# Public probe for the UI: who owes the pending enters-play target choice.
static func pending_enter_play_controller(state: GameState) -> String:
	if state.pending_enter_play_effect.is_empty():
		return ""
	return _pending_effect_controller(state)


# Fire any "on_destroyed" effects declared in the card's effects string.
# Called AFTER the card has already moved to the graveyard (rule 703.3c).
# Format: on_destroyed:deal_damage_aoe:AMOUNT:DMG_TYPE:opposing
# `lost_powers` must be sampled by the CALLER, before the destroy: a host
# leaving play takes its attachments with it (400.5), so by the time this runs
# the Polymorph that blanked the card is already gone and `has_lost_powers`
# would answer about a card that no longer exists. The trigger condition is
# evaluated while the card is still in play, where its text box is blank
# (700.3), so a polymorphed Boneshanks destroys nothing.
static func _fire_on_destroyed(state: GameState, card_id: String, db,
		lost_powers: bool = false) -> Array[GameEvent]:
	if not db or lost_powers:
		return []
	var card := state.get_card(card_id)
	if not card:
		return []
	var def := db.get_def(card.card_def_id) as CardDef
	if not def or def.effects == "":
		return []

	var events: Array[GameEvent] = []
	for segment in def.effects.split("|"):
		var parts := segment.split(":")
		if parts[0] != "on_destroyed":
			continue
		if parts.size() < 2:
			continue
		match parts[1]:
			"deal_damage_aoe":
				# on_destroyed:deal_damage_aoe:AMOUNT:DMG_TYPE:opposing
				# Packets go through the prevention machinery (717.2c) — the
				# opposing hero's controller may exhaust DEF armor first.
				# recursive_destroy=false: no recursive on_destroyed for AoE
				# secondary kills.
				var amount := int(parts[2]) if parts.size() > 2 else 1
				var opp    := _other_player(state, card.controller)
				var packets: Array = []
				var opp_ps := state.players.get(opp) as PlayerState
				if opp_ps and opp_ps.hero_instance_id != "":
					packets.append({"source": card_id,
						"target": opp_ps.hero_instance_id, "amount": amount})
				for ally in state.cards_in_zone(opp + "_ally_row"):
					packets.append({"source": card_id,
						"target": ally.instance_id, "amount": amount})
				events.append_array(defer_packets(state, db, packets, "", false))
			"return_self_to_hand":
				# ── Masten Everspirit (azeroth_250) ────────────────────────────
				# "When Masten Everspirit is destroyed, you may put him from your
				# graveyard into your hand."
				#
				# Reuses Wisp's graveyard-return point WHOLE (pending_gy_return_*
				# -> choose_gy_return), at cost 0 — the two cards ask the player
				# the same question about the same card in the same zone, so they
				# share the direct-call point, its hard block on can_submit /
				# pass_priority, its UI and its AI hook. What differs is only the
				# TRIGGER: Wisp's is a start-of-turn trigger that recurs every
				# turn, this one fires once, on the destruction.
				#
				# It works because _fire_on_destroyed runs AFTER the card has
				# reached the graveyard (rule 703), so "from your graveyard" is
				# already true. Optional ("you may"), so it is a yes/no point and
				# not an inline effect; a decline simply leaves him in the
				# graveyard, where ordinary recursion can still find him.
				#
				# NOT the chain, and nothing is announced — no target, no cost —
				# so 706 is irrelevant and it cannot fizzle. "Your graveyard" is
				# the card's OWNER's, which is the only graveyard it can be in
				# (415.9d), so a Masten that changed control still comes back to
				# the player who owns him.
				var mm_owner := card.owner if card.owner != "" else card.controller
				if state.pending_gy_return_player == "" \
						and card.zone_id == mm_owner + "_graveyard":
					state.pending_gy_return_player  = mm_owner
					state.pending_gy_return_card_id = card_id
					state.pending_gy_return_cost    = 0
					events.append(GameEvent.gy_return_opened(mm_owner, card_id, 0))
			"destroy_target":
				# on_destroyed:destroy_target:ally (Boneshanks: "When [this] is
				# destroyed, destroy target ally."). Mandatory targeted death
				# trigger: queue it and open the choice for the destroyed card's
				# controller (a direct-call choice, like a totem trigger — NOT the
				# chain). If no ally is in play there is no legal target, so the
				# trigger does nothing. The chosen ally is destroyed in
				# choose_death_target(); chained deaths queue behind it.
				if not get_death_trigger_targets(state, db, "destroy_target").is_empty():
					state.pending_death_triggers.append({
						"card_id": card_id, "controller": card.controller,
						"key": "destroy_target", "args": parts.slice(2)})
					events.append_array(_open_next_death_trigger(state, db))
			"deal_damage_hero_per_hand":
				# on_destroyed:deal_damage_hero_per_hand:AMOUNT:DMG_TYPE (Vexra
				# Darkfall: "When Vexra Darkfall is destroyed, she deals 1 arcane
				# damage to target hero for each card in its controller's hand.")
				# Boneshanks' mandatory targeted death trigger with a HERO pool and
				# a damage effect — the amount is counted at RESOLUTION, off the
				# chosen hero's controller's hand, so a card played or drawn
				# between the death and the pick changes it.
				if not get_death_trigger_targets(state, db, "deal_damage_hero_per_hand").is_empty():
					state.pending_death_triggers.append({
						"card_id": card_id, "controller": card.controller,
						"key": "deal_damage_hero_per_hand", "args": parts.slice(2)})
					events.append_array(_open_next_death_trigger(state, db))
			"deal_damage_to_target":
				# on_destroyed:deal_damage_to_target:AMOUNT:DMG_TYPE (Erytheis:
				# "When Erytheis is destroyed, she deals 1 arcane damage to
				# target hero or ally."). Vexra Darkfall's death burn with the
				# pool widened from heroes to the generic hero-or-ally one and
				# the amount made FLAT — nothing is counted at resolution, so
				# unlike hers it can never resolve for 0. A hero is always in
				# play, so the pool is never empty and the trigger can't fizzle
				# for want of a target; either party's characters are legal
				# ("target hero or ally", no "opposing" clause), so a controller
				# may be forced to point it at their own board.
				if not get_death_trigger_targets(state, db, "deal_damage_to_target").is_empty():
					state.pending_death_triggers.append({
						"card_id": card_id, "controller": card.controller,
						"key": "deal_damage_to_target", "args": parts.slice(2)})
					events.append_array(_open_next_death_trigger(state, db))
			"pay_return_hand":
				# on_destroyed:pay_return_hand:COST (Bear Form / Cat Form): the
				# controller may pay COST to return the destroyed card from the
				# graveyard to hand. Opens a direct-call choice point
				# (choose_form_return) — skipped when unaffordable or another
				# return choice is already open (can't happen with Form (1)
				# uniqueness, but guard anyway).
				var return_cost := int(parts[2]) if parts.size() > 2 else 2
				if state.pending_form_return_player == "" \
						and state.get_available_resources(card.controller) >= return_cost:
					state.pending_form_return_player  = card.controller
					state.pending_form_return_card_id = card_id
					state.pending_form_return_cost    = return_cost
					events.append(GameEvent.form_return_opened(
						card.controller, card_id, return_cost))
	return events


# Peek the front queued death trigger and mark its controller as the player who
# must pick a target ally. Returns the death_target_required event, or [] (and
# clears the marker) when the queue is empty or no legal target remains.
static func _open_next_death_trigger(state: GameState, db) -> Array[GameEvent]:
	# Only open one at a time; a choice is already active.
	if state.pending_death_target_player != "":
		return []
	while not state.pending_death_triggers.is_empty():
		var trigger: Dictionary = state.pending_death_triggers[0]
		# Each queued trigger has its OWN pool (Boneshanks targets an ally,
		# Vexra Darkfall a hero), so one that has run out of legal targets
		# fizzles on its own and the rest of the queue carries on.
		if get_death_trigger_targets(state, db,
				str(trigger.get("key", "destroy_target"))).is_empty():
			state.pending_death_triggers.pop_front()
			continue
		state.pending_death_target_player = trigger.get("controller", "")
		return [GameEvent.death_target_required(
			trigger.get("card_id", ""), trigger.get("controller", ""))]
	state.pending_death_target_player = ""
	return []


# Re-check the pool of the death trigger that is CURRENTLY awaiting a pick, and
# fizzle it when nothing legal is left (706.2 / glossary 4217 — a target that
# left play takes the announcement with it).
#
# The open/fizzle test in _fire_on_destroyed happens at QUEUE time, and targets
# can leave play AFTERWARDS without anything re-asking: the destruction that
# fired the trigger is often one of several landing together (combat's
# simultaneous packets, an AoE, a chain of death triggers), and each is destroyed
# in its own step. So a Boneshanks that dies alongside the board's last other
# ally queues a trigger with a legal pool and then has none, which left the
# choice point open with nothing to click — a hard stall, since it hard-blocks
# can_submit and pass_priority.
#
# Called from the priority gate (the leading drain in pass_priority, so a stuck
# point clears itself before the pass is even judged) and from the scene right
# before it prompts. Returns the death_target_required event for whichever
# trigger is open after the sweep, or [] when the queue has emptied.
static func revalidate_death_trigger(state: GameState, db) -> Array[GameEvent]:
	if state.pending_death_target_player == "":
		return []
	if state.pending_death_triggers.is_empty():
		state.pending_death_target_player = ""
		return []
	var trigger: Dictionary = state.pending_death_triggers[0]
	if not get_death_trigger_targets(state, db,
			str(trigger.get("key", "destroy_target")),
			state.pending_death_target_player).is_empty():
		return []
	# The front trigger has run out of legal targets: drop it and let
	# _open_next_death_trigger either open the next one or clear the marker.
	state.pending_death_triggers.pop_front()
	state.pending_death_target_player = ""
	var out := _open_next_death_trigger(state, db)
	out.append_array(drain_plague_queue(state, db))
	return out


# Resolve the active death trigger (Boneshanks): destroy the chosen ally, then
# open the next queued trigger (if any). target_id must be a legal ally in play.
# Direct call — no chain, no priority pass. A chained death (destroying another
# Boneshanks) queues behind this one.
static func choose_death_target(state: GameState, target_id: String, db) -> Array[GameEvent]:
	if state.pending_death_target_player == "" or state.pending_death_triggers.is_empty():
		return []
	var trigger: Dictionary = state.pending_death_triggers.pop_front()
	var source_id: String = trigger.get("card_id", "")
	var key: String = str(trigger.get("key", "destroy_target"))
	var args: PackedStringArray = trigger.get("args", PackedStringArray())
	var chooser: String = state.pending_death_target_player
	state.pending_death_target_player = ""
	var events: Array[GameEvent] = []
	match key:
		"deal_damage_to_target":
			# Erytheis: "she deals AMOUNT damage to target hero or ally." 706
			# re-check first (a target that left play or became Untargetable
			# after the pick was offered fizzles the burn), then a FLAT packet —
			# nothing is read at resolution, so unlike Vexra's it can't shrink.
			# The source is the ALLY, so the packet is not tagged from_ability
			# (no Chromatic Cloak) and World in Flames' fire doubling doesn't see
			# it either; it carries the segment's dmg_type and goes through
			# defer_packets, so armor prevention opens normally.
			if _is_legal_target(state, target_id, db, false, chooser) \
					and _is_hero_or_ally(state, target_id, db):
				var flat := int(args[0]) if args.size() > 0 else 1
				var flat_type := str(args[1]) if args.size() > 1 else ""
				if flat > 0:
					events.append_array(defer_packets(state, db, [{
						"source": source_id, "target": target_id,
						"amount": flat, "dmg_type": flat_type,
					}], "", false))
		"deal_damage_hero_per_hand":
			# Vexra Darkfall: "she deals AMOUNT damage to target hero for each
			# card in its controller's hand." 706 re-check first (a hero can't
			# leave play, but it CAN become Untargetable after the pick was
			# offered), then count the hand at RESOLUTION — an empty hand means
			# the trigger resolves and deals nothing. "Its controller" is the
			# TARGET hero's controller, so aiming this at your own hero burns you
			# for your own hand size. The source is Vexra, an ally, so the packet
			# is not tagged from_ability; it goes through defer_packets, so armor
			# prevention opens normally.
			if _is_legal_target(state, target_id, db, false, chooser) \
					and _is_hero(state, target_id):
				var per := int(args[0]) if args.size() > 0 else 1
				var dmg_type := str(args[1]) if args.size() > 1 else ""
				var victim := state.get_card(target_id)
				var hand_size := state.cards_in_zone(victim.controller + "_hand").size()
				var total := per * hand_size
				if total > 0:
					events.append_array(defer_packets(state, db, [{
						"source": source_id, "target": target_id,
						"amount": total, "dmg_type": dmg_type,
					}], "", false))
		_:
			# 706 re-check: the target must still be a legal ally in play.
			if _is_legal_target(state, target_id, db, false, chooser) \
					and _is_ally(state, target_id):
				events.append_array(_destroy_card_trigger(state, target_id, source_id, db))
	# Open the next queued death trigger, if any (may have been added by the
	# destruction above) — and once none is left, resume anything that paused
	# for this choice (A New Plague's per-player sacrifice queue).
	events.append_array(_open_next_death_trigger(state, db))
	events.append_array(drain_plague_queue(state, db))
	return events


# Legal targets for a death-triggered "destroy target ally" effect: every ally
# in play (either party), subject to the standard targeting restrictions.
static func get_enter_play_ready_targets(state: GameState, db, max_cost: int) -> Array[String]:
	var result: Array[String] = []
	for tid in get_death_target_targets(state, db):
		var t := state.get_card(tid)
		if t and printed_cost(db.get_def(t.card_def_id) as CardDef) <= max_cost:
			result.append(tid)
	return result


static func get_death_target_targets(state: GameState, db,
		by_player: String = "") -> Array[String]:
	var result: Array[String] = []
	for pid in state.players:
		for ally in state.cards_in_zone(pid + "_ally_row"):
			if _is_legal_target(state, ally.instance_id, db, false, by_player):
				result.append(ally.instance_id)
	return result


# Legal targets for a queued death trigger, by effect key. Boneshanks targets an
# ally, Vexra Darkfall a hero ("target hero", either player's — a controller may
# be forced to point it at their own). One dispatcher so the queue carries no
# per-card knowledge and every caller — the open/fizzle check, the resolution
# re-check, the router's target list and the AI — asks the same question.
static func get_death_trigger_targets(state: GameState, db, key: String,
		by_player: String = "") -> Array[String]:
	if key == "deal_damage_to_target":
		# Erytheis: "target hero or ally", either party's. A hero is always in
		# play, so this pool is never empty and the trigger never fizzles for
		# want of a target.
		var chars: Array[String] = []
		for pid in state.players:
			var cps := state.players.get(pid) as PlayerState
			if cps and cps.hero_instance_id != "" \
					and state.is_in_play(cps.hero_instance_id) \
					and _is_legal_target(state, cps.hero_instance_id, db, false, by_player):
				chars.append(cps.hero_instance_id)
			for ally in state.cards_in_zone(pid + "_ally_row"):
				if _is_legal_target(state, ally.instance_id, db, false, by_player):
					chars.append(ally.instance_id)
		return chars
	if key == "deal_damage_hero_per_hand":
		var heroes: Array[String] = []
		for pid in state.players:
			var ps := state.players.get(pid) as PlayerState
			if ps and ps.hero_instance_id != "" \
					and state.is_in_play(ps.hero_instance_id) \
					and _is_legal_target(state, ps.hero_instance_id, db, false, by_player):
				heroes.append(ps.hero_instance_id)
		return heroes
	return get_death_target_targets(state, db, by_player)


# The pool of the death trigger that is CURRENTLY awaiting a pick — what the UI
# highlights and the AI chooses from. [] when no death choice is open.
static func get_active_death_target_targets(state: GameState, db) -> Array[String]:
	if state.pending_death_triggers.is_empty():
		return []
	var trigger: Dictionary = state.pending_death_triggers[0]
	return get_death_trigger_targets(state, db,
		str(trigger.get("key", "destroy_target")),
		state.pending_death_target_player)


# Wrapper: check_destroyed + on_destroyed trigger if the card actually died.
static func _check_destroyed_trigger(state: GameState, card_id: String,
		source_id: String, db) -> Array[GameEvent]:
	var card := state.get_card(card_id)
	var controller := card.controller if card else ""
	var blanked := state.has_lost_powers(card_id, db)
	var events := GameLogic.check_destroyed(state, card_id, source_id, db)
	for e in events:
		if e.event_type == "card_destroyed" and e.payload.get("card", "") == card_id:
			events.append_array(_fire_on_destroyed(state, card_id, db, blanked))
			if controller != "":
				events.append_array(_check_aura_loss_deaths(state, controller, card_id, db))
			break
		if e.event_type == "destroy_replaced" and e.payload.get("card_id", "") == card_id:
			if controller != "":
				events.append_array(_check_aura_loss_deaths(state, controller, card_id, db))
			break
	events.append_array(_fire_recombobulation(state, db))
	events.append_array(_fire_circle_of_life(state, db))
	events.append_array(_fire_shadow_bolt(state, db))
	events.append_array(_fire_corruption(state, db))
	return events


# When a card leaves play, any max-health aura it granted (party_health_aura,
# pet_atk_health_aura, ...) disappears immediately. Allies that were only
# alive because of that bonus must die now (rule 118.4/704 state-based death),
# not survive until the next damage event. Re-checks the departed card's own
# controller's board for anyone now at 0 or fewer effective health.
static func _check_aura_loss_deaths(state: GameState, controller: String,
		source_id: String, db) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	for card in state.cards_in_zone(controller + "_ally_row"):
		if state.get_current_hp(card.instance_id, db) <= 0:
			events.append_array(_check_destroyed_trigger(state, card.instance_id, source_id, db))
	# The HERO can be the one that only survived on a max-health aura (Last
	# Stand's +20), and losing it ends the game — see _hero_state_based_death.
	events.append_array(_hero_state_based_death(state, controller, db))
	return events


# Wrapper: destroy_card always fires on_destroyed (explicit removal effect).
# Heroes are a special case — an explicit destroy effect on a hero ends the game
# (that hero's controller loses) and the hero does NOT move to the graveyard.
static func _destroy_card_trigger(state: GameState, card_id: String,
		source_id: String, db, by_game: bool = false) -> Array[GameEvent]:
	var card := state.get_card(card_id)
	if card and state.is_in_play(card_id) and db:
		var cdef := db.get_def(card.card_def_id) as CardDef
		if cdef and cdef.card_type == "Hero":
			var loser := card.controller
			var winner := "p2" if loser == "p1" else "p1"
			return [GameEvent.game_over(winner, loser)]
	var controller := card.controller if card else ""
	var blanked2 := state.has_lost_powers(card_id, db)
	var events := GameLogic.destroy_card(state, card_id, source_id, db, by_game)
	var was_destroyed := false
	for e in events:
		if e.event_type == "card_destroyed" and e.payload.get("card", "") == card_id:
			was_destroyed = true
			break
	if was_destroyed:
		events.append_array(_fire_on_destroyed(state, card_id, db, blanked2))
	# Leaving play by either route drops any aura the card granted.
	if not events.is_empty() and controller != "":
		events.append_array(_check_aura_loss_deaths(state, controller, card_id, db))
	events.append_array(_fire_recombobulation(state, db))
	events.append_array(_fire_circle_of_life(state, db))
	events.append_array(_fire_shadow_bolt(state, db))
	events.append_array(_fire_corruption(state, db))
	return events


# ── Pet capacity (rule 414.3b) ────────────────────────────────────────────────
# The "(N)" after Pet on the type line is a per-PLAYER cap, and it is a DERIVED
# value, not a stored one: Goldenmoon raises it by one, but only "while your
# Pets have different names", so the answer changes as pets come and go with her
# untouched. NEVER cache it. This is the ONE funnel every capacity reader asks —
# the uniqueness check, its post-destroy re-check, and BaseAI._would_waste_pet —
# so a gate and the rule cannot disagree.
#
# `extra_pet_name` asks the question for a hypothetical board where one more pet
# of that name has entered. The AI needs exactly that: with Goldenmoon out and
# one pet in play the capacity READS as 2, but committing a pet of the SAME name
# makes the names non-distinct and drops it back to 1, so the arriving pet would
# be sacrificed on the spot.
static func get_pet_capacity(state: GameState, player_id: String, db,
		extra_pet_name: String = "") -> int:
	var ps := state.players.get(player_id) as PlayerState
	var capacity: int = ps.pet_capacity if ps else 1
	if not db or player_id == "":
		return capacity
	var distinct := _pet_names_distinct(state, player_id, db, extra_pet_name)
	# Live scan of the player's own rows — "YOU can have an additional Pet", so an
	# opposing source never counts, and the bonus lifts the instant the source
	# leaves play (which is the rulebook's own 414.1 example: Goldenmoon dying is
	# what causes the violation). Read through effective_def, so a blanked source
	# (Polymorph, 700.3) grants nothing.
	for zone_suffix in ["_hero_row", "_ally_row"]:
		for card in state.cards_in_zone(player_id + zone_suffix):
			var def := state.effective_def(card.instance_id, db)
			if not def or def.effects == "":
				continue
			for entry in def.effects.split("|"):
				var parts := entry.strip_edges().split(":")
				if parts[0].strip_edges() != "pet_capacity_bonus_distinct_names":
					continue
				if not distinct:
					continue
				capacity += int(parts[1].strip_edges()) if parts.size() > 1 else 1
	return capacity


# Every Pet the player controls (only the ally_row counts — 414.1). Printed def,
# not effective_def: "Pet (1)" is a TYPE-LINE tag (202.2), which a blank text box
# never touches, so a Polymorphed Pet is still a Pet.
static func get_pet_ids(state: GameState, player_id: String, db) -> Array[String]:
	var pet_ids: Array[String] = []
	if not db or player_id == "":
		return pet_ids
	for c in state.cards_in_zone(player_id + "_ally_row"):
		var d := db.get_def(c.card_def_id) as CardDef
		if d and d.card_subtype == "Pet":
			pet_ids.append(c.instance_id)
	return pet_ids


# "while your Pets have different names" — pairwise distinct, so ANY duplicate
# turns the grant off. Fewer than two pets is trivially distinct. The name is the
# card FACE, never the text box, so a blanked pet keeps its name.
static func _pet_names_distinct(state: GameState, player_id: String, db,
		extra_pet_name: String = "") -> bool:
	var seen := {}
	for pid in get_pet_ids(state, player_id, db):
		var c := state.get_card(pid)
		var d := db.get_def(c.card_def_id) as CardDef if c else null
		var n: String = d.card_name if d else ""
		if seen.has(n):
			return false
		seen[n] = true
	if extra_pet_name != "":
		if seen.has(extra_pet_name):
			return false
	return true


# ── Pet uniqueness (rule 414.3b) ──────────────────────────────────────────────
# Asked per-PLAYER rather than per-arriving-card, for the same reason wielding is
# (see drain_uniqueness_checks): with a conditional capacity source in play the
# violation can be caused by a card LEAVING, and nothing entered play then. The
# rulebook uses this very case as its 414.1 example — Goldenmoon takes fatal
# damage, and destroying her is what puts the remaining pets over capacity.
static func check_pets(state: GameState, player_id: String, db) -> Array[GameEvent]:
	if not db or player_id == "":
		return []
	var pet_ids := get_pet_ids(state, player_id, db)
	if pet_ids.size() <= get_pet_capacity(state, player_id, db):
		return []
	# Violation: player must sacrifice until at most that many pets remain.
	state.pending_pet_sacrifice_player = player_id
	state.pending_pet_sacrifice_ids.assign(pet_ids)
	var typed_ids: Array[String] = []
	typed_ids.assign(pet_ids)
	return [GameEvent.pet_sacrifice_required(player_id, typed_ids)]


static func _can_choose_pet_sacrifice(state: GameState, action: PendingAction) -> bool:
	if state.pending_pet_sacrifice_player == "":
		return false
	if action.source_player != state.pending_pet_sacrifice_player:
		return false
	var chosen: String = action.params.get("card_id", "")
	return chosen in state.pending_pet_sacrifice_ids


static func _resolve_choose_pet_sacrifice(state: GameState, action: PendingAction,
		db) -> Array[GameEvent]:
	var chosen: String = action.params.get("card_id", "")
	var player_id: String = state.pending_pet_sacrifice_player
	var events: Array[GameEvent] = []
	# 103.3: a uniqueness destruction is "by the game" — never replaced (Dramla).
	events.append_array(_destroy_card_trigger(state, chosen, chosen, db, true))
	# Re-ask the SAME question the opening check asked, over the player's whole
	# ally row (check_pets) rather than over the remembered id list — the
	# choose_equipment_sacrifice precedent, and for the same reason: a destroy can
	# change the answer in ways a shrinking list can't express. With Goldenmoon
	# out, destroying one of two same-named pets makes the remaining names
	# DISTINCT, which raises the capacity and repairs the board on its own.
	state.pending_pet_sacrifice_player = ""
	state.pending_pet_sacrifice_ids.clear()
	events.append_array(check_pets(state, player_id, db))
	return events


# ── Equipment slot uniqueness (rule 414.3) ────────────────────────────────────
# Only one equipment may occupy a given slot (Chest, Back, Neck, …). When a
# second same-slot equipment enters play, the controller must destroy equipment
# until only one remains — mirrors the Pet uniqueness immediate-choice flow.

static func _check_equipment_uniqueness(state: GameState, card_id: String, db) -> Array[GameEvent]:
	if not db:
		return []
	var card := state.get_card(card_id)
	if not card:
		return []
	return check_wielding(state, card.controller, db)


# -- Wielding: the hands model (rules 406, 414.3b, 414.3c) ---------------------
#
# Two INDEPENDENT caps decide whether a player's equipment is legal, and every
# variety of wielding uniqueness falls out of them:
#
#   1. SLOT capacity (414.3b) - the "(N)" on the type line. Head (1), Off-Hand
#      (1), Trinket (2), Melee (1)... Read off `equipment:SLOT:DEF:CAPACITY`.
#   2. HANDS - a hero has BASE_HAND_CAPACITY hands. A One-Handed Melee weapon
#      occupies one, a Two-Handed weapon two, an Off-Hand equipment one
#      (406.3a). Exceeding the capacity is a uniqueness violation.
#
# **414.3c needs no rule of its own**: a Two-Handed weapon (2 hands) plus an
# Off-Hand equipment (1) is 3 hands against a capacity of 2. That is the whole
# of "a player can't control both a Two-Handed and an Off-Hand card", and it is
# why this replaced the old hard-coded two_handed/off_hand cross-conflict.
#
# The rule 406 wielding keywords are then just numbers on these two dials - see
# WIELDING_GRANTS. Dual Wield raises the MELEE SLOT capacity to 2 and nothing
# else, which is exactly right: 1H+1H is 2 hands (legal), while 2H+1H is 3 and
# 2H+2H is 4 - both still violations, as the CR's own table says.
#
# Everything is read LIVE off the board, which is what makes **406.2b** - a hero
# LOSING the keyword while holding an allowed combination - work with no
# bookkeeping: drain_uniqueness_checks re-asks this question for both players at
# every priority gate, so destroying Dual Wield puts the second weapon in
# violation on the spot. That is also why this is a per-PLAYER question rather
# than a per-card one: nothing entered play, so no per-card queue entry exists.
#
# Ranged weapons deliberately occupy ZERO hands here. They have their own slot
# ("Ranged (1)") and their own wielding keyword (406.4 Ranged Dual Wield), and
# nothing in the pool makes them compete for a hand - giving them a hand cost
# would silently forbid the legal Ranged + Off-Hand board.

const BASE_HAND_CAPACITY  := 2
const BASE_MELEE_CAPACITY := 1
const BASE_MELEE_STRIKES  := 1

# Rule 406 wielding keywords, granted by `wielding:NAME` on an in-play card (or
# printed as a hero keyword). Each entry is the dials it RAISES - the best value
# across every source wins, and an absent field leaves the base alone.
#
# Only Dual Wield is shipped. To add another, put its numbers here:
#   two_handed_dual_wield  hands 4, melee_capacity 2, melee_strikes 2
#   sextuple_wield         hands 6, melee_capacity 6, melee_strikes 6
#   dual_shield            off_hand slot capacity 2 (needs a slot_capacity dial)
#   ranged_dual_wield      the Ranged slot + strike cap (needs a Ranged dial)
#   infinite_wield         1H only, so it needs a per-hand-cost cap, not a flat one
const WIELDING_GRANTS := {
	"dual_wield": {"melee_capacity": 2, "melee_strikes": 2},
}


# The wielding dials for a player, read live. Sources: any in-play card of
# theirs carrying a `wielding:NAME` segment ("Your hero has dual wield"), plus
# the hero's own printed keywords. Best value wins; grants don't stack.
static func get_wielding_limits(state: GameState, player_id: String, db) -> Dictionary:
	var limits := {
		"hands":          BASE_HAND_CAPACITY,
		"melee_capacity": BASE_MELEE_CAPACITY,
		"melee_strikes":  BASE_MELEE_STRIKES,
	}
	if not db:
		return limits
	for gname in _wielding_grant_names(state, player_id, db):
		var grant: Dictionary = WIELDING_GRANTS.get(gname, {})
		for key in grant:
			limits[key] = max(int(limits.get(key, 0)), int(grant[key]))
	return limits


static func _wielding_grant_names(state: GameState, player_id: String, db) -> Array[String]:
	var names: Array[String] = []
	for zone_suffix in ["_hero_row", "_ally_row"]:
		for inst in state.cards_in_zone(player_id + zone_suffix):
			var d := db.get_def(inst.card_def_id) as CardDef
			if not d:
				continue
			for seg in d.effects.split("|"):
				var parts := seg.strip_edges().split(":")
				if parts[0] == "wielding" and parts.size() > 1:
					var n := parts[1].strip_edges().to_lower().replace(" ", "_")
					if n not in names:
						names.append(n)
	# A hero may simply be printed with the keyword.
	var ps := state.players.get(player_id) as PlayerState
	var hero := state.get_card(ps.hero_instance_id) if ps else null
	var hero_def := (db.get_def(hero.card_def_id) as CardDef) if hero else null
	if hero_def:
		for kw in hero_def.keywords:
			var hn := str(kw).to_lower().replace(" ", "_")
			if WIELDING_GRANTS.has(hn) and hn not in names:
				names.append(hn)
	return names


# How many hands a card occupies. Two-Handed weapon 2, One-Handed Melee weapon
# 1, Off-Hand equipment 1 (406.3a), everything else 0.
static func equipment_hand_cost(def: CardDef) -> int:
	if not def or def.card_type != "Equipment":
		return 0
	if _has_effect_flag(def, "two_handed"):
		return 2
	var info := _equipment_info(def)
	if info.is_empty():
		return 0
	if str(info.get("slot", "")) == "off_hand":
		return 1
	if not _weapon_info(def).is_empty() and def.dmg_type.to_lower() == "melee":
		return 1
	return 0


# The conflicting cards in a player's hero row, or [] when everything is legal.
# Both caps in one place, so a board violating slot capacity AND hands opens one
# choice covering both, and so the post-sacrifice re-check asks exactly the same
# question the opening one did.
static func get_wielding_violation(state: GameState, player_id: String, db) -> Array[String]:
	var conflicting: Array[String] = []
	if not db:
		return conflicting
	var limits := get_wielding_limits(state, player_id, db)
	var by_slot: Dictionary = {}          # slot -> [ids]
	var slot_capacity: Dictionary = {}    # slot -> strictest printed capacity
	var hands_used := 0
	var hand_ids: Array[String] = []
	for inst in state.cards_in_zone(player_id + "_hero_row"):
		var d := db.get_def(inst.card_def_id) as CardDef
		if not d or d.card_type != "Equipment":
			continue
		var info := _equipment_info(d)
		var slot: String = str(info.get("slot", ""))
		if slot != "":
			var ids: Array = by_slot.get(slot, [])
			ids.append(inst.instance_id)
			by_slot[slot] = ids
			# 414.3b: the STRICTEST printed capacity in the group wins.
			var cap := int(info.get("capacity", 1))
			if not slot_capacity.has(slot) or cap < int(slot_capacity[slot]):
				slot_capacity[slot] = cap
		var cost := equipment_hand_cost(d)
		if cost > 0:
			hands_used += cost
			hand_ids.append(inst.instance_id)
	# (1) Slot capacity. Dual Wield raises the MELEE slot's cap and nothing else.
	for slot2 in by_slot:
		var cap2 := int(slot_capacity.get(slot2, 1))
		if slot2 == "melee_weapon":
			cap2 = max(cap2, int(limits.get("melee_capacity", BASE_MELEE_CAPACITY)))
		if (by_slot[slot2] as Array).size() > cap2:
			for cid in by_slot[slot2]:
				if cid not in conflicting:
					conflicting.append(cid)
	# (2) Hands - this is where 414.3c lives.
	if hands_used > int(limits.get("hands", BASE_HAND_CAPACITY)):
		for cid2 in hand_ids:
			if cid2 not in conflicting:
				conflicting.append(cid2)
	return conflicting


# Opens the equipment-sacrifice choice if the player's equipment violates either
# cap. Self-guarding (no violation -> no events), like every other uniqueness
# check, so callers need no knowledge of which rule could apply.
static func check_wielding(state: GameState, player_id: String, db) -> Array[GameEvent]:
	if state.pending_equip_sacrifice_player != "":
		return []
	var conflicting := get_wielding_violation(state, player_id, db)
	if conflicting.is_empty():
		return []
	state.pending_equip_sacrifice_player = player_id
	state.pending_equip_sacrifice_ids.assign(conflicting)
	var typed_ids: Array[String] = []
	typed_ids.assign(conflicting)
	return [GameEvent.equipment_sacrifice_required(player_id, typed_ids)]


# Called directly by the scene (not via submit_action), like choose_pet_sacrifice.
static func choose_equipment_sacrifice(state: GameState, card_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_equip_sacrifice_player == "":
		return []
	if card_id not in state.pending_equip_sacrifice_ids:
		return []
	var card := state.get_card(card_id)
	if not card or card.controller != state.pending_equip_sacrifice_player:
		return []
	var player_id := state.pending_equip_sacrifice_player
	var events: Array[GameEvent] = []
	events.append_array(_destroy_card_trigger(state, card_id, card_id, db))
	# Re-ask the SAME question the opening check asked, over the player's whole
	# hero row (get_wielding_violation) rather than over the remembered id list:
	# a destroy can change the answer in ways a shrinking list can't express —
	# it frees hands as well as a slot, and destroying the Two-Handed weapon of
	# a 2H+Off-Hand pair repairs the board without the Off-Hand going anywhere.
	state.pending_equip_sacrifice_player = ""
	state.pending_equip_sacrifice_ids.clear()
	events.append_array(check_wielding(state, player_id, db))
	return events


# ── Name-based uniqueness (rule 414.3a — the "Unique" tag) ────────────────────
# A player may not control two or more in-play cards that share a name and both
# carry the Unique tag (keywords column "Unique"). On violation the controller
# must destroy duplicates until only one same-named copy remains. Mirrors the Pet
# / Equipment uniqueness immediate-choice flow (non-interruptible; resolved via
# choose_unique_sacrifice(), a direct call — never through the chain).

static func _check_unique_uniqueness(state: GameState, card_id: String, db) -> Array[GameEvent]:
	if not db:
		return []
	var card := state.get_card(card_id)
	if not card:
		return []
	var def := db.get_def(card.card_def_id) as CardDef
	if not def or "unique" not in def.keywords or def.card_name == "":
		return []
	# Gather every same-named Unique card this player controls in play. Unique
	# characters/equipment live in the ally_row or hero_row (414.1 — "in play").
	var dup_ids: Array[String] = []
	for zone_suffix in ["_ally_row", "_hero_row"]:
		for c in state.cards_in_zone(card.controller + zone_suffix):
			var d := db.get_def(c.card_def_id) as CardDef
			if d and "unique" in d.keywords and d.card_name == def.card_name:
				dup_ids.append(c.instance_id)
	if dup_ids.size() <= 1:
		return []
	state.pending_unique_sacrifice_player = card.controller
	state.pending_unique_sacrifice_ids.assign(dup_ids)
	var typed_ids: Array[String] = []
	typed_ids.assign(dup_ids)
	return [GameEvent.unique_sacrifice_required(card.controller, typed_ids)]


# Called directly by the scene (not via submit_action), like choose_pet_sacrifice.
# card_id must be one of the same-named Unique cards in the violation set.
static func choose_unique_sacrifice(state: GameState, card_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_unique_sacrifice_player == "":
		return []
	if card_id not in state.pending_unique_sacrifice_ids:
		return []
	var card := state.get_card(card_id)
	if not card or card.controller != state.pending_unique_sacrifice_player:
		return []
	var events: Array[GameEvent] = []
	# 103.3: by the game — can't be replaced (Dramla Lifebender).
	events.append_array(_destroy_card_trigger(state, card_id, card_id, db, true))
	state.pending_unique_sacrifice_ids.erase(card_id)
	# Re-check: still a violation if more than one same-named copy remains in play.
	var surviving: Array[String] = []
	for cid in state.pending_unique_sacrifice_ids:
		if state.is_in_play(cid):
			surviving.append(cid)
	if surviving.size() <= 1:
		state.pending_unique_sacrifice_player = ""
		state.pending_unique_sacrifice_ids.clear()
	else:
		state.pending_unique_sacrifice_ids.assign(surviving)
		var typed_ids: Array[String] = []
		typed_ids.assign(surviving)
		events.append(GameEvent.unique_sacrifice_required(
			state.pending_unique_sacrifice_player, typed_ids))
	return events


# ── Slot-tag uniqueness: Form (N) / Aspect (N) (rule 414.3b) ──────────────────
# A player may control at most N cards carrying a given type-line slot tag —
# Form (1) on the Druid forms, Aspect (1) on the Hunter aspects. The tags are
# INDEPENDENT slots (one Form and one Aspect may coexist), so the count below
# only ever looks at cards sharing the entering card's own tag.
# When a second card of that tag enters, the controller must destroy them until
# N remain — normally keeping the new one (playing Cat Form while in Bear Form
# is how you shapeshift). Mirrors the Pet/Unique immediate-choice flow: resolved
# via choose_form_sacrifice() (direct call, tag-agnostic — the candidate id list
# fully describes the choice), can_submit hard-blocks while pending. Destroyed
# cards fire their on_destroyed pay-return trigger normally.

static func _check_form_uniqueness(state: GameState, card_id: String, db) -> Array[GameEvent]:
	if not db:
		return []
	var card := state.get_card(card_id)
	if not card:
		return []
	var def := db.get_def(card.card_def_id) as CardDef
	var spec := slot_tag_spec(def)
	if spec.is_empty():
		return []
	var tag: String = spec["tag"]
	var capacity: int = int(spec["count"])
	# Forms/Aspects are ongoing abilities living in the hero row (305.2c).
	var form_ids: Array[String] = []
	for c in state.cards_in_zone(card.controller + "_hero_row"):
		if slot_count_for(db.get_def(c.card_def_id) as CardDef, tag) >= 0:
			form_ids.append(c.instance_id)
	if form_ids.size() <= capacity:
		return []
	state.pending_form_sacrifice_player = card.controller
	state.pending_form_sacrifice_ids.assign(form_ids)
	var typed_ids: Array[String] = []
	typed_ids.assign(form_ids)
	return [GameEvent.form_sacrifice_required(card.controller, typed_ids, card_id)]


# Called directly by the scene (not via submit_action), like choose_pet_sacrifice.
static func choose_form_sacrifice(state: GameState, card_id: String,
		db = null) -> Array[GameEvent]:
	if state.pending_form_sacrifice_player == "":
		return []
	if card_id not in state.pending_form_sacrifice_ids:
		return []
	var card := state.get_card(card_id)
	if not card or card.controller != state.pending_form_sacrifice_player:
		return []
	var player := state.pending_form_sacrifice_player
	var events: Array[GameEvent] = []
	events.append_array(_destroy_card_trigger(state, card_id, card_id, db))
	state.pending_form_sacrifice_ids.erase(card_id)
	# Re-check: still a violation while more than one of them remains in play.
	# Both shipped slot tags are capacity 1 (Form (1), Aspect (1)); a capacity-2
	# tag would need the capacity carried on the pending state.
	var surviving: Array[String] = []
	for cid in state.pending_form_sacrifice_ids:
		if state.is_in_play(cid):
			surviving.append(cid)
	if surviving.size() <= 1:
		state.pending_form_sacrifice_player = ""
		state.pending_form_sacrifice_ids.clear()
	else:
		state.pending_form_sacrifice_ids.assign(surviving)
		var typed_ids: Array[String] = []
		typed_ids.assign(surviving)
		events.append(GameEvent.form_sacrifice_required(player, typed_ids, ""))
	return events


# ── Form break condition (glossary Bear Form / Cat Form) ──────────────────────
# "Destroy this card when you strike with a weapon or play a non-<TAG> ability."
# Checked when `player` resolves an Ability play (_resolve_play_instant /
# _resolve_play_ongoing_ability) and when they strike with a weapon
# (choose_strike). Fires at RESOLUTION time, not at announce — see
# data/rules_deviations.md "Form break timing". Destroys EVERY in-play Form of
# that player whose break tag doesn't match (414.2-style, no chain); the
# destruction fires the Form's own pay-return death trigger.
#
# TAG is matched against BOTH `card_subtype` and `tags` — the CSV splits an
# Ability's type line across those two columns, and the school/keyword word
# ("Feral", "Holy") lands in `card_subtype` for a plain card (Bash, Bear Form,
# Claw all print "Instant Ability — Feral") and only shows up in `tags` for a
# "TAG Talent" card (Predatory Strikes: "Feral Talent"). Checking `tags` alone
# would falsely break a Form on its own Feral abilities — see the identical fix
# on Elemental Focus's `_ability_cost_aura` in game_state.gd.

static func _check_form_break_ability(state: GameState, player_id: String,
		played_def: CardDef, db) -> Array[GameEvent]:
	if not db or not played_def or played_def.card_type != "Ability":
		return []
	var events: Array[GameEvent] = []
	for c in state.cards_in_zone(player_id + "_hero_row"):
		var f_def := db.get_def(c.card_def_id) as CardDef
		# Shadowform's INVERTED condition (`form_break_on:TAG`): destroyed when
		# you play an ability that DOES carry the tag ("when you play a Holy
		# ability"), rather than one that doesn't. Its printed text names only
		# ability plays, so unlike the Feral forms it survives weapon strikes —
		# _check_form_break_strike deliberately ignores it.
		var on_tag := form_break_on_tag(f_def)
		if on_tag != "":
			if on_tag in played_def.card_subtype or on_tag in played_def.tags:
				events.append(GameEvent.form_broken(c.instance_id, player_id,
						"%s_ability" % on_tag.to_lower()))
				events.append_array(_destroy_card_trigger(state, c.instance_id, c.instance_id, db))
			continue
		var tag := form_break_tag(f_def)
		if tag == "" or tag in played_def.card_subtype or tag in played_def.tags:
			continue   # not a breakable Form / the played ability matches (Feral)
		events.append(GameEvent.form_broken(c.instance_id, player_id, "non_%s_ability" % tag.to_lower()))
		events.append_array(_destroy_card_trigger(state, c.instance_id, c.instance_id, db))
	return events


static func _check_form_break_strike(state: GameState, player_id: String,
		db) -> Array[GameEvent]:
	if not db:
		return []
	var events: Array[GameEvent] = []
	for c in state.cards_in_zone(player_id + "_hero_row"):
		var f_def := db.get_def(c.card_def_id) as CardDef
		if form_break_tag(f_def) == "":
			continue
		events.append(GameEvent.form_broken(c.instance_id, player_id, "weapon_strike"))
		events.append_array(_destroy_card_trigger(state, c.instance_id, c.instance_id, db))
	return events


# ── Form pay-return death trigger ─────────────────────────────────────────────
# Bear Form / Cat Form: "When [this] is destroyed, you may pay (2). If you do,
# put it into your hand." Opened from _fire_on_destroyed only when the
# controller can afford the cost; resolved via choose_form_return() (direct
# call, like choose_whelp_bounce; can_submit/pass_priority hard-block while
# pending). v1 returns the card immediately on payment instead of at the next
# end of turn — see data/rules_deviations.md "Form return timing".
static func choose_form_return(state: GameState, pay: bool,
		db = null) -> Array[GameEvent]:
	if state.pending_form_return_player == "":
		return []
	var player_id := state.pending_form_return_player
	var card_id   := state.pending_form_return_card_id
	var cost      := state.pending_form_return_cost
	state.pending_form_return_player  = ""
	state.pending_form_return_card_id = ""
	state.pending_form_return_cost    = 0

	var events: Array[GameEvent] = []
	var card := state.get_card(card_id)
	var in_graveyard := false
	if card:
		var zone := state.zones.get(card.zone_id) as Zone
		in_graveyard = zone != null and zone.zone_type == "graveyard"
	if pay and in_graveyard \
			and state.get_available_resources(player_id) >= cost:
		events.append_array(_pay_resource_cost(state, player_id, cost, db))
		events.append_array(GameLogic.move_card(state, card_id, card.owner + "_hand"))
		events.append(GameEvent.form_return_resolved(player_id, card_id, true))
	else:
		events.append(GameEvent.form_return_resolved(player_id, card_id, false))
	return events
