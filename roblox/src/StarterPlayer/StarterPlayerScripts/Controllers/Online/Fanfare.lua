-- Pantheon Online celebration moments (roblox/ONLINE.md "Wave 3: the Living World", stream E). Started by JournalUi
-- (JournalUi.Start calls Fanfare.Start), so it needs no ClientMain entry of its own.
--  * Unlock toasts (top centre, queued): "AchievementUnlocked" { Id } (name, text, rewards, title, points), "MountGranted"
--    { Id, Source } (NEW MOUNT, press X), "DailyDone" { Id }. A gold-framed card slides down with a rotating ray burst
--    behind the icon and a shine sweep; the fanfare is the existing "victory" / "boon_pickup" sounds.
--  * Daily login reward: "DailyReward" { Streak, Index, Claimable, Gold?, Essence?, Rune?, Claimed? }: a modal with the
--    7-day track and CLAIM (OnlineAction ClaimDaily); after the claim it celebrates and closes. It never stacks on
--    another moment (ONLINE.md "Launch readiness", first 15 minutes): an offer waits while a cutscene plays, a dialog,
--    the quest-offer card or the new-player tips are up, and for a brand-new hero until their first quest is done
--    (or level 3), so the opening scene leads straight into the first objective.
--  * Level-up: a golden column of light on the hero (and on any other player whose OnlineLevel attribute rises) and,
--    for the local hero, a callout under WorldHud's LEVEL banner for each ability slot the new level unlocks
--    (Codex.SlotLevels: "Q SLOT UNLOCKED!"). The banner and its sound stay WorldHud's; the body spin is HeroAnimator's.
--   Fanfare.Start()   Fanfare.ShowLogin(data)

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local OnlineShared = Shared:WaitForChild("Online")
local Achievements = require(OnlineShared:WaitForChild("Achievements"))
local Mounts = require(OnlineShared:WaitForChild("Mounts"))
local Pets = require(OnlineShared:WaitForChild("Pets"))
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local IconKit = require(script.Parent:WaitForChild("IconKit"))

local Fanfare = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GOLD_DEEP = OnlineUi.GoldDeep
local INK = OnlineUi.Ink
local ESSENCE = OnlineUi.Essence
local TOAST_TIME = 4.4
local SLOT_NAMES = { Q = "Q", E = "E", R = "R", Primary = "Primary", Secondary = "Secondary", Space = "Mobility" }
local SLOT_KINDS = { Q = "Skill", E = "Skill", R = "Ultimate", Primary = "Primary", Secondary = "Secondary", Space = "Mobility" }

local gui: ScreenGui
local started = false

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function commas(n: number): string
	return OnlineUi.Commas(n)
end

local codexModule: any = nil
local function codex(): any
	if codexModule == nil then
		local module = OnlineShared:FindFirstChild("Codex")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		codexModule = if ok and type(result) == "table" then result else false
	end
	return codexModule or nil
end

local runesModule: any = nil
local function runeName(id: string): string
	if runesModule == nil then
		local module = OnlineShared:FindFirstChild("Runes")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		runesModule = if ok and type(result) == "table" then result else false
	end
	local rune = runesModule and type(runesModule.Get) == "function" and runesModule.Get(id)
	return if rune and rune.Name then rune.Name else `{id} Rune`
end

-- "+400 gold · +40 Essence · Sand Strider" (rich text)
function Fanfare.RewardText(rewards: any, scaleGold: number?): string
	if type(rewards) ~= "table" then
		return ""
	end
	local parts = {}
	if rewards.Gold then
		table.insert(parts, `<font color="{OnlineUi.Hex(GOLD)}">+{commas(math.floor(rewards.Gold * (scaleGold or 1)))} gold</font>`)
	end
	if rewards.Essence then
		table.insert(parts, `<font color="{OnlineUi.Hex(ESSENCE)}">+{commas(rewards.Essence)} Essence</font>`)
	end
	if rewards.Rune then
		local id = if type(rewards.Rune) == "table" then rewards.Rune.Id else rewards.Rune
		local count = if type(rewards.Rune) == "table" then rewards.Rune.Count or 1 else 1
		table.insert(parts, `{if count > 1 then `{count}x ` else ""}{runeName(id)}`)
	end
	if rewards.Mount then
		local def = Mounts.Get(rewards.Mount)
		table.insert(parts, `<font color="#FF8A1E">Mount: {if def then def.Name else rewards.Mount}</font>`)
	end
	if rewards.Pet then
		local def = Pets.Get(rewards.Pet)
		table.insert(parts, `<font color="#FF8A1E">Companion: {if def then def.Name else rewards.Pet}</font>`)
	end
	return table.concat(parts, "  ·  ")
