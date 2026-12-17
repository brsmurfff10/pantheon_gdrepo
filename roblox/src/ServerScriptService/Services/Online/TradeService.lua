-- Pantheon Online player-to-player trading (ONLINE.md "Wave 3: the Living World", stream C).
--
-- Flow: A sends TradeRequest(B) (or chat /trade <name>); B gets OnlineEvent "TradeRequest" and answers TradeAccept /
-- TradeDecline (a request lives REQUEST_TTL seconds). Both must be InWorld, alive, out of combat (PartyService's
-- Fighting flag), in the same zone and within RANGE (40) studs, and neither in another trade.
-- The window: each side offers bag items (TradeOffer(bagIndex), TradeRemove(guid), up to MAX_ITEMS) and gold
-- (TradeGold(amount)). Both sides must LOCK (TradeLock(true)); then both CONFIRM (TradeConfirm()). ANY change to either
-- offer unlocks (and unconfirms) both sides. Confirm is refused until both are locked.
-- Commit (atomic: the checks and the moves run in one go with no yields, so nothing can change in between):
--   * every offered item must still be in its owner's bag (looked up by Guid, wherever it moved), gold must be there,
--     and each side must have room: free bag slots + items they give >= items they get;
--   * then InventoryService.TakeItem every offered item from both bags and SpendGold both sides, and give each item
--     to the other side with a NEW Guid (InventoryService.Give refuses Guids it has seen, so an item that left a bag
--     can never be given twice: no duplication even if a commit were replayed), then AddGold.
--   * Every moved item is logged with print in Studio and a warn on any failure (an item that couldn't be given goes
--     back to its first owner with another new Guid).
-- Cancelled (both sides told why) on: TradeCancel, distance > RANGE, a zone change, leaving the world, combat,
-- death, leaving the server, or the partner starting something incompatible.
--
-- OnlineAction handled: TradeRequest(userId), TradeAccept(fromUserId), TradeDecline(fromUserId), TradeOffer(bagIndex),
--   TradeRemove(guid), TradeGold(amount), TradeLock(locked: boolean), TradeConfirm(), TradeCancel().
-- OnlineEvent fired:
--   "TradeRequest" { FromUserId, FromName, Expires }
--   "Trade"        { Open = true, Id, Partner = { UserId, Name, Hero }, Mine = Side, Theirs = Side } on every change,
--                  Side = { Items = {{ Guid, BagIndex?, Item }}, Gold, Locked, Confirmed }; BagIndex only on Mine
--                  { Open = false, Reason = string, Done = boolean } when it ends
--   "Toast"
-- API: TradeService.Request(player, target), TradeService.CancelFor(player, reason?), TradeService.IsTrading(player),
--      TradeService.Start()

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local OnlineNet = require(script.Parent.OnlineNet)

local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getPartyService = OnlineNet.Lazy("Online/PartyService")

local TradeService = {}

local settings = (Config :: any).Online or {}
local BAG_SIZE = settings.BagSize or 40
local MAX_GOLD = settings.MaxGold or 1e12
local RANGE = 40
local MAX_ITEMS = 12
local REQUEST_TTL = 30
local REQUEST_COOLDOWN = 2
local CHECK_EVERY = 0.25

type Side = { Player: Player, Items: { { Guid: string, Item: any } }, Gold: number, Locked: boolean, Confirmed: boolean }
type Trade = { Id: string, A: Side, B: Side, Zone: any, Done: boolean }

local started = false
local nextId = 0
local tradeOf: { [Player]: Trade } = {}
local requests: { [Player]: { [Player]: number } } = {} -- target -> from -> expires
local lastRequest: { [Player]: number } = {}

-- Helpers ----------------------------------------------------------------------------------------------------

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

local function inCombat(player: Player): boolean
	local party = getPartyService()
	if party and type(party.InCombat) == "function" then
		local ok, result = pcall(party.InCombat, player)
		if ok then
			return result == true
		end
	end
	return player:GetAttribute("Fighting") == true
