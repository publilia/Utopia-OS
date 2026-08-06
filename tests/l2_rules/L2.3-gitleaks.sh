#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L2.3  gitleaks detect exit 0   (applica R6)

. "$(dirname "$0")/../lib/common.sh"

if ! command -v gitleaks >/dev/null 2>&1; then
  bad "gitleaks assente: eseguire dentro docker/Dockerfile.build"
  finish
fi

if [ ! -d "$REPO_ROOT/.git" ]; then
  bad "$REPO_ROOT non e' un repo git: gitleaks detect non ha storia da scandire"
  finish
fi

# --redact: il report non deve mai contenere il valore del segreto trovato.
#
# --config restringe il PERIMETRO, non le regole: .gitleaks.toml esclude
# output/, dove mkdisk.sh deposita un qcow2 che contiene un intero filesystem
# Debian. Gitleaks lo esaminava byte per byte e trovava corrispondenze dentro
# binari e chiavi host generate al primo avvio — artefatti di build, non
# segreti del progetto, e mai versionati. Tutti i file versionati restano nel
# perimetro, ed e' su quelli che R6 si applica.
CONF="$REPO_ROOT/.gitleaks.toml"
CONF_ARG=()
[ -f "$CONF" ] && CONF_ARG=(--config "$CONF")

assert_exit_zero "gitleaks detect (storia git)" \
  gitleaks detect --source "$REPO_ROOT" --redact --no-banner \
    ${CONF_ARG[@]+"${CONF_ARG[@]}"}

assert_exit_zero "gitleaks detect (albero di lavoro)" \
  gitleaks detect --source "$REPO_ROOT" --redact --no-banner --no-git \
    ${CONF_ARG[@]+"${CONF_ARG[@]}"}

finish
