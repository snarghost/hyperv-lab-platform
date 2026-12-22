# ADR-009 — Protection des VM : points de contrôle de production et exports ciblés
**Statut :** accepté · **Date :** 2026-12-22

## Contexte
Les VM de Kerlab doivent pouvoir revenir en arrière après un changement raté et survivre à la perte du disque qui les porte. Ce sont deux besoins différents, souvent confondus.

Contraintes et mesures :
- un seul hôte ; les VM sont sur le SSD, les exports sur un disque dur distinct ([ADR-002](ADR-002-stockage-des-vm.md)) ;
- toute VM de l'inventaire se redéploie par script : 7 min 36 s pour deux VM ([ADR-008](ADR-008-deploiement-par-inventaire.md)). Seules ses données et sa configuration manuelle sont perdues ;
- les VM Hyper-V de la plateforme étaient en points de contrôle **standard**, qui capturent la mémoire : au retour arrière, une application reprend avec des connexions et des transactions périmées ;
- export d'une VM Windows de 16,4 Go : 2 min 48 s ; import : 4 min 10 s ;
- aucun outil de sauvegarde n'est en place avant le projet d'identité Windows.

## Options envisagées
1. **Exporter toutes les VM.**
   - Avantage : règle unique.
   - Inconvénients : espace et temps consommés pour des VM reconstruites en quelques minutes ; alertes sans enjeu, qui finissent ignorées.
2. **Exporter ce qui ne se reconstruit pas**, avec une règle déclarée par VM.
   - Avantages : effort proportionné au risque, règle lisible et contrôlée par script.
   - Inconvénient : une VM mal classée n'est pas protégée.
3. **Déployer dès maintenant un outil de sauvegarde** (Veeam Backup & Replication Community Edition).
   - Avantages : copies incrémentales, rétention, restauration d'un fichier ou d'un objet d'annuaire.
   - Inconvénients : un serveur de plus à héberger, sans donnée réelle à protéger pour l'instant.

## Décision
**Option 2, avec deux mécanismes distincts.**

- **Retour arrière après un changement : point de contrôle de production.** `CheckpointType` est déclaré dans l'inventaire : `Production` par défaut, `ProductionOnly` possible pour une base de données (échec visible plutôt que repli en standard) ; `Standard` est refusé par `New-KerlabVM.ps1`. Un point de contrôle se supprime dès la validation, au plus tard sous 3 jours.
- **Perte de la VM ou de son disque : export** sur l'autre disque physique, dans `D:\Hyper-V\Exports\<AAAA-MM-JJ>\<NOM-VM>`.
- **Règle par VM dans l'inventaire :** `ExportMaxAgeDays`, l'âge maximal du dernier export. `0` signifie « reconstruite, jamais exportée ». La valeur par défaut est 30 : une VM oubliée est signalée, pas ignorée.
- **Contrôle :** `Test-KerlabOperations.ps1` constate les points de contrôle anciens, les fichiers `.avhdx` sans point de contrôle, l'âge des exports, l'expiration des évaluations et la surallocation. Il ne corrige rien. Code `1` : écart ; code `2` : contrôle impossible, donc état inconnu.
- **Preuve :** un export compte après un essai de restauration sur une copie isolée du réseau.

Procédures : [maintenance des VM](../runbooks/maintenance-vm.md), [export et restauration](../runbooks/export-restauration-vm.md).

## Conséquences
- **Positives :**
  - restauration prouvée sur une copie isolée, avec un délai mesuré ;
  - chaque VM porte sa règle de protection, versionnée avec le reste de sa description ;
  - une seule commande révèle les oublis d'exploitation.
- **Négatives et risques acceptés :**
  - jusqu'à 30 jours de données perdues en cas de sinistre, acceptable tant que la plateforme ne porte que des données d'essai ;
  - exports complets, sans copie incrémentale ni restauration d'un fichier isolé ;
  - exports et VM dans la même machine : un vol, un incendie ou un rançongiciel atteint les deux ;
  - exports lancés à la main ; le script contrôle leur présence et leur date, pas leur contenu.
- **Ce qu'il faudra réévaluer, et quand :**
  - au projet d'identité Windows (P2) : âge maximal des exports, puis sauvegarde par un outil dédié et restauration d'objets d'annuaire ;
  - à la supervision (P3) : exécution planifiée du contrôle et alertes ;
  - au projet cloud (P6) : copie hors site.
