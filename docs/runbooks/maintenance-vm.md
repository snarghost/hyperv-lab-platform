# Runbook — Maintenance des VM : points de contrôle et mises à jour
**Périmètre :** VM Kerlab Linux et Windows · **Fréquence :** mensuelle, après les correctifs de sécurité de Microsoft (deuxième mardi du mois), et avant tout changement risqué · **Durée estimée :** 10 à 15 min pour une VM Linux, 30 à 60 min pour une VM Windows · **Impact :** redémarrage de la VM, à planifier dans une fenêtre de maintenance

## Objet
Mettre à jour une VM en gardant un retour arrière rapide, puis prouver qu'elle fonctionne. La même méthode s'applique à tout changement risqué : installation d'un rôle, modification de configuration.

**Un point de contrôle n'est pas une sauvegarde.** Il dépend du disque de la VM, sur le même support physique, et grossit à chaque écriture. La sauvegarde relève du [runbook d'export](export-restauration-vm.md).

## Prérequis
- Session PowerShell **élevée** sur l'hôte, à la racine du dépôt.
- `.\scripts\Test-KerlabHost.ps1` et `.\scripts\Test-KerlabOperations.ps1` renvoient le code `0`.
- Commencer par la VM la moins critique : un correctif défectueux se découvre sur elle, pas sur un serveur important.
- VM qui porte des données : export récent disponible.

## Procédure

### 1. Créer le point de contrôle
```powershell
$vm    = 'KER-TST01'
$point = "avant-maj-$(Get-Date -Format 'yyyy-MM-dd')"

Set-VM -Name $vm -CheckpointType ProductionOnly
Checkpoint-VM -Name $vm -SnapshotName $point
Set-VM -Name $vm -CheckpointType Production
Get-VMSnapshot -VMName $vm
```
Un point de contrôle **de production** capture les disques dans un état cohérent (VSS (Volume Shadow Copy Service) sous Windows, gel du système de fichiers sous Linux), sans la mémoire. Avec le type `Production`, Hyper-V se replie sur un point de contrôle standard si l'invité ne répond pas ; `ProductionOnly` fait échouer la création, ce qui rend le problème visible.

`Get-VMSnapshot` affiche `SnapshotType Standard` même pour un point de contrôle de production : le mode se lit dans la propriété `CheckpointType` de la VM.

### 2. Relever l'état et mettre à jour
**Linux**, en SSH :
```bash
uname -r
sudo apt update && apt list --upgradable
sudo apt upgrade
sudo reboot
```
Le nombre de mises à jour affiché à la connexion vient d'une liste locale qui peut être périmée : seul `apt update` donne l'état réel. Si `apt` signale un fichier de configuration modifié, conserver la version en place, puis comparer.

**Windows**, recherche depuis l'hôte par PowerShell Direct :
```powershell
$cred = Get-Credential Administrator
Invoke-Command -VMName $vm -Credential $cred {
    'Build : 26100.' + (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').UBR
    $recherche = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
    $recherche.Search('IsInstalled=0 and IsHidden=0').Updates | ForEach-Object { $_.Title }
}
```
Si aucune mise à jour n'est proposée, supprimer le point de contrôle (étape 4) : aucun redémarrage n'est nécessaire. Sinon, les installer dans la console de la VM (`vmconnect.exe localhost $vm`) : `sconfig`, option 6, puis accepter le redémarrage.

### 3. Vérifier
**Linux :**
```bash
uname -r               # nouveau noyau, s'il a été mis à jour
systemctl --failed     # 0 loaded units listed
apt list --upgradable  # vide, ou paquets diffusés progressivement par Ubuntu
```
**Windows :** relancer la recherche de l'étape 2. Attendu : build plus élevée, aucune mise à jour cumulative en attente.

**Pour les deux :** contrôler le service rendu par la VM, puis l'adresse annoncée à Hyper-V, qui prouve que les services d'intégration fonctionnent avec le nouveau noyau.
```powershell
(Get-VMNetworkAdapter -VMName $vm).IPAddresses
```

