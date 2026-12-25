-- Pantheon Online saved builds (roblox/ONLINE.md "Wave 9: Closing the gaps", Stream B; rules in Shared/Online/Builds).
-- Server-authoritative. A hero keeps up to Builds.MaxSlots named builds (3 at once, a 4th at level 40, a 5th at 60),
-- each the class's ability loadout + the runes in those abilities (LoadoutService.Snapshot / ApplyBuild) and the
-- class's talent tree + specialization (TalentService.Snapshot / ApplyBuild). Gear is never part of a build.
--
-- Data: hero.Talents.Builds = { Slots = { ["1".."5"] = Build }, Active = key? } (inside the Talents table that
-- ProfileService already saves; see Builds.lua for the Build shape). Missing / malformed data reads as empty slots.
--
-- Where / when:
--   save, rename, clear   anywhere
--   load (swap)           free, anywhere OUT OF COMBAT: refused while WorldService / PartyService say the hero is
--                         fighting, inside a raid (RaidService.InEncounter(player) when it exists, else the whole raid
--                         run: attribute InRaid), in a rift run (RiftService.IsInRift / attribute RiftTier), or in a
--                         match / Trials run. Studio: anywhere but still not in combat.
--   A loaded build is re-validated: only its own class; abilities the hero no longer knows / that no longer fit
--   (signatures need their patron) are skipped and the slot takes its kit ability; runes the hero no longer has stay
--   out; talents are re-learned under today's rules (Talents.Restore: points, gates, spec level). A toast says what
--   was left out.
--
-- OnlineAction handled:
--   ("GetBuilds") / ("GetState")       re-sends "Builds"
--   ("BuildSave", index, name?)        stores the current build in slot index (name: TextService-filtered; default
--                                      keeps the slot's name or "Build n")
--   ("BuildLoad", index)               swaps it in
--   ("BuildRename", index, name)       TextService-filtered like guild names (refused if the filter changes it)
--   ("BuildClear", index)
-- OnlineEvent fired: "Builds" { Level, MaxSlots, UnlockLevels, Active = index | false, Class, Patron = championId |
--   false, Slots = { [index] = { Index, Unlocked, Empty, Name, Class?, Patron?, Spec?, Points?, Loadout?, Saved?,
--   Sockets? } } }, "Toast".
-- Analytics: Telemetry.Progression(player, "Build", "Save" | "Load", { Index }) when the module has it.
--
-- API: BuildService.Publish(player), BuildService.Save / Load / Rename / Clear (player, index, ...) -> (ok, reason?),
--      BuildService.CanSwap(player) -> (ok, reason?), BuildService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local Builds = require(ReplicatedStorage.Shared.Online.Builds)
local Classes = require(ReplicatedStorage.Shared.Online.Classes)
local Patrons = require(ReplicatedStorage.Shared.Online.Patrons)
local Talents = require(ReplicatedStorage.Shared.Online.Talents)
local Codex = require(ReplicatedStorage.Shared.Online.Codex)

local OnlineNet = require(script.Parent.OnlineNet)

local BuildService = {}

local IS_STUDIO = RunService:IsStudio()
local SWAP_THROTTLE = 1.5 -- seconds between swaps (each one re-applies the whole body)

local getProfile = OnlineNet.Lazy("Online/ProfileService")
local getLoadout = OnlineNet.Lazy("Online/LoadoutService")
local getTalents = OnlineNet.Lazy("Online/TalentService")
local getWorld = OnlineNet.Lazy("Online/WorldService")
local getParty = OnlineNet.Lazy("Online/PartyService")
local getRift = OnlineNet.Lazy("Online/RiftService")
local getRaid = OnlineNet.Lazy("Online/RaidService")
local getTeams = OnlineNet.Lazy("TeamService")

local lastSwap: { [Player]: number } = {}
local started = false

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

local function levelOf(hero: any): number
	return math.max(math.floor(tonumber(hero and hero.Level) or 1), 1)
end

local function progression(player: Player, id: string, extra: any)
	local ok, T = pcall(require, script.Parent:FindFirstChild("Telemetry") :: any)
	if ok and type(T) == "table" and type(T.Progression) == "function" then
		pcall(T.Progression, player, "Build", id, extra)
	end
end

-- The hero's builds table (created / repaired in place).
local function storeOf(hero: any): any
	if type(hero.Talents) ~= "table" then
		hero.Talents = {}
	end
	local store = hero.Talents.Builds
	if type(store) ~= "table" then
		store = {}
		hero.Talents.Builds = store
	end
	if type(store.Slots) ~= "table" then
		store.Slots = {}
	end
	for key, build in store.Slots do
		local index = tonumber(key)
		if type(key) ~= "string" or not index or index % 1 ~= 0 or index < 1 or index > Builds.MaxSlots
			or type(build) ~= "table" or not Classes.IsValid(build.Class)
		then
			store.Slots[key] = nil
		end
	end
	if type(store.Active) ~= "string" or store.Slots[store.Active] == nil then
		store.Active = nil
	end
	return store
end

local function validIndex(index: any): boolean
	return OnlineNet.IsInt(index, 1, Builds.MaxSlots)
end

local function stringMap(raw: any, maxLen: number): { [string]: any }
	local out = {}
	if type(raw) == "table" then
		for k, v in raw do
			if type(k) == "string" and #k <= maxLen then
				out[k] = v
			end
		end
	end
	return out
end

-- Publish ------------------------------------------------------------------------------------------------------

local function summary(index: number, build: any, level: number): any
	local row: any = { Index = index, Unlocked = Builds.Unlocked(index, level), Empty = build == nil }
	if build then
		row.Name = if type(build.Name) == "string" then build.Name else Builds.DefaultName(index)
		row.Class = build.Class
		row.Patron = build.Patron
		row.Spec = build.Spec
		row.Points = Talents.Spent(build.Nodes)
		row.Loadout = stringMap(build.Loadout, 16)
		row.Saved = build.Saved
		local runes = 0
		for _, pair in stringMap(build.Sockets, 64) do
			if type(pair) == "table" then
				for i = 1, Codex.MaxSockets do
					if type(pair[i]) == "string" then
						runes += 1
					end
				end
			end
		end
		row.Runes = runes
	end
	return row
end

function BuildService.Publish(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	local store = storeOf(hero)
	local level = levelOf(hero)
	local slots = {}
	for i = 1, Builds.MaxSlots do
		slots[i] = summary(i, store.Slots[Builds.Key(i)], level)
	end
	OnlineNet.Fire(player, "Builds", {
		Level = level,
		MaxSlots = Builds.MaxSlots,
		UnlockLevels = table.clone(Builds.UnlockLevels),
		Active = if store.Active then tonumber(store.Active) else false,
		Class = Classes.Of(hero),
		Patron = Patrons.Of(hero) or false,
		Slots = slots,
	})
end

-- Where / when -------------------------------------------------------------------------------------------------

function BuildService.CanSwap(player: Player): (boolean, string?)
	local okW, fighting = call(getWorld(), "InCombat", player)
	local okP, partyFighting = call(getParty(), "InCombat", player)
	if (okW and fighting == true) or (okP and partyFighting == true) then
		return false, "You can't change builds in combat."
	end
	if player:GetAttribute("InRaid") ~= nil then
		local raid = getRaid()
		if raid and type(raid.InEncounter) == "function" then
			local ok, inEncounter = pcall(raid.InEncounter, player)
			if not ok or inEncounter == true then
				return false, "You can't change builds during a raid encounter."
			end
		else
			return false, "You can't change builds inside the raid."
		end
	end
	local okR, inRift = call(getRift(), "IsInRift", player)
	if (okR and inRift == true) or player:GetAttribute("RiftTier") ~= nil then
		return false, "You can't change builds during a rift."
	end
	if player:GetAttribute("InWorld") ~= true and player:GetAttribute("InOnlineRun") ~= true then
		local ok, membership = call(getTeams(), "Get", player)
		if (ok and membership ~= nil) or player:GetAttribute("InTrial") == true then
			return false, "Leave your match first."
		end
	end
	return true, nil
end

-- Names ----------------------------------------------------------------------------------------------------------

-- A typed name, TextService-filtered for broadcast (like guild names): nil (refused) when the filter changes it.
local function filteredName(player: Player, raw: any): (string?, string?)
	local name = Builds.CleanName(raw)
	if not name then
		return nil, "Type a name."
	end
	local ok, result = pcall(function()
		local filtered = TextService:FilterStringAsync(name, player.UserId, Enum.TextFilterContext.PublicChat)
		return filtered:GetNonChatStringForBroadcastAsync()
	end)
	if ok and typeof(result) == "string" then
		if result ~= name then
			return nil, "That name isn't allowed."
		end
		return name, nil
	end
	if IS_STUDIO then
		return name, nil -- the filter is often unavailable in Studio
	end
	return nil, "Couldn't check that name. Try again."
end

-- Actions --------------------------------------------------------------------------------------------------------

function BuildService.Save(player: Player, index: any, rawName: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	if not validIndex(index) then
		return false, "Malformed"
	end
	if not Builds.Unlocked(index, levelOf(hero)) then
		toast(player, `That build slot opens at level {Builds.UnlockLevels[index]}.`, "Warn")
		return false, "Locked"
	end
	local loadout = select(2, call(getLoadout(), "Snapshot", player))
	local tree = select(2, call(getTalents(), "Snapshot", player))
	if type(loadout) ~= "table" or type(tree) ~= "table" then
		toast(player, "Couldn't read your build right now.", "Warn")
		return false, "Unavailable"
	end
	local store = storeOf(hero)
	local key = Builds.Key(index)
	local old = store.Slots[key]
	local name = if type(old) == "table" and type(old.Name) == "string" then old.Name else Builds.DefaultName(index)
	if rawName ~= nil and rawName ~= "" then
		local clean, why = filteredName(player, rawName)
		if not clean then
			toast(player, why or "That name isn't allowed.", "Warn")
			return false, "Name"
		end
		name = clean
	end
	store.Slots[key] = {
		Name = name,
		Class = tree.Class,
		Patron = Patrons.Of(hero),
		Loadout = loadout.Loadout,
		Sockets = loadout.Sockets,
		Nodes = tree.Nodes,
		Spec = tree.Spec,
		Saved = os.time(),
	}
	store.Active = key
	call(getProfile(), "SaveSoon", player)
	BuildService.Publish(player)
	toast(player, `Saved "{name}".`, "Info")
	progression(player, "Save", { Index = index })
	return true, nil
end

function BuildService.Load(player: Player, index: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	if not validIndex(index) then
		return false, "Malformed"
	end
	local store = storeOf(hero)
	local key = Builds.Key(index)
	local build = store.Slots[key]
	if type(build) ~= "table" then
		toast(player, "That build slot is empty.", "Warn")
		return false, "Empty"
	end
	if not Builds.Unlocked(index, levelOf(hero)) then
		toast(player, `That build slot opens at level {Builds.UnlockLevels[index]}.`, "Warn")
		return false, "Locked"
	end
	local classId = Classes.Of(hero)
	if build.Class ~= classId then
		local class = Classes.Get(build.Class)
		toast(player, `"{build.Name}" is a {if class then class.DisplayName else tostring(build.Class)} build. Change class first.`, "Warn")
		return false, "Class"
	end
	local ok, why = BuildService.CanSwap(player)
	if not ok then
		toast(player, why or "Not now.", "Warn")
		return false, "Where"
	end
	local t = os.clock()
	if t - (lastSwap[player] or -math.huge) < SWAP_THROTTLE then
		return false, "Throttled"
	end
	lastSwap[player] = t

	local okL, report = call(getLoadout(), "ApplyBuild", player, stringMap(build.Loadout, 16), stringMap(build.Sockets, 64))
	local okT, droppedRanks, specDropped = false, nil, nil
	local talents = getTalents()
	if talents and type(talents.ApplyBuild) == "function" then
		local res = table.pack(pcall(talents.ApplyBuild, player, stringMap(build.Nodes, 64), build.Spec))
		okT, droppedRanks, specDropped = res[1], res[2], res[3]
	end
	if not okL or type(report) ~= "table" or not okT then
		warn(`[BuildService] build load for {player.Name} partly failed: loadout {okL} {tostring(report)}, talents {okT} {tostring(droppedRanks)}`)
	end
	store.Active = key
	call(getProfile(), "SaveSoon", player)
	BuildService.Publish(player)

	-- what had to be left out
	local notes = {}
	if type(report) == "table" and (report.Abilities or 0) > 0 then
		local patron = Patrons.Of(hero)
		table.insert(notes, if build.Patron and build.Patron ~= patron
			then `{report.Abilities} abilit{if report.Abilities == 1 then "y" else "ies"} (saved under another patron)`
			else `{report.Abilities} abilit{if report.Abilities == 1 then "y" else "ies"}`)
	end
	if type(report) == "table" and (report.Runes or 0) > 0 then
		table.insert(notes, `{report.Runes} rune{if report.Runes == 1 then "" else "s"} you no longer have`)
	end
	if type(droppedRanks) == "number" and droppedRanks > 0 then
		table.insert(notes, `{droppedRanks} talent point{if droppedRanks == 1 then "" else "s"}`)
	end
	if specDropped then
		table.insert(notes, "the specialization")
	end
	if #notes > 0 then
		toast(player, `Build "{build.Name}" loaded without: {table.concat(notes, ", ")}.`, "Warn")
	else
		toast(player, `Build "{build.Name}" loaded.`, "Info")
	end
	progression(player, "Load", { Index = index })
	return true, nil
end

function BuildService.Rename(player: Player, index: any, rawName: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	if not validIndex(index) then
		return false, "Malformed"
	end
	local store = storeOf(hero)
	local build = store.Slots[Builds.Key(index)]
	if type(build) ~= "table" then
		toast(player, "Save a build in that slot first.", "Warn")
		return false, "Empty"
	end
	local name, why = filteredName(player, rawName)
	if not name then
		toast(player, why or "That name isn't allowed.", "Warn")
		return false, "Name"
	end
	build.Name = name
	call(getProfile(), "SaveSoon", player)
	BuildService.Publish(player)
	return true, nil
end

function BuildService.Clear(player: Player, index: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	if not validIndex(index) then
		return false, "Malformed"
	end
	local store = storeOf(hero)
	local key = Builds.Key(index)
	if store.Slots[key] == nil then
		return true, nil
	end
	store.Slots[key] = nil
	if store.Active == key then
		store.Active = nil
	end
	call(getProfile(), "SaveSoon", player)
	BuildService.Publish(player)
	return true, nil
end

-- Start ----------------------------------------------------------------------------------------------------------

local function connect(module: any, signalName: string, fn: (...any) -> ())
	local signal = module and module[signalName]
	if type(signal) == "table" and type(signal.Connect) == "function" then
		signal:Connect(fn)
	end
end

function BuildService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()

	local function deferPublish(player: any)
		if typeof(player) == "Instance" and player:IsA("Player") then
			task.defer(function()
				if player.Parent == Players then
					BuildService.Publish(player)
				end
			end)
		end
	end
	local ps = getProfile()
	connect(ps, "Loaded", deferPublish)
	connect(ps, "ActiveChanged", deferPublish)
	connect(getLoadout(), "Changed", deferPublish) -- class / patron changes change what fits
	connect(OnlineNet.Lazy("Online/ProgressionService")(), "LevelChanged", deferPublish) -- slots 4 / 5 open

	OnlineNet.On("GetBuilds", BuildService.Publish)
	OnlineNet.On("GetState", BuildService.Publish)
	OnlineNet.On("BuildSave", function(player, index, name)
		BuildService.Save(player, index, name)
	end)
	OnlineNet.On("BuildLoad", function(player, index)
		BuildService.Load(player, index)
	end)
	OnlineNet.On("BuildRename", function(player, index, name)
		BuildService.Rename(player, index, name)
	end)
	OnlineNet.On("BuildClear", function(player, index)
		BuildService.Clear(player, index)
	end)

	Players.PlayerRemoving:Connect(function(player)
		lastSwap[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		deferPublish(player)
	end
end

return BuildService
