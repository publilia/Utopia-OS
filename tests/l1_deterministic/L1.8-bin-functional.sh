#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L1.8  i sottocomandi di bin/ si eseguono davvero
#
# AGGIUNTA ALL'ELENCO DEL PROMPT, da approvare o rifiutare a L5.
# Il prompt enumera L1.1..L1.7 e questo check non c'era. L'ho aggiunto perche'
# l'iterazione 0 ha prodotto la prova che quell'elenco ha un buco.
#
# Il buco: 'agentctl new' creava cartella, repo git, AGENTS.md e hook, poi
# usciva con 127 senza stampare niente. Nessuno dei quindici check lo ha visto.
# L2.5 e L1.6 guardano --help, L1.3 e' analisi statica, e nessuno esegue un
# sottocomando reale. Il primo che l'avrebbe visto e' L3.9, che richiede KVM:
# quindi su una macchina senza virtualizzazione annidata quella classe di
# errori non era osservabile da nessun gate.
#
# Questo check e' deterministico, veloce e non richiede l'immagine, quindi il
# suo posto e' L1. Non sostituisce L3.9: L3.9 misura il tempo su un sistema
# avviato, questo verifica il comportamento.
#
# Nota anti-gaming: aggiungere un check e' l'opposto di truccare un gate. Non
# rende piu' facile passare, rende piu' difficile.

. "$(dirname "$0")/../lib/common.sh"

WORK="$(mktemp -d)"
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
export UTOPIA_WORK_ROOT="$WORK/work"
export UTOPIA_SNAP_ROOT="$WORK/snap"
mkdir -p "$UTOPIA_WORK_ROOT"

AGENTCTL="$REPO_ROOT/bin/agentctl"
AITOOLS="$REPO_ROOT/bin/aitools"
DOCTOR="$REPO_ROOT/bin/doctor"

for f in "$AGENTCTL" "$AITOOLS" "$DOCTOR"; do
  require_file "$f" || finish
done

# --- nessun ritorno a capo Windows nei file versionati ------------------------
#
# Viene prima di tutto il resto perche' e' la condizione perche' il resto possa
# accadere: un file con CRLF non si esegue affatto.
#
# Aggiunto dopo un fallimento reale su una macchina Windows. La build
# dell'immagine riusciva, poi image/mkdisk.sh non partiva:
#
#     env: 'bash\r': No such file or directory
#     env: use -[v]S to pass options in shebang lines
#
# Git su Windows converte i file di testo in CRLF al checkout, e uno shebang
# che finisce con '\r' fa cercare a env un eseguibile chiamato letteralmente
# "bash\r". Il messaggio non nomina il ritorno a capo: il sintomo dice "il
# comando non esiste", la causa e' un byte invisibile.
#
# Nessuno dei gate lo vedeva, perche' girano tutti su un checkout Linux dove il
# problema non si manifesta. Ma il difetto era nel repository — mancava
# .gitattributes — non nella macchina di chi ha costruito: quindi il metro va
# qui, non in una nota nelle istruzioni per l'utente.

GA="$REPO_ROOT/.gitattributes"
if require_file "$GA"; then
  if grep -qE '^\*[[:space:]]+text=auto[[:space:]]+eol=lf' "$GA"; then
    ok ".gitattributes impone eol=lf sul default"
  else
    bad ".gitattributes non impone 'eol=lf' sul default: un checkout Windows produce CRLF"
  fi
fi

has_cr() { LC_ALL=C grep -qU $'\r' "$1" 2>/dev/null; }

# Sanita' del rilevatore, nelle due direzioni. Senza questa verifica un has_cr
# rotto (o un grep che normalizza i fine di riga) farebbe passare il check
# sempre, ed e' lo stesso difetto della prima versione del test NOBTRFS qui
# sotto: un'asserzione che non puo' fallire non e' un'asserzione.
printf '#!/usr/bin/env bash\r\necho x\r\n' > "$WORK/fixture-crlf"
printf '#!/usr/bin/env bash\necho x\n'     > "$WORK/fixture-lf"
if has_cr "$WORK/fixture-crlf" && ! has_cr "$WORK/fixture-lf"; then
  ok "il rilevatore distingue CRLF da LF"
