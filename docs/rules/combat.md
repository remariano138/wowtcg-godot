# Étape de combat, fenêtres et contrainte d'attaque

Extrait de `CLAUDE.md` (découpage du 2026-12-20, contenu **verbatim**).
Voir `docs/INDEX.md` pour la carte complète de la documentation.
Un renvoi « see the *X* section » se résout par la table « Où vit chaque
section » de `docs/INDEX.md`.

---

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


## Combat window rules (enforced in multiple layers)

Rule 601.1 (combat only during non-combat action phase) and rule 502.1/1199 (non-instants same) are enforced in three layers:

1. **`stack_resolver.gd` — submission guard** (`_can_propose_combat`, `_can_play_non_instant`, `_can_play_ability`, `_can_place_resource`): all check `not (combat_attack_window or combat_defend_window or in_protect_point)` and `pending_actions.is_empty()`.
2. **`input_router.gd` — highlight guard** (`get_playable_card_ids`, `can_attack` in context menu): same flags, so allies don't stay green during combat windows.
3. **`input_router.gd` — direct click guard** (`handle_card_click`, in-play ally/hero branch): `can_propose` check before calling `get_legal_attackers`, prevents entering targeting animation when `pending_actions` non-empty or combat window is open.

**Attack animation** (`_animate_attack` in `board_renderer.gd`) fires on `combat_concluded` (not `combat_started`) so the lunge plays toward the actual defender after any protector swap, not the proposed defender before the protect point.

**Cancelled combat (rule 603.1b):** when a combatant leaves play before the conclusion (Withdraw bounce, instant removal, Blink's remove-from-combat), `_do_combat_conclusion` emits `combat_cancelled` (payload `attacker_id`/`defender_id`/`reason` ∈ `attacker_gone`/`defender_gone`/`attacker_removed`) followed by `combat_concluded` with `cancelled = true` and 0/0 damage. The renderer **skips the attack lunge** on a cancelled conclusion, and `playtest.gd` shows a centered transient notice (`_show_combat_cancelled_notice` → `_show_transient_notice`, a non-blocking self-fading HUD banner) plus a game-log line. Any new "combat fizzles" path must go through this branch so the UI stays honest.

**Window-opened events must drain (playtest.gd):** both `attack_window_opened` and `defend_window_opened` handlers call `_drain_passes()`. When the *human's* pass is the one that resolves the pending action, `pass_priority` returns only the resolution events (no `priority_passed`), so nothing else re-drives the AI — priority sits on the AI forever and the game stalls. `_drain_passes()` is re-entrancy-guarded (`_draining`), so calling it from a handler fired mid-drain is safe. Any new event that hands priority to a potentially-AI player needs the same treatment.
