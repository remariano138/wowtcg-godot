class_name OnlineScreen
extends CanvasLayer

# "Play online": pick a deck and who plays it (you or an AI), host a game or join one by its address, say when
# you are ready. It draws a Lobby and nothing else; `started` hands over the
# match once both players are in it.

signal started(host: MatchHost, client: MatchClient)
signal cancelled

const TEXT := {
	EnetTransport.NO_ANSWER: "Nobody answered at %s. Check the address, that the other player is hosting, and that their firewall lets the game through.",
	EnetTransport.LOST: "The connection was lost.",
	EnetTransport.FULL: "That game already has two players.",
	GameVersion.OTHER_GAME: "You don't have the same version of the game.",
	GameVersion.OTHER_CARDS: "You don't have the same card list.",
}
const RECOMMENDED := "recommended"   # the AI the deck asks for
const NOTE := Color(0.7, 0.7, 0.75)

# The last address and deck.
static var settings := "user://online.cfg"
# Where a host listens; the tests keep to this computer.
static var listen_on := "*"
static var port := EnetTransport.DEFAULT_PORT

var lobby: Lobby = null

var _db: CardDatabase
var _deck_ids: Array[String] = []
var _address := ""            # the one we are joining

var _player_types: Array[String] = ["", RECOMMENDED]   # then every AI profile

var _deck_opt: OptionButton
var _player_opt: OptionButton
var _choices: Control         # host or join
var _address_edit: LineEdit
var _table: Control           # the two seats, once there is a lobby
var _addresses: VBoxContainer
var _seats: Dictionary = {}   # "p1" / "p2" → {"art", "name", "state"}
var _ready_btn: Button
var _status: Label
var _confirm: ConfirmationDialog   # "start with an AI?", while it is asked


static func open(parent: Node, db: CardDatabase) -> OnlineScreen:
	var screen := OnlineScreen.new()
	screen._db = db
	screen.layer = Layers.MENU
	parent.add_child(screen)
	return screen


func _ready() -> void:
	_build()
	_load_settings()
	_show_lobby()


func _process(_delta: float) -> void:
	if lobby:
		lobby.poll()


# Closing the window, or going to the deck editor, tells the other player.
func _exit_tree() -> void:
	if lobby and not lobby.is_over:
		lobby.leave()


# ── What the buttons do ───────────────────────────────────────────────────────

func host_game() -> void:
	_enter(Lobby.host(_db, port, listen_on),
			"Can't host: this computer is already hosting a game in another window.")


func join_game() -> void:
	_address = _address_edit.text.strip_edges()
	if _address == "localhost":
		_address = "127.0.0.1"
	if not _address.is_valid_ip_address():   # a name would freeze the game while it is looked up
		_say("Type the address the host sees on their screen, like 192.168.1.20.", Palette.WARNING)
		return
	_enter(Lobby.join(_db, _address, port), "Can't connect to %s." % _address)


func toggle_ready() -> void:
	if lobby.players[lobby.me]["ready"]:
		lobby.set_ready(false)
	elif lobby.has_ai():
		_confirm_ai()
	else:
		lobby.set_ready(true)


func _confirm_ai() -> void:
	_confirm = ConfirmationDialog.new()
	_confirm.title = "AI player"
	_confirm.dialog_text = "The game is about to start with at least one AI player.\nProceed?"
	_confirm.ok_button_text = "Proceed"
	_confirm.confirmed.connect(func() -> void: lobby.set_ready(true))
	add_child(_confirm)
	_confirm.popup_centered()
	# Only now: opening it changes its visibility too.
	_confirm.visibility_changed.connect(_confirm.queue_free, CONNECT_DEFERRED)


func leave() -> void:
	if lobby:
		lobby.leave()
		lobby = null
		_say("")
		_show_lobby()
	else:
		cancelled.emit()


