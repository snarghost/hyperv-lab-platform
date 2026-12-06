# ADR-002 — Stockage des VM : hiérarchisation NVMe / HDD
**Statut :** accepté · **Date :** 2026-12-04

## Contexte
La plateforme Hyper-V de Kerlab repose sur un hôte unique (Windows 11 Pro), équipé de deux disques :

| Disque | Type | Volume | Rôle actuel |
|---|---|---|---|
| SSD NVMe (Non-Volatile Memory Express), environ 512 Go | rapide (dizaines de milliers d'IOPS) | `C:` | système de l'hôte |
| HDD SATA, 1 To, 5 400 tr/min | lent (environ 80 à 100 IOPS (opérations d'entrée-sortie par seconde)) | `D:` | données |

Par défaut, Hyper-V range la configuration des VM (machines virtuelles) et leurs disques dans deux dossiers distincts de `C:\ProgramData`. Ce choix disperse les fichiers d'une même VM et les place sur le volume système sans règle de capacité.

Exigences :
- **performances :** plusieurs VM actives en même temps (pare-feu, contrôleurs de domaine, serveurs Linux) ;
- **exploitation :** une VM doit pouvoir être sauvegardée, exportée, déplacée ou supprimée d'un seul geste ;
- **disponibilité de l'hôte :** le volume système ne doit jamais être saturé. Quand le volume qui porte ses disques est presque plein, Hyper-V met la VM en pause (`Paused-Critical`) ; quand c'est le volume système, l'hôte entier est dégradé ;
- **sauvegarde :** les exports ne doivent pas partager le disque physique des VM ;
- **coût :** pas d'achat de matériel.

## Options envisagées
1. **Tout sur le NVMe (`C:\Hyper-V`)** : performances maximales. Mais l'espace est limité, et les exports se retrouveraient sur le même disque physique que les VM : une panne du disque emporterait les deux.
2. **Tout sur le HDD (`D:\Hyper-V`)** : beaucoup d'espace, et le volume système est préservé. Mais les performances sont insuffisantes dès que plusieurs VM fonctionnent en même temps (démarrages lents, mises à jour très longues).
3. **Stockage hiérarchisé** : les données « chaudes » sur le NVMe, les données « froides » sur le HDD. C'est un compromis entre performances et capacité, et la séparation des exports est assurée. En contrepartie, le NVMe porte à la fois le système et les VM, et sa capacité doit être surveillée.
4. **Ajout d'un SSD dédié aux VM** : c'est la meilleure solution technique, mais elle demande un achat. Elle est écartée à ce stade.

## Décision
**Option 3, le stockage hiérarchisé :**

| Données | Emplacement | Support |
|---|---|---|
| VM : configuration, disques virtuels (VHDX), points de contrôle | `C:\Hyper-V\VMs\<nom-vm>\` (un dossier par VM) | NVMe |
| Médias d'installation (ISO) | `D:\Hyper-V\ISO\` | HDD |
| Exports et sauvegardes | `D:\Hyper-V\Exports\` | HDD |
| Images de référence | décision au jalon 4 : NVMe en cas de disques de différenciation (image parente lue en continu), HDD en cas de copies | — |

Paramètres de l'hôte : `VirtualMachinePath` et `VirtualHardDiskPath` = `C:\Hyper-V\VMs`.

**Règle de capacité :** le volume `C:` conserve en permanence au moins 70 Go libres (environ 15 %).

**Raison principale :** les VM obtiennent les performances du NVMe, et les données lues rarement, ainsi que les sauvegardes, restent sur un autre disque physique.

## Conséquences
- **Positives :**
  - chaque VM est autonome dans son dossier : export, déplacement et suppression sans fichier oublié ;
  - performances adaptées à plusieurs VM simultanées ;
  - une panne du NVMe n'emporte pas les exports.
- **Négatives et risques acceptés :**
  - le système de l'hôte et les VM partagent le même volume. En production, ils seraient sur des volumes séparés, avec un stockage partagé entre hôtes (SAN (Storage Area Network), SMB 3 (Server Message Block) ou CSV (Cluster Shared Volumes)) ;
  - les sauvegardes restent sur la même machine. La règle 3-2-1 (trois copies, deux supports, une hors site) n'est pas respectée ;
  - la capacité du NVMe limite le nombre de VM : il faut n'allumer et ne conserver que ce que le projet exige.
- **Ce qu'il faudra réévaluer, et quand :**
  - jalon 4 : emplacement des images de référence ;
  - P2 et P4 : capacité restante sur `C:` (contrôleurs de domaine, Wazuh) ;
  - P3 : supervision du seuil des 70 Go libres ;
  - P0 v2 : stockage partagé iSCSI (Internet Small Computer Systems Interface) pour le cluster.
