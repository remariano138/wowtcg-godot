extends Node

# Real connections on this computer (network plan A10): who gets in, what is
# turned away, and whole games between programs that share nothing but the wire.
#
#   -- --games=0:1     the checks, then game 0 with both guests in this program
#   -- --programs      the checks, then a game against a second program
#   -- --guest=PORT    that second program (started by the one above)

const HERE := "127.0.0.1"   # never open to the network, so no firewall question

var _pass := 0
var _fail := 0
var _db: CardDatabase
var _open: Array = []   # transports to keep running


func _ready() -> void:
	_db = CardDatabase.new()
	_db.load_all()
	var first := 0
	var count := 1
	var programs := false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--games="):
			first = int(arg.get_slice("=", 1).get_slice(":", 0))
			count = int(arg.get_slice("=", 1).get_slice(":", 1))
		elif arg == "--programs":
			programs = true
		elif arg.begins_with("--guest="):
			await _be_the_guest(int(arg.get_slice("=", 1)))
			return
	_test_packing()
	_test_garbled_moves()
	await _test_crossed_answers()
	for g in range(first * 2, first * 2 + 2):
		_test_odd_moves(g)
	await _test_door()
	await _test_lost()
	if programs:
		await _play_two_programs()
	else:
		for g in range(first, first + count):
			await _play_together(g)
	print("\n=== Results: %d passed  %d failed ===" % [_pass, _fail])
	get_tree().quit(1 if _fail > 0 else 0)


func _process(_delta: float) -> void:
	for t: MatchTransport in _open.duplicate():
		t.poll()


func ok(cond: bool, label: String) -> void:
	_pass += 1 if cond else 0
	_fail += 0 if cond else 1
	if not cond:
		print("  FAIL  ", label)


func eq(got: Variant, want: Variant, label: String) -> void:
	ok(got == want, "%s: got %s, want %s" % [label, got, want])


# Let the connections run until `done`, for at most `msec`.
func _until(done: Callable, msec: int = 3000) -> bool:
	var end := Time.get_ticks_msec() + msec
	while not done.call():
		if Time.get_ticks_msec() > end:
			return false
		await get_tree().process_frame
	return true


func _host(guests: int = 1) -> EnetTransport:
	var t := EnetTransport.host(0, guests, HERE)
	_open.append(t)
	return t


# [transport, log]: what happens at that end goes in the log.
func _guest(port: int) -> Array:
	var t := EnetTransport.join(HERE, port)
	_open.append(t)
	return [t, _log_of(t)]


func _log_of(t: MatchTransport) -> Array:
	var events := []
	t.joined.connect(func(p: int) -> void: events.append(["joined", p]))
	t.left.connect(func(p: int) -> void: events.append(["left", p]))
	t.received.connect(func(p: int, m: Dictionary) -> void: events.append(["received", p, m]))
	return events


func _close_all() -> void:
	for t: MatchTransport in _open:
		t.close()
	_open.clear()


func _session(g: int) -> MatchSession:
	var decks: Array = DeckManager.get_available_decks().all()
	return MatchSession.create(_db, [
		{"id": "p1", "deck": DeckManager.get_runtime_deck(decks[g % decks.size()])},
		{"id": "p2", "deck": DeckManager.get_runtime_deck(decks[(g * 5 + 2) % decks.size()])},
	], 500 + g)


# ── Messages ──────────────────────────────────────────────────────────────────

