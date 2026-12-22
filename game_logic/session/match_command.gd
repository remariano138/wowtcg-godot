class_name MatchCommand
extends RefCounted

# A player's answer to a pending decision, as plain data: which decision
# (kind — the name of the StackResolver choose_* / decline_* call it stands
# for), who answers (player_id, the seat), and the answer itself (value: a card
# id, a yes/no, a list of card ids, or null for a decline). Being plain data,
# it can be logged, replayed, and sent over the network; MatchCommands.apply()
# is what turns it into a state change. See network plan § 3.2.

var kind: String = ""
var player_id: String = ""
var value: Variant = null
# The number of commands already played when this one was written; -1 = don't
# care. Lets MatchSession refuse a late or doubled command.
var seq: int = -1


static func make(p_kind: String, p_player: String, p_value: Variant = null) -> MatchCommand:
	var c := MatchCommand.new()
	c.kind = p_kind
	c.player_id = p_player
	c.value = p_value
	return c


func to_dict() -> Dictionary:
	return {"kind": kind, "player_id": player_id, "value": value, "seq": seq}


static func from_dict(d: Dictionary) -> MatchCommand:
	var c := make(str(d.get("kind", "")), str(d.get("player_id", "")), d.get("value"))
	c.seq = int(d.get("seq", -1))
	return c
