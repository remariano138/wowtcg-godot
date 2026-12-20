# Journal

> Journal quotidien des modifications — format changelog ( entrée la plus récente en premier ).

<!-- NOUVELLE ENTRÉE ICI — au-dessus des précédentes -->

## 2026-12-20 — Dimanche 20 décembre 2026

### Synthèse
Journée de documentation et de nettoyage du dépôt : audit initial (README,
ROADMAP, TODO), conversion des règles officielles en Markdown, restructuration
du guide `skills/AGENTS.md` et suppression de fichiers morts. Aucun code de
moteur ou de rendu n'a été modifié. En fin de journée, synchronisation avec
`origin/main` (7 commits distants récupérés, travail local rebasé par-dessus)
et ajustement de trois listes de decks.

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
| `e463658` | Ajustement de trois listes : Elendril (`-1` Sky-Hunter Swift Boots, `-1` Track Humanoids, `+1` Krol Blade, `+1` Edgemaster's Handguards), Sen'zir Beastwalker (`+2` Burn Away), Telrander / *ideas* (`-2` Neeka, `-2` Vestia Abiectus, `+4` Jeleane Nightbreeze, Warden Ravella porté à 4, objet `metadata` compacté). **Non vérifié** : `game_logic/tests/test_deck_manager.tscn` n'a pas pu être exécuté (aucun binaire Godot disponible dans l'environnement courant) |

### État Git
- Dépôt racine `wowtcg-godot` : 7 commits distants récupérés puis 2 commits locaux (`59f0a32`, `e463658`) poussés ; `main` et `origin/main` alignés. Reste non commité : `project.godot` (voir point d'attention 2), ainsi que les suppressions non commitées de `PLAN.md`, `.opencode/skills/journal/SKILL.md`, `docs/opencode-dev-optimization.md` et `testing/TEST_PLAN.md`.
- Sous-dépôt `skills/` (`main`) : inchangé — toujours en avance de 1 (`f8c87df`), push impossible faute de permission sur `vl4dt/godot-skills`.

### Points d'attention
1. Obtenir l'accès en écriture sur `vl4dt/godot-skills` (ou un fork) pour pousser `f8c87df`.
2. `project.godot` porte une modification non commitée qui **repointe `run/main_scene` vers `res://scenes/boards/DuelTable.tscn`**, un chemin inexistant dans le dépôt : la committer annulerait la correction de `59f0a32`. La montée `config/features` en 4.7, elle, est déjà committée dans `59f0a32` — il n'y a plus de montée de version en attente (T3 soldé de fait).
3. Traiter `skills/` dans le dépôt parent (T4 : l'ignorer, le retirer ou le déclarer en sous-module).
4. ~~Corriger la scène principale morte `res://scenes/boards/DuelTable.tscn` (T1)~~ — fait dans `59f0a32`.
5. Rejouer `test_deck_manager` sur une machine disposant de Godot pour valider la légalité des trois decks modifiés dans `e463658`.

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
