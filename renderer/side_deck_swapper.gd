class_name SideDeckSwapper
extends Control

# The side-deck swapper: the between-games screen where a player exchanges
# cards between their main deck and their side deck, then locks in the deck
# they will play.
#
# INDEPENDENT OF THE GAME ENGINE, deliberately. It is handed a DeckDefinition
# and a CardDatabase, drives a SideDeckSwap (the pure model), and emits
# `locked_in(deck)` with the definition to play — it never touches GameState,
# GameManager or a runtime Deck, and the caller is free to use it from anywhere
# a deck is chosen. `cancelled` means the player backed out of the whole launch.
#
# Layout: MAIN DECK (left) and SIDE DECK (right), with ▶ / ◀ moving one copy;
# between them the SWAPS panel, which is the point of the screen — what went
# OUT of the main deck (red) and what came IN (green), read off the model's diff
# against the deck as it was loaded, so the player can always see exactly what
# they changed before committing.
#
# "Reset to" is the preset dropdown: Original (the deck as saved) plus every
# VALID named variation (DeckVariation — "anti weapons", "disarm"), applied by
# replaying its swaps on a reset deck, so a preset shows up in the OUT / IN
# panel exactly like a manual swap. In EDITOR mode (`allow_saving`) the screen
# also saves the swaps currently made as a new named variation, or deletes one;
# it mutates the deck definition and emits `variations_changed`, and the deck
# editor is what persists it.
#
# Lock In is gated on rule-100 legality (DeckManager.authorize_deck_def, the
# launcher's own check), so this screen can never hand back a deck the launcher
# would then refuse. Because a swap MOVES a card between the lists, the 60-card
# minimum and the 10-card side ceiling together already force 1-for-1 — there is
# no separate swap-count rule.

signal locked_in(deck: DeckDefinition)
signal cancelled
# Editor mode only: the deck's variation list changed (one saved or deleted).
# The swapper never writes to disk — the deck editor owns that.
signal variations_changed(variations: Array)

const RARITY_COLORS := {
	"Uncommon": Color(0.35, 0.95, 0.35),
	"Rare": Color(0.35, 0.6, 1.0),
	"Epic": Color(0.75, 0.4, 1.0),
}
const OUT_COLOR := Color(1.0, 0.45, 0.45)
const IN_COLOR := Color(0.45, 1.0, 0.55)
const INSPECTOR_SIZE := Vector2(300, 420)

var _db: CardDatabase
var _swap: SideDeckSwap
var _who := ""                       # "P1" / "Player 2" — whose deck this is
var _allow_saving := false           # editor mode: may create/delete variations
var _preset_ids: Array[String] = []  # "Reset to" index → variation name ("" = Original)

var _main_ids: Array[String] = []    # main list index → card_def_id
var _side_ids: Array[String] = []

var _title_lbl: Label
var _main_lbl: Label
var _side_lbl: Label
var _main_list: ItemList
var _side_list: ItemList
var _swaps_lbl: RichTextLabel
var _preset_opt: OptionButton
var _save_var_btn: Button
var _del_var_btn: Button
var _errors_lbl: RichTextLabel
var _desc_lbl: Label                # the selected variation's description
var _lock_btn: Button
var _inspector: TextureRect
var _tex_cache: Dictionary = {}


# The only entry point: `deck` is the deck as loaded from disk — it is COPIED,
# never modified. `who` names the player in the heading.
func setup(deck: DeckDefinition, db: CardDatabase, who: String, allow_saving := false) -> void:
	_db = db
	_who = who
	_allow_saving = allow_saving
	_swap = SideDeckSwap.from_deck(deck)
	_build_ui()
	_refresh()


