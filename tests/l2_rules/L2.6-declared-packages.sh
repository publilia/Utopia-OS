#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L2.6  nessun pacchetto installato assente da profiles/*.yaml
#       (confronto dpkg-query contro manifest dichiarato)
#
# FORMALIZZAZIONE, da rivedere al gate L5.
#
# Il confronto e' fra i pacchetti INSTALLATI ESPLICITAMENTE (apt-mark
# showmanual) e l'unione dei .packages[] dei profili, meno la linea di base
# dell'immagine Debian nuda (tests/golden/base-manifest.txt).
#
# Perche' non tutti i pacchetti installati: apt tira dentro le dipendenze
# transitive da solo, e sono migliaia. Pretendere che ognuna sia elencata a
# mano in un profilo produrrebbe un manifest impossibile da mantenere e
# quindi, in pratica, un gate spento. Il confronto sugli espliciti misura
# la cosa che conta davvero: nessuno ha aggiunto un pacchetto al
# Containerfile senza dichiararlo in un profilo.
#
# Cio' che questa scelta NON copre: un pacchetto indesiderato che entra come
# dipendenza di uno dichiarato. Quel buco e' chiuso da L2.2, che guarda
# l'elenco completo degli installati contro la denylist.
#
# La formalizzazione e' una decisione presa in autonomia. Non e' un
# abbassamento di soglia: la soglia resta "zero pacchetti non dichiarati".

. "$(dirname "$0")/../lib/common.sh"

BASELINE="$REPO_ROOT/tests/golden/base-manifest.txt"

if ! require_image; then
  finish
fi
if ! require_file "$BASELINE"; then
  finish
fi

shopt -s nullglob
profiles=("$REPO_ROOT"/profiles/*.yaml)
shopt -u nullglob
if ! require_glob "profiles/ non contiene profili" "${profiles[@]}"; then
  finish
fi

# Il confronto va fatto contro il profilo da cui l'immagine e' stata
# COSTRUITA, non contro l'unione di tutti i profili.
#
# L'unione sarebbe sbagliata in modo asimmetrico e insidioso: sec.yaml
# dichiara nmap e tcpdump, che in un'immagine costruita da dev.yaml non ci
# sono e non devono esserci. Confrontare con l'unione trasforma quella
# correttezza in tre fallimenti, e un gate che accusa l'immagine di non
# contenere cio' che il suo profilo non chiede sta misurando male.
#
# Il profilo si determina da 'default: true'. UTOPIA_PROFILE lo sovrascrive
# per verificare un'immagine costruita da un profilo diverso.
PROFILE="${UTOPIA_PROFILE:-}"
if [ -z "$PROFILE" ]; then
  for p in "${profiles[@]}"; do
    if [ "$(yq -r '.default // false' "$p" 2>/dev/null)" = true ]; then
      PROFILE="$p"; break
    fi
  done
fi
if [ -z "$PROFILE" ] || [ ! -f "$PROFILE" ]; then
  bad "nessun profilo con 'default: true' e UTOPIA_PROFILE non impostata"
  finish
fi
info "profilo di riferimento: ${PROFILE#"$REPO_ROOT"/}"

declared="$(mktemp)"; installed="$(mktemp)"; baseline="$(mktemp)"
trap 'rm -f "$declared" "$installed" "$baseline"' EXIT

yq -r '.packages[]? // empty' "$PROFILE" 2>/dev/null \
  | sed 's/[[:space:]]//g' | grep -v '^$' | sort -u > "$declared"

if [ ! -s "$declared" ]; then
  bad "${PROFILE#"$REPO_ROOT"/} non dichiara alcun pacchetto: nulla da confrontare"
  finish
fi

grep -vE '^\s*(#|$)' "$BASELINE" | sed 's/[[:space:]]//g' | sort -u > "$baseline"
in_image apt-mark showmanual 2>/dev/null | sed 's/[[:space:]]//g' | sort -u > "$installed"

if [ ! -s "$installed" ]; then
  bad "apt-mark showmanual vuoto nell'immagine: stato apt sospetto"
  finish
fi

total_all="$(in_image dpkg-query -W -f '${Package}\n' 2>/dev/null | wc -l)"
info "$(wc -l < "$installed") espliciti su $total_all installati; $(wc -l < "$declared") dichiarati nel profilo"

# installati espliciti - linea di base - dichiarati = deve essere vuoto
undeclared="$(comm -23 "$installed" "$baseline" | comm -23 - "$declared")"

if [ -n "$undeclared" ]; then
  n="$(printf '%s\n' "$undeclared" | grep -c .)"
  bad "$n pacchetti installati esplicitamente e non dichiarati nel profilo:"
  printf '%s\n' "$undeclared" | sed 's/^/        /' | head -30
else
  ok "ogni pacchetto esplicito e' dichiarato nel profilo o nella linea di base"
fi

# Il senso inverso non e' un errore ma va detto: un profilo che dichiara
# pacchetti mai installati e' documentazione che mente.
missing="$(comm -13 "$installed" "$declared")"
if [ -n "$missing" ]; then
  n="$(printf '%s\n' "$missing" | grep -c .)"
  bad "$n pacchetti dichiarati nel profilo ma non installati nell'immagine:"
  printf '%s\n' "$missing" | sed 's/^/        /' | head -30
else
  ok "ogni pacchetto dichiarato risulta installato"
fi

finish
