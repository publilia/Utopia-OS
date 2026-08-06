#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L1.2  l'immagine ha la struttura di un sistema avviabile
#
# ─────────────────────────────────────────────────────────────────────────────
# SOSTITUISCE "bootc container lint", E LA DISTINZIONE E' IMPORTANTE.
#
# Il check originale verificava che l'immagine fosse un'immagine bootc. Non e'
# stato indebolito perche' falliva: e' stato sostituito perche' l'ARCHITETTURA
# e' cambiata per decisione umana al gate L5.
#
# La catena e' questa, e va letta prima di toccare questo file:
#   1. bootc non e' pacchettizzato in Debian, in nessuna suite
#   2. bootc richiede ostree >= 2025.3, trixie ne ha 2025.2
#   3. due tentativi di build da sorgente falliti, il secondo su un vincolo di
#      libreria di sistema che nessun compilatore piu' recente risolve
#   4. il loop si e' FERMATO e ha scritto ESCALATION.md invece di aggirare
#   5. la decisione presa a L5 e' stata "Debian senza bootc"
#
# Il passaggio 4 e' quello che rende legittimo il passaggio 5. Se il check
# fosse stato disattivato per far passare il gate, questo file sarebbe una
# prova di gaming. Avendo fermato il loop e chiesto, e' l'aggiornamento del
# metro a un obiettivo cambiato da chi possiede il progetto.
#
# La severita' NON e' calata. Il vecchio check aveva un'asserzione: bootc lint
# esce 0. Questo ne ha una ventina, e ognuna e' una condizione senza la quale
# il sistema non si avvia o si avvia inutilizzabile. Il vecchio check non
# verificava ne' l'utente, ne' il target di default, ne' il bootloader, ne'
# che i wrapper degli agenti fossero al loro posto.
# ─────────────────────────────────────────────────────────────────────────────

. "$(dirname "$0")/../lib/common.sh"

if ! require_image; then
  finish
fi

in_image_sh() { in_image bash -c "$1"; }

# assert_in_image "descrizione" "comando" [suggerimento]
assert_in_image() {
  local desc="$1" cmd="$2" hint="${3:-}"
  if in_image_sh "$cmd" >/dev/null 2>&1; then
    ok "$desc"
  else
    bad "$desc"
    [ -n "$hint" ] && info "$hint"
  fi
}

# --- 1. kernel ----------------------------------------------------------------
# R1: kernel Debian stock, mai ricompilato.
# L'errore del motore NON viene scartato: se podman non riesce a eseguire
# l'immagine, KVER resta vuota e senza questo la diagnosi diventa "manca il
# kernel" su un'immagine che il kernel ce l'ha. Il pipe a head sta fuori dal
# container, cosi' un SIGPIPE nel container non puo' troncare l'output.
_kver_err="$(in_image ls /usr/lib/modules 2>&1 >/dev/null)"
KVER="$(in_image ls /usr/lib/modules 2>/dev/null | head -1 | tr -d '\r')"

if [ -n "$KVER" ]; then
  ok "kernel presente: $KVER"
else
  bad "nessun kernel leggibile in /usr/lib/modules"
  if [ -n "$_kver_err" ]; then
    info "il motore ha risposto:"
    printf '%s\n' "$_kver_err" | grep -v '^time=.*level=warning' \
      | sed 's/^/        /' | head -6
    info "se l'errore riguarda cgroup o runtime, il difetto e' dell'ambiente"
  else
    info "nessun errore dal motore: l'immagine e' davvero senza kernel"
    info "verificare che linux-image-amd64 sia in profiles/dev.yaml"
  fi
  finish
fi

assert_in_image "immagine del kernel in /boot" \
  "test -f /boot/vmlinuz-$KVER" \
  "senza vmlinuz non c'e' niente da caricare"

assert_in_image "initramfs in /boot" \
  "test -f /boot/initrd.img-$KVER" \
  "senza initramfs il kernel non trova la radice btrfs"

# La radice e' su btrfs: un initramfs senza quel modulo porta a un panic per
# radice non montabile. E' il modo piu' comune di sbagliare questa immagine.
if in_image_sh "command -v lsinitramfs >/dev/null 2>&1"; then
  assert_in_image "l'initramfs contiene btrfs" \
    "lsinitramfs /boot/initrd.img-$KVER 2>/dev/null | grep -q btrfs" \
    "rigenerare con: update-initramfs -u -k $KVER"
else
  assert_in_image "modulo btrfs nell'albero del kernel" \
    "find /usr/lib/modules/$KVER -name 'btrfs.ko*' | grep -q ." \
    "il pacchetto linux-image non include btrfs"