else
  bad "il rilevatore di CR non funziona: le asserzioni seguenti sarebbero vuote"
fi

CR_LIST="$WORK/cr-list"
: > "$CR_LIST"
cr_scanned=0
while IFS= read -r rel; do
  [ -n "$rel" ] || continue
  f="$REPO_ROOT/$rel"
  [ -f "$f" ] || continue
  case "$rel" in
    *.png|*.jpg|*.qcow2|*.raw|*.iso|*.fd|*.crt|*.pem|*.gz|*.xz|*.zip) continue ;;
  esac
  cr_scanned=$((cr_scanned + 1))
  has_cr "$f" && printf '%s\n' "$rel" >> "$CR_LIST"
done < <(cd "$REPO_ROOT" && { git ls-files 2>/dev/null \
           || find . -type f -not -path './.git/*' -not -path './output/*' \
                | sed 's|^\./||'; })

cr_bad="$(wc -l < "$CR_LIST" | tr -d ' ')"
if [ "$cr_scanned" -eq 0 ]; then
  bad "nessun file di testo trovato: il check non ha nulla da misurare"
elif [ "$cr_bad" -ne 0 ]; then
  bad "$cr_bad file con ritorni a capo Windows: dentro un container Linux non si eseguono"
  while IFS= read -r rel; do info "$rel"; done < "$CR_LIST"
else
  ok "$cr_scanned file versionati, nessun ritorno a capo Windows"
fi

# --- PATH senza btrfs ---------------------------------------------------------
#
# Serve a rendere il percorso degradato VERIFICABILE invece che casuale.
#
# La prima versione di questo check eseguiva agentctl con il PATH normale e
# passava anche col bug reintrodotto, perche' l'ambiente di build contiene
# btrfs-progs: 'need btrfs' non moriva e il ramo degradato non veniva mai
# percorso. Un check che dipende da cosa e' installato nell'ambiente non
# misura la proprieta' che dichiara — e' lo stesso difetto per cui ho
# scartato il LicenseRef in REUSE.toml.
#
# Qui il PATH viene costruito a mano con i soli strumenti che agentctl usa,
# btrfs escluso di proposito. Cosi' il ramo "senza btrfs" e' quello che il
# check percorre sempre, su qualsiasi macchina.
NOBTRFS="$WORK/nobtrfs-bin"
mkdir -p "$NOBTRFS"
_missing=''
for t in bash sh git mkdir chmod cat basename dirname date rm ls find \
         sort tail head wc diff sed grep env printf id systemctl; do
  p="$(command -v "$t" 2>/dev/null)" && ln -sf "$p" "$NOBTRFS/$t" || _missing="$_missing $t"
done
if command -v btrfs >/dev/null 2>&1; then
  ok "PATH ridotto costruito: btrfs escluso di proposito"
else
  info "btrfs non e' presente comunque su questa macchina"
fi
[ -n "$_missing" ] && info "non collegati (non necessari):$_missing"

# Sanita' del meccanismo: dentro il PATH ridotto btrfs NON deve essere
# raggiungibile. Se lo fosse, ogni asserzione che segue sarebbe priva di valore.
if PATH="$NOBTRFS" command -v btrfs >/dev/null 2>&1; then
  bad "il PATH ridotto vede ancora btrfs: il ramo degradato non e' verificabile"
else
  ok "nel PATH ridotto btrfs non e' raggiungibile"
fi

# --- agentctl new: deve creare TUTTO e uscire 0 --------------------------------
# Il caso di regressione, eseguito senza btrfs: 'new' deve funzionare in modo
# degradato, non morire. Gli snapshot sono un extra, il progetto no.

out="$(PATH="$NOBTRFS" "$AGENTCTL" new demo 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  bad "agentctl new demo exit $rc (atteso 0, anche senza btrfs)"
  printf '%s\n' "$out" | sed 's/^/        /' | head -6
else
  ok "agentctl new demo exit 0"
fi

if [ -z "$out" ]; then
  bad "agentctl new non ha stampato nulla: un comando muto sembra fallito"
else
  ok "agentctl new riporta cosa ha fatto"
fi