end

local function gold(player: Player): number
	local ps = getProfileService()
	local profile = ps and ps.IsLoaded(player) and ps.Get(player)
	return if profile then tonumber(profile.Gold) or 0 else 0
end

local function bag(player: Player): { [number]: any }
	local inventory = getInventoryService()
	return if inventory then inventory.GetBag(player) else {}
end

local function bagIndexOf(player: Player, guid: string): number?
	for index, item in bag(player) do
		if type(item) == "table" and item.Guid == guid then
			return index
		end
	end
	return nil
end

-- Why `player` can't trade right now (nil: they can). `partner` adds the distance / zone checks.
local function blocker(player: Player, partner: Player?): string?
	if player.Parent ~= Players then
		return "left"
	end
	if player:GetAttribute("InWorld") ~= true then
		return "not in the world"
	end
	if not alive(player) then
		return "dead"
	end
	if inCombat(player) then
		return "in combat"
	end
	local ps = getProfileService()
	if not (ps and ps.IsLoaded(player) and ps.Active(player)) then
		return "no hero"
	end
	if partner then
		if player:GetAttribute("OnlineZone") ~= partner:GetAttribute("OnlineZone") then
			return "in another zone"
		end
		local a, b = rootOf(player), rootOf(partner)
		if not (a and b) or (a.Position - b.Position).Magnitude > RANGE then
			return "too far away"
		end
	end
	return nil
end

-- Publishing -------------------------------------------------------------------------------------------------

local function sides(trade: Trade, player: Player): (Side, Side)
	if trade.A.Player == player then
		return trade.A, trade.B
	end
	return trade.B, trade.A
end

local function sideData(side: Side, own: boolean): any
	local items = {}
	local current = if own then bag(side.Player) else nil
	for _, entry in side.Items do
		local index = nil
		if current then
			for i, item in current do
				if type(item) == "table" and item.Guid == entry.Guid then
					index = i
					break
				end
			end
		end
		table.insert(items, { Guid = entry.Guid, BagIndex = index, Item = entry.Item })
	end
	return { Items = items, Gold = side.Gold, Locked = side.Locked, Confirmed = side.Confirmed }
end

local function publish(trade: Trade)
	for _, side in { trade.A, trade.B } do
		local mine, theirs = sides(trade, side.Player)
		OnlineNet.Fire(side.Player, "Trade", {
			Open = true,
			Id = trade.Id,
			Partner = { UserId = theirs.Player.UserId, Name = theirs.Player.DisplayName, Hero = heroName(theirs.Player) },
			Mine = sideData(mine, true),
			Theirs = sideData(theirs, false),
		})
	end
end

local function close(trade: Trade, reason: string, done: boolean?)
	if trade.Done then
		return
	end
	trade.Done = true
	for _, side in { trade.A, trade.B } do
		if tradeOf[side.Player] == trade then
			tradeOf[side.Player] = nil
		end
		OnlineNet.Fire(side.Player, "Trade", { Open = false, Reason = reason, Done = done == true })
	end
end

local function unlock(trade: Trade)
	for _, side in { trade.A, trade.B } do
		side.Locked = false
		side.Confirmed = false
	end
end

-- Request / accept -------------------------------------------------------------------------------------------

function TradeService.IsTrading(player: Player): boolean
	return tradeOf[player] ~= nil
end

function TradeService.CancelFor(player: Player, reason: string?)
	local trade = tradeOf[player]
	if trade then
		close(trade, `Trade cancelled: {heroName(player)} {reason or "cancelled"}.`)
	end
end

