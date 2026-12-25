-- Pantheon Online main story (roblox/ONLINE.md "Main Story: The Shattered Pantheon"): runs the MAIN quest track of
-- Shared/Online/Story on top of QuestService.
--  * Auto-accept: the first unfinished main quest is accepted as soon as QuestService calls it Available (its
--    Requires done, MinLevel reached); checked on entering the world, on every main quest completion, on level-ups and
--    every few seconds. A new hero's first-quest popup (QuestService's auto-offer) is skipped: the story starts itself.
--  * Scenes: a main quest's Scene plays once when accepted (the opening is m1_awaken's), a step's Scene when that step
--    begins, an act's EndScene when it ends (VIII "finale", IX "epilogue"); each id once per hero (Hero.Story.Seen). OnlineEvent "StoryScene" { Id }.
--  * Escort objectives: StoryService places the escort's NPC anchor (tag "OnlineNpc", NpcId "<npc>_<userId>", NpcDef,
--    Follow, NoTalk; NpcView draws and follows it) at the leg it has reached; it walks the Path while its hero is
--    within ESCORT_NEAR, waits for them (and for its ambushers to die), and says its Say lines on the way
--    (OnlineEvent "StoryBark" { Npc, Name, Text }). Each leg is one progress point; ambushes spawn at a leg's start.
--  * Defend objectives: standing inside the ring counts seconds (one progress point per second held); waves of the
--    objective's mobs rise round it every Every seconds; leaving the ring pauses it; on success the rest withdraw.
--  * StoryBoss objectives: a personal story boss (Story.Bosses) rises when its hero comes within BOSS_RANGE of its
--    spot; it is stunned through its intro (OnlineEvent "StoryBossIntro" { Key, Name, Epithet, Model, Full }: the full
--    camera intro the first time, a name card after). Its death credits every hero near it on that objective. It
--    leaves when its hero has been away (or done) for BOSS_IDLE seconds.
--  * First hour (ONLINE.md "First 15 minutes"): a quest with Since = questId is skipped by a hero who already has that
--    quest (old saves); a step's SceneDelay holds its Scene back; a StoryBoss objective's RaiseAfter holds the boss back
--    (s after the step began). A boss with Hold rises held (Stunned, its Adds too, the hero Invulnerable) while that
--    scene plays, released on StorySceneDone. A boss with Ember: when its health, the hero's or the fight's length
--    crosses the line, the boss is held, the hero healed, the Ember scene plays with the class's god (Story.EmberGods,
--    or the pledged patron), then PatronService.Borrow gives the hero that god's Champion Form and a burst hits every
--    enemy near. Telemetry onboarding steps: ColossusRises, ChampionForm (ColossusDefeated / FirstRide elsewhere).
--  * Flags: a quest's SetFlag on completion, a step's SetFlag when that step is done (NpcService.SetFlag: freed gods
--    appear). Codex pages: Rewards.Lore -> Hero.Story.Codex. Chapters: the act's last quest -> Hero.Story.Acts and
--    OnlineEvent "StoryChapter" { Act, Numeral, Title, Codex = { Id, Title }?, Next = { Numeral, Title }? }.
--  * OnlineEvent "Story" { Done = { questId }, Current = questId?, Next = { Id, Name, MinLevel, Act }?, Acts = { [n] =
--    true }, Codex = { id }, Choices = { [key] = id }, Finished } (on GetState / StoryGet and every change).
-- Hero data: Hero.Story = { Seen = { [sceneId] = true }, Pending = { [sceneId] = true } (an act intro waiting for its
--   zone), Acts = { ["n"] = true }, Choices = { [key] = id }, Codex = { [codexId] = true } } (ProfileService saves it). Quest progress stays in Hero.Quests.
-- OnlineAction handled: StoryGet(), StorySceneDone(id).
-- Debug (ServerStorage.DebugCommand:Invoke, Studio): StoryGoto(playerName?, act, quest?) (jump: earlier main quests
--   done, level raised, travels there), StoryComplete(playerName?) (finishes the current step / turns in),
--   StoryReset(playerName?), CutscenePlay(playerName?, sceneId), StoryState(playerName?), StoryBoss(playerName?) (raise
--   the current story boss now, wherever you stand).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local OnlineNet = require(script.Parent.OnlineNet)

local Story: any = nil
local Quests: any = nil
local Npcs: any = nil
local MobsData: any = nil
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Online.Story)
	if ok then
		Story = result
	else
		warn(`[StoryService] Shared/Online/Story failed to load: {result}`)
	end
	ok, result = pcall(require, ReplicatedStorage.Shared.Online.Quests)
	Quests = if ok then result else nil
	ok, result = pcall(require, ReplicatedStorage.Shared.Online.Npcs)
	Npcs = if ok then result else nil
	ok, result = pcall(require, ReplicatedStorage.Shared.Trials.Mobs)
	MobsData = if ok then result else nil
end

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getQuestService = OnlineNet.Lazy("Online/QuestService")
local getWorldService = OnlineNet.Lazy("Online/WorldService")
local getNpcService = OnlineNet.Lazy("Online/NpcService")
local getProgressionService = OnlineNet.Lazy("Online/ProgressionService")
local getMobService = OnlineNet.Lazy("Trials/MobService")
local getCombatService = OnlineNet.Lazy("CombatService")
local getInteractables = OnlineNet.Lazy("Online/InteractablesService")
local getPatronService = OnlineNet.Lazy("Online/PatronService")
local getTelemetry = OnlineNet.Lazy("Online/Telemetry")
local getCharacterState = OnlineNet.Lazy("CharacterStateService")
local Classes: any = nil
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Online.Classes)
	Classes = if ok then result else nil
end

local StoryService = {}

local TICK = 0.25
local SYNC_EVERY = 3
local ESCORT_SPEED = 8 -- studs / s
local ESCORT_NEAR = 26 -- the escort walks while its hero is this close
local BOSS_RANGE = 85
local BOSS_IDLE = 60
local BOSS_INTRO_STUN = 3.6
local HOLD_MAX = 16 -- s: a held boss is released at the latest after this (a scene never acknowledged)
local EMBER_BURST_RADIUS = 26
local NPC_TAG = "OnlineNpc"

local started = false
local warned: { [string]: boolean } = {}
local rng = Random.new()

type Escort = { Key: string, QuestId: string, Index: number, Step: number, ZoneId: string, Anchor: BasePart, Pos: Vector3, Ambushed: { [number]: boolean }, Mobs: { Model }, WaitToast: number, Said: { [number]: boolean } }
type Defend = { Key: string, QuestId: string, Index: number, Step: number, ZoneId: string, Center: Vector3, Mobs: { Model }, NextWave: number, Accum: number, Inside: boolean, Started: boolean }
type Boss = { Key: string, Model: Model, ZoneId: string, Owner: Player, IdleSince: number?, Adds: { Model }, Since: number, Ember: string? }

