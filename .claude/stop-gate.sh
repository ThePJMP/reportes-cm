#!/bin/sh
# Hook Stop: el agente no puede terminar si fallan los tests de los pasos ya completados.
# Los tests aún en rojo por diseño (T1–T7) se agregan a .claude/gate.txt al cerrar su paso.
input=$(cat)
# Si ya fue bloqueado una vez en este turno, no insistir (evita un bucle infinito).
case "$input" in *'"stop_hook_active":true'*|*'"stop_hook_active": true'*) exit 0 ;; esac
cd "$(dirname "$0")/.." || exit 0
files=$(grep -v '^#' .claude/gate.txt | grep -v '^$')
[ -z "$files" ] && exit 0
out=$(MIX_ENV=test mix test $files 2>&1) || {
  echo "Gate: fallan tests de pasos ya cerrados. Corrígelos o revierte el paso." >&2
  echo "$out" | tail -40 >&2
  exit 2
}
