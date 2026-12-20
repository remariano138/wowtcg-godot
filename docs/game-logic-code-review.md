# Revue de code — `game_logic/` (WoW TCG, Godot 4.x)

Revue systématique de la couche de règles du jeu (`game_logic/`, ~88 000 lignes),
conduite le 20/12/2026 avec la skill `godot-code-review` (check-list : anti-patterns
classiques, choix de callbacks, mémoire, style GDScript, notes Godot 4.7).

## 1. Périmètre et méthode

- **Contenu** : logique pure en `RefCounted`/`Resource` + 3 nœuds (autoloads).
  Fichiers tests (`testing/headless/`, ~52 000 lignes) hors analyse détaillée.
- **Lecture intégrale** (21 fichiers) : `game_manager.gd`, `turn_manager.gd` (681 l.),
  `deck_manager.gd` (608 l.), `side_deck_swap.gd`, `pending_action.gd`, `timing.gd`,
  `event_bus.gd`, `events/game_event.gd` (835 l.), `state/` (`game_state.gd` 2057 l.,
  `player_state.gd`, `zone.gd`, `buff.gd`, `card_def.gd`, `card_instance.gd`),
  `ai/` (`base_ai.gd`, `generic_ai.gd`, `full_random_ai.gd`, `ai_profile.gd`),
  `audio/sound_manager.gd`, `stats/stat_tracker.gd`, extraits de
  `actions/primitives.gd`.
- **Échantillonnage** : `stack_resolver.gd` (18 801 lignes, 513 fonctions) sur ses
  points d'entrée (`submit_action`, `pass_priority`, `can_submit`) et ses 12 plus
  grosses fonctions, plus les sections clés de `game_state.gd` (coûts, ATK, log
  d'événements, sérialisation).
- **Vérifications par grep** (check-list de la skill) : `_process`, `get_node(`,
  `.connect(`, `queue_free`, `get_child(`/`get_parent(` → **0 occurrence hors tests**.

### 1.1 Résultats des greps de la skill

| Risque classique (skill) | Résultat | Verdict |
|---|---|---|
| `_process()` / `_physics_process` | 0 hors tests | **N/A** — aucune boucle par frame dans la logique |
| `get_node(` / `@onready` (chemins codés en dur) | 0 hors tests | **N/A** — aucun nœud manipulé |
| `.connect(` sans `disconnect` (fuites de signaux) | 0 hors tests | **N/A** — pas de signaux, appels directs |
| `queue_free` (cycle de vie de nœuds) | 0 hors tests | **N/A** — pas de nœud libéré |
| `print()` en production | 1 (`card_database.gd:86`) | mineur |
| `await` en production | 1 (`event_bus.gd:31`, timer d'animation) | OK, isolé |

L'architecture ne manipule aucun nœud : les trois premières catégories de la
check-list (callbacks, mémoire de scène, chemins matériels) ne s'appliquent pas ici.
C'est conforme aux invariants de `CLAUDE.md` (« Core invariants »).

## 2. Points forts (à préserver)

1. **Choke points uniques** : chaque famille de règle a un seul chemin d'entrée —
   `GameLogic.move_card` (tous les changements de zone), `GameLogic.draw_one`
   (verrou Brain Freeze, règle 415.9f), `GameState.get_play_cost` (remises one-shot +
   auras), `GameLogic.deal_damage` / `check_destroyed`.
2. **Turn-event log** (`game_state.gd:50-131`, cf. `game_logic/turn_state_flags.md`) :
   conditions de rétroactivité gérées par snapshots à l'écriture et curseurs
   `*_watch_index` — chaque curseur est justifié en commentaire.
3. **`GameEvent` en lecture seule + factories statiques typo-proof**
   (`events/game_event.gd`, 835 l.) : payloads documentées ligne à ligne, aucun site
   ne construit d'événement à la main.
4. **`GameTiming`** (`timing.gd`) centralise toutes les pauses/animations — évite le
   pattern « attendre à la main partout ».
5. **Commentaires de règles numérotés CR** (ex. 707.1e, 410.4a, 717.2c) : chaque
   décision est justifiée. Ce sont des décisions de règles, à ne pas « corriger ».
6. **Typage** : annotations quasi systématiques, `const` nommées, factories
   `static make()`, `Array[String]` pour les listes d'ids.

## 3. Constats à corriger ou surveiller

### 3.1 [Latent] Sérialisation incomplète — `to_dict()` / `from_dict()`

- `GameState.to_dict()` (`state/game_state.gd:1954-1986`) exporte **17 clés sur 159
  variables** ; il manque `first_player`, tout l'état de combat (`combat_attacker`,
  `combat_defender`, `in_protect_point`, `combat_attack_window`, `combat_struck_weapons`,
  `combat_atk_bonus`…, 8 variables `combat_*`) et les **128 variables `pending_*`**
  (choix interactifs en cours : `pending_prevention_*`, `pending_upkeep_*`,
  `pending_ready_choice_*`, `pending_uniqueness_ids`…), qui bloquent la priorité tant
  qu'ils ne sont pas résolus.
- `PlayerState.to_dict()` (`state/player_state.gd:110-118`) exporte 6 champs sur 16 ;
  manquent les **10 flags turn-scoped** définis lignes 35-101 : `damage_prevention`,
  `melee_strike_discount`, `rapid_fire_ready_cost`, `next_card_cost_mod`,
  `next_card_cost_mod_type`, `cold_blood_from_index`, `recomb_from_index`,
  `ranged_weapon_atk_bonus`, `weapon_atk_bonus_this_turn`, `party_atk_buffs_this_turn`.
- **Ce n'est pas un bug actif** : aucun appel à `GameState.to_dict()` hors de sa propre
  classe (seule la sérialisation `DeckDefinition` est réellement utilisée, pour les
  decks). Mais un save/load branché **en milieu de tour** produirait une partie corrompue
  (priorité verrouillée par des `pending_*` non restaurés, combat fantôme, remises
  perdues). La paire `to_dict`/`from_dict` est mi-implantée et doit être traitée avant
  toute persistance ou réseau.
- Ce constat croise déjà la proposition `docs/network-multiplayer-plan.md` (§ 2.2,
  jalon M1 « État sérialisable »).

### 3.2 Mégafonctions dans `stack_resolver.gd`

| Fonction | Lignes | Taille |
|---|---|---|
| `_resolve_play_instant` | 5262-6482 | **1 220 l.** |
| `_resolve_use_ally_power` | 8416-9195 | 779 l. |
| `_can_use_ally_power` | 7987-8329 | 342 l. |
| `submit_action` | 27-353 | 326 l. |
| `_pass_priority` | 542-783 | 241 l. |

Le dispatch par chaîne d'effet rend une partie de l'explosion inévitable, et les
commentaires sont de la valeur. Au-delà de ~500 lignes, le code n'est plus auditable en
une passe ni diffable correctement. **Suggestion non urgente** : extraire
mécaniquement les bras de `match` longs vers `_resolve_instant_<effet>(state, action,
db)` — un refactor pur, sans changement de logique.

### 3.3 IDs joueurs codés en dur `"p1"/"p2"` — fausse généricité

- `GameState.create_new(player_ids)` (`state/game_state.gd:671`) accepte un array
  arbitraire, mais :
  - `Zone.create_standard_zones()` (`state/zone.gd:39`) boucle sur `["p1", "p2"]` ;
  - `StatTracker` pré-initialise `{"p1": 7, "p2": 7}` (`stats/stat_tracker.gd:58-64`,
    72-78) ;
  - le resolver itère `["p1", "p2"]` à 4 endroits (`stack_resolver.gd:1618, 1659,
    1696, 2719`) ;
  - le fallback de nom affiche « P2 » pour tout id inconnu (`events/game_event.gd:176`).
- Conséquence : un 3ᵉ joueur produirait des zones manquantes **silencieuses**.
  L'API `create_new(Array)` suggère un support N-joueurs inexistant. L'architecture est
  délibérément 2 joueurs (cf. `docs/network-multiplayer-plan.md` § 1, hors périmètre
  des parties à plus de 2) — il faut le documenter ou le centraliser (const
  `PLAYER_IDS` unique), mais ne pas l'étendre par-dessus.

### 3.4 Détails mineurs

1. **`AIProfile.make_ai()`** (`ai/ai_profile.gd:15`) retourne `Object` au lieu d'un type
   `BaseAI`-ish — casse le typage statique des appelants.
2. **`print()`** unique en production (`card_database.gd:86`) — à basculer en
   `push_warning`/log conditionnel.
3. **`randi() % n`** partout (8 sites dans `base_ai.gd` — 2719, 3406, 3550, 5318, 6609,
   et `randf()` à 4643 —, 3 dans `full_random_ai.gd` : 20, 177, 188, et
   `sound_manager.gd:96`). Biais de modulo théorique, négligeable pour un jeu de cartes ;
   `_play_stream` garde bien le `is_empty()` (`sound_manager.gd:94`), pas de crash mod-0.
   Lier le RNG à `RandomNumberGenerator` de l'état reste le vrai sujet (voir le plan
   réseau, § 2.2).
