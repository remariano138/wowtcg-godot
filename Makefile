# WoW TCG engine — minimal developer checks (no build system).
# The real validation lives in tools/check_rule_refs.py; this target is a
# convenience wrapper so `make check` fails when the code/rules traceability
# drifts (unknown rule numbers, audit mismatch, implemented-but-unannotated).
.PHONY: check
check:
	python3 tools/check_rule_refs.py check --require-no-gaps
