# Backlog — chantiers ouverts

Extrait de `CLAUDE.md` (découpage du 2026-12-20, contenu **verbatim**).
Voir `docs/INDEX.md` pour la carte complète de la documentation.
Un renvoi « see the *X* section » se résout par la table « Où vit chaque
section » de `docs/INDEX.md`.

---

## Known open issues / next work

- **Combat window AI:** the non-turn AI now plays tagged **combat instants** (Quick Strike) during attack/defend windows via `BaseAI.combat_instant_action` — see AI conventions above. It still never uses ally activated powers (e.g. Grimdron) to counter-attack during enemy combats. Future: extend the window logic to defensive ally-power plays.
- **Next cards to implement:** Check `data/cards.csv` for candidates.
- **`logic/BasicAI_behavior.txt` is legacy** and may be stale — actual AI is fully in `game_logic/ai/base_ai.gd`.
