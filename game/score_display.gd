# score_display.gd — one player's "Player N Blobs" banner + live score,
# rendered with the decoded period sprites (pict banner + cicn digit glyphs +
# a colour swatch icon) rather than plain text. Matches an emulator recording:
# banner on top, then the live digit count next to a static icon of that
# player's colour.
#
# Node structure (banner size, spacing, colour-icon size) lives in
# score_display.tscn -- open it in the editor to adjust those directly.
# The banner texture is a fixed per-instance scene resource (P1/P2 always use
# their own pict_129/130, never randomized) set directly on main.tscn's
# P1Score/P2Score overrides, not loaded by this script -- so it's visible at
# design time without needing Play. ColorIcon/DigitsRow *do* still need a
# script (their content is randomized/live), but score_display.tscn gives
# them design-time placeholder content too (see set_color_icon/set_score
# below, which just replace that placeholder at runtime).
# digit_scale below is exported so the one runtime-computed size (digit
# glyphs are (re)created per score) is still adjustable from the Inspector
# without touching code.
extends VBoxContainer

const DIGIT_COUNT := 10

@export var digit_scale: float = 1.8

@onready var banner: TextureRect = $Banner
@onready var digits_row: HBoxContainer = $ScoreRow/DigitsRow
@onready var color_icon: TextureRect = $ScoreRow/ColorIcon

var _digit_frames: Array[Texture2D] = []

func _ready() -> void:
	if DisplayServer.get_name() != "headless":
		for i in range(DIGIT_COUNT):
			_digit_frames.append(_load_tex("res://assets/sprites/cicn_%d.png" % (1000 + i)))

# The banner is also set as a per-instance scene resource in main.tscn (kept
# for design-time visibility in the editor's 2D canvas without pressing
# Play), but that override was found to be silently dropped by the actual
# `--export-release` step specifically (confirmed: a plain headless load()
# of main.tscn resolves it fine, but the exported Web build's own texture
# read came back null) -- an export-time quirk with per-instance property
# overrides on an instanced sub-scene, not a loading/packing problem (the
# asset itself is correctly packed either way). Calling this once at
# startup (main.gd's _ready(), P1/P2 banners are fixed, never randomized)
# sets it the same reliable load()-based way every other runtime texture in
# this project already uses, so it can't silently vanish in an export again.
func set_banner(path: String) -> void:
	if DisplayServer.get_name() != "headless":
		banner.texture = _load_tex(path)

# load(), not Image.new().load() -- see board_view.gd's _load_tex() for why
# (raw source PNGs aren't packed into an exported build; this silently
# failed for every sprite in the Web export).
func _load_tex(path: String) -> Texture2D:
	var tex := load(path) as Texture2D
	if tex == null:
		push_error("score_display: could not load " + path)
	return tex

# Static icon of the player's current colour (e.g. res://assets/sprites/cicn_600.png
# for purple) -- re-call whenever colours are randomized (BoardController.restart()).
func set_color_icon(path: String) -> void:
	if DisplayServer.get_name() != "headless":
		color_icon.texture = _load_tex(path)

func set_score(n: int) -> void:
	for child in digits_row.get_children():
		child.queue_free()
	if _digit_frames.size() < DIGIT_COUNT:
		return
	for ch in str(n):
		var tr := TextureRect.new()
		tr.texture = _digit_frames[ch.to_int()]
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.custom_minimum_size = Vector2(20 * digit_scale, 32 * digit_scale)
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		digits_row.add_child(tr)