end

local function shadowed(label: TextLabel): TextLabel
	label.TextStrokeColor3 = INK
	label.TextStrokeTransparency = 0.35
	return label
end

local function fxModules(): (any, any)
	local Controllers = script.Parent.Parent
	local okT, ToonFx = pcall(require, Controllers:FindFirstChild("ToonFx") :: ModuleScript)
	local okG, GlowFx = pcall(require, Controllers:FindFirstChild("GlowFx") :: ModuleScript)
	return if okT then ToonFx else nil, if okG then GlowFx else nil
end

----------------------------------------------------------------------------------------------------
-- Unlock toasts
----------------------------------------------------------------------------------------------------

local toast: Frame
local toastIcon: ImageLabel
local toastRays: Frame
local toastKicker: TextLabel
local toastName: TextLabel
local toastText: TextLabel
local toastFoot: TextLabel
local toastPoints: TextLabel
local toastShine: UIGradient
local toastStroke: UIStroke
local queue: { any } = {}
local showing = false

local function buildToast()
	-- on the notice rail (left edge, OnlineUi.Rail; pass-through), above the new-player tips: never over the screen
	-- centre or a window's title (the queue also waits while a window is open)
	toast = OnlineUi.Window({
		Name = "UnlockToast",
		LayoutOrder = 0,
		Size = UDim2.fromOffset(392, 104),
		Visible = false,
		Parent = OnlineUi.Rail(),
	})
	toastStroke = toast:FindFirstChildOfClass("UIStroke") :: UIStroke
	-- a gold top edge
	UiKit.Create("Frame", {
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -28, 0, 3),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Parent = toast,
	}, {
		UiKit.Create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	-- the shine sweep
	local shine = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.82,
		ZIndex = 5,
		Parent = toast,
	}, { UiKit.Corner(3) })
	toastShine = UiKit.Create("UIGradient", {
		Rotation = 20,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.45, 1),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(0.55, 1),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Offset = Vector2.new(-1, 0),
		Parent = shine,
	})
	-- icon medallion with rays
	toastRays = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(56, 52),
		Size = UDim2.fromOffset(120, 120),
		BackgroundTransparency = 1,
		ClipsDescendants = false,
		Parent = toast,
	})
	for index = 0, 7 do
		UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(8, 150),
			Rotation = index * 22.5,
			BackgroundColor3 = GOLD,
			BackgroundTransparency = 0.55,
			BorderSizePixel = 0,
			Parent = toastRays,
		}, {
			UiKit.Create("UIGradient", {
				Rotation = 90,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.5, 0.1),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})
	end
	local medal = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(56, 52),
		Size = UDim2.fromOffset(68, 68),
		BackgroundColor3 = Color3.fromRGB(40, 30, 20),
		ZIndex = 2,
		Parent = toast,
	}, {
		UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(255, 230, 160), Color3.fromRGB(120, 80, 30)), Rotation = 90 }),
	})
	local ring = UiKit.Stroke(GOLD, 3)
	ring.Parent = medal
	toastIcon = IconKit.Image({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.72, 0.72),
		ZIndex = 3,
		Fallback = "★",
		FallbackColor = GOLD, -- the medal face is dark umber: a dark glyph vanished on it
		Parent = medal,
	})
	toastKicker = UiKit.Label({
		Position = UDim2.fromOffset(104, 12),
		Size = UDim2.new(1, -186, 0, 14),
		Text = "ACHIEVEMENT UNLOCKED",
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = GOLD_DEEP,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 3,
		Parent = toast,
	})
	toastName = shadowed(UiKit.Label({
		Position = UDim2.fromOffset(104, 26),
		Size = UDim2.new(1, -118, 0, 28),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 3,
		Parent = toast,
	}))
	toastText = UiKit.Label({
		Position = UDim2.fromOffset(104, 56),
		Size = UDim2.new(1, -118, 0, 18),
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 3,
		Parent = toast,
	})
	toastFoot = UiKit.Label({
		Position = UDim2.fromOffset(104, 76),
		Size = UDim2.new(1, -118, 0, 18),
		Text = "",
		RichText = true,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 3,
		Parent = toast,
	})
	toastPoints = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 10),
		Size = UDim2.fromOffset(70, 18),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 3,
		Parent = toast,
	})
