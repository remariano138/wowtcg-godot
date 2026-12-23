extends Node

# MatchView suite (network plan A8): what each seat receives, over whole games.
#
#   -- --games=4:1   one game, number 4. Slow (up to a minute each): one per process
#
# In every game the players are AIs that get NOTHING but their view: they think
# on the masked state and answer with masked ids. For both seats and a spectator,
# after every move (one in four for the whole state when nothing is open):
#   - nothing sent holds a real instance id;
#   - what is public is all there, and true;
#   - no event shows the face of a card that seat may not see;
#   - swapping the cards hidden from a seat for one another, and the seed, does
#     not change its view by a single character.
# And before every third move, the InputRouter must light up the same cards, menus
# and targets on the seat's view as on the full match.

const VIEWERS := ["p1", "p2", "watcher"]

var _pass := 0
var _fail := 0
var _db: CardDatabase
var _real_id := RegEx.create_from_string("p\\d+_(deck_\\d|token_\\d|hero[^_])")
var _dice := RandomNumberGenerator.new()
var _seen := {}   # what the games covered


func _ready() -> void:
	_db = CardDatabase.new()
	_db.load_all()
	var first := 0
	var count := 4
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--games="):
			first = int(arg.trim_prefix("--games=").get_slice(":", 0))
			count = int(arg.trim_prefix("--games=").get_slice(":", 1))
	_test_names()
	_test_face_down()
	_test_reveals()
	_test_answers()
	_test_deck_search()
	_test_granted_menu()
	await _test_client()
	for g in range(first, first + count):
		_dice.seed = g
		_play(g)
	print("covered: ", _seen)
	print("\n=== Results: %d passed  %d failed ===" % [_pass, _fail])
	get_tree().quit(1 if _fail > 0 else 0)


