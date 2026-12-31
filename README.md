# hyperv-lab-platform
> Plateforme de virtualisation Hyper-V qui héberge le système d'information de Kerlab (entreprise fictive) : hôte durci et vérifiable, puis réseau virtuel segmenté, images de référence et déploiement des VM par du code.

**Version :** v1.0.0 ([journal des versions](CHANGELOG.md)) · **Statut :** hôte vérifié, réseau segmenté, images de référence validées, VM Linux et Windows déployées par inventaire, exploitation contrôlée par script, code et plateforme couverts par des tests · **Technologies :** Hyper-V (Windows 11 Pro 26H2), WinNAT, VLAN 802.1Q, Windows Server 2025, Ubuntu Server 26.04 LTS, cloud-init, PowerShell 5.1 et 7.6 LTS, Pester 6.3, NTFS, Git

## Contexte
Kerlab a besoin d'une plateforme pour héberger ses serveurs : contrôleurs de domaine, pare-feu, supervision, détection. Elle doit tourner sur un seul poste physique, rester reproductible et suivre les pratiques d'exploitation d'une entreprise : moindre privilège, relevés avant et après chaque modification, retour arrière prévu, contrôle de conformité automatisé.

Périmètre de la v1 :
- l'hôte Hyper-V : activation, stockage, permissions, poste d'administration (**réalisé**) ;
- une première VM Linux conforme au standard de la plateforme (**réalisé**) ;
- le réseau virtuel Kerlab : commutateur interne, NAT, plan d'adressage, VLAN, protection des cartes réseau, mise en conformité par script (**réalisé**) ;
- les images de référence Windows Server 2025 (Core et expérience de bureau) et Ubuntu Server 26.04 (**réalisé**) ;
- le déploiement des VM par un inventaire et un script idempotent (**réalisé**) ;
- l'exploitation courante : points de contrôle, exports, restauration, mises à jour, contrôle par script (**réalisé**) ;
- les tests automatisés du code et de la plateforme (**réalisé**).

## Architecture
![Architecture de la plateforme](docs/img/architecture.svg)

