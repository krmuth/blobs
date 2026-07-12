# main.gd — the hot-seat prototype root. Builds the UI in code (status bar,
# responsive board, New Game button), wires the view to the controller, and
# reports turn / score / winner. Under headless it self-tests and quits.
extends Control

const BoardController := preload("res://board_controller.gd")
const BoardView := preload("res://board_view.gd")

var controller: BoardController
var view: BoardView
var status: Label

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

	var new_game := Button.new()
	new_game.text = "New game"
	new_game.pressed.connect(_on_restart)
	root.add_child(new_game)

func _on_tapped(r: int, c: int) -> void:
	if controller.tap(r, c) != "ignore":
		view.queue_redraw()
		_refresh()

func _on_restart() -> void:
	controller.restart()
	view.queue_redraw()
	_refresh()

func _refresh() -> void:
	var c := controller.counts()
	if controller.is_over():
		var r = controller.result()
		var who := "It's a tie!" if r == "TIE" else "Player %s wins!" % ("1" if r == "P1" else "2")
		status.text = "%s   %d – %d" % [who, c[0], c[1]]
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
