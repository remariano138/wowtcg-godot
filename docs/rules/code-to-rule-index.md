# Code → Règle — index des numéros de règle cités dans le code moteur

Fichier généré par `tools/check_rule_refs.py index` — ne pas éditer à la main.
Reconstruction inverse de `docs/rules/rule-to-code-coverage.md` (règle → code) :
chaque occurrence d'un numéro de règle dans un commentaire de `game_logic/`.

Statut : inventaire · 302 numéros distincts sur 441 règles du rulebook (68 %)

## `game_logic/actions/primitives.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 102.3, 104.1, 401.1, 401.3b, 404.1, 404.1a, 404.1b, 404.2, 404.2c, 405.1, 407.1, 407.3, 408.3c, 410.6d, 411.1, 411.2, 415.3, 415.3a, 415.9, 704.1b, 713.1, 716.1, 716.1a, 716.1c, 716.1e, 717.1, 717.2a, 717.2b | `#   102.3, 104.1, 401.1, 401.3b, 404.1, 404.1a, 404.1b, 404.2, 404.2c, 405.1, 407.1, 407.3, 408.3c, 410.6d, 41` |
| 118 | 400.5 | `# Rule 400.5 / 410.6c: a host leaving play takes its attachments with it —` |
| 132 | 415.9a | `# Cards leaving play (rule 415.9a — to a graveyard, a hand via Withdraw, the` |
| 194 | 401.3 | `# ESTABLISH a borrowed-control link (rule 401.3) — the one place a card is` |
| 315 | 717.2c | `# StackResolver.defer_packets (the prevention pipeline, rule 717.2c), which is` |
| 332 | 717.2 | `# Rule 717.2: every prevention effect in the game is applied here, in one` |
| 343 | 405.2 | `# Rules 405.2 / 405.3: "A character can be DEALT damage in excess of its` |
| 391 | 408.3b | `# 408.3b's combat-damage flag. The packet already carries it (the opt is` |
| 427 | 717.2 | `# The ONE place damage prevention is applied (rule 717.2). Takes the amount a` |
| 590 | 717.2c | `# (b) Rule 717.2c: exhausted armor prevents damage dealt to the controller's` |
| 949 | 405.3 | `# Rule 405.3: damage "put on" a character (as opposed to "dealt") can't be` |
| 991 | 400.5 | `# discards a card"). Rule 400.5 destroys a host's attachments inside the` |
| 1149 | 415.9d | `# Rule 415.9d: move a card from play to its owner's graveyard. No damage dealt.` |
| 1193 | 410.6b | `# Rule 410.6b: a player required to draw from an empty deck becomes DECKED, and` |
| 1194 | 102.1a | `# 102.1a makes him lose the game immediately. Emptying the deck is NOT itself a` |
| 1393 | 415.9e | `# Rule 415.9e: reveal a card from hand, then put it into its owner's graveyard.` |

## `game_logic/card_database.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 201.4, 204.1 | `#   201.4, 204.1  (card_database.gd)` |

## `game_logic/deck_manager.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 100.2, 100.3, 202.1a, 206.1a | `#   100.2, 100.3, 202.1a, 206.1a  (deck_manager.gd)` |
| 34 | 100.4 | `const MAX_COPIES_PER_NAME := 4   # rule 100.4 (Constructed)` |
| 101 | 100.4 | `# Rule 100.4 counts copies by NAME across the whole deck file — main AND side` |
| 132 | 100.2c | `# 100.2c: Talent cards ("[Spec] Talent" on the type line, tags column) —` |
| 153 | 100.1 | `# 100.1: decks can't include heroes.` |
| 155 | 100.1 | `errors.append("%s'%s' is a Hero — heroes can't be deck cards (rule 100.1)." % [where, def.card_name])` |
| 170 | 100.2c | `errors.append("%s'%s' is a %s Talent but the deck already has the %s Talent '%s' — Talents of different specs ` |
| 176 | 100.4 | `# 100.4: max 4 copies of any card with the same name.` |
| 179 | 100.4 | `errors.append("%d copies of '%s' — maximum is %d (rule 100.4)."` |
| 189 | 100.2b | `# 100.2b: "[Trait] Hero Required" — the deck's hero must have that` |
| 196 | 100.2b | `errors.append("'%s' requires a %s hero — illegal for %s (%s) (rule 100.2b)."` |
| 198 | 100.2a | `# 100.2a: faction icons must match the hero's ("" = neutral, always legal).` |
| 200 | 100.2a | `errors.append("'%s' is %s — illegal for a %s hero (rule 100.2a)."` |
| 202 | 100.2a | `# 100.2a: class icons must share a class with the hero. Abilities and` |
| 215 | 100.2a | `errors.append("'%s' is %s-restricted (%s) — illegal for a %s hero (rule 100.2a)."` |

