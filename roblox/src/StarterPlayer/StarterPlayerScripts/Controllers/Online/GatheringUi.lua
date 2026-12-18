-- Pantheon Online gathering, client (roblox/ONLINE.md "Gathering, fishing, professions"; server:
-- Services/Online/GatheringService). Started by ClientMain's startOnline("GatheringUi").
--  * One F prompt for every profession thing in reach (nearest first): a gathering node (tag "GatherNode": "Gather
--    Desert Sage", or "Requires Herbalism 12" in red), a station (tag "ProfessionStation": opens ProfessionsUi on
--    Alchemy / Cooking) or a fishing spot (tag "FishingSpot": FishingUi.Cast). An NPC in reach (NpcView.Nearest),
--    a world event object's prompt, an open dialog or a fishing session take F first.
--  * Channel bar while gathering ("GatherChannel"), with chips and leaves flying off the node; "GatherCancel" ends it.
--  * "GatherDone": floating "+2 Desert Sage" / rare-find text and XP over the node, sounds.
--  * Nodes are per player: a node you gathered fades out for you until it grows back ("GatherNodes" on join and zone
--    change gives the timers). Available nodes near you twinkle (client particles, only within SPARKLE_RANGE).
-- API: GatheringUi.Start(), GatheringUi.Busy() -> boolean (channelling)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Professions = require(Shared:WaitForChild("Online"):WaitForChild("Professions"))
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local GatheringUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GOLD_DEEP = OnlineUi.GoldDeep
local INK = OnlineUi.Ink
local BAD = Color3.fromRGB(255, 110, 100)

local NODE_TAG = "GatherNode"
local STATION_TAG = "ProfessionStation"
local SPOT_TAG = "FishingSpot"
local NODE_RANGE = 9
local STATION_RANGE = 11
local SPOT_RANGE = 9
local SPARKLE_RANGE = 110
local FADE = TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

type Target = { Kind: string, Part: BasePart }

local depletedUntil: { [string]: number } = {}
local hiddenNodes: { [string]: boolean } = {}
local sparkles: { [BasePart]: ParticleEmitter } = {}
local promptGui: ScreenGui
local promptButton: TextButton
local promptLabel: TextLabel
local target: Target? = nil
local channelFrame: Frame
local channelFill: Frame
local channelLabel: TextLabel
local channel: { NodeId: string, Started: number, Duration: number, Kind: string, Part: BasePart? }? = nil
local started = false

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local siblings: { [string]: any } = {}
local function lazy(name: string): any
	if siblings[name] == nil then
		siblings[name] = sibling(name) or false
	end
	return siblings[name] or nil
end

local function rootPart(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function flat(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

function GatheringUi.Busy(): boolean
	return channel ~= nil
end

local function anchorOf(nodeId: string): BasePart?
	for _, anchor in CollectionService:GetTagged(NODE_TAG) do
		if anchor:GetAttribute("NodeId") == nodeId and anchor:IsA("BasePart") then
			return anchor
		end
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Node visuals (per player)
----------------------------------------------------------------------------------------------------

local function setNodeHidden(anchor: BasePart, hidden: boolean, instant: boolean?)
	local model = anchor.Parent
	if not model then
		return
	end
	local nodeId = anchor:GetAttribute("NodeId")
	if type(nodeId) == "string" then
		hiddenNodes[nodeId] = if hidden then true else nil
	end
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part ~= anchor then
			local base = part:GetAttribute("BaseTransparency")
			if base == nil then
				base = part.Transparency
				part:SetAttribute("BaseTransparency", base)
			end
			local goal = if hidden then 1 else base
			if instant then
				part.Transparency = goal
			else
				TweenService:Create(part, FADE, { Transparency = goal }):Play()
			end
		end
	end
	local emitter = sparkles[anchor]
	if emitter then
		emitter.Enabled = false
	end
end

local function refreshNode(anchor: Instance)
	if not anchor:IsA("BasePart") then
		return
	end
	local nodeId = anchor:GetAttribute("NodeId")
	if type(nodeId) ~= "string" then
		return
	end
	local untilAt = depletedUntil[nodeId]
	setNodeHidden(anchor, untilAt ~= nil and untilAt > os.clock(), true)
end

local function sparkleFor(anchor: BasePart): ParticleEmitter
	local emitter = sparkles[anchor]
	if emitter and emitter.Parent then
		return emitter
	end
	local kind = anchor:GetAttribute("NodeKind")
	local zoneId = anchor:GetAttribute("ZoneId")
	local def = Professions.Nodes[zoneId] and Professions.Nodes[zoneId][kind]
	local color = if def then def.Accent else GOLD
	emitter = Instance.new("ParticleEmitter")
	emitter.Name = "GatherSparkle"
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	emitter.Color = ColorSequence.new(color, Color3.new(1, 1, 1))
	emitter.LightEmission = 1
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.3, 0.45), NumberSequenceKeypoint.new(1, 0) })
	emitter.Transparency = NumberSequence.new(0.1)
	emitter.Lifetime = NumberRange.new(0.8, 1.4)
	emitter.Rate = 2.5
	emitter.Speed = NumberRange.new(0.6, 1.4)
	emitter.SpreadAngle = Vector2.new(40, 40)
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Enabled = false
	emitter.Parent = anchor
	sparkles[anchor] = emitter
	return emitter
