extends Control

# Deck editor — a separate scene (res://deck_editor.tscn), opened from the
# playtest menu. Edits res://decks/<category>/*.json through DeckManager; no
# file access happens here directly.
#
# Home level: deck picker + New / Save / Save As / Rename / Delete.
# Deck level: card pool (left) → deck list (right); +/- copies per entry.
# The deck list shows ONE of the deck's two entry lists at a time — Main Deck
# (the 60) or Side Deck (the 10 swapped in between games) — picked with the
# selector above it. `_active_entries()` is the single read (a copy) and
# `_set_active_entries()` the single write, so every edit (Add, +1, −1,
# Remove, the Alt inspector) acts on whichever is shown; only
# the 4-copies-per-name cap deliberately counts BOTH lists, since a side card
# may be swapped into the main deck.
# The legality panel is DeckManager.authorize_deck_def, re-run on every edit,
# so a deck can be saved while illegal (work in progress) but says why.
#
# Alt + hover on any card row shows the magnified card image — the same
# reading aid as the board's Alt inspector (BoardRenderer), rebuilt here
# because this scene has no BoardRenderer.

const PLAYTEST_SCENE := "res://playtest.tscn"
const CATEGORY_LABELS := {"battle_ready": "Battle Ready", "ideas": "Ideas"}
const LIST_LABELS: Array[String] = ["Main Deck", "Side Deck"]
const TYPE_FILTERS: Array[String] = ["All types", "Ally", "Ability", "Equipment", "Quest"]
const INSPECTOR_SIZE := Vector2(300, 420)
# Row font colour by rarity (Common keeps the default grey).
const RARITY_COLORS := {
	"Uncommon": Color(0.35, 0.95, 0.35),
	"Rare": Color(0.35, 0.6, 1.0),
	"Epic": Color(0.75, 0.4, 1.0),
}

var _db: CardDatabase

var _deck: DeckDefinition = null
var _saved_id := ""        # deck id on disk this deck was loaded from / saved to; "" = never saved
var _dirty := false

var _heroes: Array = []     # CardDef, sorted by name
var _pool_ids: Array[String] = []   # pool ItemList index → card_def_id
var _deck_picker_ids: Array[String] = []

# Widgets
var _deck_picker: OptionButton
var _list_opt: OptionButton
var _title_lbl: Label
var _hero_opt: OptionButton
var _count_lbl: Label
var _rarity_lbl: RichTextLabel
var _search: LineEdit
var _type_opt: OptionButton
var _legal_cb: CheckBox
var _pool_list: ItemList
var _deck_list: ItemList
var _errors_lbl: RichTextLabel
var _strategy_edit: TextEdit
var _status_lbl: Label
var _inspector: TextureRect
var _tex_cache: Dictionary = {}


func _ready() -> void:
	_db = CardDatabase.new()
	_db.load_all()
	for d in _db.get_all_defs():
		var def := d as CardDef
		if def.card_type == "Hero" and not def.is_token:
			_heroes.append(def)
	_heroes.sort_custom(func(a, b): return a.card_name.naturalnocasecmp_to(b.card_name) < 0)
	_build_ui()
	_refresh_deck_picker()
	_set_deck(null, "")


