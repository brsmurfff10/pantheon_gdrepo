-- Pantheon Online combat feel (client, cosmetic only; ONLINE.md "Combat feel and telegraphs"). Sits on top of
-- Trials/CombatFeelController (damage numbers, hit-stop, shake, kill bursts) and adds the moments:
--  * Kill cam: when you, your summon or a party member (player attribute PartyId) kills an elite (model attribute
--    Elite) or a boss (Boss / WorldBoss), the camera punches in (a FieldOfView dip that eases back over ~0.35 s),
--    the screen edges darken (gold for elites, violet for bosses) and the corpse holds its pose for a beat
--    (MobBody.Freeze): a brief slow-mo feel without touching game time.
--  * Crit punch: your own critical strikes ("Damage" Crit = true) dip the FieldOfView a touch (a micro zoom-punch).
--  * Multi-kill banner: 3+ of your own mob kills each within CHAIN_WINDOW of the last shows "MULTI-KILL x N"
--    (MASSACRE from MASSACRE_AT), right of centre and pass-through (OnlineUi.PassThrough), re-popping as the chain grows.
-- FieldOfView punches are camera motion: scaled by the "ScreenShake" setting (player attribute; false / 0 = off).
-- The camera punch runs after CameraController (RenderPriority.Camera + 2) and only multiplies the FOV it set.
--
-- Events read: CombatEvent "Death" { Target, Killer }, "Damage" { Target, Source, Crit }.
-- Studio test: the server debug command "Feel" (Services/Online/CombatFeelDebug) sets the player attribute
-- DebugFeel = "<kind>:<count>:<nonce>" (kind: multi, massacre, elite, boss, crit), which plays that moment here.
--
-- API: CombatFeelOnline.Start() (ClientMain), CombatFeelOnline.Play(kind, count?) (the same test moments).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))

local CombatFeelOnline = {}

local player = Players.LocalPlayer

local CHAIN_WINDOW = 1.5 -- s between kills that keep a multi-kill chain going
local CHAIN_MIN = 3 -- kills before the banner shows
local MASSACRE_AT = 6
local BANNER_HOLD = 1.6 -- s the banner stays after the chain's last kill
local KILLCAM = {
	Elite = { Fov = 0.07, Time = 0.32, Freeze = 0.12, Color = Color3.fromRGB(255, 170, 60), Vignette = 0.55 },
	Boss = { Fov = 0.12, Time = 0.5, Freeze = 0.2, Color = Color3.fromRGB(236, 120, 92), Vignette = 0.4 }, -- ember (OnlineUi.Raid)
}
local KILLCAM_RANGE = 120 -- studs: a party mate's kill only plays the kill cam this close to you
local CRIT_PUNCH = { Fov = 0.025, Time = 0.14 } -- subtle (polish step 8; ScreenShake 0 turns it off)
local CRIT_GAP = 0.12 -- s: at most one crit punch this often
local BANNER_GOLD = Color3.fromRGB(255, 214, 90)
local BANNER_RED = Color3.fromRGB(255, 70, 50)

local started = false

-- ------------------------------------------------------------------ helpers

local function shakeScale(): number
	local setting = player:GetAttribute("ScreenShake")
	if setting == false then
		return 0
	end
	return if typeof(setting) == "number" then math.clamp(setting, 0, 1) else 1
end

local function ownerOf(model: Instance?): Player?
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return nil
	end
	local owner = Players:GetPlayerFromCharacter(model)
	if owner then
		return owner
	end
	local summonOwner = model:GetAttribute("SummonOwner")
	if type(summonOwner) == "string" then
		local byName = Players:FindFirstChild(summonOwner)
		if byName and byName:IsA("Player") then
			return byName
		end
		for _, other in Players:GetPlayers() do
			if other.Character and other.Character.Name == summonOwner then
				return other
			end
		end
	end
	return nil
end

local function isMine(model: Instance?): boolean
	return ownerOf(model) == player
end

local function isPartyMate(model: Instance?): boolean
	local owner = ownerOf(model)
	if not owner then
		return false
	end
	if owner == player then
		return true
	end
	local mine = player:GetAttribute("PartyId")
	return mine ~= nil and mine ~= "" and owner:GetAttribute("PartyId") == mine
