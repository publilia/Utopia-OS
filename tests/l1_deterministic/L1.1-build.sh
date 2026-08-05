#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L1.1  build exit code == 0
#
# Costruisce l'immagine bootc dal Containerfile. E' il primo check del gate
# piu' forte: se l'immagine non si costruisce, ogni misura successiva e' aria.

. "$(dirname "$0")/../lib/common.sh"

if require_file "$REPO_ROOT/Containerfile"; then
  if [ "$OCI" = none ]; then
    bad "nessun motore OCI disponibile (podman o docker)"
  else
    info "$OCI build -t $IMAGE -f Containerfile ."
    assert_exit_zero "build del Containerfile" \
      "$OCI" build -t "$IMAGE" -f "$REPO_ROOT/Containerfile" "$REPO_ROOT"
  fi
fi

finish
