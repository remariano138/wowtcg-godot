class_name InputRouter
extends Node

# Translates human input into MatchCommands applied by the MatchSession.
#
# Responsibilities:
#   - Card click → build PendingAction → _submit
#   - Emit highlights_updated so BoardRenderer can tint playable cards
#
# Never mutates GameState directly.
# Never touches card visual nodes — BoardRenderer owns those.
# Humans and AIs both play through the session (spec §7.1, network plan A6).

# Every move goes through it: the screen's MatchClient. The scene sets its own
# before the first setup(); without one, setup() wraps the state it is given in a
# bare MatchSession, which takes the same commands.
var session: RefCounted
# The chain link our last _submit() added, null when it added none.
var _own_link: PendingAction

signal highlights_updated(playable_ids: Array, color: Color)
signal conditional_highlights_updated(orange_ids: Array)
# Targets ALREADY PICKED in a multi-pick announcement (Crushing Blow, Ravenous
# Bite, Chain Lightning, Multi-Shot, Cleave, Lightning Storm, Skewer, Sever the
# Cord, Shock and Soothe). Painted blue OVER the ordinary highlight pass, so the
# player can see what they have committed to — a picked target usually drops out
# of the remaining-candidates list, which otherwise leaves it looking untouched.
signal selected_highlights_updated(selected_ids: Array)
# dmg_type: "fire", "melee", etc.  "" = unspecified (show crosshair)
# dmg_amount: damage shown on the cursor overlay; 0 = don't show
signal targeting_started(source_id: String, dmg_type: String, dmg_amount: int)
signal targeting_cancelled()
# Modal spell (rule 707.1c — "Choose one:", Natural Selection): the player must
# pick a mode before targeting. The scene shows one button per label and calls
# choose_modal_mode(index); Esc / cancel_modal_choice aborts (the scene removes
# its buttons on modal_choice_cancelled — also fired when a mode is chosen).
signal modal_choice_opened(card_id: String, mode_labels: Array)
# Shield Bash: BOTH ways of paying are available, so the player picks. Emitted
# only on a real decision — with no ready Shield, or with no affordable resource
# route, the router picks the one that works and never asks. `shield_ids` are
# the ready Shields; the scene calls choose_alt_cost(id) or choose_alt_cost("")
# for the resource route, or cancel_alt_cost().
signal alt_cost_choice_opened(card_id: String, shield_ids: Array, cost: int)
signal alt_cost_choice_cancelled()
# Multi-modal "choose one or more" (Totemic Call): one yes/no prompt per
# AVAILABLE mode, asked in the card's printed order. A targeted mode never
# gets a prompt — it opens the ordinary targeting flow instead, where Esc or
# right-click declines just that mode rather than the whole cast.
signal multi_modal_prompt(card_id: String, mode_index: int, label: String)
signal multi_modal_prompt_closed()
signal modal_choice_cancelled()
# Emitted after a human resolves an ongoing Totem start-of-turn target choice
# (Searing Totem) so the scene can resume driving the turn.
signal trigger_target_resolved()
# Emitted after a human resolves a death-triggered "destroy target ally" choice
# (Boneshanks) so the scene can resume driving the turn.
signal death_target_resolved()
signal discard_mode_started(count: int)
signal discard_mode_ended()
signal control_discard_mode_started(source_id: String)
signal control_discard_mode_ended()
signal resource_place_mode_started(source_id: String)
signal resource_place_mode_ended()
signal hand_play_mode_started(source_id: String)
signal hand_play_mode_ended()
signal pet_sacrifice_mode_started(candidate_ids: Array)
signal pet_sacrifice_mode_ended()
signal equipment_sacrifice_mode_started(candidate_ids: Array)
signal equipment_sacrifice_mode_ended()
signal unique_sacrifice_mode_started(candidate_ids: Array)
signal unique_sacrifice_mode_ended()
signal form_sacrifice_mode_started(candidate_ids: Array)
signal form_sacrifice_mode_ended()
# Quest reward choice sub-picks (Hidden Enemies / A New Plague / Thwarting
# Kolkar Aggression). Emitted after a human resolves one so the scene can
# resume driving the turn (further pendings re-open their own modes first).
signal quest_flow_resolved()
signal plague_destroy_mode_started(candidate_ids: Array)
signal plague_destroy_mode_ended()
signal scream_bounce_mode_started(candidate_ids: Array)
signal scream_bounce_mode_ended()
signal quest_facedown_mode_started(candidate_ids: Array)
signal quest_facedown_mode_ended()
# A UI-only "are you sure?" for a play that is LEGAL but whose usefulness
# depends on a timing point that has already passed this combat. The UI shows a
# confirm popup and must then call confirm_timing_warning() or
# cancel_timing_warning(). Nothing has been submitted when this fires.
# Catalogue: data/ui_timing_warnings.md
signal timing_warning_requested(source_id: String, text: String)

# Emitted when a power requires the player to select a numeric X value before targeting.
# hero_id: the hero whose power is being used. max_x: maximum selectable value (hero HP - 1).
signal x_select_requested(hero_id: String, max_x: int)
# Soul Link: the ally has been picked, now ask how many times to use the power.
# `max_n` is that ally's remaining health — the point at which the cost destroys
# it (405.3 permits exactly-fatal damage, so it is a warning, not a cap).
signal repeat_count_requested(source_id: String, target_id: String, max_n: int)
# Emitted when a quest reward needs graveyard cards chosen before submitting.
# The UI shows a browser over candidate_ids; it must call
# confirm_graveyard_selection(ids) or cancel_graveyard_selection().
signal graveyard_select_requested(quest_id: String, candidate_ids: Array,
		min_count: int, max_count: int)
# Emitted when a quest's completion COST needs allies chosen for exhaustion
# (The Love Potion). The UI shows a popup over candidate_ids; nothing is paid or
# submitted until it calls confirm_ally_exhaust_selection(ids) — or
# cancel_ally_exhaust_selection(), which leaves the game state untouched.
signal ally_exhaust_select_requested(quest_id: String, candidate_ids: Array,
		count: int)
# Emitted when the player wants to browse a graveyard (view-only, no selection).
signal graveyard_examine_requested(graveyard_player: String, card_ids: Array)
# Alt+hover peek over a graveyard pile (view-only, non-modal, closes on its own).
signal graveyard_peek_requested(graveyard_player: String, card_ids: Array)
# Alt+hover peek over a stack of attachments on one host (view-only, non-modal).
# Shares graveyard_peek_closed and the same browser — only one peek is ever up.
signal attachment_peek_requested(host_name: String, card_ids: Array)
signal graveyard_peek_closed()
# Dramla Lifebender: open the browser on the local player's graveyard allies
# that can be PLAYED right now. The scene answers with play_from_graveyard(id).
signal graveyard_play_requested(candidate_ids: Array)
# Emitted when a card's muted flag flips (context-menu Mute/Unmute) so the
# renderer can show/hide the 🔇 badge.
signal card_mute_changed(instance_id: String, muted: bool)

# Attachment spread (view-only — see `spread_hosts`). The first is the player's
# own Spread/Stack toggle; the second is the auto-spread set recomputed on every
# refresh_highlights, which the renderer diffs.
signal attachment_spread_changed(host_id: String, spread: bool)
signal attachment_auto_spread_updated(host_ids: Array)
# A play that is perfectly LEGAL but provably does NOTHING right now (Point
# Blank cast while our hero isn't defending — 707.1 never asks whether an
# effect will accomplish anything, so the announcement stands and the link
# simply fizzles at 709.2c). The card stays castable on purpose; this is the
# confirmation step so a human can't spend it by accident. The scene answers
# with confirm_inert_play() / cancel_inert_play().
signal inert_play_confirm_requested(card_id: String, message: String)

var state: GameState
var db
var local_player: String

# ── Targeting state ────────────────────────────────────────────────────────────
var _targeting_source:      String = ""   # instance_id of attacker / hero; "" = not targeting
var _targeting_action_type: String = ""   # "propose_combat" or "activate_power"
var _targeting_dmg_type:    String = ""   # damage type icon key (or "" for crosshair)
# Weapon chosen by clicking it, or via its "Attack" menu: auto-struck when the attacker's
# strike point opens (rule 602.1), instead of prompting. "" = prompt as usual.
var preferred_strike_weapon: String = ""
var _in_discard_mode: bool = false        # true while player must choose cards to discard
var _in_control_discard_mode: bool = false  # true while player chooses: discard OR give control (Infernal)
var _in_resource_place_mode: bool = false  # true while player chooses a hand card to bury as a resource (Nightbloom)
var _in_hand_play_mode: bool = false  # true while player chooses an ally card in hand to put into play (Seraph)
var _in_pet_sacrifice_mode: bool = false  # true while player must choose a pet to sacrifice
var _in_equip_sacrifice_mode: bool = false  # true while player must choose equipment to destroy
var _equip_sacrifice_candidates: Array[String] = []
var _pet_sacrifice_candidates: Array[String] = []
var _in_unique_sacrifice_mode: bool = false  # true while player must choose a Unique duplicate to destroy
var _unique_sacrifice_candidates: Array[String] = []
var _in_form_sacrifice_mode: bool = false  # true while player must choose a Form to destroy (414.3b)
var _form_sacrifice_candidates: Array[String] = []
# A New Plague: player must destroy an ally in their own party (mandatory, red).
var _in_plague_destroy_mode: bool = false
var _plague_destroy_candidates: Array[String] = []
# Psychic Scream: player must bounce up to three allies from their own party
# (mandatory, red — the same shape as the Plague, asked repeatedly).
# Shield Bash: the alternative cost chosen for the play now being set up. "" is
# the ordinary resource route; a shield instance id is the alternative. Cleared
# whenever targeting ends, so it can never leak onto a different card's play.
var _alt_cost_pending_card: String = ""
var _alt_cost_id: String = ""
var _in_scream_bounce_mode: bool = false
var _scream_bounce_candidates: Array[String] = []
# Thwarting Kolkar Aggression: player must turn one of their face-up quests
# face down (mandatory, red).
var _in_quest_facedown_mode: bool = false
var _quest_facedown_candidates: Array[String] = []
# Two-phase targeting for deal_damage_and_heal: first pick is stored here, second completes the action.
var _targeting_first_target: String = ""  # "" = first pick pending; non-empty = waiting for second
# A play_instant/play_ability action held back by the inert-play warning above,
# replayed verbatim by confirm_inert_play().
var _inert_pending: PendingAction = null
# Crushing Blow (`choose_destroy:armor:weapon`): each half is independently
# optional and the two may be picked in either order, so it gets its own small
# state machine — see _begin_choose_destroy.
var _cd_source: String = ""
var _cd_phase: int = -1   # -1 = inactive, 0 = a pick is open
var _cd_picks: Dictionary = {"target_id": "", "target_id_2": ""}
# Chain Lightning: up to 3 targets picked in order (target_id, target_id_2, target_id_3).
# The player can stop after 1 or 2 picks via pass_priority_action() (Space / pass button).
var _chain_lightning_picked: Array[String] = []
# Lightning Storm: one entry per point of the announced X, in click order —
# repeats allowed (the same ally may be clicked several times). See
# _handle_divided_click.
var _divided_picked: Array[String] = []
# Expose Armor: the armor picked so far this cast, in click order. The COUNT
# is not free - it is exactly the size of _play_cost_gy_ids, the additional
# cost already chosen in the graveyard browser (707.1d). Repeats are refused
# (706.1). See _handle_expose_click.
var _expose_picked: Array[String] = []
# Stored X value for deal_x_damage_to_ally powers; set when player confirms the X dialog.
var _targeting_x_value: int = 0
# Modal spell (707.1c): card awaiting its mode choice ("" = none), and the mode
# index riding on the current targeting flow (-1 = not a modal play).
var _modal_pending_card: String = ""
var _targeting_mode: int = -1
# Multi-modal spell in the middle of being announced (Totemic Call). NOTHING
# reaches the engine until every prompt is answered, so Esc at any point is
# free and the game state is untouched — The Love Potion's pre-submission
# picker rule. Modes are chosen at ANNOUNCEMENT (707.1c) and so is the fire
# target (707.1d), which is why all of it is collected here rather than being
# asked at resolution.
var _mm_card: String = ""
var _mm_queue: Array[int] = []      # available modes still to ask about
var _mm_chosen: Array[int] = []     # answered yes
var _mm_current: int = -1           # the mode being asked about right now
var _mm_target: String = ""         # the targeted mode's target, if chosen
var _mm_targeting: bool = false     # the targeted mode's pick is open
# Quest awaiting graveyard-target selection; "" = no browser open.
var _gy_select_quest_id: String = ""
var _gy_select_hero_id: String = ""
# Quest awaiting its "exhaust N allies" cost selection; "" = no popup open.
var _ally_exhaust_quest_id: String = ""
# Ally/equipment power awaiting a graveyard-card target (Ophelia Barrows).
var _gy_select_ally_id: String = ""
# Hand Ability awaiting a graveyard-ally target (Ancestral Spirit reanimate).
var _gy_select_ability_id: String = ""
# X announced for that ability, when its pick count is "up to X" (Cold Snap).
var _gy_select_ability_x: int = 0
# Hand Ability whose ADDITIONAL PLAY COST is picked in the graveyard browser
# (Eviscerate: "remove up to five Combo cards in your graveyard from the game").
# The cost is chosen FIRST and the spell's board target second, so the picks are
# parked here and ride every probe and the final submission as `cost_ids` — they
# are a cost, never the effect's target. Nothing reaches the engine until the
# target is clicked, so Esc at either step costs the player nothing.
var _gy_select_cost_id: String = ""
var _play_cost_gy_source: String = ""
var _play_cost_gy_ids: Array[String] = []
# Color used for card highlights; changes per mode (green = play, red = mandatory choice).
var _highlight_color: Color = Palette.HIGHLIGHT_LEGAL
# Muted cards (instance_id → true): a human convenience flag toggled via the
# context menu. A muted card stays fully playable, but is IGNORED by the
# auto-pass probes (`has_any_legal_play(true)`), so it alone never holds a
# priority window open — Turbo/ambush skip the window as if the card weren't
# there. Muting a quest/power the player never intends to play at instant
# speed (e.g. an always-completable quest) removes the constant "Skip" clicks.
# Session-level UI state, shared by both hotseat seats; cleared on a new game.
var muted_ids: Dictionary = {}

# ── Attachment spread (view-only) ─────────────────────────────────────────────
# host instance_id -> true while the player has asked for that host's
# attachments to be fanned out instead of stacked. PURE UI STATE: the renderer
# owns the layout (BoardRenderer._spread_hosts / ATTACH_SPREAD geometry) and
# nothing in game_logic/ can see it — `attached` is a real zone, but WHERE the
# node sits is not a rules question. It lives here rather than in the renderer
# because this is where the context menu is built and needs the current state
# for its label. Session-level, shared by both hotseat seats, cleared on a new
# game (fresh instance ids). Pruned by refresh_highlights once a host is down to
# fewer than two attachments, so a stale entry can't linger.
var spread_hosts: Dictionary = {}


func setup(p_state: GameState, p_db, p_player: String) -> void:
	state        = p_state
	db           = p_db
	local_player = p_player
	if session == null or session.state != p_state:
		session = MatchSession.adopt(p_state, p_db)


# ── Moves ─────────────────────────────────────────────────────────────────────
# The three ways a click changes the game, all of them commands to the session.
# A refused one returns no events; the caller emits the rest. The answer may take
# a moment to come from the host, hence the `await` in front of everything that
# leads here; it is immediate when the host is this program.

# Is a move still on its way? Until it lands the board is out of date, and clicks
# are ignored.
func _is_waiting() -> bool:
	return session != null and session.get("busy") == true



func _send(kind: String, player: String, value: Variant = null) -> Array[GameEvent]:
	return await session.apply(MatchCommand.make(kind, player, value))


# The answer to an open decision, from whoever owes it.
func _decide(kind: String, value: Variant = null) -> Array[GameEvent]:
	return await _send(kind, MatchCommands.owner_of(state, kind), value)


func _submit(action: PendingAction) -> Array[GameEvent]:
	var links := state.pending_actions.size()
	var events: Array[GameEvent]
	if action.action_type == "choose_enter_play_target":
		events = await _decide(action.action_type, action.params.get("target_id", ""))
	else:
		# "_needs_target" and the like are the menus' notes to this router; the
		# session takes no such parameter from a player.
		var params := {}
		for key: String in action.params:
			if not key.begins_with("_"):
				params[key] = action.params[key]
		events = await _send("submit_action", action.source_player,
				{"action_type": action.action_type, "params": params})
	_own_link = state.pending_actions.back() if state.pending_actions.size() > links else null
	return events


# Highlight color override — the playtest ambush mode paints the off-screen
# player's playable instants yellow. Mandatory modes (discard/sacrifice) still
# set their own red and reset to green when they end.
func set_highlight_color(color: Color) -> void:
	_highlight_color = color


# ── Input handling ─────────────────────────────────────────────────────────────
# Card clicks only: the scene owns the keyboard (playtest.gd, _press_key).

# Called by BoardRenderer when a card visual is clicked.
func handle_card_click(instance_id: String) -> void:
	if not state or _is_waiting():
		return

	# ── Modal mode choice open: clicking elsewhere abandons it, click proceeds ──
	if _modal_pending_card != "":
		cancel_modal_choice()

	# ── Graveyard browser open: board clicks are ignored (modal owns input) ──
	if _gy_select_quest_id != "" or _gy_select_hero_id != "" or _gy_select_ability_id != "":
		return

	# ── Ally-exhaust cost popup open: the scene owns those clicks (selection
	# toggling), so the router must not also act on them. ────────────────────
	if _ally_exhaust_quest_id != "":
		return

	# ── Pet sacrifice mode: click sacrifices the chosen pet ──────────────────
	if _in_pet_sacrifice_mode:
		await _handle_pet_sacrifice_click(instance_id)
		return

	# ── Equipment sacrifice mode: click destroys the chosen equipment ────────
	if _in_equip_sacrifice_mode:
		await _handle_equip_sacrifice_click(instance_id)
		return

	# ── Unique sacrifice mode: click destroys the chosen Unique duplicate ────
	if _in_unique_sacrifice_mode:
		await _handle_unique_sacrifice_click(instance_id)
		return

	# ── Form sacrifice mode: click destroys the chosen Form (shapeshift) ─────
	if _in_form_sacrifice_mode:
		await _handle_form_sacrifice_click(instance_id)
		return

	# ── Psychic Scream: click bounces the chosen own ally ────────────────────
	if _in_scream_bounce_mode:
		await _handle_scream_bounce_click(instance_id)
		return

	# ── A New Plague: click destroys the chosen own ally ─────────────────────
	if _in_plague_destroy_mode:
		await _handle_plague_destroy_click(instance_id)
		return

	# ── Kolkar: click turns the chosen own quest face down ───────────────────
	if _in_quest_facedown_mode:
		await _handle_quest_facedown_click(instance_id)
		return

	# ── Discard mode: click discards the chosen hand card ─────────────────────
	if _in_discard_mode:
		await _handle_discard_click(instance_id)
		return

	# ── Control-discard mode (Infernal): click a hand card to discard and keep
	# control; declining goes through decline_control_discard() (pass button) ──
	if _in_control_discard_mode:
		await _handle_control_discard_click(instance_id)
		return

	# ── Resource-place mode (Nightbloom): click a hand card to bury it as a
	# face-down exhausted resource; declining goes through the pass button ──
	if _in_resource_place_mode:
		await _handle_resource_place_click(instance_id)
		return

	# ── Hand-play mode (Seraph the Exalted): click an eligible ally card in
	# hand to put it into play. MANDATORY — there is nothing to decline ───────
	if _in_hand_play_mode:
		await _handle_hand_play_click(instance_id)
		return

	# ── Targeting mode: click selects the target ─────────────────────────────
	if _targeting_source != "":
		await _handle_targeting_click(instance_id)
		return

	if state.priority_player != local_player:
		return
	var card := state.get_card(instance_id)
	if not card or card.controller != local_player:
		return

	# ── In-play ally / hero / weapon left-click → enter attack targeting ──────
	if state.is_in_play(instance_id):
		var zone := state.zones.get(card.zone_id) as Zone
		if zone and zone.zone_type in ["ally_row", "hero_row"]:
			# Only enter targeting if combat can actually be proposed right now (rule 601.1).
			var can_propose := state.phase == "action" \
				and state.turn_player == local_player \
				and state.pending_actions.is_empty() \
				and not state.combat_attack_window \
				and not state.combat_defend_window \
				and not state.in_protect_point
			if can_propose:
				var legal := StackResolver.get_legal_attackers(state, local_player, db)
				if instance_id in legal:
					start_attack_targeting(instance_id)
					return
				# A weapon: its wielder attacks and strikes with it. Only when the
				# strike can be paid, as its green highlight says; the menu's
				# "Attack" still sends the hero without it.
				var wielder := _wielder_of(instance_id)
				if wielder in legal and instance_id in StackResolver.get_strikeable_weapons(
						state, local_player, wielder, db):
					start_attack_targeting(wielder, instance_id)
					return
			# Left-click shortcut for the context menu's "Activate Power", on the
			# powers whose whole use is a repeated count (Soul Link): answering
			# incoming damage is a race, and making the player open a context
			# menu for it is the wrong interface. Deliberately narrow — every
			# other in-play card keeps its current click behaviour, where a
			# left-click is an ATTACK and nothing else.
			_try_begin_repeat_power(instance_id)
			return
		# ── Face-up quest in resource row left-click → complete quest ───────────
		if zone and zone.zone_type == "resource_row" and not card.face_down:
			var qdef: CardDef = db.get_def(card.card_def_id) if db else null
			if qdef and qdef.card_type == "Quest" \
					and StackResolver.can_use_quest_no_target_check(
						state, instance_id, local_player, db):
				var needs_gy := not StackResolver.get_graveyard_search_requirement(qdef).is_empty()
				if needs_gy:
					await start_graveyard_selection(instance_id)
					return
				# "Exhaust N allies" completion cost (The Love Potion): pick the
				# allies first. Nothing is paid until the popup confirms.
				if StackResolver.get_quest_ally_exhaust_requirement(qdef) > 0:
					start_ally_exhaust_selection(instance_id)
					return
				var quest_action := PendingAction.make("use_quest", local_player,
					{"quest_id": instance_id})
				var quest_events := await _submit(quest_action)
				if not quest_events.is_empty():
					EventBus.emit_events(quest_events)
					await _pass_own_proposal(quest_action)
					refresh_highlights()
			return
		# Any other in-play zone (e.g. an attachment in the "attached" zone) has
		# no click action — falling through would re-enter the play-from-hand
		# targeting flow for a card already in play.
		return

	# ── Hand card left-click → play / place ───────────────────────────────────
	var action_type := _action_type_for(instance_id)
	if action_type == "":
		return
	# A left-click is only a shortcut for the card's usual context-menu entry, so
	# the pre-submission flows live in ONE place both paths call.
	if await _begin_play_from_hand(instance_id, action_type):
		return
	var action := PendingAction.make(action_type, local_player,
			_params_for(instance_id, action_type))
	var events := await _submit(action)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(action)
	refresh_highlights()


# The hero who attacks with this card: the seated player's own, for a weapon in
# their hero row (rule 303). "" for any other card.
func _wielder_of(instance_id: String) -> String:
	var card := state.get_card(instance_id)
	var def := db.get_def(card.card_def_id) as CardDef if card and db else null
	if not def or card.controller != local_player or card.zone_id != local_player + "_hero_row" \
			or StackResolver._weapon_info(def).is_empty():
		return ""
	var ps := state.players.get(local_player) as PlayerState
	return ps.hero_instance_id if ps else ""


