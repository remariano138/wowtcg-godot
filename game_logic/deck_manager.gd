class_name DeckManager
extends RefCounted

# Single entry point for deck data (spec §9.5). Nothing else reads deck files
# or calls DeckLibrary directly — validation, loading, AI-profile lookup and
# DeckDefinition → runtime Deck conversion all live here.
#
# Modes:
#   get_available_decks()   — categorized index of deck ids on disk.
#   load_deck(id)           — parse + validate one deck file → DeckDefinition.
#   authorize_deck(id, db)  — full rule-100 legality check against the card db.
#   get_runtime_deck(id)    — load_deck + expand to a playable Deck.
#   load_ai_profile(id)     — AIProfile from res://ai_profiles/.
#   make_ai_for_deck(id)    — AI instance from the deck's recommended profile.
#   build_random(db)        — legacy: random deck from the implemented pool.
#
# Validation is two-tier:
#   validate_deck (structural, no db)  — hero present, >= TARGET_SIZE cards.
#     Runs inside load_deck; enough for menu listing.
#   authorize_deck (legality, needs db) — every card id resolves in the card
#     database, no heroes among the 60 (100.1), max 4 copies per name (100.4),
#     faction and class icons legal for the hero (100.2a). The scene calls it
#     at game launch so hand-edited custom decks fail with readable messages
#     instead of breaking mid-game.

const TARGET_SIZE := 60
# Side deck size (cards swapped into the main deck between games). A deck with
# NO side deck is perfectly legal — only an over-size one is an error — so this
# is a ceiling for the authorizer and a target for the editor's counter.
const SIDE_SIZE := 10
const MAX_COPIES_PER_NAME := 4   # rule 100.4 (Constructed)
const AI_PROFILES_ROOT := "res://ai_profiles"
const GENERIC_AI_PROFILE_ID := "ai_generic"

# WoW TCG two-letter class abbreviations (multi-class cards concatenate them
# in the cards.csv class column, e.g. Mooncloth Robe = "MaPrLo").
# The class-abbreviation table now lives on CardDef (the format is a property
# of the card data, and the rules engine needs it too for Lok'delar's play
# trigger). Aliased here so existing readers keep working.
const CLASS_ABBREVS := CardDef.CLASS_ABBREVS

static var _index: DeckLibraryIndex = null


# ── Library index ──────────────────────────────────────────────────────────────

static func get_available_decks(rescan := false) -> DeckLibraryIndex:
	if _index == null or rescan:
		_index = DeckLibrary.scan()
	return _index


# ── Loading + validation ───────────────────────────────────────────────────────

static func load_deck(deck_id: String) -> DeckDefinition:
	var path := _resolve_path(deck_id)
	if path.is_empty():
		push_error("DeckManager: unknown deck id '%s'" % deck_id)
		return null
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null or not (parsed is Dictionary):
		push_error("DeckManager: cannot parse %s" % path)
		return null
	var deck := DeckDefinition.from_dict(parsed)
	var errors := validate_deck(deck)
	if not errors.is_empty():
		push_error("DeckManager: invalid deck %s: %s" % [deck_id, errors])
		return null
	return deck


static func validate_deck(deck: DeckDefinition) -> Array[String]:
	var errors: Array[String] = []
	if deck.hero_card_def_id.is_empty():
		errors.append("Deck has no hero.")
	var total := deck.total_cards()
	if total < TARGET_SIZE:
		errors.append("Deck has %d cards, minimum is %d." % [total, TARGET_SIZE])
	var side := deck.side_total()
	if side > SIDE_SIZE:
		errors.append("Side deck has %d cards, maximum is %d." % [side, SIDE_SIZE])
	return errors


# ── Authorization (rule 100 legality against the card database) ────────────────

# Full legality check for a deck id. Returns [] when the deck is legal, else
# human-readable error strings (shown in the game-setup menu). db is the live
# CardDatabase — only implemented cards resolve, so an unknown OR
# not-yet-implemented card id is caught here before it can break a game.
static func authorize_deck(deck_id: String, db) -> Array[String]:
	var deck := load_deck(deck_id)
	if deck == null:
		return ["Deck '%s' failed to load (missing file, bad JSON, or structural errors — see log)." % deck_id]
	return authorize_deck_def(deck, db)


