class_name MatchSession
extends RefCounted

# One match, run by the host: the state, who sits where, and the loop that
# carries it from the mulligans to the winner (network plan A6, § 3.1). No Node,
# no timer, no bus — it runs headless, and its callers decide how to show it.
#
#   var s := MatchSession.create(db, [
#       {"id": "p1", "deck": deck1},                       # a human
#       {"id": "p2", "deck": deck2, "ai": GenericAI.new()},
#   ], game_seed)
#   events = s.start()
#   events = s.advance()        # AI seats play until a human has to
#   events = s.apply(command)   # a human's move; "" in last_error = accepted
#
# Everything a player does is a MatchCommand, AI seats included:
#   mulligan        bool — true to redraw
#   submit_action   {"action_type", "params"} — a PendingAction, minus its player
#   pass_priority   null
#   search_deck     the id of a card that searches its owner's deck: the cards it
#                   can find are shown from here on, so there is no way back
#   retract         null — take back the last link (while still possible)
#   any DecisionRequest answer (MatchCommands.DECISIONS)
#
# Accepted commands are logged in order, so record() — seed, decks, first player
# and commands — is a complete replay of the match.

# A turn has just begun, and this is the whole of it: nothing is under way.
signal turn_began()

const RECORD_VERSION := 1
# The match itself is rebuilt from these: see snapshot().
const NOT_SAVED := ["state", "db", "_ais", "last_error"]
# What an announcement may say, and as what. Anything else in a PendingAction is
# the engine's own ("_from_zone", a trigger's "args"…): sent by a client it would
# bypass a check or fake a refund.
const ACTION_PARAMS := {
	"card_id": TYPE_STRING, "target_id": TYPE_STRING, "target_id_2": TYPE_STRING,
	"target_id_3": TYPE_STRING, "quest_id": TYPE_STRING,
	"hero_id": TYPE_STRING, "attacker_id": TYPE_STRING, "defender_id": TYPE_STRING,
	"pet_id": TYPE_STRING, "sacrifice_id": TYPE_STRING, "heal_target_id": TYPE_STRING,
	"alt_cost_id": TYPE_STRING, "source_card_id": TYPE_STRING, "source_id": TYPE_STRING,
	"granted_by": TYPE_STRING, "preferred_weapon_id": TYPE_STRING,
	"x_value": TYPE_INT, "mode": TYPE_INT, "face_up": TYPE_BOOL,
	"target_ids": TYPE_ARRAY, "cost_ids": TYPE_ARRAY, "ally_ids": TYPE_ARRAY,
	"modes": TYPE_ARRAY,
}
const MAX_AI_COMMANDS := 20000   # a real game is around a thousand

var state: GameState
var db   # CardDatabase, or a test double
# "setup" → "mulligan" → "playing" → "game_over"
var phase := "setup"
# The game_over event's payload (winner, losers, reason, draw).
var result: Dictionary = {}
var command_log: Array[MatchCommand] = []
# Why the last command was refused, "" when it was accepted.
var last_error := ""
# An AI seat could not move: the loop stops instead of spinning.
var stalled := false
# player_id → the card whose deck search they have started, until it is announced.
var searching: Dictionary = {}
# player_id (or a spectator's name) → MatchView. Each is told of every event.
var views: Dictionary = {}

var _ais: Dictionary = {}      # player_id → BaseAI, AI seats only
var _seats_record: Array = []  # what record() needs to rebuild the table
var _first_choice := ""        # start()'s argument, "" when drawn at random
var _wrap_up := false          # the discard under way is 503.2a's


static func create(p_db: CardDatabase, seats: Array, game_seed: int = 0) -> MatchSession:
	var s := MatchSession.new()
	s.db = p_db
	var gm := GameManager.new()
	gm.setup(p_db)
	for seat: Dictionary in seats:
		var pid: String = seat["id"]
		var deck: Deck = seat["deck"]
		var ai: BaseAI = seat.get("ai")
		s.set_ai(pid, ai)
		gm.add_player(pid, GameManager.AI if ai else GameManager.HUMAN, deck)
		s._seats_record.append({"id": pid, "hero": deck.hero_def_id,
				"cards": deck.card_def_ids.duplicate()})
	s.state = gm.build_state(game_seed)
	return s


# Take over a match already under way (a scripted scene, a test). It can't be
# replayed: nobody saw how it got there.
static func adopt(p_state: GameState, p_db, ais: Dictionary = {}) -> MatchSession:
	var s := MatchSession.new()
	s.db = p_db
	s.state = p_state
	s.phase = "mulligan" if p_state.phase == "mulligan" else "playing"
	for pid: String in ais:
		s.set_ai(pid, ais[pid])
	return s


