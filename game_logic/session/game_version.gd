class_name GameVersion
extends RefCounted

# Can two copies of the game play together? Both compute the rules on what they
# see, so they need the same cards and the same state, not just the same
# messages.

# Raise it when the messages (MatchHost) or the rules change in a way the two
# others don't show.
const PROTOCOL := 1

const SAME := ""
const OTHER_GAME := "other_version"
const OTHER_CARDS := "other_cards"

static var _mine: Dictionary = {}


static func mine() -> Dictionary:
	if _mine.is_empty():
		_mine = {"protocol": PROTOCOL, "state": StateCodec.schema(), "cards": _cards()}
	return _mine


# SAME, or what is different. `theirs` comes from the network: anything goes.
static func difference(theirs: Variant) -> String:
	if not theirs is Dictionary:
		return OTHER_GAME
	for key in ["protocol", "state"]:
		if not is_same(theirs.get(key), mine()[key]):
			return OTHER_GAME
	return SAME if is_same(theirs.get("cards"), mine()["cards"]) else OTHER_CARDS


# The card files, whichever line endings Git gave them on this computer.
static func _cards() -> String:
	var text := ""
	for path in [CardDatabase.CARDS_PATH, CardDatabase.TOKENS_PATH]:
		text += FileAccess.get_file_as_string(path).replace("\r", "")
	return text.sha256_text().left(16)
