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

# git rifiuta di operare su un repository di proprieta' di un altro utente:
#
#     fatal: detected dubious ownership in repository at '/work'
#
# Succede ogni volta che i gate girano in un container come root su un
# checkout che appartiene a un altro UID — cioe' sempre, in CI. Su GitHub
# Actions il checkout e' del runner e il container e' root, e il sintomo era
# L2.7 che dichiarava "nessun file versionato" su un repo con 62 file
# versionati: il check accusava il repo di essere vuoto invece di dire che
# git si era rifiutato di leggerlo.
#
# L'eccezione viene aggiunta SOLO se git sta effettivamente rifiutando, e solo
# per questo repository. Non e' un allentamento: safe.directory protegge da
# hook e config di un repo altrui, e qui il repo e' quello che stiamo
# deliberatamente verificando.
if command -v git >/dev/null 2>&1 && [ -d "$REPO_ROOT/.git" ]; then
  if ! git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    git config --global --add safe.directory "$REPO_ROOT" 2>/dev/null || true
  fi
fi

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

# require_image -> fallisce se l'immagine non esiste O non e' eseguibile
#
# La seconda meta' non e' pignoleria. In CI il primo 'podman run' dopo la
# build puo' fallire per la configurazione dei cgroup del runner, e ogni check
# che si fida di in_image legge una stringa vuota. Il sintomo era L1.2 che
# annunciava "nessun kernel in /usr/lib/modules: l'immagine non e' avviabile"
# su un'immagine con il kernel al suo posto: il gate accusava l'artefatto di
# un difetto del proprio ambiente di esecuzione.
#
# Distinguere "il motore non parte" da "l'immagine e' sbagliata" e' la
# differenza fra una diagnosi e un depistaggio.
require_image() {
  if [ "$OCI" = none ]; then
    bad "nessun motore OCI disponibile (podman o docker)"
    return 1
  fi
  if ! "$OCI" image inspect "$IMAGE" >/dev/null 2>&1; then
    bad "immagine $IMAGE assente: eseguire prima BUILD"
    return 1
  fi

  local err rc
  err="$("$OCI" run --rm --network=host --entrypoint "" "$IMAGE" true 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    bad "$OCI non riesce a ESEGUIRE $IMAGE (exit $rc)"
    info "l'immagine esiste: il problema e' il motore, non l'artefatto"
    printf '%s\n' "$err" | grep -v '^time=.*level=warning' \
      | sed 's/^/        /' | head -8
    return 1
  fi
  return 0
}

# in_image comando... -> esegue dentro l'immagine sotto test
#
# --network=host non e' pigrizia: i container dei gate ispezionano un'immagine
# su una macchina fidata, non hanno bisogno di isolamento di rete, e crearlo
# significa passare da netavark. Sotto Docker Desktop su WSL2 netavark fallisce
# perche' il kernel non supporta le regole nftables che scrive:
#
#   netavark: nftables error: nft did not return successfully
#
# Con la rete dell'host il problema non si pone e apt dentro l'immagine (L1.5)
# continua a raggiungere i mirror Debian.
in_image() { "$OCI" run --rm --network=host --entrypoint "" "$IMAGE" "$@"; }

finish() {
  if [ "$_FAILURES" -eq 0 ]; then
    printf '%s==> %s PASS%s\n' "$_C_OK" "$_CHECK_ID" "$_C_Z"
    exit 0
  fi
  printf '%s==> %s FAIL (%d)%s\n' "$_C_NO" "$_CHECK_ID" "$_FAILURES" "$_C_Z"
  exit 1
}
