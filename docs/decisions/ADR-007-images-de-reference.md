# ADR-007 — Images de référence : copies complètes d'images généralisées
**Statut :** accepté · **Date :** 2026-12-17

## Contexte
Les serveurs de Kerlab doivent être déployés vite, à l'identique et à jour. Installer chaque système depuis l'ISO est lent et produit des serveurs différents. Il faut donc des images de référence, pour Windows Server et pour Ubuntu Server.

Contraintes et mesures :
- les VM (machines virtuelles) sont sur le SSD NVMe de l'hôte, avec un seuil de 70 Go libres ([ADR-002](ADR-002-stockage-des-vm.md)) ; le disque dur est lent, mais plus grand ;
- chaque clone doit avoir sa propre identité. Depuis les mises à jour du 29 août 2025, des machines Windows Server 2025 qui partagent le même SID (Security Identifier) ne s'authentifient plus entre elles (Microsoft, KB5070568) ;
- aucun budget de licence : Windows Server 2025 est utilisé en version d'évaluation (180 jours). L'installation ne dispose que d'un `rearm` (prolongation), consommé par Sysprep : un clone ne se prolonge pas ;
- taille des images : 15,3 Gio pour Windows Core, 22 Gio pour Windows avec expérience de bureau, 4,1 Gio pour Ubuntu.

## Options envisagées
1. **Disques de différenciation** (une image parente, un disque d'écarts par VM).
   - Avantages : création immédiate, faible occupation au départ.
   - Inconvénients : toutes les VM dépendent d'un seul fichier ; un parent modifié ou perdu rend tous les enfants inutilisables, contrôleurs de domaine compris ; l'image doit rester sur le SSD ; le gain diminue à chaque mise à jour.
2. **Copies complètes** de l'image généralisée.
   - Avantages : chaque VM est autonome, s'exporte et se restaure seule ; l'image, lue seulement à la copie, peut rester sur le disque dur.
   - Inconvénients : copie de quelques minutes ; espace occupé pour chaque VM.
3. **Installation automatisée depuis l'ISO** pour chaque VM.
   - Avantages : aucune image à stocker.
   - Inconvénients : plus lente, mises à jour à réinstaller à chaque fois.

## Décision
**Option 2 : des copies complètes d'images généralisées, stockées dans `D:\Hyper-V\Images`.** Raison principale : l'autonomie des VM durables, en particulier des contrôleurs de domaine. Un disque de différenciation reste possible pour une VM jetable.

- **Chaîne :** ISO → source → image → serveurs. La source (`KER-IMG<NN>`) n'est jamais généralisée : c'est une copie qui l'est. L'image est en lecture seule et n'est jamais démarrée.
- **Validation :** une image n'est utilisable qu'après le contrôle d'un clone (identité, réseau, réglages).
- **Windows :** édition Standard, adaptée à une entreprise de 80 salariés ; Core par défaut, expérience de bureau réservée au poste d'administration et aux usages qui l'exigent ; système en anglais, pour des messages et des noms de groupes faciles à rechercher, avec clavier et formats français.
- **Ubuntu :** version de l'[ADR-005](ADR-005-version-ubuntu-server.md), sans LVM (Logical Volume Manager) pour que `cloud-init` agrandisse seul la partition ; démon d'échange de paires clé-valeur installé, pour que Hyper-V connaisse l'adresse des VM.
- **VHDX :** dynamiques, blocs de 1 Mo. Avec les blocs de 32 Mo par défaut, l'image Windows Core occupait 2 Gio de plus après compactage.
- **Contenu :** mises à jour et réglages communs seulement. Ni rôle, ni appartenance au domaine, ni donnée.

Procédure : [runbook des images de référence](../runbooks/images-de-reference.md).

## Conséquences
- **Positives :**
  - un serveur à jour, avec sa propre identité, s'obtient par une copie ;
  - la perte ou la mise à jour d'une image n'a aucun effet sur les serveurs en service ;
  - le premier démarrage d'un clone Ubuntu est entièrement automatique.
- **Négatives et risques acceptés :**
  - environ 15 Gio par serveur Windows à la création ;
  - un serveur Windows d'évaluation se remplace avant 180 jours : nouveau clone, configuration par script, reprise des données ou du rôle, retrait de l'ancien. Les contrôleurs de domaine se remplacent un par un ;
  - images construites à la main, donc moins reproductibles que par du code ;
  - le compte d'administration Linux et son mot de passe de lab sont présents dans l'image Ubuntu, en attendant l'authentification par clé SSH.
- **Ce qu'il faudra réévaluer, et quand :**
  - avant le projet de supervision, ou dès que `C:` passe sous 90 Go libres : disques de différenciation pour les VM jetables ;
  - au déploiement par code : fichier de réponses `unattend.xml` pour Windows, clé SSH à la place du mot de passe pour Ubuntu ;
  - en v3 : construction des images avec Packer.
