class_name RobotPlayer
extends Node

# Plays the seat(s) of a playtest scene the way a person does: the panel, popup
# and browser buttons, card clicks, the pass key. It reads nothing its screen
# isn't told, so it plays on either side of an online game too.
#
#   if not robot.acting and not scene._client.busy: robot.act(scene)   every frame

var dice := RandomNumberGenerator.new()
var acting := false   # a gesture is waiting for the host's answer
var seen := {}        # decision kinds answered through the UI

const STALL_MSEC := 15000   # without a single move
const QUIET_TURNS := 30     # without any damage: nobody here stalls on purpose

var _brain := GenericAI.new()
var _last_moves := -1
var _moved_at := 0
var _last_damage := 0   # turn
var _turn := 0


func _ready() -> void:
	EventBus.game_event.connect(func(e: GameEvent) -> void:
		if e.event_type == "damage_dealt":
			_last_damage = _turn
		elif e.event_type == "deck_search_started":
			seen["deck searches"] = int(seen.get("deck searches", 0)) + 1)


# Forget the game before.
func start_watching() -> void:
	_last_moves = -1
	_last_damage = 0


# Why this game looks stuck, "" while it goes on, however long it takes. Ask
# every frame.
func stuck(pt: Node) -> String:
	_turn = pt._state.turn_number
	if _moves(pt) != _last_moves:
		_last_moves = _moves(pt)
		_moved_at = Time.get_ticks_msec()
	if Time.get_ticks_msec() - _moved_at > STALL_MSEC:
		return "no move for %d s" % (STALL_MSEC / 1000.0)
	if _turn - _last_damage > QUIET_TURNS:
		return "no damage since turn %d" % _last_damage
	return ""


func _moves(pt: Node) -> int:
	return pt._client._look["moves"]


# A real key press, through the viewport like the player's.
func _press(keycode: Key, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.ctrl_pressed = ctrl
	event.pressed = true
	get_viewport().push_input(event)


func act(pt: Node) -> void:
	acting = true
	await _act(pt)
	acting = false


# One gesture, if there is one to make.
func _act(pt: Node) -> void:
	if pt._handoff_pending:
		_press(KEY_SPACE)
		return
	if pt._mulligan_panel.visible:
		var redraw: bool = pt._mulligan_btn.visible and dice.randf() < 0.5
		(pt._mulligan_btn if redraw else pt._mulligan_ready_btn).pressed.emit()
		return
	if pt._client.phase != "playing" or pt._draining:
		return
	var r: DecisionRequest = pt._client.request()
	if DecisionRequests.open_kind(pt._state) != "":
		if r and pt._type_of(r.player_id) == "human" and await _answer(pt, r):
			seen[r.kind] = int(seen.get(r.kind, 0)) + 1
		return
	if pt._gy_dialog.visible and pt._gy_search_mode:
		_pick_cards(pt)
		return
	match pt._key_owner():
		"board":
			pass
		"popup":
			var buttons: Array = pt._modal_nodes[0].find_children("*", "Button", true, false)
			buttons[dice.randi() % buttons.size()].pressed.emit()
			return
		_:
			_press(KEY_ENTER if dice.randf() < 0.5 else KEY_ESCAPE)
			return
	var pid: String = pt._state.priority_player
	if pt._type_of(pid) != "human" or pt._router.local_player != pid:
		return
	for id: String in pt._state.zones[pid + "_hand"].card_ids + pt._state.zones[pid + "_resource_row"].card_ids:
		var def: CardDef = pt._db.get_def(pt._state.get_card(id).card_def_id)
		if StackResolver.get_graveyard_search_requirement(def).get("source", "") == "deck" \
				and (StackResolver.can_play_ability_no_target_check(pt._state, id, pid, pt._db)
				or StackResolver.can_use_quest_no_target_check(pt._state, id, pid, pt._db)):
			await pt._router.handle_card_click(id)
			return
	if dice.randf() < 0.3 and await _click_a_card(pt, pid):
		return
	var action := _brain.decide_action(pt._state, pt._db, pid)
	if action:
		var events: Array[GameEvent] = await pt._router._submit(action)
		if not events.is_empty():
			EventBus.emit_events(events)
			await pt._router._pass_own_proposal(action)
			pt._router.refresh_highlights()
			return
	if pt._in_ambush_mode:
		pt._on_skip_pressed()
	else:
		# The key on the button must be the one that works.
		var ctrl: bool = pt._pass_state().key == "Ctrl+Space"
		if not ctrl and pt._pass_state().key != "Space":
			return   # nothing to pass: a stall, unless an attack comes next
		_press(KEY_SPACE, ctrl)


# Answer an open decision with whatever is on screen for it. False: nothing is.
func _answer(pt: Node, r: DecisionRequest) -> bool:
	if pt._in_protect_mode:
		var picks: Array = pt._protect_protectors + [""]
		pt._resolve_protection(picks[dice.randi() % picks.size()])
		return true
	var buttons: Array = []
	for list: Array in pt.CHOICE_MODES.values().map(func(m: Array) -> Array: return pt.get(m[1])) \
			+ [pt._quest_choice_nodes, pt._modal_nodes]:
		for node: Node in list:
			if is_instance_valid(node) and not node.is_queued_for_deletion():
				buttons.append_array(node.find_children("*", "Button", true, false))
	if not buttons.is_empty():
		buttons[dice.randi() % buttons.size()].pressed.emit()
		return true
	if pt._gy_dialog.visible:
		_pick_cards(pt)
		return true
	if pt._router.local_player != r.player_id or r.options.is_empty():
		return false
	var before: int = _moves(pt)
	await pt._router.handle_card_click(str(r.options[dice.randi() % r.options.size()]))
	return _moves(pt) > before


# As many cards of the browser as it allows, then its confirm key.
func _pick_cards(pt: Node) -> void:
	var cards: Array = pt._gy_body.find_children("*", "Button", true, false).filter(
			func(b: Button) -> bool: return b.toggle_mode and not b.disabled)
	for b: Button in cards:
		if pt._gy_selected.size() < pt._gy_max and not b.button_pressed:
			b.button_pressed = true
			seen["cards picked"] = int(seen.get("cards picked", 0)) + 1
	_press(KEY_C)


# A left click on something of ours, then on targets if it asks for one.
func _click_a_card(pt: Node, pid: String) -> bool:
	var s: GameState = pt._state
	var ids: Array = []
	for suffix in ["_hand", "_ally_row", "_hero_row"]:
		ids.append_array(s.zones[pid + suffix].card_ids)
	if ids.is_empty():
		return false
	var before: int = _moves(pt)
	await pt._router.handle_card_click(ids[dice.randi() % ids.size()])
	if pt._router._targeting_source != "" and pt._client.request() == null:
		var targets: Array = []
		for zone in s.zones:
			if zone.ends_with("_ally_row") or zone.ends_with("_hero_row"):
				targets.append_array(s.zones[zone].card_ids)
		for id: String in targets:
			if pt._router._targeting_source == "":
				break
			await pt._router.handle_card_click(id)
		if pt._router._targeting_source != "" and pt._client.request() == null:
			await pt._router.cancel_targeting()
	return _moves(pt) > before or pt._key_owner() != "board"
