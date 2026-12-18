# Plan — Rangement clair et centralisé des spécifications

Date : 2026-12-18
Périmètre : documentation du projet. Aucun changement de comportement du moteur.
Statut : plan validé, non encore appliqué.

## 1. Décisions prises

- **Tout centraliser** sous `docs/`, y compris les documents techniques actuellement co-localisés dans `game_logic/`.
- **Extraire les sections normatives de `CLAUDE.md`** vers des fichiers dédiés ; ne garder à la racine qu'un guide court d'onboarding.
- Décisions dérivées retenues par défaut :
  - aucun fichier-pointeur laissé aux anciens chemins (une seule source de vérité par sujet) ;
  - rien n'est supprimé : les documents périmés vont dans `docs/archive/` avec un avertissement en tête ;
  - le contenu des sections déplacées est **verbatim** ; seuls les titres, en-têtes et liens changent, à l'exception des corrections listées au §5.

## 2. État actuel — problème

Les spécifications sont mélangées à trois natures de fichiers et sans index :

| Nature | Fichiers actuels |
|---|---|
| Normatif | `CLAUDE.md` (843 Ko : invariants, format CSV, workflow, cartes implémentées), `References/Spec/wowtcg_architecture_spec_1.md`, `References/wow_rules.txt`, `References/pdf/` |
| Explicatif | `game_logic/priority_policy.md`, `game_logic/turn_state_flags.md`, `game_logic/actions/primitives.md`, `game_logic/ai/ai_functions.md`, `game_logic/ai/ai_roster.md`, `data/rules_deviations.md`, `data/ui_timing_warnings.md` |
| Périmé / désynchronisé | `game_logic/actions/primitives.md`, `References/SandboxVsDuelTable.txt`, `References/Spec/archive/`, section « Known open issues » tronquée de `CLAUDE.md` |

Conséquence : aucun point d'entrée ne permet de savoir quel document fait foi.

### Inventaire des liens à mettre à jour (préliminaire)

Les anciens chemins sont cités non seulement dans la documentation, mais aussi dans des **commentaires de code** :

- `game_logic/turn_state_flags.md` : cité dans `CLAUDE.md`, `data/rules_deviations.md` et 7 fichiers `.gd` (`primitives.gd`, `game_event.gd`, `stack_resolver.gd`, `card_instance.gd`, `game_state.gd`, `player_state.gd`, `tests/test_scenarios.gd`).
- `data/rules_deviations.md` : cité dans `CLAUDE.md`, `data/ui_timing_warnings.md` et 5 fichiers `.gd` (`primitives.gd`, `stack_resolver.gd`, `game_state.gd`, `tests/test_scenarios.gd`, `turn_manager.gd`).
- `game_logic/ai/ai_functions.md` et `ai_roster.md` : cités dans `CLAUDE.md`, entre eux, dans 3 fichiers `.gd` de `game_logic/ai/` et dans `renderer/tests/playtest.gd`.
- `data/ui_timing_warnings.md` : cité dans `input/input_router.gd` et `renderer/tests/playtest.gd`.
- `CLAUDE.md` : **17 commentaires dans 12 fichiers `.gd`** pointent vers une section précise (ex. `primitives.gd:11`, `base_ai.gd:486`, `deck_manager.gd:332`, `board_renderer.gd:44`). Réduire `CLAUDE.md` à un guide court rend tous ces commentaires caducs.

Ce point est contraignant : l'étape 6 doit mettre à jour ces commentaires (changement de texte uniquement, jamais de logique).

## 3. Structure cible