## `game_logic/events/game_event.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 102.1, 102.2, 717.2d | `#   102.1, 102.2, 717.2d  (game_event.gd)` |
| 43 | 409.1 | `# submission (rule 409.1, hand→chain). Placing a resource is deliberately NOT a` |
| 66 | 400.2 | `# An attachment entered play attached to a host (rule 400.2). Emitted right` |
| 125 | 603.1b | `# Rule 603.1b: a combatant left play (bounced, destroyed, removed from combat)` |
| 258 | 414.3b | `# Form (1) tag-count uniqueness violation (rule 414.3b): `player` must destroy` |
| 290 | 717.2c | `# Armor prevention point opened (rule 717.2c): `player` may exhaust ready DEF` |
| 329 | 600.2 | `# "Must attack this turn if able" placed on a character (rule 600.2 — Lynda` |
| 335 | 601.2c | `# "Can attack only [character] if able" placed on a character (rule 601.2c —` |
| 367 | 602.1 | `# Strike point (rules 602.1 / 602.3): the wielder's controller may strike with` |
| 566 | 708.1a | `# 708.1a: this player has two or more waiting triggered effects and chooses which` |
| 667 | 602.4 | `# A card was removed from combat (rule 602.4) from EITHER role. `role` is` |

## `game_logic/game_manager.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 301.1 | `#   301.1  (game_manager.gd)` |
| 57 | 101.1 | `# Draw starting hand (rule 101.1: 7 cards before first turn).` |

## `game_logic/pending_action.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 705.1 | `#   705.1  (pending_action.gd)` |

## `game_logic/side_deck_swap.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 100.3 | `#   100.3  (side_deck_swap.gd)` |

