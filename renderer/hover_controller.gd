class_name HoverController
extends Node

# The ONE owner of "what is the pointer on" (issue #11). Before this, three
# places each kept their own copy: CardNode emitted raw enter/leave, the scene
# kept a hand-hover list for the magnify pop and the hidden-hand peek, and the
# renderer kept its own hovered id for the Alt inspector — with two different
# "which overlapping card wins" rules, and four writers fighting over the
# inspector's visibility (the Combat window had to re-show it every frame).
#
# Now:
#   CardNode           — still the only DETECTOR (raw enter/leave signals).
#   HoverController    — arbitrates ONE current card, applies the hand reaction
#                        (magnify / peek) and owns the inspector, whose content
#                        comes from prioritised sources, so no writer can undo
#                        another's work.
#   The scene          — supplies the POLICY only (which hand magnifies, which
#                        face-down hands may be peeked) through `policy`, and
#                        calls reapply() when that policy changes.
#
# Inspector sources, highest priority first (only while Alt is held):
#   1. a card texture hovered inside a HUD popup     (set_ui_texture)
#   2. a card pinned by HUD text, e.g. a Combat name (set_pinned_card)
#   3. the current board card                        (CardNode hover)

const HOVER_MAGNIFY := 1.2   # hand cards of the magnify zone grow on hover

var renderer: BoardRenderer = null

# () -> {"magnify": String zone_id, "peek": Array of zone_ids}. "magnify" is the
# hand that pops on hover (the seated player's own); "peek" lists the face-down
# hands whose cards show their front while hovered (hotseat ambush window or a
# private choice owed by the off-screen player). An unset policy means no hand
# reaction at all.
var policy: Callable = Callable()

# The card the pointer is on, after arbitration ("" = none).
var current_id: String = ""

var _hovered: Array[String] = []   # every card reporting the pointer, entry order

# The hand reaction currently applied, remembered so it can be undone exactly —
# even after the policy that caused it has changed.
var _raised_id: String = ""
var _raised_zone: String = ""
var _raised_flipped: bool = false
var _raised_magnified: bool = false

var _inspector: TextureRect = null
var _ui_tex: Texture2D = null
var _pinned_id: String = ""


func _ready() -> void:
	# Its own CanvasLayer: the inspector is a screen-space reading aid, so it
	# must not rotate with the board camera.
	var layer := CanvasLayer.new()
	layer.layer = Layers.INSPECTOR
	add_child(layer)
	_inspector = TextureRect.new()
	_inspector.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_inspector.expand_mode  = TextureRect.EXPAND_IGNORE_SIZE
	_inspector.size         = Vector2(CardNode.W * 4, CardNode.H * 4)   # ~4x the card node
	_inspector.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_inspector.visible      = false
	_inspector.z_index      = 100
	layer.add_child(_inspector)


func register(node: Node2D) -> void:
	if node.has_signal("card_hovered"):
		node.card_hovered.connect(_on_card_hovered)
	if node.has_signal("card_unhovered"):
		node.card_unhovered.connect(_on_card_unhovered)


# ── Hover tracking ─────────────────────────────────────────────────────────────

func _on_card_hovered(instance_id: String) -> void:
	if not _hovered.has(instance_id):
		_hovered.append(instance_id)
	_recompute()


func _on_card_unhovered(instance_id: String) -> void:
	_hovered.erase(instance_id)
	_recompute()


# A card that changes zone while under the pointer never emits card_unhovered
# (the pointer did not move). Forget it: the renderer's move rewrites its scale
# and draw order for the new zone, so its hand reaction must not be undone on
# top of that.
func on_card_moved(instance_id: String) -> void:
	if instance_id == _raised_id:
		_forget_raised()
	if _hovered.has(instance_id):
		_hovered.erase(instance_id)
		_recompute()


# These nodes go by other ids now ({old: new}): unnamed cards of a hidden hand, or
# one that has just been played from it.
func on_cards_renamed(names: Dictionary) -> void:
	_raised_id = names.get(_raised_id, _raised_id)
	current_id = names.get(current_id, current_id)
	for i in _hovered.size():
		_hovered[i] = names.get(_hovered[i], _hovered[i])


