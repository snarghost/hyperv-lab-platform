#Requires -Version 5.1
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Déploie les VM Kerlab décrites dans l'inventaire et signale les écarts.

.DESCRIPTION
    Lit l'inventaire PSD1, applique les valeurs par défaut (Defaults) à chaque VM,
    valide l'inventaire, puis compare chaque VM à son état voulu, propriété par propriété.

    Une VM absente est créée depuis son image de référence (-WhatIf pour simuler) :
    copie de l'image, VM de génération 2, Secure Boot, mémoire, vCPU, carte réseau
    (VLAN d'accès et protections), notes de provenance, puis démarrage.
      Linux   : disque NoCloud (nom, IP fixe, clé SSH) lu par cloud-init.
      Windows : unattend.xml déposé dans le disque système (nom, mot de passe Administrator,
                réglages régionaux, écrans du premier démarrage), puis configuration par
                PowerShell Direct (IP, DNS, disque de données, activation) et suppression
                de unattend.xml.
    Si une étape échoue avant le démarrage, tout ce que cette exécution a créé est supprimé.
    Après le démarrage, la VM est conservée pour le diagnostic et l'échec est signalé.

    Une VM existante n'est jamais supprimée ni recréée. Ses écarts corrigeables sont corrigés,
    puis vérifiés par une nouvelle comparaison :
      à chaud    : commutateur, VLAN, protections des cartes, type de point de contrôle, ajout du disque de données ;
      VM arrêtée : vCPU et mémoire. Une VM éteinte est corrigée directement. Une VM démarrée
                   n'est arrêtée (arrêt propre de l'invité, puis redémarrage) qu'après
                   confirmation, ou avec -Force. Sans confirmation possible (tâche planifiée),
                   l'écart est signalé « Arrêt requis » et rien n'est arrêté.
    Les écarts structurels sont seulement signalés.

    Un inventaire invalide arrête le script avant toute comparaison.

    Renvoie un objet par élément contrôlé :
      VM, Element, Attendu, Observe, Ecart, ArretRequis, Action
    Valeurs de Ecart :
      Aucun        conforme ;
      A creer      la VM n'existe pas ;
      Corrigeable  écart corrigeable sans recréer la VM (ArretRequis indique s'il faut l'arrêter) ;
      Structurel   écart qui demanderait de recréer la VM (génération, image, taille du disque
                   de données) : il n'est jamais corrigé automatiquement, il se traite par
                   remplacement côte à côte ;
      A verifier   constat dans l'invité différent de l'attendu.

.PARAMETER InventoryPath
    Chemin de l'inventaire. Par défaut : inventory\kerlab-vms.psd1 à la racine du dépôt.

