class_name AISeat
extends RefCounted

# Turns a DecisionRequest into the MatchCommand an AI seat answers it with: the
# headless twin of playtest.gd's _handle_* AI branches (which go away once the
# scene runs on MatchSession). Choices BaseAI has a hook for go to the hook; the
# few it doesn't (uniqueness sacrifices, reveals, enters-play and trigger
# targets) are settled here. Opponents only for anything harmful, own side only
# for anything helpful (CLAUDE.md, AI conventions).
#
# The answer is always legal: a pick the request doesn't offer becomes a refusal
# where refusing is allowed, otherwise the first option.


static func answer(state: GameState, db, ai: BaseAI, r: DecisionRequest) -> MatchCommand:
	var pick: Variant = _pick(state, db, ai, r)
	if r.allows(pick):
		return r.answer(pick)
	if r.can_decline():
		return r.decline()
	if r.is_list:
		return r.answer(r.options.slice(0, r.min_picks))
	return r.answer(r.options[0]) if not r.options.is_empty() else null


static func _pick(state: GameState, db, ai: BaseAI, r: DecisionRequest) -> Variant:
	var pid := r.player_id
	var ctx := r.context
	match r.kind:
		"choose_strike": return ai.choose_strike_weapon(state, db, pid)
		"choose_ready_on_strike": return ai.choose_ready_on_strike(state, db, pid)
		"choose_stoneform_destroy": return ai.choose_stoneform_destroy(state, db, pid)
		"choose_prevention": return ai.choose_prevention(state, db, pid)
		"choose_ready_on_attack": return ai.choose_ready_on_attack(state, db, pid)
		"choose_protector": return ai.choose_protector(state, db, pid)
		"choose_weapon_break_pay": return ai.choose_weapon_break_pay(state, db, pid)
		"choose_weapon_break": return ai.choose_weapon_break(state, db, pid)
		"choose_circle_of_life":
			return ai.choose_circle_of_life(state, db, pid, str(ctx.get("card_name", "")))
		"choose_deck_search_to_top":
			return ai.choose_deck_search_to_top(state, db, pid, str(ctx.get("card_type", "")))
		"choose_recombobulation": return ai.choose_recombobulation(state, db, pid)
		"choose_whelp_bounce": return ai.choose_whelp_bounce(state, db, pid)
		"choose_vestia_return": return ai.choose_vestia_return(state, db, pid)
		"choose_feral_rage": return ai.choose_feral_rage(state, db, pid)
		"choose_quest_ready_target": return ai.choose_quest_ready_target(state, db, pid)
		"choose_weapon_ready": return ai.choose_weapon_ready(state, db, pid)
		"choose_quest_graveyard_shuffle":
			return ai.choose_quest_graveyard_shuffle(state, db, pid)
		"choose_quest_modes": return ai.choose_quest_modes(state, db, pid)
		"choose_quest_ally_grant_target":
			return ai.choose_quest_ally_grant_target(state, db, pid)
		"choose_scream_bounce": return ai.choose_scream_bounce(state, db, pid)
		"choose_shield_interrupt": return ai.choose_shield_interrupt(state, db, pid)
		"choose_plague_destroy": return ai.choose_plague_destroy(state, db, pid)
		"choose_quest_facedown": return ai.choose_quest_facedown(state, db, pid)
		"choose_discard", "choose_control_discard":
			return ai.choose_discard_card(state, db, pid)
		"choose_stay_exhausted":
			# True = ready it, despite the name (see StackResolver).
			return ai.choose_ready_card(state, db, pid, str(ctx.get("card", "")))
		"choose_hand_resource": return ai.choose_hand_resource(state, db, pid)
		"choose_hand_play": return ai.choose_hand_play(state, db, pid)
		"choose_trigger_order": return ai.choose_trigger_order(state, db, pid, r.options)
		"choose_track_placement": return ai.choose_track_placement(state, db, pid)
		"choose_upkeep":
			return ai.choose_upkeep(state, db, pid, str(ctx.get("source", "")),
					int(ctx.get("cost", 0)))
		"choose_gy_return":
			return ai.choose_gy_return(state, db, pid, str(ctx.get("card", "")),
					int(ctx.get("cost", 0)))
		"choose_forbidden_pick": return ai.choose_forbidden_pick(state, db, pid)
		"choose_death_target": return ai.choose_death_target(state, db, pid)
		"choose_form_return": return ai.choose_form_return(state, db, pid)
		"choose_reveal_pick": return _reveal_pick(state, db, r)
		"choose_pet_sacrifice": return _least_valuable_pet(state, db, r.options)
		"choose_equipment_sacrifice": return _cheapest(state, db, r.options)
		"choose_unique_sacrifice", "choose_form_sacrifice":
			# Same-named copies: any but the first. Forms: the newest is the
			# shapeshift just played, so the oldest one goes.
			return _duplicate_to_drop(r)
		"choose_enter_play_target": return _enter_play_target(state, db, ai, r)
		"choose_trigger_target": return _trigger_target(state, db, ai, r)
	return ""


# ── Uniqueness sacrifices and reveals ─────────────────────────────────────────

static func _duplicate_to_drop(r: DecisionRequest) -> String:
	if r.options.is_empty():
		return ""
	return str(r.options[0] if r.kind == "choose_form_sacrifice" else r.options[-1])


