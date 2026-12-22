extends Node

# DecisionRequest suite (network plan A5). Two halves:
#   - units: who is asked, what is offered, how a refusal is spelled;
#   - self-play: whole AI games in which EVERY owed decision is answered purely
#     from DecisionRequests.current() + MatchCommands.apply(), the way a remote
#     seat will. A wrong owner, an illegal option or a decision the table does
#     not know shows up as a stalled game.

const FIRST_GAME := 8   # seed offset; game 21 loses a death trigger's last target
const GAMES := 16
const MAX_TICKS := 6000

var _pass := 0
var _fail := 0


func _ready() -> void:
	var db := CardDatabase.new()
	db.load_all()
	_test_table()
	_test_open_and_blocked(db)
	_test_weapon_break_owners()
	_test_reveal_pick_owner()
	_test_every_kind_builds(db)
	_test_answers()
	_test_self_play(db)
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


func _make_state() -> GameState:
	var s := GameState.create_new(["p1", "p2"] as Array[String])
	s.turn_number = 1
	s.turn_player = "p1"
	s.priority_player = "p1"
	s.phase = "action"
	return s


func _hand_card(s: GameState, id: String, pid: String) -> void:
	s.cards[id] = CardInstance.create(id, "azeroth_334", pid, pid + "_hand")
	s.zones[pid + "_hand"].card_ids.append(id)


# Every plain owner is a real GameState field, and every pending_*_player /
# _payer / _chooser field belongs to some decision: a new one can't be forgotten.
func _test_table() -> void:
	var s := _make_state()
	var fields := {}
	for p in s.get_property_list():
		fields[p["name"]] = true
	var used := {}
	for kind: String in MatchCommands.DECISIONS:
		var owner := String(MatchCommands.DECISIONS[kind][1])
		used[owner] = true
		if not owner.begins_with("@"):
			ok(fields.has(owner), "table: %s owner field %s exists" % [kind, owner])
	# Read by an @-rule, or (reveal_pick) whose deck it is rather than who decides.
	for special in ["pending_discard_player", "pending_weapon_break_chooser",
			"pending_reveal_pick_player"]:
		used[special] = true
	for f: String in fields:
		if f.begins_with("pending_") and (f.ends_with("_player") or f.ends_with("_payer")
				or f.ends_with("_chooser")) and not f.ends_with("_per_player"):
			ok(used.has(f), "table: %s is covered by a decision" % f)


func _test_open_and_blocked(db) -> void:
	var s := _make_state()
	eq(DecisionRequests.open_kind(s), "", "idle: nothing open")
	ok(not DecisionRequests.is_blocked(s), "idle: not blocked")
	ok(DecisionRequests.current(s, db) == null, "idle: no request")
	_hand_card(s, "h1", "p2")
	_hand_card(s, "h2", "p2")
	_hand_card(s, "x1", "p1")
	s.pending_discard_player = "p2"
	s.pending_discard_count = 1
	var r := DecisionRequests.current(s, db)
	eq(r.kind, "choose_discard", "discard: kind")
	eq(r.player_id, "p2", "discard: asked of the discarder")
	eq(r.options, ["h1", "h2"], "discard: only that hand is offered")
	ok(not r.can_decline(), "discard: mandatory")
	eq(StackResolver.pass_priority(s, db).size(), 0, "discard: nobody can pass")
	eq(s.priority_player, "p1", "discard: priority stays put")
	MatchCommands.apply(s, r.answer("h1"), db)
	ok(not DecisionRequests.is_blocked(s), "discard: answered")
	s.pending_resource_place_player = "p2"
	r = DecisionRequests.current(s, db)
	eq(r.decline().kind, "decline_hand_resource", "resource: separate decline command")
	MatchCommands.apply(s, r.decline(), db)
	ok(not DecisionRequests.is_blocked(s), "resource: declined")
	s.pending_plague_destroy_source = "q"
	ok(DecisionRequests.is_blocked(s), "plague: a paused queue still blocks")


# The Shatterer: the VICTIM is asked to pay, then the STRIKER picks. The chooser
# field is already set during the payment, which must not open the pick.
func _test_weapon_break_owners() -> void:
	var s := _make_state()
	s.pending_weapon_break_queue = [{}]
	s.pending_weapon_break_payer = "p2"
	s.pending_weapon_break_chooser = "p1"
	eq(DecisionRequests.open_kind(s), "choose_weapon_break_pay", "shatterer: payment first")
	eq(MatchCommands.owner_of(s, "choose_weapon_break_pay"), "p2", "shatterer: victim pays")
	eq(MatchCommands.owner_of(s, "choose_weapon_break"), "", "shatterer: pick not open yet")
	eq(MatchCommands.validate(s, MatchCommand.make("choose_weapon_break_pay", "p2", true)),
		"", "shatterer: the victim's answer is accepted")
	s.pending_weapon_break_payer = ""
	eq(MatchCommands.owner_of(s, "choose_weapon_break"), "p1", "shatterer: striker picks")


