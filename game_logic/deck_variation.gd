class_name DeckVariation
extends RefCounted

# A named side-deck PRESET ("anti weapons", "disarm"): the swaps a player makes
# over and over against a known matchup, saved with the deck so they can be
# applied in one click instead of rebuilt card by card before every game.
#
# IT STORES THE SWAPS, NOT THE RESULTING DECK — a list of what comes OUT of the
# main deck and what goes IN from the side deck. That is the whole design
# decision and it buys three things:
#   * the in-game swapper can DISPLAY a preset exactly as it displays a manual
#     swap (the OUT / IN panel is the same diff, already in this shape);
#   * applying one is just replaying take_out / bring_in on a reset swap, so a
#     preset can never encode a deck the size rules would refuse;
#   * validity against an EDITED deck is a local question (is that card still
#     in the main deck / still in the side deck, in that many copies?) rather
#     than a diff of two 60-card lists.
#
# A variation is OBSOLETE once the deck no longer supports its swaps — the
# editor checks this (DeckManager.invalid_variations) and drops it on save,
# while leaving every variation the edit didn't touch alone.

var name: String = ""
var description: String = ""                 # player note: why/when to use it
var out_entries: Array[DeckCardEntry] = []   # leaves the main deck
var in_entries: Array[DeckCardEntry] = []    # enters it, from the side deck


static func make(variation_name: String, outs: Array, ins: Array, desc: String = "") -> DeckVariation:
	# `outs` / `ins` are [{card_def_id, count}] rows — SideDeckSwap's diff shape.
	var v := DeckVariation.new()
	v.name = variation_name
	v.description = desc
	for row in outs:
		v.out_entries.append(DeckCardEntry.make(str(row["card_def_id"]), int(row["count"])))
	for row in ins:
		v.in_entries.append(DeckCardEntry.make(str(row["card_def_id"]), int(row["count"])))
	return v


func to_dict() -> Dictionary:
	var outs := []
	for e in out_entries:
		outs.append(e.to_dict())
	var ins := []
	for e in in_entries:
		ins.append(e.to_dict())
	# "description" is omitted when empty, so older deck files resave unchanged.
	var d := {"name": name}
	if description != "":
		d["description"] = description
	d["out"] = outs
	d["in"] = ins
	return d


static func from_dict(d: Dictionary) -> DeckVariation:
	var v := DeckVariation.new()
	v.name = str(d.get("name", ""))
	v.description = str(d.get("description", ""))
	for e in d.get("out", []):
		v.out_entries.append(DeckCardEntry.from_dict(e))
	for e in d.get("in", []):
		v.in_entries.append(DeckCardEntry.from_dict(e))
	return v


func is_empty() -> bool:
	return out_entries.is_empty() and in_entries.is_empty()


# Why this variation can no longer be applied to `deck`, or "" when it can.
# Checked against the SAVED deck: every card it takes out must still be in the
# main deck in at least that many copies, and every card it brings in must
# still be in the side deck in at least that many.
func invalid_reason(deck: DeckDefinition, db = null) -> String:
	for e in out_entries:
		if _count_in(deck.card_entries, e.card_def_id) < e.count:
			return "takes out %d× %s, which the main deck no longer has" % [e.count, _label(e.card_def_id, db)]
	for e in in_entries:
		if _count_in(deck.side_entries, e.card_def_id) < e.count:
			return "brings in %d× %s, which the side deck no longer has" % [e.count, _label(e.card_def_id, db)]
	return ""


func is_valid_for(deck: DeckDefinition) -> bool:
	return invalid_reason(deck) == ""


static func _count_in(entries: Array[DeckCardEntry], card_def_id: String) -> int:
	var n := 0
	for e in entries:
		if e.card_def_id == card_def_id:
			n += e.count
	return n


static func _label(card_def_id: String, db) -> String:
	var def: CardDef = db.get_def(card_def_id) if db else null
	return def.card_name if def else card_def_id
