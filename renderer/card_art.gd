class_name CardArt
extends RefCounted

# Crops the painted art out of a card face, with NO extracted files.
#
# Every card PNG under assets/cards/ (and assets/cards/tokens/) is a uniform
# 500x700 scan of the same printed frame, so the art window is a fixed pixel
# rect on all of them. AtlasTexture crops a region of an existing texture at
# DRAW time, so this costs one object per call and nothing on disk — a card
# added later works with no pipeline step.
#
# The frame landmarks, measured on telrander.png and verified against an ally,
# a weapon and an ability:
#
#   black bleed ends     x 20 .. 479, y 20          (live art: y 20 .. 431)
#   name bar             full width,  y 59 .. 73
#   faction banner/cost  x 28 .. 90,  y 20 .. 128   (the banner's POINT is the
#                                                    lowest top-left obstruction)
#   class icon           x 395 .. 462, y 28 .. 92
#   gold type bar        starts at    y 432
#
# Two crops fall out of that, and the difference is which obstruction each one
# dodges:
#
#   WIDE — full art width, starting below the banner's point. Atmospheric; on a
#     tall character it clips the head, which is the trade for the width.
#   TALL — full usable art height, narrowed to sit BETWEEN the banner and the
#     class icon, so faces and eyes survive. It cannot start at the true art
#     top: the name bar spans the full card width, so narrowing horizontally
#     does not dodge it and y 76 is the highest clean line.
#
# Rect2i is (x, y, w, h).
const WIDE := Rect2i(20, 130, 460, 302)   # ~1.52:1, landscape
const TALL := Rect2i(99, 76, 295, 356)    # ~0.84:1, portrait

const CARD_W := 500
const CARD_H := 700

# Saturation/brightness/lift wash, for art used as a BACKGROUND and for greying
# a card out. modulate alone can only darken — it cannot desaturate — so a
# washed-out backdrop that still reads as art needs this. All three uniforms are
# live, so a caller can tune them without touching the shader.
#
# `brightness` MULTIPLIES, so it can only darken usefully: a black pixel stays
# black however high it goes. `lift` blends toward white instead, which is what
# actually lightens dark art — raise it to grey a card OUT (pale and washed)
# rather than merely dimming it.
# NOTE: COLOR already ARRIVES holding texture(TEXTURE, UV) * modulate, so this
# works on COLOR in place. Sampling TEXTURE and writing `COLOR = c * COLOR`
# multiplies the texture by itself — squaring a colour makes it both darker and
# MORE saturated, which silently half-undoes the desaturation. Working on COLOR
# also means it is correct on a Control that draws several things (a Button
# drawing an icon over a stylebox), where TEXTURE changes per draw command.
const _WASH_SHADER := """
shader_type canvas_item;
uniform float saturation : hint_range(0.0, 1.0) = 0.35;
uniform float brightness : hint_range(0.0, 2.0) = 0.55;
uniform float lift : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	float g = dot(COLOR.rgb, vec3(0.2126, 0.7152, 0.0722));
	COLOR.rgb = mix(vec3(g), COLOR.rgb, saturation) * brightness;
	COLOR.rgb = mix(COLOR.rgb, vec3(1.0), lift);
}
"""


# The art of `def`, cropped to `region`. Returns null when the def has no usable
# image (blank or the "No match" sentinel the CSV uses), so every caller can
# fall back to whatever it drew before.
static func crop(def: CardDef, region: Rect2i) -> AtlasTexture:
	if def == null:
		return null
	return crop_path(def.image_path, region)


# Same, from a raw CSV image_path ("assets/cards/foo.png", backslashes allowed).
static func crop_path(image_path: String, region: Rect2i) -> AtlasTexture:
	if image_path == "" or image_path == "No match":
		return null
	var res_path := "res://" + image_path.replace("\\", "/")
	if not ResourceLoader.exists(res_path):
		return null
	var tex: Texture2D = load(res_path)
	if tex == null:
		return null
	# A card scanned at a different size would silently crop the wrong area, so
	# the region is scaled to whatever this texture actually is rather than
	# trusted blind. For every shipped card this is the identity.
	var r := Rect2(region)
	if tex.get_width() != CARD_W or tex.get_height() != CARD_H:
		var sx := float(tex.get_width()) / float(CARD_W)
		var sy := float(tex.get_height()) / float(CARD_H)
		r = Rect2(r.position * Vector2(sx, sy), r.size * Vector2(sx, sy))
	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = r
	return atlas


static func wide(def: CardDef) -> AtlasTexture:
	return crop(def, WIDE)


static func tall(def: CardDef) -> AtlasTexture:
	return crop(def, TALL)


# A ShaderMaterial that desaturates, dims and/or lightens whatever it is applied
# to. Give it to a TextureRect showing one of the crops above so text stays
# readable on top, or to a card Button to grey it out.
static func make_wash_material(saturation: float = 0.35,
		brightness: float = 0.55, lift: float = 0.0) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = _WASH_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("saturation", saturation)
	mat.set_shader_parameter("brightness", brightness)
	mat.set_shader_parameter("lift", lift)
	return mat
