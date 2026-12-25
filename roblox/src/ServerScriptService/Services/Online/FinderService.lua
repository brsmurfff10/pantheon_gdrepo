-- Pantheon Online Dungeon Finder (roblox/ONLINE.md "Dungeon Finder"; data in Shared/Online/Raids). Client:
-- Controllers/Online/FinderUi (the window on Keybinds "DungeonFinder", the HUD queue chip, the ready check).
--
-- Queueing. A solo hero, or a party leader (PartyService) for the whole party, queues for one activity of
-- Raids.Activities (the Online dungeons and the Halls of Erebus raid) as a role: Raids.RolesOf(class) (the Guardian
-- may tank or deal damage, the Oracle heals, the rest deal damage). A party's other members queue as their class's
-- first role. Everyone must be in the world, out of any run, and at the activity's MinLevel.
--
-- Matching (every MATCH_STEP seconds, per activity). Tickets are taken oldest first while their roles still fit the
-- activity's seats (dungeon 1 tank / 1 healer / 3 damage, raid 2 / 2 / 6). A full group is proposed at once. A partial
-- group is proposed when its oldest ticket has waited BackfillAfter (Studio: STUDIO_BACKFILL), or a leader in it
-- pressed START WITH COMPANIONS: the empty seats are filled with AI companions (BotService champions of
-- Raids.Companions, at most COMPANION_CAP[kind], tanks and healers first), so one hero alone can always play.
--
-- Ready check. Every player gets OnlineEvent "LfgProposal" and Raids.ReadyCheck (20) seconds to accept. All accept:
-- the group goes in (dungeons: DungeonGateService.StartGroupRun; the raid: RaidService.Launch), each player coming back
-- where they stood when it launched. Someone declines or lets it lapse: the proposal is off, they leave the queue and
-- everyone else goes back to it, keeping their place.
--
-- Companions are scaled to the group's level (attribute CompanionPower = Leveling.Power(level): max health on spawn,
-- outgoing damage through a CombatService.DamageFilter, healing through a HealFilter) and carry their role
-- (attribute LfgRole). Players in a Finder group carry the attributes LfgGroup (group id) and LfgRole while the
-- run lasts (SocialUi hides its party frames for RaidUi's group frames).
--
-- OnlineAction (client -> server):
--   ("LfgInfo")                          the window opened: "Lfg" state back
--   ("LfgQueue", activityId, role)       queue (solo, or the party as its leader)
--   ("LfgLeave")                         leave the queue (the whole ticket)
--   ("LfgRespond", proposalId, accept)   the ready check
--   ("LfgStartAnyway")                   a queued leader: go now, companions in the empty seats
-- OnlineEvent (server -> client):
--   "Lfg"          { Activities = {{ Id, Kind, Name, MinLevel, Size, Roles, Blurb, BackfillAfter }}, Roles = { role },
--                  Primary, Level, Leader, PartySize, Queue = { ActivityId, Role, Since, EstWait, Found = { [role] = n },
--                  Needed = { [role] = n }, Players } | nil, Raid = RaidService.Summary(player) | nil, Group = bool }
--   "LfgProposal"  { Id, ActivityId, Name, Kind, Deadline, Seats = {{ Name, Role, Companion, Accepted, You }},
--                  State = "Pending" | "Launching" | "Cancelled", Reason? }
--   "LfgGroup"     { Id, ActivityId, Name, Kind, RunId, Members = {{ UserId?, Name, Role, ChampionId, Companion, Model? }} }
--                  or { Id = nil } when the group is over
--
-- API: FinderService.Start(); FinderService.GroupOf(player) -> group?; FinderService.CompanionHook(level) -> Bot hook;
--      FinderService.InQueue(player) -> boolean
-- Debug (TrainingService.RegisterDebugCommand): FinderBots(seconds?) (backfill after `seconds`, default 0 = at once;
--      "off" restores the defaults), FinderStatus(), FinderQueue(activityId?, role?, playerName?)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local Raids = require(ReplicatedStorage.Shared.Online.Raids)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local Classes = require(ReplicatedStorage.Shared.Online.Classes)
local OnlineNet = require(script.Parent.OnlineNet)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)

