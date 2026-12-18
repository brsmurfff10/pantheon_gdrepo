-- Pantheon Online parties, inspect and the server's combat flag (ONLINE.md "Wave 3: the Living World", stream C).
--
-- Parties (in-game, this server only; up to MAX_PARTY = 4):
--   * Invite: the leader (or anyone not yet in a party, who becomes the leader when the first invite is accepted)
--     invites a player who has a hero. An invite lives INVITE_TTL seconds; one pending invite per (inviter, target).
--   * Accept joins the inviter's party (made on the spot when the inviter has none), if it still has room; Decline
--     drops the invite. Leave, Kick (leader), Promote (leader). The leader leaving passes the lead to the next member;
--     a party left with one member dissolves. Leaving the server is leaving the party.
--   * Player attribute PartyId (string, "" never: nil when not in a party) is the contract other streams read
--     (D group credit, E, Minimap dots, Nameplates, DungeonGateService.gatherParty).
--   * Shared kill credit: ExpandCredit(set, mobModel) adds, for every player in `set`, their party members who are
--     InWorld, alive and within CREDIT_RADIUS (80) studs of the mob. ProgressionService (XP) and QuestService (kill
--     objectives) call it from MobService.Died before they award (small guarded hooks there).
--   * No custom text: parties have no names, so nothing players type is shown to others.
-- Inspect: ("Inspect", userId) -> OnlineEvent "Inspect" with a read-only snapshot of that hero (level, Vessel, title,
--   equipped items, ability loadout with ranks). One per second per player.
-- Combat flag: player attribute Fighting (bool, server-set) is true while the player dealt or took damage in the last
--   COMBAT_HOLD (6) seconds (CombatService.DamagedListeners). Nameplates draw it; TradeService cancels on it.
-- Chat commands (TextChatService, server-side TextChatCommands, never delivered as chat): /invite <name>, /leave,
--   /kick <name>, /inspect <name>, /party (opens the Social panel). /trade is TradeService's. Whispers use Roblox's
--   built-in /w (TextChatService.CreateDefaultCommands).
--
-- OnlineAction handled: PartyInvite(userId), PartyAccept(fromUserId), PartyDecline(fromUserId), PartyLeave(),
--   PartyKick(userId), PartyPromote(userId), Inspect(userId), GetState (re-sends "Party" and "Finder").
-- Group finder: FinderList(activity | "" to unlist; Questing / WorldBoss / Events / Dungeon), FinderJoin(listerUserId),
--   FinderAnswer(fromUserId, accept: boolean), FinderGet. Fires "Finder" { Listings = {{ UserId, Name, ChampionId,
--   Level, Zone, Activity, Size, Max, Since }} } (to everyone in the world when it changes) and "PartyJoinRequest"
--   { FromUserId, FromName, Level, Expires } (to the lister).
-- OnlineEvent fired:
--   "Party"        { Id = string | false, Leader = userId?, Members = {{ UserId, Name, Hero, ChampionId, Level }},
--                   Invites = {{ FromUserId, FromName, Expires }} }   (roster; clients read live HP / zone / level from
--                   attributes: character Health / MaxHealth, player OnlineLevel / OnlineZone / ChampionId)
--   "PartyInvite"  { FromUserId, FromName, Expires }   (a new invite to you)
--   "Inspect"      { UserId, Name, Hero, Level, ChampionId, Title?, Power?, Equipment = { [slot] = Item },
--                   Loadout = {{ Slot, AbilityId, Rank }} }
--   "OpenSocial"   {}  (the /party command)
--   "Toast"
-- API (server):
--   PartyService.PartyOf(player) -> { Id, Leader, Members = { Player } }?   (do not mutate)
--   PartyService.Members(player) -> { Player }        the player's party (just { player } when solo)
--   PartyService.SameParty(a, b) -> boolean
--   PartyService.ExpandCredit(set: { [Player]: true }, mob: Model)   adds nearby party members to `set`
--   PartyService.InCombat(player) -> boolean
--   PartyService.FindPlayer(text, except?) -> Player?   by name / display name / hero name (exact, else unique prefix)
--   PartyService.Changed  Signal (party id) when a roster changes
--   PartyService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local Loadout = require(ReplicatedStorage.Shared.Loadout)
local Classes = require(ReplicatedStorage.Shared.Online.Classes)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getCombatService = OnlineNet.Lazy("CombatService")
local getTradeService = OnlineNet.Lazy("Online/TradeService")

