--!strict
-- CombatService — Kraken Seas M2: the player stern cannon (SPEC-M2 §6,
-- SHARED COMBAT CONTRACT). Owns the FireCannon remote path end to end:
--
--   validate (SPEC-M2 §11.3 matrix: Vector3 payload 0.9-1.1, live player
--   seated in a "GunnerSeat" of a "PlayerBoat"-tagged model, root within 6
--   studs of the seat, per-player CANNON.cooldown, boat inside the play
--   bounds) -> clamp the aim into the ±CANNON.maxArcDeg arc around the
--   boat's forward -> spawn a SERVER-authoritative projectile stepped on
--   Heartbeat at CANNON.velocity with CANNON.gravity drop -> sphere-cast
--   sweep against "CombatTarget" instances + solid Terrain, splash at the
--   water plane (Y = 0, CONTRACT §2), despawn at TTL (max range) -> on hit,
--   write the target's "hp" attribute (DAMAGE.direct, or DAMAGE.splash
--   within SPLASH_RADIUS of a water/terrain impact), fire CannonHit to
--   clients, play the AUDIO-PACK combat cues, and burst the muzzle
--   flash/smoke per DIGEST-vfx-method's bounded-lifetime rules.
--
-- All validation failures are SILENT and change no state (PROTOCOL §5.1);
-- projectiles are anchored and server-stepped, so they are server-owned
-- regardless of the boat's network ownership (CONTRACT §3.4).
--
-- This service also owns the per-leg ENCOUNTER DIRECTOR + hostile pirate
-- skiffs (SPEC-M2 §4-§5): one pirate roll per MANNED leg (leg = dock-zone
-- exit .. dock/pontoon return) at legStart + 6-10 s against
-- CombatData.ENCOUNTER_ODDS (harbor never; mid-sea 0.25 skiff; the deep
-- kraken band is KrakenService's roll — mutual suppression runs through a
-- "KrakenEncounter" boat-tag seam), <= 2 hostiles alive server-wide, a
-- deterministic second-leg scripted ambush for new players, a Follow ->
-- Circle(90-130) -> Volley(3.5 s) -> Retreat AI firing 180 studs/s balls,
-- sink -> loot crate -> plunder through the ProfileService doubloon
-- pattern, EncounterAlert to the ambushed crew, and the catalog's
-- PirateAmbushStart/PirateAmbushEnd telemetry (named owner: CombatService,
-- SPEC-M5 §1.3 / SPEC-M2 §15.2).
--
-- Telemetry: this service pushes THREE catalog events — PirateAmbushStart
-- (startEncounter) and PirateAmbushEnd (endEncounter), the SPEC-M5 §1.3
-- named emitters, plus PlunderCollected on the loot-crate grant (the PC2
-- Lane A2 catalog extension, SPEC-M4-M5-LiveOps §12.3). It defines NO cannon
-- fire/hit event: the SPEC-M5 §1 catalog (src/shared/Telemetry) has no
-- "CannonFired"/"CannonHit" row, and inventing the name here would be a
-- catalog extension (SPEC-M5 §2.3 schema change) — flagged to the
-- coordinator for a catalog decision instead.
--
-- Remotes are created ONLY by main.server.lua (CONTRACT §4); they are
-- consumed WaitForChild-only, with a bounded wait so a missing M2 remote
-- degrades to a loud warning instead of hanging the whole boot chain.

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local CombatData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CombatData"))
local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
local WorldConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WorldConfig"))
-- Server sibling; SPEC-M2 §0 order loads Combat after Profile/Island/Trade.
-- Plunder credits mirror TradeService's mutate -> fireSync -> delta pattern.
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))
-- M4 live-ops sibling (SPEC-M4-M5-LiveOps §6.4 step 3): the Pirate Armada's
-- pirateChanceMultiplier / pirateLootMultiplier are applied INSIDE this
-- service's server logic (the §6.3 modifiers for the encounter chance and
-- the plunder roll). Usually a module-cache no-op by this line —
-- TradeService (required earlier in main.server.lua's chain) already booted
-- the module; no cycle either way (it consumes only Shared + ProfileService).
local LiveOpsService = require(script.Parent:WaitForChild("LiveOpsService"))

local CombatService = {}

local CANNON = CombatData.CANNON
local DAMAGE = CombatData.DAMAGE

--------------------------------------------------------------------
-- Cannon tuning (SPEC-M2 §6; constants CombatData does not carry live here)
--------------------------------------------------------------------
-- Default muzzle elevation (deg) when a client sends only a flat aim vector.
-- Actual shots solve elevation from the 3D aim vector/target clamped to
-- [CANNON.minElevationDeg, CANNON.maxElevationDeg].
local ELEVATION_DEG = 14 -- TUNE HERE AT PLAYTEST
-- Client aimVector magnitude tolerance (SPEC-M2 §11.3): the payload must be
-- a near-unit vector; anything else fails validation silently.
local AIM_MAGNITUDE_MIN = 0.9 -- TUNE HERE AT PLAYTEST
local AIM_MAGNITUDE_MAX = 1.1 -- TUNE HERE AT PLAYTEST
-- The gunner's character root must stay within this of the GunnerSeat
-- (SPEC-M2 §11.3).
local MAX_ROOT_DISTANCE = 6
-- Splash damage reach around a water/terrain impact.
local SPLASH_RADIUS = 12 -- TUNE HERE AT PLAYTEST
-- Projectile flight cap: TTL 3.0 s ~= 840 studs at CANNON.velocity 280.
local MAX_FLIGHT_TIME = 3 -- TUNE HERE AT PLAYTEST
-- Base self-damage on a successful bow ram before ramTier.selfDamagePercent.
local BASE_RAM_SELF_DAMAGE = 10 -- TUNE HERE AT PLAYTEST

-- Per-player cannon stats (SPEC-M3 §4.2): the purchased cannonTier maps
-- through the frozen SHOP_CATALOG ladder to {damage, reloadSeconds}. Any
-- missing player/profile/tier row falls back to the shipped M2 baseline.
local function cannonStatsFor(userId: number): (number, number)
	local player = Players:GetPlayerByUserId(userId)
	local profile = if player ~= nil then ProfileService.getProfile(player) else nil
	local tier = if profile ~= nil then profile.upgrades.cannonTier else nil
	if type(tier) == "number" then
		for _, row in ProfileData.SHOP_CATALOG.cannonTier.tiers do
			if
				row.tier == tier
				and type(row.stats.damage) == "number"
				and type(row.stats.reloadSeconds) == "number"
			then
				return row.stats.damage, row.stats.reloadSeconds
			end
		end
	end
	return DAMAGE.direct, CANNON.cooldown
end

-- Per-player bow ram stats (SPEC-M3 §4.2 Track B): maps ramTier (0-2) to
-- {ramDamage, selfDamagePercent}.
local function ramStatsFor(userId: number): (number, number)
	local player = Players:GetPlayerByUserId(userId)
	local profile = if player ~= nil then ProfileService.getProfile(player) else nil
	local tier = if profile ~= nil then profile.upgrades.ramTier else nil
	if type(tier) == "number" then
		for _, row in ProfileData.SHOP_CATALOG.ramTier.tiers do
			if
				row.tier == tier
				and type(row.stats.ramDamage) == "number"
				and type(row.stats.selfDamagePercent) == "number"
			then
				return row.stats.ramDamage, row.stats.selfDamagePercent
			end
		end
	end
	return 0, 0
end
-- Projectile body radius (SPEC-M2 §6.4 step 4: sphere r = 1.5).
local PROJECTILE_RADIUS = 1.5
-- Play-area bounds come from frozen WorldConfig (single source of truth).
local BOUNDS_XZ = WorldConfig.BOUNDS.xz
local BOUNDS_Z_MIN = WorldConfig.BOUNDS.zMin
local BOUNDS_Z_MAX = WorldConfig.BOUNDS.zMax

-- Bounded remote wait: a missing remote (main.server.lua not yet creating
-- the M2 list) warns and disables this service instead of yielding forever.
local REMOTE_WAIT_TIMEOUT = 30

--------------------------------------------------------------------
-- Encounter director + pirate skiff tuning (SPEC-M2 §4-§5; task constants
-- win where they differ from the spec — noted inline)
--------------------------------------------------------------------
-- Director cadence (SPEC-M2 §4.1): 1 s tick; each manned leg rolls ONCE at
-- legStart + 6-10 s (the threat appears approaching). Per-LEG roll unit,
-- never per-visit.
local DIRECTOR_TICK = 1
local SPAWN_DELAY_MIN = 6 -- TUNE HERE AT PLAYTEST
local SPAWN_DELAY_MAX = 10 -- TUNE HERE AT PLAYTEST
-- Per-crew cooldown after an encounter ends (SPEC-M2 §4.1 rule 3).
local PIRATE_COOLDOWN = 90 -- TUNE HERE AT PLAYTEST
-- Server cap (SPEC-M2 §5.2): at most 3 hostile ambush boats alive server-wide
-- (ambient patrols are tracked separately per zone).
local MAX_HOSTILE_SKIFFS = 3
-- Pirate AI ranges (rescaled for 98-120 stud/s pirate ships & 240-260 ball speed).
local SKIFF_AGGRO_RADIUS = 260 -- TUNE HERE AT PLAYTEST
local SKIFF_DEAGGRO_RADIUS = 340 -- TUNE HERE AT PLAYTEST
local SKIFF_DEAGGRO_TIME = 5 -- s continuous, retreat hysteresis (§5.2 step 6a)
local SKIFF_OVERRUN_DISTANCE = 560 -- studs
local SKIFF_STANDOFF_MIN = 90 -- TUNE HERE AT PLAYTEST
local SKIFF_STANDOFF_MAX = 165 -- TUNE HERE AT PLAYTEST
local SKIFF_FIRST_VOLLEY_WINDOW = 6 -- first volley <= 6 s from aggro
local SKIFF_LEAD_FACTOR = 0.7 -- (§5.2 step 4)
local SKIFF_AIM_ERROR_DEG = 8 -- gaussian-ish aim error
local SKIFF_TURN_RATE = 1.15 -- rad/s max yaw authority
-- Ambient patrol activation/respawn tuning.
local PATROL_ACTIVATION_RADIUS = 2200 -- only simulate patrols near a live player boat
local PATROL_RESPAWN_COOLDOWN = 45 -- seconds after a patrol is sunk before respawning
-- Spawn geometry: 180-240 studs off the bow-quarter (§5.2 step 1).
local SKIFF_SPAWN_DISTANCE_MIN = 180 -- TUNE HERE AT PLAYTEST
local SKIFF_SPAWN_DISTANCE_MAX = 240 -- TUNE HERE AT PLAYTEST
-- Harbor hard turn-away (§5.2 step 5): dock radius 70 + 40 buffer.
local SKIFF_HARBOR_TURN_AWAY = 110 -- TUNE HERE AT PLAYTEST
-- Retreat failsafe so a fleeing skiff always despawns (§5.2 step 6).
local SKIFF_RETREAT_LIFETIME = 20 -- TUNE HERE AT PLAYTEST
-- Sink (§5.2 step 7): 2.5 s tween; crate drops at once; model despawns 5 s
-- after the crate spawns.
local SKIFF_SINK_TIME = 2.5 -- TUNE HERE AT PLAYTEST
local SKIFF_WRECK_DESPAWN_DELAY = 5 -- TUNE HERE AT PLAYTEST
-- Loot crate (§5.5): doubloons come from PIRATE_TIERS[tier].lootMin..lootMax;
-- crew-bound 20 s, then public.
local PLUNDER_ITEM_ID = "pearl" -- this task's crate contents (TREASURE_CATALOG)
local PLUNDER_BIND_TIME = 20 -- TUNE HERE AT PLAYTEST (§5.5 crew-bound window)
local PLUNDER_CRATE_LIFETIME = 120 -- TUNE HERE AT PLAYTEST (bounds the instance)
local PLUNDER_PROMPT_DISTANCE = 10 -- TUNE HERE AT PLAYTEST (§5.5 range)
-- Crate bob/prompt feel from frozen WorldConfig.
local PLUNDER_BOB_SECONDS = WorldConfig.PLUNDER_BOB.seconds
local PLUNDER_BOB_Y_MIN = WorldConfig.PLUNDER_BOB.yMin
local PLUNDER_BOB_Y_MAX = WorldConfig.PLUNDER_BOB.yMax
local PLUNDER_PROMPT_HOLD = WorldConfig.PLUNDER_BOB.promptHold
-- DoubloonDelta source for plunder. NOT in SPEC-M3 §11.3's canonical union
-- ({"starter","sell","hire","wageRefund","purchase","wage","quest",
-- "streak","streakRepair","museumBonus","squadPayout","islandCache",
-- "scoopTip"}) — that spec owns the enum and must ratify "plunder"; flagged.
local PLUNDER_SOURCE = "plunder"
-- Scripted onboarding ambush (this task): a deterministic skiff on the
-- player's second leg; §5.4's 8-12 s into-the-leg trigger is kept.
local FIRST_AMBUSH_LEG = 2 -- TUNE HERE AT PLAYTEST
local FIRST_AMBUSH_DELAY_MIN = 8 -- TUNE HERE AT PLAYTEST (§5.4)
local FIRST_AMBUSH_DELAY_MAX = 12 -- TUNE HERE AT PLAYTEST (§5.4)
-- Leg-end anchorage from frozen WorldConfig.
local PONTOON_POSITION = WorldConfig.PONTOON_POSITION
local PONTOON_RADIUS = WorldConfig.PONTOON_RADIUS
-- Stylized pirate hull palette (dark weathered timber, crimson trim, tattered black/crimson sails).
local SKIFF_HULL_COLOR = Color3.fromRGB(62, 43, 30) -- dark timber
local SKIFF_DECK_COLOR = Color3.fromRGB(88, 62, 42) -- warm plank deck
local SKIFF_TRIM_COLOR = Color3.fromRGB(142, 32, 32) -- crimson trim
local SKIFF_SAIL_COLOR = Color3.fromRGB(28, 24, 24) -- tattered black sail
local SKIFF_SAIL_STRIPE_COLOR = Color3.fromRGB(130, 26, 26) -- crimson stripe
local SLOOP_HULL_COLOR = Color3.fromRGB(48, 34, 26) -- heavier dark oak
local SLOOP_TRIM_COLOR = Color3.fromRGB(168, 34, 34) -- brighter war crimson
-- Skiff drive constants: same buoyancy spring as the player hull (§5.1
-- "identical hull, buoyancy, turn constraints").
local SKIFF_BUOYANCY_STIFFNESS = 30
local SKIFF_BUOYANCY_DAMPING = 7
local SKIFF_DRAG_LINEAR = 1

--------------------------------------------------------------------
-- Audio (AUDIO-PACK.md §1 combat cues — recorded ids; §2.2/§2.3 placement)
--------------------------------------------------------------------

local SOUND_CANNON_BOOM = "rbxassetid://3149249837" -- combat_cannon_boom
local SOUND_SPLASH = "rbxassetid://9125703162" -- combat_splash_impact
local SOUND_WOOD_SPLINTER = "rbxassetid://9126239755" -- combat_wood_splinter

type SoundParams = {
	rollOffMode: Enum.RollOffMode,
	minDistance: number,
	maxDistance: number,
	pitchJitter: number,
}

-- Per-cue 3D rolloff (AUDIO-PACK §2.3) and one-shot pitch jitter (§2.2) so
-- rapid volleys don't sound machine-gunned.
local BOOM_PARAMS: SoundParams = {
	rollOffMode = Enum.RollOffMode.InverseTapered,
	minDistance = 50,
	maxDistance = 700,
	pitchJitter = 0.08,
}
local SPLASH_PARAMS: SoundParams = {
	rollOffMode = Enum.RollOffMode.Inverse,
	minDistance = 25,
	maxDistance = 300,
	pitchJitter = 0.08,
}
local SPLINTER_PARAMS: SoundParams = {
	rollOffMode = Enum.RollOffMode.InverseTapered,
	minDistance = 25,
	maxDistance = 350,
	pitchJitter = 0.08,
}

--------------------------------------------------------------------
-- Muzzle VFX (DIGEST-vfx-method combat timeline, Release -> Residual ->
-- Cleanup): one invisible holder part per shot carries bounded :Emit()
-- bursts (emitters stay Enabled = false) plus a 0.3 s PointLight; the
-- holder is Debris-destroyed. Textures are ENGINE BUILT-INS (rbxasset://),
-- i.e. honestly-labelled placeholders until the M6 art pass. No loops, no
-- unbounded connections, nothing outlives its cleanup stage.
--------------------------------------------------------------------

local VFX_HOLD_TIME = 1.5 -- seconds before the muzzle holder is destroyed
local FLASH_LIGHT_TIME = 0.3 -- seconds (SPEC-M2 §6.6 muzzle flash)
local FLASH_PARTICLE_COUNT = 12 -- TUNE HERE AT PLAYTEST
local SMOKE_PARTICLE_COUNT = 8 -- TUNE HERE AT PLAYTEST
local FLASH_COLOR = Color3.fromRGB(255, 214, 140)
local SMOKE_COLOR = Color3.fromRGB(140, 140, 140)

--------------------------------------------------------------------
-- Remotes (created ONLY by main.server.lua — CONTRACT §4; WaitForChild
-- consumption with a bounded wait)
--------------------------------------------------------------------

local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local fireCannonRemote = remotesFolder:WaitForChild("FireCannon", REMOTE_WAIT_TIMEOUT)
local cannonHitRemote = remotesFolder:WaitForChild("CannonHit", REMOTE_WAIT_TIMEOUT)
local doubloonDeltaRemote = remotesFolder:WaitForChild("DoubloonDelta", REMOTE_WAIT_TIMEOUT)
local encounterAlertRemote = remotesFolder:WaitForChild("EncounterAlert", REMOTE_WAIT_TIMEOUT)

if fireCannonRemote == nil or cannonHitRemote == nil or doubloonDeltaRemote == nil then
	warn(
		string.format(
			"[CombatService] FireCannon/CannonHit/DoubloonDelta missing after %ds — combat disabled (is main.server.lua creating the remote list?)",
			REMOTE_WAIT_TIMEOUT
		)
	)
	return CombatService
end
if encounterAlertRemote == nil then
	warn(
		"[CombatService] EncounterAlert missing — ambush alerts disabled (is main.server.lua creating the M2 remote list?)"
	)
end

local fireCannon = fireCannonRemote :: RemoteEvent
local cannonHit = cannonHitRemote :: RemoteEvent
local doubloonDelta = doubloonDeltaRemote :: RemoteEvent
local encounterAlert = encounterAlertRemote :: RemoteEvent?

--------------------------------------------------------------------
-- Server-authoritative projectiles
--------------------------------------------------------------------

type ProjectileKind = "player" | "pirate"

type Projectile = {
	part: BasePart, -- visual body; follows the server-tracked position
	position: Vector3, -- server-tracked center, studs
	velocity: Vector3, -- studs/s; Y decays by CANNON.gravity each step
	elapsed: number, -- seconds in flight (TTL gate)
	kind: ProjectileKind, -- player cannonball vs pirate skiff ball
	damage: number, -- DAMAGE.direct (player) / SKIFF_BALL_DAMAGE (pirate)
}

local projectiles: { Projectile } = {}

-- UserId -> os.clock() of that player's last accepted shot (CANNON.cooldown
-- is enforced PER PLAYER).
local lastShotAt: { [number]: number } = {}

local rng = Random.new()

-- Sweep include lists, maintained by tag signals (pirates/kraken/boats
-- appear and despawn at runtime). Player shots sweep solid Terrain +
-- "CombatTarget" instances only; pirate shots add the tagged player boats
-- (their hulls carry "hullHp"). Characters and crates are in neither list.
-- NOTE: RaycastParams.FilterDescendantsInstances snapshots on assignment,
-- so the sweep re-points both params each frame while projectiles fly.
local playerInclude: { Instance } = { workspace.Terrain }
local pirateInclude: { Instance } = { workspace.Terrain }

local function removeFromInclude(list: { Instance }, instance: Instance): ()
	for index = #list, 2, -1 do -- index 1 is Terrain, never removed
		if list[index] == instance then
			table.remove(list, index)
		end
	end
end

local function onCombatTargetAdded(instance: Instance): ()
	table.insert(playerInclude, instance)
	table.insert(pirateInclude, instance)
end

local function onCombatTargetRemoved(instance: Instance): ()
	removeFromInclude(playerInclude, instance)
	removeFromInclude(pirateInclude, instance)
end

local function onPlayerBoatAdded(boat: Instance): ()
	table.insert(pirateInclude, boat)
end

local function onPlayerBoatRemoved(boat: Instance): ()
	removeFromInclude(pirateInclude, boat)
end

for _, target in CollectionService:GetTagged("CombatTarget") do
	onCombatTargetAdded(target)
end
for _, boat in CollectionService:GetTagged("PlayerBoat") do
	onPlayerBoatAdded(boat)
end
CollectionService:GetInstanceAddedSignal("CombatTarget"):Connect(onCombatTargetAdded)
CollectionService:GetInstanceRemovedSignal("CombatTarget"):Connect(onCombatTargetRemoved)
CollectionService:GetInstanceAddedSignal("PlayerBoat"):Connect(onPlayerBoatAdded)
CollectionService:GetInstanceRemovedSignal("PlayerBoat"):Connect(onPlayerBoatRemoved)

local castParams = RaycastParams.new()
castParams.FilterType = Enum.RaycastFilterType.Include
castParams.IgnoreWater = true -- the water plane is the explicit Y <= 0 splash check
castParams.RespectCanCollide = false
castParams.FilterDescendantsInstances = playerInclude

local pirateCastParams = RaycastParams.new()
pirateCastParams.FilterType = Enum.RaycastFilterType.Include
pirateCastParams.IgnoreWater = true
pirateCastParams.RespectCanCollide = false
pirateCastParams.FilterDescendantsInstances = pirateInclude

--------------------------------------------------------------------
-- Validation helpers (SPEC-M2 §11.3 — type, range, proximity; fail closed)
--------------------------------------------------------------------

-- Nearest ancestor model tagged "PlayerBoat", or nil.
local function findPlayerBoat(instance: Instance): Model?
	local current: Instance? = instance
	while current ~= nil do
		if current:IsA("Model") and CollectionService:HasTag(current, "PlayerBoat") then
			return current
		end
		current = current.Parent
	end
	return nil
end

-- The GunnerSeat + CannonMount of a player boat, or nils (a boat built
-- without the M2 stations can never fire).
local function findCannon(boat: Model): (VehicleSeat?, BasePart?)
	local seat = boat:FindFirstChild("GunnerSeat")
	local mount = boat:FindFirstChild("CannonMount", true)
	if seat ~= nil and seat:IsA("VehicleSeat") and mount ~= nil and mount:IsA("BasePart") then
		return seat, mount
	end
	return nil, nil
end

-- World position the projectile spawns from: the CannonMount's "Muzzle"
-- attachment when present, else the mount itself.
local function muzzlePosition(mount: BasePart): Vector3
	local muzzle = mount:FindFirstChild("Muzzle")
	if muzzle ~= nil and muzzle:IsA("Attachment") then
		return muzzle.WorldPosition
	end
	return mount.Position
end

-- Play-bounds mirror of BoatService's server check (SPEC-M2 §11.3). The X/Z
-- faces mirror BoatService's rescaled-archipelago box (BoatService
-- init.luau:151-153: |x| ≤ 14000, -16000 ≤ z ≤ 6000, covering Burnt Island
-- at Z -10370 and Whispering Cove at Z 2962); the Y faces are the cannon's
-- own waterline band (BOUNDS_Y_MIN/Y_MAX above). Exported below as a
-- CombatService.isInBounds seam so the TestEZ suite can pin the hand-sync.
local function isInBounds(position: Vector3): boolean
	return WorldConfig.isInCannonBounds(position)
