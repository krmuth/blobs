# Executable spec for the Blobs! AI (Phase 4). Confirms bug fixes #1/#2 hold
# (enumerated search never hangs, never discards a real scoring move) and
# that the search/eval actually plays well, not just legally.
# Run: godot --headless --path game --script res://ai/test_blobs_ai.gd
extends SceneTree

const BlobsGame := preload("res://rules/blobs_rules.gd")
const BlobsAI := preload("res://ai/blobs_ai.gd")

var _passed := 0
var _failed := 0
var _section := ""

func check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		print("  FAIL [%s] %s" % [_section, msg])

func blank(cur: int = BlobsGame.P1) -> BlobsGame:
	var g := BlobsGame.new()
	g.board.fill(BlobsGame.EMPTY)
	g.current = cur
	g._history.clear()
	return g

# --------------------------------------------------------------------------
func test_always_returns_legal_move() -> void:
	_section = "no-hang (bug #1)"
	var ai := BlobsAI.new(2, -1, 1)
	var g := BlobsGame.new()
	var guard := 0
	while not g.is_game_over() and guard < 4000:
		var m = ai.choose_move(g)
		check(m != null, "AI returned a move while game is ongoing")
		var legal := g.legal_moves(g.current)
		var is_legal := false
		for lm in legal:
			if lm.sr == m.sr and lm.sc == m.sc and lm.dr == m.dr and lm.dc == m.dc:
				is_legal = true
				break
		check(is_legal, "chosen move is in legal_moves()")
		g.apply(m)
		guard += 1
	check(guard < 4000, "game terminated (no infinite loop)")
	check(g.is_game_over(), "game reached a real end state")

func test_prefers_real_capture_over_sentinel_zero() -> void:
	# Bug #2: the beta initialised best-score to 0 and used a truthiness
	# check, so a real 0-capture move could beat an actually-scored move.
	# Here P1 has both non-capturing clone destinations and capturing ones
	# available (landing next to the lone P2 blob flips it). A depth-1 AI
	# must prefer a capture — there's no sentinel to confuse it because
	# every move, including legitimate zero-capture ones, gets a real score.
	_section = "sentinel bug (bug #2)"
	var g := blank()
	g.set_cell(3, 3, BlobsGame.P1)
	g.set_cell(3, 4, BlobsGame.P2)  # adjacent: capturable by several clone destinations
	g.set_cell(7, 0, BlobsGame.P2)  # keeps P2 count nonzero after the capture
	var ai := BlobsAI.new(1, -1, 2)
	var before := g.counts()
	var m = ai.choose_move(g)
	g.apply(m)
	var after := g.counts()
	check(after[0] == before[0] + 2, "P1 gained 2 (clone +1, capture flips the adjacent P2 +1), not just a bare clone's +1")
	check(after[1] == before[1] - 1, "the adjacent P2 blob was captured, not left alone")

func test_no_legal_moves_returns_null() -> void:
	# Defensive contract: choose_move() must not crash if ever asked to move
	# for a side with zero legal moves (this can't arise from real play per
	# BlobsRules' invariant -- current always has a move unless game over --
	# but the AI shouldn't assume callers only ever hand it reachable
	# positions). Box a lone P1 blob in on all sides out to jump range.
	_section = "defensive: no legal moves"
	var g := blank()
	for r in range(1, 6):
		for c in range(1, 6):
			g.set_cell(r, c, BlobsGame.P2)
	g.set_cell(3, 3, BlobsGame.P1)
	g.current = BlobsGame.P1
	check(g.legal_moves(BlobsGame.P1).is_empty(), "setup check: P1 truly has no destination")
	var ai := BlobsAI.new(2, -1, 3)
	var m = ai.choose_move(g)
	check(m == null, "choose_move() returns null instead of crashing")

func test_selfplay_ai_vs_ai_terminates() -> void:
	_section = "self-play"
	var ai1 := BlobsAI.new(1, -1, 10)
	var ai2 := BlobsAI.new(1, -1, 11)
	var ok := true
	for game_i in range(5):
		var g := BlobsGame.new()
		var guard := 0
		while not g.is_game_over() and guard < 4000:
			var mover := ai1 if g.current == BlobsGame.P1 else ai2
			var m = mover.choose_move(g)
			if m == null:
				ok = false
				break
			g.apply(m)
			guard += 1
		if guard >= 4000 or not g.is_game_over():
			ok = false
	check(ok, "5 AI-vs-AI games all terminate in a real result")

