# Runbook — Réseau virtuel Kerlab
**Périmètre :** commutateur `Kerlab-LAN`, NAT `Kerlab-NAT`, carte de l'hôte, cartes réseau des VM · **Fréquence :** à l'installation, puis à chaque dérive constatée · **Durée estimée :** 10 min · **Impact :** aucun sur un hôte conforme ; la recréation du NAT coupe quelques secondes l'accès Internet des VM

## Objet
Mettre le réseau virtuel de l'hôte dans l'état défini par l'[ADR-006](../decisions/ADR-006-reseau-virtuel-kerlab.md) et le [plan d'adressage](../plan-adressage.md), raccorder une VM au VLAN des serveurs avec le profil de protection de référence, et diagnostiquer les pannes réseau courantes.

## Prérequis
- Hôte conforme : `.\scripts\Test-KerlabHost.ps1` renvoie le code `0`.
- Session PowerShell **élevée**, à la racine du dépôt.
- Aucun autre NAT WinNAT sur l'hôte (`Get-NetNat`) : WinNAT n'accepte qu'un préfixe par hôte.

## Procédure

### 1. Relevé avant
```powershell
Get-VMSwitch | Format-Table Name, SwitchType -AutoSize
Get-NetNat | Format-Table Name, InternalIPInterfaceAddressPrefix -AutoSize
Get-NetIPAddress -AddressFamily IPv4 | Sort-Object InterfaceAlias |
    Format-Table InterfaceAlias, IPAddress, PrefixLength -AutoSize
```
Vérifier qu'aucun préfixe existant ne chevauche `10.10.0.0/16`.

### 2. Simuler, puis appliquer
```powershell
.\scripts\Set-KerlabNetwork.ps1 -WhatIf | Format-Table -AutoSize
.\scripts\Set-KerlabNetwork.ps1 | Format-Table -AutoSize
```
Le script traite cinq éléments : commutateur interne, VLAN de la carte de l'hôte, adresse de passerelle, absence de route par défaut sur cette carte, NAT. La colonne `Observe` montre l'état trouvé **avant** l'action. La recréation du NAT demande une confirmation (`-Force` pour une exécution non interactive).

### 3. Raccorder une VM au VLAN des serveurs
```powershell
$vm = 'KER-TST01'
Connect-VMNetworkAdapter -VMName $vm -SwitchName 'Kerlab-LAN'
Set-VMNetworkAdapterVlan -VMName $vm -Untagged
Set-VMNetworkAdapterVlan -VMName $vm -Access -VlanId 10
Set-VMNetworkAdapter -VMName $vm -MacAddressSpoofing Off -DhcpGuard On -RouterGuard On
```
- Le passage par `-Untagged` évite l'échec d'un changement de mode direct (trunk vers accès).
- Le réseau ne fournit ni DHCP ni DNS : l'adresse fixe se configure dans la VM ([création d'une VM Linux](creation-vm-linux-generation2.md), étape 7).

## Vérification
Sur l'hôte :
```powershell
.\scripts\Set-KerlabNetwork.ps1 | Format-Table -AutoSize            # 5 × « Aucune »
Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Format-Table InterfaceAlias, NextHop -AutoSize
Get-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName 'Kerlab-LAN'
Get-VMNetworkAdapter -VMName $vm | Format-List MacAddressSpoofing, DhcpGuard, RouterGuard
Get-VMNetworkAdapterVlan -VMName $vm
```
Attendu : script conforme ; une seule route par défaut, sur la carte physique de l'hôte ; carte de l'hôte et VM en `Access 10` ; protections `Off`, `On`, `On`.

Dans la VM :
```bash
ip -br addr && ip route        # adresse du VLAN 10, route par défaut via 10.10.10.1
ip neigh                       # 10.10.10.1 en REACHABLE
ping -c 2 1.1.1.1              # route et NAT
resolvectl query ubuntu.com    # DNS
```
L'hôte ne répond pas au ping (pare-feu Windows) : ce n'est pas une panne, la passerelle se teste au-delà.

## Retour arrière
Suppression complète du réseau virtuel (les VM raccordées perdent le réseau) :
```powershell
Remove-NetNat -Name 'Kerlab-NAT' -Confirm:$false
Remove-VMSwitch -Name 'Kerlab-LAN' -Force
```
Le commutateur emporte la carte `vEthernet (Kerlab-LAN)` et son adresse. Pour reconstruire : étape 2.

## Dépannage
| Symptôme | Diagnostic | Cause probable | Résolution |
|---|---|---|---|
| VM sans accès réseau après un changement de VLAN ; `10.10.10.1` en `FAILED` dans `ip neigh` | `Get-VMNetworkAdapterVlan -VMName $vm` et `-ManagementOS` | La VM et la carte de l'hôte ne sont pas dans le même VLAN : la requête ARP ne franchit pas la frontière du VLAN | Mettre les deux en accès sur le même VLAN (`Set-KerlabNetwork.ps1` pour la carte de l'hôte) |
| `Set-VMNetworkAdapterVlan` échoue : « Paramètre incorrect (0x80070057) » | `Get-VMNetworkAdapterVlan -VMName $vm \| Format-List *` | Changement direct du mode trunk vers le mode accès | `-Untagged`, puis le nouveau mode ; si l'échec persiste, VM arrêtée |
| VM en trunk sans accès au VLAN attendu | `ip -d link show` dans la VM | Adresse posée sur l'interface physique au lieu d'une sous-interface VLAN, ou VLAN absent de `AllowedVlanIdList` | Sous-interface `eth0.<VLAN>` portant l'adresse et la route ; corriger la liste des VLAN autorisés |
| `ping 1.1.1.1` réussit mais la résolution de noms échoue | `resolvectl status` dans la VM | DNS absent ou faux dans la configuration de la VM | Déclarer les serveurs DNS dans netplan |
| VLAN 10 sans Internet ; ping de `1.1.1.1` en échec, passerelle `REACHABLE` | `Get-NetNat` | NAT absent ou sur un préfixe qui ne couvre pas le VLAN | `Set-KerlabNetwork.ps1` (recréation confirmée) |
| `Set-KerlabNetwork.ps1` s'arrête : « NAT étranger présent » | `Get-NetNat` | Un autre outil a créé un NAT ; WinNAT n'en accepte qu'un | Identifier le propriétaire, décider de son sort, puis relancer ; le script ne supprime jamais un NAT qu'il ne gère pas |
| Une interface secondaire de la VM (`macvlan`, conteneur, nœud CARP) n'a pas de réseau, la carte principale fonctionne | `Get-VMNetworkAdapter -VMName $vm \| Format-List MacAddress, MacAddressSpoofing` | Trames émises avec une autre adresse MAC, rejetées par le commutateur virtuel | Autoriser l'usurpation MAC sur cette carte seulement, avec une adresse MAC statique, et documenter l'exception |
| Des VM reçoivent une mauvaise passerelle ou un mauvais DNS | Capture `tcpdump -n port 67 or port 68` dans une VM | Service DHCP actif sur une VM non prévue pour ce rôle | Arrêter le service ; vérifier que DHCP Guard est activé sur toutes les cartes sauf celles des vrais serveurs DHCP |
| L'hôte perd l'accès à Internet après une intervention sur le réseau virtuel | `Get-NetRoute -DestinationPrefix '0.0.0.0/0'` | Passerelle par défaut ajoutée sur la carte `vEthernet (Kerlab-LAN)` | `Set-KerlabNetwork.ps1` supprime cette route |
