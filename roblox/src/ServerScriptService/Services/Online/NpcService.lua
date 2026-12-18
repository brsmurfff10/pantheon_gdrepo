-- Pantheon Online NPCs (roblox/ONLINE.md "Overhaul: the Godforged" / Content; builder E1): spawns every zone's NPCs
-- (Shared/Online/Npcs) once WorldService has built the zone, and runs their dialogs. The look is client-side
-- (Controllers/Online/NpcView builds the figure, nameplate and quest marks round each anchor); the server only
-- places one anchor part per NPC and validates every conversation.
--
-- World: Workspace.World.<ZoneId>.Npcs.<npcId>: an anchored, invisible, collidable Part at the NPC's feet + 3 studs,
--   tagged "OnlineNpc", attributes NpcId, NpcName, NpcTitle, Role, ZoneId, Yaw (degrees). Maps / minimaps may read them.
-- Dialogs: one open conversation per player ({ NpcId, Choices }). Talk(npcId) opens the NPC's Root node, built from
--   Npcs.lua (lines and choices filtered by their conditions, "First" lines on a hero's first meeting) plus, from
--   QuestService.DialogEntries, quest offers ("!"), turn-ins ("?"), Talk objectives and progress lines, plus
--   "Farewell.". The client answers with the index of a choice it was sent; the server re-checks the range and runs
--   it (go to a node, open a screen / the stash / a shop, accept / complete a quest, set a flag, close).
--   Range: within Npcs.ServerRange (15) studs of the NPC, planar, in the NPC's zone, InWorld, not hidden for the hero.
-- Hero data: Hero.Npcs = { Flags = { [flag] = true }, Met = { [npcId] = true } } (string keys; created on demand).
--
-- OnlineAction handled: Talk(npcId), DialogChoice(npcId, choiceId), DialogClose(), GetState (re-sends "Npcs").
-- OnlineEvent fired:
--   "Dialog" { NpcId, Name, Title, Role, Portrait = { Kind, Id, Glyph, Color }, Lines = { string }, Choices = {
--             { Id, Text, Icon?, Kind? } }, Quest = QuestView? }   or { NpcId, Close = true }
--   "OpenScreen" { Screen = "Abilities" | "Stash", NpcId }   (the client opens AbilitiesUi; for "Stash" it sends
--             OnlineAction OpenStash, which InventoryService handles)
--   "Npcs" { Hidden = { npcId } }   NPCs gone for this hero (HiddenIf conditions); on GetState and flag changes
-- API (server):
--   NpcService.Start()
--   NpcService.Position(npcId) -> Vector3?           world position (feet) once spawned
--   NpcService.ZoneOf(npcId) -> zoneId?
--   NpcService.InRange(player, npcId, range?) -> boolean
--   NpcService.IsHidden(player, npcId) -> boolean
--   NpcService.HasFlag(player, flag) -> boolean, SetFlag(player, flag, on?)
--   NpcService.Check(player, condition) -> boolean   (Npcs.lua Condition)
--   NpcService.Show(player, npcId)                    re-opens that NPC's Root (when in range)
--   NpcService.Close(player)
--   NpcService.Talked                                 Signal (player, npcId)
-- Calls (lazy, optional): WorldService.GetZone, ProfileService.Active/MarkDirty, QuestService.{State, DialogEntries,
--   Accept, TurnIn, Publish}, VendorService.Open(player, vendorId, npcId).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getWorldService = OnlineNet.Lazy("Online/WorldService")
local getQuestService = OnlineNet.Lazy("Online/QuestService")
local getVendorService = OnlineNet.Lazy("Online/VendorService")

local NpcService = {}
NpcService.Talked = Signal.new() -- (player, npcId)

local NPC_TAG = "OnlineNpc"
local POLL = 1

local Npcs: any = nil
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Online.Npcs)
	if ok then
		Npcs = result
	else
		warn(`[NpcService] Shared/Online/Npcs failed to load: {result}`)
	end
end

type Spawned = { Def: any, Position: Vector3, Part: BasePart, ZoneId: string }
type Choice = { Text: string, Icon: string?, Kind: string?, Run: (() -> any)? }
type Session = { NpcId: string, Choices: { Choice } }