end

local function updateSparkles()
	local root = rootPart()
	local now = os.clock()
	for _, anchor in CollectionService:GetTagged(NODE_TAG) do
		if anchor:IsA("BasePart") then
			local nodeId = anchor:GetAttribute("NodeId")
			local gone = type(nodeId) == "string" and depletedUntil[nodeId] ~= nil and depletedUntil[nodeId] > now
			local near = root ~= nil and flat(root.Position, anchor.Position) <= SPARKLE_RANGE
			if near and not gone then
				sparkleFor(anchor).Enabled = true
			elseif sparkles[anchor] then
				sparkles[anchor].Enabled = false
			end
		end
	end
	-- regrowth
	for nodeId, at in depletedUntil do
		if at <= now then
			depletedUntil[nodeId] = nil
			if hiddenNodes[nodeId] then
				local anchor = anchorOf(nodeId)
				if anchor then
					setNodeHidden(anchor, false)
				else
					hiddenNodes[nodeId] = nil
				end
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Floating text and bits
----------------------------------------------------------------------------------------------------

local function floatText(at: Vector3, text: string, color: Color3, delay: number?, big: boolean?)
	task.delay(delay or 0, function()
		local holder = Instance.new("Part")
		holder.Anchored = true
		holder.CanCollide = false
		holder.CanQuery = false
		holder.CanTouch = false
		holder.Transparency = 1
		holder.Size = Vector3.new(0.2, 0.2, 0.2)
		holder.CFrame = CFrame.new(at + Vector3.new(0, 4, 0))
		holder.Parent = workspace.CurrentCamera
		local board = UiKit.Create("BillboardGui", {
			Size = UDim2.fromOffset(260, 40),
			AlwaysOnTop = true,
			LightInfluence = 0,
			Parent = holder,
		})
		local label = UiKit.Label({
			Size = UDim2.fromScale(1, 1),
			Text = text,
			TextColor3 = color,
			Font = Enum.Font.GothamBlack,
			TextSize = if big then 24 else 19,
			TextStrokeTransparency = 0.35,
			Parent = board,
		})
		local scale = UiKit.Create("UIScale", { Scale = 0.4, Parent = label })
		TweenService:Create(scale, OnlineUi.POP, { Scale = 1 }):Play()
		TweenService:Create(holder, TweenInfo.new(1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { CFrame = holder.CFrame + Vector3.new(0, 4, 0) }):Play()
		task.delay(1.1, function()
			TweenService:Create(label, TweenInfo.new(0.5), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end)
		Debris:AddItem(holder, 1.8)
	end)
end

local function chips(at: Vector3, color: Color3, kind: string)
	for _ = 1, 5 do
		local bit = Instance.new("Part")
		bit.Anchored = true
		bit.CanCollide = false
		bit.CanQuery = false
		bit.CanTouch = false
		bit.CastShadow = false
		bit.Material = if kind == "Ore" then Enum.Material.Slate else Enum.Material.SmoothPlastic
		bit.Color = color
		bit.Size = if kind == "Ore" then Vector3.new(0.4, 0.4, 0.4) else Vector3.new(0.5, 0.08, 0.3)
		local start = at + Vector3.new(math.random() - 0.5, 1.2 + math.random(), math.random() - 0.5)
		bit.CFrame = CFrame.new(start) * CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6)
		bit.Parent = workspace.CurrentCamera
		local goal = start + Vector3.new((math.random() - 0.5) * 5, 1.5 + math.random() * 1.5, (math.random() - 0.5) * 5)
		TweenService:Create(bit, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			CFrame = CFrame.new(goal) * CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6),
			Transparency = 1,
		}):Play()
		Debris:AddItem(bit, 0.6)
	end
end

