class_name MatchHost
extends RefCounted

# The host's end of a match (network plan A9-3): it holds the session, takes the
# screens' messages and tells each one what its seats may know. The full state
# stays in here.
#
#   var host := MatchHost.open(session, transport)
#   host.seat(peer, ["p1"])     who plays behind that connection
#   host.start(first_player)
#
# MESSAGES, as plain data
#   screen → host   {"type": "command", "n", "command"}   a move; n numbers them
#                   {"type": "ready"}   everything so far has been shown
#   host → screen   {"type": "update", "answers", "events", "look"}   what just
#                       happened and the match as it stands (MatchView.look);
#                       `answers` is the n of the move it came from, 0 if not
#                       that screen's
#                   {"type": "refused", "answers"}   that move changed nothing
#
# AI seats play here, one move at a time, once every screen is ready for it: the
# game never runs ahead of what the players have seen.

var session: MatchSession
var transport: MatchTransport

var _views: Dictionary = {}   # peer → MatchView
var _ready: Dictionary = {}   # peer → true, since the last update


static func open(p_session: MatchSession, p_transport: MatchTransport) -> MatchHost:
	var h := MatchHost.new()
	h.session = p_session
	h.transport = p_transport
	h.transport.received.connect(h._on_message)
	return h


# Put a screen in charge of `seats`, and show it the match.
func seat(peer: int, seats: Array) -> void:
	var view := session.open_view(seats[0])
	view.seats = seats.duplicate()
	_views[peer] = view
	_update(peer)


func start(first_player: String = "") -> void:
	session.start(first_player)
	_update_all()


func poll() -> void:
	transport.poll()


func _on_message(peer: int, message: Dictionary) -> void:
	if not _views.has(peer):
		return
	match message.get("type"):
		"command":
			if message.get("n") is int and message.get("command") is Dictionary:
				_play(peer, message["n"], message["command"])
		"ready":
			_ready[peer] = true
			_play_ai()


func _play(peer: int, n: int, data: Dictionary) -> void:
	var cmd := MatchCommand.from_dict(data)
	session.apply((_views[peer] as MatchView).to_command({"kind": cmd.kind,
			"player_id": cmd.player_id, "value": cmd.value, "seq": cmd.seq}, session.state))
	if session.last_error == "":
		_update_all(peer, n)
	else:
		# Not why: last_error speaks of real card ids.
		transport.send(peer, {"type": "refused", "answers": n})


func _play_ai() -> void:
	if session.stalled or not session.is_ai(session.waiting_for()) \
			or _ready.size() < _views.size():
		return
	session.step()
	_update_all()   # a stall too: the screens must not wait for ever


func _update_all(author: int = 0, n: int = 0) -> void:
	_ready.clear()
	for peer: int in _views:
		_update(peer, n if peer == author else 0)


func _update(peer: int, n: int = 0) -> void:
	var view: MatchView = _views[peer]
	var events: Array = view.outbox.map(StateCodec.encode)
	view.outbox.clear()
	transport.send(peer, {"type": "update", "answers": n, "events": events,
			"look": StateCodec.encode(view.look(session))})
