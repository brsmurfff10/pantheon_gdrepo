-- Prism Slash, BEAM version. ModuleScript (put it in ReplicatedStorage, run it on the client).
-- A live copy of the Blender slash shader: each layer is a chain of curved Beams whose attachments are spread
-- over the visible part of the arc every frame (head sweeping in, tail eating it), with hard colour bands from
-- a striped texture and a hard hot/cool seam picked per segment. Same maths as make_beam_assets.py (the
-- preview GIF is drawn by that Python twin).
--
-- Setup:
--   1. Upload every textures/PrismBeam_*.png (Asset Manager -> Images), paste the ids into TEX below.
--   2. Lighting: add a BloomEffect (Intensity ~0.8, Size ~24, Threshold ~0.95) so the white edge glows.
--   3. From a LocalScript (e.g. on a RemoteEvent the server fires to every client):
--        local cf = PrismSlashBeam.FacingCamera(root.Position + Vector3.new(0, 2, 0))
--        PrismSlashBeam.Play(cf)                      -- or Play(cf, { Mirror = true }) for a back-swing
--
-- The slash lies in the XY plane of the CFrame you pass, seen from its +Z side, sweeping from upper-left,
-- over the top, to lower-right. FacingCamera() builds one turned to the camera and rolled diagonal like the
-- Blender version; pass your own CFrame to lay it along the character instead.
--
-- FIRST TEST: if the white edge comes out on the INSIDE of the arc, set BAND_FLIP = true. If the strips
-- bulge outward between attachments in a scalloped way, set USE_CURVES = false.

local RunService = game:GetService("RunService")

local BAND_FLIP = false
local USE_CURVES = true

local TEX = {
	Shadow = "rbxassetid://0",
	Outer = "rbxassetid://0",
	MainHot = "rbxassetid://0",
	MainCool = "rbxassetid://0",
	Inner = "rbxassetid://0",
	RibPink = "rbxassetid://0",
	RibCyan = "rbxassetid://0",
	Flash = "rbxassetid://0",
	Edge = "rbxassetid://0",
}

local SPEED = 0.65 -- Blender's speed-up: authored frame f plays at (f - 1) * 0.65 / 30 s
local END_FRAME = 17.5
local A0, A1 = math.rad(140), math.rad(-75)
local R_IN, R_OUT, CUP = 2.2, 4.1, 0.35

-- name, r0, r1, cup, hot texture, cool texture, thin, ragged, shift, seed, lag, tend, segments, zoffset
local LAYERS = {
	{ "Shadow", R_IN - 0.2, R_OUT + 0.45, CUP, "Shadow", nil, 0.7, 0.3, 0.0, 11.0, 0.4, 4.9, 28, 0.0 },
	{ "Outer", R_OUT + 0.15, R_OUT + 0.75, CUP * 1.6, "Outer", nil, 0.9, 0.45, 0.0, 3.0, 1.0, 6.0, 18, 0.05 },
	{ "Main", R_IN, R_OUT, CUP, "MainHot", "MainCool", 0.6, 0.45, 0.55, 0.0, 0.0, 6.0, 40, 0.1 },
	{ "Inner", R_IN - 0.55, R_IN - 0.1, CUP * 0.3, "Inner", nil, 0.8, 0.7, 0.0, 7.0, -0.5, 4.5, 18, 0.15 },
	{ "RibPink", R_OUT + 0.85, R_OUT + 1.0, CUP * 2.0, "RibPink", nil, 0.4, 0.15, 0.0, 13.0, 0.8, 8.2, 16, 0.2 },
	{ "RibCyan", R_OUT + 1.15, R_OUT + 1.26, CUP * 2.3, "RibCyan", nil, 0.4, 0.15, 0.0, 17.0, 1.4, 9.6, 16, 0.2 },
	{ "RibInner", R_IN - 0.9, R_IN - 0.78, CUP * 0.2, "RibPink", nil, 0.4, 0.15, 0.0, 13.0, 1.1, 6.9, 16, 0.2 },
}
-- layers whose outer band is white get a glowing edge overlay
local HAS_EDGE = { Main = true, Inner = true, RibPink = true, RibCyan = true, RibInner = true }

