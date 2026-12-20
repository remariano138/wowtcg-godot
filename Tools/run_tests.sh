#!/usr/bin/env bash
# Lance les suites de tests headless.
# Godot est cherché dans cet ordre : variable d'environnement GODOT, puis `godot` dans le PATH.
# Usage : tools/run_tests.sh [filtre]
root="$(cd "$(dirname "$0")/.." && pwd)"
godot="${GODOT:-$(command -v godot)}"
if [ -z "$godot" ]; then
  echo "Godot introuvable. Definir GODOT, par ex. : export GODOT=/chemin/vers/godot"
  exit 2
fi

failed=()
for s in "$root"/game_logic/tests/test_*"${1:-}"*.tscn; do
  name="$(basename "$s")"
  out="$("$godot" --headless --path "$root" "res://game_logic/tests/$name" 2>&1)"
  code=$?
  printf '%-24s %s\n' "${name%.tscn}" "$(grep -E '^=== .*passed' <<<"$out" | tail -1)"
  if [ $code -ne 0 ]; then failed+=("${name%.tscn}"); grep -E "^\s*FAIL" <<<"$out"; fi
done
[ ${#failed[@]} -gt 0 ] && { echo "ECHEC : ${failed[*]}"; exit 1; }
echo "Toutes les suites passent."
