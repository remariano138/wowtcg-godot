# Project context

This is a digital implementation of a simplified WoW TCG ruleset.
Always check the rules in `References/wow_rules.txt` before implementing any
keyword or card effect — do not rely on general CCG knowledge (Magic,
Hearthstone) since WoW TCG has its own specific rulings.

Card data lives in: `data/cards.csv` (plus `data/tokens.csv` for effect-created
tokens — both load into one `CardDatabase` via `load_all()`)
Active playtest scene: `testing/playtest/playtest.gd` (human vs AI, full UI)
Engine lives in: `game_logic/` — see Architecture section below.

## Référence consultée à la demande — ne jamais charger en entier

Ces fichiers sont indexés par clé et se lisent par recherche, pas en entier.
Ils sont la **source de vérité** pour leur sujet ; `CLAUDE.md` ne garde que les
invariants et les workflows.

| Fichier | Contenu | Clé de recherche |
|---|---|---|
| `docs/reference/effects.md` | les 272 recettes de la colonne `effects` | la clé de recette (`heal_source:self`) |
| `docs/reference/implemented-cards.md` | les 279 cartes implémentées | le nom ou l'id (`Seva Shadowdancer`, `azeroth_216`) |
| `References/wow_rules.txt` | le rulebook complet | le numéro de règle (`602.3`) |
| `data/rules_deviations.md` | les écarts volontaires au rulebook | le nom de la carte |
| `game_logic/turn_state_flags.md` | journal d'événements de tour, gates once-per-turn | le type d'entrée |
| `game_logic/priority_policy.md` | pourquoi la boucle de priorité ne s'auto-passe pas | — |
| `game_logic/ai/ai_functions.md`, `ai_roster.md` | helpers et profils IA | le nom de la fonction |

---

## Implementing a card — required steps

1. Find the card in `data/cards.csv` (grep by name). **Chercher aussi la carte dans `docs/reference/implemented-cards.md`** (si elle y est déjà, l'entrée dit exactement ce qui est implémenté). Read the card image to get exact card text. If `image_path` is blank but the image file exists under `assets/cards/`, fill in `image_path` now.
2. **Confirm the card text with the user before writing any code.** Also check `References/wow_rules.txt` for any keywords or mechanics.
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
| `testing/playtest/playtest.gd` | The running playtest scene. Wires everything together. AI + human. |
| `input/input_router.gd` | Human input → PendingAction. The only place that calls `submit_action` for humans. |

### Priority / chain flow (rule 410):

```
submit_action(state, action, db) → pushes to pending_actions, proposer keeps priority
pass_priority(state, db)         → consecutive_passes++; at 2: resolve top OR close window
```

**When both players pass with chain empty:**
- If `combat_attack_window` → `_close_attack_window` (protect point → defend window)
- If `combat_defend_window` → `_do_combat_conclusion` (damage)
- If `pending_enter_play_effect` non-empty → stall (scene must handle)
- Otherwise → emit `priority_window_closed` → `TurnManager` advances phase

### Start-of-turn triggered effects (rule 500.2 / 501.1a / 708.1):

501.1a's "None of this uses the chain" covers the ready step's **automatic
actions** (expiries, readying, modifier creation) — NOT the effects they
trigger. Per 500.2 / 708.1 a triggered effect is added to the chain during PPP,
so every start-of-turn effect is respondable.

```
TurnManager._enter_ready
  → automatic actions (no chain)
  → _collect_turn_start_triggers   builds ONE queue, fires nothing
       scans each player's BOARD, plus the turn player's GRAVEYARD (703.3a)
  → _open_window
  → StackResolver.advance_turn_start_triggers   loops until the queue is EMPTY
       adding player has 2+ left? → pending_trigger_order_player
                                     + trigger_order_required
                                     → choose_trigger_order (direct call)
       front trigger needs a target? → pending_trigger_target_player
                                        + trigger_target_required
                                        → choose_trigger_target (direct call)
       → `resolve_turn_start_trigger` link pushed — NO window yet
  → queue empty → ONE priority window opens (turn player first, 410)
  → links resolve top-down, a window between each
```

- **Every waiting trigger goes on the chain in ONE PPP** (708.1a), and **nobody
  gets priority until they all have** (708.1b) — both announcement choice points
  hard-block `can_submit` / `pass_priority`, which is what enforces that.
- **THE ORDER IS LIFO.** The turn player's triggers are added FIRST, so they sit
  at the bottom and **resolve LAST**; the opponent's go on top and **resolve
  FIRST**. That is the rulebook's own 708.1a example (Voss Treebender vs Donna
  Calister). Getting this backwards is the trap of the whole rule.
- **Order WITHIN a player is his own choice** (708.1a), asked only when he has
  two or more waiting — one is not a decision. It is expressed as a repeated
  “which goes on NEXT”, equivalent to naming a full order up front and needing no
  ordering widget; `pending_trigger_front_settled` is what stops the point
  re-asking for the trigger just picked. The prompt says the pick will resolve
  LAST rather than making the player derive it.
- **A trigger's source can be in a GRAVEYARD** (703.3a — Wisp), which is an
  explicit exception to 703.3's face-up-in-play rule. Which zone a key is
  collected from, and re-checked in (`StackResolver._trigger_source_active`), is
  decided by which of `TurnManager`'s three lists it is on — `EACH_TURN_TRIGGERS`,
  `YOUR_TURN_TRIGGERS`, `GRAVEYARD_TURN_TRIGGERS` — and they must stay disjoint.
  A graveyard entry's “controller” is the card's **owner** (401.2/415.2).

