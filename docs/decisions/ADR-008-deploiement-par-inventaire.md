# ADR-008 — Déploiement des VM par un inventaire PSD1 et un script idempotent
**Statut :** accepté · **Date :** 2026-12-21

## Contexte
Les serveurs de Kerlab sont créés à partir des images de référence ([ADR-007](ADR-007-images-de-reference.md)). Créés à la main, ils dérivent : une étape oubliée, un VLAN ou une protection de carte réseau différents d'une VM à l'autre, des réglages régionaux laissés à l'écran du premier démarrage. Il faut décrire chaque VM une seule fois, la déployer en une commande, puis détecter et corriger les écarts.

Contraintes :
- les scripts sont écrits pour Windows PowerShell 5.1 et compatibles 7.6 ([ADR-003](ADR-003-scripts-powershell.md)) ;
- aucun secret dans le dépôt : ni mot de passe, ni clé privée ;
- une VM peut porter des données : aucune action automatique ne doit les détruire ni interrompre un service sans autorisation ;
- l'adresse MAC dynamique d'une VM Hyper-V n'est attribuée qu'au premier démarrage ;
- un fichier de réponses Windows ne contient le mot de passe qu'encodé en base64, ce qui est réversible.

## Options envisagées
1. **Format de l'inventaire**
   - **PSD1** (fichier de données PowerShell) : lu nativement par `Import-PowerShellDataFile` sous 5.1 et 7.6, sans exécution de code ; accepte les commentaires.
   - **JSON** : universel, mais sans commentaires ; l'outil d'automatisation du projet P5 (Ansible) aura son propre inventaire.
2. **Traitement des écarts**
   - recréer la VM dès qu'elle diffère de l'inventaire : simple, mais destructeur ;
   - corriger ce qui peut l'être sans recréer et signaler le reste.
3. **Configuration de l'invité Windows**
   - tout dans `unattend.xml`, réseau compris : la carte se désigne par une adresse MAC inconnue avant le premier démarrage ;
   - `unattend.xml` pour l'identité et le premier démarrage, PowerShell Direct pour le réseau, les disques et l'activation.

## Décision
**Un inventaire PSD1 (`inventory/kerlab-vms.psd1`) décrit l'état voulu ; `scripts/New-KerlabVM.ps1` crée les VM absentes, corrige les écarts corrigeables et signale les autres.**

- **Validation d'abord :** l'inventaire entier est validé avant toute comparaison (nom, image, adresse unique dans le sous-réseau et la plage des adresses fixes, mémoire cohérente, clé SSH). Une seule erreur arrête le script (code `2`) : un inventaire faux appliqué par un script se propage à toutes les VM.
- **Écarts :**
  - *corrigeables à chaud* : commutateur, VLAN (en repassant par `-Untagged`), protections des cartes, ajout du disque de données ;
  - *corrigeables VM arrêtée* : vCPU, mémoire. Une VM éteinte est corrigée ; une VM démarrée n'est arrêtée (arrêt propre de l'invité, puis redémarrage) qu'après confirmation ou avec `-Force`. Sans personne pour confirmer, l'écart est signalé « Arrêt requis » ;
  - *structurels* : génération, image d'origine, taille du disque de données. Jamais corrigés : la VM se remplace côte à côte.
- **Création :** la VM est construite éteinte, puis démarrée. Si une étape échoue avant le démarrage, le script supprime ce que **cette exécution** a créé, et rien d'autre ; un dossier ou une VM trouvés existants ne sont jamais supprimés.
- **Identité de l'invité, injectée une fois, à la création :**
  - Linux : disque NoCloud (nom, adresse fixe sans `match: macaddress`, clé SSH publique, authentification SSH par mot de passe interdite) ;
  - Windows : `unattend.xml` (nom, mot de passe `Administrator`, région `fr-FR`, clavier français seul, langue `en-US`, écrans du premier démarrage), puis PowerShell Direct (adresse, DNS, disque de données, activation, vérifications) et suppression de `unattend.xml`.
- **Secrets :** le mot de passe `Administrator` est demandé à l'exécution et n'est écrit que dans le disque de la VM ; la clé SSH est lue dans le profil Windows, seule sa partie publique est injectée.
- **Provenance :** l'image d'origine, le rôle et la date de déploiement sont écrits dans les notes de la VM (`Kerlab-Image=`, `Kerlab-Role=`, `Kerlab-DeployedOn=`).
- **Sortie :** un objet par élément (`VM`, `Element`, `Attendu`, `Observe`, `Ecart`, `ArretRequis`, `Action`) ; codes `0` conforme, `1` écart, `2` inventaire invalide ou échec.

Procédure : [runbook de déploiement des VM](../runbooks/deploiement-vm.md).

## Conséquences
- **Positives :**
  - une VM Linux ou Windows conforme se déploie en une commande ; tout l'inventaire se reconstruit en moins de 8 minutes (mesuré : 7 min 36 s pour deux VM) ;
  - réglages régionaux et premier démarrage imposés, plus jamais supposés hérités de l'image ;
  - `-WhatIf` montre les créations et corrections prévues sans rien modifier ; la même commande sert de contrôle de conformité ;
  - relancer le script sur un lab conforme ne fait aucune action.
- **Négatives et risques acceptés :**
  - l'adresse IP de l'invité n'est pas comparée sur une VM existante : elle est injectée à la création et vérifiée dans l'invité ;
  - le registre de l'inventaire (`DeployedOn`, `EvalExpiresOn`) est rempli à la main à partir de la sortie du script ;
  - une VM créée hors du script n'a pas de notes de provenance : son image apparaît « Inconnue » (écart structurel signalé) ;
  - un échec après le démarrage laisse la VM en place, pour le diagnostic.
- **Ce qu'il faudra réévaluer, et quand :**
  - au projet d'identité Windows (P2) : jonction au domaine, rôles, compte d'administration nominatif sous Windows ;
  - au projet d'automatisation (P5) : configuration de l'invité par Ansible, inventaire partagé, tests Pester et analyse statique en intégration continue ;
  - à la supervision (P3) : exécution planifiée sans `-Force` et remontée des écarts et des dates d'expiration.
