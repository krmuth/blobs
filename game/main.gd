# main.gd — the hot-seat prototype root. Node structure lives in main.tscn
# (open it in the editor to adjust layout/sizes directly); this script only
# wires behavior: taps, AI turns, score/status updates, sound/haptics.
# Under headless it self-tests and quits.
extends Control

const BoardController := preload("res://board_controller.gd")
const BlobsAI := preload("res://ai/blobs_ai.gd")
const Sfx := preload("res://audio/sfx.gd")

# AI always plays P2 when enabled; human is always P1. A dropdown for who
# plays which side can come later — this prototype is about the AI working.
const AI_PLAYER := 2

# Players menu item ids -- must match main.tscn's PlayersMenu popup items
# (Two Players / Easy / Medium / Hard). Mirrors the original's "Players" menu
# (confirmed via an emulator recording: "Two Players"/"One Player", checkmark
# radio-style, ⌘2/⌘1) fanned out to fit our difficulty tiers, which the
# original never had: "One Player" becomes a labelled group of three
# difficulty items instead of a submenu, keeping the same flat checkable-list
# interaction.
const MENU_TWO_PLAYERS := 0
const MENU_EASY := 1
const MENU_MEDIUM := 2
const MENU_HARD := 3

# How long the AI's chosen blob sits selected (and jiggling) before the move
# actually applies -- long enough to see a few jiggle cycles at JIGGLE_FPS.
const AI_SELECT_PAUSE := 0.5

# Confirmed against the disassembly (SHOWWINNER, see CLAUDE.md): the recovered
# cicn 3001-3018 sequence is a real animation the original played once in the
# win dialog after the OK click -- but it's green-only in the resource fork
# (no per-colour variants), so it never actually matched whoever won. Earlier
# attempts played it once as a plain melt regardless of winner; this instead
# builds the celebration procedurally from the *winner's own* 3-frame idle
# sprite (the same cicn_<base>/+1/+2 set board_view.gd's selection jiggle
# uses) -- always colour-correct, no new art needed. A tie has no single
# winner colour, so (matching the existing "no tie banner art" asymmetry)
# it gets no celebration either.
const CELEBRATION_COLOR_CYCLE_FPS := 11.4  # same measured rate as the board's own jiggle (board_view.gd JIGGLE_FPS)
const CELEBRATION_BOUNCE_HZ := 2.2         # bounces per second, loops for as long as the popup is open
const CELEBRATION_BOUNCE_HEIGHT := 10.0    # px hop height
const CELEBRATION_SQUASH := 0.15           # scale distortion at ground contact
# A small stagger so the celebration sound doesn't land in the exact same
# instant as the win/tie chime (_play_result_feedback(), a separate player) --
# purely a pacing choice now that the bounce animation itself starts moving
# immediately (unlike the old melt, which needed a delay so the sound didn't
# precede any visible change).
const CELEBRATION_SFX_DELAY := 0.15

@onready var logo: TextureRect = $SafeArea/Root/LogoMargin/Logo
@onready var logo_margin: MarginContainer = $SafeArea/Root/LogoMargin
@onready var p1_score = $SafeArea/Root/ScoresRow/P1Score
@onready var p2_score = $SafeArea/Root/ScoresRow/P2Score
@onready var players_menu: MenuButton = $SafeArea/Root/ControlsMargin/Controls/PlayersMenu
@onready var view = $SafeArea/Root/BoardArea/BoardView
@onready var safe_area: MarginContainer = $SafeArea
@onready var sfx_player: AudioStreamPlayer = $SfxPlayer
@onready var celebration_sfx_player: AudioStreamPlayer = $CelebrationSfxPlayer

@onready var win_popup: Control = $SafeArea/WinPopup
@onready var zoom_rect = $SafeArea/WinPopup/ZoomRect
@onready var window_panel: PanelContainer = $SafeArea/WinPopup/CenterContainer/WindowPanel
@onready var winner_banner: TextureRect = $SafeArea/WinPopup/CenterContainer/WindowPanel/WindowVBox/ContentMargin/ContentVBox/WinnerBanner
@onready var celebration: TextureRect = $SafeArea/WinPopup/CenterContainer/WindowPanel/WindowVBox/ContentMargin/ContentVBox/Celebration
@onready var cool_button: Button = $SafeArea/WinPopup/CenterContainer/WindowPanel/WindowVBox/ContentMargin/ContentVBox/CoolRow/CoolButton

var controller: BoardController
var ai: BlobsAI
var ai_thinking := false
var _tex_p1_wins: Texture2D
var _tex_p2_wins: Texture2D
var _celebration_frames: Array[Texture2D] = []
var _celebration_t := 0.0
var _celebration_base_pos_y := 0.0
var _celebration_base_captured := false
var _celebrating := false
var _was_over := false
var _dialog_dismissed := false

