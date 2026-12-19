-- Pantheon Online secrets, rare foes and the night, client (roblox/ONLINE.md "A living, interactive world").
-- Servers: Services/Online/SecretsService, RareSpawnService, InteractablesService; data: Shared/Online/Secrets.
-- Started by ClientMain's startOnline("SecretsUi").
--  * Found state: the claimables of secrets this hero has found (WorldEventObject parts with SecretClaim) are made
--    unusable locally (their wisps and lights go out); lore tablets stay readable ("Read again").
--  * Notices (right side, never in the middle and never eating clicks: OnlineUi.PassThrough): "secret found" cards,
--    "A rare foe stirs nearby", "The spectral hour begins".
--  * Lore reader: OnlineEvent "SecretLore" { Id } opens the page; the Journal's LORE tab (JournalUi calls
--    SecretsUi.BuildLore(content)) lists every page, found ones readable.
--  * Map: the world map window (PlayerGui.OnlineMap.WorldMap) gets a "◆ Secrets 3/12 · ♦ Lore 1/2" badge for your
--    zone; rare foes and (debug) revealed secrets go to MapKit.SetExtraMarkers.
--  * Breakable props (attribute Prop) get no health bar (HealthBarController.Suppressors); spectral mobs (attribute
--    Spectral) are drawn ghostly.
-- Events handled: "Secrets" { Found }, "SecretFound", "SecretLore", "SecretsReveal", "RareSpawn", "RareGone",
-- "NightFall". API: SecretsUi.Start(), SecretsUi.BuildLore(parent), SecretsUi.Found() -> { [id] = true },
-- SecretsUi.Counts(zoneId) -> (found, total, loreFound, loreTotal).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Secrets = require(Shared:WaitForChild("Online"):WaitForChild("Secrets"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local SecretsUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GOLD_DEEP = OnlineUi.GoldDeep
local LORE = Color3.fromRGB(140, 220, 255)
local CURSE = Color3.fromRGB(190, 110, 255)
local SPECTRAL = Color3.fromRGB(130, 220, 255)
local OBJECT_TAG = "WorldEventObject"

local found: { [string]: boolean } = {}
local gui: ScreenGui
local notices: Frame
local reader: Frame
local readerTitle: TextLabel
local readerZone: TextLabel
local readerText: TextLabel
local rareMarkers: { [string]: any } = {}
local started = false

local kindColor: { [string]: Color3 } = {
	Chest = GOLD,
	Wall = GOLD,
	Urns = GOLD,
	Shrine = Color3.fromRGB(150, 230, 190),
	Lore = LORE,
	Cursed = CURSE,
}

local function zoneName(zoneId: string): string
	local ok, MapKit = pcall(require, script.Parent:FindFirstChild("MapKit"))
	if ok and type(MapKit) == "table" and type(MapKit.ZoneName) == "function" then
		local okName, name = pcall(MapKit.ZoneName, zoneId)
		if okName and type(name) == "string" then
			return name
		end
	end
	return zoneId
end

local function mapKit(): any
	local module = script.Parent:FindFirstChild("MapKit")
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok then result else nil
end

function SecretsUi.Found(): { [string]: boolean }
	return found
end

function SecretsUi.Counts(zoneId: string): (number, number, number, number)
	local have, total, loreHave, loreTotal = 0, 0, 0, 0
	for _, entry in Secrets.ForZone(zoneId) do
		total += 1
		if found[entry.Id] then
			have += 1
		end
		if entry.Kind == "Lore" then
			loreTotal += 1
			if found[entry.Id] then
				loreHave += 1
			end
		end
	end
	return have, total, loreHave, loreTotal
end

----------------------------------------------------------------------------------------------------
-- Found state on the world objects
----------------------------------------------------------------------------------------------------

local hooked: { [Instance]: boolean } = {}

local function secretModel(part: Instance): Instance?
	local node = part.Parent
	while node and node ~= workspace do
		if node:GetAttribute("SecretId") ~= nil and node:IsA("Model") then
			return node
		end
		node = node.Parent
	end
	return nil
end

local function applyFound(part: Instance)
	if not part:IsA("BasePart") or part:GetAttribute("SecretClaim") ~= true then
		return
	end
	local id = part:GetAttribute("SecretId")
	if type(id) ~= "string" or not found[id] then
		return
	end
	local model = secretModel(part)
	local kind = model and model:GetAttribute("SecretKind")
	if kind == "Lore" then
		if part:GetAttribute("Verb") ~= "Read again" then
			part:SetAttribute("Verb", "Read again")
		end
		return
	end
	if part:GetAttribute("Usable") ~= false then
		part:SetAttribute("Usable", false) -- local only: this hero has emptied it
	end
	if model then
		for _, d in model:GetDescendants() do
			if d:IsA("ParticleEmitter") or d:IsA("PointLight") then
				d.Enabled = false
			end
		end
	end
end

local function hook(part: Instance)
	if hooked[part] or not part:IsA("BasePart") or part:GetAttribute("SecretId") == nil then
		return
	end
	hooked[part] = true
	-- the server re-sets Usable (a wall broken / restored): put our local answer back on top
	part:GetAttributeChangedSignal("Usable"):Connect(function()
		task.defer(applyFound, part)
	end)
	part:GetAttributeChangedSignal("Verb"):Connect(function()
		task.defer(applyFound, part)
	end)
	part.Destroying:Connect(function()
		hooked[part] = nil
	end)
	applyFound(part)
end

local function applyAll()
	for _, part in CollectionService:GetTagged(OBJECT_TAG) do
		hook(part)
		applyFound(part)
	end
end

----------------------------------------------------------------------------------------------------
-- Notices (right side)
----------------------------------------------------------------------------------------------------

local function notice(title: string, body: string, color: Color3, seconds: number?)
	if not notices then
		return
	end
	local card = UiKit.Create("Frame", {
		Size = UDim2.fromOffset(300, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		BackgroundTransparency = 0.12,
		LayoutOrder = -math.floor(os.clock() * 10),
		Parent = notices,
	}, {
		UiKit.Corner(10),
		UiKit.Stroke(color, 1.2),
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12), PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }),
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	UiKit.Label({
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 20),
		Text = title,
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = color,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = card,
	})
	if body ~= "" then
		UiKit.Label({
			LayoutOrder = 2,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Text = body,
			RichText = true,
			TextWrapped = true,
			Font = Enum.Font.GothamMedium,
			TextSize = 13,
			TextColor3 = Theme.Text,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = card,
		})
	end
	-- at most 4 at once
	local cards = {}
	for _, c in notices:GetChildren() do
		if c:IsA("Frame") then
			table.insert(cards, c)
		end
	end
	table.sort(cards, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for i = 5, #cards do
		cards[i]:Destroy()
	end
	task.delay(seconds or 6, function()
		if card.Parent then
			for _, d in card:GetDescendants() do
				if d:IsA("TextLabel") then
					TweenService:Create(d, OnlineUi.FADE, { TextTransparency = 1 }):Play()
				elseif d:IsA("UIStroke") then
					TweenService:Create(d, OnlineUi.FADE, { Transparency = 1 }):Play()
				end
			end
			TweenService:Create(card, OnlineUi.FADE, { BackgroundTransparency = 1 }):Play()
			Debris:AddItem(card, 0.4)
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Lore reader
----------------------------------------------------------------------------------------------------

local function openLore(id: string)
	local entry = Secrets.Get(id)
	if not entry or not entry.Lore or not reader then
		return
	end
	readerTitle.Text = entry.Lore.Title
	readerZone.Text = `♦ {zoneName(entry.Zone)}`
	readerText.Text = entry.Lore.Text
	reader.Visible = true
	OnlineUi.Sound("ui_click")
end

local function buildGui()
	gui = OnlineUi.Gui("OnlineSecrets", 22)
	notices = UiKit.Create("Frame", {
		Name = "Notices",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0.38, 0),
		Size = UDim2.fromOffset(300, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = gui,
	}, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
	UiKit.AutoScale(notices, 820)
	if type(OnlineUi.PassThrough) == "function" then
		OnlineUi.PassThrough(notices)
	end

	reader = OnlineUi.Window({
		Name = "LoreReader",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromOffset(520, 300),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(reader, 820)
	OnlineUi.Title(reader, "LORE")
	OnlineUi.CloseButton(reader, function()
		reader.Visible = false
	end)
	readerTitle = UiKit.Label({
		Position = UDim2.fromOffset(24, 58),
		Size = UDim2.new(1, -48, 0, 28),
		Text = "",
		Font = Enum.Font.Fondamento,
		TextSize = 24,
		TextColor3 = LORE,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = reader,
	})
	readerZone = UiKit.Label({
		Position = UDim2.fromOffset(24, 86),
		Size = UDim2.new(1, -48, 0, 18),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = reader,
	})
	readerText = UiKit.Label({
		Position = UDim2.fromOffset(24, 114),
		Size = UDim2.new(1, -48, 1, -130),
		Text = "",
		TextWrapped = true,
		Font = Enum.Font.Merriweather,
		TextSize = 16,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = reader,
	})
end

-- The Journal's LORE tab (JournalUi): every page, grouped by zone; found ones open in the reader pane.
function SecretsUi.BuildLore(parent: Instance)
	local list = Secrets.LoreList()
	local have = 0
	for _, entry in list do
		if found[entry.Id] then
			have += 1
		end
	end
	local left = UiKit.Create("ScrollingFrame", {
		Size = UDim2.new(0, 280, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = parent,
	}, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
	local right = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(296, 0),
		Size = UDim2.new(1, -296, 1, 0),
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.2,
		Parent = parent,
	}, { UiKit.Corner(10), UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 18), PaddingRight = UDim.new(0, 18), PaddingTop = UDim.new(0, 16) }) })
	local pageTitle = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 30),
		Text = `♦ Lore pages: {have} / {#list}`,
		Font = Enum.Font.Fondamento,
		TextSize = 24,
		TextColor3 = LORE,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = right,
	})
	local pageZone = UiKit.Label({
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(1, 0, 0, 18),
		Text = "Find the tablets scattered across the world. Read one to keep it here.",
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
		Parent = right,
	})
	local pageText = UiKit.Label({
		Position = UDim2.fromOffset(0, 62),
		Size = UDim2.new(1, 0, 1, -70),
		Text = "",
		TextWrapped = true,
		Font = Enum.Font.Merriweather,
		TextSize = 16,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = right,
	})
	local lastZone = nil
	for index, entry in list do
		if entry.Zone ~= lastZone then
			lastZone = entry.Zone
			UiKit.Label({
				LayoutOrder = index * 2 - 1,
				Size = UDim2.new(1, -8, 0, 20),
				Text = string.upper(zoneName(entry.Zone)),
				Font = Enum.Font.GothamBlack,
				TextSize = 12,
				TextColor3 = GOLD_DEEP,
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = left,
			})
		end
		local have1 = found[entry.Id] == true
		local button = UiKit.Create("TextButton", {
			LayoutOrder = index * 2,
			Size = UDim2.new(1, -8, 0, 34),
			BackgroundColor3 = if have1 then Color3.fromRGB(26, 34, 46) else OnlineUi.CellOff,
			AutoButtonColor = have1,
			Text = "",
			Parent = left,
		}, { UiKit.Corner(8), UiKit.Stroke(if have1 then LORE else Theme.PanelStroke, 1) })
		UiKit.Label({
			Position = UDim2.fromOffset(12, 0),
			Size = UDim2.new(1, -20, 1, 0),
			Text = if have1 then `♦ {entry.Lore.Title}` else "♦ ? ? ?",
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = if have1 then Theme.Text else Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = button,
		})
		button.Activated:Connect(function()
			if not have1 then
				pageTitle.Text = "An unread page"
				pageZone.Text = `Somewhere in {zoneName(entry.Zone)}...`
				pageText.Text = ""
				return
			end
			OnlineUi.Sound("ui_click")
			pageTitle.Text = entry.Lore.Title
			pageZone.Text = `♦ {zoneName(entry.Zone)}`
			pageText.Text = entry.Lore.Text
		end)
	end
