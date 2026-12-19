-- Maps input to ability slots and sends requests to the server.
-- The client predicts cooldowns and blocking states so input feels immediate and is not spammed;
-- the server's Cooldown / AbilityRejected events are authoritative and overwrite the prediction.
-- Late aim: when a cast with a CastTime finishes locally, the current cursor point is sent as an
-- AbilityRelease and the server fires in that direction. Dashes aim at the cursor on press, unless
-- they have a CastTime: then the dash starts with the release, toward the cursor at that moment.
-- The Cancel Cast key (rebindable, default 2) abandons a cast still winding up; the server refunds
-- its cooldown.
-- Toggle abilities take two presses: the first starts the server's shuffle (no cooldown), the second
-- sends the option this client sees lit. AimOnHold abilities aim while their key is held (AimStarted /
-- AimEnded drive the floor preview) and cast when it is released; a shuffle shows the same preview.
-- Combo abilities: the step is tracked here as on the server, so a step that dashes is predicted; the
-- step is sent with the request (the server takes it on a close call at the combo window's edge).
-- EndOnRecast abilities (Burrow, a Bulwark ring) open a RecastWindow while they last: pressing the slot
-- again ends them, even while Burrowed. Channels show as a cast for their whole length.
-- Hold-to-charge abilities (definition.Javelin: Skadi's Frost Javelin) send ChargeStart on the press and
-- the AbilityRequest on the release; held Primary does not auto-repeat them.
-- Touch (MobileControls): TouchPress / TouchRelease stand in for a key's press and release. The basic attack
-- fires on the press and repeats while held, like the mouse button; other abilities aim while the finger is
-- down and cast on the release (or not, when the drag was cancelled), like AimOnHold keys.
-- Click-to-move (Online/ClickToMove) claims the left mouse button through SetMouseClaim while the player's
-- ControlScheme is "Click": a claimed press is not the Primary here (ClickToMove moves, or casts Primary itself
-- through TryCast at a clicked enemy). Without a claim, input is exactly as before.
-- Loadouts (ONLINE.md "Overhaul: the Godforged"): the ability in a slot is Shared/Loadout's answer for the local
-- character (its Ability_<Slot> attribute, else the champion kit), so arena / VS AI / Trials, which never set the
-- attributes, are unchanged. An Ability_<Slot> attribute that is "" means the slot is still locked by level: nothing
-- casts from it. SetSuppressed(key, true) (the Online ability screen while it is open) keeps keys from casting.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local Loadout = require(Shared:WaitForChild("Loadout"))
local CombatTypes = require(Shared:WaitForChild("CombatTypes"))
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local Signal = require(Shared.Util:WaitForChild("Signal"))
local AimController = require(script.Parent.AimController)
local InputController = require(script.Parent.InputController)
local DashController = require(script.Parent.DashController)
local MovementController = require(script.Parent.MovementController)
local MenuController = require(script.Parent.MenuController)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local AbilityRequest = Remotes:WaitForChild("AbilityRequest")
-- ChargeStart is created by the server port alongside Skadi; looked up lazily so the client never waits on it.
local function chargeStartRemote(): RemoteEvent?
	return Remotes:FindFirstChild("ChargeStart") :: RemoteEvent?
end
local AbilityRelease = Remotes:WaitForChild("AbilityRelease")
local CancelCastRemote = Remotes:WaitForChild("CancelCast")
local CombatEvent = Remotes:WaitForChild("CombatEvent")

local AbilityController = {}
AbilityController.CooldownChanged = Signal.new() -- (slot)
AbilityController.Rejected = Signal.new() -- (slot, reason)
AbilityController.AimStarted = Signal.new() -- (slot, definition)
AbilityController.AimEnded = Signal.new() -- (slot)
AbilityController.CastCommitted = Signal.new() -- (slot, definition, aimPoint, castTime): a cast was sent (AbilityPreview)

-- The key slots are rebindable (Shared/Keybinds actions AbilityQ / AbilityE / AbilityR / AbilitySpace).
local KEY_SLOTS = { "Q", "E", "R", "Space" }

-- The ability slot an input casts, or nil.
local function slotForInput(input: InputObject): string?
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		return "Primary"
	elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
		return "Secondary"
	end
	if input.UserInputType == Enum.UserInputType.Keyboard then
		for _, slot in KEY_SLOTS do
			if Keybinds.Matches(Players.LocalPlayer, Keybinds.SlotActions[slot], input.KeyCode) then
				return slot
			end
		end
	end
	return nil
end

-- Set by ClickToMove: true when it takes this left-button press (Click control scheme).
local mouseClaim: (() -> boolean)? = nil
function AbilityController.SetMouseClaim(claim: (() -> boolean)?)
	mouseClaim = claim
end

local function mouseClaimed(input: InputObject): boolean
	if not mouseClaim or input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return false
	end
	local ok, claimed = pcall(mouseClaim :: () -> boolean)
	return ok and claimed == true
end

local player = Players.LocalPlayer
local readyAt: { [string]: number } = {}
local durations: { [string]: number } = {}
local chargesFullAt: { [string]: number } = {} -- charged slots: when every charge is back (see CooldownService)
local recastEndsAt: { [string]: number } = {} -- Recast slots: usable again (returning) until then
local castEndsAt = 0 -- the cast and any channel after it (for the cast bar and blocking)
local castStartedAt = 0
local releaseAt = 0 -- when the cast itself ends and its release is sent
local castAbilityId: string? = nil
local castSlot: string? = nil -- slot awaiting its release, cleared once sent or cancelled
local castDash: any = nil -- a dash with a CastTime, started locally with its release
local endLift: (() -> ())? = nil -- lands an Airborne cast's lift early (cancelled)
local primaryHeld = false
local chargingSlot: string? = nil -- a hold-to-charge key being held (Javelin abilities)
local chargeStartedAt = 0
-- Toggle shuffles of ours: StartedAt (server time) once the server confirms, nil while waiting.
local toggles: { [string]: { StartedAt: number?, Interval: number } } = {}
local aimingSlot: string? = nil -- an AimOnHold key being held
local touchSlot: string? = nil -- an ability held on its touch button, cast on release (MobileControls)
local touchPreview = false -- whether that hold fired AimStarted (so it owes an AimEnded)
-- Our own combo position per ability (mirrors AbilityService.comboStep, PrimeCombo included).
local combos: { [string]: { Step: number, LastAt: number, PrimedUntil: number? } } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

local function statusActive(character: Model, status: string): boolean
	local endsAt = character:GetAttribute("Status_" .. status)
	return typeof(endsAt) == "number" and endsAt > now()
end

-- A Burrow ending (recast or run out): stand still at once for its SurfaceTime, where the eruption will be.
local function holdForSurfacing(definition)
	local surfaceTime = definition and definition.Burrow and definition.Burrow.SurfaceTime
	if surfaceTime and surfaceTime > 0 then
		MovementController.Hold(surfaceTime)
	end
end

-- Returns the local character and its champion definition, if any.
function AbilityController.GetLoadout(): (Model?, any)
	local character = player.Character
	if not character then
		return nil, nil
	end
	return character, ChampionDefinitions[character:GetAttribute("ChampionId")]
end

-- Whether the local character's slot is locked (an Online hero below the slot's unlock level: attribute "").
function AbilityController.IsSlotLocked(slot: string): boolean
	local character = player.Character
	return character ~= nil and character:GetAttribute(Loadout.Attribute(slot)) == ""
end

-- The ability id in the local character's slot (nil when empty or locked).
function AbilityController.SlotAbilityId(slot: string): string?
	local character = player.Character
	if not character or AbilityController.IsSlotLocked(slot) then
		return nil
	end
	return Loadout.AbilityId(character, slot)
end

-- The definition of the ability in the local character's slot (nil when empty or locked).
function AbilityController.SlotDefinition(slot: string): any
	local abilityId = AbilityController.SlotAbilityId(slot)
	return abilityId and AbilityDefinitions[abilityId]
end

-- Screens that take the keyboard (the Online ability screen) switch casting off while they are open.
local suppressed: { [string]: boolean } = {}
function AbilityController.SetSuppressed(key: string, on: boolean)
	suppressed[key] = if on then true else nil
end

local function isSuppressed(): boolean
	return next(suppressed) ~= nil
end
-- Whether gameplay input is blocked (cutscenes, photo mode...): Online/GamepadControls checks it before a cast.
AbilityController.IsSuppressed = isSuppressed

-- Ability id, elapsed fraction (0..1) and total duration of the local cast in progress, if any.
function AbilityController.GetCast(): (string?, number, number)
	local duration = castEndsAt - castStartedAt
	if not castAbilityId or duration <= 0 or now() >= castEndsAt then
		return nil, 0, 0
	end
	return castAbilityId, math.clamp((now() - castStartedAt) / duration, 0, 1), duration
end

-- Reason the slot cannot be used right now because of crowd control, or nil.
function AbilityController.GetBlockReason(slot: string): string?
	local character = player.Character
	local abilityId = AbilityController.SlotAbilityId(slot)
	if not character or not abilityId then
		return nil
	end
	if statusActive(character, "Preparing") then
		return "Preparing"
	end
	if statusActive(character, "Stunned") then
		return "Stunned"
	end
	if statusActive(character, "Petrified") then
		return "Petrified"
	end
	if statusActive(character, "Gilded") then
		return "Gilded"
	end
	if statusActive(character, "Charmed") then
		return "Charmed"
	end
	if slot ~= "Primary" and statusActive(character, "Silenced") then
		return "Silenced"
	end
	if CombatTypes.MovementTargeting[AbilityDefinitions[abilityId].Targeting] and statusActive(character, "Rooted") then
		return "Rooted"
	end
	if CombatTypes.MovementTargeting[AbilityDefinitions[abilityId].Targeting] and statusActive(character, "Planted") then
		return "Planted"
	end
	-- Tamamo's Nine Tails: not enough tails (attr Tails) for an ability that costs some; the server
	-- would refuse it (TamamoLogic.can_pay)
	local cost = AbilityDefinitions[abilityId].Tails
	if typeof(cost) == "number" and cost > 0 then
		local tails = character:GetAttribute("Tails")
		-- only a body with Nine Tails (a Tamamo Vessel) pays tails; other Vessels borrowing the ability don't
		if typeof(tails) == "number" and tails < cost then
			return "NoTails"
		end
	end
	return nil
end

-- Whether the slot's recast window is open (the HUD strokes it gold).
function AbilityController.IsRecastOpen(slot: string): boolean
	return (recastEndsAt[slot] or 0) > now()
end

-- The slot being held to charge and when the charge started (nil when none).
function AbilityController.GetCharge(): (string?, number)
	return chargingSlot, chargeStartedAt
end

local function slotDefinition(slot: string)
	return AbilityController.SlotDefinition(slot)
end

-- Charged slots: charges available now, the maximum, and seconds until the next one returns (0
-- when full). nil for slots without charges.
function AbilityController.GetCharges(slot: string): (number?, number, number)
	local definition = slotDefinition(slot)
	local charges = definition and definition.Charges
	if not charges then
		return nil, 0, 0
	end
	local pending = math.max((chargesFullAt[slot] or 0) - now(), 0)
	local missing = math.ceil(pending / charges.Recharge - 1e-6)
	local nextIn = if missing > 0 then pending - (missing - 1) * charges.Recharge else 0
	return charges.Count - missing, charges.Count, nextIn
end

-- Remaining seconds and total duration of the slot's cooldown. A charged slot with no charges
-- left reports the wait for its next charge.
function AbilityController.GetCooldown(slot: string): (number, number)
	if (recastEndsAt[slot] or 0) > now() then
		return 0, durations[slot] or 0 -- the recast is ready
	end
	local gap = math.max((readyAt[slot] or 0) - now(), 0)
	local available, _, nextIn = AbilityController.GetCharges(slot)
	if available and available <= 0 and nextIn > gap then
		return nextIn, slotDefinition(slot).Charges.Recharge
	end
	return gap, durations[slot] or 0
end

-- Advances our combo for this ability and returns the step's definition (base fields overridden by
-- the step) and its number.
local function nextComboStep(abilityId: string, definition)
	local combo = definition.Combo
	local t = now()
	local state = combos[abilityId]
	local step = 1
	local waiting = state and (t - state.LastAt <= combo.Window or (state.PrimedUntil ~= nil and t <= state.PrimedUntil))
	if state and waiting and state.Step < #combo.Steps then
		step = state.Step + 1
	end
	combos[abilityId] = { Step = step, LastAt = t }
	local variant = table.clone(definition)
	for key, value in combo.Steps[step] do
		variant[key] = value
	end
	return variant, step
