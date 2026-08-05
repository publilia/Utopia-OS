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
    rel="${u#"$REPO_ROOT"/}"

    # Le unita' con ExecStart si verificano DENTRO l'immagine, non sull'host.
    #
    # systemd-analyze verify controlla che il binario di ExecStart esista, e sul
    # sistema di build non esiste: utopia-selftest.service faceva fallire il
    # gate con "Command /usr/bin/utopia-selftest is not executable", che era
    # vero sull'host e falso sull'immagine — cioe' il gate misurava la macchina
    # sbagliata. Le slice non hanno ExecStart e si verificano bene sull'host.
    if grep -q '^ExecStart=' "$u" 2>/dev/null; then
      if require_image; then
        name="$(basename "$u")"
        assert_exit_zero "systemd-analyze verify $rel (nell'immagine)" \
          in_image env SYSTEMD_LOG_LEVEL=warning \
            systemd-analyze verify "/usr/lib/systemd/system/$name"
      fi
    else
      assert_exit_zero "systemd-analyze verify $rel" \
        env SYSTEMD_LOG_LEVEL=warning systemd-analyze verify "$u"
    fi
  done
fi

finish
