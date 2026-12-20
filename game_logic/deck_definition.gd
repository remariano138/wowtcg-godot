class_name DeckDefinition
extends RefCounted

# Static definition of one deck (spec §9.2): hero + card entries + metadata.
# Loaded from a JSON file by DeckManager. Knows nothing about zones,
# CardInstances, or the live game.

var deck_id: String = ""            # unique, filename-safe; equals the JSON filename stem
var display_name: String = ""
var hero_card_def_id: String = ""
var card_entries: Array[DeckCardEntry] = []
# Side deck (SIDE_SIZE cards): cards swapped into the main deck BETWEEN games,
# never part of the 60 and never shuffled into the runtime Deck. Empty for
# every deck that doesn't use one, and omitted from the JSON when empty so an
# untouched deck file never gains a key.
var side_entries: Array[DeckCardEntry] = []
# Named side-deck presets (see DeckVariation): the swaps a player repeats
# against a known matchup. Empty for a deck that has none, and omitted from the
# JSON when empty.
var variations: Array[DeckVariation] = []
var recommended_ai_id: String = ""  # AIProfile id, empty = use generic fallback
var strategy: String = ""           # one-line strategy blurb shown in the deck picker
var source: String = ""             # "battle_ready" | "ideas"
var metadata: Dictionary = {}
# File-format detail, never serialized: whether the JSON file on disk starts
# with a UTF-8 byte-order mark. Five shipped decks do, the rest don't; the
# deck editor writes the file back the way it found it (docs/workflow/decks.md).
var file_has_bom: bool = false


func total_cards() -> int:
	return _count(card_entries)


func side_total() -> int:
	return _count(side_entries)


static func _count(entries: Array[DeckCardEntry]) -> int:
	var n := 0
	for entry in entries:
		n += entry.count
	return n


# Flatten entries into the pre-shuffle def_id list the runtime Deck expects.
func expand_card_ids() -> Array[String]:
	var ids: Array[String] = []
	for entry in card_entries:
		for i in range(entry.count):
			ids.append(entry.card_def_id)
	return ids


func to_dict() -> Dictionary:
	var entries := []
	for entry in card_entries:
		entries.append(entry.to_dict())
	var side := []
	for entry in side_entries:
		side.append(entry.to_dict())
	var vars_out := []
	for v in variations:
		vars_out.append(v.to_dict())
	return {
		"deck_id": deck_id,
		"display_name": display_name,
		"hero_card_def_id": hero_card_def_id,
		"card_entries": entries,
		"side_entries": side,
		"variations": vars_out,
		"recommended_ai_id": recommended_ai_id,
		"strategy": strategy,
		"source": source,
		"metadata": metadata,
	}


static func from_dict(d: Dictionary) -> DeckDefinition:
	var deck := DeckDefinition.new()
	deck.deck_id = str(d.get("deck_id", ""))
	deck.display_name = str(d.get("display_name", ""))
	deck.hero_card_def_id = str(d.get("hero_card_def_id", ""))
	for entry_dict in d.get("card_entries", []):
		deck.card_entries.append(DeckCardEntry.from_dict(entry_dict))
	for entry_dict in d.get("side_entries", []):
		deck.side_entries.append(DeckCardEntry.from_dict(entry_dict))
	for v_dict in d.get("variations", []):
		deck.variations.append(DeckVariation.from_dict(v_dict))
	deck.recommended_ai_id = str(d.get("recommended_ai_id", ""))
	deck.strategy = str(d.get("strategy", ""))
	deck.source = str(d.get("source", ""))
	deck.metadata = d.get("metadata", {})
	return deck
