extends Node

# Whole games in the real playtest scene, with a robot in the human seat(s). It
# only uses what a person has: the panel, popup and browser buttons, card
# clicks, the pass key, the hand-off confirmation. A decision nobody opened a UI
# for, or a phase nobody advanced, shows up as a stall.
#
#   godot --headless --path . res://testing/headless/test_playtest_robot.tscn -- --games=0:2 --mode=ai
#
# --mode: ai (human vs AI), hotseat, watch (AI vs AI), rematch (ai, twice in the
# same scene). Default: game 0 of each. "_far" after a mode makes every message
# between the screen and the host arrive FAR_DELAY frames late.

const STALL_FRAMES := 900
const FAULT_FRAMES := 40
const FAR_DELAY := 3
const MAX_SECONDS := 75

var _pass := 0
var _fail := 0
var _robot := RobotPlayer.new()
var _checks := 0
var _delay := 0


func _ready() -> void:
	add_child(_robot)
	GameTiming.animation_speed = 0.0
	Engine.time_scale = 20.0
	var games := [0]
	var modes := ["ai", "hotseat", "watch", "rematch", "ai_far", "hotseat_far"]
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--games="):
			var span := arg.get_slice("=", 1).split(":")
			games = range(int(span[0]), int(span[0]) + int(span[1]))
		elif arg.begins_with("--mode="):
			modes = [arg.get_slice("=", 1)]
	for mode: String in modes:
		for n: int in games:
			await _play(mode, n)
	print("answered through the UI: ", _robot.seen, ", boards checked: ", _checks)
	print("\n=== Results: %d passed  %d failed ===" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func ok(cond: bool, name: String) -> void:
	_pass += 1 if cond else 0
	_fail += 0 if cond else 1
	print("  %s  %s" % ["PASS" if cond else "FAIL", name])


func _play(p_mode: String, n: int) -> void:
	var mode := p_mode.trim_suffix("_far")
	_delay = FAR_DELAY if mode != p_mode else 0
	seed(n + 1)
	_robot.dice.seed = n + 1
	var pt: Node = load("res://playtest.tscn").instantiate()
	add_child(pt)
	await get_tree().process_frame
	await get_tree().process_frame
	var decks: Array = DeckManager.get_available_decks().all()
	var kinds := {"ai": ["human", "ai_generic"], "rematch": ["human", "ai_generic"], "hotseat": ["human", "human"],
			"watch": ["ai_generic", "ai_generic"]}
	pt._prompt_first_player = false
	pt._turbo_mode = n % 2 == 1
	pt._launch_game(kinds[mode][0], decks[n % decks.size()],
			kinds[mode][1], decks[(n * 5 + 2) % decks.size()])
	await _finish_game(pt, mode, "%s game %d" % [p_mode, n])
	if mode == "rematch" and pt._game_over:
		var old: MatchSession = pt._session
		pt._on_rematch(false)
		while pt._session == old:
			await get_tree().process_frame
			if pt._first_player_layer:
				pt._on_first_player_chosen("")
		await _finish_game(pt, mode, "%s game %d, second round" % [p_mode, n])
	pt.queue_free()
	await get_tree().process_frame


func _finish_game(pt: Node, mode: String, label: String) -> void:
	var last := ""
	_robot.acting = false
	_robot.start_watching()
	var quiet := ""
	var still := 0
	var faulty := 0
	var last_fault := ""
	var started := Time.get_ticks_msec()
	while not pt._game_over and still < STALL_FRAMES \
			and Time.get_ticks_msec() - started < MAX_SECONDS * 1000:
		await get_tree().process_frame
		if pt._first_player_layer:
			pt._on_first_player_chosen("")
		if pt._session == null:
			continue
		pt._host.transport.delay = _delay
		var now := "%d %s %s" % [pt._session.command_log.size(), pt._handoff_pending,
				pt._mulligan_awaiting_ack]
		still = still + 1 if now == last else 0
		last = now
		if quiet == "" and _robot.stuck(pt).begins_with("no damage"):
			quiet = _robot.stuck(pt)
		var fault := _board_fault(pt)
		faulty = faulty + 1 if fault != "" and fault == last_fault else 0
		last_fault = fault
		if faulty == FAULT_FRAMES:   # animations are over by then
			ok(false, "%s: %s" % [label, fault])
		if mode != "watch" and not _robot.acting and not pt._client.busy:
			_robot.act(pt)
	var s: GameState = pt._state
	ok(still < STALL_FRAMES, "%s never stalls (turn %d)%s" % [label, s.turn_number,
			"" if still < STALL_FRAMES else "\n" + _describe(pt)])
	ok(quiet == "", "%s: somebody gets hurt %s" % [label, quiet])
	ok(not pt._session.stalled, "%s: every AI had a legal answer" % label)
	if pt._game_over:
		ok(pt._session.phase == "game_over", "%s: the session is over too" % label)
		var again := MatchSession.replay(pt._db, pt._session.record())
		ok(again.last_error == "" and again.result == pt._session.result,
				"%s: replays to the same result %s" % [label, again.last_error])
	else:
		print("  (%s cut short at turn %d)" % [label, s.turn_number])


# What is wrong with the drawn board, "" when nothing is: a hand has as many cards
# as in the match, and a node has a face when this screen is told the card.
func _board_fault(pt: Node) -> String:
	_checks += 1
	if pt._redraws_pending > 0 and pt._state.turn_number > 0 and pt._game_start_events.is_empty() \
			and pt._session.phase == "playing":
		ok(false, "turn 1 waits for the redrawn hands")
	for pid in ["p1", "p2"]:
		var drawn: Array = pt._renderer._zone_cards[pid + "_hand"]
		var real: int = pt._session.state.zones[pid + "_hand"].card_ids.size()
		if drawn.size() != real:
			return "%s's hand shows %d cards of %d %s" % [pid, drawn.size(), real, drawn]
	for id: String in pt._renderer.card_nodes:
		var card: CardInstance = pt._state.get_card(id)
		if pt._renderer.card_nodes[id].has_face() != (card != null and card.card_def_id != ""):
			return "the face of %s in %s" % [id, card.zone_id if card else "nowhere"]
	return ""


func _describe(pt: Node) -> String:
	var s: GameState = pt._state
	return "        %s %s turn=%s prio=%s waiting=%s open=%s chain=%d seat=%s router=%s ui=%s drain=%s ambush=%s err=%s keys=%s button=%s modal=%s popups=%d last=%s" % [
			pt._session.phase, s.phase, s.turn_player, s.priority_player,
			pt._session.waiting_for(), DecisionRequests.open_kind(s),
			s.pending_actions.size(), pt._local_player, pt._router.local_player,
			pt._choice_ui_open(), pt._draining, pt._in_ambush_mode, pt._session.last_error,
			pt._key_owner(), pt._pass_state(), pt._router._modal_pending_card, pt._modal_nodes.size(),
			pt._session.command_log.back().to_dict()]
