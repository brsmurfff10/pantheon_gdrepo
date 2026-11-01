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

-- Abilities use a custom HUD, never the default backpack.
StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)

-- Match state first: its remote listener must exist before the screens that read it.
MatchController.Start()
MovementController.Start()
AimController.Start()
CameraController.Start()
DashController.Start()
AbilityController.Start()
EffectsController.Start()
HealthBarController.Start()
HudController.Start()
LobbyController.Start()
MatchHudController.Start()
MenuController.Start()
-- Last: it drives the lobby screen, menu button and camera started above.
MainMenuController.Start()

-- Studio-only effect test keys (F1-F4); never runs in a live server.
if RunService:IsStudio() then
	require(Controllers:WaitForChild("VfxBench")).Start()
end
