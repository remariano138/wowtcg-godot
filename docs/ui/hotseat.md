# Hotseat / Duel Table

Extrait de `CLAUDE.md` (découpage du 2026-12-20, contenu **verbatim**).
Voir `docs/INDEX.md` pour la carte complète de la documentation.
Un renvoi « see the *X* section » se résout par la table « Où vit chaque
section » de `docs/INDEX.md`.

**Note de nommage** : « Duel Table » vient d'une scène `DuelTable.tscn` qui
n'existe plus dans le dépôt. La scène vivante est `playtest.tscn` →
`testing/playtest/playtest.gd`, décrite ci-dessous.

---

## Hotseat / Duel Table (playtest.gd)

Two humans on one screen: menu Player 2 type "Human (hotseat)" (both human ⇒ `_hotseat`).
`_local_player` is the seat the screen belongs to — hand visibility (`BoardRenderer.set_perspective`
+ `refresh_hand_visibility`) and input (`InputRouter.setup`) follow it; every formerly
p1-hardcoded UI/turbo/wrap-up check in playtest.gd now uses `_local_player` (so a single
human can also sit in the p2 seat vs an AI).

- **Rotating camera (TTS-style):** the board is world-space seen through `_camera`
  (Camera2D, `ignore_rotation = false`); ALL UI lives in the `_hud` CanvasLayer (layer 10)
  and never rotates. `_orient_camera(pid, animate)` turns the view 180° about
  `BOARD_PIVOT` (960,475) for the p2 seat (rotated camera pos = `2*PIVOT − (960,540)`).
  Called from `_begin_handoff` (animated, while the overlay is up), `_set_local_player`,
  and game setup (a single human seated at p2 vs AI gets the flipped view all game).
  `BoardRenderer.view_rotation_degrees` mirrors the camera so transient world overlays
  (targeting cursor, floating damage/heal numbers) counter-rotate and drift up-screen;
  the Alt+hover inspector lives in its own CanvasLayer (15). **Mouse → world must be
  camera-aware:** `CardNode` uses `get_global_mouse_position()`, `BoardRenderer` (extends
  Node, not CanvasItem) uses `_world_mouse()`; never use the raw viewport mouse position
  for world positions. New UI elements go in `_hud` (`_add_label(..., hud=true)`), new
  board elements in the scene root.
- **Handoff timing:** in hotseat the handoff fires at the START of the outgoing player's
  end phase (`phase_changed` → "end"), so the incoming player gets the wrap-up priority
  window (instants with leftover resources) plus their ready/draw on their own screen.
  `_stop_for_end_window` (set on confirm) keeps Turbo from auto-passing that window;
  cleared on their pass or the next phase change. If the outgoing player is over max
  hand size (wrap-up discard needs THEIR hand, rule 503.2a), the end-phase handoff is
  skipped and the `turn_changed` handoff below covers the switch instead. Ctrl+Enter
  is an alias for Ctrl+Space (wrap up / end turn).
- **Handoff:** on `turn_changed` to the other human, `_begin_handoff` hides BOTH hands
  (perspective sentinel `"__handoff__"` matches neither hand zone), sets `_handoff_pending`
  (blocks `_try_pass`, `_schedule_next_turn`, `_drain_passes`, `_maybe_turbo_pass`,
  `_do_ai_turn`, `_do_turbo_pass`, all key input; `CardNode.input_blocked` blocks clicks)
  and shows a fullscreen confirm overlay. Confirming runs `_set_local_player` then resumes.
- **Mulligan:** humans decide sequentially, each behind their own handoff
  (`_next_mulligan` asks the session whose turn it is; `_mulligan_current` owns the panel).
- **Ambush (always on — there is no stance selector):** a priority window STOPS
  when the off-screen player has a legal instant
  response (`_offscreen_has_play` probes the router with `local_player` swapped);
  with no legal response it auto-passes through the same paths that drive AI
  (`_do_ai_turn` null-AI branch, `_drain_passes` hotseat branch). The old
  per-player Passive/Ambush stance is gone: Passive existed to skip these windows
  back when instants were rare, and now that they are common, auto-passing a real
  decision point is simply wrong.
  `_enter_ambush_mode` points the InputRouter at them (rules make only instant-speed
  plays legal off-turn) with YELLOW highlights (`AMBUSH_HIGHLIGHT`), while the renderer
  perspective stays with the seat — their hand stays face-down, and ANY card's front
  shows while hovered (`_hover_policy` → `HoverController`). Unplayable cards are not
  highlighted and a click on them is refused anyway, so they are peekable too. The stop covers combat windows AND
  the CHAIN-response point right after a combat proposal (before the attack window) —
  where Litori's freeze / Exhaustion can still fizzle the proposal via the 601.3 recheck.
  Critical guard: the ambush stop re-points the router at the responder DURING the
  submission's own event emission, so `InputRouter._pass_own_proposal` also checks
  `action.source_player != local_player` — without it the proposer's auto-pass fires
  through the re-pointed router, spends the responder's priority, and resolves the
  proposal unanswered. To skip without revealing anything the ambusher presses
  **their OWN pass button** — the mirrored one above the line, which
  `_update_opponent_pass_btn` arms ("Skip window", yellow) for the duration of the
  stop and leaves inert as a status light the rest of the time (this replaced a
  free-floating top-right Skip button). Mode exits when priority leaves the ambusher
  (`_refresh_ui` guard) or on Skip; `_drain_passes`/`_schedule_next_turn` freeze while
  `_in_ambush_mode`.
