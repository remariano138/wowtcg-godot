class_name LoadGameScreen
extends CanvasLayer

# Every saved game, the newest first.

signal chosen(path: String)
signal cancelled

var _list: VBoxContainer


func _ready() -> void:
	var column := MenuKit.panel(self, "Load Game", 860, HomeMenu.SHADE)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 480)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 10)
	scroll.add_child(_list)
	MenuKit.button(column, "Back", func() -> void: cancelled.emit())
	_fill()


func _fill() -> void:
	for child in _list.get_children():
		child.queue_free()
	var saves := SavedGame.list()
	if saves.is_empty():
		MenuKit.label(_list, "No saved game yet.\nA local game is saved as each turn begins, or from its menu (Esc).")
	for save: Dictionary in saves:
		_add(save)


func _add(save: Dictionary) -> void:
	var row := MenuKit.row(_list)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(texts)
	var title := MenuKit.label(texts, save["title"], 16, Color.WHITE)
	var when: String = Time.get_datetime_string_from_unix_time(
			int(save["saved_at"]) + int(Time.get_time_zone_from_system()["bias"]) * 60, true).left(16)
	var note := MenuKit.label(texts, "%s   %s" % ["Automatic save" if save["auto"] else "Saved by you", when], 12)
	for l: Label in [title, note]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var path: String = save["path"]
	var load_btn := MenuKit.button(row, "Load", func() -> void: chosen.emit(path), Vector2(110, 40))
	if save["problem"] != "":
		load_btn.disabled = true
		note.text += "   " + save["problem"]
		note.add_theme_color_override("font_color", Palette.WARNING)
	MenuKit.button(row, "Delete", func() -> void:
		MenuKit.ask(self, "Delete this saved game?\n\n%s" % save["title"], "Delete", func() -> void:
			SavedGame.delete(path)
			_fill()), Vector2(110, 40))