## `game_logic/stack_resolver.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 102.3, 200.1, 200.2, 201.1, 201.2, 202.1, 205.1a, 205.1b, 206.1, 301.2, 302.1, 303.1, 303.2, 303.3, 304.2, 305.1, 305.2b, 305.2d, 306.1, 306.2, 400.1, 400.6, 403.3, 403.5, 403.6, 403.6a, 403.6b, 404.2a, 405.4, 405.6, 406.1, 406.2, 406.2a, 408.1, 408.2, 408.2a, 408.2c, 408.3, 408.3a, 408.3c, 408.3d, 409.2, 410.2, 410.2a, 410.3, 410.5, 410.6, 413.1, 414.1, 414.2, 414.3c, 414.3d, 415.3b, 415.5a, 415.8d, 502.2, 600.1, 600.2a, 600.2b, 601.2d, 601.2e, 601.2f, 602.2a, 602.2b, 602.4a, 603.1a, 603.2, 603.3, 701.2, 702.1, 702.2, 703.2, 705.1, 705.2, 705.3, 705.5, 706.1a, 706.1b, 707.1a, 707.1b, 707.1f, 707.2, 708.3, 709.1, 709.2, 709.2e, 709.2g, 709.2h, 710.1, 710.1a, 710.1c, 710.1e, 710.1f, 711.2, 712.3, 712.3a, 712.3b, 712.6, 712.7, 714.3c, 715.1, 717.2d, 717.4, 717.4b, 717.4c, 717.6, 717.7, 802.2 | `#   102.3, 200.1, 200.2, 201.1, 201.2, 202.1, 205.1a, 205.1b, 206.1, 301.2, 302.1, 303.1, 303.2, 303.3, 304.2,` |
| 37 | 409.1 | `# Rule 409.1 / 412.1a: card moves from hand to chain on submission.` |
| 113 | 405.3 | `# Rule 405.3: PUT damage, so GameLogic.put_damage is the right` |
| 158 | 600.3 | `# Rule 600.3 (Winter's Grasp): "…unless their controller pays (1) for` |
| 209 | 412.2 | `# Rule 412.2: the "exhaust N allies" extra cost (The Love` |
| 237 | 412.2 | `# Rule 412.2: the [Activate] tap symbol, the once-per-turn mark and` |
| 245 | 707.1e | `# Rule 707.1e: the sacrifice-style costs are part of ANNOUNCEMENT too —` |
| 278 | 501.1 | `# Rule 501.1 / 410: the enter-play trigger's target is chosen AS it goes` |
| 297 | 410.1 | `# Rule 410.1: proposer keeps priority (NOT flipped to opponent).` |
| 309 | 412.1a | `# Rule 412.1a: the card is PLAYED as it is announced onto the chain — so` |
| 311 | 412.1 | `# Rule 412.1: PLAYING a card is announcing an ally, an ability or an` |
| 375 | 406.2b | `# not per-card ones: rule 406.2b makes a board violate when the hero LOSES a` |
| 414 | 410.6c | `# Rule 410.6c: during PPP, each attachment checks whether it is still attached` |
| 487 | 410.6a | `# Rule 410.6a: an in-play ally at 0 or fewer health is destroyed by the` |
| 604 | 708.1b | `# 708.1b: no player gets priority until every waiting triggered effect has` |
| 670 | 600.2 | `# Rule 600.2: a character that "must attack this turn if able" locks its` |
| 690 | 602.1 | `# Rule 602.1/602.3: combat window transitions take priority over phase advance.` |
| 693 | 602.1 | `# Rule 602.1 / 602.3 / 708.1: combat triggered effects are drained one` |
| 710 | 717.2c | `# Rule 717.2c: as the combat damage packets would land, each hero's` |
| 726 | 410.4b | `# Rule 410.4b: chain empty → window closes, phase advances.` |
| 733 | 410.4a | `# Rule 410.4a: topmost link resolves; turn player gets priority.` |
| 762 | 708.1 | `# Rule 708.1: play triggers are drained one at a time like the other two` |
| 891 | 708.1a | `# 708.1a's ordering choice blocks everything until answered via` |
| 970 | 403.1 | `# costs." Rule 403.1 — any part of a cost that would be replaced can't be` |
| 1025 | 409.1 | `# timing (rule 409.1) — playable any time its controller has priority, including` |
| 1030 | 502.1 | `# Rule 502.1 / 1199: non-instants require the NON-COMBAT action phase — illegal` |
| 1040 | 412.2 | `# Rule 412.2: player must be able to afford the cost.` |
| 1047 | 304.1 | `# card type must be Equipment and it enters the hero row (rule 304.1 / 303.1).` |
| 1076 | 409.1 | `# non-instant timing (rule 409.1), exactly as for an Instant Ally.` |
| 1078 | 502.1 | `# Rule 502.1 / 1199: only the non-combat action phase, chain empty, your turn.` |
| 1091 | 412.2 | `# Rule 412.2: player must be able to afford the cost.` |
| 1294 | 409.1 | `# timing (rule 409.1) — playable any time its controller has priority. A` |
| 1524 | 412.2 | `# Cost affordability for a play_* submission (rule 412.2). X-cost cards` |
| 1548 | 706.2 | `# (rule 706.2) — so the highlight probes must go dark when none exists.` |
| 1850 | 707.1c | `# ── Modal links (rule 707.1c — "Choose one:") ──────────────────────────────────` |
| 1943 | 707.1c | `# ── Multi-modal links: "Choose one or more" (rule 707.1c) ──────────────────────` |
| 2088 | 711.3 | `# 711.3: a card can be targeted for interruption only while it's ON the chain,` |
| 2208 | 711.1 | `# Interrupt the link backed by `card_id` (rule 711.1): it leaves the chain` |
| 2251 | 602.3 | `# Point Blank's "If your hero is defending" clause. Rule 602.3: defending exists` |
| 2532 | 707.1d | `# TARGETS. That is rule 707.1d's "variable number of targets", and both clauses` |
| 2553 | 707.1d | `# 707.1d is satisfied vacuously by a link with no targets to choose. Refusing it` |
| 2865 | 412.2 | `# ANNOUNCEMENT (rule 412.2, like The Love Potion's exhaust_allies) — which is` |
| 2908 | 405.3 | `# Rule 405.3 is the whole cost: *put*, not dealt, so it is unpreventable (armor,` |
| 3038 | 414.3b | `# Pets in `player_id`'s party that may pay the cost (rule 414.3b subtype).` |
| 3270 | 414.3b | `# True when `card_id` is an in-play Pet (rule 414.3b subtype).` |
| 3327 | 405.2 | `# 405.2 overkill and 717.2b prevention are inherited from the entry: damage` |
| 3620 | 300.1 | `# An in-play ability CARD (rule 300.1): an ongoing ability in a hero row, a` |
| 3675 | 304.1 | `# hero row, rule 304.1).` |
| 3871 | 202.2 | `# Rule 202.2: a FACE-DOWN card has no characteristics at all — no name,` |
| 4048 | 412.1a | `# Rule 412.1a: turn player's NON-COMBAT action phase only, chain empty.` |
| 4057 | 412.1 | `# Rule 412.1: once per turn.` |
| 4061 | 412.1b | `# Face-up placement (quests/locations only — rule 412.1b).` |
| 4129 | 711.1 | `# If it was interrupted/removed, it fizzles and goes to graveyard (rule 711.1).` |
| 4185 | 305.3a | `# Rule 305.3a: "Totems are ability allies and count as both in all zones" — so a` |
| 4544 | 710.1b | `# Staff of Dominance: "Staff of Dominance enters play exhausted." Rule 710.1b` |
| 4553 | 304.1 | `# Rule 304.1 / 303.1: equipment enters play in its controller's hero row.` |
| 4670 | 305.2a | `# Rule 305.2a: an ability is ongoing if the bold word "Ongoing" appears in its` |
| 4693 | 414.3b | `# ── Forms (rule 414.3b tag-count uniqueness + glossary Bear/Cat Form) ─────────` |
| 4710 | 414.3b | `# Type-line slot tags with tag-count uniqueness (rule 414.3b): Form (N) on the` |
| 4714 | 414.3b | `# Rule 414.3b tag-count uniqueness: each entry is an INDEPENDENT slot, so a` |
| 4788 | 305.3 | `# Rule 305.3: a Totem is an ability ally that enters the ally_row, can't be` |
| 4797 | 305.3a | `# Rule 305.3a: "Totems are ability allies and count as both IN ALL ZONES." So a` |
| 4834 | 400.2 | `# Rule 400.2: a targeted attachment resolves by entering play attached to` |
| 4839 | 305.3 | `# Rule 305.3: a Totem is an ability ALLY — it enters the controller's ally_row` |
| 4846 | 305.3a | `# 305.3a — a Totem is an ability ally, so an opposing Totem entering play` |
| 4976 | 305.2c | `# Rule 305.2c: any other non-attaching ongoing ability enters play in its` |
| 5101 | 400.2 | `# Rule 400.2 / 707.1d: a targeted attachment enters play attached to its` |
| 5105 | 400.5 | `# The attached card stays in play (zone "attached", rule 400.5) providing its` |
| 5449 | 412.1c | `# The ramp itself is rule 412.1c — an ADDITIONAL resource,` |
| 5491 | 601.3 | `# 601.3 recheck then fizzles the proposal (attacker not ready).` |
| 6024 | 711.1 | `# 711.1). All slots select rather than target, so every wave` |
| 6049 | 709.2a | `# 709.2a re-check and its own destroy/game-over check` |
| 6119 | 602.4 | `# and the clause is a no-op). Rule 602.4: removing the` |
| 6194 | 100.2c | `# the deck authorizer enforces via rule 100.2c, not a gate` |
| 6250 | 415.9f | `# one by construction. Per rule 415.9f it is a lock on` |
| 6504 | 710.1b | `# Rule 710.1b: "Lazy Peons enters play exhausted" — set during entry, so the` |
| 6506 | 202.2 | `# FACE-UP ONLY (rule 202.2): a face-down resource has no characteristics at` |
| 6517 | 412.2 | `# Exhaust resources to pay a card's play cost (rule 412.2).` |
| 6929 | 414.3b | `# Rule 414.3b: the number in parentheses on the type line — how many` |
| 7035 | 303.2c, 406.6 | `# 303.2c caps a hero at one weapon per combat; rule 406.6 raises that cap for` |
| 7037 | 406.6 | `# 406.6 beyond the number: a player may never mix a Melee and a Ranged strike` |
| 7131 | 406.6 | `# Rule 406.6: with Dual Wield the hero may strike again this combat.` |
| 7145 | 406.6 | `# offer another one if rule 406.6 allows it, else open the held combat window.` |
| 7250 | 717.2c | `# ── Armor DEF (rule 717.2c) ───────────────────────────────────────────────────` |
| 7308 | 400.5 | `# 400.5 — an attachment is destroyed the instant its host leaves play, so` |
| 7355 | 717.2c | `# ── Armor damage prevention (rule 717.2c) ─────────────────────────────────────` |
| 7468 | 717.2c | `# ── Deferred packet groups (rule 717.2c for non-chain damage sources) ─────────` |
| 7996 | 701.3 | `# powers are instant-speed (rule 701.3) and may respond to something already on the` |
| 8037 | 701.1 | `# same convention as hero powers and quests. Per rule 701.1 this restricts the` |
| 8059 | 701.3 | `# No [Activate] tap symbol on this power (rule 701.3/3216): it isn't gated` |
| 8065 | 701.3 | `# Rule 701.3: summoning sickness applies to activated powers for allies.` |
| 8217 | 602.3b | `# checked at resolution — and rule 602.3b is what it means: a character is in` |
| 8219 | 602.1 | `# 602.1 ("becomes an attacker ... but is NOT YET in combat (602.3)") begins` |
| 8313 | 706.1 | `# (rule 706.1 — "another target" can't repeat the first).` |
| 8325 | 602.3b | `# Rule 602.3b: "An attacker or defender is IN COMBAT while there's an opposing` |
| 8377 | 405.3 | `# Rule 405.3: damage put on a character can't exceed its remaining` |
| 8390 | 405.3 | `# 405.3 — the damage can be exactly fatal, so ANY ally you control` |
| 8414 | 305.3a | `# 305.3a — a Totem card in a graveyard is an ally card.` |
| 8437 | 707.1e | `# EVERY cost of this power was paid at ANNOUNCEMENT (rule 707.1e), on chain` |
| 8886 | 707.1 | `# 707.1 locks in only X, modes and targets), so nothing was` |
| 9026 | 600.2 | `# Rule 600.2 — a pass-priority lock on the target's CONTROLLER, not a` |
| 9095 | 602.4 | `# Rule 602.4: this does NOT end the combat step. The window plays out` |
| 9123 | 602.4 | `# Rule 602.4: this does NOT end the combat step. The window plays out` |
| 9204 | 601.1 | `# Rule 601.1: non-combat action phase only, chain empty, turn player.` |
| 9225 | 601.2a | `# Rule 601.2a: attacker must be ready.` |
| 9228 | 601.2a | `# Rule 601.2a / 302.2: ally summoning sickness (heroes immune per 301.3).` |
| 9236 | 305.3a | `# Rule 305.3a: Totems can't be proposed as attackers.` |
| 9256 | 601.2b | `# Rule 601.2b: defender must not be Elusive.` |
| 9271 | 301.3 | `# Hero (rule 301.3: no summoning sickness; still must be ready per 601.2a).` |
| 9276 | 600.2 | `# as an attacker (601.2), and rule 600.2's "must attack IF ABLE" therefore` |
| 9299 | 302.2 | `# Allies (rule 302.2: just_summoned unless Ferocity).` |
| 9305 | 305.3a | `# Rule 305.3a: Totems can't be proposed as attackers.` |
| 9319 | 600.3 | `# Rule 600.3 (Winter's Grasp): an ally whose controller can't pay the` |
| 9330 | 601.2c | `# 601.2c narrowing and before Winter's Grasp's affordability filter: the` |
| 9364 | 601.2c | `# Rules 601.2c / 601.2d — "can attack only [character] if able". Two sources` |
| 9371 | 600.3 | `# Rule 600.3 (Winter's Grasp): the tax is an additional cost to ANNOUNCING the` |
| 9376 | 601.3 | `# 601.3 re-check deliberately doesn't ask again, since by then the tax has` |
| 9388 | 601.2c | `# Rules 601.2c / 601.2d applied to a candidate list: narrow it to the specified` |
| 9406 | 601.2c | `# 601.2c: "However, if such a proposal can't be made (because there are` |
| 9415 | 601.2c | `# Rule 601.2c/d as a PROHIBITION question, for the 601.3 re-check: is this` |
| 9453 | 602.2 | `# Returns instance_ids of all characters that can protect this combat (rule 602.2).` |
| 9517 | 600.3 | `# Rule 600.3 — "can't attack unless its controller [pays a cost]" (Winter's` |
| 9630 | 601.2c | `# Rule 601.2c: "can attack only your hero if able" (Mocking Blow's second` |
| 9675 | 600.2 | `# ── "must attack" / "can attack only" (rules 600.2, 601.2c-d) ─────────────────` |
| 9704 | 601.2c | `# 601.2c "if able" fallback is applied by the caller).` |
| 9705 | 601.2 | `# Rule 601.2-style PROHIBITION: the characters this attacker may NOT be proposed` |
| 9736 | 600.2 | `# Rule 600.2: the ids of characters `player_id` controls that MUST attack right` |
| 9753 | 600.3 | `# Rule 600.3: a character under BOTH a "must attack if able" modifier and` |
| 9769 | 600.2 | `# True when rule 600.2 forbids `player_id` from passing priority right now: one` |
| 9808 | 303.2a | `# it (rule 303.2a). THE ONE READ for "did this hero deal combat damage WITH` |
| 9822 | 703.3 | `# Rule 703.3 says the same thing from the other end: the destroyed weapon's` |
| 9855 | 303.2b | `# Combat damage TYPE for a character (rule 303.2b). A hero's combat damage takes` |
| 9864 | 303.2a | `# 303.2a — the damage type is half of the same strike modifier as the` |
| 10022 | 700.1 | `# The card's OWN printed keywords. Rule 700.1 makes a keyword a power, so` |
| 10150 | 400.5 | `# GameState._marked_target_atk_aura. Rule 400.5 does the cleanup for free:` |
| 10183 | 602.2 | `# Rule 602.2: if either combatant left play during the window, go to conclusion.` |
| 10188 | 602.2 | `# Protect point — still not using the chain (rule 602.2).` |
| 10199 | 602.3 | `# Opens the Defend Window (rule 602.3): the proposed defender becomes the defender` |
| 10208 | 602.3 | `# Rule 602.3: the proposed defender becomes the defender NOW, so "when this` |
| 10213 | 602.3 | `# 602.3: the protect point is over, so combat_defender is now the SETTLED` |
| 10253 | 601.3 | `# Rule 601.3: recheck legality as proposal resolves.` |
| 10273 | 602.1 | `# Rule 602.1: combat step starts — attacker exhausts now, then Attack Window opens.` |
| 10277 | 602.1 | `# 602.1: this is the PROPOSED defender — the protect point hasn't happened` |
| 10294 | 602.1 | `# Rule 602.1: "when this attacks" powers TRIGGER now (Morik, Donna Calister,` |
| 10299 | 602.1 | `# Rule 602.1: the attacking player can strike with weapons now (and only` |
| 10447 | 602.2 | `# Rule 602.2: exhaust the protector; it becomes the new defender.` |
| 10455 | 602.3 | `# Rule 602.3: protect point concludes, now open the Defend Window.` |
| 10469 | 603.1b | `# Rule 603.1b: if either side is gone, no damage.` |
| 10497 | 603.1 | `# Rule 603.1: both deal damage simultaneously.` |
| 10632 | 305.2 | `# Green Whelp Armor (rule 305.2 triggered equipment power): when an attacking` |
| 10661 | 305.2 | `# Devilsaur Leggings (rule 305.2 triggered equipment power): "When your hero` |
| 10683 | 305.2 | `# Iceblade Hacker (rule 305.2 triggered equipment power): "When your hero` |
| 10692 | 305.2 | `# Wraith Scythe (rule 305.2 triggered equipment power): "When your hero` |
| 10703 | 305.2 | `# Thrash Blade (rule 305.2 triggered equipment power): "When your hero deals` |
| 10712 | 305.2 | `# The Shatterer (rule 305.2 triggered equipment power): "When your hero deals` |
| 10722 | 305.2 | `# Brain Hacker (rule 305.2 triggered equipment power): "When your hero deals` |
| 10731 | 305.2 | `# Mugger's Belt (rule 305.2 triggered equipment power): "When your hero deals` |
| 10741 | 305.2 | `# Flame Wrath (rule 305.2 triggered equipment power): "When your hero deals` |
| 11310 | 405.2 | `# 405.2 overkill still counts as damage dealt.` |
| 11485 | 412.1c | `# shape. "Put the top card ... into your resource row" is a rule 412.1c` |
| 11528 | 412.1c | `# Rule 412.1c additional resource: the top card of the deck, unseen, face down` |
| 11809 | 703.3 | `# Skorn's watcher snapshot. Rule 703.3 makes a triggered power active while its` |
| 11999 | 400.5 | `# The one hazard is rule 400.5: a host leaving play takes its attachments with` |
| 12157 | 710.1b | `# Rule 710.1b: "enters play exhausted" is processed DURING entry — the` |
| 12164 | 413.2 | `# Rule 413.2: the owner shuffles his deck after the search — whether or not` |
| 12192 | 413.3 | `# Circle of Life search). "" declines, and rule 413.3 lets a search of a` |
| 12194 | 413.2 | `# 413.2 shuffles the deck.` |
| 12307 | 305.3a | `# 305.3a — a Totem card in a graveyard is an ally card.` |
| 12315 | 408.3b | `# Rule 408.3b gives a packet a combat damage flag "if the packet was created` |
| 12765 | 415.7 | `# _to_rfg removes them from the game (rule 415.7 — owner's RFG zone).` |
| 12814 | 413.2, 413.3 | `# (rule 413.2). MIN 0 means the reward may find nothing (rule 413.3) — the` |
| 12865 | 412.2 | `# graveyard-target rewards) and exhausted on chain entry — rule 412.2, same` |
| 12881 | 412.2 | `# additional cost paid at ANNOUNCEMENT (rule 412.2, like The Love Potion's` |
| 12899 | 412.2 | `# is exhausting the quest ITSELF, so it is paid at announcement (rule 412.2)` |
| 12908 | 710.1b | `# Rule 710.1b: "enters play exhausted" is processed DURING entry, not as a ready` |
| 12946 | 701.1 | `# "Use only on your turn" (rule 701.1) — the ONE turn-player gate, shared by` |
| 13091 | 305.3a | `# 305.3a — a Totem card counts as an ally card in every zone.` |
| 13417 | 415.7a | `# RFG zone (rule 415.7a) instead of the hand.` |
| 13459 | 413.2 | `# 413.2/415.3b: the owner shuffles the deck after the search — do` |
| 13470 | 413.2 | `# 413.2: the owner SHUFFLES the deck after searching it, and does so even when` |
| 14121 | 415.9a | `# 415.9a resets damage/exhaust/buffs, 400.5 destroys the ally's attachments, a` |
| 14222 | 711.1 | `# 711.1: the whole text is interrupted and the card goes to its OWNER's` |
| 14370 | 401.3 | `# (rule 401.3: the new controller moves it to his ally row). just_summoned is` |
| 14443 | 412.1c | `# Rule 412.1c: a resource put into the row by an EFFECT is an additional` |
| 14462 | 412.1b | `# 412.1b: anything other than a quest or location can only be placed face` |
| 14664 | 412.2 | `# Pay an activated power's exhaust-style costs (rule 412.2 — paid on chain entry,` |
| 14689 | 707.1e | `# Sacrifice-style extra costs, paid at ANNOUNCEMENT (rule 707.1e — "You must` |
| 14721 | 405.3 | `# Rule 405.3: put (not deal) damage on the source itself (Acolyte Demia;` |
| 14730 | 415.7a | `# game (rule 415.7a — owner's RFG zone). The specific cards are auto-` |
| 14862 | 412.2 | `# Refund resources exhausted at submission time (rule 412.2 costs are paid on` |
| 14930 | 600.3 | `# Rule 600.3: the attack tax (Winter's Grasp) was paid on chain entry too.` |
| 14960 | 701.3 | `# Hero powers are instants by default (rule 701.3) — usable any time player has` |
| 14980 | 701.1 | `# "Use only on your turn" (rule 701.1): turn player ONLY — the power stays` |
| 15515 | 305.3a | `# 305.3a. Unlike every other enter-play pool these targets are NOT in play, so` |
| 15649 | 601.3 | `# 601.3 recheck — Exhaustion's interrupt on an Instant Ally body.` |
| 15689 | 401.3 | `# (rule 401.3). Per the FAQ the equipment moves to the new` |
| 15699 | 414.3 | `# 414.3: it counts against the new controller's slots like any other` |
| 15707 | 500.2 | `# ── "At the start of [this] turn" triggered effects (rule 500.2 / 501.1a) ─────` |
| 15740 | 708.1a | `# 708.1a (Voss Treebender vs Donna Calister: "your effect is added to the chain` |
| 15745 | 707.1 | `# 707.1 is the complete list of what is chosen at ANNOUNCEMENT: X, modes and` |
| 15775 | 708.2 | `# 708.2 — the link can't be added, so the effect ceases to exist). Returns the` |
| 15781 | 708.1a | `# 708.1a: the adding player is the turn player while he has any left,` |
| 15802 | 707.1d | `# 707.1d / 708.2: no legal target → the link can't be added at all.` |
| 15825 | 708.1b | `# 708.1b satisfied — every waiting effect is on the chain. NOW a window` |
| 15845 | 708.1a | `# 708.1a ordering choice picks from. Sources that are no longer active are left` |
| 15948 | 708.1b | `# 708.1b: keep adding — nobody gets priority until the queue is empty.` |
| 15967 | 709.2d | `# 709.2d: information a link needs that isn't locked in at announcement is` |
| 16168 | 709.2b | `# 709.2b: the choice is made HERE, as the link resolves — not at` |
| 16201 | 709.2b | `# 709.2b: the payment is made HERE, as the link resolves — 707.1 locks in` |
| 16212 | 709.2c | `# 709.2c: if the source left play in the response window there is nothing` |
| 16248 | 709.2b | `# 709.2b: the payment belongs to RESOLUTION, so resources freed in the` |
| 16317 | 709.2c | `# 709.2c: a Wisp that left the graveyard in the response window (exiled` |
| 16340 | 709.2f | `# 709.2f gates the burn on the destroy having actually been PERFORMED —` |
| 16364 | 709.2c | `# 709.2c: a source that already left play in the response window has` |
| 16463 | 707.3 | `#   707.3 — the SOURCE is not re-checked. Once the effect is on the chain it` |
| 16469 | 709.2b | `#   709.2b — the PAYLOAD is read at resolution, live. Venomstrike's victim list,` |
| 16490 | 709.2c | `# 709.2c: no source left to ready.` |
| 16538 | 709.2c | `# 709.2c: the hero is re-read here rather than captured, and with no` |
| 16571 | 709.2c | `# 709.2c: a Zarg that left play in the window has nothing to destroy.` |
| 16611 | 703.3 | `# 703.3 was settled at collection: a Venomstrike destroyed earlier in` |
| 16626 | 408.2b | `# 408.2b: no packet is created for a character no longer in play —` |
| 16667 | 709.2c | `# 709.2c: a Blessing already gone has nothing to destroy. Note its` |
| 16964 | 708.1 | `# ── Play-triggered effects (rule 708.1) ───────────────────────────────────────` |
| 17008 | 412.1 | `# all trigger it (rule 412.1; placing a resource is not a play, and neither` |
| 17115 | 410.1 | `# Rule 410.1: whoever adds a link to the chain keeps priority. Unlike the` |
| 17177 | 400.5 | `# 400.5 detaches it from the host.` |
| 17202 | 602.1 | `# ── Combat-step triggered effects (rules 602.1 / 602.3 / 708.1) ───────────────` |
| 17356 | 601.2 | `# 601.2), and only the FIRST is protecting. `combat_protector` is set in` |
| 17452 | 707.1 | `# 707.1 the announcement sequence is abandoned, so nothing of it happens — and` |
| 17514 | 709.2d | `# 709.2d: what the link needs that isn't re-readable at resolution is captured` |
| 17676 | 709.2f | `# 709.2f is the whole card: "destroy her" is an ACTION, and the following` |
| 17846 | 703.3c | `# Called AFTER the card has already moved to the graveyard (rule 703.3c).` |
| 18201 | 410.6a | `# alive because of that bonus must die now (rule 410.6a state-based death),` |
| 18248 | 414.3b | `# ── Pet capacity (rule 414.3b) ────────────────────────────────────────────────` |
| 18321 | 414.3b | `# ── Pet uniqueness (rule 414.3b) ──────────────────────────────────────────────` |
| 18355 | 103.3 | `# 103.3: a uniqueness destruction is "by the game" — never replaced (Dramla).` |
| 18369 | 414.3 | `# ── Equipment slot uniqueness (rule 414.3) ────────────────────────────────────` |
| 18518 | 414.3b | `# 414.3b: the STRICTEST printed capacity in the group wins.` |
| 18583 | 414.3a | `# ── Name-based uniqueness (rule 414.3a — the "Unique" tag) ────────────────────` |
| 18628 | 103.3 | `# 103.3: by the game — can't be replaced (Dramla Lifebender).` |
| 18648 | 414.3b | `# ── Slot-tag uniqueness: Form (N) / Aspect (N) (rule 414.3b) ──────────────────` |

