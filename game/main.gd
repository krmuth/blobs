# main.gd — the hot-seat prototype root. Builds the UI in code (status bar,
# responsive board, New Game button), wires the view to the controller, and
# reports turn / score / winner. Under headless it self-tests and quits.
extends Control

const BoardController := preload("res://board_controller.gd")
const BoardView := preload("res://board_view.gd")
const BlobsAI := preload("res://ai/blobs_ai.gd")

# AI always plays P2 when enabled; human is always P1. A dropdown for who
# plays which side can come later — this prototype is about the AI working.
const AI_PLAYER := 2

var controller: BoardController
var view: BoardView
var status: Label
var ai_toggle: CheckButton
var difficulty: OptionButton
var ai: BlobsAI
var ai_thinking := false

func _ready() -> void:
	controller = BoardController.new()
	_build_ui()
	_refresh()
	if DisplayServer.get_name() == "headless":
		_headless_smoke()

func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 10)
	add_child(root)

	status = Label.new()
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status.add_theme_font_size_override("font_size", 24)
	root.add_child(status)

	var square := AspectRatioContainer.new()   # keep the board square + centred
	square.ratio = 1.0
	square.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	square.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(square)

	view = BoardView.new()
	view.controller = controller
	view.tapped.connect(_on_tapped)
	square.add_child(view)

	var controls := HBoxContainer.new()
	controls.alignment = BoxContainer.ALIGNMENT_CENTER
	controls.add_theme_constant_override("separation", 10)
	root.add_child(controls)

	var new_game := Button.new()
	new_game.text = "New game"
	new_game.pressed.connect(_on_restart)
	controls.add_child(new_game)

	ai_toggle = CheckButton.new()
	ai_toggle.text = "vs AI (P2)"
	ai_toggle.toggled.connect(_on_ai_toggled)
	controls.add_child(ai_toggle)

	var difficulty_label := Label.new()
	difficulty_label.text = "Difficulty:"
	controls.add_child(difficulty_label)

	difficulty = OptionButton.new()
	for label in ["Easy", "Medium", "Hard"]:
		difficulty.add_item(label)
	difficulty.selected = 1  # Medium
	difficulty.disabled = true  # only meaningful once "vs AI" is on
	difficulty.item_selected.connect(_on_difficulty_selected)
	controls.add_child(difficulty)

func _difficulty_key() -> String:
	return ["easy", "medium", "hard"][difficulty.selected]

func _on_ai_toggled(pressed: bool) -> void:
	difficulty.disabled = not pressed
	if pressed:
		var t = BlobsAI.DIFFICULTIES[_difficulty_key()]
		ai = BlobsAI.new(t.max_depth, t.budget_ms)
		_maybe_start_ai_turn()
	else:
		ai = null
		_maybe_start_ai_turn()  # clears any stale "thinking" status

func _on_difficulty_selected(_index: int) -> void:
	if ai != null:
		var t = BlobsAI.DIFFICULTIES[_difficulty_key()]
		ai.max_depth = t.max_depth
		ai.budget_ms = t.budget_ms

func _on_tapped(r: int, c: int) -> void:
	if controller.tap(r, c) != "ignore":
		view.queue_redraw()
		_refresh()
		_maybe_start_ai_turn()

func _on_restart() -> void:
	controller.restart()
	view.queue_redraw()
	_refresh()
	_maybe_start_ai_turn()

# A short pause before the AI replies so the human's move is visibly drawn
# first (a synchronous search would otherwise freeze the frame mid-tap).
# Also flips ai_thinking so _refresh() can show a "thinking" status -- on
# Hard the search can take up to ~2s and would otherwise look like a hang.
func _maybe_start_ai_turn() -> void:
	var thinking_next := ai != null and not controller.is_over() and controller.current() == AI_PLAYER
	if ai_thinking != thinking_next:
		ai_thinking = thinking_next
		_refresh()
	if thinking_next:
		get_tree().create_timer(0.15).timeout.connect(_do_ai_move)

func _do_ai_move() -> void:
	if ai == null or controller.is_over() or controller.current() != AI_PLAYER:
		return
	controller.ai_turn(ai)
	view.queue_redraw()
	_refresh()
	_maybe_start_ai_turn()  # the pass rule can hand the AI a second move in a row

func _refresh() -> void:
	var c := controller.counts()
	if controller.is_over():
		var r = controller.result()
		var who := "It's a tie!" if r == "TIE" else "Player %s wins!" % ("1" if r == "P1" else "2")
		status.text = "%s   %d – %d" % [who, c[0], c[1]]
	elif ai_thinking:
		status.text = "AI (P2) is thinking…   %d – %d" % [c[0], c[1]]
	else:
		status.text = "Player %s to move   %d – %d" % ["1" if controller.current() == 1 else "2", c[0], c[1]]

func _headless_smoke() -> void:
	# Scene loaded under headless: exercise the wiring, then quit(0).
	assert(controller.tap(0, 0) == "select")     # pick the P1 corner blob
	assert(controller.tap(1, 1) == "move")        # clone diagonally into (1,1)
	assert(controller.counts()[0] == 3)           # 2 opening + 1 clone
	assert(controller.current() == 2)             # turn passed to P2
	print("main.tscn headless smoke OK — counts ", controller.counts(), " turn P", controller.current())
	get_tree().quit(0)
