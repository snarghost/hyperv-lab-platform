#Requires -Version 5.1
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Vérifie la conformité de l'hôte Hyper-V de la plateforme Kerlab.

.DESCRIPTION
    Compare l'état observé de l'hôte à l'état attendu : version de Windows,
    hyperviseur, fonctionnalités Hyper-V, service de gestion des VM, chemins
    par défaut, arborescence, permissions NTFS et espace libre.
    Le script ne modifie rien. Il renvoie un objet par contrôle et se termine
    avec le code 0 si tout est conforme, 1 sinon.
    Compatible Windows PowerShell 5.1 et PowerShell 7.6 (ADR-003).

.PARAMETER MinFreeSpaceGB
    Espace libre minimal sur le volume des VM, en Go (ADR-002).

.EXAMPLE
    .\scripts\Test-KerlabHost.ps1
    Lance tous les contrôles et affiche le résultat.

.EXAMPLE
    .\scripts\Test-KerlabHost.ps1 | Where-Object Statut -eq 'KO'
    N'affiche que les contrôles non conformes.

.EXAMPLE
    powershell.exe -NoProfile -Command "& '.\scripts\Test-KerlabHost.ps1' | Format-Table -AutoSize | Out-String -Width 300; exit `$LASTEXITCODE"
    Exécution non interactive (Planificateur de tâches, CI). Le résultat est
    converti en texte avant la fin du processus, et le code de sortie du
    script est transmis à l'appelant. Le caractère d'échappement devant
    $LASTEXITCODE n'est nécessaire que si la commande est tapée dans PowerShell.

.NOTES
    Lancé avec -File, ou avec -Command sans Out-String, le tableau n'est pas
    affiché : le processus se termine avant l'affichage différé du tableau.
    Le code de sortie reste correct.

.OUTPUTS
    PSCustomObject (Controle, Attendu, Observe, Statut)
#>
[CmdletBinding()]
param(
    [int]$MinBuild = 26300,
    [string]$VmPath = 'C:\Hyper-V\VMs',
    [string[]]$RequiredFolders = @('C:\Hyper-V\VMs', 'D:\Hyper-V\ISO', 'D:\Hyper-V\Exports'),
    [string[]]$HardenedRoots = @('C:\Hyper-V', 'D:\Hyper-V'),
    # Système, Administrateurs, Administrateurs Hyper-V
    [string[]]$ExpectedSids = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-32-578'),
    [string]$VmVolume = 'C:',
    [int]$MinFreeSpaceGB = 70
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-Check {
    <#
        Exécute un contrôle isolé. Le bloc -Test renvoie une table de hachage
        @{ Observe = <valeur lue> ; Ok = <$true|$false> }.
        Une erreur n'arrête pas le script : le contrôle passe en KO avec son message.
    #>
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Expected,
        [Parameter(Mandatory)][scriptblock]$Test
    )
    try {
        $result   = & $Test
        $observed = [string]$result.Observe
        $passed   = [bool]$result.Ok
    }
    catch {
        $observed = "Erreur : $($_.Exception.Message)"
        $passed   = $false
    }
    [pscustomobject]@{
        Controle = $Name
        Attendu  = $Expected
        Observe  = $observed
        Statut   = if ($passed) { 'OK' } else { 'KO' }
    }
}