.PARAMETER Name
    Limite le traitement aux VM indiquées (elles doivent figurer dans l'inventaire).

.PARAMETER AdministratorCredential
    Compte Administrator des VM Windows à créer. Demandé à l'exécution s'il est absent
    et qu'une VM Windows doit être créée. Jamais écrit ailleurs que dans le disque de la VM.

.PARAMETER Force
    Autorise l'arrêt des VM démarrées pour corriger vCPU et mémoire, sans confirmation.
    À réserver à une fenêtre de maintenance.

.PARAMETER GuestTimeoutSeconds
    Délai d'attente de l'invité après le démarrage (PowerShell Direct, IP) : 600 secondes par défaut.

.EXAMPLE
    .\scripts\New-KerlabVM.ps1 -WhatIf | Format-Table -AutoSize

    Affiche les écarts et les créations prévues, sans rien modifier.

.EXAMPLE
    .\scripts\New-KerlabVM.ps1 -Name KER-TST02 | Format-Table -AutoSize

    Crée KER-TST02 si elle est absente (le mot de passe Administrator est demandé),
    sinon signale ses écarts.

.EXAMPLE
    .\scripts\New-KerlabVM.ps1 -Name KER-TST02 -Force | Format-Table -AutoSize

    Fenêtre de maintenance : corrige aussi vCPU et mémoire en arrêtant la VM si nécessaire.

.EXAMPLE
    pwsh -NoProfile -Command "& .\scripts\New-KerlabVM.ps1 -WhatIf | Format-Table | Out-String -Width 300; exit `$LASTEXITCODE"

    Exécution non interactive avec affichage et code de sortie.

.NOTES
    Codes de sortie : 0 aucun écart ; 1 au moins un écart (dont une VM à créer) ;
    2 inventaire invalide ou création en échec.
    L'adresse IP de l'invité est injectée à la création ; elle n'est pas comparée
    pour une VM existante.
    L'image d'origine est lue dans les notes de la VM (ligne Kerlab-Image=<clé>), écrites à la création.
    Le disque de données attendu est <dossier de la VM>\Virtual Hard Disks\<nom>-data.vhdx.
    La date d'expiration de l'évaluation Windows est relevée après l'activation ; elle est à
    reporter dans l'inventaire (EvalExpiresOn).
    La clé SSH publique est lue dans le profil Windows (Defaults.SshPublicKeyFile). Aucun secret
    n'est écrit dans le dépôt ni dans l'inventaire.
    Compatible Windows PowerShell 5.1 et PowerShell 7.6.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$InventoryPath = (Join-Path (Split-Path -Path $PSScriptRoot -Parent) 'inventory\kerlab-vms.psd1'),
    [string[]]$Name,
    [pscredential]$AdministratorCredential,
    [switch]$Force,
    [int]$GuestTimeoutSeconds = 600
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Fonctions : inventaire
# ---------------------------------------------------------------------------

function Merge-KerlabSetting {
    # Valeurs par défaut, puis valeurs propres à la VM (la VM l'emporte).
    param([hashtable]$Defaults, [hashtable]$Vm)
    $merged = @{}
    foreach ($key in $Defaults.Keys) { $merged[$key] = $Defaults[$key] }
    foreach ($key in $Vm.Keys)       { $merged[$key] = $Vm[$key] }
    $merged
}

function Test-KerlabSameSubnet {
    param([ipaddress]$Address, [ipaddress]$Reference, [int]$PrefixLength)
    $a = $Address.GetAddressBytes()
    $b = $Reference.GetAddressBytes()
    for ($i = 0; $i -lt 4; $i++) {
        $bits = [Math]::Max(0, [Math]::Min(8, $PrefixLength - 8 * $i))
        if ($bits -eq 0) { $mask = 0 } else { $mask = (0xFF -shl (8 - $bits)) -band 0xFF }
        if (($a[$i] -band $mask) -ne ($b[$i] -band $mask)) { return $false }
    }
    $true
}

function Test-KerlabIPv4 {
    param([string]$Value)
    $parsed = $null
    ($Value -match '^\d{1,3}(\.\d{1,3}){3}$') -and [ipaddress]::TryParse($Value, [ref]$parsed)
}

function Test-KerlabInventory {
    # Renvoie la liste des erreurs ; aucune erreur = inventaire valide.
    param([hashtable]$Inventory, [object[]]$Vms)
    $errors = New-Object System.Collections.Generic.List[string]
    $names  = @{}
    $ips    = @{}

    foreach ($vm in $Vms) {
        $n = [string]$vm.Name

        if ($n -notmatch '^KER-[A-Z]{3}\d{2}$') { $errors.Add("$n : nom non conforme (KER-<RÔLE><NN>)") }
        if ($names.ContainsKey($n)) { $errors.Add("$n : nom en double") } else { $names[$n] = $true }

        if (-not $Inventory.Images.ContainsKey([string]$vm.Image)) {
            $errors.Add("$n : image inconnue '$($vm.Image)'")
        }
        else {
            $image = $Inventory.Images[$vm.Image]
            if (-not (Test-Path -LiteralPath $image.Path)) {
                $errors.Add("$n : fichier d'image introuvable ($($image.Path))")
            }
            if ($image.Os -eq 'Linux') {
                if ([string]::IsNullOrWhiteSpace([string]$vm.LinuxAdminUser)) {
                    $errors.Add("$n : LinuxAdminUser manquant")
                }
                $keyPath = Join-Path $HOME ([string]$vm.SshPublicKeyFile)
                if (-not (Test-Path -LiteralPath $keyPath)) {
                    $errors.Add("$n : clé SSH publique introuvable ($keyPath)")
                }
                elseif ((Get-Content -LiteralPath $keyPath -Raw) -notmatch '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-\S+) \S+') {
                    $errors.Add("$n : $keyPath n'est pas une clé SSH publique")
                }
            }
            elseif ($image.Os -ne 'Windows') {
                $errors.Add("$n : système '$($image.Os)' inconnu pour l'image $($vm.Image)")
            }
        }

        if (-not (Test-KerlabIPv4 ([string]$vm.IPAddress))) {
            $errors.Add("$n : adresse IP invalide '$($vm.IPAddress)'")
        }
        elseif (-not (Test-KerlabIPv4 ([string]$vm.Gateway))) {
            $errors.Add("$n : passerelle invalide '$($vm.Gateway)'")
        }
        else {
            if ($ips.ContainsKey($vm.IPAddress)) {
                $errors.Add("$n : adresse IP $($vm.IPAddress) déjà attribuée à $($ips[$vm.IPAddress])")
            }
            else { $ips[$vm.IPAddress] = $n }

            if (-not (Test-KerlabSameSubnet ([ipaddress]$vm.IPAddress) ([ipaddress]$vm.Gateway) ([int]$vm.PrefixLength))) {
                $errors.Add("$n : $($vm.IPAddress) hors du sous-réseau de la passerelle $($vm.Gateway)/$($vm.PrefixLength)")
            }
            $lastByte = ([ipaddress]$vm.IPAddress).GetAddressBytes()[3]
            if ($lastByte -lt 10 -or $lastByte -gt 99) {
                $errors.Add("$n : $($vm.IPAddress) hors de la plage des adresses fixes (.10 à .99)")
            }
        }

        if ([int]$vm.ProcessorCount -lt 1) { $errors.Add("$n : ProcessorCount doit être au moins 1") }
        if ($vm['CheckpointType'] -notin @('Production', 'ProductionOnly')) { $errors.Add("$n : CheckpointType doit valoir Production ou ProductionOnly") }

        $mem = $vm.Memory
        if ($null -eq $mem -or -not $mem.ContainsKey('Mode') -or -not $mem.ContainsKey('StartupMB')) {
            $errors.Add("$n : Memory doit contenir Mode et StartupMB")
        }
        elseif ($mem.Mode -eq 'Dynamic') {
            if (-not $mem.ContainsKey('MinimumMB') -or -not $mem.ContainsKey('MaximumMB')) {
                $errors.Add("$n : une mémoire dynamique demande MinimumMB et MaximumMB")
            }
            elseif (-not ($mem.MinimumMB -le $mem.StartupMB -and $mem.StartupMB -le $mem.MaximumMB)) {
                $errors.Add("$n : mémoire incohérente (MinimumMB <= StartupMB <= MaximumMB)")
            }
        }
        elseif ($mem.Mode -ne 'Static') {
            $errors.Add("$n : Memory.Mode doit valoir Static ou Dynamic")
        }

        if ([int]$vm.DataDiskGB -lt 0) { $errors.Add("$n : DataDiskGB ne peut pas être négatif") }
    }
    $errors.ToArray()
}

# ---------------------------------------------------------------------------
# Fonctions : comparaison
# ---------------------------------------------------------------------------

function New-KerlabEcart {
    param(
        [string]$Vm,
        [string]$Element,
        $Attendu,
        $Observe,
        [string]$Type,
        [bool]$ArretRequis = $false
    )
    if ("$Attendu" -eq "$Observe") { $Type = 'Aucun'; $ArretRequis = $false }
    [pscustomobject]@{
        VM          = $Vm
        Element     = $Element
        Attendu     = "$Attendu"
        Observe     = "$Observe"
        Ecart       = $Type
        ArretRequis = $ArretRequis
        Action      = ''
    }
}

function ConvertTo-KerlabOnOff {
    param([bool]$Value)
    if ($Value) { 'On' } else { 'Off' }
}

function Compare-KerlabVM {
    # Compare une VM (valeurs fusionnées) à ce que l'hôte observe.
    param([hashtable]$Vm)
    $n = $Vm.Name

    $vmObj = Get-VM -Name $n -ErrorAction SilentlyContinue
    if (-not $vmObj) {
        New-KerlabEcart $n 'Existence' 'Présente' 'Absente' 'A creer'
        return
    }

    New-KerlabEcart $n 'Generation' 2 $vmObj.Generation 'Structurel'

    $imageObserved = 'Inconnue'
    if ($vmObj.Notes -match 'Kerlab-Image=(\S+)') { $imageObserved = $Matches[1] }
    New-KerlabEcart $n 'Image' $Vm.Image $imageObserved 'Structurel'

    New-KerlabEcart $n 'ProcessorCount' $Vm.ProcessorCount $vmObj.ProcessorCount 'Corrigeable' $true
    New-KerlabEcart $n 'PointsDeControle' $Vm.CheckpointType $vmObj.CheckpointType 'Corrigeable'

    $mem = Get-VMMemory -VMName $n
    if ($mem.DynamicMemoryEnabled) { $modeObserved = 'Dynamic' } else { $modeObserved = 'Static' }
    New-KerlabEcart $n 'Memoire.Mode'        $Vm.Memory.Mode      $modeObserved                  'Corrigeable' $true
    New-KerlabEcart $n 'Memoire.DemarrageMB' $Vm.Memory.StartupMB ([int64]($mem.Startup / 1MB)) 'Corrigeable' $true
    # Minimum et maximum n'ont de sens qu'en mémoire dynamique, des deux côtés :
    # une VM statique garde des valeurs par défaut (maximum 1 To) qui ne s'appliquent pas.
    if ($Vm.Memory.Mode -eq 'Dynamic' -and $mem.DynamicMemoryEnabled) {
        New-KerlabEcart $n 'Memoire.MinimumMB' $Vm.Memory.MinimumMB ([int64]($mem.Minimum / 1MB)) 'Corrigeable' $true
        New-KerlabEcart $n 'Memoire.MaximumMB' $Vm.Memory.MaximumMB ([int64]($mem.Maximum / 1MB)) 'Corrigeable' $true
    }

    $nics = @(Get-VMNetworkAdapter -VMName $n)
    if ($nics.Count -ne 1) {
        New-KerlabEcart $n 'CartesReseau' 1 $nics.Count 'A verifier'
    }
    else {
        $nic = $nics[0]
        New-KerlabEcart $n 'Commutateur' $Vm.SwitchName $nic.SwitchName 'Corrigeable'

        $vlan = Get-VMNetworkAdapterVlan -VMNetworkAdapter $nic
        if ("$($vlan.OperationMode)" -eq 'Access') { $vlanObserved = "Access $($vlan.AccessVlanId)" }
        else { $vlanObserved = "$($vlan.OperationMode)" }
        New-KerlabEcart $n 'VLAN' "Access $($Vm.VlanId)" $vlanObserved 'Corrigeable'

        New-KerlabEcart $n 'MacAddressSpoofing' (ConvertTo-KerlabOnOff $Vm.MacAddressSpoofing) $nic.MacAddressSpoofing 'Corrigeable'
        New-KerlabEcart $n 'DhcpGuard'          (ConvertTo-KerlabOnOff $Vm.DhcpGuard)          $nic.DhcpGuard          'Corrigeable'
        New-KerlabEcart $n 'RouterGuard'        (ConvertTo-KerlabOnOff $Vm.RouterGuard)        $nic.RouterGuard        'Corrigeable'
    }

    if ([int]$Vm.DataDiskGB -gt 0) {
        $dataPath = Join-Path $vmObj.Path ('Virtual Hard Disks\{0}-data.vhdx' -f $n)
        $dataDisk = Get-VMHardDiskDrive -VMName $n | Where-Object { $_.Path -eq $dataPath }
        if (-not $dataDisk) {
            New-KerlabEcart $n 'DisqueDonneesGB' $Vm.DataDiskGB 'Absent' 'Corrigeable'
        }
        else {
            $sizeGB = [int64]((Get-VHD -Path $dataPath).Size / 1GB)
            New-KerlabEcart $n 'DisqueDonneesGB' $Vm.DataDiskGB $sizeGB 'Structurel'
        }
    }
}

# ---------------------------------------------------------------------------
# Fonctions : création
# ---------------------------------------------------------------------------

function New-KerlabSeedContent {
    # Fichiers NoCloud (cloud-init) : identité, compte d'administration et réseau de l'invité.
    param([hashtable]$Vm, [string]$PublicKey)
    $hostname   = $Vm.Name.ToLowerInvariant()
    $instanceId = '{0}-{1}' -f $hostname, (Get-Date -Format 'yyyyMMddHHmmss')
    $dns        = (@($Vm.DnsServers) -join ', ')

    @{
        'meta-data' = (@(
            "instance-id: $instanceId"
            "local-hostname: $hostname"
        ) -join "`n") + "`n"

        # Le compte existe dans l'image : cloud-init lui ajoute la clé publique.
        # lock_passwd: false garde le mot de passe pour sudo et la console ;
        # ssh_pwauth: false interdit l'authentification SSH par mot de passe.
        'user-data' = (@(
            '#cloud-config'
            'users:'
            "  - name: $($Vm.LinuxAdminUser)"
            '    groups: [sudo]'
            '    shell: /bin/bash'
            '    lock_passwd: false'
            '    ssh_authorized_keys:'
            "      - '$PublicKey'"
            'ssh_pwauth: false'
        ) -join "`n") + "`n"

        # Pas de « match: macaddress » : une nouvelle VM reçoit une nouvelle adresse MAC.
        'network-config' = (@(
            'version: 2'
            'ethernets:'
            '  eth0:'
            '    dhcp4: false'
            "    addresses: [$($Vm.IPAddress)/$($Vm.PrefixLength)]"
            '    routes:'
            '      - to: default'
            "        via: $($Vm.Gateway)"
            '    nameservers:'
            "      addresses: [$dns]"
        ) -join "`n") + "`n"
    }
}

function New-KerlabSeedDisk {
    # Petit VHDX FAT32 nommé CIDATA, lu par cloud-init (source NoCloud).
    param([string]$Path, [hashtable]$Files)
    New-VHD -Path $Path -SizeBytes 64MB -Dynamic -BlockSizeBytes 1MB | Out-Null
    $mounted = $false
    try {
        $disk = Mount-VHD -Path $Path -Passthru | Get-Disk
        $mounted = $true
        Initialize-Disk -Number $disk.Number -PartitionStyle MBR
        $partition = New-Partition -DiskNumber $disk.Number -UseMaximumSize -MbrType FAT32
        Format-Volume -Partition $partition -FileSystem FAT32 -NewFileSystemLabel 'CIDATA' -Confirm:$false | Out-Null
        # Lettre attribuée après le formatage, pour que l'Explorateur ne propose pas de formater.
        $partition | Add-PartitionAccessPath -AssignDriveLetter
        $letter = (Get-Partition -DiskNumber $disk.Number -PartitionNumber $partition.PartitionNumber).DriveLetter
        if (-not $letter -or $letter -eq [char]0) { throw 'aucune lettre attribuée au disque NoCloud' }

        # Chemins absolus : les méthodes .NET ignorent le dossier courant de PowerShell.
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        foreach ($fileName in $Files.Keys) {
            [System.IO.File]::WriteAllText(('{0}:\{1}' -f $letter, $fileName), $Files[$fileName], $utf8NoBom)
        }
    }
    finally {
        if ($mounted) { Dismount-VHD -Path $Path }
    }
}

function New-KerlabUnattendContent {
    # Fichier de réponses lu par Windows après Sysprep (phases specialize et oobeSystem).
    # Le mot de passe y est seulement encodé (base64), jamais chiffré : ce contenu n'est écrit
    # que dans le disque de la VM, puis supprimé par PowerShell Direct après le déploiement.
    param([hashtable]$Vm, [pscredential]$Credential)
    $plain   = $Credential.GetNetworkCredential().Password
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($plain + 'AdministratorPassword'))
    $plain   = $null
    $component = 'processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS"'

    @"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" $component>
      <ComputerName>$($Vm.Name)</ComputerName>
      <TimeZone>Romance Standard Time</TimeZone>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" $component>
      <InputLocale>040c:0000040c</InputLocale>
      <SystemLocale>fr-FR</SystemLocale>
      <UILanguage>en-US</UILanguage>
      <UserLocale>fr-FR</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" $component>
      <OOBE>
        <HideEULAPage>true</HideEULAPage>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <ProtectYourPC>3</ProtectYourPC>
      </OOBE>
      <UserAccounts>
        <AdministratorPassword>
          <Value>$encoded</Value>
          <PlainText>false</PlainText>
        </AdministratorPassword>
      </UserAccounts>
      <TimeZone>Romance Standard Time</TimeZone>
    </component>
  </settings>
</unattend>
"@
}

