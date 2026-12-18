class_name SideDeckSwap
extends RefCounted

# The side-deck swap model: the pure data half of the "side deck swapper", the
# between-games step where a player exchanges cards between their main deck and
# their side deck before locking in the deck they will play.
#
# IT IS INDEPENDENT OF THE GAME ENGINE. It owns a working COPY of a
# DeckDefinition and nothing else — no GameState, no CardInstance, no zones, no
# UI. The engine only ever receives the result (`deck`, via
# DeckManager.get_runtime_deck_from_def), so a swapped deck is indistinguishable
# from one that was written that way on disk.
#
# A swap MOVES one copy between the two entry lists, which is why no 1-for-1
# rule is written anywhere: the two existing size rules already imply it. The
# main deck has a 60-card MINIMUM and the side deck a SIDE_SIZE ceiling, so from
# a 60 + 10 deck, taking a card out without putting one back leaves 59 (illegal)
# and putting one in without taking one out leaves 11 (illegal). Legality is
# asked of DeckManager.authorize_deck_def, exactly as the deck editor asks it,
# so the swapper can never produce a deck the launcher would then refuse.
#
# `swaps_out()` / `swaps_in()` are the diff against the deck as it was loaded —
# what the player took OUT of the main deck and what they brought IN — which is
# what the UI shows and the only reason the baseline is kept at all.

var deck: DeckDefinition = null          # the working copy; `deck` IS the result
var _base: DeckDefinition = null         # the deck AS SAVED, never modified
var _base_main: Dictionary = {}          # card_def_id -> count in the main deck as loaded


static func from_deck(source: DeckDefinition) -> SideDeckSwap:
	var s := SideDeckSwap.new()
	# A deep copy: the on-disk definition must be untouched, so a cancelled
	# swap — or a rematch, which re-sideboards from the base — starts clean.
	s.deck = DeckDefinition.from_dict(source.to_dict())
	s.deck.file_has_bom = source.file_has_bom
	s.deck.source = source.source
	# A second copy, kept pristine: every question about the SAVED deck — which
	# variations still fit, what reset() restores — is asked of this one. Asking
	# the working copy instead is wrong in a way that is easy to miss: with a
	# swap already made, a variation that takes out a card now in the side deck
	# reads as obsolete and silently disappears from the preset list.
	s._base = DeckDefinition.from_dict(source.to_dict())
	for entry in source.card_entries:
		s._base_main[entry.card_def_id] = int(s._base_main.get(entry.card_def_id, 0)) + entry.count
	return s


# Whether there is anything to swap at all. A deck with no side deck is locked
# in as-is and the swapper never needs to open.
func has_side_deck() -> bool:
	return not deck.side_entries.is_empty() or not swaps_out().is_empty()


func main_total() -> int:
	return deck.total_cards()


func side_total() -> int:
	return deck.side_total()


# Move one copy of `card_def_id` from the main deck to the side deck ("out").
# Returns true when something moved.
func take_out(card_def_id: String) -> bool:
	return _move(deck.card_entries, deck.side_entries, card_def_id)


# Move one copy the other way ("in").
func bring_in(card_def_id: String) -> bool:
	return _move(deck.side_entries, deck.card_entries, card_def_id)


# Back to the deck exactly as it was loaded.
func reset() -> void:
	deck.card_entries = _copy_entries(_base.card_entries)
	deck.side_entries = _copy_entries(_base.side_entries)


static func _copy_entries(entries: Array[DeckCardEntry]) -> Array[DeckCardEntry]:
	var out: Array[DeckCardEntry] = []
	for e in entries:
		out.append(DeckCardEntry.make(e.card_def_id, e.count))
	return out


# The deck AS SAVED. Variations are judged against this, never against the
# working copy.
func base_deck() -> DeckDefinition:
	return _base


# The presets that can be applied, read off the saved deck.
func valid_variations() -> Array[DeckVariation]:
	return DeckManager.valid_variations(_base)


# Replace the preset list (a save or a delete from the swapper screen). Both
# copies carry it: the working copy because it is what gets locked in, the
# saved copy because that is what validity and the dropdown read.
func set_variations(list: Array[DeckVariation]) -> void:
	deck.variations = list
	var mirror: Array[DeckVariation] = []
	for v in list:
		mirror.append(v)
	_base.variations = mirror


# Apply a saved preset: reset to the saved deck, then replay its swaps. Returns
# "" on success, else why it could not be applied — the same local check the
# editor uses, re-asked here because a variation may have been saved against an
# older version of the deck. Replaying through take_out / bring_in is what
# guarantees a preset can never encode a deck the size rules would refuse.
func apply_variation(v: DeckVariation) -> String:
	var reason := v.invalid_reason(_base)
	if reason != "":
		return reason
	reset()
	for e in v.out_entries:
		for i in e.count:
			if not take_out(e.card_def_id):
				reset()
				return "takes out more copies of %s than the main deck holds" % e.card_def_id
	for e in v.in_entries:
		for i in e.count:
			if not bring_in(e.card_def_id):
				reset()
				return "brings in more copies of %s than the side deck holds" % e.card_def_id
	return ""


# The swaps currently made, as a named preset ready to be saved on the deck.
func as_variation(variation_name: String, description: String = "") -> DeckVariation:
	return DeckVariation.make(variation_name, swaps_out(), swaps_in(), description)


# What left the main deck: [{card_def_id, count}], biggest first then by id.
func swaps_out() -> Array:
	return _diff(true)


# What entered it.
func swaps_in() -> Array:
	return _diff(false)


func has_changes() -> bool:
	return not (swaps_out().is_empty() and swaps_in().is_empty())


# Rule-100 legality of the deck as it now stands (main minimum, side ceiling,
# copies, faction/class icons, Talent specs) — the launcher's own check, so a
# locked-in deck is always one it will accept.
func errors(db) -> Array[String]:
	return DeckManager.authorize_deck_def(deck, db)


func _move(from: Array[DeckCardEntry], to: Array[DeckCardEntry], card_def_id: String) -> bool:
	for i in from.size():
		if from[i].card_def_id != card_def_id:
			continue
		from[i].count -= 1
		if from[i].count <= 0:
			from.remove_at(i)
		for entry in to:
			if entry.card_def_id == card_def_id:
				entry.count += 1
				return true
		to.append(DeckCardEntry.make(card_def_id, 1))
		return true
	return false


func _diff(out: bool) -> Array:
	var now: Dictionary = {}
	for entry in deck.card_entries:
		now[entry.card_def_id] = int(now.get(entry.card_def_id, 0)) + entry.count
	var rows: Array = []
	var done: Dictionary = {}
	for id in _base_main.keys() + now.keys():
		if done.has(id):
			continue
		done[id] = true
		var delta: int = int(now.get(id, 0)) - int(_base_main.get(id, 0))
		var n: int = -delta if out else delta
		if n > 0:
			rows.append({"card_def_id": id, "count": n})
	rows.sort_custom(func(a, b) -> bool:
		if a["count"] != b["count"]:
			return a["count"] > b["count"]
		return String(a["card_def_id"]) < String(b["card_def_id"]))
	return rows
