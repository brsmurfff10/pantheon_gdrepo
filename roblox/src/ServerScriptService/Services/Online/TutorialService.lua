-- Pantheon Online tutorial tips, the server half (roblox/ONLINE.md "Wave 9: Closing the gaps", stream D): which of
-- Controllers/Online/TutorialCards' one-time hint cards this hero has already seen. The client decides when a card
-- is due (it watches the events and attributes); this only remembers, per hero, that it was shown.
--
-- Data: Hero.Endgame.Intro.Tips = { [tipId] = true } (Hero.Endgame is opaque to ProfileService and saved as is;
-- BossIntroService keeps Intro.Bosses beside it). A hero who never had the table gets it on first use; a veteran
-- (level >= VETERAN) starts with every tip below its level marked seen, so an existing player isn't buried in cards
-- for things they already know.
--
-- OnlineAction: ("TipsGet") -> "Tips" { Seen = { [tipId] = true } }   ("TipSeen", tipId) (validated against TIPS)
-- OnlineEvent:  "Tips" { Seen } (on request, and after a hero is chosen: the "ActiveChanged" signal when there)
-- API: TutorialService.Start() (idempotent; Telemetry.Start also starts it), TutorialService.Tips -> { [tipId] = level }

local Players = game:GetService("Players")

local OnlineNet = require(script.Parent.OnlineNet)
local EndgameData = require(script.Parent.EndgameData)

local getProfile = OnlineNet.Lazy("Online/ProfileService")

local TutorialService = {}

-- tip id -> the hero level it belongs to (for the veteran pre-mark). Must match TutorialCards' ids.
local TIPS: { [string]: number } = {
	potion = 1,
	inventory = 1,
	map = 1,
	talents = 2,
	abilities = 3,
	mount = 4,
	finder = 10,
	patron = 25,
}
TutorialService.Tips = TIPS

local VETERAN = 6

local started = false

local function levelOf(player: Player): number
	local hero = EndgameData.Hero(player)
	return if hero and type(hero.Level) == "number" then hero.Level else 1
end

local function tipsOf(player: Player): { [string]: boolean }?
	local endgame = EndgameData.Get(player)
	if not endgame then
		return nil
	end
	local intro = if type(endgame.Intro) == "table" then endgame.Intro else {}
	endgame.Intro = intro
	local fresh = type(intro.Tips) ~= "table"
	local tips = {}
	if not fresh then
		for id, on in intro.Tips do
			if type(id) == "string" and TIPS[id] and on == true then
				tips[id] = true
			end
		end
	else
		local level = levelOf(player)
		if level >= VETERAN then
			for id, tipLevel in TIPS do
				if tipLevel < level then
					tips[id] = true
				end
			end
		end
		EndgameData.Dirty(player)
	end
	intro.Tips = tips
	return tips
end

local function send(player: Player)
	local tips = tipsOf(player)
	if tips then
		OnlineNet.Fire(player, "Tips", { Seen = table.clone(tips) })
	end
end

function TutorialService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.On("TipsGet", function(player: Player)
		send(player)
	end)
	OnlineNet.On("TipSeen", function(player: Player, tipId: any)
		if type(tipId) ~= "string" or not TIPS[tipId] then
			return
		end
		local tips = tipsOf(player)
		if tips and not tips[tipId] then
			tips[tipId] = true
			EndgameData.Dirty(player)
		end
	end)
	-- a hero chosen (or switched): its own set
	local profile = getProfile()
	local signal = profile and profile.ActiveChanged
	if signal and type(signal.Connect) == "function" then
		signal:Connect(function(player: any)
			if typeof(player) == "Instance" and player:IsA("Player") and player.Parent == Players then
				task.defer(send, player)
			end
		end)
	end
end

return TutorialService