# Open the targeting flow for a count power (Soul Link) if this card has one and
# it is usable right now. No-op otherwise, so it is safe as a click fallback.
func _try_begin_repeat_power(instance_id: String) -> void:
	if not db or not state:
		return
	var card := state.get_card(instance_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	if not def or not StackResolver.power_repeats_by_count(def):
		return
	# Board targeting only. A count power whose target lives in a GRAVEYARD
	# (Ophelia Barrows) opens the browser from the context menu instead, and its
	# count is asked before that — see start_ally_graveyard_selection.
	if (StackResolver._ally_activated_power(def).get("targets", "") as String) \
			== "graveyard_ally":
		return
	# The resolver stays the authority on whether the power is usable at all —
	# the probe checks everything except the specific target.
	var probe := PendingAction.make("use_ally_power", local_player,
		{"card_id": instance_id, "_skip_target_check": true})
	if not StackResolver.can_submit(state, probe, db):
		return
	# Same cursor the context-menu route uses for this power: the melee icon and
	# the 1 damage each use puts on the ally. HOW MANY is the dialog's question.
	start_targeting(instance_id, "use_ally_power", "melee", 1)


# Does playing this hand card announce a target? The two play action types ask
# different resolver gates; both callers (the pre-submission flow and the X
# dialog's confirm) need the same answer, so it lives in one place.
func _play_needs_target(instance_id: String, action_type: String) -> bool:
	if action_type == "play_ability":
		return _ability_needs_target(instance_id)
	return _instant_needs_target(instance_id)


# Opens whatever pre-submission flow a hand card needs before it can be played:
# the X dialog, a modal "Choose one", the graveyard browser, or targeting mode
# (single or two-phase). Returns true when one was opened — the caller must NOT
# submit; the flow submits when the player finishes it (and Esc cancels).
#
# Left-clicking a card is only a UI shortcut for its context-menu "Play" entry,
# so BOTH paths go through here — a flow added for one is a flow for the other.
func _begin_play_from_hand(instance_id: String, action_type: String) -> bool:
	if not (action_type in ["play_ability", "play_instant"]):
		return false
	# Every play starts from a clean alternative cost. Without this a Shield
	# picked for one cast could survive into the next one (the submit path
	# clears _targeting_source but not this), and the id would silently attach
	# to a different card.
	_alt_cost_id = ""
	# Shield Bash: "You may exhaust one of your Shields RATHER THAN pay [the]
	# cost." Ask only when it is a real decision — see _open_alt_cost_choice.
	if _open_alt_cost_choice(instance_id):
		return true
	return await _begin_play_flow(instance_id, action_type)


# Everything after the alternative-cost question. Split out so choose_alt_cost
# can re-enter it once the player has answered.
func _begin_play_flow(instance_id: String, action_type: String) -> bool:
	var needs_target := _play_needs_target(instance_id, action_type)
	# X-cost cards (Aimed Shot, "1+X"; Lightning Storm's divided pool): pick X
	# first (same dialog as Boris's pay-X hero power), then confirm_x_value
	# re-enters the targeting flow with the X riding on the submission.
	# Ancestral Spirit / Call the Spirit / Cannibalize / Cold Snap: the target(s)
	# are cards in a graveyard — the browser opens instead of board targeting.
	# Instant-speed as well as sorcery-speed (Cold Snap is an Instant Ability).
	# Blood Fury announces X and nothing else — the dialog is the whole flow,
	# and confirm_x_value submits straight from it.
	var uses_gy := _ability_uses_graveyard_browser(instance_id)
	# Mind Control ("attach to target ally with cost X") is the exception: its X
	# is the TARGET's printed cost, not a free choice, so there is nothing to
	# ask — the click supplies it (see _attach_x_for), exactly as the click
	# supplies "Chipper" Ironbane's and Staff of Dominance's.
	if _card_cost_x(instance_id) and not _attach_x_from_target(instance_id):
		_targeting_source = instance_id
		x_select_requested.emit(instance_id, _max_affordable_x(instance_id))
		return true
	if uses_gy:
		await start_ability_graveyard_selection(instance_id)
		return true
	# Eviscerate: the additional cost (exile up to five Combo cards from our own
	# graveyard) is picked in the graveyard browser BEFORE the board target, so
	# the targeting cursor can show what the spell will actually deal. An empty
	# pool opens no browser at all — there is nothing to choose and "up to"
	# includes zero, so the cast simply proceeds at the flat damage.
	if _play_cost_uses_graveyard(instance_id):
		if start_play_cost_graveyard_selection(instance_id):
			return true
	# Multi-modal "choose one or more" (Totemic Call). Checked BEFORE the
	# needs_target gate below: only its fire mode announces a target, so
	# _play_needs_target reads false for the card as a whole and would otherwise
	# play it straight out of the hand with no prompts at all.
	if action_type == "play_instant" and _is_multi_modal(instance_id):
		await _open_multi_modal(instance_id)
		return true
	if not needs_target:
		return false
	# Modal spell (707.1c): pick the mode first, then target.
	if action_type == "play_instant" and _is_modal(instance_id):
		_open_modal_choice(instance_id)
		return true
	# Ravenous Bite: sequential picks, the +ATK ally first.
	if action_type == "play_instant" and _is_atk_swing(instance_id):
		_targeting_first_target = ""
		start_targeting(instance_id, "play_instant", "atk_up", 0)
		return true
	# Crushing Blow: "choose one or both" — its own two-phase flow, since
	# unlike every other sequential pick each half is independently skippable.
	if _is_choose_destroy(instance_id):
		await _begin_choose_destroy(instance_id)
		return true
	# Skewer: the ally that will deal the damage is CHOSEN first (your party
	# only), the ally it hits second.
	if _is_ally_atk_damage(instance_id):
		_targeting_first_target = ""
		start_targeting(instance_id, action_type, "skewer_source", 0)
		return true
	# Sever the Cord (and its sorcery-speed twin): the sacrificed ally is picked
	# first, the destroy target second.
	if _is_play_cost_sacrifice(instance_id):
		_targeting_first_target = ""
		start_targeting(instance_id, action_type, "sacrifice", 0)
		return true
	# Dark Pact: the sacrificed Pet is the only pick — single click submits.
	if _is_play_cost_sacrifice_pet(instance_id):
		start_targeting(instance_id, action_type, "sacrifice", 0)
		return true
	# Shock and Soothe: sequential picks, the damage target first.
	if action_type == "play_instant" and _is_instant_damage_and_heal(instance_id):
		_targeting_first_target = ""
	start_targeting(instance_id, action_type,
		_card_dmg_type(instance_id), _card_dmg_amount(instance_id))
	return true


# ── Discard mode ───────────────────────────────────────────────────────────────

func start_discard_mode(count: int) -> void:
	_in_discard_mode = true
	_highlight_color = Palette.HIGHLIGHT_MANDATORY  # red — mandatory discard
	refresh_highlights()
	discard_mode_started.emit(count)


func _handle_discard_click(instance_id: String) -> void:
	var card := state.get_card(instance_id)
	if not card or card.controller != local_player:
		return
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand":
		return
	var events := await _decide("choose_discard", instance_id)
	if events.is_empty():
		return
	# Leave the mode before emitting: the last discard of a turn's wrap-up also
	# brings the next turn, whose events may open a mode of their own. While more
	# cards are owed the engine's reminder re-opens this one.
	if state.pending_discard_count <= 0 or state.pending_discard_player != local_player:
		_in_discard_mode = false
		_highlight_color = Palette.HIGHLIGHT_LEGAL
		discard_mode_ended.emit()
	EventBus.emit_events(events)
	refresh_highlights()


# ── Control-discard mode (Infernal: discard a card OR give up control) ────────

func start_control_discard_mode(source_id: String) -> void:
	_in_control_discard_mode = true
	_highlight_color = Palette.HIGHLIGHT_MANDATORY  # red — pending choice blocks all other play
	refresh_highlights()
	control_discard_mode_started.emit(source_id)


func _handle_control_discard_click(instance_id: String) -> void:
	var card := state.get_card(instance_id)
	if not card or card.controller != local_player:
		return
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand":
		return
	var events := await _decide("choose_control_discard", instance_id)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	_end_control_discard_mode_if_done()


# Player declined the discard: opponent gains control of the source card.
func decline_control_discard() -> void:
	if not _in_control_discard_mode:
		return
	var events := await _decide("decline_control_discard")
	if events.is_empty():
		return
	EventBus.emit_events(events)
	_end_control_discard_mode_if_done()


func _end_control_discard_mode_if_done() -> void:
	# Stay in the mode if another source's choice is still queued.
	if state.pending_control_discard_player != local_player:
		_in_control_discard_mode = false
		_highlight_color = Palette.HIGHLIGHT_LEGAL
		control_discard_mode_ended.emit()
	refresh_highlights()


# ── Resource-place mode (Nightbloom: put a hand card into your resource row) ──
#
# Optional, unlike the mandatory discard — so the highlight stays GREEN and the
# pass button offers the decline. Everything else is blocked by the engine while
# the choice is pending, exactly as for the control discard.

func start_resource_place_mode(source_id: String) -> void:
	_in_resource_place_mode = true
	refresh_highlights()
	resource_place_mode_started.emit(source_id)


func _handle_resource_place_click(instance_id: String) -> void:
	var card := state.get_card(instance_id)
	if not card or card.controller != local_player:
		return
	var zone := state.zones.get(card.zone_id) as Zone
	if not zone or zone.zone_type != "hand":
		return
	var events := await _decide("choose_hand_resource", instance_id)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	_end_resource_place_mode()


# Player declined the optional placement ("You MAY put a card...").
func decline_hand_resource() -> void:
	if not _in_resource_place_mode:
		return
	var events := await _decide("decline_hand_resource")
	if events.is_empty():
		return
	EventBus.emit_events(events)
	_end_resource_place_mode()


func _end_resource_place_mode() -> void:
	_in_resource_place_mode = false
	resource_place_mode_ended.emit()
	refresh_highlights()


# ── Hand-play mode (Seraph the Exalted) ──────────────────────────────────────
#
# "Put an ally card from your hand into play if its cost is <= the number of
# resources you have." MANDATORY, so unlike Nightbloom's placement there is no
# decline and the pass button offers nothing — only the eligible ally cards
# highlight, and only they are clickable. Everything else is blocked by the
# engine while the choice is pending.

func start_hand_play_mode(source_id: String) -> void:
	_in_hand_play_mode = true
	refresh_highlights()
	hand_play_mode_started.emit(source_id)


func _handle_hand_play_click(instance_id: String) -> void:
	var card := state.get_card(instance_id)
	if not card or card.controller != local_player:
		return
	var events := await _decide("choose_hand_play", instance_id)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	_end_hand_play_mode()


func _end_hand_play_mode() -> void:
	_in_hand_play_mode = false
	hand_play_mode_ended.emit()
	refresh_highlights()


# ── Graveyard selection (quest rewards that target graveyard cards) ───────────

# A card that looks in its owner's DECK: say so first, and the host shows what is
# there. No way back after that — the card must be played. True for the others,
# and once the search is under way.
func _search_deck(card_id: String, req: Dictionary) -> bool:
	if req.get("source", "") != "deck":
		return true
	var events := await _send("search_deck", local_player, card_id)
	EventBus.emit_events(events)
	return not events.is_empty()


# Open the browser for a quest whose reward needs graveyard targets.
func start_graveyard_selection(quest_id: String) -> void:
	if not state or state.priority_player != local_player:
		return
	var card := state.get_card(quest_id)
	var def := db.get_def(card.card_def_id) as CardDef if card and db else null
	var req := StackResolver.get_graveyard_search_requirement(def)
	if req.is_empty() or not await _search_deck(quest_id, req):
		return
	var candidates := StackResolver.get_graveyard_search_candidates(
			state, local_player, req, db)
	# Optional-target rewards (The Missing Diplomat, min 0) with nothing to find:
	# complete the quest immediately with no targets — the reward just fizzles.
	# No browser is opened for an empty candidate list.
	if candidates.is_empty() and int(req.get("min_count", 1)) == 0:
		var complete := PendingAction.make("use_quest", local_player,
				{"quest_id": quest_id})
		var complete_events := await _submit(complete)
		if not complete_events.is_empty():
			EventBus.emit_events(complete_events)
			await _pass_own_proposal(complete)
			refresh_highlights()
		return
	if candidates.size() < int(req.get("min_count", 1)):
		return
	_gy_select_quest_id = quest_id
	graveyard_select_requested.emit(quest_id, candidates,
			int(req.get("min_count", 1)), int(req.get("max_count", 1)))


# Open the browser for a hero power whose effect needs a graveyard target
# (e.g. Sen'zir Beastwalker: "Put a Pet card from your graveyard into your hand").
func start_hero_graveyard_selection(hero_id: String) -> void:
	if not state or state.priority_player != local_player:
		return
	var hero := state.get_card(hero_id)
	var def := db.get_def(hero.card_def_id) as CardDef if hero and db else null
	var req := StackResolver.get_graveyard_search_requirement(def)
	if req.is_empty():
		return
	var candidates := StackResolver.get_graveyard_search_candidates(
			state, local_player, req, db)
	if candidates.size() < int(req.get("min_count", 1)):
		return
	_gy_select_hero_id = hero_id
	graveyard_select_requested.emit(hero_id, candidates,
			int(req.get("min_count", 1)), int(req.get("max_count", 1)))


# Open the browser for an ally/equipment activated power whose effect targets a
# graveyard card (Ophelia Barrows: "Remove target ally card in any graveyard
# from the game"). Candidates come from the card's graveyard_to_rfg segment.
# How many times in a row this power could be used right now: what the resources
# buy, capped by how many candidates there are to spend them on.
func ally_power_max_uses(card_id: String, candidate_count: int) -> int:
	var def := StackResolver.power_source_def(state, card_id, db) if db else null
	if not def:
		return 0
	var ap := StackResolver._ally_activated_power(def)
	var cost: int = max(StackResolver.power_resource_cost(ap, 0), 0)
	var affordable := candidate_count
	if cost > 0:
		affordable = int(state.get_available_resources(local_player) / cost)
	return max(min(affordable, candidate_count), 0)


# `count` > 0 opens the browser for exactly that many cards (Ophelia Barrows,
# after the count dialog). 0 means "ask first if this power is worth asking
# about", then re-enter with the answer.
func start_ally_graveyard_selection(card_id: String, count: int = 0) -> void:
	var card := state.get_card(card_id)
	if not card or not db:
		return
	var def := StackResolver.power_source_def(state, card_id, db)
	var req := StackResolver.get_graveyard_search_requirement(def) if def else {}
	if req.is_empty():
		return
	var candidates := StackResolver.get_graveyard_search_candidates(
			state, local_player, req, db)
	if candidates.size() < int(req.get("min_count", 1)):
		return
	if count <= 0 and StackResolver.power_repeats_by_count(def):
		# Ophelia Barrows: the power is used several times in a row, one card and
		# one resource each — so ask HOW MANY once, then let the browser take
		# exactly that many. Only worth asking when more than one use is possible.
		var max_uses := ally_power_max_uses(card_id, candidates.size())
		if max_uses > 1:
			_gy_count_ally_id = card_id
			x_select_requested.emit(card_id, max_uses)
			return
	var pick_min: int = count if count > 0 else int(req.get("min_count", 1))
	var pick_max: int = count if count > 0 else int(req.get("max_count", 1))
	_gy_select_ally_id = card_id
	graveyard_select_requested.emit(card_id, candidates, pick_min, pick_max)


# A hand Ability whose target(s) live in a graveyard rather than on the board:
# Ancestral Spirit (reanimate one ally, `target_id`) or Cannibalize (exile any
# number of ally cards from BOTH graveyards, `target_ids`). Opens the same
# browser as the ally/quest graveyard searches; the confirm submits play_ability.
func start_ability_graveyard_selection(card_id: String, x_value: int = 0) -> void:
	var card := state.get_card(card_id)
	if not card or not db:
		return
	var def := db.get_def(card.card_def_id) as CardDef
	var req := StackResolver.get_graveyard_search_requirement(def) if def else {}
	if req.is_empty() or not await _search_deck(card_id, req):
		return
	var candidates := StackResolver.get_graveyard_search_candidates(
			state, local_player, req, db)
	# Cold Snap: "…cards with different names…". Copies of one card are
	# indistinguishable in a graveyard, so offering only the FIRST of each name
	# makes every selection the browser can produce a legal one — the engine
	# still enforces the constraint on the submission.
	if req.get("distinct_names", false):
		var seen_names := {}
		var deduped: Array[String] = []
		for cid in candidates:
			var c := state.get_card(cid)
			var cdef := db.get_def(c.card_def_id) as CardDef if c else null
			if not cdef or seen_names.has(cdef.card_name):
				continue
			seen_names[cdef.card_name] = true
			deduped.append(cid)
		candidates = deduped
	# Cannibalize removes "any number" (min 0) and Cold Snap fetches "up to X",
	# so an empty pool is NOT a reason to refuse: the browser still opens so the
	# player can see there is nothing to take and either back out or confirm an
	# empty selection.
	if candidates.size() < int(req.get("min_count", 1)):
		return
	_gy_select_ability_id = card_id
	_gy_select_ability_x  = x_value
	graveyard_select_requested.emit(card_id, candidates,
			int(req.get("min_count", 1)),
			StackResolver.graveyard_max_count(req, x_value))


# True for a hand card whose ADDITIONAL PLAY COST is paid with cards in the
# caster's own graveyard (Eviscerate, `play_cost_rfg_graveyard`). Unlike the
# searches above these picks are a COST, not the effect's target — they ride
# `cost_ids` and the spell still announces a board target of its own.
func _play_cost_uses_graveyard(card_id: String) -> bool:
	if not db or card_id == "":
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return def != null 			and not StackResolver.play_cost_rfg_graveyard_spec(def).is_empty()


# Open the browser for that cost. Returns false when there is nothing to pick
# (an empty pool) so the caller carries on into ordinary board targeting — "up
# to N" includes zero, so a graveyard with no matching card is not a refusal.
func start_play_cost_graveyard_selection(card_id: String) -> bool:
	if not db:
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	if not def:
		return false
	var spec := StackResolver.play_cost_rfg_graveyard_spec(def)
	if spec.is_empty():
		return false
	var candidates := StackResolver.get_play_rfg_cost_candidates(
			state, local_player, def, db)
	if candidates.is_empty():
		return false
	var cost_max: int = int(spec.get("max", 0))
	# Expose Armor: the removed count IS the number of targets, and 707.1d
	# refuses an announcement whose targets can't all be chosen - so the
	# browser's ceiling is the BOARD's, not just the printed five. Asked of the
	# engine (expose_max_targets) so the browser can never offer a pick that
	# can_submit would then reject, which is also what stops the graveyard from
	# ever being over-spent on armor that isn't there.
	if _is_expose_targets(card_id):
		cost_max = StackResolver.expose_max_targets(state, local_player, def, db)
		if cost_max <= 0:
			return false
	_gy_select_cost_id = card_id
	_play_cost_gy_source = ""
	_play_cost_gy_ids = []
	_expose_picked = []
	graveyard_select_requested.emit(card_id, candidates, 0, cost_max)
	return true


# Detect a hand Ability whose targets are graveyard CARDS — reanimate
# (Ancestral Spirit, dest "play"), exile (Cannibalize, dest "rfg") or fetch to
# hand (Call the Spirit, dest "hand"). All open the graveyard browser instead
# of board targeting.
func _ability_uses_graveyard_browser(card_id: String) -> bool:
	return _ability_graveyard_dest(card_id) != ""


func _ability_graveyard_dest(card_id: String) -> String:
	if not db:
		return ""
	var card := state.get_card(card_id)
	if not card:
		return ""
	var def := db.get_def(card.card_def_id) as CardDef
	if not def:
		return ""
	var dest: String = StackResolver.get_graveyard_search_requirement(def).get("dest", "")
	return dest if dest in ["play", "rfg", "hand"] else ""


# True when this card's graveyard picks ride `target_ids` (Cannibalize's "any
# number", Cold Snap's "up to X") rather than a single `target_id`. Asked of the
# engine so the browser's confirm and the submission gate agree.
func _ability_graveyard_multi(card_id: String) -> bool:
	if not db:
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	if not def:
		return false
	return StackResolver.graveyard_pick_is_multi(
			StackResolver.get_graveyard_search_requirement(def))


# UI confirmed a selection: submit the quest completion (or hero power) with
# the announced targets.
func confirm_graveyard_selection(selected_ids: Array) -> void:
	# Eviscerate's additional cost: the picks are PARKED, not submitted — the
	# spell still needs a board target, and nothing is paid until that click, so
	# cancelling out of targeting costs the player nothing.
	if _gy_select_cost_id != "":
		var pc_id := _gy_select_cost_id
		_gy_select_cost_id = ""
		_play_cost_gy_source = pc_id
		_play_cost_gy_ids = []
		for sid: String in selected_ids:
			_play_cost_gy_ids.append(sid)
		var pc_action_type := _action_type_for(pc_id)
		_expose_picked = []
		# Expose Armor: the cost IS the target count (707.1d), so picking
		# nothing announces "destroy 0 target armor" - a legal play with no
		# target to choose. Submit it from here rather than opening a targeting
		# mode that would accept no clicks and could only be escaped.
		if _is_expose_targets(pc_id) and _play_cost_gy_ids.is_empty():
			_targeting_source      = pc_id
			_targeting_action_type = pc_action_type
			await _submit_expose()
			return
		start_targeting(pc_id, pc_action_type,
				_card_dmg_type(pc_id), _card_dmg_amount(pc_id))
		return
	if _gy_select_quest_id != "":
		var quest_id := _gy_select_quest_id
		_gy_select_quest_id = ""
		var action := PendingAction.make("use_quest", local_player,
				{"quest_id": quest_id, "target_ids": selected_ids})
		var events := await _submit(action)
		if events.is_empty():
			refresh_highlights()
			return
		EventBus.emit_events(events)
		refresh_highlights()
		return
	if _gy_select_hero_id != "":
		var hero_id := _gy_select_hero_id
		_gy_select_hero_id = ""
		var target_id: String = selected_ids[0] if not selected_ids.is_empty() else ""
		var action := PendingAction.make("activate_power", local_player,
				{"hero_id": hero_id, "target_id": target_id})
		var events := await _submit(action)
		if events.is_empty():
			refresh_highlights()
			return
		EventBus.emit_events(events)
		await _pass_own_proposal(action)
		refresh_highlights()
		return
	if _gy_select_ability_id != "":
		var ability_id := _gy_select_ability_id
		var ability_x := _gy_select_ability_x
		_gy_select_ability_id = ""
		_gy_select_ability_x  = 0
		_targeting_source = ""
		# Multi-pick searches (Cannibalize's "any number", Cold Snap's "up to X")
		# announce EVERY chosen card as `target_ids`; the mandatory single pick
		# (Ancestral Spirit's reanimate, Call the Spirit's fetch) announces the
		# chosen card as `target_id`.
		var rz_params := {"card_id": ability_id}
		if _ability_graveyard_multi(ability_id):
			rz_params["target_ids"] = selected_ids.duplicate()
		else:
			rz_params["target_id"] = selected_ids[0] if not selected_ids.is_empty() else ""
		if ability_x > 0:
			rz_params["x_value"] = ability_x
		var rz_action := PendingAction.make(_action_type_for(ability_id),
				local_player, rz_params)
		var rz_events := await _submit(rz_action)
		if rz_events.is_empty():
			refresh_highlights()
			return
		EventBus.emit_events(rz_events)
		await _pass_own_proposal(rz_action)
		refresh_highlights()
		return
	if _gy_select_ally_id != "":
		var ally_id := _gy_select_ally_id
		_gy_select_ally_id = ""
		# One announcement per chosen card, each paying its own cost — the count
		# is a UI convenience, so the engine still sees N ordinary uses of the
		# power (Ophelia Barrows). A single-pick power is just the N = 1 case.
		for ap_target: String in selected_ids:
			var ap_action := PendingAction.make("use_ally_power", local_player,
					{"card_id": ally_id, "target_id": ap_target})
			if not StackResolver.can_submit(state, ap_action, db):
				break
			var ap_events := await _submit(ap_action)
			if ap_events.is_empty():
				break
			EventBus.emit_events(ap_events)
		# Deliberately NO auto-pass: an ally power is instant-speed and its user
		# keeps priority, exactly as they do when the target is picked on the
		# board. Passing here made a repeatable power (Ophelia Barrows) usable
		# once per window and handed the opponent the window for free.
		refresh_highlights()
		return


func cancel_graveyard_selection() -> void:
	_gy_select_cost_id = ""
	_play_cost_gy_source = ""
	_play_cost_gy_ids = []
	_expose_picked = []
	_gy_select_quest_id = ""
	_gy_select_hero_id = ""
	_gy_select_ally_id = ""
	_gy_select_ability_id = ""
	_gy_select_ability_x = 0
	_targeting_source = ""
	refresh_highlights()


# ── Quest "exhaust N allies" cost selection (The Love Potion) ──────────────────
# A pre-submission picker, not an engine choice point: the allies are chosen and
# CONFIRMED before use_quest is ever submitted, so cancelling leaves the game
# state byte-identical (no resource spent, no ally exhausted).

func start_ally_exhaust_selection(quest_id: String) -> void:
	var card := state.get_card(quest_id)
	if not card or not db:
		return
	var def := db.get_def(card.card_def_id) as CardDef
	if not def:
		return
	var count := StackResolver.get_quest_ally_exhaust_requirement(def)
	if count <= 0:
		return
	var candidates := StackResolver.get_quest_exhaust_candidates(state, local_player)
	if candidates.size() < count:
		return
	_ally_exhaust_quest_id = quest_id
	ally_exhaust_select_requested.emit(quest_id, candidates, count)


func confirm_ally_exhaust_selection(selected_ids: Array) -> void:
	if _ally_exhaust_quest_id == "":
		return
	var quest_id := _ally_exhaust_quest_id
	_ally_exhaust_quest_id = ""
	var action := PendingAction.make("use_quest", local_player,
			{"quest_id": quest_id, "ally_ids": selected_ids})
	var events := await _submit(action)
	if events.is_empty():
		refresh_highlights()
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(action)
	refresh_highlights()


func cancel_ally_exhaust_selection() -> void:
	_ally_exhaust_quest_id = ""
	refresh_highlights()


# ── Pet sacrifice mode ─────────────────────────────────────────────────────────

func start_pet_sacrifice_mode(candidate_ids: Array) -> void:
	_in_pet_sacrifice_mode = true
	_highlight_color = Palette.HIGHLIGHT_MANDATORY  # red — mandatory pet sacrifice
	_pet_sacrifice_candidates.clear()
	for cid in candidate_ids:
		_pet_sacrifice_candidates.append(cid as String)
	refresh_highlights()
	pet_sacrifice_mode_started.emit(candidate_ids)


func _handle_pet_sacrifice_click(instance_id: String) -> void:
	if instance_id not in _pet_sacrifice_candidates:
		return
	var events := await _decide("choose_pet_sacrifice", instance_id)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	if state.pending_pet_sacrifice_player == "":
		_in_pet_sacrifice_mode = false
		_highlight_color = Palette.HIGHLIGHT_LEGAL
		_pet_sacrifice_candidates.clear()
		pet_sacrifice_mode_ended.emit()
	else:
		_pet_sacrifice_candidates.clear()
		for cid: String in state.pending_pet_sacrifice_ids:
			_pet_sacrifice_candidates.append(cid)
	refresh_highlights()


# ── Equipment sacrifice mode ────────────────────────────────────────────────────

func start_equipment_sacrifice_mode(candidate_ids: Array) -> void:
	_in_equip_sacrifice_mode = true
	_highlight_color = Palette.HIGHLIGHT_MANDATORY  # red — mandatory equipment sacrifice
	_equip_sacrifice_candidates.clear()
	for cid in candidate_ids:
		_equip_sacrifice_candidates.append(cid as String)
	refresh_highlights()
	equipment_sacrifice_mode_started.emit(candidate_ids)


func _handle_equip_sacrifice_click(instance_id: String) -> void:
	if instance_id not in _equip_sacrifice_candidates:
		return
	var events := await _decide("choose_equipment_sacrifice", instance_id)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	if state.pending_equip_sacrifice_player == "":
		_in_equip_sacrifice_mode = false
		_highlight_color = Palette.HIGHLIGHT_LEGAL
		_equip_sacrifice_candidates.clear()
		equipment_sacrifice_mode_ended.emit()
	else:
		_equip_sacrifice_candidates.clear()
		for cid: String in state.pending_equip_sacrifice_ids:
			_equip_sacrifice_candidates.append(cid)
	refresh_highlights()


func start_unique_sacrifice_mode(candidate_ids: Array) -> void:
	_in_unique_sacrifice_mode = true
	_highlight_color = Palette.HIGHLIGHT_MANDATORY  # red — mandatory Unique-duplicate sacrifice
	_unique_sacrifice_candidates.clear()
	for cid in candidate_ids:
		_unique_sacrifice_candidates.append(cid as String)
	refresh_highlights()
	unique_sacrifice_mode_started.emit(candidate_ids)


func _handle_unique_sacrifice_click(instance_id: String) -> void:
	if instance_id not in _unique_sacrifice_candidates:
		return
	var events := await _decide("choose_unique_sacrifice", instance_id)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	if state.pending_unique_sacrifice_player == "":
		_in_unique_sacrifice_mode = false
		_highlight_color = Palette.HIGHLIGHT_LEGAL
		_unique_sacrifice_candidates.clear()
		unique_sacrifice_mode_ended.emit()
	else:
		_unique_sacrifice_candidates.clear()
		for cid: String in state.pending_unique_sacrifice_ids:
			_unique_sacrifice_candidates.append(cid)
	refresh_highlights()


# ── Form sacrifice mode (rule 414.3b — Form (1) tag) ──────────────────────────
# Mirrors the Unique-duplicate sacrifice mode: red highlight on the in-play
# Forms, click one to destroy it (normally the OLD form — shapeshifting).

func start_form_sacrifice_mode(candidate_ids: Array) -> void:
	_in_form_sacrifice_mode = true
	_highlight_color = Palette.HIGHLIGHT_MANDATORY  # red — mandatory Form sacrifice
	_form_sacrifice_candidates.clear()
	for cid in candidate_ids:
		_form_sacrifice_candidates.append(cid as String)
	refresh_highlights()
	form_sacrifice_mode_started.emit(candidate_ids)


func _handle_form_sacrifice_click(instance_id: String) -> void:
	if instance_id not in _form_sacrifice_candidates:
		return
	var events := await _decide("choose_form_sacrifice", instance_id)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	if state.pending_form_sacrifice_player == "":
		_in_form_sacrifice_mode = false
		_highlight_color = Palette.HIGHLIGHT_LEGAL
		_form_sacrifice_candidates.clear()
		form_sacrifice_mode_ended.emit()
	else:
		_form_sacrifice_candidates.clear()
		for cid: String in state.pending_form_sacrifice_ids:
			_form_sacrifice_candidates.append(cid)
	refresh_highlights()


# ── Targeting ──────────────────────────────────────────────────────────────────

# General entry point.  action_type is "propose_combat" or "activate_power".
# dmg_type is the icon key ("fire", "melee", …) or "" for a crosshair cursor.
func start_targeting(source_id: String, action_type: String,
		dmg_type: String, dmg_amount: int = 0) -> void:
	_targeting_source      = source_id
	_targeting_action_type = action_type
	_targeting_dmg_type    = dmg_type
	# A fresh targeting flow always starts from zero points assigned — clear
	# every pick-tracking var from any prior flow, not just Lightning Storm's,
	# or a stale id (possibly for a card that has since left play) lingers and
	# gets repainted SELECTED_TARGET_COLOR by get_selected_target_ids().
	_targeting_first_target = ""
	_mm_target              = ""
	_cd_picks               = {"target_id": "", "target_id_2": ""}
	_chain_lightning_picked = []
	_divided_picked         = []
	_expose_picked          = []
	refresh_highlights()
	targeting_started.emit(source_id, dmg_type, dmg_amount)


# Convenience wrapper: look up the attacker's dmg_type / ATK and enter combat targeting.
# `weapon_id` is set when the player launched the attack off a specific weapon
# (a left-click on it, or "Attack" on its context menu) — the strike is then a foregone
# conclusion, so the cursor previews the post-strike numbers instead of the bare
# hero's.
func start_attack_targeting(attacker_id: String, weapon_id: String = "") -> void:
	var dmg_type   := ""   # default → crosshair; set only when card has an explicit dmg_type
	var dmg_amount := 0
	if db:
		var card := state.get_card(attacker_id)
		if card:
			var def := db.get_def(card.card_def_id) as CardDef
			if def and def.dmg_type != "":
				dmg_type = def.dmg_type.to_lower()
		# The weapon's damage type is the one that will be dealt (303.2b), so it
		# also picks the cursor icon — a hero has no printed type of its own.
		var weapon: CardInstance = state.get_card(weapon_id) if weapon_id != "" else null
		if weapon:
			var wdef := db.get_def(weapon.card_def_id) as CardDef
			if wdef and wdef.dmg_type != "":
				dmg_type = wdef.dmg_type.to_lower()
	if state:
		# Preview the ATK this attacker will actually deal once combat is
		# proposed (rule 601 — it isn't "attacking" yet during target
		# selection, so plain get_atk would omit "while attacking" bonuses
		# like Zorm / Rayder / For the Horde! here), including the weapon it is
		# about to strike with and the typed replacement effects that weapon
		# turns on (Aspect of the Hawk's ranged +1). ATK auras — Hootie's -1,
		# Ryn's +2 — are already inside get_atk, netted before its 0 floor.
		dmg_amount = state.get_atk_if_attacking(attacker_id, db, weapon_id)
		dmg_amount = StackResolver.preview_combat_damage_amount(
			state, db, attacker_id, dmg_amount, weapon_id)
	# Set AFTER the reset in start_targeting so the strike point can auto-strike it.
	start_targeting(attacker_id, "propose_combat", dmg_type, dmg_amount)
	preferred_strike_weapon = weapon_id


# Convenience wrapper for enters-play targeted effects (e.g. Taz'dingo).
func start_enter_play_targeting(card_id: String, dmg_type: String, dmg_amount: int) -> void:
	start_targeting(card_id, "choose_enter_play_target", dmg_type, dmg_amount)


# Convenience wrapper for an ongoing Totem start-of-turn target choice (Searing Totem).
func start_trigger_targeting(card_id: String, dmg_type: String, dmg_amount: int) -> void:
	start_targeting(card_id, "choose_trigger_target", dmg_type, dmg_amount)


# Convenience wrapper for a death-triggered targeted choice — Boneshanks
# ("destroy target ally") or Vexra Darkfall ("target hero"). The pool comes from
# the queued trigger itself (get_active_death_target_targets), so one flow covers
# both and any future death trigger with its own pool.
func start_death_target_targeting(card_id: String) -> void:
	start_targeting(card_id, "choose_death_target", "", 0)


# Convenience wrapper for a quest reward that grants a this-turn effect to a
# target ally — Hidden Enemies' ferocity, The Perfect Stout's attack lock. The
# pool is identical for both, so which grant it is never reaches the router;
# the scene words the prompt from the event's `kind`.
# Mandatory — Esc is absorbed while this targeting is active.
func start_quest_ally_grant_targeting(quest_id: String) -> void:
	start_targeting(quest_id, "choose_quest_ally_grant", "", 0)


# Convenience wrapper for Dragonkin Menace's "ready a hero or ally in your party"
# reward pick. Mandatory — Esc is absorbed while this targeting is active. The
# pool is a CHOICE rather than a target, so Untargetable characters are offered.
func start_quest_ready_targeting(quest_id: String) -> void:
	start_targeting(quest_id, "choose_quest_ready", "", 0)


# Convenience wrapper for Galway Steamwhistle's "one of your weapons" pick.
# Mandatory — Esc is absorbed while this targeting is active. A CHOICE rather
# than a target, so 706 Untargetable does not narrow the pool, and it is only
# ever opened with two or more candidates.
func start_weapon_ready_targeting(source_id: String) -> void:
	start_targeting(source_id, "choose_weapon_ready", "", 0)


# A New Plague: mandatory "destroy an ally in your party" pick (red highlights,
# like the pet sacrifice).
func start_plague_destroy_mode(candidate_ids: Array) -> void:
	_in_plague_destroy_mode = true
	_highlight_color = Palette.HIGHLIGHT_MANDATORY
	_plague_destroy_candidates.clear()
	for cid in candidate_ids:
		_plague_destroy_candidates.append(cid as String)
	refresh_highlights()
	plague_destroy_mode_started.emit(candidate_ids)


# Psychic Scream: mandatory "put an ally from your party into its owner's hand"
# pick. The Plague's red-highlight mode with the destroy swapped for a bounce —
# and, unlike the Plague, the SAME player is asked up to three times, so the
# mode re-arms itself from the next scream_bounce_required event.
func start_scream_bounce_mode(candidate_ids: Array) -> void:
	_in_scream_bounce_mode = true
	_highlight_color = Palette.HIGHLIGHT_MANDATORY
	_scream_bounce_candidates.clear()
	for cid in candidate_ids:
		_scream_bounce_candidates.append(cid as String)
	refresh_highlights()
	scream_bounce_mode_started.emit(candidate_ids)


func _handle_scream_bounce_click(instance_id: String) -> void:
	if instance_id not in _scream_bounce_candidates:
		return
	var events := await _decide("choose_scream_bounce", instance_id)
	if events.is_empty():
		return
	_in_scream_bounce_mode = false
	_highlight_color = Palette.HIGHLIGHT_LEGAL
	_scream_bounce_candidates.clear()
	scream_bounce_mode_ended.emit()
	EventBus.emit_events(events)
	refresh_highlights()


func _handle_plague_destroy_click(instance_id: String) -> void:
	if instance_id not in _plague_destroy_candidates:
		return
	var events := await _decide("choose_plague_destroy", instance_id)
	if events.is_empty():
		return
	_in_plague_destroy_mode = false
	_highlight_color = Palette.HIGHLIGHT_LEGAL
	_plague_destroy_candidates.clear()
	plague_destroy_mode_ended.emit()
	EventBus.emit_events(events)
	refresh_highlights()
	quest_flow_resolved.emit()


# Thwarting Kolkar Aggression: mandatory "turn one of your quests face down"
# pick (red highlights over the player's own face-up quests).
func start_quest_facedown_mode(candidate_ids: Array) -> void:
	_in_quest_facedown_mode = true
	_highlight_color = Palette.HIGHLIGHT_MANDATORY
	_quest_facedown_candidates.clear()
	for cid in candidate_ids:
		_quest_facedown_candidates.append(cid as String)
	refresh_highlights()
	quest_facedown_mode_started.emit(candidate_ids)


func _handle_quest_facedown_click(instance_id: String) -> void:
	if instance_id not in _quest_facedown_candidates:
		return
	var events := await _decide("choose_quest_facedown", instance_id)
	if events.is_empty():
		return
	_in_quest_facedown_mode = false
	_highlight_color = Palette.HIGHLIGHT_LEGAL
	_quest_facedown_candidates.clear()
	quest_facedown_mode_ended.emit()
	EventBus.emit_events(events)
	refresh_highlights()
	quest_flow_resolved.emit()


func targeting_action_type() -> String:
	return _targeting_action_type


# True when the targeting flow currently open CANNOT be backed out of — the
# effect is mandatory, so Esc / right-click only restarts the same pick (see
# playtest `_on_targeting_cancelled`). The prompt says "[mandatory]" instead of
# offering a cancel that doesn't exist.
func targeting_is_mandatory() -> bool:
	match _targeting_action_type:
		"choose_trigger_target":
			# Every turn-start and play trigger is mandatory; a combat trigger may
			# be optional ("you MAY exhaust target hero or ally" — Chops / Voss /
			# Gartok), and then Esc declines it.
			return state == null or not state.pending_trigger_optional
		"choose_death_target", "choose_quest_ally_grant":
			return true
		"choose_enter_play_target":
			# Optional enter-play triggers (Ghank, Karkas, Sister Rot, Bhenn) can
			# be declined; Taz'dingo's "deals damage to target" cannot.
			return state != null and not state.pending_enter_play_effect.is_empty() \
				and not state.pending_enter_play_effect.get("optional", false)
	return false


# Hard abort — the game ENDED while a cursor was up (a damage effect killed a
# hero mid-targeting). Nothing further can ever be announced, so every in-flight
# pick is dropped WITHOUT running any flow's continuation: plain
# cancel_targeting() would treat a multi-modal cast as "this mode declined" and
# open the next prompt, which then floats over the game-over dialog.
func abort_targeting() -> void:
	_reset_multi_modal()
	multi_modal_prompt_closed.emit()
	await cancel_targeting()


# Abort targeting — called by Escape key or scene logic.
func cancel_targeting() -> void:
	# Totemic Call's fire mode declines with Esc / right-click — that drops the
	# ONE mode, not the whole cast, so the remaining prompts still run.
	if _mm_targeting:
		_mm_targeting = false
		_mm_current   = -1
		_targeting_source       = ""
		_targeting_action_type  = ""
		_targeting_dmg_type     = ""
		_targeting_first_target = ""
		# Declining the mode means it contributes no target, so drop the pick
		# here rather than leaving it for the next start_targeting to wipe. It
		# is "" already for Totemic Call (the only shipped multi-modal, whose
		# single targeted mode sets _mm_target only when a target IS clicked) —
		# but leaving a pick alive on a mode that was just declined is what let
		# a stale id survive into an unrelated flow and get repainted
		# SELECTED_TARGET_COLOR by get_selected_target_ids().
		_mm_target              = ""
		targeting_cancelled.emit()
		await _advance_multi_modal()
		return
	_targeting_source       = ""
	_targeting_action_type  = ""
	_targeting_dmg_type     = ""
	preferred_strike_weapon = ""
	_targeting_first_target = ""
	_targeting_x_value      = 0
	_targeting_mode         = -1
	_chain_lightning_picked = []
	_divided_picked         = []
	_expose_picked          = []
	_cd_source = ""
	_cd_phase  = -1
	_cd_picks  = {"target_id": "", "target_id_2": ""}
	# Eviscerate: the parked additional-cost picks die with the cast. Nothing was
	# submitted, so the cards are still sitting in the graveyard.
	_play_cost_gy_source = ""
	_play_cost_gy_ids = []
	# Shield Bash: same — the chosen alternative cost dies with the cast, and
	# the Shield was never exhausted (that happens at submission).
	_alt_cost_id = ""
	refresh_highlights()
	targeting_cancelled.emit()


# ── Modal spells (rule 707.1c — "Choose one:", Natural Selection) ───────────────
# The mode is picked BEFORE targeting: clicking the card emits
# modal_choice_opened; the scene shows one button per mode label and calls
# choose_modal_mode(index), which enters the normal instant targeting flow with
# the chosen mode index riding on the submission (params.mode).

# ── Shield Bash (azeroth_147) — the alternative-cost prompt ──────────────────
# "You may exhaust one of your Shields rather than pay Shield Bash's cost."
#
# The player is asked ONLY on a real decision — both routes actually open. With
# no ready Shield the resource route is the only one and nothing is asked; with
# a ready Shield but not enough resources the Shield is taken silently. That is
# the difference between a choice and a nag, and it is also why the engine gate
# (_shield_alt_cost_ok) is the authority: the router never offers a route
# can_submit would refuse.
#
# Nothing reaches the engine until the whole flow finishes (the target click),
# so Cancel and Esc are free at every step.
func _open_alt_cost_choice(card_id: String) -> bool:
	if not db or not state:
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	if def == null or not StackResolver.has_shield_alt_cost(def):
		return false
	var shields := StackResolver.get_shield_alt_cost_candidates(state, local_player, db)
	if shields.is_empty():
		return false          # only the resource route exists — don't ask
	var cost: int = state.get_play_cost(card_id, db, 0)
	if cost > state.get_available_resources(local_player):
		_alt_cost_id = shields[0]   # only the Shield route exists — take it
		return false
	_alt_cost_pending_card = card_id
	alt_cost_choice_opened.emit(card_id, shields, cost)
	return true


# The scene answers with a shield instance id, or "" for the resource route.
func choose_alt_cost(shield_id: String) -> void:
	var card_id := _alt_cost_pending_card
	_alt_cost_pending_card = ""
	alt_cost_choice_cancelled.emit()   # the scene removes its buttons either way
	if card_id == "":
		return
	_alt_cost_id = shield_id
	var action_type := _action_type_for(card_id)
	if await _begin_play_flow(card_id, action_type):
		return
	# Nothing else to ask (a future targetless card on this cost): submit here,
	# mirroring handle_card_click's fallback.
	var action := PendingAction.make(action_type, local_player,
			_params_for(card_id, action_type))
	_alt_cost_id = ""
	var events := await _submit(action)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(action)
	refresh_highlights()


func cancel_alt_cost() -> void:
	_alt_cost_pending_card = ""
	_alt_cost_id = ""
	alt_cost_choice_cancelled.emit()


func _is_modal(card_id: String) -> bool:
	if not db:
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return def != null and StackResolver.is_modal_def(def)


func _open_modal_choice(card_id: String) -> void:
	_modal_pending_card = card_id
	var def := db.get_def(state.get_card(card_id).card_def_id) as CardDef
	var labels: Array = []
	for mode in StackResolver.modal_modes(def):
		labels.append(_modal_mode_label(mode))
	modal_choice_opened.emit(card_id, labels)


func _modal_mode_label(mode_effect: String) -> String:
	var parts := mode_effect.split(":")
	match parts[0]:
		"deal_damage_to_target":
			if parts.size() > 2:
				return "Deal %s %s damage" % [parts[1], parts[2]]
		"heal_target":
			if parts.size() > 1:
				return "Heal %s damage" % parts[1]
		"interrupt_ability":
			return "Interrupt an ability targeting your hero"
		"remove_attackers":
			return "Remove all attackers from combat"
	return mode_effect


func choose_modal_mode(mode_index: int) -> void:
	var card_id := _modal_pending_card
	_modal_pending_card = ""
	modal_choice_cancelled.emit()   # the scene removes its buttons either way
	if card_id == "" or not _is_modal(card_id):
		return
	var def := db.get_def(state.get_card(card_id).card_def_id) as CardDef
	var modes := StackResolver.modal_modes(def)
	if mode_index < 0 or mode_index >= modes.size():
		return
	_targeting_mode = mode_index
	# Mode-aware targeting (Escape Artist): a mode that announces no target
	# ("…remove all attackers from combat") has nothing to point at, so the mode
	# button IS the submission — entering targeting mode would strand the player
	# with no legal click.
	if StackResolver.mode_target_kind(modes[mode_index]) == "":
		var act := PendingAction.make(_action_type_for(card_id), local_player,
			{"card_id": card_id, "mode": mode_index})
		_targeting_mode = -1
		var events := await _submit(act)
		if events.is_empty():
			return
		EventBus.emit_events(events)
		await _pass_own_proposal(act)
		refresh_highlights()
		return
	var parts := (modes[mode_index] as String).split(":")
	var dmg_type := ""
	var amount := 0
	match parts[0]:
		"deal_damage_to_target":
			dmg_type = parts[2].to_lower() if parts.size() > 2 else ""
			amount   = _preview_dmg(int(parts[1]) if parts.size() > 1 else 0, dmg_type, true)
		"heal_target":
			dmg_type = "heal"
			amount   = int(parts[1]) if parts.size() > 1 else 0
	start_targeting(card_id, "play_instant", dmg_type, amount)


# ── Multi-modal spells (rule 707.1c — "Choose one or more", Totemic Call) ──────
# Clicking the card walks the AVAILABLE modes in printed order, one prompt at a
# time. A mode whose totem the player doesn't control is never offered at all,
# which is the whole reason the prompts are built from the engine's own
# available_totem_modes() rather than from the def: the interface and the
# legality gate then cannot disagree about what is choosable.
#
# Everything is collected BEFORE submitting, because both the modes (707.1c) and
# the fire target (707.1d) are announcement-time choices. Nothing has reached the
# engine until the last answer, so cancelling costs nothing. Answering "no" to
# every prompt cancels the cast — "one or more" cannot be satisfied by zero.
#
# The WEAPON pick of the Air mode is deliberately NOT here: which weapon readies
# is a RESOLUTION choice (709.2b), so it opens later through Galway
# Steamwhistle's existing point — and, as there, only when there are two or more
# to choose between.

func _is_multi_modal(card_id: String) -> bool:
	if not db:
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return def != null and StackResolver.is_multi_modal_def(def)


func _open_multi_modal(card_id: String) -> void:
	_reset_multi_modal()
	var def := db.get_def(state.get_card(card_id).card_def_id) as CardDef
	_mm_card  = card_id
	_mm_queue = StackResolver.available_totem_modes(state, def, local_player, db)
	if _mm_queue.is_empty():
		_reset_multi_modal()
		return
	await _advance_multi_modal()


# Ask about the next available mode, or submit once the queue is drained.
func _advance_multi_modal() -> void:
	if _mm_card == "":
		return
	if _mm_queue.is_empty():
		await _submit_multi_modal()
		return
	var def := db.get_def(state.get_card(_mm_card).card_def_id) as CardDef
	var modes := StackResolver.totem_modes(def)
	_mm_current = _mm_queue.pop_front()
	var effect := String(modes[_mm_current].get("effect", ""))
	if StackResolver.mode_target_kind(effect) != "":
		# The targeted mode (fire) asks by opening the target picker: clicking a
		# character chooses the mode AND its target in one go, while Esc /
		# right-click declines this mode alone and moves on.
		_mm_targeting = true
		var parts := effect.split(":")
		var dmg_type := parts[2].to_lower() if parts.size() > 2 else ""
		var amount := _preview_dmg(int(parts[1]) if parts.size() > 1 else 0, dmg_type, true)
		start_targeting(_mm_card, "play_instant", dmg_type, amount)
		return
	multi_modal_prompt.emit(_mm_card, _mm_current,
		_multi_modal_label(String(modes[_mm_current].get("element", "")), effect))


# The scene's yes/no answer for a non-targeted mode.
func answer_multi_modal(yes: bool) -> void:
	if _mm_card == "" or _mm_current < 0:
		return
	multi_modal_prompt_closed.emit()
	if yes:
		_mm_chosen.append(_mm_current)
	_mm_current = -1
	await _advance_multi_modal()


func _submit_multi_modal() -> void:
	var card_id := _mm_card
	var chosen := _mm_chosen.duplicate()
	var target := _mm_target
	_reset_multi_modal()
	if card_id == "" or chosen.is_empty():
		# Declining everything is a cancelled cast, not an empty announcement.
		refresh_highlights()
		return
	var params := {"card_id": card_id, "modes": chosen}
	if target != "":
		params["target_id"] = target
	var action := PendingAction.make("play_instant", local_player, params)
	if not StackResolver.can_submit(state, action, db):
		refresh_highlights()
		return
	var events := await _submit(action)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(action)
	refresh_highlights()


# Abort the whole announcement (the popup's Cancel, or Esc on a yes/no
# prompt). Nothing has been submitted, so the game state is untouched.
func cancel_multi_modal() -> void:
	if _mm_card == "":
		return
	_reset_multi_modal()
	multi_modal_prompt_closed.emit()
	refresh_highlights()


func _reset_multi_modal() -> void:
	_mm_card      = ""
	_mm_queue     = []
	_mm_chosen    = []
	_mm_current   = -1
	_mm_target    = ""
	_mm_targeting = false


func _multi_modal_label(element: String, effect: String) -> String:
	var head := element.capitalize()
	var parts := effect.split(":")
	match parts[0]:
		"ready_hero_and_melee_weapon":
			return "%s: ready your hero and one of your Melee weapons?" % head
		"party_allies_atk_this_turn":
			return "%s: allies in your party have +%s ATK this turn?" % [
				head, parts[1] if parts.size() > 1 else "1"]
		"draw":
			return "%s: draw %s cards?" % [head, parts[1] if parts.size() > 1 else "1"]
		"deal_damage_to_target":
			return "%s: deal %s %s damage to target hero or ally?" % [
				head, parts[1] if parts.size() > 1 else "0",
				parts[2].to_lower() if parts.size() > 2 else ""]
	return "%s: %s" % [head, effect]


# Is the active targeting flow a modal interrupt mode (Escape Artist)? The mode
# index rides _targeting_mode, so this is the one thing that distinguishes a
# chain-link pick from an ordinary hero-or-ally pick.
func _is_interrupt_mode() -> bool:
	if _targeting_source == "" or not db:
		return false
	var card := state.get_card(_targeting_source)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	if not def:
		return false
	# Counterspell: a top-level interrupt has no mode index at all — the whole
	# card is the interrupt, so the targeting flow is a chain pick from the click.
	if StackResolver.is_plain_interrupt_def(def):
		return true
	if _targeting_mode < 0:
		return false
	var modes := StackResolver.modal_modes(def)
	if _targeting_mode >= modes.size():
		return false
	return StackResolver.mode_target_kind(modes[_targeting_mode]) == "interrupt_ability"


# Does this hand card interrupt from a top-level segment (Counterspell)? Its
# targets are chain links, so _begin_play_from_hand enters targeting directly
# rather than looking for a board target.
func _is_plain_interrupt(card_id: String) -> bool:
	if not db:
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return def != null and StackResolver.is_plain_interrupt_def(def)


func cancel_modal_choice() -> void:
	_modal_pending_card = ""
	modal_choice_cancelled.emit()


func _handle_targeting_click(instance_id: String) -> void:
	# Crushing Blow: handled AHEAD of the per-action-type match, because the
	# flow is identical whichever way the card is played and the branch is
	# useless in only one of them — living inside the play_instant handler is
	# what made it unreachable for Crushing Blow, a plain (sorcery-speed)
	# Ability, whose clicks route to _handle_ability_targeting_click.
	# BOTH kinds are offered at once and the player picks in whatever order
	# they like — clicking a weapon first then continues onto armor, and vice
	# versa. Clicking the SPELL itself finishes the cast with whatever has been
	# picked so far (Chain Lightning's early-submit gesture); Esc/right-click
	# still cancels the whole thing.
	if _is_choose_destroy(_targeting_source) and _cd_phase >= 0:
		if instance_id == _targeting_source:
			if _cd_has_pick():
				await _finish_choose_destroy()
			return
		var cd_key := _cd_slot_for(instance_id)
		if cd_key == "":
			return
		var cd_params: Dictionary = _cd_picks.duplicate()
		cd_params["card_id"] = _cd_source
		cd_params[cd_key] = instance_id
		var cd_probe := PendingAction.make(_targeting_action_type, local_player, cd_params)
		if not StackResolver.can_submit(state, cd_probe, db):
			return
		_cd_picks[cd_key] = instance_id
		await _advance_choose_destroy(0)
		return
	# Expose Armor: X armor clicks, X already fixed by the additional cost.
	# Handled AHEAD of the match for the same reason as Crushing Blow above -
	# it is a plain (sorcery-speed) Ability, so its clicks route to
	# _handle_ability_targeting_click and a branch inside the INSTANT handler
	# would simply never be reached.
	if _is_expose_targets(_targeting_source):
		await _handle_expose_click(instance_id)
		return
	match _targeting_action_type:
		"propose_combat":            await _handle_combat_targeting_click(instance_id)
		"activate_power":            await _handle_power_targeting_click(instance_id)
		"activate_power_x":          await _handle_x_power_targeting_click(instance_id)
		"choose_enter_play_target":  await _handle_enter_play_targeting_click(instance_id)
		"choose_trigger_target":       await _handle_trigger_targeting_click(instance_id)
		"choose_death_target":       await _handle_death_target_targeting_click(instance_id)
		"choose_quest_ally_grant":     await _handle_quest_ally_grant_targeting_click(instance_id)
		"choose_quest_ready":        await _handle_quest_ready_targeting_click(instance_id)
		"choose_weapon_ready":       await _handle_weapon_ready_targeting_click(instance_id)
		"play_instant":              await _handle_instant_targeting_click(instance_id)
		"play_ability":              await _handle_ability_targeting_click(instance_id)
		"use_ally_power":            await _handle_ally_power_targeting_click(instance_id)


func _handle_combat_targeting_click(instance_id: String) -> void:
	var legal := StackResolver.get_legal_defenders(state, _targeting_source, db)
	if instance_id in legal:
		var action := PendingAction.make("propose_combat", local_player, {
			"attacker_id": _targeting_source, "defender_id": instance_id,
		})
		_targeting_source = ""
		targeting_cancelled.emit()
		var events := await _submit(action)
		if events.is_empty():
			return
		EventBus.emit_events(events)
		await _pass_own_proposal(action)
		refresh_highlights()
	elif instance_id == _targeting_source:
		await cancel_targeting()


func _handle_enter_play_targeting_click(instance_id: String) -> void:
	var action := PendingAction.make("choose_enter_play_target", local_player, {
		"source_card_id": _targeting_source, "target_id": instance_id,
	})
	if StackResolver.can_submit(state, action, db):
		var events := await _submit(action)
		EventBus.emit_events(events)
		# cancel_targeting fires targeting_cancelled; playtest._on_targeting_cancelled
		# checks pending_actions for an existing choose_enter_play_target before restarting.
		await cancel_targeting()
		await _pass_own_proposal(action)
		refresh_highlights()
	elif instance_id == _targeting_source:
		await cancel_targeting()


func _handle_trigger_targeting_click(instance_id: String) -> void:
	# Ongoing Totem start-of-turn damage (Searing Totem). The TARGET choice is a
	# mandatory direct-call point; choose_trigger_target then puts the trigger on the
	# chain and opens a priority window (the emitted action_proposed drives the
	# scene's _drain_passes) before the damage resolves (rule 501.1a / 410).
	if instance_id in StackResolver.get_active_trigger_targets(state, db):
		var events := await _decide("choose_trigger_target", instance_id)
		await cancel_targeting()
		EventBus.emit_events(events)
		# The scene resumes driving the turn (and handles any next queued totem).
		trigger_target_resolved.emit()


func _handle_death_target_targeting_click(instance_id: String) -> void:
	# Boneshanks death trigger. Mandatory, direct-call resolution (no chain) —
	# like the totem choice. Resolving may open the next queued death trigger.
	if instance_id in StackResolver.get_active_death_target_targets(state, db):
		var events := await _decide("choose_death_target", instance_id)
		await cancel_targeting()
		EventBus.emit_events(events)
		death_target_resolved.emit()


func _handle_quest_ally_grant_targeting_click(instance_id: String) -> void:
	# Hidden Enemies reward pick. Mandatory, direct-call resolution (no chain).
	if instance_id in StackResolver.get_quest_ally_grant_targets(state, db):
		var events := await _decide("choose_quest_ally_grant_target", instance_id)
		await cancel_targeting()
		EventBus.emit_events(events)
		quest_flow_resolved.emit()


func _handle_quest_ready_targeting_click(instance_id: String) -> void:
	# Dragonkin Menace / A Refugee's Quandary reward pick. Mandatory, direct-call
	# resolution (no chain). The pool depends on which reward opened the point,
	# so ask the active-pool reader rather than naming a flavour here.
	if instance_id in StackResolver.get_active_quest_ready_candidates(state, db):
		var events := await _decide("choose_quest_ready_target", instance_id)
		await cancel_targeting()
		EventBus.emit_events(events)
		quest_flow_resolved.emit()


func _handle_weapon_ready_targeting_click(instance_id: String) -> void:
	# Galway Steamwhistle's weapon pick. Mandatory, direct-call resolution (no
	# chain) — the power's resolution is already done, this is the last half.
	if instance_id in StackResolver.get_weapon_ready_candidates(
			state, state.pending_weapon_ready_player, db):
		var events := await _decide("choose_weapon_ready", instance_id)
		await cancel_targeting()
		EventBus.emit_events(events)
		quest_flow_resolved.emit()


func _handle_ability_targeting_click(instance_id: String) -> void:
	# Chain Lightning: up to 3 targets, one click per wave — see
	# _handle_chain_lightning_click / _submit_chain_lightning below.
	if _is_multi_target(_targeting_source):
		await _handle_chain_lightning_click(instance_id)
		return
	# Lightning Storm: one click per point of X (see _handle_divided_click).
	if _is_divided_damage(_targeting_source):
		await _handle_divided_click(instance_id)
		return
	var action := PendingAction.make("play_ability", local_player,
		_instant_params(_targeting_source, instance_id))
	if StackResolver.can_submit(state, action, db):
		_targeting_source = ""
		_targeting_x_value = 0
		targeting_cancelled.emit()
		var events := await _submit(action)
		if not events.is_empty():
			EventBus.emit_events(events)
			await _pass_own_proposal(action)
		refresh_highlights()
	elif instance_id == _targeting_source:
		await cancel_targeting()


# ── Chain Lightning (azeroth_106) — up to 3 announced targets ─────────────────
#
# 1st target: mandatory. 2nd/3rd: optional "may" targets — the player stops
# early by pressing Space / the pass button (pass_priority_action() checks
# _chain_lightning_picked and submits instead of passing, mirroring the
# "Sacrifice a pet [Space]" pass-button-repurposing pattern). Clicking the
# source card again before any target is picked cancels, same as other
# targeting modes.

# True for any multi-target announced-in-order spell: Chain Lightning
# (play_ability) and Multi-Shot (play_instant). Both drive the same picking
# flow below; the action_type is looked up per card via _action_type_for.
func _is_multi_target(card_id: String) -> bool:
	if not db or card_id == "":
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	if not def:
		return false
	return StackResolver._has_effect_flag_prefix(def, "chain_lightning") \
		or StackResolver._has_effect_flag_prefix(def, "multi_shot") \
		or StackResolver.is_cleave_def(def) \
		or StackResolver.is_two_target_weapon_damage_def(def)


# The slot cap for a multi-target card — 3 for Chain Lightning / Multi-Shot,
# 2 for Cleave ("up to TWO target allies"). Read once per click sequence
# rather than hardcoded, so _chain_lightning_params/_handle_chain_lightning_click
# stay a single shared flow for every card on this key.
func _multi_target_max(card_id: String) -> int:
	if not db or card_id == "":
		return 3
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return 2 if def and (StackResolver.is_cleave_def(def) \
			or StackResolver.is_two_target_weapon_damage_def(def)) else 3


func _chain_lightning_params(extra_target_id: String = "") -> Dictionary:
	var params := {"card_id": _targeting_source}
	var keys := ["target_id", "target_id_2", "target_id_3"]
	var max_n := _multi_target_max(_targeting_source)
	for i in _chain_lightning_picked.size():
		params[keys[i]] = _chain_lightning_picked[i]
	if extra_target_id != "" and _chain_lightning_picked.size() < max_n:
		params[keys[_chain_lightning_picked.size()]] = extra_target_id
	return params


func _handle_chain_lightning_click(instance_id: String) -> void:
	if instance_id == _targeting_source:
		if _chain_lightning_picked.is_empty():
			await cancel_targeting()
		else:
			# Clicking the source again after the mandatory 1st target skips
			# any remaining optional targets, same as pressing Space.
			await _submit_chain_lightning()
		return
	var max_n := _multi_target_max(_targeting_source)
	if _chain_lightning_picked.size() >= max_n or instance_id in _chain_lightning_picked:
		return
	var probe := PendingAction.make(_action_type_for(_targeting_source), local_player,
		_chain_lightning_params(instance_id))
	if not StackResolver.can_submit(state, probe, db):
		return
	_chain_lightning_picked.append(instance_id)
	if _chain_lightning_picked.size() >= max_n:
		await _submit_chain_lightning()
	else:
		# Re-emit to refresh the cursor/status text and re-highlight remaining targets.
		# Chain Lightning's amount steps down per target (3/2/1) — show the next one.
		var next_amount := _chain_lightning_amount_for(_targeting_source, _chain_lightning_picked.size())
		targeting_started.emit(_targeting_source, _targeting_dmg_type, next_amount)
		refresh_highlights()


func _submit_chain_lightning() -> void:
	var action := PendingAction.make(_action_type_for(_targeting_source), local_player,
		_chain_lightning_params())
	_targeting_source       = ""
	_chain_lightning_picked = []
	targeting_cancelled.emit()
	var events := await _submit(action)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(action)
	refresh_highlights()


# ── Lightning Storm (dark_portal_98) — X clicks, one per point of damage ──────
#
# The X is picked first (the shared X-select dialog, since the card costs
# "2+X"), then the player clicks an ally once per point: X clicks total, the
# SAME ally may be clicked repeatedly, and the status line counts "N / X
# target". Nothing is submitted until the last point is assigned — Esc (or
# clicking the spell) cancels the whole cast, since no cost has been paid yet.

func _is_divided_damage(card_id: String) -> bool:
	if not db or card_id == "":
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return StackResolver.is_divided_damage_def(def)


# [points assigned so far, total X] for the current divided-damage cast, so the
# scene can render the "N / X target" prompt. [0, 0] when none is in progress.
func divided_progress() -> Array:
	if _targeting_source == "" or not _is_divided_damage(_targeting_source):
		return [0, 0]
	return [_divided_picked.size(), _targeting_x_value]


# Probe/submission params. `_divided_probe` relaxes the "exactly X picks" rule
# in StackResolver._can_play_divided_damage so a partial list can be tested one
# click at a time; it is never set on the real submission.
func _divided_params(extra_target_id: String = "", probe := false) -> Dictionary:
	var picks: Array[String] = _divided_picked.duplicate()
	if extra_target_id != "":
		picks.append(extra_target_id)
	var params := {
		"card_id":   _targeting_source,
		"x_value":   _targeting_x_value,
		"target_ids": picks,
	}
	if probe:
		params["_divided_probe"] = true
	return params


func _handle_divided_click(instance_id: String) -> void:
	if instance_id == _targeting_source:
		await cancel_targeting()
		return
	if _divided_picked.size() >= _targeting_x_value:
		return
	var probe := PendingAction.make(_action_type_for(_targeting_source), local_player,
		_divided_params(instance_id, true))
	if not StackResolver.can_submit(state, probe, db):
		return
	_divided_picked.append(instance_id)
	if _divided_picked.size() >= _targeting_x_value:
		await _submit_divided()
		return
	# Re-emit to refresh the "N / X target" prompt and the cursor's remaining
	# point count; every legal ally stays legal (repeats are allowed).
	targeting_started.emit(_targeting_source, _targeting_dmg_type,
		_targeting_x_value - _divided_picked.size())
	refresh_highlights()


func _submit_divided() -> void:
	var action := PendingAction.make(_action_type_for(_targeting_source), local_player,
		_divided_params())
	_targeting_source  = ""
	_divided_picked    = []
	_targeting_x_value = 0
	targeting_cancelled.emit()
	var events := await _submit(action)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(action)
	refresh_highlights()


# -- Expose Armor (azeroth_98) - X armor clicks, X fixed by the cost already paid
#
# Rule 707.1d in the interface: with a variable number of targets "you must first
# choose that number and then choose those targets". Here the number IS the
# additional cost, so it is settled in the graveyard browser before board
# targeting ever opens - which is the order Eviscerate's cost already used (there
# so the cursor could show the real damage). By the time the player starts
# clicking, X is fixed, and the flow is Lightning Storm's "click X times" with
# two changes: repeats are refused (706.1 - a card may be chosen only once per
# instance of the word "target"), and the count comes from `_play_cost_gy_ids`
# rather than from an X dialog.
#
# Nothing is submitted until the last click, so Esc / clicking the spell cancels
# the whole cast for free - the exile is paid at announcement, and there has been
# no announcement yet. X = 0 never opens targeting at all; see
# confirm_graveyard_selection, which submits it straight from the browser.
func _is_expose_targets(card_id: String) -> bool:
	if not db or card_id == "":
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return def != null and StackResolver.is_destroy_targets_per_cost_def(def)


# [picked so far, total X] for the cast in progress, so the scene can render an
# "N / X target" prompt. [0, 0] when none is in progress.
func expose_progress() -> Array:
	if _targeting_source == "" or not _is_expose_targets(_targeting_source):
		return [0, 0]
	return [_expose_picked.size(), _play_cost_gy_ids.size()]


# Probe/submission params. `_expose_probe` relaxes ONLY the "exactly X picks"
# rule in StackResolver._can_play_destroy_targets_per_cost, so a partial list can
# be tested one click at a time; a real submission never carries it.
func _expose_params(extra_target_id: String = "", probe := false) -> Dictionary:
	var picks: Array[String] = _expose_picked.duplicate()
	if extra_target_id != "":
		picks.append(extra_target_id)
	var params := {
		"card_id":    _targeting_source,
		"target_ids": picks,
		"cost_ids":   _play_cost_gy_ids.duplicate(),
	}
	if probe:
		params["_expose_probe"] = true
	return params


func _handle_expose_click(instance_id: String) -> void:
	if instance_id == _targeting_source:
		await cancel_targeting()
		return
	var want := _play_cost_gy_ids.size()
	if _expose_picked.size() >= want or instance_id in _expose_picked:
		return
	var probe := PendingAction.make(_action_type_for(_targeting_source), local_player,
		_expose_params(instance_id, true))
	if not StackResolver.can_submit(state, probe, db):
		return
	_expose_picked.append(instance_id)
	if _expose_picked.size() >= want:
		await _submit_expose()
		return
	# Re-emit to refresh the "N / X target" prompt and drop the armor just picked
	# out of the highlighted pool - unlike Lightning Storm, it can't be re-picked.
	targeting_started.emit(_targeting_source, _targeting_dmg_type,
		want - _expose_picked.size())
	refresh_highlights()


func _submit_expose() -> void:
	var action := PendingAction.make(_action_type_for(_targeting_source), local_player,
		_expose_params())
	_targeting_source    = ""
	_expose_picked       = []
	_play_cost_gy_source = ""
	_play_cost_gy_ids    = []
	targeting_cancelled.emit()
	var events := await _submit(action)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(action)
	refresh_highlights()


# Remaining legal armor for the current Expose Armor click - the resolver's own
# pool, filtered through can_submit like every other targeting mode, so an armor
# already picked drops out by itself (the announce refuses a repeat).
func _get_expose_targets(card_id: String) -> Array:
	var result: Array = []
	if not db:
		return result
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	if not def:
		return result
	var kind := StackResolver.destroy_targets_per_cost_kind(def)
	var atype := _action_type_for(card_id)
	for cid in StackResolver.get_destroy_kind_candidates(state, db, kind):
		var probe := PendingAction.make(atype, local_player,
			_expose_params(cid, true))
		if StackResolver.can_submit(state, probe, db):
			result.append(cid)
	return result


func _handle_instant_targeting_click(instance_id: String) -> void:
	# Totemic Call's fire mode: the click chooses the mode AND its target, but
	# does NOT submit — the remaining modes still have to be asked about, and
	# every mode is announced together (707.1c).
	if _mm_targeting and _targeting_source == _mm_card:
		var probe_modes := _mm_chosen.duplicate()
		probe_modes.append(_mm_current)
		var mm_probe := PendingAction.make("play_instant", local_player,
			{"card_id": _mm_card, "modes": probe_modes, "target_id": instance_id})
		if not StackResolver.can_submit(state, mm_probe, db):
			return
		_mm_target = instance_id
		_mm_chosen.append(_mm_current)
		_mm_current   = -1
		_mm_targeting = false
		_targeting_source      = ""
		_targeting_action_type = ""
		_targeting_dmg_type    = ""
		targeting_cancelled.emit()
		await _advance_multi_modal()
		return
	if _is_multi_target(_targeting_source):
		await _handle_chain_lightning_click(instance_id)
		return
	if _is_divided_damage(_targeting_source):
		await _handle_divided_click(instance_id)
		return
	# Ravenous Bite: phase 1 picks the +ATK ally, phase 2 the -ATK ally.
	if _is_atk_swing(_targeting_source) and _targeting_first_target == "":
		if instance_id == _targeting_source:
			await cancel_targeting()
			return
		var probe := PendingAction.make("play_instant", local_player,
			_instant_params(_targeting_source, instance_id))
		if not StackResolver.can_submit(state, probe, db):
			return
		_targeting_first_target = instance_id
		# Re-emit so the prompt switches to the -ATK half and the remaining
		# legal allies re-highlight (the same ally stays legal — it may be
		# named twice, netting 0).
		targeting_started.emit(_targeting_source, "atk_down", 0)
		refresh_highlights()
		return
	# Skewer: phase 1 CHOOSES the source ally (own party only), phase 2 targets
	# the ally it damages. Phase 2's cursor shows that ally's live ATK, which is
	# the damage it will deal (read again at resolution).
	if _is_ally_atk_damage(_targeting_source) and _targeting_first_target == "":
		if instance_id == _targeting_source:
			await cancel_targeting()
			return
		var sk_probe := PendingAction.make(_action_type_for(_targeting_source),
			local_player, _instant_params(_targeting_source, instance_id))
		if not StackResolver.can_submit(state, sk_probe, db):
			return
		_targeting_first_target = instance_id
		targeting_started.emit(_targeting_source,
			_skewer_source_dmg_type(instance_id), state.get_atk(instance_id, db))
		refresh_highlights()
		return
	# Sever the Cord: phase 1 picks the ally sacrificed as an additional cost
	# (own party only), phase 2 the destroy target.
	if _is_play_cost_sacrifice(_targeting_source) and _targeting_first_target == "":
		if instance_id == _targeting_source:
			await cancel_targeting()
			return
		var sac_probe := PendingAction.make(_action_type_for(_targeting_source),
			local_player, _instant_params(_targeting_source, instance_id))
		if not StackResolver.can_submit(state, sac_probe, db):
			return
		_targeting_first_target = instance_id
		# Re-emit so the prompt switches to the destroy half and the legal
		# targets (either party) re-highlight.
		targeting_started.emit(_targeting_source, "destroy", 0)
		refresh_highlights()
		return
	# Shock and Soothe: phase 1 picks the damage target, phase 2 the heal target.
	if _is_instant_damage_and_heal(_targeting_source) and _targeting_first_target == "":
		if instance_id == _targeting_source:
			await cancel_targeting()
			return
		var dh_probe := PendingAction.make("play_instant", local_player,
			_instant_params(_targeting_source, instance_id))
		if not StackResolver.can_submit(state, dh_probe, db):
			return
		_targeting_first_target = instance_id
		# Re-emit so the prompt switches to the heal half and the remaining legal
		# characters re-highlight (the damage target itself drops out — "another").
		targeting_started.emit(_targeting_source, "heal", 0)
		refresh_highlights()
		return
	var action := PendingAction.make("play_instant", local_player,
		_instant_params(_targeting_source, instance_id))
	if StackResolver.can_submit(state, action, db):
		_targeting_source = ""
		_targeting_mode   = -1
		_targeting_x_value = 0
		_targeting_first_target = ""
		targeting_cancelled.emit()
		await _submit_play_or_warn(action)
	elif instance_id == _targeting_source:
		# Ravenous Bite phase 2: clicking the spell again steps back to the
		# +ATK pick instead of cancelling the whole cast.
		if _is_atk_swing(_targeting_source) and _targeting_first_target != "":
			_targeting_first_target = ""
			targeting_started.emit(_targeting_source, "atk_up", 0)
			refresh_highlights()
			return
		# Skewer phase 2: clicking the spell again steps back to the source
		# pick. Nothing has been announced yet, so this is free.
		if _is_ally_atk_damage(_targeting_source) and _targeting_first_target != "":
			_targeting_first_target = ""
			targeting_started.emit(_targeting_source, "skewer_source", 0)
			refresh_highlights()
			return
		# Sever the Cord phase 2: clicking the spell again steps back to the
		# sacrifice pick instead of cancelling the whole cast. Nothing has been
		# paid yet — the sacrifice is destroyed only on submission.
		if _is_play_cost_sacrifice(_targeting_source) and _targeting_first_target != "":
			_targeting_first_target = ""
			targeting_started.emit(_targeting_source, "sacrifice", 0)
			refresh_highlights()
			return
		# Shock and Soothe phase 2: same step-back to the damage pick.
		if _is_instant_damage_and_heal(_targeting_source) and _targeting_first_target != "":
			_targeting_first_target = ""
			targeting_started.emit(_targeting_source,
				_card_dmg_type(_targeting_source), _card_dmg_amount(_targeting_source))
			refresh_highlights()
			return
		await cancel_targeting()


func _handle_power_targeting_click(instance_id: String) -> void:
	# Two-phase for radak_pet_sacrifice: first click = Pet to sacrifice, second = damage target.
	if _is_radak_power(_targeting_source):
		if _targeting_first_target == "":
			# Phase 1: validate as an owned Pet via can_submit probe.
			var probe := PendingAction.make("activate_power", local_player, {
				"hero_id": _targeting_source, "pet_id": instance_id, "target_id": "",
			})
			if StackResolver.can_submit(state, probe, db):
				_targeting_first_target = instance_id
				targeting_started.emit(_targeting_source, "shadow", 0)   # re-emit: now in phase 2, shadow damage
				refresh_highlights()
			elif instance_id == _targeting_source:
				await cancel_targeting()
		else:
			# Phase 2: instance_id is the damage target.
			var pet_card := state.get_card(_targeting_first_target)
			var pet_def: CardDef = db.get_def(pet_card.card_def_id) if pet_card and db else null
			var x_val: int = pet_def.cost if pet_def else 0
			var action := PendingAction.make("activate_power", local_player, {
				"hero_id":  _targeting_source,
				"pet_id":   _targeting_first_target,
				"target_id": instance_id,
				"x_value":  x_val,
			})
			if StackResolver.can_submit(state, action, db):
				_targeting_source       = ""
				_targeting_first_target = ""
				targeting_cancelled.emit()
				var events := await _submit(action)
				if events.is_empty():
					return
				EventBus.emit_events(events)
				await _pass_own_proposal(action)
				refresh_highlights()
			elif instance_id == _targeting_first_target:
				# Clicked the Pet again — go back to phase 1.
				_targeting_first_target = ""
				targeting_started.emit(_targeting_source, _targeting_dmg_type, 0)
				refresh_highlights()
		return

	# Two-phase for deal_damage_and_heal: first click = damage target, second = heal target.
	if _is_damage_and_heal_power(_targeting_source):
		if _targeting_first_target == "":
			# Phase 1: validate as a damage target by probing with a placeholder heal target.
			var probe_heal := _any_valid_heal_target(_targeting_source, instance_id)
			if probe_heal != "":
				_targeting_first_target = instance_id
				targeting_started.emit(_targeting_source, "heal", 0)   # re-emit to update status
				refresh_highlights()
			elif instance_id == _targeting_source:
				await cancel_targeting()
			return
		else:
			# Phase 2: instance_id is the heal target.
			var action := PendingAction.make("activate_power", local_player, {
				"hero_id": _targeting_source,
				"target_id": _targeting_first_target,
				"heal_target_id": instance_id,
			})
			if StackResolver.can_submit(state, action, db):
				_targeting_source       = ""
				_targeting_first_target = ""
				targeting_cancelled.emit()
				var events := await _submit(action)
				if events.is_empty():
					return
				EventBus.emit_events(events)
				await _pass_own_proposal(action)
				refresh_highlights()
			elif instance_id == _targeting_first_target:
				# Clicked the damage target again — go back to phase 1.
				_targeting_first_target = ""
				targeting_started.emit(_targeting_source, _targeting_dmg_type, 0)
				refresh_highlights()
			return

	var action := PendingAction.make("activate_power", local_player, {
		"hero_id": _targeting_source, "target_id": instance_id,
	})
	if StackResolver.can_submit(state, action, db):
		_targeting_source = ""
		targeting_cancelled.emit()
		var events := await _submit(action)
		if events.is_empty():
			return
		EventBus.emit_events(events)
		await _pass_own_proposal(action)
		refresh_highlights()
	elif instance_id == _targeting_source:
		await cancel_targeting()


# The Retract button.
func retract_last_action() -> void:
	if not state or not StackResolver.can_retract(state, local_player):
		return
	var events := await _send("retract", local_player)
	EventBus.emit_events(events)
	refresh_highlights()


# Convenience auto-pass on the player's own proposal (rule 410.1: proposer keeps
# priority, but responding to your own action is rare, so the UI passes for them).
# Guarded: the playtest's synchronous drain may have already passed/resolved the
# proposal during EventBus.emit_events (turbo mode) — in that case the chain top
# is no longer our action and passing again would burn a fresh priority window.
# Soul Link's pending count pick: the power and the ally chosen for it, held
# between the board click and the count dialog's answer. Nothing has been
# submitted while these are set, so cancelling costs nothing.
# Ophelia Barrows: the power whose count the X dialog is currently asking for,
# held between the dialog opening and its answer (see confirm_x_value).
var _gy_count_ally_id: String = ""
var _repeat_source: String = ""
var _repeat_target: String = ""


# The ally is picked first, so the count dialog can show a real ceiling. Returns
# how many uses that ally could pay for before the damage destroys it.
func repeat_count_max(target_id: String) -> int:
	if not state or not db or target_id == "":
		return 0
	return max(state.get_current_hp(target_id, db), 0)


# Submit `n` separate activations of the count power at the chosen ally. Each is
# its own announcement paying its own cost (the engine has no "repeat" concept),
# and the proposer keeps priority throughout, so the player can still respond to
# what they just built — or pass, which is what "OK and Pass" does in the scene.
func confirm_repeat_count(n: int, then_pass: bool = false) -> void:
	var source := _repeat_source
	var target := _repeat_target
	var actor := local_player
	_repeat_source = ""
	_repeat_target = ""
	if source == "" or target == "" or n <= 0:
		refresh_highlights()
		return
	for _i in n:
		var action := PendingAction.make("use_ally_power", actor,
			{"card_id": source, "target_id": target})
		if not StackResolver.can_submit(state, action, db):
			break
		var events := await _submit(action)
		if events.is_empty():
			break
		EventBus.emit_events(events)
	# "OK and Pass": hand the window back. The pass belongs to the player who
	# used the power, so it is made for ACTOR explicitly rather than through
	# pass_priority_action() — emitting the submissions above may have re-pointed
	# this router at the other seat (the hotseat ambush stop fires inside the
	# emit), and that version would then have passed for the wrong player, or
	# silently done nothing.
	if then_pass and state and state.priority_player == actor:
		EventBus.emit_events(await _send("pass_priority", actor))
	refresh_highlights()


func cancel_repeat_count() -> void:
	# Targeting was already exited when the dialog opened, so there is nothing to
	# cancel but the pending pick — and nothing was submitted, so this is free.
	_repeat_source = ""
	_repeat_target = ""
	refresh_highlights()


func _pass_own_proposal(action: PendingAction) -> void:
	if not state or state.priority_player != local_player:
		return
	# The auto-pass belongs to the PROPOSER. Emitting the submission's events may
	# have re-pointed this router at the OTHER seat (hotseat: the ambush stop for
	# the off-screen responder fires inside the emit, e.g. right after a combat
	# proposal so Litori's freeze / Exhaustion can still fizzle it) — passing then
	# would spend the responder's priority and resolve the proposal unanswered.
	if action.source_player != local_player:
		return
	if state.pending_actions.is_empty() or state.pending_actions.back() != _own_link:
		return
	var pass_events := await _send("pass_priority", local_player)
	EventBus.emit_events(pass_events)


func is_awaiting_chain_lightning_optional_target() -> bool:
	return _targeting_source != "" and not _chain_lightning_picked.is_empty()


func pass_priority_action() -> void:
	if not state or state.priority_player != local_player:
		return
	# Chain Lightning: Space / the pass button stops taking optional "may"
	# targets early and submits with whatever has been picked so far (1 or 2
	# targets), instead of passing priority. Only meaningful once at least the
	# mandatory 1st target has been chosen.
	if _targeting_source != "" and not _chain_lightning_picked.is_empty():
		await _submit_chain_lightning()
		return
	var events := await _send("pass_priority", local_player)
	EventBus.emit_events(events)
	refresh_highlights()


# ── Highlight query ────────────────────────────────────────────────────────────
# Uses the same can_submit validator as the actual submission — no duplicate
# rules logic in the UI (spec §7.2).

func get_playable_card_ids() -> Array:
	if not state:
		return []

	# Pet sacrifice mode: highlight the candidate pets.
	if _in_pet_sacrifice_mode and state.pending_pet_sacrifice_player == local_player:
		var sacrifice_ids: Array = []
		for cid: String in _pet_sacrifice_candidates:
			sacrifice_ids.append(cid)
		return sacrifice_ids

	# Equipment sacrifice mode: highlight the candidate equipment.
	if _in_equip_sacrifice_mode and state.pending_equip_sacrifice_player == local_player:
		var equip_ids: Array = []
		for cid: String in _equip_sacrifice_candidates:
			equip_ids.append(cid)
		return equip_ids

	# Unique sacrifice mode: highlight the same-named Unique duplicates.
	if _in_unique_sacrifice_mode and state.pending_unique_sacrifice_player == local_player:
		var unique_ids: Array = []
		for cid: String in _unique_sacrifice_candidates:
			unique_ids.append(cid)
		return unique_ids

	# Form sacrifice mode: highlight the in-play Forms.
	if _in_form_sacrifice_mode and state.pending_form_sacrifice_player == local_player:
		var form_ids: Array = []
		for cid: String in _form_sacrifice_candidates:
			form_ids.append(cid)
		return form_ids

	# Psychic Scream: highlight the player's own allies (mandatory bounce).
	if _in_scream_bounce_mode and state.pending_scream_player == local_player:
		var scream_ids: Array = []
		for cid: String in _scream_bounce_candidates:
			scream_ids.append(cid)
		return scream_ids

	# A New Plague: highlight the player's own allies (mandatory sacrifice).
	if _in_plague_destroy_mode and state.pending_plague_destroy_player == local_player:
		var plague_ids: Array = []
		for cid: String in _plague_destroy_candidates:
			plague_ids.append(cid)
		return plague_ids

	# Kolkar: highlight the player's own face-up quests (mandatory flip).
	if _in_quest_facedown_mode and state.pending_quest_facedown_player == local_player:
		var fd_ids: Array = []
		for cid: String in _quest_facedown_candidates:
			fd_ids.append(cid)
		return fd_ids

	# Control-discard mode (Infernal): all local hand cards are valid discard
	# choices (declining goes through the pass button, not a card click).
	if _in_control_discard_mode and state.pending_control_discard_player == local_player:
		var cd_ids: Array = []
		for card in state.cards_in_zone(local_player + "_hand"):
			cd_ids.append(card.instance_id)
		return cd_ids

	# Resource-place mode (Nightbloom): any local hand card may be buried
	# (declining goes through the pass button, not a card click).
	if _in_resource_place_mode and state.pending_resource_place_player == local_player:
		var rp_ids: Array = []
		for card in state.cards_in_zone(local_player + "_hand"):
			rp_ids.append(card.instance_id)
		return rp_ids

	# Hand-play mode (Seraph the Exalted): only the ELIGIBLE ally cards are
	# choosable — the pool is the engine's, so the highlight can't drift from
	# what choose_hand_play will accept.
	if _in_hand_play_mode and state.pending_hand_play_player == local_player:
		var hp_ids: Array = []
		for id in StackResolver.get_hand_play_candidates(state, local_player, db):
			hp_ids.append(id)
		return hp_ids

	# Discard mode: all local hand cards are valid discard choices.
	if _in_discard_mode and state.pending_discard_player == local_player:
		var discard_ids: Array = []
		for card in state.cards_in_zone(local_player + "_hand"):
			discard_ids.append(card.instance_id)
		return discard_ids

	# Targeting mode: highlight valid targets. Checked BEFORE the priority gate
	# below: several targeting flows are direct-call choice points that HARD-BLOCK
	# priority while they are open (Najan's / Sister Rot's enter-play destroy, the
	# trigger / death / quest points), so priority_player is not the deciding
	# player — and returning [] there left the pool unhighlighted. Nothing is
	# lost by it: every branch validates through can_submit or its own engine
	# pool. The symptom was an ATTACHMENT (CardNode only accepts a click on one
	# while it is highlighted, so clicks fall through to the host) being
	# impossible to pick as a target.
	if _targeting_source != "":
		match _targeting_action_type:
			"propose_combat":
				return StackResolver.get_legal_defenders(state, _targeting_source, db)
			"activate_power":
				return _get_hero_power_targets(_targeting_source)
			"activate_power_x":
				return _get_x_power_targets(_targeting_source)
			"choose_enter_play_target":
				return _get_enter_play_targets(_targeting_source)
			"choose_trigger_target":
				return StackResolver.get_active_trigger_targets(state, db)
			"choose_death_target":
				return StackResolver.get_active_death_target_targets(state, db)
			"choose_quest_ally_grant":
				return StackResolver.get_quest_ally_grant_targets(state, db)
			"choose_quest_ready":
				return StackResolver.get_active_quest_ready_candidates(state, db)
			"choose_weapon_ready":
				return StackResolver.get_weapon_ready_candidates(
					state, state.pending_weapon_ready_player, db)
			"play_instant":
				return _get_instant_targets(_targeting_source)
			"play_ability":
				return _get_ability_targets(_targeting_source)
			"use_ally_power":
				return _get_ally_power_targets(_targeting_source)
		return []

	if state.priority_player != local_player:
		return []

	var result: Array = []
	# Hand card plays.
	for card in state.cards_in_zone(local_player + "_hand"):
		var atype := _action_type_for(card.instance_id)
		if atype == "":
			continue
		# Abilities are highlighted green when playable even before a target is chosen —
		# can_submit would reject them with no target_id, so use the looser probe.
		if atype == "play_ability":
			if StackResolver.can_play_ability_no_target_check(
					state, card.instance_id, local_player, db):
				result.append(card.instance_id)
			continue
		# Targeted instants (Quick Strike): same looser probe, instant timing.
		if atype == "play_instant" and _instant_needs_target(card.instance_id):
			if StackResolver.can_play_instant_no_target_check(
					state, card.instance_id, local_player, db):
				result.append(card.instance_id)
			continue
		var hand_action := PendingAction.make(atype, local_player,
				_params_for(card.instance_id, atype))
		if StackResolver.can_submit(state, hand_action, db):
			result.append(card.instance_id)
	# Legal attackers (non-combat action phase only — rule 601.1).
	if state.phase == "action" and state.turn_player == local_player \
			and state.pending_actions.is_empty() \
			and not state.combat_attack_window and not state.combat_defend_window \
			and not state.in_protect_point:
		var attackers := StackResolver.get_legal_attackers(state, local_player, db)
		result.append_array(attackers)
		# Strikeable weapons (rule 303.2 / 602.1). The strike point itself only
		# opens once combat starts, so this is an advance cue: the hero can attack
		# (ready, with at least one legal defender) AND the weapon is ready with a
		# payable strike cost right now. get_strikeable_weapons covers the weapon
		# half (readiness, cost incl. Gorebelly's discount and Margaret Fowl's tax,
		# one weapon per combat); the hero being a legal attacker covers the rest,
		# so a hero facing only elusive characters lights up nothing.
		var hero_ps := state.players.get(local_player) as PlayerState
		if hero_ps and attackers.has(hero_ps.hero_instance_id) \
				and not StackResolver.get_legal_defenders(
					state, hero_ps.hero_instance_id, db).is_empty():
			result.append_array(StackResolver.get_strikeable_weapons(
				state, local_player, hero_ps.hero_instance_id, db))
	# Face-up quests in resource row whose cost is currently payable (simple quests).
	for card in state.cards_in_zone(local_player + "_resource_row"):
		if card.face_down:
			continue
		var def: CardDef = db.get_def(card.card_def_id) if db else null
		if not def or def.card_type != "Quest":
			continue
		# No-target probe: graveyard-target quests light up before targets are chosen.
		if StackResolver.can_use_quest_no_target_check(state, card.instance_id, local_player, db):
			result.append(card.instance_id)
	# In-play cards with a usable activated power (allies in ally row, equipment in
	# hero row) and hero powers. Light up green like attackers/quests, mirroring the
	# enabled logic in get_context_actions. Legal on either player's turn (rule 701.2).
	for zone_suffix in ["_ally_row", "_hero_row"]:
		for card in state.cards_in_zone(local_player + zone_suffix):
			if card.controller != local_player:
				continue
			# Hero power (hero in the hero row).
			var ps := state.players.get(local_player) as PlayerState
			if zone_suffix == "_hero_row" and ps and ps.hero_instance_id == card.instance_id:
				var power_check := PendingAction.make("activate_power", local_player,
					{"hero_id": card.instance_id, "target_id": ""})
				if StackResolver.can_submit(state, power_check, db):
					result.append(card.instance_id)
					continue
			# A power GRANTED by an attachment (Blessing of Wisdom) — its own
			# entry, independent of the host's printed power.
			var granted_ok := false
			if db:
				for gid in StackResolver.granted_power_sources(state, card.instance_id, db):
					if StackResolver.can_submit(state, PendingAction.make("use_ally_power",
							local_player, {"card_id": card.instance_id, "granted_by": gid}), db):
						granted_ok = true
						break
			if granted_ok:
				result.append(card.instance_id)
				continue
			# Activated power (ally / equipment) — the SOURCE's own, read
			# through the effective def (700.3, so a Polymorphed ally's power
			# doesn't light up) — or, for a hero with none of its own, one a
			# friendly in-play card grants it (Field Repair Bot 74A).
			var def: CardDef = StackResolver.power_source_def(state, card.instance_id, db) if db else null
			if not def:
				continue
			var ap_data := StackResolver._ally_activated_power(def)
			if ap_data == {}:
				continue
			var ap_needs_target: bool = (ap_data.get("targets", "") as String) in ["hero_or_ally", "ally", "hero_or_ally_two"]
			if ap_needs_target:
				# Affordability only — target chosen after targeting mode starts.
				var ap_extra_cost: String = ap_data.get("extra_cost", "")
				var ap_once_per_turn: bool = StackResolver.power_has_extra_cost(ap_extra_cost, "once_per_turn")
				var ap_no_activate_symbol: bool = StackResolver._power_has_no_activate_symbol(ap_extra_cost)
				var ap_ready_ok: bool
				if ap_once_per_turn:
					ap_ready_ok = not card.used_this_turn
				elif ap_no_activate_symbol:
					ap_ready_ok = true
				else:
					ap_ready_ok = not card.is_exhausted and not card.just_summoned
				# Powers are instant-speed (rule 701) — legal in any priority window.
				# "Use only on your turn" (701.1) narrows the turn and nothing else.
				if ap_ready_ok \
						and state.get_available_resources(local_player) >= int(ap_data.get("resource_cost", 0)) \
						and state.priority_player == local_player \
						and (not StackResolver.requires_turn_player(def) \
							or state.turn_player == local_player) \
						and StackResolver._can_pay_extra_power_cost(
							state, local_player, ap_extra_cost, db):
					result.append(card.instance_id)
			else:
				# graveyard_ally powers (Ophelia Barrows) pick their target in the
				# browser afterward, ability_or_equipment (Kavai) in targeting mode —
				# the skip-target probe still verifies a candidate exists, so no
				# false green with nothing to target.
				# The target kinds picked AFTER the power is chosen (a browser or
				# targeting mode) are probed with _skip_target_check — the probe
				# still runs every other gate, so there is no false green.
				# `friendly_ally` / `chosen_friendly_ally` / `pet` belong here too:
				# without them the probe was built with NO target at all and
				# can_submit rejected it, so Soul Link, Katsin and Bestial Wrath
				# never lit up at all. For Soul Link the "at least one ally"
				# requirement is its put_damage_ally COST, which the probe checks
				# (_can_pay_extra_power_cost) — so it greens with any ally in the
				# party, whatever its health, and darks with none.
				var ap_action := PendingAction.make("use_ally_power", local_player,
					{"card_id": card.instance_id,
						"_skip_target_check": (ap_data.get("targets", "") as String) in [
							"graveyard_ally", "graveyard_equipment", "ability_or_equipment",
							"ability", "equipment", "exhausted_ally", "undead_ally",
							"friendly_ally", "chosen_friendly_ally", "pet"]})
				if StackResolver.can_submit(state, ap_action, db):
					result.append(card.instance_id)
	return result


# Returns instance_ids of face-up quests whose non-cost trigger condition is
# currently met (e.g. "killed 3 allies this game"). These light up orange —
# distinct from simple cost-only quests that go green via get_playable_card_ids.
# Returns [] until conditional quests are added to the card pool.
func get_conditional_quest_ids() -> Array:
	return []


func refresh_highlights() -> void:
	var playable := get_playable_card_ids()
	highlights_updated.emit(playable, _highlight_color)
	conditional_highlights_updated.emit(get_conditional_quest_ids())
	# Last, so it paints over the two passes above.
	selected_highlights_updated.emit(get_selected_target_ids())
	_refresh_attachment_spread(playable)


# Auto-spread (view-only): while a targeting flow has two or more of ONE host's
# attachments in its legal-target set, fan that host's stack out so each is
# clickable, and collapse it again when the flow ends. During targeting
# get_playable_card_ids returns the legal TARGETS, which is exactly the set to
# read; outside targeting it returns playable cards, none of which is in the
# `attached` zone, so the set is naturally empty and the fan collapses with no
# explicit "targeting ended" hook.
#
# Also prunes `spread_hosts` (the manual toggle) of hosts that no longer have
# two attachments to spread — an attachment destroyed with its host (400.5) or
# answered on its own would otherwise leave a stale flag behind.
func _refresh_attachment_spread(target_ids: Array) -> void:
	if not state:
		return
	var counts: Dictionary = {}
	for id in target_ids:
		var card = state.get_card(id)
		if card == null or card.zone_id != "attached" or card.attached_to == "":
			continue
		counts[card.attached_to] = int(counts.get(card.attached_to, 0)) + 1
	var auto_hosts: Array = []
	for host_id in counts:
		if int(counts[host_id]) >= 2:
			auto_hosts.append(host_id)
	attachment_auto_spread_updated.emit(auto_hosts)

	for host_id in spread_hosts.keys():
		if attachment_count(host_id) < 2:
			spread_hosts.erase(host_id)
			attachment_spread_changed.emit(host_id, false)


# How many cards are attached to this one right now (rule 400.5 guarantees each
# is in play, since an attachment dies with its host).
func attachment_count(host_id: String) -> int:
	if not state:
		return 0
	var card = state.get_card(host_id)
	if card == null:
		return 0
	var n := 0
	for att_id in card.attachments:
		var att = state.get_card(att_id)
		if att != null and att.zone_id == "attached":
			n += 1
	return n


# Everything the player has already picked in the announcement currently being
# built. Every multi-pick flow keeps its picks in its own variable, so this is
# the one place they are collected for display; a flow that stores nothing
# (single-target spells) simply contributes nothing.
func get_selected_target_ids() -> Array:
	var out: Array = []
	if _targeting_source == "":
		return out
	for id in _chain_lightning_picked:
		if not out.has(id):
			out.append(id)
	for id in _divided_picked:
		if not out.has(id):
			out.append(id)
	for id in _expose_picked:
		if not out.has(id):
			out.append(id)
	for key in ["target_id", "target_id_2"]:
		var cd_id := String(_cd_picks.get(key, ""))
		if cd_id != "" and not out.has(cd_id):
			out.append(cd_id)
	if _targeting_first_target != "" and not out.has(_targeting_first_target):
		out.append(_targeting_first_target)
	if _mm_target != "" and not out.has(_mm_target):
		out.append(_mm_target)
	return out


# Auto-mute: a play that is legal but provably does nothing right now, so it
# must not hold a priority window open (same role as an explicit mute, but
# derived from the board instead of from the player).
# Elendril's flip ("Your Ranged weapons have +3 ATK this turn") is inert while
# its controller has no Ranged weapon in play — the bonus is stored on
# PlayerState and read only by Ranged weapons, so there is nothing to boost.
# Gorebelly's flip ("pay 1 -> your next Melee strike costs 3 less this turn")
# is the same shape one damage type over: the discount is stored on PlayerState
# and read only by Melee weapon strikes, so with no Melee weapon in play there
# is nothing to discount.
const _INERT_WEAPON_BONUS_KEYS := {
	"ranged_weapon_atk_bonus": "Ranged",
	"melee_strike_discount": "Melee",
}


# ── Auto-mute conditions (the `mute_when` CSV column) ─────────────────────────
# A card whose condition holds is treated as MUTED by the auto-pass probes: it
# stays fully playable and green-highlighted, it just doesn't HOLD a priority
# window open, because playing it right then is provably pointless. Same effect
# as an explicit mute, derived from the board instead of from the player.
#
# PURE UI CONVENIENCE. Nothing here changes legality — being wrong only means a
# window is held open (or skipped) that needn't have been, never that a card
# can't be played. That is why this lives in the router and not in the resolver.
#
# The column is a `+`-joined list of tokens; the card is muted when ANY holds.
# Tokens (add new ones here AND to the Auto-mute section in
# docs/ui/input-and-layout.md):
#
#   end_phase
#       Muted during any end phase. For a power whose whole effect is about the
#       ACTION phase — Lynda Steele's "target ally must attack this turn if
#       able" is a 600.2 pass-priority lock, and no ally can attack in the end
#       phase, so using it there does nothing.
#
#   opponent_turn_pre_end_unless_discard
#       Muted during an OPPONENT's turn before their end phase. For the
#       reveal-and-draw quests (Zapped Giants, Kibler's Exotic Pets, Big Game
#       Hunter): if you want the cards before the opponent acts you complete the
#       quest on your OWN turn, and otherwise you would rather wait for their end
#       phase, when they can no longer attack what you commit. Two exceptions are
#       baked in, which is why the token names them:
#         • their END phase is never muted — that is the moment you want it;
#         • a discard heading your way un-mutes it at ANY window, because with
#           one valuable card in hand you may want to draw first and have
#           something else to feed the discard.
#
#   own_turn
#       Muted during the controller's OWN turn. For a power whose effect can
#       only bite on the opponent's turn — Lynda Steele again: her 600.2 lock
#       constrains the TARGET controller's action phase, and the grant lasts
#       only "this turn", so aimed at an opposing ally on our own turn it
#       expires before their action phase ever arrives.
#
#   opponent_turn
#       Muted during an OPPONENT's turn — the exact inverse of own_turn. For a
#       power whose effect can only bite on the controller's own turn: a
#       "+ATK while attacking this turn" grant (For the Horde!, Rayder, Ryn
#       Dreamstrider) is dead off-turn, because in a duel you can only attack
#       during your own action phase and the grant expires with the turn.
#       These three used to carry `require_turn_player`, which made them
#       ILLEGAL off-turn — a rules deviation, since the printed cards restrict
#       no timing. Muting gets the same quiet windows without lying about the
#       rules.
#
#   empty_hand
#       Muted while the controller's hand is empty. For a power that only
#       rearranges a hand — Moonshadow's "shuffle your hand into your deck, then
#       draw that many cards" shuffles nothing and draws nothing at hand size 0.
func _mute_condition_holds(token: String, card_id: String) -> bool:
	match token:
		"end_phase":
			return state.phase == "end"
		"no_opposing_ally":
			# Psychic Scream: "Each opponent puts three allies from his party
			# into their owners' hands." Non-targeted, so the highlight probe
			# can never dark it (there is no target to be missing) — but with no
			# opposing ally anywhere it resolves into nothing, and at instant
			# speed it would otherwise hold open every one of the opponent's
			# priority windows. Legality is untouched; this only stops the nag.
			for scr_pid in state.players:
				if scr_pid == local_player:
					continue
				if not state.cards_in_zone(scr_pid + "_ally_row").is_empty():
					return false
			return true
		"no_armor_in_play":
			# Expose Armor: X target armor, X being the additional cost paid - so
			# with no armor anywhere on the board, 707.1d caps X at 0 and the card
			# is legal (it announces no targets at all) but does literally
			# nothing. Refusing the announcement would be an engine-only use
			# restriction the card doesn't print, so it stays playable and merely
			# stops holding priority windows open. Either party's armor counts:
			# the printed text carries no "opposing" clause, so a human may break
			# their own, and the card is not pointless while any armor exists.
			for arm_id in StackResolver.get_destroy_kind_candidates(state, db, "armor"):
				if StackResolver._is_legal_target(state, arm_id, db):
					return false
			return true
		"no_rfg_cost_cards":
			# The other half of the same question, from the graveyard end: a
			# `play_cost_rfg_graveyard` card whose pool is empty can only pay zero,
			# and for Expose Armor a zero cost buys zero targets. (Deliberately NOT
			# put on Eviscerate, which still deals its flat 2 with an empty
			# graveyard and is a perfectly good play there.)
			var rc_card := state.get_card(card_id)
			var rc_def := db.get_def(rc_card.card_def_id) as CardDef if (db and rc_card) else null
			if not rc_def:
				return false
			return StackResolver.get_play_rfg_cost_candidates(
					state, _mute_owner_of(card_id), rc_def, db).is_empty()
		"opponent_turn_pre_end_unless_discard":
			if state.turn_player == local_player:
				return false          # our own turn — never muted
			if state.phase == "end":
				return false          # their end phase — the moment we want it
			return not _discard_incoming(local_player)
		"own_turn":
			return state.turn_player == _mute_owner_of(card_id)
		"opponent_turn":
			return state.turn_player != _mute_owner_of(card_id)
		"outside_combat":
			# Ravenous Bite: every use of the ATK swing is a COMBAT trick — turning
			# a defend window around, pumping the attacker before the protect point
			# to Skewer with it, or shrinking an attacking ally to take less damage
			# on our hero. Outside combat the buffs simply expire at end of turn
			# having changed nothing, so the card should never hold a window open.
			# A combat PROPOSAL still on the chain counts too — combat_attacker is
			# not set until it RESOLVES (602.1), so the chain is checked separately;
			# that is a real response window and the pump is legal there.
			if state.combat_attack_window or state.combat_defend_window:
				return false
			if state.in_protect_point or state.combat_attacker != "":
				return false
			for pending in state.pending_actions:
				var pc := pending as PendingAction
				if pc and pc.action_type == "propose_combat":
					return false
			return true
		"no_combat_proposal":
			# Wing Clip: it is an INTERRUPT — cast in response to a combat
			# proposal naming our hero, the 601.3 re-check finds the defender no
			# longer legal and the combat never starts. Once the attack window is
			# open that moment has passed (602.1 — the attacker is already
			# attacking), and outside combat entirely the lock is worth little,
			# since "this turn" expires before their next attack step. So the
			# ONE window it should hold open is a window with a propose_combat
			# link on the chain. Legality is untouched — the 1 melee damage is
			# always a real, if small, play.
			for pending in state.pending_actions:
				var pc := pending as PendingAction
				if pc and pc.action_type == "propose_combat":
					return false
			return true
		"hero_not_defending":
			# Point Blank: "If your hero is defending, it deals 3 ranged damage
			# to target attacker." The whole effect is conditional, and per 602.3
			# defending exists only AFTER the protect point — so anywhere but an
			# open defend window with our own hero as the settled defender, the
			# card resolves into nothing. It stays perfectly LEGAL there (707.1
			# never asks whether an effect will accomplish anything, and a
			# deliberately fizzling play can still matter to a "when you play an
			# ability" payoff); this only stops it holding priority windows open.
			var pb_owner := _mute_owner_of(card_id)
			var pb_ps := state.players.get(pb_owner) as PlayerState
			if not pb_ps or pb_ps.hero_instance_id == "":
				return true
			if not state.combat_defend_window:
				return true
			return state.combat_defender != pb_ps.hero_instance_id
		"hero_not_defending_vs_ally":
			# Ghost Wolf: "Exhaust your hero -> If your hero is defending, remove
			# all attacking allies from combat." Narrower than Point Blank's
			# `hero_not_defending` on one axis: the effect removes ALLIES only, so
			# even a defend window against an attacking HERO is a window in which
			# the power resolves into nothing. Per 602.3 defending exists only
			# after the protect point, so the attack window is muted too — there
			# our hero is merely a PROPOSED defender. It stays perfectly LEGAL
			# everywhere (707.1 never asks whether an effect will accomplish
			# anything); this only stops it holding priority windows open.
			var gw_owner := _mute_owner_of(card_id)
			var gw_ps := state.players.get(gw_owner) as PlayerState
			if not gw_ps or gw_ps.hero_instance_id == "":
				return true
			if not state.combat_defend_window:
				return true
			if state.combat_defender != gw_ps.hero_instance_id:
				return true
			var gw_att := state.get_card(state.combat_attacker)
			return gw_att == null 				or gw_att.zone_id != gw_att.controller + "_ally_row"
		"empty_hand":
			var owner := _mute_owner_of(card_id)
			return state.cards_in_zone(owner + "_hand").is_empty()
	return false


# The player whose situation a mute condition is about: the card's controller,
# falling back to the local player for a card with none.
func _mute_owner_of(card_id: String) -> String:
	var card := state.get_card(card_id)
	if card and card.controller != "":
		return card.controller
	return local_player


# Is a discard heading for `player_id`? A deliberately CHEAP heuristic — it only
# decides whether a priority window is held open, so a miss costs a stray Skip
# click and a false positive costs nothing at all.
#
# Covers the two cases that can be seen coming: a discard already pending, and an
# opposing link on the chain whose source carries a discard-causing segment.
# Reads the same positional convention as BaseAI's chain scanners (field 0 for a
# plain segment, field 1 for a mode, field 2 for an activated power).
func _discard_incoming(player_id: String) -> bool:
	if not state or not db:
		return false
	if state.pending_discard_player == player_id:
		return true
	for pending in state.pending_actions:
		var pa := pending as PendingAction
		if not pa or pa.source_player == player_id:
			continue          # our own link — not a discard aimed at us
		var src_id: String = str(pa.params.get("card_id", ""))
		if src_id == "":
			src_id = str(pa.params.get("hero_id", ""))
		var src := state.get_card(src_id)
		var src_def: CardDef = db.get_def(src.card_def_id) if src else null
		if not src_def or src_def.effects == "":
			continue
		for entry in src_def.effects.split("|"):
			var parts := entry.strip_edges().split(":")
			var head := parts[0].strip_edges()
			var key := head
			if head in ["qmode", "mode"] and parts.size() > 1:
				key = parts[1].strip_edges()
			elif head == "activated_power" and parts.size() > 2:
				key = parts[2].strip_edges()
			if _DISCARD_KEYS.has(key):
				return true
	return false


# Effect keys that make somebody OTHER than the source's controller discard.
# `discard_from_hand` is deliberately absent — that is a card discarding its own
# controller (A Donation of Wool), never an incoming threat.
const _DISCARD_KEYS := {
	"discard_opponent": true,          # Hypnotic Blade
	"discard_per_damage": true,        # Mind Spike / Mind Blast / Ismantal
	"attach_discard_controller": true, # Shadow Word: Pain
	"mark_destroy_discard": true,      # Shadow Bolt
}


func _is_inert_play(card_id: String) -> bool:
	if not state or not db:
		return false
	# Data-driven auto-mute (the `mute_when` column) — applies to ANY card, so it
	# is checked before the hero-only weapon-bonus cases below.
	var mute_card := state.get_card(card_id)
	var mute_def: CardDef = db.get_def(mute_card.card_def_id) if mute_card else null
	if mute_def and mute_def.mute_when != "":
		for token in mute_def.mute_when.split("+", false):
			if _mute_condition_holds(token.strip_edges(), card_id):
				return true
	var ps := state.players.get(local_player) as PlayerState
	if not ps or ps.hero_instance_id != card_id:
		return false
	var hero := state.get_card(card_id)
	var hero_def: CardDef = db.get_def(hero.card_def_id) if hero else null
	if not hero_def:
		return false
	for entry in hero_def.effects.split("|"):
		var key := entry.strip_edges().split(":")[0]
		if _INERT_WEAPON_BONUS_KEYS.has(key):
			return not _has_weapon_of_type(local_player,
				_INERT_WEAPON_BONUS_KEYS[key] as String)
	return false


func _has_weapon_of_type(player_id: String, dmg_type: String) -> bool:
	for card in state.cards_in_zone(player_id + "_hero_row"):
		if card.controller != player_id:
			continue
		var def: CardDef = db.get_def(card.card_def_id)
		if not def or def.dmg_type != dmg_type:
			continue
		for entry in def.effects.split("|"):
			if entry.strip_edges().split(":")[0] == "strike_cost":
				return true
	return false


# True if the local player has at least one legal action available right now.
# Broader than get_playable_card_ids: also counts face-down resource placement,
# which is only reachable via the context menu (not left-click).
# `exclude_muted`: auto-pass probes (Turbo layer 3, hotseat ambush stop) pass
# true so muted cards don't hold priority windows open; UI callers (pass button
# label) pass false — a muted card is still a real legal play.
func has_any_legal_play(exclude_muted: bool = false) -> bool:
	if not state or state.priority_player != local_player:
		return false
	for pid: String in get_playable_card_ids():
		if exclude_muted and (muted_ids.has(pid) or _is_inert_play(pid)):
			continue
		return true
	# Dramla Lifebender: an ally playable from the graveyard is a real play too
	# (an Instant Ally can hold a window open from there).
	if not get_graveyard_playable_ids().is_empty():
		return true
	# Check face-down resource placement (context-menu only).
	var fd_action_template := PendingAction.make("place_resource", local_player,
		{"card_id": "", "face_up": false})
	for card in state.cards_in_zone(local_player + "_hand"):
		if exclude_muted and muted_ids.has(card.instance_id):
			continue
		fd_action_template.params["card_id"] = card.instance_id
		if StackResolver.can_submit(state, fd_action_template, db):
			return true
	# Check activated powers — allies (ally row) and equipment (hero row).
	# Legal on either player's turn (rule 701.2).
	for zone_suffix in ["_ally_row", "_hero_row"]:
		for card in state.cards_in_zone(local_player + zone_suffix):
			# _is_inert_play as well as muted_ids: this probe is BROADER than
			# get_playable_card_ids (it skips the target check), so without it a
			# card the loop above correctly muted would be re-admitted here.
			if exclude_muted and (muted_ids.has(card.instance_id)
					or _is_inert_play(card.instance_id)):
				continue
			# `_skip_target_check`: a targeted power (e.g. Elder Moorf) is a legal
			# play even before a target is picked — validate everything but the
			# target, mirroring get_playable_card_ids' inline check and the
			# instant/quest no-target-check probes.
			var ap_action := PendingAction.make("use_ally_power", local_player,
				{"card_id": card.instance_id, "_skip_target_check": true})
			if StackResolver.can_submit(state, ap_action, db):
				return true
	return false


# Returns Array of {label: String, action: PendingAction, enabled: bool}
# Works for both hand cards and in-play characters.
func get_context_actions(instance_id: String) -> Array:
	if not state or not db:
		return []
	var card := state.get_card(instance_id)
	if not card:
		return []

	# ── Graveyard cards: examine (view-only) — works on EITHER player's pile ──
	var card_zone := state.zones.get(card.zone_id) as Zone
	if card_zone and card_zone.zone_type == "graveyard":
		var gy_owner := "p1" if card.zone_id.begins_with("p1") else "p2"
		var gy_entries: Array = []
		if gy_owner == local_player and not get_graveyard_playable_ids().is_empty():
			gy_entries.append({"label": "Play Ally from Graveyard",
				"action": PendingAction.make("play_from_graveyard", local_player, {}),
				"enabled": true})
		gy_entries.append({"label": "Examine Graveyard",
			"action": PendingAction.make("examine_graveyard", local_player,
				{"graveyard_player": gy_owner}),
			"enabled": true})
		return gy_entries

	# Attachment spread/stack is pure view state, so it is offered on EITHER
	# player's host — their board is where a destroy-ability target usually
	# sits. This sits ahead of the controller check for that reason, and is the
	# only entry an opposing card ever gets.
	if card.controller != local_player:
		if attachment_count(instance_id) >= 2:
			return [_attachment_spread_entry(instance_id)]
		return []
	# Effective def (700.3): a card whose text box has been blanked offers no
	# "Activate Power" entry, matching what the engine will accept.
	var def: CardDef = state.effective_def(card.instance_id, db)
	if not def:
		return []

	# ── Resource row cards ────────────────────────────────────────────────────
	if state.is_in_play(instance_id):
		var zone := state.zones.get(card.zone_id) as Zone
		if zone and zone.zone_type == "resource_row":
			if card.face_down:
				return []  # no actions on face-down resources
			if def.card_type == "Quest":
				var needs_gy := not StackResolver.get_graveyard_search_requirement(def).is_empty()
				var a := PendingAction.make("use_quest", local_player,
					{"quest_id": instance_id, "_needs_gy_targets": needs_gy,
					"_needs_ally_exhaust":
						StackResolver.get_quest_ally_exhaust_requirement(def) > 0})
				return [{"label": "Complete Quest — %s" % def.card_name,
					"action": a, "enabled": StackResolver.can_use_quest_no_target_check(
						state, instance_id, local_player, db)},
					_mute_entry(instance_id)]
			return []  # face-up non-quest resources also have no actions

	# ── In-play characters: Attack + (heroes) Hero Power ─────────────────────
	if state.is_in_play(instance_id):
		var zone := state.zones.get(card.zone_id) as Zone
		if zone and zone.zone_type in ["ally_row", "hero_row"]:
			var char_actions: Array = []

			# For a weapon, "Attack" means strike with the hero wielding it —
			# right-clicking the weapon is a shortcut for attacking with the hero
			# (rule 303); the strike point then offers this weapon. Any other
			# character attacks as itself.
			var attacker_id := instance_id
			var preferred_weapon := ""
			var wielder := _wielder_of(instance_id)
			if wielder != "":
				attacker_id = wielder
				preferred_weapon = instance_id   # auto-strike with this weapon

			var legal_attackers := StackResolver.get_legal_attackers(state, local_player, db)
			var can_attack := state.priority_player == local_player \
				and attacker_id in legal_attackers \
				and state.phase == "action" \
				and state.turn_player == local_player \
				and state.pending_actions.is_empty() \
				and not state.combat_attack_window and not state.combat_defend_window \
				and not state.in_protect_point
			char_actions.append({"label": "Attack",
				"action": PendingAction.make("begin_attack_targeting",
					local_player, {"attacker_id": attacker_id,
						"preferred_weapon_id": preferred_weapon}),
				"enabled": can_attack})

			# Activated power (allies in the ally row; equipment in the hero row) —
			# the SOURCE's own, or, for a hero with none of its own, one a friendly
			# in-play card grants it (Field Repair Bot 74A).
			if zone.zone_type in ["ally_row", "hero_row"] and card.controller == local_player:
				var ap_def := StackResolver.power_source_def(state, instance_id, db)
				var ap_data := StackResolver._ally_activated_power(ap_def) if ap_def else {}
				if ap_data != {}:
					var ap_kind: String = ap_data.get("targets", "") as String
					var ap_needs_target: bool = ap_kind in ["hero_or_ally", "ally", "friendly_ally", "chosen_friendly_ally", "hero_or_ally_two", "ability_or_equipment", "ability", "equipment", "exhausted_ally", "undead_ally"]
					var ap_needs_gy_target: bool = ap_kind in ["graveyard_ally", "graveyard_equipment"]
					var ap_enabled: bool
					if ap_needs_gy_target or ap_kind in ["ability_or_equipment", "ability", "equipment", "exhausted_ally", "undead_ally"]:
						# Target picked afterward (graveyard browser / targeting mode) —
						# the skip-target probe checks everything else, including that
						# a candidate exists at all.
						ap_enabled = StackResolver.can_submit(state,
							PendingAction.make("use_ally_power", local_player,
								{"card_id": instance_id, "_skip_target_check": true}), db)
					elif ap_needs_target:
						# Check affordability only (target chosen after targeting mode starts).
						# No turn_player restriction — ally powers work on either player's turn
						# as long as you hold priority (e.g. defending with Grimdron's power).
						var ap_extra_cost: String = ap_data.get("extra_cost", "")
						var ap_once_per_turn: bool = StackResolver.power_has_extra_cost(ap_extra_cost, "once_per_turn")
						var ap_no_activate_symbol: bool = StackResolver._power_has_no_activate_symbol(ap_extra_cost)
						var ap_ready_ok: bool
						if ap_once_per_turn:
							ap_ready_ok = not card.used_this_turn
						elif ap_no_activate_symbol:
							ap_ready_ok = true
						else:
							ap_ready_ok = not card.is_exhausted and not card.just_summoned
						# Powers are instant-speed (rule 701) — legal in any priority
						# window. "Use only on your turn" (701.1) narrows the turn and
						# nothing else.
						ap_enabled = ap_ready_ok \
							and state.get_available_resources(local_player) >= int(ap_data.get("resource_cost", 0)) \
							and StackResolver._can_pay_extra_power_cost(state, local_player, ap_extra_cost, db) \
							and state.priority_player == local_player \
							and (not StackResolver.requires_turn_player(ap_def) \
								or state.turn_player == local_player)
					else:
						var ap_action := PendingAction.make("use_ally_power", local_player,
							{"card_id": instance_id})
						ap_enabled = StackResolver.can_submit(state, ap_action, db)
					var ap_effect: String = ap_data.get("effect", "") as String
					var ap_label := "Repair" if ap_effect == "graveyard_to_hand_equipment" \
						else "Activate Power"
					char_actions.append({"label": ap_label,
						"action": PendingAction.make("use_ally_power", local_player,
							{"card_id": instance_id, "_needs_target": ap_needs_target,
								"_needs_gy_target": ap_needs_gy_target}),
						"enabled": ap_enabled})

			# Powers GRANTED by attachments (Blessing of Wisdom: "Attached character
			# has '[Activate] -> Draw a card.'"). Each gets its own entry, labelled
			# with the granting card's name, so it is never confused with the host's
			# printed power — the action names the grant explicitly (`granted_by`).
			if zone.zone_type in ["ally_row", "hero_row"] and card.controller == local_player and db:
				for gid in StackResolver.granted_power_sources(state, instance_id, db):
					var g_card := state.get_card(gid)
					var g_def := db.get_def(g_card.card_def_id) as CardDef if g_card else null
					var g_name: String = g_def.card_name if g_def else "attachment"
					var g_action := PendingAction.make("use_ally_power", local_player,
						{"card_id": instance_id, "granted_by": gid})
					char_actions.append({"label": "Activate " + g_name,
						"action": g_action,
						"enabled": StackResolver.can_submit(state, g_action, db)})

			# Hero power entry (heroes only, controlled by local player).
			if zone.zone_type == "hero_row" and card.controller == local_player:
				var ps := state.players.get(local_player) as PlayerState
				if ps and ps.hero_instance_id == instance_id:
					var power_check := PendingAction.make("activate_power", local_player,
						{"hero_id": instance_id, "target_id": ""})
					var can_power := StackResolver.can_submit(state, power_check, db)
					var power_atype := "begin_power_targeting" \
						if _hero_power_needs_target(instance_id) \
						else "use_hero_power_direct"
					char_actions.append({"label": "Use Hero Power",
						"action": PendingAction.make(power_atype, local_player,
							{"hero_id": instance_id}),
						"enabled": can_power})

			if attachment_count(instance_id) >= 2:
				char_actions.append(_attachment_spread_entry(instance_id))
			char_actions.append(_mute_entry(instance_id))
			return char_actions

	# ── Hand cards ─────────────────────────────────────────────────────────────
	var result: Array = []
	var is_resource_type := def.card_type in ["Quest", "Location"]

	if not is_resource_type:
		var play_type := _action_type_for(instance_id)
		if play_type != "" and play_type != "place_resource":
			var a := PendingAction.make(play_type, local_player, {"card_id": instance_id})
			var enabled: bool
			if play_type == "play_ability":
				# Use no-target probe so the item shows enabled before the target is chosen.
				enabled = StackResolver.can_play_ability_no_target_check(
					state, instance_id, local_player, db)
			elif play_type == "play_instant" and _instant_needs_target(instance_id):
				enabled = StackResolver.can_play_instant_no_target_check(
					state, instance_id, local_player, db)
			else:
				enabled = StackResolver.can_submit(state, a, db)
			result.append({"label": "Play %s" % def.card_name,
				"action": a, "enabled": enabled})

	if is_resource_type:
		var a := PendingAction.make("place_resource", local_player,
			{"card_id": instance_id, "face_up": true})
		result.append({"label": "Place face-up as resource",
			"action": a, "enabled": StackResolver.can_submit(state, a, db)})

	var fd := PendingAction.make("place_resource", local_player,
		{"card_id": instance_id, "face_up": false})
	result.append({"label": "Place face-down as resource",
		"action": fd, "enabled": StackResolver.can_submit(state, fd, db)})

	result.append(_mute_entry(instance_id))
	return result


# Context-menu Spread/Stack attachments toggle — see `spread_hosts`. Offered
# only on a host with TWO OR MORE attachments: one attachment already shows a
# clickable strip, so there is nothing to spread and the entry would be noise.
# Always enabled (pure UI state).
func _attachment_spread_entry(instance_id: String) -> Dictionary:
	var label := "Stack attachments" if spread_hosts.has(instance_id) \
		else "Spread attachments"
	return {"label": label,
		"action": PendingAction.make("toggle_attachment_spread", local_player,
			{"card_id": instance_id}),
		"enabled": true}


# Context-menu Mute/Unmute toggle — see `muted_ids`. Always enabled: muting is
# pure UI state, legal on any of the local player's cards at any time.
func _mute_entry(instance_id: String) -> Dictionary:
	var label := "Unmute (respond in priority windows)" \
		if muted_ids.has(instance_id) \
		else "Mute (don't hold priority windows)"
	return {"label": label,
		"action": PendingAction.make("toggle_mute", local_player,
			{"card_id": instance_id}),
		"enabled": true}


func handle_context_action(action: PendingAction) -> void:
	if not state:
		return
	match action.action_type:
		"toggle_attachment_spread":
			var host_id: String = action.params.get("card_id", "")
			if spread_hosts.has(host_id):
				spread_hosts.erase(host_id)
			else:
				spread_hosts[host_id] = true
			attachment_spread_changed.emit(host_id, spread_hosts.has(host_id))
			return
		"toggle_mute":
			var mute_id: String = action.params.get("card_id", "")
			if muted_ids.has(mute_id):
				muted_ids.erase(mute_id)
			else:
				muted_ids[mute_id] = true
			card_mute_changed.emit(mute_id, muted_ids.has(mute_id))
			return
		"play_ability", "play_instant":
			# Same pre-submission flows as a left-click (X dialog, modal choice,
			# graveyard browser, one- or two-phase targeting) — the menu entry and
			# the click shortcut must play the card the same way.
			if await _begin_play_from_hand(action.params.get("card_id", ""), action.action_type):
				return
		"play_from_graveyard":
			var gy_play := get_graveyard_playable_ids()
			if not gy_play.is_empty():
				graveyard_play_requested.emit(gy_play)
			return
		"examine_graveyard":
			var gy_player: String = action.params.get("graveyard_player", "")
			var ids: Array = []
			for c in state.cards_in_zone(gy_player + "_graveyard"):
				ids.append(c.instance_id)
			graveyard_examine_requested.emit(gy_player, ids)
			return
		"use_quest":
			if action.params.get("_needs_gy_targets", false):
				await start_graveyard_selection(action.params.get("quest_id", ""))
				return
			# "Exhaust N allies" completion cost (The Love Potion): the context-menu
			# entry opens the ally picker, same as a left-click. Nothing is paid
			# until the popup confirms, so cancelling is still free — but a human
			# expects "Complete Quest" to take them to the choice, not to fail.
			if action.params.get("_needs_ally_exhaust", false):
				start_ally_exhaust_selection(action.params.get("quest_id", ""))
				return
		"use_ally_power":
			if action.params.get("_needs_gy_target", false):
				start_ally_graveyard_selection(action.params.get("card_id", ""))
				return
			if action.params.get("_needs_target", false):
				var cid: String = action.params.get("card_id", "")
				var ally_card := state.get_card(cid) if state else null
				var ally_def := db.get_def(ally_card.card_def_id) as CardDef if ally_card and db else null
				var ally_ap := StackResolver._ally_activated_power(ally_def) if ally_def else {}
				# Seva Shadowdancer: "(X), [Activate] -> heals X damage from target
				# hero or ally." X is the price AND the payload and is freely
				# chosen, so it is asked FIRST (Boris's dialog) and the targeting
				# flow is re-entered from confirm_x_value with the amount known —
				# unlike "Chipper" Ironbane / Staff of Dominance, whose X is
				# derived from the click and needs no dialog at all.
				if StackResolver.power_x_is_free(ally_ap):
					_targeting_source = cid
					x_select_requested.emit(cid,
						state.get_available_resources(local_player))
					return
				var ap_dmg_type: String
				# Two-pick sacrifice powers (Gertha, Besh'iah) open on phase 1, the
				# ally to SACRIFICE — a different question from what the effect
				# destroys, so it gets its own cursor and prompt.
				if StackResolver.power_sacrifice_is_separate(ally_ap):
					ap_dmg_type = "sacrifice"
				elif ally_ap and (ally_ap.get("effect", "") as String) in ["heal_target", "heal_x_from_target"]:
					ap_dmg_type = "heal"
				elif ally_ap and (ally_ap.get("effect", "") as String).begins_with("destroy"):
					ap_dmg_type = "destroy"   # Kavai — same cursor as Vanquish/Burn Away
				# Taking control of an ally (Helwen, Staff of Dominance) deals no
				# damage, so the melee default below would read as an attack —
				# use the shadow (dark) icon instead.
				elif ally_ap and (ally_ap.get("effect", "") as String) in ["control_ally_while_exhausted", "gain_control_ally"]:
					ap_dmg_type = "shadow"
				else:
					ap_dmg_type = (ally_ap.get("dmg_type", "") as String).to_lower() if ally_ap else ""
					# A damage power whose recipe prints no damage type (Rod of the
					# Ogre Magi: "deals 1 damage to target hero or ally") is still
					# DAMAGE — default to melee so the cursor/prompt read as damage
					# rather than falling through to the heal wording.
					if ap_dmg_type == "":
						ap_dmg_type = "melee"
				start_targeting(cid, "use_ally_power", ap_dmg_type, int(ally_ap.get("amount", 0)))
				return
		"begin_attack_targeting":
			if state.priority_player == local_player:
				# The weapon (if any) is auto-struck at the strike point, and the
				# cursor previews the damage including it.
				start_attack_targeting(action.params.get("attacker_id", ""),
					action.params.get("preferred_weapon_id", ""))
			return
		"begin_power_targeting":
			if state.priority_player == local_player:
				var hero_id: String = action.params.get("hero_id", "")
				if _hero_power_needs_gy_target(hero_id):
					start_hero_graveyard_selection(hero_id)
				elif _hero_power_needs_x(hero_id):
					# X-select flow: emit signal so the UI shows the number input dialog.
					var hero := state.get_card(hero_id)
					var max_x := state.get_available_resources(local_player) \
						if _is_heal_x_power(hero_id) \
						else (state.get_current_hp(hero_id, db) - 1) if hero else 1
					_targeting_source = hero_id
					x_select_requested.emit(hero_id, max_x)
				else:
					start_targeting(hero_id, "activate_power",
						_hero_power_dmg_type(hero_id), _hero_power_dmg_amount(hero_id))
			return
		"use_hero_power_direct":
			if state.priority_player != local_player:
				return
			var hero_id: String = action.params.get("hero_id", "")
			var act := PendingAction.make("activate_power", local_player,
				{"hero_id": hero_id, "target_id": ""})
			# UI-only: the power is legal, but its payoff may already be out of
			# reach this combat. Ask once; nothing is submitted until the answer
			# comes back. See data/ui_timing_warnings.md.
			var warn := timing_warning_for(hero_id)
			if warn != "":
				_pending_timing_action = act
				timing_warning_requested.emit(hero_id, warn)
				return
			var direct_power_events := await _submit(act)
			if direct_power_events.is_empty():
				return
			EventBus.emit_events(direct_power_events)
			await _pass_own_proposal(act)
			refresh_highlights()
			return
	if state.priority_player != local_player:
		return
	var events := await _submit(action)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	refresh_highlights()


# Alt+hover peek over a graveyard pile — same data as examine_graveyard, but
# driven by BoardRenderer's hover tracking rather than a click, and closed via
# close_graveyard_peek() the instant Alt is released or the hover ends.
func request_graveyard_peek(gy_player: String) -> void:
	if not state:
		return
	var ids: Array = []
	for c in state.cards_in_zone(gy_player + "_graveyard"):
		ids.append(c.instance_id)
	graveyard_peek_requested.emit(gy_player, ids)


# Alt+hover peek over the attachments of one host — the same browser as the
# graveyard peek, opened when a host carries MORE THAN ONE attachment (they all
# render at the same spot behind it, so only the top one is otherwise visible).
# Closed by close_graveyard_peek() like any other peek.
func request_attachment_peek(host_id: String, card_ids: Array) -> void:
	if not state:
		return
	var host_name := ""
	var host := state.get_card(host_id)
	if host and db:
		var host_def: CardDef = db.get_def(host.card_def_id)
		if host_def:
			host_name = host_def.card_name
	attachment_peek_requested.emit(host_name, card_ids)


func close_graveyard_peek() -> void:
	graveyard_peek_closed.emit()


# ── Helpers ────────────────────────────────────────────────────────────────────

# Returns all in-play cards that are valid targets for the given hero's power.
# For deal_damage_and_heal, returns damage targets (phase 1) or heal targets (phase 2).
func _get_hero_power_targets(hero_id: String) -> Array:
	if _is_radak_power(hero_id):
		if _targeting_first_target == "":
			# Phase 1: show owned Pets in ally_row.
			var pet_targets: Array = []
			for card in state.cards_in_zone(local_player + "_ally_row"):
				var probe := PendingAction.make("activate_power", local_player, {
					"hero_id": hero_id, "pet_id": card.instance_id, "target_id": "",
				})
				if StackResolver.can_submit(state, probe, db):
					pet_targets.append(card.instance_id)
			return pet_targets
		else:
			# Phase 2: show all in-play heroes and allies as damage targets.
			var dmg_targets: Array = []
			var pet_card := state.get_card(_targeting_first_target)
			var pet_def: CardDef = db.get_def(pet_card.card_def_id) if pet_card and db else null
			var x_val: int = pet_def.cost if pet_def else 0
			for pid in state.players:
				var ps2 := state.players.get(pid) as PlayerState
				if ps2 and ps2.hero_instance_id != "":
					var act := PendingAction.make("activate_power", local_player, {
						"hero_id": hero_id, "pet_id": _targeting_first_target,
						"target_id": ps2.hero_instance_id, "x_value": x_val,
					})
					if StackResolver.can_submit(state, act, db):
						dmg_targets.append(ps2.hero_instance_id)
				for card in state.cards_in_zone(pid + "_ally_row"):
					if card.instance_id == _targeting_first_target:
						continue
					var act := PendingAction.make("activate_power", local_player, {
						"hero_id": hero_id, "pet_id": _targeting_first_target,
						"target_id": card.instance_id, "x_value": x_val,
					})
					if StackResolver.can_submit(state, act, db):
						dmg_targets.append(card.instance_id)
			return dmg_targets

	if _is_damage_and_heal_power(hero_id):
		if _targeting_first_target == "":
			# Phase 1: show all valid damage targets (those that have at least one valid heal partner).
			var valid_dmg_targets: Array = []
			for pid in state.players:
				var ps := state.players.get(pid) as PlayerState
				if ps and ps.hero_instance_id != "":
					if _any_valid_heal_target(hero_id, ps.hero_instance_id) != "":
						valid_dmg_targets.append(ps.hero_instance_id)
				for card in state.cards_in_zone(pid + "_ally_row"):
					if _any_valid_heal_target(hero_id, card.instance_id) != "":
						valid_dmg_targets.append(card.instance_id)
			return valid_dmg_targets
		else:
			# Phase 2: show valid heal targets for the already-chosen damage target.
			var heal_targets: Array = []
			for pid in state.players:
				var ps := state.players.get(pid) as PlayerState
				if ps and ps.hero_instance_id != "":
					var id := ps.hero_instance_id
					if id != _targeting_first_target:
						var act := PendingAction.make("activate_power", local_player, {
							"hero_id": hero_id, "target_id": _targeting_first_target,
							"heal_target_id": id,
						})
						if StackResolver.can_submit(state, act, db):
							heal_targets.append(id)
				for card in state.cards_in_zone(pid + "_ally_row"):
					if card.instance_id != _targeting_first_target:
						var act := PendingAction.make("activate_power", local_player, {
							"hero_id": hero_id, "target_id": _targeting_first_target,
							"heal_target_id": card.instance_id,
						})
						if StackResolver.can_submit(state, act, db):
							heal_targets.append(card.instance_id)
			return heal_targets

	var result: Array = []
	for pid in state.players:
		var ps := state.players.get(pid) as PlayerState
		if ps and ps.hero_instance_id != "":
			var act := PendingAction.make("activate_power", local_player,
				{"hero_id": hero_id, "target_id": ps.hero_instance_id})
			if StackResolver.can_submit(state, act, db):
				result.append(ps.hero_instance_id)
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_ally_row"):
			var act := PendingAction.make("activate_power", local_player,
				{"hero_id": hero_id, "target_id": card.instance_id})
			if StackResolver.can_submit(state, act, db):
				result.append(card.instance_id)
	return result


func _is_damage_and_heal_power(hero_id: String) -> bool:
	if not db:
		return false
	var hero := state.get_card(hero_id)
	if not hero:
		return false
	var def := db.get_def(hero.card_def_id) as CardDef
	if not def:
		return false
	return StackResolver._power_effect_is(def, "deal_damage_and_heal")


# Returns the id of any valid heal target paired with dmg_target, or "" if none.
func _any_valid_heal_target(hero_id: String, dmg_target: String) -> String:
	for pid in state.players:
		var ps := state.players.get(pid) as PlayerState
		if ps and ps.hero_instance_id != "" and ps.hero_instance_id != dmg_target:
			var act := PendingAction.make("activate_power", local_player, {
				"hero_id": hero_id, "target_id": dmg_target,
				"heal_target_id": ps.hero_instance_id,
			})
			if StackResolver.can_submit(state, act, db):
				return ps.hero_instance_id
		for card in state.cards_in_zone(pid + "_ally_row"):
			if card.instance_id != dmg_target:
				var act := PendingAction.make("activate_power", local_player, {
					"hero_id": hero_id, "target_id": dmg_target,
					"heal_target_id": card.instance_id,
				})
				if StackResolver.can_submit(state, act, db):
					return card.instance_id
	return ""


# Returns all in-play cards that are valid targets for an enters-play effect.
func _get_enter_play_targets(source_card_id: String) -> Array:
	var result: Array = []
	for pid in state.players:
		var ps := state.players.get(pid) as PlayerState
		if ps and ps.hero_instance_id != "":
			var act := PendingAction.make("choose_enter_play_target", local_player,
				{"source_card_id": source_card_id, "target_id": ps.hero_instance_id})
			if StackResolver.can_submit(state, act, db):
				result.append(ps.hero_instance_id)
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_ally_row"):
			var act := PendingAction.make("choose_enter_play_target", local_player,
				{"source_card_id": source_card_id, "target_id": card.instance_id})
			if StackResolver.can_submit(state, act, db):
				result.append(card.instance_id)
	# Hur Shieldsmasher / Zygore Bladebreaker: target equipment (armor/weapon).
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_hero_row"):
			var eq_def := db.get_def(card.card_def_id) as CardDef if db else null
			if not eq_def or eq_def.card_type != "Equipment":
				continue
			var act := PendingAction.make("choose_enter_play_target", local_player,
				{"source_card_id": source_card_id, "target_id": card.instance_id})
			if StackResolver.can_submit(state, act, db):
				result.append(card.instance_id)
	# Sister Rot: target in-play ability cards (ongoing abilities, totems,
	# attachments). Totems already came through the ally-row loop above, so
	# skip anything already collected.
	if db:
		for ab_id in StackResolver.get_destroy_kind_candidates(state, db, "ability"):
			if ab_id in result:
				continue
			var act := PendingAction.make("choose_enter_play_target", local_player,
				{"source_card_id": source_card_id, "target_id": ab_id})
			if StackResolver.can_submit(state, act, db):
				result.append(ab_id)
	return result


func _get_ability_targets(card_id: String) -> Array:
	# Expose Armor: the pool is armor, and the count is already fixed.
	if _is_expose_targets(card_id):
		return _get_expose_targets(card_id)
	if _is_multi_target(card_id):
		return _get_chain_lightning_targets(card_id)
	# Lightning Storm: every legal ally stays offered for every one of the X
	# clicks (the same ally may take several points).
	if _is_divided_damage(card_id):
		return _get_divided_targets(card_id)
	# Burn Away / Shattering Blow: targets are in-play ability / equipment
	# cards (hero rows, totems, attachments), not heroes and allies.
	var kind := _destroy_kind(card_id)
	# Lobotomize: the pool is resources (either row), not heroes and allies.
	if kind in ["ability", "equipment", "armor", "resource"]:
		return _get_destroy_kind_targets(card_id, "play_ability", kind)
	# Crushing Blow: the CURRENT phase's pool only (armor first, then weapon).
	if _is_choose_destroy(card_id):
		return _get_choose_destroy_targets(card_id, "play_ability")
	# Windfury Weapon (`attach:melee_weapon`): targets are the caster's own Melee
	# weapons in the hero row, not heroes/allies.
	var src_card := state.get_card(card_id)
	var src_def := db.get_def(src_card.card_def_id) as CardDef if src_card else null
	if src_def and StackResolver._attach_targets_weapon_only(src_def):
		var w_result: Array = []
		for card in state.cards_in_zone(local_player + "_hero_row"):
			var w_act := PendingAction.make("play_ability", local_player,
				_instant_params(card_id, card.instance_id))
			if StackResolver.can_submit(state, w_act, db):
				w_result.append(card.instance_id)
		return w_result
	var result: Array = []
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_ally_row"):
			var act := PendingAction.make("play_ability", local_player,
				_instant_params(card_id, card.instance_id))
			if StackResolver.can_submit(state, act, db):
				result.append(card.instance_id)
		var ps := state.players.get(pid) as PlayerState
		if ps and ps.hero_instance_id != "":
			var act := PendingAction.make("play_ability", local_player,
				_instant_params(card_id, ps.hero_instance_id))
			if StackResolver.can_submit(state, act, db):
				result.append(ps.hero_instance_id)
	return result


# Remaining legal candidates for the current Chain Lightning wave, given
# targets already picked this cast (_chain_lightning_picked). can_submit
# (via StackResolver._can_play_chain_lightning) naturally excludes Untargetable
# candidates on the 1st wave only, and excludes already-picked candidates.
func _get_chain_lightning_targets(card_id: String) -> Array:
	var result: Array = []
	var atype := _action_type_for(card_id)
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_ally_row"):
			var probe := PendingAction.make(atype, local_player,
				_chain_lightning_params(card.instance_id))
			if StackResolver.can_submit(state, probe, db):
				result.append(card.instance_id)
		var ps := state.players.get(pid) as PlayerState
		if ps and ps.hero_instance_id != "":
			var probe := PendingAction.make(atype, local_player,
				_chain_lightning_params(ps.hero_instance_id))
			if StackResolver.can_submit(state, probe, db):
				result.append(ps.hero_instance_id)
	return result


# Remaining legal allies for the current Lightning Storm click. Unlike Chain
# Lightning nothing drops out as picks accumulate — repeats are the point — so
# this is just "every ally the announce would accept as the next point".
func _get_divided_targets(card_id: String) -> Array:
	var result: Array = []
	var atype := _action_type_for(card_id)
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_ally_row"):
			var probe := PendingAction.make(atype, local_player,
				_divided_params(card.instance_id, true))
			if StackResolver.can_submit(state, probe, db):
				result.append(card.instance_id)
	return result


func _get_instant_targets(card_id: String) -> Array:
	# Expose Armor: the pool is armor, and the count is already fixed.
	if _is_expose_targets(card_id):
		return _get_expose_targets(card_id)
	# Escape Artist's interrupt mode targets a LINK on the chain, not a hero or
	# ally — the pool comes from the resolver, filtered through can_submit like
	# every other targeting mode.
	if _is_interrupt_mode():
		var i_result: Array = []
		# The pool is asked for WITHOUT the hero rider and then filtered through
		# can_submit, which applies whichever rider the card actually carries —
		# so Escape Artist still only offers links aimed at our hero, and
		# Counterspell offers every ability card on the chain.
		for cid in StackResolver.get_interrupt_candidates(state, db, local_player, false):
			var i_act := PendingAction.make(_action_type_for(card_id), local_player,
				_instant_params(card_id, cid))
			if StackResolver.can_submit(state, i_act, db):
				i_result.append(cid)
		return i_result
	if _is_multi_target(card_id):
		return _get_chain_lightning_targets(card_id)
	if _is_divided_damage(card_id):
		return _get_divided_targets(card_id)
	var kind := _destroy_kind(card_id)
	if kind in ["ability", "equipment", "armor", "resource"]:
		return _get_destroy_kind_targets(card_id, "play_instant", kind)
	# Crushing Blow: the CURRENT phase's pool only (armor first, then weapon).
	if _is_choose_destroy(card_id):
		return _get_choose_destroy_targets(card_id, "play_instant")
	var result: Array = []
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_ally_row"):
			var act := PendingAction.make("play_instant", local_player,
				_instant_params(card_id, card.instance_id))
			if StackResolver.can_submit(state, act, db):
				result.append(card.instance_id)
		var ps := state.players.get(pid) as PlayerState
		if ps and ps.hero_instance_id != "":
			var act := PendingAction.make("play_instant", local_player,
				_instant_params(card_id, ps.hero_instance_id))
			if StackResolver.can_submit(state, act, db):
				result.append(ps.hero_instance_id)
	return result


# destroy_target kind of a hand card's def ("" when not a destroy spell).
func _destroy_kind(card_id: String) -> String:
	if not db:
		return ""
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return StackResolver.destroy_target_kind(def) if def else ""


# Legal targets for a destroy_target:ability / :equipment / :armor spell (Burn
# Away / Shattering Blow / Sunder Armor) — candidates from the resolver, filtered through can_submit
# like every other targeting mode.
func _get_destroy_kind_targets(card_id: String, action_type: String, kind: String) -> Array:
	var result: Array = []
	for cid in StackResolver.get_destroy_kind_candidates(state, db, kind):
		var act := PendingAction.make(action_type, local_player,
			{"card_id": card_id, "target_id": cid})
		if StackResolver.can_submit(state, act, db):
			result.append(cid)
	return result


# Params for a play_instant/play_ability probe/submission — carries the modal
# mode index (707.1c) when the current targeting flow came from a mode choice,
# and the announced X (Aimed Shot) when it came from the X-select dialog.
func _instant_params(card_id: String, target_id: String) -> Dictionary:
	var params := {"card_id": card_id, "target_id": target_id}
	# Ravenous Bite: two sequential ally picks ride one submission. During
	# phase 1 (no first pick yet) the probe fills BOTH slots with the clicked
	# ally — legal, since the card may name the same ally twice — so
	# can_submit answers "is this a legal +ATK target?" on its own.
	if _is_atk_swing(card_id):
		if _targeting_first_target == "":
			params["target_id_2"] = target_id
		else:
			params["target_id"]   = _targeting_first_target
			params["target_id_2"] = target_id
	# Shock and Soothe: two sequential picks ride one submission. During phase 1
	# (no first pick yet) the probe pairs the clicked character with SOME other
	# legal character, so can_submit answers "is this a legal damage target?" on
	# its own — the two slots must be distinct ("another"), so the clicked one
	# can't stand in for both the way Ravenous Bite's can.
	if _is_instant_damage_and_heal(card_id):
		if _targeting_first_target == "":
			params["heal_target_id"] = _any_valid_instant_heal_target(card_id, target_id)
		else:
			params["target_id"]      = _targeting_first_target
			params["heal_target_id"] = target_id
	# Sever the Cord: the sacrificed ally rides the same submission as the
	# target. During phase 1 (no pick yet) the clicked ally fills BOTH slots, so
	# can_submit answers "is this a legal sacrifice?" on its own — naming the
	# sacrifice as the target is legal (targets are chosen before costs are
	# paid), it just fizzles, so only own allies pass the probe.
	if _is_play_cost_sacrifice(card_id):
		if _targeting_first_target == "":
			params["sacrifice_id"] = target_id
		else:
			params["sacrifice_id"] = _targeting_first_target
	# Skewer: the chosen source ally rides the same submission as the target.
	# During phase 1 (no pick yet) the clicked ally fills BOTH slots, so
	# can_submit answers "is this a legal source?" on its own — an ally may be
	# told to skewer itself, so only own allies pass the probe.
	if _is_ally_atk_damage(card_id):
		if _targeting_first_target == "":
			params["source_id"] = target_id
			# The source is CHOSEN, not targeted, so an Untargetable ally of our
			# own is a legal choice — probing it against itself would wrongly
			# reject it. Pair it with some legal victim instead, so can_submit
			# answers "is this a legal source?" alone.
			params["target_id"] = _any_valid_skewer_target(card_id, target_id)
		else:
			params["source_id"] = _targeting_first_target
	# Dark Pact: the sacrificed Pet is the card's only pick, so a single click
	# both fills and submits `sacrifice_id`.
	if _is_play_cost_sacrifice_pet(card_id):
		params["sacrifice_id"] = target_id
	# Eviscerate: the Combo cards exiled as an additional cost were picked in the
	# browser before targeting began, so they ride every probe and the final
	# submission from here. Keyed on the source card, so a different spell's
	# targeting can never inherit them.
	if card_id == _play_cost_gy_source and not _play_cost_gy_ids.is_empty():
		params["cost_ids"] = _play_cost_gy_ids.duplicate()
	if _targeting_mode >= 0:
		params["mode"] = _targeting_mode
	if _targeting_x_value > 0:
		params["x_value"] = _targeting_x_value
	# Shield Bash: the chosen alternative cost rides the submission. Keyed on
	# the source card so a different spell's targeting can never inherit it.
	if _alt_cost_id != "" and card_id == _targeting_source:
		params["alt_cost_id"] = _alt_cost_id
	# Mind Control: X is derived from the clicked ally's printed cost, so it is
	# filled in here rather than parked by the X dialog. X = 0 is legal (a
	# token), which is why this writes the key unconditionally.
	if _attach_x_from_target(card_id):
		params["x_value"] = _attach_x_for(target_id)
	return params


# True for a hand card whose X must equal its announced target's printed cost
# (Mind Control) — the UI reads X off the click instead of opening the dialog.
func _attach_x_from_target(card_id: String) -> bool:
	if not db or card_id == "":
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return def != null and StackResolver.attach_cost_matches_target(def)


func _attach_x_for(target_id: String) -> int:
	if not db or target_id == "":
		return 0
	var t := state.get_card(target_id)
	var t_def := db.get_def(t.card_def_id) as CardDef if t else null
	return StackResolver.printed_cost(t_def) if t_def else 0


# True for a hand card with a "destroy an ally in your party" additional play
# cost (Sever the Cord, `play_cost_sacrifice_ally`): the sacrifice is picked
# first, the spell's own target second — the two-phase `_targeting_first_target`
# flow Ravenous Bite and Gertha's two-pick power already use.
func _is_play_cost_sacrifice(card_id: String) -> bool:
	if not db or card_id == "":
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return StackResolver.play_cost_sacrifices_ally(def)


# True for a hand card with a "destroy one of your Pets" additional play cost
# (Dark Pact, `play_cost_sacrifice_pet`): unlike Sever the Cord the sacrifice
# is the card's ONLY pick — no separate destroy target — so it is a single
# click rather than the two-phase flow.
func _is_play_cost_sacrifice_pet(card_id: String) -> bool:
	if not db or card_id == "":
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return StackResolver.play_cost_sacrifices_pet(def)


# Some legal victim to pair with `source` while probing Skewer's phase 1 ("" if
# none — the card then has no legal play at all). Builds the params by hand to
# avoid recursing through _instant_params.
func _any_valid_skewer_target(card_id: String, source: String) -> String:
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_ally_row"):
			var probe := PendingAction.make(_action_type_for(card_id), local_player, {
				"card_id": card_id, "source_id": source,
				"target_id": card.instance_id,
			})
			if StackResolver.can_submit(state, probe, db):
				return card.instance_id
	return ""


# True for Skewer (`ally_atk_damage:ally`): "Choose an ally in your party. It
# deals damage equal to its ATK to target ally." The chosen source is picked
# first, the damaged ally second — Sever the Cord's two-phase flow, except the
# first pick is a CHOICE (not a target, so Untargetable doesn't restrict it) and
# it costs nothing, so backing out is free right up to submission.
func _is_ally_atk_damage(card_id: String) -> bool:
	if not db or card_id == "":
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return StackResolver.is_ally_atk_damage_def(def)


# The damage type Skewer's chosen source deals — always MELEE, matching the
# packet built at resolution: per 408.3a a packet takes the source character's
# printed damage type only when it is created during combat conclusion, and this
# one is created outside combat by a modifier that names no type. Drives the
# phase-2 targeting cursor icon.
func _skewer_source_dmg_type(_source_id: String) -> String:
	return "melee"


# True for a two-target damage+heal spell played from hand (Shock and Soothe,
# `deal_damage_and_heal:3:nature:3`): damage target picked first, heal target
# second, and the two must differ. Same two-phase `_targeting_first_target`
# flow as the Grennan hero power version.
func _is_instant_damage_and_heal(card_id: String) -> bool:
	if not db or card_id == "":
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return StackResolver.is_damage_and_heal_def(def)


# Some legal heal target to pair with `dmg_target` while probing phase 1 ("" if
# none — the damage target then isn't offerable). Builds the params by hand to
# avoid recursing through _instant_params.
func _any_valid_instant_heal_target(card_id: String, dmg_target: String) -> String:
	for pid in state.players:
		var ps := state.players.get(pid) as PlayerState
		var candidates: Array = []
		if ps and ps.hero_instance_id != "":
			candidates.append(ps.hero_instance_id)
		for card in state.cards_in_zone(pid + "_ally_row"):
			candidates.append(card.instance_id)
		for cand in candidates:
			if cand == dmg_target:
				continue
			var probe := PendingAction.make(_action_type_for(card_id), local_player, {
				"card_id": card_id, "target_id": dmg_target, "heal_target_id": cand,
			})
			if StackResolver.can_submit(state, probe, db):
				return cand
	return ""


# True for a two-target ATK-swing spell (Ravenous Bite, `atk_swing:3:-3`):
# "+3 ATK" ally picked first, "-3 ATK" ally second. Unlike Chain Lightning /
# Multi-Shot both picks are mandatory and both respect Untargetable, so this
# uses the two-phase `_targeting_first_target` flow (deal_damage_and_heal's)
# rather than the multi-target list.
func _is_atk_swing(card_id: String) -> bool:
	if not db or card_id == "":
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return StackResolver.is_atk_swing_def(def)


# ── Crushing Blow (dark_portal_120) — `choose_destroy:armor:weapon` ───────────
# "Choose one or both: Destroy target armor; or destroy target weapon." Unlike
# every other two-pick spell in the pool, EACH half is independently OPTIONAL
# and the two may be picked in EITHER order — so this is its own small state
# machine (_cd_source / _cd_phase / _cd_picks) layered on top of the ordinary
# targeting flow rather than a rider on `_targeting_first_target`, which has
# neither a notion of "skip this pick" nor of an order-free pair.
func _is_choose_destroy(card_id: String) -> bool:
	if not db or card_id == "":
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return StackResolver.is_choose_destroy_def(def)


func _begin_choose_destroy(card_id: String) -> void:
	_cd_source = card_id
	_cd_picks  = {"target_id": "", "target_id_2": ""}
	await _advance_choose_destroy(0)


# Re-opens the pick with whichever kinds are still UNCHOSEN and still have a
# legal candidate. The order is the player's — both kinds are offered together
# until one is taken. With nothing left to pick the cast submits itself.
func _advance_choose_destroy(_phase: int = 0) -> void:
	var kinds := _cd_open_kinds()
	if kinds.is_empty():
		await _finish_choose_destroy()
		return
	_cd_phase = 0
	_targeting_source      = _cd_source
	_targeting_action_type = _action_type_for(_cd_source)
	var label := "cb_any" if kinds.size() > 1 else "cb_" + String(kinds[0])
	targeting_started.emit(_cd_source, label, 0)
	refresh_highlights()


# Kinds not yet picked whose pool is non-empty — the pickable set right now.
func _cd_open_kinds() -> Array:
	var out: Array = []
	if _cd_source == "":
		return out
	var def := db.get_def(state.get_card(_cd_source).card_def_id) as CardDef
	var kinds := StackResolver.choose_destroy_kinds(def)
	var keys := ["target_id", "target_id_2"]
	for i in kinds.size():
		if i >= keys.size():
			break
		if String(_cd_picks.get(keys[i], "")) != "":
			continue
		if StackResolver.get_destroy_kind_candidates(state, db, kinds[i]).is_empty():
			continue
		out.append(kinds[i])
	return out


# Which slot a clicked card belongs in — the positional slot of the kind it
# matches, and only while that slot is still open. "" = not a legal pick.
func _cd_slot_for(target_id: String) -> String:
	var def := db.get_def(state.get_card(_cd_source).card_def_id) as CardDef
	var kinds := StackResolver.choose_destroy_kinds(def)
	var keys := ["target_id", "target_id_2"]
	for i in kinds.size():
		if i >= keys.size():
			break
		if String(_cd_picks.get(keys[i], "")) != "":
			continue
		if StackResolver.get_destroy_kind_candidates(state, db, kinds[i]).has(target_id):
			return keys[i]
	return ""


func _cd_has_pick() -> bool:
	return String(_cd_picks.get("target_id", "")) != "" 		or String(_cd_picks.get("target_id_2", "")) != ""


func _finish_choose_destroy() -> void:
	var atype := _action_type_for(_cd_source)
	var params := {"card_id": _cd_source}
	params.merge(_cd_picks)
	var action := PendingAction.make(atype, local_player, params)
	_cd_source = ""
	_cd_phase  = -1
	_targeting_source      = ""
	_targeting_action_type = ""
	targeting_cancelled.emit()
	if not StackResolver.can_submit(state, action, db):
		refresh_highlights()
		return
	var events := await _submit(action)
	if events.is_empty():
		refresh_highlights()
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(action)
	refresh_highlights()


# Legal candidates for the CURRENT phase only (armor OR weapon, never both at
# once), with whatever the other phase already picked riding along on the probe.
func _get_choose_destroy_targets(card_id: String, action_type: String) -> Array:
	var result: Array = []
	if _cd_phase < 0:
		return result
	var def := db.get_def(state.get_card(card_id).card_def_id) as CardDef
	var kinds := StackResolver.choose_destroy_kinds(def)
	var keys := ["target_id", "target_id_2"]
	for i in kinds.size():
		if i >= keys.size():
			break
		if String(_cd_picks.get(keys[i], "")) != "":
			continue
		for cid in StackResolver.get_destroy_kind_candidates(state, db, kinds[i]):
			var params: Dictionary = _cd_picks.duplicate()
			params["card_id"] = card_id
			params[keys[i]] = cid
			var act := PendingAction.make(action_type, local_player, params)
			if StackResolver.can_submit(state, act, db) and not result.has(cid):
				result.append(cid)
	return result


# Largest X the player can announce for an X-cost hand card right now. Asked of
# get_play_cost one X at a time rather than derived arithmetically, so any
# cost aura it applies is honoured exactly — Elemental Focus' "(1) less, to a
# minimum of (1)" makes Lightning Storm's total `2 + X - 1`, and the player
# should be offered the extra point of damage that discount buys, not the X
# the printed cost would allow.
func _max_affordable_x(card_id: String) -> int:
	if not state or not db:
		return 0
	var avail := state.get_available_resources(local_player)
	var best := 0
	for x in range(1, avail + 1):
		if state.get_play_cost(card_id, db, x) <= avail:
			best = x
		else:
			break
	return best


func _card_cost_x(card_id: String) -> bool:
	if not db:
		return false
	var card := state.get_card(card_id)
	var def := db.get_def(card.card_def_id) as CardDef if card else null
	return def != null and def.cost_x


func _instant_needs_target(card_id: String) -> bool:
	if not db:
		return false
	var card := state.get_card(card_id)
	if not card:
		return false
	var def := db.get_def(card.card_def_id) as CardDef
	if not def:
		return false
	if _is_multi_target(card_id):
		return true
	return StackResolver._instant_needs_target(def)


func _hero_power_needs_target(hero_id: String) -> bool:
	if not db: return false
	var hero := state.get_card(hero_id)
	if not hero: return false
	var def := db.get_def(hero.card_def_id) as CardDef
	if not def: return false
	for entry in def.effects.split("|"):
		var key := entry.strip_edges().split(":")[0].strip_edges()
		if key in ["deal_damage_to_target", "destroy_exhausted_ally", "deal_damage_and_heal", "deal_x_damage_to_ally", "deal_7_minus_hand_to_hero", "heal_x_from_target", "radak_pet_sacrifice", "graveyard_to_hand", "target_cant_attack", "prevent_next_damage_target"]:
			return true
	return false


func _hero_power_needs_gy_target(hero_id: String) -> bool:
	if not db: return false
	var hero := state.get_card(hero_id)
	if not hero: return false
	var def := db.get_def(hero.card_def_id) as CardDef
	if not def: return false
	return StackResolver._power_effect_is(def, "graveyard_to_hand")


func _hero_power_dmg_type(hero_id: String) -> String:
	if not db: return ""
	var hero := state.get_card(hero_id)
	if not hero: return ""
	var def := db.get_def(hero.card_def_id) as CardDef
	if not def: return ""
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		match parts[0]:
			"destroy_exhausted_ally":
				return "destroy"
			"deal_damage_to_target", "deal_damage_and_heal":
				if parts.size() > 2:
					return parts[2].to_lower()
			"deal_7_minus_hand_to_hero":
				if parts.size() > 1:
					return parts[1].to_lower()
			"heal_x_from_target":
				return "heal"
			"radak_pet_sacrifice":
				return "destroy"  # phase 1 = sacrifice (skull); phase 2 re-emits shadow
	return ""


func _card_dmg_type(card_id: String) -> String:
	if not db: return ""
	var card := state.get_card(card_id)
	if not card: return ""
	var def := db.get_def(card.card_def_id) as CardDef
	if not def: return ""
	for entry in def.effects.split("|"):
		var key := entry.strip_edges().split(":")[0].strip_edges()
		match key:
			"destroy_target", "destroy_exhausted_ally", "destroy_targets_per_cost_removed": return "destroy"
			"deal_damage_to_target", "deal_damage_and_heal", "attach_deal_damage", 					"deal_damage_weapon_atk", "cleave_weapon_atk", "two_target_damage_if_weapon":
				var parts := entry.strip_edges().split(":")
				if parts.size() > 2: return parts[2].to_lower()
			"chain_lightning":
				var parts := entry.strip_edges().split(":")
				if parts.size() > 4: return parts[4].to_lower()
			"multi_shot":
				var parts := entry.strip_edges().split(":")
				if parts.size() > 2: return parts[2].to_lower()
			# Lightning Storm (divided_damage:X:TYPE:ally) — parts[1] is the
			# literal "X", the type is the third field.
			"divided_damage":
				var parts := entry.strip_edges().split(":")
				if parts.size() > 2: return parts[2].to_lower()
			"heal_target": return "heal"
	return ""


# Chain Lightning's per-target amount (recipe: chain_lightning:3:2:1:TYPE).
# picked_count is how many targets have already been chosen (0 = first target).
func _chain_lightning_amount_for(card_id: String, picked_count: int) -> int:
	if not db: return 0
	var card := state.get_card(card_id)
	if not card: return 0
	var def := db.get_def(card.card_def_id) as CardDef
	if not def: return 0
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "chain_lightning" and parts.size() > 1 + picked_count:
			return _preview_dmg(int(parts[1 + picked_count]), _card_dmg_type(card_id), true)
		# Multi-Shot deals the same amount to every target (recipe multi_shot:N:TYPE).
		if parts[0].strip_edges() == "multi_shot" and parts.size() > 1:
			return _preview_dmg(int(parts[1]), _card_dmg_type(card_id), true)
		# Cleave: live weapon read (flat part plus the best Melee weapon's ATK),
		# same amount to every target — same live-board convention as Mortal
		# Strike's single-target deal_damage_weapon_atk.
		if parts[0].strip_edges() == "two_target_damage_if_weapon" and parts.size() > 1:
			return _preview_dmg(int(parts[1]), _card_dmg_type(card_id), true)
		if parts[0].strip_edges() == "cleave_weapon_atk":
			return _preview_dmg(StackResolver.cleave_damage_amount(
				state, def, local_player, db), _card_dmg_type(card_id), true)
	return 0


# Damage amount shown on the targeting cursor for damage effects
# (deal_damage_to_target:N:TYPE). 0 when the card deals no direct damage.
func _card_dmg_amount(card_id: String) -> int:
	if not db: return 0
	var card := state.get_card(card_id)
	if not card: return 0
	var def := db.get_def(card.card_def_id) as CardDef
	if not def: return 0
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		match parts[0].strip_edges():
			"deal_damage_to_target", "attach_deal_damage", "deal_damage_and_heal":
				if parts.size() > 1:
					# Eviscerate: "…X is 2 plus the number of Combo cards
					# removed." The cost is picked before targeting opens, so by
					# the time this cursor is drawn the count is known.
					var extra := 0
					if card_id == _play_cost_gy_source:
						extra = StackResolver.damage_per_cost_removed(def) 								* _play_cost_gy_ids.size()
					return _preview_dmg(int(parts[1]) + extra,
							_card_dmg_type(card_id), true)
			"deal_damage_weapon_atk":
				# Mortal Strike: the amount is a live board read (flat part plus
				# the best Melee weapon's ATK), so the cursor asks the resolver
				# rather than the printed number — the two can't disagree.
				return _preview_dmg(StackResolver.weapon_atk_damage_amount(
					state, def, local_player, db), _card_dmg_type(card_id), true)
			"chain_lightning":
				if parts.size() > 1:
					return _preview_dmg(int(parts[1]), _card_dmg_type(card_id), true)
			"multi_shot":
				if parts.size() > 1:
					return _preview_dmg(int(parts[1]), _card_dmg_type(card_id), true)
			"cleave_weapon_atk":
				# Cleave: the amount is a live board read, same as Mortal Strike's
				# deal_damage_weapon_atk above — the cursor asks the resolver
				# rather than the printed number so the two can't disagree.
				return _preview_dmg(StackResolver.cleave_damage_amount(
					state, def, local_player, db), _card_dmg_type(card_id), true)
	return 0


# The targeting cursor should show what the effect will ACTUALLY deal, not the
# printed number: hero-sourced damage passes through the 717-style replacement
# effects (Chromatic Cloak, Shadowform / Aspect of the Hawk, World in Flames) as
# it enters the packet pipeline. Mirrors StackResolver.defer_packets — see
# StackResolver.preview_hero_damage_amount.
func _preview_dmg(amount: int, dmg_type: String, from_ability: bool) -> int:
	if amount <= 0 or dmg_type in ["", "heal", "destroy"]:
		return amount
	return StackResolver.preview_hero_damage_amount(state, db, local_player,
		amount, dmg_type, from_ability)


func _hero_power_dmg_amount(hero_id: String) -> int:
	if not db: return 0
	var hero := state.get_card(hero_id)
	if not hero: return 0
	var def := db.get_def(hero.card_def_id) as CardDef
	if not def: return 0
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0] in ["deal_damage_to_target", "deal_damage_and_heal"] and parts.size() > 1:
			# Hero POWERS are not abilities — Chromatic Cloak doesn't apply, but
			# the typed bonuses / fire doubling do.
			return _preview_dmg(int(parts[1]), _hero_power_dmg_type(hero_id), false)
	return 0


