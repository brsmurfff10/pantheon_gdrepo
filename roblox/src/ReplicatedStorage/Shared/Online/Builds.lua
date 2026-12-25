-- Pantheon Online saved builds (roblox/ONLINE.md "Wave 9: Closing the gaps", Stream B). Shared, pure rules: server
-- Online/BuildService stores / swaps them, client TalentsUi / AbilitiesUi draw the BUILDS strip.
--
-- A build is everything build-defining that is per hero and not gear: the class's ability loadout, the runes socketed
-- in those abilities, the class's talent tree and specialization. It remembers the class and the patron it was saved
-- under (a build only loads on its own class; a patron change only drops the signature abilities it no longer allows).
--
-- Saved inside the hero's opaque Talents table (ProfileService already persists it; string keys only):
--   hero.Talents.Builds = { Slots = { ["1".."5"] = Build }, Active = "1".."5"? }
--   Build = { Name, Class, Patron?, Loadout = { [slot] = abilityId }, Sockets = { [abilityId] = { rune | false, rune |
--             false } }, Nodes = { [nodeId] = rank }, Spec?, Saved = os.time() }
--
-- API:
--   Builds.MaxSlots, Builds.NameMax, Builds.UnlockLevels = { [index] = level }
--   Builds.Unlocked(index, level) -> boolean         Builds.SlotCount(level) -> number (unlocked slots)
--   Builds.Key(index) -> "1".."5"                    Builds.CleanName(text) -> string? (trimmed, printable, NameMax)
--   Builds.DefaultName(index) -> "Build 1"

local Builds = {}

Builds.MaxSlots = 5
Builds.NameMax = 20
-- three from the start, a 4th at 40 and a 5th at 60
Builds.UnlockLevels = table.freeze({ 1, 1, 1, 40, 60 })

function Builds.Unlocked(index: any, level: any): boolean
	local need = type(index) == "number" and Builds.UnlockLevels[index]
	return need ~= nil and need ~= false and (tonumber(level) or 1) >= need
end

function Builds.SlotCount(level: any): number
	local n = 0
	for i = 1, Builds.MaxSlots do
		if Builds.Unlocked(i, level) then
			n += 1
		end
	end
	return n
end

function Builds.Key(index: number): string
	return tostring(index)
end

function Builds.DefaultName(index: number): string
	return `Build {index}`
end

-- A name a player typed: trimmed, inner whitespace collapsed, no control characters, at most NameMax characters.
-- nil when nothing is left. (The server also runs it through TextService.)
function Builds.CleanName(text: any): string?
	if type(text) ~= "string" or utf8.len(text) == nil then
		return nil
	end
	local s = string.gsub(text, "%c", " ")
	s = string.gsub(s, "%s+", " ")
	s = string.gsub(s, "^%s+", "")
	s = string.gsub(s, "%s+$", "")
	if s == "" then
		return nil
	end
	if (utf8.len(s) or 0) > Builds.NameMax then
		local cut = utf8.offset(s, Builds.NameMax + 1)
		s = string.sub(s, 1, (cut or (#s + 1)) - 1)
		s = string.gsub(s, "%s+$", "")
	end
	return if s ~= "" then s else nil
end

return table.freeze(Builds)
