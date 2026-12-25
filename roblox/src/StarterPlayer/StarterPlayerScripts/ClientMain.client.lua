--!strict
-- Client entry point: starts presentation and input controllers.

local StarterGui = game:GetService("StarterGui")
local RunService = game:GetService("RunService")

local Controllers = script.Parent:WaitForChild("Controllers")
local MovementController = require(Controllers:WaitForChild("MovementController"))
local AimController = require(Controllers:WaitForChild("AimController"))
local CameraController = require(Controllers:WaitForChild("CameraController"))
local DashController = require(Controllers:WaitForChild("DashController"))
local AbilityController = require(Controllers:WaitForChild("AbilityController"))
local EffectsController = require(Controllers:WaitForChild("EffectsController"))
local HealthBarController = require(Controllers:WaitForChild("HealthBarController"))
local HudController = require(Controllers:WaitForChild("HudController"))
local MatchController = require(Controllers:WaitForChild("MatchController"))
local LobbyController = require(Controllers:WaitForChild("LobbyController"))
local MatchHudController = require(Controllers:WaitForChild("MatchHudController"))
local MenuController = require(Controllers:WaitForChild("MenuController"))
local MainMenuController = require(Controllers:WaitForChild("MainMenuController"))
local Scoreboard = require(Controllers:WaitForChild("Scoreboard"))
local SpectateController = require(Controllers:WaitForChild("SpectateController"))
local ArenaEventController = require(Controllers:WaitForChild("ArenaEventController"))

-- Abilities use a custom HUD, never the default backpack.
StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)

-- Match state first: its remote listener must exist before the screens that read it.
MatchController.Start()
MovementController.Start()
AimController.Start()
do -- wave 4: saved graphics / audio prefs apply before the camera and lighting start
	local ok, err = pcall(function()
		require(Controllers:WaitForChild("GraphicsSettings")).Start()
	end)
	if not ok then
		warn(`[ClientMain] GraphicsSettings failed: {err}`)
	end
end
CameraController.Start()
DashController.Start()
AbilityController.Start()
EffectsController.Start()
require(Controllers:WaitForChild("AbilityPreview")).Start() -- the caster's own impact-area previews
-- Champions' Blender toon bodies in place of the avatars (when their meshes are imported)
require(Controllers:WaitForChild("ToonBody")).Start()
require(Controllers:WaitForChild("HeroAnimator")).Start()
require(Controllers:WaitForChild("HighlightController")).Start() -- the hero readability rim (polish step 6)
HealthBarController.Start()
HudController.Start()
LobbyController.Start()
MatchHudController.Start()
MenuController.Start()
-- VS AI: the hold-Tab scoreboard, spectating, and the centre orb / storm look (after EffectsController,
-- whose Start sets up the ToonFx folder ArenaEventController draws bursts into).
Scoreboard.Start()
SpectateController.Start()
ArenaEventController.Start()

-- Trials (co-op roguelite): its screens, the mob bodies and the floor telegraphs. Each module is built
-- separately and optional, so a missing or broken one only warns (once) and never stops the client.
local trialsFolder: Instance? = nil
local trialsLooked = false
local function startTrials(name: string)
	if not trialsLooked then
		trialsLooked = true
		trialsFolder = Controllers:FindFirstChild("Trials") or Controllers:WaitForChild("Trials", 5)
	end
	local module = trialsFolder and (trialsFolder:FindFirstChild(name) or trialsFolder:WaitForChild(name, 3))
	if not module or not module:IsA("ModuleScript") then
		warn(string.format("[Trials] Controllers.Trials.%s not found; skipped", name))
		return
	end
	local ok, result = pcall(require, module)
	if not ok or type(result) ~= "table" or type((result :: any).Start) ~= "function" then
		warn(string.format("[Trials] Controllers.Trials.%s failed to load: %s", name, tostring(if ok then "no Start()" else result)))
		return
	end
	local started, err = pcall((result :: any).Start)
	if not started then
		warn(string.format("[Trials] Controllers.Trials.%s.Start failed: %s", name, tostring(err)))
	end
end
-- Before the main menu, whose TRIALS card opens its party screen.
startTrials("TrialsController")
task.spawn(function()
	startTrials("MobBody")
	startTrials("TelegraphController")
	startTrials("CombatFeelController")
	startTrials("TutorialController")
	startTrials("DownedController")
	startTrials("BoonFx")
	startTrials("MobRoleFx") -- pack roles + boss mechanics tells (ONLINE.md "Deeper combat")
	startTrials("DungeonController")
end)

