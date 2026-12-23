class_name Layers
extends RefCounted

# The single reference for what draws above what in the UI (issue #4). Before
# this file the ladder lived only in comments next to scattered numbers, and a
# new overlay had to guess a free value. Read top to bottom: higher draws above.
#
# Only the RELATIVE order matters, and nothing else reads the numbers: moving a
# rung means checking its neighbours here, never hunting through the code.
#
# Two independent ladders:
#   - CanvasLayer.layer — whole screens drawn above one another;
#   - z_index INSIDE the HUD layer — the HUD's windows, dialogs and popups.
# Card stacking on the board (hand fan, attachments, targeting arrow) is the
# board renderer's own business, relative to the cards, and stays there.


# ── CanvasLayer.layer (the default canvas, i.e. the board, is 0) ──────────────
const HUD := 10                # bars, tool windows, every in-game popup
const ENDGAME := 14            # desaturate-and-dim pass over the finished board
                               # (above the HUD so it greys out too)
const INSPECTOR := 15          # Alt+hover magnified card — above the HUD and the
                               # endgame pass, below the menu
const MENU := 20               # home menu and its pages
const PAUSE := 22              # Esc during a game
const HANDOFF := 25            # hotseat "pass the screen" curtain
const FIRST_PLAYER := HANDOFF  # who-goes-first pick, same rung (never together)
const SIDE_DECK_SWAPPER := 28  # between-games side deck swap — above the
                               # handoff and the endgame screen it opens from
const SWAPPER_INSPECTOR := 30  # the swapper's own Alt inspector, above it


# ── z_index inside the HUD layer ───────────────────────────────────────────────
const HUD_TOOL_WINDOW := 12          # chain / turn info / controls, mulligan panel
const HUD_TOOL_WINDOW_FRONT := 13    # the tool window dragged last
const HUD_CHOICE_POPUP := 15         # inline mandatory choices — above the tool
                                     # windows, below the browser
const HUD_BROWSER_DIMMER := 19       # graveyard / deck browser backdrop
const HUD_BROWSER := 20              # graveyard / deck browser panel
const HUD_X_DIALOG := 20             # X-cost picker (never open with the browser)
const HUD_OVER_BROWSER := 25         # confirm / warning popups that must clear
                                     # the browser's dimmer and panel
const HUD_REPEAT_DIALOG := 30        # "repeat on incoming damage" — always on top
