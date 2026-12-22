class_name StateCodec
extends RefCounted

# Game objects ↔ plain data that survives JSON text (network plan A7).
#
# An object is written by walking its script variables, so a new variable is
# saved the day it is declared: nothing to list by hand, nothing to forget. A
# class names the ones that are NOT game data in a NOT_SAVED constant.
#
# Numbers, strings, bools, plain arrays and dictionaries are written as they
# are. What JSON would lose is tagged with a one-key dictionary:
#   {"~i": "123"}            an integer too big for a JSON number
#   {"~f": 1.5}              a float (a bare number is always an integer)
#   {"~a": [type, [...]]}    a typed array inside a payload
#   {"~p": [...]}            a PackedStringArray
#   {"~d": [[key, value]…]}  a dictionary whose keys aren't plain strings
#   {"~o": "Buff", …}        an object of one of CLASSES, with its variables
# Anything else (a Callable, a Node…) has no place in a game state: push_error.

const FORMAT := 1
const MAX_JSON_INT := 1 << 53

# The only objects a game is made of, and the only ones decode() will build.
static var CLASSES: Dictionary = {
	"GameState": GameState, "PlayerState": PlayerState, "Zone": Zone,
	"CardInstance": CardInstance, "Buff": Buff, "PendingAction": PendingAction,
	"GameEvent": GameEvent, "MatchCommand": MatchCommand,
	"MatchView": MatchView,
}
static var _schema := ""
static var _field_cache: Dictionary = {}   # Script → Array[String]


# The variables of `obj` that get saved, parent classes included.
static func field_names(obj: Object) -> Array[String]:
	var script: Script = obj.get_script()
	if not _field_cache.has(script):
		var skipped: Array = script.get_script_constant_map().get("NOT_SAVED", [])
		var names: Array[String] = []
		for p in obj.get_property_list():
			if p["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE and p["name"] not in skipped:
				names.append(p["name"])
		_field_cache[script] = names
	return _field_cache[script]


static func save_fields(obj: Object) -> Dictionary:
	var out := {}
	for field in field_names(obj):
		var value: Variant = obj.get(field)
		# The variable's own declaration restores an array's type.
		out[field] = value.map(encode) if value is Array else encode(value)
	return out


# A field missing from `data` keeps its default.
static func load_fields(obj: Object, data: Dictionary) -> void:
	for field in field_names(obj):
		if not data.has(field):
			continue
		var value: Variant = decode(data[field])
		if obj.get(field) is Array:
			var typed: Array = (obj.get(field) as Array).duplicate()
			typed.assign(value)
			obj.set(field, typed)
		else:
			obj.set(field, value)


static func encode(value: Variant) -> Variant:
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_STRING:
			return value
		TYPE_INT:
			return value if absi(value) < MAX_JSON_INT else {"~i": str(value)}
		TYPE_FLOAT:
			return {"~f": value}
		TYPE_PACKED_STRING_ARRAY:
			return {"~p": Array(value)}
		TYPE_ARRAY:
			var items: Array = []
			for item in value:
				items.append(encode(item))
			if not value.is_typed():
				return items
			if value.get_typed_builtin() != TYPE_OBJECT:
				return {"~a": [value.get_typed_builtin(), items]}
		TYPE_DICTIONARY:
			var out := {}
			var pairs: Array = []
			var plain := true
			for key in value:
				plain = plain and key is String and not key.begins_with("~")
				pairs.append([encode(key), encode(value[key])])
				if plain:
					out[key] = pairs[-1][1]
			return out if plain else {"~d": pairs}
		TYPE_OBJECT:
			var script: Script = value.get_script() if value else null
			var name := str(script.get_global_name()) if script else ""
			if CLASSES.has(name):
				var out := save_fields(value)
				out["~o"] = name
				return out
	push_error("StateCodec: can't save %s (%s)" % [value, type_string(typeof(value))])
	return null


static func decode(value: Variant) -> Variant:
	match typeof(value):
		TYPE_FLOAT:
			return int(value)   # JSON text reads every number as a float
		TYPE_ARRAY:
			return value.map(decode)
		TYPE_DICTIONARY:
			if value.has("~i"):
				return int(value["~i"])
			if value.has("~f"):
				return float(value["~f"])
			if value.has("~p"):
				return PackedStringArray(value["~p"])
			if value.has("~a"):
				return Array(value["~a"][1].map(decode), int(value["~a"][0]), "", null)
			if value.has("~o"):
				if not CLASSES.has(value["~o"]):
					push_error("StateCodec: unknown class '%s'" % value["~o"])
					return null
				var obj: Object = CLASSES[value["~o"]].new()
				load_fields(obj, value)
				return obj
			var out := {}
			if value.has("~d"):
				for pair in value["~d"]:
					out[decode(pair[0])] = decode(pair[1])
			else:
				for key in value:
					out[key] = decode(value[key])
			return out
	return value


# Changes whenever a saved class gains, loses or renames a variable, so data
# written by another version of the game is refused rather than half-read.
static func schema() -> String:
	if _schema != "":
		return _schema
	var parts := [str(FORMAT)]
	for name in CLASSES:
		parts.append("%s:%s" % [name, ",".join(field_names(CLASSES[name].new()))])
	_schema = "|".join(parts).sha256_text().left(16)
	return _schema
