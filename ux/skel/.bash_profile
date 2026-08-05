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

# Solo su tty1, e solo se non c'e' gia' una sessione Wayland o X.
if [ -z "${WAYLAND_DISPLAY:-}" ] && [ -z "${DISPLAY:-}" ] \
   && [ "${XDG_VTNR:-}" = 1 ]; then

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
  fi

  # Il journal della sessione grafica va su file: se sway muore al primo
  # avvio, questo file e' l'unico posto dove si scopre perche'.
  mkdir -p "${XDG_STATE_HOME:-$HOME/.local/state}/utopia"
  exec sway \
    > "${XDG_STATE_HOME:-$HOME/.local/state}/utopia/sway.log" 2>&1
fi
