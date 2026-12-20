# Audit des tests — `game_logic/tests/` (WoW TCG, Godot 4.x)

Audit de la suite de tests de la couche de règles, conduit le 20/12/2026 en
lecture intégrale des 5 fichiers (52 283 lignes) + analyse statique automatisée
(découverte des `_test_*`, comptage d'assertions, vérification de la complétude
du tableau de `test_scenarios`). Complément de
`docs/game-logic-code-review.md` (section 3.5), qui excluait les tests de la
revue détaillée.

## 1. Cartographie

| Fichier | Lignes | Harnais | Tests | Assertions | Sortie (quit) |
|---|---|---|---|---|---|
| `test_primitives.gd` | 575 | `extends Node` | 24 `_test_` | 139 (ok/eq) | `quit()` **sans code** (l.47) |
| `test_stack.gd` | 227 | `extends Node` | 7 `_test_` | 48 (ok/eq) | `quit()` **sans code** (l.29) |
| `test_scenarios.gd` | 48 155 | `extends Node` | 773 `_test_` | 5 984 (ok/eq/_check) | `quit()` **sans code** (l.806) |
| `test_deck_manager.gd` | 3 079 | `extends Node` | 89 `_test_` | 756 (_check) | `quit(0/1)` (l.107) ✓ |
| `sim_ai_vs_ai.gd` | 247 | `extends SceneTree` | 0 (40 parties simulées) | 0 | `quit(1/0)` (l.34) ✓ |

Total : **~6 927 assertions**, ~900 tests déclarés, aucun `should`/assertion
maison externe (pas de GUT/WAT).

## 2. Ce qui est bien fait

1. **Découverte des tests fiable dans `test_scenarios`** : les 773 scénarios
   sont tous listés dans le tableau `Array[Callable]` du `_ready` (l.22-795) —
   vérifié par script : **773/773 listées, 0 définie non exécutée, 0 exécutée
   non définie**. Un scénario oublié ne passe donc pas inaperçu *a priori*.
2. **Isolation des scénarios** : chaque `_test_*` construit son `GameState` à la
   main (via `GameState.create_new` / `MockDB`) puis drive la priorité avec
   `ScriptedAI` (`class ScriptedAI extends RefCounted`, l.2038) et deux pilotes
   `_drive` (l.2093) / `_drive_turns` (l.2164). Pas d'état global partagé entre
   scénarios.
3. **Garde anti-boucle** : `const MAX_STEPS := 200` (l.15) borne chaque `_drive`
   — un driver cassé échoue en timeout, pas en boucle infinie.
4. **Output par test bufferisé** (`_run_test`, l.822-831) : un scénario
   entièrement vert imprime une seule ligne `PASS <fn>`, un échec vide tout son
   buffer. Console courte, diagnostic précis.
5. **`sim_ai_vs_ai`** : le seul test de robustesse transverse — 40 parties AI-vs-AI
   complètes, signature de progression (`_progress_sig`, l.172) et détection de
   deadlock avec **dump d'état** (`_dump`, l.229) : tour, phase, priorité, chain,
   zones, prochaine décision AI. Très utile pour diagnostiquer un stall en
   playtest (il rejoue la boucle de décision de la scène).
6. **Valeurs attendues explicites** : les `eq()` citent la règle (409.1, 410.1,
   410.4b…) et le comportement attendu, ex. `test_stack.gd:89` « card now in
   chain zone ».

## 3. Constats

### 3.1 [Bloquant pour la CI] Codes de sortie absents dans 3 des 5 fichiers

- `test_primitives.gd:47`, `test_stack.gd:29`, `test_scenarios.gd:806` sortent
  par `get_tree().quit()` **sans argument** → exit code **toujours 0**, même
  quand `_fail > 0`. Un pipeline qui lance ces suites **validerait une suite en
  échec**.
- Seuls `test_deck_manager.gd:107` (`quit(0 if _fail == 0 else 1)`) et
  `sim_ai_vs_ai.gd:34` (`quit(1 if stalls > 0 else 0)`) renvoient un code
  exploitable.
- **Correction minimale** : uniformiser en
  `get_tree().quit(0 if _fail == 0 else 1)` dans les 3 fichiers, et `quit(1)` si
  le run n'arrive même pas au bout.

### 3.2 Aucun runner unifié, aucune CI

- Pas de script de lancement commun ni de `.github/workflows`. Le mode d'emploi
  est éditeur : « Scene > New Scene > add this script as root > Play ».
- `extends Node` + `_ready` nécessite un `SceneTree` ; seul `sim_ai_vs_ai`
  (`extends SceneTree`) est lancable directement en headless
  (`godot --headless -s sim_ai_vs_ai.gd`).
- Non exécuté ici : **Godot n'est pas installé** sur cette machine et sa
  présence n'a pas été demandée → vérifications par lecture + analyse statique
  uniquement (pas de run réel).

### 3.3 `test_scenarios.gd` : mégafichier (48 155 lignes)

- Comme `stack_resolver.gd` dans la revue code, le fichier n'est plus navigable
  ni diffable correctement : 939 fonctions, 773 scénarios. La fragmentation en
  plusieurs fichiers (ex. `scenarios/ally_power.gd`, `scenarios/combat.gd`,
  `scenarios/ai.gd`…) est un refactor mécanique sans changement de logique,
  à condition de conserver la liste unique des tests.

### 3.4 Détails mineurs

