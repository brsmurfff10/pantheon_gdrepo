-- Trials how-to-play: short, non-blocking prompts through a player's first run until they finish (or skip) it once.
-- Steps, each advanced by actually doing it:
--   Move -> Aim -> Basic attack -> Abilities -> Dash -> Clear the room -> Claim the reward -> Pick an Aspect -> Door
-- The combat steps run during the first room; if the room clears first, it jumps to the reward. Prompts name the
-- player's real keys (Shared/Keybinds: the fixed slot keys, plus their Cancel Cast binding) and abilities, or the
-- touch controls when MobileControls is active (and pulse the control in question).
-- Done flag: the player attribute TrialsTutorialDone (ProgressService, saved with Trials progress); finishing or
-- skipping sends TrialAction("TutorialDone"), and a local copy stops it coming back this session even if the
-- server can't save it.
-- Studio: workspace:SetAttribute("DebugForceTutorial", true) shows it on every run regardless of the flag;
-- TutorialController.Reset() (client command bar) clears the flag here and on the server (Studio only).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local CombatTypes = require(Shared:WaitForChild("CombatTypes"))
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local Controllers = script.Parent.Parent
local UiKit = require(Controllers.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local AbilityController = require(Controllers:WaitForChild("AbilityController"))
local DashController = require(Controllers:WaitForChild("DashController"))
local AimController = require(Controllers:WaitForChild("AimController"))
local InputController = require(Controllers:WaitForChild("InputController"))

local Theme = UiKit.Theme
local TutorialController = {}

local player = Players.LocalPlayer
local DONE_ATTRIBUTE = "TrialsTutorialDone"
local FORCE_ATTRIBUTE = "DebugForceTutorial"
local KEY_COLOR = "#FFD278"
local STEPS = { "Move", "Aim", "Attack", "Abilities", "Dash", "Fight", "Reward", "Aspect", "Door" }
local STEP_INDEX: { [string]: number } = {}
for i, name in STEPS do
	STEP_INDEX[name] = i
end
local MOVE_TIME = 1.0 -- seconds of walking
local AIM_TURN = math.rad(150) -- total aim rotation
local ATTACKS = 3
local TOUCH_AIM_TIME = 5 -- touch aims itself: the aim tip just shows for a while
local AIM_TIMEOUT = 15

local started = false
local doneThisSession = false
local active = false
local step = 0
local stepAt = 0
local runId: string? = nil
local firstRoom: string? = nil
local boonsAtOffer = 0
local lastBoons = 0 -- our Aspect count in the latest RunState
local moved = 0
local turned = 0
local lastAim: Vector3? = nil
local attacks = 0
local usedSlots: { [string]: boolean } = {}
local advancing = false
local TrialAction: RemoteEvent? = nil

local screen: ScreenGui
local panel: Frame
local header: TextLabel
local body: TextLabel
local check: TextLabel

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function mobile(): boolean
	local module = Controllers:FindFirstChild("MobileControls")
	if module then
		local ok, controls = pcall(require, module)
		if ok and type(controls) == "table" and type(controls.IsActive) == "function" then
			return controls.IsActive() == true
		end
	end
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

local function highlight(targets: any)
	local module = Controllers:FindFirstChild("MobileControls")
	if module then
		local ok, controls = pcall(require, module)
		if ok and type(controls) == "table" and type(controls.Highlight) == "function" then
			pcall(controls.Highlight, targets)
		end
	end
end

local function key(text: string): string
	return string.format('<font color="%s"><b>[%s]</b></font>', KEY_COLOR, text)
end

local function escape(text: any): string
	return (string.gsub(tostring(text), "[<>&]", { ["<"] = "&lt;", [">"] = "&gt;", ["&"] = "&amp;" }))
end

local function loadout(): any
	local _, champion = AbilityController.GetLoadout()
	return champion
end

-- The ability in a slot of the local character (Shared/Loadout through AbilityController: a hero's loadout, else
-- the champion kit).
local function slotAbility(slot: string): string?
	return AbilityController.SlotAbilityId(slot)
end

local function abilityName(slot: string): string?
	local id = slotAbility(slot)
	local definition = id and AbilityDefinitions[id]
	return definition and escape(definition.DisplayName)
end

-- The champion's dash: Space if it moves the caster, else the first slot that does (nil if none).
local function dashSlot(): string?
	if not loadout() then
		return nil
	end
	for _, slot in { "Space", "R", "E", "Q", "Secondary" } do
		local id = slotAbility(slot)
		local definition = id and AbilityDefinitions[id]
		if definition and CombatTypes.MovementTargeting[definition.Targeting] then
			return slot
		end
	end
	return nil
end

-- The non-dash abilities (not the basic attack) the champion has, in key order.
local function abilitySlots(): { string }
	local list = {}
	local champion = loadout()
	local dash = dashSlot()
	for _, slot in { "Secondary", "Q", "E", "R", "Space" } do
		if slot ~= dash and champion and slotAbility(slot) then
			table.insert(list, slot)
		end
	end
	return list
end

local function isDone(): boolean
	if RunService:IsStudio() and workspace:GetAttribute(FORCE_ATTRIBUTE) == true then
		return false
	end
	-- a Pantheon Online dungeon run (a hero who already plays the world) never gets the Trials tutorial
	return doneThisSession or player:GetAttribute(DONE_ATTRIBUTE) == true or player:GetAttribute("InOnlineRun") == true
end

local function myBoonCount(data: any): number
	local boons = type(data) == "table" and type(data.Boons) == "table" and data.Boons[tostring(player.UserId)]
	if type(boons) ~= "table" then
		boons = type(data) == "table" and type(data.Boons) == "table" and data.Boons[player.UserId]
	end
	return if type(boons) == "table" then #boons else 0
end

local function send(action: string)
	if TrialAction then
		TrialAction:FireServer(action)
	end
end

----------------------------------------------------------------------------------------------------
-- Text
----------------------------------------------------------------------------------------------------

local function stepText(name: string): string
	local touch = mobile()
	if name == "Move" then
		return if touch then "Drag on the <b>left side</b> of the screen to move." else string.format("Move with %s", key(Keybinds.MoveLabel))
	elseif name == "Aim" then
		return if touch
			then "Your attacks <b>aim themselves</b> at the nearest enemy. Drag a button to aim it yourself."
			else "Aim with the <b>mouse</b>: your champion faces the cursor."
	elseif name == "Attack" then
		local attack = abilityName("Primary") or "Basic attack"
		return if touch
			then string.format("Tap the <b>big button</b> to attack (%s). Hold it to keep attacking.", attack)
			else string.format("%s  %s: attack! Hold to keep attacking.", key(Keybinds.SlotLabel("Primary")), attack)
	elseif name == "Abilities" then
		if touch then
			return "Use your <b>ability buttons</b>. Drag to aim, release to cast; drag back to the centre to cancel."
		end
		local parts = {}
		for _, slot in abilitySlots() do
			table.insert(parts, string.format("%s %s", key(Keybinds.SlotLabel(slot)), abilityName(slot) or slot))
		end
		return string.format("Use your abilities:   %s\n%s cancels a cast before it fires.", table.concat(parts, "    "), key(Keybinds.ActionLabel(player, "CancelCast")))
	elseif name == "Dash" then
		local slot = dashSlot() or "Space"
		local dash = abilityName(slot) or "Dash"
		return if touch
			then string.format("Tap <b>DASH</b> (%s) to get out of danger. It goes the way you move.", dash)
			else string.format("%s  %s: dash out of danger.", key(Keybinds.SlotLabel(slot)), dash)
	elseif name == "Fight" then
		return "Defeat <b>every enemy</b> to clear the room. Red floor marks show where attacks will land: step out!"
	elseif name == "Reward" then
		return "Room cleared! Walk over the <b>glowing reward</b> to claim it."
	elseif name == "Aspect" then
		return string.format("%s an <b>Aspect</b>: an upgrade that lasts for the whole run.", if touch then "Tap" else "Pick")
	elseif name == "Door" then
		return "Step into a <b>door</b> to go on. Its icon shows the next room's reward."
	end
	return ""
end

local function highlightFor(name: string): any
	if name == "Move" then
		return "Move"
	elseif name == "Attack" or name == "Aim" then
		return "Primary"
	elseif name == "Abilities" then
		return abilitySlots()
	elseif name == "Dash" then
		return dashSlot()
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- UI
----------------------------------------------------------------------------------------------------

local function build()
	screen = UiKit.Create("ScreenGui", {
		Name = "TrialsTutorial",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 6, -- over the HUD and touch controls, under the Trials screens (offers, shop: 7+)
		Enabled = false,
		Parent = player:WaitForChild("PlayerGui"),
	})
	panel = UiKit.Panel({
		Name = "Prompt",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.13, 0),
		Size = UDim2.fromOffset(560, 92),
		Parent = screen,
	})
	UiKit.AutoScale(panel, 820)
	header = UiKit.Label({
		Position = UDim2.fromOffset(18, 10),
		Size = UDim2.new(1, -140, 0, 16),
		Text = "HOW TO PLAY",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = Theme.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	body = UiKit.Label({
		Position = UDim2.fromOffset(18, 30),
		Size = UDim2.new(1, -140, 1, -38),
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 17,
		RichText = true,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = panel,
	})
	check = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -104, 0.5, 0),
		Size = UDim2.fromOffset(64, 36),
		Text = "NICE!",
		Font = Enum.Font.GothamBlack,
		TextSize = 18,
		TextColor3 = Theme.Good,
		TextTransparency = 1,
		Parent = panel,
	})
	-- big enough for a thumb (48 px) once scaled on a phone
	UiKit.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.5, 0),
		Size = UDim2.fromOffset(84, 56),
		Text = "SKIP",
		TextSize = 16,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Subtext,
		Parent = panel,
	}, function()
		TutorialController.Finish(true)
	end)
