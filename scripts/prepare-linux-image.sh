#!/usr/bin/env bash
#
# Prépare une copie de la source Ubuntu pour en faire une image de référence :
# retire l'identité de la machine, puis contrôle le résultat.
# À lancer dans la COPIE (KER-GEN<NN>), jamais dans la source (KER-IMG<NN>).
# Voir docs/runbooks/images-de-reference.md et ADR-007.
#
# Utilisation :
#   sudo bash prepare-linux-image.sh --check    contrôle seul, ne modifie rien
#   sudo bash prepare-linux-image.sh --apply    nettoie, puis contrôle
#
# Code de sortie : 0 = prête, 1 = au moins un écart, 2 = erreur d'utilisation.

set -euo pipefail
shopt -s nullglob

ecarts=0

resultat() {  # resultat <0|1> <contrôle>
  if [[ "$1" -eq 0 ]]; then
    printf 'OK  %s\n' "$2"
  else
    printf 'KO  %s\n' "$2"
    ecarts=$((ecarts + 1))
  fi
}

controler() {
  local id="" cles reseau bloque paquet

  [[ -f /etc/machine-id ]] && id="$(tr -d '[:space:]' < /etc/machine-id)"
  if [[ -z "$id" || "$id" == "uninitialized" ]]; then
    resultat 0 "machine-id vide"
  else
    resultat 1 "machine-id encore présent : $id"
  fi

  # Un fichier ordinaire ici serait repris par systemd au premier démarrage du clone
  if [[ -f /var/lib/dbus/machine-id && ! -L /var/lib/dbus/machine-id ]]; then
    resultat 1 "copie D-Bus du machine-id : /var/lib/dbus/machine-id"
  else
    resultat 0 "aucune copie D-Bus du machine-id"
  fi

  cles=(/etc/ssh/ssh_host_*)
  if [[ ${#cles[@]} -eq 0 ]]; then
    resultat 0 "aucune clé d'hôte SSH"
  else
    resultat 1 "${#cles[@]} fichier(s) de clé d'hôte SSH"
  fi

  reseau=(/etc/netplan/*.yaml)
  if [[ ${#reseau[@]} -eq 0 ]]; then
    resultat 0 "aucune configuration réseau propre à la source"
  else
    resultat 1 "configuration réseau restante : ${reseau[*]}"
  fi

  bloque="$(grep -rlE 'config:[[:space:]]*disabled' /etc/cloud/cloud.cfg.d/ 2>/dev/null || true)"
  if [[ -z "$bloque" && ! -e /etc/cloud/cloud-init.disabled ]]; then
    resultat 0 "cloud-init autorisé à configurer le réseau"
  else
    resultat 1 "cloud-init bloqué par : ${bloque:-/etc/cloud/cloud-init.disabled}"
  fi

  if [[ -e /var/lib/cloud/instance || -L /var/lib/cloud/instance ]]; then
    resultat 1 "état d'une instance cloud-init précédente"
  else
    resultat 0 "aucun état cloud-init précédent"
  fi

  paquet="$(dpkg-query -W -f='${Status}' linux-cloud-tools-virtual 2>/dev/null || true)"
  if [[ "$paquet" == "install ok installed" ]]; then
    resultat 0 "démons Hyper-V installés (linux-cloud-tools-virtual)"
  else
    resultat 1 "paquet linux-cloud-tools-virtual absent"
  fi
}

nettoyer() {
  local reponse dossier

  printf 'Cette opération retire définitivement l'\''identité de « %s ».\n' "$(hostname)"
  printf 'Elle se fait dans une copie (KER-GEN<NN>), jamais dans la source.\n'
  read -r -p "Taper OUI pour continuer : " reponse
  if [[ "$reponse" != "OUI" ]]; then
    printf 'Abandon, aucune modification.\n' >&2
    exit 2
  fi

  apt-get clean
  journalctl --rotate
  journalctl --vacuum-time=1s
  cloud-init clean --logs --machine-id   # retire aussi les fichiers laissés par l'installateur
  rm -f /var/lib/dbus/machine-id
  rm -f /etc/ssh/ssh_host_*
  rm -f /etc/netplan/*.yaml

  # Historique du compte qui a lancé sudo
  if [[ -n "${SUDO_USER:-}" ]]; then
    dossier="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
    if [[ -n "$dossier" ]]; then
      rm -f "$dossier/.bash_history"
    fi
  fi

  fstrim -av   # rend l'espace libéré au disque virtuel
}

if [[ $# -ne 1 || ( "$1" != "--check" && "$1" != "--apply" ) ]]; then
  printf 'Utilisation : sudo bash %s --check | --apply\n' "$(basename "$0")" >&2
  exit 2
fi
if [[ "$EUID" -ne 0 ]]; then
  printf 'Ce script demande les droits root (sudo).\n' >&2
  exit 2
fi

if [[ "$1" == "--apply" ]]; then
  nettoyer
  printf '\n'
fi

controler

if [[ "$ecarts" -gt 0 ]]; then
  printf '\n%d écart(s) : ne pas utiliser cette copie comme image.\n' "$ecarts"
  exit 1
fi
printf '\nPrête : éteindre la machine et ne plus la démarrer.\n'
