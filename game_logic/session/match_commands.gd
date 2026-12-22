class_name MatchCommands
extends RefCounted

# The one door through which a player's ANSWER to a pending decision enters the
# engine (network plan A4). A decision is anything the engine is waiting on
# outside the chain: a strike weapon, an armor prevention, a discard pick, a
# trigger order… Each one used to be a separate StackResolver.choose_* /
# decline_* call made straight from the UI; now the UI builds a MatchCommand
# and hands it here.
#
# apply() checks two things before touching the state:
#   1. the command names a known decision and carries the right kind of value;
#   2. the decision is actually open AND owed by cmd.player_id.
# Locally (2) always holds because decide() fills the owner in. Over the
# network the host fills player_id from the connection's seat, so a client can
# never answer a decision that belongs to someone else.
#
# Rules functions stay pure: apply() returns the events, the caller emits.

# kind → [expected value type, who owes it]. The owner is a GameState field
# name, or an @-rule resolved by owner_of().
#
# ORDER MATTERS when several are open at once: DecisionRequests asks the first
# one. The enters-play target sits near the end because can_submit refuses it
# while an earlier row is owed; a discard may wait for it.
const DECISIONS := {
	"choose_strike": [TYPE_STRING, &"pending_strike_player"],
	"choose_ready_on_strike": [TYPE_BOOL, &"pending_strike_ready_player"],
	"choose_stoneform_destroy": [TYPE_ARRAY, &"pending_stoneform_player"],
	"choose_prevention": [TYPE_STRING, &"pending_prevention_player"],
	"choose_ready_on_attack": [TYPE_BOOL, &"pending_ready_player"],
	"choose_protector": [TYPE_STRING, &"@defender"],
	"choose_weapon_break_pay": [TYPE_BOOL, &"pending_weapon_break_payer"],
	"choose_weapon_break": [TYPE_STRING, &"@weapon_break_pick"],
	"choose_circle_of_life": [TYPE_STRING, &"pending_circle_player"],
	"choose_deck_search_to_top": [TYPE_STRING, &"pending_deck_search_player"],
	"choose_recombobulation": [TYPE_STRING, &"pending_recomb_player"],
	"choose_whelp_bounce": [TYPE_BOOL, &"pending_whelp_bounce_player"],
	"choose_vestia_return": [TYPE_STRING, &"pending_vestia_return_player"],
	"choose_feral_rage": [TYPE_BOOL, &"pending_feral_rage_player"],
	"choose_reveal_pick": [TYPE_STRING, &"pending_reveal_pick_chooser"],
	"choose_quest_ready_target": [TYPE_STRING, &"pending_quest_ready_player"],
	"choose_weapon_ready": [TYPE_STRING, &"pending_weapon_ready_player"],
	"choose_quest_graveyard_shuffle": [TYPE_ARRAY, &"pending_quest_shuffle_player"],
	"choose_quest_modes": [TYPE_ARRAY, &"pending_quest_choice_player"],
	"choose_quest_ally_grant_target": [TYPE_STRING, &"pending_quest_ally_grant_player"],
	"choose_scream_bounce": [TYPE_STRING, &"pending_scream_player"],
	"choose_shield_interrupt": [TYPE_STRING, &"pending_shield_interrupt_player"],
	"choose_plague_destroy": [TYPE_STRING, &"pending_plague_destroy_player"],
	"choose_quest_facedown": [TYPE_STRING, &"pending_quest_facedown_player"],
	"choose_control_discard": [TYPE_STRING, &"pending_control_discard_player"],
	"decline_control_discard": [TYPE_NIL, &"pending_control_discard_player"],
	"choose_stay_exhausted": [TYPE_BOOL, &"pending_ready_choice_player"],
	"choose_hand_resource": [TYPE_STRING, &"pending_resource_place_player"],
	"choose_hand_play": [TYPE_STRING, &"pending_hand_play_player"],
	"decline_hand_resource": [TYPE_NIL, &"pending_resource_place_player"],
	"choose_pet_sacrifice": [TYPE_STRING, &"pending_pet_sacrifice_player"],
	"decline_enter_play_effect": [TYPE_NIL, &"@enter_play"],
	"choose_trigger_order": [TYPE_STRING, &"pending_trigger_order_player"],
	"choose_trigger_target": [TYPE_STRING, &"pending_trigger_target_player"],
	"choose_track_placement": [TYPE_BOOL, &"pending_track_look_player"],
	"choose_upkeep": [TYPE_BOOL, &"pending_upkeep_player"],
	"choose_gy_return": [TYPE_BOOL, &"pending_gy_return_player"],
	"choose_forbidden_pick": [TYPE_STRING, &"pending_fk_pick_player"],
	"decline_trigger_target": [TYPE_NIL, &"pending_trigger_target_player"],
	"choose_death_target": [TYPE_STRING, &"pending_death_target_player"],
	"choose_equipment_sacrifice": [TYPE_STRING, &"pending_equip_sacrifice_player"],
	"choose_unique_sacrifice": [TYPE_STRING, &"pending_unique_sacrifice_player"],
	"choose_form_sacrifice": [TYPE_STRING, &"pending_form_sacrifice_player"],
	"choose_form_return": [TYPE_BOOL, &"pending_form_return_player"],
	"choose_enter_play_target": [TYPE_STRING, &"@enter_play"],
	"choose_discard": [TYPE_STRING, &"@discard"],
}


