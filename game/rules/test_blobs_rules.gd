# Executable spec for the Blobs! rules engine. Each check cites the recovered
# rule or the bug-fix number it pins down.
# Run: godot --headless --path game --script res://rules/test_blobs_rules.gd
extends SceneTree

const BlobsGame := preload("res://rules/blobs_rules.gd")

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

func arr_eq(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in range(a.size()):
		if a[i] != b[i]:
			return false
	return true

# --------------------------------------------------------------------------
func test_distance() -> void:
	_section = "distance"
	check(BlobsGame.cheb(0, 0, 0, 0) == 0, "self dist 0")
	check(BlobsGame.cheb(0, 0, 1, 1) == 1, "diagonal adjacent = 1")
	check(BlobsGame.cheb(3, 3, 3, 5) == 2, "two cols = 2")
	check(BlobsGame.cheb(3, 3, 1, 2) == 2, "max(2,1) = 2")
	var Move := BlobsGame.Move
	check(Move.new(0, 0, 1, 1).kind() == BlobsGame.CLONE, "dist1 -> clone")
	check(Move.new(0, 0, 2, 2).kind() == BlobsGame.JUMP, "dist2 -> jump")

func test_opening() -> void:
	_section = "opening"
	var g := BlobsGame.new()
	check(g.get_cell(0, 0) == BlobsGame.P1, "P1 top-left")
	check(g.get_cell(7, 7) == BlobsGame.P1, "P1 bottom-right")
	check(g.get_cell(0, 7) == BlobsGame.P2, "P2 top-right")
	check(g.get_cell(7, 0) == BlobsGame.P2, "P2 bottom-left")
	check(arr_eq(g.counts(), [2, 2]), "opening counts 2-2")
	var m := g.legal_moves(BlobsGame.P1)
	check(m.size() == 16, "16 opening moves (got %d)" % m.size())
	var clones := 0
	var jumps := 0
	for mv in m:
		if mv.kind() == BlobsGame.CLONE:
			clones += 1
		else:
			jumps += 1
	check(clones == 6, "6 clones (got %d)" % clones)
	check(jumps == 10, "10 jumps (got %d)" % jumps)
	for mv in m:
		check(not (mv.sr == mv.dr and mv.sc == mv.dc), "no self-move")

func test_clone_and_jump() -> void:
	_section = "clone/jump"
	var g := blank()
	g.set_cell(3, 3, BlobsGame.P1)
	g.apply(BlobsGame.Move.new(3, 3, 3, 4))  # clone
	check(g.get_cell(3, 3) == BlobsGame.P1, "clone keeps source")
	check(g.get_cell(3, 4) == BlobsGame.P1, "clone fills dest")
	check(arr_eq(g.counts(), [2, 0]), "clone -> 2 blobs")
	var g2 := blank()
	g2.set_cell(3, 3, BlobsGame.P1)
	g2.apply(BlobsGame.Move.new(3, 3, 3, 5))  # jump
	check(g2.get_cell(3, 3) == BlobsGame.EMPTY, "jump vacates source")
	check(g2.get_cell(3, 5) == BlobsGame.P1, "jump fills dest")
	check(arr_eq(g2.counts(), [1, 0]), "jump doesn't multiply")

func test_capture() -> void:
	_section = "capture"
	var g := blank(BlobsGame.P1)
	g.set_cell(3, 1, BlobsGame.P1)
	var ring := [[2, 2], [2, 3], [2, 4], [3, 2], [3, 4], [4, 2], [4, 3], [4, 4]]
	for p in ring:
		g.set_cell(p[0], p[1], BlobsGame.P2)
	g.set_cell(3, 6, BlobsGame.P2)  # not a neighbour
	g.apply(BlobsGame.Move.new(3, 1, 3, 3))  # jump into the middle
	for p in ring:
		check(g.get_cell(p[0], p[1]) == BlobsGame.P1, "flip %s" % str(p))
	check(g.get_cell(3, 6) == BlobsGame.P2, "non-neighbour survives")
	check(arr_eq(g.counts(), [9, 1]), "capture counts 9-1")
	check(g.last_move_kind() == BlobsGame.JUMP, "last_move_kind reports the jump")
	check(g.last_capture_count() == 8, "last_capture_count reports all 8 flips")

	var g2 := blank(BlobsGame.P1)
	g2.set_cell(0, 0, BlobsGame.P1)
	check(g2.last_move_kind() == "", "last_move_kind empty before any move")
	check(g2.last_capture_count() == 0, "last_capture_count 0 before any move")
	g2.apply(BlobsGame.Move.new(0, 0, 0, 1))  # clone, nothing to capture nearby
	check(g2.last_move_kind() == BlobsGame.CLONE, "last_move_kind reports the clone")
	check(g2.last_capture_count() == 0, "last_capture_count 0 when nothing was captured")

func test_capture_wave_queries() -> void:
	_section = "capture-wave-queries"
	# Same board as test_capture()'s first case: landing at (3,3), a full
	# ring of P2 neighbours captured -- confirms last_captured_cells() comes
	# back in the exact row-major NW->N->NE->W->E->SW->S->SE scan order a
	# real emulator recording showed the capture wave animates in (see
	# CLAUDE.md's Juice section), and the new landing/from queries.
	var g := blank(BlobsGame.P1)
	g.set_cell(3, 1, BlobsGame.P1)
	var ring := [[2, 2], [2, 3], [2, 4], [3, 2], [3, 4], [4, 2], [4, 3], [4, 4]]
	for p in ring:
		g.set_cell(p[0], p[1], BlobsGame.P2)
	g.apply(BlobsGame.Move.new(3, 1, 3, 3))
	var expected: Array = []
	for p in ring:
		expected.append(Vector2i(p[0], p[1]))
	check(g.last_captured_cells() == expected, "last_captured_cells is in row-major scan order")
	check(g.last_landing_cell() == Vector2i(3, 3), "last_landing_cell reports the move's destination")
	check(g.last_captured_from() == BlobsGame.P2, "last_captured_from reports the side that lost cells")

	var g2 := blank(BlobsGame.P1)
	g2.set_cell(0, 0, BlobsGame.P1)
	check(g2.last_captured_cells() == [], "last_captured_cells empty before any move")
	check(g2.last_landing_cell() == Vector2i(-1, -1), "last_landing_cell sentinel before any move")
	g2.apply(BlobsGame.Move.new(0, 0, 0, 1))  # clone, nothing to capture nearby
	check(g2.last_captured_cells() == [], "last_captured_cells empty when nothing was captured")
	check(g2.last_landing_cell() == Vector2i(0, 1), "last_landing_cell still reports the destination with no capture")

func test_edge_clamp() -> void:
	_section = "edge-clamp"
	var g := blank(BlobsGame.P1)
	g.set_cell(2, 0, BlobsGame.P1)
	for p in [[0, 1], [1, 0], [1, 1]]:
		g.set_cell(p[0], p[1], BlobsGame.P2)
	g.set_cell(0, 7, BlobsGame.P2)  # opposite edges must NOT flip
	g.set_cell(7, 0, BlobsGame.P2)
	g.apply(BlobsGame.Move.new(2, 0, 0, 0))
	for p in [[0, 1], [1, 0], [1, 1]]:
		check(g.get_cell(p[0], p[1]) == BlobsGame.P1, "flip corner nbr %s" % str(p))
	check(g.get_cell(0, 7) == BlobsGame.P2, "no column wraparound")
	check(g.get_cell(7, 0) == BlobsGame.P2, "no row wraparound")

func _box_in_p2_corner(g: BlobsGame) -> void:
	g.set_cell(0, 0, BlobsGame.P2)
	for p in [[0, 1], [0, 2], [1, 0], [1, 1], [1, 2], [2, 0], [2, 1], [2, 2]]:
		g.set_cell(p[0], p[1], BlobsGame.P1)

func test_pass_and_no_move() -> void:
	_section = "pass"
	var g := blank(BlobsGame.P1)
	_box_in_p2_corner(g)
	g.set_cell(5, 5, BlobsGame.P1)  # P1 has room
	check(not g.has_any_move(BlobsGame.P2), "boxed P2 has no move")
	check(g.has_any_move(BlobsGame.P1), "P1 can move")
	check(not g.is_game_over(), "not over while one side moves")
	check(g._next_player(BlobsGame.P1) == BlobsGame.P1, "opponent passes -> P1 again (fix #3)")
	# fix #1/#2: no-move is an explicit empty list, never conflated
	check(g.legal_moves(BlobsGame.P2).size() == 0, "no-move -> empty list")

func test_game_over_and_results() -> void:
	_section = "results"
	# full board
	var g := blank()
	for i in range(64):
		g.board[i] = BlobsGame.P1 if i % 2 == 0 else BlobsGame.P2
	check(g.is_game_over(), "full board is over")
	# elimination
	var g2 := blank()
	g2.set_cell(4, 4, BlobsGame.P1)
	g2.set_cell(4, 5, BlobsGame.P1)
	check(g2.is_game_over(), "elimination is over")
	check(g2.result() == BlobsGame.P1_WINS, "eliminated P2 -> P1 wins")
	# win / tie (fix #4)
	check(_fill(40).result() == BlobsGame.P1_WINS, "40 vs 24 -> P1")
	check(_fill(24).result() == BlobsGame.P2_WINS, "24 vs 40 -> P2")
	check(_fill(32).result() == BlobsGame.TIE, "32-32 -> TIE (fix #4)")

func _fill(n_p1: int) -> BlobsGame:
	var g := blank()
	for i in range(64):
		g.board[i] = BlobsGame.P1 if i < n_p1 else BlobsGame.P2
	return g

func test_undo_integrity() -> void:
	_section = "undo"
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234
	for _iter in range(60):
		var g := BlobsGame.new()
		check(not g.can_undo(), "can_undo false on a fresh game")
		var snaps: Array = []
		for _ply in range(30):
			if g.is_game_over():
				break
			var moves := g.legal_moves()
			if moves.is_empty():
				break
			snaps.append([g.board.duplicate(), g.current])
			g.apply(moves[rng.randi() % moves.size()])
			check(g.can_undo(), "can_undo true right after a move")
		while not snaps.is_empty():
			g.undo()
			var s = snaps.pop_back()
			check(arr_eq(g.board, s[0]) and g.current == s[1], "undo restores state")
		check(not g.can_undo(), "can_undo false once every move is undone")

func test_selfplay_terminates() -> void:
	_section = "self-play"
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var ok := true
	for _game in range(200):
		var g := BlobsGame.new()
		var guard := 0
		while not g.is_game_over():
			var moves := g.legal_moves()
			if moves.is_empty():
				ok = false  # not over but no moves = pass logic broke
				break
			g.apply(moves[rng.randi() % moves.size()])
			guard += 1
			if guard >= 1000:
				ok = false
				break
		if not ok:
			break
		var r = g.result()
		if not (r == BlobsGame.P1_WINS or r == BlobsGame.P2_WINS or r == BlobsGame.TIE):
			ok = false
			break
	check(ok, "200 random games all terminate and resolve")

func _initialize() -> void:
	print("Running Blobs! rules spec (GDScript, headless)\n")
	test_distance()
	test_opening()
	test_clone_and_jump()
	test_capture()
	test_capture_wave_queries()
	test_edge_clamp()
	test_pass_and_no_move()
	test_game_over_and_results()
	test_undo_integrity()
	test_selfplay_terminates()
	print("\n%d checks passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
