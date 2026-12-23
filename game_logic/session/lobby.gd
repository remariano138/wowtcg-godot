class_name Lobby
extends RefCounted

# Two players meeting before an online match (network plan A10-2): each brings a
# deck and says when they are ready; once both are, the match starts. No screen
# in here — OnlineScreen draws it.
#
#   var lobby := Lobby.host(db)            or Lobby.join(db, "192.168.1.20")
#   lobby.set_deck(deck); lobby.set_ready(true); lobby.poll() every frame
#
# The host sits at p1, their guest at p2. The host decides: the guest's deck is
# checked again here, against the host's own card list.
#
# A player may leave their seat to an AI (`ai`, a profile id; "" for a human).
# It runs at the host's, like every AI. Whoever is ready agreed to play against
# what they saw, so a change of `ai` takes back "ready" on both sides.
#
# MESSAGES, before those of MatchHost take over on the same connection
#   guest → host   {"type": "seat", "hero", "cards": {card_def_id: count}, "ai",
#                      "ready", "facing"}   `facing`: the "ai" they see at p1
#   host → guest   {"type": "lobby", "players", "problem"}   `players` as below;
#                      `problem` is what is wrong with the guest's deck

signal changed()
# The board can open: `client` has its first look at the match. `host` is null on
# the guest's side.
signal started(host: MatchHost, client: MatchClient)
# It's over before it began, and why: EnetTransport.reason.
signal closed(reason: String)

const HOST_SEAT := "p1"
const GUEST_SEAT := "p2"
const MAX_CARDS := 300   # far beyond any deck; a limit for what a stranger sends

var transport: EnetTransport
var me := HOST_SEAT
# seat → {"here", "hero", "ai", "ready"}
var players := {HOST_SEAT: _empty_seat(), GUEST_SEAT: _empty_seat()}
var problem := ""   # why our deck was turned down
var is_over := false   # started, or closed

var _db: CardDatabase
var _decks: Dictionary = {}   # seat → DeckDefinition; on the guest's side, ours only
var _ai := ""                 # who plays our seat
var _guest := 0               # the peer at GUEST_SEAT
var _client: MatchClient      # the guest's; ready to hear the match start


static func _empty_seat() -> Dictionary:
	return {"here": false, "hero": "", "ai": "", "ready": false}


# Null when this computer is already hosting (the port is taken).
static func host(db: CardDatabase, port: int = EnetTransport.DEFAULT_PORT, address: String = "*") -> Lobby:
	var lobby := Lobby.new()
	lobby.players[HOST_SEAT]["here"] = true
	return lobby if lobby._open(db, EnetTransport.host(port, 1, address)) else null


# Null when `address` can't be one. `closed` comes later if nobody answers.
static func join(db: CardDatabase, address: String, port: int = EnetTransport.DEFAULT_PORT) -> Lobby:
	var lobby := Lobby.new()
	lobby.me = GUEST_SEAT
	if not lobby._open(db, EnetTransport.join(address, port)):
		return null
	return lobby


func _open(db: CardDatabase, p_transport: EnetTransport) -> bool:
	if p_transport == null:
		return false
	_db = db
	transport = p_transport
	if me == GUEST_SEAT:
		_client = MatchClient.open(transport)   # listens first: see _on_received
	transport.joined.connect(_on_joined)
	transport.left.connect(_on_left)
	transport.received.connect(_on_received)
	return true


func poll() -> void:
	if not is_over:
		transport.poll()


func leave() -> void:
	is_over = true
	transport.close()


# Changing deck takes back "ready".
func set_deck(deck: DeckDefinition) -> void:
	_decks[me] = deck
	_sit(me, deck, _ai, false)


# So does changing who plays: an AI profile id, "" for yourself.
func set_ai(ai_id: String) -> void:
	_ai = ai_id
	if _decks.has(me):
		_sit(me, _decks[me], _ai, false)


func has_ai() -> bool:
	return players.values().any(func(p: Dictionary) -> bool: return p["ai"] != "")


func set_ready(ready: bool) -> void:
	if _decks.has(me):
		_sit(me, _decks[me], _ai, ready)


# ── Both sides ────────────────────────────────────────────────────────────────