```
CLAUDE.md                            # < 3 Ko : onboarding + lien vers docs/INDEX.md
docs/
  INDEX.md                           # point d'entrée unique
  architecture/
    overview.md                      # spécification d'architecture
    invariants.md                    # invariants du moteur
    module-map.md                    # tableau des fichiers clés
    priority.md                      # boucle de priorité + politique
    ai.md                            # conventions, helpers et roster IA
    turn-state.md                    # état et journal d'événements par tour
    primitives.md                    # contrat des primitives (corrigé)
  rules/
    source/wow_rules.txt             # rulebook
    source/pdf/                      # wow_rules.pdf, SimpleRules.pdf
    triggers.md                      # déclencheurs début/combat/fin/jeu
    combat.md                        # étape de combat, fenêtres, contrainte/taunt
    card-data.md                     # format CSV, recettes d'effets, tokens, unicité, totems
    card-mechanics.md                # équipement, conditions de victoire
    deviations.md                    # écarts volontaires au rulebook
    ui-timing.md                     # avertissements de timing UI
  ui/
    input-and-layout.md              # surlignage, hotseat, graveyard, mute, spread, layout
  workflow/
    card-implementation.md           # workflow en 6 étapes pour ajouter une carte
    decks.md                         # système de decks + templates
    testing.md                       # nouveau : commandes headless, 4 scènes, baseline
    backlog.md                       # Known open issues, phrase tronquée complétée
  reference/
    implemented-cards.md             # liste des cartes implémentées + héros playtestés
  archive/
    architecture-spec-v1.md          # ancienne spec, marquée obsolète
    sandbox-vs-dueltable.md          # ancien guide, marqué obsolète
```

## 4. Mapping ancien → nouveau

### Depuis `CLAUDE.md` (plages de lignes actuelles, contenu verbatim)

| Plage | Section | Destination |
|---|---|---|
| 1-13 | Project context | `CLAUDE.md` (court) + `docs/INDEX.md` |
| 15-24 | Implementing a card | `docs/workflow/card-implementation.md` |
| 26-54 | Architecture : invariants + key files | `docs/architecture/invariants.md` + `module-map.md` |
| 55-67 | Priority / chain flow | `docs/architecture/priority.md` |
| 68-343 | Déclencheurs (start / combat / end / play) | `docs/rules/triggers.md` |
| 344-374 | Choix immédiats + étape de combat | `docs/rules/combat.md` |
| 375-662 | Format des données + table des recettes | `docs/rules/card-data.md` |
| 663-800 | Totems, tokens, unicité | `docs/rules/card-data.md` |
| 801-811 | Conventions de surlignage | `docs/ui/input-and-layout.md` |
| 812-833 | Conventions IA | `docs/architecture/ai.md` |
| 834-856 | Système de decks | `docs/workflow/decks.md` |
| 857-1145 | Cartes implémentées + héros playtestés | `docs/reference/implemented-cards.md` |
| 1146-1185 | Équipement | `docs/rules/card-mechanics.md` |
| 1186-1304 | Hotseat / Duel Table | `docs/ui/input-and-layout.md` (marquer obsolète : scènes supprimées) |
| 1305-1463 | Graveyard browser, card muting, attachment spread | `docs/ui/input-and-layout.md` |
| 1464-1550 | Compulsion/taunt, combat window | `docs/rules/combat.md` |
| 1551-1574 | Display / layout | `docs/ui/input-and-layout.md` |
| 1575-1607 | Conditions de victoire | `docs/rules/card-mechanics.md` |
| 1608-1612 | Known open issues | `docs/workflow/backlog.md` (compléter la phrase tronquée) |

### Depuis les autres fichiers

| Ancien chemin | Nouveau chemin |
|---|---|
| `References/Spec/wowtcg_architecture_spec_1.md` | `docs/architecture/overview.md` |
| `game_logic/priority_policy.md` | `docs/architecture/priority.md` (fusion) |
| `game_logic/turn_state_flags.md` | `docs/architecture/turn-state.md` |
| `game_logic/actions/primitives.md` | `docs/architecture/primitives.md` (corrigé) |
| `game_logic/ai/ai_functions.md`, `ai_roster.md` | `docs/architecture/ai.md` (fusion) |
| `References/wow_rules.txt`, `References/pdf/*` | `docs/rules/source/` |
| `data/rules_deviations.md` | `docs/rules/deviations.md` |
| `data/ui_timing_warnings.md` | `docs/rules/ui-timing.md` |
| `decks/templates/README.md` | `docs/workflow/decks.md` (fusion) |
| `References/Spec/archive/wowtcg_architecture_spec.md` | `docs/archive/architecture-spec-v1.md` |
| `References/SandboxVsDuelTable.txt` | `docs/archive/sandbox-vs-dueltable.md` |

