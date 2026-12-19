-- Pantheon Online (ONLINE.md "Wave 4", stream C): MMO nameplates over world mobs.
--  * "Lv 5  Anubite" over every world mob (attribute World; not bosses: the boss bar draws those), the level coloured by
--    con against your level (Shared/Online/Leveling.Con: grey / green / yellow / orange / red; "Lv ??" in dark red for
--    Skull, 10+ levels above you), and a health bar with its shield.
--  * Elites: gold name, a gold-edged bar and their affix under it. Named world-event foes (attribute EventNamed) keep
--    WorldEventUi's golden name plate above; this plate then shows only the level and the gold-edged bar under it.
--  * Replaces HealthBarController's overhead bar for these mobs (HealthBarController.Suppressors; the ground ring
--    stays). Mobs in dungeon runs, Trials and the arena keep HealthBarController's bars.
--  * Declutter: a plate shows within NEAR studs of you, while the mob is in combat (hurt or chasing) within COMBAT
--    studs, elites / named within ELITE studs, and for the mob under the mouse at any distance; it fades in and out.
-- Cheap: plates are built lazily the first time they show; one 10 Hz pass decides visibility.
-- API: MobPlates.Start()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local Leveling = require(Shared:WaitForChild("Online"):WaitForChild("Leveling"))
local EliteAffixes = require(Shared:WaitForChild("Online"):WaitForChild("EliteAffixes")) -- elite affix prefix / icons

local MobPlates = {}

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold
local BAR_RED = Color3.fromRGB(214, 58, 48)
local BAR_ELITE = Color3.fromRGB(232, 120, 40)
local SHIELD = Color3.fromRGB(225, 235, 255)
local AFFIX = Color3.fromRGB(255, 160, 70)

local WIDTH, HEIGHT = 170, 40
local NEAR = 55 -- studs: always shown this close
local COMBAT = 140 -- in combat: shown this far
local ELITE = 110 -- elites and named foes
local HOVER_PX = 46 -- screen pixels from the mob's body to count as under the mouse
local UPDATE = 0.1
local FADE_SPEED = 6 -- alpha per second
local STATUSES = { "Petrified", "Frozen", "Stunned", "Charmed", "Rooted", "Slowed", "Burning", "Poisoned", "Chilled" }

type Plate = {
	Model: Model,
	Root: BasePart,
	Billboard: BillboardGui?,
	Group: CanvasGroup?,
	Name: TextLabel?,
	Fill: Frame?,
	Shield: Frame?,
	Back: Frame?,
	Affix: TextLabel?,
	Alpha: number, -- 0 hidden .. 1 shown
	Target: number,
	Key: string?, -- last rendered name text inputs
	Connections: { RBXScriptConnection },
}

local plates: { [Model]: Plate } = {}
local started = false
local mobsModule: any = nil

local function mobDefs(): any
	if mobsModule == nil then
		local ok, result = pcall(function()
			return require(Shared:WaitForChild("Trials"):WaitForChild("Mobs"))
		end)
		mobsModule = if ok then result else false
	end
	return mobsModule or nil
end

local function heroLevel(): number
	local level = tonumber(player:GetAttribute("OnlineLevel"))
	if level then
		return level
	end
	local character = OnlineClient.Get("Character")
	return type(character) == "table" and tonumber(character.Level) or 1
end

local function isWorldMob(model: Instance): boolean
	-- a personal story boss (the Unlit Colossus...) has no boss bar of its own: it keeps a plate (HealthBarController's
	-- bars stop at 250 studs, under the isometric camera)
	return model:IsA("Model") and model:GetAttribute("IsMob") == true and model:GetAttribute("World") == true
		and (model:GetAttribute("Boss") ~= true or model:GetAttribute("StoryBoss") ~= nil)
end

local function inWorld(): boolean
	-- Settings > Graphics > Mob nameplates (GraphicsSettings mirrors it to Gfx_MobNameplates)
	return player:GetAttribute("InWorld") == true and player:GetAttribute("Gfx_MobNameplates") ~= false
