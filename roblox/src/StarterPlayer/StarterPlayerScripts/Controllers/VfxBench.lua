-- Studio-only VFX test bench for comparing effect variations at the real game camera.
--   F1            throw Nyx's dagger toward the cursor (visual only, no damage)
--   F2            the same in slow motion, including a slowed cast telegraph
--   F4            toggle a close-up camera
-- A dagger that would reach a combatant within range ends with its impact; otherwise it breaks up
-- at max range.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")

local AimController = require(script.Parent.AimController)
local NyxDaggerFx = require(script.Parent.NyxDaggerFx)

local VfxBench = {}

local player = Players.LocalPlayer
local RANGE = 40
local SLOW = 0.1 -- slow-motion speed factor for F2
local Config = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Config"))

local label: TextLabel
local closeUp = false

local function refreshLabel()
	label.Text = string.format("VFX bench | F1 throw Nyx dagger | F2 slow motion | F4 close-up: %s", if closeUp then "on" else "off")
end

-- Distance along the path to the first combatant (other than us) the dagger would touch.
local function firstHit(origin: Vector3, direction: Vector3): number?
	local best = nil
	for _, model in CollectionService:GetTagged("Combatant") do
		local root = model:FindFirstChild("HumanoidRootPart")
		if model ~= player.Character and root and root:IsA("BasePart") then
			local offset = Vector3.new(root.Position.X - origin.X, 0, root.Position.Z - origin.Z)
			local along = offset:Dot(direction)
			local side = (offset - direction * along).Magnitude
			if along > 0 and along <= RANGE and side < 2 and (not best or along < best) then
				best = along - 1
			end
		end
	end
	return best
end

local function fire(slow: boolean)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return
	end
	local aim = AimController.GetAimPoint() or (root.Position + root.CFrame.LookVector * 10)
	local flat = Vector3.new(aim.X - root.Position.X, 0, aim.Z - root.Position.Z)
	if flat.Magnitude < 0.1 then
		flat = root.CFrame.LookVector
	end
	local direction = Vector3.new(flat.X, 0, flat.Z).Unit
	local origin = root.Position + direction * 1.5 + Vector3.new(0, 0.3, 0)
	if not slow then
		NyxDaggerFx.play(origin, direction, { Range = RANGE, HitAt = firstHit(origin, direction) })
		return
	end
	-- Slowed cast telegraph (0.2 s cast shown over 2 s), then a slowed throw.
	local cast = NyxDaggerFx.NewCast(Config.Arena.FloorY, RANGE - 1)
	local castTime = 0.2 / SLOW
	local started = os.clock()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local progress = math.min((os.clock() - started) / castTime, 1)
		cast.Update(progress, root, direction)
		if progress >= 1 then
			connection:Disconnect()
			for _, part in cast.Parts do
				part:Destroy()
			end
			NyxDaggerFx.play(origin, direction, { Speed = 100 * SLOW, Range = RANGE, HitAt = firstHit(origin, direction) })
		end
	end)
	refreshLabel()
end

function VfxBench.Start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "VfxBench"
	gui.ResetOnSpawn = false
	label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 0, 140)
	label.Size = UDim2.fromOffset(640, 22)
	label.BackgroundTransparency = 0.35
	label.BackgroundColor3 = Color3.fromRGB(12, 10, 22)
	label.TextColor3 = Color3.fromRGB(210, 255, 235)
	label.Font = Enum.Font.GothamBold
	label.TextSize = 13
	label.Parent = gui
	gui.Parent = player:WaitForChild("PlayerGui")
	refreshLabel()

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == Enum.KeyCode.F1 then
			fire(false)
		elseif input.KeyCode == Enum.KeyCode.F2 then
			fire(true)
		elseif input.KeyCode == Enum.KeyCode.F4 then
			closeUp = not closeUp
			refreshLabel()
		end
	end)

	-- Close-up camera runs after the game camera each frame while enabled.
	RunService:BindToRenderStep("VfxBenchCamera", Enum.RenderPriority.Camera.Value + 20, function()
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if closeUp and root then
			local focus = root.Position + root.CFrame.LookVector * 6
			workspace.CurrentCamera.CFrame = CFrame.lookAt(focus + Vector3.new(-8, 9, 14), focus)
		end
	end)
end

return VfxBench