# Rule 100.4 counts copies by NAME across the whole deck file — main AND side
# deck, since any side card may be swapped into the main one. card_name -> total.
# The deck editor reads this to cap its Add / +1 buttons and to label the pool;
# authorize_deck_def below does the same sum inside its validation loop.
static func copies_by_name(deck: DeckDefinition, db) -> Dictionary:
	var counts: Dictionary = {}
	for entries in [deck.card_entries, deck.side_entries]:
		for entry in entries:
			var def: CardDef = db.get_def(entry.card_def_id)
			if def:
				counts[def.card_name] = int(counts.get(def.card_name, 0)) + entry.count
	return counts


static func authorize_deck_def(deck: DeckDefinition, db) -> Array[String]:
	var errors: Array[String] = validate_deck(deck)
	if not db:
		errors.append("No card database provided.")
		return errors

	# Hero must resolve and actually be a Hero.
	var hero_def: CardDef = null
	if not deck.hero_card_def_id.is_empty():
		hero_def = db.get_def(deck.hero_card_def_id)
		if hero_def == null:
			errors.append("Hero '%s' is unknown or not implemented." % deck.hero_card_def_id)
		elif hero_def.card_type != "Hero":
			errors.append("'%s' (%s) is not a Hero card." % [hero_def.card_name, deck.hero_card_def_id])
			hero_def = null

	var copies_by_name: Dictionary = {}   # card_name -> total count
	# 100.2c: Talent cards ("[Spec] Talent" on the type line, tags column) —
	# our heroes list no talent spec (206.1), so the deck simply may not mix
	# Talents of two different specs. Non-Talent cards are unrestricted no
	# matter their subtype. If heroes ever gain a talent_spec trait, the
	# hero-match branch of 100.2c goes here.
	var deck_talent_spec := ""       # first Talent spec seen
	var deck_talent_card := ""       # its card name (for the error message)
	# SIDE DECK CARDS ARE CHECKED THE SAME WAY, and count toward the same
	# per-name and Talent-spec accounting: any of them may be swapped into the
	# main deck between games, so one that could never legally be played there
	# is a deckbuilding error wherever it sits.
	for pair in [[deck.card_entries, ""], [deck.side_entries, "Side deck: "]]:
		var where: String = pair[1]
		for entry in pair[0]:
			if entry.count < 1:
				errors.append("%sCard '%s' has a non-positive count (%d)." % [where, entry.card_def_id, entry.count])
				continue
			var def: CardDef = db.get_def(entry.card_def_id)
			if def == null:
				errors.append("%sCard '%s' is unknown or not implemented." % [where, entry.card_def_id])
				continue
			# 100.1: decks can't include heroes.
			if def.card_type == "Hero":
				errors.append("%s'%s' is a Hero — heroes can't be deck cards (rule 100.1)." % [where, def.card_name])
				continue
			# Tokens (data/tokens.csv) resolve in the database because the engine
			# looks every card up by id, but they exist only once an effect creates
			# them — they are not deck cards.
			if def.is_token:
				errors.append("%s'%s' is a token — tokens can't be deck cards." % [where, def.card_name])
				continue
			copies_by_name[def.card_name] = copies_by_name.get(def.card_name, 0) + entry.count
			var spec := talent_spec(def)
			if spec != "":
				if deck_talent_spec == "":
					deck_talent_spec = spec
					deck_talent_card = def.card_name
				elif spec != deck_talent_spec:
					errors.append("%s'%s' is a %s Talent but the deck already has the %s Talent '%s' — Talents of different specs can't share a deck (rule 100.2c)."
						% [where, def.card_name, spec, deck_talent_spec, deck_talent_card])
			if hero_def:
				for e in hero_legality_errors(def, hero_def):
					errors.append(where + e)

	# 100.4: max 4 copies of any card with the same name.
	for card_name in copies_by_name:
		if copies_by_name[card_name] > MAX_COPIES_PER_NAME:
			errors.append("%d copies of '%s' — maximum is %d (rule 100.4)."
				% [copies_by_name[card_name], card_name, MAX_COPIES_PER_NAME])
	return errors