end

local function show(name: string)
	if player:GetAttribute("Pref_TutorialTips") == false then -- settings window: Tutorial Tips off
		return
	end
	header.Text = string.format("HOW TO PLAY  ·  %d / %d", STEP_INDEX[name] or 0, #STEPS)
	body.Text = stepText(name)
	check.TextTransparency = 1
	highlight(highlightFor(name))
	if not screen.Enabled then
		screen.Enabled = true
		panel.Position = UDim2.new(0.5, 0, 0.13, -20)
		TweenService:Create(panel, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.5, 0, 0.13, 0),
		}):Play()
	end
end

local function hide()
	screen.Enabled = false
	highlight(nil)
end

----------------------------------------------------------------------------------------------------
-- Steps
----------------------------------------------------------------------------------------------------

local function setStep(index: number)
	-- the dash step is skipped for champions without a dash
	if STEPS[index] == "Dash" and not dashSlot() then
		index += 1
	end
	step = index
	stepAt = os.clock()
	moved = 0
	turned = 0
	lastAim = nil
	attacks = 0
	table.clear(usedSlots)
	advancing = false
	local name = STEPS[index]
	if name then
		show(name)
	end
end

-- Ticks the step off, then moves on (a short beat so the player sees it worked).
local function complete(fromStep: number)
	if not active or advancing or step ~= fromStep then
		return
	end
	advancing = true
	check.TextTransparency = 0
	task.delay(0.7, function()
		if active and step == fromStep then
			setStep(fromStep + 1)
		end
	end)
