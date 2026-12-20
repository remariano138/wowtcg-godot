# UI timing warnings

A catalogue of plays that are **perfectly legal** at the priority they are made,
but whose payoff depends on a point in the turn or the combat step that has
already passed — so making them there spends the card or the power for nothing.

## Why these live in the UI and nowhere else

The engine must **not** refuse such a play. Per rule 707.1 the announcement
sequence checks modes, X, targets and costs, and never asks whether an effect
will accomplish anything; gating it would be an engine-only restriction the card
does not print — the mistake recorded in `data/rules_deviations.md` under the
RESOLVED "For the Horde! / Rayder / Ryn Dreamstrider off-turn lockout" entry.

So a warning here changes **no rule**. It is a confirm popup and nothing more:
nothing is submitted until the player answers, and Cancel leaves the game state
byte-identical. Being wrong only ever costs one extra click.

This is the louder sibling of the `mute_when` CSV column (see the Auto-mute
section in `docs/ui/input-and-layout.md`): `mute_when` quietly stops a
provably-inert card holding
priority windows open, while a warning here stops a player **actively** throwing
a resource away on a play they meant to make count.

## How it works

- `InputRouter.timing_warning_for(source_id) -> String` — the one place a
  warning is decided. `""` = no warning.
- It emits `timing_warning_requested(source_id, text)`; the scene shows the
  confirm popup and answers with `confirm_timing_warning()` /
  `cancel_timing_warning()`.
- `InputRouter._strike_point_passed_for(player)` answers "has your strike point
  (602.1 attacking / 602.3 defending) for this combat gone by?" — the shared
  read behind every strike-related warning.

**Adding one:** add a case to `timing_warning_for`, and a row below. Hook it up
at the submission site the play goes through (today only the targetless hero
power path, `use_hero_power_direct`).

## The warnings

| Card / play | Warned when | Why |
|---|---|---|
| **Gorebelly** (`azeroth_9`) hero flip — `melee_strike_discount:3` | The player is a combatant in the live combat and their own strike point has passed: the **attacker's** from the moment the attack window opens (602.1), the **defender's** from the moment the defend window opens (602.3, i.e. after the protect point). | The flip buys a cheaper **melee strike**, and a strike is only ever possible at those two points. A player holding 1 resource against a strike-2 weapon naturally waits for the defend window to flip — by which time their own strike point is already behind them and the flip, which is once per **game**, is spent for nothing. The combat panel now lists "Atk strike" and "Def strike" as steps of their own so the order is visible before the mistake. |

Note the warning fires on the **combat** being past the point, not on the turn:
the discount lasts the whole turn, so it could still pay for a strike in a LATER
combat this turn. That is exactly why it is a confirmation rather than a block.