end

local function isMob(model: Instance): boolean
	return model:GetAttribute("IsMob") == true or model:GetAttribute("TeamId") == "Mobs"
end

local function tierOf(model: Instance): string?
	if model:GetAttribute("Boss") == true or model:GetAttribute("WorldBoss") ~= nil then
		return "Boss"
	end
	local elite = model:GetAttribute("Elite")
	if elite ~= nil and elite ~= false and elite ~= "" then
		return "Elite"
	end
	return nil
end

-- MobBody (Trials) is optional: looked up lazily.
local mobBody: any = nil
local mobBodyLooked = false
local function getMobBody(): any
	if not mobBodyLooked then
		mobBodyLooked = true
		local trials = script.Parent.Parent:FindFirstChild("Trials")
		local module = trials and trials:FindFirstChild("MobBody")
		if module and module:IsA("ModuleScript") then
			local ok, result = pcall(require, module)
			if ok and type(result) == "table" then
				mobBody = result
			end
		end
	end
	return mobBody
end

-- ------------------------------------------------------------------ camera punch

-- One punch at a time: a stronger one replaces a weaker one still running.
local punchAmount = 0
local punchTime = 0
local punchStart = 0
local orthoUnknown = false -- the ProjectionType API is missing: perspective only

local function punch(amount: number, duration: number)
	amount *= shakeScale()
	if amount <= 0 then
		return
	end
	local now = os.clock()
	local remaining = 0
	if punchTime > 0 then
		local u = (now - punchStart) / punchTime
		if u < 1 then
			remaining = punchAmount * (1 - u)
		end
	end
	if amount < remaining then
		return
	end
	punchAmount, punchTime, punchStart = amount, duration, now
end

local function stepPunch()
	if punchTime <= 0 then
		return
	end
	local u = (os.clock() - punchStart) / punchTime
	if u >= 1 then
		punchTime = 0
		return
	end
	-- in fast (first 15%), then ease back out
	local envelope = if u < 0.15 then u / 0.15 else 1 - ((u - 0.15) / 0.85) ^ 2
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local factor = 1 - punchAmount * envelope
	if not orthoUnknown then
		-- the (beta) orthographic world view: CameraController sets OrthographicSize every frame, so scale that
		local ok, ortho = pcall(function()
			local cam = camera :: any
			if cam.ProjectionType == (Enum :: any).ProjectionType.Orthographic then
				cam.OrthographicSize *= factor
				return true
			end
			return false
		end)
		if not ok then
			orthoUnknown = true
		elseif ortho then
			return
		end
	end
	camera.FieldOfView = math.clamp(camera.FieldOfView * factor, 1, 120)
end

-- ------------------------------------------------------------------ overlay (vignette + banner)

local gui: ScreenGui? = nil
local vignette: { Frame } = {}
local vignetteTweens: { Tween } = {}
local banner: Frame? = nil
local bannerLabel: TextLabel? = nil
local bannerSub: TextLabel? = nil
local bannerScale: UIScale? = nil
local bannerStroke: UIStroke? = nil
local bannerToken = 0