local escorts: { [Player]: Escort } = {}
local defends: { [Player]: Defend } = {}
local bosses: { [Player]: Boss } = {}
local stepAt: { [Player]: { Key: string, At: number } } = {} -- when the current main quest step began
local playing: { [Player]: string } = {} -- the scene sent last and not acknowledged yet
type Hold = { Scene: string, Models: { Model }, Hero: Model?, OnDone: (() -> ())?, Token: number }
local holds: { [Player]: Hold } = {}
local holdToken = 0

local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn("[StoryService] " .. message)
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

local function markDirty(player: Player)
	call(getProfileService(), "MarkDirty", player)
end

local function setOf(t: any): { [string]: boolean }
	local out = {}
	if type(t) == "table" then
		for k, v in t do
			if type(k) == "string" and v == true then
				out[k] = true
			end
		end
	end
	return out
end

-- Hero.Story, created / repaired in place.
local function storyOf(hero: any): any
	local s = if type(hero.Story) == "table" then hero.Story else {}
	hero.Story = s
	s.Seen = setOf(s.Seen)
	s.Acts = setOf(s.Acts)
	s.Codex = setOf(s.Codex)
	s.Pending = setOf(s.Pending)
	local choices = {}
	if type(s.Choices) == "table" then
		for k, v in s.Choices do
			if type(k) == "string" and type(v) == "string" then
				choices[k] = v
			end
		end
	end
	s.Choices = choices
	return s
end

local function questsOf(hero: any): any
	local q = if type(hero.Quests) == "table" then hero.Quests else nil
	return q
end

local function doneSet(hero: any): { [string]: boolean }
	local q = questsOf(hero)
	return if q and type(q.Done) == "table" then q.Done else {}
end

local function activeSet(hero: any): { [string]: any }
	local q = questsOf(hero)
	return if q and type(q.Active) == "table" then q.Active else {}
end

local function inWorld(player: Player): boolean
	return player.Parent == Players and player:GetAttribute("InWorld") == true
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function getZone(zoneId: string?): any
	local _, zone = call(getWorldService(), "GetZone", zoneId)
	return if type(zone) == "table" then zone else nil
end

local function zoneWorld(zone: any, p: Vector3): Vector3
	if type(zone.World) == "function" then
		local ok, result = pcall(zone.World, p)
		if ok and typeof(result) == "Vector3" then
			return Vector3.new(result.X, zone.FloorY or result.Y, result.Z)
		end
	end
	local origin = if typeof(zone.Origin) == "Vector3" then zone.Origin else Vector3.zero
	return Vector3.new(origin.X + p.X, zone.FloorY or origin.Y, origin.Z + p.Z)
end

local function freeSpot(zone: any, point: Vector3, radius: number): Vector3
	local ok, p = call(getInteractables(), "FreeSpot", zone, point, radius)
	if ok and typeof(p) == "Vector3" then
		return p
	end
	return Vector3.new(point.X, zone.FloorY or point.Y, point.Z)
end

----------------------------------------------------------------------------------------------------
-- Publishing, scenes, flags
----------------------------------------------------------------------------------------------------

local function currentMain(hero: any): (any, boolean)
	-- (def of the active or next main quest, whether it is active)
	if not Quests then
		return nil, false
	end
	local done = doneSet(hero)
	local active = activeSet(hero)
	for _, def in Quests.Main() do
		if active[def.Id] then
			return def, true
		end
		local since = def.Since
		local skipped = type(since) == "string" and (done[since] == true or active[since] ~= nil)
		if done[def.Id] ~= true and not skipped then
			return def, false
		end
	end
	return nil, false
end

function StoryService.Publish(player: Player)
	local hero = heroOf(player)
	if not hero or not Story or not Quests then
		return
	end
	local s = storyOf(hero)
	local done = {}
	local doneMap = doneSet(hero)
	for _, def in Quests.Main() do
		if doneMap[def.Id] == true then
			table.insert(done, def.Id)
		end
	end
	local codex = {}
	for id in s.Codex do
		table.insert(codex, id)
	end
	table.sort(codex)
	local acts = {}
	for key in s.Acts do
		acts[key] = true
	end
	local def, isActive = currentMain(hero)
	OnlineNet.Fire(player, "Story", {
		Done = done,
		Current = if def and isActive then def.Id else nil,
		Next = if def and not isActive then { Id = def.Id, Name = def.Name, MinLevel = def.MinLevel or 1, Act = def.Act } else nil,
		Acts = acts,
		Codex = codex,
		Choices = table.clone(s.Choices),
		Finished = def == nil,
	})
end

local function playScene(player: Player, sceneId: string, force: boolean?, extra: any?)
	local hero = heroOf(player)
	if not hero or not Story or not Story.Scenes[sceneId] then
		return
	end
	local s = storyOf(hero)
	if s.Seen[sceneId] and not force then
		return
	end
	-- an act's intro waits for its zone (the camera looks at that zone's town)
	local where = Story.Scenes[sceneId].Zone
	if type(where) == "string" and not force then
		local zone = getZone(where)
		if player:GetAttribute("OnlineZone") ~= where or not (zone and zone.Built) then
			s.Pending[sceneId] = true
			markDirty(player)
			return
		end
	end
	s.Pending[sceneId] = nil
	s.Seen[sceneId] = true
	markDirty(player)
	local data: any = { Id = sceneId }
	for k, v in extra or {} do
		data[k] = v
	end
	playing[player] = sceneId
	OnlineNet.Fire(player, "StoryScene", data)
end

local function onboarding(player: Player, step: string)
	call(getTelemetry(), "Onboarding", player, step)
end

local function setFlag(player: Player, flag: any)
	if type(flag) == "string" then
		call(getNpcService(), "SetFlag", player, flag, true)
	end
end

----------------------------------------------------------------------------------------------------
-- Auto-accept
----------------------------------------------------------------------------------------------------

local syncing: { [Player]: boolean } = {}

function StoryService.Sync(player: Player)
	if syncing[player] or not inWorld(player) or not Quests then
		return
	end
	local hero = heroOf(player)
	local quests = getQuestService()
	if not hero or not quests then
		return
	end
	syncing[player] = true
	local def, isActive = currentMain(hero)
	if def and not isActive then
		local _, state = call(quests, "State", player, def.Id)
		if state == "Available" then
			call(quests, "Accept", player, def.Id)
		end
	end
	-- scenes waiting for their zone
	local s = storyOf(hero)
	for sceneId in s.Pending do
		local where = Story.Scenes[sceneId] and Story.Scenes[sceneId].Zone
		if type(where) ~= "string" then
			s.Pending[sceneId] = nil
		elseif player:GetAttribute("OnlineZone") == where then
			playScene(player, sceneId)
			break
		end
	end
	-- the story starts itself: no first-quest popup for a new hero
	local q = questsOf(hero)
	if q and q.AutoOffered ~= true and (doneSet(hero)["m1_awaken"] or activeSet(hero)["m1_awaken"]) then
		q.AutoOffered = true
		markDirty(player)
	end
	syncing[player] = nil
