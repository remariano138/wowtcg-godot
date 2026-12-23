# Plan — jeu en réseau (hôte autoritaire, ENet puis Steam)

Proposition d'évolution du code pour permettre le jeu en réseau.
Décisions retenues : **hôte autoritaire synchrone avec vues masquées**,
transport **ENet d'abord** (intégré à Godot, connexion par IP — LAN ou VPN pair
à pair type Tailscale), **Steamworks ensuite** derrière la même interface.
Objectif final : un exécutable Windows à partager entre amis. Les parties se
jouent à **deux joueurs**, mais la structure doit **accepter N sièges**.

> **Révision 2026-12-21.** Environnement réel : Windows, Godot **4.7.2**
> (`D:\Godot\Godot_v4.7.2-stable_win64.exe`), runner `testing/run_tests.ps1`.
> Ordre de travail : actions **A1–A11** (§ 4.1). Les questions d'images et de
> VPN sont reportées à A11.

## 1. Décisions retenues

- **Autorité hôte** : seul l'hôte exécute les règles ; les clients envoient
  leurs commandes et reçoivent une vue filtrée de l'état + les indices de
  légalité nécessaires à l'interface.
- **Transport ENet en premier** : `ENetMultiplayerPeer` (`create_server` /
  `create_client(ip, port)`), sans dépendance externe. Steam vient ensuite.
- **Transport Steam (plus tard)** : lobbies Steamworks (`GodotSteam`) + connexion P2P via
  l'addon **`SteamMultiplayerPeer`** (GDExtension **distincte** de GodotSteam —
  ce type n'est pas fourni par GodotSteam). Utilisation type ENet :
  `SteamMultiplayerPeer.new()` puis `create_host()` /
  `create_client(steam_id)`, affecté à `multiplayer.multiplayer_peer`, derrière
  une interface de transport pour garder un transport de test sans Steam
  (fallback ENet possible).
- **Sièges génériques** : le moteur ne suppose jamais qu'il y a exactement deux
  joueurs. Il passe par `GameState.seat_order`, `next_player(pid)` et
  `opponents_of(pid)` ; la priorité se résout quand **tous** les sièges ont
  passé. Les règles à 3 joueurs ou plus (choix du joueur ciblé, élimination)
  ne sont **pas** implémentées : seule la structure les rend possibles, après
  consultation du rulebook.
- **Périmètre** : deux joueurs humains, sideboard, revanche, reconnexion,
  spectateurs, contrôle d'empreinte des données.
- **Hors périmètre explicite** : *règles* des parties à plus de 2 joueurs (les
  variantes multijoueurs de `data/rules_deviations.md` ne sont pas modélisées
  — la *structure* N sièges, elle, est dans le périmètre), migration
  d'hôte (une perte de l'hôte met fin au match), anti-triche au-delà de
  l'autorité hôte, matchmaking classé.

## 2. État des lieux du code

### 2.1 Atouts

- **Règles pures** : les fonctions de règles ne touchent ni au bus ni aux
  nœuds ; elles retournent `Array[GameEvent]` (`CLAUDE.md`, section
  « Core invariants » ; `game_logic/events/game_event.gd`).
- **`GameState` est une `Resource` de données** sans référence de scène
  (`game_logic/state/game_state.gd`).
- **Canal d'entrée commun** : humain et IA produisent la même `PendingAction`
  (`game_logic/pending_action.gd`, déjà pourvue de `to_dict` / `from_dict`).
- **Point d'entrée humain unique** : `input/input_router.gd` se présente comme
  le seul endroit qui appelle `submit_action` / `pass_priority` pour un humain.
- **Masquage visuel existant** : `BoardRenderer.set_perspective(pid)` et
  `refresh_hand_visibility()` cachent la main adverse
  (`renderer/board_renderer.gd:524-557`).
- **Validation des decks** : `DeckManager.authorize_deck()` est déjà la porte
  d'entrée de légalité dans `_launch_game` (`testing/playtest/playtest.gd`).

### 2.2 Blocages constatés