end

local function currentAimPoint(root: BasePart): Vector3
	return AimController.GetAimPoint() or (root.Position + AimController.GetAimDirection() * 10)
end

-- Sends the release for the cast in progress once its local cast time has elapsed.
local function updateRelease()
	if not castSlot or now() < releaseAt then
		return
	end
	local slot = castSlot
	local dash = castDash
	castSlot = nil
	castDash = nil
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		local aimPoint = currentAimPoint(root)
		AbilityRelease:FireServer(slot, aimPoint)
		if dash then
			DashController.Execute(dash, AimController.GetAimDirection(), aimPoint)
		end
	end
end

-- Airborne casts: the body goes straight up on the spot and comes down after `duration` seconds,
-- peaking at `height` studs. A lifting force lightens it so the hop takes exactly that long.
local function lift(root: BasePart, height: number, duration: number)
	local gravity = 8 * height / (duration * duration)
	root.AssemblyLinearVelocity = Vector3.new(0, gravity * duration / 2, 0)
	local attachment = Instance.new("Attachment")
	attachment.Name = "LiftAttachment"
	attachment.Parent = root
	local force = Instance.new("VectorForce")
	force.Name = "AirborneLift"
	force.Attachment0 = attachment
	force.RelativeTo = Enum.ActuatorRelativeTo.World
	force.ApplyAtCenterOfMass = true
	force.Force = Vector3.new(0, root.AssemblyMass * (workspace.Gravity - gravity), 0)
	force.Parent = root
	local done = false
	local function land()
		if not done then
			done = true
			force:Destroy()
			attachment:Destroy()
		end
	end
	endLift = land
	task.delay(duration, land)