func _enter(new_lobby: Lobby, failure: String) -> void:
	if new_lobby == null:
		_say(failure, Palette.WARNING)
		return
	lobby = new_lobby
	_say("")
	lobby.changed.connect(_show_lobby)
	lobby.closed.connect(_on_closed)
	lobby.started.connect(func(match_host: MatchHost, client: MatchClient) -> void:
		started.emit(match_host, client))
	_save_settings()
	_choose_deck()
	_show_lobby()


func _choose_deck() -> void:
	if lobby == null or _deck_opt.selected < 0:
		return
	var deck := DeckManager.load_deck(_deck_ids[_deck_opt.selected])
	var ai := _player_types[_player_opt.selected]
	lobby.set_ai(DeckManager.recommended_ai(deck) if ai == RECOMMENDED else ai)
	lobby.set_deck(deck)


func _on_closed(reason: String) -> void:
	lobby = null
	var text: String = TEXT.get(reason, TEXT[EnetTransport.LOST])
	_say(text % _address if "%s" in text else text, Palette.WARNING)
	_show_lobby()


func _say(text: String, color: Color = NOTE) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", color)


# ── What it shows ─────────────────────────────────────────────────────────────

func _show_lobby() -> void:
	if is_instance_valid(_confirm):
		_confirm.hide()   # something changed: what it asked may not hold any more
	_choices.visible = lobby == null
	_table.visible = lobby != null
	if lobby == null:
		return
	var hosting := lobby.me == Lobby.HOST_SEAT
	var together: bool = lobby.players.values().all(func(p: Dictionary) -> bool: return p["here"])
	_addresses.visible = hosting and not together
	for seat: String in _seats:
		_show_seat(seat)
	var mine: Dictionary = lobby.players[lobby.me]
	_ready_btn.disabled = not together or mine["hero"] == ""
	_ready_btn.text = "Not ready" if mine["ready"] else "Ready"
	if lobby.problem != "":
		_say("This deck can't be played:\n" + lobby.problem.left(400), Palette.WARNING)
	elif not together:
		_say("Waiting for a player…" if hosting else "Connecting to %s…" % _address)
	elif mine["ready"]:
		_say("Waiting for the other player to be ready…")
	else:
		_say("The game starts when you are both ready.")


func _show_seat(seat: String) -> void:
	var player: Dictionary = lobby.players[seat]
	var widgets: Dictionary = _seats[seat]
	var hero := _db.get_def(player["hero"]) as CardDef
	widgets["art"].texture = CardArt.tall(hero)
	widgets["name"].text = hero.card_name if hero else ("…" if player["here"] else "")
	var who := "You" if seat == lobby.me else "Other player"
	widgets["ai"].text = "⚠ AI controlled (%s)" % DeckManager.ai_label(player["ai"]) if player["ai"] != "" else ""
	var state := "not here yet"
	if player["ready"]:
		state = "ready"
	elif player["here"]:
		state = "choosing a deck"
	widgets["state"].text = "%s: %s" % [who, state]
	widgets["state"].add_theme_color_override("font_color",
			Palette.HIGHLIGHT_LEGAL if player["ready"] else NOTE)


# This computer's addresses another one could reach, the likeliest first:
# [["192.168.1.20", "Wi-Fi"], …].
static func own_addresses() -> Array:
	var found: Array = []
	for network in IP.get_local_interfaces():
		for address: String in network["addresses"]:
			if address.count(".") == 3 and not address.begins_with("127.") \
					and not address.begins_with("169.254."):
				found.append([address, str(network["friendly"])])
	found.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0].begins_with("192.168.") and not b[0].begins_with("192.168."))
	return found


# ── Between two sessions ──────────────────────────────────────────────────────

func _load_settings() -> void:
	var file := ConfigFile.new()
	file.load(settings)   # the first time there is none, and the defaults do
	_address_edit.text = str(file.get_value("online", "address", ""))
	_deck_opt.selected = maxi(0, _deck_ids.find(str(file.get_value("online", "deck", ""))))


func _save_settings() -> void:
	var file := ConfigFile.new()
	file.set_value("online", "address", _address_edit.text.strip_edges())
	file.set_value("online", "deck", _deck_ids[_deck_opt.selected])
	file.save(settings)


