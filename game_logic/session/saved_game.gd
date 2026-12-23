class_name SavedGame
extends RefCounted

# The one local game a player can come back to: saved by itself as each turn
# begins, replaced by the next one. Closing the game after a mistake and
# continuing goes back to the start of the turn.
#
# The file is the player's, in their own folder (user://), never the game's.
#
# It holds the match's record — seed, decks and moves — so loading plays the game
# again up to there. The LAST move, the one that ended the turn before, is kept
# apart: the screen draws the board as it was, then plays that move as in any
# game, and whatever the new turn asks for opens by itself.
#
#   {"version", "record", "ai_rng", "ais", "table"}   `table` is the screen's own

const DEFAULT_PATH := "user://saves/current_game.json"

static var path := DEFAULT_PATH   # tests write elsewhere

var session: MatchSession    # just before `last_move`
var last_move: MatchCommand
var events: Array = []       # everything that happened until then
var table: Dictionary = {}

var _data: Dictionary = {}


# False when the file couldn't be written.
static func write(session: MatchSession, p_table: Dictionary) -> bool:
	var ais := {}
	for pid: String in session.state.seats():
		if session.is_ai(pid):
			ais[pid] = StateCodec.save_fields(session._ais[pid])
	var text := JSON.stringify({"version": GameVersion.mine(), "record": session.record(),
			"ai_rng": str(session.state.ai_rng.state), "ais": ais, "table": p_table})
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	# Written aside first: a crash half-way must not cost the save before it.
	var file := FileAccess.open(path + ".new", FileAccess.WRITE)
	if file == null or not file.store_string(text):
		return false
	file.close()
	return DirAccess.rename_absolute(path + ".new", path) == OK


# What the file says about itself, {} when there is no readable save.
static func peek() -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary:
		return {}
	for key in ["version", "record", "ais", "table"]:
		if not json.data.get(key) is Dictionary:
			return {}
	return json.data


# Rebuild the match, with `ais` (player_id → a new BaseAI) in the seats they had.
# Returns why it can't be, "" when it could.
func open(db: CardDatabase, ais: Dictionary) -> String:
	_data = peek()
	if _data.is_empty():
		return "The saved game can't be read."
	var saved: Dictionary = _data["version"]
	var mine := GameVersion.mine()
	if saved.get("protocol") != mine["protocol"] or saved.get("state") != mine["state"] \
			or saved.get("cards") != mine["cards"]:
		return "This game was saved with another version of the rules or cards."
	var record: Dictionary = _data["record"]
	var moves: Array = record.get("commands", [])
	if moves.is_empty():
		return "The saved game can't be read."
	last_move = MatchCommand.from_dict(moves.pop_back())
	session = MatchSession.replay(db, record, events)
	if session.last_error != "":
		return "The saved game can't be played again (%s)." % session.last_error
	for pid: String in _data["ais"]:
		if ais.get(pid) == null:
			return "The AI of this saved game is not there any more."
		StateCodec.load_fields(ais[pid], _data["ais"][pid])
		session.set_ai(pid, ais[pid])
	session.state.ai_rng.state = int(_data["ai_rng"])
	table = _data["table"]
	return ""
