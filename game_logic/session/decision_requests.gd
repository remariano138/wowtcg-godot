class_name DecisionRequests
extends RefCounted

# The single answer to "is the engine waiting on somebody, on whom, and for
# what?" (network plan A5). Everything that used to keep its own list of
# pending_* fields — the engine's priority gate, the playtest loop — asks here.
#
#   is_blocked(state)   cheap: nobody may act until something is answered.
#   open_kind(state)    the decision open right now, "" when none.
#   current(state, db)  the full DecisionRequest, legal options included.
#
# Adding a decision: one row in MatchCommands.DECISIONS, its field in
# owes_answer(), its options in
# _options(), and a CONTEXT row if the question needs a source or a cost.

# Answered through a separate decline_* command.
const DECLINE_KINDS := {
	"choose_control_discard": "decline_control_discard",
	"choose_hand_resource": "decline_hand_resource",
	"choose_enter_play_target": "decline_enter_play_effect",
	"choose_trigger_target": "decline_trigger_target",
}

# Declined by answering "" to the same command.
const EMPTY_DECLINES := [
	"choose_strike", "choose_prevention", "choose_protector",
	"choose_circle_of_life", "choose_deck_search_to_top",
	"choose_recombobulation", "choose_vestia_return", "choose_shield_interrupt",
]

# kind → {context key: GameState field}.
const CONTEXT := {
	"choose_strike": {"side": &"pending_strike_side"},
	"choose_ready_on_strike": {"source": &"pending_strike_ready_weapon_id",
		"cost": &"pending_strike_ready_cost"},
	"choose_stoneform_destroy": {"source": &"pending_stoneform_source"},
	"choose_prevention": {"source": &"pending_prevention_source",
		"target": &"pending_prevention_target", "amount": &"pending_prevention_amount"},
	"choose_ready_on_attack": {"source": &"pending_ready_card_id",
		"cost": &"pending_ready_cost"},
	"choose_protector": {"attacker": &"combat_attacker", "defender": &"combat_defender"},
	"choose_weapon_break_pay": {"cost": &"pending_weapon_break_cost"},
	"choose_circle_of_life": {"card_name": &"pending_circle_name"},
	"choose_deck_search_to_top": {"card_type": &"pending_deck_search_type"},
	"choose_whelp_bounce": {"target": &"pending_whelp_bounce_ally_id",
		"cost": &"pending_whelp_bounce_cost"},
	"choose_vestia_return": {"source": &"pending_vestia_return_source"},
	"choose_feral_rage": {"cost": &"pending_feral_rage_cost"},
	"choose_reveal_pick": {"revealed": &"pending_reveal_pick_all",
		"for_player": &"pending_reveal_pick_player"},
	"choose_quest_ready_target": {"source": &"pending_quest_ready_source"},
	"choose_weapon_ready": {"source": &"pending_weapon_ready_source"},
	"choose_quest_graveyard_shuffle": {"source": &"pending_quest_shuffle_source"},
	"choose_quest_modes": {"source": &"pending_quest_choice_quest"},
	"choose_quest_ally_grant_target": {"source": &"pending_quest_ally_grant_source",
		"grant": &"pending_quest_ally_grant_kind"},
	"choose_scream_bounce": {"source": &"pending_scream_source",
		"remaining": &"pending_scream_remaining"},
	"choose_shield_interrupt": {"source": &"pending_shield_interrupt_source"},
	"choose_plague_destroy": {"source": &"pending_plague_destroy_source"},
	"choose_discard": {"remaining": &"pending_discard_count"},
	"choose_hand_resource": {"source": &"pending_resource_place_source"},
	"choose_hand_play": {"source": &"pending_hand_play_source"},
	"choose_track_placement": {"card": &"pending_track_look_card_id",
		"dest": &"pending_track_look_dest"},
	"choose_upkeep": {"source": &"pending_upkeep_card_id",
		"cost": &"pending_upkeep_cost", "cost_kind": &"pending_upkeep_kind",
		"consequence": &"pending_upkeep_consequence", "target": &"pending_upkeep_target_id"},
	"choose_gy_return": {"card": &"pending_gy_return_card_id",
		"cost": &"pending_gy_return_cost"},
	"choose_form_return": {"card": &"pending_form_return_card_id",
		"cost": &"pending_form_return_cost"},
}


# The decision open right now, "" when none. Several can be open at once (a
# discard owed during a protect point); this names the first in table order and
# the next one surfaces once it is answered.
static func open_kind(state: GameState) -> String:
	if not is_blocked(state):
		return ""
	for kind: String in MatchCommands.DECISIONS:
		# A decline_* shares its decision with the choose_* it refuses.
		if not kind.begins_with("decline_") and MatchCommands.owner_of(state, kind) != "":
			return kind
	return ""


# True while the game waits on an answer: no action until it is given.
static func is_blocked(state: GameState) -> bool:
	return owes_answer(state) or owes_uniqueness(state)


