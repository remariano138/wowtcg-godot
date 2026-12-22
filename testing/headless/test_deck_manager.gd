extends Node

# Headless test for Phase 8 (Deck Manager / Deck Library / deck JSON files).
#
# HOW TO RUN:
#   In Godot editor: Scene > New Scene > add this script as the root node > Play Scene.
#   Results appear in the Output panel. All lines should say PASS.

var _pass := 0
var _fail := 0


func _ready() -> void:
	print("=== WoW TCG Engine — Phase 8 Deck Manager Tests ===\n")

	_test_load_all_decks()
	_test_validate_rejects_bad_decks()
	_test_authorize_all_shipped_decks()
	_test_authorize_rejects_illegal_decks()
	_test_runtime_deck_expansion()
	_test_roundtrip_serialization()
	_test_side_deck()
	_test_side_deck_swap()
	_test_side_deck_swapper_screen()
	_test_deck_variations()
	_test_editor_roundtrip_shipped_decks()
	_test_editor_save_rename_delete()
	_test_pet_class_icon()
	_test_sort_entries()
	_test_ai_profiles()
	_test_make_ai_for_deck()
	_test_tokens_csv_loads()
	_test_form_state_flags()
	_test_cold_snap_pool()
	_test_rain_of_fire_recipe()
	_test_polymorph_recipe()
	_test_cyclone_recipe()
	_test_corruption_recipe()
	_test_ritual_sacrifice_recipe()
	_test_avanthera_recipe()
	_test_unpreventable_holy_recipes()
	_test_resurrection_recipe()
	_test_mute_when_column()
	_test_gift_of_the_elven_magi_recipe()
	_test_the_shatterer_recipe()
	_test_muggers_belt_recipe()
	_test_magiskull_cuffs_recipe()
	_test_moonstrider_boots_recipe()
	_test_predatory_gloves_recipe()
	_test_flame_wrath_recipe()
	_test_graccus_recipe()
	_test_hammer_of_justice_recipe()
	_test_holy_light_recipe()
	_test_blessing_recipes()
	_test_healing_wave_recipe()
	_test_priest_heal_recipes()
	_test_combo_recipes()
	_test_shield_bash_recipe()
	_test_defensive_stance_and_execute_recipes()
	_test_mind_control_and_scream_recipes()
	_test_lobotomize_and_veil_recipes()
	_test_stealth_recipe()
	_test_master_of_deception_recipe()
	_test_clarity_of_thought_recipe()
	_test_hide_of_the_wild_recipe()
	_test_power_word_fortitude_recipe()
	_test_dismantle_recipe()
	_test_shadowmeld_recipe()
	_test_soul_link_count_power()
	_test_wisp_recipe()
	_test_lessons_in_lurking_recipe()
	_test_thorns_recipe()
	_test_eye_of_rend_and_scarlet_kris_recipes()
	_test_point_blank_recipe()
	_test_lokdelar_recipe()
	_test_wing_clip_recipe()
	_test_erytheis_recipe()
	_test_relics_of_wakening_recipe()
	_test_standards_and_practices_recipe()
	_test_ghost_wolf_recipe()
	_test_rockbiter_weapon_recipe()
	_test_totemic_call_recipe()
	_test_shaman_ally_recipes()
	_test_edgemasters_handguards_recipe()
	_test_warpwood_binding_recipe()
	_test_sky_hunter_swift_boots_recipe()
	_test_deathdealer_breastplate_recipe()
	_test_herods_shoulder_recipe()
	_test_goldenmoon_recipe()
	_test_refugees_quandary_recipe()
	_test_waylay_recipe()
	_test_poison_recipes()
	_test_expose_armor_recipe()
	_test_seva_and_heal_source_recipes()
	_test_nature_of_the_beast_recipe()
	_test_barman_shanker_recipe()
	_test_heartseeker_recipe()
	_test_forbidden_knowledge_recipe()
	_test_kayleitha_recipe()
	_test_curse_of_agony_recipe()
	_test_stronghold_gauntlets_recipe()
	_test_shiv_recipe()
	_test_timeslicer_recipe()
	_test_emerald_scale_greaves_recipe()

	print("\n=== %d passed, %d failed ===" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _check(cond: bool, label: String) -> void:
	if cond:
		_pass += 1
		print("PASS  %s" % label)
	else:
		_fail += 1
		print("FAIL  %s" % label)


func _test_load_all_decks() -> void:
	for deck_id in DeckManager.get_available_decks().all():
		var deck := DeckManager.load_deck(deck_id)
		_check(deck != null, "%s loads" % deck_id)
		if deck == null:
			continue
		_check(deck.deck_id == deck_id, "%s: deck_id matches filename" % deck_id)
		# Rule: a deck needs AT LEAST 60 cards (DeckManager.validate_deck) — some
		# demo decks run a couple over (Grennan/Gorebelly at 62).
		_check(deck.total_cards() >= 60, "%s: >=60 cards (got %d)" % [deck_id, deck.total_cards()])
		_check(not deck.hero_card_def_id.is_empty(), "%s: has hero" % deck_id)
		_check(deck.recommended_ai_id == "ai_generic", "%s: recommends ai_generic" % deck_id)


func _test_validate_rejects_bad_decks() -> void:
	var deck := DeckDefinition.new()
	deck.card_entries.append(DeckCardEntry.make("azeroth_281", 10))
	var errors := DeckManager.validate_deck(deck)
	_check(errors.size() == 2, "no hero + undersized -> 2 errors (got %d)" % errors.size())
	deck.hero_card_def_id = "azeroth_15"
	deck.card_entries.append(DeckCardEntry.make("azeroth_197", 50))
	_check(DeckManager.validate_deck(deck).is_empty(), "hero + 60 cards -> valid")
	_check(DeckManager.load_deck("no_such_deck") == null, "unknown deck id -> null")


# Every token an effect can mint must actually resolve in the real database.
# A malformed tokens.csv row fails the column-count check and is SKIPPED with a
# push_warning, so the token would silently not exist and the effect that creates
# it would no-op — this is the only place that catches that.
func _test_tokens_csv_loads() -> void:
	var db := _make_db()
	for token_id in ["token_mechanical_dragonling", "token_tooga",
			"token_mechanical_yeti", "token_dwarf_warrior"]:
		var def := db.get_def(token_id) as CardDef
		if def == null:
			_check(false, "%s resolves in the database" % token_id)
			continue
		_check(def.is_token, "%s is flagged as a token" % token_id)
		_check(def.card_type == "Ally", "%s is an Ally (got '%s')"
			% [token_id, def.card_type])
		_check(def.printed_atk == 1 and def.printed_health == 1,
			"%s is 1/1 (got %d/%d)" % [token_id, def.printed_atk, def.printed_health])
		# ART. A token has never been in a zone, so no CardNode exists for it
		# until it is MINTED mid-game — a wrong path or an un-imported image
		# therefore shows up as a blank card in play and nowhere else. Both
		# halves are needed: the path must point at a real file, AND Godot must
		# have imported it (load() returns null without a .import sibling, which
		# is the failure mode a plain FileAccess check misses).
		var art := def.image_path.replace("\\", "/")
		_check(art != "", "%s declares an image_path" % token_id)
		if art == "":
			continue
		_check(FileAccess.file_exists("res://" + art),
			"%s art exists on disk (%s)" % [token_id, art])
		_check(ResourceLoader.exists("res://" + art),
			"%s art is imported — load() would return a texture (%s)"
				% [token_id, art])
	# King Magni's token must carry its RACE where the aura can find it — the
	# token CSV puts "Dwarf Warrior" in the SUBTYPE column, not tags, so a
	# tags-only read would silently leave his own tokens without protector.
	var dwarf := db.get_def("token_dwarf_warrior") as CardDef
	_check(dwarf != null and ("Dwarf" in dwarf.card_subtype or "Dwarf" in dwarf.tags),
		"token_dwarf_warrior is findable as a Dwarf by friendly_race_keyword")


func _make_db() -> CardDatabase:
	var db := CardDatabase.new()
	db.load_all()
	return db


# Every shipped deck must pass full rule-100 authorization against the real
# card database — this is what catches a deck edit that references an
# unknown/unimplemented card, exceeds 4 copies, or breaks faction/class
# legality, without pinning any specific composition into the tests.
func _test_authorize_all_shipped_decks() -> void:
	var db := _make_db()
	for deck_id in DeckManager.get_available_decks().all():
		var errors := DeckManager.authorize_deck(deck_id, db)
		_check(errors.is_empty(), "%s authorized%s" % [deck_id,
			"" if errors.is_empty() else " — " + "; ".join(errors)])


func _test_authorize_rejects_illegal_decks() -> void:
	var db := _make_db()
	# Base: a copy of a known-legal shipped deck (Moonshadow — Alliance Druid),
	# mutated per case.
	var source := DeckManager.load_deck("alliance_druid_moonshadow")
	if source == null:
		_check(false, "authorize: source deck loads")
		return

	# Unknown / unimplemented card id.
	var deck := DeckDefinition.from_dict(source.to_dict())
	deck.card_entries.append(DeckCardEntry.make("no_such_card_999", 1))
	_check(DeckManager.authorize_deck_def(deck, db).size() == 1,
		"unknown card id -> 1 error")

	# A hero among the 60 (rule 100.1).
	deck = DeckDefinition.from_dict(source.to_dict())
	deck.card_entries.append(DeckCardEntry.make("azeroth_15", 1))   # Ta'zo (Hero)
	_check(DeckManager.authorize_deck_def(deck, db).size() == 1,
		"hero as a deck card -> 1 error")

	# More than 4 copies of one name (rule 100.4).
	deck = DeckDefinition.from_dict(source.to_dict())
	deck.card_entries.append(DeckCardEntry.make("azeroth_221", 5))  # + shipped 3x Tristan
	var copy_errors := DeckManager.authorize_deck_def(deck, db)
	_check(copy_errors.size() == 1 and "100.4" in copy_errors[0],
		"8 copies of one name -> 1 error citing 100.4")

	# Wrong faction (rule 100.2a): Horde ally in an Alliance deck.
	deck = DeckDefinition.from_dict(source.to_dict())
	deck.card_entries.append(DeckCardEntry.make("dark_portal_201", 1))  # Boneshanks (Horde)
	var faction_errors := DeckManager.authorize_deck_def(deck, db)
	_check(faction_errors.size() == 1 and "Horde" in faction_errors[0],
		"Horde ally in Alliance deck -> 1 faction error")

	# Wrong class (rule 100.2a): Warlock ability in a Druid deck. Class icons
	# only restrict Abilities/Equipment — an ALLY's class column is flavor
	# (Kavai "Warrior" is already legal in this Druid deck's shipped list).
	deck = DeckDefinition.from_dict(source.to_dict())
	deck.card_entries.append(DeckCardEntry.make("azeroth_134", 1))  # Steal Essence (Warlock)
	var class_errors := DeckManager.authorize_deck_def(deck, db)
	_check(class_errors.size() == 1 and "Warlock" in class_errors[0],
		"Warlock ability in Druid deck -> 1 class error")

	# Multi-class equipment (MaPrLo): illegal for Druid, legal for Warlock.
	deck = DeckDefinition.from_dict(source.to_dict())
	deck.card_entries.append(DeckCardEntry.make("azeroth_298", 1))  # Mooncloth Robe
	_check(DeckManager.authorize_deck_def(deck, db).size() == 1,
		"MaPrLo equipment in Druid deck -> 1 error")
	deck.hero_card_def_id = "azeroth_2"   # Dizdemona (Warlock) — Lo matches
	var robe_ok_errors := DeckManager.authorize_deck_def(deck, db)
	var robe_flagged := false
	for e in robe_ok_errors:
		if "Mooncloth" in e:
			robe_flagged = true
	_check(not robe_flagged, "MaPrLo equipment legal for a Warlock hero")

	# "[Race] Hero Required" (rule 100.2b): War Stomp needs a Tauren hero.
	# Ta'zo is a Troll Mage -> illegal; Grennan (Tauren Shaman) -> legal
	# (only the War Stomp error is asserted on the hero swap — Ta'zo's Mage
	# cards going class-illegal for a Shaman is expected noise).
	var horde := DeckManager.load_deck("horde_mage_tazo")
	if horde == null:
		_check(false, "authorize: horde source deck loads")
		return
	deck = DeckDefinition.from_dict(horde.to_dict())
	deck.card_entries.append(DeckCardEntry.make("dark_portal_137", 1))  # War Stomp
	var race_errors := DeckManager.authorize_deck_def(deck, db)
	_check(race_errors.size() == 1 and "100.2b" in race_errors[0],
		"War Stomp with a Troll hero -> 1 error citing 100.2b")
	deck.hero_card_def_id = "azeroth_10"   # Grennan Stormspeaker (Tauren Shaman)
	var stomp_flagged := false
	for e in DeckManager.authorize_deck_def(deck, db):
		if "War Stomp" in e:
			stomp_flagged = true
	_check(not stomp_flagged, "War Stomp legal for a Tauren hero")


# Every card whose printed text says "your hero is in <X> form" must carry the
# matching form_state:<X> flag. This was always load-bearing (a card gating on
# the form by name — Thangal: "Use only while he's in bear form" — silently
# doesn't see a card that forgot it, and Bash and Claw both shipped without
# it); since the grants moved into GameState.FORM_GRANTS the flag is now the
# ENTIRE recipe, so a typo costs the card its protector and its break clause
# too. Pinned against the REAL database rather than trusting hand-edited
# recipes — and the derived properties are pinned with it, since nothing in
# the CSV mentions them any more.
func _test_form_state_flags() -> void:
	var db := _make_db()
	var expected := {
		"azeroth_17":      "bear",   # Bash
		"azeroth_18":      "bear",   # Bear Form
		"azeroth_25":      "bear",   # Maul
		"dark_portal_19":  "cat",    # Cat Form
		"dark_portal_20":  "cat",    # Claw
	}
	for def_id in expected:
		var def := db.get_def(def_id) as CardDef
		if def == null:
			_check(false, "%s resolves in the database" % def_id)
			continue
		var got := StackResolver.form_state_of(def)
		_check(got == expected[def_id], "%s (%s) declares form_state:%s (got '%s')"
			% [def_id, def.card_name, expected[def_id], got])
		# The printed text and the flag must agree — a card claiming one form in
		# its text and another in its recipe would pass the check above.
		_check(("in %s form" % expected[def_id]) in def.power_text.to_lower(),
			"%s power_text says \"in %s form\"" % [def.card_name, expected[def_id]])
		# The grants are no longer segments on the card, so assert what the form
		# NAME resolves to — the reminder text printed on every one of these cards
		# ("Has protector…" / "+1 ATK while attacking…") is the spec being met.
		_check(StackResolver.form_break_tag(def) == "Feral",
			"%s breaks on a non-Feral ability (derived from the form)" % def.card_name)
		var grants: Dictionary = GameState.form_grants(expected[def_id])
		if expected[def_id] == "bear":
			_check("protector" in grants.get("keywords", []),
				"%s: bear form grants protector" % def.card_name)
		else:
			_check(int(grants.get("atk_while_attacking", 0)) == 1,
				"%s: cat form grants +1 ATK while attacking" % def.card_name)
		# ...and that the card does NOT also spell them out by hand. A leftover
		# copy would double the cat ATK bonus and quietly outlive the table.
		for stale in ["hero_has_protector", "form_break:", "hero_atk_while_attacking:"]:
			_check(not (stale in def.effects),
				"%s does not restate `%s` (it comes from the form)" % [def.card_name, stale])


# Cold Snap's pool is defined by a TAG substring against the real cards.csv, so
# the recipe is only as good as the tags column: a Frost ability whose tags cell
# is blank or misspelled silently drops out of the pool with nothing to fail on.
# Pin the whole set here, and the X/self-exile riders with it.
func _test_cold_snap_pool() -> void:
	var db := _make_db()
	var cold := db.get_def("azeroth_50") as CardDef
	_check(cold != null, "azeroth_50 (Cold Snap) resolves in the database")
	if cold == null:
		return
	_check(cold.card_type == "Ability" and cold.is_instant,
		"Cold Snap is an Instant Ability")
	_check(cold.cost_x and cold.cost_base == 2, "Cold Snap costs 2+X")
	var req := StackResolver.get_graveyard_search_requirement(cold)
	_check(req.get("dest", "") == "hand", "Cold Snap fetches to hand")
	_check(req.get("max_count_x", false), "Cold Snap's count is the announced X")
	_check(String(req.get("tag_filter", "")) == "Frost", "Cold Snap filters on the Frost tag")
	_check(req.get("distinct_names", false), "Cold Snap requires different names")
	_check(StackResolver.ability_rfg_self_on_resolve(cold), "Cold Snap exiles itself")
	# Every implemented Frost ability must be reachable by it. Cold Snap itself
	# never can be — it exiles itself rather than reaching a graveyard.
	for def_id in ["azeroth_56"]:                      # Frostbolt
		var d := db.get_def(def_id) as CardDef
		_check(d != null and d.card_type == "Ability" and "Frost" in d.tags,
			"%s is a Frost ability card (tags: '%s')"
				% [def_id, d.tags if d else "<missing>"])


# Resurrection (azeroth_86) is PURE CSV, and it is Ancestral Spirit's recipe
# MINUS the trailing damage mode — copy that card's segment wholesale and the
# ally silently comes back at 1 health instead of full, with nothing to fail on.
# So pin the absence of the 7th field as hard as the rest.

# Graccus (azeroth_4) — the flip is the whole card, and a typo in the recipe key
# or in the count would leave a hero whose power silently does nothing (or
# shields the wrong amount) with nothing to fail on. Pinned against the REAL
# database, including the cost, since the power's own cost is also the AI's
# value floor for spending the game's only flip on an ally.

# Hammer of Justice (azeroth_68) is PURE CSV — the whole card is
# `exhaust_target:hero_or_ally|gouge_cant_ready|draw:1`, so a typo in any one of
# the three segments would silently leave a 2-cost do-nothing with nothing to
# fail on. The type matters as much as the effects: at sorcery speed the card
# could never be flashed in on a combat proposal, which is the point of it.
func _test_hammer_of_justice_recipe() -> void:
	var db := _make_db()
	var hoj := db.get_def("azeroth_68") as CardDef
	_check(hoj != null, "azeroth_68 (Hammer of Justice) resolves in the database")
	if hoj == null:
		return
	_check(hoj.card_type == "Ability" and hoj.is_instant,
		"Hammer of Justice is an INSTANT Ability")
	_check(hoj.cost == 2, "Hammer of Justice costs 2")
	_check(not hoj.tags.ends_with(" Talent"),
		"...tagged plain Protection, NOT a Talent — no 100.2c spec restriction")
	var exhaust_kind := ""
	var lock := false
	var draw := 0
	for seg in hoj.effects.split("|"):
		var parts: PackedStringArray = seg.strip_edges().split(":")
		match parts[0].strip_edges():
			"exhaust_target":
				exhaust_kind = parts[1].strip_edges() if parts.size() > 1 else ""
			"gouge_cant_ready":
				lock = true
			"draw":
				draw = int(parts[1]) if parts.size() > 1 else 0
	_check(exhaust_kind == "hero_or_ally", "...exhausts a target hero OR ally")
	_check(lock, "...and locks its controller's next ready step")
	_check(draw == 1, "...and draws a card")



# Holy Light (azeroth_69) is PURE CSV — `heal_target:5|draw:1` — so a typo in
# either segment leaves a 3-cost do-nothing with nothing to fail on. The type is
# pinned too, in the opposite direction from Hammer of Justice: this one really
# IS a plain (sorcery-speed) Ability, and quietly "fixing" it to Instant would
# turn a main-phase repair into a combat trick the card is not.
# The Blessings are pure CSV on the data side — every key would fail silently.
func _test_blessing_recipes() -> void:
	var db := _make_db()
	var expect := {
		"azeroth_62": ["attach:hero_or_ally", "attached_atk_while_attacking:1"],
		"azeroth_63": ["attach:friendly_hero_or_ally",
			"attached_prevent_all_damage_both_ways", "end_of_turn_destroy_self"],
		"azeroth_64": ["attach:hero_or_ally",
			"activated_power:0:draw:1:::attached_grants_only"],
	}
	for id in expect:
		var d := db.get_def(id) as CardDef
		_check(d != null, id + " (Blessing) resolves in the database")
		if d == null:
			continue
		_check(d.is_instant, id + " is an Instant Ability")
		var segs := d.effects.split("|")
		_check("ongoing" in segs, id + " is ongoing")
		for seg in expect[id]:
			_check(seg in segs, id + " carries " + seg)


func _test_holy_light_recipe() -> void:
	var db := _make_db()
	var hl := db.get_def("azeroth_69") as CardDef
	_check(hl != null, "azeroth_69 (Holy Light) resolves in the database")
	if hl == null:
		return
	_check(hl.card_type == "Ability" and not hl.is_instant,
		"Holy Light is a plain (sorcery-speed) Ability")
	_check(hl.cost == 3, "Holy Light costs 3")
	_check(not hl.tags.ends_with(" Talent"),
		"...tagged plain Holy, NOT a Talent — no 100.2c spec restriction")
	_check(StackResolver._heal_target_amount(hl) == 5,
		"...heals 5 from a target hero or ally")
	var draw := 0
	for seg in hl.effects.split("|"):
		var parts: PackedStringArray = seg.strip_edges().split(":")
		if parts[0].strip_edges() == "draw":
			draw = int(parts[1]) if parts.size() > 1 else 0
	_check(draw == 1, "...and draws a card")


# Healing Wave is PURE CSV — Healing Touch's heal at 8 instead of 10 — so a typo
# in the segment would leave a silent 3-cost do-nothing with nothing to fail on.
# The sorcery speed is pinned in the same direction as Holy Light's: quietly
# "fixing" it to Instant would turn a main-phase repair into a combat trick the
# card is not.

# Barman Shanker (azeroth_315) — a 1H Dagger whose only text is the errata'd
# "+2 ATK while your hero is attacking an exhausted hero or ally", so the entire
# card is the one effects key: a typo leaves a vanilla 2 ATK dagger and nothing
# to fail on. The STRIKE COST is pinned beside it because it is the other number
# a weapon row gets wrong silently (the type-line "Melee (1)" is slot
# uniqueness, NOT the bottom-right strike circle).
# Timeslicer is PURE CSV — wielding:dual_wield is read live off the hero row,
# so a typo in it leaves a silent vanilla 1-ATK dagger with nothing to fail on.
func _test_timeslicer_recipe() -> void:
	var db := _make_db()
	var ts := db.get_def("outland_225") as CardDef
	_check(ts != null, "outland_225 (Timeslicer) resolves in the database")
	if ts == null:
		return
	_check(ts.card_type == "Equipment", "Timeslicer is Equipment")
	_check(ts.cost == 3 and ts.printed_atk == 1, "...costs 3, 1 printed ATK")
	_check(ts.dmg_type == "Melee" and ts.card_subtype == "Dagger",
		"...a Melee Dagger")
	var segs := ts.effects.split("|")
	_check("equipment:melee_weapon:0" in segs, "...melee_weapon slot, DEF 0")
	_check("strike_cost:0" in segs, "...strike cost 0 — free to swing")
	_check("wielding:dual_wield" in segs,
		"...carries wielding:dual_wield (the whole card)")
	_check(not ts.effects.contains("two_handed"),
		"...and is NOT two_handed — it must cost one hand to be its own second weapon")


func _test_barman_shanker_recipe() -> void:
	var db := _make_db()
	var bs := db.get_def("azeroth_315") as CardDef
	_check(bs != null, "azeroth_315 (Barman Shanker) resolves in the database")
	if bs == null:
		return
	_check(bs.card_type == "Equipment", "Barman Shanker is Equipment")
	_check(bs.cost == 2 and bs.printed_atk == 2, "...costs 2, 2 printed ATK")
	_check(bs.dmg_type == "Melee" and bs.card_subtype == "Dagger",
		"...a Melee Dagger")
	var segs := bs.effects.split("|")
	_check("equipment:melee_weapon:0" in segs, "...melee_weapon slot, DEF 0")
	_check("strike_cost:2" in segs, "...strike cost 2")
	_check("weapon_atk_vs_exhausted_defender:2" in segs,
		"...carries weapon_atk_vs_exhausted_defender:2 (the whole card)")

# Heartseeker (azeroth_326) — the whole card is one effects key; a typo leaves a
# vanilla 1-ATK dagger with nothing to fail on.
func _test_heartseeker_recipe() -> void:
	var db := _make_db()
	var hs := db.get_def("azeroth_326") as CardDef
	_check(hs != null, "azeroth_326 (Heartseeker) resolves in the database")
	if hs == null:
		return
	_check(hs.card_type == "Equipment", "Heartseeker is Equipment")
	_check(hs.cost == 2 and hs.printed_atk == 1, "...costs 2, 1 printed ATK")
	_check(hs.dmg_type == "Melee" and hs.card_subtype == "Dagger", "...a Melee Dagger")
	var segs := hs.effects.split("|")
	_check("equipment:melee_weapon:0" in segs, "...melee_weapon slot, DEF 0")
	_check("strike_cost:1" in segs, "...strike cost 1")
	_check("weapon_atk_vs_dmg_dealt_defender:2" in segs,
		"...carries weapon_atk_vs_dmg_dealt_defender:2 (the whole card)")

func _test_healing_wave_recipe() -> void:
	var db := _make_db()
	var hw := db.get_def("azeroth_112") as CardDef
	_check(hw != null, "azeroth_112 (Healing Wave) resolves in the database")
	if hw == null:
		return
	_check(hw.card_type == "Ability" and not hw.is_instant,
		"Healing Wave is a plain (sorcery-speed) Ability")
	_check(hw.cost == 3, "Healing Wave costs 3")
	_check(not hw.tags.ends_with(" Talent"),
		"...tagged plain Restoration, NOT a Talent — no 100.2c spec restriction")
	_check(StackResolver._heal_target_amount(hw) == 8,
		"...heals 8 from a target hero or ally")


# The Priest heal cycle — Flash Heal (azeroth_78), Heal (azeroth_79) and Prayer
# of Healing (azeroth_84). The first two are PURE CSV on Healing Touch's
# `heal_target` key, so a typo would leave a silent do-nothing with nothing to
# fail on. What matters most here is the SPEED cell: Flash Heal's printed type
# line is "Instant Ability", and its CSV cell originally said plain `Ability` —
# quietly "fixing" it back would cost the card its entire point (a 1-cost save
# flashed into a combat window). Prayer of Healing's `heal_party` is pinned as a
# TOP-LEVEL segment, the axis that separates it from Lady Courtney Noel's
# activated power and Stylean Silversteel's enter-play trigger, which carry the
# same word further along their own segment.
# The Combo cycle — Sinister Strike (azeroth_102), Premeditation (azeroth_101)
# and Eviscerate (azeroth_97), pinned against the REAL database.
#
# "Combo" is not a column of its own: it is a SUBSTRING of the type-line tags
# ("Combat Combo", "Assassination Combo", "Feral Combo"), matched the way
# `gy_tag` / `form_break` / `ability_cost_mod_by_tag` already match. That makes
# every part of this silent when mistyped — a Combo card whose tags cell loses
# the word simply stops being findable, and a Finishing Move that gained it
# would start feeding its own cost — so the pool itself is asserted here rather
# than only the two readers.
#
# The SPEED cells matter twice over. Sinister Strike and Eviscerate both print
# "Instant Ability" and both had plain `Ability` in the CSV; quietly "fixing"
# them back would cost Sinister Strike its combat trick and Eviscerate its
# whole reason to be held.
# Stealth (azeroth_103) — two of its three segments are PURE CSV reuse
# (Shadowmeld's `hero_keyword` aura, Bear Form's `on_destroyed:pay_return_hand`),
# so a typo in either is completely silent: the card would land in the hero row
# and quietly grant nothing, or never come back. The break key is pinned for the
# same reason — without it the stealth would simply never end, which is the whole
# price of the card.

# ── Lobotomize (azeroth_100) / Veil of Night (azeroth_104) ────────────────────
# Both cards are mostly CSV on the data side, so a typo in either recipe is
# COMPLETELY SILENT — Lobotomize would quietly destroy nothing (an unknown
# destroy_target kind has no pool) or quietly skip its ramp, and Veil of Night
# would land as a 3-cost do-nothing. Veil's CSV type cell also said plain
# `Ability`; instant speed is most of what that card is (it counters a link
# aimed at your hero in the response window), so the type is pinned too.

# ── Mind Control (azeroth_81) / Psychic Scream (azeroth_85) ──────────────────
# Both are largely CSV on the data side, so a typo is COMPLETELY SILENT: Mind
# Control would land as an attachment that grants nothing and never breaks (or
# whose X becomes a free choice, which is a different and much better card), and
# Psychic Scream would resolve into nothing. Psychic Scream's CSV type cell also
# said plain `Ability`; instant speed is what makes it a mid-combat blowout
# rather than a main-phase sweep, so the type is pinned too.

# -- Defensive Stance (azeroth_139) / Execute (azeroth_141) -------------------
# Defensive Stance is entirely CSV on the data side, and its two reduction keys
# are one character away from Berserker Stance's two BONUS keys -- which are a
# different rule (replacement, not prevention) and would silently turn the card
# into its own opposite. Execute's CSV type cell also said plain `Ability`;
# instant speed is what lets it finish a damaged attacker mid-combat.

# -- Shield Bash (azeroth_147) ------------------------------------------------
# Almost entirely CSV on the data side, so a typo is silent: a missing
# alt_cost_exhaust_shield leaves a plain 3-cost ping, and a missing
# interrupt rider leaves the same. Its CSV type cell also said plain `Ability`;
# instant speed is the card, since the interrupt half only does anything in
# response to something the opponent has just played. The damage being UNTYPED
# is deliberate and is pinned too (408.3a -- the "melee if unspecified" default
# is combat-conclusion only), because adding a type would silently hand the
# packet to World in Flames / Shadowform / Aspect of the Hawk.
func _test_shield_bash_recipe() -> void:
	var db := _make_db()
	var sb := db.get_def("azeroth_147") as CardDef
	_check(sb != null, "azeroth_147 (Shield Bash) resolves in the database")
	if sb == null:
		return
	_check(sb.card_type == "Ability" and sb.is_instant,
		"Shield Bash is an INSTANT Ability -- the interrupt half needs a response window")
	_check(sb.cost == 3, "...costs 3")
	_check(StackResolver.has_shield_alt_cost(sb),
		"...may be paid by exhausting a Shield instead")
	_check(StackResolver._has_effect_flag(sb, "interrupt_controller_ability_if_hero"),
		"...and carries the conditional interrupt rider")
	var amount := 0
	var typed := "x"
	for seg in sb.effects.split("|"):
		var parts := seg.strip_edges().split(":")
		if parts[0].strip_edges() == "deal_damage_to_target":
			amount = int(parts[1]) if parts.size() > 1 else 0
			typed = parts[2].strip_edges() if parts.size() > 2 else ""
	_check(amount == 1, "...dealing 1 damage")
	_check(typed == "", "...UNTYPED (408.3a) -- a type would feed World in Flames")

	# The Shields the alternative cost can actually reach, pinned against the
	# real database: both shipped ones are Equipment with card_subtype Shield.
	# A typo in that column would silently empty the pool.
	var shields: Array[String] = []
	for cid in ["azeroth_285", "dark_portal_254"]:
		var sd := db.get_def(cid) as CardDef
		if sd != null and sd.card_type == "Equipment" \
				and sd.card_subtype.strip_edges().to_lower() == "shield":
			shields.append(cid)
	_check(shields.size() == 2,
		"Draconian Deflector and The Immovable Object are both subtype Shield")

func _test_defensive_stance_and_execute_recipes() -> void:
	var db := _make_db()

	var ds := db.get_def("azeroth_139") as CardDef
	_check(ds != null, "azeroth_139 (Defensive Stance) resolves in the database")
	if ds != null:
		_check(ds.card_type == "Ability" and not ds.is_instant,
			"Defensive Stance is a plain (sorcery-speed) Ability")
		_check(ds.cost == 3, "...costs 3")
		_check(StackResolver.is_ongoing_def(ds), "...ongoing -- it stays in play")
		var ds_slot := StackResolver.slot_tag_spec(ds)
		_check(str(ds_slot.get("tag", "")) == "stance",
			"...occupying the Stance (1) slot, so it clashes with Berserker Stance")
		var ds_kw := ""
		for seg in ds.effects.split("|"):
			var parts := seg.strip_edges().split(":")
			if parts[0].strip_edges() == "hero_keyword" and parts.size() > 1:
				ds_kw = parts[1].strip_edges()
		_check(ds_kw == "protector", "...granting the hero PROTECTOR")
		_check(StackResolver._has_effect_flag_prefix(ds, "hero_damage_dealt_reduction"),
			"...preventing 1 of what your hero deals")
		_check(StackResolver._has_effect_flag_prefix(ds, "hero_damage_received_reduction"),
			"...and 1 of what it is dealt")
		# The trap: Berserker Stance's keys are REPLACEMENT effects applied
		# before prevention. Carrying those instead would make unpreventable
		# damage shrink and would blind none of the damage watchers.
		_check(not StackResolver._has_effect_flag_prefix(ds, "hero_damage_dealt_bonus"),
			"...NOT Berserker Stance's dealt-side replacement bonus")
		_check(not StackResolver._has_effect_flag_prefix(ds, "hero_damage_received_bonus"),
			"...NOT its received-side one either")

	var ex := db.get_def("azeroth_141") as CardDef
	_check(ex != null, "azeroth_141 (Execute) resolves in the database")
	if ex != null:
		_check(ex.card_type == "Ability" and ex.is_instant,
			"Execute is an INSTANT Ability -- it finishes a damaged attacker mid-combat")
		_check(ex.cost == 1, "...costs 1")
		_check(StackResolver.destroy_target_kind(ex) == "damaged_ally",
			"...destroying a target ally WITH DAMAGE ON IT")
		# Not the exhausted narrowing beside it: a damaged READY ally is legal.
		_check(not StackResolver._destroy_requires_exhausted(ex),
			"...and does not additionally require the target to be exhausted")

func _test_mind_control_and_scream_recipes() -> void:
	var db := _make_db()

	var mc := db.get_def("azeroth_81") as CardDef
	_check(mc != null, "azeroth_81 (Mind Control) resolves in the database")
	if mc != null:
		_check(mc.card_type == "Ability" and not mc.is_instant,
			"Mind Control is a plain (sorcery-speed) Ability")
		_check(mc.cost_x and mc.cost_base == 2,
			"...costs 2+X — cost_base 2 with an X component")
		_check(StackResolver.is_ongoing_def(mc), "...ongoing — it stays in play")
		_check(StackResolver.is_attachment_def(mc), "...and is an attachment")
		var mc_kind := ""
		var mc_parts := StackResolver.attach_parts(mc)
		if mc_parts.size() > 1:
			mc_kind = mc_parts[1]
		_check(mc_kind == "ally", "...attaching to an ALLY, never a hero")
		_check(StackResolver.attach_cost_matches_target(mc),
			"...whose X must equal the target's printed cost (not a free choice)")
		_check(StackResolver._has_effect_flag(mc, "attached_control_host"),
			"...it takes control of its own host")
		_check(StackResolver._has_effect_flag(mc, "on_play_any_destroy_self"),
			"...and breaks when its controller plays a card")
		# The trigger must be registered with NO card-type gate: an ally play and
		# an equipment play have to fire it, not just an ability.
		_check(StackResolver.PLAY_TRIGGERS.has("on_play_any_destroy_self"),
			"...the play trigger is registered")
		var mc_spec: Dictionary = StackResolver.PLAY_TRIGGERS.get(
			"on_play_any_destroy_self", {})
		_check(str(mc_spec.get("card_type", "")) == "",
			"...with NO card-type gate — 'a card', not 'an ability'")

	var ps := db.get_def("azeroth_85") as CardDef
	_check(ps != null, "azeroth_85 (Psychic Scream) resolves in the database")
	if ps != null:
		_check(ps.card_type == "Ability" and ps.is_instant,
			"Psychic Scream is an INSTANT Ability — flashed into a combat window")
		_check(ps.cost == 6, "...costs 6")
		_check(StackResolver.scream_bounce_count(ps) == 3,
			"...bouncing THREE allies per opponent")
		# Non-targeted, so the highlight probe can never dark it — the mute token
		# is what stops it holding every opposing priority window open.
		_check(ps.mute_when.contains("no_opposing_ally"),
			"...and is auto-muted with no opposing ally in play")

func _test_lobotomize_and_veil_recipes() -> void:
	var db := _make_db()

	var lobo := db.get_def("azeroth_100") as CardDef
	_check(lobo != null, "azeroth_100 (Lobotomize) resolves in the database")
	if lobo != null:
		_check(lobo.card_type == "Ability" and not lobo.is_instant,
			"Lobotomize is a plain (sorcery-speed) Ability")
		_check(lobo.cost == 5, "...costs 5")
		_check(StackResolver.destroy_target_kind(lobo) == "resource",
			"...destroy_target kind is RESOURCE — the engine's first resource target")
		_check(StackResolver._has_effect_flag(lobo, "stealth_ramp_resource"),
			"...and carries the stealth ramp as its OWN top-level segment")
		# Not a rider on the destroy: the printed card has no "if you do", so the
		# two clauses resolve independently.
		_check(not StackResolver._has_effect_flag_prefix(lobo, "rfg_instead"),
			"...it destroys rather than exiling")

	var veil := db.get_def("azeroth_104") as CardDef
	_check(veil != null, "azeroth_104 (Veil of Night) resolves in the database")
	if veil != null:
		_check(veil.card_type == "Ability" and veil.is_instant,
			"Veil of Night is an INSTANT Ability — flashed in to counter a link")
		_check(veil.cost == 3, "...costs 3")
		_check(StackResolver.is_ongoing_def(veil), "...ongoing — it stays in play")
		_check(StackResolver._has_effect_flag(veil, "untargetable_by_opponents_this_turn"),
			"...locks opponents out of targeting your hero this turn")
		var veil_kw := ""
		for seg in veil.effects.split("|"):
			var parts := seg.strip_edges().split(":")
			if parts[0].strip_edges() == "hero_keyword" and parts.size() > 1:
				veil_kw = parts[1].strip_edges()
		_check(veil_kw == "stealth",
			"...and grants STEALTH — the argument a typo would silently blank")
		_check(StackResolver._has_effect_flag(veil, "destroy_self_on_hero_damage"),
			"...breaking when your hero deals damage")
		# Unlike Stealth (azeroth_103) it has NO pay-2 return clause: once it
		# breaks it is gone.
		_check(not StackResolver._has_effect_flag_prefix(veil, "on_destroyed"),
			"...with no pay-to-return clause, unlike Stealth")
		# It is a scoped targeting lock, NOT the absolute Untargetable keyword —
		# granting that would blank the caster's own heals on their own hero.
		_check(not veil.effects.contains("hero_keyword:untargetable"),
			"...and never grants the absolute Untargetable keyword")

func _test_stealth_recipe() -> void:
	var db := _make_db()
	var sn := db.get_def("azeroth_103") as CardDef
	_check(sn != null, "azeroth_103 (Stealth) resolves in the database")
	if sn == null:
		return
	_check(sn.card_type == "Ability" and not sn.is_instant,
		"Stealth is a plain (sorcery-speed) Ability")
	_check(sn.cost == 1, "...costs 1")
	_check(StackResolver.is_ongoing_def(sn), "...ongoing — it stays in play")
	_check(StackResolver._has_effect_flag_prefix(sn, "hero_keyword"),
		"...grants the hero a keyword")
	var granted := ""
	for seg in sn.effects.split("|"):
		var parts := seg.strip_edges().split(":")
		if parts[0].strip_edges() == "hero_keyword" and parts.size() > 1:
			granted = parts[1].strip_edges()
	_check(granted == "stealth",
		"...specifically STEALTH — the argument a typo would silently blank")
	_check(StackResolver._has_effect_flag(sn, "destroy_self_on_hero_damage"),
		"...and breaks when your hero deals damage")
	var return_cost := -1
	for seg2 in sn.effects.split("|"):
		var p2 := seg2.strip_edges().split(":")
		if p2.size() >= 3 and p2[0].strip_edges() == "on_destroyed" 				and p2[1].strip_edges() == "pay_return_hand":
			return_cost = int(p2[2])
	_check(return_cost == 2,
		"...with Bear Form's pay-2-to-return-on-destroy clause")
	# It occupies no 414.3b slot: unlike a Form the type line prints no "(N)",
	# so any number of Stealths may be in play at once.
	_check(StackResolver.slot_tag_spec(sn).is_empty(),
		"...and carries NO slot tag, so it is not Form-limited")
	_check(not sn.tags.ends_with(" Talent"),
		"...tagged plain Subtlety, NOT a Talent — no 100.2c spec restriction")


# Master of Deception is PURE CSV — no engine code backs it — so a typo in the
# recipe is completely silent: the card would land, grant nothing, and there
# would be nothing to fail on. Pin it against the REAL database.
func _test_master_of_deception_recipe() -> void:
	var db := _make_db()
	var md := db.get_def("dark_portal_83") as CardDef
	_check(md != null, "dark_portal_83 (Master of Deception) resolves in the database")
	if md == null:
		return
	_check(md.card_type == "Ability" and not md.is_instant,
		"Master of Deception is a plain (sorcery-speed) Ability")
	_check(md.cost == 2, "...costs 2")
	_check(StackResolver.is_ongoing_def(md), "...ongoing — it stays in play")
	var granted := ""
	for seg in md.effects.split("|"):
		var parts := seg.strip_edges().split(":")
		if parts[0].strip_edges() == "hero_keyword" and parts.size() > 1:
			granted = parts[1].strip_edges()
	_check(granted == "stealth",
		"...grants the hero STEALTH — the argument a typo would silently blank")
	# THE CARD. Stealth (azeroth_103) breaks when your hero deals damage; this
	# one has no such clause, which is the whole difference between them and the
	# reason it costs 2 rather than 1.
	_check(not StackResolver._has_effect_flag(md, "destroy_self_on_hero_damage"),
		"...and has NO break clause, unlike Stealth — the grant is permanent")
	_check(not StackResolver._has_effect_flag_prefix(md, "on_destroyed"),
		"...nor a pay-to-return clause")
	# No "(N)" on the type line, so 414.3b does not apply — any number may be out.
	_check(StackResolver.slot_tag_spec(md).is_empty(),
		"...and carries NO slot tag, so it is not Form-limited")
	_check(md.tags.ends_with(" Talent"),
		"...tagged a Subtlety TALENT — the 100.2c spec restriction is real here")


func _test_combo_recipes() -> void:
	var db := _make_db()
	var ss := db.get_def("azeroth_102") as CardDef
	var pm := db.get_def("azeroth_101") as CardDef
	var ev := db.get_def("azeroth_97")  as CardDef
	_check(ss != null and pm != null and ev != null,
		"azeroth_102 / 101 / 97 (Sinister Strike, Premeditation, Eviscerate) resolve")
	if ss == null or pm == null or ev == null:
		return

	# Sinister Strike — Slam's recipe at instant speed, and a Combo card itself.
	_check(ss.card_type == "Ability" and ss.is_instant,
		"Sinister Strike is an INSTANT Ability")
	_check(ss.cost == 2, "...costs 2")
	_check("Combo" in ss.tags, "...and carries the Combo tag")
	_check(StackResolver.weapon_atk_damage_amount(GameState.new(), ss, "p1", db) == 1,
		"...1 plus the best Melee weapon's ATK (1 on an empty board)")

	# Premeditation — a DECK search filtered by that tag.
	_check(pm.card_type == "Ability" and not pm.is_instant,
		"Premeditation is a plain (sorcery-speed) Ability")
	var pm_req := StackResolver.get_graveyard_search_requirement(pm)
	_check(String(pm_req.get("source", "")) == "deck", "...searches the DECK")
	_check(int(pm_req.get("min_count", -1)) == 0
			and int(pm_req.get("max_count", -1)) == 2,
		"...up to two cards, and zero is legal (413.3)")
	_check(String(pm_req.get("tag_filter", "")) == "Combo",
		"...filtered on the Combo tag — silent if mistyped")
	_check(pm.tags.ends_with(" Talent"),
		"...Subtlety Talent, so 100.2c's spec restriction applies")

	# Eviscerate — the additional cost, and the payoff riding on it.
	_check(ev.card_type == "Ability" and ev.is_instant,
		"Eviscerate is an INSTANT Ability")
	var ev_spec := StackResolver.play_cost_rfg_graveyard_spec(ev)
	_check(String(ev_spec.get("tag", "")) == "Combo",
		"...its additional cost exiles Combo cards")
	_check(int(ev_spec.get("max", 0)) == 5, "...up to five of them")
	_check(StackResolver.damage_per_cost_removed(ev) == 1,
		"...and X is 2 plus one per card removed")
	_check(not ev.tags.ends_with(" Talent"),
		"...a Finishing Move, not a Talent — no 100.2c spec restriction")
	_check(not ("Combo" in ev.tags),
		"...and a Finishing Move is NOT itself a Combo card")

	# Backstab — Sinister Strike's weapon-derived damage narrowed on TWO axes,
	# both by riders that would fail silently if mistyped: a wrong
	# `weapon_subtype` would read the amount off a weapon pool nothing matches
	# (leaving a flat 3), and a missing `target_must_be_exhausted` would turn a
	# conditional finisher into an unconditional burn.
	var bs := db.get_def("azeroth_91") as CardDef
	_check(bs != null, "azeroth_91 (Backstab) resolves in the database")
	if bs != null:
		_check(bs.card_type == "Ability" and bs.is_instant,
			"Backstab is an INSTANT Ability")
		_check(bs.cost == 3, "...costs 3")
		_check("Combo" in bs.tags, "...and is itself a Combo card")
		_check(StackResolver.weapon_subtype_filter(bs) == "Dagger",
			"...reads its ATK off DAGGERS, not any Melee weapon")
		_check(StackResolver.target_must_be_exhausted(bs),
			"...and only an EXHAUSTED hero or ally is a legal target")
		# The subtype is matched against the equipment's printed `card_subtype`,
		# so the pool has to actually exist under that spelling.
		var daggers := 0
		for w0 in db.get_all_defs():
			var w := w0 as CardDef
			if w and StackResolver.is_weapon_card_def(w) and w.card_subtype == "Dagger":
				daggers += 1
		_check(daggers >= 1,
			"...and at least one implemented weapon is printed subtype Dagger")

	# The pool both readers see. Every implemented card whose tags carry "Combo"
	# is one, and nothing else is.
	var combo_names: Array[String] = []
	for d0 in db.get_all_defs():
		var d := d0 as CardDef
		if d and "Combo" in d.tags:
			combo_names.append(d.card_name)
	_check("Sinister Strike" in combo_names and "Gouge" in combo_names
			and "Backstab" in combo_names,
		"...the implemented Combo pool holds Sinister Strike, Gouge and Backstab")
	_check(not ("Eviscerate" in combo_names),
		"...and not Eviscerate")


func _test_priest_heal_recipes() -> void:
	var db := _make_db()
	var fh := db.get_def("azeroth_78") as CardDef
	var hl := db.get_def("azeroth_79") as CardDef
	var pr := db.get_def("azeroth_84") as CardDef
	_check(fh != null and hl != null and pr != null,
		"azeroth_78/79/84 (Flash Heal, Heal, Prayer of Healing) resolve in the database")
	if fh == null or hl == null or pr == null:
		return
	_check(fh.card_type == "Ability" and fh.is_instant,
		"Flash Heal is an INSTANT Ability — the whole point of the card")
	_check(fh.cost == 1 and StackResolver._heal_target_amount(fh) == 4,
		"...1 resource, heals 4 from a target hero or ally")
	_check(hl.card_type == "Ability" and not hl.is_instant,
		"Heal is a plain (sorcery-speed) Ability")
	_check(hl.cost == 2 and StackResolver._heal_target_amount(hl) == 7,
		"...2 resources, heals 7 from a target hero or ally")
	_check(pr.card_type == "Ability" and not pr.is_instant,
		"Prayer of Healing is a plain (sorcery-speed) Ability")
	_check(pr.cost == 3 and StackResolver._top_level_heal_party_amount(pr) == 3,
		"...3 resources, heals 3 from each hero and ally in your party")
	_check(StackResolver._heal_target_amount(pr) == 0,
		"...and it announces NO target — heal_party is not heal_target")
	for d in [fh, hl, pr]:
		_check(not d.tags.ends_with(" Talent"),
			"%s is tagged plain Holy, NOT a Talent — no 100.2c spec restriction" % d.card_name)


# Clarity of Thought is PURE CSV apart from its one gate, and every part of the
# recipe fails SILENTLY if mistyped: drop `ongoing` and the card resolves to the
# graveyard doing nothing; drop `require_hero_undamaged` and it becomes an
# unconditional card-a-turn engine. The ABSENCE of a `sacrifice_self` extra cost
# is pinned too — that is the whole difference from Mana Agate, which shares the
# ongoing-ability-with-a-draw-power shape but spends itself.
func _test_clarity_of_thought_recipe() -> void:
	var db := _make_db()
	var cl := db.get_def("dark_portal_68") as CardDef
	_check(cl != null, "dark_portal_68 (Clarity of Thought) resolves in the database")
	if cl == null:
		return
	_check(cl.card_type == "Ability" and cl.cost == 4, "Clarity of Thought is a 4-cost Ability")
	_check(StackResolver.is_ongoing_def(cl), "...ongoing — it stays in play")
	_check(StackResolver.requires_hero_undamaged(cl),
		"...gated on the hero having no damage on it")
	var ap := StackResolver._ally_activated_power(cl)
	_check(ap.get("effect", "") == "draw" and int(ap.get("amount", 0)) == 1,
		"...its activated power draws exactly 1")
	_check(int(ap.get("resource_cost", -1)) == 0, "...for no resource cost")
	_check(not StackResolver.power_has_extra_cost(ap.get("extra_cost", ""), "sacrifice_self"),
		"...and does NOT spend itself (the difference from Mana Agate)")
	_check(not StackResolver.power_has_extra_cost(ap.get("extra_cost", ""), "no_activate"),
		"...keeping the [Activate] tap symbol, so it is once per ready")


# Hide of the Wild is PURE CSV, and the segment fails silently if mistyped —
# the armor is DEF 0, so a broken recipe leaves a 2-cost card that does literally
# nothing, with nothing to fail on. The Back slot is pinned as well: it shares
# that slot with Chromatic Cloak, so a deck cannot run both, which is a real
# deckbuilding constraint rather than a detail.
func _test_hide_of_the_wild_recipe() -> void:
	var db := _make_db()
	var hide := db.get_def("azeroth_294") as CardDef
	_check(hide != null, "azeroth_294 (Hide of the Wild) resolves in the database")
	if hide == null:
		return
	_check(hide.card_type == "Equipment" and hide.cost == 2,
		"Hide of the Wild is a 2-cost Equipment")
	_check(hide.effects.contains("hero_heal_bonus:1"),
		"...carrying hero_heal_bonus:1 — the whole card")
	var spec := StackResolver._equipment_info(hide)
	_check(spec.get("slot", "") == "back",
		"...in the Back slot (shared with Chromatic Cloak — one or the other)")
	_check(int(spec.get("def", -1)) == 0,
		"...at DEF 0: it blocks nothing, the aura is all of it")


# Power Word: Fortitude is PURE CSV, and every part of it fails silently: a
# mistyped `attached_buff` leaves an attachment that lands and grants nothing,
# and a wrong attach kind would quietly bar the HERO — which is the host the card
# is really for. The ATK half is pinned at 0 too: this is health only.
func _test_power_word_fortitude_recipe() -> void:
	var db := _make_db()
	var pw := db.get_def("azeroth_83") as CardDef
	_check(pw != null, "azeroth_83 (Power Word: Fortitude) resolves in the database")
	if pw == null:
		return
	_check(pw.card_type == "Ability" and pw.cost == 3,
		"Power Word: Fortitude is a 3-cost Ability")
	_check(StackResolver.is_ongoing_def(pw), "...ongoing — the grant lasts while attached")
	_check(pw.effects.contains("attach:hero_or_ally"),
		"...attaches to a hero OR an ally, either party's")
	_check(pw.effects.contains("attached_buff:0:5"),
		"...granting +5 health and no ATK")


# Dismantle is PURE CSV — Shattering Blow's printed effect at half the cost with
# a class restriction instead — so a typo in the segment would leave a silent
# 2-cost do-nothing with nothing to fail on. The pool breadth is pinned too: the
# kind is `equipment` (rule 304 — armor, weapons and Items alike), NOT the
# narrowed `armor` of Sunder Armor, and the sorcery speed is what separates it
# from that card in a deck.
func _test_dismantle_recipe() -> void:
	var db := _make_db()
	var dis := db.get_def("azeroth_96") as CardDef
	_check(dis != null, "azeroth_96 (Dismantle) resolves in the database")
	if dis == null:
		return
	_check(dis.card_type == "Ability" and not dis.is_instant,
		"Dismantle is a plain (sorcery-speed) Ability")
	_check(dis.cost == 2, "Dismantle costs 2")
	_check(not dis.tags.ends_with(" Talent"),
		"...tagged plain Combat, NOT a Talent — no 100.2c spec restriction")
	_check(StackResolver.destroy_target_kind(dis) == "equipment",
		"...destroys target EQUIPMENT (304: armor, weapons and Items), not just armor")
	# Same printed effect as Shattering Blow — if one recipe drifts, say so.
	var blow := db.get_def("azeroth_168") as CardDef
	_check(blow != null and StackResolver.destroy_target_kind(blow) == "equipment",
		"...sharing Shattering Blow's pool exactly")


func _test_shadowmeld_recipe() -> void:
	# Shadowmeld is almost entirely CSV — the aura half is pure data, since
	# _hero_keyword_aura scans every segment. So a typo in either keyword is
	# COMPLETELY silent: the card just quietly grants one thing, or nothing.
	# Pin all four segments against the REAL database.
	var db := _make_db()
	var meld := db.get_def("dark_portal_131") as CardDef
	_check(meld != null, "dark_portal_131 (Shadowmeld) resolves in the database")
	if meld == null:
		return
	_check(meld.card_type == "Ability" and not meld.is_instant,
		"Shadowmeld is a plain (sorcery-speed) Ability")
	_check(meld.cost == 3, "Shadowmeld costs 3")
	var segs := Array(meld.effects.split("|"))
	_check("ongoing" in segs, "...ongoing — it stays in play in the hero row")
	_check("hero_keyword:elusive" in segs, "...granting the hero elusive")
	_check("hero_keyword:untargetable" in segs,
		"...AND untargetable — the first card to carry two hero_keyword segments")
	_check("turn_start_destroy_self" in segs,
		"...and destroying itself at the start of your turn")
	_check("requires_hero_race:Night Elf" in segs,
		"...Night Elf Hero Required (100.2b, deck legality only)")


func _test_mute_when_column() -> void:
	var db := _make_db()
	# The whole point of the column is that a typo does NOTHING observable — the
	# card simply keeps holding priority windows open — so the values are pinned
	# against the REAL database rather than a MockDB.
	var EXPECTED := {
		"dark_portal_178": "end_phase+own_turn",                 # Lynda Steele
		"azeroth_361": "opponent_turn_pre_end_unless_discard",   # Zapped Giants
		"azeroth_355": "opponent_turn_pre_end_unless_discard",   # Kibler's Exotic Pets
		"azeroth_348": "opponent_turn_pre_end_unless_discard",   # Big Game Hunter
		"dark_portal_289": "opponent_turn_pre_end_unless_discard", # Crown of the Earth
		"azeroth_360":     "opponent_turn_pre_end_unless_discard", # Your Fortune Awaits You
		"azeroth_353":     "opponent_turn_pre_end_unless_discard", # Into the Maw of Madness
		"azeroth_354":     "opponent_turn_pre_end_unless_discard", # It's a Secret to Everybody
		"azeroth_352":     "opponent_turn_pre_end_unless_discard", # In Dreams
		"outland_235":     "opponent_turn_pre_end_unless_discard", # Gahz'ridian
		"azeroth_351":     "opponent_turn_pre_end_unless_discard", # A Donation of Wool
		"azeroth_347":     "opponent_turn_pre_end_unless_discard", # Battle of Darrowshire
		"azeroth_356":     "opponent_turn_pre_end_unless_discard", # The Love Potion
		"outland_237":     "opponent_turn_pre_end_unless_discard", # Kodo Roundup
		"dark_portal_303": "opponent_turn_pre_end_unless_discard", # Lazy Peons
		"dark_portal_302": "opponent_turn_pre_end_unless_discard", # Hidden Enemies
		"dark_portal_305": "opponent_turn_pre_end_unless_discard", # Poison Water
		"azeroth_107":     "opponent_turn_pre_end_unless_discard", # Earthbind Totem
		"azeroth_44":  "outside_combat",                         # Ravenous Bite
		"azeroth_6":   "empty_hand",                             # Moonshadow
		"azeroth_344": "opponent_turn",                          # For the Horde!
		"azeroth_45":  "opponent_turn",                          # Rayder
		"azeroth_214": "opponent_turn",                          # Ryn Dreamstrider
		# Expose Armor: X target armor, X being the additional cost paid. Either
		# half missing caps X at 0, and the card is then legal but does nothing.
		"azeroth_98":  "no_armor_in_play+no_rfg_cost_cards",
		"azeroth_85":  "no_opposing_ally",
	}
	for id: String in EXPECTED:
		var d := db.get_def(id) as CardDef
		_check(d != null, "%s resolves in the database" % id)
		if d == null:
			continue
		_check(d.mute_when == EXPECTED[id],
			"%s (%s) carries mute_when=%s" % [id, d.card_name, EXPECTED[id]])
	# Every token used anywhere in the database must be one the router knows —
	# an unknown token is silently inert, which is the failure mode this catches.
	# Deliberately NOT muted, and each for a reason a later tidy-up would undo
	# silently: Torek's Assault's gate ("your hero was damaged by an ally this
	# turn") and The Perfect Stout's "can't attack" mode BOTH only do work on
	# the opponent's turn, so muting them hides the one window each works in;
	# A New Plague and Thwarting Kolkar carry require_turn_player and are
	# already illegal off-turn. Defias / Counterattack! are a judgement call:
	# their ally-count gates flicker DURING the opponent's turn, so an
	# auto-pass could carry the player past the moment the gate was true.
	for id: String in ["azeroth_345", "dark_portal_293", "dark_portal_304",
			"dark_portal_309", "azeroth_340", "azeroth_343"]:
		var ud := db.get_def(id) as CardDef
		if ud != null:
			_check(ud.mute_when == "",
				"%s (%s) is deliberately NOT muted" % [id, ud.card_name])
	var KNOWN := ["end_phase", "own_turn", "opponent_turn",
		"opponent_turn_pre_end_unless_discard", "empty_hand", "outside_combat",
		"hero_not_defending", "no_combat_proposal",
		"hero_not_defending_vs_ally",
		"no_armor_in_play", "no_rfg_cost_cards", "no_opposing_ally"]
	# The regularized three: dropping require_turn_player is the whole point of
	# the swap, so a re-added flag must fail here rather than silently restoring
	# the deviation (the mute would still work, and nobody would notice).
	for id: String in ["azeroth_344", "azeroth_45", "azeroth_214"]:
		var rd := db.get_def(id) as CardDef
		if rd != null:
			_check(not StackResolver.requires_turn_player(rd),
				"%s (%s) is LEGAL off-turn as printed — no require_turn_player" % [id, rd.card_name])
	for d: CardDef in db.get_all_defs():
		if d.mute_when == "":
			continue
		for tok in d.mute_when.split("+", false):
			_check(KNOWN.has(tok.strip_edges()),
				"%s: mute_when token '%s' is a known condition" % [d.card_name, tok.strip_edges()])


# Ghost Wolf (azeroth_110). Pure CSV on the data side: one activated-power
# segment carries the effect, the hero-exhaust cost AND the missing [Activate]
# tap symbol, and the mute token is what keeps it from nagging at every window.
# Each of those fails SILENTLY if mistyped — a wrong effect key leaves a 2-cost
# ongoing that does nothing, a missing no_activate silently makes it once-per-
# ready off a card that never exhausts otherwise. So pin it against the REAL
# database.
# Rockbiter Weapon (azeroth_115). PURE CSV — all four segments are existing
# recipes, so there is no card-specific code to fail. Each fails SILENTLY if
# mistyped: a wrong attach kind leaves it unplayable on weapons, a missing
# attached_buff leaves a 2-cost do-nothing, and a typo'd hero_keyword grants
# nothing at all. The card is also an Instant Ability (it goes down in the
# opponent's attack window, before the protect point), which the CSV type cell
# alone decides. So pin the lot against the REAL database.
func _test_rockbiter_weapon_recipe() -> void:
	var db := _make_db()
	var rb := db.get_def("azeroth_115") as CardDef
	_check(rb != null, "azeroth_115 (Rockbiter Weapon) resolves in the database")
	if rb == null:
		return
	_check(rb.cost == 2 and rb.card_type == "Ability" and rb.is_instant,
		"Rockbiter Weapon is a 2-cost INSTANT Ability")
	var segs := Array(rb.effects.split("|"))
	_check(segs.has("ongoing"), "…ongoing, so it stays in play once attached")
	_check(segs.has("attach:melee_weapon"),
		"…attaches to one of your Melee weapons (Windfury Weapon's kind)")
	_check(segs.has("attached_buff:2:0"),
		"…granting the attached weapon +2 ATK and no health")
	_check(segs.has("hero_keyword:protector"),
		"…and your hero protector, read live out of the attached zone")


# Totemic Call (azeroth_117). The four modes ARE the card, and each one is a
# separate CSV segment whose element gates it — a typo in an element silently
# makes that mode unreachable (no totem will ever match it), and a typo in an
# inner effect makes it resolve into nothing. Instant speed matters too: it is
# flashed in to ready a weapon mid-combat or burn an attacker. Pin the lot
# against the REAL database.
func _test_totemic_call_recipe() -> void:
	var db := _make_db()
	var tc := db.get_def("azeroth_117") as CardDef
	_check(tc != null, "azeroth_117 (Totemic Call) resolves in the database")
	if tc == null:
		return
	_check(tc.cost == 4 and tc.card_type == "Ability" and tc.is_instant,
		"Totemic Call is a 4-cost INSTANT Ability")
	var modes := StackResolver.totem_modes(tc)
	_check(modes.size() == 4, "…with four modes")
	if modes.size() != 4:
		return
	var expected := [
		["air",   "ready_hero_and_melee_weapon"],
		["earth", "party_allies_atk_this_turn:1"],
		["fire",  "deal_damage_to_target:2:fire"],
		["water", "draw:2"],
	]
	for i in expected.size():
		_check(String(modes[i].get("element", "")) == expected[i][0]
			and String(modes[i].get("effect", "")) == expected[i][1],
			"…mode %d is %s -> %s" % [i, expected[i][0], expected[i][1]])
	# Only the fire mode announces a target (the card's errata).
	var targeted := 0
	for m in modes:
		if StackResolver.mode_target_kind(String(m.get("effect", ""))) != "":
			targeted += 1
	_check(targeted == 1, "…and exactly ONE mode (fire) announces a target")


# Rak Skyfury / Warchief Thrall / Masten Everspirit. All three are PURE CSV —
# one effects key each, no card-specific code — so a typo is completely silent:
# a vanilla 1/1, a vanilla 7/8 and a vanilla 4/2 with nothing to fail on.
# Thrall's alignment argument and Unique tag are the easiest to get wrong, and
# both change what the card does, so pin them against the REAL database.
func _test_shaman_ally_recipes() -> void:
	var db := _make_db()

	var rak := db.get_def("azeroth_257") as CardDef
	_check(rak != null, "azeroth_257 (Rak Skyfury) resolves in the database")
	if rak != null:
		_check(rak.cost == 1 and rak.printed_atk == 1 and rak.printed_health == 1,
			"Rak Skyfury is a 1-cost 1/1")
		_check(Array(rak.effects.split("|")).has("on_enter:ready_hero_and_weapon"),
			"…readying your hero and one of your weapons on enter (ANY weapon)")

	var thrall := db.get_def("azeroth_267") as CardDef
	_check(thrall != null, "azeroth_267 (Warchief Thrall) resolves in the database")
	if thrall != null:
		_check(thrall.cost == 9 and thrall.printed_atk == 7 and thrall.printed_health == 8,
			"Warchief Thrall is a 9-cost 7/8")
		_check(Array(thrall.effects.split("|")).has("other_party_allies_buff:Horde:3:3"),
			"…buffing OTHER Horde allies +3/+3 (alignment filter included)")
		_check("unique" in thrall.keywords,
			"…and he is Unique (414.3a)")

	var masten := db.get_def("azeroth_250") as CardDef
	_check(masten != null, "azeroth_250 (Masten Everspirit) resolves in the database")
	if masten != null:
		_check(masten.cost == 5 and masten.printed_atk == 4 and masten.printed_health == 2,
			"Masten Everspirit is a 5-cost 4/2")
		_check(Array(masten.effects.split("|")).has("on_destroyed:return_self_to_hand"),
			"…returning himself from the graveyard to hand when destroyed")


func _test_standards_and_practices_recipe() -> void:
	var db := _make_db()
	var sp := db.get_def("outland_229") as CardDef
	_check(sp != null, "outland_229 (Standards and Practices) resolves in the database")
	if sp == null:
		return
	_check(sp.cost == 2 and sp.card_type == "Quest",
		"Standards and Practices is a 2-cost Quest")
	var segs := Array(sp.effects.split("|"))
	# Pinned: a mistyped gate or reward key is silently skipped.
	_check("require_opponent_more_allies" in segs,
		"Standards and Practices carries the bigger-opposing-party gate")
	_check("draw:1" in segs, "Standards and Practices draws exactly one card")


func _test_relics_of_wakening_recipe() -> void:
	var db := _make_db()
	var rw := db.get_def("dark_portal_296") as CardDef
	_check(rw != null, "dark_portal_296 (The Relics of Wakening) resolves in the database")
	if rw == null:
		return
	_check(rw.cost == 3 and rw.card_type == "Quest",
		"The Relics of Wakening is a 3-cost Quest")
	var segs := Array(rw.effects.split("|"))
	# Pinned because the reward key is otherwise SILENT if mistyped: an unknown
	# segment is simply skipped by _apply_quest_reward, leaving a quest that
	# completes and readies nothing, with nothing to fail on.
	_check("ready_unattacked_allies" in segs,
		"The Relics of Wakening carries ready_unattacked_allies")
	# "During your turn" is the 701.1 turn gate — without it the quest would be
	# completable in the opponent's turn, when the reward is nearly dead.
	_check("require_turn_player" in segs,
		"The Relics of Wakening is restricted to its controller's turn")
	_check("requires_hero_race:Night Elf" in segs,
		"The Relics of Wakening carries the Night Elf deckbuilding restriction")
	# The reward is non-targeted and choiceless, so it must NOT be the
	# choice-opening ready reward next to it.
	_check(not ("ready_party_character" in segs),
		"The Relics of Wakening does not open Dragonkin Menace's ready CHOICE")


func _test_ghost_wolf_recipe() -> void:
	var db := _make_db()
	var gw := db.get_def("azeroth_110") as CardDef
	_check(gw != null, "azeroth_110 (Ghost Wolf) resolves in the database")
	if gw == null:
		return
	_check(gw.cost == 2 and gw.card_type == "Ability",
		"Ghost Wolf is a 2-cost Ability")
	_check(StackResolver.is_ongoing_def(gw), "…ongoing, so it lives in the hero row")
	var ap := StackResolver._ally_activated_power(gw)
	_check(ap.get("effect", "") == "remove_attacking_allies",
		"…its power removes all attacking allies from combat")
	_check(StackResolver.power_resource_cost(ap, 0) == 0, "…for no resources")
	_check(ap.get("targets", "") == "",
		"…non-targeted, so 706 Untargetable is irrelevant")
	var xc: String = ap.get("extra_cost", "")
	_check(StackResolver.power_has_extra_cost(xc, "exhaust_hero"),
		"…paid by exhausting your hero")
	_check(StackResolver.power_has_extra_cost(xc, "no_activate"),
		"…with NO [Activate] tap symbol: the source itself never exhausts")
	_check(gw.mute_when == "hero_not_defending_vs_ally",
		"…muted unless our hero is defending against an attacking ALLY")


func _test_gift_of_the_elven_magi_recipe() -> void:
	var db := _make_db()
	var gift := db.get_def("azeroth_322") as CardDef
	_check(gift != null, "azeroth_322 (Gift of the Elven Magi) resolves in the database")
	if gift == null:
		return
	var segs := Array(gift.effects.split("|"))
	_check(gift.card_type == "Equipment", "Gift of the Elven Magi is Equipment (304)")
	_check(gift.cost == 1, "…costing 1")
	_check(gift.printed_atk == 1, "…with 1 printed ATK")
	_check(segs.has("strike_cost:4"), "…and a strike cost of 4, so it IS a weapon (303)")
	# 1 ATK / strike 4 is the worst weapon in the pool: the AI must never strike
	# with it, which is the whole job of the power_weapon flag.
	_check(segs.has("power_weapon"),
		"…flagged power_weapon so the AI uses the power and never the strike")
	# The power is the card, and every field below fails SILENTLY if mistyped —
	# which is why it is pinned against the real CSV rather than against a MockDB.
	var ap := StackResolver._ally_activated_power(gift)
	_check(not ap.is_empty(), "…and it carries an activated power")
	if ap.is_empty():
		return
	_check(ap.get("effect", "") == "look_top_card_to_hand",
		"…whose effect is look_top_card_to_hand")
	_check(int(ap.get("resource_cost", -1)) == 2, "…costing (2)")
	_check(StackResolver.power_has_extra_cost(ap.get("extra_cost", ""), "exhaust_hero"),
		"…plus the 'Exhaust your hero' extra cost")
	# Whether the power costs a hero exhaust and whether its printed cost carries
	# the [Activate] tap symbol are INDEPENDENT axes; this card prints both, so
	# no_activate must be absent or the weapon would stop exhausting itself.
	_check(not StackResolver.power_has_extra_cost(ap.get("extra_cost", ""), "no_activate"),
		"…and KEEPS its [Activate] tap symbol, so it is once per ready")
	_check(ap.get("targets", "") == "",
		"…announcing no target — which card is looked at is a resolution read (709.2b)")


func _test_the_shatterer_recipe() -> void:
	var db := _make_db()
	var sh := db.get_def("azeroth_334") as CardDef
	_check(sh != null, "azeroth_334 (The Shatterer) resolves in the database")
	if sh == null:
		return
	var segs := Array(sh.effects.split("|"))
	_check(sh.card_type == "Equipment", "The Shatterer is Equipment (304)")
	_check(sh.cost == 4, "…costing 4")
	_check(sh.printed_atk == 3, "…with 3 printed ATK")
	_check(segs.has("strike_cost:2"), "…and a strike cost of 2, so it IS a weapon (303)")
	# The break trigger is the whole card and is pure CSV — a typo here is
	# SILENT, leaving a vanilla 3 ATK mace with nothing to fail on. Pinned
	# against the real database for exactly that reason.
	_check(segs.has("weapon_combat_dmg_break_weapon:2"),
		"…carrying the weapon-break trigger, priced at the printed (2)")
	# It names ITSELF ("with The Shatterer"), so it must NOT be flagged
	# power_weapon: unlike Rod of the Ogre Magi the strike is the point.
	_check(not segs.has("power_weapon"),
		"…and is NOT a power weapon — striking with it is how the trigger fires")
	_check(not segs.has("two_handed"),
		"…nor Two-Handed, so it costs one hand (406)")


func _test_muggers_belt_recipe() -> void:
	var db := _make_db()
	var mb := db.get_def("dark_portal_256") as CardDef
	_check(mb != null, "dark_portal_256 (Mugger's Belt) resolves in the database")
	if mb == null:
		return
	var segs := Array(mb.effects.split("|"))
	_check(mb.card_type == "Equipment", "Mugger's Belt is Equipment (304)")
	_check(mb.cost == 6, "…costing 6")
	# Waist is a new slot string; capacity defaults to 1, which is what the type
	# line prints. DEF 1 makes it a real shielder at the prevention point.
	_check(segs.has("equipment:waist:1"),
		"…in the Waist slot with DEF 1")
	# The trigger is the whole card and is pure CSV on the data side — a typo in
	# the key or in either count is SILENT, leaving a vanilla DEF 1 belt with
	# nothing to fail on.
	_check(segs.has("hero_combat_dmg_hero_discard_draw:1:1"),
		"…carrying the discard-and-draw trigger, one card each way as printed")
	# It names NO weapon (contrast Brain Hacker / The Shatterer), so it must not
	# carry a weapon segment — it is armor, and fires off a bare hero swing too.
	_check(not segs.has("two_handed"), "…and is armor, not a weapon: no two_handed")
	var has_strike := false
	for seg in segs:
		if String(seg).begins_with("strike_cost:"):
			has_strike = true
	_check(not has_strike, "…no strike_cost either")
	_check(mb.has_class("Rogue"),
		"…and is Rogue-restricted (100.2a)")


func _test_magiskull_cuffs_recipe() -> void:
	var db := _make_db()
	var mc := db.get_def("dark_portal_255") as CardDef
	_check(mc != null, "dark_portal_255 (Magiskull Cuffs) resolves in the database")
	if mc == null:
		return
	var segs := Array(mc.effects.split("|"))
	_check(mc.card_type == "Equipment", "Magiskull Cuffs is Equipment (304)")
	_check(mc.cost == 3, "…costing 3")
	# Wrist is a new slot string; capacity defaults to 1, which is what the type
	# line prints. DEF 0 blocks nothing on its own, so the power is the card.
	_check(segs.has("equipment:wrist:0"), "…in the Wrist slot at DEF 0")
	# The power is the whole card and is pure CSV on the data side — a typo in
	# the effect key leaves a 3-cost do-nothing with nothing to fail on, and a
	# wrong amount is just as silent.
	_check(segs.has("activated_power:0:next_ability_cost_mod:1"),
		"…with a free [Activate] power granting a (1) ability discount")
	# No no_activate token: the printed cost DOES carry the tap symbol, so the
	# cuffs exhaust and the discount is once per ready. Losing that token would
	# make it free and repeatable every window.
	var has_no_activate := false
	var has_strike := false
	for seg in segs:
		if String(seg).contains("no_activate"):
			has_no_activate = true
		if String(seg).begins_with("strike_cost:"):
			has_strike = true
	_check(not has_no_activate, "…keeping the [Activate] tap symbol (no no_activate)")
	_check(not has_strike, "…and is armor, not a weapon: no strike_cost")
	_check(mc.has_class("Mage") and mc.has_class("Priest") and mc.has_class("Warlock"),
		"…restricted to Mage / Priest / Warlock (100.2a)")


func _test_flame_wrath_recipe() -> void:
	var db := _make_db()
	var fw := db.get_def("azeroth_321") as CardDef
	_check(fw != null, "azeroth_321 (Flame Wrath) resolves in the database")
	if fw == null:
		return
	var segs := Array(fw.effects.split("|"))
	_check(fw.card_type == "Equipment", "Flame Wrath is Equipment (304)")
	_check(fw.cost == 4, "…costing 4")
	_check(fw.printed_atk == 2, "…with 2 printed ATK")
	_check(segs.has("strike_cost:3"), "…and a strike cost of 3, so it IS a weapon (303)")
	_check(segs.has("two_handed"), "…Two-Handed, so it costs both hands (406/414.3c)")
	# The burn is the whole card and is pure CSV — a typo in the key, the amount
	# or the damage type is SILENT, leaving a vanilla 2 ATK polearm with nothing
	# to fail on. The dmg_type in particular has to survive: it is what World in
	# Flames' fire doubling keys on.
	_check(segs.has("hero_combat_dmg_named_weapon_aoe_opposing:1:fire"),
		"…carrying the opposing-board burn, 1 FIRE damage as printed")
	# It names ITSELF ("with Flame Wrath"), so it must NOT be flagged
	# power_weapon: striking with it is how the trigger fires.
	_check(not segs.has("power_weapon"),
		"…and is NOT a power weapon — striking with it is the point")


func _test_graccus_recipe() -> void:
	var db := _make_db()
	var hero := db.get_def("azeroth_4") as CardDef
	_check(hero != null, "azeroth_4 (Graccus) resolves in the database")
	if hero == null:
		return
	_check(hero.card_type == "Hero", "Graccus is a Hero card")
	_check(hero.printed_health == 29, "Graccus has 29 health")
	_check(hero.cost == 3, "…and his flip costs (3)")
	_check(not StackResolver.requires_turn_player(hero),
		"…with no 'use only on your turn' clause — it stays instant-speed (701.3)")
	var shield := -1
	for seg in hero.effects.split("|"):
		var parts: PackedStringArray = seg.strip_edges().split(":")
		if parts[0].strip_edges() == "prevent_next_damage_target" and parts.size() > 1:
			shield = int(parts[1])
	_check(shield == 3, "…and prevents the next 3 damage to its target")


func _test_resurrection_recipe() -> void:
	var db := _make_db()
	var rez := db.get_def("azeroth_86") as CardDef
	_check(rez != null, "azeroth_86 (Resurrection) resolves in the database")
	if rez == null:
		return
	_check(rez.card_type == "Ability" and not rez.is_instant,
		"Resurrection is a plain (sorcery-speed) Ability")
	_check(rez.cost == 4, "Resurrection costs 4")
	var req := StackResolver.get_graveyard_search_requirement(rez)
	_check(req.get("dest", "") == "play", "…it puts the card into PLAY")
	_check(str(req.get("card_type", "")) == "Ally", "…an ally card")
	_check(str(req.get("owner", "")) == "own", "…from YOUR graveyard only")
	_check(bool(req.get("max_cost_dynamic", false)),
		"…capped by your total resource count, not a fixed number")
	_check(str(req.get("damage_mode", "")) == "",
		"…and with NO damage mode: it returns at full health, unlike Ancestral Spirit")


# Chastise (azeroth_76) and Smite (azeroth_89) are PURE CSV — the whole card is
# `deal_damage_to_target:N:holy|damage_unpreventable`, and a typo in that rider
# would silently leave the damage preventable with nothing to fail on. Pinned
# against the REAL database.
func _test_unpreventable_holy_recipes() -> void:
	var db := _make_db()
	for entry in [["azeroth_76", "Chastise", 2, "2"], ["azeroth_89", "Smite", 5, "4"]]:
		var def := db.get_def(entry[0]) as CardDef
		_check(def != null, "%s (%s) resolves in the database" % [entry[0], entry[1]])
		if def == null:
			continue
		_check(def.card_type == "Ability" and not def.is_instant,
			"%s is a plain (sorcery-speed) Ability" % entry[1])
		_check(def.cost == int(entry[2]), "%s costs %d" % [entry[1], int(entry[2])])
		var damage := ""
		var unpreventable := false
		for seg in def.effects.split("|"):
			var parts: PackedStringArray = seg.strip_edges().split(":")
			if parts[0].strip_edges() == "deal_damage_to_target" and parts.size() > 2:
				damage = parts[1].strip_edges()
				_check(parts[2].strip_edges() == "holy",
					"%s deals holy damage" % entry[1])
			if seg.strip_edges() == "damage_unpreventable":
				unpreventable = true
		_check(damage == entry[3],
			"%s deals %s (got '%s')" % [entry[1], entry[3], damage])
		_check(unpreventable,
			"%s carries damage_unpreventable — the damage can't be prevented" % entry[1])


# Rain of Fire is driven entirely by its CSV recipe — no card-specific code — so
# a typo in either segment key would silently turn it into a vanilla 4-cost
# ongoing that charges nothing and burns nothing, with no test to fail. Pin both
# halves against the real database, and pin the two things about them that are
# easy to get wrong in a rewrite: the upkeep key must be one TurnManager
# actually collects, and the burn must be the HERO-sourced key, not Infernal's.
func _test_rain_of_fire_recipe() -> void:
	var db := _make_db()
	var rof := db.get_def("azeroth_129") as CardDef
	_check(rof != null, "azeroth_129 (Rain of Fire) resolves in the database")
	if rof == null:
		return
	_check(rof.card_type == "Ability" and not rof.is_instant,
		"Rain of Fire is a plain (sorcery-speed) Ability")
	_check(rof.cost == 4, "Rain of Fire costs 4")
	var segments: Array = []
	for entry in rof.effects.split("|"):
		segments.append(entry.strip_edges().split(":")[0].strip_edges())
	_check("ongoing" in segments, "…and is ongoing, so it stays in the hero row")
	_check("turn_start_pay_or_destroy" in segments, "…carries the upkeep segment")
	_check("end_of_turn_hero_damage_opposing" in segments,
		"…and the HERO-sourced end-of-turn burn (not Infernal's ally-sourced key)")
	_check(TurnManager.YOUR_TURN_TRIGGERS.has("turn_start_pay_or_destroy"),
		"the upkeep key is one the ready step actually collects")
	_check(not TurnManager.EACH_TURN_TRIGGERS.has("turn_start_pay_or_destroy"),
		"…on YOUR turn only — an each-turn upkeep would charge twice a round")


# Ritual Sacrifice is pure CSV, and three separate things in its recipe would
# each fail SILENTLY if mistyped: `no_activate` (it would start exhausting itself
# and stop being repeatable), the non-friendly_ally TARGETS (which is what makes
# the sacrifice a separate pick), and `hero_deals_damage` (the packet would come
# from the ability instead of the hero, quietly dropping Chromatic Cloak and
# Shadowform). Pin all three against the real database.
func _test_ritual_sacrifice_recipe() -> void:
	var db := _make_db()
	var rs := db.get_def("dark_portal_112") as CardDef
	_check(rs != null, "dark_portal_112 (Ritual Sacrifice) resolves in the database")
	if rs == null:
		return
	_check(rs.card_type == "Ability" and not rs.is_instant,
		"Ritual Sacrifice is a plain (sorcery-speed) Ability")
	_check(rs.cost == 2, "Ritual Sacrifice costs 2")
	var ap := StackResolver._ally_activated_power(rs)
	_check(ap.get("effect", "") == "deal_damage_to_target",
		"…its power deals damage to a target")
	_check(int(ap.get("amount", 0)) == 1 and str(ap.get("dmg_type", "")) == "shadow",
		"…1 shadow damage")
	_check(StackResolver.power_has_extra_cost(ap.get("extra_cost", ""), "sacrifice_ally"),
		"…paid by destroying an ally in your party")
	_check(StackResolver.power_has_extra_cost(ap.get("extra_cost", ""), "no_activate"),
		"…with NO [Activate] tap symbol, so it is repeatable")
	_check(StackResolver.power_sacrifice_is_separate(ap),
		"…and the sacrifice is a separate pick from the target (two-pick flow)")
	var segs: Array = []
	for entry in rs.effects.split("|"):
		segs.append(entry.strip_edges().split(":")[0].strip_edges())
	_check("ongoing" in segs, "…it is ongoing, so it stays in the hero row")
	_check("hero_deals_damage" in segs,
		"…and YOUR HERO deals the damage, not the ability itself")


# The repeat-count UI (ally first, then "how many?") is opened off
# StackResolver.power_repeats_by_count, keyed on the POWER'S EFFECT — so a
# rewritten recipe would silently drop Soul Link back to one click per point
# with nothing to fail on. Pin it against the real database.
func _test_soul_link_count_power() -> void:
	var db := _make_db()
	var link := db.get_def("azeroth_133") as CardDef
	_check(link != null, "azeroth_133 (Soul Link) resolves in the database")
	if link == null:
		return
	_check(StackResolver.power_repeats_by_count(link),
		"Soul Link's power opens the repeat-count dialog")
	var ap := StackResolver._ally_activated_power(link)
	_check(ap.get("targets", "") == "chosen_friendly_ally",
		"…and picks the ally as a CHOICE, not a target (706 n/a)")
	_check(StackResolver.power_has_extra_cost(ap.get("extra_cost", ""), "put_damage_ally"),
		"…paying 1 damage put on that ally per use")
	# Every other implemented activated power must NOT open it — the dialog
	# submits N copies of the power, which is only ever right for a free one.
	for def_id in ["azeroth_125", "azeroth_244", "dark_portal_218", "azeroth_211"]:
		var other := db.get_def(def_id) as CardDef
		if other == null:
			continue
		_check(not StackResolver.power_repeats_by_count(other),
			"%s (%s) keeps the single-use power flow"
				% [def_id, other.card_name])


func _test_runtime_deck_expansion() -> void:
	var runtime := DeckManager.get_runtime_deck("alliance_warlock_dizdemona")
	_check(runtime != null, "get_runtime_deck returns a Deck")
	if runtime == null:
		return
	_check(runtime.hero_def_id == "azeroth_2", "Dizdemona hero id")
	_check(runtime.card_def_ids.size() == 60, "expanded to 60 def ids")


func _test_roundtrip_serialization() -> void:
	var deck := DeckManager.load_deck("horde_warlock_radak_doombringer")
	if deck == null:
		_check(false, "roundtrip: source deck loads")
		return
	var copy := DeckDefinition.from_dict(deck.to_dict())
	_check(copy.to_dict() == deck.to_dict(), "to_dict/from_dict roundtrip stable")
	_check(copy.total_cards() == 60, "roundtrip preserves card count")


# The side deck: a second entry list on the same deck file, edited between
# games. Three things are silent if they break — the JSON key is omitted when
# the list is empty (so resaving a shipped deck must not gain one), rule 100.4
# counts copies across BOTH lists, and an over-size side deck is the only size
# error (a deck with no side deck is perfectly legal).
func _test_side_deck() -> void:
	var db := _make_db()
	var deck := DeckManager.load_deck("horde_warlock_radak_doombringer")
	if deck == null:
		_check(false, "side deck: source deck loads")
		return
	_check(deck.side_entries.is_empty() and deck.side_total() == 0,
		"a shipped deck has no side deck")
	_check(not ("side_entries" in DeckManager.deck_to_json(deck, db)),
		"…and its JSON gains no side_entries key when the list is empty")

	# Round-trip through to_dict/from_dict (what Save As copies a deck with).
	deck.side_entries.append(DeckCardEntry.make("azeroth_172", 4))   # Withdraw
	_check(deck.side_total() == 4, "side_total counts the side deck only")
	_check(deck.total_cards() == 60, "…and never the main deck's 60")
	var copy := DeckDefinition.from_dict(deck.to_dict())
	_check(copy.side_total() == 4 and copy.side_entries[0].card_def_id == "azeroth_172",
		"side deck survives to_dict/from_dict")
	var js := DeckManager.deck_to_json(deck, db)
	_check("side_entries" in js, "…and is written to the JSON once non-empty")
	var reparsed := DeckDefinition.from_dict(JSON.parse_string(js))
	_check(reparsed.side_total() == 4, "…and reads back from that JSON")
	# Key order: side_entries sits right after card_entries.
	_check(js.find("\"side_entries\"") > js.find("\"card_entries\"")
		and js.find("\"side_entries\"") < js.find("\"recommended_ai_id\""),
		"…between card_entries and recommended_ai_id")

	# Size: SIDE_SIZE cards is legal, one more is not. (Spread over entries, so
	# rule 100.4's own four-copy cap doesn't answer the question instead.)
	deck.side_entries[0].count = 4
	deck.side_entries.append(DeckCardEntry.make("azeroth_159", 4))   # Exhaustion
	deck.side_entries.append(DeckCardEntry.make("azeroth_168", 2))   # Shattering Blow
	_check(_no_error_mentioning(DeckManager.authorize_deck_def(deck, db), "Side deck has"),
		"a %d-card side deck is within the maximum" % DeckManager.SIDE_SIZE)
	deck.side_entries[2].count = 3
	_check(not _no_error_mentioning(DeckManager.authorize_deck_def(deck, db), "Side deck has"),
		"…but one card over it is reported")
	deck.side_entries.resize(1)

	# 100.4 spans both lists: 4 in the main deck + 1 in the side deck is 5.
	deck.side_entries[0].count = 1
	var dup := deck.card_entries[0].card_def_id
	deck.card_entries[0].count = 4
	deck.side_entries[0] = DeckCardEntry.make(dup, 1)
	var errs := DeckManager.authorize_deck_def(deck, db)
	var saw_copies := false
	for e in errs:
		if "maximum is %d" % DeckManager.MAX_COPIES_PER_NAME in e:
			saw_copies = true
	_check(saw_copies, "rule 100.4 counts copies across the main AND side decks")
	# copies_by_name (what the deck editor caps Add / +1 with) agrees.
	var dup_name: String = db.get_def(dup).card_name
	_check(int(DeckManager.copies_by_name(deck, db).get(dup_name, 0)) == 5,
		"copies_by_name sums one name over the main and side decks")

	# A side card illegal for the hero is reported, prefixed as the side deck's.
	deck.side_entries[0] = DeckCardEntry.make("azeroth_147", 1)   # Shield Bash, Warrior
	var errs2 := DeckManager.authorize_deck_def(deck, db)
	var saw_side := false
	for e in errs2:
		if e.begins_with("Side deck: "):
			saw_side = true
	_check(saw_side, "a side card illegal for the hero is reported as the side deck's")


# The side-deck SWAP model (game_logic/side_deck_swap.gd) — the between-games
# exchange. It is engine-independent: it owns a COPY of a DeckDefinition and
# what it hands back is an ordinary definition, so the three things worth
# pinning are the copy (the saved deck must be untouched), the OUT/IN diff the
# screen is built around, and the fact that no 1-for-1 rule is needed — the
# main deck's 60 minimum and the side deck's ceiling already force it.
func _test_side_deck_swap() -> void:
	var db := _make_db()
	var saved := DeckManager.load_deck("horde_warlock_radak_doombringer")
	if saved == null:
		_check(false, "swap: source deck loads")
		return
	# Spread over three cards: four copies of one would be the whole side deck
	# and rule 100.4's own cap would answer the size question instead.
	saved.side_entries.append(DeckCardEntry.make("azeroth_172", 4))    # Withdraw
	saved.side_entries.append(DeckCardEntry.make("azeroth_159", 4))    # Exhaustion
	saved.side_entries.append(DeckCardEntry.make("azeroth_168", 2))    # Shattering Blow
	var out_id: String = saved.card_entries[0].card_def_id
	var out_was: int = saved.card_entries[0].count

	var swap := SideDeckSwap.from_deck(saved)
	_check(swap.has_side_deck(), "a deck with a side deck opens the swapper")
	_check(swap.main_total() == 60 and swap.side_total() == 10,
		"the swap starts from the saved 60 + 10")
	_check(not swap.has_changes() and swap.errors(db).is_empty(),
		"…with no changes and a legal deck")

	# One out, one in — the only shape the size rules permit from 60 + 10.
	_check(swap.take_out(out_id), "take_out moves a copy to the side deck")
	_check(swap.main_total() == 59 and swap.side_total() == 11,
		"…leaving 59 + 11")
	_check(not swap.errors(db).is_empty(),
		"…which is ILLEGAL — so a swap is 1-for-1 with no rule saying so")
	_check(swap.bring_in("azeroth_172"), "bring_in moves a copy back to the main deck")
	_check(swap.main_total() == 60 and swap.side_total() == 10, "…back to 60 + 10")
	_check(swap.errors(db).is_empty(), "…and legal again")

	# The diff the swapper screen displays.
	var went_out := swap.swaps_out()
	var came_in := swap.swaps_in()
	_check(went_out.size() == 1 and went_out[0]["card_def_id"] == out_id and went_out[0]["count"] == 1,
		"swaps_out reports exactly what left the main deck")
	_check(came_in.size() == 1 and came_in[0]["card_def_id"] == "azeroth_172" and came_in[0]["count"] == 1,
		"swaps_in reports exactly what entered it")
	_check(swap.has_changes(), "…and the deck counts as changed")

	# The saved definition is untouched: a cancelled swap, or a rematch, starts
	# from the deck as it is on disk.
	_check(saved.card_entries[0].card_def_id == out_id and saved.card_entries[0].count == out_was,
		"the saved deck is never modified by a swap")

	swap.reset()
	_check(not swap.has_changes() and swap.main_total() == 60 and swap.side_total() == 10,
		"reset restores the saved main deck exactly")

	# A side card illegal for this hero can be brought in, and the legality
	# panel is what stops it being locked in (the launcher re-runs that check).
	swap.deck.side_entries.append(DeckCardEntry.make("azeroth_147", 1))   # Shield Bash, Warrior
	swap.take_out(out_id)
	swap.bring_in("azeroth_147")
	_check(swap.main_total() == 60, "an illegal-for-the-hero swap still counts 60")
	_check(not swap.errors(db).is_empty(), "…but is reported as illegal, so it can't be locked in")

	# What the engine receives: the main deck only, never a side card.
	swap.reset()
	var runtime := DeckManager.get_runtime_deck_from_def(swap.deck)
	_check(runtime != null and runtime.card_def_ids.size() == 60,
		"the runtime deck is the 60-card main deck")
	var leaked := false
	for id in runtime.card_def_ids:
		if id == "azeroth_172" or id == "azeroth_159":
			leaked = true
	_check(not leaked, "…and no side-deck card is ever shuffled into it")


# A smoke test of the swapper SCREEN itself (renderer/side_deck_swapper.gd):
# it is built entirely in code and is the only place the player sees what they
# swapped, so the two things that must hold are that Lock In is disabled while
# the deck is illegal — the launcher re-runs that same check — and that the
# swaps panel actually names the cards that moved.
func _test_side_deck_swapper_screen() -> void:
	var db := _make_db()
	var saved := DeckManager.load_deck("horde_warlock_radak_doombringer")
	if saved == null:
		_check(false, "swapper screen: source deck loads")
		return
	saved.side_entries.append(DeckCardEntry.make("azeroth_172", 4))    # Withdraw
	var screen := SideDeckSwapper.new()
	add_child(screen)
	screen.setup(saved, db, "Player 1")
	var lock: Button = _find_button(screen, "Lock in deck")
	_check(lock != null and not lock.disabled, "the saved deck can be locked in straight away")

	var out_id: String = saved.card_entries[0].card_def_id
	_check(screen._swap.take_out(out_id), "take_out moves a copy")
	screen._refresh()
	_check(lock != null and lock.disabled, "…and Lock In is disabled while 59 + 5 is illegal")
	screen._swap.bring_in("azeroth_172")
	screen._refresh()
	_check(lock != null and not lock.disabled, "…and enabled again once the swap is 1-for-1")

	var panel: String = screen._swaps_bbcode()
	var out_def: CardDef = db.get_def(out_id)
	var in_def: CardDef = db.get_def("azeroth_172")
	_check(out_def != null and out_def.card_name in panel,
		"the swaps panel names the card taken OUT")
	_check(in_def != null and in_def.card_name in panel,
		"…and the card brought IN")
	screen.queue_free()

	# host(): the one way the deck editor and the launcher open the screen. It
	# puts the swapper on its own layer and frees that layer before the callback.
	var got := {"cancelled": false}
	var hosted := SideDeckSwapper.host(self, saved, db, "Player 1", false,
		func(_v: Array) -> void: pass,
		func(_d: DeckDefinition) -> void: pass,
		func() -> void: got["cancelled"] = true)
	_check(hosted.layer == SideDeckSwapper.HOST_LAYER and hosted.get_parent() == self,
		"host() opens the swapper on its own layer under the host")
	var hosted_screen := hosted.get_child(0) as SideDeckSwapper
	_check(hosted_screen != null, "…holding the swapper itself")
	hosted_screen.cancelled.emit()
	_check(got["cancelled"] and hosted.is_queued_for_deletion(),
		"…and Back frees the layer, then calls the host's on_cancel")

	# The preset dropdown: Original plus every VALID variation, selecting one
	# applies its swaps, and editor mode can delete it.
	var with_vars := DeckManager.load_deck("horde_warlock_radak_doombringer")
	with_vars.side_entries.append(DeckCardEntry.make("azeroth_172", 4))
	var pre_out: String = with_vars.card_entries[0].card_def_id
	with_vars.variations.append(DeckVariation.make("anti weapons",
		[{"card_def_id": pre_out, "count": 1}], [{"card_def_id": "azeroth_172", "count": 1}]))
	with_vars.variations.append(DeckVariation.make("broken",
		[{"card_def_id": "azeroth_999", "count": 1}], []))
	var ed := SideDeckSwapper.new()
	add_child(ed)
	ed.setup(with_vars, db, "Deck editor", true)
	_check(ed._preset_opt.item_count == 2 and ed._preset_opt.get_item_text(0).begins_with("Original")
		and ed._preset_opt.get_item_text(1) == "anti weapons",
		"the Reset-to dropdown offers Original plus the valid variations only")
	ed._on_preset_selected(1)
	var applied := ed._swap.swaps_out()
	_check(applied.size() == 1 and applied[0]["card_def_id"] == pre_out,
		"…and selecting one applies its swaps into the OUT/IN panel")
	var reported: Array = []
	# GDScript lambdas capture locals BY VALUE, so the signal has to mutate the
	# array rather than rebind it.
	ed.variations_changed.connect(func(vars: Array): reported.append_array(vars))
	ed._on_delete_variation()
	_check(reported.size() == 1 and reported[0].name == "broken",
		"deleting a variation reports the new list for the editor to save")
	_check(not ed._swap.has_changes(), "…and resets the deck")
	ed.queue_free()

	# REGRESSION: validity is judged against the SAVED deck, not the working
	# copy. Against the working copy a preset looks obsolete the moment its own
	# swaps are in place — it vanished from the dropdown, which then held one
	# item, so picking "Original" changed nothing and never fired.
	var live := SideDeckSwapper.new()
	add_child(live)
	var live_deck := DeckManager.load_deck("horde_warlock_radak_doombringer")
	live_deck.side_entries.append(DeckCardEntry.make("azeroth_172", 4))
	var swap_out: String = live_deck.card_entries[0].card_def_id
	live_deck.variations.append(DeckVariation.make("anti weapons",
		[{"card_def_id": swap_out, "count": 1}], [{"card_def_id": "azeroth_172", "count": 1}]))
	live.setup(live_deck, db, "Player 1")
	live._on_preset_selected(1)
	_check(live._swap.has_changes(), "a preset applies")
	_check(live._preset_opt.item_count == 2 and live._preset_ids.has("anti weapons"),
		"…and is STILL offered while its own swaps are applied")
	live._on_preset_selected(0)
	_check(not live._swap.has_changes() and live._swap.main_total() == 60
		and live._swap.side_total() == 4,
		"…so Original can always be selected to reset")
	# Saving a preset also leaves it listed, with the swaps still in place.
	live._swap.take_out(swap_out)
	live._swap.bring_in("azeroth_172")
	live._swap.set_variations([live._swap.as_variation("second")])
	live._refresh()
	_check(live._preset_ids.has("second") and live._swap.has_changes(),
		"a freshly saved preset appears in the dropdown immediately")
	live.queue_free()


# Named side-deck presets (DeckVariation). They store the SWAPS, not a finished
# deck, which is what makes both halves of the feature work: the in-game screen
# can display a preset exactly as it displays a manual swap, and validity after
# a deck edit is a local per-swap question — so an edit invalidates the one
# variation it actually broke and leaves the others alone.
func _test_deck_variations() -> void:
	var db := _make_db()
	var deck := DeckManager.load_deck("horde_warlock_radak_doombringer")
	if deck == null:
		_check(false, "variations: source deck loads")
		return
	deck.side_entries.append(DeckCardEntry.make("azeroth_172", 4))    # Withdraw
	deck.side_entries.append(DeckCardEntry.make("azeroth_159", 4))    # Exhaustion
	deck.side_entries.append(DeckCardEntry.make("azeroth_168", 2))    # Shattering Blow
	var out_id: String = deck.card_entries[0].card_def_id
	var other_out: String = deck.card_entries[1].card_def_id

	# Captured from a swap, exactly as the screen's "Save swaps as variation".
	var swap := SideDeckSwap.from_deck(deck)
	swap.take_out(out_id)
	swap.take_out(out_id)
	swap.bring_in("azeroth_172")
	swap.bring_in("azeroth_172")
	var v := swap.as_variation("anti weapons", "faster disarm with Moira")
	_check(v.to_dict().get("description", "") == "faster disarm with Moira"
		and DeckVariation.from_dict(v.to_dict()).description == "faster disarm with Moira",
		"a variation's description round-trips through its dict")
	_check(not DeckVariation.make("x", [], []).to_dict().has("description"),
		"an empty description is omitted from the file")
	_check(v.out_entries.size() == 1 and v.out_entries[0].count == 2
		and v.in_entries.size() == 1 and v.in_entries[0].count == 2,
		"a variation captures the swaps as OUT/IN rows, not as a 60-card list")
	deck.variations.append(v)
	deck.variations.append(DeckVariation.make("disarm",
		[{"card_def_id": other_out, "count": 1}], [{"card_def_id": "azeroth_168", "count": 1}]))

	# Round-trip through the deck file.
	var js := DeckManager.deck_to_json(deck, db)
	_check("\"variations\"" in js and "anti weapons" in js, "variations are written to the deck JSON")
	var reread := DeckDefinition.from_dict(JSON.parse_string(js))
	_check(reread.variations.size() == 2 and reread.variations[0].name == "anti weapons"
		and reread.variations[0].out_entries[0].count == 2,
		"…and read back whole")
	var bare := DeckManager.load_deck("horde_warlock_radak_doombringer")
	_check(not ("variations" in DeckManager.deck_to_json(bare, db)),
		"a deck with no variations gains no key")

	# Applying one is replaying its swaps on a reset deck, so it reports the
	# same OUT/IN diff a manual swap would and stays 1-for-1 legal.
	var play := SideDeckSwap.from_deck(deck)
	play.take_out(other_out)   # a manual swap first — applying must reset it
	_check(play.apply_variation(deck.variations[0]) == "", "a variation applies cleanly")
	_check(play.main_total() == 60 and play.side_total() == 10, "…leaving a legal 60 + 10")
	_check(play.errors(db).is_empty(), "…that can be locked in")
	var outs := play.swaps_out()
	_check(outs.size() == 1 and outs[0]["card_def_id"] == out_id and outs[0]["count"] == 2,
		"…and displays as the same OUT/IN diff as a manual swap")

	# Validity after an edit: breaking ONE variation leaves the other alone.
	_check(DeckManager.invalid_variations(deck, db).is_empty(), "both variations fit the saved deck")
	for e in deck.side_entries:
		if e.card_def_id == "azeroth_172":
			e.count = 1          # the editor pulls three copies of Withdraw
	var bad := DeckManager.invalid_variations(deck, db)
	_check(bad.size() == 1 and bad[0].begins_with("anti weapons"),
		"editing the side deck invalidates only the variation that used those cards")
	# (`play` holds its own copy from before the edit, so it is the swapper
	# opened on the EDITED deck that must refuse it.)
	var after := SideDeckSwap.from_deck(deck)
	_check(after.apply_variation(deck.variations[0]) != "",
		"…and an obsolete variation refuses to apply")
	_check(after.main_total() == 60 and not after.has_changes(),
		"…leaving the deck untouched when it refuses")
	var dropped := DeckManager.prune_invalid_variations(deck)
	_check(dropped == ["anti weapons"] and deck.variations.size() == 1
		and deck.variations[0].name == "disarm",
		"pruning removes exactly the obsolete one")
	_check(DeckManager.valid_variations(deck).size() == 1,
		"…and only valid variations are offered")

	# Persistence: both hosts of the swapper (the deck editor and the playtest
	# scene) write variations onto the deck AS SAVED — never onto the swapped
	# working copy, which would bake one game's swaps into the deck file.
	var tmp_id := "zz_test_variations"
	var tmp := DeckManager.load_deck_for_edit("horde_warlock_radak_doombringer")
	tmp.deck_id = tmp_id
	tmp.display_name = "ZZ Test Variations"
	tmp.side_entries.append(DeckCardEntry.make("azeroth_172", 4))
	tmp.variations.append(DeckVariation.make("anti weapons",
		[{"card_def_id": tmp.card_entries[0].card_def_id, "count": 1}],
		[{"card_def_id": "azeroth_172", "count": 1}]))
	var main_before := tmp.total_cards()
	_check(DeckManager.save_deck(tmp, "ideas", db) == "", "a deck with variations saves")
	var back := DeckManager.load_deck_for_edit(tmp_id)
	_check(back != null and back.variations.size() == 1 and back.variations[0].name == "anti weapons",
		"…and the variation comes back from disk")
	_check(back != null and back.total_cards() == main_before
		and back.card_entries[0].count == tmp.card_entries[0].count,
		"…with the saved main deck untouched by the preset")
	_check(DeckManager.delete_deck(tmp_id) == "", "test deck cleaned up")


func _find_button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node
	for child in node.get_children():
		var found := _find_button(child, text)
		if found:
			return found
	return null


func _no_error_mentioning(errors: Array[String], needle: String) -> bool:
	for e in errors:
		if needle in e:
			return false
	return true


func _test_ai_profiles() -> void:
	var fullrandom := DeckManager.load_ai_profile("ai_fullrandom")
	_check(fullrandom != null and fullrandom.ai_class == "fullrandom", "ai_fullrandom profile loads")
	# BaseAI never plays on its own turn: it must not be offered as an opponent.
	_check(DeckManager.list_ai_profile_ids() == (["ai_fullrandom", "ai_generic"] as Array[String]),
		"only the playable AIs are listed")
	if fullrandom != null:
		_check(fullrandom.make_ai() is FullRandomAI, "ai_fullrandom -> FullRandomAI instance")
	var generic := DeckManager.load_ai_profile("ai_generic")
	_check(generic != null and generic.ai_class == "generic", "ai_generic profile loads")
	if generic != null:
		_check(generic.make_ai() is GenericAI, "ai_generic -> GenericAI instance")


func _test_make_ai_for_deck() -> void:
	var ai := DeckManager.make_ai_for_deck("horde_mage_tazo")
	_check(ai is GenericAI, "make_ai_for_deck uses recommended profile (GenericAI)")
	var fallback := DeckManager.make_ai_for_deck("no_such_deck")
	_check(fallback is GenericAI, "unknown deck falls back to the generic profile (GenericAI)")
	var warlock_ai := DeckManager.make_ai_for_deck("horde_warlock_radak_doombringer")
	_check(warlock_ai is GenericAI, "base-category deck still uses its recommended_ai_id (GenericAI)")


func _test_polymorph_recipe() -> void:
	# Polymorph is pure CSV on top of a general mechanism, so a typo in any one
	# of its four ongoing segments would silently leave a 2-cost attachment that
	# does part of its job, with nothing to fail on.
	var db := _make_db()
	var poly := db.get_def("azeroth_58") as CardDef
	_check(poly != null, "azeroth_58 (Polymorph) resolves in the database")
	if poly == null:
		return
	_check(poly.card_type == "Ability" and not poly.is_instant,
		"Polymorph is a plain (sorcery-speed) Ability")
	_check(poly.cost == 2, "Polymorph costs 2")
	var segments: Array = []
	for entry in poly.effects.split("|"):
		segments.append(entry.strip_edges().split(":")[0].strip_edges())
	_check("ongoing" in segments, "…is ongoing (the errata clarifies this)")
	_check("attach" in segments and StackResolver.attach_parts(poly).size() > 1
		and StackResolver.attach_parts(poly)[1] == "ally",
		"…attaches to target ALLY, so a hero is never a legal target")
	_check("attached_cannot_attack" in segments, "…the host can't attack")
	_check("attached_cannot_protect" in segments, "…the host can't protect")
	_check("attached_loses_powers" in segments, "…the host has a blank text box (700.3)")
	_check(StackResolver._effect_flag_arg(poly, "attached_ally_type") == "Sheep",
		"…and gains the Sheep tag (202.3 — additive)")
	# No `attached_buff` and no `attach_heal`: the AI's _attach_actions reads it
	# as a DEBUFF and aims it at the opponent, which is the whole targeting policy.
	_check(not ("attached_buff" in segments) and not ("attach_heal" in segments),
		"…and carries no friendly grant, so the AI aims it at the opponent")


# Avanthera is PURE CSV on the engine side — one effect key, no target, no
# rider. A typo in the key or a stray `[Activate]` (i.e. a missing
# `no_activate`) would leave a silent 2-cost vanilla 3/2 with nothing to fail
# on, so pin the whole recipe against the REAL database.
func _test_avanthera_recipe() -> void:
	var db := _make_db()
	var av := db.get_def("dark_portal_154") as CardDef
	_check(av != null, "dark_portal_154 (Avanthera) resolves in the database")
	if av == null:
		return
	_check(av.cost == 2 and av.printed_atk == 3 and av.printed_health == 2,
		"Avanthera is a 2-cost 3/2")
	var ap := StackResolver._ally_activated_power(av)
	_check(ap.get("effect", "") == "remove_self_from_combat",
		"…her power removes her from combat")
	_check(StackResolver.power_resource_cost(ap, 0) == 1, "…for (1)")
	_check(ap.get("targets", "") == "",
		"…non-targeted, so 706 Untargetable is irrelevant")
	_check(StackResolver.power_has_extra_cost(ap.get("extra_cost", ""), "no_activate"),
		"…with NO [Activate] tap symbol: no exhaust, no summoning sickness, repeatable")


# Wisp (dark_portal_197). The card is PURE CSV on the data side — the whole
# behaviour hangs off one effects key, and the key is what decides which ZONE
# TurnManager scans for the trigger (GRAVEYARD_TURN_TRIGGERS, rule 703.3a). A
# typo there is completely silent: the Wisp becomes a vanilla 0/1 that never
# comes back, with nothing to fail on. So pin it against the REAL database.
func _test_wisp_recipe() -> void:
	var db := _make_db()
	var w := db.get_def("dark_portal_197") as CardDef
	_check(w != null, "dark_portal_197 (Wisp) resolves in the database")
	if w == null:
		return
	_check(w.cost == 1 and w.printed_atk == 0 and w.printed_health == 1,
		"Wisp is a 1-cost 0/1")
	_check(w.card_type == "Ally", "…an Ally card, so it can be reanimated/fetched normally")
	_check(w.effects.find("graveyard_turn_start_pay_to_hand:1") >= 0,
		"…carrying the graveyard return power for (1)")
	_check(TurnManager.GRAVEYARD_TURN_TRIGGERS.has("graveyard_turn_start_pay_to_hand"),
		"…and that key is collected from the GRAVEYARD (703.3a), not the board")
	_check(not TurnManager.YOUR_TURN_TRIGGERS.has("graveyard_turn_start_pay_to_hand") 			and not TurnManager.EACH_TURN_TRIGGERS.has("graveyard_turn_start_pay_to_hand"),
		"…the three trigger-zone lists stay disjoint")

func _test_lessons_in_lurking_recipe() -> void:
	# Lessons in Lurking is pure CSV on top of the general attachment machinery
	# plus one generic keyword key, so a typo in the KEYWORD argument is
	# completely silent: the attachment still lands and simply grants nothing.
	var db := _make_db()
	var lil := db.get_def("dark_portal_146") as CardDef
	_check(lil != null, "dark_portal_146 (Lessons in Lurking) resolves in the database")
	if lil == null:
		return
	_check(lil.card_type == "Ability" and not lil.is_instant,
		"Lessons in Lurking is a plain (sorcery-speed) Ability")
	_check(lil.cost == 2, "Lessons in Lurking costs 2")
	var segments: Array = []
	for entry in lil.effects.split("|"):
		segments.append(entry.strip_edges().split(":")[0].strip_edges())
	_check("ongoing" in segments, "…is ongoing, so it stays in play as an attachment")
	_check("attach" in segments and StackResolver.attach_parts(lil).size() > 1
		and StackResolver.attach_parts(lil)[1] == "ally",
		"…attaches to target ALLY, so a hero is never a legal target")
	_check(StackResolver._effect_flag_arg(lil, "attached_keyword") == "stealth",
		"…and grants STEALTH — the argument a typo would silently blank")

func _test_thorns_recipe() -> void:
	# Thorns' reflect key is only ever exercised by the scenario suite through a
	# MockDB const, so a typo in the CSV row itself would be completely silent —
	# a 4-cost attachment that lands on a character and then does nothing at all.
	# Both arguments matter: the amount is what it reflects, and the damage type
	# is what a typed replacement effect keys on.
	var db := _make_db()
	var th := db.get_def("dark_portal_28") as CardDef
	_check(th != null, "dark_portal_28 (Thorns) resolves in the database")
	if th == null:
		return
	_check(th.card_type == "Ability" and th.is_instant,
		"Thorns is an INSTANT Ability — it can be flashed in during a combat window")
	_check(th.cost == 4, "Thorns costs 4")
	var segments: Array = []
	for entry in th.effects.split("|"):
		segments.append(entry.strip_edges().split(":")[0].strip_edges())
	_check("ongoing" in segments, "…is ongoing, so it stays in play as an attachment")
	var ap := StackResolver.attach_parts(th)
	_check("attach" in segments and ap.size() > 1 and ap[1] == "hero_or_ally",
		"…attaches to a HERO OR ALLY, either party's")
	var spec := PackedStringArray()
	for entry in th.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "attached_combat_damage_reflect":
			spec = parts
	_check(spec.size() > 2, "…carrying the combat-damage reflect grant")
	if spec.size() > 2:
		_check(int(spec[1]) == 1, "…reflecting 1 — the amount a typo would zero out")
		_check(spec[2].strip_edges() == "nature",
			"…as NATURE damage, the type a typed replacement effect keys on")

func _test_eye_of_rend_and_scarlet_kris_recipes() -> void:
	# Both cards are pure CSV on top of the general equipment machinery, so a
	# typo is completely silent: Eye of Rend becomes a 1-cost DEF 0 helm that
	# boosts nothing, and Scarlet Kris a weapon nobody can afford to strike (or
	# one that is free when it should not be).
	var db := _make_db()
	var eye := db.get_def("azeroth_288") as CardDef
	_check(eye != null, "azeroth_288 (Eye of Rend) resolves in the database")
	if eye != null:
		_check(eye.card_type == "Equipment" and eye.cost == 1,
			"Eye of Rend is a 1-cost Equipment")
		var e_info: Dictionary = StackResolver._equipment_info(eye)
		_check(e_info.get("slot", "") == "head",
			"…in the HEAD slot, so Head (1) uniqueness applies")
		_check(int(e_info.get("def", -1)) == 0,
			"…with DEF 0 — it is not a shielder on its own")
		_check(StackResolver._effect_flag_arg(eye, "weapon_atk_bonus") == "1",
			"…granting +1 ATK — the argument a typo would silently blank")

	var kris := db.get_def("azeroth_333") as CardDef
	_check(kris != null, "azeroth_333 (Scarlet Kris) resolves in the database")
	if kris != null:
		_check(kris.card_type == "Equipment" and kris.cost == 2,
			"Scarlet Kris is a 2-cost Equipment")
		_check(kris.printed_atk == 1, "…a printed 1 ATK")
		_check(kris.dmg_type == "Melee", "…dealing Melee damage")
		_check(StackResolver._effect_flag_arg(kris, "strike_cost") == "0",
			"…and striking for FREE — strike cost 0, not a missing field")

	# Krol Blade's rarity was corrected from Rare: its set symbol is green
	# (Uncommon), matching Chromatic Cloak rather than blue-Rare Brain Freeze.
	var krol := db.get_def("azeroth_331") as CardDef
	if krol != null:
		_check(krol.rarity == "Uncommon", "azeroth_331 (Krol Blade) is Uncommon")

func _test_point_blank_recipe() -> void:
	# Point Blank is two riders on a generic damage effect plus a mute token, so
	# every part of it fails SILENTLY if mistyped: a missing `target_attacker`
	# widens the pool to any hero or ally, a missing `require_hero_defending`
	# makes it an unconditional 3-damage instant, and a missing mute token just
	# means it nags at every window.
	var db := _make_db()
	var pb := db.get_def("dark_portal_37") as CardDef
	_check(pb != null, "dark_portal_37 (Point Blank) resolves in the database")
	if pb == null:
		return
	_check(pb.card_type == "Ability" and pb.is_instant,
		"Point Blank is an INSTANT Ability — it is flashed into the defend window")
	_check(pb.cost == 2, "Point Blank costs 2")
	var segments: Array = []
	for entry in pb.effects.split("|"):
		segments.append(entry.strip_edges().split(":")[0].strip_edges())
	_check("deal_damage_to_target" in segments, "…dealing damage to a target")
	_check(StackResolver._effect_flag_arg(pb, "deal_damage_to_target") == "3",
		"…3 of it — the amount a typo would zero out")
	_check("target_attacker" in segments,
		"…narrowed to the ATTACKER, not any hero or ally")
	_check("require_hero_defending" in segments,
		"…and gated on our hero defending — without this it is unconditional")
	_check(pb.mute_when == "hero_not_defending",
		"…muted while our hero is not defending (legality is unaffected)")
	# The condition is an EFFECT condition, never a use restriction: refusing the
	# announcement would repeat the For the Horde! / Rayder deviation.
	_check(not StackResolver.requires_turn_player(pb),
		"Point Blank carries no turn restriction — it is legal whenever we have priority")

func _test_lokdelar_recipe() -> void:
	# Lok'delar's trigger is data on top of the shared play-trigger framework, so
	# every field fails SILENTLY if mistyped: a wrong CLASS watches a class no
	# card carries, a wrong amount grants nothing, and a missing two_handed makes
	# it a one-handed staff.
	var db := _make_db()
	var lok := db.get_def("dark_portal_279") as CardDef
	_check(lok != null, "dark_portal_279 (Lok'delar) resolves in the database")
	if lok == null:
		return
	_check(lok.card_type == "Equipment" and lok.cost == 2,
		"Lok'delar is a 2-cost Equipment")
	_check(lok.printed_atk == 1 and lok.dmg_type == "Melee",
		"…a 1 ATK MELEE weapon — it never boosts itself")
	_check(StackResolver._effect_flag_arg(lok, "strike_cost") == "2",
		"…with strike cost 2")
	var segments: Array = []
	for entry in lok.effects.split("|"):
		segments.append(entry.strip_edges().split(":")[0].strip_edges())
	_check("two_handed" in segments, "…Two-Handed, so it locks out Off-Hand (414.3c)")
	var spec := PackedStringArray()
	for entry in lok.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "on_play_ability_ranged_atk":
			spec = parts
	_check(spec.size() > 2, "…carrying the play trigger")
	if spec.size() > 2:
		_check(spec[1].strip_edges() == "Hunter",
			"…watching the HUNTER class icon — a typo here watches nothing")
		_check(int(spec[2]) == 1, "…granting +1 ATK")
	# The trigger reads a CLASS, so the parser must accept both storage forms.
	_check(lok.has_class("Hunter"), "Lok'delar itself carries the Hunter icon")
	var krol := db.get_def("azeroth_331") as CardDef
	if krol != null:
		_check(krol.has_class("Hunter") and krol.has_class("Warrior"),
			"multi-class abbrevs parse (Krol Blade HuPaRoWa is Hunter AND Warrior)")
		_check(not krol.has_class("Mage"), "…and exclude classes it doesn't carry")

func _test_wing_clip_recipe() -> void:
	# Wing Clip is a rider on a generic damage effect plus a mute token, so every
	# part fails SILENTLY if mistyped: a missing `cannot_attack_source` leaves a
	# 1-cost ping, and the wrong rider name would apply a TOTAL attack lock
	# instead of the partial one the card prints.
	var db := _make_db()
	var wc := db.get_def("dark_portal_42") as CardDef
	_check(wc != null, "dark_portal_42 (Wing Clip) resolves in the database")
	if wc == null:
		return
	_check(wc.card_type == "Ability" and wc.is_instant,
		"Wing Clip is an INSTANT Ability — it interrupts a pending proposal")
	_check(wc.cost == 1, "Wing Clip costs 1")
	_check(wc.has_class("Hunter"), "…carrying the Hunter icon")
	var seg := PackedStringArray()
	for entry in wc.effects.split("|"):
		var parts := entry.strip_edges().split(":")
		if parts[0].strip_edges() == "deal_damage_to_target":
			seg = parts
	_check(seg.size() > 3, "…as a damage effect WITH a rider field")
	if seg.size() > 3:
		_check(int(seg[1]) == 1, "…1 damage")
		_check(seg[2].strip_edges() == "melee",
			"…MELEE, so Aspect of the Hawk does not boost it")
		_check(seg[3].strip_edges() == "cannot_attack_source",
			"…and the PARTIAL lock, not the total `cannot_attack`")
	_check(wc.mute_when == "no_combat_proposal",
		"…muted outside a window with a combat proposal on the chain")

func _test_cyclone_recipe() -> void:
	# Cyclone's two new engine keys are only ever exercised by the scenario
	# suite through a MockDB const, so a typo in the CSV row itself would be
	# completely silent — a 1-cost attachment that locks nothing, or one that
	# never counts down and therefore never lets go.
	var db := _make_db()
	var cyc := db.get_def("dark_portal_21") as CardDef
	_check(cyc != null, "dark_portal_21 (Cyclone) resolves in the database")
	if cyc == null:
		return
	_check(cyc.card_type == "Ability" and cyc.is_instant,
		"Cyclone is an INSTANT Ability — it is flashed in during a combat window")
	_check(cyc.cost == 1, "Cyclone costs 1")
	var segments: Array = []
	for entry in cyc.effects.split("|"):
		segments.append(entry.strip_edges().split(":")[0].strip_edges())
	_check("ongoing" in segments, "…is ongoing")
	var ap := StackResolver.attach_parts(cyc)
	_check("attach" in segments and ap.size() > 1 and ap[1] == "hero_or_ally",
		"…attaches to target hero OR ally, either party's")
	_check("attach_counters:wind:3" in cyc.effects,
		"…and puts THREE wind counters on itself as it attaches")
	_check("attached_cannot_attack" in segments, "…the host can't attack")
	_check("attached_cannot_protect" in segments, "…the host can't protect")
	_check(not ("attached_loses_powers" in segments),
		"…but the host does NOT lose its powers — that is Polymorph, not Cyclone")
	_check("turn_start_remove_counter_destroy:wind" in cyc.effects,
		"…and it removes one wind counter at its controller's ready step")
	_check(TurnManager.YOUR_TURN_TRIGGERS.has("turn_start_remove_counter_destroy"),
		"…the countdown is a YOUR-turn trigger, so it ticks once a round")


func _test_corruption_recipe() -> void:
	# Corruption is three segments, two of them Shadow Word: Pain's — so the
	# only thing a typo in this row would break is the one clause that is
	# actually new, and it would break it SILENTLY: an attachment that burns
	# every turn and then costs the host's controller nothing when it dies.
	var db := _make_db()
	var corr := db.get_def("azeroth_120") as CardDef
	_check(corr != null, "azeroth_120 (Corruption) resolves in the database")
	if corr == null:
		return
	_check(corr.card_type == "Ability" and corr.is_instant,
		"Corruption is an INSTANT Ability — its CSV type cell said plain Ability")
	_check(corr.cost == 2, "Corruption costs 2")
	var segments: Array = []
	for entry in corr.effects.split("|"):
		segments.append(entry.strip_edges().split(":")[0].strip_edges())
	_check("ongoing" in segments, "…is ongoing")
	var ap := StackResolver.attach_parts(corr)
	_check("attach" in segments and ap.size() > 1 and ap[1] == "hero_or_ally",
		"…attaches to target hero OR ally, either party's")
	_check("attached_damage_turn_start:1:shadow" in corr.effects,
		"…burns the host for 1 SHADOW at its controller's turn start")
	_check(TurnManager.YOUR_TURN_TRIGGERS.has("attached_damage_turn_start"),
		"…that burn is a YOUR-turn trigger, so it ticks once a round")
	_check("attached_destroyed_discard:1" in corr.effects,
		"…and the host's destruction costs ITS controller one card")


func _test_edgemasters_handguards_recipe() -> void:
	# Edgemaster's Handguards is PURE CSV on top of Margaret Fowl's strike-cost
	# aura, so every part of it fails SILENTLY if mistyped: a wrong slot makes it
	# fight for Head or Chest, a missing DEF makes it a non-shielder, and a wrong
	# sign or a stray OPPOSING value would tax the wielder instead of discounting.
	var db := _make_db()
	var ed := db.get_def("azeroth_286") as CardDef
	_check(ed != null, "azeroth_286 (Edgemaster's Handguards) resolves in the database")
	if ed == null:
		return
	_check(ed.card_type == "Equipment" and ed.cost == 3,
		"Edgemaster's Handguards is a 3-cost Equipment")
	var info: Dictionary = StackResolver._equipment_info(ed)
	_check(info.get("slot", "") == "hands",
		"…in the HANDS slot — its own slot, shared with nothing shipped")
	_check(int(info.get("def", -1)) == 1, "…with DEF 1")
	_check(int(info.get("capacity", 0)) == 1, "…Hands (1), the default capacity")
	# Despite the slot's NAME it is armor, not an Off-Hand or a weapon, so it
	# costs ZERO hands in the rule 406 wielding model and never conflicts with a
	# Two-Handed weapon.
	_check(StackResolver.equipment_hand_cost(ed) == 0,
		"…costing 0 hands, so a Two-Handed weapon still fits")
	var seg := ""
	for s2 in ed.effects.split("|"):
		if s2.begins_with("strike_cost_mod:"):
			seg = s2
	_check(seg == "strike_cost_mod:-1:0",
		"…and carrying strike_cost_mod:-1:0 — a discount for US, no tax on THEM (got '%s')" % seg)
	_check(ed.card_subtype == "Mail", "…printed Armor - Mail")
	_check(ed.rarity == "Uncommon", "…Uncommon")
	for cls in ["Hunter", "Paladin", "Shaman", "Warrior"]:
		_check(ed.has_class(cls), "…legal for %s" % cls)
	for cls in ["Druid", "Mage", "Priest", "Rogue", "Warlock"]:
		_check(not ed.has_class(cls), "…NOT legal for %s" % cls)


func _test_sky_hunter_swift_boots_recipe() -> void:
	# Sky-Hunter Swift Boots is entirely CSV — there is no engine code to fail,
	# so EVERY part of it fails silently if mistyped. The keyword is the one that
	# matters: drop it and the card is a plain 3-cost DEF 2 boot with nothing
	# whatsoever to notice, and the slot would quietly fight Head or Chest.
	var db := _make_db()
	var sb := db.get_def("outland_204") as CardDef
	_check(sb != null, "outland_204 (Sky-Hunter Swift Boots) resolves in the database")
	if sb == null:
		return
	_check(sb.card_type == "Equipment" and sb.cost == 3,
		"Sky-Hunter Swift Boots is a 3-cost Equipment")
	var info: Dictionary = StackResolver._equipment_info(sb)
	_check(info.get("slot", "") == "feet",
		"…in the FEET slot, shared with Pads of the Dread Wolf and Moonstrider Boots")
	_check(int(info.get("def", -1)) == 2,
		"…with DEF 2 — a real shielder at the prevention point, and an unanswerable one")
	_check(int(info.get("capacity", 0)) == 1, "…Feet (1), the default capacity")
	_check(StackResolver.equipment_hand_cost(sb) == 0,
		"…costing 0 hands (it is armor), so a Two-Handed weapon still fits")
	_check("untargetable" in sb.keywords,
		"…and carrying the UNTARGETABLE keyword — the whole card, and silent if dropped")
	_check(sb.effects.strip_edges() == "equipment:feet:2",
		"…with no effects segment beyond the equipment one (got '%s')" % sb.effects)
	_check(sb.card_subtype == "Mail", "…printed Armor - Mail")
	_check(sb.rarity == "Uncommon", "…Uncommon")
	for cls in ["Hunter", "Shaman"]:
		_check(sb.has_class(cls), "…legal for %s" % cls)
	for cls in ["Druid", "Mage", "Paladin", "Priest", "Rogue", "Warlock", "Warrior"]:
		_check(not sb.has_class(cls), "…NOT legal for %s" % cls)


func _test_warpwood_binding_recipe() -> void:
	# Warpwood Binding is pure CSV on Edgemaster's aura plus one new field, and
	# the FILTER is what fails silently: drop it and the card quietly becomes a
	# strictly better Edgemaster's, discounting Melee strikes it should not touch.
	var db := _make_db()
	var wb := db.get_def("outland_207") as CardDef
	_check(wb != null, "outland_207 (Warpwood Binding) resolves in the database")
	if wb == null:
		return
	_check(wb.card_type == "Equipment" and wb.cost == 2,
		"Warpwood Binding is a 2-cost Equipment")
	var info: Dictionary = StackResolver._equipment_info(wb)
	_check(info.get("slot", "") == "waist",
		"…in the WAIST slot, shared with Mugger's Belt")
	_check(int(info.get("def", -1)) == 1, "…with DEF 1")
	_check(int(info.get("capacity", 0)) == 1, "…Waist (1), the default capacity")
	_check(StackResolver.equipment_hand_cost(wb) == 0,
		"…costing 0 hands (it is armor), so a Two-Handed weapon still fits")
	var seg := ""
	for s2 in wb.effects.split("|"):
		if s2.begins_with("strike_cost_mod:"):
			seg = s2
	_check(seg == "strike_cost_mod:-1:0:Ranged",
		"…and carrying strike_cost_mod:-1:0:Ranged — a RANGED-only discount for US, no tax on THEM (got '%s')" % seg)
	_check(wb.card_subtype == "Mail", "…printed Armor - Mail")
	_check(wb.rarity == "Rare", "…Rare")
	_check(wb.has_class("Hunter"), "…legal for Hunter")
	for cls in ["Druid", "Mage", "Paladin", "Priest", "Rogue", "Shaman", "Warlock", "Warrior"]:
		_check(not wb.has_class(cls), "…NOT legal for %s" % cls)


func _test_deathdealer_breastplate_recipe() -> void:
	# Pure CSV on Eye of Rend's aura, so the AMOUNT is what fails silently: a
	# mistyped bonus leaves a 5-cost DEF 1 chestpiece that boosts nothing, and a
	# wrong slot would fight for Head instead of Chest.
	var db := _make_db()
	var dd := db.get_def("azeroth_283") as CardDef
	_check(dd != null, "azeroth_283 (Deathdealer Breastplate) resolves in the database")
	if dd == null:
		return
	_check(dd.card_type == "Equipment" and dd.cost == 5,
		"Deathdealer Breastplate is a 5-cost Equipment")
	var info: Dictionary = StackResolver._equipment_info(dd)
	_check(info.get("slot", "") == "chest",
		"…in the CHEST slot, which it shares with Truesilver Breastplate")
	_check(int(info.get("def", -1)) == 1, "…with DEF 1")
	_check(int(info.get("capacity", 0)) == 1, "…Chest (1), the default capacity")
	# It is armor, not an Off-Hand or a weapon, so it costs no hands (406).
	_check(StackResolver.equipment_hand_cost(dd) == 0, "…costing 0 hands")
	_check(StackResolver._effect_flag_arg(dd, "weapon_atk_bonus") == "2",
		"…granting +2 ATK — the argument a typo would silently blank")
	_check(dd.card_subtype == "Mail", "…printed Armor - Mail")
	_check(dd.rarity == "Rare", "…Rare (blue set symbol, unlike the green Handguards)")
	for cls in ["Hunter", "Paladin", "Shaman", "Warrior"]:
		_check(dd.has_class(cls), "…legal for %s" % cls)
	for cls in ["Druid", "Mage", "Priest", "Rogue", "Warlock"]:
		_check(not dd.has_class(cls), "…NOT legal for %s" % cls)

	# Head vs Chest: Eye of Rend and the Breastplate are DIFFERENT slots, so a
	# board may run both and the two grants add. Pinned here because "the other
	# +ATK armor" is exactly the card someone would assume conflicts.
	var eye := db.get_def("azeroth_288") as CardDef
	if eye != null:
		var e_info: Dictionary = StackResolver._equipment_info(eye)
		_check(e_info.get("slot", "") != info.get("slot", ""),
			"…and Eye of Rend sits in a DIFFERENT slot, so the two coexist")


func _test_stronghold_gauntlets_recipe() -> void:
	# Half the card is pure CSV (Eye of Rend's aura) and the other half is a bare
	# flag with no argument, which is the one that fails SILENTLY: a mistyped
	# `weapon_untargetable_by_opponents` leaves a 3-cost DEF 1 glove that boosts
	# ATK and protects nothing, with no symptom to fail on.
	var db := _make_db()
	var sg := db.get_def("azeroth_300") as CardDef
	_check(sg != null, "azeroth_300 (Stronghold Gauntlets) resolves in the database")
	if sg == null:
		return
	_check(sg.card_type == "Equipment" and sg.cost == 3,
		"Stronghold Gauntlets is a 3-cost Equipment")
	var info: Dictionary = StackResolver._equipment_info(sg)
	_check(info.get("slot", "") == "hands",
		"…in the HANDS slot, which it shares with Edgemaster's Handguards")
	_check(int(info.get("def", -1)) == 1, "…with DEF 1")
	_check(int(info.get("capacity", 0)) == 1, "…Hands (1), the default capacity")
	# Armor, not an Off-Hand or a weapon, so it costs no hands (406) and
	# coexists with a Two-Handed weapon.
	_check(StackResolver.equipment_hand_cost(sg) == 0, "…costing 0 hands")
	_check(StackResolver._effect_flag_arg(sg, "weapon_atk_bonus") == "1",
		"…granting +1 ATK — the argument a typo would silently blank")
	_check(StackResolver._has_effect_flag(sg, "weapon_untargetable_by_opponents"),
		"…and the scoped targeting lock, the half that fails silently")
	# NOT the Untargetable keyword: that one is absolute and would block the
	# controller's own Windfury Weapon / Rockbiter Weapon attachments too.
	_check(not ("untargetable" in sg.keywords),
		"…and NOT the absolute Untargetable keyword")
	_check(sg.card_subtype == "Plate", "…printed Armor - Plate")
	_check(sg.rarity == "Epic", "…Epic (purple set symbol)")
	for cls in ["Paladin", "Warrior"]:
		_check(sg.has_class(cls), "…legal for %s" % cls)
	for cls in ["Druid", "Hunter", "Mage", "Priest", "Rogue", "Shaman", "Warlock"]:
		_check(not sg.has_class(cls), "…NOT legal for %s" % cls)


func _test_herods_shoulder_recipe() -> void:
	# Pure CSV on the new on_enter:search_deck_to_top key — a typo in the
	# CARD_TYPE argument would silently leave an enter-play trigger that opens
	# for nobody (get_deck_search_to_top_candidates would never match anything).
	var db := _make_db()
	var hs := db.get_def("azeroth_293") as CardDef
	_check(hs != null, "azeroth_293 (Herod's Shoulder) resolves in the database")
	if hs == null:
		return
	_check(hs.card_type == "Equipment" and hs.cost == 3,
		"Herod's Shoulder is a 3-cost Equipment")
	var info: Dictionary = StackResolver._equipment_info(hs)
	_check(info.get("slot", "") == "shoulder", "…in the SHOULDER slot")
	_check(int(info.get("def", -1)) == 1, "…with DEF 1")
	_check(int(info.get("capacity", 0)) == 1, "…Shoulder (1), the default capacity")
	_check(StackResolver.get_enter_play_deck_search_type(hs) == "Weapon",
		"…on_enter search targets Weapon cards — the argument a typo would silently blank")
	_check(hs.card_subtype == "Mail", "…printed Armor - Mail")
	_check(hs.rarity == "Rare", "…Rare")
	for cls in ["Hunter", "Paladin", "Shaman", "Warrior"]:
		_check(hs.has_class(cls), "…legal for %s" % cls)
	for cls in ["Druid", "Mage", "Priest", "Rogue", "Warlock"]:
		_check(not hs.has_class(cls), "…NOT legal for %s" % cls)


# Goldenmoon (dark_portal_165). Pure CSV on the data side — the engine reads one
# effects key off the board — so a typo here is COMPLETELY SILENT: the ally still
# lands as a vanilla elusive 2/2 and the pet cap simply never moves, with nothing
# to fail on. Hence pinned against the REAL database.
func _test_goldenmoon_recipe() -> void:
	var db := _make_db()
	var gm := db.get_def("dark_portal_165") as CardDef
	_check(gm != null, "dark_portal_165 (Goldenmoon) resolves in the database")
	if gm == null:
		return
	_check(gm.card_type == "Ally" and gm.cost == 3, "Goldenmoon is a 3-cost Ally")
	_check(gm.printed_atk == 2 and gm.printed_health == 2, "…2 ATK / 2 health")
	_check(gm.alignment == "Alliance", "…Alliance")
	_check(gm.rarity == "Uncommon", "…Uncommon")
	_check(gm.keywords.has("elusive"), "…and elusive")
	_check(Array(gm.effects.split("|")).has("pet_capacity_bonus_distinct_names:1"),
		"…granting exactly ONE additional Pet while your Pets have different names")
	# She is NOT a Pet herself — she would otherwise eat the slot she grants.
	_check(gm.card_subtype != "Pet", "…and is not herself a Pet")


# Nature of the Beast (dark_portal_24, 1, Ability -- Feral, Druid, Uncommon):
# "Ongoing: Your hero has +1 ATK while attacking in bear or cat form." --
# Predatory Strikes' hero_atk_while_attacking_in_form recipe verbatim at +1
# instead of +2, and plain "Feral" rather than "Feral Talent" (no rule 100.2c
# spec restriction here) -- pure CSV, no engine code. Pinned against the real
# database because a typo in the FORMS list or the amount is completely
# silent: the card would land and grant nothing, or grant the wrong amount.
func _test_nature_of_the_beast_recipe() -> void:
	var db := _make_db()
	var notb := db.get_def("dark_portal_24") as CardDef
	_check(notb != null, "dark_portal_24 (Nature of the Beast) resolves in the database")
	if notb == null:
		return
	_check(notb.card_type == "Ability" and notb.cost == 1,
		"Nature of the Beast is a 1-cost Ability")
	_check(notb.rarity == "Uncommon", "...Uncommon")
	_check(notb.tags == "Feral", "...plain Feral, NOT Feral Talent (no 100.2c gate)")
	var parts := Array(notb.effects.split("|"))
	_check(parts.has("ongoing"), "...ongoing")
	_check(parts.has("hero_atk_while_attacking_in_form:bear+cat:1"),
		"...+1 ATK while attacking, gated on bear OR cat form")


func _test_refugees_quandary_recipe() -> void:
	var db := _make_db()
	var rq := db.get_def("dark_portal_295") as CardDef
	_check(rq != null, "dark_portal_295 (A Refugee's Quandary) resolves in the database")
	if rq == null:
		return
	_check(rq.cost == 3 and rq.card_type == "Quest",
		"A Refugee's Quandary is a 3-cost Quest")
	var segs := Array(rq.effects.split("|"))
	# Pinned because EVERY segment here fails SILENTLY if mistyped: an unknown
	# qmode key is skipped by _run_quest_mode_queue's match, leaving a reward
	# mode that is offered and does nothing, with nothing to fail on.
	_check("qmode:ready_equipment" in segs,
		"A Refugee's Quandary carries the ready_equipment reward mode")
	_check("qmode:draw:1" in segs, "…and the draw mode")
	_check(StackResolver.is_choice_quest_def(rq),
		"…so it opens the 'choose one' reward choice")
	_check(StackResolver.quest_choice_both_race(rq) == "Gnome",
		"…with a Gnome hero unlocking 'choose both'")
	# "During your turn" is the 701.1 turn gate.
	_check(StackResolver.requires_turn_player(rq),
		"A Refugee's Quandary is restricted to its controller's turn")
	# The ready reward is a CHOICE over the completer's own equipment, so it must
	# not be either of the two character-readying rewards next to it.
	_check(not ("ready_party_character" in segs)
			and not ("ready_unattacked_allies" in segs),
		"…and readies EQUIPMENT, not characters")
	# Alliance card, so a Horde hero can never run it (rule 100.2).
	_check(rq.alignment == "Alliance", "A Refugee's Quandary is Alliance")


func _test_waylay_recipe() -> void:
	var db := _make_db()
	var wl := db.get_def("azeroth_105") as CardDef
	_check(wl != null, "azeroth_105 (Waylay) resolves in the database")
	if wl == null:
		return
	_check(wl.cost == 2, "Waylay is a 2-cost card")
	# INSTANT speed is the card: aimed at a proposed attacker while its combat
	# proposal is on the chain, the exhaust fizzles the proposal at the 601.3
	# recheck. A plain Ability could never do that.
	_check(wl.is_instant, "…an INSTANT Ability, so it can interrupt a proposal")
	var segs := Array(wl.effects.split("|"))
	# Both segments fail SILENTLY if mistyped: an unknown effects segment is
	# simply skipped by the resolution dispatch, leaving either a 2-cost
	# do-nothing or an Exhaustion that quietly never kills.
	_check("exhaust_target:ally" in segs,
		"Waylay exhausts target ALLY (never a hero — not hero_or_ally)")
	_check("stealth_damage_target_health" in segs,
		"…and carries the stealth-gated damage rider")
	# It is a Combo card, which is what Premeditation searches for and what
	# Eviscerate eats — matched as a SUBSTRING of the tags column.
	_check("Combo" in wl.tags, "…and is a Combo card (Premeditation / Eviscerate)")
	# The damage names no type (408.3a: a non-combat packet has the types its
	# modifier specifies, and this one specifies none), so the rider must carry
	# no type argument that a future reader could mistake for one.
	_check(not ("stealth_damage_target_health:" in wl.effects),
		"…with no damage type — 408.3a leaves the packet untyped")


func _test_poison_recipes() -> void:
	var db := _make_db()
	var dp := db.get_def("azeroth_95") as CardDef
	var cp := db.get_def("azeroth_94") as CardDef
	_check(dp != null and cp != null,
		"azeroth_95 / 94 (Deadly Poison, Crippling Poison) resolve in the database")
	if dp == null or cp == null:
		return

	for pair in [[dp, "Deadly Poison"], [cp, "Crippling Poison"]]:
		var d := pair[0] as CardDef
		var n := String(pair[1])
		var segs := Array(d.effects.split("|"))
		_check(d.cost == 1, "%s costs 1" % n)
		# INSTANT speed: both CSV cells said plain `Ability` and were corrected.
		# It is the whole reason the attach condition is reachable at all — the
		# hero's combat damage lands at the conclusion, so a sorcery-speed card
		# could only ever be played a full phase later, and never inside the
		# combat window it was set up by.
		_check(d.is_instant, "...%s is an INSTANT Ability" % n)
		_check(StackResolver.is_ongoing_def(d), "...%s is ongoing (an attachment)" % n)
		_check("attach:hero_or_ally" in segs,
			"...%s attaches to a hero OR ally" % n)
		# The shared rider. Silent if mistyped: an unknown segment is skipped, and
		# the card would attach to ANY character with no condition at all.
		_check(StackResolver.attach_requires_combat_damaged_by_hero(d),
			"...%s carries the combat-damaged-by-your-hero rider" % n)
		# A Poison, not a Combo card — Premeditation and Eviscerate must not see it.
		_check("Poison" in d.tags, "...%s carries the Poison tag" % n)
		_check(not ("Combo" in d.tags), "...%s is NOT a Combo card" % n)

	# Deadly Poison's ongoing half is Fireball/Rend's key verbatim.
	_check("attached_damage_turn_start:2:nature" in Array(dp.effects.split("|")),
		"Deadly Poison burns 2 NATURE at the start of your turn")
	# Crippling Poison's is the new each-turn exhaust tax.
	_check("attached_exhaust_each_turn_unless_pay:3" in Array(cp.effects.split("|")),
		"Crippling Poison exhausts the host unless its controller pays 3")
	# The two ongoing halves must not be confused for one another.
	_check(not ("attached_damage_turn_start:2:nature" in Array(cp.effects.split("|"))),
		"...and Crippling Poison deals no damage")


# Expose Armor (azeroth_98) vs Eviscerate (azeroth_97). A matched pair sharing
# one additional cost, and everything that separates them fails SILENTLY if
# mistyped: a wrong effect key leaves a 2-cost do-nothing, a wrong cost tag makes
# the card unpayable, and an "Instant Ability" typo would turn a main-phase
# answer into a combat trick the card is not. So pin both against the REAL
# database, side by side.
func _test_expose_armor_recipe() -> void:
	var db := _make_db()
	var ea := db.get_def("azeroth_98") as CardDef
	var ev := db.get_def("azeroth_97") as CardDef
	_check(ea != null and ev != null,
		"azeroth_98 / 97 (Expose Armor, Eviscerate) resolve in the database")
	if ea == null or ev == null:
		return

	_check(ea.cost == 2, "Expose Armor costs 2")
	# SORCERY speed, unlike its twin. Eviscerate is flashed into a combat window
	# as a finisher; this is a main-phase answer to equipment, and "fixing" the
	# type cell to Instant Ability would silently make it something else.
	_check(not ea.is_instant, "...and is a plain Ability (NOT Instant)")
	_check(ev.is_instant, "...where Eviscerate IS an Instant Ability")

	# The payoff: the removed count buys TARGETS, not damage.
	_check(StackResolver.destroy_targets_per_cost_kind(ea) == "armor",
		"Expose Armor destroys X target ARMOR")
	_check(StackResolver.damage_per_cost_removed(ea) == 0,
		"...and carries no damage rider (that is Eviscerate's half)")
	_check(StackResolver.damage_per_cost_removed(ev) == 1,
		"...while Eviscerate still scales its damage")
	_check(StackResolver.destroy_target_kind(ea) == "",
		"...and it is NOT a single-target destroy_target card")

	# The cost half is Eviscerate's verbatim - same tag, same ceiling.
	var ea_spec := StackResolver.play_cost_rfg_graveyard_spec(ea)
	var ev_spec := StackResolver.play_cost_rfg_graveyard_spec(ev)
	_check(not ea_spec.is_empty(), "Expose Armor carries the graveyard cost")
	_check(String(ea_spec.get("tag", "")) == "Combo", "...paid in Combo cards")
	_check(int(ea_spec.get("max", 0)) == 5, "...up to five of them")
	_check(ea_spec == ev_spec, "...the identical spec to Eviscerate's")

	# A Finishing Move is NOT a Combo card, which is what stops either of the
	# pair feeding itself out of the graveyard.
	for pair in [[ea, "Expose Armor"], [ev, "Eviscerate"]]:
		var d := pair[0] as CardDef
		var n := String(pair[1])
		_check("Finishing Move" in d.tags, "%s is a Finishing Move" % n)
		_check(not ("Combo" in d.tags), "...%s is NOT itself a Combo card" % n)


# Seva Shadowdancer (azeroth_216) plus the `heal_source:self` set. Pinned
# against the REAL database because BOTH halves fail SILENTLY if mistyped: a
# wrong AMOUNT token turns her free X into a flat 0 heal, and a missing or
# misspelled `heal_source` rider silently hands the heal to the controller's
# HERO instead of to the card — which is invisible until Hide of the Wild is in
# play and adds a point of healing that should not be there.
func _test_seva_and_heal_source_recipes() -> void:
	var db := _make_db()
	var seva := db.get_def("azeroth_216") as CardDef
	_check(seva != null, "azeroth_216 (Seva Shadowdancer) resolves in the database")
	if seva == null:
		return
	_check(seva.card_type == "Ally" and seva.cost == 3,
		"Seva Shadowdancer is a 3-cost Ally")
	_check(seva.printed_atk == 2 and seva.printed_health == 1, "...2 ATK / 1 health")
	_check("elusive" in seva.keywords, "...Elusive")
	var ap := StackResolver._ally_activated_power(seva)
	_check(bool(ap.get("cost_x", false)), "...the power's COST is X")
	_check(StackResolver.power_x_is_free(ap),
		"...and X is FREELY chosen (AMOUNT is the literal X), not derived from the target")
	_check(StackResolver.power_heal_amount(ap, 4) == 4,
		"...so the heal amount IS the announced X")
	_check(ap.get("effect", "") == "heal_target"
			and ap.get("targets", "") == "hero_or_ally",
		"...heal_target on the hero_or_ally pool")
	_check(not StackResolver.power_has_extra_cost(ap.get("extra_cost", ""), "no_activate"),
		"...keeps the [Activate] tap symbol — once per ready")

	# SELF-sourced heals: the card's printed text names the CARD as the healer.
	var state := GameState.new()
	for id in ["azeroth_216", "azeroth_183", "azeroth_234", "azeroth_194",
			"azeroth_218", "dark_portal_230"]:
		var d := db.get_def(id) as CardDef
		_check(d != null and StackResolver.heal_source_id(d, state, "src", "p1") == "src",
			"%s heals as ITSELF (heal_source:self)" % id)
	# HERO-sourced heals: "your hero heals ..." — the DEFAULT, so these must NOT
	# carry the rider. (heal_source_id's hero lookup needs a real board, which a
	# recipe test has no business building; the rider's absence is the fact.)
	for id in ["azeroth_22", "azeroth_78", "azeroth_79", "azeroth_84",
			"azeroth_112", "azeroth_323"]:
		var d2 := db.get_def(id) as CardDef
		_check(d2 != null and not ("heal_source:self" in d2.effects),
			"%s heals as the controller's HERO (no rider — the default)" % id)


func _test_forbidden_knowledge_recipe() -> void:
	# Forbidden Knowledge is pure CSV on top of two engine keys, and BOTH fail
	# silently if mistyped: without `rfg_own_deck` it is an 8-cost ongoing that
	# removes nothing, and without `draw_replace_from_rfg` it removes your whole
	# deck and hands you no way to get any of it back — which loses the game.
	var db := _make_db()
	var fk := db.get_def("azeroth_124") as CardDef
	_check(fk != null, "azeroth_124 (Forbidden Knowledge) resolves in the database")
	if fk == null:
		return
	_check(fk.card_type == "Ability" and not fk.is_instant,
		"Forbidden Knowledge is a plain (sorcery-speed) Ability")
	_check(fk.cost == 8, "…costs 8")
	var segments: Array = []
	for entry in fk.effects.split("|"):
		segments.append(entry.strip_edges().split(":")[0].strip_edges())
	_check("ongoing" in segments, "…is ongoing, so the replacement stays in play")
	_check("rfg_own_deck" in segments, "…removes your deck from the game on resolution")
	_check(GameLogic.has_draw_replacer(fk),
		"…and replaces your draws — the key GameLogic.draw_one reads")


func _test_curse_of_agony_recipe() -> void:
	# Pure CSV on the data side: a typo in the key, the counter name or the
	# damage type is completely silent — the attachment lands and never burns.
	var db := _make_db()
	var coa := db.get_def("azeroth_121") as CardDef
	_check(coa != null, "azeroth_121 (Curse of Agony) resolves in the database")
	if coa == null:
		return
	_check(coa.card_type == "Ability" and coa.is_instant,
		"Curse of Agony is an INSTANT Ability (the CSV type cell was corrected)")
	_check(coa.cost == 5, "…costs 5")
	_check(coa.effects.find("attach:hero_or_ally") != -1, "…attaches to a hero or ally")
	_check(coa.effects.find("attached_damage_turn_start_escalating:agony:1:shadow") != -1,
		"…and escalates with agony counters, 1 shadow each")


func _test_kayleitha_recipe() -> void:
	# Kayleitha is pure CSV on top of one engine key, and it fails SILENTLY if
	# mistyped: the flip would resolve, cost 2, be spent for the game, and grant
	# nothing at all — with no error anywhere to notice.
	var db := _make_db()
	var kay := db.get_def("azeroth_11") as CardDef
	_check(kay != null, "azeroth_11 (Kayleitha) resolves in the database")
	if kay == null:
		return
	_check(kay.card_type == "Hero", "Kayleitha is a Hero card")
	_check(kay.printed_health == 27, "...27 health")
	_check(kay.cost == 2, "...the flip costs 2")
	var segments: Array = []
	for entry in kay.effects.split("|"):
		segments.append(entry.strip_edges().split(":")[0].strip_edges())
	_check("hero_prevent_combat_damage_if_stealthed" in segments,
		"...and grants the stealth-gated combat shield")
	# The power is NOT turn-restricted: instant speed is what makes it worth
	# holding for the opponent's attack window, so a stray require_turn_player
	# would quietly gut the card.
	_check(not ("require_turn_player" in segments),
		"...with no turn restriction — it is flipped on the OPPONENT's turn")


# Shiv (dark_portal_87): "Your hero deals 1 melee damage to target hero or ally.
# That damage counts as combat damage."
#
# Pinned against the REAL database because the second sentence is a BARE rider:
# a typo leaves a perfectly working 1-damage ping that quietly stops being
# combat damage, so the Poison pair simply never finds a host and nothing fails.
# The SORCERY speed is pinned in the other direction, as for Holy Light: the
# printed type line really does say "Ability", so "fixing" it to Instant would
# turn a main-phase setup card into a combat trick it is not.
func _test_shiv_recipe() -> void:
	var db := _make_db()
	var shiv := db.get_def("dark_portal_87") as CardDef
	_check(shiv != null, "dark_portal_87 (Shiv) resolves")
	if shiv == null:
		return
	_check(shiv.cost == 1, "Shiv costs 1")
	_check(shiv.card_type == "Ability" and not shiv.is_instant,
		"...is a plain (sorcery-speed) Ability, NOT an Instant")
	_check("Combo" in shiv.tags, "...carries the Combo tag (Premeditation/Eviscerate)")
	_check(shiv.has_class("Rogue"), "...is a Rogue card")
	var segs := shiv.effects.split("|")
	_check("deal_damage_to_target:1:melee" in segs,
		"...deals 1 MELEE damage to a target")
	_check("counts_as_combat_damage" in segs,
		"...and carries the counts_as_combat_damage rider")


# Moonstrider Boots (outland_201) — "(1), [Activate] -> Your hero has stealth
# this turn." The grant is Warrax's `hero_grant_keyword` Buff reached from an
# equipment power, so the KEYWORD rides the DMG_TYPE slot (field 4) and a typo
# there is COMPLETELY SILENT: the arm grants nothing and the boots are a vanilla
# 2-cost DEF 1 with nothing to fail on. Pin it against the real database.

func _test_predatory_gloves_recipe() -> void:
	var db := _make_db()
	var pg := db.get_def("outland_203") as CardDef
	_check(pg != null, "outland_203 (Predatory Gloves) resolves in the database")
	if pg == null:
		return
	var segs := Array(pg.effects.split("|"))
	_check(pg.card_type == "Equipment", "Predatory Gloves is Equipment (304)")
	_check(pg.cost == 3, "…costing 3")
	_check(segs.has("equipment:hands:1"),
		"…in the Hands slot at DEF 1 — the same slot as Edgemaster's Handguards / Stronghold Gauntlets")
	# The whole card. The trigger key fails SILENTLY if mistyped: the gloves
	# would still enter play as a vanilla DEF 1 armor with nothing to fail on.
	_check(segs.has("on_enter:discard_opponent_draw:1:1"),
		"…with the enter-play 'opponent discards 1, you draw 1' trigger")
	var has_strike := false
	for seg in segs:
		if String(seg).begins_with("strike_cost:"):
			has_strike = true
	_check(not has_strike, "…and is armor, not a weapon: no strike_cost")
	_check(pg.has_class("Druid") and pg.has_class("Rogue"),
		"…restricted to Druid / Rogue (100.2a)")

func _test_moonstrider_boots_recipe() -> void:
	var db := _make_db()
	var mb := db.get_def("outland_201") as CardDef
	_check(mb != null, "outland_201 (Moonstrider Boots) resolves in the database")
	if mb == null:
		return
	var segs := Array(mb.effects.split("|"))
	_check(mb.card_type == "Equipment", "Moonstrider Boots is Equipment (304)")
	_check(mb.cost == 2, "…costing 2")
	_check(segs.has("equipment:feet:1"),
		"…in the Feet slot at DEF 1 — the same slot as Pads of the Dread Wolf")
	_check(segs.has("activated_power:1:hero_grant_keyword:0:stealth"),
		"…with a (1) [Activate] power granting the hero STEALTH this turn")
	# No no_activate: the printed cost carries the tap symbol, so the boots
	# exhaust and the grant is once per ready. Losing that token would make it
	# free and repeatable at every priority window.
	var has_no_activate := false
	var has_strike := false
	var has_break := false
	for seg in segs:
		if String(seg).contains("no_activate"):
			has_no_activate = true
		if String(seg).begins_with("strike_cost:"):
			has_strike = true
		if String(seg).strip_edges() == "destroy_self_on_hero_damage":
			has_break = true
	_check(not has_no_activate, "…keeping the [Activate] tap symbol (no no_activate)")
	_check(not has_strike, "…and is armor, not a weapon: no strike_cost")
	# THE CARD: unlike Stealth (azeroth_103) there is NO break clause, so
	# connecting with the hero costs nothing and the boots come back next ready.
	# A stray flag here would quietly turn them into a one-shot.
	_check(not has_break, "…and has NO destroy_self_on_hero_damage break clause")
	_check(mb.has_class("Druid") and mb.has_class("Rogue"),
		"…restricted to Druid / Rogue (100.2a)")


# Erytheis (outland_156), pinned against the REAL database. The effects key is
# what routes her into the targeted death-trigger queue; a typo would leave a
# vanilla 1/1 whose death does nothing, with no gate anywhere to fail on. The
# AMOUNT and the DMG_TYPE are separate silent failures (int("") is 0, and an
# empty type is simply untyped damage). The key is also one character from
# Vexra Darkfall's `deal_damage_hero_per_hand`, which has a HERO-ONLY pool, so
# the two are asserted distinct.
func _test_erytheis_recipe() -> void:
	var db := _make_db()
	var ery := db.get_def("outland_156") as CardDef
	_check(ery != null, "outland_156 (Erytheis) resolves in the database")
	if ery == null:
		return
	_check(ery.card_type == "Ally" and not ery.is_instant,
		"Erytheis is a plain (non-Instant) Ally")
	_check(ery.cost == 1 and ery.printed_atk == 1 and ery.printed_health == 1,
		"Erytheis is a 1-cost 1/1")
	_check(ery.effects.find("on_destroyed:deal_damage_to_target:1:arcane") != -1,
		"...carries the hero-or-ally death burn, amount 1, arcane")
	_check(ery.effects.find("deal_damage_hero_per_hand") == -1,
		"...and NOT Vexra Darkfall's hero-only per-hand key")


func _test_emerald_scale_greaves_recipe() -> void:
	# The power is the whole card, and every field of it fails SILENTLY: a
	# mistyped effect key leaves a 4-cost DEF 2 armor whose power resolves into
	# nothing, a missing `sacrifice_self` makes it a repeatable [Activate] ready
	# engine, and a wrong TARGETS kind would let it ready the OPPONENT's allies.
	var db := _make_db()
	var g := db.get_def("outland_196") as CardDef
	_check(g != null, "outland_196 (Emerald-Scale Greaves) resolves in the database")
	if g == null:
		return
	_check(g.card_type == "Equipment" and g.cost == 4,
		"Emerald-Scale Greaves is a 4-cost Equipment")
	var info: Dictionary = StackResolver._equipment_info(g)
	_check(info.get("slot", "") == "legs",
		"…in the LEGS slot, shared with Devilsaur Leggings")
	_check(int(info.get("def", -1)) == 2,
		"…with DEF 2 — a real shielder at the prevention point (717.2c)")
	_check(int(info.get("capacity", 0)) == 1, "…Legs (1), the default capacity")
	_check(StackResolver.equipment_hand_cost(g) == 0,
		"…costing 0 hands (it is armor), so a Two-Handed weapon still fits")
	var ap: Dictionary = StackResolver._ally_activated_power(g)
	_check(not ap.is_empty(), "…carrying an activated power")
	_check(String(ap.get("effect", "")) == "ready_ally_target",
		"…whose effect is ready_ally_target (got '%s')" % ap.get("effect", ""))
	_check(String(ap.get("targets", "")) == "friendly_ally",
		"…aimed at a friendly_ally — the OPPONENT's allies are never legal")
	_check(StackResolver.power_resource_cost(ap, 0) == 2, "…for 2 resources")
	_check(StackResolver.power_has_extra_cost(String(ap.get("extra_cost", "")), "sacrifice_self"),
		"…paid additionally with sacrifice_self — no [Activate] tap symbol, and "
		+ "the destroy lands at ANNOUNCEMENT (707.1e), so it can't be answered")
	_check(not StackResolver.power_has_extra_cost(String(ap.get("extra_cost", "")), "no_activate"),
		"…and NOT no_activate, which sacrifice_self already implies")
	_check(g.card_subtype == "Mail", "…printed Armor - Mail")
	_check(g.rarity == "Rare", "…Rare")
	for cls in ["Hunter", "Shaman"]:
		_check(g.has_class(cls), "…legal for %s" % cls)
	for cls in ["Druid", "Mage", "Paladin", "Priest", "Rogue", "Warlock", "Warrior"]:
		_check(not g.has_class(cls), "…NOT legal for %s" % cls)


# Deck editor: re-serializing every shipped deck through deck_to_json must
# preserve everything the loader reads (hero, entries in order, AI, strategy,
# metadata). Not byte-identical: hand-edited files carry stale `_card_name`
# comments, stray whitespace and compact layouts, which a save normalizes.
# Our own output must be a fixed point, so a second save is a no-op diff.
func _test_editor_roundtrip_shipped_decks() -> void:
	print("-- editor round-trip of shipped decks --")
	var db := CardDatabase.new()
	db.load_all()
	for id in DeckManager.get_available_decks(true).all():
		var deck := DeckManager.load_deck_for_edit(id)
		_check(deck != null, "%s loads for edit" % id)
		if deck == null:
			continue
		var path := DeckLibrary.path_for(id, deck.source)
		var orig: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		var out := DeckManager.deck_to_json(deck, db)
		var again := DeckDefinition.from_dict(JSON.parse_string(out))
		var o := DeckDefinition.from_dict(orig)
		var same := o.hero_card_def_id == again.hero_card_def_id 			and o.display_name == again.display_name 			and o.recommended_ai_id == again.recommended_ai_id 			and o.strategy == again.strategy 			and JSON.stringify(o.metadata) == JSON.stringify(again.metadata) 			and o.card_entries.size() == again.card_entries.size()
		if same:
			for i in o.card_entries.size():
				same = same and o.card_entries[i].card_def_id == again.card_entries[i].card_def_id 					and o.card_entries[i].count == again.card_entries[i].count
		_check(same, "%s round-trips its content" % id)
		again.deck_id = id
		again.source = deck.source
		_check(DeckManager.deck_to_json(again, db) == out, "%s serialization is a fixed point" % id)


func _test_editor_save_rename_delete() -> void:
	print("-- editor save / save-as category / rename / delete --")
	var db := CardDatabase.new()
	db.load_all()
	var deck := DeckManager.new_deck("azeroth_8", "Zz Editor Test")
	deck.deck_id = DeckManager.slugify(deck.display_name)
	_check(deck.deck_id == "zz_editor_test", "slugify")
	deck.card_entries.append(DeckCardEntry.make("azeroth_351", 2))
	deck.card_entries.append(DeckCardEntry.make("not_a_real_card", 1))
	deck.file_has_bom = true
	_check(DeckManager.save_deck(deck, "ideas", db) == "", "save to ideas")
	_check(DeckManager.category_of("zz_editor_test") == "ideas", "listed in ideas")
	var back := DeckManager.load_deck_for_edit("zz_editor_test")
	_check(back.file_has_bom and back.card_entries.size() == 2, "BOM + entries survive")
	_check(back.card_entries[1].card_def_id == "not_a_real_card", "unknown card id kept")
	_check(DeckManager.save_deck(back, "battle_ready", db) == "", "save to battle_ready")
	_check(DeckManager.category_of("zz_editor_test") == "battle_ready"
		and not FileAccess.file_exists(DeckLibrary.path_for("zz_editor_test", "ideas")), "save to other category moves the file")
	_check(DeckManager.rename_deck("zz_editor_test", "Zz Editor Renamed", db) == "", "rename")
	_check(not DeckManager.deck_exists("zz_editor_test") and DeckManager.deck_exists("zz_editor_renamed"), "renamed file replaces old")
	_check(DeckManager.load_deck_for_edit("zz_editor_renamed").display_name == "Zz Editor Renamed", "rename updates display name")
	_check(DeckManager.delete_deck("zz_editor_renamed") == "", "delete")
	_check(not DeckManager.deck_exists("zz_editor_renamed"), "deleted deck gone")


# 100.2a: a neutral ally's class is a class ICON (every Pet), while a faction
# ally's class is flavor. Hootie (Hunter Pet) is illegal for Kayleitha (Rogue)
# and legal for Elendril (Hunter); Brigg (Horde "Orc Warrior") stays legal for
# a Rogue.
func _test_pet_class_icon() -> void:
	print("-- pet class icon (100.2a) --")
	var db := CardDatabase.new()
	db.load_all()
	var rogue := db.get_def("azeroth_11")
	var hunter: CardDef = null
	for d in db.get_all_defs():
		if d.card_type == "Hero" and d.card_class == "Hunter" and d.alignment != "Horde":
			hunter = d
			break
	var hootie := db.get_def("dark_portal_34")
	var brigg := db.get_def("azeroth_231")
	_check(not DeckManager.hero_legality_errors(hootie, rogue).is_empty(), "Hunter pet illegal for a Rogue hero")
	_check(hunter != null and DeckManager.hero_legality_errors(hootie, hunter).is_empty(), "Hunter pet legal for a Hunter hero")
	_check(DeckManager.hero_legality_errors(brigg, rogue).is_empty(), "faction ally's class column is flavor, not a restriction")


func _test_sort_entries() -> void:
	print("-- sort_entries ordering convention --")
	var db := CardDatabase.new()
	db.load_all()
	var deck := DeckManager.new_deck("azeroth_8")
	# Ally (Common 1), unknown id, Equipment, Ally (Rare 9), Quest, X-cost ability.
	for id in ["azeroth_231", "zz_unknown", "azeroth_331", "azeroth_267", "azeroth_351", "azeroth_32"]:
		deck.card_entries.append(DeckCardEntry.make(id, 1))
	DeckManager.sort_entries(deck, db)
	var ids: Array[String] = []
	for e in deck.card_entries:
		ids.append(e.card_def_id)
	_check(ids[0] == "azeroth_351" and ids[1] == "azeroth_331", "quest first, then equipment (got %s)" % [ids])
	_check(ids.find("azeroth_267") < ids.find("azeroth_231"), "Epic before Common in the last block")
	_check(ids[ids.size() - 1] == "zz_unknown", "unknown id sorts last")
	# Stability: sorting a sorted list changes nothing.
	var again := ids.duplicate()
	DeckManager.sort_entries(deck, db)
	var ids2: Array[String] = []
	for e in deck.card_entries:
		ids2.append(e.card_def_id)
	_check(ids2 == again, "sort is idempotent")
