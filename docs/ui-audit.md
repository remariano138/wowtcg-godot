# Audit UI — wowtcg-godot

Objet : audit de l'interface existante à la lumière des conventions Godot 4.x.
Date : 2026-12-20. Périmètre : le jeu et ses menu/sideboard (hors plan réseau).
Mode : **lecture seule** — aucun fichier modifié, aucune recommandation exécutée.

## Périmètre audité

| Fichier | Lignes | Rôle |
|---|---|---|
| `testing/playtest/playtest.gd` | 10 589 | Scène principale (`playtest.tscn` pointe dessus), toute l'UI de jeu en code |
| `renderer/board_renderer.gd` | 2 135 | Plateau, zones, fenêtres de peek, animations, targeting |
| `renderer/card_node.gd` | 762 | Rendu d'une carte + badges, détection de clic |
| `renderer/card_art.gd` | 120 | Crop des artworks (AtlasTexture), fallback, shader de wash |
| `renderer/window_aspect_lock.gd` | 91 | Autoload : verrouillage 16:9 de la fenêtre OS |
| `renderer/deck_editor/deck_editor.gd` | 809 | Éditeur de deck (scène `deck_editor.tscn`) |
| `renderer/side_deck_swapper.gd` | 499 | Échange main deck ↔ side deck entre deux parties |

Environnement : Godot 4.7.2 (flatpak), `project.godot` en `features 4.7`,
viewport 1920×1080, rendu GL Compatibility. Aucune compilation effectuée.

## Verdict d'ensemble

UI **fonctionnelle et cohérente en interne, mais monolithique et entièrement
construite en code**. Aucun `Theme.tres`, aucune scène `.tscn` pour le jeu
(toute la structure est dans `_build_scene()`), couleurs/layers/z en dur,
séquences de modes interactifs dupliquées ~13 fois. Le bon côté : les points
critiques pour le réseau (masquage des mains, pacing unifié) sont déjà propres
et testables.

---

## A. Points forts (confirmés)

| Constat | Preuves |
|---|---|
| **Pacing 100 % `GameTiming`** | Aucune durée de tween codée en dur dans les renderers : tout passe par `GameTiming.anim()` / `death_animation()` / `heal_animation()` (`game_logic/timing.gd` : `animation_speed` unique). Ex. `_animate_move` 0.9 s, `_animate_attack` 0.75/0.60 s, mort 3.0 s, heal 1.5 s (`board_renderer.gd:891/930/942/979/982/794/808`). Le slider de vitesse agit partout ; `emit_events` du bus s'y adapte aussi (`game_logic/events/event_bus.gd:31`). |
| **Masquage des mains prêt pour le réseau** | `BoardRenderer.set_perspective` (`board_renderer.gd:524`) + `refresh_hand_visibility` (`:531`) : spectateur `""` → tout visible ; une main n'est visible que pour `_perspective_player` (`_should_show_front` :548). Les événements privés existent (`game_logic/events/game_event.gd` : `circle_choice_opened` 620, `deck_search_opened` 642, `reveal_pick_opened` 701). |
| **Plateau / HUD / inspector découplés** | HUD dans `CanvasLayer` layer 10 (`playtest.gd:473`), inspector dans layer 15 (`board_renderer.gd:291-293`, zoom caméra-aware via `get_global_transform_with_canvas` :337), `window_aspect_lock` ne touche **aucune** UI (recadrage fenêtre seul) — « so nothing in the board/UI code has to know about window management » (`window_aspect_lock.gd:10-11`). |
| **Pas de création/destruction de nodes par carte** | Les listes de deck sont des `ItemList` réutilisées (`clear()` + `add_item()`, `deck_editor.gd:349-363/366-394`) ; les ~40 `.new()` du source sont du câblage unique, aucun par frame. |
| **`SideDeckSwapper` réellement réutilisable** | `class_name`, zéro dépendance à l'état du jeu, modèle pur `SideDeckSwap` (`game_logic/side_deck_swap.gd`) ; 3 signaux documentés (`locked_in`, `cancelled`, `variations_changed`) ; **déjà consommé par 3 hôtes** : `deck_editor.gd:541-563`, `playtest.gd:1260-1279`, `testing/headless/test_deck_manager.gd:1784+` — découplage validé par les tests. |
| **Menu principal propre** | `_build_menu` (`playtest.gd:873-987`) : panel central en `PanelContainer` + `VBox` + `MarginContainer` ; seul le panel est posé absolument, avec commentaire justifiant `position = (-360, -170)` (:888-889). |
| **Handoff hotseat très propre** | `_begin_handoff` (`playtest.gd:1329-1382`) : hover relâché (`_hovered_hand_ids.clear()`, :1339), `_ai_timer.stop()`, `_set_board_block(true)`, perspective `"__handoff__"` (:1341), caméra orientée vers l'arrivant (:1345), overlay layer 25. |

