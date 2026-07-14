# main.gd — the hot-seat prototype root. Builds the UI in code (status bar,
# responsive board, New Game button), wires the view to the controller, and
# reports turn / score / winner. Under headless it self-tests and quits.
extends Control

const BoardController := preload("res://board_controller.gd")
const BoardView := preload("res://board_view.gd")
const BlobsAI := preload("res://ai/blobs_ai.gd")
const Sfx := preload("res://audio/sfx.gd")
const ScoreDisplay := preload("res://score_display.gd")

# AI always plays P2 when enabled; human is always P1. A dropdown for who
# plays which side can come later — this prototype is about the AI working.
const AI_PLAYER := 2

# Players menu item ids. Mirrors the original's "Players" menu (confirmed via
# an emulator recording: "Two Players"/"One Player", checkmark radio-style,
# ⌘2/⌘1) fanned out to fit our difficulty tiers, which the original never
# had: "One Player" becomes a labelled group of three difficulty items
# instead of a submenu, keeping the same flat checkable-list interaction.
const MENU_TWO_PLAYERS := 0
const MENU_EASY := 1
const MENU_MEDIUM := 2
const MENU_HARD := 3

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
var p1_score: ScoreDisplay
var p2_score: ScoreDisplay
var winner_banner: TextureRect
var celebration: TextureRect
var cool_button: Button
var undo_button: Button
var sfx_player: AudioStreamPlayer
var players_menu: MenuButton
var ai: BlobsAI
var ai_thinking := false
var _tex_p1_wins: Texture2D
var _tex_p2_wins: Texture2D
var _celebration_frames: Array[Texture2D] = []
var _celebration_t := 0.0
var _celebrating := false
var _was_over := false
var _dialog_dismissed := false

func _ready() -> void:
	controller = BoardController.new()
	_build_ui()
	_update_color_icons()
	_refresh()
	if DisplayServer.get_name() == "headless":
		_headless_smoke()

# Static colour swatch next to each score, matching the recording -- re-call
# whenever colours are randomized (BoardController._randomize_colors()).
func _update_color_icons() -> void:
	p1_score.set_color_icon("res://assets/sprites/cicn_%d.png" % controller.p1_color_base)
	p2_score.set_color_icon("res://assets/sprites/cicn_%d.png" % controller.p2_color_base)

func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)

	# The original is a plain white dialog top to bottom -- confirmed via an
	# emulator recording -- not Godot's default dark viewport background.
	var bg := ColorRect.new()
	bg.color = Color(1, 1, 1)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 10)
	add_child(root)

	# The "Blobs! by Corey Maley" logo (confirmed via the recording to sit
	# above the board at all times, not just in a splash/about screen).
	var logo := TextureRect.new()
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE  # else it floors at the native 458x228 texture size
	logo.custom_minimum_size = Vector2(0, 70)
	logo.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	if DisplayServer.get_name() != "headless":
		logo.texture = _load_tex("res://assets/backgrounds/pict_132.png")
	root.add_child(logo)

	status = Label.new()
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status.add_theme_font_size_override("font_size", 24)
	root.add_child(status)

	# Board (left, dominant) + score panels stacked vertically (right) --
	# confirmed as the original's actual layout via an emulator recording;
	# the first attempt wrongly put both score panels in a row above the board.
	var content := HBoxContainer.new()
	content.add_theme_constant_override("separation", 20)
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(content)

	var square := AspectRatioContainer.new()   # keep the board square + centred
	square.ratio = 1.0
	square.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	square.size_flags_vertical = Control.SIZE_EXPAND_FILL
	square.size_flags_stretch_ratio = 3.0  # board dominates over the score column
	content.add_child(square)

	view = BoardView.new()
	view.controller = controller
	view.tapped.connect(_on_tapped)
	square.add_child(view)

	var scores_col := VBoxContainer.new()
	scores_col.alignment = BoxContainer.ALIGNMENT_CENTER
	scores_col.add_theme_constant_override("separation", 30)
	content.add_child(scores_col)

	p1_score = ScoreDisplay.new()
	scores_col.add_child(p1_score)
	p2_score = ScoreDisplay.new()
	scores_col.add_child(p2_score)
	p1_score.set_banner("res://assets/backgrounds/pict_129.png")
	p2_score.set_banner("res://assets/backgrounds/pict_130.png")

	winner_banner = TextureRect.new()
	winner_banner.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	winner_banner.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	winner_banner.custom_minimum_size = Vector2(0, 48)
	winner_banner.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	winner_banner.visible = false
	root.add_child(winner_banner)

	celebration = TextureRect.new()
	celebration.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	celebration.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	celebration.custom_minimum_size = Vector2(0, 96)
	celebration.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	celebration.visible = false
	root.add_child(celebration)

	cool_button = Button.new()
	cool_button.text = "Cool!"
	cool_button.visible = false
	cool_button.pressed.connect(_on_cool_pressed)
	var cool_row := HBoxContainer.new()
	cool_row.alignment = BoxContainer.ALIGNMENT_CENTER
	cool_row.add_child(cool_button)
	root.add_child(cool_row)

	if DisplayServer.get_name() != "headless":
		_tex_p1_wins = _load_tex("res://assets/backgrounds/pict_600.png")
		_tex_p2_wins = _load_tex("res://assets/backgrounds/pict_601.png")
		for i in range(CELEBRATION_FRAME_START, CELEBRATION_FRAME_END + 1):
			_celebration_frames.append(_load_tex("res://assets/sprites/cicn_%d.png" % i))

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

	players_menu = MenuButton.new()
	players_menu.text = "Players"
	var popup := players_menu.get_popup()
	popup.add_check_item("Two Players", MENU_TWO_PLAYERS)
	popup.set_item_accelerator(popup.get_item_index(MENU_TWO_PLAYERS), KEY_MASK_CMD_OR_CTRL | KEY_2)
	popup.set_item_checked(popup.get_item_index(MENU_TWO_PLAYERS), true)  # default: hot-seat
	popup.add_separator("One Player")
	popup.add_check_item("Easy", MENU_EASY)
	popup.add_check_item("Medium", MENU_MEDIUM)
	popup.set_item_accelerator(popup.get_item_index(MENU_MEDIUM), KEY_MASK_CMD_OR_CTRL | KEY_1)
	popup.add_check_item("Hard", MENU_HARD)
	popup.id_pressed.connect(_on_players_menu_selected)
	controls.add_child(players_menu)