# ── UI construction ────────────────────────────────────────────────────────────

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.07, 0.09, 0.11)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	margin.add_child(root)

	# Home level: deck file operations.
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	root.add_child(bar)
	_add_button(bar, "◀ Back", _on_back)
	var lbl := Label.new()
	lbl.text = "  Deck:"
	bar.add_child(lbl)
	_deck_picker = OptionButton.new()
	_deck_picker.custom_minimum_size = Vector2(320, 0)
	_deck_picker.item_selected.connect(_on_deck_picked)
	bar.add_child(_deck_picker)
	_add_button(bar, "New", _on_new)
	_add_button(bar, "Save", _on_save)
	_add_button(bar, "Save As…", _on_save_as).tooltip_text = "Save this deck under another name"
	# Beside the other save commands, because a variation is saved WITH the deck
	# (it is a key in the same file), not an edit to the card lists.
	_add_button(bar, "Variations…", _on_variations).tooltip_text = \
		"Named side-deck presets (\"anti weapons\") — save the swaps you repeat against a matchup"
	_add_button(bar, "Rename…", _on_rename)
	_add_button(bar, "Delete…", _on_delete)
	_status_lbl = Label.new()
	_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	bar.add_child(_status_lbl)

	# Deck header.
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	root.add_child(head)
	_title_lbl = Label.new()
	_title_lbl.add_theme_font_size_override("font_size", 22)
	head.add_child(_title_lbl)
	var hl := Label.new()
	hl.text = "   Hero:"
	head.add_child(hl)
	_hero_opt = OptionButton.new()
	_hero_opt.custom_minimum_size = Vector2(280, 0)
	for h in _heroes:
		_hero_opt.add_item("%s (%s %s)" % [h.card_name, h.alignment, h.card_class])
	_hero_opt.item_selected.connect(_on_hero_changed)
	head.add_child(_hero_opt)
	_count_lbl = Label.new()
	_count_lbl.add_theme_font_size_override("font_size", 18)
	head.add_child(_count_lbl)
	# Per-rarity breakdown, colored with the same code as the card lists.
	_rarity_lbl = RichTextLabel.new()
	_rarity_lbl.bbcode_enabled = true
	_rarity_lbl.fit_content = true
	_rarity_lbl.scroll_active = false
	_rarity_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	_rarity_lbl.custom_minimum_size = Vector2(420, 0)
	_rarity_lbl.add_theme_font_size_override("normal_font_size", 18)
	head.add_child(_rarity_lbl)

	# Deck level: pool | deck.
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 16)
	root.add_child(split)

	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(left)
	var filters := HBoxContainer.new()
	left.add_child(filters)
	_search = LineEdit.new()
	_search.placeholder_text = "Search card name…"
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_t): _refresh_pool())
	filters.add_child(_search)
	_type_opt = OptionButton.new()
	for t in TYPE_FILTERS:
		_type_opt.add_item(t)
	_type_opt.item_selected.connect(func(_i): _refresh_pool())
	filters.add_child(_type_opt)
	_legal_cb = CheckBox.new()
	_legal_cb.text = "Legal for hero only"
	_legal_cb.button_pressed = true
	_legal_cb.toggled.connect(func(_b): _refresh_pool())
	filters.add_child(_legal_cb)
	_pool_list = _make_list()
	_pool_list.item_activated.connect(func(_i): _on_add())
	left.add_child(_pool_list)
	var pool_btns := HBoxContainer.new()
	left.add_child(pool_btns)
	_add_button(pool_btns, "Add ▶  (double-click)", _on_add)

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(right)
	var dl := HBoxContainer.new()
	dl.add_theme_constant_override("separation", 8)
	right.add_child(dl)
	var dll := Label.new()
	dll.text = "Deck list:"
	dl.add_child(dll)
	_list_opt = OptionButton.new()
	for t in LIST_LABELS:
		_list_opt.add_item(t)
	_list_opt.tooltip_text = "Main Deck is the 60-card deck; Side Deck is the %d cards swapped in between games." % DeckManager.SIDE_SIZE
	_list_opt.item_selected.connect(_on_list_changed)
	dl.add_child(_list_opt)
	_deck_list = _make_list()
	right.add_child(_deck_list)
	var deck_btns := HBoxContainer.new()
	deck_btns.add_theme_constant_override("separation", 8)
	right.add_child(deck_btns)
	_add_button(deck_btns, "+1", func(): _change_selected(1))
	_add_button(deck_btns, "−1", func(): _change_selected(-1))
	_add_button(deck_btns, "Remove", func(): _change_selected(-99))
	_add_button(deck_btns, "Sort", _on_sort).tooltip_text = 		"Quests, then Equipment, then the rest; each by rarity (Epic first), then cost"

	# Deck description — the JSON "strategy" entry shown in the deck picker.
	var sl := Label.new()
	sl.text = "Strategy / description:"
	root.add_child(sl)
	_strategy_edit = TextEdit.new()
	_strategy_edit.custom_minimum_size = Vector2(0, 60)
	_strategy_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_strategy_edit.placeholder_text = "Describe how the deck plays…"
	_strategy_edit.text_changed.connect(_on_strategy_changed)
	root.add_child(_strategy_edit)

	_errors_lbl = RichTextLabel.new()
	_errors_lbl.custom_minimum_size = Vector2(0, 130)
	_errors_lbl.scroll_active = true
	_errors_lbl.bbcode_enabled = true
	root.add_child(_errors_lbl)

	var layer := CanvasLayer.new()
	layer.layer = 15
	add_child(layer)
	_inspector = TextureRect.new()
	_inspector.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_inspector.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_inspector.size = INSPECTOR_SIZE
	_inspector.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_inspector.visible = false
	layer.add_child(_inspector)


