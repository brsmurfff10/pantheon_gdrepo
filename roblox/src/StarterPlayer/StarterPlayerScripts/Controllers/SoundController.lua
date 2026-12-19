-- Sound (client): one-shot sounds by name from Shared/Sounds (2D or positional), music and ambience beds
-- crossfaded by game state, and the hooks that make the game audible without editing other systems:
--   * every GuiButton in PlayerGui gets hover / click sounds (DescendantAdded); a button, or any ancestor,
--     with the attribute NoUiSound = true is skipped (touch ability buttons, for instance);
--   * CombatEvent: hits, big hits, kills, hurt, heals, shield absorbs, deaths, ability casts (AbilityFired ->
--     Sounds.CastFor), mob hurt / death voices;
--   * TrialEvent: mob attacks (MobFx, timed to the hit), boss roars, rewards, obols, room clear, doors, Aspect
--     picks, purchases, downed / revived, victory / defeat; RunState also drives the music.
-- Music: menu / lobby -> music_menu; a Trials room while fighting -> music_room (music_boss in the boss room),
-- with amb_dungeon under the whole run; a VS AI match -> music_room. Entries without an uploaded Id are silent
-- (music_boss falls back to music_room), so this is safe to ship before the upload.
--
-- SoundGroups (SoundService): Music, Ambience, SFX, UI. Volumes come from player attributes Volume_Master,
-- Volume_Music, Volume_Ambience, Volume_SFX, Volume_UI (0..1, default 1), so a settings screen only has to set
-- those attributes. Sounds come from small pools (2D and positional voices) and are throttled per name
-- (Gap / Max in the registry). Positional sounds are heard from a listener just above your character, turned
-- like the camera, so left/right panning matches the top-down screen.
--
-- API: SoundController.Play(name, at?: Vector3 | Instance, options?: { Volume?, Speed? }) -> Sound?
--      SoundController.PlayCast(abilityId, caster?)  SoundController.SetMusic(name?) (forces a track; nil = auto)
--      SoundController.SetLayer(layer, name?)  an extra crossfaded ambience layer ("Weather", "Night"; nil = silence)
--      SoundController.SetVolume(group, v) / GetVolume(group)  group "Master" | "Music" | "Ambience" | "SFX" | "UI"
-- Settings window attributes (Controllers/GraphicsSettings sets them): Audio_MuteUnfocused (silence while the window is
-- unfocused), Audio_CombatMusic = false (no battle music in the world).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ContentProvider = game:GetService("ContentProvider")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Sounds = require(Shared:WaitForChild("Sounds"))

local SoundController = {}

local player = Players.LocalPlayer

local POOL_2D = 20
local POOL_3D = 32
local ROLLOFF_MIN = 30 -- studs from the listener at full volume (most of the screen)
local ROLLOFF_MAX = 170
local LISTENER_HEIGHT = 16 -- studs above the character
local CROSSFADE = 1.6 -- s
local MOOD_POLL = 0.5 -- s
local GROUP_BASE = { Music = 0.8, Ambience = 0.7, SFX = 1, UI = 0.8 }

-- ------------------------------------------------------------------ groups and pools

local groups: { [string]: SoundGroup } = {}

local function group(name: string?): SoundGroup
	return groups[name or "SFX"] or groups.SFX
end

local function settingVolume(attribute: string): number
	local value = player:GetAttribute(attribute)
	return if typeof(value) == "number" then math.clamp(value, 0, 1) else 1
end

-- Studio-only silent playtests: a DevMute attribute on SoundService (set in Edit mode before pressing Play)
-- mutes every sound in the session. Ignored outside Studio, so a stray attribute never mutes the live game.
local function devMuted(): boolean
	return game:GetService("RunService"):IsStudio() and SoundService:GetAttribute("DevMute") == true
end

local function silenceAll()
	local muteGroup = Instance.new("SoundGroup")
	muteGroup.Name = "DevMute"
	muteGroup.Volume = 0
	muteGroup.Parent = SoundService
	local function silence(instance: Instance)
		if instance:IsA("Sound") then
			instance.SoundGroup = muteGroup
			instance:GetPropertyChangedSignal("SoundGroup"):Connect(function()
				if instance.SoundGroup ~= muteGroup then
					instance.SoundGroup = muteGroup
				end
			end)
		end
	end
	for _, root in { workspace, SoundService, game:GetService("ReplicatedStorage"), game:GetService("Players") } do
		for _, instance in root:GetDescendants() do
			pcall(silence, instance)
		end
	end
	game.DescendantAdded:Connect(function(instance)
		pcall(silence, instance)
	end)
