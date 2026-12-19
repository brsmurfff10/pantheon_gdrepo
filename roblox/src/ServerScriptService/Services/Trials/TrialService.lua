-- Trials of the Pantheon: parties, the run state machine, rooms, waves, doors, rewards, scaling, downed / revive,
-- run end and Ichor (roblox/TRIALS.md; the contract for the TrialEvent / TrialAction protocol is there).
--
-- Parties: CreateParty / JoinParty / LeaveParty / SetChampion / SetReady; the host's StartRun begins a run once every
-- other member is ready (solo is a party of one; StartRun without a party makes one). Optional AI allies
-- (BotService) fill the party up to Config.Trials.MaxPartySize on team "A".
--
-- A run is one connected dungeon (wave 3, roblox/TRIALS.md "Dungeon overhaul"): one of the realm's layouts
-- (Shared/Trials/Realms Layouts -> Shared/Trials/Dungeons/<id>) built by DungeonBuilder at the run's own offset. Members
-- spawn the way MatchService's VS AI does (TeamService.Set, ChampionId, LoadCharacter,
-- CharacterService.MatchCharacterReady) in the start hall, with the whole dungeon as their MovementValidation region,
-- and walk it continuously. Rooms count along the path (RunState.RoomIndex = the counted depth of the last room
-- entered: Combat / Elite / Choice / Boss; corridors, forks and the start don't count). Phases (RunState.Phase):
--   Exploring   walking the halls (the start, before the first counted room)
--   Fighting    a fight room was entered: its gates sealed, waves of mobs (MobService) spawn at its MobSpawns, the next
--               arriving when the current one is nearly cleared
--   Cleared     the fight room's reward has dropped at its RewardSpot and its gates are open again
--   Choosing    a choice room: each player picks a shop, the fountain or a boon shrine (until the next room)
--   Transition  the dungeon is being built (run start)
--   Ended       the run is over (victory or wipe); everyone goes back to the lobby after Config.Trials.EndDelay
-- Forks: each branch gate shows the reward kind of the room behind it (RunState.Doors). A party member standing on a
-- gate's plate votes for it; a majority commits at once, otherwise once everyone has voted or DoorVoteTimeout after the
-- first vote the leading branch goes (ties: the first voter's). Solo, stepping on a plate commits. The other branch
-- seals for the rest of the run.
-- Death: a fallen champion is downed where they fell; an ally standing within ReviveRadius for ReviveTime brings
-- them back. Death Defiance (Altar) revives in place. Clearing a room gets everyone up. When every player is down
-- the run ends. A player leaving mid-run takes their Ichor so far; the run ends when no players remain.
--
-- Players can't be in a run and a VS AI / ranked match at once: StartRun refuses members MatchService reports busy,
-- and the player attribute InTrial makes MatchService ignore their lobby actions.
--
-- Mobs come from MobService (written separately; required lazily and every call guarded, so this loads without it;
-- without it rooms fill with training dummies on team "Mobs" so the flow can still be played through).
--
-- Pantheon Online dungeon runs (ONLINE.md "Content: Dungeons"; started by Services/Online/DungeonGateService through
-- TrialService.StartOnlineRun): the same run over the same dungeon, with run.Online = the caller's opts table. Every
-- difference is guarded by `run.Online` (menu runs never set it, so they behave exactly as before):
--   party        a private one (never in `parties`, never broadcast); no AI allies; the realm isn't lock-checked; the
--                members may still be InWorld while the dungeon builds (the caller takes them out of the world through
--                Online.Enter(player) just before their run body spawns)
--   members      play their hero's champion (opts.Champions); no Altar bonuses, no Death Defiance, no starting obols,
--                no Mastery; player attribute InOnlineRun = true for the run (GearStatService applies gear and level
--                power while it's set; LootService accepts the run's mobs); Online.Character(player, character) after
--                every spawn (the hero's loadout)
--   mobs         HealthMult / DamageMult = opts.MobPower (the party's level power) x the party-size health scaling,
--                not the per-room scaling; spawned with Level = opts.Level and OnlineRun = true (attribute OnlineRun)
--   run end      no Ichor / clears / Mastery; Online.Finish(run, victory, members) -> extra RunEnd fields (merged in,
--                with Online = true); leaving or closing goes through Online.Exit(player, member, run) instead of the
--                lobby (it returns true when it has put the player back in the world; else they go to the lobby)
-- Online.* hooks are pcall'd; RunState carries Online = true.
-- Rifts (Services/Online/RiftService, ONLINE.md "Endgame loops"): opts.MobHealthPower / MobDamagePower (when given)
-- replace MobPower for mob health / damage; TrialService.EndOnlineRun(runId, victory) ends an Online run early (the
-- Rift Guardian's death).
-- Group content (Services/Online/FinderService + RaidService, ONLINE.md "Dungeon Finder" / "Raids"), all optional:
--   opts.MaxPartySize   more members than Config.Trials.MaxPartySize (a raid's 10)
--   opts.AllyBots       { { ChampionId, Name } }: AI companions that fill missing roles (team "A", revived like
--                       players); Online.Bot(run, member, model) after every companion body spawns
--   Online.Room(run, room) -> "Scripted"   the fight in that room is run by the caller (no waves): it ends it with
--                       TrialService.ClearOnlineRoom(runId)
--   Online.Wipe(run) -> true   every player is down: the caller resets the encounter (ResetOnlineRoom) instead of
--                       the run ending in defeat
--   opts.NoStandRevive  in a scripted room's fight nobody can be stood back up (raid bosses: resurrection only)
--   TrialService.GetRun(runId), ClearOnlineRoom(runId), ResetOnlineRoom(runId, position?),
--   ReviveOnline(runId, model, healthFraction, position?) (Oracle Resurrect on a downed run member)

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local RemoteGuard = require(script.Parent.Parent.RemoteGuard) -- the global per-player remote budget (ONLINE.md "Launch readiness")
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local Boons = require(ReplicatedStorage.Shared.Trials.Boons)
local Realms = require(ReplicatedStorage.Shared.Trials.Realms)
local Altar = require(ReplicatedStorage.Shared.Trials.Altar)
local Services = script.Parent.Parent
local TeamService = require(Services.TeamService)
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local CharacterService = require(Services.CharacterService)
local MovementValidationService = require(Services.MovementValidationService)
local ProjectileService = require(Services.ProjectileService)
local TrainingService = require(Services.TrainingService)
local SpawnService = require(Services.SpawnService)
local PracticeService = require(Services.PracticeService)
local SummonService = require(Services.SummonService)
local RealmBuilder = require(script.Parent.RealmBuilder)
local DungeonBuilder = require(script.Parent.DungeonBuilder)
local BoonService = require(script.Parent.BoonService)
local ProgressService = require(script.Parent.ProgressService)
local MasteryService = require(script.Parent.MasteryService)

local settings = Config.Trials

local TrialService = {}

----------------------------------------------------------------------------------------------------
-- Remotes
----------------------------------------------------------------------------------------------------

local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local function ensureRemote(name: string): RemoteEvent
	local remote = Remotes:FindFirstChild(name)
	if not remote then
		remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = Remotes
	end
	return remote :: RemoteEvent
end

local TrialEvent = ensureRemote("TrialEvent")
local TrialAction = ensureRemote("TrialAction")

----------------------------------------------------------------------------------------------------
-- Types and state
----------------------------------------------------------------------------------------------------

type PartyMember = { Player: Player, ChampionId: string, Ready: boolean }
type Party = { Id: number, Host: Player, Members: { PartyMember }, State: string, Run: any? }

type Offer = { Id: number, Player: Player, Source: string, Choices: { { Id: string, Rarity: string } }, Elite: boolean }
type ShopItem = { Id: string, Kind: string, Price: number, BoonId: string?, Rarity: string?, Sold: boolean }
type Shop = { Id: number, Player: Player, Items: { ShopItem } }

type RunMember = {
	Player: Player?,
	UserId: number?,
	Name: string,
	ChampionId: string,
	IsBot: boolean,
	Slot: number,
	Model: Model?,
	Downed: boolean,
	DownedPosition: Vector3?,
	DownedMark: BasePart?,
	ReviveProgress: number,
	ReviveLeases: { [Player]: number },
	PendingRevive: { Position: Vector3?, Health: number }?,
	DefianceLeft: number,
	DefianceHealth: number,
	DefiancePending: boolean,
	Obols: number,
	Rerolls: number,
	Damage: number,
	Kills: number,
	Left: boolean,
	OfferQueue: { Offer },
	ActiveOffer: Offer?,
}

local parties: { [number]: Party } = {}
local partyOf: { [Player]: Party } = {}
local nextPartyId = 0

local runs: { [number]: any } = {}
local runOfPlayer: { [Player]: any } = {}
local memberOfModel: { [Model]: { Run: any, Member: RunMember } } = setmetatable({}, { __mode = "k" }) :: any
local usedSlots: { [number]: boolean } = {}
local nextRunId = 0
local nextOfferId = 0
local rng = Random.new()
local actionBuckets: { [Player]: { Tokens: number, Last: number } } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

-- The dungeon walk (functions filled in under "Rooms"; a table so the module stays under Luau's 200-local limit).
local Dungeon: { [string]: any } = {}
-- Pantheon Online dungeon-run helpers (header; filled in under "Run lifecycle").
local Online: { [string]: any } = {}

----------------------------------------------------------------------------------------------------
-- Optional services (required lazily, every call guarded)
----------------------------------------------------------------------------------------------------

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(message)
	end
end

local mobModule: any = nil
local function mobService(): any?
	if mobModule == nil then
		local module = script.Parent:FindFirstChild("MobService")
		if not module then
			return nil
		end
		local ok, result = pcall(require, module)
		if not ok then
			warnOnce("mobload", `[TrialService] MobService failed to load: {result}`)
			mobModule = false
			return nil
		end
		mobModule = result
	end
	return if mobModule then mobModule else nil
end

-- Calls MobService.<name>(...) if it exists; returns (ok, result).
local function mobCall(name: string, ...): (boolean, any)
	local mobs = mobService()
	if not mobs or type(mobs[name]) ~= "function" then
		return false, nil
	end
	local ok, result = pcall(mobs[name], ...)
	if not ok then
		warnOnce("mob" .. name .. tostring(result), `[TrialService] MobService.{name} errored: {result}`)
		return false, nil
	end
	return true, result
end

local function botService(): any?
	local module = Services:FindFirstChild("BotService")
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok then result else nil
end

local function matchService(): any?
	local module = Services:FindFirstChild("MatchService")
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok then result else nil
end

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function playableChampion(id: any): boolean
	local champion = typeof(id) == "string" and ChampionDefinitions[id]
	return champion ~= nil and champion ~= false and champion.Playable ~= false
end

local function defaultChampion(player: Player): string
	local id = player:GetAttribute("ChampionId")
	return if playableChampion(id) then id else Config.Combat.DefaultChampion
end

local function key(userId: any): string
	return tostring(userId or 0)
end

local function notice(player: Player, text: string)
	TrialEvent:FireClient(player, "Notice", { Text = text })
end

local function rootOf(model: Model?): BasePart?
	local combatant = CombatService.Get(model)
	return if combatant then combatant.Root else nil
end

-- Seconds a standing AI ally gets to revive a party whose players are all down, before it counts as a wipe.
local BOT_REVIVE_WINDOW = 30

local function memberAlive(member: RunMember): boolean
	return not member.Left and not member.Downed and member.Model ~= nil and member.Model.Parent ~= nil and CombatService.IsAlive(member.Model)
end

local function humans(run): { RunMember }
	local list = {}
	for _, member in run.Members do
		if not member.IsBot and not member.Left then
			table.insert(list, member)
		end
	end
	return list
end

local function audience(run): { Player }
	local list = {}
	for _, member in run.Members do
		if member.Player and not member.Left and member.Player.Parent then
			table.insert(list, member.Player)
		end
	end
	return list
end

local function send(run, kind: string, data: any)
	for _, player in audience(run) do
		TrialEvent:FireClient(player, kind, data)
	end
end

local function memberOf(run, player: Player): RunMember?
	for _, member in run.Members do
		if member.Player == player and not member.Left then
			return member
		end
	end
	return nil
end

local function memberByUserId(run, userId: any): RunMember?
	for _, member in run.Members do
		if member.UserId ~= nil and member.UserId == userId and not member.Left then
			return member
		end
	end
	return nil
end

local function realmOf(run)
	return Realms.Realms[run.RealmId]
end

-- The party size mob scaling uses (health, wave budget, elite count): every human counts 1, every AI ally only
-- Config.Trials.BotScalingWeight (0.5: a bot fights at roughly half a careful player's output and never picks boons),
-- so a solo player who adds allies isn't punished with tankier rooms. Fractional; at least 1.
local function partySize(run): number
	local count = 0
	for _, member in run.Members do
		if not member.Left then
			count += if member.IsBot then (settings.BotScalingWeight or 1) else 1
		end
	end
	return math.max(count, 1)
end

local function rootHeight(character: Model): number
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if humanoid and root and root:IsA("BasePart") then
		return humanoid.HipHeight + root.Size.Y / 2
	end
	return 3
end

local function protect(model: Model?, duration: number)
	if model and CombatService.IsAlive(model) and duration > 0 then
		CharacterStateService.Apply(model, CombatTypes.Status.Invulnerable, duration)
	end
end

----------------------------------------------------------------------------------------------------
-- Party broadcast
----------------------------------------------------------------------------------------------------

local function partyView(party: Party)
	local members = {}
	for _, m in party.Members do
		table.insert(members, {
			UserId = m.Player.UserId,
			Name = m.Player.DisplayName,
			ChampionId = m.ChampionId,
			Ready = m.Ready or m.Player == party.Host,
		})
	end
	return {
		PartyId = party.Id,
		Host = party.Host.UserId,
		Members = members,
		State = party.State,
		MaxSize = settings.MaxPartySize,
	}
end

local function sendPartyList()
	local list = {}
	for _, party in parties do
		if party.State == "Forming" and #party.Members < settings.MaxPartySize then
			table.insert(list, {
				PartyId = party.Id,
				Host = party.Host.UserId,
				HostName = party.Host.DisplayName,
				Count = #party.Members,
				MaxSize = settings.MaxPartySize,
			})
		end
	end
	TrialEvent:FireAllClients("PartyList", { Parties = list })
end

-- Party events go to every client (lobby lists show other parties; a client finds itself in Members).
local function broadcastParty(party: Party)
	TrialEvent:FireAllClients("Party", partyView(party))
	sendPartyList()
end

-- A party that no longer exists: State "Closed" removes it from every client's lists.
local function broadcastPartyClosed(party: Party)
	TrialEvent:FireAllClients("Party", { PartyId = party.Id, Host = party.Host.UserId, Members = {}, State = "Closed" })
	sendPartyList()
end

local function sendNoParty(player: Player)
	if player.Parent then
		TrialEvent:FireClient(player, "Party", { Members = {}, State = "None" })
	end
end

----------------------------------------------------------------------------------------------------
-- Run broadcast
----------------------------------------------------------------------------------------------------

local function runStateData(run)
	local obols, boons, downed, members = {}, {}, {}, {}
	for _, member in run.Members do
		if not member.IsBot then
			obols[key(member.UserId)] = member.Obols
			if member.Player then
				boons[key(member.UserId)] = BoonService.List(member.Player)
			end
			if member.Downed and not member.Left then
				table.insert(downed, member.UserId)
			end
		end
		table.insert(members, {
			UserId = member.UserId,
			Name = member.Name,
			ChampionId = member.ChampionId,
			IsBot = member.IsBot,
			Slot = member.Slot,
			Model = member.Model,
			Downed = member.Downed,
			DownedPosition = member.DownedPosition,
			ReviveProgress = math.round(member.ReviveProgress / settings.ReviveTime * 100) / 100,
			Obols = member.Obols,
			Rerolls = member.Rerolls,
			DeathDefiance = member.DefianceLeft,
			Left = member.Left,
		})
	end
	local doors = {}
	for _, door in run.Doors do
		local votes = 0
		for _, doorId in run.Votes do
			if doorId == door.Id then
				votes += 1
			end
		end
		local voters = {}
		for userId, doorId in run.Votes do
			if doorId == door.Id then
				table.insert(voters, userId)
			end
		end
		table.insert(doors, {
			Id = door.Id,
			Kind = door.Kind,
			Open = door.Open,
			Votes = voters,
			VoteCount = votes,
			Position = door.Top or door.Position,
			Trigger = door.Position,
		})
	end
	local votes = {}
	for userId, doorId in run.Votes do
		votes[key(userId)] = doorId
	end
	local room = run.Room
	local realm = realmOf(run)
	return {
		RunId = run.Id,
		Realm = realm.Name,
		RealmId = run.RealmId,
		RoomIndex = run.RoomIndex,
		RoomCount = #run.Layout,
		Rooms = run.Layout,
		RoomKind = run.RoomKind,
		RoomName = if room then (room.Name or room.Kind) else "",
		Phase = run.Phase,
		Wave = run.Wave,
		WaveCount = run.WaveCount,
		Obols = obols,
		Boons = boons,
		Downed = downed,
		Doors = doors,
		Votes = votes,
		VoteDeadline = run.VoteDeadline,
		Reward = run.Reward and { Kind = run.Reward.Kind, Position = run.Reward.Position, Collected = run.Reward.Collected } or nil,
		Region = if run.Dungeon then { Center = run.Dungeon.Region.Center, HalfSizeX = run.Dungeon.Region.HalfSizeX, HalfSizeZ = run.Dungeon.Region.HalfSizeZ, CornerCut = 0 } else nil,
		RoomId = if room then room.Id else nil,
		-- a choice room's three props ({ Shop, Fountain, Shrine } = floor position): a player uses one by walking up to it
		ChoiceSpots = if room and room.Kind == "Choice" then room.ChoiceSpots else nil,
		Dungeon = Dungeon.view(run),
		Members = members,
		StartedAt = run.StartedAt,
		Kills = run.Kills,
		Host = if run.Party then run.Party.Host.UserId else nil,
		Online = if run.Online then true else nil, -- a Pantheon Online dungeon run (header)
	}
end

-- RunState to every player in the run; Choice is that player's pick in a choice room (nil until they pick).
local function broadcastRun(run)
	if runs[run.Id] ~= run then
		return
	end
	local data = runStateData(run)
	for _, player in audience(run) do
		local view = table.clone(data)
		view.Choice = run.Picked[player]
		TrialEvent:FireClient(player, "RunState", view)
	end
end

----------------------------------------------------------------------------------------------------
-- Offers and shops
----------------------------------------------------------------------------------------------------

local function sendOffer(member: RunMember, offer: Offer)
	if member.Player and member.Player.Parent then
		TrialEvent:FireClient(member.Player, "BoonOffer", {
			OfferId = offer.Id,
			Source = offer.Source,
			Choices = offer.Choices,
			Rerolls = member.Rerolls,
		})
	end
end

-- Queues a boon offer for a player (one is shown at a time; the next follows the pick).
local function offerBoon(run, member: RunMember, source: string, elite: boolean?)
	local player = member.Player
	if not player or member.Left then
		return
	end
	local choices = BoonService.MakeOffer(player, settings.OfferSize, elite == true)
	if #choices == 0 then
		-- every boon is already held: obols instead
		member.Obols += 50
		return
	end
	nextOfferId += 1
	local offer: Offer = { Id = nextOfferId, Player = player, Source = source, Choices = choices, Elite = elite == true }
	if member.ActiveOffer then
		table.insert(member.OfferQueue, offer)
	else
		member.ActiveOffer = offer
		sendOffer(member, offer)
	end
end

local function nextOffer(member: RunMember)
	member.ActiveOffer = table.remove(member.OfferQueue, 1)
	local queued = member.ActiveOffer
	if queued and member.Player then
		-- rolled while an earlier offer was open: re-roll it if a boon in it has since been taken
		for _, choice in queued.Choices do
			if BoonService.Has(member.Player.Character, choice.Id) then
				local fresh = BoonService.MakeOffer(member.Player, #queued.Choices, queued.Elite)
				if #fresh > 0 then
					queued.Choices = fresh
				end
				break
			end
		end
	end
	if member.ActiveOffer then
		sendOffer(member, member.ActiveOffer)
	end
end

local function shopView(shop: Shop)
	local items = {}
	for _, item in shop.Items do
		table.insert(items, { Id = item.Id, Kind = item.Kind, Price = item.Price, BoonId = item.BoonId, Rarity = item.Rarity, Sold = item.Sold })
	end
	return { OfferId = shop.Id, Items = items }
end

local function openShop(run, member: RunMember)
	local player = member.Player :: Player
	local existing = run.Shops[player]
	if existing then
		TrialEvent:FireClient(player, "ShopOffer", shopView(existing))
		return
	end
	nextOfferId += 1
	local items: { ShopItem } = {}
	for i, choice in BoonService.MakeOffer(player, settings.ShopBoons, false) do
		table.insert(items, {
			Id = `Boon{i}`,
			Kind = "Boon",
			Price = settings.ShopPrices[choice.Rarity] or settings.ShopPrices.Common,
			BoonId = choice.Id,
			Rarity = choice.Rarity,
			Sold = false,
		})
	end
	table.insert(items, { Id = "Heal", Kind = "Heal", Price = settings.ShopPrices.Heal, Sold = false })
	table.insert(items, { Id = "MaxHealth", Kind = "MaxHealth", Price = settings.ShopPrices.MaxHealth, Sold = false })
	table.insert(items, { Id = "Reroll", Kind = "Reroll", Price = settings.ShopPrices.Reroll, Sold = false })
	local shop: Shop = { Id = nextOfferId, Player = player, Items = items }
	run.Shops[player] = shop
	TrialEvent:FireClient(player, "ShopOffer", shopView(shop))
end

local function healFraction(model: Model?, fraction: number)
	if model and CombatService.IsAlive(model) then
		local maxHealth = model:GetAttribute("MaxHealth") or 0
		CombatService.Heal(nil, model, maxHealth * fraction)
	end
end

local function addObols(member: RunMember, amount: number): number
	if member.IsBot or member.Left or amount <= 0 then
		return 0
	end
	local mult = if member.Player then BoonService.Stat(member.Player, "ObolMult") else 0
	local gained = math.floor(amount * (1 + mult) + 0.5)
	member.Obols += gained
	return gained
end

----------------------------------------------------------------------------------------------------
-- Mobs
----------------------------------------------------------------------------------------------------

local function mobsFolder(): Folder
	local root = RealmBuilder.GetRoot()
	local folder = root:FindFirstChild("Mobs")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Mobs"
		folder.Parent = root
	end
	return folder :: Folder
end

-- Without MobService: a training dummy on team "Mobs" (stands still), so the run flow can still be played.
local function spawnFallbackMob(run, mobId: string, position: Vector3, options): Model
	local model = SummonService.Spawn({
		Name = mobId,
		TeamId = "Mobs",
		ChampionId = "TrainingDummy",
		Position = position,
		Facing = -Vector3.zAxis,
		MaxHealth = math.round(60 * (options.HealthMult or 1) * (if options.Elite then 4 else 1) * (if options.Boss then 12 else 1)),
		Figure = true,
	})
	model:SetAttribute("IsMob", true)
	model:SetAttribute("MobId", mobId)
	model:SetAttribute("RunId", run.Id)
	if options.Elite then
		model:SetAttribute("Elite", options.Elite)
	end
	if options.Boss then
		model:SetAttribute("Boss", true)
	end
	model.Parent = mobsFolder()
	return model
end

local function spawnMob(run, mobId: string, position: Vector3, options): Model?
	options.Region = run.Room.Region
	options.RunId = run.Id
	if run.Online then
		-- Pantheon Online: the party's level (attribute MobLevel: XP / item level) and the OnlineRun mark (loot)
		options.Level = run.Online.Level
		options.OnlineRun = true
	end
	local ok, model = mobCall("Spawn", mobId, position, options)
	if not ok or typeof(model) ~= "Instance" or not model:IsA("Model") then
		if mobService() then
			-- MobService is there but refused (an unknown id): skip this mob
			if not ok then
				return nil
			end
		end
		model = spawnFallbackMob(run, mobId, position, options)
	end
	run.Mobs[model] = { MobId = mobId, Elite = options.Elite, Boss = options.Boss == true, Wave = run.Wave }
	run.WaveSize += 1
	return model
end

local function aliveMobs(run): number
	local count = 0
	for model in run.Mobs do
		if model.Parent and CombatService.IsAlive(model) then
			count += 1
		else
			run.Mobs[model] = nil
		end
	end
	return count
end

local function despawnMobs(run)
	mobCall("DespawnRun", run.Id)
	for model in run.Mobs do
		if model.Parent then
			local ok = mobCall("Despawn", model)
			if not ok and model.Parent then
				SummonService.Despawn(model)
			end
		end
	end
	table.clear(run.Mobs)
end

-- Where a mob of the wave appears: a room spawn point at least SpawnMinDistance from every party member.
local function mobSpawnPoints(run, count: number): { Vector3 }
	local room = run.Room
	local candidates = table.clone(room.MobSpawns)
	local positions = {}
	for _, member in run.Members do
		local root = memberAlive(member) and rootOf(member.Model)
		if root then
			table.insert(positions, root.Position)
		end
	end
	local far, near = {}, {}
	for _, point in candidates do
		local closest = math.huge
		for _, p in positions do
			closest = math.min(closest, flat(point - p).Magnitude)
		end
		if closest >= settings.SpawnMinDistance then
			table.insert(far, point)
		else
			table.insert(near, { Point = point, Distance = closest })
		end
	end
	table.sort(near, function(a, b)
		return a.Distance > b.Distance
	end)
	local out = {}
	for _ = 1, count do
		local point: Vector3
		if #far > 0 then
			point = table.remove(far, rng:NextInteger(1, #far)) :: Vector3
		elseif #near > 0 then
			point = table.remove(near, 1).Point
		else
			point = room.Center + Vector3.new(rng:NextNumber(-10, 10), 0, rng:NextNumber(-20, -5))
		end
		table.insert(out, point + Vector3.new(rng:NextNumber(-1.5, 1.5), 0, rng:NextNumber(-1.5, 1.5)))
	end
	return out
end

local function scaling(run)
	if run.Online then
		-- Pantheon Online: the party's level power (Leveling.MobPower) instead of the per-room scaling; the party-size
		-- health scaling stays
		local power = tonumber(run.Online.MobPower) or 1
		-- rifts (RiftService): MobHealthPower / MobDamagePower when given (the tier scales health and damage apart)
		local healthPower = tonumber(run.Online.MobHealthPower) or power
		local damagePower = tonumber(run.Online.MobDamagePower) or power
		return healthPower * (1 + settings.HealthScalePerExtraPlayer * (partySize(run) - 1)), damagePower
	end
	local index = run.RoomIndex
	local health = (1 + settings.HealthScalePerRoom * index) * (1 + settings.HealthScalePerExtraPlayer * (partySize(run) - 1))
	local damage = 1 + settings.DamageScalePerRoom * index
	return health, damage
end

-- Fills a wave budget with mobs the room index allows.
local function rollWave(run, budget: number): { string }
	local realm = realmOf(run)
	local eligible = {}
	for id, info in realm.Mobs do
		if run.RoomIndex >= info.MinRoom then
			table.insert(eligible, { Id = id, Cost = info.Cost })
		end
	end
	table.sort(eligible, function(a, b)
		return a.Id < b.Id
	end)
	local wave = {}
	local remaining = budget
	local guard = 0
	while remaining > 0.5 and #wave < 14 and guard < 60 do
		guard += 1
		local affordable = {}
		for _, entry in eligible do
			if entry.Cost <= remaining + 0.01 then
				table.insert(affordable, entry)
			end
		end
		if #affordable == 0 then
			break
		end
		local pick = affordable[rng:NextInteger(1, #affordable)]
		table.insert(wave, pick.Id)
		remaining -= pick.Cost
	end
	if #wave == 0 then
		table.insert(wave, "sand_wraith")
	end
	return wave
end

-- The room's waves: { { {MobId, Elite?, Boss?} } }.
local function planWaves(run): { { any } }
	local realm = realmOf(run)
	local budget = realm.WaveBudget.Base + realm.WaveBudget.PerRoom * run.RoomIndex + realm.WaveBudget.PerExtraPlayer * (partySize(run) - 1)
	local plan = {}
	local function fodder(scale: number)
		local wave = {}
		for _, id in rollWave(run, budget * scale) do
			table.insert(wave, { MobId = id })
		end
		return wave
	end
	if run.RoomKind == "Combat" then
		local count = if run.RoomIndex >= realm.Waves.LateFrom then realm.Waves.Late else realm.Waves.Early
		for _ = 1, count do
			table.insert(plan, fodder(1))
		end
	elseif run.RoomKind == "Elite" then
		local first = fodder(0.5)
		local elites = if partySize(run) >= 3 then 2 else 1
		for _ = 1, elites do
			table.insert(first, 1, {
				MobId = realm.Elites[rng:NextInteger(1, #realm.Elites)],
				Elite = realm.Affixes[rng:NextInteger(1, #realm.Affixes)],
			})
		end
		table.insert(plan, first)
		for _ = 1, realm.EliteFodderWaves - 1 do
			table.insert(plan, fodder(0.7))
		end
	elseif run.RoomKind == "Boss" then
		local wave = { { MobId = realm.Boss, Boss = true } }
		for _, id in realm.BossAdds do
			table.insert(wave, { MobId = id })
		end
		table.insert(plan, wave)
	end
	return plan
end

local roomCleared: (run: any) -> ()
local endRun: (run: any, victory: boolean) -> ()

local function spawnWave(run, generation: number)
	if runs[run.Id] ~= run or run.Generation ~= generation or run.Phase ~= "Fighting" then
		return
	end
	run.Wave += 1
	run.WavePending = false
	run.WaveSize = 0
	local entries = run.WavePlan[run.Wave] or {}
	local health, damage = scaling(run)
	local points = mobSpawnPoints(run, #entries)
	for i, entry in entries do
		-- the boss rises from its throne marker (layout "BossThrone") when the room has one
		local at = if entry.Boss and run.Room and run.Room.BossSpot then run.Room.BossSpot else points[i]
		spawnMob(run, entry.MobId, at, {
			Elite = entry.Elite,
			Boss = entry.Boss,
			HealthMult = health,
			DamageMult = damage,
		})
	end
	broadcastRun(run)
	if run.WaveSize == 0 then
		-- nothing could spawn (a broken encounter): don't trap the party
		task.defer(function()
			if runs[run.Id] == run and run.Generation == generation and run.Phase == "Fighting" then
				if run.Wave >= run.WaveCount then
					roomCleared(run)
				else
					spawnWave(run, generation)
				end
			end
		end)
	end
end

local function checkWaves(run)
	if run.Phase ~= "Fighting" or run.Wave == 0 then
		return
	end
	local alive = aliveMobs(run)
	if run.Wave < run.WaveCount then
		if not run.WavePending and alive <= math.floor(run.WaveSize * settings.WaveAdvanceFraction) then
			run.WavePending = true
			local generation = run.Generation
			task.delay(settings.WaveDelay, function()
				spawnWave(run, generation)
			end)
		end
	elseif alive == 0 and not run.WavePending then
		roomCleared(run)
	end
end

----------------------------------------------------------------------------------------------------
-- Members: spawning, downed, revive
----------------------------------------------------------------------------------------------------

-- Where a member (re)appears: beside a standing party player when there is one (a revive mid-dungeon), else the
-- current room's party spawn for their slot (the start hall at run start). Facing north.
local function spawnCFrameFor(run, member: RunMember, height: number): CFrame
	local d = run.Dungeon
	local at = Vector3.zero
	if d then
		local near = nil
		for _, other in run.Members do
			if other ~= member and not other.IsBot and memberAlive(other) then
				local root = rootOf(other.Model)
				if root then
					near = root.Position
					break
				end
			end
		end
		at = if near then DungeonBuilder.ClearPointNear(d, near + Vector3.new(((member.Slot - 1) % 4 - 1.5) * 3, 0, 3), 1.5, nil)
			else DungeonBuilder.SpawnPoint(d, run.Room, member.Slot)
	end
	local position = Vector3.new(at.X, settings.FloorY + height, at.Z)
	return CFrame.lookAt(position, position - Vector3.zAxis)
end

local function clearDownedMark(member: RunMember)
	if member.DownedMark then
		member.DownedMark:Destroy()
		member.DownedMark = nil
	end
end

local function spawnBotMember(run, member: RunMember, position: Vector3?, healthFraction: number?)
	local bots = botService()
	if not bots or type(bots.Spawn) ~= "function" then
		return
	end
	local cframe = spawnCFrameFor(run, member, 0)
	local at = position or cframe.Position
	local ok, model = pcall(bots.Spawn, member.Name, "A", member.ChampionId, run.Difficulty, Vector3.new(at.X, settings.FloorY, at.Z), -Vector3.zAxis)
	if not ok or typeof(model) ~= "Instance" then
		warnOnce("botspawn", `[TrialService] could not spawn an ally bot: {model}`)
		return
	end
	member.Model = model
	memberOfModel[model] = { Run = run, Member = member }
	local combatant = CombatService.Get(model)
	if combatant then
		combatant.Wounds = false
	end
	if type(bots.SetRegion) == "function" and run.Dungeon then
		bots.SetRegion(model, run.Dungeon.Region) -- the whole dungeon; its Nav graph guides the bot between rooms
	end
	if run.Online then
		Online.call(run, "Bot", run, member, model) -- group content: the companion's level power, role
	end
	if healthFraction then
		local maxHealth = model:GetAttribute("MaxHealth") or 1
		model:SetAttribute("Health", math.max(math.floor(maxHealth * healthFraction), 1))
	end
	protect(model, settings.EntryProtection)
end

local function despawnBotModel(model: Model?)
	if not model then
		return
	end
	local bots = botService()
	if bots and type(bots.Despawn) == "function" then
		pcall(bots.Despawn, model)
	end
	if model.Parent then
		SummonService.Despawn(model)
	end
end

-- Group content: a raid boss fight (opts.NoStandRevive while a scripted room is being fought) lets nobody be stood
-- back up: only a resurrection (ReviveOnline) or the end of the fight raises the fallen.
local function noStandRevive(run): boolean
	return run.Online ~= nil and run.Online.NoStandRevive == true and run.Scripted ~= nil and run.Phase == "Fighting"
end

local function checkWipe(run)
	if runs[run.Id] ~= run or run.Phase == "Ended" then
		return
	end
	local list = humans(run)
	if #list == 0 then
		return
	end
	for _, member in list do
		if not member.Downed or member.DefiancePending or member.PendingRevive then
			run.HumansDownSince = nil
			return
		end
	end
	-- Every player is down, but a standing AI ally can still revive them (BotService walks over): give it a
	-- window before calling the wipe, so one bad moment in a solo run isn't instantly fatal.
	local botStanding = false
	for _, member in run.Members do
		if member.IsBot and not member.Left and memberAlive(member) and not noStandRevive(run) then
			botStanding = true
			break
		end
	end
	if botStanding then
		local now = os.clock()
		if not run.HumansDownSince then
			run.HumansDownSince = now
		end
		local left = BOT_REVIVE_WINDOW - (now - run.HumansDownSince)
		if left > 0 then
			task.delay(left + 0.05, checkWipe, run)
			return
		end
	end
	if run.Online and Online.call(run, "Wipe", run) == true then
		run.HumansDownSince = nil
		return -- group content: the encounter resets instead (ResetOnlineRoom)
	end
	endRun(run, false)
end

-- Brings a downed member back: a player through LoadCharacter (MatchCharacterReady places them), a bot as a fresh
-- body. `position` nil: the room's spawn.
local function revive(run, member: RunMember, healthFraction: number, position: Vector3?)
	if runs[run.Id] ~= run or member.Left or run.Phase == "Ended" then
		return
	end
	clearDownedMark(member)
	member.ReviveProgress = 0
	table.clear(member.ReviveLeases)
	if not member.IsBot then
		run.HumansDownSince = nil -- a fresh wipe window the next time every player is down
	end
	if member.IsBot then
		local old = member.Model
		member.Model = nil
		despawnBotModel(old)
		member.Downed = false
		spawnBotMember(run, member, position, healthFraction)
	else
		local player = member.Player :: Player
		member.PendingRevive = { Position = position, Health = healthFraction }
		TeamService.Set(player, "A", member.Slot)
		task.spawn(function()
			if player.Parent then
				player:LoadCharacter()
			end
		end)
	end
	broadcastRun(run)
end

local function onMemberDied(run, member: RunMember, model: Model)
	if run.Phase == "Ended" or member.Left or member.Downed then
		return
	end
	local root = rootOf(model)
	local position = if root then flat(root.Position) + Vector3.new(0, settings.FloorY, 0) else run.Room.Center
	member.Downed = true
	member.ReviveProgress = 0
	member.DownedPosition = position
	model:SetAttribute("Downed", true) -- mobs skip downed champions; DownedController / ToonBody draw the slump
	model:SetAttribute("DownedAt", workspace:GetServerTimeNow())
	model:SetAttribute("ReviveProgress", 0)
	-- the body stays where it fell, upright and whole (no Roblox death tumble), so allies can find and revive it
	if root then
		pcall(function()
			local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
			if look.Magnitude < 0.01 then
				look = -Vector3.zAxis
			end
			local at = Vector3.new(position.X, root.Position.Y, position.Z)
			root.Anchored = true
			root.AssemblyLinearVelocity = Vector3.zero
			root.CFrame = CFrame.lookAt(at, at + look.Unit)
		end)
	end
	clearDownedMark(member)
	member.DownedMark = RealmBuilder.MarkDowned(run.Dungeon, position)
	if not member.IsBot and member.DefianceLeft > 0 then
		member.DefianceLeft -= 1
		member.DefiancePending = true
		local generation = run.Generation
		task.delay(settings.DeathDefianceDelay, function()
			member.DefiancePending = false
			if runs[run.Id] == run and member.Downed and not member.Left and run.Phase ~= "Ended" then
				if run.Generation == generation then
					revive(run, member, member.DefianceHealth, position)
				else
					revive(run, member, member.DefianceHealth, nil)
				end
			end
		end)
	end
	broadcastRun(run)
	task.defer(checkWipe, run)
end

-- Places a run player's fresh character in the current room (MatchCharacterReady).
local function onCharacterReady(player: Player, character: Model)
	local run = runOfPlayer[player]
	local member = run and memberOf(run, player)
	if not run or not member or run.Phase == "Ended" then
		return
	end
	local combatant = CombatService.Get(character)
	if combatant then
		combatant.Wounds = false -- runs keep their health between rooms; wounds would make that a slow death
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.BreakJointsOnDeath = false -- a downed champion keeps its body (see onMemberDied)
	end
	member.Model = character
	memberOfModel[character] = { Run = run, Member = member }
	local height = rootHeight(character)
	local cframe = spawnCFrameFor(run, member, height)
	local pending = member.PendingRevive
	if pending and pending.Position then
		local at = DungeonBuilder.ClearPointNear(run.Dungeon, pending.Position, 1.5, nil)
		cframe = CFrame.new(at.X, settings.FloorY + height, at.Z) * cframe.Rotation
	end
	MovementValidationService.Track(character, cframe, run.Dungeon.Region)
	BoonService.Apply(player, character)
	if run.Online then
		Online.call(run, "Character", player, character) -- Pantheon Online: the hero's loadout on this body
	end
	if pending then
		local maxHealth = character:GetAttribute("MaxHealth") or 1
		character:SetAttribute("Health", math.max(math.floor(maxHealth * pending.Health), 1))
		member.PendingRevive = nil
	end
	member.Downed = false
	clearDownedMark(member)
	protect(character, settings.EntryProtection)
	broadcastRun(run)
end

----------------------------------------------------------------------------------------------------
-- Rooms (wave 3: one connected dungeon per run; DungeonBuilder builds it, the Dungeon table below walks it)
----------------------------------------------------------------------------------------------------

local function rewardFor(kind: string, nextIsCombat: boolean, rngLocal: Random): { string }
	if not nextIsCombat then
		return { kind }
	end
	local pool = table.clone(Realms.RewardKinds)
	local picks = {}
	for _ = 1, 2 do
		local total = 0
		for _, k in pool do
			total += Realms.RewardWeights[k] or 1
		end
		local roll = rngLocal:NextNumber() * total
		for i, k in pool do
			roll -= Realms.RewardWeights[k] or 1
			if roll <= 0 then
				table.insert(picks, k)
				table.remove(pool, i)
				break
			end
		end
	end
	return picks
end

local function collectReward(run)
	local reward = run.Reward
	if not reward or reward.Collected then
		return
	end
	reward.Collected = true
	for _, member in run.Members do
		if member.Left then
			continue
		end
		if reward.Kind == "Boon" then
			offerBoon(run, member, "Room", reward.Elite)
		elseif reward.Kind == "Obols" then
			addObols(member, reward.Amount or 0)
		elseif reward.Kind == "Heal" then
			healFraction(member.Model, settings.HealReward)
		end
	end
	broadcastRun(run)
end

-- Run dungeon state (run.DState):
--   Entered / Cleared / Explored / Dead   { [roomId] = true }
--   Committed     { [forkRoomId] = branch target room id }
--   Rewards       { [roomId] = "Boon"|"Obols"|"Heal" } for Combat rooms (rolled at run start)
--   BranchGates   { [gateId] = forkRoomId }, BranchTarget { [gateId] = target room id }
--   ForkBranchOf  { [forkRoomId] = { [roomId] = target } }: the rooms only one branch of a fork reaches
--   Depth         { [roomId] = counted rooms from the start to it, inclusive } (RunState.RoomIndex)
--   Anchor        the room the party's progress is measured from (the last counted room entered, or Start)
--   LastCounted   the last counted room entered, Active the fight room in progress, DoorFork the fork whose branch
--                 gates are up for a vote (RunState.Doors)
local COUNTED = { Combat = true, Elite = true, Choice = true, Boss = true }
local FIGHT = DungeonBuilder.FightKinds

-- Rooms reachable from `startId` along Next (inclusive).
function Dungeon.reach(d, startId: string): { [string]: boolean }
	local seen = {}
	local queue = { startId }
	while #queue > 0 do
		local id = table.remove(queue) :: string
		if not seen[id] and d.Rooms[id] then
			seen[id] = true
			for _, n in d.Rooms[id].Next do
				table.insert(queue, n)
			end
		end
	end
	return seen
end

-- The first counted room down a branch (breadth-first from `startId`), or nil.
function Dungeon.firstCounted(d, startId: string): string?
	local seen = {}
	local queue = { startId }
	while #queue > 0 do
		local id = table.remove(queue, 1) :: string
		local room = d.Rooms[id]
		if room and not seen[id] then
			seen[id] = true
			if COUNTED[room.Kind] then
				return id
			end
			for _, n in room.Next do
				table.insert(queue, n)
			end
		end
	end
	return nil
end

function Dungeon.liveNext(run, room): { string }
	local st = run.DState
	local out = {}
	for _, n in room.Next do
		if not st.Dead[n] and run.Dungeon.Rooms[n] then
			table.insert(out, n)
		end
	end
	return out
end

-- The gate a fork's branch toward `target` starts with (From = fork and To = target, else any gate into target).
function Dungeon.branchGate(d, forkId: string, target: string): any?
	local loose = nil
	for _, gate in d.GateList do
		if gate.To == target then
			if gate.From == forkId then
				return gate
			end
			loose = loose or gate
		end
	end
	return loose
end

-- The kind a branch's sign shows: its first counted room's reward (Combat), Shop (Choice), Elite or Boss.
function Dungeon.branchKind(run, target: string): string
	local d, st = run.Dungeon, run.DState
	local counted = Dungeon.firstCounted(d, target)
	local room = counted and d.Rooms[counted]
	if not room then
		return "Boon"
	end
	if room.Kind == "Combat" then
		return st.Rewards[room.Id] or "Boon"
	elseif room.Kind == "Choice" then
		return "Shop"
	end
	return room.Kind
end

-- Counted-room depth of every live room (longest path from the start).
function Dungeon.computeDepth(run)
	local d, st = run.Dungeon, run.DState
	local memo, visiting = {}, {}
	local function depthOf(id: string): number
		if memo[id] then
			return memo[id]
		end
		if visiting[id] then
			return 0
		end
		visiting[id] = true
		local room = d.Rooms[id]
		local best = 0
		for _, p in room.Prev do
			if not st.Dead[p] and d.Rooms[p] then
				best = math.max(best, depthOf(p))
			end
		end
		visiting[id] = nil
		local value = best + (if COUNTED[room.Kind] then 1 else 0)
		memo[id] = value
		return value
	end
	for _, room in d.RoomList do
		if not st.Dead[room.Id] then
			depthOf(room.Id)
		end
	end
	st.Depth = memo
end

-- The counted rooms along the party's path (committed branches, else each fork's first live branch): sets
-- run.Layout (kinds, RunState.Rooms / RoomCount) and st.Path (room ids).
function Dungeon.computePath(run)
	local d, st = run.Dungeon, run.DState
	local kinds, ids, seen = {}, {}, {}
	local current = d.Rooms[d.StartId]
	while current and not seen[current.Id] do
		seen[current.Id] = true
		if COUNTED[current.Kind] then
			table.insert(kinds, current.Kind)
			table.insert(ids, current.Id)
		end
		local live = Dungeon.liveNext(run, current)
		local pick = st.Committed[current.Id] or live[1]
		current = pick and d.Rooms[pick] or nil
	end
	if #kinds == 0 then
		kinds = { "Boss" }
	end
	run.Layout = kinds
	st.Path = ids
end

-- The next fork the party will reach without passing an uncleared fight room, if it isn't committed yet.
function Dungeon.pendingFork(run): any?
	local d, st = run.Dungeon, run.DState
	if st.Active then
		return nil
	end
	local seen = {}
	local queue = { st.Anchor }
	while #queue > 0 do
		local id = table.remove(queue, 1) :: string
		local room = d.Rooms[id]
		if not room or seen[id] or st.Dead[id] then
			continue
		end
		seen[id] = true
		if FIGHT[room.Kind] and not st.Cleared[id] then
			continue
		end
		local live = Dungeon.liveNext(run, room)
		if #live >= 2 and not st.Committed[id] then
			return room
		end
		if st.Committed[id] then
			table.insert(queue, st.Committed[id])
		else
			for _, n in live do
				table.insert(queue, n)
			end
		end
	end
	return nil
end

-- Raises or lowers every gate for the run's state (DungeonBuilder.SetGate is a no-op for unchanged gates).
function Dungeon.refreshGates(run)
	local d, st = run.Dungeon, run.DState
	if not d then
		return
	end
	local active = st.Active and d.Rooms[st.Active]
	for _, gate in d.GateList do
		local state = "Open"
		local fork = st.BranchGates[gate.Id]
		local fromRoom = d.Rooms[gate.From]
		if st.Dead[gate.From] or st.Dead[gate.To] then
			state = "Sealed"
		elseif fork and st.Committed[fork] and st.Committed[fork] ~= st.BranchTarget[gate.Id] then
			state = "Sealed"
		elseif active and table.find(active.Gates, gate.Id) then
			state = "Closed"
		elseif fromRoom and FIGHT[fromRoom.Kind] and not st.Cleared[gate.From] then
			state = "Closed"
		elseif fork and not st.Committed[fork] then
			state = "Closed"
		end
		local kind = if fork and not st.Committed[fork] then Dungeon.branchKind(run, st.BranchTarget[gate.Id]) else ""
		DungeonBuilder.SetGate(d, gate.Id, state, kind)
	end
end

-- RunState.Doors: the branch gates of the pending fork (a vote: stand on a gate's plate).
function Dungeon.refreshDoors(run)
	local d, st = run.Dungeon, run.DState
	local fork = Dungeon.pendingFork(run)
	local forkId = fork and fork.Id
	if forkId == st.DoorFork and (forkId == nil or #run.Doors > 0) then
		return
	end
	st.DoorFork = forkId
	run.Doors = {}
	run.Votes = {}
	run.VoteOrder = {}
	run.VoteDeadline = 0
	if not fork then
		return
	end
	for i, target in Dungeon.liveNext(run, fork) do
		local gate = Dungeon.branchGate(d, fork.Id, target)
		local targetRoom = d.Rooms[target]
		local plate = if gate then gate.Plate else targetRoom.Center
		table.insert(run.Doors, {
			Id = i,
			Kind = Dungeon.branchKind(run, target),
			Open = true,
			Position = plate, -- the vote plate
			-- the sign: the layout's ForkSign_<GateId> marker, else above the gate
			Top = if gate and gate.Sign then gate.Sign elseif gate then gate.Center + Vector3.new(0, gate.Size.Y + 2, 0) else targetRoom.Center + Vector3.new(0, 10, 0),
			Radius = if gate then gate.PlateRadius else settings.DoorRadius,
			Model = if gate then gate.Model else nil,
			Fork = fork.Id,
			Target = target,
			GateId = if gate then gate.Id else nil,
		})
	end
end

-- The party commits fork `forkId` to the branch toward `target`: the other branches seal for the rest of the run.
function Dungeon.commit(run, forkId: string, target: string)
	local st = run.DState
	if st.Committed[forkId] then
		return
	end
	st.Committed[forkId] = target
	for roomId, branch in st.ForkBranchOf[forkId] or {} do
		if branch ~= target then
			st.Dead[roomId] = true
		end
	end
	Dungeon.computeDepth(run)
	Dungeon.computePath(run)
	st.DoorFork = nil
	run.Doors = {}
	run.Votes = {}
	run.VoteOrder = {}
	run.VoteDeadline = 0
	Dungeon.refreshGates(run)
	Dungeon.refreshDoors(run)
	broadcastRun(run)
end

-- Run start: the dungeon state, rewards, forks, path and gates. The party is in the start room.
function Dungeon.init(run)
	local d = run.Dungeon
	local st = {
		Entered = {},
		Cleared = {},
		Explored = { [d.StartId] = true },
		Dead = {},
		Committed = {},
		Rewards = {},
		BranchGates = {},
		BranchTarget = {},
		ForkBranchOf = {},
		Depth = {},
		Path = {},
		Anchor = d.StartId,
		LastCounted = nil :: string?,
		Active = nil :: string?,
		DoorFork = nil :: string?,
	}
	run.DState = st
	-- rewards: every combat room rolls one; branches of a fork that both lead to combat get two different ones
	for _, room in d.RoomList do
		if room.Kind == "Combat" then
			st.Rewards[room.Id] = rewardFor("", true, rng)[1]
		end
	end
	for _, room in d.RoomList do
		if #room.Next >= 2 then
			local reach = {}
			for _, target in room.Next do
				reach[target] = Dungeon.reach(d, target)
				local gate = Dungeon.branchGate(d, room.Id, target)
				if gate then
					st.BranchGates[gate.Id] = room.Id
					st.BranchTarget[gate.Id] = target
				end
			end
			local exclusive = {}
			for target, set in reach do
				for id in set do
					local shared = false
					for other, otherSet in reach do
						if other ~= target and otherSet[id] then
							shared = true
							break
						end
					end
					if not shared and id ~= room.Id then
						exclusive[id] = target
					end
				end
			end
			st.ForkBranchOf[room.Id] = exclusive
			local combat = {}
			for _, target in room.Next do
				local counted = Dungeon.firstCounted(d, target)
				if counted and d.Rooms[counted].Kind == "Combat" then
					table.insert(combat, counted)
				end
			end
			if #combat >= 2 then
				local picks = rewardFor("", true, rng)
				for i, id in combat do
					st.Rewards[id] = picks[(i - 1) % #picks + 1]
				end
			end
		end
	end
	Dungeon.computeDepth(run)
	Dungeon.computePath(run)
	-- the first combat room always gives an Aspect
	for _, id in st.Path do
		if d.Rooms[id].Kind == "Combat" then
			st.Rewards[id] = "Boon"
			break
		end
	end
	run.Room = d.Rooms[d.StartId]
	run.RoomIndex = 1
	run.RoomKind = run.Layout[1] or "Combat"
	run.Phase = "Exploring"
	run.Doors = {}
	Dungeon.refreshGates(run)
	Dungeon.refreshDoors(run)
end

-- Moves a living member to `position` (a floor point) in the dungeon.
function Dungeon.teleport(run, member: RunMember, position: Vector3)
	local model = member.Model
	local root = rootOf(model)
	if not model or not root or not memberAlive(member) then
		return
	end
	local rotation = root.CFrame.Rotation
	if member.IsBot then
		local height = math.clamp(root.Position.Y - settings.FloorY, 2, 6)
		model:PivotTo(CFrame.new(position.X, settings.FloorY + height, position.Z) * rotation)
		root.AssemblyLinearVelocity = Vector3.zero
	else
		local cframe = CFrame.new(position.X, settings.FloorY + rootHeight(model), position.Z) * rotation
		local ok = pcall(MovementValidationService.Teleport, model, cframe)
		if not ok then
			model:PivotTo(cframe)
		end
	end
	ProjectileService.CancelOwnedBy(model)
	protect(model, 1)
end

-- A fight room sealed: everyone standing outside it (or in its doorway) is brought in beside the gate the party came
-- through, so nobody is locked out.
function Dungeon.pullIn(run, room, trigger: Vector3)
	local d = run.Dungeon
	local entry = trigger
	local nearest, best = nil, math.huge
	for _, gateId in room.Gates do
		local gate = d.GateById[gateId]
		if gate then
			local distance = flat(gate.Center - trigger).Magnitude
			if distance < best then
				nearest, best = gate, distance
			end
		end
	end
	if nearest then
		local inward = flat(room.Center - nearest.Center)
		entry = nearest.Center + (if inward.Magnitude > 0.1 then inward.Unit else Vector3.zero) * 9
	end
	for _, member in run.Members do
		local root = memberAlive(member) and rootOf(member.Model)
		if root and not DungeonBuilder.InRoom(room, root.Position, 3) then
			local offset = Vector3.new(((member.Slot - 1) % 4 - 1.5) * 4, 0, 0)
			Dungeon.teleport(run, member, DungeonBuilder.ClearPointNear(d, entry + offset, 1.5, room))
		end
	end
end

-- The party walks into counted room `room` (Combat / Elite / Boss / Choice) for the first time.
function Dungeon.enter(run, room, trigger: Vector3)
	local st = run.DState
	collectReward(run) -- a reward left behind is picked up on the way
	local last = st.LastCounted and run.Dungeon.Rooms[st.LastCounted]
	if last and last.Kind == "Choice" then
		run.RoomsCleared += 1 -- passed, not fought: a choice room still counts toward a full clear
	end
	st.Entered[room.Id] = true
	st.Explored[room.Id] = true
	st.LastCounted = room.Id
	st.Anchor = room.Id
	run.Generation += 1
	local generation = run.Generation
	run.Room = room
	run.RoomIndex = math.max(st.Depth[room.Id] or (run.RoomIndex + 1), 1)
	run.RoomKind = room.Kind
	run.Picked = {}
	run.Choice = nil
	run.Shops = {}
	run.Reward = nil
	run.Wave = 0
	run.WaveSize = 0
	run.WavePending = false
	run.NextReward = if room.Kind == "Combat" then (st.Rewards[room.Id] or "Boon") elseif room.Kind == "Elite" then "Boon" else nil
	run.WavePlan = planWaves(run)
	run.WaveCount = #run.WavePlan
	mobCall("SetAudience", run.Id, audience(run))
	if FIGHT[room.Kind] then
		run.Phase = "Fighting"
		st.Active = room.Id
		Dungeon.refreshGates(run)
		Dungeon.pullIn(run, room, trigger)
		-- group content: a scripted encounter (RaidService) runs the fight itself (no waves)
		local scripted = run.Online ~= nil and Online.call(run, "Room", run, room) == "Scripted"
		run.Scripted = if scripted then room.Id else nil
		if not scripted then
			task.delay(settings.FirstWaveDelay, function()
				spawnWave(run, generation)
			end)
		end
	else
		run.Phase = "Choosing"
	end
	Dungeon.refreshDoors(run)
	broadcastRun(run)
end

-- Every 0.2 s: which rooms the party stands in (exploration, fork commits, entering counted rooms).
function Dungeon.tick(run)
	local d, st = run.Dungeon, run.DState
	if not d or not st then
		return
	end
	local changed = false
	for _, member in run.Members do
		local root = memberAlive(member) and rootOf(member.Model)
		if not root then
			continue
		end
		local room = DungeonBuilder.RoomAt(d, root.Position)
		if not room or st.Dead[room.Id] then
			continue
		end
		if not st.Explored[room.Id] then
			st.Explored[room.Id] = true
			changed = true
		end
		-- the first member into a branch commits it (also covers branches without a gate)
		for forkId, map in st.ForkBranchOf do
			local target = map[room.Id]
			if target and not st.Committed[forkId] and not st.Dead[forkId] then
				Dungeon.commit(run, forkId, target)
				changed = false
			end
		end
		if run.Phase ~= "Fighting" and COUNTED[room.Kind] and not st.Entered[room.Id] and DungeonBuilder.InRoom(room, root.Position, 2.5) then
			Dungeon.enter(run, room, root.Position)
			return
		end
	end
	if changed then
		broadcastRun(run)
	end
end

-- Builds the run's dungeon (yields; DungeonBuilder stops if the run is closed meanwhile) and sets up its state.
-- Returns (ok, error).
function Dungeon.build(run, realm): (boolean, any)
	local layout = DungeonBuilder.PickLayout(realm, rng)
	if not layout then
		return false, "no dungeon layout (Shared/Trials/Dungeons) for " .. tostring(realm.Id)
	end
	local ok, result = pcall(DungeonBuilder.Build, run.Id, run.Slot, layout, function()
		return runs[run.Id] ~= run
	end)
	if not ok then
		DungeonBuilder.DestroyRun(run.Id)
		return false, result
	end
	if runs[run.Id] ~= run then
		DungeonBuilder.Destroy(result)
		return false, "cancelled"
	end
	run.Dungeon = result
	local bots = botService()
	if bots and type(bots.ExtraRegions) == "table" then
		table.insert(bots.ExtraRegions, result.Region)
	end
	local okInit, err = pcall(Dungeon.init, run)
	if not okInit then
		return false, err
	end
	return true, nil
end

function Dungeon.destroy(run)
	local d = run.Dungeon
	if not d then
		return
	end
	local bots = botService()
	if bots and type(bots.ExtraRegions) == "table" then
		local at = table.find(bots.ExtraRegions, d.Region)
		if at then
			table.remove(bots.ExtraRegions, at)
		end
	end
	DungeonBuilder.Destroy(d)
end

-- Debug (TrialGoto): moves the party to room `roomId` (an id, or a counted depth number). A fight in progress
-- elsewhere is called off (its room can be fought again). Returns the room id or an error text.
function Dungeon.moveParty(run, roomId: any): any
	local d, st = run.Dungeon, run.DState
	if not d or not st then
		return "no dungeon"
	end
	local room = d.Rooms[tostring(roomId)]
	if not room and tonumber(roomId) then
		for id, depth in st.Depth do
			if depth == tonumber(roomId) and COUNTED[d.Rooms[id].Kind] and (table.find(st.Path, id) or not room) then
				room = d.Rooms[id]
			end
		end
	end
	if not room then
		local list = {}
		for _, r in d.RoomList do
			table.insert(list, `{r.Id}({r.Kind})`)
		end
		return "unknown room; rooms: " .. table.concat(list, " ")
	end
	if run.Phase == "Fighting" and st.Active and st.Active ~= room.Id then
		run.Generation += 1
		despawnMobs(run)
		st.Entered[st.Active] = nil
		st.Active = nil
		run.Phase = "Exploring"
	end
	Dungeon.refreshGates(run)
	for _, member in run.Members do
		if memberAlive(member) then
			Dungeon.teleport(run, member, DungeonBuilder.SpawnPoint(d, room, member.Slot))
		end
	end
	broadcastRun(run)
	return room.Id
end

-- RunState.Dungeon: what the clients' minimap and gate signs need.
function Dungeon.view(run): any?
	local d, st = run.Dungeon, run.DState
	if not d or not st then
		return nil
	end
	local function ids(set): { string }
		local out = {}
		for id in set do
			table.insert(out, id)
		end
		return out
	end
	local gates = {}
	for _, gate in d.GateList do
		gates[gate.Id] = gate.State
	end
	local branches = {}
	for forkId in st.ForkBranchOf do
		if not st.Committed[forkId] and not st.Dead[forkId] then
			for _, target in d.Rooms[forkId].Next do
				local counted = Dungeon.firstCounted(d, target)
				if counted and not st.Dead[counted] then
					branches[counted] = Dungeon.branchKind(run, target)
				end
			end
		end
	end
	return {
		LayoutId = d.LayoutId,
		Origin = d.Origin,
		Start = d.StartId,
		Explored = ids(st.Explored),
		Cleared = ids(st.Cleared),
		Dead = ids(st.Dead),
		Committed = st.Committed,
		Active = st.Active,
		Current = st.LastCounted,
		Fork = st.DoorFork,
		Gates = gates,
		Branches = branches,
		Path = st.Path,
	}
end

roomCleared = function(run)
	if run.Phase ~= "Fighting" then
		return
	end
	local st = run.DState
	local room = run.Room
	run.Phase = "Cleared"
	run.Generation += 1
	run.RoomsCleared += 1
	run.IchorEarned += settings.IchorPerRoom
	if run.RoomKind == "Elite" then
		run.IchorEarned += settings.IchorPerElite
	end
	despawnMobs(run)
	-- everyone down gets back up; everyone standing catches their breath (Config.Trials.ClearHealFraction)
	for _, member in run.Members do
		if member.Downed and not member.Left and not member.PendingRevive then
			revive(run, member, settings.ClearReviveHealth, member.DownedPosition)
		elseif not member.Left and run.RoomKind ~= "Boss" and (settings.ClearHealFraction or 0) > 0 then
			healFraction(member.Model, settings.ClearHealFraction)
		end
	end
	if st then
		st.Cleared[room.Id] = true
		st.Active = nil
	end
	if run.RoomKind == "Boss" then
		run.IchorEarned += settings.IchorBoss
		endRun(run, true)
		return
	end
	-- the reward the room promised (its fork sign; the first combat room always gives an Aspect)
	local kind = run.NextReward or "Boon"
	local amount = nil
	if kind == "Obols" then
		amount = rng:NextInteger(settings.ObolsReward[1], settings.ObolsReward[2])
	end
	local spot = room.RewardSpot or (room.Center + Vector3.new(0, 0, 8))
	local position = DungeonBuilder.ClearPointNear(run.Dungeon, spot, 2, room)
	run.Reward = { Kind = kind, Amount = amount, Position = position, Collected = false, Elite = run.RoomKind == "Elite" }
	send(run, "Reward", { Kind = kind, Amount = amount, Position = position })
	if run.RoomKind == "Elite" then
		-- an elite room also pays out obols on top
		for _, member in run.Members do
			addObols(member, settings.ObolsElite)
		end
	end
	Dungeon.refreshGates(run)
	Dungeon.refreshDoors(run)
	broadcastRun(run)
end

----------------------------------------------------------------------------------------------------
-- Fork votes (RunState.Doors are the pending fork's branch gates; a vote is standing on a gate's plate)
----------------------------------------------------------------------------------------------------

local VOTE_PHASES = { Cleared = true, Choosing = true, Exploring = true }

local function resolveVotes(run, force: boolean)
	if not VOTE_PHASES[run.Phase] or #run.Doors == 0 then
		return
	end
	local voters = {}
	for _, member in humans(run) do
		if memberAlive(member) then
			table.insert(voters, member)
		end
	end
	if #voters == 0 then
		return
	end
	local counts = {}
	local cast = 0
	for _, member in voters do
		local doorId = run.Votes[member.UserId]
		if doorId then
			counts[doorId] = (counts[doorId] or 0) + 1
			cast += 1
		end
	end
	if cast == 0 then
		return
	end
	local winner = nil
	for doorId, count in counts do
		if count > #voters / 2 then
			winner = doorId
		end
	end
	if not winner and (force or cast >= #voters) then
		local best = 0
		for _, count in counts do
			best = math.max(best, count)
		end
		-- ties: the earliest voter among the tied doors
		for _, userId in run.VoteOrder do
			local doorId = run.Votes[userId]
			if doorId and counts[doorId] == best then
				winner = doorId
				break
			end
		end
	end
	if winner then
		for _, door in run.Doors do
			if door.Id == winner then
				Dungeon.commit(run, door.Fork, door.Target)
				return
			end
		end
	end
end

local function updateDoorVotes(run)
	if not VOTE_PHASES[run.Phase] or #run.Doors == 0 then
		return
	end
	local changed = false
	for _, member in humans(run) do
		if memberAlive(member) then
			local root = rootOf(member.Model)
			if root then
				for _, door in run.Doors do
					if door.Open and flat(root.Position - door.Position).Magnitude <= (door.Radius or settings.DoorRadius) and run.Votes[member.UserId] ~= door.Id then
						run.Votes[member.UserId] = door.Id
						local at = table.find(run.VoteOrder, member.UserId)
						if at then
							table.remove(run.VoteOrder, at)
						end
						table.insert(run.VoteOrder, member.UserId)
						if run.VoteDeadline == 0 then
							run.VoteDeadline = now() + settings.DoorVoteTimeout
						end
						changed = true
					end
				end
			end
		end
	end
	if changed then
		for _, door in run.Doors do
			local votes = 0
			for _, doorId in run.Votes do
				if doorId == door.Id then
					votes += 1
				end
			end
			if door.Model and door.Model.Parent then
				door.Model:SetAttribute("Votes", votes)
			end
		end
		broadcastRun(run)
		resolveVotes(run, false)
	elseif run.VoteDeadline > 0 and now() >= run.VoteDeadline then
		resolveVotes(run, true)
	end
end

----------------------------------------------------------------------------------------------------
-- Run lifecycle
----------------------------------------------------------------------------------------------------

local function sendToLobby(player: Player)
	TeamService.Clear(player)
	player:SetAttribute("InTrial", nil)
	player:SetAttribute("TrialRunId", nil)
	player.ReplicationFocus = nil
	if player.Parent then
		player:LoadCharacter()
	end
end

-- Pantheon Online (header): calls run.Online[name](...) pcall'd; its result, nil when missing or failing.
function Online.call(run, name: string, ...): any
	local hooks = run.Online
	local fn = if type(hooks) == "table" then hooks[name] else nil
	if type(fn) ~= "function" then
		return nil
	end
	local ok, result = pcall(fn, ...)
	if not ok then
		warnOnce("online" .. name .. tostring(result), `[TrialService] Online.{name} errored: {result}`)
		return nil
	end
	return result
end

-- Pantheon Online: a run player leaves (instead of sendToLobby): Online.Exit puts them back in the world at the gate;
-- if it can't, the lobby as usual.
function Online.release(run, member: RunMember)
	local player = member.Player
	if not player then
		return
	end
	player:SetAttribute("InTrial", nil)
	player:SetAttribute("TrialRunId", nil)
	player:SetAttribute("InOnlineRun", nil)
	if not player.Parent then
		return
	end
	if Online.call(run, "Exit", player, member, run) ~= true then
		sendToLobby(player)
	end
end

local function releasePlayer(run, member: RunMember)
	local player = member.Player
	if not player then
		return
	end
	if runOfPlayer[player] == run then
		runOfPlayer[player] = nil
	end
	BoonService.Clear(player)
end

-- Tears the run down: bots, mobs, rooms; players back to the lobby (toLobby) and the party back to forming.
local function closeRun(run, toLobby: boolean)
	if runs[run.Id] ~= run then
		return
	end
	run.Phase = "Ended"
	run.Generation += 1
	despawnMobs(run)
	for _, member in run.Members do
		clearDownedMark(member)
		if member.IsBot then
			despawnBotModel(member.Model)
			member.Model = nil
		elseif not member.Left then
			releasePlayer(run, member)
			if member.Player and member.Player.Parent then
				TrialEvent:FireClient(member.Player, "RunClosed", {})
				if toLobby and run.Online then
					task.spawn(Online.release, run, member) -- Pantheon Online: back to the world at the gate
				elseif toLobby then
					task.spawn(sendToLobby, member.Player)
				end
			end
		end
	end
	Dungeon.destroy(run)
	RealmBuilder.DestroyRun(run.Id)
	runs[run.Id] = nil
	usedSlots[run.Slot] = nil
	local party = run.Party
	if party and parties[party.Id] == party then
		party.State = "Forming"
		party.Run = nil
		for _, m in party.Members do
			m.Ready = false
		end
		broadcastParty(party)
	end
end

endRun = function(run, victory: boolean)
	if runs[run.Id] ~= run or run.Phase == "Ended" then
		return
	end
	run.Phase = "Ended"
	run.Generation += 1
	run.Victory = victory
	if victory then
		run.IchorEarned += settings.IchorVictory
	end
	despawnMobs(run)
	local damage, boons, kills, roster = {}, {}, {}, {}
	for index, member in run.Members do
		-- every member's damage and kills, AI allies (raid companions) too: the results rows read them by UserId, and
		-- an AI ally has none, so it gets a stand-in id ("bot<index>") here (all of them shared key "0" before)
		local id: any = if member.UserId ~= nil then member.UserId else `bot{index}`
		damage[key(id)] = math.round(member.Damage or 0)
		kills[key(id)] = member.Kills or 0
		if not member.IsBot then
			if member.Player then
				boons[key(id)] = BoonService.List(member.Player)
			end
		end
		table.insert(roster, { UserId = id, Name = member.Name, ChampionId = member.ChampionId, IsBot = member.IsBot, Left = member.Left })
		protect(member.Model, settings.EndDelay + 2)
	end
	for _, member in humans(run) do
		if member.Player and not run.Online then -- Pantheon Online runs earn no Ichor, clears or Mastery
			ProgressService.AddIchor(member.Player, run.IchorEarned, true, victory)
			if victory then
				ProgressService.RecordClear(member.Player, run.RealmId)
			end
			local masteryOk, masteryErr = pcall(MasteryService.EndRun, member.Player, member.ChampionId, run, victory)
			if not masteryOk then warn("[Mastery] EndRun: " .. tostring(masteryErr)) end
		end
	end
	run.IchorAwarded = true
	local summary = {
		RunId = run.Id,
		Victory = victory,
		RoomsCleared = run.RoomsCleared,
		RoomCount = #run.Layout,
		Time = math.round(now() - run.StartedAt),
		IchorEarned = run.IchorEarned,
		Kills = kills,
		TotalKills = run.Kills,
		DamageDealt = damage,
		Boons = boons,
		Members = roster,
	}
	if run.Online then
		-- Pantheon Online: the gate's settlement (gold for obols, loot, XP) joins the results screen
		summary.Online = true
		local extra = Online.call(run, "Finish", run, victory, humans(run))
		if type(extra) == "table" then
			for field, value in extra do
				if summary[field] == nil then
					summary[field] = value
				end
			end
		end
	end
	send(run, "RunEnd", summary)
	broadcastRun(run)
	-- the results stay up until each player leaves (LeaveRun) or EndDelay runs out
	task.delay(settings.EndDelay, function()
		closeRun(run, true)
	end)
end

-- A player leaves their run (LeaveRun, leaving the party, or disconnecting). They keep the Ichor earned so far.
local function leaveRun(player: Player, disconnected: boolean)
	local run = runOfPlayer[player]
	local member = run and memberOf(run, player)
	if not run or not member then
		return
	end
	if not run.IchorAwarded and not run.Online then
		ProgressService.AddIchor(player, run.IchorEarned, true, false)
		local masteryOk, masteryErr = pcall(MasteryService.EndRun, player, member.ChampionId, run, false)
			if not masteryOk then warn("[Mastery] EndRun: " .. tostring(masteryErr)) end
	end
	member.Left = true
	member.ActiveOffer = nil
	table.clear(member.OfferQueue)
	clearDownedMark(member)
	run.Votes[member.UserId] = nil
	local at = table.find(run.VoteOrder, member.UserId)
	if at then
		table.remove(run.VoteOrder, at)
	end
	releasePlayer(run, member)
	if not disconnected then
		TrialEvent:FireClient(player, "RunClosed", {})
		if run.Online then
			task.spawn(Online.release, run, member) -- Pantheon Online: back to the world at the gate
		else
			task.spawn(sendToLobby, player)
		end
	end
	if #humans(run) == 0 then
		closeRun(run, false)
		return
	end
	if run.Phase == "Ended" then
		return
	end
	mobCall("SetAudience", run.Id, audience(run))
	broadcastRun(run)
	resolveVotes(run, false)
	task.defer(checkWipe, run)
end

local LANES = { "Healer", "Melee", "Ranged" }

-- `online`: a Pantheon Online dungeon run's opts (TrialService.StartOnlineRun; header), nil for menu runs.
local function startRun(party: Party, allyBots: number, difficulty: string?, realmId: string?, online: any?): (boolean, string?)
	if party.State ~= "Forming" then
		return false, "The party is already in a run."
	end
	-- the realm: the host's pick, if it exists and the host has unlocked it (else realm 1)
	realmId = if type(realmId) == "string" and Realms.Realms[realmId] then realmId else Realms.DefaultRealm
	if not online and realmId ~= Realms.DefaultRealm and not Realms.IsUnlocked(ProgressService.GetClears(party.Host), realmId :: string) then
		return false, `{Realms.Realms[realmId].Name} is locked: clear the realm before it first.`
	end
	local match = matchService()
	for _, m in party.Members do
		if runOfPlayer[m.Player] then
			return false, `{m.Player.DisplayName} is already in a run.`
		end
		if match and type(match.IsPlayerBusy) == "function" and match.IsPlayerBusy(m.Player) then
			return false, `{m.Player.DisplayName} is in a match.`
		end
		if m.Player:GetAttribute("InWorld") and not online then
			return false, `{m.Player.DisplayName} is in the world.` -- Pantheon Online (WorldService) owns their body
		end
	end
	local slot = 0
	while usedSlots[slot] do
		slot += 1
	end
	usedSlots[slot] = true
	nextRunId += 1
	local realm = Realms.Realms[realmId :: string]
	local run = {
		Id = nextRunId,
		Slot = slot,
		Party = party,
		RealmId = realm.Id,
		Layout = table.clone(realm.Rooms), -- the path's counted room kinds once the dungeon is built
		RoomIndex = 1,
		RoomKind = realm.Rooms[1],
		Room = nil :: any,
		Dungeon = nil :: any,
		DState = nil :: any,
		Phase = "Transition",
		Generation = 0,
		Members = {} :: { RunMember },
		Mobs = {} :: { [Model]: any },
		Wave = 0,
		WaveCount = 0,
		WaveSize = 0,
		WavePending = false,
		WavePlan = {},
		Doors = {},
		Votes = {},
		VoteOrder = {},
		VoteDeadline = 0,
		Picked = {},
		Shops = {},
		Reward = nil,
		NextReward = "Boon",
		Difficulty = if difficulty and Config.Bots.Difficulties[difficulty] then difficulty else settings.BotDifficulty,
		Kills = 0,
		RoomsCleared = 0,
		IchorEarned = 0,
		IchorAwarded = false,
		StartedAt = now(),
		Victory = false,
		Online = online, -- Pantheon Online dungeon run (header); nil for menu runs
	}
	local taken = {}
	for index, m in party.Members do
		local player = m.Player
		local championId = if playableChampion(m.ChampionId) then m.ChampionId else defaultChampion(player)
		taken[championId] = true
		local defiance, defianceHealth = Altar.DeathDefiance(ProgressService.GetRank(player, "DeathDefiance"))
		if online then
			defiance, defianceHealth = 0, 0 -- Pantheon Online: no Altar (Trials meta) in the world's dungeons
		end
		local member: RunMember = {
			Player = player,
			UserId = player.UserId,
			Name = player.DisplayName,
			ChampionId = championId,
			IsBot = false,
			Slot = index,
			Model = nil,
			Downed = false,
			DownedPosition = nil,
			DownedMark = nil,
			ReviveProgress = 0,
			ReviveLeases = {},
			PendingRevive = nil,
			DefianceLeft = defiance,
			DefianceHealth = defianceHealth,
			DefiancePending = false,
			Obols = if online then 0 else ProgressService.GetRank(player, "StartingObols") * Altar.Upgrades.StartingObols.PerRank,
			Rerolls = settings.BaseRerolls + (if online then 0 else ProgressService.GetRank(player, "Reroll") * Altar.Upgrades.Reroll.PerRank),
			Damage = 0,
			Kills = 0,
			Left = false,
			OfferQueue = {},
			ActiveOffer = nil,
		}
		table.insert(run.Members, member)
		runOfPlayer[player] = run
		player:SetAttribute("InTrial", true)
		player:SetAttribute("TrialRunId", run.Id)
		player:SetAttribute("ChampionId", championId)
		PracticeService.Leave(player, false)
		if match and type(match.ClearReady) == "function" then
			match.ClearReady(player)
		end
		BoonService.Enable(player, championId)
		if online then
			player:SetAttribute("InOnlineRun", true) -- GearStatService / LootService: gear, level power and loot apply
			continue -- no Altar bonuses or Mastery in a Pantheon Online run
		end
		local healthRank = ProgressService.GetRank(player, "MaxHealth")
		if healthRank > 0 then
			BoonService.AddStat(player, "MaxHealthAdd", healthRank * Altar.Upgrades.MaxHealth.PerRank)
		end
		local damageRank = ProgressService.GetRank(player, "Damage")
		if damageRank > 0 then
			BoonService.AddStat(player, "DamageMult", damageRank * Altar.Upgrades.Damage.PerRank)
		end
		local masteryOk, masteryErr = pcall(MasteryService.BeginRun, player, championId, member)
			if not masteryOk then warn("[Mastery] BeginRun: " .. tostring(masteryErr)) end
	end
	-- ally bots: the lanes the party lacks first (a healer before anything), no champion twice
	local bots = botService()
	local wanted = math.clamp(math.floor(allyBots), 0, math.min(settings.MaxAllyBots, settings.MaxPartySize - #party.Members))
	if wanted > 0 and bots and type(bots.Spawn) == "function" then
		local covered = {}
		for championId in taken do
			local champion = ChampionDefinitions[championId]
			covered[champion and champion.Lane or ""] = true
		end
		local lanes = {}
		for _, lane in LANES do
			if not covered[lane] then
				table.insert(lanes, lane)
			end
		end
		for i = 1, wanted do
			local lane = if #lanes > 0 then table.remove(lanes, 1) :: string else LANES[rng:NextInteger(1, #LANES)]
			local championId = if type(bots.PickChampion) == "function" then bots.PickChampion(lane, taken) else (Config.Bots.Lanes[lane] or Config.Bots.Lanes.Melee)[1]
			taken[championId] = true
			local champion = ChampionDefinitions[championId]
			table.insert(run.Members, {
				Player = nil,
				UserId = nil,
				Name = `{if champion then champion.DisplayName else championId} (AI)`,
				ChampionId = championId,
				IsBot = true,
				Slot = #party.Members + i,
				Model = nil,
				Downed = false,
				DownedPosition = nil,
				DownedMark = nil,
				ReviveProgress = 0,
				ReviveLeases = {},
				PendingRevive = nil,
				DefianceLeft = 0,
				DefianceHealth = 0,
				DefiancePending = false,
				Obols = 0,
				Rerolls = 0,
				Damage = 0,
				Kills = 0,
				Left = false,
				OfferQueue = {},
				ActiveOffer = nil,
			})
		end
	end
	-- group content (FinderService): AI companions that fill the roles the group lacks
	if online and type(online.AllyBots) == "table" then
		for i, entry in online.AllyBots do
			local championId = if type(entry) == "table" and playableChampion(entry.ChampionId) then entry.ChampionId else nil
			if not championId then
				continue
			end
			local champion = ChampionDefinitions[championId]
			table.insert(run.Members, {
				Player = nil,
				UserId = nil,
				Name = if type(entry.Name) == "string" then entry.Name else `{if champion then champion.DisplayName else championId} (AI)`,
				ChampionId = championId,
				IsBot = true,
				Role = entry.Role,
				Slot = #run.Members + 1,
				Model = nil,
				Downed = false,
				DownedPosition = nil,
				DownedMark = nil,
				ReviveProgress = 0,
				ReviveLeases = {},
				PendingRevive = nil,
				DefianceLeft = 0,
				DefianceHealth = 0,
				DefiancePending = false,
				Obols = 0,
				Rerolls = 0,
				Damage = 0,
				Kills = 0,
				Left = false,
				OfferQueue = {},
				ActiveOffer = nil,
			} :: any)
		end
	end
	runs[run.Id] = run
	party.State = "InRun"
	party.Run = run
	if not online then
		broadcastParty(party) -- a Pantheon Online run's party is private
	end
	local ok, err = Dungeon.build(run, realm)
	if runs[run.Id] ~= run then
		return true -- everyone left while it was being built (closeRun has cleaned up)
	end
	if not ok then
		warn(`[TrialService] building the dungeon failed: {err}`)
		closeRun(run, true)
		return false, "The realm could not be built."
	end
	for _, member in run.Members do
		if member.Left then
			continue
		elseif member.IsBot then
			spawnBotMember(run, member, nil, nil)
		else
			local player = member.Player :: Player
			if online then
				-- Pantheon Online: out of the world now (the caller's Enter), then the hero's champion again (leaving the
				-- world restores the lobby pick)
				Online.call(run, "Enter", player)
				player:SetAttribute("ChampionId", member.ChampionId)
			end
			TeamService.Set(player, "A", member.Slot)
			-- LoadCharacter yields; MatchCharacterReady places the body in the room (onCharacterReady)
			task.spawn(function()
				if player.Parent and runOfPlayer[player] == run then
					player:LoadCharacter()
				end
			end)
		end
	end
	mobCall("SetAudience", run.Id, audience(run))
	broadcastRun(run)
	return true
end

----------------------------------------------------------------------------------------------------
-- Parties
----------------------------------------------------------------------------------------------------

local function leaveParty(player: Player, silent: boolean?)
	local party = partyOf[player]
	if not party then
		return
	end
	if runOfPlayer[player] then
		leaveRun(player, not player.Parent)
	end
	partyOf[player] = nil
	for i, m in party.Members do
		if m.Player == player then
			table.remove(party.Members, i)
			break
		end
	end
	if #party.Members == 0 then
		parties[party.Id] = nil
		broadcastPartyClosed(party)
	else
		if party.Host == player then
			party.Host = party.Members[1].Player
		end
		broadcastParty(party)
	end
	if not silent then
		sendNoParty(player)
	end
end

local function createParty(player: Player): Party
	local current = partyOf[player]
	if current and #current.Members == 1 and current.State == "Forming" then
		broadcastParty(current)
		return current
	end
	leaveParty(player, true)
	nextPartyId += 1
	local party: Party = {
		Id = nextPartyId,
		Host = player,
		Members = { { Player = player, ChampionId = defaultChampion(player), Ready = false } },
		State = "Forming",
		Run = nil,
	}
	parties[party.Id] = party
	partyOf[player] = party
	broadcastParty(party)
	return party
end

local function joinParty(player: Player, partyId: any): (boolean, string?)
	local party = typeof(partyId) == "number" and parties[partyId]
	if not party then
		return false, "That party no longer exists."
	end
	if party.State ~= "Forming" then
		return false, "That party is already in a run."
	end
	if partyOf[player] == party then
		return true
	end
	if #party.Members >= settings.MaxPartySize then
		return false, "That party is full."
	end
	if runOfPlayer[player] then
		return false, "Leave your run first."
	end
	leaveParty(player, true)
	table.insert(party.Members, { Player = player, ChampionId = defaultChampion(player), Ready = false })
	partyOf[player] = party
	broadcastParty(party)
	return true
end

local function partyMember(player: Player): (Party?, PartyMember?)
	local party = partyOf[player]
	if not party then
		return nil, nil
	end
	for _, m in party.Members do
		if m.Player == player then
			return party, m
		end
	end
	return nil, nil
end

----------------------------------------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------------------------------------

local function takeActionToken(player: Player): boolean
	local t = os.clock()
	local bucket = actionBuckets[player]
	if not bucket then
		bucket = { Tokens = settings.ActionBurst, Last = t }
		actionBuckets[player] = bucket
	end
	bucket.Tokens = math.min(bucket.Tokens + (t - bucket.Last) * settings.ActionRate, settings.ActionBurst)
	bucket.Last = t
	if bucket.Tokens < 1 then
		return false
	end
	bucket.Tokens -= 1
	return true
end

local function onPickBoon(player: Player, offerId: any, index: any)
	local run = runOfPlayer[player]
	local member = run and memberOf(run, player)
	if not member or typeof(offerId) ~= "number" or typeof(index) ~= "number" then
		return
	end
	local offer = member.ActiveOffer
	if not offer or offer.Id ~= offerId then
		return
	end
	local choice = offer.Choices[math.floor(index)]
	if not choice then
		return
	end
	BoonService.Grant(player, choice.Id, choice.Rarity)
	nextOffer(member)
	broadcastRun(run)
end

local function onReroll(player: Player, offerId: any)
	local run = runOfPlayer[player]
	local member = run and memberOf(run, player)
	if not member or typeof(offerId) ~= "number" then
		return
	end
	local offer = member.ActiveOffer
	if not offer or offer.Id ~= offerId or member.Rerolls <= 0 then
		return
	end
	local exclude = {}
	for _, choice in offer.Choices do
		table.insert(exclude, choice.Id)
	end
	local choices = BoonService.MakeOffer(player, settings.OfferSize, offer.Elite, exclude)
	if #choices == 0 then
		return
	end
	member.Rerolls -= 1
	nextOfferId += 1
	offer.Id = nextOfferId
	offer.Choices = choices
	sendOffer(member, offer)
	broadcastRun(run)
end

local function onBuy(player: Player, offerId: any, index: any)
	local run = runOfPlayer[player]
	local member = run and memberOf(run, player)
	if not member or typeof(offerId) ~= "number" or typeof(index) ~= "number" then
		return
	end
	local shop = run.Shops[player]
	if not shop or shop.Id ~= offerId then
		return
	end
	local item = shop.Items[math.floor(index)]
	if not item or item.Sold then
		return
	end
	if member.Obols < item.Price then
		notice(player, "Not enough obols.")
		return
	end
	if item.Kind == "Heal" and not memberAlive(member) then
		return
	end
	member.Obols -= item.Price
	item.Sold = true
	if item.Kind == "Boon" and item.BoonId then
		BoonService.Grant(player, item.BoonId, item.Rarity)
	elseif item.Kind == "Heal" then
		healFraction(member.Model, settings.ShopHealFraction)
	elseif item.Kind == "MaxHealth" then
		BoonService.AddStat(player, "MaxHealthAdd", settings.ShopMaxHealth)
	elseif item.Kind == "Reroll" then
		member.Rerolls += 1
	end
	TrialEvent:FireClient(player, "ShopOffer", shopView(shop))
	broadcastRun(run)
end

local function onPickChoice(player: Player, kind: any)
	local run = runOfPlayer[player]
	local member = run and memberOf(run, player)
	if not member or run.RoomKind ~= "Choice" or (run.Phase ~= "Choosing" and run.Phase ~= "Cleared") then
		return
	end
	if kind ~= "Shop" and kind ~= "Fountain" and kind ~= "Shrine" then
		return
	end
	local spots = run.Room and run.Room.ChoiceSpots
	local spot = spots and spots[kind]
	if spot then
		-- used at its prop (lenient: the client opens the card a little closer than this)
		local root = rootOf(member.Model)
		if not root or Vector3.new(root.Position.X - spot.X, 0, root.Position.Z - spot.Z).Magnitude > settings.ChoiceUseRange then
			return
		end
	end
	local picked = run.Picked[player]
	if picked and picked ~= kind then
		notice(player, "You have already made your choice in this room.")
		return
	end
	if kind == "Shop" then
		run.Picked[player] = kind
		openShop(run, member)
	elseif picked then
		return -- the fountain and the shrine are one use
	elseif kind == "Fountain" then
		if not memberAlive(member) then
			return
		end
		run.Picked[player] = kind
		healFraction(member.Model, settings.FountainHeal)
		-- ally bots can't pick: the first fountain use in the room heals them too
		if not run.Picked.BotsHealed then
			run.Picked.BotsHealed = true
			for _, other in run.Members do
				if other.IsBot and memberAlive(other) and other.Model then
					healFraction(other.Model, settings.FountainHeal)
				end
			end
		end
	elseif kind == "Shrine" then
		run.Picked[player] = kind
		offerBoon(run, member, "Shrine", false)
	end
	run.Choice = run.Picked[player] -- the latest pick (RunState.Choice is each player's own)
	broadcastRun(run)
end

local function onRevive(player: Player, userId: any)
	local run = runOfPlayer[player]
	local member = run and memberOf(run, player)
	if not member or not memberAlive(member) then
		return
	end
	local target = memberByUserId(run, tonumber(userId))
	if target and target ~= member and target.Downed then
		target.ReviveLeases[player] = os.clock() + settings.ReviveLease
	end
end

local function onTrialAction(player: Player, action: any, a: any, b: any)
	if typeof(action) ~= "string" or not takeActionToken(player) then
		return
	end
	if action == "CreateParty" then
		if runOfPlayer[player] then
			return
		end
		createParty(player)
	elseif action == "JoinParty" then
		local ok, reason = joinParty(player, a)
		if not ok and reason then
			notice(player, reason)
		end
	elseif action == "LeaveParty" then
		leaveParty(player)
	elseif action == "SetChampion" then
		local party, m = partyMember(player)
		if party and m and party.State == "Forming" and playableChampion(a) then
			m.ChampionId = a
			player:SetAttribute("ChampionId", a)
			broadcastParty(party)
		end
	elseif action == "SetReady" then
		local party, m = partyMember(player)
		if party and m and party.State == "Forming" and typeof(a) == "boolean" then
			m.Ready = a
			broadcastParty(party)
		end
	elseif action == "StartRun" then
		local party = partyOf[player] or createParty(player)
		if party.Host ~= player then
			notice(player, "Only the party leader can start the run.")
			return
		end
		for _, m in party.Members do
			if m.Player ~= party.Host and not m.Ready then
				notice(player, `{m.Player.DisplayName} isn't ready.`)
				return
			end
		end
		local options = if typeof(a) == "table" then a else {}
		local allyBots = if typeof(options.AllyBots) == "number" and options.AllyBots == options.AllyBots then options.AllyBots else 0
		local difficulty = if typeof(options.Difficulty) == "string" then options.Difficulty else nil
		local realmId = if typeof(options.Realm) == "string" then options.Realm else nil
		local ok, reason = startRun(party, allyBots, difficulty, realmId)
		if not ok and reason then
			for _, m in party.Members do
				notice(m.Player, reason)
			end
		end
	elseif action == "PickBoon" then
		onPickBoon(player, a, b)
	elseif action == "Reroll" then
		onReroll(player, a)
	elseif action == "Buy" then
		onBuy(player, a, b)
	elseif action == "PickChoice" then
		onPickChoice(player, a)
	elseif action == "Revive" then
		onRevive(player, a)
	elseif action == "LeaveRun" then
		leaveRun(player, false)
	elseif action == "BuyAltar" then
		if runOfPlayer[player] then
			notice(player, "The Altar can only be used in the lobby.")
			return
		end
		local ok, reason = ProgressService.BuyAltar(player, a)
		if not ok then
			notice(player, if reason == "Ichor" then "Not enough Ichor." elseif reason == "Maxed" then "Already at the highest rank." else "Can't buy that.")
		end
	elseif action == "GetProgress" then
		ProgressService.Publish(player)
		local party = partyOf[player]
		if party then
			TrialEvent:FireClient(player, "Party", partyView(party))
		end
		local run = runOfPlayer[player]
		if run then
			TrialEvent:FireClient(player, "RunState", runStateData(run))
			local member = memberOf(run, player)
			if member and member.ActiveOffer then
				sendOffer(member, member.ActiveOffer)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Ticking: revive, doors, reward pickup, waves
----------------------------------------------------------------------------------------------------

local function reviveTick(run, dt: number)
	local changed = false
	local noStand = noStandRevive(run)
	for _, member in run.Members do
		if not member.Downed or member.Left or member.PendingRevive or member.DefiancePending or not member.DownedPosition then
			continue
		end
		if noStand then
			continue -- a raid boss fight: only a resurrection brings them back
		end
		local helped = false
		local helper: string? = nil
		local t = os.clock()
		for _, other in run.Members do
			if other ~= member and memberAlive(other) then
				local root = rootOf(other.Model)
				if root and flat(root.Position - member.DownedPosition).Magnitude <= settings.ReviveRadius then
					local holding = other.IsBot or not settings.ReviveNeedsHold
						or (other.Player ~= nil and (member.ReviveLeases[other.Player] or 0) > t)
					if holding then
						helped = true
						helper = other.Name
						break
					end
				end
			end
		end
		local before = member.ReviveProgress
		if helped then
			member.ReviveProgress += dt
		else
			member.ReviveProgress = math.max(member.ReviveProgress - dt, 0)
		end
		local body = member.Model
		if body and body.Parent then
			body:SetAttribute("ReviveProgress", math.clamp(member.ReviveProgress / settings.ReviveTime, 0, 1))
			-- RevivedBy: who is standing over them right now (nil when no one is), for DownedController's label
			body:SetAttribute("RevivedBy", helper)
		end
		if member.ReviveProgress >= settings.ReviveTime then
			revive(run, member, settings.ReviveHealth, member.DownedPosition)
		elseif math.floor(before * 4) ~= math.floor(member.ReviveProgress * 4) then
			changed = true
		end
	end
	if changed then
		broadcastRun(run)
	end
end

local function rewardTick(run)
	local reward = run.Reward
	if not reward or reward.Collected then
		return
	end
	for _, member in humans(run) do
		local root = memberAlive(member) and rootOf(member.Model)
		if root and flat(root.Position - reward.Position).Magnitude <= settings.RewardPickupRadius then
			collectReward(run)
			return
		end
	end
end

local function tick(dt: number)
	for _, run in runs do
		if run.Phase == "Ended" or run.Phase == "Transition" then
			continue
		end
		local ok, err = pcall(function()
			reviveTick(run, dt)
			if runs[run.Id] ~= run then
				return
			end
			Dungeon.tick(run)
			if runs[run.Id] ~= run then
				return
			end
			if run.Phase == "Fighting" then
				checkWaves(run)
			end
			rewardTick(run)
			updateDoorVotes(run)
		end)
		if not ok then
			warnOnce("tick" .. tostring(err), `[TrialService] run {run.Id} tick errored: {err}`)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Combat hooks
----------------------------------------------------------------------------------------------------

local function onDied(model: Model, killer: Model?)
	local owner = memberOfModel[model]
	if owner and owner.Member.Model == model and runs[owner.Run.Id] == owner.Run then
		onMemberDied(owner.Run, owner.Member, model)
		return
	end
	for _, run in runs do
		local info = run.Mobs[model]
		if info then
			run.Kills += 1
			local killerOwner = killer and memberOfModel[killer]
			if killerOwner and killerOwner.Run == run then
				killerOwner.Member.Kills += 1
			end
			local root = rootOf(model)
			local position = if root then root.Position else run.Room.Center
			-- Obols: MobService rolls each mob's drop into its Obols attribute as it dies (summoned mobs drop 0);
			-- read it a moment later so its own died handling has run. Without one, the Config.Trials amounts.
			task.defer(function()
				if runs[run.Id] ~= run then
					return
				end
				local amount = model:GetAttribute("Obols")
				if typeof(amount) ~= "number" then
					amount = if model:GetAttribute("MobSummoned") then 0
						elseif info.Boss then settings.ObolsBoss
						elseif info.Elite then settings.ObolsElite
						else rng:NextInteger(settings.ObolsPerMob[1], settings.ObolsPerMob[2])
				end
				local shown = 0
				for _, member in run.Members do
					shown = math.max(shown, addObols(member, amount))
				end
				if shown > 0 then
					send(run, "Reward", { Kind = "Obols", Amount = shown, Position = position, Drop = true })
					broadcastRun(run)
				end
			end)
			if info.Boss and run.Phase == "Fighting" then
				-- the warden falls: the room (and the realm) is won, whatever adds remain
				task.defer(roomCleared, run)
			else
				task.defer(checkWaves, run)
			end
			broadcastRun(run)
			return
		end
	end
	-- mobs a scripted Online room spawns straight through MobService (RaidService encounters) are not in run.Mobs;
	-- they carry the run's id (attribute RunId), so the results screen still counts them
	local runId = model:GetAttribute("RunId")
	local run = if runId ~= nil then runs[runId] else nil
	if run and run.Online and not model:GetAttribute("MobSummoned") then
		run.Kills += 1
		local killerOwner = killer and memberOfModel[killer]
		if killerOwner and killerOwner.Run == run then
			killerOwner.Member.Kills += 1
		end
	end
end

local function onStat(source: Model, statName: string, amount: number, _target: Model?)
	if statName ~= "Damage" then
		return
	end
	local owner = memberOfModel[source]
	if owner then
		owner.Member.Damage += amount
	end
end

----------------------------------------------------------------------------------------------------
-- Public API (tests, other services)
----------------------------------------------------------------------------------------------------

function TrialService.IsInRun(player: Player): boolean
	return runOfPlayer[player] ~= nil
end

function TrialService.GetRunOf(player: Player): any
	return runOfPlayer[player]
end

-- The region of the room a run player is in (nil outside Trials).
function TrialService.RegionOf(player: Player): any
	local run = runOfPlayer[player]
	return if run and run.Dungeon then run.Dungeon.Region else nil
end

-- Starts a solo run for `player` (debug / tests).
function TrialService.StartSolo(player: Player, championId: string?, allyBots: number?, difficulty: string?, realmId: string?): (boolean, string?)
	if runOfPlayer[player] then
		return false, "already in a run"
	end
	local party = createParty(player)
	if #party.Members > 1 then
		leaveParty(player, true)
		party = createParty(player)
	end
	if championId and playableChampion(championId) then
		party.Members[1].ChampionId = championId
	end
	return startRun(party, allyBots or 0, difficulty, realmId)
end

-- Pantheon Online (header): starts a dungeon run of realm `realmId` for `players` (1..MaxPartySize; the first is the
-- host) with their heroes. opts: { Level, MobPower, Champions = { [Player] = championId }, ReturnTo = { ZoneId, GateId,
-- ... }, and the hooks Enter(player), Exit(player, member, run) -> handled?, Finish(run, victory, members) -> extra
-- RunEnd fields?, Character(player, character) }. Yields while the dungeon builds. Returns (ok, reason?, runId?).
function TrialService.StartOnlineRun(players: { Player }, realmId: string?, opts: { [string]: any }): (boolean, string?, number?)
	if type(players) ~= "table" or #players == 0 or type(opts) ~= "table" then
		return false, "No party."
	end
	local champions = if type(opts.Champions) == "table" then opts.Champions else {}
	local members: { PartyMember } = {}
	local cap = if type(opts.MaxPartySize) == "number" then math.clamp(math.floor(opts.MaxPartySize), 1, 12) else settings.MaxPartySize
	for _, player in players do
		if #members >= cap then
			break
		end
		if typeof(player) ~= "Instance" or not player:IsA("Player") or player.Parent ~= Players then
			continue
		end
		if runOfPlayer[player] then
			return false, `{player.DisplayName} is already in a run.`
		end
		if partyOf[player] then
			leaveParty(player, true) -- a Trials lobby party left forming from before they entered the world
		end
		local championId = champions[player]
		table.insert(members, {
			Player = player,
			ChampionId = if playableChampion(championId) then championId else defaultChampion(player),
			Ready = true,
		})
	end
	if #members == 0 then
		return false, "No party."
	end
	-- a private party (never in `parties`): nothing in the lobby lists it, closeRun leaves it alone
	nextPartyId += 1
	local party: Party = { Id = nextPartyId, Host = members[1].Player, Members = members, State = "Forming", Run = nil }
	local ok, reason = startRun(party, 0, nil, realmId, opts)
	local run = party.Run
	return ok, reason, if ok and run then run.Id else nil
end

-- Pantheon Online (rifts, RiftService): ends the Online run `runId` now (victory: its RunEnd results screen, then the
-- usual EndDelay / LeaveRun exits). False when there is no such live Online run.
function TrialService.EndOnlineRun(runId: number, victory: boolean): boolean
	local run = runs[runId]
	if not run or not run.Online or run.Phase == "Ended" then
		return false
	end
	endRun(run, victory == true)
	return true
end

-- Group content (header): the live run table (read only), or nil.
function TrialService.GetRun(runId: number): any
	return runs[runId]
end

-- Group content: ends a scripted room's fight as cleared (a Boss room ends the run in victory).
function TrialService.ClearOnlineRoom(runId: number): boolean
	local run = runs[runId]
	if not run or not run.Online or run.Phase ~= "Fighting" then
		return false
	end
	run.Scripted = nil
	roomCleared(run)
	return true
end

-- Group content: a wipe. The fight in progress is called off (its room can be entered again), every member gets
-- back up and everyone is moved to `position` (a floor point; default the start hall).
function TrialService.ResetOnlineRoom(runId: number, position: Vector3?): boolean
	local run = runs[runId]
	if not run or not run.Online or run.Phase == "Ended" then
		return false
	end
	local st, d = run.DState, run.Dungeon
	if st and st.Active then
		st.Entered[st.Active] = nil
		st.Explored[st.Active] = true
		st.Active = nil
	end
	run.Scripted = nil
	run.Generation += 1
	run.Phase = "Exploring"
	despawnMobs(run)
	if d then
		Dungeon.refreshGates(run)
	end
	local at = position or (d and DungeonBuilder.SpawnPoint(d, d.Rooms[d.StartId], 1)) or nil
	for _, member in run.Members do
		if member.Left then
			continue
		end
		local spot = if at and d then DungeonBuilder.ClearPointNear(d, at + Vector3.new(((member.Slot - 1) % 5 - 2) * 4, 0, math.floor((member.Slot - 1) / 5) * 4), 1.5, nil) else at
		if member.Downed or not memberAlive(member) then
			if not member.PendingRevive then
				revive(run, member, 1, spot)
			end
		elseif spot then
			Dungeon.teleport(run, member, spot)
			healFraction(member.Model, 1)
		end
	end
	broadcastRun(run)
	return true
end

-- Group content: raises one downed member (`model` = their downed body) with `fraction` health at `position` (default
-- where they fell). True when someone was raised.
function TrialService.ReviveOnline(runId: number, model: Model, fraction: number, position: Vector3?): boolean
	local run = runs[runId]
	local owner = memberOfModel[model]
	if not run or not owner or owner.Run ~= run or run.Phase == "Ended" then
		return false
	end
	local member = owner.Member
	if not member.Downed or member.PendingRevive or member.Left then
		return false
	end
	revive(run, member, math.clamp(fraction, 0.05, 1), position or member.DownedPosition)
	return true
end

function TrialService.State()
	local out = {}
	for id, run in runs do
		local members = {}
		for _, member in run.Members do
			table.insert(members, {
				Name = member.Name,
				ChampionId = member.ChampionId,
				IsBot = member.IsBot,
				Downed = member.Downed,
				Left = member.Left,
				Obols = member.Obols,
				Health = member.Model and member.Model:GetAttribute("Health") or 0,
				Boons = if member.Player then BoonService.List(member.Player) else {},
			})
		end
		out[tostring(id)] = {
			Phase = run.Phase,
			RoomIndex = run.RoomIndex,
			RoomCount = #run.Layout,
			RoomKind = run.RoomKind,
			Layout = run.Dungeon and run.Dungeon.LayoutId or "",
			RoomId = run.Room and run.Room.Id or "",
			Dungeon = Dungeon.view(run),
			Wave = run.Wave,
			WaveCount = run.WaveCount,
			MobsAlive = aliveMobs(run),
			Doors = #run.Doors,
			Votes = run.Votes,
			Kills = run.Kills,
			RoomsCleared = run.RoomsCleared,
			IchorEarned = run.IchorEarned,
			Members = members,
			Center = run.Room and run.Room.Center or nil,
		}
	end
	local partyList = {}
	for id, party in parties do
		local names = {}
		for _, m in party.Members do
			table.insert(names, m.Player.Name)
		end
		partyList[tostring(id)] = { Host = party.Host.Name, State = party.State, Members = names }
	end
	return { Runs = out, Parties = partyList, MobService = mobService() ~= nil }
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local function findPlayer(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

function TrialService.Start()
	RealmBuilder.GetRoot()

	CharacterService.MatchCharacterReady:Connect(onCharacterReady)
	CombatService.Died:Connect(onDied)
	table.insert(CombatService.StatListeners, onStat)

	TrialAction.OnServerEvent:Connect(RemoteGuard.Wrap("TrialAction", onTrialAction))

	Players.PlayerAdded:Connect(function(player)
		task.defer(sendPartyList)
		task.defer(function()
			if player.Parent then
				ProgressService.Publish(player)
			end
		end)
	end)
	Players.PlayerRemoving:Connect(function(player)
		leaveRun(player, true)
		leaveParty(player, true)
		actionBuckets[player] = nil
	end)

	-- MobService.Died (model, killer, mobId, runId) as well as CombatService.Died: either one re-checks the waves
	-- (a mob removed without dying through CombatService still advances the room)
	task.defer(function()
		local mobs = mobService()
		local signal = mobs and mobs.Died
		if type(signal) == "table" and type(signal.Connect) == "function" then
			signal:Connect(function(_model, _killer, _mobId, runId)
				local run = if typeof(runId) == "number" then runs[runId] else nil
				if run then
					task.defer(checkWaves, run)
				end
			end)
		end
	end)

	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulated += dt
		if accumulated < 0.2 then
			return
		end
		local elapsed = accumulated
		accumulated = 0
		tick(elapsed)
	end)

	-- Debug commands (TrainingService.RegisterDebugCommand)
	TrainingService.RegisterDebugCommand("TrialStart", function(playerName: string?, championId: string?, allyBots: number?, difficulty: string?, realmId: string?)
		local target = findPlayer(playerName)
		if not target then
			return "no player"
		end
		if realmId then
			ProgressService.UnlockAllRealms(target) -- debug starts may pick any realm
		end
		local ok, reason = TrialService.StartSolo(target, championId, allyBots, difficulty, realmId)
		return if ok then true else reason
	end)
	-- Kills the room's mobs and skips its remaining waves, so the room clears.
	TrainingService.RegisterDebugCommand("TrialSkipRoom", function()
		local skipped = 0
		for _, run in runs do
			if run.Phase == "Fighting" then
				run.Generation += 1 -- pending waves never come
				run.Wave = math.max(run.Wave, run.WaveCount)
				run.WavePending = false
				for model in run.Mobs do
					if CombatService.IsAlive(model) then
						CombatService.Kill(model, nil)
					end
				end
				if run.Phase == "Fighting" then
					roomCleared(run)
				end
				skipped += 1
			end
		end
		return skipped
	end)
	-- Teleports the party of the first (or `runId`'s) run to a dungeon room: TrialGoto("A2"), TrialGoto(3) (the
	-- counted room at that depth on the path). Without a room id it lists the rooms.
	TrainingService.RegisterDebugCommand("TrialGoto", function(roomId: any, runId: number?)
		for id, run in runs do
			if runId == nil or id == runId then
				if run.Phase == "Ended" or run.Phase == "Transition" then
					return "run not walkable (" .. run.Phase .. ")"
				end
				return Dungeon.moveParty(run, roomId)
			end
		end
		return "no run"
	end)
	TrainingService.RegisterDebugCommand("TrialGrantBoon", function(playerName: string?, boonId: string?, rarity: string?)
		-- also accepts (boonId, rarity) with no player name
		if typeof(playerName) == "string" and Boons.Get(playerName) and not Players:FindFirstChild(playerName) then
			playerName, boonId, rarity = nil, playerName, boonId
		end
		local target = findPlayer(playerName)
		if not target then
			return "no player"
		end
		if typeof(boonId) ~= "string" or not Boons.Get(boonId) then
			return "unknown boon"
		end
		if not BoonService.IsEnabled(target) then
			return "not in a run"
		end
		local ok = BoonService.Grant(target, boonId, rarity or "Common")
		local run = runOfPlayer[target]
		if run then
			broadcastRun(run)
		end
		return ok
	end)
	-- Downs a run member (to test the downed look and reviving): a player's or bot's name, "bot" for the first
	-- standing ally bot, or nothing for the first standing player.
	TrainingService.RegisterDebugCommand("TrialDown", function(name: string?)
		for _, run in runs do
			for _, member in run.Members do
				local matches = if name == nil then not member.IsBot
					elseif name == "bot" then member.IsBot
					else member.Name == name
				if matches and memberAlive(member) and member.Model then
					CombatService.Kill(member.Model, nil)
					return member.Name
				end
			end
		end
		return "no standing member"
	end)
	TrainingService.RegisterDebugCommand("TrialUnlockRealms", function(playerName: string?)
		local target = findPlayer(playerName)
		if not target then
			return "no player"
		end
		ProgressService.UnlockAllRealms(target)
		return ProgressService.GetClears(target)
	end)
	TrainingService.RegisterDebugCommand("TrialState", function()
		return TrialService.State()
	end)
	TrainingService.RegisterDebugCommand("TrialEnd", function()
		local ended = 0
		for _, run in runs do
			closeRun(run, true)
			ended += 1
		end
		return ended
	end)
	TrainingService.RegisterDebugCommand("TrialIchor", function(playerName: string?, amount: number?)
		local target = findPlayer(playerName)
		if not target then
			return "no player"
		end
		ProgressService.SetIchor(target, amount or 1000)
		return ProgressService.GetIchor(target)
	end)
end

return TrialService