# Who owes the decision `kind` right now ("" when it is not open).
static func owner_of(state: GameState, kind: String) -> String:
	var spec: Array = DECISIONS.get(kind, [])
	if spec.is_empty():
		return ""
	match String(spec[1]):
		"@defender":
			if not state.in_protect_point:
				return ""
			var defender := state.get_card(state.combat_defender)
			return defender.controller if defender else ""
		"@enter_play":
			return StackResolver.pending_enter_play_controller(state)
		"@weapon_break_pick":
			# The chooser is named as soon as the VICTIM is asked to pay; the
			# pick itself only opens once that payment is refused.
			return state.pending_weapon_break_chooser \
					if state.pending_weapon_break_payer == "" else ""
		"@discard":
			return state.pending_discard_player if state.pending_discard_count > 0 else ""
		var field:
			return str(state.get(field))


# Why `cmd` cannot be applied, or "" when it can.
static func validate(state: GameState, cmd: MatchCommand) -> String:
	var spec: Array = DECISIONS.get(cmd.kind, [])
	if spec.is_empty():
		return "unknown decision '%s'" % cmd.kind
	var want: int = spec[0]
	var got := typeof(cmd.value)
	if got == TYPE_STRING_NAME:
		got = TYPE_STRING
	if want != TYPE_NIL and got != want:
		return "'%s' expects a %s value" % [cmd.kind, type_string(want)]
	var owner := owner_of(state, cmd.kind)
	if owner == "":
		return "'%s' is not open" % cmd.kind
	if owner != cmd.player_id:
		return "'%s' is owed by %s, not %s" % [cmd.kind, owner, cmd.player_id]
	return ""


