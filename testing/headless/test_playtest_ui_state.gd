extends Node

# Headless test for the playtest scene's per-game state reset (issue #9):
# _reset_game_ui_state restores every plain-data variable to its declared value
# except KEEP_ACROSS_GAMES, and _close_gy_dialog clears every `_gy_*_mode` flag
# without a hand-kept list.

var _pass := 0
var _fail := 0


func _ready() -> void:
	print("=== Playtest UI state reset Tests ===\n")
	var pt: Node = load("res://playtest.tscn").instantiate()
	add_child(pt)   # runs its _ready: snapshot, scene, menu

	_test_keep_list_names_real_variables(pt)
	_test_rematch_reset(pt)
	_test_defaults_are_copied(pt)
	_test_gy_mode_flags(pt)
	_test_choice_modes_table(pt)
	_test_open_and_answer_choice(pt)
	_test_keys_before_a_game(pt)
	_test_tool_window_resize(pt)
	_test_layer_ladder(pt)
	_test_ui_theme(pt)

	await _test_wrap_up_burst_ends_with_the_turn(pt)

	pt.queue_free()
	print("\n=== Results: %d passed  %d failed ===" % [_pass, _fail])
	get_tree().quit(1 if _fail > 0 else 0)


func ok(cond: bool, name: String) -> void:
	if cond:
		_pass += 1
		print("  PASS  %s" % name)
	else:
		_fail += 1
		print("  FAIL  %s" % name)


class QuietAI extends BaseAI:
	func decide_action(_state: GameState, _db, _pid: String) -> PendingAction:
		return null


# One Ctrl+Space ends one turn. Against an AI that does nothing, it used to skip
# the player's own next turn too, down to the end-of-turn discard. The same game
# checks that the AI's hand is face down.
func _test_wrap_up_burst_ends_with_the_turn(pt: Node) -> void:
	print("-- Ctrl+Space ends one turn only, against a quiet AI")
	var speed := GameTiming.animation_speed
	GameTiming.animation_speed = 0.0
	Engine.time_scale = 10.0
	var decks := DeckManager.get_available_decks().all()
	pt._prompt_first_player = true
	pt._launch_game("human", decks[0], "ai_generic", decks[1])
	pt._session.set_ai("p2", QuietAI.new())
	pt._on_first_player_chosen("p1")
	await get_tree().process_frame
	var s: GameState = pt._state
	ok(s.zones["p2_hand"].card_ids.all(func(id: String) -> bool:
		return pt._renderer.card_nodes[id]._is_face_down), "the AI's hand is face down")
	ok(s.zones["p1_hand"].card_ids.all(func(id: String) -> bool:
		return not pt._renderer.card_nodes[id]._is_face_down), "the player's own is face up")
	pt._commit_mulligan(false)
	var pressed := false
	for _i in 600:
		await get_tree().process_frame
		if s.turn_number > 1:
			break
		if s.priority_player != "p1":
			continue
		if s.phase != "action":
			_press(KEY_SPACE)
		elif not pressed:
			pressed = true
			_press(KEY_SPACE)
			ok(s.phase == "action" and s.priority_player == "p1", "plain Space does not end the turn")
			_press(KEY_SPACE, true)
	ok(pressed and s.turn_number == 2, "one press carries the turn to its end")
	ok(not pt._wrap_up_active, "the burst is over once the turn changes")
	for _i in 200:
		await get_tree().process_frame
	ok(s.turn_number == 2 and s.priority_player == "p1", "the game waits for the player again")
	_check_pass_button(pt)
	_check_keys(pt)
	await _check_weapon_click(pt)
	await _check_protect_label(pt)
	Engine.time_scale = 1.0
	GameTiming.animation_speed = speed


func _test_keys_before_a_game(pt: Node) -> void:
	print("-- Keys do nothing before a game")
	var controls: bool = pt._controls_window.visible
	for key in [KEY_SPACE, KEY_ESCAPE, KEY_T, KEY_L, KEY_F, KEY_C]:
		_press(key)
	_press(KEY_SPACE, true)
	ok(pt._controls_window.visible == controls and not pt._log_visible and not pt._turbo_mode,
		"the menu keeps its keys")


