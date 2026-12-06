# ADR-003 — Version cible et encodage des scripts PowerShell
**Statut :** accepté · **Date :** 2026-12-06

## Contexte
Les scripts du dépôt administrent l'hôte Hyper-V, puis, dans les projets suivants, des serveurs Windows Server 2025, notamment en installation Core, où ils sont exécutés par PowerShell Direct ou à distance.

Deux moteurs PowerShell coexistent sous Windows :

| | Windows PowerShell 5.1 | PowerShell 7 |
|---|---|---|
| Exécutable | `powershell.exe` | `pwsh.exe` |
| Présence | intégré à Windows 11 et à Windows Server 2025, Core compris | à installer et à maintenir sur chaque machine |
| Cycle de vie | lié à celui de Windows | branche LTS (Long Term Support) 7.6, supportée jusqu'au 14 novembre 2028 |

Le dépôt est rédigé en français : les messages et les commentaires contiennent des caractères accentués. Or :
- VS Code, Git et PowerShell 7 utilisent par défaut l'UTF-8 **sans** BOM (Byte Order Mark) ;
- Windows PowerShell 5.1 lit un fichier sans BOM dans l'encodage ANSI (page de code 1252) : un « é » enregistré en UTF-8 est alors lu comme « Ã© », ce qui altère les messages et peut fausser des comparaisons de chaînes ou des chemins.

## Options envisagées
1. **PowerShell 7 seul, fichiers en UTF-8 sans BOM** : langage moderne et encodage identique à celui des outils. Mais PowerShell 7 devient une dépendance à installer et à mettre à jour sur chaque serveur, contrôleurs de domaine compris.
2. **Code compatible Windows PowerShell 5.1 et PowerShell 7.6, fichiers en UTF-8 avec BOM** : exécution sur tout Windows sans installation préalable ; le BOM garantit une lecture correcte par les deux moteurs. On renonce en contrepartie aux fonctions propres à PowerShell 7 (opérateur ternaire, `??`, `ForEach-Object -Parallel`).
3. **Scripts limités à l'ASCII** : le problème d'encodage disparaît, mais c'est contraire à la rédaction en français du dépôt.

## Décision
**Option 2 :**
- le code est écrit pour **Windows PowerShell 5.1** et reste **compatible avec PowerShell 7.6 LTS** ;
- les fichiers `.ps1`, `.psm1` et `.psd1` sont enregistrés en **UTF-8 avec BOM**, avec des fins de ligne CRLF (déjà imposées par `.gitattributes`) ;
- la règle est appliquée automatiquement à deux niveaux :
  - `.editorconfig`, à la racine du dépôt : le standard reconnu par la plupart des éditeurs (encodage, fins de ligne, indentation) ;
  - `.vscode/settings.json`, versionné : le réglage natif de VS Code (`files.encoding` = `utf8bom` pour PowerShell), car l'extension EditorConfig de VS Code n'applique pas l'encodage de manière fiable. Ce réglage ne s'applique que lorsque le dépôt est ouvert comme dossier de travail ;
- les scripts de validation sont exécutés sous les deux moteurs.

**Raison principale :** Windows PowerShell 5.1 est présent sur tous les serveurs Windows tels qu'ils sont livrés. Les scripts s'exécutent donc partout, sans dépendance supplémentaire à déployer et à maintenir.

## Conséquences
- **Positives :**
  - exécution possible sur tout Windows Server 2025, y compris en Core, sans prérequis ;
  - affichage correct des messages en français avec les deux moteurs ;
  - encodage appliqué par l'éditeur, sans vigilance manuelle (vérifié : un nouveau `.ps1` commence par les octets `EF BB BF`).
- **Négatives et risques acceptés :**
  - le langage est limité aux fonctions de la version 5.1 ;
  - le BOM peut gêner certains outils Unix, sans conséquence pour des scripts exécutés sous Windows ;
  - le respect de la règle n'est pas encore contrôlé automatiquement à chaque commit.
- **Ce qu'il faudra réévaluer, et quand :**
  - ajout d'une analyse PSScriptAnalyzer dans une chaîne d'intégration continue (projet `ansible-infrastructure`, v2) ;
  - passage à PowerShell 7 comme cible si Windows Server l'intègre nativement ;
  - fin du support de PowerShell 7.6 (novembre 2028) : choix de la branche LTS suivante.
