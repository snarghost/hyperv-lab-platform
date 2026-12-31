# ADR-001 — Emplacement du dépôt et exécution des scripts PowerShell sous Windows
**Statut :** accepté · **Date :** 2026-11-30

## Contexte
La plateforme est administrée depuis un poste Windows 11 Pro qui héberge Hyper-V. Les scripts du dépôt utilisent le module PowerShell Hyper-V et s'exécutent dans une session PowerShell élevée, sous Windows.

Sur ce même poste, les autres dépôts du SI (système d'information) de Kerlab sont gérés depuis WSL2 (Windows Subsystem for Linux), avec le Git de Linux.

**Exigences :**
- exécuter les scripts sans affaiblir la stratégie d'exécution PowerShell, fixée à `RemoteSigned` pour l'utilisateur et pour la machine ;
- disposer d'une seule source de vérité pour le code ;
- ne pas dépendre de WSL pour les opérations sur Hyper-V.

**Constat mesuré :** un script placé dans WSL et lancé via le chemin `\\wsl.localhost\…` est refusé par PowerShell. Windows considère ce chemin comme un emplacement réseau, et `RemoteSigned` exige alors une signature numérique.

## Options envisagées
1. **Dépôt dans WSL, scripts lancés via `\\wsl.localhost\…`.**
   - Avantages : une seule convention d'emplacement et un seul Git pour tous les dépôts.
   - Inconvénients : bloqué par `RemoteSigned`. Les contournements affaiblissent la sécurité : `-ExecutionPolicy Bypass` désactive le garde-fou, et l'ajout de `wsl.localhost` à la zone Intranet modifie la configuration de sécurité de l'hôte. La signature des scripts exige une PKI (Public Key Infrastructure), qui n'existe pas encore. Enfin, WSL doit être démarré pour toute opération.
2. **Dépôt sous `C:\projets\`, géré avec Git pour Windows.**
   - Avantages : le code se trouve là où il s'exécute. La stratégie d'exécution reste inchangée, l'accès aux fichiers est natif, et il n'y a aucune dépendance à WSL.
   - Inconvénients : deux environnements Git sur le poste, et une exception à l'emplacement par défaut des dépôts.
3. **Dépôt dans WSL, copié vers `C:\` avant chaque exécution.**
   - Avantages : l'emplacement par défaut est respecté.
   - Inconvénients : deux copies du code, une étape manuelle ou scriptée de plus, et un risque d'exécuter une version périmée.

## Décision
**Option 2 : le dépôt vit dans `C:\projets\hyperv-lab-platform` et se gère avec Git pour Windows.**

**Raison principale :** le code vit là où il s'exécute, ce qui permet de conserver `RemoteSigned` sans contournement.

La règle s'applique à tout dépôt dont le code s'exécute sous Windows.

## Conséquences
- **Positives :**
  - aucune modification de la stratégie d'exécution ni de la configuration de sécurité de l'hôte ;
  - les opérations sur Hyper-V ne dépendent pas de WSL ;
  - une seule copie du code.
- **Négatives et risques acceptés :**
  - deux environnements Git sur le poste : l'identité de l'auteur (nom et e-mail) doit être identique des deux côtés ;
  - les fins de ligne sont fixées par `.gitattributes` : CRLF pour les fichiers PowerShell, LF pour Markdown, JSON et YAML ;
  - depuis WSL, ce dépôt se pilote avec `git.exe -C 'C:\projets\hyperv-lab-platform'`, jamais avec le Git de Linux via `/mnt/c`.
- **À réévaluer, et quand :**
  - l'encodage des scripts (PowerShell 7, ou UTF-8 avec BOM (Byte Order Mark) pour Windows PowerShell 5.1) : avant l'écriture du premier script (décidé depuis dans l'[ADR-003](ADR-003-scripts-powershell.md)) ;
  - la signature des scripts et le passage à `AllSigned` : quand une PKI interne sera disponible (AD CS (Active Directory Certificate Services), projet `active-directory-infrastructure`).