# Journal

> Journal quotidien des modifications — format changelog ( entrée la plus récente en premier ).

<!-- NOUVELLE ENTRÉE ICI — au-dessus des précédentes -->

## 2026-12-20 — Dimanche 20 décembre 2026

### Synthèse
Journée de documentation et de nettoyage du dépôt : audit initial (README,
ROADMAP, TODO), conversion des règles officielles en Markdown, restructuration
du guide `skills/AGENTS.md` et suppression de fichiers morts. Aucun code de
moteur ou de rendu n'a été modifié.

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

### État Git
- Dépôt racine `wowtcg-godot` : 5 commits du jour, poussés sur `origin/main` (`remariano138/wowtcg-godot`, commit `06a82cd`) ; restent non commités `project.godot` (montée de version 4.6 → 4.7) et `skills/` (dépôt imbriqué non suivi).
- Sous-dépôt `skills/` (`main`) : 1 commit du jour (`f8c87df`), en avance de 1 sur `origin/main`, travail propre ; push impossible faute de permission sur `vl4dt/godot-skills`.

### Points d'attention
1. Obtenir l'accès en écriture sur `vl4dt/godot-skills` (ou un fork) pour pousser `f8c87df`.
2. Trancher la version de Godot pour `project.godot` (T3 : committer la montée 4.7 ou revenir à 4.6).
3. Traiter `skills/` dans le dépôt parent (T4 : l'ignorer, le retirer ou le déclarer en sous-module).
4. Corriger la scène principale morte `res://scenes/boards/DuelTable.tscn` (T1).