## `game_logic/state/buff.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 712.1, 712.5, 714.1, 714.3, 714.3a, 714.3d, 714.3f | `#   712.1, 712.5, 714.1, 714.3, 714.3a, 714.3d, 714.3f  (buff.gd)` |

## `game_logic/state/card_def.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 202.1, 202.4, 203.1, 203.2, 205.1, 206.1a, 206.1b, 404.2, 712.2 | `#   202.1, 202.4, 203.1, 203.2, 205.1, 206.1a, 206.1b, 404.2, 712.2  (card_def.gd)` |
| 51 | 100.2a | `# legality (rule 100.2a) and Lok'delar's "when you play a <class> ability" play` |
| 131 | 305.3a | `# Rule 305.3a: "Totems are ability allies and count as both in all zones." A` |

## `game_logic/state/card_instance.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 201.3, 303.3, 401.1, 401.3a, 404.1, 415.8c, 701.4 | `#   201.3, 303.3, 401.1, 401.3a, 404.1, 415.8c, 701.4  (card_instance.gd)` |
| 14 | 401.2 | `var owner: String           # player_id in whose deck this card started (rule 401.2)` |
| 16 | 401.3 | `# can differ via effects like Mind Control (rule 401.3)` |
| 21 | 400.5 | `#   "attached" — in play but physically under a host card (rule 400.5)` |
| 44 | 401.3 | `# ── Borrowed control (Nyn'jah — rule 401.3) ───────────────────────────────────` |

