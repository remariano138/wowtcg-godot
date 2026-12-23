class_name MatchTransport
extends RefCounted

# One end of a connection between a host and its screens (network plan § 3.5).
# It carries messages — dictionaries of plain data — and knows nothing of what
# they say: MatchHost and MatchClient do. Messages arrive complete and in order.
#
# `peer` is the other end: a screen's number seen from the host, HOST seen from
# a screen.

const HOST := 1

signal received(peer: int, message: Dictionary)
# Somebody can be reached, or no longer can. Not for a loopback, whose ends are
# there from the start.
signal joined(peer: int)
signal left(peer: int)


func send(_peer: int, _message: Dictionary) -> void:
	push_error("MatchTransport.send: to be written by each transport")


# To be called every frame, for a transport whose messages take time.
func poll() -> void:
	pass


func close() -> void:
	pass
