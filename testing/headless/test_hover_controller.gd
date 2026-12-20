extends Node

# Headless test for HoverController (issue #11): which card is "current" when
# several report the pointer, the hand reaction (magnify / peek) and its exact
# undo, and the inspector's source priority.
#
# Hover is driven by emitting CardNode's own signals, so nothing here depends on
# a real pointer.

var _pass := 0
var _fail := 0

var _r: BoardRenderer
var _hc: HoverController
var _policy: Dictionary = {}


func _ready() -> void:
	print("=== HoverController Tests ===\n")
	_r = BoardRenderer.new()
	add_child(_r)
	_hc = _r.hover
	_hc.policy = func() -> Dictionary: return _policy
	_r.set_perspective("p1")
	for z in ["p1_hand", "p2_hand", "p1_graveyard", "p1_ally_row"]:
		var anchor := Node2D.new()
		add_child(anchor)
		_r.register_zone(z, anchor)

	_test_front_card_of_fan_wins()
	_test_peek_any_card_of_peek_hand()
	_test_reapply_undoes_old_policy()
	_test_stacked_zone_only_top_counts()
	_test_card_moved_is_forgotten()
	_test_clear_drops_everything()
	_test_inspector_source_priority()

	print("\n=== Results: %d passed  %d failed ===" % [_pass, _fail])
	get_tree().quit(1 if _fail > 0 else 0)


func ok(cond: bool, name: String) -> void:
	if cond:
		_pass += 1
		print("  PASS  %s" % name)
	else:
		_fail += 1
		print("  FAIL  %s" % name)


func _card(id: String, zone: String) -> CardNode:
	var cn := CardNode.create(id, id, "1/1")
	add_child(cn)
	_r.register_card(id, cn)
	_r.place_card_in_zone(id, zone)
	return cn


func _hover(id: String) -> void:
	(_r.card_nodes[id] as CardNode).card_hovered.emit(id)


func _unhover(id: String) -> void:
	(_r.card_nodes[id] as CardNode).card_unhovered.emit(id)


func _reset() -> void:
	_hc.clear()
	_policy = {}


const BIG := BoardRenderer.HAND_CARD_SCALE * HoverController.HOVER_MAGNIFY


func _test_front_card_of_fan_wins() -> void:
	print("-- the front card of an overlapping fan is the current one")
	_policy = {"magnify": "p1_hand"}
	var a := _card("fa", "p1_hand")
	var b := _card("fb", "p1_hand")   # later in the fan = drawn in front (p1)
	_hover("fa")
	_hover("fb")
	ok(_hc.current_id == "fb", "front card is current")
	ok(is_equal_approx(b.scale.x, BIG), "front card magnified")
	ok(is_equal_approx(a.scale.x, BoardRenderer.HAND_CARD_SCALE), "covered card not magnified")
	ok(b.z_index == BoardRenderer.HAND_HOVER_Z_INDEX, "front card lifted above the fan")
	_unhover("fb")
	ok(_hc.current_id == "fa", "leaving the front card falls back to the one behind")
	ok(is_equal_approx(b.scale.x, BoardRenderer.HAND_CARD_SCALE), "left card shrinks back")
	ok(b.z_index != BoardRenderer.HAND_HOVER_Z_INDEX, "left card back in the fan order")
	ok(is_equal_approx(a.scale.x, BIG), "newly current card magnified")
	_unhover("fa")
	_reset()


func _test_peek_any_card_of_peek_hand() -> void:
	print("-- peek: every card of the peek hand shows its front while hovered")
	_policy = {"magnify": "p1_hand", "peek": ["p2_hand"]}
	var c := _card("pc", "p2_hand")
	ok(c._is_face_down, "opponent hand card starts face down")
	_hover("pc")
	ok(not c._is_face_down, "hovered card shows its front (no playable check)")
	ok(is_equal_approx(c.scale.x, BoardRenderer.HAND_CARD_SCALE), "peek does not magnify")
	_unhover("pc")
	ok(c._is_face_down, "unhovered card turns face down again")
	_reset()


func _test_reapply_undoes_old_policy() -> void:
	print("-- reapply: closing the peek window re-hides the hovered card")
	_policy = {"peek": ["p2_hand"]}
	var d := _card("rd", "p2_hand")
	_hover("rd")
	ok(not d._is_face_down, "peeked while the window is open")
	_policy = {}
	_hc.reapply()
	ok(d._is_face_down, "face down again once the policy no longer allows it")
	_unhover("rd")
	_reset()


func _test_stacked_zone_only_top_counts() -> void:
	print("-- stacked zone: only the top card counts")
	_card("g1", "p1_graveyard")
	_card("g2", "p1_graveyard")   # top of the pile
	_hover("g1")
	ok(_hc.current_id == "", "a covered pile card is never current")
	_hover("g2")
	ok(_hc.current_id == "g2", "the top card is")
	_unhover("g1")
	_unhover("g2")
	_reset()


func _test_card_moved_is_forgotten() -> void:
	print("-- a hovered card that changes zone is forgotten, not shrunk")
	_policy = {"magnify": "p1_hand"}
	var m := _card("mv", "p1_hand")
	_hover("mv")
	ok(is_equal_approx(m.scale.x, BIG), "magnified in hand")
	_r._zone_cards["p1_hand"].erase("mv")
	_r.place_card_in_zone("mv", "p1_ally_row")   # what the renderer's move does
	var table := m.scale
	_hc.on_card_moved("mv")
	ok(_hc.current_id == "", "no longer current")
	ok(m.scale == table, "the new zone's scale is left alone")
	_reset()


func _test_clear_drops_everything() -> void:
	print("-- clear (handoff) drops the hover and undoes the pop")
	_policy = {"magnify": "p1_hand"}
	var h := _card("ch", "p1_hand")
	_hover("ch")
	_hc.clear()
	ok(_hc.current_id == "", "nothing current")
	ok(is_equal_approx(h.scale.x, BoardRenderer.HAND_CARD_SCALE), "pop undone")
	_reset()


func _alt(pressed: bool) -> void:
	var k := InputEventKey.new()
	k.keycode = KEY_ALT
	k.physical_keycode = KEY_ALT
	k.pressed = pressed
	Input.parse_input_event(k)
	Input.flush_buffered_events()
	_hc._input(k)


func _test_inspector_source_priority() -> void:
	print("-- inspector: popup texture > pinned card > board card; Alt gates it")
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	var tex := ImageTexture.create_from_image(img)
	_hc.set_ui_texture(tex)
	ok(not _hc._inspector.visible, "hidden without Alt")
	_alt(true)
	ok(_hc._inspector.visible and _hc._inspector.texture == tex, "Alt shows the popup texture")
	_card("pin", "p1_ally_row")
	_hc.set_pinned_card("pin")
	ok(_hc._inspector.texture == tex, "a pinned card does not override a popup texture")
	_hc.clear_ui_texture(ImageTexture.new())
	ok(_hc._inspector.texture == tex, "clearing someone else's texture is a no-op")
	_hc.clear_ui_texture(tex)
	ok(_hc._ui_tex == null, "own texture cleared")
	_hc.clear_pinned_card()
	ok(not _hc._inspector.visible, "nothing left to show: hidden")
	_hc.set_ui_texture(tex)
	_alt(false)
	ok(not _hc._inspector.visible, "releasing Alt hides it")
	_hc.clear_ui_texture()
