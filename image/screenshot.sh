#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# screenshot.sh — avvia il disco e cattura il framebuffer della VM.
#
# Serve al gate L4, che richiede cinque schermate del sistema reale. Cattura
# quello che c'e' davvero sullo schermo virtuale, non un mockup: se sway non
# parte, la schermata mostra la console con l'errore, ed e' esattamente
# l'informazione che serve.
#
# COME FUNZIONA SENZA UN DISPLAY SULL'HOST
#
# QEMU gira con -display none, quindi non apre nessuna finestra, ma il
# dispositivo VGA emulato ha comunque un framebuffer. Il comando 'screendump'
# del monitor HMP lo scrive su file. Non serve X, non serve Wayland, non serve
# un server grafico: serve solo che la VM abbia disegnato qualcosa.
#
# USO
#     image/screenshot.sh [--wait SEC] [--out FILE] [--skip-build]

set -euo pipefail

IMAGE="${IMAGE:-localhost/utopia:test}"
DISK="${DISK:-output/utopia-test.qcow2}"
OUT="${OUT:-output/desktop.png}"
LOG="${LOG:-output/screenshot-boot.log}"
WAIT="${WAIT:-900}"
SKIP_BUILD=0

usage() { sed -n '/^# USO/,/^$/p' "$0" | sed 's/^# \?//'; }
log() { printf '\033[1m==>\033[0m %s\n' "$*"; }
die() { printf 'screenshot: %s\n' "$1" >&2; exit "${2:-1}"; }

while [ "$#" -gt 0 ]; do
  case "$1" in
    --wait) WAIT="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --disk) DISK="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "opzione sconosciuta: $1" 2 ;;
  esac
done

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

OCI="${OCI:-}"
if [ -z "$OCI" ]; then
  command -v podman >/dev/null 2>&1 && OCI=podman || OCI=docker
fi

if [ "$SKIP_BUILD" = 0 ]; then
  log "Costruzione dell'immagine"
  "$OCI" build --network=host -t "$IMAGE" -f Containerfile . >/dev/null 2>&1 || die "build fallita"
  log "Costruzione del disco"
  image/mkdisk.sh --image "$IMAGE" --output "$DISK" --verbose-boot >/dev/null \
    || die "mkdisk fallito"
fi
[ -f "$DISK" ] || die "disco assente: $DISK"

CODE=''
for c in /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd; do
  [ -f "$c" ] && { CODE="$c"; break; }
done
[ -n "$CODE" ] || die "firmware OVMF non trovato"
VARS="$(mktemp --suffix=.fd)"
for v in /usr/share/OVMF/OVMF_VARS_4M.fd /usr/share/OVMF/OVMF_VARS.fd; do
  [ -f "$v" ] && { cp "$v" "$VARS"; break; }
done

MON="$(mktemp -u --suffix=.sock)"
QEMU_PID=''
cleanup() {
  [ -n "$QEMU_PID" ] && kill "$QEMU_PID" 2>/dev/null || true
  rm -f "$VARS" "$MON"
}
trap cleanup EXIT

mkdir -p "$(dirname "$OUT")" "$(dirname "$LOG")"
: > "$LOG"

KVM_ARGS=()
[ -e /dev/kvm ] && [ -r /dev/kvm ] && KVM_ARGS=(-enable-kvm -cpu host)

# UN SOLO DISPOSITIVO DI DISPLAY. Questa riga e' il motivo per cui per giorni
# ho creduto che sway non partisse.
#
# -machine q35 crea da solo una VGA predefinita. Aggiungendoci virtio-gpu-pci
# il guest si trovava DUE dispositivi DRM — misurato: card0 e card1 — e sway
# ne sceglieva uno mentre 'screendump' senza argomento catturava l'altro, cioe'
# quello dove il kernel aveva lasciato la console di testo.
#
# Il risultato era una schermata di tty1 su un sistema in cui sway e waybar
# erano regolarmente in esecuzione. La diagnosi "la sessione grafica non parte"
# era falsa e veniva dallo strumento di misura, non dal sistema.
#
# -vga none toglie la predefinita e ne lascia una sola: da quel momento la
# console del kernel e sway disegnano sullo stesso framebuffer, che e' anche
# quello che si cattura. E' la stessa disciplina dei gate: se il metro puo'
# guardare altrove, prima o poi ci guarda.
log "Avvio della VM (senza finestra, framebuffer catturabile dal monitor)"
qemu-system-x86_64 \
  -machine q35 -m 3072 -smp 4 \
  ${KVM_ARGS[@]+"${KVM_ARGS[@]}"} \
  -drive "if=pflash,format=raw,unit=0,readonly=on,file=$CODE" \
  -drive "if=pflash,format=raw,unit=1,file=$VARS" \
  -drive "file=$DISK,format=qcow2,if=virtio" \
  -vga none -device virtio-gpu-pci,id=gpu0 \
  -display none \
  -serial "file:$LOG" \
  -monitor "unix:$MON,server,nowait" \
  & QEMU_PID=$!