func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.07, 0.09, 0.98)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 28)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 12)
	margin.add_child(root)

	_title_lbl = Label.new()
	_title_lbl.add_theme_font_size_override("font_size", 26)
	root.add_child(_title_lbl)
	var hint := Label.new()
	hint.text = "Swap cards between your main deck and your side deck, then lock in the deck you will play. Double-click or use ▶ / ◀ to move one copy. Hold Alt over a card to see it."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", Color(0.7, 0.75, 0.8))
	root.add_child(hint)

	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 14)
	root.add_child(split)

	# Main deck.
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(left)
	_main_lbl = Label.new()
	_main_lbl.add_theme_font_size_override("font_size", 18)
	left.add_child(_main_lbl)
	_main_list = _make_list()
	_main_list.item_activated.connect(func(_i): _take_out())
	left.add_child(_main_list)
	var lb := HBoxContainer.new()
	left.add_child(lb)
	_add_button(lb, "Take out ▶", _take_out)

	# Swaps panel — the whole reason this screen exists.
	var mid := VBoxContainer.new()
	mid.custom_minimum_size = Vector2(300, 0)
	split.add_child(mid)
	var sw := Label.new()
	sw.text = "Swaps"
	sw.add_theme_font_size_override("font_size", 18)
	mid.add_child(sw)
	_swaps_lbl = RichTextLabel.new()
	_swaps_lbl.bbcode_enabled = true
	_swaps_lbl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_swaps_lbl.add_theme_font_size_override("normal_font_size", 16)
	mid.add_child(_swaps_lbl)
	var rl := Label.new()
	rl.text = "Reset to:"
	mid.add_child(rl)
	_preset_opt = OptionButton.new()
	_preset_opt.tooltip_text = "Original is the deck as saved; the rest are this deck's named variations."
	_preset_opt.item_selected.connect(_on_preset_selected)
	mid.add_child(_preset_opt)
	_desc_lbl = Label.new()
	_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_desc_lbl.custom_minimum_size = Vector2(300, 0)
	_desc_lbl.add_theme_color_override("font_color", Color(0.8, 0.82, 0.7))
	_desc_lbl.visible = false
	mid.add_child(_desc_lbl)
	if _allow_saving:
		_save_var_btn = _add_button(mid, "Save swaps as variation…", _on_save_variation)
		_save_var_btn.tooltip_text = "Store the swaps above under a name, so one click sets them up before a game."
		_del_var_btn = _add_button(mid, "Delete this variation", _on_delete_variation)

	# Side deck.
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(right)
	# Hero portrait (tall crop), centered above the side deck — the column's
	# list is short, so the space is free.
	var hero_def: CardDef = _db.get_def(_swap.base_deck().hero_card_def_id) if _db != null else null
	var portrait: AtlasTexture = CardArt.tall(hero_def) if hero_def != null else null
	if portrait != null:
		var pic := TextureRect.new()
		pic.texture = portrait
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.custom_minimum_size = Vector2(0, 260)
		pic.tooltip_text = hero_def.card_name
		right.add_child(pic)
	_side_lbl = Label.new()
	_side_lbl.add_theme_font_size_override("font_size", 18)
	right.add_child(_side_lbl)
	_side_list = _make_list()
	_side_list.item_activated.connect(func(_i): _bring_in())
	right.add_child(_side_list)
	var rb := HBoxContainer.new()
	right.add_child(rb)
	_add_button(rb, "◀ Bring in", _bring_in)

	_errors_lbl = RichTextLabel.new()
	_errors_lbl.bbcode_enabled = true
	_errors_lbl.custom_minimum_size = Vector2(0, 76)
	root.add_child(_errors_lbl)

	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 12)
	btns.alignment = BoxContainer.ALIGNMENT_CENTER
	root.add_child(btns)
	_lock_btn = _add_button(btns, "Lock in deck", func(): locked_in.emit(_swap.deck))
	_lock_btn.custom_minimum_size = Vector2(220, 42)
	var back := _add_button(btns, "Back to menu", func(): cancelled.emit())
	back.custom_minimum_size = Vector2(160, 42)

	var layer := CanvasLayer.new()
	layer.layer = 30
	add_child(layer)
	_inspector = TextureRect.new()
	_inspector.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_inspector.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_inspector.size = INSPECTOR_SIZE
	_inspector.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_inspector.visible = false
	layer.add_child(_inspector)