# Drop everything (hotseat handoff: the outgoing seat's hover must not stay
# magnified or peeked behind the overlay — no unhover fires while input is
# blocked).
func clear() -> void:
	_lower_raised()
	_hovered.clear()
	current_id = ""
	_refresh_inspector()


# The policy changed (seat switch, ambush or choice-peek window opened/closed):
# undo the reaction applied under the old one and apply the new one.
func reapply() -> void:
	_lower_raised()
	_raise(current_id)


func _recompute() -> void:
	var best := _pick_current()
	if best == current_id:
		return
	_lower_raised()
	current_id = best
	_raise(current_id)
	_refresh_inspector()


# Several cards can report the pointer at once (a tight hand fan, cards stacked
# on one anchor). Exactly one of them is the card the pointer is visually on —
# and the one a click resolves to:
#   - a hand card beats a board card (the hands draw above the board), and among
#     hand cards the FRONT one of the fan wins (it covers the others) — this is
#     also what keeps a peek from revealing several hidden cards at once;
#   - in a stacked zone (deck, graveyard, hero card) only the top card counts;
#   - otherwise the card entered most recently wins.
func _pick_current() -> String:
	var best := ""
	var best_rank := -1
	for i in _hovered.size():
		var id: String = _hovered[i]
		var node := renderer.card_nodes.get(id) as Node2D
		if node == null or not is_instance_valid(node):
			continue
		var zone := renderer._zone_of_card(id)
		if zone != "attached" and zone != "" and not (zone in BoardRenderer.SPREAD_ZONES):
			var pile: Array = renderer._zone_cards.get(zone, [])
			if not pile.is_empty() and pile[-1] != id:
				continue
		var rank := i
		if zone in BoardRenderer.HAND_ZONES:
			rank = 100000 + renderer.hand_fan_order(id)
		if rank > best_rank:
			best_rank = rank
			best = id
	return best


# ── Hand reaction (magnify + peek) ─────────────────────────────────────────────

func _policy() -> Dictionary:
	return policy.call() if policy.is_valid() else {}


func _raise(instance_id: String) -> void:
	if instance_id == "":
		return
	var cn := renderer.card_nodes.get(instance_id) as CardNode
	if cn == null:
		return
	var zone := renderer._zone_of_card(instance_id)
	if not (zone in BoardRenderer.HAND_ZONES):
		return
	var pol := _policy()
	var flip: bool = zone in (pol.get("peek", []) as Array)
	var magnify: bool = zone == String(pol.get("magnify", ""))
	if not flip and not magnify:
		return
	if flip:
		cn.show_card_front()
	if magnify:
		cn.set_base_scale(Vector2.ONE * (BoardRenderer.HAND_CARD_SCALE * HOVER_MAGNIFY))
		# Above the whole fan, not just its left neighbour — a fanned hand card is
		# partly covered by the one to its right until it is hovered.
		cn.z_index = BoardRenderer.HAND_HOVER_Z_INDEX
	_raised_id = instance_id
	_raised_zone = zone
	_raised_flipped = flip
	_raised_magnified = magnify


func _lower_raised() -> void:
	if _raised_id == "":
		return
	var cn := renderer.card_nodes.get(_raised_id) as CardNode
	# Only undo while the card is still where the reaction was applied — a card
	# that has left the hand was re-laid out by the renderer already.
	if cn and is_instance_valid(cn) and renderer._zone_of_card(_raised_id) == _raised_zone:
		if _raised_flipped and not renderer._should_show_front(_raised_zone):
			cn.show_card_back()
		if _raised_magnified:
			cn.set_base_scale(Vector2.ONE * BoardRenderer.HAND_CARD_SCALE)
			renderer.restore_hand_z(_raised_id)   # back behind its right-hand neighbour
	_forget_raised()


func _forget_raised() -> void:
	_raised_id = ""
	_raised_zone = ""
	_raised_flipped = false
	_raised_magnified = false


# ── Inspector (Alt + hover) ────────────────────────────────────────────────────

func _input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).keycode == KEY_ALT:
		_refresh_inspector()
	elif event is InputEventMouseMotion and Input.is_key_pressed(KEY_ALT):
		_refresh_inspector()   # the inspector follows the mouse


