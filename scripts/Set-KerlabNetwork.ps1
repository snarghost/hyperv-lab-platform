#Requires -RunAsAdministrator
#Requires -Modules Hyper-V

<#
.SYNOPSIS
    Met le réseau virtuel Kerlab de l'hôte Hyper-V dans l'état attendu.

.DESCRIPTION
    Script idempotent. Pour chaque élément (commutateur interne, VLAN de la carte de l'hôte,
    adresse de passerelle, absence de route par défaut sur cette carte, NAT), il lit l'état
    actuel, le compare à l'état attendu et n'agit que sur les écarts. Relancé sur un hôte
    conforme, il ne modifie rien.

    Règles appliquées :
    - il ne modifie que les éléments qu'il possède (noms Kerlab) ; un NAT étranger arrête le script ;
    - un changement de mode VLAN passe par -Untagged (le passage direct trunk vers accès échoue) ;
    - la recréation du NAT (préfixe incorrect) coupe brièvement l'accès Internet des VM :
      confirmation demandée, sauf avec -Force.

    Renvoie un objet par élément : Element, Attendu, Observe, Action
    (Aucune, Créé, Corrigé, À créer, À corriger, Refusé). Observe décrit l'état trouvé
    avant toute action : c'est la trace de la dérive corrigée.