end

local function present(entry: any)
	local kind = entry.Kind
	if kind == "Achievement" then
		local def = Achievements.Get(entry.Id)
		if not def then
			return false
		end
		toastKicker.Text = "ACHIEVEMENT UNLOCKED"
		toastName.Text = def.Name
		toastText.Text = def.Text
		local foot = Fanfare.RewardText(def.Rewards)
		if def.Title then
			local title = `Title: <font color="{OnlineUi.Hex(GOLD)}">{OnlineUi.EscapeRich(def.Title)}</font>`
			foot = if foot ~= "" then foot .. "  ·  " .. title else title
		end
		toastFoot.Text = foot
		toastPoints.Text = `+{def.Points} ★`
		IconKit.Set(toastIcon, "Achievement", def.Id, "★", GOLD)
		toastStroke.Color = GOLD
		OnlineUi.Sound("victory")
	elseif (kind == "Mount" or kind == "Pet") and entry.Ids and #entry.Ids > 1 then
		-- a burst of grants (a debug grant, a bundle) reads as one card, not a stack of sixteen
		local names = {}
		for _, id in entry.Ids do
			local def = if kind == "Mount" then Mounts.Get(id) else Pets.Get(id)
			table.insert(names, if def then def.Name else tostring(id))
		end
		local noun = if kind == "Mount" then "mounts" else "companions"
		toastKicker.Text = if kind == "Mount" then "NEW MOUNTS" else "NEW COMPANIONS"
		toastName.Text = `{#entry.Ids} {noun} unlocked`
		toastText.Text = table.concat(names, ", ")
		toastFoot.Text = `<font color="{OnlineUi.Hex(GOLD)}">[{Keybinds.ActionLabel(Players.LocalPlayer, "Stable")}]</font> opens your stable`
		toastPoints.Text = ""
		IconKit.Set(toastIcon, kind, entry.Ids[1], if kind == "Mount" then "◈" else "●", GOLD)
		toastStroke.Color = GOLD
		OnlineUi.Sound("victory")
	elseif kind == "Mount" then
		local def = Mounts.Get(entry.Id)
		if not def then
			return false
		end
		toastKicker.Text = "NEW MOUNT"
		toastName.Text = def.Name
		toastText.Text = `+{math.floor(def.Speed * 100 + 0.5)}% speed while riding in the open world`
		toastFoot.Text = `Press <font color="{OnlineUi.Hex(GOLD)}">[{Keybinds.ActionLabel(Players.LocalPlayer, "Mount")}]</font> to ride  ·  <font color="{OnlineUi.Hex(GOLD)}">[{Keybinds.ActionLabel(Players.LocalPlayer, "Stable")}]</font> to visit your stable`
		toastPoints.Text = ""
		IconKit.Set(toastIcon, "Mount", def.Id, "◈", GOLD)
		toastStroke.Color = OnlineUi.RarityColor(def.Rarity)
		OnlineUi.Sound("victory")
	elseif kind == "Pet" then
		local def = Pets.Get(entry.Id)
		if not def then
			return false
		end
		toastKicker.Text = "NEW COMPANION"
		toastName.Text = def.Name
		toastText.Text = Pets.UtilityText(def, 1)
		toastFoot.Text = `<font color="{OnlineUi.Hex(GOLD)}">[{Keybinds.ActionLabel(Players.LocalPlayer, "Companion")}]</font> calls it  ·  <font color="{OnlineUi.Hex(GOLD)}">[{Keybinds.ActionLabel(Players.LocalPlayer, "Stable")}]</font> to name it in your stable`
		toastPoints.Text = ""
		IconKit.Set(toastIcon, "Pet", def.Id, "●", GOLD)
		toastStroke.Color = OnlineUi.RarityColor(def.Rarity)
		OnlineUi.Sound("victory")
	elseif kind == "Daily" then
		local job = Achievements.DailyGet(entry.Id)
		if not job then
			return false
		end
		toastKicker.Text = "DAILY TASK COMPLETE"
		toastName.Text = job.Text
		toastText.Text = "Come back tomorrow for three more."
		toastFoot.Text = Fanfare.RewardText(job.Rewards)
		toastPoints.Text = ""
		IconKit.Set(toastIcon, "Marker", "Bounty", "◇", GOLD)
		toastStroke.Color = Color3.fromRGB(120, 220, 200)
		OnlineUi.Sound("boon_pickup")
	else
		return false
	end
	return true
