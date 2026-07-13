# blobs_ai.gd — Phase 4: the computer opponent.
#
# Replaces the beta's DOCOMPUTERMOVE (rejection-sampling with no termination
# guard — bug #1) with an exhaustive, alpha-beta-pruned search over
# BlobsRules.legal_moves(). Because moves are enumerated, it can't hang and
# it can't fall for the sentinel bug (#2): every move gets a real score.
#
# Search note: Blobs has a forced-extra-turn rule (a stuck side passes and
# the same player moves again — BlobsRules._next_player). Textbook negamax
# assumes the side to move alternates every ply and flips score sign
# accordingly; that assumption breaks across a pass. Rather than special-case
# the sign flip, this searches as fixed-perspective minimax with alpha-beta:
# maximize when rules.current == root_player, minimize otherwise, decided
# fresh after every apply(). A pass is then just "the same side maximizes
# again" — no special case needed.
#
# Depth note: branching factor is *not* roughly constant like chess — a
# single blob can have up to 24 destinations, and the midgame (many blobs,
# many empties) is far worse than the 2-blobs-per-side opening. A fixed
# depth tuned against the opening (~1s at depth 4) measured 4-30s at the
# same depth mid-game. So search is iterative-deepening under a wall-clock
# budget: it completes depth 1, then 2, then 3... returning whichever was
# the last depth to finish inside the budget, rather than committing to a
# depth up front and blowing the budget by 10-30x in a bad position.
extends RefCounted

const BlobsGame := preload("res://rules/blobs_rules.gd")

const WIN_SCORE := 1_000_000
const INF := 1e18

const MATERIAL_W := 1
const MOBILITY_W := 8
const CORNER_W := 25
const EDGE_W := 5
const FRONTIER_W := 2

# Difficulty tiers -> {max_depth, budget_ms}, e.g.
# var t = BlobsAI.DIFFICULTIES["hard"]; BlobsAI.new(t.max_depth, t.budget_ms).
# budget_ms bounds wall-clock time per move regardless of game phase; max_depth
# caps search in sparse positions where a depth would otherwise finish
# instantly but isn't meant to look "too far ahead" for the tier.
const DIFFICULTIES := {
	"easy": {"max_depth": 1, "budget_ms": 50},
	"medium": {"max_depth": 3, "budget_ms": 1000},
	"hard": {"max_depth": 5, "budget_ms": 1800},
}

var max_depth: int
var budget_ms: int  # <= 0 means "no time limit, search to max_depth"
var rng := RandomNumberGenerator.new()
var _deadline_msec: int
var _out_of_time: bool

func _init(p_max_depth: int = 3, p_budget_ms: int = -1, p_seed: int = -1) -> void:
	max_depth = p_max_depth
	budget_ms = p_budget_ms
	if p_seed >= 0:
		rng.seed = p_seed
	else:
		rng.randomize()

static func _is_corner(r: int, c: int) -> bool:
	return (r == 0 or r == BlobsGame.SIZE - 1) and (c == 0 or c == BlobsGame.SIZE - 1)

static func _is_edge(r: int, c: int) -> bool:
	return (r == 0 or r == BlobsGame.SIZE - 1 or c == 0 or c == BlobsGame.SIZE - 1) and not _is_corner(r, c)

# One board scan collecting corner/edge/frontier tallies for both sides, so
# evaluate() (called at every leaf) doesn't walk the 64 cells four times over.
func _scan(rules: BlobsGame, for_player: int) -> Dictionary:
	var opp := BlobsGame.other(for_player)
	var d := {"my_corners": 0, "opp_corners": 0, "my_edges": 0, "opp_edges": 0, "my_frontier": 0, "opp_frontier": 0}
	for r in range(BlobsGame.SIZE):
		for c in range(BlobsGame.SIZE):
			var v := rules.get_cell(r, c)
			if v == BlobsGame.EMPTY:
				continue
			var mine := v == for_player
			if _is_corner(r, c):
				if mine: d.my_corners += 1
				else: d.opp_corners += 1
			elif _is_edge(r, c):
				if mine: d.my_edges += 1
				else: d.opp_edges += 1
			var exposed := false
			for dr in range(maxi(0, r - 1), mini(BlobsGame.SIZE, r + 2)):
				for dc in range(maxi(0, c - 1), mini(BlobsGame.SIZE, c + 2)):
					if (dr != r or dc != c) and rules.get_cell(dr, dc) == BlobsGame.EMPTY:
						exposed = true
			if exposed:
				if mine: d.my_frontier += 1
				else: d.opp_frontier += 1
	return d