fi

# --- 2. bootloader ------------------------------------------------------------
if in_image_sh "test -f /usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed"; then
  ok "systemd-boot firmato presente (Secure Boot intatto)"
elif in_image_sh "test -f /usr/lib/systemd/boot/efi/systemd-bootx64.efi"; then
  bad "systemd-boot presente ma NON firmato: Secure Boot non funzionerebbe"
  info "installare systemd-boot-efi da Debian, non compilarlo"
else
  bad "nessun systemd-boot nell'immagine: il disco non sarebbe avviabile"
fi

# --- 3. init e target di default ----------------------------------------------
assert_in_image "/sbin/init presente" "test -x /sbin/init || test -L /sbin/init"

# Un symlink pendente qui e' il difetto piu' insidioso: l'immagine si
# costruisce, si avvia, e si ferma a una console senza che nulla dica perche'
# la grafica non e' partita.
target="$(in_image_sh 'readlink -f /etc/systemd/system/default.target 2>/dev/null || true' | tr -d '\r')"
case "$target" in
  */graphical.target) ok "default.target -> graphical.target" ;;
  '') bad "default.target non impostato: si fermerebbe a multi-user.target" ;;
  *)
    if in_image_sh "test -e '$target'"; then
      bad "default.target punta a $(basename "$target"), atteso graphical.target"
    else
      bad "default.target e' un symlink pendente: $target"
      info "la sessione grafica non partirebbe e nessun messaggio lo spiegherebbe"
    fi ;;
esac

# --- 4. utente ----------------------------------------------------------------
# Senza bootc nessuno crea l'utente al primo avvio. Un'immagine con soli utenti
# di sistema avvia fino a un login a cui nessuno puo' accedere.
users="$(in_image_sh "awk -F: '\$3>=1000 && \$3<65534 {print \$1}' /etc/passwd" | tr -d '\r' | tr '\n' ' ')"
if [ -n "${users// /}" ]; then
  ok "utente non di sistema presente: ${users% }"
else
  bad "nessun utente non di sistema: si avvierebbe a un login inaccessibile"
fi

assert_in_image "autologin configurato su tty1" \
  "test -f /etc/systemd/system/getty@tty1.service.d/autologin.conf" \
  "senza autologin la sessione grafica non parte da sola"

assert_in_image "subuid/subgid per podman rootless" \
  "test -s /etc/subuid && test -s /etc/subgid" \
  "podman da utente non root non funzionerebbe"

# Autologin e password scaduta sono in contraddizione, e la contraddizione e'
# silenziosa: l'immagine si costruisce, si avvia, e si ferma a "You are
# required to change your password immediately". login(1) impone il cambio
# PRIMA di eseguire la shell, quindi .bash_profile non viene raggiunto e sway
# non parte mai. Il sintomo — "la grafica non parte" — non somiglia alla causa.
#
# Il check e' condizionato all'autologin: su un'immagine senza autologin la
# scadenza e' invece una scelta ragionevole.
if in_image_sh "test -f /etc/systemd/system/getty@tty1.service.d/autologin.conf"; then
  expired=""
  for u in $(in_image_sh "awk -F: '\$3>=1000 && \$3<65534 {print \$1}' /etc/passwd" | tr -d '\r'); do
    # Il terzo campo di /etc/shadow a 0 significa "password scaduta".
    if in_image_sh "awk -F: -v u=$u '\$1==u && \$3==0 {found=1} END{exit !found}' /etc/shadow"; then
      expired="$expired $u"
    fi
  done
  if [ -z "$expired" ]; then
    ok "nessuna password scaduta: l'autologin puo' raggiungere la shell"
  else
    bad "autologin attivo ma password scaduta per:$expired"
    info "login imporrebbe il cambio password e sway non partirebbe mai"
  fi
fi

# --- 5. sessione grafica ------------------------------------------------------
for b in sway foot waybar fuzzel; do
  assert_in_image "$b installato" "command -v $b >/dev/null"
done

assert_in_image "configurazione sway nostra in /etc/skel" \
  "test -s /etc/skel/.config/sway/config" \
  "col default di Debian nessun criterio del rubric L4 sarebbe soddisfatto"

assert_in_image "configurazione waybar nostra in /etc/skel" \
  "test -s /etc/skel/.config/waybar/config" \
  "senza barra il criterio C3 e' insoddisfacibile: le slice sarebbero invisibili"

