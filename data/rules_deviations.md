# Rules deviations

Engine behavior that intentionally contradicts (or narrows) the printed card
text or `references/wow_rules.txt`, for traceability. Every entry here should
be reflected by a code comment at the enforcement site pointing back to this
file.

Do not add an entry for something that is merely an *implementation detail*
of a rule (e.g. how a window drains priority) — only for cases where the
engine deliberately behaves more restrictively (or more permissively) than
what the rules/card text alone would allow.

---

## NOT A DEVIATION — Point Blank is legal outside a defend window

**Card:** Point Blank (`dark_portal_37`) — "If your hero is defending, it deals
3 ranged damage to target attacker."

Recorded here because it *looks* like a missing restriction. The engine lets you
play Point Blank whenever you have priority and a legal target (some character
is attacking), including during the attack window, where the "if" clause is
false and the link resolves into nothing with the card still spent.

That is correct, on two rules:

- **707.1** — the announcement sequence is announce/reveal, choose modes, X and
  targets, pay costs, add the link. It never asks whether the effect will
  accomplish anything. The CR's own worked example for those steps is Shield
  Bash, whose "If you targeted a hero, you may interrupt…" clause is likewise
  not decided until the link resolves.
- **709.2c** — "If some of the link is impossible to perform, only as much as
  possible is performed." A false condition means nothing is performed.

Refusing the announcement would be an engine-only **use restriction** that the
printed card does not carry — the same mistake as the RESOLVED For the Horde! /
Rayder / Ryn Dreamstrider lockout above, and it would forbid a play that can be
worth making on purpose: a future "when you play a <class> ability" watcher
(Spiritual Healing's shape) pays off on the play itself, not on the effect.

The convenience is delivered without the lie: `mute_when:hero_not_defending`
stops the card holding priority windows open, and `BaseAI.combat_instant_action`
asks `StackResolver.hero_defending_condition_ok` before ever spending it.

## RESOLVED — For the Horde! / Rayder / Ryn Dreamstrider off-turn lockout

**Cards:** For the Horde! (`azeroth_344`), Rayder (`azeroth_45`), Ryn
Dreamstrider (`azeroth_214`) — each grants a "+ATK **while attacking** this
turn" bonus, and none of them prints a timing restriction.

**The deviation (removed):** all three carried `require_turn_player`, which made
them **illegal** during an opponent's turn. Nothing on the printed cards says
that; quest completion and ally activated powers are both usable at any priority
by default. It was an engine-only lockout, justified by two costs of leaving
them "legal but useless" off-turn:

1. the player had to dismiss them at every off-turn priority window instead of
   Turbo autoskip handling the pass, and
2. the AI would evaluate — and Rayder/Ryn would actually *exhaust themselves*
   for — a reward that can do nothing off-turn.

**Why it is gone.** Both costs are now paid for without lying about legality:

* Cost (1) is exactly what the **`mute_when` auto-mute column** does. All three
  carry `mute_when:opponent_turn`, so they stay legal but no longer HOLD a
  priority window open — Turbo and the hotseat ambush stop skip past them.
* Cost (2) was already obsolete for `GenericAI`, whose `decide_action` gates
  everything below its defensive hooks on `state.turn_player == player_id`, so
  `get_reasonable_actions` is never reached off-turn. `FullRandomAI` had no such
  gate and *was* still exposed; it now has the same one.

**What genuinely changed for a human player:** these three are now legal to use
on an opponent's turn, and doing so is a bad play — the reward does nothing (you
can only attack on your own turn) and Rayder / Ryn still EXHAUST themselves for
it, which is a real downside against destroy-exhausted-ally effects. That trap
is what the deviation used to remove. It is now a legal-but-bad play like any
other, which is the price of matching the printed cards; the auto-mute means
neither AI nor autoskip walks into it, only a human deliberately clicking.

**Enforcement sites:** `mute_when` values in `data/cards.csv`,
`InputRouter._mute_condition_holds` (`opponent_turn`), and the turn gate at the
top of `FullRandomAI.decide_action`. Tests:
`_test_off_turn_buffs_legal_but_muted` (test_scenarios) and
`_test_mute_when_column` (test_deck_manager), which asserts the flag is NOT
re-added — the mute would keep working and nobody would notice the regression.

**Do NOT use `require_turn_player` for this pattern any more.** It is once again
what its name says: the printed "Use only on your turn" restriction (701.1). For
a card that is merely POINTLESS at some times, add a `mute_when` token instead —
see the Auto-mute section in docs/ui/input-and-layout.md.

---

## Empty heal triggers are not queued

**Rules:** 500.2 / 708.1 — a start-of-turn triggered power triggers and its
effect is added to the chain, whether or not it will change anything. 709.2c
then resolves "as much as possible", which for a heal on an undamaged character
is nothing.

**Engine:** `TurnManager._heal_trigger_has_work` drops a *pure heal*
start-of-turn trigger from `pending_turn_start_triggers` when nothing in its
scope carries damage — the source itself (`heal_at_turn_start` /
`heal_at_each_turn_start`, e.g. Ka'tali Stonetusk, Ja'zaron), the controller's
party (`heal_party_each_turn` / `heal_party_at_turn_start`, Healing Stream
Totem, Wazzuli Wildmender), or the hero and Pets (Spirit Bond's
`turn_start_heal_hero_and_pets`, which is also dropped with no Pet in play,
since the printed condition already fails).

**Why:** the link is provably inert — `GameLogic.heal` no-ops and emits no
event on an undamaged target — so all the chain link buys is a round of passes
in every ready step of a healthy board. Nothing can be gained from responding
to it either: an opponent cannot make an undamaged character *more* healed.

**Consequence worth knowing:** the check is made once, as the queue is built,
so a heal is not queued on account of damage another trigger deals later in the
same ready step (a Searing Totem pinging the would-be heal target). No trigger
other than these is ever skipped — an inert *damage* or draw trigger is still
queued normally, because those can matter to the responder.

---

## RESOLVED — 0-ATK characters and "must attack if able"

**Rule:** 601.2 (proposing an attacker) and 600.2 ("must attack if able").

**The deviation (removed):** `get_legal_attackers` refused to offer a hero with
0 ATK-while-attacking and no affordable strikeable weapon. The comment there
called it "a practical gate, not an explicit rule", and it was: nothing in the
printed rules conditions being ABLE TO ATTACK on being able to deal damage. A
0-ATK character may be proposed as an attacker; it just exhausts and eats the
retaliation for nothing.

**Why it had to go.** The gate was not merely cosmetic once compulsion cards
existed. `get_must_attack_ids` reads that same list, so a 0-ATK character was
silently treated as **unable**, and 600.2's "if able" released the lock — Lynda
Steele and Mocking Blow could not force a defenceless hero to walk into the
board, which is exactly what those cards are for. It was also a latent soft-lock
for a human: `_can_propose_combat` never carried the gate, so a compelled player
would have had `pass_priority` refused while the UI highlight (which reads
`get_legal_attackers`) offered them no attacker to click.

**Where the judgement lives now.** "That attack accomplishes nothing" is an AI
policy, not a rule: `BaseAI.productive_attackers` is the rules list filtered by
`forecast_atk(..., true) > 0`, and every AI line that VOLUNTEERS an attack reads
it (both `decide_action` paths, GenericAI's kill/trade/chip/lethal steps, the
goad-target and strike-decision heuristics, the test suite's RandomAttackerAI).
The one caller that deliberately reads the RAW list is `_least_bad_attack`, the
600.2 compliance path — it must find a proposal even when every option is bad,
or a compelled AI would stall.

**Consequence worth knowing:** a human is now offered a pointless 0-ATK hero
attack. That is the printed rules, and it is occasionally real — a hero that is
about to gain ATK at instant speed, or one being fed to a defender on purpose.

Test: `_test_must_attack_binds_a_harmless_hero`.

## RESOLVED — Start-of-turn triggered effects, drained one at a time

**This was a deviation and no longer is.** The engine now follows 708.1a/708.1b
exactly: every waiting start-of-turn trigger is added to the chain in ONE PPP,
before anybody gets priority, and they then resolve top-down like any other
stack of links.

**Rules:** 500.2 — "when a turn, phase, or step starts, any powers or modifiers
that trigger at the start of that turn, phase, or step trigger. Triggered
effects are added to the chain during PPP (410.5)." 501.1a's "None of this uses
the chain" covers the ready step's *automatic actions* (expiries, readying,
modifier creation) — **not** the effects those actions trigger. 708.1a: the turn
player chooses the order his go on the chain, then the next player clockwise
stacks his on top. 708.1b: "no player gets priority until all waiting triggered
effects have been added to the chain."

