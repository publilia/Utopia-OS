#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L2.2  nessun pacchetto dalla denylist installato
#
# Applica R3 (nessun driver proprietario, nessun codec brevettato, nessun font
# Microsoft) e R5 (nessun archivio kali o parrot).

. "$(dirname "$0")/../lib/common.sh"

DENY=('nvidia-driver*' 'libdvdcss*' 'ttf-mscorefonts*' '*kali*' '*parrot*')

if ! require_image; then
  finish
fi

installed="$(in_image dpkg-query -W -f '${Package}\n' 2>/dev/null)"
if [ -z "$installed" ]; then
  bad "dpkg-query non ha restituito alcun pacchetto: immagine sospetta"
  finish
fi
info "$(printf '%s\n' "$installed" | wc -l) pacchetti installati esaminati"

for pattern in "${DENY[@]}"; do
  # shellcheck disable=SC2254  # il glob e' voluto: la denylist e' per pattern
  hits="$(printf '%s\n' "$installed" | while read -r p; do
            case "$p" in ($pattern) printf '%s\n' "$p";; esac
          done)"
  if [ -n "$hits" ]; then
    bad "denylist '$pattern' violata:"
    printf '%s\n' "$hits" | sed 's/^/        /'
  else
    ok "denylist '$pattern' rispettata"
  fi
done

# R5 vale anche per le sorgenti apt, non solo per i pacchetti installati.
srcs="$(in_image bash -c 'cat /etc/apt/sources.list /etc/apt/sources.list.d/* 2>/dev/null' || true)"
if printf '%s' "$srcs" | grep -qiE 'kali|parrot'; then
  bad "R5: sorgenti apt contengono un archivio kali o parrot"
  printf '%s' "$srcs" | grep -inE 'kali|parrot' | sed 's/^/        /'
else
  ok "R5: nessun archivio kali o parrot in apt"
fi

finish
