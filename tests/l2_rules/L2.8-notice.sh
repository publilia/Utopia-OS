#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L2.8  NOTICE contiene la formula di non affiliazione a Debian
#
# Applica R4 (uso nominativo di Debian, nessun marchio nel branding) e R7
# (disambiguazione dagli altri progetti chiamati Utopia).

. "$(dirname "$0")/../lib/common.sh"

NOTICE="$REPO_ROOT/NOTICE"

# Frasi obbligatorie. Il confronto ignora la larghezza degli spazi e le
# interruzioni di riga: conta il testo, non l'impaginazione.
require_phrase() {
  local desc="$1" needle="$2" haystack="$3"
  if printf '%s' "$haystack" | grep -qiF -- "$needle"; then
    ok "$desc"
  else
    bad "$desc — frase assente: \"$needle\""
  fi
}

if require_file "$NOTICE"; then
  flat="$(tr '\n' ' ' < "$NOTICE" | tr -s ' ')"

  require_phrase "R4: dichiarazione 'basato su Debian'" \
    "Basato su Debian" "$flat"
  require_phrase "R4: dichiarazione di non affiliazione a Debian" \
    "Non affiliato ne' approvato dal progetto Debian" "$flat"
  require_phrase "R4: attribuzione del marchio DEBIAN a SPI" \
    "marchio registrato di Software in the Public Interest" "$flat"
  require_phrase "R7: disambiguazione dagli altri progetti Utopia" \
    "Non affiliato a utopia-os.org, a Utopia p2p ne' a Utopia Project" "$flat"
  require_phrase "attribuzione del copyright" \
    "Alessandro Ruggiero" "$flat"

  # R7 chiede la nota di disambiguazione anche nel README, che e' il file
  # che un utente legge davvero.
  if require_file "$REPO_ROOT/README.md"; then
    rflat="$(tr '\n' ' ' < "$REPO_ROOT/README.md" | tr -s ' ')"
    require_phrase "R7: README contiene la disambiguazione" \
      "utopia-os.org" "$rflat"
    require_phrase "R4: README contiene la nota Debian" \
      "Non affiliato" "$rflat"
  fi
fi

finish