local PartyService = {}
PartyService.Changed = Signal.new() -- (partyId)

local MAX_PARTY = 4
local INVITE_TTL = 60
local CREDIT_RADIUS = 80
local COMBAT_HOLD = 6
local INVITE_COOLDOWN = 1
local INSPECT_COOLDOWN = 1

type Party = { Id: string, Leader: Player, Members: { Player } }
type Invite = { From: Player, Expires: number }

local started = false
local nextId = 0
local parties: { [string]: Party } = {}
local partyOf: { [Player]: Party } = {}
local invites: { [Player]: { [Player]: Invite } } = {} -- target -> inviter -> invite
local lastUse: { [Player]: { [string]: number } } = {}
local combatUntil: { [Player]: number } = {}

-- Helpers ----------------------------------------------------------------------------------------------------

local function cooldown(player: Player, key: string, seconds: number): boolean
	local now = os.clock()
	local uses = lastUse[player]
	if not uses then
		uses = {}
		lastUse[player] = uses
	end
	if uses[key] and now - uses[key] < seconds then
		return false
	end
	uses[key] = now
	return true
end

local function hero(player: Player): any
	local ps = getProfileService()
	if not (ps and ps.IsLoaded(player)) then
		return nil
	end
	return ps.Active(player)
end

local function heroName(player: Player): string
	local name = player:GetAttribute("OnlineHero")
	return if typeof(name) == "string" and name ~= "" then name else player.DisplayName
end

local function byUserId(userId: any): Player?
	if not OnlineNet.IsInt(userId, 1) then
		return nil
	end
	local other = Players:GetPlayerByUserId(userId)
	return if other and other.Parent == Players then other else nil
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function alive(player: Player): boolean
	local character = player.Character
	if not character then
		return false
	end
	local health = character:GetAttribute("Health")
	return typeof(health) ~= "number" or health > 0
end

