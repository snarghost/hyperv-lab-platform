# Runbook — Dépannage des ACL des dossiers Hyper-V
**Périmètre :** `C:\Hyper-V`, `D:\Hyper-V` et leur contenu · **Fréquence :** ponctuelle, sur alerte · **Durée estimée :** 15 min · **Impact :** aucun pour les VM en cours, si les ACE des comptes virtuels sont conservées

## Objet
Remettre en conformité les permissions des dossiers Hyper-V (ADR-004) quand `scripts/Test-KerlabHost.ps1` signale un contrôle « ACL » en KO.

Rappel de l'état attendu sur chaque racine :
- héritage coupé ;
- exactement trois ACE explicites, en contrôle total `(OI)(CI)(F)` : Système (`S-1-5-18`), Administrateurs (`S-1-5-32-544`), Administrateurs Hyper-V (`S-1-5-32-578`).

## Prérequis
- Session PowerShell **élevée**, à la racine du dépôt.
- Un dossier pour la sauvegarde des ACL, hors du périmètre (par exemple `Documents\relevés`).

## Procédure

### 1. Symptôme
```powershell
.\scripts\Test-KerlabHost.ps1 | Where-Object Statut -eq 'KO' | Format-List
```
`Format-List` affiche la colonne `Observe` en entier. Elle indique l'état de l'héritage et la liste des SID présents.

### 2. Diagnostic
```powershell
icacls D:\Hyper-V                                     # ACE de la racine
icacls D:\Hyper-V /T /C | Select-String '<compte>'    # occurrences d'un compte dans l'arborescence
```
Lecture :
- une ligne **sans** `(I)` est une ACE explicite ; une ligne avec `(I)` est héritée de la racine et disparaît avec elle ;
- sous `C:\Hyper-V\VMs`, Hyper-V pose lui-même des ACE explicites. Elles sont **légitimes** et ne doivent pas être supprimées :

| Emplacement | ACE posées par Hyper-V | Moment |
|---|---|---|
| Dossier d'une VM (`C:\Hyper-V\VMs\<NOM-VM>`) | un SID de capacité `S-1-15-3-1024-…` (affiché sans nom) ; `CREATEUR PROPRIETAIRE` ; `NT VIRTUAL MACHINE\Virtual Machines` (lecture et création de fichiers, sans contrôle total) | création de la VM |
| Disque d'une VM (`*.vhdx`) | `NT VIRTUAL MACHINE\<GUID de la VM>:(R,W)` et le même SID de capacité en `(R,W)` | rattachement du disque par Hyper-V |

Le GUID du compte virtuel est l'identifiant de la VM : `(Get-VM <NOM-VM>).VMId`.

### 3. Causes et résolution
| Constat | Cause probable | Résolution |
|---|---|---|
| ACE nominative en plus (compte d'un administrateur) | Dossier ouvert dans l'Explorateur sans élévation, puis bouton « Continuer » | Étapes 4 et 5 |
| `héritage coupé : False` | Héritage réactivé (propriétés du dossier, outil tiers) | Étape 4, puis `icacls <racine> /inheritance:r` |
| Bon SID mais droits ou drapeaux différents | ACE modifiée à la main | Étape 4, puis `icacls <racine> /grant:r '*<SID>:(OI)(CI)F'` |
| Une des trois ACE manquante | ACE supprimée | Étape 4, puis `/grant:r` pour le SID manquant |

### 4. Sauvegarder l'état actuel
`icacls` n'a pas de mode simulation : on sauvegarde avant toute modification.
```powershell
icacls D:\Hyper-V /save "$env:USERPROFILE\Documents\relevés\acl-hyperv-D-avant-correction.txt" /T /C
```

### 5. Retirer l'ACE en trop
```powershell
icacls D:\Hyper-V /remove:g '<poste>\<compte>'
```
`/remove:g` retire les autorisations accordées à ce compte. Le compte peut aussi être désigné par son SID : `'*<SID-du-compte>'`.

Si le diagnostic a trouvé une ACE explicite du même compte plus bas dans l'arborescence, appliquer la même commande à ce chemin.

## Vérification
```powershell
icacls D:\Hyper-V                                     # trois ACE attendues
icacls D:\Hyper-V /T /C | Select-String '<compte>'    # aucune ligne
.\scripts\Test-KerlabHost.ps1 ; $LASTEXITCODE         # contrôles OK, code 0
```
Dans une session **non élevée** :
```powershell
Get-ChildItem D:\Hyper-V   # accès refusé attendu
```

## Retour arrière
```powershell
icacls D:\ /restore "$env:USERPROFILE\Documents\relevés\acl-hyperv-D-avant-correction.txt"
```
On restaure depuis le dossier **parent** de celui qui a été sauvegardé.

## Prévention
- Déposer les fichiers (ISO, VHDX) depuis une session élevée : `Copy-Item <source> D:\Hyper-V\ISO\`.
- Ne pas parcourir ces dossiers avec l'Explorateur sans élévation ; ne jamais valider le bouton « Continuer ».
- Lancer `Test-KerlabHost.ps1` après toute intervention sur l'hôte, et régulièrement (à planifier avec le projet de supervision).

## Dépannage
| Symptôme | Diagnostic | Cause probable | Résolution |
|---|---|---|---|
| `icacls` : accès refusé | Titre de la fenêtre, `IsInRole(Administrator)` | Session non élevée | Relancer la console en administrateur |
| VM « accès refusé » au démarrage après correction | `icacls <fichier>.vhdx` | ACE du compte virtuel de la VM supprimée par erreur | Retour arrière, ou rattacher le disque par Hyper-V (`Add-VMHardDiskDrive`) |
| VM « accès refusé » au démarrage d'un disque copié | `icacls <fichier>.vhdx` : aucune ACE `NT VIRTUAL MACHINE\<GUID>` | Disque copié à la main : il n'a que les ACE héritées | Rattacher le disque par Hyper-V (`Add-VMHardDiskDrive`), qui pose l'ACE |
| SID `S-1-15-3-1024-…` inconnu dans un dossier de VM | `icacls` sur le dossier de la VM | ACE de capacité posée par Hyper-V à la création de la VM | Aucune : ACE légitime, à conserver |
| `Test-KerlabHost.ps1` toujours en KO | `Format-List` de nouveau | Une autre cause du tableau de l'étape 3 | Traiter la cause correspondante |
