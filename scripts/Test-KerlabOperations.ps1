#Requires -Version 5.1
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Contrôle l'exploitation courante des VM Kerlab : points de contrôle, exports, licences, disques.

.DESCRIPTION
    Constate et signale, ne modifie rien. Renvoie un objet par contrôle :
      Cible, Controle, Attendu, Observe, Statut

    Contrôles :
      Points de contrôle   aucun point de contrôle plus ancien que MaxCheckpointAgeDays (toutes les VM de l'hôte) ;
      Disques .avhdx       aucun fichier .avhdx sans point de contrôle (fusion incomplète, fichier oublié) ;
      Dernier export       export complet plus récent que ExportMaxAgeDays (inventaire ; 0 = aucun export exigé) ;
      Licence évaluation   expiration (EvalExpiresOn, inventaire) à plus de EvalWarningDays jours ;
      Surallocation        espace restant positif si tous les disques du volume des VM étaient pleins.

    L'espace libre du volume des VM est contrôlé par Test-KerlabHost.ps1.

    Valeurs de Statut :
      OK      conforme ;
      KO      écart à traiter ;
      Erreur  contrôle impossible : l'état réel est inconnu.

.PARAMETER InventoryPath
    Chemin de l'inventaire. Par défaut : inventory\kerlab-vms.psd1 à la racine du dépôt.

.PARAMETER ExportRoot
    Racine des exports. Un export est rangé dans <ExportRoot>\<AAAA-MM-JJ>\<nom de la VM>.

.PARAMETER VmVolume
    Volume des VM, pour le calcul de surallocation (ADR-002).

.PARAMETER MaxCheckpointAgeDays
    Âge maximal d'un point de contrôle, en jours.

.PARAMETER EvalWarningDays
    Délai d'alerte avant l'expiration d'une évaluation Windows, en jours.

.EXAMPLE
    .\scripts\Test-KerlabOperations.ps1 | Format-Table -AutoSize

.EXAMPLE
    .\scripts\Test-KerlabOperations.ps1 | Where-Object Statut -ne 'OK'
    N'affiche que les écarts et les contrôles impossibles.

.EXAMPLE
    powershell.exe -NoProfile -Command "& '.\scripts\Test-KerlabOperations.ps1' | Format-Table -AutoSize | Out-String -Width 300; exit `$LASTEXITCODE"
    Exécution non interactive (Planificateur de tâches, supervision).

.NOTES
    Codes de sortie : 0 tout est conforme ; 1 au moins un écart ; 2 au moins un contrôle impossible.
    La date d'un export est celle de son dossier ; la présence des fichiers est contrôlée, pas leur
    contenu : seule une restauration prouve qu'un export est utilisable.
    Pendant une sauvegarde ou une fusion, un fichier .avhdx peut être signalé à titre transitoire.
    Compatible Windows PowerShell 5.1 et PowerShell 7.6 (ADR-003).

.OUTPUTS
    PSCustomObject (Cible, Controle, Attendu, Observe, Statut)
#>
[CmdletBinding()]
param(
    [string]$InventoryPath = (Join-Path (Split-Path -Path $PSScriptRoot -Parent) 'inventory\kerlab-vms.psd1'),
    [string]$ExportRoot = 'D:\Hyper-V\Exports',
    [string]$VmVolume = 'C:',
    [int]$MaxCheckpointAgeDays = 3,
    [int]$EvalWarningDays = 30
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-Check {
    # Exécute un contrôle isolé. Le bloc -Test renvoie @{ Observe = <valeur lue> ; Ok = <$true|$false> }.
    # Une exception donne le statut Erreur : ne pas pouvoir vérifier n'est pas la même chose qu'un écart.
    param(
        [Parameter(Mandatory)][string]$Target,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Expected,
        [Parameter(Mandatory)][scriptblock]$Test
    )
    try {
        $result   = & $Test
        $observed = [string]$result.Observe
        if ($result.Ok) { $status = 'OK' } else { $status = 'KO' }
    }
    catch {
        $observed = $_.Exception.Message
        $status   = 'Erreur'
    }
    [pscustomobject]@{
        Cible    = $Target
        Controle = $Name
        Attendu  = $Expected
        Observe  = $observed
        Statut   = $status
    }
}

function ConvertFrom-KerlabDate {
    # Date AAAA-MM-JJ ; $null si le texte n'en est pas une.
    param([string]$Text)
    $date = [datetime]::MinValue
    $ok = [datetime]::TryParseExact($Text, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::None, [ref]$date)
    if ($ok) { $date } else { $null }
}

function Get-KerlabDiskChain {
    # Chemin d'un disque, puis ceux de ses parents (.avhdx -> .avhdx -> .vhdx).
    param([string]$Path)
    while ($Path) {
        $Path
        $Path = [string](Get-VHD -Path $Path).ParentPath
    }
}

# ---------------------------------------------------------------------------
# Inventaire et VM de l'hôte
# ---------------------------------------------------------------------------

try {
    $inventory = Import-PowerShellDataFile -LiteralPath $InventoryPath
    $entries = @(foreach ($vm in $inventory.VMs) {
        $merged = @{}
        foreach ($key in $inventory.Defaults.Keys) { $merged[$key] = $inventory.Defaults[$key] }
        foreach ($key in $vm.Keys) { $merged[$key] = $vm[$key] }
        if ($null -eq $merged['ExportMaxAgeDays'] -or [int]$merged['ExportMaxAgeDays'] -lt 0) {
            throw "$($vm.Name) : ExportMaxAgeDays manquant ou négatif"
        }
        if (-not $inventory.Images.ContainsKey([string]$merged['Image'])) {
            throw "$($vm.Name) : image inconnue '$($merged['Image'])'"
        }
        $merged
    })
    $hostVms = @(Get-VM)
}
catch {
    Write-Error "Contrôle impossible : $($_.Exception.Message)" -ErrorAction Continue
    exit 2
}

$today = (Get-Date).Date

# ---------------------------------------------------------------------------
# Contrôles
# ---------------------------------------------------------------------------

$results = @(
    # 1. Points de contrôle anciens
    foreach ($hostVm in $hostVms) {
        Invoke-Check -Target $hostVm.Name -Name 'Points de contrôle' -Expected "aucun de plus de $MaxCheckpointAgeDays j" -Test {
            $snapshots = @(Get-VMSnapshot -VM $hostVm | Sort-Object CreationTime)
            if ($snapshots.Count -eq 0) { return @{ Observe = 'aucun'; Ok = $true } }
            $age = ((Get-Date) - $snapshots[0].CreationTime).TotalDays
            @{ Observe = '{0}, le plus ancien : {1} ({2:N1} j)' -f $snapshots.Count, $snapshots[0].Name, $age
               Ok      = ($age -le $MaxCheckpointAgeDays) }
        }
    }

    # 2. Fichiers .avhdx sans point de contrôle
    Invoke-Check -Target 'Hôte' -Name 'Disques .avhdx' -Expected 'aucun sans point de contrôle' -Test {
        $found = @(Get-ChildItem -LiteralPath (Get-VMHost).VirtualMachinePath -Recurse -File -Filter '*.avhdx' |
            ForEach-Object { $_.FullName })
        $expectedFiles = @()
        foreach ($hostVm in $hostVms) {
            $attached  = @(Get-VMHardDiskDrive -VM $hostVm | Where-Object { $_.Path } | ForEach-Object { $_.Path })
            $found    += @($attached | Where-Object { $_ -like '*.avhdx' })
            $snapshots = @(Get-VMSnapshot -VM $hostVm)
            if ($snapshots.Count -gt 0) {
                $attached += @($snapshots | ForEach-Object { Get-VMHardDiskDrive -VMSnapshot $_ } |
                    Where-Object { $_.Path } | ForEach-Object { $_.Path })
                $expectedFiles += @($attached | Sort-Object -Unique | ForEach-Object { Get-KerlabDiskChain -Path $_ })
            }
        }
        $orphans = @($found | Sort-Object -Unique | Where-Object { $_ -notin $expectedFiles })
        if ($orphans.Count -eq 0) { return @{ Observe = 'aucun'; Ok = $true } }
        @{ Observe = ($orphans -join ' ; '); Ok = $false }
    }

    # 3. Dernier export complet (au moins un .vmcx et un disque)
    foreach ($entry in $entries) {
        $maxAge = [int]$entry.ExportMaxAgeDays
        if ($maxAge -eq 0) { $expectedText = 'non exigé' } else { $expectedText = "moins de $maxAge j" }
        Invoke-Check -Target $entry.Name -Name 'Dernier export' -Expected $expectedText -Test {
            if ($maxAge -eq 0) { return @{ Observe = 'non exigé (inventaire)'; Ok = $true } }
            $dates = @(foreach ($folder in Get-ChildItem -LiteralPath $ExportRoot -Directory) {
                $date = ConvertFrom-KerlabDate -Text $folder.Name
                if ($null -eq $date -or $date -gt $today) { continue }
                $exportPath = Join-Path $folder.FullName $entry.Name
                if (-not (Test-Path -LiteralPath $exportPath)) { continue }
                $files = @(Get-ChildItem -LiteralPath $exportPath -Recurse -File | ForEach-Object { $_.Extension })
                if ($files -contains '.vmcx' -and $files -contains '.vhdx') { $date }
            })
            if ($dates.Count -eq 0) { return @{ Observe = 'aucun export complet'; Ok = $false } }
            $last = ($dates | Sort-Object)[-1]
            $age  = ($today - $last).Days
            @{ Observe = '{0:yyyy-MM-dd} ({1} j)' -f $last, $age; Ok = ($age -lt $maxAge) }
        }
    }

    # 4. Expiration des évaluations Windows
    foreach ($entry in $entries) {
        if ($inventory.Images[$entry.Image].Os -ne 'Windows') { continue }
        Invoke-Check -Target $entry.Name -Name 'Licence évaluation' -Expected "plus de $EvalWarningDays j restants" -Test {
            $expiresOn = ConvertFrom-KerlabDate -Text ([string]$entry['EvalExpiresOn'])
            if ($null -eq $expiresOn) { return @{ Observe = "EvalExpiresOn absent ou invalide dans l'inventaire"; Ok = $false } }
            $left = ($expiresOn - $today).Days
            @{ Observe = '{0:yyyy-MM-dd} ({1} j restants)' -f $expiresOn, $left; Ok = ($left -gt $EvalWarningDays) }
        }
    }

    # 5. Surallocation : espace restant si tous les disques atteignaient leur taille maximale
    Invoke-Check -Target 'Hôte' -Name "Surallocation $VmVolume" -Expected '>= 0 Go si disques pleins' -Test {
        $growth = [int64]0
        foreach ($drive in @($hostVms | ForEach-Object { Get-VMHardDiskDrive -VM $_ } | Where-Object { $_.Path -like "$VmVolume*" })) {
            $vhd = Get-VHD -Path $drive.Path
            $growth += [math]::Max([int64]0, [int64]$vhd.Size - [int64]$vhd.FileSize)
        }
        $disk = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$VmVolume'"
        if (-not $disk) { throw "volume $VmVolume introuvable" }
        $left = [math]::Round(([int64]$disk.FreeSpace - $growth) / 1GB, 1)
        @{ Observe = "$left Go"; Ok = ($left -ge 0) }
    }
)

# Sortie pour les machines : les objets
$results

# Résumé pour l'humain, en plus des objets
$errorCount = @($results | Where-Object { $_.Statut -eq 'Erreur' }).Count
$koCount    = @($results | Where-Object { $_.Statut -eq 'KO' }).Count
Write-Host ("PowerShell {0} : {1} contrôles, {2} écart(s), {3} impossible(s)." -f $PSVersionTable.PSVersion, $results.Count, $koCount, $errorCount)

if ($errorCount -gt 0) { exit 2 }
if ($koCount -gt 0) { exit 1 }
exit 0
