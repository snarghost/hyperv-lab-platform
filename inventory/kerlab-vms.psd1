# Inventaire des VM Kerlab : état voulu, lu par scripts/New-KerlabVM.ps1.
# Aucun secret ici : les mots de passe sont demandés à l'exécution.
@{
    # Images de référence (jalon 4, ADR-007), en lecture seule sur D:.
    Images = @{
        'ws2025-core'    = @{ Os = 'Windows'; Path = 'D:\Hyper-V\Images\ws2025-std-core-26100.34034-20261217.vhdx' }
        'ws2025-desktop' = @{ Os = 'Windows'; Path = 'D:\Hyper-V\Images\ws2025-std-desktop-26100.34034-20261218.vhdx' }
        'ubuntu-2604'    = @{ Os = 'Linux';   Path = 'D:\Hyper-V\Images\ubuntu-26.04.1-server-20261218.vhdx' }
    }

    # Valeurs communes, qu'une VM peut redéfinir.
    Defaults = @{
        SwitchName        = 'Kerlab-LAN'
        VlanId            = 10
        PrefixLength      = 24
        Gateway           = '10.10.10.1'
        DnsServers        = @('1.1.1.1', '9.9.9.9')   # Résolveurs publics jusqu'au DNS interne (P2)
        ProcessorCount    = 2
        CheckpointType    = 'Production'          # Cohérent (VSS), sans la mémoire ; jamais Standard sur un serveur
        ExportMaxAgeDays  = 30                    # Âge maximal du dernier export, en jours ; 0 = aucun export exigé
        # Profil de protection des cartes (ADR-006)
        MacAddressSpoofing = $false
        DhcpGuard          = $true
        RouterGuard        = $true
        # Clé publique SSH injectée dans les VM Linux (chemin relatif au profil Windows)
        SshPublicKeyFile  = '.ssh\kerlab_ed25519.pub'
        LinuxAdminUser    = 'adm-zz'
    }

    VMs = @(
        @{
            Name        = 'KER-TST01'
            Role        = 'Test du déploiement Linux'
            Image       = 'ubuntu-2604'
            IPAddress   = '10.10.10.11'
            Memory      = @{ Mode = 'Dynamic'; StartupMB = 2048; MinimumMB = 512; MaximumMB = 4096 }
            DataDiskGB  = 0
            ExportMaxAgeDays = 0                 # Aucune donnée : la VM se reconstruit depuis l'inventaire
            # Registre : rempli après le déploiement
            DeployedOn  = '2026-12-21'
        }
        @{
            Name        = 'KER-TST02'
            Role        = 'Test du déploiement Windows Core'
            Image       = 'ws2025-core'
            IPAddress   = '10.10.10.12'
            Memory      = @{ Mode = 'Static'; StartupMB = 4096 }
            DataDiskGB  = 10                     # Disque de données séparé du système
            # Registre : rempli après le déploiement et l'activation (slmgr /dlv)
            DeployedOn  = '2026-12-21'
            EvalExpiresOn = '2027-06-19'
        }
    )
}
