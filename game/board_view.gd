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

# Blob sprite size as a fraction of its cell -- 1.0 minus 2x this padding.
const BLOB_PAD_RATIO := 0.04

# cicn_128's actual border: sampled directly from the decoded PNG -- col 0 is
# solid black, col 1 is gray, col 2 is already alpha-0 (transparent interior
# starts there). Used as the nine-patch margin so the border stays this
# native width regardless of how large a cell is stretched.
const CELL_BORDER_PX := 2.0

# Capture "wave": the original flips a captured 3x3 neighbourhood one cell at
# a time in a fixed row-major scan (NW,N,NE,W,center,E,SW,S,SE -- clamped at
# board edges), not the distance-from-landing wave it first looked like.
# Confirmed by frame-by-frame diffing two real captures in an emulator
# recording (see CLAUDE.md's Juice section): consecutive scan slots are
# ~67ms apart (measured 65-67ms per step across both captures), including
# slots that produce no visible change (the landing cell itself, or a
# neighbour that didn't need flipping) -- which is why the gap between two
# visible flips sometimes doubles. CAPTURE_WAVE_SLOT_SEC replicates that
# fixed per-slot cadence pattern, but deliberately faster than the measured
# ~67ms/slot (1/15s) -- the author felt the historically-accurate speed read
# as sluggish next to the rest of the game's pacing, so this is a knowing
# departure from the recovered cadence for game feel, not a re-measurement.
# Tuned down repeatedly (1/15 -> 1/25 -> 1/45 -> 1/90) after live feedback --
# the last round specifically because a full 3x3 wave's fixed ~200ms total
# (9 slots at 1/45s) could end up *longer* than the AI's own move-decision
# pause on faster difficulty tiers (easy budgets only 50ms), so the capture
# animation trailed awkwardly after an already-fast AI move. At 1/90s a full
# wave is ~100ms, comfortably under even the fastest AI turn.
const CAPTURE_WAVE_SLOT_SEC := 1.0 / 90.0

signal tapped(r: int, c: int)

var controller                 # set by main.gd
var _tex_p1_frames: Array[Texture2D] = []
var _tex_p2_frames: Array[Texture2D] = []
var _tex_cell: Texture2D
var _jiggle_t := 0.0

var _wave_captured: Dictionary = {}   # Vector2i -> true, cells this wave will flip
var _wave_scan: Array = []            # full in-bounds 3x3 scan order around the landing cell
var _wave_old_owner := 0              # colour to show for not-yet-revealed captured cells
var _wave_t := 0.0
var _wave_active := false

func _ready() -> void:
	resized.connect(queue_redraw)
	if DisplayServer.get_name() != "headless":
		_tex_cell = _load_tex("res://assets/sprites/cicn_128.png")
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

# Starts the capture wave after a move that flipped >=1 cell. landing is the
# move's destination cell; captured_cells is last_captured_cells() (already
# in the right row-major scan order); old_owner is last_captured_from().
func start_capture_wave(landing: Vector2i, captured_cells: Array, old_owner: int) -> void:
	_wave_captured.clear()
	for cell in captured_cells:
		_wave_captured[cell] = true
	_wave_scan.clear()
	for dr in range(-1, 2):
		for dc in range(-1, 2):
			var r := landing.x + dr
			var c := landing.y + dc
			if r >= 0 and r < 8 and c >= 0 and c < 8:
				_wave_scan.append(Vector2i(r, c))
	_wave_old_owner = old_owner
	_wave_t = 0.0
	_wave_active = not _wave_captured.is_empty()
	queue_redraw()

func _process(delta: float) -> void:
	if controller != null and controller.selected != null:
		_jiggle_t += delta
		queue_redraw()
	if _wave_active:
		_wave_t += delta
		if int(_wave_t / CAPTURE_WAVE_SLOT_SEC) >= _wave_scan.size():
			_wave_active = false
			_wave_captured.clear()
		queue_redraw()