end

----------------------------------------------------------------------------------------------------
-- Map badge and markers
----------------------------------------------------------------------------------------------------

local function currentZone(): string?
	local z = player:GetAttribute("OnlineZone")
	return if type(z) == "string" then z else nil
end

local function updateMapBadge()
	local pg = player:FindFirstChild("PlayerGui")
	local mapGui = pg and pg:FindFirstChild("OnlineMap")
	local window = mapGui and mapGui:FindFirstChild("WorldMap")
	if not window or not (mapGui :: ScreenGui).Enabled then
		return
	end
	local zoneId = currentZone()
	if not zoneId then
		return
	end
	local badge = window:FindFirstChild("SecretsBadge") :: TextLabel?
	if not badge then
		badge = UiKit.Label({
			Name = "SecretsBadge",
			-- the footer's right end: the map's control hint owns the left (they used to print over each other)
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -22, 1, -8),
			Size = UDim2.fromOffset(300, 22),
			Text = "",
			RichText = true,
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = GOLD,
			TextStrokeTransparency = 0.4,
			TextXAlignment = Enum.TextXAlignment.Right,
			ZIndex = 20,
			Parent = window,
		})
	end
	local have, total, loreHave, loreTotal = SecretsUi.Counts(zoneId)
	local text = `◆ Secrets {have}/{total}   <font color="{OnlineUi.Hex(LORE)}">♦ Lore {loreHave}/{loreTotal}</font>`
	if (badge :: TextLabel).Text ~= text then
		(badge :: TextLabel).Text = text
	end
