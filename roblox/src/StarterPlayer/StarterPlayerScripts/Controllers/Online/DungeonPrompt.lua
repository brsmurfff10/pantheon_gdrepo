-- Pantheon Online dungeon gates, client (roblox/ONLINE.md "Overhaul: the Godforged", Content: Dungeons; server:
-- Services/Online/DungeonGateService). Started by ClientMain's startOnline("DungeonPrompt").
--  * Gate glow: every dungeon gate doorway in Workspace.World.<Zone>.Markers (parts with the DungeonGate attribute)
--    gets a local-only glowing seal and light that brighten as the hero comes near, and a "[F] Enter <name>" tag within
--    USE_RANGE (tap it on touch screens). F (or the tag) sends OnlineAction OpenGate(gateId).
--  * The prompt: OnlineEvent "DungeonPrompt" { GateId, Name, Realm, RecommendedLevel, Level, PartyMembers } opens a
--    window (realm, recommended / monster level, who comes along) with ENTER (OnlineAction EnterDungeon(gateId)) and
--    CANCEL (or Escape). It closes by itself when the hero walks away or leaves the world.
--  * "DungeonEntering" { Name }: a short "Entering..." card until the run starts.
--  * Spoils: TrialEvent "RunEnd" with Online = true shows a strip under the run's results screen: the items that
--    dropped for this player (Loot[userId]), gold (Gold[userId]) and XP (Xp[userId]); gone on "RunClosed".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)

local DungeonPrompt = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme

local USE_RANGE = 30 -- studs: the F tag and key (the server allows DungeonUseRange 30)
local GLOW_RANGE = 45 -- studs: the seal starts brightening
local CLOSE_RANGE = 60 -- studs: the prompt closes when the hero walks this far off
local SEAL_COLOR = Color3.fromRGB(150, 90, 255)
local DANGER = Color3.fromRGB(255, 110, 90)

type Glow = { Part: BasePart, Seal: BasePart, Light: PointLight, Tag: BillboardGui, Label: TextButton, Level: number }

local glows: { [BasePart]: Glow } = {}
local gui: ScreenGui? = nil
local promptFrame: Frame? = nil
local promptData: any = nil
local enteringCard: Frame? = nil
local spoils: Frame? = nil
local started = false

local function inWorld(): boolean
	return player:GetAttribute("InWorld") == true
end

local function rootPosition(): Vector3?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function screen(): ScreenGui
	if not gui then
		gui = OnlineUi.Gui("DungeonPrompt", 34) -- over the Trials results (32/33), under the game menu (40)
	end
	return gui :: ScreenGui
end

-- The gate's display name: the zone's Gate entry (OnlineEvent "Zone") when it matches, else its realm id.
local function gateName(part: BasePart): string
	local zone = OnlineClient.Get("Zone")
	local gate = type(zone) == "table" and zone.Gate
	if type(gate) == "table" and gate.Id == part:GetAttribute("GateId") and type(gate.Name) == "string" then
		return gate.Name
	end
	return tostring(part:GetAttribute("DungeonGate") or "the dungeon")
end

----------------------------------------------------------------------------------------------------
-- Gate glow
----------------------------------------------------------------------------------------------------

local function openGate(part: BasePart)
	local gateId = part:GetAttribute("GateId")
	if type(gateId) == "string" and inWorld() then
		OnlineClient.Send("OpenGate", gateId)
	end
end

local function addGlow(part: BasePart)
	-- the marker stands in front of the door; the door (and its seal) is toward the marker's +Z
	local seal = Instance.new("Part")
	seal.Name = "DungeonGateGlow"
	seal.Anchored = true
	seal.CanCollide = false
	seal.CanQuery = false
	seal.CanTouch = false
	seal.CastShadow = false
	seal.Material = Enum.Material.Neon
	seal.Color = SEAL_COLOR
	seal.Transparency = 1
	seal.Size = Vector3.new(math.max(part.Size.X - 4, 6), 14, 0.2)
	seal.CFrame = part.CFrame * CFrame.new(0, 7, part.Size.Z / 2 + 1.4)
	local light = Instance.new("PointLight")
	light.Color = SEAL_COLOR
	light.Range = 22
	light.Brightness = 0
	light.Shadows = false
	light.Parent = seal
	seal.Parent = workspace.CurrentCamera or workspace

	local tag = Instance.new("BillboardGui")
	tag.Name = "DungeonGateTag"
	tag.Adornee = seal
	tag.AlwaysOnTop = true
	tag.Size = UDim2.fromOffset(220, 40)
	tag.StudsOffsetWorldSpace = Vector3.new(0, 9, 0)
	tag.Enabled = false
	tag.ResetOnSpawn = false
	local label = UiKit.Create("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.2,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextColor3 = OnlineUi.Gold,
		Text = "",
		Parent = tag,
	}, { UiKit.Corner(8), UiKit.Stroke(SEAL_COLOR, 1.5) })
	label.Activated:Connect(function()
		openGate(part)
	end)
	tag.Parent = player:WaitForChild("PlayerGui")
	glows[part] = { Part = part, Seal = seal, Light = light, Tag = tag, Label = label, Level = 0 }