func _test_packing() -> void:
	var message := {"type": "x", "n": 3, "list": ["#1", 2, null, true], "in": {"a": [1.5]}}
	var bytes := EnetTransport.pack(message)
	eq(EnetTransport.unpack(bytes, 1000), message, "packing: there and back")
	eq(EnetTransport.unpack(bytes, 20), null, "packing: too big")
	var bomb := EnetTransport.pack({"a": "a".repeat(100000)})
	ok(bomb.size() < 1000, "packing: a small packet can hold a lot")
	eq(EnetTransport.unpack(bomb, 1 << 16), null, "packing: and is not opened")
	bomb.encode_u32(0, 50)
	eq(EnetTransport.unpack(bomb, 1 << 16), null, "packing: even when it lies about it")
	for junk: PackedByteArray in [PackedByteArray(), PackedByteArray([1, 2, 3]),
			"GET / HTTP/1.1\r\n\r\n".to_utf8_buffer(), bytes.slice(0, 7)]:
		eq(EnetTransport.unpack(junk, 1000), null, "packing: junk")
	eq(GameVersion.difference(GameVersion.mine().duplicate()), "", "version: the same")
	for other in [null, 3, {}, {"protocol": "1"}]:
		eq(GameVersion.difference(other), GameVersion.OTHER_GAME, "version: %s" % [other])
	var cards := GameVersion.mine().duplicate()
	cards["cards"] = "another list"
	eq(GameVersion.difference(cards), GameVersion.OTHER_CARDS, "version: other cards")


# Two seats each owe an answer, and both answer before hearing from the other.
func _test_crossed_answers() -> void:
	for late in ["p1", "p2"]:
		var s := _session(2)
		var wire := LoopbackTransport.new()
		var host := MatchHost.open(s, wire)
		var screens := {"p1": MatchClient.open_local(host, ["p1"]), "p2": MatchClient.open_local(host, ["p2"])}
		host.start("p1")
		s.apply(MatchCommand.make("mulligan", "p1", false))
		s.apply(MatchCommand.make("mulligan", "p2", false))
		var st := s.state
		st.pending_gy_return_player = "p2"
		st.pending_gy_return_card_id = st.zones["p2_deck"].card_ids[0]
		st.pending_discard_player = "p1"
		st.pending_discard_count = 1
		host._update_all()
		for c: MatchClient in screens.values():
			while not c._inbox.is_empty():
				await c.next()
		wire.delay = 3
		var answers := {
			"p1": MatchCommand.make("choose_discard", "p1", screens["p1"].state.zones["p1_hand"].card_ids[0]),
			"p2": MatchCommand.make("choose_gy_return", "p2", false)}
		var got := {}
		var answer := func(pid: String) -> void: got[pid] = await screens[pid].apply(answers[pid])
		var first := "p2" if late == "p1" else "p1"
		var waited := []
		var wait := func() -> void: waited.append(await screens["p1"].next())
		wait.call()   # p1's screen shows p2 thinking, meanwhile p1 answers too
		answer.call(first)
		answer.call(late)
		for i in 20:
			host.poll()
			for c: MatchClient in screens.values():
				c.poll()
		eq([s.last_error, st.pending_gy_return_player, st.pending_discard_count], ["", "", 0], "crossed: both answers count")
		eq(waited, [[]], "crossed: the wait gives way to the answer")
		for pid: String in screens:
			var c: MatchClient = screens[pid]
			ok(got.has(pid) and not got[pid].is_empty() and c.last_error == "", "crossed: %s is answered (%s late)" % [pid, late])
			if c._inbox.size() > 0:
				await c.next()
			eq([c._look["moves"], c.state.pending_discard_count, c.busy], [s.command_log.size(), 0, false],
					"crossed: %s's screen is up to date" % pid)
		# A second answer to a question already closed is still refused.
		var again := MatchCommand.make("choose_gy_return", "p2", false)
		again.seq = 0
		s.apply(again)
		ok(s.last_error != "", "crossed: once is enough")


