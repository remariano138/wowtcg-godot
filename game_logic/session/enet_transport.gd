class_name EnetTransport
extends MatchTransport

# Host and screens on different computers, over ENet (network plan A10-1).
#
#   var host := EnetTransport.host()          then joined / left, per guest
#   var guest := EnetTransport.join("192.168.1.20")   then joined or left
#
# Nothing moves without poll(). A connection only counts — `joined`, messages —
# once the guest has said hello with the same game (GameVersion); anything else
# is turned away and never reaches MatchHost. When it ends, `left` tells both
# sides, and `reason` says why on the guest's: one of the constants below, or what
# GameVersion.difference() found.
#
# ON THE WIRE a message is 4 bytes of size, then var_to_bytes() of it, compressed
# with Zstandard. The size comes first so that nobody can send a small packet
# that unfolds into gigabytes. No object ever comes out of bytes_to_var().

const DEFAULT_PORT := 24750
const NO_ANSWER := "no_answer"         # nobody there, or a firewall in between
const LOST := "lost"                   # it was there, and is gone
const FULL := "full"

const HELLO_MSEC := 5000               # to connect, then to say hello
const SILENCE_MSEC := 10000            # without a sign of life: gone
const MAX_FROM_GUEST := 1 << 16        # a move is a few hundred bytes…
const MAX_FROM_HOST := 1 << 23         # …a whole match, about a hundred thousand
const MAX_MESSAGES := 200              # from one guest, per second
const SPARE_CONNECTIONS := 4           # room to tell one guest too many it's full

var reason := ""
var port: int:
	get: return _enet.get_local_port() if _enet else 0

var _enet: ENetConnection
var _is_host := false
var _max_guests := 1
var _links: Dictionary = {}   # peer → Link
var _last_id := HOST


# One connection, admitted or not.
class Link:
	var id := 0
	var enet: ENetPacketPeer
	var admitted := false
	var deadline := 0      # to be admitted, then gone
	var window := 0        # the second under way, and what came in it
	var received := 0


# Null when the port is taken. `address` "*" listens to every network.
static func host(p_port: int = DEFAULT_PORT, max_guests: int = 1, address: String = "*") -> EnetTransport:
	var t := EnetTransport.new()
	t._is_host = true
	t._max_guests = max_guests
	t._enet = ENetConnection.new()
	if t._enet.create_host_bound(address, p_port, max_guests + SPARE_CONNECTIONS, 1) != OK:
		return null
	return t


# Null when `address` makes no sense. Whether anybody answers comes later.
static func join(address: String, p_port: int = DEFAULT_PORT) -> EnetTransport:
	var t := EnetTransport.new()
	t._enet = ENetConnection.new()
	if t._enet.create_host(1, 1) != OK:
		return null
	var peer := t._enet.connect_to_host(address, p_port, 1)
	if peer == null:
		return null
	t._add_link(peer, HOST)
	return t


func send(peer: int, message: Dictionary) -> void:
	var link: Link = _links.get(peer)
	if link and link.admitted:
		_send(link, message)


func poll() -> void:
	if _enet == null:
		return
	while _enet != null:   # a handler may close us
		var event := _enet.service(0)
		match event[0]:
			ENetConnection.EVENT_CONNECT:
				_on_connect(event[1])
			ENetConnection.EVENT_DISCONNECT:
				_on_disconnect(event[1])
			ENetConnection.EVENT_RECEIVE:
				_on_packet(event[1], (event[1] as ENetPacketPeer).get_packet())
			_:
				break
	for link: Link in _links.values():
		if not link.admitted and Time.get_ticks_msec() > link.deadline:
			_drop(link, NO_ANSWER)


# Leave, telling the others at once. No signal: whoever closes knows.
func close() -> void:
	if _enet == null:
		return
	for link: Link in _links.values():
		link.enet.peer_disconnect_now()
	_links.clear()
	_enet.flush()
	_enet.destroy()
	_enet = null


# ── Connections ───────────────────────────────────────────────────────────────