local getProfile = OnlineNet.Lazy("Online/ProfileService")
local getParty = OnlineNet.Lazy("Online/PartyService")
local getDungeons = OnlineNet.Lazy("Online/DungeonGateService")
local getRaid = OnlineNet.Lazy("Online/RaidService")
local getTrials = OnlineNet.Lazy("Trials/TrialService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getTraining = OnlineNet.Lazy("TrainingService")

local FinderService = {}

local IS_STUDIO = RunService:IsStudio()
local MATCH_STEP = 1
local STUDIO_BACKFILL = 10 -- seconds: Studio playtests (one hero) don't wait the live BackfillAfter
local COMPANION_CAP = { Dungeon = 4, Raid = 6 }
local ENTER_GRACE = 90 -- seconds a group waits for its players to reach the run before letting them go
local WAIT_HISTORY = 8

type Ticket = {
	Id: number,
	ActivityId: string,
	Leader: Player,
	Players: { Player },
	Roles: { [Player]: string },
	JoinedAt: number, -- os.clock
	JoinedServer: number, -- server time (the client's timer)
	StartAnyway: boolean,
	Proposal: any?,
}

type Seat = { Player: Player?, Name: string, Role: string, ChampionId: string?, Companion: boolean, Model: Model?, UserId: number? }

local tickets: { Ticket } = {}
local ticketOf: { [Player]: Ticket } = {}
local nextTicket = 0
local proposals: { [string]: any } = {}
local groups: { [string]: any } = {}
local groupOf: { [Player]: any } = {}
local waits: { [string]: { number } } = {} -- "<activity>/<role>" -> recent real waits (seconds)
local backfillOverride: number? = nil

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(`[FinderService] {message}`)
	end
end

local function call(module: any, name: string, ...): (boolean, any, any, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil
	end
	local results = table.pack(pcall(module[name], ...))
	if not results[1] then
		warnOnce("call:" .. name .. tostring(results[2]), `{name} failed: {results[2]}`)
	end
	return table.unpack(results, 1, results.n)
end

local function toast(player: Player, text: string, kind: string?)
	OnlineNet.Toast(player, text, kind)
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

----------------------------------------------------------------------------------------------------
-- Heroes
----------------------------------------------------------------------------------------------------

local function heroOf(player: Player): any?
	local ok, hero = call(getProfile(), "Active", player)
	return if ok and type(hero) == "table" then hero else nil
end

local function levelOf(player: Player): number
	local hero = heroOf(player)
	if hero and type(hero.Level) == "number" then
		return hero.Level
	end
	local attr = player:GetAttribute("OnlineLevel")
	return if type(attr) == "number" then attr else 1
end

local function classOf(player: Player): string?
	local hero = heroOf(player)
	return if hero then Classes.Of(hero) else nil
end

local function championOf(player: Player): string?
	local hero = heroOf(player)
	if hero and type(hero.ChampionId) == "string" then
		return hero.ChampionId
	end
	local attr = player:GetAttribute("ChampionId")
	return if type(attr) == "string" then attr else nil
end

local function inRun(player: Player): boolean
	if player:GetAttribute("InTrial") == true or player:GetAttribute("InOnlineRun") == true then
		return true
	end
	local ok, result = call(getTrials(), "IsInRun", player)
	return ok and result == true
end

local function partyOf(player: Player): any?
	local ok, party = call(getParty(), "PartyOf", player)
	return if ok and type(party) == "table" then party else nil
end

----------------------------------------------------------------------------------------------------
-- Companions (AI seat fillers)
----------------------------------------------------------------------------------------------------

local function companionPower(model: Model?): number?
	if typeof(model) ~= "Instance" then
		return nil
	end
	local power = model:GetAttribute("CompanionPower")
	return if type(power) == "number" then power else nil
end

-- The TrialService Online.Bot hook for a group at `level`: scales the companion and re-sends the group's frames.
function FinderService.CompanionHook(level: number, groupId: string?): (any, any, Model) -> ()
	local power = Leveling.Power(level)
	return function(_run: any, member: any, model: Model)
		model:SetAttribute("CompanionPower", power)
		model:SetAttribute("LfgRole", member.Role)
		model:SetAttribute("Companion", true)
		local maxHealth = tonumber(model:GetAttribute("MaxHealth")) or 0
		if maxHealth > 0 and model:GetAttribute("CompanionScaled") ~= true then
			model:SetAttribute("CompanionScaled", true)
			local newMax = math.max(math.round(maxHealth * power * 1.25), 1)
			model:SetAttribute("BaseMaxHealth", newMax)
			model:SetAttribute("MaxHealth", newMax)
			model:SetAttribute("Health", newMax)
		end
		local group = groupId and groups[groupId]
		if group then
			for _, seat in group.Seats do
				if seat.Companion and seat.Name == member.Name then
					seat.Model = model
				end
			end
			FinderService.SendGroup(group)
		end
	end
end

local function companionPicks(role: string, used: { [string]: boolean }): string
	local list = Raids.Companions[role] or Raids.Companions.Damage
	for _, championId in list do
		if not used[championId] then
			used[championId] = true
			return championId
		end
	end
	return list[math.random(1, #list)]
end

----------------------------------------------------------------------------------------------------
-- State to the client
----------------------------------------------------------------------------------------------------

local function waitKey(activityId: string, role: string): string
	return activityId .. "/" .. role
end

local function backfillAfter(activity: any): number
	if backfillOverride then
		return backfillOverride
	end
	return if IS_STUDIO then math.min(STUDIO_BACKFILL, activity.BackfillAfter) else activity.BackfillAfter
end

local function estimateWait(activity: any, role: string): number
	local list = waits[waitKey(activity.Id, role)]
	local cap = backfillAfter(activity) + Raids.ReadyCheck * 0.25
	if not list or #list == 0 then
		return math.floor(cap + 0.5)
	end
	local total = 0
	for _, w in list do
		total += w
	end
	return math.floor(math.min(total / #list, cap) + 0.5)
end

local function recordWait(activityId: string, role: string, seconds: number)
	local key = waitKey(activityId, role)
	local list = waits[key] or {}
	table.insert(list, seconds)
	while #list > WAIT_HISTORY do
		table.remove(list, 1)
	end
	waits[key] = list
end

local function roleCounts(activity: any): ({ [string]: number }, { [string]: number })
	local found = { Tank = 0, Healer = 0, Damage = 0 }
	for _, ticket in tickets do
		if ticket.ActivityId == activity.Id then
			for _, role in ticket.Roles do
				found[role] = (found[role] or 0) + 1
			end
		end
	end
	return found, table.clone(activity.Roles)
end

local function publish(player: Player)
	if player.Parent ~= Players then
		return
	end
	local classId = classOf(player)
	local party = partyOf(player)
	local activities = {}
	for _, activity in Raids.Activities do
		table.insert(activities, {
			Id = activity.Id,
			Kind = activity.Kind,
			Name = activity.Name,
			MinLevel = activity.MinLevel,
			Size = activity.Size,
			Roles = activity.Roles,
			Blurb = activity.Blurb,
			BackfillAfter = backfillAfter(activity),
		})
	end
	local queue = nil
	local ticket = ticketOf[player]
	if ticket then
		local activity = Raids.Activity(ticket.ActivityId)
		local found, needed = roleCounts(activity)
		local names = {}
		for _, p in ticket.Players do
			table.insert(names, { Name = p.DisplayName, Role = ticket.Roles[p] })
		end
		queue = {
			ActivityId = ticket.ActivityId,
			Name = activity.Name,
			Role = ticket.Roles[player],
			Since = ticket.JoinedServer,
			EstWait = estimateWait(activity, ticket.Roles[player]),
			Backfill = backfillAfter(activity),
			Found = found,
			Needed = needed,
			Players = names,
			Leader = ticket.Leader == player,
			Proposal = ticket.Proposal ~= nil,
		}
	end
	local raidSummary = nil
	local okRaid, summary = call(getRaid(), "Summary", player)
	if okRaid and type(summary) == "table" then
		raidSummary = summary
	end
	OnlineNet.Fire(player, "Lfg", {
		Activities = activities,
		Roles = Raids.RolesOf(classId),
		Primary = Raids.PrimaryRole(classId),
		ClassId = classId,
		Level = levelOf(player),
		Leader = party == nil or party.Leader == player,
		PartySize = if party then #party.Members else 1,
		Queue = queue,
		Raid = raidSummary,
		Group = groupOf[player] ~= nil,
	})
end

local function publishTicket(ticket: Ticket)
	for _, p in ticket.Players do
		publish(p)
	end
end

----------------------------------------------------------------------------------------------------
-- Queue
----------------------------------------------------------------------------------------------------

local function removeTicket(ticket: Ticket, reason: string?, quiet: boolean?)
	local index = table.find(tickets, ticket)
	if index then
		table.remove(tickets, index)
	end
	for _, p in ticket.Players do
		if ticketOf[p] == ticket then
			ticketOf[p] = nil
			p:SetAttribute("LfgQueued", nil)
			if reason and not quiet then
				toast(p, reason, "Info")
			end
			publish(p)
		end
	end
end

local function queue(player: Player, activityId: any, role: any)
	local activity = Raids.Activity(activityId)
	if not activity then
		return
	end
	if ticketOf[player] then
		toast(player, "You are already in the queue.", "Warn")
		return
	end
	if groupOf[player] then
		toast(player, "You are already in a Finder group.", "Warn")
		return
	end
	local party = partyOf(player)
	if party and party.Leader ~= player then
		toast(player, "Only your party leader can queue the party.", "Warn")
		return
	end
	local members = if party then table.clone(party.Members) else { player }
	if #members > activity.Size then
		toast(player, `Your party is too large for {activity.Name} ({activity.Size} at most).`, "Warn")
		return
	end
	local roles: { [Player]: string } = {}
	local counts = { Tank = 0, Healer = 0, Damage = 0 }
	for _, p in members do
		if p.Parent ~= Players then
			continue
		end
		if p:GetAttribute("InWorld") ~= true or inRun(p) then
			toast(player, `{p.DisplayName} must be out in the world to queue.`, "Warn")
			return
		end
		if ticketOf[p] or groupOf[p] then
			toast(player, `{p.DisplayName} is already queued or in a group.`, "Warn")
			return
		end
		if levelOf(p) < activity.MinLevel then
			toast(player, `{activity.Name} needs level {activity.MinLevel} ({p.DisplayName} is {levelOf(p)}).`, "Warn")
			return
		end
		local classId = classOf(p)
		local r = if p == player and Raids.CanQueueAs(classId, role) then role else Raids.PrimaryRole(classId)
		roles[p] = r
		counts[r] += 1
	end
	for r, n in counts do
		if n > (activity.Roles[r] or 0) then
			toast(player, `Too many {string.lower(Raids.RoleInfo[r].Name)}s in your party for {activity.Name}.`, "Warn")
			return
		end
	end
	nextTicket += 1
	local ticket: Ticket = {
		Id = nextTicket,
		ActivityId = activity.Id,
		Leader = player,
		Players = {},
		Roles = roles,
		JoinedAt = os.clock(),
		JoinedServer = serverNow(),
		StartAnyway = false,
		Proposal = nil,
	}
	for p in roles do
		table.insert(ticket.Players, p)
		ticketOf[p] = ticket
		p:SetAttribute("LfgQueued", activity.Id)
		if activity.Kind ~= "Raid" then -- Telemetry's Dungeon funnel, step 1 (Queued) from the Finder
			pcall(function()
				require(script.Parent.Telemetry).Funnel(p, "Dungeon", 1, nil,
					{ "Dungeon - " .. tostring(activity.RealmId), "Source - Finder", "Role - " .. tostring(roles[p]) })
			end)
		end
		if p ~= player then
			toast(p, `{player.DisplayName} queued your party for {activity.Name}.`, "Info")
		end
	end
	table.insert(tickets, ticket)
	publishTicket(ticket)
end

local function leave(player: Player)
	local ticket = ticketOf[player]
	if not ticket then
		return
	end
	if ticket.Proposal then
		FinderService.Respond(player, ticket.Proposal.Id, false)
		return
	end
	removeTicket(ticket, if ticket.Leader == player then nil else `{player.DisplayName} left the queue.`)
end

----------------------------------------------------------------------------------------------------
-- Groups
----------------------------------------------------------------------------------------------------

local function groupPayload(group: any): any
	local members = {}
	for _, seat in group.Seats do
		table.insert(members, {
			UserId = seat.UserId,
			Name = seat.Name,
			Role = seat.Role,
			ChampionId = seat.ChampionId,
			Companion = seat.Companion,
			Model = if seat.Companion then seat.Model else nil,
		})
	end
	return { Id = group.Id, ActivityId = group.ActivityId, Name = group.Name, Kind = group.Kind, RunId = group.RunId, Members = members }
end

function FinderService.SendGroup(group: any)
	local payload = groupPayload(group)
	for _, seat in group.Seats do
		if seat.Player and seat.Player.Parent == Players and groupOf[seat.Player] == group then
			OnlineNet.Fire(seat.Player, "LfgGroup", payload)
		end
	end
end

local function releaseFromGroup(player: Player)
	local group = groupOf[player]
	if not group then
		return
	end
	groupOf[player] = nil
	if player.Parent == Players then
		player:SetAttribute("LfgGroup", nil)
		player:SetAttribute("LfgRole", nil)
		OnlineNet.Fire(player, "LfgGroup", { Id = nil })
		publish(player)
	end
	for p in group.Entered do
		if groupOf[p] == group then
			return
		end
	end
	for _, seat in group.Seats do
		if seat.Player and groupOf[seat.Player] == group then
			return
		end
	end
	groups[group.Id] = nil
end

function FinderService.GroupOf(player: Player): any?
	return groupOf[player]
end

function FinderService.InQueue(player: Player): boolean
	return ticketOf[player] ~= nil
end

local function onFinished(group: any, victory: boolean, players: { Player })
	if not victory then
		return
	end
	for _, p in players do
		call(getAchievements(), "Progress", p, "FinderGroups", 1)
	end
	group.Victory = true
end

local function launch(proposal: any)
	local activity = Raids.Activity(proposal.ActivityId)
	local players: { Player } = {}
	local returns = {}
	for _, seat in proposal.Seats do
		local p = seat.Player
		if p and p.Parent == Players then
			table.insert(players, p)
			local character = p.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			local zone = p:GetAttribute("OnlineZone")
			if root and root:IsA("BasePart") then
				returns[p] = { ZoneId = if type(zone) == "string" then zone else nil, Position = root.Position, Facing = root.CFrame.LookVector }
			end
		end
	end
	local level = 1
	for _, p in players do
		level += levelOf(p)
	end
	level = math.max(math.floor((level - 1) / math.max(#players, 1) + 0.5), 1)

	local groupId = HttpService:GenerateGUID(false)
	local group = {
		Id = groupId,
		ActivityId = activity.Id,
		Name = activity.Name,
		Kind = activity.Kind,
		RunId = nil,
		Level = level,
		Seats = proposal.Seats,
		Entered = {},
		LaunchedAt = os.clock(),
		Victory = false,
	}
	groups[groupId] = group
	local allyBots = {}
	local roles = {}
	for _, seat in proposal.Seats do
		if seat.Companion then
			table.insert(allyBots, { ChampionId = seat.ChampionId, Name = seat.Name, Role = seat.Role })
		elseif seat.Player then
			roles[seat.Player] = seat.Role
			groupOf[seat.Player] = group
			seat.Player:SetAttribute("LfgGroup", groupId)
			seat.Player:SetAttribute("LfgRole", seat.Role)
		end
	end
	local hook = FinderService.CompanionHook(level, groupId)
	local finished = function(_runId: number, victory: boolean, list: { Player })
		onFinished(group, victory, list)
	end
	local ok, result, reason, runId
	if activity.Kind == "Raid" then
		ok, result, reason, runId = call(getRaid(), "Launch", players, {
			Roles = roles,
			AllyBots = allyBots,
			Bot = hook,
			Returns = returns,
			Level = level,
			Finished = finished,
			GroupId = groupId,
		})
	else
		ok, result, reason, runId = call(getDungeons(), "StartGroupRun", players, activity.RealmId, {
			AllyBots = allyBots,
			Bot = hook,
			Returns = returns,
			Name = activity.Name,
			Finished = finished,
		})
	end
	if ok and result == true and typeof(runId) == "number" then
		group.RunId = runId
		FinderService.SendGroup(group)
		return
	end
	for _, p in players do
		releaseFromGroup(p)
		toast(p, if type(reason) == "string" then reason else "The Finder could not open the instance.", "Warn")
	end
	groups[groupId] = nil
end

----------------------------------------------------------------------------------------------------
-- Proposals (ready checks)
----------------------------------------------------------------------------------------------------

local function proposalPayload(proposal: any, player: Player, state: string, reason: string?): any
	local seats = {}
	for _, seat in proposal.Seats do
		table.insert(seats, {
			Name = seat.Name,
			Role = seat.Role,
			Companion = seat.Companion,
			Accepted = if seat.Companion then true else proposal.Accepted[seat.Player],
			You = seat.Player == player,
		})
	end
	local activity = Raids.Activity(proposal.ActivityId)
	return {
		Id = proposal.Id,
		ActivityId = proposal.ActivityId,
		Name = activity.Name,
		Kind = activity.Kind,
		Deadline = proposal.DeadlineServer,
		Seats = seats,
		State = state,
		Reason = reason,
	}
end

local function sendProposal(proposal: any, state: string, reason: string?)
	for _, seat in proposal.Seats do
		local p = seat.Player
		if p and p.Parent == Players then
			OnlineNet.Fire(p, "LfgProposal", proposalPayload(proposal, p, state, reason))
		end
	end
end

local function cancelProposal(proposal: any, reason: string, culprits: { [Player]: boolean })
	if proposals[proposal.Id] ~= proposal then
		return
	end
	proposals[proposal.Id] = nil
	sendProposal(proposal, "Cancelled", reason)
	for _, ticket in proposal.Tickets do
		ticket.Proposal = nil
		ticket.StartAnyway = false
		local out = false
		for _, p in ticket.Players do
			if culprits[p] or p.Parent ~= Players then
				out = true
			end
		end
		if out then
			removeTicket(ticket, "You left the queue (the ready check was not accepted).", false)
		else
			publishTicket(ticket)
		end
	end
end

local function propose(activity: any, picked: { Ticket }, companions: { string })
	local seats: { Seat } = {}
	for _, ticket in picked do
		for _, p in ticket.Players do
			table.insert(seats, { Player = p, Name = p.DisplayName, Role = ticket.Roles[p], ChampionId = championOf(p), Companion = false, UserId = p.UserId })
		end
	end
	local used = {}
	for _, seat in seats do
		if seat.ChampionId then
			used[seat.ChampionId] = true
		end
	end
	for _, role in companions do
		local championId = companionPicks(role, used)
		table.insert(seats, { Player = nil, Name = `{championId} ({Raids.RoleInfo[role].Name})`, Role = role, ChampionId = championId, Companion = true })
	end
	local id = HttpService:GenerateGUID(false)
	local proposal = {
		Id = id,
		ActivityId = activity.Id,
		Tickets = picked,
		Seats = seats,
		Accepted = {},
		Deadline = os.clock() + Raids.ReadyCheck,
		DeadlineServer = serverNow() + Raids.ReadyCheck,
	}
	proposals[id] = proposal
	for _, ticket in picked do
		ticket.Proposal = proposal
	end
	sendProposal(proposal, "Pending")
	for _, ticket in picked do
		publishTicket(ticket)
	end
end

function FinderService.Respond(player: Player, proposalId: any, accept: any)
	local proposal = if type(proposalId) == "string" then proposals[proposalId] else nil
	if not proposal then
		return
	end
	local seated = false
	for _, seat in proposal.Seats do
		if seat.Player == player then
			seated = true
		end
	end
	if not seated then
		return
	end
	if accept ~= true then
		cancelProposal(proposal, `{player.DisplayName} declined.`, { [player] = true })
		return
	end
	proposal.Accepted[player] = true
	for _, seat in proposal.Seats do
		if seat.Player and not proposal.Accepted[seat.Player] then
			sendProposal(proposal, "Pending")
			return
		end
	end
	-- everyone is in
	proposals[proposal.Id] = nil
	sendProposal(proposal, "Launching")
	local now = os.clock()
	for _, ticket in proposal.Tickets do
		for _, p in ticket.Players do
			recordWait(ticket.ActivityId, ticket.Roles[p], now - ticket.JoinedAt)
		end
		local index = table.find(tickets, ticket)
		if index then
			table.remove(tickets, index)
		end
		for _, p in ticket.Players do
			ticketOf[p] = nil
			p:SetAttribute("LfgQueued", nil)
			publish(p)
		end
	end
	task.spawn(launch, proposal)
end

----------------------------------------------------------------------------------------------------
-- Matchmaking
----------------------------------------------------------------------------------------------------

local function match(activity: any)
	local need = table.clone(activity.Roles)
	local picked: { Ticket } = {}
	local open = 0
	for _, n in need do
		open += n
	end
	local list = {}
	for _, ticket in tickets do
		if ticket.ActivityId == activity.Id and not ticket.Proposal then
			table.insert(list, ticket)
		end
	end
	table.sort(list, function(a, b)
		return a.JoinedAt < b.JoinedAt
	end)
	for _, ticket in list do
		local want = { Tank = 0, Healer = 0, Damage = 0 }
		for _, role in ticket.Roles do
			want[role] += 1
		end
		local fits = true
		for role, n in want do
			if n > (need[role] or 0) then
				fits = false
			end
		end
		if fits then
			table.insert(picked, ticket)
			for role, n in want do
				need[role] -= n
				open -= n
			end
		end
		if open <= 0 then
			break
		end
	end
	if #picked == 0 then
		return
	end
	local force = false
	for _, ticket in picked do
		if ticket.StartAnyway then
			force = true
		end
	end
	if open > 0 and not force and os.clock() - picked[1].JoinedAt < backfillAfter(activity) then
		return
	end
	local companions = {}
	local cap = COMPANION_CAP[activity.Kind] or 4
	for _, role in Raids.Roles do
		for _ = 1, need[role] or 0 do
			if #companions < cap then
				table.insert(companions, role)
			end
		end
	end
	propose(activity, picked, companions)
end

local function tick()
	-- ready checks that ran out
	local now = os.clock()
	for _, proposal in proposals do
		if now >= proposal.Deadline then
			local lapsed = {}
			for _, seat in proposal.Seats do
				if seat.Player and not proposal.Accepted[seat.Player] then
					lapsed[seat.Player] = true
				end
			end
			cancelProposal(proposal, "The ready check timed out.", lapsed)
		end
	end
	-- queued players who wandered into a run or out of the world
	for _, ticket in table.clone(tickets) do
		if ticket.Proposal then
			continue
		end
		for _, p in ticket.Players do
			if p.Parent ~= Players then
				removeTicket(ticket, `{p.DisplayName} left: the queue is off.`)
				break
			elseif inRun(p) or p:GetAttribute("InWorld") ~= true then
				removeTicket(ticket, "You left the Finder queue (you entered an instance or left the world).")
				break
			end
		end
	end
	for _, activity in Raids.Activities do
		local ok, err = pcall(match, activity)
		if not ok then
			warnOnce("match" .. tostring(err), `match failed: {err}`)
		end
	end
	-- groups: who reached the run, who is done with it
	for _, group in groups do
		for _, seat in group.Seats do
			local p = seat.Player
			if not p or groupOf[p] ~= group then
				continue
			end
			if p.Parent ~= Players then
				groupOf[p] = nil
				continue
			end
			local runId = p:GetAttribute("TrialRunId")
			if group.RunId and runId == group.RunId then
				group.Entered[p] = true
			elseif group.Entered[p] or os.clock() - group.LaunchedAt > ENTER_GRACE then
				releaseFromGroup(p)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local started = false
function FinderService.Start()
	if started then
		return
	end
	started = true

	OnlineNet.On("LfgInfo", function(player: Player)
		publish(player)
	end)
	OnlineNet.On("LfgQueue", function(player: Player, activityId: any, role: any)
		if not OnlineNet.IsString(activityId, 32) or not OnlineNet.IsString(role, 16) then
			return
		end
		queue(player, activityId, role)
	end)
	OnlineNet.On("LfgLeave", function(player: Player)
		leave(player)
	end)
	OnlineNet.On("LfgRespond", function(player: Player, proposalId: any, accept: any)
		if not OnlineNet.IsString(proposalId, 64) then
			return
		end
		FinderService.Respond(player, proposalId, accept == true)
	end)
	OnlineNet.On("LfgStartAnyway", function(player: Player)
		local ticket = ticketOf[player]
		if ticket and ticket.Leader == player and not ticket.Proposal then
			ticket.StartAnyway = true
			publishTicket(ticket)
		end
	end)

	-- companions' outgoing damage and healing scale with the group's level (CompanionPower)
	table.insert(CombatService.DamageFilters, function(_target: Model, amount: number, source: Model?, _abilityId: string?): number
		local power = companionPower(source)
		return if power then amount * power else amount
	end)
	table.insert(CombatService.HealFilters, function(source: Model?, _target: Model, amount: number, _kind: string?, _nested: boolean): number
		local power = companionPower(source)
		return if power then amount * power else amount
	end)

	local party = getParty()
	if party and type(party.Changed) == "table" and type(party.Changed.Connect) == "function" then
		party.Changed:Connect(function()
			-- a queued party that changed shape leaves the queue (the leader can queue again)
			for _, ticket in table.clone(tickets) do
				if ticket.Proposal or #ticket.Players <= 1 then
					continue
				end
				local current = partyOf(ticket.Leader)
				local same = current ~= nil and #current.Members == #ticket.Players
				if same then
					for _, p in ticket.Players do
						if not table.find(current.Members, p) then
							same = false
						end
					end
				end
				if not same then
					removeTicket(ticket, "Your party changed: you left the Finder queue.")
				end
			end
		end)
	end

	Players.PlayerRemoving:Connect(function(player)
		local ticket = ticketOf[player]
		if ticket then
			if ticket.Proposal then
				cancelProposal(ticket.Proposal, `{player.DisplayName} left.`, { [player] = true })
			else
				removeTicket(ticket, `{player.DisplayName} left: the queue is off.`)
			end
		end
		groupOf[player] = nil
	end)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < MATCH_STEP then
			return
		end
		acc = 0
		local ok, err = pcall(tick)
		if not ok then
			warnOnce("tick" .. tostring(err), `tick failed: {err}`)
		end
	end)

	local training = getTraining()
	if training and type(training.RegisterDebugCommand) == "function" then
		-- FinderBots(seconds?): companions fill a queued group after `seconds` (default 0: at the next match);
		-- "off" restores Raids' BackfillAfter (Studio: STUDIO_BACKFILL)
		training.RegisterDebugCommand("FinderBots", function(seconds: any)
			if seconds == "off" then
				backfillOverride = nil
				return "Finder backfill: defaults"
			end
			backfillOverride = math.max(tonumber(seconds) or 0, 0)
			return `Finder backfill after {backfillOverride}s`
		end)
		training.RegisterDebugCommand("FinderStatus", function()
			local lines = {}
			for _, ticket in tickets do
				local names = {}
				for _, p in ticket.Players do
					table.insert(names, `{p.Name}:{ticket.Roles[p]}`)
				end
				table.insert(lines, `{ticket.ActivityId} [{table.concat(names, ",")}] {math.floor(os.clock() - ticket.JoinedAt)}s{if ticket.Proposal then " (ready check)" else ""}`)
			end
			local count = 0
			for _ in groups do
				count += 1
			end
			return `{#tickets} tickets, {count} groups` .. (if #lines > 0 then "\n" .. table.concat(lines, "\n") else "")
		end)
		-- FinderQueue(activityId?, role?, playerName?): queue a player as if from the window (Erebus as their role)
		training.RegisterDebugCommand("FinderQueue", function(activityId: any, role: any, name: any)
			local target = if type(name) == "string" and name ~= "" then Players:FindFirstChild(name) else Players:GetPlayers()[1]
			if not target or not target:IsA("Player") then
				return "no player"
			end
			local id = if type(activityId) == "string" then activityId else "Erebus"
			queue(target, id, if type(role) == "string" then role else Raids.PrimaryRole(classOf(target)))
			return if ticketOf[target] then `{target.Name} queued for {id}` else "refused (see toast)"
		end)
	end
end

return FinderService
