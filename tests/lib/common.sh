# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Helper condivisi dai gate L1 e L2.
#
# Principio di progetto: un check che non trova il proprio soggetto FALLISCE.
# Non salta, non passa a vuoto. Un gate che passa su repo vuoto non misura
# niente, e un metro che non misura e' peggio di nessun metro.

# shellcheck shell=bash

set -uo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
export REPO_ROOT

IMAGE="${IMAGE:-localhost/utopia:test}"
export IMAGE

# Motore OCI: podman dentro l'ambiente di build, docker come ripiego.
OCI="${OCI:-}"
if [ -z "$OCI" ]; then
  if command -v podman >/dev/null 2>&1; then
    OCI=podman
  elif command -v docker >/dev/null 2>&1; then
    OCI=docker
  else
    OCI=none
  fi
fi
export OCI

_CHECK_ID="${_CHECK_ID:-$(basename "${0%.sh}")}"
_FAILURES=0

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  _C_OK=$'\033[32m'; _C_NO=$'\033[31m'; _C_DIM=$'\033[2m'; _C_Z=$'\033[0m'
else
  _C_OK=''; _C_NO=''; _C_DIM=''; _C_Z=''
fi

info() { printf '%s    %s%s\n' "$_C_DIM" "$*" "$_C_Z"; }

ok() { printf '%s  ok%s  %s\n' "$_C_OK" "$_C_Z" "$*"; }

bad() {
  printf '%sFAIL%s  %s\n' "$_C_NO" "$_C_Z" "$*"
  _FAILURES=$((_FAILURES + 1))
}

# assert_exit_zero "descrizione" comando...
assert_exit_zero() {
  local desc="$1"; shift
  local out rc
  out="$("$@" 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ]; then
    ok "$desc"
  else
    bad "$desc (exit $rc)"
    printf '%s\n' "$out" | sed 's/^/        /' | head -20
  fi
}

# require_file percorso  -> fallisce se assente
require_file() {
  if [ -f "$1" ]; then
    return 0
  fi
  bad "file richiesto assente: ${1#"$REPO_ROOT"/}"
  return 1
}

# require_glob "descrizione" pattern...  -> fallisce se nessun match
# Serve a impedire i pass a vuoto: "nessuno script da controllare" non e'
# un successo, e' un repo incompleto.
require_glob() {
  local desc="$1"; shift
  local n=0 f
  for f in "$@"; do
    [ -e "$f" ] && n=$((n + 1))
  done
  if [ "$n" -eq 0 ]; then
    bad "$desc: nessun soggetto trovato, il check non ha nulla da misurare"
    return 1
  fi
  return 0
}

# require_image -> fallisce se l'immagine sotto test non esiste
require_image() {
  if [ "$OCI" = none ]; then
    bad "nessun motore OCI disponibile (podman o docker)"
    return 1
  fi
  if ! "$OCI" image inspect "$IMAGE" >/dev/null 2>&1; then
    bad "immagine $IMAGE assente: eseguire prima BUILD"
    return 1
  fi
  return 0
}

# in_image comando... -> esegue dentro l'immagine sotto test
in_image() { "$OCI" run --rm --entrypoint "" "$IMAGE" "$@"; }

finish() {
  if [ "$_FAILURES" -eq 0 ]; then
    printf '%s==> %s PASS%s\n' "$_C_OK" "$_CHECK_ID" "$_C_Z"
    exit 0
  fi
  printf '%s==> %s FAIL (%d)%s\n' "$_C_NO" "$_CHECK_ID" "$_FAILURES" "$_C_Z"
  exit 1
}