# HUD popups (graveyard/reveal browser, Track Humanoids look, …) paint their
# cards as plain Buttons/TextureRects, not CardNodes, so they report the texture
# under the mouse instead.
func set_ui_texture(tex: Texture2D) -> void:
	_ui_tex = tex
	_refresh_inspector()


# Passing the texture makes the clear a no-op if some other element has already
# claimed the hover (mouse_exited can arrive after the next mouse_entered).
func clear_ui_texture(tex: Texture2D = null) -> void:
	if tex != null and _ui_tex != tex:
		return
	_ui_tex = null
	_refresh_inspector()


# HUD text standing for a board card (the Combat window's combatant names):
# Alt examines the real card, anchored beside its node — which disambiguates
# same-named allies.
func set_pinned_card(card_id: String) -> void:
	_pinned_id = card_id
	_refresh_inspector()


func clear_pinned_card() -> void:
	_pinned_id = ""
	_refresh_inspector()


# The single decision point for the inspector and the Alt peeks. Every source
# change and every Alt press/release lands here, so the outcome never depends
# on which writer spoke last.
func _refresh_inspector() -> void:
	if _inspector == null:
		return
	if not Input.is_key_pressed(KEY_ALT):
		_inspector.visible = false
		renderer._close_graveyard_peek()
		return
	if _ui_tex:
		renderer._close_graveyard_peek()
		_show_at_mouse(_ui_tex)
		return
	if _pinned_id != "":
		renderer._close_graveyard_peek()
		_show_beside_card(_pinned_id)
		return
	if current_id == "":
		_inspector.visible = false
		renderer._close_graveyard_peek()
		return
	var zone_id := renderer._zone_of_card(current_id)
	# Alt over a graveyard pile opens the browser for the whole pile.
	if zone_id.ends_with("_graveyard"):
		_inspector.visible = false
		renderer._open_graveyard_peek(zone_id)
		return
	# Attachments (rule 400) all sit at the same place behind their host, so a
	# host carrying several (three Rends on a hero) shows only the top one and
	# the inspector could never reach the others. With more than one on the
	# host, Alt+hover opens the whole stack in the graveyard-style browser
	# instead of magnifying the single card under the cursor.
	if zone_id == "attached":
		var host_id: String = str(renderer._attachment_hosts.get(current_id, ""))
		var att_ids: Array = renderer._attachments_of(host_id) if host_id != "" else []
		if att_ids.size() > 1:
			_inspector.visible = false
			renderer._open_attachment_peek(host_id, att_ids)
			return
	renderer._close_graveyard_peek()
	var cn := renderer.card_nodes.get(current_id) as CardNode
	if not cn or not cn._tex_rect or not cn._tex_rect.texture:
		_inspector.visible = false
		return
	_show_at_mouse(cn._tex_rect.texture)


func _show_at_mouse(tex: Texture2D) -> void:
	_inspector.texture = tex
	var mouse:   Vector2 = get_viewport().get_mouse_position()
	var vp_size: Vector2 = get_viewport().get_visible_rect().size
	var sz:      Vector2 = _inspector.size
	_inspector.position = Vector2(
		clamp(mouse.x + 24, 0.0, vp_size.x - sz.x),
		clamp(mouse.y - sz.y * 0.5, 0.0, vp_size.y - sz.y))
	_inspector.visible = true


# Camera-aware: the node position is taken through the canvas transform, so the
# P2 seat's rotated view anchors correctly too.
func _show_beside_card(card_id: String) -> void:
	var cn := renderer.card_nodes.get(card_id) as CardNode
	if not cn or not cn._tex_rect or not cn._tex_rect.texture:
		_inspector.visible = false
		return
	_inspector.texture = cn._tex_rect.texture
	var screen_pos: Vector2 = cn.get_global_transform_with_canvas().origin
	var vp_size: Vector2 = get_viewport().get_visible_rect().size
	var sz:      Vector2 = _inspector.size
	_inspector.position = Vector2(
		clamp(screen_pos.x + CardNode.W, 0.0, vp_size.x - sz.x),
		clamp(screen_pos.y - sz.y * 0.5, 0.0, vp_size.y - sz.y))
	_inspector.visible = true
