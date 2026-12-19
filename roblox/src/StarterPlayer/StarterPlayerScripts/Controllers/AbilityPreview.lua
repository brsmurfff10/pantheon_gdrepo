-- Impact-area previews for the local hero's own abilities (polish 2026-12-18): where a skill will land, drawn on the
-- ground for the CASTER ONLY (client parts), before and while it is cast. Shapes come from the ability definitions
-- (Shared/AbilityDefinitions), never hard-coded:
--   * projectiles: a lane to Projectile.Range, the projectile's width (Radius * 2 + 0.6, the existing telegraph's);
--     a fan (Count > 1 with Spread) is a wedge;
--   * ground areas (and a bubble Barrier): a circle at the cursor clamped to Range (FixedRange: at exactly Range), plus
--     a faint range ring round the hero;
--   * cones: a wedge (Cone.Range, Cone.Angle);  self areas: a ring round the hero (Area / Zone radius);
--   * dashes and leaps: the path (the dasher's width) and the landing spot (Leap.Radius, else a small spot);
--   * a wall Barrier: the wall's footprint; Sandwall (Barrier.Sandwall): its arc through the aim point; a ring
--     Barrier (Barrier.Ring): the ring round the hero; a Beam or an ally-targeted SelfBuff (Range): the range ring;
--   * a SelfBuff burst / aura (a sub-table's Radius or BaseRadius of 3+, e.g. DuneShell, Taunt): a ring round the hero.
-- When it shows (AbilityController's input flow is unchanged):
--   * aiming (AimStarted .. AimEnded): an AimOnHold key held, a touch / gamepad button held (TouchPress: the touch
--     buttons and the pad's face buttons), or a Toggle shuffle: a live preview that follows the aim (the right stick /
--     touch drag move it through AimController, like the cursor);
--   * casting (CastCommitted with a CastTime): the preview stays up through the wind-up and fills from the hero
--     outward as the cast completes. CastTime abilities use late aim (the server fires where the cursor is when the
--     cast ends), so the preview keeps following the aim; dashes and instant abilities lock where they were aimed;
--   * an instant cast: a short flash where it went (FLASH s), so even a tap shows what it covered.
-- Primary (the basic attack) never draws: it repeats too often to be useful.
-- Style: the hero's class colour (a red / rose one, Slayer's, falls back to OnlineUi.Gold) washed toward warm white, a light fill and an ink
-- under-stroke so it reads on sand, snow and grass alike; matte (SmoothPlastic), never Neon. Enemy telegraphs
-- (TelegraphController) are red / rose and fill from the edge inward, so the two never read alike.
-- Parts are pooled and drawn immediate-mode each frame (unused pool parts are parked out of sight).
-- Setting: "AbilityPreview" ("Ability Range Preview", Gameplay > Combat, default on). EffectsController skips its own lane / arrow / cone /
-- area previews for the local hero while this is on (they would double up).
--   AbilityPreview.Start()   AbilityPreview.Enabled() -> boolean

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local AimController = require(script.Parent:WaitForChild("AimController"))
local InputController = require(script.Parent:WaitForChild("InputController"))

local AbilityPreview = {}

local player = Players.LocalPlayer

local FLASH = 0.32 -- s: an instant cast's preview fades over this
local FADE = 0.14 -- s: a cast preview fades after its release
local THICK = 0.06 -- studs: part thickness
local LIFT = 0.12 -- studs above the ground (above decals, below feet)
local RAIL = 0.34 -- studs: outline width (reads at the game camera's distance)
local INK_PAD = 0.2 -- studs: the ink under-stroke shows this much past each side of the outline
local RING_SEGMENTS = 40
local FILL_AIM = 0.8 -- fill transparency while aiming
local FILL_CAST = 0.62 -- the filled part during a cast
local OUTLINE_T = 0.12
local INK_T = 0.42
local RANGE_T = 0.4 -- the range ring's dashes
local PARK = CFrame.new(0, -5000, 0)
local DASH_WIDTH = ((Config.Combat :: any).CharacterRadius or 1.2) * 2
local INK = Color3.fromRGB(24, 15, 8) -- OnlineUi.Ink
local GOLD = Color3.fromRGB(240, 196, 92) -- OnlineUi.Gold
local WARM_WHITE = Color3.fromRGB(255, 244, 222)

local Classes: any = nil
local GraphicsSettings: any = nil

-- ------------------------------------------------------------------ settings and colour

local enabled = true
function AbilityPreview.Enabled(): boolean
	return enabled
end

local function heroColor(): Color3
	local classId = player:GetAttribute("OnlineClass")
	local def = Classes and classId and Classes.Get(classId)
	local color = if def and def.Color then def.Color else GOLD
	-- a red / rose class colour (Slayer) would read as an enemy telegraph: those get the soft gold instead
	local h = color:ToHSV()
	if h < 25 / 360 or h > 320 / 360 then
		return GOLD
	end
	return color
end

-- ------------------------------------------------------------------ the part pool (immediate mode)

local folder: Folder? = nil
type Pool = { Parts: { BasePart }, Used: number, Make: () -> BasePart }
local pools: { [string]: Pool } = {}

local function newPart(class: string): BasePart
	local p = Instance.new(class) :: BasePart
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Transparency = 1
	p.CFrame = PARK
	if p:IsA("Part") and class == "Part" then
		(p :: Part).Shape = Enum.PartType.Block
	end
	p.Parent = folder
	return p
end

local function pool(kind: string): Pool
	local pl = pools[kind]
	if not pl then
		pl = {
			Parts = {},
			Used = 0,
			Make = function()
				if kind == "Disc" then
					local p = newPart("Part") :: Part
					p.Shape = Enum.PartType.Cylinder
					return p
				elseif kind == "Wedge" then
					return newPart("WedgePart")
				end
				return newPart("Part")
			end,
		}
		pools[kind] = pl
	end
	return pl
end

local function take(kind: string, color: Color3, transparency: number): BasePart
	local pl = pool(kind)
	pl.Used += 1
	local p = pl.Parts[pl.Used]
	if not p then
		p = pl.Make()
		pl.Parts[pl.Used] = p
	end
	if p.Color ~= color then
		p.Color = color
	end
	if p.Transparency ~= transparency then
		p.Transparency = transparency
	end
	return p
end

local function beginFrame()
	for _, pl in pools do
		pl.Used = 0
	end
end

local parked: { [BasePart]: boolean } = {}
local function endFrame()
	for _, pl in pools do
		for i = pl.Used + 1, #pl.Parts do
			local p = pl.Parts[i]
			if not parked[p] then
				p.Transparency = 1
				p.CFrame = PARK
				parked[p] = true
			end
		end
		for i = 1, pl.Used do
			parked[pl.Parts[i]] = nil
		end
	end
end

-- ------------------------------------------------------------------ ground

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = false

local function groundAt(p: Vector3, fallbackY: number): Vector3
	local hit = workspace:Raycast(Vector3.new(p.X, fallbackY + 6, p.Z), Vector3.new(0, -24, 0), rayParams)
	return Vector3.new(p.X, (if hit then hit.Position.Y else fallbackY) + LIFT, p.Z)
end

-- ------------------------------------------------------------------ primitives

type Style = { Line: Color3, Fill: Color3, FillT: number, Alpha: number }

local function fade(t: number, alpha: number): number
	return 1 - (1 - t) * alpha
end

-- A flat bar from a to b (both on the ground), `width` wide, with an ink under-stroke.
local function bar(a: Vector3, b: Vector3, width: number, style: Style, ink: boolean)
	local d = b - a
	local len = d.Magnitude
	if len < 0.02 then
		return
	end
	local cf = CFrame.lookAt((a + b) / 2, b)
	if ink then
		local u = take("Box", INK, fade(INK_T, style.Alpha))
		u.Size = Vector3.new(width + INK_PAD * 2, THICK, len + INK_PAD)
		u.CFrame = cf * CFrame.new(0, -0.02, 0)
	end
	local p = take("Box", style.Line, fade(OUTLINE_T, style.Alpha))
	p.Size = Vector3.new(width, THICK, len)
	p.CFrame = cf
end

local function disc(center: Vector3, radius: number, color: Color3, transparency: number, layer: number)
	if radius < 0.05 then
		return
	end
	local p = take("Disc", color, transparency)
	p.Size = Vector3.new(THICK, radius * 2, radius * 2)
	p.CFrame = CFrame.new(center + Vector3.new(0, layer, 0)) * CFrame.Angles(0, 0, math.pi / 2)
end

-- A ring outline (segments), optionally only the arc from a0 to a1 (radians about +Y, 0 = +X).
local function ring(center: Vector3, radius: number, style: Style, width: number, transparency: number?, a0: number?, a1: number?, ink: boolean?)
	if radius < 0.2 then
		return
	end
	local from = a0 or 0
	local to = a1 or math.pi * 2
	local span = to - from
	local n = math.max(math.ceil(RING_SEGMENTS * math.abs(span) / (math.pi * 2)), 4)
	local step = span / n
	local t = transparency or OUTLINE_T
	for i = 0, n - 1 do
		local a = from + step * (i + 0.5)
		local pos = center + Vector3.new(math.cos(a) * radius, 0, -math.sin(a) * radius)
		local chord = 2 * radius * math.sin(math.abs(step) / 2) * 1.08
		local cf = CFrame.lookAt(pos, pos + Vector3.new(-math.sin(a), 0, -math.cos(a)))
		if ink ~= false then
			local u = take("Box", INK, fade(INK_T, style.Alpha))
			u.Size = Vector3.new(width + INK_PAD * 2, THICK, chord + INK_PAD * 0.5)
			u.CFrame = cf * CFrame.new(0, -0.02, 0)
		end
		local p = take("Box", style.Line, fade(t, style.Alpha))
		p.Size = Vector3.new(width, THICK, chord)
		p.CFrame = cf
	end
end

-- A filled flat triangle (two WedgeParts; EgoMoose's construction).
local function triangle(a: Vector3, b: Vector3, c: Vector3, color: Color3, transparency: number)
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local cross = ac:Cross(ab)
	if cross.Magnitude < 1e-5 or bc.Magnitude < 1e-5 then
		return
	end
	local right = cross.Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	local w1 = take("Wedge", color, transparency)
	w1.Size = Vector3.new(THICK, height, math.abs(ab:Dot(back)))
	w1.CFrame = CFrame.fromMatrix((a + b) / 2, right, up, back)
	local w2 = take("Wedge", color, transparency)
	w2.Size = Vector3.new(THICK, height, math.abs(ac:Dot(back)))
	w2.CFrame = CFrame.fromMatrix((a + c) / 2, -right, up, -back)
end

local function yawOf(dir: Vector3): number
	return math.atan2(-dir.Z, dir.X)
end

local function along(origin: Vector3, a: number, r: number): Vector3
	return origin + Vector3.new(math.cos(a) * r, 0, -math.sin(a) * r)
end

-- ------------------------------------------------------------------ shapes

local function lane(origin: Vector3, dir: Vector3, length: number, width: number, fill: number?, style: Style, cap: boolean?)
	local fallback = origin.Y - LIFT
	local finish = groundAt(origin + dir * length, fallback)
	local start = origin
	local side = Vector3.new(-dir.Z, 0, dir.X) * (width / 2)
	-- the fill under everything: the whole lane light, the cast's progress stronger
	local function fillBar(to: number, t: number, layer: number)
		if to < 0.05 then
			return
		end
		local e = start:Lerp(finish, to / length)
		local p = take("Box", style.Fill, fade(t, style.Alpha))
		p.Size = Vector3.new(width, THICK, (e - start).Magnitude)
		p.CFrame = CFrame.lookAt((start + e) / 2, e) * CFrame.new(0, layer, 0)
	end
	fillBar(length, style.FillT, -0.03)
	if fill then
		fillBar(length * fill, FILL_CAST, -0.01)
	end
	bar(start + side, finish + side, RAIL, style, true)
	bar(start - side, finish - side, RAIL, style, true)
	if cap ~= false then
		bar(finish - side, finish + side, RAIL * 1.4, style, true)
	end
end

local function circle(center: Vector3, radius: number, fill: number?, style: Style)
	disc(center, radius, style.Fill, fade(style.FillT, style.Alpha), -0.03)
	if fill then
		disc(center, radius * fill, style.Fill, fade(FILL_CAST, style.Alpha), -0.01)
	end
	ring(center, radius, style, RAIL)
	-- a small centre dot: where exactly it is aimed
	disc(center, math.min(0.35, radius * 0.12), style.Line, fade(0.2, style.Alpha), 0)
end

local function wedge(origin: Vector3, dir: Vector3, range: number, angle: number, fill: number?, style: Style)
	local half = math.rad(math.clamp(angle, 1, 359)) / 2
	local mid = yawOf(dir)
	local n = math.max(math.ceil(angle / 12), 2)
	local step = half * 2 / n
	local function fan(r: number, t: number, layer: number)
		if r < 0.1 then
			return
		end
		local o = origin + Vector3.new(0, layer, 0)
		for i = 0, n - 1 do
			local a0 = mid - half + step * i
			triangle(o, along(o, a0, r), along(o, a0 + step, r), style.Fill, fade(t, style.Alpha))
		end
	end
	fan(range, style.FillT, -0.03)
	if fill then
		fan(range * fill, FILL_CAST, -0.01)
	end
	ring(origin, range, style, RAIL, nil, mid - half, mid + half)
	bar(origin, along(origin, mid - half, range), RAIL, style, true)
	bar(origin, along(origin, mid + half, range), RAIL, style, true)
end

local function rangeRing(center: Vector3, radius: number, style: Style)
	-- dashed (one part per dash, a thin ink edge under each): only a guide, so lighter than the shape itself
	local n = math.clamp(math.floor(radius * 1.6), 24, 56)
	local step = math.pi * 2 / n
	local chord = 2 * radius * math.sin(step / 2) * 0.55
	for i = 0, n - 1 do
		local a = step * i
		local pos = center + Vector3.new(math.cos(a) * radius, 0, -math.sin(a) * radius)
		local cf = CFrame.lookAt(pos, pos + Vector3.new(-math.sin(a), 0, -math.cos(a)))
		local u = take("Box", INK, fade(0.7, style.Alpha))
		u.Size = Vector3.new(RAIL * 0.7 + INK_PAD * 2, THICK, chord + INK_PAD)
		u.CFrame = cf * CFrame.new(0, -0.02, 0)
		local p = take("Box", style.Line, fade(RANGE_T, style.Alpha))
		p.Size = Vector3.new(RAIL * 0.7, THICK, chord)
		p.CFrame = cf
	end
end

-- ------------------------------------------------------------------ what each ability draws

type Shot = { Slot: string, Def: any, Mode: string, Start: number, Ends: number, Aim: Vector3?, Dir: Vector3? }

local function flat(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 1e-3 then f.Unit else Vector3.new(0, 0, -1)
end

local function aimNow(root: BasePart, def: any): (Vector3, Vector3)
	local point = AimController.GetAimPoint() or (root.Position + AimController.GetAimDirection() * 10)
	local dir = flat(point - root.Position)
	if def.AimWithMovement then
		local move = InputController.GetMoveVector()
		if move.Magnitude > 0.1 then
			dir = flat(move)
			local reach = if def.Dash then def.Dash.Distance else def.Range or 10
			point = root.Position + dir * reach
		end
	end
	return point, dir
end

-- Draws one ability's shape. fill: 0..1 progress (a cast) or nil (aiming / a flash).
local function drawShape(root: BasePart, def: any, point: Vector3, dir: Vector3, fill: number?, style: Style)
	local feet = groundAt(root.Position, root.Position.Y - 3)
	local targeting = def.Targeting
	local function clampToRange(range: number?): Vector3
		local offset = Vector3.new(point.X - root.Position.X, 0, point.Z - root.Position.Z)
		if def.FixedRange and range then
			offset = dir * range
		elseif range and offset.Magnitude > range then
			offset = offset.Unit * range
		end
		return groundAt(root.Position + offset, feet.Y - LIFT)
	end
	if def.Dash then
		local dash = def.Dash
		local dist = dash.Distance or 10
		if targeting == "TargetedDash" then
			local offset = Vector3.new(point.X - root.Position.X, 0, point.Z - root.Position.Z)
			dist = math.min(offset.Magnitude, dist)
		end
		local land = groundAt(feet + dir * dist, feet.Y - LIFT)
		if dash.Teleport then
			ring(feet, 0.9, style, RAIL * 0.7)
		else
			lane(feet, dir, dist, DASH_WIDTH, fill, style, false)
		end
		local landRadius = (dash.Leap and dash.Leap.Radius) or (def.Cleave and def.Cleave.Range) or DASH_WIDTH * 0.75
		if def.Cleave then
			wedge(land, dir, def.Cleave.Range, def.Cleave.Angle or 90, nil, style)
		else
			circle(land, landRadius, if dash.Leap then fill else nil, style)
		end
		return
	end
	if def.Projectile then
		local proj = def.Projectile
		local range = proj.Range or def.Range or 20
		if (proj.Count or 1) > 1 and (proj.Spread or 0) > 0 then
			wedge(feet, dir, range, proj.Spread, fill, style)
		else
			lane(feet + dir * 0.6, dir, math.max(range - 0.6, 1), (proj.Radius or 0.5) * 2 + 0.6, fill, style)
		end
		return
	end
	if targeting == "Cone" and def.Cone then
		wedge(feet, dir, def.Cone.Range, def.Cone.Angle, fill, style)
		return
	end
	if targeting == "SelfArea" then
		local radius = (def.Area and def.Area.Radius) or (def.Zone and def.Zone.Radius)
		if radius then
			circle(feet, radius, fill, style)
		end
		return
	end
	if targeting == "Barrier" and def.Barrier and def.Barrier.Sandwall then
		-- Khepri's Sandwall: an arc of wall through the aim point, bowing away from the caster (KhepriService.WallArc)
		local wall = def.Barrier.Sandwall
		local at = clampToRange(def.Range)
		local centre = at - dir * wall.Radius
		local half = wall.Length / (2 * wall.Radius)
		local base = -math.atan2(dir.Z, dir.X)
		if def.Range then
			rangeRing(feet, def.Range, style)
		end
		ring(centre, wall.Radius, style, math.max(wall.Thickness or 1, RAIL), nil, base - half, base + half)
		if fill then
			ring(centre, wall.Radius, { Line = style.Fill, Fill = style.Fill, FillT = 0, Alpha = style.Alpha }, math.max(wall.Thickness or 1, RAIL) * 0.6, FILL_CAST, base - half, base - half + half * 2 * fill, false)
		end
		disc(at, 0.35, style.Line, fade(0.2, style.Alpha), 0)
		return
	end
	if targeting == "GroundArea" or (targeting == "Barrier" and def.Barrier and def.Barrier.Radius) then
		local radius = (def.Area and def.Area.Radius) or (def.Barrier and def.Barrier.Radius) or 2
		if def.Range and not def.FixedRange then
			rangeRing(feet, def.Range, style)
		end
		circle(clampToRange(def.Range), radius, fill, style)
		return
	end
	if targeting == "Barrier" and def.Barrier and def.Barrier.Length then
		local b = def.Barrier
		local centre = groundAt(feet + dir * (b.Distance or 3), feet.Y - LIFT)
		local side = Vector3.new(-dir.Z, 0, dir.X) * (b.Length / 2)
		lane(centre - side, flat(side), b.Length, 0.9, fill, style)
		return
	end
	if targeting == "Beam" and def.Range then
		rangeRing(feet, def.Range, style)
		return
	end
	if targeting == "Barrier" and def.Barrier and def.Barrier.Ring and def.Barrier.Ring.Radius then
		ring(feet, def.Barrier.Ring.Radius, style, RAIL * 1.4) -- a ring wall raised round the caster
		return
	end
	if targeting == "SelfBuff" then
		-- an ally-targeted buff: how far it reaches; a burst / aura round the caster (its sub-table's Radius): a ring
		if def.Range then
			rangeRing(feet, def.Range, style)
			return
		end
		for key, sub in def do
			if type(sub) == "table" and key ~= "OnHit" then
				local r = sub.Radius or sub.BaseRadius
				if type(r) == "number" and r >= 3 then
					circle(feet, r, fill, style)
					return
				end
			end
		end
	end
end

-- ------------------------------------------------------------------ state

local aiming: { [string]: Shot } = {}
local shots: { Shot } = {}

local function onAimStarted(slot: string, def: any)
	if slot == "Primary" or not def then
		return
	end
	aiming[slot] = { Slot = slot, Def = def, Mode = "Aim", Start = os.clock(), Ends = math.huge }
end

local function onAimEnded(slot: string)
	aiming[slot] = nil
end

-- AbilityController.CastCommitted(slot, definition, aimPoint, castTime)
local function onCommitted(slot: string, def: any, aimPoint: Vector3?, castTime: number)
	if slot == "Primary" or not def then
		return
	end
	aiming[slot] = nil
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return
	end
	local point, dir = aimNow(root, def)
	if aimPoint then
		point = aimPoint
		dir = flat(aimPoint - root.Position)
	end
	local now = os.clock()
	-- late aim (CastTime, not a dash): the preview follows the aim through the cast; otherwise it is locked
	local late = castTime > 0 and not def.Dash
	for i = #shots, 1, -1 do
		if shots[i].Slot == slot then
			table.remove(shots, i)
		end
	end
	table.insert(shots, {
		Slot = slot,
		Def = def,
		Mode = if castTime > 0 then "Cast" else "Flash",
		Start = now,
		Ends = now + (if castTime > 0 then castTime else 0) + (if castTime > 0 then FADE else FLASH),
		CastEnds = now + castTime,
		Aim = if late then nil else point,
		Dir = if late then nil else dir,
		Origin = if late then nil else root.Position,
	} :: any)
end

local function cancelShots()
	table.clear(shots)
end

local AbilityControllerRef: any = nil

local function render()
	beginFrame()
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if enabled and root and (next(aiming) or #shots > 0) then
		rayParams.FilterDescendantsInstances = { character :: Model, folder :: Folder, workspace.CurrentCamera :: Camera }
		local base = heroColor()
		local line = base:Lerp(WARM_WHITE, 0.35)
		local fillColor = base:Lerp(WARM_WHITE, 0.25)
		local now = os.clock()
		for _, shot in aiming do
			local point, dir = aimNow(root, shot.Def)
			local appear = math.clamp((now - shot.Start) / 0.08, 0, 1)
			drawShape(root, shot.Def, point, dir, nil, { Line = line, Fill = fillColor, FillT = FILL_AIM, Alpha = appear })
		end
		for i = #shots, 1, -1 do
			local shot: any = shots[i]
			if now >= shot.Ends then
				table.remove(shots, i)
				continue
			end
			local point, dir = shot.Aim, shot.Dir
			if not point then
				point, dir = aimNow(root, shot.Def)
			end
			local alpha, fill = 1, nil
			if shot.Mode == "Cast" and now < shot.CastEnds - 0.05 and AbilityControllerRef
				and now - shot.Start > 0.05 and AbilityControllerRef.GetCast() == nil
			then
				-- cancelled (Cancel Cast, an interrupt, a rejection): gone at once
				table.remove(shots, i)
				continue
			end
			if shot.Mode == "Cast" then
				local castLen = math.max(shot.CastEnds - shot.Start, 1e-3)
				fill = math.clamp((now - shot.Start) / castLen, 0, 1)
				if now > shot.CastEnds then
					alpha = 1 - (now - shot.CastEnds) / FADE
				end
			else
				alpha = 1 - (now - shot.Start) / FLASH
				fill = 1
			end
			-- a locked shot is drawn from where the hero stood (a dash's path stays put as they travel)
			local from: BasePart = root
			if shot.Origin then
				from = { Position = shot.Origin } :: any
			end
			drawShape(from, shot.Def, point, dir :: Vector3, fill, { Line = line, Fill = fillColor, FillT = FILL_AIM, Alpha = math.clamp(alpha, 0, 1) })
		end
	end
	endFrame()
end

local started = false
function AbilityPreview.Start()
	if started then
		return
	end
	started = true
	local f = Instance.new("Folder")
	f.Name = "AbilityPreview"
	f.Parent = workspace.CurrentCamera or workspace
	folder = f
	do
		local ok, mod = pcall(function()
			return require(Shared:WaitForChild("Online"):WaitForChild("Classes", 5))
		end)
		Classes = if ok then mod else nil
	end
	task.spawn(function()
		local ok, mod = pcall(function()
			return require(script.Parent:WaitForChild("GraphicsSettings"))
		end)
		if ok and mod then
			GraphicsSettings = mod
			mod.Watch("AbilityPreview", function(value)
				enabled = value ~= false
			end)
		end
	end)
	local AbilityController = require(script.Parent:WaitForChild("AbilityController"))
	AbilityControllerRef = AbilityController
	AbilityController.AimStarted:Connect(onAimStarted)
	AbilityController.AimEnded:Connect(onAimEnded)
	if AbilityController.CastCommitted then
		AbilityController.CastCommitted:Connect(onCommitted)
	end
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	local combatEvent = remotes:WaitForChild("CombatEvent") :: RemoteEvent
	combatEvent.OnClientEvent:Connect(function(kind, data)
		if type(data) ~= "table" then
			return
		end
		local me = player.Character
		if (kind == "Interrupted" and data.Target == me) or (kind == "CastCancelled" and (data.Caster == me or data.Target == me))
			or (kind == "Death" and (data.Target == me or data.Model == me))
		then
			cancelShots()
		elseif kind == "AbilityRejected" then
			for i = #shots, 1, -1 do
				if shots[i].Slot == data.Slot then
					table.remove(shots, i)
				end
			end
		end
	end)
	player.CharacterAdded:Connect(function()
		table.clear(aiming)
		cancelShots()
	end)
	-- after ArenaAbilities (Camera + 3): this frame's aim, and the release already sent
	RunService:BindToRenderStep("AbilityPreview", Enum.RenderPriority.Camera.Value + 4, function()
		local ok, err = pcall(render)
		if not ok then
			warn("[AbilityPreview]", err)
			endFrame()
		end
	end)
end

return AbilityPreview