end

local function eliteAffix(model: Model): string?
	local online = model:GetAttribute("EliteAffixes") -- EliteService: "Vampiric,Frozen" (wins over the Trials base)
	if type(online) == "string" and online ~= "" then
		return online
	end
	local affix = model:GetAttribute("Elite")
	return if affix ~= nil and affix ~= false and affix ~= "" then tostring(affix) else nil
end

local function displayName(model: Model): string
	local mobs = mobDefs()
	local id = model:GetAttribute("MobId")
	local def = mobs and type(mobs.Get) == "function" and mobs.Get(id)
	if def and typeof(def.Name) == "string" then
		return def.Name
	end
	return OnlineUi.Prettify(id or model.Name)
end

----------------------------------------------------------------------------------------------------
-- Building and refreshing a plate
----------------------------------------------------------------------------------------------------

local function refreshHealth(plate: Plate)
	if not plate.Fill then
		return
	end
	local model = plate.Model
	local maxHealth = math.max(tonumber(model:GetAttribute("MaxHealth")) or 1, 1)
	local health = math.clamp(tonumber(model:GetAttribute("Health")) or 0, 0, maxHealth)
	local shield = math.max(tonumber(model:GetAttribute("Shield")) or 0, 0)
	local total = math.max(maxHealth, health + shield)
	plate.Fill.Size = UDim2.fromScale(health / total, 1)
	local shieldFrame = plate.Shield :: Frame
	shieldFrame.Position = UDim2.fromScale(health / total, 0)
	shieldFrame.Size = UDim2.fromScale(shield / total, 1)
end

-- The name line (level by con, name, elite gold) and the elite styling; cheap to call: skips when nothing changed.
local function refreshName(plate: Plate)
	local label = plate.Name
	if not label then
		return
	end
	local model = plate.Model
	local mobLevel = tonumber(model:GetAttribute("MobLevel")) or heroLevel()
	local level = heroLevel()
	local affix = eliteAffix(model)
	local named = model:GetAttribute("EventNamed")
	local key = `{mobLevel}|{level}|{affix or ""}|{tostring(named)}`
	if key == plate.Key then
		return
	end
	plate.Key = key
	local con = Leveling.Con(mobLevel, level)
	local levelText = if con == "Skull" then "Lv ??" else `Lv {math.floor(mobLevel)}`
	local levelHex = Leveling.ConColor(con):ToHex()
	local special = affix ~= nil or (named ~= nil and named ~= false)
	if named ~= nil and named ~= false then
		-- WorldEventUi draws the golden name above: only the level here
		label.Text = `<font color="#{levelHex}">{levelText}</font>`
	else
		local nameHex = if affix then GOLD:ToHex() else "F2EEE6"
		local prefix = if affix then EliteAffixes.Prefix(EliteAffixes.Parse(affix)) else ""
		local shown = if prefix ~= "" then `{prefix} {displayName(model)}` else displayName(model)
		label.Text = `<font color="#{levelHex}">{levelText}</font>  <font color="#{nameHex}">{OnlineUi.EscapeRich(shown)}</font>`
	end
	local affixLabel = plate.Affix :: TextLabel
	local affixList = if affix then EliteAffixes.Parse(affix) else {}
	affixLabel.RichText = #affixList > 0
	affixLabel.Text = if #affixList > 0 then EliteAffixes.RichLine(affixList) elseif affix then string.upper(affix) else ""
	affixLabel.Visible = affix ~= nil
	local back = plate.Back :: Frame
	local stroke = back:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = if special then GOLD else Color3.new(0, 0, 0)
		stroke.Thickness = if special then 1.5 else 1
	end
	;(plate.Fill :: Frame).BackgroundColor3 = if special then BAR_ELITE else BAR_RED
end