function TradeService.Request(player: Player, target: Player?)
	if not target or target == player then
		OnlineNet.Toast(player, "Player not found.", "Warn")
		return
	end
	local now = os.clock()
	if lastRequest[player] and now - lastRequest[player] < REQUEST_COOLDOWN then
		return
	end
	lastRequest[player] = now
	if tradeOf[player] then
		OnlineNet.Toast(player, "You're already trading.", "Warn")
		return
	end
	local why = blocker(player, target)
	if why then
		OnlineNet.Toast(player, `Can't trade: you're {why}.`, "Warn")
		return
	end
	local theirs = blocker(target, player)
	if theirs then
		OnlineNet.Toast(player, `Can't trade with {heroName(target)}: {theirs}.`, "Warn")
		return
	end
	if tradeOf[target] then
		OnlineNet.Toast(player, `{heroName(target)} is busy trading.`, "Warn")
		return
	end
	local list = requests[target]
	if not list then
		list = {}
		requests[target] = list
	end
	local expires = os.time() + REQUEST_TTL
	list[player] = expires
	OnlineNet.Fire(target, "TradeRequest", { FromUserId = player.UserId, FromName = heroName(player), Expires = expires })
	OnlineNet.Toast(player, `Trade request sent to {heroName(target)}.`, "Info")
end

local function onRequest(player: Player, userId: any)
	TradeService.Request(player, byUserId(userId))
end

local function onAccept(player: Player, fromUserId: any)
	local from = byUserId(fromUserId)
	local list = requests[player]
	local expires = from and list and list[from]
	if not (from and expires) then
		return
	end
	list[from] = nil
	if expires < os.time() then
		OnlineNet.Toast(player, "That trade request has expired.", "Warn")
		return
	end
	if tradeOf[player] or tradeOf[from] then
		OnlineNet.Toast(player, "One of you is already trading.", "Warn")
		return
	end
	local why = blocker(player, from) or blocker(from, player)
	if why then
		OnlineNet.Toast(player, `Can't trade: {why}.`, "Warn")
		return
	end
	nextId += 1
	local trade: Trade = {
		Id = "T" .. nextId,
		A = { Player = from, Items = {}, Gold = 0, Locked = false, Confirmed = false },
		B = { Player = player, Items = {}, Gold = 0, Locked = false, Confirmed = false },
		Zone = player:GetAttribute("OnlineZone"),
		Done = false,
	}
	tradeOf[from] = trade
	tradeOf[player] = trade
	publish(trade)
end

local function onDecline(player: Player, fromUserId: any)
	local from = byUserId(fromUserId)
	local list = requests[player]
	if from and list and list[from] then
		list[from] = nil
		OnlineNet.Toast(from, `{heroName(player)} declined your trade.`, "Info")
	end
end

-- Offers -----------------------------------------------------------------------------------------------------

local function onOffer(player: Player, bagIndex: any)
	local trade = tradeOf[player]
	if not trade or not OnlineNet.IsInt(bagIndex, 1, BAG_SIZE) then
		return
	end
	local mine = sides(trade, player)
	local item = bag(player)[bagIndex]
	if type(item) ~= "table" or typeof(item.Guid) ~= "string" then
		return
	end
	for _, entry in mine.Items do
		if entry.Guid == item.Guid then
			return
		end
	end
	if #mine.Items >= MAX_ITEMS then
		OnlineNet.Toast(player, `You can offer up to {MAX_ITEMS} items.`, "Warn")
		return
	end
	table.insert(mine.Items, { Guid = item.Guid, Item = table.clone(item) })
	unlock(trade)
	publish(trade)
end

local function onRemove(player: Player, guid: any)
	local trade = tradeOf[player]
	if not trade or not OnlineNet.IsString(guid, 64) then
		return
	end
	local mine = sides(trade, player)
	for i, entry in mine.Items do
		if entry.Guid == guid then
			table.remove(mine.Items, i)
			unlock(trade)
			publish(trade)
			return
		end
	end
end

local function onGold(player: Player, amount: any)
	local trade = tradeOf[player]
	if not trade or not OnlineNet.IsNumber(amount, 0, MAX_GOLD) then
		return
	end
	local mine = sides(trade, player)
	local value = math.min(math.floor(amount), math.floor(gold(player)))
	if value == mine.Gold then
		return
	end
	mine.Gold = value
	unlock(trade)
	publish(trade)