# Buttons are laid out in HBoxes that will happily squeeze them, so each one
# asks for room for its own label rather than relying on the container.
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
	l.tooltip_text = ""
	return l


# ── State → widgets ────────────────────────────────────────────────────────────

func _refresh_deck_picker() -> void:
	var entries: Array = []
	for id in DeckManager.get_available_decks(true).all():
		var d := DeckManager.load_deck_for_edit(id)
		if d:
			entries.append({"id": id, "name": "%s  [%s]" % [d.display_name, CATEGORY_LABELS.get(d.source, d.source)]})
	entries.sort_custom(func(a, b): return String(a["name"]).naturalnocasecmp_to(String(b["name"])) < 0)
	_deck_picker.clear()
	_deck_picker_ids.clear()
	_deck_picker.add_item("— choose a deck —")
	_deck_picker_ids.append("")
	for e in entries:
		_deck_picker.add_item(e["name"])
		_deck_picker_ids.append(e["id"])
	_deck_picker.selected = max(0, _deck_picker_ids.find(_saved_id))


func _set_deck(deck: DeckDefinition, saved_id: String) -> void:
	_deck = deck
	_saved_id = saved_id
	_dirty = false
	_deck_picker.selected = max(0, _deck_picker_ids.find(saved_id))
	_list_opt.selected = 0   # every deck opens on its main deck
	if deck:
		var hi := _hero_index(deck.hero_card_def_id)
		_hero_opt.selected = hi
	# Set only here (not in _refresh_all) so typing never has its caret reset.
	_strategy_edit.set_block_signals(true)
	_strategy_edit.text = deck.strategy if deck else ""
	_strategy_edit.set_block_signals(false)
	_refresh_all()


func _hero_index(hero_id: String) -> int:
	for i in _heroes.size():
		if _heroes[i].card_def_id == hero_id:
			return i
	return -1


# Which of the deck's two entry lists the deck-list pane is showing, as a COPY:
# reading it can never change the deck. An edit changes the copy and hands it
# back through _set_active_entries, so every write to the deck is explicit.
func _active_entries() -> Array[DeckCardEntry]:
	if _deck == null:
		return []
	return (_deck.side_entries if _side_selected() else _deck.card_entries).duplicate()


func _set_active_entries(entries: Array[DeckCardEntry]) -> void:
	if _side_selected():
		_deck.side_entries = entries
	else:
		_deck.card_entries = entries


func _side_selected() -> bool:
	return _list_opt.selected == 1


func _on_list_changed(_idx: int) -> void:
	_deck_list.deselect_all()
	_refresh_all()


func _refresh_all() -> void:
	var has := _deck != null
	_hero_opt.disabled = not has
	_list_opt.disabled = not has
	_strategy_edit.editable = has
	if not has:
		_title_lbl.text = "No deck open — pick one or press New"
		_count_lbl.text = ""
		_rarity_lbl.text = ""
		_deck_list.clear()
		_errors_lbl.text = ""
		_status_lbl.text = ""
		_pool_list.clear()
		_pool_ids.clear()
		return
	var title := _deck.display_name if _deck.display_name != "" else "(untitled)"
	_title_lbl.text = title + ("  *" if _dirty else "")
	var side := _side_selected()
	var total := _deck.side_total() if side else _deck.total_cards()
	var target := DeckManager.SIDE_SIZE if side else DeckManager.TARGET_SIZE
	_count_lbl.text = "   %s: %d / %d cards" % [LIST_LABELS[1 if side else 0], total, target]
	# The side deck is a CEILING (10 max, any number legal); the main deck is a
	# minimum, so "enough" reads green in both directions of its own rule.
	var ok := total <= target if side else total >= target
	_count_lbl.add_theme_color_override("font_color",
		Color(0.5, 1, 0.5) if ok else Color(1, 0.8, 0.4))
	_rarity_lbl.text = _rarity_breakdown_bbcode()
	_status_lbl.text = ("Unsaved changes" if _dirty else "Saved") if _saved_id != "" else "Not saved yet"
	_refresh_deck_list()
	_refresh_pool()
	_refresh_errors()


