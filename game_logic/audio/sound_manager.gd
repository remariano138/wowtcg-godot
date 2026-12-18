extends Node
## Autoload. Plays a random sound clip from a named folder under
## res://assets/card_sounds/<folder>/. Each folder holds interchangeable
## variations of one sound (e.g. SFX_CardMoveFast01..09.wav).

const SOUND_ROOT := "res://assets/card_sounds/"
const POOL_SIZE := 8  # concurrent players, so overlapping sounds don't cut each other

## Named sound SETS, for a sound whose variations are NOT a whole folder.
## `play_random(folder)` covers the card_sounds convention — one folder of
## interchangeable takes of one sound. A pack like assets/sword_sounds/ is a
## flat folder of MANY different sounds instead, so the set names the exact
## files that are interchangeable for one game event. Paths are res:// absolute,
## so a set may draw from any folder.
##
## Attack sets: "attack" is the neutral default. A future typed attack (fire,
## ranged) adds its own set here and the EVENT picks the set — nothing else
## about the wiring changes.
const SOUND_SETS := {
	"attack": [
		"res://assets/sword_sounds/SwordSwingA1.ogg",
		"res://assets/sword_sounds/SwordSwingA2.ogg",
		"res://assets/sword_sounds/SwordSwingA3.ogg",
	],
	## The swing CONNECTING. Played at the combat conclusion only when damage
	## was actually dealt — a combat where both sides deal 0 (every ATK reduced
	## to 0, Long-Range vs a 0-ATK attacker) still swings but lands nothing.
	##
	## NOTE THE `_cue` FILES. The shipped SwordSlashImpactA1/A2 open with a quiet
	## ramp and only reach full level 120 ms / 100 ms in, so fired at the frame of
	## contact (BoardRenderer.attack_impact) the clang audibly lagged the picture.
	## The `_cue` copies are those files trimmed to ~20 ms before their own attack,
	## which is why there are two of them rather than one offset in code: the
	## lead-in differs per file, so a single delay could only ever fix one. The
	## originals are untouched and still here for any sound that wants the ramp.
	## A new clip for a cue like this one needs the same treatment — check where
	## it actually peaks before assuming its first sample is its hit.
	"attack_impact": [
		"res://assets/sword_sounds/SwordSlashImpactA1_cue.ogg",
		"res://assets/sword_sounds/SwordSlashImpactA2_cue.ogg",
	],
	"blade_played": [
		"res://assets/sword_sounds/SwordHitRingA1.ogg",
		"res://assets/sword_sounds/SwordHitRingA2.ogg",
		"res://assets/sword_sounds/SwordHitRingA3.ogg",
	],
	"equipment_destroyed": [
		"res://assets/sword_sounds/SwordDropOnWoodA1.ogg",
		"res://assets/sword_sounds/SwordDropOnWoodA2.ogg",
	],
}

var _players: Array[AudioStreamPlayer] = []
var _next_player := 0
var _cache: Dictionary = {}  # folder name -> Array[AudioStream]

func _ready() -> void:
	for i in POOL_SIZE:
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		add_child(p)
		_players.append(p)

## Play a random clip from res://assets/card_sounds/<folder>/.
func play_random(folder: String, volume_db: float = 0.0) -> void:
	_play_stream(_get_streams(folder), volume_db)

## Play a random clip from a named set in SOUND_SETS.
func play_set(set_name: String, volume_db: float = 0.0) -> void:
	if not SOUND_SETS.has(set_name):
		push_warning("SoundManager: unknown sound set: " + set_name)
		return
	_play_stream(_set_streams(set_name), volume_db)


func _set_streams(set_name: String) -> Array:
	var key := "set:" + set_name
	if _cache.has(key):
		return _cache[key]
	var streams: Array = []
	for path in SOUND_SETS[set_name] as Array:
		var res := load(path)
		if res is AudioStream:
			streams.append(res)
		else:
			# Most likely cause: the file has never been imported by the Godot
			# editor, so there is no .import sidecar and load() returns null.
			push_warning("SoundManager: not an AudioStream (imported?): " + str(path))
	_cache[key] = streams
	return streams


func _play_stream(streams: Array, volume_db: float) -> void:
	if streams.is_empty():
		return
	var stream: AudioStream = streams[randi() % streams.size()]
	var player := _players[_next_player]
	_next_player = (_next_player + 1) % _players.size()
	player.stream = stream
	player.volume_db = volume_db
	player.play()


func _get_streams(folder: String) -> Array:
	if _cache.has(folder):
		return _cache[folder]
	var streams: Array = []
	var dir_path := SOUND_ROOT + folder
	var dir := DirAccess.open(dir_path)
	if dir:
		dir.list_dir_begin()
		var fname := dir.get_next()
		while fname != "":
			if not dir.current_is_dir():
				# Godot renames imported audio; match .wav (ignore .import sidecars).
				var lower := fname.to_lower()
				if lower.ends_with(".wav") or lower.ends_with(".ogg") or lower.ends_with(".mp3"):
					var res := load(dir_path + "/" + fname)
					if res is AudioStream:
						streams.append(res)
			fname = dir.get_next()
		dir.list_dir_end()
	else:
		push_warning("SoundManager: folder not found: " + dir_path)
	_cache[folder] = streams
	return streams
