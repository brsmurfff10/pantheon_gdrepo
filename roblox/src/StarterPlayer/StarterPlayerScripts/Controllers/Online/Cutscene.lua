-- Pantheon Online cutscenes (ONLINE.md "Main Story"): the main story's in-engine scenes on the client.
--  * Plays Shared/Online/Story.Scenes[id] (OnlineEvent "StoryScene" { Id }) as a list of beats: camera moves (an orbit
--    about a focus, eased toward a second orbit), dialogue lines with the speaker's name and portrait (DialogUi style),
--    title cards ("ACT I" / "THE EMBER WAKES"), fades, a violet "dark" veil, a white flash, NPC gestures and sound
--    stings. See Story.lua's header for the beat fields.
--  * While a scene runs: letterbox bars, every other ScreenGui hidden (PhotoMode's way: Enabled = false, re-hidden each
--    frame, restored after), the core GUI off, gameplay input blocked (InputController / AbilityController keys
--    "Cutscene") and the camera handed to CameraController.SetOverride. SKIP (bottom right, on the lower bar) ends it at once; a click,
--    Space or Enter finishes the line being typed, then moves to the next one.
--  * Boss intros (OnlineEvent "StoryBossIntro" { Name, Epithet, Model, Full, Color }): Full = a short scene with the
--    camera on the boss and a name card; otherwise only the name card, over the HUD. With Pan (seconds, at most 2.5;
--    Services/Online/BossIntroService: world, dungeon, raid and rift bosses) the scene is one short swing instead, and
--    it falls back to the card when the boss isn't streamed in or another scene is queued.
--  * Start also starts Online/TutorialCards (idempotent) so the tips run even before ClientMain lists them.
--  * Scenes queue (one at a time); each tells the server when done (OnlineAction StorySceneDone).
--   Cutscene.Start(), Cutscene.Play(sceneId, data?), Cutscene.IsPlaying() -> boolean, Cutscene.Ended: Signal (sceneId)

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local StarterGui = game:GetService("StarterGui")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local Signal = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("Signal"))

local Story: any = nil
local Npcs: any = nil
do
	local online = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online")
	local ok, result = pcall(require, online:WaitForChild("Story"))
	Story = if ok then result else nil
	ok, result = pcall(require, online:WaitForChild("Npcs"))
	Npcs = if ok then result else nil
end

local Cutscene = {}
Cutscene.Ended = Signal.new()

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold
local BLOCK_KEY = "Cutscene"
local BAR = 0.11 -- letterbox bar height (screen fraction)
local FOV = 50

local gui: ScreenGui
local topBar: Frame
local bottomBar: Frame
local fade: Frame
local veil: Frame
local flash: Frame
local titleKicker: TextLabel
local titleText: TextLabel
local titleSub: TextLabel
local titleFrame: Frame
local lineFrame: any
local lineName: TextLabel
local lineText: TextLabel
local linePortrait: ImageLabel
local skipButton: TextButton
local nameCard: Frame
local nameCardName: TextLabel
local nameCardEpithet: TextLabel

local playing = false
local skipping = false
local advance = false
local queue: { { Id: string, Data: any } } = {}
local token = 0

-- camera
local cam = { Focus = Vector3.zero, Yaw = 0, Pitch = 30, Dist = 40, From = nil :: any, To = nil :: any, T0 = 0, Time = 0, Height = 0, Fov = FOV, Track = nil :: (() -> Vector3?)? }

-- hidden GUI bookkeeping
local hiddenGuis: { [LayerCollector]: boolean } = {}
local hiddenWatch: { [LayerCollector]: RBXScriptConnection } = {}
local coreStates: { [Enum.CoreGuiType]: boolean } = {}
local renderConn: RBXScriptConnection? = nil