## `game_logic/state/game_state.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 103.2, 104.2, 201.1, 202.3, 202.5, 203.2, 205.1, 403.2, 403.6a, 411.2, 415.4a, 415.8, 415.8a, 415.8b, 601.2f, 701.4a, 704.1, 704.1a, 710.1d, 712.4, 714.2, 714.3e, 715.1, 716.1 | `#   103.2, 104.2, 201.1, 202.3, 202.5, 203.2, 205.1, 403.2, 403.6a, 411.2, 415.4a, 415.8, 415.8a, 415.8b, 601.` |
| 120 | 415.9f | `# construction, and per rule 415.9f it is a lock on DRAWING alone: a graveyard` |
| 153 | 414.3 | `# ── Uniqueness re-check queue (rules 414.3 / 414.3a / 414.3b) ─────────────────` |
| 176 | 602.3 | `# Rule 602.3: the protect point has passed, so combat_defender is the SETTLED` |
| 183 | 602.1 | `# Rule 602.1 / 602.3: priority windows within a combat step.` |
| 186 | 303.2a | `# Weapon strikes (rule 303.2a): wielder instance_id -> Array[String] of weapon` |
| 194 | 602.1 | `# Strike point (rules 602.1 / 602.3): non-empty while a hero's controller must` |
| 216 | 305.2 | `# Green Whelp Armor triggered bounce (rule 305.2 triggered equipment power): after` |
| 335 | 717.2c | `# Armor prevention point (rule 717.2c): opened at the moment a damage packet` |
| 375 | 414.3 | `# Equipment slot uniqueness (rule 414.3): player must destroy equipment until at` |
| 379 | 414.3a | `# Name-based uniqueness (rule 414.3a — the "Unique" tag): a player may not` |
| 384 | 414.3b | `# Form (1) tag-count uniqueness (rule 414.3b — Bear Form / Cat Form / Bash / Claw):` |
| 404 | 412.1c | `# legal resolution, like the control discard above. Rule 412.1c: a resource put` |
| 437 | 501.1a | `# ── "At the start of [this] turn" triggered effects (rule 501.1a / 500.2) ─────` |
| 459 | 708.1b | `# 708.1b holds. Non-target choices are NOT made here; per 709.2b they are made` |
| 463 | 708.1a | `# 708.1a: "first the turn player chooses in what order his triggered effects go` |
| 496 | 708.1 | `# ── Play-triggered effects (rule 708.1 — "When you play a Holy ability, …") ───` |
| 513 | 602.1 | `# ── Combat-step triggered effects (rule 602.1 / 602.3 / 708.1) ───────────────` |
| 661 | 410.6b | `# 410.6b). A decked player immediately loses the game (102.1a); if every` |
| 742 | 700.3 | `# ── Lost powers / added ally types (rule 700.3, 202.3 — Polymorph) ────────────` |
| 746 | 700.3 | `# Rule 700.3: a card that loses its powers "effectively has a blank text box",` |
| 917 | 700.3 | `# 700.3 — a blank text box. Stats, cost, type and name are untouched.` |
| 920 | 202.2 | `# 202.2, and a tag is not a power — a polymorphed Lady Jaina is still` |
| 1121 | 303.2b | `# (3b) Strike modifier (rule 303.2b): +X ATK per weapon associated with this` |
| 1123 | 303.2b | `# 303.2b ends "a strike modifier always uses information from the current` |
| 1423 | 305.2c | `# +Y health." Lives in the hero row (rule 305.2c).` |
| 1610 | 503.2a | `# Rule 503.2a max hand size, with live attachment modifiers: Arcane Intellect` |
| 1750 | 305.2c | `# +Y health." Lives in the hero row (rule 305.2c).` |
| 1843 | 303.2a | `# Rule 303.2a — is `weapon_id` still associated with the wielder that struck it?` |

