class_name MatchView
extends RefCounted

# What ONE seat may know of a match (network plan A8): the state and the events
# with everything hidden from it taken out. This, never the GameState itself, is
# what leaves the host. A viewer who holds no seat ("" or any other name) is a
# spectator and sees what both players see.
#
#   look(session)            the match as this seat sees it
#   show(events, state, db)  events as this seat sees them, kept in `outbox`
#   to_command(data)         this seat's answer, back in the engine's terms
#
# WHO SEES WHAT (415): play, graveyards, the chain and removed cards are public;
# a hand is its owner's; a deck is nobody's; a face-down resource is known to
# its controller only (415.8c). A card on offer to this seat (a deck search, a
# look at the top card) or revealed to everyone is seen for as long as that
# lasts.
#
# WHAT CAN BE PLAYED. look()["state"] is a real GameState, so a client asks it
# the ordinary rules questions (StackResolver.can_submit, the target lists…) and
# gets the host's answers: what a seat may do depends on what it may see. The
# one exception is a search of one's own deck, whose cards are picked as the
# search is announced: _deck_searches() shows them while it can be played.
# test_match_view compares every answer. The host checks each command anyway.
#
# CARD IDS. An instance id names its place in the opening shuffle ("p2_deck_17")
# and follows the card everywhere, so none is ever sent. A card the seat can
# keep an eye on is called "#12" instead, and loses that name when it goes where
# the seat can't follow it: a deck, somebody else's hand. Coming back it gets a
# new one. Cards in those places are only counted: "?p2_hand:0", "?p2_hand:1"…
#
# A masked id becomes "" on its own, and vanishes from a list: how many cards of
# a hidden zone qualify for something is a secret too.

# Events that show a card to everybody, and where they name it.
const REVEALS := {
	"card_revealed": "card", "card_revealed_from_deck": "card_id",
	"reveal_pick_opened": "revealed", "reveal_pick_resolved": "card_id",
	"track_look_resolved": "revealed",
}
# Zones whose cards are seen by everyone unless they lie face down.
const FACE_DOWN_ZONES := ["resource_row", "chain", "rfg"]

var viewer := "":
	set(value):
		viewer = value
		seats = [value]
# The seats behind these eyes: just the viewer's, unless one screen serves
# several (hotseat).
var seats: Array = [""]
# Events not collected yet, oldest first.
var outbox: Array[GameEvent] = []

var _names: Dictionary = {}   # instance id → "#n", for the cards it can follow
var _last_name := 0


static func make(p_viewer: String) -> MatchView:
	var v := MatchView.new()
	v.viewer = p_viewer
	return v


func to_dict() -> Dictionary:
	return StateCodec.save_fields(self)


static func from_dict(d: Dictionary) -> MatchView:
	var v := MatchView.new()
	StateCodec.load_fields(v, d)
	return v


# ── The state ─────────────────────────────────────────────────────────────────

# Everything a client needs to draw the match. `request` is null unless this
# seat is the one asked; `moves` is the seq its next command must carry.
func look(session: MatchSession) -> Dictionary:
	var state := session.state
	_rename(state, session.db)
	var r := session.request()
	return {
		"viewer": viewer,
		"seats": seats.duplicate(),
		"ais": session.state.seats().filter(session.is_ai),
		"stalled": session.stalled,
		"phase": session.phase,
		"result": _mask(session.result, state),
		"moves": session.command_log.size(),
		"waiting_for": session.waiting_for(),
		"asked": r.kind if r else "",
		"request": _mask(r.to_dict(), state) if r and r.player_id in seats else null,
		"state": _masked_state(state, session.db),
	}


func _masked_state(state: GameState, db) -> GameState:
	var out := GameState.new()
	for field in StateCodec.field_names(state):
		if field not in ["cards", "zones", "players", "game_seed"]:
			_put(out, field, _mask(state.get(field), state))
	out.seed_random(0)   # the seed gives every deck away
	for pid in state.players:
		out.players[pid] = _masked_copy(state.players[pid], PlayerState.new(), state)
	var shown := _shown(state, db)
	for zid in state.zones:
		var zone: Zone = state.zones[zid]
		var copy := Zone.make(zone.zone_id, zone.zone_type, zone.owner)
		for i in zone.card_ids.size():
			var card := state.get_card(zone.card_ids[i])
			var seen := _masked_card(card, state, shown)
			if seen.instance_id == "":
				seen.instance_id = "?%s:%d" % [zid, i]
			copy.card_ids.append(seen.instance_id)
			out.cards[seen.instance_id] = seen
		out.zones[zid] = copy
	return out