end

local function removeGlow(part: BasePart)
	local glow = glows[part]
	if glow then
		glows[part] = nil
		glow.Seal:Destroy()
		glow.Tag:Destroy()
	end
end

local function scanGates()
	for part in glows do
		if not part.Parent then
			removeGlow(part)
		end
	end
	local root = workspace:FindFirstChild("World")
	if not root then
		return
	end
	for _, zoneFolder in root:GetChildren() do
		local markers = zoneFolder:FindFirstChild("Markers")
		if markers then
			for _, part in markers:GetChildren() do
				if part:IsA("BasePart") and type(part:GetAttribute("DungeonGate")) == "string" and not glows[part] then
					addGlow(part)
				end
			end
		end
	end
end

-- The nearest gate within `range` of the hero (planar), or nil.
local function nearestGate(range: number): BasePart?
	local position = rootPosition()
	if not position then
		return nil
	end
	local best, bestDistance = nil, range
	for part in glows do
		local distance = flatDistance(part.Position, position)
		if distance <= bestDistance then
			best, bestDistance = part, distance
		end
	end
	return best
end

local pulseClock = 0
local function updateGlows(dt: number)
	pulseClock += dt
	local position = if inWorld() then rootPosition() else nil
	local pulse = 0.5 + 0.5 * math.sin(pulseClock * 2.4)
	for part, glow in glows do
		local distance = if position then flatDistance(part.Position, position) else math.huge
		local want = math.clamp(1 - (distance - 12) / (GLOW_RANGE - 12), 0, 1)
		glow.Level += (want - glow.Level) * math.min(dt * 4, 1)
		local level = glow.Level
		glow.Seal.Transparency = 1 - level * (0.45 + 0.25 * pulse)
		glow.Light.Brightness = level * (1.6 + 0.8 * pulse)
		local near = distance <= USE_RANGE and promptFrame == nil and enteringCard == nil
		glow.Tag.Enabled = near
		if near then
			glow.Label.Text = `[{Keybinds.ActionLabel(player, "Interact")}]  Enter {gateName(part)}`
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Prompt
----------------------------------------------------------------------------------------------------

local function closePrompt()
	if promptFrame then
		promptFrame:Destroy()
		promptFrame = nil
	end
	promptData = nil
end

local function closeEntering()
	if enteringCard then
		enteringCard:Destroy()
		enteringCard = nil
	end
end

local function memberRow(parent: Instance, member: any, order: number, recommended: number)
	local row = UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.1,
		LayoutOrder = order,
		Parent = parent,
	}, { UiKit.Corner(6) })
	local me = tostring(member.UserId) == tostring(player.UserId)
	if me then
		UiKit.Stroke(OnlineUi.GoldDeep, 1).Parent = row
	end
	local champion = ChampionDefinitions[member.ChampionId or ""]
	if champion then
		OnlineUi.Medallion(row, 26, member.ChampionId, { Position = UDim2.fromOffset(4, 4) })
	end
	UiKit.Label({
		Position = UDim2.fromOffset(38, 0),
		Size = UDim2.new(1, -120, 1, 0),
		Text = string.format("%s  <font color=\"%s\">%s</font>", OnlineUi.EscapeRich(tostring(member.Name or "?")),
			OnlineUi.Hex(Theme.Subtext), if champion then string.upper(champion.DisplayName) else ""),
		RichText = true,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = row,
	})
	local level = tonumber(member.Level) or 1
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 0),
		Size = UDim2.fromOffset(70, 34),
		Text = "Lv " .. level,
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = if level < recommended - 2 then DANGER else OnlineUi.Gold,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = row,
	})
