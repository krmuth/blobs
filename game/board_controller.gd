# board_controller.gd — hot-seat interaction logic, kept separate from drawing
# so it can be unit-tested headless (the separation the 1994 app never had).
#
# Tap flow: tap your own blob to select it (its legal clone/jump targets light
# up); tap a lit target to move; tap another of your blobs to reselect; tap
# anywhere else to deselect. The turn switches automatically (rules engine).
extends RefCounted

const BlobsGame := preload("res://rules/blobs_rules.gd")

# Default reference sprite paths -- used by preview_render.gd's static offline
# renderer, which isn't tied to a live game's randomized colours. A running
# game uses p1_color_base/p2_color_base below instead.
const P1_SPRITE := "res://assets/sprites/cicn_200.png"
const P2_SPRITE := "res://assets/sprites/cicn_300.png"

# The 9 selectable colours' cicn base ids (each has 3 frames: base, base+1,
# base+2 -- see CLAUDE.md's cicn inventory). 600 (purple, #9900ff) was
# originally miscategorized here as "Specials" -- a real emulator recording
# showed a purple-vs-orange game, and the manifest confirms 600-602 has the
# exact same 3-frame/pixel-count structure as every other colour.
const COLOR_BASES := [100, 200, 300, 400, 500, 600, 700, 800, 900]

# Pairs too close in hue/lightness to tell apart at a glance -- measured as
# Euclidean RGB distance between each colour's actual decoded pixels
# (assets/sprites/manifest.json top_colors): yellow/orange (102.0),
# red/orange (103.4), and gray/white (117.8) are far closer together than
# every other pair (next closest, blue/purple, is 161.3), so those three are
# excluded from the random pairing. Symmetric entries so a simple .has()
# lookup works either way.
const LOW_CONTRAST_PAIRS := {
	"100-500": true, "500-100": true,   # yellow/orange
	"400-500": true, "500-400": true,   # red/orange
	"700-900": true, "900-700": true,   # gray/white
}

var game
var selected               # Vector2i(row, col) or null
var targets: Dictionary = {}   # Vector2i(dst) -> "clone" | "jump"
var p1_color_base := 600   # purple -- fixed default on first load, not randomized
var p2_color_base := 200   # green

func _init() -> void:
	game = BlobsGame.new()
	selected = null
	# Colours stay purple/green on first load -- randomization only kicks in
	# from "New game" onward (restart(), below).

func _randomize_colors() -> void:
	var bases := COLOR_BASES.duplicate()
	while true:
		bases.shuffle()
		if not LOW_CONTRAST_PAIRS.has("%d-%d" % [bases[0], bases[1]]):
			break
	p1_color_base = bases[0]
	p2_color_base = bases[1]

# ---- thin pass-throughs the view/UI use ----------------------------------
func current() -> int: return game.current
func counts() -> Array: return game.counts()
func is_over() -> bool: return game.is_game_over()
func result(): return game.result()
func cell(r: int, c: int) -> int: return game.get_cell(r, c)
func last_move_kind() -> String: return game.last_move_kind()
func last_capture_count() -> int: return game.last_capture_count()
func last_captured_cells() -> Array: return game.last_captured_cells()
func last_landing_cell() -> Vector2i: return game.last_landing_cell()
func last_captured_from() -> int: return game.last_captured_from()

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
# which shouldn't happen mid-game per BlobsRules' invariant). Immediate --
# for the "jiggle the blob before it moves" UI flow, use ai_select() +
# ai_commit_move() instead so the source cell is visibly selected in between.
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

var _pending_ai_move  # Move staged by ai_select(), consumed by ai_commit_move()

# Computes the AI's move and selects its source cell (so the view jiggles it,
# same as a human selection) WITHOUT applying it yet. Returns false if the
# side to move has none (shouldn't happen mid-game per BlobsRules' invariant).
func ai_select(ai) -> bool:
	if game.is_game_over():
		return false
	var m = ai.choose_move(game)
	if m == null:
		return false
	_pending_ai_move = m
	selected = Vector2i(m.sr, m.sc)
	_recompute_targets()
	return true

# Applies the move ai_select() staged. Returns "move" (applied) or "over"
# (game ended, or ai_select() was never called / found nothing to stage).
func ai_commit_move() -> String:
	if game.is_game_over() or _pending_ai_move == null:
		_pending_ai_move = null
		selected = null
		targets.clear()
		return "over"
	game.apply(_pending_ai_move)
	_pending_ai_move = null
	selected = null
	targets.clear()
	return "move"

func can_undo() -> bool: return game.can_undo()

# Undoes the single most recent move (whoever made it -- human or AI), and
# clears any in-flight selection/staged-AI-move state. Returns false if there
# was nothing to undo.
func undo_last_move() -> bool:
	if not game.can_undo():
		return false
	game.undo()
	selected = null
	targets.clear()
	_pending_ai_move = null
	return true

func restart() -> void:
	game.setup()
	selected = null
	targets.clear()
	_randomize_colors()