end

-- Settings window (wave 4): "Audio_MuteUnfocused" = true silences everything while the game window is unfocused.
local windowFocused = true

local function applyVolumes()
	local unfocusedMute = not windowFocused and player:GetAttribute("Audio_MuteUnfocused") == true
	local master = if devMuted() or unfocusedMute then 0 else settingVolume("Volume_Master")
	for name, soundGroup in groups do
		soundGroup.Volume = (GROUP_BASE[name] or 1) * settingVolume("Volume_" .. name) * master
	end
end

local function buildGroups()
	for name in GROUP_BASE do
		local existing = SoundService:FindFirstChild(name)
		if existing and existing:IsA("SoundGroup") then
			groups[name] = existing
		else
			local soundGroup = Instance.new("SoundGroup")
			soundGroup.Name = name
			soundGroup.Parent = SoundService
			groups[name] = soundGroup
		end
	end
	applyVolumes()
	for name in GROUP_BASE do
		player:GetAttributeChangedSignal("Volume_" .. name):Connect(applyVolumes)
	end
	player:GetAttributeChangedSignal("Volume_Master"):Connect(applyVolumes)
	player:GetAttributeChangedSignal("Audio_MuteUnfocused"):Connect(applyVolumes)
	UserInputService.WindowFocusReleased:Connect(function()
		windowFocused = false
		applyVolumes()
	end)
	UserInputService.WindowFocused:Connect(function()
		windowFocused = true
		applyVolumes()
	end)
end

-- Volume API (the settings window): group "Master" | "Music" | "Ambience" | "SFX" | "UI", v 0..1. Stored as the local
-- player attribute Volume_<group> (the same attributes applyVolumes reads).
function SoundController.SetVolume(groupName: string, v: number)
	if groupName ~= "Master" and GROUP_BASE[groupName] == nil then
		return
	end
	player:SetAttribute("Volume_" .. groupName, math.clamp(tonumber(v) or 1, 0, 1))
end

function SoundController.GetVolume(groupName: string): number
	return settingVolume("Volume_" .. groupName)
end

type Voice = { Sound: Sound, Attachment: Attachment?, Name: string?, BusyUntil: number, StartedAt: number }
local voices2D: { Voice } = {}
local voices3D: { Voice } = {}
local folder2D: Folder

local function newVoice(positional: boolean): Voice
	local sound = Instance.new("Sound")
	sound.Name = "Voice"
	local attachment: Attachment? = nil
	if positional then
		local a = Instance.new("Attachment")
		a.Name = "SoundVoice"
		a.Parent = workspace.Terrain
		sound.RollOffMode = Enum.RollOffMode.InverseTapered
		sound.RollOffMinDistance = ROLLOFF_MIN
		sound.RollOffMaxDistance = ROLLOFF_MAX
		sound.Parent = a
		attachment = a
	else
		sound.Parent = folder2D
	end
	return { Sound = sound, Attachment = attachment, Name = nil, BusyUntil = 0, StartedAt = 0 }
end

local function acquire(list: { Voice }, size: number, positional: boolean): Voice
	local now = os.clock()
	local oldest: Voice? = nil
	for _, voice in list do
		if voice.BusyUntil <= now then
			return voice
		end
		if not oldest or voice.StartedAt < oldest.StartedAt then
			oldest = voice
		end
	end
	if #list < size then
		local voice = newVoice(positional)
		table.insert(list, voice)
		return voice
	end
	local stolen = oldest :: Voice
	stolen.Sound:Stop()
	return stolen
end

local lastPlayed: { [string]: number } = {}

local function playingCount(name: string): number
	local now = os.clock()
	local count = 0
	for _, list in { voices2D, voices3D } do
		for _, voice in list do
			if voice.Name == name and voice.BusyUntil > now then
				count += 1
			end
		end
	end
	return count
end