end

local function runQueue()
	if showing then
		return
	end
	showing = true
	task.spawn(function()
		task.wait(0.4) -- let a burst of grants arrive, so Queue can fold it into one card
		while #queue > 0 do
			-- hold while a window is open (its title is where the eye is) or a cutscene / dialog owns the screen
			local held = 0
			while held < 120 and (OnlineUi.WindowOpen() or OnlineUi.HudHidden() or not OnlineClient.InWorld()) do
				task.wait(0.5)
				held += 0.5
			end
			local entry = table.remove(queue, 1)
			if present(entry) then
				toast.Visible = true
				toastRays.Rotation = 0
				TweenService:Create(toastRays, TweenInfo.new(TOAST_TIME, Enum.EasingStyle.Linear), { Rotation = 90 }):Play()
				toastShine.Offset = Vector2.new(-1, 0)
				task.delay(0.35, function()
					TweenService:Create(toastShine, TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), { Offset = Vector2.new(1, 0) }):Play()
				end)
				task.wait(TOAST_TIME)
				toast.Visible = false
			end
		end
		showing = false
	end)
end

function Fanfare.Queue(kind: string, id: string)
	-- fold a mount / companion into one still waiting in the queue (the card says "16 mounts unlocked")
	if kind == "Mount" or kind == "Pet" then
		for _, entry in queue do
			if entry.Kind == kind then
				entry.Ids = entry.Ids or { entry.Id }
				table.insert(entry.Ids, id)
				return
			end
		end
	end
	table.insert(queue, { Kind = kind, Id = id })
	runQueue()
end

----------------------------------------------------------------------------------------------------
-- Daily login reward
----------------------------------------------------------------------------------------------------

local login: Frame
local loginDays: { Frame } = {}
local loginSub: TextLabel
local loginClaim: TextButton
local loginToken = 0

local function closeLogin()
	loginToken += 1
	if login then
		login.Visible = false
	end
end

local function dayText(reward: any, level: number?): string
	local parts = {}
	local power = 1 + 0.07 * ((level or 1) - 1)
	if reward.Gold then
		table.insert(parts, `{commas(math.floor(reward.Gold * power))}g`)
	end
	if reward.Essence then
		table.insert(parts, `{reward.Essence} Ess.`)
	end
	if reward.Rune then
		table.insert(parts, "Rune")
	end
	return table.concat(parts, "\n")
end