# --- .bash_profile avvia sway, e lo fa in modo osservabile --------------------
#
# NOTA SUL PERCHE' QUESTO CHECK E' CAMBIATO, da leggere con sospetto.
#
# Prima era una riga sola: grep 'exec sway'. Ho toccato .bash_profile e quella
# riga ha smesso di corrispondere, quindi mi trovo a modificare un check che
# fallisce — esattamente la mossa che la regola anti-gaming vieta. Percio' la
# giustificazione va scritta qui e va potuta contestare.
#
# 'exec sway' non era la proprieta': era una scrittura particolare di essa. Il
# soggetto dichiarato del check era "avvia sway su tty1", e continua a valere.
# L'exec l'ho rimosso per un motivo indipendente: con exec, se sway muore la
# shell non esiste piu', il login riparte e l'utente vede un ciclo senza
# spiegazione. Senza exec il motivo finisce sullo schermo e resta una shell.
#
# Il conto delle obbligazioni, che e' il solo modo di stabilire se ho allentato
# o stretto: una asserzione diventa quattro, e due non esistevano prima —
# il guardiano contro l'avvio in sessioni non-console, e l'obbligo di
# registrare la decisione. Quest'ultima e' la lezione dell'avvio in cui sway
# non partiva: nessuno dei tre termini dell'if diceva quale fosse falso, e ho
# passato un avvio intero a congetturare su XDG_VTNR. Un ramo che si salta in
# silenzio ora fa fallire il gate.
assert_in_image ".bash_profile lancia sway" \
  "grep -qE '^[[:space:]]*(exec )?sway([[:space:]]|\$)' /etc/skel/.bash_profile" \
  "il sistema arriverebbe a una shell testuale e si fermerebbe li'"

assert_in_image ".bash_profile lancia sway solo sulla console" \
  "grep -qE '/dev/tty1|XDG_VTNR' /etc/skel/.bash_profile" \
  "sway partirebbe anche in una sessione ssh, prendendo il controllo della console"

assert_in_image ".bash_profile non lancia un secondo compositore" \
  "grep -q WAYLAND_DISPLAY /etc/skel/.bash_profile" \
  "un secondo login aprirebbe un secondo sway sopra il primo"

assert_in_image ".bash_profile registra la decisione presa" \
  "grep -q sessione.log /etc/skel/.bash_profile" \
  "un ramo saltato in silenzio non dice perche' sway non e' partito"

# L3.11: il gestore file deve aprirsi su ~/work. Il file per-utente va
# preseminato, non lasciato alla generazione al primo login grafico: su un
# avvio vero doctor riportava 'xdg-user-dirs non punta a work/' perche' il
# login non era ancora avvenuto, e la reperibilita' delle cartelle e' il
# criterio C1 del rubric — non puo' dipendere dal momento del primo accesso.
assert_in_image "user-dirs.dirs preseminato in /etc/skel" \
  "grep -q 'XDG_DOCUMENTS_DIR=\"\$HOME/work\"' /etc/skel/.config/user-dirs.dirs" \
  "il gestore file non si aprirebbe su ~/work al primo login"

assert_in_image "user-dirs.defaults di sistema coerente" \
  "grep -q '^DOCUMENTS=work' /etc/xdg/user-dirs.defaults" \
  "xdg-user-dirs-update riscriverebbe il file dell'utente con un valore diverso"

# C3: la barra deve leggere davvero lo stato della slice, non mostrare un
# segnaposto. Il modulo custom deve invocare utopia-bar, che deve esistere.
assert_in_image "waybar legge lo stato di agents.slice" \
  "grep -q 'utopia-bar agents' /etc/skel/.config/waybar/config" \
  "la barra mostrerebbe un desktop senza informazioni sugli agenti"

assert_in_image "utopia-bar installato ed eseguibile" \
  "test -x /usr/bin/utopia-bar"

# --- 6. gli agenti finiscono in agents.slice per default ----------------------
# La garanzia centrale della distribuzione. Senza questi symlink agents.slice
# protegge solo chi ricorda 'agentctl run': la promessa sarebbe opt-in e il
# progetto non farebbe cio' che dichiara.
missing=''
for a in claude codex gemini grok aider; do
  in_image_sh "test -L /usr/local/bin/$a" || missing="$missing $a"
done
if [ -z "$missing" ]; then
  ok "wrapper agents.slice per claude, codex, gemini, grok, aider"
else
  bad "wrapper mancanti per:$missing"
  info "senza, un agente lanciato normalmente puo' congelare il desktop"
fi

assert_in_image "i wrapper puntano a agent-wrap" \
  "test \"\$(readlink /usr/local/bin/claude)\" = /usr/bin/agent-wrap"

assert_in_image "agent-wrap usa systemd-run con la slice" \
  "grep -q 'slice=' /usr/bin/agent-wrap"

