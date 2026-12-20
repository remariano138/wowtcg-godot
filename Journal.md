# Journal

> Journal quotidien des modifications — format changelog ( entrée la plus récente en premier ).

<!-- NOUVELLE ENTRÉE ICI — au-dessus des précédentes -->

## 2026-12-20 (soir) — Réduction du contexte permanent

### Synthèse
`CLAUDE.md` est chargé dans **chaque requête de chaque session** : à 843 Ko
(≈ 210k tokens) il dominait le budget de contexte. Découpé en deux temps
(référence par carte, puis détail par sous-système) : **843 Ko → 13 Ko**, soit
un facteur ≈ 64. Contenu déplacé **verbatim**, couverture vérifiée ligne à
ligne. Aucune logique de jeu modifiée — seuls des commentaires changent dans
les fichiers `.gd`. Solde l'item **R10** du `ROADMAP.md`, en suivant le
`PLAN.md` validé le 2026-12-18 (supprimé depuis, voir point d'attention 2).

### Détail

| Hash | Contenu |
|---|---|
| `5449a74` | **Extraction de la référence par carte.** 87 % de `CLAUDE.md` était de la donnée de consultation, utile seulement quand on touche une carte précise : la table des 272 recettes `effects` → `docs/reference/effects.md` (468 Ko), les 279 entrées de cartes implémentées → `docs/reference/implemented-cards.md` (263 Ko). Les deux sont indexés par clé en début de ligne (clé de recette, nom ou id de carte) et se lisent **par recherche, jamais en entier** — contrat écrit dans `CLAUDE.md` § « Card data format » et rappelé aux étapes 1, 3 et 5 du workflow carte. `CLAUDE.md` : 843 → 117 Ko |
| `3abe570` | **Découpage par sous-système.** 11 fichiers créés : `docs/architecture/` (`priority.md`, `triggers.md`), `docs/rules/` (`combat.md`, `card-data.md`, `card-uniqueness.md`, `equipment.md`, `win-conditions.md`), `docs/ui/` (`input-and-layout.md`, `hotseat.md`), `docs/workflow/` (`decks.md`, `backlog.md`), plus `docs/INDEX.md` comme point d'entrée. `CLAUDE.md` : 117 → **13 Ko** |
| `19dc7e1` | Correction d'un lien mort introduit dans `3abe570` : `docs/INDEX.md` pointait vers `testing/TEST_PLAN.md`, supprimé dans `e463658` |

### Ce qui reste dans `CLAUDE.md` (13 Ko) et pourquoi
Contexte projet, index des références à la demande, workflow carte en 6 étapes,
invariants du moteur, carte des modules, colonnes CSV + contrat de consultation,
conventions IA.

**Déviation assumée du `PLAN.md`**, qui visait « `CLAUDE.md` < 3 Ko », donc un
pur fichier-pointeur : les invariants et la carte des modules sont restés. Ce
sont les règles qu'un agent doit connaître *sans qu'on lui dise d'aller les
chercher* (« les fonctions de règles ne touchent jamais le bus », « les stats
dérivées ne sont jamais mises en cache ») ; dans un fichier-pointeur elles se
font violer parce que personne ne les a lues. Ce qui est parti, c'est ce qu'on
consulte une fois qu'on sait en avoir besoin.

### Renvois mis à jour
- **Commentaires `.gd` : 12 repointés** sur les 17 recensés (5 dans `5449a74`,
  8 dans `3abe570` — un fichier compte deux fois). Les 4 restants
  (`primitives.gd:11`, `base_ai.gd:6957`, `base_ai.gd:7202`, `event_bus.gd:5`)
  visent des sections restées dans `CLAUDE.md`.
- Les 13 renvois « see the *X* section » enfermés dans le contenu déplacé sont
  résolus par une table **section → fichier** dans `docs/INDEX.md`, plutôt
  qu'en réécrivant du texte sous contrat verbatim. Chaque fichier de `docs/`
  porte en en-tête la ligne qui y renvoie.
- Également à jour : `data/rules_deviations.md`, `data/ui_timing_warnings.md`,
  `README.md` (ligne `CLAUDE.md` + nouvelle ligne `docs/`), `ROADMAP.md`
  (R10 soldé, R13 repointé).

### Vérifications
- **Couverture** : chaque ligne non vide de l'ancien `CLAUDE.md` apparaît
  exactement une fois dans le nouvel ensemble (comparaison automatisée des deux
  côtés ; les seules « manquantes » sont des lignes d'un index intermédiaire
  réécrit volontairement).
- **Clés de recette** : aucune perdue (`comm` entre l'ancienne et la nouvelle
  liste de clés → vide).
- **Non vérifié** : les 4 suites `game_logic/tests/*.tscn` n'ont pas été
  rejouées, aucun binaire Godot n'étant disponible dans l'environnement courant
  (session Windows, `D:\wowtcg-godot`). Les 8 fichiers `.gd` touchés ne le sont
  que dans des commentaires (2 à 9 lignes de diff chacun, aucune instruction).

### Lot d'hygiène et remise à plat du `TODO.md`

`72dba79` — six items triviaux soldés, deux avec un écart assumé par rapport à
la formulation d'origine :

| Item | Contenu |
|---|---|
| T6 | `.gitignore` : `Tools/atlas_cache/` (la casse minuscule laissait le cache d'atlas **non ignoré** sur un système sensible à la casse) |
| T7 | `.gitignore` : ajout de `scratch_tmp/` — non suivi depuis `59f0a32` mais pas ignoré, donc il revenait au premier `git add -A` |
| T8 | `Tools/*.py` : trois docstrings disaient `tools/` |
| T10 | `docs/workflow/backlog.md` : puce `logic/BasicAI_behavior.txt` retirée |
| T13 | `.editorconfig` : `end_of_line`, `insert_final_newline`, tabulation pour `*.gd` et `*.{json,tscn,tres,godot,cfg}`, espaces pour `*.py`. **`trim_trailing_whitespace` volontairement faux en Markdown** : deux espaces en fin de ligne y sont un retour à la ligne significatif, utilisé dans `CLAUDE.md` et `References/wow_rules.md` — l'appliquer globalement, comme le demandait le TODO, aurait cassé la mise en forme |
| T14 | `.gitattributes` : `binary` sur `.png` / `.jpg` / `.wav` / `.ogg` / `.pdf` / `.ods` — 147 fichiers suivis, vérifié, aucun fichier texte touché. **Les `.json` de `decks/` restent du TEXTE**, contrairement à la formulation d'origine (« `.json` de données ») : ils sont écrits et relus à la main, et leur diff ligne à ligne est le seul moyen de relire un changement de liste de deck |

**`TODO.md` réécrit** avec des statuts contrôlés dans l'arbre de travail et non
d'après ses propres cases : **9 faits, 1 partiel, 5 ouverts**. Corrections
relevées au passage : T1 et T3 étaient cochés « à faire » alors qu'ils sont
réglés depuis `59f0a32` ; T11 porte sur **11** entrées et non 13 (lignes
385-395 de `test_scenarios.gd`) ; **T2 et T15-T19 n'existent pas** (T2 disparu
sans trace de sa résolution, T15-T19 jamais attribués) ; deux items portaient le
numéro de liste `3.` en P3. Ajout de **T22** : annuler la modification non
committée de `project.godot`.

### Colonnes CSV, `project.godot` et inventaire des scènes

| Hash | Contenu |
|---|---|
| — | **T22 soldé** : la modification non committée de `project.godot` est annulée (`git checkout --`). `run/main_scene` = `res://playtest.tscn`, arbre propre |
| `ba22142` | **Noms de colonnes corrigés dans `CLAUDE.md`** + suppression de `phase3_test` |

**La liste de colonnes de `CLAUDE.md` était fausse depuis l'origine** : elle
donnait les noms de propriétés `CardDef` (`set_id`, `card_num`, `card_type`,
`faction`, `class_restriction`, `subtype_detail`, `printed_atk`,
`printed_health`) au lieu de l'en-tête réel du fichier (`expansion`,
`collector_number`, `type`, `alignment`, `class`, `tags`, `atk`, `health`). Les
20 positions correspondaient, donc rien n'était cassé — mais un `grep` sur un
nom de colonne documenté ne trouvait rien dans le CSV, et la table des recettes
parle partout de « la colonne `tags` », introuvable dans la liste. **Ce sont les
noms d'en-tête qui portent la charge** : `CardDatabase.load_csv` indexe par nom
(`row.get("expansion")`), jamais par position, donc un renommage casse le
chargement **silencieusement** (le `get` renvoie `""`). `CLAUDE.md` donne
désormais l'en-tête réel, la table de correspondance des huit colonnes
renommées au chargement, et le fait qu'`engine_status` est un **filtre** et non
un champ. *(Erreur recopiée telle quelle lors du découpage de la veille : les
noms n'avaient pas été vérifiés contre le fichier.)*

**Inventaire des 8 scènes** : aucune n'est morte (chacune a son script, aucun
manquant). Deux suspectes à l'âge, une seule supprimée.