func _refresh_deck_list() -> void:
	var sel := _deck_list.get_selected_items()
	_deck_list.clear()
	for entry in _active_entries():
		var def := _db.get_def(entry.card_def_id)
		if def:
			var i := _deck_list.add_item("%d×  %s   — %s, %s" % [entry.count, def.card_name, _cost_text(def), def.card_type])
			_apply_rarity(_deck_list, i, def)
		else:
			# 5) unknown / unimplemented ids are kept, never dropped on save.
			var i := _deck_list.add_item("%d×  ?? %s  (unknown or not implemented)" % [entry.count, entry.card_def_id])
			_deck_list.set_item_custom_fg_color(i, Color(1, 0.45, 0.45))
			_deck_list.set_item_tooltip_enabled(i, false)
	if not sel.is_empty() and sel[0] < _deck_list.item_count:
		_deck_list.select(sel[0])


func _refresh_pool() -> void:
	if _deck == null:
		return
	var hero := _db.get_def(_deck.hero_card_def_id)
	var needle := _search.text.strip_edges().to_lower()
	var type_filter := TYPE_FILTERS[_type_opt.selected] if _type_opt.selected > 0 else ""
	var defs: Array = []
	for d in _db.get_all_defs():
		var def := d as CardDef
		if def.card_type == "Hero" or def.is_token:
			continue
		if needle != "" and needle not in def.card_name.to_lower():
			continue
		if type_filter != "" and def.card_type != type_filter:
			continue
		if _legal_cb.button_pressed and hero and not DeckManager.hero_legality_errors(def, hero).is_empty():
			continue
		defs.append(def)
	defs.sort_custom(func(a, b): return a.card_name.naturalnocasecmp_to(b.card_name) < 0)
	_pool_list.clear()
	_pool_ids.clear()
	var owned_by_name := DeckManager.copies_by_name(_deck, _db)   # one pass, not one per pool row
	for def in defs:
		var owned: int = owned_by_name.get(def.card_name, 0)
		var text := "%s   — %s, %s" % [def.card_name, _cost_text(def), def.card_type]
		if owned > 0:
			text += "   (%d in deck)" % owned
		var i := _pool_list.add_item(text)
		_apply_rarity(_pool_list, i, def)
		_pool_ids.append(def.card_def_id)


func _refresh_errors() -> void:
	var errs := DeckManager.authorize_deck_def(_deck, _db)
	var text := "[color=#80ff80]Deck is legal.[/color]" if errs.is_empty() \
		else "[color=#ff8080]" + "\n".join(errs) + "[/color]"
	var warn := _variation_warnings()
	if warn != "":
		text += "\n" + warn
	_errors_lbl.text = text


# Rarest first; a blank rarity cell sorts after Common (cards.csv convention).
const RARITY_ORDER: Array[String] = ["Epic", "Rare", "Uncommon", "Common", ""]


func _rarity_breakdown_bbcode() -> String:
	var counts := {}
	for entry in _active_entries():
		var def := _db.get_def(entry.card_def_id)
		var r: String = def.rarity if def else ""
		if not RARITY_ORDER.has(r):
			r = ""
		counts[r] = int(counts.get(r, 0)) + entry.count
	var parts: Array[String] = []
	for r in RARITY_ORDER:
		var n: int = int(counts.get(r, 0))
		if n <= 0:
			continue
		var col: Color = RARITY_COLORS.get(r, Color(0.85, 0.85, 0.85))
		var label: String = r if r != "" else "Unrated"
		parts.append("[color=#%s]%d %s[/color]" % [col.to_html(false), n, label.to_lower()])
	return "   ".join(parts)


