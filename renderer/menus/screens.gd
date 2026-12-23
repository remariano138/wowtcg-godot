class_name Screens
extends RefCounted

# Going from one screen of the program to another. There are three, each a scene:
#
#   HOME         the first one: menu, and the pages that prepare a game
#   TABLE        plays the game it was asked for, nothing else
#   DECK_EDITOR
#
# A screen never opens another by itself, so what one leaves for the next goes
# through here:
#   Screens.table(tree, {"kind": "local", …})   see playtest.gd, _take_request()
#   Screens.home(tree, "why we are back", "local")

const HOME := "res://home.tscn"
const TABLE := "res://playtest.tscn"
const DECK_EDITOR := "res://deck_editor.tscn"

# What the table has to play, until it takes it.
static var request: Dictionary = {}
# What Home says as it opens, and the page it opens on ("" = the menu).
static var message := ""
static var page := ""
# A test's own node: screens open inside it, and the test stays.
static var stage: Node = null

static var _db: CardDatabase = null


# Loaded once: it never changes while the program runs.
static func database() -> CardDatabase:
	if _db == null:
		_db = CardDatabase.new()
		_db.load_all()
	return _db


static func table(tree: SceneTree, what: Dictionary) -> void:
	request = what
	_go(tree, TABLE)


static func home(tree: SceneTree, why := "", on_page := "") -> void:
	message = why
	page = on_page
	_go(tree, HOME)


static func deck_editor(tree: SceneTree) -> void:
	_go(tree, DECK_EDITOR)


static func quit(tree: SceneTree) -> void:
	tree.quit()   # every scene leaves the tree first: an opponent is told there


static func _go(tree: SceneTree, path: String) -> void:
	if stage == null:
		tree.change_scene_to_file.call_deferred(path)
		return
	for child in stage.get_children():
		child.queue_free()
	stage.add_child.call_deferred(load(path).instantiate())
