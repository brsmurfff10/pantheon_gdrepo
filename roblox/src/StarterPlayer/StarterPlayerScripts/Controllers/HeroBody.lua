-- Champion bodies as skinned toon meshes (ONLINE.md "Wave 5: One World, One Style", Bodies): every champion is a
-- rigged Blender body on the shared toon humanoid rig (vfx/heroes/toon_humanoid_base.blend), cloned from
-- ReplicatedStorage.VfxMeshes.Heroes.<Champ> (imported from vfx/Roblox/HeroBodies<N>.glb), its Bones driven every
-- frame from HeroKits/<Champ> (rest pose) and HeroKits/HeroClips (the clips all champions share). Both are made by
-- roblox/tools/hero_to_roblox.py; the bone math is MobBody's (Trials/MobBody.lua, MobKits conventions).
--
-- ToonBody owns the character: for a champion with a HeroKit whose mesh is imported it hides the avatar, drops the old
-- reel figure and calls HeroBody.Draw every frame with the feet, facing, HeroAnimator's pose and the status look
-- (hidden / see-through / stone / gilded / Downed), then HeroBody.Flush moves every body at once. A champion
-- without its mesh keeps the reel figure (ToonBody's fallback).
--
-- The clip state machine (highest first):
--   Death (held, then fades) > Downed (Knockdown held; ReviveProgress scrubs GetUp) > Petrified / Gilded / Frozen
--   (the pose freezes) > Stunned / Charmed (Stun loop) > an action (casts, attacks, dash, hit, knock-up) > an emote
--   (player attribute Emote) or the ride pose (player attribute Mounted) > Idle / Walk / Run by ground speed.
--   While moving, an action plays on the upper body only and the legs keep the locomotion clip.
-- Standing idle (ONLINE.md polish, 2026-12-18): on top of the shared Idle clip (its rate and phase random per body),
-- a procedural additive layer gives each class a stance (Guardian planted behind the shield arm, Slayer weapon up on
-- the shoulder, Shadow crouched and bouncing on the toes, Arcanist hands hovering, Oracle open and serene), breathing,
-- and every 6-14 s a fidget (look around, weapon twirl, weapon check, stretch, weight shift, shoulder roll; never the
-- same one twice running). For COMBAT_READY s after a cast, attack, dash or hit the stance is a lower, guarded
-- combat-ready one that relaxes back. The layer only weighs in while the Idle clip plays (not walking, acting,
-- emoting, riding or dead).
-- Held weapons (GRIP / WEAPONS): a per-body grip correction on the Weapon / WeaponL bone (Vex's crossbow is held as a
-- pistol grip, bolt forward, not upright like a sword), then a clearance pass that turns a weapon about the fist,
-- just enough, when a pose would run it through the head or the chest; smoothed so it never pops. The weapon is
-- skinned to its bone, so the props and anything on the bone (CosmeticFx trails) follow.
-- Actions come from CombatEvent: CastStarted winds the clip up so its strike lands when the cast fires; AbilityFired
-- by slot (Primary: the kit's Primary role, Attack1/2/3 by ComboStep; Secondary: Attack3 or CastTwoHand; Q/E/R by the
-- ability's Targeting: self casts CastTwoHand, areas / cones / lines Slam, the rest CastQuick or Attack3);
-- Dash / LeapStarted: Dash; Damage: Hit (rate-limited); ForcedMovement on this body: Hit, or Knockdown + GetUp when
-- it lasts long.
--
-- API (ToonBody calls the first four; the rest are for FX):
--   HeroBody.Available(champ) -> boolean         a HeroKit and its imported mesh exist
--   HeroBody.Draw(model, champ, state)           one frame (state: Feet, Yaw, Pose, Alive, Downed, Opacity, Tint;
--                                                Preview = true: a UI preview body (LookPicker's ViewportFrame): always
--                                                posed, whatever the camera distance, and placed at once instead of
--                                                through Flush's workspace BulkMoveTo)
--   HeroBody.Flush()                             BulkMoves every drawn body (end of ToonBody's step)
--   HeroBody.Release(model)                      drops the body (character gone, or the champion changed)
--   HeroBody.Has(model) -> boolean
--   HeroBody.GetBone(model, role) -> Bone?       role: "Right" / "Left" (hands), "Weapon" / "WeaponL" (held props'
--                                                grip, bone +Y along the grip), "Head", "Chest". Bones are
--                                                Attachments: parent effects or Beams to them.
--   HeroBody.HandPosition(model, role) -> Vector3?   that bone's world position (WorldPosition)
--   HeroBody.Look(model) -> { Feet, Speed, Opacity, Acting, Main, Dead, Facing }?   this frame's body state (CosmeticFx;
--                                                Facing: the flat direction the body faces, for MountController)
--   HeroBody.Play(model, role, rate?)            plays a HeroClips role once (cosmetic: "Cheer", "Emote_bow", ...)
--   HeroBody.Proxy(model)                        what ToonBody.Get returns for a skinned body: SetNodeRotation is
--                                                a no-op (the clips own the arms), GetModel gives the body model

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HeroBody = {}

local Controllers = script.Parent
local SkinJoint = require(Controllers:WaitForChild("SkinJoint"))
local BaseBodyLook = require(Controllers:WaitForChild("BaseBodyLook")) -- class base bodies: region colours, head styles
local kitsFolder = Controllers.Parent:WaitForChild("HeroKits")

local AbilityDefinitions: any = nil
local Loadout: any = nil
do
	local shared = ReplicatedStorage:WaitForChild("Shared")
	local ok, defs = pcall(function()
		return require(shared:WaitForChild("AbilityDefinitions"))
	end)
	AbilityDefinitions = if ok then defs else {}
	local ok2, lo = pcall(function()
		return require(shared:WaitForChild("Loadout", 5))
	end)
	Loadout = if ok2 then lo else nil
end

local HALF_TURN = CFrame.Angles(0, math.pi, 0)
local FACE_X = CFrame.Angles(0, -math.pi / 2, 0) -- ToonBody's yaw is the authored +X; the facing frame looks down -Z
local BLEND_TIME = 0.12 -- s: cross-fade between clips
local ACTION_BLEND = 0.08
local SPEED_SMOOTH = 0.1
local STAND_SPEED = 1.4 -- studs/s: below this, Idle
local WALK_RATIO = 0.55 -- of the walk speed reference: below this, Walk
local WALK_CLIP_SPEED = 6.5 -- studs/s the Walk clip's stride is authored for
local RUN_CLIP_SPEED = 17 -- studs/s the Run clip's stride is authored for
-- The Myth Walk / Run clips swing the legs very wide (from the iso camera it read as the hero doing the splits):
-- while walking or running, each leg bone's pose is eased this far from its rest pose toward the clip's.
local STRIDE_CALM = { UpLeg = 0.58, Leg = 0.75, Foot = 0.8 }
local TURN_RATE = 14 -- 1/s: how fast the body turns onto its facing (exponential)
local AIM_HOLD = 0.35 -- s after an attack or cast: keep facing the aim before turning back to the run
local BACKPEDAL_ANGLE = math.rad(110) -- moving this far off the aim while acting: the legs play the stride backwards
-- Strafing while acting (the body keeps facing the aim): there is only a forward stride, so the hips turn the legs
-- onto the way the hero is going (TWIST_LEGS of the angle, at most TWIST_MAX) and the spine turns the chest back
-- onto the aim, spread over its three bones. Backpedalling, the legs turn onto the reverse of the motion instead.
local TWIST_LEGS = 0.85
local TWIST_MAX = math.rad(80)
local TWIST_RATE = 12
local UP = Vector3.yAxis
-- actions that go the way the body moves (not at the aim)
local MOVE_FACING = { Dash = true, Roll = true, Hit = true, Knockdown = true, GetUp = true }
local MOVING_LEGS = 0.35 -- locomotion weight above which an action plays on the upper body only
local HIT_COOLDOWN = 0.45
local KNOCKDOWN_MIN = 0.45 -- s: forced movement at least this long knocks the body down
local DEATH_FADE_AFTER = 0.9 -- s after the Death clip ends
local DEATH_FADE = 0.6
local FAR_DISTANCE = 300 -- studs from the camera: placed, but no bone updates
local GRIP_BONES = { Right = "RightHand", Left = "LeftHand", Weapon = "Weapon", WeaponL = "WeaponL", Head = "Head", Chest = "Spine2" }
-- legs + hips: the locomotion clip keeps these while an action plays on a moving body
local LOWER = {
	Hips = true, LeftUpLeg = true, LeftLeg = true, LeftFoot = true, LeftToeBase = true,
	RightUpLeg = true, RightLeg = true, RightFoot = true, RightToeBase = true,
}
local EMOTE_ROLE: { [string]: string } = {
	wave = "Emote_wave", cheer = "Emote_cheer", dance = "Emote_dance", sit = "Emote_sit", bow = "Emote_bow",
	laugh = "Emote_laugh", point = "Emote_point",
}
local SELF_TARGETING = { SelfBuff = true, SelfArea = true, Counter = true, Barrier = true }
local SLAM_TARGETING = { GroundArea = true, Cone = true, DirectionalLine = true }
local DASH_TARGETING = { TargetedDash = true, DirectionalDash = true }
local MELEE_PRIMARY = { Attack = true }

-- ------------------------------------------------------------------ idle stances, fidgets, combat-ready

local Classes: any = nil
do
	local ok, mod = pcall(function()
		return require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("Classes", 5))
	end)
	Classes = if ok then mod else nil
end

local COMBAT_READY = 5 -- s after the last cast / attack / hit: the combat-ready idle, then it relaxes
local IDLE_IN = 10 -- 1/s: how fast the idle layer comes in when the body stands (and leaves when it moves)
local COMBAT_EASE = 1.6 -- 1/s: into and out of the combat-ready stance
local FIDGET_MIN, FIDGET_MAX = 6, 14 -- s between fidgets while standing idle
-- Additive offsets (radians) in the body's own frame. Spine: + leans forward. Crouch: knee bend. Arm*F: + raises the
-- arm forward, Arm*O: + swings it out to its side. Elbow*: + bends the forearm up. Head: + looks up. Hip: + shifts
-- the weight onto the left leg. Bounce: amplitude of a light on-the-toes bob (crouch, at BounceHz).
type Stance = { [string]: number }
local STANCES: { [string]: Stance } = {
	Guardian = { Spine = 0.05, Crouch = 0.14, ArmLF = 0.5, ArmLO = -0.05, ElbowL = 0.95, ArmRO = 0.1, ElbowR = 0.15, Head = -0.03 },
	Slayer = { Spine = -0.03, Crouch = 0.06, ArmRF = 0.75, ArmRO = 0.45, ElbowR = 1.5, ArmLO = 0.12, ElbowL = 0.2, Hip = 0.03 },
	Shadow = { Spine = 0.2, Crouch = 0.34, ArmLF = 0.3, ArmRF = 0.35, ArmLO = 0.12, ArmRO = 0.12, ElbowL = 0.6, ElbowR = 0.7,
		Head = 0.12, Bounce = 0.06, BounceHz = 1.7 },
	-- (the right hand holds the staff / crossbow / spear: it hovers less than the free left hand)
	Arcanist = { Spine = -0.02, ArmLF = 0.42, ArmRF = 0.18, ArmLO = 0.32, ArmRO = 0.28, ElbowL = 0.95, ElbowR = 0.4,
		Hover = 0.09, Head = 0.02 },
	Oracle = { Spine = -0.05, ArmLO = 0.22, ArmRO = 0.24, ArmLF = 0.12, ElbowL = 0.35, ElbowR = 0.1, Head = 0.07,
		Sway = 0.025 },
	Default = { Crouch = 0.04, ArmLO = 0.05, ArmRO = 0.05 },
}
local COMBAT: { [string]: Stance } = {
	Guardian = { Spine = 0.12, Crouch = 0.26, ArmLF = 0.85, ElbowL = 1.25, ArmRF = 0.35, ElbowR = 0.6, Head = -0.08 },
	Slayer = { Spine = 0.14, Crouch = 0.24, ArmRF = 0.55, ArmRO = 0.2, ElbowR = 0.9, ArmLF = 0.4, ElbowL = 0.7, Head = -0.06 },
	Shadow = { Spine = 0.28, Crouch = 0.42, ArmLF = 0.5, ArmRF = 0.55, ArmLO = 0.18, ArmRO = 0.18, ElbowL = 0.9, ElbowR = 0.9,
		Head = 0.18, Bounce = 0.09, BounceHz = 2.4 },
	Arcanist = { Spine = 0.08, Crouch = 0.16, ArmLF = 0.6, ArmRF = 0.65, ArmLO = 0.3, ArmRO = 0.3, ElbowL = 1.05, ElbowR = 1.05,
		Hover = 0.12 },
	Oracle = { Spine = 0.08, Crouch = 0.16, ArmLF = 0.45, ArmRF = 0.45, ArmLO = 0.3, ArmRO = 0.3, ElbowL = 0.8, ElbowR = 0.8 },
	Default = { Spine = 0.12, Crouch = 0.22, ArmLF = 0.45, ArmRF = 0.5, ElbowL = 0.8, ElbowR = 0.8, Head = -0.05 },
}
-- Fidgets: Length (s) and a function of the eased progress u (0..1) and envelope e (0..1) adding to the offsets.
type Fidget = { Length: number, Apply: (o: Stance, u: number, e: number) -> () }
local FIDGETS: { [string]: Fidget } = {
	Look = { Length = 2.8, Apply = function(o, u, e)
		-- glance one way, then the other, then back
		local yaw = if u < 0.45 then math.sin(u / 0.45 * math.pi / 2) * 0.75 else 0.75 - (u - 0.45) / 0.55 * 1.35
		o.HeadYaw = (o.HeadYaw or 0) + yaw * e
		o.Head = (o.Head or 0) + 0.05 * e
	end },
	Twirl = { Length = 1.5, Apply = function(o, u, e)
		-- the weapon spun once round the forearm
		o.ElbowR = (o.ElbowR or 0) + 0.55 * e
		o.ArmRF = (o.ArmRF or 0) + 0.25 * e
		o.Twirl = (o.Twirl or 0) + math.pi * 2 * math.clamp((u - 0.2) / 0.55, 0, 1) ^ 0.8
	end },
	Check = { Length = 2.4, Apply = function(o, u, e)
		-- weapon raised to the eye and turned to look it over
		o.ArmRF = (o.ArmRF or 0) + 0.75 * e
		o.ElbowR = (o.ElbowR or 0) + 1.1 * e
		o.Wrist = (o.Wrist or 0) + math.sin(u * math.pi * 2) * 0.6 * e
		o.Head = (o.Head or 0) - 0.12 * e
		o.HeadYaw = (o.HeadYaw or 0) - 0.25 * e
	end },
	Stretch = { Length = 2.6, Apply = function(o, _u, e)
		o.ArmLF = (o.ArmLF or 0) + 1.6 * e
		o.ArmRF = (o.ArmRF or 0) + 1.6 * e
		o.ArmLO = (o.ArmLO or 0) + 0.35 * e
		o.ArmRO = (o.ArmRO or 0) + 0.35 * e
		o.ElbowL = (o.ElbowL or 0) - 0.3 * e
		o.ElbowR = (o.ElbowR or 0) - 0.3 * e
		o.Spine = (o.Spine or 0) - 0.16 * e
		o.Head = (o.Head or 0) + 0.2 * e
	end },
	Shift = { Length = 2.4, Apply = function(o, u, e)
		o.Hip = (o.Hip or 0) + math.sin(u * math.pi) * 0.11 * (if u < 0.5 then 1 else 1) * e
		o.Crouch = (o.Crouch or 0) + 0.05 * e
		o.HeadYaw = (o.HeadYaw or 0) + 0.15 * e
	end },
	Roll = { Length = 1.8, Apply = function(o, u, e)
		-- shoulders rolled, neck stretched
		o.Shrug = (o.Shrug or 0) + math.sin(u * math.pi * 2) * 0.12 * e
		o.HeadTilt = (o.HeadTilt or 0) + math.sin(u * math.pi * 2) * 0.22 * e
	end },
}
local FIDGET_NAMES = { "Look", "Twirl", "Check", "Stretch", "Shift", "Roll" }
-- per class: which fidgets it reaches for (weighted by repeats)
local FIDGET_POOL: { [string]: { string } } = {
	Guardian = { "Look", "Look", "Check", "Shift", "Roll", "Stretch" },
	Slayer = { "Twirl", "Twirl", "Check", "Look", "Roll", "Stretch" },
	Shadow = { "Twirl", "Twirl", "Look", "Look", "Shift", "Check" },
	Arcanist = { "Look", "Stretch", "Shift", "Roll", "Check" },
	Oracle = { "Look", "Look", "Stretch", "Shift", "Roll" },
}
local fidgetRng = Random.new()

-- ------------------------------------------------------------------ held weapons

-- Grip corrections, in the bone's own frame (post-multiplied on its Transform). Vex's crossbow was modelled along
-- the grip like a sword blade, so it stood upright in the fist: turned so the stock runs forward along the bone's -Z
-- (the way the fist points in BowShot) with the limbs across the bone's X.
local GRIP: { [string]: { [string]: CFrame } } = {
	Vex = { Weapon = CFrame.fromMatrix(Vector3.zero, Vector3.new(0, -1, 0), Vector3.new(0, 0, -1), Vector3.new(1, 0, 0)) },
}
-- Held props: { Role (bone), From, To (studs along Axis from the fist; From < 0: the part below the fist), Axis (the
-- prop's long axis in the bone's own frame), Pad (studs: its half-thickness, a maul head or a wheel), Pole (a staff /
-- spear: stands upright in the standing idle) }. Measured on the imported meshes (the vertices skinned to the bone,
-- their principal axis and extent; 2026-12-18). Staffs, spears and Lyra's lyre were modelled along the Idle's world
-- up (hero_champs.py idle_up), not the bone's +Y.
local STAFF_UP = Vector3.new(0.453, 0.867, -0.206)
local WEAPONS: { [string]: { { any } } } = {
	Vex = { { Role = "Weapon", From = -0.43, To = 1.54, Axis = Vector3.new(0.021, 0.999, 0.046), Pad = 0.22 } },
	Bront = { { Role = "Weapon", From = -0.78, To = 2.45, Axis = Vector3.new(0.111, 0.994, 0.002), Pad = 0.4 } },
	Nyx = {
		{ Role = "Weapon", From = -0.31, To = 1.36, Axis = Vector3.new(0.043, 0.999, 0.001), Pad = 0.06 },
		{ Role = "WeaponL", From = -0.32, To = 1.36, Axis = Vector3.new(0.042, 0.999, 0.002), Pad = 0.06 },
	},
	Thessa = { { Role = "Weapon", From = -1.67, To = 3.87, Axis = STAFF_UP, Pad = 0.08, Pole = true } },
	Plutus = { { Role = "Weapon", From = -1.67, To = 4.39, Axis = STAFF_UP, Pad = 0.12, Pole = true } },
	Ostra = { { Role = "Weapon", From = -0.38, To = 1.62, Axis = STAFF_UP, Pad = 0.14, Pole = true } },
	Ariadne = { { Role = "Weapon", From = 0.05, To = 1.09, Axis = Vector3.new(-0.059, 0.982, -0.18), Pad = 0.38 } },
	Oren = { { Role = "Weapon", From = -0.31, To = 2.8, Axis = Vector3.new(0.063, 0.998, 0), Pad = 0.06 } },
	Khepri = { { Role = "Weapon", From = -0.92, To = 3.39, Axis = Vector3.yAxis, Pad = 0.28, Pole = true } }, -- (the maul carried head-up)
	Skadi = { { Role = "Weapon", From = -2.37, To = 3.97, Axis = Vector3.new(0.367, 0.928, -0.064), Pad = 0.08, Pole = true } },
	Lyra = { { Role = "WeaponL", From = 0.09, To = 1.1, Axis = Vector3.new(-0.495, 0.836, -0.238), Pad = 0.2 } },
	Liora = { { Role = "Weapon", From = 0.1, To = 0.71, Axis = Vector3.zAxis, Pad = 0.12 } },
	Maren = { { Role = "Weapon", From = 0.0, To = 0.78, Axis = Vector3.new(0.056, 0.243, 0.968), Pad = 0.2 } },
	Tamamo = { { Role = "Weapon", From = -0.21, To = 0.53, Axis = Vector3.new(0.918, 0.396, 0), Pad = 0.35 } },
}
-- What a held prop keeps out of: { bone, end bone (a capsule) or false (a sphere), offset (studs up the bone),
-- radius, lateral offset (two capsules side by side: a torso is wider than it is deep), heavy-build radius }.
local CLEAR_VOLUMES = {
	{ "Head", false, 0.42, 0.5, 0, 0.56 },
	{ "Hips", "Neck", 0, 0.42, 0.15, 0.52 },
	{ "LeftUpLeg", "LeftLeg", 0, 0.24, 0, 0.3 },
	{ "LeftLeg", "LeftFoot", 0, 0.22, 0, 0.28 },
	{ "RightUpLeg", "RightLeg", 0, 0.24, 0, 0.3 },
	{ "RightLeg", "RightFoot", 0, 0.22, 0, 0.28 },
}
local HEAVY_BUILD = { Bront = true, Khepri = true, Mammon = true, Korrin = true }
local GRIP_FREE = 0.3 -- studs from the fist the clearance ignores (the hand is on it)
local WEAPON_EASE_IN = 60 -- 1/s: the clearance turn comes in this fast (a swing must not run through the head first)
local WEAPON_EASE_OUT = 10 -- 1/s: and lets go this fast (no snapping back)
local WEAPON_MAX_TURN = 1.5 -- rad: never turns a weapon further than this about the fist
local CLEAR_RANGE = 160 -- studs from the camera: beyond this the clearance pass is skipped (too small to see)
local HAND_CLEAR = 1.05 -- studs: a weapon hand keeps this far from the head's centre
local HAND_MAX_TURN = 0.9 -- rad: the most the upper arm turns for it
local POLE_LOCK = { Twirl = true, Check = true } -- fidgets that turn the weapon itself: a pole follows the wrist
-- an upright staff leans a little out to its side (more would swing its foot into the legs: it pivots on the fist)
-- and forward on the move
local POLE_LEAN_OUT, POLE_LEAN_FWD, POLE_LEAN_RUN = 0.1, -0.04, 0.3

-- ------------------------------------------------------------------ kits

local clipSet: any = nil
local clipBoneIndex: { [string]: number } = {}
local prepared: { [string]: any } = {}

local function loadClips()
	if clipSet ~= nil then
		return clipSet
	end
	local module = kitsFolder:FindFirstChild("HeroClips")
	local ok, result = false, nil
	if module and module:IsA("ModuleScript") then
		ok, result = pcall(require, module)
	end
	clipSet = if ok and type(result) == "table" then result else false
	if clipSet then
		for i, name in clipSet.Bones do
			clipBoneIndex[name] = i
		end
	end
	return clipSet
end

local function meshesFolder(): Instance?
	local root = ReplicatedStorage:FindFirstChild("VfxMeshes")
	return root and root:FindFirstChild("Heroes")
end

local function cf7(v): CFrame
	return CFrame.new(v[1], v[2], v[3], v[4], v[5], v[6], v[7])
end

local function mainMeshPart(root: Instance, name: string): MeshPart?
	if root:IsA("MeshPart") then
		return root
	end
	local named = root:FindFirstChild(name, true)
	if named and named:IsA("MeshPart") then
		return named
	end
	return root:FindFirstChildWhichIsA("MeshPart", true)
end

local function findBones(root: Instance, kit): { Bone? }
	local byName: { [string]: Bone } = {}
	for _, d in root:GetDescendants() do
		if d:IsA("Bone") then
			byName[d.Name] = d
		end
	end
	local out = {}
	local prefix = kit.HeroId .. "_"
	for i, name in kit.Bones do
		out[i] = byName[name] or byName[string.sub(name, #prefix + 1)]
	end
	return out
end

local function restInPart(bone: Bone, main: BasePart): CFrame
	local chain = bone.CFrame
	local p = bone.Parent
	while p and p:IsA("Bone") do
		chain = p.CFrame * chain
		p = p.Parent
	end
	local holder = if p and p:IsA("BasePart") then p else main
	return main.CFrame:ToObjectSpace(holder.CFrame * chain)
end

-- Kit + import checks for one champion (nil: no kit, or its mesh isn't imported yet).
local function prepare(champ: string)
	local cached = prepared[champ]
	if cached then
		return cached
	elseif cached == false then
		return nil
	end
	local clips = loadClips()
	local module = kitsFolder:FindFirstChild(champ)
	if not clips or not module or not module:IsA("ModuleScript") then
		prepared[champ] = false
		return nil
	end
	local folder = meshesFolder()
	local template = folder and folder:FindFirstChild(champ)
	if not template then
		return nil -- may be imported later: look again next time
	end
	local ok, kit = pcall(require, module)
	if not ok or type(kit) ~= "table" then
		prepared[champ] = false
		warn(`[HeroBody] {champ}: bad HeroKit ({kit})`)
		return nil
	end
	local main = mainMeshPart(template, champ)
	if not main then
		prepared[champ] = false
		warn(`[HeroBody] {champ}: no MeshPart in VfxMeshes.Heroes.{champ}`)
		return nil
	end
	local n = #kit.Bones
	local rest, restWorld = table.create(n), table.create(n)
	local track = table.create(n) -- kit bone -> HeroClips track index
	local lower = table.create(n)
	local prefix = kit.HeroId .. "_"
	for i = 1, n do
		rest[i] = cf7(kit.Rest[i])
		local p = kit.Parents[i]
		restWorld[i] = if p > 0 then restWorld[p] * rest[i] else rest[i]
		local bare = string.sub(kit.Bones[i], #prefix + 1)
		track[i] = clipBoneIndex[bare] or 0
		lower[i] = LOWER[bare] == true
	end
	local info = { Kit = kit, Template = template, G = CFrame.identity, Conj = {}, Dense = {}, Track = track, Lower = lower }
	-- G: model space -> MeshPart space; K: per-bone local axis difference (MobBody.prepare)
	local bones = findBones(template, kit)
	local imported = {}
	local sumA, sumB, count = Vector3.zero, Vector3.zero, 0
	for i = 1, n do
		local b = bones[i]
		if b then
			imported[i] = restInPart(b, main)
			sumA += restWorld[i].Position
			sumB += imported[i].Position
			count += 1
		end
	end
	if count < n then
		warn(`[HeroBody] {champ}: {n - count} of {n} kit bones are missing from the imported mesh`)
	end
	if count > 0 then
		local best, bestErr = CFrame.identity, math.huge
		for _, rot in { CFrame.identity, HALF_TURN } do
			local t = sumB / count - rot:VectorToWorldSpace(sumA / count)
			local g = CFrame.new(t) * rot
			local err = 0
			for i = 1, n do
				if imported[i] then
					err += ((g * restWorld[i]).Position - imported[i].Position).Magnitude
				end
			end
			if err < bestErr then
				best, bestErr = g, err
			end
		end
		info.G = best
		if bestErr / count > 0.05 then
			warn(`[HeroBody] {champ}: imported bones are {string.format("%.2f", bestErr / count)} studs off the kit's rest pose`)
		end
		for i = 1, n do
			if imported[i] then
				local k = (best * restWorld[i]):ToObjectSpace(imported[i]).Rotation
				local _, angle = k:ToAxisAngle()
				if math.abs(angle) > 1e-3 then
					info.Conj[i] = k
				end
			end
		end
	end
	prepared[champ] = info
	return info
end

-- Per-frame Transforms of one clip for one kit (expanded once).
local function denseClip(info, clipName: string)
	local dense = info.Dense[clipName]
	if dense then
		return dense
	end
	local clip = clipSet and clipSet.Clips[clipName]
	if not clip then
		return nil
	end
	local frames = clip.Frames
	local tracks = {}
	for i = 1, #info.Kit.Bones do
		local keys = info.Track[i] > 0 and clip.Keys[info.Track[i]]
		if keys then
			local count = #keys // 8
			local cfs, fs = table.create(count), table.create(count)
			for k = 0, count - 1 do
				local o = k * 8
				fs[k + 1] = keys[o + 1]
				cfs[k + 1] = CFrame.new(keys[o + 2], keys[o + 3], keys[o + 4], keys[o + 5], keys[o + 6], keys[o + 7], keys[o + 8])
			end
			local conj = info.Conj[i]
			local out = table.create(frames)
			local seg = 1
			for f = 0, frames - 1 do
				while seg < count and fs[seg + 1] < f do
					seg += 1
				end
				local cf
				if count == 1 or f <= fs[1] then
					cf = cfs[1]
				elseif seg >= count then
					cf = cfs[count]
				else
					local fa, fb = fs[seg], fs[seg + 1]
					cf = cfs[seg]:Lerp(cfs[seg + 1], (f - fa) / math.max(fb - fa, 1e-6))
				end
				if conj then
					cf = conj:Inverse() * cf * conj
				end
				out[f + 1] = cf
			end
			tracks[i] = out
		end
	end
	dense = { Fps = clip.Fps, Frames = frames, Loop = clip.Loop, Length = clip.Length, Tracks = tracks }
	info.Dense[clipName] = dense
	return dense
end

local function clipOf(role: string): string?
	return clipSet and clipSet.Roles[role] or nil
end

local function lengthOf(clipName: string): number
	local c = clipSet and clipSet.Clips[clipName]
	return c and c.Length or 0
end

local function impactOf(clipName: string): number
	local i = clipSet and clipSet.Impacts and clipSet.Impacts[clipName]
	return if typeof(i) == "number" then i else lengthOf(clipName) * 0.45
end

-- ------------------------------------------------------------------ bodies

local idleLayer: (any, boolean, number, number) -> ()
local holdWeapons: (any) -> ()

local function smoothstep(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

type Action = { Clip: string, Start: number, Rate: number, Ends: number, Upper: boolean, Ability: string? }

local bodies: { [Model]: any } = {}
local moveParts: { BasePart } = {}
local moveCFrames: { CFrame } = {}

local function cosmetic(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.CastShadow = true
end

local function createBody(model: Model, champ: string, info)
	local clone = info.Template:Clone()
	local visual: Model
	if clone:IsA("Model") then
		visual = clone
	else
		visual = Instance.new("Model")
		clone.Parent = visual
	end
	visual.Name = "HeroBody"
	local main = mainMeshPart(visual, champ) :: MeshPart
	-- bind each skinned mesh to the part holding its bones (else it ignores them and stays in its T-pose)
	SkinJoint.Bind(visual)
	local body = {
		Model = model,
		Champion = champ,
		Info = info,
		Visual = visual,
		Main = main,
		Parts = {},
		Base = {} :: { [BasePart]: number }, -- template transparency: the rig's RootPart is 1 and stays hidden
		Offsets = {},
		Bones = findBones(visual, info.Kit),
		GInv = info.G:Inverse(),
		Last = {},
		Blend = nil,
		BlendAt = 0,
		BlendTime = BLEND_TIME,
		Key = "",
		Clip = nil,
		ClipStart = 0,
		LoopT = math.random() * 4,
		IdleRate = 0.9 + math.random() * 0.2, -- the Idle clip's tempo: no two bodies breathe in step
		IdleW = 0,
		CombatW = 0,
		CombatAt = -math.huge,
		NextFidget = os.clock() + FIDGET_MIN + math.random() * (FIDGET_MAX - FIDGET_MIN),
		Fidget = nil :: any,
		LastFidget = nil :: string?,
		WeaponFix = {} :: { [string]: CFrame },
		Speed = 0,
		PrevPos = nil,
		Action = nil :: Action?,
		HitAt = -math.huge,
		DeathAt = nil,
		DownedAt = nil,
		Frozen = nil,
		Look = "",
		Fade = -1,
		EmoteId = nil,
		EmoteAt = 0,
		Feet = nil,
		Yaw = nil,
	}
	for _, d in visual:GetDescendants() do
		if d:IsA("BasePart") then
			cosmetic(d)
			body.Base[d] = d.Transparency
			table.insert(body.Parts, d)
			table.insert(body.Offsets, main.CFrame:ToObjectSpace(d.CFrame))
		end
	end
	local byRole = {}
	for role, bare in GRIP_BONES do
		for i, name in info.Kit.Bones do
			if name == champ .. "_" .. bare then
				byRole[role] = body.Bones[i]
			end
		end
	end
	body.Grips = byRole
	visual.Parent = model -- inside the character: its Highlight (status glows, hit flashes) covers the body
	return body
end

local function destroyBody(body)
	if body.Visual then
		body.Visual:Destroy()
	end
end

-- Samples `clipName` at time t into out[i] (bone Transforms); `mask`: only bones where mask(i) is true.
local function sample(body, clipName: string, t: number, out: { CFrame }, mask: ((number) -> boolean)?)
	local clip = denseClip(body.Info, clipName)
	if not clip then
		return false
	end
	local f = t * clip.Fps
	local last = clip.Frames - 1
	if clip.Loop and last > 0 then
		f %= last
	else
		f = math.clamp(f, 0, last)
	end
	local i0 = math.floor(f)
	local i1 = math.min(i0 + 1, last)
	local u = f - i0
	for i in body.Bones do
		if mask and not mask(i) then
			continue
		end
		local track = clip.Tracks[i]
		out[i] = if track then track[i0 + 1]:Lerp(track[i1 + 1], u) else CFrame.identity
	end
	return true
end

local scratch: { CFrame } = {}

-- ToonBody's yaw convention (authored +X turned onto the direction).
local function yawOfDir(d: Vector3): number
	return math.atan2(-d.X, -d.Z) + math.pi / 2
end

local function wrapAngle(a: number): number
	return (a + math.pi) % (2 * math.pi) - math.pi
end

local function setClip(body, key: string, now: number, blendTime: number?)
	if body.Key ~= key then
		if body.Key ~= "" then
			body.Blend, body.BlendAt = table.clone(body.Last), now
			body.BlendTime = blendTime or BLEND_TIME
		end
		body.Key = key
	end
end

local function apply(body, now: number)
	local blend = body.Blend
	local w = 1
	if blend then
		w = math.clamp((now - body.BlendAt) / body.BlendTime, 0, 1)
		if w >= 1 then
			body.Blend = nil
			blend = nil
		end
	end
	for i, bone in body.Bones do
		local cf = scratch[i] or CFrame.identity
		if blend then
			cf = (blend[i] or CFrame.identity):Lerp(cf, w)
		end
		body.Last[i] = cf
		if bone then
			bone.Transform = cf
		end
	end
end

-- Narrows the walk / run stride (STRIDE_CALM): the sampled leg poses in `scratch` eased toward the rest pose.
local function calmStride(body)
	local list = body.StrideCalm
	if not list then
		list = {}
		for i, n in body.Info.Kit.Bones do
			local bare = string.match(n, "_([%w]+)$") or n
			for suffix, k in STRIDE_CALM do
				if bare == "Left" .. suffix or bare == "Right" .. suffix then
					table.insert(list, { i, k })
				end
			end
		end
		body.StrideCalm = list
	end
	for _, entry in list do
		local cf = scratch[entry[1]]
		if cf then
			scratch[entry[1]] = CFrame.identity:Lerp(cf, entry[2])
		end
	end
end

-- Turns a posed bone about the world's up axis by `angle` (on top of the clip's pose), its children with it.
local function twistBone(body, name: string, angle: number)
	local i = clipBoneIndex[name]
	local bone = i and body.Bones[i]
	if not bone then
		return
	end
	local axis = bone.TransformedWorldCFrame.Rotation:VectorToObjectSpace(UP)
	bone.Transform = bone.Transform * CFrame.fromAxisAngle(axis, angle)
end

-- A body's bone by its bare name. By name, not by HeroClips' index: a kit without the WeaponL bone (all but Nyx and
-- Lyra) or the Weapon bone (Korrin, Mammon, Lyra) numbers every bone after it one lower than HeroClips does.
local function boneOf(body, name: string): Bone?
	local map = body.ByName
	if not map then
		map = {}
		local prefix = body.Info.Kit.HeroId .. "_"
		for i, n in body.Info.Kit.Bones do
			map[if string.sub(n, 1, #prefix) == prefix then string.sub(n, #prefix + 1) else n] = body.Bones[i]
		end
		body.ByName = map
	end
	return map[name]
end

-- Turns a posed bone about a WORLD axis through its own origin by `angle`, its children with it.
local function rotBone(bone: Bone?, axisWorld: Vector3, angle: number)
	if not bone or math.abs(angle) < 1e-4 then
		return
	end
	local axis = bone.TransformedWorldCFrame.Rotation:VectorToObjectSpace(axisWorld)
	bone.Transform = bone.Transform * CFrame.fromAxisAngle(axis, angle)
end

local function classOf(body): string
	local cached = body.ClassId
	if cached == nil then
		cached = body.Info.Kit.Class or (Classes and Classes.ForChampion(body.Champion)) or "Default"
		body.ClassId = cached
	end
	return cached
end

local stanceOut: Stance = {}
-- The standing idle layer: class stance (or the combat-ready one), breathing, fidgets. `standing`: the Idle clip
-- is what plays (the layer fades out otherwise, as fast as the clip cross-fades).
idleLayer = function(body, standing: boolean, clock: number, dt: number)
	local k = 1 - math.exp(-dt * IDLE_IN)
	body.IdleW += ((if standing then 1 else 0) - body.IdleW) * k
	local combat = clock - body.CombatAt < COMBAT_READY
	body.CombatW += ((if combat then 1 else 0) - body.CombatW) * (1 - math.exp(-dt * COMBAT_EASE))
	if not standing then
		-- a fidget never resumes mid-way after walking off; the next one waits a while
		if body.Fidget then
			body.Fidget = nil
		end
		body.NextFidget = math.max(body.NextFidget, clock + FIDGET_MIN * 0.5)
	end
	local w = body.IdleW
	if w < 0.01 then
		return
	end
	local class = classOf(body)
	local calm = STANCES[class] or STANCES.Default
	local guard = COMBAT[class] or COMBAT.Default
	local cw = body.CombatW
	local o = stanceOut
	table.clear(o)
	for name, v in calm do
		o[name] = v * (1 - cw)
	end
	for name, v in guard do
		o[name] = (o[name] or 0) + v * cw
	end
	-- fidgets: only calm and standing
	local f = body.Fidget
	if standing and not f and clock >= body.NextFidget and cw < 0.2 then
		local pool = FIDGET_POOL[class] or FIDGET_NAMES
		local pick = pool[fidgetRng:NextInteger(1, #pool)]
		for _ = 1, 4 do
			if pick ~= body.LastFidget then
				break
			end
			pick = pool[fidgetRng:NextInteger(1, #pool)]
		end
		body.LastFidget = pick
		f = { Name = pick, Start = clock, Length = FIDGETS[pick].Length * (0.85 + fidgetRng:NextNumber() * 0.3) }
		body.Fidget = f
	end
	if f then
		local u = (clock - f.Start) / f.Length
		if u >= 1 or cw >= 0.2 then
			body.Fidget = nil
			body.NextFidget = clock + FIDGET_MIN + fidgetRng:NextNumber() * (FIDGET_MAX - FIDGET_MIN)
		else
			local e = math.min(smoothstep(u / 0.2), smoothstep((1 - u) / 0.22))
			FIDGETS[f.Name].Apply(o, smoothstep(u), e)
		end
	end
	-- breathing and the slow sways (phase from the body's own tempo)
	local t = clock * body.IdleRate + body.LoopT
	local breathHz = 0.3 + 0.18 * cw
	local breath = math.sin(t * math.pi * 2 * breathHz)
	o.Spine = (o.Spine or 0) + breath * 0.022
	o.Shrug = (o.Shrug or 0) + breath * 0.03
	o.Hip = (o.Hip or 0) + math.sin(t * math.pi * 2 / 6.3) * (0.02 + (o.Sway or 0))
	if o.Bounce then
		o.Crouch = (o.Crouch or 0) + (0.5 + 0.5 * math.sin(t * math.pi * 2 * (o.BounceHz or 1.7))) * o.Bounce
	end
	if o.Hover then
		local h = math.sin(t * math.pi * 2 * 0.45) * o.Hover
		o.ElbowL = (o.ElbowL or 0) + h
		o.ElbowR = (o.ElbowR or 0) - h * 0.8
	end

	-- the body's frame from its shoulders (the Idle stance stands turned to its facing)
	local armL, armR = boneOf(body, "LeftArm"), boneOf(body, "RightArm")
	if not armL or not armR then
		return
	end
	local across = armR.TransformedWorldCFrame.Position - armL.TransformedWorldCFrame.Position
	across = Vector3.new(across.X, 0, across.Z)
	if across.Magnitude < 1e-3 then
		return
	end
	local right = across.Unit
	local fwd = UP:Cross(right)

	-- hips: weight shift; legs: knee bend (the hips come down with it so the feet stay planted)
	local hips = boneOf(body, "Hips")
	local crouch = (o.Crouch or 0) * w
	if hips then
		local legLen = (tonumber(body.Info.Kit.Height) or 5.5) * 0.24
		local drop = legLen * 2 * (1 - math.cos(crouch))
		local shift = (o.Hip or 0) * w
		local cf = hips.TransformedWorldCFrame
		hips.Transform = hips.Transform * CFrame.new(cf.Rotation:VectorToObjectSpace(Vector3.new(0, -drop, 0) + right * (-shift * 0.6)))
		rotBone(hips, fwd, shift)
	end
	if math.abs(crouch) > 1e-3 then
		for _, side in { "Left", "Right" } do
			rotBone(boneOf(body, side .. "UpLeg"), right, crouch)
			rotBone(boneOf(body, side .. "Leg"), right, -crouch * 2)
			rotBone(boneOf(body, side .. "Foot"), right, crouch)
		end
	end
	-- spine lean and breathing (spread over three bones), counter the hip shift
	local lean = -(o.Spine or 0) * w / 3
	local counter = -(o.Hip or 0) * w * 0.5
	for _, name in { "Spine", "Spine1", "Spine2" } do
		local bone = boneOf(body, name)
		rotBone(bone, right, lean)
		rotBone(bone, fwd, counter / 3)
	end
	-- shoulders (shrug), arms, elbows
	local shrug = (o.Shrug or 0) * w
	rotBone(boneOf(body, "LeftShoulder"), fwd, shrug)
	rotBone(boneOf(body, "RightShoulder"), fwd, -shrug)
	rotBone(armL, right, (o.ArmLF or 0) * w)
	rotBone(armL, fwd, (o.ArmLO or 0) * w)
	rotBone(armR, right, (o.ArmRF or 0) * w)
	rotBone(armR, fwd, -(o.ArmRO or 0) * w)
	rotBone(boneOf(body, "LeftForeArm"), right, (o.ElbowL or 0) * w)
	rotBone(boneOf(body, "RightForeArm"), right, (o.ElbowR or 0) * w)
	-- wrist turn / twirl about the forearm's own line
	local spin = ((o.Wrist or 0) + (o.Twirl or 0)) * w
	if math.abs(spin) > 1e-3 then
		local fore, hand = boneOf(body, "RightForeArm"), boneOf(body, "RightHand")
		if fore and hand then
			local line = hand.TransformedWorldCFrame.Position - fore.TransformedWorldCFrame.Position
			if line.Magnitude > 1e-3 then
				rotBone(hand, line.Unit, spin)
			end
		end
	end
	-- head: look up / down, turn, tilt (shared with the neck)
	local neck, head = boneOf(body, "Neck"), boneOf(body, "Head")
	local pitch = (o.Head or 0) * w
	local yaw = (o.HeadYaw or 0) * w
	local tilt = (o.HeadTilt or 0) * w
	rotBone(neck, right, pitch * 0.4)
	rotBone(neck, UP, yaw * 0.4)
	rotBone(head, right, pitch * 0.6)
	rotBone(head, UP, yaw * 0.6)
	rotBone(head, fwd, tilt)
end

local function segmentClear(p: Vector3, dir: Vector3, len: number, c: Vector3, r: number): number
	-- the angle (rad) the segment p + dir * [GRIP_FREE, len] must turn about p, away from c, to clear the sphere (c, r)
	local d = c - p
	local dist = d.Magnitude
	if len <= GRIP_FREE or dist <= r * 1.02 or dist > len + r then
		return 0
	end
	local along = d:Dot(dir)
	local t = math.clamp(along, GRIP_FREE, len)
	if (p + dir * t - c).Magnitude >= r then
		return 0
	end
	local theta = math.acos(math.clamp(along / dist, -1, 1))
	local need = math.asin(math.clamp(r / dist, 0, 1))
	if along > len then
		-- the sphere sits past the tip: only the tip has to clear it
		local tip = (dist * dist + len * len - r * r) / (2 * dist * len)
		need = math.acos(math.clamp(tip, -1, 1))
	end
	return math.max(need - theta, 0)
end

-- The point of segment a-b nearest the ray p + dir * [0, len].
local function nearestOnSegment(a: Vector3, b: Vector3, p: Vector3, dir: Vector3, len: number): Vector3
	local ab = b - a
	local w = a - p
	local aa, bb, ab2 = ab:Dot(ab), 1, ab:Dot(dir)
	local denom = aa * bb - ab2 * ab2
	local s, t = 0, 0
	if denom > 1e-6 then
		s = math.clamp((ab2 * dir:Dot(w) - bb * ab:Dot(w)) / denom, 0, 1)
	end
	t = math.clamp((a + ab * s - p):Dot(dir), 0, len)
	s = if aa > 1e-6 then math.clamp((p + dir * t - a):Dot(ab) / aa, 0, 1) else 0
	return a + ab * s
end

-- The volumes held props keep out of this frame: { centre or capsule end a, end b (or nil), radius }.
local volumeScratch: { { any } } = {}
local function clearVolumes(body, pad: number)
	table.clear(volumeScratch)
	local heavy = HEAVY_BUILD[body.Champion] == true
	local la, ra = boneOf(body, "LeftArm"), boneOf(body, "RightArm")
	local across = if la and ra then ra.TransformedWorldCFrame.Position - la.TransformedWorldCFrame.Position else Vector3.xAxis
	for _, v in CLEAR_VOLUMES do
		local bone = boneOf(body, v[1])
		if not bone then
			continue
		end
		local cf = bone.TransformedWorldCFrame
		local r = (if heavy then v[6] else v[4]) + pad
		if not v[2] then
			table.insert(volumeScratch, { cf * Vector3.new(0, v[3], 0), nil, r })
		else
			local other = boneOf(body, v[2])
			if other then
				local a, b = cf.Position, other.TransformedWorldCFrame.Position
				if v[5] > 0 then
					local side = across.Unit * (v[5] * (if heavy then 1.4 else 1))
					table.insert(volumeScratch, { a + side, b + side, r })
					table.insert(volumeScratch, { a - side, b - side, r })
				else
					table.insert(volumeScratch, { a, b, r })
				end
			end
		end
	end
	return volumeScratch
end

-- Held weapons, every frame after the clip and the idle layer:
--  1. the grip correction (GRIP), and the weapon hand kept out of the face (HAND_CLEAR);
--  2. a pole (staff, spear) stands upright in the fist while the body stands idle, except while a fidget turns it;
--  3. the clearance: per held prop, the smallest turn about the fist that keeps it out of the head, the torso and
--     the legs (the prop's measured length and thickness), eased in fast and out slowly so it never pops.
-- A body's held props: WEAPONS by champion, else the kit's own (the per-class base kits carry
-- `Weapons = { { role, from, to, axis } }`, base_to_roblox.py): a long prop modelled off the bone's +Y (a staff along
-- the Idle's up) is a pole.
local function weaponsOf(body): { { any } }?
	local list = WEAPONS[body.Champion]
	if list then
		return list
	end
	if body.KitWeapons == nil then
		local raw = body.Info.Kit.Weapons
		local out = false :: any
		if type(raw) == "table" and #raw > 0 then
			out = {}
			for _, w in raw do
				local axis = if typeof(w[4]) == "Vector3" and w[4].Magnitude > 1e-3 then w[4].Unit else Vector3.yAxis
				local from, to = tonumber(w[2]) or 0, tonumber(w[3]) or 1
				table.insert(out, {
					Role = w[1], From = from, To = to, Axis = axis, Pad = 0.12,
					Pole = to - from > 3 and axis.Y < 0.95,
				})
			end
		end
		body.KitWeapons = out
	end
	return body.KitWeapons or nil
end

holdWeapons = function(body)
	local grips = GRIP[body.Champion]
	if grips then
		for role, fix in grips do
			local bone = body.Grips[role]
			if bone then
				bone.Transform = bone.Transform * fix
			end
		end
	end
	local list = weaponsOf(body)
	if not list then
		return
	end
	local dt = body.LastDt or 0
	-- 1b. a weapon hand never comes into the face: some shared clips (CastTwoHand, the Check fidget) bring the fist
	-- right up to it, which with a staff or a crossbow in it runs the prop through the head. The upper arm turns
	-- about the shoulder just enough to keep the fist HAND_CLEAR from the head's centre.
	local head = boneOf(body, "Head")
	if head then
		local hc = head.TransformedWorldCFrame * Vector3.new(0, 0.42, 0)
		local done = {}
		for _, wpn in list do
			local side = if wpn.Role == "WeaponL" then "Left" else "Right"
			if done[side] then
				continue
			end
			done[side] = true
			local arm, hand = boneOf(body, side .. "Arm"), boneOf(body, side .. "Hand")
			if not arm or not hand then
				continue
			end
			local s = arm.TransformedWorldCFrame
			local h = hand.TransformedWorldCFrame.Position
			local reach = h - s.Position
			local turn = CFrame.identity
			local k = reach:Cross(hc - s.Position)
			if (h - hc).Magnitude < HAND_CLEAR and k.Magnitude > 1e-4 then
				-- the smallest turn (in steps) that takes the fist out to HAND_CLEAR, the fist swinging round the
				-- shoulder away from the head
				local axis = k.Unit
				local angle = HAND_MAX_TURN
				for step = 1, 18 do
					local a = HAND_MAX_TURN * step / 18
					if (s.Position + CFrame.fromAxisAngle(axis, -a):VectorToWorldSpace(reach) - hc).Magnitude >= HAND_CLEAR then
						angle = a
						break
					end
				end
				turn = CFrame.fromAxisAngle(axis, -angle)
			end
			local target = s.Rotation:Inverse() * turn * s.Rotation
			local current = body.WeaponFix[side] or CFrame.identity
			local _, want = target:ToAxisAngle()
			local _, had = current:ToAxisAngle()
			current = current:Lerp(target, 1 - math.exp(-dt * (if want > had then WEAPON_EASE_IN else WEAPON_EASE_OUT)))
			body.WeaponFix[side] = current
			local _, a = current:ToAxisAngle()
			if a > 1e-3 then
				arm.Transform = arm.Transform * current
			end
		end
	end
	-- 2. poles: a staff or spear stands upright in the fist while the body stands idle, walks or runs (the
	-- shared clips swing the fist about for a sword; a 2-metre staff waving level with it looks wrong and runs
	-- through the legs), leaning a little out to the fist's side and forward (more on the move). Attacks and casts
	-- keep the clip's own swing; so do the fidgets that turn the weapon (Twirl, Check).
	local carrying = body.Key == "L:" .. (clipOf("Run") or "Run") or body.Key == "L:" .. (clipOf("Walk") or "Walk")
	body.PoleCarry = (body.PoleCarry or 0) + ((if carrying then 1 else 0) - (body.PoleCarry or 0)) * (1 - math.exp(-dt * 10))
	local f = body.Fidget
	local idleW = body.IdleW
	if f and POLE_LOCK[f.Name] then
		local u = (os.clock() - f.Start) / f.Length
		idleW *= 1 - math.min(smoothstep(u / 0.2), smoothstep((1 - u) / 0.22))
	end
	local lockW = math.max(idleW, body.PoleCarry)
	local leanFwd = POLE_LEAN_FWD + (POLE_LEAN_RUN - POLE_LEAN_FWD) * body.PoleCarry
	if lockW > 0.01 then
		local la, ra, hips = boneOf(body, "LeftArm"), boneOf(body, "RightArm"), boneOf(body, "Hips")
		local across = if la and ra then ra.TransformedWorldCFrame.Position - la.TransformedWorldCFrame.Position else nil
		across = across and Vector3.new(across.X, 0, across.Z)
		if across and hips and across.Magnitude > 1e-3 then
			local right = across.Unit
			local fwd = UP:Cross(right)
			local centre = hips.TransformedWorldCFrame.Position
			for _, wpn in list do
				local bone = wpn.Pole and body.Grips[wpn.Role]
				if bone then
					local cf = bone.TransformedWorldCFrame
					-- out to the fist's side (sideways only: a fist held forward must not tip the staff at the face)
					local out = if (cf.Position - centre):Dot(right) >= 0 then right else -right
					local want = (UP + out * POLE_LEAN_OUT + fwd * leanFwd).Unit
					local now = cf:VectorToWorldSpace(wpn.Axis)
					local k = now:Cross(want)
					local angle = math.asin(math.clamp(k.Magnitude, 0, 1))
					if now:Dot(want) < 0 then
						angle = math.pi - angle
					end
					if k.Magnitude > 1e-4 and angle > 1e-3 then
						local turn = CFrame.fromAxisAngle(k.Unit, angle * lockW)
						bone.Transform = bone.Transform * (cf.Rotation:Inverse() * turn * cf.Rotation)
					end
				end
			end
		end
	end
	-- 3. clearance
	for _, wpn in list do
		local role = wpn.Role
		local bone = body.Grips[role]
		if not bone then
			continue
		end
		local volumes = clearVolumes(body, wpn.Pad)
		local cf = bone.TransformedWorldCFrame
		local p = cf.Position
		local ax = cf:VectorToWorldSpace(wpn.Axis)
		local turn = CFrame.identity -- world rotation about the fist
		for _ = 1, 3 do
			local any = false
			for _, half in { 1, -1 } do
				local len = if half > 0 then wpn.To else -wpn.From
				if len <= GRIP_FREE then
					continue
				end
				for _, v in volumes do
					local dir = turn:VectorToWorldSpace(ax) * half
					local c = if v[2] then nearestOnSegment(v[1], v[2], p, dir, len) else v[1]
					local need = segmentClear(p, dir, len, c, v[3])
					if need > 0 then
						local k = dir:Cross(c - p)
						if k.Magnitude > 1e-4 then
							turn = CFrame.fromAxisAngle(k.Unit, -(need + 0.03)) * turn
							any = true
						end
					end
				end
			end
			if not any then
				break
			end
		end
		-- clamp, then into the bone's frame (about the fist) and eased
		local axis, angle = turn:ToAxisAngle()
		if angle > WEAPON_MAX_TURN then
			turn = CFrame.fromAxisAngle(axis, WEAPON_MAX_TURN)
			angle = WEAPON_MAX_TURN
		end
		local target = cf.Rotation:Inverse() * turn * cf.Rotation
		local current = body.WeaponFix[role] or CFrame.identity
		local _, had = current:ToAxisAngle()
		local rate = if angle > math.abs(had) then WEAPON_EASE_IN else WEAPON_EASE_OUT
		current = current:Lerp(target, 1 - math.exp(-dt * rate))
		body.WeaponFix[role] = current
		local _, a = current:ToAxisAngle()
		if math.abs(a) > 1e-3 then
			bone.Transform = bone.Transform * current
		end
	end
end

local function setLook(body, opacity: number, tint: Color3)
	local key = string.format("%.2f/%s", opacity, tostring(tint))
	if key == body.Look then
		return
	end
	body.Look = key
	body.Opacity = opacity
	for _, p in body.Parts do
		p.Transparency = math.max(1 - opacity, body.Base[p] or 0)
		if p:IsA("MeshPart") then
			local region = body.PartTint and body.PartTint[p] -- a base body's region colour (BaseBodyLook)
			p.Color = if region then Color3.new(region.R * tint.R, region.G * tint.G, region.B * tint.B) else tint
		end
	end
end

local function statusActive(model: Model, status: string, serverNow: number): boolean
	local endsAt = model:GetAttribute("Status_" .. status)
	return typeof(endsAt) == "number" and endsAt > serverNow
end

local function walkRef(model: Model): number
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.WalkSpeed > 4 then
		return math.max(humanoid.WalkSpeed, 10)
	end
	local speed = model:GetAttribute("MoveSpeed")
	return if typeof(speed) == "number" and speed > 4 then speed else 16
end

local function startAction(body, clipName: string?, start: number, rate: number, ability: string?)
	if not clipName or not clipSet or not clipSet.Clips[clipName] then
		return
	end
	local len = lengthOf(clipName)
	body.Action = {
		Clip = clipName,
		Start = start,
		Rate = rate,
		Ends = start + len / rate,
		Upper = false,
		Ability = ability,
	}
end

-- One frame for one character (ToonBody's step). state: Feet (Vector3), Yaw (ToonBody convention), Pose ({ Offset,
-- Scale, Yaw }?), Alive, Downed, Opacity (0..1), Tint (Color3).
function HeroBody.Draw(model: Model, champ: string, state: any)
	local info = prepare(champ)
	if not info then
		return false
	end
	local body = bodies[model]
	if body and body.Champion ~= champ then
		destroyBody(body)
		bodies[model] = nil
		body = nil
	end
	if not body then
		body = createBody(model, champ, info)
		bodies[model] = body
	end
	local clock = os.clock()
	local serverNow = workspace:GetServerTimeNow()
	local dt = math.clamp(clock - (body.LastClock or clock), 0, 0.1)
	body.LastClock = clock
	body.LastDt = dt

	-- feet, facing, speed
	local feet: Vector3 = state.Feet
	local pose = state.Pose
	local yaw: number = (pose and pose.Yaw) or state.Yaw
	if state.Alive or state.Downed then
		body.Feet, body.Yaw = feet, yaw
	else
		feet, yaw = body.Feet or feet, body.Yaw or yaw -- a dead body stays where it fell
	end
	local prev = body.PrevPos
	body.PrevPos = feet
	if prev and dt > 0 then
		local d = Vector3.new(feet.X - prev.X, 0, feet.Z - prev.Z)
		local speed = d.Magnitude / dt
		if speed > 150 then
			speed = 0
		end
		body.Speed += (speed - body.Speed) * (1 - math.exp(-dt / SPEED_SMOOTH))
		if d.Magnitude > 0.02 then
			body.MoveDir = d.Unit
		end
	end
	local owner = Players:GetPlayerFromCharacter(model)

	-- the clip state machine
	local key, clipName, t
	local loco: string? = nil
	local locoT = 0
	local frozen = false
	if not state.Alive and not state.Downed then
		body.DeathAt = body.DeathAt or clock
		body.Action = nil
		clipName = clipOf("Death") or "Death"
		key, t = "Death", clock - body.DeathAt
	else
		body.DeathAt = nil
	end
	if not key and state.Downed then
		body.DownedAt = body.DownedAt or clock
		body.Action = nil
		local progress = model:GetAttribute("ReviveProgress")
		progress = if typeof(progress) == "number" then math.clamp(progress, 0, 1) else 0
		if progress > 0.02 then
			clipName = clipOf("GetUp") or "GetUp"
			key, t = "Revive", progress * lengthOf(clipName) * 0.55
		else
			clipName = clipOf("Knockup") or "Knockdown"
			key, t = "Downed", clock - body.DownedAt
		end
	elseif not key then
		body.DownedAt = nil
	end
	if not key and (statusActive(model, "Petrified", serverNow) or statusActive(model, "Gilded", serverNow)
		or statusActive(model, "Frozen", serverNow)) then
		frozen = true
	end
	if not key and not frozen and (statusActive(model, "Stunned", serverNow) or statusActive(model, "Charmed", serverNow)) then
		body.Action = nil
		clipName = clipOf("Stun") or "Stun"
		key, t = "Stun", clock
	end
	-- locomotion (also under upper-body actions)
	local ref = walkRef(model)
	local mounted = owner ~= nil and owner:GetAttribute("Mounted") == true
	local moving = body.Speed > STAND_SPEED
	-- facing: the character's root always faces the aim (AimAlign), but there is only a forward stride. Moving,
	-- the body turns onto the way it goes; attacking or casting (and AIM_HOLD after), it keeps facing the aim
	-- and, moving away from it, the legs play the stride backwards (a backpedal).
	local backpedal = false
	if state.Alive or state.Downed then
		local faceYaw = yaw
		local current = body.Action
		if current and clock >= current.Ends then
			current = nil
		end
		local acting = current ~= nil and not MOVE_FACING[current.Clip]
		if acting then
			body.AimHoldUntil = (current :: any).Ends + AIM_HOLD
		end
		acting = acting or clock < (body.AimHoldUntil or 0)
		if moving and body.MoveDir and not state.Downed then -- yaw: HeroAnimator's smoothed aim facing
			local moveYaw = yawOfDir(body.MoveDir)
			if not acting then
				faceYaw = moveYaw
			elseif not mounted and math.abs(wrapAngle(moveYaw - yaw)) > BACKPEDAL_ANGLE then
				backpedal = true
			end
		end
		local vis = body.VisYaw
		if vis == nil then
			vis = faceYaw
		else
			vis += wrapAngle(faceYaw - vis) * (1 - math.exp(-dt * TURN_RATE))
		end
		body.VisYaw = vis
		yaw = vis
		body.Yaw = vis
	else
		yaw = body.VisYaw or yaw
	end
	local stride = if backpedal then -1 else 1
	-- the strafe twist: the signed angle (about up) from where the body faces to where the legs should run
	local twistTarget = 0
	if moving and body.MoveDir and not mounted and not state.Downed and (state.Alive or state.Downed) then
		local m = Vector3.new(body.MoveDir.X, 0, body.MoveDir.Z) * stride
		if m.Magnitude > 1e-3 then
			-- yaw turns about +Y like CFrame.fromAxisAngle(UP, angle), so the yaw difference is the twist
			twistTarget = math.clamp(wrapAngle(yawOfDir(m.Unit) - yaw) * TWIST_LEGS, -TWIST_MAX, TWIST_MAX)
		end
	end
	body.Twist = (body.Twist or 0) + (twistTarget - (body.Twist or 0)) * (1 - math.exp(-dt * TWIST_RATE))
	if mounted then
		loco, locoT = clipOf("Mounted") or "Ride", clock
	elseif moving then
		if body.Speed < ref * WALK_RATIO then
			loco = clipOf("Walk") or "Walk"
			body.LoopT += stride * dt * math.clamp(body.Speed / WALK_CLIP_SPEED, 0.6, 1.5)
		else
			loco = clipOf("Run") or "Run"
			body.LoopT += stride * dt * math.clamp(body.Speed / RUN_CLIP_SPEED, 0.7, 1.6)
		end
		locoT = body.LoopT
	else
		loco, locoT = clipOf("Idle") or "Idle", clock * body.IdleRate + body.LoopT
	end
	-- emote (players), stopped by moving
	local emote = owner and owner:GetAttribute("Emote")
	if typeof(emote) ~= "string" or emote == "" or mounted then
		emote = nil
	end
	if emote ~= body.EmoteId then
		body.EmoteId, body.EmoteAt = emote, clock
	end
	-- actions
	local action: Action? = body.Action
	if action and clock >= action.Ends then
		body.Action, action = nil, nil
	end
	local upper = false
	if not key and not frozen and action then
		clipName = action.Clip
		t = (clock - action.Start) * action.Rate
		key = "A:" .. action.Clip .. ":" .. tostring(action.Start)
		upper = moving and not mounted and action.Clip ~= "Dash" and action.Clip ~= "Hit" and action.Clip ~= "Roll"
			and action.Clip ~= "Knockdown" and action.Clip ~= "GetUp"
	end
	if not key and not frozen and emote and not moving then
		local role = EMOTE_ROLE[emote]
		clipName = role and clipOf(role)
		if clipName then
			key, t = "E:" .. emote, clock - body.EmoteAt
		end
	end
	if not key and not frozen then
		clipName, t = loco, locoT
		key = "L:" .. tostring(loco)
	end

	-- pose the bones (skipped far away and while frozen: the last pose holds)
	local camera = workspace.CurrentCamera
	local near = state.Preview == true or not camera or (camera.CFrame.Position - feet).Magnitude < FAR_DISTANCE
	if near and not frozen and clipName then
		setClip(body, if upper then "U:" .. key else key, clock, if key:sub(1, 2) == "A:" then ACTION_BLEND else BLEND_TIME)
		if upper and loco then
			local lower = body.Info.Lower
			sample(body, loco, locoT, scratch, function(i)
				return lower[i]
			end)
			sample(body, clipName, t, scratch, function(i)
				return not lower[i]
			end)
		else
			sample(body, clipName, t, scratch)
		end
		if moving and not mounted and loco ~= nil and (upper or key == "L:" .. tostring(loco))
			and (loco == (clipOf("Run") or "Run") or loco == (clipOf("Walk") or "Walk")) then
			calmStride(body)
		end
		apply(body, clock)
		local twist = body.Twist or 0
		if math.abs(twist) > 0.01 then
			twistBone(body, "Hips", twist)
			twistBone(body, "Spine", -twist / 3)
			twistBone(body, "Spine1", -twist / 3)
			twistBone(body, "Spine2", -twist / 3)
		end
		local standing = state.Alive and not moving and not upper and loco == (clipOf("Idle") or "Idle")
			and key == "L:" .. tostring(loco)
		idleLayer(body, standing, clock, dt)
		if state.Preview == true or not camera or (camera.CFrame.Position - feet).Magnitude < CLEAR_RANGE then
			holdWeapons(body)
		end
	end

	-- look: status (from ToonBody), then the death fade
	local opacity: number = state.Opacity or 1
	if body.DeathAt then
		local fadeAt = lengthOf("Death") + DEATH_FADE_AFTER
		local u = math.clamp((clock - body.DeathAt - fadeAt) / DEATH_FADE, 0, 1)
		opacity = math.min(opacity, 1 - u)
	end
	if body.Info.Kit.Parts and BaseBodyLook.Update(body, model) then
		body.Look = "" -- a base body's look changed: re-apply colours and hidden head styles
	end
	setLook(body, opacity, state.Tint or Color3.new(1, 1, 1))
	for _, p in body.Parts do
		p.LocalTransparencyModifier = 0 -- HealthBarController fades an invisible character's parts; the look covers it
	end

	-- place: feet, facing (ToonBody's yaw: authored +X), HeroAnimator's root offset (lean, recoil, spins, seat)
	local frame = CFrame.new(feet) * CFrame.Angles(0, yaw, 0)
	if pose and pose.Offset and not body.DeathAt and not state.Downed then
		frame *= pose.Offset
	end
	local base = frame * FACE_X * HALF_TURN * body.GInv
	if state.Preview == true then
		-- a preview lives in a ViewportFrame's WorldModel, not the workspace: no BulkMoveTo
		for i, p in body.Parts do
			p.CFrame = base * body.Offsets[i]
		end
		return true
	end
	for i, p in body.Parts do
		table.insert(moveParts, p)
		table.insert(moveCFrames, base * body.Offsets[i])
	end
	return true
end

function HeroBody.Flush()
	if #moveParts > 0 then
		workspace:BulkMoveTo(moveParts, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
	table.clear(moveParts)
	table.clear(moveCFrames)
end

function HeroBody.Release(model: Model)
	local body = bodies[model]
	if body then
		bodies[model] = nil
		destroyBody(body)
	end
end

-- A HeroKit exists for the champion and its mesh is imported.
function HeroBody.Available(champ: string): boolean
	return prepare(champ) ~= nil
end

function HeroBody.Has(model: Model): boolean
	return bodies[model] ~= nil
end

function HeroBody.GetBone(model: Model, role: string): Bone?
	local body = bodies[model]
	return body and body.Grips[role] or nil
end

-- For cosmetics (CosmeticFx): where the body stands and how it moves this frame, or nil without a body.
--   Feet (Vector3), Speed (studs/s, smoothed), Opacity (0..1: hidden / see-through statuses), Acting (an attack or
--   cast clip of an ability is playing), Main (the body's main MeshPart: its CFrame is the body's facing frame).
local lookOut: any = {}
function HeroBody.Look(model: Model): any?
	local body = bodies[model]
	if not body or not body.Feet then
		return nil
	end
	lookOut.Feet = body.Feet
	lookOut.Speed = body.Speed or 0
	lookOut.Opacity = body.Opacity or 1
	lookOut.Acting = body.Action ~= nil and body.Action.Ability ~= nil -- attacks and casts, not emotes or hits
	lookOut.Main = body.Main
	lookOut.Dead = body.DeathAt ~= nil
	lookOut.Facing = if body.Yaw then (CFrame.Angles(0, body.Yaw, 0) * FACE_X).LookVector else nil -- where it faces
	return lookOut
end

function HeroBody.HandPosition(model: Model, role: string): Vector3?
	local bone = HeroBody.GetBone(model, role)
	return bone and bone.WorldPosition or nil
end

function HeroBody.Play(model: Model, role: string, rate: number?)
	local body = bodies[model]
	if body then
		startAction(body, clipOf(role) or role, os.clock(), rate or 1)
	end
end

-- What ToonBody.Get hands out for a skinned body (champion FX written for the reel figures).
local proxies: { [Model]: any } = setmetatable({}, { __mode = "k" }) :: any
function HeroBody.Proxy(model: Model)
	local p = proxies[model]
	if not p then
		p = {
			Skinned = true,
			SetNodeRotation = function(_self, _name: string, _q: any) end, -- the clips own the arms
			GetModel = function(_self)
				local body = bodies[model]
				return body and body.Visual
			end,
			GetBone = function(_self, role: string)
				return HeroBody.GetBone(model, role)
			end,
		}
		proxies[model] = p
	end
	return p
end

-- ------------------------------------------------------------------ combat events

local function bodyFor(model: any)
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return nil
	end
	return bodies[model]
end

local function slotOf(model: Model, abilityId: any): string?
	if Loadout and type(Loadout.SlotOf) == "function" and typeof(abilityId) == "string" then
		local ok, slot = pcall(Loadout.SlotOf, model, abilityId)
		if ok then
			return slot
		end
	end
	return nil
end

-- The clip an ability plays on this body.
local function castClip(body, abilityId: any, combo: number): string?
	local definition = typeof(abilityId) == "string" and AbilityDefinitions[abilityId] or nil
	local targeting = definition and definition.Targeting
	if targeting and DASH_TARGETING[targeting] then
		return nil -- Dash / LeapStarted
	end
	-- (a class base body has no Primary of its own: it attacks like the champion kit it fights as)
	local primary = body.Info.Kit.Primary or BaseBodyLook.Primary(body.Model) or "Attack"
	local melee = MELEE_PRIMARY[primary] == true
	local slot = slotOf(body.Model, abilityId) or "Primary"
	if slot == "Primary" then
		if melee then
			return clipOf("Attack" .. tostring(combo % 3 + 1))
		end
		if primary == "CastQuick" and combo % 2 == 1 then
			return clipOf("Attack1") -- casters alternate a flick with a swipe of the staff
		end
		return clipOf(primary)
	elseif slot == "Secondary" then
		return if melee then clipOf("Attack3") else clipOf("CastTwoHand")
	elseif targeting and SELF_TARGETING[targeting] then
		return clipOf("CastTwoHand")
	elseif targeting and SLAM_TARGETING[targeting] then
		return clipOf("Slam")
	end
	return if melee then clipOf("Attack3") else clipOf("CastQuick")
end

local function onCastStarted(data: any)
	local body = bodyFor(data.Caster)
	if not body or typeof(data.Duration) ~= "number" or data.Duration < 0.12 then
		return
	end
	local combo = if typeof(data.ComboStep) == "number" then data.ComboStep else 0
	local clip = castClip(body, data.AbilityId, combo)
	if not clip then
		return
	end
	-- the strike lands as the cast fires: start early, slowed if the cast is longer than the windup
	local impact = impactOf(clip)
	local rate = math.clamp(impact / data.Duration, 0.45, 1.6)
	startAction(body, clip, os.clock() - math.max(impact - data.Duration * rate, 0) / rate, rate, data.AbilityId)
end

local function onAbilityFired(data: any)
	local body = bodyFor(data.Caster)
	if not body or body.DeathAt then
		return
	end
	local a = body.Action
	if a and a.Ability == data.AbilityId and os.clock() < a.Ends then
		return -- wound up by CastStarted
	end
	local combo = if typeof(data.ComboStep) == "number" then data.ComboStep else 0
	local clip = castClip(body, data.AbilityId, combo)
	if not clip then
		return
	end
	-- an instant ability: jump most of the way through the windup so the strike reads at once
	local rate = 1.25
	startAction(body, clip, os.clock() - impactOf(clip) * 0.7 / rate, rate, data.AbilityId)
end

local function onDash(data: any)
	local body = bodyFor(data.Caster)
	if not body then
		return
	end
	local duration = (tonumber(data.Startup) or 0) + (tonumber(data.Duration) or 0.25)
	local clip = clipOf("Dash") or "Dash"
	startAction(body, clip, os.clock(), math.clamp(lengthOf(clip) / math.max(duration, 0.15), 0.5, 3))
end

local function onLeap(data: any)
	local body = bodyFor(data.Caster)
	if not body then
		return
	end
	local duration = tonumber(data.Duration) or 0.5
	local clip = clipOf("Slam") or "Slam"
	-- the leap rises and comes down on the slam's impact
	local impact = impactOf(clip)
	local rate = math.clamp(impact / math.max(duration, 0.2), 0.4, 2)
	startAction(body, clip, os.clock(), rate)
end

local function onDamage(data: any)
	local body = bodyFor(data.Target)
	if not body or body.DeathAt then
		return
	end
	local amount = (tonumber(data.Amount) or 0) - (tonumber(data.Absorbed) or 0)
	if amount <= 0 then
		return
	end
	local clock = os.clock()
	if body.Action or clock - body.HitAt < HIT_COOLDOWN then
		return -- mid-swing (HeroAnimator's recoil covers it) or just flinched
	end
	body.HitAt = clock
	startAction(body, clipOf("Hit") or "Hit", clock, 1.4)
end

local function onForcedMovement(data: any)
	local body = bodyFor(data.Target)
	if not body or body.DeathAt then
		return
	end
	local duration = tonumber(data.Duration) or 0.3
	if duration >= KNOCKDOWN_MIN then
		local clip = clipOf("Knockup") or "Knockdown"
		startAction(body, clip, os.clock(), math.clamp(lengthOf(clip) * 0.5 / duration, 0.8, 2.5))
	else
		startAction(body, clipOf("Hit") or "Hit", os.clock(), 1.2)
	end
end

local function onCastCancelled(data: any)
	local body = bodyFor(data.Target or data.Caster)
	if body and body.Action and body.Action.Ability then
		body.Action = nil
	end
end

-- Combat-ready idle: anyone who casts, attacks, dashes, deals or takes a hit stands guarded for COMBAT_READY s.
local function engaged(model: any)
	local body = bodyFor(model)
	if body then
		body.CombatAt = os.clock()
	end
end
local ENGAGE: { [string]: { string } } = {
	CastStarted = { "Caster" }, AbilityFired = { "Caster" }, Dash = { "Caster" }, LeapStarted = { "Caster" },
	Damage = { "Target", "Source" }, ForcedMovement = { "Target" }, ConeStrike = { "Caster" },
}

local HANDLERS: { [string]: (any) -> () } = {
	CastStarted = onCastStarted,
	AbilityFired = onAbilityFired,
	Dash = onDash,
	LeapStarted = onLeap,
	Damage = onDamage,
	ForcedMovement = onForcedMovement,
	CastCancelled = onCastCancelled,
}

local started = false
function HeroBody.Start()
	if started then
		return
	end
	started = true
	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes")
		local combatEvent = remotes:WaitForChild("CombatEvent") :: RemoteEvent
		combatEvent.OnClientEvent:Connect(function(kind, data)
			local roles = ENGAGE[kind]
			if roles and type(data) == "table" then
				for _, role in roles do
					engaged(data[role])
				end
			end
			local handler = HANDLERS[kind]
			if handler and type(data) == "table" then
				local ok, err = pcall(handler, data)
				if not ok then
					warn(`[HeroBody] {kind}: {err}`)
				end
			end
		end)
	end)
end

return HeroBody
