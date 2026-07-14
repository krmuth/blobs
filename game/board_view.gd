# board_view.gd — draws the 8x8 board and the blob sprites, and turns taps into
# (row, col). Responsive: the board is recomputed from the control's size every
# draw, so it fits any screen (the fix for the beta's fixed-size window). All
# game logic lives in the controller; this node only renders and forwards taps.
#
# @tool so _draw() also runs in the editor's design-time 2D view (it normally
# wouldn't -- Godot only calls _draw()/_ready() for @tool scripts). Without a
# real controller (only set by main.gd at actual runtime, which doesn't run in
# the plain editor canvas) there's nothing real to draw, so _draw() falls back
# to a static four-corner preview -- just enough to judge the board's size and
# proportions while editing, not real game state.
@tool
extends Control

const BoardController := preload("res://board_controller.gd")

# Confirmed against the disassembly (SHOWWINNER, see CLAUDE.md): each colour's
# 3 cicn frames (e.g. green 200/201/202) are a subtle idle jiggle -- real
# pixel differences across all three, not duplicates -- shown while a blob is
# selected. The separate 19-frame 3000-series is a DIFFERENT, confirmed-real
# animation that plays once in the win screen, not on the board; see main.gd.
# Speed measured from a real emulator recording: diffing every native frame
# (~120fps) in the selected cell showed a consistent pixel-level change (a
# subtle top/bottom squash-bounce) roughly every 87ms -- ~11.4fps, not the
# 6fps first guessed here.
const JIGGLE_FPS := 11.4

signal tapped(r: int, c: int)

var controller                 # set by main.gd
var _tex_p1_frames: Array[Texture2D] = []
var _tex_p2_frames: Array[Texture2D] = []
var _jiggle_t := 0.0

func _ready() -> void:
	resized.connect(queue_redraw)
	reload_colors()

# (Re)loads each player's 3 jiggle frames from the controller's current
# colour choice. Called on startup and again whenever main.gd restarts the
# game, since colours are randomized per game (BoardController._randomize_colors()).
func reload_colors() -> void:
	if DisplayServer.get_name() == "headless" or controller == null:  # no textures needed headless
		return
	_tex_p1_frames.clear()
	_tex_p2_frames.clear()
	for i in range(3):
		_tex_p1_frames.append(_load_tex("res://assets/sprites/cicn_%d.png" % (controller.p1_color_base + i)))
		_tex_p2_frames.append(_load_tex("res://assets/sprites/cicn_%d.png" % (controller.p2_color_base + i)))

func _process(delta: float) -> void:
	if controller != null and controller.selected != null:
		_jiggle_t += delta
		queue_redraw()

func _load_tex(path: String) -> Texture2D:
	var img := Image.new()
	if img.load(path) != OK:
		push_error("board_view: could not load " + path)
		return null
	return ImageTexture.create_from_image(img)

func _metrics() -> Dictionary:
	var cell: float = floor(min(size.x, size.y) / 8.0)
	var span: float = cell * 8.0
	return {"cell": cell, "ox": (size.x - span) / 2.0, "oy": (size.y - span) / 2.0}

const _PREVIEW_CORNERS := {
	Vector2i(0, 0): 1, Vector2i(7, 7): 1,
	Vector2i(0, 7): 2, Vector2i(7, 0): 2,
}

func _draw() -> void:
	var editor_preview := controller == null and Engine.is_editor_hint()
	if controller == null and not editor_preview:
		return
	var m := _metrics()
	var cell: float = m["cell"]
	var ox: float = m["ox"]
	var oy: float = m["oy"]
	# Plain white cells with a thin grid, matching the decoded empty-cell
	# sprite (cicn_128) and confirmed against an emulator recording -- the
	# original never had an alternating checkerboard.
	var cell_fill := Color(1, 1, 1)
	var grid := Color(0, 0, 0)
	for r in range(8):
		for c in range(8):
			var p := Vector2(ox + c * cell, oy + r * cell)
			var rect := Rect2(p, Vector2(cell, cell))
			draw_rect(rect, cell_fill, true)
			draw_rect(rect, grid, false, 1.0)
			var key := Vector2i(r, c)
			if editor_preview:
				_draw_preview_piece(key, p, cell)
				continue
			if controller.selected != null and controller.selected == key:
				draw_rect(rect.grow(-2.0), Color(1, 0.85, 0.2), false, 3.0)
			var v: int = controller.cell(r, c)
			if v != 0:
				var frames := _tex_p1_frames if v == 1 else _tex_p2_frames
				var tex: Texture2D = null
				if frames.size() == 3:
					var idx := 0
					if key == controller.selected:
						idx = int(_jiggle_t * JIGGLE_FPS) % 3
					tex = frames[idx]
				if tex != null:
					var pad := cell * 0.08
					draw_texture_rect(tex, Rect2(p + Vector2(pad, pad), Vector2(cell - 2 * pad, cell - 2 * pad)), false)

# Editor-only placeholder: no live controller/textures exist at design time,
# so this just draws flat-coloured circles at the fixed four-corner opening
# (real colours are randomized per game, chosen only at runtime) -- enough to
# judge the board's size/spacing while editing, not accurate game state.
func _draw_preview_piece(key: Vector2i, p: Vector2, cell: float) -> void:
	if not _PREVIEW_CORNERS.has(key):
		return
	var color := Color(0.2, 0.7, 0.2) if _PREVIEW_CORNERS[key] == 1 else Color(0.2, 0.4, 0.9)
	draw_circle(p + Vector2(cell, cell) / 2.0, cell * 0.4, color)

func _gui_input(event: InputEvent) -> void:
	if Engine.is_editor_hint():
		return
	var pos
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		pos = event.position
	elif event is InputEventScreenTouch and event.pressed:
		pos = event.position
	else:
		return
	var m := _metrics()
	var c := int(floor((pos.x - m["ox"]) / m["cell"]))
	var r := int(floor((pos.y - m["oy"]) / m["cell"]))
	if r >= 0 and r < 8 and c >= 0 and c < 8:
		tapped.emit(r, c)