function Add-KerlabUnattend {
    # Dépose unattend.xml dans Windows\Panther du disque système, VM éteinte.
    param([string]$VhdPath, [string]$Content)
    $mounted = $false
    try {
        $disk = Mount-VHD -Path $VhdPath -Passthru | Get-Disk
        $mounted = $true
        $partition = Get-Partition -DiskNumber $disk.Number |
            Where-Object { $_.Type -eq 'Basic' } | Sort-Object Size -Descending | Select-Object -First 1
        if (-not $partition) { throw 'partition Windows introuvable dans le disque système' }
        if (-not $partition.DriveLetter -or $partition.DriveLetter -eq [char]0) {
            $partition | Add-PartitionAccessPath -AssignDriveLetter
            $partition = Get-Partition -DiskNumber $disk.Number -PartitionNumber $partition.PartitionNumber
        }
        $root = '{0}:\' -f $partition.DriveLetter
        if (-not (Test-Path -LiteralPath (Join-Path $root 'Windows\System32'))) {
            throw "la partition $root ne contient pas Windows"
        }
        $panther = Join-Path $root 'Windows\Panther'
        New-Item -ItemType Directory -Path $panther -Force | Out-Null
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText((Join-Path $panther 'unattend.xml'), $Content, $utf8NoBom)
    }
    finally {
        if ($mounted) { Dismount-VHD -Path $VhdPath }
    }
}

