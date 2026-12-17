-- Pantheon Online emote wheel (ONLINE.md "Wave 3", stream A). B (Keybinds.Reserved) opens a radial wheel of the
-- emotes in Shared/Online/Emotes:
--   * tap B: the wheel stays open; point at an emote and click it (or tap a slice on touch); B / Escape / a click in
--     the middle closes it
--   * hold B: point toward an emote and release B to play it
-- Chat: /wave, /dance, /cheer, /bow, /sit, /laugh, /point (TextChatService commands, made on this client) and /stop.
-- Playing sends OnlineAction ("Emote", id); EmoteService sets the player attribute Emote and HeroAnimator animates it.
--   EmoteUi.Start()
--   EmoteUi.Open() / EmoteUi.Close() / EmoteUi.Play(id)

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local TextChatService = game:GetService("TextChatService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local Emotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("Emotes"))

local EmoteUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local WHEEL = 360 -- px
local RING = 122 -- px: slice centres
local SLICE = 80 -- px
local DEAD_ZONE = 44 -- px from the centre: no selection
local HOLD_TIME = 0.28 -- s: B held longer than this plays on release

type Slice = { Id: string, Button: TextButton, Scale: UIScale, Stroke: UIStroke, Angle: number }

local gui: ScreenGui? = nil
local root: Frame? = nil
local pop: UIScale? = nil
local needle: Frame? = nil
local caption: TextLabel? = nil
local slices: { Slice } = {}
local hovered: Slice? = nil
local isOpen = false
local keyDownAt: number? = nil
local lastPlay = 0
local started = false

local function hasCharacter(): boolean
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

function EmoteUi.Play(id: string)
	if id ~= "" and not Emotes.Valid(id) then
		return
	end
	local now = os.clock()
	if id ~= "" and now - lastPlay < Emotes.Cooldown then
		return
	end
	lastPlay = now
	OnlineClient.Send("Emote", id)
	if id ~= "" then
		OnlineUi.Sound("ui_click")
	end
end

----------------------------------------------------------------------------------------------------
-- Wheel
----------------------------------------------------------------------------------------------------

local function setHovered(slice: Slice?)
	if slice == hovered then
		return
	end
	local fast = OnlineUi.FAST
	if hovered then
		TweenService:Create(hovered.Scale, fast, { Scale = 1 }):Play()
		TweenService:Create(hovered.Stroke, fast, { Thickness = 1.5, Transparency = 0.35 }):Play()
		TweenService:Create(hovered.Button, fast, { BackgroundColor3 = OnlineUi.Cell }):Play()
	end
	hovered = slice
	if slice then
		TweenService:Create(slice.Scale, OnlineUi.POP, { Scale = 1.14 }):Play()
		TweenService:Create(slice.Stroke, fast, { Thickness = 3, Transparency = 0 }):Play()
		TweenService:Create(slice.Button, fast, { BackgroundColor3 = Color3.fromRGB(52, 42, 30) }):Play()
	end
	if caption then
		caption.Text = if slice then string.upper(Emotes.Defs[slice.Id].Label) else "EMOTE"
		caption.TextColor3 = if slice then GOLD else Theme.Subtext
	end
	if needle then
		needle.Visible = slice ~= nil
		if slice then
			needle.Rotation = math.deg(slice.Angle)
		end
	end
end

local function build()
	local screen = OnlineUi.Gui("OnlineEmoteWheel", 40)
	screen.Enabled = false
	gui = screen
	local frame = UiKit.Create("Frame", {
		Name = "Wheel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WHEEL, WHEEL),
		BackgroundTransparency = 1,
		Active = true, -- clicks on the wheel don't reach the game (no Primary attack)
		Parent = screen,
	})
	UiKit.AutoScale(frame, 820)
	root = frame
	local group = UiKit.Create("CanvasGroup", {
		Name = "Group",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		GroupTransparency = 0,
		Parent = frame,
	})
	pop = UiKit.Create("UIScale", { Scale = 1, Parent = group })

	-- the disc: dark glass, gold hairline, an inner ring
	local disc = UiKit.Create("Frame", {
		Name = "Disc",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WHEEL - 8, WHEEL - 8),
		BackgroundColor3 = Color3.fromRGB(30, 26, 46),
		BackgroundTransparency = 0.18,
		Parent = group,
	}, {
		UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(110, 108, 130)),
			Rotation = 90,
		}),
	})
	local discStroke = UiKit.Stroke(OnlineUi.GoldDeep, 2)
	discStroke.Transparency = 0.15
	discStroke.Parent = disc
	local inner = UiKit.Create("Frame", {
		Name = "Ring",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(RING * 2 - SLICE + 18, RING * 2 - SLICE + 18),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.1,
		Parent = group,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local innerStroke = UiKit.Stroke(GOLD, 1.5)
	innerStroke.Transparency = 0.5
	innerStroke.Parent = inner

	-- a gold needle from the centre toward the hovered emote
	local pivot = UiKit.Create("Frame", {
		Name = "Needle",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(RING * 2 - SLICE - 4, 6),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = group,
	})
	UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.new(0.22, 0, 1, 0),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Parent = pivot,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	needle = pivot

	-- centre: title and the hovered emote's name
	UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, -14),
		Size = UDim2.fromOffset(120, 14),
		Text = "B",
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = OnlineUi.GoldDeep,
		Parent = group,
	})
	caption = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 6),
		Size = UDim2.fromOffset(130, 24),
		Text = "EMOTE",
		Font = Enum.Font.GothamBlack,
		TextSize = 18,
		TextColor3 = Theme.Subtext,
		Parent = group,
	})
	UiKit.Create("UIStroke", { Color = OnlineUi.Ink, Thickness = 1.4, Transparency = 0.2, Parent = caption })

	-- slices, clockwise from the top
	local count = #Emotes.Order
	for i, id in Emotes.Order do
		local def = Emotes.Defs[id]
		local angle = -math.pi / 2 + (i - 1) / count * math.pi * 2 -- screen angle (0 = right, +down)
		local button = UiKit.Create("TextButton", {
			Name = "Emote_" .. id,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, math.cos(angle) * RING, 0.5, math.sin(angle) * RING),
			Size = UDim2.fromOffset(SLICE, SLICE),
			BackgroundColor3 = OnlineUi.Cell,
			BackgroundTransparency = 0.05,
			AutoButtonColor = false,
			Text = "",
			Parent = group,
		}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
		local stroke = UiKit.Stroke(GOLD, 1.5)
		stroke.Transparency = 0.35
		stroke.Parent = button
		local scale = UiKit.Create("UIScale", { Scale = 1, Parent = button })
		local glyph = UiKit.Label({
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, -8),
			Size = UDim2.fromOffset(SLICE, 34),
			Text = def.Glyph,
			Font = Enum.Font.GothamBlack,
			TextSize = 30,
			TextColor3 = GOLD,
			Parent = button,
		})
		UiKit.Create("UIStroke", { Color = Color3.fromRGB(60, 34, 8), Thickness = 1.5, Transparency = 0.3, Parent = glyph })
		UiKit.Label({
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0.5, 13),
			Size = UDim2.fromOffset(SLICE, 16),
			Text = def.Label,
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = Theme.Text,
			Parent = button,
		})
		local slice: Slice = { Id = id, Button = button, Scale = scale, Stroke = stroke, Angle = angle }
		table.insert(slices, slice)
		button.MouseEnter:Connect(function()
			if isOpen then
				setHovered(slice)
			end
		end)
		button.Activated:Connect(function()
			if isOpen then
				EmoteUi.Play(id)
				EmoteUi.Close()
			end
		end)
	end