func _action_type_for(instance_id: String) -> String:
	var card := state.get_card(instance_id)
	if not card:
		return ""
	if not db:
		return "play_ally"   # fallback when no db (tests without db)
	var def: CardDef = db.get_def(card.card_def_id)
	if not def:
		return ""
	if def.card_type in ["Quest", "Location"]:
		return "place_resource"
	if def.card_type == "Ally":
		return "play_ally"
	if def.card_type == "Equipment":
		return "play_equipment"
	# Ongoing Ability that enters play (e.g. Searing Totem, an Instant Ability)
	# routes to play_ability even when Instant — see base_ai._action_type_for.
	if def.card_type == "Ability" and StackResolver.is_ongoing_def(def):
		return "play_ability"
	if def.is_instant:
		return "play_instant"
	if def.card_type == "Ability":
		return "play_ability"
	return ""   # other unimplemented types


func _ability_needs_target(card_id: String) -> bool:
	if _is_multi_target(card_id):
		return true
	# Expose Armor: the number of targets is the additional cost, so when that
	# cost can't be paid at all (an empty graveyard, or no armor to break) the
	# card announces NO target and plays straight out of the hand at X = 0.
	# Only reachable when start_play_cost_graveyard_selection declined to open
	# the browser, but asked honestly rather than assumed.
	if _is_expose_targets(card_id):
		var ex_card := state.get_card(card_id)
		var ex_def := db.get_def(ex_card.card_def_id) as CardDef if ex_card else null
		return ex_def != null and StackResolver.expose_max_targets(
				state, local_player, ex_def, db) > 0
	# Dark Pact: no separate target, but the sacrificed Pet still needs a
	# pre-submission pick (see _is_play_cost_sacrifice_pet).
	if _is_play_cost_sacrifice_pet(card_id):
		return true
	return _instant_needs_target(card_id)