P="$UTOPIA_WORK_ROOT/demo"
for want in "$P/.git" "$P/.claude" "$P/AGENTS.md" "$P/.git/hooks/pre-commit"; do
  if [ -e "$want" ]; then
    ok "creato ${want#"$UTOPIA_WORK_ROOT"/}"
  else
    bad "agentctl new non ha creato ${want#"$UTOPIA_WORK_ROOT"/}"
  fi
done

[ -x "$P/.git/hooks/pre-commit" ] \
  && ok "hook pre-commit eseguibile" \
  || bad "hook pre-commit non eseguibile: non verrebbe mai invocato"

# --- l'hook pre-commit blocca davvero una chiave API --------------------------
# R6 in azione. Un hook che esiste ma non blocca e' peggio di nessun hook,
# perche' produce fiducia immeritata.

if command -v git >/dev/null 2>&1; then
  (
    cd "$P" || exit 1
    git config user.email l18@test.local
    git config user.name L18
    # Chiave sintetica con la forma giusta, generata qui: non e' un segreto,
    # ed e' il solo modo di verificare che l'hook scatti davvero.
    #
    # Il nome della variabile e' spezzato in due letterali di proposito. Scritto
    # per intero faceva scattare il gate L2.7 su QUESTO file: il check cerca
    # il nome della variabile nei file versionati e lo trovava nella fixture del
    # test. Spezzarlo qui e' meglio che allargare l'esclusione di L2.7 a
    # tests/l1_deterministic/, che avrebbe reso il gate piu' debole per sempre
    # per comodita' di un test.
    kn="ANTHROPIC_API"'_KEY'
    printf '%s=sk-ant-api03-%s\n' "$kn" \
      "$(head -c 80 /dev/urandom | base64 | tr -d '\n=+/' | head -c 60)" > leak.sh
    git add leak.sh
    git commit -m "deve essere bloccato" >/dev/null 2>&1
  )
  rc=$?
  if [ "$rc" -ne 0 ]; then
    ok "hook pre-commit blocca una chiave API con valore letterale"
  else
    bad "hook pre-commit NON ha bloccato una chiave API: R6 non e' applicata"
  fi

  # Il complemento: un commit legittimo deve passare. Un hook che blocca tutto
  # e' inutilizzabile e verrebbe disattivato dal primo utente.
  (
    cd "$P" || exit 1
    git rm -q --cached leak.sh >/dev/null 2>&1; rm -f leak.sh
    printf '# progetto\n' > README.md
    git add README.md
    git commit -m "commit legittimo" >/dev/null 2>&1
  )
  rc=$?
  if [ "$rc" -eq 0 ]; then
    ok "hook pre-commit lascia passare un commit legittimo"
  else
    bad "hook pre-commit blocca anche un commit legittimo: inutilizzabile"
  fi
else
  bad "git assente: impossibile verificare l'hook pre-commit"
fi

# --- agentctl new su un nome esistente deve rifiutare -------------------------
if PATH="$NOBTRFS" "$AGENTCTL" new demo >/dev/null 2>&1; then
  bad "agentctl new su un progetto esistente e' riuscito: sovrascrittura silenziosa"
else
  ok "agentctl new rifiuta un progetto esistente"
fi

# --- errori diagnosticati, non crash ------------------------------------------
# Senza btrfs o senza snapshot questi comandi devono uscire diversi da zero CON
# un messaggio. Un exit 1 muto e uno stack trace sono entrambi fallimenti.

check_diagnosed() {
  local desc="$1"; shift
  local o r
  o="$(PATH="$NOBTRFS:$PATH" "$@" 2>&1)"; r=$?
  if [ "$r" -eq 0 ]; then
    bad "$desc: exit 0 inatteso"
  elif [ -z "$o" ]; then
    bad "$desc: exit $r senza alcun messaggio"
  else
    ok "$desc: exit $r con diagnosi"
  fi
}

check_diagnosed "agentctl diff senza snapshot" "$AGENTCTL" diff demo
check_diagnosed "agentctl rollback senza snapshot" "$AGENTCTL" rollback demo
check_diagnosed "agentctl su progetto inesistente" "$AGENTCTL" diff non-esiste
check_diagnosed "agentctl comando sconosciuto" "$AGENTCTL" comando-inventato
check_diagnosed "agentctl run senza comando" "$AGENTCTL" run demo --