end

function EmoteUi.Open()
	if isOpen or not hasCharacter() then
		return
	end
	if not gui then
		build()
	end
	isOpen = true
	setHovered(nil)
	local screen = gui :: ScreenGui
	screen.Enabled = true
	if pop then
		pop.Scale = 0.6
		TweenService:Create(pop, OnlineUi.POP, { Scale = 1 }):Play()
	end
	local group = root and root:FindFirstChild("Group") :: CanvasGroup?
	if group then
		group.GroupTransparency = 1
		TweenService:Create(group, OnlineUi.FAST, { GroupTransparency = 0 }):Play()
	end
	OnlineUi.Sound("ui_click")
end

function EmoteUi.Close()
	if not isOpen then
		return
	end
	isOpen = false
	keyDownAt = nil
	setHovered(nil)
	if gui then
		gui.Enabled = false
	end
end

-- The slice the mouse points toward from the wheel's centre (nil inside the dead zone).
local function sliceUnderMouse(): Slice?
	if not root then
		return nil
	end
	local centre = root.AbsolutePosition + root.AbsoluteSize / 2
	-- the wheel's ScreenGui ignores the inset, so its AbsolutePosition and GetMouseLocation share a space
	local d = UserInputService:GetMouseLocation() - centre
	if d.Magnitude < DEAD_ZONE then
		return nil
	end
	local scale = (root.AbsoluteSize.X / WHEEL)
	if d.Magnitude > (WHEEL / 2 + 60) * scale then
		return nil
	end
	local angle = math.atan2(d.Y, d.X)
	local best, bestDiff = nil, math.huge
	for _, slice in slices do
		local diff = math.abs((angle - slice.Angle + math.pi) % (math.pi * 2) - math.pi)
		if diff < bestDiff then
			best, bestDiff = slice, diff
		end
	end
	return best