# Attende che il monitor accetti connessioni.
for _ in $(seq 1 60); do [ -S "$MON" ] && break; sleep 1; done
[ -S "$MON" ] || die "il monitor QEMU non si e' aperto"

# Dialogo con il monitor HMP: una riga di comando, una risposta.
hmp() {
  python3 - "$MON" "$1" <<'PY'
import socket, sys, time
sock, cmd = sys.argv[1], sys.argv[2]
s = socket.socket(socket.AF_UNIX); s.connect(sock); s.settimeout(20)
time.sleep(0.5)
try: s.recv(65536)
except Exception: pass
s.sendall((cmd + "\n").encode())
time.sleep(2)
out = b""
try:
    while True:
        d = s.recv(65536)
        if not d: break
        out += d
except Exception: pass
print(out.decode(errors="replace"))
s.close()
PY
}

log "Attesa della sessione grafica (max ${WAIT}s)"
deadline=$(( SECONDS + WAIT ))
seen_graphical=0
while [ "$SECONDS" -lt "$deadline" ]; do
  kill -0 "$QEMU_PID" 2>/dev/null || { log "QEMU e' uscito prima del previsto"; break; }
  # Si aspetta la BARRA, non solo il compositore: waybar viene lanciata da sway
  # con exec_always e quindi arriva dopo. Catturare appena compare sway dava una
  # schermata senza barra, cioe' senza il criterio C3 proprio nella prova che
  # dovrebbe mostrarlo.
  if grep -aq 'waybar: IN ESECUZIONE' "$LOG" 2>/dev/null; then
    log "sway e waybar risultano in esecuzione"
    seen_graphical=1
    sleep 20   # lascia finire il disegno di barra e terminale
    break
  fi
  if grep -aq 'waybar: NON in esecuzione' "$LOG" 2>/dev/null; then
    log "waybar assente secondo l'autodiagnosi: catturo comunque, la schermata lo mostra"
    seen_graphical=1
    sleep 10
    break
  fi
  # Anche il fallimento va atteso attivamente: senza questo ramo, un avvio in
  # cui sway non parte teneva occupato lo script per tutta la finestra di attesa
  # (quaranta minuti misurati, in emulazione) prima di catturare la console.
  if grep -aq 'sway: NON in esecuzione' "$LOG" 2>/dev/null; then
    log "l'autodiagnosi dichiara sway assente: catturo la console, che e' l'informazione utile"
    seen_graphical=1
    sleep 5
    break
  fi
  if [ "$seen_graphical" = 0 ] && grep -aq 'fine autodiagnosi' "$LOG" 2>/dev/null; then
    # L'autodiagnosi gira prima che l'autologin avvii sway: da qui in avanti
    # si concede tempo alla sessione grafica di comparire.
    seen_graphical=2
  fi
  sleep 15
done

# Il file di uscita va rimosso PRIMA di catturare.
#
# Senza questo, una screendump fallita lasciava in piedi l'immagine della corsa
# precedente e lo script annunciava "Schermata: 20358 byte" come se avesse
# catturato qualcosa. Mi ha mostrato il framebuffer di un altro avvio
# spacciandolo per quello appena fatto, e ho tratto conclusioni da quella
# schermata. Un artefatto vecchio che passa per nuovo e' il modo piu' efficace
# di dedurre il falso partendo da una prova.
rm -f "$OUT" "${OUT%.png}.ppm"

log "Cattura del framebuffer"
# -d gpu0 e' ridondante con -vga none, e sta qui apposta: se qualcuno in futuro
# rimette una seconda VGA, la cattura resta puntata sul dispositivo giusto
# invece di tornare in silenzio a fotografare la console di testo.
hmp "screendump $PWD/$OUT -d gpu0 -f png" > /dev/null 2>&1 || true
sleep 3

if [ ! -s "$OUT" ]; then
  # QEMU piu' vecchi non accettano -d, e ancora piu' vecchi non accettano -f.
  hmp "screendump $PWD/$OUT -f png" > /dev/null 2>&1 || true
  sleep 3
fi

if [ ! -s "$OUT" ]; then
  hmp "screendump $PWD/${OUT%.png}.ppm" > /dev/null 2>&1 || true
  sleep 3
  [ -s "${OUT%.png}.ppm" ] || die "screendump non ha prodotto nessun file"
  OUT="${OUT%.png}.ppm"
fi

log "Schermata: $OUT ($(stat -c %s "$OUT") byte)"
printf '\n'
log "Cosa dice il sistema di se stesso"
grep -a 'SELFTEST:' "$LOG" 2>/dev/null | tr -d '\r' | sed 's/.*SELFTEST: //' \
  | awk '!seen[$0]++' \
  | grep -aE 'sway|waybar|target graphical|utente|work/|decisione|tty=|XDG_VTNR' \
  | sed 's/^/    /' || printf '    (nessuna autodiagnosi nel log)\n'
