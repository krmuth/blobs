# main.gd — the hot-seat prototype root. Builds the UI in code (status bar,
# responsive board, New Game button), wires the view to the controller, and
# reports turn / score / winner. Under headless it self-tests and quits.
extends Control

const BoardController := preload("res://board_controller.gd")
const BoardView := preload("res://board_view.gd")
const BlobsAI := preload("res://ai/blobs_ai.gd")
const Sfx := preload("res://audio/sfx.gd")

# AI always plays P2 when enabled; human is always P1. A dropdown for who
# plays which side can come later — this prototype is about the AI working.
const AI_PLAYER := 2

# How long the AI's chosen blob sits selected (and jiggling) before the move
# actually applies -- long enough to see a few jiggle cycles at JIGGLE_FPS.
const AI_SELECT_PAUSE := 0.5

# Confirmed against the disassembly (SHOWWINNER, see CLAUDE.md): the recovered
# cicn 3001-3018 sequence is a real animation the original played once in the
# win dialog after the OK click (a GetCIcon/PlotCIcon/DisposeCIcon loop
# incrementing a resource ID from 3001 through 3018) -- not, as first assumed,
# an unused/unfinished asset, and not something that ever played on the board.
const CELEBRATION_FRAME_START := 3001
const CELEBRATION_FRAME_END := 3018
const CELEBRATION_FPS := 12.0

var controller: BoardController
var view: BoardView
var status: Label
var winner_banner: TextureRect
var celebration: TextureRect
var undo_button: Button
var sfx_player: AudioStreamPlayer
var ai_toggle: CheckButton
var difficulty: OptionButton
var ai: BlobsAI
var ai_thinking := false
var _tex_p1_wins: Texture2D
var _tex_p2_wins: Texture2D
var _celebration_frames: Array[Texture2D] = []
var _celebration_t := 0.0
var _celebrating := false
var _was_over := false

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

	winner_banner = TextureRect.new()
	winner_banner.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	winner_banner.custom_minimum_size = Vector2(0, 48)
	winner_banner.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	winner_banner.visible = false
	root.add_child(winner_banner)

	celebration = TextureRect.new()
	celebration.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	celebration.custom_minimum_size = Vector2(0, 96)
	celebration.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	celebration.visible = false
	root.add_child(celebration)

	if DisplayServer.get_name() != "headless":
		_tex_p1_wins = _load_tex("res://assets/backgrounds/pict_600.png")
		_tex_p2_wins = _load_tex("res://assets/backgrounds/pict_601.png")
		for i in range(CELEBRATION_FRAME_START, CELEBRATION_FRAME_END + 1):
			_celebration_frames.append(_load_tex("res://assets/sprites/cicn_%d.png" % i))

	var square := AspectRatioContainer.new()   # keep the board square + centred
	square.ratio = 1.0
	square.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	square.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(square)

	view = BoardView.new()
	view.controller = controller
	view.tapped.connect(_on_tapped)
	square.add_child(view)

	sfx_player = AudioStreamPlayer.new()
	add_child(sfx_player)

	var controls := HBoxContainer.new()
	controls.alignment = BoxContainer.ALIGNMENT_CENTER
	controls.add_theme_constant_override("separation", 10)
	root.add_child(controls)

	var new_game := Button.new()
	new_game.text = "New game"
	new_game.pressed.connect(_on_restart)
	controls.add_child(new_game)

	undo_button = Button.new()
	undo_button.text = "Undo"
	undo_button.disabled = true  # nothing to undo yet
	undo_button.pressed.connect(_on_undo)
	controls.add_child(undo_button)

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

func _load_tex(path: String) -> Texture2D:
	var img := Image.new()
	if img.load(path) != OK:
		push_error("main: could not load " + path)
		return null
	return ImageTexture.create_from_image(img)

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

# The original had zero `snd` resources (CLAUDE.md) -- this is new audio,
# synthesized at runtime (audio/sfx.gd), not decoded/reused period content.
# Input.vibrate_handheld() is a documented no-op on desktop; mobile-only, and
# can't be verified from this desktop/headless setup, only wired here.
func _play_move_feedback() -> void:
	if controller.last_capture_count() > 0:
		sfx_player.stream = Sfx.capture()
		Input.vibrate_handheld(30)
	elif controller.last_move_kind() == "clone":
		sfx_player.stream = Sfx.clone_move()
		Input.vibrate_handheld(12)
	else:
		sfx_player.stream = Sfx.jump_move()
		Input.vibrate_handheld(18)
	sfx_player.play()

