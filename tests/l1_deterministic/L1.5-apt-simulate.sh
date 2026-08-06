#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L1.5  apt-get install --simulate risolve senza unmet dependencies
#
# Simula l'installazione, dentro l'immagine, di tutti i pacchetti dichiarati
# nei profili. Cattura le dipendenze rotte prima che diventino un boot rotto.

. "$(dirname "$0")/../lib/common.sh"

if ! require_image; then
  finish
fi

shopt -s nullglob
profiles=("$REPO_ROOT"/profiles/*.yaml)
shopt -u nullglob

if ! require_glob "profiles/ non contiene profili" "${profiles[@]}"; then
  finish
fi

for p in "${profiles[@]}"; do
  name="${p#"$REPO_ROOT"/}"
  mapfile -t pkgs < <(yq -r '.packages[]? // empty' "$p" 2>/dev/null)

  if [ "${#pkgs[@]}" -eq 0 ]; then
    bad "$name non dichiara alcun pacchetto in .packages[]"
    continue
  fi

  out="$(in_image bash -c \
    'apt-get update -qq >/dev/null 2>&1; apt-get install --simulate --no-install-recommends "$@" 2>&1' \
    _ "${pkgs[@]}")" && rc=0 || rc=$?

  if [ "$rc" -ne 0 ] || printf '%s' "$out" | grep -qiE 'unmet dependencies|unable to locate|broken packages'; then
    bad "$name: apt non risolve (exit $rc)"
    printf '%s\n' "$out" | grep -iE 'unmet|unable to locate|broken|E:' | sed 's/^/        /' | head -12
  else
    ok "$name: ${#pkgs[@]} pacchetti risolti senza unmet dependencies"
  fi
done

finish
