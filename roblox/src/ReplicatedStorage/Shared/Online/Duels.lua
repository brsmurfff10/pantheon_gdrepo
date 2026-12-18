--!strict
-- Pantheon Online duels and the Coliseum (ONLINE.md "Duels, Coliseum, photo mode and the Season Pass"): the numbers
-- shared by the server's Online/DuelService and the client's Online/DuelUi. Pure data.
--
-- A duel: one world player challenges another (Social panel DUEL button, /duel <name>), the other accepts, a ring
-- appears between them, 3-2-1, fight. The first to drop to 1 HP loses (nobody dies: a CombatService LethalGuard
-- keeps them at 1), as does leaving the ring for OutsideGrace seconds, leaving the world or the game. A draw at
-- TimeLimit goes to the higher health fraction. Everyone in the zone sees the ring; nearby players can WATCH.

local Duels = {}

Duels.ChallengeRange = 60 -- studs: how close the challenged hero must be
Duels.InviteTimeout = 20 -- s a challenge stays open
Duels.ChallengeCooldown = 4 -- s between two challenges from one player
Duels.Radius = 22 -- studs: the ring
Duels.StartOffset = 11 -- studs from the centre each duelist is placed at
Duels.Countdown = 3 -- s of 3-2-1 before the fight
Duels.TimeLimit = 120 -- s
Duels.OutsideGrace = 3 -- s a duelist may stand outside the ring before forfeiting
Duels.ResultTime = 4 -- s the result stays on the ring before it is removed
Duels.DamageScale = 1 -- multiplier on duel hits (balance later)
Duels.WatchRange = 110 -- studs: nearby players get a WATCH chip

-- The Coliseum (NPC "Coliseum" in Helios' Rest): queues the hero into the ranked arena (MatchService) and brings
-- them back to where they stood afterwards.
Duels.ColiseumNpc = "Coliseum"
Duels.ColiseumRange = 22

return table.freeze(Duels)
