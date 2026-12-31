# Journal des versions
Les versions suivent le [versionnage sémantique](https://semver.org/lang/fr/).

## [1.0.0] — 2026-12-31
Première version complète : plateforme Hyper-V sur un hôte, déployée, contrôlée et exploitée par du code.

### Ajouté
- **Hôte :** activation de Hyper-V, stockage hiérarchisé, durcissement des dossiers des VM et script de conformité (`Test-KerlabHost.ps1`, 11 contrôles).
- **Réseau virtuel :** commutateur interne, NAT, plan d'adressage par VLAN, profil de protection des cartes et script idempotent (`Set-KerlabNetwork.ps1`).
- **Images de référence :** Windows Server 2025 (Core et expérience de bureau) et Ubuntu Server 26.04 LTS, généralisées et validées sur un clone ; préparation de l'image Linux (`prepare-linux-image.sh`).
- **Déploiement :** inventaire PSD1 et script `New-KerlabVM.ps1` : création des VM Linux et Windows, comparaison avec l'inventaire, correction des écarts.
- **Exploitation :** points de contrôle de production, exports et restauration, règles de protection par VM et contrôle régulier (`Test-KerlabOperations.ps1`).
- **Tests :** tests Pester du code et de la plateforme, avec une commande unique (`Invoke-KerlabTest.ps1`).
- **Documentation :** dix décisions d'architecture (ADR), neuf runbooks, conventions de nommage, plan d'adressage, écarts entre le lab et la production.

### Limites connues
- Un seul hôte : ni cluster, ni Live Migration.
- Remplacement d'un serveur d'évaluation et restauration en place : procédures écrites, pas encore éprouvées.
- Tests et contrôles lancés à la main.

[1.0.0]: https://github.com/snarghost/hyperv-lab-platform/releases/tag/v1.0.0