# One pet at a time: dropping it can raise the capacity again (Goldenmoon), and
# the engine re-asks when it didn't.
static func _least_valuable_pet(state: GameState, db, ids: Array) -> String:
	var worst := ""
	var worst_key := [INF, INF]
	for id: String in ids:
		var key := [float(_cost(state, db, id)), float(state.get_current_hp(id, db))]
		if key < worst_key:
			worst_key = key
			worst = id
	return worst


static func _cheapest(state: GameState, db, ids: Array) -> String:
	var worst := ""
	var worst_cost := 9999
	for id: String in ids:
		if _cost(state, db, id) < worst_cost:
			worst_cost = _cost(state, db, id)
			worst = id
	return worst


# The best card for our own deck; the worst one when choosing for an opponent.
static func _reveal_pick(state: GameState, db, r: DecisionRequest) -> String:
	if r.options.is_empty():
		return ""
	var ids: Array[String] = []
	ids.assign(r.options)
	var ranked := BaseAI.sort_valuable_cards(state, db, ids)
	return ranked[0] if str(r.context.get("for_player", "")) == r.player_id else ranked[-1]


# ── Targets ───────────────────────────────────────────────────────────────────

static func _enter_play_target(state: GameState, db, ai: BaseAI,
		r: DecisionRequest) -> String:
	var effect := str(r.context.get("effect", ""))
	var enemies := _controlled(state, r.options, r.player_id, false)
	match effect.get_slice(":", 0):
		"graveyard_to_hand_ally":
			return ai.choose_enter_play_graveyard(state, db, r.player_id)
		"heal_target":
			return _most_damaged(state, _controlled(state, r.options, r.player_id, true))
		"ready_ally_cost_max":
			return _best_to_ready(state, db, _controlled(state, r.options, r.player_id, true))
		"exhaust_ally":
			# Bhenn, flashed in to stop an attack still on the chain (601.3).
			for a: PendingAction in state.pending_actions:
				var attacker := str(a.params.get("attacker_id", ""))
				if a.action_type == "propose_combat" and attacker in enemies:
					return attacker
			return _dearest(state, db, enemies.filter(
					func(id: String) -> bool: return not state.get_card(id).is_exhausted))
		"deal_damage_to_target", "deal_damage_to_hero":
			var kill := _kill(state, db, ai, r, enemies)
			if kill != "" or enemies.is_empty():
				return kill
			return enemies[state.ai_rng.randi_range(0, enemies.size() - 1)]
	# Destroy, steal, bounce: the most expensive thing the opponents have there.
	return _dearest(state, db, enemies)


static func _trigger_target(state: GameState, db, ai: BaseAI,
		r: DecisionRequest) -> String:
	match str(r.context.get("key", "")):
		"on_attack_exhaust_target", "on_attack_exhaust_armor":
			return ai.choose_attack_exhaust(state, db, r.player_id)
		"on_play_ability_heal":
			return _most_damaged(state, _controlled(state, r.options, r.player_id, true))
	var enemies := _controlled(state, r.options, r.player_id, false)
	var kill := _kill(state, db, ai, r, enemies)
	if kill != "" or enemies.is_empty():
		return kill
	return enemies[0]   # an opposing hero


static func _kill(state: GameState, db, ai: BaseAI, r: DecisionRequest,
		enemies: Array[String]) -> String:
	var pool: Array[String] = []
	for id in BaseAI.find_lethal(state, db, r.player_id, int(r.context.get("amount", 0))):
		if id in enemies:
			pool.append(id)
	if pool.is_empty():
		return ""
	return ai.rank_lethal_targets(state, db, pool)[0]


# The ids `pid` controls (mine) or doesn't (not mine), heroes first.
static func _controlled(state: GameState, ids: Array, pid: String,
		mine: bool) -> Array[String]:
	var heroes: Array[String] = []
	var others: Array[String] = []
	for id: String in ids:
		var card := state.get_card(id)
		if card and (card.controller == pid) == mine:
			(heroes if card.zone_id.ends_with("_hero_row") else others).append(id)
	heroes.append_array(others)
	return heroes


static func _dearest(state: GameState, db, ids: Array[String]) -> String:
	var best := ""
	var best_cost := -1
	for id in ids:
		if _cost(state, db, id) > best_cost:
			best_cost = _cost(state, db, id)
			best = id
	return best


# Strictly more damaged wins, so the hero (listed first) keeps a tie.
static func _most_damaged(state: GameState, ids: Array[String]) -> String:
	var best := ""
	var best_dmg := -1
	for id in ids:
		if state.get_card(id).damage_taken > best_dmg:
			best_dmg = state.get_card(id).damage_taken
			best = id
	return best


static func _best_to_ready(state: GameState, db, ids: Array[String]) -> String:
	var best := ""
	var best_atk := 0
	for id in ids:
		if state.get_card(id).is_exhausted and state.get_atk(id, db) > best_atk:
			best_atk = state.get_atk(id, db)
			best = id
	return best


static func _cost(state: GameState, db, id: String) -> int:
	var card := state.get_card(id)
	var def: CardDef = db.get_def(card.card_def_id) if card else null
	return def.cost if def else 0
