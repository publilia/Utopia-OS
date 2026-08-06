#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L1.3  shellcheck -S error su tutti gli script in bin/ exit 0

. "$(dirname "$0")/../lib/common.sh"

if ! command -v shellcheck >/dev/null 2>&1; then
  bad "shellcheck assente: eseguire dentro docker/Dockerfile.build"
  finish
fi

shopt -s nullglob
scripts=("$REPO_ROOT"/bin/*)
shopt -u nullglob

if require_glob "bin/ non contiene script" "${scripts[@]}"; then
  for s in "${scripts[@]}"; do
    [ -f "$s" ] || continue
    assert_exit_zero "shellcheck ${s#"$REPO_ROOT"/}" \
      shellcheck -S error --external-sources "$s"
  done
fi

finish
