# hyperv-lab-platform
> Plateforme de virtualisation Hyper-V qui héberge le SI (système d'information) de Kerlab, une entreprise fictive : réseau virtuel segmenté, images de référence et déploiement des VM (machines virtuelles) par PowerShell.

**Version :** en réalisation (v1) · **Technologies :** Hyper-V, PowerShell, Windows Server 2025, Ubuntu Server 24.04 LTS (Long Term Support)

## Contexte
Kerlab est une PME (petite ou moyenne entreprise) fictive d'environ 80 salariés, avec un siège et une agence. Ce projet fournit le socle de virtualisation sur lequel reposent les autres briques de son SI : réseau, annuaire, supervision et sécurité.

## Périmètre de la v1
- Hyper-V installé et paramétré : chemins standardisés des VM et des disques.
- Réseau virtuel segmenté : commutateurs, NAT (Network Address Translation) dédié, VLAN (Virtual LAN), plan d'adressage Kerlab.
- Images de référence Windows Server 2025 et Ubuntu Server 24.04.
- Déploiement des VM en une commande, à partir d'un inventaire, de façon idempotente.
- Exploitation : points de contrôle, export et import, mesure des ressources, mises à jour.
- Validation automatisée par des tests Pester.

## Choix techniques
- [ADR-001 — Emplacement du dépôt et exécution des scripts PowerShell sous Windows](docs/decisions/ADR-001-emplacement-du-depot.md)

## Structure du dépôt
```
hyperv-lab-platform/
├── docs/
│   └── decisions/   # décisions d'architecture (ADR)
├── .gitattributes   # fins de ligne par type de fichier
└── .gitignore       # secrets et fichiers de VM exclus
```

## Licence
[MIT](LICENSE)