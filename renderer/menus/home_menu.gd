class_name HomeMenu
extends Node

# The first screen: what do you want to do? Local Game, Online Game and Load Game
# are pages opened over it; each ends in a game (Screens.table) or comes back.

const SHADE := Color(0.05, 0.07, 0.09, 1.0)

var _layer: CanvasLayer
var _message: Label
var _continue_btn: Button
var _continue_note: Label
var _page: CanvasLayer = null


func _ready() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = Layers.MENU
	add_child(_layer)
	var column := MenuKit.panel(_layer, "WoW TCG", 420, SHADE)
	_continue_btn = MenuKit.button(column, "Continue", _on_continue)
	_continue_note = MenuKit.label(column, "", 12)
	MenuKit.button(column, "Load Game", open_page.bind("load"))
	MenuKit.button(column, "Local Game", open_page.bind("local"))
	MenuKit.button(column, "Online Game", open_page.bind("online"))
	MenuKit.button(column, "Deck Editor", func() -> void: Screens.deck_editor(get_tree()))
	var settings := MenuKit.button(column, "Settings", func() -> void: pass)
	settings.disabled = true   # to come: there is no settings page yet
	settings.tooltip_text = "Not available yet"
	MenuKit.button(column, "Quit Game", func() -> void: Screens.quit(get_tree()))
	_message = MenuKit.label(column, "", 14, Palette.WARNING)
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_show_menu()
	_message.text = Screens.message
	_message.visible = Screens.message != ""
	var first := Screens.page
	Screens.message = ""
	Screens.page = ""
	if first != "":
		open_page(first)


func open_page(which: String) -> void:
	_message.visible = false
	match which:
		"local":
			var local := LocalGameScreen.new()
			local.chosen.connect(func(request: Dictionary) -> void: Screens.table(get_tree(), request))
			_page = local
		"load":
			var list := LoadGameScreen.new()
			list.chosen.connect(_load)
			_page = list
		"online":
			var online := OnlineScreen.open(self, Screens.database())
			online.started.connect(func(host: MatchHost, client: MatchClient) -> void:
				Screens.table(get_tree(), {"kind": "online", "host": host, "client": client}))
			_page = online
	if _page.get_parent() == null:
		_page.layer = Layers.MENU
		add_child(_page)
	_page.connect("cancelled", _show_menu)
	_layer.visible = false


# Back to the menu itself. The saves may have changed meanwhile.
func _show_menu() -> void:
	if _page:
		_page.queue_free()
		_page = null
	_layer.visible = true
	var latest := SavedGame.latest()
	_continue_btn.disabled = latest.is_empty()
	_continue_note.text = latest.get("title", "No saved game")


func _on_continue() -> void:
	_load(SavedGame.latest()["path"])


func _load(path: String) -> void:
	Screens.table(get_tree(), {"kind": "saved", "path": path})


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and (_page is LocalGameScreen or _page is LoadGameScreen):
		_show_menu()
