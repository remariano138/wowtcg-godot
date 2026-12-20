# Journal

> Journal quotidien des modifications — format changelog ( entrée la plus récente en premier ).

<!-- NOUVELLE ENTRÉE ICI — au-dessus des précédentes -->

## 2026-12-20 — Dimanche 20 décembre 2026

### Synthèse
Journée de documentation et de nettoyage du dépôt : audit initial (README,
ROADMAP, TODO), conversion des règles officielles en Markdown, restructuration
du guide `skills/AGENTS.md` et suppression de fichiers morts. L'après-midi a
été consacré à l'audit de la couche de règles `game_logic/` et de sa suite de
tests, conclu par un runner headless `testing/run_tests.sh` exécuté avec Godot
4.7.2 (flatpak). En fin de journée, synchronisation avec `origin/main` (7
commits distants récupérés, travail local rebasé par-dessus), correction de la
scène principale vers `res://playtest.tscn` et ajustement de trois listes de
decks. Aucun code de moteur ou de rendu n'a été modifié.

### Détail

#### 1. Documentation du projet — racine `wowtcg-godot`

| Hash | Heure | Contenu |
|---|---|---|
| `0b97006` | 14:49 | Audit du projet : création de `README.md`, `ROADMAP.md` (19 perspectives R1–R19) et `TODO.md` (14 actions T1–T14) |
| `6052088` | 15:02 | Conversion de `References/pdf/wow_rules.pdf` (81 pages) en `References/wow_rules.md` (2 506 lignes) : TOC avec ancres, 10 sections, 64 sous-sections, règles, exemples et glossaire en Markdown ; validation mot à mot (41 934 mots identiques) |
| `59717df` | 15:30 | Création de `docs/skills-agents-restructuration.md` : synthèse du diagnostic et de la restructuration du guide `skills/AGENTS.md` |

#### 2. Nettoyage du dépôt — racine `wowtcg-godot`

| Hash | Heure | Contenu |
|---|---|---|
| `1df4c13` | 15:34 | Suppression des scènes mortes `phase5_test.tscn` et `phase7_test.tscn` (scripts disparus), commentaire `HOW TO RUN` de `renderer/tests/playtest.gd` corrigé, références retirées de `README.md`, `ROADMAP.md`, `TODO.md` (item T2 soldé) |
| `06a82cd` | 15:39 | Suppression de `data/cards.ods` (binaire 37 Ko) ; `README.md` et `ROADMAP.md` mis à jour (item R9 retiré) |

#### 3. Dépôt imbriqué `skills/` — `@vl4dt/godot-skills`

