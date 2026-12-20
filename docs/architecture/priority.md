# Priorité et chaîne (règle 410)

Extrait de `CLAUDE.md` (découpage du 2026-12-20, contenu **verbatim**).
Voir `docs/INDEX.md` pour la carte complète de la documentation.
Un renvoi « see the *X* section » se résout par la table « Où vit chaque
section » de `docs/INDEX.md`.

Le *pourquoi* de la boucle de priorité est dans `game_logic/priority_policy.md`
— **à lire avant toute simplification de la boucle.**

---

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


### Mandatory immediate-resolution choices (bypass pending_actions):

Some choices must resolve without going through the stack:
- `StackResolver.choose_discard(state, card_id, db)` — pending discard
- `StackResolver.choose_pet_sacrifice(state, card_id, db)` — pet uniqueness violation
- `StackResolver.choose_control_discard(state, card_id, db)` / `decline_control_discard(state, db)` — Infernal's "discard a card, or target opponent gains control". Opened **from the resolution** of its start-of-turn chain link (709.2b — see the Start-of-turn triggered effects section), not when the trigger fires. Unlike a mandatory discard the player MAY decline: control changes (rule 401.3 — card moves to the new controller's ally_row, `just_summoned` set, pet uniqueness re-checked for the new controller). `pass_priority` is also hard-blocked while pending; in the UI the pass button becomes the decline option ("Give up control [Ctrl+Space]") and hand cards highlight red for the discard. Declining is gated behind Ctrl+Space (or the pass button / a card click) — plain Space is absorbed with a hint, so an accidental tap can't hand the card to the opponent.

These are called directly (not via `submit_action`). The blocking guard in `can_submit` prevents anything else while they're pending.
