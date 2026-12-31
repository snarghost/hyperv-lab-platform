#Requires -Version 5.1
#Requires -Modules @{ ModuleName = 'Pester'; RequiredVersion = '6.3.0' }

# Tests de la plateforme réelle, en lecture seule : hôte, réseau virtuel, VM, exploitation.
# À lancer dans une session élevée, VM de l'inventaire démarrées :
#   .\tests\Invoke-KerlabTest.ps1 -Scope Platform

BeforeDiscovery {
    # Une série de tests par VM de l'inventaire : une nouvelle VM est testée sans rien ajouter ici.
    $inventoryPath = Join-Path (Split-Path -Path $PSScriptRoot -Parent) 'inventory\kerlab-vms.psd1'
    $inventoryVms = @(foreach ($vm in (Import-PowerShellDataFile -LiteralPath $inventoryPath).VMs) {
        @{ Name = $vm.Name; IPAddress = $vm.IPAddress }
    })
}

BeforeAll {
    $scriptsRoot = Join-Path (Split-Path -Path $PSScriptRoot -Parent) 'scripts'
}

Describe 'Conformité de la plateforme' -Tag 'Platform' {
    # Chaque test exige des résultats : un contrôle qui ne renvoie rien ne prouve rien.

    It 'l''hôte Hyper-V est conforme' {
        $results = @(& (Join-Path $scriptsRoot 'Test-KerlabHost.ps1') 6>$null)
        $exitCode = $LASTEXITCODE
        $results.Count | Should -BeGreaterThan 0
        $results | Where-Object { $_.Statut -ne 'OK' } |
            ForEach-Object { "$($_.Controle) : attendu $($_.Attendu), observé $($_.Observe)" } | Should -BeNullOrEmpty
        $exitCode | Should -Be 0
    }

    It 'le réseau virtuel est conforme' {
        $results = @(& (Join-Path $scriptsRoot 'Set-KerlabNetwork.ps1') -WhatIf)
        $results.Count | Should -BeGreaterThan 0
        $results | Where-Object { $_.Action -ne 'Aucune' } |
            ForEach-Object { "$($_.Element) : attendu $($_.Attendu), observé $($_.Observe)" } | Should -BeNullOrEmpty
    }

    It 'les VM sont conformes à l''inventaire' {
        $results = @(& (Join-Path $scriptsRoot 'New-KerlabVM.ps1') -WhatIf)
        $exitCode = $LASTEXITCODE
        $results.Count | Should -BeGreaterThan 0
        $results | Where-Object { $_.Ecart -ne 'Aucun' } |
            ForEach-Object { "$($_.VM), $($_.Element) : attendu $($_.Attendu), observé $($_.Observe)" } | Should -BeNullOrEmpty
        $exitCode | Should -Be 0
    }

    It 'l''exploitation est conforme (points de contrôle, exports, licences, disques)' {
        $results = @(& (Join-Path $scriptsRoot 'Test-KerlabOperations.ps1') 6>$null)
        $exitCode = $LASTEXITCODE
        $results.Count | Should -BeGreaterThan 0
        $results | Where-Object { $_.Statut -ne 'OK' } |
            ForEach-Object { "$($_.Cible), $($_.Controle) : attendu $($_.Attendu), observé $($_.Observe)" } | Should -BeNullOrEmpty
        $exitCode | Should -Be 0
    }
}

Describe 'Service rendu par <Name>' -Tag 'Platform' -ForEach $inventoryVms {
    It 'le système de la VM répond à Hyper-V' {
        # Pulsation envoyée par les services d'intégration : absente si la VM est éteinte ou bloquée.
        "$((Get-VM -Name $Name).Heartbeat)" | Should -BeLike 'Ok*'
    }

    It 'la VM utilise l''adresse <IPAddress>' {
        @((Get-VMNetworkAdapter -VMName $Name).IPAddresses) | Should -Contain $IPAddress
    }
}