# Seat an AI, or null for a human.
func set_ai(player_id: String, ai: BaseAI) -> void:
	if ai:
		_ais[player_id] = ai
	else:
		_ais.erase(player_id)


# "" draws the first player from the match's own generator.
func start(first_player: String = "") -> Array[GameEvent]:
	if phase != "setup":
		return []
	phase = "mulligan"
	_first_choice = first_player if first_player in state.seats() else ""
	var first := _first_choice if _first_choice != "" else state.random_seat()
	var events := TurnManager.start_game(state, first, db)
	_show(events)
	return events


# ── Who sees what ─────────────────────────────────────────────────────────────

# Follow the match through `viewer`'s eyes, from now on. See MatchView.
func open_view(viewer: String) -> MatchView:
	if not views.has(viewer):
		views[viewer] = MatchView.make(viewer)
	return views[viewer]


func _show(events: Array[GameEvent]) -> void:
	for viewer in views:
		views[viewer].searching = searching
		(views[viewer] as MatchView).show(events, state, db)


# ── Who has to move ───────────────────────────────────────────────────────────

# The one seat the match is waiting on, "" when it is over.
func waiting_for() -> String:
	match phase:
		"mulligan":
			return _next_to_mulligan()
		"playing":
			var kind := DecisionRequests.open_kind(state)
			if kind != "":
				return MatchCommands.owner_of(state, kind)
			return "" if DecisionRequests.is_blocked(state) else state.priority_player
	return ""


# The question open right now, null when the seat is free to act or pass. For
# its player_id only — see DecisionRequest.
func request() -> DecisionRequest:
	return DecisionRequests.current(state, db) if phase == "playing" else null


func is_ai(player_id: String) -> bool:
	return _ais.has(player_id)


# ── Commands ──────────────────────────────────────────────────────────────────

# Why `cmd` can't be played now, "" when it can. A client is never trusted: the
# host fills cmd.player_id from the connection, and everything else is checked.
func validate(cmd: MatchCommand) -> String:
	if phase != "mulligan" and phase != "playing":
		return "the match is not running"
	if cmd.seq >= 0 and cmd.seq != command_log.size() and not _crossed(cmd):
		return "out of date: written for move %d, now at %d" % [cmd.seq, command_log.size()]
	# With several questions open at once, each owner may answer any of theirs.
	var asked := DecisionRequests.answered_by(state, cmd.kind, db) if phase == "playing" else null
	var seat := asked.player_id if asked else waiting_for()
	if cmd.player_id != seat:
		return "waiting for %s, not %s" % [seat, cmd.player_id]
	if asked:
		return _validate_answer(asked, cmd)
	if phase == "mulligan" or cmd.kind == "mulligan":
		if phase != "mulligan" or cmd.kind != "mulligan":
			return "'%s' has no place in the %s phase" % [cmd.kind, phase]
		return "" if typeof(cmd.value) == TYPE_BOOL else "'mulligan' expects a bool value"
	var r := request()
	if r:
		return "'%s' must be answered first" % r.kind
	if searching.has(cmd.player_id) and searching[cmd.player_id] != _announced_card(cmd):
		return "the deck search must be finished first"
	match cmd.kind:
		"submit_action":
			return _validate_action(cmd)
		"search_deck":
			return "" if cmd.value is String and _can_search(cmd.player_id, cmd.value) \
					else "no deck search to start"
		"pass_priority":
			return ""
		"retract":
			return "" if StackResolver.can_retract(state, cmd.player_id) \
					and not _searches_deck(_card_of(state.pending_actions.back().params)) \
					else "nothing to take back"
	return "'%s' is not open" % cmd.kind


# An answer sent before the other seats' last moves arrived: their question was
# theirs alone to answer, so it is still the same one.
func _crossed(cmd: MatchCommand) -> bool:
	return cmd.seq < command_log.size() and MatchCommands.DECISIONS.has(cmd.kind) \
			and MatchCommands.owner_of(state, cmd.kind) == cmd.player_id \
			and command_log.slice(cmd.seq).all(
				func(c: MatchCommand) -> bool: return c.player_id != cmd.player_id)


# The card a play or a quest completion is about.
static func _card_of(params: Dictionary) -> String:
	return str(params.get("card_id", params.get("quest_id", "")))


static func _announced_card(cmd: MatchCommand) -> String:
	if cmd.kind != "submit_action" or not cmd.value is Dictionary or not cmd.value.get("params") is Dictionary:
		return ""
	return _card_of(cmd.value["params"])


func _searches_deck(card_id: String) -> bool:
	var card := state.get_card(card_id)
	return card != null and StackResolver.get_graveyard_search_requirement(
			db.get_def(card.card_def_id)).get("source", "") == "deck"