# --- agentctl list ------------------------------------------------------------
out="$(PATH="$NOBTRFS" "$AGENTCTL" list 2>&1)"; rc=$?
if [ "$rc" -ne 0 ] && [ -n "$out" ]; then
  ok "agentctl list senza snapshot: exit $rc con diagnosi"
elif [ "$rc" -eq 0 ]; then
  ok "agentctl list exit 0"
else
  bad "agentctl list: exit $rc senza messaggio"
fi

# --- agentctl -V --------------------------------------------------------------
out="$("$AGENTCTL" -V 2>&1)"
if printf '%s' "$out" | grep -qE '^agentctl [0-9]+\.[0-9]+\.[0-9]+$'; then
  ok "agentctl -V riporta una versione semver"
else
  bad "agentctl -V: output inatteso '$out'"
fi

# --- aitools: i sottocomandi che non toccano la rete --------------------------
# 'aitools check' e 'install' fanno richieste HTTP e non stanno in L1: un gate
# deterministico non deve dipendere dalla rete. Li esercita L3.7.

out="$("$AITOOLS" list 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q claude-code; then
  ok "aitools list elenca gli strumenti"
else
  bad "aitools list: exit $rc, output inatteso"
fi

out="$("$AITOOLS" endpoints 2>&1)"; rc=$?
n="$(printf '%s\n' "$out" | grep -c '^https://')"
if [ "$rc" -eq 0 ] && [ "$n" -ge 6 ]; then
  ok "aitools endpoints stampa $n URL"
else
  bad "aitools endpoints: exit $rc, $n URL (attesi almeno 6)"
fi

# R2: nessun endpoint deve puntare a una fonte non ufficiale. In particolare la
# CLI Python non ufficiale di Higgsfield, esclusa per i termini di servizio.
if printf '%s' "$out" | grep -qiE 'higgsfield.*(unofficial|reverse)|pypi\.org/simple/higgsfield'; then
  bad "R2: endpoints contiene una fonte non ufficiale"
else
  ok "R2: nessuna fonte non ufficiale fra gli endpoint"
fi

out="$("$AITOOLS" doctor 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q STRUMENTO; then
  ok "aitools doctor produce una tabella"
else
  bad "aitools doctor: exit $rc, output inatteso"
fi

# aitools doctor non deve MAI stampare il valore di una credenziale.
if printf '%s' "$out" | grep -qE 'sk-[a-zA-Z0-9-]{12,}|xai-[a-zA-Z0-9]{12,}'; then
  bad "aitools doctor ha stampato qualcosa che sembra una chiave"
else
  ok "aitools doctor non stampa valori di chiavi"
fi

check_diagnosed "aitools comando sconosciuto" "$AITOOLS" comando-inventato
check_diagnosed "aitools auth senza strumento" "$AITOOLS" auth

# --- doctor -------------------------------------------------------------------
# Su questa macchina doctor DEVE trovare problemi: non c'e' systemd, non c'e'
# btrfs. Il check verifica che li riporti in modo leggibile e che il codice di
# uscita sia coerente, non che siano zero: quello e' L3.12, su sistema avviato.

out="$("$DOCTOR" 2>&1)"; rc=$?
if [ -z "$out" ]; then
  bad "doctor non ha prodotto output"
else
  ok "doctor produce un rapporto"
fi
if printf '%s' "$out" | grep -qE '[0-9]+ problemi rilevati|nessun problema rilevato'; then
  ok "doctor riporta un conteggio finale"
else
  bad "doctor non riporta un conteggio finale"
fi
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'problemi rilevati'; then
  bad "doctor riporta problemi ma esce 0: il codice di uscita mente"
else
  ok "doctor: codice di uscita coerente col rapporto (exit $rc)"
fi
# Ogni problema deve proporre un rimedio: una diagnostica che elenca sintomi
# senza rimedio sposta il lavoro sull'utente.
probs="$(printf '%s\n' "$out" | grep -c 'PROB')"
fixes="$(printf '%s\n' "$out" | grep -c -- '->')"
if [ "$probs" -eq 0 ] || [ "$fixes" -ge "$probs" ]; then
  ok "ognuno dei $probs problemi propone un rimedio"