function PartyService.FindPlayer(text: any, except: Player?): Player?
	if typeof(text) ~= "string" then
		return nil
	end
	local wanted = string.lower((string.gsub(text, "^%s*@?", "")))
	wanted = string.gsub(wanted, "%s+$", "")
	if wanted == "" then
		return nil
	end
	local prefixMatch: Player? = nil
	local prefixCount = 0
	for _, other in Players:GetPlayers() do
		if other ~= except then
			local names = { string.lower(other.Name), string.lower(other.DisplayName), string.lower(heroName(other)) }
			for _, name in names do
				if name == wanted then
					return other
				end
			end
			for _, name in names do
				if string.sub(name, 1, #wanted) == wanted then
					prefixMatch = other
					prefixCount += 1
					break
				end
			end
		end
	end
	return if prefixCount == 1 then prefixMatch else nil
end

-- Publishing -------------------------------------------------------------------------------------------------

local function invitesFor(player: Player): { any }
	local list = {}
	local now = os.time()
	for from, invite in invites[player] or {} do
		if invite.Expires > now and from.Parent == Players then
			table.insert(list, { FromUserId = from.UserId, FromName = heroName(from), Expires = invite.Expires })
		end
	end
	return list
end

local function snapshot(party: Party?): any
	if not party then
		return { Id = false, Members = {} }
	end
	local members = {}
	for _, member in party.Members do
		local h = hero(member)
		table.insert(members, {
			UserId = member.UserId,
			Name = member.DisplayName,
			Hero = heroName(member),
			ChampionId = member:GetAttribute("ChampionId") or (h and h.ChampionId) or nil,
			Class = Classes.Of(h), -- the class is the character; ChampionId is only its appearance
			Level = member:GetAttribute("OnlineLevel") or (h and h.Level) or 1,
		})
	end
	return { Id = party.Id, Leader = party.Leader.UserId, Members = members }
end

local function publish(player: Player)
	local data = snapshot(partyOf[player])
	data.Invites = invitesFor(player)
	OnlineNet.Fire(player, "Party", data)
end

local function publishParty(party: Party)
	for _, member in party.Members do
		publish(member)
	end
	PartyService.Changed:Fire(party.Id)
end

-- Roster -----------------------------------------------------------------------------------------------------

local function setAttribute(player: Player, party: Party?)
	if player.Parent then
		player:SetAttribute("PartyId", if party then party.Id else nil)
	end
end

local function newParty(leader: Player): Party
	nextId += 1
	local party: Party = { Id = "P" .. nextId, Leader = leader, Members = { leader } }
	parties[party.Id] = party
	partyOf[leader] = party
	setAttribute(leader, party)
	return party
end

local function dissolve(party: Party)
	parties[party.Id] = nil
	for _, member in party.Members do
		if partyOf[member] == party then
			partyOf[member] = nil
			setAttribute(member, nil)
			publish(member)
		end
	end
	PartyService.Changed:Fire(party.Id)
end

local function removeMember(player: Player, reason: string?)
	local party = partyOf[player]
	if not party then
		return
	end
	local index = table.find(party.Members, player)
	if index then
		table.remove(party.Members, index)
	end
	partyOf[player] = nil
	setAttribute(player, nil)
	publish(player)
	if #party.Members <= 1 then
		if reason then
			for _, member in party.Members do
				OnlineNet.Toast(member, reason, "Info")
			end
		end
		dissolve(party)
		return
	end
	if party.Leader == player then
		party.Leader = party.Members[1]
		OnlineNet.Toast(party.Leader, "You lead the party now.", "Info")
	end
	for _, member in party.Members do
		if reason then
			OnlineNet.Toast(member, reason, "Info")
		end
	end
	publishParty(party)
end

-- Actions ----------------------------------------------------------------------------------------------------

local function invite(player: Player, target: Player?)
	if not target or target == player then
		OnlineNet.Toast(player, "Player not found.", "Warn")
		return
	end
	if not hero(player) then
		return
	end
	if not hero(target) then
		OnlineNet.Toast(player, `{target.DisplayName} has no hero yet.`, "Warn")
		return
	end
	local party = partyOf[player]
	if party and party.Leader ~= player then
		OnlineNet.Toast(player, "Only the party leader can invite.", "Warn")
		return
	end
	if party and table.find(party.Members, target) then
		OnlineNet.Toast(player, `{heroName(target)} is already in your party.`, "Info")
		return
	end
	if partyOf[target] then
		OnlineNet.Toast(player, `{heroName(target)} is already in a party.`, "Warn")
		return
	end
	if party and #party.Members >= MAX_PARTY then
		OnlineNet.Toast(player, "Your party is full.", "Warn")
		return
	end
	local list = invites[target]
	if not list then
		list = {}
		invites[target] = list
	end
	local expires = os.time() + INVITE_TTL
	list[player] = { From = player, Expires = expires }
	OnlineNet.Fire(target, "PartyInvite", { FromUserId = player.UserId, FromName = heroName(player), Expires = expires })
	publish(target)
	OnlineNet.Toast(player, `Invited {heroName(target)} to your party.`, "Info")
end

local function onInvite(player: Player, userId: any)
	if not cooldown(player, "Invite", INVITE_COOLDOWN) then
		return
	end
	invite(player, byUserId(userId))
end

local function onAccept(player: Player, fromUserId: any)
	local from = byUserId(fromUserId)
	local list = invites[player]
	local pending = from and list and list[from]
	if not (from and pending) then
		return
	end
	list[from] = nil
	if pending.Expires < os.time() then
		OnlineNet.Toast(player, "That invite has expired.", "Warn")
		publish(player)
		return
	end
	if partyOf[player] then
		OnlineNet.Toast(player, "Leave your party first.", "Warn")
		publish(player)
		return
	end
	if not hero(player) then
		return
	end
	local party = partyOf[from]
	if party and party.Leader ~= from then
		OnlineNet.Toast(player, "That party has a new leader; ask them to invite you.", "Warn")
		publish(player)
		return
	end
	if party and #party.Members >= MAX_PARTY then
		OnlineNet.Toast(player, "That party is full.", "Warn")
		publish(player)
		return
	end
	party = party or newParty(from)
	table.insert(party.Members, player)
	partyOf[player] = party
	setAttribute(player, party)
	invites[player] = nil -- one party at a time: drop the other invites
	for _, member in party.Members do
		OnlineNet.Toast(member, if member == player then "You joined the party." else `{heroName(player)} joined the party.`, "Info")
	end
	publishParty(party)
end

local function onDecline(player: Player, fromUserId: any)
	local from = byUserId(fromUserId)
	local list = invites[player]
	if from and list and list[from] then
		list[from] = nil
		OnlineNet.Toast(from, `{heroName(player)} declined your invite.`, "Info")
	end
	publish(player)
end

local function onLeave(player: Player)
	if partyOf[player] then
		removeMember(player, `{heroName(player)} left the party.`)
		OnlineNet.Toast(player, "You left the party.", "Info")
	end
end

local function kick(player: Player, target: Player?)
	local party = partyOf[player]
	if not party or party.Leader ~= player then
		OnlineNet.Toast(player, "Only the party leader can remove members.", "Warn")
		return
	end
	if not target or target == player or partyOf[target] ~= party then
		return
	end
	OnlineNet.Toast(target, "You were removed from the party.", "Warn")
	removeMember(target, `{heroName(target)} was removed from the party.`)
end

local function onKick(player: Player, userId: any)
	kick(player, byUserId(userId))
end

local function onPromote(player: Player, userId: any)
	local party = partyOf[player]
	local target = byUserId(userId)
	if not party or party.Leader ~= player or not target or target == player or partyOf[target] ~= party then
		return
	end
	party.Leader = target
	for _, member in party.Members do
		OnlineNet.Toast(member, `{heroName(target)} leads the party now.`, "Info")
	end
	publishParty(party)
end

-- Group finder -----------------------------------------------------------------------------------------------
-- A hero (solo, or a party's leader) lists themselves under one of ACTIVITIES (no typed text); everyone in the world
-- sees the board (OnlineEvent "Finder"). Anyone not in a party may ASK TO JOIN a listing: the lister gets a request
-- ("PartyJoinRequest") and ACCEPT adds them (a solo lister becomes the leader of a new party). Listings drop on their
-- own when the lister leaves the world, joins someone else's party, loses the lead, or the party fills.

local ACTIVITIES = { Questing = true, WorldBoss = true, Events = true, Dungeon = true }
local REQUEST_TTL = 60

type Listing = { Activity: string, Since: number }
local listings: { [Player]: Listing } = {}
local joinRequests: { [Player]: { [Player]: number } } = {} -- lister -> requester -> expires (os.time)
local finderDirty = false

local function listingValid(player: Player): boolean
	if player.Parent ~= Players or player:GetAttribute("InWorld") ~= true or not hero(player) then
		return false
	end
	local party = partyOf[player]
	return party == nil or (party.Leader == player and #party.Members < MAX_PARTY)
end

local function finderView(): any
	local out = {}
	for player, listing in listings do
		if listingValid(player) then
			local party = partyOf[player]
			table.insert(out, {
				UserId = player.UserId,
				Name = heroName(player),
				ChampionId = player:GetAttribute("ChampionId"),
				Class = Classes.Of(hero(player)),
				Level = player:GetAttribute("OnlineLevel") or 1,
				Zone = player:GetAttribute("OnlineZone"),
				Activity = listing.Activity,
				Size = if party then #party.Members else 1,
				Max = MAX_PARTY,
				Since = listing.Since,
			})
		end
	end
	table.sort(out, function(a, b)
		return a.Since < b.Since
	end)
	return { Listings = out }
end

local function publishFinder(player: Player?)
	local data = finderView()
	if player then
		OnlineNet.Fire(player, "Finder", data)
		return
	end
	for _, p in Players:GetPlayers() do
		if p:GetAttribute("InWorld") == true then
			OnlineNet.Fire(p, "Finder", data)
		end
	end
end

local function onFinderList(player: Player, activity: any)
	if not cooldown(player, "Finder", 1) then
		return
	end
	if activity == nil or activity == "" or activity == false then
		if listings[player] then
			listings[player] = nil
			finderDirty = true
			OnlineNet.Toast(player, "You left the group finder.", "Info")
		end
		return
	end
	if type(activity) ~= "string" or not ACTIVITIES[activity] then
		return
	end
	local party = partyOf[player]
	if party and party.Leader ~= player then
		OnlineNet.Toast(player, "Only the party leader can list the party.", "Warn")
		return
	end
	if party and #party.Members >= MAX_PARTY then
		OnlineNet.Toast(player, "Your party is full.", "Warn")
		return
	end
	if not listingValid(player) then
		return
	end
	local old = listings[player]
	listings[player] = { Activity = activity, Since = if old then old.Since else os.time() }
	finderDirty = true
	if not old then
		OnlineNet.Toast(player, if party then "Your party is listed in the group finder." else "You're listed in the group finder.", "Info")
	end
end

local function onFinderJoin(player: Player, userId: any)
	if not cooldown(player, "FinderJoin", 2) then
		return
	end
	local lister = byUserId(userId)
	if not lister or lister == player or not listings[lister] or not listingValid(lister) then
		OnlineNet.Toast(player, "That listing is gone.", "Warn")
		return
	end
	if partyOf[player] then
		OnlineNet.Toast(player, "Leave your party first.", "Warn")
		return
	end
	if not hero(player) then
		return
	end
	local list = joinRequests[lister]
	if not list then
		list = {}
		joinRequests[lister] = list
	end
	local expires = os.time() + REQUEST_TTL
	list[player] = expires
	OnlineNet.Fire(lister, "PartyJoinRequest", {
		FromUserId = player.UserId,
		FromName = heroName(player),
		Level = player:GetAttribute("OnlineLevel") or 1,
		Expires = expires,
	})
	OnlineNet.Toast(player, `Asked {heroName(lister)} to join their group.`, "Info")
end

local function onFinderAnswer(player: Player, fromUserId: any, accept: any)
	local from = byUserId(fromUserId)
	local list = joinRequests[player]
	local expires = from and list and list[from]
	if not (from and expires) then
		return
	end
	list[from] = nil
	if accept ~= true then
		OnlineNet.Toast(from, `{heroName(player)} turned down your request.`, "Info")
		return
	end
	if expires < os.time() then
		OnlineNet.Toast(player, "That request has expired.", "Warn")
		return
	end
	if partyOf[from] then
		OnlineNet.Toast(player, `{heroName(from)} already joined a party.`, "Warn")
		return
	end
	local party = partyOf[player]
	if party and party.Leader ~= player then
		OnlineNet.Toast(player, "Only the party leader can accept.", "Warn")
		return
	end
	if party and #party.Members >= MAX_PARTY then
		OnlineNet.Toast(player, "Your party is full.", "Warn")
		return
	end
	party = party or newParty(player)
	table.insert(party.Members, from)
	partyOf[from] = party
	setAttribute(from, party)
	invites[from] = nil
	listings[from] = nil
	finderDirty = true
	for _, member in party.Members do
		OnlineNet.Toast(member, if member == from then "You joined the party." else `{heroName(from)} joined the party.`, "Info")
	end
	publishParty(party)
end

-- Inspect ----------------------------------------------------------------------------------------------------

local function inspect(player: Player, target: Player?)
	if not target then
		OnlineNet.Toast(player, "Player not found.", "Warn")
		return
	end
	local h = hero(target)
	if not h then
		OnlineNet.Toast(player, `{target.DisplayName} has no hero yet.`, "Warn")
		return
	end
	local inventory = getInventoryService()
	local equipment = {}
	if inventory and type(inventory.GetEquipment) == "function" then
		local ok, worn = pcall(inventory.GetEquipment, target)
		if ok and type(worn) == "table" then
			for slot, item in worn do
				if typeof(slot) == "string" and type(item) == "table" then
					equipment[slot] = table.clone(item)
				end
			end
		end
	end
	local loadout = {}
	local abilities = if type(h.Abilities) == "table" then h.Abilities else {}
	local slots = if type(h.Loadout) == "table" then h.Loadout else {}
	local character = target.Character
	for _, slot in Loadout.Slots do
		local id = slots[slot]
		if character and target:GetAttribute("InWorld") == true then
			local applied = character:GetAttribute(Loadout.Attribute(slot))
			if typeof(applied) == "string" then
				id = if applied ~= "" then applied else nil
			end
		end
		if typeof(id) == "string" and id ~= "" then
			local entry = abilities[id]
			table.insert(loadout, { Slot = slot, AbilityId = id, Rank = if type(entry) == "table" then tonumber(entry.Rank) or 1 else 1 })
		else
			table.insert(loadout, { Slot = slot, AbilityId = false, Rank = 0 })
		end
	end
	local title = target:GetAttribute("Title")
	OnlineNet.Fire(player, "Inspect", {
		UserId = target.UserId,
		Name = target.DisplayName,
		Hero = heroName(target),
		Level = h.Level,
		ChampionId = h.ChampionId,
		Class = Classes.Of(h),
		Title = if typeof(title) == "string" and title ~= "" then title else nil,
		Zone = target:GetAttribute("OnlineZone"),
		Equipment = equipment,
		Loadout = loadout,
	})
end

local function onInspect(player: Player, userId: any)
	if not cooldown(player, "Inspect", INSPECT_COOLDOWN) then
		return
	end
	inspect(player, byUserId(userId))
end

-- Combat flag ------------------------------------------------------------------------------------------------

local function playerOfModel(model: any): Player?
	if typeof(model) ~= "Instance" then
		return nil
	end
	local p = Players:GetPlayerFromCharacter(model)
	if p then
		return p
	end
	local owner = model:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value then
		return Players:GetPlayerFromCharacter(owner.Value)
	end
	return nil
end

local function markCombat(player: Player?)
	if not player then
		return
	end
	combatUntil[player] = os.clock() + COMBAT_HOLD
	if player:GetAttribute("Fighting") ~= true then
		player:SetAttribute("Fighting", true)
	end
end

local function onDamaged(target: Model, amount: number, source: Model?)
	-- CombatService calls listeners unprotected: never error here
	pcall(function()
		if not (typeof(amount) == "number" and amount > 0) then
			return
		end
		local victim = playerOfModel(target)
		local attacker = playerOfModel(source)
		if victim and attacker and victim == attacker then
			return -- self-damage (costs) doesn't count
		end
		if victim and (source == nil or attacker == nil) then
			markCombat(victim) -- hit by a mob or the world
		elseif victim and attacker then
			markCombat(victim)
			markCombat(attacker)
		elseif attacker and typeof(target) == "Instance" and target:GetAttribute("IsMob") == true then
			markCombat(attacker)
		end
	end)
end

function PartyService.InCombat(player: Player): boolean
	local untilTime = combatUntil[player]
	return untilTime ~= nil and untilTime > os.clock()
end

-- Public API -------------------------------------------------------------------------------------------------

function PartyService.PartyOf(player: Player): Party?
	return partyOf[player]
end

function PartyService.Members(player: Player): { Player }
	local party = partyOf[player]
	return if party then table.clone(party.Members) else { player }
end

function PartyService.SameParty(a: Player, b: Player): boolean
	local party = partyOf[a]
	return party ~= nil and partyOf[b] == party
end

function PartyService.ExpandCredit(set: { [Player]: boolean }, mob: Model?)
	if type(set) ~= "table" or typeof(mob) ~= "Instance" then
		return
	end
	local ok, pivot = pcall(mob.GetPivot, mob)
	if not ok then
		return
	end
	local at = pivot.Position
	local seen: { [Party]: boolean } = {}
	local killers = {}
	for p in set do
		table.insert(killers, p)
	end
	for _, p in killers do
		local party = partyOf[p]
		if party and not seen[party] then
			seen[party] = true
			for _, member in party.Members do
				if not set[member] and member:GetAttribute("InWorld") == true and alive(member) then
					local root = rootOf(member)
					if root and (root.Position - at).Magnitude <= CREDIT_RADIUS then
						set[member] = true
					end
				end
			end
		end
	end
end

-- Chat commands ----------------------------------------------------------------------------------------------

local function commandArgument(text: string): string
	return (string.gsub(string.gsub(text, "^%s*%S+%s*", ""), "%s+$", ""))
end

local function sourcePlayer(source: TextSource): Player?
	return if source then byUserId(source.UserId) else nil
end

-- Creates (once) TextChatService.PantheonCommands.<name>; `handler(player, argument)`. Shared with TradeService.
function PartyService.AddChatCommand(name: string, primary: string, secondary: string?, handler: (Player, string) -> ())
	local ok, err = pcall(function()
		local folder = TextChatService:FindFirstChild("PantheonCommands")
		if not folder then
			folder = Instance.new("Folder")
			folder.Name = "PantheonCommands"
			folder.Parent = TextChatService
		end
		local command = folder:FindFirstChild(name) :: TextChatCommand?
		if not command then
			local made = Instance.new("TextChatCommand")
			made.Name = name
			made.PrimaryAlias = primary
			made.SecondaryAlias = secondary or ""
			made.Parent = folder
			command = made
		end
		(command :: TextChatCommand).Triggered:Connect(function(source: TextSource, text: string)
			local player = sourcePlayer(source)
			if player and cooldown(player, "Chat" .. name, 0.5) then
				local okRun, runErr = pcall(handler, player, commandArgument(text or ""))
				if not okRun then
					warn(`[PartyService] chat command {name} failed: {runErr}`)
				end
			end
		end)
	end)
	if not ok then
		warn(`[PartyService] chat command {name} unavailable: {err}`)
	end
end

local function setupChatCommands()
	PartyService.AddChatCommand("PantheonInvite", "/invite", "/inv", function(player, argument)
		if argument == "" then
			OnlineNet.Toast(player, "Usage: /invite <name>", "Info")
			return
		end
		invite(player, PartyService.FindPlayer(argument, player))
	end)
	PartyService.AddChatCommand("PantheonLeave", "/leave", "/leaveparty", function(player)
		if partyOf[player] then
			onLeave(player)
		else
			OnlineNet.Toast(player, "You aren't in a party.", "Info")
		end
	end)
	PartyService.AddChatCommand("PantheonKick", "/kick", nil, function(player, argument)
		kick(player, PartyService.FindPlayer(argument, player))
	end)
	PartyService.AddChatCommand("PantheonInspect", "/inspect", nil, function(player, argument)
		if cooldown(player, "Inspect", INSPECT_COOLDOWN) then
			inspect(player, PartyService.FindPlayer(argument, nil))
		end
	end)
	PartyService.AddChatCommand("PantheonParty", "/party", "/social", function(player)
		OnlineNet.Fire(player, "OpenSocial", {})
	end)
end

-- Start ------------------------------------------------------------------------------------------------------

function PartyService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()
	OnlineNet.On("PartyInvite", onInvite)
	OnlineNet.On("PartyAccept", onAccept)
	OnlineNet.On("PartyDecline", onDecline)
	OnlineNet.On("PartyLeave", onLeave)
	OnlineNet.On("PartyKick", onKick)
	OnlineNet.On("PartyPromote", onPromote)
	OnlineNet.On("Inspect", onInspect)
	OnlineNet.On("GetState", function(player: Player)
		publish(player)
		publishFinder(player)
	end)
	OnlineNet.On("FinderList", onFinderList)
	OnlineNet.On("FinderJoin", onFinderJoin)
	OnlineNet.On("FinderAnswer", onFinderAnswer)
	OnlineNet.On("FinderGet", function(player: Player)
		if cooldown(player, "FinderGet", 1) then
			publishFinder(player)
		end
	end)
	PartyService.Changed:Connect(function()
		finderDirty = true -- party sizes on the board
	end)

	local combat = getCombatService()
	if combat and type(combat.DamagedListeners) == "table" then
		table.insert(combat.DamagedListeners, onDamaged)
	else
		warn("[PartyService] CombatService.DamagedListeners unavailable; the Fighting flag is off.")
	end
	setupChatCommands()

	Players.PlayerRemoving:Connect(function(player)
		local trade = getTradeService()
		if trade and type(trade.CancelFor) == "function" then
			pcall(trade.CancelFor, player, "left")
		end
		removeMember(player, `{heroName(player)} left the party.`)
		invites[player] = nil
		for _, list in invites do
			list[player] = nil
		end
		lastUse[player] = nil
		combatUntil[player] = nil
		if listings[player] then
			listings[player] = nil
			finderDirty = true
		end
		joinRequests[player] = nil
		for _, list in joinRequests do
			list[player] = nil
		end
	end)

	-- expire invites and the combat flag
	task.spawn(function()
		while true do
			task.wait(0.5)
			local now = os.clock()
			for player, untilTime in combatUntil do
				if untilTime <= now then
					combatUntil[player] = nil
					if player.Parent then
						player:SetAttribute("Fighting", nil)
					end
				end
			end
			local wall = os.time()
			-- group finder: drop stale listings, then send the board if anything moved
			for lister in listings do
				if not listingValid(lister) then
					listings[lister] = nil
					finderDirty = true
				end
			end
			for lister, list in joinRequests do
				for from, expires in list do
					if expires < wall or from.Parent ~= Players then
						list[from] = nil
					end
				end
				if next(list) == nil then
					joinRequests[lister] = nil
				end
			end
			if finderDirty then
				finderDirty = false
				publishFinder()
			end
			for target, list in invites do
				local changed = false
				for from, entry in list do
					if entry.Expires < wall or from.Parent ~= Players then
						list[from] = nil
						changed = true
					end
				end
				if changed then
					publish(target)
				end
				if next(list) == nil then
					invites[target] = nil
				end
			end
		end
	end)
end

return PartyService
