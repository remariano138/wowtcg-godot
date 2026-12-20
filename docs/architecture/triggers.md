# Effets déclenchés — les quatre familles de file

Extrait de `CLAUDE.md` (découpage du 2026-12-20, contenu **verbatim**).
Voir `docs/INDEX.md` pour la carte complète de la documentation.
Un renvoi « see the *X* section » se résout par la table « Où vit chaque
section » de `docs/INDEX.md`.

Début de tour, combat, fin de tour, mise en jeu. Les quatre partagent la même
forme : une file construite d'un coup, puis des maillons de chaîne répondables.
Les types d'entrée du journal de tour sont dans `game_logic/turn_state_flags.md`.

---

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
