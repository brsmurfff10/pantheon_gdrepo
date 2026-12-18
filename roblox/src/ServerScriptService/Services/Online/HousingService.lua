-- Pantheon Online housing (roblox/ONLINE.md "Guilds and housing"): every hero's personal home, an instanced room built
-- on demand far from the zones, furnished from a gold-bought catalog (Shared/Online/Furniture, procedural Part-built
-- pieces) on a 15 x 15 grid, with boss trophies on pedestals. The same instanced-room machinery hosts guild halls
-- (GuildService.EnterHall -> HousingService.EnterRoom).
--
-- Rooms. Workspace.Housing.<key> (key "house_<userId>" / "hall_<guildId>"), each at its own slot of a grid that starts
-- at ORIGIN (-6000, 300, 16000): 140 studs apart, far south of every zone (zones run along Z = 0 on -X) and high above
-- any terrain. A room is a 60 x 60 floor with tall back / side walls and a low front wall (the isometric camera looks
-- from +Z) with the doorway in its middle; walking into the doorway leaves. A room is built when someone enters and torn
-- down IDLE_TEARDOWN seconds after its last occupant leaves. Entering: the player's MovementValidation region becomes the
-- room's (SetRegion + Teleport, the way WorldService switches zones) and the way back (zone + position) is remembered;
-- leaving uses WorldService.TravelToPoint (whose teleport restores the zone's region). Anything else that moves the
-- body away (a waypoint, death, leaving the world) is noticed by the 0.25 s poll and clears the room state.
-- Player attributes while inside: InHouse = room key, HouseOwner = owner userId (0 for a guild hall), HouseOrigin =
-- the room's floor centre (Vector3; HousingUi's build grid), HouseKind = "House" | "Hall".
--
-- Entering needs the hero in the world, alive, out of combat and standing in a town (a safe zone) or already in a room.
-- The Housing Steward in Helios' Rest (Npcs.HousingSteward) opens the housing panel ("OpenScreen" { Screen = "Housing" }).
--
-- Data: Hero.Housing (ProfileService saves it opaque) = { Owned = { [furnitureId] = count }, Layout = { "id|x|z|r|t" }
-- (Furniture.Encode), Privacy = "Friends" | "Public" | "Private" }. Sanitized on use (unknown pieces, overlaps and pieces
-- beyond the owned count are dropped from the layout; nothing is ever refunded or lost: Owned is the truth).
-- Visiting: Privacy "Public" anyone on this server, "Friends" (default) Roblox friends and party members, "Private"
-- nobody. The owner must be on this server (their profile is the house); when they leave, visitors are sent back.
-- Trophies: a boss is a trophy once the hero's achievement tally has "Kill:<bossId>" > 0 (AchievementService counts
-- every world kill), for every Shared/Online/BossRoster boss and every zone's Boss.MobId.
--
-- OnlineAction handled: HousingGet, HousingEnter(), HousingVisit(userId), HousingLeave(), HousingBuy(id, count?),
--   HousingPlace(id, x, z, r), HousingMove(index, x, z, r), HousingRemove(index), HousingTrophy(index, bossId | ""),
--   HousingPrivacy(mode).
-- OnlineEvent fired: "Housing" { Owned, Layout = {{ F, X, Z, R, T? }}, Placed = { [id] = n }, Privacy,
--   Trophies = {{ Id, Name }}, Visitable = {{ UserId, Name }}, Room = { Key, Kind, Owner, Title, Origin, CanEdit } |
--   false }, "Toast".
-- API (server):
--   HousingService.EnterRoom(player, key, opts) -> (boolean, reason?)   opts = { Kind = "Hall", Title, Decorate =
--       (model, origin) -> (), Force = boolean? }   (guild halls; the room is built on first entry)
--   HousingService.Leave(player)              back to where they came from
--   HousingService.RoomOf(player) -> key?
--   HousingService.Redecorate(key)            re-runs a hall's Decorate (its guild levelled up)
--   HousingService.CanTravel(player) -> (boolean, reason?)
--   HousingService.Trophies(player) -> { { Id, Name } }
-- Debug (TrainingService.RegisterDebugCommand): HousingEnter(playerName?), HousingVisit(playerName?, ownerName),
--   HousingLeave(playerName?), GiveFurniture(playerName?, id | "all", count?).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Furniture = require(ReplicatedStorage.Shared.Online.Furniture)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getWorldService = OnlineNet.Lazy("Online/WorldService")
local getPartyService = OnlineNet.Lazy("Online/PartyService")
local getMovementValidation = OnlineNet.Lazy("MovementValidationService")
local getTrainingService = OnlineNet.Lazy("TrainingService")

local HousingService = {}

