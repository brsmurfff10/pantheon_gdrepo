-- Pantheon Online main story mobs (roblox/ONLINE.md "Main Story" / "First 15 minutes"), in the Mobs.Defs format (field
-- reference at the top of Shared/Trials/Mobs.lua), merged into Mobs.Defs like the realm modules beside it. Variants of
-- mobs that already have a body and a kit. Story bosses are raised per hero by Services/Online/StoryService with the
-- level, HealthMult and DamageMult of their Shared/Online/Story.Bosses entry.

local rgb = Color3.fromRGB

return {
	-- The first hour's set piece: an old sand colossus filled with the Unlit, risen at the Dune Fringe (Story.Bosses
	-- unlit_colossus). The Golem Warden's body and swings, inked violet, without its summons or the wardstone phase:
	-- a level-2 hero meets three readable telegraphs (Slam, Basic, the Shockwave rings).
	story_unlit_colossus = {
		VariantOf = "golem_warden",
		Name = "The Unlit Colossus",
		Title = "the Dark Beneath the Sand",
		Color = rgb(150, 110, 255),
		BodyTint = rgb(70, 52, 120),
		BodyTintAmount = 0.72,
		VariantScale = 1.12,
		AttackOrder = { "Shockwave", "Slam", "Basic" },
		Phases = {
			{ Until = 0, Attacks = { "Shockwave", "Slam", "Basic" } },
		},
	},
}