end

-- World events jump ahead (the room cleared before the player tried everything, an offer arrived...).
local function jumpTo(name: string)
	local index = STEP_INDEX[name]
	if active and index and index > step then
		setStep(index)
	end
end

local function stop()
	active = false
	step = 0
	runId = nil
	hide()
end

function TutorialController.Finish(skipped: boolean?)
	local wasActive = active
	doneThisSession = true
	send("TutorialDone")
	stop()
	if wasActive and not skipped then
		-- one last word, then gone
		screen.Enabled = true
		header.Text = "HOW TO PLAY"
		body.Text = "<b>You're ready.</b> Clear the rooms, stack Aspects, and beat the warden at the end. Good luck!"
		check.TextTransparency = 0
		task.delay(4, function()
			if not active then
				hide()
			end
		end)
	end
end

local function begin(data: any)
	active = true
	firstRoom = tostring(data.RoomIndex)
	boonsAtOffer = myBoonCount(data)
	setStep(1)
end

local function onHeartbeat(dt: number)
	if not active or advancing then
		return
	end
	local name = STEPS[step]
	local character = player.Character
	if not character or (tonumber(character:GetAttribute("Health")) or 0) <= 0 then
		return
	end
	if name == "Move" then
		if InputController.GetMoveVector().Magnitude > 0.1 then
			moved += dt
			if moved >= MOVE_TIME then
				complete(step)
			end
		end
	elseif name == "Aim" then
		local aim = AimController.GetAimDirection()
		if lastAim then
			local dot = math.clamp(lastAim:Dot(aim), -1, 1)
			turned += math.acos(dot)
		end
		lastAim = aim
		local waited = os.clock() - stepAt
		if turned >= AIM_TURN or waited >= AIM_TIMEOUT or (mobile() and waited >= TOUCH_AIM_TIME) then
			complete(step)
		end
	end
end