# Moves with anything in place of what belongs there: all refused, none played,
# and the log must hold no script error.
func _test_garbled_moves() -> void:
	var s := _session(1)
	var host := MatchHost.open(s, LoopbackTransport.new())
	var guest := MatchClient.open_local(host, ["p1"])
	host.start("p1")
	s.apply(MatchCommand.make("mulligan", "p1", false))
	s.apply(MatchCommand.make("mulligan", "p2", false))
	while s.state.phase != "action":
		s.apply(MatchCommand.make("pass_priority", s.waiting_for()))
	var before := JSON.stringify(s.state.to_dict())
	var answers := []
	var junk := [null, true, -1, 7, 1.5, "", "#9999", "p1_deck_3", [], [[]], [3], ["#1", null], {}, {"a": 1},
			{4: 5}, Vector2.ONE, PackedByteArray([1]), [[[[[[[[1]]]]]]]], {"~o": "GameState"}]
	var types := ["play_ally", "play_equipment", "play_ability", "play_instant", "place_resource",
			"propose_combat", "use_quest", "activate_power", "use_ally_power", "choose_enter_play_target", "?"]
	var sent := 0
	var tell := func(command: Variant) -> void:
		guest.transport.send(MatchTransport.HOST, {"type": "command", "n": 1, "command": command})
		if answers.back() != "refused":
			print("  accepted: ", command)
	guest.transport.received.connect(func(_p: int, m: Dictionary) -> void: answers.append(m["type"]))
	for bad in junk:
		for field in ["kind", "player_id", "value", "seq"]:
			var command := {"kind": "submit_action", "player_id": "p1", "value": null, "seq": -1}
			command[field] = bad
			tell.call(command)
			sent += 1
		for kind: String in MatchCommands.DECISIONS.keys() + ["mulligan", "retract"]:
			tell.call({"kind": kind, "player_id": "p1", "value": bad, "seq": -1})
			sent += 1
		for type in types:
			tell.call({"kind": "submit_action", "value": {"action_type": type, "params": bad}})
			sent += 1
			for key: String in MatchSession.ACTION_PARAMS.keys() + ["_from_zone", "args", "?"]:
				tell.call({"kind": "submit_action", "value": {"action_type": type, "params": {key: bad}}})
				sent += 1
	eq(answers.size(), sent, "garbled: every one is answered")
	ok(answers.all(func(t: String) -> bool: return t == "refused"), "garbled: every one is refused")
	eq(JSON.stringify(s.state.to_dict()), before, "garbled: nothing moved (%d tries)" % sent)


