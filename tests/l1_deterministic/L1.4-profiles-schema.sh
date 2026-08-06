#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
# SPDX-License-Identifier: GPL-3.0-or-later
#
# L1.4  ogni file in profiles/ valida contro tests/golden/profile.schema.json

. "$(dirname "$0")/../lib/common.sh"

SCHEMA="$REPO_ROOT/tests/golden/profile.schema.json"

if ! command -v check-jsonschema >/dev/null 2>&1; then
  bad "check-jsonschema assente: eseguire dentro docker/Dockerfile.build"
  finish
fi

if require_file "$SCHEMA"; then
  shopt -s nullglob
  profiles=("$REPO_ROOT"/profiles/*.yaml "$REPO_ROOT"/profiles/*.yml)
  shopt -u nullglob

  # I tre profili del progetto sono obbligatori: dev, sec, light.
  for want in dev sec light; do
    require_file "$REPO_ROOT/profiles/${want}.yaml"
  done

  if require_glob "profiles/ non contiene profili" "${profiles[@]}"; then
    for p in "${profiles[@]}"; do
      assert_exit_zero "schema ${p#"$REPO_ROOT"/}" \
        check-jsonschema --schemafile "$SCHEMA" "$p"
    done
  fi
fi

finish