----------------------------------------------------------------------------------------------------
-- Channel bar
----------------------------------------------------------------------------------------------------

local function buildChannel()
	local gui = OnlineUi.Gui("OnlineGatherChannel", 30)
	channelFrame = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -300),
		Size = UDim2.fromOffset(300, 46),
		BackgroundColor3 = Color3.fromRGB(14, 12, 22),
		BackgroundTransparency = 0.15,
		Visible = false,
		Parent = gui,
	}, { UiKit.Corner(10), UiKit.Stroke(GOLD_DEEP, 1.5) })
	UiKit.AutoScale(channelFrame, 900)
	channelLabel = UiKit.Label({ Position = UDim2.fromOffset(12, 4), Size = UDim2.new(1, -24, 0, 18), Text = "", TextSize = 14, Font = Enum.Font.GothamBold, Parent = channelFrame })
	local back = UiKit.Create("Frame", { Position = UDim2.fromOffset(12, 26), Size = UDim2.new(1, -24, 0, 10), BackgroundColor3 = Color3.fromRGB(8, 7, 12), Parent = channelFrame }, { UiKit.Corner(5) })
	channelFill = UiKit.Create("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = GOLD, Parent = back }, { UiKit.Corner(5) })
	OnlineUi.PassThrough(gui)
end

local function stopChannel(text: string?, color: Color3?)
	channel = nil
	if text then
		channelLabel.Text = text
		channelLabel.TextColor3 = color or BAD
		task.delay(0.6, function()
			if not channel then
				channelFrame.Visible = false
			end
		end)
	else
		channelFrame.Visible = false
	end
end

local chipClock = 0
local function stepChannel(dt: number)
	local current = channel
	if not current then
		return
	end
	local t = math.clamp((os.clock() - current.Started) / current.Duration, 0, 1)
	channelFill.Size = UDim2.fromScale(t, 1)
	chipClock += dt
	if chipClock >= 0.45 and current.Part and current.Part.Parent then
		chipClock = 0
		local zoneId = current.Part:GetAttribute("ZoneId")
		local def = Professions.Nodes[zoneId] and Professions.Nodes[zoneId][current.Kind]
		chips(current.Part.Position - Vector3.new(0, 1.5, 0), if def then (if current.Kind == "Ore" then def.Color else def.Color) else GOLD, current.Kind)
		OnlineUi.Sound(if current.Kind == "Ore" then "atk_smash" else "cast_swing", current.Part, { Volume = 0.45 })
	end
end

----------------------------------------------------------------------------------------------------
-- Prompt
----------------------------------------------------------------------------------------------------

local function buildPrompt()
	promptGui = OnlineUi.Gui("OnlineProfPrompt", 31)
	local button = UiKit.Create("TextButton", {
		Name = "Prompt",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -244),
		Size = UDim2.fromOffset(0, 40),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = Color3.fromRGB(14, 12, 22),
		BackgroundTransparency = 0.15,
		AutoButtonColor = false,
		Text = "",
		Visible = false,
		Parent = promptGui,
	}, {
		UiKit.Corner(10),
		UiKit.Stroke(GOLD_DEEP, 1.5),
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 14) }),
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 10),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	UiKit.AutoScale(button, 820)
	local key = UiKit.Create("Frame", { LayoutOrder = 1, Size = UDim2.fromOffset(28, 28), BackgroundColor3 = GOLD, Parent = button }, { UiKit.Corner(6) })
	UiKit.Label({
		Name = "Key",
		Size = UDim2.fromScale(1, 1),
		Text = if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then "›" else Keybinds.ActionLabel(player, "Interact"),
		Font = Enum.Font.GothamBlack,
		TextSize = 17,
		TextColor3 = INK,
		Parent = key,
	})
	promptLabel = UiKit.Label({
		LayoutOrder = 2,
		Size = UDim2.fromOffset(0, 28),
		AutomaticSize = Enum.AutomaticSize.X,
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		TextColor3 = Theme.Text,
		RichText = true,
		Text = "",
		Parent = button,
	})
	promptButton = button
end

-- Whether another system owns F right now.
local function fOwnedElsewhere(): boolean
	local dialog = lazy("DialogUi")
	if dialog and type(dialog.IsOpen) == "function" then
		local ok, open = pcall(dialog.IsOpen)
		if ok and open then
			return true
		end
	end
	local view = lazy("NpcView")
	if view and type(view.Nearest) == "function" then
		local ok, id = pcall(view.Nearest)
		if ok and id then
			return true
		end
	end
	local gui = player:FindFirstChild("PlayerGui")
	local eventGui = gui and gui:FindFirstChild("OnlineEventPrompt")
	local eventPrompt = eventGui and eventGui:FindFirstChild("Prompt")
	if eventPrompt and eventPrompt:IsA("GuiObject") and eventPrompt.Visible then
		return true
	end
	local fishing = lazy("FishingUi")
	if fishing and type(fishing.Busy) == "function" then
		local ok, busy = pcall(fishing.Busy)
		if ok and busy then
			return true
		end
	end
	return false
