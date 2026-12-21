#Requires -Version 5.1
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Compare les VM Kerlab à l'état voulu décrit dans l'inventaire.

.DESCRIPTION
    Lit l'inventaire PSD1, applique les valeurs par défaut (Defaults) à chaque VM,
    valide l'inventaire, puis compare chaque VM existante à son état voulu,
    propriété par propriété. Ne modifie rien.

    Un inventaire invalide arrête le script avant toute comparaison (code 2).

    Renvoie un objet par élément contrôlé :
      VM, Element, Attendu, Observe, Ecart, ArretRequis
    Valeurs de Ecart :
      Aucun        conforme ;
      A creer      la VM n'existe pas ;
      Corrigeable  écart corrigeable sans recréer la VM (ArretRequis indique s'il faut l'arrêter) ;
      Structurel   écart qui demanderait de recréer la VM (génération, image, taille du disque
                   de données) : il n'est jamais corrigé automatiquement, il se traite par
                   remplacement côte à côte.

.PARAMETER InventoryPath
    Chemin de l'inventaire. Par défaut : inventory\kerlab-vms.psd1 à la racine du dépôt.

.PARAMETER Name
    Limite le contrôle aux VM indiquées (elles doivent figurer dans l'inventaire).

.EXAMPLE
    .\scripts\New-KerlabVM.ps1 | Format-Table -AutoSize

    Affiche tous les écarts.

.EXAMPLE
    .\scripts\New-KerlabVM.ps1 | Where-Object Ecart -ne 'Aucun' | Format-Table -AutoSize

    N'affiche que les écarts à traiter.

.EXAMPLE
    pwsh -NoProfile -File .\scripts\New-KerlabVM.ps1 -InventoryPath .\inventory\kerlab-vms.psd1

    Exécution non interactive : utiliser le code de sortie ($LASTEXITCODE). Pour un affichage,
    lancer plutôt : pwsh -NoProfile -Command "& .\scripts\New-KerlabVM.ps1 | Format-Table | Out-String -Width 300; exit `$LASTEXITCODE"

.NOTES
    Codes de sortie : 0 aucun écart ; 1 au moins un écart (dont une VM à créer) ; 2 inventaire invalide.
    L'adresse IP de l'invité n'est pas comparée : elle est injectée à la création
    (unattend.xml, NoCloud) et vérifiée dans l'invité.
    L'image d'origine est lue dans les notes de la VM (ligne Kerlab-Image=<clé>), écrites à la création.
    Le disque de données attendu est <dossier de la VM>\Virtual Hard Disks\<nom>-data.vhdx.
    Compatible Windows PowerShell 5.1 et PowerShell 7.6.
#>

[CmdletBinding()]
param(
    [string]$InventoryPath = (Join-Path (Split-Path -Path $PSScriptRoot -Parent) 'inventory\kerlab-vms.psd1'),
    [string[]]$Name
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Fonctions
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
        elseif (-not (Test-Path -LiteralPath $Inventory.Images[$vm.Image].Path)) {
            $errors.Add("$n : fichier d'image introuvable ($($Inventory.Images[$vm.Image].Path))")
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

    $mem = Get-VMMemory -VMName $n
    if ($mem.DynamicMemoryEnabled) { $modeObserved = 'Dynamic' } else { $modeObserved = 'Static' }
    New-KerlabEcart $n 'Memoire.Mode'       $Vm.Memory.Mode      $modeObserved                  'Corrigeable' $true
    New-KerlabEcart $n 'Memoire.DemarrageMB' $Vm.Memory.StartupMB ([int64]($mem.Startup / 1MB)) 'Corrigeable' $true
    # Minimum et maximum n'ont de sens qu'en mémoire dynamique, des deux côtés :
    # une VM statique garde des valeurs par défaut (maximum 1 To) qui ne s'appliquent pas.
    if ($Vm.Memory.Mode -eq 'Dynamic' -and $mem.DynamicMemoryEnabled) {
        New-KerlabEcart $n 'Memoire.MinimumMB' $Vm.Memory.MinimumMB ([int64]($mem.Minimum / 1MB)) 'Corrigeable' $true
        New-KerlabEcart $n 'Memoire.MaximumMB' $Vm.Memory.MaximumMB ([int64]($mem.Maximum / 1MB)) 'Corrigeable' $true
    }

    $nics = @(Get-VMNetworkAdapter -VMName $n)
    if ($nics.Count -ne 1) {
        New-KerlabEcart $n 'CartesReseau' 1 $nics.Count 'Corrigeable' $true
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

$results = @(foreach ($vm in $vms) { Compare-KerlabVM -Vm $vm })
$results

if (@($results | Where-Object { $_.Ecart -ne 'Aucun' }).Count -gt 0) { exit 1 }
exit 0