end

----------------------------------------------------------------------------------------------------
-- Mobs
----------------------------------------------------------------------------------------------------

local function spawnMob(zone: any, mobId: string, position: Vector3, level: number, opts: any): Model?
	local mobs = getMobService()
	if not mobs or type(mobs.Spawn) ~= "function" then
		return nil
	end
	if not (MobsData and MobsData.Defs and MobsData.Defs[mobId]) then
		warnOnce("mob:" .. mobId, `unknown mob {mobId}`)
		return nil
	end
	local ok, model = pcall(mobs.Spawn, mobId, position, {
		Region = zone.Region,
		Level = level,
		World = true,
		Leash = opts.Leash,
		SafeZones = zone.SafeZones,
		HealthMult = Leveling.MobHealthMult(level, mobId) * (opts.HealthMult or 1),
		DamageMult = Leveling.MobDamageMult(level, mobId) * (opts.DamageMult or 1),
	})
	if not ok or typeof(model) ~= "Instance" then
		warnOnce("spawn:" .. mobId, `spawning {mobId} failed: {model}`)
		return nil
	end
	model:SetAttribute("ZoneId", zone.Id)
	return model
end

local function despawn(model: Model?)
	if model and model.Parent then
		local mobs = getMobService()
		if mobs and type(mobs.Despawn) == "function" then
			pcall(mobs.Despawn, model)
		else
			model:Destroy()
		end
	end
end

local function alive(model: Model?): boolean
	if not model or not model.Parent then
		return false
	end
	local combat = getCombatService()
	if combat and type(combat.IsAlive) == "function" then
		local ok, result = pcall(combat.IsAlive, model)
		return ok and result == true
	end
	return true
end

local function pruneMobs(list: { Model })
	for i = #list, 1, -1 do
		if not alive(list[i]) then
			table.remove(list, i)
		end
	end
end

local function heroLevel(player: Player): number
	return math.clamp(math.floor(tonumber(player:GetAttribute("OnlineLevel")) or 1), 1, Leveling.MaxLevel or 80)
end