local function controller(name: string): any
	local module = script.Parent.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function online(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function rootPart(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

----------------------------------------------------------------------------------------------------
-- Building
----------------------------------------------------------------------------------------------------

local function build()
	gui = OnlineUi.Gui("OnlineCutscene", 70)
	gui.Enabled = false
	fade = UiKit.Create("Frame", {
		Name = "Fade", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 1,
		ZIndex = 20, Parent = gui,
	})
	veil = UiKit.Create("Frame", {
		Name = "Veil", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(16, 6, 34), BackgroundTransparency = 1,
		ZIndex = 1, Parent = gui,
	})
	flash = UiKit.Create("Frame", {
		Name = "Flash", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(255, 240, 210), BackgroundTransparency = 1,
		ZIndex = 21, Parent = gui,
	})
	topBar = UiKit.Create("Frame", {
		Name = "TopBar", AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 0), Size = UDim2.fromScale(1, BAR),
		BackgroundColor3 = Color3.new(0, 0, 0), BorderSizePixel = 0, ZIndex = 5, Parent = gui,
	})
	bottomBar = UiKit.Create("Frame", {
		Name = "BottomBar", AnchorPoint = Vector2.new(0, 0), Position = UDim2.fromScale(0, 1), Size = UDim2.fromScale(1, BAR),
		BackgroundColor3 = Color3.new(0, 0, 0), BorderSizePixel = 0, ZIndex = 5, Parent = gui,
	})
	skipButton = UiKit.Create("TextButton", {
		Name = "Skip", AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -24, 1, -24), Size = UDim2.fromOffset(120, 34),
		BackgroundColor3 = OnlineUi.CellOff, BackgroundTransparency = 0.2, AutoButtonColor = true,
		Font = Enum.Font.GothamBlack, TextSize = 14, TextColor3 = GOLD, Text = "SKIP", ZIndex = 30, Parent = gui,
	}, { UiKit.Corner(6), UiKit.Stroke(OnlineUi.GoldDeep, 1) })
	skipButton.Activated:Connect(function()
		skipping = true
		advance = true
	end)
	-- the full-screen layers never take a click (the SKIP button and the line sit above / beside them)
	for _, layer in { fade, veil, flash, topBar, bottomBar } do
		layer.Active = false
	end

	-- the dialogue line (bottom, over the lower bar)
	lineFrame = UiKit.Create("TextButton", {
		Name = "Line", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -18), Size = UDim2.fromOffset(820, 112),
		BackgroundColor3 = Color3.fromRGB(12, 10, 20), BackgroundTransparency = 0.15, AutoButtonColor = false, Text = "",
		Visible = false, ZIndex = 25, Parent = gui,
	}, { UiKit.Corner(10), UiKit.Stroke(OnlineUi.GoldDeep, 1.2) }) :: any
	UiKit.AutoScale(lineFrame, 900)
	;(lineFrame :: any).Activated:Connect(function()
		advance = true
	end)
	local portraitBox = UiKit.Create("Frame", {
		Name = "PortraitBox", Position = UDim2.fromOffset(14, 14), Size = UDim2.fromOffset(84, 84),
		BackgroundColor3 = OnlineUi.CellOff, ZIndex = 11, Parent = lineFrame,
	}, { UiKit.Corner(8), UiKit.Stroke(GOLD, 1.2) })
	linePortrait = UiKit.Create("ImageLabel", {
		Name = "Portrait", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 12, Parent = portraitBox,
	}, { UiKit.Corner(8) })
	lineName = UiKit.Label({
		Name = "Speaker", Position = UDim2.fromOffset(114, 12), Size = UDim2.new(1, -130, 0, 24), Text = "",
		Font = Enum.Font.GothamBlack, TextSize = 19, TextColor3 = GOLD, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 11,
		Parent = lineFrame,
	})
	lineText = UiKit.Label({
		Name = "Text", Position = UDim2.fromOffset(114, 40), Size = UDim2.new(1, -130, 1, -48), Text = "", TextWrapped = true,
		Font = Enum.Font.GothamMedium, TextSize = 18, TextColor3 = Color3.fromRGB(240, 234, 222), RichText = true,
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, ZIndex = 11, Parent = lineFrame,
	})

	-- the title card
	titleFrame = UiKit.Create("Frame", {
		Name = "Title", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.45), Size = UDim2.fromOffset(900, 220),
		BackgroundTransparency = 1, Visible = false, ZIndex = 15, Parent = gui,
	})
	UiKit.AutoScale(titleFrame, 960)
	-- a soft dark band behind the card (readable over bright skies)
	UiKit.Create("Frame", {
		Name = "Band", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.48), Size = UDim2.new(1.4, 0, 1.15, 0),
		BackgroundColor3 = Color3.fromRGB(8, 4, 14), BackgroundTransparency = 0.35, BorderSizePixel = 0, ZIndex = 14, Parent = titleFrame,
	}, {
		UiKit.Create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.3, 0.2), NumberSequenceKeypoint.new(0.7, 0.2), NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	titleKicker = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 30), Text = "", Font = Enum.Font.GothamBlack, TextSize = 22, TextColor3 = GOLD, ZIndex = 15,
		Parent = titleFrame,
	})
	titleText = UiKit.Label({
		Position = UDim2.fromOffset(0, 34), Size = UDim2.new(1, 0, 0, 74), Text = "", Font = Enum.Font.GothamBlack, TextSize = 58,
		TextColor3 = Color3.fromRGB(255, 244, 220), ZIndex = 15, Parent = titleFrame,
	})
	UiKit.Create("UIStroke", { Color = Color3.fromRGB(60, 30, 0), Thickness = 2, Parent = titleText })
	UiKit.Create("Frame", {
		Name = "Rule", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 116), Size = UDim2.fromOffset(420, 2),
		BackgroundColor3 = GOLD, BorderSizePixel = 0, ZIndex = 15, Parent = titleFrame,
	})
	titleSub = UiKit.Label({
		Position = UDim2.fromOffset(60, 128), Size = UDim2.new(1, -120, 0, 60), Text = "", TextWrapped = true,
		Font = Enum.Font.GothamMedium, TextSize = 19, TextColor3 = Color3.fromRGB(226, 218, 204), ZIndex = 15, Parent = titleFrame,
	})
	for _, label in { titleKicker, titleSub } do
		UiKit.Create("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1.2, Transparency = 0.3, Parent = label })
	end

	-- the boss name card (its own ScreenGui: it also shows over the HUD, outside scenes)
	local cardGui = OnlineUi.Gui("OnlineBossCard", 46)
	nameCard = UiKit.Create("Frame", {
		Name = "BossCard", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.16), Size = UDim2.fromOffset(760, 120),
		BackgroundTransparency = 1, Visible = false, Parent = cardGui,
	})
	UiKit.AutoScale(nameCard, 820)
	OnlineUi.PassThrough(cardGui)
	nameCardName = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 64), Text = "", Font = Enum.Font.GothamBlack, TextSize = 52, TextColor3 = Color3.fromRGB(255, 236, 200),
		Parent = nameCard,
	})
	UiKit.Create("UIStroke", { Color = Color3.fromRGB(40, 0, 0), Thickness = 2.5, Parent = nameCardName })
	nameCardEpithet = UiKit.Label({
		Position = UDim2.fromOffset(0, 68), Size = UDim2.new(1, 0, 0, 28), Text = "", Font = Enum.Font.GothamBold, TextSize = 21,
		TextColor3 = GOLD, Parent = nameCard,
	})
	UiKit.Create("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1.5, Transparency = 0.2, Parent = nameCardEpithet })
end

----------------------------------------------------------------------------------------------------
-- HUD hiding and control blocking (PhotoMode's approach)
----------------------------------------------------------------------------------------------------

local CORE_TYPES = { Enum.CoreGuiType.Chat, Enum.CoreGuiType.PlayerList, Enum.CoreGuiType.Health, Enum.CoreGuiType.EmotesMenu, Enum.CoreGuiType.Backpack }

local function hideAll()
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return
	end
	for _, g in playerGui:GetChildren() do
		if g ~= gui and g:IsA("LayerCollector") and g.Name ~= "OnlineBossCard" then
			if hiddenGuis[g] == nil then
				hiddenGuis[g] = g.Enabled
				-- its owner turning it on during the scene (a mob plate fading in, a popup) is kept for the restore:
				-- restoring the stale value left plates that faded in mid-scene disabled for good after the scene
				hiddenWatch[g] = g:GetPropertyChangedSignal("Enabled"):Connect(function()
					if g.Enabled and hiddenGuis[g] ~= nil then
						hiddenGuis[g] = true
						g.Enabled = false
					end
				end)
			end
			g.Enabled = false
		end
	end
end

local function restoreAll()
	for _, connection in hiddenWatch do
		connection:Disconnect()
	end
	table.clear(hiddenWatch)
	for g, was in hiddenGuis do
		if g.Parent then
			g.Enabled = was
		end
	end
	table.clear(hiddenGuis)
end

local function setBlocked(on: boolean)
	local input = controller("InputController")
	if input and type(input.SetBlocked) == "function" then
		pcall(input.SetBlocked, BLOCK_KEY, on)
	end
	local ability = controller("AbilityController")
	if ability and type(ability.SetSuppressed) == "function" then
		pcall(ability.SetSuppressed, BLOCK_KEY, on)
	end
	if on then
		table.clear(coreStates)
		for _, kind in CORE_TYPES do
			local ok, state = pcall(StarterGui.GetCoreGuiEnabled, StarterGui, kind)
			if ok then
				coreStates[kind] = state
				pcall(StarterGui.SetCoreGuiEnabled, StarterGui, kind, false)
			end
		end
		-- stop where we stand (a click-to-move in flight)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = rootPart()
		if humanoid and root then
			humanoid:MoveTo(root.Position)
		end
	else
		for kind, state in coreStates do
			pcall(StarterGui.SetCoreGuiEnabled, StarterGui, kind, state)
		end
		table.clear(coreStates)
	end
end

----------------------------------------------------------------------------------------------------
-- Camera
----------------------------------------------------------------------------------------------------

local function groundAt(x: number, z: number, fallbackY: number): number
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude = {}
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(exclude, p.Character)
		end
	end
	params.FilterDescendantsInstances = exclude
	local hit = workspace:Raycast(Vector3.new(x, fallbackY + 300, z), Vector3.new(0, -700, 0), params)
	return if hit then hit.Position.Y else fallbackY
end

local function zoneOrigin(zoneId: string): Vector3
	local mapKit = online("MapKit")
	if mapKit and type(mapKit.Origin) == "function" then
		local ok, origin = pcall(mapKit.Origin, zoneId)
		if ok and typeof(origin) == "Vector3" then
			return origin
		end
	end
	local world = workspace:FindFirstChild("World")
	local folder = world and world:FindFirstChild(zoneId)
	local origin = folder and folder:GetAttribute("Origin")
	return if typeof(origin) == "Vector3" then origin else Vector3.zero
end

local function npcFocus(id: string): Vector3?
	local view = online("NpcView")
	if view and type(view.Position) == "function" then
		local ok, p = pcall(view.Position, id)
		if ok and typeof(p) == "Vector3" then
			return p
		end
	end
	local def = Npcs and Npcs.Get(id)
	if def and typeof(def.Position) == "Vector3" then
		local origin = zoneOrigin(def.Zone)
		local root = rootPart()
		local x, z = origin.X + def.Position.X, origin.Z + def.Position.Z
		return Vector3.new(x, groundAt(x, z, if root then root.Position.Y else origin.Y), z)
	end
	return nil
end

-- the focus point and a live tracker for it (the hero and bosses move)
local function resolveFocus(focus: any, data: any): (Vector3?, (() -> Vector3?)?)
	if focus == "Hero" then
		local function at(): Vector3?
			local root = rootPart()
			return if root then root.Position - Vector3.new(0, 2.5, 0) else nil
		end
		return at(), at
	elseif focus == "Boss" then
		local model = data and data.Model
		local function at(): Vector3?
			if typeof(model) == "Instance" and model:IsA("Model") and model.Parent then
				return model:GetPivot().Position - Vector3.new(0, 2, 0)
			end
			return nil
		end
		return at(), at
	elseif type(focus) == "table" and type(focus.Npc) == "string" then
		return npcFocus(focus.Npc), nil
	elseif type(focus) == "table" and type(focus.Zone) == "string" and typeof(focus.At) == "Vector3" then
		local origin = zoneOrigin(focus.Zone)
		local root = rootPart()
		local x, z = origin.X + focus.At.X, origin.Z + focus.At.Z
		local y = if type(focus.Y) == "number" then focus.Y else groundAt(x, z, if root then root.Position.Y else origin.Y)
		return Vector3.new(x, y, z), nil
	end
	return nil, nil
end

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function shot(_dt: number): (CFrame, number)
	local focus = cam.Focus
	if cam.Track then
		local p = cam.Track()
		if p then
			focus = p
			cam.Focus = p
		end
	end
	local yaw, pitch, dist = cam.Yaw, cam.Pitch, cam.Dist
	if cam.From and cam.To and cam.Time > 0 then
		local k = smooth((os.clock() - cam.T0) / cam.Time)
		yaw = cam.From.Yaw + (cam.To.Yaw - cam.From.Yaw) * k
		pitch = cam.From.Pitch + (cam.To.Pitch - cam.From.Pitch) * k
		dist = cam.From.Dist + (cam.To.Dist - cam.From.Dist) * k
	end
	local y, p = math.rad(yaw), math.rad(pitch)
	local target = focus + Vector3.new(0, cam.Height, 0)
	local offset = Vector3.new(math.sin(y) * math.cos(p), math.sin(p), math.cos(y) * math.cos(p)) * dist
	return CFrame.lookAt(target + offset, target), cam.Fov
end

local function camBeat(beat: any, data: any)
	local focus, track = resolveFocus(beat.Focus, data)
	if not focus then
		return
	end
	cam.Focus = focus
	cam.Track = track
	cam.Height = tonumber(beat.Height) or 0
	cam.Fov = tonumber(beat.Fov) or FOV
	local from = { Yaw = tonumber(beat.Yaw) or 0, Pitch = tonumber(beat.Pitch) or 30, Dist = tonumber(beat.Dist) or 40 }
	local to = {
		Yaw = tonumber(beat.Yaw2) or from.Yaw, Pitch = tonumber(beat.Pitch2) or from.Pitch, Dist = tonumber(beat.Dist2) or from.Dist,
	}
	-- AwayFrom = "Boss": turn the whole move so the camera sits on the far side of the focus from the scene's boss
	-- (data.Away, e.g. "ember_answers": a close shot of the hero is otherwise often inside the colossus beside them)
	local away = data and data.Away
	if beat.AwayFrom == "Boss" and typeof(away) == "Instance" and away:IsA("Model") and away.Parent then
		local d = focus - away:GetPivot().Position
		if Vector3.new(d.X, 0, d.Z).Magnitude > 0.5 then
			local awayYaw = math.deg(math.atan2(d.X, d.Z))
			local delta = awayYaw - (from.Yaw + to.Yaw) / 2
			from.Yaw += delta
			to.Yaw += delta
		end
	end
	cam.Yaw, cam.Pitch, cam.Dist = from.Yaw, from.Pitch, from.Dist
	cam.From, cam.To = from, to
	cam.T0 = os.clock()
	cam.Time = tonumber(beat.Time) or 0
end

----------------------------------------------------------------------------------------------------
-- Beats
----------------------------------------------------------------------------------------------------

local function wait(seconds: number, my: number): boolean
	-- false when the scene was skipped / replaced
	local deadline = os.clock() + seconds
	while os.clock() < deadline do
		if skipping or token ~= my then
			return false
		end
		task.wait()
	end
	return not skipping and token == my
end

local function tween(object: Instance, seconds: number, props: { [string]: any })
	if seconds <= 0 then
		for k, v in props do
			(object :: any)[k] = v
		end
		return
	end
	TweenService:Create(object, TweenInfo.new(seconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), props):Play()
end

local function speakerOf(who: any): (string, any)
	-- "God:<championId>": a god of the Pantheon speaking (the first hour's Ember scene), its champion portrait
	if type(who) == "string" and string.sub(who, 1, 4) == "God:" then
		local champion = string.sub(who, 5)
		return champion, { Kind = "Champion", Id = champion, Glyph = string.sub(champion, 1, 1), Color = GOLD }
	end
	if Story and type(who) == "string" then
		local speaker = Story.Speaker(who)
		if speaker then
			return speaker.Name or "", speaker.Portrait
		end
	end
	local def = Npcs and type(who) == "string" and Npcs.Get(who)
	if def then
		return def.Name or who, def.Portrait
	end
	return tostring(who or ""), nil
end

local function setPortrait(portrait: any)
	local box = linePortrait.Parent :: Frame
	if type(portrait) ~= "table" then
		box.Visible = false
		lineName.Position = UDim2.fromOffset(24, 12)
		lineName.Size = UDim2.new(1, -40, 0, 24)
		lineText.Position = UDim2.fromOffset(24, 40)
		lineText.Size = UDim2.new(1, -40, 1, -48)
		return
	end
	box.Visible = true
	lineName.Position = UDim2.fromOffset(114, 12)
	lineName.Size = UDim2.new(1, -130, 0, 24)
	lineText.Position = UDim2.fromOffset(114, 40)
	lineText.Size = UDim2.new(1, -130, 1, -48)
	for _, child in linePortrait:GetChildren() do
		if not child:IsA("UICorner") then
			child:Destroy()
		end
	end
	linePortrait.Image = ""
	local view = online("NpcView")
	if view and type(view.SetIcon) == "function" then
		pcall(view.SetIcon, linePortrait, portrait.Kind or "Npc", tostring(portrait.Id or ""), tostring(portrait.Glyph or "◆"), portrait.Color)
	end
end

local function lineBeat(beat: any, my: number): boolean
	local name, portrait = speakerOf(beat.Who)
	local narrator = name == ""
	setPortrait(if narrator then nil else portrait)
	lineName.Text = string.upper(name)
	lineName.Visible = not narrator
	lineText.Font = if narrator then Enum.Font.GothamMedium else Enum.Font.GothamMedium
	lineText.TextXAlignment = if narrator then Enum.TextXAlignment.Center else Enum.TextXAlignment.Left
	lineText.TextYAlignment = if narrator then Enum.TextYAlignment.Center else Enum.TextYAlignment.Top
	if narrator then
		lineText.Position = UDim2.fromOffset(24, 10)
		lineText.Size = UDim2.new(1, -48, 1, -20)
		lineText.Text = `<i>{OnlineUi.EscapeRich(tostring(beat.Text or ""))}</i>`
	else
		lineText.Text = OnlineUi.EscapeRich(tostring(beat.Text or ""))
	end
	lineFrame.Visible = true
	lineText.MaxVisibleGraphemes = 0
	advance = false
	local total = utf8.len(lineText.ContentText) or 0
	local t0 = os.clock()
	local seconds = tonumber(beat.Time) or 3.5
	-- typewriter, then hold; a click finishes the line, a second moves on
	while os.clock() - t0 < seconds do
		if skipping or token ~= my then
			return false
		end
		local shown = math.floor((os.clock() - t0) * 55)
		if advance then
			advance = false
			if shown < total then
				t0 = os.clock() - total / 55
				lineText.MaxVisibleGraphemes = -1
			else
				break
			end
		end
		lineText.MaxVisibleGraphemes = if shown >= total then -1 else shown
		task.wait()
	end
	lineText.MaxVisibleGraphemes = -1
	return true
end

local function titleBeat(beat: any, my: number): boolean
	lineFrame.Visible = false
	titleKicker.Text = tostring(beat.Kicker or "")
	titleText.Text = tostring(beat.Title or "")
	titleSub.Text = tostring(beat.Sub or "")
	titleFrame.Visible = true
	for _, label in { titleKicker, titleText, titleSub } do
		label.TextTransparency = 1
		tween(label, 0.8, { TextTransparency = 0 })
	end
	local rule = titleFrame:FindFirstChild("Rule") :: Frame?
	if rule then
		rule.Size = UDim2.fromOffset(0, 2)
		tween(rule, 1.1, { Size = UDim2.fromOffset(420, 2) })
	end
	local ok = wait(tonumber(beat.Time) or 3, my)
	for _, label in { titleKicker, titleText, titleSub } do
		tween(label, 0.5, { TextTransparency = 1 })
	end
	if ok then
		ok = wait(0.5, my)
	end
	titleFrame.Visible = false
	return ok
end

local function runBeat(beat: any, data: any, my: number): boolean
	local t = beat.T
	if t == "Fade" then
		local seconds = tonumber(beat.Time) or 0.6
		tween(fade, seconds, { BackgroundTransparency = 1 - (tonumber(beat.To) or 1) })
		return wait(seconds, my)
	elseif t == "Dark" then
		tween(veil, tonumber(beat.Time) or 1, { BackgroundTransparency = 1 - (tonumber(beat.To) or 0.5) })
		return true
	elseif t == "Flash" then
		flash.BackgroundTransparency = 0.1
		tween(flash, 0.7, { BackgroundTransparency = 1 })
		return true
	elseif t == "Wait" then
		return wait(tonumber(beat.Time) or 1, my)
	elseif t == "Sound" then
		pcall(OnlineUi.Sound, tostring(beat.Id or "ui_click"))
		return true
	elseif t == "Cam" then
		camBeat(beat, data)
		return true
	elseif t == "Line" then
		if beat.Who == "@God" then
			-- the scene's god (sent with it, e.g. the class's god in "ember_answers"): its own line if it has one
			local god = data and type(data.God) == "string" and data.God or nil
			local line = table.clone(beat)
			line.Who = if god then "God:" .. god else "Narrator"
			if god and type(beat.Texts) == "table" and type(beat.Texts[god]) == "string" then
				line.Text = beat.Texts[god]
			end
			return lineBeat(line, my)
		end
		return lineBeat(beat, my)
	elseif t == "Title" then
		return titleBeat(beat, my)
	elseif t == "Emote" then
		local view = online("NpcView")
		if view and type(view.Gesture) == "function" and type(beat.Npc) == "string" then
			pcall(view.Gesture, beat.Npc, beat.Kind)
		end
		return true
	end
	return true
end

----------------------------------------------------------------------------------------------------
-- Running a scene
----------------------------------------------------------------------------------------------------

local function begin()
	gui.Enabled = true
	skipping = false
	fade.BackgroundTransparency = 1
	veil.BackgroundTransparency = 1
	flash.BackgroundTransparency = 1
	titleFrame.Visible = false
	lineFrame.Visible = false
	topBar.Position = UDim2.fromScale(0, 0)
	bottomBar.Position = UDim2.fromScale(0, 1)
	tween(topBar, 0.45, { Position = UDim2.fromScale(0, BAR) })
	tween(bottomBar, 0.45, { Position = UDim2.fromScale(0, 1 - BAR) })
	hideAll()
	setBlocked(true)
	if renderConn then
		renderConn:Disconnect()
	end
	renderConn = RunService.RenderStepped:Connect(function()
		hideAll() -- windows opened mid-scene stay hidden
	end)
	local root = rootPart()
	cam.Focus = if root then root.Position else Vector3.zero
	cam.Track = nil
	cam.From, cam.To, cam.Time = nil, nil, 0
	local camera = workspace.CurrentCamera
	if camera then
		-- start from where the camera is (an orbit about the hero matching the current view)
		local offset = camera.CFrame.Position - cam.Focus
		cam.Dist = offset.Magnitude
		cam.Yaw = math.deg(math.atan2(offset.X, offset.Z))
		cam.Pitch = math.deg(math.asin(math.clamp(offset.Y / math.max(cam.Dist, 0.01), -1, 1)))
	end
	local cc = controller("CameraController")
	if cc and type(cc.SetOverride) == "function" then
		cc.SetOverride(shot)
	end
end

local function finish()
	local cc = controller("CameraController")
	if cc and type(cc.SetOverride) == "function" then
		cc.SetOverride(nil)
	end
	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
	lineFrame.Visible = false
	titleFrame.Visible = false
	tween(topBar, 0.35, { Position = UDim2.fromScale(0, 0) })
	tween(bottomBar, 0.35, { Position = UDim2.fromScale(0, 1) })
	tween(veil, 0.3, { BackgroundTransparency = 1 })
	tween(fade, 0.6, { BackgroundTransparency = 1 })
	restoreAll()
	setBlocked(false)
	task.delay(0.65, function()
		if not playing then
			gui.Enabled = false
		end
	end)
end

local PAN_MAX = 2.5 -- s: a BossIntroService swing (data.Pan) never holds the controls longer

local function bossBeats(data: any): { any }
	-- camera from the hero's side of the boss, low and close, swinging in
	local root = rootPart()
	local model = data and data.Model
	local yaw = 0
	if root and typeof(model) == "Instance" and model:IsA("Model") then
		local d = root.Position - model:GetPivot().Position
		yaw = math.deg(math.atan2(d.X, d.Z))
	end
	local pan = data and tonumber(data.Pan)
	if pan then
		-- the short entrance (BossIntroService: world, dungeon, raid and rift bosses): one quick swing, the card,
		-- and the controls back; the card stays up over the HUD
		pan = math.clamp(pan, 0.8, PAN_MAX)
		return {
			{ T = "Cam", Focus = "Boss", Yaw = yaw - 30, Pitch = 12, Dist = 28, Yaw2 = yaw + 6, Pitch2 = 15, Dist2 = 21, Time = pan, Height = 4 },
			{ T = "Sound", Id = "boss_roar" },
			{ T = "BossCard" },
			{ T = "Wait", Time = pan },
		}
	end
	return {
		{ T = "Cam", Focus = "Boss", Yaw = yaw - 35, Pitch = 10, Dist = 30, Yaw2 = yaw + 10, Pitch2 = 14, Dist2 = 20, Time = 3.6, Height = 4 },
		{ T = "Sound", Id = "boss_roar" },
		{ T = "BossCard" },
		{ T = "Wait", Time = 3.4 },
	}
end

local function showNameCard(data: any, seconds: number)
	-- RegionBanner holds its zone card until this one is gone (both sit at the top centre)
	game:GetService("Players").LocalPlayer:SetAttribute("BossCardUntil", os.clock() + seconds + 0.8)
	nameCardName.Text = string.upper(tostring(data.Name or ""))
	nameCardEpithet.Text = tostring(data.Epithet or "")
	if typeof(data.Color) == "Color3" then
		nameCardEpithet.TextColor3 = data.Color
	else
		nameCardEpithet.TextColor3 = GOLD
	end
	nameCard.Visible = true
	-- the top band: never over the fight; below the letterbox when it lands inside a scene (a held boss's rise)
	local y = if playing then BAR + 0.1 else 0.16
	nameCard.Position = UDim2.fromScale(0.5, y + 0.03)
	nameCardName.TextTransparency = 1
	nameCardEpithet.TextTransparency = 1
	tween(nameCard, 0.5, { Position = UDim2.fromScale(0.5, y) })
	tween(nameCardName, 0.4, { TextTransparency = 0 })
	tween(nameCardEpithet, 0.8, { TextTransparency = 0 })
	local my = os.clock()
	nameCard:SetAttribute("Shown", my)
	task.delay(seconds, function()
		if nameCard:GetAttribute("Shown") == my then
			tween(nameCardName, 0.6, { TextTransparency = 1 })
			tween(nameCardEpithet, 0.6, { TextTransparency = 1 })
			task.delay(0.6, function()
				if nameCard:GetAttribute("Shown") == my then
					nameCard.Visible = false
				end
			end)
		end
	end)
end

local function play(id: string, data: any)
	local beats: { any }
	if id == "@boss" then
		beats = bossBeats(data)
	else
		local scene = Story and Story.Scenes[id]
		if not scene then
			return
		end
		beats = scene.Beats
	end
	playing = true
	token += 1
	local my = token
	begin()
	for _, beat in beats do
		if skipping or token ~= my then
			break
		end
		if beat.T == "BossCard" then
			showNameCard(data, 3.6)
			continue
		end
		local ok, result = pcall(runBeat, beat, data, my)
		if not ok then
			warn(`[Cutscene] {id}: {result}`)
		end
	end
	if skipping then
		-- a short dip to black hides the camera snap
		tween(fade, 0.2, { BackgroundTransparency = 0 })
		task.wait(0.22)
	end
	finish()
	playing = false
	skipping = false
	if id ~= "@boss" then
		OnlineClient.Send("StorySceneDone", id)
	end
	Cutscene.Ended:Fire(id)
end

local pumping = false
local function pump()
	if pumping then
		return
	end
	pumping = true
	task.spawn(function()
		while #queue > 0 do
			local item = table.remove(queue, 1)
			-- the world must be there: wait for the hero (a scene sent during a zone change)
			local deadline = os.clock() + 15
			while not rootPart() and os.clock() < deadline do
				task.wait(0.2)
			end
			local ok, err = pcall(play, item.Id, item.Data)
			if not ok then
				warn(`[Cutscene] {item.Id} failed: {err}`)
				pcall(finish)
				playing = false
			end
		end
		pumping = false
	end)
end

function Cutscene.Play(sceneId: string, data: any?)
	table.insert(queue, { Id = sceneId, Data = data })
	pump()
end

function Cutscene.IsPlaying(): boolean
	return playing
end

-- A boss intro: the full camera scene the first time, the name card alone after.
function Cutscene.BossIntro(data: any)
	if type(data) ~= "table" then
		return
	end
	-- a short swing (data.Pan, BossIntroService) needs the boss on this client (streamed in) and nothing else queued;
	-- otherwise the card alone, so it never lands late in the middle of the fight
	local model = data.Model
	local canPan = data.Pan == nil or (typeof(model) == "Instance" and model:IsA("Model") and model.Parent ~= nil and #queue == 0)
	if data.Full and not playing and canPan then
		Cutscene.Play("@boss", data)
	else
		showNameCard(data, 3.2)
		pcall(OnlineUi.Sound, "boss_roar")
	end
end

function Cutscene.Start()
	build()
	task.defer(function()
		local cards = online("TutorialCards")
		if cards and type(cards.Start) == "function" then
			local ok, err = pcall(cards.Start)
			if not ok then
				warn(`[Cutscene] TutorialCards failed to start: {err}`)
			end
		end
	end)
	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "StoryScene" and type(data) == "table" and type(data.Id) == "string" then
			Cutscene.Play(data.Id, data)
		elseif kind == "StoryBossIntro" then
			Cutscene.BossIntro(data)
		elseif kind == "InWorld" and data ~= true and playing then
			skipping = true
		end
	end)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not playing then
			return
		end
		if input.KeyCode == Enum.KeyCode.Space or input.KeyCode == Enum.KeyCode.Return then
			advance = true
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			local at = Vector2.new(input.Position.X, input.Position.Y)
			local p0, size = skipButton.AbsolutePosition, skipButton.AbsoluteSize
			local inset = game:GetService("GuiService"):GetGuiInset()
			local q = at + inset -- input positions exclude the top bar inset; IgnoreGuiInset GUIs include it
			if (q.X >= p0.X and q.X <= p0.X + size.X and q.Y >= p0.Y and q.Y <= p0.Y + size.Y)
				or (at.X >= p0.X and at.X <= p0.X + size.X and at.Y >= p0.Y and at.Y <= p0.Y + size.Y) then
				skipping = true
			end
			advance = true
		end
	end)
end

return Cutscene