end

----------------------------------------------------------------------------------------------------
-- Chat commands
----------------------------------------------------------------------------------------------------

local function makeCommands()
	if TextChatService.ChatVersion ~= Enum.ChatVersion.TextChatService then
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = "PantheonEmoteCommands"
	for _, id in Emotes.Order do
		local command = Instance.new("TextChatCommand")
		command.Name = "Emote_" .. id
		command.PrimaryAlias = "/" .. id
		command.Triggered:Connect(function()
			EmoteUi.Play(id)
		end)
		command.Parent = folder
	end
	local stop = Instance.new("TextChatCommand")
	stop.Name = "Emote_stop"
	stop.PrimaryAlias = "/stop"
	stop.Triggered:Connect(function()
		EmoteUi.Play("")
	end)
	stop.Parent = folder
	folder.Parent = TextChatService
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function EmoteUi.Start()
	if started then
		return
	end
	started = true
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("Emotes", input.KeyCode) then
			if isOpen then
				if keyDownAt == nil then
					EmoteUi.Close() -- a second tap closes
				end
				return
			end
			if not OnlineUi.KeysAllowed(input, gameProcessed) then
				return
			end
			EmoteUi.Open()
			keyDownAt = if isOpen then os.clock() else nil
		elseif isOpen and input.KeyCode == Enum.KeyCode.Escape then
			EmoteUi.Close()
		elseif isOpen and input.UserInputType == Enum.UserInputType.MouseButton1 then
			-- a click away from the slices: play what the pointer aims at, or close from the middle
			task.defer(function()
				if not isOpen then
					return -- a slice's Activated already played it
				end
				local slice = sliceUnderMouse()
				if slice then
					EmoteUi.Play(slice.Id)
				end
				EmoteUi.Close()
			end)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if not Keybinds.Pressed("Emotes", input.KeyCode) or not isOpen or keyDownAt == nil then
			return
		end
		local held = os.clock() - keyDownAt
		keyDownAt = nil
		if held >= HOLD_TIME then
			local slice = hovered
			if slice then
				EmoteUi.Play(slice.Id)
			end
			EmoteUi.Close()
		end
		-- a tap: the wheel stays open
	end)
	RunService.RenderStepped:Connect(function()
		if not isOpen then
			return
		end
		if not hasCharacter() then
			EmoteUi.Close()
			return
		end
		if UserInputService.MouseEnabled then
			local slice = sliceUnderMouse()
			if slice then
				setHovered(slice)
			end
		end
	end)
	local ok, err = pcall(makeCommands)
	if not ok then
		warn(`[EmoteUi] chat commands: {err}`)
	end
end

return EmoteUi
