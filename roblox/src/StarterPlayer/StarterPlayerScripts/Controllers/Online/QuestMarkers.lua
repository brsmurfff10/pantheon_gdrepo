-- Pantheon Online quest markers over NPC heads (ONLINE.md wave 4, builder D: questlines and guidance). Started by
-- QuestGuide (which QuestUi starts), so it needs no ClientMain line; Start is idempotent.
--  * One BillboardGui per NPC anchor (tag "OnlineNpc", attribute NpcId) from QuestService's Indicators:
--      "Available" gold "!"   a quest to take          "Low"    grey "!"     one you are too low level for
--      "TurnIn"    gold "?"   ready to turn in          "Talk"   gold "?"     someone to talk to for an objective
--      "Active"    silver "?" a quest in progress (its turn-in NPC)
--    Always on top, a fixed pixel size (readable from afar, MaxDistance 420), a gentle bob, a soft pulsing halo.
--    Sits just above the NPC's drawn body (the NpcView figure or a generated avatar: measured every few seconds),
--    hidden for NPCs that are gone for this hero ("Npcs" Hidden) and while that NPC's dialog is open.
--   QuestMarkers.Start()
--   QuestMarkers.SetIndicators({ [npcId] = kind })   (QuestUi, from "Quests")
--   QuestMarkers.Get(npcId) -> kind?

local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local QuestMarkers = {}

local NPC_TAG = "OnlineNpc"
local GOLD = Color3.fromRGB(255, 214, 72)
local GOLD_INK = Color3.fromRGB(70, 40, 6)
local SILVER = Color3.fromRGB(214, 222, 236)
local SILVER_INK = Color3.fromRGB(34, 38, 50)
local GREY = Color3.fromRGB(150, 146, 156)
local GREY_INK = Color3.fromRGB(30, 28, 34)
local MEASURE_EVERY = 3

local STYLES = {
	Available = { Glyph = "!", Color = GOLD, Ink = GOLD_INK, Halo = 0.55, Size = 1 },
	Low = { Glyph = "!", Color = GREY, Ink = GREY_INK, Halo = 1, Size = 0.82 },
	TurnIn = { Glyph = "?", Color = GOLD, Ink = GOLD_INK, Halo = 0.45, Size = 1.06 },
	Talk = { Glyph = "?", Color = GOLD, Ink = GOLD_INK, Halo = 0.6, Size = 0.94 },
	Active = { Glyph = "?", Color = SILVER, Ink = SILVER_INK, Halo = 1, Size = 0.86 },
}

type Mark = {
	Id: string,
	Anchor: BasePart,
	Gui: BillboardGui,
	Glyph: TextLabel,
	Halo: Frame,
	Top: number, -- studs above the anchor's centre where the body ends
	MeasuredAt: number,
	Phase: number,
}

local marks: { [string]: Mark } = {}
local indicators: { [string]: string } = {}
local hidden: { [string]: boolean } = {}
local started = false
local rng = Random.new()

local dialogModule: any = nil -- DialogUi, required once (step asks every frame)
local function dialogNpc(): string?
	if dialogModule == nil then
		local module = script.Parent:FindFirstChild("DialogUi")
		if not module then
			return nil
		end
		local ok, dialog = pcall(require, module)
		dialogModule = if ok and type(dialog) == "table" then dialog else false
	end
	local dialog = dialogModule
	if dialog and type(dialog.IsOpen) == "function" and dialog.IsOpen() then
		return "?" -- some dialog is open: markers of the NPC in conversation hide below
	end
	return nil
end

-- The top of the NPC's drawn body, in studs above the anchor's centre (NpcView figure "Npc_<id>", or an avatar
-- model named after the NPC anywhere in the figures folder); the anchor's own top + 4 when none is found.
local function measure(m: Mark)
	m.MeasuredAt = os.clock()
	local top = m.Anchor.Size.Y / 2 + 4
	local figures = workspace:FindFirstChild("OnlineNpcFigures")
	local model = figures and (figures:FindFirstChild("Npc_" .. m.Id) or figures:FindFirstChild(m.Id))
	if model and model:IsA("Model") then
		local ok, cf, size = pcall(function()
			return model:GetBoundingBox()
		end)
		if ok and size.Y > 1 and size.Y < 40 then
			top = (cf.Position.Y + size.Y / 2) - m.Anchor.Position.Y
		end
	end
	m.Top = top
end