end

function AbilityController.TryCast(slot: string): boolean
	local character = player.Character
	local abilityId = AbilityController.SlotAbilityId(slot)
	if not character or not abilityId then
		return false
	end
	local definition = AbilityDefinitions[abilityId]
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root or (character:GetAttribute("Health") or 0) <= 0 then
		return false
	end

	if AbilityController.GetBlockReason(slot)
		or castEndsAt > now()
		or statusActive(character, "Casting")
		or DashController.IsActive()
		or statusActive(character, "Dashing")
		or statusActive(character, "Countering")
		or statusActive(character, "Phased")
		or (statusActive(character, "Burrowed") and (recastEndsAt[slot] or 0) <= now())
	then
		return false
	end
	-- A Recast: the server moves the character back, so there is nothing to predict.
	if (recastEndsAt[slot] or 0) > now() then
		recastEndsAt[slot] = 0
		holdForSurfacing(definition)
		AbilityRequest:FireServer(slot, currentAimPoint(root))
		AbilityController.CooldownChanged:Fire(slot)
		return true
	end
	if (readyAt[slot] or 0) > now() then
		return false
	end
	local available = AbilityController.GetCharges(slot)
	if available and available <= 0 then
		return false
	end
	local comboStep: number? = nil
	if definition.Combo then
		definition, comboStep = nextComboStep(abilityId, definition)
	end

	local aimPoint = currentAimPoint(root)
	local aimDirection = AimController.GetAimDirection()
	local toggle = definition.Toggle
	if toggle then
		local active = toggles[slot]
		if not active then
			-- first press: the server starts the shuffle (and says when, by ToggleStarted)
			toggles[slot] = { StartedAt = nil, Interval = toggle.Interval }
			AbilityRequest:FireServer(slot, aimPoint)
			return true
		end
		if not active.StartedAt then
			return false
		end
		local pick = math.floor((now() - active.StartedAt) / active.Interval) % toggle.Options + 1
		toggles[slot] = nil
		AbilityController.AimEnded:Fire(slot)
		readyAt[slot] = now() + definition.Cooldown
		durations[slot] = definition.Cooldown
		AbilityRequest:FireServer(slot, aimPoint, pick)
		AbilityController.CooldownChanged:Fire(slot)
		AbilityController.CastCommitted:Fire(slot, definition, aimPoint, 0)
		return true
	end
	-- AimWithMovement: along the held movement keys, at full reach, when any are held.
	if definition.AimWithMovement then
		local move = InputController.GetMoveVector()
		if move.Magnitude > 0.1 then
			aimDirection = Vector3.new(move.X, 0, move.Z).Unit
			local reach = if definition.Dash then definition.Dash.Distance else definition.Range or 10
			aimPoint = root.Position + aimDirection * reach
		end
	end
	readyAt[slot] = now() + definition.Cooldown
	durations[slot] = definition.Cooldown
	if definition.Charges then
		chargesFullAt[slot] = math.max(chargesFullAt[slot] or 0, now()) + definition.Charges.Recharge
	end
	castStartedAt = now()
	local channel = definition.Channel
	releaseAt = castStartedAt + definition.CastTime
	castEndsAt = releaseAt + (if channel then (channel.Count - 1) * channel.Interval else 0)
	castAbilityId = abilityId
	castSlot = if definition.CastTime > 0 then slot else nil
	-- where we stand now (melee cones strike from here: the server's copy of us trails by our latency)
	AbilityRequest:FireServer(slot, aimPoint, comboStep, root.Position)
	AbilityController.CooldownChanged:Fire(slot)
	AbilityController.CastCommitted:Fire(slot, definition, aimPoint, definition.CastTime)
	local prime = definition.PrimeCombo
	if prime then
		for _, id in Loadout.All(character) do
			if AbilityDefinitions[id] and AbilityDefinitions[id].Combo then
				combos[id] = { Step = prime.Step - 1, LastAt = now(), PrimedUntil = now() + prime.Window }
			end
		end
	end
	if definition.Airborne then
		lift(root, definition.Airborne.Height, definition.CastTime)
	end

	if CombatTypes.MovementTargeting[definition.Targeting] then
		if definition.CastTime > 0 then
			castDash = definition
		else
			DashController.Execute(definition, aimDirection, aimPoint)
		end
	end
	return true
end

local function onCombatEvent(kind: string, data)
	if kind == "ToggleStarted" and data.Caster == player.Character then
		toggles[data.Slot] = { StartedAt = data.StartedAt, Interval = data.Interval }
		local definition = AbilityController.SlotDefinition(data.Slot)
		if definition then
			AbilityController.AimStarted:Fire(data.Slot, definition)
		end
		return
	elseif kind == "ToggleEnded" and data.Caster == player.Character then
		if data.Reason ~= "Used" then
			toggles[data.Slot] = nil
			AbilityController.AimEnded:Fire(data.Slot)
		end
		return
	end
	if kind == "Cooldown" then
		readyAt[data.Slot] = data.EndsAt
		durations[data.Slot] = data.Duration
		AbilityController.CooldownChanged:Fire(data.Slot)
	elseif kind == "Charges" then
		chargesFullAt[data.Slot] = data.FullAt
		AbilityController.CooldownChanged:Fire(data.Slot)
	elseif kind == "RecastWindow" then
		recastEndsAt[data.Slot] = data.EndsAt
		AbilityController.CooldownChanged:Fire(data.Slot)
		local definition = AbilityController.SlotDefinition(data.Slot)
		if data.EndsAt > 0 and definition and definition.Burrow then
			-- running out: stop on our own clock rather than when the server's root arrives
			task.delay(math.max(data.EndsAt - now(), 0), function()
				if recastEndsAt[data.Slot] == data.EndsAt then
					holdForSurfacing(definition)
				end
			end)
		end
	elseif kind == "AbilityRejected" then
		if toggles[data.Slot] and not toggles[data.Slot].StartedAt then
			toggles[data.Slot] = nil
		end
		readyAt[data.Slot] = data.ReadyAt
		chargesFullAt[data.Slot] = data.ChargesFullAt
		castEndsAt = 0
		castAbilityId = nil
		castSlot = nil
		castDash = nil
		AbilityController.CooldownChanged:Fire(data.Slot)
		AbilityController.Rejected:Fire(data.Slot, data.Reason)
	elseif kind == "Interrupted" and data.Target == player.Character then
		castEndsAt = 0
		castAbilityId = nil
		castSlot = nil
		castDash = nil
	elseif kind == "CooldownsReset" then
		table.clear(readyAt)
		table.clear(chargesFullAt)
		table.clear(recastEndsAt)
		castEndsAt = 0
		castAbilityId = nil
		castSlot = nil
		castDash = nil
		for _, slot in CombatTypes.Slots do
			AbilityController.CooldownChanged:Fire(slot)
		end
	end
end

-- Abandons the cast being wound up, or ends a counter stance early. Returns whether there was
-- anything to cancel.
function AbilityController.CancelCast(): boolean
	local character = player.Character
	if character and statusActive(character, "Countering") then
		CancelCastRemote:FireServer()
		return true
	end
	for _, active in toggles do
		if active.StartedAt then
			CancelCastRemote:FireServer() -- ends the shuffle (ToggleEnded clears it here)
			return true
		end
	end
	if not castSlot or now() >= releaseAt then
		return false
	end
	local definition = castAbilityId and AbilityDefinitions[castAbilityId]
	if definition and definition.Cancellable == false then
		return false
	end
	CancelCastRemote:FireServer()
	castEndsAt = 0
	castAbilityId = nil
	castSlot = nil
	castDash = nil
	if endLift then
		endLift()
		endLift = nil
	end
	return true
end

-- Hold-to-charge press (Javelin abilities): starts the charge on the server if the slot could fire now.
local function startCharge(slot: string)
	local character = player.Character
	if character and not chargingSlot and (readyAt[slot] or 0) <= now()
		and not AbilityController.GetBlockReason(slot) and castEndsAt <= now() and not DashController.IsActive()
	then
		chargingSlot = slot
		chargeStartedAt = now()
		-- (without the remote yet, the release still fires an uncharged throw)
		local remote = chargeStartRemote()
		if remote then
			remote:FireServer(slot)
		end
	end
end

-- AimOnHold press: aim while held (if it could be cast now), cast on release.
local function startAimHold(slot: string, definition)
	local character = player.Character
	if character and not aimingSlot and (readyAt[slot] or 0) <= now() and not AbilityController.GetBlockReason(slot) then
		aimingSlot = slot
		AbilityController.AimStarted:Fire(slot, definition)
	end
end

-- Touch press of a slot's button (MobileControls). The caller refreshes the aim first.
function AbilityController.TouchPress(slot: string)
	local definition = slotDefinition(slot)
	if not definition then
		return
	end
	if definition.Javelin then
		startCharge(slot)
	elseif definition.AimOnHold then
		startAimHold(slot, definition)
	elseif slot == "Primary" then
		-- fires now and keeps firing while held (the render step below), like the mouse button
		primaryHeld = true
		AbilityController.TryCast(slot)
	else
		if touchSlot and touchSlot ~= slot and touchPreview then
			AbilityController.AimEnded:Fire(touchSlot)
		end
		touchSlot = slot
		touchPreview = false
		-- the floor preview of a ground area or leap while the finger aims (other shapes draw nothing);
		-- toggles own their preview (ToggleStarted / ToggleEnded)
		if not definition.Toggle and (readyAt[slot] or 0) <= now() and not AbilityController.GetBlockReason(slot) then
			touchPreview = true
			AbilityController.AimStarted:Fire(slot, definition)
		end
	end
end

-- Touch release of a slot's button. `cancelled`: the finger was dragged back to the button's centre, so
-- nothing is cast (a charge still throws: the server has no way to abandon one).
function AbilityController.TouchRelease(slot: string, cancelled: boolean?)
	if slot == chargingSlot then
		chargingSlot = nil
		AbilityController.TryCast(slot)
		return
	end
	if slot == aimingSlot then
		aimingSlot = nil
		AbilityController.AimEnded:Fire(slot)
		if not cancelled then
			AbilityController.TryCast(slot)
		end
		return
	end
	if slot == "Primary" then
		primaryHeld = false
		return
	end
	if slot == touchSlot then
		touchSlot = nil
		if touchPreview then
			touchPreview = false
			AbilityController.AimEnded:Fire(slot)
		end
		if not cancelled then
			AbilityController.TryCast(slot)
		end
	end
end

function AbilityController.Start()
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or MenuController.IsCapturingInput(input) or isSuppressed() then
			return
		end
		if input.KeyCode == Keybinds.Get(player, "CancelCast") then
			AbilityController.CancelCast()
			return
		end
		if mouseClaimed(input) then
			return
		end
		local slot = slotForInput(input)
		if slot == "Primary" then
			primaryHeld = true
		end
		if slot then
			local definition = slotDefinition(slot)
			if definition and definition.Javelin then
				-- hold to charge: the press starts the charge on the server, the release fires
				startCharge(slot)
				return
			end
			if definition and definition.AimOnHold then
				startAimHold(slot, definition)
				return
			end
			AbilityController.TryCast(slot)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		local slot = slotForInput(input)
		if slot == "Primary" then
			primaryHeld = false
		end
		if slot and slot == chargingSlot then
			chargingSlot = nil
			AbilityController.TryCast(slot)
			return
		end
		if slot and slot == aimingSlot then
			aimingSlot = nil
			AbilityController.AimEnded:Fire(slot)
			AbilityController.TryCast(slot)
		end
	end)

	-- Holding the primary button keeps firing as soon as it is ready.
	-- After ArenaAim so a release uses this frame's cursor point.
	RunService:BindToRenderStep("ArenaAbilities", Enum.RenderPriority.Camera.Value + 3, function()
		updateRelease()
		-- a hold-to-charge primary fires on its release, not repeatedly while held
		local primary = slotDefinition("Primary")
		if primaryHeld and isSuppressed() then
			primaryHeld = false
		end
		if primaryHeld and not (primary and primary.Javelin) then
			AbilityController.TryCast("Primary")
		end
	end)

	CombatEvent.OnClientEvent:Connect(onCombatEvent)
	player.CharacterAdded:Connect(function()
		for slot in toggles do
			AbilityController.AimEnded:Fire(slot)
		end
		table.clear(toggles)
		if aimingSlot then
			AbilityController.AimEnded:Fire(aimingSlot)
			aimingSlot = nil
		end
		if touchSlot and touchPreview then
			AbilityController.AimEnded:Fire(touchSlot)
		end
		touchSlot = nil
		touchPreview = false
		table.clear(readyAt)
		table.clear(chargesFullAt)
		table.clear(recastEndsAt)
		table.clear(combos)
		castEndsAt = 0
		castSlot = nil
		castDash = nil
		primaryHeld = false
		chargingSlot = nil
	end)
end

return AbilityController