## 5. Corrections à apporter pendant le déplacement

1. `docs/architecture/primitives.md` : décrire `move_card` comme un nettoyage à **toute sortie de jeu** (et non seulement vers le graveyard) ; préciser que `move_card_silent` ne fait que swapper zones/`zone_id`, sans cleanup, et est **réservée au setup** ; compléter la liste des primitives (`create_token`, `prevent`, `put_damage`, `draw_one`, `mark_decked`, `shuffle_*`, etc.).
2. `docs/workflow/backlog.md` : compléter la phrase tronquée « It still never … » et vérifier les deux autres puces.
3. `docs/archive/*.md` : ajouter un avertissement en tête indiquant que le document est périmé et renvoyant vers le document actif.
4. `docs/ui/input-and-layout.md` : signaler que la section Hotseat/Duel Table décrit des scènes supprimées.
5. `docs/INDEX.md` : indiquer pour chaque document son statut (`normatif`, `explicatif`, `archivé`) et la date de dernière vérification.

## 6. Étapes d'exécution

1. **Inventaire complet des liens** : confirmer la liste préliminaire du §2 et produire la liste exhaustive des références à mettre à jour. Ne rien déplacer avant cette étape.
2. **Créer `docs/INDEX.md`** avec la table de classement et les conventions de nommage.
3. **Découper `CLAUDE.md`** par blocs de lignes selon le §4, sans réécrire le contenu des règles. Contrôle : chaque ligne source se retrouve exactement une fois dans un fichier cible.
4. **Déplacer les fichiers** avec `git mv` (historique conservé), puis fusionner les fichiers prévus pour être combinés.
5. **Appliquer les corrections du §5** et réécrire `CLAUDE.md` en guide court pointant vers `docs/INDEX.md`.
6. **Mettre à jour toutes les références** identifiées à l'étape 1, y compris les commentaires dans les fichiers `.gd` (texte uniquement, aucune logique modifiée).
7. **Vérification finale** : zéro référence aux anciens chemins, zéro spécification hors `docs/` (hors `CLAUDE.md` court), index complet, aucun contenu perdu, aucun comportement modifié.

## 7. Risques et mitigations

| Risque | Mitigation |
|---|---|
| Perte de contenu lors du découpage de 843 Ko (lignes très longues) | Découpage par plages de lignes + contrôle de couverture ligne par ligne |
| Liens cassés après déplacement | Inventaire exhaustif à l'étape 1, vérification finale à l'étape 7, commentaires `.gd` inclus |
| Double source de vérité (ancienne spec d'architecture encore active) | Ancienne spec explicitement marquée obsolète dans `docs/archive/` |
| Désynchronisation future des docs | `docs/INDEX.md` impose un statut et une date de vérification par document ; la phase P6 du roadmap ajoutera un garde-fou doc↔code |

## 8. Critères d'acceptation

- `CLAUDE.md` fait moins de 3 Ko et pointe vers `docs/INDEX.md`.
- `docs/INDEX.md` répertorie tous les documents avec rôle, statut et chemin.
- Aucun fichier de spécification ne subsiste hors de `docs/` (sauf `CLAUDE.md`).
- Aucune référence aux anciens chemins ne subsiste dans le dépôt, y compris dans les commentaires `.gd`.
- Chaque section de l'ancien `CLAUDE.md` est présente exactement une fois dans sa destination.
- Les cinq corrections du §5 sont appliquées.
- Aucune logique de jeu n'est modifiée ; seuls des commentaires peuvent changer dans les fichiers `.gd`.

## 9. Effort estimé

~1 jour de travail, essentiellement mécanique ; la vérification de couverture du contenu et la mise à jour des commentaires sont les étapes les plus délicates.

## 10. Application

Ce fichier documente le plan ; il ne l'applique pas. L'exécution se fera comme un chantier séparé, en suivant les étapes du §6.
