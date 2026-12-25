-- Pantheon Online patron gods and the hero's look (ONLINE.md "Patrons" / "Look"; data and rules in Shared/Online/Patrons
-- and Shared/Online/HeroLook). Server-authoritative.
--
-- Patron (hero.Patrons[classId] = championId, pledged at level 25 to one of the class's champions):
--   Gift        the champion's passive follows the patron, not the worn body: Attach marks the hero body PatronGate +
--               Patron (CombatService.PassiveOf reads them; Khepri / Skadi / Tamamo / Lyra services and AbilityService
--               ask PassiveOf) and fixes the passive state CombatService.Register set from the body (Tails for Nine
--               Tails, TempoStart for Tempo). A champion without a Passive gives its patron passive, a small unique
--               mechanic (Online/PatronPassives: Attach / Detach follow this service's).
--   Favoured    abilities whose Codex origin is the patron: +FavouredDamage damage (CombatService.DamageFilters),
--               -FavouredCooldown cooldown (CooldownService.DurationFilters), and healing done x (1 + FavouredDamage x
--               the share of the equipped healing abilities that are Favoured) (a second heal, StatListeners "Healing",
--               which carry no ability id).
--   Signature   Codex / LoadoutService read Patrons.Of (signatures need their champion as the patron).
--   Form        an Ultimate cast (Codex group "Ultimate", AbilityService.CastListeners, not "Forced") while pledged
--               turns the body into the patron's champion for Form.Duration s: character attributes FormBody =
--               championId and FormEnds (server time; ToonBody draws FormBody instead of ChampionId), +Form.Damage
--               damage and +Form.MoveSpeed move speed (GearStatService.ExtraSources while it lasts). Nothing saved, the
--               combatant's ChampionId, class, loadout and abilities are untouched. It always ends: on expiry (a
--               0.25 s sweep), death (CombatService.DiedListeners), Detach (leaving the world / a run), a new body
--               (respawn, zone change), a class or patron change (Attach). Another Ultimate while in form extends it.
--               CombatEvent "PatronForm" { Caster, Champion, Phase = "Begin" | "End" | "Pledge", Duration?, Quiet? }.
-- Look (hero.Look, Shared/Online/HeroLook: Palette, Glow, Frame, Hair, Skin, HairColor, Primary, Secondary): Attach sets
-- the body's Look* attributes (HeroLook.Apply: LookBody = the class base body, its colours and head style, the tint
-- and the glow; every client draws them: ToonBody, BaseBodyLook, PatronFx). The patron form keeps the champion body.
--
-- Where: the first pledge of a class is free and anywhere (not mid-match / mid-run); changing a patron costs
-- Patrons.ChangeCost(level) gold, in a safe zone (Helios' Rest's shrine and Ithra are in town). Studio: free, anywhere.
--
-- OnlineAction handled:
--   ("PatronGet") / ("GetState")   re-sends "Patron"
--   ("PatronPledge", championId)   pledge / change the current class's patron
--   ("SetLook", look)              a HeroLook look (ids; checked against the hero's class), anywhere (cosmetic)
-- OnlineEvent fired: "Patron" { Class, Level, PledgeLevel, Patron = championId | false, Patrons = { [classId] =
--   championId }, ChangeCost, Free }, "PatronPledged" { Champion, Class, First }, "PatronReady" { Class } (the level-25
--   prompt), "Toast". Player attribute OnlinePatron. NPC flag Patrons.Flag while the current class has a patron
--   (Ithra's "Change patron" dialog choice).
-- Debug (Studio command bar): game.ServerStorage.DebugCommand:Invoke("SetPatron", playerName?, championId?) (no id:
--   clears the current class's patron; below level 25 it is saved but inactive: use "SetLevel" first) and
--   ("PatronForm", playerName?) (starts Champion Form as if an Ultimate was cast) and ("PatronPassive", playerName?) (the
--   body's patron passive state: stacks, counters).
--
-- Patron sets (ONLINE.md "Wave 9" Stream B; Shared/Online/ItemSets Patron sets): while pledged to its god, the worn
-- pieces of that god's set add (ItemSets.PatronBonus) to the Favoured damage / healing / cooldown, Champion Form's
-- duration and damage, the god's passive proc damage ("Patron_*"), and at 4 pieces pass Patrons.EmpoweredTuning to
-- PatronPassives.Attach. Recomputed on Attach and InventoryService.EquipmentChanged.
-- API: PatronService.Attach(player, character) / Detach(character) (LoadoutService.Apply / Clear),
--      PatronService.Pledge(player, championId) -> (ok, reason?), PatronService.SetLook(player, look) -> (ok, reason?),
--      PatronService.Publish(player), PatronService.InForm(player) -> boolean, PatronService.Start(),
--      PatronService.Borrow(player, championId, { Duration, Damage, MoveSpeed, Cooldown }?) -> boolean (a story form)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Patrons = require(ReplicatedStorage.Shared.Online.Patrons)
local HeroLook = require(ReplicatedStorage.Shared.Online.HeroLook)
local Classes = require(ReplicatedStorage.Shared.Online.Classes)
local Codex = require(ReplicatedStorage.Shared.Online.Codex)
local ItemSets = require(ReplicatedStorage.Shared.Online.ItemSets)
local Loadout = require(ReplicatedStorage.Shared.Loadout)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CooldownService = require(Services.CooldownService)
local CharacterStateService = require(Services.CharacterStateService)
local OnlineNet = require(script.Parent.OnlineNet)
local PatronPassives = require(script.Parent.PatronPassives)

local PatronService = {}

local IS_STUDIO = RunService:IsStudio()
local PROC_PREFIXES = { "Boon_", "Rune_", "Class_", "Patron_" }
local SWEEP = 0.25

local getTelemetry = OnlineNet.Lazy("Online/Telemetry") -- analytics (ONLINE.md "Launch readiness")
local getProfile = OnlineNet.Lazy("Online/ProfileService")
local getLoadout = OnlineNet.Lazy("Online/LoadoutService")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getWorld = OnlineNet.Lazy("Online/WorldService")
local getNpcs = OnlineNet.Lazy("Online/NpcService")
local getTeams = OnlineNet.Lazy("TeamService")
local getProgression = OnlineNet.Lazy("Online/ProgressionService")
local getAbilities = OnlineNet.Lazy("AbilityService")
local getInventory = OnlineNet.Lazy("Online/InventoryService")

-- Borrowed: a story form (PatronService.Borrow, the first hour's "The Ember Answers"): no patron needed, its own
-- bonuses, never ended by the patron check.
type Form = { Model: Model, Champion: string, Until: number, Borrowed: boolean?, Damage: number?, MoveSpeed: number?, Cooldown: number? }

local attached: { [Model]: Player } = setmetatable({}, { __mode = "k" }) :: any
local healShare: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
-- the patron set's effects for the pledged god (ItemSets.PatronBonus), per player; refreshed on Attach and on every
-- equipment change (ONLINE.md "Wave 9" Stream B)
local devotion: { [Player]: { [string]: any } } = {}
local NO_DEVOTION = table.freeze({ Count = 0, Favoured = 0, FavouredCooldown = 0, FormDuration = 0, FormDamage = 0, ProcDamage = 0, Empower = false })
local forms: { [Player]: Form } = {}
local lastLevel: { [Player]: number } = {}
local healGuard = false
local started = false
local combatEvent: RemoteEvent? = nil

-- Helpers ------------------------------------------------------------------------------------------------------

local function call(module: any, name: string, ...): (boolean, any)
	if module and type(module[name]) == "function" then
		return pcall(module[name], ...)
	end
	return false, nil
end

local function toast(player: Player, text: string, kind: string?)
	OnlineNet.Toast(player, text, kind or "Info")
end

local function heroOf(player: Player): any
	local ok, hero = call(getProfile(), "Active", player)
	return if ok and type(hero) == "table" then hero else nil
end

local function profileOf(player: Player): any
	local ok, profile = call(getProfile(), "Get", player)
	return if ok and type(profile) == "table" then profile else nil
end

local function levelOf(hero: any): number
	return math.max(math.floor(tonumber(hero and hero.Level) or 1), 1)
end

local function nameOf(championId: string?): string
	local def = championId and ChampionDefinitions[championId]
	return if def then (def :: any).DisplayName or championId :: string else tostring(championId)
end

local function fireCombat(kind: string, data: any)
	if not combatEvent then
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		local remote = remotes and remotes:FindFirstChild("CombatEvent")
		combatEvent = if remote and remote:IsA("RemoteEvent") then remote else nil
	end
	if combatEvent then
		combatEvent:FireAllClients(kind, data)
	end
end

local function inSafeZone(player: Player): boolean
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return false
	end
	local ok, safe = call(getWorld(), "InSafeZone", root.Position)
	return ok and safe == true
end

-- In a match / VS AI / Trials run (not the world): no pledging there.
local function busyElsewhere(player: Player): boolean
	if player:GetAttribute("InWorld") == true then
		return false
	end
	local ok, membership = call(getTeams(), "Get", player)
	return (ok and membership ~= nil) or player:GetAttribute("InTrial") == true
end

local function isProc(abilityId: string?): boolean
	if abilityId == nil then
		return true
	end
	for _, prefix in PROC_PREFIXES do
		if string.sub(abilityId, 1, #prefix) == prefix then
			return true
		end
	end
	return false
end

local function refreshGear(player: Player)
	call(getGear(), "Refresh", player)
end

-- The patron of an attached hero body (its attribute; Attach keeps it current).
local function patronOfModel(model: Model?): string?
	if model == nil or not attached[model] then
		return nil
	end
	local patron = model:GetAttribute("Patron")
	return if typeof(patron) == "string" and patron ~= "" then patron else nil
end

-- The patron set's effects for this player (NO_DEVOTION without pieces / patron).
local function devotionOf(player: Player?): { [string]: any }
	return (player and devotion[player]) or NO_DEVOTION
end

-- Recomputes the worn patron set's effects for the hero's patron. Returns whether the empowered gift flipped.
local function computeDevotion(player: Player, patron: string?): boolean
	local before = devotionOf(player).Empower == true
	local equipment = nil
	local ok, eq = call(getInventory(), "GetEquipment", player)
	if ok and type(eq) == "table" then
		equipment = eq
	else
		local hero = heroOf(player)
		equipment = hero and hero.Equipment
	end
	local bonus = if patron then ItemSets.PatronBonus(equipment, patron) else nil
	devotion[player] = if bonus and bonus.Count > 0 then bonus else nil
	return before ~= (devotionOf(player).Empower == true)
end

-- Publish -------------------------------------------------------------------------------------------------------

function PatronService.Publish(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	if lastLevel[player] == nil then
		lastLevel[player] = levelOf(hero) -- the level-25 prompt fires only on a real level-up past it
	end
	local patrons = {}
	if type(hero.Patrons) == "table" then
		for classId, championId in hero.Patrons do
			if Classes.HasChampion(classId, championId) then
				patrons[classId] = championId
			end
		end
	end
	OnlineNet.Fire(player, "Patron", {
		Class = Classes.Of(hero),
		Level = levelOf(hero),
		PledgeLevel = Patrons.Level,
		Patron = Patrons.Of(hero) or false,
		Patrons = patrons,
		ChangeCost = if IS_STUDIO then 0 else Patrons.ChangeCost(levelOf(hero)),
		Free = IS_STUDIO,
	})
end

-- Champion Form ---------------------------------------------------------------------------------------------------

local function endForm(player: Player, reason: string)
	local form = forms[player]
	if not form then
		return
	end
	forms[player] = nil
	local model = form.Model
	if model.Parent then
		model:SetAttribute("FormBody", nil)
		model:SetAttribute("FormEnds", nil)
		fireCombat("PatronForm", {
			Caster = model,
			Champion = form.Champion,
			Phase = "End",
			Quiet = reason == "Died" or not CombatService.IsAlive(model),
		})
	end
	refreshGear(player)
end

local function startForm(player: Player, model: Model, champion: string)
	local now = workspace:GetServerTimeNow()
	local duration = Patrons.Form.Duration + (tonumber(devotionOf(player).FormDuration) or 0)
	local form = forms[player]
	if form and form.Model == model and form.Champion == champion and not form.Borrowed then
		form.Until = now + duration -- another Ultimate in form: the form lasts longer
		model:SetAttribute("FormEnds", form.Until)
		fireCombat("PatronForm", { Caster = model, Champion = champion, Phase = "Extend", Duration = duration })
		return
	end
	if form then
		endForm(player, "Replaced")
	end
	forms[player] = { Model = model, Champion = champion, Until = now + duration }
	model:SetAttribute("FormBody", champion)
	model:SetAttribute("FormEnds", now + duration)
	fireCombat("PatronForm", { Caster = model, Champion = champion, Phase = "Begin", Duration = duration })
	refreshGear(player)
end

function PatronService.InForm(player: Player): boolean
	return forms[player] ~= nil
end

-- A borrowed Champion Form (the main story's "The Ember Answers", ONLINE.md "First 15 minutes"): any attached hero
-- body, no patron or level needed, for opts.Duration s with its own bonuses (opts.Damage / MoveSpeed: stat-sheet
-- fractions; opts.Cooldown: x every ability cooldown while it lasts). Ends like any form (expiry, death, Detach, a new
-- body); an Ultimate cast while pledged replaces it with the real one. Returns whether it began.
function PatronService.Borrow(player: Player, champion: string, opts: any?): boolean
	local model = player.Character
	if not model or not attached[model] or not CombatService.IsAlive(model) or type(champion) ~= "string" then
		return false
	end
	opts = if type(opts) == "table" then opts else {}
	if forms[player] then
		endForm(player, "Replaced")
	end
	local duration = math.clamp(tonumber(opts.Duration) or Patrons.Form.Duration, 1, 60)
	local now = workspace:GetServerTimeNow()
	forms[player] = {
		Model = model, Champion = champion, Until = now + duration, Borrowed = true,
		Damage = tonumber(opts.Damage), MoveSpeed = tonumber(opts.MoveSpeed), Cooldown = tonumber(opts.Cooldown),
		Guard = tonumber(opts.Guard),
	}
	model:SetAttribute("FormBody", champion)
	model:SetAttribute("FormEnds", now + duration)
	fireCombat("PatronForm", { Caster = model, Champion = champion, Phase = "Begin", Duration = duration, Borrowed = true })
	refreshGear(player)
	return true
end

local function sweep()
	local now = workspace:GetServerTimeNow()
	for player, form in forms do
		local model = form.Model
		if player.Parent ~= Players or not model.Parent or not attached[model] or not CombatService.IsAlive(model)
			or now >= form.Until or (not form.Borrowed and model:GetAttribute("Patron") ~= form.Champion)
		then
			endForm(player, if not model.Parent then "Gone" elseif not CombatService.IsAlive(model) then "Died" else "Expired")
		end
	end
end

-- Body ------------------------------------------------------------------------------------------------------------

-- The share of the body's equipped healing abilities that are Favoured (Ability_<slot> attributes).
local function computeHealShare(character: Model, patron: string?): number
	if not patron then
		return 0
	end
	local heals, favoured = 0, 0
	for _, slot in Codex.Slots do
		local id = character:GetAttribute(Loadout.Attribute(slot))
		local entry = typeof(id) == "string" and id ~= "" and Codex.Get(id)
		if entry and entry.Heals then
			heals += 1
			if entry.Champion == patron then
				favoured += 1
			end
		end
	end
	return if heals > 0 then favoured / heals else 0
end

local function maxTails(): number
	local logic = ReplicatedStorage.Shared:FindFirstChild("Champions")
	local module = logic and logic:FindFirstChild("TamamoLogic")
	if module then
		local ok, tamamo = pcall(require, module)
		if ok and type(tamamo) == "table" and type((tamamo :: any).MaxTails) == "function" then
			local ok2, n = pcall((tamamo :: any).MaxTails)
			if ok2 and type(n) == "number" then
				return n
			end
		end
	end
	return 9
end

-- Marks a Pantheon Online hero body (world / Online run): its passive follows the patron, its look attributes.
function PatronService.Attach(player: Player, character: Model)
	if typeof(character) ~= "Instance" or not character:IsA("Model") then
		return
	end
	local hero = heroOf(player)
	if not hero then
		return
	end
	local patron = Patrons.Of(hero)
	local previous = character:GetAttribute("Patron")
	attached[character] = player
	character:SetAttribute("PatronGate", true)
	character:SetAttribute("Patron", patron)
	-- base health and move speed come from the CLASS (Classes.Body), whatever body is worn or the form takes
	local body = Classes.Body(Classes.Of(hero))
	if body then
		local changed = character:GetAttribute("ClassMaxHealth") ~= body.MaxHealth or character:GetAttribute("ClassMoveSpeed") ~= body.MoveSpeed
		character:SetAttribute("ClassMaxHealth", body.MaxHealth)
		character:SetAttribute("ClassMoveSpeed", body.MoveSpeed)
		pcall(CharacterStateService.SetBaseMoveSpeed, character, body.MoveSpeed)
		if changed then
			task.defer(function()
				local gear = getGear()
				if gear and type(gear.Refresh) == "function" then
					pcall(gear.Refresh, player)
				end
			end)
		end
	end
	-- the passive state CombatService.Register gave the BODY: the patron's instead
	if patron == "Tamamo" then
		if character:GetAttribute("Tails") == nil then
			character:SetAttribute("Tails", maxTails())
		end
	elseif character:GetAttribute("Tails") ~= nil then
		character:SetAttribute("Tails", nil)
	end
	if patron == "Lyra" then
		if character:GetAttribute("TempoStart") == nil then
			character:SetAttribute("TempoStart", workspace:GetServerTimeNow())
		end
	elseif character:GetAttribute("TempoStart") ~= nil then
		character:SetAttribute("TempoStart", nil)
	end
	if previous == "Skadi" and patron ~= "Skadi" then
		pcall(CharacterStateService.SetGroundMultiplier, character, 1) -- her ice speed leaves with her
	end
	healShare[character] = computeHealShare(character, patron)
	computeDevotion(player, patron)
	-- the 12 patron passives (none for a champion Passive / no patron); a 4-piece patron set passes the empowered
	-- numbers as a 4th argument (PatronPassives uses it once it accepts a tuning override; ignored before that)
	local empowered = if patron and devotionOf(player).Empower then Patrons.EmpoweredTuning(patron) else nil
	PatronPassives.Attach(player, character, patron, empowered)
	-- the look (the class base body, its colours and head style; HeroLook.Apply)
	HeroLook.Apply(character, hero.Look, Classes.Of(hero))
	player:SetAttribute("OnlinePatron", patron)
	-- a form on another body, or of another patron, ends (a borrowed form only with its body)
	local form = forms[player]
	if form and (form.Model ~= character or (not form.Borrowed and form.Champion ~= patron)) then
		endForm(player, "Changed")
	end
	call(getNpcs(), "SetFlag", player, Patrons.Flag, patron ~= nil)
end

function PatronService.Detach(character: Model)
	if typeof(character) ~= "Instance" then
		return
	end
	local player = attached[character]
	attached[character] = nil
	healShare[character] = nil
	PatronPassives.Detach(character)
	if player then
		local form = forms[player]
		if form and form.Model == character then
			endForm(player, "Detached")
		end
	end
	if character.Parent then
		for _, key in { "PatronGate", "Patron", "FormBody", "FormEnds" } do
			character:SetAttribute(key, nil)
		end
		HeroLook.Apply(character, nil)
	end
end

-- Re-applies everything to the player's current hero body (after a pledge / look change).
local function reattach(player: Player)
	local character = player.Character
	if not character or not attached[character] then
		return
	end
	-- LoadoutService.Apply re-checks the loadout (signatures follow the patron) and calls Attach
	local ok = call(getLoadout(), "Apply", player, character)
	if not ok then
		PatronService.Attach(player, character)
	end
end

-- Combat hooks ------------------------------------------------------------------------------------------------------

local function filterDamage(target: Model, amount: number, source: Model?, abilityId: string?): number
	-- a borrowed form (the first hour's Ember) may guard its wearer: opts.Guard = share of incoming damage removed
	local wearer = attached[target]
	local worn = wearer and forms[wearer]
	if amount > 0 and worn and worn.Borrowed and worn.Model == target and worn.Guard and source ~= target then
		amount *= 1 - math.clamp(worn.Guard, 0, 0.9)
	end
	if amount <= 0 or source == nil or source == target or abilityId == nil then
		return amount
	end
	if isProc(abilityId) then
		-- a 4-piece patron set: the god's passive procs hit harder
		if string.sub(abilityId, 1, 7) == "Patron_" and patronOfModel(source) then
			local extra = tonumber(devotionOf(attached[source :: Model]).ProcDamage) or 0
			if extra > 0 then
				return amount * (1 + extra)
			end
		end
		return amount
	end
	local patron = patronOfModel(source)
	if not patron then
		return amount
	end
	local entry = Codex.Get(abilityId)
	if entry and entry.Champion == patron then
		return amount * (1 + Patrons.FavouredDamage + (tonumber(devotionOf(attached[source :: Model]).Favoured) or 0))
	end
	return amount
end

local function filterCooldown(model: Model, slot: string, duration: number): number
	local owner = attached[model]
	local borrowed = owner and forms[owner]
	if borrowed and borrowed.Borrowed and borrowed.Model == model and borrowed.Cooldown then
		duration *= math.clamp(borrowed.Cooldown, 0.1, 1)
	end
	local patron = patronOfModel(model)
	if not patron then
		return duration
	end
	local id = Loadout.AbilityId(model, slot)
	local entry = type(id) == "string" and id ~= "" and Codex.Get(id)
	if entry and entry.Champion == patron then
		local extra = tonumber(devotionOf(attached[model]).FavouredCooldown) or 0
		return duration * math.max(1 - Patrons.FavouredCooldown - extra, 0.5)
	end
	return duration
end

local function onStat(source: Model, statName: string, amount: number, target: Model?)
	if statName ~= "Healing" or healGuard or amount <= 0 or target == nil then
		return
	end
	local share = healShare[source]
	if not share or share <= 0 then
		return
	end
	healGuard = true
	local extra = tonumber(devotionOf(attached[source]).Favoured) or 0
	pcall(CombatService.Heal, source, target, amount * (Patrons.FavouredDamage + extra) * share)
	healGuard = false
end

local function onCast(context: any)
	local model = context.Caster
	local player = model and attached[model]
	if not player or context.Slot == "Forced" then
		return
	end
	local definition = context.Definition
	local entry = definition and Codex.Get(definition.Id)
	if not entry or entry.Group ~= "Ultimate" then
		return
	end
	local patron = patronOfModel(model)
	if patron and CombatService.IsAlive(model) then
		startForm(player, model, patron)
	end
end

local function onDied(victim: Model, _killer: Model?)
	local player = attached[victim]
	local form = player and forms[player]
	if form and form.Model == victim then
		endForm(player :: Player, "Died")
	end
end

-- Gear sheet: the form's bonuses (patron gifts are passives now, never stats).
local function extraSheet(player: Player, _hero: any): { [string]: number }?
	local out: { [string]: number } = {}
	local any = false
	local form = forms[player]
	if form then
		local extra = if form.Borrowed then 0 else (tonumber(devotionOf(player).FormDamage) or 0)
		out.Damage = (out.Damage or 0) + (form.Damage or Patrons.Form.Damage) + extra
		out.MoveSpeed = (out.MoveSpeed or 0) + (form.MoveSpeed or Patrons.Form.MoveSpeed)
		any = true
	end
	return if any then out else nil
end

-- Actions -----------------------------------------------------------------------------------------------------------

local REASONS = {
	NoClass = "You have no class yet.",
	Level = `The gods answer at level {Patrons.Level}.`,
	NotInClass = "That god doesn't answer your class.",
}

function PatronService.Pledge(player: Player, championId: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	if not OnlineNet.IsString(championId, 40) then
		return false, "Malformed"
	end
	local ok, reason = Patrons.CanPledge(hero, championId)
	if not ok then
		toast(player, REASONS[reason or ""] or "You can't pledge to that god.", "Warn")
		return false, reason
	end
	if busyElsewhere(player) then
		toast(player, "Leave your match first.", "Warn")
		return false, "Where"
	end
	local classId = Classes.Of(hero) :: string
	hero.Patrons = if type(hero.Patrons) == "table" then hero.Patrons else {}
	local current = Patrons.Of(hero)
	if current == championId then
		toast(player, `{nameOf(championId)} is already your patron.`, "Info")
		return true, nil
	end
	local first = current == nil
	if not first and not IS_STUDIO then
		-- changing: at a shrine / in town, for gold
		if not (player:GetAttribute("InWorld") == true and inSafeZone(player)) then
			toast(player, "Change your patron at the shrine of Helios' Rest (or in a town).", "Warn")
			return false, "Where"
		end
		local cost = Patrons.ChangeCost(levelOf(hero))
		local profile = profileOf(player)
		if not profile or (tonumber(profile.Gold) or 0) < cost then
			toast(player, `Changing your patron costs {cost} gold.`, "Warn")
			return false, "Gold"
		end
		profile.Gold -= cost
		local telemetry = getTelemetry()
		if telemetry then
			pcall(telemetry.Gold, player, "Sink", cost, profile.Gold, "Patron")
		end
		local ps = getProfile()
		call(ps, "PublishProfile", player)
		call(ps, "PublishCharacter", player)
	end
	hero.Patrons[classId] = championId
	call(getProfile(), "SaveSoon", player)
	if first then
		local telemetry = getTelemetry()
		if telemetry then
			pcall(telemetry.Onboarding, player, "Patron")
		end
	end
	reattach(player)
	call(getLoadout(), "Publish", player)
	refreshGear(player)
	PatronService.Publish(player)
	local character = player.Character
	if character and attached[character] and CombatService.IsAlive(character) then
		fireCombat("PatronForm", { Caster = character, Champion = championId, Phase = "Pledge" })
	end
	OnlineNet.Fire(player, "PatronPledged", { Champion = championId, Class = classId, First = first })
	toast(player, `You pledged yourself to {nameOf(championId)}, {Patrons.Epithet(championId)}.`, "Level")
	return true, nil
end

function PatronService.SetLook(player: Player, raw: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	if type(raw) ~= "table" then
		return false, "Malformed"
	end
	local classId = Classes.Of(hero)
	local look = HeroLook.Sanitize(raw, classId, hero.ChampionId)
	if HeroLook.Same(look, hero.Look) then
		return true, nil
	end
	hero.Look = look
	call(getProfile(), "SaveSoon", player)
	local character = player.Character
	if character and attached[character] then
		HeroLook.Apply(character, look, classId)
	end
	call(getLoadout(), "Publish", player)
	return true, nil
end

-- Level-ups ---------------------------------------------------------------------------------------------------------

local function onLevelChanged(player: Player, level: any)
	local previous = lastLevel[player]
	local now = tonumber(level) or 1
	lastLevel[player] = now
	PatronService.Publish(player)
	reattach(player) -- below / above 25: the patron (in)activates
	if previous == nil or previous >= Patrons.Level or now < Patrons.Level then
		return
	end
	local hero = heroOf(player)
	if hero and not Patrons.Of(hero) then
		toast(player, "The gods are listening. Choose a patron god: the ★ PATRON button, or the Abilities window (K).", "Level")
		OnlineNet.Fire(player, "PatronReady", { Class = Classes.Of(hero) })
	end
end

-- Debug ---------------------------------------------------------------------------------------------------------------

local function debugSetPatron(player: Player, championId: any): string
	local hero = heroOf(player)
	if not hero then
		return "no hero"
	end
	local classId = Classes.Of(hero)
	if not classId then
		return "no class"
	end
	hero.Patrons = if type(hero.Patrons) == "table" then hero.Patrons else {}
	if championId == nil or championId == "" then
		hero.Patrons[classId] = nil
	elseif Classes.HasChampion(classId, championId) then
		hero.Patrons[classId] = championId
	else
		return `{tostring(championId)} is not a {classId} champion (options: {table.concat(Patrons.Options(classId), ", ")})`
	end
	call(getProfile(), "SaveSoon", player)
	reattach(player)
	call(getLoadout(), "Publish", player)
	refreshGear(player)
	PatronService.Publish(player)
	local active = Patrons.Of(hero)
	return `{classId} patron: {tostring(hero.Patrons[classId])}{if hero.Patrons[classId] and not active then ` (inactive below level {Patrons.Level}: use SetLevel)` else ""}`
end

-- Start ---------------------------------------------------------------------------------------------------------------

local function connect(module: any, signalName: string, fn: (...any) -> ())
	local signal = module and module[signalName]
	if type(signal) == "table" and type(signal.Connect) == "function" then
		signal:Connect(fn)
		return true
	end
	return false
end

function PatronService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()

	table.insert(CombatService.DamageFilters, filterDamage)
	table.insert(CombatService.StatListeners, onStat)
	table.insert(CombatService.DiedListeners, onDied)
	local durationFilters = (CooldownService :: any).DurationFilters
	if type(durationFilters) == "table" then
		table.insert(durationFilters, filterCooldown)
	end
	local abilities = getAbilities()
	if abilities and type(abilities.CastListeners) == "table" then
		table.insert(abilities.CastListeners, onCast)
	else
		warn("[PatronService] AbilityService.CastListeners unavailable: Champion Form is off.")
	end
	local gear = getGear()
	if gear and type(gear.ExtraSources) == "table" then
		table.insert(gear.ExtraSources, extraSheet)
	else
		warn("[PatronService] GearStatService.ExtraSources unavailable: the form's bonuses are off.")
	end
	PatronPassives.Start()

	local function deferPublish(player: any)
		if typeof(player) == "Instance" and player:IsA("Player") then
			task.defer(PatronService.Publish, player)
		end
	end
	local ps = getProfile()
	connect(ps, "Loaded", deferPublish)
	connect(ps, "ActiveChanged", deferPublish)
	connect(getLoadout(), "Changed", function(player: Player)
		-- class changes: the class's own patron (Apply has re-attached the body)
		task.defer(function()
			if player.Parent == Players then
				refreshGear(player)
				PatronService.Publish(player)
			end
		end)
	end)
	connect(getProgression(), "LevelChanged", function(player: Player, level: any)
		task.defer(onLevelChanged, player, level)
	end)

	OnlineNet.On("PatronGet", PatronService.Publish)
	OnlineNet.On("GetState", PatronService.Publish)
	OnlineNet.On("PatronPledge", function(player, championId)
		PatronService.Pledge(player, championId)
	end)
	OnlineNet.On("SetLook", function(player, look)
		PatronService.SetLook(player, look)
	end)

	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulated += dt
		if accumulated >= SWEEP then
			accumulated = 0
			if next(forms) ~= nil then
				sweep()
			end
		end
	end)

	local training = OnlineNet.Lazy("TrainingService")()
	if IS_STUDIO and training and type(training.RegisterDebugCommand) == "function" then
		local function target(name: any): Player?
			if typeof(name) == "string" and name ~= "" then
				return Players:FindFirstChild(name) :: Player?
			end
			return Players:GetPlayers()[1]
		end
		training.RegisterDebugCommand("SetPatron", function(name: any, championId: any)
			local player = target(name)
			return if player then debugSetPatron(player, championId) else "no player"
		end)
		training.RegisterDebugCommand("PatronForm", function(name: any)
			local player = target(name)
			local character = player and player.Character
			local patron = patronOfModel(character)
			if not player or not character or not patron then
				return "no pledged hero body in the world (SetLevel 25+, SetPatron, enter the world)"
			end
			startForm(player, character, patron)
			return `{player.Name} takes {patron}'s form for {Patrons.Form.Duration}s`
		end)
		training.RegisterDebugCommand("PatronPassive", function(name: any)
			local player = target(name)
			return if player then PatronPassives.Describe(player.Character) else "no player"
		end)
		-- ("PatronTest", playerName?, action, count?): drives the passives through the real combat pipeline.
		--   "hit" n Primary hits / "ability" n Q-slot hits on the nearest enemy; "kill" kills it as the hero;
		--   "hurt" a hit on the hero for 20% max health from it; "heal" a 60 heal on the hero (an ability heal).
		training.RegisterDebugCommand("PatronTest", function(name: any, action: any, count: any)
			local player = target(name)
			local hero = player and player.Character
			local root = hero and hero:FindFirstChild("HumanoidRootPart") :: BasePart?
			if not hero or not root then
				return "no hero body"
			end
			local nearest, best = nil, 0
			local mobs = workspace:FindFirstChild("Trials") and workspace.Trials:FindFirstChild("Mobs")
			for _, mob in (if mobs then mobs:GetChildren() else {}) do
				local mobRoot = mob:FindFirstChild("HumanoidRootPart") :: BasePart?
				-- the sturdiest enemy within 40 studs (a weak camp mob would die on the first hit)
				if mobRoot and CombatService.IsAlive(mob) and (mobRoot.Position - root.Position).Magnitude < 40 then
					local health = tonumber(mob:GetAttribute("Health")) or 0
					if health > best then
						nearest, best = mob, health
					end
				end
			end
			local n = math.clamp(tonumber(count) or 1, 1, 20)
			local dealt = {}
			if action == "heal" then
				table.insert(dealt, CombatService.Heal(hero, hero, 60))
			elseif not nearest then
				return "no living enemy within 40 studs"
			elseif action == "hit" or action == "ability" then
				local abilityId = Loadout.AbilityId(hero, if action == "hit" then "Primary" else "Q")
				for _ = 1, n do
					table.insert(dealt, math.floor(CombatService.ApplyDamage({ Target = nearest, Amount = 20, Source = hero, AbilityId = abilityId }) + 0.5))
					task.wait(0.15)
				end
			elseif action == "kill" then
				CombatService.Kill(nearest, hero)
			elseif action == "hurt" then
				local max = hero:GetAttribute("MaxHealth")
				table.insert(dealt, CombatService.ApplyDamage({ Target = hero, Amount = (if type(max) == "number" then max else 500) * 0.2, Source = nearest, AbilityId = "DebugHurt" }))
			end
			task.wait(0.1)
			return `{action} [{table.concat(dealt, ",")}] -> {PatronPassives.Describe(hero)}`
		end)
	end

	-- patron sets: re-check the worn pieces on every equipment change; the empowered gift re-attaches the passive
	connect(getInventory(), "EquipmentChanged", function(player: Player)
		task.defer(function()
			local character = player.Character
			if player.Parent ~= Players or not character or not attached[character] then
				return
			end
			local patron = patronOfModel(character)
			if computeDevotion(player, patron) and patron then
				local empowered = if devotionOf(player).Empower then Patrons.EmpoweredTuning(patron) else nil
				PatronPassives.Detach(character) -- Attach keeps a same-god state; drop it so the new numbers apply
				PatronPassives.Attach(player, character, patron, empowered)
			end
		end)
	end)

	Players.PlayerRemoving:Connect(function(player)
		forms[player] = nil
		lastLevel[player] = nil
		devotion[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		deferPublish(player)
	end
end

return PatronService