| Blocage | Constat factuel |
|---|---|
| **Sérialisation incomplète** (✅ réglé par A7) | `GameState.to_dict()` ne couvre que 17 champs sur 159 variables ; il manque notamment `first_player`, `mulligan_*`, `decked_players` et tous les `pending_*` (plus de 120 champs de décisions en cours). `PlayerState.to_dict()` couvre 6 champs sur 16 (manquent `damage_prevention`, `melee_strike_discount`, `rapid_fire_ready_cost`, `next_card_cost_mod`, `next_card_cost_mod_type`, `cold_blood_from_index`, `recomb_from_index`, `ranged_weapon_atk_bonus`, `weapon_atk_bonus_this_turn`, `party_atk_buffs_this_turn`). `GameEvent` n'a pas de `to_dict` / `from_dict`. Le seul test de round-trip (`testing/headless/test_primitives.gd:553`) ne vérifie qu'une poignée de champs. |
| **Aléatoire global** ✅ | Réglé (A6) : `GameState.rng` (règles) et `GameState.ai_rng` (IA) partent de `game_seed` ; mélanges via `state.shuffle()`. Un test refuse tout retour au générateur global. |
| **Orchestration dans la vue** | `testing/playtest/playtest.gd` (10 589 lignes) porte la boucle de jeu : `_do_ai_turn`, `_drain_passes` (limite 30 itérations), `_maybe_turbo_pass`, `_route_choice` (visibilité privée/publique, peek hotseat), timers `_ai_timer` / `_reconcile_timer`, mulligan, choix du premier joueur, sideboard. Il n'existe pas de contrôleur de match headless. |
| **Décisions hors `PendingAction`** | 46 fonctions `choose_*` / `decline_*` statiques dans `game_logic/stack_resolver.gd` (hors `submit_action` et `pass_priority`), plus `TurnManager.commit_mulligan` / `advance_phase`, appelées directement par `input/input_router.gd` (5 236 lignes) et `playtest.gd`. La liste des `pending_*` bloquants est recopiée à plusieurs endroits (`_drain_passes`, `_maybe_turbo_pass`, `_mandatory_choice_open` ; 148 références aux modes `_in_*_mode` dans `playtest.gd`). |
| **Pacing couplé au bus** | `game_logic/events/event_bus.gd` contient `await get_tree().create_timer(pause).timeout` dans `emit_events` : un hôte headless serait ralenti par les animations ; le rythme doit passer côté vue. |
| **Information cachée purement visuelle** | L'état unique contient les deux mains et les pioches ; `BaseAI` lit tout l'état. La confidentialité est gérée au cas par cas dans `playtest.gd` (log, peek hotseat) et par le rendu. Les événements privés portent parfois des ids de cartes (`reveal_pick_opened`, `circle_choice_opened`, `deck_search_opened`) sans champ d'audience structuré. |
| **Dépendances de contenu** | Les deux pairs doivent disposer des mêmes `data/cards.csv`, `data/tokens.csv` et des mêmes assets (`assets/cards/`, > 3,5 Go, absents du dépôt). |
| **Deux joueurs en dur** | `Zone.create_standard_zones()` code `["p1", "p2"]` ; 58 littéraux `"p1"`/`"p2"` dans `game_logic/`, dont ~35 calculs « l'adversaire, c'est l'autre » (`"p2" if pid == "p1" else "p1"`, surtout `ai/base_ai.gd` et `stack_resolver.gd`) ; les conditions de victoire supposent deux joueurs. |
| **Priorité à deux** | « Les deux joueurs ont passé de suite » doit devenir « tous les sièges ont passé, dans l'ordre ». |
| **« L'adversaire » ambigu à N** | Combat (qui défend ?), effets ciblant « l'adversaire », fin de partie : à 3+ il faudra un choix explicite du joueur ciblé (porté par `DecisionRequest`). |
| **UI centrée sur deux camps** | `_local_player`, hotseat, plateau haut/bas : le client devra afficher « moi » et « les autres » selon son siège. |

La spécification d'architecture anticipait déjà une exportation de l'état
(`References/Spec/wowtcg_architecture_spec_1.md:44,62` : « exportable to a plain
Dictionary/JSON … for save files, debugging, or future networking »).

## 3. Architecture cible

Trois couches, avec deux règles : aucune logique de jeu dans la scène, aucune
dépendance à `get_tree()` dans le cœur de session.

```text
Vue (Godot)              Transport                    Cœur autoritaire
lobby / plateau     <-->  MatchTransport         <-->  MatchSession (headless)
  rendu, log, animations    (Steam / loopback)          GameState + CardDatabase
  InputRouter (indices)     NetworkMatch (RPC)           RandomNumberGenerator
                            protocole/version            apply(cmd) -> événements
                                                         get_view_for(joueur)
```