end

local function nearest(): Target?
	local root = rootPart()
	if not root or not OnlineClient.InWorld() then
		return nil
	end
	local zoneId = player:GetAttribute("OnlineZone")
	local best: Target? = nil
	local bestD = math.huge
	local now = os.clock()
	local function consider(kind: string, part: Instance, range: number)
		if not part:IsA("BasePart") then
			return
		end
		if zoneId and part:GetAttribute("ZoneId") ~= zoneId then
			return
		end
		local d = flat(root.Position, part.Position)
		if d <= range and d < bestD and math.abs(root.Position.Y - part.Position.Y) < 14 then
			best, bestD = { Kind = kind, Part = part }, d
		end
	end
	for _, anchor in CollectionService:GetTagged(NODE_TAG) do
		local nodeId = anchor:GetAttribute("NodeId")
		if not (type(nodeId) == "string" and depletedUntil[nodeId] and depletedUntil[nodeId] > now) then
			consider("Node", anchor, NODE_RANGE)
		end
	end
	for _, anchor in CollectionService:GetTagged(STATION_TAG) do
		consider("Station", anchor, STATION_RANGE)
	end
	for _, anchor in CollectionService:GetTagged(SPOT_TAG) do
		consider("Spot", anchor, SPOT_RANGE)
	end
	return best
end

local function promptText(t: Target): string
	local part = t.Part
	if t.Kind == "Node" then
		local skill = part:GetAttribute("Skill")
		local req = tonumber(part:GetAttribute("Req")) or 1
		local professions = lazy("ProfessionsUi")
		local level = if professions and type(skill) == "string" then professions.SkillLevel(skill) else 1
		if level < req then
			return `<font color="{OnlineUi.Hex(BAD)}">Requires {skill} {req}</font>  <font color="#aaaaaa">({OnlineUi.EscapeRich(tostring(part:GetAttribute("NodeName")))})</font>`
		end
		return `<font color="{OnlineUi.Hex(GOLD)}">{OnlineUi.EscapeRich(tostring(part:GetAttribute("Verb") or "Gather"))}</font>`
	elseif t.Kind == "Station" then
		return `<font color="{OnlineUi.Hex(GOLD)}">{OnlineUi.EscapeRich(tostring(part:GetAttribute("Verb") or "Use"))}</font>  <font color="#aaaaaa">({OnlineUi.EscapeRich(tostring(part:GetAttribute("StationName") or ""))})</font>`
	end
	local professions = lazy("ProfessionsUi")
	local state = professions and professions.State()
	local lures = state and state.Bag and state.Bag.bait_lure or 0
	return `<font color="{OnlineUi.Hex(GOLD)}">Fish</font>{if lures > 0 then `  <font color="#ffe678">(Glimmer Lure x{lures})</font>` else ""}`
end

local function interact()
	local t = target
	if not t or not t.Part.Parent or channel then
		return
	end
	local part = t.Part
	if t.Kind == "Node" then
		local nodeId = part:GetAttribute("NodeId")
		if type(nodeId) == "string" then
			OnlineClient.Send("GatherStart", nodeId)
		end
	elseif t.Kind == "Station" then
		local professions = lazy("ProfessionsUi")
		if professions then
			professions.Toggle(true, part:GetAttribute("Station"))
		end
	elseif t.Kind == "Spot" then
		local fishing = lazy("FishingUi")
		if fishing and type(fishing.Cast) == "function" then
			fishing.Cast(part)
		end
	end
	OnlineUi.Sound("ui_click")
	promptButton.Size = UDim2.fromOffset(0, 44)
	TweenService:Create(promptButton, OnlineUi.FAST, { Size = UDim2.fromOffset(0, 40) }):Play()
end

local promptClock = 0
local function updatePrompt(dt: number)
	promptClock += dt
	if promptClock < 0.1 then
		return
	end
	promptClock = 0
	local t = if channel or fOwnedElsewhere() then nil else nearest()
	target = t
	if t then
		promptLabel.Text = promptText(t)
	end
	promptButton.Visible = t ~= nil
end

----------------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------------

