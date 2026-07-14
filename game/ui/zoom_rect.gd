# zoom_rect.gd — classic Mac OS "zoom rectangles" window-open effect: a
# rapid series of growing rectangle outlines interpolating from a point to
# the window's final bounds. Self-contained -- only reads a target Rect2 and
# draws; never touches rules/AI/board-controller code.
extends Control

signal finished

# Reverted from a brief speed-up attempt (0.13/0.035) -- the author felt that
# read too fast and asked for it back close to the original feel, plus a
# touch slower still.
const DURATION := 0.2
# The authentic effect draws several nested rects per frame, not just one --
# staggering their interpolation gives that "concentric rings" look cheaply.
const RING_COUNT := 4
const RING_STAGGER := 0.055
const LINE_WIDTH := 2.0

var _start_rect := Rect2()
var _end_rect := Rect2()
var _t := 0.0
var _playing := false
var _tween: Tween

# target_rect must already be in this Control's local coordinate space.
# Callers should give ZoomRect the same full-rect anchors as its popup
# container (flush at the same ancestor origin) so a target obtained via
# some_node.get_global_rect() can be passed straight through with no offset
# math -- see main.gd's _open_win_popup().
func play(target_rect: Rect2) -> void:
	if _tween:
		_tween.kill()
	_end_rect = target_rect
	var c := target_rect.get_center()
	_start_rect = Rect2(c - Vector2(4, 4), Vector2(8, 8))
	_t = 0.0
	_playing = true
	visible = true
	_tween = create_tween()
	_tween.tween_method(_step, 0.0, 1.0, DURATION)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_tween.finished.connect(_on_finished)

func _step(t: float) -> void:
	_t = t
	queue_redraw()

func _on_finished() -> void:
	_playing = false
	visible = false
	finished.emit()

func _draw() -> void:
	if not _playing:
		return
	for i in range(RING_COUNT):
		var ti: float = clampf(_t - i * RING_STAGGER, 0.0, 1.0)
		var pos: Vector2 = _start_rect.position.lerp(_end_rect.position, ti)
		var size: Vector2 = _start_rect.size.lerp(_end_rect.size, ti)
		draw_rect(Rect2(pos, size), Color.BLACK, false, LINE_WIDTH)