end

-- Clamp a horizontal aim direction into the ±CANNON.maxArcDeg arc around
-- the boat's STERN-facing axis (the GunnerSeat's LookVector points at the
-- bow — cannons fire aft, so the arc axis is its negation), then raise it
-- to the clamped muzzle elevation. If targetPoint is provided, solve the
-- ballistic low-arc elevation to reach it at CANNON.velocity; otherwise
-- derive elevation from aim.Y (falling back to ELEVATION_DEG for flat aims).
local function solveElevationRad(aim: Vector3, origin: Vector3?, targetPoint: Vector3?): number
	local minElev = math.rad(CANNON.minElevationDeg)
	local maxElev = math.rad(CANNON.maxElevationDeg)
	if origin ~= nil and targetPoint ~= nil then
		local flat = Vector3.new(targetPoint.X - origin.X, 0, targetPoint.Z - origin.Z)
		local d = flat.Magnitude
		if d > 1 then
			local dy = targetPoint.Y - origin.Y
			local g = CANNON.gravity
			local v2 = CANNON.velocity * CANNON.velocity
			local disc = v2 * v2 - g * (g * d * d + 2 * dy * v2)
			if disc >= 0 then
				local theta = math.atan((v2 - math.sqrt(disc)) / (g * d))
				return math.clamp(theta, minElev, maxElev)
			end
			return maxElev
		end
	end
	if math.abs(aim.Y) > 1e-3 and aim.Magnitude > 1e-3 then
		return math.clamp(math.asin(math.clamp(aim.Y / aim.Magnitude, -1, 1)), minElev, maxElev)
	end
	return math.clamp(math.rad(ELEVATION_DEG), minElev, maxElev)
