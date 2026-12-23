extends Node

# Meeting for an online game (network plan A10-2): the lobby alone, then the real
# screens of two programs, from the menu to the end of the mulligans.
#
#   --                  the lobby, then two programs; the host leaves at the end
#   -- --guest_leaves   the same, but the guest leaves
#   -- --ai=guest       the guest's seat is an AI's, the host passes for two turns
#   -- --ai=both        an AI on each side, to the end of the game
#   -- --robots=N       a RobotPlayer on each side, to the end of game N (its decks)
#   -- --shots=DIR      and pictures of every step (not with --headless)
#   -- --guest=PORT     the second program (started by this one)

const HERE := "127.0.0.1"   # never open to the network, so no firewall question

const STALL_MSEC := 15000   # without a single move
const THINKING_MSEC := 700  # before the human plays

var _pass := 0
var _fail := 0
var _db: CardDatabase
var _lobbies: Array = []
var _shots := ""
var _robots := -1   # the game two robots play
var _ai := ""   # whose seat is an AI's: "guest", "both" or nobody's
var _who := "host"
var _pt: Node
var _brain := GenericAI.new()
var _instants := 0   # played in combat by the human
var _rounds := 3     # turns to play with a human in it


func _ready() -> void:
	var guest_port := 0
	var guest_leaves := false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--guest="):
			guest_port = int(arg.get_slice("=", 1))
			_who = "guest"
		elif arg.begins_with("--shots="):
			_shots = arg.get_slice("=", 1)
		elif arg.begins_with("--ai="):
			_ai = arg.get_slice("=", 1)
		elif arg.begins_with("--robots="):
			_robots = int(arg.get_slice("=", 1))
		elif arg.begins_with("--turns="):
			_rounds = int(arg.get_slice("=", 1))
		elif arg == "--guest_leaves":
			guest_leaves = true
	# Animations stay on: some mistakes only show while cards are moving.
	OnlineScreen.listen_on = HERE
	OnlineScreen.settings = "user://online_test_%d.cfg" % OS.get_process_id()
	if _who == "guest":
		await _be_the_guest(guest_port, guest_leaves)
	else:
		_db = CardDatabase.new()
		_db.load_all()
		await _test_lobby()
		await _be_the_host(guest_leaves)
	DirAccess.remove_absolute(OnlineScreen.settings)
	print("\n=== Results (%s): %d passed  %d failed ===" % [_who, _pass, _fail])
	get_tree().quit(1 if _fail > 0 else 0)


func _process(_delta: float) -> void:
	for lobby: Lobby in _lobbies:
		lobby.poll()


func ok(cond: bool, label: String) -> void:
	_pass += 1 if cond else 0
	_fail += 0 if cond else 1
	if not cond:
		print("  FAIL  %s: %s" % [_who, label])


func eq(got: Variant, want: Variant, label: String) -> void:
	ok(got == want, "%s: got %s, want %s" % [label, got, want])


func _until(done: Callable, msec: int = 5000) -> bool:
	var end := Time.get_ticks_msec() + msec
	while not done.call():
		if Time.get_ticks_msec() > end:
			return false
		await get_tree().process_frame
	return true


# ── The lobby ─────────────────────────────────────────────────────────────────

func _add(lobby: Lobby) -> Lobby:
	_lobbies.append(lobby)
	return lobby


func _deck(n: int) -> DeckDefinition:
	return DeckManager.load_deck(DeckManager.get_available_decks().battle_ready[n])