# Apply a player's answer. An invalid command changes nothing and returns [].
static func apply(state: GameState, cmd: MatchCommand, db = null) -> Array[GameEvent]:
	if validate(state, cmd) != "":
		return []
	match cmd.kind:
		"choose_enter_play_target":
			# The one answer that goes on the chain (410): it is a PendingAction,
			# and can_submit owns its legality.
			var act := PendingAction.make(cmd.kind, cmd.player_id, {
				"source_card_id": state.pending_enter_play_effect.get("card_id", ""),
				"target_id": str(cmd.value),
			})
			return StackResolver.submit_action(state, act, db) \
					if StackResolver.can_submit(state, act, db) else ([] as Array[GameEvent])
		"choose_strike":
			return StackResolver.choose_strike(state, str(cmd.value), db)
		"choose_ready_on_strike":
			return StackResolver.choose_ready_on_strike(state, bool(cmd.value), db)
		"choose_stoneform_destroy":
			return StackResolver.choose_stoneform_destroy(state, cmd.value as Array, db)
		"choose_prevention":
			return StackResolver.choose_prevention(state, str(cmd.value), db)
		"choose_ready_on_attack":
			return StackResolver.choose_ready_on_attack(state, bool(cmd.value), db)
		"choose_protector":
			return StackResolver.choose_protector(state, str(cmd.value), db)
		"choose_weapon_break_pay":
			return StackResolver.choose_weapon_break_pay(state, bool(cmd.value), db)
		"choose_weapon_break":
			return StackResolver.choose_weapon_break(state, str(cmd.value), db)
		"choose_circle_of_life":
			return StackResolver.choose_circle_of_life(state, str(cmd.value), db)
		"choose_deck_search_to_top":
			return StackResolver.choose_deck_search_to_top(state, str(cmd.value), db)
		"choose_recombobulation":
			return StackResolver.choose_recombobulation(state, str(cmd.value), db)
		"choose_whelp_bounce":
			return StackResolver.choose_whelp_bounce(state, bool(cmd.value), db)
		"choose_vestia_return":
			return StackResolver.choose_vestia_return(state, str(cmd.value), db)
		"choose_feral_rage":
			return StackResolver.choose_feral_rage(state, bool(cmd.value), db)
		"choose_reveal_pick":
			return StackResolver.choose_reveal_pick(state, str(cmd.value), db)
		"choose_quest_ready_target":
			return StackResolver.choose_quest_ready_target(state, str(cmd.value), db)
		"choose_weapon_ready":
			return StackResolver.choose_weapon_ready(state, str(cmd.value), db)
		"choose_quest_graveyard_shuffle":
			return StackResolver.choose_quest_graveyard_shuffle(state, cmd.value as Array, db)
		"choose_quest_modes":
			return StackResolver.choose_quest_modes(state, cmd.value as Array, db)
		"choose_quest_ally_grant_target":
			return StackResolver.choose_quest_ally_grant_target(state, str(cmd.value), db)
		"choose_scream_bounce":
			return StackResolver.choose_scream_bounce(state, str(cmd.value), db)
		"choose_shield_interrupt":
			return StackResolver.choose_shield_interrupt(state, str(cmd.value), db)
		"choose_plague_destroy":
			return StackResolver.choose_plague_destroy(state, str(cmd.value), db)
		"choose_quest_facedown":
			return StackResolver.choose_quest_facedown(state, str(cmd.value), db)
		"choose_discard":
			return StackResolver.choose_discard(state, str(cmd.value), db)
		"choose_control_discard":
			return StackResolver.choose_control_discard(state, str(cmd.value), db)
		"decline_control_discard":
			return StackResolver.decline_control_discard(state, db)
		"choose_stay_exhausted":
			return StackResolver.choose_stay_exhausted(state, bool(cmd.value), db)
		"choose_hand_resource":
			return StackResolver.choose_hand_resource(state, str(cmd.value), db)
		"choose_hand_play":
			return StackResolver.choose_hand_play(state, str(cmd.value), db)
		"decline_hand_resource":
			return StackResolver.decline_hand_resource(state, db)
		"choose_pet_sacrifice":
			return StackResolver.choose_pet_sacrifice(state, str(cmd.value), db)
		"decline_enter_play_effect":
			return StackResolver.decline_enter_play_effect(state)
		"choose_trigger_order":
			return StackResolver.choose_trigger_order(state, str(cmd.value), db)
		"choose_trigger_target":
			return StackResolver.choose_trigger_target(state, str(cmd.value), db)
		"choose_track_placement":
			return StackResolver.choose_track_placement(state, bool(cmd.value), db)
		"choose_upkeep":
			return StackResolver.choose_upkeep(state, bool(cmd.value), db)
		"choose_gy_return":
			return StackResolver.choose_gy_return(state, bool(cmd.value), db)
		"choose_forbidden_pick":
			return StackResolver.choose_forbidden_pick(state, str(cmd.value), db)
		"decline_trigger_target":
			return StackResolver.decline_trigger_target(state, db)
		"choose_death_target":
			return StackResolver.choose_death_target(state, str(cmd.value), db)
		"choose_equipment_sacrifice":
			return StackResolver.choose_equipment_sacrifice(state, str(cmd.value), db)
		"choose_unique_sacrifice":
			return StackResolver.choose_unique_sacrifice(state, str(cmd.value), db)
		"choose_form_sacrifice":
			return StackResolver.choose_form_sacrifice(state, str(cmd.value), db)
		"choose_form_return":
			return StackResolver.choose_form_return(state, bool(cmd.value), db)
	return []


# Local shortcut: answer `kind` on behalf of whoever owes it. Used by the
# playtest scene and the input router, which only ever offer a decision to its
# owner. A networked client never calls this — it sends make() with its seat.
static func decide(state: GameState, kind: String, value: Variant = null,
		db = null) -> Array[GameEvent]:
	return apply(state, MatchCommand.make(kind, owner_of(state, kind), value), db)