func _can_search(player_id: String, card_id: String) -> bool:
	return _searches_deck(card_id) \
			and (StackResolver.can_play_ability_no_target_check(state, card_id, player_id, db) \
			or StackResolver.can_use_quest_no_target_check(state, card_id, player_id, db))


func _validate_answer(r: DecisionRequest, cmd: MatchCommand) -> String:
	if cmd.kind == r.kind:
		if r.allows(cmd.value):
			return ""
		if r.decline_kind == r.kind and cmd.value is String and cmd.value == "":
			return ""
		return "%s: '%s' is not on offer" % [r.kind, cmd.value]
	return "" if r.can_decline() and cmd.kind == r.decline_kind \
			else "'%s' can't be declined" % r.kind


func _validate_action(cmd: MatchCommand) -> String:
	if typeof(cmd.value) != TYPE_DICTIONARY \
			or typeof(cmd.value.get("action_type")) != TYPE_STRING \
			or typeof(cmd.value.get("params", {})) != TYPE_DICTIONARY:
		return "'submit_action' expects {action_type, params}"
	var params: Dictionary = cmd.value.get("params", {})
	for key in params:
		if not ACTION_PARAMS.has(key):
			return "reserved parameter '%s'" % key
		if typeof(params[key]) != ACTION_PARAMS[key]:
			return "'%s' expects a %s" % [key, type_string(ACTION_PARAMS[key])]
	if params.get("x_value", 0) < 0:
		return "X can't be negative"
	for key in ["target_ids", "cost_ids", "ally_ids", "modes"]:
		if params.get(key, []).any(func(v: Variant) -> bool:
				return typeof(v) != (TYPE_INT if key == "modes" else TYPE_STRING)):
			return "'%s' holds something else than it should" % key
	return "" if StackResolver.can_submit(state, _to_action(cmd), db) \
			else "'%s' is not legal now" % cmd.value["action_type"]


# Play one command, whoever it comes from. Refused: no change, [] and last_error.
func apply(cmd: MatchCommand) -> Array[GameEvent]:
	last_error = validate(cmd)
	if last_error != "":
		return []
	var logged := MatchCommand.from_dict(cmd.to_dict().duplicate(true))
	logged.seq = command_log.size()
	var events: Array[GameEvent] = []
	match cmd.kind:
		"mulligan":
			events = TurnManager.commit_mulligan(state, cmd.player_id, cmd.value, db)
			events.append_array(TurnManager.finish_mulligan_if_ready(state, db))
			if state.phase != "mulligan":
				phase = "playing"
		"submit_action":
			searching.erase(cmd.player_id)
			events = StackResolver.submit_action(state, _to_action(cmd), db)
		"search_deck":
			searching[cmd.player_id] = cmd.value
			events = [GameEvent.deck_search_started(cmd.player_id, cmd.value)]
		"pass_priority":
			events = StackResolver.pass_priority(state, db)
			if events.is_empty():
				last_error = "can't pass: an attack is mandatory (600.2)"
				return events
		"retract":
			events = StackResolver.retract_last(state, cmd.player_id, db)
		_:
			events = MatchCommands.apply(state, cmd, db)
	command_log.append(logged)
	_settle(events)
	_show(events)
	if phase == "playing" and events.any(func(e: GameEvent) -> bool: return e.event_type == "turn_changed"):
		turn_began.emit()
	return events


# A fresh PendingAction every time: the engine writes into its params.
func _to_action(cmd: MatchCommand) -> PendingAction:
	return PendingAction.make(cmd.value["action_type"], cmd.player_id,
			(cmd.value.get("params", {}) as Dictionary).duplicate(true))


# What follows a command without anybody deciding anything: phases advancing as
# windows close, the end-of-turn discard, dead questions withdrawn. Events are
# appended to `events` and read in turn.
func _settle(events: Array[GameEvent]) -> void:
	var i := 0
	while phase == "playing":
		while i < events.size():
			var e := events[i]
			i += 1
			match e.event_type:
				"game_over":
					phase = "game_over"
					result = e.payload.duplicate(true)
					return
				"priority_window_closed":
					events.append_array(TurnManager.advance_phase(state, db))
				"discard_choice_opened":
					# Only ever set here: the reminder for a second discard does
					# not repeat the reason.
					if e.payload.get("reason", "") == "wrap_up":
						_wrap_up = true
		# A death trigger whose last legal target left play is withdrawn (706.2).
		events.append_array(StackResolver.revalidate_death_trigger(state, db))
		if i < events.size():
			continue
		if not _wrap_up or DecisionRequests.is_blocked(state):
			return
		# Hand down to its maximum: the turn passes on, unless a discard put
		# something on the chain — then the end phase closes again by itself.
		_wrap_up = false
		if state.pending_actions.is_empty():
			events.append_array(TurnManager.advance_phase(state, db))


