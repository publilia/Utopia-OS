#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L1.2  bootc container lint exit 0
#
# Il lint gira DENTRO l'immagine, non sull'host: e' l'immagine che deve
# contenere bootc e superare le sue regole di struttura (kernel in
# /usr/lib/modules, /var vuoto, nessun utente locale, ecc.).

. "$(dirname "$0")/../lib/common.sh"

if require_image; then
  if ! in_image bootc --version >/dev/null 2>&1; then
    bad "bootc non presente nell'immagine: senza bootc l'immagine non e' bootc"
  else
    assert_exit_zero "bootc container lint" in_image bootc container lint
  fi
fi

finish