# The rules that depend on the HERO (100.2a faction and class icons, 100.2b
# "[Race] Hero Required") for one card. Shared by authorize_deck_def and the
# deck editor's "legal for this hero" pool filter so the two can't disagree.
static func hero_legality_errors(def: CardDef, hero_def: CardDef) -> Array[String]:
	var errors: Array[String] = []
	# 100.2b: "[Trait] Hero Required" — the deck's hero must have that
	# trait. Data-driven via a `requires_hero_race:RACE` effects segment
	# (War Stomp: "Tauren Hero Required"); the hero's race lives in its
	# tags column ("Tauren Shaman"), so a substring match covers
	# multi-word races (Night Elf) too.
	var req_race := required_hero_race(def)
	if req_race != "" and req_race not in hero_def.tags:
		errors.append("'%s' requires a %s hero — illegal for %s (%s) (rule 100.2b)."
			% [def.card_name, req_race, hero_def.card_name, hero_def.tags.strip_edges()])
	# 100.2a: faction icons must match the hero's ("" = neutral, always legal).
	if def.alignment != "" and def.alignment != hero_def.alignment:
		errors.append("'%s' is %s — illegal for a %s hero (rule 100.2a)."
			% [def.card_name, def.alignment, hero_def.alignment])
	# 100.2a: class icons must share a class with the hero. Abilities and
	# Equipment always carry their class as an ICON. For an ally it depends
	# on the faction: a faction ally's class column is its flavor subtype
	# (Boneshanks "Undead Warrior"), never a restriction, but a NEUTRAL ally
	# with a class — every Pet (Hootie "Hunter", Sarmoth "Warlock") — prints
	# that class as an icon and is legal only for that class's heroes.
	var class_is_icon: bool = def.card_type in ["Ability", "Equipment"] 		or (def.is_ally_card() and def.alignment == "")
	if class_is_icon:
		var classes := _parse_class_restriction(def.card_class)
		if classes.size() == 1 and classes[0] == "?":
			errors.append("'%s' has an unrecognized class restriction '%s'."
				% [def.card_name, def.card_class])
		elif not classes.is_empty() and hero_def.card_class not in classes:
			errors.append("'%s' is %s-restricted (%s) — illegal for a %s hero (rule 100.2a)."
				% [def.card_name, "/".join(classes), def.card_class, hero_def.card_class])
	return errors


# "[Spec] Talent" tag → the spec ("Marksmanship Talent" → "Marksmanship"),
# or "" for a non-Talent card. The tag lives in the cards.csv tags column
# (CardDef.tags), e.g. Aimed Shot "Marksmanship Talent", Spirit Bond
# "Beast Mastery Talent". Non-Talent subtypes ("Feral", "Feral Combo",
# "Frost"…) never match.
# `requires_hero_race:RACE` effects segment → the required race ("Tauren"),
# or "" when the card has no "[Race] Hero Required" restriction (100.2b).
static func required_hero_race(def: CardDef) -> String:
	if not def or def.effects == "":
		return ""
	for entry in def.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "requires_hero_race" and parts.size() > 1:
			return parts[1].strip_edges()
	return ""


static func talent_spec(def: CardDef) -> String:
	var t := def.tags.strip_edges()
	if t.ends_with(" Talent"):
		return t.trim_suffix(" Talent").strip_edges()
	return ""


# cards.csv class column → full class names: "" = no restriction (legal
# anywhere), a single full name ("Priest"), or concatenated two-letter
# abbreviations for multi-class cards ("MaPrLo"). Returns ["?"] when the
# value parses as neither — authorize_deck_def reports it as a data error.
static func _parse_class_restriction(raw: String) -> Array[String]:
	return CardDef.parse_class_restriction(raw)


# ── DeckDefinition → runtime Deck ──────────────────────────────────────────────

static func get_runtime_deck(deck_id: String) -> Deck:
	return get_runtime_deck_from_def(load_deck(deck_id))


# The runtime Deck for a DeckDefinition already in memory. This is the ONE place
# a definition becomes something the engine can play, and it reads `card_entries`
# alone — a side deck is never shuffled in (SideDeckSwap moves cards BETWEEN the
# two lists before the deck gets here, so what it hands over is an ordinary
# definition the engine can't tell from one written that way on disk).
static func get_runtime_deck_from_def(def: DeckDefinition) -> Deck:
	if def == null:
		return null
	return Deck.make(def.hero_card_def_id, def.expand_card_ids())


# ── AI profiles ────────────────────────────────────────────────────────────────

# Every ai_id found under res://ai_profiles/ (filename stem), sorted.
# Used to populate AI-selection dropdowns without hardcoding profile names.
static func list_ai_profile_ids() -> Array[String]:
	var ids: Array[String] = []
	var dir := DirAccess.open(AI_PROFILES_ROOT)
	if not dir:
		return ids
	dir.list_dir_begin()
	var fname := dir.get_next()
	while fname != "":
		if not dir.current_is_dir() and fname.ends_with(".json"):
			ids.append(fname.get_basename())
		fname = dir.get_next()
	dir.list_dir_end()
	ids.sort()
	return ids


