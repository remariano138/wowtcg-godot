# Règle → Code — couverture des règles WoW TCG par le moteur

Statut : normatif (inventaire) · Dernière vérification : 2026-12-21

Pour chaque paragraphe numéroté des règles complètes WoW TCG
(`references/wow_rules.md`, v7.4), ce document indique s'il existe une
**traduction dans le code du moteur** (`game_logic/`), c'est-à-dire un
comportement implémenté qui énonce la règle.

## Comment lire

- `OUI` : le moteur exécute/force le comportement de la règle (validation,
  résolution, ou état). Preuve : symbole réel du code (`fichier.gd@fonction`
  ou champ d'état).
- `PARTIEL` : seule une partie de la règle est couverte (plusieurs
  comportements/conditions, tous ne sont pas gérés), ou une variante manque.
- `NON` : aucun code de `game_logic/` ne couvre la règle. Peut être :
  règle procédurale par nature (tournoi, logistique physique, confidentialité
  visuelle = UI), ou mécanique absente du sous-ensemble « simplifié » implémenté.

Méthode : lecture directe du code (`stack_resolver.gd`, `actions/primitives.gd`,
`state/*`, `turn_manager.gd`, `events/game_event.gd`, gestion des decks).
Les citations de numéros de règle dans les commentaires ne sont que des indices.
`renderer/`, `input/` et `game_logic/ai/*` ne comptent pas comme traduction
(stratégie ≠ règle du moteur).

---

## 100–104 · Construction de deck, début de partie, victoire

| Règle | Statut | Traduction dans le code |
|---|---|---|
| 100.1 | PARTIEL | `deck_manager.gd@validate_deck` : héros requis + min `TARGET_SIZE`=60 ; format Limited 30 absent |
| 100.2 | OUI | `deck_manager.gd@authorize_deck_def` : légalité d'une carte pour un héros |
| 100.2a | OUI | `deck_manager.gd@hero_legality_errors` : égalité faction + partage des icônes de classe |
| 100.2b | OUI | `deck_manager.gd@hero_legality_errors` + `required_hero_race` : « [Trait] Hero Required » |
| 100.2c | PARTIEL | `deck_manager.gd@talent_spec` : non-mixage de deux specs ; branches Traitor/spec traité absentes |
| 100.2d | NON | Aucun motif « Reputation » dans le moteur |
| 100.2e | NON | Aucune logique « Deckbuilding » inclusions/exclusions |
| 100.3 | PARTIEL | `side_deck_swap.gd@take_out/bring_in` + `deck_manager.gd@get_runtime_deck_from_def` ; « exactement 10 » et pool Limited absents |
| 100.4 | PARTIEL | `deck_manager.gd@authorize_deck_def` : max `MAX_COPIES_PER_NAME`=4 ; exceptions unlimited/Limited absentes |
| 101.1 | PARTIEL | `game_manager.gd@build_state` : héros en jeu, shuffle + top 7 ; tirage du premier joueur hors moteur |
| 101.2 | PARTIEL | `turn_manager.gd@commit_mulligan` : une fois par partie, premier joueur d'abord ; pas de simultanéité |
| 101.3 | NON | Aucun pouvoir ciblant la main de départ n'est évalué |
| 102.1 | OUI | `game_event.gd@game_over` : gagnant = l'autre joueur dès qu'un perdant est retiré |
| 102.1a | PARTIEL | Perte par héros détruit (`stack_resolver.gd@_hero_state_based_death`) et decked (`primitives.gd@mark_decked`) ; draw simultané limité au decking |
| 102.1b | NON | Aucune concession dans `game_logic/` |
| 102.2 | PARTIEL | Retrait du jeu = `game_over`/`player_decked` ; pas de passage des cartes possédées en RFG ni abandon des liens/modifiers |
| 102.3 | OUI | Contrôles de fin dispersés : `drain_state_based_deaths`, `_apply_packet_group`, `mark_decked` |
| 103.1 | NON | Pas de résolution « le texte de carte prime » ; les écarts sont des déviations codées (`data/rules_deviations.md`) |
| 103.2 | PARTIEL | Verrous « can't » par verbe : `draws_locked_this_turn`, `cannot_attack/ready/be_healed` ; pas de framework général |
| 103.3 | PARTIEL | Morts « by the game » (`drain_state_based_deaths`, `_destroy_card_trigger by_game`) ; triviale, aucun « ne peut être détruit » pour la tester |
| 103.4 | NON | Aucun départage fin/début de modificateurs ; ordre fixe par point d'appel |
| 104.1 | PARTIEL | Montants entiers (`int()`), « any number » accepte zéro ; pas de garde générique « > 1 million » |
| 104.2 | OUI | `game_state.gd@get_atk` : `max(atk,0)` en sortie, négatif conservé en calcul, indéfini → 0 |

## 200–206 · Parties d'une carte, coût, type, traits

| Règle | Statut | Traduction dans le code |
|---|---|---|
| 200.1 | OUI | `stack_resolver.gd@heal_source_id` + recettes « self » : visent l'instance source, jamais l'homonyme |
| 200.1a | NON | Aucun mécanisme de copie de pouvoir |
| 200.2 | OUI | `stack_resolver.gd@destroy_named_spec` + `get_named_destroy_targets` (« named » = toute carte homonyme) |
| 200.3 | NON | « Make up a name » : procédure hors moteur, aucune carte ne la déclenche |
| 201.1 | OUI | `game_state.gd@get_play_cost` + `stack_resolver.gd@_pay_cost` + `printed_cost` |
| 201.2 | OUI | `stack_resolver.gd@_can_place_resource` : quêtes/lieux non jouables, coût 0 |
| 201.3 | OUI | `card_instance.gd@chosen_x` + `_pay_cost(…, x)` : X=0 hors chaîne, choisi sur chaîne |
| 201.4 | PARTIEL | Coût token = 0 via CSV vide ; aucun forçage explicite |
| 202.1 | OUI | `card_def.gd@from_csv_row` (type + tags) ; filtres `_is_undead_ally`, `gy_tag:Frost` |
| 202.1a | PARTIEL | Match par substring (« Night Elf ») ; les deux listes 202.1a non distinguées |
| 202.2 | OUI | `deck_manager.gd@talent_spec` + keywords Unique/`(N)` (`pet_capacity`) |
| 202.3 | OUI | `game_state.gd@added_ally_types` (Polymorph → Sheep en plus) |
| 202.4 | PARTIEL | Types d'alliés via tags/subtype ; pas de « choisir un type d'allié », ni Arena/Monster |
| 202.4a | NON | Aucun mapping Archdruid→Druid |
| 202.5 | PARTIEL | `_ability_cost_aura` filtre par tags ; exclusion implicite (héros sans tag Talent) |
| 203.1 | PARTIEL | `card_def.gd@from_csv_row` stocke power_text verbatim ; rappel/flavor non distingués |
| 203.2 | OUI | Segments `effects` séparés par `\|` (`_ability_cost_aura`, `effects.split` sur pipe) |
| 204.1 | OUI | `card_database.gd` : id = `expansion_collector_number` |
| 204.2 | NON | `card_def.gd@rarity` stocké mais utilisé seulement pour le tri ; couleur = rendu |
| 204.3 | NON | Aucun « Loot » dans `game_logic/` |
| 205.1 | OUI | `card_def.gd@from_csv_row` (printed_atk=0 si vide) + `game_state.gd@get_atk` |
| 205.1a | OUI | `stack_resolver.gd@_do_combat` (`atk_dmg := get_atk(attacker)`…) |
| 205.1b | OUI | `stack_resolver.gd@_is_melee_weapon` (carte « Melee » comme cible) |
| 205.1c | NON | Aucun effet « devient [type de dégâts] » |
| 206.1 | PARTIEL | Race implémentée (`hero_has_race`) ; profession et traitor/loyal absents |
| 206.1a | PARTIEL | `card_def.gd@has_class` + `deck_manager.gd@class_is_icon` ; « shares a class » absent |
| 206.1b | PARTIEL | `card_def.gd@alignment` filtré ; pas de prédicat sur le héros |
| 206.1c | NON | Aucun « [Trait] Hero : » conditionnel ; « Hero Required » = légalité deck uniquement |
| 206.1d | NON | `card_def.gd@alignment` "" stocké ; aucune règle en jeu « neutre » |

## 300–306 · Types de cartes

| Règle | Statut | Traduction dans le code |
|---|---|---|
| 300.1 | OUI | `card_def.gd@card_type` + `is_ally_card`/`is_totem`, `ARMOR_SUBTYPES`, `_weapon_info` |
| 300.1a | NON | Aucun symbole dédoublant un type en cours de jeu |
| 300.1b | NON | Aucun modificateur ajoutant un type de carte |
| 300.1c | NON | Définition comparative, aucun symbole d'appui |
| 300.1d | NON | Mise en jeu « en tant qu'autre type » absente |
| 301.1 | OUI | `game_manager.gd@_place_hero` : héros dans hero_row au setup, ready |
| 301.2 | PARTIEL | `player_state.gd@has_used_hero_power` + `_resolve_activate_power` : flip suivi par flag, pas de double-face |
| 301.2a | NON | Verso (pouvoirs conditionnés à la face) non modélisé |
| 301.2b | NON | Variante ATK/health au verso absente |
| 301.2c | NON | Pas d'état hero face_down exploitable |
| 301.3 | OUI | `stack_resolver.gd@_can_propose_combat` : sickness gate que si ally_row, héros exempté |
| 301.4 | NON | Aucun mécanisme Master Hero |
| 301.4a | NON | Remplacement du héros par Master Hero absent |
| 301.4b | NON | Redirection de liens/modifiers vers Master Hero absente |
| 301.4c | NON | Trigger « when your hero becomes » absent |
| 301.4d | NON | Retour du héros de départ absent |
| 301.4e | NON | Choix d'ordre entre Master Heroes absent |
| 301.5 | NON | Retrait temporaire de héros / interdiction de jouer sans héros absents |
| 302.1 | OUI | `stack_resolver.gd@_bring_ally_into_play` : zone = `controller+"_ally_row"`, `just_summoned=true` |
| 302.2 | OUI | `_can_propose_combat` + `_can_use_ally_power` : `just_summoned` bloque ; effacé `turn_manager.gd` |
| 302.3 | NON | Aucun type « Mount » ni interdiction attaque/pare de montures |
| 303.1 | OUI | `stack_resolver.gd@_resolve_play_equipment` : arme vers hero_row ; `get_strike_cost` |
| 303.2 | OUI | `stack_resolver.gd@choose_strike` : exhaust arme + `_pay_resources(cost)` ; wielders = héros |
| 303.2a | OUI | `game_state.gd@combat_struck_weapons` + `_is_associated_weapon` ; effacé `_resolve_combat_step_end` |
| 303.2b | OUI | `game_state.gd@get_atk` (somme des armes frappées) + `_struck_weapon_grants_long_range` |
| 303.2c | OUI | `get_strikeable_weapons` : une arme/combat, cap rehaussé par 406.6 |
| 303.2d | NON | Wielders limités aux héros, pas d'allié-wielder |
| 303.3 | OUI | `_can_use_ally_power` : equipment jamais `just_summoned`, ni gate de durée |
| 304.1 | OUI | `_resolve_play_equipment` : armure/item non-attaché vers hero_row |
| 304.2 | OUI | `stack_resolver.gd@get_armor_def` : DEF lu `_equipment_info("def")` + auras |
| 304.3 | OUI | `get_ready_def_armor` + `_open_prevention` : DEF exhausable |
| 304.4 | NON | Titre de section ; contenu dans 304.4a |
| 304.4a | NON | Aucun type « Golem » |
| 305.1 | OUI | `_resolve_play_instant` : effets puis graveyard |
| 305.2 | NON | Titre de section ; contenu dans 305.2a–d |
| 305.2a | OUI | `stack_resolver.gd@is_ongoing_def` + `_resolve_play_ongoing_ability` |
| 305.2b | OUI | `_can_use_ally_power` : abilities non-character sans sickness, `hero_row` acceptée |
| 305.2c | OUI | `_resolve_play_ongoing_ability` : ongoing non-attaché vers `hero_row` |
| 305.2d | PARTIEL | `is_modal_def` + dispatch ongoing/instant dans `_resolve` ; aucune carte dual-mode prouvée |
| 305.3 | NON | Titre de section ; contenu dans 305.3a |
| 305.3a | OUI | `is_totem_def` + `is_ally_card_def` ; attaque bloquée |
| 306.1 | OUI | `_can_place_resource` : placement face-up réservé aux Quest/Location |
| 306.2 | OUI | `_apply_quest_reward` + `_resolve_use_quest` (flip face-down après complétion) |
| 306.3 | NON | Aucune carte Location ni mécanisme de capacité de location |

## 400–408 · Concepts de jeu : attachements à packets

| Règle | Statut | Traduction dans le code |
|---|---|---|
| 400.1 | OUI | `stack_resolver.gd@is_attachment_def`/`attach_parts` |
| 400.2 | OUI | `_resolve_attach` : cible choisie au jeu, fizzle → cimetière du propriétaire |
| 400.3 | NON | Aucun chemin de choix non-ciblé (pool sans attach non ciblée) |
| 400.4 | NON | Aucun effet « put into play and attach » |
| 400.5 | OUI | `primitives.gd@move_card` : attachments détruites quand le host quitte le jeu |
| 400.6 | PARTIEL | `drain_attachment_host_checks` + `_attach_host_matches` : sous-ensemble de descriptions testé |
| 400.7 | NON | Pas de mécanique « reattach » / déplacement d'attachement |
| 400.7a | NON | idem 400.7 |
| 400.7b | NON | Pas de changement d'attachement ni de contrôleur |
| 400.7c | NON | idem |
| 401.1 | PARTIEL | `card_instance.gd@controller` + `set_borrowed_control` : contrôle en jeu ; liens de chaîne/packets non couverts |
| 401.2 | OUI | `card_instance.gd@owner` + `primitives.gd@create_token` |
| 401.3 | OUI | `primitives.gd@set_borrowed_control` + `move_card` : attachments restent attachées |
| 401.3a | PARTIEL | `card_instance.gd@active_buffs` persistent ; aucune dépendance « qui contrôle » |
| 401.3b | PARTIEL | `_check_borrowed_control` : réversion de contrôle ; sous-points non vérifiés |
| 402.1 | NON | Aucun moteur de copie/duplication de carte sur la chaîne |
| 402.1a | NON | idem |
| 402.1b | NON | idem |
| 402.1c | NON | idem |
| 402.2 | NON | Aucune copie « jouée depuis une autre zone » |
| 402.2a | NON | idem |
| 402.2b | NON | idem |
| 402.3 | NON | Aucun « becomes a copy » |
| 402.3a | NON | idem |
| 402.3b | NON | idem |
| 402.3c | NON | idem |
| 402.4 | NON | Aucune copie de token |
| 403.1 | OUI | `stack_resolver.gd@_pay_cost` (dans `submit_action`) : coût payé à l'annonce |
| 403.2 | OUI | `game_state.gd@get_play_cost` : coût toujours ≥ 0 |
| 403.3 | OUI | `has_shield_alt_cost`/`alt_cost_exhaust_shield` : un seul coût alternatif (Shield Bash) |
| 403.4 | NON | Pas de coût « remove all counters » |
| 403.5 | PARTIEL | `play_cost_sacrifices_ally` : destruction de personnage ami ; candidats = propre ally_row uniquement |
| 403.6 | OUI | `stack_resolver.gd@power_resource_cost` |
| 403.6a | OUI | `get_play_cost` + `_pay_cost` : coût imprimé ≠ ressources à épuiser |
| 403.6b | OUI | `power_resource_cost` : coût en texte des pouvoirs activés |
| 404.1 | OUI | `primitives.gd@set_counter` + dict `counters` nommés (0 = suppression) |
| 404.1a | OUI | `_add_berserk_counters`/`attach_counters` : counters sur la carte elle-même par défaut |
| 404.1b | PARTIEL | `move_card` : `counters.clear()` en quittant le jeu ; pas de purge face-down/410.5 |
| 404.1c | NON | Pas de compteurs sans nom modifiant ATK/DEF/health |
| 404.1d | OUI | `turn_manager.gd@turn_start_remove_counter_destroy` (Cyclone) |
| 404.2 | OUI | `primitives.gd@create_token` : instance `is_token`, coût 0 |
| 404.2a | OUI | `_put_token_into_play` → `_bring_ally_into_play` : token allié → ally_row |
| 404.2b | NON | Aucun token Totem |
| 404.2c | OUI | `move_card` : token quittant le jeu → RFG du owner |
| 405.1 | PARTIEL | `put_damage` : dégâts permanents ; pas de sweep « arrête d'être personnage » |
| 405.2 | OUI | `drain_state_based_deaths` + `check_destroyed` + `_hero_state_based_death` : fatals → destruction PPP |
| 405.3 | OUI | `put_damage` (non remplaçable) vs `deal_damage` (remplaçable) |
| 405.4 | OUI | `stack_resolver.gd@defer_packets` : « for each » en un packet par cible |
| 405.5 | NON | Pas d'immunité / « ne peut pas subir de dégâts » |
| 405.6 | OUI | `_apply_discard_per_damage`/`drain_heal_per_damage` : comptages entiers |
| 405.7 | NON | Pas de « switch » de dégâts entre deux personnages |
| 405.8 | NON | Pas de « smash » (excès renvoyé au héros) |
| 406.1 | PARTIEL | `WIELDING_GRANTS` : seule la variante Dual Wield est définie |
| 406.2 | PARTIEL | `get_wielding_limits` : exception limitée au dual_wield |
| 406.2a | PARTIEL | `check_wielding`/`get_wielding_violation` : sans dual_wield |
| 406.2b | PARTIEL | `check_wielding` : perte de dual_wield → violation |
| 406.3 | NON | Sextuple non défini dans `WIELDING_GRANTS` |
| 406.3a | NON | idem |
| 406.4 | NON | Ranged dual wield non défini |
| 406.5 | NON | Infinite Wield non défini |
| 406.6 | PARTIEL | `get_strikeable_weapons` + `_after_strike_resolved` : 2 frappes Melee séquentielles, pas de simultanéité |
| 407.1 | OUI | `primitives.gd@heal` : retire les dégâts, excès perdu |
| 407.2 | NON | Soins inlinés, pas de packets de soin |
| 407.3 | PARTIEL | `primitives.gd@heal` : no-op sans événement pour cible non soignable |
| 408.1 | PARTIEL | `defer_packets` : packets de dégâts remplaçables ; aucun packet de soin |
| 408.2 | OUI | Structure packet {source, target, amount, dmg_type} + `defer_packets` |
| 408.2a | OUI | `defer_packets` : replacements sur amount, packet ≤ 0 jamais créé |
| 408.2b | PARTIEL | `_apply_packet_group` : skip hors-jeu ; pas de « non-cible d'un type » |
| 408.2c | PARTIEL | `p["source"]` + contrôleur dans les packets ; sous-points non vérifiés |
| 408.3 | OUI | `_apply_packet_group` : drapeaux optionnels portés par le packet |
| 408.3a | OUI | `_combat_damage_type` + `p["dmg_type"]` |
| 408.3b | OUI | `_do_combat_conclusion` : `"combat": true` sur les packets de combat |
| 408.3c | OUI | `is_damage_unpreventable` + `p["unpreventable"]` + `_prevention_offer` |
| 408.3d | OUI | `_associated_struck_weapons` + `state.combat_struck_weapons` |

## 409–415 · Jouer une carte, priorité, ressources, recherche, unicité, zones

| Règle | Statut | Traduction dans le code |
|---|---|---|
| 409.1 | OUI | `_can_play_non_instant` : instant anytime avec priorité ; non-instant : action non-combat, chaîne vide, ton tour |
| 409.2 | OUI | `_can_play_non_instant` : alliés seuls ; quêtes/lieux via placement ressource |
| 410.1 | OUI | `submit_action` : le proposant garde la priorité après ajout |
| 410.2 | OUI | `can_submit` : jeu/ressource/pouvoir/quête/combat sous garde prioritaire |
| 410.2a | OUI | `_can_place_resource` : phase action non-combat et chaîne vide exigées |
| 410.3 | OUI | `submit_action` : carte et effets ajoutés comme liens à la chaîne |
| 410.4 | OUI | `turn_manager.gd@_open_window` : joueur de tour prioritaire d'abord |
| 410.4a | OUI | `_pass_priority` : 2 passes successifs → dépile le lien, priorité au joueur de tour |
| 410.4b | OUI | `_pass_priority` : chaîne vide → fermeture de fenêtre, la partie avance |
| 410.5 | OUI | `pass_priority` : PPP drainé avant que le joueur reçoive la priorité |
| 410.6 | OUI | `pass_priority` : les cinq vérifications drainées sans chaîne |
| 410.6a | OUI | `drain_state_based_deaths` : dégâts ≥ PV → destruction ; héros → game over |
| 410.6b | OUI | `primitives.gd@draw_one` : deck vide → `mark_decked` |
| 410.6c | OUI | `drain_attachment_host_checks` : host ne correspond plus → détruite |
| 410.6d | OUI | `primitives.gd@move_card` : token quittant play → RFG |
| 410.6e | NON | Aucun sweep des dégâts sur non-personnage |
| 410.6f | NON | Aucun sweep des compteurs sur ressources face-down |
| 410.6g | NON | Aucune vérification du nombre de locations contrôlées |
| 411.1 | OUI | `primitives.gd@exhaust_card` : transitions prêt↔épuisé, reset à la sortie de play |
| 411.2 | OUI | `primitives.gd@ready_card` : garde `is_in_play` |
| 412.1 | OUI | `_can_place_resource` : une ressource par tour (`resource_placed_this_turn`) |
| 412.1a | OUI | `_can_place_resource` : action non-combat, chaîne vide, priorité |
| 412.1b | OUI | `_can_place_resource` : face-up réservé quêtes/lieux, sinon face-down |
| 412.1c | OUI | `choose_hand_resource` : placement par effet sans toucher au quota du tour |
| 412.2 | OUI | `_pay_resource_cost` : exhauste les ressources non épuisées |
| 413.1 | OUI | `get_graveyard_search_candidates` : reconstruction du pool filtré |
| 413.2 | OUI | `_deck_to_hand` : le owner mélange après recherche |
| 413.3 | OUI | `_deck_to_hand` : recherche à MIN 0, échec légal sans révéler la raison |
| 414.1 | OUI | `drain_uniqueness_checks` : violations détectées/réparées à la porte de priorité |
| 414.2 | PARTIEL | Sacrifice et destruction « par le jeu » couverts ; ordre multi-joueurs non trié |
| 414.3 | OUI | `drain_uniqueness_checks` : tous les contrôles drainés en PPP |
| 414.3a | OUI | `_check_unique_uniqueness` : tag unique + même nom |
| 414.3b | PARTIEL | `_check_form_uniqueness` : tags Form/Aspect `(N)` ; autres « tag (nombre) » non vérifiés |
| 414.3c | OUI | `check_wielding` : Two-Handed + Off-Hand → violation |
| 414.3d | OUI | `get_wielding_violation` : modèle des mains vérifié |
| 415.1 | OUI | `zone.gd@create_standard_zones` : six zones, chaîne partagée, play en rangs |
| 415.2 | OUI | `create_standard_zones` : zones propres au joueur, chain/attached partagées |
| 415.3 | OUI | `create_standard_zones` + `draw_one` : tirage depuis le top |
| 415.3a | PARTIEL | Top suivi ; confidentialité du deck = UI |
| 415.3b | OUI | `_deck_to_hand` : le owner mélange après recherche |
| 415.3c | NON | Aucune offre de classement de cartes simultanées sur un deck |
| 415.3d | NON | Aucun modificateur ne retourne un deck |
| 415.3e | NON | « Regarder le top » = effets ponctuels, pas de droit permanent |
| 415.3f | NON | Jouer avec la carte du dessus révélée : aucun mécanisme |
| 415.4 | OUI | `create_standard_zones` : main par joueur, effectif et limite suivis |
| 415.4a | PARTIEL | Main publique gérée ; confidentialité visuelle = UI |
| 415.4b | OUI | `turn_manager.gd@_next_turn` : défausse jusqu'à la limite (7 par défaut) |
| 415.5 | OUI | `create_standard_zones` : graveyard par joueur |
| 415.5a | OUI | `_resolve_play_instant` : effet puis cimetière du owner |
| 415.6 | OUI | `create_standard_zones` : chaîne = zone partagée ordonnée |
| 415.6a | OUI | `submit_action` : ajout au sommet, résolution LIFO `pop_back` |
| 415.7 | OUI | `create_standard_zones` : zone RFG par owner |
| 415.7a | OUI | `primitives.gd@remove_deck_from_game` : retrait → RFG du owner |
| 415.7b | NON | Carte face-down blank en RFG / ressource face-down depuis RFG : non couvert |
| 415.8 | OUI | `game_state.gd@PLAY_ZONE_TYPES` : rangs resource/ally/hero + attached |
| 415.8a | OUI | `PLAY_ZONE_TYPES` : trois rangs + attache |
| 415.8b | OUI | `cards_in_play` : parti = ally + hero + attached, ressources exclues |
| 415.8c | PARTIEL | Face-down suivi (`card_instance.gd@face_down`) ; droit de regard = UI |
| 415.8d | OUI | `_resolve` : ability non-ongoing → effet puis cimetière |
| 415.8e | NON | Aucun effet « exchange » de contrôle |
| 415.9 | OUI | `primitives.gd@move_card` : chaque changement de zone réinitialise |
| 415.9a | OUI | `move_card` : reset dégâts/compteurs/buffs, attachments détruites, contrôle → owner |
| 415.9b | NON | Exception « reste en zone continue » non modélisée |
| 415.9c | NON | Exception « attachment restée au cimetière » non implémentée |
| 415.9d | OUI | `primitives.gd@destroy_card` : play → cimetière du owner |
| 415.9e | OUI | `primitives.gd@discard_card` : révélation puis cimetière du owner |
| 415.9f | OUI | `primitives.gd@draw_one` : top → main ; deck vide = decked |

## 500–603 · Séquence de tour et combat

| Règle | Statut | Traduction dans le code |
|---|---|---|
| 500.1 | OUI | `turn_manager.gd@advance_phase` : ready→draw→action→end, wrap-up |
| 500.2 | OUI | `_collect_turn_start_triggers` + `_enter_end`, drainés en PPP (`advance_turn_start_triggers`) |
| 500.3 | NON | Rien ; `_next_turn` fait toujours succéder l'adversaire |
| 500.4 | NON | Aucun mécanisme de tour sauté |
| 500.5 | NON | Aucun effet « terminer le tour » |
| 500.6 | NON | Ordre de tour figé à 2 joueurs ; pas de déplacement « à droite de » |
| 501.1 | OUI | `turn_manager.gd@_enter_ready` + `_ready_blocked`/`_may_stay_exhausted` |
| 501.1a | PARTIEL | Untap + triggers implémentés ; bulles « until start »/« as this turn starts » non distinctes |
| 501.1b | NON | « Inspire » absent de tout le moteur |
| 501.2 | OUI | `turn_manager.gd@_enter_draw` : pioche sans chaîne puis `_open_window` |
| 501.2a | OUI | `_enter_draw` : draw_one + fenêtre puis action |
| 501.2b | OUI | `_enter_draw` : `is_first_turn_first_player` → pas de pioche au tour 1 |
| 502.1 | OUI | `_enter_action` + `_can_propose_combat` (phase action, chaîne vide) |
| 502.2 | OUI | `_pass_priority` : passe généralisée → fermeture fenêtre → end |
| 503.1 | OUI | `_enter_end` : fenêtre de priorité, triggers fin de tour, wrap-up |
| 503.2 | OUI | Étape de bouclage : `turn_manager.gd@_next_turn` |
| 503.2a | OUI | `_next_turn` : purge main `get_max_hand_size`, expiration « this turn », bascule |
| 600.1 | PARTIEL | Combats successifs possibles ; alternative « sabotage » absente |
| 600.2 | OUI | `get_must_attack_ids` + `must_attack_blocks_pass` |
| 600.2a | PARTIEL | « Doit attaquer [char. précis] » non générique ; cas Mocking Blow via `can_attack_only:source` |
| 600.2b | PARTIEL | « must attack » vs « can attack only » non modélisé en propre |
| 600.3 | OUI | `attack_tax` filtré dans `get_legal_defenders` |
| 600.3a | NON | Aucun gabarit « can't attack or exhaust unless pays » |
| 601.1 | OUI | `_can_propose_combat` : phase action, priorité, chaîne vide ; proposition sur la chaîne |
| 601.2 | OUI | `_can_propose_combat` : attaquant contrôlé, défenseur adverse, en jeu |
| 601.2a | OUI | `_can_propose_combat` : prêt, `just_summoned` (sauf Ferocity) |
| 601.2b | PARTIEL | `_defender_candidates` : défenseur non-élusif ; volet sabotage absent |
| 601.2c | OUI | `_can_attack_only_ids` + `_narrow_to_specified_defenders` |
| 601.2d | OUI | Union des `can_attack_only` dans `_narrow_to_specified_defenders` |
| 601.2e | OUI | `_can_propose_combat` rejette toute proposition illégale |
| 601.2f | OUI | Recheck `_resolve_propose_combat` + retrait via `is_in_play` |
| 601.3 | OUI | `_resolve_propose_combat` : recheck à la résolution, sinon fizzle/exemption |
| 602.1 | OUI | `_resolve_propose_combat` : exhaust, point de strike, ouverture window |
| 602.2 | OUI | `_close_attack_window` + Protect Point ; `choose_protector` exhauste |
| 602.2a | OUI | `get_legal_protectors` : Stealth → liste vide |
| 602.2b | OUI | `get_legal_protectors` : défenseur exclu, un seul protecteur |
| 602.2c | NON | Pas de combat sabotage, donc protection-sabotage non gérée |
| 602.3 | OUI | `_open_defend_window` : `combat_defender_settled`, strike défense |
| 602.3a | NON | Aucun effet « become a defender » pendant le combat |
| 602.3b | OUI | `is_in_combat` + `combat_attacker`/`combat_defender` |
| 602.4 | OUI | Retraits d'attaquant/défenseur (`remove_attackers`, `remove_self_from_combat`) |
| 602.4a | OUI | Chaîne résolue complète ; recheck aux fenêtres suivantes |
| 603.1 | PARTIEL | `_do_combat_conclusion` : packs simultanés ; clause sabotage absente |
| 603.1a | OUI | `_do_combat_conclusion` : `long_range` → `def_dmg = 0` |
| 603.1b | OUI | `_do_combat_conclusion` : combatant absent → rien |
| 603.2 | OUI | `_do_combat_conclusion` : PPP de destruction après les paquets |
| 603.3 | OUI | `_do_combat_conclusion` : retrait des combatants, purge « this combat », priorité reprise |

## 700–709 · Pouvoirs, coûts, cibles, annonce, déclencheurs, résolution

| Règle | Statut | Traduction dans le code |
|---|---|---|
| 700.1 | OUI | `stack_resolver.gd@submit_action` — 4 familles : paiement, récompense, déclenché, continu |
| 700.2 | OUI | `turn_manager.gd@_collect_from_card` — pouvoirs hors-jeu uniquement pour zones désignées |
| 700.3 | PARTIEL | `game_state.gd@effective_def` — text box blanchi ; exceptions ongoing/attachment non préservées |
| 701.1 | OUI | `_ally_activated_power` — coût `>>>` et effet parsés |
| 701.1a | NON | Gate Basic absent : aucune restriction phase non-combat + chaîne vide |
| 701.2 | OUI | `_can_use_ally_power` — priorité exigée, coût payé à chaque annonce, contrôleur seul |
| 701.3 | OUI | `_pay_activate_costs` — tap par exhaust ; bloqué si `just_summoned`/`is_exhausted` |
| 701.4 | OUI | `card_instance.gd@used_this_turn` — once-per-turn par instance, reset par tour |
| 701.4a | PARTIEL | `game_state.gd@effective_def` — pouvoir revenu = def imprimée ; timestamp 718 non rejoué |
| 702.1 | PARTIEL | `submit_action` — restrictions à l'ajout ; auto-exhaust de la quête refusé |
| 702.1a | NON | Restriction Basic des rewards absente |
| 702.2 | PARTIEL | `_resolve_use_quest` — quête sur la chaîne puis face cachée ; flip à la résolution |
| 702.2a | NON | Quête gagnant un reward d'une autre quête : aucun mécanisme |
| 702.2b | NON | Complétion adverse costée absente (Kolkar → face cachée seulement) |
| 703.1 | OUI | `_collect_turn_start_triggers` — déclencheurs collectés en files |
| 703.1a | NON | Aucun déclencheur « next » (« la prochaine fois ») supporté |
| 703.2 | PARTIEL | `_resolve_turn_end_trigger` — condition jugée au déclenchement, jamais re-vérifiée |
| 703.3 | OUI | `_collect_from_card` — scan des cartes en jeu via `effective_def` |
| 703.3a | OUI | `_collect_turn_start_triggers` — pouvoirs de cimetière via listes dédiées |
| 703.3b | NON | Aucune zone multiple (play/graveyard seulement) |
| 703.3c | OUI | `choose_enter_play_target` — déclencheur entrée de la carte entrante |
| 703.4 | NON | Pas d'état « immédiatement avant l'événement » |
| 703.5 | NON | Aucune carte en « trigger » une autre |
| 703.6 | OUI | `EACH_TURN_TRIGGERS` — plusieurs clés = pouvoirs déclenchés séparés |
| 704.1 | OUI | `game_state.gd@get_atk` — pouvoirs continus lus en direct |
| 704.1a | OUI | `get_atk` — buffs indéfinis liés à la zone ; coûts lus toutes zones |
| 704.1b | PARTIEL | Modificateurs durés créés par liens ; pouvoirs définis « as event » peu distingués |
| 705.1 | OUI | `submit_action` — liens = `PendingAction` empilées |
| 705.2 | OUI | `submit_action` — ressource face cachée sur la chaîne |
| 705.3 | OUI | `submit_action` — usages/quest/proposition empilés ; déclenchés ajoutés en PPP |
| 705.4 | OUI | `_collect_from_card` — contrôleur du déclencheur saisi au déclenchement |
| 705.5 | OUI | `link_source_id` — source = carte du lien ; combat = joueur |
| 706.1 | OUI | `_targeted_play_has_legal_target` — choix à l'ajout, untargetable/soi exclus |
| 706.1a | OUI | `_can_play_damage_and_heal` — ciblé seulement si mot « target » |
| 706.1b | OUI | `_is_interrupt_target` — interruption cible les liens de chaîne |
| 706.1c | NON | Aucun pouvoir ciblé accordé à une carte avec choix à l'usage |
| 706.2 | NON | Pas de retarget (« changer la cible ») |
| 706.3 | NON | Aucune clause résolue « if you targeted » |
| 706.4 | NON | Aucun aimant « must target » |
| 706.5 | NON | Aucune cible aléatoire |
| 706.6 | NON | Aucun test « could target » |
| 707.1 | OUI | `can_submit` — étapes ordonnées, ajout bloqué si illégal |
| 707.1a | OUI | `submit_action` — annonce + source sur la chaîne |
| 707.1b | PARTIEL | `_can_afford_play` — X annoncé, plancher ≥1 ; « X=0 sans payer » non géré |
| 707.1c | PARTIEL | `_multi_modal_announce_ok` — modes choisis non répétés ; « l'adversaire choisit » absent |
| 707.1d | OUI | `_targeted_play_has_legal_target` — cibles légales exigées avant ajout |
| 707.1e | OUI | `_pay_cost` — coût alternatif + ajouts-réductions, plancher 0 |
| 707.1f | PARTIEL | `_announce_play_trigger` — ajout déclenche et garde la priorité ; hooks partiels |
| 707.2 | OUI | `retract_last` — rewind complet (coûts remboursés, zone restaurée) |
| 707.3 | OUI | `_resolve_turn_end_trigger` — lien indépendant de la source, valeurs figées |
| 708.1 | OUI | `advance_turn_start_triggers` — files vidées en PPP |
| 708.1a | OUI | `_trigger_adding_player` — tour player d'abord, ordre demandé |
| 708.1b | OUI | `advance_turn_start_triggers` — aucune priorité tant que la file n'est vidée |
| 708.2 | OUI | `advance_combat_triggers` — lien sans coût ; sans cible, l'effet cesse d'exister |
| 708.3 | OUI | `advance_combat_triggers` — partie optionnelle choisie à la résolution |
| 709.1 | OUI | `_pass_priority` — 2 passes + chaîne non vide → résolution du sommet |
| 709.2 | OUI | `_resolve` — le contrôleur résout, aucune priorité pendant les instructions |
| 709.2a | OUI | `_resolve_play_instant` — re-vérification `_is_legal_target` ; toutes illégales → fizzle |
| 709.2b | OUI | `_apply_quest_reward` — texte dans l'ordre, relecture du board, choix légaux forcés |
| 709.2c | OUI | `_resolve_play_instant` — cibles illégales fizzlent seules |
| 709.2d | PARTIEL | Info lue/verrouillée à la résolution ; « last known information » absent |
| 709.2e | PARTIEL | `choose_quest_modes` — modes choisis seuls ; découpage par durée non généralisé |
| 709.2f | OUI | `replace_destroy_with_rfg` — action remplacée → rider « if you do » non exécuté |
| 709.2g | OUI | `_resolve_play_instant` — proposition→combat ; effet→zone ; ongoing reste, non-ongoing→cimetière |
| 709.2h | OUI | `_pass_priority` — après résolution, priorité au joueur de tour |

## 710–719 · Entrée en jeu, sortie, chaîne, durée, remplacement, prévention, timing

| Règle | Statut | Traduction dans le code |
|---|---|---|
| 710.1 | OUI | `_bring_ally_into_play`, `_resolve_play_equipment`, `_resolve_play_ongoing_ability`, `_put_token_into_play` |
| 710.1a | OUI | `_apply_enters_with_counters`, `enters_play_exhausted` posé avant le move |
| 710.1b | OUI | Exhaustion avant le move, compteurs cumulés, damage « health−1 » |
| 710.1c | OUI | La carte entre en jeu au move vers la zone de jeu |
| 710.1d | OUI | `game_state.gd@get_atk`/`get_max_hp` : pouvoirs continus relus en direct |
| 710.1e | OUI | Déclencheurs d'entrée après le move : `_bring_ally_into_play`, `fire_opposing_ally_enter_watchers` |
| 710.1f | OUI | `drain_uniqueness_checks` sur la file posée par le move |
| 711.1 | OUI | `_interrupt_link` : lien retiré, carte vers le cimetière du propriétaire |
| 711.2 | OUI | `_interrupt_link` : lien entier interrompu, coûts jamais remboursés |
| 711.3 | OUI | `get_interrupt_candidates` : seuls liens instant/ability sur la chaîne |
| 712.1 | OUI | `buff.gd@duration_type` : continus vs one-shot |
| 712.2 | PARTIEL | Segments `effects` séparés par pipe ; pas d'éclatement générique par durée |
| 712.3 | OUI | Résolution par segment avec gardes (`_resolve_play_instant`) |
| 712.3a | OUI | « That [thing] » lié à la cible unique annoncée |
| 712.3b | PARTIEL | Dernier état capturé par champs précis à l'annonce — non générique |
| 712.4 | OUI | Auras scannées en jeu ; effets hors-play explicitement ciblés |
| 712.5 | PARTIEL | `buff.gd@source_id` — source tracée ; héritage non modélisé |
| 712.6 | PARTIEL | Contrôleur dérivé à la lecture, pas figé à la création |
| 712.7 | PARTIEL | Options déclenchées si cible légale ; pas de vérification de réalisabilité |
| 712.8 | NON | Aucune mécanique « higher/lower » (devinette) |
| 712.9 | NON | Aucune permutation ATK/Santé |
| 713.1 | OUI | `deal_damage`/`heal`/`put_damage` toujours immédiats |
| 713.2 | NON | Aucune boucle générique « until »/« draw_until » |
| 713.2a | NON | Pas de remplacement de pioche-« jusqu'à » |
| 714.1 | OUI | `buff.gd@duration_type` : défini = durée ; indéfini = relu en direct |
| 714.2 | OUI | Auras relues à chaque requête ; cessent si la source quitte le champ |
| 714.3 | OUI | Durées `turns`/`while_source_in_play`/`permanent` |
| 714.3a | OUI | `buff.gd@condition` (`while_attacking`) distincte de la durée |
| 714.3b | NON | « While [carte] reste [état] » : gel à la création non modélisé |
| 714.3c | PARTIEL | Séparation par segment/id ; pas d'éclatement par durée dans un lien |
| 714.3d | OUI | Buff à durée indépendant de sa source (Maul `turns:1`) |
| 714.3e | OUI | Auras multi-cartes re-scannées (`atk_per_ally`, `buff_while_party_size`) |
| 714.3f | PARTIEL | Buffs visés liés à la cible ; pas de « flag » générique |
| 715.1 | OUI | `game_state.gd@turn_events` (Cold Blood) + `collect_play_triggers` |
| 716.1 | OUI | `primitives.gd@prevent`, `has_draw_replacer`, `replace_destroy_with_rfg`, `graveyard_move_replaced` |
| 716.1a | PARTIEL | Prévention totale ⇒ aucun déclencheur ; portée aux types implémentés |
| 716.1b | NON | Ordre fixe documenté (`rules_deviations.md`), pas de choix du joueur |
| 716.1c | OUI | Appliqué en direct, sans chaîne, même sans priorité |
| 716.1d | NON | Pas de règle « remplacer même si l'événement modifié est impossible » |
| 716.1e | PARTIEL | Doublage une fois par source ; non générique |
| 716.1f | NON | Aucun remplacement modifiant l'ensemble de cartes impliqué |
| 717.1 | PARTIEL | Packets remplacés (attributs/montant) ; `put_damage` jamais remplaçable ; soins non remplaçables |
| 717.2 | OUI | `primitives.gd@prevent` — pipeline unique, boucliers persistants |
| 717.2a | OUI | `prevent` rend le montant résiduel ; à 0 le packet cesse d'exister |
| 717.2b | OUI | `deal_damage` — packet annulé ⇒ retour anticipé, aucun déclencheur |
| 717.2c | OUI | `get_ready_def_armor` + `choose_prevention` + `_clear_damage_prevention` : armure |
| 717.2d | OUI | `damage_prevented` émis ; `_drain_shield_reflects` (Holy Shield) |
| 717.3 | NON | Aucun modificateur de prévention conditionnelle |
| 717.4 | PARTIEL | `defer_packets` — séquence fixe, pas de choix du joueur |
| 717.4a | NON | Pas de choix par le contrôleur du packet ; doublage en dernier (`_fire_doubled_amount`) |
| 717.4b | PARTIEL | Contrôleur de la destination choisit au point d'armure seulement |
| 717.4c | PARTIEL | Division par points à l'annonce, pas après les autres modificateurs |
| 717.5 | NON | Aucun remplacement « the next time » |
| 717.6 | PARTIEL | Bouclier par tour consommé par point ; pas de décrément pour dégâts déjà subis |
| 717.7 | PARTIEL | Répartition des points (`divided_damage`) ; timing déviant (annonce) |
| 717.8 | NON | Aucune mécanique « dégâts excessifs de l'allié → héros » |
| 718.1 | NON | Aucun horodatage ; buffs sommés, ordre scripté |
| 718.2 | NON | Aucun timestamp stocké |
| 718.2a | NON | Pas de timestamp d'entrée en jeu |
| 718.2b | NON | Pas de timestamp d'attachement |
| 718.2c | NON | Pas de timestamp de zone |
| 718.2d | NON | Pas de timestamp de lien résolu |
| 718.2e | NON | Pas de timestamp d'événement |
| 718.2f | NON | Pas de timestamp de pouvoir |
| 718.2g | NON | Pas de timestamp de compteur |
| 718.3 | NON | Pas de choix d'horodatage pour démarrages simultanés |
| 719.1 | NON | Aucune notion générique de dépendance entre modificateurs |
| 719.2 | NON | Pas d'arrangement dépendance/horodatage |
| 719.3 | NON | Pas de modificateurs interdépendants |
| 719.4 | NON | « Double » limité aux dégâts de feu, jamais ATK/DEF/santé |

## 800–803 · Cartes spéciales, procédures, simultanéité, boucles

| Règle | Statut | Traduction dans le code |
|---|---|---|
| 800.1 | NON | Hearthstone enregistré dans `data/cards.csv` sans aucune colonne règle ; aucun effet « conceder » |
| 800.1a | NON | Aucun concept « hearthing » |
| 800.1b | NON | Pas de pouvoir jouable qui concessionne ; jeu strictement 2 joueurs |
| 800.1c | NON | Pas de concession hors chaîne ; `game_over` seulement par mort/decked |
| 800.1d | NON | Pas de persistance entre parties ; `side_deck_swap.gd` agit sur les listes de deck |
| 800.1e | NON | Pas de réparation d'unicité différée après mulligan |
| 800.2 | NON | « Through the Dark Portal » absent ; aucune récompense « RFG + deck de 10 » |
| 800.2a | NON | Pas de scénario « side deck devient le deck » par récompense |
| 800.2b | NON | Pas de construction « depuis la collection » en cours de partie |
| 800.2c | NON | Pas de mélange d'un « nouveau deck » par récompense |
| 800.3 | NON | Katrana/Onyxia absents ; aucun statut « Raid » |
| 800.3a | NON | Aucune des étapes (RFG, Onyxia, deck Lair, mulligan, skip draw) implémentée |
| 801.1 | NON | Règle procédurale/tournoi |
| 801.2 | NON | Règle procédurale (OCR officiel) ; le moteur lit son propre CSV |
| 801.3 | NON | Règle procédurale (URL d'archive) |
| 802.1 | PARTIEL | `turn_manager.gd@_enter_mulligan` : premier joueur d'abord ; pas de moteur général des choix simultanés |
| 802.2 | PARTIEL | `defer_packets`/`_apply_packet_group` : packets groupés en séquence ; ordre fixé par l'appelant |
| 803.1 | NON | Aucune détection de boucles de jeu |
| 803.2 | NON | Pas de choix d'un nombre X pour une boucle d'actions |
| 803.3 | NON | Pas de mécanisme « boucle > 1 million » |
| 803.4 | NON | Pas d'action « casse-boucle » |
| 803.5 | NON | `game_drawn` existe pour la défaite simultanée (102.1a), jamais pour une boucle irréductible |

---

## Synthèse

Compteurs calculés le 2026-12-21 à partir des tableaux ci-dessus (441 règles).

| Sections | OUI | PARTIEL | NON | Total |
|---|---|---|---|---|
| 100–104 · Deck, début de partie, victoire | 6 | 11 | 6 | 23 |
| 200–206 · Parties d'une carte, coût, type, traits | 13 | 8 | 8 | 29 |
| 300–306 · Types de cartes | 21 | 2 | 21 | 44 |
| 400–408 · Concepts de jeu : attachements à packets | 29 | 16 | 29 | 74 |
| 409–415 · Priorité, ressources, création, unicité, zones | 51 | 5 | 11 | 67 |
| 500–603 · Séquence de tour et combat | 33 | 6 | 8 | 47 |
| 700–709 · Pouvoirs, coûts, cibles, annonce, résolution | 40 | 11 | 14 | 65 |
| 710–719 · Entrée en jeu, durée, remplacement, prévention, timing | 29 | 15 | 26 | 70 |
| 800–803 · Cartes spéciales, procédures, simultanéité, boucles | 0 | 2 | 20 | 22 |
| **Total** | **222** | **76** | **143** | **441** |

Lecture : **50 %** des règles sont intégralement traduites (OUI), **17 %** partiellement
(PARTIEL), **32 %** sans traduction dans `game_logic/` (NON).

Les NON se répartissent en trois familles :

1. **Mécaniques absentes du sous-ensemble implémenté** — les plus structurantes :
   - toute la famille **copies/duplicates (402.x)** ; les armes **non Dual Wield**
     (406.3–406.5) ; **Master Hero (301.4)** ; **Mount (302.3)** ; **Golem (304.4a)** ;
     **Location (306.3)** ; l'**horodatage 718** et les **dépendances 719** (remplacés
     par un ordre d'application figé, voir `data/rules_deviations.md`) ;
   - le volet **sabotage** du combat (600.1, 601.2b, 602.2c, 603.1) ;
   - miroir de disruption/règles de **tour (500.3–500.6)**, **Inspire (501.1b)**,
     **concession (102.1b, 800.1)**, cartes spéciales **Hearthstone / Dark Portal /
     Onyxia (800.2–800.3)**.
2. **Mécaniques génériques ponctuelles** non couvertes par le moteur de recettes
   (retarget 706.2, cibles aléatoires 706.5, « next » 703.1a, immunité 405.5,
   « smash » 405.8, échange de contrôle 415.8e) — aucune carte du pool ne les exige.
3. **Règles procédurales** par nature (tournoi, OCR officiel, confidentialité
   visuelle, gestes physiques de coupe/mélange, sort simultané d'un deck) :
   codées `NON` car hors du périmètre moteur, mais comprendre 800.1—803. Les plus
   visibles : 801.x, 803.x, 415.3c/415.3e/415.4a, 415.8c, la partie « gestures » de
   415.3a/415.3b/413.2, et le tirage du premier joueur (101.1).

Le document est maintenu à la main ; chaque ligne du tableau liste la preuve
(`fichier.gd@symbole` ou champ d'état) utilisée pour le statut.