func _sit(seat: String, deck: DeckDefinition, ai: String, ready: bool) -> void:
	if is_over:
		return
	if me == GUEST_SEAT:
		var cards := {}
		for entry in deck.card_entries:
			cards[entry.card_def_id] = int(cards.get(entry.card_def_id, 0)) + entry.count
		transport.send(MatchTransport.HOST, {"type": "seat",
				"hero": deck.hero_card_def_id, "cards": cards, "ai": ai,
				"ready": ready, "facing": players[HOST_SEAT]["ai"]})
		return
	var errors := DeckManager.authorize_deck_def(deck, _db)
	_decks[seat] = deck
	players[seat]["hero"] = deck.hero_card_def_id if errors.is_empty() else ""
	if players[seat]["ai"] != ai:
		players[seat]["ai"] = ai
		for player: Dictionary in players.values():
			player["ready"] = false
	players[seat]["ready"] = ready and errors.is_empty()
	var text := "\n".join(errors)
	if seat == HOST_SEAT:
		problem = text
	_tell_guest(text if seat == GUEST_SEAT else "")
	changed.emit()
	if players.values().all(func(p: Dictionary) -> bool: return p["ready"]):
		_start()


func _on_joined(peer: int) -> void:
	if me == GUEST_SEAT:
		players[HOST_SEAT]["here"] = true
		players[GUEST_SEAT]["here"] = true
		if _decks.has(me):
			_sit(me, _decks[me], _ai, false)
	else:
		_guest = peer
		players[GUEST_SEAT]["here"] = true
		_tell_guest("")
	changed.emit()


func _on_left(_peer: int) -> void:
	if is_over:
		return
	if me == GUEST_SEAT:
		is_over = true
		closed.emit(transport.reason)
		return
	_guest = 0
	_decks.erase(GUEST_SEAT)
	players[GUEST_SEAT] = _empty_seat()
	players[HOST_SEAT]["ready"] = false   # they were ready for somebody else
	changed.emit()


func _on_received(_peer: int, message: Dictionary) -> void:
	if is_over:
		return
	match [me, message.get("type")]:
		[HOST_SEAT, "seat"]:
			var deck := _read_deck(message)
			var ai: Variant = message.get("ai")
			if deck and ai is String and (ai == "" or ai in DeckManager.list_ai_profile_ids()):
				_sit(GUEST_SEAT, deck, ai, is_same(message.get("ready"), true)
						and is_same(message.get("facing"), players[HOST_SEAT]["ai"]))
		[GUEST_SEAT, "lobby"]:
			players = message["players"]
			problem = message["problem"]
			changed.emit()
		[GUEST_SEAT, "update"]:
			is_over = true
			await _client.next()   # it is there already
			started.emit(null, _client)


# ── The host's side ───────────────────────────────────────────────────────────

func _tell_guest(their_problem: String) -> void:
	if _guest != 0:
		transport.send(_guest, {"type": "lobby", "players": players, "problem": their_problem})


# Null when it doesn't even look like a deck. Whether it is legal is another
# question, see _sit.
func _read_deck(message: Dictionary) -> DeckDefinition:
	var cards: Variant = message.get("cards")
	if not message.get("hero") is String or not cards is Dictionary or cards.size() > MAX_CARDS:
		return null
	var deck := DeckDefinition.new()
	deck.hero_card_def_id = message["hero"]
	for id in cards:
		if not id is String or not cards[id] is int or cards[id] < 1 or cards[id] > MAX_CARDS:
			return null
		deck.card_entries.append(DeckCardEntry.make(id, cards[id]))
	return deck


func _start() -> void:
	is_over = true
	var session := MatchSession.create(_db, players.keys().map(func(seat: String) -> Dictionary:
		var ai: String = players[seat]["ai"]
		return {"id": seat, "deck": DeckManager.get_runtime_deck_from_def(_decks[seat]),
				"ai": DeckManager.load_ai_profile(ai).make_ai() if ai != "" else null}))
	var match_host := MatchHost.open(session, transport)
	var client := MatchClient.open_local(match_host, [HOST_SEAT])
	match_host.seat(_guest, [GUEST_SEAT])
	started.emit(match_host, client)
