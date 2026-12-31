# Plan d'adressage
Adressage de Kerlab, entreprise fictive : aucune donnée réelle. Il s'applique à toutes les VM de la plateforme et aux projets qu'elle héberge.

## Zones
| Zone | Plage | Remarque |
|---|---|---|
| Siège | `10.10.0.0/16` | réseau hébergé par cette plateforme |
| Agence | `10.20.0.0/16` | second site |
| Cloud (AWS) | `10.30.0.0/16` | extension cloud |
| Interconnexion opérateur simulée | `100.64.0.0/24` | plage partagée des opérateurs (RFC 6598) |

Plages écartées : `172.16.0.0/12`, où Windows choisit les préfixes du Default Switch et de WSL.

## Siège : un /24 par VLAN
Convention : **troisième octet = identifiant de VLAN** (`10.10.<VLAN>.0/24`).

| VLAN | Nom | Préfixe | Passerelle | Usage |
|---|---|---|---|---|
| 10 | SRV | `10.10.10.0/24` | `10.10.10.1` | serveurs (annuaire, fichiers, supervision, détection) |
| 20 | USR | `10.10.20.0/24` | `10.10.20.1` | postes utilisateurs |
| 30 | ADM | `10.10.30.0/24` | `10.10.30.1` | postes d'administration |
| 90 | MGMT | `10.10.90.0/24` | `10.10.90.1` | interfaces d'administration des équipements |

## Découpage de chaque /24
| Plage | Rôle |
|---|---|
| `.1` | passerelle |
| `.2` à `.9` | infrastructure réseau (adresses des nœuds d'une passerelle redondante) |
| `.10` à `.99` | adresses fixes |
| `.100` à `.199` | plage DHCP |
| `.200` à `.254` | réserve |

## Choix du /24
- **Taille :** 254 adresses par segment pour une entreprise d'environ 80 salariés, avec une marge de croissance ; domaine de diffusion raisonnable.
- **Lisibilité :** la frontière tombe sur un octet, le troisième octet donne le VLAN ; les règles de pare-feu et les diagnostics se lisent sans calcul.
- **Pas de pénurie :** le /16 du siège contient 256 /24 ; économiser des adresses dans une plage privée n'apporte rien.
- **Évolution :** un segment qui dépasserait environ 200 machines passerait en /23.

## Adresses attribuées
| Adresse | Machine | VLAN |
|---|---|---|
| `10.10.10.1` | hôte Hyper-V, carte `vEthernet (Kerlab-LAN)` (passerelle provisoire) | 10 |
| `10.10.10.11` | `KER-TST01` (VM d'essai Linux) | 10 |
| `10.10.10.12` | `KER-TST02` (VM d'essai Windows) | 10 |
| `10.10.10.90` | adresse provisoire des VM sources pendant la construction d'une image | 10 |

## Réalisation sur la plateforme
- Commutateur interne `Kerlab-LAN` ; NAT `Kerlab-NAT` sur `10.10.0.0/16` ; l'hôte est la passerelle du VLAN 10 ([ADR-006](decisions/ADR-006-reseau-virtuel-kerlab.md)).
- Tant que le pare-feu n'est pas déployé, seul le VLAN 10 est routé vers Internet ; les autres VLAN n'ont pas encore de passerelle.
- DNS des VM : résolveurs publics (`1.1.1.1`, `9.9.9.9`) en attendant le DNS de l'annuaire.