func _masked_card(card: CardInstance, state: GameState, shown: Dictionary) -> CardInstance:
	if _identified(card, state, shown):
		return _masked_copy(card, CardInstance.new(), state)
	# A card back: whose it is, where it lies, and which way it is turned.
	var back := CardInstance.create(_names.get(card.instance_id, ""), "", card.owner, card.zone_id)
	back.controller = card.controller
	back.is_exhausted = card.is_exhausted
	back.face_down = true
	return back


func _masked_copy(from: Object, to: Object, state: GameState) -> Object:
	for field in StateCodec.field_names(from):
		_put(to, field, _mask(from.get(field), state))
	return to


static func _put(obj: Object, field: String, value: Variant) -> void:
	if value is Array:
		var typed: Array = (obj.get(field) as Array).duplicate()
		typed.assign(value)
		value = typed
	obj.set(field, value)


# Any engine value, with this seat's names in place of instance ids.
func _mask(value: Variant, state: GameState) -> Variant:
	match typeof(value):
		TYPE_STRING:
			if state.cards.has(value):
				return _names.get(value, "")
			if ":" in value:   # a buff id can carry one: "prevent…from:p1_deck_3:fire"
				var parts: Array = Array(value.split(":")).map(
						func(part: String) -> String: return _mask(part, state))
				return ":".join(PackedStringArray(parts))
		TYPE_ARRAY:
			var out: Array = []
			for item in value:
				if not _is_hidden(item, state):
					out.append(_mask(item, state))
			if value.is_typed() and value.get_typed_builtin() != TYPE_OBJECT:
				return Array(out, value.get_typed_builtin(), "", null)
			return out
		TYPE_DICTIONARY:
			var out := {}
			for key in value:
				if not _is_hidden(key, state):
					out[_mask(key, state)] = _mask(value[key], state)
			return out
		TYPE_OBJECT:
			if value == null:
				return null
			return _masked_copy(value, value.get_script().new(), state)
	return value


func _is_hidden(value: Variant, state: GameState) -> bool:
	return value is String and state.cards.has(value) and not _names.has(value)


# Is this the id of a card that is only counted?
static func is_unnamed(id: String) -> bool:
	return id.begins_with("?")


# ── What the seat can see ─────────────────────────────────────────────────────

# Can it keep track of a card lying in `zone`? If not, one is as good as another.
func _follows(zone: Zone) -> bool:
	return zone != null and zone.zone_type != "deck" \
			and (zone.zone_type != "hand" or zone.owner in seats)


# Does it know which card this is?
func _identified(card: CardInstance, state: GameState, shown: Dictionary) -> bool:
	if shown.has(card.instance_id):
		return true
	var zone := state.zones.get(card.zone_id) as Zone
	return _follows(zone) and (not card.face_down or card.controller in seats \
			or zone.zone_type not in FACE_DOWN_ZONES)


# Hidden cards this seat is being shown right now: what its own open questions
# are about, and a reveal still on the table.
func _shown(state: GameState, db) -> Dictionary:
	var out := {}
	if not DecisionRequests.is_blocked(state):
		return _deck_searches(state, db)
	if not state.pending_reveal_pick_private:
		for id in state.pending_reveal_pick_all:
			out[id] = true
	for kind: String in MatchCommands.DECISIONS:
		if not kind.begins_with("decline_") and MatchCommands.owner_of(state, kind) in seats:
			var r := DecisionRequests.answered_by(state, kind, db)
			_collect_ids([r.options, r.context], state, out)
	return out


# What this seat's own deck holds for the searches it could announce right now
# (Premeditation, The Missing Diplomat). They keep their places: searching is
# looking through the whole deck (rule 413.1), and the browser shows them.
func _deck_searches(state: GameState, db) -> Dictionary:
	var out := {}
	var seat := state.priority_player
	if seat not in seats or DecisionRequests.is_blocked(state):
		return out
	for zone in [seat + "_hand", seat + "_resource_row"]:
		for card in state.cards_in_zone(zone):
			var req := StackResolver.get_graveyard_search_requirement(db.get_def(card.card_def_id))
			if req.get("source", "") != "deck":
				continue
			var id := card.instance_id
			if StackResolver.can_play_ability_no_target_check(state, id, seat, db) \
					or StackResolver.can_use_quest_no_target_check(state, id, seat, db):
				for found in StackResolver.get_graveyard_search_candidates(state, seat, req, db):
					out[found] = true
	return out


