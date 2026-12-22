# Runbook — Export et restauration d'une VM
**Périmètre :** VM Kerlab dont l'inventaire exige un export (`ExportMaxAgeDays` supérieur à 0) · **Fréquence :** au moins tous les 30 jours, et avant un changement majeur · **Durée mesurée :** 2 min 48 s pour exporter et 4 min 10 s pour importer une VM Windows de 16,4 Go · **Impact :** aucun pour un export ; la restauration remplace une VM perdue

## Objet
Conserver une copie autonome d'une VM sur un autre disque physique, et savoir la restaurer. Les VM concernées et les seuils sont justifiés par l'[ADR-009](../decisions/ADR-009-protection-des-vm.md).

**Un export n'a de valeur qu'après un essai de restauration** (section « Vérification »).

## Prérequis
- Session PowerShell **élevée** sur l'hôte.
- Espace libre sur `D:` supérieur à la taille des disques de la VM ; pour un essai de restauration, même marge sur `C:`, au-delà du seuil de 70 Go.
- Dossier `D:\Hyper-V\Exports` durci ([ADR-004](../decisions/ADR-004-permissions-dossiers-hyperv.md)) : un export contient les disques complets, donc tous les secrets de la VM.

## Procédure

### 1. Exporter, VM démarrée
```powershell
$vm   = 'KER-TST02'
$dest = "D:\Hyper-V\Exports\$(Get-Date -Format 'yyyy-MM-dd')"

New-Item -ItemType Directory -Path $dest -Force | Out-Null
Export-VM -Name $vm -Path $dest -CaptureLiveState CaptureDataConsistentState
Get-ChildItem "$dest\$vm" -Recurse -File | Format-Table Name, Length
```
`CaptureDataConsistentState` produit un état cohérent, sans la mémoire. Attendu : un `.vmcx` (configuration) et un `.vhdx` par disque. `Export-VM` crée lui-même le dossier au nom de la VM.

### 2. Choisir le mode d'import
| Situation | Mode | Options de `Import-VM` | Identifiant Hyper-V |
|---|---|---|---|
| VM perdue | Restaurer | `-Copy` | conservé |
| VM d'origine encore présente (essai, comparaison) | Copier | `-Copy -GenerateNewId` | nouveau |
| Fichiers déjà à leur emplacement définitif | Inscrire sur place | aucune | conservé |

**Ne jamais inscrire sur place un export :** la VM tournerait sur les fichiers de sauvegarde, qui ne seraient plus une sauvegarde.

### 3. Restaurer une VM perdue
> Mode non éprouvé sur la plateforme : l'essai de restauration a été fait en mode Copier (section « Vérification »), qui utilise les mêmes fichiers.

Vérifier d'abord que la VM n'est plus enregistrée, et que son dossier est absent ou vide. S'il reste des disques, les mettre de côté : ils peuvent contenir des données plus récentes que l'export.
```powershell
Get-VM -Name $vm -ErrorAction SilentlyContinue
$root = "C:\Hyper-V\VMs\$vm"
Get-ChildItem $root -Recurse -ErrorAction SilentlyContinue

$vmcx = (Get-ChildItem "$dest\$vm\Virtual Machines" -Filter *.vmcx).FullName
Import-VM -Path $vmcx -Copy -VirtualMachinePath $root -SnapshotFilePath $root `
    -SmartPagingFilePath $root -VhdDestinationPath "$root\Virtual Hard Disks"
Start-VM -Name $vm
```
Les données écrites après l'export sont perdues. Contrôler ensuite le service, puis la conformité : `.\scripts\New-KerlabVM.ps1 -Name $vm`.

## Vérification
Essai de restauration, sans toucher à la VM en service. Déposer d'abord un fichier témoin dans la VM, **avant** l'export.

### 1. Importer une copie isolée
```powershell
$new  = "$vm-RESTAURE"
$root = "C:\Hyper-V\VMs\$new"
$vmcx = (Get-ChildItem "$dest\$vm\Virtual Machines" -Filter *.vmcx).FullName

