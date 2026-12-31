#Requires -Version 5.1
#Requires -Modules @{ ModuleName = 'Pester'; RequiredVersion = '6.3.0' }

# Tests du code de New-KerlabVM.ps1, sans Hyper-V et sans droits d'administration.
# Seules les fonctions du script sont chargées : son programme principal n'est jamais exécuté.

BeforeAll {
    $repoRoot   = Split-Path -Path $PSScriptRoot -Parent
    $scriptPath = Join-Path $repoRoot 'scripts\New-KerlabVM.ps1'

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
        # Valide un inventaire de deux VM correctes et renvoie les erreurs trouvées.
        # SecondVM remplace des valeurs de la seconde VM, pour y introduire une erreur.
        param([hashtable]$SecondVM = @{})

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
        }
        $first  = @{ Name = 'KER-TST91'; IPAddress = '10.10.10.91' }
        $second = Merge-KerlabSetting -Defaults @{ Name = 'KER-TST92'; IPAddress = '10.10.10.92' } -Vm $SecondVM
        $vms = @(foreach ($vm in $first, $second) { Merge-KerlabSetting -Defaults $inventory.Defaults -Vm $vm })
        Test-KerlabInventory -Inventory $inventory -Vms $vms
    }
}

Describe 'Validation de l''inventaire' {
    It 'accepte deux VM correctes' {
        @(Get-InventoryError) | Should -BeNullOrEmpty
    }

    # Chaque cas contient une seule erreur : le script doit la signaler, et elle seule.
    It 'refuse <Cas>' -ForEach @(
        @{ Cas = 'une adresse IP en double';               SecondVM = @{ IPAddress = '10.10.10.91' };       Message = '*10.10.10.91 déjà attribuée à KER-TST91*' }
        @{ Cas = 'un nom en double';                       SecondVM = @{ Name = 'KER-TST91' };              Message = '*nom en double*' }
        @{ Cas = 'un nom hors convention';                 SecondVM = @{ Name = 'SRV-01' };                 Message = '*nom non conforme*' }
        @{ Cas = 'une image inconnue';                     SecondVM = @{ Image = 'image-absente' };         Message = '*image inconnue*' }
        @{ Cas = 'une adresse IP mal écrite';              SecondVM = @{ IPAddress = '10.10.10.300' };      Message = '*adresse IP invalide*' }
        @{ Cas = 'une adresse d''un autre sous-réseau';    SecondVM = @{ IPAddress = '10.10.20.92' };       Message = '*hors du sous-réseau*' }
        @{ Cas = 'une adresse de la plage DHCP';           SecondVM = @{ IPAddress = '10.10.10.150' };      Message = '*hors de la plage*' }
        @{ Cas = 'un point de contrôle de type Standard';  SecondVM = @{ CheckpointType = 'Standard' };     Message = '*CheckpointType*' }
        @{ Cas = 'une mémoire dynamique incohérente';      SecondVM = @{ Memory = @{ Mode = 'Dynamic'; StartupMB = 1024; MinimumMB = 2048; MaximumMB = 4096 } }; Message = '*mémoire incohérente*' }
    ) {
        $errors = @(Get-InventoryError -SecondVM $SecondVM)
        $errors.Count | Should -Be 1
        $errors[0] | Should -BeLike $Message
    }

    It 'accepte l''inventaire réel du dépôt' {
        $inventory = Import-PowerShellDataFile -LiteralPath (Join-Path $repoRoot 'inventory\kerlab-vms.psd1')
        # La présence des images et de la clé SSH dépend de l'hôte : elle se contrôle sur la plateforme.
        foreach ($image in $inventory.Images.Values) { $image.Path = $imagePath }
        $vms = @(foreach ($vm in $inventory.VMs) { Merge-KerlabSetting -Defaults $inventory.Defaults -Vm $vm })
        $errors = @(Test-KerlabInventory -Inventory $inventory -Vms $vms)
        $errors | Where-Object { $_ -notlike '*clé SSH publique introuvable*' } | Should -BeNullOrEmpty
    }
}
