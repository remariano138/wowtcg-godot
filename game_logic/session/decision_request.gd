class_name DecisionRequest
extends RefCounted

# A question the engine is asking one seat, as plain data: WHO must answer
# (player_id), WHAT is asked (kind — the MatchCommand kind that answers it), and
# the legal ANSWERS (options). The counterpart of MatchCommand: the host sends a
# DecisionRequest, the client sends a MatchCommand back. Built from the state by
# DecisionRequests.current(). See network plan § 3.4.
#
# Addressed to player_id ONLY: options can name hidden cards (a hand, a deck
# search), so it must never be broadcast to the other seats.

var kind: String = ""
var player_id: String = ""
# Legal values: instance ids, quest-mode strings, or [true, false].
var options: Array = []
# How many options one answer carries. A list answer (value is an Array) has
# is_list set; every other answer is a single value.
var is_list: bool = false
var min_picks: int = 1
var max_picks: int = 1
# How to say no: "" = mandatory, otherwise the MatchCommand kind that declines
# (its own kind when an empty value is the refusal).
var decline_kind: String = ""
# What the question is about, for display: source card, cost, amount…
var context: Dictionary = {}


func can_decline() -> bool:
	return decline_kind != ""


# The command that answers this request with `value`.
func answer(value: Variant) -> MatchCommand:
	return MatchCommand.make(kind, player_id, value)


# The command that refuses, or null when the decision is mandatory.
func decline() -> MatchCommand:
	if decline_kind == "":
		return null
	var refusal: Variant = null
	if decline_kind == kind:
		refusal = ""
	return MatchCommand.make(decline_kind, player_id, refusal)


# Is `value` one of the answers on offer? (A refusal goes through decline().)
func allows(value: Variant) -> bool:
	if not is_list:
		return value in options
	if typeof(value) != TYPE_ARRAY:
		return false
	var picks: Array = value
	if picks.size() < min_picks or picks.size() > max_picks:
		return false
	for i in picks.size():
		if picks[i] not in options or picks.find(picks[i]) != i:
			return false
	return true


func to_dict() -> Dictionary:
	return {
		"kind": kind, "player_id": player_id, "options": options.duplicate(),
		"is_list": is_list, "min_picks": min_picks, "max_picks": max_picks,
		"decline_kind": decline_kind, "context": context.duplicate(true),
	}


static func from_dict(d: Dictionary) -> DecisionRequest:
	var r := DecisionRequest.new()
	r.kind = str(d.get("kind", ""))
	r.player_id = str(d.get("player_id", ""))
	r.options = (d.get("options", []) as Array).duplicate()
	r.is_list = bool(d.get("is_list", false))
	r.min_picks = int(d.get("min_picks", 1))
	r.max_picks = int(d.get("max_picks", 1))
	r.decline_kind = str(d.get("decline_kind", ""))
	r.context = (d.get("context", {}) as Dictionary).duplicate(true)
	return r