func _load_tex(path: String) -> Texture2D:
	var img := Image.new()
	if img.load(path) != OK:
		push_error("main: could not load " + path)
		return null
	return ImageTexture.create_from_image(img)

func _on_players_menu_selected(id: int) -> void:
	var popup := players_menu.get_popup()
	for known_id in [MENU_TWO_PLAYERS, MENU_EASY, MENU_MEDIUM, MENU_HARD]:
		popup.set_item_checked(popup.get_item_index(known_id), known_id == id)
	if id == MENU_TWO_PLAYERS:
		ai = null
		_maybe_start_ai_turn()  # clears any stale "thinking" status
	else:
		var key: String = {MENU_EASY: "easy", MENU_MEDIUM: "medium", MENU_HARD: "hard"}[id]
		var t = BlobsAI.DIFFICULTIES[key]
		if ai == null:
			ai = BlobsAI.new(t.max_depth, t.budget_ms)
		else:
			ai.max_depth = t.max_depth
			ai.budget_ms = t.budget_ms
		_maybe_start_ai_turn()

# Dismisses the win "dialog" (banner + celebration), matching the original's
# "Cool!" button -- confirmed via an emulator recording. The board/score stay
# as they are; a new game only starts via "New game" or the Players menu.
func _on_cool_pressed() -> void:
	_dialog_dismissed = true
	winner_banner.visible = false
	celebration.visible = false
	_celebrating = false
	cool_button.visible = false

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
	_update_color_icons()
	_celebrating = false
	_was_over = false
	_dialog_dismissed = false
	celebration.visible = false
	cool_button.visible = false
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
	p1_score.set_score(c[0])
	p2_score.set_score(c[1])
	var over := controller.is_over()
	if over:
		if not _was_over:
			_dialog_dismissed = false
			_play_result_feedback()
			_start_celebration()
		var r = controller.result()
		if r == "TIE":
			# No period art for this: the original's SHOWWINNER skipped the tie
			# case entirely (bug #4) so no "tie" banner was ever drawn. Text only.
			winner_banner.visible = false
			status.text = "It's a tie!"
		else:
			winner_banner.texture = _tex_p1_wins if r == "P1" else _tex_p2_wins
			winner_banner.visible = not _dialog_dismissed and winner_banner.texture != null
			status.text = ""
		cool_button.visible = not _dialog_dismissed
	else:
		winner_banner.visible = false
		cool_button.visible = false
		if ai_thinking:
			status.text = "AI (P2) is thinking…"
		else:
			status.text = "Player %s to move" % ("1" if controller.current() == 1 else "2")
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