### 3.1 `MatchSession`

Nouveau module `game_logic/session/` (aucun `Node`, aucun timer) qui possède :

- `GameState`, `CardDatabase`, les définitions de decks, les sièges
  (`humain_local`, `humain_distant`, `ia`, `spectateur`) et le
  `RandomNumberGenerator` de la partie ;
- une API unique `apply(command) -> Array[MatchEvent]` et `advance()` qui
  absorbe la boucle aujourd'hui répartie dans `_drain_passes`,
  `_maybe_turbo_pass` et `_do_ai_turn`, et s'arrête à la prochaine décision
  humaine, à une fin de partie ou à un état bloquant ;
- `DecisionRequests.current(state, db) -> DecisionRequest` (fait, A5) : source
  unique de vérité pour savoir qui doit décider, quoi, et parmi quelles options
  (a remplacé les listes de `pending_*` dupliquées dans `playtest.gd` et dans le
  moteur). Une `DecisionRequest` peut nommer des cartes cachées : elle ne part
  que vers `player_id` ;
- la validation de chaque commande : siège émetteur = décideur attendu,
  légalité (`can_submit`), numéro de séquence, type de commande ;
- `get_view_for(player_id)` et la liste d'événements filtrée par audience ;
- les phases du match : `lobby → sideboard → mulligan → playing → game_over →
  rematch`.

### 3.2 Commandes unifiées

`MatchCommand` = `{player_id, seq, kind, args}`. Types couverts :

- `submit_action` (`PendingAction`), `pass_priority`, `retract` ;
- les 45 réponses `choose_*` / `decline_*` de `StackResolver` (strike,
  protection, prévention, ciblage de trigger, défausse, sacrifice, reveal pick,
  ordre de triggers, upkeep, etc.) ;
- `mulligan`, `first_player_choice`, `sideboard`, `advance_phase` (si une
  transition n'est pas automatique dans `MatchSession.advance()`), `rematch`.

Les commandes provenant de l'IA sont produites côté hôte (politique IA dans un
siège) ; leur RNG reste local à l'hôte pour ne pas perturber le flux de la
partie.

### 3.3 Événements, audiences et vues masquées

- **Audience par événement** : chaque `GameEvent` porte une audience (`public`,
  `player:<id>`). Les événements privés existants (looks, picks privés,
  recherches de pioche, `card_revealed_from_deck`, etc.) sont classés dans une
  table centralisée, avec un test/lint qui refuse un événement portant un id de
  carte cachée sans classification.
- **`MatchView` par siège** : plateau public, graveyards face visible,
  compteurs (main, pioche, RFG), zones face cachée remplacées par des cartes
  anonymes ; pour le joueur lui-même : sa main, ses looks privés en cours, son
  éventuel pick ; pour les spectateurs : uniquement le public.
- **Sérialisation** : `GameState`, `PlayerState`, `CardInstance`, `Zone`,
  `Buff`, `PendingAction`, `GameEvent` exhaustifs, avec `schema_version` et un
  test de round-trip champ par champ (échec si une variable n'est pas couverte).
  `first_player` est restauré par `from_dict`.
- **RNG** : `RandomNumberGenerator` dans `GameState` (graine + état sérialisés) ;
  tous les mélanges de règles passent par lui — remplacer chaque
  `Array.shuffle()` par un tirage via ce RNG (aucun appel au RNG global ne doit
  subsister dans `game_manager`, `turn_manager`, `primitives`, `stack_resolver`
  ni dans les IA) ; il sert aux tests de parité, au
  rejeu et à la reprise sur snapshot.
- **Découplage du pacing** : `EventBus.emit_events` ne fait plus d'`await` dans
  le chemin moteur ; la vue rejoue les lots d'événements à son rythme
  (animations de mort, chaîne, soins, etc.).

### 3.4 Indices de légalité et `InputRouter`

`input/input_router.gd` interroge aujourd'hui `StackResolver` (légalité,
cibles, surlignages) sur l'état complet. Avec un client en vue masquée, il ne
peut plus faire ces calculs localement pour tout ce qui dépend de zones cachées.