local function positionOf(at: any): Vector3?
	if typeof(at) == "Vector3" then
		return at
	elseif typeof(at) == "Instance" then
		if at:IsA("BasePart") then
			return at.Position
		elseif at:IsA("Attachment") then
			return at.WorldPosition
		elseif at:IsA("Model") then
			local root = at.PrimaryPart or at:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") then
				return root.Position
			end
			local ok, pivot = pcall(at.GetPivot, at)
			return if ok then pivot.Position else nil
		end
	end
	return nil
end

-- Plays a registry sound. `at`: nil = 2D; a Vector3 or an Instance = positional (its position now).
-- Returns the Sound playing, or nil (no Id yet, throttled, or unknown name).
function SoundController.Play(name: string, at: any?, options: { Volume: number?, Speed: number? }?): Sound?
	local entry = Sounds.Resolve(name)
	if not entry then
		return nil
	end
	local now = os.clock()
	local gap = entry.Gap or 0.04
	if lastPlayed[name] and now - lastPlayed[name] < gap then
		return nil
	end
	if playingCount(name) >= (entry.Max or 4) then
		return nil
	end
	local position: Vector3? = nil
	if at ~= nil then
		position = positionOf(at)
		if not position then
			return nil
		end
	end
	lastPlayed[name] = now
	local voice = if position then acquire(voices3D, POOL_3D, true) else acquire(voices2D, POOL_2D, false)
	local sound = voice.Sound
	if voice.Attachment and position then
		voice.Attachment.WorldPosition = position
	end
	if sound.SoundId ~= entry.Id then
		sound.SoundId = entry.Id
	end
	local variance = entry.Pitch or 0
	local speed = (entry.Speed or 1) * (1 + (math.random() * 2 - 1) * variance) * ((options and options.Speed) or 1)
	sound.PlaybackSpeed = math.clamp(speed, 0.2, 3)
	sound.Volume = math.clamp((entry.Volume or 0.5) * ((options and options.Volume) or 1), 0, 3)
	sound.Looped = false
	sound.SoundGroup = group(entry.Group)
	sound.TimePosition = 0
	local length = if sound.TimeLength > 0 then sound.TimeLength else 3
	voice.Name = name
	voice.StartedAt = now
	voice.BusyUntil = now + length / sound.PlaybackSpeed + 0.05
	sound:Play()
	return sound
end

-- ------------------------------------------------------------------ music

type Channel = { Sound: Sound?, Name: string?, Id: string?, Entry: any?, Token: number? }
local channels: { [string]: Channel } = { Music = {}, Ambience = {} }
local forcedMusic: string? = nil
local forced = false

local loopBed: (channel: Channel, token: number) -> ()

local function fadeOut(sound: Sound)
	local tween = TweenService:Create(sound, TweenInfo.new(CROSSFADE, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), { Volume = 0 })
	tween.Completed:Connect(function()
		sound:Destroy()
	end)
	tween:Play()
end

-- Hand looping for a bed whose file fades in and out (entry LoopStart / LoopEnd / LoopFade): LoopFade seconds before
-- LoopEnd a second copy starts at LoopStart and the two crossfade (equal power), so neither the file's fade-out nor its
-- fade-in is ever heard; then the copy becomes the channel's sound and the cycle repeats. Ends when the channel
-- changes (its Token moves on).
loopBed = function(channel: Channel, token: number)
	local entry = channel.Entry
	if not entry then
		return
	end
	local fade = math.max(tonumber(entry.LoopFade) or 2, 0.2)
	local loopStart = tonumber(entry.LoopStart) or 0
	local loopEnd = tonumber(entry.LoopEnd) :: number
	local volume = entry.Volume or 0.35
	while channel.Token == token do
		local current = channel.Sound
		if not current or not current.Parent then
			return
		end
		if current.IsPlaying and current.TimePosition >= loopEnd - fade then
			local nextSound = current:Clone()
			nextSound.Volume = 0
			nextSound.TimePosition = loopStart
			nextSound.Parent = current.Parent
			nextSound:Play()
			channel.Sound = nextSound
			local old = current
			local began = os.clock()
			local oldVolume = old.Volume
			while channel.Token == token do
				local u = math.clamp((os.clock() - began) / fade, 0, 1)
				-- equal power: the summed loudness holds through the cut
				old.Volume = oldVolume * math.cos(u * math.pi / 2)
				nextSound.Volume = volume * math.sin(u * math.pi / 2)
				if u >= 1 then
					break
				end
				task.wait()
			end
			if channel.Token == token then
				old:Destroy()
			else
				fadeOut(old) -- the channel moved on mid-crossfade: let the old pass fade too
			end
		end
		task.wait(0.05)
	end
