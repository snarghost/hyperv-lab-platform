#Requires -Version 5.1
#Requires -Modules @{ ModuleName = 'Pester'; RequiredVersion = '6.3.0' }

# Tests de la forme des fichiers du dépôt (ADR-003), sans Hyper-V et sans droits d'administration.

BeforeDiscovery {
    # La liste des fichiers est relue à chaque exécution : un nouveau script est testé sans rien ajouter ici.
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $allFiles = foreach ($folder in 'scripts', 'inventory', 'tests') {
        Get-ChildItem -Path (Join-Path $repoRoot $folder) -File -Recurse |
            ForEach-Object { @{ Fichier = "$folder/$($_.Name)"; Chemin = $_.FullName; Extension = $_.Extension } }
    }
    $powerShellFiles = @($allFiles | Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' })
    $shellFiles      = @($allFiles | Where-Object { $_.Extension -eq '.sh' })
}

Describe 'Fichiers PowerShell' {
    It '<Fichier> n''a aucune erreur de syntaxe' -ForEach $powerShellFiles {
        $tokens = $null
        $parseErrors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($Chemin, [ref]$tokens, [ref]$parseErrors) | Out-Null
        $parseErrors | Should -BeNullOrEmpty
    }

    It '<Fichier> est en UTF-8 avec BOM' -ForEach $powerShellFiles {
        # Sans BOM, Windows PowerShell 5.1 lit le fichier en ANSI et déforme les accents.
        $bytes = [System.IO.File]::ReadAllBytes($Chemin)
        $bytes[0..2] -join ' ' | Should -Be '239 187 191'
    }
}

Describe 'Scripts Linux' {
    It '<Fichier> a des fins de ligne Linux (LF)' -ForEach $shellFiles {
        # Un retour chariot (13) empêche Bash d'exécuter le script.
        [System.IO.File]::ReadAllBytes($Chemin) -contains 13 | Should -BeFalse
    }
}