# Which window gets the keys, and what the pass key does for each decision.
func _check_keys(pt: Node) -> void:
	print("-- Keyboard: one owner at a time")
	var s: GameState = pt._state
	var moves: int = pt._session.command_log.size()
	var controls: bool = pt._controls_window.visible
	_press(KEY_ESCAPE)
	ok(pt._pause_menu != null and pt._controls_window.visible == controls, "Esc opens the menu")
	ok(CardNode.input_shields.any(func(r: Rect2) -> bool: return r.encloses(pt.get_viewport_rect())),
		"which keeps the mouse off the cards")
	_press(KEY_SPACE)
	_press(KEY_SPACE, true)
	ok(pt._session.command_log.size() == moves, "and the keys off the game")
	pt._pause_menu.settings_wanted.emit()
	ok(pt._pause_menu == null and pt._controls_window.visible, "its Game Settings open the settings")
	_press(KEY_ESCAPE)
	ok(pt._pause_menu != null and not pt._controls_window.visible, "Esc goes back to the menu")
	_press(KEY_ESCAPE)
	ok(pt._pause_menu == null and not CardNode.input_shields.has(pt.get_viewport_rect()), "then to the game")
	pt._x_dialog.visible = true
	_press(KEY_T)
	ok(pt._key_owner() == "x_dialog" and not pt._turbo_mode, "a letter typed in the X dialog stays there")
	_press(KEY_ESCAPE)
	ok(not pt._x_dialog.visible and pt._controls_window.visible == controls, "Esc closes the X dialog only")
	var deck: Array = s.zones["p1_deck"].card_ids
	pt._open_gy_dialog([deck[7], deck[2]], false, "Search — pick one", 0, 1)
	ok("deck order" in pt._gy_subtitle.text, "a deck search says its cards are in deck order")
	var badges: Array = pt._gy_body.find_children("*", "Label", true, false).map(
			func(l: Label) -> String: return l.text)
	ok(badges == ["#3 / %d" % deck.size(), "#8 / %d" % deck.size()], "and lists them so %s" % [badges])
	pt._close_gy_dialog()
	for def_id in ["azeroth_101", "azeroth_342"]:   # Premeditation, The Missing Diplomat
		s.cards["search"] = CardInstance.create("search", def_id, "p1", "p1_hand")
		pt._on_graveyard_select_requested("search", [deck[2], deck[7]], 0, 1)
		_press(KEY_ESCAPE)
		pt._right_click()
		ok(pt._gy_dialog.visible and not pt._gy_cancel_btn.visible, "%s: no way back once the deck is seen" % def_id)
		ok(pt._gy_confirm_btn.visible and not pt._gy_confirm_btn.disabled, "%s: but it can find nothing" % def_id)
		pt._close_gy_dialog()
	s.cards.erase("search")
	pt._open_gy_dialog(s.zones["p1_hand"].card_ids.duplicate(), true, "look", 0, 0)
	ok("deck order" not in pt._gy_subtitle.text, "a look at other cards doesn't")
	_press(KEY_SPACE)
	_press(KEY_SPACE, true)
	ok(pt._gy_dialog.visible and not pt._wrap_up_active, "Space does nothing under the browser")
	_press(KEY_ESCAPE)
	ok(not pt._gy_dialog.visible, "Esc closes the browser")
	pt._on_modal_choice_opened(s.zones["p1_hand"].card_ids[0], ["one", "two"])
	_press(KEY_SPACE)
	pt._clear_modal_buttons()
	ok(pt._session.command_log.size() == moves, "nor under a mode choice; no move was sent so far")

	var keep := [s.turn_player, s.phase, s.priority_player]
	s.turn_player = "p1"
	s.phase = "action"
	s.priority_player = "p1"
	pt._router._targeting_source = s.zones["p1_hand"].card_ids[0]
	pt._router._chain_lightning_picked.append("p2_hero")
	ok(_label(pt) == "Skip target  [Space]", "Chain Lightning on our own turn: %s" % _label(pt))
	pt._router._targeting_source = ""
	pt._router._chain_lightning_picked.clear()
	s.pending_discard_player = "p1"
	s.pending_discard_count = 1
	ok(_label(pt) == "Discard a card" and pt._pass_btn.disabled, "a discard is owed: %s" % _label(pt))
	_press(KEY_SPACE, true)
	ok(not pt._wrap_up_active, "Ctrl+Space can't skip it")
	s.pending_discard_player = ""
	s.pending_discard_count = 0
	s.pending_control_discard_player = "p1"
	ok(_label(pt) == "Give up control  [Ctrl+Space]", "Infernal: %s" % _label(pt))
	_press(KEY_SPACE)
	ok(s.pending_control_discard_player == "p1", "plain Space does not give it up")
	s.pending_control_discard_player = ""
	s.turn_player = keep[0]
	s.phase = keep[1]
	s.priority_player = keep[2]
	ok(pt._session.command_log.size() == moves, "and none since")