-- Pantheon Online (ONLINE.md): world UI, loot, click-to-move. Optional and pcall'd like Trials.
local onlineFolder: Instance? = Controllers:FindFirstChild("Online")
local function startOnline(name: string)
	local module = onlineFolder and onlineFolder:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		return
	end
	local ok, result = pcall(require, module)
	if not ok or type(result) ~= "table" or type((result :: any).Start) ~= "function" then
		warn(string.format("[Online] Controllers.Online.%s failed to load: %s", name, tostring(if ok then "no Start()" else result)))
		return
	end
	local started, err = pcall((result :: any).Start)
	if not started then
		warn(string.format("[Online] Controllers.Online.%s.Start failed: %s", name, tostring(err)))
	end
end
-- OnlineClient first (the others read state through it); before the main menu, whose ADVENTURE card opens
-- HeroSetup (wave 2; CharacterSelect is the wave-1 screen and is skipped once it's removed). Missing modules are skipped.
for _, name in { "OnlineClient", "EmoteUi", "IconKit", "WorldHud", "ItemTooltip", "InventoryUi", "LootController", "HeroSetup", "CharacterSelect", "AbilitiesUi", "MapUi", "Minimap", "DialogUi", "QuestUi", "VendorUi", "DungeonPrompt", "WorldEventUi", "SecretsUi", "WorldBossUi","CosmeticFx", "ShopUi", "Nameplates", "SocialUi", "TradeUi", "MountController", "JournalUi", "ClickToMove", "WorldLighting", "Weather", "AmbientLife", "Occluder", "MobPlates", "EliteFx", "RegionBanner", "Environment", "DecorDetail", "PortalUi", "ClassResourceUi", "RiftUi", "TalentsUi", "ClassAbilityFx", "GuildUi", "HousingUi", "ProfessionsUi", "FishingUi", "GatheringUi", "Townsfolk" } do
	startOnline(name)
end
-- Combat feel moments: kill cam, crit punch, multi-kill banner (ONLINE.md "Combat feel and telegraphs")
startOnline("CombatFeelOnline")
-- The Forge (Forgemaster's reroll / temper / craft / wardrobe window) and the LEGENDARY! drop moment (ONLINE.md "Section 3")
startOnline("CraftUi")
startOnline("RecallFx")
startOnline("WaypointFx")
startOnline("LootMoment")
-- Duels + the Coliseum, photo mode, the Season Pass (ONLINE.md "Duels, Coliseum, photo mode and the Season Pass")
startOnline("DuelUi")
startOnline("PhotoMode")
startOnline("BattlePassUi")
-- Patron gods (window, HUD chip, Champion Form bursts) and the look's glow (ONLINE.md "Patrons" / "Look")
startOnline("PatronUi")
startOnline("PatronFx")
-- Group content: the Dungeon Finder (queue, ready check), raid frames / boss bar / timers / vendor, raid effects
-- (ONLINE.md "Dungeon Finder" / "Raids")
startOnline("FinderUi")
startOnline("RaidUi")
startOnline("RaidFx")
-- The Agora Exchange: the player market window and the HUD mailbox chip (ONLINE.md "The Agora Exchange")
startOnline("ExchangeUi")
-- Wave 9: the HALL OF CHAMPIONS leaderboards window (RiftUi.Start also starts it; idempotent)
startOnline("LeaderboardUi")
-- the main story campaign (ONLINE.md "Main Story"): cutscenes, boss intros, the chapter fanfare and the STORY tab
startOnline("Cutscene")
startOnline("TutorialCards") -- wave 9: one-time hint cards (Cutscene.Start also starts it; idempotent)
startOnline("StoryUi")
-- Mounts and companions (ONLINE.md "Mounts and Companions"): companion rendering + follow AI, the Stable window
startOnline("PetController")
startOnline("StableUi")
startOnline("FactionUi") -- the Faction War: pledge screen, War window, quartermaster (ONLINE.md "Factions")
startOnline("WarHud") -- the Sundered Fields HUD: shrines, score, kill feed, scoreboard (ONLINE.md "The Sundered Fields")
-- Launch readiness (ONLINE.md): the touch HUD (window buttons, USE / LOOT / MOUNT / POTION) and gamepad controls
startOnline("TouchHud")
startOnline("GamepadControls")

-- Touch controls for phones/tablets (Studio: workspace attribute DebugMobileControls)
do
	local module = Controllers:FindFirstChild("MobileControls")
	if module then
		local ok, err = pcall(function()
			(require(module) :: any).Start()
		end)
		if not ok then
			warn("[MobileControls] " .. tostring(err))
		end
	end
end

-- Sound: optional (no asset ids until the audio is uploaded); a failure must never stop the client.
local soundOk, soundErr = pcall(function()
	require(Controllers:WaitForChild("SoundController")).Start()
end)
if not soundOk then
	warn("[SoundController] " .. tostring(soundErr))
end

-- Last: it drives the lobby screen, menu button and camera started above.
MainMenuController.Start()

-- Studio-only effect test keys (F1-F4), behind Config.Debug.VfxBench; never runs in a live server.
local Config = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Config"))
if RunService:IsStudio() and Config.Debug.VfxBench then
	require(Controllers:WaitForChild("VfxBench")).Start()
end
