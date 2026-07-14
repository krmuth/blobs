# blobs_rules.gd — the Blobs! rules engine (canonical, shippable).
#
# Rules recovered from the 1994 binary (see ../../CLAUDE.md), with the beta's
# bugs fixed by construction. Deterministic and rendering-free: the UI and AI
# both sit on top of this. Coordinates are 0-based (row, col), 0..7.
#
# Recovered rules (routine cited):
#   * 8x8 board, one value per cell.                       (board @ A5 -0x98)
#   * Fixed four-corner opening.                           (PUTBLOBSONBOARD)
#   * distance = Chebyshev max(|dr|,|dc|).                 (THEDISTANCEBETWEENCOORDS)
#   * dist 1 = clone (source stays); 2 = jump (clears).    (PLAYGAME @0x1162)
#   * landing flips occupied 3x3 neighbours to the mover;
#     edges clamped, no wraparound.                        (SWITCHBLOBS/CHECKTHISROW)
#   * turns alternate; most blobs wins.                    (ALTERNATE/GAMEOVER)
#
# Fixes vs. the beta: moves are enumerated so "no move" is explicit and the AI
# can't hang (#1/#2); a stuck side passes and the game still ends (#3); equal
# counts resolve to an explicit TIE (#4).
extends RefCounted

const Move := preload("res://rules/move.gd")

const SIZE := 8
const EMPTY := 0
const P1 := 1
const P2 := 2

const CLONE := "clone"
const JUMP := "jump"

const P1_WINS := "P1"
const P2_WINS := "P2"
const TIE := "TIE"

var board: Array = []
var current: int = P1
var _history: Array = []

func _init() -> void:
	setup()

static func cheb(r1: int, c1: int, r2: int, c2: int) -> int:
	return maxi(abs(r1 - r2), abs(c1 - c2))

static func other(p: int) -> int:
	return P2 if p == P1 else P1

# ---- board access ---------------------------------------------------------
func get_cell(r: int, c: int) -> int:
	return board[r * SIZE + c]

func set_cell(r: int, c: int, v: int) -> void:
	board[r * SIZE + c] = v

func setup() -> void:
	board.resize(SIZE * SIZE)
	board.fill(EMPTY)
	set_cell(0, 0, P1)
	set_cell(SIZE - 1, SIZE - 1, P1)
	set_cell(0, SIZE - 1, P2)
	set_cell(SIZE - 1, 0, P2)
	current = P1
	_history.clear()

# ---- queries --------------------------------------------------------------
func counts() -> Array:
	return [board.count(P1), board.count(P2)]

func empties() -> int:
	return board.count(EMPTY)

func legal_moves(player: int = -1) -> Array:
	if player == -1:
		player = current
	var moves: Array = []
	for sr in range(SIZE):
		for sc in range(SIZE):
			if get_cell(sr, sc) != player:
				continue
			for dr in range(maxi(0, sr - 2), mini(SIZE, sr + 3)):
				for dc in range(maxi(0, sc - 2), mini(SIZE, sc + 3)):
					if get_cell(dr, dc) != EMPTY:
						continue
					var dist := cheb(sr, sc, dr, dc)
					if dist == 1 or dist == 2:  # 0 (self-move) excluded
						moves.append(Move.new(sr, sc, dr, dc))
	return moves

func has_any_move(player: int) -> bool:
	for sr in range(SIZE):
		for sc in range(SIZE):
			if get_cell(sr, sc) != player:
				continue
			for dr in range(maxi(0, sr - 2), mini(SIZE, sr + 3)):
				for dc in range(maxi(0, sc - 2), mini(SIZE, sc + 3)):
					if get_cell(dr, dc) == EMPTY and (cheb(sr, sc, dr, dc) == 1 or cheb(sr, sc, dr, dc) == 2):
						return true
	return false

func is_game_over() -> bool:
	# eliminated, full board, OR neither side can move (the stalemate the beta
	# never handled — fix #3).
	var c := counts()
	if c[0] == 0 or c[1] == 0:
		return true
	if empties() == 0:
		return true
	if not has_any_move(P1) and not has_any_move(P2):
		return true
	return false

func result():
	# P1_WINS / P2_WINS / TIE once over, else null. Empty cells are neutral.
	if not is_game_over():
		return null
	var c := counts()
	if c[0] > c[1]:
		return P1_WINS
	if c[1] > c[0]:
		return P2_WINS
	return TIE

# ---- mutation -------------------------------------------------------------
func _capture(dr: int, dc: int, player: int) -> Array:
	var opp := other(player)
	var flipped: Array = []
	for r in range(maxi(0, dr - 1), mini(SIZE, dr + 2)):
		for c in range(maxi(0, dc - 1), mini(SIZE, dc + 2)):
			if get_cell(r, c) == opp:
				set_cell(r, c, player)
				flipped.append(Vector2i(r, c))
	return flipped

func apply(move) -> void:
	var player := current
	set_cell(move.dr, move.dc, player)
	if move.kind() == JUMP:
		set_cell(move.sr, move.sc, EMPTY)
	var captured := _capture(move.dr, move.dc, player)
	_history.append({"move": move, "captured": captured, "prev": player})
	current = _next_player(player)

func _next_player(mover: int) -> int:
	# Opponent moves next; if they can't, they pass and the mover goes again;
	# if neither can move the game is over.
	var opp := other(mover)
	if is_game_over():
		return opp
	return opp if has_any_move(opp) else mover

func can_undo() -> bool:
	return not _history.is_empty()

# Small, focused queries about the most recent apply() -- e.g. so the UI can
# pick a capture vs. clone vs. jump sound effect -- without exposing the
# broader per-cell "what changed" data an earlier (reverted) attempt needed
# and got wrong; see CLAUDE.md's Juice section for that story.
func last_move_kind() -> String:
	return _history.back()["move"].kind() if not _history.is_empty() else ""

func last_capture_count() -> int:
	return _history.back()["captured"].size() if not _history.is_empty() else 0

# Ordered (row-major NW->N->NE->W->E->SW->S->SE, same order _capture() built
# it in) list of cells the last move flipped -- lets the UI stage the
# capture "wave" effect confirmed from a real emulator recording (see
# CLAUDE.md's Juice section): the original animates this exact scan order at
# a fixed per-slot cadence, not a distance-from-landing wave as it first
# looked like from a distance.
func last_captured_cells() -> Array:
	return _history.back()["captured"] if not _history.is_empty() else []

func last_landing_cell() -> Vector2i:
	if _history.is_empty():
		return Vector2i(-1, -1)
	var m = _history.back()["move"]
	return Vector2i(m.dr, m.dc)

# The colour captured cells held immediately before the last move flipped
# them -- always the mover's opponent, since _capture() only ever flips
# opponent cells.
func last_captured_from() -> int:
	return other(_history.back()["prev"]) if not _history.is_empty() else EMPTY

func undo() -> void:
	var rec = _history.pop_back()
	var m = rec["move"]
	var player: int = rec["prev"]
	for pos in rec["captured"]:
		set_cell(pos.x, pos.y, other(player))
	set_cell(m.dr, m.dc, EMPTY)
	if m.kind() == JUMP:
		set_cell(m.sr, m.sc, player)
	current = player

# ---- debug ----------------------------------------------------------------
func ascii() -> String:
	var glyphs := {EMPTY: ".", P1: "1", P2: "2"}
	var rows: Array = []
	for r in range(SIZE):
		var cells: Array = []
		for c in range(SIZE):
			cells.append(glyphs[get_cell(r, c)])
		rows.append(" ".join(cells))
	return "\n".join(rows)
