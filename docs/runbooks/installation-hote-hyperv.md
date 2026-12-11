# Runbook — Installation de l'hôte Hyper-V
**Périmètre :** hôte physique de la plateforme · **Fréquence :** ponctuelle (installation ou reconstruction) · **Durée estimée :** 1 h, hors mise à jour de Windows · **Impact :** redémarrages de l'hôte (arrêt de WSL, de Docker et de toute VM en cours)

## Objet
Construire un hôte Hyper-V conforme à la plateforme Kerlab, depuis un poste Windows 11 sans Hyper-V, puis prouver sa conformité avec `scripts/Test-KerlabHost.ps1`.

Les choix appliqués ici sont justifiés dans les ADR :
- [ADR-002](../decisions/) : répartition du stockage entre le disque rapide et le disque lent ;
- [ADR-003](../decisions/) : version et encodage des scripts PowerShell ;
- [ADR-004](../decisions/ADR-004-permissions-dossiers-hyperv.md) : permissions des dossiers Hyper-V.

## Prérequis
- **Processeur** avec virtualisation matérielle (Intel VT-x ou AMD-V) et SLAT (Second Level Address Translation : EPT chez Intel, NPT chez AMD), activée dans le firmware.
- **Windows 11 Pro ou Entreprise** (Hyper-V n'existe pas en édition Famille), dans une version **encore supportée**.
- **Deux volumes :** `C:` sur SSD pour les VM, `D:` sur un second disque physique pour les ISO et les exports. Au moins 70 Go doivent rester libres sur `C:` (ADR-002).
- **Session PowerShell élevée.** Vérifier avant chaque étape :
  ```powershell
  ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)   # True
  ```
- Un dossier hors du périmètre (par exemple `Documents\relevés`) pour les relevés et les sauvegardes d'ACL.

## Procédure

### 1. Relevé avant modification
```powershell
(Get-CimInstance Win32_OperatingSystem).BuildNumber                   # build de Windows
(Get-CimInstance Win32_ComputerSystem).HypervisorPresent              # hyperviseur déjà chargé ?
Get-CimInstance Win32_OptionalFeature -Filter "Name LIKE 'Microsoft-Hyper-V%' OR Name='VirtualMachinePlatform' OR Name='HypervisorPlatform'" |
    Select-Object Name, InstallState                                  # 1 = activée, 2 = désactivée
bcdedit /enum '{current}' | Select-String hypervisorlaunchtype
(Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard).VirtualizationBasedSecurityStatus   # 2 = VBS actif
Get-Volume -DriveLetter C, D | Select-Object DriveLetter, FileSystemLabel, Size, SizeRemaining
```
**Attendu :** un relevé conservé, qui sert de référence en cas de retour arrière.

`HypervisorPresent` peut déjà valoir `True` : WSL2, la sécurité basée sur la virtualisation (VBS) ou WHP (Windows Hypervisor Platform) chargent le même hyperviseur. Activer Hyper-V ne le remplace pas, ces usages continuent de fonctionner.

### 2. Mise à jour de Windows
Installer les mises à jour jusqu'à une version supportée (26H2, build 26300 ou supérieur pour la plateforme), puis redémarrer.
```powershell
(Get-CimInstance Win32_OperatingSystem).BuildNumber   # >= 26300
```
`WindowsProductName` (registre) peut afficher « Windows 10 » sur Windows 11 : se fier au numéro de build.

### 3. Activation de Hyper-V
```powershell
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart
Restart-Computer
```
Après le redémarrage :
```powershell
Get-CimInstance Win32_OptionalFeature -Filter "Name LIKE 'Microsoft-Hyper-V%'" | Select-Object Name, InstallState   # 7 fonctionnalités à 1
Get-Service vmms | Select-Object Status, StartType                                                                  # Running, Automatic
Get-VMHost | Select-Object LogicalProcessorCount, MemoryCapacity
```
**Retour arrière :** `Disable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -NoRestart`, puis redémarrage. `VirtualMachinePlatform` (WSL2) n'est pas concerné.

### 4. Arborescence
```powershell
New-Item -ItemType Directory -Path 'C:\Hyper-V\VMs', 'D:\Hyper-V\ISO', 'D:\Hyper-V\Exports' -Force
```
**Retour arrière :** supprimer les dossiers tant qu'ils sont vides.

### 5. Chemins par défaut de l'hôte
Relever les valeurs actuelles, puis les modifier :
```powershell
Get-VMHost | Select-Object VirtualMachinePath, VirtualHardDiskPath | Out-File "$env:USERPROFILE\Documents\relevés\vmhost-avant.txt"
Set-VMHost -VirtualMachinePath 'C:\Hyper-V\VMs' -VirtualHardDiskPath 'C:\Hyper-V\VMs'
Get-VMHost | Select-Object VirtualMachinePath, VirtualHardDiskPath   # les deux à C:\Hyper-V\VMs
```
Chaque VM est ensuite créée dans son propre sous-dossier : `C:\Hyper-V\VMs\<nom-vm>\`.

**Retour arrière :** `Set-VMHost` avec les valeurs du relevé (par défaut sous Windows 11 : `C:\ProgramData\Microsoft\Windows\Hyper-V` et `C:\ProgramData\Microsoft\Windows\Virtual Hard Disks`).

### 6. Permissions NTFS (ADR-004)
Pour chaque racine (`C:\Hyper-V`, puis `D:\Hyper-V`), dans cet ordre :
```powershell
# a. Sauvegarder l'ACL actuelle (icacls n'a pas de mode simulation)
icacls C:\Hyper-V /save "$env:USERPROFILE\Documents\relevés\acl-hyperv-C-avant.txt" /T /C

# b. Poser les ACE explicites AVANT de couper l'héritage, sinon l'accès peut être perdu
icacls C:\Hyper-V /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-578:(OI)(CI)F'

# c. Couper l'héritage et retirer les ACE héritées
icacls C:\Hyper-V /inheritance:r

# d. Contrôler
icacls C:\Hyper-V
```
**Attendu :** exactement trois lignes : Administrateurs Hyper-V, Administrateurs et Système, chacune en `(OI)(CI)(F)`. Les sous-dossiers affichent les mêmes ACE en `(I)` (héritées).

**Retour arrière :** `icacls C:\ /restore "$env:USERPROFILE\Documents\relevés\acl-hyperv-C-avant.txt"`. On restaure depuis le dossier **parent** de celui qui a été sauvegardé.

À partir de cette étape, les fichiers se déposent dans ces dossiers depuis une session élevée (`Copy-Item`), jamais par l'Explorateur.

### 7. Poste d'administration
- **PowerShell 7.6 LTS**, installé puis épinglé pour éviter le passage automatique à une version STS (Short Term Support) :
  ```powershell
  winget show --id Microsoft.PowerShell --versions          # repérer la dernière 7.6.x
  winget install --id Microsoft.PowerShell --exact --version <7.6.x>
  winget pin add --id Microsoft.PowerShell --version '7.6.*'
  ```
- **VS Code** avec l'extension EditorConfig. Le dépôt s'ouvre avec `code .` depuis sa racine, pour appliquer `.vscode/settings.json` (fichiers PowerShell en UTF-8 avec BOM, ADR-003).

## Vérification
Depuis la racine du dépôt, dans une session élevée :
```powershell
powershell.exe -NoProfile -Command "& '.\scripts\Test-KerlabHost.ps1' | Format-Table -AutoSize | Out-String -Width 300; exit `$LASTEXITCODE" ; $LASTEXITCODE
pwsh.exe       -NoProfile -Command "& '.\scripts\Test-KerlabHost.ps1' | Format-Table -AutoSize | Out-String -Width 300; exit `$LASTEXITCODE" ; $LASTEXITCODE
```
**Critère de fin :** les 11 contrôles sont `OK` sous Windows PowerShell 5.1 et sous PowerShell 7.6, et le code de sortie vaut `0`.

Contrôle complémentaire, dans une session **non élevée** :
```powershell
Get-ChildItem C:\Hyper-V   # accès refusé attendu
Get-ChildItem D:\Hyper-V   # accès refusé attendu
```

## Retour arrière
Dans l'ordre inverse de la procédure : restauration des ACL (étape 6), chemins de l'hôte (étape 5), suppression des dossiers vides (étape 4), désactivation de Hyper-V (étape 3). La mise à jour de Windows (étape 2) n'est pas annulée.

## Dépannage
| Symptôme | Diagnostic | Cause probable | Résolution |
|---|---|---|---|
| `Enable-WindowsOptionalFeature` : fonctionnalité inconnue | `(Get-CimInstance Win32_OperatingSystem).Caption` | Édition Famille | Passer en édition Pro ou Entreprise |
| Hyper-V activé mais `vmms` absent | `Get-Service vmms` | Redémarrage non effectué | Redémarrer l'hôte |
| Contrôle « ACL » en KO | `.\scripts\Test-KerlabHost.ps1 \| Where-Object Statut -eq 'KO' \| Format-List` | ACE ajoutée ou héritage réactivé | [Runbook de dépannage des ACL](depannage-acl-dossiers-hyperv.md) |
| `Get-Help` sur un script n'affiche que la syntaxe | Début du fichier | `#Requires` collé au bloc `<#` | Une ligne vide entre `#Requires` et `<#` |
| Résultat absent avec `powershell.exe -File` | Code de sortie présent | Le processus se termine avant l'affichage du tableau | Utiliser la commande de la section Vérification (`Out-String`) |
| VM « accès refusé » au démarrage | `icacls <fichier>.vhdx` | VHDX copié à la main, sans l'ACE du compte virtuel de la VM | Rattacher le disque par Hyper-V (`Add-VMHardDiskDrive`) |