- **`renderer/tests/phase3_test.tscn` / `.gd` — supprimée.** Démo d'architecture
  de juillet (1 seul commit, jamais retouchée pendant que `board_renderer.gd`
  bougeait 53 fois) : une carte bleue et 4 boutons, pour prouver que le renderer
  est piloté par événements. Démontré depuis par `playtest.gd`. Ses deux
  références dans `testing/TEST_PLAN.md` retirées avec elle. À noter : ses
  appels `GameLogic.*` correspondaient **encore** aux signatures actuelles — ce
  n'est donc pas du code cassé qui est parti, mais du code redondant.
- **`specific_playtest.tscn` — conservée.** Ce n'est pas un test périmé mais un
  **outil de debug ponctuel** : il reconstruit une situation précise à la
  demande (ici une fenêtre d'attaque où le seul coup légal est le pouvoir
  d'Elder Moorf). `TEST_PLAN.md` le décrit désormais comme tel plutôt que comme
  un « playtest ciblé ».

### Le point `project.godot`, précisé
La montée en 4.7 **est committée** (`59f0a32`) — il n'y a plus de version en
attente. La seule modification pendante est une régression d'une ligne qui
repointe `run/main_scene` de `res://playtest.tscn` vers
`res://scenes/boards/DuelTable.tscn`, chemin inexistant : l'annulation exacte de
T1. Rien à y conserver ; non annulée faute d'accord explicite (modification non
écrite par la session).