local function clamp01(x)
	return math.clamp(x, 0, 1)
end

local function easeOut(t)
	return 1 - (1 - clamp01(t)) ^ 2.2
end

local function easeIn(t)
	return clamp01(t) ^ 2.2
end

local function nz(x, s)
	return 0.5 + 0.22 * math.sin(7.1 * x + s) + 0.16 * math.sin(13.7 * x + 2.3 * s) + 0.1 * math.sin(23.0 * x + 0.7 * s)
end

local function window(L, f)
	local lag, tend = L[11], L[12]
	local h0, h1 = 3 + math.max(lag, 0), 6 + lag
	local t0, t1 = h1 + 1, h1 + tend
	local head = easeOut((f - h0) / (h1 - h0)) * (if L[1] == "Shadow" then 0.98 else 1)
	local tail
	if f <= h1 then
		tail = 0
	elseif f >= t0 then
		tail = 0.04 + 0.96 * easeIn((f - t0) / (t1 - t0))
	else
		tail = 0.04 * (f - h1)
	end
	return head, tail
end

local function edgeAt(L, u, head, tail)
	local thin, ragged, seed = L[7], L[8], L[10]
	local lw = clamp01((u - tail) / (head - tail))
	local cap = clamp01((head - u) / 0.05)
	local w = (lw ^ thin) * (cap ^ 0.45) * math.max(math.sin(math.pi * u), 0) ^ 0.55
	return math.max(0, w * (0.82 + (nz(u * 3, seed) - 0.5) * ragged * 2))
end

local function newBeam(parent, texture, zoff, glow)
	local b = Instance.new("Beam")
	b.FaceCamera = true
	b.Segments = if USE_CURVES then 6 else 1
	b.Texture = texture
	b.TextureMode = Enum.TextureMode.Stretch
	b.TextureLength = 1
	b.TextureSpeed = 0
	b.LightInfluence = 0
	b.ZOffset = zoff
	if glow then
		b.LightEmission = 1
		b.Brightness = 3
		b.Transparency = NumberSequence.new(0.15)
	else
		b.LightEmission = 0 -- normal blending, so ink stays dark
		b.Brightness = 1
		b.Transparency = NumberSequence.new(0)
	end
	b.Color = ColorSequence.new(Color3.new(1, 1, 1))
	b.Enabled = false
	b.Parent = parent
	return b
end

local PrismSlashBeam = {}

-- A CFrame at `pivot` whose +Z faces the camera, rolled -20 degrees so the slash reads diagonal.
function PrismSlashBeam.FacingCamera(pivot: Vector3, rollDegrees: number?)
	local camPos = workspace.CurrentCamera.CFrame.Position
	return CFrame.lookAt(pivot, pivot + (pivot - camPos)) * CFrame.Angles(0, 0, math.rad(rollDegrees or -20))
end