**Révisé en A9-1** : inutile, l'état masqué suffit (voir § 4.1). Solution envisagée
au départ : l'hôte calcule, avec l'état complet, un
`DecisionRequest` / `LegalHints` envoyé au siège actif (cartes jouables, cibles
légales, options de choix, mode courant) ; `InputRouter` devient un
consommateur d'indices qui transforme les clics en `MatchCommand`, la
validation finale restant côté hôte. Le rendu et le log ne lisent que
`MatchView` et les événements filtrés.

### 3.5 Transport et protocole

- **Interface `MatchTransport`** : `host()`, `join(...)`,
  `send(peer, message)`, signaux `peer_joined` / `peer_left` /
  `message_received`. Implémentations : `SteamTransport` (lobby Steamworks via
  GodotSteam + `SteamMultiplayerPeer`, deux addons distincts) et
  `LoopbackTransport` (tests sans Steam).
- **`NetworkMatch`** : nœud de scène portant les `@rpc("any_peer",
  "call_remote", "reliable")`, avec contrôle de l'expéditeur via
  `multiplayer.get_remote_sender_id()` ; côté Steam, correspondance SteamID ↔
  siège.
- **Rythme des envois** : pas d'appel RPC par frame pour les événements —
  rassembler les événements produits par `apply()` en un lot par tick
  (ex. 10–20/s), envoyer `state_hash` périodiquement (ex. 1/s), et privilégier
  des snapshots/deltas courts plutôt que l'état complet ; `MatchView` et les
  `events` ne sont envoyés qu'aux joueurs concernés, `view` en réponse à une
  `decision` ou sur changement, jamais à chaque image.
- **Messages** :
  - `hello` / `welcome` : version du protocole, empreinte de contenu
    (`data/cards.csv`, `data/tokens.csv`, version du moteur) et sièges ;
  - lobby : choix de siège, envoi du deck (définition complète ou identifiant),
    validation par `DeckManager.authorize_deck` côté hôte, prêt ;
  - lobby : `sideboard` (réutilise `renderer/side_deck_swapper.gd`), choix du
    premier joueur ;
  - en jeu : `command` (client → hôte), `events` / `view` / `decision` (hôte →
    client, filtrés par destinataire), `state_hash` périodique ;
  - `rematch` et fermeture propre.
- **Validation hôte** : rejet des commandes d'un autre siège, hors séquence,
  en double, malformées, ou hors décision attendue ; aucune donnée d'état
  fournie par un client n'est acceptée comme autorité.
- **Reconnexion** : l'hôte conserve le siège et la partie en attente de la
  décision du joueur absent ; à la reconnexion (même identité Steam), il envoie
  le `MatchView` courant, la `DecisionRequest` en cours et rejoue le dernier lot
  d'événements si nécessaire.
- **Spectateurs** : connexion en mode spectateur, réception du public uniquement,
  aucune commande acceptée.
- **Contrôle de contenu** : l'empreinte divergente est refusée avec un message
  explicite avant l'entrée en partie.

### 3.6 Refonte de la vue

- `playtest.gd` est scindé : ce qui reste dans `playtest.gd` devient une vue de
  plateau réutilisable (locale et en ligne), alimentée par `MatchSession` en
  local ou par `NetworkMatch` en ligne ; le hotseat devient un cas particulier
  (deux sièges locaux dans la même session).
- Nouvelle scène `scenes/lobby.tscn` + script : héberger / rejoindre via Steam,
  choix de siège, sélection des decks, sideboard, prêt, attente, reconnexion,
  spectateur.
- Les écrans de décision privés (browser de cimetière, picks, etc.) ne s'ouvrent
  que sur le client décideur, à partir des événements/indices privés.

## 4. Jalonnement

Le périmètre livré est « en ligne complet » ; les jalons ci-dessous sont les
étapes de travail internes jusqu'à la recette M5.