func _test_lobby() -> void:
	var host := _add(Lobby.host(_db, 0, HERE))
	var port: int = host.transport.port
	eq(Lobby.host(_db, port, HERE), null, "lobby: one host per port")
	host.set_ready(true)
	eq(host.players["p1"]["ready"], false, "lobby: no deck, not ready")
	host.set_deck(_deck(0))
	var guest := _add(Lobby.join(_db, HERE, port))
	guest.set_deck(_deck(1))   # before they are even connected
	ok(await _until(func() -> bool: return guest.players["p2"]["hero"] != ""), "lobby: a deck chosen early arrives")
	eq([guest.players, host.players["p1"]["hero"]], [host.players, _deck(0).hero_card_def_id], "lobby: both see the same")

	guest.set_ready(true)
	ok(await _until(func() -> bool: return host.players["p2"]["ready"]), "lobby: the guest is ready")
	guest.set_deck(_deck(2))
	ok(await _until(func() -> bool: return not host.players["p2"]["ready"]), "lobby: another deck takes it back")

	# The host checks the guest's deck itself.
	var short := _deck(1)
	short.card_entries.resize(3)
	guest.set_deck(short)
	guest.set_ready(true)
	ok(await _until(func() -> bool: return "minimum" in guest.problem), "lobby: a deck too small is turned down")
	eq([host.players["p2"], host.problem], [{"here": true, "hero": "", "ai": "", "ready": false}, ""], "lobby: and never ready")
	for junk: Dictionary in [{}, {"hero": 3, "cards": {}}, {"hero": "x", "cards": []}, {"hero": "x", "cards": {4: 1}},
			{"hero": "x", "cards": {"a": -1}}, {"hero": "x", "cards": {"a": "2"}}, {"hero": "x", "cards": {"a": 1 << 40}},
			{"hero": "nobody", "cards": {"nothing": 60}, "ready": [1]}, {"hero": "x", "cards": {}, "ai": "../ai_generic"},
			{"hero": "x", "cards": {}, "ai": 3}]:
		guest.transport.send(MatchTransport.HOST, junk.merged({"type": "seat", "ready": true, "ai": "", "facing": ""}))
	guest.transport.send(MatchTransport.HOST, {"type": "lobby", "players": 1})
	guest.transport.send(MatchTransport.HOST, {"type": "command", "n": 1, "command": {}})
	guest.set_deck(_deck(1))
	ok(await _until(func() -> bool: return host.players["p2"]["hero"] != "" and guest.problem == ""),
			"lobby: junk changes nothing, a good deck still gets in")

	# Nobody is made to face an AI they haven't seen.
	host.set_ready(true)
	guest.set_ai("ai_generic")
	ok(await _until(func() -> bool: return host.players["p2"]["ai"] == "ai_generic"), "lobby: the guest leaves their seat to an AI")
	eq([host.players["p1"]["ready"], host.has_ai()], [false, true], "lobby: the host is asked again")
	host.set_ai("ai_fullrandom")
	guest.set_ready(true)   # before the host's change has reached them
	await _until(func() -> bool: return guest.players["p1"]["ai"] != "")
	await _until(func() -> bool: return false, 200)
	eq([host.players["p2"]["ready"], host.is_over], [false, false], "lobby: a ready said too early doesn't count")
	guest.set_ai("")
	host.set_ai("")
	await _until(func() -> bool: return not guest.has_ai() and not host.has_ai())
	ok(not host.has_ai() and not guest.has_ai(), "lobby: back to two humans")

	host.set_ready(true)
	guest.leave()
	ok(await _until(func() -> bool: return not host.players["p2"]["here"]), "lobby: the host sees them leave")
	eq(host.players["p1"]["ready"], false, "lobby: and is asked again for the next one")

	guest = _add(Lobby.join(_db, HERE, port))
	var why := []
	guest.closed.connect(func(reason: String) -> void: why.append(reason))
	ok(await _until(func() -> bool: return host.players["p2"]["here"] and guest.players["p1"]["here"]), "lobby: somebody else comes")
	host.leave()
	ok(await _until(func() -> bool: return why.size() == 1), "lobby: the guest sees the host leave")
	eq(why, [EnetTransport.LOST], "lobby: and why")
	_lobbies.clear()


# ── Two programs ──────────────────────────────────────────────────────────────

func _open_menu() -> OnlineScreen:
	Screens.stage = Node.new()
	add_child(Screens.stage)
	Screens.home(get_tree())
	await _until(func() -> bool: return Screens.stage.get_child_count() == 1)
	_pt = Screens.stage.get_child(0)   # the menu, then the table: see _follow()
	await _shoot("menu")
	_press("Online Game")
	return _pt._page


# The game started: the table took the menu's place.
func _follow() -> void:
	ok(await _until(func() -> bool: return Screens.stage.get_child_count() == 1 \
			and "_client" in Screens.stage.get_child(0) and Screens.stage.get_child(0)._client != null, 15000), "the table opens")
	_pt = Screens.stage.get_child(0)


func _button(text: String) -> Button:
	for b: Button in _pt.find_children("*", "Button", true, false):
		if b.text == text and b.is_visible_in_tree() and not b.disabled:
			return b
	return null


func _press(text: String) -> void:
	var b := _button(text)
	ok(b != null, "there is a button \"%s\"" % text)
	if b:
		b.pressed.emit()


func _pick_deck(screen: OnlineScreen, n: int) -> void:
	if _ai == "guest":   # two hunters: cheap instants on both sides
		n = screen._deck_ids.find("horde_hunter_senzir_beastwalker" if _who == "host" else "alliance_hunter_elendril")
	if _robots >= 0:
		n = (_robots if _who == "host" else _robots * 5 + 2) % screen._deck_ids.size()
	screen._deck_opt.selected = n
	screen._deck_opt.item_selected.emit(n)