function New-KerlabGuestVM {
    # Construit la VM éteinte, puis la démarre. En cas d'échec avant le démarrage,
    # supprime ce que cette exécution a créé.
    param([hashtable]$Vm, [hashtable]$Image, [pscredential]$Credential)
    $n          = $Vm.Name
    $vmHostPath = (Get-VMHost).VirtualMachinePath
    $vmRoot     = Join-Path $vmHostPath $n
    $vhdDir     = Join-Path $vmRoot 'Virtual Hard Disks'
    $osVhd      = Join-Path $vhdDir "$n-os.vhdx"
    $seedVhd    = Join-Path $vhdDir "$n-seed.vhdx"
    $dataVhd    = Join-Path $vhdDir "$n-data.vhdx"

    if ($Image.Os -eq 'Linux') { $secureBootTemplate = 'MicrosoftUEFICertificateAuthority' }
    else { $secureBootTemplate = 'MicrosoftWindows' }

    if (Test-Path -LiteralPath $vmRoot) {
        throw "le dossier $vmRoot existe déjà : création refusée, rien n'a été modifié."
    }
    if (-not (Get-VMSwitch -Name $Vm.SwitchName -ErrorAction SilentlyContinue)) {
        throw "commutateur virtuel « $($Vm.SwitchName) » introuvable : création refusée, rien n'a été modifié."
    }

    $created = @{ Folder = $false; VM = $false }

    try {
        New-Item -ItemType Directory -Path $vhdDir -Force | Out-Null
        $created.Folder = $true

        # Copie de l'image : elle hérite de l'attribut lecture seule, à retirer.
        Copy-Item -LiteralPath $Image.Path -Destination $osVhd
        Set-ItemProperty -LiteralPath $osVhd -Name IsReadOnly -Value $false

        if ($Image.Os -eq 'Linux') {
            $publicKey = (Get-Content -LiteralPath (Join-Path $HOME $Vm.SshPublicKeyFile) -Raw).Trim()
            New-KerlabSeedDisk -Path $seedVhd -Files (New-KerlabSeedContent -Vm $Vm -PublicKey $publicKey)
        }
        else {
            Add-KerlabUnattend -VhdPath $osVhd -Content (New-KerlabUnattendContent -Vm $Vm -Credential $Credential)
        }

        if ([int]$Vm.DataDiskGB -gt 0) {
            New-VHD -Path $dataVhd -SizeBytes ([int64]$Vm.DataDiskGB * 1GB) -Dynamic -BlockSizeBytes 1MB | Out-Null
        }

        New-VM -Name $n -Generation 2 -Path $vmHostPath -NoVHD `
            -MemoryStartupBytes ([int64]$Vm.Memory.StartupMB * 1MB) -SwitchName $Vm.SwitchName | Out-Null
        $created.VM = $true

        Set-VM -Name $n -ProcessorCount $Vm.ProcessorCount -AutomaticCheckpointsEnabled $false -CheckpointType $Vm.CheckpointType `
            -Notes ("Kerlab-Image={0}`r`nKerlab-Role={1}`r`nKerlab-DeployedOn={2}" -f $Vm.Image, $Vm.Role, (Get-Date -Format 'yyyy-MM-dd'))

        Set-KerlabVMMemory -Vm $Vm

        # Disques rattachés par Hyper-V : c'est ce qui donne à la VM le droit de les lire.
        Add-VMHardDiskDrive -VMName $n -Path $osVhd
        if ($Image.Os -eq 'Linux') { Add-VMHardDiskDrive -VMName $n -Path $seedVhd }
        if ([int]$Vm.DataDiskGB -gt 0) { Add-VMHardDiskDrive -VMName $n -Path $dataVhd }

        $osDrive = Get-VMHardDiskDrive -VMName $n | Where-Object { $_.Path -eq $osVhd }
        Set-VMFirmware -VMName $n -EnableSecureBoot On -SecureBootTemplate $secureBootTemplate -FirstBootDevice $osDrive
        $firmware = Get-VMFirmware -VMName $n
        if ("$($firmware.SecureBootTemplate)" -ne $secureBootTemplate) {
            throw "modèle Secure Boot non appliqué (observé : $($firmware.SecureBootTemplate))"
        }

        $nic = Get-VMNetworkAdapter -VMName $n
        Set-VMNetworkAdapter -VMNetworkAdapter $nic `
            -MacAddressSpoofing (ConvertTo-KerlabOnOff $Vm.MacAddressSpoofing) `
            -DhcpGuard (ConvertTo-KerlabOnOff $Vm.DhcpGuard) `
            -RouterGuard (ConvertTo-KerlabOnOff $Vm.RouterGuard)
        # Carte neuve en Untagged : le passage direct en accès est accepté.
        Set-VMNetworkAdapterVlan -VMNetworkAdapter $nic -Access -VlanId $Vm.VlanId

        Start-VM -Name $n
    }
    catch {
        $cause = $_.Exception.Message
        if ($created.VM) {
            Stop-VM -Name $n -TurnOff -Force -ErrorAction SilentlyContinue
            Remove-VM -Name $n -Force -ErrorAction SilentlyContinue
        }
        if ($created.Folder) {
            Remove-Item -LiteralPath $vmRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
        throw "création annulée, éléments créés par cette exécution supprimés. Cause : $cause"
    }
}

function Wait-KerlabPSDirect {
    # PowerShell Direct passe par le VMBus : ni réseau ni pare-feu, mais une VM démarrée
    # et un Windows qui a terminé son premier démarrage.
    param([string]$VMName, [pscredential]$Credential, [int]$TimeoutSeconds)
    $deadline  = (Get-Date).AddSeconds($TimeoutSeconds)
    $lastError = ''
    do {
        try {
            return New-PSSession -VMName $VMName -Credential $Credential -ErrorAction Stop
        }
        catch {
            $lastError = $_.Exception.Message
            Start-Sleep -Seconds 10
        }
    } while ((Get-Date) -lt $deadline)
    throw "PowerShell Direct indisponible après $TimeoutSeconds s. Dernière erreur : $lastError"
}

function Invoke-KerlabWindowsGuestSetup {
    # Configuration de l'invité Windows par PowerShell Direct, puis relevé des constats.
    param([hashtable]$Vm, [pscredential]$Credential, [int]$TimeoutSeconds)
    $n = $Vm.Name
    $session = Wait-KerlabPSDirect -VMName $n -Credential $Credential -TimeoutSeconds $TimeoutSeconds
    try {
        $facts = Invoke-Command -Session $session -ArgumentList @(
            $Vm.IPAddress, [int]$Vm.PrefixLength, $Vm.Gateway, @($Vm.DnsServers), ([int]$Vm.DataDiskGB -gt 0)
        ) -ScriptBlock {
            param($IPAddress, $PrefixLength, $Gateway, $DnsServers, $HasDataDisk)
            $ErrorActionPreference = 'Stop'

            # Réseau : une seule carte, adresse fixe du plan d'adressage.
            $adapter = @(Get-NetAdapter -Physical | Where-Object { $_.Status -eq 'Up' })[0]
            Set-NetIPInterface -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -Dhcp Disabled
            Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Remove-NetIPAddress -Confirm:$false
            New-NetIPAddress -InterfaceIndex $adapter.ifIndex -IPAddress $IPAddress `
                -PrefixLength $PrefixLength -DefaultGateway $Gateway | Out-Null
            Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $DnsServers

            # Disque de données : en ligne, GPT, NTFS, nom DATA.
            if ($HasDataDisk) {
                foreach ($disk in @(Get-Disk | Where-Object { $_.PartitionStyle -eq 'RAW' })) {
                    if ($disk.IsOffline) { Set-Disk -Number $disk.Number -IsOffline $false }
                    if ($disk.IsReadOnly) { Set-Disk -Number $disk.Number -IsReadOnly $false }
                    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
                    New-Partition -DiskNumber $disk.Number -UseMaximumSize -AssignDriveLetter |
                        Format-Volume -FileSystem NTFS -NewFileSystemLabel 'DATA' -Confirm:$false | Out-Null
                }
            }

            # Le fichier de réponses contient le mot de passe encodé : il ne doit pas rester.
            Remove-Item -LiteralPath 'C:\Windows\Panther\unattend.xml' -Force -ErrorAction SilentlyContinue

            # Activation de l'évaluation par Internet, puis relevé de la licence.
            $license = Get-CimInstance -ClassName SoftwareLicensingProduct `
                -Filter "PartialProductKey IS NOT NULL AND Name LIKE 'Windows%'"
            $activation = 'OK'
            try { $license | Invoke-CimMethod -MethodName Activate | Out-Null }
            catch { $activation = $_.Exception.Message }
            $license = Get-CimInstance -ClassName SoftwareLicensingProduct `
                -Filter "PartialProductKey IS NOT NULL AND Name LIKE 'Windows%'"

            $dataVolume = Get-Volume | Where-Object { $_.FileSystemLabel -eq 'DATA' } | Select-Object -First 1

            [pscustomobject]@{
                ComputerName  = $env:COMPUTERNAME
                UserLocale    = (Get-Culture).Name
                Keyboards     = ((Get-WinUserLanguageList).InputMethodTips | ForEach-Object { ($_ -split ':')[-1] }) -join ','
                IPAddress     = (Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4).IPAddress -join ', '
                DataVolume    = if ($dataVolume) { '{0}: {1}' -f $dataVolume.DriveLetter, $dataVolume.FileSystem } else { 'Absent' }
                UnattendLeft  = Test-Path -LiteralPath 'C:\Windows\Panther\unattend.xml'
                LicenseStatus = [int]$license.LicenseStatus
                GraceMinutes  = [int]$license.GracePeriodRemaining
                Activation    = $activation
            }
        }
    }
    finally {
        Remove-PSSession -Session $session
    }

    New-KerlabEcart $n 'Invite.Nom'          $n            $facts.ComputerName  'A verifier'
    New-KerlabEcart $n 'Invite.Region'       'fr-FR'       $facts.UserLocale    'A verifier'
    New-KerlabEcart $n 'Invite.Claviers'     '0000040C'    $facts.Keyboards     'A verifier'
    New-KerlabEcart $n 'Invite.IP'           $Vm.IPAddress $facts.IPAddress     'A verifier'
    New-KerlabEcart $n 'Invite.Unattend'     'Supprimé'    $(if ($facts.UnattendLeft) { 'Présent' } else { 'Supprimé' }) 'A verifier'
    if ([int]$Vm.DataDiskGB -gt 0) {
        New-KerlabEcart $n 'Invite.DisqueDonnees' 'NTFS' (($facts.DataVolume -split ' ')[-1]) 'A verifier'
    }
    if ($facts.LicenseStatus -eq 1) { $licenseObserved = 'Licensed' }
    else { $licenseObserved = "Statut $($facts.LicenseStatus) ($($facts.Activation))" }
    New-KerlabEcart $n 'Invite.Licence' 'Licensed' $licenseObserved 'A verifier'

    # Registre : date d'expiration de l'évaluation, à reporter dans l'inventaire (EvalExpiresOn).
    $expiresOn = (Get-Date).AddMinutes($facts.GraceMinutes).ToString('yyyy-MM-dd')
    $record = New-KerlabEcart $n 'Registre.EvalExpiresOn' $expiresOn $expiresOn 'Aucun'
    $record.Action = 'À reporter'
    $record
}