func test_beats_random_opponent() -> void:
	_section = "eval has signal"
	var ai := BlobsAI.new(2, -1, 42)
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var ai_wins := 0
	var total := 10
	for game_i in range(total):
		var g := BlobsGame.new()
		var ai_is_p1 := game_i % 2 == 0
		var guard := 0
		while not g.is_game_over() and guard < 4000:
			var ai_turn := (g.current == BlobsGame.P1) == ai_is_p1
			if ai_turn:
				g.apply(ai.choose_move(g))
			else:
				var moves := g.legal_moves(g.current)
				g.apply(moves[rng.randi() % moves.size()])
			guard += 1
		var r = g.result()
		var ai_won = (r == BlobsGame.P1_WINS and ai_is_p1) or (r == BlobsGame.P2_WINS and not ai_is_p1)
		if ai_won:
			ai_wins += 1
	check(ai_wins >= total * 0.7, "depth-2 AI beats a random mover in most games (%d/%d)" % [ai_wins, total])

func _random_midgame(seed_val: int, plies: int) -> BlobsGame:
	# Regression fixture: branching is far worse mid-game (many blobs, many
	# empties) than at the opening (2 blobs/side) -- a fixed-depth search
	# tuned against the opening alone measured 4-30s at the same depth here.
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var g := BlobsGame.new()
	for i in range(plies):
		if g.is_game_over():
			break
		var moves := g.legal_moves()
		g.apply(moves[rng.randi() % moves.size()])
	return g

func test_search_speed_is_playable() -> void:
	_section = "perf smoke (opening)"
	for tier in ["easy", "medium", "hard"]:
		var t = BlobsAI.DIFFICULTIES[tier]
		var ai := BlobsAI.new(t.max_depth, t.budget_ms, 5)
		var g := BlobsGame.new()
		var start := Time.get_ticks_msec()
		var m = ai.choose_move(g)
		var elapsed := Time.get_ticks_msec() - start
		check(m != null, "%s tier returns a move from the opening" % tier)
		check(elapsed < 20000, "%s tier (max depth %d) picks a move in %dms (< 20s budget)" % [tier, ai.max_depth, elapsed])
		print("  [perf] %s (max depth %d): %dms" % [tier, ai.max_depth, elapsed])

func test_search_speed_respects_budget_midgame() -> void:
	# The regression this guards: "hard" must stay close to its wall-clock
	# budget even in a bad-branching-factor midgame position, not blow past
	# it by 10-30x the way a fixed max_depth search did.
	_section = "perf smoke (midgame, the reported regression)"
	var t = BlobsAI.DIFFICULTIES["hard"]
	for seed_val in [3, 11, 23]:
		var g := _random_midgame(seed_val, 20)
		if g.is_game_over():
			continue
		var ai := BlobsAI.new(t.max_depth, t.budget_ms, seed_val)
		var start := Time.get_ticks_msec()
		var m = ai.choose_move(g)
		var elapsed := Time.get_ticks_msec() - start
		check(m != null, "hard tier returns a move mid-game (seed %d)" % seed_val)
		# generous slack over the nominal budget for the "finish the move
		# already in flight" overshoot -- must NOT approach fixed-depth's 30s.
		check(elapsed < t.budget_ms * 3, "hard tier stays near its %dms budget mid-game (seed %d took %dms)" % [t.budget_ms, seed_val, elapsed])
		print("  [perf] hard mid-game seed %d: %dms (budget %dms)" % [seed_val, elapsed, t.budget_ms])

func _initialize() -> void:
	print("Running Blobs! AI spec (GDScript, headless)\n")
	test_always_returns_legal_move()
	test_prefers_real_capture_over_sentinel_zero()
	test_no_legal_moves_returns_null()
	test_selfplay_ai_vs_ai_terminates()
	test_beats_random_opponent()
	test_search_speed_is_playable()
	test_search_speed_respects_budget_midgame()
	print("\n%d checks passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
