class_name MatchClient
extends RefCounted

# One screen's end of a match (network plan A9): the only thing the scene and
# the InputRouter talk to. Everything they are told — `state`, the events, the
# open question — comes from the host as messages (see MatchHost) already
# stripped of what its seats may not know, whether the host is in the same
# program or not.
#
#   var c := MatchClient.open(transport)
#   c.state                        the match as seen from here; one object all along
#   events = await c.apply(cmd)    a move from one of these seats
#   events = await c.next()        what somebody else does
#
# Updates are taken one at a time, and `state` moves with the events the caller
# is about to show, never ahead of them. Several seats share a screen in hotseat,
# and when two AIs play for an audience.

# A move was refused: nothing changed, and nobody is waiting for the others any
# more.
signal refused()
# The connection to the host is gone. (Never for a host in this program.)
signal lost_host()
signal _arrived()

var state := GameState.new()
var transport: MatchTransport
var seats: Array = []
var last_error := ""
var phase: String:
	get: return _look.get("phase", "setup")
var stalled: bool:
	get: return _look.get("stalled", false)
# A move is on its way to the host and back; the next one has to wait.
var busy := false
# next() is waiting for the others: whoever called it carries on from there.
var expecting := false

# The host is gone: no answer will come any more.
var lost := false

var _look: Dictionary = {}   # the last update taken: MatchView.look()
var _asked: DecisionRequest = null
var _inbox: Array[Dictionary] = []   # updates not taken yet, oldest first
var _sent := 0       # moves sent…
var _answered := 0   # …and answered
var _refused := false
var _give_up := false   # next() has to return empty-handed
# Cards that went where this screen can't follow them, as last seen: events are
# drawn after the state has moved on, and still speak of them. In state.cards,
# in no zone.
var _gone: Dictionary = {}


# The host then seats this end; until it does, there is nothing to see.
static func open(p_transport: MatchTransport) -> MatchClient:
	var c := MatchClient.new()
	c.transport = p_transport
	c.transport.received.connect(c._on_message)
	c.transport.left.connect(c._on_left)
	return c


# Both ends in this program: a screen for `seats`, already up to date.
static func open_local(host: MatchHost, p_seats: Array) -> MatchClient:
	var end := host.local.join()
	var c := open(end)
	host.seat(end._id, p_seats)
	c._take()
	return c


func poll() -> void:
	transport.poll()


# [] when the move is refused, or when one is already under way. An answer may
# cross somebody else's move: what they did then comes first in the events.
func apply(cmd: MatchCommand) -> Array[GameEvent]:
	var behind := not _inbox.is_empty() and not MatchCommands.DECISIONS.has(cmd.kind)
	last_error = "lost" if lost else ("busy" if busy or behind else "")
	if last_error != "":
		return []
	busy = true
	if expecting:   # this move takes over from the next() under way
		_give_up = true
		_arrived.emit()
	_sent += 1
	transport.send(MatchTransport.HOST, {"type": "command", "n": _sent, "command": {
			"kind": cmd.kind, "player_id": cmd.player_id, "value": cmd.value, "seq": _look["moves"]}})
	while _answered < _sent:
		await _arrived
	busy = false
	if _refused:
		last_error = "refused"
		refused.emit()
		return []
	var events := _take()
	while not _inbox.is_empty():
		events.append_array(_take())
	return events


# The next thing done by somebody else: the host starting the match, an AI, a
# player on another screen. One call waits at a time, the others get []: with two,
# the first would take the update and the second wait on, never "ready" again.
func next() -> Array[GameEvent]:
	if expecting:
		return []
	if _inbox.is_empty() and phase != "setup" and (stalled or not is_elsewhere(waiting_for())):
		return []
	if _inbox.is_empty():
		transport.send(MatchTransport.HOST, {"type": "ready"})
	expecting = true
	_give_up = false
	while _inbox.is_empty() and not lost and not _give_up:
		await _arrived
	expecting = false
	return _take()


func waiting_for() -> String:
	return _look.get("waiting_for", "")


func is_ai(player_id: String) -> bool:
	return player_id in _look["ais"]


# Does somebody play this seat out of this screen's reach?
func is_elsewhere(player_id: String) -> bool:
	return player_id != "" and (player_id in _look["ais"] or player_id not in seats)


# The question one of these seats owes an answer to, null when there is none.
func request() -> DecisionRequest:
	return _asked


func _on_message(_peer: int, message: Dictionary) -> void:
	if message.get("type") not in ["update", "refused"]:
		return   # the lobby's
	_answered = maxi(_answered, message["answers"])
	if message["answers"] > 0:
		_refused = message["type"] == "refused"
	if message["type"] == "update":
		_inbox.append(message)
	_arrived.emit()


func _on_left(_peer: int) -> void:
	lost = true
	_answered = _sent
	_refused = true
	_arrived.emit()
	lost_host.emit()


func _take() -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if _inbox.is_empty():
		return events
	var update: Dictionary = _inbox.pop_front()
	events.assign(update["events"].map(StateCodec.decode))
	_look = StateCodec.decode(update["look"])
	seats = _look["seats"]
	_refresh(events)
	return events


# Bring `state` up to date in place: the router, the renderer and pending
# callbacks all hold on to it.
func _refresh(events: Array[GameEvent]) -> void:
	var fresh: GameState = _look["state"]
	_look.erase("state")   # `state` is the one to read
	_asked = DecisionRequest.from_dict(_look["request"]) if _look["request"] != null else null
	_remember(events, fresh)
	_keep_links(fresh)
	for field in StateCodec.field_names(state):
		state.set(field, fresh.get(field))
	state._effective_defs.clear()


func _remember(events: Array[GameEvent], fresh: GameState) -> void:
	for id: String in state.cards:
		if not MatchView.is_unnamed(id) and not fresh.cards.has(id):
			_gone[id] = state.cards[id]
	for e in events:
		var faces: Dictionary = e.payload.get("faces", {})
		for id: String in faces:
			if not fresh.cards.has(id) and not _gone.has(id):
				_gone[id] = CardInstance.create(id, "", "", "")
			if _gone.has(id):
				_gone[id].card_def_id = faces[id]
		var moved: String = e.payload.get("card", "") if e.event_type == "card_moved" else ""
		if moved == "" or fresh.cards.has(moved):
			continue
		if not _gone.has(moved):   # came and went within these events
			_gone[moved] = CardInstance.create(moved, "", "", "")
		var card: CardInstance = _gone[moved]
		card.zone_id = e.payload["to"]
		if card.owner == "":
			# A hand or a deck is its owner's, and it has just left or reached one.
			for zid: String in [e.payload["from"], e.payload["to"]]:
				var zone := fresh.zones.get(zid) as Zone
				if zone and zone.zone_type in ["hand", "deck"]:
					card.owner = zone.owner
					card.controller = zone.owner
	fresh.cards.merge(_gone)


# A link still on the chain stays the same object: the screen recognises the
# ones it has already shown, or added itself, by identity.
func _keep_links(fresh: GameState) -> void:
	for i in mini(state.pending_actions.size(), fresh.pending_actions.size()):
		var old: PendingAction = state.pending_actions[i]
		var link: PendingAction = fresh.pending_actions[i]
		if old.action_type != link.action_type or old.source_player != link.source_player \
				or old.params.get("card_id") != link.params.get("card_id"):
			return
		for field in StateCodec.field_names(old):
			old.set(field, link.get(field))
		fresh.pending_actions[i] = old
