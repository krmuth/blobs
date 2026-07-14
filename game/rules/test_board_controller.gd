# Headless tests for the hot-seat interaction logic.
# Run: godot --headless --path game --script res://rules/test_board_controller.gd
extends SceneTree

const BoardController := preload("res://board_controller.gd")
const BlobsAI := preload("res://ai/blobs_ai.gd")
const BlobsGame := preload("res://rules/blobs_rules.gd")

var _passed := 0
var _failed := 0

func check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		print("  FAIL: " + msg)

func test_select_shows_targets() -> void:
	var ctl := BoardController.new()
	check(ctl.tap(0, 0) == "select", "tap own blob selects")
	check(ctl.selected == Vector2i(0, 0), "selection recorded")
	# corner blob: 3 clone + 5 jump empty targets = 8
	check(ctl.targets.size() == 8, "8 targets from corner (got %d)" % ctl.targets.size())
	check(ctl.targets.get(Vector2i(1, 1)) == "clone", "(1,1) is a clone target")
	check(ctl.targets.get(Vector2i(2, 2)) == "jump", "(2,2) is a jump target")

func test_ignore_enemy_and_empty() -> void:
	var ctl := BoardController.new()
	check(ctl.tap(0, 7) == "ignore", "tapping enemy blob is ignored")
	check(ctl.tap(4, 4) == "ignore", "tapping empty (nothing selected) is ignored")
	check(ctl.selected == null, "no selection made")

func test_clone_move_and_turn() -> void:
	var ctl := BoardController.new()
	ctl.tap(0, 0)
	check(ctl.tap(1, 1) == "move", "tapping a target moves")
	check(ctl.selected == null, "selection cleared after move")
	check(ctl.counts()[0] == 3, "clone added a blob")
	check(ctl.current() == 2, "turn passed to P2")

func test_reselect_and_deselect() -> void:
	var ctl := BoardController.new()
	ctl.tap(0, 0)
	check(ctl.tap(7, 7) == "reselect", "tapping another own blob reselects")
	check(ctl.selected == Vector2i(7, 7), "selection moved")
	check(ctl.tap(4, 4) == "deselect", "tapping a non-target clears selection")
	check(ctl.selected == null, "deselected")

func test_restart() -> void:
	var ctl := BoardController.new()
	ctl.tap(0, 0); ctl.tap(1, 1)
	ctl.restart()
	check(ctl.counts() == [2, 2], "restart resets to opening")
	check(ctl.current() == 1, "restart back to P1")
	check(ctl.selected == null, "restart clears selection")

func test_ai_turn() -> void:
	var ctl := BoardController.new()
	var ai := BlobsAI.new(1, -1, 1)
	check(ctl.ai_turn(ai) == "move", "AI applies a move for the side to move")
	check(ctl.current() == 2, "turn passed to P2 after the AI's move")
	check(ctl.selected == null, "AI move leaves no dangling selection")

func test_ai_select_then_commit() -> void:
	var ctl := BoardController.new()
	var ai := BlobsAI.new(1, -1, 1)
	check(ctl.ai_select(ai), "ai_select stages a move")
	check(ctl.selected != null, "ai_select visibly selects the source cell")
	check(ctl.cell(ctl.selected.x, ctl.selected.y) == 1, "selected cell is a P1 blob (not yet moved)")
	check(ctl.current() == 1, "current player unchanged until commit")
	check(ctl.counts() == [2, 2], "board unchanged until commit")
	check(ctl.ai_commit_move() == "move", "ai_commit_move applies the staged move")
	check(ctl.selected == null, "selection cleared after commit")
	check(ctl.current() == 2, "turn passed to P2 after commit")
	check(ctl.counts()[0] == 3, "board actually changed after commit")