- **`GameState.pending_turn_start_triggers`** holds `{card_id, controller, key,
  args}` entries in 708.1a order (turn player's first). `key`/`args` are the raw
  effects segment, so the queue carries no per-card special cases — the whole
  dispatch is the one `match` in `_resolve_turn_start_trigger`.
- **Only targets are chosen at announcement** (707.1: X, modes, targets — that
  is the complete list). Every other choice belongs to resolution (709.2b).
  Infernal's discard is the worked example: an instant that draws in response
  still saves an empty hand.
- **The source is not re-checked at resolution** (707.3 — an effect exists
  independently of its source). Killing the totem in the response window does
  not stop its ping. Where a clause is genuinely impossible without the source
  (Infernal's control change), 709.2c applies: the link resolves and only as
  much as possible happens.
- **Information a link needs is locked in at announcement where the rules say
  so** (709.2d) — Fireball's attached host rides on the link as `host_id`.
- **Pure heal triggers are skipped when nothing in scope is damaged**
  (`TurnManager._heal_trigger_has_work`, checked as the queue is built). Such a
  link is provably inert — `GameLogic.heal` no-ops and emits no event on an
  undamaged target — so queueing it only costs both players a round of passes.
  Deviation, see `data/rules_deviations.md` "Empty heal triggers". Only the heal
  keys are gated; an inert damage or draw trigger is still queued.
- **Adding a trigger:** add the key to `TurnManager.EACH_TURN_TRIGGERS` (every
  player's turn), `YOUR_TURN_TRIGGERS` (controller's turn only) or
  `GRAVEYARD_TURN_TRIGGERS` (703.3a — fires from the owner's graveyard), plus a
  `match` arm in `_resolve_turn_start_trigger`; add it to
  `TARGETED_TURN_START_TRIGGERS` too if it announces a target. It is then
  respondable, armor-preventable and 707.3-correct for free. **Never resolve a
  start-of-turn effect inline in `TurnManager`** — that is the bug this
  framework replaced. Headless tests drive it via `_ready_step` /
  `_advance_phase` in `test_scenarios.gd`.

### Combat-step triggered effects (rule 602.1 / 602.3 / 708.1):

The combat twin of the start-of-turn framework above, and it exists for the same
reason. 602.1 and 602.3 each end with the identical sentence: "a priority window
… opens. **Any waiting triggered effects are added to the chain**, and then the
turn player gets priority." So a "when this attacks" / "when this defends" power
triggers as the step reaches that point, but the effect it creates is a
respondable chain link — it does **not** resolve inline as the step passes
through. The rulebook's worked example is Grunt Baranka (602.3).

```
_resolve_propose_combat (602.1)  /  _open_defend_window (602.3)
  → _collect_combat_triggers      builds ONE ordered queue, fires nothing
  → [strike point / ready-on-attack point may hold the window up]
  → _open_combat_window           the ONE place a combat window opens
       → window flag + *_window_opened
       → advance_combat_triggers  announces the FRONT trigger onto the chain
       → `resolve_combat_trigger` link + normal priority window
       → _resolve_combat_trigger
       → chain empties, both pass → pass_priority calls advance_* for the NEXT
         trigger, and only closes the window (protect point / conclusion) once
         the queue is empty
```

- **`GameState.pending_combat_triggers`** holds `{card_id, controller, key, args}`
  entries in 708.1a order (turn player's first). As with the turn-start queue,
  `key`/`args` are the raw effects segment, so it carries no per-card cases.
- **`StackResolver.COMBAT_TRIGGERS`** is the registry: each key declares its
  `moment` (`"attack"` = 602.1, `"defend"` = 602.3) and its `scope` — `"self"`
  for "when THIS attacks/defends" (only the card in that combat role), `"board"`
  for a watcher on the side ("when your hero attacks", "when an opposing hero or
  ally attacks"). A trigger CONDITION beyond the scope goes in
  `_combat_trigger_watches` and is checked once, as the queue is built.
- **The source is not re-checked at resolution** (707.3). Killing Morik in the
  response window does not stop the draws. Where a clause is impossible without
  the source, 709.2c applies — Baranka's is the worked case.
- **"If you do" is 709.2f**: the rider is gated on the preceding action having
  actually been PERFORMED. Baranka checks for a real `card_destroyed` event, not
  merely that she is gone, so a replaced destruction leaves the attacker alive.
- **`_open_combat_window` is the only place a combat window opens.** The strike
  point, ready-on-strike point and ready-on-attack point each hold a window up
  and then hand it there, so a trigger can never be skipped by whichever of them
  happened to fire.
- **A combat trigger may announce a TARGET and may be OPTIONAL.** The registry
  entry declares `"target"` — the pool it announces from, `"character"` (any hero
  or ally) or `"armor"` (Gartok's "target armor") — and `"optional"` for a "you
  MAY" trigger. A targeted one opens the **SHARED** trigger-target choice point
  (`pending_trigger_target_player` + `pending_trigger_kind = "combat"`), which is
  what lets it reuse the start-of-turn queue's entire UI and AI flow;
  `pending_trigger_target_kind` is the pool selector and
  **`get_active_trigger_targets` is the ONE pool read** behind the router's
  target list, its click handler and the AI, so none of them needs to know which
  queue or which trigger opened the point. An optional one is declined with
  `decline_trigger_target` (`pending_trigger_optional` is what
  `InputRouter.targeting_is_mandatory` reads), and a targeted one with **no legal
  target is dropped** (707.1d / 708.2 — the link can't be added), which is also
  why an optional trigger never opens a point offering nothing but "decline".
- **Adding a combat trigger:** add the key to `COMBAT_TRIGGERS` plus a `match`
  arm in `_resolve_combat_trigger`, with `"target"` / `"optional"` if it needs
  them. It is then respondable and 707.3-correct for free, and a targeted or
  optional one needs **no UI and no AI code** for either.
  **Never resolve a combat trigger inline in `_resolve_propose_combat` /
  `_open_defend_window`** — that is the bug this framework replaced.
- **Deliberately NOT part of this:** the strike points (602.1/602.3) and the
  protect point (602.2) — the rules say of each "none of this uses the chain",
  they are not triggered effects. The "you may pay COST" attack points (Windseer
  Tarus, Windfury Totem) ARE triggered effects and belong on the chain too, but
  each carries a direct-call PAYMENT choice with its own UI and AI flow; they
  remain listed in `data/rules_deviations.md`.

### End-of-turn triggered effects (rule 503.1 / 708.1):

The fourth member of the trigger-queue family, after start-of-turn, combat and
play. Every "at the end of your turn" / "at the end of each turn" power triggers
as the end step starts (703.1), and per 708.1 the effect it creates is a
respondable chain link — it does **not** resolve inline as the step passes
through.

```
TurnManager._enter_end
  → _collect_turn_end_triggers     builds ONE ordered queue, fires nothing
       scans each player's BOARD (no graveyard list — no printed end-of-turn
       power functions from one), turn player's cards FIRST (708.1a)
       an "if" clause is judged HERE (_end_trigger_condition_met), never again
  → _open_window
  → StackResolver.advance_turn_start_triggers   the SHARED announcement path
       → every waiting trigger goes on the chain in ONE PPP (708.1a/b)
       → ONE priority window opens (turn player first, 410)
  → links resolve top-down (_resolve_turn_end_trigger), a window between each
  → chain empties, both pass → wrap-up (_next_turn)
```

- **It shares the ready step's queue and announcement path.**
  `GameState.pending_turn_start_triggers`, the 708.1a ordering choice point and
  the 707.3 semantics are all one implementation; each entry's **`moment`**
  (`"turn_start"` / `"turn_end"`) is the only thing that differs downstream — it
  picks the link's action type (`resolve_turn_start_trigger` vs
  `resolve_turn_end_trigger`) and with it which `match` dispatch runs. The two
  never overlap in time, so one queue is enough.
- **`TurnManager.END_EACH_TURN_TRIGGERS` / `END_YOUR_TURN_TRIGGERS`** are the
  registries, split on the same axis as the ready step's pair: "each player's
  turn" is collected from every player's cards, "your turn" from the turn
  player's only. **Keep them disjoint** — membership decides whose cards a key is
  scanned on, and a key on both would be collected twice on its own turn.
- **No end-of-turn trigger announces a TARGET.** Every shipped one is
  non-targeted, so 706 is irrelevant to the whole family and there is no
  end-of-turn twin of `TARGETED_TURN_START_TRIGGERS`.
- **An "if" clause is a TRIGGER condition (703.1), judged as the step starts and
  never re-checked.** That distinction only became observable when these went on
  the chain: the links now resolve one at a time with damage able to land in
  between, so re-reading Thysta's "if no damage was dealt this turn" at
  resolution would let an Infernal burn silence a Thysta that had already
  correctly triggered. Conditions live in
  `TurnManager._end_trigger_condition_met`; **payloads** (Venomstrike's victim
  list, Infernal's target board, Primal Mending's host) are read at RESOLUTION,
  709.2b.
- **The source is not re-checked at resolution** (707.3). Killing Infernal or
  Venomstrike in the response window does not stop what is already announced.
  703.3 is what stops a card destroyed EARLIER in the turn from triggering at
  all, and it needs no code — the collection pass only visits `cards_in_play`.
- **Primal Mending is why the family moved onto the chain.** Its source and its
  recipient are different cards, so destroying the HOST in the response window
  takes the attachment with it (400.5) and the heal is denied (709.2c) — a real
  answer that an inline effect gave nobody the chance to make. See
  `data/rules_deviations.md` "RESOLVED — Thysta Spiritlasher and the end-of-turn
  triggers on the chain", which that change RESOLVED.
- **"This turn" buffs no longer expire here.** They are swept in the WRAP-UP step
  (`TurnManager._next_turn`), because a "this turn" shield (Soul Link, Holy
  Shield, Katsin Bloodoath) has to still be standing while these links resolve —
  they are exactly what it exists to absorb. It is also the more faithful
  reading: a "this turn" modifier lasts the whole turn, the end phase's priority
  windows included. Headless tests that assert a grant expired must therefore run
  the turn out (`_end_turn_sweep`), not merely enter the end phase.
- **Adding an end-of-turn trigger:** add the key to `END_EACH_TURN_TRIGGERS` or
  `END_YOUR_TURN_TRIGGERS`, a `match` arm in
  `StackResolver._resolve_turn_end_trigger`, and — only if it has an "if" clause
  — an arm in `_end_trigger_condition_met`. It is then respondable,
  armor-preventable and 707.3-correct for free. **Never resolve an end-of-turn
  effect inline in `TurnManager`** — that is the bug this framework replaced.

### Play-triggered effects (rule 412.1a / 708.1):

The third member of the trigger-queue family, after start-of-turn and combat.
For an ongoing power that watches its own controller PLAYING a card — Spiritual
Healing, "When you play a Holy ability, your hero heals 2 damage from target
hero or ally."

**A card is PLAYED when it is announced onto the chain (412.1a)**, and per 708.1
the effect the trigger creates is added to the chain during that same PPP. So it
goes on **top of the card that triggered it** and therefore resolves FIRST:

```
submit_action(play_ability)          card moves to chain, cost paid, link pushed
  → _check_form_break_ability        Forms break HERE (see below)
  → collect_play_triggers            queue = every matching watcher in play
  → advance_play_triggers            front trigger needs a target?
                                       yes → pending_trigger_target_player
                                             + pending_trigger_kind = "play"
                                             → choose_trigger_target (direct call)
       → `resolve_play_trigger` link ON TOP of the play + priority window
       → _resolve_play_trigger
       → link resolves → pass_priority announces the NEXT queued trigger
```

- **The chain is NOT empty while this queue drains** (the triggering card is
  still under it), which is exactly why it cannot reuse the start-of-turn
  queue's chain-empty drain point. The next trigger is announced from
  `pass_priority`'s post-resolution path instead.
- **Interrupting the triggering card does not take the trigger with it** (711 +
  707.3): by then it is a separate link sitting above a dead one.
- **`GameState.pending_trigger_kind`** (`"turn_start"` / `"play"`) is what tells
  `choose_trigger_target` which queue it is answering — the two share the choice
  point, and with it the entire UI and AI flow.
- **What counts as PLAYING a card is rule 412.1**: announcing an ally, an
  ability or an equipment onto the chain. So `submit_action` collects play
  triggers for `play_ally` / `play_equipment` as well as the two ability types
  — Mind Control ("when you play a CARD") is what widened it past those.
  **Placing a resource is explicitly NOT a play** (412.1b) and completing a
  quest is using a power, so neither fires anything. The **Form break** sitting
  beside the collection stays ability-only, since its printed text says "a
  non-Feral ABILITY".
- **A card does NOT trigger its own play trigger.** Per 703.3 a triggered power
  is active only while its card is face up IN PLAY, and at the moment a card is
  announced it is still on the chain — so a Mind Control resolving into play
  does not immediately destroy itself.
- **Adding a play trigger:** add the key to `StackResolver.PLAY_TRIGGERS` (with
  its card-type gate — an EMPTY spec `{}` means "any card", Mind Control's case
  — plus `"match": "class"` when field 1 is a CLASS ICON rather than a type-line
  tag — Lok'delar), to `TARGETED_PLAY_TRIGGERS` if it
  announces a target, and a `match` arm in `_resolve_play_trigger`. It is then respondable and
  707.3-correct for free.
- **Form break is deliberately NOT part of this.** "Destroy this card when you
  play a non-Feral ability" fires from `submit_action` at the same moment, but
  resolves **inline**: it is mandatory, free, targetless and choiceless, so a
  window would offer nobody anything (the Thysta / Venomstrike deviation). It
  moved here from the played card's resolution — see `data/rules_deviations.md`
  "Form break timing", which that change RESOLVED. One consequence: a play that
  actually broke a form is **no longer retractable** (a destroyed card can't be
  un-destroyed), carrying Sever the Cord's `_cost_paid_irreversibly` mark.

### Mandatory immediate-resolution choices (bypass pending_actions):

Some choices must resolve without going through the stack:
- `StackResolver.choose_discard(state, card_id, db)` — pending discard
- `StackResolver.choose_pet_sacrifice(state, card_id, db)` — pet uniqueness violation
- `StackResolver.choose_control_discard(state, card_id, db)` / `decline_control_discard(state, db)` — Infernal's "discard a card, or target opponent gains control". Opened **from the resolution** of its start-of-turn chain link (709.2b — see the Start-of-turn triggered effects section), not when the trigger fires. Unlike a mandatory discard the player MAY decline: control changes (rule 401.3 — card moves to the new controller's ally_row, `just_summoned` set, pet uniqueness re-checked for the new controller). `pass_priority` is also hard-blocked while pending; in the UI the pass button becomes the decline option ("Give up control [Ctrl+Space]") and hand cards highlight red for the discard. Declining is gated behind Ctrl+Space (or the pass button / a card click) — plain Space is absorbed with a hint, so an accidental tap can't hand the card to the opponent.

These are called directly (not via `submit_action`). The blocking guard in `can_submit` prevents anything else while they're pending.

### Combat step flow (rule 602):

```
propose_combat resolves →
  attacker exhausts + combat_started event
  "when this attacks" powers trigger (queued, not fired)
  combat_attack_window = true → attack_window_opened event
    [queued attack triggers go on the chain, one at a time]
    [both players get priority — can use instants, ally powers, etc.]
  both pass → _close_attack_window →
    protect point (if protectors exist) OR
    "when this defends" powers trigger (queued, not fired — Grunt Baranka)
    combat_defend_window = true → defend_window_opened event
      [queued defend triggers go on the chain, one at a time]
      [both players get priority again]
    both pass → _do_combat_conclusion → damage → combat_concluded
```

**Ally activated powers** (e.g. Grimdron) are legal during attack/defend windows even for the non-turn player — `_can_use_ally_power` only requires `priority_player == source_player` (no `turn_player` restriction), because "use only on your turn" is an explicit card-text restriction, not the default.

---

## Card data format (data/cards.csv columns)

```
set_id, card_num, name, cost, card_type, faction, class_restriction, card_subtype,
subtype_detail, printed_atk, dmg_type, printed_health, rarity, keywords,
power_text, data_status, engine_status, effects, image_path, mute_when
```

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

---

## Card uniqueness

**All four uniqueness rules are STATE-based, not on-play triggers** — they ask
what a player controls in play, never how it got there. So none of them is
checked by the effect that put the card there: `GameLogic.move_card` queues
every card arriving in an `_ally_row` or `_hero_row` on
`GameState.pending_uniqueness_ids`, and `StackResolver.drain_uniqueness_checks`
drains that queue at the priority gate (it brackets `pass_priority`), running
`_check_equipment_uniqueness` / `_check_pet_uniqueness` /
`_check_unique_uniqueness` / `_check_form_uniqueness` on each. Each check is
self-guarding, so the queue carries no per-card knowledge. **A new way to put a
card into play — or to change control of one — therefore needs no uniqueness
code at all**; that is what makes Nyn'jah's steal *and* the reversion when she
leaves play both get checked, which a per-resolution check structurally cannot
do. A choice already pending stops the drain, so several violations queue and
are answered one at a time. `decline_control_discard` (Infernal) drains
explicitly, being a direct call with no resolution behind it.

WoW TCG allies are **NOT unique** by default. Do not assume uniqueness unless the card text says so or the card is a **Pet** (Pet uniqueness is enforced separately).

**Pet uniqueness (rule 414.3b):** A player may control at most **`StackResolver.get_pet_capacity(state, player, db)`** pets in their ally_row simultaneously. `check_pets` opens the violation (non-interruptible): it sets `pending_pet_sacrifice_player` and emits `pet_sacrifice_required`, and the player calls `StackResolver.choose_pet_sacrifice()` directly (not via `submit_action`), which then **re-asks the whole question** rather than shrinking the remembered id list — the `choose_equipment_sacrifice` precedent, and for the same reason: a destroy can change the answer in ways a list can't express (with Goldenmoon out, dropping one of two same-named pets makes the survivors' names DISTINCT, which raises the capacity and repairs the board on its own).

**The capacity is DERIVED, never stored.** `PlayerState.pet_capacity` (default 1) is only the base; the funnel adds every in-play `pet_capacity_bonus_distinct_names:N` source, read live off that player's own rows through `effective_def` (so a blanked source — Polymorph, 700.3 — grants nothing) and **conditioned on the pets themselves** ("while your Pets have different names" — pairwise distinct, so any duplicate turns the grant off). Route every capacity reader through it — the check, its post-destroy re-check and `BaseAI._would_waste_pet` all do, so a gate and the rule cannot disagree. The optional `extra_pet_name` asks the question for a hypothetical board with one more pet of that name on it, which is what the AI needs before committing a pet: with Goldenmoon out and one pet down the capacity READS as 2, but a pet of the SAME name lowers it back to 1 the moment it lands.

**The check is asked per-PLAYER in `drain_uniqueness_checks`, next to `check_wielding`, not per-arriving-card.** With a conditional capacity source in play the violation can be caused by a card **LEAVING** — and nothing entered play then, so no queue entry exists to hang the check on. The rulebook's own 414.1 example is exactly that case: you control Fury, Goldenmoon and Hootie; Goldenmoon takes fatal damage, and destroying her is what puts the surviving pets over capacity. A pet ARRIVING is covered too, since the sweep runs in the same `drain_uniqueness_checks` call as the queue. The scene's AI handler therefore sacrifices **one pet at a time** (`playtest._pick_ai_pet_drop`, the least valuable) and lets the re-emitted `pet_sacrifice_required` drive the next round — destroying every candidate but one would over-sacrifice wherever the capacity is above 1.

**Wielding — the hands model (rules 406, 414.3b, 414.3c):** equipment legality is **two independent caps**, and every variety of wielding uniqueness falls out of them:

1. **Slot capacity** (414.3b) — the "(N)" on the type line, read off `equipment:SLOT:DEF:CAPACITY`. Head (1), Off-Hand (1), Melee (1), Trinket (2).
2. **Hands** — a hero has `BASE_HAND_CAPACITY` (2). `StackResolver.equipment_hand_cost`: a One-Handed Melee weapon costs 1, a **Two-Handed** weapon 2, an **Off-Hand** equipment 1 (406.3a), everything else 0.

**414.3c needs no rule of its own** — a Two-Handed weapon plus an Off-Hand equipment is 3 hands against a capacity of 2. That is what replaced the old hard-coded `two_handed`↔`off_hand` cross-conflict. **Ranged weapons deliberately cost ZERO hands**: they have their own slot and their own keyword (406.4), and giving them a hand cost would silently forbid the legal Ranged + Off-Hand board.

The rule 406 keywords are then just numbers on those two dials (`WIELDING_GRANTS`, see the `wielding:KEYWORD` effects row). Only **Dual Wield** is shipped; the comment on that constant carries the dials for Two-Handed Dual Wield, Sextuple Wield, Dual Shield, Ranged Dual Wield and Infinite Wield, and the last three need a new dial each rather than just a number.

`get_wielding_violation(state, player_id, db)` is the ONE answer — it returns the conflicting card ids over the player's **whole hero row**, considering both caps, and `check_wielding` opens the ordinary equipment-sacrifice choice with them. `choose_equipment_sacrifice` re-asks that same question rather than shrinking a remembered id list, because a destroy can repair the board in ways a list can't express: killing the Two-Handed weapon of a 2H+Off-Hand pair frees the hands without the Off-Hand going anywhere.

**Why this one is per-PLAYER, not per-card.** Every other uniqueness rule is triggered by a card ARRIVING, which is what the `pending_uniqueness_ids` queue records. **406.2b** is triggered by a card LEAVING — the hero loses the keyword while holding an allowed combination — and nothing entered play, so there is no queue entry to hang it on. `drain_uniqueness_checks` therefore sweeps **both players** unconditionally after draining the queue. That is the state-based moment, and the scan is cheap and self-guarding.

**Weapons stack; hero ATK bonuses do not.** Combat conclusion deals ONE packet per side off a single `get_atk`, and 303.2b sums every struck weapon into it — so a second strike is worth exactly the second weapon's ATK, while a "+N ATK while attacking" grant (Blood Fury's fury counters, Berserking's cash-in, Ryn Dreamstrider's buff, Cat Form, Predatory Strikes) is counted **once**, not once per strike. The intuitive opposite reading is wrong, so `_test_dual_wield_atk_stacking` pins it. Those grants are also all `is_attacking`-gated, so a **defending** hero that strikes gets its weapons and nothing else. `BaseAI.forecast_atk` had to be taught the same thing — see `_forecast_strike_atk`, which sums up to `melee_strikes` weapons greedily by ATK against a **running resource budget** (strikes are paid one at a time, so a second weapon is only real if the budget survives the first) and respects 406.6's Melee/Ranged mix ban. Without that the AI under-reads every Dual Wield lethal, its own and the opponent's.

**Striking (406.6).** The same dials raise 303.2c's one-weapon-per-combat cap: `get_strikeable_weapons` reads `melee_strikes`, refuses to offer a weapon already struck this combat ("two Melee **weapons**", so a weapon readied mid-combat by Windfury doesn't come round again), and enforces 406.6's "never mix a Melee and a Ranged strike in one combat". A second strike is a **second strike point**, not two weapons offered at once — `_after_strike_resolved` re-opens it after a successful strike (and after any ready-on-strike point), the same shape as the prevention point re-opening per armor, so each strike is its own decision and is paid for separately. Declining never re-opens, or a decline would loop.

**Name-based uniqueness (rule 414.3a — the "Unique" tag):** cards whose `keywords` column contains `Unique` (parsed to `"unique"`). A player may not control two or more in-play cards that share a name and both carry Unique (Lady Jaina Proudmoore). `_check_unique_uniqueness` runs from the drain above; on violation it sets `pending_unique_sacrifice_player`/`_ids` and emits `unique_sacrifice_required`. Resolve via `StackResolver.choose_unique_sacrifice()` (direct call, not the chain — same pattern as pet/equipment sacrifice; `can_submit` hard-blocks while pending). UI mirrors the equipment-sacrifice mode (red highlight, pass button shows "Destroy a duplicate"); AI keeps the first copy.

---

## Highlight color conventions (input_router.gd → board_renderer.gd)

- **Green** (`Color(0.2, 1.0, 0.3)`) — default, normal playable cards / targeting
- **Red** (`Color(1.0, 0.25, 0.25)`) — mandatory choice: discard (`start_discard_mode`) or pet sacrifice (`start_pet_sacrifice_mode`)

- **Blue** (`BoardRenderer.SELECTED_TARGET_COLOR`) — a target ALREADY PICKED in a multi-pick announcement (Crushing Blow, Ravenous Bite, Chain Lightning, Multi-Shot, Cleave, Lightning Storm, Skewer, Sever the Cord, Shock and Soothe). `InputRouter.get_selected_target_ids` is the one place every flow's picks are collected for display, and `selected_highlights_updated` is emitted LAST by `refresh_highlights()` so it paints over the other two passes — a picked target normally drops out of the remaining-candidates list and would otherwise go dark, looking exactly like a card that was never clicked.

`refresh_highlights()` emits `highlights_updated(ids, color)`. The color is stored as `_highlight_color` in `InputRouter` and reset to green when the mandatory mode ends.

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

## Deck system (spec §9 — implemented)

Deck lists live as JSON files on disk, NOT in playtest.gd. Playtest only picks deck ids.

- `decks/battle_ready/`, `decks/ideas/` — one JSON per deck (`deck_id` = filename stem).
  - `battle_ready/` (9 decks): the curated, playtested lists — Grennan, Sen'zir, Omedus, Elendril, Timmo, Moonshadow, Dizdemona, Gorebelly, Kayleitha.
  - `ideas/` (7 decks): everything else — Ta'zo, Boris, Litori, Radak, Thangal, Warrax, Graccus. Work-in-progress lists, still fully playable and findable under "All decks"; each still sets `recommended_ai_id` (`ai_generic`), the correct AI if one is slotted onto the deck.
- `ai_profiles/*.json` — `AIProfile` (`ai_id`, `ai_class`: "base"|"fullrandom"|"generic", `strategy_data`). All 8 demo decks specify `ai_generic` (GenericAI — see `game_logic/ai/ai_roster.md` and `ai_functions.md`).
- Classes: `DeckDefinition`/`DeckCardEntry` (game_logic/deck_definition.gd, deck_card_entry.gd), `DeckLibrary`/`DeckLibraryIndex` (scan/categorize, ids only), `DeckManager` (single entry point: `get_available_decks()`, `load_deck()`, `validate_deck()` [structural: hero + ≥60 cards], `authorize_deck()` [see below], `get_runtime_deck()` → `Deck`, `load_ai_profile()`, `make_ai_for_deck()`).
- **Deck authorizer (rule 100 legality):** `DeckManager.authorize_deck(deck_id, db)` / `authorize_deck_def(deck, db)` → error strings ([] = legal). Checks every card id resolves in the CardDatabase (catches unknown AND not-yet-implemented ids — the db only loads `engine_status=implemented`), no Hero cards among the 60 (100.1), max 4 copies per name (100.4), faction icons match the hero, and class icons share a class with the hero (100.2a). Class restriction is enforced on Abilities/Equipment and on **neutral allies** (no faction — every Pet, e.g. Hootie "Hunter", Sarmoth "Warlock", whose class is a printed class icon); a FACTION ally's class column is its flavor subtype (Boneshanks "Undead Warrior"), never a deckbuilding restriction. **Talents (rule 100.2c):** a card whose tags column ends in `" Talent"` (`DeckManager.talent_spec`, e.g. Aimed Shot "Marksmanship Talent", Spirit Bond "Beast Mastery Talent") — since our heroes list no talent spec (206.1), the authorizer rejects a deck mixing Talents of two different specs; a Talent plus non-Talent cards of any subtype is fine. If heroes ever gain a spec trait, the hero-match branch of 100.2c goes in `authorize_deck_def`. Multi-class cards use concatenated two-letter abbrevs in the class column (`MaPrLo`; Lo=Warlock — `DeckManager.CLASS_ABBREVS`). Called by playtest `_launch_game` before the menu is torn down, so a hand-edited custom deck fails with readable menu errors instead of breaking mid-game; `test_deck_manager.gd` authorizes every shipped deck (this replaces composition-pinning asserts).
- **Nothing except DeckManager reads deck files or calls DeckLibrary.** Playtest menu has a category dropdown per player ("All decks" vs "Battle Ready") that filters the deck dropdown via `get_available_decks()`; "Recommended AI" player type uses `make_ai_for_deck()`. An "Avoid mirror matches" checkbox (default on) excludes the other player's fixed deck from a random pick, or refuses to start on a fixed mirror.
- **`card_entries` ordering is a convention — keep it whenever you touch a deck file.** Three blocks in this order: **Quests**, then **Equipment**, then **everything else** (allies, abilities, instants). Within each block the sort key is **rarity, then cost**: rarity **Epic → Rare → Uncommon → Common** (rarest first), and inside a rarity tier **cheapest cost first**. Ties on both keep their existing relative order (a stable sort — an edit should never reshuffle untouched cards). Type, rarity and cost all come from `data/cards.csv`; an **X-cost card sorts on the printed number** (`1+X` → 1, a bare `X` → 0), and a **blank `rarity` cell sorts after Common**, so if a card lands at the bottom of its block, fill the CSV in rather than hand-placing it. The engine ignores the order entirely (`DeckManager` builds the runtime deck and shuffles), so this is purely for reading and diffing a list — which is also why an edit must not gratuitously reorder: the diff should show only the cards that changed.
- **Deck files are hand-edited JSON — preserve each file's byte-order mark.** Five of the shipped decks (`alliance_warlock_dizdemona`, `horde_warlock_radak_doombringer`, `horde_shaman_grennan_stormspeaker`, `horde_priest_omedus_the_punisher`, `horde_mage_tazo`) are UTF-8 **with** BOM and the rest are without; a script that rewrites them all uniformly silently flips half of them. Read with `utf-8-sig`, write back in whichever encoding the file already had. `_card_name` / `_hero_name` are comment fields for humans (underscore-prefixed, ignored by the loader) — keep them in sync with the id when swapping a card, or the next reader is misled.
- **Side deck** (`DeckDefinition.side_entries`, JSON key `side_entries`, `DeckManager.SIDE_SIZE` = 10): a SECOND entry list on the same deck file — the cards swapped into the main deck **between games**. It is **not part of the 60 and never reaches the runtime `Deck`**: `expand_card_ids` ignores it, so nothing in the engine can draw a side card, and swapping is not implemented yet (create and edit only). Three things about it are worth knowing. (1) **The JSON key is omitted when the list is empty**, so resaving one of the shipped decks never gains a key — `deck_to_json` therefore builds its dictionary key by key (JSON.stringify preserves insertion order) so `side_entries` can sit right after `card_entries` while still being droppable. (2) **`authorize_deck_def` checks side cards exactly like main-deck ones** and folds them into the SAME per-name and Talent-spec accounting — any of them may be swapped in, so one that could never legally be played there is a deckbuilding error wherever it sits; their messages carry a `"Side deck: "` prefix. **Rule 100.4 therefore spans both lists**: four copies total, not four in each. (3) **Size is a CEILING, not a target** — a deck with NO side deck is perfectly legal and only an over-size one is an error (`validate_deck`), the mirror of the main deck's 60-card minimum. `sort_entries` sorts both lists through the shared `sorted_entries`. **UI**: the editor's deck list has a **Main Deck / Side Deck** selector above it; `deck_editor._active_entries()` is the single read of which list is shown, so Add, +1, −1, Remove and the Alt inspector all act on it, and only `_copies_of_name` deliberately counts both. Tests: `_test_side_deck` in `test_deck_manager.gd`
- **Side deck swapper** (`game_logic/side_deck_swap.gd` = the model, `renderer/side_deck_swapper.gd` = the screen): the **between-games** step where a player exchanges cards between their main deck and their side deck and then locks in the deck they will play. **It is independent of the game engine, deliberately** — `SideDeckSwap` owns a deep COPY of a `DeckDefinition` and moves entries between its two lists, `SideDeckSwapper` emits `locked_in(deck)` with the definition to play, and the engine only ever receives the runtime Deck built from it (`DeckManager.get_runtime_deck_from_def`, the ONE place a definition becomes playable, reading `card_entries` alone). **A swapped deck is therefore indistinguishable from one written that way on disk**, and nothing in `game_logic/` knows a swap happened. Three points. (1) **No 1-for-1 rule is written anywhere, because the existing size rules already imply it**: a swap MOVES one copy, so from a 60 + 10 deck taking a card out without putting one back leaves 59 (below the minimum) and the reverse leaves 11 (over `SIDE_SIZE`). Legality is `DeckManager.authorize_deck_def` — the LAUNCHER's own check — so **Lock In is disabled while the deck is illegal** and the screen can never hand back a deck the launcher would then refuse. (2) **The OUT / IN display is the point of the screen**: `swaps_out()` / `swaps_in()` diff the working copy against the deck as it was LOADED (the only reason the baseline is kept), rendered red/green in the Swaps panel between the two lists; `reset()` restores the saved deck. (3) **The saved deck is never modified** — swapping is a per-GAME decision, not an edit, which is also why a **rematch re-opens the swapper from the saved decks** rather than from last game's swaps. **Flow** (`playtest._run_side_deck_phase`, called from `_launch_game` after authorization and from `_on_rematch`): each **HUMAN** whose deck actually has a side deck gets the screen, one at a time, then `_start_match` / `_setup_game_state` runs with the locked-in definitions (`_p1_deck_def` / `_p2_deck_def`). An AI never sideboards (no heuristic), a deck with no side deck is locked in as saved and the screen never opens, and Back returns to the menu. Tests: `_test_side_deck_swap` (model) and `_test_side_deck_swapper_screen` (the Lock In gate, the Swaps panel and the preset dropdown) in `test_deck_manager.gd`
- **Side-deck variations** (`game_logic/deck_variation.gd`, JSON key `variations`): **named presets** — the swaps a player repeats against a known matchup ("anti weapons": Moira and Lafiel 4/0 against a Warrior, 0/4 against a Mage, while the main deck stays balanced). **A variation stores the SWAPS, not the resulting deck** — `out_entries` / `in_entries`, the very shape `SideDeckSwap`'s diff already produces — and that one decision is what makes the rest fall out: the in-game screen **displays a preset exactly as it displays a manual swap** (same OUT / IN panel), applying one is just **replaying `take_out` / `bring_in` on a reset swap** (`SideDeckSwap.apply_variation`), so a preset can never encode a deck the size rules would refuse, and validity after a deck edit is a **LOCAL per-swap question** rather than a diff of two 60-card lists. **Validity is judged against the deck AS SAVED, never against the working copy** — `SideDeckSwap` keeps a second pristine copy (`base_deck()`) for exactly this, and `valid_variations()` / `apply_variation` / the preset dropdown all read it. Against the working copy a preset reads as obsolete the moment its OWN swaps are in place (it takes out a card that is now in the side deck), which dropped it from the dropdown and left one item there — so "Original" could no longer be *selected*, `item_selected` never fired, and reset appeared broken. **Obsolescence**: `DeckVariation.invalid_reason` asks only "does the main deck still hold that many copies of what this takes out, and the side deck of what it brings in?", so an edit invalidates **the one variation it actually broke and leaves the others alone**. The editor **reports** them live in the legality panel ("will be removed when you save") and `DeckManager.prune_invalid_variations` drops them **on SAVE, never on every edit** — an edit passes through states where a preset is momentarily unsupported (a card pulled before its replacement goes in), and deleting the player's presets under them would be the wrong answer to that; the save message names what went. Only `valid_variations` are offered anywhere. **UI**: the swapper's "Reset to" dropdown is Original (the deck as saved) plus every valid variation, and **saving is enabled in BOTH places it appears** (`setup(..., allow_saving = true)`) — the deck editor's **Variations…** button (in the top bar beside Save As…, since a variation is saved *with* the deck rather than being an edit to the card lists) opens that same swapper, and the **in-game** screen can name a preset too, because the swaps worth keeping are usually the ones worked out facing a real opponent. "Save swaps as variation…" names the current diff and takes an optional short **description** (`DeckVariation.description`, JSON key `description`, omitted when empty; shown under the "Reset to" dropdown and as its item tooltip; the prompt is prefilled from the selected variation, so re-saving under the same name = overwrite is also how a description is edited) and the delete button removes one. **The swapper never writes to disk** — it mutates the deck definition and emits `variations_changed`, and each host persists: the deck editor through its own save, the playtest scene through `_persist_variations`, which puts the list on the deck **AS SAVED** (re-read from disk), never on the swapped working copy — a preset is a note about which swaps to make, and baking one game's swaps into the deck file would be the bug. Tests: `_test_deck_variations`
- **Deck editor** (`res://deck_editor.tscn` → `renderer/deck_editor/deck_editor.gd`, "Deck Editor" button on the playtest menu): New / Save / Save As (picks Battle Ready or Ideas) / Rename / Delete (confirmation), a card pool filtered by name, type and "legal for hero" (`DeckManager.hero_legality_errors`, the same per-card checks `authorize_deck_def` runs), +/- copies capped at 4 per name, a live legality panel, and Alt+hover card images. All disk access goes through `DeckManager`: `load_deck_for_edit` (no structural validation, so a work-in-progress deck opens; unknown card ids are KEPT), `deck_to_json` (the established key order, `_card_name` / `_hero_name` regenerated from the db, entry order left untouched on save; the editor's **Sort** button calls `DeckManager.sort_entries`, the one implementation of the ordering convention below), `save_deck` (keeps the file's BOM; saving to the other category MOVES the file), `rename_deck`, `delete_deck`. Writes go to `res://`, which works from the Godot editor but not in an exported build (switch `DeckLibrary.DECKS_ROOT` to `user://` if that ever matters).
- Tests: `testing/headless/test_deck_manager.gd`. **Run it after any deck edit** — it authorizes every shipped deck (rule 100 legality: 60 cards, faction/class icons, 4-copy limit, Talent specs), so a bad swap fails there rather than at the playtest menu.

Demo decks (all 60 cards): Grennan (azeroth_10, battle_ready), Omedus (azeroth_12, battle_ready), Timmo (azeroth_7, battle_ready), Moonshadow (azeroth_6, battle_ready), Sen'zir (azeroth_14, battle_ready), Elendril (battle_ready), Ta'zo (azeroth_15, ideas), Boris (azeroth_1, ideas), Dizdemona (azeroth_2, ideas), Radak (azeroth_13, ideas).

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
---

## Equipment (rules 300.1, 303/304, 414.3)

Equipment implemented: **Mooncloth Robe** (`azeroth_298`, Armor—Cloth, Chest, DEF 0), **Pads of the Dread Wolf** (`dark_portal_260`, Armor—Leather, Feet, DEF 1 — first card with functional DEF), **Golem Skull Helm** (`azeroth_290`, Armor—Plate, Head, DEF 3, vanilla blocker), **Draconian Deflector** (`azeroth_285`, Armor—Shield, Off-Hand, DEF 4, "Your hero has protector" — see `hero_keyword:KEYWORD` in the effects table), **Green Whelp Armor** (`azeroth_291`, Armor—Leather, Chest, DEF 1, first *triggered* equipment power — see `whelp_bounce` in the effects table), and **Devilsaur Leggings** (`azeroth_284`, Armor—Leather, Legs, DEF 1, "When your hero deals combat damage to an ally, destroy that ally" — mandatory conclusion trigger, see `hero_combat_dmg_destroys_ally` in the effects table). Weapons with a triggered power: **Iceblade Hacker** (`azeroth_328`, Weapon—Axe, Melee (1), 2 ATK / strike 2, "When your hero deals combat damage to an ally, that ally can't ready during its controller's next ready step" — mandatory conclusion trigger applying Gouge's ready-lock, see `hero_combat_dmg_locks_ally_ready` in the effects table).

- **Play flow:** `play_equipment` action (mirrors `play_ally`'s action-phase timing) → `_resolve_play_equipment` moves the card to the controller's `hero_row` (rule 304.1). Card type is `Equipment`; the recipe carries an `equipment:SLOT:DEF` segment.
- **Activated powers reuse the ally-power path** (`use_ally_power` / `_can_use_ally_power` / `_resolve_use_ally_power`), now generalized to accept a source in `ally_row` OR `hero_row`. Equipment has no summoning sickness. A power's optional 7th recipe field is an `EXTRACOST` token; `exhaust_hero` (Mooncloth Robe, Rod of the Ogre Magi, The Hammer of Grace) requires a ready hero at validation. **EVERY cost of an activated power is paid at ANNOUNCEMENT** (rule **707.1e** — costs are paid inside the announcement sequence, and only then does 707.1f add the link to the chain). Two functions do it, both called from `submit_action`: `_pay_activate_costs` for the exhaust-style costs (rule 412.2: the `[Activate]` tap symbol on the source, the `once_per_turn` mark, and `exhaust_hero`, undone by `_refund_activate_costs` on retraction), and **`_pay_sacrifice_costs`** for the sacrifice-style ones (`sacrifice_self`, `activate_sacrifice_self`, `sacrifice_ally`, `put_damage_self`, `activate_put_damage_self`, `put_damage_ally`, `rfg_allies`). Paying the exhaust costs at resolution left the source and the hero READY while the power sat on the chain, so the same power — or two `exhaust_hero` powers off one hero — could both be announced and both resolve off a single exhaust. Paying the SACRIFICE costs at resolution was a rules deviation with a visible symptom: an opponent could see a source sitting in play with its own "destroy this" power already on the chain, and could waste removal on a body that was already committed to dying. **Three consequences of paying them at announcement, all intended.** (1) The announcement becomes **non-retractable** — a destroyed card can't be un-destroyed, so `_pay_sacrifice_costs` sets the `_cost_paid_irreversibly` params mark that Sever the Cord already used; 707.2's rewind is about failing to FINISH announcing, not about a voluntary take-back. (2) **The source is usually gone by resolution**, which is why `_resolve_use_ally_power` deliberately has no `is_in_play` guard on it — per **707.3** an effect exists independently of its source, so the link resolves in full either way. (3) **Mezzik Darkspark's X** ("the ATK of the destroyed ally") is captured as the ally dies and rides the action as `_sac_atk`, since resolution can no longer see it. Destroying the source at announcement can also fire its own `on_destroyed` trigger during submission; that queues a choice which the priority gate drains like any other destruction. New `draw` effect draws `AMOUNT` cards.
- **Slot uniqueness (414.3b) and hands (406):** **`get_wielding_violation` is the one answer** — it weighs a player's whole hero row against both caps at once. See the **Wielding** section under Card uniqueness for the model. A violation sets `pending_equip_sacrifice_player`/`_ids` and emits `equipment_sacrifice_required`; resolve via `StackResolver.choose_equipment_sacrifice()` (called directly, not through the stack — same pattern as pet sacrifice), which re-asks the whole question rather than shrinking the id list. `can_submit` blocks everything else while pending. Reached from two places: `_check_equipment_uniqueness` for a card that just ARRIVED (the `pending_uniqueness_ids` queue), and the per-player sweep in `drain_uniqueness_checks` for 406.2b, where a card LEAVING is what caused it.
- **UI:** `input_router` `_action_type_for` maps Equipment → `play_equipment`; the context-menu "Activate Power" entry now covers hero_row equipment; equipment-sacrifice mode mirrors pet-sacrifice mode (red highlight, `start_equipment_sacrifice_mode`). `playtest.gd` handles `equipment_sacrifice_required` (AI keeps highest-cost) and the pass button shows "Destroy equipment". Hero_row rendering already spreads non-hero cards, so equipment displays with no renderer changes.
- **AI:** BaseAI now generates `play_equipment` (via `_action_type_for`) and equipment activated powers (`_get_ally_power_actions` scans hero_row too). The `draw` power is skipped when the hand is already full. This is simple-heuristic level (FullRandomAI picks among legal actions; GenericAI still prioritizes safe kills first) — the AI plays the robe and may draw with it, but doesn't reason about hero-exhaust tempo. Covered by `_test_ai_plays_equipment`.
- Tests: `_test_mooncloth_robe_power`, `_test_mooncloth_robe_hero_exhausted`, `_test_equipment_slot_uniqueness` in `test_scenarios.gd`.

### Armor damage prevention (rule 717.2c) — the prevention point

Prevention is a **decision point at the moment a damage packet would hit a hero** — never a chain action ("None of this uses the chain"), and never pre-committed. Direct-call pattern like the strike point:

- **The packet pipeline (`StackResolver.defer_packets`)**: EVERY effect that deals damage — instants, abilities, ally/hero powers, enter-play effects, totem triggers, end-of-turn burns, death-trigger AoE — hands its packets (`{source, target, amount, …hooks}`) to `defer_packets(state, db, packets, after, recursive_destroy)` instead of calling `GameLogic.deal_damage` (see the INVARIANT comment on `deal_damage`). If a packet would hit a hero whose controller has ready DEF>0 equipment (`get_ready_def_armor`), the point opens before the group lands; otherwise the group lands immediately (identical to dealing directly). Groups queue (`pending_prevention_deferred`); per-packet hooks run post-land off the damage actually DEALT: `riders` (Frostbolt restrictions), `discard_per` (Mind Spike/Blast, Ismantal), `drain_heal_per`/`drain_heal_to` (Steal Essence). After-hooks: `"totem_next"` opens the next queued totem trigger. **This makes new damage effects armor-preventable by construction — never call `deal_damage` from a resolution.**
- **Combat** keeps its own open site: when the defend window closes, BEFORE `_do_combat_conclusion` (`_combat_prevention_offers` mirrors the conclusion's damage math incl. Long-Range; both heroes can get sequential offers in a hero-vs-hero fight). Conclusion then runs from `choose_prevention` (resume `"combat"`).
- **Resolution:** `StackResolver.choose_prevention(state, armor_id, db)` — exhausts the armor, adds DEF to `PlayerState.damage_prevention`, and **re-opens the point** while damage remains and more ready armor exists ("you may exhaust another equipment, and so on"). `""` = take the remaining damage. `can_submit`/`pass_priority` hard-block while `pending_prevention_player` is set. Event: `prevention_opened` (re-emitted with the reduced amount per exhaust).
- **`GameLogic.prevent(state, db, source, target, amount, opts)` is the ONE place prevention is applied** (rule 717.2), called from `deal_damage` before any damage is placed. It returns `{"amount", "events"}` — what actually reaches the target plus the `damage_prevented` events — and applies, in order: unpreventability (short-circuit, absorbs nothing), character-side shields (Brother Rhone), **instance-scoped granted shields** (Bestial Wrath's `prevent_all_damage` Buff — source-agnostic and this-turn; `_prevention_offer` also suppresses the armor point for an already-shielded target), then the armor pool. `opts` carries `unpreventable` (explicit override; otherwise DERIVED from the source, so new damage effects respect Lionheart Helm by construction) and `combat_attack`. **Unpreventable damage consumes no shield** — an unspent armor pool and a Rhone-style shield both survive it.
- **Consumption:** unchanged — `GameLogic.deal_damage` absorbs from the pool when the target is the controller's **hero** (allies are never protected), emitting `damage_prevented`. Excess DEF is wasted: the pool is cleared right after the packet lands. `discard_per_damage` / `drain_heal_per_damage` / whelp-bounce / `on_combat_damage_to_hero` all key off damage actually DEALT, so full prevention (packet ceases to exist, 717.2b) fires none of them.
- **AI** (`BaseAI.choose_prevention(state, db, player_id) -> String`, called by the scene/sim at the point): exhaust the highest-DEF ready armor for which `remaining >= DEF − 1` (avoids wasting big armor on chip damage); one armor per call, the re-opened point asks again (6 incoming vs DEF 3 + DEF 1 → both get used).
- **UI (playtest.gd):** `prevention_opened` → `_handle_prevention` — AI auto-resolves; a human gets the centered choice popup ("N damage incoming — exhaust armor?" with one button per ready armor + "Take the damage"), armors highlighted and clickable (`_in_prevention_mode`). Board-public, so the off-screen hotseat player is prompted inline too.
- Tests: `_test_pads_block_combat`, `_test_pads_block_decline`, `_test_pads_block_instant`, `_test_pads_block_enter_play_damage`, `_test_pads_overblock_expires`, `_test_ai_armor_block_heuristic`, `_test_prevention_noncombat_sources`, `_test_prevention_reduces_discard_per_damage`.

### Weapons & striking (rules 303, 602.1, 602.3) — hero combat

First cards: **Krol Blade** (`azeroth_331`, Weapon—Sword, Melee 1H, 3 ATK, strike cost 1, vanilla) and **Gorebelly** (`azeroth_9`, Horde Warrior hero, 30 HP, flip: pay 1 → next melee strike this turn costs 3 less).

- **Recipe:** `equipment:melee_weapon:0|strike_cost:STRIKE_COST`. Weapons play via the normal `play_equipment` path into the hero row; slot uniqueness reuses `_check_equipment_uniqueness`.
- **Strike points (don't use the chain):** striking is legal at exactly two moments — as the combat step starts, for the **attacking** player (602.1: in `_resolve_propose_combat`, after the attacker exhausts, BEFORE the attack window opens) and as the defender enters combat, for the **defending** player (602.3: in `_open_defend_window`, after the protect point, BEFORE the defend window). If the wielder is a hero whose controller has a ready, affordable weapon (`get_strikeable_weapons`), `pending_strike_player/_weapon_ids/_side` are set and `strike_point_opened` fires; `can_submit`/`pass_priority` hard-block while pending. The scene resolves via `StackResolver.choose_strike(state, weapon_id, db)` (direct call, like `choose_protector`; `""` = decline). The strike exhausts the weapon + pays strike cost (`weapon_struck` event), then the held window opens.
- **Strike modifier (303.2b):** `GameState.combat_struck_weapons` (wielder → weapon ids) feeds `get_atk` live (+weapon ATK, never cached); cleared in `_do_combat_conclusion` (303.2a). Only heroes are wielders; the hero may be exhausted; one weapon per combat (303.2c). A defending hero that strikes deals combat damage back (Long-Range attackers still zero it).
- **`combat_struck_weapons` is a record of what was STRUCK, not of what is still ASSOCIATED.** Nothing ever prunes it — the resolver clears the whole dictionary at the conclusion — while **303.2a** ends an association the moment the weapon "becomes a different card (415.9a), changes controllers, stops being a weapon, or if that wielder is removed from combat". So a weapon **destroyed in the attack or defend window** is still in that list at the conclusion but is no longer part of the strike modifier. **`StackResolver._associated_struck_weapons` is the ONE read** that reconciles the two (over `GameState._is_associated_weapon`, which `get_atk` (3b) and `_combat_damage_type` already use for the +ATK and the damage type), and `_do_combat_conclusion` filters through it **once, at the capture point**, so all five named-weapon conclusion triggers inherit it and a new one cannot forget. **Two rules say the same thing** and both matter: the hero did not deal combat damage *"with"* that weapon (303.2a), and the destroyed card's triggered power is inactive out of play (**703.3** — NOT 707.3, which protects an effect already on the chain; nothing was ever put there). Destroying a struck weapon mid-combat is therefore a real answer to Brain Hacker / The Shatterer / Flame Wrath / Thrash Blade / Anger Management as well as to the +ATK, which is the counterplay the response window exists for. `_struck_weapon_grants_long_range` (Ancient Bone Bow) reads it too — Long-Range is half of the same strike modifier. **Annihilator needs no filter** and never did: `is_damage_unpreventable` iterates the wielder's hero_row and checks membership, so a destroyed weapon simply isn't there to find. Test: `_test_struck_weapon_destroyed_mid_combat`.
- **Legal attackers:** the `get_legal_attackers` 0-ATK hero gate now also admits a hero with an affordable strikeable weapon — so a hero is an available attacker only when the strike is actually payable (opponent resources are public, so AI forecasting works both ways).
- **Gorebelly flip** (`melee_strike_discount:3`): sets `PlayerState.melee_strike_discount`; `get_strike_cost` applies it to Melee weapons; consumed by the next melee strike, cleared at every turn start. AI only flips when net save > 0 and the discounted strike is payable (`_strike_discount_worth_it`) — never with Krol Blade (strike 1).
- **AI** (`BaseAI.choose_strike_weapon`, called by the scene/sim on `strike_point_opened`): attacking → always strike with the highest-ATK offered weapon; defending → strike when the counter-damage kills the attacker OR the attacker is the opponent's LAST legal attacker (nothing left to save it for), hold otherwise; never strike defensively vs Long-Range. `BaseAI.forecast_atk` (get_atk + best strikeable weapon) feeds attack proposals, `combat_trade_value`, and `find_safe_lethals` on both sides.
- **UI (playtest.gd):** strike point mirrors the protect point — inline buttons over the pass bar ("WeaponName (+ATK, cost)" / "Don't strike"), weapon highlighted and clickable; `_drain_passes`/`_schedule_next_turn` stall while `pending_strike_player`/`_in_strike_mode`.
- Tests: `_test_weapon_attack_strike`, `_test_weapon_defend_strike`, `_test_strike_gates_and_gorebelly_discount`, `_test_ai_strike_decisions`.

---

## Hotseat / Duel Table (playtest.gd)

Two humans on one screen: menu Player 2 type "Human (hotseat)" (both human ⇒ `_hotseat`).
`_local_player` is the seat the screen belongs to — hand visibility (`BoardRenderer.set_perspective`
+ `refresh_hand_visibility`) and input (`InputRouter.setup`) follow it; every formerly
p1-hardcoded UI/turbo/wrap-up check in playtest.gd now uses `_local_player` (so a single
human can also sit in the p2 seat vs an AI).

- **Rotating camera (TTS-style):** the board is world-space seen through `_camera`
  (Camera2D, `ignore_rotation = false`); ALL UI lives in the `_hud` CanvasLayer (layer 10)
  and never rotates. `_orient_camera(pid, animate)` turns the view 180° about
  `BOARD_PIVOT` (960,475) for the p2 seat (rotated camera pos = `2*PIVOT − (960,540)`).
  Called from `_begin_handoff` (animated, while the overlay is up), `_set_local_player`,
  and game setup (a single human seated at p2 vs AI gets the flipped view all game).
  `BoardRenderer.view_rotation_degrees` mirrors the camera so transient world overlays
  (targeting cursor, floating damage/heal numbers) counter-rotate and drift up-screen;
  the Alt+hover inspector lives in its own CanvasLayer (15). **Mouse → world must be
  camera-aware:** `CardNode` uses `get_global_mouse_position()`, `BoardRenderer` (extends
  Node, not CanvasItem) uses `_world_mouse()`; never use the raw viewport mouse position
  for world positions. New UI elements go in `_hud` (`_add_label(..., hud=true)`), new
  board elements in the scene root.
- **Handoff timing:** in hotseat the handoff fires at the START of the outgoing player's
  end phase (`phase_changed` → "end"), so the incoming player gets the wrap-up priority
  window (instants with leftover resources) plus their ready/draw on their own screen.
  `_stop_for_end_window` (set on confirm) keeps Turbo from auto-passing that window;
  cleared on their pass or the next phase change. If the outgoing player is over max
  hand size (wrap-up discard needs THEIR hand, rule 503.2a), the end-phase handoff is
  skipped and the `turn_changed` handoff below covers the switch instead. Ctrl+Enter
  is an alias for Ctrl+Space (wrap up / end turn).
- **Handoff:** on `turn_changed` to the other human, `_begin_handoff` hides BOTH hands
  (perspective sentinel `"__handoff__"` matches neither hand zone), sets `_handoff_pending`
  (blocks `_try_pass`, `_schedule_next_turn`, `_drain_passes`, `_maybe_turbo_pass`,
  `_do_ai_turn`, `_do_turbo_pass`, all key input; `CardNode.input_blocked` blocks clicks)
  and shows a fullscreen confirm overlay. Confirming runs `_set_local_player` then resumes.
- **Mulligan:** humans decide sequentially, each behind their own handoff
  (`_mulligan_queue` / `_advance_mulligan_queue`; `_mulligan_current` owns the panel).
- **Ambush (always on — there is no stance selector):** a priority window STOPS
  when the off-screen player has a legal instant
  response (`_offscreen_has_play` probes the router with `local_player` swapped);
  with no legal response it auto-passes through the same paths that drive AI
  (`_do_ai_turn` null-AI branch, `_drain_passes` hotseat branch). The old
  per-player Passive/Ambush stance is gone: Passive existed to skip these windows
  back when instants were rare, and now that they are common, auto-passing a real
  decision point is simply wrong.
  `_enter_ambush_mode` points the InputRouter at them (rules make only instant-speed
  plays legal off-turn) with YELLOW highlights (`AMBUSH_HIGHLIGHT`), while the renderer
  perspective stays with the seat — their hand stays face-down, a playable card's front
  shows only while hovered (`_on_card_hover_scene`). The stop covers combat windows AND
  the CHAIN-response point right after a combat proposal (before the attack window) —
  where Litori's freeze / Exhaustion can still fizzle the proposal via the 601.3 recheck.
  Critical guard: the ambush stop re-points the router at the responder DURING the
  submission's own event emission, so `InputRouter._pass_own_proposal` also checks
  `action.source_player != local_player` — without it the proposer's auto-pass fires
  through the re-pointed router, spends the responder's priority, and resolves the
  proposal unanswered. To skip without revealing anything the ambusher presses
  **their OWN pass button** — the mirrored one above the line, which
  `_update_opponent_pass_btn` arms ("Skip window", yellow) for the duration of the
  stop and leaves inert as a status light the rest of the time (this replaced a
  free-floating top-right Skip button). Mode exits when priority leaves the ambusher
  (`_refresh_ui` guard) or on Skip; `_drain_passes`/`_schedule_next_turn` freeze while
  `_in_ambush_mode`.
- **Mandatory-choice routing (`_route_choice`) — the one funnel:** the engine
  already addresses every pending choice to a specific player
  (`pending_*_player`, and `pending_reveal_pick_chooser` where the decider differs
  from the owner), so the scene's only job is turning "who decides" into "how do I
  collect it here". `_route_choice(decider, visibility)` returns:
  `"ai"` (decider is an AI — the caller auto-resolves via the AI hook),
  `"local"` (the human in this seat — render inline), or
  `"peek"` (a human who is NOT in this seat — hotseat: `_enter_choice_peek_mode`
  re-points the InputRouter at them so their clicks resolve the choice).
  `visibility` is `"private"` (a mandatory discard — their hand stays face-down
  with one-card-at-a-time hover peek, gated on `_choice_peek_hides_hand`) or
  `"public"` (The Princess Trapped's reveal — both players are meant to see the
  cards, so nothing is hidden and no handoff happens). `_try_pass` is hard-blocked
  while peeking (the seated player's Space must not act through the re-pointed
  router); exits via `_exit_choice_peek_mode` (`_on_discard_mode_ended`, and the
  reveal browser's confirm) — router back to `_local_player`, hand visibility
  re-hidden. **A network build replaces the `"peek"` branch alone** (serialize the
  choice, await the remote player's answer); no card-level code changes. New
  mandatory choices should go through this funnel rather than adding another
  `if _hotseat and pid != _local_player` branch.
- **Hand hover magnify:** the local player's own hand cards scale ×1.2 (`HOVER_MAGNIFY`
  on top of `HAND_CARD_SCALE`) + z-bump while hovered; hover/unhover signals are wired
  in `_spawn_card_node`.
  Protect / strike / ready points are board-public and still stop for the choice inline.
  Known v1 limits: a totem trigger owned by the off-screen player is resolved on the
  shared screen (social contract).
- **Wrap-up burst (Ctrl+Space = "end my turn", one press):** ending a turn spans
  FOUR priority windows (502.2 / 503.1) — your action window, the opponent's
  action window, your end-phase window, the opponent's end-phase window — and
  only then the wrap-up step (503.2, discard to max hand, no priority window).
  `_wrap_up_active` is the one-press burst that carries you through the ones that
  aren't real decisions. **Which ones those are, and why, is documented in full at
  `_end_phase_has_consequences` / `_wrap_up_skippable_window` in playtest.gd —
  read that block before widening or narrowing the burst.** In short:
  - **Your end-phase window is always inferred** from the press — you already
    declared you were done (`_maybe_turbo_pass` / `_do_turbo_pass` carry the burst
    through `_is_p1_main_action_window` instead of stopping at it).
  - **The opponent's action window is skipped only when the end phase is inert.**
    Both of their windows offer them the same options (non-turn player ⇒ instants
    only) and the end-phase one is strictly better for them — acting early hands
    you priority back at *sorcery* speed — so normally nothing is lost. **But
    `TurnManager._enter_end` resolves every end-of-turn trigger before opening
    that later window**: Infernal's burn, Venomstrike's victim sweep (rule 703.3 —
    killing it first is the printed answer), Thysta's idle-turn burn. So with any
    in-play card carrying an `end_of_turn_*` segment the stop is preserved —
    that window is the last one in which those can be answered.
  - **The opponent's end-phase window always stops** (via the ambush stop when
    they hold a legal play). That's the one real decision.
  - **The burst dies the moment the opponent adds a chain link** (`_drain_passes`,
    both the "stop" and the "no legal response" branches): your "I'm done" was a
    statement about the board as it stood, and once their link resolves you get a
    genuine sorcery-speed window back and must stop at it.
- `_played_this_action_phase` is a per-player Dictionary (was `_p1_played_this_action_phase`).

---

---

## Graveyard browser (playtest.gd `_open_gy_dialog`)

The one modal used by every graveyard/deck search — quest rewards, hero powers
(Sen'zir), ally powers (Ophelia), hand abilities (Ancestral Spirit,
Call the Spirit, Cannibalize), the reveal-and-pick quests, and the read-only examine/Alt-peek.

- **Sections.** The body is a VBox of sections (`_gy_body`), each an optional
  heading plus its own grid. A search whose requirement is `owner:both` is
  split into **Your graveyard** / **Opponent's graveyard** — a flat grid gave
  the player no way to tell whose card was whose, which is the whole decision
  for Cannibalize and Ophelia. An empty side still renders its heading with
  "— empty —" so "nothing over there" is visible rather than inferred. Every
  other search passes no sections and renders exactly as before.
- **Confirmation step.** `owner:both` searches also set `_gy_ask_confirm`:
  Confirm raises a centered "Remove 3 ally cards from the game and heal 6
  damage?" popup (`_show_gy_confirm_popup`, z 25 — above the browser's
  dimmer/panel at 19/20) before anything is submitted. The heal clause appears
  only when the card carries `rfg_heal_per_card`. **Cancel is free**: nothing
  has reached the engine, so the browser is still open with the selection
  intact, and Esc / right-click-outside dismisses the popup layer first
  (`_on_gy_cancel_pressed`) rather than abandoning the search.
- **Multi-select submission.** `InputRouter.confirm_graveyard_selection`
  announces `target_ids` for exile abilities (`_ability_graveyard_dest` ==
  `"rfg"`) and `target_id` for the single-pick reanimate/power/quest paths.

## Card muting (auto-pass convenience — InputRouter.muted_ids)

Any of the local player's cards can be **muted** via the right-click context menu
("Mute (don't hold priority windows)" / "Unmute"). Muting is pure UI state
(`InputRouter.muted_ids`, instance_id-keyed, cleared on a new game, shared by both
hotseat seats) — the card stays fully playable and keeps its green highlight, but
`has_any_legal_play(true)` (the `exclude_muted` variant used by Turbo layer 3 in
`_drain_passes` and the hotseat ambush stop `_offscreen_has_play`) ignores it, so a
muted card alone never holds a priority window open. Use case: an always-completable
cost-only quest or a power the player never intends to fire at instant speed otherwise
forces a "Skip" click at every window. The player can still play a muted card during
standard windows, or in any priority window another (unmuted) card keeps open.
`toggle_mute` is a context-menu pseudo-action handled in `handle_context_action`
(never submitted to the engine); `card_mute_changed` drives a 🔇 badge on the
CardNode (`set_muted`). The pass-button label (`_update_pass_btn`) still counts muted
cards as legal plays. Muting follows the instance across zones (mute a quest in hand,
it stays muted in the resource row).

### Auto-mute — the `mute_when` CSV column

Muting (see the Card muting section) stops a card holding a priority window
open. `mute_when` is the **data-driven** form: a card can declare conditions
under which playing it is *provably pointless*, and the auto-pass probes then
treat it as muted without the player having to mute it by hand.

**It is PURE UI DATA and changes no rule.** Nothing in `game_logic/` reads it,
the card stays fully playable and green-highlighted, and `has_any_legal_play(false)`
(the pass-button label) still counts it. Being wrong only costs a stray "Skip"
click — never a card the player can't play. That is why the interpreter lives in
`InputRouter._mute_condition_holds` and not in the resolver.

The column is the 20th, which already existed unnamed and empty on every row —
so adding it needed no migration and no row gained a field. Value is a
`+`-joined list of tokens (the EXTRACOST convention); the card is auto-muted
when **any** token holds. `_is_inert_play` evaluates them for any card, ahead of
the two hard-coded hero weapon-bonus cases that predate the column.

| Token | Muted when | Cards |
|---|---|---|
| `end_phase` | `state.phase == "end"`, either player's | Lynda Steele (`dark_portal_178`, as `end_phase+own_turn`) — her "target ally must attack this turn if able" is a **600.2 pass-priority lock** that bites in the target controller's ACTION phase, and no ally can attack in the end phase, so using it there does nothing |
| `opponent_turn_pre_end_unless_discard` | it is an **opponent's** turn AND the phase is not `end` AND no discard is heading for the local player | Zapped Giants (`azeroth_361`), Kibler's Exotic Pets (`azeroth_355`), Big Game Hunter (`azeroth_348`) — the reveal-and-draw quests — plus every other quest whose reward is a **draw** with nothing timing-sensitive attached: Crown of the Earth (`dark_portal_289`), Your Fortune Awaits You (`azeroth_360`), Into the Maw of Madness (`azeroth_353`), In Dreams (`azeroth_352`), A Donation of Wool (`azeroth_351`), Battle of Darrowshire (`azeroth_347`), The Love Potion (`azeroth_356`), Lazy Peons (`dark_portal_303`), Hidden Enemies (`dark_portal_302`), Poison Water (`dark_portal_305`) — plus **Earthbind Totem** (`azeroth_107`), whose "opposing allies can't ready" aura is a static effect with no reveal or draw at all: there is simply no reason to land it before the opponent's end phase, the last moment before it starts locking their NEXT ready step — and It's a Secret to Everybody (`azeroth_354`), whose reward is a deck-stacking LOOK rather than a draw, but whose timing question is identical: the mute defers it to their end phase, which is immediately before your own ready and draw step, i.e. exactly when you want the deck stacked. **Four draw quests are deliberately NOT muted**, and `_test_mute_when_column` pins that too: Torek's Assault (`azeroth_345`) is gated on "your hero was damaged by an ally this turn", and The Perfect Stout's (`dark_portal_293`) "can't attack" mode only bites in the target controller's action phase — for BOTH, the opponent's turn IS the window the mute would hide; A New Plague (`dark_portal_304`) and Thwarting Kolkar (`dark_portal_309`) carry `require_turn_player` and are already illegal off-turn. The Defias Brotherhood (`azeroth_340`) and Counterattack! (`azeroth_343`) are left unmuted as a judgement call — their ally-count gates flicker DURING the opponent's turn, so an auto-pass could carry the player past the moment the gate was true. If you want the cards before the opponent acts you complete on your OWN turn; otherwise you would rather wait for **their end phase**, when they can no longer attack what you commit. Both exceptions are named in the token: their end phase is never muted, and an **incoming discard** un-mutes it at any window, because with one valuable card in hand you may want to draw first and have something else to pitch |
| `own_turn` | it is the controller's OWN turn | Lynda Steele — the same card, on the other axis: her 600.2 lock constrains the TARGET controller's action phase, and the grant lasts only "this turn", so aimed at an opposing ally on your own turn it expires before their action phase arrives. Her full value is `end_phase+own_turn`, which is also the first card to use more than one token |
| `opponent_turn` | it is an OPPONENT's turn — the exact inverse of `own_turn` | For the Horde! (`azeroth_344`), Rayder (`azeroth_45`), Ryn Dreamstrider (`azeroth_214`) — a "+ATK **while attacking** this turn" grant is dead off-turn, since in a duel you can only attack in your own action phase and the grant expires with the turn. **These three used to carry `require_turn_player`**, which made them ILLEGAL off-turn — a deviation, since the printed cards restrict no timing. The mute buys the same quiet windows without it |
| `outside_combat` | **no combat is happening** — no attack/defend window, no protect point, no `combat_attacker`, and no `propose_combat` link on the chain | Ravenous Bite (`azeroth_44`) — every use of the "+3 / -3 ATK this turn" swing is a COMBAT trick: turning a defend window around, pumping the attacker before the protect point to Skewer with it, or shrinking an attacking ally so the hero takes less. Outside combat both buffs just expire at end of turn having changed nothing. Note the CHAIN check is separate and not redundant: `combat_attacker` is not set until the proposal RESOLVES (602.1), so without it the response window to a proposal — a real window, where the pump is legal — would be muted |
| `no_combat_proposal` | there is **no `propose_combat` link on the chain** | Wing Clip (`dark_portal_42`) — the card is an INTERRUPT, and the one window worth holding open for it is a response window to a combat proposal. Once the attack window is open the interrupt moment has passed (602.1), and outside combat the "this turn" lock expires before the opponent's next attack step. Legality is untouched — the 1 melee damage is always a real, if small, play. Note this is **narrower** than `outside_combat` (Ravenous Bite), which stays lit for the whole combat step |
| `hero_not_defending_vs_ally` | the card's controller's hero is **not the settled defender against an attacking ALLY** — no open defend window, the defender is somebody else, or the attacker is a hero | Ghost Wolf (`azeroth_110`) — Point Blank's `hero_not_defending` narrowed by one more clause, because the effect removes **allies only**: a defend window against an attacking HERO is still a window in which the power resolves into nothing. Per 602.3 the attack window is muted too, our hero being merely a *proposed* defender there. **The card stays perfectly legal everywhere** — see the `remove_attacking_allies` effects-table row for why refusing the announcement would repeat the For the Horde! deviation — this only stops it holding priority windows open, which matters because the power is free and otherwise green at every window |
| `no_opposing_ally` | there is **no ally in any opponent's ally_row** | Psychic Scream (`azeroth_85`) — "each opponent puts three allies from his party into their owners' hands" is **non-targeted**, so the highlight probe can never dark it (there is no target to be missing), and at instant speed it would otherwise hold open every one of the opponent's priority windows. With nothing on their board it resolves into nothing. Legality is untouched — the card stays perfectly playable |
| `no_armor_in_play` | there is **no legal armor anywhere on the board** (either player's — the 706-filtered `get_destroy_kind_candidates(…, "armor")` pool is empty) | Expose Armor (`azeroth_98`) — X target armor, X being the additional cost paid, so with nothing to break 707.1d caps X at 0 and the card is legal (it announces no targets at all) but does literally nothing. Either party's armor counts: the printed text carries no “opposing” clause, so a human may break their own, and the card is not pointless while ANY armor exists |
| `no_rfg_cost_cards` | the card carries a `play_cost_rfg_graveyard` segment and **its own graveyard holds nothing matching the tag** | Expose Armor — the same question from the other end: an empty pool can only pay zero, and for this card a zero cost buys zero targets. Deliberately **NOT** on Eviscerate, which still deals its flat 2 with an empty graveyard and is a perfectly good play there |
| `empty_hand` | the card's controller has an empty hand | Moonshadow (`azeroth_6`) — "shuffle your hand into your deck, then draw that many cards" shuffles nothing and draws nothing at hand size 0 |
| `hero_not_defending` | the card's controller's **hero is not the settled defender** — no open defend window, or the defender is somebody else | Point Blank (`dark_portal_37`) — its whole effect hangs on "If your hero is defending", and per 602.3 that is false everywhere but an open defend window, the attack window included (there the hero is only a PROPOSED defender). So anywhere else it resolves into nothing. **The card stays perfectly legal there** — see the `require_hero_defending` effects-table row for why refusing the announcement would repeat the For the Horde! deviation — this only stops it holding priority windows open. Note the mute is *narrower* than "no combat": during the attack window the card is muted even though an attacker exists and it is legal to play |

**Adding a token:** add a `match` arm to `InputRouter._mute_condition_holds`, a
row to this table, and the token to the `KNOWN` list in
`_test_mute_when_column` (`test_deck_manager.gd`) — that test also pins every
shipped value against the REAL database, because a typo in this column is
otherwise **completely silent**: the card just keeps holding windows open.

`_discard_incoming` is the incoming-discard heuristic behind the quest token. It
checks a pending discard plus any opposing chain link whose source carries a
discard-causing key (`_DISCARD_KEYS`: `discard_opponent`, `discard_per_damage`,
`attach_discard_controller`, `mark_destroy_discard`), reading the same
positional convention as BaseAI's chain scanners. It is deliberately cheap —
it only decides whether a window is held open. `discard_from_hand` is
deliberately NOT in the set: that is a card discarding its own controller
(A Donation of Wool), not an incoming threat.

**Both auto-pass probes apply it.** `has_any_legal_play` filters
`get_playable_card_ids()` through `_is_inert_play`, AND so does its
activated-power loop — that second loop is broader (it skips the target check),
so without the same filter a card the first loop muted would be re-admitted.


---

## Attachment spread (renderer view state — BoardRenderer `_spread_hosts`)

A host with two or more attachments (rule 400.5) stacks them at
`ATTACH_STACK_GAP`, leaving each one ~75% buried — readable as "something is
attached", but only the outermost card has a usable click strip. That breaks a
targeted effect which may legally name ANY of them (Lafiel / Kavai / Confessor
Mildred destroying target ability, Vestia returning one, Stoneform's
multi-pick): with a friendly Mark of the Wild and an opposing Rake on one
Avanthera, the player could only reach whichever happened to be on top.
**Spreading** fans the stack so every attachment exposes half its height.

**It is PURE VIEW STATE and changes no rule.** `attached` is a real zone, but
WHERE the node sits is not a rules question — nothing in `game_logic/` sees it
and no test scenario changes. The flag lives in **`InputRouter.spread_hosts`**
(the `muted_ids` precedent: the router owns it because it builds the context
menu and needs the current state for the label) and the **renderer owns the
layout**, pushed across by `attachment_spread_changed` /
`attachment_auto_spread_updated` → `BoardRenderer.set_attachment_spread` /
`set_auto_spread_hosts`. `toggle_attachment_spread` is a context-menu
pseudo-action handled in `handle_context_action` and never submitted to the
engine. Session-level, both hotseat seats, cleared on a new game.

- **Two sources, OR'd by `_is_spread`.** The manual Spread/Stack toggle, and the
  **auto-spread** set recomputed in `refresh_highlights`: a host with 2+ of its
  attachments in the current legal-target set is fanned for the duration of the
  flow. That is the case the player actually hits, and cancelling a cast to
  spread by hand and starting over is three steps at the wrong moment. It needs
  no "targeting ended" hook — during targeting `get_playable_card_ids` returns
  the legal TARGETS, and outside it returns playable cards, none of which is in
  the `attached` zone, so the set empties and the fan collapses by itself.
- **The geometry has to be non-overlapping, not merely more visible.**
  `CardNode._input` does its own rect test rather than relying on z-ordered
  Area2D picking, so **every** card under the pointer sees the click and a
  geometric overlap is genuinely ambiguous — z_index would not fix it. The
  spread gap is half an attachment's height, so each card's exposed strip is
  exactly the half sticking out past the one in front of it and no two hit rects
  overlap. The first attachment is pushed clear of the host itself (peek = the
  host's own half-height), read off the host node because a hero renders at
  `HERO_CARD_SCALE`.
- **z is now explicit** (`_update_host_z` + `_move_attachments_with_host`): host
  at `N+1`, attachment `i` at `N-i`, so nearer-the-host draws in front and the
  whole fan sits above the neighbouring rows a spread stack reaches into.
  Previously attachments all sat at z 0 and their draw order was scene-tree
  order. A detached node's z is reset to 0.
- **The entry only appears on a host with 2+ attachments** (`attachment_count`):
  one attachment already has a clickable strip, so there is nothing to spread.
  It is offered on **either player's** host — their board is where a
  destroy-ability target usually sits — and is the only context entry an
  opposing card ever gets. Derive the state, never store it.
- **The flag is pruned** in `refresh_highlights` (and on detach in the renderer)
  once a host drops below two attachments, so a card whose attachment died with
  it can't keep a stale "Stack attachments" entry.
- **Known limit:** `CardNode._input` keeps attachments click-through unless
  highlighted, so a *manually* spread attachment that isn't a targeting
  candidate still passes clicks to its host. Alt+hover inspects it (hover is not
  gated); the targeting case, which is the point, is covered by `_is_highlighted`.

---

## Compulsion / taunt families (rules 600.2, 600.3, 601.2c-d) — four different things

"Taunt" is not one mechanic in this game. Four independent modifier families
look alike on the card and behave completely differently, and mixing them up is
the easy bug. **Check which one a new card is before reaching for an existing
flag.** All four are read live and never cached.

| | What it constrains | Enforced in | Cards |
|---|---|---|---|
| **"must attack if able"** (600.2) | The controller's **PASS**. Not what it attacks, not the order of their actions. | `must_attack_blocks_pass` → the gate in `_pass_priority` | Lynda Steele, Mocking Blow (clause 2 of 3) |
| **"can attack only X if able"** (601.2c-d) | The legal **DEFENDERS** of one attacker. Doesn't force anything. | `get_legal_defenders` (specified-defender set) **and** the 601.3 re-check (`_attacker_narrowed_away_from`) | Mocking Blow (clause 3), Sarmoth (`sarmoth_taunt`) |
| **"can't attack" / "can't protect"** | Removes legality outright. | `get_legal_attackers` / `get_legal_protectors` | Litori, Frostbolt, Frost Shock, Jin'lak, Lady Jaina, Hannah |
| **"can't attack [character]"** | Removes ONE character from an attacker's legal defenders. Neither forbids attacking nor forces it — it redirects by subtraction. | `_attacker_barred_from` → `get_legal_defenders` **and** the 601.3 re-check | Wing Clip |
| **"can't attack unless its controller pays"** (600.3) | **PRICES** an attack. Neither forbids nor forces — it makes the proposal cost resources, paid at announcement (412.2) and refundable. | `attack_tax` -> `get_legal_defenders` affordability filter + the `propose_combat` arm of `submit_action` | Winter's Grasp |

Five consequences worth holding onto:

- **A "must" and a "can attack only" are orthogonal and often printed together.**
  Lynda forces an attack but leaves the choice of victim entirely to her target's
  controller — she is a tempo tax, not a redirect. Mocking Blow does both, which
  is what makes it an actual redirect: forced to swing, and only at your hero.
  Sarmoth is the mirror image — a redirect with no compulsion at all, so a player
  who simply doesn't attack is unaffected by him.
- **"Able" means ABLE, not USEFUL.** `get_legal_attackers` carries no ATK
  gate — nothing in the printed rules conditions attacking on dealing
  damage — so a **0-ATK hero with no weapon is a legal attacker** and 600.2
  therefore BINDS it: Mocking Blow really can force a defenceless hero to
  walk into the board and eat the retaliation. Gating that list would make
  the compulsion silently dodgeable AND soft-lock a compelled human (the UI
  highlight reads it, `_can_propose_combat` does not). The "don't make
  pointless attacks" judgement lives in `BaseAI.productive_attackers`; see
  the AI conventions section and `data/rules_deviations.md` "0-ATK
  characters and 'must attack if able'".
- **"Can't" beats "must."** A character under both is *unable*, and 600.2's "if
  able" therefore releases the lock. So Frostbolt answers Lynda cleanly.
- **A tax beats "must" too, and this is the subtle one.** 600.3 says a character
  under both "is unable to attack (and consequently need not attack) unless its
  controller **chooses** to pay that cost" — so the lock lifts even when the tax
  is perfectly affordable. A player is never compelled to spend resources, which
  makes Winter's Grasp a clean answer to Lynda Steele and Mocking Blow.
  `get_must_attack_ids` therefore counts an attacker as forced only while some
  legal defender can be attacked for FREE.
- **It is an INTERRUPT, not just a gate on the next proposal.** 601.3 rechecks
  the *whole* legality of a proposed combat as the proposal resolves, and 601.2a
  requires the attacker to "be able to attack the proposed defender" — so
  Mocking Blow played in response to a proposal aimed at anything but the
  specified defender **fizzles that proposal, and the attacker never exhausts**
  (Litori Frostburn's timing). `_attacker_narrowed_away_from` is the re-check;
  it shares `_defender_candidates` and `_narrow_to_specified_defenders` with
  `get_legal_defenders` so the two can't disagree, but deliberately skips
  Winter's Grasp's affordability filter — by resolution the tax is paid.
  601.2c's fallback still applies, so an unsatisfiable narrowing interrupts
  nothing. Test: `_test_mocking_blow_interrupts_a_proposal`.
- **The specified-defender set is a UNION, not a chain of filters.** Every
  `can_attack_only` source contributes to one set that `get_legal_defenders`
  intersects with the legal defenders once, then falls back to the full list if
  that intersection is empty (601.2c). Narrowing them one after another instead
  would let whichever ran last silently erase the other, and would make an
  unsatisfiable narrowing forbid combat outright — which is exactly what the
  fallback exists to prevent. The rulebook's own worked example (601.2d: Sarmoth
  + Mocking Blow) is the test, `_test_mocking_blow_stacks_with_taunt`.

Not yet implemented, and each needs its own flag rather than a reuse of the
above: 600.2a's "must attack **[a specified character]** if able" (a *combined*
must+only, e.g. Vigilant Guard), 600.2b's interaction between the two groups
(no shipped card pair triggers it yet), and 600.3a's "can't attack **or exhaust**
unless its controller pays a cost" (attacking is free of the extra cost there;
exhausting for any other reason is not — a different gate from Winter's Grasp's).

---

## Combat window rules (enforced in multiple layers)

Rule 601.1 (combat only during non-combat action phase) and rule 502.1/1199 (non-instants same) are enforced in three layers:

1. **`stack_resolver.gd` — submission guard** (`_can_propose_combat`, `_can_play_non_instant`, `_can_play_ability`, `_can_place_resource`): all check `not (combat_attack_window or combat_defend_window or in_protect_point)` and `pending_actions.is_empty()`.
2. **`input_router.gd` — highlight guard** (`get_playable_card_ids`, `can_attack` in context menu): same flags, so allies don't stay green during combat windows.
3. **`input_router.gd` — direct click guard** (`handle_card_click`, in-play ally/hero branch): `can_propose` check before calling `get_legal_attackers`, prevents entering targeting animation when `pending_actions` non-empty or combat window is open.

**Attack animation** (`_animate_attack` in `board_renderer.gd`) fires on `combat_concluded` (not `combat_started`) so the lunge plays toward the actual defender after any protector swap, not the proposed defender before the protect point.

**Cancelled combat (rule 603.1b):** when a combatant leaves play before the conclusion (Withdraw bounce, instant removal, Blink's remove-from-combat), `_do_combat_conclusion` emits `combat_cancelled` (payload `attacker_id`/`defender_id`/`reason` ∈ `attacker_gone`/`defender_gone`/`attacker_removed`) followed by `combat_concluded` with `cancelled = true` and 0/0 damage. The renderer **skips the attack lunge** on a cancelled conclusion, and `playtest.gd` shows a centered transient notice (`_show_combat_cancelled_notice` → `_show_transient_notice`, a non-blocking self-fading HUD banner) plus a game-log line. Any new "combat fizzles" path must go through this branch so the UI stays honest.

**Window-opened events must drain (playtest.gd):** both `attack_window_opened` and `defend_window_opened` handlers call `_drain_passes()`. When the *human's* pass is the one that resolves the pending action, `pass_priority` returns only the resolution events (no `priority_passed`), so nothing else re-drives the AI — priority sits on the AI forever and the game stalls. `_drain_passes()` is re-entrancy-guarded (`_draining`), so calling it from a handler fired mid-drain is safe. Any new event that hands priority to a potentially-AI player needs the same treatment.

---

## Display / layout

- Viewport: **1920×1080**, `stretch/mode=canvas_items`, `stretch/aspect=expand` (fills 16:9 window, no grey bars).
- All card spawn positions and deck back sprites are derived from `_renderer.zone_anchors` — **never hardcode a spawn Vector2**. `_spawn_zone_nodes(zone_id, color)` reads the anchor automatically. The deck back sprite loop does the same via `_renderer.zone_anchors.get("p1_deck"/"p2_deck")`.
- At startup, `_spawn_zone_nodes` is called for every visible zone: hero_row, hand, ally_row, resource_row, graveyard, chain (deck excluded — back sprite only).
- UI bar occupies y=960..1080. Board occupies y=0..950. `CENTER_X = 960`.
- **Symmetric board (all modes, incl. vs AI):** each player's hero/deck/graveyard column
  sits on THEIR right-hand side — P1 at screen-right (deck x=1820, grave x=1640,
  hero_card (1820,620)), P2 at screen-left (deck x=100, grave x=280, hero_card (100,280)).
  The game log is a HUD overlay on the left gutter (covers P2's column), hidden by
  default — L toggles it.
- **Card facing (all modes):** cards in `p2_*` zones render rotated 180° (facing P2,
  TTS-style). `CardNode.facing_degrees` is the base every rotation write composes with:
  exhaust = facing+90, ready/settle = facing. Facing is set from the zone prefix in
  `place_card_in_zone`, `_animate_move` (side change = control change), and
  `reconcile_from_state` (`BoardRenderer._facing_for_zone`). Never write a card's
  `rotation_degrees` with a bare 0/90 — always compose with `facing_degrees`.
  The hero HP bar follows the same facing: P2's bar is rotated 180° about its own
  center (`_ensure_hero_bar`), so its label/fill read upright for P2.
- **Sound** is an autoload (`game_logic/audio/sound_manager.gd`): `SoundManager.play_random("<folder>")` picks a random clip from `assets/card_sounds/<folder>/`. Wired in playtest's event handler — card draw (`SFX_CardGrab`), card play (`SFX_CardMoveFast`) and every in-game shuffle (`deck_shuffled` → `SFX_DeckShuffle`; setup and mulligan shuffle without emitting that event, so they stay silent). New SFX go on an EVENT, not at a call site.
- Pass button shows **"Sacrifice a pet [Space]"** (disabled, no color change) when `pending_pet_sacrifice_player == "p1"`.

---

## Win conditions (rules 102.1a, 410.6b)

A player loses immediately when:
- **`hero_defeated`** — their hero takes fatal damage / is destroyed. Emitted at
  the damage and destroy sites in `stack_resolver.gd`.
- **`decked`** — they are *required to draw* from an empty deck (410.6b).
  **Emptying the deck is not itself a loss** — only the next required draw is.

`GameLogic.draw_one(state, player_id)` is the single "required draw" primitive;
every draw site (`StackResolver._draw_one`, `TurnManager._draw_one`,
`shuffle_hand_into_deck_and_draw`) delegates to it, so a new draw effect gets the
decked rule for free. It emits `deck_empty` + `player_decked` and calls
`GameLogic.mark_decked`, which records the player in `GameState.decked_players`
and ends the game. Effects that merely LOOK at the deck (`reveal_pick`) are not
draws and must not call it.

If every remaining player is decked at that moment the game is a **draw**
(`GameEvent.game_drawn`, payload `draw = true`, `winner = ""`).

**The `game_over` payload carries the win condition**: `winner`, `loser`,
`losers`, `reason`, `draw`. `GameEvent.game_over_explanation(payload, names)` is
the ONE place that turns it into a sentence ("P2's hero received fatal damage.
P1 wins!" / "P2 was decked — required to draw from an empty deck. P1 wins!"),
shared by the game-over dialog, the board status line and the game log. A new
win condition adds a `reason` branch there and nowhere else.

Tests: `_test_decked_loses_the_game`, `_test_empty_deck_alone_is_not_a_loss`,
`_test_simultaneous_decking_is_a_draw`, `_test_game_over_explanations`.
`_drive_turns` stocks both decks with filler so multi-turn scenarios don't deck
out (pass `stock_decks = false` for hand/graveyard-counting scenarios).

---

## Known open issues / next work

- **Combat window AI:** the non-turn AI now plays tagged **combat instants** (Quick Strike) during attack/defend windows via `BaseAI.combat_instant_action` — see AI conventions above. It still never uses ally activated powers (e.g. Grimdron) to counter-attack during enemy combats. Future: extend the window logic to defensive ally-power plays.
- **Next cards to implement:** Check `data/cards.csv` for candidates.
- **`logic/BasicAI_behavior.txt` is legacy** and may be stale — actual AI is fully in `game_logic/ai/base_ai.gd`.
