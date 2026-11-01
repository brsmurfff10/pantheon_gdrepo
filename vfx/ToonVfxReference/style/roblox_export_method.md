# Exporting toon VFX to Roblox (ArenaVFX)

Worked examples:
- `C:\Users\lucas\ArenaVFX\MammonToon\export_mammon_toon.py` (a full champion kit)
- `C:\Users\lucas\ArenaVFX\export_maren_updated.py` (bubble + wave)

The ArenaVFX pipeline's own exporter is `C:\Users\lucas\ArenaVFX\export_vfx_meshes.py`. Read its docstring.

## File conventions (match them exactly)
- Write one `.glb` in the ArenaVFX root (`<Name>Meshes.glb`) with one object per mesh, named `<Prefix>Fx_<Name>`. Pick a prefix nobody else uses (check the existing `.glb` and `.lua` files).
- Centre each mesh on its own origin.
- Export with no materials: `export_materials="NONE"`, `export_yup=True`, `export_apply=True`.
- Build the vertices in Roblox axes (x right, y up, -z forward; 1 stud = 1 Blender metre), then convert each one to Blender as **(-x, z, y)**. Studio's Import 3D turns glTF half round about Y, and this conversion cancels that. It is a rotation, not a mirror, so triangle winding is kept.
- Write a companion `.lua` that returns `{ Colors = {...}, Meshes = { Name = { O = {x,y,z} } } }`, where `O` is the mesh's bounding-box centre in its model.
- Colour bands are separate meshes, `<Name>B0` (darkest) to `B3` (white-hot), so the Lua side colours each one (Neon for the hot bands, SmoothPlastic for the dark ones).
- `<Name>Ink` is an inverted hull: the same shape pushed out along its normals, faces flipped.
  - Keep the body it outlines mostly opaque (Transparency ≤ 0.2), or the hull's dark inside shows through.
  - Leave the Ink off anything with a hole in it (it shows as a dark disc).
- Open sheets (rings, puddles, cards, crescents) must be two-sided: add a reversed copy of every face on its own vertices.

## Turning shader looks into geometry
- **Bands driven by UV or height** (wave walls, sheets): cut the geometry at the band boundaries. Make the boundaries ragged with a per-angle sine sum, and share each boundary between the two neighbouring bands.
- **Animated reveals** (a slash sweeping, a film tearing): bake 2–4 stage meshes at moments in the animation, and let Lua flip between them.
  - Solve the band boundaries **per slice along the shape**, so each band is a smooth strip.
  - Don't classify cell by cell: that comes out stair-stepped.
- **Effects that depend on the viewing angle** (fresnel, rim bands) can't be baked. Use an outline hull plus a Glass/ForceField material, or a Highlight.
- **Things that aren't meshes:**
  - rings: existing `LioraFx_Ring`
  - speed streaks: Beams or Trails
  - UI: BillboardGui
  - afterimages and body coats: a clone of the character model with a Highlight
  - flipbook-ish puffs: the `Puff` mesh plus tweens

## Verify before handing over
1. Re-import the `.glb` in Blender.
2. Place each mesh at its `O` (in Blender coordinates that is `(-O.x, O.z, O.y)`).
3. Give each mesh its Lua colour.
4. Render with Workbench in object-colour mode, and look at the result.

Common catches:
- **Inside-out normals:** a mesh shows as only its ink. Check the face winding.
- **A dark inside showing through a hole:** the Ink hull. Drop it.
- **Cards seen from behind:** they face +Z; turn them toward the camera.

## Handing over
In the champion's folder, put:
- `sheets/` (the reference renders, copied from the Blender `render/` folder)
- a `README.md` covering: the style rules, a table of what each mesh is for, a timed beat list for every ability (spawn counts, sizes, easing, fade lengths), and what to build without meshes
- the export script

Then give the user a one-paragraph prompt to paste into the other console.
