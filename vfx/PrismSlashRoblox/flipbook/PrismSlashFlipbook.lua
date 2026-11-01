--!strict
-- Prism Slash, FLIPBOOK version. ModuleScript (put it in ReplicatedStorage, run it on the client).
-- Plays the Blender render itself: PrismSlash_Flipbook.png (4x4 grid, 16 frames) on a ParticleEmitter.
--
-- Setup:
--   1. Upload PrismSlash_Flipbook.png and PrismSlash_Flipbook_Mirror.png (Asset Manager -> Images) and
--      paste their ids into TEXTURE / TEXTURE_MIRROR below.
--   2. From a LocalScript (e.g. on a RemoteEvent the server fires to every client):
--        PrismSlashFlipbook.Play(character.HumanoidRootPart.Position + Vector3.new(0, 2, 0))
--        PrismSlashFlipbook.Play(pos, { Mirror = true })   -- the back-swing of a combo
--
-- A particle always faces the camera, so the slash looks like the Blender camera saw it from every angle.
-- That suits a fixed top-down arena camera; it will look flat if the camera orbits low around it.

local Debris = game:GetService("Debris")

local TEXTURE = "rbxassetid://0" -- PrismSlash_Flipbook.png
local TEXTURE_MIRROR = "rbxassetid://0" -- PrismSlash_Flipbook_Mirror.png

local LIFETIME = 0.533 -- 16 frames at 30 fps (flipbook.lua)
local SIZE = 14.5 -- studs, the side of one frame
local PIVOT = Vector2.new(0.428, 0.511) -- slash pivot inside the frame (0..1 from the top-left)

local PrismSlashFlipbook = {}

export type Options = {
	Mirror: boolean?,
	Scale: number?, -- 1 = as built (arc radius ~4-5 studs)
	Rotation: number?, -- degrees, spins the whole slash on screen (around the frame centre, not the pivot)
}

function PrismSlashFlipbook.Play(pivotPosition: Vector3, opts: Options?)
	local o: Options = opts or {}
	local scale = o.Scale or 1
	local mirror = o.Mirror == true
	local size = SIZE * scale

	-- the particle is centred on its emitter; shift so the slash pivot lands on pivotPosition
	local camera = workspace.CurrentCamera
	local piv = Vector2.new(if mirror then 1 - PIVOT.X else PIVOT.X, PIVOT.Y)
	local offset = (camera.CFrame.RightVector * (0.5 - piv.X) + camera.CFrame.UpVector * (piv.Y - 0.5)) * size

	local holder = Instance.new("Part")
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.Transparency = 1
	holder.Size = Vector3.new(0.2, 0.2, 0.2)
	holder.CFrame = CFrame.new(pivotPosition + offset)

	local e = Instance.new("ParticleEmitter")
	e.Texture = if mirror then TEXTURE_MIRROR else TEXTURE
	e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4
	e.FlipbookMode = Enum.ParticleFlipbookMode.OneShot
	e.FlipbookFramerate = NumberRange.new(30) -- ignored by OneShot, which spreads the frames over Lifetime
	e.Lifetime = NumberRange.new(LIFETIME)
	e.Rate = 0
	e.Speed = NumberRange.new(0)
	e.Rotation = NumberRange.new(o.Rotation or 0)
	e.RotSpeed = NumberRange.new(0)
	e.Size = NumberSequence.new(size) -- studs across; if it comes out double/half size, tune SIZE once
	e.Transparency = NumberSequence.new(0)
	e.LightEmission = 0 -- normal blending: keeps the dark ink backing dark
	e.LightInfluence = 0 -- unlit, colours as rendered
	e.Brightness = 1
	e.ZOffset = 1
	e.Orientation = Enum.ParticleOrientation.FacingCamera
	e.Parent = holder
	holder.Parent = workspace
	e:Emit(1)
	Debris:AddItem(holder, LIFETIME + 0.2)
	return holder
end

return PrismSlashFlipbook
