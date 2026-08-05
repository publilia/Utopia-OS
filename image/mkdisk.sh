#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# mkdisk.sh — costruisce il disco avviabile da un'immagine OCI.
#
# Sostituisce bootc-image-builder, che non e' utilizzabile: bootc non e'
# pacchettizzato in Debian e richiede ostree >= 2025.3 contro il 2025.2 di
# trixie (ESCALATION.md, E1). La decisione presa a L5 e' stata "Debian senza
# bootc", quindi il disco lo costruiamo noi.
#
# COSA NON FA: montare. E non e' una preferenza.
#
# Il kernel di questo ambiente — microVM Firecracker — e quello di molti
# runner CI non hanno il modulo btrfs:
#
#     grep btrfs /proc/filesystems   ->  niente
#     mount /dev/loop0 /mnt          ->  unknown filesystem type 'btrfs'
#
# Il percorso classico losetup/mount/copia/umount e' quindi impraticabile a
# prescindere dai privilegi. Qui si usano tre strumenti che lavorano a freddo,
# su file, senza toccare il VFS:
#
#     mkfs.btrfs --rootdir --subvol   popola btrfs e crea i sottovolumi
#     mformat + mcopy (mtools)        popolano la ESP FAT32
#     sgdisk                          scrive la tabella GPT su un file
#
# Effetto collaterale utile: la build non richiede privilegi di mount e gira
# anche dove --privileged non e' concesso.
#
# USO
#     image/mkdisk.sh [--image RIF] [--output FILE] [--size GB] [--raw]
#
# ESEMPIO
#     podman build -t utopia:test -f Containerfile .
#     image/mkdisk.sh --image localhost/utopia:test --output output/utopia.qcow2

set -euo pipefail

IMAGE="${IMAGE:-localhost/utopia:test}"
OUTPUT="${OUTPUT:-output/utopia.qcow2}"
DISK_GB="${DISK_GB:-12}"
ESP_MB="${ESP_MB:-512}"
KEEP_RAW=0
VERBOSE_BOOT="${VERBOSE_BOOT:-0}"

usage() { sed -n '/^# USO/,/^$/p' "$0" | sed 's/^# \?//'; }

log()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf '\033[31mmkdisk: %s\033[0m\n' "$1" >&2; exit "${2:-1}"; }

while [ "$#" -gt 0 ]; do
  case "$1" in
    --image)  IMAGE="$2"; shift 2 ;;
    --output) OUTPUT="$2"; shift 2 ;;
    --size)   DISK_GB="$2"; shift 2 ;;
    --esp-mb) ESP_MB="$2"; shift 2 ;;
    --raw)    KEEP_RAW=1; shift ;;
    --verbose-boot) VERBOSE_BOOT=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "opzione sconosciuta: $1" 2 ;;
  esac
done

for t in sgdisk mkfs.btrfs mkfs.vfat mcopy mmd qemu-img; do
  command -v "$t" >/dev/null 2>&1 \
    || die "$t assente: eseguire dentro docker/Dockerfile.build" 127
done

OCI="${OCI:-}"
if [ -z "$OCI" ]; then
  command -v podman >/dev/null 2>&1 && OCI=podman || OCI=docker
fi
"$OCI" image inspect "$IMAGE" >/dev/null 2>&1 \
  || die "immagine $IMAGE assente: eseguire prima la build del Containerfile"