local spawned: { [string]: Spawned } = {} -- npcId -> anchor
local zoneFolders: { [string]: Instance } = {} -- zoneId -> its Npcs folder
local sessions: { [Player]: Session } = {}
local started = false
local warned: { [string]: boolean } = {}

local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn("[NpcService] " .. message)
	end
end

local function call(module: any, fn: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[fn]) ~= "function" then
		return false, nil
	end
	local ok, result = pcall(module[fn], ...)
	if not ok then
		warnOnce("call:" .. fn, `{fn} failed: {result}`)
	end
	return ok, result
end

----------------------------------------------------------------------------------------------------
-- Hero data
----------------------------------------------------------------------------------------------------

local function heroOf(player: Player): any
	local ps = getProfileService()
	if not ps then
		return nil
	end
	local ok, loaded = call(ps, "IsLoaded", player)
	if ok and loaded == false then
		return nil
	end
	local _, hero = call(ps, "Active", player)
	return if type(hero) == "table" then hero else nil
end

local function npcData(hero: any): any
	if type(hero.Npcs) ~= "table" then
		hero.Npcs = {}
	end
	local data = hero.Npcs
	if type(data.Flags) ~= "table" then
		data.Flags = {}
	end
	if type(data.Met) ~= "table" then
		data.Met = {}
	end
	return data
end

local function markDirty(player: Player)
	call(getProfileService(), "MarkDirty", player)
end

function NpcService.HasFlag(player: Player, flag: string): boolean
	local hero = heroOf(player)
	return hero ~= nil and npcData(hero).Flags[flag] == true
end

local function publishNpcs(player: Player)
	local hidden = {}
	if Npcs and heroOf(player) then
		for id in Npcs.Defs do
			if NpcService.IsHidden(player, id) then
				table.insert(hidden, id)
			end
		end
	end
	OnlineNet.Fire(player, "Npcs", { Hidden = hidden })
end

function NpcService.SetFlag(player: Player, flag: string, on: boolean?)
	local hero = heroOf(player)
	if not hero or type(flag) ~= "string" then
		return
	end
	local flags = npcData(hero).Flags
	local value = if on == false then nil else true
	if flags[flag] ~= value then
		flags[flag] = value
		markDirty(player)
		publishNpcs(player)
		call(getQuestService(), "Publish", player)
	end
end

local function questState(player: Player, questId: string): string
	local _, state = call(getQuestService(), "State", player, questId)
	return if type(state) == "string" then state else "Locked"
end

function NpcService.Check(player: Player, cond: any): boolean
	if type(cond) ~= "table" then
		return true
	end
	if cond.Done and questState(player, cond.Done) ~= "Done" then
		return false
	end
	if cond.NotDone and questState(player, cond.NotDone) == "Done" then
		return false
	end
	if cond.Active then
		local s = questState(player, cond.Active)
		if s ~= "Active" and s ~= "Ready" then
			return false
		end
	end
	if cond.Ready and questState(player, cond.Ready) ~= "Ready" then
		return false
	end
	if cond.Flag and not NpcService.HasFlag(player, cond.Flag) then
		return false
	end
	if cond.NotFlag and NpcService.HasFlag(player, cond.NotFlag) then
		return false
	end
	if cond.MinLevel then
		local hero = heroOf(player)
		if not hero or (tonumber(hero.Level) or 1) < cond.MinLevel then
			return false
		end
	end
	return true
end

function NpcService.IsHidden(player: Player, npcId: string): boolean
	local def = Npcs and Npcs.Get(npcId)
	if not def then
		return true
	end
	return def.HiddenIf ~= nil and NpcService.Check(player, def.HiddenIf)
end

----------------------------------------------------------------------------------------------------
-- Spawning
----------------------------------------------------------------------------------------------------

local function zoneIds(): { string }
	local ids = {}
	if Npcs then
		local seen = {}
		for _, def in Npcs.Defs do
			if not seen[def.Zone] then
				seen[def.Zone] = true
				table.insert(ids, def.Zone)
			end
		end
	end
	return ids
end