## `game_logic/state/player_state.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 301.2 | `#   301.2  (player_state.gd)` |
| 26 | 415.4b | `# Rule 415.4b: default is 7; some card effects raise or lower it.` |
| 33 | 717.2c | `# Damage prevention pool from exhausted armor (rule 717.2c). Built at an open` |
| 56 | 412.2 | `# (cost paid on chain entry, rule 412.2 — so retracting that announcement` |

## `game_logic/state/zone.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 415.1, 415.2, 415.3, 415.4, 415.5, 415.6 | `#   415.1, 415.2, 415.3, 415.4, 415.5, 415.6  (zone.gd)` |
| 19 | 415.7 | `#   "rfg"           — removed from game (rule 415.7); usually face-down` |
| 47 | 415.6a | `# Rule 415.6a / 415.9: chain is a shared zone where cards sit while proposed.` |
| 48 | 409.1 | `# Rule 409.1: playing a card moves it from its zone into the chain.` |

## `game_logic/stats/stat_tracker.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 24 | 717.2 | `#                  because something prevented them (rule 717.2): armor exhausted` |
| 31 | 412.1 | `#                  412.1). Face-up placements (quests/locations, 412.1b) are` |
| 91 | 103.4 | `# redraw, rule 103.4) decrement so the base-7 opening deal isn't` |