$copie = Import-VM -Path $vmcx -Copy -GenerateNewId -VirtualMachinePath $root `
    -SnapshotFilePath $root -SmartPagingFilePath $root `
    -VhdDestinationPath "$root\Virtual Hard Disks"
Rename-VM -VM $copie -NewName $new
Disconnect-VMNetworkAdapter -VMName $new

Get-VM "$vm*" | Format-Table Name, Id, State
Get-VMNetworkAdapter -VMName $new | Format-List SwitchName
```
Entre l'import et le renommage, deux VM portent le même nom : une commande par nom agirait sur les deux, d'où l'usage de l'objet `$copie`.

Attendu : deux identifiants différents, copie `Off`, `SwitchName` **vide**. Le nouvel identifiant ne change rien dans l'invité (nom, adresse, SID (Security Identifier)) : la copie reste déconnectée tant que l'originale tourne.

### 2. Démarrer et lire le témoin
```powershell
$cred = Get-Credential Administrator
Start-VM -Name $new
Wait-VM -Name $new -For Heartbeat
Invoke-Command -VMName $new -Credential $cred { hostname; Get-Content '<chemin du témoin>' }
```
PowerShell Direct fonctionne sans réseau. Attendu : nom de l'invité d'origine et contenu du témoin.

### 3. Supprimer la copie
```powershell
Stop-VM -Name $new
Get-VMHardDiskDrive -VMName $new | Format-List Path     # tous sous $root, sinon s'arrêter
Remove-VM -Name $new -WhatIf ; Remove-Item -LiteralPath $root -Recurse -WhatIf
Remove-VM -Name $new
Remove-Item -LiteralPath $root -Recurse
.\scripts\Test-KerlabOperations.ps1 | Where-Object Statut -ne 'OK'; $LASTEXITCODE
```
Attendu : code `0`, export toujours présent.

### Résultats de référence (2026-12-22)
| Opération | Volume | Durée | Débit moyen |
|---|---|---|---|
| Export à chaud, SSD vers disque dur | 16,4 Go | 2 min 48 s | environ 98 Mo/s |
| Import en copie, disque dur vers SSD | 16,4 Go | 4 min 10 s | environ 65 Mo/s |

La restauration est plus longue que l'export : c'est elle qui fixe le délai de reprise, auquel s'ajoute le démarrage de la VM.

## Conservation
Garder le dernier export complet jusqu'à la vérification du suivant, puis supprimer les plus anciens. Un export incomplet (sans `.vmcx` ou sans disque) n'est pas compté par `Test-KerlabOperations.ps1`.

## Retour arrière
- Export interrompu : supprimer le dossier incomplet et recommencer, la VM n'est pas modifiée.
- Essai de restauration défectueux : supprimer la copie, l'export est intact.

## Dépannage
| Symptôme | Diagnostic | Cause probable | Résolution |
|---|---|---|---|
| L'import est refusé, identifiant déjà utilisé | `Get-VM \| Format-Table Name, Id` | VM d'origine encore enregistrée | Ajouter `-GenerateNewId`, ou retirer l'originale si elle est perdue |
| Conflit d'adresse après un essai | `Get-VMNetworkAdapter -VMName <copie>` | Copie connectée au réseau | `Disconnect-VMNetworkAdapter`, puis renouveler le cache ARP des voisins |
| VM importée sans réseau, commutateur introuvable | `Compare-VM -Path <vmcx> -Copy -GenerateNewId` | Commutateur absent de l'hôte de destination | `.\scripts\Set-KerlabNetwork.ps1`, puis reconnecter la carte |
| Plusieurs fichiers dans `$vmcx` | `Get-ChildItem "$dest\$vm\Virtual Machines"` | Deux exports mélangés dans le même dossier | Exporter à nouveau dans un dossier vide |
| VM avec vTPM (Trusted Platform Module virtuel) : ne démarre pas sur un autre hôte | Certificats de l'hôte d'origine | Clés protégées par l'hôte d'origine | Exporter et importer aussi ces certificats |
