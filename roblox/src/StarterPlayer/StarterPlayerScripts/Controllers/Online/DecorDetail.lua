-- Pantheon Online decor detail (client only, cosmetic; visual polish step 4). The server's set dressing (PropKit.Dress:
-- jars, goods, braziers, carved posts, graves, asphodel beds, ...) comes in Models tagged "DecorDetail". On the Low
-- graphics preset, or with GraphicsSettings Foliage under DETAIL_FOLIAGE, they are hidden locally (Transparency 1,
-- particles, fires and lights off) to spare phones the draw calls; they come back when the setting is raised.
-- Landmarks and anything gameplay touches are never tagged. Streaming is on, so models are handled as they stream in.
--
-- Transparency is set directly (the original kept in the attribute DetailT), not LocalTransparencyModifier, so it
-- never fights Occluder.lua's fades.
--
--   DecorDetail.Start()   idempotent

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")

local DecorDetail = {}

local TAG = "DecorDetail"
local DETAIL_FOLIAGE = 0.45 -- below this Foliage value the dressing is hidden (Low's preset is 0.25)

local player = Players.LocalPlayer
local started = false
local hidden = false

local function wantHidden(): boolean
	local quality = player:GetAttribute("Gfx_Quality")
	local foliage = tonumber(player:GetAttribute("Gfx_Foliage"))
	if quality == "Low" then
		return true
	end
	return foliage ~= nil and foliage < DETAIL_FOLIAGE
end

local function apply(model: Instance, hide: boolean)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			if hide then
				if d:GetAttribute("DetailT") == nil then
					d:SetAttribute("DetailT", d.Transparency)
				end
				d.Transparency = 1
			else
				local original = d:GetAttribute("DetailT")
				if original ~= nil then
					d.Transparency = original :: number
					d:SetAttribute("DetailT", nil)
				end
			end
		elseif d:IsA("ParticleEmitter") or d:IsA("Fire") or d:IsA("Smoke") or d:IsA("Light") then
			(d :: any).Enabled = not hide
		end
	end
end

local function refresh()
	local hide = wantHidden()
	if hide == hidden then
		return
	end
	hidden = hide
	for _, model in CollectionService:GetTagged(TAG) do
		apply(model, hide)
	end
end

function DecorDetail.Start()
	if started then
		return
	end
	started = true
	hidden = wantHidden()
	if hidden then
		for _, model in CollectionService:GetTagged(TAG) do
			apply(model, true)
		end
	end
	CollectionService:GetInstanceAddedSignal(TAG):Connect(function(model)
		if hidden then
			-- a streamed-in model's descendants arrive with it (Atomic streaming); a frame later to be safe
			task.defer(apply, model, true)
		end
	end)
	player:GetAttributeChangedSignal("Gfx_Quality"):Connect(refresh)
	player:GetAttributeChangedSignal("Gfx_Foliage"):Connect(refresh)
end

return DecorDetail