func _ready() -> void:
	_apply_safe_area()
	_apply_logo_size()
	get_viewport().size_changed.connect(_apply_safe_area)
	get_viewport().size_changed.connect(_apply_logo_size)

	controller = BoardController.new()
	view.controller = controller
	# BoardView's own _ready() (which runs before ours -- Godot calls a
	# node's _ready() only after its children's) already tried reload_colors()
	# and bailed out since controller was still null then. Retry now that
	# it's set, or the board would draw its grid forever with no blobs.
	view.reload_colors()
	view.queue_redraw()
	view.tapped.connect(_on_tapped)

	# The logo is a fixed scene resource set directly in main.tscn (visible at
	# design time, no Play needed). The P1/P2 score banners *were* too, but
	# that per-instance override was found to be silently dropped by the
	# actual Web export step (see score_display.gd's set_banner()) -- set
	# here via the same reliable load() path as every other runtime texture
	# instead. The celebration's 3 frames depend on who actually won, so
	# they're loaded in _start_celebration() instead, not preloaded here.
	if DisplayServer.get_name() != "headless":
		_tex_p1_wins = _load_tex("res://assets/backgrounds/pict_600.png")
		_tex_p2_wins = _load_tex("res://assets/backgrounds/pict_601.png")
		p1_score.set_banner("res://assets/backgrounds/pict_129.png")
		p2_score.set_banner("res://assets/backgrounds/pict_130.png")

	cool_button.pressed.connect(_on_cool_pressed)
	players_menu.get_popup().id_pressed.connect(_on_players_menu_selected)
	# NewGameButton isn't held as a member (nothing else needs to reference
	# it), so it's grabbed once here just to connect its signal.
	($SafeArea/Root/ControlsMargin/Controls/NewGameButton as Button).pressed.connect(_on_restart)

	_update_color_icons()
	_refresh()
	if DisplayServer.get_name() == "headless":
		_headless_smoke()

# Converts the platform's safe-area/cutout inset (screen pixels) into margins
# on the SafeArea MarginContainer, so notches/status bars/home indicators
# don't cover controls. Degrades to zero margin on desktop/headless (no
# cutout there) -- same "wired but unverifiable without a real device" spirit
# as Input.vibrate_handheld() above: can't be confirmed from this desktop
# setup, only wired and documented here.
func _apply_safe_area() -> void:
	var l := 0
	var t := 0
	var r := 0
	var b := 0
	if DisplayServer.get_name() != "headless":
		var win_size := DisplayServer.window_get_size()
		if win_size.x > 0 and win_size.y > 0:
			var win_pos := DisplayServer.window_get_position()
			var safe := DisplayServer.get_display_safe_area()
			if safe.size.x > 0 and safe.size.y > 0:
				l = max(0, safe.position.x - win_pos.x)
				t = max(0, safe.position.y - win_pos.y)
				r = max(0, (win_pos.x + win_size.x) - (safe.position.x + safe.size.x))
				b = max(0, (win_pos.y + win_size.y) - (safe.position.y + safe.size.y))
				# get_display_safe_area()/window_get_size() are raw screen
				# pixels; MarginContainer margins are canvas_items design-space
				# units, which canvas_items/expand stretch can scale away from
				# screen pixels 1:1 -- convert.
				var scale: float = get_viewport().get_visible_rect().size.x / float(win_size.x)
				l = int(l * scale)
				t = int(t * scale)
				r = int(r * scale)
				b = int(b * scale)
	safe_area.add_theme_constant_override("margin_left", l)
	safe_area.add_theme_constant_override("margin_top", t)
	safe_area.add_theme_constant_override("margin_right", r)
	safe_area.add_theme_constant_override("margin_bottom", b)

# The logo should fill the available width with height following its native
# aspect ratio -- TextureRect's EXPAND_FIT_WIDTH_PROPORTIONAL looks like the
# built-in tool for this, but it only affects draw-time stretching, not the
# container minimum-size negotiation, so a plain VBoxContainer gives it zero
# height and it never appears. Computed explicitly here instead (same
# resize-reactive pattern as _apply_safe_area()), independent of the Logo
# node's own post-layout size to avoid a circular measure-then-layout
# dependency: the viewport width (minus the safe-area and LogoMargin insets)
# is known up front, so it's used directly rather than reading it back.
# This only runs at actual runtime (main.gd isn't @tool), so Logo also has a
# baked custom_minimum_size in main.tscn as a design-time fallback -- without
# it the logo is invisible in the editor's plain 2D canvas (correct at
# runtime, since this always overwrites it once the real viewport width is
# known) -- same reasoning as score_display.tscn's placeholder ColorIcon/digit.
#
# LOGO_MAX_HEIGHT_FRACTION caps the width-derived height against the
# viewport's own height too, not just its width. Confirmed via a live probe
# that without this cap, an unusually wide/short window (e.g. a resized
# editor Game panel, not the portrait target) makes the logo grow tall enough
# that Root's total minimum height exceeds the viewport, clipping the
# controls row off the bottom -- a real overflow bug, not just an editor
# framing artifact. 0.25 is comfortably above the ~0.21 the logo naturally
# occupies at the project's actual 390x844 base, so the cap never engages in
# the normal portrait case, only in pathological aspect ratios.
const LOGO_MAX_HEIGHT_FRACTION := 0.25