local function build(anchor: BasePart): Mark?
	local id = anchor:GetAttribute("NpcId")
	if type(id) ~= "string" then
		return nil
	end
	local gui = UiKit.Create("BillboardGui", {
		Name = "QuestMarker",
		Size = UDim2.fromOffset(64, 76),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 420,
		ResetOnSpawn = false,
		Enabled = false,
		Adornee = anchor,
		StudsOffsetWorldSpace = Vector3.new(0, 7, 0),
		Parent = anchor,
	})
	local halo = UiKit.Create("Frame", {
		Name = "Halo",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.55),
		Size = UDim2.fromOffset(46, 46),
		BackgroundColor3 = GOLD,
		BackgroundTransparency = 0.6,
		BorderSizePixel = 0,
		Parent = gui,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local glyph = UiKit.Label({
		Name = "Glyph",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		Text = "!",
		Font = Enum.Font.GothamBlack,
		TextSize = 50,
		TextColor3 = GOLD,
		ZIndex = 2,
		Parent = gui,
	})
	UiKit.Create("UIStroke", { Name = "Ink", Color = GOLD_INK, Thickness = 3, Parent = glyph })
	local m: Mark = {
		Id = id,
		Anchor = anchor,
		Gui = gui,
		Glyph = glyph,
		Halo = halo,
		Top = anchor.Size.Y / 2 + 4,
		MeasuredAt = -math.huge,
		Phase = rng:NextNumber(0, math.pi * 2),
	}
	return m
end

local function apply(m: Mark)
	local kind = indicators[m.Id]
	local style = kind and STYLES[kind]
	if not style or hidden[m.Id] then
		m.Gui.Enabled = false
		return
	end
	m.Gui.Enabled = true
	m.Glyph.Text = style.Glyph
	m.Glyph.TextColor3 = style.Color
	m.Glyph.TextSize = math.floor(50 * style.Size)
	local ink = m.Glyph:FindFirstChild("Ink")
	if ink and ink:IsA("UIStroke") then
		ink.Color = style.Ink
	end
	m.Halo.BackgroundColor3 = style.Color
	m.Halo.Visible = style.Halo < 1
	m.Halo:SetAttribute("Base", style.Halo)
end

local function add(anchor: Instance)
	if not anchor:IsA("BasePart") then
		return
	end
	local id = anchor:GetAttribute("NpcId")
	if type(id) ~= "string" then
		return
	end
	local old = marks[id]
	if old then
		old.Gui:Destroy()
	end
	local m = build(anchor)
	if not m then
		return
	end
	marks[id] = m
	apply(m)
	anchor.AncestryChanged:Connect(function()
		if not anchor:IsDescendantOf(workspace) and marks[id] == m then
			marks[id] = nil
			m.Gui:Destroy()
		end
	end)
end

function QuestMarkers.SetIndicators(map: any)
	table.clear(indicators)
	if type(map) == "table" then
		for id, kind in map do
			if type(id) == "string" and type(kind) == "string" then
				indicators[id] = kind
			end
		end
	end
	for _, m in marks do
		apply(m)
	end
end

function QuestMarkers.Get(npcId: string): string?
	return indicators[npcId]
end

local MAX_DRAW = 430 -- a little past the billboard's MaxDistance: nothing to animate beyond it

local function step()
	local now = os.clock()
	local talking = dialogNpc() ~= nil
	local camera = workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else nil
	for _, m in marks do
		if not m.Gui.Enabled then
			continue
		end
		if eye and (m.Anchor.Position - eye).Magnitude > MAX_DRAW then
			continue
		end
		if now - m.MeasuredAt > MEASURE_EVERY then
			measure(m)
		end
		local bob = math.sin(now * 2.4 + m.Phase) * 0.35
		m.Gui.StudsOffsetWorldSpace = Vector3.new(0, m.Top + 2.4 + bob, 0)
		-- the halo breathes; everything dims while a conversation is on screen
		local base = tonumber(m.Halo:GetAttribute("Base")) or 0.6
		local pulse = (math.sin(now * 3 + m.Phase) + 1) / 2
		m.Halo.BackgroundTransparency = math.clamp(base + pulse * 0.25, 0, 1)
		local size = 40 + pulse * 10
		m.Halo.Size = UDim2.fromOffset(size, size)
		m.Glyph.TextTransparency = if talking then 0.6 else 0
	end
end

function QuestMarkers.Start()
	if started then
		return
	end
	started = true
	for _, anchor in CollectionService:GetTagged(NPC_TAG) do
		task.spawn(add, anchor)
	end
	CollectionService:GetInstanceAddedSignal(NPC_TAG):Connect(function(anchor)
		task.defer(add, anchor)
	end)
	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "Npcs" and type(data) == "table" then
			table.clear(hidden)
			for _, id in (if type(data.Hidden) == "table" then data.Hidden else {}) do
				if type(id) == "string" then
					hidden[id] = true
				end
			end
			for _, m in marks do
				apply(m)
			end
		end
	end)
	RunService.RenderStepped:Connect(function()
		local ok, err = pcall(step)
		if not ok then
			warn(`[QuestMarkers] {err}`)
		end
	end)
end

return QuestMarkers