$results = @(
    # 1. Version de Windows supportée (lue par CIM, pas par WindowsProductName)
    Invoke-Check -Name 'Build de Windows' -Expected ">= $MinBuild" -Test {
        $build = [int](Get-CimInstance -ClassName Win32_OperatingSystem).BuildNumber
        @{ Observe = $build; Ok = ($build -ge $MinBuild) }
    }

    # 2. Hyperviseur chargé
    Invoke-Check -Name 'Hyperviseur' -Expected 'présent' -Test {
        $present = (Get-CimInstance -ClassName Win32_ComputerSystem).HypervisorPresent
        @{ Observe = $present; Ok = ($present -eq $true) }
    }

    # 3. Fonctionnalités Hyper-V (InstallState 1 = activée).
    #    CIM plutôt que Get-WindowsOptionalFeature : même résultat sous 5.1 et 7.6.
    Invoke-Check -Name 'Fonctionnalités Microsoft-Hyper-V*' -Expected '7 activées' -Test {
        $features = @(Get-CimInstance -ClassName Win32_OptionalFeature -Filter "Name LIKE 'Microsoft-Hyper-V%'")
        $enabled  = @($features | Where-Object { $_.InstallState -eq 1 })
        @{ Observe = "$($enabled.Count) activées sur $($features.Count)"
           Ok      = ($features.Count -eq 7 -and $enabled.Count -eq 7) }
    }

    # 4. Service de gestion des machines virtuelles
    Invoke-Check -Name 'Service vmms' -Expected 'Running / Automatic' -Test {
        $svc = Get-Service -Name vmms
        @{ Observe = "$($svc.Status) / $($svc.StartType)"
           Ok      = ($svc.Status -eq 'Running' -and $svc.StartType -eq 'Automatic') }
    }

    # 5. Chemins par défaut de l'hôte (ADR-002)
    Invoke-Check -Name 'Chemins par défaut (Get-VMHost)' -Expected "$VmPath (VM et VHDX)" -Test {
        $vmHost = Get-VMHost
        $vm  = $vmHost.VirtualMachinePath.TrimEnd('\')
        $vhd = $vmHost.VirtualHardDiskPath.TrimEnd('\')
        @{ Observe = "VM : $vm ; VHDX : $vhd"
           Ok      = ($vm -eq $VmPath -and $vhd -eq $VmPath) }
    }

    # 6. Arborescence
    foreach ($folder in $RequiredFolders) {
        Invoke-Check -Name "Dossier $folder" -Expected 'présent' -Test {
            $exists = Test-Path -LiteralPath $folder -PathType Container
            @{ Observe = $(if ($exists) { 'présent' } else { 'absent' }); Ok = $exists }
        }
    }

    # 7. Permissions NTFS des racines : héritage coupé, exactement les 3 ACE attendues,
    #    contrôle total, propagé aux sous-dossiers et fichiers (OI)(CI).
    foreach ($root in $HardenedRoots) {
        Invoke-Check -Name "ACL $root" -Expected "héritage coupé ; $($ExpectedSids -join ', ') en contrôle total" -Test {
            $acl = Get-Acl -LiteralPath $root
            # ACE explicites uniquement ($true, $false), identités exprimées en SID
            $rules = @($acl.GetAccessRules($true, $false, [System.Security.Principal.SecurityIdentifier]))
            $observedSids = (@($rules | ForEach-Object { $_.IdentityReference.Value }) | Sort-Object) -join ', '
            $wantedSids   = (@($ExpectedSids) | Sort-Object) -join ', '
            $fullControl  = [System.Security.AccessControl.FileSystemRights]::FullControl
            $inheritance  = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
            $badRules = @($rules | Where-Object {
                $_.AccessControlType -ne 'Allow' -or
                $_.FileSystemRights  -ne $fullControl -or
                $_.InheritanceFlags  -ne $inheritance
            })
            @{ Observe = "héritage coupé : $($acl.AreAccessRulesProtected) ; ACE : $observedSids"
               Ok      = ($acl.AreAccessRulesProtected -and
                          $observedSids -eq $wantedSids -and
                          $badRules.Count -eq 0) }
        }
    }

    # 8. Espace libre sur le volume des VM (seuil ADR-002)
    Invoke-Check -Name "Espace libre $VmVolume" -Expected ">= $MinFreeSpaceGB Go" -Test {
        $disk   = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$VmVolume'"
        $freeGB = [math]::Round($disk.FreeSpace / 1GB, 1)
        @{ Observe = "$freeGB Go"; Ok = ($freeGB -ge $MinFreeSpaceGB) }
    }
)

# Sortie pour les machines : les objets
$results

# Résumé pour l'humain, en plus des objets (jamais à leur place)
$failed = @($results | Where-Object Statut -eq 'KO').Count
Write-Host ("PowerShell {0} : {1} contrôles, {2} non conforme(s)." -f $PSVersionTable.PSVersion, $results.Count, $failed)

# Code de sortie : 0 = conforme, 1 = au moins un écart
exit $(if ($failed -gt 0) { 1 } else { 0 })
