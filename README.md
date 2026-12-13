# hyperv-lab-platform
> Plateforme de virtualisation Hyper-V qui héberge le système d'information de Kerlab (entreprise fictive) : hôte durci et vérifiable, puis réseau virtuel segmenté, images de référence et déploiement des VM par du code.

**Version :** v1.0.0 en cours de réalisation · **Statut :** hôte Hyper-V vérifié, première VM Linux en service · **Technologies :** Hyper-V (Windows 11 Pro 26H2), Ubuntu Server 26.04 LTS, PowerShell 5.1 et 7.6 LTS, NTFS, Git

## Contexte
Kerlab a besoin d'une plateforme pour héberger ses serveurs : contrôleurs de domaine, pare-feu, supervision, détection. Elle doit tourner sur un seul poste physique, rester reproductible et suivre les pratiques d'exploitation d'une entreprise : moindre privilège, relevés avant et après chaque modification, retour arrière prévu, contrôle de conformité automatisé.

Périmètre de la v1 :
- l'hôte Hyper-V : activation, stockage, permissions, poste d'administration (**réalisé**) ;
- une première VM Linux conforme au standard de la plateforme (**réalisé**) ;
- le réseau virtuel Kerlab, les images de référence, le déploiement par code et l'exploitation courante (**à venir**).

## Architecture