# "Chipper" Ironbane: "(X), Destroy [this] -> Destroy target ability or
# equipment with cost X." X isn't a free choice — a legal announce always has
# X == the target's printed cost, so it's DERIVED from the click rather than
# asked for in an X dialog. Returns 0 for every fixed-cost power (the resolver
# ignores x_value there).
func _ally_power_x_for(ally_id: String, target_id: String) -> int:
	if not db or not state:
		return 0
	var ally := state.get_card(ally_id)
	var ally_def := db.get_def(ally.card_def_id) as CardDef if ally else null
	var ap := StackResolver._ally_activated_power(ally_def) if ally_def else {}
	if not bool(ap.get("cost_x", false)):
		return 0
	# Seva Shadowdancer's X is the PLAYER's choice, not the target's cost, so it
	# comes from the X dialog answered before targeting began (confirm_x_value
	# parked it on _targeting_x_value) rather than from the clicked card.
	if StackResolver.power_x_is_free(ap):
		return max(_targeting_x_value, 1)
	var t := state.get_card(target_id)
	var t_def := db.get_def(t.card_def_id) as CardDef if t else null
	return StackResolver.printed_cost(t_def) if t_def else 0


func _get_ally_power_targets(ally_id: String) -> Array:
	var result: Array = []
	if not db or not state:
		return result
	var ally := state.get_card(ally_id)
	if not ally:
		return result
	var ally_def := db.get_def(ally.card_def_id) as CardDef
	var ally_ap := StackResolver._ally_activated_power(ally_def) if ally_def else {}
	var ally_ap_kind := (ally_ap.get("targets", "") as String)
	# Two-pick sacrifice powers (Gertha, The Old Crone → destroy target ally;
	# Besh'iah → destroy target ability). Phase 1 = the ally to SACRIFICE (our own
	# party, the source itself included); phase 2 = whatever the power's own
	# effect targets, which is why it delegates by target kind rather than
	# assuming allies. Checked before the kind branches below — Besh'iah's kind is
	# "ability", and answering that first would skip her sacrifice pick entirely.
	if StackResolver.power_sacrifice_is_separate(ally_ap):
		if _targeting_first_target == "":
			for card in state.cards_in_zone(local_player + "_ally_row"):
				result.append(card.instance_id)
			return result
		return _ally_power_effect_targets(ally_id, ally_ap_kind,
			{"sacrifice_id": _targeting_first_target})
	if ally_ap_kind in ["ability_or_equipment", "ability", "equipment"]:
		return _ally_power_effect_targets(ally_id, ally_ap_kind, {})
	if _is_ally_damage_and_heal_power(ally_id):
		if _targeting_first_target == "":
			# Phase 1: show all valid damage targets (those with a valid heal partner).
			for pid in state.players:
				for card in state.cards_in_zone(pid + "_ally_row"):
					if _any_valid_ally_heal_target(ally_id, card.instance_id) != "":
						result.append(card.instance_id)
				var ps := state.players.get(pid) as PlayerState
				if ps and ps.hero_instance_id != "" \
						and _any_valid_ally_heal_target(ally_id, ps.hero_instance_id) != "":
					result.append(ps.hero_instance_id)
		else:
			# Phase 2: valid heal targets for the already-chosen damage target.
			for pid in state.players:
				for card in state.cards_in_zone(pid + "_ally_row"):
					if card.instance_id == _targeting_first_target:
						continue
					var act := PendingAction.make("use_ally_power", local_player, {
						"card_id": ally_id, "target_id": _targeting_first_target,
						"heal_target_id": card.instance_id,
					})
					if StackResolver.can_submit(state, act, db):
						result.append(card.instance_id)
				var ps := state.players.get(pid) as PlayerState
				if ps and ps.hero_instance_id != "" and ps.hero_instance_id != _targeting_first_target:
					var act := PendingAction.make("use_ally_power", local_player, {
						"card_id": ally_id, "target_id": _targeting_first_target,
						"heal_target_id": ps.hero_instance_id,
					})
					if StackResolver.can_submit(state, act, db):
						result.append(ps.hero_instance_id)
		return result
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_ally_row"):
			# X rides along for a cost_x power (Staff of Dominance): it is
			# derived from the target, so a candidate has to be validated with
			# the X its own click would announce — otherwise can_submit rejects
			# every one of them and the picker comes up empty.
			var act := PendingAction.make("use_ally_power", local_player,
				{"card_id": ally_id, "target_id": card.instance_id,
					"x_value": _ally_power_x_for(ally_id, card.instance_id)})
			if StackResolver.can_submit(state, act, db):
				result.append(card.instance_id)
		var ps := state.players.get(pid) as PlayerState
		if ps and ps.hero_instance_id != "":
			var act := PendingAction.make("use_ally_power", local_player,
				{"card_id": ally_id, "target_id": ps.hero_instance_id,
					"x_value": _ally_power_x_for(ally_id, ps.hero_instance_id)})
			if StackResolver.can_submit(state, act, db):
				result.append(ps.hero_instance_id)
	return result