### Suites — restauration et abandon

- **`testing/TEST_PLAN.md` restauré** depuis `59f0a32` : fichier récent
  (2026-12-19) et toujours valide. Une puce périmée corrigée (§7 « Scène
  principale manquante » : corrigé depuis par `59f0a32`, avec le rappel de ne
  pas committer la modification en attente de `project.godot`). Référencé de
  nouveau dans `docs/INDEX.md`.
- **`PLAN.md` abandonné** : c'était le plan de réorganisation documentaire du
  2026-12-18, soit précisément le chantier exécuté ci-dessus — périmé par son
  application (son §4 mappait des plages de lignes d'un `CLAUDE.md` de 843 Ko
  qui n'existe plus). Trois de ses cinq corrections du §5 sont faites ou sans
  objet (phrase prétendument tronquée : elle ne l'était pas ; note de nommage
  Hotseat/DuelTable : dans `docs/ui/hotseat.md` ; statut et date par document :
  dans `docs/INDEX.md`). Les **deux restantes sont reportées dans `TODO.md`**
  en T20 (`primitives.md` périmé sur `move_card` / `move_card_silent` / liste
  des primitives) et T21 (avertissement en tête des documents archivés).
- `TODO.md` : T10 repointé vers `docs/workflow/backlog.md`, T12 marqué fait
  pour l'essentiel par `testing/TEST_PLAN.md` et réorienté (ne plus viser
  `CLAUDE.md`).

### État Git
`main` en avance de 3 commits sur `origin/main` (`5449a74`, `3abe570`,
`19dc7e1`), non poussés. Reste non commité : `project.godot` (voir le point
d'attention 2 de l'entrée précédente).

### Points d'attention
1. Rejouer les 4 suites headless sur une machine disposant de Godot pour
   confirmer que les modifications de commentaires n'ont rien cassé (avec le
   reliquat de `e463658` : `test_deck_manager` sur les trois decks modifiés).
2. **`e463658` (« decks: adjust … lists ») a supprimé quatre fichiers sans
   rapport avec son message** : `PLAN.md`, `testing/TEST_PLAN.md`,
   `docs/opencode-dev-optimization.md` et `.opencode/skills/journal/SKILL.md`.
   Chronologie établie : `59f0a32` les ajoute à 16:57 (fin du rebase),
   `e463658` les supprime à 17:08, et l'entrée de Journal `4e55bdf` (17:09) les
   décrit une minute plus tard comme des « suppressions non commitées » — ce
   qui était déjà faux. **Intention non établie** : git n'enregistre pas
   l'opération qui a retiré ces fichiers de l'arbre de travail, et la
   suppression a pu être délibérée (`docs/opencode-dev-optimization.md` se
   présentait comme une proposition non implémentée, `PLAN.md` comme un plan
   non appliqué). Ce qui est sûr, c'est qu'elle est **invisible dans
   l'historique**, le message du commit n'en disant rien. À restaurer si voulu :
   `git checkout 59f0a32 -- testing/TEST_PLAN.md` (la baseline de test y est
   documentée et `docs/INDEX.md` la référençait).
3. `TODO.md` : T10 et T12 visent encore `CLAUDE.md`. T12 (« documenter la
   procédure de test ») serait à réorienter vers un `testing/TEST_PLAN.md`
   restauré plutôt que vers le guide court.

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