# "Ready", and what it asks when an AI plays.
func _say_ready(screen: OnlineScreen) -> void:
	_press("Ready")
	if _ai == "":
		ok(not is_instance_valid(screen._confirm), "two humans: no question")
		return
	var me: String = screen.lobby.me
	await get_tree().create_timer(0.5).timeout   # nobody clicks in the same instant
	ok(is_instance_valid(screen._confirm) and screen._confirm.visible, "an AI plays: are we sure?")
	ok(not screen.lobby.players[me]["ready"], "not ready until we are")
	await _shoot("confirm")
	if not is_instance_valid(screen._confirm):
		return
	screen._confirm.get_cancel_button().pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	ok(not screen.lobby.players[me]["ready"], "no: still not ready")
	_press("Ready")
	await get_tree().create_timer(0.5).timeout
	screen._confirm.get_ok_button().pressed.emit()


func _pick_ai(screen: OnlineScreen, n: int) -> void:
	screen._player_opt.selected = n
	screen._player_opt.item_selected.emit(n)


func _shoot(step: String) -> void:
	if _shots == "":
		return
	for i in 10:
		await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/%s_%s.png" % [_shots, _who, step])


func _be_the_host(guest_leaves: bool) -> void:
	OnlineScreen.port = 0
	var screen := await _open_menu()
	await _shoot("choices")
	_pick_deck(screen, 3)
	_press("Host a game")
	await _shoot("waiting")
	ok(_button("Ready") == null, "nobody to be ready with yet")
	var args := ["--path", ProjectSettings.globalize_path("res://"),
			"res://testing/headless/test_online.tscn", "--", "--guest=%d" % screen.lobby.transport.port]
	if _shots == "":
		args.push_front("--headless")
	else:
		args.append("--shots=" + _shots)
	if guest_leaves:
		args.append("--guest_leaves")
	if _ai != "":
		args.append_array(["--ai=" + _ai, "--turns=%d" % _rounds])
	if _robots >= 0:
		args.append("--robots=%d" % _robots)
	if _ai == "both":
		_pick_ai(screen, 2)
	var pid := OS.create_process(OS.get_executable_path(), args)
	ok(await _until(func() -> bool: return screen.lobby.players["p2"]["ready"], 30000), "the guest is ready")
	await _shoot("guest_ready")
	await _say_ready(screen)
	if _robots >= 0:
		await _play_as_robot("p1")
	elif _ai == "":
		await _reach_turn_one("p1", guest_leaves)
	else:
		await _play_with_ai("p1")
	if guest_leaves:
		await _see_them_leave()
	else:
		await get_tree().create_timer(1.0).timeout   # the guest looks at their board
		_pt.queue_free()
	ok(await _until(func() -> bool: return not OS.is_process_running(pid), 20000), "the guest's program closed")
	eq(OS.get_process_exit_code(pid), 0, "the guest saw what they should")


func _be_the_guest(port: int, leaves: bool) -> void:
	OnlineScreen.port = port
	var screen := await _open_menu()
	screen._address_edit.text = "my friend's house"
	_press("Join")
	ok(screen.lobby == null and "address" in screen._status.text, "that is no address")
	await _shoot("bad_address")
	screen._address_edit.text = HERE
	_pick_deck(screen, 1)
	_press("Join")
	ok(await _until(func() -> bool: return _button("Ready") != null), "we are in")
	_pick_deck(screen, 6)
	var hero := DeckManager.load_deck(screen._deck_ids[screen._deck_opt.selected]).hero_card_def_id
	ok(await _until(func() -> bool: return screen.lobby.players["p2"]["hero"] == hero), "the host knows our deck")
	if _ai != "":
		_pick_ai(screen, 1)
		var known := func() -> bool:
			var seats: Dictionary = screen.lobby.players
			return seats["p2"]["ai"] == "ai_generic" and (seats["p1"]["ai"] != "") == (_ai == "both")
		ok(await _until(known), "the host knows who plays")
	await _say_ready(screen)
	if _robots >= 0:
		await _play_as_robot("p2")
		_pt.queue_free()
		return
	if _ai == "":
		await _reach_turn_one("p2", not leaves)
	else:
		await _play_with_ai("p2")
		if _ai == "both":
			_pt.queue_free()
			return
	if leaves:
		await get_tree().create_timer(1.0).timeout
		_pt.queue_free()
		await get_tree().process_frame
	else:
		await _see_them_leave()