local function build()
	local screen = OnlineUi.Gui("CombatFeelOnline", 6)
	gui = screen
	-- four edge strips fading toward the middle
	local sides = {
		{ Size = UDim2.new(1, 0, 0.26, 0), Position = UDim2.fromScale(0, 0), Rotation = 90 },
		{ Size = UDim2.new(1, 0, 0.26, 0), Position = UDim2.fromScale(0, 0.74), Rotation = -90 },
		{ Size = UDim2.new(0.2, 0, 1, 0), Position = UDim2.fromScale(0, 0), Rotation = 0 },
		{ Size = UDim2.new(0.2, 0, 1, 0), Position = UDim2.fromScale(0.8, 0), Rotation = 180 },
	}
	for _, side in sides do
		local frame = Instance.new("Frame")
		frame.BorderSizePixel = 0
		frame.BackgroundColor3 = Color3.new(0, 0, 0)
		frame.BackgroundTransparency = 1
		frame.Size = side.Size
		frame.Position = side.Position
		local gradient = Instance.new("UIGradient")
		gradient.Rotation = side.Rotation
		gradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(1, 1),
		})
		gradient.Parent = frame
		frame.Parent = screen
		table.insert(vignette, frame)
	end

	-- the multi-kill banner: right of centre, above the hero's head line, never over the middle of the screen
	local holder = Instance.new("Frame")
	holder.Name = "MultiKill"
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.76, 0.3)
	holder.Size = UDim2.fromOffset(340, 86)
	holder.BackgroundTransparency = 1
	holder.Visible = false
	holder.Parent = screen
	local scale = Instance.new("UIScale")
	scale.Parent = holder
	local label = Instance.new("TextLabel")
	label.Name = "Title"
	label.BackgroundTransparency = 1
	label.Size = UDim2.new(1, 0, 0.66, 0)
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextColor3 = BANNER_GOLD
	label.Text = ""
	label.Parent = holder
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 3
	stroke.Color = Color3.fromRGB(40, 12, 0)
	stroke.Parent = label
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(255, 190, 150))
	gradient.Parent = label
	local sub = Instance.new("TextLabel")
	sub.Name = "Sub"
	sub.BackgroundTransparency = 1
	sub.Position = UDim2.fromScale(0, 0.66)
	sub.Size = UDim2.new(1, 0, 0.3, 0)
	sub.Font = Enum.Font.GothamBold
	sub.TextScaled = true
	sub.TextColor3 = Color3.fromRGB(255, 240, 220)
	sub.Text = ""
	sub.Parent = holder
	local subStroke = Instance.new("UIStroke")
	subStroke.Thickness = 2
	subStroke.Color = Color3.fromRGB(20, 10, 10)
	subStroke.Parent = sub

	banner, bannerLabel, bannerSub, bannerScale, bannerStroke = holder, label, sub, scale, stroke
	OnlineUi.PassThrough(screen)
end

local function flashVignette(color: Color3, strength: number, duration: number)
	for i, frame in vignette do
		local running = vignetteTweens[i]
		if running then
			running:Cancel()
		end
		frame.BackgroundColor3 = color:Lerp(Color3.new(0, 0, 0), 0.55)
		frame.BackgroundTransparency = math.clamp(1 - strength, 0.2, 0.95)
		local tween = TweenService:Create(frame, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { BackgroundTransparency = 1 })
		vignetteTweens[i] = tween
		tween:Play()
	end
end

local function showBanner(count: number)
	local holder, label, sub, scale, stroke = banner, bannerLabel, bannerSub, bannerScale, bannerStroke
	if not (holder and label and sub and scale and stroke) then
		return
	end
	local massacre = count >= MASSACRE_AT
	label.Text = (if massacre then "MASSACRE" else "MULTI-KILL") .. "  \u{00D7}" .. tostring(count)
	label.TextColor3 = if massacre then BANNER_RED else BANNER_GOLD
	stroke.Color = if massacre then Color3.fromRGB(60, 0, 0) else Color3.fromRGB(40, 12, 0)
	sub.Text = if massacre then "Unstoppable!" elseif count >= 4 then "Keep it going!" else "Nice!"
	label.TextTransparency = 0
	sub.TextTransparency = 0
	stroke.Transparency = 0
	holder.Visible = true
	holder.Rotation = if massacre then -4 else -2
	scale.Scale = 1.6
	TweenService:Create(scale, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = if massacre then 1.15 else 1 }):Play()
	OnlineUi.Sound(if massacre then "boss_slam" else "hit_big")
	bannerToken += 1
	local token = bannerToken
	task.delay(BANNER_HOLD, function()
		if token ~= bannerToken then
			return
		end
		local fade = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		TweenService:Create(label, fade, { TextTransparency = 1 }):Play()
		TweenService:Create(sub, fade, { TextTransparency = 1 }):Play()
		TweenService:Create(stroke, fade, { Transparency = 1 }):Play()
		TweenService:Create(scale, fade, { Scale = 0.85 }):Play()
		task.delay(0.36, function()
			if token == bannerToken then
				holder.Visible = false
			end
		end)
	end)
end

-- ------------------------------------------------------------------ moments