| Jalon | Contenu | Critère de sortie |
|---|---|---|
| **M0 — Remise en état** | ✅ Godot **4.7.2** (Windows) et runner `testing/run_tests.ps1` opérationnels ; scène principale `playtest.tscn` fonctionnelle. Ajouté : sièges génériques (A2, A3). Steam reporté après ENet | Une suite headless tourne en CI et échoue sur régression |
| **M1 — État sérialisable** | Sérialisation exhaustive de l'état et des événements + `schema_version` ; RNG dans l'état ; tests de round-trip | Round-trip champ par champ, échec si un champ n'est pas couvert |
| **M2 — `MatchSession` headless** | `MatchSession`, `MatchCommand`, `MatchEvent` (audience), `DecisionRequest`, `MatchView` + redactor, `get_pending_decision`, extraction de la boucle de `playtest.gd`, IA côté hôte, `EventBus` sans pacing, `playtest.gd` branché sur la session en local | Parité locale hotseat/IA ; tests de redaction ; rejeu IA-vs-IA à graine fixe identique |
| **M3 — Transport et protocole** | `MatchTransport`, `LoopbackTransport`, `SteamTransport`, `NetworkMatch`, messages et validation hôte, empreinte de contenu, hash d'état | Tests loopback : siège erroné, doublon, hors séquence et empreinte divergente refusés |
| **M4 — Vue client mince et lobby** | `InputRouter` piloté par les indices de l'hôte ; vue plateau réutilisable ; lobby Steam, sideboard réseau, revanche, attente, déconnexion/reconnexion, badge spectateur | Parcours complet 2 humains sur loopback, puis sur Steam |
| **M5 — Recette en ligne complète** | Sideboard, revanche, reconnexion par snapshot + décision en cours, spectateurs, contrôle de contenu, fin de partie si l'hôte se déconnecte | Partie Steam réelle : 2 joueurs + 1 spectateur + coupure/reprise + sideboard + revanche + refus d'empreinte divergente |

### 4.1 Ordre d'exécution retenu (révision 2026-12-21)

Chaque action est une PR testable ; le jeu solo fonctionne à chaque étape.