static func load_ai_profile(ai_id: String) -> AIProfile:
	var path := "%s/%s.json" % [AI_PROFILES_ROOT, ai_id]
	if not FileAccess.file_exists(path):
		push_error("DeckManager: missing AI profile '%s'" % ai_id)
		return null
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null or not (parsed is Dictionary):
		push_error("DeckManager: cannot parse AI profile %s" % path)
		return null
	return AIProfile.from_dict(parsed)


# AI instance from the deck's recommended_ai_id, falling back to the generic
# profile when the deck omits one (e.g. future custom decks).
static func make_ai_for_deck(deck_id: String) -> Object:
	var ai_id := GENERIC_AI_PROFILE_ID
	var def := load_deck(deck_id)
	if def != null and not def.recommended_ai_id.is_empty():
		ai_id = def.recommended_ai_id
	var profile := load_ai_profile(ai_id)
	if profile == null and ai_id != GENERIC_AI_PROFILE_ID:
		profile = load_ai_profile(GENERIC_AI_PROFILE_ID)
	if profile == null:
		return null
	return profile.make_ai()


static func _resolve_path(deck_id: String) -> String:
	var index := get_available_decks()
	if index.battle_ready.has(deck_id):
		return DeckLibrary.path_for(deck_id, "battle_ready")
	if index.ideas.has(deck_id):
		return DeckLibrary.path_for(deck_id, "ideas")
	return ""


# ── Deck editing (renderer/deck_editor) ────────────────────────────────────────
#
# The editor works on a DeckDefinition in memory and only touches disk on
# save / delete / rename. Every function here that writes returns "" on
# success or a human-readable error string.
#
# Writes go to res://decks/<category>/, which works when running from the
# Godot editor (how the game is playtested) but NOT in an exported build,
# where res:// is read-only — DeckLibrary.DECKS_ROOT is the one path to switch
# to user:// if that ever matters.

const EDITOR_CATEGORIES: Array[String] = ["battle_ready", "ideas"]


# The category folder a deck id lives in ("battle_ready" / "ideas"), or "".
static func category_of(deck_id: String) -> String:
	var index := get_available_decks()
	if index.battle_ready.has(deck_id):
		return "battle_ready"
	if index.ideas.has(deck_id):
		return "ideas"
	return ""


# The deck-file ordering convention (docs/workflow/decks.md): Quests, then
# Equipment, then everything else; inside each block rarity Epic → Rare →
# Uncommon → Common → blank, then cheapest printed cost first (an X card
# sorts on its printed number: "1+X" → 1, "X" → 0). Stable — ties keep their
# current relative order. Ids the database doesn't know go last.
const SORT_RARITY_ORDER: Array[String] = ["Epic", "Rare", "Uncommon", "Common"]

static func sort_entries(deck: DeckDefinition, db) -> void:
	deck.card_entries = sorted_entries(deck.card_entries, db)
	deck.side_entries = sorted_entries(deck.side_entries, db)


# The same ordering applied to one entry list (the main deck's or the side
# deck's), returned as a new array.
static func sorted_entries(entries: Array[DeckCardEntry], db) -> Array[DeckCardEntry]:
	var keyed: Array = []
	for i in entries.size():
		var entry := entries[i]
		var def: CardDef = db.get_def(entry.card_def_id) if db else null
		var block := 3
		var rarity := SORT_RARITY_ORDER.size()
		var cost := 0
		if def:
			block = 0 if def.card_type == "Quest" else (1 if def.card_type == "Equipment" else 2)
			var r := SORT_RARITY_ORDER.find(def.rarity)
			rarity = r if r >= 0 else SORT_RARITY_ORDER.size()
			cost = def.cost_base if def.cost_x else max(def.cost, 0)
		keyed.append([block, rarity, cost, i, entry])
	keyed.sort_custom(func(a, b) -> bool:
		for k in 4:
			if a[k] != b[k]:
				return a[k] < b[k]
		return false)
	var sorted: Array[DeckCardEntry] = []
	for row in keyed:
		sorted.append(row[4])
	return sorted


# ── Side-deck variations (named presets) ──────────────────────────────────────

