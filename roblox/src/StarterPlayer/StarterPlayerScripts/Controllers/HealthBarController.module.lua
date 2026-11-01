-- Overhead health/shield bars, active crowd-control labels, and a ground ring under every tagged
-- combatant. Colour encodes relationship to the local player: self, ally, or enemy.
-- Enemies that are Shrouded (inside their team's Nightfall) are shown as dark silhouettes with
-- the bar hidden; their position and ring stay visible.
-- Invisible combatants (Fade) are hidden from enemies entirely: body, bar and ring. Allies and the
-- combatant themselves see a faint body so they know where it is. Phased combatants (smoke form)
-- hide their body from everyone but keep their bar; EffectsController draws the smoke.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local HighlightController = require(script.Parent.HighlightController)

local HealthBarController = {}

local player = Players.LocalPlayer
local playerGui: PlayerGui

local BAR_COLORS = {
	Self = Color3.fromRGB(110, 230, 120),
	Ally = Color3.fromRGB(80, 180, 255),
	Enemy = Color3.fromRGB(255, 85, 85),
}
local SHIELD_COLOR = Color3.fromRGB(225, 235, 255)
-- Highest priority first.
local STATUS_LABELS = { "Petrified", "Gilded", "Stunned", "Silenced", "Rooted", "Countering", "Phased", "Burrowed", "Invulnerable", "Invisible", "Crystallizing", "Burning", "Oiled", "Slowed", "Snared", "Poisoned", "Scorched", "Hasted" }
local INVISIBLE_FRIENDLY_TRANSPARENCY = 0.7

type Bar = {
	Model: Model,
	Billboard: BillboardGui,
	Fill: Frame,
	Shield: Frame,
	Status: TextLabel,
	Ring: BasePart?,
	Shrouded: boolean,
	HideBar: boolean, -- invisible to us: no bar or ring either
	Hidden: number, -- local transparency applied for invisibility: 0 visible, 1 fully hidden
	Connections: { RBXScriptConnection },
}
local bars: { [Model]: Bar } = {}

local function relationColor(model: Model): Color3
	if model == player.Character then
		return BAR_COLORS.Self
	end
	local myTeam = player.Character and player.Character:GetAttribute("TeamId")
	return if myTeam ~= nil and model:GetAttribute("TeamId") == myTeam then BAR_COLORS.Ally else BAR_COLORS.Enemy
end

local function refresh(bar: Bar)
	local model = bar.Model
	local maxHealth = math.max(model:GetAttribute("MaxHealth") or 1, 1)
	local health = math.clamp(model:GetAttribute("Health") or 0, 0, maxHealth)
	local shield = math.max(model:GetAttribute("Shield") or 0, 0)
	local total = math.max(maxHealth, health + shield)

	local color = relationColor(model)
	bar.Fill.Size = UDim2.fromScale(health / total, 1)
	bar.Fill.BackgroundColor3 = color
	if bar.Ring then
		bar.Ring.Color = color
		bar.Ring.Transparency = if health > 0 and not bar.HideBar then 0.35 else 1
	end
	bar.Shield.Position = UDim2.fromScale(health / total, 0)
	bar.Shield.Size = UDim2.fromScale(shield / total, 1)
	bar.Billboard.Enabled = health > 0 and not bar.Shrouded and not bar.HideBar
end

local function isEnemy(model: Model): boolean
	if model == player.Character then
		return false
	end
	local myTeam = player.Character and player.Character:GetAttribute("TeamId")
	return myTeam == nil or model:GetAttribute("TeamId") ~= myTeam
end

local function refreshShroud(bar: Bar, now: number)
	local endsAt = bar.Model:GetAttribute("Status_Shrouded")
	local shrouded = typeof(endsAt) == "number" and endsAt > now and isEnemy(bar.Model)
	if shrouded ~= bar.Shrouded then
		bar.Shrouded = shrouded
		HighlightController.SetShrouded(bar.Model, shrouded)
		refresh(bar)
	end
end

local function setBodyTransparency(model: Model, amount: number)
	for _, descendant in model:GetDescendants() do
		if (descendant:IsA("BasePart") and descendant.Name ~= "CombatantRing") or descendant:IsA("Decal") then
			(descendant :: any).LocalTransparencyModifier = amount
		end
	end
end

local function refreshInvisible(bar: Bar)
	local now = workspace:GetServerTimeNow()
	local function active(status: string): boolean
		local endsAt = bar.Model:GetAttribute("Status_" .. status)
		return typeof(endsAt) == "number" and endsAt > now
	end
	local enemy = isEnemy(bar.Model)
	local invisible = active("Invisible")
	local phased = active("Phased")
	local amount = 0
	if invisible then
		amount = if enemy then 1 else INVISIBLE_FRIENDLY_TRANSPARENCY
	end
	if phased then
		amount = math.max(amount, if bar.Model == player.Character then INVISIBLE_FRIENDLY_TRANSPARENCY else 1)
	end
	local hideBar = invisible and enemy
	if amount ~= bar.Hidden or hideBar ~= bar.HideBar then
		bar.Hidden = amount
		bar.HideBar = hideBar
		setBodyTransparency(bar.Model, amount)
		refresh(bar)
	end
end

local function refreshStatus(bar: Bar, now: number)
	local text = ""
	for _, status in STATUS_LABELS do
		local endsAt = bar.Model:GetAttribute("Status_" .. status)
		if typeof(endsAt) == "number" and endsAt > now then
			local label = if status == "Countering" and bar.Model:GetAttribute("CounterHold") then "SHIELD UP" else string.upper(status)
			text = string.format("%s %.1f", label, endsAt - now)
			break
		end
	end
	bar.Status.Text = text
end

-- Local-only ring welded under the combatant's root at floor level.
local function createRing(model: Model): BasePart?
	local root = model:FindFirstChild("HumanoidRootPart")
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if not root or not root:IsA("BasePart") or not humanoid then
		return nil
	end
	local ring = Instance.new("Part")
	ring.Name = "CombatantRing"
	ring.Shape = Enum.PartType.Cylinder
	ring.Size = Vector3.new(0.06, Config.Combat.HitboxRadius * 2.6, Config.Combat.HitboxRadius * 2.6)
	ring.Material = Enum.Material.Neon
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.CastShadow = false
	ring.Massless = true
	local floorOffset = humanoid.HipHeight + root.Size.Y / 2 - 0.06
	ring.CFrame = CFrame.new(root.Position - Vector3.new(0, floorOffset, 0)) * CFrame.Angles(0, 0, math.rad(90))
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = root
	weld.Part1 = ring
	weld.Parent = ring
	ring.Parent = model
	return ring
end

local function createBar(model: Model)
	if bars[model] or not model:IsA("Model") then
		return
	end
	local adornee = model:WaitForChild("Head", 5) or model:FindFirstChild("HumanoidRootPart")
	if not adornee or not model.Parent then
		return
	end

	local billboard = Instance.new("BillboardGui")
	billboard.Name = "HealthBar"
	billboard.Adornee = adornee :: BasePart
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.Size = UDim2.fromOffset(110, 40)
	billboard.StudsOffset = Vector3.new(0, 2.6, 0)

	local nameLabel = Instance.new("TextLabel")
	nameLabel.BackgroundTransparency = 1
	nameLabel.Size = UDim2.new(1, 0, 0, 14)
	nameLabel.Font = Enum.Font.GothamBold
	nameLabel.TextSize = 12
	nameLabel.TextColor3 = Color3.new(1, 1, 1)
	nameLabel.TextStrokeTransparency = 0.4
	local owner = Players:GetPlayerFromCharacter(model)
	nameLabel.Text = if owner then owner.DisplayName else model.Name
	nameLabel.Parent = billboard

	local back = Instance.new("Frame")
	back.Name = "Back"
	back.Position = UDim2.fromOffset(0, 16)
	back.Size = UDim2.new(1, 0, 0, 9)
	back.BackgroundColor3 = Color3.fromRGB(20, 20, 28)
	back.BorderSizePixel = 0
	back.Parent = billboard
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 3)
	corner.Parent = back
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(0, 0, 0)
	stroke.Thickness = 1
	stroke.Parent = back

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(1, 1)
	fill.Parent = back
	local fillCorner = corner:Clone()
	fillCorner.Parent = fill

	local shield = Instance.new("Frame")
	shield.Name = "Shield"
	shield.BorderSizePixel = 0
	shield.BackgroundColor3 = SHIELD_COLOR
	shield.Size = UDim2.fromScale(0, 1)
	shield.Parent = back

	local status = Instance.new("TextLabel")
	status.BackgroundTransparency = 1
	status.Position = UDim2.fromOffset(0, 27)
	status.Size = UDim2.new(1, 0, 0, 13)
	status.Font = Enum.Font.GothamBlack
	status.TextSize = 12
	status.TextColor3 = Color3.fromRGB(255, 200, 90)
	status.TextStrokeTransparency = 0.3
	status.Text = ""
	status.Parent = billboard

	-- BillboardGuis only render when parented under PlayerGui (not nested in a ScreenGui).
	billboard.ResetOnSpawn = false
	billboard.Parent = playerGui

	local bar: Bar = {
		Model = model,
		Billboard = billboard,
		Fill = fill,
		Shield = shield,
		Status = status,
		Ring = createRing(model),
		Shrouded = false,
		HideBar = false,
		Hidden = 0,
		Connections = {},
	}
	bars[model] = bar
	for _, attribute in { "Health", "MaxHealth", "Shield", "TeamId" } do
		table.insert(bar.Connections, model:GetAttributeChangedSignal(attribute):Connect(function()
			refresh(bar)
		end))
	end
	-- Reacts immediately rather than on the status poll, so vanishing has no visible delay.
	for _, status in { "Status_Invisible", "Status_Phased" } do
		table.insert(bar.Connections, model:GetAttributeChangedSignal(status):Connect(function()
			refreshInvisible(bar)
		end))
	end
	refresh(bar)
	refreshInvisible(bar)