func evaluate(rules: BlobsGame, for_player: int) -> float:
	if rules.is_game_over():
		var res = rules.result()
		var win_tag := BlobsGame.P1_WINS if for_player == BlobsGame.P1 else BlobsGame.P2_WINS
		if res == win_tag:
			return WIN_SCORE
		if res == BlobsGame.TIE:
			return 0.0
		return -WIN_SCORE

	var opp := BlobsGame.other(for_player)
	var counts := rules.counts()
	var my_count: int = counts[for_player - 1]
	var opp_count: int = counts[opp - 1]
	var my_moves := rules.legal_moves(for_player).size()
	var opp_moves := rules.legal_moves(opp).size()
	var s := _scan(rules, for_player)

	return (MATERIAL_W * float(my_count - opp_count)
		+ MOBILITY_W * float(my_moves - opp_moves)
		+ CORNER_W * float(s.my_corners - s.opp_corners)
		+ EDGE_W * float(s.my_edges - s.opp_edges)
		- FRONTIER_W * float(s.my_frontier - s.opp_frontier))

# Cheap move-ordering score (no simulation) so alpha-beta prunes more:
# favour moves that land on corners and threaten more immediate captures.
func _order_score(rules: BlobsGame, m, mover: int) -> int:
	var opp := BlobsGame.other(mover)
	var threatened := 0
	for dr in range(maxi(0, m.dr - 1), mini(BlobsGame.SIZE, m.dr + 2)):
		for dc in range(maxi(0, m.dc - 1), mini(BlobsGame.SIZE, m.dc + 2)):
			if rules.get_cell(dr, dc) == opp:
				threatened += 1
	var corner_bonus := 5 if _is_corner(m.dr, m.dc) else 0
	var clone_bonus := 1 if m.kind() == BlobsGame.CLONE else 0
	return threatened * 10 + corner_bonus + clone_bonus

func _ordered_moves(rules: BlobsGame, player: int) -> Array:
	var moves := rules.legal_moves(player)
	moves.sort_custom(func(a, b): return _order_score(rules, a, player) > _order_score(rules, b, player))
	return moves

func _alphabeta(rules: BlobsGame, ply: int, alpha: float, beta: float, root_player: int) -> float:
	if ply == 0 or rules.is_game_over():
		return evaluate(rules, root_player)
	if budget_ms > 0 and Time.get_ticks_msec() >= _deadline_msec:
		_out_of_time = true
		return 0.0  # discarded by the caller once _out_of_time is set
	var mover := rules.current
	var maximizing := mover == root_player
	var moves := _ordered_moves(rules, mover)
	var best := -INF if maximizing else INF
	for m in moves:
		rules.apply(m)
		var val := _alphabeta(rules, ply - 1, alpha, beta, root_player)
		rules.undo()
		if _out_of_time:
			return 0.0
		if maximizing:
			best = maxf(best, val)
			alpha = maxf(alpha, best)
		else:
			best = minf(best, val)
			beta = minf(beta, best)
		if alpha >= beta:
			break
	return best

# One depth of root search. Returns null if the clock ran out partway
# through (the caller then keeps the previous depth's result instead).
func _search_at_depth(rules: BlobsGame, moves: Array, ply: int, root_player: int):
	var alpha := -INF
	var beta := INF
	var best_score := -INF
	var best_moves: Array = []
	for m in moves:
		rules.apply(m)
		var val := _alphabeta(rules, ply - 1, alpha, beta, root_player)
		rules.undo()
		if _out_of_time:
			return null
		if val > best_score:
			best_score = val
			best_moves = [m]
		elif val == best_score:
			best_moves.append(m)
		alpha = maxf(alpha, best_score)
	return best_moves

# Returns the chosen Move, or null if the side to move has none (shouldn't
# happen mid-game per BlobsRules' invariant — current always has a move
# unless is_game_over() — but callers should still handle null defensively).
# Searches depth 1, 2, 3... up to max_depth, stopping as soon as budget_ms
# has elapsed; the move returned is from the deepest depth that finished
# inside the budget (see the class-level "Depth note" for why this matters).
func choose_move(rules: BlobsGame):
	var root_player := rules.current
	var moves := _ordered_moves(rules, root_player)
	if moves.is_empty():
		return null
	_deadline_msec = Time.get_ticks_msec() + budget_ms if budget_ms > 0 else -1
	_out_of_time = false
	var best_moves: Array = [moves[0]]  # guaranteed fallback if depth 1 itself times out
	for ply in range(1, max_depth + 1):
		var result = _search_at_depth(rules, moves, ply, root_player)
		if result == null:
			break
		best_moves = result
		if budget_ms > 0 and Time.get_ticks_msec() >= _deadline_msec:
			break
	return best_moves[rng.randi() % best_moves.size()]