static func _collect_ids(value: Variant, state: GameState, into: Dictionary) -> void:
	if value is String and state.cards.has(value):
		into[value] = true
	elif value is Array:
		for item in value:
			_collect_ids(item, state, into)
	elif value is Dictionary:
		for key in value:
			_collect_ids(value[key], state, into)


# Bring the names in line with where every card is now. Zone by zone: going
# through state.cards would hand out names in the order of the opening shuffle.
func _rename(state: GameState, db) -> void:
	var shown := _shown(state, db)
	for zid in state.zones:
		var zone: Zone = state.zones[zid]
		var follows := _follows(zone)
		for id in zone.card_ids:
			if not follows and not shown.has(id):
				_names.erase(id)
			elif not _names.has(id):
				_name(id)


func _name(id: String) -> String:
	_last_name += 1
	_names[id] = "#%d" % _last_name
	return _names[id]


# ── The events ────────────────────────────────────────────────────────────────

# Take in what one command caused. `state` is where it led.
func show(events: Array[GameEvent], state: GameState, db) -> void:
	for id in _shown(state, db):
		if not _names.has(id):
			_name(id)
	var revealed := {}   # by one of these events
	for e in events:
		outbox.append(_masked_event(e, state, revealed))
	_rename(state, db)


func _masked_event(e: GameEvent, state: GameState, revealed: Dictionary) -> GameEvent:
	# Cards whose face this event shows. A client can't always look them up
	# afterwards: a card revealed, then put into a hand, is gone from its state.
	var faces: Array = []
	if e.event_type == "card_moved":
		faces = _follow_move(e, state, revealed)
	elif REVEALS.has(e.event_type) and not e.payload.get("private", false):
		var ids: Variant = e.payload.get(REVEALS[e.event_type], "")
		for id: String in (ids if ids is Array else [ids]):
			if state.cards.has(id):
				revealed[id] = true
				faces.append(id)
				if not _names.has(id):
					_name(id)
	var payload: Dictionary = _mask(e.payload, state)
	if not faces.is_empty():
		payload["faces"] = {}
		for id: String in faces:
			payload["faces"][_names[id]] = state.get_card(id).card_def_id
	return GameEvent.make(e.event_type, payload)


# A card changes zone: name it, rename it or lose sight of it. Returns it when
# its face is seen where it lands.
func _follow_move(e: GameEvent, state: GameState, revealed: Dictionary) -> Array:
	var id: String = e.payload["card"]
	var to := state.zones.get(e.payload["to"]) as Zone
	var came_from_sight := _follows(state.zones.get(e.payload["from"]) as Zone)
	if not _follows(to):
		# Out of sight, it keeps its name to the end of this batch, so that what
		# just happened to it still reads. Moved again in there, nobody knows.
		if not came_from_sight and not revealed.has(id):
			_names.erase(id)
		return []
	if not came_from_sight and not revealed.has(id):
		_name(id)
	var card := state.get_card(id)
	return [id] if not card.face_down or card.controller in seats \
			or to.zone_type not in FACE_DOWN_ZONES else []


# ── The answers ───────────────────────────────────────────────────────────────

# A command as this seat wrote it ({"kind", "value", "seq"}), for
# MatchSession.apply(). Whoever it claims to be from, it is from this seat, and
# an id it was never given means nothing.
#
# A refusal's last_error speaks of real ids: don't send that text back.
func to_command(data: Dictionary, state: GameState) -> MatchCommand:
	var ids := {}
	for id in _names:
		ids[_names[id]] = id
	var player: String = str(data.get("player_id", ""))
	var cmd := MatchCommand.make(str(data.get("kind", "")), player if player in seats else viewer,
			_unmask(data.get("value"), ids, state))
	cmd.seq = data["seq"] if data.get("seq") is int else -1
	return cmd


static func _unmask(value: Variant, ids: Dictionary, state: GameState) -> Variant:
	if value is String:
		return ids.get(value, "" if state.cards.has(value) else value)
	if value is Array:
		return value.map(func(item: Variant) -> Variant: return _unmask(item, ids, state))
	if value is Dictionary:
		var out := {}
		for key in value:
			out[key] = _unmask(value[key], ids, state)
		return out
	return value
