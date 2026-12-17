-- Prelude for roblox/tools/map/zone_to_json.py: just enough of the Roblox globals for a Shared/Online/Zones module
-- (pure data) to run under the standalone Luau CLI, and a JSON writer. The Python side appends the zone module's
-- source wrapped in a function and a call to __dumpZone(result).
-- Note: Random here is a stand-in LCG, not Roblox's PCG, so a zone's rng-jittered details (patch spots, cliff
-- heights, scatter) land a little differently from the live game; every hand-placed feature is exact.

local V = {}
V.__index = function(t, k)
	if k == "Magnitude" then
		return math.sqrt(t.X * t.X + t.Y * t.Y + t.Z * t.Z)
	elseif k == "Unit" then
		local m = math.sqrt(t.X * t.X + t.Y * t.Y + t.Z * t.Z)
		return Vector3.new(t.X / m, t.Y / m, t.Z / m)
	end
	return nil
end
Vector3 = {}
function Vector3.new(x, y, z)
	return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0, __vec = true }, V)
end
V.__add = function(a, b) return Vector3.new(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
V.__sub = function(a, b) return Vector3.new(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
V.__unm = function(a) return Vector3.new(-a.X, -a.Y, -a.Z) end
V.__mul = function(a, b)
	if type(a) == "number" then a, b = b, a end
	if type(b) == "number" then return Vector3.new(a.X * b, a.Y * b, a.Z * b) end
	return Vector3.new(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
end
V.__div = function(a, b) return Vector3.new(a.X / b, a.Y / b, a.Z / b) end
Vector3.zero = Vector3.new(0, 0, 0)
Vector3.one = Vector3.new(1, 1, 1)
Vector3.xAxis = Vector3.new(1, 0, 0)
Vector3.yAxis = Vector3.new(0, 1, 0)
Vector3.zAxis = Vector3.new(0, 0, 1)

Random = {}
function Random.new(seed)
	local state = (seed or 1) % 2147483648
	local r = {}
	local function nxt()
		state = (state * 1103515245 + 12345) % 2147483648
		return state / 2147483648
	end
	function r:NextNumber(a, b)
		a = a or 0
		b = b or 1
		return a + (b - a) * nxt()
	end
	function r:NextInteger(a, b)
		return math.floor(a + (b - a + 1) * nxt())
	end
	return r
end

Color3 = {}
function Color3.fromRGB(r, g, b) return { __color = true, R = r or 0, G = g or 0, B = b or 0 } end
function Color3.new(r, g, b) return { __color = true, R = (r or 0) * 255, G = (g or 0) * 255, B = (b or 0) * 255 } end
function Color3.fromHex(h)
	h = string.gsub(h, "#", "")
	return { __color = true, R = tonumber(string.sub(h, 1, 2), 16), G = tonumber(string.sub(h, 3, 4), 16), B = tonumber(string.sub(h, 5, 6), 16) }
end

local function num(n)
	if n ~= n or n == math.huge or n == -math.huge then
		return "null"
	end
	if n == math.floor(n) and math.abs(n) < 1e15 then
		return string.format("%d", n)
	end
	return string.format("%.4f", n)
end

local function str(s)
	s = string.gsub(s, '[%c"\\]', function(c)
		if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" elseif c == "\n" then return "\\n" end
		return string.format("\\u%04x", string.byte(c))
	end)
	return '"' .. s .. '"'
end

local function encode(v, out)
	local t = type(v)
	if t == "number" then
		table.insert(out, num(v))
	elseif t == "string" then
		table.insert(out, str(v))
	elseif t == "boolean" then
		table.insert(out, tostring(v))
	elseif t == "table" then
		if rawget(v, "__vec") then
			table.insert(out, "[" .. num(v.X) .. "," .. num(v.Y) .. "," .. num(v.Z) .. "]")
		elseif rawget(v, "__color") then
			table.insert(out, "[" .. num(v.R) .. "," .. num(v.G) .. "," .. num(v.B) .. "]")
		else
			local n = 0
			for _ in v do
				n += 1
			end
			-- an array (keys 1..n, holes written as null) or an object
			local maxIndex = 0
			local isArray = n > 0
			for k in v do
				if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then
					isArray = false
					break
				end
				maxIndex = math.max(maxIndex, k)
			end
			if isArray then
				table.insert(out, "[")
				for i = 1, maxIndex do
					if i > 1 then table.insert(out, ",") end
					if v[i] == nil then table.insert(out, "null") else encode(v[i], out) end
				end
				table.insert(out, "]")
			else
				table.insert(out, "{")
				local keys = {}
				for k in v do
					table.insert(keys, tostring(k))
				end
				table.sort(keys)
				for i, k in keys do
					if i > 1 then table.insert(out, ",") end
					table.insert(out, str(k))
					table.insert(out, ":")
					local value = v[k]
					if value == nil then value = v[tonumber(k)] end
					encode(value, out)
				end
				table.insert(out, "}")
			end
		end
	else
		table.insert(out, "null")
	end
end

function __dumpZone(zone)
	local out = {}
	encode(zone, out)
	print(table.concat(out))
end
