-- Owns the single Highlight each combatant model may have. Roblox renders only one Highlight per
-- model, so all highlight effects compose here: a persistent base state (a counter stance glow,
-- else the most recent status glow, else the Nightfall silhouette) with short hit flashes played on
-- top that return to the base state when they finish.

local TweenService = game:GetService("TweenService")

local HighlightController = {}

local SHROUD = {
	FillColor = Color3.fromRGB(8, 4, 16),
	FillTransparency = 0.05,
	OutlineColor = Color3.fromRGB(130, 90, 210),
	OutlineTransparency = 0.2,
}
local FLASH_TIME = 0.18
local COUNTER_FADE_IN = 0.12
local COUNTER_FILL = 0.25 -- the whole body glows clearly, as in the Blender designs

-- A status glow (SetGlow): the body tinted while a status lasts (Mammon's gold, oil, toxin, frost).
type Glow = { Key: string, Fill: Color3, FillTransparency: number, Outline: Color3 }
type State = { Highlight: Highlight, Shrouded: boolean, Counter: Color3?, Glows: { Glow }, Tween: Tween? }
local states: { [Model]: State } = {}

local function getState(model: Model): State
	local state = states[model]
	if not state then
		local highlight = Instance.new("Highlight")
		highlight.Name = "CombatHighlight"
		highlight.DepthMode = Enum.HighlightDepthMode.Occluded
		highlight.Enabled = false
		highlight.Parent = model -- local-only instance; adorns its parent model
		state = { Highlight = highlight, Shrouded = false, Counter = nil, Glows = {}, Tween = nil }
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

function HighlightController.Flash(model: Model, color: Color3)
	local state = getState(model)
	if state.Tween then
		state.Tween:Cancel()
	end
	local highlight = state.Highlight
	highlight.FillColor = color
	highlight.FillTransparency = 0.3
	highlight.OutlineTransparency = 1
	highlight.Enabled = true
	local tween = TweenService:Create(highlight, TweenInfo.new(FLASH_TIME), { FillTransparency = 1 })
	state.Tween = tween
	tween.Completed:Connect(function()
		if state.Tween == tween then
			state.Tween = nil
			applyBase(state)
		end
	end)
	tween:Play()
end

return HighlightController