end

local function clampAim(seat: VehicleSeat, aim: Vector3, origin: Vector3?, targetPoint: Vector3?): Vector3?
	local forward = -seat.CFrame.LookVector
	local flatForward = Vector3.new(forward.X, 0, forward.Z)
	local flatAim = Vector3.new(aim.X, 0, aim.Z)
	if flatForward.Magnitude < 1e-3 or flatAim.Magnitude < 1e-3 then
		return nil -- keeled-vertical boat or straight-up aim: reject
	end
	flatForward = flatForward.Unit
	flatAim = flatAim.Unit
	local dot = flatForward:Dot(flatAim)
	local angle = math.atan2(flatForward:Cross(flatAim).Y, dot)
	local maxArc = math.rad(CANNON.maxArcDeg)
	local clamped = math.clamp(angle, -maxArc, maxArc)
	local horizontal = CFrame.fromAxisAngle(Vector3.yAxis, clamped) * flatForward
	local elevation = solveElevationRad(aim, origin, targetPoint)
	return horizontal * math.cos(elevation) + Vector3.yAxis * math.sin(elevation)
end

-- Combine muzzle velocity along `direction` with inherited horizontal boat
-- velocity so fast ships never outrun their own cannonballs.
local function solveShotVelocity(direction: Vector3, boatVelocity: Vector3): Vector3
	local inherit = Vector3.new(boatVelocity.X, 0, boatVelocity.Z) * CANNON.inheritVelocityFactor
	return direction * CANNON.velocity + inherit
end

local function getBoatVelocity(boat: Model): Vector3
	local hull = boat:FindFirstChild("Hull")
	if hull ~= nil and hull:IsA("BasePart") then
		return hull.AssemblyLinearVelocity
	end
	return Vector3.zero
end

--------------------------------------------------------------------
-- Damage (SHARED COMBAT CONTRACT): projectiles damage by
-- SetAttribute("hp", newHp); each target's owning service watches
-- hp <= 0 and runs its own destruction.
--------------------------------------------------------------------

local function applyDamage(target: Instance, damage: number): ()
	local hp = target:GetAttribute("hp")
	if typeof(hp) ~= "number" then
		return -- geometry, not a damageable target
	end
	target:SetAttribute("hp", math.max(hp - damage, 0))
end

local function targetCenter(target: Instance): Vector3
	return (target :: PVInstance):GetPivot().Position
end

-- A sphere cast returns the concrete Part; the tagged/hp-carrying
-- CombatTarget may be that Part or an ancestor Model — climb to it.
local function resolveTarget(hitPart: BasePart): Instance?
	local current: Instance? = hitPart
	while current ~= nil do
		if CollectionService:HasTag(current, "CombatTarget") and typeof(current:GetAttribute("hp")) == "number" then
			return current
		end
		current = current.Parent
	end
	return nil
end

-- True when a resolved CombatTarget belongs to a hostile boat: pirate balls
-- punch through their own kind instead of stopping (pirate friendly fire is
-- off, mirroring SPEC-M2 §6.4 step 6's player-side rule).
local function isHostileTarget(target: Instance?): boolean
	local current: Instance? = target
	while current ~= nil do
		if CollectionService:HasTag(current, "HostileBoat") then
			return true
		end
		current = current.Parent
	end
	return false
end

-- Pirate balls damage the PLAYER hull's contract attribute ("hullHp",
-- SHARED COMBAT CONTRACT) at SPEC-M2 §5.3/§10.1's per-tier damage. The
-- wreck path that watches hullHp <= 0 belongs to the boat side, not here.
local function applyPirateHullDamage(boat: Model, damage: number): ()
	local hull = boat:FindFirstChild("Hull")
	if hull == nil or not hull:IsA("BasePart") then
		return
	end
	local hp = hull:GetAttribute("hullHp")
	if typeof(hp) ~= "number" then
		return
	end
	hull:SetAttribute("hullHp", math.max(hp - damage, 0))
end

-- DAMAGE.splash to every CombatTarget within SPLASH_RADIUS of an impact.
local function applySplash(impactPosition: Vector3, damage: number): ()
	for _, target in CollectionService:GetTagged("CombatTarget") do
		if (targetCenter(target) - impactPosition).Magnitude <= SPLASH_RADIUS then
			applyDamage(target, damage)
		end
	end
end

--------------------------------------------------------------------
-- Audio + hit broadcast
--------------------------------------------------------------------

-- One-shot 3D cue: invisible temp holder part at the position, bounded
-- lifetime via Debris (longest cue is 5.78 s, AUDIO-PACK §1).
local function playCue(position: Vector3, soundId: string, params: SoundParams): ()
	local holder = Instance.new("Part")
	holder.Name = "CombatCue"
	holder.Size = Vector3.one
	holder.CFrame = CFrame.new(position)
	holder.Transparency = 1
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	local sound = Instance.new("Sound")
	sound.SoundId = soundId
	sound.Volume = 1
	sound.RollOffMode = params.rollOffMode
	sound.RollOffMinDistance = params.minDistance
	sound.RollOffMaxDistance = params.maxDistance
	sound.PlaybackSpeed = rng:NextNumber(1 - params.pitchJitter, 1 + params.pitchJitter)
	sound.Parent = holder
	holder.Parent = workspace
	sound:Play()
	Debris:AddItem(holder, 8)
end

-- CannonHit (S->C: position, damage, kind "direct"|"splash") to every
-- client — impact cues are 3D positional (AUDIO-PACK §2.3), so each client
-- decides relevance by distance; "tentacle"/"pirate" kinds belong to the
-- kraken/pirate firing paths, never to this one.
local function broadcastHit(position: Vector3, damage: number, kind: string): ()
	cannonHit:FireAllClients(position, damage, kind)
end

--------------------------------------------------------------------
-- Impacts
--------------------------------------------------------------------

local function splashImpact(impactPosition: Vector3): ()
	applySplash(impactPosition, DAMAGE.splash)
	playCue(impactPosition, SOUND_SPLASH, SPLASH_PARAMS)
	broadcastHit(impactPosition, DAMAGE.splash, "splash")
end

local function hullHitImpact(impactPosition: Vector3, damage: number, kind: string): ()
	playCue(impactPosition, SOUND_WOOD_SPLINTER, SPLINTER_PARAMS)
	broadcastHit(impactPosition, damage, kind)
end

local function destroyProjectile(index: number, projectile: Projectile): ()
	projectile.part:Destroy()
	table.remove(projectiles, index)
end

--------------------------------------------------------------------
-- Heartbeat sweep (SPEC-M2 §6.4 steps 4-5): segment sphere-cast from last
-- position to current at r = PROJECTILE_RADIUS against CombatTargets +
-- solid Terrain; first hit wins. Water plane (Y <= 0) splashes at the
-- crossing point; TTL despawns quietly at max range.
--------------------------------------------------------------------

RunService.Heartbeat:Connect(function(dt: number)
	if #projectiles > 0 then
		-- FilterDescendantsInstances snapshots on assignment: re-point both
		-- param sets while anything is in flight (lists are tag-maintained).
		castParams.FilterDescendantsInstances = playerInclude
		pirateCastParams.FilterDescendantsInstances = pirateInclude
	end

	for index = #projectiles, 1, -1 do
		local projectile = projectiles[index]
		projectile.elapsed += dt
		projectile.velocity -= Vector3.new(0, CANNON.gravity * dt, 0)
		local newPosition = projectile.position + projectile.velocity * dt

		-- Water plane first: a segment crossing Y = 0 splashes where it
		-- crosses, not where the step ends.
		if newPosition.Y <= 0 then
			local crossT = if projectile.position.Y ~= newPosition.Y
				then math.clamp(projectile.position.Y / (projectile.position.Y - newPosition.Y), 0, 1)
				else 1
			splashImpact(projectile.position:Lerp(newPosition, crossT))
			destroyProjectile(index, projectile)
			continue
		end

		local castDirection = newPosition - projectile.position
		local castParamsForKind = if projectile.kind == "pirate" then pirateCastParams else castParams
		local hitResult = workspace:Spherecast(projectile.position, PROJECTILE_RADIUS, castDirection, castParamsForKind)
		if hitResult ~= nil then
			local target = resolveTarget(hitResult.Instance)
			-- Pirate balls never stop on hostile hulls — they punch through
			-- (no pirate friendly fire) instead of risking AI self-sinks.
			if projectile.kind == "pirate" and isHostileTarget(target) then
				local nudge = if castDirection.Magnitude > 1e-6 then castDirection.Unit else -projectile.velocity.Unit
				projectile.position = hitResult.Position + nudge * (PROJECTILE_RADIUS * 2)
				continue
			end
			if target ~= nil then
				applyDamage(target, projectile.damage)
				hullHitImpact(
					hitResult.Position,
					projectile.damage,
					if projectile.kind == "pirate" then "pirate" else "direct"
				)
			elseif projectile.kind == "pirate" then
				-- Pirate ball on a player boat: "hullHp" attribute damage
				-- (SPEC-M2 §5.3/§10.1). Terrain falls through to the splash.
				local playerBoat = findPlayerBoat(hitResult.Instance)
				if playerBoat ~= nil then
					applyPirateHullDamage(playerBoat, projectile.damage)
					hullHitImpact(hitResult.Position, projectile.damage, "pirate")
				else
					splashImpact(hitResult.Position)
				end
			else
				-- Solid terrain (no CombatTarget in the ancestry).
				splashImpact(hitResult.Position)
			end
			destroyProjectile(index, projectile)
			continue
		end

		if projectile.elapsed >= MAX_FLIGHT_TIME then
			destroyProjectile(index, projectile) -- max range: quiet despawn
			continue
		end

		projectile.position = newPosition
		projectile.part.CFrame = CFrame.new(newPosition)
	end
end)

--------------------------------------------------------------------
-- Muzzle flash + smoke (SPEC-M2 §6.6 / DIGEST Release -> Residual ->
-- Cleanup), parented to the CannonMount per the ask. The holder is
-- CFrame-oriented so its +Y (the default Top emission direction) points
-- along the fire direction; Debris bounds both the holder and the
-- PointLight.
--------------------------------------------------------------------

local function makeFlashEmitter(): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds" -- engine placeholder
	emitter.Color = ColorSequence.new(FLASH_COLOR)
	emitter.LightEmission = 1
	emitter.Size = NumberSequence.new(1.6)
	emitter.Transparency = NumberSequence.new(0.1)
	emitter.Lifetime = NumberRange.new(0.08, 0.15)
	emitter.Speed = NumberRange.new(18, 30)
	emitter.SpreadAngle = Vector2.new(18, 18)
	emitter.Drag = 6
	emitter.Enabled = false
	return emitter
end

local function makeSmokeEmitter(): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/smoke_main.dds" -- engine placeholder
	emitter.Color = ColorSequence.new(SMOKE_COLOR)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.2),
		NumberSequenceKeypoint.new(1, 2.6),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.45),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(0.5, 0.9)
	emitter.Speed = NumberRange.new(8, 14)
	emitter.SpreadAngle = Vector2.new(12, 12)
	emitter.Drag = 3
	emitter.Enabled = false
	return emitter
end

local function muzzleBurst(mount: BasePart, origin: Vector3, direction: Vector3): ()
	local holder = Instance.new("Part")
	holder.Name = "MuzzleVFX"
	holder.Size = Vector3.one
	holder.Transparency = 1
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	-- Orient +Y (default Top emission) along the fire direction; fromMatrix
	-- columns stay orthonormal (elevation is capped well below vertical).
	local reference = if math.abs(direction.Y) > 0.99 then Vector3.xAxis else Vector3.yAxis
	local right = direction:Cross(reference).Unit
	local back = right:Cross(direction)
	holder.CFrame = CFrame.fromMatrix(origin, right, direction, back)

	local flash = makeFlashEmitter()
	flash.Parent = holder
	flash:Emit(FLASH_PARTICLE_COUNT)

	local smoke = makeSmokeEmitter()
	smoke.Parent = holder
	smoke:Emit(SMOKE_PARTICLE_COUNT)

	local light = Instance.new("PointLight")
	light.Brightness = 3
	light.Range = 14
	light.Color = FLASH_COLOR
	light.Parent = holder

	-- Parented to the CannonMount: if the boat despawns mid-burst the holder
	-- goes with it; Debris cleans up the normal case.
	holder.Parent = mount
	Debris:AddItem(light, FLASH_LIGHT_TIME)
	Debris:AddItem(holder, VFX_HOLD_TIME)
