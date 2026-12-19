-- Pantheon Online (ONLINE.md "Client"): ground loot, drawn for the local player only (the server sends each player
-- their own drops).
--  * "LootDrop" { Id, Kind = "Item" | "Gold" | "Echo" | "Rune" | "Potion", Item?, Amount?, AbilityId? (Echo), RuneId?,
--    ConsumableId? (Potion: a healing potion, picked up by walking over it), Count? (Rune, Potion), Position }: an item is a small rarity-coloured gem with a
--    light pillar (a Beam, taller for better rarities; Legendary+ also pulses, rings, chimes and pings the screen
--    edge) and a ground label (BillboardGui) with its name; gold is a little coin pile with an amount label.
--  * Labels show for Magic and better; hold LeftAlt to show every label. With the bag open (I), click a label to pick
--    it up (hover shows the item tooltip with the compare column); closed, the labels let clicks through to the world
--    (attacks) and Z picks up the nearest drop in reach. Labels hang on a still anchor above the drop (the gem spins).
--  * "LootGone" { Id }: the drop pops away (picked up, or expired). Everything clears when leaving the world.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local ItemTooltip = require(script.Parent:WaitForChild("ItemTooltip"))

local LootController = {}

local player = Players.LocalPlayer

local PICKUP_RANGE = 13 -- the server allows 14
local LABEL_STACK = 0.95 -- studs between labels of drops lying close together
local PILLAR_HEIGHT = { 4, 8, 12, 24, 24, 30 } -- by rarity rank (Common .. Mythic)
local PILLAR_WIDTH = { 0.5, 0.8, 1, 1.6, 1.6, 1.9 }
local GOLD_COIN = Color3.fromRGB(255, 205, 80)
local GOLD_DARK = Color3.fromRGB(170, 120, 30)

type Drop = {
	Id: any,
	Kind: string,
	Item: any,
	Amount: number?,
	Position: Vector3,
	Rank: number,
	Model: Model,
	Base: BasePart,
	Anchor: BasePart, -- still, invisible: the label's adornee (a label on the spinning gem would orbit with it)
	Beam: Beam?,
	Light: PointLight?,
	Label: BillboardGui,
	Button: TextButton,
	Stack: number,
	Born: number,
	Requested: number?,
}

local drops: { [any]: Drop } = {}
local folder: Folder? = nil
local labelFolder: Folder? = nil
local edgeGui: ScreenGui? = nil
local altHeld = false
local bagOpen = false -- the inventory window is up: labels take clicks (pick up) and hovers
local inventoryUi: any = nil
local function isBagOpen(): boolean
	if inventoryUi == nil then
		local module = script.Parent:FindFirstChild("InventoryUi")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		inventoryUi = if ok and type(result) == "table" then result else false
	end
	return inventoryUi ~= false and type(inventoryUi.IsOpen) == "function" and inventoryUi.IsOpen() == true
end

local function getFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local f = Instance.new("Folder")
	f.Name = "OnlineLoot"
	f.Parent = workspace
	folder = f
	return f
end

local function getLabelFolder(): Folder
	if labelFolder and labelFolder.Parent then
		return labelFolder
	end
	-- BillboardGuis only take clicks from inside PlayerGui (adorned to the parts in the world)
	local f = Instance.new("Folder")
	f.Name = "OnlineLootLabels"
	f.Parent = player:WaitForChild("PlayerGui")
	labelFolder = f
	return f
end

local function part(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		(p :: any)[key] = value
	end
	return p
end

local ECHO_COLOR = Color3.fromRGB(150, 220, 255)
local RUNE_COLOR = Color3.fromRGB(190, 150, 255)
local AbilityDefinitions = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("AbilityDefinitions")) :: any
local Runes: any = nil
local Professions: any = nil
pcall(function()
	Professions = require(game:GetService("ReplicatedStorage").Shared:WaitForChild("Online"):WaitForChild("Professions"))
end)
pcall(function()
	Runes = require(game:GetService("ReplicatedStorage").Shared:WaitForChild("Online"):WaitForChild("Runes"))
end)

local function rootPosition(): Vector3?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function labelVisible(drop: Drop): boolean
	if altHeld then
		return true
	end
	if drop.Kind == "Gold" then
		return false
	end
	return drop.Rank >= 2
end

local function refreshLabel(drop: Drop)
	local shown = labelVisible(drop)
	drop.Label.Enabled = shown
	drop.Label.StudsOffsetWorldSpace = Vector3.new(0, 1.6 + drop.Stack * LABEL_STACK + (if altHeld then 0.4 else 0), 0)
	drop.Label.Active = bagOpen
	if drop.Button then
		drop.Button.Interactable = bagOpen
	end