# Left-clicking a weapon attacks with its wielder and strikes with it; with Dual
# Wield the other weapon is then offered.
func _check_weapon_click(pt: Node) -> void:
	print("-- Left-click on a weapon: the hero attacks with it")
	# The screen has its own names for cards (MatchView).
	var view: MatchView = pt._host._views.values()[0]
	var a := view._name("blade_a")
	var b := view._name("blade_b")
	for st: GameState in [pt._session.state, pt._state]:
		var ids := ["blade_a", "blade_b"] if st == pt._session.state else [a, b]
		for id: String in ids:   # Timeslicer: free strike, gives Dual Wield
			st.cards[id] = CardInstance.create(id, "outland_225", "p1", "p1_hero_row")
			st.zones["p1_hero_row"].card_ids.append(id)
		st.turn_player = "p1"
		st.phase = "action"
		st.priority_player = "p1"
		st.consecutive_passes = 0
	var hero: String = pt._state.players["p1"].hero_instance_id
	pt._state.get_card(a).is_exhausted = true
	await pt._router.handle_card_click(a)
	ok(pt._router._targeting_source == "", "an exhausted weapon does nothing")
	pt._state.get_card(a).is_exhausted = false
	await pt._router.handle_card_click(a)
	ok(pt._router._targeting_source == hero and pt._router.preferred_strike_weapon == a,
		"a ready one picks a target for the hero")
	await pt._router.handle_card_click(pt._state.players["p2"].hero_instance_id)
	for _i in 300:
		if pt._in_strike_mode:
			break
		await get_tree().process_frame
	ok(pt._state.combat_struck_weapons.get(hero, []) == [a], "it strikes without asking")
	ok(pt._in_strike_mode and pt._strike_weapon_ids == [b], "then the other weapon is offered")
	pt._on_card_clicked_scene(b)
	for _i in 5:
		await get_tree().process_frame
	ok(pt._state.combat_struck_weapons.get(hero, []) == [a, b], "and strikes too")
	for _i in 300:
		if pt._state.combat_attacker == "":
			break
		if pt._state.priority_player == "p1":
			_press(KEY_SPACE)
		await get_tree().process_frame
	ok(pt._state.combat_attacker == "", "the combat ends")


# Passing the attack window opens the protect point: the button must follow at
# once, with no other redraw to help it.
func _check_protect_label(pt: Node) -> void:
	print("-- Protect point: the button says so")
	for st: GameState in [pt._session.state, pt._state]:
		st.cards["prot"] = CardInstance.create("prot", "azeroth_180", "p1", "p1_ally_row")   # Crazy Igvand
		st.zones["p1_ally_row"].card_ids.append("prot")
		st.turn_player = "p2"
		st.phase = "action"
		st.combat_attacker = st.players["p2"].hero_instance_id
		st.combat_defender = st.players["p1"].hero_instance_id
		st.combat_attack_window = true
		st.priority_player = "p1"
		st.consecutive_passes = 1
	ok("Pass to Protect" in _label(pt), "attack window: %s" % _label(pt))
	_press(KEY_SPACE)
	for _i in 5:
		await get_tree().process_frame
	ok(pt._in_protect_mode and pt._pass_btn.text == "Choose a Protector or Pass  [Space]",
		"protect point: %s" % pt._pass_btn.text)
	_press(KEY_SPACE)
	for _i in 5:
		await get_tree().process_frame
	ok(not pt._in_protect_mode and not pt._state.in_protect_point, "Space protects with nobody")