func _apply_logo_size() -> void:
	if logo.texture == null:
		return
	var tex_size := logo.texture.get_size()
	if tex_size.x <= 0:
		return
	var viewport_size := get_viewport().get_visible_rect().size
	var w: float = viewport_size.x
	w -= safe_area.get_theme_constant("margin_left") + safe_area.get_theme_constant("margin_right")
	w -= logo_margin.get_theme_constant("margin_left") + logo_margin.get_theme_constant("margin_right")
	var natural_h: float = max(0.0, w) * (tex_size.y / tex_size.x)
	var max_h: float = viewport_size.y * LOGO_MAX_HEIGHT_FRACTION
	logo.custom_minimum_size = Vector2(0, min(natural_h, max_h))

# load(), not Image.new().load() -- see board_view.gd's _load_tex() for why
# (raw source PNGs aren't packed into an exported build; this silently
# failed for every sprite in the Web export).
func _load_tex(path: String) -> Texture2D:
	var tex := load(path) as Texture2D
	if tex == null:
		push_error("main: could not load " + path)
	return tex

# Static colour swatch next to each score, matching the recording -- re-call
# whenever colours are randomized (BoardController._randomize_colors()).
func _update_color_icons() -> void:
	p1_score.set_color_icon("res://assets/sprites/cicn_%d.png" % controller.p1_color_base)
	p2_score.set_color_icon("res://assets/sprites/cicn_%d.png" % controller.p2_color_base)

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

# Dismisses the win popup, matching the original's "Cool!" button -- confirmed
# via an emulator recording. The board/score stay as they are; a new game
# only starts via "New game" or the Players menu. Dismissal stays instant --
# only the popup's *opening* gets the zoom-rectangles effect (see
# _open_win_popup()).
func _on_cool_pressed() -> void:
	_dialog_dismissed = true
	win_popup.visible = false
	_celebrating = false

# The original had zero `snd` resources (CLAUDE.md) -- this is new audio,
# synthesized at runtime (audio/sfx.gd), not decoded/reused period content.
# Input.vibrate_handheld() is a documented no-op on desktop; mobile-only, and
# can't be verified from this desktop/headless setup, only wired here.
func _play_move_feedback() -> void:
	if controller.last_capture_count() > 0:
		sfx_player.stream = Sfx.capture()
		Input.vibrate_handheld(30)
		view.start_capture_wave(controller.last_landing_cell(), controller.last_captured_cells(), controller.last_captured_from())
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

func _on_restart() -> void:
	controller.restart()
	view.reload_colors()
	_update_color_icons()
	_celebrating = false
	_was_over = false
	_dialog_dismissed = false
	win_popup.visible = false
	view.queue_redraw()
	_refresh()
	_maybe_start_ai_turn()

func _process(delta: float) -> void:
	if not _celebrating or _celebration_frames.is_empty():
		return
	_celebration_t += delta
	var n := _celebration_frames.size()
	var idx := int(_celebration_t * CELEBRATION_COLOR_CYCLE_FPS) % n
	celebration.texture = _celebration_frames[idx]

	# Capture the container-assigned resting Y once layout has actually
	# settled (the first _process() tick after _start_celebration() -- by
	# then ContentVBox has stacked Celebration below the now-correctly-visible
	# WinnerBanner). The bounce offsets *relative* to this captured base,
	# rather than overwriting .position.y with an absolute value -- the
	# earlier version did the latter, which pinned Celebration near y=0
	# (the container's origin) every single frame regardless of where the
	# container actually wanted it, which was the real cause of the overlap.
	if not _celebration_base_captured:
		_celebration_base_pos_y = celebration.position.y
		_celebration_base_captured = true

	# Procedural "excited bounce" -- a repeating hop with a squash/stretch
	# accent at ground contact, built entirely from the winner's own idle
	# frames rather than new art. Loops for as long as the popup stays open.
	var phase: float = fmod(_celebration_t * CELEBRATION_BOUNCE_HZ, 1.0)
	var hop: float = absf(sin(phase * PI))  # 0 at ground, 1 at apex
	celebration.pivot_offset = celebration.size / 2.0
	celebration.position.y = _celebration_base_pos_y - hop * CELEBRATION_BOUNCE_HEIGHT
	var squash: float = (1.0 - hop) * CELEBRATION_SQUASH
	celebration.scale = Vector2(1.0 + squash, 1.0 - squash)