4. **Une seule `await` `create_timer`** (`event_bus.gd:31`) : parfaitement isolée, mais
   incompatible avec un hôte headless (pacing à déplacer côté vue — déjà listé dans
   `docs/network-multiplayer-plan.md` § 2.2 et § 3.3).
5. **Notes Godot 4.7 / performance** : HDR, `AreaLight3D`, `VirtualJoystick`,
   `tween_await` — **non applicables** (zéro nœud, zéro tween dans la couche logique).
   Pas de hot path critique identifié ; les « live read » volontaires (jamais de cache)
   sont documentés (`game_state.gd:986` et passim).

### 3.5 Tests — audit détaillé dans `docs/tests-code-review.md`

Point faible principal : **3 des 5 harnais quittent sans code d'erreur**
(`get_tree().quit()` sans argument — `test_scenarios.gd:806`, `test_stack.gd:29`,
`test_primitives.gd:47`), donc un échec ne ferait pas échouer un script/CI ;
`test_deck_manager.gd:107` et `sim_ai_vs_ai.gd:34` font bien `quit(0/1)`. La
découverte des 773 scénarios est fiable (0 oubli, vérifié par analyse statique).
Détails et actions dans `docs/tests-code-review.md`.

## 4. Synthèse des actions

| Priorité | Action | Réf. |
|---|---|---|
| **1** | Compléter (ou geler explicitement) `GameState`/`PlayerState.to_dict` avant tout save/load | § 3.1 |
| **2** | Refactor mécanique des 2 mégafonctions du resolver | § 3.2 |
| **3** | Documenter ou centraliser la contrainte « 2 joueurs » | § 3.3 |
| **4** | Retouches : type de retour `make_ai`, `print`, const `PLAYER_IDS` | § 3.4 |

## 5. Verdict

**Aucun bug actif détecté** dans le périmètre lu. Code exceptionnellement propre,
documenté et typé ; les invariants d'architecture (règles pures, choke points uniques,
log de tour) sont respectés. Les seuls risques réels sont latent (sérialisation) ou
évolutif (taille des fonctions, généralisation incomplète des joueurs). Les points 3.1,
3.3.3-4 recoupent et alimentent `docs/network-multiplayer-plan.md`.
