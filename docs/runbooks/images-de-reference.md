# Runbook — Images de référence Windows Server et Ubuntu Server
**Périmètre :** création, validation et mise à jour des images de la plateforme · **Fréquence :** création ponctuelle, mise à jour mensuelle · **Durée estimée :** 2 à 3 h pour une première image Windows, 1 h pour Ubuntu · **Impact :** aucun sur les VM en service

## Objet
Produire une image à jour et sans identité, à partir de laquelle chaque serveur est déployé par copie. Les choix sont justifiés par l'[ADR-007](../decisions/ADR-007-images-de-reference.md).

```mermaid
flowchart TD
    ISO["<b>ISO</b><br/>Support d'installation"]
    SRC["<b>Source : KER-IMG01</b><br/>Démarrée pour les mises à jour"]
    IMG["<b>Image : fichier VHDX</b><br/>Lecture seule, jamais démarrée"]
    SRV["<b>Serveurs</b><br/>Chacun avec sa propre identité"]

    ISO -->|"Installer, régler, mettre à jour"| SRC
    SRC -->|"Copier, puis généraliser la copie"| IMG
    IMG -->|"Copier une fois par serveur"| SRV
```

| Source | Système | Image produite |
|---|---|---|
| `KER-IMG01` | Windows Server 2025 Standard, Core | `ws2025-std-core-<build>-<AAAAMMJJ>.vhdx` |
| `KER-IMG02` | Windows Server 2025 Standard, expérience de bureau | `ws2025-std-desktop-<build>-<AAAAMMJJ>.vhdx` |
| `KER-IMG03` | Ubuntu Server 26.04 LTS | `ubuntu-<version>-server-<AAAAMMJJ>.vhdx` |

**Trois règles :**
1. on généralise une **copie** (`KER-GEN<NN>`), jamais la source ;
2. une image ne se démarre jamais ;
3. une image n'est utilisable qu'après la validation d'un clone.

## Prérequis
- Session PowerShell **élevée** sur l'hôte, hôte et réseau conformes (`Test-KerlabHost.ps1`, `Set-KerlabNetwork.ps1 -WhatIf`).
- Au moins 100 Go libres sur `C:` et 40 Go sur `D:`.
- Adresse provisoire `10.10.10.90` libre. Les sources l'utilisent à tour de rôle : ne jamais en démarrer deux à la fois.

## Procédure

### 1. Vérifier l'ISO de Windows Server
Télécharger l'ISO d'évaluation anglaise depuis le [centre d'évaluation Microsoft](https://www.microsoft.com/en-us/evalcenter/download-windows-server-2025). Microsoft n'y publie pas d'empreinte : on contrôle l'origine du téléchargement et la signature des programmes, puis on note l'empreinte.
```powershell
$nom = '26100.32230.260111-0550.lt_release_svc_refresh_SERVER_EVAL_x64FRE_en-us.iso'
$iso = "$HOME\Downloads\$nom"

Get-Content -Path $iso -Stream Zone.Identifier       # HostUrl : domaine microsoft.com
Mount-DiskImage -ImagePath $iso | Out-Null
$l = (Get-DiskImage -ImagePath $iso | Get-Volume).DriveLetter
Get-ChildItem "${l}:\*.exe", "${l}:\sources\*.exe" | Get-AuthenticodeSignature |
  Group-Object Status, { $_.SignerCertificate.Subject } | Format-List Count, Name
Get-WindowsImage -ImagePath "${l}:\sources\install.wim" | Format-Table ImageIndex, ImageName -AutoSize
Dismount-DiskImage -ImagePath $iso | Out-Null

Copy-Item -Path $iso -Destination 'D:\Hyper-V\ISO'
(Get-FileHash -Path "D:\Hyper-V\ISO\$nom" -Algorithm SHA256).Hash
```
Attendu : toutes les signatures `Valid`, au nom de Microsoft. Empreinte de référence : `7B052573BA7894C9924E3E87BA732CCD354D18CB75A883EFA9B900EA125BFD51`. Une édition sans la mention « Desktop Experience » est une édition Core.

L'ISO d'Ubuntu se vérifie selon l'étape 1 du [runbook de création d'une VM Linux](creation-vm-linux-generation2.md).

