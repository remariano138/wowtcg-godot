# Données de carte — totems et tokens

Extrait de `CLAUDE.md` (découpage du 2026-12-20, contenu **verbatim**).
Voir `docs/INDEX.md` pour la carte complète de la documentation.
Un renvoi « see the *X* section » se résout par la table « Où vit chaque
section » de `docs/INDEX.md`.

Les colonnes CSV et le contrat de consultation des recettes restent dans
`CLAUDE.md` § « Card data format ». Les recettes elles-mêmes sont dans
`docs/reference/effects.md`.

---

### Totems are ally cards in EVERY zone (rule 305.3a)

"Totems are ability allies and count as both **in all zones**" — the rulebook's
own worked example is Resurrection, i.e. Finkle Einhorn / Ancestral Spirit's
effect verbatim. A Totem's printed `card_type` is `Ability` / `Instant Ability`,
so a bare `card_type == "Ally"` test silently misses it.
**`StackResolver.is_ally_card_def(def)` is the one predicate** for "is this an
ally CARD" — `card_type == "Ally"` OR `is_totem_def`. It backs the `Ally` type
filter in `get_graveyard_search_candidates` (Finkle Einhorn, Ancestral Spirit,
Battle of Darrowshire, Cannibalize, Ophelia's `graveyard_ally` pool, The Missing
Diplomat's deck search), `get_recomb_candidates`, and Augustus' `rfg_allies`
cost count/payment. Reanimation needs no special routing: `_bring_ally_into_play`
already puts the card in the ally_row, sets `just_summoned` and fires the
opposing-ally-enter watchers, and the "totems can't attack" gate reads
`is_totem_def` live in `get_legal_attackers` / `_can_propose_combat`.
**Do NOT use it for in-play scans** — there, "an ally in your party" is the
controller's **ally_row read live**, which includes totems by construction
(`atk_per_damage_party`, `_party_size_buff`, `party_health_aura`). Test a
RECIPIENT by zone (`inst.zone_id == inst.controller + "_ally_row"`), never by
`card_type`, or the check silently drops totems — the bug `party_health_aura`
had. Tests: `_test_totem_is_an_ally_card_in_the_graveyard`, `sc41-a2`.

### Tokens (`data/tokens.csv`)

Cards created by an effect rather than dealt from a deck (Mya's Mechanical
Dragonling, Tooga's Quest's Tooga). They live in their **own CSV** with the
same columns as `cards.csv`, and are loaded into the **same `CardDatabase`** —
every lookup in the engine, renderer and AI resolves a card by id, so tokens
must share the database. `CardDatabase.load_all()` loads both files and is the
only thing call sites should use (`load_csv(path, as_tokens)` is its plumbing);
defs from `tokens.csv` get `CardDef.is_token = true`.

- **Ids** are `token_<slug>` (no collector number). Instances are minted at
  runtime as `<controller>_token_<n>` off `GameState.token_counter`.
- **Not deckable** — `DeckManager.authorize_deck_def` rejects any `is_token`
  def alongside the rule 100.1 hero check. Without that gate a token would look
  legal in a deck list purely because it resolves in the database.
- **A token ceases to exist when it leaves play.** The redirect lives in
  `GameLogic.move_card`: ANY play → non-play move of a card with
  `CardInstance.is_token` goes to the owner's RFG zone instead. One branch
  covers destroy, bounce (Withdraw), discard and every future removal by
  construction, and no token can ever reach a graveyard for recursion
  (Ophelia, Augustus) to find. It changes only the DESTINATION — `destroy_card`
  still emits `card_destroyed` first, so `on_destroyed` triggers and "when an
  ally is destroyed" watchers see a token exactly as a real card.
  See `data/rules_deviations.md` "Tokens".
- **Renderer:** a token has never been in a zone, so no CardNode exists for it —
  `playtest.gd`'s `card_moved` handler spawns one as it enters the ally_row
  (same pattern as the drawn-card branch). Art of any resolution renders at card
  size for free: `CardNode`'s TextureRect is a fixed 75×105 with
  `STRETCH_SCALE` + `EXPAND_IGNORE_SIZE`, so the source pixel size is ignored.
  Aspect ratio is NOT preserved — a source far off 5:7 would be stretched.
- Adding a token: drop the art in `assets/cards/tokens/`, add a row to
  `data/tokens.csv` (`engine_status=implemented`, `image_path` set), and run the
  Godot importer once so the image has a `.import` file — `load()` returns null
  without it.

**CSV field quoting:** always quote `power_text` and `card_subtype` values to safely handle commas and quotes. Use standard CSV quoting: wrap the field in double quotes and escape internal quotes as `""`. For example:
```
azeroth_56, Frostbolt, "Instant Ability — Frost", "Deal 3 frost damage to target hero or ally. That hero or ally can't attack this turn."
```

**One row per line — a quoted field must NOT contain a line break.** `CardDatabase.load_csv` splits the raw text on `\n` and treats one line as one record before `_split_csv_line` ever sees the quotes, so an embedded newline turns one row into two malformed ones. Both then fail the column-count check and are **skipped with a `push_warning`, not an error** — the card silently doesn't exist in the database, and the first symptom is usually a deck failing authorization with "Card 'x' is unknown or not implemented". Join multi-clause card text into a single line with ". " (see Shadowform, `azeroth_88`).

**Engine behavior that deviates from the printed rules/card text** (e.g. a
timing restriction not in the printed text but true by construction of the
duel format) must be tracked in `data/rules_deviations.md`, with a code
comment at the enforcement site pointing back to it. Don't hardcode a
card-specific check in `stack_resolver.gd` for this — add a data-driven
effects flag instead (see `require_turn_player` for the pattern).

**`require_turn_player` is the ONE turn-player gate** — quests, hero powers,
ally powers and equipment powers all read it through
`StackResolver.requires_turn_player`. It implements the printed "Use only on
your turn" (rule 701.1) and **restricts the turn and nothing else**: such a
power stays instant-speed, so it is legal during its controller's own combat
windows and in response to a link already on the chain. The stricter
"non-combat action phase + priority + empty chain" reading is the separate
**Basic** restriction (701.1a) — a printed keyword no card in the pool carries,
so there is deliberately no flag for it. Don't re-add a phase or empty-chain
check to this gate. **It is no longer used as an engine-only off-turn
lockout.** For the Horde!, Rayder and Ryn Dreamstrider used to carry it for
that reason; they now carry `mute_when:opponent_turn` instead, so they are
legal off-turn as printed and merely stop holding priority windows open (see
`data/rules_deviations.md` "RESOLVED — For the Horde! / Rayder / Ryn
Dreamstrider off-turn lockout"). For a card that is POINTLESS rather than
ILLEGAL at some times, reach for a `mute_when` token — see the Auto-mute
section — not this flag.
