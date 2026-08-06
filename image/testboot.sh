#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# testboot.sh — avvia il disco in QEMU e raccoglie il log dell'autodiagnosi.
#
# E' la base dell'harness del gate L3: costruisce l'immagine, costruisce il
# disco con utopia.selftest=1, avvia, e scrive su file cio' che il sistema
# riporta di se stesso dalla console seriale.
#
# SULLE MISURE, per non fraintendere l'output.
#
# Senza /dev/kvm l'avvio e' emulato, e un avvio emulato non e' lento in modo
# proporzionale: l'overhead colpisce I/O e istruzioni privilegiate molto piu'
# del calcolo. Quindi questo script DIMOSTRA che il sistema funziona e NON
# misura quanto e' veloce. Il disco viene marcato con utopia.emulated=1 e le
# soglie di L3.1, L3.2, L3.5 e L3.6 non vengono confrontate. Vedi ESCALATION.md
# E2.
#
# Con /dev/kvm presente lo script lo usa e lo dichiara nel log, e da quel
# momento i tempi diventano confrontabili.
#
# USO
#     image/testboot.sh [--skip-build] [--timeout SEC] [--log FILE]

set -euo pipefail

IMAGE="${IMAGE:-localhost/utopia:test}"
DISK="${DISK:-output/utopia-test.qcow2}"
LOG="${LOG:-output/boot.log}"
TIMEOUT="${TIMEOUT:-2400}"
MEM="${MEM:-3072}"
CPUS="${CPUS:-4}"
SKIP_BUILD=0

usage() { sed -n '/^# USO/,/^$/p' "$0" | sed 's/^# \?//'; }
log()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
die()  { printf 'testboot: %s\n' "$1" >&2; exit "${2:-1}"; }

while [ "$#" -gt 0 ]; do
  case "$1" in
    --skip-build) SKIP_BUILD=1; shift ;;
    --timeout) TIMEOUT="$2"; shift 2 ;;
    --log) LOG="$2"; shift 2 ;;
    --disk) DISK="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "opzione sconosciuta: $1" 2 ;;
  esac
done

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

command -v qemu-system-x86_64 >/dev/null 2>&1 \
  || die "qemu-system-x86_64 assente: eseguire dentro docker/Dockerfile.build" 127

OCI="${OCI:-}"
if [ -z "$OCI" ]; then
  command -v podman >/dev/null 2>&1 && OCI=podman || OCI=docker
fi

if [ "$SKIP_BUILD" = 0 ]; then
  log "Costruzione dell'immagine"
  "$OCI" build --network=host -t "$IMAGE" -f Containerfile . >/dev/null 2>&1 \
    || die "build del Containerfile fallita: eseguire tests/run-gate.sh L1 per l'errore"

  log "Costruzione del disco con autodiagnosi attiva"
  IMAGE="$IMAGE" OUTPUT="$DISK" VERBOSE_BOOT=1 image/mkdisk.sh \
    --image "$IMAGE" --output "$DISK" --verbose-boot >/dev/null \
    || die "mkdisk.sh fallito"
fi

[ -f "$DISK" ] || die "disco assente: $DISK"

# Il firmware UEFI ha bisogno di NVRAM scrivibile: OVMF_VARS va copiato, non
# usato in sola lettura dall'installazione di sistema.
VARS="$(mktemp --suffix=.fd)"
CODE=''
for c in /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd; do
  [ -f "$c" ] && { CODE="$c"; break; }
done
[ -n "$CODE" ] || die "firmware OVMF non trovato: installare il pacchetto ovmf"
for v in /usr/share/OVMF/OVMF_VARS_4M.fd /usr/share/OVMF/OVMF_VARS.fd; do
  [ -f "$v" ] && { cp "$v" "$VARS"; break; }
done
trap 'rm -f "$VARS"' EXIT

KVM_ARGS=()
if [ -e /dev/kvm ] && [ -r /dev/kvm ]; then
  KVM_ARGS=(-enable-kvm -cpu host)
  log "KVM disponibile: i tempi riportati sono confrontabili con le soglie"
else
  log "KVM ASSENTE: avvio emulato. Dimostra il funzionamento, NON misura i tempi."
fi

mkdir -p "$(dirname "$LOG")"
: > "$LOG"

log "Avvio in QEMU (timeout ${TIMEOUT}s), log in $LOG"
timeout "$TIMEOUT" qemu-system-x86_64 \
  -machine q35 -m "$MEM" -smp "$CPUS" \
  ${KVM_ARGS[@]+"${KVM_ARGS[@]}"} \
  -drive "if=pflash,format=raw,unit=0,readonly=on,file=$CODE" \
  -drive "if=pflash,format=raw,unit=1,file=$VARS" \
  -drive "file=$DISK,format=qcow2,if=virtio" \
  -vga none -device virtio-gpu-pci \
  -nographic -serial mon:stdio -display none \
  > "$LOG" 2>&1 || true

log "Avvio terminato, $(wc -c < "$LOG") byte di log"

# --- estrazione dell'autodiagnosi ---------------------------------------------
# Le righe SELFTEST: arrivano sia dal journal sia dalla console e possono
# comparire due volte per la stessa riga logica: la deduplicazione tiene il
# primo passaggio.
if grep -aq 'SELFTEST:' "$LOG"; then
  printf '\n'
  log "AUTODIAGNOSI DAL SISTEMA AVVIATO"
  grep -a 'SELFTEST:' "$LOG" | tr -d '\r' | sed 's/.*SELFTEST: //' \
    | awk '!seen[$0]++' | sed 's/^/    /'
else
  printf '\n'
  log "NESSUNA AUTODIAGNOSI nel log. Ultime righe:"
  tail -25 "$LOG" | tr -d '\r' | sed 's/^/    /'
  exit 1
fi

# Un servizio fallito o un target mancato vanno segnalati con un codice di
# uscita, non solo stampati: questo script deve poter essere usato da un gate.
rc=0
grep -aq 'target graphical.target: ATTIVO' "$LOG" || {
  printf '\n  graphical.target NON raggiunto\n'; rc=1; }
grep -aq 'nessuna unita fallita' "$LOG" || {
  printf '\n  ci sono unita fallite, vedi il log\n'; rc=1; }
grep -aq 'fine autodiagnosi' "$LOG" || {
  printf '\n  autodiagnosi interrotta prima della fine\n'; rc=1; }

# La sessione grafica e' il motivo per cui questa distribuzione esiste: se non
# parte, un avvio "riuscito" non significa niente. E' una constatazione di
# fatto, non una misura di tempo, quindi vale anche in emulazione e non ricade
# sotto E2.
#
# Prima non c'era, ed e' il motivo per cui piu' avvii sono passati per buoni
# mentre sway non partiva: l'harness guardava graphical.target, che systemd
# considera raggiunto anche quando l'unico utente non ha aperto nessun
# compositore.
grep -aq 'sway: IN ESECUZIONE' "$LOG" || {
  printf '\n  sway NON in esecuzione: il sistema si ferma a una shell di testo\n'
  printf '  cosa ha deciso .bash_profile:\n'
  grep -a 'SELFTEST:' "$LOG" | tr -d '\r' | sed 's/.*SELFTEST: //' \
    | grep -aE 'decisione|tty=|XDG_VTNR|sessione.log' | sed 's/^/    /' \
    || printf '    (nessuna riga di decisione nel log)\n'
  rc=1; }

exit "$rc"
