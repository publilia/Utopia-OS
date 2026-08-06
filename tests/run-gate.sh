#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Esecutore dei gate. Uso:
#
#   tests/run-gate.sh L1          esegue tutti i check del gate L1
#   tests/run-gate.sh L2          esegue tutti i check del gate L2
#   tests/run-gate.sh L1 L2       esegue L1 e poi L2
#   tests/run-gate.sh L1.3        esegue un singolo check
#
# Esce 0 solo se ogni check del gate richiesto esce 0. Aggiorna
# LOOP-STATE.json con l'esito, cosi' il loop e' riprendibile.
#
# Da eseguire dentro l'ambiente di build:
#   docker run --rm --privileged -v "$PWD":/work -w /work utopia-build \
#     tests/run-gate.sh L1 L2

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_OK=$'\033[1;32m'; C_NO=$'\033[1;31m'; C_H=$'\033[1m'; C_Z=$'\033[0m'
else
  C_OK=''; C_NO=''; C_H=''; C_Z=''
fi

GATE_DIRS=(l1_deterministic l2_rules l3_groundtruth l4_judge)

collect() {
  local want="$1" d
  for d in "${GATE_DIRS[@]}"; do
    [ -d "tests/$d" ] || continue
    find "tests/$d" -maxdepth 1 -name "${want}*.sh" -type f | sort -V
  done
}

if [ "$#" -eq 0 ]; then
  printf 'uso: %s L1 [L2 ...]\n' "$0" >&2
  exit 2
fi

total=0; failed=0; first_failure=''
declare -a RESULTS=()

for want in "$@"; do
  mapfile -t checks < <(collect "$want")

  if [ "${#checks[@]}" -eq 0 ]; then
    printf '%sNESSUN CHECK per %s%s\n' "$C_NO" "$want" "$C_Z" >&2
    exit 2
  fi

  printf '\n%s=== GATE %s — %d check ===%s\n' "$C_H" "$want" "${#checks[@]}" "$C_Z"

  for c in "${checks[@]}"; do
    id="$(basename "${c%.sh}")"
    total=$((total + 1))
    printf '\n%s--- %s ---%s\n' "$C_H" "$id" "$C_Z"
    if bash "$c"; then
      RESULTS+=("PASS $id")
    else
      RESULTS+=("FAIL $id")
      failed=$((failed + 1))
      [ -z "$first_failure" ] && first_failure="$id"
    fi
  done
done

printf '\n%s=== RIEPILOGO ===%s\n' "$C_H" "$C_Z"
for r in "${RESULTS[@]}"; do
  case "$r" in
    PASS*) printf '%s%s%s\n' "$C_OK" "$r" "$C_Z" ;;
    *)     printf '%s%s%s\n' "$C_NO" "$r" "$C_Z" ;;
  esac
done
printf '%d check, %d falliti\n' "$total" "$failed"

# LOOP-STATE.json: aggiorna solo i campi di esito, preserva il resto.
STATE="$REPO_ROOT/LOOP-STATE.json"
if [ -f "$STATE" ] && command -v jq >/dev/null 2>&1; then
  gates_run="$*"
  if [ "$failed" -eq 0 ]; then
    jq --arg g "$gates_run" \
       '.ultimo_gate_superato = $g | .gate_fallito = null | .errore = null
        | .tentativi_su_errore_corrente = 0' \
       "$STATE" > "$STATE.tmp"
  else
    jq --arg f "$first_failure" --argjson n "$failed" \
       '.gate_fallito = $f
        | .errore = ("\($n) check falliti, primo: \($f)")
        | .tentativi_su_errore_corrente =
            (if .gate_fallito == $f then .tentativi_su_errore_corrente + 1 else 1 end)' \
       "$STATE" > "$STATE.tmp"
  fi
  mv "$STATE.tmp" "$STATE"
  printf 'LOOP-STATE.json aggiornato\n'
fi

[ "$failed" -eq 0 ] || exit 1
printf '%sGATE %s SUPERATO%s\n' "$C_OK" "$*" "$C_Z"