local function killCam(tier: string, target: Instance?)
	local cfg = KILLCAM[tier]
	if not cfg then
		return
	end
	punch(cfg.Fov, cfg.Time)
	flashVignette(cfg.Color, cfg.Vignette * math.max(shakeScale(), 0.5), cfg.Time + 0.25)
	local mb = getMobBody()
	if target and mb and type(mb.Freeze) == "function" then
		pcall(mb.Freeze, target, cfg.Freeze)
	end
	OnlineUi.Sound(if tier == "Boss" then "boss_slam" else "kill")
end

-- Whether a death at `position` (or the target's root) happened within KILLCAM_RANGE of my hero (a party mate's kill
-- across the map is no moment of mine).
local function near(position: any, target: Instance): boolean
	if typeof(position) ~= "Vector3" and target:IsA("Model") then
		local root = target.PrimaryPart or target:FindFirstChild("HumanoidRootPart")
		position = if root and root:IsA("BasePart") then root.Position else nil
	end
	local character = player.Character
	local me = character and (character.PrimaryPart or character:FindFirstChild("HumanoidRootPart"))
	if typeof(position) ~= "Vector3" or not me or not me:IsA("BasePart") then
		return false
	end
	return (me.Position - position).Magnitude <= KILLCAM_RANGE
end

local chainCount = 0
local chainLast = -math.huge

local function onOwnKill()
	local now = os.clock()
	if now - chainLast <= CHAIN_WINDOW then
		chainCount += 1
	else
		chainCount = 1
	end
	chainLast = now
	if chainCount >= CHAIN_MIN then
		showBanner(chainCount)
	end
end

local function onDeath(data)
	local target = data.Target
	if typeof(target) ~= "Instance" or not isMob(target) then
		return
	end
	local killer = data.Killer
	if isMine(killer) then
		onOwnKill()
	end
	local tier = tierOf(target)
	if tier and isPartyMate(killer) and near(data.Position, target) then
		killCam(tier, target)
	end
end

local lastCrit = 0
local function onDamage(data)
	if data.Crit ~= true or not isMine(data.Source) then
		return
	end
	local now = os.clock()
	if now - lastCrit < CRIT_GAP then
		return
	end
	lastCrit = now
	punch(CRIT_PUNCH.Fov, CRIT_PUNCH.Time)
end

-- The Studio test moments (also the DebugFeel attribute).
function CombatFeelOnline.Play(kind: string, count: number?)
	if kind == "multi" then
		showBanner(count or 3)
	elseif kind == "massacre" then
		showBanner(count or MASSACRE_AT)
	elseif kind == "elite" then
		killCam("Elite", nil)
	elseif kind == "boss" then
		killCam("Boss", nil)
	elseif kind == "crit" then
		punch(CRIT_PUNCH.Fov, CRIT_PUNCH.Time)
	end
end

-- ------------------------------------------------------------------ start

local function guard(name: string, fn: (any) -> ())
	return function(data)
		if type(data) ~= "table" then
			return
		end
		local ok, err = pcall(fn, data)
		if not ok then
			warn(`[CombatFeelOnline] {name}: {err}`)
		end
	end
end

function CombatFeelOnline.Start()
	if started then
		return
	end
	started = true
	build()
	RunService:BindToRenderStep("CombatFeelPunch", Enum.RenderPriority.Camera.Value + 2, stepPunch)

	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	local handlers = {
		Death = guard("Death", onDeath),
		Damage = guard("Damage", onDamage),
	}
	task.spawn(function()
		local combatEvent = remotes:WaitForChild("CombatEvent")
		combatEvent.OnClientEvent:Connect(function(kind, data)
			local handler = handlers[kind]
			if handler then
				handler(data)
			end
		end)
	end)

	player:GetAttributeChangedSignal("DebugFeel"):Connect(function()
		local value = player:GetAttribute("DebugFeel")
		if type(value) ~= "string" then
			return
		end
		-- "<kind>:<count or empty>:<nonce>" (the nonce makes a repeat of the same test fire again)
		local kind, count = string.match(value, "^(%a+):(%d*)")
		if kind then
			CombatFeelOnline.Play(kind, tonumber(count))
		end
	end)
end

return CombatFeelOnline
