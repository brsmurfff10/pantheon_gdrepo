-- Pantheon Online "LEGENDARY!" moment (roblox/ONLINE.md "Section 3: loot that makes you shout"): when one of your
-- drops is Legendary, Set or Mythic, a big rarity-coloured shout ("LEGENDARY!" / "SET ITEM!" / "MYTHIC!") with the
-- item's name slams in near the top of the screen, a thin rarity glow rims the screen edges, and a fanfare plays.
-- LootController keeps the ground beam, chime and edge ping; this only adds the shout. It never covers the middle of
-- the screen and never takes a click (OnlineUi.PassThrough), so attacks aimed upward still land. Several in one kill
-- (a boss) queue and play back to back.
-- Reads OnlineEvent "LootDrop" { Kind = "Item", Item } through OnlineClient.Changed.
--   LootMoment.Start(), LootMoment.Show(item) (Studio preview: LootMoment.Show({ Rarity = "Legendary", Base = "bronze_kopis" }))

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local LootMoment = {}

local _player = Players.LocalPlayer
local SHOUTS = { Legendary = "LEGENDARY!", Set = "SET ITEM!", Mythic = "MYTHIC!" }
local HOLD = 1.5
local MAX_QUEUE = 4

local gui: ScreenGui? = nil
local holder: Frame
local shout: TextLabel
local nameLabel: TextLabel
local rim: Frame
local rimStroke: UIStroke
local queue: { any } = {}
local playing = false
local seen: { [any]: boolean } = {}

local function build()
	if gui then
		return
	end
	gui = OnlineUi.Gui("OnlineLootMoment", 12)
	holder = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.13),
		Size = UDim2.fromOffset(640, 96),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(holder, 820)
	shout = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 60),
		Text = "",
		TextSize = 52,
		Font = Enum.Font.GothamBlack,
		TextStrokeColor3 = OnlineUi.Ink,
		TextStrokeTransparency = 0.15,
		Parent = holder,
	})
	UiKit.Create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 240, 200)),
			ColorSequenceKeypoint.new(1, Color3.new(1, 1, 1)),
		}),
		Parent = shout,
	})
	nameLabel = UiKit.Label({
		Position = UDim2.fromOffset(0, 62),
		Size = UDim2.new(1, 0, 0, 26),
		Text = "",
		TextSize = 20,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeColor3 = OnlineUi.Ink,
		TextStrokeTransparency = 0.3,
		Parent = holder,
	})
	rim = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	})
	rimStroke = UiKit.Stroke(Color3.new(1, 1, 1), 10)
	rimStroke.Parent = rim
	OnlineUi.PassThrough(gui :: ScreenGui)
end

local function playNext()
	if playing then
		return
	end
	local item = table.remove(queue, 1)
	if not item then
		return
	end
	playing = true
	build()
	local color = OnlineUi.RarityColor(item.Rarity)
	shout.Text = SHOUTS[item.Rarity] or "LEGENDARY!"
	shout.TextColor3 = color
	shout.TextTransparency = 0
	shout.TextStrokeTransparency = 0.15
	nameLabel.Text = OnlineUi.ItemName(item)
	nameLabel.TextTransparency = 0
	nameLabel.TextStrokeTransparency = 0.3
	holder.Visible = true
	holder.Size = UDim2.fromOffset(640 * 1.6, 96 * 1.6)
	shout.TextSize = 80
	TweenService:Create(holder, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Size = UDim2.fromOffset(640, 96) }):Play()
	TweenService:Create(shout, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { TextSize = 52 }):Play()
	rim.Visible = true
	rimStroke.Color = color
	rimStroke.Transparency = 0.35
	TweenService:Create(rimStroke, TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Transparency = 1 }):Play()
	OnlineUi.Sound("victory")
	task.delay(0.12, OnlineUi.Sound, "ui_aspect")
	task.delay(HOLD, function()
		local fade = TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		TweenService:Create(shout, fade, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		TweenService:Create(nameLabel, fade, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		task.delay(0.5, function()
			holder.Visible = false
			rim.Visible = false
			playing = false
			playNext()
		end)
	end)
end

function LootMoment.Show(item: any)
	if type(item) ~= "table" or not SHOUTS[item.Rarity] then
		return
	end
	if #queue >= MAX_QUEUE then
		return
	end
	table.insert(queue, item)
	playNext()
end

function LootMoment.Start()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "LootDrop" and type(data) == "table" and data.Kind == "Item" then
			-- once per drop: GetState re-sends the ground loot that is still lying there
			if data.Id ~= nil then
				if seen[data.Id] then
					return
				end
				seen[data.Id] = true
			end
			LootMoment.Show(data.Item)
		elseif kind == "InWorld" and data ~= true then
			table.clear(queue)
		end
	end)
end

return LootMoment