end

-- Crossfades a channel ("Music" / "Ambience") to the registry entry `name` (nil = silence).
local function setChannel(channelName: string, name: string?)
	local channel = channels[channelName]
	local entry = if name then Sounds.Resolve(name) else nil
	local id = entry and entry.Id
	if channel.Id == id then
		return
	end
	if channel.Sound then
		fadeOut(channel.Sound)
		channel.Sound = nil
	end
	channel.Token = (channel.Token or 0) + 1
	channel.Entry = nil
	channel.Id = id
	channel.Name = name
	if not entry then
		return
	end
	local sound = Instance.new("Sound")
	sound.Name = channelName .. "_" .. tostring(name)
	sound.SoundId = entry.Id
	-- a bed with a loop window (its file fades in / out) is looped by hand: see loopBed
	sound.Looped = entry.LoopEnd == nil
	sound.Volume = 0
	sound.SoundGroup = group(entry.Group or channelName)
	sound.Parent = folder2D
	sound:Play()
	TweenService:Create(sound, TweenInfo.new(CROSSFADE, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), { Volume = entry.Volume or 0.35 }):Play()
	channel.Sound = sound
	channel.Entry = entry
	channel.Token = (channel.Token or 0) + 1
	if entry.LoopEnd then
		task.spawn(loopBed, channel, channel.Token)
	end
end