end

--------------------------------------------------------------------
-- Projectile spawn
--------------------------------------------------------------------

local function spawnProjectile(origin: Vector3, velocity: Vector3, kind: ProjectileKind, damage: number): ()
	local part = Instance.new("Part")
	part.Name = "Cannonball"
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.one * (PROJECTILE_RADIUS * 2)
	part.CFrame = CFrame.new(origin)
	part.Color = Color3.fromRGB(35, 35, 35)
	part.Material = Enum.Material.SmoothPlastic
	-- Server-authoritative (CONTRACT §3.4): anchored + manually stepped by
	-- the Heartbeat sweep above. An anchored part cannot take network
	-- ownership at all — exactly the "server-owned regardless of boat
	-- ownership" rule (SetNetworkOwner would error here).
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false -- the sweep uses explicit SphereCasts, not the broadphase
	part.CanTouch = false
	part.Parent = workspace

	table.insert(projectiles, {
		part = part,
		position = origin,
		velocity = velocity,
		elapsed = 0,
		kind = kind,
		damage = damage,
	})
end

--------------------------------------------------------------------
-- FireCannon (C->S, SPEC-M2 §6.4 pipeline + §11.3 matrix). Every failure
-- path returns silently — a malformed or hostile call changes no state.
--------------------------------------------------------------------

local function onFireCannon(player: Player, aimVector: unknown, targetPoint: unknown): ()
	-- Type gate: only a Vector3 payload is meaningful (executor-safe).
	if typeof(aimVector) ~= "Vector3" then
		return
	end
	-- Magnitude tolerance; NaN fails every comparison, so reject it first.
	local magnitude = aimVector.Magnitude
	if magnitude ~= magnitude or magnitude < AIM_MAGNITUDE_MIN or magnitude > AIM_MAGNITUDE_MAX then
		return
	end
	local validTarget: Vector3? = nil
	if typeof(targetPoint) == "Vector3" then
		local tMag = targetPoint.Magnitude
		if tMag == tMag and tMag < 50000 then
			validTarget = targetPoint
		end
	end

	-- Live player, seated in a GunnerSeat of a tagged PlayerBoat.
	local character = player.Character
	if character == nil then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return
	end
	local seatPart = humanoid.SeatPart
	if seatPart == nil or not seatPart:IsA("VehicleSeat") or seatPart.Name ~= "GunnerSeat" then
		return
	end
	local boat = findPlayerBoat(seatPart)
	if boat == nil then
		return
	end
	local gunnerSeat, mount = findCannon(boat)
	if gunnerSeat == nil or gunnerSeat ~= seatPart or mount == nil then
		return
	end
	-- Root proximity (SPEC-M2 §11.3: <= 6 studs of the seat).
	if (root.Position - gunnerSeat.Position).Magnitude > MAX_ROOT_DISTANCE then
		return
	end
	-- Boat inside the play bounds (SPEC-M2 §11.3).
	if not isInBounds(boat:GetPivot().Position) then
		return
	end

	-- Per-player cooldown gate: the purchased cannonTier's reloadSeconds
	-- (SPEC-M3 §4.2), falling back to CANNON.cooldown. The stamp lands AFTER
	-- the arc clamp below succeeds.
	local shotDamage, reloadSeconds = cannonStatsFor(player.UserId)
	local now = os.clock()
	local last = lastShotAt[player.UserId]
	if last ~= nil and now - last < reloadSeconds then
		return
	end

	local origin = muzzlePosition(mount)
	-- Server authority: the fired direction is the CLIENT aim clamped into
	-- the ±CANNON.maxArcDeg arc around the boat's stern axis, with elevation
	-- solved from the 3D aim target (or aim.Y) and clamped.
	local direction = clampAim(gunnerSeat, aimVector, origin, validTarget)
	if direction == nil then
		return
	end
	lastShotAt[player.UserId] = now

	local velocity = solveShotVelocity(direction, getBoatVelocity(boat))
	spawnProjectile(origin, velocity, "player", shotDamage)
	muzzleBurst(mount, origin, direction)
	playCue(origin, SOUND_CANNON_BOOM, BOOM_PARAMS)
end

fireCannon.OnServerEvent:Connect(onFireCannon)

--------------------------------------------------------------------
-- Encounter director + hostile pirate skiffs (SPEC-M2 §4-§5; this task).
-- One pirate roll per MANNED LEG (leg = dock-zone exit .. dock/pontoon
-- return, §4), 6-10 s in; the harbor never rolls; the deep kraken band is
-- KrakenService's roll (mutual suppression via the "KrakenEncounter"
-- boat-tag seam — KrakenService tags the TARGET boat for its event's
-- duration). At most MAX_HOSTILE_SKIFFS alive server-wide.
-- PirateAmbushStart/End are this service's named SPEC-M5 §1.3 emitters.
--------------------------------------------------------------------

type SkiffState = "follow" | "circle" | "retreat" | "patrol"
type PirateTierId = "skiff" | "sloop"

type Skiff = {
	model: Model,
	hull: BasePart,
	mount: BasePart, -- the AI-aiming "GunnerSeat-equivalent" (Muzzle inside)
	force: VectorForce,
	turn: AngularVelocity,
	targetBoat: Model?,
	targetUserId: number,
	tier: PirateTierId,
	tierData: CombatData.PirateTier,
	isPatrol: boolean,
	patrolWatersId: CombatData.WatersId?,
	patrolCenter: Vector3?,
	patrolRadius: number,
	patrolAngle: number,
	damageSmoke: ParticleEmitter?,
	lastHp: number,
	hitFlashUntil: number,
	ambushId: string, -- server-defined id for the SPEC-M5 payload
	state: SkiffState,
	scripted: boolean, -- deterministic onboarding ambush
	orbitSign: number, -- -1 | 1: which way it strafes the standoff band
	turnRate: number, -- smoothed yaw rate (rad/s)
	aggroClock: number?, -- os.clock() of first contact (PirateAmbushStart)
	volleyAt: number?, -- os.clock() of the next volley
	deaggroSince: number?, -- start of the continuous out-of-deaggro stretch
	retreatDeadline: number?, -- failsafe so a fleeing skiff always despawns
	destroyed: boolean,
}

local skiffs: { Skiff } = {}
local patrols: { Skiff } = {}
local patrolRespawnAt: { [string]: number } = {}
local lastRamAt: { [Model]: number } = {}
local skiffCounter = 0

type Encounter = {
	skiff: Skiff,
	startedAt: number, -- aggro os.clock() (PirateAmbushStart -> End duration)
}

-- Target userId -> live ambush (one drama event per crew at a time, §4.1).
local activeEncounters: { [number]: Encounter } = {}
-- userId -> os.clock() until which the director will not roll that crew.
local pirateCooldownUntil: { [number]: number } = {}
-- userId -> the scripted onboarding ambush already fired this session
-- (per-profile persistence via questFlags["FirstAmbushSeen"] is
-- ProfileService-owned and NOT wired here — see notes).
local firstAmbushDone: { [number]: boolean } = {}

type LegState = {
	inLeg: boolean,
	legStartedAt: number,
	rolled: boolean, -- this leg's single pirate roll is spent
	rollAt: number?, -- os.clock() the leg's roll fires
	legsCompleted: number,
	firstAmbushAt: number?, -- os.clock() the scripted skiff spawns
	lastWaters: CombatData.WatersId,
}

