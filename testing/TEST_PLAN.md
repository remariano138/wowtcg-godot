# Plan de test — WoW TCG (Godot 4.7)

Ce document décrit comment tester le projet, ce qui est couvert, et la baseline observée.
Il s'appuie sur les tests présents dans le dépôt (aucun framework externe).

## 1. Portée

- Moteur de règles / état de jeu (`game_logic/`) : primitives, pile/priorité, résolution, scénarios de cartes, IA, decks.
- Données (`data/`, `decks/`) : chargement CSV, validation des decks livrés, recettes/flags de cartes.
- UI/renderer (`renderer/`) : smoke tests manuels/visuels (scènes `testing/playtest/*`) — non automatisés en CI ici.
- Hors portée de l'automatisation actuelle : rendu pixel-perfect, audio, ergonomie.

## 2. Prérequis / environnement

- Godot **4.7.x Standard** (GDScript, pas Mono). Le projet déclare `config/features=PackedStringArray("4.7", ...)` dans `project.godot`.
- Aucun binaire `godot` système requis si lancé via Flatpak.
- OS de référence constaté : Linux x86_64.

Installation vérifiée (Flatpak) :

```bash
flatpak install flathub org.godotengine.Godot
flatpak run org.godotengine.Godot --version
# -> 4.7.2.stable.flathub.ed1daf0bf
```

> Note : la scène principale a été corrigée pour pointer vers `res://playtest.tscn` (l'ancienne référence `res://scenes/boards/DuelTable.tscn` visait un dossier absent du dépôt). Les tests ci-dessous se lancent aussi en ciblant directement leur scène/script.

## 3. Comment lancer les tests

Depuis la racine du projet (`/run/media/remi/DATA/wowtcg-godot`). Le flag `--filesystem=...` donne au sandbox Flatpak l'accès au dépôt.

### 3.1 Suite headless (recommandée)

```bash
# Primitives (état + fonctions de règles de base)
flatpak run --filesystem=/run/media/remi/DATA/wowtcg-godot org.godotengine.Godot \
  --headless --path /run/media/remi/DATA/wowtcg-godot res://testing/headless/test_primitives.tscn

# Pile / priorité (Phase 4)
flatpak run --filesystem=/run/media/remi/DATA/wowtcg-godot org.godotengine.Godot \
  --headless --path /run/media/remi/DATA/wowtcg-godot res://testing/headless/test_stack.tscn

# Scénarios moteur (cartes, combat, IA, triggers) — la plus large
flatpak run --filesystem=/run/media/remi/DATA/wowtcg-godot org.godotengine.Godot \
  --headless --path /run/media/remi/DATA/wowtcg-godot res://testing/headless/test_scenarios.tscn

# Deck manager / données / recettes / tokens
flatpak run --filesystem=/run/media/remi/DATA/wowtcg-godot org.godotengine.Godot \
  --headless --path /run/media/remi/DATA/wowtcg-godot res://testing/headless/test_deck_manager.tscn
```

Critère de succès : la sortie se termine par `ALL TESTS PASSED ✓` (ou `=== X passed, 0 failed ===`) et le processus sort avec code 0.

### 3.2 Reproducteur de stalls IA vs IA (headless, script)

```bash
flatpak run --filesystem=/run/media/remi/DATA/wowtcg-godot org.godotengine.Godot \
  --headless --path /run/media/remi/DATA/wowtcg-godot --script res://testing/headless/sim_ai_vs_ai.gd
```

- Simule jusqu'à 40 parties IA vs IA aléatoires (decks pris dans `DeckManager`).
- Détecte un deadlock si ~200 ticks sans progression d'état.
- **Sort avec code 1** dès qu'un stall est reproduit (et affiche un dump d'état). Ce n'est pas une suite "verte/rouge" classique mais un outil de repro/régression des blocages.

### 3.3 Tests visuels / manuels (éditeur Godot)

Ouvrir le projet dans l'éditeur puis lancer la scène voulue :

- `testing/playtest/playtest.gd` (scène associée au playtest) — partie jouable, hotseat/IA.
- `testing/playtest/specific_playtest.gd` / `specific_playtest.tscn` — outil de
  repro ponctuel : reconstruit une situation précise pour la déboguer (à ce jour
  une fenêtre d'attaque où le seul coup légal est le pouvoir d'Elder Moorf).

Ces tests valident l'intégration renderer + input + moteur ; le verdict est visuel/manuel.

## 4. Inventaire des tests

| Fichier | Type | Cible | Lancement |
|---|---|---|---|
| `testing/headless/test_primitives.gd` (+ `.tscn`) | headless, assertions | État/primitives (`CardDef`, `CardInstance`, buffs, zones, dégâts/soin, destruction, défausse, garde-fous hors-jeu, sérialisation) | scène `.tscn` |
| `testing/headless/test_stack.gd` (+ `.tscn`) | headless, assertions | Pile/priorité : submit, passes consécutifs, interrupts, fizzle, rejet mauvaise priorité, fermeture de fenêtre, sérialisation `PendingAction` | scène `.tscn` |
| `testing/headless/test_scenarios.gd` (+ `.tscn`) | headless, scénarios | Règles bout-en-bout via `StackResolver`/`TurnManager` avec `ScriptedAI` : combat, protecteurs, ciblage, triggers entrée/fin/attaque, équipements, formes, pouvoirs héros, cartes spécifiques (gros volume) | scène `.tscn` |
| `testing/headless/test_deck_manager.gd` (+ `.tscn`) | headless, assertions | Chargement/validation/autorisation des decks, expansion runtime, roundtrip, side deck & swap, variations, profils IA, tokens CSV, flags de forme, recettes de cartes (données ↔ règles) | scène `.tscn` |
| `testing/headless/sim_ai_vs_ai.gd` | headless, repro | Stalls/deadlocks en parties IA vs IA (boucle de décision GenericAI) | `--script` |
| `testing/playtest/playtest.gd`, `specific_playtest.gd` | manuel/visuel | Playtest intégré (moteur + UI) | éditeur |