---

## B. Constats transverses

### B1. Aucun `Theme.tres` ; couleurs dupliquées en dur
- `playtest.gd` seul : **126 littéraux `Color(`**, 76 appels `add_theme_*`.
- Triplets recopiés sans constante partagée :
  - `Color(0.10, 0.11, 0.16, 0.97)` (fond panel popup) ×3 : `playtest.gd:6684, 8019, 8126` ;
  - jaune titre `Color(0.9, 0.85, 0.45)` ×3 : `playtest.gd:1367, 2513` (+) ;
  - vert highlight `Color(0.2, 1.0, 0.3)` ×4 dans le renderer : `board_renderer.gd:110, 268, 571, 1777` (l'un des deux est la constante `_LINE_COLOR_VALID` :268) ;
  - un même bleu `Color(0.35, 0.6, 1.0)` en littéral (`playtest.gd:446`) **et** en constante (`GY_SELECTED_COLOR` :6931) ; le commentaire :6928-6930 admet la duplication avec `ALLY_EXHAUST_SELECTED_COLOR`.
- `StyleBoxFlat` du badge deck (`board_renderer.gd:1998-2002`) quasi identique à celui du badge stack (`card_node.gd:295-298`).
- Palette récurrente (fréquences `grep -o`) : `Color(1.0, 0.6, 0.0)` ×7, `Color(1.0, 0.2, 0.2)` ×6, `Color(0.9, 0.5, 0.2)` ×6, `Color(0.5, 0.5, 0.5)` ×6, `Color(0.42, 0.42, 0.48)` ×4, `Color(0.25, 0.45, 0.75)` ×4.

### B2. Layers/z « magiques » sans référentiel central
Six `CanvasLayer` (+ `z_index` dispersés) par valeurs scalaires sur 4 fichiers :
10/12/13/14/15/19/20/25/28/30 (`_hud` 10, endgame 14, menu 20, handoff et
premier joueur 25, swapper 28, inspector 15). Chaque nouvel overlay doit
respecter une échelle de z connue seulement par commentaire
(`playtest.gd:7541` : « The browser's dimmer/panel sit at z 19/20 — the popup
must clear both »). 20 affectations `z_index`/`layer` numériques dans
`playtest.gd`.

### B3. Séquences de modes interactifs dupliquées ~13 fois
Chaque `_in_*_mode` répète le même couple de blocs :
- « montrer » : mode = true, `_ai_timer.stop()`, `_cancel_btn.visible = false`,
  `_build_choice_popup(...)` — ex. `playtest.gd:8299-8327` (strike),
  8493-8531 (prevention), 8588-8615 (ready), 8652-8680 (strike_ready),
  8718-8746 (whelp), 8769-8789 (feral), 8815-8868 (upkeep), 8909-8943
  (gy_return), 8989-9008 (trigger_order), 9050-9080 (ready_choice),
  9116-9143 (form_return), 9183-9239 (track_look), 10403-10431 et
  10465-10482 (weapon_break) ;
- « résoudre » : mode = false, `queue_free` des nœuds, `_set_board_block(false)`,
  `_router.refresh_highlights()`, `StackResolver.choose_*`, `emit_events`,
  `_refresh_ui`, `_schedule_next_turn`, `_drain_passes` — ex. :8618-8631,
  8871-8884, 8946-8959, 9011-9024, 9083-9096, 9146-9159, 9242-9255,
  10434-10440.

### B4. Recherche d'enfants runtime par nom/texte
- `_resize_tool_window` retrouve la barre de titre **par nom** `"TitleBar"`
  (`playtest.gd:2301`) ;
- `_resize_prompt_window` cherche un bouton dont `text == "Close"`
  (`playtest.gd:10370-10373`) — couplage au contenu affiché.

### B5. BBCode non échappé
Injection `%s` dans `[color=%s]` / `[b]…[/b]` (`playtest.gd:1983-1985,
3195-3198, 3269-3284`) avec texte de cartes non échappé — risque d'injection
de balisage (ex. :3198).

### B6. `_input` monolithe
`playtest.gd:3574-3737` : ~15 branches clavier/souris globales + gardes
supplémentaires dans `_try_pass` (`playtest.gd:3750-3827`, chaîne d'environ
10 gardes : handoff, choice peek, ally exhaust, pending effects, priorité
adverse, must-attack, confirmation fin de tour). Fonctionnel et documenté
(commentaires sur l'ordre `_input` vs `_unhandled_input` :3587-3590), mais
coûteux à étendre.

### B7. Réinitialisation manuelle
- `_on_rematch` (`playtest.gd:9596-9683`) : `queue_free` de tous les enfants
  (:9597-9598) + ~40 assignations de reset éparses (:9608-9653) ;
- `_close_gy_dialog` (:7663-7684) : ~25 assignations ;
- **32 sites `queue_free`** au total dans `playtest.gd` ;
- `_window_generation` incrémenté à la main (:3992, 4002, 4514-4596, 4645).

### B8. Duplication deck-editor ↔ swapper (kit UI)
Helpers quasi recopiés entre `deck_editor.gd` et `side_deck_swapper.gd` :
`RARITY_COLORS` (:28-32 vs :40-44), `INSPECTOR_SIZE` (:26 vs :47),
`_add_button` (:238-245 vs :212-219), `_make_list` (:248-254 vs :222-227),
`_cost_text` (:436-439 vs :442-445), `_texture_for`+`_tex_cache` (:797-809 vs
:487-499), l'inspecteur Alt (input/hover/clamp, :752-794 vs :450-484), les
BBCode de légalité `#80ff80`/`#ff8080` (:399-400 vs :271-273), trois fonds
sombres plein écran aux valeurs voisines mais différentes.

Le boilerplate d'hébergement du swapper est aussi dupliqué : `deck_editor.gd:547-563`
et `playtest.gd:1262-1279` font tous deux « CanvasLayer layer 28 +
`new()` + `setup` + 3 connexions + fermeture ».

### B9. Hover éclaté en 3 endroits
Détection et émission dans `card_node._input` (`card_node.gd:722-762`),
pop d'agrandissement dans `playtest.gd` (`HOVER_MAGNIFY 1.2` :127, :1754-1775),
inspector dans `board_renderer` (`_on_card_hovered` :1753-1767). Cohérence
fragile — `playtest.gd:3557` décrit déjà un cas de désync
(« re-asserted every frame because BoardRenderer's Alt handler hides the
inspector »).

### B10. Divers
- `_refresh_pool` re-scanne + re-trie + rebuild **à chaque frappe**
  (`deck_editor.gd:163 → 366-394`), sans debounce — coût O(n) acceptable.
- `_active_entries()` renvoie la liste par référence (`deck_editor.gd:301-304`)
  : invariant fragile à préserver.
- Cap de copies à 4 **trans-listes** (`_copies_of_name`, `deck_editor.gd:442-451`).
- `Badge`: `BADGE_D = 22.0` local (`card_node.gd:165`) redondant avec
  `SMALL_BADGE_D` (:21).
- No-op conservé : `_update_window_btns` (`playtest.gd:2386-2389`).
- Chaîne multi-lignes avec newline bruts pliés (`side_deck_swapper.gd:458-459`),
  délibéré mais fragile.
- Deux `_input` actifs simultanément quand le swapper est ouvert depuis
  l'éditeur (les deux maintiennent leur inspector, inoffensif mais redondant).

---

## C. Points d'accroche pour une refonte

1. **« Deck-UI kit »** : factors `RARITY_COLORS`, `_add_button`, `_make_list`,
   `_cost_text`, `_texture_for`, l'inspecteur Alt, les BBCode de légalité dans
   une base commune (ex. `renderer/ui_kit.gd`) — plus gros levier de
   simplification.
2. **Constantes de layers** : un seul référentiel partagé
   (ex. `renderer/layers.gd`) pour {10, 14, 15, 20, 25, 28, 30} — aujourd'hui
   des nombres magiques sur 4 fichiers.
3. **Framework « mandatory choice »** : la séquence « montrer/résoudre » des
   ~13 modes (B3) mérite un petit objet réutilisable (ouvrir une réponse,
   collecter, résoudre) avant toute scission vue/session.
4. **Fabrique d'hébergement du swapper** : `SideDeckSwapper.host(parent)`
   supprimerait le boilerplate dupliqué (B8).
5. **`Theme.tres` minimal** : au moins les couleurs récurrentes et le fond
   popup, pour que la future scène lobby ne réinvente pas la pile de z/les
   couleurs.
6. **Couplage éditeur ↔ playtest** : `PLAYTEST_SCENE` en dur
   (`deck_editor.gd:22, 688`) → émettre un signal `back_requested` rebranché
   par l'hôte.

---

## D. Implications pour le plan réseau (`docs/network-multiplayer-plan.md`)

- **M1 — vues masquées, bonne nouvelle** : `set_perspective` /
  `refresh_hand_visibility` et les événements privés (`circle_choice_opened`,
  `deck_search_opened`, `reveal_pick_opened`) sont déjà en place et propres ;
  `MatchView` (§3.5 du plan) peut s'y brancher directement, sans refonte.
- **M2 — découplage vue/session, attention** : la scission de `playtest.gd`
  devra d'abord traiter B3 (séquences de modes dupliquées) ; sinon le
  découplage bute sur la duplication, pas sur l'architecture.
- **M3+ — lobby** : fixer le référentiel des layers (B2) et idéalement un
  `Theme.tres` minimal (B1) pour que la scène `scenes/lobby.tscn` n'invente
  ni les couleurs ni la pile de z.
- **Observation de cohérence** : `playtest.tscn` (racine, 246 octets) référence
  `res://testing/playtest/playtest.gd` — chemin déjà à jour avec le
  regroupement `testing/`.

---

## Méthode

- Trois explorations en parallèle (structure UI `playtest.gd` ; renderers ;
  `deck_editor` + `side_deck_swapper`), chiffres recoupés ensuite par
  `grep`/`wc` directs :
  - `playtest.gd` : 126 `Color(`, 76 `add_theme_*`, 51 `position =`,
    50 `size =`, 30 `custom_minimum_size`, 32 `queue_free`,
    33 `_set_board_block(`, 67 `[color=`, 20 `z_index`/`layer` numériques ;
  - aucun `Theme.tres` ni `*.theme` dans le dépôt (hors `.godot/` et `References/`).
- Tous les numéros de ligne cités correspondent au contenu vérifié à la date
  de l'audit.
