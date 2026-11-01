-- Prism Slash flipbook (PrismSlash_Flipbook.png, 4x4 grid, made by make_flipbook.py).
-- The frames are the Blender render itself (Blender frames 2-17 at 30 fps), on a transparent background.
return {
	Lifetime = 0.533,          -- seconds: the 16 frames play once over the particle's life
	SizeStuds = 14.50,         -- the frame's side in studs (the arc's radius is ~4-5 studs)
	Pivot = { 0.428, 0.511 },   -- where the slash pivot sits in the frame (0..1, from the top-left)
	MirrorPivot = { 0.572, 0.511 },
}
