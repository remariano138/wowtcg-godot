class_name MenuKit
extends RefCounted

# The common look of the menus: a panel in the middle of a dark screen, and what
# goes in it.

const NOTE := Color(0.7, 0.7, 0.75)
const BUTTON := Vector2(260, 44)


# A centred panel over a `shade`, both in `parent`. Returns the column to fill.
static func panel(parent: Node, title: String, width: float, shade: Color) -> VBoxContainer:
	var back := ColorRect.new()
	back.color = shade
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(back)
	var centre := CenterContainer.new()
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(centre)
	var frame := PanelContainer.new()
	frame.custom_minimum_size = Vector2(width, 0)
	centre.add_child(frame)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 28)
	frame.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 14)
	margin.add_child(column)
	label(column, title, 24, Palette.TITLE)
	return column


static func row(parent: Node) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 14)
	parent.add_child(box)
	return box


static func label(parent: Node, text: String, size := 14, color := NOTE) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	parent.add_child(l)
	return l


static func button(parent: Node, text: String, action: Callable, size := BUTTON) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = size
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	b.pressed.connect(action)
	parent.add_child(b)
	return b


# A yes/no question. It frees itself once answered.
static func ask(parent: Node, text: String, yes: String, action: Callable) -> ConfirmationDialog:
	var dialog := ConfirmationDialog.new()
	dialog.title = "Are you sure?"
	dialog.dialog_text = text
	dialog.ok_button_text = yes
	dialog.confirmed.connect(action)
	parent.add_child(dialog)
	dialog.popup_centered()
	# Only now: opening it changes its visibility too.
	dialog.visibility_changed.connect(dialog.queue_free, CONNECT_DEFERRED)
	return dialog
