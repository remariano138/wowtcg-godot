class_name Palette
extends RefCounted

# The UI's recurring colours, named by what they MEAN (issue #3). Before this
# file the same literal was retyped up to seventeen times across the playtest,
# the renderer and the input router, and nothing said whether two equal
# literals meant the same thing — changing "the legal-play green" was a hunt.
#
# One rule: a constant here is a MEANING. Two meanings that happen to share a
# value today (the combat outline and the damage number) get two names, so one
# can change without dragging the other along. A colour used once, for one
# purpose, stays where it is used.
#
# Panel and badge STYLES (backgrounds, borders, corners) live in the theme
# instead — renderer/ui_theme.tres — where Godot applies them by type.


# ── Card outlines (board highlights) ──────────────────────────────────────────
const HIGHLIGHT_LEGAL     := Color(0.2, 1.0, 0.3)     # green — can be played / picked
const HIGHLIGHT_MANDATORY := Color(1.0, 0.25, 0.25)   # red — a pick the player owes
const HIGHLIGHT_SELECTED  := Color(0.35, 0.6, 1.0)    # blue — picked in a multi-pick
const COMBAT_OUTLINE      := Color(1.0, 0.2, 0.2)     # red — attacker and defender

# ── Seats ─────────────────────────────────────────────────────────────────────
const SEAT_P1 := Color(0.25, 0.45, 0.75)   # blue — p1's zones, frames, card backs
const SEAT_P2 := Color(0.5, 0.25, 0.25)    # dark red — p2's

# ── Text ──────────────────────────────────────────────────────────────────────
const TITLE          := Color(0.9, 0.85, 0.45)   # yellow — screen titles, phase label
const TEXT_OUTLINE   := Color(0, 0, 0, 1.0)      # black outline under card-badge text
const DAMAGE_NUMBER  := Color(1.0, 0.2, 0.2)     # floating "-N" over a damaged card
const CHAIN_TOP      := Color(1.0, 0.9, 0.3)     # the chain link that resolves next

# ── Popup headers ─────────────────────────────────────────────────────────────
const COMBAT_ACCENT := Color(0.9, 0.5, 0.2)   # combat prompts and combat choices
const CHOICE_OFFER  := Color(0.5, 0.9, 0.6)   # an optional "pay to…" offer

# ── Pass button and the notices that explain it ───────────────────────────────
const ATTENTION    := Color(1.0, 0.6, 0.0)     # orange — act here (a choice, a window)
const WARNING      := Color(1.0, 0.35, 0.35)   # red — the pass would be refused / wasted
const PASS_INERT   := Color(0.5, 0.5, 0.5)     # grey — the button is not the way out
const PASS_QUIET   := Color(0.65, 0.65, 0.65)  # light grey — a routine pass
const BUTTON_IDLE  := Color(0.42, 0.42, 0.48)  # the other seat's button, nothing to do
