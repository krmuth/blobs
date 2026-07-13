# preview_render.gd — headless renderer that composites the REAL decoded
# sprites over a board for given engine states, and saves PNGs. Works without a
# GPU/display (pure Image ops), so it doubles as a visual check that the sprites
# + rules + interaction all line up. Uses the same controller the game uses.
# Run: godot --headless --path game --script res://preview_render.gd
extends SceneTree

const BlobsGame := preload("res://rules/blobs_rules.gd")
const BoardController := preload("res://board_controller.gd")

const CELL := 88
const OUT := "res://.preview"

func _load(path: String) -> Image:
	var im := Image.new()
	im.load(path)
	im.convert(Image.FORMAT_RGBA8)
	return im

func _overlay(dst: Image, rect: Rect2i, col: Color) -> void:
	var tile := Image.create(rect.size.x, rect.size.y, false, Image.FORMAT_RGBA8)
	tile.fill(col)
	dst.blend_rect(tile, Rect2i(0, 0, rect.size.x, rect.size.y), rect.position)

func _frame(dst: Image, x: int, y: int, s: int, col: Color, t: int) -> void:
	dst.fill_rect(Rect2i(x, y, s, t), col)
	dst.fill_rect(Rect2i(x, y + s - t, s, t), col)
	dst.fill_rect(Rect2i(x, y, t, s), col)
	dst.fill_rect(Rect2i(x + s - t, y, t, s), col)

func render(ctl: BoardController) -> Image:
	var span := CELL * 8
	var img := Image.create(span, span, false, Image.FORMAT_RGBA8)
	var light := Color(0.90, 0.91, 0.94)
	var dark := Color(0.82, 0.84, 0.89)
	var grid := Color(0.60, 0.63, 0.70)
	var pad := int(CELL * 0.09)
	var bsize := CELL - 2 * pad
	var p1 := _load(BoardController.P1_SPRITE); p1.resize(bsize, bsize, Image.INTERPOLATE_NEAREST)
	var p2 := _load(BoardController.P2_SPRITE); p2.resize(bsize, bsize, Image.INTERPOLATE_NEAREST)
	for r in range(8):
		for c in range(8):
			var x := c * CELL
			var y := r * CELL
			img.fill_rect(Rect2i(x, y, CELL, CELL), light if (r + c) % 2 == 0 else dark)
			_frame(img, x, y, CELL, grid, 1)
			var key := Vector2i(r, c)
			if ctl.selected != null and ctl.selected == key:
				_frame(img, x, y, CELL, Color(1, 0.85, 0.2), 4)
			elif ctl.targets.has(key):
				var clone: bool = ctl.targets[key] == "clone"
				var inset := int(CELL * 0.30)
				var col := Color(0.25, 0.78, 0.4, 0.55) if clone else Color(0.35, 0.6, 1.0, 0.55)
				_overlay(img, Rect2i(x + inset, y + inset, CELL - 2 * inset, CELL - 2 * inset), col)
			var v: int = ctl.game.get_cell(r, c)
			if v != 0:
				img.blend_rect(p1 if v == 1 else p2, Rect2i(0, 0, bsize, bsize), Vector2i(x + pad, y + pad))
	return img

# Board image + a "Player N Wins!" banner strip on top, same asset/layout
# main.gd's winner_banner TextureRect uses (Phase 5).
func render_with_win_banner(ctl: BoardController, banner_id: int) -> Image:
	var board := render(ctl)
	var banner := _load("res://assets/backgrounds/pict_%d.png" % banner_id)
	var banner_h := int(board.get_width() * banner.get_height() / float(banner.get_width()))
	var out := Image.create(board.get_width(), board.get_height() + banner_h + 8, false, Image.FORMAT_RGBA8)
	out.fill(Color(1, 1, 1))
	banner.resize(board.get_width(), banner_h, Image.INTERPOLATE_NEAREST)
	out.blend_rect(banner, Rect2i(0, 0, banner.get_width(), banner.get_height()), Vector2i(0, 0))
	out.blend_rect(board, Rect2i(0, 0, board.get_width(), board.get_height()), Vector2i(0, banner_h + 8))
	return out

func _save(img: Image, name: String) -> void:
	img.save_png("%s/%s.png" % [OUT, name])
	print("  wrote ", ProjectSettings.globalize_path("%s/%s.png" % [OUT, name]))

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))

	# 1) opening position
	var a := BoardController.new()
	_save(render(a), "1_opening")

	# 2) a selected P1 corner blob with its clone (green) / jump (blue) targets lit
	var b := BoardController.new()
	b.tap(0, 0)
	_save(render(b), "2_select")

	# 3) a mid-game state reached through the controller, ending on a capture
	var c := BoardController.new()
	var script: Array = [           # (r,c) taps: select then target, alternating players
		[0, 0], [1, 1],             # P1 clone -> (1,1)
		[0, 7], [1, 6],             # P2 clone -> (1,6)
		[7, 7], [6, 6],             # P1 clone -> (6,6)
		[7, 0], [6, 1],             # P2 clone -> (6,1)
		[1, 1], [2, 2],             # P1 clone -> (2,2)
		[1, 6], [2, 6],             # P2 clone -> (2,6)
		[2, 2], [2, 4],             # P1 jump -> (2,4): lands next to P2 at (1,6)? no; just spread
	]
	for t in script:
		c.tap(t[0], t[1])
	_save(render(c), "3_midgame")

	# 4) win banner: force a P1-elimination-of-P2 state and render the banner
	# main.gd shows via winner_banner (Phase 5).
	var e := BoardController.new()
	e.game.board.fill(BlobsGame.P1)
	e.game.set_cell(0, 0, BlobsGame.P2)
	print("  win banner preview state: over=", e.is_over(), " result=", e.result())
	_save(render_with_win_banner(e, 600), "4_p1_wins")

	print("main preview render OK — counts opening ", a.counts(), ", midgame ", c.counts())
	quit(0)