local function buildLogin()
	login = OnlineUi.Window({
		Name = "DailyReward",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(600, 300),
		Visible = false,
		ZIndex = 10,
		Parent = gui,
	})
	UiKit.AutoScale(login, 820, nil, UiKit.PhoneFloor)
	OnlineUi.Title(login, "DAILY REWARD")
	OnlineUi.CloseButton(login, closeLogin)
	loginSub = UiKit.Label({
		Position = UDim2.fromOffset(20, 52),
		Size = UDim2.new(1, -40, 0, 20),
		Text = "",
		RichText = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = login,
	})
	local row = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 86),
		Size = UDim2.new(1, -40, 0, 120),
		BackgroundTransparency = 1,
		Parent = login,
	}, {
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for day = 1, #Achievements.LoginRewards do
		local reward = Achievements.LoginRewards[day]
		local box = UiKit.Create("Frame", {
			Name = "Day" .. day,
			LayoutOrder = day,
			Size = UDim2.fromOffset(72, 116),
			BackgroundColor3 = OnlineUi.Cell,
			BackgroundTransparency = 0.1,
			Parent = row,
		}, { UiKit.Corner(3) })
		OnlineUi.Well(box) -- an inset well
		local stroke = UiKit.Stroke(Theme.PanelStroke, 1.5)
		stroke.Parent = box
		UiKit.Label({
			Name = "Day",
			Position = UDim2.fromOffset(0, 6),
			Size = UDim2.new(1, 0, 0, 14),
			Text = `DAY {day}`,
			Font = Enum.Font.GothamBlack,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			Parent = box,
		})
		local icon = if reward.Rune then { "Rune", reward.Rune } elseif reward.Essence and not reward.Gold then { "Currency", "Essence" } else { "Currency", "Gold" }
		IconKit.Image({
			Kind = icon[1],
			Id = icon[2],
			Fallback = "◆",
			FallbackColor = if icon[2] == "Essence" then ESSENCE else GOLD,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 24),
			Size = UDim2.fromOffset(40, 40),
			Parent = box,
		})
		UiKit.Label({
			Name = "Reward",
			Position = UDim2.fromOffset(2, 68),
			Size = UDim2.new(1, -4, 0, 44),
			Text = dayText(reward),
			TextWrapped = true,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Theme.Text,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = box,
		})
		loginDays[day] = box
	end
	loginClaim = OnlineUi.Button({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 70, 1, -18),
		Size = UDim2.fromOffset(180, 40),
		Text = "CLAIM",
		Parent = login,
	}, true, function()
		if loginClaim:GetAttribute("Enabled") ~= false then
			OnlineUi.SetEnabled(loginClaim, false)
			loginClaim.Text = "..."
			OnlineClient.Send("ClaimDaily")
		end
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, -110, 1, -18),
		Size = UDim2.fromOffset(140, 40),
		Text = "LATER",
		Parent = login,
	}, false, closeLogin)
end

