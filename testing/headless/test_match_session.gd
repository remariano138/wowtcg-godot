extends Node

# MatchSession suite (network plan A6): seeded randomness, command checking, and
# whole AI-vs-AI games with no scene, each then replayed from its record — seed
# and commands only — to the very same final state.

const FIRST_GAME := 0
const GAMES := 12

var _pass := 0
var _fail := 0
var _db: CardDatabase


func _ready() -> void:
	_db = CardDatabase.new()
	_db.load_all()
	_test_random()
	_test_no_global_random()
	_test_commands()
	_test_human_seat()
	_test_wrap_up()
	_test_codec()
	_test_snapshot_refused()
	_test_games()
	print("\n=== Results: %d passed  %d failed ===" % [_pass, _fail])
	get_tree().quit(1 if _fail > 0 else 0)


func ok(cond: bool, label: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("  FAIL  ", label)


func eq(a, b, label: String) -> void:
	ok(a == b, "%s (got %s, want %s)" % [label, a, b])


func _deck(i: int) -> Deck:
	var ids := DeckManager.get_available_decks().all()
	return DeckManager.get_runtime_deck(ids[i % ids.size()])


# ai1/ai2: null = human seat.
func _session(ai1: BaseAI, ai2: BaseAI, game_seed: int, d1 := 0, d2 := 1) -> MatchSession:
	return MatchSession.create(_db, [
		{"id": "p1", "deck": _deck(d1), "ai": ai1},
		{"id": "p2", "deck": _deck(d2), "ai": ai2},
	], game_seed)


# Past both mulligans, with p1 to act in their own action phase.
func _human_match(game_seed: int = 7) -> MatchSession:
	var s := _session(null, null, game_seed)
	s.start("p1")
	for pid in ["p1", "p2"]:
		s.apply(MatchCommand.make("mulligan", pid, false))
	for _i in 40:
		if s.state.phase == "action" and s.request() == null:
			break
		_answer_or_pass(s)
	return s


func _answer_or_pass(s: MatchSession) -> void:
	var r := s.request()
	if r == null:
		s.apply(MatchCommand.make("pass_priority", s.waiting_for()))
	elif r.can_decline():
		s.apply(r.decline())
	else:
		s.apply(r.answer(r.options.slice(0, r.min_picks) if r.is_list else r.options[0]))


func _print_of(state: GameState) -> String:
	return JSON.stringify(state.to_dict())


func _test_random() -> void:
	var a := _session(null, null, 42).state
	var b := _session(null, null, 42).state
	var c := _session(null, null, 43).state
	eq(_print_of(a), _print_of(b), "seed: same seed, same decks and hands")
	ok(_print_of(a) != _print_of(c), "seed: another seed deals differently")
	ok(_session(null, null, 0).state.game_seed != _session(null, null, 0).state.game_seed,
		"seed: 0 picks a new one each time")

	var items := range(60)
	a.shuffle(items)
	var sorted := items.duplicate()
	sorted.sort()
	ok(items != range(60) and sorted == range(60), "shuffle: reorders without losing a card")

	# The AI's draws don't shift the rules' ones.
	for _i in 5:
		a.ai_rng.randi()
	var after_ai := range(20)
	a.shuffle(after_ai)
	b.shuffle(range(60))
	var plain := range(20)
	b.shuffle(plain)
	eq(after_ai, plain, "streams: AI draws leave the shuffles alone")

	# Through real JSON text: a 64-bit state must not lose its low digits.
	var big := GameState.create_new(["p1", "p2"] as Array[String])
	big.seed_random(0x7ABCDEF012345677)
	big.rng.randi()
	var back := GameState.from_dict(JSON.parse_string(JSON.stringify(big.to_dict())))
	eq(back.game_seed, big.game_seed, "json: seed survives")
	eq(back.rng.randi(), big.rng.randi(), "json: the rules stream resumes where it was")
	eq(back.ai_rng.randi(), big.ai_rng.randi(), "json: the AI stream too")

	var firsts := {}
	for i in range(1, 30):
		var s := _session(null, null, i)
		s.start()
		firsts[s.state.first_player] = true
	eq(firsts.size(), 2, "first player: drawn from the seed, both seats possible")


# One stray Array.shuffle() or randi() and a seed no longer replays its game.
func _test_no_global_random() -> void:
	var re := RegEx.create_from_string("\\.shuffle\\(\\)|pick_random\\(|(^|[^.\\w])rand(i|f|i_range|f_range|fn)\\(")
	var files: Array[String] = ["res://game_logic/stack_resolver.gd",
		"res://game_logic/turn_manager.gd", "res://game_logic/game_manager.gd"]
	for dir in ["state", "actions", "ai", "session"]:
		for f in DirAccess.get_files_at("res://game_logic/" + dir):
			if f.ends_with(".gd"):
				files.append("res://game_logic/%s/%s" % [dir, f])
	ok(files.size() > 12, "no global random: files found")
	ok(re.search("x.shuffle()") != null and re.search("a = randi() % 2") != null
			and re.search("ai_rng.randi()") == null, "no global random: the pattern works")
	for path in files:
		var n := 0
		for line in FileAccess.get_file_as_string(path).split("\n"):
			n += 1
			# _init is where a match without a seed picks one.
			if re.search(line.get_slice("#", 0)) and "seed_random(((randi()" not in line:
				ok(false, "no global random: %s:%d" % [path, n])


func _refused(s: MatchSession, cmd: MatchCommand, label: String) -> void:
	var before := _print_of(s.state)
	var moves := s.command_log.size()
	var events := s.apply(cmd)
	ok(s.last_error != "" and events.is_empty(), "refused: %s" % label)
	ok(_print_of(s.state) == before and s.command_log.size() == moves,
		"refused without a trace: %s" % label)


func _test_commands() -> void:
	var s := _session(null, null, 7)
	_refused(s, MatchCommand.make("mulligan", "p1", false), "a command before the start")
	s.start("p1")
	eq(s.waiting_for(), "p1", "mulligan: first player decides first (101.2)")
	_refused(s, MatchCommand.make("mulligan", "p2", false), "mulligan out of turn")
	_refused(s, MatchCommand.make("mulligan", "p1", "yes"), "mulligan that isn't a bool")
	_refused(s, MatchCommand.make("pass_priority", "p1"), "pass during the mulligans")
	s.apply(MatchCommand.make("mulligan", "p1", true))
	eq(s.state.cards_in_zone("p1_hand").size(), 7, "mulligan: seven new cards")
	eq(s.waiting_for(), "p2", "mulligan: then the next seat")
	s.apply(MatchCommand.make("mulligan", "p2", false))
	eq(s.phase, "playing", "mulligan: the last answer starts the game")

	s = _human_match()
	eq([s.state.phase, s.waiting_for()], ["action", "p1"], "p1 reaches their action phase")
	_refused(s, MatchCommand.make("pass_priority", "p2"), "pass without priority")
	_refused(s, MatchCommand.make("mulligan", "p1", true), "mulligan during the game")
	_refused(s, MatchCommand.make("choose_strike", "p1", ""), "answer to a question nobody asked")
	_refused(s, MatchCommand.make("nonsense", "p1"), "unknown command")
	_refused(s, MatchCommand.make("submit_action", "p1", "play"), "malformed action")
	_refused(s, MatchCommand.make("retract", "p1"), "retract with an empty chain")

	var hand := s.state.cards_in_zone("p1_hand")
	var place := {"action_type": "place_resource",
			"params": {"card_id": hand[0].instance_id, "face_up": false}}
	_refused(s, MatchCommand.make("submit_action", "p2", place), "playing another seat's card")
	var forged: Dictionary = place.duplicate(true)
	forged["params"]["_from_zone"] = "p1_ally_row"
	_refused(s, MatchCommand.make("submit_action", "p1", forged), "engine-only parameter")
	var late := MatchCommand.make("submit_action", "p1", place)
	late.seq = s.command_log.size() - 1
	_refused(s, late, "out-of-date sequence number")
	late.seq = s.command_log.size()
	ok(not s.apply(late).is_empty() and s.last_error == "", "accepted: up-to-date command")
	_refused(s, late, "the same command twice")
	eq(place, {"action_type": "place_resource", "params": {
			"card_id": hand[0].instance_id, "face_up": false}},
		"a command is never modified by the engine")
	ok(not s.apply(MatchCommand.make("retract", "p1")).is_empty(), "retract: taken back")
	eq(s.state.cards_in_zone("p1_hand").size(), hand.size(), "retract: card back in hand")


# The loop hands over to the human and nowhere else.
func _test_human_seat() -> void:
	var s := _session(null, GenericAI.new(), 11)
	s.start("p1")
	ok(s.advance().is_empty(), "human first: the AI waits for the first mulligan")
	s.apply(MatchCommand.make("mulligan", "p1", false))
	for _i in 400:
		s.advance()
		if s.phase == "game_over" or s.stalled:
			break
		if s.waiting_for() != "p1":
			ok(false, "advance() stopped on %s" % s.waiting_for())
			return
		_answer_or_pass(s)
		if s.last_error != "" and s.request() == null:
			break   # forced to attack (600.2): not this test's subject
	ok(not s.stalled and s.state.turn_number > 3, "a passive human and an AI get through turns")


func _test_wrap_up() -> void:
	var s := _human_match()
	for i in 4:
		var id := "extra%d" % i
		s.state.cards[id] = CardInstance.create(id, "azeroth_334", "p1", "p1_hand")
		s.state.zones["p1_hand"].card_ids.append(id)
	for _i in 10:
		if s.request():
			break
		s.apply(MatchCommand.make("pass_priority", s.waiting_for()))
	var r := s.request()
	eq([r.kind, r.player_id] if r else [], ["choose_discard", "p1"], "wrap-up: p1 discards")
	_refused(s, MatchCommand.make("pass_priority", "p1"), "passing over an owed discard")
	_refused(s, r.answer("p2_hero"), "discarding a card that isn't in hand")
	while s.request() and s.request().kind == "choose_discard":
		s.apply(s.request().answer(s.request().options[0]))
	eq([s.state.turn_number, s.state.turn_player], [2, "p2"], "wrap-up: then the turn passes")
	eq(s.state.cards_in_zone("p1_hand").size(), s.state.get_max_hand_size("p1", _db),
		"wrap-up: down to the maximum")


# Another value than the one `value` holds, of the same type.
func _changed(value: Variant, element: int) -> Variant:
	match typeof(value):
		TYPE_BOOL: return not value
		TYPE_INT: return value + 7
		TYPE_STRING: return value + "x"
		TYPE_DICTIONARY: return {"k": [1, "a", null, true], "~odd": {3: 0.5}}
		TYPE_ARRAY:
			match element:
				TYPE_STRING: return ["a", "b"]
				TYPE_OBJECT: return []   # filled by the caller
			return [{"ids": ["z"] as Array[String], "args": "1:2".split(":")}, 4]
		TYPE_NIL: return ["free", 5]
	return null


# Every variable of every saved class, one by one, through real JSON text. A new
# variable is covered by existing.
func _test_codec() -> void:
	for name: String in StateCodec.CLASSES:
		var script: GDScript = StateCodec.CLASSES[name]
		var fields := StateCodec.field_names(script.new())
		ok(fields.size() > 1, "codec: %s has variables" % name)
		for field in fields:
			var obj: Object = script.new()
			var old: Variant = obj.get(field)
			var is_objects: bool = old is Array and old.get_typed_builtin() == TYPE_OBJECT
			var value: Variant = _changed(old, old.get_typed_builtin() if old is Array else 0)
			if is_objects:
				value = [Buff.make("b", "src", "atk", 2, "turns", 1)]
				if old.get_typed_script() == GameEvent:
					value = [GameEvent.card_exhausted("c")]
				elif old.get_typed_script() == MatchCommand:
					value = [MatchCommand.make("choose_strike", "p1", "w")]
			if old is Array:
				var typed: Array = old.duplicate()
				typed.assign(value)
				value = typed
			obj.set(field, value)
			var text := JSON.stringify(obj.to_dict())
			var back: Object = script.from_dict(JSON.parse_string(text))
			ok(JSON.stringify(script.new().to_dict()) != text or script == GameState,
				"codec: %s.%s is written" % [name, field])
			if is_objects:
				eq(back.get(field)[0].to_dict(), value[0].to_dict(), "codec: %s.%s" % [name, field])
			else:
				eq(var_to_str(back.get(field)), var_to_str(value), "codec: %s.%s" % [name, field])
	# What is left out is left out on purpose.
	eq(GameState.NOT_SAVED, ["rng", "ai_rng", "_effective_defs"], "codec: GameState's exceptions")
	for big in [1 << 53, -(1 << 62), 0x7FFFFFFFFFFFFFFF]:
		eq(StateCodec.decode(JSON.parse_string(JSON.stringify(StateCodec.encode(big)))), big,
			"codec: integer %d" % big)


func _test_snapshot_refused() -> void:
	var s := _session(null, GenericAI.new(), 5)
	s.start("p1")
	var data := s.snapshot()
	ok(MatchSession.restore(_db, data) == null, "snapshot: refused without its AI")
	ok(MatchSession.restore(_db, data, {"p2": GenericAI.new()}) != null, "snapshot: accepted with it")
	data["schema"] = "older"
	ok(MatchSession.restore(_db, data, {"p2": GenericAI.new()}) == null,
		"snapshot: refused from another version")


# Each AI class in turn, in both seats.
func _ais_for(g: int) -> Dictionary:
	return {"p1": FullRandomAI.new() if g % 3 == 1 else GenericAI.new(),
			"p2": FullRandomAI.new() if g % 3 == 2 else GenericAI.new()}


func _data_of(events: Array[GameEvent]) -> Array:
	return events.map(func(e: GameEvent) -> Dictionary: return e.to_dict())


# The game just played, once more, but saved, dropped and rebuilt from JSON text
# before every move made with something open — a chain, a combat, a question —
# and one in four of the others. All of it has to come back, AIs included. `played` holds
# the first game's events, move by move.
func _test_reloaded_game(g: int, first: MatchSession, played: Array) -> void:
	var ais := _ais_for(g)
	var s := _session(ais["p1"], ais["p2"], 1000 + g, g, g * 7 + 3)
	s.start()
	var rebuilt := 0
	for i in played.size():
		if s.request() != null or not s.state.pending_actions.is_empty() \
				or s.state.combat_attacker != "" or i % 4 == 0:
			var data := s.snapshot()
			s = MatchSession.restore(_db, JSON.parse_string(JSON.stringify(data)), _ais_for(g))
			rebuilt += 1
			if s.snapshot() != data:
				ok(false, "game %d, move %d: the rebuilt match differs" % [g, i])
				return
		if _data_of(s.step()) != played[i]:
			ok(false, "game %d, move %d: %s: other events" % [g, i, first.command_log[i].kind])
			return
		for d: Dictionary in played[i]:
			if GameEvent.from_dict(JSON.parse_string(JSON.stringify(d))).to_dict() != d:
				ok(false, "game %d, move %d: %s doesn't survive JSON" % [g, i, d["event_type"]])
				return
	ok(s.phase == "game_over" and s.snapshot() == first.snapshot(),
		"game %d: rebuilt %d times in %d moves, same game" % [g, rebuilt, played.size()])


func _test_games() -> void:
	# `-- --games=6:6` plays 6 games from number 6, to split over processes.
	var first := FIRST_GAME
	var count := GAMES
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--games="):
			var parts := arg.trim_prefix("--games=").split(":")
			first = int(parts[0])
			count = int(parts[1])
	for g in range(first, first + count):
		var ais := _ais_for(g)
		var s := _session(ais["p1"], ais["p2"], 1000 + g, g, g * 7 + 3)
		s.start()
		var played: Array = []
		while s.phase != "game_over" and not s.stalled:
			played.append(_data_of(s.step()))
		_test_reloaded_game(g, s, played)
		var where := "game %d, turn %d, %d moves" % [g, s.state.turn_number, s.command_log.size()]
		ok(s.phase == "game_over", "%s: %s" % [where, s.last_error])
		ok(s.result.has("winner"), "%s: a result" % where)
		_refused(s, MatchCommand.make("pass_priority", "p1"), "playing on after the end")

		# As a file on disk would carry it.
		var rec: Dictionary = JSON.parse_string(JSON.stringify(s.record()))
		var again := MatchSession.replay(_db, rec)
		ok(again.last_error == "", "%s: replay %s" % [where, again.last_error])
		eq(again.result, s.result, "%s: replay, same result" % where)
		var a := s.state.to_dict()
		var b := again.state.to_dict()
		a.erase("ai_rng_state")   # a replay doesn't think
		b.erase("ai_rng_state")
		ok(a == b, "%s: replay, same final state" % where)