# Candidates for what an activated power's EFFECT targets, by target kind.
# `extra` carries any params already chosen (a two-pick power's sacrifice_id), so
# every candidate is validated by can_submit against the real, complete
# submission — the resolver stays the single authority on legality.
func _ally_power_effect_targets(ally_id: String, kind: String, extra: Dictionary) -> Array:
	var result: Array = []
	var candidates: Array = []
	if kind in ["ability_or_equipment", "ability", "equipment"]:
		# Kavai the Wanderer targets in-play ability / equipment cards of either
		# player; Lafiel / Moira / Besh'iah narrow the same picker to one kind.
		for k in (["ability", "equipment"] if kind == "ability_or_equipment" else [kind]):
			candidates.append_array(StackResolver.get_destroy_kind_candidates(state, db, k))
	else:
		for pid in state.players:
			for card in state.cards_in_zone(pid + "_ally_row"):
				candidates.append(card.instance_id)
			if kind == "hero_or_ally":
				var ps := state.players.get(pid) as PlayerState
				if ps and ps.hero_instance_id != "":
					candidates.append(ps.hero_instance_id)
	for cid: String in candidates:
		var params := {"card_id": ally_id, "target_id": cid,
			"x_value": _ally_power_x_for(ally_id, cid)}
		params.merge(extra)
		if StackResolver.can_submit(state, PendingAction.make("use_ally_power",
				local_player, params), db):
			result.append(cid)
	return result