-- An ability went on cooldown locally (AbilityController predicts on every cast it sends).
local function onCooldown(slot: string)
	if not active or advancing then
		return
	end
	local remaining = AbilityController.GetCooldown(slot)
	local available, maxCharges = AbilityController.GetCharges(slot)
	if remaining <= 0.02 and not (available and available < maxCharges) then
		return -- a reset or a refund, not a cast
	end
	local name = STEPS[step]
	if name == "Attack" and slot == "Primary" then
		attacks += 1
		if attacks >= ATTACKS then
			complete(step)
		end
	elseif name == "Abilities" and slot ~= "Primary" and slot ~= dashSlot() then
		usedSlots[slot] = true
		local count = 0
		for _ in usedSlots do
			count += 1
		end
		if count >= math.min(2, #abilitySlots()) then
			complete(step)
		end
	elseif name == "Dash" and slot == dashSlot() then
		complete(step)
	end
end

local function onRunState(data: any)
	if type(data) ~= "table" then
		return
	end
	local id = tostring(data.RunId)
	lastBoons = myBoonCount(data)
	if data.Phase == "Ended" then
		if active and runId == id then
			stop()
		end
		return
	end
	if runId ~= id then
		-- a new run: the tutorial starts only in its first room
		if active then
			stop()
		end
		runId = id
		local roomIndex = tonumber(data.RoomIndex) or 0
		if not isDone() and roomIndex <= 1 then
			begin(data)
		end
		return
	end
	if not active then
		return
	end
	if tostring(data.RoomIndex) ~= firstRoom then
		-- through a door: done
		TutorialController.Finish(false)
		return
	end
	if data.Phase == "Cleared" or data.Phase == "Choosing" then
		jumpTo("Reward")
	end
	local name = STEPS[step]
	if name == "Aspect" and myBoonCount(data) > boonsAtOffer then
		complete(step)
	end
end

local function onEvent(kind: string, data: any)
	if kind == "RunState" then
		onRunState(data)
	elseif not active then
		return
	elseif kind == "Reward" and not (type(data) == "table" and data.Drop) then
		-- the room reward; obols dropped by mobs mid-fight come as Reward with Drop = true
		jumpTo("Reward")
	elseif kind == "BoonOffer" then
		local index = STEP_INDEX.Aspect
		if step <= index then
			boonsAtOffer = lastBoons
			setStep(index)
		end
	elseif kind == "RunEnd" or kind == "LeftRun" or kind == "RunClosed" then
		stop()
	end
end

----------------------------------------------------------------------------------------------------
-- Public
----------------------------------------------------------------------------------------------------

function TutorialController.IsActive(): boolean
	return active
end

-- Studio: forget the tutorial was done (here and, in Studio, on the server) so the next run shows it again.
function TutorialController.Reset()
	doneThisSession = false
	send("ResetTutorial")
	print("[Tutorial] reset; it will show on your next Trials run")
end

function TutorialController.Start()
	if started then
		return
	end
	started = true
	build()
	AbilityController.CooldownChanged:Connect(function(slot)
		local ok, err = pcall(onCooldown, slot)
		if not ok then
			warn("[Tutorial] " .. tostring(err))
		end
	end)
	-- dashes with charges may have no cooldown to see, so the dash itself counts too
	DashController.Started:Connect(function()
		if active and not advancing and STEPS[step] == "Dash" then
			complete(step)
		end
	end)
	RunService.Heartbeat:Connect(function(dt)
		local ok, err = pcall(onHeartbeat, dt)
		if not ok then
			warn("[Tutorial] " .. tostring(err))
			stop()
		end
	end)
	player.CharacterAdded:Connect(function()
		if active then
			local name = STEPS[step]
			if name then
				show(name) -- refresh the ability names (the champion's body arrives with the character)
			end
		end
	end)
	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes", 30)
		local event = remotes and remotes:WaitForChild("TrialEvent", 30)
		local action = remotes and remotes:WaitForChild("TrialAction", 30)
		if action and action:IsA("RemoteEvent") then
			TrialAction = action
		end
		if not (event and event:IsA("RemoteEvent")) then
			warn("[Tutorial] TrialEvent not found; the how-to-play is off")
			return
		end
		event.OnClientEvent:Connect(function(kind, data)
			local ok, err = pcall(onEvent, kind, data)
			if not ok then
				warn("[Tutorial] error handling " .. tostring(kind) .. ": " .. tostring(err))
			end
		end)
	end)
end

return TutorialController