| Composant | Rôle | Technologie, version | Emplacement |
|---|---|---|---|
| Hôte | Hyperviseur de type 1, partition racine | Windows 11 Pro 26H2 (build 26300), Hyper-V | Poste physique, 12 processeurs logiques, 24 Go de RAM |
| Stockage des VM | Configurations, disques virtuels, points de contrôle | SSD NVMe, NTFS | `C:\Hyper-V\VMs\<nom-vm>\` |
| Stockage froid | Images ISO, exports et sauvegardes | Disque dur SATA, NTFS | `D:\Hyper-V\ISO\`, `D:\Hyper-V\Exports\` |
| Administration | Scripts et contrôle de conformité | PowerShell 5.1 et 7.6 LTS, VS Code | Dépôt `scripts/` |
| VM Linux (standard) | Serveurs Linux de Kerlab | Ubuntu Server 26.04 LTS, génération 2, Secure Boot, VHDX dynamique, mémoire dynamique | `C:\Hyper-V\VMs\KER-<RÔLE><NN>\` |

Les données chaudes sont sur le disque rapide ; les exports et sauvegardes sont sur un autre disque physique que les VM.

## Réalisations
- Mise à jour de l'hôte vers une version de Windows supportée (26H2) **avant** l'activation de Hyper-V.
- Activation de Hyper-V par PowerShell, avec relevés avant et après, en conservant WSL2, la sécurité basée sur la virtualisation (VBS) et WHP (Windows Hypervisor Platform).
- Stockage hiérarchisé sur deux disques physiques, avec un seuil d'espace libre de 70 Go sur le volume des VM.
- Durcissement NTFS des dossiers Hyper-V : héritage coupé, trois groupes en contrôle total désignés par leur SID, aucun accès sans élévation.
- Script de conformité de l'hôte (11 contrôles en lecture seule), compatible PowerShell 5.1 et 7.6. Dès sa mise en service, il a détecté une dérive des permissions, corrigée selon le runbook de dépannage.
- Première VM Linux (Ubuntu Server 26.04 LTS) selon un standard documenté : génération 2 avec Secure Boot (modèle d'autorité UEFI tierce, vérifié par un test négatif avec le modèle Windows), VHDX dynamique à blocs de 1 Mo, mémoire dynamique (environ 1 Go rendu à l'hôte au repos), services d'intégration vérifiés, arrêt propre, administration en SSH.
- Image d'installation vérifiée avant usage : signature GPG de la liste d'empreintes, empreinte de la clé contrôlée par une source indépendante, empreinte SHA256 de l'image.
- Normalisation du dépôt : fins de ligne (`.gitattributes`), encodage UTF-8 avec BOM pour PowerShell (`.editorconfig`, `.vscode/settings.json`), PowerShell 7.6 LTS épinglé sur le poste d'administration.

## Compétences mises en œuvre
- **Virtualisation :** architecture d'un hyperviseur de type 1, partitions racine et enfant, coexistence avec WSL2 et VBS, paramètres de l'hôte Hyper-V, VM de génération 2 (UEFI, Secure Boot), types de disques virtuels, mémoire dynamique, services d'intégration.
- **Systèmes Linux :** installation d'Ubuntu Server, pilotes Hyper-V du noyau, administration en SSH.
- **Systèmes Windows :** fonctionnalités optionnelles, CIM, services, gestion du stockage, cycle de support des versions.
- **Sécurité :** moindre privilège, ACL NTFS par SID, jeton filtré et élévation, détection et correction d'une dérive de configuration, chaîne de confiance (signature GPG, empreintes, Secure Boot), comptes virtuels des VM.
- **Automatisation :** PowerShell compatible 5.1 et 7, contrôles de conformité renvoyant des objets et un code de sortie, aide intégrée.
- **Exploitation :** relevés avant et après, sauvegarde avant modification, retour arrière, runbooks, décisions tracées par ADR.

## Choix techniques
| Décision | Résumé | ADR |
|---|---|---|
| Emplacement du dépôt | Sous Windows (`C:\projets`), là où les scripts s'exécutent, géré avec Git pour Windows | [ADR-001](docs/decisions/ADR-001-emplacement-du-depot.md) |
| Stockage des VM | Données chaudes sur SSD, ISO et exports sur un autre disque physique | [ADR-002](docs/decisions/ADR-002-stockage-des-vm.md) |
| Scripts PowerShell | Écrits pour 5.1, compatibles 7.6 LTS, en UTF-8 avec BOM | [ADR-003](docs/decisions/ADR-003-scripts-powershell.md) |
| Permissions des dossiers | Héritage coupé, trois groupes par SID, pas d'ACE nominative | [ADR-004](docs/decisions/ADR-004-permissions-dossiers-hyperv.md) |
| Version d'Ubuntu Server | 26.04 LTS (support jusqu'en 2031), repli en 24.04 si un agent l'exige | [ADR-005](docs/decisions/ADR-005-version-ubuntu-server.md) |
| Nommage | VM `KER-<RÔLE><NN>`, nom d'hôte en minuscules, comptes d'administration nominatifs | [Conventions](docs/conventions-nommage.md) |

## Validation
Depuis la racine du dépôt, dans une session élevée :
```powershell
.\scripts\Test-KerlabHost.ps1 ; $LASTEXITCODE
```
**Résultat attendu :** 11 contrôles `OK` et le code de sortie `0`. Les contrôles portent sur la version de Windows, l'hyperviseur, les fonctionnalités Hyper-V, le service `vmms`, les chemins par défaut, l'arborescence, les permissions des deux racines et l'espace libre.

Le script ne modifie rien. Il renvoie un objet par contrôle (`Controle`, `Attendu`, `Observe`, `Statut`), exploitable par un pipeline, un test ou un outil de supervision. Exemples d'utilisation : `Get-Help .\scripts\Test-KerlabHost.ps1 -Examples`.

Une VM Linux se vérifie selon la section « Vérification » du [runbook de création](docs/runbooks/creation-vm-linux-generation2.md) : système, pilotes Hyper-V, Secure Boot, services d'intégration, mémoire attribuée, ACE du compte virtuel sur le disque, arrêt propre.

## Déploiement
- Hôte : [runbook d'installation de l'hôte](docs/runbooks/installation-hote-hyperv.md).
- VM Linux : [runbook de création d'une VM Linux de génération 2](docs/runbooks/creation-vm-linux-generation2.md), de la vérification de l'image d'installation aux contrôles finaux.

## Exploitation
- [Dépannage des ACL des dossiers Hyper-V](docs/runbooks/depannage-acl-dossiers-hyperv.md)
- Sauvegarde, restauration, points de contrôle et mises à jour : à venir avec le jalon d'exploitation.

## Structure du dépôt
```
hyperv-lab-platform/
├── README.md
├── LICENSE
├── docs/
│   ├── conventions-nommage.md
│   ├── decisions/       # ADR-001 à ADR-005
│   └── runbooks/        # installation de l'hôte, création d'une VM Linux, dépannage des ACL
├── scripts/
│   └── Test-KerlabHost.ps1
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
| Un seul administrateur : durcissement NTFS surtout préventif | Plusieurs administrateurs, groupes dédiés, modèle en tiers |
| Chiffrement BitLocker de l'hôte non vérifié | Volumes chiffrés, clés de récupération sous séquestre |
| Contrôle de conformité lancé à la main | Contrôle planifié et remonté dans la supervision |
| Pas d'intégration continue sur les scripts | Analyse statique (PSScriptAnalyzer) et tests à chaque modification |
| Disques dynamiques pour toutes les VM, surallocation surveillée | Disques fixes pour les charges sensibles (bases de données, contrôleurs de domaine sur un stockage peu supervisé), alertes de capacité |
| VM raccordées provisoirement au Default Switch (NAT de Windows) | Réseau segmenté par VLAN, adressage planifié (à venir avec le réseau virtuel Kerlab) |
| Un mot de passe commun aux comptes d'administration des VM, choisi pour la simplicité du lab | Un mot de passe unique par machine, conservé dans un coffre ou géré par LAPS côté Windows : un mot de passe commun permet le mouvement latéral |
| Connexion par mot de passe | Authentification par clé SSH, comptes déployés par cloud-init et Ansible (à venir) |

## Limites et évolutions
- **v1 (en cours) :** réseau virtuel Kerlab, images de référence Windows Server 2025 et Ubuntu Server, déploiement des VM par du code, exploitation (points de contrôle, exports), tests Pester.
- **v2 :** cluster de basculement Hyper-V imbriqué (deux hôtes, cible iSCSI, Live Migration).
- **v3 :** images reproductibles construites avec Packer.

## Projets liés
- [skills-lab](https://github.com/snarghost/skills-lab) : portfolio et fiches de révision.
- Réseau multi-sites (multisite-network-opnsense), identité et services Windows (active-directory-infrastructure), supervision (monitoring-zabbix) : à venir, hébergés sur cette plateforme.
