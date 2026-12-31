#Requires -Version 5.1

<#
.SYNOPSIS
    Lance les tests Pester du dépôt.

.DESCRIPTION
    Deux familles de tests :
      Code      les scripts et l'inventaire, sans Hyper-V et sans droits d'administration ;
      Platform  l'hôte et les VM en service, en lecture seule. Session élevée requise,
                VM de l'inventaire démarrées.
    La version de Pester est fixée : un résultat ne dépend pas du poste qui lance les tests.

.PARAMETER Scope
    Code (par défaut), Platform ou All.

.EXAMPLE
    .\tests\Invoke-KerlabTest.ps1

    Teste les scripts et l'inventaire, avant un commit.

.EXAMPLE
    .\tests\Invoke-KerlabTest.ps1 -Scope Platform ; $LASTEXITCODE

    Teste la plateforme en service et affiche le code de sortie.

.NOTES
    Codes de sortie : 0 tous les tests réussis ; 1 au moins un échec ;
    2 tests impossibles (Pester absent, session non élevée, aucun test exécuté).
    Installation de Pester, dans une session élevée de Windows PowerShell 5.1 :
      Install-Module Pester -RequiredVersion 6.3.0 -Scope AllUsers -Force -SkipPublisherCheck
#>
[CmdletBinding()]
param(
    [ValidateSet('Code', 'Platform', 'All')]
    [string]$Scope = 'Code'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$pesterVersion = '6.3.0'

if ($Scope -ne 'Code') {
    $identity  = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object System.Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Error 'Les tests de la plateforme demandent une session élevée.' -ErrorAction Continue
        exit 2
    }
}

try {
    Import-Module Pester -RequiredVersion $pesterVersion
}
catch {
    Write-Error "Pester $pesterVersion indisponible : $($_.Exception.Message)" -ErrorAction Continue
    exit 2
}

$configuration = New-PesterConfiguration
$configuration.Run.Path = $PSScriptRoot
$configuration.Run.PassThru = $true
$configuration.Output.Verbosity = 'Detailed'
$configuration.Output.StackTraceVerbosity = 'None'
if ($Scope -eq 'Code')     { $configuration.Filter.ExcludeTag = 'Platform' }
if ($Scope -eq 'Platform') { $configuration.Filter.Tag = 'Platform' }

$run = Invoke-Pester -Configuration $configuration

if ($run.PassedCount + $run.FailedCount -eq 0) {
    Write-Error 'Aucun test exécuté.' -ErrorAction Continue
    exit 2
}
if ($run.Result -ne 'Passed') { exit 1 }
exit 0