end

local function pushRareMarkers()
	local kit = mapKit()
	if not kit or type(kit.SetExtraMarkers) ~= "function" then
		return
	end
	local list = {}
	for _, m in rareMarkers do
		table.insert(list, m)
	end
	pcall(kit.SetExtraMarkers, "RareFoes", list)
end

local revealFolder: Folder? = nil
local function reveal(data: any)
	local kit = mapKit()
	if revealFolder then
		revealFolder:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "SecretsReveal"
	folder.Parent = workspace
	revealFolder = folder
	local markers = {}
	for _, s in (type(data) == "table" and data.List) or {} do
		if typeof(s.Position) ~= "Vector3" then
			continue
		end
		local color = if s.Found then Color3.fromRGB(120, 120, 130) else (kindColor[s.Kind] or GOLD)
		local beam = Instance.new("Part")
		beam.Anchored = true
		beam.CanCollide = false
		beam.CanQuery = false
		beam.CanTouch = false
		beam.Material = Enum.Material.Neon
		beam.Color = color
		beam.Transparency = 0.45
		beam.Size = Vector3.new(0.8, 80, 0.8)
		beam.CFrame = CFrame.new(s.Position + Vector3.new(0, 40, 0))
		beam.Parent = folder
		table.insert(markers, { ZoneId = data.ZoneId, Position = s.Position, Kind = if s.Kind == "Cursed" then "EventElite" else "Event", Label = `{s.Name}{if s.Found then " (found)" else ""}` })
	end
	if kit and type(kit.SetExtraMarkers) == "function" then
		pcall(kit.SetExtraMarkers, "Secrets", markers)
	end
	task.delay(90, function()
		if revealFolder == folder then
			folder:Destroy()
			revealFolder = nil
			if kit and type(kit.SetExtraMarkers) == "function" then
				pcall(kit.SetExtraMarkers, "Secrets", nil)
			end
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Props and spectral bodies
----------------------------------------------------------------------------------------------------

local function hookHealthBars()
	local module = script.Parent.Parent:FindFirstChild("HealthBarController")
	if not module then
		return
	end
	local ok, controller = pcall(require, module)
	if ok and type(controller) == "table" and type(controller.Suppressors) == "table" then
		table.insert(controller.Suppressors, function(model: Model): boolean
			return model:GetAttribute("Prop") ~= nil
		end)
	end
end

local ghosted: { [Model]: number } = {}
local function ghostSpectrals()
	for _, model in CollectionService:GetTagged("Combatant") do
		if model:IsA("Model") and model:GetAttribute("Spectral") == true then
			local count = 0
			for _, d in model:GetDescendants() do
				if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
					count += 1
				end
			end
			if count > 0 and ghosted[model] ~= count then
				ghosted[model] = count
				for _, d in model:GetDescendants() do
					if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" and d.Transparency < 0.3 then
						d.Transparency = 0.35
						if d:IsA("MeshPart") or d:IsA("Part") then
							d.Color = d.Color:Lerp(SPECTRAL, 0.45)
						end
					end
				end
				model.Destroying:Once(function()
					ghosted[model] = nil
				end)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------------

local function onEvent(kind: string, data: any)
	if kind == "Secrets" then
		table.clear(found)
		for _, id in (type(data) == "table" and data.Found) or {} do
			if type(id) == "string" then
				found[id] = true
			end
		end
		applyAll()
	elseif kind == "SecretFound" and type(data) == "table" then
		local entry = Secrets.Get(data.Id)
		if entry and not data.Token then
			found[entry.Id] = true -- the "Secrets" list follows; count this one already
		end
		local color = kindColor[data.Kind] or GOLD
		local parts = {}
		if (data.Gold or 0) > 0 then
			table.insert(parts, `<font color="{OnlineUi.Hex(GOLD)}">+{OnlineUi.Commas(data.Gold)} gold</font>`)
		end
		if (data.Xp or 0) > 0 then
			table.insert(parts, `+{OnlineUi.Commas(data.Xp)} XP`)
		end
		if (data.Items or 0) > 0 then
			table.insert(parts, `{data.Items} item{if data.Items > 1 then "s" else ""} on the ground`)
		end
		if (data.Essence or 0) > 0 then
			table.insert(parts, `+{data.Essence} Essence`)
		end
		local title = if data.Token then `◆ {data.Name}: a share of the spoils` else `◆ Secret found: {(entry and entry.Name) or data.Name}`
		local zoneId = data.ZoneId or currentZone()
		if zoneId and not data.Token then
			local have, total = SecretsUi.Counts(zoneId)
			table.insert(parts, `({have}/{total} in {zoneName(zoneId)})`)
		end
		notice(title, table.concat(parts, " · "), color, 7)
		OnlineUi.Sound("ui_click")
	elseif kind == "SecretLore" and type(data) == "table" and type(data.Id) == "string" then
		openLore(data.Id)
	elseif kind == "SecretsReveal" then
		reveal(data)
	elseif kind == "RareSpawn" and type(data) == "table" then
		if data.Near then
			notice(`★ A rare foe stirs nearby`, `<b>{OnlineUi.EscapeRich(tostring(data.Name))}</b>, {OnlineUi.EscapeRich(tostring(data.Title or ""))}`, Color3.fromRGB(255, 226, 120), 8)
		end
		if typeof(data.Position) == "Vector3" and type(data.Id) == "string" then
			rareMarkers[data.Id] = { ZoneId = data.ZoneId, Position = data.Position, Kind = "EventElite", Label = `★ {data.Name}` }
			pushRareMarkers()
		end
	elseif kind == "RareGone" and type(data) == "table" and type(data.Id) == "string" then
		rareMarkers[data.Id] = nil
		pushRareMarkers()
	elseif kind == "NightFall" then
		notice("● The spectral hour", "Ghostly foes walk among the camps tonight. Tougher, but worth more.", SPECTRAL, 7)
	end
end

function SecretsUi.Start()
	if started then
		return
	end
	started = true
	buildGui()
	hookHealthBars()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		local ok, err = pcall(onEvent, kind, data)
		if not ok then
			warn(`[SecretsUi] {kind}: {err}`)
		end
	end)
	for _, part in CollectionService:GetTagged(OBJECT_TAG) do
		hook(part)
	end
	CollectionService:GetInstanceAddedSignal(OBJECT_TAG):Connect(function(part)
		task.defer(hook, part)
	end)
	local clock = 0
	RunService.Heartbeat:Connect(function(dt: number)
		clock += dt
		if clock < 1 then
			return
		end
		clock = 0
		pcall(updateMapBadge)
		pcall(ghostSpectrals)
		if reader and reader.Visible and not OnlineClient.InWorld() then
			reader.Visible = false
		end
	end)
end

return SecretsUi
