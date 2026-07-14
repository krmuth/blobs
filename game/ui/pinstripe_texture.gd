# pinstripe_texture.gd — procedurally synthesizes the classic Mac OS
# title-bar pinstripe pattern at runtime (no shipped binary asset), same
# precedent as audio/sfx.gd synthesizing SFX instead of shipping wav files.
extends RefCounted

# 2px-per-stripe (4px repeat) rather than a literal 1px stripe: the project
# runs canvas_items/expand stretch off a 390x844 base (project.godot), so a
# 1px source stripe can land on a sub-integer number of real device pixels
# depending on the platform's scale factor and blur under filtering even with
# nearest-neighbor sampling at odd scale ratios. 2px is still unmistakably a
# pinstripe and is robust across scale factors.
static func generate(stripe_px: int = 2, pairs: int = 8,
		color_a: Color = Color(0, 0, 0), color_b: Color = Color(1, 1, 1)) -> ImageTexture:
	var h := stripe_px * 2 * pairs
	var img := Image.create(2, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		var c := color_a if (y / stripe_px) % 2 == 0 else color_b
		img.set_pixel(0, y, c)
		img.set_pixel(1, y, c)
	return ImageTexture.create_from_image(img)