end

local function onLock(player: Player, locked: any)
	local trade = tradeOf[player]
	if not trade or typeof(locked) ~= "boolean" then
		return
	end
	local mine = sides(trade, player)
	if locked == mine.Locked then
		return
	end
	if locked then
		mine.Locked = true
	else
		unlock(trade) -- unlocking is a change too
	end
	publish(trade)
end

-- Commit -----------------------------------------------------------------------------------------------------

local function freeSlots(player: Player): number
	local inventory = getInventoryService()
	return if inventory then inventory.FreeBagSlots(player) else 0
end

-- Checks everything; nil when the trade can go through, else the reason.
local function verify(trade: Trade): string?
	for _, side in { trade.A, trade.B } do
		local other = if side == trade.A then trade.B else trade.A
		local why = blocker(side.Player, other.Player)
		if why then
			return `{heroName(side.Player)} is {why}`
		end
		for _, entry in side.Items do
			if not bagIndexOf(side.Player, entry.Guid) then
				return `an item {heroName(side.Player)} offered is no longer in their bag`
			end
		end
		if side.Gold > gold(side.Player) then
			return `{heroName(side.Player)} doesn't have the gold offered`
		end
		if freeSlots(side.Player) + #side.Items < #other.Items then
			return `{heroName(side.Player)}'s bag is too full`
		end
	end
	return nil
end

local function regift(item: any): any
	local copy = table.clone(item)
	copy.Guid = HttpService:GenerateGUID(false)
	return copy
end

-- Runs without yielding: InventoryService's TakeItem / SpendGold / Give / AddGold only edit tables and fire remotes.
local function commit(trade: Trade)
	local why = verify(trade)
	if why then
		unlock(trade)
		publish(trade)
		OnlineNet.Toast(trade.A.Player, `Trade not completed: {why}.`, "Warn")
		OnlineNet.Toast(trade.B.Player, `Trade not completed: {why}.`, "Warn")
		return
	end
	local inventory = getInventoryService()
	if not inventory then
		close(trade, "Trade unavailable.")
		return
	end
	-- 1. take everything out of both bags
	local taken: { [Side]: { any } } = { [trade.A] = {}, [trade.B] = {} }
	for _, side in { trade.A, trade.B } do
		for _, entry in side.Items do
			local index = bagIndexOf(side.Player, entry.Guid)
			local item = index and inventory.TakeItem(side.Player, index, "Trade")
			if item then
				table.insert(taken[side], item)
			else
				warn(`[TradeService] {trade.Id}: {entry.Guid} vanished from {side.Player.Name}'s bag during commit.`)
			end
		end
	end
	local paid: { [Side]: number } = { [trade.A] = 0, [trade.B] = 0 }
	for _, side in { trade.A, trade.B } do
		if side.Gold > 0 and inventory.SpendGold(side.Player, side.Gold) then
			paid[side] = side.Gold
		end
	end
	-- 2. hand them over (fresh Guids)
	for _, side in { trade.A, trade.B } do
		local other = if side == trade.A then trade.B else trade.A
		for _, item in taken[side] do
			local moved = regift(item)
			if inventory.Give(other.Player, moved) then
				if OnlineNet.IsStudio then
					print(`[TradeService] {trade.Id}: {side.Player.Name} -> {other.Player.Name} {item.Rarity} {item.Base} {item.Guid} => {moved.Guid}`)
				end
			else
				warn(`[TradeService] {trade.Id}: couldn't give {item.Guid} to {other.Player.Name}; returning it.`)
				if not inventory.Give(side.Player, regift(item)) then
					warn(`[TradeService] {trade.Id}: couldn't return {item.Guid} to {side.Player.Name}: item lost.`)
				end
			end
		end
		if paid[side] > 0 then
			inventory.AddGold(other.Player, paid[side])
		end
	end
	local ps = getProfileService()
	if ps then
		ps.SaveSoon(trade.A.Player)
		ps.SaveSoon(trade.B.Player)
	end
	-- achievements (AchievementService, wave 3 stream E): a completed trade counts for both players
	local okAch, Achievements = pcall(require, script.Parent:FindFirstChild("AchievementService"))
	if okAch and Achievements and Achievements.Progress then
		pcall(Achievements.Progress, trade.A.Player, "Trades", 1)
		pcall(Achievements.Progress, trade.B.Player, "Trades", 1)
	end
	close(trade, "Trade complete.", true)
