# pixel_corner_stylebox.gd — a StyleBox with genuinely pixelated (stepped)
# corners, not StyleBoxFlat's always-antialiased curve. Classic 1-bit Mac OS
# rounded rects were built from a small staircase of pixel blocks, not a
# smooth arc; StyleBoxFlat has no way to represent that (corner_detail only
# controls how many segments approximate a curve, it can't produce hard
# steps), so this draws the shape as a union of plain rects instead.
#
# Border is faked by drawing the stepped silhouette twice: once full-size in
# border_color, then again inset by border_width in bg_color on top -- much
# simpler than tracing a stepped outline stroke, and looks the same.
extends StyleBox
class_name PixelCornerStyleBox

@export var bg_color: Color = Color(1, 1, 1, 1)
@export var border_color: Color = Color(0.25, 0.25, 0.25, 1)
@export var border_width: int = 2
@export var step_size: int = 2
@export var step_count: int = 3
# For a ring-only style (e.g. a focus outline) rather than a filled button.
@export var draw_center: bool = true
# Grows the drawn rect outward before drawing, same purpose as
# StyleBoxFlat.expand_margin_* -- used to make a focus ring sit outside the
# base button rather than exactly on top of it.
@export var expand_margin: float = 0.0

func _draw_stepped_rect(to_canvas_item: RID, rect: Rect2, color: Color) -> void:
	var x := rect.position.x
	var y := rect.position.y
	var w := rect.size.x
	var h := rect.size.y
	var cut := step_count * step_size
	if w <= 0 or h <= 0:
		return
	if h < cut * 2 or w < cut * 2:
		RenderingServer.canvas_item_add_rect(to_canvas_item, rect, color)
		return
	for i in range(step_count):
		var inset: float = (step_count - 1 - i) * step_size
		var top_strip := Rect2(x + inset, y + i * step_size, w - 2 * inset, step_size)
		RenderingServer.canvas_item_add_rect(to_canvas_item, top_strip, color)
		var bottom_strip := Rect2(x + inset, y + h - (i + 1) * step_size, w - 2 * inset, step_size)
		RenderingServer.canvas_item_add_rect(to_canvas_item, bottom_strip, color)
	var middle := Rect2(x, y + cut, w, h - 2 * cut)
	RenderingServer.canvas_item_add_rect(to_canvas_item, middle, color)

func _draw(to_canvas_item: RID, rect: Rect2) -> void:
	var r := rect.grow(expand_margin)
	if border_width > 0:
		_draw_stepped_rect(to_canvas_item, r, border_color)
		if draw_center:
			_draw_stepped_rect(to_canvas_item, r.grow(-border_width), bg_color)
	elif draw_center:
		_draw_stepped_rect(to_canvas_item, r, bg_color)
