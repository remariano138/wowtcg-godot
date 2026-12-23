class_name PauseMenu
extends CanvasLayer

# Esc during a game. It only says what was clicked: the table does it.

signal resumed
signal settings_wanted
signal save_wanted
signal home_wanted
signal quit_wanted

var note: Label
var save_btn: Button


# `cannot_save` says why, "" when it can be.
static func open(parent: Node, text: String, cannot_save: String) -> PauseMenu:
	var menu := PauseMenu.new()
	menu.layer = Layers.PAUSE
	var column := MenuKit.panel(menu, "Menu", 380, Color(0.03, 0.05, 0.07, 0.7))
	MenuKit.button(column, "Resume  [Esc]", menu.resumed.emit)
	MenuKit.button(column, "Game Settings", menu.settings_wanted.emit)
	menu.save_btn = MenuKit.button(column, "Save Game", menu.save_wanted.emit)
	menu.save_btn.disabled = cannot_save != ""
	MenuKit.button(column, "Main Menu", menu.home_wanted.emit)
	MenuKit.button(column, "Quit Game", menu.quit_wanted.emit)
	menu.note = MenuKit.label(column, cannot_save if cannot_save != "" else text, 13)
	menu.note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(menu)
	return menu
