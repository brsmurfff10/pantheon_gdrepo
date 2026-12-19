-- Owns the single Highlight each combatant model may have. Roblox renders only one Highlight per
-- model, so all highlight effects compose here: a persistent base state (a counter stance glow,
-- else the most recent status glow, else the Nightfall silhouette, else the readability rim) with short
-- hit flashes played on top that return to the base state when they finish.
--
-- Rim policy (visual polish step 6): a faint outline only, no fill, so a body keeps its own colours and reads
-- against any ground. It is spent where it matters, because Roblox draws at most 31 Highlights at once:
--   * the local hero (RIM.Hero, a warm cream edge; Start hooks the character),
--   * bosses: world bosses, Myth bosses and raid bosses (RIM.Boss, a dull ember edge; MobBody sets it).
-- Ordinary mobs, NPCs and townsfolk get no Highlight. Hit flashes tint (a translucent fill plus a coloured edge)
-- rather than painting the body solid.

local TweenService = game:GetService("TweenService")

local HighlightController = {}

local SHROUD = {
	FillColor = Color3.fromRGB(8, 4, 16),
	FillTransparency = 0.05,
	OutlineColor = Color3.fromRGB(130, 90, 210),
	OutlineTransparency = 0.2,
}
local FLASH_TIME = 0.18
local FLASH_FILL = 0.55 -- a tint: the body's own shading still shows through
local FLASH_EDGE = 0.2

HighlightController.RIM = table.freeze({
	Hero = { Color = Color3.fromRGB(255, 238, 206), Transparency = 0.62 },
	Boss = { Color = Color3.fromRGB(255, 112, 78), Transparency = 0.5 },
})
local COUNTER_FADE_IN = 0.12
local COUNTER_FILL = 0.25 -- the whole body glows clearly, as in the Blender designs

-- A status glow (SetGlow): the body tinted while a status lasts (Mammon's gold, oil, toxin, frost).
type Glow = { Key: string, Fill: Color3, FillTransparency: number, Outline: Color3 }
type Rim = { Color: Color3, Transparency: number }
type State = { Highlight: Highlight, Shrouded: boolean, Counter: Color3?, Glows: { Glow }, Tween: Tween?, Rim: Rim? }
local states: { [Model]: State } = {}

local function getState(model: Model): State
	local state = states[model]
	if not state then
		local highlight = Instance.new("Highlight")
		highlight.Name = "CombatHighlight"
		highlight.DepthMode = Enum.HighlightDepthMode.Occluded
		highlight.Enabled = false
		highlight.Parent = model -- local-only instance; adorns its parent model
		state = { Highlight = highlight, Shrouded = false, Counter = nil, Glows = {}, Tween = nil, Rim = nil }
		states[model] = state
		model.Destroying:Connect(function()
			states[model] = nil
		end)
	end
	return state
end

local function applyBase(state: State)
	local highlight = state.Highlight
	if state.Counter then
		highlight.FillColor = state.Counter:Lerp(Color3.new(1, 1, 1), 0.35)
		highlight.FillTransparency = COUNTER_FILL
		highlight.OutlineColor = state.Counter:Lerp(Color3.new(1, 1, 1), 0.6)
		highlight.OutlineTransparency = 0
		highlight.Enabled = true
	elseif #state.Glows > 0 then
		local glow = state.Glows[#state.Glows]
		highlight.FillColor = glow.Fill
		highlight.FillTransparency = glow.FillTransparency
		highlight.OutlineColor = glow.Outline
		highlight.OutlineTransparency = 0
		highlight.Enabled = true
	elseif state.Shrouded then
		for key, value in SHROUD do
			(highlight :: any)[key] = value
		end
		highlight.Enabled = true
	elseif state.Rim then
		highlight.FillTransparency = 1
		highlight.OutlineColor = state.Rim.Color
		highlight.OutlineTransparency = state.Rim.Transparency
		highlight.Enabled = true
	else
		highlight.Enabled = false
	end
end

function HighlightController.SetShrouded(model: Model, shrouded: boolean)
	local state = getState(model)
	if state.Shrouded == shrouded then
		return
	end
	state.Shrouded = shrouded
	if not state.Tween then
		applyBase(state)
	end
end

-- Glows the combatant's own silhouette in `color` while it holds a counter stance; nil clears it.
function HighlightController.SetCounter(model: Model, color: Color3?)
	local state = getState(model)
	state.Counter = color
	if state.Tween then
		return -- the running flash restores the base state when it finishes
	end
	applyBase(state)
	if color then
		local highlight = state.Highlight
		highlight.FillTransparency = 1
		highlight.OutlineTransparency = 1
		TweenService:Create(highlight, TweenInfo.new(COUNTER_FADE_IN, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			FillTransparency = COUNTER_FILL,
			OutlineTransparency = 0,
		}):Play()
	end
end

-- Tints the combatant's body while a status lasts: `fill` at `fillTransparency` with an `outline`. Glows
-- are kept by key (the newest shows); nil fill clears that key's glow.
function HighlightController.SetGlow(model: Model, key: string, fill: Color3?, fillTransparency: number?, outline: Color3?)
	local state = getState(model)
	for i = #state.Glows, 1, -1 do
		if state.Glows[i].Key == key then
			table.remove(state.Glows, i)
		end
	end
	if fill then
		table.insert(state.Glows, { Key = key, Fill = fill, FillTransparency = fillTransparency or 0.5, Outline = outline or fill })
	end
	if not state.Tween then
		applyBase(state)
	end
end

-- The faint readability outline (HighlightController.RIM) under every other state; nil clears it.
function HighlightController.SetRim(model: Model, rim: Rim?)
	local state = if rim or states[model] then getState(model) else nil
	if not state then
		return
	end
	state.Rim = rim
	if not state.Tween then
		applyBase(state)
	end
end

-- fill: the flash's starting FillTransparency (default FLASH_FILL, a tint; mobs pass a stronger one).
-- Roblox draws at most 31 Highlights at once: an AoE over a big pack flashes at most MAX_FLASHING plain models at a
-- time (polish step 8), so the hero rim and boss rims never drop out mid-fight. A model already flashing re-flashes.
local MAX_FLASHING = 18
local flashing = 0
function HighlightController.Flash(model: Model, color: Color3, fill: number?)
	local existing = states[model]
	if not (existing and existing.Tween) and flashing >= MAX_FLASHING and not (existing and (existing.Rim or #existing.Glows > 0 or existing.Counter)) then
		return
	end
	local state = getState(model)
	if state.Tween then
		state.Tween:Cancel()
	else
		flashing += 1
	end
	local highlight = state.Highlight
	highlight.FillColor = color
	highlight.FillTransparency = fill or FLASH_FILL
	highlight.OutlineColor = color
	highlight.OutlineTransparency = FLASH_EDGE
	highlight.Enabled = true
	local tween = TweenService:Create(highlight, TweenInfo.new(FLASH_TIME), { FillTransparency = 1, OutlineTransparency = 1 })
	state.Tween = tween
	tween.Completed:Connect(function()
		if state.Tween == tween then
			state.Tween = nil
			flashing = math.max(flashing - 1, 0)
			applyBase(state)
		end
	end)
	tween:Play()
end

-- Puts the hero rim on the local player's character (each respawn). Idempotent.
local started = false
function HighlightController.Start()
	if started then
		return
	end
	started = true
	local player = game:GetService("Players").LocalPlayer
	local function hook(character: Model)
		HighlightController.SetRim(character, HighlightController.RIM.Hero)
	end
	if player.Character then
		hook(player.Character)
	end
	player.CharacterAdded:Connect(hook)
end

return HighlightController