1. **`randi()` non ensemencé** (`sim_ai_vs_ai.gd:21-22`) : une partie en stall
  n'est pas reproductible à l'identique d'un run à l'autre (volontaire pour un
  stresseur, mais à noter) ; penser à un seed de debug.
2. **Hétérogénéité des mocks** : `test_deck_manager` charge les **vrais** decks
  (`db.load_all()`, `DeckManager`), `test_scenarios` utilise un `MockDB`
  interne (l.1922). Les deux couches sont donc testées avec des focales
  différentes (données réelles vs logique pure) — cohérent, à documenter.
3. **Un seul `await` réel dans les tests** (`test_scenarios.gd:805`, un
  `process_frame` avant `quit()` pour laisser l'affichage se mettre à jour) :
  négligeable, mais à supprimer si la suite passe en headless strict.

## 4. Synthèse des actions

| Priorité | Action | Réf. |
|---|---|---|
| **1** | `quit(0/1)` dans `test_primitives`, `test_stack`, `test_scenarios` | § 3.1 |
| **2** | Runner unique + exécution headless vérifiée (commande `godot --headless`) | § 3.2 — fait : `testing/run_tests.sh` |
| **3** | Découper `test_scenarios.gd` en modules | § 3.3 |
| **4** | Investiguer les deadlocks reproduits par `sim_ai_vs_ai` (driver vs resolver) | § 5.2 |
| **5** | Sortir les checks d'art de `test_deck_manager` (dépendance git-ignorée) ou conditionner | § 5.1 |
| **6** | Seed RNG debug dans `sim_ai_vs_ai` | § 3.4.1 |

## 5. Exécution réelle (Godot 4.7.2, flatpak, headless — 20/12/2026)

Rendu possible par `testing/run_tests.sh` (détection du flatpak/binaire, run des
5 suites, agrégation des codes de sortie, ceinture grep). Résultat factuel du
run complet :

| Suite | Résultat | Analyse |
|---|---|---|
| `test_deck_manager` | **1116 passed / 8 FAIL** | les 8 échecs sont **tous des checks d'art** (`assets/cards/tokens/*.jpg`) — `assets/cards/` est **git-ignoré** (3,5 Go régénérés par `tools/slice_cards.py`) → faux négatifs d'environnement, **pas un bug de logique** |
| `test_primitives` | 150 / 0 | ✓ |
| `test_scenarios` | 5948 / 0 | ✓ — **nota variance** : 5941 au run précédent → 7 assertions de plus (nondéterminisme à tracer, cf. § 3.4.1) |
| `test_stack` | 46 / 0 | ✓ |
| `sim_ai_vs_ai` | **FAIL — STALL** | **deadlock(s) réel(s) reproduit(s)** — voir § 5.2 |

### 5.1 Piège d'environnement révélé : cache `class_name`

Premier run en échec : `test_deck_manager` ne démarrait pas, Godot restait lancé
sans jamais `quit()`. Cause : `.godot/` est git-ignoré → cache
`global_script_class_cache.cfg` vide → `class_name` non résolus (`SideDeckSwapper`,
`DeckVariation`…) → parse error → `_ready` jamais exécuté. **Correctif** intégré
au script : `godot --headless --path . --import` avant tout run. À retenir pour
toute CI sur clone frais.

### 5.2 Deadlocks détectés (à investiguer — trouvaille de l'audit)

`sim_ai_vs_ai` (40 parties, seuil 200 ticks sans progression) a reproduit des
stalls dès les premières parties, sur plusieurs sessions et paires de decks :

- `alliance_mage_litori_frostburn` vs `alliance_hunter_elendril` — **phase
  action**, tour 4, `GenericAI.decide_action → null (pass)` indéfiniment ;
- `alliance_hunter_elendril` vs `alliance_hunter_elendril` — **phase ready**,
  tour 5 ;
- `alliance_rogue_timmo_shadestep` vs `alliance_warlock_dizdemona` — phase
  action, tour 19, mains vides ;
- `alliance_hunter_elendril` vs `horde_warrior_gorebelly` (session suivante).

Le driver (inspiré de la boucle de décision de la scène de playtest) fait
progresser la partie via `pass_priority`/`submit_action` et `advance_phase` à la
fermeture de fenêtre : un stall signifie **l'IA passe sans que la phase
avance**, état sans issue apparente du point de vue de la boucle. À
rapprocher des « mandatory choices » gérés en amont (mulligan, enter-play,
protect point…) : c'est soit un trou du driver, soit une vraie boucle sans issue
du resolver. À trancher par debug ciblé (dump d'état déjà fourni par `_dump`).

## 6. Verdict

La **cohérence de la découverte** (773/773) et l'isolation des scénarios sont
exemplaires ; la couverture déclarée est énorme, et **l'exécution headless
réelle valide 4 des 5 suites** (dont les 48 155 lignes de scénarios). Le défaut
réel est **opérationnel** : sans code de sortie sur les 3 grosses suites, un
échec n'était détectable ni en CI ni en script — ce que `testing/run_tests.sh`
compense par la ceinture grep et que l'uniformisation `quit(0/1)` réglera à la
source (jalons R1/R2 de `docs/network-multiplayer-plan.md`). S'ajoutent deux
constats d'exécution : la dépendance d'art git-ignorée de `test_deck_manager`
(§ 5.1-5.2) et les deadlocks reproduits de `sim_ai_vs_ai` (§ 5.2).
