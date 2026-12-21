# Conventions de nommage
Règles communes à toutes les machines virtuelles de Kerlab. Elles rendent l'inventaire, les scripts et la supervision prévisibles. Aucun secret n'est décrit ici.

## Machines virtuelles
**Format :** `KER-<RÔLE><NN>`, en majuscules.
- `KER` : préfixe de l'organisation ;
- `<RÔLE>` : deux à quatre lettres qui décrivent la fonction ;
- `<NN>` : numéro d'instance sur deux chiffres, à partir de `01`.

| Rôle | Fonction | Exemple |
|---|---|---|
| `TST` | VM d'essai, non pérenne | `KER-TST01` |
| `DC` | Contrôleur de domaine | `KER-DC01`, `KER-DC02` |
| `FW` | Pare-feu et routeur | `KER-FW01` |
| `FS` | Serveur de fichiers | `KER-FS01` |
| `MON` | Supervision | `KER-MON01` |
| `SIEM` | Collecte et détection | `KER-SIEM01` |
| `ADM` | Poste d'administration | `KER-ADM01` |
| `IMG` | Source d'une image de référence, éteinte hors mise à jour | `KER-IMG01` |
| `GEN` | Copie temporaire d'une source, le temps de la généraliser | `KER-GEN01` |

Un nouveau rôle s'ajoute à ce tableau avant la création de la première VM qui le porte.

## Noms d'hôte
- Le nom d'hôte du système invité est le nom de la VM **en minuscules** : `KER-TST01` → `ker-tst01`.
- Une fois le domaine en place : nom complet `<hôte>.ad.kerlab.internal` (le TLD `.internal` est réservé à l'usage privé).

## Fichiers des VM (voir ADR-002)
| Élément | Emplacement |
|---|---|
| Dossier de la VM | `C:\Hyper-V\VMs\<NOM-VM>\` (créé par `New-VM -Path C:\Hyper-V\VMs`) |
| Disque système | `C:\Hyper-V\VMs\<NOM-VM>\Virtual Hard Disks\<NOM-VM>-os.vhdx` |
| Disque de données | `C:\Hyper-V\VMs\<NOM-VM>\Virtual Hard Disks\<NOM-VM>-data.vhdx` (un par VM en v1) |
| Disque NoCloud (VM Linux) | `C:\Hyper-V\VMs\<NOM-VM>\Virtual Hard Disks\<NOM-VM>-seed.vhdx`, volume FAT32 nommé `CIDATA` |
| Images d'installation | `D:\Hyper-V\ISO\`, nom d'origine de l'éditeur conservé |
| Images de référence (ADR-007) | `D:\Hyper-V\Images\<système>-<édition>-<version ou build>-<AAAAMMJJ>.vhdx`, en lecture seule |
| VM sources des images | `D:\Hyper-V\Images\KER-IMG<NN>\` |
| Exports | `D:\Hyper-V\Exports\<NOM-VM>\<AAAA-MM-JJ>\` |

## Déploiement (voir ADR-008)
| Élément | Convention |
|---|---|
| Inventaire | `inventory/kerlab-vms.psd1` : sections `Images`, `Defaults`, `VMs` ; une entrée par VM |
| Clés d'images | `<système>-<version ou édition>` : `ws2025-core`, `ws2025-desktop`, `ubuntu-2604` |
| Notes de la VM | `Kerlab-Image=<clé>`, `Kerlab-Role=<rôle>`, `Kerlab-DeployedOn=<AAAA-MM-JJ>`, écrites à la création |
| Registre de l'inventaire | `DeployedOn` et, pour Windows, `EvalExpiresOn` (date d'expiration de l'évaluation), au format `AAAA-MM-JJ` |
| Clé SSH du lab | `%USERPROFILE%\.ssh\kerlab_ed25519`, distincte des clés personnelles (GitHub) ; seule la partie publique est injectée |

## Réseau virtuel (voir ADR-006)
| Élément | Nom | Remarque |
|---|---|---|
| Commutateur interne du siège | `Kerlab-LAN` | sa carte côté hôte s'appelle `vEthernet (Kerlab-LAN)` |
| NAT de l'hôte | `Kerlab-NAT` | un seul NAT WinNAT par hôte |
| Commutateur de test | `Test-<objet>` | supprimé à la fin du test |

Les scripts ne modifient que les éléments qui portent ces noms. Les VLAN et les adresses suivent le [plan d'adressage](plan-adressage.md).

## Comptes
- **Administration :** un compte **nominatif**, distinct d'un futur compte utilisateur, au format `adm-<initiales>` (par exemple `adm-zz`). Pas d'utilisation directe de `root` ni du compte Administrateur intégré.
- **Secrets :** aucun mot de passe, clé privée ou jeton dans ce dépôt. Le choix retenu pour le lab et la pratique de production sont décrits dans la section « Écarts » du [README](../README.md).
