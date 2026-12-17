--!strict
-- Pantheon Online emotes (ONLINE.md "Wave 3", stream A). Shared by EmoteService (validates ids, clears the
-- attribute after Duration), EmoteUi (the B wheel, /wave chat commands) and HeroAnimator (plays them).
--
-- Contract: OnlineAction ("Emote", id) with id one of Emotes.Order, or "" to stop. The server sets the player
-- attribute `Emote` (id; nil when none) and clears it after the emote's Duration. Every client animates it.
--   Emotes.Defs[id] = { Label, Glyph, Duration (s), Loops (keeps going until Duration or the hero moves) }
--   Emotes.Order    wheel order (clockwise from the top)
--   Emotes.Valid(id) -> boolean

local Emotes = {}

Emotes.Defs = table.freeze({
	wave = table.freeze({ Label = "Wave", Glyph = "✋", Duration = 3 }),
	dance = table.freeze({ Label = "Dance", Glyph = "♫", Duration = 10, Loops = true }),
	cheer = table.freeze({ Label = "Cheer", Glyph = "★", Duration = 3 }),
	bow = table.freeze({ Label = "Bow", Glyph = "▼", Duration = 2.6 }),
	sit = table.freeze({ Label = "Sit", Glyph = "▬", Duration = 60, Loops = true }),
	laugh = table.freeze({ Label = "Laugh", Glyph = "☺", Duration = 3 }),
	point = table.freeze({ Label = "Point", Glyph = "►", Duration = 2.6 }),
})

Emotes.Order = table.freeze({ "wave", "dance", "cheer", "bow", "sit", "laugh", "point" })

-- Seconds between two emotes from one player (server rate limit).
Emotes.Cooldown = 0.8

function Emotes.Valid(id: any): boolean
	return type(id) == "string" and (Emotes.Defs :: any)[id] ~= nil
end

return table.freeze(Emotes)