## 5. Couverture par couche

| Couche | Couverture actuelle | Nature |
|---|---|---|
| Modèle d'état (zones, cartes, buffs, compteurs) | Bonne | automatisée (`test_primitives`) |
| Primitives de règles (dégâts, heal, destroy, discard, exhaust/ready) | Bonne | automatisée (`test_primitives`) |
| Pile de chaîne / priorité / fizzle / fenêtres | Bonne (cas cœur) | automatisée (`test_stack`) |
| Résolution de tours & fenêtres de combat | Bonne sur scénarios ciblés | automatisée (`test_scenarios`) |
| Cartes & mots-clés spécifiques (recettes CSV → comportement) | Large (régression par carte) | automatisée (`test_scenarios`, `test_deck_manager`) |
| Decks (structure, légalité, side/swap, variations) | Bonne | automatisée (`test_deck_manager`) |
| IA (décisions, valeurs, cas réactifs) | Partielle (scénarios) + repro stalls | automatisée (`test_scenarios`, `sim_ai_vs_ai`) |
| Données assets (art tokens importé) | Vérifiée (présence/import) | automatisée (`test_deck_manager`) |
| Rendu / input / layout / hotseat | Fumée manuelle | manuel (`testing/playtest`) |
| Perf / charge | Non couvert | — |

## 6. Baseline observée (2026-12-18, Godot 4.7.2 flatpak)

Exécution headless sur ce dépôt, workspace `/run/media/remi/DATA/wowtcg-godot` :

| Suite | Résultat | Détail |
|---|---|---|
| `test_primitives.tscn` | PASS | 150 passed, 0 failed |
| `test_stack.tscn` | PASS | 46 passed, 0 failed |
| `test_scenarios.tscn` | PASS | 5948 passed, 0 failed |
| `test_deck_manager.tscn` | **FAIL (données/assets)** | 1116 passed, 8 failed |
| `sim_ai_vs_ai.gd` | **STALLS repro** | 3 parties, 3 deadlocks détectés (exit 1) |

Détail des échecs `test_deck_manager` (tous asset-only, pas de logique) :
- `token_mechanical_dragonling` — `assets/cards/tokens/mechanical_dragonling.jpg` manquant / non importé
- `token_tooga` — `assets/cards/tokens/tooga.jpg` manquant / non importé
- `token_mechanical_yeti` — `assets/cards/tokens/mechanical_yeti.jpg` manquant / non importé
- `token_dwarf_warrior` — `assets/cards/tokens/dwarf_warrior.jpg` manquant / non importé

Détail `sim_ai_vs_ai` : deadlocks « 201 ticks without progress » (les deux `GenericAI` renvoient `pass` en phase action avec une chaîne vide) — à investiguer séparément (logique IA/état de jeu), non bloquant pour les suites d'assertions.

## 7. Problèmes connus (impact test)

- ~~**Scène principale manquante**~~ — corrigé le 2026-12-19 dans `59f0a32` : `project.godot` pointe vers `res://playtest.tscn`. Attention, une modification non commitée de `project.godot` repointe encore vers `res://scenes/boards/DuelTable.tscn`, chemin inexistant ; ne pas la committer.
- **Assets tokens manquants** : 4 images de tokens absentes → 8 échecs `test_deck_manager`.
- **Stalls IA vs IA** : `sim_ai_vs_ai.gd` reproduit des deadlocks (les deux IA passent indéfiniment). À traiter comme bug de décision/état, pas comme un flaky test.

## 8. Ajouter / maintenir des tests

- Placer les nouveaux tests moteur dans `testing/headless/` (un `*.gd` + une scène `.tscn` racine `Node` qui pointe dessus, avec `get_tree().quit()` en fin de `_ready()`).
- Modèle d'assertion : compteurs `_pass/_fail` + helpers `ok(cond, name)` / `eq(a,b,name)` qui impriment `PASS/FAIL` (voir `test_primitives.gd` / `test_stack.gd`).
- Les scénarios de règles complètes suivent le pattern `test_scenarios.gd` (state construit à la main, `ScriptedAI`/pilotage du `StackResolver`, assertions sur l'état final).
- Pour un test exécutable en `--script` (sans scène), étendre `SceneTree` et utiliser `_init()` + `quit()` (voir `sim_ai_vs_ai.gd`).
- Toute nouvelle mécanique de carte : ajouter un scénario de régression (comportement) ET, si elle porte une recette/flag de données, une vérification de recette (pattern `test_deck_manager.gd`).
- Garder les tests déterministes (pas de dépendance réseau, pas d'asset optionnel non versionné sans le signaler).

## 9. Commande rapide (tout sauf repro stalls)

```bash
cd /run/media/remi/DATA/wowtcg-godot
for t in test_primitives.tscn test_stack.tscn test_scenarios.tscn test_deck_manager.tscn; do
  echo "=== $t ==="
  flatpak run --filesystem=/run/media/remi/DATA/wowtcg-godot org.godotengine.Godot \
    --headless --path /run/media/remi/DATA/wowtcg-godot "res://testing/headless/$t" 2>&1 | tail -5
done
```

Le code de sortie de chaque run confirme le statut ; la ligne `Results`/`ALL TESTS PASSED` donne le détail.