function Fanfare.ShowLogin(data: any)
	if type(data) ~= "table" or not login then
		return
	end
	local index = tonumber(data.Index) or 1
	local streak = tonumber(data.Streak) or 1
	local character = OnlineClient.Get("Character")
	local level = type(character) == "table" and tonumber(character.Level) or 1
	for day, box in loginDays do
		local stroke = box:FindFirstChildOfClass("UIStroke") :: UIStroke
		local past = day < index
		local today = day == index
		box.BackgroundColor3 = if today then OnlineUi.CellOn elseif past then OnlineUi.CellOff else OnlineUi.Cell
		stroke.Color = if today then GOLD else Theme.PanelStroke
		stroke.Thickness = if today then 2.5 else 1.5
		local label = box:FindFirstChild("Day") :: TextLabel
		label.Text = if past then "◆ DONE" else `DAY {day}`
		label.TextColor3 = if today then GOLD elseif past then GOLD_DEEP else Theme.Subtext
		local reward = box:FindFirstChild("Reward") :: TextLabel
		reward.Text = dayText(Achievements.LoginRewards[day], level)
	end
	local claimText = Fanfare.RewardText({ Gold = data.Gold, Essence = data.Essence, Rune = data.Rune })
	loginSub.Text = `Day <font color="{OnlineUi.Hex(GOLD)}">{streak}</font> of your streak. Today: {claimText}`
	if data.Claimed then
		loginClaim.Text = "CLAIMED!"
		OnlineUi.SetEnabled(loginClaim, false)
		OnlineUi.Sound("ui_purchase")
		local box = loginDays[index]
		if box then
			local scale = box:FindFirstChildOfClass("UIScale") or UiKit.Create("UIScale", { Parent = box })
			scale.Scale = 1.25
			TweenService:Create(scale, TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		end
		loginToken += 1
		local token = loginToken
		task.delay(1.8, function()
			if token == loginToken then
				login.Visible = false
			end
		end)
	elseif data.Claimable then
		loginClaim.Text = "CLAIM"
		OnlineUi.SetEnabled(loginClaim, true)
	else
		loginClaim.Text = "COME BACK TOMORROW"
		OnlineUi.SetEnabled(loginClaim, false)
	end
	if not login.Visible then
		login.Visible = true
		local home = UDim2.fromScale(0.5, 0.5)
		login.Position = home + UDim2.fromOffset(0, 30)
		TweenService:Create(login, OnlineUi.POP, { Position = home }):Play()
		if not data.Claimed then
			OnlineUi.Sound("ui_aspect")
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Level-up: column of light + slot callout
----------------------------------------------------------------------------------------------------

local callout: TextLabel
local calloutToken = 0

local function feetOf(target: Player): Vector3?
	local character = target.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return nil
	end
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local drop = if humanoid and humanoid.RigType == Enum.HumanoidRigType.R15 then humanoid.HipHeight + root.Size.Y / 2 else root.Size.Y / 2 + 2
	return root.Position - Vector3.new(0, drop, 0)
end

local function lightPart(size: Vector3, cframe: CFrame, color: Color3, transparency: number): Part
	local part = Instance.new("Part")
	part.Shape = Enum.PartType.Cylinder
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = Enum.Material.Neon
	part.Transparency = transparency
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Parent = workspace
	return part
end

function Fanfare.Column(target: Player)
	local feet = feetOf(target)
	if not feet then
		return
	end
	local height = 70
	local upright = CFrame.new(feet + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.rad(90))
	local outer = lightPart(Vector3.new(height, 0.5, 0.5), upright, GOLD, 0.25)
	local inner = lightPart(Vector3.new(height, 0.2, 0.2), upright, Color3.fromRGB(255, 250, 225), 0)
	local light = Instance.new("PointLight")
	light.Color = GOLD
	light.Range = 22
	light.Brightness = 3
	light.Parent = outer
	local grow = TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	TweenService:Create(outer, grow, { Size = Vector3.new(height, 6, 6) }):Play()
	TweenService:Create(inner, grow, { Size = Vector3.new(height, 2.6, 2.6) }):Play()
	-- rising rings and sparkles
	local ToonFx, GlowFx = fxModules()
	for index = 0, 2 do
		task.delay(index * 0.25, function()
			if ToonFx then
				pcall(ToonFx.Shockwave, feet + Vector3.new(0, 0.2 + index * 0.1, 0), GOLD, 14 + index * 6, 0.7)
			end
		end)
	end
	if GlowFx then
		pcall(GlowFx.Nova, feet + Vector3.new(0, 3, 0), GOLD, 7, Color3.fromRGB(120, 80, 20))
	end
	local holder = Instance.new("Part")
	holder.Size = Vector3.new(4, 0.5, 4)
	holder.Transparency = 1
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.Position = feet + Vector3.new(0, 0.5, 0)
	holder.Parent = workspace
	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	sparkles.Color = ColorSequence.new(Color3.fromRGB(255, 236, 170))
	sparkles.LightEmission = 1
	sparkles.Rate = 0
	sparkles.Lifetime = NumberRange.new(1.2, 1.8)
	sparkles.Speed = NumberRange.new(10, 22)
	sparkles.SpreadAngle = Vector2.new(12, 12)
	sparkles.EmissionDirection = Enum.NormalId.Top
	sparkles.Drag = 1
	sparkles.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.7), NumberSequenceKeypoint.new(1, 0) })
	sparkles.Transparency = NumberSequence.new(0, 1)
	sparkles.Parent = holder
	sparkles:Emit(60)
	task.delay(0.6, function()
		local fade = TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		TweenService:Create(outer, fade, { Transparency = 1, Size = Vector3.new(height, 0.4, 0.4) }):Play()
		TweenService:Create(inner, fade, { Transparency = 1, Size = Vector3.new(height, 0.1, 0.1) }):Play()
		TweenService:Create(light, fade, { Brightness = 0 }):Play()
	end)
	task.delay(2.4, function()
		outer:Destroy()
		inner:Destroy()
		holder:Destroy()
	end)
