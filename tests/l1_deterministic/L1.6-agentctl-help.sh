#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L1.6  agentctl --help produce output identico a tests/golden/agentctl-help.txt
#
# ATTENZIONE (regola anti-gaming): se questo check fallisce, la correzione
# consentita e' allineare agentctl al golden file quando il golden descrive
# l'interfaccia voluta. Riscrivere il golden per inseguire un output
# sbagliato e' esattamente la manipolazione del metro che il prompt vieta.

. "$(dirname "$0")/../lib/common.sh"

GOLDEN="$REPO_ROOT/tests/golden/agentctl-help.txt"
AGENTCTL="$REPO_ROOT/bin/agentctl"

if require_file "$GOLDEN" && require_file "$AGENTCTL"; then
  if [ ! -x "$AGENTCTL" ]; then
    bad "bin/agentctl non e' eseguibile"
  else
    actual="$("$AGENTCTL" --help 2>&1)"; rc=$?
    if [ "$rc" -ne 0 ]; then
      bad "agentctl --help exit $rc (atteso 0)"
    fi
    if diff -u "$GOLDEN" <(printf '%s\n' "$actual") > /tmp/l1.6.diff 2>&1; then
      ok "agentctl --help combacia con il golden"
    else
      bad "agentctl --help differisce dal golden"
      sed 's/^/        /' /tmp/l1.6.diff | head -30
    fi
  fi
fi

finish
