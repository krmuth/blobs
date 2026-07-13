# board_controller.gd — hot-seat interaction logic, kept separate from drawing
# so it can be unit-tested headless (the separation the 1994 app never had).
#
# Tap flow: tap your own blob to select it (its legal clone/jump targets light
# up); tap a lit target to move; tap another of your blobs to reselect; tap
# anywhere else to deselect. The turn switches automatically (rules engine).
extends RefCounted

const BlobsGame := preload("res://rules/blobs_rules.gd")

# Which decoded sprite represents each player (green vs blue — clear and
# reasonably colour-blind friendly). The original offered 8 colours; a colour
# picker can come later.
const P1_SPRITE := "res://assets/sprites/cicn_200.png"
const P2_SPRITE := "res://assets/sprites/cicn_300.png"

var game
var selected               # Vector2i(row, col) or null
var targets: Dictionary = {}   # Vector2i(dst) -> "clone" | "jump"

func _init() -> void:
	game = BlobsGame.new()
	selected = null

# ---- thin pass-throughs the view/UI use ----------------------------------
func current() -> int: return game.current
func counts() -> Array: return game.counts()
func is_over() -> bool: return game.is_game_over()
func result(): return game.result()
func cell(r: int, c: int) -> int: return game.get_cell(r, c)

func _recompute_targets() -> void:
	targets.clear()
	if selected == null:
		return
	for m in game.legal_moves(game.current):
		if m.sr == selected.x and m.sc == selected.y:
			targets[Vector2i(m.dr, m.dc)] = m.kind()

# Returns a short outcome tag so the UI knows whether to redraw:
# "select" / "reselect" / "move" / "deselect" / "ignore" / "over".
func tap(r: int, c: int) -> String:
	if game.is_game_over():
		return "over"
	var here := Vector2i(r, c)
	if selected == null:
		if game.get_cell(r, c) == game.current:
			selected = here
			_recompute_targets()
			return "select"
		return "ignore"
	if targets.has(here):
		for m in game.legal_moves(game.current):
			if m.sr == selected.x and m.sc == selected.y and m.dr == r and m.dc == c:
				game.apply(m)
				break
		selected = null
		targets.clear()
		return "move"
	if game.get_cell(r, c) == game.current:
		selected = here
		_recompute_targets()
		return "reselect"
	selected = null
	targets.clear()
	return "deselect"

# Applies one AI-chosen move for the side to move. Returns "move" (applied),
# "over" (game already ended), or "ignore" (defensive: AI found no move,
# which shouldn't happen mid-game per BlobsRules' invariant).
func ai_turn(ai) -> String:
	if game.is_game_over():
		return "over"
	var m = ai.choose_move(game)
	if m == null:
		return "ignore"
	game.apply(m)
	selected = null
	targets.clear()
	return "move"

func restart() -> void:
	game.setup()
	selected = null
	targets.clear()