func _apply_rarity(list: ItemList, idx: int, def: CardDef) -> void:
	list.set_item_tooltip_enabled(idx, false)
	if RARITY_COLORS.has(def.rarity):
		list.set_item_custom_fg_color(idx, RARITY_COLORS[def.rarity])


func _cost_text(def: CardDef) -> String:
	if def.cost_x:
		return ("%d+X" % def.cost_base) if def.cost_base > 0 else "X"
	return "cost %d" % def.cost if def.cost >= 0 else "no cost"


# Rule 100.4: four copies TOTAL across the main and side decks — see
# DeckManager.copies_by_name.
func _copies_of_name(card_name: String) -> int:
	return int(DeckManager.copies_by_name(_deck, _db).get(card_name, 0))


func _on_strategy_changed() -> void:
	if _deck == null:
		return
	# One line in the JSON / picker: newlines are folded into spaces.
	_deck.strategy = _strategy_edit.text.replace("\n", " ").strip_edges()
	_dirty = true
	var title := _deck.display_name if _deck.display_name != "" else "(untitled)"
	_title_lbl.text = title + "  *"
	_status_lbl.text = "Unsaved changes" if _saved_id != "" else "Not saved yet"


func _mark_dirty() -> void:
	_dirty = true
	_refresh_all()


# ── Deck-level edits ───────────────────────────────────────────────────────────

func _on_add() -> void:
	if _deck == null:
		return
	var sel := _pool_list.get_selected_items()
	if sel.is_empty():
		return
	var id := _pool_ids[sel[0]]
	var def := _db.get_def(id)
	if _copies_of_name(def.card_name) >= DeckManager.MAX_COPIES_PER_NAME:
		_flash("Already %d copies of '%s' (rule 100.4)." % [DeckManager.MAX_COPIES_PER_NAME, def.card_name])
		return
	var entries := _active_entries()
	var idx := -1
	for i in entries.size():
		if entries[i].card_def_id == id:
			entries[i].count += 1
			idx = i
			break
	if idx < 0:
		entries.append(DeckCardEntry.make(id, 1))
		idx = entries.size() - 1
	_set_active_entries(entries)
	_mark_dirty()
	_pool_list.select(sel[0])
	_deck_list.select(idx)
	_deck_list.ensure_current_is_visible()


# delta -99 = remove the whole entry.
func _change_selected(delta: int) -> void:
	if _deck == null:
		return
	var sel := _deck_list.get_selected_items()
	if sel.is_empty():
		return
	var entries := _active_entries()
	var entry := entries[sel[0]]
	if delta > 0:
		var def := _db.get_def(entry.card_def_id)
		if def and _copies_of_name(def.card_name) >= DeckManager.MAX_COPIES_PER_NAME:
			_flash("Already %d copies of '%s' (rule 100.4)." % [DeckManager.MAX_COPIES_PER_NAME, def.card_name])
			return
		entry.count += 1
	elif delta == -99:
		entry.count = 0
	else:
		entry.count += delta
	if entry.count <= 0:
		entries.remove_at(sel[0])
	_set_active_entries(entries)
	_mark_dirty()


func _on_sort() -> void:
	if _deck == null:
		return
	var before := JSON.stringify(_deck.to_dict())
	DeckManager.sort_entries(_deck, _db)
	_deck_list.deselect_all()
	if JSON.stringify(_deck.to_dict()) != before:
		_mark_dirty()


# ── Side-deck variations (named presets) ──────────────────────────────────────

# Opens the SIDE DECK SWAPPER in editor mode (renderer/side_deck_swapper.gd) —
# the same screen the player sees before a game, so a preset is built with the
# very interface that will later apply it. It works on a COPY of the deck, so
# swapping there never moves this editor's cards; only the variation list comes
# back (`variations_changed`), and only this editor writes to disk.
func _on_variations() -> void:
	if _deck == null:
		return
	if _deck.side_entries.is_empty() and _deck.variations.is_empty():
		_flash("Add some side-deck cards first — a variation swaps them in.")
		return
	var layer := CanvasLayer.new()
	layer.layer = 28
	add_child(layer)
	# The swapper has its own Alt inspector over its own lists: this editor's
	# _input stands down while it is open, so only one inspector is maintained.
	set_process_input(false)
	_inspector.visible = false
	var swapper := SideDeckSwapper.new()
	layer.add_child(swapper)
	swapper.setup(_deck, _db, _deck.display_name, true)
	swapper.variations_changed.connect(func(vars: Array) -> void:
		var typed: Array[DeckVariation] = []
		for v in vars:
			typed.append(v)
		_deck.variations = typed
		_mark_dirty())
	var close := func() -> void:
		layer.queue_free()
		set_process_input(true)
		_refresh_all()
	swapper.locked_in.connect(func(_d): close.call())
	swapper.cancelled.connect(func(): close.call())