end

local function refreshAll()
	for _, drop in drops do
		refreshLabel(drop)
	end
end

local function requestPickup(drop: Drop)
	drop.Requested = os.clock()
	OnlineClient.Send("Pickup", drop.Id)
end

-- A brief glow at the screen edge towards a Legendary+ drop (or the bottom edge if it's on screen).
local function edgePing(position: Vector3, color: Color3)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	if not edgeGui then
		edgeGui = OnlineUi.Gui("OnlineLootPing", 8)
	end
	local viewport = camera.ViewportSize
	local screenPoint, onScreen = camera:WorldToViewportPoint(position)
	local direction = Vector2.new(screenPoint.X - viewport.X / 2, screenPoint.Y - viewport.Y / 2)
	if screenPoint.Z < 0 then
		direction = -direction
	end
	if direction.Magnitude < 1 then
		direction = Vector2.new(0, 1)
	end
	local flash = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(420, 420),
		BackgroundColor3 = color,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Parent = edgeGui,
	}, {
		UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		UiKit.Create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.35),
				NumberSequenceKeypoint.new(0.5, 0.8),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	if onScreen and screenPoint.Z > 0 then
		flash.Position = UDim2.fromOffset(screenPoint.X, screenPoint.Y)
		flash.Size = UDim2.fromOffset(60, 60)
		TweenService:Create(flash, TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = UDim2.fromOffset(360, 360),
			BackgroundTransparency = 1,
		}):Play()
	else
		-- clamp onto the screen edge along the direction
		local half = viewport / 2
		local unit = direction.Unit
		local scale = math.min(math.abs(half.X / (unit.X ~= 0 and unit.X or 1e-6)), math.abs(half.Y / (unit.Y ~= 0 and unit.Y or 1e-6)))
		local edge = half + unit * scale
		flash.Position = UDim2.fromOffset(edge.X, edge.Y)
		TweenService:Create(flash, TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1,
			Size = UDim2.fromOffset(560, 560),
		}):Play()
	end
	task.delay(1.2, function()
		flash:Destroy()
	end)
end

local function buildItem(drop: Drop, color: Color3)
	local model = drop.Model
	local rank = drop.Rank
	local floor = drop.Position
	-- the gem: a small tilted neon diamond with a dark core
	local gem = part({
		Name = "Gem",
		Shape = Enum.PartType.Block,
		Size = Vector3.new(0.7, 0.7, 0.7),
		Material = Enum.Material.Neon,
		Color = color,
		CFrame = CFrame.new(floor + Vector3.new(0, 0.7, 0)) * CFrame.Angles(math.rad(45), 0, math.rad(45)),
		Parent = model,
	})
	drop.Base = gem
	-- a ground glow disc
	part({
		Name = "Glow",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.08, 2.4 + rank * 0.35, 2.4 + rank * 0.35),
		Material = Enum.Material.Neon,
		Color = color,
		Transparency = 0.65,
		CFrame = CFrame.new(floor + Vector3.new(0, 0.06, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Parent = model,
	})
	-- the light pillar
	local bottom = Instance.new("Attachment")
	bottom.Name = "PillarBottom"
	bottom.Position = Vector3.new(0, -0.6, 0)
	local top = Instance.new("Attachment")
	top.Name = "PillarTop"
	top.Position = Vector3.new(0, PILLAR_HEIGHT[rank] or 4, 0)
	local anchor = part({
		Name = "PillarAnchor",
		Size = Vector3.new(0.2, 0.2, 0.2),
		Transparency = 1,
		CFrame = CFrame.new(floor + Vector3.new(0, 0.6, 0)),
		Parent = model,
	})
	bottom.Parent = anchor
	top.Parent = anchor
	local width = PILLAR_WIDTH[rank] or 0.5
	local beam = Instance.new("Beam")
	beam.Attachment0 = bottom
	beam.Attachment1 = top
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Segments = 1
	beam.Width0 = width
	beam.Width1 = width * 0.35
	beam.Color = ColorSequence.new(color:Lerp(Color3.new(1, 1, 1), 0.35), color)
	beam.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, if rank >= 4 then 0.05 else 0.3),
		NumberSequenceKeypoint.new(0.6, if rank >= 4 then 0.45 else 0.7),
		NumberSequenceKeypoint.new(1, 1),
	})
	beam.Parent = anchor
	drop.Beam = beam
	if rank >= 3 then
		local light = Instance.new("PointLight")
		light.Color = color
		light.Range = 8 + rank * 2
		light.Brightness = if rank >= 4 then 3 else 1.5
		light.Shadows = false
		light.Parent = gem
		drop.Light = light
	end
	-- drop-in: the gem falls from above and the pillar grows
	gem.CFrame = gem.CFrame + Vector3.new(0, 3, 0)
	TweenService:Create(gem, TweenInfo.new(0.45, Enum.EasingStyle.Bounce, Enum.EasingDirection.Out), {
		CFrame = CFrame.new(floor + Vector3.new(0, 0.7, 0)) * CFrame.Angles(math.rad(45), 0, math.rad(45)),
	}):Play()
	top.Position = Vector3.new(0, 0, 0)
	TweenService:Create(top, TweenInfo.new(0.6, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		Position = Vector3.new(0, PILLAR_HEIGHT[rank] or 4, 0),
	}):Play()
