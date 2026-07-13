# Headless tests for the hot-seat interaction logic.
# Run: godot --headless --path game --script res://rules/test_board_controller.gd
extends SceneTree

const BoardController := preload("res://board_controller.gd")
const BlobsAI := preload("res://ai/blobs_ai.gd")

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

func _initialize() -> void:
	print("Running board controller tests (headless)\n")
	test_select_shows_targets()
	test_ignore_enemy_and_empty()
	test_clone_move_and_turn()
	test_reselect_and_deselect()
	test_restart()
	test_ai_turn()
	print("\n%d checks passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