### 2. Créer la VM source
```powershell
$vm   = 'KER-IMG01'
$iso  = "D:\Hyper-V\ISO\$nom"
$dVm  = "C:\Hyper-V\VMs\$vm\Virtual Hard Disks"
$vhdx = "$dVm\$vm-os.vhdx"

New-VM -Name $vm -Generation 2 -MemoryStartupBytes 4GB -NoVHD -Path 'C:\Hyper-V\VMs' -SwitchName 'Kerlab-LAN'
Set-VM -Name $vm -ProcessorCount 2 -StaticMemory -AutomaticCheckpointsEnabled $false
Set-VMNetworkAdapterVlan -VMName $vm -Access -VlanId 10
Set-VMNetworkAdapter -VMName $vm -MacAddressSpoofing Off -DhcpGuard On -RouterGuard On

New-Item -ItemType Directory -Path $dVm -Force | Out-Null
New-VHD -Path $vhdx -SizeBytes 60GB -Dynamic -BlockSizeBytes 1MB   # 40GB pour Ubuntu
Add-VMHardDiskDrive -VMName $vm -Path $vhdx
Add-VMDvdDrive -VMName $vm -Path $iso
Set-VMFirmware -VMName $vm -FirstBootDevice (Get-VMDvdDrive -VMName $vm)

# Ubuntu seulement
# Set-VMFirmware -VMName $vm -SecureBootTemplate MicrosoftUEFICertificateAuthority

vmconnect.exe localhost $vm
Start-VM -Name $vm
```
Les points de contrôle automatiques sont désactivés : le disque de la source doit rester un fichier unique.

### 3. Installer et mettre à jour la source
**Windows**
1. Installer en `English (United States)`, formats `French (France)`, clavier français, édition Standard voulue.
2. Éjecter l'ISO et configurer le réseau provisoire :
   ```powershell
   $cred = Get-Credential -UserName 'Administrator' -Message "Mot de passe de $vm"
   Set-VMDvdDrive -VMName $vm -Path $null
   Set-VMFirmware -VMName $vm -FirstBootDevice (Get-VMHardDiskDrive -VMName $vm)
   Invoke-Command -VMName $vm -Credential $cred -ScriptBlock {
     $carte = (Get-NetAdapter).Name
     New-NetIPAddress -InterfaceAlias $carte -IPAddress 10.10.10.90 -PrefixLength 24 -DefaultGateway 10.10.10.1 | Out-Null
     Set-DnsClientServerAddress -InterfaceAlias $carte -ServerAddresses 1.1.1.1, 9.9.9.9
     Set-TimeZone -Id 'Romance Standard Time'
   }
   ```
3. Installer toutes les mises à jour de qualité, dans la console : `sconfig`, option 6 (Core), ou *Settings > Windows Update*. Recommencer jusqu'à ce qu'aucune ne soit proposée.
4. Ne rien installer d'autre.

**Ubuntu**
1. Installer avec une adresse manuelle (`10.10.10.90/24`, passerelle `10.10.10.1`, DNS `1.1.1.1,9.9.9.9`), OpenSSH, **sans LVM**. Vérifier avec `lsblk` que `/` est sur une partition.
2. Mettre à jour, puis installer les démons Hyper-V, dans cet ordre (leur version suit celle du noyau) :
   ```bash
   sudo apt update && sudo apt full-upgrade -y
   sudo apt install -y linux-cloud-tools-virtual
   sudo timedatectl set-timezone Europe/Paris
   sudo reboot
   ```
3. Sur l'hôte, `(Get-VMNetworkAdapter -VMName $vm).IPAddresses` doit afficher l'adresse de la VM.

### 4. Arrêter la source et la copier
**Windows**, avant l'arrêt : retirer l'adresse provisoire et nettoyer les composants remplacés.
```powershell
Invoke-Command -VMName $vm -Credential $cred -ScriptBlock {
  "SID source : " + (Get-LocalUser 'Administrator').SID.AccountDomainSid.Value   # à noter
  $carte = (Get-NetAdapter).Name
  Remove-NetRoute -InterfaceAlias $carte -DestinationPrefix '0.0.0.0/0' -Confirm:$false
  Remove-NetIPAddress -InterfaceAlias $carte -IPAddress 10.10.10.90 -Confirm:$false
  Set-NetIPInterface -InterfaceAlias $carte -Dhcp Enabled
  Set-DnsClientServerAddress -InterfaceAlias $carte -ResetServerAddresses
  Dism.exe /Online /Cleanup-Image /StartComponentCleanup
}
```
**Ubuntu**, avant l'arrêt : noter le résultat de `cat /etc/machine-id`.

Puis, pour les deux :
```powershell
Stop-VM -Name $vm
(Get-VM -Name $vm).State          # continuer seulement si « Off »

$gen   = 'KER-GEN01'
$dGen  = "C:\Hyper-V\VMs\$gen\Virtual Hard Disks"
$copie = "$dGen\$gen-os.vhdx"
New-VM -Name $gen -Generation 2 -MemoryStartupBytes 4GB -NoVHD -Path 'C:\Hyper-V\VMs'
Set-VM -Name $gen -ProcessorCount 2 -StaticMemory -AutomaticCheckpointsEnabled $false
New-Item -ItemType Directory -Path $dGen -Force | Out-Null
Copy-Item -Path (Get-VMHardDiskDrive -VMName $vm).Path -Destination $copie
Add-VMHardDiskDrive -VMName $gen -Path $copie
Set-VMFirmware -VMName $gen -FirstBootDevice (Get-VMHardDiskDrive -VMName $gen)

# Ubuntu seulement : même modèle Secure Boot que la source, et réseau pour l'accès SSH
# Set-VMFirmware -VMName $gen -SecureBootTemplateId (Get-VMFirmware -VMName $vm).SecureBootTemplateId
# Connect-VMNetworkAdapter -VMName $gen -SwitchName 'Kerlab-LAN'
# Set-VMNetworkAdapterVlan -VMName $gen -Access -VlanId 10

vmconnect.exe localhost $gen
Start-VM -Name $gen
```

