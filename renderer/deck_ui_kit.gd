class_name DeckUiKit
extends RefCounted

# Shared building blocks of the two deck screens — the deck editor
# (renderer/deck_editor/deck_editor.gd) and the side-deck swapper
# (renderer/side_deck_swapper.gd). Both list cards the same way, so the look,
# the wording and the Alt inspector live here once (issue #10) instead of being
# copied between them.

# Row font colour by rarity (Common keeps the default grey).
const RARITY_COLORS := {
	"Uncommon": Color(0.35, 0.95, 0.35),
	"Rare": Color(0.35, 0.6, 1.0),
	"Epic": Color(0.75, 0.4, 1.0),
}
const LEGAL_COLOR := "#80ff80"
const ERROR_COLOR := "#ff8080"
const INSPECTOR_SIZE := Vector2(300, 420)


# Buttons are laid out in HBoxes that will happily squeeze them, so each one
# asks for room for its own label rather than relying on the container.
static func add_button(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.clip_text = false
	b.custom_minimum_size = Vector2(max(78.0, text.length() * 9.5 + 24.0), 32)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


static func make_list() -> ItemList:
	var l := ItemList.new()
	l.size_flags_vertical = Control.SIZE_EXPAND_FILL
	l.select_mode = ItemList.SELECT_SINGLE
	l.add_theme_font_size_override("font_size", 16)
	l.tooltip_text = ""
	return l


static func cost_text(def: CardDef) -> String:
	if def.cost_x:
		return ("%d+X" % def.cost_base) if def.cost_base > 0 else "X"
	return "cost %d" % def.cost if def.cost >= 0 else "no cost"


# Colour a list row by the card's rarity. The row's own tooltip is switched off:
# the Alt inspector is the reading aid, and a tooltip would sit on top of it.
static func apply_rarity(list: ItemList, idx: int, def: CardDef) -> void:
	list.set_item_tooltip_enabled(idx, false)
	if RARITY_COLORS.has(def.rarity):
		list.set_item_custom_fg_color(idx, RARITY_COLORS[def.rarity])


# The legality panel's text: `ok_text` in green when there is no error,
# otherwise every error in red, one per line.
static func legality_bbcode(errors: Array, ok_text: String) -> String:
	if errors.is_empty():
		return "[color=%s]%s[/color]" % [LEGAL_COLOR, ok_text]
	return "[color=%s]%s[/color]" % [ERROR_COLOR, "\n".join(errors)]


# The Alt inspector of a deck screen: while Alt is held, the image of the card
# under the mouse is shown magnified beside it. The screen only says which card
# that is, through `hovered_id` (() -> card_def_id, "" for none); this node
# listens to the keyboard and mouse itself and caches the loaded images.
# A screen that hands control to another one (the editor opening the swapper)
# calls set_active(false), so only one inspector runs at a time.
class Inspector extends CanvasLayer:
	var _db: CardDatabase
	var _hovered_id: Callable
	var _rect: TextureRect
	var _tex_cache: Dictionary = {}

	func _init(db: CardDatabase, hovered_id: Callable, canvas_layer: int) -> void:
		_db = db
		_hovered_id = hovered_id
		layer = canvas_layer
		_rect = TextureRect.new()
		_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_rect.size = INSPECTOR_SIZE
		_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_rect.visible = false
		add_child(_rect)

	func set_active(active: bool) -> void:
		set_process_input(active)
		if not active:
			_rect.visible = false

	func is_showing() -> bool:
		return _rect.visible

	func _input(event: InputEvent) -> void:
		if event is InputEventKey and (event as InputEventKey).keycode == KEY_ALT:
			refresh()
		elif event is InputEventMouseMotion:
			refresh()

	func refresh() -> void:
		if not Input.is_key_pressed(KEY_ALT):
			_rect.visible = false
			return
		var tex := texture_for(String(_hovered_id.call()))
		if tex == null:
			_rect.visible = false
			return
		_rect.texture = tex
		var mouse := get_viewport().get_mouse_position()
		var vp := get_viewport().get_visible_rect().size
		_rect.position = Vector2(
			clamp(mouse.x + 24, 0.0, vp.x - INSPECTOR_SIZE.x),
			clamp(mouse.y - INSPECTOR_SIZE.y * 0.5, 0.0, vp.y - INSPECTOR_SIZE.y))
		_rect.visible = true

	func texture_for(card_def_id: String) -> Texture2D:
		if card_def_id == "":
			return null
		if _tex_cache.has(card_def_id):
			return _tex_cache[card_def_id]
		var def := _db.get_def(card_def_id)
		var tex: Texture2D = null
		if def and def.image_path != "" and def.image_path != "No match":
			var p := "res://" + def.image_path.replace("\\", "/")
			if ResourceLoader.exists(p):
				tex = load(p)
		_tex_cache[card_def_id] = tex
		return tex