# The board opens by itself; answer the mulligan when our turn comes: the host
# keeps, the guest draws again; the other way round when the guest leaves.
func _reach_turn_one(me: String, redraws: bool) -> void:
	await _follow()
	ok(await _until(func() -> bool: return _pt._client != null and _pt._client.phase != "setup"), "the board opens")
	await _shoot("board")
	var other := "p2" if me == "p1" else "p1"
	eq([_pt._local_player, _pt._client.seats, _pt._hotseat], [me, [me], false], "seated")
	eq(_pt._host != null, me == "p1", "hosted at p1's")
	if me == _pt._client.state.next_player(_pt._state.first_player) and not _pt._mulligan_panel.visible:
		ok(await _until(func() -> bool: return "your opponent to keep" in _pt._pass_btn.text), "told who decides first")
	ok(await _until(func() -> bool: return _pt._mulligan_panel.visible, 15000), "asked about the mulligan")
	await _shoot("mulligan")
	(_pt._mulligan_btn if redraws else _pt._mulligan_ready_btn).pressed.emit()
	if redraws:
		ok(await _until(func() -> bool: return _pt._mulligan_awaiting_ack, 15000), "a new hand is shown")
		_pt._mulligan_ready_btn.pressed.emit()
	var begun := func() -> bool:
		return _pt._client.phase == "playing" and _pt._state.turn_number == 1 and not _pt._mulligan_panel.visible
	ok(await _until(begun, 15000), "turn 1 begins")
	await _until(func() -> bool: return false, 2500)   # cards settle
	await _shoot("turn_one")
	for pid in [me, other]:
		var hand: Array = _pt._state.zones[pid + "_hand"].card_ids
		var faces: int = hand.filter(func(id: String) -> bool: return _pt._renderer.card_nodes[id].has_face()).size()
		eq([hand.size(), faces, _pt._renderer._zone_cards[pid + "_hand"].size()], [7, 7 if pid == me else 0, 7],
				"the hand of %s: held, face up, drawn" % pid)


# A whole game between two people, one per program. It may be long; it may not stop.
func _play_as_robot(me: String) -> void:
	await _follow()
	ok(await _until(func() -> bool: return _pt._client != null and _pt._client.phase != "setup", 15000), "the board opens")
	GameTiming.animation_speed = 0.0
	Engine.time_scale = 20.0
	var robot := RobotPlayer.new()
	robot.dice.seed = _robots * 2 + int(_who == "guest")
	add_child(robot)
	robot.start_watching()
	var other := "p2" if me == "p1" else "p1"
	var why := ""
	while not _pt._game_over and not _pt._client.lost and why == "":
		await get_tree().process_frame
		why = robot.stuck(_pt)
		if not robot.acting and not _pt._client.busy:
			robot.act(_pt)
		if not _pt._state.zones[other + "_hand"].card_ids.all(func(id: String) -> bool: return MatchView.is_unnamed(id)):
			why = "the other hand is shown"
	var c: MatchClient = _pt._client
	ok(_pt._game_over, "robots: to the end (turn %d, %d moves)" % [_pt._state.turn_number, c._look["moves"]])
	if not _pt._game_over:
		print("  %s: %s, lost=%s, waiting for %s, open=%s, phase=%s, button=%s, keys=%s, choice=%s, protect=%s, drain=%s, ambush=%s, acting=%s, busy=%s, expecting=%s, inbox=%d, error=%s, ready=%s" % [
				_who, why, c.lost, c.waiting_for(), DecisionRequests.open_kind(_pt._state), _pt._state.phase, _pt._pass_state(), _pt._key_owner(),
				_pt._choice_ui_open(), _pt._in_protect_mode, _pt._draining, _pt._in_ambush_mode, robot.acting, c.busy, c.expecting,
				c._inbox.size(), c.last_error, _pt._host._ready if _pt._host else ""])
	print("  %s: turn %d, %d moves, answered %s" % [_who, _pt._state.turn_number, c._look["moves"], robot.seen])


# What a human does with priority: an instant in every combat window if there is
# one to play, else the generic AI's idea, else pass.
func _human_move(me: String) -> void:
	var st: GameState = _pt._state
	var action: PendingAction = null
	if (st.combat_attack_window or st.combat_defend_window) and st.pending_actions.is_empty():
		action = _instant(me)
	if action == null:
		action = _brain.decide_action(st, _db, me)
	if action == null:
		var event := InputEventKey.new()
		event.keycode = KEY_SPACE
		event.ctrl_pressed = _pt._pass_state().key == "Ctrl+Space"
		event.pressed = true
		get_viewport().push_input(event)
		return
	if st.combat_defend_window or st.combat_attack_window:
		_instants += 1
	var events: Array[GameEvent] = await _pt._router._submit(action)
	if not events.is_empty():
		EventBus.emit_events(events)
		await _pt._router._pass_own_proposal(action)


