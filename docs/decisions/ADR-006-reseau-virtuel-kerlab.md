# ADR-006 — Réseau virtuel de la plateforme
**Statut :** accepté · **Date :** 2026-12-14

## Contexte
Les VM de Kerlab ont besoin d'un réseau qui reproduise celui d'une entreprise : adressage planifié et stable, segmentation par VLAN, sortie vers Internet pour les mises à jour, isolement vis-à-vis du réseau local de l'hôte. Jusqu'ici, la première VM utilisait le Default Switch de Hyper-V.

Contraintes mesurées sur l'hôte :
- un seul poste physique, relié au réseau local par **Wi-Fi** (carte Ethernet inutilisée) ;
- le Default Switch et WSL utilisent des préfixes choisis par Windows dans `172.16.0.0/12`, qui peuvent changer au redémarrage, et n'offrent ni adressage maîtrisé ni réglage ;
- WinNAT (`New-NetNat`) n'accepte qu'**un seul préfixe interne par hôte** ;
- le pare-feu de Kerlab (OPNsense) n'arrivera qu'avec le projet réseau multi-sites : jusque-là, l'hôte est le seul équipement capable de router.

Le plan d'adressage de Kerlab réserve `10.10.0.0/16` au siège ([plan d'adressage](../plan-adressage.md)).

## Options envisagées
1. **Default Switch.**
   - Avantages : aucune configuration, accès Internet immédiat.
   - Inconvénients : préfixe imposé et variable, DHCP non maîtrisé, impossible de reproduire le plan d'adressage ; ne convient qu'à un usage provisoire.
2. **Commutateur externe sur la carte réseau de l'hôte.**
   - Avantages : les VM sont des machines à part entière du réseau local, sans traduction d'adresses.
   - Inconvénients : le pont sur une carte Wi-Fi est peu fiable ; la création du commutateur coupe le réseau de l'hôte pendant la bascule ; les VM apparaissent sur le réseau local, qui n'appartient pas au lab ; l'adressage de Kerlab entrerait en conflit avec celui du réseau local.
3. **Commutateur interne avec NAT dédié (WinNAT).**
   - Avantages : réseau isolé du réseau local (le NAT ne laisse sortir que le trafic initié par les VM) ; adressage entièrement maîtrisé ; fonctionne avec une carte Wi-Fi ; entièrement scriptable.
   - Inconvénients : un seul préfixe NAT par hôte ; ni DHCP ni DNS fournis ; l'hôte joue le rôle de passerelle tant qu'aucun pare-feu n'existe.
4. **Commutateur privé.**
   - Avantages : isolement total.
   - Inconvénients : aucune sortie vers Internet sans VM routeur, qui n'existe pas encore. Réservé à des segments qui passeront par le pare-feu.

## Décision
**Option 3 : un commutateur interne `Kerlab-LAN` et un NAT `Kerlab-NAT`.**
- **NAT sur tout le siège :** `10.10.0.0/16`, puisque WinNAT n'accepte qu'un préfixe par hôte.
- **Passerelle provisoire :** la carte de l'hôte `vEthernet (Kerlab-LAN)` porte `10.10.10.1/24`, en **accès VLAN 10** (serveurs), sans passerelle par défaut (la route par défaut de l'hôte reste sur sa carte physique).
- **VLAN sur les cartes des VM :** mode accès pour les serveurs ; mode trunk réservé aux équipements qui desservent plusieurs VLAN (le futur pare-feu).
- **Adressage fixe, DNS provisoire :** pas de DHCP ; adresse, passerelle et DNS déclarés dans chaque VM ; résolveurs publics en attendant le DNS de l'annuaire.
- **Protection des cartes des VM :** usurpation d'adresse MAC désactivée, DHCP Guard et Router Guard activés. Exceptions limitées aux cartes qui en ont besoin et documentées : serveur DHCP (DHCP Guard désactivé), routeur ou pare-feu (Router Guard désactivé), nœud CARP, hôte imbriqué ou hôte de conteneurs en `macvlan` (usurpation MAC autorisée, adresse MAC statique).
- **Mise en œuvre par code :** `scripts/Set-KerlabNetwork.ps1`, idempotent ([runbook du réseau virtuel](../runbooks/reseau-virtuel-kerlab.md)).

## Conséquences
- **Positives :**
  - le plan d'adressage de Kerlab s'applique tel quel ;
  - le réseau local de l'hôte ne voit pas les VM ;
  - le réseau se reconstruit en une commande, et une dérive se corrige en relançant le script.
- **Négatives et risques acceptés :**
  - tant que l'hôte est la passerelle, seul le VLAN 10 sort vers Internet : il n'y a pas de routage entre VLAN ;
  - aucun filtrage entre les VM d'un même VLAN, ni de pare-feu entre les VLAN ;
  - le commutateur virtuel n'inspecte pas le contenu ARP : l'empoisonnement ARP reste possible au sein d'un VLAN (parades : segmentation, chiffrement des flux, détection) ;
  - pas de DHCP : chaque VM reçoit sa configuration réseau par son déploiement.
- **Ce qu'il faudra réévaluer, et quand :**
  - au déploiement du pare-feu : il devient la passerelle de tous les VLAN (trunk), et le rôle de l'hôte se réduit au NAT du lien WAN du pare-feu (nouvel ADR) ;
  - à la mise en service de l'annuaire : DNS interne à la place des résolveurs publics, DHCP pour le VLAN des postes.