local function spawnZone(zone: any)
	local zoneFolder = zone.Folder
	local folder = Instance.new("Folder")
	folder.Name = "Npcs"
	for _, def in Npcs.ForZone(zone.Id) do
		if def.Spawn == false then
			continue -- a main-story escort: StoryService places and moves its own anchor
		end
		local world = if type(zone.World) == "function" then zone.World(def.Position) else nil
		if typeof(world) ~= "Vector3" then
			local origin = if typeof(zone.Origin) == "Vector3" then zone.Origin else Vector3.zero
			world = Vector3.new(origin.X + def.Position.X, zone.FloorY or origin.Y, origin.Z + def.Position.Z)
		end
		local feet = Vector3.new(world.X, tonumber(zone.FloorY) or world.Y, world.Z)
		local yaw = math.rad(def.Yaw or 0)
		local figure = if type(Npcs.FigureOf) == "function" then Npcs.FigureOf(def) else (if type(def.Look) == "table" then def.Look else {})
		local isBoard = figure.Kind == "Board"
		local part = Instance.new("Part")
		part.Name = def.Id
		part.Anchored = true
		part.CanCollide = true
		part.CanTouch = false
		part.CanQuery = false
		part.CastShadow = false
		part.Transparency = 1
		part.Size = if isBoard then Vector3.new(6, 6, 1.2) else Vector3.new(2.4, 6, 2.4)
		part.CFrame = CFrame.new(feet + Vector3.new(0, 3, 0)) * CFrame.Angles(0, yaw, 0)
		part:SetAttribute("NpcId", def.Id)
		part:SetAttribute("NpcName", def.Name)
		part:SetAttribute("NpcTitle", def.Title)
		part:SetAttribute("Role", def.Role)
		part:SetAttribute("ZoneId", zone.Id)
		part:SetAttribute("Yaw", def.Yaw or 0)
		part.Parent = folder
		CollectionService:AddTag(part, NPC_TAG)
		spawned[def.Id] = { Def = def, Position = feet, Part = part, ZoneId = zone.Id }
	end
	folder.Parent = zoneFolder
	zoneFolders[zone.Id] = folder
end

local function pollZones()
	if not Npcs then
		return
	end
	local world = getWorldService()
	if not world or type(world.GetZone) ~= "function" then
		return
	end
	for _, zoneId in zoneIds() do
		local ok, zone = pcall(world.GetZone, zoneId)
		if ok and type(zone) == "table" and zone.Built and typeof(zone.Folder) == "Instance" and zone.Folder.Parent then
			local folder = zoneFolders[zoneId]
			if not folder or folder.Parent ~= zone.Folder then
				-- first build, or the zone was rebuilt (a new folder): (re)place every NPC of the zone
				if folder then
					folder:Destroy()
				end
				local built, err = pcall(spawnZone, zone)
				if not built then
					warnOnce("spawn:" .. zoneId, `spawning the NPCs of {zoneId} failed: {err}`)
					zoneFolders[zoneId] = Instance.new("Folder") -- don't retry every second; a rebuild retries
					zoneFolders[zoneId].Parent = zone.Folder
				end
			end
		end
	end
end

function NpcService.Position(npcId: string): Vector3?
	local s = spawned[npcId]
	return if s and s.Part.Parent then s.Position else nil
end

function NpcService.ZoneOf(npcId: string): string?
	local def = Npcs and Npcs.Get(npcId)
	return def and def.Zone
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and (character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart)
	return if root and root:IsA("BasePart") then root else nil
end

function NpcService.InRange(player: Player, npcId: string, range: number?): boolean
	local s = spawned[npcId]
	if not s or not s.Part.Parent then
		return false
	end
	if player:GetAttribute("InWorld") ~= true then
		return false
	end
	local zone = player:GetAttribute("OnlineZone")
	if zone ~= nil and zone ~= s.ZoneId then
		return false
	end
	local root = rootOf(player)
	if not root then
		return false
	end
	local d = root.Position - s.Position
	return Vector3.new(d.X, 0, d.Z).Magnitude <= (range or (Npcs and Npcs.ServerRange) or 15) and math.abs(d.Y) < 30
end

----------------------------------------------------------------------------------------------------
-- Dialogs
----------------------------------------------------------------------------------------------------

