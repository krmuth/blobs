# board_view.gd — draws the 8x8 board and the blob sprites, and turns taps into
# (row, col). Responsive: the board is recomputed from the control's size every
# draw, so it fits any screen (the fix for the beta's fixed-size window). All
# game logic lives in the controller; this node only renders and forwards taps.
extends Control

const BoardController := preload("res://board_controller.gd")

signal tapped(r: int, c: int)

var controller                 # set by main.gd
var _tex_p1: Texture2D
var _tex_p2: Texture2D

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST   # crisp pixel art
	resized.connect(queue_redraw)
	if DisplayServer.get_name() != "headless":            # no textures needed headless
		_tex_p1 = _load_tex(BoardController.P1_SPRITE)
		_tex_p2 = _load_tex(BoardController.P2_SPRITE)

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

func _draw() -> void:
	if controller == null:
		return
	var m := _metrics()
	var cell: float = m["cell"]
	var ox: float = m["ox"]
	var oy: float = m["oy"]
	var light := Color(0.90, 0.91, 0.94)
	var dark := Color(0.82, 0.84, 0.89)
	var grid := Color(0.60, 0.63, 0.70)
	for r in range(8):
		for c in range(8):
			var p := Vector2(ox + c * cell, oy + r * cell)
			var rect := Rect2(p, Vector2(cell, cell))
			draw_rect(rect, light if (r + c) % 2 == 0 else dark, true)
			draw_rect(rect, grid, false, 1.0)
			var key := Vector2i(r, c)
			if controller.selected != null and controller.selected == key:
				draw_rect(rect.grow(-2.0), Color(1, 0.85, 0.2), false, 3.0)
			elif controller.targets.has(key):
				var clone: bool = controller.targets[key] == "clone"
				var col := Color(0.25, 0.78, 0.4, 0.5) if clone else Color(0.35, 0.6, 1.0, 0.5)
				draw_rect(rect.grow(-cell * 0.30), col, true)
			var v: int = controller.cell(r, c)
			if v != 0:
				var tex: Texture2D = _tex_p1 if v == 1 else _tex_p2
				if tex != null:
					var pad := cell * 0.08
					draw_texture_rect(tex, Rect2(p + Vector2(pad, pad), Vector2(cell - 2 * pad, cell - 2 * pad)), false)

func _gui_input(event: InputEvent) -> void:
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
