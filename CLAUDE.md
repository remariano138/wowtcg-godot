# Project context

This is a digital implementation of a simplified WoW TCG ruleset.
Always check the rules in `references/wow_rules.txt` before implementing any
keyword or card effect — do not rely on general CCG knowledge (Magic,
Hearthstone) since WoW TCG has its own specific rulings.

Card data lives in: `data/cards.csv` (plus `data/tokens.csv` for effect-created
tokens — both load into one `CardDatabase` via `load_all()`)
First screen: `home.tscn` (`renderer/menus/`). Game table: `testing/playtest/playtest.gd` (full UI)
Engine lives in: `game_logic/` — see Architecture section below.


## Référence consultée à la demande — ne jamais charger en entier

`CLAUDE.md` ne garde que les **invariants et les workflows**. Tout le détail par
sous-système vit dans `docs/` et se lit **à la demande** ; `docs/INDEX.md` est la
carte complète. Les deux fichiers de référence par carte sont indexés par clé en
début de ligne et se lisent par **recherche**, jamais en entier :

| Fichier | Contenu | Clé de recherche |
|---|---|---|
| `docs/reference/effects.md` | les 272 recettes de la colonne `effects` | la clé de recette (`heal_source:self`) |
| `docs/reference/implemented-cards.md` | les 279 cartes implémentées | le nom ou l'id (`Seva Shadowdancer`, `azeroth_216`) |
| `references/wow_rules.txt` | le rulebook complet | le numéro de règle (`602.3`) |
| `data/rules_deviations.md` | les écarts volontaires au rulebook | le nom de la carte |

## Traçabilité code → règles (`make check`)

Chaque **numéro de règle cité dans le code moteur** doit exister dans le rulebook
(`references/wow_rules.md`). Le validateur `tools/check_rule_refs.py` vérifie la
synchronisation entre le rulebook, l'audit `docs/rules/rule-to-code-coverage.md`
et les citations dans `game_logic/` :

| Commande | Effet |
|---|---|
| `make check` | échoue si un numéro cité n'existe pas, si l'audit désynchronise du rulebook, ou s'il reste des règles implémentées non annotées (strict) |
| `python3 tools/check_rule_refs.py gaps` | liste les règles implémentées (OUI/PARTIEL) sans aucune citation dans `game_logic/` |
| `python3 tools/check_rule_refs.py index` | régénère `docs/rules/code-to-rule-index.md` (code → règle) |
| `python3 tools/check_rule_refs.py annotate` | ré-insère les bannières `# RULEREF` des fichiers moteur (idempotent, commentaires seuls) |

