# Interface — surlignage, graveyard, mute, spread, layout

Extrait de `CLAUDE.md` (découpage du 2026-12-20, contenu **verbatim**).
Voir `docs/INDEX.md` pour la carte complète de la documentation.
Un renvoi « see the *X* section » se résout par la table « Où vit chaque
section » de `docs/INDEX.md`.

Les avertissements de timing UI sont dans `data/ui_timing_warnings.md`.

---

## Highlight color conventions (input_router.gd → board_renderer.gd)

- **Green** (`Color(0.2, 1.0, 0.3)`) — default, normal playable cards / targeting
- **Red** (`Color(1.0, 0.25, 0.25)`) — mandatory choice: discard (`start_discard_mode`) or pet sacrifice (`start_pet_sacrifice_mode`)

- **Blue** (`BoardRenderer.SELECTED_TARGET_COLOR`) — a target ALREADY PICKED in a multi-pick announcement (Crushing Blow, Ravenous Bite, Chain Lightning, Multi-Shot, Cleave, Lightning Storm, Skewer, Sever the Cord, Shock and Soothe). `InputRouter.get_selected_target_ids` is the one place every flow's picks are collected for display, and `selected_highlights_updated` is emitted LAST by `refresh_highlights()` so it paints over the other two passes — a picked target normally drops out of the remaining-candidates list and would otherwise go dark, looking exactly like a card that was never clicked.

`refresh_highlights()` emits `highlights_updated(ids, color)`. The color is stored as `_highlight_color` in `InputRouter` and reset to green when the mandatory mode ends.


## Graveyard browser (playtest.gd `_open_gy_dialog`)

- **Deck searches announced with their picks** (Premeditation, The Missing Diplomat:
  `_gy_search_mode`) can't be cancelled: no Cancel button, Esc and right-click do
  nothing, or the deck could be read for free. Confirming no card is legal (413.3).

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
- **Pass button and keyboard (playtest.gd).** `_pass_state()` is the one answer to
  "what does passing do right now": action, label, key, hint. The button shows it,
  `_press_pass_key` obeys it, `_do_pass` runs it — add a case there, never a test in
  a key handler. An owed decision names itself (`OWED_TEXT`: "Sacrifice a pet") and
  offers no key unless it can be declined from the button. Both end-of-turn passes
  take Ctrl+Space, so tapping Space can't skip them: our own ("Wrap Up" / "End Turn")
  and the opponent's end phase with an empty chain ("Pass to take turn").
- **Who gets a key**: `_key_owner()` names the topmost window (hand-off, dialogs,
  card browser, choice popup, else the board) and `_press_key` is what each does with
  it. A pass key never reaches the board from under a window. `InputRouter` handles
  card clicks only.