end

local function showPrompt(data: any)
	if type(data) ~= "table" or type(data.GateId) ~= "string" then
		return
	end
	closePrompt()
	closeEntering()
	promptData = data
	local members = if type(data.PartyMembers) == "table" then data.PartyMembers else {}
	local recommended = tonumber(data.RecommendedLevel) or 1
	local monsterLevel = tonumber(data.Level) or recommended
	local height = 236 + #members * 40
	local window = OnlineUi.Window({
		Name = "Prompt",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.48),
		Size = UDim2.fromOffset(440, height),
		Parent = screen(),
	})
	UiKit.AutoScale(window, 820)
	promptFrame = window
	UiKit.Label({
		Position = UDim2.fromOffset(0, 16),
		Size = UDim2.new(1, 0, 0, 14),
		Text = "DUNGEON",
		TextSize = 12,
		TextColor3 = SEAL_COLOR,
		Parent = window,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(16, 32),
		Size = UDim2.new(1, -32, 0, 32),
		Text = string.upper(tostring(data.Name or data.Realm or "The Dungeon")),
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		TextColor3 = OnlineUi.Gold,
		TextScaled = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = window,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(16, 66),
		Size = UDim2.new(1, -32, 0, 16),
		Text = tostring(data.Realm or ""),
		TextSize = 14,
		TextColor3 = Theme.Subtext,
		Parent = window,
	})
	local underLeveled = monsterLevel < recommended - 2
	UiKit.Label({
		Position = UDim2.fromOffset(16, 92),
		Size = UDim2.new(1, -32, 0, 18),
		Text = string.format("Recommended level %d  ·  Monsters level %d", recommended, monsterLevel),
		TextSize = 15,
		TextColor3 = if underLeveled then DANGER else Theme.Text,
		Parent = window,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(20, 122),
		Size = UDim2.new(1, -40, 0, 14),
		Text = if #members > 1 then string.format("PARTY  ·  %d", #members) else "PARTY  ·  SOLO",
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	local list = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 142),
		Size = UDim2.new(1, -40, 0, #members * 40),
		BackgroundTransparency = 1,
		Parent = window,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }) })
	for index, member in members do
		if type(member) == "table" then
			memberRow(list, member, index, recommended)
		end
	end
	UiKit.Label({
		Position = UDim2.new(0, 20, 1, -86),
		Size = UDim2.new(1, -40, 0, 16),
		Text = if #members > 1 then "Everyone listed goes in with you. Loot is your own." else "Aspects last for the run. Loot is yours to keep.",
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		Parent = window,
	})
	OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -18),
		Size = UDim2.new(0.5, -26, 0, 46),
		Text = "CANCEL",
	}, false, function()
		closePrompt()
	end).Parent = window
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -18),
		Size = UDim2.new(0.5, -26, 0, 46),
		Text = "ENTER",
		TextSize = 20,
	}, true, function()
		local gateId = promptData and promptData.GateId
		closePrompt()
		if type(gateId) == "string" then
			OnlineClient.Send("EnterDungeon", gateId)
		end
	end).Parent = window
	OnlineUi.Sound("door")
end

