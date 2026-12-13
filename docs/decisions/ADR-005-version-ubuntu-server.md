# ADR-005 — Version d'Ubuntu Server des VM Linux
**Statut :** accepté · **Date :** 2026-12-12

## Contexte
Plusieurs serveurs de Kerlab tournent sous Linux : supervision, détection, automatisation, conteneurs. Ils partagent une même version d'Ubuntu Server, qui servira aussi de base à l'image de référence Linux.

Exigences :
- une version LTS (Long Term Support), avec des correctifs de sécurité pendant toute la durée de vie du lab et au-delà ;
- une version mûre pour la production ;
- la disponibilité des agents des outils prévus : Zabbix (supervision) et Wazuh (détection).

En décembre 2026, deux LTS sont disponibles : 24.04 et 26.04.

## Options envisagées
1. **Ubuntu Server 24.04 LTS (Noble Numbat).**
   - Avantages : la plus éprouvée ; tous les agents tiers la prennent en charge depuis longtemps.
   - Inconvénients : déjà à mi-vie, environ deux ans de support standard en moins ; une plateforme déployée aujourd'hui devrait être migrée plus tôt.
2. **Ubuntu Server 26.04 LTS (Resolute Raccoon).**
   - Avantages : support jusqu'en avril 2031 ; noyau Linux 7.0 avec les pilotes Hyper-V intégrés ; premier point release (26.04.1) publié fin août 2026, qui ouvre la mise à niveau depuis la 24.04, signal de maturité donné par l'éditeur.
   - Inconvénients : prise en charge plus récente par les éditeurs tiers. Le dépôt officiel de Zabbix publie des paquets pour la 26.04 (agent 2 en version 7.0), mais certains plugins de l'agent 2 sont arrivés après coup ; pour l'agent Wazuh, le fonctionnement est constaté par des retours d'expérience, la liste officielle reste à vérifier.

## Décision
**Option 2 : Ubuntu Server 26.04 LTS**, installée depuis l'image 26.04.1 vérifiée par sa signature GPG et son empreinte SHA256 (procédure : [création d'une VM Linux](../runbooks/creation-vm-linux-generation2.md)).

Raison principale : la durée de support restante. Une entreprise qui déploie une plateforme en décembre 2026 choisit la LTS courante une fois son premier point release publié.

## Conséquences
- **Positives :**
  - deux ans de support de plus qu'avec la 24.04 ;
  - un noyau récent, avec les pilotes Hyper-V (VMBus, stockage, réseau, mémoire dynamique) chargés sans installation supplémentaire.
- **Négatives et risques acceptés :**
  - la compatibilité de certains agents tiers est plus récente et doit être vérifiée avant chaque déploiement.
- **Repli :** si un agent n'est pas pris en charge, la VM concernée est déployée en 24.04 LTS, et l'écart est documenté dans le README du projet qui l'héberge.
- **Ce qu'il faudra réévaluer, et quand :**
  - au démarrage de la supervision (version de Zabbix) et de la détection (version de Wazuh) : compatibilité des agents ;
  - à la publication de 26.04.2 : renouvellement de l'image d'installation et de l'image de référence Linux.