-- Keyed by the boat MODEL (BoatService records are not exported); cleared
-- when the model's tag goes away (despawn/wreck-rebuild) via the
-- GetInstanceRemovedSignal handler below (KrakenService's mirror pattern,
-- init.luau:1825-1839 — M2.1 housekeeping: the table previously leaked one
-- entry per despawned/destroyed boat model for the server's lifetime).
local legsByBoat: { [Model]: LegState } = {}

local PIRATE_TIERS = CombatData.PIRATE_TIERS
local SKIFF_LOW_HP_FRACTION = 0.25 -- retreat threshold (§5.2 step 6b)

-- The catalog cast mirrors TradeService: TREASURE_CATALOG is string-keyed
-- at runtime but a sealed table in types, so cast once for strict indexing.
local TREASURE_CATALOG = ProfileData.TREASURE_CATALOG :: { [string]: ProfileData.TreasureDef }
if TREASURE_CATALOG[PLUNDER_ITEM_ID] == nil then
	warn("[CombatService] PLUNDER_ITEM_ID " .. PLUNDER_ITEM_ID .. " is not in ProfileData.TREASURE_CATALOG")
end

local function boatOwnerUserId(boat: Model): number?
	-- The contract names boats exactly "PlayerBoat_<userId>".
	return tonumber(string.match(boat.Name, "^PlayerBoat_(%d+)$"))
end

local SEAT_NAMES = { "DriverSeat", "GunnerSeat" }

-- Crew aboard (§4.1 rule 5: encounters only target MANNED boats).
local function seatedCount(boat: Model): number
	local count = 0
	for _, seatName in SEAT_NAMES do
		local seat = boat:FindFirstChild(seatName)
		if seat ~= nil and seat:IsA("VehicleSeat") and seat.Occupant ~= nil then
			count += 1
		end
	end
	return count
end

local function forgetSkiff(skiff: Skiff): ()
	local list = if skiff.isPatrol then patrols else skiffs
	for index = #list, 1, -1 do
		if list[index] == skiff then
			table.remove(list, index)
		end
	end
end

-- Encounter teardown: cooldown bookkeeping (§4.1 rule 3) + PirateAmbushEnd
-- (SPEC-M5 §1.3 catalog event; named owner CombatService). No-ops when no
-- ambush is live for this crew.
--
-- INTEGRATOR SEAM (SPEC-M3 §9.2 "CombatService (M2 interface)" → win_ambush):
-- outcome "won" is reached only from sinkSkiff (the crew sank the skiff), so
-- it IS the §9.2 "win 1 pirate ambush" unit; "fled"/"lost" never count. The
-- listener is fired AFTER the tag/cooldown/telemetry teardown, resolved to
-- the Player here (a left player has no profile to credit — skipped), so the
-- wiring in main.server.lua can bridge it to QuestService.notifyAmbushWon
-- (player-first, server-only progress — the client never reports it).
local ambushWonListener: ((player: Player) -> ())? = nil

function CombatService.setAmbushWonListener(fn: ((player: Player) -> ())?)
	ambushWonListener = fn
end

local function endEncounter(userId: number, outcome: "won" | "fled" | "lost"): ()
	local encounter = activeEncounters[userId]
	if encounter == nil then
		return
	end
	activeEncounters[userId] = nil
	-- Tag seam down (startEncounter adds it): the ambush is over, so a wreck
	-- from here on is not pirate-caused (SPEC-M2 §10.3.4/§15.2).
	if encounter.skiff.targetBoat ~= nil then
		CollectionService:RemoveTag(encounter.skiff.targetBoat, "PirateEncounter")
	end
	pirateCooldownUntil[userId] = os.clock() + PIRATE_COOLDOWN
	Telemetry.push(
		Telemetry.newPirateAmbushEnd(userId, encounter.skiff.ambushId, outcome, os.clock() - encounter.startedAt)
	)
	if outcome == "won" then
		local listener = ambushWonListener
		if listener ~= nil then
			local player = Players:GetPlayerByUserId(userId)
			if player ~= nil then
				listener(player)
			end
		end
	end
end

local function beginRetreat(skiff: Skiff, failsafeSeconds: number?): ()
	if skiff.state == "retreat" or skiff.destroyed then
		return
	end
	skiff.state = "retreat"
	skiff.retreatDeadline = os.clock() + (failsafeSeconds or SKIFF_RETREAT_LIFETIME)
end

local function despawnSkiff(skiff: Skiff, outcome: "won" | "fled" | "lost"): ()
	if skiff.destroyed then
		return
	end
	skiff.destroyed = true
	endEncounter(skiff.targetUserId, outcome)
	forgetSkiff(skiff)
	skiff.model:Destroy()
end

--------------------------------------------------------------------
-- Loot crate (§5.5): floats at the wreck; Plunder prompt (hold 0.5 s,
-- range 10, server re-verified); crew-bound PLUNDER_BIND_TIME then public;
-- doubloons via the TradeService pattern (mutate profile -> fireSync ->
-- DoubloonDelta(newTotal, source)) and the pearl via IslandService's
-- inventory-merge pattern. Plundered telemetry fires on the grant since the
-- PC2 Lane A2 catalog extension added PlunderCollected (the flag below is
-- resolved; the yield pushed is the post-multiplier amount).
--------------------------------------------------------------------

local function spawnLootCrate(position: Vector3, ownerUserId: number, tierData: CombatData.PirateTier?): ()
	local td = tierData or PIRATE_TIERS.skiff
	local crate = Instance.new("Part")
	crate.Name = "LootCrate"
	crate.Size = Vector3.new(2, 1.5, 2)
	crate.Color = Color3.fromRGB(133, 94, 58)
	crate.Material = Enum.Material.WoodPlanks
	-- Floating at the waterline (water top Y = 0, CONTRACT §2); anchored,
	-- with a bounded gentle bob that dies with the crate.
	crate.CFrame = CFrame.new(position.X, PLUNDER_BOB_Y_MIN, position.Z)
	crate.Anchored = true
	crate.TopSurface = Enum.SurfaceType.Smooth
	crate.BottomSurface = Enum.SurfaceType.Smooth
	crate.CanCollide = false
	crate.CanQuery = false
	crate.CanTouch = false

	local bob = TweenService:Create(
		crate,
		TweenInfo.new(PLUNDER_BOB_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ CFrame = CFrame.new(position.X, PLUNDER_BOB_Y_MAX, position.Z) }
	)
	bob:Play()

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Plunder"
	prompt.ObjectText = "Loot Crate"
	prompt.HoldDuration = PLUNDER_PROMPT_HOLD
	prompt.MaxActivationDistance = PLUNDER_PROMPT_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = crate

	local spawnedAt = os.clock()
	local plundered = false
	prompt.Triggered:Connect(function(player: Player)
		if plundered then
			return
		end
		-- Crew-bound window (§5.5): the ambushed crew only, then public.
		if os.clock() - spawnedAt < PLUNDER_BIND_TIME and player.UserId ~= ownerUserId then
			return
		end
		-- ProximityPrompt.Triggered is client-initiated; re-verify reach.
		local character = player.Character
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		if root == nil or not root:IsA("BasePart") then
			return
		end
		if (root.Position - crate.Position).Magnitude > PLUNDER_PROMPT_DISTANCE then
			return
		end
		local profile = ProfileService.getProfile(player)
		if profile == nil then
			return -- profile not loaded; nothing to credit
		end
		plundered = true

		-- Doubloons (§5.5 T1: 15-30) — TradeService pattern: mutate, sync
		-- FIRST, then DoubloonDelta(newTotal, source). PLUNDER_SOURCE is
		-- outside SPEC-M3 §11.3's canonical union — flagged, see notes.
		-- M4 Pirate Armada (SPEC-M4-M5-LiveOps §6.3): scale the ROLLED amount
		-- by pirateLootMultiplier and round half-up back to an integer (the
		-- published 15-30 roll stays published — the multiplier scales the
		-- yielded doubloons, never an item-roll weight). The pearl grant
		-- below stays as authored.
		local plunderYield = math.floor(
			rng:NextInteger(td.lootMin, td.lootMax) * LiveOpsService.getModifier("pirateLootMultiplier") + 0.5
		)
		profile.doubloons += plunderYield
		-- Pearl — IslandService's mergeTreasure pattern (:213-220): +1 an
		-- existing stack, else append a fresh one.
		local merged = false
		for _, stack in ipairs(profile.treasureInventory) do
			if stack.itemId == PLUNDER_ITEM_ID then
				stack.count += 1
				merged = true
				break
			end
		end
		if not merged then
			table.insert(profile.treasureInventory, { itemId = PLUNDER_ITEM_ID, count = 1 })
		end
		ProfileService.fireSync(player)
		doubloonDelta:FireClient(player, profile.doubloons, PLUNDER_SOURCE)
		-- A-lane telemetry (PC2 Lane A2 catalog extension): the plunder payout
		-- IS a catalog event now — PlunderCollected carries the YIELDED
		-- doubloons (post-multiplier, e.g. goldenCurrent's ×1.5) so the
		-- per-event yield is measurable. Same direct-push pattern as this
		-- service's PirateAmbushStart/End emitters above; the payload is one
		-- number — no names, no free text (SPEC-M5 §3).
		Telemetry.push(Telemetry.newPlunderCollected(player.UserId, plunderYield))

		crate:Destroy() -- bob tween + prompt die with it
	end)

	crate.Parent = workspace
	Debris:AddItem(crate, PLUNDER_CRATE_LIFETIME)
end

--------------------------------------------------------------------
-- Sink (§5.2 step 7): wood-splinter cue, crate drop, 2.5 s sink tween,
-- model despawns 5 s after the crate spawns.
--------------------------------------------------------------------

local function sinkSkiff(skiff: Skiff): ()
	if skiff.destroyed then
		return
	end
	skiff.destroyed = true
	endEncounter(skiff.targetUserId, "won")
	forgetSkiff(skiff)

	-- Drive offline so the tween owns the motion; welded parts follow.
	skiff.force.Enabled = false
	skiff.turn.Enabled = false

	-- Audio contract: wood splinter at the wreck (AUDIO-PACK §1 recorded id).
	playCue(skiff.hull.Position, SOUND_WOOD_SPLINTER, SPLINTER_PARAMS)
	spawnLootCrate(skiff.hull.Position, skiff.targetUserId, skiff.tierData)
	if skiff.isPatrol and skiff.patrolWatersId ~= nil then
		patrolRespawnAt[skiff.patrolWatersId] = os.clock() + PATROL_RESPAWN_COOLDOWN
	end

	local sinkTween = TweenService:Create(
		skiff.hull,
		TweenInfo.new(SKIFF_SINK_TIME, Enum.EasingStyle.Linear),
		{ CFrame = skiff.hull.CFrame - Vector3.new(0, 8, 0) }
	)
	sinkTween:Play()
	task.delay(SKIFF_SINK_TIME + SKIFF_WRECK_DESPAWN_DELAY, function()
		skiff.model:Destroy()
	end)
end

--------------------------------------------------------------------
-- Skiff volley (§5.2 step 4): closed-form ballistic elevation, lead
-- prediction at 0.7, bell-ish aim error ±10°.
-- TASK-ASKED VERIFICATION: at the spec's fixed 18° elevation the 180
-- studs/s ball's flat range is v^2*sin(2*18°)/g ~= 97 studs — the numbers
-- DO NOT close against the 90-130 standoff band's top. Resolution (every
-- firing number in §5 is TUNE-flagged): the pirate gunner solves
-- sin(2θ) = d*g/v^2 — ceiling v^2/g = 165 studs covers the whole band
-- (130 studs ~ 26°, 90 studs ~ 16.5°); flight 0.5-0.8 s keeps the 0.7 lead
-- dodgeable at the player's 11 studs/s.
--------------------------------------------------------------------

local function skiffVolley(skiff: Skiff): ()
	local targetBoat = skiff.targetBoat
	if targetBoat == nil then
		return
	end
	local td = skiff.tierData
	local ballSpeed = td.ballSpeed
	local maxRange = ballSpeed * ballSpeed / CANNON.gravity
	local muzzle = muzzlePosition(skiff.mount)
	local targetPivot = targetBoat:GetPivot()
	local flat = Vector3.new(targetPivot.X - muzzle.X, 0, targetPivot.Z - muzzle.Z)
	local distance = flat.Magnitude
	if distance < 1e-3 or distance > maxRange then
		return -- degenerate / beyond the ballistic ceiling: hold fire
	end
	local sinTwo = math.clamp(distance * CANNON.gravity / (ballSpeed * ballSpeed), 0, 1)
	local elevation = 0.5 * math.asin(sinTwo) -- low (flatter) solution
	local flightTime = distance / (ballSpeed * math.cos(elevation))
	local targetVelocity = getBoatVelocity(targetBoat)
	local aimPoint = targetPivot.Position + targetVelocity * flightTime * SKIFF_LEAD_FACTOR
	local aimFlat = Vector3.new(aimPoint.X - muzzle.X, 0, aimPoint.Z - muzzle.Z)
	if aimFlat.Magnitude < 1e-3 then
		return
	end
	aimFlat = aimFlat.Unit
	-- Bell-centred error over ±SKIFF_AIM_ERROR_DEG (mean of three uniforms).
	local errorRad =
		math.rad(((rng:NextNumber() + rng:NextNumber() + rng:NextNumber()) / 1.5 - 1) * SKIFF_AIM_ERROR_DEG)
	aimFlat = CFrame.fromAxisAngle(Vector3.yAxis, errorRad) * aimFlat
	local velocity = aimFlat * (ballSpeed * math.cos(elevation)) + Vector3.yAxis * (ballSpeed * math.sin(elevation))
	spawnProjectile(muzzle, velocity, "pirate", td.ballDamage)
	muzzleBurst(skiff.mount, muzzle, velocity.Unit)
	playCue(muzzle, SOUND_CANNON_BOOM, BOOM_PARAMS)
end

--------------------------------------------------------------------
-- Stylized pirate vessel builder (skiff & sloop): dark weathered timber
-- hull, gunwales, raised quarterdeck, bowsprit, tall mast(s), tattered
-- crimson/black sail panels, pennant, cannon barrel, and damage smoke.
--------------------------------------------------------------------

local function makeSkiffPart(
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	parent: Instance,
	material: Enum.Material?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cf
	part.Color = color
	part.Material = material or Enum.Material.WoodPlanks
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function makeSkiffWedge(
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	parent: Instance,
	material: Enum.Material?
): WedgePart
	local wedge = Instance.new("WedgePart")
	wedge.Name = name
	wedge.Size = size
	wedge.CFrame = cf
	wedge.Color = color
	wedge.Material = material or Enum.Material.WoodPlanks
	wedge.TopSurface = Enum.SurfaceType.Smooth
	wedge.BottomSurface = Enum.SurfaceType.Smooth
	wedge.Parent = parent
	return wedge
end

local function weldSkiffPart(part0: BasePart, part1: BasePart): ()
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = part0
	weld.Part1 = part1
	weld.Parent = part1
end

local function attachRigPart(hull: BasePart, part: BasePart): ()
	part.Massless = true
	part.CanCollide = false
	weldSkiffPart(hull, part)
end

local function addDamageSmoke(hull: BasePart): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "DamageSmoke"
	emitter.Texture = "rbxasset://textures/particles/smoke_main.dds"
	emitter.Color = ColorSequence.new(Color3.fromRGB(55, 50, 48), Color3.fromRGB(28, 24, 22))
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.5),
		NumberSequenceKeypoint.new(1, 5.5),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(0.8, 1.6)
	emitter.Speed = NumberRange.new(4, 10)
	emitter.SpreadAngle = Vector2.new(25, 25)
	emitter.Rate = 0
	emitter.Enabled = false
	emitter.Parent = hull
	return emitter
end

local function buildPirateVessel(
	spawnPosition: Vector3,
	targetBoat: Model?,
	targetUserId: number,
	tier: PirateTierId,
	isPatrol: boolean,
	patrolWatersId: CombatData.WatersId?,
	patrolCenter: Vector3?,
	patrolRadius: number
): Skiff
	skiffCounter += 1
	local isSloop = tier == "sloop"
	local td = PIRATE_TIERS[tier]
	local model = Instance.new("Model")
	model.Name = (if isSloop then "PirateSloop_" else "PirateSkiff_") .. skiffCounter

	local hullLen = if isSloop then 26 else 18
	local hullHeight = if isSloop then 3.2 else 2.4
	local hullBeam = if isSloop then 9.5 else 7.0
	local hullColor = if isSloop then SLOOP_HULL_COLOR else SKIFF_HULL_COLOR
	local trimColor = if isSloop then SLOOP_TRIM_COLOR else SKIFF_TRIM_COLOR
	local baseCF = CFrame.new(spawnPosition)

	local hull = makeSkiffPart("Hull", Vector3.new(hullLen, hullHeight, hullBeam), baseCF, hullColor, model)
	hull.CustomPhysicalProperties = PhysicalProperties.new(1.2, 0.3, 0.3)
	model.PrimaryPart = hull

	-- Tapered prow (hull forward axis is local +X)
	local bow = makeSkiffWedge(
		"Bow",
		Vector3.new(hullBeam, hullHeight, if isSloop then 7 else 5),
		baseCF * CFrame.new(hullLen / 2 + (if isSloop then 3.5 else 2.5), 0, 0) * CFrame.Angles(0, -math.pi / 2, 0),
		hullColor,
		model
	)
	attachRigPart(hull, bow)

	-- Bowsprit spar projecting off the prow
	local bowspritLen = if isSloop then 11 else 7.5
	local bowsprit = makeSkiffPart(
		"Bowsprit",
		Vector3.new(bowspritLen, 0.65, 0.65),
		baseCF * CFrame.new(hullLen / 2 + bowspritLen * 0.45, hullHeight * 0.45, 0) * CFrame.Angles(0, 0, 0.22),
		SKIFF_DECK_COLOR,
		model,
		Enum.Material.Wood
	)
	attachRigPart(hull, bowsprit)

	-- Crimson waterline trim + gunwales
	local trim = makeSkiffPart(
		"Trim",
		Vector3.new(hullLen + 0.5, 0.7, hullBeam + 0.5),
		baseCF * CFrame.new(0, hullHeight * 0.25, 0),
		trimColor,
		model,
		Enum.Material.Wood
	)
	attachRigPart(hull, trim)

	-- Raised stern quarterdeck
	local deckLen = if isSloop then 8 else 5.5
	local deck = makeSkiffPart(
		"QuarterDeck",
		Vector3.new(deckLen, 1.4, hullBeam - 0.6),
		baseCF * CFrame.new(-(hullLen / 2 - deckLen / 2), hullHeight * 0.55, 0),
		SKIFF_DECK_COLOR,
		model
	)
	attachRigPart(hull, deck)

	-- Gunwale rails (port & starboard)
	for _, side in { -1, 1 } do
		local rail = makeSkiffPart(
			if side == -1 then "RailPort" else "RailStarboard",
			Vector3.new(hullLen - deckLen * 0.4, 0.9, 0.45),
			baseCF * CFrame.new(deckLen * 0.2, hullHeight * 0.65, side * (hullBeam / 2 - 0.25)),
			trimColor,
			model,
			Enum.Material.Wood
		)
		attachRigPart(hull, rail)
	end

	-- Mast(s), yardarms, tattered crimson/black sail panels, and pennant
	local mastOffsets = if isSloop then { 3.5, -5.0 } else { 0.5 }
	for mIdx, xOff in mastOffsets do
		local mastHeight = if isSloop then (if mIdx == 1 then 19 else 15) else 13
		local sailWidth = if isSloop then (if mIdx == 1 then 10 else 7.5) else 6.8
		local sailHeight = if isSloop then (if mIdx == 1 then 9.5 else 7.5) else 6.5

		local mast = makeSkiffPart(
			"Mast" .. mIdx,
			Vector3.new(if isSloop then 1.2 else 0.95, mastHeight, if isSloop then 1.2 else 0.95),
			baseCF * CFrame.new(xOff, hullHeight * 0.5 + mastHeight / 2 - 0.5, 0),
			SKIFF_DECK_COLOR,
			model,
			Enum.Material.Wood
		)
		attachRigPart(hull, mast)

		local yard = makeSkiffPart(
			"Yard" .. mIdx,
			Vector3.new(0.55, 0.55, sailWidth + 1.4),
			baseCF * CFrame.new(xOff + 0.5, hullHeight * 0.5 + mastHeight * 0.72, 0),
			SKIFF_DECK_COLOR,
			model,
			Enum.Material.Wood
		)
		attachRigPart(hull, yard)

		-- Main tattered black sail
		local sail = makeSkiffPart(
			"Sail" .. mIdx,
			Vector3.new(0.25, sailHeight, sailWidth),
			baseCF * CFrame.new(xOff + 0.7, hullHeight * 0.5 + mastHeight * 0.72 - sailHeight / 2, 0),
			SKIFF_SAIL_COLOR,
			model,
			Enum.Material.Fabric
		)
		attachRigPart(hull, sail)

		-- Crimson war stripe across the sail
		local stripe = makeSkiffPart(
			"SailStripe" .. mIdx,
			Vector3.new(0.32, sailHeight * 0.24, sailWidth - 0.6),
			baseCF * CFrame.new(xOff + 0.72, hullHeight * 0.5 + mastHeight * 0.72 - sailHeight * 0.45, 0),
			SKIFF_SAIL_STRIPE_COLOR,
			model,
			Enum.Material.Fabric
		)
		attachRigPart(hull, stripe)

		-- Pennant flag at masthead
		local flag = makeSkiffPart(
			"Pennant" .. mIdx,
			Vector3.new(3.2, 1.1, 0.18),
			baseCF * CFrame.new(xOff - 1.5, hullHeight * 0.5 + mastHeight - 0.8, 0),
			trimColor,
			model,
			Enum.Material.Fabric
		)
		attachRigPart(hull, flag)
	end

	-- Deck cannon mount + iron barrel
	local mount = makeSkiffPart(
		"CannonMount",
		Vector3.new(1.6, 1.4, 1.6),
		baseCF * CFrame.new(if isSloop then 2 else -hullLen * 0.25, hullHeight * 0.8 + 0.5, 0),
		trimColor,
		model,
		Enum.Material.Metal
	)
	attachRigPart(hull, mount)

	local barrel = makeSkiffPart(
		"CannonBarrel",
		Vector3.new(if isSloop then 4.2 else 3.0, 0.9, 0.9),
		mount.CFrame * CFrame.new(1.4, 0.35, 0),
		Color3.fromRGB(32, 34, 38),
		model,
		Enum.Material.Metal
	)
	attachRigPart(hull, barrel)

	local muzzle = Instance.new("Attachment")
	muzzle.Name = "Muzzle"
	muzzle.Position = Vector3.new(2.8, 0.8, 0)
	muzzle.Parent = mount

	local damageSmoke = addDamageSmoke(hull)

	-- SHARED COMBAT CONTRACT damageable surface + friendly-fire marker.
	CollectionService:AddTag(model, "CombatTarget")
	CollectionService:AddTag(model, "HostileBoat")
	model:SetAttribute("hp", td.hp)
	model:SetAttribute("pirateTier", tier)

	model.Parent = workspace

	-- Server-owned always (§5.1): AI drives it, never a client.
	pcall(function()
		hull:SetNetworkOwner(nil)
	end)

	local forceAttachment = Instance.new("Attachment")
	forceAttachment.Name = "SkiffForceAttachment"
	forceAttachment.Parent = hull

	local force = Instance.new("VectorForce")
	force.Name = "SkiffForce"
	force.Attachment0 = forceAttachment
	force.RelativeTo = Enum.ActuatorRelativeTo.World
	force.ApplyAtCenterOfMass = true
	force.Force = Vector3.zero
	force.Parent = hull

	local turnAttachment = Instance.new("Attachment")
	turnAttachment.Name = "SkiffTurnAttachment"
	turnAttachment.Parent = hull

	local turn = Instance.new("AngularVelocity")
	turn.Name = "SkiffTurn"
	turn.Attachment0 = turnAttachment
	turn.RelativeTo = Enum.ActuatorRelativeTo.World
	turn.AngularVelocity = Vector3.zero
	turn.MaxTorque = if isSloop then 1.2e5 else 6e4
	turn.Parent = hull

	return {
		model = model,
		hull = hull,
		mount = mount,
		force = force,
		turn = turn,
		targetBoat = targetBoat,
		targetUserId = targetUserId,
		tier = tier,
		tierData = td,
		isPatrol = isPatrol,
		patrolWatersId = patrolWatersId,
		patrolCenter = patrolCenter,
		patrolRadius = patrolRadius,
		patrolAngle = rng:NextNumber(0, math.pi * 2),
		damageSmoke = damageSmoke,
		lastHp = td.hp,
		hitFlashUntil = 0,
		ambushId = string.format("%s_%d", tier, skiffCounter),
		state = if isPatrol then "patrol" else "follow",
		scripted = false,
		orbitSign = if rng:NextInteger(0, 1) == 0 then -1 else 1,
		turnRate = 0,
		aggroClock = nil,
		volleyAt = nil,
		deaggroSince = nil,
		retreatDeadline = nil,
		destroyed = false,
	}
end

--------------------------------------------------------------------
-- Ambush start: EncounterAlert to the ambushed crew (STATIC server strings
-- — nothing user-derived, so no TextService pass is required) +
-- PirateAmbushStart telemetry (SPEC-M5 §1.3, owner CombatService).
--------------------------------------------------------------------

local function startEncounter(skiff: Skiff): ()
	local userId = skiff.targetUserId
	local targetBoat = skiff.targetBoat
	if userId <= 0 or targetBoat == nil or activeEncounters[userId] ~= nil then
		return -- one drama event at a time (§4.1 rule 2)
	end
	activeEncounters[userId] = { skiff = skiff, startedAt = os.clock() }
	CollectionService:AddTag(targetBoat, "PirateEncounter")

	local tierLabel = if skiff.tier == "sloop" then "war sloop" else "skiff"
	local message = if skiff.scripted
		then "Pirates! Your first ambush — man the stern cannon!"
		else string.format("Pirates! A hostile %s is closing in.", tierLabel)
	if encounterAlert ~= nil then
		local owner = Players:GetPlayerByUserId(userId)
		if owner ~= nil then
			encounterAlert:FireClient(owner, "pirate", message)
		end
		local gunnerSeat = targetBoat:FindFirstChild("GunnerSeat")
		if gunnerSeat ~= nil and gunnerSeat:IsA("VehicleSeat") and gunnerSeat.Occupant ~= nil then
			local gunner = Players:GetPlayerFromCharacter(gunnerSeat.Occupant.Parent)
			if gunner ~= nil and gunner.UserId ~= userId then
				encounterAlert:FireClient(gunner, "pirate", message)
			end
		end
	end

	local boatTier = 1
	local owner = Players:GetPlayerByUserId(userId)
	local profile = if owner ~= nil then ProfileService.getProfile(owner) else nil
	if profile ~= nil and type(profile.upgrades.boatTier) == "number" and profile.upgrades.boatTier >= 1 then
		boatTier = profile.upgrades.boatTier
	end
	Telemetry.push(
		Telemetry.newPirateAmbushStart(userId, skiff.ambushId, boatTier, math.max(seatedCount(targetBoat), 1))
	)
end

local function clampSpawnPosition(pos: Vector3): Vector3
	return Vector3.new(math.clamp(pos.X, -BOUNDS_XZ, BOUNDS_XZ), 0.5, math.clamp(pos.Z, BOUNDS_Z_MIN, BOUNDS_Z_MAX))
end

-- Choose skiff vs Tier 2 sloop based on waters danger.
local function choosePirateTier(waters: CombatData.WatersId, scripted: boolean): PirateTierId
	if scripted then
		return "skiff"
	end
	if waters == "burntApproach" then
		return "sloop"
	end
	if waters == "burnt" or waters == "pirateFort" then
		return if rng:NextNumber() < 0.6 then "sloop" else "skiff"
	end
	if waters == "jungle" then
		return if rng:NextNumber() < 0.45 then "sloop" else "skiff"
	end
	return "skiff"
end

-- §5.2 step 1: spawn 180-240 studs off the bow-quarter, never in the safe
-- zone (mirror across the target if the roll landed there), inside bounds.
local function spawnSkiffFor(
	targetBoat: Model,
	targetUserId: number,
	scripted: boolean,
	forcedTier: PirateTierId?
): Skiff
	local pivot = targetBoat:GetPivot()
	local waters = CombatData.waters(pivot.Position)
	local tier = forcedTier or choosePirateTier(waters, scripted)
	local flatForward = Vector3.new(pivot.LookVector.X, 0, pivot.LookVector.Z)
	flatForward = if flatForward.Magnitude < 1e-3 then Vector3.zAxis else flatForward.Unit
	local quarter = rng:NextNumber(math.rad(20), math.rad(70)) * (if rng:NextInteger(0, 1) == 0 then -1 else 1)
	local dir = CFrame.fromAxisAngle(Vector3.yAxis, quarter) * flatForward
	local distance = rng:NextNumber(SKIFF_SPAWN_DISTANCE_MIN, SKIFF_SPAWN_DISTANCE_MAX)
	local spawnPosition = clampSpawnPosition(pivot.Position + dir * distance)
	if CombatData.waters(spawnPosition) == "harbor" then
		spawnPosition = clampSpawnPosition(pivot.Position - dir * distance)
	end
	local vessel = buildPirateVessel(spawnPosition, targetBoat, targetUserId, tier, false, nil, nil, 0)
	vessel.scripted = scripted
	table.insert(skiffs, vessel)
	print(
		string.format(
			"[CombatService] %s spawned (%s) vs PlayerBoat_%d",
			vessel.model.Name,
			if scripted then "scripted" else "rolled",
			targetUserId
		)
	)
	return vessel
end

local function spawnPatrolSloop(watersId: CombatData.WatersId, center: Vector3, orbitRadius: number): Skiff
	local angle = rng:NextNumber(0, math.pi * 2)
	local spawnPosition =
		clampSpawnPosition(center + Vector3.new(math.cos(angle) * orbitRadius, 0, math.sin(angle) * orbitRadius))
	local patrol = buildPirateVessel(spawnPosition, nil, 0, "sloop", true, watersId, center, orbitRadius)
	patrol.patrolAngle = angle
	table.insert(patrols, patrol)
	print(string.format("[CombatService] Patrol %s spawned at %s", patrol.model.Name, watersId))
	return patrol
end

-- Update damage smoke & hit-flash visual feedback when HP drops.
local function updateDamageFeedback(skiff: Skiff, hp: number, now: number): ()
	local maxHp = skiff.tierData.hp
	if hp < skiff.lastHp then
		skiff.lastHp = hp
		skiff.hitFlashUntil = now + 0.14
		skiff.hull.Color = Color3.fromRGB(220, 120, 90)
	elseif skiff.hitFlashUntil > 0 and now >= skiff.hitFlashUntil then
		skiff.hitFlashUntil = 0
		skiff.hull.Color = if skiff.tier == "sloop" then SLOOP_HULL_COLOR else SKIFF_HULL_COLOR
	end
	local smoke = skiff.damageSmoke
	if smoke ~= nil then
		local ratio = hp / maxHp
		if ratio <= 0.3 then
			smoke.Enabled = true
			smoke.Rate = 18
		elseif ratio <= 0.65 then
			smoke.Enabled = true
			smoke.Rate = 8
		else
			smoke.Enabled = false
			smoke.Rate = 0
		end
	end
end

-- Drive + steering: same buoyancy spring as the player hull; heading =
-- patrol orbit / close / strafe the standoff band / flee.
local function stepSkiffPhysics(skiff: Skiff, dt: number, distance: number, flatToTarget: Vector3): ()
	local hull = skiff.hull
	local td = skiff.tierData
	local position = hull.Position
	local velocity = hull.AssemblyLinearVelocity
	local mass = hull.AssemblyMass

	local halfHeight = hull.Size.Y / 2
	local submerged = math.clamp((0 - (position.Y - halfHeight)) / hull.Size.Y, 0, 1)
	local buoyancyY = workspace.Gravity * submerged
		+ SKIFF_BUOYANCY_STIFFNESS * (0 - position.Y)
		- SKIFF_BUOYANCY_DAMPING * velocity.Y

	local forward = hull.CFrame.RightVector -- yawed hull: long axis local X
	local flatForward = Vector3.new(forward.X, 0, forward.Z)
	flatForward = if flatForward.Magnitude < 1e-3 then Vector3.zAxis else flatForward.Unit

	local desiredDir = flatForward
	local desiredSpeed = td.maxSpeed
	if skiff.state == "patrol" and skiff.patrolCenter ~= nil then
		skiff.patrolAngle = (skiff.patrolAngle + dt * 0.08 * skiff.orbitSign) % (math.pi * 2)
		local waypoint = skiff.patrolCenter
			+ Vector3.new(
				math.cos(skiff.patrolAngle) * skiff.patrolRadius,
				0,
				math.sin(skiff.patrolAngle) * skiff.patrolRadius
			)
		local toWp = Vector3.new(waypoint.X - position.X, 0, waypoint.Z - position.Z)
		desiredDir = if toWp.Magnitude > 1e-3 then toWp.Unit else flatForward
		desiredSpeed = td.circleSpeed
	else
		local toTarget = if distance >= 1e-3 then flatToTarget.Unit else flatForward
		if skiff.state == "retreat" or distance < SKIFF_STANDOFF_MIN then
			desiredDir = -toTarget
			desiredSpeed = td.maxSpeed
		elseif distance > SKIFF_STANDOFF_MAX then
			desiredDir = toTarget
			desiredSpeed = td.maxSpeed
		else
			skiff.state = "circle"
			desiredDir = (Vector3.new(-toTarget.Z, 0, toTarget.X) * skiff.orbitSign).Unit
			desiredSpeed = td.circleSpeed
		end
	end

	local angleError = math.atan2(flatForward:Cross(desiredDir).Y, flatForward:Dot(desiredDir))
	local targetRate = math.clamp(angleError * 2.5, -SKIFF_TURN_RATE, SKIFF_TURN_RATE)
	local blend = math.clamp(4 * dt, 0, 1)
	skiff.turnRate = skiff.turnRate + (targetRate - skiff.turnRate) * blend
	skiff.turn.AngularVelocity = Vector3.new(0, skiff.turnRate, 0)

	local flatVelocity = Vector3.new(velocity.X, 0, velocity.Z)
	local speedError = math.clamp(desiredSpeed - flatVelocity.Magnitude, -td.maxSpeed, td.maxSpeed)
	local thrustAccel = flatForward * (speedError / math.max(td.maxSpeed, 1) * td.thrustAccel)

	skiff.force.Force = Vector3.new(0, buoyancyY, 0) * mass + (thrustAccel - flatVelocity * SKIFF_DRAG_LINEAR) * mass
end

local function findNearestPlayerBoat(position: Vector3, maxRange: number): (Model?, number?, number)
	local bestBoat: Model? = nil
	local bestOwner: number? = nil
	local bestDist = maxRange
	for _, boatInst in CollectionService:GetTagged("PlayerBoat") do
		if boatInst:IsA("Model") and seatedCount(boatInst) >= 1 then
			local pos = boatInst:GetPivot().Position
			if CombatData.waters(pos) ~= "harbor" then
				local d = Vector3.new(pos.X - position.X, 0, pos.Z - position.Z).Magnitude
				if d <= bestDist then
					bestDist = d
					bestBoat = boatInst
					bestOwner = boatOwnerUserId(boatInst)
				end
			end
		end
	end
	return bestBoat, bestOwner, bestDist
end

local function stepOneVessel(skiff: Skiff, dt: number, now: number): ()
	local hpAttr = skiff.model:GetAttribute("hp")
	local hp = if typeof(hpAttr) == "number" then hpAttr else skiff.tierData.hp
	if hp <= 0 then
		sinkSkiff(skiff)
		return
	end
	updateDamageFeedback(skiff, hp, now)

	local position = skiff.hull.Position

	-- Ambient patrols circle their zone until a manned player enters aggro range.
	if skiff.isPatrol and skiff.targetBoat == nil then
		local nearBoat, nearOwner = findNearestPlayerBoat(position, SKIFF_AGGRO_RADIUS)
		if nearBoat ~= nil and nearOwner ~= nil then
			skiff.targetBoat = nearBoat
			skiff.targetUserId = nearOwner
			skiff.state = "follow"
			skiff.aggroClock = now
			skiff.volleyAt = now + rng:NextNumber(2.5, SKIFF_FIRST_VOLLEY_WINDOW - 1)
			skiff.deaggroSince = nil
			startEncounter(skiff)
		else
			stepSkiffPhysics(skiff, dt, 0, Vector3.zero)
			return
		end
	end

	local targetBoat = skiff.targetBoat
	if targetBoat == nil or targetBoat.Parent == nil then
		if skiff.isPatrol then
			endEncounter(skiff.targetUserId, "fled")
			skiff.targetBoat = nil
			skiff.targetUserId = 0
			skiff.state = "patrol"
			skiff.aggroClock = nil
			skiff.volleyAt = nil
			stepSkiffPhysics(skiff, dt, 0, Vector3.zero)
		else
			despawnSkiff(skiff, "fled")
		end
		return
	end

	local targetPivot = targetBoat:GetPivot()
	local targetHull = targetBoat:FindFirstChild("Hull")
	local targetHullHp = if targetHull ~= nil and targetHull:IsA("BasePart")
		then targetHull:GetAttribute("hullHp")
		else nil
	if typeof(targetHullHp) == "number" and targetHullHp <= 0 then
		endEncounter(skiff.targetUserId, "lost")
		if skiff.isPatrol then
			skiff.targetBoat = nil
			skiff.targetUserId = 0
			skiff.state = "patrol"
			skiff.aggroClock = nil
			skiff.volleyAt = nil
			return
		end
		beginRetreat(skiff, 10)
	end

	local flatToTarget = Vector3.new(targetPivot.X - position.X, 0, targetPivot.Z - position.Z)
	local distance = flatToTarget.Magnitude

	if
		CombatData.waters(targetPivot.Position) == "harbor"
		or (position - CombatData.WATERS.harborCenter).Magnitude <= SKIFF_HARBOR_TURN_AWAY
	then
		if skiff.isPatrol then
			endEncounter(skiff.targetUserId, "fled")
			skiff.targetBoat = nil
			skiff.targetUserId = 0
			skiff.state = "patrol"
			skiff.aggroClock = nil
			skiff.volleyAt = nil
		else
			beginRetreat(skiff, nil)
		end
	end

	if skiff.state ~= "retreat" and skiff.state ~= "patrol" then
		if skiff.aggroClock == nil and distance <= SKIFF_AGGRO_RADIUS then
			skiff.aggroClock = now
			skiff.volleyAt = now + rng:NextNumber(2.5, SKIFF_FIRST_VOLLEY_WINDOW - 1)
			startEncounter(skiff)
		end
		if skiff.aggroClock ~= nil then
			if distance > SKIFF_OVERRUN_DISTANCE then
				if skiff.isPatrol then
					endEncounter(skiff.targetUserId, "fled")
					skiff.targetBoat = nil
					skiff.targetUserId = 0
					skiff.state = "patrol"
					skiff.aggroClock = nil
					skiff.volleyAt = nil
				else
					despawnSkiff(skiff, "fled")
				end
				return
			end
			if distance > SKIFF_DEAGGRO_RADIUS then
				skiff.deaggroSince = skiff.deaggroSince or now
				if now - skiff.deaggroSince >= SKIFF_DEAGGRO_TIME then
					if skiff.isPatrol then
						endEncounter(skiff.targetUserId, "fled")
						skiff.targetBoat = nil
						skiff.targetUserId = 0
						skiff.state = "patrol"
						skiff.aggroClock = nil
						skiff.volleyAt = nil
					else
						beginRetreat(skiff, nil)
					end
				end
			else
				skiff.deaggroSince = nil
			end
		end
		if not skiff.isPatrol and hp < skiff.tierData.hp * SKIFF_LOW_HP_FRACTION then
			beginRetreat(skiff, nil)
		end
	end

	local maxRange = skiff.tierData.ballSpeed * skiff.tierData.ballSpeed / CANNON.gravity
	if skiff.state ~= "retreat" and skiff.state ~= "patrol" and skiff.volleyAt ~= nil and now >= skiff.volleyAt then
		skiff.volleyAt = now + skiff.tierData.volleyInterval
		if distance <= maxRange then
			skiffVolley(skiff)
		end
	end

	if skiff.state == "retreat" then
		local deadline = skiff.retreatDeadline
		if distance > SKIFF_OVERRUN_DISTANCE or (deadline ~= nil and now >= deadline) then
			despawnSkiff(skiff, "fled")
			return
		end
	end

	stepSkiffPhysics(skiff, dt, distance, flatToTarget)
end

-- Velocity-gated bow ram proximity sweep (no .Touched spam).
local function stepBowRams(now: number): ()
	local ramCfg = CombatData.RAM
	for _, boatInst in CollectionService:GetTagged("PlayerBoat") do
		if not boatInst:IsA("Model") then
			continue
		end
		local ownerId = boatOwnerUserId(boatInst)
		if ownerId == nil then
			continue
		end
		local ramDamage, selfDamagePct = ramStatsFor(ownerId)
		if ramDamage <= 0 then
			continue
		end
		local cooldownUntil = lastRamAt[boatInst]
		if cooldownUntil ~= nil and now < cooldownUntil then
			continue
		end
		local hull = boatInst:FindFirstChild("Hull")
		if hull == nil or not hull:IsA("BasePart") then
			continue
		end
		local vel = hull.AssemblyLinearVelocity
		local flatVel = Vector3.new(vel.X, 0, vel.Z)
		if flatVel.Magnitude < ramCfg.minSpeed then
			continue
		end
		local forward = hull.CFrame.RightVector
		local flatForward = Vector3.new(forward.X, 0, forward.Z)
		if flatForward.Magnitude < 1e-3 then
			continue
		end
		flatForward = flatForward.Unit
		if flatVel:Dot(flatForward) < ramCfg.minSpeed * 0.5 then
			continue
		end
		local bowPos = hull.Position + flatForward * (hull.Size.X * 0.5)

		local hitAny = false
		local function checkTargetList(list: { Skiff }): ()
			for index = #list, 1, -1 do
				local target = list[index]
				if target.destroyed then
					continue
				end
				local targetHull = target.hull
				local offset = Vector3.new(targetHull.Position.X - bowPos.X, 0, targetHull.Position.Z - bowPos.Z)
				local targetRadius = math.max(targetHull.Size.X, targetHull.Size.Z) * 0.45
				if offset.Magnitude <= ramCfg.hitRadius + targetRadius then
					applyDamage(target.model, ramDamage)
					local knockDir = if offset.Magnitude > 1e-3 then offset.Unit else flatForward
					targetHull.AssemblyLinearVelocity += knockDir * ramCfg.knockbackSpeed
					hullHitImpact(targetHull.Position, ramDamage, "direct")
					hitAny = true
					break
				end
			end
		end
		checkTargetList(skiffs)
		if not hitAny then
			checkTargetList(patrols)
		end
		if hitAny then
			lastRamAt[boatInst] = now + ramCfg.cooldown
			local selfDmg = math.floor(BASE_RAM_SELF_DAMAGE * selfDamagePct / 100 + 0.5)
			if selfDmg > 0 then
				applyPirateHullDamage(boatInst, selfDmg)
			end
		end
	end
end

local function stepSkiffs(dt: number): ()
	local now = os.clock()
	for index = #skiffs, 1, -1 do
		stepOneVessel(skiffs[index], dt, now)
	end
	for index = #patrols, 1, -1 do
		stepOneVessel(patrols[index], dt, now)
	end
	stepBowRams(now)
end

RunService.Heartbeat:Connect(stepSkiffs)

--------------------------------------------------------------------
-- Director tick (SPEC-M2 §4): leg tracking + the per-leg roll.
--------------------------------------------------------------------

task.spawn(function()
	while true do
		task.wait(DIRECTOR_TICK)
		local now = os.clock()
		for _, boatInstance in CollectionService:GetTagged("PlayerBoat") do
			if not boatInstance:IsA("Model") then
				continue
			end
			local boat = boatInstance :: Model
			local ownerUserId = boatOwnerUserId(boat)
			if ownerUserId == nil then
				continue
			end
			local pivot = boat:GetPivot()
			local waters = CombatData.waters(pivot.Position)
			local leg = legsByBoat[boat]
			if leg == nil then
				leg = {
					inLeg = false,
					legStartedAt = now,
					rolled = false,
					rollAt = nil,
					legsCompleted = 0,
					firstAmbushAt = nil,
					lastWaters = waters,
				}
				legsByBoat[boat] = leg
			end
			local wasInHarbor = leg.lastWaters == "harbor"
			leg.lastWaters = waters

			-- Leg END (§4): dock zone, Cherry-pontoon anchorage, or wreck.
			local dockedLeg = waters == "harbor" or (pivot.Position - PONTOON_POSITION).Magnitude <= PONTOON_RADIUS
			if leg.inLeg and dockedLeg then
				leg.inLeg = false
				leg.rolled = false
				leg.rollAt = nil
				leg.firstAmbushAt = nil
				leg.legsCompleted += 1
				continue
			end

			-- Leg START: a MANNED boat leaving the dock zone (§4).
			if not leg.inLeg then
				if wasInHarbor and not dockedLeg and seatedCount(boat) >= 1 then
					leg.inLeg = true
					leg.legStartedAt = now
					leg.rollAt = now + rng:NextNumber(SPAWN_DELAY_MIN, SPAWN_DELAY_MAX)
					-- §4.1 rule 6: a crew's first leg of a session never rolls.
					leg.rolled = leg.legsCompleted == 0
					-- Scripted onboarding ambush (this task): deterministic on
					-- leg 2, and it is that leg's ONLY encounter (§4.1 rule 2).
					if not firstAmbushDone[ownerUserId] and leg.legsCompleted + 1 == FIRST_AMBUSH_LEG then
						leg.firstAmbushAt = now + rng:NextNumber(FIRST_AMBUSH_DELAY_MIN, FIRST_AMBUSH_DELAY_MAX)
						leg.rolled = true
					end
				end
				continue
			end

			-- In-leg: fire the scripted ambush when its timer is due; retry
			-- shortly if the server cap is full or a kraken owns this crew.
			if leg.firstAmbushAt ~= nil and now >= leg.firstAmbushAt then
				leg.firstAmbushAt = nil
				if
					activeEncounters[ownerUserId] == nil
					and not CollectionService:HasTag(boat, "KrakenEncounter")
					and #skiffs < MAX_HOSTILE_SKIFFS
				then
					firstAmbushDone[ownerUserId] = true
					spawnSkiffFor(boat, ownerUserId, true)
				else
					leg.firstAmbushAt = now + 2
				end
				continue
			end

			-- In-leg: the leg's single pirate roll (§4.1 rules 1-5). The
			-- deep band is KrakenService's; a live kraken suppresses via the
			-- "KrakenEncounter" tag; an encounter or the per-crew cooldown
			-- (rule 3) or the server cap blocks the spawn.
			if
				not leg.rolled
				and leg.rollAt ~= nil
				and now >= leg.rollAt
				and waters ~= "deepKrakenBand"
				and not CollectionService:HasTag(boat, "KrakenEncounter")
				and activeEncounters[ownerUserId] == nil
				and (pirateCooldownUntil[ownerUserId] or 0) <= now
				and #skiffs < MAX_HOSTILE_SKIFFS
			then
				leg.rolled = true
				-- M4 Pirate Armada (SPEC-M4-M5-LiveOps §6.3): the frozen odds
				-- term scales by pirateChanceMultiplier through the shared
				-- CombatData.scaledEncounterOdds seam (clamped ≤ 1) — the roll
				-- semantics are untouched. The scripted onboarding ambush above
				-- is deterministic (FIRST_AMBUSH_LEG) and stays unmultiplied.
				local skiffOdds = CombatData.scaledEncounterOdds(
					CombatData.ENCOUNTER_ODDS[waters].skiff,
					LiveOpsService.getModifier("pirateChanceMultiplier")
				)
				if rng:NextNumber() < skiffOdds then
					spawnSkiffFor(boat, ownerUserId, false)
				end
			end
		end
		-- Ambient patrols: spawn ENCOUNTER_ODDS[watersId].patrols sloops around
		-- Jungle, PirateFort, and Burnt when a live PlayerBoat is nearby.
		for _, zone in CombatData.ISLAND_WATERS do
			local wid = zone.watersId
			if wid == "burntApproach" then
				continue -- Burnt's patrols live on the "burnt" row (avoid double-spawning)
			end
			local patrolTarget = CombatData.ENCOUNTER_ODDS[wid].patrols
			if patrolTarget <= 0 then
				continue
			end
			if (patrolRespawnAt[wid] or 0) > now then
				continue
			end
			local nearAny = false
			for _, boatInst in CollectionService:GetTagged("PlayerBoat") do
				if boatInst:IsA("Model") then
					local p = boatInst:GetPivot().Position
					local flatDist = Vector3.new(p.X - zone.center.X, 0, p.Z - zone.center.Z).Magnitude
					if flatDist <= PATROL_ACTIVATION_RADIUS then
						nearAny = true
						break
					end
				end
			end
			if not nearAny then
				continue
			end
			local liveCount = 0
			for _, patrol in patrols do
				if patrol.patrolWatersId == wid then
					liveCount += 1
				end
			end
			if liveCount < patrolTarget then
				local orbitRadius = (zone.halfX or 650) + 180
				spawnPatrolSloop(wid, zone.center, orbitRadius)
			end
		end
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	lastShotAt[player.UserId] = nil
	pirateCooldownUntil[player.UserId] = nil
	firstAmbushDone[player.UserId] = nil
	-- Any skiff on this player loses its target the moment BoatService
	-- despawns the boat; the Parent == nil guard breaks it off ("fled").
end)

-- Boat gone (despawn on owner leave / wreck-rebuild): drop its leg state so
-- the keyed-by-model table cannot grow across the server's lifetime
-- (M2.1 housekeeping — KrakenService's onPlayerBoatRemoved mirror,
-- init.luau:1825-1839). This service's LegState carries no pity books, so
-- the entry is simply cleared; PlayerRemoving above handles the per-user
-- tables, and the despawn fires this signal when BoatService destroys the
-- model (or its wreck rebuild re-tags a fresh model).
CollectionService:GetInstanceRemovedSignal("PlayerBoat"):Connect(function(boat: Instance)
	legsByBoat[boat] = nil
	lastRamAt[boat] = nil
end)

--------------------------------------------------------------------
-- NPC gunner seam (SPEC-M3 §4.4, integrator-exposed for CrewService): the
-- hired gunner mans the boat's ONE stern cannon through the SAME pipeline as
-- a player FireCannon shot, minus the seat requirement. Server-owned (the
-- aim decisions live in CrewService.stepGunners; every rule that gates the
-- shot lives here), so an NPC can never out-fire a seated player:
--   * same cannon presence check (findCannon) and play-bounds check;
--   * same reload cooldown keyed by the boat OWNER'S userId — lastShotAt is
--     the per-player pool, and the owner is the one human on this boat, so
--     the player's gunner seat and the NPC gunner share the physical cannon's
--     reload window (a roster of 2+ gunners still fires one ball per
--     CANNON.cooldown);
--   * same arc clamp (clampAim) around the boat's forward with the fixed
--     muzzle elevation, stamped into the cooldown only after the clamp
--     succeeds (the M2.1 "cooldown burned on clamped shots" housekeeping);
--   * same projectile kind "player" and the OWNER'S cannonTier stats
--     (cannonStatsFor — SPEC-M3 §4.2), so pirate hulls and CombatTargets
--     resolve identically for NPC and player balls.
-- The returned boolean tells the caller whether a shot actually left the
-- muzzle (rejected aims are silent, exactly like onFireCannon).
--------------------------------------------------------------------

-- The hostile skiff currently attacking `boat`'s crew (the live-encounter
-- state), surfaced as its hull part for aim targeting — or nil when no
-- ambush is live (the gunner never fires at nothing, never at another
-- crew's ambush, and never at the kraken — KrakenService owns that event).
function CombatService.findHostileTargeting(boat: Model): BasePart?
	if typeof(boat) ~= "Instance" or not boat:IsA("Model") then
		return nil
	end
	for _, skiff in skiffs do
		if not skiff.destroyed and skiff.targetBoat == boat then
			return skiff.hull
		end
	end
	for _, patrol in patrols do
		if not patrol.destroyed and patrol.targetBoat == boat then
			return patrol.hull
		end
	end
	return nil
end

function CombatService.fireGunnerShot(boat: Model, aim: Vector3): boolean
	-- Payload gates (server-internal call, mirrored from onFireCannon's type
	-- + magnitude gates; NaN fails every comparison, so reject it first).
	if typeof(aim) ~= "Vector3" then
		return false
	end
	local magnitude = aim.Magnitude
	if magnitude ~= magnitude or magnitude < AIM_MAGNITUDE_MIN or magnitude > AIM_MAGNITUDE_MAX then
		return false
	end

	-- Cannon presence + bounds (the §11.3 seat/root proximity checks are the
	-- deliberately-omitted "seat requirement"; there is no player character
	-- to validate for an NPC).
	local gunnerSeat, mount = findCannon(boat)
	if gunnerSeat == nil or mount == nil then
		return false
	end
	if not isInBounds(boat:GetPivot().Position) then
		return false
	end

	-- Shared per-owner reload pool (header note). The owner id comes from the
	-- contract name, never from a client. The NPC fires the OWNER'S cannon:
	-- the owner's purchased cannonTier stats apply (SPEC-M3 §4.2), exactly
	-- like the player path.
	local ownerId = boatOwnerUserId(boat)
	if ownerId == nil then
		return false
	end
	local shotDamage, reloadSeconds = cannonStatsFor(ownerId)
	local now = os.clock()
	local last = lastShotAt[ownerId]
	if last ~= nil and now - last < reloadSeconds then
		return false
	end

	local origin = muzzlePosition(mount)
	local direction = clampAim(gunnerSeat, aim, origin, nil)
	if direction == nil then
		return false
	end
	lastShotAt[ownerId] = now

	local velocity = solveShotVelocity(direction, getBoatVelocity(boat))
	spawnProjectile(origin, velocity, "player", shotDamage)
	muzzleBurst(mount, origin, direction)
	playCue(origin, SOUND_CANNON_BOOM, BOOM_PARAMS)
	return true
end

print(
	"[CombatService] cannon + encounter director online: FireCannon validated (v="
		.. tostring(CANNON.velocity)
		.. ", inherit="
		.. tostring(CANNON.inheritVelocityFactor)
		.. "), pirate skiffs & sloops + ambient patrols + bow ram active"
)

-- Spec/integrator seams exported for Lune TDD verification.
function CombatService.isInBounds(position: Vector3): boolean
	return isInBounds(position)
end

function CombatService.solveElevationRad(aim: Vector3, origin: Vector3?, targetPoint: Vector3?): number
	return solveElevationRad(aim, origin, targetPoint)
end

function CombatService.solveShotVelocity(direction: Vector3, boatVelocity: Vector3): Vector3
	return solveShotVelocity(direction, boatVelocity)
end

function CombatService.spawnSkiffFor(
	targetBoat: Model,
	targetUserId: number,
	scripted: boolean?,
	tier: PirateTierId?
): boolean
	local skiff = spawnSkiffFor(targetBoat, targetUserId, scripted or false, tier)
	return skiff ~= nil
end

return CombatService