local function refreshStatus(plate: Plate)
	local affixLabel = plate.Affix
	if not affixLabel or eliteAffix(plate.Model) then
		return
	end
	local now = workspace:GetServerTimeNow()
	local text = ""
	for _, status in STATUSES do
		local endsAt = plate.Model:GetAttribute("Status_" .. status)
		if typeof(endsAt) == "number" and endsAt > now then
			text = string.upper(status)
			break
		end
	end
	affixLabel.Text = text
	affixLabel.Visible = text ~= ""
end

local function build(plate: Plate)
	local model, root = plate.Model, plate.Root
	local ok, extents = pcall(function()
		return model:GetExtentsSize()
	end)
	local height = if ok then extents.Y else root.Size.Y * 2
	local billboard = UiKit.Create("BillboardGui", {
		Name = "MobPlate",
		Adornee = root,
		AlwaysOnTop = true,
		LightInfluence = 0,
		ResetOnSpawn = false,
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		StudsOffset = Vector3.new(0, height / 2 + 1.6, 0),
		MaxDistance = 400,
		Enabled = false,
		Parent = player:WaitForChild("PlayerGui"),
	})
	local group = UiKit.Create("CanvasGroup", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		GroupTransparency = 1,
		Parent = billboard,
	})
	local name = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 16),
		Text = "",
		RichText = true,
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeColor3 = Color3.new(0, 0, 0),
		TextStrokeTransparency = 0.25,
		Parent = group,
	})
	local back = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 19),
		Size = UDim2.fromOffset(96, 7),
		BackgroundColor3 = Color3.fromRGB(20, 18, 26),
		BorderSizePixel = 0,
		Parent = group,
	}, { UiKit.Corner(3), UiKit.Stroke(Color3.new(0, 0, 0), 1) })
	local fill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = BAR_RED,
		BorderSizePixel = 0,
		Parent = back,
	}, { UiKit.Corner(3) })
	UiKit.Create("UIGradient", {
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(190, 190, 190)),
		Rotation = 90,
		Parent = fill,
	})
	local shield = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = SHIELD,
		BorderSizePixel = 0,
		Parent = back,
	})
	local affix = UiKit.Label({
		Position = UDim2.fromOffset(0, 27),
		Size = UDim2.new(1, 0, 0, 12),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 10,
		TextColor3 = AFFIX,
		TextStrokeColor3 = Color3.new(0, 0, 0),
		TextStrokeTransparency = 0.3,
		Visible = false,
		Parent = group,
	})
	plate.Billboard = billboard
	plate.Group = group
	plate.Name = name
	plate.Back = back
	plate.Fill = fill
	plate.Shield = shield
	plate.Affix = affix
	for _, attribute in { "Health", "MaxHealth", "Shield" } do
		table.insert(plate.Connections, model:GetAttributeChangedSignal(attribute):Connect(function()
			refreshHealth(plate)
		end))
	end
	for _, attribute in { "Elite", "EliteAffixes", "MobLevel", "EventNamed" } do
		table.insert(plate.Connections, model:GetAttributeChangedSignal(attribute):Connect(function()
			refreshName(plate)
		end))
	end
	refreshName(plate)
	refreshHealth(plate)
end

local function removePlate(model: Instance)
	local plate = plates[model :: Model]
	if not plate then
		return
	end
	plates[model :: Model] = nil
	for _, connection in plate.Connections do
		connection:Disconnect()
	end
	if plate.Billboard then
		plate.Billboard:Destroy()
	end
end

local function track(model: Instance)
	if plates[model :: Model] or not model:IsA("Model") then
		return
	end
	-- World / Boss may be set a moment after the Combatant tag: wait a little for the body
	local root = model:WaitForChild("HumanoidRootPart", 5)
	if not root or not root:IsA("BasePart") or not model.Parent or plates[model] or not isWorldMob(model) then
		return
	end
	plates[model] = {
		Model = model,
		Root = root,
		Alpha = 0,
		Target = 0,
		Connections = {},
	}
	local ok, hb = pcall(function()
		return require(script.Parent.Parent:WaitForChild("HealthBarController"))
	end)
	if ok and type(hb) == "table" and type(hb.Refresh) == "function" then
		pcall(hb.Refresh, model)
	end