## `game_logic/turn_manager.gd`

| Ligne | Numéros | Extrait |
|---|---|---|
| 2 | 101.2, 404.1d, 410.4, 500.1, 501.2, 501.2a, 503.2, 700.2, 703.1, 703.6, 705.4, 802.1 | `#   101.2, 404.1d, 410.4, 500.1, 501.2, 501.2a, 503.2, 700.2, 703.1, 703.6, 705.4, 802.1  (turn_manager.gd)` |
| 55 | 103.4 | `# Phase 2: always redraw exactly STARTING_HAND_SIZE cards (rule 103.4).` |
| 124 | 304.3 | `# Safety: leftover armor block never survives into a new turn (rule 304.3` |
| 189 | 500.2 | `# Rule 500.2 / 501.1a: start-of-turn powers TRIGGER here, but a triggered` |
| 191 | 708.1 | `# 708.1), so every one of them is respondable. Collect them all into one` |
| 228 | 501.2b | `# Rule 501.2b: first player skips the draw step on the very first turn.` |
| 255 | 503.1 | `# Rule 503.1 / 708.1: end-of-turn powers TRIGGER as the end step starts, but` |
| 288 | 503.2a | `# Rule 503.2a: wrap-up step — discard to max hand size before turn advances.` |
| 375 | 501.1a | `# ── Start-of-turn trigger collection (rule 501.1a / 500.2 / 708.1a) ───────────` |
| 408 | 703.3a | `# that player's GRAVEYARD — rule 703.3a: "a card's power that can trigger only` |
| 450 | 703.3a | `# 703.3a: powers that function from the graveyard. Only the turn player's` |
| 547 | 503.1 | `# ── End-of-turn trigger collection (rule 503.1 / 708.1a) ─────────────────────` |