func _add_link(peer: ENetPacketPeer, id: int) -> Link:
	var link := Link.new()
	link.id = id
	link.enet = peer
	link.deadline = Time.get_ticks_msec() + HELLO_MSEC
	_links[id] = link
	peer.set_meta("link", id)
	return link


func _link_of(peer: ENetPacketPeer) -> Link:
	return _links.get(peer.get_meta("link", 0))


func _on_connect(peer: ENetPacketPeer) -> void:
	peer.set_timeout(0, SILENCE_MSEC, SILENCE_MSEC)
	if _is_host:
		_last_id += 1
		_add_link(peer, _last_id)
	else:
		_send(_links[HOST], {"type": "hello", "game": GameVersion.mine()})


func _on_disconnect(peer: ENetPacketPeer) -> void:
	var link := _link_of(peer)
	if link:
		_forget(link, LOST if link.admitted else NO_ANSWER)


func _drop(link: Link, why: String) -> void:
	link.enet.peer_disconnect_now()
	_enet.flush()
	_forget(link, why)


func _forget(link: Link, why: String) -> void:
	_links.erase(link.id)
	if not _is_host and reason == "":
		reason = why
	if link.admitted or not _is_host:
		left.emit(link.id)


# ── Messages ──────────────────────────────────────────────────────────────────

func _on_packet(peer: ENetPacketPeer, bytes: PackedByteArray) -> void:
	var link := _link_of(peer)
	if link == null:
		return
	if _is_host and _is_flooding(link):
		_drop(link, LOST)
		return
	var message: Variant = unpack(bytes, MAX_FROM_GUEST if _is_host else MAX_FROM_HOST)
	if message == null:
		_drop(link, LOST)   # that is no copy of our game
	elif link.admitted:
		received.emit(link.id, message)
	elif _is_host:
		_admit(link, message)
	elif message.get("type") == "welcome":
		link.admitted = true
		joined.emit(link.id)
	elif message.get("type") == "sorry":
		_drop(link, str(message.get("reason", LOST)))


func _admit(link: Link, hello: Dictionary) -> void:
	if hello.get("type") != "hello":
		_drop(link, LOST)
		return
	var guests := _links.values().filter(func(l: Link) -> bool: return l.admitted).size()
	var why := FULL if guests >= _max_guests else GameVersion.difference(hello.get("game"))
	if why != "":
		# It hangs up on reading this; the deadline sees to one that doesn't.
		_send(link, {"type": "sorry", "reason": why})
		return
	link.admitted = true
	_send(link, {"type": "welcome"})
	joined.emit(link.id)


func _is_flooding(link: Link) -> bool:
	var second := Time.get_ticks_msec() / 1000
	if second != link.window:
		link.window = second
		link.received = 0
	link.received += 1
	return link.received > MAX_MESSAGES


func _send(link: Link, message: Dictionary) -> void:
	link.enet.send(0, pack(message), ENetPacketPeer.FLAG_RELIABLE)


static func pack(message: Dictionary) -> PackedByteArray:
	var raw := var_to_bytes(message)
	var out := PackedByteArray()
	out.resize(4)
	out.encode_u32(0, raw.size())
	out.append_array(raw.compress(FileAccess.COMPRESSION_ZSTD))
	return out


# Null when it is not a message of at most `limit` bytes.
static func unpack(bytes: PackedByteArray, limit: int) -> Variant:
	if bytes.size() < 5 or bytes.size() > limit:
		return null
	var size := bytes.decode_u32(0)
	if size == 0 or size > limit:
		return null
	# Checked before it is opened: both would log an error for a stranger's bytes.
	if bytes.size() < 9 or bytes.decode_u32(4) != 0xFD2FB528:   # Zstandard's mark
		return null
	var raw := bytes.slice(4).decompress(size, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != size or size < 8 or raw.decode_u32(0) & 0xFFFF != TYPE_DICTIONARY:
		return null
	var message: Variant = bytes_to_var(raw)
	return message if message is Dictionary else null