func ok(cond: bool, label: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		if _fail < 25:
			print("  FAIL  ", label)


func eq(a, b, label: String) -> void:
	ok(a == b, "%s (got %s, want %s)" % [label, a, b])


func _session(game_seed: int, d1 := 0, d2 := 1) -> MatchSession:
	var ids := DeckManager.get_available_decks().all()
	var s := MatchSession.create(_db, [
		{"id": "p1", "deck": DeckManager.get_runtime_deck(ids[d1 % ids.size()])},
		{"id": "p2", "deck": DeckManager.get_runtime_deck(ids[d2 % ids.size()])},
	], game_seed)
	for v in VIEWERS:
		s.open_view(v)
	return s


# p1 to act in their first action phase, both hands kept.
func _started() -> MatchSession:
	var s := _session(7)
	s.start("p1")
	for pid in ["p1", "p2"]:
		s.apply(MatchCommand.make("mulligan", pid, false))
	while s.state.phase != "action":
		s.apply(MatchCommand.make("pass_priority", s.waiting_for()))
	_events_of(s, "p1")
	_events_of(s, "p2")
	_events_of(s, "watcher")
	return s


func _events_of(s: MatchSession, viewer: String) -> Array:
	var out: Array = s.views[viewer].outbox.duplicate()
	s.views[viewer].outbox.clear()
	return out


func _find(events: Array, type: String) -> Dictionary:
	for e: GameEvent in events:
		if e.event_type == type:
			return e.payload
	return {}


# Show the views what an engine call did, as MatchSession does.
func _did(s: MatchSession, events: Array[GameEvent]) -> void:
	s._show(events)


func _text(look: Dictionary) -> String:
	return JSON.stringify(StateCodec.encode(look))


# ── Situations ────────────────────────────────────────────────────────────────

# A name lasts while the seat can follow the card, not a move longer.
func _test_names() -> void:
	var s := _started()
	var st := s.state
	var view: MatchView = s.views["p1"]
	var id: String = st.zones["p2_hand"].card_ids[2]
	ok(not view._names.has(id), "names: none for a card in the opponent's hand")
	eq(view.look(s)["state"].zones["p2_hand"].card_ids[2], "?p2_hand:2", "names: it is only counted")

	_did(s, GameLogic.move_card(st, id, "p2_ally_row"))
	var played := _find(_events_of(s, "p1"), "card_moved")
	var name: String = played["card"]
	eq(played["faces"], {name: st.get_card(id).card_def_id}, "names: played, it shows its face")
	eq(view.look(s)["state"].get_card(name).card_def_id, st.get_card(id).card_def_id,
		"names: and stands in play")

	_did(s, GameLogic.move_card(st, id, "p2_hand"))
	var back := _find(_events_of(s, "p1"), "card_moved")
	ok(back["card"] == name and not back.has("faces"), "names: the event says which card went back")
	ok(not view._names.has(id), "names: but it is lost among the others")
	_did(s, GameLogic.move_card(st, id, "p2_ally_row"))
	ok(_find(_events_of(s, "p1"), "card_moved")["card"] != name, "names: played again, a new name")

	# Back in the hand, shuffled away and drawn again, all in one go.
	var events := GameLogic.move_card(st, id, "p2_hand")
	events.append_array(GameLogic.shuffle_hand_into_deck_and_draw(st, "p2", _db))
	_did(s, events)
	var named := _events_of(s, "p1").filter(func(e: GameEvent) -> bool:
		return e.event_type == "card_moved" and e.payload["card"] != "")
	eq(named.size(), 1, "names: a bounced card isn't followed through a shuffle")
	eq(_find(_events_of(s, "p2"), "deck_shuffled"), {"player": "p2"}, "names: p2 sees the shuffle")

	# One's own draws are seen, and p2 learns nothing from them.
	_events_of(s, "p2")
	_did(s, GameLogic.draw_one(st, "p1", _db))
	eq(_find(_events_of(s, "p1"), "card_moved").get("faces", {}).size(), 1, "draw: one's own card is seen")
	eq(_find(_events_of(s, "p2"), "card_moved"),
		{"card": "", "from": "p1_deck", "to": "p1_hand"}, "draw: the other seat sees a card move")


func _test_face_down() -> void:
	var s := _started()
	var id: String = s.state.zones["p1_hand"].card_ids[0]
	var def := s.state.get_card(id).card_def_id
	s.apply(MatchCommand.make("submit_action", "p1", {"action_type": "place_resource",
			"params": {"card_id": id, "face_up": false}}))
	for step in ["on the chain", "in play"]:
		var mine: MatchView = s.views["p1"]
		var theirs: MatchView = s.views["p2"]
		eq(mine.look(s)["state"].get_card(mine._names[id]).card_def_id, def,
			"face down, %s: its controller knows it" % step)
		var seen: CardInstance = theirs.look(s)["state"].get_card(theirs._names[id])
		ok(seen.card_def_id == "" and seen.face_down, "face down, %s: the other seat doesn't" % step)
		ok(def not in JSON.stringify(_events_of(s, "p2").map(
				func(e: GameEvent) -> Dictionary: return e.to_dict())),
			"face down, %s: no event tells" % step)
		s.apply(MatchCommand.make("pass_priority", "p1"))
		s.apply(MatchCommand.make("pass_priority", "p2"))
	_did(s, GameLogic.move_card(s.state, id, "p1_graveyard"))
	eq(_find(_events_of(s, "p2"), "card_moved").get("faces", {}).values(), [def],
		"face down: turned up in the graveyard")


func _test_reveals() -> void:
	for is_private in [false, true]:
		var s := _started()
		_did(s, StackResolver._reveal_pick(s.state, "p1", "Any", 3, _db, "", false, is_private))
		var label := "a private look" if is_private else "a reveal"
		var other: Dictionary = s.views["p2"].look(s)
		eq(_find(_events_of(s, "p1"), "reveal_pick_opened")["revealed"].size(), 3,
			"%s: the chooser sees the cards" % label)
		eq(s.views["p1"].look(s)["request"]["options"].size(), 3, "%s: and may pick" % label)
		eq(_find(_events_of(s, "p2"), "reveal_pick_opened")["revealed"].size(), 0 if is_private else 3,
			"%s: what the other seat sees" % label)
		ok(other["request"] == null and other["asked"] == "choose_reveal_pick",
			"%s: the other seat knows who is choosing, not among what" % label)
		var top: CardInstance = other["state"].cards_in_zone("p1_deck")[0]
		eq(top.card_def_id == "", is_private, "%s: the top of the deck" % label)
		var names: Array = s.views["p1"].look(s)["request"]["options"]
		s.apply(s.views["p1"].to_command({"kind": "choose_reveal_pick", "value": names[1]}, s.state))
		eq(s.last_error, "", "%s: answered with a masked id" % label)
		eq(s.views["p2"].look(s)["state"].cards_in_zone("p1_deck").filter(
				func(c: CardInstance) -> bool: return c.card_def_id != "").size(), 0,
			"%s: over, the deck is hidden again" % label)


func _test_answers() -> void:
	var s := _started()
	var view: MatchView = s.views["p1"]
	var hand: Array = view.look(s)["state"].zones["p1_hand"].card_ids
	var place := {"action_type": "place_resource", "params": {"card_id": hand[0], "face_up": false}}
	var forged := place.duplicate(true)
	forged["params"]["card_id"] = s.state.zones["p1_hand"].card_ids[0]
	s.apply(view.to_command({"kind": "submit_action", "value": forged}, s.state))
	ok(s.last_error != "", "answers: a real id is refused")
	eq(s.views["p2"].to_command({"kind": "pass_priority", "player_id": "p1"}, s.state).player_id,
		"p2", "answers: a seat only speaks for itself")
	s.apply(view.to_command({"kind": "submit_action", "value": place, "seq": 0}, s.state))
	ok(s.last_error != "", "answers: out of date, refused")
	s.apply(view.to_command({"kind": "submit_action", "value": place,
			"seq": view.look(s)["moves"]}, s.state))
	eq(s.last_error, "", "answers: a masked id is understood")


# Stands for a host that has just said yes.
class Searching:
	func apply(_cmd: MatchCommand) -> Array[GameEvent]:
		return [GameEvent.deck_search_started("p1", "")]


# Premeditation: its Combo cards are picked from the deck while announcing it.
func _test_deck_search() -> void:
	var s := _started()
	var st := s.state
	st.cards["search"] = CardInstance.create("search", "azeroth_101", "p1", "p1_hand")
	st.zones["p1_hand"].card_ids.append("search")
	var combo := ""
	for def: CardDef in _db.get_all_defs():
		if "Combo" in def.tags:
			combo = def.card_def_id
	for i in [3, 20, 11]:
		st.get_card(st.zones["p1_deck"].card_ids[i]).card_def_id = combo
	var mine: MatchView = s.views["p1"]
	var found := func(viewer: String) -> Array:
		return s.views[viewer].look(s)["state"].cards_in_zone("p1_deck").filter(
				func(c: CardInstance) -> bool: return c.card_def_id != "")
	eq(found.call("p1").size(), 0, "deck search: nothing shown while it can't be played")
	for i in 6:
		var id := "res%d" % i
		st.cards[id] = CardInstance.create(id, "azeroth_334", "p1", "p1_resource_row")
		st.cards[id].face_down = true
		st.zones["p1_resource_row"].card_ids.append(id)
	# "Subtlety Hero Required" may refuse this deck's hero.
	if not StackResolver.can_play_ability_no_target_check(st, "search", "p1", _db):
		for def: CardDef in _db.get_all_defs():
			if def.card_type == "Hero":
				st.get_card("p1_hero").card_def_id = def.card_def_id
				if StackResolver.can_play_ability_no_target_check(st, "search", "p1", _db):
					break
	eq(found.call("p1").size(), 0, "deck search: nor while it only could be")
	var start := {"kind": "search_deck", "value": mine._names["search"]}
	s.apply(s.views["p2"].to_command(start, st))
	ok(s.last_error != "", "deck search: not somebody else's")
	s.apply(mine.to_command({"kind": "search_deck", "value": mine._names["res0"]}, st))
	ok(s.last_error != "", "deck search: not with any card")
	_events_of(s, "p2")
	var router := InputRouter.new()
	s.apply(mine.to_command(start, st))
	eq(s.last_error, "", "deck search: started")
	eq(_events_of(s, "p2").map(func(e: GameEvent) -> Dictionary: return e.payload), [{"player": "p1", "card": ""}],
			"deck search: the other seat hears of it, not for which card")
	for other: MatchCommand in [MatchCommand.make("pass_priority", "p1"), MatchCommand.make("search_deck", "p1", "search"),
			MatchCommand.make("submit_action", "p1", {"action_type": "place_resource", "params":
				{"card_id": st.zones["p1_hand"].card_ids[0], "face_up": false}})]:
		s.apply(other)
		ok(s.last_error == "the deck search must be finished first", "deck search: no way back (%s)" % other.kind)
	var seen: Array = found.call("p1")
	eq(seen.size(), 3, "deck search: the cards it can find")
	var deck: Array = mine.look(s)["state"].zones["p1_deck"].card_ids
	eq(seen.map(func(c: CardInstance) -> int: return deck.find(c.instance_id)), [3, 11, 20],
		"deck search: where they lie")
	eq(deck.size(), st.zones["p1_deck"].card_ids.size(), "deck search: the deck keeps its size")
	eq(found.call("p2").size() + found.call("watcher").size(), 0, "deck search: nobody else sees them")
	var hidden := _swapped_look(s, "p2")
	eq(hidden[0], hidden[1], "deck search: nor can tell that there are any")
	# The browser the click opens, on the view, and the answer it gives.
	router.setup(mine.look(s)["state"], _db, "p1")
	router.session = Searching.new()
	var offered: Array = []
	router.graveyard_select_requested.connect(
			func(_id: String, ids: Array, _min: int, _max: int) -> void: offered.append_array(ids))
	router.start_ability_graveyard_selection(mine._names["search"])
	eq(offered.size(), 3, "deck search: the browser opens on them")
	router.free()
	s.apply(mine.to_command({"kind": "submit_action", "value": {"action_type": "play_ability",
			"params": {"card_id": mine._names["search"], "target_ids": offered.slice(0, 2)}}}, st))
	eq(s.last_error, "", "deck search: announced from the view")
	for e: GameEvent in _events_of(s, "p2"):
		ok(combo not in JSON.stringify(e.to_dict()), "deck search: the picks stay secret until revealed")
	eq(found.call("p1").size(), 0, "deck search: the deck is closed again")
	s.apply(MatchCommand.make("retract", "p1"))
	ok(s.last_error != "", "deck search: nor taken back")
	s.apply(MatchCommand.make("pass_priority", "p1"))
	s.apply(MatchCommand.make("pass_priority", "p2"))
	eq(_events_of(s, "p2").filter(func(e: GameEvent) -> bool:
			return e.event_type == "card_revealed_from_deck").size(), 2, "deck search: then both are revealed")


func _known(st: GameState, zone: String) -> int:
	return st.cards_in_zone(zone).filter(
			func(c: CardInstance) -> bool: return c.card_def_id != "").size()


# MatchHost and MatchClient: two screens, one match, nothing but messages between.
func _test_client() -> void:
	var s := _session(7)
	var host := MatchHost.open(s, LoopbackTransport.new())
	var a := MatchClient.open_local(host, ["p1"])
	var b := MatchClient.open_local(host, ["p2"])
	var state := a.state
	eq([_known(state, "p1_hand"), _known(state, "p2_hand")], [7, 0], "client: its own hand only")
	eq([_known(b.state, "p1_hand"), _known(b.state, "p2_hand")], [0, 7], "client: the other way round")
	host.start("p1")
	ok(not (await a.next()).is_empty() and not (await b.next()).is_empty(), "client: both are told of the start")
	eq([a.phase, a.waiting_for(), a.is_elsewhere("p1"), b.is_elsewhere("p1")],
		["mulligan", "p1", false, true], "client: who has to move, and where they are")
	var screens := {"p1": a, "p2": b}
	while s.state.phase != "action":
		var pid := s.waiting_for()
		var kind := "mulligan" if s.phase == "mulligan" else "pass_priority"
		var other: MatchClient = screens[s.state.next_player(pid)]
		ok(not (await screens[pid].apply(MatchCommand.make(kind, pid, false if kind == "mulligan" else null))).is_empty(),
			"client: a move brings events")
		ok(not (await other.next()).is_empty(), "client: and the other screen hears of it")
	ok(a.state == state and state.phase == "action", "client: the same state object, up to date")

	# Refused: nothing changes, nobody else hears of it, no reason with card ids.
	var moves := s.command_log.size()
	eq([await b.apply(MatchCommand.make("pass_priority", "p2")), b.last_error], [[], "refused"], "host: not their turn")
	await b.apply(MatchCommand.make("pass_priority", "p1"))
	eq([b.last_error, s.command_log.size()], ["refused", moves], "host: nobody moves for another seat")
	ok(a._inbox.is_empty(), "host: a refusal stays between the two")
	# Straight down the wire, as a modified client could.
	var pass_cmd := MatchCommand.make("pass_priority", "p1")
	pass_cmd.seq = moves - 1
	for bad: Dictionary in [{}, {"type": "start"}, {"type": "command"}, {"type": "command", "n": "1", "command": {}},
			{"type": "command", "n": 9, "command": 3}, {"type": "command", "n": 9, "command": {}},
			{"type": "command", "n": 9, "command": pass_cmd.to_dict()}]:
		a.transport.send(MatchTransport.HOST, bad)
	eq(s.command_log.size(), moves, "host: malformed or late, a message does nothing")
	a._answered = a._sent
	var stranger := (host.transport as LoopbackTransport).join()
	pass_cmd.seq = moves
	stranger.send(MatchTransport.HOST, {"type": "command", "n": 1, "command": pass_cmd.to_dict()})
	eq(s.command_log.size(), moves, "host: a connection without a seat can't play")

	# A distant host: the answer comes later, and a second click meanwhile is lost.
	host.transport.set("delay", 2)
	var got := []
	var play := func() -> void: got.append(await a.apply(MatchCommand.make("pass_priority", "p1")))
	play.call()
	ok(got.is_empty() and a.busy and state.priority_player == "p1", "delay: the screen waits, unchanged")
	play.call()
	eq([got, a.last_error], [[[]], "busy"], "delay: one move at a time")
	for _i in 4:
		host.poll()
		a.poll()
		b.poll()
	ok(got.size() == 2 and not got[1].is_empty() and not a.busy, "delay: then its events arrive")
	eq(s.command_log.size(), moves + 1, "delay: played once")
	host.transport.set("delay", 0)
	await b.next()

	# A card seen, then gone into the other hand: still known by its old name.
	var hand: Zone = s.state.zones["p2_hand"]
	var ally: String = hand.card_ids[0]
	s._show(GameLogic.move_card(s.state, ally, "p2_ally_row"))
	host._update_all()
	await a.next()
	var name: String = host._views[a.transport._id]._names[ally]
	var def_id := s.state.get_card(ally).card_def_id
	s._show(GameLogic.move_card(s.state, ally, "p2_hand"))
	host._update_all()
	eq(state.get_card(name).zone_id, "p2_ally_row", "client: the state doesn't run ahead of the events taken")
	await a.next()
	eq(state.get_card(name).card_def_id, def_id, "client: remembers a card that left")
	eq(_known(state, "p2_hand"), 0, "client: but not which one it is in that hand")

	var both := MatchClient.open_local(MatchHost.open(_session(7), LoopbackTransport.new()), ["p1", "p2"])
	eq([_known(both.state, "p1_hand"), _known(both.state, "p2_hand"), _known(both.state, "p1_deck")],
		[7, 7, 0], "client: a shared screen has both hands, no deck")


# A power granted by an attachment (Blessing of Wisdom) in the right-click menu.
func _test_granted_menu() -> void:
	var s := _started()
	var blessing := ""
	for def: CardDef in _db.get_all_defs():
		if def.card_name == "Blessing of Wisdom":
			blessing = def.card_def_id
	var att := CardInstance.create("blessing", blessing, "p1", "attached")
	att.attached_to = "p1_hero"
	s.state.cards["blessing"] = att
	s.state.zones["attached"].card_ids.append("blessing")
	s.state.get_card("p1_hero").attachments.append("blessing")
	var router := InputRouter.new()
	router.setup(s.state, _db, "p1")
	var labels := router.get_context_actions("p1_hero").map(
			func(m: Dictionary) -> String: return m["label"])
	router.free()
	ok("Activate Blessing of Wisdom" in labels, "menu: a granted power is named %s" % [labels])


# ── Whole games ───────────────────────────────────────────────────────────────

func _play(g: int) -> void:
	var s := _session(3000 + g, g, g * 7 + 3)
	var ais := {"p1": FullRandomAI.new() if g % 2 else GenericAI.new(), "p2": GenericAI.new()}
	s.start()
	var known := {}   # viewer → {name: card_def_id}, from the faces it was shown
	for v in VIEWERS:
		known[v] = {}
	var moves := 0
	while s.phase != "game_over" and moves < 3000:
		var where := "game %d, move %d" % [g, moves]
		for v: String in VIEWERS:
			if not _check(s, v, known[v], where):
				return
		if moves % 3 == 0:
			_check_router(s, where)
		if not _move(s, ais, where):
			return
		moves += 1
	ok(s.phase == "game_over", "game %d: played to the end through the views (%d moves)" % [g, moves])


# One AI's move, thought out on its view alone.
func _move(s: MatchSession, ais: Dictionary, where: String) -> bool:
	var pid := s.waiting_for()
	var view: MatchView = s.views[pid]
	var look := view.look(s)
	var state: GameState = look["state"]
	state.ai_rng.seed = _dice.randi()
	var cmd: MatchCommand
	if look["phase"] == "mulligan":
		cmd = MatchCommand.make("mulligan", pid, ais[pid].wants_mulligan(state, _db, pid))
	elif look["request"] != null:
		var r := DecisionRequest.from_dict(look["request"])
		_seen[r.kind] = _seen.get(r.kind, 0) + 1
		cmd = AISeat.answer(state, _db, ais[pid], r)
	else:
		var action: PendingAction = ais[pid].decide_action(state, _db, pid)
		cmd = MatchCommand.make("pass_priority", pid) if action == null \
				else MatchCommand.make("submit_action", pid,
					{"action_type": action.action_type, "params": action.params})
	if cmd == null:
		ok(false, "%s: no answer to %s" % [where, look["asked"]])
		return false
	var sent: Dictionary = JSON.parse_string(JSON.stringify(cmd.to_dict()))
	sent = StateCodec.decode(sent)
	sent["seq"] = look["moves"]
	s.apply(view.to_command(sent, s.state))
	if s.last_error != "":
		ok(false, "%s: %s %s: %s" % [where, pid, cmd.to_dict(), s.last_error])
		return false
	return true


# What the screen asks its state besides: who must decide, what can be taken back.
func _check_questions(s: MatchSession, viewer: String, seen: GameState, where: String) -> void:
	ok(DecisionRequests.is_blocked(seen) == DecisionRequests.is_blocked(s.state)
			and DecisionRequests.open_kind(seen) == DecisionRequests.open_kind(s.state),
		"%s, %s: the open question is %s, not %s" % [where, viewer,
			DecisionRequests.open_kind(s.state), DecisionRequests.open_kind(seen)])
	if viewer in s.state.players:
		ok(StackResolver.can_retract(seen, viewer) == StackResolver.can_retract(s.state, viewer),
			"%s, %s: taking the last link back" % [where, viewer])


# Everything the InputRouter works out for the seat to move, on the full match
# and on its view: same cards, same menus, same targets.
func _check_router(s: MatchSession, where: String) -> void:
	if s.phase != "playing":
		return
	var pid := s.waiting_for()
	var view: MatchView = s.views[pid]
	var seen: GameState = view.look(s)["state"]
	var truth := InputRouter.new()
	truth.session = s
	truth.setup(s.state, _db, pid)
	var mine := InputRouter.new()
	mine.setup(seen, _db, pid)
	var same := func(a: Variant, b: Variant, what: String) -> void:
		a = view._mask(a, s.state)
		if var_to_str(a) != var_to_str(b):
			ok(false, "%s, %s: %s: %s on the view, %s in truth" % [where, pid, what, b, a])
		else:
			_pass += 1
	same.call(truth.get_playable_card_ids(), mine.get_playable_card_ids(), "playable")
	same.call(truth.get_graveyard_playable_ids(), mine.get_graveyard_playable_ids(), "from the graveyard")
	for muted in [false, true]:
		same.call(truth.has_any_legal_play(muted), mine.has_any_legal_play(muted), "any play")
	for id: String in s.state.cards:
		if not view._names.has(id):
			continue
		var name: String = view._names[id]
		var menus: Array = []
		for router: InputRouter in [truth, mine]:
			menus.append(router.get_context_actions(id if router == truth else name).map(
					func(m: Dictionary) -> Array: return [m["label"], m["enabled"],
							m["action"].params if m.get("action") else {}]))
		same.call(menus[0], menus[1], "menu of " + s.state.get_card(id).card_def_id)
		var card := s.state.get_card(id)
		if card.controller != pid or not (card.zone_id == pid + "_hand" or s.state.is_in_play(id)):
			continue
		for type in ["propose_combat", "activate_power", "activate_power_x", "play_instant",
				"play_ability", "use_ally_power"]:
			# As start_targeting() would, for the flows this card really has.
			if type.begins_with("play_") != card.zone_id.ends_with("_hand") \
					or type.begins_with("play_") and truth._action_type_for(id) != type \
					or type.begins_with("activate") and id != s.state.players[pid].hero_instance_id \
					or type == "use_ally_power" and card.zone_id.ends_with("_resource_row"):
				continue
			truth._targeting_source = id
			mine._targeting_source = name
			truth._targeting_action_type = type
			mine._targeting_action_type = type
			var targets := truth.get_playable_card_ids()
			_seen["targets"] = _seen.get("targets", 0) + targets.size()
			same.call(targets, mine.get_playable_card_ids(), "%s with %s" % [type, card.card_def_id])
			truth._targeting_source = ""
			mine._targeting_source = ""
	truth.free()
	mine.free()


func _check(s: MatchSession, viewer: String, known: Dictionary, where: String) -> bool:
	where += ", " + viewer
	var view: MatchView = s.views[viewer]
	var fails := _fail
	for e: GameEvent in _events_of(s, viewer):
		var text := JSON.stringify(e.to_dict())
		ok(_real_id.search(text) == null, "%s: a real id in %s" % [where, text])
		known.merge(e.payload.get("faces", {}), true)
		if e.event_type == "card_moved" and e.payload.has("faces"):
			var to: Zone = s.state.zones[e.payload["to"]]
			ok(to.zone_type != "deck" and (to.zone_type != "hand" or to.owner == viewer),
				"%s: a face shown going to %s" % [where, to.zone_id])
	# Nothing open: one look in four is enough, a leak in the state would last.
	var quiet := s.request() == null and s.state.pending_actions.is_empty()
	if quiet and _dice.randf() > 0.25:
		return _fail == fails
	var look := view.look(s)
	var text := _text(look)
	ok(_real_id.search(text) == null, "%s: a real id in the view: %s" % [where,
			text.substr(maxi(0, _real_id.search(text).get_start() - 60), 120) if _real_id.search(text) else ""])
	_check_board(s, viewer, look["state"], where)
	_check_questions(s, viewer, look["state"], where)
	# This doubles the cost of a look.
	if s.request() != null or _dice.randf() < 0.25:
		_check_swap(s, viewer, text, where)
	return _fail == fails


# Read zone by zone, side by side with the truth.
func _check_board(s: MatchSession, viewer: String, seen: GameState, where: String) -> void:
	for zid: String in s.state.zones:
		var real := s.state.cards_in_zone(zid)
		var mine := seen.cards_in_zone(zid)
		if real.size() != mine.size():
			ok(false, "%s: %s holds %d cards, not %d" % [where, zid, mine.size(), real.size()])
			continue
		for i in real.size():
			var hidden := _hidden_from(s, real[i], viewer)
			if hidden != (mine[i].card_def_id == ""):
				# On offer, or revealed to all: seen for now.
				if hidden and s.request() != null and (s.request().player_id == viewer \
						or real[i].instance_id in s.state.pending_reveal_pick_all):
					continue
				if hidden and zid == viewer + "_deck" and _can_search(s, viewer, mine[i].card_def_id):
					continue
				ok(false, "%s: %s[%d] is %s" % [where, zid, i, "shown" if hidden else "hidden"])
			elif not hidden and s.state.is_in_play(real[i].instance_id):
				if mine[i].card_def_id != real[i].card_def_id \
						or seen.get_atk(mine[i].instance_id, _db) != s.state.get_atk(real[i].instance_id, _db) \
						or seen.get_current_hp(mine[i].instance_id, _db) != s.state.get_current_hp(real[i].instance_id, _db):
					ok(false, "%s: %s[%d] reads differently" % [where, zid, i])
	ok(seen.game_seed == 0 and seen.priority_player == s.state.priority_player, "%s: the rest" % where)


# Could `viewer` be searching its deck for this card?
func _can_search(s: MatchSession, viewer: String, def_id: String) -> bool:
	if s.waiting_for() != viewer:
		return false
	for card in s.state.cards_in_zone(viewer + "_hand") + s.state.cards_in_zone(viewer + "_resource_row"):
		match card.card_def_id:
			"azeroth_101":
				if "Combo" in _db.get_def(def_id).tags:
					return true
			"azeroth_342":
				if not card.face_down and _db.get_def(def_id).is_ally_card():
					return true
	return false


# The rule, written a second time on purpose: MatchView is what is tested.
func _hidden_from(s: MatchSession, card: CardInstance, viewer: String) -> bool:
	if card.zone_id.ends_with("_deck"):
		return true
	if card.zone_id.ends_with("_hand"):
		return card.zone_id != viewer + "_hand"
	return card.face_down and card.controller != viewer


# Deal the hidden cards differently: this seat must not be able to tell.
func _check_swap(s: MatchSession, viewer: String, before: String, where: String) -> void:
	if s.request() != null and s.request().player_id == viewer \
			or not s.state.pending_reveal_pick_all.is_empty():
		return   # it is being shown some of them
	for id in s.state.zones.get(viewer + "_deck", Zone.new()).card_ids:
		if s.views[viewer]._names.has(id):
			return   # likewise: a search it could make
	var looks := _swapped_look(s, viewer, before)
	var after: String = looks[1]
	_seen["swaps"] = _seen.get("swaps", 0) + 1
	if after != before:
		var i := 0
		while after[i] == before[i]:
			i += 1
		ok(false, "%s: the hidden cards show: …%s… / …%s…" % [where,
				before.substr(maxi(0, i - 80), 140), after.substr(maxi(0, i - 80), 140)])
	else:
		_pass += 1


# What `viewer` sees before and after the exchange.
func _swapped_look(s: MatchSession, viewer: String, before := "") -> Array:
	if before == "":
		before = _text(s.views[viewer].look(s))
	var state := s.state
	var defs := {}
	for pid in state.players:
		var pool: Array = []
		for id in state.cards:
			var card: CardInstance = state.cards[id]
			if card.owner == pid and _hidden_from(s, card, viewer):
				pool.append(card)
		for i in range(pool.size() - 1, 0, -1):
			var j := _dice.randi_range(0, i)
			for c: CardInstance in [pool[i], pool[j]]:
				if not defs.has(c):
					defs[c] = c.card_def_id
			var tmp: String = pool[i].card_def_id
			pool[i].card_def_id = pool[j].card_def_id
			pool[j].card_def_id = tmp
	var real_seed := state.game_seed
	state.game_seed = 12345
	var after := _text(s.views[viewer].look(s))
	state.game_seed = real_seed
	for card: CardInstance in defs:
		card.card_def_id = defs[card]
	return [before, after]
