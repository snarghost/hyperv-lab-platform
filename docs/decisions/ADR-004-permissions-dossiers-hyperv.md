# ADR-004 — Permissions NTFS restreintes sur les dossiers Hyper-V
**Statut :** accepté · **Date :** 2026-12-06

## Contexte
Les dossiers de la plateforme (`C:\Hyper-V` pour les VM, `D:\Hyper-V` pour les ISO et les exports, voir ADR-002) sont créés à la racine des volumes. Ils héritent donc des permissions par défaut de ces racines, qui accordent des droits aux groupes Utilisateurs et Utilisateurs authentifiés.

Or ces dossiers contiennent des données sensibles :
- les disques virtuels (VHDX) des VM : qui peut lire le VHDX d'un contrôleur de domaine peut copier la base `NTDS.dit` hors ligne, sans authentification et sans trace dans les journaux du contrôleur ;
- les exports, qui sont des copies complètes des VM ;
- les configurations et les points de contrôle.

Contraintes :
- le service de gestion des VM (`vmms`) et les processus des VM doivent garder l'accès ;
- l'administration doit rester possible depuis une session élevée ;
- la règle doit être vérifiable automatiquement, quelle que soit la langue de Windows.

## Options envisagées
1. **Conserver l'héritage par défaut.**
   - Avantage : aucune action.
   - Inconvénient : tout compte local authentifié peut lire, voire modifier, les fichiers des VM.
2. **Couper l'héritage et n'accorder le contrôle total qu'à Système, Administrateurs et Administrateurs Hyper-V, désignés par leur SID.**
   - Avantages : moindre privilège ; un compte sans élévation n'a aucun accès ; règle vérifiable par SID.
   - Inconvénient : toute manipulation de fichiers passe par une session élevée.
3. **Option 2, plus une ACE pour le compte de l'administrateur.**
   - Avantage : confort d'utilisation de l'Explorateur.
   - Inconvénient : une ACE nominative s'applique aussi au jeton non élevé du compte ; elle annule l'effet de l'option 2 pour tous les programmes lancés par ce compte.
4. **Chiffrement du volume (BitLocker) seul.**
   - Avantage : protège les données si le disque est volé.
   - Inconvénient : ne protège pas contre un accès local depuis Windows démarré. Complémentaire, pas alternatif.

## Décision
**Option 2.** Sur `C:\Hyper-V` et `D:\Hyper-V` :
- héritage coupé ;
- exactement trois ACE explicites en contrôle total, propagées aux sous-dossiers et aux fichiers `(OI)(CI)` :

| Principal | SID |
|---|---|
| Système | `S-1-5-18` |
| Administrateurs | `S-1-5-32-544` |
| Administrateurs Hyper-V | `S-1-5-32-578` |

Les SID sont utilisés plutôt que les noms, qui changent avec la langue de Windows (« Administrateurs » / « Administrators »).

Les VM accèdent à leurs propres fichiers par leur compte virtuel `NT VIRTUAL MACHINE\<GUID de la VM>`. Hyper-V ajoute une ACE explicite pour ce compte sur les fichiers d'une VM quand ils sont créés ou rattachés par Hyper-V. Ces ACE sont légitimes et ne doivent pas être supprimées.

## Conséquences
- **Positives :**
  - un compte sans élévation ne peut ni lire ni modifier les fichiers des VM ;
  - la conformité est contrôlée par `scripts/Test-KerlabHost.ps1` (héritage, SID, droits et drapeaux de propagation).
- **Négatives et risques acceptés :**
  - les fichiers (ISO, VHDX) se déposent depuis une session élevée (`Copy-Item`) ;
  - ouvrir ces dossiers dans l'Explorateur sans élévation propose un bouton « Continuer », qui ajoute une ACE nominative et annule le durcissement. Détection et correction : [runbook de dépannage](../runbooks/depannage-acl-dossiers-hyperv.md) ;
  - un VHDX copié à la main n'a pas l'ACE du compte virtuel de la VM : la VM refuse de démarrer (« accès refusé »). On rattache le disque par Hyper-V (`Add-VMHardDiskDrive`), qui pose l'ACE.
- **Ce qu'il faudra réévaluer, et quand :**
  - avec le domaine Active Directory : remplacer le groupe local Administrateurs par un groupe d'administration dédié, dans un modèle en tiers ;
  - avec le stockage partagé du cluster (v2 de cette plateforme) : définir les permissions sur le volume partagé ;
  - l'activation de BitLocker sur les volumes de l'hôte, en complément.
