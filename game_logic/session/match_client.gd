class_name MatchClient
extends RefCounted

# One screen's end of a match (network plan A9-2): the only thing the scene and
# the InputRouter talk to. Everything they are told — `state`, the events, the
# open question — comes through a MatchView, so a screen can't show, or leak in
# a tooltip, what its seats may not know.
#
#   var c := MatchClient.open(session, ["p1"])
#   c.state                  the match as seen from here; the same object all along
#   events = c.apply(cmd)    a move from one of these seats
#   events = c.step()        one AI move
#
# Several seats share a screen in hotseat, and when two AIs play for an audience.
# The session is still reached directly here; A9-3 puts a transport in between.

var state := GameState.new()
var view: MatchView
var last_error := ""
var phase: String:
	get: return _session.phase
var stalled: bool:
	get: return _session.stalled

var _session: MatchSession
var _asked: DecisionRequest = null
# Cards that went where this screen can't follow them, as last seen: events are
# drawn after the state has moved on, and still speak of them. In state.cards,
# in no zone.
var _gone: Dictionary = {}


static func open(session: MatchSession, seats: Array) -> MatchClient:
	var c := MatchClient.new()
	c._session = session
	c.view = session.open_view(seats[0])
	c.view.seats = seats.duplicate()
	c._refresh([])
	return c


func start(first_player: String = "") -> Array[GameEvent]:
	_session.start(first_player)
	return _collect()


func apply(cmd: MatchCommand) -> Array[GameEvent]:
	_session.apply(view.to_command({"kind": cmd.kind, "player_id": cmd.player_id,
			"value": cmd.value, "seq": cmd.seq}, _session.state))
	last_error = "" if _session.last_error == "" else "refused"
	return _collect()


# One AI move: the host's business, until it runs on its own (A9-3).
func step() -> Array[GameEvent]:
	_session.step()
	return _collect()


func waiting_for() -> String:
	return _session.waiting_for()


func is_ai(player_id: String) -> bool:
	return _session.is_ai(player_id)


# The question one of these seats owes an answer to, null when there is none.
func request() -> DecisionRequest:
	return _asked


func _collect() -> Array[GameEvent]:
	var events: Array[GameEvent] = view.outbox.duplicate()
	view.outbox.clear()
	_refresh(events)
	return events


# Bring `state` up to date in place: the router, the renderer and pending
# callbacks all hold on to it.
func _refresh(events: Array[GameEvent]) -> void:
	var now := view.look(_session)
	var fresh: GameState = now["state"]
	_asked = DecisionRequest.from_dict(now["request"]) if now["request"] != null else null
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