### 4. Valider : supprimer le point de contrôle
```powershell
Remove-VMSnapshot -VMName $vm -Name $point
Start-Sleep -Seconds 30
Get-VMHardDiskDrive -VMName $vm | Format-List Path
```
La VM garde son état actuel ; Hyper-V fusionne le disque enfant dans son parent, à chaud. Attendu : chemins en `.vhdx`. Un `.avhdx` ne se supprime **jamais** à la main.

## Vérification
```powershell
.\scripts\New-KerlabVM.ps1 -Name $vm | Where-Object Ecart -ne 'Aucun'; $LASTEXITCODE
.\scripts\Test-KerlabOperations.ps1 | Where-Object Statut -ne 'OK'; $LASTEXITCODE
```
Attendu : aucune ligne, code `0` pour les deux.

## Retour arrière
**Appliquer** le point de contrôle ramène la VM à l'état capturé : tout ce qui a été écrit depuis est perdu.
```powershell
Stop-VM -Name $vm
Restore-VMSnapshot -VMName $vm -Name $point -WhatIf
Restore-VMSnapshot -VMName $vm -Name $point
Start-VM -Name $vm
```
Après vérification, supprimer le point de contrôle (étape 4) et chercher la cause avant une nouvelle tentative.

## Contrôle régulier
`Test-KerlabOperations.ps1` constate et ne corrige rien :

| Contrôle | Écart signalé | Traitement |
|---|---|---|
| Points de contrôle | plus ancien que 3 jours | Vérifier la VM, puis supprimer le point de contrôle |
| Disques `.avhdx` | fichier sans point de contrôle | Attendre la fin d'une fusion ; sinon, voir le dépannage |
| Dernier export | absent, incomplet ou trop ancien (`ExportMaxAgeDays` de l'inventaire) | [Exporter la VM](export-restauration-vm.md) |
| Licence évaluation | expiration dans 30 jours ou moins | [Remplacer le serveur](remplacement-serveur-evaluation.md) |
| Surallocation | espace négatif si tous les disques étaient pleins | Libérer de l'espace ou déplacer une VM avant d'en créer une autre |

Codes de sortie : `0` conforme, `1` au moins un écart, `2` contrôle impossible.

Pour contrôler en une fois l'hôte, le réseau, les VM et l'exploitation, VM démarrées : `.\tests\Invoke-KerlabTest.ps1 -Scope Platform` ([ADR-010](../decisions/ADR-010-strategie-de-tests.md)).

## Dépannage
| Symptôme | Diagnostic | Cause probable | Résolution |
|---|---|---|---|
| `Checkpoint-VM` échoue en `ProductionOnly` | Windows : `vssadmin list writers` dans l'invité. Linux : `systemctl status hv-vss-daemon` | Composant VSS en échec, ou démon Hyper-V arrêté ou absent | Rétablir le service ; ne pas contourner avec un point de contrôle standard sur un serveur de base de données |
| Disques encore en `.avhdx` après la suppression | `Get-VM $vm \| Format-List State, Status` | Fusion en cours | Attendre ; ne pas éteindre l'hôte |
| `.avhdx` signalé sans point de contrôle, sans fusion en cours | `Get-VHD -Path <fichier> \| Format-List Path, ParentPath, Attached` | Fusion interrompue ou fichier oublié | Exporter la VM avant toute action, puis redémarrer la VM pour relancer la fusion |
| VM en pause (`Paused-Critical`) | Espace libre de `C:` | Volume plein, souvent à cause d'un point de contrôle ancien | Libérer de l'espace, reprendre la VM, puis supprimer les points de contrôle inutiles |
| `CheckpointType` à `Standard` | `New-KerlabVM.ps1 -WhatIf`, élément `PointsDeControle` | VM créée hors du script | `New-KerlabVM.ps1` corrige l'écart à chaud |