func _play_result_feedback() -> void:
	sfx_player.stream = Sfx.tie() if controller.result() == "TIE" else Sfx.win()
	sfx_player.play()
	Input.vibrate_handheld(60)

func _on_tapped(r: int, c: int) -> void:
	var outcome := controller.tap(r, c)
	if outcome != "ignore":
		if outcome == "move":
			_play_move_feedback()
		view.queue_redraw()
		_refresh()
		_maybe_start_ai_turn()

# Disabled while the AI is mid-turn (searching, or jiggling before its move
# commits) to avoid undoing out from under an in-flight AI move.
func _on_undo() -> void:
	if ai_thinking:
		return
	if controller.undo_last_move():
		_celebrating = false
		celebration.visible = false
		view.queue_redraw()
		_refresh()

func _on_restart() -> void:
	controller.restart()
	view.reload_colors()
	_celebrating = false
	_was_over = false
	celebration.visible = false
	view.queue_redraw()
	_refresh()
	_maybe_start_ai_turn()

func _process(delta: float) -> void:
	if not _celebrating or _celebration_frames.is_empty():
		return
	_celebration_t += delta
	var idx := int(_celebration_t * CELEBRATION_FPS)
	if idx >= _celebration_frames.size():
		idx = _celebration_frames.size() - 1
		_celebrating = false  # settle on the final ("puddle") frame
	celebration.texture = _celebration_frames[idx]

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
		get_tree().create_timer(0.15).timeout.connect(_start_ai_move)

# Computes the AI's move and selects its source cell (the board then jiggles
# it, same as a human selection) before a further pause, so the blob it's
# about to move visibly reacts first instead of just teleporting/flipping.
func _start_ai_move() -> void:
	if ai == null or controller.is_over() or controller.current() != AI_PLAYER:
		return
	if not controller.ai_select(ai):
		return
	view.queue_redraw()
	get_tree().create_timer(AI_SELECT_PAUSE).timeout.connect(_commit_ai_move)

func _commit_ai_move() -> void:
	if controller.ai_commit_move() == "move":
		_play_move_feedback()
	view.queue_redraw()
	_refresh()
	_maybe_start_ai_turn()  # the pass rule can hand the AI a second move in a row

func _refresh() -> void:
	undo_button.disabled = ai_thinking or not controller.can_undo()
	var c := controller.counts()
	var over := controller.is_over()
	if over:
		var r = controller.result()
		if r == "TIE":
			# No period art for this: the original's SHOWWINNER skipped the tie
			# case entirely (bug #4) so no "tie" banner was ever drawn. Text only.
			winner_banner.visible = false
			status.text = "It's a tie!   %d – %d" % [c[0], c[1]]
		else:
			winner_banner.texture = _tex_p1_wins if r == "P1" else _tex_p2_wins
			winner_banner.visible = winner_banner.texture != null
			status.text = "%d – %d" % [c[0], c[1]]
		if not _was_over:
			_play_result_feedback()
			_start_celebration()
	else:
		winner_banner.visible = false
		if ai_thinking:
			status.text = "AI (P2) is thinking…   %d – %d" % [c[0], c[1]]
		else:
			status.text = "Player %s to move   %d – %d" % ["1" if controller.current() == 1 else "2", c[0], c[1]]
	_was_over = over

func _start_celebration() -> void:
	if _celebration_frames.is_empty():
		return
	_celebrating = true
	_celebration_t = 0.0
	celebration.visible = true
	celebration.texture = _celebration_frames[0]

func _headless_smoke() -> void:
	# Scene loaded under headless: exercise the wiring, then quit(0).
	assert(controller.tap(0, 0) == "select")     # pick the P1 corner blob
	assert(controller.tap(1, 1) == "move")        # clone diagonally into (1,1)
	assert(controller.counts()[0] == 3)           # 2 opening + 1 clone
	assert(controller.current() == 2)             # turn passed to P2
	print("main.tscn headless smoke OK — counts ", controller.counts(), " turn P", controller.current())
	get_tree().quit(0)
