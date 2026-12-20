# TODO — actions et corrections prioritaires

Statuts : ⬜ ouvert · 🟡 partiel · ✅ fait · ❌ abandonné
Dernière vérification contre le dépôt : **2026-12-20** (chaque statut ci-dessous
a été contrôlé dans l'arbre de travail, pas seulement d'après la case cochée).

Numérotation : **T2 et T15 à T19 n'existent pas** — T2 a disparu avant la
première vérification datée, sans trace de sa résolution ; T15-T19 n'ont jamais
été attribués. Les numéros ne sont pas réutilisés.

## P1 — Bloquant (le projet ne démarre pas)

1. **T22** — ⬜ **Annuler la modification non committée de `project.godot`**, qui
   repointe `run/main_scene` de `res://playtest.tscn` vers
   `res://scenes/boards/DuelTable.tscn`, chemin inexistant : c'est l'annulation
   exacte de T1. La committer casserait de nouveau le lancement par défaut.
   Elle traîne depuis deux entrées de Journal. *(effort : 1 min)*
2. **T4** — ⬜ Traiter `skills/` : dépôt Git imbriqué (1,8 Mo, avec ses propres
   `.tscn` aux références cassées) ni suivi ni ignoré, qui pollue l'import Godot
   et `git status`. Le supprimer, l'ignorer, ou le déclarer en sous-module.
   *Absent de l'arbre Windows, présent côté Linux.* *(effort : 10 min)*
3. **T1** — ✅ **Fait** (`59f0a32`, 2026-12-19) : `run/main_scene` pointe sur
   `res://playtest.tscn`, vérifié en headless. ⚠️ Voir T22.
4. **T3** — ✅ **Fait** (`59f0a32`) : `config/features` = 4.7 committé.

## P2 — Hygiène du dépôt

1. **T9** — ⬜ Corriger `references/SandboxVsDuelTable.txt`, qui documente
   `scenes/boards/SandboxTable.tscn` et `DuelTable.tscn`, deux fichiers
   inexistants : soit les scènes reviennent, soit la note est mise à jour.
   Recoupe T21. *(effort : 10 min)*
2. **T11** — ⬜ Réindenter les **11** entrées du tableau `tests` de
   `testing/headless/test_scenarios.gd` (lignes 385-395, de
   `_test_escape_artist_interrupts_ability` à `_test_ai_blink_evasion`) qui
   utilisent une tabulation au lieu de deux. Elles sont bien enregistrées, mais
   le mélange d'indentation rend le bloc illisible et fragile au copier-coller.
   *(Le TODO annonçait 13 entrées ; il y en a 11.)* *(effort : 5 min)*
3. **T5** — ✅ **Fait** (2026-12-19) : fichier vestige à nom BOM supprimé.
4. **T6** — ✅ **Fait** (2026-12-20) : `.gitignore` corrigé en
   `tools/atlas_cache/`, commentaire `tools/slice_cards.py`.
5. **T7** — ✅ **Fait** : `scratch_tmp/` retiré du suivi (`59f0a32`) **et**
   ajouté à `.gitignore` (2026-12-20) — sans quoi il revenait au premier
   `git add -A`.
6. **T8** — ✅ **Fait** (2026-12-20) : les 3 docstrings de `tools/*.py` disent
   `tools/`.
7. **T10** — ✅ **Fait** (2026-12-20) : la puce `logic/BasicAI_behavior.txt`
   « legacy » est retirée de `docs/workflow/backlog.md` (elle avait quitté
   `CLAUDE.md` au découpage `3abe570`).

## P3 — Qualité et outillage

1. **T20** — ⬜ Corriger `game_logic/actions/primitives.md`, périmé sur trois
   points (repris du §5 de `PLAN.md`, abandonné le 2026-12-20) : décrire
   `move_card` comme un nettoyage à **toute sortie de jeu** et non seulement à
   l'entrée au graveyard — c'est l'invariant 400.6a énoncé par `CLAUDE.md`, donc
   **deux documents se contredisent sur le contrat d'une primitive centrale** ;
   préciser que `move_card_silent` ne fait que swapper zones/`zone_id`, sans
   cleanup, et est réservée au setup ; compléter la liste des primitives
   (`create_token`, `prevent`, `put_damage`, `draw_one`, `mark_decked`,
   `shuffle_*`…). *(effort : 30 min)*
2. **T21** — ⬜ Ajouter un avertissement en tête des documents archivés
   (`references/spec/wowtcg_architecture_spec_1.md`,
   `references/SandboxVsDuelTable.txt`) renvoyant vers le document actif : ils
   sont marqués « archivé » dans `docs/INDEX.md`, mais rien ne le dit dans le
   fichier lui-même. Recoupe T9. *(effort : 10 min)*
3. **T12** — 🟡 **Partiel** : la procédure de test est documentée par
   `testing/TEST_PLAN.md` (2026-12-19, restauré le 2026-12-20) — prérequis
   Godot/Flatpak, commandes headless, inventaire des 4 suites, baseline,
   procédure d'ajout de tests. **Reste** à y écrire que `assets/cards/` doit
   être régénéré par `tools/slice_cards.py` avant tout test visuel.
   *(effort : 5 min)*
4. **T13** — ✅ **Fait** (2026-12-20) : `.editorconfig` porte `end_of_line`,
   `insert_final_newline`, et l'indentation par tabulation pour `*.gd` /
   `*.{json,tscn,tres,godot,cfg}`, espaces pour `*.py`.
   **`trim_trailing_whitespace` est délibérément faux en Markdown** : deux
   espaces en fin de ligne y sont un retour à la ligne significatif, utilisé
   dans `CLAUDE.md` et `references/wow_rules.md`.
5. **T14** — ✅ **Fait** (2026-12-20) : `.gitattributes` marque `binary` les
   `.png` / `.jpg` / `.wav` / `.ogg` / `.pdf` / `.ods` — 147 fichiers suivis,
   vérifié. **Les `.json` de `decks/` restent du TEXTE**, contrairement à ce que
   demandait la formulation d'origine : ils sont écrits et relus à la main, et
   leur diff ligne à ligne est le seul moyen de relire un changement de liste.

## Soldé hors TODO

- **R10 du `ROADMAP.md`** — ✅ **Fait** (2026-12-20) : `CLAUDE.md` 843 Ko → 13 Ko,
  référence par carte dans `docs/reference/`, détail par sous-système dans
  `docs/`, index `docs/INDEX.md`.
- **`PLAN.md`** — ❌ **Abandonné** (2026-12-20) : plan de réorganisation
  documentaire du 2026-12-18, périmé par son application. Reliquat reporté en
  T20 et T21.