local function closeDialog(player: Player, npcId: string?)
	local session = sessions[player]
	sessions[player] = nil
	if session or npcId then
		OnlineNet.Fire(player, "Dialog", { NpcId = npcId or (session and session.NpcId), Close = true })
	end
end

function NpcService.Close(player: Player)
	closeDialog(player)
end

local function portraitOf(def: any): any
	local p = def.Portrait or {}
	return { Kind = p.Kind or "Npc", Id = p.Id or def.Id, Glyph = p.Glyph or Npcs.RoleGlyph(def.Role), Color = p.Color }
end

-- Sends a runtime node { Lines, Quest?, Choices = { Choice } } and remembers its choices.
local function present(player: Player, def: any, node: any)
	local choices: { Choice } = {}
	for _, c in node.Choices or {} do
		table.insert(choices, c)
	end
	if not node.NoLeave then
		table.insert(choices, { Text = "Farewell.", Icon = "×", Kind = "Leave" })
	end
	local lines = {}
	for _, line in node.Lines or {} do
		if type(line) == "string" then
			table.insert(lines, line)
		end
	end
	if #lines == 0 then
		table.insert(lines, "...")
	end
	local view = {}
	for i, c in choices do
		view[i] = { Id = tostring(i), Text = c.Text, Icon = c.Icon, Kind = c.Kind }
	end
	sessions[player] = { NpcId = def.Id, Choices = choices }
	OnlineNet.Fire(player, "Dialog", {
		NpcId = def.Id,
		Name = def.Name,
		Title = def.Title,
		Role = def.Role,
		Portrait = portraitOf(def),
		Lines = lines,
		Choices = view,
		Quest = node.Quest,
	})
end

local buildNode: (player: Player, def: any, nodeId: string, first: boolean?) -> any

-- The result of running a choice: "Root" / a node id string -> that data node; a table -> a runtime node; nil -> close.
local function follow(player: Player, def: any, result: any)
	if result == nil or result == false then
		closeDialog(player)
		return
	end
	if type(result) == "string" then
		-- (an NPC who just left for this hero, e.g. a flag set by the line before, says nothing more)
		if NpcService.IsHidden(player, def.Id) or not NpcService.InRange(player, def.Id, (Npcs.ServerRange or 15) + 6) then
			closeDialog(player)
			return
		end
		present(player, def, buildNode(player, def, result))
	elseif type(result) == "table" then
		present(player, def, result)
	end
end

local function runAction(player: Player, def: any, action: any): any
	local kind = action.Kind
	if kind == "OpenScreen" then
		OnlineNet.Fire(player, "OpenScreen", { Screen = action.Screen, NpcId = def.Id })
		return nil
	elseif kind == "Stash" then
		OnlineNet.Fire(player, "OpenScreen", { Screen = "Stash", NpcId = def.Id })
		return nil
	elseif kind == "Shop" then
		local vendors = getVendorService()
		if not vendors then
			OnlineNet.Toast(player, "The merchant isn't trading right now.", "Warn")
			return "Root"
		end
		call(vendors, "Open", player, action.Vendor, def.Id)
		return nil
	elseif kind == "GiveQuest" then
		call(getQuestService(), "Accept", player, action.Quest, def.Id)
		return "Root"
	elseif kind == "CompleteQuest" then
		call(getQuestService(), "TurnIn", player, action.Quest, def.Id)
		return "Root"
	elseif kind == "SetFlag" then
		NpcService.SetFlag(player, action.Flag, true)
		return "Root"
	elseif kind == "Close" then
		return nil
	end
	return "Root"
end