local function onEvent(kind: string, data: any)
	if kind == "GatherNodes" then
		if type(data) ~= "table" or type(data.Depleted) ~= "table" then
			return
		end
		local now = os.clock()
		table.clear(depletedUntil)
		for nodeId, left in data.Depleted do
			if type(nodeId) == "string" and type(left) == "number" then
				depletedUntil[nodeId] = now + left
			end
		end
		for _, anchor in CollectionService:GetTagged(NODE_TAG) do
			refreshNode(anchor)
		end
	elseif kind == "GatherChannel" then
		if type(data) ~= "table" then
			return
		end
		local part = anchorOf(tostring(data.NodeId))
		channel = { NodeId = tostring(data.NodeId), Started = os.clock(), Duration = math.max(tonumber(data.Duration) or 2, 0.2), Kind = tostring(data.Kind or "Herb"), Part = part }
		channelLabel.Text = (if data.Kind == "Ore" then "Mining " else "Gathering ") .. tostring(data.Name or "")
		channelLabel.TextColor3 = Theme.Text
		channelFill.Size = UDim2.fromScale(0, 1)
		channelFrame.Visible = true
	elseif kind == "GatherCancel" then
		if channel then
			stopChannel(if type(data) == "table" and type(data.Reason) == "string" then data.Reason else "Interrupted.")
		end
	elseif kind == "GatherDone" then
		if type(data) ~= "table" then
			return
		end
		local nodeId = tostring(data.NodeId)
		local part = anchorOf(nodeId)
		stopChannel()
		depletedUntil[nodeId] = os.clock() + (tonumber(data.Respawn) or 60)
		local at = if part then part.Position else (rootPart() and (rootPart() :: BasePart).Position or Vector3.zero)
		local delay = 0
		for _, item in data.Items or {} do
			local def = Professions.Material(item.Id)
			if def then
				local rare = def.Kind == "Gem" or def.Kind == "Seed"
				floatText(at, (if rare then "★ " else "+") .. `{item.N} {def.Name}`, if rare then GOLD else def.Color:Lerp(Color3.new(1, 1, 1), 0.35), delay, rare)
				if rare then
					OnlineUi.Sound("reward_spawn")
				end
				delay += 0.25
			end
		end
		local skill = Professions.Skill(data.Skill)
		if skill and type(data.Xp) == "number" then
			floatText(at + Vector3.new(0, -1, 0), `+{data.Xp} {skill.Name} XP`, skill.Color, delay)
		end
		OnlineUi.Sound("obol_pickup", at)
		if part then
			chips(part.Position - Vector3.new(0, 1.5, 0), GOLD, tostring(part:GetAttribute("NodeKind") or "Herb"))
			setNodeHidden(part, true)
		end
	elseif kind == "InWorld" then
		if data ~= true then
			stopChannel()
		else
			OnlineClient.Send("GatherGetState")
		end
	end
end

function GatheringUi.Start()
	if started then
		return
	end
	started = true
	buildPrompt()
	buildChannel()
	OnlineClient.Changed:Connect(onEvent)
	CollectionService:GetInstanceAddedSignal(NODE_TAG):Connect(function(anchor)
		task.defer(refreshNode, anchor) -- streamed in: hide it again if it's still growing back for you
	end)
	CollectionService:GetInstanceRemovedSignal(NODE_TAG):Connect(function(anchor)
		if anchor:IsA("BasePart") then
			sparkles[anchor] = nil
		end
	end)

	local function onKeyBegan(input: any, gameProcessed: boolean)
		if not Keybinds.Pressed("Interact", input.KeyCode) or not OnlineClient.InWorld() then
			return
		end
		if not OnlineUi.KeysAllowed(input, gameProcessed) or not target then
			return
		end
		interact()
	end
	UserInputService.InputBegan:Connect(onKeyBegan)
	-- touch buttons (Online/TouchHud) press actions through Keybinds.Press
	Keybinds.VirtualBegan:Connect(function(input)
		onKeyBegan(input, false)
	end)
	promptButton.Activated:Connect(interact)

	local sparkleClock = 0
	RunService.RenderStepped:Connect(function(dt: number)
		updatePrompt(dt)
		stepChannel(dt)
		sparkleClock += dt
		if sparkleClock >= 0.5 then
			sparkleClock = 0
			local ok, err = pcall(updateSparkles)
			if not ok then
				warn(`[GatheringUi] sparkles: {err}`)
			end
		end
	end)
	if OnlineClient.InWorld() then
		OnlineClient.Send("GatherGetState")
	end
end

return GatheringUi
