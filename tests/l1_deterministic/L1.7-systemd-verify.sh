#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L1.7  systemd-analyze verify su ogni unit e slice exit 0

. "$(dirname "$0")/../lib/common.sh"

if ! command -v systemd-analyze >/dev/null 2>&1; then
  bad "systemd-analyze assente: eseguire dentro docker/Dockerfile.build"
  finish
fi

shopt -s nullglob
units=(
  "$REPO_ROOT"/system/slices/*.slice
  "$REPO_ROOT"/system/units/*.service
  "$REPO_ROOT"/system/units/*.timer
  "$REPO_ROOT"/system/units/*.target
)
shopt -u nullglob

# Le due slice del progetto sono obbligatorie: sono il cuore di R-slice e
# l'oggetto della misura L3.5.
require_file "$REPO_ROOT/system/slices/agents.slice"
require_file "$REPO_ROOT/system/slices/interactive.slice"

if require_glob "system/ non contiene unit ne' slice" "${units[@]}"; then
  for u in "${units[@]}"; do
    # systemd-analyze verify risolve le dipendenze per nome: si esegue nella
    # directory della unit perche' i riferimenti fra unit locali si trovino.
    assert_exit_zero "systemd-analyze verify ${u#"$REPO_ROOT"/}" \
      env SYSTEMD_LOG_LEVEL=warning systemd-analyze verify "$u"
  done
fi

finish