# The two halves of is_blocked, spelled out field by field instead of walking
# the table: can_submit asks this for every play the AI considers, and the walk
# is far slower. test_decision_requests checks they agree with DECISIONS.
#
# A uniqueness sacrifice (414) is apart because the engine's pass gate has never
# refused a pass over one; the scene and the session stop on it themselves.
static func owes_uniqueness(state: GameState) -> bool:
	return state.pending_pet_sacrifice_player != "" \
			or state.pending_equip_sacrifice_player != "" \
			or state.pending_unique_sacrifice_player != "" \
			or state.pending_form_sacrifice_player != ""


static func owes_answer(state: GameState) -> bool:
	# A New Plague's queue can be PAUSED between two players (no decider named
	# yet) while a death trigger it caused is being settled: still blocked.
	return state.in_protect_point \
			or state.pending_discard_count > 0 \
			or not state.pending_enter_play_effect.is_empty() \
			or state.pending_plague_destroy_source != "" \
			or state.pending_strike_player != "" \
			or state.pending_strike_ready_player != "" \
			or state.pending_stoneform_player != "" \
			or state.pending_prevention_player != "" \
			or state.pending_ready_player != "" \
			or state.pending_weapon_break_payer != "" \
			or state.pending_weapon_break_chooser != "" \
			or state.pending_circle_player != "" \
			or state.pending_deck_search_player != "" \
			or state.pending_recomb_player != "" \
			or state.pending_whelp_bounce_player != "" \
			or state.pending_vestia_return_player != "" \
			or state.pending_feral_rage_player != "" \
			or state.pending_reveal_pick_chooser != "" \
			or state.pending_quest_ready_player != "" \
			or state.pending_weapon_ready_player != "" \
			or state.pending_quest_shuffle_player != "" \
			or state.pending_quest_choice_player != "" \
			or state.pending_quest_ally_grant_player != "" \
			or state.pending_scream_player != "" \
			or state.pending_shield_interrupt_player != "" \
			or state.pending_plague_destroy_player != "" \
			or state.pending_quest_facedown_player != "" \
			or state.pending_control_discard_player != "" \
			or state.pending_ready_choice_player != "" \
			or state.pending_resource_place_player != "" \
			or state.pending_hand_play_player != "" \
			or state.pending_trigger_order_player != "" \
			or state.pending_trigger_target_player != "" \
			or state.pending_track_look_player != "" \
			or state.pending_upkeep_player != "" \
			or state.pending_gy_return_player != "" \
			or state.pending_fk_pick_player != "" \
			or state.pending_death_target_player != "" \
			or state.pending_form_return_player != ""


# The open decision with its legal options, or null when nobody owes one. A pure
# read: the caller runs StackResolver.revalidate_death_trigger first, or a death
# trigger whose last legal target has just left play is asked with no options.
static func current(state: GameState, db) -> DecisionRequest:
	var kind := open_kind(state)
	return _build(state, kind, db) if kind != "" else null


# The open question `kind` answers (a choose_*, or the decline_* that refuses
# it), null when it is not open. Several can be open at once.
static func answered_by(state: GameState, kind: String, db) -> DecisionRequest:
	var question: Variant = DECLINE_KINDS.find_key(kind)
	var asked: String = question if question != null else kind
	return _build(state, asked, db) if MatchCommands.owner_of(state, asked) != "" else null


static func _build(state: GameState, kind: String, db) -> DecisionRequest:
	var r := DecisionRequest.new()
	r.kind = kind
	r.player_id = MatchCommands.owner_of(state, kind)
	r.options = _options(state, kind, r.player_id, db)
	r.decline_kind = _decline_kind(state, r)
	if MatchCommands.DECISIONS[kind][0] == TYPE_ARRAY:
		r.is_list = true
		if kind == "choose_quest_modes":
			r.max_picks = 2 if state.pending_quest_choice_can_both else 1
		else:
			r.min_picks = 0   # "any number"
			r.max_picks = r.options.size()
	r.context = _context(state, kind)
	return r


static func _decline_kind(state: GameState, r: DecisionRequest) -> String:
	match r.kind:
		"choose_enter_play_target":
			if not state.pending_enter_play_effect.get("optional", false):
				return ""
		"choose_trigger_target":
			if not state.pending_trigger_optional or state.pending_trigger_kind != "combat":
				return ""
		"choose_reveal_pick":
			# Nothing selectable was revealed: only the acknowledgement is legal.
			return r.kind if r.options.is_empty() else ""
	if r.kind in EMPTY_DECLINES:
		return r.kind
	return DECLINE_KINDS.get(r.kind, "")