# Rule 101.2: the first player decides, then the others clockwise.
func _next_to_mulligan() -> String:
	var pid := state.first_player
	for _i in state.seats().size():
		if not state.mulligan_decided.get(pid, false):
			return pid
		pid = state.next_player(pid)
	return ""


# ── AI seats ──────────────────────────────────────────────────────────────────

# Play the AI seats until a human has to move or the match is over.
func advance() -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	for _i in MAX_AI_COMMANDS:
		if not is_ai(waiting_for()) or stalled:
			return events
		events.append_array(step())
	_stall("no human move after %d AI commands" % MAX_AI_COMMANDS)
	return events


# One AI command, for a caller that wants to show the moves one by one.
# [] when it is not an AI's turn to move.
func step() -> Array[GameEvent]:
	var pid := waiting_for()
	if not is_ai(pid) or stalled:
		return []
	var cmd := _ai_command(pid)
	if cmd == null:
		_stall("%s has no answer to %s" % [pid, DecisionRequests.open_kind(state)])
		return []
	var events := apply(cmd)
	if last_error != "":
		_stall("%s: %s refused (%s)" % [pid, cmd.kind, last_error])
	return events


func _ai_command(pid: String) -> MatchCommand:
	var ai: BaseAI = _ais[pid]
	if phase == "mulligan":
		return MatchCommand.make("mulligan", pid, ai.wants_mulligan(state, db, pid))
	var r := request()
	if r:
		return AISeat.answer(state, db, ai, r)
	# An enters-play target just chosen: let it resolve, don't respond to it.
	var own_trigger: bool = not state.pending_actions.is_empty() \
			and state.pending_actions[-1].action_type == "choose_enter_play_target" \
			and state.pending_actions[-1].source_player == pid
	var action: PendingAction = null if own_trigger else ai.decide_action(state, db, pid)
	if action == null:
		return MatchCommand.make("pass_priority", pid)
	return MatchCommand.make("submit_action", pid,
			{"action_type": action.action_type, "params": action.params.duplicate(true)})


func _stall(why: String) -> void:
	stalled = true
	last_error = why
	push_error("MatchSession: %s (turn %d, %s, seed %d)" % [
			why, state.turn_number, state.phase, state.game_seed])


# ── Replay ────────────────────────────────────────────────────────────────────

# The whole match as plain data. Host only: the seed and the decks are secrets.
func record() -> Dictionary:
	return {
		"version": RECORD_VERSION,
		"game_seed": str(state.game_seed),
		"first_player": _first_choice,
		"seats": _seats_record.duplicate(true),
		"commands": command_log.map(func(c: MatchCommand) -> Dictionary: return c.to_dict()),
	}


# Play a record again. The commands are enough: nobody thinks this time.
# last_error says where it diverged, if it did (cards changed since). `seen`
# receives every event on the way.
static func replay(p_db: CardDatabase, rec: Dictionary, seen: Array = []) -> MatchSession:
	var seats: Array = []
	for seat: Dictionary in rec.get("seats", []):
		var cards: Array[String] = []
		cards.assign(seat["cards"])
		seats.append({"id": str(seat["id"]), "deck": Deck.make(str(seat["hero"]), cards)})
	var s := create(p_db, seats, int(rec["game_seed"]))
	seen.append_array(s.start(str(rec["first_player"])))
	for d: Dictionary in rec.get("commands", []):
		seen.append_array(s.apply(MatchCommand.from_dict(d)))
		if s.last_error != "":
			s.last_error = "move %d: %s" % [s.command_log.size(), s.last_error]
			break
	return s


# ── Snapshot ──────────────────────────────────────────────────────────────────

# The match as it stands, as plain data: unlike a record, nothing is played
# again to get back to it. Host only, like the record.
func snapshot() -> Dictionary:
	var ais := {}
	for pid: String in _ais:
		ais[pid] = StateCodec.save_fields(_ais[pid])
	return {"schema": StateCodec.schema(), "match": StateCodec.save_fields(self),
			"state": state.to_dict(), "ais": ais}


# Carry on from a snapshot. `ais` seats the same AIs again (player_id → a new
# BaseAI). Null when it was made by another version of the game, or when an AI
# seat has nobody to play it.
static func restore(p_db, data: Dictionary, ais: Dictionary = {}) -> MatchSession:
	if data.get("schema") != StateCodec.schema():
		return null
	var s := MatchSession.new()
	s.db = p_db
	StateCodec.load_fields(s, data["match"])
	s.state = GameState.from_dict(data["state"])
	for pid: String in data["ais"]:
		if ais.get(pid) == null:
			return null
		StateCodec.load_fields(ais[pid], data["ais"][pid])
		s.set_ai(pid, ais[pid])
	return s
