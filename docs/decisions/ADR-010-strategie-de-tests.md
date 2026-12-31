# ADR-010 — Stratégie de tests : code et plateforme, avec Pester
**Statut :** accepté · **Date :** 2026-12-31

## Contexte
La plateforme est décrite et contrôlée par des scripts : `Test-KerlabHost.ps1`, `Set-KerlabNetwork.ps1`, `New-KerlabVM.ps1` et `Test-KerlabOperations.ps1`. Ils détectent un écart de l'hôte ou des VM, mais rien ne contrôle les scripts eux-mêmes. Une protection supprimée par erreur, par exemple le refus d'une adresse IP en double, passerait inaperçue tant que l'inventaire est correct.

Contraintes :
- les scripts s'exécutent sous Windows PowerShell 5.1 et PowerShell 7.6 ([ADR-003](ADR-003-scripts-powershell.md)) ;
- Windows fournit Pester 3.4.0, dont la syntaxe est incompatible avec les versions actuelles ;
- l'hôte sert aussi à d'autres usages : les VM ne sont pas toujours démarrées.

## Options envisagées
1. **Script de validation unique, sans outil de test.**
   - Avantage : aucune dépendance.
   - Inconvénients : affichage, sélection et bilan à réécrire ; pas de format reconnu par une chaîne d'intégration continue.
2. **Pester, une seule série de tests.**
   - Avantage : outil standard de PowerShell.
   - Inconvénient : vérifier une modification de script exigerait l'hôte, une session élevée et des VM démarrées.
3. **Pester, deux familles séparées.**
   - Avantage : le code se teste partout en quelques secondes, la plateforme se teste à la demande.
   - Inconvénient : deux commandes à connaître, d'où un point d'entrée commun.

## Décision
**Option 3, avec Pester 6.3.0.**

| Famille | Question posée | Besoins | Contenu |
|---|---|---|---|
| Code | Les scripts et l'inventaire sont-ils corrects ? | aucun | inventaires fabriqués avec une seule erreur, inventaire réel, syntaxe, encodage, fins de ligne |
| Plateforme (étiquette `Platform`) | L'hôte et les VM en service sont-ils conformes ? | session élevée, VM démarrées | les quatre contrôles existants, puis pulsation et adresse de chaque VM |

- **Point d'entrée unique :** `tests/Invoke-KerlabTest.ps1`, avec `-Scope Code` (par défaut), `Platform` ou `All`. Codes de sortie : `0` réussite, `1` échec, `2` tests impossibles.
- **Version fixée** dans les tests : un résultat ne dépend pas du poste. Pester 6 couvre PowerShell 5.1 et 7.4 ou plus ; la branche 5 ne reçoit plus que des correctifs.
- **Installation pour tous les utilisateurs** (`Program Files`), modifiable seulement avec élévation : du code exécuté en administrateur ne vient pas d'un dossier modifiable sans élévation. L'option `-SkipPublisherCheck` est nécessaire sous 5.1 ; la signature du module est donc vérifiée après l'installation (`Get-AuthenticodeSignature`).
- **Règles d'écriture :**
  - un test de protection fournit le cas à refuser ; des données correctes ne prouvent pas que la protection existe ;
  - un test est accepté après avoir été vu en échec sur une erreur provoquée ;
  - un test de la plateforme ne modifie rien ;
  - un contrôle qui ne renvoie aucun résultat est un échec.

## Conséquences
- **Positives :**
  - une régression d'un script ou une erreur de l'inventaire est vue avant tout déploiement ;
  - une commande donne l'état complet de la plateforme, avec un code exploitable par un planificateur ou une supervision ;
  - une VM ajoutée à l'inventaire ou un script ajouté au dépôt est testé sans modifier les tests.
- **Négatives et risques acceptés :**
  - une dépendance à installer et à mettre à jour ;
  - les tests du code chargent les fonctions du script sans exécuter son programme principal : la création complète d'une VM reste prouvée par un déploiement réel ;
  - les tests de la plateforme échouent si les VM sont éteintes, ce qui est le comportement voulu ;
  - les tests de l'hôte, du réseau et de l'exploitation n'ont pas été vus en échec sous Pester en v1 ; la détection d'un écart a été vérifiée sur les scripts qu'ils appellent ;
  - les tests sont lancés à la main.
- **Ce qu'il faudra réévaluer, et quand :**
  - au projet d'automatisation : tests du code et analyse statique (PSScriptAnalyzer) à chaque modification, en intégration continue ;
  - à la supervision : exécution planifiée des tests de la plateforme.
