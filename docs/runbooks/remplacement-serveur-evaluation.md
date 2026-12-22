# Runbook — Remplacement d'un serveur Windows d'évaluation
**Périmètre :** serveurs Kerlab sous Windows Server 2025 en version d'évaluation · **Fréquence :** avant l'expiration (180 jours après l'activation) · **Durée estimée :** une demi-journée par serveur, hors période d'observation · **Impact :** coupure courte au moment de la bascule, à planifier

> **Statut : procédure définie, non éprouvée.** Aucun serveur n'est encore arrivé à échéance. À exécuter une première fois sur une VM d'essai, puis à corriger avant de l'appliquer à un serveur de production.

## Objet
Remplacer un serveur avant l'expiration de sa licence d'évaluation. Une fois expiré, il s'éteint toutes les heures. La prolongation (`rearm`) a été consommée par Sysprep : un serveur issu des images de référence ne se prolonge pas ([ADR-007](../decisions/ADR-007-images-de-reference.md)).

Le remplacement se fait **côte à côte** : le nouveau serveur est construit et vérifié pendant que l'ancien assure encore le service.

## Déclenchement
`Test-KerlabOperations.ps1` signale une expiration à 30 jours ou moins. Pour un serveur critique, commencer 60 jours avant :
```powershell
.\scripts\Test-KerlabOperations.ps1 -EvalWarningDays 60 | Where-Object Controle -eq 'Licence évaluation'
```

## Prérequis
- Image de référence à jour et validée ([runbook des images](images-de-reference.md)).
- Export récent de l'ancien serveur ([runbook d'export](export-restauration-vm.md)).
- Espace disque pour deux serveurs en parallèle : contrôle « Surallocation » positif avec le nouveau disque.
- Liste des rôles, partages, tâches planifiées, certificats et applications de l'ancien serveur.

## Procédure
1. **Déclarer** le nouveau serveur dans l'inventaire, avec le numéro suivant et une nouvelle adresse (exemple : `KER-FS02` pour remplacer `KER-FS01`).
2. **Déployer** : `.\scripts\New-KerlabVM.ps1 -Name KER-FS02`, puis reporter `DeployedOn` et `EvalExpiresOn` dans l'inventaire.
3. **Configurer** le rôle par script, à l'identique de l'ancien.
4. **Copier les données** une première fois, service ouvert :
   ```powershell
   robocopy '\\KER-FS01\<partage>' 'E:\<dossier>' /MIR /COPYALL /R:2 /W:5 /LOG:C:\Temp\copie-1.log
   ```
   `/MIR` supprime de la destination ce qui n'existe pas dans la source : vérifier l'ordre des chemins, et simuler avec `/L` d'abord. Les droits accordés à des comptes **locaux** ne sont pas valables sur le nouveau serveur ; ceux du domaine le sont.
5. **Tester** le nouveau serveur avec un compte utilisateur ordinaire.
6. **Basculer**, dans une fenêtre de maintenance : couper l'accès à l'ancien serveur, relancer la copie pour les dernières modifications, puis faire pointer les clients vers le nouveau (alias DNS (Domain Name System) ou espace de noms DFS (Distributed File System), plutôt que le nom du serveur).
7. **Observer** : arrêter l'ancien serveur sans le supprimer, pendant une semaine.
8. **Retirer** : dernier export de l'ancien serveur, retrait du domaine, suppression de la VM et de son entrée dans l'inventaire.

### Cas d'un contrôleur de domaine
Il ne se copie pas et ne se restaure pas pour être remplacé : l'annuaire se réplique. Un contrôleur à la fois :
1. déployer un nouveau serveur, le joindre au domaine et le promouvoir ;
2. vérifier la réplication (`repadmin /replsummary`, `dcdiag`) ;
3. transférer les rôles FSMO (Flexible Single Master Operations) que porte l'ancien ;
4. mettre à jour les adresses DNS des clients et des serveurs ;
5. rétrograder l'ancien contrôleur, puis le retirer.

Un contrôleur en version d'évaluation ne se convertit pas en version sous licence.

## Vérification
- Service rendu par le nouveau serveur, testé depuis un poste client.
- `.\scripts\New-KerlabVM.ps1 -WhatIf` et `.\scripts\Test-KerlabOperations.ps1` : code `0`.
- Aucune connexion restante vers l'ancien serveur avant son arrêt (`Get-SmbSession` pour un serveur de fichiers).

## Retour arrière
Jusqu'à l'étape 7 : redémarrer l'ancien serveur et remettre l'alias vers lui. Les données écrites sur le nouveau serveur depuis la bascule sont à recopier.

## Dépannage
| Symptôme | Diagnostic | Cause probable | Résolution |
|---|---|---|---|
| Le serveur s'éteint toutes les heures | `cscript C:\Windows\System32\slmgr.vbs /dlv` | Évaluation expirée | Exporter les données en priorité, puis remplacer le serveur |
| Accès refusé aux fichiers copiés | `icacls <dossier>` : SID non résolus | Droits accordés à des comptes locaux de l'ancien serveur | Réattribuer les droits à des groupes du domaine |
| Des clients utilisent encore l'ancien serveur | `Get-SmbSession` sur l'ancien | Lecteurs réseau liés au nom du serveur | Les faire pointer vers l'alias |
