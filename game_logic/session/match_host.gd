class_name MatchHost
extends RefCounted

# The host's end of a match (network plan A9-3): it holds the session, takes the
# screens' messages and tells each one what its seats may know. The full state
# stays in here.
#
#   var host := MatchHost.open(session, transport)
#   host.seat(peer, ["p1"])     who plays behind that connection
#   MatchClient.open_local(host, ["p2"])   and at this computer
#   host.start(first_player)
#
# MESSAGES, as plain data
#   screen → host   {"type": "command", "n", "command"}   a move, as {"kind",
#                       "player_id", "value", "seq"}; n numbers them
#                   {"type": "ready"}   everything so far has been shown
#   host → screen   {"type": "update", "answers", "events", "look"}   what just
#                       happened and the match as it stands (MatchView.look);
#                       `answers` is the n of the move it came from, 0 if not
#                       that screen's
#                   {"type": "refused", "answers"}   that move changed nothing
#
# AI seats play here, one move at a time, once every screen is ready for it: the
# game never runs ahead of what the players have seen.

const FIRST_LOCAL := 1 << 30   # numbers no distant screen will reach
const MAX_DEPTH := 5   # command → value → params → target_ids → an id

var session: MatchSession
var transport: MatchTransport   # to the other computers
var local: LoopbackTransport    # to the screens of this one

var _views: Dictionary = {}   # peer → MatchView
var _ready: Dictionary = {}   # peer → true, since the last update


static func open(p_session: MatchSession, p_transport: MatchTransport) -> MatchHost:
	var h := MatchHost.new()
	h.session = p_session
	h.transport = p_transport
	h.local = p_transport as LoopbackTransport
	if h.local == null:
		h.local = LoopbackTransport.new()
		h.local.first_screen = FIRST_LOCAL
	for t: MatchTransport in ([h.transport] if h.local == h.transport else [h.transport, h.local]):
		t.received.connect(h._on_message)
		t.left.connect(h._on_left)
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
	if local != transport:
		local.poll()


func close() -> void:
	transport.close()


func _send(peer: int, message: Dictionary) -> void:
	(local if local.has_screen(peer) else transport).send(peer, message)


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


# A screen is gone: its seats keep their place, but nobody waits for it to have
# seen what happens.
func _on_left(peer: int) -> void:
	_views.erase(peer)
	_ready.erase(peer)
	if not _views.is_empty():
		_play_ai()


func _play(peer: int, n: int, data: Dictionary) -> void:
	var accepted := false
	if _is_plain(data):
		var cmd := (_views[peer] as MatchView).to_command(data, session.state)
		if not session.is_ai(cmd.player_id):   # nobody plays in an AI's place
			session.apply(cmd)
			accepted = session.last_error == ""
	if accepted:
		_update_all(peer, n)
	else:
		# Not why: last_error speaks of real card ids.
		_send(peer, {"type": "refused", "answers": n})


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
	_send(peer, {"type": "update", "answers": n, "events": events,
			"look": StateCodec.encode(view.look(session))})


# Made of nothing but what a move is made of? What it means is the session's
# business; this is so that reading it can't go wrong.
static func _is_plain(value: Variant, depth: int = 0) -> bool:
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return true
		TYPE_ARRAY:
			return depth < MAX_DEPTH and value.all(
					func(item: Variant) -> bool: return _is_plain(item, depth + 1))
		TYPE_DICTIONARY:
			return depth < MAX_DEPTH and value.keys().all(func(key: Variant) -> bool:
				return key is String and _is_plain(value[key], depth + 1))
	return false