### 5. Généraliser la copie
**Windows**, dans la console de `KER-GEN<NN>` :
```powershell
C:\Windows\System32\Sysprep\sysprep.exe /generalize /oobe /shutdown
```

**Ubuntu :** la copie a une nouvelle adresse MAC, alors que la configuration réseau de l'installateur est liée à celle de la source. Elle démarre donc sans adresse. En poser une, temporaire, dans la console :
```bash
sudo ip addr add 10.10.10.90/24 dev eth0
```
Depuis la racine du dépôt, sur l'hôte :
```powershell
scp .\scripts\prepare-linux-image.sh adm-<initiales>@10.10.10.90:/tmp/
```
Puis dans la copie, en SSH :
```bash
sudo bash /tmp/prepare-linux-image.sh --apply && rm -f /tmp/prepare-linux-image.sh
unset HISTFILE; sudo poweroff     # seulement si le script a affiché « Prête »
```

**Dès cet instant, ne plus démarrer `KER-GEN<NN>` :** elle prendrait une nouvelle identité.

### 6. Compacter et ranger l'image
**Windows :** prouver d'abord la généralisation, sans démarrer le disque.
```powershell
$l = (Mount-VHD -Path $copie -ReadOnly -Passthru | Get-Disk | Get-Partition |
  Where-Object Type -eq 'Basic').DriveLetter
Get-Content "${l}:\Windows\Setup\State\State.ini"   # IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE
Optimize-VHD -Path $copie -Mode Full
Dismount-VHD -Path $copie
```
**Ubuntu :** `Optimize-VHD -Path $copie -Mode Full` suffit.

Puis :
```powershell
$image = "D:\Hyper-V\Images\<nom-de-l-image>.vhdx"
Copy-Item -Path $copie -Destination $image
(Get-FileHash $copie).Hash -eq (Get-FileHash $image).Hash     # True attendu
Set-ItemProperty -Path $image -Name IsReadOnly -Value $true
```

## Vérification
Créer un clone d'essai `KER-TST<NN>` avec les paramètres de l'étape 2, sans ISO, avec une copie de l'image comme disque :
```powershell
Copy-Item -Path $image -Destination $disque
Set-ItemProperty -Path $disque -Name IsReadOnly -Value $false   # la copie hérite de la lecture seule
Add-VMHardDiskDrive -VMName $clone -Path $disque
```

### Clone Windows
Après le premier démarrage et la définition du mot de passe :
```powershell
Invoke-Command -VMName $clone -Credential $credClone -ScriptBlock {
  (Get-LocalUser 'Administrator').SID.AccountDomainSid.Value
  (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').UBR
  (Get-Culture).Name ; (Get-WinUserLanguageList).InputMethodTips
  cscript.exe //nologo C:\Windows\System32\slmgr.vbs /dlv |
    Where-Object { $_ -match 'License Status|remaining|expiration|rearm' }
}
```
Attendu : SID différent de celui de la source, build attendue, licence en période de grâce (10 jours), puis 180 jours après l'activation par Internet.

Avec l'expérience de bureau, l'écran de premier démarrage remplace les formats français par ceux de la langue choisie et ajoute un clavier américain. Ces réglages seront imposés par un fichier de réponses lors du déploiement par code.