-- A data node (Npcs.lua) for this hero: lines and choices filtered by their conditions; Root adds the quest entries.
buildNode = function(player: Player, def: any, nodeId: string, first: boolean?): any
	local data = def.Dialog and (def.Dialog[nodeId] or def.Dialog.Root) or { Lines = { "..." } }
	local isRoot = nodeId == "Root" or not def.Dialog or def.Dialog[nodeId] == nil
	local lines = {}
	local source = if isRoot and first and data.First then data.First else data.Lines
	for _, line in source or {} do
		if type(line) == "string" then
			table.insert(lines, line)
		elseif type(line) == "table" and type(line.Text) == "string" and NpcService.Check(player, line.If) then
			table.insert(lines, line.Text)
		end
	end
	local choices: { Choice } = {}
	if isRoot and not data.NoQuests then
		local _, entries = call(getQuestService(), "DialogEntries", player, def.Id)
		for _, entry in (if type(entries) == "table" then entries else {}) do
			table.insert(choices, {
				Text = entry.Text,
				Icon = entry.Icon,
				Kind = entry.Kind,
				Run = function()
					return if type(entry.Open) == "function" then entry.Open() else "Root"
				end,
			})
		end
	end
	for _, c in data.Choices or {} do
		if NpcService.Check(player, c.If) then
			table.insert(choices, {
				Text = c.Text,
				Icon = c.Icon,
				Kind = if c.Action then c.Action.Kind else nil,
				Run = function()
					if c.Action then
						return runAction(player, def, c.Action)
					end
					return c.Goto or "Root"
				end,
			})
		end
	end
	return { Lines = lines, Choices = choices, NoLeave = data.NoLeave }
end

function NpcService.Show(player: Player, npcId: string)
	local def = Npcs and Npcs.Get(npcId)
	if def and heroOf(player) and NpcService.InRange(player, npcId, (Npcs.ServerRange or 15) + 6) then
		present(player, def, buildNode(player, def, "Root"))
	end
end

local function onTalk(player: Player, npcId: any)
	if not Npcs or not OnlineNet.IsString(npcId, 40) then
		return
	end
	local def = Npcs.Get(npcId)
	local hero = heroOf(player)
	if not def or not hero then
		return
	end
	if NpcService.IsHidden(player, npcId) then
		return
	end
	if not NpcService.InRange(player, npcId) then
		OnlineNet.Toast(player, "You need to be closer to talk.", "Warn")
		return
	end
	local met = npcData(hero).Met
	local first = met[npcId] ~= true
	present(player, def, buildNode(player, def, "Root", first))
	if first then
		met[npcId] = true
		markDirty(player)
	end
	NpcService.Talked:Fire(player, npcId)
end

local function onChoice(player: Player, npcId: any, choiceId: any)
	local session = sessions[player]
	if not session or not OnlineNet.IsString(npcId, 40) or session.NpcId ~= npcId then
		return
	end
	local index = tonumber(choiceId)
	if not (OnlineNet.IsInt(index, 1, #session.Choices)) then
		return
	end
	local def = Npcs and Npcs.Get(npcId)
	if not def or not NpcService.InRange(player, npcId, (Npcs.ServerRange or 15) + 6) then
		closeDialog(player)
		return
	end
	local choice = session.Choices[index :: number]
	sessions[player] = nil -- a choice is spent once; the next node gives new ones
	if choice.Kind == "Leave" or not choice.Run then
		closeDialog(player, npcId)
		return
	end
	local ok, result = pcall(choice.Run)
	if not ok then
		warnOnce("choice", `dialog choice failed: {result}`)
		closeDialog(player, npcId)
		return
	end
	if result == nil or result == false then
		closeDialog(player, npcId)
		return
	end
	follow(player, def, result)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function NpcService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()
	OnlineNet.On("Talk", onTalk)
	OnlineNet.On("DialogChoice", onChoice)
	OnlineNet.On("DialogClose", function(player)
		sessions[player] = nil
	end)
	OnlineNet.On("GetState", publishNpcs)
	Players.PlayerRemoving:Connect(function(player)
		sessions[player] = nil
	end)
	local function watch(player: Player)
		player:GetAttributeChangedSignal("InWorld"):Connect(function()
			sessions[player] = nil
			if player:GetAttribute("InWorld") == true then
				task.delay(1, publishNpcs, player)
			end
		end)
	end
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	task.spawn(function()
		while true do
			local ok, err = pcall(pollZones)
			if not ok then
				warnOnce("poll", `zone poll failed: {err}`)
			end
			-- a player who wandered off ends the conversation
			for player, session in sessions do
				if player.Parent ~= Players then
					sessions[player] = nil
				elseif not NpcService.InRange(player, session.NpcId, (Npcs and Npcs.ShopRange) or 22) then
					closeDialog(player)
				end
			end
			task.wait(POLL)
		end
	end)
end

return NpcService