func test_colors_default_purple_green_then_randomizes_on_restart() -> void:
	# Fresh construction is deterministic -- purple vs green every time, not
	# randomized. Randomization only kicks in from restart() ("New game").
	for i in range(5):
		var fresh := BoardController.new()
		check(fresh.p1_color_base == 600, "P1 defaults to purple (600) on first load")
		check(fresh.p2_color_base == 200, "P2 defaults to green (200) on first load")

	var ctl := BoardController.new()
	var before := [ctl.p1_color_base, ctl.p2_color_base]
	var saw_change := false
	for i in range(20):
		ctl.restart()
		check(ctl.p1_color_base != ctl.p2_color_base, "P1/P2 colours are always distinct")
		check(BoardController.COLOR_BASES.has(ctl.p1_color_base), "P1 colour is one of the 9 bases")
		check(BoardController.COLOR_BASES.has(ctl.p2_color_base), "P2 colour is one of the 9 bases")
		if ctl.p1_color_base != before[0] or ctl.p2_color_base != before[1]:
			saw_change = true
	check(saw_change, "restart() re-randomizes colours (20 tries)")

func test_colors_avoid_low_contrast_pairs() -> void:
	var ctl := BoardController.new()
	for i in range(200):
		ctl.restart()
		var key := "%d-%d" % [ctl.p1_color_base, ctl.p2_color_base]
		check(not BoardController.LOW_CONTRAST_PAIRS.has(key), "never pairs a low-contrast combo (got %s, try %d)" % [key, i])

func test_undo_reverses_a_human_move() -> void:
	var ctl := BoardController.new()
	check(not ctl.can_undo(), "can_undo false before any move")
	ctl.tap(0, 0)
	ctl.tap(1, 1)  # P1 clone -> (1,1)
	check(ctl.can_undo(), "can_undo true after a move")
	check(ctl.undo_last_move(), "undo_last_move succeeds")
	check(ctl.counts() == [2, 2], "undo restores the opening counts")
	check(ctl.current() == 1, "undo restores P1 to move")
	check(ctl.cell(1, 1) == 0, "the cloned blob is gone")
	check(ctl.selected == null, "undo leaves no dangling selection")
	check(not ctl.can_undo(), "can_undo false again after undoing the only move")

func test_undo_reverses_an_ai_move() -> void:
	var ctl := BoardController.new()
	var ai := BlobsAI.new(1, -1, 1)
	ctl.ai_turn(ai)
	check(ctl.current() == 2, "sanity: AI's move passed the turn to P2")
	check(ctl.undo_last_move(), "undo_last_move reverses an AI-applied move too")
	check(ctl.counts() == [2, 2], "undo restores the opening counts")
	check(ctl.current() == 1, "undo restores P1 to move")

func test_undo_reopens_a_finished_game() -> void:
	# Fill the board but for one cell (keeping both colours present, so this
	# is genuinely the board-full end condition and not incidental
	# elimination), then clone into that last cell to end the game.
	var ctl := BoardController.new()
	ctl.game.board.fill(BlobsGame.P1)
	ctl.game.set_cell(7, 7, BlobsGame.P2)
	ctl.game.set_cell(3, 3, BlobsGame.EMPTY)
	ctl.game.current = BlobsGame.P1
	ctl.game.apply(BlobsGame.Move.new(2, 2, 3, 3))
	check(ctl.is_over(), "sanity: contrived board is game-over (board full)")
	check(ctl.undo_last_move(), "undo works even when the game had ended")
	check(not ctl.is_over(), "undoing the move that ended the game reopens it")

func test_undo_nothing_to_undo() -> void:
	var ctl := BoardController.new()
	check(not ctl.undo_last_move(), "undo_last_move returns false with nothing to undo")

func _initialize() -> void:
	print("Running board controller tests (headless)\n")
	test_select_shows_targets()
	test_ignore_enemy_and_empty()
	test_clone_move_and_turn()
	test_reselect_and_deselect()
	test_restart()
	test_ai_turn()
	test_ai_select_then_commit()
	test_colors_default_purple_green_then_randomizes_on_restart()
	test_colors_avoid_low_contrast_pairs()
	test_undo_reverses_a_human_move()
	test_undo_reverses_an_ai_move()
	test_undo_reopens_a_finished_game()
	test_undo_nothing_to_undo()
	print("\n%d checks passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