function Set-KerlabVMMemory {
    # Applique la mémoire de l'inventaire (VM éteinte).
    param([hashtable]$Vm)
    if ($Vm.Memory.Mode -eq 'Dynamic') {
        Set-VMMemory -VMName $Vm.Name -DynamicMemoryEnabled $true -Buffer 20 `
            -MinimumBytes ([int64]$Vm.Memory.MinimumMB * 1MB) `
            -StartupBytes ([int64]$Vm.Memory.StartupMB * 1MB) `
            -MaximumBytes ([int64]$Vm.Memory.MaximumMB * 1MB)
    }
    else {
        Set-VMMemory -VMName $Vm.Name -DynamicMemoryEnabled $false -StartupBytes ([int64]$Vm.Memory.StartupMB * 1MB)
    }
}

function Repair-KerlabVM {
    # Corrige les écarts corrigeables d'une VM existante.
    # Renvoie une table : élément -> action menée (Corrigé, Arrêt requis…, Échec…).
    [CmdletBinding(SupportsShouldProcess)]
    param([hashtable]$Vm, [object[]]$Ecarts, [switch]$Force)
    $n       = $Vm.Name
    $actions = @{}
    $toFix   = @($Ecarts | Where-Object { $_.Ecart -eq 'Corrigeable' })
    $online  = @($toFix | Where-Object { -not $_.ArretRequis })
    $offline = @($toFix | Where-Object { $_.ArretRequis })

    # 1. Corrections à chaud, une action par élément.
    foreach ($ecart in $online) {
        if (-not $PSCmdlet.ShouldProcess($n, "Corriger $($ecart.Element) : $($ecart.Observe) -> $($ecart.Attendu)")) { continue }
        try {
            $nic = @(Get-VMNetworkAdapter -VMName $n)[0]
            switch ($ecart.Element) {
                'Commutateur' {
                    Connect-VMNetworkAdapter -VMNetworkAdapter $nic -SwitchName $Vm.SwitchName
                }
                'PointsDeControle' {
                    Set-VM -Name $n -CheckpointType $Vm.CheckpointType
                }
                'VLAN' {
                    # Depuis un trunk, le passage direct en accès est refusé (0x80070057).
                    $mode = "$((Get-VMNetworkAdapterVlan -VMNetworkAdapter $nic).OperationMode)"
                    if ($mode -ne 'Untagged' -and $mode -ne 'Access') {
                        Set-VMNetworkAdapterVlan -VMNetworkAdapter $nic -Untagged
                    }
                    Set-VMNetworkAdapterVlan -VMNetworkAdapter $nic -Access -VlanId $Vm.VlanId
                }
                'MacAddressSpoofing' {
                    Set-VMNetworkAdapter -VMNetworkAdapter $nic -MacAddressSpoofing (ConvertTo-KerlabOnOff $Vm.MacAddressSpoofing)
                }
                'DhcpGuard' {
                    Set-VMNetworkAdapter -VMNetworkAdapter $nic -DhcpGuard (ConvertTo-KerlabOnOff $Vm.DhcpGuard)
                }
                'RouterGuard' {
                    Set-VMNetworkAdapter -VMNetworkAdapter $nic -RouterGuard (ConvertTo-KerlabOnOff $Vm.RouterGuard)
                }
                'DisqueDonneesGB' {
                    $dataPath = Join-Path (Get-VM -Name $n).Path ('Virtual Hard Disks\{0}-data.vhdx' -f $n)
                    if (Test-Path -LiteralPath $dataPath) {
                        throw "$dataPath existe sans être rattaché : vérification manuelle (il peut contenir des données)"
                    }
                    New-VHD -Path $dataPath -SizeBytes ([int64]$Vm.DataDiskGB * 1GB) -Dynamic -BlockSizeBytes 1MB | Out-Null
                    Add-VMHardDiskDrive -VMName $n -Path $dataPath
                }
                default { throw "aucune correction prévue pour $($ecart.Element)" }
            }
            $actions[$ecart.Element] = 'Corrigé'
        }
        catch {
            $actions[$ecart.Element] = "Échec : $($_.Exception.Message)"
        }
    }

    # 2. Corrections VM arrêtée (vCPU, mémoire) : jamais d'arrêt sans autorisation.
    if ($offline.Count -eq 0) { return $actions }
    $labels = ($offline | ForEach-Object { $_.Element }) -join ', '
    $state  = "$((Get-VM -Name $n).State)"

    if ($state -ne 'Off' -and $state -ne 'Running') {
        foreach ($ecart in $offline) { $actions[$ecart.Element] = "Arrêt requis (état $state)" }
        return $actions
    }
    if (-not $PSCmdlet.ShouldProcess($n, "Appliquer, VM arrêtée : $labels")) { return $actions }

    $wasRunning = ($state -eq 'Running')
    if ($wasRunning) {
        $confirmed = [bool]$Force
        if (-not $confirmed) {
            # Sans personne pour répondre (tâche planifiée, -NonInteractive), la question échoue : refus.
            try { $confirmed = $PSCmdlet.ShouldContinue("Arrêter $n pour appliquer : $labels, puis la redémarrer ?", 'Interruption de service') }
            catch { $confirmed = $false }
        }
        if (-not $confirmed) {
            foreach ($ecart in $offline) { $actions[$ecart.Element] = 'Arrêt requis (non confirmé)' }
            return $actions
        }
        try {
            # Arrêt propre par le service d'arrêt de l'invité (-Force : sans attendre les applications), jamais -TurnOff.
            Stop-VM -Name $n -Force
        }
        catch {
            foreach ($ecart in $offline) { $actions[$ecart.Element] = "Échec : arrêt impossible ($($_.Exception.Message))" }
            return $actions
        }
    }

    try {
        if (@($offline | Where-Object { $_.Element -eq 'ProcessorCount' }).Count -gt 0) {
            Set-VMProcessor -VMName $n -Count $Vm.ProcessorCount
        }
        if (@($offline | Where-Object { $_.Element -like 'Memoire.*' }).Count -gt 0) {
            Set-KerlabVMMemory -Vm $Vm
        }
        foreach ($ecart in $offline) { $actions[$ecart.Element] = 'Corrigé' }
    }
    catch {
        foreach ($ecart in $offline) { $actions[$ecart.Element] = "Échec : $($_.Exception.Message)" }
    }
    finally {
        if ($wasRunning) { Start-VM -Name $n }
    }
    $actions
}

function Wait-KerlabGuestIP {
    # Attend que l'invité annonce son IP à Hyper-V (échange de paires clé-valeur).
    param([hashtable]$Vm, [int]$TimeoutSeconds)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $observed = ''
    do {
        $ips = @((Get-VMNetworkAdapter -VMName $Vm.Name).IPAddresses |
            Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}$' })
        $observed = $ips -join ', '
        if ($ips -contains $Vm.IPAddress) { break }
        Start-Sleep -Seconds 5
    } while ((Get-Date) -lt $deadline)
    if (-not $observed) { $observed = "Aucune après $TimeoutSeconds s" }
    New-KerlabEcart $Vm.Name 'IP (vue par Hyper-V)' $Vm.IPAddress $observed 'A verifier'
}

# ---------------------------------------------------------------------------
# Programme principal
# ---------------------------------------------------------------------------

if (-not (Test-Path -LiteralPath $InventoryPath)) {
    Write-Error "Inventaire introuvable : $InventoryPath" -ErrorAction Continue
    exit 2
}

try {
    $inventory = Import-PowerShellDataFile -LiteralPath $InventoryPath
}
catch {
    Write-Error "Inventaire illisible : $($_.Exception.Message)" -ErrorAction Continue
    exit 2
}

$missing = @('Images', 'Defaults', 'VMs' | Where-Object { -not $inventory.ContainsKey($_) })
if ($missing.Count -gt 0) {
    Write-Error ("Section(s) absente(s) de l'inventaire : {0}" -f ($missing -join ', ')) -ErrorAction Continue
    exit 2
}

$vms = @(foreach ($entry in $inventory.VMs) { Merge-KerlabSetting -Defaults $inventory.Defaults -Vm $entry })

$inventoryErrors = @(Test-KerlabInventory -Inventory $inventory -Vms $vms)
if ($inventoryErrors.Count -gt 0) {
    foreach ($message in $inventoryErrors) { Write-Error $message -ErrorAction Continue }
    Write-Warning ("Inventaire invalide ({0} erreur(s)) : aucune comparaison effectuée." -f $inventoryErrors.Count)
    exit 2
}

if ($Name) {
    $unknown = @($Name | Where-Object { $_ -notin $vms.Name })
    if ($unknown.Count -gt 0) {
        Write-Error ("VM absente(s) de l'inventaire : {0}" -f ($unknown -join ', ')) -ErrorAction Continue
        exit 2
    }
    $vms = @($vms | Where-Object { $_.Name -in $Name })
}

$results = New-Object System.Collections.Generic.List[object]
$failed  = $false

foreach ($vm in $vms) {
    $ecarts   = @(Compare-KerlabVM -Vm $vm)
    $toCreate = ($ecarts.Count -eq 1 -and $ecarts[0].Ecart -eq 'A creer')
    $image    = $inventory.Images[$vm.Image]

    if ($toCreate -and $PSCmdlet.ShouldProcess($vm.Name, "Créer la VM depuis l'image $($vm.Image)")) {
        if ($image.Os -eq 'Windows' -and -not $AdministratorCredential) {
            $AdministratorCredential = Get-Credential -UserName 'Administrator' `
                -Message 'Mot de passe du compte Administrator des VM Windows Kerlab'
            if (-not $AdministratorCredential -or $AdministratorCredential.Password.Length -eq 0) {
                Write-Error "$($vm.Name) : mot de passe Administrator vide, création abandonnée." -ErrorAction Continue
                $failed = $true
                $ecarts[0].Action = 'Échec'
                $results.Add($ecarts[0])
                continue
            }
        }

        try {
            New-KerlabGuestVM -Vm $vm -Image $image -Credential $AdministratorCredential
        }
        catch {
            $failed = $true
            $ecarts[0].Action = 'Échec'
            $results.Add($ecarts[0])
            Write-Error "$($vm.Name) : $($_.Exception.Message)" -ErrorAction Continue
            continue
        }

        $ecarts[0].Action = 'Créée'
        $results.Add($ecarts[0])
        foreach ($ecart in @(Compare-KerlabVM -Vm $vm)) { $results.Add($ecart) }

        # Après le démarrage, la VM est conservée même en cas d'échec : elle sert au diagnostic.
        try {
            if ($image.Os -eq 'Windows') {
                foreach ($fact in @(Invoke-KerlabWindowsGuestSetup -Vm $vm -Credential $AdministratorCredential -TimeoutSeconds $GuestTimeoutSeconds)) {
                    $results.Add($fact)
                }
            }
            $results.Add((Wait-KerlabGuestIP -Vm $vm -TimeoutSeconds $GuestTimeoutSeconds))
        }
        catch {
            $failed = $true
            Write-Error "$($vm.Name) : VM créée et démarrée, configuration de l'invité en échec : $($_.Exception.Message)" -ErrorAction Continue
        }
        continue
    }

    if (@($ecarts | Where-Object { $_.Ecart -eq 'Corrigeable' }).Count -gt 0) {
        $actions = Repair-KerlabVM -Vm $vm -Ecarts $ecarts -Force:$Force
        if ($actions.Count -gt 0) {
            # Vérification : on rend l'état observé après correction, pas l'état supposé.
            foreach ($final in @(Compare-KerlabVM -Vm $vm)) {
                if ($actions.ContainsKey($final.Element)) {
                    $action = $actions[$final.Element]
                    if ($action -eq 'Corrigé' -and $final.Ecart -ne 'Aucun') { $action = 'Échec (vérification)' }
                    if ($action -like 'Échec*') {
                        $failed = $true
                        Write-Error "$($vm.Name) : $($final.Element) : $action" -ErrorAction Continue
                    }
                    $final.Action = $action
                }
                $results.Add($final)
            }
            continue
        }
    }

    foreach ($ecart in $ecarts) { $results.Add($ecart) }
}

$results

if ($failed) { exit 2 }
if (@($results | Where-Object { $_.Ecart -ne 'Aucun' -and $_.Action -ne 'Créée' }).Count -gt 0) { exit 1 }
exit 0
