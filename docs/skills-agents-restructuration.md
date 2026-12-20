# Restructuration de `skills/AGENTS.md` — synthèse

Document de synthèse sur le diagnostic et la restructuration réalisée du guide
`skills/AGENTS.md` (dépôt imbriqué `@vl4dt/godot-skills`, présent dans
`skills/` de ce dossier).

## 1. Diagnostic

`skills/AGENTS.md` (220 lignes) mélangeait quatre publics sans séparation :

| Lignes | Bloc | Public réel |
|---|---|---|
| 1–120 | Fonctionnement des skills, installation et config MCP par agent | Utilisateur qui installe le paquet ailleurs |
| 122–135 | Extensions `agents/` (`claude-code.yaml`, `openai.yaml`, …) | Contributeur (auteur de skill) |
| 137–172 | Dépannage, compatibilité de versions, tests croisés, issues | Utilisateur + contributeur |
| 174–220 | Beads + Session Completion | Agent qui développe ce dépôt |

Problèmes relevés :

- **Doublons** : installation par agent et config MCP déjà présentes dans
  `README.md` ; tests par agent dans `docs/cross-agent-testing.md` ; bloc
  Beads/Session Completion copié à l'identique dans `CLAUDE.md`.
- **Inexactitudes** : exemples de fichiers `codex.yaml` / `pi-agent.yaml`
  alors que le dépôt ne contient que `claude-code.yaml` et `openai.yaml`
  (22 skills × 2) ; version `0.1.0` annoncée alors que `package.json` est en
  `1.0.0` ; « Phase 2 » pour le MCP alors que le paquet est livré v1.0.0 ;
  aucune mention des commandes de vérification réelles (`scripts/verify.sh`,
  `validate-skills.sh`, `lint-skills.sh`, `check-agent-extensions.sh`).
- **Rôle du fichier** : `AGENTS.md` servait de guide d'utilisation externe,
  d'où la redondance avec `README.md`.

## 2. Restructuration

Principe retenu :

1. `AGENTS.md` = guide de travail **dans ce dépôt** (court, canonique).
2. Contenu d'utilisation (install, MCP, dépannage) → `docs/usage.md`,
   référencé depuis `README.md`, sans duplication.
3. Contenu contributeur → `docs/contributing.md`, `docs/cross-agent-testing.md`.
4. Bloc Beads + Session Completion : une seule copie, dans `AGENTS.md` ;
   `CLAUDE.md` devient un simple pointeur `@AGENTS.md`.

Répartition du contenu :

| Bloc d'origine | Destination |
|---|---|
| Fonctionnement des skills, installation par agent | `docs/usage.md` |
| Config MCP par agent | `docs/usage.md` (+ `mcp-bridge/README.md`) |
| Extensions `agents/` | `AGENTS.md` § Skill authoring rules, `docs/usage.md` |
| Dépannage / description | `docs/usage.md` |
| Compatibilité de versions | `docs/usage.md` |
| Tests croisés / reporting | `docs/usage.md` → `docs/cross-agent-testing.md` |
| Beads + Session Completion | `AGENTS.md` (copie unique) |

Squelette cible d'`AGENTS.md` : carte du dépôt (`skills/`, `docs/`,
`scripts/`, `mcp-bridge/`, `examples/`, CI), quality gates, règles d'écriture
d'un skill, table « Where details live », puis bloc Beads/Session Completion.

## 3. Modifications réalisées localement

Dans `skills/` (dépôt `@vl4dt/godot-skills`), commit local `f8c87df` :

- `AGENTS.md` : réécrit en guide de travail dans le dépôt (147 lignes),
  avec les commandes de vérification réelles et le contrat d'écriture des
  skills ;
- `docs/usage.md` : nouveau guide d'utilisation cross-agent (208 lignes) ;
- `CLAUDE.md` : réduit à un pointeur `@AGENTS.md` (6 lignes) ;
- `README.md` : renvoi vers `docs/usage.md`, arborescence mise à jour ;
- `CONTEXT.md` : arborescence mise à jour.

Vérifications : `scripts/validate-skills.sh` → 91/91 checks OK ;
`scripts/verify.sh` → 35 passés / 23 échecs, identique au baseline avant
modification (échecs préexistants : dossiers `references/` manquants,
`lint-skills.sh`, `mcp dist/` non construit).

## 4. État et suites

- Le commit `f8c87df` est local dans `skills/`, en avance de 1 sur
  `origin/main` (`vl4dt/godot-skills`).
- Le push vers `vl4dt/godot-skills` a été refusé : `JMarianoIFSTTAR` n'a pas
  de droit d'écriture sur ce dépôt.
- Suites possibles dans `skills/` : actualiser `docs/cross-agent-testing.md`
  (compteurs obsolètes « 7 skills / 14 fichiers »), la table des skills de
  `README.md` (13 listés sur 22) et `CONTEXT.md` (12 skills, v0.1.0).