| # | Action | Jalon |
|---|---|---|
| A1 ✅ | Mise à jour de ce plan | M0 |
| A2 ✅ | Sièges génériques : `seat_order`, `next_player`, `opponents_of` ; remplacement des calculs d'adversaire | M0 |
| A3 ✅ | Priorité à N joueurs (« tous ont passé ») | M0 |
| A4 ✅ | Toutes les décisions deviennent des `MatchCommand` | M2 |
| A5 ✅ | `DecisionRequest` (le choix du joueur ciblé, sans objet à 2 joueurs, s'ajoutera comme une décision de plus) | M2 |
| A6a ✅ | RNG à graine dans l'état : même graine + mêmes commandes = même partie | M1 |
| A6b ✅ | `MatchSession` headless : boucle, sièges IA (`AISeat`), contrôle des commandes, enregistrement et rejeu | M2 |
| A6c-1 ✅ | `playtest.gd` et `InputRouter` branchés sur `MatchSession` : tout coup est une commande, la session avance les phases et joue les IA. `test_playtest_robot` joue des parties entières par l'interface (IA, hotseat, revanche) et les rejoue | M2 |
| A6c-2 ✅ | Issue #8 : une seule table (`_pass_state`) pour le bouton et le clavier, un seul propriétaire des touches (`_key_owner`) | M2 |
| A7 ✅ | Sérialisation complète : `StateCodec` écrit toutes les variables d'un objet sans liste à tenir ; `MatchSession.snapshot()` / `restore()` reprennent une partie n'importe où, IA comprises, et refusent une autre version du jeu (`schema`). Environ 10 ms et 5 Ko compressés | M1 |
| A8 ✅ | `MatchView` : l'état et les événements vus d'un siège (ou d'un spectateur). Aucun `instance_id` ne sort : une carte suivie s'appelle `#12`, une carte de main adverse ou de pioche est seulement comptée. `test_match_view` joue des parties entières à travers les vues. **Reste pour A10** : ne pas renvoyer `last_error` tel quel, il cite les vrais ids | M2 |
| A9-1 ✅ | Coups jouables côté client : les règles s'appliquent telles quelles à l'état masqué et donnent les réponses de l'hôte (comparé coup par coup dans `test_match_view`). Seule exception, la recherche dans sa propre pioche : la vue montre alors les cartes trouvables, à leur vraie place | M2 |
| A9-2 ✅ | L'écran (plateau, mains, fenêtres) et `InputRouter` lisent la vue du joueur : `MatchClient` garde la copie masquée de la partie et envoie les commandes. En hotseat, une seule vue pour les deux sièges (même écran). La main adverse n'est plus que des dos interchangeables (`BoardRenderer`, « Hidden hands ») | M2/M4 |
| A9-3 ✅ | Solo, hotseat et IA contre IA passent par `LoopbackTransport`, avec les messages du réseau, en octets : `MatchHost` garde la session, valide les coups et fait jouer les IA ; `MatchClient` envoie les coups et prend les mises à jour une par une. L'écran attend chaque réponse (`await`) et ignore les clics entre-temps. `test_playtest_robot --mode=ai_far` / `hotseat_far` joue avec des messages en retard | M2/M4 |
| A10-1 ✅ | Connexion réelle : `EnetTransport` (héberger / rejoindre une adresse, messages compressés). N'entre que la même version du jeu et des cartes (`GameVersion` ; augmenter `PROTOCOL` quand un message ou une règle change). Un message illisible, trop gros ou trop fréquent ferme la connexion ; `MatchSession.ACTION_PARAMS` dit ce qu'un coup peut contenir. `test_network` joue des parties entières, dont une entre deux programmes | M3 |
| A10-2 ✅ | Écran « héberger / rejoindre par IP » (`OnlineScreen`, bouton *Play online*) : chacun choisit son deck et se dit prêt, l'hôte revérifie le deck de l'invité, puis le plateau s'ouvre des deux côtés. `Lobby` porte les règles de la rencontre, sans écran. Dans la scène, l'autre siège est de type `REMOTE`, et `_host` est nul chez l'invité. Départ de l'adversaire : un message et retour au menu. Chacun peut laisser son siège à une IA (`Lobby.set_ai`, jouée chez l'hôte) : affiché aux deux, confirmé au moment d'être prêt. `test_online` joue la rencontre entre deux programmes, jusqu'à la fin des mulligans, et avec `--ai=guest|both` des parties contre l'IA | M4 |
| A10-3 ✅ | Deux joueurs interrogés en même temps : la réponse partie avant d'avoir reçu celle de l'autre reste valable (`MatchSession._crossed`), et l'écran qui attendait rend la main à la réponse. **Recherche dans sa pioche** (Premeditation, The Missing Diplomat) : la commande `search_deck` engage le joueur, et `MatchView` ne montre les cartes trouvables qu'ensuite ; plus rien d'autre n'est accepté avant l'annonce, qui ne se reprend pas. Bouton d'attente : « your opponent », ou le nom suivi de (AI). `test_online --robots=N` joue des parties entières entre deux programmes, un `RobotPlayer` de chaque côté : échec sans coup pendant 15 s ou sans dégât pendant 30 tours, jamais pour une partie longue | M4 |
| A10-4 | **Fait : sauvegarde locale** (`SavedGame`, *Continue* et *Load Game*) : une partie écrite au début de chaque tour, et celles enregistrées depuis le menu Échap, dans le dossier du joueur (`user://saves/`), refusée si les règles ou les cartes ont changé. Le fichier contient les coups ; on les rejoue, `_draw_board` + `settle_from_state` dessinent le plateau en cours de partie, puis le dernier coup est joué normalement. **Reste** : reconnexion (le siège reste réservé, même dessin du plateau), revanche, side deck | M5 |
| A11 | Export Windows, images, VPN | M5 |

## 5. Fichiers concernés

**À créer** :

- `game_logic/session/match_session.gd`, `match_command.gd`, `match_event.gd`,
  `decision_request.gd`, `match_view.gd`, `view_redactor.gd` ;
- `network/match_transport.gd`, `loopback_transport.gd`, `steam_transport.gd`,
  `network_match.gd`, `protocol.gd`, `content_hash.gd` ;
- `scenes/lobby.tscn` + script (convention `scenes/`, cf. ROADMAP R5) ;
- `addons/godotsteam/` (plugin, non installé aujourd'hui) et
  `addons/steam_multiplayer_peer/` (**deux GDExtensions distinctes** —
  `SteamMultiplayerPeer` n'est pas fourni par GodotSteam), via AssetLib/GitHub.

**À modifier** :

- `game_logic/state/game_state.gd`, `player_state.gd` (sérialisation, RNG) ;
- `game_logic/events/game_event.gd` (sérialisation, audience),
  `event_bus.gd` (retrait du pacing) ;
- `game_logic/game_manager.gd`, `turn_manager.gd`, `actions/primitives.gd`,
  `stack_resolver.gd` (RNG dans l'état, puis appels via la session) ;
- `input/input_router.gd` (mode indices) ;
- `testing/playtest/playtest.gd` (scission vue / session) ;
- `project.godot` (scène principale, autoload éventuel).

## 6. Vérification et recette

- **Sérialisation** : round-trip exhaustif de `GameState`, `PlayerState`,
  `CardInstance`, `Zone`, `Buff`, `PendingAction`, `GameEvent`.
- **Parité session** : même suite de commandes rejouée sur deux sessions à
  graine identique → même hash d'état final ; parité locale avec le
  comportement hotseat/IA actuel.
- **Redaction** : pour chaque spectateur/siège, aucun `card_def_id` ni
  `instance_id` de main adverse, de pioche ou de RFG face cachée ne figure dans
  `MatchView` ni dans les événements reçus ; les looks privés ne sortent que
  vers le joueur concerné.
- **Protocole (loopback)** : commandes hors siège, dupliquées, hors séquence ou
  malformées rejetées ; snapshot de reconnexion équivalent à la session
  poursuivie ; spectateur sans commande acceptée ; empreinte divergente
  refusée.
- **Recette Steam** : partie réelle à deux joueurs avec spectateur,
  déconnexion/reconnexion d'un joueur, sideboard, revanche.
- **CI** : tests de session, sérialisation, redaction et protocole exécutés
  headless en CI (une fois R1/R2 en place).

## 7. Prérequis et dépendances externes

- **Godot installé** ✅ : **4.7.2 stable** sous Windows, runner headless
  `testing/run_tests.ps1`. ENet est intégré au moteur : aucun prérequis pour
  le premier transport.
- **GodotSteam et SteamMultiplayerPeer non installés** : l'installation de ces
  **deux** extensions (distinctes — `SteamMultiplayerPeer` est un addon tiers,
  pas une classe de GodotSteam) demande un accord préalable ; il faut aussi un
  App ID Steamworks et un environnement Steam pour tester lobbies et P2P.
  Jusqu'à l'installation, tout le développement se fait via `LoopbackTransport`
  sans Steam.
- **Distribution Steam** : pas de `export_presets.cfg` (**R17**) ni de
  `LICENSE` à la racine (**R18**), et `assets/cards/` (> 3,5 Go) n'est pas dans
  le dépôt : à traiter avant toute build livrable.

## 8. Risques et points d'attention

- **Taille de la refonte** : `stack_resolver.gd` (18 801 lignes),
  `playtest.gd` (10 589 lignes) et `input_router.gd` (5 236 lignes) sont de gros
  fichiers ; le découpage M1/M2 doit être couvert par les tests headless avant
  toute touche au réseau.
- **Parité de comportement** : la boucle extraite de `playtest.gd`
  (`_drain_passes`, `_maybe_turbo_pass`, auto-pass hotseat) porte de nombreux
  cas particuliers ; toute divergence change le déroulé d'une partie.
- **Confidentialité des événements** : ajouter une audience a posteriori peut
  laisser passer un événement privé non classé ; le test de redaction et le
  contrôle des événements porteurs d'ids sont la garde-fou.
- **Dépendance Steam** : le mode en ligne complet dépend de deux extensions
  tierces distinctes (GodotSteam + `SteamMultiplayerPeer`) et d'un compte/App
  ID Steamworks ; le transport loopback permet de développer et tester tout le
  reste sans Steam.
- **RNG résiduel / parité** : remplacer tous les `Array.shuffle()` et
  `randi()`/`randf()` des IA par le RNG de session est invasif (7 mélanges de
  règles + 9 tirages IA) ; une fuite vers le RNG global casse silencieusement
  la rejouabilité. Le critère M2 (IA-vs-IA à graine fixe) en est la garde —
  mais `sim_ai_vs_ai` souffre de **deadlocks connus** (`docs/tests-code-review.md`
  §5.2) : à régler avant qu'il serve de critère de sortie.
- **Deadlocks `sim_ai_vs_ai`** : harnais instable (stalls), à fiabiliser au
  cours de M1/M2 pour ne pas bloquer les tests de parité.
- **Steam sur Linux** : poste sous Linux (flatpak) ; la bibliothèque Steam P2P
  et `SteamMultiplayerPeer` doivent être validés sur cette plateforme avant la
  recette M5 (pas seulement sous Windows).
- **Rythme RPC** : le cœur de session produit des lots d'événements très
  bavards (cf. `sim_ai_vs_ai`, chaînes de stack) ; sans batching ni limitation
  de cadence (voir §3.5), le trafic P2P Steam sature et réintroduit du pacing
  côté réseau.
