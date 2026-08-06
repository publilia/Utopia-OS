# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# shellcheck shell=bash
#
# Misure che questo file deve soddisfare:
#   L3.10  la stringa del prompt contiene il nome del branch git
#   C2     stato git sempre visibile senza digitare comandi
#   C5     densita' informativa leggibile, non affollata

[ -z "${PS1:-}" ] && return

# --- Storia -------------------------------------------------------------------
HISTSIZE=100000
HISTFILESIZE=200000
HISTCONTROL=ignoreboth:erasedups
shopt -s histappend checkwinsize cmdhist

# --- Prompt -------------------------------------------------------------------
#
# Il branch e' nel prompt e non in un comando da digitare: e' l'informazione
# che serve piu' spesso quando piu' agenti lavorano su worktree paralleli, e
# non saperlo e' il modo piu' facile per fare commit sul branch sbagliato.
#
# Implementato senza __git_ps1: quello script non c'e' in tutte le
# installazioni, e una dipendenza in piu' nel prompt e' una dipendenza che puo'
# rompere ogni riga di terminale.

__utopia_git() {
  local b s=''
  b="$(git symbolic-ref --quiet --short HEAD 2>/dev/null)" \
    || b="$(git rev-parse --short HEAD 2>/dev/null)" \
    || return 0
  # Un marcatore, non un elenco: '*' se ci sono modifiche non committate.
  # C5: sapere CHE c'e' qualcosa da guardare basta, il dettaglio e' 'git status'.
  git diff --quiet --ignore-submodules HEAD 2>/dev/null || s='*'
  printf ' (%s%s)' "$b" "$s"
}

# Se il comando ha impiegato molto, dillo. Un agente lanciato in foreground che
# gira per minuti senza segnale fa credere che sia bloccato.
__utopia_timer_start() { __utopia_t0=${__utopia_t0:-$SECONDS}; }
__utopia_timer_stop() {
  local d=$((SECONDS - ${__utopia_t0:-$SECONDS}))
  unset __utopia_t0
  [ "$d" -ge 10 ] && printf ' %ds' "$d"
}
trap '__utopia_timer_start' DEBUG

if [ "${TERM:-dumb}" != dumb ] && [ -z "${NO_COLOR:-}" ]; then
  PS1='\[\033[32m\]\u\[\033[0m\]:\[\033[34m\]\w\[\033[0m\]\[\033[33m\]$(__utopia_git)\[\033[0m\]\[\033[2m\]$(__utopia_timer_stop)\[\033[0m\]\$ '
else
  PS1='\u:\w$(__utopia_git)$(__utopia_timer_stop)\$ '
fi

# --- Alias --------------------------------------------------------------------
alias ls='ls --color=auto --group-directories-first'
alias ll='ls -lh'
alias la='ls -lha'
alias grep='grep --color=auto'

# C4: il percorso di recupero deve essere a portata di mano, non da ricordare.
alias snap='agentctl snapshot .'
alias undo='agentctl rollback .'
alias whatchanged='agentctl diff .'

# --- Reperibilita' ------------------------------------------------------------
# C1: la prima cosa che si vede aprendo un terminale nuovo e' dove si lavora.
export UTOPIA_WORK_ROOT="${UTOPIA_WORK_ROOT:-$HOME/work}"
alias work='cd "$UTOPIA_WORK_ROOT"'

# zoxide preseminato: 'z progetto' salta dove serve senza ricordare il percorso.
command -v zoxide >/dev/null 2>&1 && eval "$(zoxide init bash)"

# --- Primo avvio --------------------------------------------------------------
# Una volta sola, poi resta raggiungibile digitando utopia-welcome.
if command -v utopia-welcome >/dev/null 2>&1; then
  utopia-welcome
fi