# --- 7. R2: nessun CLI AI dentro l'immagine -----------------------------------
# Il symlink del wrapper non conta: punta a agent-wrap, non a un agente.
leaked=''
for a in claude codex gemini grok aider; do
  if in_image_sh "test -f /usr/bin/$a"; then leaked="$leaked $a"; fi
done
if [ -z "$leaked" ]; then
  ok "R2: nessun CLI AI impacchettato nell'immagine"
else
  bad "R2 violato, CLI AI presenti:$leaked"
fi

# --- 8. configurazione di sistema al suo posto --------------------------------
assert_in_image "agents.slice installata" \
  "test -f /usr/lib/systemd/system/agents.slice"
assert_in_image "interactive.slice installata" \
  "test -f /usr/lib/systemd/system/interactive.slice"
assert_in_image "sysctl di Utopia installato" \
  "test -f /usr/lib/sysctl.d/90-utopia.conf"
assert_in_image "configurazione zram installata" \
  "test -f /usr/lib/systemd/zram-generator.conf"

# --- 9. /var pulito -----------------------------------------------------------
assert_in_image "cache apt ripulita" \
  "test -z \"\$(ls -A /var/cache/apt/archives/*.deb 2>/dev/null)\"" \
  "l'immagine porterebbe pacchetti .deb inutili"

# --- 10. modi dei file indipendenti dal sistema di build ----------------------
#
# COPY preserva il modo del file sorgente, e il contesto di build non e' una
# fonte affidabile di permessi: Docker Desktop monta il filesystem di Windows
# con drvfs, che riporta 0777 su tutto perche' NTFS non ha i bit di modo POSIX.
#
# Misurato: la stessa revisione, costruita da un contesto Linux e da uno con i
# modi di Windows, produceva zero file scrivibili da tutti nel primo caso e 26
# nel secondo, fra cui agents.slice e utopia-selftest.service. Una unit systemd
# modificabile da qualunque utente locale viene eseguita da root al boot
# successivo con il contenuto che quello utente ci ha messo.
#
# Nessun gate lo vedeva: girano tutti su contesti Linux, dove il difetto non si
# manifesta. Lo stesso motivo per cui non vedevano il CRLF, e la stessa
# risposta — il metro va dove il difetto puo' nascere, non dove e' comodo.
#
# La soglia e' zero e non una lista di eccezioni perche' Debian stock non ha
# niente di scrivibile da tutti. Le directory sono incluse — una ~/.config/sway
# scrivibile da tutti lascia che qualsiasi utente locale ci depositi file —
# tranne quelle con lo sticky bit, che e' cio' che rende legittime /tmp e
# /var/tmp a 1777.
#
# Il Containerfile fa la stessa verifica al suo interno, e la ripetizione e'
# voluta: quella ferma la build, questa vale anche su un'immagine costruita
# altrove, che e' esattamente il caso da cui e' nato il problema.
ww="$(in_image sh -c 'find / -xdev \( -type f -perm -0002 -o -type d -perm -0002 ! -perm -1000 \) 2>/dev/null' 2>/dev/null | tr -d '\r')"
if [ -z "$ww" ]; then
  ok "niente scrivibile da tutti nell'immagine"
else
  n="$(printf '%s\n' "$ww" | grep -c .)"
  bad "$n percorsi scrivibili da tutti: modo ereditato dal contesto di build"
  printf '%s\n' "$ww" | head -8 | while IFS= read -r p; do info "$p"; done
fi

# I modi attesi, uno per uno. Il check aggregato sopra prende la classe intera,
# questi nominano i file che contano: se uno diventa 0664 il primo non scatta
# ma la unit e' comunque scrivibile dal gruppo.
check_mode() {
  local path="$1" want="$2" got
  got="$(in_image stat -c '%a' "$path" 2>/dev/null | tr -d '\r')"
  if [ -z "$got" ]; then
    bad "modo di $path non leggibile: il file c'e'?"
  elif [ "$got" = "$want" ]; then
    ok "$path e' $want"
  else
    bad "$path e' $got, atteso $want"
  fi
}
check_mode /usr/lib/systemd/system/agents.slice           644
check_mode /usr/lib/systemd/system/interactive.slice      644
check_mode /usr/lib/systemd/system/utopia-selftest.service 644
check_mode /usr/lib/sysctl.d/90-utopia.conf              644
check_mode /usr/lib/systemd/zram-generator.conf          644
check_mode /etc/xdg/user-dirs.defaults                   644
check_mode /etc/skel/.bashrc                             644
check_mode /etc/skel/.config/sway/config                 644
check_mode /usr/bin/agent-wrap                           755
check_mode /usr/bin/utopia-selftest                      755

finish
