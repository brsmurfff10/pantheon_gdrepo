-- Pantheon Online regions (ONLINE.md "Wave 4", stream C): the named, levelled areas inside a zone, MMO style. Pure data
-- helpers shared by the server (WorldService) and the client (RegionBanner, Minimap, MapUi, MobPlates).
--
-- Contract. Each zone data module (Shared/Online/Zones/<Id>.lua) carries
--   Regions = { { Id, Name, Center = Vector3 (zone-local), Radius, Levels = { min, max }, Theme? } }
-- and every camp names its region: Camp.Region = "<regionId>". Theme is a free short string (the mob family, e.g.
-- "Jackals"; RegionBanner shows it as the subtitle). Regions are circles on the ground plane (X/Z; Y ignored).
--
-- API:
--   Regions.ForZone(zoneId) -> { Region }          the zone's regions (frozen, cached), {} if none
--   Regions.Get(zoneId, regionId) -> Region?
--   Regions.RegionAt(zoneId, localPos) -> Region?  the region whose radius holds the point; the smallest one wins on
--                                                  overlap; nil = wilderness, or a town (inside a zone SafeZone)
--   Regions.TownAt(zoneId, localPos) -> SafeZone?  the zone SafeZone (town) holding the point, if any
--   Regions.LevelText(region) -> string            "Level 2-4" (or "Level 8")
--   Regions.Validate(zoneId) -> { string }         problems (unknown camp regions, camps outside their region)
--
-- Region = { Id, Name, Center, Radius, Levels = { min, max }, LevelMin, LevelMax, Theme?, ZoneId }

local Regions = {}

export type Region = {
	Id: string,
	Name: string,
	Center: Vector3,
	Radius: number,
	Levels: { number },
	LevelMin: number,
	LevelMax: number,
	Theme: string?,
	ZoneId: string,
}

local cache: { [string]: { Region } } = {}
local zoneDataCache: { [string]: any } = {}

local function zoneData(zoneId: string): any
	local cached = zoneDataCache[zoneId]
	if cached ~= nil then
		return cached or nil
	end
	local folder = script.Parent:FindFirstChild("Zones")
	local module = folder and folder:FindFirstChild(zoneId)
	local data = false
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then
			data = result
		end
	end
	zoneDataCache[zoneId] = data
	return data or nil
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

function Regions.ForZone(zoneId: string?): { Region }
	if typeof(zoneId) ~= "string" then
		return {}
	end
	local list = cache[zoneId]
	if list then
		return list
	end
	list = {}
	local data = zoneData(zoneId)
	for _, r in (data and data.Regions) or {} do
		if type(r) == "table" and typeof(r.Id) == "string" and typeof(r.Center) == "Vector3" and typeof(r.Radius) == "number" then
			local levels = if type(r.Levels) == "table" then r.Levels else {}
			local lo = tonumber(levels[1]) or 1
			local hi = math.max(tonumber(levels[2]) or lo, lo)
			table.insert(list, table.freeze({
				Id = r.Id,
				Name = if typeof(r.Name) == "string" then r.Name else r.Id,
				Center = flat(r.Center),
				Radius = r.Radius,
				Levels = table.freeze({ lo, hi }),
				LevelMin = lo,
				LevelMax = hi,
				Theme = if typeof(r.Theme) == "string" then r.Theme else nil,
				ZoneId = zoneId,
			}))
		end
	end
	local frozen = table.freeze(list)
	cache[zoneId] = frozen
	return frozen
end

function Regions.Get(zoneId: string?, regionId: string?): Region?
	for _, region in Regions.ForZone(zoneId) do
		if region.Id == regionId then
			return region
		end
	end
	return nil
end

function Regions.TownAt(zoneId: string?, localPos: Vector3): any?
	if typeof(zoneId) ~= "string" or typeof(localPos) ~= "Vector3" then
		return nil
	end
	local data = zoneData(zoneId)
	local p = flat(localPos)
	for _, s in (data and data.SafeZones) or {} do
		if typeof(s.Center) == "Vector3" and (flat(s.Center) - p).Magnitude <= (s.Radius or 0) then
			return s
		end
	end
	return nil
end

function Regions.RegionAt(zoneId: string?, localPos: Vector3): Region?
	if typeof(localPos) ~= "Vector3" then
		return nil
	end
	local list = Regions.ForZone(zoneId)
	if #list == 0 or Regions.TownAt(zoneId, localPos) then
		return nil
	end
	local p = flat(localPos)
	local best: Region? = nil
	for _, region in list do
		if (region.Center - p).Magnitude <= region.Radius and (best == nil or region.Radius < best.Radius) then
			best = region
		end
	end
	return best
end

function Regions.LevelText(region: any): string
	if type(region) ~= "table" then
		return ""
	end
	local lo = region.LevelMin or (region.Levels and region.Levels[1]) or 1
	local hi = region.LevelMax or (region.Levels and region.Levels[2]) or lo
	return if lo == hi then `Level {lo}` else `Level {lo}-{hi}`
end

function Regions.Validate(zoneId: string): { string }
	local problems = {}
	local data = zoneData(zoneId)
	if not data then
		return { `zone {zoneId}: no data module` }
	end
	for _, camp in data.Camps or {} do
		local region = Regions.Get(zoneId, camp.Region)
		if not region then
			table.insert(problems, `camp {camp.Id}: unknown region {tostring(camp.Region)}`)
		else
			if typeof(camp.Center) == "Vector3" and (flat(camp.Center) - region.Center).Magnitude > region.Radius then
				table.insert(problems, `camp {camp.Id}: centre outside region {region.Id}`)
			end
			local lv = camp.Level or {}
			if (lv[1] or 0) < region.LevelMin or (lv[2] or 0) > region.LevelMax then
				table.insert(problems, `camp {camp.Id}: levels {lv[1]}-{lv[2]} outside region {region.Id} {region.LevelMin}-{region.LevelMax}`)
			end
		end
	end
	return problems
end

return table.freeze(Regions)
