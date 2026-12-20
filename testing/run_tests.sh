#!/usr/bin/env bash
#
# run_tests.sh — run the WoW TCG headless test suites with Godot 4.x.
#
# Locates Godot ($GODOT env var, binary on PATH, or the org.godotengine.Godot flatpak), then
# runs every headless test suite and reports a per-suite PASS/FAIL summary.
# Exits non-zero if any suite fails/crashes, so it is usable both locally and
# as a CI entry point.
#
# Usage:
#   testing/run_tests.sh                 # run every suite
#   testing/run_tests.sh test_stack      # run a named subset
#   testing/run_tests.sh --stop          # stop at the first failing suite
#
# Exit status: 0 if every suite passed, 1 otherwise.

set -u

# Root of the Godot project (parent of testing/).
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR" || exit 1

# ---------------------------------------------------------------- Godot lookup
GODOT_BIN=""
if [ -n "${GODOT:-}" ]; then
	GODOT_BIN="$GODOT"
elif command -v godot >/dev/null 2>&1; then
	GODOT_BIN="$(command -v godot)"
elif command -v godot4 >/dev/null 2>&1; then
	GODOT_BIN="$(command -v godot4)"
elif command -v flatpak >/dev/null 2>&1 \
		&& flatpak list --app --columns=application 2>/dev/null | grep -qx "org.godotengine.Godot"; then
	GODOT_BIN="flatpak run org.godotengine.Godot"
else
	echo "run_tests: error: no Godot found (install 'godot' on PATH or the Godot flatpak)" >&2
	exit 1
fi
echo "run_tests: using Godot via: $GODOT_BIN"

# Refresh the global class cache. .godot/ is git-ignored, so a fresh clone has
# an empty global_script_class_cache.cfg and class_name resolution fails
# ("Identifier X not declared in the current scope") unless we import once.
# shellcheck disable=SC2086
$GODOT_BIN --headless --path . --import >/dev/null 2>&1 || {
	echo "run_tests: error: Godot --import failed (broken scripts/imports?)" >&2
	exit 1
}
echo "run_tests: class cache refreshed (--import)"

# ------------------------------------------------------------------ suite map
declare -A SUITES
SUITES[test_stack]="res://testing/headless/test_stack.tscn"
SUITES[test_primitives]="res://testing/headless/test_primitives.tscn"
SUITES[test_deck_manager]="res://testing/headless/test_deck_manager.tscn"
SUITES[test_scenarios]="res://testing/headless/test_scenarios.tscn"
# SceneTree script (runs 40 full AI-vs-AI games, detects stalls) — via -s.
SUITES[sim_ai_vs_ai]="res://testing/headless/sim_ai_vs_ai.gd"

# ------------------------------------------------------------------- arguments
STOP_ON_FAIL=false
SUITES_TO_RUN=()
for arg in "$@"; do
	case "$arg" in
		--stop)        STOP_ON_FAIL=true ;;
		-h|--help)     sed -n '1,14p' "$0"; exit 0 ;;
		*)             SUITES_TO_RUN+=("$arg") ;;
	esac
done
if [ "${#SUITES_TO_RUN[@]}" -eq 0 ]; then
	SUITES_TO_RUN=("${!SUITES[@]}")
fi

# ------------------------------------------------------------------------ run
LOG_DIR="/tmp/opencode/wowtcg-tests"
mkdir -p "$LOG_DIR"

fails=0
ran=0
for name in "${SUITES_TO_RUN[@]}"; do
	target="${SUITES[$name]:-}"
	if [ -z "$target" ]; then
		echo "run_tests: unknown suite '$name' (known: ${!SUITES[*]})" >&2
		fails=$((fails + 1))
		continue
	fi
	ran=$((ran + 1))

	echo "run_tests: running [$name] -> $target"
	log="$LOG_DIR/$name.log"
	if [ "$name" = "sim_ai_vs_ai" ]; then
		# shellcheck disable=SC2086
		$GODOT_BIN --headless --path . -s "$target" >"$log" 2>&1
	else
		# shellcheck disable=SC2086
		$GODOT_BIN --headless --path . "$target" >"$log" 2>&1
	fi
	code=$?

	# Belt and suspenders: a few harnesses still exit 0 on failure (quit()
	# without an argument), so treat any FAIL / STALL / negative summary line
	# as a failure too.
	if [ "$code" -ne 0 ] || grep -Eqi "FAIL  |SOME TESTS FAILED|STALL in game" "$log"; then
		echo "run_tests: FAIL [$name] (exit=$code) — log: $log"
		grep -Eim1 "FAIL  |SOME TESTS FAILED|STALL in game" "$log"
		fails=$((fails + 1))
	else
		line=$(grep -Eim1 "=== Results|=== Ran|ALL TESTS PASSED" "$log")
		echo "run_tests: PASS [$name] (exit=$code)${line:+ — $line}"
	fi

	if [ "$STOP_ON_FAIL" = true ] && [ "$fails" -gt 0 ]; then
		break
	fi
done

echo "run_tests: $((ran - fails))/$ran suites passed"
[ "$fails" -gt 0 ] && exit 1
exit 0
