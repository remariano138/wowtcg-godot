# Index de la documentation

Point d'entrée unique. `CLAUDE.md` (13 Ko) ne contient que les **invariants et
les workflows** — ce qu'il faut savoir sans qu'on vous le dise. Tout le reste est
ici et se lit **à la demande**, par sujet ou par recherche de clé.

Dernière vérification : 2026-12-21.

## Documents

| Fichier | Rôle | Statut | Se lit |
|---|---|---|---|
| `CLAUDE.md` | invariants, carte des modules, workflow carte, colonnes CSV, conventions IA | normatif | en entier |
| `docs/reference/effects.md` | les 272 recettes de la colonne `effects` | normatif | **par recherche de clé** |
| `docs/reference/implemented-cards.md` | les 279 cartes implémentées | normatif | **par recherche de nom ou d'id** |
| `references/wow_rules.txt` | rulebook complet | normatif (source) | par numéro de règle |
| `references/pdf/` | rulebook PDF, SimpleRules | normatif (source) | — |
| `data/rules_deviations.md` | écarts volontaires au rulebook | normatif | par nom de carte |
| `data/ui_timing_warnings.md` | avertissements de timing UI | explicatif | en entier |
| `docs/architecture/priority.md` | boucle de priorité, chaîne, choix à résolution immédiate | normatif | en entier |
| `docs/architecture/triggers.md` | les quatre familles de file de déclencheurs | normatif | par famille |
| `game_logic/priority_policy.md` | **pourquoi** la boucle ne s'auto-passe pas | explicatif | avant toute simplification de la boucle |
| `game_logic/turn_state_flags.md` | journal d'événements de tour, gates once-per-turn, grants expirants | normatif | par type d'entrée |
| `game_logic/actions/primitives.md` | contrat des primitives | explicatif (partiellement périmé) | en entier |
| `game_logic/ai/ai_functions.md` | helpers IA | explicatif | par nom de fonction |
| `game_logic/ai/ai_roster.md` | profils IA | explicatif | en entier |
| `docs/rules/combat.md` | étape de combat, fenêtres, contrainte/taunt | normatif | en entier |
| `docs/rules/card-data.md` | totems, tokens | normatif | en entier |
| `docs/rules/card-uniqueness.md` | équipement, pets, Unique, formes, wielding | normatif | en entier |
| `docs/rules/equipment.md` | équipement, prévention de dégâts, frappe d'arme | normatif | en entier |
| `docs/rules/win-conditions.md` | conditions de victoire | normatif | en entier |
| `docs/rules/rule-to-code-coverage.md` | audit règle par règle : 441 statuts (OUI/PARTIEL/NON) + preuve de code | normatif | par numéro de règle |
| `docs/rules/code-to-rule-index.md` | **généré** — index des numéros cités dans `game_logic/` (code → règle) | généré (`tools/check_rule_refs.py index`) | par fichier ou par recherche |
| `docs/workflow/decks.md` | système de decks, éditeur, side deck, variations | normatif | en entier |
| `docs/workflow/backlog.md` | chantiers ouverts | informatif | en entier |
| `docs/ui/input-and-layout.md` | surlignage, graveyard, mute, attachment spread, layout | normatif | par sous-section |
| `docs/ui/hotseat.md` | deux humains sur un écran | normatif | en entier |
| `docs/workflow/i18n-audit.md` | état des lieux i18n : inventaire des chaînes UI, plan de localisation en 4 étapes | informatif (chantier) | en entier |
| `testing/TEST_PLAN.md` | plan de test : prérequis Godot, commandes headless, inventaire des 4 suites, baseline, procédure d'ajout de tests | normatif | en entier |
| `testing/headless/*.tscn` | les 4 suites headless (`test_primitives`, `test_stack`, `test_scenarios`, `test_deck_manager`) + `sim_ai_vs_ai.gd` | — | — |
| `references/spec/wowtcg_architecture_spec_1.md` | ancienne spécification d'architecture | **archivé** — `CLAUDE.md` fait foi | — |
| `references/SandboxVsDuelTable.txt` | ancien guide de scènes | **archivé** — scènes disparues | — |

## Où vit chaque section de l'ancien `CLAUDE.md`

Un renvoi du type « see the *X* section » dans un document ou un commentaire de
code se résout ici.

| Section citée | Fichier |
|---|---|
| Implementing a card — required steps | `CLAUDE.md` |
| Core invariants, Key files | `CLAUDE.md` |
| Card data format (colonnes CSV, contrat de consultation) | `CLAUDE.md` |
| AI conventions | `CLAUDE.md` |
| Priority / chain flow, Mandatory immediate-resolution choices | `docs/architecture/priority.md` |
| Start-of-turn / Combat-step / End-of-turn / Play-triggered effects | `docs/architecture/triggers.md` |
| Combat step flow, Combat window rules, Compulsion / taunt families | `docs/rules/combat.md` |
| Totems are ally cards in EVERY zone, Tokens | `docs/rules/card-data.md` |
| Card uniqueness, Wielding | `docs/rules/card-uniqueness.md` |
| Equipment, Armor damage prevention, Weapons & striking | `docs/rules/equipment.md` |
| Win conditions | `docs/rules/win-conditions.md` |
| Traçabilité code → règles (convention de citation, `make check`) | `CLAUDE.md` |
| Audit règle→code (441 règles, statut + preuve) | `docs/rules/rule-to-code-coverage.md` |
| Index code→règle (généré) | `docs/rules/code-to-rule-index.md` |
| Deck system | `docs/workflow/decks.md` |
| Highlight color conventions, Graveyard browser, Card muting, Auto-mute, Attachment spread, Display / layout | `docs/ui/input-and-layout.md` |
| Hotseat / Duel Table | `docs/ui/hotseat.md` |
| Currently implemented cards | `docs/reference/implemented-cards.md` |
| table des recettes `effects` | `docs/reference/effects.md` |
| Known open issues / next work | `docs/workflow/backlog.md` |

## Convention

Quand une section déménage, elle part **verbatim** : seuls les titres, en-têtes
et liens changent. La table ci-dessus est mise à jour dans le même commit, de
sorte qu'aucun renvoi par nom de section ne devienne caduc.
