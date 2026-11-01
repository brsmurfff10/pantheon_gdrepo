--!strict
-- Server entry point: starts services in dependency order. Services without a Start
-- (CombatService, CharacterStateService, CooldownService, ForcedMovementService, ...) are
-- loaded on demand by the services that require them.

local Services = script.Parent:WaitForChild("Services")

local START_ORDER = {
	"TeamService",
	"MovementValidationService",
	"LagCompensation",
	"ProjectileService",
	"AbilityService",
	"CharacterService",
	"TrainingService",
	"PracticeService",
	"RatingService",
	"SettingsService",
	"MatchService",
}

for _, name in START_ORDER do
	local service = require(Services:WaitForChild(name)) :: any
	service.Start()
end
