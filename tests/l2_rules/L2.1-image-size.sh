#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L2.1  dimensione immagine <= 4500 MB
#
# Soglia fissata dal prompt. Non modificarla per far passare il gate.

. "$(dirname "$0")/../lib/common.sh"

LIMIT_MB=4500

if require_image; then
  bytes="$("$OCI" image inspect "$IMAGE" --format '{{.Size}}' 2>/dev/null)"
  if ! [ "$bytes" -gt 0 ] 2>/dev/null; then
    bad "impossibile leggere la dimensione di $IMAGE"
  else
    mb=$(( bytes / 1024 / 1024 ))
    if [ "$mb" -le "$LIMIT_MB" ]; then
      ok "dimensione immagine ${mb} MB <= ${LIMIT_MB} MB"
    else
      bad "dimensione immagine ${mb} MB > ${LIMIT_MB} MB"
    fi
  fi
fi

finish