# Whether an activated power picks its sacrifice separately from its own target
# (Gertha, Besh'iah) — the two-phase targeting flow below.
func _is_ally_sacrifice_destroy_power(ally_id: String) -> bool:
	if not db or not state:
		return false
	var ally := state.get_card(ally_id)
	if not ally:
		return false
	var def := db.get_def(ally.card_def_id) as CardDef
	if not def:
		return false
	return StackResolver.power_sacrifice_is_separate(
		StackResolver._ally_activated_power(def))


# Phase-2 cursor for a two-phase sacrifice power (Gertha/Besh'iah destroy
# something else; Mezzik/Ritual Sacrifice instead deal damage). Phase 1 is
# always the "sacrifice" cursor (picking the body to eat); this is what the
# EFFECT actually does with it, so a damage power gets its real damage icon
# and amount instead of inheriting phase 1's skull.
# Returns [dmg_type: String, amount: int].
func _ally_sacrifice_power_effect_cursor(ally_id: String, sacrifice_id: String) -> Array:
	var ally := state.get_card(ally_id) if state else null
	var def := db.get_def(ally.card_def_id) as CardDef if ally and db else null
	var ap := StackResolver._ally_activated_power(def) if def else {}
	if ap.is_empty():
		return ["destroy", 0]
	var effect := ap.get("effect", "") as String
	if effect == "deal_damage_to_target":
		var dmg_type := (ap.get("dmg_type", "") as String).to_lower()
		if dmg_type == "":
			dmg_type = "melee"
		var amount: int
		if str(ap.get("amount_raw", "")) == "sac_atk":
			# Mezzik Darkspark: X is the sacrificed ally's live ATK.
			amount = state.get_atk(sacrifice_id, db) if sacrifice_id != "" else 0
		else:
			# Ritual Sacrifice's `hero_deals_damage` rider makes the packet
			# hero-sourced, so it runs through Chromatic Cloak / Shadowform /
			# World in Flames like any other hero ability damage — preview it
			# the same way _card_dmg_amount does for hand cards.
			var from_ability := StackResolver._has_effect_flag(def, "hero_deals_damage") \
				and def.card_type == "Ability"
			amount = _preview_dmg(int(ap.get("amount", 0)), dmg_type, from_ability)
		return [dmg_type, amount]
	if effect in ["heal_target", "heal_x_from_target"]:
		return ["heal", 0]
	# destroy_ally / destroy_ability / destroy_ability_or_equipment / … —
	# Gertha, Besh'iah, and the fallback for anything future.
	return ["destroy", 0]