func _label(pt: Node) -> String:
	pt._update_pass_btn()
	return pt._pass_btn.text


# A real key press, through the viewport like the player's.
func _press(keycode: Key, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.ctrl_pressed = ctrl
	event.pressed = true
	get_viewport().push_input(event)


# The label names the key that works: Ctrl+Space ends the player's own turn and
# leaves the opponent's end phase, plain Space passes everywhere else.
func _check_pass_button(pt: Node) -> void:
	print("-- Pass button: the label matches the key")
	var s: GameState = pt._state
	var keep := [s.turn_player, s.phase, s.priority_player]
	s.priority_player = "p1"
	for turn in ["p1", "p2"]:
		for phase in ["ready", "draw", "action", "end"]:
			s.turn_player = turn
			s.phase = phase
			pt._update_pass_btn()
			var ends_turn: bool = turn == "p1" and phase in ["action", "end"]
			var takes_turn: bool = turn == "p2" and phase == "end"
			var text: String = pt._pass_btn.text
			ok(text.ends_with("[Ctrl+Space]" if ends_turn or takes_turn else "[Space]")
					and takes_turn == ("Pass to take turn" in text)
					and ends_turn == pt._is_wrap_up_pass() and not pt._pass_btn.disabled,
				"%s's %s phase: %s" % [turn, phase, text])
	var moves: int = pt._session.command_log.size()   # still p2's end phase
	_press(KEY_SPACE)
	ok(pt._session.command_log.size() == moves, "plain Space does not pass it")
	s.priority_player = "p2"
	pt._update_pass_btn()
	ok(pt._pass_btn.disabled and pt._pass_btn.text.begins_with("Waiting for"),
		"priority elsewhere: %s" % pt._pass_btn.text)
	s.turn_player = keep[0]
	s.phase = keep[1]
	s.priority_player = keep[2]


func _test_keep_list_names_real_variables(pt: Node) -> void:
	print("-- KEEP_ACROSS_GAMES only names real plain-data variables")
	for name in pt.KEEP_ACROSS_GAMES:
		ok(pt._ui_defaults.has(name), "%s is a snapshotted variable (a rename would silently drop it)" % name)


func _test_rematch_reset(pt: Node) -> void:
	print("-- _reset_game_ui_state: per-game state back to its declared value")
	# Modes the old hand-kept rematch list never reset.
	pt._in_upkeep_mode = true
	pt._upkeep_nodes.append(Node.new())
	pt._in_trigger_order_mode = true
	pt._gy_fk_mode = true
	pt._modal_nodes.append(Node.new())
	pt._window_generation = 7
	pt._last_seen_window_gen = 3
	pt._pending_exhaust = {"p1": 2}
	# Ones it did reset, still covered.
	pt._draining = true
	pt._in_protect_mode = true
	pt._deferred_choice_events.append(null)
	# Session choices that must survive.
	pt._turbo_mode = true
	pt._hotseat = true
	pt._p2_type = "recommended"
	for n in pt._upkeep_nodes + pt._modal_nodes:
		(n as Node).free()

	pt._reset_game_ui_state()

	ok(not pt._in_upkeep_mode and pt._upkeep_nodes.is_empty(), "upkeep mode and its nodes reset")
	ok(not pt._in_trigger_order_mode, "trigger-order mode reset")
	ok(not pt._gy_fk_mode, "browser mode flag reset")
	ok(pt._modal_nodes.is_empty(), "modal node list reset")
	ok(pt._window_generation == 0 and pt._last_seen_window_gen == 0, "window counters reset together")
	ok(pt._pending_exhaust.is_empty(), "pending log state reset")
	ok(not pt._draining and not pt._in_protect_mode and pt._deferred_choice_events.is_empty(),
		"what the old list reset is still reset")
	ok(pt._turbo_mode and pt._hotseat and pt._p2_type == "recommended",
		"session choices (KEEP_ACROSS_GAMES) survive")
	ok(pt._renderer != null and pt._hud != null, "object references are left alone")
	pt._turbo_mode = false
	pt._hotseat = false
	pt._p2_type = "human"


func _test_defaults_are_copied(pt: Node) -> void:
	print("-- defaults are copies: mutating the live value never edits the default")
	pt._reset_game_ui_state()
	pt._deferred_choice_events.append(null)
	pt._played_this_action_phase["x"] = true
	pt._reset_game_ui_state()
	ok(pt._deferred_choice_events.is_empty(), "an Array default stays empty")
	ok(pt._played_this_action_phase.is_empty(), "a Dictionary default stays empty")


func _test_gy_mode_flags(pt: Node) -> void:
	print("-- _close_gy_dialog clears every _gy_*_mode flag")
	ok(pt._gy_mode_flags.size() >= 10 and "_gy_herod_mode" in pt._gy_mode_flags
		and "_gy_reveal_mode" in pt._gy_mode_flags, "the flags are found on the script")
	for flag in pt._gy_mode_flags:
		pt.set(flag, true)
	pt._close_gy_dialog()
	var all_clear := true
	for flag in pt._gy_mode_flags:
		if pt.get(flag):
			all_clear = false
	ok(all_clear, "all of them are false after closing the browser")


func _test_choice_modes_table(pt: Node) -> void:
	print("-- CHOICE_MODES names a real flag and node list for every mode")
	for mode in pt.CHOICE_MODES:
		var flag: String = pt.CHOICE_MODES[mode][0]
		var nodes: String = pt.CHOICE_MODES[mode][1]
		ok(typeof(pt.get(flag)) == TYPE_BOOL and pt.get(nodes) is Array,
			"%s -> %s / %s" % [mode, flag, nodes])


func _test_open_and_answer_choice(pt: Node) -> void:
	print("-- _open_choice / _answer_choice")
	pt._reset_game_ui_state()
	pt._state = GameState.new()   # still on the menu: _refresh_ui needs a state to read
	pt._open_choice("upkeep", "header", Color.WHITE, [{"text": "ok", "callback": func() -> void: pass}])
	ok(pt._in_upkeep_mode and pt._upkeep_nodes.size() == 1, "open: flag up and the popup recorded")
	ok(not pt._cancel_btn.visible, "open: Cancel hidden")
	# The popup must be gone and the flag down BEFORE the engine answer is
	# computed — that answer may open the next choice of the same kind.
	var seen := {}
	pt._answer_choice("upkeep", func() -> Array:
		seen["flag"] = pt._in_upkeep_mode
		seen["nodes"] = pt._upkeep_nodes.size()
		return [], pt.ChoiceTail.COMBAT_WINDOW)
	ok(seen.get("flag") == false and seen.get("nodes") == 0, "answer: closed before the engine call")
	ok(not pt._in_upkeep_mode and pt._upkeep_nodes.is_empty(), "answer: stays closed")
	# A choice that re-opens inside its own answer keeps the new popup.
	pt._answer_choice("upkeep", func() -> Array:
		pt._open_choice("upkeep", "again", Color.WHITE, [])
		return [], pt.ChoiceTail.COMBAT_WINDOW)
	ok(pt._in_upkeep_mode and pt._upkeep_nodes.size() == 1, "answer: a choice opened by the answer survives")
	pt._close_choice("upkeep")


func _test_tool_window_resize(pt: Node) -> void:
	print("-- _resize_tool_window moves its parts by reference, not by name or caption")
	var body: Control = pt._make_tool_window("Test", Vector2(300, 100), Vector2.ZERO)
	var win := body.get_parent() as Panel
	var close_btn := win.get_meta(pt.WIN_CLOSE_BTN) as Button
	close_btn.text = "Fermer"   # a translated caption must not matter any more
	win.get_meta(pt.WIN_TITLE_BAR).name = "Renamed"   # nor a renamed node
	pt._resize_tool_window(win, Vector2(420, 180), pt.TOOL_WINDOW_FOOT_H)
	ok(is_equal_approx((win.get_meta(pt.WIN_TITLE_BAR) as ColorRect).size.x, 420.0),
		"title bar stretched to the new width")
	ok(is_equal_approx((win.get_meta(pt.WIN_X_BTN) as Button).position.x, 420.0 - 28.0),
		"title-bar close cross follows the width")
	ok(close_btn.position == Vector2(320, pt.TOOL_WINDOW_TITLE_H + 186),
		"Close button follows the body, whatever its caption")
	win.queue_free()
	# The chain window can't be closed, so it has neither button.
	var fixed := (pt._make_tool_window("Fixed", Vector2(300, 100), Vector2.ZERO, false)
			as Control).get_parent() as Panel
	ok(pt._window_part(fixed, pt.WIN_X_BTN) == null
		and pt._window_part(fixed, pt.WIN_CLOSE_BTN) == null, "no buttons on a fixed window")
	pt._resize_tool_window(fixed, Vector2(420, 180), 8.0)
	ok(is_equal_approx((pt._window_part(fixed, pt.WIN_TITLE_BAR) as Control).size.x, 420.0),
		"a window without buttons still resizes")
	fixed.queue_free()


func _test_layer_ladder(pt: Node) -> void:
	print("-- Layers: the order the overlays rely on")
	ok(Layers.HUD < Layers.ENDGAME and Layers.ENDGAME < Layers.INSPECTOR
		and Layers.INSPECTOR < Layers.MENU and Layers.MENU < Layers.PAUSE and Layers.PAUSE < Layers.HANDOFF
		and Layers.HANDOFF < Layers.SIDE_DECK_SWAPPER
		and Layers.SIDE_DECK_SWAPPER < Layers.SWAPPER_INSPECTOR,
		"screens: HUD < endgame < inspector < menu < pause < handoff < swapper < its inspector")
	ok(Layers.HUD_TOOL_WINDOW < Layers.HUD_TOOL_WINDOW_FRONT
		and Layers.HUD_TOOL_WINDOW_FRONT < Layers.HUD_CHOICE_POPUP
		and Layers.HUD_CHOICE_POPUP < Layers.HUD_BROWSER_DIMMER
		and Layers.HUD_BROWSER_DIMMER < Layers.HUD_BROWSER
		and Layers.HUD_BROWSER < Layers.HUD_OVER_BROWSER
		and Layers.HUD_OVER_BROWSER < Layers.HUD_REPEAT_DIALOG,
		"HUD: windows < choice popup < browser dimmer < browser < popups over it < repeat dialog")
	ok(pt._hud.layer == Layers.HUD, "the scene builds its layers from the constants")
	ok(SideDeckSwapper.HOST_LAYER == Layers.SIDE_DECK_SWAPPER, "the swapper hosts on its rung")

func _test_ui_theme(pt: Node) -> void:
	print("-- ui_theme.tres: type variations only, applied project-wide")
	ok(ProjectSettings.get_setting("gui/theme/custom", "") == "res://renderer/ui_theme.tres",
		"the project uses the UI theme")
	var choice := Panel.new()
	choice.theme_type_variation = &"ChoicePanel"
	var badge := Panel.new()
	badge.theme_type_variation = &"CountBadge"
	var plain := Panel.new()
	for p in [choice, badge, plain]:
		pt._hud.add_child(p)
	var cs := choice.get_theme_stylebox("panel") as StyleBoxFlat
	ok(cs != null and cs.bg_color.is_equal_approx(Color(0.10, 0.11, 0.16, 0.97))
		and cs.corner_radius_top_left == 4, "ChoicePanel: the popup background it replaced")
	var bs := badge.get_theme_stylebox("panel") as StyleBoxFlat
	ok(bs != null and bs.bg_color.is_equal_approx(Color(0.2, 0.22, 0.28, 0.95))
		and bs.border_width_left == 1 and bs.border_color.is_equal_approx(Color(0.8, 0.8, 0.85)),
		"CountBadge: the deck / pile badge it replaced")
	ok(plain.get_theme_stylebox("panel") != cs and plain.get_theme_stylebox("panel") != bs,
		"a plain Panel keeps Godot's default look (the theme only adds variations)")
	for p in [choice, badge, plain]:
		p.free()
	ok(Palette.HIGHLIGHT_LEGAL == Color(0.2, 1.0, 0.3) and Palette.SEAT_P1 == Color(0.25, 0.45, 0.75),
		"the palette keeps the values it replaced")