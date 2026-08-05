#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L2.3  gitleaks detect exit 0   (applica R6)

. "$(dirname "$0")/../lib/common.sh"

if ! command -v gitleaks >/dev/null 2>&1; then
  bad "gitleaks assente: eseguire dentro docker/Dockerfile.build"
  finish
fi

if [ ! -d "$REPO_ROOT/.git" ]; then
  bad "$REPO_ROOT non e' un repo git: gitleaks detect non ha storia da scandire"
  finish
fi

# --redact: il report non deve mai contenere il valore del segreto trovato.
assert_exit_zero "gitleaks detect (storia git)" \
  gitleaks detect --source "$REPO_ROOT" --redact --no-banner

assert_exit_zero "gitleaks detect (albero di lavoro)" \
  gitleaks detect --source "$REPO_ROOT" --redact --no-banner --no-git

finish
