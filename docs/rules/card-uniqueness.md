# Unicité des cartes (règles 414.3, 406)

Extrait de `CLAUDE.md` (découpage du 2026-12-20, contenu **verbatim**).
Voir `docs/INDEX.md` pour la carte complète de la documentation.
Un renvoi « see the *X* section » se résout par la table « Où vit chaque
section » de `docs/INDEX.md`.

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

**The check is asked per-PLAYER in `drain_uniqueness_checks`, next to `check_wielding`, not per-arriving-card.** With a conditional capacity source in play the violation can be caused by a card **LEAVING** — and nothing entered play then, so no queue entry exists to hang the check on. The rulebook's own 414.1 example is exactly that case: you control Fury, Goldenmoon and Hootie; Goldenmoon takes fatal damage, and destroying her is what puts the surviving pets over capacity. A pet ARRIVING is covered too, since the sweep runs in the same `drain_uniqueness_checks` call as the queue. The scene's AI handler therefore sacrifices **one pet at a time** (`playtest.AISeat._least_valuable_pet`, the least valuable) and lets the re-emitted `pet_sacrifice_required` drive the next round — destroying every candidate but one would over-sacrifice wherever the capacity is above 1.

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