# A short pause before the AI replies so the human's move is visibly drawn
# first (a synchronous search would otherwise freeze the frame mid-tap).
# Also flips ai_thinking, which triggers a _refresh() on each transition --
# on Hard the search can take up to ~2s.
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
	var c := controller.counts()
	p1_score.set_score(c[0])
	p2_score.set_score(c[1])
	var over := controller.is_over()
	if over:
		var just_ended := not _was_over
		var r = controller.result()
		if r == "TIE":
			# No period art for this: the original's SHOWWINNER skipped the tie
			# case entirely (bug #4) so no "tie" banner was ever drawn -- and with
			# no status line anymore either, a tie is currently silent beyond the
			# sfx/haptic result feedback and Cool!/New game staying available.
			winner_banner.visible = false
		else:
			winner_banner.texture = _tex_p1_wins if r == "P1" else _tex_p2_wins
			winner_banner.visible = winner_banner.texture != null
		# winner_banner's visibility/texture must be finalized before
		# _start_celebration() makes Celebration visible -- ContentVBox skips
		# invisible siblings when stacking children, so if Celebration became
		# visible first, it would be laid out as if it were the *first* child
		# (right where the banner belongs) instead of below it. This was the
		# actual cause of the celebration overlapping the banner text, not a
		# sizing/spacing issue -- confirmed via a real recording showing the
		# overlap present even at rest (bounce phase 0), not just at the peak
		# of the hop.
		if just_ended:
			_dialog_dismissed = false
			_play_result_feedback()
			_start_celebration()
		cool_button.visible = true
		if just_ended and not _dialog_dismissed:
			_open_win_popup()
	else:
		win_popup.visible = false
	_was_over = over

# Returns the winning side's colour base (for cicn_<base>/+1/+2), or -1 for
# a tie (no single winner colour to celebrate with) or a still-ongoing game.
func _winner_color_base() -> int:
	match controller.result():
		"P1": return controller.p1_color_base
		"P2": return controller.p2_color_base
		_: return -1

func _start_celebration() -> void:
	var winner_base := _winner_color_base()
	if winner_base == -1:
		celebration.visible = false
		_celebrating = false
		return
	_celebration_frames = []
	for i in range(3):
		_celebration_frames.append(_load_tex("res://assets/sprites/cicn_%d.png" % (winner_base + i)))
	_celebrating = true
	_celebration_t = 0.0
	_celebration_base_captured = false
	celebration.scale = Vector2.ONE
	celebration.visible = true
	celebration.texture = _celebration_frames[0]
	get_tree().create_timer(CELEBRATION_SFX_DELAY).timeout.connect(_play_celebration_sound)

# Own player, not sfx_player -- _play_result_feedback()'s win/tie chime plays
# on sfx_player right as celebration starts and would otherwise get cut off
# instantly by a second .play() call on the same node. Guarded by
# _celebrating so a Cool!/New game click during the delay doesn't play a
# celebration sound for a celebration that's already been dismissed.
func _play_celebration_sound() -> void:
	if not _celebrating:
		return
	celebration_sfx_player.stream = Sfx.celebrate()
	celebration_sfx_player.play()

# Opens the win popup with the classic Mac "zoom rectangles" effect. The
# popup's final size depends on its content (a tie has no banner art, a win
# does), so the target rect isn't known until after one layout pass -- fade
# via modulate.a rather than visible=false, since a hidden Control is
# excluded from its parent Container's layout computation (the same reason
# _apply_logo_size() elsewhere in this file has to work around container-
# sizing quirks) while modulate alpha is purely a draw-time property. This
# means window_panel is never actually invisible during the sequence, so
# there's no flash of visible-then-hidden -- the first thing the player sees
# is the zoom animation, and the window fades in exactly as the outline
# lands on its real bounds.
func _open_win_popup() -> void:
	win_popup.visible = true
	window_panel.modulate.a = 0.0
	zoom_rect.visible = true
	await get_tree().process_frame
	zoom_rect.play(window_panel.get_global_rect())
	await zoom_rect.finished
	window_panel.modulate.a = 1.0

func _headless_smoke() -> void:
	# Scene loaded under headless: exercise the wiring, then quit(0).
	assert(controller.tap(0, 0) == "select")     # pick the P1 corner blob
	assert(controller.tap(1, 1) == "move")        # clone diagonally into (1,1)
	assert(controller.counts()[0] == 3)           # 2 opening + 1 clone
	assert(controller.current() == 2)             # turn passed to P2
	print("main.tscn headless smoke OK — counts ", controller.counts(), " turn P", controller.current())
	get_tree().quit(0)
