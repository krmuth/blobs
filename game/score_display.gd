# score_display.gd — one player's "Player N Blobs" banner + live score,
# rendered with the decoded period sprites (pict banner + cicn digit glyphs +
# a colour swatch icon) rather than plain text. Matches an emulator recording:
# banner on top, then the live digit count next to a static icon of that
# player's colour.
#
# Node structure (banner size, spacing, colour-icon size) lives in
# score_display.tscn -- open it in the editor to adjust those directly.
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

func _load_tex(path: String) -> Texture2D:
	var img := Image.new()
	if img.load(path) != OK:
		return null
	return ImageTexture.create_from_image(img)

func set_banner(path: String) -> void:
	if DisplayServer.get_name() != "headless":
		banner.texture = _load_tex(path)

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