end

local function onConfirm(player: Player)
	local trade = tradeOf[player]
	if not trade then
		return
	end
	local mine, theirs = sides(trade, player)
	if not (mine.Locked and theirs.Locked) then
		OnlineNet.Toast(player, "Both sides must lock first.", "Warn")
		return
	end
	mine.Confirmed = true
	if theirs.Confirmed then
		commit(trade)
	else
		publish(trade)
	end
end

local function onCancel(player: Player)
	TradeService.CancelFor(player, "cancelled")
end

-- Watchdog ---------------------------------------------------------------------------------------------------

local function check()
	local seen: { [Trade]: boolean } = {}
	for _, trade in tradeOf do
		if seen[trade] or trade.Done then
			continue
		end
		seen[trade] = true
		for _, side in { trade.A, trade.B } do
			local other = if side == trade.A then trade.B else trade.A
			local why = blocker(side.Player, other.Player)
			if not why and side.Player:GetAttribute("OnlineZone") ~= trade.Zone then
				why = "changed zone"
			end
			if why then
				close(trade, `Trade cancelled: {heroName(side.Player)} is {why}.`)
				break
			end
			-- items sold, salvaged or equipped since they were offered drop out of the offer (and unlock)
			local current = bag(side.Player)
			local held: { [string]: boolean } = {}
			for _, item in current do
				if type(item) == "table" then
					held[item.Guid] = true
				end
			end
			local changed = false
			for i = #side.Items, 1, -1 do
				if not held[side.Items[i].Guid] then
					table.remove(side.Items, i)
					changed = true
				end
			end
			if side.Gold > gold(side.Player) then
				side.Gold = math.floor(gold(side.Player))
				changed = true
			end
			if changed then
				unlock(trade)
				publish(trade)
			end
		end
	end
end

-- Start ------------------------------------------------------------------------------------------------------

function TradeService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()
	OnlineNet.On("TradeRequest", onRequest)
	OnlineNet.On("TradeAccept", onAccept)
	OnlineNet.On("TradeDecline", onDecline)
	OnlineNet.On("TradeOffer", onOffer)
	OnlineNet.On("TradeRemove", onRemove)
	OnlineNet.On("TradeGold", onGold)
	OnlineNet.On("TradeLock", onLock)
	OnlineNet.On("TradeConfirm", onConfirm)
	OnlineNet.On("TradeCancel", onCancel)

	local party = getPartyService()
	if party and type(party.AddChatCommand) == "function" then
		party.AddChatCommand("PantheonTrade", "/trade", nil, function(player: Player, argument: string)
			if argument == "" then
				OnlineNet.Toast(player, "Usage: /trade <name>", "Info")
				return
			end
			TradeService.Request(player, party.FindPlayer(argument, player))
		end)
	end

	Players.PlayerRemoving:Connect(function(player)
		TradeService.CancelFor(player, "left")
		requests[player] = nil
		for _, list in requests do
			list[player] = nil
		end
		lastRequest[player] = nil
	end)

	task.spawn(function()
		while true do
			task.wait(CHECK_EVERY)
			local ok, err = pcall(check)
			if not ok then
				warn(`[TradeService] check failed: {err}`)
			end
			local now = os.time()
			for target, list in requests do
				for from, expires in list do
					if expires < now then
						list[from] = nil
					end
				end
				if next(list) == nil then
					requests[target] = nil
				end
			end
		end
	end)
end

return TradeService