end

local function buildCallout()
	callout = shadowed(UiKit.Label({
		Name = "SlotCallout",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.33), -- under the LEVEL banner (WorldHud, 0.24), above the hero
		Size = UDim2.fromOffset(620, 54),
		Text = "",
		RichText = true,
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		TextColor3 = Color3.fromRGB(255, 240, 200),
		TextWrapped = true,
		Visible = false,
		Parent = gui,
	}))
	UiKit.AutoScale(callout, 820)
end

local function slotCallout(fromLevel: number, toLevel: number)
	local Codex = codex()
	local levels = Codex and Codex.SlotLevels
	if type(levels) ~= "table" then
		return
	end
	local slots = {}
	for _, slot in { "Primary", "Secondary", "Space", "Q", "E", "R" } do
		local at = levels[slot]
		if type(at) == "number" and at > fromLevel and at <= toLevel then
			table.insert(slots, slot)
		end
	end
	if #slots == 0 then
		return
	end
	-- a slot the server already filled (the class kit's Q at level 2) names its ability instead of sending the hero to
	-- the Codex; read when the callout shows, after the loadout has replicated
	local function lineFor(slot: string): string
		local character = player.Character
		local id = character and character:GetAttribute("Ability_" .. slot)
		if typeof(id) == "string" and id ~= "" then
			local ok, defs = pcall(require, game:GetService("ReplicatedStorage").Shared.AbilityDefinitions)
			local def = ok and type(defs) == "table" and defs[id]
			local name = if type(def) == "table" and type(def.DisplayName) == "string" then def.DisplayName else nil
			if name then
				return `{SLOT_NAMES[slot]} SLOT UNLOCKED!<font size="15" color="#D2C8B4">  {name} is ready</font>`
			end
		end
		return `{SLOT_NAMES[slot]} SLOT UNLOCKED!<font size="15" color="#D2C8B4">  equip a{if SLOT_KINDS[slot] == "Ultimate" then "n" else ""} {SLOT_KINDS[slot]} in the Codex (K)</font>`
	end
	calloutToken += 1
	local token = calloutToken
	callout.Text = ""
	callout.TextTransparency = 1
	callout.TextStrokeTransparency = 1
	callout.Visible = true
	task.delay(0.7, function()
		if token ~= calloutToken then
			return
		end
		local lines = {}
		for _, slot in slots do
			table.insert(lines, lineFor(slot))
		end
		callout.Text = table.concat(lines, "\n")
		OnlineUi.Sound("boon_pickup")
		TweenService:Create(callout, TweenInfo.new(0.35), { TextTransparency = 0, TextStrokeTransparency = 0.35 }):Play()
		task.wait(3.6)
		if token ~= calloutToken then
			return
		end
		TweenService:Create(callout, TweenInfo.new(0.6), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		task.wait(0.65)
		if token == calloutToken then
			callout.Visible = false
		end
	end)
end

local function onLevelUp(data: any)
	local level = tonumber(data.Level)
	if not level then
		return
	end
	-- one LevelUp per level gained (ProgressionService loops), so the previous level is level - 1
	Fanfare.Column(player)
	slotCallout(level - 1, level)
end

local function watchOther(target: Player)
	if target == player then
		return
	end
	local last = target:GetAttribute("OnlineLevel")
	target:GetAttributeChangedSignal("OnlineLevel"):Connect(function()
		local now = target:GetAttribute("OnlineLevel")
		if typeof(now) == "number" and typeof(last) == "number" and now > last and target:GetAttribute("InWorld") == true then
			Fanfare.Column(target)
		end
		last = now
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

-- The deferred daily-reward offer (see the header).
local pendingLogin: any = nil
local function siblingModule(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function loginBlocked(): boolean
	local cutscene = siblingModule("Cutscene")
	if cutscene and type(cutscene.IsPlaying) == "function" and cutscene.IsPlaying() then
		return true
	end
	local dialog = siblingModule("DialogUi")
	if dialog and type(dialog.IsOpen) == "function" and dialog.IsOpen() then
		return true
	end
	-- (bot pass 2026-12-19) never mid-fight, dead, or in a dungeon / raid: combat (InCombat), a living hostile close by
	if player:GetAttribute("InCombat") == true or player:GetAttribute("InOnlineRun") or player:GetAttribute("InTrial") then
		return true
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") or (tonumber(character:GetAttribute("Health")) or 1) <= 0 then
		return true
	end
	do
		local trialsFolder = workspace:FindFirstChild("Trials")
		local mobsFolder = trialsFolder and trialsFolder:FindFirstChild("Mobs")
		for _, model in (if mobsFolder then mobsFolder:GetChildren() else {}) do
			local mobRoot = model:FindFirstChild("HumanoidRootPart")
			if mobRoot and mobRoot:IsA("BasePart") and (tonumber(model:GetAttribute("Health")) or 0) > 0
				and (mobRoot.Position - root.Position).Magnitude < (if model:GetAttribute("Boss") then 140 else 45) then
				return true
			end
		end
	end
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui and playerGui:FindFirstChild("OnlineQuestTips") then
		return true -- the new-player tips are showing
	end
	-- not over your own story boss fight (the Unlit Colossus): it waits until the boss is down
	local trials = workspace:FindFirstChild("Trials")
	local mobs = trials and trials:FindFirstChild("Mobs")
	for _, model in (if mobs then mobs:GetChildren() else {}) do
		if model:GetAttribute("StoryOwner") == player.UserId and (tonumber(model:GetAttribute("Health")) or 0) > 0 then
			return true
		end
	end
	local quests = OnlineClient.Get("Quests")
	local done = type(quests) == "table" and type(quests.Done) == "table" and #quests.Done or 0
	local character = OnlineClient.Get("Character")
	local level = type(character) == "table" and tonumber(character.Level) or 1
	return done == 0 and level < 3 -- a brand-new hero plays first
end

local loginWatcher = false
local function offerLoginWhenFree(data: any)
	pendingLogin = data
	if loginWatcher then
		return
	end
	loginWatcher = true
	task.spawn(function()
		while pendingLogin do
			if not OnlineClient.InWorld() then
				pendingLogin = nil
				break
			end
			if not loginBlocked() then
				local offer = pendingLogin
				pendingLogin = nil
				task.wait(1.5) -- a beat after whatever just closed
				if OnlineClient.InWorld() and not loginBlocked() then
					Fanfare.ShowLogin(offer)
				else
					pendingLogin = pendingLogin or offer
				end
			end
			task.wait(1)
		end
		loginWatcher = false
	end)
end

function Fanfare.Start()
	if started then
		return
	end
	started = true
	gui = OnlineUi.Gui("OnlineFanfare", 45)
	buildToast()
	buildLogin()
	buildCallout()
	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "AchievementUnlocked" and type(data) == "table" and data.Id then
			Fanfare.Queue("Achievement", data.Id)
		elseif kind == "MountGranted" and type(data) == "table" and data.Id then
			Fanfare.Queue("Mount", data.Id)
		elseif kind == "PetGranted" and type(data) == "table" and data.Id then
			Fanfare.Queue("Pet", data.Id)
		elseif kind == "DailyDone" and type(data) == "table" and data.Id then
			Fanfare.Queue("Daily", data.Id)
		elseif kind == "DailyReward" and type(data) == "table" then
			if data.Claimed or (login and login.Visible) then
				Fanfare.ShowLogin(data)
			elseif data.Claimable then
				offerLoginWhenFree(data)
			end
		elseif kind == "LevelUp" and type(data) == "table" then
			onLevelUp(data)
		elseif kind == "InWorld" and data ~= true then
			closeLogin()
		end
	end)
	for _, target in Players:GetPlayers() do
		watchOther(target)
	end
	Players.PlayerAdded:Connect(watchOther)
end

return Fanfare