| Hash | Heure | Contenu |
|---|---|---|
| `f8c87df` | 15:27 | Restructuration : `AGENTS.md` réécrit en guide de travail du dépôt (147 lignes), création de `docs/usage.md` (208 lignes), `CLAUDE.md` réduit à un pointeur `@AGENTS.md`, mise à jour de `README.md` et `CONTEXT.md`. `scripts/validate-skills.sh` : 91/91 checks OK ; `scripts/verify.sh` identique au baseline (35 passés / 23 échecs préexistants). Push vers `vl4dt/godot-skills` refusé (pas de droit d'écriture pour `JMarianoIFSTTAR`) |

#### 4. Synchronisation avec `origin/main` et listes de decks

| Hash | Contenu |
|---|---|
| `59f0a32` | `3594c65` (correction de `main_scene` vers `res://playtest.tscn`, ajout de `testing/TEST_PLAN.md` et `docs/opencode-dev-optimization.md`) rebasé au-dessus des 7 commits distants du jour. Conflit add/add sur `Journal.md` résolu en conservant l'entrée du 2026-12-20 et en réintégrant l'ancienne entrée comme section `## 2026-12-19`. `scratch_tmp/` (10 fichiers), suivi côté distant et présent en non-suivi en local avec un contenu identique (vérifié par `cmp`), retiré du suivi ; item T1 soldé |
| `e463658` | Ajustement de trois listes : Elendril (`-1` Sky-Hunter Swift Boots, `-1` Track Humanoids, `+1` Krol Blade, `+1` Edgemaster's Handguards), Sen'zir Beastwalker (`+2` Burn Away), Telrander / *ideas* (`-2` Neeka, `-2` Vestia Abiectus, `+4` Jeleane Nightbreeze, Warden Ravella porté à 4, objet `metadata` compacté). **Validé** le 2026-12-20 au moyen de `testing/run_tests.sh test_deck_manager` (flatpak Godot 4.7.2) : les trois decks passent charges, autorisation et round-trip (1116 vérifications ≥60 cartes/hero/authorized) — les seuls échecs (8) restent les checks d'art des tokens git-ignorés `assets/cards/tokens/*.jpg` |

#### 5. Revue de code `game_logic/` — `docs/game-logic-code-review.md`

- **17:06** — Revue systématique de la couche de règles (~88 000 lignes) avec la skill `godot-code-review` : 21 fichiers lus en entier + `stack_resolver.gd` (18 801 l.) échantillonné. Aucun bug actif ; N/A pour les catégories nœuds/signaux (`_process`, `get_node`, `.connect`, `queue_free` → 0 hors tests).
- Constats : sérialisation incomplète `GameState.to_dict`/`PlayerState.to_dict` (risque latent priorité 1), mégafonctions du resolver (`_resolve_play_instant` 1 220 l.), IDs `"p1"/"p2"` codés en dur, `AIProfile.make_ai` → `Object`.
- **17:10** — `game_logic/tests/` audité (52 283 lignes) : 773/773 scénarios listés dans `_ready` (vérifié statiquement), ~6 927 assertions, mais 3 harnais sortent par `quit()` sans code d'erreur → parution `docs/tests-code-review.md`.

#### 6. Exécution headless + runner — `testing/run_tests.sh`

- **17:40** — Godot détecté : **flatpak `org.godotengine.Godot` 4.7.2 stable** (`flatpak run … --version` → `4.7.2.stable.flathub`), exécutable headless dans le dépôt.
- Création de `testing/run_tests.sh` : localise Godot (PATH/flatpak), régénère le cache `class_name` (`--import`), lance les 5 suites, agrège exit codes + ceinture grep `FAIL`/`STALL`.
- Pièges d'environnement levés : cache `global_script_class_cache.cfg` vide sur clone frais (`.godot/` git-ignoré → `class_name` non résolus → parse error) ; scène principale `scenes/boards/DuelTable.tscn` absente du dépôt (corrigée depuis dans `59f0a32` → `res://playtest.tscn`).
- Résultats du run complet (headless, 4.7.2) : `test_primitives` 150/0 ✓ · `test_stack` 46/0 ✓ · `test_scenarios` 5948/0 ✓ · `test_deck_manager` 1116/8 (8 échecs = checks d'art `assets/cards/tokens/*`, dossiers git-ignorés) · `sim_ai_vs_ai` **FAIL** : deadlocks réels reproduits (3 sur les premières parties, phases action/ready, IA passant indéfiniment — paires ex. `alliance_mage_litori_frostburn` vs `alliance_hunter_elendril`, `alliance_hunter_elendril` vs `horde_warrior_gorebelly`).
- Constats documentés dans `docs/tests-code-review.md` (§ 5 exécution, § 5.1 cache, § 5.2 deadlocks) ; synthèse des actions passée à 6 entrées.

#### 7. Regroupement des tests Godot dans `testing/`

- **Soir** — Déplacement de tous les tests sous `testing/`, organisés par famille :
  - `game_logic/tests/` → **`testing/headless/`** (5 harnais : `test_primitives`, `test_stack`, `test_scenarios`, `test_deck_manager`, `sim_ai_vs_ai` + `.tscn`/`.uid`), chemins mis à jour dans `testing/run_tests.sh` et dans les `.tscn` (références `uid://` conservées).
  - `renderer/tests/` → **`testing/playtest/`** (`playtest.gd`, `phase3_test.*`, `specific_playtest.gd` + `.uid`).
  - Scènes racine conservées : `playtest.tscn` (scène principale, `run/main_scene` inchangé) et `specific_playtest.tscn` — seuls les chemins de scripts référencés sont réécrits (`res://testing/playtest/…`) ; correction du `extends "res://testing/playtest/playtest.gd"` dans `specific_playtest.gd`.
- Docs vivantes mises à jour (`README.md`, `ROADMAP.md`, `TODO.md`, `CLAUDE.md`, `game_logic/ai/ai_functions.md`, `decks/templates/README.md`, `docs/tests-code-review.md`, `docs/game-logic-code-review.md`, `docs/network-multiplayer-plan.md`) ; historique de `Journal.md` laissé intact.
- Re-validation headless (flatpak 4.7.2) depuis les nouveaux chemins : `test_primitives` 150/0 ✓ · `test_stack` 46/0 ✓ · `test_scenarios` 5948/0 ✓ · `test_deck_manager` 1116/8 (toujours les seuls checks d'art git-ignorés) — identique au baseline.

#### 8. Règle de travail « push validé » — `AGENTS.md`

- Création de `AGENTS.md` à la racine du dépôt : **interdiction de `git push` sans validation explicite préalable** de l'utilisateur (proposer, attendre l'accord, pousser). Décision après discussion : la règle est propre au dépôt, **pas** dans la config ESTAS (proposée puis retirée).
- Commit `b4c85d4` (20:5x) : création du fichier, poussé avec validation explicite (`pousse`).

### État Git
- Dépôt racine `wowtcg-godot` : regroupement des tests dans `testing/headless/` + `testing/playtest/` (renames suivis, `.uid` conservés) ; chemins des docs et du runner mis à jour ; re-validation headless conforme au baseline (seuls restent les 8 checks d'art `assets/cards/tokens/*` git-ignorés). `project.godot` inchangé ce soir (`run/main_scene=res://playtest.tscn`, features 4.7). Ajout de `AGENTS.md` (règle push validé, commit `b4c85d4`, poussé avec validation explicite). Restent non suivis : `.opencode/`, `docs/network-multiplayer-plan.md`, `References/…` (travail d'un autre agent).
- Sous-dépôt `skills/` (`main`) : 1 commit du jour (`f8c87df`), toujours en avance de 1 sur `origin/main`, travail propre ; push impossible faute de permission sur `vl4dt/godot-skills`.

### Points d'attention
1. Obtenir l'accès en écriture sur `vl4dt/godot-skills` (ou un fork) pour pousser `f8c87df`.
2. Traiter `skills/` dans le dépôt parent (T4 : l'ignorer, le retirer ou le déclarer en sous-module).
3. Uniformiser les exit codes des harnais de test (`quit(0/1)`) : `test_primitives.gd:47`, `test_stack.gd:29`, `test_scenarios.gd:806` (audit § 3.1).
4. Investiguer les deadlocks reproduits par `sim_ai_vs_ai` (audit § 5.2 : driver vs resolver) et conditionner les checks d'art de `test_deck_manager` (dépendance `assets/cards/` git-ignorée).
5. ~~Rejouer `test_deck_manager` sur une machine disposant de Godot et incluant `e463658` pour valider la légalité des trois decks modifiés.~~ — fait (cf. § 4, `e463658`) : les trois decks sont valides.

## 2026-12-19

### Configuration / projet
- Correction de la scène principale dans `project.godot` : `run/main_scene` passe de `res://scenes/boards/DuelTable.tscn` (dossier `scenes/boards/` absent du dépôt) à `res://playtest.tscn` (scène existante, déjà utilisée par le deck editor). Vérification headless (`--headless --path ... --quit`) : démarrage sans erreur de chargement de scène.

### Tests
- Ajout de `testing/TEST_PLAN.md` : plan de test du projet (prérequis Godot 4.7.x / Flatpak, commandes headless pour les scènes de test, inventaire des tests, couverture par couche, procédure d'ajout de tests, commande rapide).
- Baseline documentée (exécution headless observée le 2026-12-18 avec Godot 4.7.2 flatpak, `org.godotengine.Godot`) :
  - `game_logic/tests/test_primitives.tscn` : 150 pass, 0 fail.
  - `game_logic/tests/test_stack.tscn` : 46 pass, 0 fail.
  - `game_logic/tests/test_scenarios.tscn` : 5948 pass, 0 fail.
  - `game_logic/tests/test_deck_manager.tscn` : 1116 pass, 8 fail (assets tokens manquants/non importés : `token_mechanical_dragonling`, `token_tooga`, `token_mechanical_yeti`, `token_dwarf_warrior` sous `assets/cards/tokens/`).
  - `game_logic/tests/sim_ai_vs_ai.gd` (`--script`) : 3 deadlocks reproduits (« 201 ticks without progress »).
- Mise à jour de `testing/TEST_PLAN.md` pour refléter la correction de la scène principale.

### Documentation
- Ajout de `docs/opencode-dev-optimization.md` : plan local pour optimiser le développement Godot dans OpenCode (constats repo, pistes priorisées — skills `godot-test`/`godot-card`, script de test, réduction du contexte `CLAUDE.md`, fiabilisation Flatpak, discipline de tests — et décisions à trancher). Mise à jour du document pour marquer la correction de `main_scene` comme faite.

### Outillage / maintenance
- Ajout de la skill locale `.opencode/skills/journal/SKILL.md` (« Journal ») : workflow pour créer/mettre à jour `./Journal.md` avec les principales modifications constatées.
- Nettoyage d'artefacts locaux : suppression d'un script one-shot accidentel à la racine (`CUsers...scratchpadadd_card_names.py`), suppression du dossier `scratch_tmp/` (PNGs/imports temporaires, non référencés par le code), suppression de 5 résidus `*.tmp` dans `.godot/imported/`.

### Journal
- Création de `Journal.md` (ce fichier) pour consigner l'historique des changements.