-- Extra ambience layers that play over the Ambience bed (Controllers/Online/Weather: "Weather" for a weather state's
-- bed, "Night" for the zone's night bed). Crossfades like the beds; nil = silence. Entries play in their own Group
-- (Ambience), so the ambience volume setting covers them.
function SoundController.SetLayer(layer: string, name: string?)
	if layer == "Music" or layer == "Ambience" then
		return
	end
	if not folder2D then
		return
	end
	if not channels[layer] then
		channels[layer] = {}
	end
	setChannel(layer, name)
end

-- Forces a music track (nil hands the music back to the automatic choice).
function SoundController.SetMusic(name: string?)
	forced = name ~= nil
	forcedMusic = name
	if forced then
		setChannel("Music", name)
	end
end

-- Trials run view (the latest RunState for this client; nil outside a run).
local runView: { [string]: any }? = nil

local function lazyRequire(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		local trials = script.Parent:FindFirstChild("Trials")
		module = trials and trials:FindFirstChild(name)
	end
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then
			return result
		end
	end
	return nil
end

local matchController: any = nil
local function inVsMatch(): boolean
	matchController = matchController or lazyRequire("MatchController")
	if not matchController then
		return false
	end
	local ok, result = pcall(function()
		return (type(matchController.InVsMatch) == "function" and matchController.InVsMatch())
			or (type(matchController.IsInMatch) == "function" and matchController.IsInMatch())
	end)
	return ok and result == true
end

local function updateMood()
	local music: string? = "music_menu"
	local ambience: string? = nil
	local view = runView
	if player:GetAttribute("InWorld") == true and not (view and view.Phase ~= "Ended") then
		-- Pantheon Online: never the menu track in the world. World tracks are per zone (music_world_<Zone>, falling
		-- back to music_world, then silence while no id is uploaded); combat music when the hero is fighting.
		local zone = player:GetAttribute("OnlineZone")
		-- "Audio_CombatMusic" = false (settings window) keeps the zone's theme through fights
		music = if player:GetAttribute("InCombat") == true and player:GetAttribute("Audio_CombatMusic") ~= false then "music_world_combat"
			elseif typeof(zone) == "string" then "music_world_" .. zone
			else "music_world"
		ambience = if typeof(zone) == "string" then "amb_world_" .. zone else "amb_world"
	elseif view and view.Phase ~= "Ended" then
		ambience = "amb_dungeon"
		if view.Phase == "Fighting" then
			music = if view.RoomKind == "Boss" then "music_boss" else "music_room"
		else
			music = nil
		end
	elseif inVsMatch() then
		music = "music_room"
	end
	if not forced then
		setChannel("Music", music)
	else
		setChannel("Music", forcedMusic)
	end
	setChannel("Ambience", ambience)
end

-- ------------------------------------------------------------------ helpers for hooks

local function isMob(model: any): boolean
	return typeof(model) == "Instance" and (model:GetAttribute("IsMob") == true or model:GetAttribute("TeamId") == "Mobs")
end

local function isOwn(source: any): boolean
	if typeof(source) ~= "Instance" then
		return false
	end
	local character = player.Character
	if character and source == character then
		return true
	end
	local owner = source:GetAttribute("SummonOwner")
	return owner ~= nil and (owner == player.Name or (character ~= nil and owner == character.Name))
end

local function mobIds(model: Instance): (string?, string?)
	local mobId = model:GetAttribute("MobId")
	local bodyOf = model:GetAttribute("BodyOf")
	return if typeof(mobId) == "string" then mobId else nil, if typeof(bodyOf) == "string" then bodyOf else nil
end

local mobsData: any = nil
local mobsLooked = false
local function attackKind(mobId: string?, bodyOf: string?, attack: any): string?
	if not mobsLooked then
		mobsLooked = true
		local trials = Shared:FindFirstChild("Trials")
		local module = trials and trials:FindFirstChild("Mobs")
		if module and module:IsA("ModuleScript") then
			local ok, result = pcall(require, module)
			mobsData = if ok then result else nil
		end
	end
	local defs = mobsData and mobsData.Defs
	if type(defs) ~= "table" or typeof(attack) ~= "string" then
		return nil
	end
	for _, id in { mobId, bodyOf } do
		local def = id and defs[id]
		local attacks = def and def.Attacks
		local spec = attacks and attacks[attack]
		if spec and typeof(spec.Kind) == "string" then
			return spec.Kind
		end
	end
	return nil
end

-- The cast sound for an ability, at the caster (quieter for everyone else's casts).
function SoundController.PlayCast(abilityId: string, caster: Instance?)
	local championId = caster and caster:GetAttribute("ChampionId")
	local name = Sounds.CastFor(abilityId, if typeof(championId) == "string" then championId else nil)
	if name then
		SoundController.Play(name, caster, { Volume = if isOwn(caster) then 1 else 0.6 })
	end
end

-- ------------------------------------------------------------------ combat hooks

local combat = {}

-- Voice limiting for combat one-shots (polish step 8): an AoE that hits twenty mobs fires twenty Damage events in one
-- frame. Per-name Gap / Max already keep one name from stacking; this caps all combat sounds together. Within
-- BURST_WINDOW at most BURST_MAX combat sounds start (hurt voices of every mob kind share HURT_MAX of those), and each
-- one in a burst plays a little quieter than the last, so a pack wipe is one solid crunch, not a wall of noise.
local BURST_WINDOW = 0.12
local BURST_MAX = 5
local HURT_MAX = 2
local burst: { { At: number, Hurt: boolean } } = {}
local function combatPlay(name: string?, at: any?, options: { Volume: number?, Speed: number? }?, hurt: boolean?): Sound?
	if not name then
		return nil
	end
	local now = os.clock()
	for i = #burst, 1, -1 do
		if now - burst[i].At > BURST_WINDOW then
			table.remove(burst, i)
		end
	end
	local hurtCount = 0
	for _, e in burst do
		if e.Hurt then
			hurtCount += 1
		end
	end
	if #burst >= BURST_MAX or (hurt and hurtCount >= HURT_MAX) then
		return nil
	end
	local duck = 1 / math.sqrt(1 + #burst * 0.45)
	local volume = ((options and options.Volume) or 1) * duck
	local sound = SoundController.Play(name, at, { Volume = volume, Speed = options and options.Speed })
	if sound then
		table.insert(burst, { At = now, Hurt = hurt == true })
	end
	return sound
end

function combat.Damage(data)
	local target = data.Target
	if typeof(target) ~= "Instance" or not target.Parent then
		return
	end
	local amount = tonumber(data.Amount) or 0
	local absorbed = tonumber(data.Absorbed) or 0
	local dealt = math.max(amount - absorbed, 0)
	local own = isOwn(data.Source)
	local isSelf = target == player.Character
	if isSelf then
		if dealt > 0 then
			SoundController.Play("player_hurt")
		elseif absorbed > 0 then
			SoundController.Play("shield_hit")
		end
		return
	end
	if dealt <= 0 then
		if absorbed > 0 and own then
			SoundController.Play("shield_hit", target)
		end
		return
	end
	if isMob(target) then
		local mobId, bodyOf = mobIds(target)
		local health = target:GetAttribute("Health")
		if not (typeof(health) == "number" and health <= 0) then
			combatPlay(Sounds.ForMob(mobId, bodyOf, "Hurt") or "hit", target, { Volume = if own then 1 else 0.7 }, true)
		end
	end
	if own then
		local health = target:GetAttribute("Health")
		local big = dealt >= 35 or data.Crit == true or (typeof(health) == "number" and health <= 0)
		-- layering: the hit (or the big hit), plus a bright crit accent on a critical strike; DoT ticks stay quiet
		if data.Dot == true then
			combatPlay("hit", target, { Volume = 0.45 })
		else
			combatPlay(if big then "hit_big" else "hit", target)
			if data.Crit == true then
				combatPlay("hit_crit", target)
			end
		end
	end
end

function combat.Heal(data)
	local target = data.Target
	if typeof(target) ~= "Instance" then
		return
	end
	if target == player.Character then
		SoundController.Play("heal")
	elseif isOwn(data.Source) then
		SoundController.Play("heal", target, { Volume = 0.6 })
	end
end

function combat.Death(data)
	local target = data.Target
	if typeof(target) ~= "Instance" then
		return
	end
	local position = data.Position
	local at = if typeof(position) == "Vector3" then position else target
	if isMob(target) then
		local mobId, bodyOf = mobIds(target)
		-- the death voice, then your kill sting; both go through the combat voice limit (a pack wipe stays one crunch)
		combatPlay(Sounds.ForMob(mobId, bodyOf, "Death") or "kill", at)
		if isOwn(data.Killer) then
			combatPlay("kill", at)
		end
	elseif target == player.Character then
		SoundController.Play("downed")
	elseif isOwn(data.Killer) then
		SoundController.Play("kill", at)
	end
end

function combat.AbilityFired(data)
	local abilityId = data.AbilityId
	if typeof(abilityId) == "string" then
		SoundController.PlayCast(abilityId, if typeof(data.Caster) == "Instance" then data.Caster else nil)
	end
end

-- ------------------------------------------------------------------ trials hooks

local trial = {}

function trial.MobFx(data)
	local model = data.Model
	if typeof(model) ~= "Instance" then
		return
	end
	local mobId, bodyOf = mobIds(model)
	local kind = data.Kind
	local position = if typeof(data.Position) == "Vector3" then data.Position else nil
	if kind == "Attack" or kind == "Special" then
		if kind == "Special" and data.Phase ~= nil then
			SoundController.Play(Sounds.ForMob(mobId, bodyOf, "Roar") or "boss_roar", position or model)
			return
		end
		local attackType = attackKind(mobId, bodyOf, data.Attack) or "Melee"
		local name = Sounds.ForMob(mobId, bodyOf, attackType)
		if not name then
			return
		end
		-- MobFx comes at the wind-up's start: the swing / launch sounds on the hit
		local delay = math.clamp(tonumber(data.Duration) or 0, 0, 2)
		local function fire()
			local at = if model.Parent then model else position
			if at then
				SoundController.Play(name, at)
			end
		end
		if delay > 0.03 then
			task.delay(delay, fire)
		else
			fire()
		end
	elseif kind == "Spawn" then
		if model:GetAttribute("Boss") == true or model:GetAttribute("Elite") then
			SoundController.Play(Sounds.ForMob(mobId, bodyOf, "Roar") or "mob_golem_roar", position or model)
		end
	elseif kind == "Affix" and data.Attack == "ShieldBroken" then
		SoundController.Play("shield_hit", position or model, { Speed = 0.8 })
	end
end

function trial.Reward(data)
	local position = data.Position
	if data.Kind == "Obols" and data.Drop then
		-- the coins fly to you (CombatFeelController): ring when they arrive
		task.delay(0.35, function()
			SoundController.Play("obol_pickup")
		end)
	elseif typeof(position) == "Vector3" then
		SoundController.Play("reward_spawn", position)
	end
end

local function mine(map: any): any
	if type(map) ~= "table" then
		return nil
	end
	local value = map[player.UserId]
	if value == nil then
		value = map[tostring(player.UserId)]
	end
	return value
end

local function containsMe(list: any): boolean
	if type(list) ~= "table" then
		return false
	end
	for _, value in list do
		if value == player.UserId or value == tostring(player.UserId) then
			return true
		end
	end
	return false
end

local function count(list: any): number
	return if type(list) == "table" then #list else 0
end

function trial.RunState(data)
	local previous = runView
	runView = data
	if not previous or previous.RunId ~= data.RunId then
		updateMood()
		return
	end
	if data.RoomIndex ~= previous.RoomIndex then
		SoundController.Play("door")
	elseif previous.Phase == "Fighting" and data.Phase == "Cleared" then
		SoundController.Play("room_clear")
	end
	local reward, before = data.Reward, previous.Reward
	if type(reward) == "table" and reward.Collected and type(before) == "table" and not before.Collected and data.RoomIndex == previous.RoomIndex then
		SoundController.Play(if reward.Kind == "Heal" then "heal" elseif reward.Kind == "Obols" then "obol_pickup" else "boon_pickup")
	end
	if count(mine(data.Boons)) > count(mine(previous.Boons)) then
		SoundController.Play("ui_aspect")
	end
	local obols, obolsBefore = tonumber(mine(data.Obols)), tonumber(mine(previous.Obols))
	if obols and obolsBefore and obols < obolsBefore then
		SoundController.Play("ui_purchase")
	end
	local downedNow, downedBefore = containsMe(data.Downed), containsMe(previous.Downed)
	if downedNow and not downedBefore then
		SoundController.Play("downed")
	elseif downedBefore and not downedNow and data.Phase ~= "Ended" then
		SoundController.Play("revive")
	elseif count(data.Downed) > count(previous.Downed) then
		SoundController.Play("downed", nil, { Volume = 0.5 })
	elseif count(data.Downed) < count(previous.Downed) then
		SoundController.Play("revive", nil, { Volume = 0.5 })
	end
	if data.Phase ~= previous.Phase or data.RoomKind ~= previous.RoomKind then
		updateMood()
	end
end

function trial.RunEnd(data)
	SoundController.Play(if data.Victory then "victory" else "defeat")
	runView = nil
	updateMood()
end

local lastIchor: number? = nil
function trial.Progress(data)
	local ichor = tonumber(data.Ichor)
	if ichor and lastIchor and ichor < lastIchor then
		SoundController.Play("ui_purchase")
	end
	lastIchor = ichor or lastIchor
end

function trial.Party(data)
	-- leaving a run (back to the lobby) without a RunEnd: our party is no longer in a run, or we have none.
	-- Party is broadcast for every party, so only ours (we're a member) or a "None" (sent to us) counts.
	if not runView or data.State == "InRun" then
		return
	end
	local ours = data.State == "None"
	if type(data.Members) == "table" then
		for _, member in data.Members do
			if type(member) == "table" and (member.UserId == player.UserId or member.UserId == tostring(player.UserId)) then
				ours = true
			end
		end
	end
	if ours then
		runView = nil
		updateMood()
	end
end

-- ------------------------------------------------------------------ UI buttons

local hooked: { [Instance]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function muted(button: Instance): boolean
	local node: Instance? = button
	while node and not node:IsA("PlayerGui") do
		if node:GetAttribute("NoUiSound") == true then
			return true
		end
		node = node.Parent
	end
	return false
end

local function hookButton(button: Instance)
	if hooked[button] or not button:IsA("GuiButton") then
		return
	end
	hooked[button] = true
	local guiButton = button :: GuiButton
	guiButton.MouseEnter:Connect(function()
		if UserInputService.MouseEnabled and guiButton.Active and guiButton.Visible and not muted(guiButton) then
			SoundController.Play("ui_hover")
		end
	end)
	guiButton.Activated:Connect(function()
		if guiButton.Active and not muted(guiButton) then
			SoundController.Play("ui_click")
		end
	end)
end

-- ------------------------------------------------------------------ listener

local function updateListener()
	local camera = workspace.CurrentCamera
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if camera and root and root:IsA("BasePart") then
		local cf = CFrame.new(root.Position + Vector3.new(0, LISTENER_HEIGHT, 0)) * camera.CFrame.Rotation
		SoundService:SetListener(Enum.ListenerType.CFrame, cf)
	else
		SoundService:SetListener(Enum.ListenerType.Camera)
	end
end

-- ------------------------------------------------------------------ start

local function guarded(label: string, fn: (any) -> ()): (any) -> ()
	return function(data)
		if type(data) ~= "table" then
			return
		end
		local ok, err = pcall(fn, data)
		if not ok then
			warn(`[SoundController] {label}: {err}`)
		end
	end
end

local function preload()
	local list = {}
	for name in Sounds.Registry do
		local entry = Sounds.Resolve(name)
		if entry and not entry.Looped then
			local sound = Instance.new("Sound")
			sound.SoundId = entry.Id
			table.insert(list, sound)
		end
	end
	if #list > 0 then
		pcall(ContentProvider.PreloadAsync, ContentProvider, list)
	end
	for _, sound in list do
		sound:Destroy()
	end
end

function SoundController.Start()
	folder2D = Instance.new("Folder")
	folder2D.Name = "PantheonSounds"
	folder2D.Parent = SoundService
	buildGroups()
	if devMuted() then
		silenceAll()
	end
	task.spawn(preload)

	for _, attr in { "InWorld", "InOnlineRun", "OnlineZone", "InCombat", "Audio_CombatMusic" } do
		player:GetAttributeChangedSignal(attr):Connect(updateMood)
	end
	-- World combat music: "InCombat" (a local, client-only player attribute) turns on while a live world mob is
	-- within COMBAT_RADIUS of the hero and turns off COMBAT_LINGER seconds after the last one.
	task.spawn(function()
		local COMBAT_RADIUS, COMBAT_LINGER = 38, 7
		local lastNear = -math.huge
		while true do
			task.wait(0.75)
			local inCombat = false
			if player:GetAttribute("InWorld") == true then
				local character = player.Character
				local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
				local trials = workspace:FindFirstChild("Trials")
				local mobs = trials and trials:FindFirstChild("Mobs")
				if root and mobs then
					for _, mob in mobs:GetChildren() do
						local mobRoot = mob:FindFirstChild("HumanoidRootPart") :: BasePart?
						if mobRoot and mob:GetAttribute("World") and mob:GetAttribute("Dead") ~= true
						and (mobRoot.Position - root.Position).Magnitude < COMBAT_RADIUS then
							lastNear = os.clock()
							break
						end
					end
				end
				inCombat = os.clock() - lastNear < COMBAT_LINGER
			end
			if (player:GetAttribute("InCombat") == true) ~= inCombat then
				player:SetAttribute("InCombat", inCombat)
			end
		end
	end)

	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	local combatHandlers = {}
	for kind, fn in combat do
		combatHandlers[kind] = guarded(kind, fn)
	end
	remotes:WaitForChild("CombatEvent").OnClientEvent:Connect(function(kind, data)
		local handler = combatHandlers[kind]
		if handler then
			handler(data)
		end
	end)
	local trialHandlers = {}
	for kind, fn in trial do
		trialHandlers[kind] = guarded(kind, fn)
	end
	task.spawn(function()
		local trialEvent = remotes:WaitForChild("TrialEvent", 30)
		if trialEvent and trialEvent:IsA("RemoteEvent") then
			trialEvent.OnClientEvent:Connect(function(kind, data)
				local handler = trialHandlers[kind]
				if handler then
					handler(data)
				end
			end)
		end
	end)

	local playerGui = player:WaitForChild("PlayerGui")
	playerGui.DescendantAdded:Connect(hookButton)
	for _, descendant in playerGui:GetDescendants() do
		hookButton(descendant)
	end

	-- after the camera (Camera + 1), before the effects
	RunService:BindToRenderStep("PantheonListener", Enum.RenderPriority.Camera.Value + 2, function()
		local ok, err = pcall(updateListener)
		if not ok then
			warn("[SoundController] listener:", err)
			RunService:UnbindFromRenderStep("PantheonListener")
		end
	end)

	task.spawn(function()
		while true do
			local ok, err = pcall(updateMood)
			if not ok then
				warn("[SoundController] music:", err)
			end
			task.wait(MOOD_POLL)
		end
	end)
end

return SoundController
