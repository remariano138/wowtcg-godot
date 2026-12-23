class_name LocalGameScreen
extends CanvasLayer

# "Local Game": who plays each seat (you or an AI), with which deck. `chosen`
# gives the request for the table (Screens.table).

signal chosen(request: Dictionary)
signal cancelled

const RANDOM := "random"
const CATEGORIES := ["All decks", "Battle Ready"]
const BATTLE_READY := 1

var _types: Array[String] = ["human", "recommended"]   # then every AI profile
# "p1" / "p2" → {"type", "category", "deck": OptionButton, "ids": deck ids in the
# order of the list, "strategy": Label}
var _seats: Dictionary = {}
var _avoid_mirror: CheckBox
var _draw_zones: CheckBox
var _error: Label


func _ready() -> void:
	var column := MenuKit.panel(self, "Local Game", 900, HomeMenu.SHADE)
	_types.append_array(DeckManager.list_ai_profile_ids())
	_seats["p1"] = _build_seat(column, "Player 1", "Human")
	_seats["p2"] = _build_seat(column, "Player 2", "Human (hotseat)")
	_avoid_mirror = CheckBox.new()
	_avoid_mirror.text = "Avoid mirror matches"
	_avoid_mirror.button_pressed = true
	column.add_child(_avoid_mirror)
	_draw_zones = CheckBox.new()
	_draw_zones.text = "Draw zones"
	_draw_zones.tooltip_text = "Outline the resource / hero / ally zone rectangles (layout aid)"
	column.add_child(_draw_zones)
	_error = MenuKit.label(column, "", 14, Palette.WARNING)
	_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error.visible = false
	var row := MenuKit.row(column)
	var size := Vector2(150, 44)
	MenuKit.button(row, "Quick Start", quick_start, size).tooltip_text = "You against an AI, two random decks"
	MenuKit.button(row, "Start Game", start.bind(false), size)
	# Swapping the side deck is asked for: "Start Game" plays the decks as saved.
	MenuKit.button(row, "Adjust decks and start", start.bind(true), Vector2(200, 44))
	MenuKit.button(row, "Back", func() -> void: cancelled.emit(), size)


func _build_seat(column: Node, title: String, human: String) -> Dictionary:
	var row := MenuKit.row(column)
	MenuKit.label(row, title, 16, Color.WHITE)
	var types := _options(row, 180)
	types.add_item(human)
	types.add_item("Recommended AI")
	for id in _types.slice(2):
		types.add_item(DeckManager.ai_label(id))
	var category := _options(row, 160)
	for text: String in CATEGORIES:
		category.add_item(text)
	MenuKit.label(row, "Deck:")
	var seat := {"type": types, "category": category, "deck": _options(row, 260), "ids": []}
	seat["strategy"] = MenuKit.label(column, "", 12)
	seat["strategy"].autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	category.item_selected.connect(func(_i: int) -> void: _list_decks(seat))
	seat["deck"].item_selected.connect(func(_i: int) -> void: _show_strategy(seat))
	_list_decks(seat)
	return seat


func _options(row: Node, width: float) -> OptionButton:
	var options := OptionButton.new()
	options.custom_minimum_size = Vector2(width, 0)
	row.add_child(options)
	return options


static func _decks_of(category: int) -> Array[String]:
	var index := DeckManager.get_available_decks()
	return index.battle_ready.duplicate() if category == BATTLE_READY else index.all()


# By the name on show, not by id. "Random" comes last, and first chosen.
func _list_decks(seat: Dictionary) -> void:
	var decks: Array = _decks_of(seat["category"].selected).map(DeckManager.load_deck).filter(
			func(d: DeckDefinition) -> bool: return d != null)
	decks.sort_custom(func(a: DeckDefinition, b: DeckDefinition) -> bool:
		return a.display_name.naturalnocasecmp_to(b.display_name) < 0)
	seat["deck"].clear()
	seat["ids"] = decks.map(func(d: DeckDefinition) -> String: return d.deck_id) + [RANDOM]
	for deck: DeckDefinition in decks:
		seat["deck"].add_item(deck.display_name)
	seat["deck"].add_item("Random")
	seat["deck"].selected = decks.size()
	_show_strategy(seat)


func _show_strategy(seat: Dictionary) -> void:
	var id: String = seat["ids"][seat["deck"].selected]
	seat["strategy"].text = "" if id == RANDOM else DeckManager.load_deck(id).strategy


func quick_start() -> void:
	_start("human", RANDOM, _decks_of(0), "recommended", RANDOM, _decks_of(BATTLE_READY), false, false)


func start(adjust: bool) -> void:
	var picks: Array = []
	for pid in ["p1", "p2"]:
		var seat: Dictionary = _seats[pid]
		var pool: Array = seat["ids"].filter(func(id: String) -> bool: return id != RANDOM)
		picks.append_array([_types[seat["type"].selected], seat["ids"][seat["deck"].selected], pool])
	_start(picks[0], picks[1], picks[2], picks[3], picks[4], picks[5], adjust, true)


func _start(type1: String, pick1: String, pool1: Array, type2: String, pick2: String, pool2: Array,
		adjust: bool, ask_first: bool) -> void:
	var decks := matchup(pick1, pool1, pick2, pool2, _avoid_mirror.button_pressed)
	if decks.is_empty():
		_say("Mirror match: pick different decks or uncheck \"Avoid mirror matches\".")
		return
	# Here rather than at the table: the choice can still be changed.
	for i in 2:
		var errors := DeckManager.authorize_deck(decks[i], Screens.database())
		if not errors.is_empty():
			_say("The deck of player %d (%s) is not legal:\n%s" % [i + 1, decks[i], "\n".join(errors)])
			return
	chosen.emit({"kind": "local", "types": [type1, type2], "decks": decks, "adjust": adjust,
			"ask_first": ask_first, "draw_zones": _draw_zones.button_pressed})


func _say(text: String) -> void:
	_error.text = text
	_error.visible = true


# Both decks, random ones drawn. [] when it can only be a mirror match and those
# are to be avoided.
static func matchup(pick1: String, pool1: Array, pick2: String, pool2: Array, avoid_mirror: bool) -> Array:
	var choices1 := pool1 if pick1 == RANDOM else [pick1]
	var choices2 := pool2 if pick2 == RANDOM else [pick2]
	var pairs: Array = []
	for a: String in choices1:
		for b: String in choices2:
			if a != b or not avoid_mirror:
				pairs.append([a, b])
	return [] if pairs.is_empty() else pairs.pick_random()