**Convention de citation** : toute mécanique d'`game_logic/` porte un commentaire
`# rule NNN.Nx` (inline à l'ancrage vérifié) ou entre les marqueurs
`# RULEREF:…` / `# RULEREF:end` en tête de fichier (attribution fichier par
fichier via l'audit). Les numéros sont ceux du rulebook WoW TCG — pas ceux d'un
autre jeu de cartes. Une nouvelle mécanique s'ajoute au `gaps` si elle n'est
jamais citée ; la fermer, c'est la citer. Les bannières étant générées, toute
modification des attributions se fait dans `tools/check_rule_refs.py`, puis
`annotate` régénère.

Détail par sous-système — ouvrir le fichier concerné par la tâche en cours :

| Sujet | Fichier |
|---|---|
| Boucle de priorité et chaîne, choix à résolution immédiate | `docs/architecture/priority.md` (+ `game_logic/priority_policy.md` pour le *pourquoi*) |
| Effets déclenchés : début de tour, combat, fin de tour, mise en jeu | `docs/architecture/triggers.md` |
| État et journal d'événements par tour | `game_logic/turn_state_flags.md` |
| Helpers et profils IA | `game_logic/ai/ai_functions.md`, `game_logic/ai/ai_roster.md` |
| Étape de combat, fenêtres, contrainte/taunt | `docs/rules/combat.md` |
| Totems et tokens | `docs/rules/card-data.md` |
| Unicité (équipement, pets, Unique, formes, wielding) | `docs/rules/card-uniqueness.md` |
| Équipement, prévention de dégâts, frappe d'arme | `docs/rules/equipment.md` |
| Conditions de victoire | `docs/rules/win-conditions.md` |
| Système de decks, éditeur, side deck, variations | `docs/workflow/decks.md` |
| Surlignage, graveyard, mute, attachment spread, layout | `docs/ui/input-and-layout.md` (+ `data/ui_timing_warnings.md`) |
| Hotseat / deux humains sur un écran | `docs/ui/hotseat.md` |
| Chantiers ouverts | `docs/workflow/backlog.md` |

---

## Implementing a card — required steps

1. Find the card in `data/cards.csv` (grep by name). **Chercher aussi la carte dans `docs/reference/implemented-cards.md`** (si elle y est déjà, l'entrée dit exactement ce qui est implémenté). Read the card image to get exact card text. If `image_path` is blank but the image file exists under `assets/cards/`, fill in `image_path` now.
2. **Confirm the card text with the user before writing any code.** Also check `references/wow_rules.txt` for any keywords or mechanics.
3. **Chercher la mécanique dans `docs/reference/effects.md` avant d'écrire du code** — une recette existante la couvre souvent déjà, et en dupliquer une est le défaut le plus fréquent. Puis implémenter : engine actions in `game_logic/stack_resolver.gd`, AI heuristics in `game_logic/ai/base_ai.gd` if needed. **A card granting the hero a keyword needs no new flag** — `hero_keyword:KEYWORD` for a while-in-play grant, `hero_grant_keyword:KEYWORD` for a timed one, a `GameState.FORM_GRANTS` entry for something a form confers. All three are read by the one `_has_keyword` funnel.
4. Write headless test scenarios in `testing/headless/test_scenarios.gd` covering the new mechanic.
5. Update `data/cards.csv`: set `data_status=verified`, `engine_status=implemented`, fill `power_text` and `effects` recipe. Do this last, after tests pass. **Puis ajouter la ligne de recette dans `docs/reference/effects.md` (si la clé est nouvelle) et l'entrée de carte dans `docs/reference/implemented-cards.md`** — ces deux fichiers sont la source de vérité, pas `CLAUDE.md`.
6. **Ask the user whether the newly implemented card should be added to any deck(s)** in `decks/battle_ready/*.json`. Do not add it unprompted.


---

## Architecture (game_logic/)

### Core invariants — violating these is a bug:

- **Rules functions never touch the bus.** They return `Array[GameEvent]`. The caller emits.
- **Rules functions never read Godot nodes.** No `get_tree()`, no autoloads, no scene refs. Pass `db` when def lookups are needed.
- **Zone moves go through `GameLogic.move_card()` only.** Never mutate `zone.card_ids` or `card.zone_id` directly.
- **Derived stats are never cached on CardInstance.** Call `state.get_atk(id, db)` etc. Caching causes stale-read bugs.
- **An in-play card's POWERS are read through `state.effective_def(id, db)`, never `db.get_def(...)`.** Rule 700.3 lets a modifier blank a card's text box (Polymorph), so the printed def is the wrong question for anything in play — keywords, activated powers, triggers and continuous auras alike. It returns the printed def unchanged when nothing is silencing the card, so routing a site costs one dictionary lookup. Reads about a card in a HAND, DECK or GRAVEYARD keep using `db.get_def` (700.2 — powers function in play), and so do reads of printed STATS, cost, name and card type, which a blank text box never touches.
- **No global randomness.** Every draw goes through the state: `state.shuffle(items)` / `state.rng` for rules, `state.ai_rng` for AI choices. `Array.shuffle()`, `randi()` and `randf()` would break replays (one seed + the commands = the same game).
- **Fold inner events:** `events.append_array(inner_call(...))`.

### Key files:

| File | Role |
|---|---|
| `game_logic/state/game_state.gd` | Single source of truth. All mutable game data. Also `FORM_GRANTS` — what each named form MEANS (bear → protector, cat → +1 ATK while attacking, both → the Feral break), keyed on the form name so `form_state:NAME` is a Form card's whole recipe. |
| `game_logic/state/player_state.gd` | Per-player flags (resources, pet_capacity, hero_instance_id…) |
| `game_logic/state/card_instance.gd` | Runtime card state (zone, damage, keywords, buffs…) |
| `game_logic/stack_resolver.gd` | ALL rules validation (`can_submit`) and resolution (`_resolve_*`). Priority/chain logic. |
| `game_logic/turn_manager.gd` | Phase advancement, turn start (ready all, clear summoning sickness). |
| `game_logic/actions/primitives.gd` (class `GameLogic`) | Low-level helpers: `move_card`, `deal_damage`, `check_destroyed`, `exhaust_card`, `heal`. `deal_damage` only places damage; callers run `check_destroyed` as a separate step (needed for simultaneous combat damage). |
| `game_logic/events/game_event.gd` | Event constructors. Add typed constructors for every new event. |
| `game_logic/turn_state_flags.md` | Registry of every turn-scoped state: the **turn event log** (`GameState.turn_events` — turn-*history* conditions like Torek's Assault and Thysta read snapshot entries recorded by the primitives; entry types and their fields are documented there and are a rules contract), once-per-turn action gates, and expiring grants. **Check it before adding a turn-history condition** — an existing entry type may already carry what you need; never add a per-card boolean for turn history. |
| `game_logic/priority_policy.md` | Why the engine must NOT auto-pass after each announcement. Holding priority is normally weakly dominated (the opponent gets a window after every resolution, so stacking shields nothing and only leaks information) — **except** that a non-empty chain locks the turn player out of sorcery speed, which is a real reason the non-turn player stacks during the opponent's action phase. **Read before simplifying the priority loop.** |
| `game_logic/ai/base_ai.gd` | AI action selection — `get_reasonable_actions` → scored → best chosen. |
| `renderer/board_renderer.gd` | Visual layer: card nodes, highlights, animations. No rules logic. |
| `game_logic/session/match_session.gd` | Runs the match: validates and logs every `MatchCommand`, advances phases, plays the AI seats. **The scene and the router never call `StackResolver.submit_action` / `pass_priority`, `TurnManager` or `MatchCommands.decide` themselves** — a change made behind the session's back breaks replays (`test_playtest_robot` checks). |
| `game_logic/state/state_codec.gd` | Saves and rebuilds every game object by walking its variables. A new variable is saved automatically; **state must stay plain data** (no Callable, no Node), and a cache goes in the class's `NOT_SAVED`. |
| `renderer/menus/screens.gd` | Going between the three screens: Home (`home_menu.gd`, with the Local / Online / Load pages), the table, the deck editor. **No scene opens another by itself**: `Screens.table(tree, request)` / `home` / `deck_editor` / `quit`. The table has no menu, it plays the request (`_take_request`); `pause_menu.gd` is its Esc menu. A test sets `Screens.stage` to keep its own scene. |
| `game_logic/session/saved_game.gd` | The local games to continue, in the player's folder (`user://saves`), never in the game's: one written as each turn begins, and those saved from the Esc menu, only when nothing is under way (`can_save`). Loading replays the moves, draws the board from the state (`_draw_board` + `BoardRenderer.settle_from_state`), then plays the last move normally. **Anything drawn only by an event needs a line in `settle_from_state`.** Test with `testing/headless/test_saved_game.tscn`. |
| `game_logic/session/match_view.gd` | What one seat may see: masked state and events, for the network. **The full `GameState` never leaves the host.** A new event that shows a hidden card to everybody goes in its `REVEALS`; everything else is masked by itself. `test_match_view` hunts for leaks. |
| `game_logic/session/match_host.gd` | The host's end: holds the session, takes the screens' messages, sends each one its view, plays the AI seats once every screen is ready. The message formats are listed at its top. `match_transport.gd` / `loopback_transport.gd` / `enet_transport.gd` carry them; solo and hotseat use them too. **A new parameter in a `PendingAction` a player submits needs a line in `MatchSession.ACTION_PARAMS`**, and a change of messages or rules a new `GameVersion.PROTOCOL`. |
| `game_logic/session/lobby.gd` | Before an online match: two players, their decks, ready, then `started`. `renderer/online_screen.gd` draws it. In the scene the other computer's seat has the type `REMOTE`, and **`_host` / `_session` are null on the guest's side**: only `_client` is always there. Test with `testing/headless/test_online.tscn` (two programs, animations on; `--robots=N` plays whole game N with a `RobotPlayer` on each side, `--ai=guest\|both` leaves seats to an AI, `--shots=DIR` takes pictures). |
| `game_logic/session/match_client.gd` | One screen's end of a match: its filtered copy of the state, its events, its commands. **A move is answered later** (`await`), so anything calling `_submit` / `_decide` / `_send` must be awaited too, and nothing may move the game while `busy`. Test with `--mode=ai_far`. **The scene, the router and the renderer read `_client.state`, never `_session.state`** — a hidden card has no def and an id like `?p2_hand:0` that changes from move to move. |
| `game_logic/ai/ai_seat.gd` | How an AI answers each kind of decision: `BaseAI` hooks, or a pick made here. A new `choose_*` needs a line in it, not a branch in the scene. |
| `testing/playtest/playtest.gd` | The running playtest scene. Wires everything together. AI + human. |
| `input/input_router.gd` | Human input → `MatchCommand`s applied by the session. |


---

## Card data format (data/cards.csv columns)

En-tête réel du fichier (20 colonnes, dans cet ordre) :

```
expansion, collector_number, name, cost, type, alignment, class, subtype,
tags, atk, dmg_type, health, rarity, keywords,
power_text, data_status, engine_status, effects, image_path, mute_when
```

**Ce sont les noms qui portent la charge** : `CardDatabase.load_csv` indexe les
colonnes **par leur nom d'en-tête** (`row.get("expansion")`, …), jamais par
position — renommer une colonne casse le chargement silencieusement, le `get`
retournant `""`. L'id d'une carte est `expansion_collectornumber`
(`azeroth_216`).

Huit colonnes portent un **autre nom une fois chargées** dans `CardDef`, et
c'est ce second nom qu'emploient le code et `docs/reference/effects.md` :

| Colonne CSV | Propriété `CardDef` |
|---|---|
| `expansion` + `collector_number` | `card_def_id` (concaténés) |
| `name` | `card_name` |
| `type` | `card_type` (+ `is_instant`) |
| `alignment` | `alignment` |
| `class` | `card_class` |
| `subtype` | `card_subtype` |
| `tags` | `tags` |
| `atk` / `health` | `printed_atk` / `printed_health` |
| `cost` | `cost` (+ `cost_base` / `cost_x` pour un coût en X) |

Les autres (`dmg_type`, `rarity`, `keywords`, `power_text`, `effects`,
`image_path`, `mute_when`) gardent leur nom. `data_status` et `engine_status`
ne sont pas chargées dans `CardDef` : `engine_status` est un **filtre** —
`load_csv` ignore toute ligne qui ne vaut pas `implemented`.

**`effects` string** — pipe-separated segments, each colon-separated, e.g.
`ongoing|attach:ally|attached_buff:2:2`.

**La table complète des recettes est dans `docs/reference/effects.md`**
(272 clés, 468 Ko). **Ne jamais la lire en entier** : chaque ligne commence par
sa clé, donc on cherche la clé concernée —
`Select-String -Path docs/reference/effects.md -Pattern 'heal_source:self'`.

**CONTRAT** : avant d'implémenter ou de modifier une recette, chercher la clé
dans `docs/reference/effects.md` **et** la carte dans
`docs/reference/implemented-cards.md`. Une recette existante couvre souvent
déjà le besoin — en dupliquer une est le défaut le plus fréquent. Après
implémentation, ajouter la ligne de recette et l'entrée de carte dans ces deux
fichiers (ils sont la source de vérité, pas `CLAUDE.md`).

Les mots-clés (`elusive`, `protector`, `ferocity`, `stealth`, `ranged`,
`untargetable`) vivent dans la colonne `keywords`, pas dans `effects` ; ils sont
décrits dans `docs/reference/effects.md` en fin de table.


**`data_status`**: `verified` = card text confirmed from image  
**`engine_status`**: `implemented` = effects string is live in engine


---

## AI conventions (game_logic/ai/base_ai.gd)

- **`BaseAI.productive_attackers` is the AI-facing attacker list.**
  `StackResolver.get_legal_attackers` is the RULES answer and includes 0-ATK
  characters (600.2 has to be able to bind them — see the Compulsion / taunt
  families section). Every AI line that VOLUNTEERS an attack must read
  `productive_attackers` (the rules list filtered by `forecast_atk > 0`, so
  "while attacking" bonuses and an affordable weapon strike all count)
  instead, or the AI will exhaust bodies for nothing. The ONE caller that
  deliberately reads the raw list is `_least_bad_attack`, the 600.2
  compliance path: it must find a proposal even when every option is bad.
- `get_reasonable_actions` only returns actions for the **turn player** (non-turn player returns empty — AI passes during opponent's priority windows, including combat windows).
- **Targeting rules:** AI always targets **opponents only**. Never self-target for damage/destroy effects. This applies to:
  - `_targeted_instant_actions` (Vanquish, etc.) — only `opp + "_ally_row"` and opp hero
  - `_handle_enter_play_target` in `playtest.gd` — same: `opp` only
  - `_get_ally_power_actions` — already enemy-only
- `_destroy_is_worth_it(state, db, player_id, target_id, spell_cost)` — AI only plays destroy spells when target cost ≥ spell cost AND no friendly ally can solo-kill the target in combat.
- **Combat instants (held cards / ambush):** `BaseAI.COMBAT_INSTANT_TAGS` tags cards (by `card_def_id`) the AI must HOLD — `get_reasonable_actions` never blind-plays them; `combat_instant_action()` plays them only when the AI is **being attacked**, during attack/defend windows (see `ai_functions.md` for the exact math). Quick Strike (`azeroth_165`) is tagged `combat_instant_dmg`. The AI announces `target_id = state.combat_attacker` at submission. All AI classes inherit the behavior (BaseAI.decide_action; FullRandomAI checks it before random play).
- **Targeted instants announce their target at play time** (`_instant_needs_target` covers `destroy_target` AND `deal_damage_to_target`) — humans get the standard cancellable (Esc) targeting flow via `start_targeting`, highlighted with the looser `can_play_instant_no_target_check` probe. There is no deferred target pick for instants.


---

## Currently implemented cards (engine_status = implemented)

**La liste complète est dans `docs/reference/implemented-cards.md`** (279 entrées,
262 Ko) — indexée par nom de carte et par id. **Ne jamais la lire en entier** :
chercher la carte concernée (`Select-String -Path docs/reference/implemented-cards.md
-Pattern '<nom ou id>'`). Les recettes `effects` sont dans
`docs/reference/effects.md` (voir § Card data format).

Notable implemented mechanics:
- **Elusive** (keyword): can't be chosen as defender
- **Protector** (keyword): can intercept attacks
- **Ferocity** (keyword): no summoning sickness
- **Stealth** (keyword): while this character is attacking, characters can't protect (rule 602.2a)
- **Ranged** (keyword): defender can't deal combat damage back (Long-Range)
- **Untargetable** (keyword): can't be chosen as a target of links (rule 706); combat and non-targeted effects (AoE) unaffected. A target that becomes Untargetable after the announce fizzles at resolution (glossary 4217)

### Playtested heroes (confirmed working)
Alliance : Boris, Dizdemona, Moonshadow
Horde : Ta'zo, Grennan, Boris Brightbeard, Omedus, Radak Doombringer