# The variations `deck` can no longer apply, as ["name: reason", …]. A variation
# stores its swaps rather than a finished deck (see DeckVariation), so this is a
# LOCAL check per swap — which is what lets an edit invalidate the one variation
# it actually broke and leave every other one alone.
static func invalid_variations(deck: DeckDefinition, db = null) -> Array[String]:
	var out: Array[String] = []
	for v in deck.variations:
		var reason := v.invalid_reason(deck, db)
		if reason != "":
			out.append("%s: %s" % [v.name, reason])
	return out


# Drop the obsolete ones, returning their names. Called when the deck editor
# SAVES, not on every edit — an edit passes through states where a variation is
# momentarily unsupported (a card removed before its replacement is added), and
# deleting the player's presets under them would be the wrong answer to that.
static func prune_invalid_variations(deck: DeckDefinition) -> Array[String]:
	var dropped: Array[String] = []
	var kept: Array[DeckVariation] = []
	for v in deck.variations:
		if v.is_valid_for(deck):
			kept.append(v)
		else:
			dropped.append(v.name)
	deck.variations = kept
	return dropped


# The variations that can be applied right now, in saved order.
static func valid_variations(deck: DeckDefinition) -> Array[DeckVariation]:
	var out: Array[DeckVariation] = []
	for v in deck.variations:
		if v.is_valid_for(deck):
			out.append(v)
	return out


static func deck_exists(deck_id: String) -> bool:
	return category_of(deck_id) != ""


# Load for EDITING: unlike load_deck there is no structural validation (a
# 12-card work in progress must open), and unknown / not-yet-implemented card
# ids are kept as-is so a save never silently drops them. Records the BOM and
# sets `source` from the folder the file is actually in.
static func load_deck_for_edit(deck_id: String) -> DeckDefinition:
	var path := _resolve_path(deck_id)
	if path.is_empty():
		return null
	var bytes := FileAccess.get_file_as_bytes(path)
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null or not (parsed is Dictionary):
		push_error("DeckManager: cannot parse %s" % path)
		return null
	var deck := DeckDefinition.from_dict(parsed)
	deck.deck_id = deck_id   # the filename stem is authoritative
	deck.source = category_of(deck_id)
	deck.file_has_bom = bytes.size() >= 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF
	return deck


static func new_deck(hero_id: String, display_name: String = "") -> DeckDefinition:
	var deck := DeckDefinition.new()
	deck.hero_card_def_id = hero_id
	deck.display_name = display_name
	deck.recommended_ai_id = GENERIC_AI_PROFILE_ID
	deck.source = "ideas"
	return deck


# Display name → filename-safe deck id ("Horde Mage Ta'zo" → "horde_mage_tazo").
static func slugify(display_name: String) -> String:
	var out := ""
	var last_us := true
	for ch in display_name.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			out += ch
			last_us = false
		elif ch == "'" or ch == "\"":
			continue
		elif not last_us:
			out += "_"
			last_us = true
	return out.trim_suffix("_")


# The JSON text exactly as a deck file stores it: the established key order,
# 2-space indent, trailing newline, and the `_card_name` / `_hero_name`
# comment fields regenerated from the database (so a swapped card can never
# leave a stale name behind). An id the database doesn't know keeps no name.
# Entry ORDER is left exactly as the editor has it — sorting is a separate job.
static func deck_to_json(deck: DeckDefinition, db) -> String:
	# Built key by key rather than as one literal: JSON.stringify preserves
	# insertion order, and "side_entries" belongs right after "card_entries"
	# while being omitted entirely when there is no side deck — so resaving one
	# of the shipped decks never adds a key (keeps diffs honest).
	var d := {}
	d["deck_id"] = deck.deck_id
	d["display_name"] = deck.display_name
	d["hero_card_def_id"] = deck.hero_card_def_id
	d["card_entries"] = _entries_json(deck.card_entries, db)
	if not deck.side_entries.is_empty():
		d["side_entries"] = _entries_json(deck.side_entries, db)
	if not deck.variations.is_empty():
		var vars_out := []
		for v in deck.variations:
			vars_out.append(v.to_dict())
		d["variations"] = vars_out
	d["recommended_ai_id"] = deck.recommended_ai_id
	if deck.strategy != "":
		d["strategy"] = deck.strategy
	d["source"] = deck.source
	d["metadata"] = deck.metadata
	var hero: CardDef = db.get_def(deck.hero_card_def_id) if db else null
	if hero:
		d["_hero_name"] = hero.card_name
	return JSON.stringify(d, "  ", false) + "\n"


