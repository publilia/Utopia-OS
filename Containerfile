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

COPY bin/agentctl bin/aitools bin/doctor /usr/bin/
COPY ux/welcome/utopia-welcome /usr/bin/utopia-welcome
RUN chmod 0755 /usr/bin/agentctl /usr/bin/aitools /usr/bin/doctor \
                /usr/bin/utopia-welcome

# --- Esperienza di primo avvio ----------------------------------------------

COPY ux/skel/ /etc/skel/
COPY ux/xdg/user-dirs.defaults /etc/xdg/user-dirs.defaults

# Reperibilita': la convenzione ~/work/<progetto> deve essere ovvia senza
# leggere documentazione (criterio C1 del rubric L4, misura L3.8).
RUN mkdir -p /etc/skel/work

COPY NOTICE /usr/share/doc/utopia/NOTICE
COPY LICENSES/ /usr/share/doc/utopia/LICENSES/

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
RUN for b in claude codex grok gemini aider; do \
      if command -v "$b" >/dev/null 2>&1; then \
        echo "R2 violato: $b e' presente nell'immagine" >&2; exit 1; \
      fi; \
    done; echo "R2 rispettato: nessun CLI AI nell'immagine"

# R3: nessun driver proprietario, nessun codec brevettato, nessun font
# Microsoft. Anche questa e' una verifica interna, non solo un gate esterno.
RUN if dpkg-query -W -f '${Package}\n' 2>/dev/null \
      | grep -qE '^(nvidia-driver|libdvdcss|ttf-mscorefonts)'; then \
      echo "R3 violato: pacchetto in denylist installato" >&2; exit 1; \
    fi; echo "R3 rispettato"

CMD ["/sbin/init"]