func _test_reveal_pick_owner() -> void:
	var s := _make_state()
	s.pending_reveal_pick_player = "p1"
	s.pending_reveal_pick_chooser = "p2"
	eq(MatchCommands.owner_of(s, "choose_reveal_pick"), "p2",
		"reveal pick: asked of the chooser, not the deck's owner")


func _test_every_kind_builds(db) -> void:
	for kind: String in MatchCommands.DECISIONS:
		var owner := String(MatchCommands.DECISIONS[kind][1])
		if owner == "@weapon_break_pick":
			owner = "pending_weapon_break_chooser"
		if owner.begins_with("@") or kind.begins_with("decline_"):
			continue
		var s := _make_state()
		s.set(owner, "p2")
		ok(DecisionRequests.is_blocked(s), "fast check agrees with the table: %s" % kind)
		var r := DecisionRequests.current(s, db)
		ok(r != null and r.kind == kind and r.player_id == "p2", "build: %s" % kind)
		if r:
			eq(DecisionRequest.from_dict(r.to_dict()).to_dict(), r.to_dict(),
				"round-trip: %s" % kind)


func _test_answers() -> void:
	var r := DecisionRequest.new()
	r.options = ["a", "b"]
	ok(r.allows("a") and not r.allows("z"), "allows: single value")
	r.is_list = true
	r.min_picks = 0
	r.max_picks = 2
	ok(r.allows([]) and r.allows(["a", "b"]), "allows: lists in range")
	ok(not r.allows(["a", "a"]) and not r.allows("a"), "allows: duplicates and non-lists refused")


# ── Self-play ─────────────────────────────────────────────────────────────────

func _test_self_play(db) -> void:
	var decks := DeckManager.get_available_decks().all()
	var seen := {}
	# `-- --games=8:8` plays 8 games from seed 8, to split the run over processes.
	var first := FIRST_GAME
	var count := GAMES
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--games="):
			var parts := arg.trim_prefix("--games=").split(":")
			first = int(parts[0])
			count = int(parts[1])
	for g in range(first, first + count):
		seed(1000 + g)
		var d1: String = decks[g % decks.size()]
		var d2: String = decks[(g * 7 + 3) % decks.size()]
		var problem := _play(db, d1, d2, seen)
		ok(problem == "", "self-play %d (%s vs %s): %s" % [g, d1, d2, problem])
	ok(seen.size() >= 5, "self-play: several kinds of decision came up")
	print("  self-play decisions answered: ", seen)


func _play(db, deck1: String, deck2: String, seen: Dictionary) -> String:
	var gm := GameManager.new()
	gm.setup(db)
	gm.add_player("p1", GameManager.AI, DeckManager.get_runtime_deck(deck1))
	gm.add_player("p2", GameManager.AI, DeckManager.get_runtime_deck(deck2))
	var s := gm.build_state()
	var ai := GenericAI.new()
	TurnManager.start_game(s, "p1", db)
	for pid in s.seats():
		TurnManager.commit_mulligan(s, pid, false, db)
	TurnManager.finish_mulligan_if_ready(s, db)
	for _tick in MAX_TICKS:
		var events: Array[GameEvent]
		# As the scene does: a death trigger whose last target just died is dropped.
		StackResolver.revalidate_death_trigger(s, db)
		if DecisionRequests.is_blocked(s):
			var r := DecisionRequests.current(s, db)
			if r == null:
				return "blocked with no request, turn %d" % s.turn_number
			var cmd := _random_answer(r)
			if cmd == null:
				return "%s: no legal answer, context %s" % [r.kind, r.context]
			var why := MatchCommands.validate(s, cmd)
			if why != "":
				return why
			var before := DecisionRequests.current(s, db).to_dict()
			events = MatchCommands.apply(s, cmd, db)
			var after := DecisionRequests.current(s, db)
			if events.is_empty() and after != null and after.to_dict() == before:
				return "%s refused its own option %s" % [r.kind, cmd.value]
			seen[r.kind] = int(seen.get(r.kind, 0)) + 1
		else:
			var action := ai.decide_action(s, db, s.priority_player)
			events = StackResolver.submit_action(s, action, db) if action != null \
					else StackResolver.pass_priority(s, db)
			if events.is_empty():
				return "no events from %s, turn %d %s" % [
					action.action_type if action else "a pass", s.turn_number, s.phase]
		for e in events:
			if e.event_type == "game_over":
				return ""
			if e.event_type == "priority_window_closed":
				for ae in TurnManager.advance_phase(s, db):
					if ae.event_type == "game_over":
						return ""
	return "no winner after %d ticks, turn %d" % [MAX_TICKS, s.turn_number]


func _random_answer(r: DecisionRequest) -> MatchCommand:
	if r.can_decline() and (r.options.is_empty() or randf() < 0.3):
		return r.decline()
	if r.is_list:
		var pool := r.options.duplicate()
		pool.shuffle()
		return r.answer(pool.slice(0, randi_range(r.min_picks, mini(r.max_picks, pool.size()))))
	if r.options.is_empty():
		return null
	return r.answer(r.options[randi() % r.options.size()])
