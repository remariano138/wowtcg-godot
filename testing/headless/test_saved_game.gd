extends Node

# Saving as each turn begins or from the menu, "Continue" and "Load Game". A robot plays a whole game in the
# real scene; every few turns the scene is closed and the game continued from its
# file, and so it is in the middle of turns, saved by hand. The board has to look
# the way it did.
#
#   -- --games=0:2 --mode=ai|hotseat

const EVERY := 3   # turns between two reloads
const MAX_MSEC := 100000

var _pass := 0
var _fail := 0
var _robot := RobotPlayer.new()
var _covered := {}   # what the compared boards had on them


func _ready() -> void:
	SavedGame.folder = "user://test_saves_%d" % OS.get_process_id()
	Screens.stage = Node.new()
	add_child(Screens.stage)
	add_child(_robot)
	GameTiming.animation_speed = 0.0
	Engine.time_scale = 20.0
	var games := [0]
	var modes := ["ai", "hotseat"]
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--games="):
			var span := arg.get_slice("=", 1).split(":")
			games = range(int(span[0]), int(span[0]) + int(span[1]))
		elif arg.begins_with("--mode="):
			modes = [arg.get_slice("=", 1)]
	await _test_refusals()
	if "ai" in modes:
		await _test_busy_turn_starts()
	for mode: String in modes:
		for n: int in games:
			await _play(mode, n)
	for save: Dictionary in SavedGame.list():
		SavedGame.delete(save["path"])
	DirAccess.remove_absolute(SavedGame.folder)
	print("compared: ", _covered)
	print("\n=== Results: %d passed  %d failed ===" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func ok(cond: bool, label: String) -> void:
	_pass += 1 if cond else 0
	_fail += 0 if cond else 1
	if not cond:
		print("  FAIL  ", label)


func _open() -> Node:
	Screens.table(get_tree(), {})
	return await _next_screen()


# The screen that has just taken the place of the other.
func _next_screen() -> Node:
	for i in 4:
		await get_tree().process_frame
	return Screens.stage.get_child(0)


func _go_home() -> HomeMenu:
	Screens.home(get_tree())
	return await _next_screen()


func _put(text: String) -> void:
	DirAccess.make_dir_recursive_absolute(SavedGame.folder)
	var f := FileAccess.open(SavedGame.auto_path(), FileAccess.WRITE)
	f.store_string(text)


func _buttons(node: Node, text: String) -> Array:
	return node.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.text == text)


func _test_refusals() -> void:
	var home := await _go_home()
	ok(home._continue_btn.disabled, "nothing saved: nothing to continue")
	for page in ["local", "load", "online"]:
		home.open_page(page)
		ok(home._page != null and not home._layer.visible, "%s: the page opens" % page)
		await get_tree().process_frame
		var panel: Control = home._page.find_children("*", "PanelContainer", true, false)[0]
		ok(get_viewport().get_visible_rect().encloses(panel.get_global_rect()), "%s fits: %s" % [page, panel.get_global_rect()])
		_buttons(home._page, "Back")[0].pressed.emit()
		ok(home._page == null and home._layer.visible, "%s: and closes" % page)
	for junk: String in ["", "{", "[]", "{\"version\": 3}"]:
		_put(junk)
		ok(SavedGame.list().is_empty(), "an unreadable file is no save: %s" % junk)
	_put(JSON.stringify({"version": {"protocol": 0}, "record": {}, "ais": {}, "table": {}}))
	home = await _go_home()
	ok(home._continue_btn.disabled, "another version: not to be continued")
	home.open_page("load")
	ok(_buttons(home._page, "Load")[0].disabled, "another version: listed, but it can't be loaded")
	home._load(SavedGame.auto_path())
	await _next_screen()
	home = await _next_screen()
	ok(home is HomeMenu and home._message.visible and "another version" in home._message.text, "another version: back home, told why")
	home.open_page("load")
	_buttons(home._page, "Delete")[0].pressed.emit()
	ok(FileAccess.file_exists(SavedGame.auto_path()), "deleting asks first")
	var ask: ConfirmationDialog = home._page.find_children("*", "ConfirmationDialog", true, false)[0]
	ask.confirmed.emit()
	ok(SavedGame.list().is_empty(), "then deletes")
	home = await _go_home()
	home.open_page("local")
	home._page.quick_start()
	var pt := await _next_screen()
	ok(pt._client != null and pt._p2_type == "recommended", "Quick Start opens the table")
	pt._leave_game(pt._go_home)
	ok(await _next_screen() is HomeMenu, "and the table goes back home")
	SavedGame.delete(SavedGame.auto_path())


