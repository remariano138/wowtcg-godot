# Optimiser le développement Godot dans OpenCode (plan local)

Date : 2026-12-19
Statut : proposition (non implémentée, sauf la skill `journal` déjà en place).
Contexte : projet Godot 4.7 (GDScript), moteur WoW TCG, tests headless dans `game_logic/tests/`, Godot installé via Flatpak (`org.godotengine.Godot` 4.7.2).

## Constats propres à ce repo

- `CLAUDE.md` est très volumineux (~843 Ko) : coûteux à charger comme contexte permanent. `PLAN.md` prévoit déjà de le découper vers `docs/` et de garder un guide court.
- Godot n'est pas dans le `PATH` ; la commande qui fonctionne est :
  `flatpak run --filesystem=/run/media/remi/DATA/wowtcg-godot org.godotengine.Godot --headless --path /run/media/remi/DATA/wowtcg-godot <scene|--script>`
- La scène principale pointait vers `res://scenes/boards/DuelTable.tscn` (dossier absent). Corrigé : `project.godot` pointe maintenant vers `res://playtest.tscn` (scène existante, aussi utilisée par le deck editor).
- Baseline de test documentée dans `testing/TEST_PLAN.md` (primitives/stack/scenarios verts ; deck_manager a 8 échecs d'assets tokens manquants ; `sim_ai_vs_ai.gd` reproduit des stalls).

## Pistes (par priorité)

### 1. Skill `godot-test` + script de lancement (gain immédiat)
- Ajouter `.opencode/skills/godot-test/SKILL.md` qui encode la commande Flatpak correcte et le mapping des suites :
  - `res://game_logic/tests/test_primitives.tscn`
  - `res://game_logic/tests/test_stack.tscn`
  - `res://game_logic/tests/test_scenarios.tscn`
  - `res://game_logic/tests/test_deck_manager.tscn`
  - repro stalls : `--script res://game_logic/tests/sim_ai_vs_ai.gd` (sort en erreur quand un deadlock est trouvé ; ce n'est pas une suite "verte/rouge").
- Ajouter `testing/run_tests.sh` (ou un `justfile`/`Makefile`) qui wrappe Flatpak + `--headless --path`, lance les 4 suites, affiche les lignes `Results/ALL TESTS PASSED` et renvoie un code non nul en cas d'échec.
- S'appuyer sur `testing/TEST_PLAN.md` comme référence.

### 2. Réduire le contexte permanent
- Créer un `AGENTS.md` (ou `opencode.jsonc` avec `instructions`) court contenant uniquement : commandes de test, conventions critiques (IDs `expansion_collector`, séparation engine/renderer, où placer cartes/tests), et liens vers la doc détaillée.
- Garder `CLAUDE.md` comme référence consultée à la demande, pas comme prompt systématique.
- OpenCode : la config projet se fait via `opencode.json(c)` (`$schema: https://opencode.ai/config.json`) ; les changements sont pris à chaud.

### 3. Skill `godot-card` (workflow d'implémentation d'une carte)
- Encoder le workflow en 6 étapes (déjà décrit dans `CLAUDE.md`) : vérifier keywords/recettes existants, CSV, logique, tests scénarios, données, validation headless.
- Rappels intégrés : ne pas dupliquer une recette existante ; pour une mécanique nouvelle, ajouter un scénario comportemental (`test_scenarios.gd`) ET une vérification recette/flag (`test_deck_manager.gd`).

### 4. Fiabiliser l'exécution Godot
- Documenter (skill/script) l'obligation d'utiliser Flatpak avec `--filesystem=/run/media/remi/DATA/wowtcg-godot` (binaire absent du `PATH`).
- Option machine (hors repo) : alias/wrapper `godot4` vers la commande Flatpak.
- [Fait] `main_scene` corrigée vers `res://playtest.tscn` (la scène `DuelTable.tscn` n'est pas présente dans le dépôt).

### 5. Discipline de test
- Pour une modif moteur/carte : lancer la suite ciblée d'abord, puis les 4 suites avant de conclure.
- `sim_ai_vs_ai.gd` = outil de repro des stalls (deadlocks), pas un gate "vert".
- Garder les tests déterministes, headless, sans dépendance réseau/asset optionnel non versionné.

### 6. Hygiène repo
- `.godot/` et `Tools/atlas_cache/` sont ignorés ; ne pas versionner les artefacts régénérables.
- `assets/` est ignoré (local) : les vérifications d'assets (ex. tokens manquants) dépendent de la présence locale des imports/assets.
- Nettoyage déjà effectué (2026-12-19) : suppression d'un script temp racine accidentel, de `scratch_tmp/` et de 5 résidus `.godot/imported/*.tmp`.

## Décisions à prendre (avant implémentation)

- Format du lanceur de tests : `testing/run_tests.sh` simple vs `justfile`/`Makefile`.
- Stratégie de contexte : `AGENTS.md` seul, ou `opencode.jsonc` + instructions + découpage de `CLAUDE.md` selon `PLAN.md`.

## Références

- `testing/TEST_PLAN.md` — plan de test et baseline.
- `PLAN.md` — plan de rangement de la documentation (découpage de `CLAUDE.md`).
- `.opencode/skills/journal/SKILL.md` — exemple de skill projet déjà en place.
- `project.godot` — config Godot (main scene, version 4.7).
- https://opencode.ai/docs/skills — format des skills OpenCode.
- https://opencode.ai/docs/config — config projet OpenCode.