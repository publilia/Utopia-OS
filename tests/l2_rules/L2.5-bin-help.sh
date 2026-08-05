#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L2.5  ogni script in bin/ risponde a --help con exit 0

. "$(dirname "$0")/../lib/common.sh"

shopt -s nullglob
scripts=("$REPO_ROOT"/bin/*)
shopt -u nullglob

# I tre comandi del progetto sono obbligatori.
for want in agentctl aitools doctor; do
  require_file "$REPO_ROOT/bin/$want"
done

if require_glob "bin/ non contiene script" "${scripts[@]}"; then
  for s in "${scripts[@]}"; do
    [ -f "$s" ] || continue
    name="${s#"$REPO_ROOT"/}"
    if [ ! -x "$s" ]; then
      bad "$name non e' eseguibile"
      continue
    fi
    out="$("$s" --help 2>&1)"; rc=$?
    if [ "$rc" -ne 0 ]; then
      bad "$name --help exit $rc (atteso 0)"
    elif [ -z "$out" ]; then
      bad "$name --help exit 0 ma output vuoto"
    else
      ok "$name --help"
    fi
  done
fi

finish