# Turns that begin with a question or a power on the chain: it has to be there
# again, and answerable. Decks full of start-of-turn powers, two AIs to get there.
func _test_busy_turn_starts() -> void:
	var db := CardDatabase.new()
	db.load_all()
	var cards: Array[String] = []
	for id in ["azeroth_248", "azeroth_236", "azeroth_111", "outland_122", "azeroth_270", "dark_portal_215"]:
		for i in 10:
			cards.append(id)
	var deck := Deck.make("azeroth_10", cards)
	var asked := 0
	var chained := 0
	for g in 4:
		var s := MatchSession.create(db, [{"id": "p1", "deck": deck, "ai": GenericAI.new()},
				{"id": "p2", "deck": deck, "ai": GenericAI.new()}], 50 + g)
		var began := [false]
		s.turn_began.connect(func() -> void: began[0] = true)
		s.start()
		while s.phase != "game_over" and not s.stalled and asked + chained < 6:
			began[0] = false
			s.step()
			var r := s.request()
			if not began[0] or (r == null and (s.state.pending_actions.is_empty() or chained > 1)) or asked > 3:
				continue
			asked += int(r != null)
			chained += int(r == null)
			var ais := s._ais.duplicate()
			s._ais.clear()   # two people from here on
			var def := DeckDefinition.new()
			SavedGame.write(s, {"title": "", "types": ["human", "human"], "decks": ["", ""], "as_played": [def.to_dict(), def.to_dict()]},
					SavedGame.auto_path())
			s._ais = ais
			await _go_on_from(s, "turn %d begins with %s" % [s.state.turn_number, r.kind if r else "a chain"])
	ok(asked > 0 and chained > 0, "busy turn starts: %d questions, %d chains" % [asked, chained])
	print("  busy turn starts: %d questions, %d chains" % [asked, chained])


func _go_on_from(s: MatchSession, label: String) -> void:
	var home := await _go_home()
	home._continue_btn.pressed.emit()
	var pt := await _next_screen()
	await _settled(pt)
	ok(pt._session != null and pt._session.command_log.size() >= s.command_log.size(), "%s: loaded" % label)
	ok(pt._handoff_pending, "%s: the screen changes hands" % label)
	_robot.acting = false
	_robot.start_watching()
	_robot._last_damage = s.state.turn_number
	var until: int = s.state.turn_number + 2
	var stuck := ""
	while pt._state.turn_number < until and not pt._game_over and stuck == "":
		await get_tree().process_frame
		stuck = _robot.stuck(pt)
		if not _robot.acting and not pt._client.busy:
			_robot.act(pt)
	ok(stuck == "", "%s: and the game goes on %s" % [label, stuck])
	while _robot.acting:
		await get_tree().process_frame


func _play(mode: String, n: int) -> void:
	var label := "%s game %d" % [mode, n]
	seed(n + 1)
	_robot.dice.seed = n + 1
	_robot.acting = false
	_robot.start_watching()
	var decks: Array = DeckManager.get_available_decks().all()
	var pt := await _open()
	pt._prompt_first_player = false
	var types: Array = {"ai": ["human", "recommended"], "hotseat": ["human", "human"]}[mode]
	pt._launch_game(types[0], decks[n % decks.size()], types[1], decks[(n * 5 + 2) % decks.size()])
	var loaded := 0
	var next_load := 1
	var by_hand := 0
	var end := Time.get_ticks_msec() + MAX_MSEC
	var stuck := ""
	while not pt._game_over and stuck == "" and Time.get_ticks_msec() < end:
		await get_tree().process_frame
		stuck = _robot.stuck(pt)
		if pt._client != null and pt._client.phase == "playing" and not _robot.acting and not pt._client.busy \
				and pt._state.phase == "action" and _robot.dice.randf() < 0.04:
			var before := await _settled(pt)
			if pt._game_over:
				break
			pt._open_pause_menu()
			var allowed: bool = pt._cannot_save() == ""
			ok(pt._pause_menu.save_btn.disabled != allowed, "%s: the button knows" % label)
			if not allowed or before["handoff"]:
				pt._close_pause_menu()
				continue
			var turn: int = pt._state.turn_number
			pt._pause_menu.save_btn.pressed.emit()
			ok(pt._pause_menu.note.text == "Game saved.", "%s: %s" % [label, pt._pause_menu.note.text])
			var home := await _go_home()
			home.open_page("load")
			ok(not SavedGame.list()[0]["auto"], "%s: the newest comes first" % label)
			_buttons(home._page, "Load")[0].pressed.emit()
			pt = await _next_screen()
			await _settled(pt)
			if pt._handoff_pending:   # two people: the screen changes hands
				_robot._press(KEY_SPACE)
			var after := await _settled(pt)
			_compare(before, after, "%s, during turn %d" % [label, turn])
			for save: Dictionary in SavedGame.list():
				if not save["auto"]:
					SavedGame.delete(save["path"])
			by_hand += 1
			_robot.acting = false
			_robot._last_moves = -1
			continue
		if pt._state.turn_number >= next_load and FileAccess.file_exists(SavedGame.auto_path()) \
				and not _robot.acting and not pt._mulligan_panel.visible:
			next_load = pt._state.turn_number + EVERY
			var turn: int = pt._state.turn_number
			var before := await _settled(pt)
			var text := FileAccess.get_file_as_string(SavedGame.auto_path())
			var label_of_turn: String = pt._turn_label(turn)
			var home := await _go_home()
			ok("turn " + label_of_turn in home._continue_note.text, "%s: the menu names the game" % label)
			home._continue_btn.pressed.emit()
			pt = await _next_screen()
			var after := await _settled(pt)
			_compare(before, after, "%s, turn %d" % [label, turn])
			ok(FileAccess.get_file_as_string(SavedGame.auto_path()) == text, "%s: loading leaves the save alone" % label)
			loaded += 1
			_robot.acting = false
			_robot._last_moves = -1
			continue
		if not _robot.acting and not pt._client.busy:
			_robot.act(pt)
	ok(stuck == "" and loaded > 2, "%s: %s (loaded %d times)" % [label, stuck, loaded])
	print("  %s: turn %d, over=%s, loaded %d times, and %d saved by hand" % [label, pt._state.turn_number, pt._game_over, loaded, by_hand])