local function showEntering(data: any)
	closePrompt()
	closeEntering()
	local card = OnlineUi.Window({
		Name = "Entering",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromOffset(380, 70),
		Parent = screen(),
	})
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = string.format("Entering %s…", tostring(type(data) == "table" and (data.Name or data.Realm) or "the dungeon")),
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		TextColor3 = OnlineUi.Gold,
		Parent = card,
	})
	enteringCard = card
	task.delay(10, function()
		if enteringCard == card then
			closeEntering()
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Spoils (under the Trials results screen of an Online run)
----------------------------------------------------------------------------------------------------

local function closeSpoils()
	if spoils then
		spoils:Destroy()
		spoils = nil
	end
end

local function mine(map: any): any
	if type(map) ~= "table" then
		return nil
	end
	return map[tostring(player.UserId)] or map[player.UserId]
end

local function showSpoils(data: any)
	closeSpoils()
	local items = mine(data.Loot)
	items = if type(items) == "table" then items else {}
	local gold = tonumber(mine(data.Gold)) or 0
	local xp = tonumber(mine(data.Xp)) or 0
	local frame = OnlineUi.Window({
		Name = "Spoils",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.fromOffset(800, 96),
		Parent = screen(),
	})
	UiKit.AutoScale(frame, 820)
	spoils = frame
	UiKit.Label({
		Position = UDim2.fromOffset(16, 8),
		Size = UDim2.fromOffset(300, 16),
		Text = "SPOILS",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = OnlineUi.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = frame,
	})
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 8),
		Size = UDim2.fromOffset(460, 16),
		Text = string.format("+%s gold  ·  +%s XP  ·  unclaimed loot goes to your bag", OnlineUi.Commas(gold), OnlineUi.Commas(xp)),
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = frame,
	})
	local row = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(16, 32),
		Size = UDim2.new(1, -32, 0, 52),
		BackgroundTransparency = 1,
		Parent = frame,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(150, 23),
			CellPadding = UDim2.fromOffset(6, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	if #items == 0 then
		UiKit.Label({
			Text = "No items this time.",
			TextSize = 13,
			TextColor3 = Theme.Subtext,
			Parent = row,
		})
	end
	for index, item in items do
		if index > 10 then
			break
		end
		local color = OnlineUi.RarityColor(type(item) == "table" and item.Rarity)
		UiKit.Create("TextLabel", {
			BackgroundColor3 = OnlineUi.Cell,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = color,
			Text = OnlineUi.ItemName(item),
			TextTruncate = Enum.TextTruncate.AtEnd,
			LayoutOrder = index,
			Parent = row,
		}, { UiKit.Corner(5), UiKit.Stroke(color, 1) })
	end
	frame.Position = UDim2.new(0.5, 0, 1, 120)
	TweenService:Create(frame, OnlineUi.POP, { Position = UDim2.new(0.5, 0, 1, -12) }):Play()
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function DungeonPrompt.Start()
	if started then
		return
	end
	started = true

	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "DungeonPrompt" then
			showPrompt(data)
		elseif kind == "DungeonEntering" then
			showEntering(data)
		elseif kind == "InWorld" then
			if data ~= true then
				closePrompt()
			else
				closeEntering()
				closeSpoils()
			end
		end
	end)

	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes", 60)
		local trialEvent = remotes and (remotes:FindFirstChild("TrialEvent") or remotes:WaitForChild("TrialEvent", 60))
		if trialEvent and trialEvent:IsA("RemoteEvent") then
			trialEvent.OnClientEvent:Connect(function(kind: any, data: any)
				if kind == "RunState" then
					closeEntering()
				elseif kind == "RunEnd" and type(data) == "table" and data.Online == true then
					showSpoils(data)
				elseif kind == "RunClosed" then
					closeSpoils()
				end
			end)
		end
	end)

	local function onKeyBegan(input: any, gameProcessed: boolean)
		if input.KeyCode == Enum.KeyCode.Escape and promptFrame then
			closePrompt()
			return
		end
		if not Keybinds.Pressed("Interact", input.KeyCode) or not inWorld() or promptFrame or not OnlineUi.KeysAllowed(input, gameProcessed) then
			return
		end
		local part = nearestGate(USE_RANGE)
		if part then
			openGate(part)
		end
	end
	UserInputService.InputBegan:Connect(onKeyBegan)
	-- touch buttons (Online/TouchHud) press actions through Keybinds.Press
	Keybinds.VirtualBegan:Connect(function(input)
		onKeyBegan(input, false)
	end)

	local scanClock = math.huge
	RunService.Heartbeat:Connect(function(dt: number)
		scanClock += dt
		if scanClock >= 2 then
			scanClock = 0
			scanGates()
		end
		if next(glows) ~= nil then
			updateGlows(dt)
		end
		-- walked away from an open prompt (or left the world): close it
		if promptFrame and promptData then
			local position = rootPosition()
			local far = true
			if position and inWorld() then
				for part in glows do
					if part:GetAttribute("GateId") == promptData.GateId and flatDistance(part.Position, position) <= CLOSE_RANGE then
						far = false
						break
					end
				end
				if next(glows) == nil then
					far = false -- no gate streamed in: trust the server's range check
				end
			end
			if far then
				closePrompt()
			end
		end
	end)
end

return DungeonPrompt