### Clone Ubuntu
Un clone Ubuntu se configure seul grâce à `cloud-init`, qui lit un petit disque nommé `CIDATA` (source NoCloud).
```powershell
$config = "C:\Hyper-V\VMs\$clone\Virtual Hard Disks\$clone-cidata.vhdx"
New-VHD -Path $config -SizeBytes 128MB -Dynamic | Out-Null
$n = (Mount-VHD -Path $config -Passthru).DiskNumber
Get-Disk -Number $n | Format-List Size, Location     # 134217728 et le fichier cidata : vérifier avant de formater

Initialize-Disk -Number $n -PartitionStyle MBR
$part = New-Partition -DiskNumber $n -UseMaximumSize -AssignDriveLetter
Format-Volume -Partition $part -FileSystem FAT32 -NewFileSystemLabel 'CIDATA' | Out-Null
# Écrire les trois fichiers ci-dessous à la racine (UTF-8 sans BOM, fins de ligne LF)
Dismount-VHD -Path $config
Add-VMHardDiskDrive -VMName $clone -Path $config
```
`meta-data` :
```yaml
instance-id: ker-tst02-20261218
local-hostname: ker-tst02
```
`user-data` :
```yaml
#cloud-config
hostname: ker-tst02
manage_etc_hosts: true
ssh_pwauth: true
users: []
```
`network-config` :
```yaml
version: 2
ethernets:
  eth0:
    addresses:
      - 10.10.10.11/24
    routes:
      - to: default
        via: 10.10.10.1
    nameservers:
      addresses: [1.1.1.1, 9.9.9.9]
```
Dans le clone :
```bash
hostname
cat /etc/machine-id                                       # différent de la source
sudo journalctl -b | grep -i "Initializing machine ID"    # from random generator
cloud-init status --long                                  # done, DataSourceNoCloud
ls -l /etc/ssh/ssh_host_*                                 # clés créées au premier démarrage
resolvectl query ubuntu.com
```
`status: done` ne suffit pas : `cloud-init` ne contrôle pas l'unicité du `machine-id`.

### Après la validation
```powershell
Stop-VM -Name $clone
foreach ($n in $gen, $clone) {
  Remove-VM -Name $n -Force
  Remove-Item "C:\Hyper-V\VMs\$n" -Recurse -Force        # définitif
}
Move-VMStorage -VMName $vm -DestinationStoragePath "D:\Hyper-V\Images\$vm"
```
La source reste éteinte sur le disque dur jusqu'à la prochaine mise à jour.

## Mise à jour d'une image
1. Démarrer la source, reposer l'adresse provisoire (Windows), installer les mises à jour.
2. Reprendre les étapes 4 à 6 : elles produisent une **nouvelle** image datée.
3. Valider un clone, puis supprimer l'ancienne image.

Les serveurs déjà déployés ne sont pas concernés : ce sont des copies complètes, mises à jour par leurs propres moyens.

Les sources Windows sont des installations d'évaluation activées : elles expirent 180 jours après leur activation. Les réinstaller depuis l'ISO avant cette date.

## Retour arrière
- Image défectueuse : la supprimer et reprendre à l'étape 4, la source est intacte.
- Copie redémarrée par erreur : la supprimer et reprendre à l'étape 4.
- Source démarrée ou modifiée par erreur : aucun effet sur les images existantes ni sur les serveurs.

## Dépannage
| Symptôme | Diagnostic | Cause probable | Résolution |
|---|---|---|---|
| Deux serveurs Windows communiquent, mais partage et Bureau à distance sont refusés | Comparer les SID ; événement LsaSrv 6167 sur la cible | Clone d'une installation non généralisée | Redéployer depuis une image généralisée |
| Sysprep échoue | `C:\Windows\System32\Sysprep\Panther\setuperr.log` | Application installée pour un seul utilisateur | La retirer de la source et refaire une copie |
| La VM clonée ne démarre pas, disque en lecture seule | `Get-ItemProperty <disque>` | Attribut hérité de l'image | `Set-ItemProperty -Name IsReadOnly -Value $false` |
| Copie ou clone Ubuntu sans adresse IPv4 | `ip -br link` et `match: macaddress` dans `/etc/netplan/` | Configuration liée à l'adresse MAC de la source | Copie : adresse temporaire. Image : supprimer le fichier (fait par le script) |
| Plusieurs clones Ubuntu ont le même `machine-id` | `ls -l /var/lib/dbus/machine-id` dans l'image ; journal « from D-Bus machine ID » | Copie D-Bus de l'identifiant non supprimée | Refaire l'image avec `prepare-linux-image.sh` |
| `cloud-init` n'applique pas le réseau | `grep -r disabled /etc/cloud/cloud.cfg.d/` | Fichier qui désactive sa configuration réseau | Le supprimer dans la source, refaire l'image |
| `cloud-init` ignore le disque de configuration | `lsblk -o NAME,LABEL` ; `cloud-init status --long` | Volume non nommé `CIDATA`, ou `#cloud-config` absent de la première ligne | Corriger le disque et changer l'`instance-id` |
| `Set-VMFirmware` refuse le nom du modèle Secure Boot | `Get-VMFirmware` sur une VM Linux en service | Nom non reconnu | Reprendre son `SecureBootTemplateId` avec `-SecureBootTemplateId` |
| Image beaucoup plus grande que l'espace utilisé | `Get-VHD` : `BlockSize` | Blocs de 32 Mo partiellement remplis | `Convert-VHD -BlockSizeBytes 1MB`, puis `Optimize-VHD -Mode Full` |
| Un serveur Windows s'éteint toutes les heures | `slmgr.vbs /dlv` | Évaluation expirée | Remplacer le serveur par un nouveau clone |