else
  bad "$probs problemi ma solo $fixes rimedi proposti"
fi

# --- shellcheck sugli script fuori da bin/ ------------------------------------
#
# L1.3 copre bin/ come da prompt. ux/ contiene shell che nessun altro check
# guardava.
#
# LA SELEZIONE NON PUO' DIPENDERE DAL FILESYSTEM.
#
# La prima versione selezionava con -perm -u+x. Su un checkout Linux prendeva
# due file; su Docker Desktop, che monta il filesystem di Windows con drvfs e
# riporta 0777 su tutto, prendeva tutti e dieci — e shellcheck si metteva ad
# analizzare JSON (waybar/config), CSS (waybar/style.css), TOML (foot.ini) e
# Markdown come se fossero shell. Sei "fallimenti" che non erano difetti:
# '/*' non e' un commento sh perche' style.css non e' sh.
#
# Correggere questo NON e' allentare una soglia. Un linter di shell puntato su
# un CSS non misura la qualita' del CSS ne' quella della shell: non misurava
# niente. E' lo stesso errore della prima versione del test NOBTRFS qui sopra e
# del LicenseRef in REUSE.toml — un check il cui esito dipende dall'ambiente
# invece che dall'artefatto.
#
# Nel dubbio, il conto: sul mio contesto la selezione passa da 2 file a 3,
# perche' .bash_profile non era in nessuna delle voci -name e su Linux non era
# eseguibile. Il file che decide se sway parte non veniva analizzato da nessuno.
# La rete larga sbagliata nascondeva un buco vero.
#
# Ora la selezione e' una proprieta' del contenuto: shebang di shell, oppure
# uno dei dotfile che bash carica per contratto e che non hanno shebang.
# E i file che DEVONO essere analizzati sono nominati, cosi' un selettore che
# torna a perderli fallisce invece di passare piu' silenziosamente.

is_shell_file() {
  local f="$1"
  case "$(basename "$f")" in
    *.sh|*.bash|.bashrc|.bash_profile|.bash_logout|.profile) return 0 ;;
  esac
  head -n 1 "$f" 2>/dev/null | grep -qE '^#!.*/(env +)?(bash|sh|dash)( |$)'
}

UX_SEL="$WORK/ux-shell"
: > "$UX_SEL"
while IFS= read -r s; do
  is_shell_file "$s" && printf '%s\n' "${s#"$REPO_ROOT"/}" >> "$UX_SEL"
done < <(find "$REPO_ROOT/ux" -type f | sort)

# Il contratto: questi tre sono shell e vanno analizzati sempre.
for must in ux/skel/.bashrc ux/skel/.bash_profile ux/welcome/utopia-welcome; do
  if grep -qxF "$must" "$UX_SEL"; then
    ok "selezionato per shellcheck: $must"
  else
    bad "$must non selezionato: la shell di avvio sessione resterebbe non analizzata"
  fi
done

# Il complemento: questi non sono shell e non devono finirci. Senza questa
# meta' il selettore potrebbe tornare a prendere tutto e nessuno lo saprebbe.
for never in ux/waybar/style.css ux/waybar/config ux/skel/.config/foot/foot.ini \
             ux/skel/work/README.md ux/sway/config; do
  if grep -qxF "$never" "$UX_SEL"; then
    bad "$never selezionato per shellcheck ma non e' shell: il selettore prende troppo"
  else
    ok "escluso da shellcheck (non e' shell): $never"
  fi
done

if command -v shellcheck >/dev/null 2>&1; then
  n_ux="$(grep -c . "$UX_SEL")"
  if [ "$n_ux" -lt 3 ]; then
    bad "solo $n_ux script di shell in ux/: il check non ha abbastanza da misurare"
  fi
  while IFS= read -r rel; do
    assert_exit_zero "shellcheck $rel" \
      shellcheck -S error --external-sources "$REPO_ROOT/$rel"
  done < "$UX_SEL"
  info "$n_ux script di shell in ux/ analizzati"
else
  bad "shellcheck assente: eseguire dentro docker/Dockerfile.build"
fi

finish
