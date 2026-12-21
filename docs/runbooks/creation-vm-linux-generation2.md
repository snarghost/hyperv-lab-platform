# Runbook — Création d'une VM Linux de génération 2
**Périmètre :** une VM Ubuntu Server 26.04 LTS sur l'hôte Hyper-V · **Fréquence :** ponctuelle (automatisée par `New-KerlabVM.ps1`) · **Durée estimée :** 45 min à 1 h · **Impact :** aucun sur les VM existantes

> **Usage :** procédure manuelle de référence, qui explique chaque réglage. Le déploiement courant se fait par l'inventaire et `scripts/New-KerlabVM.ps1` ([runbook de déploiement](deploiement-vm.md)).

## Objet
Créer à la main une VM Linux conforme au standard de la plateforme : génération 2, Secure Boot actif, disque VHDX dynamique, mémoire dynamique, image d'installation vérifiée, raccordement au réseau Kerlab avec une adresse fixe et le profil de protection des cartes réseau. Cette procédure sert de référence au déploiement par code. Pour un serveur courant, partir de l'image de référence Ubuntu ([runbook des images](images-de-reference.md)).

## Prérequis
- Hôte conforme : `.\scripts\Test-KerlabHost.ps1` renvoie le code `0`.
- Session PowerShell **élevée** sur l'hôte.
- Une distribution WSL avec `gpg` pour la vérification de signature.
- Nom de la VM choisi selon les [conventions de nommage](../conventions-nommage.md), adresse choisie dans le [plan d'adressage](../plan-adressage.md).
- Réseau virtuel Kerlab en place : `.\scripts\Set-KerlabNetwork.ps1` ne renvoie que « Aucune » ([runbook du réseau virtuel](reseau-virtuel-kerlab.md)).
- Espace libre sur `C:` suffisant : la taille maximale du disque ne doit pas faire passer la surallocation au-delà du seuil de 70 Go libres.

Dans les commandes ci-dessous, `$vm` contient le nom de la VM :
```powershell
$vm = 'KER-TST01'
```

## Procédure

### 1. Récupérer et vérifier l'image d'installation
Dans une session **non élevée**, dans un dossier de travail :
```powershell
$base = 'https://releases.ubuntu.com/26.04'
curl.exe -fLO "$base/SHA256SUMS"
curl.exe -fLO "$base/SHA256SUMS.gpg"
curl.exe -fLO "$base/ubuntu-26.04.1-live-server-amd64.iso"
```

**Authenticité** (dans WSL, depuis le même dossier) :
```bash
gpg --keyid-format long --keyserver hkp://keyserver.ubuntu.com \
    --recv-keys 0x843938DF228D22F7B3742BC0D94AA3F0EFE21092
gpg --keyid-format long --list-keys --with-fingerprint 0x843938DF228D22F7B3742BC0D94AA3F0EFE21092
gpg --keyid-format long --verify SHA256SUMS.gpg SHA256SUMS
```
Attendu :
- empreinte de la clé `8439 38DF 228D 22F7 B374 2BC0 D94A A3F0 EFE2 1092`, comparée à la page « Ubuntu image integrity verification » de la documentation d'Ubuntu (source indépendante du site de téléchargement) ;
- `Good signature from "Ubuntu CD Image Automatic Signing Key (2012)"`. L'avertissement `not certified with a trusted signature` est normal ; `BAD signature` arrête la procédure.

**Intégrité** (PowerShell) :
```powershell
$iso     = 'ubuntu-26.04.1-live-server-amd64.iso'
$attendu = (Select-String -Path .\SHA256SUMS -Pattern (" \*?" + [regex]::Escape($iso) + '$')).Line.Split(' ')[0]
$attendu -eq (Get-FileHash -Path ".\$iso" -Algorithm SHA256).Hash    # True attendu
```

**Dépôt** dans la bibliothèque, depuis une session **élevée** (jamais par l'Explorateur, voir ADR-004) :
```powershell
Copy-Item -Path ".\$iso" -Destination 'D:\Hyper-V\ISO\'
(Get-FileHash -Path "D:\Hyper-V\ISO\$iso" -Algorithm SHA256).Hash
```
Empreinte de référence de l'image 26.04.1 : `CC8A95CDE20F6CED61A322420DE00F10CC3C90CED545DAA46CB9C1A117F1D927`.

### 2. Créer la VM
```powershell
New-VM -Name $vm -Generation 2 -MemoryStartupBytes 2GB -NoVHD -Path 'C:\Hyper-V\VMs'
Set-VMFirmware -VMName $vm -SecureBootTemplate MicrosoftUEFICertificateAuthority
Set-VMProcessor -VMName $vm -Count 2
Set-VMMemory -VMName $vm -DynamicMemoryEnabled $true `
  -StartupBytes 2GB -MinimumBytes 512MB -MaximumBytes 4GB -Buffer 20
```
- `-Path` crée un dossier par VM (ADR-002).
- Le modèle Secure Boot par défaut (`MicrosoftWindows`) refuse le chargeur de démarrage de Linux. Le modèle `MicrosoftUEFICertificateAuthority` accepte les chargeurs tiers signés par Microsoft. **Secure Boot reste activé.**

### 3. Créer et rattacher le disque
```powershell
$vhdx = "C:\Hyper-V\VMs\$vm\Virtual Hard Disks\$vm-os.vhdx"
New-Item -ItemType Directory -Path (Split-Path $vhdx) -Force | Out-Null
New-VHD -Path $vhdx -SizeBytes 40GB -Dynamic -BlockSizeBytes 1MB
Add-VMHardDiskDrive -VMName $vm -Path $vhdx
```
- Blocs de 1 Mo au lieu de 32 Mo : recommandation de Microsoft pour les systèmes de fichiers Linux sur un VHDX dynamique ; le fichier grossit au plus près de l'occupation réelle.
- Le rattachement par Hyper-V pose sur le fichier une ACE `(R,W)` pour le compte virtuel `NT VIRTUAL MACHINE\<VMId>`. Un disque copié à la main ne l'a pas.

### 4. Réseau et support d'installation
```powershell
Connect-VMNetworkAdapter -VMName $vm -SwitchName 'Default Switch'   # installation seulement (DHCP) ; réseau Kerlab à l'étape 7
Add-VMDvdDrive -VMName $vm -Path "D:\Hyper-V\ISO\$iso"
Set-VMFirmware -VMName $vm -FirstBootDevice (Get-VMDvdDrive -VMName $vm)
Start-VM -Name $vm
vmconnect.exe localhost $vm
```

### 5. Installer Ubuntu Server
| Écran | Choix |
|---|---|
| Type d'installation | Ubuntu Server |
| Réseau | DHCP sur `eth0` |
| Stockage | Disque entier, LVM par défaut |
| Profil | Nom du serveur = nom de la VM en minuscules ; utilisateur `adm-<initiales>` |
| SSH | Installer OpenSSH server |
| Snaps proposés | Aucun |

À l'invite de retrait du support, éjecter l'image **puis** valider :
```powershell
Set-VMDvdDrive -VMName $vm -Path $null
```

### 6. Démarrer sur le disque
```powershell
Set-VMFirmware -VMName $vm -FirstBootDevice (Get-VMHardDiskDrive -VMName $vm)
```
Sans ce réglage, la VM tente un démarrage réseau (PXE) avant le disque à chaque démarrage.

### 7. Raccorder la VM au réseau Kerlab
Le réseau Kerlab ne fournit pas de DHCP : la configuration réseau est écrite dans la VM **avant** le changement de commutateur, pendant que la session SSH sur le Default Switch fonctionne.

Adresse obtenue sur le Default Switch : la lire dans la console de la VM (`ip -br a`). Sans le démon d'échange de paires clé-valeur dans la VM, `Get-VMNetworkAdapter` n'affiche pas les adresses de l'invité.

Dans la VM, en SSH (adapter l'adresse au plan d'adressage, et le nom de la carte si ce n'est pas `eth0`) :
```bash
# Empêcher cloud-init de réécrire la configuration réseau au démarrage
echo 'network: {config: disabled}' | sudo tee /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg

# Mettre de côté le fichier de l'installateur (son nom varie : le relever d'abord)
ls /etc/netplan/
sudo mv /etc/netplan/00-installer-config.yaml ~/00-installer-config.yaml.avant

sudo tee /etc/netplan/01-kerlab.yaml > /dev/null << 'YAML'
network:
  version: 2
  ethernets:
    eth0:
      dhcp4: false
      addresses: [10.10.10.10/24]
      routes:
        - to: default
          via: 10.10.10.1
      nameservers:
        addresses: [1.1.1.1, 9.9.9.9]
YAML
sudo chmod 600 /etc/netplan/01-kerlab.yaml
ls /etc/netplan/                       # seul 01-kerlab.yaml
sudo netplan generate && echo OK       # syntaxe vérifiée, sans appliquer
sudo poweroff
```
`netplan apply` n'est pas utilisé ici : il couperait la session SSH sur le Default Switch.

Sur l'hôte, VM arrêtée : raccordement au VLAN des serveurs et profil de protection de référence (ADR-006) :
```powershell
Connect-VMNetworkAdapter -VMName $vm -SwitchName 'Kerlab-LAN'
Set-VMNetworkAdapterVlan -VMName $vm -Untagged
Set-VMNetworkAdapterVlan -VMName $vm -Access -VlanId 10
Set-VMNetworkAdapter -VMName $vm -MacAddressSpoofing Off -DhcpGuard On -RouterGuard On
Start-VM -Name $vm
```
Puis `ssh adm-<initiales>@10.10.10.10`.

## Vérification
Dans la VM, de préférence en SSH depuis le poste d'administration (`ssh adm-<initiales>@<adresse>`) :
```bash
cat /etc/os-release | head -2     # Ubuntu 26.04.x LTS
lsmod | grep hv_                  # hv_vmbus, hv_storvsc, hv_netvsc, hv_balloon, hv_utils
mokutil --sb-state                # SecureBoot enabled
ip -br a && ip route              # adresse fixe sur eth0, route par défaut via 10.10.10.1
ping -c 2 1.1.1.1                 # route et NAT
resolvectl query ubuntu.com       # DNS
```
Sur l'hôte :
```powershell
Get-VMIntegrationService -VMName $vm | Format-Table Name, Enabled, PrimaryStatusDescription
Get-VM -Name $vm | Format-List State, MemoryAssigned, MemoryDemand, MemoryStatus
icacls "C:\Hyper-V\VMs\$vm\Virtual Hard Disks\$vm-os.vhdx"
Get-VMNetworkAdapterVlan -VMName $vm
Get-VMNetworkAdapter -VMName $vm | Format-List SwitchName, MacAddressSpoofing, DhcpGuard, RouterGuard
```
Attendu :
- pulsation, arrêt, synchronisation de l'heure et VSS à `OK` ;
- au repos, `MemoryAssigned` inférieur à la mémoire de démarrage ;
- une ACE `NT VIRTUAL MACHINE\<VMId>:(R,W)` sur le VHDX ;
- carte sur `Kerlab-LAN`, en `Access 10`, protections `Off`, `On`, `On`.

L'hôte ne répond pas au ping depuis la VM (pare-feu Windows) : la passerelle se teste au-delà, par `ping 1.1.1.1`.

Arrêt propre, sans `-TurnOff` :
```powershell
Stop-VM -Name $vm
Get-VM -Name $vm | Format-List State    # Off
```

## Retour arrière
Suppression complète de la VM (irréversible) :
```powershell
Stop-VM -Name $vm -TurnOff -ErrorAction SilentlyContinue
Remove-VM -Name $vm -Force
Remove-Item -Path "C:\Hyper-V\VMs\$vm" -Recurse -Force
```
`Remove-VM` supprime la configuration, pas les disques : le dossier de la VM est supprimé ensuite.

## Dépannage
| Symptôme | Diagnostic | Cause probable | Résolution |
|---|---|---|---|
| Démarrage refusé par le firmware, pas de menu GRUB | `Get-VMFirmware -VMName $vm \| Format-List SecureBootTemplate` | Modèle Secure Boot `MicrosoftWindows` | `Set-VMFirmware -SecureBootTemplate MicrosoftUEFICertificateAuthority`, sans désactiver Secure Boot |
| Plus aucune réaction à l'invite de retrait du support | La console a-t-elle le focus ? | Installeur bloqué après l'éjection de l'image ; l'installation est déjà écrite | Placer le disque en premier, puis `Stop-VM -TurnOff` et `Start-VM` |
| « Accès refusé » au démarrage de la VM | `icacls <fichier>.vhdx` | Disque copié à la main, sans l'ACE du compte virtuel | Rattacher le disque par `Add-VMHardDiskDrive` |
| Attente de plusieurs secondes avant le démarrage du système | Ordre de démarrage (`Get-VMFirmware`) | Carte réseau avant le disque (démarrage PXE) | Étape 6 |
| « Échange de paires clé-valeur : aucun contact » ; `Get-VMNetworkAdapter` n'affiche aucune adresse | `Get-VMIntegrationService` | Démon d'échange de paires clé-valeur non installé dans la VM | La VM fonctionne ; lire l'adresse dans la console, ou installer le paquet `linux-cloud-tools-virtual`, présent dans l'image de référence Ubuntu |
| `mv: cannot stat '/etc/netplan/…'` à l'étape 7 | `ls /etc/netplan/` | Le fichier de l'installateur porte un autre nom | Déplacer le fichier listé, puis reprendre la suite de l'étape |
| Plus de réseau après le changement de commutateur | Console de la VM : `ip -br a`, `ip route`, `ip neigh` | Erreur dans `01-kerlab.yaml` (nom de carte, adresse, passerelle) ou VLAN différent de celui de la carte de l'hôte | Corriger le fichier puis `sudo netplan apply` dans la console ; vérifier le VLAN ([runbook du réseau virtuel](reseau-virtuel-kerlab.md)) |
| Le copier-coller ne fonctionne pas dans la console | — | Session de console de base | Administrer la VM en SSH depuis le poste d'administration |
