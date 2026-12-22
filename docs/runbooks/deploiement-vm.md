# Runbook — Déploiement des VM par l'inventaire
**Périmètre :** VM Kerlab décrites dans `inventory/kerlab-vms.psd1`, Linux et Windows · **Fréquence :** à chaque nouvelle VM, à chaque modification de l'inventaire, en contrôle régulier · **Durée estimée :** 2 à 3 min pour une VM Linux, 5 à 6 min pour une VM Windows · **Impact :** aucun pour une création ; la correction de la mémoire ou des vCPU d'une VM démarrée l'arrête, seulement avec autorisation

## Objet
Créer une VM conforme à l'inventaire en une commande, contrôler la conformité des VM existantes et corriger leurs écarts, selon l'[ADR-008](../decisions/ADR-008-deploiement-par-inventaire.md).

## Prérequis
- Hôte conforme : `.\scripts\Test-KerlabHost.ps1` renvoie le code `0`.
- Réseau virtuel conforme : `.\scripts\Set-KerlabNetwork.ps1 -WhatIf` renvoie cinq fois « Aucune ».
- Images de référence présentes dans `D:\Hyper-V\Images` ([runbook des images](images-de-reference.md)).
- Session PowerShell **élevée**, à la racine du dépôt.
- VM Linux : clé SSH du lab dans le profil Windows (`%USERPROFILE%\.ssh\kerlab_ed25519` et `.pub`). Création, une fois :
  ```powershell
  ssh-keygen -t ed25519 -f "$HOME\.ssh\kerlab_ed25519" -C "adm-zz@kerlab"
  ```
- VM Windows : le mot de passe du compte `Administrator`, demandé à l'exécution.
- Script reçu par téléchargement : le relire, puis lever la marque de téléchargement (`Unblock-File`), sinon la stratégie `RemoteSigned` le bloque.

## Procédure

