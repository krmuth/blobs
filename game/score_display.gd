# score_display.gd — one player's "Player N Blobs" banner + live score,
# rendered with the decoded period sprites (pict banner + cicn digit glyphs)
# rather than plain text. Matches the layout confirmed in an emulator
# recording: banner image on top, digit sprites for the live count below it.
extends VBoxContainer

const DIGIT_COUNT := 10

# Native sprite sizes (banner 255x40-ish, digits 20x32) read as illegibly
# tiny next to the board, which the AspectRatioContainer scales up to fill
# the window -- only the score panel was left at 1:1. Scale both up together
# so they read as one consistent piece of UI instead of a tiny afterthought.
const SCALE := 1.8

var banner: TextureRect
var score_row: HBoxContainer
var _digit_frames: Array[Texture2D] = []

func _ready() -> void:
	alignment = BoxContainer.ALIGNMENT_CENTER

	banner = TextureRect.new()
	banner.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	banner.custom_minimum_size = Vector2(0, 40 * SCALE)
	banner.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(banner)

	score_row = HBoxContainer.new()
	score_row.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(score_row)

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

func set_score(n: int) -> void:
	for child in score_row.get_children():
		child.queue_free()
	if _digit_frames.size() < DIGIT_COUNT:
		return
	for ch in str(n):
		var tr := TextureRect.new()
		tr.texture = _digit_frames[ch.to_int()]
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tr.custom_minimum_size = Vector2(20 * SCALE, 32 * SCALE)
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		score_row.add_child(tr)
