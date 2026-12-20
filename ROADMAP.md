# ROADMAP — perspectives d'amélioration et de développement

## 1. Industrialiser la vérification

1. **R1 — Runner de tests headless.** Un point d'entrée unique
   (`godot --headless --script res://tools/run_tests.gd`) exécutant les quatre
   suites et renvoyant un code de sortie non nul en cas d'échec : sans cela,
   aucune régression ne peut être détectée automatiquement.
2. **R2 — Intégration continue.** Workflow (GitHub Actions ou GitLab CI) qui
   lance R1 sur chaque push, avec cache de l'import Godot : la suite existe déjà
   (893 tests) mais ne tourne jamais sans un humain devant l'éditeur.
3. **R3 — Migration vers gdUnit4 ou GUT.** Remplacer le harnais maison
   (`_pass`/`_fail`, impressions console) par un framework fournissant
   découverte, filtrage, rapports JUnit et mesures de couverture.
4. **R4 — Découpage de `game_logic/tests/test_scenarios.gd`.** 48 155 lignes /
   2,3 Mo dans un seul fichier : à répartir par domaine (combat, mots-clés,
   équipement, IA, deck), un fichier par famille de cartes.

## 2. Réduire la dette de structure

1. **R5 — Extraire les scènes de la racine.** Les `.tscn` (`playtest`,
   `deck_editor`, `specific_playtest`, `phase5_test`, `phase7_test`) sont
   éparpillés à la racine alors que `project.godot` attend `scenes/` ; une
   arborescence `scenes/boards/`, `scenes/tests/`, `scenes/ui/` rendrait la
   convention visible et supprimerait la référence morte.
2. **R6 — Éclater `renderer/tests/playtest.gd`.** 10 589 lignes pour une seule
   scène : séparer table de jeu, HUD, dialogues et log rendrait le fichier
   navigable et testable par morceaux.
3. **R7 — Éclater `game_logic/stack_resolver.gd`.** 18 801 lignes / 513
   fonctions : extraire par famille (annonce, ciblage, résolution, combat,
   effets continus) derrière une façade conservant l'API publique.
4. **R8 — Sortir les données de référence du dépôt.** `Tools/PNJfromTTSmod/2236124562.json`
   (12 Mo) et `References/pdf/*.pdf` (7,2 Mo) alourdissent chaque clone ; un
   stockage externe ou Git LFS suffirait.
5. **R9 — Un seul format de saisie des cartes.** `data/cards.ods` (binaire) et
   `data/cards.csv` sont tous deux versionnés sans outil de synchronisation :
   choisir le CSV comme source de vérité et documenter la conversion.

## 3. Consolider la documentation

1. **R10 — Éclater `CLAUDE.md`.** 1 612 lignes / 824 Ko mêlent conventions,
   format CSV, catalogue des 434 cartes implémentées et pièges de règles ;
   découper en `docs/architecture.md`, `docs/card-format.md`,
   `docs/implemented-cards.md`, `docs/rules-pitfalls.md` avec un index court.
2. **R11 — Générer le catalogue des cartes implémentées.**
   `Tools/implemented_synthesis.py` produit déjà la synthèse : la brancher pour
   que la liste documentaire ne soit plus maintenue à la main.
3. **R12 — Réconcilier spec et code.** `References/Spec/wowtcg_architecture_spec_1.md`
   n'est citée que 5 fois dans le code ; relier chaque module à sa section
   (ou acter que le document est historique et l'archiver explicitement).
4. **R13 — Nettoyer les références mortes.** `References/SandboxVsDuelTable.txt`
   décrit `scenes/boards/SandboxTable.tscn` et `DuelTable.tscn`, tous deux
   disparus, et `CLAUDE.md` renvoie encore à `logic/BasicAI_behavior.txt`.

## 4. Compléter la couverture fonctionnelle

1. **R14 — Remplir les 450 lignes de `data/cards.csv` sans type ni coût.**
   Elles occupent la moitié du fichier sans être jouables ni testables ;
   l'import (`Tools/import_cards.py`, `raw_import.csv`) doit pouvoir les
   compléter depuis les données déjà présentes dans `Tools/`.
2. **R15 — Statuer sur les 39 cartes `data_status=unchecked`.** Soit elles
   passent `verified` après relecture de l'image, soit elles sortent du jeu de
   données, pour que l'indicateur redevienne fiable.
3. **R16 — Poursuivre l'IA de fenêtre de combat.** Les instants de combat sont
   joués (`BaseAI.combat_instant_action`) mais les pouvoirs activés d'alliés en
   défense ne le sont pas encore : c'est le principal écart de comportement
   restant entre l'IA et un joueur humain.

## 5. Préparer la distribution

1. **R17 — Ajouter `export_presets.cfg`.** Aucun preset d'export n'existe :
   aucune build distribuable ne peut être produite.
2. **R18 — Clarifier la licence.** Pas de `LICENSE` à la racine alors que le
   dépôt embarque des visuels et des sons de cartes issus du TCG et des
   fichiers de mods Steam : il faut documenter la provenance et les conditions
   de redistribution avant toute publication.
3. **R19 — Empaqueter l'art de façon reproductible.** `assets/cards/` (3,5 Go)
   n'existe qu'après `Tools/slice_cards.py` ; documenter la chaîne complète
   (téléchargement des atlas → découpe → vérification du nombre de fichiers).