# ── Building it ───────────────────────────────────────────────────────────────

func _build() -> void:
	var shade := ColorRect.new()
	shade.color = Color(0.05, 0.07, 0.09, 1.0)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var centre := CenterContainer.new()
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(centre)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(720, 0)
	centre.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	panel.add_child(margin)
	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 18)
	margin.add_child(inner)

	_label(inner, "Play online", 20)
	var deck_row := _row(inner)
	_label(deck_row, "Your deck:")
	_deck_opt = OptionButton.new()
	_deck_opt.custom_minimum_size = Vector2(300, 0)
	deck_row.add_child(_deck_opt)
	var decks: Array = DeckManager.get_available_decks().all().map(DeckManager.load_deck).filter(
			func(d: DeckDefinition) -> bool: return d != null)
	decks.sort_custom(func(a: DeckDefinition, b: DeckDefinition) -> bool:
		return a.display_name.naturalnocasecmp_to(b.display_name) < 0)
	for deck: DeckDefinition in decks:
		_deck_ids.append(deck.deck_id)
		_deck_opt.add_item(deck.display_name)
	_deck_opt.item_selected.connect(func(_i: int) -> void: _choose_deck())
	var player_row := _row(inner)
	_label(player_row, "Played by:")
	_player_opt = OptionButton.new()
	_player_opt.custom_minimum_size = Vector2(300, 0)
	player_row.add_child(_player_opt)
	_player_opt.add_item("You")
	_player_opt.add_item("Recommended AI")
	for id in DeckManager.list_ai_profile_ids():
		_player_types.append(id)
		_player_opt.add_item(DeckManager.ai_label(id))
	_player_opt.item_selected.connect(func(_i: int) -> void: _choose_deck())

	_choices = VBoxContainer.new()
	_choices.add_theme_constant_override("separation", 14)
	inner.add_child(_choices)
	_button(_row(_choices), "Host a game", host_game)
	var join_row := _row(_choices)
	_address_edit = LineEdit.new()
	_address_edit.placeholder_text = "Host's address, like 192.168.1.20"
	_address_edit.custom_minimum_size = Vector2(300, 40)
	_address_edit.text_submitted.connect(func(_t: String) -> void: join_game())
	join_row.add_child(_address_edit)
	_button(join_row, "Join", join_game)

	_table = VBoxContainer.new()
	_table.add_theme_constant_override("separation", 14)
	inner.add_child(_table)
	_addresses = VBoxContainer.new()
	_table.add_child(_addresses)
	_label(_addresses, "Give the other player your address:")
	for address: Array in own_addresses():
		var row := _row(_addresses)
		_label(row, "%s   (%s)" % address)
		_button(row, "Copy", func() -> void: DisplayServer.clipboard_set(address[0]))
	var seats := _row(_table)
	seats.add_theme_constant_override("separation", 60)
	for seat in [Lobby.HOST_SEAT, Lobby.GUEST_SEAT]:
		_seats[seat] = _build_seat(seats)
	_ready_btn = _button(_row(_table), "Ready", toggle_ready)

	_status = _label(inner, "")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_button(_row(inner), "Back", leave)


func _build_seat(parent: Node) -> Dictionary:
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(240, 0)
	parent.add_child(box)
	var art := TextureRect.new()
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.custom_minimum_size = Vector2(240, 200)
	box.add_child(art)
	var seat := {"art": art, "name": _label(box, "", 16), "ai": _label(box, ""), "state": _label(box, "")}
	seat["ai"].add_theme_color_override("font_color", Palette.ATTENTION)
	return seat


func _row(parent: Node) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	return row


func _label(parent: Node, text: String, size: int = 0) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if size > 0:
		label.add_theme_font_size_override("font_size", size)
	parent.add_child(label)
	return label


func _button(parent: Node, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(140, 40)
	button.pressed.connect(action)
	parent.add_child(button)
	return button
