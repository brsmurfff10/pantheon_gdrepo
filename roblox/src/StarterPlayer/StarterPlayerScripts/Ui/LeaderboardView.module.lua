-- Leaderboard panel: the local player's rank card and the top-rated players. Used in the lobby and
-- as the in-match Tab overlay.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Ranks = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Ranks"))
local UiKit = require(script.Parent.UiKit)

local Theme = UiKit.Theme
local ROW_HEIGHT = 24

local LeaderboardView = {}

-- Builds the panel inside `parent`. Returns setters for the profile card and the list.
function LeaderboardView.Build(parent: GuiObject): ((any) -> (), ({ any }) -> ())
	local localPlayer = Players.LocalPlayer

	UiKit.Label({
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.new(1, -28, 0, 20),
		Text = "LEADERBOARD",
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = parent,
	})

	-- Own rank card.
	local card = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(12, 36),
		Size = UDim2.new(1, -24, 0, 56),
		BackgroundColor3 = Theme.PanelLight,
		Parent = parent,
	}, { UiKit.Corner(8) })
	local badge, setBadge = UiKit.TierBadge({
		Position = UDim2.fromOffset(10, 8),
		Size = UDim2.fromOffset(110, 20),
		Parent = card,
	})
	local ratingLabel = UiKit.Label({
		Position = UDim2.fromOffset(130, 6),
		Size = UDim2.new(1, -140, 0, 24),
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	local recordLabel = UiKit.Label({
		Position = UDim2.fromOffset(10, 32),
		Size = UDim2.new(1, -20, 0, 16),
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})

	-- Column headers and list.
	local header = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(12, 100),
		Size = UDim2.new(1, -24, 0, 18),
		BackgroundTransparency = 1,
		Parent = parent,
	})
	for _, column in {
		{ "#", 0, 24, Enum.TextXAlignment.Left },
		{ "PLAYER", 26, 140, Enum.TextXAlignment.Left },
		{ "RANK", 170, 80, Enum.TextXAlignment.Left },
		{ "RATING", 252, 60, Enum.TextXAlignment.Right },
	} do
		UiKit.Label({
			Position = UDim2.fromOffset(column[2], 0),
			Size = UDim2.fromOffset(column[3], 18),
			Text = column[1],
			TextSize = 11,
			TextColor3 = Theme.Subtext,
			TextXAlignment = column[4],
			Parent = header,
		})
	end

	local list = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(12, 120),
		Size = UDim2.new(1, -24, 1, -132),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Theme.PanelStroke,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = parent,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }) })
	local empty = UiKit.Label({
		Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
		Text = "No ranked players yet",
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		Parent = list,
	})

	local function setProfile(profile)
		if not profile then
			return
		end
		setBadge(profile.Tier)
		ratingLabel.Text = tostring(math.floor(profile.Rating))
		local games = profile.Wins + profile.Losses
		local winRate = if games > 0 then math.round(profile.Wins / games * 100) else 0
		local tier = Ranks.Get(profile.Tier)
		local nextTier = nil
		for index, candidate in Ranks.Tiers do
			if candidate == tier then
				nextTier = Ranks.Tiers[index + 1]
			end
		end
		local progress = if nextTier then string.format("  ·  %d to %s", nextTier.MinRating - math.floor(profile.Rating), nextTier.Name) else ""
		recordLabel.Text = string.format("%dW  %dL  (%d%%)%s", profile.Wins, profile.Losses, winRate, progress)
		badge.Visible = true
	end

	local function setEntries(entries: { any })
		for _, child in list:GetChildren() do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end
		empty.Visible = #entries == 0
		for index, entry in entries do
			local isMe = entry.UserId == localPlayer.UserId
			local row = UiKit.Create("Frame", {
				Size = UDim2.new(1, -6, 0, ROW_HEIGHT),
				BackgroundColor3 = if isMe then Theme.PanelStroke else Theme.PanelLight,
				BackgroundTransparency = if isMe then 0.3 else (if index % 2 == 0 then 0.6 else 0.85),
				LayoutOrder = index,
				Parent = list,
			}, { UiKit.Corner(4) })
			UiKit.Label({
				Position = UDim2.fromOffset(4, 0),
				Size = UDim2.fromOffset(22, ROW_HEIGHT),
				Text = tostring(entry.Position),
				TextSize = 12,
				TextColor3 = Theme.Subtext,
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = row,
			})
			UiKit.Label({
				Position = UDim2.fromOffset(26, 0),
				Size = UDim2.fromOffset(140, ROW_HEIGHT),
				Text = entry.Name,
				TextSize = 12,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = row,
			})
			local tier = Ranks.Get(entry.Tier) or Ranks.Tiers[1]
			UiKit.Label({
				Position = UDim2.fromOffset(170, 0),
				Size = UDim2.fromOffset(80, ROW_HEIGHT),
				Text = tier.Name,
				Font = Enum.Font.GothamBlack,
				TextSize = 12,
				TextColor3 = tier.Color,
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = row,
			})
			UiKit.Label({
				Position = UDim2.fromOffset(252, 0),
				Size = UDim2.fromOffset(60, ROW_HEIGHT),
				Text = tostring(math.floor(entry.Rating)),
				TextSize = 12,
				TextXAlignment = Enum.TextXAlignment.Right,
				Parent = row,
			})
		end
	end

	badge.Visible = false
	return setProfile, setEntries
end

return LeaderboardView