func _instant(me: String) -> PendingAction:
	var st: GameState = _pt._state
	for id: String in st.zones[me + "_hand"].card_ids:
		if not _db.get_def(st.get_card(id).card_def_id).is_instant:
			continue
		for target: String in ["", st.combat_defender, st.combat_attacker]:
			var action := PendingAction.make("play_instant", me,
					{"card_id": id, "target_id": target} if target != "" else {"card_id": id})
			if StackResolver.can_submit(st, action, _db):
				return action
	return null


# The AI's seats play by themselves; the human one keeps their hand, passes
# and discards down to seven.
func _play_with_ai(me: String) -> void:
	await _follow()
	var opened := await _until(func() -> bool: return _pt._client != null and _pt._client.phase != "setup", 15000)
	ok(opened, "the board opens")
	if not opened:
		return
	if _ai == "both":
		GameTiming.animation_speed = 0.0
		Engine.time_scale = 20.0
	var human := me == "p1" and _ai == "guest"
	eq([_pt._type_of(me) == "human", _pt._renderer._perspective_player], [human, me], "who sits here")
	var last_turn := 100 if _ai == "both" else _rounds
	var seen := {"moves": -1, "at": 0}
	var over := func() -> bool:
		if _pt._client._look["moves"] != seen["moves"]:
			seen["moves"] = _pt._client._look["moves"]
			seen["at"] = Time.get_ticks_msec()
		elif Time.get_ticks_msec() - seen["at"] > STALL_MSEC:
			return true
		if human and _pt._mulligan_panel.visible:
			_pt._mulligan_ready_btn.pressed.emit()
		elif human and _pt._client.phase == "playing" and _pt._client.waiting_for() == me and not _pt._draining \
				and Time.get_ticks_msec() - seen["at"] > THINKING_MSEC:   # the other side waits meanwhile
			if DecisionRequests.open_kind(_pt._state) == "choose_discard":
				_pt._router.handle_card_click(_pt._state.zones[me + "_hand"].card_ids[0])
				return false
			if DecisionRequests.is_blocked(_pt._state):
				seen["asked"] = true   # a choice on screen: more than this player can do
				return true
			_human_move(me)
		ok(human or not _pt._mulligan_panel.visible, "an AI's seat asks us nothing")
		return _pt._game_over or _pt._client.lost or _pt._state.turn_number >= last_turn
	ok(await _until(over, 120000) and Time.get_ticks_msec() - seen["at"] < STALL_MSEC, "the game goes on (turn %d, %s)" % [_pt._state.turn_number, _pt._client.waiting_for()])
	if Time.get_ticks_msec() - seen["at"] >= STALL_MSEC:
		var st: GameState = _pt._state
		print("  waiting for %s, timer=%s hold=%s ready=%s chain=%s" % [_pt._client.waiting_for(), _pt._ai_timer.time_left,
				_pt._on_hold(), _pt._host._ready if _pt._host else "", st.pending_actions.map(func(a: PendingAction) -> Array: return [a.action_type, a.source_player])])
		print("  stuck: %s, open=%s, asked=%s, combat=%s/%s, chain=%d, button=%s, keys=%s, choice=%s, protect=%s, drain=%s, ambush=%s, busy=%s, inbox=%d, error=%s" % [
				st.phase, DecisionRequests.open_kind(st), _pt._client.request(), st.combat_attack_window, st.combat_defend_window,
				st.pending_actions.size(), _pt._pass_state(), _pt._key_owner(), _pt._choice_ui_open(), _pt._in_protect_mode,
				_pt._draining, _pt._in_ambush_mode, _pt._client.busy, _pt._client._inbox.size(), _pt._client.last_error])
	await _shoot("later")
	var other := "p2" if me == "p1" else "p1"
	ok(_pt._state.zones[other + "_hand"].card_ids.all(func(id: String) -> bool: return MatchView.is_unnamed(id)),
			"the other hand stays hidden")
	if human:
		print("  instants in combat: %d, turn %d" % [_instants, _pt._state.turn_number])
	if _ai == "both":
		ok(_pt._game_over, "to the end")


func _see_them_leave() -> void:
	var told := func() -> bool:
		return _pt.get_children().any(func(c: Node) -> bool: return c is AcceptDialog and c.visible)
	ok(await _until(told, 20000), "told that the other one left")
	await _shoot("left")
	_pt.queue_free()
	await get_tree().process_frame
