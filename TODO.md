# TODO — actions et corrections prioritaires

## P1 — Bloquant (le projet ne démarre pas)

1. **T1** — [ ] Réparer la scène principale : `project.godot` déclare
   `res://scenes/boards/DuelTable.tscn`, supprimé au commit `41d2246`
   (2026-07-02). Soit restaurer la scène sous `scenes/boards/`, soit repointer
   `run/main_scene` sur `res://playtest.tscn`. Sans cela, « Play » échoue.
   *(effort : 15 min)*
2. **T3** — [ ] Trancher la version de Godot : `project.godot` a été modifié
   localement (`config/features` 4.6 → 4.7) sans commit, alors qu'aucun Godot
   n'est installé sur le poste d'audit. Committer la montée de version ou la
   annuler, puis vérifier que la CI/collaborateurs utilisent la même.
   *(effort : 10 min)*
3. **T4** — [ ] Traiter `skills/` : c'est un dépôt Git imbriqué (1,8 Mo, avec
   ses propres `.tscn` aux références cassées) ni suivi ni ignoré, qui pollue
   l'import Godot et `git status`. Le supprimer, l'ajouter au `.gitignore`, ou
   le déclarer en sous-module. *(effort : 10 min)*

## P2 — Hygiène du dépôt

1. **T5** — [ ] Supprimer le fichier vestige à la racine dont le nom commence
   par un BOM et encode un chemin Windows
   (`CUsersremim…scratchpadadd_card_names.py`) : artefact d'une session
   précédente, sans rapport avec le projet. *(effort : 2 min)*
2. **T6** — [ ] Corriger la casse dans `.gitignore` : `tools/atlas_cache/` et le
   commentaire `tools/slice_cards.py` visent le répertoire `Tools/` ; sur un
   système de fichiers sensible à la casse, le cache d'atlas n'est donc pas
   ignoré. *(effort : 2 min)*
3. **T7** — [ ] Retirer `scratch_tmp/` du suivi Git (10 PNG de captures
   d'écran, 2,9 Mo) et l'ajouter au `.gitignore` : ce sont des images de
   travail, régénérables. *(effort : 5 min)*
4. **T8** — [ ] Mettre à jour les chemins en minuscules dans les docstrings de
   `Tools/*.py` (`python tools/implemented_synthesis.py`, `tools/cards_master.csv`,
   `tools/raw_import.csv`) : le répertoire s'appelle `Tools/`.
   *(effort : 5 min)*
5. **T9** — [ ] Corriger `References/SandboxVsDuelTable.txt`, qui documente
   `scenes/boards/SandboxTable.tscn` et `DuelTable.tscn`, deux fichiers
   inexistants : soit les scènes reviennent, soit la note est mise à jour.
   *(effort : 10 min)*
6. **T10** — [ ] Retirer de `docs/workflow/backlog.md` la mention de
   `logic/BasicAI_behavior.txt` « legacy » : ce fichier a été supprimé avec
   `_archive/` au commit `2ae3e60`. (La puce a quitté `CLAUDE.md` lors du
   découpage du 2026-12-20, `3abe570`.) *(effort : 2 min)*
7. **T11** — [ ] Réindenter les 13 entrées du tableau `tests` de
   `testing/headless/test_scenarios.gd` (lignes ~390-395) qui utilisent une
   tabulation au lieu de deux : elles sont bien enregistrées, mais le mélange
   d'indentation rend le bloc illisible et fragile au copier-coller.
   *(effort : 5 min)*

## P3 — Qualité et outillage

1. **T12** — [~] Documenter la procédure de test actuelle. **Fait pour
   l'essentiel** par `testing/TEST_PLAN.md` (2026-12-19, restauré le
   2026-12-20) : prérequis Godot/Flatpak, commandes headless, inventaire des
   4 suites, baseline observée, procédure d'ajout de tests. Reste à y ajouter
   que `assets/cards/` doit être régénéré par `Tools/slice_cards.py` avant tout
   test visuel. Ne plus viser `CLAUDE.md`, devenu un guide court.
   *(effort : 5 min)*
2. **T20** — [ ] Corriger `game_logic/actions/primitives.md`, périmé sur trois
   points (repris du §5 de `PLAN.md`, plan abandonné le 2026-12-20) : décrire
   `move_card` comme un nettoyage à **toute sortie de jeu** et non seulement à
   l'entrée au graveyard (c'est l'invariant 400.6a énoncé par `CLAUDE.md`) ;
   préciser que `move_card_silent` ne fait que swapper zones/`zone_id`, sans
   cleanup, et est **réservée au setup** ; compléter la liste des primitives
   (`create_token`, `prevent`, `put_damage`, `draw_one`, `mark_decked`,
   `shuffle_*`…). *(effort : 30 min)*
3. **T21** — [ ] Ajouter un avertissement en tête des documents archivés
   (`References/Spec/wowtcg_architecture_spec_1.md`,
   `References/SandboxVsDuelTable.txt`) renvoyant vers le document actif — ils
   sont déjà marqués « archivé » dans `docs/INDEX.md`, mais rien ne le dit dans
   le fichier lui-même. Recoupe T9. *(effort : 10 min)*
4. **T13** — [ ] Compléter `.editorconfig` (aujourd'hui limité à `charset`) avec
   `indent_style = tab` et `indent_size = 1` pour `*.gd`, et
   `trim_trailing_whitespace = true` : ces règles ne sont pas portées par le
   dépôt. *(effort : 5 min)*
3. **T14** — [ ] Ajouter un `.gitattributes` couvrant les binaires (`.png`,
   `.wav`, `.pdf`, `.ods`, `.json` de données) en `-text` : la règle actuelle
   `* text=auto eol=lf` laisse Git deviner le type des gros assets.
   *(effort : 10 min)*