local function waveAround(zone: any, center: Vector3, distance: number, mobIds: { string }, count: number, level: number, leashRadius: number): { Model }
	local out = {}
	if type(mobIds) ~= "table" or #mobIds == 0 then
		return out
	end
	for _ = 1, count do
		local angle = rng:NextNumber(0, math.pi * 2)
		local at = center + Vector3.new(math.cos(angle) * distance, 0, math.sin(angle) * distance)
		local spot = freeSpot(zone, at, 3)
		local model = spawnMob(zone, mobIds[rng:NextInteger(1, #mobIds)], spot, level, { Leash = { Center = center, Radius = leashRadius } })
		if model then
			model:SetAttribute("StoryMob", true)
			table.insert(out, model)
		end
	end
	return out
end

----------------------------------------------------------------------------------------------------
-- Escorts
----------------------------------------------------------------------------------------------------

local function endEscort(player: Player, delay: number?)
	local e = escorts[player]
	if not e then
		return
	end
	escorts[player] = nil
	local anchor = e.Anchor
	for _, mob in e.Mobs do
		task.delay(3, despawn, mob)
	end
	task.delay(delay or 0, function()
		if anchor.Parent then
			anchor:Destroy()
		end
	end)
end

local function bark(player: Player, npcKey: string, npcDef: any, text: string)
	OnlineNet.Fire(player, "StoryBark", { Npc = npcKey, Name = npcDef and npcDef.Name or "", Text = text })
end

local function escortTick(player: Player, o: any, dt: number)
	local objective = o.Objective
	local def = o.Def
	local zoneId = objective.Zone or def.Zone
	local key = `{o.QuestId}:{o.Index}:{o.Step}`
	local e = escorts[player]
	if e and e.Key ~= key then
		endEscort(player)
		e = nil
	end
	if player:GetAttribute("OnlineZone") ~= zoneId then
		if e then
			endEscort(player)
		end
		return
	end
	local zone = getZone(zoneId)
	local path = objective.Path
	if not zone or not zone.Built or type(path) ~= "table" or #path < 2 then
		return
	end
	local npcDef = Npcs and Npcs.Get(objective.Npc)
	local leg = math.clamp(o.Have + 1, 1, #path - 1) -- walking from path[leg] to path[leg + 1]
	if not e then
		local start = zoneWorld(zone, path[leg])
		local anchor = Instance.new("Part")
		anchor.Name = `{objective.Npc}_{player.UserId}`
		anchor.Size = Vector3.new(2, 6, 2)
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.Transparency = 1
		anchor.CFrame = CFrame.new(start + Vector3.new(0, 3, 0))
		anchor:SetAttribute("NpcId", anchor.Name)
		anchor:SetAttribute("NpcDef", objective.Npc)
		anchor:SetAttribute("NpcName", npcDef and npcDef.Name or objective.Npc)
		anchor:SetAttribute("NpcTitle", npcDef and npcDef.Title or "")
		anchor:SetAttribute("Role", "Flavour")
		anchor:SetAttribute("ZoneId", zoneId)
		anchor:SetAttribute("Yaw", 0)
		anchor:SetAttribute("Follow", true)
		anchor:SetAttribute("NoTalk", true)
		anchor:SetAttribute("EscortOwner", player.UserId)
		anchor.Parent = zone.Folder
		CollectionService:AddTag(anchor, NPC_TAG)
		e = { Key = key, QuestId = o.QuestId, Index = o.Index, Step = o.Step, ZoneId = zoneId, Anchor = anchor, Pos = start, Ambushed = {}, Mobs = {}, WaitToast = 0, Said = {} }
		escorts[player] = e
		if type(objective.Say) == "table" and objective.Say[1] then
			e.Said[0] = true
			bark(player, anchor.Name, npcDef, objective.Say[1])
		end
	end
	assert(e)
	pruneMobs(e.Mobs)
	local root = rootOf(player)
	if not root then
		return
	end
	-- an ambush at the start of this leg (once)
	local ambush = type(objective.Ambush) == "table" and objective.Ambush[leg]
	if ambush and not e.Ambushed[leg] then
		local near = flat(root.Position - e.Pos).Magnitude <= ESCORT_NEAR
		if near then
			e.Ambushed[leg] = true
			local target = zoneWorld(zone, path[leg + 1])
			local dir = flat(target - e.Pos)
			local ahead = e.Pos + (if dir.Magnitude > 0.1 then dir.Unit * 18 else Vector3.zero)
			local level = math.max(def.Level or 1, heroLevel(player) - 1)
			for _, mob in waveAround(zone, ahead, 8, ambush, 2, level, 50) do
				table.insert(e.Mobs, mob)
			end
			local say = objective.Say
			if type(say) == "table" and say[2] and not e.Said[leg] then
				e.Said[leg] = true
				bark(player, e.Anchor.Name, npcDef, say[2])
			end
		end
	end
	local target = zoneWorld(zone, path[leg + 1])
	local toTarget = flat(target - e.Pos)
	local heroDist = flat(root.Position - e.Pos).Magnitude
	if #e.Mobs > 0 then
		return -- cowering until the ambush is dealt with
	end
	if heroDist > ESCORT_NEAR then
		if os.clock() - e.WaitToast > 12 then
			e.WaitToast = os.clock()
			OnlineNet.Toast(player, `{npcDef and npcDef.Name or "Your escort"} waits for you.`, "Info")
		end
		return
	end
	local step = ESCORT_SPEED * dt
	if toTarget.Magnitude <= step + 0.5 then
		e.Pos = Vector3.new(target.X, e.Pos.Y, target.Z)
		e.Anchor.CFrame = CFrame.new(e.Pos + Vector3.new(0, 3, 0))
		local last = leg + 1 >= #path
		if last and type(objective.Say) == "table" and objective.Say[#objective.Say] then
			bark(player, e.Anchor.Name, npcDef, objective.Say[#objective.Say])
		end
		call(getQuestService(), "AddProgress", player, o.QuestId, o.Index, 1)
		if last then
			endEscort(player, 8)
		end
		return
	end
	local dir = toTarget.Unit
	e.Pos += dir * step
	e.Anchor.CFrame = CFrame.new(e.Pos + Vector3.new(0, 3, 0))
	e.Anchor:SetAttribute("Yaw", math.deg(math.atan2(dir.X, dir.Z)))
end

-- QuestService's Escort marker: the escort's current spot.
local function escortMarker(player: Player, def: any, entry: any, index: number, _objective: any): (Vector3?, number?)
	local e = escorts[player]
	if e and e.QuestId == def.Id and e.Index == index and e.Step == entry.Step and e.Anchor.Parent then
		return e.Pos, 8
	end
	return nil, nil
end

----------------------------------------------------------------------------------------------------
-- Defends
----------------------------------------------------------------------------------------------------

local function endDefend(player: Player, success: boolean?)
	local d = defends[player]
	if not d then
		return
	end
	defends[player] = nil
	for _, mob in d.Mobs do
		if success then
			task.delay(1 + rng:NextNumber(0, 1.2), despawn, mob)
		else
			task.delay(10, despawn, mob)
		end
	end
	if success then
		OnlineNet.Fire(player, "StoryBark", { Name = "", Text = "The dark withdraws." })
	end
end

local function defendTick(player: Player, o: any, dt: number)
	local objective = o.Objective
	local def = o.Def
	local zoneId = objective.Zone or def.Zone
	local key = `{o.QuestId}:{o.Index}:{o.Step}`
	local d = defends[player]
	if d and d.Key ~= key then
		endDefend(player)
		d = nil
	end
	if player:GetAttribute("OnlineZone") ~= zoneId then
		if d then
			endDefend(player)
		end
		return
	end
	local zone = getZone(zoneId)
	if not zone or not zone.Built or typeof(objective.Position) ~= "Vector3" then
		return
	end
	local center = zoneWorld(zone, objective.Position)
	if not d then
		d = { Key = key, QuestId = o.QuestId, Index = o.Index, Step = o.Step, ZoneId = zoneId, Center = center, Mobs = {}, NextWave = 0, Accum = 0, Inside = false, Started = false }
		defends[player] = d
	end
	assert(d)
	pruneMobs(d.Mobs)
	local root = rootOf(player)
	if not root then
		return
	end
	local radius = tonumber(objective.Radius) or 18
	-- a hero who died or walked off (respawned in town) drops the hold: the waves would otherwise pile up to the cap
	-- at the ring while they're away, and a new hero walks back into 10 mobs (progress so far is kept)
	if d.Started and flat(root.Position - center).Magnitude > radius + 100 then
		endDefend(player)
		return
	end
	local inside = flat(root.Position - center).Magnitude <= radius
	if inside ~= d.Inside then
		d.Inside = inside
		if inside and not d.Started then
			d.Started = true
			OnlineNet.Fire(player, "StoryBark", { Name = "", Text = "Hold the ring! They are coming." })
		elseif not inside and d.Started then
			OnlineNet.Toast(player, "Back into the ring to keep holding it.", "Warn")
		end
	end
	if not d.Started then
		return
	end
	-- waves keep coming while the hold lasts, inside or not
	d.NextWave -= dt
	if d.NextWave <= 0 and #d.Mobs < 10 then
		d.NextWave = tonumber(objective.Every) or 10
		local level = math.max(def.Level or 1, heroLevel(player) - 1)
		for _, mob in waveAround(zone, center, radius + 14, objective.Waves, tonumber(objective.PerWave) or 2, level, radius + 45) do
			table.insert(d.Mobs, mob)
		end
	end
	if inside then
		d.Accum += dt
		if d.Accum >= 1 then
			local whole = math.floor(d.Accum)
			d.Accum -= whole
			local need = math.max(math.floor(tonumber(objective.Count) or 1), 1)
			local finishing = o.Have + whole >= need
			call(getQuestService(), "AddProgress", player, o.QuestId, o.Index, whole, "Held")
			if finishing then
				endDefend(player, true)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Story bosses
----------------------------------------------------------------------------------------------------

-- Holds (first hour): models stunned and the hero untouchable while a scene plays; released when the client says the
-- scene is done (StorySceneDone), or after HOLD_MAX.
local function releaseHold(player: Player, skipDone: boolean?)
	local h = holds[player]
	if not h then
		return
	end
	holds[player] = nil
	local states = getCharacterState()
	for _, model in h.Models do
		if model.Parent then
			call(states, "Remove", model, "Stunned")
		end
	end
	if h.Hero and h.Hero.Parent then
		call(states, "Remove", h.Hero, "Invulnerable")
	end
	if h.OnDone and not skipDone then
		task.spawn(h.OnDone)
	end
end

local function hold(player: Player, sceneId: string, models: { Model }, onDone: (() -> ())?)
	releaseHold(player, true)
	holdToken += 1
	local token = holdToken
	local combat = getCombatService()
	for _, model in models do
		call(combat, "ApplyStatus", nil, model, "Stunned", HOLD_MAX)
	end
	local hero = player.Character
	if hero then
		call(combat, "ApplyStatus", nil, hero, "Invulnerable", HOLD_MAX)
	end
	holds[player] = { Scene = sceneId, Models = models, Hero = hero, OnDone = onDone, Token = token }
	task.delay(HOLD_MAX - 0.5, function()
		local h = holds[player]
		if h and h.Token == token then
			releaseHold(player)
		end
	end)
end

local function endBoss(player: Player)
	local b = bosses[player]
	if not b then
		return
	end
	bosses[player] = nil
	local h = holds[player]
	if h and table.find(h.Models, b.Model) then
		releaseHold(player, true)
	end
	despawn(b.Model)
	for _, add in b.Adds do
		despawn(add)
	end
end

-- The god who answers in an Ember scene: the pledged patron, else the class's own (Story.EmberGods).
local function emberGod(player: Player, hero: any): string
	local character = player.Character
	local patron = character and character:GetAttribute("Patron")
	if typeof(patron) == "string" and patron ~= "" then
		return patron
	end
	local class = Classes and hero and Classes.Of(hero)
	return (class and Story.EmberGods and Story.EmberGods[class])
		or (class and Classes and Classes.DefaultBody(class))
		or "Khepri"
end

local function healthOf(model: Model?): (number, number)
	-- CombatService keeps the real numbers in the Health / MaxHealth attributes (a hero's Humanoid stays at 100/100,
	-- so reading it never saw the hero drop and the Ember only fired once the hero had died)
	local attrHealth = model and tonumber(model:GetAttribute("Health"))
	local attrMax = model and tonumber(model:GetAttribute("MaxHealth"))
	if attrHealth and attrMax and attrMax > 0 then
		return attrHealth, attrMax
	end
	local combat = getCombatService()
	local c = model and combat and type(combat.Get) == "function" and combat.Get(model)
	local humanoid = (c and c.Humanoid) or (model and model:FindFirstChildOfClass("Humanoid"))
	if humanoid and humanoid.MaxHealth > 0 then
		return humanoid.Health, humanoid.MaxHealth
	end
	return 1, 1
end

-- The god's form begins: PatronService.Borrow, and a burst through every enemy near the hero.
local function startEmber(player: Player, b: Boss, ember: any, god: string)
	if b.Ember == "Done" then
		return
	end
	b.Ember = "Done"
	local character = player.Character
	if not character or not inWorld(player) then
		return
	end
	call(getPatronService(), "Borrow", player, god, {
		Duration = ember.Duration, Damage = ember.Damage, MoveSpeed = ember.MoveSpeed, Cooldown = ember.Cooldown,
		Guard = ember.Guard,
	})
	onboarding(player, "ChampionForm")
	local combat = getCombatService()
	local root = rootOf(player)
	if combat and root and type(combat.GetCombatants) == "function" then
		local ok, list = pcall(combat.GetCombatants)
		for model, c in (if ok and type(list) == "table" then list else {}) do
			if model == character or not c.Alive or not c.Root then
				continue
			end
			if flat(c.Root.Position - root.Position).Magnitude > EMBER_BURST_RADIUS then
				continue
			end
			local _, canHit = call(combat, "CanAffect", character, model, "Enemies")
			if not canHit then
				continue
			end
			local _, max = healthOf(model)
			local share = if model == b.Model then (tonumber(ember.Burst) or 0.15) else 0.8
			-- unsourced: the hero's damage filters (the borrowed form's +200%, gear) would turn 15% into ~60%
			call(combat, "ApplyDamage", { Target = model, Amount = max * share, AbilityId = "Patron_EmberBurst" })
		end
	end
	OnlineNet.Fire(player, "StoryBark", { Name = god, Text = "Strike while I am with you, ember!" })
end

local function triggerEmber(player: Player, b: Boss, ember: any)
	b.Ember = "Scene"
	local hero = heroOf(player)
	local god = emberGod(player, hero)
	local character = player.Character
	local combat = getCombatService()
	if character then
		local _, max = healthOf(character)
		call(combat, "Heal", nil, character, max, "Patron")
	end
	local sceneId = ember.Scene
	local seen = hero and storyOf(hero).Seen[sceneId] == true
	if type(sceneId) ~= "string" or not Story.Scenes[sceneId] or seen then
		startEmber(player, b, ember, god)
		return
	end
	local models = { b.Model }
	for _, add in b.Adds do
		if alive(add) then
			table.insert(models, add)
		end
	end
	hold(player, sceneId, models, function()
		startEmber(player, b, ember, god)
	end)
	playScene(player, sceneId, false, { God = god, Away = b.Model }) -- (Away: the scene's camera keeps clear of it)
end

local function raiseBoss(player: Player, key: string, zone: any, at: Vector3?): Model?
	local boss = Story.Bosses[key]
	if not boss then
		return nil
	end
	local spot = at or freeSpot(zone, zoneWorld(zone, boss.Position), 6)
	local model = spawnMob(zone, boss.MobId, spot, boss.Level, {
		Leash = { Center = spot, Radius = 70 },
		HealthMult = boss.HealthMult or 0.5,
		DamageMult = boss.DamageMult or 0.85,
	})
	if not model then
		return nil
	end
	model.Name = boss.Name
	model:SetAttribute("EventNamed", boss.Name)
	model:SetAttribute("EventTitle", boss.Epithet)
	model:SetAttribute("StoryBoss", key)
	model:SetAttribute("StoryOwner", player.UserId)
	-- its retinue
	local adds: { Model } = {}
	local spec = boss.Adds
	if type(spec) == "table" and type(spec.Mob) == "string" then
		local count = math.max(math.floor(tonumber(spec.Count) or 0), 0)
		for i = 1, count do
			local angle = (i / math.max(count, 1)) * math.pi * 2 + rng:NextNumber(-0.3, 0.3)
			local p = freeSpot(zone, spot + Vector3.new(math.cos(angle) * 11, 0, math.sin(angle) * 11), 3)
			local add = spawnMob(zone, spec.Mob, p, boss.Level, {
				Leash = { Center = spot, Radius = 60 },
				HealthMult = spec.HealthMult or 0.5,
				DamageMult = spec.DamageMult or 0.5,
			})
			if add then
				add:SetAttribute("StoryMob", true)
				add:SetAttribute("StoryOwner", player.UserId)
				table.insert(adds, add)
			end
		end
	end
	local b: Boss = { Key = key, Model = model, ZoneId = zone.Id, Owner = player, Adds = adds, Since = os.clock() }
	bosses[player] = b
	local hero = heroOf(player)
	local full = true
	if hero then
		local s = storyOf(hero)
		full = s.Seen["boss_" .. key] ~= true
		s.Seen["boss_" .. key] = true
		markDirty(player)
	end
	-- held through its rise scene (Hold), else through its intro
	local holding = type(boss.Hold) == "string" and playing[player] == boss.Hold
	if holding then
		local models = { model }
		for _, add in adds do
			table.insert(models, add)
		end
		hold(player, boss.Hold, models, function()
			b.Since = os.clock()
		end)
	else
		local combat = getCombatService()
		call(combat, "ApplyStatus", nil, model, "Stunned", BOSS_INTRO_STUN)
		for _, add in adds do
			call(combat, "ApplyStatus", nil, add, "Stunned", BOSS_INTRO_STUN)
		end
	end
	if boss.Ember then
		onboarding(player, "SetPiece")
	end
	OnlineNet.Fire(player, "StoryBossIntro", { Key = key, Name = boss.Name, Epithet = boss.Epithet, Model = model, Full = full and not holding, Color = boss.Color })
	return model
end

local function bossTick(player: Player, o: any)
	local key = o.Objective.Boss
	local boss = Story and Story.Bosses[key]
	if not boss then
		return
	end
	local b = bosses[player]
	if b and (b.Key ~= key or not alive(b.Model)) then
		bosses[player] = nil
		if b.Key ~= key then
			despawn(b.Model)
		end
		for _, add in b.Adds do
			task.delay(2, despawn, add)
		end
		b = nil
	end
	if b then
		b.IdleSince = nil
		-- the Ember (first hour): the god answers when the boss, the hero or the clock crosses the line
		local ember = boss.Ember
		-- a retry (the hero fell, the boss reset to full): the god answers again (its scene is seen: no second scene)
		if type(ember) == "table" and b.Ember == "Done" and not holds[player] and player.Character
			and player.Character:GetAttribute("FormBody") == nil
		then
			local health, max = healthOf(b.Model)
			if health >= max then
				b.Ember = nil
				b.Since = os.clock()
			end
		end
		if type(ember) == "table" and b.Ember == nil and not holds[player] then
			local health, max = healthOf(b.Model)
			local heroHealth, heroMax = healthOf(player.Character)
			if health / max <= (tonumber(ember.At) or 0.5)
				or heroHealth / heroMax <= (tonumber(ember.HeroAt) or 0)
				or os.clock() - b.Since >= (tonumber(ember.After) or math.huge)
			then
				triggerEmber(player, b, ember)
			end
		end
		return
	end
	if player:GetAttribute("OnlineZone") ~= boss.Zone then
		return
	end
	-- held back a moment after its step began (the rise lands inside the step's scene)
	local raiseAfter = tonumber(o.Objective.RaiseAfter)
	local s = stepAt[player]
	if raiseAfter and s and s.Key == `{o.QuestId}:{o.Step}` and os.clock() - s.At < raiseAfter then
		return
	end
	local zone = getZone(boss.Zone)
	local root = rootOf(player)
	if not zone or not zone.Built or not root then
		return
	end
	local spot = zoneWorld(zone, boss.Position)
	if flat(root.Position - spot).Magnitude <= BOSS_RANGE then
		raiseBoss(player, key, zone, nil)
	end
end

local function onMobDied(model: Model, _killer: Model?, _mobId: any, runId: any)
	if runId ~= nil or typeof(model) ~= "Instance" then
		return
	end
	local key = model:GetAttribute("StoryBoss")
	if type(key) ~= "string" then
		return
	end
	local at = model:GetPivot().Position
	local quests = getQuestService()
	for _, player in Players:GetPlayers() do
		local b = bosses[player]
		if b and b.Model == model then
			bosses[player] = nil
			for _, add in b.Adds do
				task.delay(1.5 + rng:NextNumber(0, 1), despawn, add)
			end
		end
		local root = rootOf(player)
		if not root or flat(root.Position - at).Magnitude > 160 or not inWorld(player) then
			continue
		end
		local _, list = call(quests, "Objectives", player)
		for _, o in (if type(list) == "table" then list else {}) do
			if o.Objective.Type == "StoryBoss" and o.Objective.Boss == key then
				call(quests, "AddProgress", player, o.QuestId, o.Index, 1, "Defeated")
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- The tick
----------------------------------------------------------------------------------------------------

local function tickPlayer(player: Player, dt: number)
	local quests = getQuestService()
	local _, list = call(quests, "Objectives", player)
	list = if type(list) == "table" then list else {}
	local escort, defend, boss = nil, nil, nil
	for _, o in list do
		local t = o.Objective.Type
		if t == "Escort" and not escort then
			escort = o
		elseif t == "Defend" and not defend then
			defend = o
		elseif t == "StoryBoss" and not boss then
			boss = o
		end
	end
	if escort then
		escortTick(player, escort, dt)
	elseif escorts[player] then
		endEscort(player, 6)
	end
	if defend then
		defendTick(player, defend, dt)
	elseif defends[player] then
		endDefend(player)
	end
	if boss then
		bossTick(player, boss)
	else
		local b = bosses[player]
		if b then
			b.IdleSince = b.IdleSince or os.clock()
			if os.clock() - b.IdleSince > BOSS_IDLE or not alive(b.Model) then
				endBoss(player)
			end
		end
	end
	-- a story boss whose hero wandered off (another zone, or far away) leaves after a while
	local b = bosses[player]
	if b and boss then
		local root = rootOf(player)
		local away = player:GetAttribute("OnlineZone") ~= b.ZoneId or not root
			or (b.Model.Parent ~= nil and flat(root.Position - b.Model:GetPivot().Position).Magnitude > 220)
		if away then
			b.IdleSince = b.IdleSince or os.clock()
			if os.clock() - b.IdleSince > BOSS_IDLE then
				endBoss(player)
			end
		end
	end
end

local function clearPlayer(player: Player)
	endEscort(player)
	endDefend(player)
	endBoss(player)
	releaseHold(player, true)
	playing[player] = nil
	stepAt[player] = nil
end

----------------------------------------------------------------------------------------------------
-- Quest signals
----------------------------------------------------------------------------------------------------

local function onAccepted(player: Player, questId: string)
	local def = Quests and Quests.Get(questId)
	if not def or def.Kind ~= "Main" then
		return
	end
	if type(def.Scene) == "string" then
		playScene(player, def.Scene)
	end
	StoryService.Publish(player)
end

local function onStepChanged(player: Player, questId: string, step: number)
	local def = Quests and Quests.Get(questId)
	if not def or def.Kind ~= "Main" then
		return
	end
	if step > 1 then
		local before = def.Steps[step - 1]
		if before and before.SetFlag then
			setFlag(player, before.SetFlag)
		end
	end
	stepAt[player] = { Key = `{questId}:{step}`, At = os.clock() }
	local now = def.Steps[step]
	if now and type(now.Scene) == "string" then
		local delay = tonumber(now.SceneDelay) or 0
		if delay > 0 then
			task.delay(delay, function()
				if player.Parent == Players and inWorld(player) then
					playScene(player, now.Scene)
				end
			end)
		else
			playScene(player, now.Scene)
		end
	end
end

local function onCompleted(player: Player, questId: string)
	local def = Quests and Quests.Get(questId)
	if not def or def.Kind ~= "Main" or not Story then
		return
	end
	local hero = heroOf(player)
	if not hero then
		return
	end
	local s = storyOf(hero)
	local last = def.Steps[#def.Steps]
	if last and last.SetFlag then
		setFlag(player, last.SetFlag)
	end
	setFlag(player, def.SetFlag)
	local lore = def.Rewards and def.Rewards.Lore
	if type(lore) == "string" and Story.Codex[lore] then
		s.Codex[lore] = true
	end
	local act = Story.Acts[def.Act]
	if act and act.Last == questId and not s.Acts[tostring(act.N)] then
		s.Acts[tostring(act.N)] = true
		if act.Codex and Story.Codex[act.Codex] then
			s.Codex[act.Codex] = true
		end
		local nextAct = Story.Acts[act.N + 1]
		local page = act.Codex and Story.Codex[act.Codex]
		task.delay(4.5, function() -- after the quest's rewards card
			if player.Parent ~= Players then
				return
			end
			OnlineNet.Fire(player, "StoryChapter", {
				Act = act.N, Numeral = act.Numeral, Title = act.Title,
				Codex = if page then { Id = act.Codex, Title = page.Title } else nil,
				Next = if nextAct then { Numeral = nextAct.Numeral, Title = nextAct.Title, Level = nextAct.Levels[1] } else nil,
			})
			-- wave 9: an act can close on its own scene (VIII: "finale", IX: "epilogue"); the last act defaults to "finale"
			local endScene = act.EndScene or (if not nextAct then "finale" else nil)
			if endScene and Story.Scenes[endScene] then
				task.delay(6, playScene, player, endScene)
			end
		end)
	end
	markDirty(player)
	task.delay(1.2, function()
		if player.Parent == Players then
			StoryService.Sync(player)
			StoryService.Publish(player)
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

local function targetPlayer(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

local function findMain(act: any, quest: any): any
	local list = Quests.Main()
	if type(quest) == "string" and Quests.Get(quest) and Quests.Get(quest).Kind == "Main" then
		return Quests.Get(quest)
	end
	local a = tonumber(act) or 1
	local n = tonumber(quest) or 1
	for _, def in list do
		if def.Act == a and def.Order == n then
			return def
		end
	end
	return nil
end

local function debugGoto(name: any, act: any, quest: any): string
	local player = targetPlayer(name)
	local hero = player and heroOf(player)
	if not player or not hero or not Quests then
		return "no player / hero"
	end
	local target = findMain(act, quest)
	if not target then
		return `no main quest at act {act}, quest {quest}`
	end
	local q = hero.Quests
	if type(q) ~= "table" then
		hero.Quests = { Active = {}, Done = {} }
		q = hero.Quests
	end
	q.Active = if type(q.Active) == "table" then q.Active else {}
	q.Done = if type(q.Done) == "table" then q.Done else {}
	q.AutoOffered = true
	local s = storyOf(hero)
	clearPlayer(player)
	for _, def in Quests.Main() do
		q.Active[def.Id] = nil
		if def.Index < target.Index then
			q.Done[def.Id] = true
			for _, step in def.Steps do
				setFlag(player, step.SetFlag)
			end
			setFlag(player, def.SetFlag)
			if def.Scene then
				s.Seen[def.Scene] = true
			end
			local lore = def.Rewards and def.Rewards.Lore
			if type(lore) == "string" then
				s.Codex[lore] = true
			end
		else
			q.Done[def.Id] = nil
		end
	end
	for _, a in Story.Acts do
		if a.N < target.Act then
			s.Acts[tostring(a.N)] = true
			s.Codex[a.Codex] = true
		else
			s.Acts[tostring(a.N)] = nil
		end
	end
	if heroLevel(player) < (target.MinLevel or 1) then
		call(getProgressionService(), "SetLevel", player, target.MinLevel or 1)
	end
	markDirty(player)
	-- travel to the act's zone (the quest's first objective zone)
	local objective = target.Steps[1] and target.Steps[1].Objectives[1]
	local zoneId = (objective and objective.Zone) or target.Zone
	if objective and objective.Type == "StoryBoss" then
		local boss = Story.Bosses[objective.Boss]
		zoneId = boss and boss.Zone or zoneId
	elseif objective and not objective.Zone and type(objective.Npc) == "string" and Npcs then
		local npc = Npcs.Get(objective.Npc)
		zoneId = npc and npc.Zone or zoneId
	end
	if player:GetAttribute("OnlineZone") ~= zoneId then
		call(getWorldService(), "TravelTo", player, zoneId)
	end
	task.delay(1, function()
		StoryService.Sync(player)
		StoryService.Publish(player)
		call(getQuestService(), "PublishSoon", player)
	end)
	return `story at {target.Id} ("{target.Name}", act {target.Act}) in {zoneId}`
end

local function debugComplete(name: any): string
	local player = targetPlayer(name)
	local hero = player and heroOf(player)
	local quests = getQuestService()
	if not player or not hero or not quests then
		return "no player / hero"
	end
	local def, isActive = currentMain(hero)
	if not def or not isActive then
		return "no active main quest"
	end
	local entry = activeSet(hero)[def.Id]
	if entry and entry.Ready then
		call(quests, "TurnIn", player, def.Id, def.TurnIn)
		return `turned in {def.Id}`
	end
	local _, list = call(quests, "Objectives", player)
	local n = 0
	for _, o in (if type(list) == "table" then list else {}) do
		if o.QuestId == def.Id then
			if o.Objective.Type == "Choice" and type(o.Objective.Options) == "table" and o.Objective.Options[1] then
				local s = storyOf(hero)
				s.Choices[o.Objective.Key or "debug"] = o.Objective.Options[1].Id
			end
			call(quests, "AddProgress", player, def.Id, o.Index, Quests.Need(o.Objective))
			n += 1
		end
	end
	clearPlayer(player)
	return `{def.Id}: finished {n} objective(s) of step {entry and entry.Step or "?"}`
end

local function debugReset(name: any): string
	local player = targetPlayer(name)
	local hero = player and heroOf(player)
	if not player or not hero or not Quests then
		return "no player / hero"
	end
	clearPlayer(player)
	local q = hero.Quests
	if type(q) == "table" then
		for _, def in Quests.Main() do
			if type(q.Active) == "table" then
				q.Active[def.Id] = nil
			end
			if type(q.Done) == "table" then
				q.Done[def.Id] = nil
			end
		end
	end
	hero.Story = {}
	local npc = hero.Npcs
	if type(npc) == "table" and type(npc.Flags) == "table" then
		for flag in npc.Flags do
			if type(flag) == "string" and string.sub(flag, 1, 6) == "story_" then
				npc.Flags[flag] = nil
			end
		end
	end
	-- republish the hidden NPCs (SetFlag only publishes on a change)
	call(getNpcService(), "SetFlag", player, "story_reset", true)
	call(getNpcService(), "SetFlag", player, "story_reset", false)
	markDirty(player)
	task.delay(0.5, function()
		StoryService.Sync(player)
		StoryService.Publish(player)
		call(getQuestService(), "PublishSoon", player)
	end)
	return "story reset"
end

local function debugState(name: any): any
	local player = targetPlayer(name)
	local hero = player and heroOf(player)
	if not player or not hero then
		return "no player / hero"
	end
	local def, isActive = currentMain(hero)
	local entry = def and activeSet(hero)[def.Id]
	local s = storyOf(hero)
	local acts = {}
	for k in s.Acts do
		table.insert(acts, k)
	end
	table.sort(acts)
	return {
		Current = def and def.Id, Active = isActive, Step = entry and entry.Step, Progress = entry and entry.Progress,
		Ready = entry and entry.Ready, Acts = table.concat(acts, ","), Choices = s.Choices,
		Escort = escorts[player] and escorts[player].Key, Defend = defends[player] and defends[player].Key,
		Boss = bosses[player] and bosses[player].Key,
	}
end

local function registerDebug()
	if not OnlineNet.IsStudio then
		return
	end
	local training = OnlineNet.Lazy("TrainingService")()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	training.RegisterDebugCommand("StoryGoto", debugGoto)
	training.RegisterDebugCommand("StoryComplete", debugComplete)
	training.RegisterDebugCommand("StoryReset", debugReset)
	training.RegisterDebugCommand("StoryState", debugState)
	training.RegisterDebugCommand("CutscenePlay", function(name: any, sceneId: any)
		local player = targetPlayer(name)
		if not player or type(sceneId) ~= "string" then
			return "usage: CutscenePlay(playerName?, sceneId)"
		end
		if Story and Story.Bosses[sceneId] then
			local zone = getZone(player:GetAttribute("OnlineZone"))
			local root = rootOf(player)
			if zone and root then
				local look = root.CFrame.LookVector
				raiseBoss(player, sceneId, zone, root.Position + flat(look).Unit * 30)
				return "boss intro " .. sceneId
			end
			return "not in the world"
		end
		if not (Story and Story.Scenes[sceneId]) then
			return `no scene {sceneId}`
		end
		playScene(player, sceneId, true)
		return "playing " .. sceneId
	end)
	training.RegisterDebugCommand("StoryBoss", function(name: any)
		local player = targetPlayer(name)
		local hero = player and heroOf(player)
		if not player or not hero then
			return "no player"
		end
		local _, list = call(getQuestService(), "Objectives", player)
		for _, o in (if type(list) == "table" then list else {}) do
			if o.Objective.Type == "StoryBoss" then
				local zone = getZone(player:GetAttribute("OnlineZone"))
				local root = rootOf(player)
				if zone and root then
					endBoss(player)
					raiseBoss(player, o.Objective.Boss, zone, root.Position + flat(root.CFrame.LookVector).Unit * 30)
					return "raised " .. o.Objective.Boss
				end
			end
		end
		return "no story boss objective"
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function StoryService.Start()
	if started or not Story or not Quests then
		return
	end
	started = true
	OnlineNet.Start()
	OnlineNet.On("GetState", function(player)
		task.delay(0.5, StoryService.Publish, player)
	end)
	OnlineNet.On("StoryGet", StoryService.Publish)
	OnlineNet.On("StorySceneDone", function(player, id)
		-- scenes are marked seen when they're sent; the ack ends a hold on that scene (first hour)
		if typeof(id) ~= "string" then
			return
		end
		if playing[player] == id then
			playing[player] = nil
		end
		local h = holds[player]
		if h and h.Scene == id then
			releaseHold(player)
		end
	end)

	local quests = getQuestService()
	if quests then
		if quests.Accepted then
			quests.Accepted:Connect(onAccepted)
		end
		if quests.Completed then
			quests.Completed:Connect(onCompleted)
		end
		if quests.StepChanged then
			quests.StepChanged:Connect(onStepChanged)
		end
		if type(quests.MarkerHooks) == "table" then
			table.insert(quests.MarkerHooks, escortMarker)
		end
	else
		warn("[StoryService] QuestService unavailable; the main story will not run.")
	end
	local mobs = getMobService()
	if mobs and mobs.Died and type(mobs.Died.Connect) == "function" then
		mobs.Died:Connect(onMobDied)
	end
	local progression = getProgressionService()
	if progression and progression.LevelChanged then
		progression.LevelChanged:Connect(function(player)
			task.delay(0.5, StoryService.Sync, player)
		end)
	end

	local function watch(player: Player)
		player:GetAttributeChangedSignal("InWorld"):Connect(function()
			if player:GetAttribute("InWorld") == true then
				task.delay(1.2, function()
					if inWorld(player) then
						StoryService.Sync(player)
						StoryService.Publish(player)
					end
				end)
			else
				clearPlayer(player)
			end
		end)
		player:GetAttributeChangedSignal("OnlineZone"):Connect(function()
			endEscort(player)
			endDefend(player)
		end)
	end
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(function(player)
		clearPlayer(player)
		syncing[player] = nil
		holds[player] = nil
	end)

	registerDebug()

	task.spawn(function()
		local sinceSync = 0
		local last = os.clock()
		while true do
			task.wait(TICK)
			local now = os.clock()
			local dt = math.min(now - last, 1)
			last = now
			sinceSync += dt
			local doSync = sinceSync >= SYNC_EVERY
			if doSync then
				sinceSync = 0
			end
			for _, player in Players:GetPlayers() do
				if inWorld(player) then
					local ok, err = pcall(tickPlayer, player, dt)
					if not ok then
						warnOnce("tick", `tick failed: {err}`)
					end
					if doSync then
						pcall(StoryService.Sync, player)
					end
				end
			end
		end
	end)
end

return StoryService