local ORIGIN = Vector3.new(-6000, 300, 16000)
local SLOT_SPACING = 140
local SLOTS_PER_ROW = 16
local HALF = Furniture.Half -- 30
local WALL_HEIGHT = 14
local DOOR_HALF = 5
local SPAWN_Z = 20 -- local z of the arrival point (in front of the door lane's inner end)
local EXIT_Z = 31.5 -- local z past which (in the doorway) the player leaves
local IDLE_TEARDOWN = 60
local POLL = 0.25
local PRIVACY = { Friends = true, Public = true, Private = true }
local MAX_BUY = 20

local SANDSTONE = Color3.fromRGB(196, 160, 110)
local SANDSTONE_DARK = Color3.fromRGB(150, 116, 74)
local FLOOR = Color3.fromRGB(170, 136, 92)
local GOLD = Color3.fromRGB(214, 162, 52)
local PORTAL = Color3.fromRGB(255, 196, 92)

type Room = {
	Key: string,
	Kind: string, -- "House" | "Hall"
	Owner: number, -- userId (0: a guild hall)
	Title: string,
	Slot: number,
	Origin: Vector3,
	Model: Model,
	Furnishing: Folder,
	Region: any,
	Occupants: { [Player]: boolean },
	EmptySince: number?,
	Decorate: ((Model, Vector3) -> ())?,
}

local started = false
local folder: Folder? = nil
local rooms: { [string]: Room } = {}
local roomOf: { [Player]: Room } = {}
local returnTo: { [Player]: { Zone: string, Position: Vector3 } } = {}
local slotsUsed: { [number]: boolean } = {}
local busy: { [Player]: boolean } = {}
local lastEdit: { [Player]: number } = {} -- furniture edits rebuild the room's models: a small per-player cooldown
local friendCache: { [string]: { Value: boolean, At: number } } = {}
local trophyIds: { string }? = nil

-- Helpers -------------------------------------------------------------------------------------------------------

local function call(service: any, name: string, ...): (boolean, any)
	if type(service) ~= "table" or type(service[name]) ~= "function" then
		return false, nil
	end
	return pcall(service[name], ...)
end

local function hero(player: Player): any
	local ps = getProfileService()
	if not (ps and ps.IsLoaded(player)) then
		return nil
	end
	return ps.Active(player)
end

local function markDirty(player: Player)
	call(getProfileService(), "MarkDirty", player)
end

local function heroName(player: Player): string
	local name = player:GetAttribute("OnlineHero")
	return if typeof(name) == "string" and name ~= "" then name else player.DisplayName
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function alive(player: Player): boolean
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return false
	end
	local health = character:GetAttribute("Health")
	return typeof(health) ~= "number" or health > 0
end

local function rootHeight(player: Player): number
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = rootOf(player)
	if humanoid and root and humanoid.HipHeight > 0 then
		return humanoid.HipHeight + root.Size.Y / 2
	end
	return 3
end

local function getFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local existing = workspace:FindFirstChild("Housing")
	if existing and existing:IsA("Folder") then
		folder = existing
		return existing
	end
	local made = Instance.new("Folder")
	made.Name = "Housing"
	made.Parent = workspace
	folder = made
	return made
end

-- Housing data ----------------------------------------------------------------------------------------------------

type Data = { Owned: { [string]: number }, Layout: { Furniture.Entry }, Privacy: string }

-- The hero's housing data, sanitized into its runtime form (and written back in its saved form by save()).
local function dataOf(player: Player): Data?
	local h = hero(player)
	if not h then
		return nil
	end
	local raw = if type(h.Housing) == "table" then h.Housing else {}
	local owned: { [string]: number } = {}
	if type(raw.Owned) == "table" then
		for id, n in raw.Owned do
			if Furniture.Catalog[id] and OnlineNet.IsNumber(n, 1) then
				owned[id] = math.clamp(math.floor(n), 0, Furniture.MaxOwned)
			end
		end
	end
	local layout: { Furniture.Entry } = {}
	local placed: { [string]: number } = {}
	if type(raw.Layout) == "table" then
		for _, text in ipairs(raw.Layout) do
			local entry = Furniture.Decode(text)
			if entry and #layout < Furniture.MaxPlaced and (placed[entry.F] or 0) < (owned[entry.F] or 0) then
				if Furniture.Fits(layout, entry.F, entry.X, entry.Z, entry.R) then
					if entry.T and entry.F ~= "trophy_pedestal" then
						entry.T = nil
					end
					table.insert(layout, entry)
					placed[entry.F] = (placed[entry.F] or 0) + 1
				end
			end
		end
	end
	local privacy = if typeof(raw.Privacy) == "string" and PRIVACY[raw.Privacy] then raw.Privacy else "Friends"
	return { Owned = owned, Layout = layout, Privacy = privacy }
end

local function save(player: Player, data: Data)
	local h = hero(player)
	if not h then
		return
	end
	local layout = {}
	for _, entry in data.Layout do
		table.insert(layout, Furniture.Encode(entry))
	end
	h.Housing = { Owned = table.clone(data.Owned), Layout = layout, Privacy = data.Privacy }
	markDirty(player)
end

local function placedCounts(data: Data): { [string]: number }
	local placed = {}
	for _, entry in data.Layout do
		placed[entry.F] = (placed[entry.F] or 0) + 1
	end
	return placed
end

-- Trophies ----------------------------------------------------------------------------------------------------------

local function allTrophyIds(): { string }
	if trophyIds then
		return trophyIds
	end
	local list: { string } = {}
	local seen: { [string]: boolean } = {}
	local okRoster, BossRoster = pcall(require, ReplicatedStorage.Shared.Online.BossRoster)
	if okRoster and type(BossRoster) == "table" and type(BossRoster.Ids) == "table" then
		for _, id in BossRoster.Ids do
			if not seen[id] then
				seen[id] = true
				table.insert(list, id)
			end
		end
	end
	local okIndex, Index = pcall(require, ReplicatedStorage.Shared.Online.Zones.Index)
	if okIndex and type(Index) == "table" and type(Index.Zones) == "table" then
		for _, zoneId in Index.Zones do
			local module = ReplicatedStorage.Shared.Online.Zones:FindFirstChild(zoneId)
			local ok, zone = pcall(require, module)
			local boss = ok and type(zone) == "table" and zone.Boss
			if type(boss) == "table" and typeof(boss.MobId) == "string" and not seen[boss.MobId] then
				seen[boss.MobId] = true
				table.insert(list, boss.MobId)
			end
		end
	end
	trophyIds = list
	return list
end

local function trophyName(id: string): string
	local ok, BossRoster = pcall(require, ReplicatedStorage.Shared.Online.BossRoster)
	if ok and type(BossRoster) == "table" and BossRoster.Bosses and BossRoster.Bosses[id] then
		return BossRoster.Bosses[id].Name
	end
	return Furniture.TrophyName(id)
end

function HousingService.Trophies(player: Player): { { Id: string, Name: string } }
	local h = hero(player)
	local tally = h and type(h.Tally) == "table" and h.Tally or {}
	local out = {}
	for _, id in allTrophyIds() do
		if (tonumber(tally["Kill:" .. id]) or 0) > 0 then
			table.insert(out, { Id = id, Name = trophyName(id) })
		end
	end
	return out
end

local function hasTrophy(player: Player, id: string): boolean
	local h = hero(player)
	local tally = h and type(h.Tally) == "table" and h.Tally or {}
	return table.find(allTrophyIds(), id) ~= nil and (tonumber(tally["Kill:" .. id]) or 0) > 0
end

-- Visiting -----------------------------------------------------------------------------------------------------------

local function friends(a: Player, b: Player): boolean
	local key = if a.UserId < b.UserId then `{a.UserId}_{b.UserId}` else `{b.UserId}_{a.UserId}`
	local cached = friendCache[key]
	if cached and os.clock() - cached.At < 120 then
		return cached.Value
	end
	local ok, value = pcall(a.IsFriendsWith, a, b.UserId)
	friendCache[key] = { Value = ok and value == true, At = os.clock() }
	return ok and value == true
end

local function canVisit(visitor: Player, owner: Player): (boolean, string?)
	if visitor == owner then
		return true, nil
	end
	local data = dataOf(owner)
	if not data then
		return false, "That home isn't open right now."
	end
	if data.Privacy == "Public" then
		return true, nil
	elseif data.Privacy == "Private" then
		return false, `{heroName(owner)} keeps their door locked.`
	end
	local _, same = call(getPartyService(), "SameParty", visitor, owner)
	if same == true or friends(visitor, owner) then
		return true, nil
	end
	return false, `{heroName(owner)}'s home is open to friends and party members only.`
end

local function visitable(player: Player): { { UserId: number, Name: string } }
	local out = {}
	for _, other in Players:GetPlayers() do
		if other ~= player and hero(other) and other:GetAttribute("InWorld") == true then
			local data = dataOf(other)
			if data and data.Privacy ~= "Private" then
				local ok = data.Privacy == "Public"
				if not ok then
					local _, same = call(getPartyService(), "SameParty", player, other)
					ok = same == true or friends(player, other)
				end
				if ok then
					table.insert(out, { UserId = other.UserId, Name = heroName(other) })
				end
			end
		end
	end
	return out
end

-- Rooms: building --------------------------------------------------------------------------------------------------

local function newPart(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.Sandstone
	p.Anchored = true
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function lightAt(parent: Instance, position: Vector3, color: Color3, range: number)
	local anchor = newPart(parent, "Light", Vector3.new(0.6, 0.6, 0.6), CFrame.new(position), color, Enum.Material.Neon)
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.Shape = Enum.PartType.Ball
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = 1.2
	light.Shadows = false
	light.Parent = anchor
end

local function sign(parent: BasePart, text: string, face: Enum.NormalId)
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 20
	gui.LightInfluence = 0
	gui.Parent = parent
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.TextScaled = true
	label.Font = Enum.Font.GothamBlack
	label.TextColor3 = GOLD
	label.TextStrokeTransparency = 0.4
	label.Text = text
	label.Parent = gui
end

local function buildShell(room: Room)
	local model = room.Model
	local o = room.Origin
	local shell = Instance.new("Folder")
	shell.Name = "Shell"
	shell.Parent = model
	-- floor (top surface at o.Y) and the faint build grid
	newPart(shell, "Floor", Vector3.new(HALF * 2 + 4, 4, HALF * 2 + 8), CFrame.new(o + Vector3.new(0, -2, 2)), FLOOR, Enum.Material.Sandstone)
	for i = 0, Furniture.Grid do
		local offset = -HALF + i * Furniture.Cell
		for _, horizontal in { true, false } do
			local size = if horizontal then Vector3.new(HALF * 2, 0.04, 0.12) else Vector3.new(0.12, 0.04, HALF * 2)
			local at = if horizontal then Vector3.new(0, 0.02, offset) else Vector3.new(offset, 0.02, 0)
			local line = newPart(shell, "Grid", size, CFrame.new(o + at), SANDSTONE_DARK, Enum.Material.SmoothPlastic)
			line.CanCollide = false
			line.CanQuery = false
			line.Transparency = 0.6
		end
	end
	-- walls: tall back and sides, a low front wall with the doorway in its middle
	newPart(shell, "WallBack", Vector3.new(HALF * 2 + 4, WALL_HEIGHT, 2), CFrame.new(o + Vector3.new(0, WALL_HEIGHT / 2, -HALF - 1)), SANDSTONE)
	newPart(shell, "WallLeft", Vector3.new(2, WALL_HEIGHT, HALF * 2 + 8), CFrame.new(o + Vector3.new(-HALF - 1, WALL_HEIGHT / 2, 2)), SANDSTONE)
	newPart(shell, "WallRight", Vector3.new(2, WALL_HEIGHT, HALF * 2 + 8), CFrame.new(o + Vector3.new(HALF + 1, WALL_HEIGHT / 2, 2)), SANDSTONE)
	local frontWidth = HALF - DOOR_HALF
	for _, side in { -1, 1 } do
		newPart(shell, "WallFront", Vector3.new(frontWidth, 2.5, 2), CFrame.new(o + Vector3.new(side * (DOOR_HALF + frontWidth / 2), 1.25, HALF + 5)), SANDSTONE)
		newPart(shell, "DoorPost", Vector3.new(1.4, 9, 1.4), CFrame.new(o + Vector3.new(side * (DOOR_HALF + 0.7), 4.5, HALF + 5)), GOLD, Enum.Material.Metal)
		lightAt(shell, o + Vector3.new(side * (HALF - 2), WALL_HEIGHT - 3, -HALF + 1), Color3.fromRGB(255, 180, 100), 26)
		lightAt(shell, o + Vector3.new(side * (HALF - 2), WALL_HEIGHT - 3, 6), Color3.fromRGB(255, 180, 100), 26)
	end
	newPart(shell, "Lintel", Vector3.new(DOOR_HALF * 2 + 2.8, 1.2, 1.6), CFrame.new(o + Vector3.new(0, 9.4, HALF + 5)), GOLD, Enum.Material.Metal)
	local portal = newPart(shell, "Doorway", Vector3.new(DOOR_HALF * 2, 8.6, 0.3), CFrame.new(o + Vector3.new(0, 4.3, HALF + 5.6)), PORTAL, Enum.Material.Neon)
	portal.Transparency = 0.55
	portal.CanCollide = false
	portal.CanQuery = false
	-- trim along the back wall and the title over it
	newPart(shell, "Trim", Vector3.new(HALF * 2 + 4, 0.8, 2.3), CFrame.new(o + Vector3.new(0, WALL_HEIGHT - 0.4, -HALF - 1)), GOLD, Enum.Material.Metal)
	local plaque = newPart(shell, "Plaque", Vector3.new(26, 3, 0.4), CFrame.new(o + Vector3.new(0, WALL_HEIGHT - 3, -HALF + 0.2)), Color3.fromRGB(60, 40, 26), Enum.Material.Wood)
	plaque.CanCollide = false
	sign(plaque, room.Title, Enum.NormalId.Front)
	-- a hint over the doorway
	local hint = newPart(shell, "ExitSign", Vector3.new(10, 1.2, 0.2), CFrame.new(o + Vector3.new(0, 10.8, HALF + 5)), Color3.fromRGB(40, 30, 20), Enum.Material.Wood)
	hint.CanCollide = false
	sign(hint, "▼ LEAVE ▼", Enum.NormalId.Back)
end

local function rebuildFurniture(room: Room, data: Data?)
	room.Furnishing:ClearAllChildren()
	if room.Kind == "Hall" then
		if room.Decorate then
			local ok, err = pcall(room.Decorate, room.Furnishing :: any, room.Origin)
			if not ok then
				warn(`[HousingService] hall decoration failed: {err}`)
			end
		end
		return
	end
	if not data then
		return
	end
	local base = CFrame.new(room.Origin)
	for index, entry in data.Layout do
		local model = Furniture.Build(entry.F, entry.T)
		model:PivotTo(base * Furniture.LocalCFrame(entry.F, entry.X, entry.Z, entry.R))
		model:SetAttribute("Index", index)
		model.Parent = room.Furnishing
	end
end

local function freeSlot(): number
	local slot = 0
	while slotsUsed[slot] do
		slot += 1
	end
	slotsUsed[slot] = true
	return slot
end

local function makeRoom(key: string, kind: string, owner: number, title: string, decorate: ((Model, Vector3) -> ())?): Room
	local slot = freeSlot()
	local origin = ORIGIN + Vector3.new((slot % SLOTS_PER_ROW) * SLOT_SPACING, 0, math.floor(slot / SLOTS_PER_ROW) * SLOT_SPACING)
	local model = Instance.new("Model")
	model.Name = key
	model:SetAttribute("RoomKind", kind)
	model:SetAttribute("Owner", owner)
	model:SetAttribute("Origin", origin)
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	local furnishing = Instance.new("Folder")
	furnishing.Name = "Furniture"
	furnishing.Parent = model
	local room: Room = {
		Key = key,
		Kind = kind,
		Owner = owner,
		Title = title,
		Slot = slot,
		Origin = origin,
		Model = model,
		Furnishing = furnishing,
		Region = {
			Center = origin + Vector3.new(0, 0, 2),
			FloorY = origin.Y,
			HalfSizeX = HALF - 0.5,
			HalfSizeZ = HALF + 4,
			CornerCut = 0,
			MaxRootHeightAboveFloor = 8,
		},
		Occupants = {},
		EmptySince = os.clock(),
		Decorate = decorate,
	}
	buildShell(room)
	model.Parent = getFolder()
	rooms[key] = room
	return room
end

local function destroyRoom(room: Room)
	if rooms[room.Key] ~= room then
		return
	end
	rooms[room.Key] = nil
	slotsUsed[room.Slot] = nil
	room.Model:Destroy()
end

-- Rooms: entering and leaving -------------------------------------------------------------------------------------

local function clearAttributes(player: Player)
	player:SetAttribute("InHouse", nil)
	player:SetAttribute("HouseOwner", nil)
	player:SetAttribute("HouseOrigin", nil)
	player:SetAttribute("HouseKind", nil)
end

local publish: (Player) -> ()

-- Drops the player's room state without moving them (they were moved by something else, died or left).
local function forget(player: Player)
	local room = roomOf[player]
	roomOf[player] = nil
	returnTo[player] = nil
	if player.Parent then
		clearAttributes(player)
	end
	if room then
		room.Occupants[player] = nil
		if next(room.Occupants) == nil then
			room.EmptySince = os.clock()
		end
	end
end

function HousingService.CanTravel(player: Player): (boolean, string?)
	local world = getWorldService()
	if not world or not world.IsInWorld(player) then
		return false, "Enter the world first."
	end
	if not alive(player) then
		return false, "You can't travel while fallen."
	end
	if roomOf[player] then
		return true, nil
	end
	if world.InCombat(player) then
		return false, "You can't travel while in combat."
	end
	local root = rootOf(player)
	if not root or not world.InSafeZone(root.Position, world.ZoneOf(player)) then
		return false, "Travel home from a town."
	end
	return true, nil
end

local function moveInto(player: Player, room: Room): boolean
	local character = player.Character
	local root = rootOf(player)
	local mv = getMovementValidation()
	if not character or not root or not mv then
		return false
	end
	local previous = roomOf[player]
	if not previous then
		local world = getWorldService()
		local zoneId = world and world.ZoneOf(player)
		if not zoneId then
			return false
		end
		returnTo[player] = { Zone = zoneId, Position = root.Position }
	elseif previous ~= room then
		previous.Occupants[player] = nil
		if next(previous.Occupants) == nil then
			previous.EmptySince = os.clock()
		end
	end
	local target = room.Origin + Vector3.new(0, rootHeight(player), SPAWN_Z)
	pcall(function()
		player:RequestStreamAroundAsync(target, 5)
	end)
	if player.Character ~= character or not alive(player) then
		return false
	end
	pcall(mv.SetRegion, character, room.Region)
	local cf = CFrame.new(target) -- faces -Z: into the room
	local ok = pcall(mv.Teleport, character, cf)
	if not ok then
		character:PivotTo(cf)
	end
	roomOf[player] = room
	room.Occupants[player] = true
	room.EmptySince = nil
	player:SetAttribute("InHouse", room.Key)
	player:SetAttribute("HouseOwner", room.Owner)
	player:SetAttribute("HouseOrigin", room.Origin)
	player:SetAttribute("HouseKind", room.Kind)
	return true
end

function HousingService.Leave(player: Player)
	local room = roomOf[player]
	if not room then
		return
	end
	local back = returnTo[player]
	forget(player)
	local world = getWorldService()
	if back and world and world.IsInWorld(player) and alive(player) then
		local ok, moved = call(world, "TravelToPoint", player, back.Zone, back.Position)
		if not (ok and moved) then
			call(world, "TravelTo", player, back.Zone)
		end
	end
	publish(player)
end

function HousingService.RoomOf(player: Player): string?
	local room = roomOf[player]
	return if room then room.Key else nil
end

local function houseKey(userId: number): string
	return "house_" .. userId
end

local function enterHouse(player: Player, owner: Player, force: boolean?): (boolean, string?)
	if busy[player] then
		return false, nil
	end
	if not force then
		local ok, reason = HousingService.CanTravel(player)
		if not ok then
			return false, reason
		end
		local allowed, why = canVisit(player, owner)
		if not allowed then
			return false, why
		end
	end
	local data = dataOf(owner)
	if not data then
		return false, "That home isn't open right now."
	end
	busy[player] = true
	local key = houseKey(owner.UserId)
	local room = rooms[key]
	if not room then
		room = makeRoom(key, "House", owner.UserId, `{heroName(owner)}'s Home`, nil)
		rebuildFurniture(room, data)
	end
	local ok = moveInto(player, room)
	busy[player] = nil
	if not ok then
		return false, "Couldn't get there."
	end
	if owner ~= player then
		OnlineNet.Toast(owner, `{heroName(player)} is visiting your home.`, "Info")
	end
	publish(player)
	return true, nil
end

function HousingService.EnterRoom(player: Player, key: string, opts: { [string]: any }): (boolean, string?)
	if busy[player] then
		return false, nil
	end
	if not opts.Force then
		local ok, reason = HousingService.CanTravel(player)
		if not ok then
			return false, reason
		end
	end
	busy[player] = true
	local room = rooms[key]
	if not room then
		room = makeRoom(key, opts.Kind or "Hall", 0, opts.Title or "Hall", opts.Decorate)
		rebuildFurniture(room, nil)
	end
	local ok = moveInto(player, room)
	busy[player] = nil
	if ok then
		publish(player)
	end
	return ok, if ok then nil else "Couldn't get there."
end

function HousingService.Redecorate(key: string, decorate: ((Model, Vector3) -> ())?)
	local room = rooms[key]
	if room and room.Kind == "Hall" then
		if decorate then
			room.Decorate = decorate
		end
		rebuildFurniture(room, nil)
	end
end

-- Rebuilds the owner's house (if it is up) after a layout change.
local function refreshHouse(owner: Player, data: Data)
	local room = rooms[houseKey(owner.UserId)]
	if room then
		rebuildFurniture(room, data)
	end
end

-- Publishing -------------------------------------------------------------------------------------------------------

publish = function(player: Player)
	local data = dataOf(player)
	if not data then
		return
	end
	local layout = {}
	for _, entry in data.Layout do
		table.insert(layout, { F = entry.F, X = entry.X, Z = entry.Z, R = entry.R, T = entry.T or false })
	end
	local room = roomOf[player]
	OnlineNet.Fire(player, "Housing", {
		Owned = data.Owned,
		Layout = layout,
		Placed = placedCounts(data),
		Privacy = data.Privacy,
		Trophies = HousingService.Trophies(player),
		Visitable = visitable(player),
		Room = if room
			then {
				Key = room.Key,
				Kind = room.Kind,
				Owner = room.Owner,
				Title = room.Title,
				Origin = room.Origin,
				CanEdit = room.Kind == "House" and room.Owner == player.UserId,
			}
			else false,
	})
end

-- Actions ------------------------------------------------------------------------------------------------------------

local function inOwnHouse(player: Player): boolean
	local room = roomOf[player]
	return room ~= nil and room.Kind == "House" and room.Owner == player.UserId
end

local EDIT_COOLDOWN = 0.15

local function editThrottled(player: Player): boolean
	local now = os.clock()
	if now - (lastEdit[player] or -math.huge) < EDIT_COOLDOWN then
		return true
	end
	lastEdit[player] = now
	return false
end

local function onEnter(player: Player)
	if not hero(player) then
		return
	end
	local ok, reason = enterHouse(player, player)
	if not ok and reason then
		OnlineNet.Toast(player, reason, "Warn")
	end
end

local function onVisit(player: Player, userId: any)
	if not OnlineNet.IsInt(userId, 1) or not hero(player) then
		return
	end
	local owner = Players:GetPlayerByUserId(userId)
	if not owner or not hero(owner) then
		OnlineNet.Toast(player, "They aren't on this server.", "Warn")
		return
	end
	local ok, reason = enterHouse(player, owner)
	if not ok and reason then
		OnlineNet.Toast(player, reason, "Warn")
	end
end

local function onLeave(player: Player)
	HousingService.Leave(player)
end

local function onBuy(player: Player, id: any, count: any)
	local def = typeof(id) == "string" and Furniture.Catalog[id]
	local n = if count == nil then 1 elseif OnlineNet.IsInt(count, 1, MAX_BUY) then count else nil
	local data = dataOf(player)
	if not def or not n or not data then
		return
	end
	if (data.Owned[id] or 0) + n > Furniture.MaxOwned then
		OnlineNet.Toast(player, "You can't keep more of those.", "Warn")
		return
	end
	local cost = def.Price * n
	local ok, paid = call(getInventoryService(), "SpendGold", player, cost)
	if not (ok and paid) then
		OnlineNet.Toast(player, `Not enough gold ({cost} needed).`, "Warn")
		return
	end
	data.Owned[id] = (data.Owned[id] or 0) + n
	save(player, data)
	OnlineNet.Toast(player, `Bought {if n > 1 then n .. " x " else ""}{def.Name}.`, "Loot")
	publish(player)
end

local function onPlace(player: Player, id: any, x: any, z: any, r: any)
	if not inOwnHouse(player) then
		OnlineNet.Toast(player, "Place furniture inside your own home.", "Warn")
		return
	end
	local data = dataOf(player)
	if not data or typeof(id) ~= "string" or not Furniture.Catalog[id] or editThrottled(player) then
		return
	end
	if not (OnlineNet.IsInt(x, 1, Furniture.Grid) and OnlineNet.IsInt(z, 1, Furniture.Grid) and OnlineNet.IsInt(r, 0, 3)) then
		return
	end
	if #data.Layout >= Furniture.MaxPlaced then
		OnlineNet.Toast(player, `Your home holds at most {Furniture.MaxPlaced} pieces.`, "Warn")
		return
	end
	if (placedCounts(data)[id] or 0) >= (data.Owned[id] or 0) then
		OnlineNet.Toast(player, "Buy another one first.", "Warn")
		return
	end
	local fits, reason = Furniture.Fits(data.Layout, id, x, z, r)
	if not fits then
		OnlineNet.Toast(player, reason or "It doesn't fit there.", "Warn")
		return
	end
	table.insert(data.Layout, { F = id, X = x, Z = z, R = r })
	save(player, data)
	refreshHouse(player, data)
	publish(player)
end

local function onMove(player: Player, index: any, x: any, z: any, r: any)
	local data = dataOf(player)
	if not inOwnHouse(player) or not data or not OnlineNet.IsInt(index, 1, #data.Layout) or editThrottled(player) then
		return
	end
	if not (OnlineNet.IsInt(x, 1, Furniture.Grid) and OnlineNet.IsInt(z, 1, Furniture.Grid) and OnlineNet.IsInt(r, 0, 3)) then
		return
	end
	local entry = data.Layout[index]
	local fits, reason = Furniture.Fits(data.Layout, entry.F, x, z, r, index)
	if not fits then
		OnlineNet.Toast(player, reason or "It doesn't fit there.", "Warn")
		publish(player)
		return
	end
	entry.X, entry.Z, entry.R = x, z, r
	save(player, data)
	refreshHouse(player, data)
	publish(player)
end

local function onRemove(player: Player, index: any)
	local data = dataOf(player)
	if not inOwnHouse(player) or not data or not OnlineNet.IsInt(index, 1, #data.Layout) or editThrottled(player) then
		return
	end
	table.remove(data.Layout, index)
	save(player, data)
	refreshHouse(player, data)
	publish(player)
end

local function onTrophy(player: Player, index: any, bossId: any)
	local data = dataOf(player)
	if not inOwnHouse(player) or not data or not OnlineNet.IsInt(index, 1, #data.Layout) or editThrottled(player) then
		return
	end
	local entry = data.Layout[index]
	if entry.F ~= "trophy_pedestal" then
		return
	end
	if bossId == "" or bossId == nil then
		entry.T = nil
	elseif typeof(bossId) == "string" and #bossId <= 64 and hasTrophy(player, bossId) then
		entry.T = bossId
	else
		OnlineNet.Toast(player, "You haven't slain that one yet.", "Warn")
		return
	end
	save(player, data)
	refreshHouse(player, data)
	publish(player)
end

local function onPrivacy(player: Player, mode: any)
	local data = dataOf(player)
	if not data or typeof(mode) ~= "string" or not PRIVACY[mode] then
		return
	end
	data.Privacy = mode
	save(player, data)
	OnlineNet.Toast(player, if mode == "Public" then "Your home is open to everyone." elseif mode == "Private" then "Your home is closed to visitors." else "Your home is open to friends and party members.", "Info")
	-- visitors who may no longer be there are shown out
	local room = rooms[houseKey(player.UserId)]
	if room and mode ~= "Public" then
		for visitor in table.clone(room.Occupants) do
			if visitor ~= player and not canVisit(visitor, player) then
				OnlineNet.Toast(visitor, `{heroName(player)} closed their home.`, "Info")
				HousingService.Leave(visitor)
			end
		end
	end
	publish(player)
end

-- Poll -------------------------------------------------------------------------------------------------------------

local function poll()
	for player, room in table.clone(roomOf) do
		local root = rootOf(player)
		if not player.Parent or not root or not alive(player) or player:GetAttribute("InWorld") ~= true then
			forget(player)
		else
			local d = root.Position - room.Origin
			if math.abs(d.X) > HALF + 20 or math.abs(d.Z) > HALF + 20 or math.abs(d.Y) > 60 then
				forget(player) -- moved away by something else (a waypoint, a summon to a world boss)
				publish(player)
			elseif d.Z > EXIT_Z and math.abs(d.X) < DOOR_HALF + 1 then
				task.spawn(HousingService.Leave, player)
			end
		end
	end
	local now = os.clock()
	for _, room in table.clone(rooms) do
		if next(room.Occupants) == nil and room.EmptySince and now - room.EmptySince > IDLE_TEARDOWN then
			destroyRoom(room)
		end
	end
end

-- Debug ------------------------------------------------------------------------------------------------------------

local function registerDebugCommands()
	local training = getTrainingService()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	local function target(name: any): Player?
		if typeof(name) == "string" and name ~= "" then
			return Players:FindFirstChild(name) :: Player?
		end
		return Players:GetPlayers()[1]
	end
	training.RegisterDebugCommand("HousingEnter", function(name: any)
		local player = target(name)
		if not player then
			return "no player"
		end
		local ok, reason = enterHouse(player, player, true)
		return if ok then "entered" else tostring(reason)
	end)
	training.RegisterDebugCommand("HousingVisit", function(name: any, ownerName: any)
		local player, owner = target(name), target(ownerName)
		if not player or not owner then
			return "no player"
		end
		local ok, reason = enterHouse(player, owner, true)
		return if ok then "visiting" else tostring(reason)
	end)
	training.RegisterDebugCommand("HousingLeave", function(name: any)
		local player = target(name)
		if player then
			HousingService.Leave(player)
		end
		return "ok"
	end)
	training.RegisterDebugCommand("GiveFurniture", function(name: any, id: any, count: any)
		local player = target(name)
		local data = player and dataOf(player)
		if not player or not data then
			return "no player / hero"
		end
		local n = if OnlineNet.IsInt(count, 1, Furniture.MaxOwned) then count else 1
		local list = if id == "all" or id == nil then Furniture.Ids else { id }
		for _, fid in list do
			if Furniture.Catalog[fid] then
				data.Owned[fid] = math.min((data.Owned[fid] or 0) + n, Furniture.MaxOwned)
			end
		end
		save(player, data)
		publish(player)
		return "ok"
	end)
end

-- Start ------------------------------------------------------------------------------------------------------------

function HousingService.Start()
	if started then
		return
	end
	started = true
	getFolder()
	OnlineNet.On("HousingGet", function(player)
		publish(player)
	end)
	OnlineNet.On("HousingEnter", onEnter)
	OnlineNet.On("HousingVisit", onVisit)
	OnlineNet.On("HousingLeave", onLeave)
	OnlineNet.On("HousingBuy", onBuy)
	OnlineNet.On("HousingPlace", onPlace)
	OnlineNet.On("HousingMove", onMove)
	OnlineNet.On("HousingRemove", onRemove)
	OnlineNet.On("HousingTrophy", onTrophy)
	OnlineNet.On("HousingPrivacy", onPrivacy)

	Players.PlayerRemoving:Connect(function(player)
		forget(player)
		busy[player] = nil
		lastEdit[player] = nil
		-- the house goes with its owner: visitors are shown out
		local room = rooms[houseKey(player.UserId)]
		if room then
			for visitor in table.clone(room.Occupants) do
				OnlineNet.Toast(visitor, `{heroName(player)} has left; you step back outside.`, "Info")
				task.spawn(HousingService.Leave, visitor)
			end
		end
	end)

	local clock = 0
	RunService.Heartbeat:Connect(function(dt)
		clock += dt
		if clock < POLL then
			return
		end
		clock = 0
		local ok, err = pcall(poll)
		if not ok then
			warn(`[HousingService] poll failed: {err}`)
		end
	end)

	if OnlineNet.IsStudio then
		registerDebugCommands()
	end
end

return HousingService