# What is on screen once nothing moves any more and the match waits for a person.
func _settled(pt: Node) -> Dictionary:
	var still := 0
	var last := ""
	var picture := {}
	for i in 600:
		await get_tree().process_frame
		if pt._client == null:
			continue
		picture = _picture(pt)
		var now := str(picture)
		still = still + 1 if now == last else mini(still, 41) if still > 40 else 0
		last = now
		if still == 40:   # a running game can be late on the badge of a pile
			for pid in ["p1", "p2"]:
				pt._renderer._relayout_zone(pid + "_resource_row")
		if still > 80:
			break
	return picture


func _picture(pt: Node) -> Dictionary:
	var cards: Array = []
	for id: String in pt._renderer.card_nodes:
		var cn: CardNode = pt._renderer.card_nodes[id]
		var card: CardInstance = pt._state.get_card(id)
		var texts: Array = cn.find_children("*", "Label", true, false).filter(
				func(l: Label) -> bool: return l.text != "" and l.is_visible_in_tree()).map(func(l: Label) -> String: return l.text)
		cards.append("%s %s at %s turned %d z %d %s %s" % [card.zone_id if card else "?", card.card_def_id if card else "",
				Vector2i(cn.global_position.round()), roundi(cn.rotation_degrees), cn.z_index,
				"shown" if cn.visible else "hidden", texts])
	cards.sort()
	var bars: Array = []
	for pid in ["p1", "p2"]:
		bars.append(pt._renderer._hero_bars[pid]["label"].text)
	var stats := {}
	for field in ["cards_drawn", "cards_played", "damage_prevented", "resources_placed", "hero_combat_damage",
			"hero_ability_damage", "ally_damage"]:
		stats[field] = pt._stats.get(field).duplicate()
	return {"cards": cards, "bars": bars, "decks": pt._renderer._deck_counts.duplicate(), "stats": stats,
			"match": JSON.stringify(pt._session.state.to_dict()).sha256_text(), "moves": pt._session.command_log.size(),
			"button": pt._pass_btn.text, "played": pt._played_this_action_phase.get(pt._local_player, false), "asked": DecisionRequests.open_kind(pt._state), "handoff": pt._handoff_pending,
			"seat": pt._local_player, "choice": pt._choice_ui_open()}


func _compare(before: Dictionary, after: Dictionary, label: String) -> void:
	for c: String in before["cards"]:
		for what: String in ["attached", "ally_row", "graveyard", "\"-"]:
			if what in c:
				_covered[what] = int(_covered.get(what, 0)) + 1
	if before["asked"] != "":
		_covered[before["asked"]] = int(_covered.get(before["asked"], 0)) + 1
	for key: String in before:
		var same: bool = before[key] == after[key]
		ok(same, "%s: %s" % [label, key])
		if same:
			continue
		if key == "cards":
			for c: String in before[key]:
				if c not in after[key]:
					print("      was  ", c)
			for c: String in after[key]:
				if c not in before[key]:
					print("      now  ", c)
		else:
			print("      was %s\n      now %s" % [before[key], after[key]])