end

local function buildGold(drop: Drop)
	local model = drop.Model
	local floor = drop.Position
	local amount = drop.Amount or 1
	local coins = math.clamp(math.floor(math.log10(math.max(amount, 1)) * 2) + 3, 3, 9)
	local rng = Random.new((tonumber(drop.Id) or #tostring(drop.Id)) + amount)
	local first: BasePart? = nil
	for index = 1, coins do
		local angle = rng:NextNumber(0, math.pi * 2)
		local radius = rng:NextNumber(0, 0.7)
		local coin = part({
			Name = "Coin",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.12, 0.55, 0.55),
			Material = Enum.Material.Metal,
			Color = if index % 3 == 0 then GOLD_DARK else GOLD_COIN,
			Reflectance = 0.25,
			CFrame = CFrame.new(floor + Vector3.new(math.cos(angle) * radius, 0.08 + (index - 1) * 0.06, math.sin(angle) * radius))
				* CFrame.Angles(rng:NextNumber(-0.4, 0.4), rng:NextNumber(0, math.pi), math.rad(90) + rng:NextNumber(-0.3, 0.3)),
			Parent = model,
		})
		-- (polish step 8) the pile pops out of the drop point: each coin hops from the centre to its place
		local rest = coin.CFrame
		coin.CFrame = CFrame.new(floor + Vector3.new(0, 1.2, 0)) * rest.Rotation
		TweenService:Create(coin, TweenInfo.new(0.32 + index * 0.025, Enum.EasingStyle.Bounce, Enum.EasingDirection.Out), { CFrame = rest }):Play()
		first = first or coin
	end
	local sparkle = Instance.new("Sparkles")
	sparkle.SparkleColor = GOLD_COIN
	sparkle.TimeScale = 0.6
	sparkle.Parent = first
	drop.Base = first :: BasePart
end

-- (polish step 8) "+N gold" beside the hero when the magnet lands, one tally for a run of pickups (GOLD_MERGE).
local GOLD_MERGE = 0.9
local tally: { Amount: number, At: number, Label: TextLabel, Gui: BillboardGui, Scale: UIScale }? = nil
local function goldTally(amount: number)
	if amount <= 0 then
		return
	end
	local character = player.Character
	local head = character and (character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart"))
	if not head or not head:IsA("BasePart") then
		return
	end
	local now = os.clock()
	local current = tally
	if current and current.Gui.Parent and now - current.At < GOLD_MERGE then
		current.Amount += amount
		current.At = now
		current.Label.Text = "+" .. OnlineUi.Commas(current.Amount) .. " gold"
		current.Label.TextTransparency = 0
		current.Label.TextStrokeTransparency = 0.25
		current.Scale.Scale = 1.2
		TweenService:Create(current.Scale, TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		return
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "GoldTally"
	gui.Adornee = head
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Size = UDim2.fromOffset(120, 22)
	gui.StudsOffset = Vector3.new(2.4, 1.2, 0) -- beside the head, clear of the damage-taken numbers' lane
	gui.Parent = player:FindFirstChildOfClass("PlayerGui")
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.TextSize = OnlineUi.TextSize.Body
	label.TextColor3 = GOLD_COIN
	label.TextStrokeColor3 = OnlineUi.Ink
	label.TextStrokeTransparency = 0.25
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = "+" .. OnlineUi.Commas(amount) .. " gold"
	label.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Scale = 0.6
	scale.Parent = label
	TweenService:Create(scale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	local entry = { Amount = amount, At = now, Label = label, Gui = gui, Scale = scale }
	tally = entry
	task.spawn(function()
		while tally == entry and os.clock() - entry.At < GOLD_MERGE do
			task.wait(0.1)
		end
		TweenService:Create(gui, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { StudsOffset = gui.StudsOffset + Vector3.new(0, 1.2, 0) }):Play()
		TweenService:Create(label, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		task.wait(0.65)
		if tally == entry then
			tally = nil
		end
		gui:Destroy()
	end)
end

local function removeDrop(id: any, picked: boolean)
	local drop = drops[id]
	if not drop then
		return
	end
	drops[id] = nil
	drop.Label:Destroy()
	if drop.Item and ItemTooltip.IsShowing(drop.Item) then
		ItemTooltip.Hide()
	end
	local model = drop.Model
	if picked then
		OnlineUi.Sound(if drop.Kind == "Gold" then "obol_pickup" elseif drop.Kind == "Potion" then "heal" else "boon_pickup", drop.Position)
		if drop.Kind == "Gold" then
			goldTally(drop.Amount or 0)
		end
	end
	-- pop: everything shrinks and rises away; picked-up gold flies into the hero instead (the gold magnet)
	local magnetTo = if picked and (drop.Kind == "Gold" or drop.Kind == "Potion") then rootPosition() else nil
	for _, child in model:GetDescendants() do
		if child:IsA("BasePart") then
			if magnetTo then
				TweenService:Create(child, TweenInfo.new(0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
					Size = child.Size * 0.3,
					CFrame = CFrame.new(magnetTo + Vector3.new(0, 1, 0)) * child.CFrame.Rotation,
				}):Play()
			else
				TweenService:Create(child, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.In), {
					Size = child.Size * 0.05,
					CFrame = child.CFrame + Vector3.new(0, if picked then 2 else 0, 0),
				}):Play()
			end
		elseif child:IsA("Beam") then
			local width0, width1 = child.Width0, child.Width1
			task.spawn(function()
				for step = 1, 8 do
					child.Width0 = width0 * (1 - step / 8)
					child.Width1 = width1 * (1 - step / 8)
					task.wait(1 / 30)
				end
			end)
		end
	end
	task.delay(0.35, function()
		model:Destroy()
	end)
	-- re-stack the labels around it
	for _, other in drops do
		if other.Stack > 0 and flatDistance(other.Position, drop.Position) < 3 then
			other.Stack = math.max(other.Stack - 1, 0)
			refreshLabel(other)
		end
	end
end

local function addDrop(data: any)
	if type(data) ~= "table" or data.Id == nil or typeof(data.Position) ~= "Vector3" then
		return
	end
	if drops[data.Id] then
		removeDrop(data.Id, false)
	end
	local kind = if data.Kind == "Gold" or data.Kind == "Echo" or data.Kind == "Rune" or data.Kind == "Potion" then data.Kind else "Item"
	local item = if kind == "Item" and type(data.Item) == "table" then data.Item else nil
	if kind == "Item" and not item then
		return
	end
	local rank = if item then OnlineUi.RarityRank(item.Rarity) else 1
	local color = if item then OnlineUi.RarityColor(item.Rarity) else GOLD_COIN
	-- wave 2: Echoes (an ability to learn) and runes drop as glowing gems too, labelled by name
	local specialText: string? = nil
	if kind == "Echo" then
		rank, color = 4, ECHO_COLOR
		local def = typeof(data.AbilityId) == "string" and AbilityDefinitions[data.AbilityId]
		specialText = "Echo · " .. (if def then def.DisplayName else "Unknown Ability")
	elseif kind == "Rune" then
		local rune = Runes and typeof(data.RuneId) == "string" and Runes.Get(data.RuneId)
		rank = if rune and rune.Rarity == "Epic" then 4 elseif rune and rune.Rarity == "Rare" then 3 else 2
		color = (rune and Runes.RarityColors and Runes.RarityColors[rune.Rarity]) or RUNE_COLOR
		local count = tonumber(data.Count) or 1
		specialText = (if rune then rune.Name else "Rune") .. (if count > 1 then (" ×" .. count) else "")
	elseif kind == "Potion" then
		local def = Professions and typeof(data.ConsumableId) == "string" and Professions.Consumable(data.ConsumableId)
		rank, color = 2, (def and def.Color) or Color3.fromRGB(255, 90, 100)
		local count = tonumber(data.Count) or 1
		specialText = "✚ " .. (if def then def.Name else "Healing Potion") .. (if count > 1 then (" ×" .. count) else "")
	end
	-- snap to the floor under the drop (the server may send a mob's centre)
	local position = data.Position
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { getFolder(), player.Character :: any }
	local hit = workspace:Raycast(position + Vector3.new(0, 3, 0), Vector3.new(0, -12, 0), params)
	if hit then
		position = Vector3.new(position.X, hit.Position.Y, position.Z)
	end

	local model = Instance.new("Model")
	model.Name = "Loot_" .. tostring(data.Id)
	local stack = 0
	for _, other in drops do
		if flatDistance(other.Position, position) < 3 then
			stack = math.max(stack, other.Stack + 1)
		end
	end
	local drop: Drop = {
		Id = data.Id,
		Kind = kind,
		Item = item,
		Amount = tonumber(data.Amount),
		Position = position,
		Rank = rank,
		Model = model,
		Base = nil :: any,
		Anchor = nil :: any,
		Beam = nil,
		Light = nil,
		Label = nil :: any,
		Button = nil :: any,
		Stack = stack,
		Born = os.clock(),
		Requested = nil,
	}
	if kind == "Gold" then
		buildGold(drop)
	else
		buildItem(drop, color)
	end
	local anchor = Instance.new("Part")
	anchor.Name = "LabelAnchor"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.CFrame = CFrame.new(position + Vector3.new(0, 0.7, 0))
	anchor.Parent = model
	drop.Anchor = anchor
	model.Parent = getFolder()

	-- the ground label
	local text = if specialText then specialText
		elseif kind == "Gold" then string.format("%s Gold", OnlineUi.Commas(drop.Amount or 0))
		else OnlineUi.ItemName(item)
	local width = math.clamp(#text * 8 + 28, 80, 260)
	local label = UiKit.Create("BillboardGui", {
		Name = "LootLabel_" .. tostring(data.Id),
		Adornee = drop.Anchor,
		Size = UDim2.fromOffset(width, 24),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 140,
		Active = true,
		ResetOnSpawn = false,
		Parent = getLabelFolder(),
	})
	local button: TextButton = UiKit.Create("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(10, 8, 6),
		BackgroundTransparency = 0.2,
		AutoButtonColor = false,
		Text = text,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = color,
		TextStrokeTransparency = 0.5,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = label,
	}, { UiKit.Corner(5) })
	local stroke = UiKit.Stroke(color, if rank >= 4 then 1.5 else 1)
	stroke.Transparency = if rank >= 3 then 0 else 0.5
	stroke.Parent = button
	button:SetAttribute("NoUiSound", true)
	button.MouseEnter:Connect(function()
		button.BackgroundTransparency = 0
		stroke.Thickness = 2
		if item then
			local inventory = OnlineClient.Get("Inventory")
			local equipment = type(inventory) == "table" and inventory.Equipment
			local compare = nil
			if type(equipment) == "table" then
				local slots = OnlineUi.SlotsFor(item.Slot)
				compare = slots[1] and equipment[slots[1]]
				for _, slot in slots do
					if equipment[slot] == nil then
						compare = nil
					end
				end
			end
			ItemTooltip.Show(item, UserInputService:GetMouseLocation(), compare, "Click to pick up  ·  Z picks up the nearest")
		end
	end)
	button.MouseLeave:Connect(function()
		button.BackgroundTransparency = 0.2
		stroke.Thickness = if rank >= 4 then 1.5 else 1
		if item and ItemTooltip.IsShowing(item) then
			ItemTooltip.Hide()
		end
	end)
	button.Activated:Connect(function()
		if bagOpen then
			requestPickup(drop)
		end
	end)
	drop.Label = label
	drop.Button = button
	drops[data.Id] = drop
	refreshLabel(drop)

	-- arrival
	if rank >= 4 then
		OnlineUi.Sound("reward_spawn", position)
		edgePing(position, color)
		pcall(function()
			local ToonFx = require(script.Parent.Parent:WaitForChild("ToonFx"))
			ToonFx.Shockwave(position + Vector3.new(0, 0.2, 0), color, 9, 0.6)
			ToonFx.Starburst(position + Vector3.new(0, 1, 0), color, 3.5, 0.5, 10)
		end)
	elseif rank >= 3 then
		OnlineUi.Sound("obol_pickup", position, { Speed = 0.8 })
	end
end

local function clearAll()
	for id in drops do
		removeDrop(id, false)
	end
end

local function pickupNearest(itemsOnly: boolean?)
	local root = rootPosition()
	if not root then
		return
	end
	local best: Drop? = nil
	local bestDistance = PICKUP_RANGE
	for _, drop in drops do
		if itemsOnly and drop.Kind == "Gold" then
			continue
		end
		local distance = flatDistance(drop.Position, root)
		-- items before gold (gold is picked up by walking over it anyway); then the closest
		if distance <= PICKUP_RANGE and (not best or (drop.Kind ~= "Gold" and best.Kind == "Gold") or (drop.Kind == best.Kind and distance < bestDistance)) then
			best, bestDistance = drop, distance
		end
	end
	if best then
		requestPickup(best)
	end
end

-- Picks up the nearest drop in reach (Z; WorldHud's touch LOOT button).
function LootController.PickupNearest()
	if OnlineUi.InWorld() then
		pickupNearest()
	end
end

-- Studio preview: LootController.DebugDrop("Legendary") drops a fake item at your feet (client-only).
function LootController.DebugDrop(rarity: string?, gold: number?)
	local root = rootPosition() or Vector3.zero
	local id = "debug_" .. tostring(os.clock())
	addDrop({
		Id = id,
		Kind = if gold then "Gold" else "Item",
		Amount = gold,
		Item = if gold then nil else { Guid = id, Base = "bronze_helm", Slot = "Helm", Rarity = rarity or "Rare", ItemLevel = 5, Affixes = {} },
		Position = root + Vector3.new(math.random(-6, 6), -2.5, math.random(-6, 6)),
	})
end

function LootController.Start()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "LootDrop" then
			if OnlineUi.InWorld() or RunService:IsStudio() then
				addDrop(data)
			end
		elseif kind == "LootGone" then
			local id = type(data) == "table" and data.Id
			local drop = id ~= nil and drops[id]
			if drop then
				local root = rootPosition()
				-- picked up (by request, or gold walked over) rather than expired
				local picked = (drop.Requested ~= nil and os.clock() - drop.Requested < 3) or (root ~= nil and flatDistance(root, drop.Position) < 8)
				removeDrop(id, picked)
			end
		elseif kind == "InWorld" and data ~= true then
			clearAll()
		end
	end)

	local function onKeyBegan(input: any, gameProcessed: boolean)
		if Keybinds.Pressed("LootLabels", input.KeyCode) then
			altHeld = true
			refreshAll()
			return
		end
		if Keybinds.Pressed("PickUp", input.KeyCode) and OnlineUi.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			pickupNearest()
		elseif Keybinds.Pressed("Interact", input.KeyCode) and OnlineUi.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			pickupNearest(true) -- F (Interact) also picks up the nearest item in reach (not gold: that's walked over)
		end
	end
	UserInputService.InputBegan:Connect(onKeyBegan)
	-- touch buttons (Online/TouchHud) press actions through Keybinds.Press
	Keybinds.VirtualBegan:Connect(function(input)
		onKeyBegan(input, false)
	end)
	UserInputService.InputEnded:Connect(function(input)
		if Keybinds.Pressed("LootLabels", input.KeyCode) then
			altHeld = false
			refreshAll()
		end
	end)
	UserInputService.WindowFocusReleased:Connect(function()
		if altHeld then
			altHeld = false
			refreshAll()
		end
	end)

	-- idle motion: gems spin and bob, Legendary+ pillars breathe
	RunService.RenderStepped:Connect(function()
		if not next(drops) then
			return
		end
		local open = isBagOpen()
		if open ~= bagOpen then
			bagOpen = open
			if not open then
				ItemTooltip.Hide()
			end
			refreshAll()
		end
		local now = os.clock()
		for _, drop in drops do
			if drop.Kind ~= "Gold" and drop.Base and now - drop.Born > 0.5 then
				local phase = now * 1.6 + drop.Stack
				drop.Base.CFrame = CFrame.new(drop.Position + Vector3.new(0, 0.75 + math.sin(phase) * 0.12, 0))
					* CFrame.Angles(0, now * 1.4, 0)
					* CFrame.Angles(math.rad(45), 0, math.rad(45))
			end
			if drop.Rank >= 4 and drop.Beam then
				local width = PILLAR_WIDTH[drop.Rank] or 1.6
				local pulse = 1 + math.sin(now * 4) * 0.18
				drop.Beam.Width0 = width * pulse
				drop.Beam.Width1 = width * 0.35 * pulse
				if drop.Light then
					drop.Light.Brightness = 2.5 + math.sin(now * 4) * 0.8
				end
			end
		end
	end)
end

return LootController
