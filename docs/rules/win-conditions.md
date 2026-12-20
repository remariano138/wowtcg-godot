# Conditions de victoire (règles 102.1a, 410.6b)

Extrait de `CLAUDE.md` (découpage du 2026-12-20, contenu **verbatim**).
Voir `docs/INDEX.md` pour la carte complète de la documentation.
Un renvoi « see the *X* section » se résout par la table « Où vit chaque
section » de `docs/INDEX.md`.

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
