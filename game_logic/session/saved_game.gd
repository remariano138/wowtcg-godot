class_name SavedGame
extends RefCounted

# The local games a player can come back to. One is saved by itself as each turn
# begins, replaced by the next turn's and by the next game's: closing the game
# after a mistake and continuing goes back to the start of the turn. The others
# are the ones the player saved.
#
# The files are the player's, in their own folder (user://), never the game's.
#
# Each holds the match's record — seed, decks and moves — so loading plays the game
# again up to there. The LAST move, the one that ended the turn before, is kept
# apart: the screen draws the board as it was, then plays that move as in any
# game, and whatever the new turn asks for opens by itself. That only works when
# nothing older was under way: see can_save().
#
#   {"version", "saved_at", "record", "ai_rng", "ais", "table"}   `table` is the
#                                                  screen's own, with a "title"

const PLAYERS_FOLDER := "user://saves"
const AUTO := "current_game.json"

static var folder := PLAYERS_FOLDER   # tests write elsewhere

var session: MatchSession    # just before `last_move`
var last_move: MatchCommand
var events: Array = []       # everything that happened until then
var table: Dictionary = {}

var _data: Dictionary = {}


static func auto_path() -> String:
	return folder.path_join(AUTO)


# A name nobody has yet.
static func new_path() -> String:
	var stem := folder.path_join(Time.get_datetime_string_from_system().replace("T", "_").replace(":", "-"))
	var path := stem + ".json"
	var n := 2
	while FileAccess.file_exists(path):
		path = "%s_%d.json" % [stem, n]
		n += 1
	return path


# Is the match at rest: no question, no link on the chain, no combat?
static func can_save(session: MatchSession) -> bool:
	var s := session.state
	return session.phase == "playing" and not session._seats_record.is_empty() \
			and session.request() == null and session.searching.is_empty() and s.pending_actions.is_empty() \
			and s.combat_attacker == "" and not s.combat_attack_window and not s.combat_defend_window


# False when the file couldn't be written.
static func write(session: MatchSession, p_table: Dictionary, path: String) -> bool:
	var ais := {}
	for pid: String in session.state.seats():
		if session.is_ai(pid):
			ais[pid] = StateCodec.save_fields(session._ais[pid])
	var text := JSON.stringify({"version": GameVersion.mine(),
			"saved_at": Time.get_unix_time_from_system(), "record": session.record(),
			"ai_rng": str(session.state.ai_rng.state), "ais": ais, "table": p_table})
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	# Written aside first: a crash half-way must not cost the save before it.
	var file := FileAccess.open(path + ".new", FileAccess.WRITE)
	if file == null or not file.store_string(text):
		return false
	file.close()
	return DirAccess.rename_absolute(path + ".new", path) == OK


# What the file says about itself, {} when there is no readable save.
static func peek(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary:
		return {}
	for key in ["version", "record", "ais", "table"]:
		if not json.data.get(key) is Dictionary:
			return {}
	return json.data


# Every save, the newest first: {"path", "title", "saved_at", "auto", "problem"},
# the last one "" when it can be played.
static func list() -> Array:
	var saves: Array = []
	if not DirAccess.dir_exists_absolute(folder):
		return saves
	for file in DirAccess.get_files_at(folder):
		var data := peek(folder.path_join(file)) if file.ends_with(".json") else {}
		if not data.is_empty():
			saves.append({"path": folder.path_join(file), "title": str(data["table"].get("title", file)),
					"saved_at": float(data.get("saved_at", FileAccess.get_modified_time(folder.path_join(file)))), "auto": file == AUTO, "problem": _problem(data)})
	saves.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["saved_at"] > b["saved_at"])
	return saves


# What "Continue" continues, {} when there is nothing to.
static func latest() -> Dictionary:
	for save: Dictionary in list():
		if save["problem"] == "":
			return save
	return {}


static func delete(path: String) -> void:
	DirAccess.remove_absolute(path)


static func _problem(data: Dictionary) -> String:
	var mine := GameVersion.mine()
	for key in ["protocol", "state", "cards"]:
		if data["version"].get(key) != mine[key]:
			return "Saved with another version of the rules or cards."
	return ""


# Rebuild the match, with `ais` (player_id → a new BaseAI) in the seats they had.
# Returns why it can't be, "" when it could.
func open(path: String, db: CardDatabase, ais: Dictionary) -> String:
	_data = peek(path)
	if _data.is_empty():
		return "The saved game can't be read."
	if _problem(_data) != "":
		return _problem(_data)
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