end

----------------------------------------------------------------------------------------------------
-- Visibility
----------------------------------------------------------------------------------------------------

local function inCombat(model: Model): boolean
	local maxHealth = tonumber(model:GetAttribute("MaxHealth")) or 0
	local health = tonumber(model:GetAttribute("Health")) or maxHealth
	if health < maxHealth - 0.5 then
		return true
	end
	local state = model:GetAttribute("MobState")
	return state ~= nil and state ~= "Idle" and state ~= "Spawn" and state ~= "Death" and state ~= "Move"
end

-- The world mob nearest the mouse on screen (within HOVER_PX of its body's projected centre).
local function hovered(): Model?
	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end
	local mouse = UserInputService:GetMouseLocation()
	local best, bestDistance = nil, HOVER_PX
	for model, plate in plates do
		local point, onScreen = camera:WorldToViewportPoint(plate.Root.Position)
		if onScreen then
			local d = (Vector2.new(point.X, point.Y) - mouse).Magnitude
			if d < bestDistance then
				best, bestDistance = model, d
			end
		end
	end
	return best
end

local function update()
	local character = player.Character
	local me = character and character:FindFirstChild("HumanoidRootPart")
	local active = inWorld() and me ~= nil and me:IsA("BasePart")
	local hover = if active then hovered() else nil
	for model, plate in plates do
		if not model.Parent then
			removePlate(model)
			continue
		end
		local show = false
		if active then
			local health = tonumber(model:GetAttribute("Health")) or 1
			if health > 0 then
				local distance = (plate.Root.Position - (me :: BasePart).Position).Magnitude
				local special = eliteAffix(model) ~= nil or model:GetAttribute("EventNamed") ~= nil
				show = model == hover
					or distance <= NEAR
					or (special and distance <= ELITE)
					or (distance <= COMBAT and inCombat(model))
			end
		end
		plate.Target = if show then 1 else 0
		if show and not plate.Billboard then
			build(plate)
		end
		if plate.Billboard and plate.Alpha > 0 then
			refreshName(plate) -- picks up your level changing
			refreshStatus(plate)
		end
	end
end

local function step(dt: number)
	for _, plate in plates do
		if plate.Alpha ~= plate.Target and plate.Billboard then
			if plate.Target > plate.Alpha then
				plate.Alpha = math.min(plate.Alpha + dt * FADE_SPEED, plate.Target)
			else
				plate.Alpha = math.max(plate.Alpha - dt * FADE_SPEED, plate.Target)
			end
			;(plate.Group :: CanvasGroup).GroupTransparency = 1 - plate.Alpha
			;(plate.Billboard :: BillboardGui).Enabled = plate.Alpha > 0
			if plate.Alpha > 0 then
				refreshName(plate)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function MobPlates.Start()
	if started then
		return
	end
	started = true

	-- HealthBarController keeps the ground ring; its overhead bar steps aside for these mobs
	local ok, hb = pcall(function()
		return require(script.Parent.Parent:WaitForChild("HealthBarController"))
	end)
	if ok and type(hb) == "table" and type(hb.Suppressors) == "table" then
		table.insert(hb.Suppressors, function(model: Model): boolean
			return isWorldMob(model)
		end)
		if type(hb.Refresh) == "function" then
			pcall(hb.Refresh)
		end
	end

	CollectionService:GetInstanceAddedSignal("Combatant"):Connect(function(model)
		task.spawn(track, model)
	end)
	CollectionService:GetInstanceRemovedSignal("Combatant"):Connect(removePlate)
	for _, model in CollectionService:GetTagged("Combatant") do
		task.spawn(track, model)
	end

	local accumulated = UPDATE
	RunService.RenderStepped:Connect(function(dt)
		step(dt)
		accumulated += dt
		if accumulated >= UPDATE then
			accumulated = 0
			update()
		end
	end)
end

return MobPlates