- **Mandatory-choice routing (`_route_choice`) — the one funnel:** the engine
  already addresses every pending choice to a specific player
  (`pending_*_player`, and `pending_reveal_pick_chooser` where the decider differs
  from the owner), so the scene's only job is turning "who decides" into "how do I
  collect it here". `_route_choice(decider, visibility)` returns:
  `"ai"` (decider is an AI — the caller auto-resolves via the AI hook),
  `"local"` (the human in this seat — render inline), or
  `"peek"` (a human who is NOT in this seat — hotseat: `_enter_choice_peek_mode`
  re-points the InputRouter at them so their clicks resolve the choice).
  `visibility` is `"private"` (a mandatory discard — their hand stays face-down
  with one-card-at-a-time hover peek, gated on `_choice_peek_hides_hand`) or
  `"public"` (The Princess Trapped's reveal — both players are meant to see the
  cards, so nothing is hidden and no handoff happens). `_try_pass` is hard-blocked
  while peeking (the seated player's Space must not act through the re-pointed
  router); exits via `_exit_choice_peek_mode` (`_on_discard_mode_ended`, and the
  reveal browser's confirm) — router back to `_local_player`, hand visibility
  re-hidden. **A network build replaces the `"peek"` branch alone** (serialize the
  choice, await the remote player's answer); no card-level code changes. New
  mandatory choices should go through this funnel rather than adding another
  `if _hotseat and pid != _local_player` branch.
- **Hand hover magnify:** the local player's own hand cards scale ×1.2
  (`HoverController.HOVER_MAGNIFY` on top of `HAND_CARD_SCALE`) + z-bump while hovered.
  All hover lives in `renderer/hover_controller.gd` (one current card, the magnify/peek
  reaction, the Alt inspector with prioritised sources); the scene only supplies the
  policy (`_hover_policy`: which hand magnifies, which hands may be peeked) and calls
  `_renderer.hover.reapply()` when it changes.
  Protect / strike / ready points are board-public and still stop for the choice inline.
  Known v1 limits: a totem trigger owned by the off-screen player is resolved on the
  shared screen (social contract).
- **Wrap-up burst (Ctrl+Space = "end my turn", one press):** ending a turn spans
  FOUR priority windows (502.2 / 503.1) — your action window, the opponent's
  action window, your end-phase window, the opponent's end-phase window — and
  only then the wrap-up step (503.2, discard to max hand, no priority window).
  `_wrap_up_active` is the one-press burst that carries you through the ones that
  aren't real decisions. **Which ones those are, and why, is documented in full at
  `_end_phase_has_consequences` / `_wrap_up_skippable_window` in playtest.gd —
  read that block before widening or narrowing the burst.** In short:
  - **Your end-phase window is always inferred** from the press — you already
    declared you were done (`_maybe_turbo_pass` / `_do_turbo_pass` carry the burst
    through `_is_p1_main_action_window` instead of stopping at it).
  - **The opponent's action window is skipped only when the end phase is inert.**
    Both of their windows offer them the same options (non-turn player ⇒ instants
    only) and the end-phase one is strictly better for them — acting early hands
    you priority back at *sorcery* speed — so normally nothing is lost. **But
    `TurnManager._enter_end` resolves every end-of-turn trigger before opening
    that later window**: Infernal's burn, Venomstrike's victim sweep (rule 703.3 —
    killing it first is the printed answer), Thysta's idle-turn burn. So with any
    in-play card carrying an `end_of_turn_*` segment the stop is preserved —
    that window is the last one in which those can be answered.
  - **The opponent's end-phase window always stops** (via the ambush stop when
    they hold a legal play). That's the one real decision.
  - **The burst dies when the turn changes** (`turn_changed`): it ends one turn,
    never the next ones. In hotseat the handoff already cancelled it.
  - **The burst dies the moment the opponent adds a chain link** (`_drain_passes`,
    both the "stop" and the "no legal response" branches): your "I'm done" was a
    statement about the board as it stood, and once their link resolves you get a
    genuine sorcery-speed window back and must stop at it.
- `_played_this_action_phase` is a per-player Dictionary (was `_p1_played_this_action_phase`).