# Moves made of the right kinds of things, picked at random: real cards in roles
# that aren't theirs. Some are legal; the others must be refused without a script
# error, and what was played must still be a sound game.
func _test_odd_moves(g: int) -> void:
	var s := _session(10 + g)
	var host := MatchHost.open(s, LoopbackTransport.new())
	var guest := MatchClient.open_local(host, ["p1", "p2"])
	host.start()
	var dice := RandomNumberGenerator.new()
	dice.seed = g
	var brain := GenericAI.new()
	var types := ["play_ally", "play_equipment", "play_ability", "play_instant", "place_resource",
			"propose_combat", "use_quest", "activate_power", "use_ally_power", "choose_enter_play_target"]
	var odd := 0
	for turn in 220:
		if s.phase == "game_over":
			break
		var pid := s.waiting_for()
		var names: Array = ["", "p1", "chain", "?p1_deck:0"]
		for zone: String in guest.state.zones:   # decks would drown the rest
			if not zone.ends_with("_deck"):
				names.append_array(guest.state.zones[zone].card_ids)
		var pick := func() -> String: return names[dice.randi() % names.size()]
		for _i in 25:
			var params := {}
			for key: String in MatchSession.ACTION_PARAMS:
				if dice.randf() < (0.8 if key in ["card_id", "target_id"] else 0.15):
					match MatchSession.ACTION_PARAMS[key]:
						TYPE_STRING: params[key] = pick.call()
						TYPE_INT: params[key] = dice.randi_range(0, 30)
						TYPE_BOOL: params[key] = dice.randf() < 0.5
						TYPE_ARRAY: params[key] = range(dice.randi() % 4) if key == "modes" \
								else range(dice.randi() % 4).map(func(_n: int) -> String: return pick.call())
			var cmd := {"kind": "submit_action", "player_id": pid, "seq": -1,
					"value": {"action_type": types[dice.randi() % types.size()], "params": params}}
			if dice.randf() < 0.3:
				var kind: String = guest.request().kind if guest.request() else MatchCommands.DECISIONS.keys()[
						dice.randi() % MatchCommands.DECISIONS.size()]
				cmd["kind"] = kind
				cmd["value"] = [pick.call(), dice.randf() < 0.5, [pick.call(), pick.call()], null][dice.randi() % 4]
			var before := s.command_log.size()
			guest.transport.send(MatchTransport.HOST, {"type": "command", "n": 1, "command": cmd})
			odd += s.command_log.size() - before
			while not guest._inbox.is_empty():
				guest._take()
			pid = s.waiting_for()
		if s.phase == "game_over":
			break
		# A sensible move now and then, to get somewhere.
		var sensible: MatchCommand
		if s.phase == "mulligan":
			sensible = MatchCommand.make("mulligan", pid, false)
		elif s.request():
			sensible = AISeat.answer(s.state, _db, brain, s.request())
		else:
			var action := brain.decide_action(s.state, _db, pid)
			sensible = MatchCommand.make("pass_priority", pid) if action == null else MatchCommand.make(
					"submit_action", pid, {"action_type": action.action_type, "params": action.params})
		s.apply(sensible)
		if s.last_error != "":
			ok(false, "odd moves %d: %s" % [g, s.last_error])
			break
		host._update_all()
		guest._take()
	var again := MatchSession.replay(_db, s.record())
	var states := [again.state.to_dict(), s.state.to_dict()]
	for d: Dictionary in states:
		d.erase("ai_rng_state")   # nobody thinks in a replay
	ok(odd > 0 and again.last_error == "" and JSON.stringify(states[0]) == JSON.stringify(states[1]),
		"odd moves %d: replays the same, %d of them played, turn %d %s" % [g, odd, s.state.turn_number, again.last_error])
	print("  odd moves %d: %d played, turn %d" % [g, odd, s.state.turn_number])


# ── Who gets in ───────────────────────────────────────────────────────────────

func _test_door() -> void:
	var host := _host()
	var seen := _log_of(host)
	var a := _guest(host.port)
	ok(await _until(func() -> bool: return seen.size() == 1 and a[1].size() == 1), "door: a guest gets in")
	eq([seen[0][0], a[1]], ["joined", [["joined", MatchTransport.HOST]]], "door: both know")
	var id: int = seen[0][1]
	host.send(id, {"type": "big", "text": "é".repeat(200000)})
	a[0].send(MatchTransport.HOST, {"type": "small"})
	ok(await _until(func() -> bool: return seen.size() == 2 and a[1].size() == 2), "door: messages pass")
	eq([seen[1], a[1][1][2]["text"].length()], [["received", id, {"type": "small"}], 200000], "door: whole")

	var b := _guest(host.port)
	ok(await _until(func() -> bool: return b[1].size() == 1), "door: a guest too many hears back")
	eq([b[1], b[0].reason], [[["left", 1]], EnetTransport.FULL], "door: it's full")

	# Another version of the game.
	var real := GameVersion.mine().duplicate()
	var room := _host()
	var room_log := _log_of(room)
	var c := _guest(room.port)
	GameVersion._mine["cards"] = "other"
	await get_tree().process_frame
	var hello_sent := await _until(func() -> bool: return c[0]._links[1].enet.get_state() == ENetPacketPeer.STATE_CONNECTED)
	GameVersion._mine = real
	ok(hello_sent and await _until(func() -> bool: return c[1].size() == 1), "door: other cards, refused")
	eq([c[0].reason, room_log], [GameVersion.OTHER_CARDS, []], "door: and told why")

	# Somebody who is not our game at all.
	var stranger := ENetConnection.new()
	stranger.create_host(1, 1)
	var line := stranger.connect_to_host(HERE, room.port, 1)
	await _until(func() -> bool:
		stranger.service(0)
		return line.get_state() == ENetPacketPeer.STATE_CONNECTED)
	line.send(0, "hello?".to_utf8_buffer(), ENetPacketPeer.FLAG_RELIABLE)
	ok(await _until(func() -> bool:
		stranger.service(0)
		return line.get_state() == ENetPacketPeer.STATE_DISCONNECTED), "door: a stranger is thrown out")
	eq([room_log, room._links.size()], [[], 0], "door: and nobody noticed")
	stranger.destroy()

	# One that floods.
	var d := _guest(room.port)
	await _until(func() -> bool: return d[1].size() == 1)
	for _i in EnetTransport.MAX_MESSAGES * 3:
		d[0].send(MatchTransport.HOST, {"type": "ready"})
	ok(await _until(func() -> bool: return d[1].size() == 2), "door: one that floods is thrown out")
	ok(room_log.size() <= EnetTransport.MAX_MESSAGES * 2 + 3, "door: before long")
	_close_all()


