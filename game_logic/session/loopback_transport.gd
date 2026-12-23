class_name LoopbackTransport
extends MatchTransport

# Host and screens in the same program: solo, hotseat, tests. Messages still
# travel as bytes, so nothing gets through here that a network wouldn't carry.
#
#   var host_end := LoopbackTransport.new()
#   var screen_end := host_end.join()
#
# They arrive at once, inside send(), unless `delay` is set: then after that many
# polls. That is how the tests imitate a distant host.

var delay: int:
	get: return _wire["delay"]
	set(value): _wire["delay"] = value

var first_screen := HOST + 1   # the number the first one gets

var _wire := {"delay": 0}   # shared by every end
var _id := HOST
var _host: WeakRef = null   # weak: the host's end holds the screens' ends
var _screens: Dictionary = {}   # peer → LoopbackTransport, on the host's end
var _mail: Array = []   # [polls left, sender, bytes], oldest first


# A new screen's end.
func join() -> LoopbackTransport:
	var end := LoopbackTransport.new()
	end._wire = _wire
	end._id = first_screen + _screens.size()
	end._host = weakref(self)
	_screens[end._id] = end
	return end


func has_screen(peer: int) -> bool:
	return _screens.has(peer)


func send(peer: int, message: Dictionary) -> void:
	var to: LoopbackTransport = _screens.get(peer) if _host == null else _host.get_ref()
	if to == null:
		return   # nobody there any more
	var bytes := var_to_bytes(message)
	if delay <= 0 and to._mail.is_empty():
		to.received.emit(_id, bytes_to_var(bytes))
	else:
		to._mail.append([delay, _id, bytes])


func poll() -> void:
	for letter in _mail:
		letter[0] -= 1
	while not _mail.is_empty() and _mail[0][0] <= 0:
		var letter: Array = _mail.pop_front()
		received.emit(letter[1], bytes_to_var(letter[2]))