function PrismSlashBeam.Play(cf: CFrame, opts: { Mirror: boolean?, Scale: number? }?)
	local o = opts or {}
	local mx = if o.Mirror then -1 else 1
	local scale = o.Scale or 1
	-- mirroring the path swaps which side of each beam is "outer", so it toggles the band flip
	local flip = BAND_FLIP ~= (o.Mirror == true)

	local holder = Instance.new("Part")
	holder.Name = "PrismSlashBeam"
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.Transparency = 1
	holder.Size = Vector3.new(0.2, 0.2, 0.2)
	holder.CFrame = cf
	holder.Parent = workspace

	-- build every attachment + beam once; the update only moves them
	local sets = {}
	for _, L in ipairs(LAYERS) do
		local segs = L[13]
		local function chain(texture, glow)
			local atts, beams = {}, {}
			for i = 0, segs do
				local a = Instance.new("Attachment")
				a.Parent = holder
				atts[i] = a
			end
			for i = 0, segs - 1 do
				local b = newBeam(holder, texture, L[14] + (if glow then 0.02 else 0), glow)
				if flip then
					b.Attachment0, b.Attachment1 = atts[i + 1], atts[i]
				else
					b.Attachment0, b.Attachment1 = atts[i], atts[i + 1]
				end
				beams[i] = b
			end
			return { atts = atts, beams = beams }
		end
		table.insert(sets, {
			L = L,
			body = chain(TEX[L[5]], false),
			edge = if HAS_EDGE[L[1]] then chain(TEX.Edge, true) else nil,
		})
	end

	local normal = cf.ZVector
	local function place(chain, L, segs, us, radii, widths)
		local pts = {}
		for i = 0, segs do
			local a = A0 + (A1 - A0) * us[i]
			local v = 1 - widths[i] / (L[3] - L[2]) / 2
			local local_ = Vector3.new(math.cos(a) * radii[i] * mx, math.sin(a) * radii[i], -L[4] * v * v) * scale
			pts[i] = cf:PointToWorldSpace(local_)
		end
		for i = 0, segs do
			local tan = pts[math.min(i + 1, segs)] - pts[math.max(i - 1, 0)]
			if tan.Magnitude < 1e-5 then
				tan = cf.XVector
			end
			tan = tan.Unit * (if flip then -1 else 1)
			chain.atts[i].WorldCFrame = CFrame.fromMatrix(pts[i], tan, normal:Cross(tan))
		end
		for i = 0, segs - 1 do
			local b = chain.beams[i]
			local i0, i1 = i, i + 1
			if flip then
				i0, i1 = i + 1, i
			end
			b.Width0 = widths[i0] * scale
			b.Width1 = widths[i1] * scale
			local k = if USE_CURVES then (pts[i + 1] - pts[i]).Magnitude / 3 else 0
			b.CurveSize0 = k
			b.CurveSize1 = k
			b.Enabled = true
		end
	end

	local t0 = os.clock()
	local conn
	conn = RunService.RenderStepped:Connect(function()
		local f = 1 + (os.clock() - t0) * 30 / SPEED
		if f > END_FRAME then
			conn:Disconnect()
			holder:Destroy()
			return
		end
		for _, s in ipairs(sets) do
			local L = s.L
			local segs = L[13]
			local head, tail = window(L, f)
			if head - tail < 0.002 then
				for i = 0, segs - 1 do
					s.body.beams[i].Enabled = false
					if s.edge then
						s.edge.beams[i].Enabled = false
					end
				end
				continue
			end
			local r0, r1 = L[2], L[3]
			local us, radii, widths, eradii, ewidths = {}, {}, {}, {}, {}
			for i = 0, segs do
				local u = tail + (head - tail) * i / segs
				local band = (r1 - r0) * edgeAt(L, u, head, tail)
				us[i] = u
				widths[i] = band
				radii[i] = r1 - band / 2 -- the strip grows inward from the outer edge
				local c = (nz(u * 10.5, L[10] + 1.7) - 0.5) * 0.3
				local white = math.clamp(0.09 - c, 0, 1) * band
				ewidths[i] = white
				eradii[i] = r1 - white / 2
			end
			place(s.body, L, segs, us, radii, widths)
			if s.edge then
				place(s.edge, L, segs, us, eradii, ewidths)
			end
			-- textures: hard hot/cool seam per segment; the impact frame turns the main crescent's gold to white
			for i = 0, segs - 1 do
				local um = tail + (head - tail) * (i + 0.5) / segs
				local lm = (i + 0.5) / segs
				local tex = L[5]
				if L[6] and lm + (nz(um * 3, L[10]) - 0.5) * 0.25 <= 1 - L[9] then
					tex = L[6]
				end
				if L[1] == "Main" and f >= 6 and f < 7 then
					tex = "Flash"
				end
				local id = TEX[tex]
				local b = s.body.beams[i]
				if b.Texture ~= id then
					b.Texture = id
				end
			end
		end
	end)
	return holder
end

return PrismSlashBeam