# Obsolete variations are REPORTED here and only dropped on save: an edit passes
# through states where a preset is momentarily unsupported (a card pulled before
# its replacement goes in), and deleting the player's presets under them would
# be the wrong answer to that.
func _variation_warnings() -> String:
	var bad := DeckManager.invalid_variations(_deck, _db)
	if bad.is_empty():
		return ""
	var lines: Array[String] = []
	for b in bad:
		lines.append("Variation '%s' no longer fits this deck (it %s) — it will be removed when you save." % [b.split(": ")[0], b.substr(b.find(": ") + 2)])
	return "[color=#ffc864]" + "\n".join(lines) + "[/color]"


# Drops obsolete variations right before a write and says which went.
func _prune_variations_for_save(deck: DeckDefinition) -> String:
	var dropped := DeckManager.prune_invalid_variations(deck)
	if dropped.is_empty():
		return ""
	return "  (removed obsolete variation%s: %s)" % ["" if dropped.size() == 1 else "s", ", ".join(dropped)]


func _on_hero_changed(idx: int) -> void:
	if _deck == null or idx < 0:
		return
	_deck.hero_card_def_id = _heroes[idx].card_def_id
	_mark_dirty()


func _flash(msg: String) -> void:
	_status_lbl.text = msg


# ── Home-level file operations ─────────────────────────────────────────────────

func _on_deck_picked(idx: int) -> void:
	var id := _deck_picker_ids[idx]
	if id == _saved_id and _deck != null:
		return
	_guard_unsaved(func():
		if id == "":
			_set_deck(null, "")
		else:
			_set_deck(DeckManager.load_deck_for_edit(id), id),
		func(): _deck_picker.selected = max(0, _deck_picker_ids.find(_saved_id)))


func _on_new() -> void:
	_guard_unsaved(func():
		var hero_id: String = _heroes[0].card_def_id if not _heroes.is_empty() else ""
		_set_deck(DeckManager.new_deck(hero_id), "")
		_dirty = true
		_refresh_all())


func _on_save() -> void:
	if _deck == null:
		return
	if _saved_id == "":
		_on_save_as()
		return
	var note := _prune_variations_for_save(_deck)
	_report(DeckManager.save_deck(_deck, _deck.source, _db), "Saved." + note)


func _on_save_as() -> void:
	if _deck == null:
		return
	_name_dialog("Save deck as", _deck.display_name, true, func(new_name: String, category: String):
		var new_id := DeckManager.slugify(new_name)
		if new_id == "":
			_flash("Name must contain letters or digits.")
			return
		var do_save := func():
			var copy := DeckDefinition.from_dict(_deck.to_dict())
			copy.file_has_bom = _deck.file_has_bom
			copy.display_name = new_name
			copy.deck_id = new_id
			var note := _prune_variations_for_save(copy)
			var err := DeckManager.save_deck(copy, category, _db)
			if err == "" and note != "":
				_deck.variations = copy.variations
			if err == "":
				_deck = copy
				_saved_id = new_id
			_report(err, "Saved as '%s'.%s" % [new_id, note])
		if DeckManager.deck_exists(new_id) and new_id != _saved_id:
			_confirm("A deck '%s' already exists. Overwrite it?" % new_id, do_save)
		else:
			do_save.call())


