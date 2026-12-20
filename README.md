# wowtcg-godot — WoW TCG numérique (Godot 4)

Implémentation numérique du *World of Warcraft Trading Card Game* (set
*Heroes of Azeroth* et suivants) en GDScript / Godot 4 : moteur de règles
« headless », IA, table de jeu 2 joueurs (hotseat), éditeur de decks.

## Objet / Objectifs

- Reproduire fidèlement le règles du WoW TCG (`references/wow_rules.txt`),
  y compris les cas limites (fenêtres de priorité, chaîne d'interruptions,
  combat en plusieurs étapes, mots-clés, équipement, formes de héros).
- Séparer strictement **état**, **moteur de règles**, **bus d'événements**,
  **rendu** et **entrées** (humain et IA produisent la même `PendingAction`).
- Permettre le test massif de scénarios sans rendu, et le jeu humain contre IA
  avec une interface complète.

## Structure

| Chemin | Rôle |
|---|---|
| `game_logic/` | Moteur : `stack_resolver.gd` (priorité/chaîne), `turn_manager.gd`, `state/` (GameState, CardInstance, zones, buffs), `actions/primitives.gd`, `deck_manager.gd`, `side_deck_swap.gd`, `stats/`, `audio/` |
| `game_logic/ai/` | `base_ai.gd` (heuristiques), `generic_ai.gd`, `full_random_ai.gd`, profils dans `ai_profiles/` |
| `testing/headless/` | Scénarios headless (`test_scenarios.gd`), primitives, chaîne, gestionnaire de decks, simulation IA vs IA |
| `renderer/` | `board_renderer.gd`, `card_node.gd`, `card_art.gd`, `deck_editor/`, `side_deck_swapper.gd`, scènes de test/playtest |
| `input/` | `input_router.gd` : clics → actions proposées, surlignage de légalité |
| `data/` | `cards.csv` (926 cartes, 20 colonnes), `tokens.csv`, `rules_deviations.md` (écarts assumés), `ui_timing_warnings.md` |
| `decks/` | 21 decks JSON (`battle_ready/`, `ideas/`, `templates/`) |
| `tools/` | Scripts Python d'import et de découpe d'images (`slice_cards.py`, `import_cards.py`, `implemented_synthesis.py`) |
| `references/` | Règles officielles (`wow_rules.txt`, PDF), spec d'architecture (`spec/`), notes de test |
| `CLAUDE.md` | Guide court : invariants du moteur, carte des modules, workflow carte, colonnes CSV, conventions IA |
| `docs/` | Documentation détaillée — `docs/INDEX.md` est le point d'entrée ; `docs/reference/` contient les recettes `effects` et le catalogue des cartes implémentées |
| `scratch_tmp/` | Captures d'écran de travail (vestige, suivi par Git) |

## État

- **Code** : 56 scripts `.gd` hors `skills/`, ~109 000 lignes dont ~75 % de
  tests ; 926 cartes déclarées, **434 implémentées** (`engine_status=implemented`),
  450 lignes encore vides de métadonnées.
- **Build** : Godot **non installé** sur la machine d'audit ; rien n'a été
  compilé ni exécuté. `project.godot` déclare `config/features=4.7`
  (modification locale non commitée, ex-4.6).
- **Scène principale cassée** : `run/main_scene=res://scenes/boards/DuelTable.tscn`
  pointe vers un fichier supprimé au commit `41d2246` (2026-07-02) ; le
  répertoire `scenes/` n'existe plus, donc « Play » échoue au démarrage.
- **Tests** : harnais maison (pas de GUT/gdUnit), exécution **manuelle** scène
  par scène dans l'éditeur ; 893 tests (773 scénarios, 89 deck manager,
  24 primitives, 7 chaîne). Aucun runner headless documenté, aucune CI.
- **Assets** : `assets/cards/` (art découpé, > 3,5 Go) est gitignoré et absent
  du poste ; `tools/slice_cards.py` doit le régénérer avant tout test visuel.
- **Git** : branche `main` = `origin/main` (`f0c75aa`), `project.godot` modifié,
  `skills/` (dépôt Git imbriqué, 1,8 Mo) non suivi et non ignoré.
