extends Node

# Meeting for an online game (network plan A10-2): the lobby alone, then the real
# screens of two programs, from the menu to the end of the mulligans.
#
#   --                  the lobby, then two programs; the host leaves at the end
#   -- --guest_leaves   the same, but the guest leaves
#   -- --shots=DIR      and pictures of every step (not with --headless)
#   -- --guest=PORT     the second program (started by this one)

const HERE := "127.0.0.1"   # never open to the network, so no firewall question

var _pass := 0
var _fail := 0
var _db: CardDatabase
var _lobbies: Array = []
var _shots := ""
var _who := "host"
var _pt: Node


func _ready() -> void:
	var guest_port := 0
	var guest_leaves := false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--guest="):
			guest_port = int(arg.get_slice("=", 1))
			_who = "guest"
		elif arg.begins_with("--shots="):
			_shots = arg.get_slice("=", 1)
		elif arg == "--guest_leaves":
			guest_leaves = true
	GameTiming.animation_speed = 0.0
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
	eq([host.players["p2"], host.problem], [{"here": true, "hero": "", "ready": false}, ""], "lobby: and never ready")
	for junk: Dictionary in [{}, {"hero": 3, "cards": {}}, {"hero": "x", "cards": []}, {"hero": "x", "cards": {4: 1}},
			{"hero": "x", "cards": {"a": -1}}, {"hero": "x", "cards": {"a": "2"}}, {"hero": "x", "cards": {"a": 1 << 40}},
			{"hero": "nobody", "cards": {"nothing": 60}, "ready": [1]}]:
		guest.transport.send(MatchTransport.HOST, junk.merged({"type": "seat", "ready": true}))
	guest.transport.send(MatchTransport.HOST, {"type": "lobby", "players": 1})
	guest.transport.send(MatchTransport.HOST, {"type": "command", "n": 1, "command": {}})
	guest.set_deck(_deck(1))
	ok(await _until(func() -> bool: return host.players["p2"]["hero"] != "" and guest.problem == ""),
			"lobby: junk changes nothing, a good deck still gets in")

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
	_pt = load("res://playtest.tscn").instantiate()
	add_child(_pt)
	await get_tree().process_frame
	await _shoot("menu")
	_press("Play online")
	return _pt.get_children().filter(func(c: Node) -> bool: return c is OnlineScreen).front()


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
	screen._deck_opt.selected = n
	screen._deck_opt.item_selected.emit(n)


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
	var pid := OS.create_process(OS.get_executable_path(), args)
	ok(await _until(func() -> bool: return screen.lobby.players["p2"]["ready"], 30000), "the guest is ready")
	await _shoot("guest_ready")
	_press("Ready")
	await _reach_turn_one("p1")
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
	var hero := DeckManager.load_deck(screen._deck_ids[6]).hero_card_def_id
	ok(await _until(func() -> bool: return screen.lobby.players["p2"]["hero"] == hero), "the host knows our deck")
	_press("Ready")
	await _reach_turn_one("p2")
	if leaves:
		await get_tree().create_timer(1.0).timeout
		_pt.queue_free()
		await get_tree().process_frame
	else:
		await _see_them_leave()


# The board opens by itself; answer the mulligan when our turn comes: the host
# keeps, the guest draws again.
func _reach_turn_one(me: String) -> void:
	ok(await _until(func() -> bool: return _pt._client != null and _pt._client.phase != "setup"), "the board opens")
	await _shoot("board")
	var other := "p2" if me == "p1" else "p1"
	eq([_pt._local_player, _pt._client.seats, _pt._hotseat], [me, [me], false], "seated")
	eq([_pt._host != null, _pt._menu_layer.visible], [me == "p1", false], "hosted at p1's")
	ok(await _until(func() -> bool: return _pt._mulligan_panel.visible, 15000), "asked about the mulligan")
	await _shoot("mulligan")
	(_pt._mulligan_ready_btn if me == "p1" else _pt._mulligan_btn).pressed.emit()
	if me == "p2":
		ok(await _until(func() -> bool: return _pt._mulligan_awaiting_ack, 15000), "a new hand is shown")
		_pt._mulligan_ready_btn.pressed.emit()
	var begun := func() -> bool:
		return _pt._client.phase == "playing" and _pt._state.turn_number == 1 and not _pt._mulligan_panel.visible
	ok(await _until(begun, 15000), "turn 1 begins")
	await _until(func() -> bool: return false, 500)   # cards settle
	await _shoot("turn_one")
	for pid in [me, other]:
		var hand: Array = _pt._state.zones[pid + "_hand"].card_ids
		var faces: int = hand.filter(func(id: String) -> bool: return _pt._renderer.card_nodes[id].has_face()).size()
		eq([hand.size(), faces], [7, 7 if pid == me else 0], "the hand of %s" % pid)


func _see_them_leave() -> void:
	var told := func() -> bool:
		return _pt.get_children().any(func(c: Node) -> bool: return c is AcceptDialog and c.visible)
	ok(await _until(told, 20000), "told that the other one left")
	await _shoot("left")
	_pt.queue_free()
	await get_tree().process_frame