| Composant | Rôle | Technologie, version | Emplacement |
|---|---|---|---|
| Hôte | Hyperviseur de type 1, partition racine | Windows 11 Pro 26H2 (build 26300), Hyper-V | Poste physique, 12 processeurs logiques, 24 Go de RAM |
| Stockage des VM | Configurations, disques virtuels, points de contrôle | SSD NVMe, NTFS | `C:\Hyper-V\VMs\<nom-vm>\` |
| Stockage froid | Images ISO, images de référence, exports et sauvegardes | Disque dur SATA, NTFS | `D:\Hyper-V\ISO\`, `D:\Hyper-V\Images\`, `D:\Hyper-V\Exports\` |
| Images de référence | Modèles généralisés, copiés à chaque déploiement | Windows Server 2025 Standard (Core, expérience de bureau), Ubuntu Server 26.04 LTS | `D:\Hyper-V\Images\` |
| Administration | Scripts et contrôle de conformité | PowerShell 5.1 et 7.6 LTS, VS Code | Dépôt `scripts/` |
| Réseau virtuel | Commutateur interne du siège, segmenté par VLAN | Commutateur Hyper-V `Kerlab-LAN`, VLAN 802.1Q | Hôte ; [plan d'adressage](docs/plan-adressage.md) |
| Sortie Internet | Traduction d'adresses des VM du siège, passerelle provisoire du VLAN des serveurs | WinNAT `Kerlab-NAT` (`10.10.0.0/16`), carte `vEthernet (Kerlab-LAN)` en `10.10.10.1/24` | Hôte |
| Inventaire des VM | État voulu de chaque VM : image, VLAN, adresse, mémoire, disque de données, registre | Fichier de données PowerShell (PSD1) | `inventory/kerlab-vms.psd1` |
| Déploiement | Création, contrôle et correction des VM selon l'inventaire | `New-KerlabVM.ps1`, cloud-init (NoCloud), `unattend.xml`, PowerShell Direct | Dépôt `scripts/` |
| Contrôle d'exploitation | Points de contrôle oubliés, âge des exports, expiration des évaluations, surallocation des disques | `Test-KerlabOperations.ps1`, lecture seule | Dépôt `scripts/` |
| Tests | Validité du code et de l'inventaire ; conformité de la plateforme en service | Pester 6.3.0, `Invoke-KerlabTest.ps1` | Dépôt `tests/` |
| VM Linux (standard) | Serveurs Linux de Kerlab | Ubuntu Server 26.04 LTS, génération 2, Secure Boot, VHDX dynamique, mémoire dynamique, accès SSH par clé | `C:\Hyper-V\VMs\KER-<RÔLE><NN>\` |
| VM Windows (standard) | Serveurs Windows de Kerlab | Windows Server 2025 Standard Core, génération 2, Secure Boot, mémoire statique, disque de données séparé | `C:\Hyper-V\VMs\KER-<RÔLE><NN>\` |

Les données chaudes sont sur le disque rapide ; les exports et sauvegardes sont sur un autre disque physique que les VM.

## Réalisations
- Mise à jour de l'hôte vers une version de Windows supportée (26H2) **avant** l'activation de Hyper-V.
- Activation de Hyper-V par PowerShell, avec relevés avant et après, en conservant WSL2, la sécurité basée sur la virtualisation (VBS) et WHP (Windows Hypervisor Platform).
- Stockage hiérarchisé sur deux disques physiques, avec un seuil d'espace libre de 70 Go sur le volume des VM.
- Durcissement NTFS des dossiers Hyper-V : héritage coupé, trois groupes en contrôle total désignés par leur SID, aucun accès sans élévation.
- Script de conformité de l'hôte (11 contrôles en lecture seule), compatible PowerShell 5.1 et 7.6. Dès sa mise en service, il a détecté une dérive des permissions, corrigée selon le runbook de dépannage.
- Première VM Linux (Ubuntu Server 26.04 LTS) selon un standard documenté : génération 2 avec Secure Boot (modèle d'autorité UEFI tierce, vérifié par un test négatif avec le modèle Windows), VHDX dynamique à blocs de 1 Mo, mémoire dynamique (environ 1 Go rendu à l'hôte au repos), services d'intégration vérifiés, arrêt propre, administration en SSH.
- Réseau virtuel isolé du réseau local de l'hôte : commutateur interne, NAT dédié, plan d'adressage par VLAN (`10.10.<VLAN>.0/24`), sortie Internet et résolution de noms prouvées depuis la VM.
- VLAN vérifiés en accès et en trunk : panne provoquée quand un seul bout du lien est configuré, sous-interface 802.1Q dans une VM, étiquettes observées par capture.
- Profil de protection des cartes réseau des VM (usurpation MAC refusée, DHCP Guard et Router Guard activés), vérifié par un test d'usurpation depuis une interface `macvlan`.
- Script de mise en conformité du réseau, idempotent : simulation (`-WhatIf`), correction des seules dérives, confirmation des actions destructrices, arrêt sur un élément qui ne lui appartient pas ; testé sur des dérives provoquées.
- Image d'installation vérifiée avant usage : signature GPG de la liste d'empreintes, empreinte de la clé contrôlée par une source indépendante, empreinte SHA256 de l'image.
- Trois images de référence à jour et généralisées (Windows Server 2025 Core et expérience de bureau avec Sysprep, Ubuntu Server avec `cloud-init`), chacune validée par un clone : identité unique (SID sous Windows, `machine-id` et clés d'hôte SSH sous Linux) et niveau de mise à jour.
- Clone Ubuntu configuré sans intervention au premier démarrage (nom, adresse, clés d'hôte) par `cloud-init` et un disque NoCloud.
- Taille de l'image Windows Core ramenée de 17,9 à 15,3 Gio après mesure : blocs VHDX de 1 Mo et compactage.
- Déploiement des VM Linux et Windows en une commande depuis un inventaire PSD1 : validation complète de l'inventaire avant toute action, construction de la VM éteinte, annulation de ce que l'exécution a créé en cas d'échec, provenance écrite dans les notes de la VM.
- Lab reconstruit de zéro en une commande, sous Windows PowerShell 5.1, en 7 min 36 s (deux VM, Linux et Windows), puis relance sans aucune action (idempotence).
- Premier démarrage Windows sans intervention (`unattend.xml` : nom, mot de passe demandé à l'exécution, région et clavier français, langue anglaise), puis configuration par PowerShell Direct (adresse, disque de données, activation) et suppression du fichier de réponses.
- VM Linux configurées par cloud-init : adresse fixe, clé SSH dédiée au lab, authentification SSH par mot de passe interdite.
- Correction des écarts : corrections à chaud vérifiées par une nouvelle comparaison ; arrêt d'une VM démarrée seulement après confirmation ou avec `-Force`, jamais depuis une tâche sans opérateur ; écarts structurels signalés, jamais corrigés par recréation.
- Points de contrôle de production imposés par l'inventaire, après avoir constaté que Hyper-V avait laissé toutes les VM en mode standard (capture de la mémoire) ; retour arrière et fusion à chaud vérifiés sur un serveur Windows.
- Export à chaud d'un serveur Windows (16,4 Go en 2 min 48 s) et restauration prouvée sur une copie isolée du réseau (import en 4 min 10 s, données relues).
- Mise à jour d'un serveur Linux avec retour arrière prêt : nouveau noyau, services et intégration Hyper-V vérifiés avant la suppression du point de contrôle.
- Script de contrôle de l'exploitation, en lecture seule, qui distingue un écart (code `1`) d'un contrôle impossible (code `2`) ; vérifié sous PowerShell 5.1 et 7.6 et sur un écart provoqué.
- Tests Pester en deux familles : 30 tests du code, sans Hyper-V (dont neuf inventaires invalides, chacun avec une seule erreur), et 8 tests de la plateforme en lecture seule ; chacune des neuf protections correspondantes a été retirée une fois pour vérifier que son test échoue. Une dérive provoquée sur une VM a été détectée, corrigée par le script de déploiement, puis vérifiée par une nouvelle exécution.
- Normalisation du dépôt : fins de ligne (`.gitattributes`), encodage UTF-8 avec BOM pour PowerShell (`.editorconfig`, `.vscode/settings.json`), PowerShell 7.6 LTS épinglé sur le poste d'administration.

## Compétences mises en œuvre
- **Virtualisation :** architecture d'un hyperviseur de type 1, partitions racine et enfant, coexistence avec WSL2 et VBS, paramètres de l'hôte Hyper-V, VM de génération 2 (UEFI, Secure Boot), types de disques virtuels, mémoire dynamique, services d'intégration, images de référence et cycle source, image, clone.
- **Réseau :** commutateurs virtuels (externe, interne, privé), NAT, plan d'adressage, VLAN 802.1Q en accès et en trunk, sous-interfaces, ARP et diagnostic de niveau 2.
- **Systèmes Linux :** installation d'Ubuntu Server, préparation d'une image (`machine-id`, clés d'hôte), `cloud-init`, pilotes Hyper-V du noyau, configuration réseau avec netplan, espaces de noms réseau, administration en SSH.
- **Systèmes Windows :** Windows Server 2025 Core, Sysprep, fichier de réponses `unattend.xml`, PowerShell Direct, licences d'évaluation et activation, fonctionnalités optionnelles, CIM, services, gestion du stockage, cycle de support des versions.
- **Sécurité :** sécurité de niveau 2 (usurpation MAC, DHCP et routeurs pirates, limites face à l'empoisonnement ARP), moindre privilège, ACL NTFS par SID, jeton filtré et élévation, détection et correction d'une dérive de configuration, chaîne de confiance (signature GPG, empreintes, Secure Boot), comptes virtuels des VM.
- **Automatisation :** PowerShell compatible 5.1 et 7, inventaire déclaratif (état voulu), contrôles de conformité renvoyant des objets et un code de sortie, scripts idempotents avec `-WhatIf` et confirmation, annulation sur échec, aide intégrée, tests automatisés avec Pester.
- **Exploitation :** relevés avant et après, sauvegarde avant modification, retour arrière, points de contrôle de production (VSS), export et restauration testée, délais de reprise mesurés, gestion des mises à jour, mesure des ressources et de la surallocation, runbooks, décisions tracées par ADR.

## Choix techniques
| Décision | Résumé | ADR |
|---|---|---|
| Emplacement du dépôt | Sous Windows (`C:\projets`), là où les scripts s'exécutent, géré avec Git pour Windows | [ADR-001](docs/decisions/ADR-001-emplacement-du-depot.md) |
| Stockage des VM | Données chaudes sur SSD, ISO et exports sur un autre disque physique | [ADR-002](docs/decisions/ADR-002-stockage-des-vm.md) |
| Scripts PowerShell | Écrits pour 5.1, compatibles 7.6 LTS, en UTF-8 avec BOM | [ADR-003](docs/decisions/ADR-003-scripts-powershell.md) |
| Permissions des dossiers | Héritage coupé, trois groupes par SID, pas d'ACE nominative | [ADR-004](docs/decisions/ADR-004-permissions-dossiers-hyperv.md) |
| Version d'Ubuntu Server | 26.04 LTS (support jusqu'en 2031), repli en 24.04 si un agent l'exige | [ADR-005](docs/decisions/ADR-005-version-ubuntu-server.md) |
| Réseau virtuel | Commutateur interne et NAT dédié, hôte passerelle provisoire en accès VLAN 10, profil de protection des cartes | [ADR-006](docs/decisions/ADR-006-reseau-virtuel-kerlab.md) |
| Images de référence | Copies complètes d'images généralisées, une source par système conservée hors service | [ADR-007](docs/decisions/ADR-007-images-de-reference.md) |
| Déploiement des VM | Inventaire PSD1, écarts corrigés ou signalés, arrêt seulement autorisé, aucun secret stocké | [ADR-008](docs/decisions/ADR-008-deploiement-par-inventaire.md) |
| Protection des VM | Points de contrôle de production, export des seules VM qui ne se reconstruisent pas, règle par VM dans l'inventaire | [ADR-009](docs/decisions/ADR-009-protection-des-vm.md) |
| Tests | Pester 6.3.0, tests du code séparés des tests de la plateforme, une seule commande | [ADR-010](docs/decisions/ADR-010-strategie-de-tests.md) |
| Adressage | Un /24 par VLAN, troisième octet = VLAN | [Plan d'adressage](docs/plan-adressage.md) |
| Nommage | VM `KER-<RÔLE><NN>`, nom d'hôte en minuscules, comptes d'administration nominatifs | [Conventions](docs/conventions-nommage.md) |

## Validation
Pester 6.3.0 s'installe une fois, depuis une session élevée de Windows PowerShell 5.1, et sert aussi à PowerShell 7 :
```powershell
Install-Module Pester -RequiredVersion 6.3.0 -Scope AllUsers -Force -SkipPublisherCheck
```

Depuis la racine du dépôt :
```powershell
.\tests\Invoke-KerlabTest.ps1 ; $LASTEXITCODE                   # code et inventaire, sans Hyper-V
.\tests\Invoke-KerlabTest.ps1 -Scope Platform ; $LASTEXITCODE   # plateforme : session élevée, VM démarrées
```
**Résultat attendu :** 30 tests réussis pour le code, 8 pour la plateforme, et le code de sortie `0`. Le code `1` signale un échec, le code `2` des tests impossibles. Les tests ne modifient rien.

### Contrôles détaillés
Les tests de la plateforme s'appuient sur quatre scripts, utilisables séparément dans une session élevée. L'hôte :
```powershell
.\scripts\Test-KerlabHost.ps1 ; $LASTEXITCODE
```
**Résultat attendu :** 11 contrôles `OK` et le code de sortie `0`. Les contrôles portent sur la version de Windows, l'hyperviseur, les fonctionnalités Hyper-V, le service `vmms`, les chemins par défaut, l'arborescence, les permissions des deux racines et l'espace libre.

Le script ne modifie rien. Il renvoie un objet par contrôle (`Controle`, `Attendu`, `Observe`, `Statut`), exploitable par un pipeline, un test ou un outil de supervision. Exemples d'utilisation : `Get-Help .\scripts\Test-KerlabHost.ps1 -Examples`.

Le réseau virtuel se vérifie en simulation, sans rien modifier :
```powershell
.\scripts\Set-KerlabNetwork.ps1 -WhatIf | Format-Table -AutoSize
```
**Résultat attendu :** cinq éléments (commutateur, VLAN de la carte de l'hôte, adresse de passerelle, absence de route par défaut sur cette carte, NAT) avec l'action `Aucune`.

Les VM se contrôlent par rapport à l'inventaire, sans rien modifier :
```powershell
.\scripts\New-KerlabVM.ps1 -WhatIf | Format-Table -AutoSize ; $LASTEXITCODE
```
**Résultat attendu :** toutes les lignes à `Aucun` et le code de sortie `0`. Une VM absente apparaît `A creer` ; un écart apparaît `Corrigeable` ou `Structurel` (code `1`).

L'exploitation se contrôle de la même façon :
```powershell
.\scripts\Test-KerlabOperations.ps1 | Format-Table -AutoSize ; $LASTEXITCODE
```
**Résultat attendu :** toutes les lignes à `OK` et le code de sortie `0`. Le code `1` signale un écart, le code `2` un contrôle impossible.

Une VM Linux créée à la main se vérifie selon la section « Vérification » du [runbook de création](docs/runbooks/creation-vm-linux-generation2.md) : système, pilotes Hyper-V, Secure Boot, services d'intégration, mémoire attribuée, ACE du compte virtuel sur le disque, arrêt propre.

Une image de référence se valide sur un clone, selon la section « Vérification » du [runbook des images](docs/runbooks/images-de-reference.md#vérification). La copie Ubuntu se contrôle aussi avant son arrêt : `sudo bash prepare-linux-image.sh --check` (code de sortie `0` attendu).

## Déploiement
- Hôte : [runbook d'installation de l'hôte](docs/runbooks/installation-hote-hyperv.md).
- Réseau virtuel : [runbook du réseau virtuel Kerlab](docs/runbooks/reseau-virtuel-kerlab.md), appliqué par `scripts/Set-KerlabNetwork.ps1`.
- Images de référence : [runbook des images Windows Server et Ubuntu](docs/runbooks/images-de-reference.md), de la vérification de l'ISO à la validation d'un clone.
- VM : [runbook de déploiement par l'inventaire](docs/runbooks/deploiement-vm.md), appliqué par `scripts/New-KerlabVM.ps1`.
- VM Linux à la main (référence) : [runbook de création d'une VM Linux de génération 2](docs/runbooks/creation-vm-linux-generation2.md), de la vérification de l'image d'installation au raccordement au réseau Kerlab.

## Exploitation
- [Dépannage des ACL des dossiers Hyper-V](docs/runbooks/depannage-acl-dossiers-hyperv.md)
- [Dépannage du réseau virtuel](docs/runbooks/reseau-virtuel-kerlab.md#dépannage) : VLAN, NAT, usurpation MAC, DHCP pirate
- [Mise à jour des images de référence](docs/runbooks/images-de-reference.md#mise-à-jour-dune-image) et [dépannage des clones](docs/runbooks/images-de-reference.md#dépannage)
- [Correction des écarts des VM et dépannage du déploiement](docs/runbooks/deploiement-vm.md#dépannage)
- [Points de contrôle, mises à jour et contrôle régulier](docs/runbooks/maintenance-vm.md)
- [Export et restauration d'une VM](docs/runbooks/export-restauration-vm.md)
- [Remplacement d'un serveur Windows d'évaluation](docs/runbooks/remplacement-serveur-evaluation.md) : procédure définie, pas encore éprouvée

## Structure du dépôt
```
hyperv-lab-platform/
├── README.md
├── CHANGELOG.md
├── LICENSE
├── docs/
│   ├── conventions-nommage.md
│   ├── plan-adressage.md
│   ├── decisions/       # ADR-001 à ADR-010
│   ├── img/             # schéma d'architecture
│   └── runbooks/        # installation de l'hôte, réseau virtuel, images de référence, déploiement, maintenance, export et remplacement des VM, création d'une VM Linux, dépannage des ACL
├── inventory/
│   └── kerlab-vms.psd1  # état voulu des VM
├── scripts/
│   ├── New-KerlabVM.ps1
│   ├── prepare-linux-image.sh
│   ├── Set-KerlabNetwork.ps1
│   ├── Test-KerlabHost.ps1
│   └── Test-KerlabOperations.ps1
├── tests/
│   ├── Invoke-KerlabTest.ps1       # commande unique
│   ├── New-KerlabVM.Tests.ps1      # inventaires valides et invalides
│   ├── Platform.Tests.ps1          # hôte, réseau, VM et exploitation
│   └── Repository.Tests.ps1        # syntaxe, encodage, fins de ligne
├── .vscode/settings.json
├── .editorconfig
├── .gitattributes
└── .gitignore
```

## Écarts entre le lab et la production
Le lab reproduit les pratiques de production quand elles coûtent peu. Les écarts suivants sont assumés :

| Lab | Production |
|---|---|
| Hôte Windows 11 Pro, avec interface graphique et Gestionnaire Hyper-V | Windows Server en installation Core, sans interface graphique |
| Administration locale, sur l'hôte | Administration à distance depuis un poste d'administration dédié |
| Un seul hôte, sans cluster | Cluster de basculement, Live Migration avant les mises à jour |
| Système et VM sur le même disque physique | Volumes dédiés aux VM, stockage partagé (SAN ou iSCSI) |
| Sauvegardes sur la même machine | Règle 3-2-1 : trois copies, deux supports, une hors site |
| Exports complets lancés à la main, jusqu'à 30 jours de données exposées | Outil de sauvegarde dédié : copies incrémentales quotidiennes, rétention, restauration d'un fichier, essais planifiés |
| Un seul administrateur : durcissement NTFS surtout préventif | Plusieurs administrateurs, groupes dédiés, modèle en tiers |
| Chiffrement BitLocker de l'hôte non vérifié | Volumes chiffrés, clés de récupération sous séquestre |
| Contrôle de conformité lancé à la main | Contrôle planifié et remonté dans la supervision |
| Tests lancés à la main, sans analyse statique | Intégration continue : tests et analyse statique (PSScriptAnalyzer) à chaque modification |
| Disques dynamiques pour toutes les VM, surallocation surveillée | Disques fixes pour les charges sensibles (bases de données, contrôleurs de domaine sur un stockage peu supervisé), alertes de capacité |
| L'hôte sert de passerelle et de NAT pour le VLAN des serveurs | Pare-feu dédié, passerelle de chaque VLAN (à venir avec le projet réseau) |
| Pas de routage ni de filtrage entre VLAN ; seul le VLAN 10 sort vers Internet | Pare-feu entre VLAN, règles par flux |
| Résolveurs DNS publics, pas de DHCP : configuration réseau déclarée dans chaque VM | DNS et DHCP internes (annuaire), relais DHCP par VLAN |
| Commutateur virtuel sans inspection ARP | Switchs physiques avec port security, DHCP snooping et inspection ARP (DAI) |
| Un mot de passe commun aux comptes d'administration des VM, choisi pour la simplicité du lab | Un mot de passe unique par machine, conservé dans un coffre ou géré par LAPS côté Windows : un mot de passe commun permet le mouvement latéral |
| Windows Server en version d'évaluation : serveurs remplacés avant 180 jours | Licences par cœur et licences d'accès client, activation centralisée |
| Images construites à la main, validées sur un clone | Images construites par du code (Packer) et testées à chaque mise à jour mensuelle |
| Compte d'administration Linux et son mot de passe présents dans l'image ; le mot de passe reste valable pour `sudo` et la console | Aucun secret dans une image : compte et clé SSH injectés au déploiement, élévation sans mot de passe partagé |
| Clé SSH du lab sans phrase de passe : le fichier de clé privée suffit pour ouvrir toutes les VM Linux | Clé protégée par une phrase de passe et un agent SSH, ou accès par un bastion |
| Compte `Administrator` intégré utilisé sur les VM Windows, avec le mot de passe commun du lab | Compte intégré renommé ou désactivé, comptes d'administration nominatifs dans l'annuaire, LAPS |
| Registre de l'inventaire (dates de déploiement et d'expiration) rempli à la main | Inventaire alimenté automatiquement (CMDB), alertes d'expiration dans la supervision |
| Contrôle de conformité des VM lancé à la main | Exécution planifiée sans `-Force`, écarts remontés dans la supervision, corrections dans une fenêtre de maintenance |

## Limites et évolutions
- **v1 (publiée) :** plateforme sur un hôte, déployée, contrôlée et testée par du code. Restent à éprouver : le remplacement d'un serveur d'évaluation et la restauration en place.
- **v2 :** cluster de basculement Hyper-V imbriqué (deux hôtes, cible iSCSI, Live Migration).
- **v3 :** images reproductibles construites avec Packer.

## Projets liés
- [skills-lab](https://github.com/snarghost/skills-lab) : portfolio et fiches de révision.
- Réseau multi-sites (multisite-network-opnsense), identité et services Windows (active-directory-infrastructure), supervision (monitoring-zabbix) : à venir, hébergés sur cette plateforme.