.PARAMETER SwitchName
    Nom du commutateur interne (et de la carte de l'hôte qui lui est associée).

.PARAMETER NatName
    Nom du NAT WinNAT géré par le script.

.PARAMETER GatewayAddress
    Adresse de la carte de l'hôte, passerelle des VM.

.PARAMETER GatewayPrefixLength
    Longueur du préfixe de cette adresse.

.PARAMETER NatPrefix
    Préfixe interne traduit par le NAT (un seul préfixe par hôte avec WinNAT).

.PARAMETER HostVlanId
    VLAN de la carte de l'hôte, en mode accès.

.PARAMETER Force
    Recrée le NAT sans demander de confirmation (exécution non interactive).

.EXAMPLE
    .\scripts\Set-KerlabNetwork.ps1 -WhatIf
    Affiche les modifications prévues sans rien changer.

.EXAMPLE
    .\scripts\Set-KerlabNetwork.ps1 | Format-Table -AutoSize
    Applique l'état attendu et affiche le bilan par élément.

.EXAMPLE
    .\scripts\Set-KerlabNetwork.ps1 | Where-Object Action -ne 'Aucune'
    N'affiche que les éléments modifiés.

.NOTES
    Écrit pour Windows PowerShell 5.1, compatible PowerShell 7.6 (ADR-003).
    Le contrôle sans modification reste le rôle de Test-KerlabHost.ps1.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [string] $SwitchName = 'Kerlab-LAN',
    [string] $NatName = 'Kerlab-NAT',
    [string] $GatewayAddress = '10.10.10.1',
    [ValidateRange(8, 30)] [int] $GatewayPrefixLength = 24,
    [string] $NatPrefix = '10.10.0.0/16',
    [ValidateRange(1, 4094)] [int] $HostVlanId = 10,
    [switch] $Force
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function New-Resultat {
    param([string] $Element, [string] $Attendu, [string] $Observe, [string] $Action)
    [pscustomobject]@{ Element = $Element; Attendu = $Attendu; Observe = $Observe; Action = $Action }
}

$interfaceAlias = "vEthernet ($SwitchName)"

# 1. Commutateur interne (Hyper-V accepte deux commutateurs du même nom : on le refuse)
$switches = @(Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue)
if ($switches.Count -gt 1) {
    throw "Plusieurs commutateurs nommés '$SwitchName' ($($switches.Count)) : corriger à la main avant de relancer."
}
if ($switches.Count -eq 1) {
    if ($switches[0].SwitchType -ne 'Internal') {
        throw "Le commutateur '$SwitchName' est de type $($switches[0].SwitchType), et non Internal : corriger à la main."
    }
    New-Resultat 'Commutateur' "$SwitchName (Internal)" "$SwitchName (Internal)" 'Aucune'
}
elseif ($PSCmdlet.ShouldProcess($SwitchName, 'Créer le commutateur interne')) {
    New-VMSwitch -Name $SwitchName -SwitchType Internal | Out-Null
    $limite = (Get-Date).AddSeconds(15)
    while (-not (Get-NetAdapter -Name $interfaceAlias -ErrorAction SilentlyContinue)) {
        if ((Get-Date) -gt $limite) { throw "La carte '$interfaceAlias' n'apparaît pas après la création du commutateur." }
        Start-Sleep -Milliseconds 500
    }
    New-Resultat 'Commutateur' "$SwitchName (Internal)" 'absent' 'Créé'
}
else {
    New-Resultat 'Commutateur' "$SwitchName (Internal)" 'absent' 'À créer'
    return   # en simulation, la suite dépend d'un commutateur qui n'existe pas encore
}

# 2. VLAN de la carte de l'hôte (toujours repasser par Untagged avant un changement de mode)
$vlan = Get-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $SwitchName
$vlanAttendu = "Access $HostVlanId"
$vlanObserve = if ($vlan.OperationMode -eq 'Access') { "Access $($vlan.AccessVlanId)" } else { [string] $vlan.OperationMode }
if ($vlanObserve -eq $vlanAttendu) {
    New-Resultat 'VLAN carte hôte' $vlanAttendu $vlanObserve 'Aucune'
}
elseif ($PSCmdlet.ShouldProcess($interfaceAlias, "Passer en accès VLAN $HostVlanId (via Untagged)")) {
    Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $SwitchName -Untagged
    Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $SwitchName -Access -VlanId $HostVlanId
    New-Resultat 'VLAN carte hôte' $vlanAttendu $vlanObserve 'Corrigé'
}
else {
    New-Resultat 'VLAN carte hôte' $vlanAttendu $vlanObserve 'À corriger'
}

# 3. Adresse de passerelle (l'adresse APIPA disparaît d'elle-même)
$ipAttendue = "$GatewayAddress/$GatewayPrefixLength"
$ips = @(Get-NetIPAddress -InterfaceAlias $interfaceAlias -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.PrefixOrigin -ne 'WellKnown' })
$bonnes = @($ips | Where-Object { $_.IPAddress -eq $GatewayAddress -and $_.PrefixLength -eq $GatewayPrefixLength })
$autres = @($ips | Where-Object { -not ($_.IPAddress -eq $GatewayAddress -and $_.PrefixLength -eq $GatewayPrefixLength) })
$ipObservee = if ($ips.Count -gt 0) { ($ips | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" }) -join ', ' } else { 'aucune (APIPA)' }
if ($bonnes.Count -eq 1 -and $autres.Count -eq 0) {
    New-Resultat 'Adresse passerelle' $ipAttendue $ipObservee 'Aucune'
}
elseif ($PSCmdlet.ShouldProcess($interfaceAlias, "Configurer l'adresse $ipAttendue")) {
    foreach ($ip in $autres) { Remove-NetIPAddress -InputObject $ip -Confirm:$false }
    if ($bonnes.Count -eq 0) {
        New-NetIPAddress -InterfaceAlias $interfaceAlias -IPAddress $GatewayAddress -PrefixLength $GatewayPrefixLength | Out-Null
    }
    New-Resultat 'Adresse passerelle' $ipAttendue $ipObservee 'Corrigé'
}
else {
    New-Resultat 'Adresse passerelle' $ipAttendue $ipObservee 'À corriger'
}

# 4. Aucune route par défaut sur la carte de l'hôte (elle reste sur la carte physique)
$routes = @(Get-NetRoute -InterfaceAlias $interfaceAlias -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue)
if ($routes.Count -eq 0) {
    New-Resultat 'Route par défaut carte hôte' 'aucune' 'aucune' 'Aucune'
}
elseif ($PSCmdlet.ShouldProcess($interfaceAlias, 'Supprimer la route par défaut')) {
    foreach ($route in $routes) { Remove-NetRoute -InputObject $route -Confirm:$false }
    New-Resultat 'Route par défaut carte hôte' 'aucune' "$($routes.Count) route(s)" 'Corrigé'
}
else {
    New-Resultat 'Route par défaut carte hôte' 'aucune' "$($routes.Count) route(s)" 'À corriger'
}

# 5. NAT (WinNAT : un seul préfixe par hôte ; le préfixe ne se modifie pas, il faut recréer)
$nats = @(Get-NetNat -ErrorAction SilentlyContinue)
$etrangers = @($nats | Where-Object { $_.Name -ne $NatName })
if ($etrangers.Count -gt 0) {
    $liste = ($etrangers | ForEach-Object { "$($_.Name) ($($_.InternalIPInterfaceAddressPrefix))" }) -join ', '
    throw "NAT étranger présent : $liste. WinNAT n'accepte qu'un préfixe par hôte ; ce NAT n'appartient pas à ce script, il n'est pas supprimé."
}
$notre = @($nats | Where-Object { $_.Name -eq $NatName })
if ($notre.Count -eq 0) {
    if ($PSCmdlet.ShouldProcess($NatName, "Créer le NAT sur $NatPrefix")) {
        New-NetNat -Name $NatName -InternalIPInterfaceAddressPrefix $NatPrefix | Out-Null
        New-Resultat 'NAT' "$NatName ($NatPrefix)" 'absent' 'Créé'
    }
    else {
        New-Resultat 'NAT' "$NatName ($NatPrefix)" 'absent' 'À créer'
    }
}
elseif ($notre[0].InternalIPInterfaceAddressPrefix -eq $NatPrefix) {
    New-Resultat 'NAT' "$NatName ($NatPrefix)" "$NatName ($($notre[0].InternalIPInterfaceAddressPrefix))" 'Aucune'
}
else {
    $natObserve = "$NatName ($($notre[0].InternalIPInterfaceAddressPrefix))"
    $message = "Recréer $NatName : $($notre[0].InternalIPInterfaceAddressPrefix) vers $NatPrefix (coupure brève de l'accès Internet des VM)"
    if ($PSCmdlet.ShouldProcess($NatName, $message)) {
        if ($Force -or $PSCmdlet.ShouldContinue($message, 'Modification destructrice')) {
            Remove-NetNat -Name $NatName -Confirm:$false
            New-NetNat -Name $NatName -InternalIPInterfaceAddressPrefix $NatPrefix | Out-Null
            New-Resultat 'NAT' "$NatName ($NatPrefix)" $natObserve 'Corrigé'
        }
        else {
            New-Resultat 'NAT' "$NatName ($NatPrefix)" $natObserve 'Refusé'
        }
    }
    else {
        New-Resultat 'NAT' "$NatName ($NatPrefix)" $natObserve 'À corriger'
    }
}