**Engine:** `TurnManager._collect_turn_start_triggers` builds the queue grouped
by player (turn player's first) as the ready step's automatic actions finish.
`StackResolver.advance_turn_start_triggers` then adds *all* of them, looping
until the queue is empty and only then opening the single priority window. It
stops only for the announcement choices each trigger owes — the adding player's
708.1a ordering choice (`choose_trigger_order`) and a targeted trigger's target
(707.1d, `choose_trigger_target`) — and both of those hard-block `can_submit`
and `pass_priority`, which is what makes the sequence uninterruptible as 708.1b
requires.

**The order is LIFO, and that is the whole point.** The turn player's triggers
are added first, so they sit at the bottom and resolve LAST; the opponent's go
on top and resolve FIRST. That is the rulebook's own worked example at 708.1a
(Voss Treebender vs Donna Calister). The same inversion applies within one
player, which is exactly why 708.1a hands him the choice: the trigger he puts on
first resolves last. The UI says so in the prompt rather than making the player
derive it.

**The ordering choice is a repeated "which goes on next"**, not an ordering
widget. That is equivalent to naming a full order up front, and it means the
point never opens for a player with only one trigger left — there is no decision
there. Answering it is tracked by `pending_trigger_front_settled` so the point
is not re-asked for the trigger just picked.

**What this cost, and why it is still right.** Under the old sequential drain a
target could be chosen with the previous trigger's outcome already known; now
every target must be chosen before any of them resolves, which is genuinely less
friendly (you pick Searing Totem's target without knowing what the other trigger
did). That friendliness is exactly what the rules trade away for a real chain,
and holding two links at once is what lets a player respond to trigger B *before*
trigger A resolves — which the old drain could not express at all.

---

## Start-of-turn triggered effects — notes

**Rules-correct behaviour worth stating explicitly** (each was once listed
here as a deviation):

- **Infernal's trigger is respondable and its choice is made at resolution.**
  707.1 locks in only X, modes and targets at announcement; a discard is none of
  those, so per 709.2b the discard-or-give-control choice is made as the link
  resolves. Playing an instant that draws in response therefore *can* save an
  empty hand. The rulebook's own 709.2b example (Last Stand: "destroy Last Stand
  unless you discard two cards") is the same shape.
- **Killing the source in the response window does not stop the effect.** 707.3:
  an effect exists independently of its source. Destroying Searing Totem after
  its ping is announced is too late — the damage still lands. Where a clause is
  genuinely impossible without the source (Infernal's control change: a card in
  a graveyard has no controller to give), 709.2c applies instead — the link
  resolves and only as much as possible is performed, so sacrificing the
  Infernal in response escapes it entirely without any "fizzle" special case.
- **Fireball's attached host is locked in at announcement** (709.2d), so
  bouncing Fireball in response still burns what it was attached to — the
  rulebook's Kryton Barleybeard example.

**Remaining minor deviation — AI doesn't respond in these windows.** Per the AI
convention the non-turn AI passes every priority window
(`get_reasonable_actions` returns nothing for the non-turn player), so an AI
opponent won't heal or save an ally that the turn player's totem targets. A
HUMAN opponent gets the full window. Extending the window AI to defensive
instant plays is the same open item noted for combat windows.

**How to apply this pattern to future cards:** add the effects-segment key to
`TurnManager.EACH_TURN_TRIGGERS` (fires on every player's turn) or
`YOUR_TURN_TRIGGERS` (controller's turn only), and a `match` arm in
`StackResolver._resolve_turn_start_trigger`. It is respondable, armor-
preventable and 707.3-correct for free. If the trigger announces a target, add
its key to `TARGETED_TURN_START_TRIGGERS` as well. Do **not** resolve a
start-of-turn effect inline in `TurnManager` — that is the bug this framework
replaced.

---

## Watcher Mal'wi (`azeroth_269`)

**Printed text:** "When an opposing ally enters play, Watcher Mal'wi deals 1
ranged damage to it."

**Rule 501.1a / 410:** this is a triggered ability that, in paper play, is
added to the chain when the opposing ally enters play, with a priority window
before the 1 damage is dealt.

**Deviation:** the engine resolves the ping immediately, inline in
`StackResolver._bring_ally_into_play` (the same place the entering ally's own
`on_enter` effects resolve), with no chain link or priority window. Any
in-play card an *opponent of the entering ally* controls with the
`damage_opposing_ally_on_enter:AMOUNT:DMG_TYPE` flag deals its damage, then the
entering ally is checked for destruction.

**Why:** identical reasoning to Infernal / Searing Totem — no implemented card
can respond to a triggered ability before it resolves, and `on_enter` enter-play
effects already resolve inline, so a chain-based implementation would add
complexity with no observable difference. (`deal_damage` doesn't track a
combat/effect damage type, so the `:ranged` field is flavor only.)

**How to apply this pattern to future cards:** a "when an opposing ally enters
play, deal N to it" trigger uses the data-driven
`damage_opposing_ally_on_enter:N:TYPE` flag — no card id is hardcoded in
`stack_resolver.gd`. If a future trigger must be respondable, the chain-based
rework noted under Infernal applies here.

**Same deviation, same site — Stone Guard Rashun (`dark_portal_234`),** "When an
opposing ally enters play, exhaust it" (`exhaust_opposing_ally_on_enter`): also
resolved inline with no chain link or priority window, in the same watcher loop.

**Totems and tokens both trigger these watchers — this is NOT a deviation, it's
rule 305.3a:** "Totems are ability allies and count as both in all zones", so an
entering opposing Totem is an entering opposing ally. Because a Totem resolves
via `_resolve_play_ongoing_ability` straight into the ally_row and never passes
through `_bring_ally_into_play`, the watcher scan lives in its own function,
`StackResolver.fire_opposing_ally_enter_watchers`, called from **both** entry
paths. A new "opposing ally enters play" trigger must be added to that function
rather than inline in either caller, or it will silently miss Totems. Tokens
(Mya's Mechanical Dragonling, Tooga) need no special handling —
`_put_token_into_play` brings them in through `_bring_ally_into_play`.

---

## Windseer Tarus (`azeroth_271`)

**Printed text:** "When Windseer Tarus attacks for the first time each turn,
you may pay (1). If you do, ready him."

**Rule 501.1a / 602.1:** in paper play this triggered ability goes on the chain
as the combat step starts, with a priority window before its "may pay (1)"
choice is made.

**Deviation:** the engine resolves it immediately as a mandatory-style pending
choice, mirroring the weapon strike point (602.1). In
`StackResolver._resolve_propose_combat`, after the attacker exhausts and before
the attack window opens, `_open_ready_on_attack_point` sets
`pending_ready_player`/`_card_id`/`_cost` and emits `ready_on_attack_opened`;
`pending_ready_player` hard-blocks `can_submit` / `pass_priority` until resolved
via `StackResolver.choose_ready_on_attack(state, pay, db)` (a direct call, like
`choose_strike`). Readying happens inline (the attacker stays the
`combat_attacker`, so this combat proceeds; it's ready again afterward). The
"first time each turn" gate is the `attacked_this_turn` card counter, set when
the point opens and cleared at each turn's ready step.

**Why:** identical reasoning to the strike point it's modeled on — no
implemented card responds to the trigger before its choice, so a chain-based
implementation would add complexity with no observable difference.

**How to apply this pattern to future cards:** a "when this attacks for the
first time each turn, you may pay X to ready it" trigger uses the data-driven
`ready_on_attack:COST` flag — no card id is hardcoded in `stack_resolver.gd`.

**Windfury Totem (`azeroth_118`)** grants the same trigger party-wide via the
`party_ready_on_attack:COST` flag: `_open_ready_on_attack_point` falls back to
`_party_ready_on_attack_cost` (the lowest such flag among the controller's
in-play cards) when the attacker has no own `ready_on_attack`. Both sources
share the ONE `attacked_this_turn` card counter, so a character covered by both
(Windseer Tarus under a Windfury Totem) still readies at most once per turn — it
can attack + ready once, never three attacks over.

---

## Windfury Weapon (`azeroth_119`) — ready-on-strike point

**Card text:** "Attach to one of your Melee weapons. Ongoing: When you strike
with attached weapon for the first time each turn, you may pay (1). If you do,
ready that weapon and your hero."

**Rule 303.2 / 602.1 / 602.3:** in paper play this triggered ability goes on the
chain as you strike, with a priority window before its "may pay (1)" choice.

**Deviation:** the engine resolves it immediately as a pending choice, exactly
like the ready-on-attack point it mirrors. Inside `StackResolver.choose_strike`,
after a successful strike, `_open_strike_ready_point` (the struck weapon carries
a `ready_on_strike:COST` attachment, first strike this turn, affordable) sets
`pending_strike_ready_*` and emits `ready_on_strike_opened`; `can_submit` /
`pass_priority` hard-block until resolved via
`StackResolver.choose_ready_on_strike(state, pay, db)` (direct call). Paying
readies the weapon AND the striking hero inline, then opens the held combat
window (the side the strike was in). The "first time each turn" gate is the
`windfury_struck_this_turn` weapon counter, set when the point opens and cleared
at each turn's ready step.

**Why:** identical reasoning to the strike / ready-on-attack points — no
implemented card responds before the choice, so a chain implementation adds
complexity with no observable difference.

---

## Combat triggered effects — drained one at a time

**Rule 602.1 / 602.3:** each ends with the same sentence — "a priority window …
opens. Any waiting triggered effects are added to the chain, and then the turn
player gets priority." So every waiting combat trigger is added to the chain
together, in one PPP, in rule-708.1a order, and they then resolve top-down.

The rulebook's worked example (602.3) is Grunt Baranka:

> You attack Grunt Baranka with High Overlord Saurfang. Immediately after the
> protect point, both powers trigger. Saurfang's effect is added to the chain
> first because it's your turn, so Baranka's resolves first.

**Deviation:** `StackResolver` announces combat triggers **one at a time**
(`GameState.pending_combat_triggers` → `advance_combat_triggers`), keeping the
window open and announcing the next only once the previous link has fully
resolved. This is the same deviation the start-of-turn queue already makes, for
the same reason — see "Start-of-turn triggered effects — drained one at a time"
above.

**Why:** it is strictly friendlier and never changes a legal line. It does,
however, invert the RESOLUTION ORDER of two simultaneous triggers relative to the
example: with both on the chain at once the turn player's is announced first and
therefore resolves LAST, whereas announced sequentially the turn player's is
announced first and resolves FIRST. Nothing shipped exercises this — Saurfang is
not implemented, and no two implemented combat triggers can fire off one combat —
but a future "when an ally enters combat with this" card would make it visible,
and that is the point at which the queue should announce the whole batch in one
PPP instead.

**Not a deviation any more:** Morik (`dark_portal_224`), Donna Calister
(`azeroth_181`) and Berserking (`dark_portal_134`) used to resolve inline in
`_resolve_propose_combat` on the grounds that they were free, non-targeted and
choiceless. They are ordinary chain links now, so all three are respondable and
707.3-correct — killing Morik in response no longer stops the draws. Donna still
readies in time to protect the combat that triggered her, since the attack window
(where her link resolves) closes before the protect point.

**How to apply this pattern to future cards:** add the effects key to
`StackResolver.COMBAT_TRIGGERS` with its `moment` ("attack"/"defend") and `scope`
("self" for "when THIS attacks/defends", "board" for a watcher, whose condition
then goes in `_combat_trigger_watches`), plus a `match` arm in
`_resolve_combat_trigger`. Do NOT resolve a combat trigger inline in
`_resolve_propose_combat` / `_open_defend_window` — that is the bug this
framework replaced. Note the strike points (602.1/602.3) and the protect point
(602.2) are deliberately NOT part of this: the rules say of each, in so many
words, "none of this uses the chain".

**Still resolved outside the chain:** the "you may pay COST" attack points
(Windseer Tarus, Windfury Totem). These are genuine triggered effects and belong
on the chain too, but each carries a direct-call PAYMENT choice with its own UI
and AI flow — see their own entries above and below. (The optional TARGETED
attack-exhaust triggers — Chops / Voss Treebender / Gartok Skullsplitter — were
listed here too until they moved onto this framework; see "RESOLVED —
Attack-exhaust triggers are on the chain".)

---

## Frostbolt / Frost Shock — AI ignores the "can't attack (or protect)" rider

**Cards:** Frostbolt (`azeroth_56`, 3 frost) and Frost Shock (`azeroth_109`,
2 frost). Printed text: "Your hero deals N frost damage to target hero or ally.
A character dealt damage this way can't attack this turn." (Frost Shock adds
"or protect".)

**Implemented:** the damage AND the restriction rider. The recipe carries an
optional 4th field on `deal_damage_to_target` — `deal_damage_to_target:3:frost:cannot_attack`
(Frostbolt), `deal_damage_to_target:2:frost:cannot_attack+cannot_protect`
(Frost Shock). On resolution, a character that survives the damage gets a
restriction Buff (duration `turns:1`, swept at end of turn) via
`_apply_damage_riders`, reusing the same `cannot_attack` / `cannot_protect`
machinery as Litori Frostburn's `target_cant_attack` flip. `cannot_protect` is
enforced in `get_legal_protectors`.

**Deviation:** only the AI heuristic ignores the rider. Both cards stay tagged
`combat_instant_dmg`, so the AI plays them purely as targeted-damage combat
instants — it does not value or plan around the "can't attack / protect"
effect. Rules-correct in the engine; simply not modeled in AI scoring.

---

## Augustus Corpsemonger — the 3 exiled graveyard allies are auto-chosen

**Card:** Augustus Corpsemonger (`azeroth_177`, 5-cost Ally). Printed text:
"[Activate], Remove three ally cards in your graveyard from the game: Destroy
target ally." Recipe `activated_power:0:destroy_ally:0::ally:rfg_allies:3`.

**Deviation:** rule 216.2 lets the paying player choose *which* three ally
cards leave their graveyard. The engine instead removes the first three ally
cards in graveyard order automatically (`rfg_allies` payment in
`_resolve_use_ally_power`) — the player picks only the destroy target, not the
cost.

**Why:** no implemented card cares which specific cards sit in the RFG zone
vs. the graveyard (nothing recurs a *named* card from either), so exposing a
second multi-select just for the cost adds UI/flow complexity with no
observable difference. The count and the type filter (Ally only) are still
enforced, so the cost's legality is exact — only the identity of the exiled
cards is auto-picked. If a future card ever returns a specific card from
either zone, wire the graveyard-select UI (already used by quests) to this
cost and drop this deviation.

---

## Mortal Strike — "one of your Melee weapons" is auto-chosen (the best)

**Card:** Mortal Strike (`azeroth_145`, 2, Instant Ability — Arms Talent).
Printed text: "Your hero deals X melee damage to target hero or ally, where X is
1 plus the ATK of one of your Melee weapons. That character can't be healed this
turn." Recipe `deal_damage_weapon_atk:1:melee|cant_be_healed_this_turn`.

**Deviation:** the printed text leaves the choice of weapon to the caster. The
engine takes the highest-ATK Melee weapon its controller has in play
(`StackResolver.best_melee_weapon_atk`) with no choice point.

**Why:** the choice is never interesting — the weapon is not exhausted, spent or
otherwise consumed by the spell (this is not a strike; 303.2b never enters into
it), so naming a weaker one is strictly worse in every board state, with no
information or tempo consideration on the other side. Same reasoning as
Augustus' auto-chosen `rfg_allies` above: the count and the pool are enforced
exactly, only the identity is auto-picked. The value is read at RESOLUTION off
the live board, so a weapon destroyed in the response window correctly drops out
of the pool and shrinks the spell — the auto-pick decides only *which* survivor
is used, never *when* the pool is read.

**If this ever needs to become a real choice** (a card that punishes naming a
particular weapon, or one that exhausts the named weapon as a cost), the choice
point is Galway Steamwhistle's weapon pick verbatim — `pending_weapon_ready_*`
already prompts only when two or more candidates exist, which is the same shape.

**Note this is only about the choice.** Two things that look like deviations are
not: with NO Melee weapon in play the spell still resolves and deals its flat 1
(709.2c — as much as possible happens), and the weapon's ready state is
deliberately ignored, because the card says "one of your Melee weapons" rather
than a ready or struck one.

---

## Hypnotic Blade — "target player" is auto-chosen as the opponent

**Card:** Hypnotic Blade (`azeroth_327`, 2-cost Weapon—Dagger). Printed text:
"3, [Activate], Exhaust your hero → Target player discards a card. Use only
on your turn." Recipe
`equipment:melee_weapon:0|weapon:1|power_weapon|activated_power:3:discard_opponent:1:::exhaust_hero|require_turn_player`.

**Deviation:** the printed text targets any player — including yourself. The
`discard_opponent` effect (shared with Mias the Putrid, whose printed text has
the same wording) always targets the opponent, with no target choice.

**Why:** in the duel format there are only two players, and forcing your OWN
discard with a 3-cost activation is never useful; no implemented card rewards
self-discard. If a discard-synergy card ever appears, generalize
`discard_opponent` to a targeted `discard_player` with a real target pick and
drop this deviation. Enforcement site: `_resolve_use_ally_power`
("discard_opponent" branch) in `game_logic/stack_resolver.gd`.

**Predatory Gloves** (`outland_203`) carries the same deviation on the
enter-play path — "target opponent discards a card and you draw a card", where
the printed text names an opponent rather than any player, so in a duel the
choice is degenerate by construction. Nothing is announced, 706 Untargetable is
irrelevant, and the trigger can never fizzle. Enforcement site:
`_fire_enter_play_discard_draw` in `game_logic/stack_resolver.gd`.

---

## Vestia Abiectus — the optional return is a direct-call point, not a chain link

**Card:** Vestia Abiectus (`dark_portal_194`) — "When Vestia Abiectus deals
combat damage, you may put an ability you control into its owner's hand",
recipe flag `on_combat_damage_return_own_ability`.

**Deviation:** by the rules this is a triggered effect (703/708.1) created at
the combat conclusion, so it should be added to the chain and be respondable.
The engine instead opens a direct-call choice point
(`pending_vestia_return_*`, `StackResolver.choose_vestia_return`) at the end of
`_do_combat_conclusion`, alongside Green Whelp Armor's bounce and Feral Rage's
pay offer, which hard-blocks `can_submit` / `pass_priority` until answered.

**Why:** every other conclusion-point trigger (Green Whelp Armor, Feral Rage)
already works this way, and the chain framework that exists is for the
start-of-turn, combat-STEP (602.1/602.3) and play moments — the conclusion is
not one of them (603.1 says "no player gets priority during combat
conclusion"). Nothing observable is lost here: the effect is free, has no
target (the ability is CHOSEN, so 706 never applies), and moves only a card its
own controller already controls, so an opponent given a window could not
usefully answer it. Enforcement site: `_fire_combat_dmg_return_own_ability` /
`choose_vestia_return` in `game_logic/stack_resolver.gd`.

**Also not modelled: the AI always declines.** `BaseAI.choose_vestia_return`
returns "" unconditionally. Returning your own in-play ability is right only
when you specifically intend to REPLAY it (moving Entangling Roots to a better
host, saving an attachment whose host is about to die) and is catastrophic
otherwise — an 8-cost Circle of Life would have to be re-paid in full.
Separating those needs a model of what the ability is still doing and what the
player intends next turn, which this AI does not have, so a plausible-looking
heuristic would mostly throw away its own board. Declining is always legal
("you may"), so the AI is simply never worse off than not having her power.

---

## RESOLVED — Attack-exhaust triggers are on the chain

**Cards:** Chops (`dark_portal_32`), Voss Treebender (`azeroth_266`) — "When
[this] attacks, you may exhaust target hero or ally", recipe flag
`on_attack_exhaust_target`; Gartok Skullsplitter (`azeroth_238`) — "When Gartok
Skullsplitter attacks, you may exhaust target armor", recipe flag
`on_attack_exhaust_armor`.

**Was:** a direct-call choice point (`pending_attack_exhaust_*`,
`choose_attack_exhaust`) resolved at combat-step start, before the attack window
opened — so the opponent could not respond to the trigger at all, and killing the
source in response was impossible because there was no window to do it in. The
entry justified that with "the engine has no generic chain-based triggered-effect
machinery yet", which stopped being true when the **Combat-step triggered
effects** framework landed with Grunt Baranka.

**Now:** all three are ordinary `COMBAT_TRIGGERS` entries (`moment: "attack"`,
`scope: "self"`), announced onto the chain by `advance_combat_triggers` as the
attack window opens and resolved in `_resolve_combat_trigger` — respondable and
707.3-correct, which is the whole gain: **killing Voss in the response window no
longer stops the exhaust.**

What it cost was the two things no combat trigger had needed before, and both are
**generic**, so a future targeted or optional combat trigger is a registry entry
plus a `match` arm:

- **`target`** — the POOL the trigger announces from (`"character"` / `"armor"`).
  It opens the SHARED trigger-target choice point (`pending_trigger_target_player`
  + `pending_trigger_kind = "combat"`), which is what let it reuse the turn-start
  queue's entire UI and AI flow. `pending_trigger_target_kind` is the pool
  selector (the old `pending_attack_exhaust_kind`, generalised), read by the one
  `get_active_trigger_targets`, so the router, its click handler and the AI ask
  for "the legal targets" without knowing which queue or trigger opened the point.
- **`optional`** — "you MAY exhaust …", answered by `decline_trigger_target`.
  Every other targeted trigger is mandatory, so declining is refused for them and
  `InputRouter.targeting_is_mandatory` reads the flag rather than the action type.

**The gameplay timing is unchanged**, which is why this was safe: the link
resolves INSIDE the attack window, still before the protect point (602.2), so
exhausting a ready Protector denies the protect exactly as it did — and
exhausting the proposed DEFENDER still does not stop the combat (601.3 has
passed; exhaustion is not a remove-from-combat effect). An optional trigger with
an EMPTY pool still opens no point at all, but now by the general rule rather
than a special case: 707.1d / 708.2 drop a targeted trigger with no legal target,
so there is never a point offering nothing but "decline".

**Still deviating, and still listed below:** the "you may pay COST" attack points
(Windseer Tarus, Windfury Totem). Those are triggered effects too, but each
carries a direct-call PAYMENT choice rather than a target.

---

## Mind Spike / Mind Blast / Dark Cleric Ismantal — AI ignores the discard rider

**Cards:** Mind Spike (`azeroth_82`, 1 shadow), Mind Blast (`azeroth_80`, 2
shadow), Dark Cleric Ismantal (`dark_portal_204`, ally power, 1 shadow).
Printed text: "…deals N shadow damage to target hero or ally. Its controller
discards a card for each damage dealt." Recipe: a `discard_per_damage:1`
segment paired with a `deal_damage_to_target` segment (Mind cards) or an
`activated_power:...:deal_damage_to_target` power (Ismantal).

**Deviation:** the discard is implemented faithfully (the damaged character's
controller discards a card per damage actually DEALT — armor prevention reduces
the count, 405.2 overkill does not, exactly like Steal Essence's drain heal). But the AI, which plays these cards for the damage via the normal
targeted-damage machinery (`_targeted_instant_actions` / ally-power actions),
does NOT model the extra discard when scoring — it treats them as plain damage.

**Why:** the discard is a strict bonus on a card the AI already values for its
damage, so ignoring it never causes a wrong play, only a slight undervaluation.
Enforcement site: `_apply_discard_per_damage` in `game_logic/stack_resolver.gd`
(called from the `deal_damage_to_target` branches of `_resolve_play_instant`
and `_resolve_use_ally_power`).

---

## Skorn, Mistress of Shadow (`azeroth_259`) — reflect resolved immediately, target auto-chosen

**Printed text:** "When an ally is dealt damage, Skorn deals that amount of
shadow damage to target hero in that ally's party."
Recipe: `ally_damaged_reflect_hero:shadow`.

**Rules 501.1 / 410 / 707.1d:** in paper play this is a triggered effect that
goes on the chain when the damage is dealt, announcing a target hero, with a
priority window before the shadow damage lands.

**Deviation, two parts:**

1. **The target is auto-chosen.** "Target hero in that ally's party" has exactly
   one legal answer in a two-player duel — the damaged ally's controller's hero
   — so no target point is opened. Same reasoning as Hypnotic Blade's "target
   player" and Thwarting Kolkar Aggression's "target opponent".
2. **The reflect resolves inline, not on the chain** — swept in
   `StackResolver._fire_skorn` at the two points damage has just landed
   (`_apply_packet_group` and `_do_combat_conclusion`), with no chain link and
   no priority window. Same reasoning as Watcher Mal'wi / Thysta Spiritlasher:
   the trigger is mandatory, free, choiceless and has no announced target, so
   there is nothing a response could change except killing Skorn — and per
   707.3 an effect exists independently of its source, so that would not stop
   the reflect anyway.

**Note — NOT a deviation:** the amount reflected is the damage actually DEALT,
which per 405.2 may exceed the damaged ally's health ("a character CAN be dealt
damage in excess of its health"; only *put* damage is capped at fatal). A
4-damage hit on a 1-health ally reflects 4. Prevention DOES reduce it (717.2b —
a fully absorbed packet was never dealt, so it reflects nothing). Enforcement
site: `GameLogic.deal_damage`, which reports the dealt amount while placing only
what fits.

**Also not a deviation:** the trigger is symmetric. "An ally" is every ally on
the board — Skorn's controller's own, and Skorn herself — and the hero pinged is
always the damaged ally's own. Damaging your own ally burns your own hero.

**AI:** none. Skorn is played as a vanilla 5-cost 3/2, and the AI does not model
the self-harm side (its own allies taking combat damage burning its own hero).

---

## Boneshanks — death trigger resolved immediately, not on the chain

**Card:** Boneshanks (`dark_portal_201`, 3-cost 3/2 Horde Undead Warrior Ally).
Printed text: "When Boneshanks is destroyed, destroy target ally." Recipe flag
`on_destroyed:destroy_target:ally`.

**Deviation:** by the rules this is a triggered ability (703) that should be
ADDED TO THE CHAIN when Boneshanks is destroyed — targeted at trigger time,
respondable, resolved after responses. The engine instead resolves it as a
direct-call mandatory choice (`pending_death_triggers` queue +
`pending_death_target_player`, resolved via `choose_death_target`) fired at the
moment of destruction, the same immediate-resolution pattern as the totem
start-of-turn trigger. The opponent cannot respond to the trigger itself. The
choice is mandatory whenever any ally is in play (it may be forced onto the
controller's own board); it fizzles only when no ally exists.

**Hotseat:** unlike some off-screen choices that auto-resolve on the shared
screen, this one is PROMPTED for a human controller even when they are the
off-screen player — the router is pointed at the controller for the pick. This
is safe because the choice is fully board-public (no hidden hand information).

**Why:** a death trigger fires from the middle of a destruction rather than at a
priority point, so there is no PPP to add it in; every triggered choice the
framework does not cover (strike, Whelp Armor, the pay-to-ready attack points)
uses direct-call points. Enforcement site: `_fire_on_destroyed` (`destroy_target`
branch) / `_open_next_death_trigger` / `choose_death_target` in
`game_logic/stack_resolver.gd`.

---

## Armor prevention — packet pipeline

**Rule:** 717.2c — each ready equipment with DEF ≥ 1 generates an optional
prevention modifier usable against ANY preventable damage packet that would be
dealt to the controller's hero, at the moment the packet would be dealt.

**Engine model:** rules-faithful via the packet pipeline. Effect resolutions
never call `GameLogic.deal_damage` directly — they hand packets to
`StackResolver.defer_packets`, which opens the prevention point
(`choose_prevention`, direct call, never the chain) whenever a packet would
hit a hero whose controller has ready DEF armor, then lands the (pool-reduced)
group with its per-damage hooks (restriction riders, discard-per-damage,
drain heal). Combat conclusion has its own open site
(`_combat_prevention_offers`) because its two packets are simultaneous and
strike-modified. New damage effects are preventable by construction —
**implementers must emit packets via `defer_packets`, never `deal_damage`**
(see the INVARIANT comment on `GameLogic.deal_damage`).

**Remaining deviation:** none in coverage. Timing nuance: for chain links the
point opens mid-resolution (after non-damage parts of the effect, e.g. an
unconditional heal on a deal-and-heal card, which lands before the damage
packet), rather than strictly "as the packet would be dealt" — observable
order only, no rules-visible difference identified.

Enforcement sites: `defer_packets` / `_apply_packet_group` /
`_combat_prevention_offers` / `choose_prevention` in
`game_logic/stack_resolver.gd`.

---

## Form return timing (Bear Form / Cat Form)

**Rule:** printed text + CR 1582 example — "When [this] is destroyed, you may
pay (2). If you do, put it into your hand at the next end of turn," and only if
the card stayed in the graveyard continuously until then.

**Engine model:** `on_destroyed:pay_return_hand:2` opens a direct-call choice
(`choose_form_return`, like the whelp bounce) immediately after the destruction;
paying returns the card to hand **immediately** instead of at end of turn, and
no graveyard-continuity watch exists. The continuity clause only matters if
something exiles/recurs the card from the graveyard between destruction and end
of turn — nothing in the current pool does. The choice also only OPENS when the
cost is affordable at destruction time (rules would let you wait until the
trigger resolves).

Enforcement site: the `pay_return_hand` branch of `_fire_on_destroyed` +
`choose_form_return` in `game_logic/stack_resolver.gd`.

---

## Form break timing ("play a non-Feral ability") — RESOLVED, no longer a deviation

**Rule:** glossary Bear Form / Cat Form — "When you play a non-Feral ability or
strike with a weapon, destroy each ability that's the source of a modifier
granting your hero bear or cat form." A triggered effect fires when the ability
is PLAYED (announced).

**Engine model:** timing-faithful on both branches. `_check_form_break_ability`
now runs from **`submit_action`**, as the ability is announced onto the chain
(412.1a is what "played" means), rather than from the played card's resolution;
`_check_form_break_strike` in `choose_strike` was always faithful. So the form
is gone before anyone gets priority on the ability — the hero can no longer
protect with Bear Form against something that resolves first, and interrupting
the ability (711) does not give the form back.

Two consequences of moving it, both deliberate:

* **The announcement is no longer retractable** once a form has actually broken
  — a destroyed card can't be un-destroyed, so the play carries Sever the Cord's
  `_cost_paid_irreversibly` mark. Playing an ability that breaks no form stays
  freely retractable.
* The destroy is still performed **inline**, not added to the chain as its own
  triggered effect (708.1). It is mandatory, free, targetless and choiceless, so
  nothing could be done with the window — the same deviation Thysta / Venomstrike
  / Watcher Mal'wi carry, and it is what "immediately" means here.

Enforcement sites: `submit_action` (announcement) and `_check_form_break_strike`
in `game_logic/stack_resolver.gd`.

## Replacement-effect order — flat bonuses before World in Flames

**Cards:** Chromatic Cloak (`azeroth_282`), Shadowform (`azeroth_88`),
World in Flames (`azeroth_61`)
**Enforcement site:** `StackResolver.defer_packets` (the packet-entry modifier loop)

Printed rule: when multiple replacement effects would modify the same damage
event, the affected player chooses the order they apply. The engine instead
applies a FIXED order: the flat bonuses first — Chromatic Cloak's "+1 if your
hero would deal damage with an ability", then Shadowform's "+1 if your hero
would deal shadow damage" — and World in Flames' fire doubling last. All three
only ever benefit the same player (all read "your hero"), and (X+1)*2 > X*2+1,
so the fixed order is exactly the order that player would always choose —
no meaningful choice is lost.

Cloak and Shadowform are both additive, so their relative order never matters.
Shadowform and World in Flames can never meet on the same packet at all (a
packet carries one `dmg_type`, so it is shadow or fire, never both); their
relative order is a convention for a hypothetical future dual-type card.

Also note: "with an ability" is tracked by a `from_ability` packet tag set at
ability-resolution packet sites (instants/abilities, ongoing-ability on-play
damage, attachments including Fireball's turn-start burn). Hero flip POWERS,
ally/equipment activated powers, totem triggers, enter-play ally effects, and
combat damage are not abilities and never get the bonus.

## Tokens — "ceases to exist" is modelled as the RFG zone

**Cards:** Mechanical Dragonling (`token_mechanical_dragonling`, from Mya),
Tooga (`token_tooga`, from Tooga's Quest)
**Enforcement site:** `GameLogic.move_card` (the `card.is_token` redirect)

Printed rule: a token that leaves play ceases to exist — it is not a card in
any zone afterwards. The engine instead moves it to its owner's RFG zone and
leaves the `CardInstance` registered in `state.cards`. This is unobservable in
play: nothing in the engine reads an RFG zone as a resource (it is only ever a
destination), so a voided token can never be recurred, exiled, counted or
targeted. Keeping the instance means the renderer can animate the card away and
no already-captured `instance_id` can dangle into a null lookup mid-resolution.

The redirect deliberately lives in `move_card` rather than in each removal
effect, so it covers destruction, bounce (Withdraw), discard and any future
"put into its owner's hand/deck" by construction. It only changes the
DESTINATION: `GameLogic.destroy_card` still emits `card_destroyed` before the
move, so `on_destroyed` triggers and every "when an ally is destroyed" watcher
fire on a token exactly as on a real card.

## Tooga — the delayed self-removal is carried by the token

**Card:** Tooga's Quest (`azeroth_359`) → the Tooga token (`token_tooga`)
**Enforcement site:** `StackResolver._resolve_turn_start_trigger`
(the `rfg_self_next_turn` arm)

Not a deviation any more — kept here because the mechanism is worth recording.
"At the start of your next turn, remove Tooga from the game. If you do, draw
two cards" goes on the chain like every other start-of-turn trigger (see
"Start-of-turn triggered effects" above), so an opponent CAN kill Tooga in
response to the trigger to deny the two cards: 709.2c performs only as much as
possible, and with the token gone there is no removal and — "if you do" — no
draw.

The trigger is carried by the token itself rather than remembered by the quest,
which is what makes the fizzle free: a Tooga that is already gone is never
collected into the turn-start queue at all. The removal is a plain move to RFG
with no `card_destroyed` event, so it correctly triggers nothing, unlike an
opponent destroying the token.

---

## The Princess Trapped — "target opponent" is auto-chosen

**Card:** The Princess Trapped (`azeroth_357`, Quest). Printed text: "Pay (2) to
complete this quest. Reward: Reveal the top two cards of your deck. Target
opponent chooses one. Put that card into your hand and the other one on the
bottom of your deck." Recipe `reveal_pick:Any:2:opponent`.

**Deviation:** "target opponent" is a real target in the printed rules (a
multiplayer game picks one, and 706 Untargetable-style restrictions could in
principle apply to players). Here the sole opponent is chosen automatically,
with no target pick and no fizzle path — the same treatment as Hypnotic Blade's
"target player".

**Why:** the duel format has exactly one opponent, so the choice is degenerate.
This is the first card where the DECIDER of a mandatory choice differs from its
owner, so the engine now carries both explicitly:
`GameState.pending_reveal_pick_player` is the owner (whose deck was revealed and
whose hand the pick goes to) and `pending_reveal_pick_chooser` is the decider.
Every blocker (`can_submit` / `pass_priority`) still keys off the owner field;
only input routing and AI pick-quality key off the chooser. Enforcement site:
the `reveal_pick` branch of `_apply_quest_reward` in
`game_logic/stack_resolver.gd` (4th recipe field `opponent`).


## Innervate — "target player" is always the controller

**Card:** Innervate (`azeroth_23`, 4, Instant Ability — Restoration, Druid).
Printed text: "Target player draws three cards." Recipe `draw:3`.

**Deviation:** "target player" is a real target in the printed rules — in a
multiplayer game you pick which player draws, and you may legally pick an
opponent. Here the effect always resolves as "the controller draws three
cards": no target is announced, no target picker opens, and there is no fizzle
path.

**Why:** the card is a self-serving draw spell in every duel line of play —
handing three cards to the sole opponent is never a play anyone makes — so the
choice is degenerate, the same treatment as Hypnotic Blade's and The Princess
Trapped's "target player". Enforcement site: the `draw` branch of
`_resolve_play_instant` in `game_logic/stack_resolver.gd`, which draws for
`action.source_player` (shared with Arcane Shot's and Blink's draw riders).
A future multiplayer build would add a `draw:N:target_player` variant rather
than change this one.


## Quest reward choices — unavailable modes can't be picked

**Cards:** Hidden Enemies (`dark_portal_302`), A New Plague (`dark_portal_304`),
Thwarting Kolkar Aggression (`dark_portal_309`), Crown of the Earth
(`dark_portal_289`), Poison Water (`dark_portal_305`) — the "Choose one: …; or
draw a card. If your hero is [Race], you may choose both" quests (`qmode:`
recipes).

**Deviation:** a mode whose requirement can't currently be met — no ally in
play for Hidden Enemies' ferocity target, no ally in the completer's party for
A New Plague, no opposing face-up quest for Kolkar — is UNAVAILABLE: it can't
be chosen (greyed out for humans, filtered for the AI) rather than chosen and
fizzled. With only one mode available, "you may choose both" is also off. A
chosen mode is still re-checked when its turn in the queue comes (the board may
have changed while the earlier mode resolved) and silently fizzles then.

Poison Water's shuffle mode is deliberately NOT gated this way: "shuffle any
NUMBER of cards" includes zero, so the mode is legally choosable on an empty
graveyard (it simply does nothing) and must not knock out the Tauren "choose
both". It just opens no choice point when there is nothing to pick from.

**Why:** picking an effect that visibly does nothing is a trap choice with no
strategic content in the duel format; the printed outcome (fizzle) and the
engine outcome (can't pick) are identical game states. Enforcement site:
`StackResolver.quest_mode_available` / `_open_quest_choice` and the run-time
re-checks in `_run_quest_mode_queue` (`game_logic/stack_resolver.gd`).


## Thwarting Kolkar Aggression — "target player" is always the opponent

**Card:** Thwarting Kolkar Aggression (`dark_portal_309`, Quest, pay 3).
Printed reward: "Target player turns one of his quests face down."

**Deviation:** the target player is auto-chosen as the opponent — no target
announcement. The TARGET player (the opponent) still picks WHICH of their
face-up quests flips, per the printed wording. Turning face down is the same
spent state as a completed quest, but no reward is applied.

**Why:** flipping your own quest for no reward is never a play anyone makes in
a duel — the same degenerate-choice treatment as Hypnotic Blade / The Princess
Trapped / Innervate. Enforcement site: the `opponent_quest_face_down` branch of
`StackResolver._run_quest_mode_queue` in `game_logic/stack_resolver.gd`.


## Brigg — "an ally with damage on it" means damage it ALREADY had

**Card:** Brigg (`azeroth_231`, 1-cost 1/2 Horde Orc Warrior Ally).
Printed text: "When Brigg deals combat damage to an ally with damage on it,
destroy that ally."

**Interpretation (not strictly a deviation, but a ruling worth pinning):** the
victim must have carried damage BEFORE Brigg's combat damage landed. Brigg's own
damage does not qualify the target. The engine samples `damage_taken > 0` on both
combatants in `_do_combat_conclusion` ahead of the damage packets, and
`_fire_combat_dmg_destroys_damaged_ally` gates on that sample.

**Why:** the condition is embedded in the trigger event ("deals combat damage to
[an ally with damage on it]"), not a comma-set-off double-check clause (703.2),
so it describes the ally as the damage is dealt — its state before that damage.
The alternative reading also makes the clause vacuous: any surviving ally Brigg
deals damage to trivially "has damage on it" afterwards, which would turn a
1-cost 1/2 into "destroy any ally this touches" and leave the printed words doing
nothing. The rules text has no template for "with damage on it" to settle it
outright, so this is the reading the engine commits to.

**Consequences:** the trigger is mandatory (no cost, no choice) and is a no-op
when the victim died to the combat damage anyway — it matters when a already-
damaged ally SURVIVES the hit. It fires in BOTH combat roles, since the text says
"deals combat damage" rather than "attacks": Brigg attacking into a damaged ally
defender, and Brigg defending and retaliating onto a damaged attacking ally.
Enforcement site: `StackResolver._fire_combat_dmg_destroys_damaged_ally` in
`game_logic/stack_resolver.gd`.

---

## Lightning Storm — "any number of target allies" means at least one

Card: Lightning Storm (`dark_portal_98`), 2+X, Ability — Elemental.
Printed text: "Your hero deals X nature damage divided as you choose to any
number of target allies."

**Deviation:** "any number" literally includes ZERO, so the printed card can be
cast with no targets at all (paying 2+X to do nothing). The engine refuses that
cast: `_can_play_divided_damage` requires at least one announced target, and the
highlight probe (`_targeted_play_has_legal_target`, via the ally-only branch)
goes dark when no legal ally is in play, so the card is unplayable on an empty
board. The engine also requires the announce to spend EVERY point of the
announced X — the player can't buy X=5 and assign only 3 — since X is chosen
freely at announcement and under-assigning is only ever a way to overpay.

**Why:** the only reachable difference is a strictly self-harming line of play
(burning a card and resources for no effect), and allowing it would mean the
targeting UI has to offer a "cast at nothing" exit from a flow whose entire
shape is "click once per point of damage".

**Consequences:** with no ally on either board Lightning Storm can't be played
at all; a player who wants to dump resources must do it some other way.
Enforcement site: `StackResolver._can_play_divided_damage` in
`game_logic/stack_resolver.gd`.

---

## RESOLVED — Thysta Spiritlasher and the end-of-turn triggers on the chain

**Card:** Thysta Spiritlasher (`dark_portal_236`, 5-cost 3/5 Horde Orc Warlock).
Printed text: "At the end of each player's turn, if no damage was dealt this
turn, Thysta Spiritlasher deals 3 fire damage to that player's hero."

**This was a deviation and no longer is.** The burn used to resolve **inline**
in `TurnManager._enter_end`, on the reasoning that it is mandatory, free, and has
no choice and no target, so a response window changed nothing. That reasoning was
wrong in general and Primal Mending is the counter-example: an end-of-turn effect
whose recipient is a *different card* from its source can be answered by removing
that recipient, and an inline effect gives nobody the chance. Rather than split
the family, all of them moved onto the chain.

Every end-of-turn power now goes through the same trigger-queue framework the
ready step, the combat step and the play triggers use: the powers TRIGGER as the
end step starts (703.1), the effects they create are added to the chain in one
PPP (708.1), and they resolve top-down with a priority window between each. See
the **End-of-turn triggered effects** section of `docs/architecture/triggers.md`.
The damage still
goes through `StackResolver.defer_packets`, so the armor prevention point
(717.2c) is unchanged.

**Rulings pinned alongside it:**

- **"That player" is the turn player**, i.e. the hero of whoever's turn just
  ended — not Thysta's controller and not their opponent. On her controller's
  own idle turn she burns their own hero. The clock is symmetric, and that is
  the point of the card: it punishes whoever wastes a turn.
- **"No damage was dealt" is global** — any damage, from any source, to any
  character on either side, at any point in the turn. Answered from the turn
  event log (`GameState.turn_events`, `damage_dealt` entries recorded in
  `GameLogic.deal_damage` — see `game_logic/turn_state_flags.md`).
- **Damage prevented in full does not count as dealt** (717.2b — the packet
  ceases to exist), so a hit fully absorbed by armor leaves Thysta live. This
  matches every other "damage actually dealt" rider in the engine (whelp bounce,
  `discard_per_damage`, `drain_heal_per_damage`). Self-damage paid as a cost via
  `put_damage` (405.3) likewise doesn't count, the same call made for
  Berserking's counters.
- **The condition is sampled once** for all copies, before any of them fire, so
  two Thystas both burn a clean turn for 3 each rather than the first silencing
  the second.

**Why the log is kept unconditionally**, in every game, whether or not such a
card is on the board: the condition is retroactive. A Thysta entering play
mid-turn must still see damage dealt *before* she arrived, and there is nothing
on the board to reconstruct that from — damage that killed an ally leaves no
trace at all. Gating the tracking on her presence would not be an optimization,
it would be a wrong answer.

**Consequences:** end-of-turn triggers are split across two key lists rather
than two sweeps — `TurnManager.END_EACH_TURN_TRIGGERS` ("each player's turn",
collected from every player's cards) and `END_YOUR_TURN_TRIGGERS` ("your turn",
the turn player's only). A new end-of-turn trigger adds its key to whichever list
fits plus a `match` arm in `StackResolver._resolve_turn_end_trigger`, and is then
respondable and 707.3-correct for free. **Never resolve one inline in
`TurnManager`** — that is the bug this framework replaced, here as at the ready
step.

**One knock-on worth knowing:** "this turn" buffs no longer expire at the top of
the end phase. They are swept in the wrap-up step (`TurnManager._next_turn`)
instead, because a "this turn" shield (Soul Link, Holy Shield, Katsin Bloodoath)
has to still be standing while the end-of-turn links resolve — those links are
exactly what it exists to absorb. This is also the more faithful reading: a "this
turn" modifier lasts the whole turn, the end phase's priority windows included.

Enforcement sites: `TurnManager._collect_turn_end_triggers` /
`_end_trigger_condition_met`, `StackResolver._resolve_turn_end_trigger`, and the
`damage_dealt` record in `GameLogic.deal_damage`.

---

## Venomstrike — why a dead scorpid burns nothing (the inline part is RESOLVED)

**Card:** Venomstrike (`dark_portal_41`, 4-cost 1/5 Scorpid Pet, Hunter).
Printed text: "At the end of each turn, Venomstrike deals 4 nature damage to
each hero and ally it dealt damage to this turn."

**No longer a deviation.** The burn used to resolve inline in
`TurnManager._enter_end`; it is a respondable chain link now, along with every
other end-of-turn trigger — see the Thysta Spiritlasher entry above. The damage
still goes through `StackResolver.defer_packets`, so every victim's controller
keeps the armor prevention point (717.2c).

What follows is the ruling this card is genuinely easy to misread, and it is
unaffected by that change.

**NOT a deviation — the ruling this card is most often misread on.** The burn
looks like a delayed effect planted at the moment damage is dealt, which would
fire whether or not Venomstrike survives. It isn't. The printed text is a single
triggered power (703.1) whose trigger event is *the end of turn*; "it dealt
damage to this turn" merely selects the victims. And:

> **703.3** — "A card's triggered power is active only while that card is face
> up in play and that power hasn't been lost. Otherwise, it's inactive."

So a Venomstrike destroyed before the end phase never triggers and burns
nothing — killing the scorpid is the answer to the card. This needs no code: the
sweep in `_enter_end` only visits `state.cards_in_play(pid)`.

The distinction that does survive his death is **707.3**: once the power HAS
triggered and its packets exist, they are independent of their source. Killing
him in a response window after the burn has gone out changes nothing — the same
ruling as the totem ping.

**Other rulings pinned alongside it:**

- **The victim list is turn history**, read off the `damage_dealt` entries in
  `GameState.turn_events` filtered to `source_id` == this card (see
  `game_logic/turn_state_flags.md`). Every damage source in the game records
  there, so combat damage, ability damage and power damage all feed it by
  construction, and "this turn" is free — the log is cleared at every turn start.
- **Victims are de-duplicated.** "Each hero and ally it dealt damage to" is a
  set: damaging one ally three times burns it once, for the flat printed amount.
- **The amount is flat**, not the damage dealt — a 1-point poke sets up a
  4-point hit, which is what makes his 1 ATK body dangerous.
- **408.2b**: no packet is created for a character no longer in play, so an ally
  he killed in combat is not burned again, and one dead victim does not cancel
  the rest of the group.
- **Not restricted to opposing characters.** "Each hero and ally" is literal —
  damage your own side (an AoE, a stray packet) and you burn your own side.
- **Copies never cross-feed**: the filter is the instance's own `source_id`, not
  the card name, so two Venomstrikes each burn only what they personally damaged.
- Damage prevented in full was never dealt (717.2b), so a victim whose damage
  was entirely absorbed is not on the list at all.

**AI:** none. Venomstrike is played as a vanilla 4-cost 1/5 Pet; the AI does not
seek out chip damage to set the burn up, and does not weigh the self-harm side.

Enforcement site: the `end_of_turn_damage_own_victims` arm of
`StackResolver._resolve_turn_end_trigger`, with 703.3 enforced by the collection
pass in `TurnManager._collect_turn_end_triggers` (which only visits cards in
play, so a dead scorpid never triggers at all).

---

## RESOLVED — Outrider Zarg's self-destruction is now on the chain

**Card:** Outrider Zarg (`dark_portal_227`, 4-cost 4/2 Orc Hunter, Ferocity).
Printed text: "At the end of your turn, if Outrider Zarg dealt no damage this
turn, destroy him."

**This was a deviation and no longer is.** His destruction used to resolve
inline during the end phase; it is a respondable chain link now, along with every
other end-of-turn trigger — see the Thysta Spiritlasher entry above.

**The one ruling the move makes observable:** the "if he dealt no damage" clause
is a TRIGGER condition (703.1), so it is judged as the end step starts and is
never re-checked at resolution. Dealing damage in the response window — with an
instant, say — therefore cannot save him: by then the step has already passed
judgement and the effect exists independently of it. Removing him from play in
that window does deny the destruction, but only in the empty sense that there is
nothing left to destroy (709.2c).

**Rulings pinned alongside it:**

- **The condition is turn history**, read off the `damage_dealt` entries in
  `GameState.turn_events` filtered to `source_id` == this card (see
  `game_logic/turn_state_flags.md`) — Venomstrike's victim list reduced to a
  yes/no. Every damage source in the game records there, so combat damage,
  ability damage and power damage all save him by construction, and "this turn"
  is free: the log is cleared at every turn start.
- **"At the end of YOUR turn"**, so the key lives on
  `TurnManager.END_YOUR_TURN_TRIGGERS` (Infernal's list), NOT the each-player
  one. Damage he dealt on the opponent's turn — retaliating as a defender, say —
  cannot save him, because the log is cleared before his own turn's end phase
  reads it, and an idle Zarg is simply not judged on the opponent's turn.
- **Damage dealt, not damage attempted.** Damage prevented in full was never
  dealt (717.2b), so a swing entirely absorbed by armor does not save him. 405.2
  overkill does count, in full.
- **Any damage to anything.** Not restricted to opposing characters and not to
  combat — damaging his own side counts.
- **Rule 703.3** needs no code: the sweep only visits `cards_in_play`, so a Zarg
  destroyed, bounced or exiled earlier in the turn is never asked.

**AI:** modeled, unlike the other end-of-turn triggers — see
`BaseAI.use_it_or_lose_it_attack_action`, called last in every `decide_action`
(immediately before `forced_attack_action`), which swings with an idle Zarg
rather than end the turn holding a card that is about to destroy itself.

Enforcement sites: the `end_of_turn_destroy_if_no_damage_dealt` arm of
`StackResolver._resolve_turn_end_trigger`, with the condition judged in
`TurnManager._end_trigger_condition_met` as the end-step queue is built.

---

## Feral Rage — draw offer resolved immediately, not on the chain

**Card:** Feral Rage (`azeroth_21`, 5, Ability — Feral, Druid, Rare). Printed
text: "Ongoing: When your hero is dealt combat damage while in bear form, you
may pay (1). If you do, draw a card." Recipe flag
`combat_damage_in_form_draw:bear:1`.

**Deviation:** by the rules this is a triggered ability (703) that should be
ADDED TO THE CHAIN when the hero is dealt combat damage. The engine instead
opens it as a direct-call optional payment point
(`pending_feral_rage_queue` / `pending_feral_rage_player` →
`choose_feral_rage(state, pay, db)`) at combat conclusion — the Green Whelp
Armor bounce point's pattern, which is the same shape of trigger (an optional
payment fired by combat damage landing on the wielder's hero) at the same
moment. `can_submit` / `pass_priority` hard-block while it is pending. Nothing
is lost in practice: the effect names no target, and it fires after the combat
step is over, so there is no window it could meaningfully be answered in.

**Multiple offers** — several copies of Feral Rage, or both heroes qualifying
from one combat (a defender's retaliation onto an attacking hero) — queue one
offer each and are answered front-first. Affordability is re-checked as each
offer opens, since an earlier one may have spent the resources.

**Not a deviation, recorded because it looks like one:** the trigger fires for
an ATTACKING hero taking the defender's retaliation, not only for a defending
one. The printed text says "is dealt combat damage" with no role clause, so
both combat packets are scanned. Likewise, a hit prevented in full triggers
nothing (717.2b — the packet ceased to exist), matching whelp bounce and every
other "damage actually landed" trigger.

**Why:** see Boneshanks. Enforcement sites: `StackResolver._maybe_open_feral_rage`
/ `_open_next_feral_rage` / `choose_feral_rage` in
`game_logic/stack_resolver.gd`, called from `_do_combat_conclusion`.

---

## Circle of Life — search resolved immediately, not on the chain

**Card:** Circle of Life (`azeroth_19`, 8, Ability — Restoration, Druid).
Printed text: "Ongoing: When an ally is destroyed, its controller may search his
deck for an ally card with the same name and put it into play exhausted."
Recipe flag `recursion_on_ally_death_same_name`.

**Deviation:** by the rules this is a triggered ability (703) that should be
ADDED TO THE CHAIN each time an ally dies, respondable before it resolves. The
engine instead opens it as a direct-call optional choice
(`pending_circle_queue` + `pending_circle_player`, resolved via
`choose_circle_of_life`; `""` declines) at the moment of destruction — the same
immediate-resolution pattern as Boneshanks' death trigger and Recombobulation's
fetch, and for the same reason: the engine's chain-based trigger frameworks are
tied to two specific moments (the ready step and the combat step), and a death
has no such point at which a window can be opened.

**What is actually lost is narrower than usual.** The effect names no target in
play and the opponent cannot interact with a deck, so there is nothing to
respond to; removal held for the replacement still works a moment later. What
does differ is TIMING RELATIVE TO OTHER EFFECTS: the replacement lands before
anyone gets priority, so an AoE that kills two allies puts both replacements on
the board before the opponent's next window, where on the chain each trigger
would resolve with a window between. And ORDER: 708.1a puts simultaneous
triggers in turn-player-first order with each player sequencing their own, while
the engine queues them in destruction order — visible when one death fires
several triggers (a Boneshanks dying under a Circle queues its death-target pick
and this search in code order, not an order the controller chose).

**Multiple searches** — several deaths in one event, or several copies of Circle
in play — queue one choice each and are answered front-first, one browser at a
time. A death with no same-named ally card in that player's deck opens no
choice at all.

**Hotseat:** routed `_route_choice(player, "private")`, NOT "public" like the
Recombobulation fetch — a deck is hidden information, so the off-seat player
gets the peek path rather than the candidate cards being shown to the room.
Either player can be the decider, since the trigger is symmetric ("ITS
controller").

**Not a deviation, recorded because it looks like one:** declining while a match
exists is legal twice over — the card says "may", and 413.3 lets a player
searching a non-public zone for a card of a specified description fail to find
it. The deck is shuffled either way (413.2), which is why
`choose_circle_of_life` emits `deck_shuffled` on the decline path too.

**Why:** see Boneshanks. Enforcement sites: `StackResolver._fire_circle_of_life`
/ `_open_next_circle` / `choose_circle_of_life` in `game_logic/stack_resolver.gd`,
fed by the `ally_destroyed` turn-log entry recorded in
`GameLogic.check_destroyed` / `destroy_card` (see
`game_logic/turn_state_flags.md`).

---

## Operation Recombobulation — reward trigger resolved immediately, not on the chain

**Card:** Operation Recombobulation (`dark_portal_292`, Quest, Alliance, Gnome
Hero Required). Printed text: "Pay (4) to complete this quest. Reward: When an
opposing non-token ally is destroyed this turn, you may put an ally card from
your graveyard into your hand." Recipe flag
`recursion_on_opposing_ally_death:1`.

**Deviation:** by the rules the reward's watcher is a triggered ability (703)
that should be ADDED TO THE CHAIN each time a qualifying ally dies, respondable
before it resolves. The engine instead opens it as a direct-call optional choice
(`pending_recomb_queue` + `pending_recomb_player`, resolved via
`choose_recombobulation`; `""` declines) at the moment of destruction — the same
immediate-resolution pattern as Boneshanks' death trigger, and for the same
reason: there is no generic chain-based triggered-effect machinery. Nothing is
lost in practice, since the effect takes no target in play and moving a card out
of a graveyard cannot be responded to meaningfully.

**Multiple deaths in one event** (an AoE clearing the opposing board, or a
combat where both allies die) queue one choice each and are answered
front-first, one browser at a time.

**Hotseat:** prompted for a human completer even off-seat, routed
`_route_choice(player, "public")` — a graveyard is open information, so no hand
hiding and no handoff.

**Why:** see Boneshanks. Enforcement sites: `StackResolver._fire_recombobulation`
/ `_open_next_recomb` / `choose_recombobulation` in
`game_logic/stack_resolver.gd`, fed by the `ally_destroyed` turn-log entry
recorded in `GameLogic.check_destroyed` / `destroy_card` (see
`game_logic/turn_state_flags.md`).

---

## Mocking Blow — "can attack only your hero" is read with 601.2c's "if able"

**Printed text (`azeroth_144`):** "Your hero deals 1 melee damage to target
hero or ally. This turn, that character must attack if able and can attack
only your hero."

The second clause is printed WITHOUT "if able" on this card. The comprehensive
rules quote the same card WITH it (the 601.2d worked example under
`references/wow_rules.txt`, "…and can attack only your hero if able."), and
601.2c defines the whole modifier class as carrying that fallback: "However,
if such a proposal can't be made (because there are no such characters in
play, or all such characters are Elusive, for example), any other legal
defender can be proposed."

**Deviation:** the engine implements the rulebook's wording, not the card's.
`StackResolver.get_legal_defenders` narrows to the specified character, and
falls back to the full legal-defender list when no narrowed proposal can be
made — so a Mocking Blow'd ally whose target hero has since become Elusive
may attack something else instead of being unable to attack at all.

**Why:** the printed omission is a wording slip, not a different card — the CR
names Mocking Blow explicitly and reproduces it with the clause. Read
literally the card would also interact badly with its OWN first clause: "must
attack if able" plus an unsatisfiable "can attack only" would mean the ally
must attack and has nothing it may attack, which 601.2c exists to prevent.

**Enforcement site:** `StackResolver.get_legal_defenders` (the fallback branch
after the specified-set narrowing).


## Lynda Steele — "must attack if able" locks only the sorcery-speed pass

**Printed text (`dark_portal_178`):** "(1) → Target ally must attack this turn
if able."

This is not a deviation from the card so much as a note on what rule 600.2
actually says, because the intuitive reading ("its next action must be the
attack") is wrong and the engine deliberately does not implement it:

> "…that character's controller can't pass priority while the chain is empty
> during his non-combat action phase if he could legally propose a combat with
> that character."

**Engine behaviour:** `StackResolver.must_attack_blocks_pass` blocks
`pass_priority` — and nothing else. The affected player may play cards, use
powers, place a resource and attack with other characters first, in any order;
they simply cannot leave the phase with the forced attack still available. The
lock is evaluated live, so every "if able" release (the character exhausts, is
killed or bounced, gains a `cannot_attack` restriction, or runs out of legal
defenders) lifts it with no bookkeeping.

**Consequence worth knowing:** the lock bites during the TARGET's controller's
action phase, and the grant is "this turn". Used on your own turn against an
opposing ally the power therefore does nothing at all — it is an instant-speed
play for the OPPONENT's turn. The AI is gated accordingly
(`BaseAI.must_attack_action`).

**Enforcement site:** `StackResolver._pass_priority` (the 600.2 gate), with the
UI/AI reading the same predicate.


## Automatic resource selection (Lazy Peons, Into the Maw of Madness)

**Printed rules:** paying a cost is the player's choice of which ready resources
to exhaust (412.2).

**Engine behaviour:** the player never picks — `StackResolver._resource_pay_order`
selects them. For a plain resource that is game-irrelevant (every ready resource
is worth exactly (1)), which is why the order was originally just a renderer
convenience. It stops being irrelevant the moment a face-up quest cares about its
own exhaust state, so the order carries two explicit exceptions:

- a quest whose completion cost is **destroying** it (Into the Maw of Madness) is
  spent **FIRST** — completing it removes the card anyway, so having already
  exhausted it costs nothing, while spending a fresh resource on it would;
- a quest completed **BY exhausting** it (Lazy Peons) is spent **LAST** — an
  automatic payment would otherwise silently consume the completion cost and
  destroy the card's entire text.

Everything else keeps the old order (face-down cards, then ordinary face-up
cards), and the refund walks the same list in reverse, so a pay-then-retract
round trip is a no-op on which cards ended up exhausted.

**Consequence worth knowing:** with only one ready resource left a cost still
takes Lazy Peons — the exceptions are an ordering, not a reservation. A player
who wants to guarantee the completion must complete it before spending down.

**Enforcement site:** `StackResolver._resource_pay_order` (and
`_resource_refund_order`, which reverses it).
## Annihilator under Dual Wield — one packet, one tag

**Card:** Annihilator (`azeroth_312`) — "Combat damage dealt by your hero with
Annihilator can't be prevented." Reachable only since Dual Wield
(`dark_portal_127`) made two struck weapons possible.

**The rules position.** Rule 303.2b makes each struck weapon a modifier on the
WIELDER's ATK, and combat conclusion deals a single combat damage packet off
that total. So a hero that strikes Annihilator (3) and a plain sword (4) deals
one packet of 7 — there is no "3 of it came from the Annihilator". The damage is
dealt with both weapons, so it is dealt with Annihilator, and the whole packet
is unpreventable.

**What the engine does.** `GameLogic.is_damage_unpreventable` returns true when
ANY weapon associated with the wielder this combat carries the flag. The
alternative — apportioning the packet by weapon and preventing only part of it —
has no basis in the CR's damage model, which never splits a combat packet.

**Consequence worth knowing:** pairing Annihilator with a bigger weapon under
Dual Wield makes the bigger weapon's damage unpreventable too, which is a real
(and probably unintended by the designers) combo. Flagged here rather than
patched, because the packet model is what the rest of prevention depends on.

**Enforcement site:** `GameLogic.is_damage_unpreventable`
(`game_logic/actions/primitives.gd`), read at `_do_combat_conclusion` before the
303.2a associations are cleared. Test: `_test_annihilator_packet_scope`.


## Soul Link — the chosen ally is picked at announcement, not at resolution

**Card:** Soul Link (`azeroth_133`) — "Ongoing: Put 1 damage on an ally in your
party ➜ Prevent the next 1 damage that would be dealt to your hero this turn."

**Printed rules:** the ally is *chosen*, not targeted — "an ally", not "target
ally" — so per 707.1 nothing is announced (only X, modes and targets are locked
in at announcement) and per 709.2b the pick would belong to RESOLUTION.

**Engine:** the pick rides the power as its `chosen_friendly_ally` value in
`target_id`, so it is named when the power is announced.

**Rule 706 is correctly NOT applied.** `chosen_friendly_ally` exists precisely so
this pick skips the `_is_legal_target` gate that the real target kinds
(`friendly_ally`, `ally`, `hero_or_ally`) go through: an **Untargetable** ally in
your own party may pay the cost, and there is no 4217 fizzle for an opponent to
engineer. A card that really does say "target ally in your party" (Into the Fray,
Bizzik Sparkcog) keeps `friendly_ally` and its 706 check.

**Why announce it at all:** the alternative is a direct-call choice point with
its own UI for a decision that hides nothing — the party is public and the power
is free, so choosing late conceals no information from anyone.

**Consequence, and it is small:** the ally is fixed once the power is on the
chain, so an opponent can respond by removing it. That is not a fizzle — like
every sacrifice-style cost this one is paid at RESOLUTION
(`_resolve_use_ally_power`), so the cost simply no-ops and the shield still
resolves (709.2c, "as much as possible happens"). The damage itself is *put*,
not dealt (405.3): unpreventable, invisible to every damage watcher, and
permitted to be exactly fatal.

**Enforcement sites:** `StackResolver._can_use_ally_power` (the
`chosen_friendly_ally` branch), `StackResolver._can_pay_one_extra_power_cost`
(`put_damage_ally`), `StackResolver._resolve_use_ally_power` (the
`put_damage_ally` cost block).


## Plagueborn Meatwall — "remove all damage" is treated as healing

**Card:** Plagueborn Meatwall (`dark_portal_228`) — "When Plagueborn Meatwall
defends against an ally, remove all damage from Plagueborn Meatwall, and he
deals that much melee damage to each attacking ally."

**The question:** the card says *remove damage*, not *heal*. Rule 407.1 defines
the other direction — "to heal an amount of damage from a character is to remove
that much damage from it" — but never says every removal of damage is a heal.

**Engine:** the removal goes through `GameLogic.heal`, the one choke point every
damage removal in the game already passes through.

**Consequence, and it is the only one:** a "can't be healed this turn"
restriction (Mortal Strike's `cant_be_healed_this_turn` rider) stops the removal,
which also empties the reflect — X is the damage *actually removed*, so a
heal-locked Meatwall removes nothing and deals nothing. Nothing else in the game
distinguishes the two phrasings today.

**Why:** routing it anywhere else would mean a second damage-removal primitive
that silently ignores every existing and future heal-modifying effect, for the
sake of one contested interaction. The alternative reading (removal is not
healing, so the lock doesn't apply) is defensible; if it is preferred, the fix is
one call in the `on_defend_vs_ally_reflect_damage` arm of
`StackResolver._resolve_combat_trigger` and this entry goes away.

**Enforcement site:** `StackResolver._resolve_combat_trigger`, the
`on_defend_vs_ally_reflect_damage` arm.

## Brain Freeze — a blocked draw does not deck you

**Card:** Brain Freeze (`azeroth_49`), 3, Instant Ability — Frost, Mage:
"Players can't draw cards this turn."

**The question:** rule 410.6b decks "all players who have been required to draw a
card from an empty deck". Under Brain Freeze a player whose deck is empty is
still *required* to draw — by the draw step, or by a draw effect — and simply
can't. Does the requirement alone deck him?

**Engine:** no. The prohibition is applied at the top of `GameLogic.draw_one`,
ahead of the empty-deck branch, so the draw event never happens at all and
nothing is recorded. A locked player is never decked, whatever the state of his
deck.

**Consequence:** Brain Freeze can never win the game on its own. It cannot be
pointed at an opponent who has just run out of cards to convert a draw step into
a loss, which the opposite reading would make it — a 3-cost instant alternate
win condition, on a card whose printed text is plainly about denying card
advantage for a turn.

**Why:** 410.6b describes an event ("required to draw ... from an empty deck")
rather than a standing obligation, and the rulebook's one worked example of a
draw that doesn't happen — Forbidden Knowledge (716.1d) — explicitly does NOT
deck its controller. That is a replacement rather than a prohibition, so it is
not authority, but it is the closest thing the CR offers and it points this way.

**Note this is a lock on DRAWING alone** (rule 415.9f: an event that puts a card
into a hand from a deck is a draw only if it says the card is *drawn*). A
graveyard fetch (Call the Spirit), a reveal-and-pick (Eagle Eye) and a "look at"
(Track Humanoids) are unaffected. That is the rules reading, not a deviation, and
it is what the AI's `_chain_draws_cards` scan encodes.

**Enforcement site:** `GameLogic.draw_one` in
`game_logic/actions/primitives.gd`.

## Polymorph — the printed text vs the errata

**Card:** Polymorph (`azeroth_58`), 2, Ability — Arcane, Mage. Printed:
"Attach to target ally. Ongoing: Attached ally can't attack or protect, loses
all powers, and is a Sheep."

**What is implemented is the ERRATA**, which the official FAQ and the CR both
carry, and which differs from the printed card in two places:

- **"is a Sheep" is ADDITIVE.** Per 202.3 ("a modifier that adds a tag to a card
  doesn't remove any tags or that card's type unless specified") and the FAQ
  ("It gains the Sheep tag in addition to any others it has"), a Polymorphed
  Bloodclaw is a Sheep *and* still an ally, a Raptor and a Pet (1). The engine
  appends the tag and removes nothing.
- **Card TYPE is untouched.** The FAQ is explicit: "Polymorph doesn't change or
  remove the attached ally's card type. That ally can still be exhausted to
  complete The Love Potion." So the host stays a legal "target ally", still
  counts toward party size, and can still pay an exhaust cost.

The CR (701.4a, 202.3) quotes a further variant, "loses **and can't have**
powers". That is NOT implemented: the FAQ text the card actually shipped with
says a blanked character "can later gain powers", so a keyword granted
afterwards (Sneak's elusive, Into the Fray's ferocity, an aura) does land on a
Polymorphed ally. Only what is PRINTED on the card is silenced.

**Enforcement site:** `GameState.effective_def` in
`game_logic/state/game_state.gd`.


## Polymorph — "Unique" survives a blank text box

**The question:** rule 700.1 makes keywords powers, and the engine's CSV
`keywords` column holds both true keyword powers (protector, ferocity, elusive,
stealth, ranged, untargetable) and the type-line **tags** of 202.2 — `Unique`,
and `Unlimited` if one is ever printed. Blanking the column wholesale would make
a Polymorphed Lady Jaina non-Unique, so a second copy could be played beside
her.

**Engine:** `GameState.TYPE_LINE_TAGS` lists the entries of that column that are
tags rather than powers, and they are kept when the text box is blanked. Rule
202.2 puts them on the RIGHT side of the type line, which is not the text box, so
this is the rules-correct split — it is recorded here only because the CSV
conflates the two and a reader of `effective_def` would not otherwise expect any
keyword to survive.

**Enforcement site:** `GameState.effective_def`.

## The Shatterer — the payment and the weapon pick are direct-call points

**Card:** The Shatterer (`azeroth_334`) — "When your hero deals combat damage
with The Shatterer to a hero, destroy one of that hero's controller's weapons
unless he pays (2)", recipe flag `weapon_combat_dmg_break_weapon:2`.

**Deviation:** by the rules this is a triggered effect (703/708.1) created at
the combat conclusion, so it should be added to the chain and be respondable.
The engine instead opens two direct-call choice points at the end of
`_do_combat_conclusion` — `pending_weapon_break_payer` /
`StackResolver.choose_weapon_break_pay`, then, on a decline,
`pending_weapon_break_chooser` / `choose_weapon_break` — alongside Green Whelp
Armor's bounce, Feral Rage's pay offer and Vestia Abiectus' return, each of
which hard-blocks `can_submit` / `pass_priority` until answered.

**Why:** identical to the Vestia Abiectus entry above. Every other
conclusion-point trigger already works this way, and the chain framework that
exists covers the start-of-turn, combat-STEP (602.1/602.3) and play moments —
the conclusion is not one of them (603.1: "no player gets priority during combat
conclusion"). Nothing observable is lost: nothing is announced (the weapon is
CHOSEN, so 706 never applies), and both decisions are already offered to the
players a window would have served. Enforcement site:
`_fire_weapon_combat_dmg_break` / `_open_next_weapon_break` in
`game_logic/stack_resolver.gd`.

**Reading 1 — the payment comes first.** The CR glossary "Unless" defines it as
*"that player may do [something else]. If he does not, do [something]"*, so the
victim is asked before anything is destroyed, and **being unable to pay is not a
choice**: an unaffordable cost opens no payment point at all and goes straight to
the destruction. Asking in the other order (pick a weapon, then offer to save it)
would leak which weapon the striker wanted and would ask for a pick that a
payment then throws away.

**Reading 2 — the STRIKER picks which weapon.** The printed text says "destroy
one of that hero's controller's weapons" and, unlike the cards that spell it out
("its controller chooses"), names nobody — so the choice belongs to the
controller of the effect, which is the player whose hero struck. Confirmed with
the card's owner before implementing. The pick is skipped when the victim
controls exactly one weapon, and the whole trigger is dropped when they control
none: there is nothing to destroy, hence nothing worth paying for.

**Reading 3 — "your hero deals combat damage" has no role clause,** so a
DEFENDING hero retaliating with a struck Shatterer breaks a weapon exactly as an
attacking one does. That is the printed text taken literally (contrast Thrash
Blade, whose "on each of your turns" restricts it to the wielder's own turn).

---

## Seva Shadowdancer — X is floored at 1

**Card:** `azeroth_216`, 3-cost 2/1 Alliance Night Elf Priest, Rare. "Elusive.
**(X), [Activate] ➜ Seva Shadowdancer heals X damage from target hero or ally.**"

**The rules position:** nothing on the card or in the CR forbids announcing
**X = 0**. The announcement sequence (707.1) checks modes, X, targets and costs
and never asks whether an effect will accomplish anything, so X = 0 is a legal
announcement that pays nothing, heals nothing and simply resolves into a no-op —
the same reading that keeps Point Blank and Expose Armor legal when they can do
nothing (see the RESOLVED "For the Horde! / Rayder / Ryn Dreamstrider" entry for
why an engine-only use restriction is the mistake to avoid here).

**What the engine does instead:** `_can_use_ally_power` refuses `x_value < 1`
for a **freely chosen** X (`StackResolver.power_x_is_free` — a power whose
AMOUNT field is the literal `X`, i.e. X is the payload as well as the price).
The no-target highlight probe correspondingly asks affordability at X = 1, the
convention the X-cost hand cards already use.

**Why:** the deviation costs the player nothing they could ever want. X = 0
spends her `[Activate]` tap — her whole once-per-ready use — to heal zero, so it
is not a play a person makes on purpose; it is a mis-click, and the engine
refusing it is the same service as any other confirmation. It also keeps the
dialog honest: the X prompt would otherwise have to offer a value that visibly
does nothing. Contrast Expose Armor, where X = 0 IS left legal — there the cost
is cards in a graveyard rather than a once-per-turn tap, and a player might
genuinely announce it to trigger a "when you play an ability" payoff without
spending the graveyard.

**Note this floor applies ONLY to a free X.** "Chipper" Ironbane's and Staff of
Dominance's X is derived from the announced target's PRINTED cost
(`power_cost_matches_target`), so a legal 0-cost target must still be allowed to
set X = 0 for them; the two cases are told apart by `power_x_is_free`.

---

## Forbidden Knowledge (azeroth_124) — which copy replaces a draw

**The card:**

> **Remove your deck from the game. Ongoing: If you would draw a card, choose a
> card you removed and put it into your hand instead.**

**The FAQ is explicit on three things and silent on a fourth.** It says the
ongoing power refers only to the cards removed by **that copy**; that you do NOT
lose the game when you run out of cards you removed, because the draw continues
to be replaced; that you DO lose if the card leaves play and you are then
required to draw from an empty deck; and that if you control two or more copies
and one replaces a draw event, "there is no draw event left for the others, so
you only get one 'card you removed'".

**What it does not say is WHICH copy replaces the draw** when you control
several, and with one copy's pool empty and another's full that is a real
difference: the empty copy's replacement would give you nothing.

**What the engine does:** the pools of every copy the player controls are
offered as a **UNION**, and the card picked says which copy replaced the draw.
It is exactly equivalent whenever more than one copy has cards left, and where
it differs it reads the FAQ's "you only get one card you removed" as a statement
about how much you get rather than about which copy is unlucky — a player
holding two copies is not choosing to draw nothing while cards they removed sit
in the RFG zone.

**Why not a per-copy zone:** cards removed this way go to the ordinary
`<owner>_rfg` zone (415.7a) and the copy that removed them is recorded on each
card (`CardInstance.rfg_by`, the shape `stolen_by` / `attached_to` already use).
A real per-copy zone would mean dynamically created zone ids, and every zone
reader in the engine assumes the standard set built by
`Zone.create_standard_zones`.

---

## Curse of Agony (azeroth_121) — removed in response, it still burns

**The card:** "Ongoing: At the start of your turn, put an agony counter on Curse
of Agony, then your hero deals 1 shadow damage to attached character for each
agony counter on Curse of Agony."

If the Curse leaves play while its start-of-turn link waits, 709.2c says only as
much as possible happens: there is no card to put a counter on. How much damage
the rest deals is the question, since leaving play wipes the card's counters
(400.6a). **The engine uses the count the Curse carried when the trigger was
announced** (`params.source_counters`, captured beside Fireball's `host_id` under
709.2d), and adds no new counter. The link's effect exists independently of its
source (707.3), and a count read off a card that has already been reset would
make an answer in the window erase damage the trigger had already committed to.

---

## Dramla Lifebender (dark_portal_207) — Totem cards aren't playable from the graveyard

**The card:** "You can play ally cards from your graveyard."

Per 305.3a a Totem card is an ally card in every zone, so strictly a Totem in
your graveyard is playable while Dramla is in play. **The engine offers only
cards whose type is Ally** (`StackResolver.can_play_from_graveyard`): a Totem
is played through the ability path (`play_ability`), and widening that path's
zone check for one card was not worth the risk. No shipped deck pairs Dramla
with Totems (Undead Hero Required vs Shaman). Everything else follows the FAQ:
the play is identical to one from hand (cost, timing), and retracting it puts
the card back in the graveyard, not the hand.