static func _entries_json(entries: Array[DeckCardEntry], db) -> Array:
	var out := []
	for entry in entries:
		var e := {"card_def_id": entry.card_def_id, "count": entry.count}
		var def: CardDef = db.get_def(entry.card_def_id) if db else null
		if def:
			e["_card_name"] = def.card_name
		out.append(e)
	return out


# Write `deck` to res://decks/<category>/<deck.deck_id>.json. If the same id
# lived in the OTHER category, that file is removed — saving to a different
# folder is a move, never a duplicate id (deck ids must be unique).
static func save_deck(deck: DeckDefinition, category: String, db) -> String:
	if category not in EDITOR_CATEGORIES:
		return "Unknown category '%s'." % category
	if deck.deck_id.is_empty() or slugify(deck.deck_id) != deck.deck_id:
		return "Invalid deck id '%s'." % deck.deck_id
	var old_category := category_of(deck.deck_id)
	deck.source = category
	var path := DeckLibrary.path_for(deck.deck_id, category)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return "Cannot write %s (error %d)." % [path, FileAccess.get_open_error()]
	var bytes := deck_to_json(deck, db).to_utf8_buffer()
	if deck.file_has_bom:
		f.store_buffer(PackedByteArray([0xEF, 0xBB, 0xBF]))
	f.store_buffer(bytes)
	f.close()
	if old_category != "" and old_category != category:
		DirAccess.remove_absolute(DeckLibrary.path_for(deck.deck_id, old_category))
	get_available_decks(true)
	return ""


static func delete_deck(deck_id: String) -> String:
	var category := category_of(deck_id)
	if category == "":
		return "Deck '%s' doesn't exist." % deck_id
	var err := DirAccess.remove_absolute(DeckLibrary.path_for(deck_id, category))
	get_available_decks(true)
	return "" if err == OK else "Cannot delete '%s' (error %d)." % [deck_id, err]


# Rename an existing deck: new display name, and a new file/deck_id derived
# from it. The deck stays in its category; the old file is removed only once
# the new one has been written.
static func rename_deck(deck_id: String, new_display_name: String, db) -> String:
	var deck := load_deck_for_edit(deck_id)
	if deck == null:
		return "Deck '%s' doesn't exist." % deck_id
	var new_id := slugify(new_display_name)
	if new_id.is_empty():
		return "Name must contain letters or digits."
	if new_id != deck_id and deck_exists(new_id):
		return "A deck named '%s' already exists." % new_id
	var category := deck.source
	deck.display_name = new_display_name
	deck.deck_id = new_id
	var err := save_deck(deck, category, db)
	if err != "":
		return err
	if new_id != deck_id:
		DirAccess.remove_absolute(DeckLibrary.path_for(deck_id, category))
		get_available_decks(true)
	return ""


# ── Random deck ────────────────────────────────────────────────────────────────

static func build_random(db: CardDatabase) -> Deck:
	var heroes: Array  = []
	var allies: Array  = []

	for def in db.get_all_defs():
		var d := def as CardDef
		if d.card_type == "Hero":
			heroes.append(d.card_def_id)
		else:
			allies.append(d.card_def_id)

	if heroes.is_empty():
		push_error("DeckManager: no implemented heroes in database")
		return null

	heroes.shuffle()
	var hero_id: String = heroes[0]

	if allies.is_empty():
		push_error("DeckManager: no implemented non-hero cards in database")
		return null

	# Fill deck: cycle through available allies, adding up to 4 copies each
	# pass until TARGET_SIZE is reached. No legality check yet.
	var card_ids: Array[String] = []
	while card_ids.size() < TARGET_SIZE:
		var added := 0
		for ally_id in allies:
			if card_ids.size() >= TARGET_SIZE:
				break
			# Count existing copies in this pass cycle (max 4 per name across all passes)
			var def := db.get_def(ally_id) as CardDef
			var name_count := 0
			for id in card_ids:
				var d2 := db.get_def(id) as CardDef
				if d2 and d2.card_name == def.card_name:
					name_count += 1
			if name_count < 4:
				card_ids.append(ally_id)
				added += 1
		if added == 0:
			push_warning("DeckManager: pool exhausted at %d cards (need %d)" % [card_ids.size(), TARGET_SIZE])
			break

	return Deck.make(hero_id, card_ids)
