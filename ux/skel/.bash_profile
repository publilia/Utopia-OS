# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# shellcheck shell=bash
#
# Avvia la sessione grafica al login su tty1.
#
# Perche' qui e non con un display manager: greetd o sddm aggiungono un
# servizio, un tema e una schermata di login a una macchina che fa autologin.
# Su un sistema personale di sviluppo sarebbero tre pezzi in piu' da mantenere
# per mostrare un passaggio che nessuno legge. Se in futuro serve il login
# multiutente, un display manager diventa la scelta giusta.

[ -f ~/.bashrc ] && . ~/.bashrc

UTOPIA_STATE="${XDG_STATE_HOME:-$HOME/.local/state}/utopia"
mkdir -p "$UTOPIA_STATE" 2>/dev/null

# --- La decisione viene registrata sempre, presa o non presa -----------------
#
# La versione precedente valutava tre condizioni e, se una era falsa, non
# lasciava traccia. Al primo avvio reale sway non partiva e non c'era modo di
# sapere QUALE dei tre termini fosse falso: la mia ipotesi era XDG_VTNR vuota,
# ma era un'ipotesi, e un ramo che si salta in silenzio non permette di
# distinguere un'ipotesi da una diagnosi.
#
# E' la stessa classe di difetto per cui agentctl new usciva 127 senza stampare
# niente, e per cui un 2>/dev/null di troppo ha nascosto la causa vera quattro
# volte in questo progetto. Qui il costo di scrivere due righe di stato e'
# nullo, e il valore e' che il prossimo avvio risponde invece di far congetturare.
UTOPIA_TTY="$(tty 2>/dev/null)" || UTOPIA_TTY=sconosciuto

{
  # boot_id per primo: identifica l'avvio a cui questo file si riferisce.
  #
  # Senza di esso un sessione.log rimasto da un avvio precedente e' identico a
  # uno appena scritto. Su un disco riusato l'autodiagnosi lo trovava, credeva
  # che la sessione fosse gia' decisa e smetteva di attendere dopo 0 secondi,
  # riportando "sway NON in esecuzione" su un sistema che stava ancora facendo
  # il login. Un dato vecchio indistinguibile da uno nuovo e' peggio di un dato
  # assente, perche' il secondo almeno si nota.
  printf 'boot_id=%s\n' "$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
  printf 'tty=%s\n'              "$UTOPIA_TTY"
  printf 'XDG_VTNR=%s\n'         "${XDG_VTNR:-(non impostata)}"
  printf 'XDG_SESSION_ID=%s\n'   "${XDG_SESSION_ID:-(non impostata)}"
  printf 'XDG_SESSION_TYPE=%s\n' "${XDG_SESSION_TYPE:-(non impostata)}"
  printf 'WAYLAND_DISPLAY=%s\n'  "${WAYLAND_DISPLAY:-(vuota)}"
  printf 'DISPLAY=%s\n'          "${DISPLAY:-(vuota)}"
  printf 'dev_dri=%s\n' "$(ls /dev/dri 2>/dev/null | tr '\n' ' ')"
} > "$UTOPIA_STATE/sessione.log" 2>/dev/null

# --- Sono sulla console fisica principale? -----------------------------------
#
# La domanda vera e' quella, e la risposta diretta e' il nome del terminale.
#
# XDG_VTNR e' un proxy: la imposta pam_systemd, quindi vale solo se logind ha
# registrato la sessione. Se non lo ha fatto la variabile resta vuota, e la
# condizione precedente era falsa per un motivo che non ha niente a che vedere
# con la domanda. Ora il test primario e' il tty e XDG_VTNR e' l'alternativa,
# non il contrario.
UTOPIA_ON_CONSOLE=0
case "$UTOPIA_TTY" in
  /dev/tty1) UTOPIA_ON_CONSOLE=1 ;;
esac
[ "${XDG_VTNR:-}" = 1 ] && UTOPIA_ON_CONSOLE=1

if [ -n "${WAYLAND_DISPLAY:-}" ] || [ -n "${DISPLAY:-}" ]; then
  printf 'decisione=salto motivo=sessione_grafica_gia_presente\n' \
    >> "$UTOPIA_STATE/sessione.log" 2>/dev/null

elif [ "$UTOPIA_ON_CONSOLE" != 1 ]; then
  printf 'decisione=salto motivo=non_sulla_console tty=%s\n' "$UTOPIA_TTY" \
    >> "$UTOPIA_STATE/sessione.log" 2>/dev/null

else
  printf 'decisione=avvio_sway\n' >> "$UTOPIA_STATE/sessione.log" 2>/dev/null

  # Variabili che i toolkit leggono per usare Wayland invece di XWayland.
  export XDG_CURRENT_DESKTOP=sway
  export XDG_SESSION_TYPE=wayland
  export QT_QPA_PLATFORM=wayland
  export MOZ_ENABLE_WAYLAND=1
  export _JAVA_AWT_WM_NONREPARENTING=1

  # In una macchina virtuale senza accelerazione il rendering GL fallisce e
  # sway non parte affatto. WLR_RENDERER=pixman usa il rendering software:
  # lento ma funzionante, ed e' la differenza fra un sistema che si avvia e
  # uno schermo nero.
  if [ ! -e /dev/dri/renderD128 ]; then
    export WLR_RENDERER=pixman
    export WLR_NO_HARDWARE_CURSORS=1
    printf 'renderer=pixman motivo=nessun_renderD128\n' \
      >> "$UTOPIA_STATE/sessione.log" 2>/dev/null
  fi

  # Non piu' 'exec': se sway muore, con exec la shell non esiste piu', il login
  # ricomincia e l'utente vede un ciclo senza spiegazione. Cosi' invece il
  # motivo finisce sullo schermo e resta una shell da cui lavorare.
  printf 'Avvio della sessione grafica. Log: %s/sway.log\n' "$UTOPIA_STATE"
  sway > "$UTOPIA_STATE/sway.log" 2>&1
  UTOPIA_RC=$?

  if [ "$UTOPIA_RC" -ne 0 ]; then
    printf '\nsway ha terminato con codice %s. Ultime righe del suo log:\n\n' \
      "$UTOPIA_RC"
    tail -n 15 "$UTOPIA_STATE/sway.log" 2>/dev/null | sed 's/^/    /'
    printf '\nQuesta e una shell di testo, il sistema funziona.\n'
    printf 'Comandi utili: sway (riprova), doctor (diagnosi), cat %s/sessione.log\n\n' \
      "$UTOPIA_STATE"
    printf 'rc_sway=%s\n' "$UTOPIA_RC" >> "$UTOPIA_STATE/sessione.log" 2>/dev/null
  fi
fi