end

local function removeBar(model: Instance)
	local bar = bars[model :: Model]
	if not bar then
		return
	end
	bars[model :: Model] = nil
	for _, connection in bar.Connections do
		connection:Disconnect()
	end
	bar.Billboard:Destroy()
	if bar.Shrouded then
		HighlightController.SetShrouded(bar.Model, false)
	end
	if bar.Hidden ~= 0 then
		setBodyTransparency(bar.Model, 0)
	end
	if bar.Ring then
		bar.Ring:Destroy()
	end
end

function HealthBarController.Start()
	playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

	CollectionService:GetInstanceAddedSignal("Combatant"):Connect(function(model)
		task.spawn(createBar, model)
	end)
	CollectionService:GetInstanceRemovedSignal("Combatant"):Connect(removeBar)
	for _, model in CollectionService:GetTagged("Combatant") do
		task.spawn(createBar, model)
	end

	-- Relationship colours depend on our own team, which changes when we respawn.
	player.CharacterAdded:Connect(function(character)
		if character:GetAttribute("TeamId") == nil then
			character:GetAttributeChangedSignal("TeamId"):Wait()
		end
		for _, bar in bars do
			refresh(bar)
			refreshInvisible(bar)
		end
	end)

	-- Status countdown text is cheap to update a few times a second.
	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulated += dt
		if accumulated < 0.1 then
			return
		end
		accumulated = 0
		local now = workspace:GetServerTimeNow()
		for model, bar in bars do
			if not model.Parent then
				removeBar(model)
			else
				refreshStatus(bar, now)
				refreshShroud(bar, now)
			end
		end
	end)
end

return HealthBarController