func _is_ally_damage_and_heal_power(ally_id: String) -> bool:
	if not db or not state:
		return false
	var ally := state.get_card(ally_id)
	if not ally:
		return false
	var def := db.get_def(ally.card_def_id) as CardDef
	if not def:
		return false
	var ap := StackResolver._ally_activated_power(def)
	return (ap.get("effect", "") as String) == "deal_damage_and_heal"


# Returns the id of any valid heal target paired with dmg_target, or "" if none.
func _any_valid_ally_heal_target(ally_id: String, dmg_target: String) -> String:
	for pid in state.players:
		for card in state.cards_in_zone(pid + "_ally_row"):
			if card.instance_id == dmg_target:
				continue
			var act := PendingAction.make("use_ally_power", local_player, {
				"card_id": ally_id, "target_id": dmg_target,
				"heal_target_id": card.instance_id,
			})
			if StackResolver.can_submit(state, act, db):
				return card.instance_id
		var ps := state.players.get(pid) as PlayerState
		if ps and ps.hero_instance_id != "" and ps.hero_instance_id != dmg_target:
			var act := PendingAction.make("use_ally_power", local_player, {
				"card_id": ally_id, "target_id": dmg_target,
				"heal_target_id": ps.hero_instance_id,
			})
			if StackResolver.can_submit(state, act, db):
				return ps.hero_instance_id
	return ""


