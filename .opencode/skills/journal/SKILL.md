---
name: Journal
description: Crée ou met à jour le fichier local Journal.md avec un résumé des principales modifications récentes apportées au projet. À utiliser quand l'utilisateur demande de journaliser, consigner ou résumer les changements récents.
---

# Journal des modifications

## Objectif
Maintenir un fichier `Journal.md` à la racine du projet (`./Journal.md`) qui consigne les principales modifications apportées au projet.

## Quand l'utiliser
- L'utilisateur demande de mettre à jour le journal, consigner les changements, ou résumer les modifications récentes.
- Après un lot de modifications significatives, si l'utilisateur le demande.

## Workflow
1. **Identifier les changements récents**
   - Vérifier l'état du dépôt si disponible : `git status`, `git diff --stat`, `git log --oneline -n 10`. Ne pas échouer si `git` n'est pas disponible.
   - En complément (ou à défaut) : inspecter les fichiers récemment modifiés et le contexte de la conversation en cours.
   - Ne retenir que les changements réellement constatés (faits), pas des hypothèses.

2. **Lire l'existant**
   - Lire `./Journal.md` s'il existe. Préserver l'historique existant.
   - S'il n'existe pas, le créer.

3. **Rédiger la mise à jour**
   - Ajouter une entrée datée (date du jour, format `YYYY-MM-DD`) en tête du journal (ordre antichronologique), sans supprimer les entrées précédentes.
   - Résumer uniquement les **modifications principales** : quoi a changé, où (fichiers/dossiers clés), et l'impact.
   - Regrouper par thème quand c'est utile (moteur, UI, données, tests, documentation, outillage, etc.).
   - Être concret et concis ; citer les chemins de fichiers pertinents.
   - Si un point est incertain, le signaler explicitement.

4. **Écrire le fichier**
   - Créer ou mettre à jour `./Journal.md`.
   - Ne pas modifier d'autres fichiers.

## Format recommandé

    # Journal du projet

    ## 2026-12-18
    ### Tests
    - ...

    ### Documentation
    - ...

## Règles
- Ne consigner que les changements principaux (pas le bruit : fichiers générés `.godot/`, imports automatiques, temporaires) sauf pertinence.
- Préserver le contenu historique du journal.
- Langue : français (sauf noms de fichiers, identifiants et code).
- Ne pas inventer de changements.