func _add_button(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.clip_text = false
	b.custom_minimum_size = Vector2(max(78.0, text.length() * 9.5 + 24.0), 32)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _make_list() -> ItemList:
	var l := ItemList.new()
	l.size_flags_vertical = Control.SIZE_EXPAND_FILL
	l.select_mode = ItemList.SELECT_SINGLE
	l.add_theme_font_size_override("font_size", 16)
	return l


# ── Edits ─────────────────────────────────────────────────────────────────────

func _take_out() -> void:
	var sel := _main_list.get_selected_items()
	if sel.is_empty():
		return
	var row := sel[0]
	if _swap.take_out(_main_ids[row]):
		_refresh()
		_reselect(_main_list, row)


func _bring_in() -> void:
	var sel := _side_list.get_selected_items()
	if sel.is_empty():
		return
	var row := sel[0]
	if _swap.bring_in(_side_ids[row]):
		_refresh()
		_reselect(_side_list, row)


func _reselect(list: ItemList, row: int) -> void:
	if list.item_count == 0:
		return
	list.select(clamp(row, 0, list.item_count - 1))
	list.ensure_current_is_visible()


# ── State → widgets ───────────────────────────────────────────────────────────

func _refresh() -> void:
	var name := _swap.deck.display_name if _swap.deck.display_name != "" else _swap.deck.deck_id
	_title_lbl.text = "%s — side deck: %s" % [_who, name]
	_main_lbl.text = "Main deck   %d / %d" % [_swap.main_total(), DeckManager.TARGET_SIZE]
	_side_lbl.text = "Side deck   %d / %d" % [_swap.side_total(), DeckManager.SIDE_SIZE]
	_fill(_main_list, _swap.deck.card_entries, _main_ids)
	_fill(_side_list, _swap.deck.side_entries, _side_ids)
	_swaps_lbl.text = _swaps_bbcode()
	_refresh_presets()
	var errs := _swap.errors(_db)
	_errors_lbl.text = ("[color=#80ff80]Deck is legal — %s[/color]"
			% ("locked in as saved" if not _swap.has_changes() else "ready to lock in")) if errs.is_empty() \
		else "[color=#ff8080]" + "\n".join(errs) + "[/color]"
	# The launcher re-runs this very check, so an illegal deck must not leave.
	_lock_btn.disabled = not errs.is_empty()


# "Reset to" holds Original plus every variation that can still be applied; an
# obsolete one is deliberately not offered (the deck editor is where it is
# reported and dropped). The selection is a RESET target, not a mode — any
# manual swap afterwards simply shows in the OUT / IN panel.
func _refresh_presets() -> void:
	var keep: String = _preset_ids[_preset_opt.selected] if _preset_opt.selected >= 0 and _preset_opt.selected < _preset_ids.size() else ""
	_preset_opt.clear()
	_preset_ids.clear()
	_preset_opt.add_item("Original (as saved)")
	_preset_ids.append("")
	# Off the SAVED deck (SideDeckSwap.valid_variations) — against the working
	# copy a preset looks obsolete as soon as its own swaps are in place.
	for v in _swap.valid_variations():
		_preset_opt.add_item(v.name)
		_preset_ids.append(v.name)
		if v.description != "":
			_preset_opt.set_item_tooltip(_preset_opt.item_count - 1, v.description)
	_preset_opt.selected = max(0, _preset_ids.find(keep))
	_refresh_description()
	if _del_var_btn:
		_del_var_btn.disabled = _preset_opt.selected <= 0
	if _save_var_btn:
		_save_var_btn.disabled = not _swap.has_changes()


func _on_preset_selected(idx: int) -> void:
	var name: String = _preset_ids[idx] if idx < _preset_ids.size() else ""
	if name == "":
		_swap.reset()
		_refresh()
		return
	for v in _swap.base_deck().variations:
		if v.name != name:
			continue
		var err := _swap.apply_variation(v)
		if err != "":
			_errors_lbl.text = "[color=#ff8080]Variation '%s' can't be applied: %s[/color]" % [name, err]
			return
		break
	_refresh()
	_preset_opt.selected = max(0, _preset_ids.find(name))
	_refresh_description()


func _selected_variation() -> DeckVariation:
	var name: String = _preset_ids[_preset_opt.selected] if _preset_opt.selected > 0 and _preset_opt.selected < _preset_ids.size() else ""
	if name == "":
		return null
	for v in _swap.base_deck().variations:
		if v.name == name:
			return v
	return null


func _refresh_description() -> void:
	if _desc_lbl == null:
		return
	var v := _selected_variation()
	_desc_lbl.text = v.description if v != null else ""
	_desc_lbl.visible = _desc_lbl.text != ""


func _on_save_variation() -> void:
	if not _swap.has_changes():
		return
	# Prefilled from the selected variation, so re-saving under the same name
	# is how a preset (or its description) gets edited.
	var cur := _selected_variation()
	_name_prompt("Save swaps as variation", cur.name if cur else "", cur.description if cur else "",
			func(entered: String, desc: String) -> void:
		# Same name = overwrite, which is how a preset gets corrected.
		var kept: Array[DeckVariation] = []
		for v in _swap.base_deck().variations:
			if v.name != entered:
				kept.append(v)
		kept.append(_swap.as_variation(entered, desc))
		_swap.set_variations(kept)
		variations_changed.emit(kept)
		_refresh()
		_preset_opt.selected = max(0, _preset_ids.find(entered))
		_refresh_description())


func _on_delete_variation() -> void:
	var name: String = _preset_ids[_preset_opt.selected] if _preset_opt.selected > 0 else ""
	if name == "":
		return
	var kept: Array[DeckVariation] = []
	for v in _swap.base_deck().variations:
		if v.name != name:
			kept.append(v)
	_swap.set_variations(kept)
	variations_changed.emit(kept)
	_swap.reset()
	_refresh()


func _name_prompt(title: String, default_name: String, default_desc: String, on_ok: Callable) -> void:
	var dlg := ConfirmationDialog.new()
	dlg.title = title
	var box := VBoxContainer.new()
	dlg.add_child(box)
	var edit := LineEdit.new()
	edit.text = default_name
	edit.placeholder_text = "Name, e.g. anti weapons"
	edit.custom_minimum_size = Vector2(420, 0)
	box.add_child(edit)
	var desc := TextEdit.new()
	desc.text = default_desc
	desc.placeholder_text = "Short description (optional), e.g. skipping ability removal for faster disarm with Moira"
	desc.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	desc.custom_minimum_size = Vector2(420, 90)
	box.add_child(desc)
	dlg.confirmed.connect(func() -> void:
		var n := edit.text.strip_edges()
		if n != "":
			on_ok.call(n, desc.text.strip_edges()))
	dlg.visibility_changed.connect(func(): if not dlg.visible: dlg.queue_free())
	add_child(dlg)
	dlg.popup_centered()
	edit.grab_focus()


func _fill(list: ItemList, entries: Array[DeckCardEntry], ids: Array[String]) -> void:
	list.clear()
	ids.clear()
	for entry in entries:
		var def := _db.get_def(entry.card_def_id)
		var i: int
		if def:
			i = list.add_item("%d×  %s   — %s, %s" % [entry.count, def.card_name, _cost_text(def), def.card_type])
			if RARITY_COLORS.has(def.rarity):
				list.set_item_custom_fg_color(i, RARITY_COLORS[def.rarity])
		else:
			i = list.add_item("%d×  ?? %s  (unknown or not implemented)" % [entry.count, entry.card_def_id])
			list.set_item_custom_fg_color(i, OUT_COLOR)
		list.set_item_tooltip_enabled(i, false)
		ids.append(entry.card_def_id)


func _swaps_bbcode() -> String:
	var out := _swap.swaps_out()
	var incoming := _swap.swaps_in()
	if out.is_empty() and incoming.is_empty():
		return "[color=#90969c]No changes — the deck will be played exactly as saved.[/color]"
	var parts: Array[String] = []
	if not out.is_empty():
		parts.append("[color=#%s]OUT of the main deck[/color]" % OUT_COLOR.to_html(false))
		for row in out:
			parts.append("[color=#%s]  − %d× %s[/color]" % [OUT_COLOR.to_html(false), row["count"], _name_of(row["card_def_id"])])
	if not incoming.is_empty():
		if not parts.is_empty():
			parts.append("")
		parts.append("[color=#%s]INTO the main deck[/color]" % IN_COLOR.to_html(false))
		for row in incoming:
			parts.append("[color=#%s]  + %d× %s[/color]" % [IN_COLOR.to_html(false), row["count"], _name_of(row["card_def_id"])])
	return "\n".join(parts)


func _name_of(card_def_id: String) -> String:
	var def := _db.get_def(card_def_id)
	return def.card_name if def else card_def_id


func _cost_text(def: CardDef) -> String:
	if def.cost_x:
		return ("%d+X" % def.cost_base) if def.cost_base > 0 else "X"
	return "cost %d" % def.cost if def.cost >= 0 else "no cost"


# ── Alt inspector (the deck editor's reading aid, same contract) ───────────────

func _input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).keycode == KEY_ALT:
		_update_inspector()
	elif event is InputEventMouseMotion:
		_update_inspector()


func _update_inspector() -> void:
	if _inspector == null:
		return
	if not Input.is_key_pressed(KEY_ALT):
		_inspector.visible = false
		return
	var tex := _texture_for(_hovered_card_id())
	if tex == null:
		_inspector.visible = false
		return
	_inspector.texture = tex
	var mouse := get_viewport().get_mouse_position()
	var vp := get_viewport().get_visible_rect().size
	_inspector.position = Vector2(
		clamp(mouse.x + 24, 0.0, vp.x - INSPECTOR_SIZE.x),
		clamp(mouse.y - INSPECTOR_SIZE.y * 0.5, 0.0, vp.y - INSPECTOR_SIZE.y))
	_inspector.visible = true


func _hovered_card_id() -> String:
	for pair in [[_main_list, _main_ids], [_side_list, _side_ids]]:
		var list: ItemList = pair[0]
		if not list.get_global_rect().has_point(list.get_global_mouse_position()):
			continue
		var idx := list.get_item_at_position(list.get_local_mouse_position(), true)
		var ids: Array = pair[1]
		return ids[idx] if idx >= 0 and idx < ids.size() else ""
	return ""


func _texture_for(card_def_id: String) -> Texture2D:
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