static func _context(state: GameState, kind: String) -> Dictionary:
	match kind:
		"choose_enter_play_target":
			return state.pending_enter_play_effect.duplicate(true)
		"choose_trigger_target":
			var t := StackResolver.get_active_trigger(state)
			var args: Array = t.get("args", [])
			return {"source": t.get("card_id", ""), "key": t.get("key", ""),
				"amount": int(args[0]) if args.size() > 0 else 0,
				"dmg_type": str(args[1]) if args.size() > 1 else ""}
		"choose_stay_exhausted":
			return {"card": state.pending_ready_choice_ids[0]} \
					if not state.pending_ready_choice_ids.is_empty() else {}
		"choose_control_discard":
			return {"source": state.pending_control_discard_ids[0]} \
					if not state.pending_control_discard_ids.is_empty() else {}
		"choose_death_target":
			return {"source": state.pending_death_triggers[0].get("card_id", "")} \
					if not state.pending_death_triggers.is_empty() else {}
	var out := {}
	var fields: Dictionary = CONTEXT.get(kind, {})
	for key: String in fields:
		var v: Variant = state.get(fields[key])
		out[key] = v.duplicate() if v is Array else v
	return out


# Every legal answer, read from the same pools choose_* validates against.
static func _options(state: GameState, kind: String, pid: String, db) -> Array:
	if MatchCommands.DECISIONS[kind][0] == TYPE_BOOL:
		return [true, false]
	var out: Array = []
	match kind:
		"choose_enter_play_target":
			for cid: String in state.cards:
				if StackResolver.can_submit(state, _enter_play_action(state, pid, cid), db):
					out.append(cid)
		"choose_strike":
			out.assign(state.pending_strike_weapon_ids)
		"choose_stoneform_destroy":
			out.assign(StackResolver.get_stoneform_destroy_candidates(state, pid, db))
		"choose_prevention":
			out.assign(StackResolver.get_ready_def_armor(state, pid, db))
		"choose_protector":
			out.assign(StackResolver.get_legal_protectors(
					state, state.combat_attacker, state.combat_defender, db))
		"choose_weapon_break":
			out.assign(state.pending_weapon_break_ids)
		"choose_circle_of_life":
			out.assign(StackResolver.get_circle_candidates(
					state, pid, state.pending_circle_name, db))
		"choose_deck_search_to_top":
			out.assign(StackResolver.get_deck_search_to_top_candidates(
					state, pid, state.pending_deck_search_type, db))
		"choose_recombobulation":
			out.assign(StackResolver.get_recomb_candidates(state, pid, db))
		"choose_vestia_return":
			out.assign(StackResolver.get_vestia_return_candidates(state, db, pid))
		"choose_reveal_pick":
			out.assign(state.pending_reveal_pick_ids)
		"choose_quest_ready_target":
			out.assign(StackResolver.get_active_quest_ready_candidates(state, db))
		"choose_weapon_ready":
			out.assign(StackResolver.get_weapon_ready_candidates(
					state, pid, db, state.pending_weapon_ready_melee_only))
		"choose_quest_graveyard_shuffle":
			out.assign(StackResolver.get_quest_shuffle_candidates(state, pid))
		"choose_quest_modes":
			for entry: Dictionary in state.pending_quest_choice_modes:
				if entry.get("available", false):
					out.append(entry.get("mode", ""))
		"choose_quest_ally_grant_target":
			out.assign(StackResolver.get_quest_ally_grant_targets(state, db))
		"choose_scream_bounce", "choose_plague_destroy":
			out.assign(_zone_ids(state, pid + "_ally_row"))
		"choose_shield_interrupt":
			out.assign(state.pending_shield_interrupt_ids)
		"choose_quest_facedown":
			out.assign(state.pending_quest_facedown_ids)
		"choose_discard", "choose_control_discard", "choose_hand_resource":
			out.assign(_zone_ids(state, pid + "_hand"))
		"choose_hand_play":
			out.assign(StackResolver.get_hand_play_candidates(state, pid, db))
		"choose_pet_sacrifice":
			out.assign(state.pending_pet_sacrifice_ids)
		"choose_equipment_sacrifice":
			out.assign(state.pending_equip_sacrifice_ids)
		"choose_unique_sacrifice":
			out.assign(state.pending_unique_sacrifice_ids)
		"choose_form_sacrifice":
			out.assign(state.pending_form_sacrifice_ids)
		"choose_trigger_order":
			out.assign(state.pending_trigger_order_ids)
		"choose_trigger_target":
			out.assign(StackResolver.get_active_trigger_targets(state, db))
		"choose_forbidden_pick":
			out.assign(StackResolver.get_forbidden_pick_candidates(state, db))
		"choose_death_target":
			out.assign(StackResolver.get_active_death_target_targets(state, db))
	return out


static func _zone_ids(state: GameState, zone_id: String) -> Array:
	var zone := state.zones.get(zone_id) as Zone
	return zone.card_ids if zone else []


static func _enter_play_action(state: GameState, pid: String,
		target_id: String) -> PendingAction:
	return PendingAction.make("choose_enter_play_target", pid, {
		"source_card_id": state.pending_enter_play_effect.get("card_id", ""),
		"target_id": target_id,
	})