func _on_rename() -> void:
	if _deck == null or _saved_id == "":
		_flash("Save the deck before renaming it.")
		return
	if _dirty:
		_flash("Save or discard your changes before renaming.")
		return
	_name_dialog("Rename deck", _deck.display_name, false, func(new_name: String, _c: String):
		var err := DeckManager.rename_deck(_saved_id, new_name, _db)
		if err == "":
			var new_id := DeckManager.slugify(new_name)
			_deck = DeckManager.load_deck_for_edit(new_id)
			_saved_id = new_id
		_report(err, "Renamed."))


func _on_delete() -> void:
	if _deck == null or _saved_id == "":
		return
	_confirm("Are you sure you want to permanently delete this deck?\n\n%s" % _deck.display_name, func():
		var err := DeckManager.delete_deck(_saved_id)
		if err == "":
			_refresh_deck_picker()
			_set_deck(null, "")
			_flash("Deck deleted.")
		else:
			_flash(err))


func _on_back() -> void:
	_guard_unsaved(func(): get_tree().change_scene_to_file(PLAYTEST_SCENE))


func _report(err: String, ok_msg: String) -> void:
	if err != "":
		_flash(err)
		return
	_dirty = false
	_refresh_deck_picker()
	_refresh_all()
	_flash(ok_msg)


# Runs `proceed` straight away, or after confirming that unsaved changes may
# be discarded. `cancelled` runs if the user backs out.
func _guard_unsaved(proceed: Callable, cancelled: Callable = Callable()) -> void:
	if not _dirty:
		proceed.call()
		return
	_confirm("You have unsaved changes. Discard them?", proceed, cancelled)


func _confirm(text: String, on_ok: Callable, on_cancel: Callable = Callable()) -> void:
	var dlg := ConfirmationDialog.new()
	dlg.dialog_text = text
	dlg.confirmed.connect(func(): on_ok.call())
	if on_cancel.is_valid():
		dlg.canceled.connect(func(): on_cancel.call())
	dlg.visibility_changed.connect(func(): if not dlg.visible: dlg.queue_free())
	add_child(dlg)
	dlg.popup_centered()


# Name prompt; with `with_category` it also offers the Battle Ready / Ideas
# folder (Save As). on_ok(name, category).
func _name_dialog(title: String, default_name: String, with_category: bool, on_ok: Callable) -> void:
	var dlg := ConfirmationDialog.new()
	dlg.title = title
	var box := VBoxContainer.new()
	dlg.add_child(box)
	var edit := LineEdit.new()
	edit.text = default_name
	edit.custom_minimum_size = Vector2(360, 0)
	box.add_child(edit)
	var cat_opt := OptionButton.new()
	var cats := DeckManager.EDITOR_CATEGORIES
	for c in cats:
		cat_opt.add_item(CATEGORY_LABELS[c])
	cat_opt.selected = max(0, cats.find(_deck.source if _deck else "ideas"))
	cat_opt.visible = with_category
	box.add_child(cat_opt)
	dlg.confirmed.connect(func():
		var n := edit.text.strip_edges()
		if n != "":
			on_ok.call(n, cats[cat_opt.selected]))
	dlg.visibility_changed.connect(func(): if not dlg.visible: dlg.queue_free())
	add_child(dlg)
	dlg.popup_centered()
	edit.grab_focus()
	edit.select_all()


# ── Alt inspector ──────────────────────────────────────────────────────────────

func _input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).keycode == KEY_ALT:
		_update_inspector()
	elif event is InputEventMouseMotion:
		_update_inspector()


func _update_inspector() -> void:
	if not Input.is_key_pressed(KEY_ALT):
		_inspector.visible = false
		return
	var id := _hovered_card_id()
	var tex := _texture_for(id)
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
	if _deck == null:
		return ""
	for pair in [[_pool_list, "pool"], [_deck_list, "deck"]]:
		var list: ItemList = pair[0]
		if not list.get_global_rect().has_point(list.get_global_mouse_position()):
			continue
		var idx := list.get_item_at_position(list.get_local_mouse_position(), true)
		if idx < 0:
			return ""
		if pair[1] == "pool":
			return _pool_ids[idx] if idx < _pool_ids.size() else ""
		var entries := _active_entries()
		return entries[idx].card_def_id if idx < entries.size() else ""
	var hl := _hero_opt
	if hl.get_global_rect().has_point(hl.get_global_mouse_position()):
		return _deck.hero_card_def_id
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