# Called by the UI (playtest.gd) after the player confirms the X value in the dialog.
# Transitions from X-select state into ally targeting mode.
func confirm_x_value(x_value: int) -> void:
	# Ophelia Barrows: X is how many times to use the power, and the browser now
	# opens for exactly that many cards. Checked before the targeting guard —
	# this flow never entered targeting mode.
	if _gy_count_ally_id != "":
		var gy_ally := _gy_count_ally_id
		_gy_count_ally_id = ""
		start_ally_graveyard_selection(gy_ally, x_value)
		return
	if _targeting_source == "":
		return
	_targeting_x_value = x_value
	# X-cost HAND card (Aimed Shot): re-enter the normal play targeting flow —
	# the X rides on the submission via _instant_params.
	var src_card := state.get_card(_targeting_source)
	var src_zone := state.zones.get(src_card.zone_id) as Zone if src_card else null
	if src_zone and src_zone.zone_type == "hand":
		# Cold Snap: X is the number of cards the search may take, not a damage
		# amount — the graveyard browser opens with that ceiling instead of the
		# board targeting flow.
		if _ability_uses_graveyard_browser(_targeting_source):
			await start_ability_graveyard_selection(_targeting_source, x_value)
			return
		# Blood Fury: X is the number of counters the card enters play with, and
		# nothing is targeted — there is no targeting flow to re-enter, so the
		# play submits here with the X riding on it.
		var x_type := _action_type_for(_targeting_source)
		if not _play_needs_target(_targeting_source, x_type):
			var x_card := _targeting_source
			_targeting_source = ""
			var x_params := _params_for(x_card, x_type)
			x_params["x_value"] = x_value
			var x_action := PendingAction.make(x_type, local_player, x_params)
			var x_events := await _submit(x_action)
			if not x_events.is_empty():
				EventBus.emit_events(x_events)
				await _pass_own_proposal(x_action)
			refresh_highlights()
			return
		var x_dmg_type := _card_dmg_type(_targeting_source)
		# Lightning Storm divides X over several packets, so the cursor counts
		# the points still to assign (raw) rather than previewing a single
		# packet through the replacement effects.
		var x_cursor := x_value if _is_divided_damage(_targeting_source) \
			else _preview_dmg(x_value, x_dmg_type, true)
		start_targeting(_targeting_source, _action_type_for(_targeting_source),
			x_dmg_type, x_cursor)
		return
	# An IN-PLAY source with a freely chosen X is an ally/equipment power (Seva
	# Shadowdancer), not a hero flip: re-enter the ordinary ally-power targeting
	# flow, where _ally_power_x_for picks the answer back up.
	var xc_def := db.get_def(src_card.card_def_id) as CardDef if src_card and db else null
	var xc_ap := StackResolver._ally_activated_power(xc_def) if xc_def else {}
	if StackResolver.power_x_is_free(xc_ap):
		var xc_heal: bool = (xc_ap.get("effect", "") as String) == "heal_target"
		var xc_type := "heal" if xc_heal else "melee"
		start_targeting(_targeting_source, "use_ally_power", xc_type,
			x_value if xc_heal else _preview_dmg(x_value, xc_type, false))
		return
	var dmg_type := "heal" if _is_heal_x_power(_targeting_source) else "shadow"
	start_targeting(_targeting_source, "activate_power_x", dmg_type,
		_preview_dmg(x_value, dmg_type, false))


# Returns valid targets for an X-value hero power (damage or heal).
func _get_x_power_targets(hero_id: String) -> Array:
	var result: Array = []
	if not state or not db:
		return result
	if _is_heal_x_power(hero_id):
		# Heal X: all in-play heroes and allies are valid targets.
		for pid in state.players:
			var ps2 := state.players.get(pid) as PlayerState
			if ps2 and ps2.hero_instance_id != "":
				var act := PendingAction.make("activate_power", local_player,
					{"hero_id": hero_id, "target_id": ps2.hero_instance_id, "x_value": _targeting_x_value})
				if StackResolver.can_submit(state, act, db):
					result.append(ps2.hero_instance_id)
			for card in state.cards_in_zone(pid + "_ally_row"):
				var act := PendingAction.make("activate_power", local_player,
					{"hero_id": hero_id, "target_id": card.instance_id, "x_value": _targeting_x_value})
				if StackResolver.can_submit(state, act, db):
					result.append(card.instance_id)
		return result
	# Damage X: enemy allies only.
	var opp := ""
	for pid in state.players:
		if pid != local_player:
			opp = pid
	for card in state.cards_in_zone(opp + "_ally_row"):
		var act := PendingAction.make("activate_power", local_player,
			{"hero_id": hero_id, "target_id": card.instance_id, "x_value": _targeting_x_value})
		if StackResolver.can_submit(state, act, db):
			result.append(card.instance_id)
	return result


func _handle_x_power_targeting_click(instance_id: String) -> void:
	var legal := _get_x_power_targets(_targeting_source)
	if instance_id not in legal:
		return
	var action := PendingAction.make("activate_power", local_player, {
		"hero_id": _targeting_source,
		"target_id": instance_id,
		"x_value": _targeting_x_value,
	})
	var src := _targeting_source
	_targeting_source  = ""
	_targeting_x_value = 0
	targeting_cancelled.emit()
	var events := await _submit(action)
	if events.is_empty():
		# Restore targeting in case can_submit failed.
		_targeting_source = src
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(action)
	refresh_highlights()


func _hero_power_needs_x(hero_id: String) -> bool:
	if not db: return false
	var hero := state.get_card(hero_id)
	if not hero: return false
	var def := db.get_def(hero.card_def_id) as CardDef
	if not def: return false
	return StackResolver._power_effect_is(def, "deal_x_damage_to_ally") \
		or StackResolver._power_effect_is(def, "heal_x_from_target")


func _is_heal_x_power(hero_id: String) -> bool:
	if not db: return false
	var hero := state.get_card(hero_id)
	if not hero: return false
	var def := db.get_def(hero.card_def_id) as CardDef
	if not def: return false
	return StackResolver._power_effect_is(def, "heal_x_from_target")


func _is_radak_power(hero_id: String) -> bool:
	if not db: return false
	var hero := state.get_card(hero_id)
	if not hero: return false
	var def := db.get_def(hero.card_def_id) as CardDef
	if not def: return false
	return StackResolver._power_effect_is(def, "radak_pet_sacrifice")


func _handle_ally_power_targeting_click(instance_id: String) -> void:
	if _is_ally_damage_and_heal_power(_targeting_source):
		var legal := _get_ally_power_targets(_targeting_source)
		if _targeting_first_target == "":
			# Phase 1: instance_id is the damage target.
			if instance_id in legal:
				_targeting_first_target = instance_id
				targeting_started.emit(_targeting_source, "heal", 0)
				refresh_highlights()
			elif instance_id == _targeting_source:
				await cancel_targeting()
			return
		else:
			# Phase 2: instance_id is the heal target.
			if instance_id == _targeting_first_target:
				# Clicked the damage target again — go back to phase 1.
				_targeting_first_target = ""
				targeting_started.emit(_targeting_source, _targeting_dmg_type, 0)
				refresh_highlights()
				return
			if instance_id not in legal:
				return
			var action := PendingAction.make("use_ally_power", local_player, {
				"card_id": _targeting_source,
				"target_id": _targeting_first_target,
				"heal_target_id": instance_id,
			})
			_targeting_source       = ""
			_targeting_first_target = ""
			targeting_cancelled.emit()
			var events := await _submit(action)
			if events.is_empty():
				return
			EventBus.emit_events(events)
			return
	if _is_ally_sacrifice_destroy_power(_targeting_source):
		var sd_legal := _get_ally_power_targets(_targeting_source)
		if _targeting_first_target == "":
			# Phase 1: instance_id is the ally to SACRIFICE (one of our own party,
			# the source herself included). Esc cancels; a non-candidate no-ops.
			if instance_id in sd_legal:
				_targeting_first_target = instance_id
				var sd_cursor := _ally_sacrifice_power_effect_cursor(
					_targeting_source, _targeting_first_target)
				targeting_started.emit(_targeting_source, sd_cursor[0], sd_cursor[1])
				refresh_highlights()
			return
		# Phase 2: instance_id is what the EFFECT does with the sacrifice — an
		# ally either party for Gertha, an in-play ability for Besh'iah, a
		# damage target for Mezzik/Ritual Sacrifice.
		if instance_id == _targeting_first_target:
			# Clicked the sacrifice again — step back to the sacrifice pick.
			_targeting_first_target = ""
			targeting_started.emit(_targeting_source, "sacrifice", 0)
			refresh_highlights()
			return
		if instance_id not in sd_legal:
			return
		var sd_action := PendingAction.make("use_ally_power", local_player, {
			"card_id": _targeting_source,
			"sacrifice_id": _targeting_first_target,
			"target_id": instance_id,
		})
		_targeting_source       = ""
		_targeting_first_target = ""
		targeting_cancelled.emit()
		var sd_events := await _submit(sd_action)
		if sd_events.is_empty():
			return
		EventBus.emit_events(sd_events)
		return
	var legal := _get_ally_power_targets(_targeting_source)
	if instance_id not in legal:
		return
	# Soul Link: the ally is chosen, but HOW MANY points to move onto it is the
	# real decision — ask once instead of making the player click the power N
	# times. Nothing is submitted here; the dialog's answer calls
	# confirm_repeat_count (or cancel_repeat_count, which costs nothing).
	var rc_card := state.get_card(_targeting_source)
	var rc_def := db.get_def(rc_card.card_def_id) as CardDef if rc_card else null
	if rc_def and StackResolver.power_repeats_by_count(rc_def):
		_repeat_source = _targeting_source
		_repeat_target = instance_id
		# The pick is DONE — leave targeting mode now rather than at submission,
		# or the cursor, the highlights and the board's click handling all stay
		# live underneath the count dialog (and a stray right-click to clear the
		# cursor would cancel a flow the dialog is still driving).
		_targeting_source = ""
		targeting_cancelled.emit()
		refresh_highlights()
		repeat_count_requested.emit(_repeat_source, _repeat_target,
			repeat_count_max(_repeat_target))
		return
	var action := PendingAction.make("use_ally_power", local_player,
		{"card_id": _targeting_source, "target_id": instance_id,
			"x_value": _ally_power_x_for(_targeting_source, instance_id)})
	_targeting_source = ""
	_targeting_x_value = 0
	targeting_cancelled.emit()
	var events := await _submit(action)
	if events.is_empty():
		return
	EventBus.emit_events(events)


func _params_for(instance_id: String, action_type: String) -> Dictionary:
	match action_type:
		"place_resource":
			return {"card_id": instance_id, "face_up": true}
		_:
			return {"card_id": instance_id}


# --- Inert-play warning -------------------------------------------------
# Some cards carry an effect CONDITION rather than a use restriction, so they
# are legal to announce at any priority and simply resolve into nothing when
# the condition is false (Point Blank's "If your hero is defending" — 602.3
# makes that true only inside a defend window with our own hero as the settled
# defender). Refusing the announcement would be an engine-only restriction the
# card doesn't print, so instead a human gets one confirmation before spending
# the card. Returns "" when there is nothing to warn about.
func _inert_play_warning(card_id: String) -> String:
	var card := state.get_card(card_id)
	if not card:
		return ""
	var def := db.get_def(card.card_def_id) as CardDef
	if not def:
		return ""
	if not StackResolver.hero_defending_condition_ok(state, def, local_player):
		return "Warning : hero is not yet defending and no damage will be dealt."
	return ""


# Submit a play, or hold it back behind the warning popup first.
func _submit_play_or_warn(action: PendingAction) -> void:
	var card_id: String = action.params.get("card_id", "")
	var msg := _inert_play_warning(card_id)
	if msg != "":
		_inert_pending = action
		inert_play_confirm_requested.emit(card_id, msg)
		return
	await _submit_play_now(action)


func _submit_play_now(action: PendingAction) -> void:
	var events := await _submit(action)
	if events.is_empty():
		refresh_highlights()
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(action)
	refresh_highlights()


func confirm_inert_play() -> void:
	var action := _inert_pending
	_inert_pending = null
	if action:
		await _submit_play_now(action)


func cancel_inert_play() -> void:
	# Nothing was submitted, so the card is still in hand and nothing is paid.
	_inert_pending = null
	refresh_highlights()


# ── Dramla Lifebender: play ally cards from your graveyard ─────────────────────
# Allies in the local player's graveyard that can_submit accepts as a play_ally
# right now — the engine gate (StackResolver.can_play_from_graveyard plus the
# ordinary timing / cost checks) is the whole answer, so the UI can't drift.
func get_graveyard_playable_ids() -> Array:
	var out: Array = []
	if not state or not db or state.priority_player != local_player:
		return out
	for c in state.cards_in_zone(local_player + "_graveyard"):
		if not StackResolver.can_play_from_graveyard(state, c.instance_id, local_player, db):
			continue
		var act := PendingAction.make("play_ally", local_player, {"card_id": c.instance_id})
		if StackResolver.can_submit(state, act, db):
			out.append(c.instance_id)
	return out


# Called by the graveyard browser once an ally is picked. Identical to playing
# it from hand (FAQ) — same submission, same auto-pass of one's own proposal.
func play_from_graveyard(card_id: String) -> void:
	if card_id == "" or not state:
		return
	var action := PendingAction.make("play_ally", local_player, {"card_id": card_id})
	var events := await _submit(action)
	if events.is_empty():
		refresh_highlights()
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(action)
	refresh_highlights()


# ── UI timing warnings ────────────────────────────────────────────────────────
# Some plays are perfectly LEGAL at a given priority but can no longer do what
# the player wants, because the point they feed has already passed this combat.
# The engine must not refuse them (that would be an engine-only restriction the
# card doesn't print — the For the Horde! deviation), so the convenience half
# lives here: a confirm popup, and nothing else. Every warning is catalogued in
# `data/ui_timing_warnings.md`; add a case here AND a row there.
var _pending_timing_action: PendingAction = null


# Has `player`'s strike point (602.1 attacking / 602.3 defending) for the live
# combat already gone by? Nothing is committed until the proposal resolves, so
# an empty `combat_attacker` means the question doesn't arise yet.
func _strike_point_passed_for(player: String) -> bool:
	if not state or state.combat_attacker == "":
		return false
	if state.pending_strike_player == player:
		return false   # we are standing AT it
	var atk := state.get_card(state.combat_attacker)
	if atk and atk.controller == player:
		# 602.1: the attacker's point resolves before the attack window opens,
		# so by the time anyone has priority it is behind us.
		return true
	var dfn := state.get_card(state.combat_defender) if state.combat_defender != "" else null
	if dfn and dfn.controller == player:
		# 602.3: the defender's point sits after the protect point, so it is
		# still ahead while the attack window or the protect point is open.
		return not (state.combat_attack_window or state.in_protect_point)
	return false   # not a combatant — nothing to miss


# "" = no warning. `source_id` is the card whose power is about to be used.
func timing_warning_for(source_id: String) -> String:
	if not state or not db:
		return ""
	var card := state.get_card(source_id)
	if not card or card.controller != local_player:
		return ""
	var def := state.effective_def(source_id, db) as CardDef
	if not def:
		return ""
	# Gorebelly — "melee strike costs N less this turn" buys nothing in a combat
	# whose strike point has gone by.
	if "melee_strike_discount" in def.effects and _strike_point_passed_for(local_player):
		return "Strike point for this combat has passed. Use the hero power anyway?"
	return ""


# Answers to timing_warning_requested. Confirm submits the held action; cancel
# drops it, and since nothing was ever sent to the engine that costs nothing.
func confirm_timing_warning() -> void:
	var act := _pending_timing_action
	_pending_timing_action = null
	if act == null or state.priority_player != local_player:
		return
	var events := await _submit(act)
	if events.is_empty():
		return
	EventBus.emit_events(events)
	await _pass_own_proposal(act)
	refresh_highlights()


func cancel_timing_warning() -> void:
	_pending_timing_action = null