### 1. Déclarer la VM dans l'inventaire
Ajouter une entrée dans `VMs` ; les valeurs absentes viennent de `Defaults`.
```powershell
@{
    Name       = 'KER-FS01'
    Role       = 'Serveur de fichiers'
    Image      = 'ws2025-core'
    IPAddress  = '10.10.10.20'
    Memory     = @{ Mode = 'Static'; StartupMB = 4096 }
    DataDiskGB = 50
    ExportMaxAgeDays = 30        # 0 seulement si la VM se reconstruit sans perte
    DeployedOn = $null
    EvalExpiresOn = $null
}
```
Règles : nom `KER-<RÔLE><NN>` unique ([conventions](../conventions-nommage.md)) ; adresse unique, dans la plage des adresses fixes `.10` à `.99` du [plan d'adressage](../plan-adressage.md) ; aucun secret. `CheckpointType` vaut `Production` par défaut et `ProductionOnly` pour une base de données ; `Standard` est refusé ([ADR-009](../decisions/ADR-009-protection-des-vm.md)).

### 2. Simuler
```powershell
.\scripts\New-KerlabVM.ps1 -Name KER-FS01 -WhatIf | Format-Table -AutoSize
```
Attendu : « What If » pour la création, ligne `Existence` en `A creer`, code `1`. Un inventaire invalide est refusé avant toute comparaison (code `2`, erreurs détaillées).

### 3. Déployer
```powershell
.\scripts\New-KerlabVM.ps1 -Name KER-FS01 | Format-Table -AutoSize; $LASTEXITCODE
```
Le script copie l'image, construit la VM éteinte, injecte l'identité de l'invité, démarre la VM, puis vérifie :
- côté Hyper-V : génération, image, vCPU, type de point de contrôle, mémoire, commutateur, VLAN, protections, disque de données ;
- côté invité Windows (PowerShell Direct) : nom, région, clavier, adresse, suppression de `unattend.xml`, volume de données, licence ;
- l'adresse annoncée par l'invité à Hyper-V.

Attendu : `Créée`, toutes les lignes à `Aucun`, code `0`.

### 4. Remplir le registre
Reporter dans l'entrée de la VM la date du jour dans `DeployedOn` et, pour Windows, la date de la ligne `Registre.EvalExpiresOn` dans `EvalExpiresOn`. Valider l'inventaire par un commit. Si `ExportMaxAgeDays` est supérieur à 0, faire le premier [export](export-restauration-vm.md) dès que le serveur est configuré.

### 5. Premier accès
- Linux : `ssh -i "$HOME\.ssh\kerlab_ed25519" adm-<initiales>@<adresse>`. Comparer l'empreinte affichée à la première connexion à celle de la console de la VM avant de l'accepter.
- Windows : `Enter-PSSession -VMName <NOM-VM> -Credential Administrator` (PowerShell Direct).

### 6. Contrôler et corriger les écarts
```powershell
.\scripts\New-KerlabVM.ps1 -WhatIf | Format-Table -AutoSize     # contrôle, sans modification
.\scripts\New-KerlabVM.ps1 | Format-Table -AutoSize             # corrections à chaud
```
- Les écarts à chaud sont corrigés, puis vérifiés : colonne `Action` à `Corrigé`.
- vCPU et mémoire d'une VM démarrée : une confirmation est demandée ; sans personne pour répondre, la ligne indique `Arrêt requis (non confirmé)` et rien n'est arrêté. Dans une **fenêtre de maintenance** seulement :
  ```powershell
  .\scripts\New-KerlabVM.ps1 -Name <NOM-VM> -Force | Format-Table -AutoSize
  ```
- Un écart `Structurel` (génération, image, taille du disque de données) n'est jamais corrigé : remplacer la VM côte à côte, selon la méthode du [runbook de remplacement](remplacement-serveur-evaluation.md).

## Vérification
```powershell
.\scripts\New-KerlabVM.ps1 | Format-Table -AutoSize; $LASTEXITCODE
```
Attendu : aucune création ni correction, toutes les lignes à `Aucun`, code `0`. Codes de sortie : `0` conforme, `1` au moins un écart, `2` inventaire invalide ou échec.

## Retour arrière
Supprimer une VM déployée (ses données sont perdues : [exporter](export-restauration-vm.md) avant si besoin) :
```powershell
$vm = 'KER-FS01'
Stop-VM -Name $vm -WhatIf; Remove-VM -Name $vm -WhatIf
Stop-VM -Name $vm
Remove-VM -Name $vm -Force
Remove-Item "C:\Hyper-V\VMs\$vm" -Recurse -Force
```
Retirer ensuite son entrée de l'inventaire, ou la conserver pour la redéployer à l'identique.

## Dépannage
| Symptôme | Diagnostic | Cause probable | Résolution |
|---|---|---|---|
| `Get-Help` ou l'exécution du script : « n'a pas pu trouver » ou « n'est pas signé numériquement » | `Get-Item .\scripts\New-KerlabVM.ps1 -Stream Zone.Identifier` | Fichier téléchargé (`ZoneId=3`), bloqué par `RemoteSigned` | Relire le script, puis `Unblock-File` |
| Code `2`, « Inventaire invalide », aucune comparaison | Messages d'erreur du script | Nom, image, adresse ou mémoire incorrects ; adresse en double | Corriger l'inventaire et relancer |
| « Inventaire illisible » | `[System.Management.Automation.Language.Parser]::ParseFile(...)` sur l'inventaire | Erreur de syntaxe : entrée collée hors de `VMs = @( … )`, accolade manquante | Corriger la syntaxe à la ligne signalée |
| « commutateur virtuel … introuvable : création refusée » | `Get-VMSwitch` | Commutateur absent ou mal nommé | `.\scripts\Set-KerlabNetwork.ps1`, ou corriger `SwitchName` |
| « le dossier … existe déjà : création refusée » | `Get-ChildItem C:\Hyper-V\VMs\<NOM-VM>` | Reste d'une suppression incomplète ou VM créée hors du script | Examiner le contenu ; supprimer seulement après vérification, puis relancer |
| « création annulée, éléments créés par cette exécution supprimés » | Cause donnée dans le message | Échec avant le démarrage (image, disque, Secure Boot…) | Corriger la cause et relancer : rien n'est resté |
| « PowerShell Direct indisponible » après la création d'une VM Windows | Console de la VM (`vmconnect localhost <NOM-VM>`) | Écran du premier démarrage non traité par `unattend.xml`, mot de passe refusé par la stratégie de complexité, démarrage lent | Traiter l'écran ou relancer avec un mot de passe conforme ; la VM est conservée pour le diagnostic |
| `Invite.Unattend` à `Présent` | `Test-Path C:\Windows\Panther\unattend.xml` dans l'invité | Suppression échouée | Supprimer le fichier par PowerShell Direct : il contient le mot de passe encodé |
| VM Linux : `IP (vue par Hyper-V)` vide ou différente | `ip -4 -br addr` et `cloud-init status --long` dans la console | Démon d'échange de paires clé-valeur arrêté, ou `network-config` non appliqué | `systemctl status hv-kvp-daemon` ; relire `/var/log/cloud-init.log` |
| SSH : « REMOTE HOST IDENTIFICATION HAS CHANGED » | Adresse déjà utilisée par une VM supprimée | Nouvelle clé d'hôte pour une adresse connue | Vérifier l'empreinte par la console, puis `ssh-keygen -R <adresse>` |
| `Arrêt requis (non confirmé)` | `Get-VM <NOM-VM>` | VM démarrée, aucune confirmation possible | Planifier une fenêtre de maintenance et relancer avec `-Force` |
| `Image` à `Inconnue` (écart structurel) | `(Get-VM <NOM-VM>).Notes` | VM créée hors du script, sans notes de provenance | Remplacer la VM par un déploiement depuis l'inventaire |
| Un VHDX reste monté après une interruption | `Get-Disk \| Where-Object BusType -eq 'File Backed Virtual'` | Script interrompu pendant l'écriture du disque NoCloud ou de `unattend.xml` | `Dismount-VHD -Path <chemin>` |