func _test_lost() -> void:
	# Nobody at that address.
	var free := _host()
	var port := free.port
	_close_all()
	var a := _guest(port)
	var from := Time.get_ticks_msec()
	ok(await _until(func() -> bool: return a[1].size() == 1, 8000), "lost: nobody there, we hear about it")
	eq(a[0].reason, EnetTransport.NO_ANSWER, "lost: and why")
	ok(Time.get_ticks_msec() - from < 7000, "lost: within a few seconds")
	_close_all()

	# The host leaves while a guest waits for the other player.
	var host := _host(2)
	var match_host := MatchHost.open(_session(3), host)
	var seen := _log_of(host)
	var guests := [_guest(host.port), _guest(host.port)]
	await _until(func() -> bool: return seen.size() == 2)
	var clients: Array = guests.map(func(g: Array) -> MatchClient: return MatchClient.open(g[0]))
	match_host.seat(seen[0][1], ["p1"])
	match_host.seat(seen[1][1], ["p2"])
	for c: MatchClient in clients:
		await c.next()   # the match before it starts
	match_host.start("p1")
	for c: MatchClient in clients:
		await c.next()
	var p2: MatchClient = clients[1] if "p2" in clients[1].seats else clients[0]
	var p1: MatchClient = clients[0] if p2 == clients[1] else clients[1]
	eq([p1.seats, p2.seats, p1.waiting_for()], [["p1"], ["p2"], "p1"], "lost: seated")
	var over := []
	var wait := func() -> void: over.append(await p2.next())
	wait.call()
	p1.transport.close()
	ok(await _until(func() -> bool: return seen.any(func(e: Array) -> bool: return e[0] == "left")), "lost: the host sees a guest leave")
	eq([match_host._views.size(), over], [1, []], "lost: the other one still waits")
	host.close()
	ok(await _until(func() -> bool: return over.size() == 1), "lost: until the host goes too")
	eq([over, p2.lost, await p2.apply(MatchCommand.make("pass_priority", "p2")), p2.last_error],
		[[[]], true, [], "lost"], "lost: then nothing hangs")
	_close_all()


# ── Whole games ───────────────────────────────────────────────────────────────

# Play one seat to the end from what its screen is told. Returns its moves.
func _play_seat(c: MatchClient, brain: BaseAI) -> int:
	var moves := 0
	while c.phase != "game_over" and not c.lost:
		var pid := c.waiting_for()
		if pid not in c.seats:
			await c.next()
			continue
		var cmd: MatchCommand
		if c.phase == "mulligan":
			cmd = MatchCommand.make("mulligan", pid, brain.wants_mulligan(c.state, _db, pid))
		elif c.request():
			cmd = AISeat.answer(c.state, _db, brain, c.request())
		else:
			var action := brain.decide_action(c.state, _db, pid)
			cmd = MatchCommand.make("pass_priority", pid) if action == null else MatchCommand.make(
					"submit_action", pid, {"action_type": action.action_type, "params": action.params})
		var events := await c.apply(cmd)
		if events.is_empty():
			print("  refused: ", pid, " ", cmd.kind, " ", cmd.value, " ", c.last_error)
			return -1
		moves += 1
	return moves


