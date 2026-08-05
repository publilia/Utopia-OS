#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L2.7  grep ricorsivo: zero occorrenze di ANTHROPIC_API_KEY, OPENAI_API_KEY,
#       XAI_API_KEY nei file versionati
#
# Applica R6. Il check guarda i file VERSIONATI (git ls-files), non l'albero
# di lavoro: un segreto non tracciato e' un problema di igiene locale, uno
# tracciato e' un problema pubblico e permanente nella storia git.
#
# Nota: questo file e i gate che lo accompagnano citano i nomi delle variabili
# per poterli cercare. L'esclusione e' limitata a tests/l2_rules/ e alla
# documentazione del registro, e non copre bin/, ux/ ne' system/.

. "$(dirname "$0")/../lib/common.sh"

NAMES=(ANTHROPIC_API_KEY OPENAI_API_KEY XAI_API_KEY)

if [ ! -d "$REPO_ROOT/.git" ]; then
  bad "$REPO_ROOT non e' un repo git: nessun elenco di file versionati"
  finish
fi

mapfile -t tracked < <(git -C "$REPO_ROOT" ls-files)
if [ "${#tracked[@]}" -eq 0 ]; then
  bad "nessun file versionato: il check non ha nulla da esaminare"
  finish
fi
info "${#tracked[@]} file versionati esaminati"

for n in "${NAMES[@]}"; do
  hits="$(git -C "$REPO_ROOT" grep -n -I -- "$n" -- \
            ':!tests/l2_rules/' ':!REGISTRO-AI-TOOLS.md' 2>/dev/null || true)"
  if [ -n "$hits" ]; then
    bad "$n presente in file versionati:"
    printf '%s\n' "$hits" | sed 's/^/        /' | head -10
  else
    ok "$n assente dai file versionati"
  fi
done

# Un'assegnazione con valore e' peggio del solo nome: cercala esplicitamente
# in tutto il repo, senza esclusioni.
assign="$(git -C "$REPO_ROOT" grep -nE -I -- \
  '(ANTHROPIC|OPENAI|XAI)_API_KEY[[:space:]]*=[[:space:]]*[^"'"'"'[:space:]$]' 2>/dev/null || true)"
if [ -n "$assign" ]; then
  bad "assegnazione di chiave API con valore letterale:"
  printf '%s\n' "$assign" | sed 's/^/        /' | head -10
else
  ok "nessuna assegnazione di chiave API con valore letterale"
fi

finish
