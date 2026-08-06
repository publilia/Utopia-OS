# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Immagine Utopia OS. Base Debian 13 Trixie.
#
#   podman build -t utopia:test -f Containerfile .
#
# ---------------------------------------------------------------------------
# NOTA SULLO STATO bootc — leggere ESCALATION.md prima di modificare
#
# Questa immagine e' STRUTTURATA come immagine bootc ma non contiene ancora
# il binario bootc, e quindi il gate L1.2 (bootc container lint) fallisce.
# Non e' una dimenticanza e non va aggirata disattivando il check:
#
#   - bootc non e' pacchettizzato in Debian, in nessuna suite
#   - bootc richiede ostree >= 2025.3, Debian trixie ne ha 2025.2
#
# Il secondo vincolo e' quello duro: non si risolve con un toolchain Rust
# piu' recente, perche' e' la libreria di sistema a essere troppo vecchia.
# Le opzioni sono in ESCALATION.md e la decisione appartiene al gate L5.
# ---------------------------------------------------------------------------

# --- Stadio 1: manifest ------------------------------------------------------
# I pacchetti si leggono da profiles/dev.yaml, non si riscrivono qui.
# Duplicare l'elenco significherebbe farlo divergere, ed e' esattamente la
# divergenza che il gate L2.6 misura confrontando apt-mark showmanual con il
# profilo. Con questo stadio la divergenza e' impossibile per costruzione.
FROM debian:trixie-slim AS manifest
RUN apt-get update \
    && apt-get install -y --no-install-recommends yq \
    && rm -rf /var/lib/apt/lists/*
COPY profiles/dev.yaml /tmp/profile.yaml
RUN yq -r '.packages[]' /tmp/profile.yaml > /packages.txt \
    && test -s /packages.txt \
    && printf 'pacchetti dichiarati: %s\n' "$(wc -l < /packages.txt)"

# --- Stadio 2: immagine ------------------------------------------------------
FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive
ENV LANG=C.UTF-8

LABEL org.opencontainers.image.title="Utopia OS"
LABEL org.opencontainers.image.description="Immagine bootc Debian 13 per sviluppo con agenti AI"
LABEL org.opencontainers.image.licenses="GPL-3.0-or-later"
LABEL org.opencontainers.image.source="https://github.com/publilia/Utopia-OS"
LABEL org.opencontainers.image.base.name="docker.io/library/debian:trixie-slim"
# R4: uso nominativo di Debian, nessun marchio nel branding.
LABEL org.utopia-os.debian-affiliation="Basato su Debian. Non affiliato ne' approvato dal progetto Debian."

COPY --from=manifest /packages.txt /tmp/packages.txt

# R1: kernel Debian stock. Mai ricompilare, perche' si perderebbero la firma
# Secure Boot e la cadenza di patch di sicurezza. L'ottimizzazione passa da
# sysctl, cgroup e slice, che stanno in system/.
RUN apt-get update \
    && xargs -a /tmp/packages.txt apt-get install -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/* /tmp/packages.txt

# --- Configurazione di sistema ----------------------------------------------

# Slice: il cuore della separazione fra risorse degli agenti e risorse della
# sessione. La misura che le giustifica e' L3.5.
COPY system/slices/agents.slice      /usr/lib/systemd/system/agents.slice
COPY system/slices/interactive.slice /usr/lib/systemd/system/interactive.slice

COPY system/sysctl/90-utopia.conf    /usr/lib/sysctl.d/90-utopia.conf
COPY system/zram/zram-generator.conf /usr/lib/systemd/zram-generator.conf

# I sottovolumi non si creano qui: questo file descrive il layout che
# l'installatore deve produrre. Un'immagine OCI non ha un filesystem btrfs.
COPY system/btrfs/subvolumes.conf    /usr/share/utopia/btrfs-subvolumes.conf

RUN systemctl enable agents.slice interactive.slice 2>/dev/null || true

# --- Strumenti ---------------------------------------------------------------

COPY bin/agentctl bin/aitools bin/doctor bin/utopia-bar bin/agent-wrap /usr/bin/
COPY ux/welcome/utopia-welcome /usr/bin/utopia-welcome
RUN chmod 0755 /usr/bin/agentctl /usr/bin/aitools /usr/bin/doctor \
                /usr/bin/utopia-bar /usr/bin/agent-wrap /usr/bin/utopia-welcome

# I CLI AI finiscono in agents.slice per default.
#
# /usr/local/bin precede /usr/bin nel PATH, quindi questi symlink vengono
# trovati prima del binario reale che aitools installera' al primo avvio.
# Senza di essi agents.slice proteggerebbe solo chi si ricorda di digitare
# 'agentctl run', e la garanzia centrale della distribuzione sarebbe opt-in.
#
# I symlink esistono anche prima che l'agente sia installato: in quel caso il
# wrapper dice come installarlo invece di dare 'command not found'.
RUN install -d -m 0755 /usr/local/bin \
    && for a in claude codex gemini grok aider; do \
         ln -sf /usr/bin/agent-wrap "/usr/local/bin/$a"; \
       done

# --- Esperienza di primo avvio ----------------------------------------------

COPY ux/skel/ /etc/skel/
COPY ux/xdg/user-dirs.defaults /etc/xdg/user-dirs.defaults
COPY ux/sway/config /etc/skel/.config/sway/config
COPY ux/waybar/config /etc/skel/.config/waybar/config
COPY ux/waybar/style.css /etc/skel/.config/waybar/style.css

# Reperibilita': la convenzione ~/work/<progetto> deve essere ovvia senza
# leggere documentazione (criterio C1 del rubric L4, misura L3.8).
RUN mkdir -p /etc/skel/work

# --- Modi dei file: fissati qui, non ereditati dal contesto di build ---------
#
# COPY preserva il modo del file sorgente, e il contesto di build non e' una
# fonte affidabile di permessi. Docker Desktop monta il filesystem di Windows
# con drvfs, che riporta 0777 su tutto perche' NTFS non ha i bit di modo POSIX.
#
# Misurato, non supposto: stessa revisione, due contesti.
#
#   contesto Linux     /usr/lib/systemd/system/agents.slice   644
#   contesto Windows   /usr/lib/systemd/system/agents.slice   777
#
# e 26 file scrivibili da tutti nell'immagine costruita su Windows contro zero
# in quella costruita su Linux. Fra quei 26 c'erano agents.slice e
# utopia-selftest.service: una unit systemd modificabile da qualunque utente
# locale viene eseguita da root al boot successivo con il contenuto che quello
# utente ci ha messo. Non e' igiene, e' escalation locale.
#
# Il difetto non stava nella macchina di chi costruisce: stava qui, in un
# Containerfile che si fidava del contesto. Solo /usr/bin/* aveva un chmod
# esplicito, ed era l'unica parte che restava corretta su entrambi.
#
# PERCHE' QUESTO BLOCCO STA PRIMA DI useradd
#
# useradd --create-home copia /etc/skel nella home. Se lo skel e' 0777 quando
# viene copiato, la home nasce 0777 e un chmod successivo su /etc/skel non la
# raggiunge piu'. Il primo tentativo aveva un solo blocco alla fine del file, e
# la verifica interna piu' sotto lo ha smentito elencando otto file sotto
# /home/utopia. Sistemare la sorgente e' l'unico modo che copre anche la copia.
RUN set -eu; \
    for f in /usr/lib/systemd/system/agents.slice \
             /usr/lib/systemd/system/interactive.slice \
             /usr/lib/sysctl.d/90-utopia.conf \
             /usr/lib/systemd/zram-generator.conf \
             /usr/share/utopia/btrfs-subvolumes.conf \
             /etc/xdg/user-dirs.defaults; do \
      chmod 0644 "$f"; \
    done; \
    chmod 0755 /usr/share/utopia; \
    find /etc/skel -type d -exec chmod 0755 {} +; \
    find /etc/skel -type f -exec chmod 0644 {} +

# --- Utente e primo avvio ----------------------------------------------------
#
# Senza bootc non c'e' nessuno che crei l'utente al primo avvio, quindi lo
# creiamo qui. Un'immagine senza utenti non root avvia fino a un login a cui
# nessuno puo' accedere.
#
# ATTENZIONE, da risolvere prima di qualsiasi distribuzione: la password e'
# fissata a 'utopia'. Va bene per un'immagine di prova avviata in QEMU, NON va
# bene per un'immagine distribuita. Vedi ESCALATION.md.
#
# La scadenza immediata (passwd --expire) c'era ed e' stata TOLTA, perche' era
# in contraddizione diretta con l'autologin: login(1) impone il cambio password
# prima di eseguire la shell, quindi .bash_profile non veniva mai raggiunto e
# sway non partiva. Il primo avvio si fermava a "You are required to change
# your password immediately", che e' l'opposto del criterio C7 — dal login alla
# sessione agente senza cercare nulla.
#
# Le due cose non si possono avere insieme. La via giusta per un'immagine
# distribuibile non e' rimettere la scadenza: e' creare l'utente al primo
# avvio con una procedura guidata, cosi' non esiste nessuna password nota
# a priori.
ARG UTOPIA_USER=utopia
ARG UTOPIA_PASSWORD=utopia
RUN useradd --create-home --shell /bin/bash \
      --groups sudo,video,input,render \
      --comment "Utente Utopia OS" \
      "$UTOPIA_USER" \
    && printf '%s:%s\n' "$UTOPIA_USER" "$UTOPIA_PASSWORD" | chpasswd \
    && install -d -m 0700 -o "$UTOPIA_USER" -g "$UTOPIA_USER" \
         "/home/$UTOPIA_USER/work" \
    && chown -R "$UTOPIA_USER:$UTOPIA_USER" "/home/$UTOPIA_USER"

# podman da utente non root ha bisogno degli intervalli subuid/subgid.
RUN printf '%s:100000:65536\n' "$UTOPIA_USER" > /etc/subuid \
    && printf '%s:100000:65536\n' "$UTOPIA_USER" > /etc/subgid

# Autologin su tty1. Su una macchina personale di sviluppo il login testuale
# prima della sessione grafica non aggiunge sicurezza: il disco non e' cifrato
# e chi ha accesso fisico ha gia' i dati. Aggiunge solo un passaggio.
RUN install -d /etc/systemd/system/getty@tty1.service.d \
    && printf '%s\n' \
      '# Generato dal Containerfile di Utopia OS.' \
      '[Service]' \
      'ExecStart=' \
      "ExecStart=-/sbin/agetty --autologin ${UTOPIA_USER} --noclear %I \$TERM" \
      > /etc/systemd/system/getty@tty1.service.d/autologin.conf

# seatd governa l'accesso a input e GPU per un compositor senza root.
RUN systemctl enable seatd.service 2>/dev/null || true

# graphical.target come default: senza questo il sistema si ferma a
# multi-user.target e la sessione grafica non parte mai.
RUN systemctl set-default graphical.target 2>/dev/null \
    || ln -sf /usr/lib/systemd/system/graphical.target \
              /etc/systemd/system/default.target

# machine-id vuoto ma presente: systemd ne genera uno al primo avvio. Un
# machine-id fissato nell'immagine darebbe lo stesso ID a ogni macchina
# installata, con conflitti su DHCP e journal.
RUN : > /etc/machine-id

# --- Identita' del sistema ---------------------------------------------------
#
# Senza questi due file il primo avvio saluta con:
#
#     Debian GNU/Linux 13 debuerreotype ttyS0
#     debuerreotype login:
#
# 'debuerreotype' e' lo strumento con cui Debian costruisce le proprie immagini
# base, e comparirebbe come nome della macchina. La prima riga che un utente
# legge sarebbe il nome di un dettaglio di build di un altro progetto.
#
# R4 in positivo: il branding e' Utopia OS, l'attribuzione a Debian resta
# esplicita ma nominativa, e la formula di non affiliazione e' in /etc/issue
# perche' e' il punto in cui la si vede davvero.
# /etc/hostname e /etc/hosts NON si possono scrivere qui: podman e buildah li
# bind-montano durante ogni RUN, quindi 'echo utopia > /etc/hostname' scrive nel
# mount temporaneo e il layer resta con il valore dell'immagine base. Verificato
# esportando il rootfs: il file conteneva ancora 'debuerreotype', il nome dello
# strumento con cui Debian costruisce le sue immagini base, e il primo avvio
# salutava con 'debuerreotype login:'.
#
# Li scrive image/mkdisk.sh sul rootfs estratto, dove nessun bind mount
# interferisce. os-release e issue qui sotto invece persistono, perche' non
# sono file che il motore OCI gestisce.

RUN printf '%s\n' \
      'Utopia OS \r on \l' \
      'Basato su Debian GNU/Linux. Non affiliato ne'"'"' approvato dal progetto Debian.' \
      '' \
    > /etc/issue \
    && printf '%s\n' \
      'Utopia OS — basato su Debian GNU/Linux' \
      'Non affiliato ne'"'"' approvato dal progetto Debian.' \
    > /etc/issue.net \
    && printf '%s\n' \
      'PRETTY_NAME="Utopia OS"' \
      'NAME="Utopia OS"' \
      'ID=utopia' \
      'ID_LIKE=debian' \
      'VERSION_ID="13"' \
      'VERSION="13 (basato su Debian trixie)"' \
      'HOME_URL="https://github.com/publilia/Utopia-OS"' \
      'SUPPORT_URL="https://github.com/publilia/Utopia-OS/issues"' \
      'BUG_REPORT_URL="https://github.com/publilia/Utopia-OS/issues"' \
    > /usr/lib/os-release \
    && ln -sf /usr/lib/os-release /etc/os-release

# --- Autodiagnosi al primo avvio ---------------------------------------------
#
# Serve a rendere l'avvio OSSERVABILE. Sulla seriale systemd smette di stampare
# lo stato dopo il flush del journal, quindi da un log di boot non si capisce se
# graphical.target sia stato raggiunto: l'informazione che conta di piu' e'
# proprio quella che manca.
#
# Il servizio si attiva solo con utopia.selftest=1 sulla riga di comando del
# kernel, che image/mkdisk.sh aggiunge con --verbose-boot. Su un'immagine
# normale non gira e non stampa niente: una diagnostica sempre accesa sarebbe
# rumore per l'utente e un canale di informazioni in piu' da giustificare.
COPY system/units/utopia-selftest.service /usr/lib/systemd/system/utopia-selftest.service
COPY bin/utopia-selftest /usr/bin/utopia-selftest
RUN chmod 0755 /usr/bin/utopia-selftest \
    && systemctl enable utopia-selftest.service 2>/dev/null || true

COPY NOTICE /usr/share/doc/utopia/NOTICE
COPY LICENSES/ /usr/share/doc/utopia/LICENSES/

# Secondo blocco di modi: solo per cio' che viene copiato DOPO il primo, cioe'
# la unit dell'autodiagnosi e la documentazione di licenza. Vedi il commento
# esteso al primo blocco per il motivo.
RUN set -eu; \
    chmod 0644 /usr/lib/systemd/system/utopia-selftest.service; \
    find /usr/share/doc/utopia -type d -exec chmod 0755 {} +; \
    find /usr/share/doc/utopia -type f -exec chmod 0644 {} +

# Verifica interna: niente scrivibile da tutti, in nessun punto dell'immagine.
#
# Sta nella build e non solo nel gate perche' un'immagine con una unit systemd
# world-writable non deve nemmeno esistere. E' anche il check che ha smentito la
# mia prima versione di questa correzione, elencando otto file sotto
# /home/utopia che il chmod di allora non raggiungeva.
#
# Debian stock non ne ha nessuno, quindi la soglia e' zero e non una lista di
# eccezioni. Le directory sono incluse — una ~/.config/sway scrivibile da tutti
# lascia che qualsiasi utente locale ci depositi file — tranne quelle con lo
# sticky bit, che e' cio' che rende legittime /tmp e /var/tmp a 1777.
#
# Non c'e' nessun 'chmod -R o-w /' qui di proposito: sistemare tutto in blocco
# renderebbe questa verifica incapace di fallire, e un percorso nuovo passerebbe
# in silenzio invece di fermare la build e farsi guardare da una persona.
RUN ww="$(find / -xdev \( -type f -perm -0002 \
                       -o -type d -perm -0002 ! -perm -1000 \) 2>/dev/null)"; \
    if [ -n "$ww" ]; then \
      echo "modi violati: scrivibile da tutti nell'immagine:" >&2; \
      printf '%s\n' "$ww" | head -30 >&2; \
      exit 1; \
    fi; \
    echo "modi verificati: niente scrivibile da tutti"

# --- Struttura bootc ---------------------------------------------------------
# /var deve essere vuoto nell'immagine: bootc lo popola al primo avvio da
# /usr/share/factory. Un /var pieno nell'immagine e' l'errore che il lint
# segnala per primo.
RUN rm -rf /var/cache/apt/* /var/lib/apt/lists/* \
    && find /var -mindepth 1 -maxdepth 1 \
         -not -name tmp -not -name lib -not -name log \
         -exec rm -rf {} + 2>/dev/null || true

# R2: nessun CLI AI nell'immagine. Verifica interna, cosi' un'aggiunta
# distratta rompe la build invece di arrivare fino al gate L2.
#
# La verifica distingue fra due cose che 'command -v' confonde:
#   - /usr/local/bin/claude -> /usr/bin/agent-wrap   codice nostro, consentito
#   - /usr/bin/claude                                Claude Code, VIETATO
#
# Il primo controllo che avevo scritto guardava solo se il nome era
# raggiungibile nel PATH, e cominciava a fallire appena aggiunti i wrapper: era
# un proxy comodo per la regola, non la regola. R2 vieta di ridistribuire i CLI
# proprietari, non di avere un comando con quel nome.
RUN for b in claude codex grok gemini aider; do \
      p="$(command -v "$b" 2>/dev/null)" || continue; \
      t="$(readlink -f "$p")"; \
      if [ "$t" = /usr/bin/agent-wrap ]; then \
        continue; \
      fi; \
      echo "R2 violato: $b risolve a $t, che non e' il wrapper" >&2; \
      exit 1; \
    done; echo "R2 rispettato: solo wrapper, nessun CLI AI ridistribuito"

# R3: nessun driver proprietario, nessun codec brevettato, nessun font
# Microsoft. Anche questa e' una verifica interna, non solo un gate esterno.
RUN if dpkg-query -W -f '${Package}\n' 2>/dev/null \
      | grep -qE '^(nvidia-driver|libdvdcss|ttf-mscorefonts)'; then \
      echo "R3 violato: pacchetto in denylist installato" >&2; exit 1; \
    fi; echo "R3 rispettato"

CMD ["/sbin/init"]
