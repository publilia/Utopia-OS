#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L2.4  ogni file sorgente ha header SPDX, reuse lint exit 0

. "$(dirname "$0")/../lib/common.sh"

if ! command -v reuse >/dev/null 2>&1; then
  bad "reuse assente: eseguire dentro docker/Dockerfile.build"
  finish
fi

require_file "$REPO_ROOT/LICENSES/GPL-3.0-or-later.txt"
require_file "$REPO_ROOT/LICENSES/CC-BY-SA-4.0.txt"

assert_exit_zero "reuse lint" reuse --root "$REPO_ROOT" lint

finish