WORK="$(mktemp -d)"
CID=""
cleanup() {
  [ -n "$CID" ] && "$OCI" rm -f "$CID" >/dev/null 2>&1 || true
  chmod -R u+w "$WORK" 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

ROOTFS="$WORK/rootfs"
mkdir -p "$ROOTFS" "$(dirname "$OUTPUT")"

# --- 1. estrai il rootfs dall'immagine OCI ------------------------------------
# 'export' di un container fermo da' l'albero appiattito, senza i metadati dei
# layer. E' esattamente cio' che serve: un filesystem, non un'immagine.
log "Estrazione del rootfs da $IMAGE"
CID="$("$OCI" create "$IMAGE" /bin/true)"
"$OCI" export "$CID" | tar -x -C "$ROOTFS"
"$OCI" rm -f "$CID" >/dev/null 2>&1 || true
CID=""
info "$(du -sm "$ROOTFS" | cut -f1) MB estratti"

KVER="$(basename "$(find "$ROOTFS/usr/lib/modules" -maxdepth 1 -mindepth 1 -type d | head -1)" 2>/dev/null)"
[ -n "$KVER" ] || die "nessun kernel in /usr/lib/modules: l'immagine non e' avviabile"
info "kernel $KVER"

VMLINUZ="$ROOTFS/boot/vmlinuz-$KVER"
INITRD="$ROOTFS/boot/initrd.img-$KVER"
[ -f "$VMLINUZ" ] || die "kernel assente: $VMLINUZ"
[ -f "$INITRD" ]  || die "initramfs assente: $INITRD"

# --- 2. UUID deterministici ---------------------------------------------------
# Generati qui e usati sia in fstab sia nella voce del bootloader. Se i due
# valori divergono il sistema arriva all'initramfs e poi si ferma cercando una
# radice che non esiste — il modo piu' frustrante di non avviarsi, perche'
# sembra un problema di kernel e invece e' un refuso.
ROOT_UUID="$(cat /proc/sys/kernel/random/uuid)"
ESP_SERIAL="$(printf '%08X' $(( (RANDOM << 15 | RANDOM) & 0x7FFFFFFF )))"
info "UUID della radice: $ROOT_UUID"

# --- 3. fstab -----------------------------------------------------------------
# Scritto qui e non nel Containerfile perche' dipende dall'UUID di QUESTO
# disco. Un fstab nell'immagine sarebbe valido per un solo disco costruito.
log "Scrittura di /etc/fstab"
{
  echo "# Generato da image/mkdisk.sh — non modificare a mano."
  echo "# Il layout dei sottovolumi e' documentato in system/btrfs/subvolumes.conf"
  echo
  printf 'UUID=%s  /                    btrfs  subvol=@,compress=zstd:1,noatime,ssd,space_cache=v2  0 1\n' "$ROOT_UUID"
  printf 'UUID=%s  /home                btrfs  subvol=@home,compress=zstd:1,noatime,ssd,space_cache=v2  0 2\n' "$ROOT_UUID"
  printf 'UUID=%s  /var                 btrfs  subvol=@var,compress=zstd:1,noatime,ssd,space_cache=v2  0 2\n' "$ROOT_UUID"
  printf 'UUID=%s  /var/log             btrfs  subvol=@log,compress=zstd:1,noatime,ssd,space_cache=v2  0 2\n' "$ROOT_UUID"
  printf 'UUID=%s  /.snapshots          btrfs  subvol=@snapshots,compress=zstd:1,noatime,ssd,space_cache=v2  0 2\n' "$ROOT_UUID"
  # nodatacow: overlayfs sopra COW paga due volte ogni scrittura.
  printf 'UUID=%s  /var/lib/containers  btrfs  subvol=@containers,nodatacow,noatime,ssd,space_cache=v2  0 2\n' "$ROOT_UUID"
  printf 'PARTLABEL=ESP  /boot/efi  vfat  umask=0077,shortname=winnt  0 2\n'
} > "$ROOTFS/etc/fstab"

# I punti di mount devono esistere prima del primo avvio.
mkdir -p "$ROOTFS"/{home,var/log,.snapshots,var/lib/containers,boot/efi}

# --- 3b. identita' della macchina ---------------------------------------------
# Scritti qui e non nel Containerfile per una ragione precisa: podman e buildah
# bind-montano /etc/hostname e /etc/hosts durante ogni RUN, quindi una scrittura
# in fase di build finisce nel mount temporaneo e il layer conserva il valore
# dell'immagine base. Il sintomo era un primo avvio che salutava con
#
#     Debian GNU/Linux 13 debuerreotype ttyS0
#     debuerreotype login:
#
# dove 'debuerreotype' e' lo strumento con cui Debian costruisce le immagini
# base. Sul rootfs estratto non c'e' nessun bind mount e la scrittura tiene.
HOSTNAME_UTOPIA="${HOSTNAME_UTOPIA:-utopia}"
printf '%s\n' "$HOSTNAME_UTOPIA" > "$ROOTFS/etc/hostname"
{
  printf '127.0.0.1\tlocalhost\n'
  printf '127.0.1.1\t%s\n' "$HOSTNAME_UTOPIA"
  printf '::1\t\tlocalhost ip6-localhost ip6-loopback\n'
  printf 'ff02::1\t\tip6-allnodes\n'
  printf 'ff02::2\t\tip6-allrouters\n'
} > "$ROOTFS/etc/hosts"
info "hostname: $HOSTNAME_UTOPIA"

# --- 4. sottovolumi btrfs -----------------------------------------------------
#
# OGNI SOTTOVOLUME VA POPOLATO CON I DATI CHE GLI SPETTANO.
#
# La prima versione metteva tutto il rootfs in @ e creava gli altri sottovolumi
# vuoti. Il risultato si e' visto solo al primo avvio vero, e vale la pena
# scriverlo perche' e' un errore facile e silenzioso: fstab monta @home su
# /home, e un @home VUOTO montato sopra /home NASCONDE la home costruita
# dentro @. Al boot l'autodiagnosi diceva
#
#     work/: ASSENTE     config sway: ASSENTE     config waybar: ASSENTE
#
# mentre nell'immagine quei file c'erano tutti. Lo stesso valeva per @var e
# @log, che coprivano l'intero /var dell'immagine.
#
# Nessun gate L1 o L2 poteva vederlo: ispezionano l'immagine OCI, dove i file
# ci sono. Il difetto nasce dal montaggio, cioe' esiste solo su un sistema
# avviato. E' il caso esemplare di cosa serve il gate L3.
#
# 'default:@' rende @ il sottovolume predefinito, cosi' il kernel monta la
# radice giusta anche senza rootflags espliciti.
log "Costruzione del filesystem btrfs (senza mount)"
ROOT_IMG="$WORK/root.btrfs"
ROOT_BYTES=$(( (DISK_GB * 1024 - ESP_MB - 4) * 1024 * 1024 ))
truncate -s "$ROOT_BYTES" "$ROOT_IMG"

mkdir -p "$WORK/tree"
cp -a "$ROOTFS" "$WORK/tree/@"

# Sposta i contenuti dal ramo @ al sottovolume che li montera'. L'ordine conta:
# i sottovolumi piu' profondi vanno spostati PRIMA di quelli che li contengono,
# altrimenti @var si porta via anche /var/log e /var/lib/containers.
#
# origine sotto @        ->  sottovolume
move_into_subvol() {
  local src="$WORK/tree/@/$1" dst="$WORK/tree/$2"
  mkdir -p "$dst"
  if [ -d "$src" ]; then
    # I punti nascosti contano: la home e' fatta quasi solo di quelli.
    find "$src" -mindepth 1 -maxdepth 1 -exec mv -t "$dst" {} + 2>/dev/null || true
    info "$1 -> $2 ($(find "$dst" -mindepth 1 -maxdepth 1 | wc -l) voci)"
  else
    info "$1 -> $2 (vuoto, non presente nell'immagine)"
  fi
  # Il punto di mount deve restare, vuoto, dentro @.
  mkdir -p "$src"
}

move_into_subvol var/log             @log
move_into_subvol var/lib/containers  @containers
move_into_subvol var                 @var
move_into_subvol home                @home

# @snapshots nasce vuoto per definizione: lo popola agentctl.
mkdir -p "$WORK/tree/@snapshots" "$WORK/tree/@/.snapshots"

mkfs.btrfs -q -f \
  --uuid "$ROOT_UUID" \
  --label utopia-root \
  --rootdir "$WORK/tree" \
  --subvol "default:@" \
  --subvol "rw:@home" \
  --subvol "rw:@var" \
  --subvol "rw:@log" \
  --subvol "ro:@snapshots" \
  --subvol "rw:@containers" \
  --shrink \
  "$ROOT_IMG"
info "btrfs: $(du -sm "$ROOT_IMG" | cut -f1) MB, 6 sottovolumi"

# --- 5. ESP con systemd-boot --------------------------------------------------
# Il binario firmato di Debian: R1 vuole che la catena Secure Boot resti
# quella della distribuzione, quindi non si ricompila nulla.
log "Costruzione della ESP con systemd-boot"
ESP_IMG="$WORK/esp.img"
truncate -s "$((ESP_MB * 1024 * 1024))" "$ESP_IMG"
mkfs.vfat -F32 -n UTOPIA-ESP -i "$ESP_SERIAL" "$ESP_IMG" >/dev/null

BOOTEFI=''
for c in "$ROOTFS/usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed" \
         "$ROOTFS/usr/lib/systemd/boot/efi/systemd-bootx64.efi"; do
  [ -f "$c" ] && { BOOTEFI="$c"; break; }
done
[ -n "$BOOTEFI" ] || die "systemd-boot non trovato nell'immagine"
info "bootloader: $(basename "$BOOTEFI")"

export MTOOLS_SKIP_CHECK=1
mmd   -i "$ESP_IMG" ::/EFI ::/EFI/BOOT ::/EFI/systemd ::/loader ::/loader/entries ::/utopia
# BOOTX64.EFI e' il percorso che il firmware cerca senza voci NVRAM: e' cio'
# che rende il disco avviabile in QEMU senza preparativi.
mcopy -i "$ESP_IMG" "$BOOTEFI" ::/EFI/BOOT/BOOTX64.EFI
mcopy -i "$ESP_IMG" "$BOOTEFI" ::/EFI/systemd/systemd-bootx64.efi
mcopy -i "$ESP_IMG" "$VMLINUZ" "::/utopia/vmlinuz-$KVER"
mcopy -i "$ESP_IMG" "$INITRD"  "::/utopia/initrd.img-$KVER"

cat > "$WORK/loader.conf" <<'LOADER'
default utopia-*.conf
timeout 3
console-mode keep
editor no
LOADER
mcopy -i "$ESP_IMG" "$WORK/loader.conf" ::/loader/loader.conf

# rootflags=subvol=@ e' esplicito anche se @ e' il sottovolume predefinito:
# costa una stringa e togliere un'ambiguita' a chi legge la voce.
#
# Doppia console: tty0 per lo schermo, ttyS0 per la seriale. Su una macchina
# fisica la seconda non fa danni, e in una VM headless e' l'unico modo di
# vedere perche' un avvio si e' fermato. Un'immagine che si puo' diagnosticare
# solo guardandola non e' diagnosticabile in CI.
QUIET='quiet loglevel=3'
# utopia.selftest=1 accende utopia-selftest.service, che stampa su console cio'
# che il gate L3 deve leggere. utopia.emulated marca il boot come non
# cronometrabile, cosi' nessuno confronta per sbaglio tempi emulati con le
# soglie di L3.1 e L3.2.
[ "$VERBOSE_BOOT" = 1 ] && QUIET='loglevel=4 utopia.selftest=1 utopia.emulated=1'

cat > "$WORK/entry.conf" <<ENTRY
title    Utopia OS
version  $KVER
linux    /utopia/vmlinuz-$KVER
initrd   /utopia/initrd.img-$KVER
options  root=UUID=$ROOT_UUID rootflags=subvol=@ rw $QUIET console=tty0 console=ttyS0,115200 systemd.show_status=auto
ENTRY
mcopy -i "$ESP_IMG" "$WORK/entry.conf" "::/loader/entries/utopia-$KVER.conf"

# --- 6. assemblaggio del disco GPT --------------------------------------------
log "Assemblaggio del disco GPT"
RAW="$WORK/disk.raw"
truncate -s "$((DISK_GB * 1024 * 1024 * 1024))" "$RAW"

# Allineamento a 1 MiB: primo settore 2048.
ESP_START=2048
ESP_SECTORS=$((ESP_MB * 1024 * 1024 / 512))
ROOT_START=$((ESP_START + ESP_SECTORS))

sgdisk --clear \
  --new "1:${ESP_START}:+${ESP_MB}M" --typecode 1:ef00 --change-name 1:ESP \
  --new "2:${ROOT_START}:0"          --typecode 2:8304 --change-name 2:utopia-root \
  "$RAW" >/dev/null
info "$(sgdisk -p "$RAW" 2>/dev/null | tail -3 | head -2 | tr -s ' ' | paste -sd'; ')"

dd if="$ESP_IMG"  of="$RAW" bs=512 seek="$ESP_START"  conv=notrunc status=none
dd if="$ROOT_IMG" of="$RAW" bs=512 seek="$ROOT_START" conv=notrunc status=none

# --- 7. qcow2 -----------------------------------------------------------------
log "Conversione in qcow2"
qemu-img convert -f raw -O qcow2 -c "$RAW" "$OUTPUT"
[ "$KEEP_RAW" = 1 ] && { cp "$RAW" "${OUTPUT%.qcow2}.raw"; info "raw: ${OUTPUT%.qcow2}.raw"; }

qemu-img info "$OUTPUT" | sed 's/^/    /'
log "Disco pronto: $OUTPUT"
cat <<AVVIO

  Per avviarlo su una macchina con KVM:

      qemu-system-x86_64 -enable-kvm -m 4096 -smp 4 \\
        -bios /usr/share/OVMF/OVMF_CODE_4M.fd \\
        -drive file=$OUTPUT,format=qcow2 \\
        -device virtio-vga-gl -display gtk,gl=on

  Serve un firmware UEFI: questo disco non ha un MBR legacy.

AVVIO
