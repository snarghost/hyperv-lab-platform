#Requires -Version 5.1
#Requires -Modules @{ ModuleName = 'Pester'; RequiredVersion = '6.3.0' }

# Tests du code de New-KerlabVM.ps1, sans Hyper-V et sans droits d'administration.
# Seules les fonctions du script sont chargées : son programme principal n'est jamais exécuté.

BeforeAll {
    $scriptPath = Join-Path (Split-Path -Path $PSScriptRoot -Parent) 'scripts\New-KerlabVM.ps1'

    # Lecture du script sans l'exécuter, puis chargement de ses fonctions.
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw "Erreur de syntaxe dans $scriptPath : $($parseErrors[0].Message)" }
    $functions = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)
    . ([scriptblock]::Create(($functions.Extent.Text -join "`n`n")))

    # Fichier vide qui tient lieu d'image de référence (dossier temporaire de Pester).
    $imagePath = Join-Path $TestDrive 'image-de-test.vhdx'
    New-Item -Path $imagePath -ItemType File | Out-Null

    function Get-InventoryError {
        # Construit un inventaire de deux VM avec les adresses données et renvoie les erreurs trouvées.
        param([string]$FirstIP, [string]$SecondIP)

        $inventory = @{
            Images   = @{ 'image-test' = @{ Os = 'Windows'; Path = $imagePath } }
            Defaults = @{
                Image          = 'image-test'
                Gateway        = '10.10.10.1'
                PrefixLength   = 24
                ProcessorCount = 2
                CheckpointType = 'Production'
                Memory         = @{ Mode = 'Static'; StartupMB = 2048 }
                DataDiskGB     = 0
            }
            VMs      = @(
                @{ Name = 'KER-TST91'; IPAddress = $FirstIP }
                @{ Name = 'KER-TST92'; IPAddress = $SecondIP }
            )
        }
        $vms = @(foreach ($vm in $inventory.VMs) { Merge-KerlabSetting -Defaults $inventory.Defaults -Vm $vm })
        Test-KerlabInventory -Inventory $inventory -Vms $vms
    }
}

Describe 'Validation de l''inventaire' {
    It 'accepte deux VM avec des adresses différentes' {
        $errors = @(Get-InventoryError -FirstIP '10.10.10.91' -SecondIP '10.10.10.92')
        $errors.Count | Should -Be 0
    }

    It 'refuse deux VM avec la même adresse IP' {
        $errors = @(Get-InventoryError -FirstIP '10.10.10.91' -SecondIP '10.10.10.91')
        $errors.Count | Should -Be 1
        $errors[0] | Should -BeLike '*10.10.10.91 déjà attribuée à KER-TST91*'
    }
}
