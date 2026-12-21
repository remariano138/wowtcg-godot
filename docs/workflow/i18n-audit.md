# Audit i18n — état des lieux et plan de localisation

Statut : audit documentaire, aucun code modifié (2026-12-21).
Chiffres constatés par grep, pas estimés.

## Constat

- **Aucun appel `tr(` / `trn(` dans le code du jeu** (grep `\btr(|\btrn(` sur
  `renderer/` et `testing/playtest/` = 0). Aucune chaîne n'est traduisible
  aujourd'hui : toute l'UI est en dur, en anglais.
- **`project.godot` n'a aucune configuration de localisation** : pas de section
  `[internationalization]`, pas de locale configurée, pas de fichiers
  `.po`/`.csv` de traduction référencés.
- **18 fichiers `data/tokens. *.translation`** existent sur disque mais sont des
  artefacts **générés** par l'importeur Godot du mode « CSV as Translation »
  (voir `data/tokens.csv.import` : `dest_files` liste `tokens. *.translation`).
  Ils sont gitignorés (`*.translation` dans `.gitignore`), régénérables, non
  référencés par le code — du bruit de disque, pas un système de traduction.
- Les scènes UI (`playtest.tscn`, `deck_editor.tscn`, `specific_playtest.tscn`)
  ne portent **aucun `text=` statique** : toute l'UI est construite en code
  GDScript. C'est un avantage : les chaînes sont concentrées dans quelques
  fichiers, pas éparpillées dans des scènes.

## Inventaire des chaînes UI (code, hors .opencode/skills/*)

| Fichier | `.text = "…"` (direct) | formatées `%`/`+` | total lignes à traiter |
|---|---:|---:|---:|
| `testing/playtest/playtest.gd` | 104 | 16 | ~156 lignes `.text` |
| `renderer/deck_editor/deck_editor.gd` | 12 | 1 | 7 libellés + 5 statuts |
| `renderer/card_node.gd` | 8 | — | badges (USED, Rrrrr/Zzz, icônes) |
| `renderer/side_deck_swapper.gd` | 6 | 3 | 4 libellés + 2 textes info |
| `renderer/board_renderer.gd`, `hover_controller.gd`, `deck_ui_kit.gd` | 0 | 0 | pas de `text=` direct |

S'y ajoute de la génération de texte **joueur** en dur dans `playtest.gd` :

- `_describe_pending_action` : **12** `return "…"` (phrases « %s attacks %s », « Play %s »,
  « Resource: a card (face down) », « destroy target … », « deals %s damage … »).
- `_enter_play_effect_text` : **10** `return "…"` (phrases d'effet d'entrée en jeu).
- Blocs « Draw a card » / « Draw %d cards » (~5 à 6 variantes formatées).
- Total global du fichier : **81** lignes `return "…"` (messages joueur + chaînes
  auxiliaires).

Aucun `tooltip`/`hint_tooltip` en dur dans `renderer/` ni `testing/playtest/`
(grep `tooltip *= *"` = 0) ; les infobulles sont des labels construits en code.

À **ne pas** traduire (données, pas UI) :

- `data/cards.csv` + `data/tokens.csv` : `name`, `power_text`, `flavor`…
  (le texte de carte est une donnée du jeu ; sa traduction est un chantier à
  part — dictionnaire par carte, pas `tr()`).
- Messages de log / erreurs internes (`push_warning`, `print`), noms de zones
  et d'actions internes, `class_name`.

## Recommandations — plan en quatre étapes

1. **Infra minimale (config projet)**
   - `project.godot` : ajouter `[internationalization]` et les locales prévues
     (proposition : `en` par défaut + `fr` ; extensible plus tard).
   - Nettoyer le bruit : décider du sort des `data/tokens. *.translation`
     (suppression + neutraliser le flag « importer en traduction » de
     `cards.csv.import`/`tokens.csv.import`, ou les conserver consciemment
     hors git).
2. **Chaînes UI statiques** (gros du travail, faible risque)
   - Passer les `text = "…"`, `tooltip` et libellés de boutons dans `tr()`.
   - Recommandation : commencer par `playtest.gd` (boutons fixes : Pass
     Priority, Mulligan, Retract, Confirm/Cancel, Take/Decline…).
   - Privilégier `tr("… {0} …") % valeur` (placeholders) sur la concaténation,
     pour laisser les traducteurs réordonner.
3. **Texte dynamique joueur**
   - `_describe_pending_action` / `_enter_play_effect_text` : extraire chaque
     phrase en clé `tr()` (les clés action existantes servent d'identifiant
     stable).
   - Les pluriels (« Draw %d cards ») via `trn()` si une locale cible les
     distingue.
4. **Fichiers de traduction + sélecteur**
   - Un `.csv` (ou `.po`) par locale, en tête de chaque fichier la clé et sa
     location (convention de commentaire `# File: ligne`).
   - `LanguageManager` (voir skill godot-i18n) : changement de locale à chaud +
     signal `language_changed` ; le renderer reconstruit les libellés statiques
     à ce signal.
   - **Arbitrage à demander avant implémentation** : locales retenues
     (en/fr ?), et si les **textes de cartes** (power_text) doivent être
     traduits — si oui, c'est un chantier données séparé (dictionnaire
     carte→traduction chargé sous la locale courante).

## Points de vigilance

- **Tous les `text=` de `playtest.gd` : 156 lignes** — découper par région UI
  (setup, mulligan, chaîne, combat, game-over) pour des commits réviewables.
- Le modèle « `tr()` + signal de changement de locale » suppose que chaque
  label est re-rempli dans un `_refresh_*` ; c'est déjà le pattern du code
  (`_update_*`), ce qui limite la surface de refactor.
- Badges iconographiques (🛡 🔇 ⛓) : pas de traduction, vérifier seulement le
  rendu sous les polices.
- Éviter de traduire les textes **résultants** déjà formatés par le moteur
  (cost/atk/health) — ils sont numériques et passent par `%d`.
