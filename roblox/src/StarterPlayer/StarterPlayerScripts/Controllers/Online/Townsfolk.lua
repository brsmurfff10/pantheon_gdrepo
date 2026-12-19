-- Pantheon Online townsfolk (client only, cosmetic; visual polish step 5, "world life"). Ambient people in each
-- zone's safe zones (the towns, the Last Well caravanserai) and war camps (the Sundered Fields: soldiers), who walk
-- between open spots, stop and look about, and stand in pairs chatting with hand gestures. They are local, anchored,
-- non-colliding and non-queryable parts (CanQuery false: click-to-move, mouse hover, NPC clicks and aim rays never
-- see them), carry no nameplate and are never in a mob folder, so nothing can target them.
--
-- Where they walk: when the camera first comes near a safe zone, a walk grid (CELL studs) is built over it, a few
-- hundred cells per frame. A cell is open when a ray down from above (terrain and the zone's queryable parts) lands
-- on the floor, and it is not under the footprint of any non-queryable dressing (step 4's Dress models, Decor / Tall
-- props taller than ankle height). Cells near anything players use are closed too: NPCs (NPC_CLEAR studs, so nobody
-- crowds a quest giver), interactables, quest objects, secrets, gathering and fishing spots, stations, markers. A
-- walker only takes a straight leg whose every sample is an open cell, and pauses (turning to look) when a hero
-- stands in its way.
--
-- Bodies (polish step 6): townsfolk wear the same skinned Blender toon bodies as the NPCs (NpcBody kits), so
-- people in a town are one art style. Each culture has a pool of kits from OTHER zones' NPCs (KIT_POOL), tinted a
-- little by the culture's robe palette (KIT_TINT) so they read as generic folk; a kit worn by an NPC near the town
-- (NpcView's BodyKit attribute) is never picked, and walkers in one town prefer kits no other walker wears. The kit's
-- Walk clip loops while they walk (its cycle matched to their speed), Talk while they chat, its idles otherwise.
-- War-camp soldiers (spear and helmet), the Low preset and a missing kit fall back to the old part-built robed
-- figure (ZONE_STYLE: headcloth, kasa, shade hood, laurel, fur hood, Minoan curls, helmets with spears), ~11 parts
-- animated in the same BulkMoveTo. Far walkers update every third frame. At night fewer are out, and a third of
-- them carry a small lantern (hung from the kit's left hand bone).
--
-- Graphics: Gfx_AmbientLife false (the Low preset) removes them. Counts scale with the Quality preset (COUNT_SCALE)
-- and shadows are off below High.
--   Townsfolk.Start()   idempotent
--   Townsfolk.Stats() -> { Walkers, Parts, Grids, StepMs }

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Townsfolk = {}

local player = Players.LocalPlayer

local Weather: any = nil
local MapKit: any = nil
local NpcBody = require(script.Parent:WaitForChild("NpcBody"))

local CELL = 4
local NEAR = 240 -- studs from the focus to a safe zone's edge before its folk appear
local FAR = 320 -- and they go past this
local FAR_ANIM = 150 -- walkers further than this animate every third frame
local NPC_CLEAR = 7
local USE_CLEAR = 4.5
local GRID_PER_FRAME = 220
local COUNT_SCALE = { Low = 0.35, Medium = 0.6, High = 1, Ultra = 1 }

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local SKIN = { rgb(232, 196, 160), rgb(198, 150, 110), rgb(160, 110, 76), rgb(120, 82, 58), rgb(240, 214, 190) }

-- Per culture. Robe / Trim: palettes; Hat: the headwear builder; Skin: tones; Extra: carried things by day.
local ZONE_STYLE: { [string]: any } = {
	Desert = { Robe = { rgb(222, 206, 172), rgb(196, 112, 70), rgb(84, 98, 150), rgb(236, 228, 208), rgb(170, 132, 90) }, Trim = { rgb(56, 78, 132), rgb(168, 70, 48), rgb(222, 196, 146) }, Hat = "Headcloth", Skin = { SKIN[2], SKIN[3], SKIN[4] }, Extra = "Jar" },
	Yomi = { Robe = { rgb(44, 56, 104), rgb(120, 60, 50), rgb(70, 80, 64), rgb(150, 140, 120), rgb(40, 36, 44) }, Trim = { rgb(236, 226, 204), rgb(178, 54, 40) }, Hat = "Kasa", Skin = { SKIN[1], SKIN[5], SKIN[2] }, Extra = "Bundle" },
	Asphodel = { Robe = { rgb(150, 160, 160), rgb(120, 130, 136), rgb(176, 182, 178) }, Trim = { rgb(208, 210, 204), rgb(110, 150, 150) }, Hat = "Hood", Skin = { rgb(196, 210, 210), rgb(170, 186, 190) }, Ghost = true },
	Olympus = { Robe = { rgb(240, 236, 224), rgb(226, 220, 204), rgb(150, 44, 38), rgb(70, 96, 150) }, Trim = { rgb(206, 162, 78), rgb(150, 44, 38) }, Hat = "Laurel", Skin = { SKIN[1], SKIN[2], SKIN[5] }, Extra = "Amphora" },
	Frostveil = { Robe = { rgb(110, 84, 62), rgb(150, 52, 44), rgb(54, 76, 112), rgb(90, 96, 90) }, Trim = { rgb(214, 190, 120), rgb(220, 216, 206) }, Hat = "Fur", Skin = { SKIN[5], SKIN[1] }, Extra = "Bundle" },
	Labyrinth = { Robe = { rgb(164, 52, 38), rgb(52, 96, 150), rgb(226, 206, 160), rgb(200, 120, 60) }, Trim = { rgb(40, 32, 30), rgb(236, 220, 180) }, Hat = "Curls", Skin = { SKIN[2], SKIN[3] }, Extra = "Amphora" },
	Gehenna = { Robe = { rgb(96, 40, 34), rgb(66, 50, 46), rgb(120, 84, 56) }, Trim = { rgb(150, 104, 56), rgb(60, 30, 26) }, Hat = "Hood", Skin = { rgb(170, 110, 90), SKIN[3] } },
	Pandemonium = { Robe = { rgb(86, 46, 110), rgb(54, 44, 66), rgb(120, 96, 140) }, Trim = { rgb(150, 120, 170), rgb(214, 202, 176) }, Hat = "Hood", Skin = { rgb(200, 186, 210), SKIN[1] } },
	Concord = { Robe = { rgb(236, 230, 212), rgb(62, 92, 158) }, Trim = { rgb(212, 168, 82) }, Hat = "Helmet", Metal = rgb(212, 168, 82), Skin = { SKIN[1], SKIN[2], SKIN[3] }, Soldier = true },
	Pact = { Robe = { rgb(52, 42, 58), rgb(104, 58, 136) }, Trim = { rgb(214, 202, 176) }, Hat = "Helmet", Metal = rgb(70, 66, 78), Skin = { SKIN[1], SKIN[4] }, Soldier = true },
}

-- Toon-body pools by culture: NPC kits from other zones (never this zone's own NPCs) whose dress fits. KIT_TINT is
-- how far a robe colour from ZONE_STYLE tints the kit (Color multiplies the baked vertex colours).
local KIT_POOL: { [string]: { string } } = {
	Desert = { "Daedalus", "Aglaia", "Virgil", "Beatrice", "Myrtilos", "Akakallis", "Kallias", "Deukalion" },
	Yomi = { "Jokai", "Kiyoko", "Gonbei", "Sayo", "Ume", "Tetsuo", "Hoshiko" },
	Asphodel = { "Kallista", "Doros", "Phaedra", "Virgil", "Cassiel", "Abaddona" },
	Olympus = { "Aglaia", "Daedalus", "Kallias", "Akakallis", "Deukalion", "Myrtilos", "Beatrice" },
	Frostveil = { "Bragi", "Sigrun", "Ulfhild", "Deukalion" },
	Labyrinth = { "Deukalion", "Akakallis", "Myrtilos", "Kallias", "Aglaia", "Daedalus" },
	Gehenna = { "Gorrim", "Abaddona", "Virgil", "Mephisto", "Doros" },
	Pandemonium = { "Beatrice", "Cassiel", "Mephisto", "Abaddona", "Virgil" },
}
local KIT_TINT = 0.22
local KIT_CLEAR = 140 -- studs from the town centre (plus its radius) inside which an NPC's kit is off limits

local ZONE_CULTURE = {
	Outskirts = "Desert", Yomi = "Yomi", Asphodel = "Asphodel", Olympus = "Olympus", Frostveil = "Frostveil",
	Labyrinth = "Labyrinth", Gehenna = "Gehenna", Pandemonium = "Pandemonium",
}

local rng = Random.new()
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2) -- a Cylinder part's axis is X: this stands it up

local state = {
	Zone = nil :: string?,
	Folder = nil :: Folder?,
	FloorY = 0,
	Towns = {} :: { any },
	Walkers = {} :: { any },
	Frame = 0,
	Night = false,
	StepMs = 0,
}

----------------------------------------------------------------------------------------------------
-- Bodies
----------------------------------------------------------------------------------------------------

local function newPart(parent: Instance, name: string, size: Vector3, color: Color3, shape: Enum.PartType?, material: Enum.Material?, shadow: boolean?): BasePart
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = shadow == true
	p.Material = material or Enum.Material.SmoothPlastic
	if shape == Enum.PartType.Ball and (size.X ~= size.Y or size.Y ~= size.Z) then
		-- a Ball part is always round: an ellipsoid is a block with a sphere mesh
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = p
	elseif shape then
		p.Shape = shape
	end
	p.Size = size
	p.Color = color
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function choose(list: { any }): any
	return list[rng:NextInteger(1, #list)]
end

local function setLantern(body: any, on: boolean)
	body.LanternOn = on
	body.P.Lantern.Transparency = if on then 0.15 else 1
end

-- A figure: { Model, Parts = { name = part }, Offsets (rest frames relative to the feet), Height }
-- The kits NPCs near the town wear, plus how many walkers of this town already wear each kit.
local function kitUse(town: any): ({ [string]: boolean }, { [string]: number })
	local taken, used = {}, {}
	local figures = workspace:FindFirstChild("OnlineNpcFigures")
	if figures and town then
		local reach = (town.Radius or 0) + KIT_CLEAR
		for _, m in figures:GetChildren() do
			local kit = m:GetAttribute("BodyKit")
			local root = m:IsA("Model") and m.PrimaryPart
			if type(kit) == "string" and root then
				local d = Vector3.new(root.Position.X - town.Center.X, 0, root.Position.Z - town.Center.Z).Magnitude
				if d < reach then
					taken[kit] = true
				end
			end
		end
	end
	for _, w in state.Walkers do
		if w.Town == town and w.Body.Kit then
			used[w.Body.Kit] = (used[w.Body.Kit] or 0) + 1
		end
	end
	return taken, used
end

-- A townsperson in a toon NPC body, or nil (no pool, no kit left, the Low preset).
local function buildKitBody(parent: Instance, culture: string, style: any, shadow: boolean, town: any): any
	local pool = KIT_POOL[culture]
	if not pool or style.Soldier or player:GetAttribute("Gfx_Quality") == "Low" then
		return nil
	end
	local taken, used = kitUse(town)
	local best, fewest = {}, math.huge
	for _, id in pool do
		if not taken[id] and NpcBody.Has(id) then
			local n = used[id] or 0
			if n < fewest then
				best, fewest = { id }, n
			elseif n == fewest then
				table.insert(best, id)
			end
		end
	end
	if #best == 0 then
		return nil
	end
	local id = choose(best)
	local model = Instance.new("Model")
	model.Name = "Townsfolk"
	local s = rng:NextNumber(0.94, 1.04)
	local tint = Color3.new(1, 1, 1):Lerp(choose(style.Robe), KIT_TINT)
	local ok, specs = pcall(NpcBody.Build, model, id, s, tint)
	if not ok then
		warn(`[Townsfolk] kit body {id}: {specs}`)
		model:Destroy()
		return nil
	end
	for _, spec in specs do
		spec.Part.CastShadow = shadow
		if style.Ghost then
			spec.Part.Transparency = 0.35
		end
	end
	local lantern = newPart(model, "Lantern", Vector3.new(0.55, 0.75, 0.55) * s, rgb(255, 196, 110), nil, Enum.Material.Neon)
	lantern.Transparency = 1
	local body: any = { Model = model, S = s, P = { Lantern = lantern }, Style = style, Up = {}, Kit = id, Specs = specs, LanternOn = false }
	pcall(NpcBody.Animate, model, 0, false, 0, true) -- out of the bind pose before the first frame
	return body
end

local function buildBody(parent: Instance, culture: string, night: boolean, town: any?): any
	local style = ZONE_STYLE[culture] or ZONE_STYLE.Desert
	local shadow = (player:GetAttribute("Gfx_Quality") == "High" or player:GetAttribute("Gfx_Quality") == "Ultra")
	local kitBody = buildKitBody(parent, culture, style, shadow, town)
	if kitBody then
		if night then
			setLantern(kitBody, rng:NextNumber() < 0.4)
		end
		kitBody.Model.Parent = parent
		return kitBody
	end
	local model = Instance.new("Model")
	model.Name = "Townsfolk"
	local robe = choose(style.Robe)
	local trim = choose(style.Trim)
	local skin = choose(style.Skin)
	local s = rng:NextNumber(0.92, 1.06)
	local body: any = { Model = model, S = s, P = {}, Style = style, Up = {} }
	local function upright(p: BasePart): BasePart
		body.Up[p] = true
		return p
	end
	local P = body.P
	local dark = robe:Lerp(rgb(20, 16, 14), 0.55)
	P.LegL = upright(newPart(model, "Leg", Vector3.new(1.9, 0.52, 0.52) * s, dark, Enum.PartType.Cylinder))
	P.LegR = upright(newPart(model, "Leg", Vector3.new(1.9, 0.52, 0.52) * s, dark, Enum.PartType.Cylinder))
	P.Skirt = upright(newPart(model, "Robe", Vector3.new(1.9, 1.7, 1.7) * s, robe, Enum.PartType.Cylinder, Enum.Material.Fabric, shadow))
	P.Torso = upright(newPart(model, "Torso", Vector3.new(1.75, 1.45, 1.45) * s, robe, Enum.PartType.Cylinder, Enum.Material.Fabric, shadow))
	P.Sash = upright(newPart(model, "Sash", Vector3.new(0.32, 1.56, 1.56) * s, trim, Enum.PartType.Cylinder))
	P.ArmL = upright(newPart(model, "Arm", Vector3.new(1.7, 0.46, 0.46) * s, robe:Lerp(dark, 0.2), Enum.PartType.Cylinder, Enum.Material.Fabric))
	P.ArmR = upright(newPart(model, "Arm", Vector3.new(1.7, 0.46, 0.46) * s, robe:Lerp(dark, 0.2), Enum.PartType.Cylinder, Enum.Material.Fabric))
	P.Head = newPart(model, "Head", Vector3.one * 1.15 * s, skin, Enum.PartType.Ball, nil, shadow)
	if style.Ghost then
		for _, p in P do
			p.Transparency = 0.35
		end
		P.Head.Transparency = 0.25
	end
	local hat = style.Hat
	if hat == "Headcloth" then
		P.Hat = newPart(model, "Headcloth", Vector3.new(1.32, 0.85, 1.36) * s, choose(style.Trim), Enum.PartType.Ball, Enum.Material.Fabric)
		P.Hat2 = newPart(model, "Headcloth", Vector3.new(1.2, 1.1, 0.25) * s, choose(style.Trim), nil, Enum.Material.Fabric)
		body.HatAt = CFrame.new(0, 0.28 * s, 0.05 * s)
		body.Hat2At = CFrame.new(0, -0.35 * s, 0.6 * s)
	elseif hat == "Kasa" then
		P.Hat = newPart(model, "Kasa", Vector3.new(0.3, 2.6, 2.6) * s, rgb(196, 170, 110), Enum.PartType.Cylinder)
		P.Hat2 = newPart(model, "Kasa", Vector3.new(0.8, 1, 1) * s, rgb(180, 154, 96), Enum.PartType.Ball)
		body.HatAt = CFrame.new(0, 0.5 * s, 0) * CFrame.Angles(0, 0, math.pi / 2)
		body.Hat2At = CFrame.new(0, 0.7 * s, 0)
	elseif hat == "Hood" or hat == "Fur" then
		local c = if hat == "Fur" then rgb(196, 180, 156) else robe:Lerp(dark, 0.25)
		P.Hat = newPart(model, "Hood", Vector3.one * 1.42 * s, c, Enum.PartType.Ball, Enum.Material.Fabric)
		body.HatAt = CFrame.new(0, 0.1 * s, 0.16 * s)
		if hat == "Fur" then
			P.Hat2 = newPart(model, "Mantle", Vector3.new(2.1, 0.55, 1.6) * s, c, Enum.PartType.Ball, Enum.Material.Fabric)
			body.Hat2At = CFrame.new(0, -0.85 * s, 0.05 * s)
		end
	elseif hat == "Laurel" then
		P.Hat = newPart(model, "Hair", Vector3.new(1.2, 0.7, 1.2) * s, choose({ rgb(60, 44, 34), rgb(110, 80, 50), rgb(200, 190, 170) }), Enum.PartType.Ball)
		P.Hat2 = newPart(model, "Laurel", Vector3.new(0.18, 1.26, 1.26) * s, rgb(150, 170, 80), Enum.PartType.Cylinder)
		body.HatAt = CFrame.new(0, 0.3 * s, 0.08 * s)
		body.Hat2At = CFrame.new(0, 0.22 * s, 0) * CFrame.Angles(0, 0, math.pi / 2)
	elseif hat == "Curls" then
		P.Hat = newPart(model, "Hair", Vector3.new(1.25, 0.9, 1.3) * s, rgb(30, 24, 22), Enum.PartType.Ball)
		P.Hat2 = newPart(model, "Hair", Vector3.new(0.9, 1.1, 0.4) * s, rgb(30, 24, 22))
		body.HatAt = CFrame.new(0, 0.25 * s, 0.1 * s)
		body.Hat2At = CFrame.new(0, -0.35 * s, 0.5 * s)
	elseif hat == "Helmet" then
		P.Hat = newPart(model, "Helmet", Vector3.new(1.3, 0.9, 1.3) * s, style.Metal, Enum.PartType.Ball, Enum.Material.Metal)
		P.Hat2 = newPart(model, "Crest", Vector3.new(0.22, 0.5, 1.4) * s, choose(style.Trim), nil, Enum.Material.Fabric)
		body.HatAt = CFrame.new(0, 0.3 * s, 0)
		body.Hat2At = CFrame.new(0, 0.85 * s, 0.05 * s)
	end
	-- something carried
	local carry = nil
	if style.Soldier then
		carry = "Spear"
		P.Carry = newPart(model, "Spear", Vector3.new(0.18, 7.5, 0.18) * s, rgb(96, 70, 46), nil, Enum.Material.Wood)
		P.Carry2 = newPart(model, "SpearHead", Vector3.new(0.3, 0.9, 0.12) * s, style.Metal, nil, Enum.Material.Metal)
	elseif style.Extra and rng:NextNumber() < 0.3 then
		carry = style.Extra
		local c = if carry == "Jar" then rgb(176, 104, 66) elseif carry == "Amphora" then rgb(176, 92, 56) else choose(style.Trim)
		P.Carry = newPart(model, carry, Vector3.new(0.9, 1.1, 0.9) * s, c, if carry == "Bundle" then nil else Enum.PartType.Ball, Enum.Material.SmoothPlastic)
	end
	body.Carry = carry
	-- a hand lantern, lit for about a third of them at night (Townsfolk sets it as the night comes and goes)
	P.Lantern = newPart(model, "Lantern", Vector3.new(0.55, 0.75, 0.55) * s, rgb(255, 196, 110), nil, Enum.Material.Neon)
	P.Lantern.Transparency = 1
	body.LanternOn = false
	if night then
		setLantern(body, rng:NextNumber() < 0.4)
	end
	model.Parent = parent
	return body
end

-- Pose the figure at feet frame `root`. walk = gait phase (radians), stride 0..1, gesture 0..1 (talking),
-- look = head yaw (radians).
local function poseBody(body: any, root: CFrame, walk: number, stride: number, gesture: number, look: number, breathe: number, parts: { BasePart }, frames: { CFrame })
	local s = body.S
	local P = body.P
	if body.Kit then
		-- a toon body: the skinned mesh follows its root; NpcBody drives the bones (Townsfolk's step)
		for _, spec in body.Specs do
			table.insert(parts, spec.Part)
			table.insert(frames, root * spec.Offset)
		end
		if body.LanternOn then
			local hand = NpcBody.HandPosition(body.Model, "L") or (root * CFrame.new(-0.9 * s, 2.4 * s, 0)).Position
			table.insert(parts, P.Lantern)
			table.insert(frames, CFrame.new(hand - Vector3.new(0, 0.5 * s, 0)) * CFrame.Angles(0, math.sin(walk) * 0.2, math.sin(walk) * 0.15))
		end
		return
	end
	local swing = math.sin(walk) * 0.55 * stride
	local bob = math.abs(math.sin(walk)) * 0.14 * stride + math.sin(breathe * 1.7) * 0.03
	local hips = root * CFrame.new(0, 2.05 * s + bob, 0)
	local function put(p: BasePart?, cf: CFrame)
		if p then
			table.insert(parts, p)
			table.insert(frames, if body.Up[p] then cf * UPRIGHT else cf)
		end
	end
	put(P.LegL, hips * CFrame.new(-0.32 * s, 0, 0) * CFrame.Angles(swing, 0, 0) * CFrame.new(0, -0.95 * s, 0))
	put(P.LegR, hips * CFrame.new(0.32 * s, 0, 0) * CFrame.Angles(-swing, 0, 0) * CFrame.new(0, -0.95 * s, 0))
	put(P.Skirt, hips * CFrame.new(0, -0.15 * s, 0) * CFrame.Angles(math.sin(walk * 2) * 0.04 * stride, 0, 0))
	local chest = hips * CFrame.new(0, 1.5 * s, 0) * CFrame.Angles(-0.04 * stride, math.sin(walk) * 0.06 * stride, 0)
	put(P.Torso, chest)
	put(P.Sash, hips * CFrame.new(0, 0.75 * s, 0))
	local shoulderY = 0.7 * s
	local armSwing = -swing * 0.8
	-- the right arm talks: raised forward, waving in small arcs
	local talk = gesture * (0.9 + math.sin(breathe * 4.1) * 0.35)
	local talkL = gesture * math.max(0, math.sin(breathe * 2.3 + 1)) * 0.5
	local carry = body.Carry
	local leftArm = chest * CFrame.new(-1.02 * s, shoulderY, 0) * CFrame.Angles(armSwing + talkL, 0, -0.08) * CFrame.new(0, -0.8 * s, 0)
	local rightArm: CFrame
	if carry == "Spear" then
		rightArm = chest * CFrame.new(1.02 * s, shoulderY, 0) * CFrame.Angles(0.35, 0, 0.05) * CFrame.new(0, -0.8 * s, 0)
	elseif carry == "Jar" or carry == "Amphora" or carry == "Bundle" then
		-- held up on the shoulder / head
		rightArm = chest * CFrame.new(1.02 * s, shoulderY, 0) * CFrame.Angles(0, 0, math.rad(160)) * CFrame.new(0, -0.8 * s, 0)
	else
		rightArm = chest * CFrame.new(1.02 * s, shoulderY, 0) * CFrame.Angles(-armSwing + talk, 0, 0.08) * CFrame.new(0, -0.8 * s, 0)
	end
	put(P.ArmL, leftArm)
	put(P.ArmR, rightArm)
	local head = chest * CFrame.new(0, 1.45 * s, 0) * CFrame.Angles(gesture * math.sin(breathe * 3) * 0.08, look, 0)
	put(P.Head, head)
	if P.Hat then
		put(P.Hat, head * body.HatAt)
	end
	if body.LanternOn then
		local hand = leftArm * CFrame.new(0, -0.95 * s, 0)
		put(P.Lantern, CFrame.new(hand.Position - Vector3.new(0, 0.45 * s, 0)) * CFrame.Angles(0, math.sin(walk) * 0.2, math.sin(walk) * 0.15))
	end
	if P.Hat2 then
		put(P.Hat2, head * body.Hat2At)
	end
	if carry == "Spear" then
		local hand = rightArm * CFrame.new(0, -0.8 * s, 0)
		local spear = CFrame.new(hand.Position) * (root - root.Position) * CFrame.Angles(0.06, 0, 0)
		put(P.Carry, spear * CFrame.new(0, 1.2 * s, 0))
		put(P.Carry2, spear * CFrame.new(0, 5.4 * s, 0))
	elseif carry then
		put(P.Carry, (chest - chest.Position + (chest * CFrame.new(0.3 * s, 2.6 * s, 0)).Position))
	end
end

----------------------------------------------------------------------------------------------------
-- Walk grid
----------------------------------------------------------------------------------------------------

local function key(ix: number, iz: number): number
	return ix * 4096 + iz
end

local function zoneFolder(zone: string): Instance?
	local world = workspace:FindFirstChild("World")
	return world and world:FindFirstChild(zone)
end

-- Footprints that close cells: non-queryable dressing and props (rays don't see them), and clearances round the
-- things players use. Returns a list of { CFrame, half X, half Z } boxes and { pos, radius } discs.
local function collectBlockers(zone: string, center: Vector3, radius: number): ({ any }, { any })
	local boxes, discs = {}, {}
	local folder = zoneFolder(zone)
	if not folder then
		return boxes, discs
	end
	local reach = radius + 20
	local floor = state.FloorY
	local function near(p: Vector3): boolean
		return math.abs(p.X - center.X) < reach and math.abs(p.Z - center.Z) < reach
	end
	local dress = folder:FindFirstChild("Dress")
	if dress then
		for _, m in dress:GetChildren() do
			if m:IsA("Model") then
				local ok, cf, size = pcall(m.GetBoundingBox, m)
				if ok and near(cf.Position) then
					table.insert(boxes, { cf, size.X / 2 + 1.2, size.Z / 2 + 1.2 })
				end
			end
		end
	end
	local n = 0
	for _, sub in { "Decor", "Tall", "Pieces" } do
		local f = folder:FindFirstChild(sub)
		if f then
			for _, d in f:GetDescendants() do
				n += 1
				if n % 1500 == 0 then
					task.wait()
				end
				if d:IsA("BasePart") and not d.CanQuery and near(d.Position) then
					local size = d.Size
					local top = d.Position.Y + size.Magnitude / 2
					local footprint = math.max(size.X, size.Z)
					-- ankle-high litter (pebbles, grass, rugs) is walkable
					if top > floor + 1.3 and footprint > 0.7 and d.Position.Y - size.Magnitude / 2 < floor + 7 then
						table.insert(boxes, { d.CFrame, size.X / 2 + 0.9, size.Z / 2 + 0.9 })
					end
				end
			end
		end
	end
	local npcs = folder:FindFirstChild("Npcs")
	if npcs then
		for _, m in npcs:GetChildren() do
			local ok, cf = pcall(function()
				return (m :: any):GetPivot()
			end)
			if ok and near(cf.Position) then
				table.insert(discs, { cf.Position, NPC_CLEAR })
			end
		end
	end
	for _, sub in { "Interactables", "QuestObjects", "Secrets", "Gathering", "Fishing", "Stations", "Markers", "RiftObelisk", "Events" } do
		local f = folder:FindFirstChild(sub)
		if f then
			for _, m in f:GetChildren() do
				local ok, cf = pcall(function()
					return (m :: any):GetPivot()
				end)
				if ok and near(cf.Position) then
					table.insert(discs, { cf.Position, USE_CLEAR })
				end
			end
		end
	end
	return boxes, discs
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Include

-- Build a town's grid over several frames (call inside a task).
local function buildGrid(town: any)
	local zone = state.Zone :: string
	local folder = zoneFolder(zone)
	if not folder then
		return
	end
	local center, radius = town.Center, town.Radius
	local boxes, discs = collectBlockers(zone, center, radius)
	rayParams.FilterDescendantsInstances = { workspace.Terrain, folder }
	local open: { [number]: boolean } = {}
	local spots = {}
	local reach = math.floor(radius / CELL)
	local done = 0
	local floor = state.FloorY
	for ix = -reach, reach do
		for iz = -reach, reach do
			if state.Zone ~= zone then
				return
			end
			local x, z = center.X + ix * CELL, center.Z + iz * CELL
			if (ix * ix + iz * iz) * CELL * CELL <= radius * radius then
				done += 1
				if done % GRID_PER_FRAME == 0 then
					task.wait()
				end
				local ok = true
				local p = Vector3.new(x, floor, z)
				for _, disc in discs do
					if (Vector3.new(disc[1].X, floor, disc[1].Z) - p).Magnitude < disc[2] then
						ok = false
						break
					end
				end
				if ok then
					for _, box in boxes do
						local lp = box[1]:PointToObjectSpace(Vector3.new(x, box[1].Position.Y, z))
						if math.abs(lp.X) < box[2] and math.abs(lp.Z) < box[3] then
							ok = false
							break
						end
					end
				end
				if ok then
					local hit = workspace:Raycast(Vector3.new(x, floor + 40, z), Vector3.new(0, -60, 0), rayParams)
					ok = hit ~= nil and hit.Material ~= Enum.Material.Water and math.abs(hit.Position.Y - floor) < 1.4 and hit.Normal.Y > 0.85
				end
				if ok then
					open[key(ix, iz)] = true
				end
			end
		end
	end
	-- spots: open cells with open neighbours all round (room to stand)
	for k in open do
		local ix, iz = k // 4096, k % 4096
		if iz > 2048 then
			iz -= 4096
			ix += 1
		end
		if open[key(ix + 1, iz)] and open[key(ix - 1, iz)] and open[key(ix, iz + 1)] and open[key(ix, iz - 1)] then
			table.insert(spots, Vector3.new(center.X + ix * CELL, floor, center.Z + iz * CELL))
		end
	end
	town.Open = open
	town.Spots = spots
	town.Ready = true
end

local function cellOpen(town: any, p: Vector3): boolean
	local ix = math.floor((p.X - town.Center.X) / CELL + 0.5)
	local iz = math.floor((p.Z - town.Center.Z) / CELL + 0.5)
	return town.Open[key(ix, iz)] == true
end

local function lineOpen(town: any, a: Vector3, b: Vector3): boolean
	local d = (b - a).Magnitude
	local steps = math.max(1, math.ceil(d / 2))
	for i = 0, steps do
		if not cellOpen(town, a:Lerp(b, i / steps)) then
			return false
		end
	end
	return true
end

-- A walkable next destination from `from`: a straight leg, else two legs through a middle spot.
local function route(town: any, from: Vector3): { Vector3 }?
	local spots = town.Spots
	for _ = 1, 12 do
		local target = spots[rng:NextInteger(1, #spots)]
		local d = (target - from).Magnitude
		if d > 10 and d < 70 then
			if lineOpen(town, from, target) then
				return { target }
			end
			for _ = 1, 4 do
				local mid = spots[rng:NextInteger(1, #spots)]
				if lineOpen(town, from, mid) and lineOpen(town, mid, target) then
					return { mid, target }
				end
			end
		end
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Walkers
----------------------------------------------------------------------------------------------------

local function townsOf(zone: string): { any }
	local data = MapKit.ZoneData(zone)
	local origin = MapKit.Origin(zone)
	local towns = {}
	local list = {}
	for _, key in { "SafeZones", "WarCamps" } do -- the Sundered Fields have no safe zones, only the two war camps
		for _, safe in (type(data) == "table" and data[key]) or {} do
			table.insert(list, safe)
		end
	end
	for _, safe in list do
		if typeof(safe.Center) == "Vector3" and tonumber(safe.Radius) then
			local culture = if safe.Faction then safe.Faction else ZONE_CULTURE[zone] or "Desert"
			local radius = math.min(safe.Radius * 0.8, 110)
			table.insert(towns, {
				Id = safe.Id,
				Center = origin + Vector3.new(safe.Center.X, 0, safe.Center.Z) + Vector3.new(0, (tonumber(data.FloorY) or 0), 0),
				Radius = radius,
				Culture = culture,
				Base = if safe.Radius >= 110 then 9 else 5,
				Ready = false,
				Building = false,
			})
		end
	end
	return towns
end

local function removeWalker(i: number)
	local w = state.Walkers[i]
	w.Body.Model:Destroy()
	table.remove(state.Walkers, i)
end

local function spawnWalker(town: any, night: boolean)
	local spots = town.Spots
	if #spots == 0 then
		return
	end
	local at = spots[rng:NextInteger(1, #spots)]
	-- not on top of the hero
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and (Vector3.new(root.Position.X, at.Y, root.Position.Z) - at).Magnitude < 8 then
		return
	end
	local body = buildBody(state.Folder :: Folder, town.Culture, night, town)
	table.insert(state.Walkers, {
		Town = town,
		Body = body,
		Pos = at,
		Yaw = rng:NextNumber(0, math.pi * 2),
		Mode = "Idle",
		Timer = rng:NextNumber(1, 5),
		Path = nil,
		Speed = rng:NextNumber(4.2, 5.6) * (if body.Style.Soldier then 0.9 else 1),
		Walk = 0,
		Stride = 0,
		Gesture = 0,
		Look = 0,
		Phase = rng:NextNumber(0, 10),
		-- a crowd must not breathe or look about in step: each walker's own tempo, and its own fidget clock
		Rate = rng:NextNumber(0.82, 1.18),
		NextFidget = os.clock() + rng:NextNumber(3, 12),
		FidgetUntil = 0,
		FidgetAmp = 0,
		Partner = nil,
	})
end

local function heroBlocking(w: any): boolean
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			local offset = Vector3.new(root.Position.X - w.Pos.X, 0, root.Position.Z - w.Pos.Z)
			if offset.Magnitude < 4.5 then
				local ahead = Vector3.new(math.sin(w.Yaw), 0, math.cos(w.Yaw))
				if offset.Magnitude < 2 or offset.Unit:Dot(ahead) > 0.3 then
					return true
				end
			end
		end
	end
	return false
end

local function updateWalker(w: any, now: number, dt: number)
	local town = w.Town
	w.Timer -= dt
	local stride = 0
	local gesture = 0
	if w.Mode == "Walk" then
		local target = w.Path and w.Path[1]
		if not target then
			w.Mode = "Idle"
			w.Timer = rng:NextNumber(2, 7)
		elseif heroBlocking(w) then
			-- step aside: wait and look at the hero
			w.Look = math.sin(now * 0.8 + w.Phase) * 0.4
			w.Blocked = (w.Blocked or 0) + dt
			if w.Blocked > 3 then
				w.Path = nil
				w.Blocked = 0
				w.Mode = "Idle"
				w.Timer = 1
			end
		else
			w.Blocked = 0
			local offset = Vector3.new(target.X - w.Pos.X, 0, target.Z - w.Pos.Z)
			local dist = offset.Magnitude
			if dist < 0.6 then
				table.remove(w.Path, 1)
			else
				local wantYaw = math.atan2(offset.X, offset.Z)
				local dy = (wantYaw - w.Yaw + math.pi) % (2 * math.pi) - math.pi
				w.Yaw += math.clamp(dy, -dt * 5, dt * 5)
				local move = math.min(dist, w.Speed * dt)
				w.Pos += offset.Unit * move
				stride = 1
				w.Walk += dt * w.Speed * 1.55
			end
			w.Look = 0
		end
	elseif w.Mode == "Chat" then
		local partner = w.Partner
		if not partner or partner.Mode ~= "Chat" or w.Timer <= 0 then
			w.Mode = "Idle"
			w.Timer = rng:NextNumber(0.5, 2)
			w.Partner = nil
		else
			local offset = Vector3.new(partner.Pos.X - w.Pos.X, 0, partner.Pos.Z - w.Pos.Z)
			if offset.Magnitude > 0.1 then
				local wantYaw = math.atan2(offset.X, offset.Z)
				local dy = (wantYaw - w.Yaw + math.pi) % (2 * math.pi) - math.pi
				w.Yaw += math.clamp(dy, -dt * 3, dt * 3)
			end
			-- take turns: one talks while the other nods
			local turn = math.floor((now + (if w.Leader then 0 else 3)) / 3) % 2 == 0
			gesture = if turn then 1 else 0.15
			w.Look = math.sin(now * 0.6 + w.Phase) * 0.15
		end
	elseif w.Mode == "Idle" then
		local rate = w.Rate or 1
		w.Look = math.sin(now * 0.45 * rate + w.Phase) * 0.7
		-- now and then a small gesture while standing about (a hand raised, a word to nobody): kit bodies play
		-- their Talk clip for it (NpcBody.Animate talking), part figures lift the right arm
		if now >= (w.NextFidget or math.huge) then
			w.NextFidget = now + rng:NextNumber(7, 16)
			w.FidgetUntil = now + rng:NextNumber(1.2, 2.4)
			w.FidgetAmp = rng:NextNumber(0.55, 0.9)
		end
		if now < (w.FidgetUntil or 0) then
			gesture = w.FidgetAmp or 0.6
		end
		if w.Timer <= 0 then
			-- a chat with a nearby idle walker, else a walk
			local mate = nil
			if rng:NextNumber() < 0.45 then
				for _, other in state.Walkers do
					if other ~= w and other.Town == town and other.Mode == "Idle" and (other.Pos - w.Pos).Magnitude < 18 then
						mate = other
						break
					end
				end
			end
			if mate then
				-- walk up to them, then talk
				local offset = mate.Pos - w.Pos
				local stand = mate.Pos - offset.Unit * 3.2
				if offset.Magnitude > 3.2 and lineOpen(town, w.Pos, stand) and cellOpen(town, stand) then
					w.Path = { stand }
					w.Mode = "Walk"
					w.ChatWith = mate
					mate.Mode = "Wait"
					mate.Timer = 12
				else
					w.Timer = rng:NextNumber(1, 3)
				end
			else
				local path = route(town, w.Pos)
				if path then
					w.Path = path
					w.Mode = "Walk"
				else
					w.Timer = rng:NextNumber(2, 4)
				end
			end
		end
	end
	if w.Mode == "Wait" then
		w.Look = math.sin(now * 0.45 + w.Phase) * 0.4
		if w.Timer <= 0 then
			w.Mode = "Idle"
			w.Timer = rng:NextNumber(1, 3)
		end
	end
	-- arrived next to a chat mate
	if w.Mode == "Idle" and w.ChatWith then
		local mate = w.ChatWith
		w.ChatWith = nil
		if mate.Mode == "Wait" and (mate.Pos - w.Pos).Magnitude < 5 then
			local length = rng:NextNumber(7, 14)
			w.Mode, mate.Mode = "Chat", "Chat"
			w.Partner, mate.Partner = mate, w
			w.Timer, mate.Timer = length, length
			w.Leader, mate.Leader = true, false
		end
	end
	w.Stride += (stride - w.Stride) * math.min(1, dt * 8)
	w.Gesture += (gesture - w.Gesture) * math.min(1, dt * 4)
end

----------------------------------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------------------------------

local function teardown()
	if state.Folder then
		state.Folder:Destroy()
	end
	state.Folder = nil
	state.Zone = nil
	table.clear(state.Towns)
	table.clear(state.Walkers)
end

local function build(zone: string)
	teardown()
	local data = MapKit.ZoneData(zone)
	if type(data) ~= "table" then
		return
	end
	state.Zone = zone
	state.FloorY = MapKit.Origin(zone).Y + (tonumber(data.FloorY) or 0)
	state.Towns = townsOf(zone)
	local folder = Instance.new("Folder")
	folder.Name = "PantheonTownsfolk"
	folder.Parent = workspace
	state.Folder = folder
end

local function step(dt: number)
	local zone = if Weather.Active() and player:GetAttribute("Gfx_AmbientLife") ~= false then player:GetAttribute("OnlineZone") else nil
	if typeof(zone) ~= "string" then
		zone = nil
	end
	if zone ~= state.Zone then
		if zone then
			build(zone :: string)
		else
			teardown()
		end
	end
	if not state.Zone then
		return
	end
	local focus = Weather.Focus()
	if not focus then
		return
	end
	local started = os.clock()
	local now = started
	state.Frame += 1
	local night = (Weather.Clock().Night or 0) > 0.55
	if night ~= state.Night then
		state.Night = night
		for _, w in state.Walkers do
			setLantern(w.Body, night and rng:NextNumber() < 0.4)
		end
	end
	local scale = COUNT_SCALE[player:GetAttribute("Gfx_Quality") :: any] or 1
	for _, town in state.Towns do
		local d = (Vector3.new(town.Center.X - focus.X, 0, town.Center.Z - focus.Z)).Magnitude - town.Radius
		if d < NEAR and not town.Ready and not town.Building then
			town.Building = true
			task.spawn(function()
				local ok, err = pcall(buildGrid, town)
				if not ok then
					warn("[Townsfolk] grid:", err)
				end
			end)
		end
		local want = 0
		if town.Ready and d < NEAR then
			want = math.floor(town.Base * scale * (if night then 0.55 else 1) + 0.5)
		end
		local have = 0
		for i = #state.Walkers, 1, -1 do
			local w = state.Walkers[i]
			if w.Town == town then
				have += 1
				if d > FAR - town.Radius or have > want then
					-- leave quietly (don't pop out mid-chat in view: only when far, or when idle)
					if d > FAR - town.Radius or w.Mode == "Idle" then
						removeWalker(i)
						have -= 1
					end
				end
			end
		end
		if town.Ready and have < want and state.Frame % 10 == 0 then
			spawnWalker(town, night)
		end
	end
	local parts: { BasePart } = {}
	local frames: { CFrame } = {}
	for _, w in state.Walkers do
		local far = (Vector3.new(w.Pos.X - focus.X, 0, w.Pos.Z - focus.Z)).Magnitude > FAR_ANIM
		w.Acc = (w.Acc or 0) + dt
		if not far or (state.Frame + w.Phase) % 3 < 1 then
			local wdt = math.min(w.Acc, 0.2)
			w.Acc = 0
			updateWalker(w, now, wdt)
			local root = CFrame.new(w.Pos) * CFrame.Angles(0, w.Yaw + math.pi, 0)
			poseBody(w.Body, root, w.Walk, w.Stride, w.Gesture, w.Look, now * (w.Rate or 1) + w.Phase, parts, frames)
			if w.Body.Kit then
				NpcBody.SetWalking(w.Body.Model, w.Stride > 0.35, w.Speed)
				NpcBody.Animate(w.Body.Model, wdt, w.Gesture > 0.5, w.Look, true)
			end
		end
	end
	if #parts > 0 then
		workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
	end
	state.StepMs = state.StepMs * 0.95 + (os.clock() - started) * 1000 * 0.05
end

function Townsfolk.Stats(): any
	local ready = 0
	for _, town in state.Towns do
		if town.Ready then
			ready += 1
		end
	end
	local spots = {}
	for _, town in state.Towns do
		table.insert(spots, town.Id .. ":" .. (if town.Spots then #town.Spots else -1))
	end
	return {
		Zone = state.Zone,
		Walkers = #state.Walkers,
		Parts = if state.Folder then #state.Folder:GetDescendants() else 0,
		Grids = ready .. "/" .. #state.Towns,
		Spots = table.concat(spots, " "),
		StepMs = math.floor(state.StepMs * 1000) / 1000,
	}
end

local started = false

function Townsfolk.Start()
	if started then
		return
	end
	started = true
	local okW, weather = pcall(require, script.Parent:WaitForChild("Weather"))
	local okM, mapKit = pcall(require, script.Parent:WaitForChild("MapKit"))
	if not okW or type(weather) ~= "table" or not okM or type(mapKit) ~= "table" then
		warn("[Townsfolk] needs Weather and MapKit:", weather, mapKit)
		return
	end
	Weather = weather
	MapKit = mapKit
	local failures = 0
	RunService.RenderStepped:Connect(function(dt)
		if failures > 5 then
			return
		end
		local ok, err = pcall(step, dt)
		if not ok then
			failures += 1
			warn("[Townsfolk] step:", err)
			if failures > 5 then
				warn("[Townsfolk] stopped after repeated errors")
				pcall(teardown)
			end
		end
	end)
	if RunService:IsStudio() then
		local probe = Instance.new("BindableFunction")
		probe.Name = "TownsfolkStats"
		probe.OnInvoke = Townsfolk.Stats
		probe.Parent = script.Parent
	end
end

return Townsfolk