# load(), not Image.new().load() -- the latter opens the raw source PNG file
# directly off disk, which only exists during editor/dev runs (the project
# folder mounted as res://). An exported build only packs the *imported*
# texture resource, not the original source file, so Image.load() silently
# fails at runtime in any real export (confirmed via a Web export's browser
# console: "Error opening file 'res://assets/sprites/cicn_128.png'" for
# every sprite, which is why the board didn't render at all) -- load() goes
# through the standard resource/import pipeline instead, which is what
# actually ships.
func _load_tex(path: String) -> Texture2D:
	var tex := load(path) as Texture2D
	if tex == null:
		push_error("board_view: could not load " + path)
	return tex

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
	# Each cell is the actual decoded empty-cell sprite (cicn_128), not a
	# hand-drawn flat black line -- its real pixels are a two-tone bevel (a
	# 1px black outer line, then a 1px gray inner line, confirmed by sampling
	# the decoded PNG directly) around a transparent center, letting the
	# white Background show through. Hand-drawing a single flat black line
	# was a plausible-looking invention, not what the original actually
	# rendered. Drawn as a nine-patch (CELL_BORDER_PX fixed at each edge,
	# only the transparent middle stretches) rather than a plain stretched
	# blit -- a cell is much bigger than the sprite's native 36x36, and a
	# plain stretch scales the border pixels up right along with it, making
	# the grid look thick/blurry instead of a crisp, constant-width line.
	for r in range(8):
		for c in range(8):
			var p := Vector2(ox + c * cell, oy + r * cell)
			var rect := Rect2(p, Vector2(cell, cell))
			if _tex_cell != null:
				RenderingServer.canvas_item_add_nine_patch(
					get_canvas_item(), rect, Rect2(Vector2.ZERO, _tex_cell.get_size()),
					_tex_cell.get_rid(), Vector2(CELL_BORDER_PX, CELL_BORDER_PX),
					Vector2(CELL_BORDER_PX, CELL_BORDER_PX))
			else:
				draw_rect(rect, Color(1, 1, 1), true)
			var key := Vector2i(r, c)
			if editor_preview:
				_draw_preview_piece(key, p, cell)
				continue
			if controller.selected != null and controller.selected == key:
				draw_rect(rect.grow(-2.0), Color(1, 0.85, 0.2), false, 3.0)
			var v: int = controller.cell(r, c)
			if _wave_active and _wave_captured.has(key):
				var slots_elapsed := int(_wave_t / CAPTURE_WAVE_SLOT_SEC)
				if _wave_scan.find(key) >= slots_elapsed:
					v = _wave_old_owner
			if v != 0:
				var frames := _tex_p1_frames if v == 1 else _tex_p2_frames
				var tex: Texture2D = null
				if frames.size() == 3:
					var idx := 0
					if key == controller.selected:
						idx = int(_jiggle_t * JIGGLE_FPS) % 3
					tex = frames[idx]
				if tex != null:
					var pad := cell * BLOB_PAD_RATIO
					draw_texture_rect(tex, Rect2(p + Vector2(pad, pad), Vector2(cell - 2 * pad, cell - 2 * pad)), false)

# Editor-only placeholder: no live controller/textures exist at design time,
# so this just draws flat-coloured circles at the fixed four-corner opening
# (real colours are randomized per game, chosen only at runtime) -- enough to
# judge the board's size/spacing while editing, not accurate game state.
func _draw_preview_piece(key: Vector2i, p: Vector2, cell: float) -> void:
	if not _PREVIEW_CORNERS.has(key):
		return
	var color := Color(0.2, 0.7, 0.2) if _PREVIEW_CORNERS[key] == 1 else Color(0.2, 0.4, 0.9)
	draw_circle(p + Vector2(cell, cell) / 2.0, cell * (0.5 - BLOB_PAD_RATIO), color)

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