# A guest's whole life: get in, wait for the match, play it.
func _play_guest(port: int, out: Dictionary) -> void:
	var g := _guest(port)
	var c := MatchClient.open(g[0])
	await c.next()
	out["moves"] = await _play_seat(c, GenericAI.new())
	out["result"] = c._look.get("result")
	out["seats"] = c.seats


func _seat_all(host: EnetTransport, s: MatchSession, guests: int) -> MatchHost:
	var h := MatchHost.open(s, host)
	var ids := []
	host.joined.connect(func(p: int) -> void: ids.append(p))
	if not await _until(func() -> bool: return ids.size() == guests, 20000):
		return null
	for i in guests:
		h.seat(ids[i], ["p%d" % (i + 3 - guests)])
	return h


func _check_game(s: MatchSession, label: String) -> void:
	ok(s.phase == "game_over", "%s: played to the end (%d moves)" % [label, s.command_log.size()])
	var again := MatchSession.replay(_db, s.record())
	eq([again.last_error, again.result], ["", s.result], "%s: replays the same" % label)


func _play_together(g: int) -> void:
	var s := _session(g)
	var host := _host(2)
	var outs := [{}, {}]
	for out: Dictionary in outs:
		_play_guest(host.port, out)
	var h := await _seat_all(host, s, 2)
	ok(h != null, "game %d: both are in" % g)
	h.start()
	ok(await _until(func() -> bool: return outs.all(func(o: Dictionary) -> bool: return o.has("moves")), 90000),
		"game %d: both see the end" % g)
	for out: Dictionary in outs:
		ok(out.get("moves", -1) > 0 and out.get("result") == h._views.values()[0]._mask(s.result, s.state),
			"game %d: every move accepted, same result %s" % [g, out])
	_check_game(s, "game %d" % g)
	_close_all()


# The host's own screen is local, as it will be in a real game.
func _play_two_programs() -> void:
	var s := _session(4)
	var host := _host()
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path",
			ProjectSettings.globalize_path("res://"), "res://testing/headless/test_network.tscn",
			"--", "--guest=%d" % host.port])
	var h := await _seat_all(host, s, 1)
	ok(h != null, "two programs: the other one is in")
	if h == null:
		OS.kill(pid)
		return
	# This program's seat has no wire to go through here: MatchSession takes it.
	h.start()
	var brain := GenericAI.new()
	var view := s.open_view("p1")
	var end := Time.get_ticks_msec() + 90000
	while s.phase != "game_over" and Time.get_ticks_msec() < end:
		if s.waiting_for() != "p1":
			await get_tree().process_frame
			continue
		var r := s.request()
		var action: PendingAction = null if r or s.phase == "mulligan" else brain.decide_action(s.state, _db, "p1")
		var cmd := MatchCommand.make("mulligan", "p1", false) if s.phase == "mulligan" \
				else AISeat.answer(s.state, _db, brain, r) if r \
				else MatchCommand.make("pass_priority", "p1") if action == null \
				else MatchCommand.make("submit_action", "p1", {"action_type": action.action_type, "params": action.params})
		s.apply(cmd)
		if s.last_error != "":
			ok(false, "two programs: %s" % s.last_error)
			break
		h._update_all()
		view.outbox.clear()
	_check_game(s, "two programs")
	ok(await _until(func() -> bool: return h._views.is_empty(), 15000), "two programs: the guest left after the end")
	ok(await _until(func() -> bool: return not OS.is_process_running(pid), 15000), "two programs: it closed")
	eq(OS.get_process_exit_code(pid), 0, "two programs: and was happy with its game")
	_close_all()


func _be_the_guest(port: int) -> void:
	var out := {}
	await _play_guest(port, out)
	_close_all()
	get_tree().quit(0 if out["moves"] > 0 and out["result"] else 1)
