--!strict
-- BoatService — Kraken Seas M1 (CONTRACT §3.4)
-- Builds one greybox player boat PER PLAYER (audit 1.1): hull + driver
-- VehicleSeat + mast/sail, driven by one VectorForce (buoyancy + thrust +
-- linear drag) and one AngularVelocity (turn). Boats moor in slots spread
-- along X at the harbor (Z = 1520) and despawn when their owner leaves.
-- Boarding is a server-handled ProximityPrompt on the driver Seat
-- (seat:Sit). Seated driver receives network ownership (native VehicleSeat
-- input path); server keeps soft authority via a 2 s bounds check with
-- teleport-correction. A vacated boat zeroes velocity and anchors in place
-- (shore anchor, audit 1.3); a dock-end RecallBell teleports an un-manned
-- boat back to its mooring (audit 1.1).
-- M2 additions (SHARED COMBAT CONTRACT): each rig also carries a stern
-- GunnerSeat + CannonMount (both seats board via the same server-handled
-- prompt flow), the model is tagged "PlayerBoat", and the hull gets
-- "maxHp"/"hullHp" number attributes at build. BoatService owns the wreck
-- path (SPEC-M2 §10.3/§15.2): hullHp <= 0 -> sink tween + smoke, the crew
-- knocked overboard + harbor respawn, re-moor via recallBoat, and the
-- BoatDestroyed telemetry emit.
-- M3 additions (SPEC-M3 §4.1/§6.1, §9.2; M2.1 housekeeping G1):
--   * stat application — the owner profile's upgrades apply to their boat
--     when it is built/claimed (OQ-1 resolved: per-player boats): boatTier
--     -> hull speed + hull HP ("maxHp"/"hullHp" = the TIER's HP; contract
--     attribute names unchanged, M2-BUILD-STATE §1), sailsTier -> effective
--     speed multiplier, ramTier >= 1 -> bow ram part (tier 2 reinforced),
--     figurehead -> cosmetic mast-mount part (zero physics). The hull/sail
--     ladder is consumed verbatim from the frozen Shared SHOP_CATALOG
--     (SPEC-M3 §2.5).
--   * play-area bound extension — |x| ≤ 2048, -5600 ≤ z ≤ 2048 (§6.1/OQ-10).
--   * sail odometer — studs sailed integrate server-side per session leg
--     and ship to the integrator's quest hook (sail_two_k, §9.2) through
--     BoatService.setSailListener.
--   * G1 vacate-anchor scoping (SPEC-M2 §3-G1) — the pin-down fires only
--     inside the dock zone or within SHORE_ANCHOR_DISTANCE studs (30 after
--     the C-38 widening) of an island shoreline; mid-ocean vacate coasts to
--     rest (~2 s) unanchored.
-- M4 additions (SPEC-M4-M5-LiveOps §2):
--   * role-seat tags — every role seat instance is born tagged (PROTOCOL
--     §5.4: scripts bind to geometry via CollectionService tags): "RoleSeat"
--     on each, plus its role tag (RoleSeatDriver / RoleSeatGunner /
--     RoleSeatPatcher / RoleSeatPassenger). CrewService consumes the tags
--     for the §2.2 role state machine. The two contract seats (DriverSeat,
--     GunnerSeat) are tagged where they are built; the §2.1 tier-1 layout's
--     missing Patcher station and Passenger bench are ADDED as greybox Seats
--     here (they did not exist — see the buildBoat comments).
--   * no-driver decay (§2.2 step 5): when the Driver seat empties while the
--     boat has throttle, the last commanded thrust FADES to zero over
--     NO_DRIVER_DECAY_SECONDS (the boat drifts, never stops dead — the
--     shipped instant Throttle = 0 vacate reset is replaced by the capture-
--     and-decay below; steer still zeroes immediately).
--   * maxSpeedFor seam — the §4.3 hull-pass auto-scoop gate ("at speed ≤
--     MAX_SPEED") reads the boat's OWN effective cap (§4.1 stat application)
--     through this accessor; CrewService is the consumer.
-- Archipelago Modernization additions (SPEC-ARCHIPELAGO-MODERNIZATION §2/§4,
-- Phase 5.1): vessel thrust/speed scaled by S = √3 (75 → 130) to preserve
-- inter-island travel durations over the expanded coordinate grid; the
-- soft-authority bounds widen to the expanded archipelago; FIRST_ISLAND_
-- POSITION moves with the relocated Cherry Lagoon; hydrodynamic keel drag +
-- a top-speed turn clamp are added against lateral skidding; and a 2 Hz
-- fall-recovery watchdog (C-9 standard: zero .Touched connections) recovers
-- characters below Y = -60 onto their boat's DeckAttachment, or to the
-- Harbor Bay pier spawn when the boat is wrecked or missing.
-- Funnel events emitted here: BoardedBoat, FirstIsland (SPEC-M5-Telemetry-
-- Schema §1.2 rows 2-3; §12.2 item 1 — through the Shared/Telemetry queue
-- the M5 AnalyticsService transport drains, plus the M1 print-to-log
-- convention alongside, the FirstSale emitter's posture).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

-- Shared telemetry (SPEC-M5 §2; server-side only): the wreck path pushes
-- BoatDestroyed — BoatService is that event's named owner (SPEC-M2 §15.2).
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
-- Shared frozen catalogs (SPEC-M3 §2.5): the hull/sail ladder in
-- SHOP_CATALOG is consumed verbatim by the §4.1 stat application below.
local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
-- Server sibling, required first by main.server.lua: boatTier for the
-- BoatDestroyed payload (mirrors CombatService startEncounter's profile read).
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))
-- Server sibling (G1, SPEC-M2 §3-G1): isInDockZone scopes the vacate
-- anchor. main.server.lua requires Boat before Island, so this require
-- boots IslandService (world build + dig binding) at this point; the module
-- cache hands main.server's later require the same table, and every remote
-- exists before any service require, so ordering stays safe.
local IslandService = require(script.Parent:WaitForChild("IslandService"))
local WorldConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WorldConfig"))
local HullBuilder = require(script:WaitForChild("HullBuilder"))

--------------------------------------------------------------------
-- Boat feel constants — TUNE HERE AT PLAYTEST
--------------------------------------------------------------------
-- Waterline rest height. Water top surface is Y = 0 (CONTRACT §2),
-- so a target of 0.25 leaves the 2.5-stud thick hull sitting with its deck at Y = 1.5.
local FLOAT_TARGET_HEIGHT = 0.25
local FLOAT_RESPONSIVENESS = 15
local FLOAT_MAX_VELOCITY = 15
-- Full-throttle forward accel (studs/s^2), applied along the seat's LookVector.
-- Paired with DRAG_LINEAR for a responsive, agile nautical feel. Scaled
-- 75 → 130 by S = √3 to preserve inter-island travel durations over the
-- expanded coordinate grid (SPEC-ARCHIPELAGO-MODERNIZATION §2).
local THRUST_FORCE = 130
-- Horizontal drag accel (studs/s^2) per stud/s of horizontal speed.
-- Terminal speed = THRUST_FORCE / DRAG_LINEAR ≈ MAX_SPEED — keep them paired.
local DRAG_LINEAR = 1
-- Yaw-rate decay (1/s) applied to the commanded turn rate when steer is
-- released (exponential: rate *= e^(-DRAG_ANGULAR * dt)). Higher = the boat
-- stops turning sooner after letting go of A/D.
local DRAG_ANGULAR = 4
-- Max yaw rate (rad/s) at full steer. Sign handled internally (D turns right).
local TURN_TORQUE = 1.6
-- Yaw torque authority: AngularVelocity.MaxTorque is a SCALAR float property.
-- Scaled up for the enlarged hull's yaw moment of inertia (~6.2e4) so the
-- angular velocity constraint achieves responsive steering without saturating.
local TURN_MAX_TORQUE = 6e5 -- TUNE HERE AT PLAYTEST
-- Hydrodynamic stability (SPEC-ARCHIPELAGO-MODERNIZATION §2): at the scaled
-- cruising speed (130 studs/s) an unclamped full-helm turn skids the hull
-- sideways. KEEL_DRAG_LINEAR is extra drag accel (studs/s^2) per stud/s of
-- LATERAL (cross-heading) speed — the keel's grip on the water;
-- TOP_SPEED_TURN_SCALE is the fraction of full-helm yaw rate kept AT the
-- speed cap (quadratic fade from full authority at rest). Both applied in
-- stepBoat below. TUNE HERE AT PLAYTEST.
local KEEL_DRAG_LINEAR = 3
local TOP_SPEED_TURN_SCALE = 0.5
-- Upright stabilization (PGS AlignOrientation): keeps the vessel upright while
-- allowing natural dynamic heel (~10° give) into turns and waves.
local UPRIGHT_MAX_TORQUE = 1.5e5 -- TUNE HERE AT PLAYTEST
local UPRIGHT_RESPONSIVENESS = 12 -- TUNE HERE AT PLAYTEST
-- Speed cap (studs/s). Scaled 75 → 130 by S = √3 (SPEC-ARCHIPELAGO-
-- MODERNIZATION §2); terminal speed still pairs with the constants above:
-- THRUST_FORCE / DRAG_LINEAR = 130/1 = MAX_SPEED.
local MAX_SPEED = 130

-- No-driver decay (M4 §2.2 step 5): seconds over which the last commanded
-- thrust fades to zero after the Driver seat empties. The boat drifts to a
-- stop instead of dying on the spot — a readable "someone grab the wheel"
-- moment. TUNE HERE AT PLAYTEST.
local NO_DRIVER_DECAY_SECONDS = 3

-- Role-seat tags (M4 §2.1 — KEEP STABLE, CrewService consumption): the shared
-- tag every role seat carries, plus one role tag per seat kind. Tag names are
-- the §2.2 binding contract with CrewService; renaming either side breaks
-- role assignment.
local ROLE_SEAT_TAG = "RoleSeat"

-- Soft-authority (server bounds) constants sourced from WorldConfig (Slice C0/C1).
local BOUNDS_CHECK_INTERVAL = 2 -- seconds between server bounds checks
local BOUNDS_XZ = WorldConfig.BOUNDS.xz
local BOUNDS_Z_MIN = WorldConfig.BOUNDS.zMin
local BOUNDS_Z_MAX = WorldConfig.BOUNDS.zMax

-- Subtle ocean swell heave & turn bank feel (Slice C1)
local WAVE_HEAVE_AMPLITUDE = 0.28 -- studs vertical bob
local WAVE_HEAVE_FREQ = 1.15 -- rad/s
local TURN_BANK_RAD = math.rad(7) -- slight heel into turns

-- FirstIsland funnel: fire when the boat enters the Cherry dock approach.
-- SPEC §2 FTUE telemetry invariant relocates Cherry Lagoon to center
-- (1330, 2, -2320); the CHECK is anchored NOT to the terrace center but to
-- the reachable water off the SOUTH shoreline (Z = -2320 + 950/2 ≈ -1845) —
-- the shoreline facing the harbor, where the in-flight Cherry island
-- rebuild places the dock / deep water pocket. A boat sailing the approach
-- sits at Z ≈ -1870..-1920, so the anchor sits at (1330, 2, -1890) and
-- FIRST_ISLAND_RADIUS = 160 sweeps the whole approach corridor
-- (X 1170..1490, Z -1730..-2050). Sampling is per-heartbeat (see
-- checkFirstIsland below), so no pass through the radius can slip between
-- samples regardless of speed.
local FIRST_ISLAND_POSITION = Vector3.new(1330, 2, -1890)
local FIRST_ISLAND_RADIUS = 160
-- The FirstIsland payload islandId (SPEC-M5-Telemetry-Schema §1.2 row 3: a
-- catalog id, v1 = "cherry_blossom" — a ProfileData.ISLAND_IDS member) for
-- the position above; a rename must move both together.
local FIRST_ISLAND_ID = "cherry_blossom"

-- Mooring point where the boat is built: along the pier's water-side flank.
-- Rescaled harbor (SPEC-ARCHIPELAGO §1): shoreline at Z ≈ 1492.5 (center
-- Z 800 + half-footprint 692.5); the pier runs WATER-SIDE (south, +Z) from
-- its land end at Z = 1500 across the upper deck (Z 1500..1566) down to the
-- water-level boarding deck (Z 1566..1610 — HarborIsland.luau:303-313 with
-- DockKit.luau:669-674/711-721), harbor pier mooring at Z = 1520.
local BOAT_SPAWN_CF = CFrame.new(-400, 0.5, 1520)

-- Mooring slots (audit 1.1): one boat per player, spread along X centered on
-- BOAT_SPAWN_CF. Moored hulls are 6 studs wide (the 14-stud axis lies along
-- Z), so 20-stud spacing leaves a 14-stud gap between neighbors.
local MOORING_SLOT_COUNT = 8
local MOORING_SLOT_SPACING = 20

-- Recall bell (audit 1.1): seated on the shore edge by the spawn pad — the
-- pier deck runs Z 1500..1610 (tops Y 6.6 upper / 4.0 lower) with the gangway
-- landing at ≈ (-320, Z 1488), so the bell sits on the sand apron (top Y 2,
-- Z ≤ 1495) instead of hovering over open water.
-- Ringing it pulls the ringer's un-manned boat back to its mooring slot.
local RECALL_BELL_NAME = "RecallBell"
local RECALL_BELL_POSITION = Vector3.new(-396, 3, 1488)
local RECALL_PROMPT_MAX_DISTANCE = 12

-- Board prompt reach (studs). Widened to 26 (Slice C1) so mooring slots
-- across the harbor pier apron can be boarded comfortably without swimming.
local BOARD_PROMPT_MAX_DISTANCE = 26
-- Enlarged greybox hull: length 28 (along travel axis), height 2.5, beam 10.
-- The 28-stud axis is local X; yawing 90° lays that axis along world Z.
local HULL_SIZE = Vector3.new(28, 2.5, 10)
local BOAT_YAW = CFrame.Angles(0, math.pi / 2, 0)
-- Player hull HP (SHARED COMBAT CONTRACT; SPEC-M2 §10.1): written onto the
-- hull as "maxHp"/"hullHp" number attributes at build. Projectile damage
-- lands via the "hp" attribute contract; the wreck path (hullHp <= 0) is
-- OWNED HERE (SPEC-M2 §10.3/§15.2 — BoatService is BoatDestroyed's named
-- emitter) and runs in the wreck section below. M3: the shipped M2 tier-1
-- value AND the v1-tolerant fallback — §4.1 consumption writes the TIER's
-- ladder HP over this at stat application (attribute names unchanged,
-- M2-BUILD-STATE §1).
local HULL_MAX_HP = 100

-- Sail odometer (§9.2 sail_two_k hook — BoatService is the quest's named
-- source event): studs sailed integrate server-side in stepBoat (horizontal
-- AssemblyLinearVelocity × dt) while a MANNED, unanchored hull is under way
-- OUTSIDE the dock zone (the SPEC-M2 §4 leg unit). Progress ships to the
-- integrator's quest hook through BoatService.setSailListener in
-- SAIL_NOTIFY_CHUNK batches mid-leg, with the remainder flushed at leg end
-- (dock re-entry, anchorage/wreck, or despawn).
local SAIL_NOTIFY_CHUNK = 25 -- studs between mid-leg notifies (TUNE HERE AT PLAYTEST)

-- Profile-stat application cadence (§4.1): the profile loads ASYNC after
-- the boat exists, so ensureBoat polls until ProfileService.isLoaded —
-- bounded by the 60 s load-then-kick budget (CONTRACT §3.3).
local PROFILE_APPLY_WAIT_TICK = 0.5 -- s between load polls (TUNE HERE AT PLAYTEST)
local PROFILE_APPLY_MAX_WAIT_TICKS = 120 -- 120 × 0.5 s = 60 s (CONTRACT §3.3 budget)

-- Wreck path (SPEC-M2 §10.3 — TUNE block; §10.3.2's penalty is time only):
-- 3 s sink tween + smoke (§10.3.1), harbor respawn after 5 s (§10.3.2),
-- re-moor through the existing recall path after 10 s (§10.3.3). The
-- §10.2 knock-overboard launch numbers are applied to the seated crew at
-- the wreck (§10.3.1).
local WRECK_SINK_TIME = 3 -- s sink tween (TUNE HERE AT PLAYTEST)
-- C-38: 8 dropped the sunk hull bottom 1 stud BELOW the shallow-water crust
-- bottom (crust Y -8..0, IslandService/init.luau:49-50; open-sea hull center
-- 0.25 -> bottom 0.25 - 8 - 1.25 = -9.0) — the hull hangs anchored in the
-- void. 7 rests the bottom exactly at the crust bottom (-8.0; the boat spec
-- pins sink bottom >= crust bottom). Keep this value >= the crust bottom if
-- the crust ever moves.
local WRECK_SINK_DEPTH = 7 -- studs below the waterline — sinkSkiff's drop (TUNE HERE AT PLAYTEST)
local WRECK_RESPAWN_DELAY = 5 -- s overboard -> harbor SpawnLocation respawn (TUNE HERE AT PLAYTEST)
local WRECK_REMOOR_DELAY = 10 -- s wreck -> re-moor at the slot (TUNE HERE AT PLAYTEST)
local WRECK_LAUNCH_HORIZONTAL = 35 -- studs/s outward horizontal impulse (TUNE HERE AT PLAYTEST; §10.2.1)
local WRECK_LAUNCH_VERTICAL = 30 -- studs/s vertical impulse (TUNE HERE AT PLAYTEST; §10.2.1)
local WRECK_RAGDOLL_TIME = 2 -- s PlatformStand after the launch (TUNE HERE AT PLAYTEST; §10.2.1)
local WRECK_SMOKE_COLOR = Color3.fromRGB(120, 120, 120) -- wreck smoke grey (TUNE HERE AT PLAYTEST)

-- Kraken integration (SPEC-M2 §7.3 step 2 — the ONLY kraken-driven edit in
-- this file): while KrakenService has this hull pinned (grab tentacles
-- welded to it, each a "CombatTarget" the crew shoots off), it sets the
-- hull attribute below and stepBoat scales the driver's thrust by the
-- factor here, so full throttle cannot drag a pinned boat free. The pull
-- drift itself is NOT handled here — KrakenService parents its own
-- VectorForce to the hull (server-written constraint properties drive the
-- assembly under the M1 ownership model, see stepBoat's comment). Attribute
-- name kept in sync BY HAND with KrakenService's KRAKEN_PINNED_ATTRIBUTE.
local KRAKEN_PINNED_ATTRIBUTE = WorldConfig.KRAKEN_PINNED_ATTRIBUTE
local KRAKEN_PINNED_THRUST_SCALE = 0.2 -- TUNE HERE AT PLAYTEST (SPEC-M2 §7.3 step 2)

--------------------------------------------------------------------
-- Boat construction
--------------------------------------------------------------------
type BoatRecord = {
	model: Model,
	hull: BasePart,
	seat: VehicleSeat,
	gunnerSeat: VehicleSeat,
	patcherSeat: Seat,
	passengerSeat: Seat,
	buoyancyForce: VectorForce,
	turnConstraint: AngularVelocity,
	floatConstraint: AlignPosition,
	uprightConstraint: AlignOrientation,
	levelTorque: Torque,
	-- Fall-recovery watchdog teleport target (SPEC-ARCHIPELAGO §4 item 3):
	-- deck-level mount at (0, 3, 2) relative to the hull.
	deckAttachment: Attachment,
	-- commanded yaw rate (rad/s, world Y), smoothed toward steer input
	turnRate: number,
	-- last in-bounds pivot, used for teleport-correction
	lastValidCF: CFrame,
	-- 0-based mooring slot this boat occupies (released when it despawns)
	slot: number,
	-- player UserId -> true, logged BoardedBoat once per player
	boardedOnce: { [number]: boolean },
	-- player UserId -> true, logged FirstIsland once per player
	firstIslandOnce: { [number]: boolean },
	-- os.time() at build — the FirstIsland travelSeconds anchor (SPEC-M5-
	-- Telemetry-Schema §1.2 row 3: "since join"; the boat builds in the same
	-- PlayerAdded tick that starts the session, ensureBoat below).
	builtAt: number,
	-- Owner's UserId (audit 1.1, one boat per player): the wreck path keys
	-- the BoatDestroyed payload and the re-moor guard on it (SPEC-M2 §10.3).
	ownerUserId: number,
	-- true from hullHp <= 0 until the §10.3 re-moor: one-shot guard for the
	-- wreck path, plus the bounds-loop and recall-bell exemptions.
	wrecked: boolean,
	-- Both seats' BoardPrompts: disabled for the wreck window (nobody boards
	-- a sinking hull), re-enabled on the re-moor (SPEC-M2 §10.3.1).
	boardPrompts: { ProximityPrompt },
	-- §4.1 stat consumption (M3): per-boat effective stats. Defaults are the
	-- shipped M2 tier-1 baseline until the owner's profile applies a tier
	-- (applyBoatStats below); stepBoat drives from these, never from the
	-- module constants directly.
	maxSpeed: number,
	thrustAccel: number,
	-- No-driver decay (§2.2 step 5): the last clamped driver throttle at the
	-- moment the Driver seat emptied, and the decay clock (s of drift applied
	-- so far). Zero throttle = no pending drift; the drift is cancelled the
	-- moment any driver sits back down, the hull pins ashore, or the boat
	-- wrecks.
	driftThrottle: number,
	driftAcc: number,
	-- Sail odometer (§9.2): studs integrated this leg, how much of that has
	-- already been reported to the quest hook, and whether a leg is open
	-- (unanchored + manned + outside the dock zone, SPEC-M2 §4).
	sailedStuds: number,
	sailedNotified: number,
	sailingLeg: boolean,
}

local boats: { BoatRecord } = {}

-- UserId -> that player's boat (audit 1.1: one boat per player)
local boatsByUserId: { [number]: BoatRecord } = {}

-- Lowest mooring slot not claimed by a live boat. Slots are exclusive, so a
-- spawning/recalled boat never shares water with a neighbor.
local function findFreeSlot(): number
	for slot = 0, MOORING_SLOT_COUNT - 1 do
		local taken = false
		for _, boat in boats do
			if boat.slot == slot then
				taken = true
				break
			end
		end
		if not taken then
			return slot
		end
	end
	-- More concurrent players than moorings (M1 caps servers well below
	-- MOORING_SLOT_COUNT): stack on slot 0 rather than fail to spawn.
	return 0
end

-- Mooring CFrame for a slot: BOAT_SPAWN_CF slid along X so slots spread
-- symmetrically around the original single-boat mooring point (audit 1.1).
-- Per-slot X nudges (C-38): the slot-7 grid position (X -330) buried its hull
-- (X -335..-325) inside the pier's WEST piling column (X -328..-326 at the
-- Z rows 1504/1522/1566/1588/1606 — DockKit MultiLevel over
-- HarborIsland.luau:303-313; clearance computed -2.0 studs by the C-38
-- scratch driver), an anchored 2×2×2.5 overlap that physics-depenetrates the
-- moment a player boards (hull Anchored=false, setupOwnership below). Slot 7
-- shifts to X -334: 1 stud of clearance to the west piling, 6 studs of
-- hull-vs-hull water to slot 6, still inside the dock zone (dist ≈ 37.7 < 80).
local MOORING_SLOT_X_NUDGE: { [number]: number } = {
	[7] = -4, -- X -330 -> -334 (C-38 piling clearance; verified against every pile)
}

local function mooringCFrame(slot: number): CFrame
	local offset = (slot - (MOORING_SLOT_COUNT - 1) / 2) * MOORING_SLOT_SPACING + (MOORING_SLOT_X_NUDGE[slot] or 0)
	return BOAT_SPAWN_CF + Vector3.new(offset, 0, 0)
end

local function makePart(name: string, size: Vector3, cf: CFrame, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cf
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function weldTo(hull: BasePart, part: BasePart)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = hull
	weld.Part1 = part
	weld.Parent = part
end

local function buildBoat(player: Player): BoatRecord
	-- Claim the lowest free mooring slot (audit 1.1).
	local slot = findFreeSlot()
	local moorCF = mooringCFrame(slot)

	local model = Instance.new("Model")
	model.Name = "PlayerBoat_" .. player.UserId

	-- Hull: enlarged 28×2.5×10 greybox, yawed so the 28-stud axis runs along world Z.
	-- Density is set ABOVE water (1.2 vs Terrain water ≈ 1.0) so the engine's terrain-water
	-- buoyancy is a mild sink and OUR VectorForce spring owns the ride height
	-- (two competing springs would oscillate — art bible §11 water change).
	local hull = makePart("Hull", HULL_SIZE, moorCF * BOAT_YAW, model)
	hull.CustomPhysicalProperties = PhysicalProperties.new(1.2, 0.3, 0.3)
	-- Moored at build (shore anchor, audit 1.3): an un-boarded boat is pinned
	-- to its slot; the boarding prompt / Occupant handler releases it.
	hull.Anchored = true
	model.PrimaryPart = hull

	-- Combat surface (SHARED COMBAT CONTRACT): the hull carries its HP as
	-- number attributes at build; projectiles write "hp" back through
	-- SetAttribute and the wreck path watches hullHp <= 0 (SPEC-M2 §10.3).
	hull:SetAttribute("maxHp", HULL_MAX_HP)
	hull:SetAttribute("hullHp", HULL_MAX_HP)
	-- CollectionService seam: CombatService (and later KrakenService) find
	-- player boats by this tag instead of name parsing.
	CollectionService:AddTag(model, "PlayerBoat")

	-- Driver seat sits on the hull top (deck Y = 1.75 above moorCF) facing the islands.
	-- Identity rotation: LookVector is world -Z = toward Cherry Blossom Island.
	-- Forward helm position (world Z = moorCF.Z - 8), giving a clean view over the foredeck.
	-- MaxSpeed and Torque MUST be 0 to disable Roblox's internal wheeled vehicle physics solver.
	local seat = Instance.new("VehicleSeat")
	seat.Name = "DriverSeat"
	seat.Size = Vector3.new(2, 1, 2)
	seat.CFrame = CFrame.new(moorCF.Position + Vector3.new(0, 1.75, -8))
	seat.HeadsUpDisplay = false
	seat.TopSurface = Enum.SurfaceType.Smooth
	seat.BottomSurface = Enum.SurfaceType.Smooth
	seat.MaxSpeed = 0
	seat.Torque = 0
	-- M4 §2.1 role tags: born tagged — CrewService binds the Driver role via
	-- CollectionService (PROTOCOL §5.4), never a name lookup.
	CollectionService:AddTag(seat, ROLE_SEAT_TAG)
	CollectionService:AddTag(seat, "RoleSeatDriver")
	seat.Parent = model
	weldTo(hull, seat)

	-- Gunner seat (M2, SHARED COMBAT CONTRACT): the second VehicleSeat, at
	-- the stern (+Z side — the DriverSeat/bow side is -Z), facing the bow
	-- like the driver. The stern cannon binds to THIS seat: CombatService
	-- validates FireCannon against its Occupant (SPEC-M2 §6.1).
	-- MaxSpeed and Torque MUST be 0 to prevent internal wheeled vehicle motor torques.
	local gunnerSeat = Instance.new("VehicleSeat")
	gunnerSeat.Name = "GunnerSeat"
	gunnerSeat.Size = Vector3.new(2, 1, 2)
	gunnerSeat.CFrame = CFrame.new(moorCF.Position + Vector3.new(0, 1.75, 7.5))
	gunnerSeat.HeadsUpDisplay = false
	gunnerSeat.TopSurface = Enum.SurfaceType.Smooth
	gunnerSeat.BottomSurface = Enum.SurfaceType.Smooth
	gunnerSeat.MaxSpeed = 0
	gunnerSeat.Torque = 0
	-- M4 §2.1 role tags: the Gunner role seat (the seat the M2 cannon binds
	-- to — name and class unchanged, M2-BUILD-STATE §1).
	CollectionService:AddTag(gunnerSeat, ROLE_SEAT_TAG)
	CollectionService:AddTag(gunnerSeat, "RoleSeatGunner")
	gunnerSeat.Parent = model
	weldTo(hull, gunnerSeat)

	-- Patcher station (M4 §2.1 tier-1 layout): the HUMAN Patcher role seat.
	-- Midships port side (world X = -3, Z = +2), clear of the mast and driver,
	-- leaving a central walkway on the enlarged deck.
	local patcherStation = Instance.new("Seat")
	patcherStation.Name = "PatcherStation"
	patcherStation.Size = Vector3.new(2, 1, 2)
	patcherStation.CFrame = CFrame.new(moorCF.Position + Vector3.new(-3, 1.75, 2))
	patcherStation.Massless = true
	patcherStation.TopSurface = Enum.SurfaceType.Smooth
	patcherStation.BottomSurface = Enum.SurfaceType.Smooth
	-- M4 §2.1 role tags: the Patcher role seat.
	CollectionService:AddTag(patcherStation, ROLE_SEAT_TAG)
	CollectionService:AddTag(patcherStation, "RoleSeatPatcher")
	patcherStation.Parent = model
	weldTo(hull, patcherStation)

	-- Passenger bench (M4 §2.1 tier-1 layout): the Passenger role seat.
	-- Starboard midships (world X = 3, Z = +2), mirror of the Patcher station.
	local crewBench = Instance.new("Seat")
	crewBench.Name = "CrewBench"
	crewBench.Size = Vector3.new(2, 1, 2)
	crewBench.CFrame = CFrame.new(moorCF.Position + Vector3.new(3, 1.75, 2))
	crewBench.Massless = true
	crewBench.TopSurface = Enum.SurfaceType.Smooth
	crewBench.BottomSurface = Enum.SurfaceType.Smooth
	-- M4 §2.1 role tags: the Passenger role seat.
	CollectionService:AddTag(crewBench, ROLE_SEAT_TAG)
	CollectionService:AddTag(crewBench, "RoleSeatPassenger")
	crewBench.Parent = model
	weldTo(hull, crewBench)

	-- Mast + sail (greybox primitives, enlarged to match vessel scale).
	-- Positioned at Z = -2 (behind driver, ahead of midships crew stations).
	local mast =
		makePart("Mast", Vector3.new(1.5, 14, 1.5), CFrame.new(moorCF.Position + Vector3.new(0, 8.25, -2)), model)
	mast.Massless = true
	weldTo(hull, mast)

	local sail = makePart("Sail", Vector3.new(8, 8, 0.3), CFrame.new(moorCF.Position + Vector3.new(0, 8.5, -2)), model)
	sail.Massless = true
	sail.CanCollide = false
	weldTo(hull, sail)

	-- Cannon mount (M2, SHARED COMBAT CONTRACT): stern station pivot part.
	-- Positioned at Z = 11.0 (aft of GunnerSeat Z 6.5..8.5, leaving 1.75 studs deck clearance).
	local cannonMount = makePart(
		"CannonMount",
		Vector3.new(1.5, 1.5, 1.5),
		CFrame.new(moorCF.Position + Vector3.new(0, 2.0, 11.0)),
		model
	)
	cannonMount.Massless = true
	cannonMount.CanCollide = false
	weldTo(hull, cannonMount)

	-- Muzzle anchor: CombatService spawns the projectile and parents the
	-- one-shot flash/smoke burst here (at the greybox barrel's stern tip face).
	-- Local offset in cannonMount aligns with the aft tip of CannonBarrel at Z = 14.5.
	local muzzle = Instance.new("Attachment")
	muzzle.Name = "Muzzle"
	muzzle.Position = Vector3.new(0, 0.1, 3.5)
	muzzle.Parent = cannonMount

	-- Greybox barrel (SPEC-M2 §6.1): decorative tube pointing ASTERN (+Z),
	-- massless + non-collidable. Mounted atop CannonMount, extending from
	-- Z = 10.5 to Z = 14.5 (protruding 0.5 studs past the stern rail).
	local cannonBarrel = makePart(
		"CannonBarrel",
		Vector3.new(1.2, 1.2, 4),
		CFrame.new(moorCF.Position + Vector3.new(0, 2.1, 12.5)),
		model
	)
	cannonBarrel.Massless = true
	cannonBarrel.CanCollide = false
	weldTo(cannonMount, cannonBarrel)

	-- One VectorForce carries buoyancy + thrust + linear drag (CONTRACT §3.4).
	local forceAttachment = Instance.new("Attachment")
	forceAttachment.Name = "BoatForceAttachment"
	forceAttachment.Parent = hull

	local buoyancyForce = Instance.new("VectorForce")
	buoyancyForce.Name = "BoatForce"
	buoyancyForce.Attachment0 = forceAttachment
	buoyancyForce.RelativeTo = Enum.ActuatorRelativeTo.World
	buoyancyForce.ApplyAtCenterOfMass = true
	buoyancyForce.Force = Vector3.zero
	buoyancyForce.Parent = hull

	-- PGS-solver float constraint: holds the hull smoothly at the waterline (Y = 0.25).
	-- PerAxis mode leaves X and Z unconstrained (0 force) so sailing physics are 100% free.
	local floatConstraint = Instance.new("AlignPosition")
	floatConstraint.Name = "BoatFloatAlign"
	floatConstraint.Mode = Enum.PositionAlignmentMode.OneAttachment
	floatConstraint.Attachment0 = forceAttachment
	floatConstraint.ForceLimitMode = Enum.ForceLimitMode.PerAxis
	floatConstraint.MaxAxesForce = Vector3.new(0, 1e6, 0)
	floatConstraint.MaxVelocity = FLOAT_MAX_VELOCITY
	floatConstraint.Responsiveness = FLOAT_RESPONSIVENESS
	floatConstraint.Position = Vector3.new(0, FLOAT_TARGET_HEIGHT, 0)
	floatConstraint.Enabled = false
	floatConstraint.Parent = hull

	-- PGS-solver upright constraint: keeps the boat upright with natural dynamic roll/pitch give.
	local uprightConstraint = Instance.new("AlignOrientation")
	uprightConstraint.Name = "BoatUprightAlign"
	uprightConstraint.Mode = Enum.OrientationAlignmentMode.OneAttachment
	uprightConstraint.AlignType = Enum.AlignType.PrimaryAxisParallel
	uprightConstraint.Attachment0 = forceAttachment
	uprightConstraint.PrimaryAxis = Vector3.new(0, 1, 0)
	uprightConstraint.MaxTorque = UPRIGHT_MAX_TORQUE
	uprightConstraint.Responsiveness = UPRIGHT_RESPONSIVENESS
	uprightConstraint.Enabled = false
	uprightConstraint.Parent = hull

	local turnAttachment = Instance.new("Attachment")
	turnAttachment.Name = "BoatTurnAttachment"
	turnAttachment.Parent = hull

	-- AngularVelocity carries the turn: world-Y spin is commanded hard every
	-- frame, while X/Z use soft torque caps so the hull can heel with turns
	-- and swells (audit 3.2) instead of skating rigidly flat.
	local turnConstraint = Instance.new("AngularVelocity")
	turnConstraint.Name = "BoatTurn"
	turnConstraint.Attachment0 = turnAttachment
	turnConstraint.RelativeTo = Enum.ActuatorRelativeTo.World
	turnConstraint.AngularVelocity = Vector3.zero
	-- M1.7 repair: a tuned NUMBER. This property is a scalar float — the
	-- historical Vector3-style assignment read back 0 and killed steering
	-- entirely; roll/pitch give lives in BoatLevelTorque below instead.
	turnConstraint.MaxTorque = TURN_MAX_TORQUE
	turnConstraint.Parent = hull

	-- Roll/pitch give (audit 3.2, SPEC-M2 §3-G2): soft world-X/Z leveling
	-- torque driven per-frame by stepBoat from the hull's tilt. Y is pinned
	-- to 0 so yaw authority stays solely with BoatTurn.
	local levelTorque = Instance.new("Torque")
	levelTorque.Name = "BoatLevelTorque"
	levelTorque.Attachment0 = turnAttachment
	levelTorque.RelativeTo = Enum.ActuatorRelativeTo.World
	levelTorque.Torque = Vector3.zero
	levelTorque.Parent = hull

	-- DeckAttachment (SPEC-ARCHIPELAGO §4 item 3, Phase 5.1): the fall-recovery
	-- watchdog's teleport target — deck level, (0, 3, 2) relative to the boat.
	local deckAttachment = Instance.new("Attachment")
	deckAttachment.Name = "DeckAttachment"
	deckAttachment.Position = Vector3.new(0, 3, 2)
	deckAttachment.Parent = hull

	model:SetAttribute(WorldConfig.BOAT_SPEED_ATTRIBUTE, 0)
	model:SetAttribute(WorldConfig.BOAT_MAX_SPEED_ATTRIBUTE, MAX_SPEED)
	HullBuilder.applyTierDecor(model, hull, 1, "")
	model:GetAttributeChangedSignal(WorldConfig.CREW_BANNER_ATTRIBUTE):Connect(function()
		local raw = model:GetAttribute(WorldConfig.CREW_BANNER_ATTRIBUTE)
		HullBuilder.updateBanner(model, hull, if typeof(raw) == "string" then raw else "")
	end)

	model.Parent = workspace

	local record: BoatRecord = {
		model = model,
		hull = hull,
		seat = seat,
		gunnerSeat = gunnerSeat,
		patcherSeat = patcherStation,
		passengerSeat = crewBench,
		buoyancyForce = buoyancyForce,
		turnConstraint = turnConstraint,
		floatConstraint = floatConstraint,
		uprightConstraint = uprightConstraint,
		levelTorque = levelTorque,
		deckAttachment = deckAttachment,
		turnRate = 0,
		lastValidCF = moorCF * BOAT_YAW,
		slot = slot,
		boardedOnce = {},
		firstIslandOnce = {},
		builtAt = os.time(),
		ownerUserId = player.UserId,
		wrecked = false,
		boardPrompts = {},
		maxSpeed = MAX_SPEED,
		thrustAccel = THRUST_FORCE,
		driftThrottle = 0,
		driftAcc = NO_DRIVER_DECAY_SECONDS, -- no pending decay on a fresh boat
		sailedStuds = 0,
		sailedNotified = 0,
		sailingLeg = false,
	}
	table.insert(boats, record)
	boatsByUserId[player.UserId] = record
	return record
end

--------------------------------------------------------------------
-- Boarding: server-handled ProximityPrompts (CONTRACT §3.4 — the ONLY
-- boarding mechanism; the HUD "Board" button must not seat players itself).
-- Both seats get one (driver + gunner, SHARED COMBAT CONTRACT); the flow is
-- identical, only the ObjectText differs.
--------------------------------------------------------------------
-- Funnel telemetry (SPEC-M5-Telemetry-Schema §1.2 rows 2-3; §12.2 item 1 —
-- the wiring that replaces the M1 print-to-log emitters): BoardedBoat /
-- FirstIsland push into the Shared/Telemetry queue the M5 AnalyticsService
-- transport drains, keeping the M1 print-to-log convention alongside (the
-- FirstSale emitter's posture, TradeService/init.luau:188-199).
local function boardedBoatTier(boat: BoatRecord): number
	-- §4.1 keys the tier to the OWNER's profile (the boat is the owner's) —
	-- the same read the wreck path uses for the BoatDestroyed payload below.
	-- Fallback 1: the tier-1 baseline the rig runs until the owner's stats
	-- apply.
	local owner = Players:GetPlayerByUserId(boat.ownerUserId)
	local profile = if owner ~= nil then ProfileService.getProfile(owner) else nil
	if profile ~= nil and type(profile.upgrades.boatTier) == "number" and profile.upgrades.boatTier >= 1 then
		return profile.upgrades.boatTier
	end
	return 1
end

--------------------------------------------------------------------
-- G1 vacate-anchor scoping (SPEC-M2 §3-G1; M2.1 housekeeping — the pin-down
-- previously fired on EVERY last-occupant vacate, flash-freezing a fully
-- vacated hull mid-ocean): anchoring on vacate applies ONLY inside the dock
-- zone (IslandService.isInDockZone — now real and exported,
-- IslandService/init.luau:2181) or within SHORE_ANCHOR_DISTANCE studs of an
-- island pad shoreline. Mid-ocean vacate keeps the hull unanchored: throttle
-- zeroes and the existing DRAG_LINEAR coast decays speed exponentially
-- (v(t) = v0·e^(-DRAG_LINEAR·t) — ~2 s to near-rest, the §3-G1 figure,
-- TUNE-able only through DRAG_LINEAR above).
--------------------------------------------------------------------
-- C-38 reviewer-approved widening 24 -> 30: the 24 predates the √3 grid
-- rescale — every mooring slot sits 27 studs from the harbor shoreline rect
-- (slots at Z 1520 vs shoreline maxZ 1493), so the 4 slots OUTSIDE the dock
-- zone (0-3, dock-zone dists 154/134.6/115.4/96.6 vs radius 80) vacated
-- UN-PINNED: 4/8 moorings silently lost the designed pin-on-vacate feature
-- (audit 1.3 / §3-G1). At 30 all 8 slots shore-pin again.
-- DELIBERATE SIDE EFFECT (flagged in the C-38 ERR entry): the widening
-- applies to ALL EIGHT ISLAND_SHORELINES rects, not just the harbor's — a
-- vacate within 30 studs of any island shoreline now anchors where it
-- previously coasted.
local SHORE_ANCHOR_DISTANCE = 30 -- studs, §3-G1 (TUNE HERE AT PLAYTEST)

-- True when this position sits where a pin-down is allowed: the dock zone,
-- or within SHORE_ANCHOR_DISTANCE of any shoreline (0 inside a pad — a hull
-- pressed against/onto a beach counts as ashore).
local function shorePinAllowed(position: Vector3): boolean
	if IslandService.isInDockZone(position) then
		return true
	end
	return WorldConfig.isWithinShoreDistance(position, SHORE_ANCHOR_DISTANCE)
end

local function makeBoardPrompt(boat: BoatRecord, seat: Seat, objectText: string)
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "BoardPrompt"
	prompt.ActionText = "Board"
	prompt.ObjectText = objectText
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = BOARD_PROMPT_MAX_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Enabled = true
	-- Wreck-path registry: the §10.3 wreck window disables both board prompts
	-- (nobody boards a sinking hull) and the re-moor re-enables them.
	table.insert(boat.boardPrompts, prompt)
	prompt.Parent = seat

	prompt.Triggered:Connect(function(player: Player)
		-- Validate payload/actor: needs a live character with a Humanoid.
		local character = player.Character
		if not character then
			return
		end
		-- ProximityPrompt.Triggered is client-initiated and the engine does not
		-- server-validate trigger distance; re-check the prompt's own reach
		-- (BOARD_PROMPT_MAX_DISTANCE) server-side before seating.
		local root = character:FindFirstChild("HumanoidRootPart")
		if not root or not root:IsA("BasePart") then
			return
		end
		if (root.Position - seat.Position).Magnitude > BOARD_PROMPT_MAX_DISTANCE then
			return
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return
		end
		if seat.Occupant ~= nil then
			return
		end
		-- Shore anchor (audit 1.3): never seat a player onto a pinned hull —
		-- release the anchor the moment any boarding prompt is triggered.
		boat.hull.Anchored = false
		-- seat:Sit can throw if the humanoid's state forbids seating; the
		-- prompt handler must not die on it. If the Sit failed while NOBODY
		-- is aboard (either seat), re-pin the boat so it cannot drift off —
		-- but ONLY where a pin is allowed (G1, SPEC-M2 §3-G1): a swimmer's
		-- failed board attempt mid-ocean must not flash-freeze the hull.
		local seated = pcall(function()
			seat:Sit(humanoid)
		end)
		local otherSeat = if seat == boat.seat then boat.gunnerSeat else boat.seat
		if not seated and seat.Occupant == nil and otherSeat.Occupant == nil then
			if shorePinAllowed(boat.hull.Position) then
				boat.hull.Anchored = true
				boat.floatConstraint.Enabled = false
				boat.uprightConstraint.Enabled = false
			end
		end
	end)

	-- Hide the prompt while someone is in THIS seat.
	seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		prompt.Enabled = seat.Occupant == nil
	end)
end

local function setupBoarding(boat: BoatRecord)
	makeBoardPrompt(boat, boat.seat, "Boat")
	makeBoardPrompt(boat, boat.gunnerSeat, "Cannon")
	makeBoardPrompt(boat, boat.patcherSeat, "Patcher")
	makeBoardPrompt(boat, boat.passengerSeat, "Passenger")
end

--------------------------------------------------------------------
-- Network ownership (CONTRACT §3.4, explicit M1 ownership model):
-- the seated DRIVER owns the assembly so VehicleSeat Throttle/Steer
-- replicate natively; everyone else leaves it server-owned.
--------------------------------------------------------------------
local function setupOwnership(boat: BoatRecord)
	boat.seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		local occupant = boat.seat.Occupant
		if occupant == nil then
			-- Vacated the wheel: reclaim for the server and kill any stale
			-- input. Ownership is reclaimed BEFORE any anchoring — the
			-- network ownership API errors on anchored parts. The pin-down
			-- (shore anchor, audit 1.3) fires only when the gunner seat is
			-- empty too AND the hull sits where a pin is allowed (G1,
			-- SPEC-M2 §3-G1): hopping Driver->Gunner mid-fight must not
			-- flash-freeze a manned boat under the remaining player, and a
			-- mid-ocean vacate coasts to rest over ~VACATE_COAST_SECONDS
			-- with the hull unanchored (bounds loop keeps soft authority).
			-- M4 §2.2 step 5: the last commanded throttle is CAPTURED (not
			-- discarded) and fades to zero over NO_DRIVER_DECAY_SECONDS in
			-- stepBoat — the boat drifts, it never stops dead. Steer still
			-- zeroes immediately (the boat stops turning, only thrust fades).
			local lastThrottle = math.clamp(boat.seat.Throttle, -1, 1)
			boat.seat.Throttle = 0
			boat.seat.Steer = 0
			boat.driftThrottle = lastThrottle
			boat.driftAcc = 0
			pcall(function()
				boat.hull:SetNetworkOwner(nil)
			end)
			if boat.gunnerSeat.Occupant == nil then
				if shorePinAllowed(boat.hull.Position) then
					boat.hull.AssemblyLinearVelocity = Vector3.zero
					boat.hull.AssemblyAngularVelocity = Vector3.zero
					boat.hull.Anchored = true
					boat.floatConstraint.Enabled = false
					boat.uprightConstraint.Enabled = false
					-- Pinned ashore: no drift to decay (the stale throttle
					-- must not resurrect when a later boarding un-pins).
					boat.driftThrottle = 0
				end
			end
			return
		end
		-- Shore anchor release (audit 1.3): the moment anyone sits, the hull
		-- goes live again. This runs BEFORE ownership is granted — the
		-- network ownership API errors on anchored parts.
		boat.hull.Anchored = false
		-- A driver is back: the §2.2 step 5 drift is cancelled (native
		-- throttle owns the boat again from this frame).
		boat.driftThrottle = 0
		local player = Players:GetPlayerFromCharacter(occupant.Parent)
		if player == nil then
			-- Non-player occupant (NPC crew in M2): stays server-owned.
			return
		end
		pcall(function()
			boat.hull:SetNetworkOwner(player)
		end)
		if not boat.boardedOnce[player.UserId] then
			boat.boardedOnce[player.UserId] = true
			-- BoardedBoat (SPEC-M5-Telemetry-Schema §1.2 row 2; §12.2 item 1):
			-- Shared/Telemetry push + the M1 print convention. Payload boatTier
			-- = the boarded boat's tier (owner's profile, boardedBoatTier).
			local boatTier = boardedBoatTier(boat)
			Telemetry.push(Telemetry.newBoardedBoat(player.UserId, boatTier))
			print(string.format("[Funnel] BoardedBoat: %s (boatTier %d)", tostring(player.UserId), boatTier))
		end
	end)

	-- Gunner seat (M2): boarding mirrors the shore-anchor rules but NEVER
	-- touches network ownership — the assembly stays owned by the seated
	-- driver, or the server when driverless (CONTRACT §3.4).
	boat.gunnerSeat:GetPropertyChangedSignal("Occupant"):Connect(function()
		local occupant = boat.gunnerSeat.Occupant
		if occupant == nil then
			if boat.seat.Occupant == nil then
				-- Last player off (via the cannon): same reclaim + G1-scoped
				-- pin-down as a driver vacate above — mid-ocean vacate coasts
				-- to rest instead of flash-freezing (SPEC-M2 §3-G1).
				pcall(function()
					boat.hull:SetNetworkOwner(nil)
				end)
				if shorePinAllowed(boat.hull.Position) then
					boat.hull.AssemblyLinearVelocity = Vector3.zero
					boat.hull.AssemblyAngularVelocity = Vector3.zero
					boat.hull.Anchored = true
					boat.floatConstraint.Enabled = false
					boat.uprightConstraint.Enabled = false
				end
			end
			return
		end
		-- Shore anchor release (audit 1.3): a gunner boarding a moored boat
		-- un-pins it exactly like a driver would.
		boat.hull.Anchored = false
		local player = Players:GetPlayerFromCharacter(occupant.Parent)
		if player ~= nil and not boat.boardedOnce[player.UserId] then
			boat.boardedOnce[player.UserId] = true
			-- BoardedBoat (gunner seat): same push + print as the driver seat.
			local boatTier = boardedBoatTier(boat)
			Telemetry.push(Telemetry.newBoardedBoat(player.UserId, boatTier))
			print(string.format("[Funnel] BoardedBoat: %s (boatTier %d)", tostring(player.UserId), boatTier))
		end
	end)
end

--------------------------------------------------------------------
-- Physics loop: buoyancy + thrust + drag (one VectorForce) and turn
-- (AngularVelocity). Runs every Heartbeat on the server; property writes
-- replicate to the owning client, which simulates the assembly (M1 model).
--------------------------------------------------------------------

--------------------------------------------------------------------
-- Sail odometer (§9.2 sail_two_k hook — the integrator's quest seam). The
-- integrator registers one listener; BoatService notifies it server-side
-- with (player, studs) batches — studs integrated HERE, never reported by
-- a client (§5.1). Mid-leg batches land every SAIL_NOTIFY_CHUNK studs; the
-- remainder flushes when the leg closes (dock re-entry / anchorage / wreck
-- / despawn).
--------------------------------------------------------------------
local sailListener: ((player: Player, studs: number) -> ())? = nil

-- Report `studs` of the boat's leg to the listener, attributed to the boat's
-- OWNER (the boat is theirs; quests key on the owner). No owner in-game ->
-- the studs still count as reported (session odometer; a rejoin restarts).
local function notifySailed(boat: BoatRecord, studs: number)
	if studs <= 0 then
		return
	end
	boat.sailedNotified += studs
	local listener = sailListener
	if listener == nil then
		return
	end
	local owner = Players:GetPlayerByUserId(boat.ownerUserId)
	if owner == nil then
		return
	end
	listener(owner, studs)
end

-- Close any open sailing leg (SPEC-M2 §4 leg unit): flush the unreported
-- remainder and reset the per-leg counters.
local function closeSailLeg(boat: BoatRecord)
	if not boat.sailingLeg then
		return
	end
	boat.sailingLeg = false
	notifySailed(boat, boat.sailedStuds - boat.sailedNotified)
	boat.sailedStuds = 0
	boat.sailedNotified = 0
end

local function isBoatManned(boat: BoatRecord): boolean
	for _, child in boat.model:GetChildren() do
		if child:IsA("Seat") and child.Occupant ~= nil then
			return true
		end
	end
	return false
end

local function stepBoat(boat: BoatRecord, dt: number)
	local hull = boat.hull

	-- Shore anchor (audit 1.3): a pinned hull skips the buoyancy/thrust loop
	-- cleanly — keep the force and turn targets zeroed so nothing stale kicks
	-- the boat the moment it is un-anchored for boarding.
	if hull.Anchored then
		boat.floatConstraint.Enabled = false
		boat.uprightConstraint.Enabled = false
		boat.buoyancyForce.Force = Vector3.zero
		boat.turnConstraint.AngularVelocity = Vector3.zero
		boat.levelTorque.Torque = Vector3.zero
		boat.turnRate = 0
		closeSailLeg(boat) -- an anchored hull is not sailing: close any leg
		return
	end

	boat.floatConstraint.Enabled = true
	boat.uprightConstraint.Enabled = true

	-- Subtle ocean swell heave & turn-bank feel (Slice C1).
	local phase = os.clock() * WAVE_HEAVE_FREQ + boat.slot * 0.9
	local heave = math.sin(phase) * WAVE_HEAVE_AMPLITUDE
	boat.floatConstraint.Position = Vector3.new(0, FLOAT_TARGET_HEIGHT + heave, 0)

	local position = hull.Position
	local velocity = hull.AssemblyLinearVelocity
	local mass = hull.AssemblyMass

	-- Thrust along the seat's LookVector (forward = toward the bow). Throttle
	-- and Steer are CLAMPED to [-1, 1]: they replicate from the owning driver
	-- client, so an unclamped value would let a modified client command
	-- arbitrary thrust/turn beyond the tuned envelope (review finding).
	local throttle = math.clamp(boat.seat.Throttle, -1, 1)
	local horizontalSpeed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
	-- Kraken pin (SPEC-M2 §7.3 step 2): KrakenService sets the hull attribute
	-- while grab tentacles are welded on; pinned thrust is scaled so the crew
	-- must shoot the tentacles off instead of dragging the boat free.
	local thrustScale = 1
	if hull:GetAttribute(KRAKEN_PINNED_ATTRIBUTE) == true then
		thrustScale = KRAKEN_PINNED_THRUST_SCALE
	end
	local thrustAccel = Vector3.zero
	if throttle ~= 0 and horizontalSpeed <= boat.maxSpeed then
		thrustAccel = boat.seat.CFrame.LookVector * (boat.thrustAccel * throttle * thrustScale)
	end

	-- No-driver decay (M4 §2.2 step 5): with the wheel empty and a captured
	-- throttle, the last commanded thrust keeps pushing at a linearly fading
	-- fraction (1 at vacate -> 0 after NO_DRIVER_DECAY_SECONDS) — the boat
	-- drifts on and settles, instead of the shipped instant Throttle = 0
	-- cutting it dead. Same envelope as live thrust: the §7.3 kraken-pin
	-- scale applies, and the maxSpeed gate holds (a drifting boat cannot
	-- accelerate past its own cap).
	if boat.seat.Occupant == nil and boat.driftThrottle ~= 0 then
		boat.driftAcc += dt
		if boat.driftAcc >= NO_DRIVER_DECAY_SECONDS then
			boat.driftThrottle = 0 -- faded out: stop paying the check
		else
			local fade = 1 - boat.driftAcc / NO_DRIVER_DECAY_SECONDS
			if horizontalSpeed <= boat.maxSpeed then
				thrustAccel += boat.seat.CFrame.LookVector * (boat.thrustAccel * boat.driftThrottle * fade * thrustScale)
			end
		end
	end

	-- Linear drag on the horizontal plane (vertical is governed by AlignPosition).
	local dragAccel = -Vector3.new(velocity.X, 0, velocity.Z) * DRAG_LINEAR

	-- Hydrodynamic keel drag (SPEC-ARCHIPELAGO §2): the LATERAL component of
	-- the horizontal velocity (relative to the seat's heading) damps harder
	-- than the DRAG_LINEAR base, so a high-speed turn carves instead of
	-- skidding sideways. Flat-projection keeps the dot product off a tilted
	-- look vector (the hull heels into turns).
	local lookXZ = Vector3.new(boat.seat.CFrame.LookVector.X, 0, boat.seat.CFrame.LookVector.Z)
	if lookXZ.Magnitude > 1e-3 then
		local lookUnit = lookXZ.Unit
		local flatVel = Vector3.new(velocity.X, 0, velocity.Z)
		local lateralVel = flatVel - lookUnit * flatVel:Dot(lookUnit)
		dragAccel = dragAccel - lateralVel * KEEL_DRAG_LINEAR
	end

	-- VectorForce only applies horizontal planar thrust and drag (X and Z). Vertical Y is governed by AlignPosition.
	boat.buoyancyForce.Force = Vector3.new(thrustAccel.X + dragAccel.X, 0, thrustAccel.Z + dragAccel.Z) * mass

	-- Sail odometer (§9.2 sail_two_k): integrate horizontal distance while a
	-- crew is aboard OUTSIDE the dock zone — the §4 leg unit (leg = dock-zone
	-- exit .. dock-zone return). Dock re-entry, an unmanned hull, or an
	-- anchorage ends the leg and flushes the remainder; mid-leg batches land
	-- every SAIL_NOTIFY_CHUNK studs.
	local manned = isBoatManned(boat)
	if manned and not IslandService.isInDockZone(position) then
		boat.sailingLeg = true
		boat.sailedStuds += horizontalSpeed * dt
		local unreported = boat.sailedStuds - boat.sailedNotified
		if unreported >= SAIL_NOTIFY_CHUNK then
			notifySailed(boat, unreported)
		end
	else
		closeSailLeg(boat)
	end

	-- Turn: AngularVelocity targets a world-Y spin proportional to Steer
	-- (Steer = 1 is D = right = negative Y rotation). The commanded rate is
	-- smoothed with DRAG_ANGULAR so releasing A/D decays the turn.
	local steer = math.clamp(boat.seat.Steer, -1, 1)
	-- Top-speed turn clamp (SPEC-ARCHIPELAGO §2): the commanded yaw rate fades
	-- quadratically toward TOP_SPEED_TURN_SCALE of full helm as speed approaches
	-- the cap — a hard-over turn at cruising speed sheds rate instead of
	-- breaking the keel's grip and skidding.
	local speedRatio = 0
	if boat.maxSpeed > 0 then
		speedRatio = math.clamp(horizontalSpeed / boat.maxSpeed, 0, 1)
	end
	local keelGrip = 1 - (1 - TOP_SPEED_TURN_SCALE) * speedRatio * speedRatio
	local targetRate = -steer * TURN_TORQUE * keelGrip
	local blend = math.clamp(DRAG_ANGULAR * dt, 0, 1)
	boat.turnRate = boat.turnRate + (targetRate - boat.turnRate) * blend
	boat.turnConstraint.AngularVelocity = Vector3.new(0, boat.turnRate, 0)

	-- Upright righting/leveling with subtle dynamic heel into turns (Slice C1).
	local bankAngle = -steer * speedRatio * TURN_BANK_RAD
	local pitchRock = math.cos(phase * 0.85) * math.rad(1.2)
	local upTilt = Vector3.new(math.sin(bankAngle), math.cos(bankAngle), math.sin(pitchRock)).Unit
	boat.uprightConstraint.PrimaryAxis = upTilt
	boat.levelTorque.Torque = Vector3.zero

	-- Replicate speed attributes for client VfxController / CameraController (Slice C1).
	boat.model:SetAttribute(WorldConfig.BOAT_SPEED_ATTRIBUTE, horizontalSpeed)
	boat.model:SetAttribute(WorldConfig.BOAT_MAX_SPEED_ATTRIBUTE, boat.maxSpeed)
end

--------------------------------------------------------------------
-- FirstIsland funnel (SPEC-M5-Telemetry-Schema §1.2 row 3; §12.2 item 1):
-- sampled PER HEARTBEAT from the physics loop below — NOT from the 2 s
-- bounds loop. At the rescaled cruising speed (130 studs/s) a 2 s sampler
-- covers 260 studs/tick, more than the funnel radius' diameter, so fast
-- grazes could slip between two bounds-loop samples; a per-heartbeat check
-- makes that impossible (a boat cannot cross FIRST_ISLAND_RADIUS in one
-- frame). Driver-based, once per player, exactly as the bounds loop ran it.
--------------------------------------------------------------------
local function checkFirstIsland(boat: BoatRecord)
	local occupant = boat.seat.Occupant
	if occupant == nil then
		return
	end
	local player = Players:GetPlayerFromCharacter(occupant.Parent)
	if player == nil or boat.firstIslandOnce[player.UserId] then
		return
	end
	if (boat.model:GetPivot().Position - FIRST_ISLAND_POSITION).Magnitude > FIRST_ISLAND_RADIUS then
		return
	end
	boat.firstIslandOnce[player.UserId] = true
	-- Shared/Telemetry push + the M1 print convention. Payload islandId =
	-- FIRST_ISLAND_ID (the v1 cherry_blossom catalog id FIRST_ISLAND_POSITION
	-- pins to); travelSeconds = since join, anchored on builtAt (the boat
	-- builds in the same PlayerAdded tick the session starts) and clamped ≥ 0.
	local travelSeconds = math.max(0, os.time() - boat.builtAt)
	Telemetry.push(Telemetry.newFirstIsland(player.UserId, FIRST_ISLAND_ID, travelSeconds))
	print(
		string.format(
			"[Funnel] FirstIsland: %s (%s, %d s travel)",
			tostring(player.UserId),
			FIRST_ISLAND_ID,
			travelSeconds
		)
	)
end

--------------------------------------------------------------------
-- Fall recovery watchdog (SPEC-ARCHIPELAGO-MODERNIZATION §4 item 3, CUJ 3;
-- Phase 5.1): a 2 Hz heartbeat samples UNSEATED player characters and
-- recovers anyone below the void threshold (Y < FALL_RECOVERY_Y — beneath
-- the shallow water crust, which floats swimmers at Y ≈ -8..0, so only a
-- genuine void fall trips it). Recovery: the player's active boat (wrecked
-- == false) teleports them onto its DeckAttachment; a wrecked, despawned,
-- or missing boat falls back to the Harbor Bay pier spawn. ZERO .Touched
-- connections (C-9 standard) — position check only. A per-player debounce
-- (FALL_DEBOUNCE_SECONDS) guards against teleport loops: a character that
-- slides off the deck again cannot be re-recovered faster than the
-- debounce window, and the deck position itself sits above the threshold
-- so a successful recovery clears the trigger condition.
--------------------------------------------------------------------
local FALL_CHECK_INTERVAL = 0.5 -- s between checks (2 Hz; TUNE HERE AT PLAYTEST)
local FALL_RECOVERY_Y = -60 -- studs; void threshold (SPEC §4 item 3)
local FALL_DEBOUNCE_SECONDS = 2 -- s minimum between recoveries per player (TUNE HERE AT PLAYTEST)

-- UserId -> os.clock() of the last recovery (debounce; cleaned on despawn).
local lastFallRecovery: { [number]: number } = {}

local function recoverCharacter(player: Player, character: Model)
	lastFallRecovery[player.UserId] = os.clock()
	local boat = boatsByUserId[player.UserId]
	local root = character:FindFirstChild("HumanoidRootPart")
	if boat ~= nil and not boat.wrecked and boat.model.Parent ~= nil and root ~= nil and root:IsA("BasePart") then
		character:PivotTo(boat.deckAttachment.WorldCFrame)
		-- Inherit the hull's assembly velocity (M3 fix): zeroing it would drop
		-- the recovered player into the wake of a boat under way (up to
		-- 130 studs/s) — they would fall in again and re-trigger every
		-- debounce window. Matching velocity keeps them on the moving deck.
		root.AssemblyLinearVelocity = boat.hull.AssemblyLinearVelocity
		print(
			string.format(
				"[BoatService] fall watchdog: %s recovered below Y = %d onto %s deck",
				tostring(player.UserId),
				FALL_RECOVERY_Y,
				boat.model.Name
			)
		)
		return
	end
	-- No active boat (wrecked / despawned / missing): Harbor Bay pier spawn
	-- fallback. LoadCharacter respawns at the place's SpawnLocation — the
	-- relocated pier spawn (SPEC Phase 5.1 item 2, main.server.lua) — reusing
	-- the §10.3.2 wreck-respawn mechanism verbatim, so no pier coordinate is
	-- duplicated here. task.spawn: LoadCharacter yields, and this runs inside
	-- the Heartbeat callback — it must never stall the boat-stepping thread.
	task.spawn(function()
		player:LoadCharacter()
		print(
			string.format("[BoatService] fall watchdog: %s recovered to the harbor pier spawn", tostring(player.UserId))
		)
	end)
end

local function runFallWatchdog()
	for _, player in Players:GetPlayers() do
		local character = player.Character
		if character == nil or character.Parent == nil then
			continue
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		-- Unseated only (SPEC §4 item 3): a seated character rides an owned
		-- hull; a dead one is already on the respawn path.
		if humanoid == nil or humanoid.Health <= 0 or humanoid.SeatPart ~= nil then
			continue
		end
		local root = character:FindFirstChild("HumanoidRootPart")
		if root == nil or not root:IsA("BasePart") then
			continue
		end
		if root.Position.Y >= FALL_RECOVERY_Y then
			continue
		end
		-- Debounce gate: skip players recovered inside the window (anti-loop).
		local last = lastFallRecovery[player.UserId]
		if last ~= nil and os.clock() - last < FALL_DEBOUNCE_SECONDS then
			continue
		end
		recoverCharacter(player, character)
	end
end

-- Fall watchdog accumulator: dt is banked until a full FALL_CHECK_INTERVAL
-- elapses, so the scan cost is paid at the 2 Hz cadence, never per frame.
local fallWatchAccum = 0

RunService.Heartbeat:Connect(function(dt: number)
	for _, boat in boats do
		stepBoat(boat, dt)
		checkFirstIsland(boat)
	end
	fallWatchAccum += dt
	if fallWatchAccum >= FALL_CHECK_INTERVAL then
		fallWatchAccum -= FALL_CHECK_INTERVAL
		runFallWatchdog()
	end
end)

--------------------------------------------------------------------
-- Soft authority: 2 s bounds check + FirstIsland funnel check.
-- Boat physics are client-simulated (driver owns the assembly), so the
-- server only intervenes when the boat leaves the play area.
--------------------------------------------------------------------
local function isInBounds(position: Vector3): boolean
	return WorldConfig.isInBounds(position)
end

task.spawn(function()
	while true do
		task.wait(BOUNDS_CHECK_INTERVAL)
		for _, boat in boats do
			-- Wreck path (SPEC-M2 §10.3.1): a sinking hull is deliberately
			-- below BOUNDS_Y_MIN — never teleport-correct a wreck in progress
			-- (the re-moor below restores lastValidCF through recallBoat).
			if boat.wrecked then
				continue
			end
			local pivot = boat.model:GetPivot()
			if isInBounds(pivot.Position) then
				boat.lastValidCF = pivot
			else
				-- Teleport-correct to the last valid transform and kill velocity
				-- so the corrected boat does not immediately re-exit.
				boat.model:PivotTo(boat.lastValidCF)
				boat.hull.AssemblyLinearVelocity = Vector3.zero
				boat.hull.AssemblyAngularVelocity = Vector3.zero
				print(
					string.format(
						"[BoatService] %s left play area (pos %s) — corrected to last valid transform",
						boat.model.Name,
						tostring(pivot.Position)
					)
				)
			end

			-- FirstIsland is sampled per-heartbeat (checkFirstIsland, physics
			-- loop above) — never here: the 2 s cadence can outrun the funnel
			-- radius at 130 studs/s and miss fast passes.
		end
	end
end)

--------------------------------------------------------------------
-- Recall bell (audit 1.1): ringing the dock bell pulls the ringer's boat
-- back to its mooring slot with zero velocity — the stranded-loop fix for
-- players who disembark far from home. Manned boats are never teleported.
--------------------------------------------------------------------
local function recallBoat(boat: BoatRecord)
	local moorCF = mooringCFrame(boat.slot) * BOAT_YAW
	boat.model:PivotTo(moorCF)
	boat.lastValidCF = moorCF
	boat.hull.AssemblyLinearVelocity = Vector3.zero
	boat.hull.AssemblyAngularVelocity = Vector3.zero
	-- The bell only fires for un-manned boats, so re-pinning here restores
	-- the shore-anchor state a moored boat should be in.
	boat.hull.Anchored = true
	boat.floatConstraint.Enabled = false
	boat.uprightConstraint.Enabled = false
end

-- Recall bell cooldowns (Slice C1: wired to ProfileData.SHOP_CATALOG.dockTier).
local lastRecallAt: { [number]: number } = {}

local function recallCooldownFor(player: Player): number
	local profile = ProfileService.getProfile(player)
	local dockTier = if profile ~= nil and type(profile.upgrades.dockTier) == "number"
		then profile.upgrades.dockTier
		else 1
	local tiers = ProfileData.SHOP_CATALOG.dockTier.tiers
	if tiers ~= nil then
		for _, row in tiers do
			if row.tier == dockTier and typeof(row.stats.recallCooldownSeconds) == "number" then
				return row.stats.recallCooldownSeconds :: number
			end
		end
	end
	return 30
end

local function setupRecallBell()
	-- FindFirstChild-guarded: idempotent world building.
	if workspace:FindFirstChild(RECALL_BELL_NAME) ~= nil then
		return
	end
	local bell = makePart(RECALL_BELL_NAME, Vector3.new(2, 2, 2), CFrame.new(RECALL_BELL_POSITION), workspace)
	bell.Anchored = true
	bell.Material = Enum.Material.Metal
	bell.Color = Color3.fromRGB(212, 175, 55)

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "RecallPrompt"
	prompt.ActionText = "Ring"
	prompt.ObjectText = "Recall Bell"
	prompt.HoldDuration = 1 -- short hold (audit 1.1)
	prompt.MaxActivationDistance = RECALL_PROMPT_MAX_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Enabled = true
	prompt.Parent = bell

	prompt.Triggered:Connect(function(player: Player)
		local boat = boatsByUserId[player.UserId]
		-- No boat, a WRECKED boat (the wreck path re-moors it itself and a
		-- mid-sink PivotTo would fight the tween, SPEC-M2 §10.3.3), or a
		-- MANNED boat (any seat): never teleport it out from under a
		-- seated player (audit 1.1 guard).
		if boat == nil or boat.wrecked or isBoatManned(boat) then
			return
		end
		local cooldown = recallCooldownFor(player)
		local now = os.clock()
		local last = lastRecallAt[player.UserId]
		if cooldown > 0 and last ~= nil and (now - last) < cooldown then
			return
		end
		lastRecallAt[player.UserId] = now
		recallBoat(boat)
	end)

	print("[BoatService] recall bell built on the dock at", RECALL_BELL_POSITION)
end

--------------------------------------------------------------------
-- Wreck path (SPEC-M2 §10.3 — BoatService is BoatDestroyed's named emitter,
-- §15.2). Watches the contract "hullHp" attribute per hull: hull <= 0 ->
-- 3 s sink tween + smoke (§10.3.1), the seated crew knocked overboard with
-- the §10.2 launch and auto-respawned at the harbor SpawnLocation after 5 s
-- (§10.3.2), and the boat re-moored at its slot through the existing recall
-- path (recallBoat, §10.3.3) after 10 s. Encounter endings ride the existing
-- hull watchers: CombatService's skiffs break off "lost" + retreat
-- loot-less on hullHp <= 0 (CombatService/init.luau:1391-1398) and
-- KrakenService's interruptEvent releases on hullHp <= 0
-- (KrakenService/init.luau:1552-1556). Treasure inventory and doubloons
-- live in the player profile (ProfileService), never on the boat — §10.3.2's
-- "wreck costs time only" holds by construction.
--------------------------------------------------------------------

-- Cause attribution reads the live-encounter tag seam: KrakenService holds
-- "KrakenEncounter" on the boat model for the whole event (added at trigger,
-- removed in finishEvent — KrakenService/init.luau:1481/1198) and
-- CombatService holds "PirateEncounter" for the whole ambush (added in
-- startEncounter, removed in endEncounter). If both are somehow live (an
-- ambush straddling a kraken trigger — §4.1 rule 4 makes that a corner
-- case), kraken wins the read. "reef" comes from the "ReefDamaged" hull
-- attribute IslandService sets the first time reef damage lands
-- (updateReefHazard); the live encounter tags still win over it since they
-- mark combat happening at the wreck. Anything else is "other".
type WreckCause = "pirate" | "kraken" | "reef" | "other" -- Telemetry/Types.luau:35

local KRAKEN_ENCOUNTER_TAG = "KrakenEncounter"
local PIRATE_ENCOUNTER_TAG = "PirateEncounter"
-- M6 wreck-cause seam: IslandService writes this on the hull at first reef
-- damage (name kept in sync BY HAND with IslandService's REEF_DAMAGED_ATTRIBUTE).
local REEF_DAMAGED_ATTRIBUTE = "ReefDamaged"

local function wreckCause(boat: Model): WreckCause
	if CollectionService:HasTag(boat, KRAKEN_ENCOUNTER_TAG) then
		return "kraken"
	end
	if CollectionService:HasTag(boat, PIRATE_ENCOUNTER_TAG) then
		return "pirate"
	end
	local hull = boat.PrimaryPart
	if hull ~= nil and hull:GetAttribute(REEF_DAMAGED_ATTRIBUTE) == true then
		return "reef"
	end
	return "other"
end

local function wreckBoat(boat: BoatRecord): ()
	if boat.wrecked then
		return -- a wreck is one-shot: the §10.3 re-moor re-arms the watch
	end
	boat.wrecked = true
	-- §4 leg unit: a destroyed boat ends its sailing leg (the §9.2 odometer
	-- flushes the unreported remainder to the quest hook before the sink).
	closeSailLeg(boat)
	-- A sinking hull does not drift on a dead man's throttle (§2.2 step 5
	-- state is moot from here; the re-moor rebuilds from rest).
	boat.driftThrottle = 0

	local model = boat.model
	local hull = boat.hull

	-- All aboard (§10.3.1): every occupied Seat on the boat. M2 watched the
	-- two contract seats; M4's role seats (PatcherStation/CrewBench, §2.1)
	-- are Seats too and a crewmate seated there must be knocked overboard
	-- with everyone else, never sink welded to the hull. (VehicleSeat IS a
	-- Seat, so the contract seats ride the same class check. NPC crew never
	-- seat:Sit — frozen rigs, CrewService — so Occupant is human-only here.)
	local aboard: { { player: Player, seat: Seat } } = {}
	for _, seat in model:GetChildren() do
		if seat:IsA("Seat") and seat.Occupant ~= nil then
			local player = Players:GetPlayerFromCharacter(seat.Occupant.Parent)
			if player ~= nil then
				table.insert(aboard, { player = player, seat = seat })
			end
		end
	end

	-- BoatDestroyed (SPEC-M2 §15.2): cause from the tag seam, boatTier from
	-- the owner's profile (the CombatService startEncounter read), and
	-- aboardCount = the seated crew at the wreck.
	local cause = wreckCause(model)
	local boatTier = 1
	local owner = Players:GetPlayerByUserId(boat.ownerUserId)
	local profile = if owner ~= nil then ProfileService.getProfile(owner) else nil
	if profile ~= nil and type(profile.upgrades.boatTier) == "number" and profile.upgrades.boatTier >= 1 then
		boatTier = profile.upgrades.boatTier
	end
	Telemetry.push(Telemetry.newBoatDestroyed(boat.ownerUserId, cause, boatTier, #aboard))
	print(
		string.format(
			"[BoatService] %s wrecked (cause %s, boatTier %d, %d aboard) — sinking",
			model.Name,
			cause,
			boatTier,
			#aboard
		)
	)

	-- Knock the crew overboard (§10.3.1 via §10.2.1's TUNE launch): unseat,
	-- then 35 horizontal + 30 vertical studs/s and a PlatformStand ragdoll
	-- for 2 s. §10.2's 25 s swim-back timer is not implemented in M2 code
	-- (it belongs to the separate §10.2 finding); per §10.3.1 the wreck
	-- redirects the swim-back to the HARBOR SPAWN — delivered by the 5 s
	-- auto-respawn below, the only overboard-recovery timer that exists.
	for _, rider in aboard do
		local player = rider.player
		local character = player.Character
		local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		if humanoid == nil or root == nil or not root:IsA("BasePart") then
			continue
		end
		-- Deterministic unseat: the occupant weld (class SeatWeld, parented
		-- to the seat) destroyed + Sit cleared flips Occupant nil right here,
		-- so the launch below can never drag the still-welded boat assembly
		-- instead of the player.
		local seatWeld = rider.seat:FindFirstChildOfClass("SeatWeld")
		if seatWeld ~= nil then
			seatWeld:Destroy()
		end
		humanoid.Sit = false
		-- Outward horizontal + vertical launch (§10.2.1's TUNE pair); the
		-- flat-projection fallbacks keep .Unit off a zero vector (NaN-safe).
		local outward = root.Position - hull.Position
		local flat = Vector3.new(outward.X, 0, outward.Z)
		local launchDir = Vector3.zero
		if flat.Magnitude > 1e-3 then
			launchDir = flat.Unit
		else
			local flatRight = Vector3.new(hull.CFrame.RightVector.X, 0, hull.CFrame.RightVector.Z)
			if flatRight.Magnitude > 1e-3 then
				launchDir = flatRight.Unit
			end
		end
		root.AssemblyLinearVelocity = launchDir * WRECK_LAUNCH_HORIZONTAL + Vector3.new(0, WRECK_LAUNCH_VERTICAL, 0)
		humanoid.PlatformStand = true -- §10.2.1 ragdoll: 2 s, then they swim
		task.delay(WRECK_RAGDOLL_TIME, function()
			if humanoid.Parent ~= nil then
				humanoid.PlatformStand = false
			end
		end)
	end

	-- Hide the board prompts for the wreck window: the prompts are the ONLY
	-- boarding path (CONTRACT §3.4), so nobody can board a sinking hull.
	-- The re-moor below re-enables them. (This runs AFTER the unseat loop —
	-- the Occupant handlers re-show the prompts when the crew is thrown off.)
	for _, prompt in boat.boardPrompts do
		prompt.Enabled = false
	end

	-- Take the assembly server-side and pin it for the sink tween. The
	-- ownership API errors on anchored parts — pcalled, mirroring
	-- setupOwnership above / KrakenService's claimServerOwnership.
	pcall(function()
		hull:SetNetworkOwner(nil)
	end)
	hull.Anchored = true
	boat.floatConstraint.Enabled = false
	boat.uprightConstraint.Enabled = false
	hull.AssemblyLinearVelocity = Vector3.zero
	hull.AssemblyAngularVelocity = Vector3.zero

	-- §10.3.1: smoke for the sink + the 3 s sink tween — the same hull-only
	-- CFrame drop sinkSkiff uses (CombatService/init.luau:1050-1055). The
	-- smoke is bounded: Rate-driven for WRECK_SINK_TIME, particle Lifetime
	-- bounds the tail, and the attachment dies at the re-moor (or with the
	-- boat on despawn — it is a hull descendant).
	local smokeAttachment = Instance.new("Attachment")
	smokeAttachment.Name = "WreckSmoke"
	smokeAttachment.Position = Vector3.new(0, 1, 0)
	smokeAttachment.Parent = hull

	local smoke = Instance.new("ParticleEmitter")
	smoke.Name = "WreckSmoke"
	smoke.Texture = "rbxasset://textures/particles/smoke_main.dds" -- engine placeholder
	smoke.Color = ColorSequence.new(WRECK_SMOKE_COLOR)
	smoke.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.2),
		NumberSequenceKeypoint.new(1, 3),
	})
	smoke.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5),
		NumberSequenceKeypoint.new(1, 1),
	})
	smoke.Lifetime = NumberRange.new(1, 1.8)
	smoke.Rate = 14
	smoke.Speed = NumberRange.new(2, 5)
	smoke.SpreadAngle = Vector2.new(25, 25)
	smoke.Drag = 3
	smoke.Enabled = true
	smoke.Parent = smokeAttachment
	task.delay(WRECK_SINK_TIME, function()
		smoke.Enabled = false -- smoke accompanies the 3 s sink only (§10.3.1)
	end)

	local sink = TweenService:Create(
		hull,
		TweenInfo.new(WRECK_SINK_TIME, Enum.EasingStyle.Linear),
		{ CFrame = hull.CFrame - Vector3.new(0, WRECK_SINK_DEPTH, 0) }
	)
	sink:Play()

	-- §10.3.2: auto-respawn at the harbor SpawnLocation after
	-- WRECK_RESPAWN_DELAY (TUNE 5 s). player:LoadCharacter() respawns at the
	-- place's SpawnLocation — main.server.lua creates exactly one, at the
	-- relocated Harbor Bay pier spawn (SPEC Phase 5.1 item 2:
	-- CFrame.new(-400, 2.5, 1490)). The screen fade is client presentation: the M2
	-- remote table (main.server.lua's ten names) has no respawn/fade remote
	-- and none may be added here, so the timed server respawn is the
	-- implemented half of this step. Treasure inventory and doubloons stay
	-- untouched (§10.3.2).
	for _, rider in aboard do
		local player = rider.player
		task.delay(WRECK_RESPAWN_DELAY, function()
			if player.Parent ~= nil then
				player:LoadCharacter()
			end
		end)
	end

	-- §10.3.3: re-moor at its slot via the existing recall path after
	-- WRECK_REMOOR_DELAY (TUNE 10 s). hullHp is restored to maxHp on the
	-- re-moor: CrewService refuses hullHp <= 0 (CrewService/init.luau:455)
	-- and the wreck watch re-arms.
	task.delay(WRECK_REMOOR_DELAY, function()
		-- Owner left mid-wreck: despawnBoat already destroyed the model and
		-- cleared the record; there is nothing to re-moor.
		if model.Parent == nil or boatsByUserId[boat.ownerUserId] ~= boat then
			return
		end
		local maxHp = hull:GetAttribute("maxHp")
		if typeof(maxHp) == "number" then
			hull:SetAttribute("hullHp", maxHp)
		end
		recallBoat(boat)
		boat.wrecked = false
		for _, prompt in boat.boardPrompts do
			prompt.Enabled = true
		end
		smokeAttachment:Destroy()
		print(string.format("[BoatService] %s re-moored at slot %d after the wreck", model.Name, boat.slot))
	end)
end

-- Per-hull wreck watch: the "hullHp" attribute is the shared seam —
-- CombatService (pirate balls), KrakenService (whirlpool center) and
-- CrewService (repairs) all write it; BoatService alone acts on <= 0.
local function setupWreckWatch(boat: BoatRecord)
	boat.hull:GetAttributeChangedSignal("hullHp"):Connect(function()
		local hullHp = boat.hull:GetAttribute("hullHp")
		if boat.wrecked or typeof(hullHp) ~= "number" or hullHp > 0 then
			return
		end
		wreckBoat(boat)
	end)
end

--------------------------------------------------------------------
-- §4.1 stat application (SPEC-M3 §4.1 consumption; OQ-1 resolved —
-- per-player boats, so stats apply to THIS player's rig at build/claim):
-- the owner profile's upgrades verbatim -> hull speed + hull HP, sail
-- multiplier, bow ram part, figurehead crest. The hull/sail ladder comes
-- VERBATIM from the frozen Shared SHOP_CATALOG (SPEC-M3 §2.5) — this file
-- invents no stats and re-states no prices. Rows are runtime-validated
-- (fail-silent, §5.1): an out-of-ladder tier or malformed row falls back to
-- the shipped M2 baseline, which IS the catalog's tier-1 row verbatim
-- (speed 11 LOCKED per OQ-13, HP 100).
--------------------------------------------------------------------
local SHOP_CATALOG = ProfileData.SHOP_CATALOG

-- Hull row for one tier: (speed, hp). SHOP_CATALOG.boatTier.tiers is the
-- ordered ladder — row i grants tier i with stats { speed, hullHp } (§4.1's
-- "Speed (studs/s) | Hull HP" columns). Missing/malformed row -> the
-- shipped M2 tier-1 baseline, fail-silent (§5.1).
local function hullStatsFor(boatTier: unknown): (number, number)
	if type(boatTier) == "number" and boatTier >= 1 then
		local row = SHOP_CATALOG.boatTier.tiers[boatTier]
		if
			row ~= nil
			and row.tier == boatTier
			and typeof(row.stats.speed) == "number"
			and typeof(row.stats.hullHp) == "number"
		then
			-- Proportional scaling (Slice C1): preserves catalog speed ratios
			-- across the rescaled archipelago (11 -> 130, 20 -> 236.4).
			return MAX_SPEED * ((row.stats.speed :: number) / 11), row.stats.hullHp :: number
		end
	end
	return MAX_SPEED, HULL_MAX_HP
end

-- Sail bonus (FRACTION) for one tier (§4.1: effective speed = hull speed ×
-- (1 + bonus); the catalog carries speedBonusPercent, so /100 here).
-- SHOP_CATALOG.sailsTier.tiers holds tier 0..3 at index 1..4. Missing/
-- malformed row -> the shipped +0% default, fail-silent (§5.1).
local function sailBonusFor(sailsTier: unknown): number
	if type(sailsTier) == "number" and sailsTier >= 0 then
		local row = SHOP_CATALOG.sailsTier.tiers[sailsTier + 1]
		if row ~= nil and row.tier == sailsTier and typeof(row.stats.speedBonusPercent) == "number" then
			return (row.stats.speedBonusPercent :: number) / 100
		end
	end
	return 0
end

--------------------------------------------------------------------
-- Cosmetic parts (§4.1/§4.2): rebuilt (remove-then-add) on every stat
-- application, so purchase paths can call applyStats idempotently.
--------------------------------------------------------------------
local RAM_PART_NAME = "BowRam"
local RAM_COLOR = Color3.fromRGB(60, 60, 64) -- dark iron (TUNE HERE AT PLAYTEST)
local RAM_REINFORCED_COLOR = Color3.fromRGB(176, 141, 87) -- gold-leaf trim, tier 2 (TUNE HERE AT PLAYTEST)

-- §4.2 ram consumption (visual half): ramTier >= 1 -> bow ram part appears;
-- tier 2 = the reinforced look. The ram DAMAGE consume rides M2's collision
-- surface when it lands (§4.2 "consume: M2 CollisionService contact
-- handler" — none exists yet; this part is the §4.2 "bow ram model" row).
-- Massless keeps the buoyancy tuning untouched; the ram is collidable
-- because bumping things is what a ram is for.
local function applyRam(boat: BoatRecord, ramTier: unknown)
	local existing = boat.model:FindFirstChild(RAM_PART_NAME)
	if existing ~= nil then
		existing:Destroy()
	end
	if type(ramTier) ~= "number" or ramTier < 1 then
		return -- §4.2 tier 0: no ram
	end
	local reinforced = ramTier >= 2
	local ram = Instance.new("Part")
	ram.Name = RAM_PART_NAME
	ram.Size = if reinforced then Vector3.new(3, 2, 3) else Vector3.new(2.5, 1.75, 2.5)
	ram.Color = if reinforced then RAM_REINFORCED_COLOR else RAM_COLOR
	ram.Material = Enum.Material.Metal
	ram.TopSurface = Enum.SurfaceType.Smooth
	ram.BottomSurface = Enum.SurfaceType.Smooth
	-- Bow = hull-local +X (the hull's 28-stud axis; half-length = 14).
	-- Protrudes ~0.875 studs (tier 1) or ~1.25 studs (reinforced) past the bow face.
	ram.CFrame = boat.hull.CFrame * CFrame.new(if reinforced then 15.25 else 14.875, 0, 0)
	ram.CanCollide = true
	ram.Massless = true
	ram.Parent = boat.model
	weldTo(boat.hull, ram)
end

local FIGUREHEAD_PART_NAME = "Figurehead"
-- §4.1 figurehead ids -> greybox crest colors. Purely cosmetic (§4.1: zero
-- stats, §2.1 vector 1); the M6 art pass swaps these for real models.
-- TUNE HERE AT PLAYTEST.
local FIGUREHEAD_COLORS: { [string]: Color3 } = {
	goldenKraken = Color3.fromRGB(212, 175, 55),
	petalCrest = Color3.fromRGB(235, 130, 160),
	sunSkull = Color3.fromRGB(240, 140, 60),
	stormGull = Color3.fromRGB(150, 180, 205),
}

-- §4.1 figurehead consumption: the equipped id renders a crest at the mast
-- mount, ZERO PHYSICS (massless + non-collidable). "none"/unknown/absent
-- (v1 profile) renders nothing.
local function applyFigurehead(boat: BoatRecord, figurehead: unknown)
	local existing = boat.model:FindFirstChild(FIGUREHEAD_PART_NAME)
	if existing ~= nil then
		existing:Destroy()
	end
	if type(figurehead) ~= "string" then
		return
	end
	local color = FIGUREHEAD_COLORS[figurehead]
	if color == nil then
		return -- unknown id: sanitize defaults it (§2.4); nothing to render
	end
	local mast = boat.model:FindFirstChild("Mast")
	if mast == nil or not mast:IsA("BasePart") then
		return
	end
	local crest = Instance.new("Part")
	crest.Name = FIGUREHEAD_PART_NAME
	crest.Size = Vector3.new(1.6, 1.5, 0.5)
	crest.Color = color
	crest.Material = Enum.Material.SmoothPlastic
	crest.TopSurface = Enum.SurfaceType.Smooth
	crest.BottomSurface = Enum.SurfaceType.Smooth
	-- Mast mount (§4.1: "rendered on the boat's mast mount"), just above the
	-- mast's top face; welded to the MAST so the mount rides it.
	crest.CFrame = mast.CFrame * CFrame.new(0, mast.Size.Y / 2 + 0.75, 0)
	crest.Massless = true
	crest.CanCollide = false
	crest.Parent = boat.model
	weldTo(mast, crest)
end

-- Apply one profile's upgrades to one boat. Idempotent; hullHp refills to
-- the tier's max EXCEPT mid-wreck (the §10.3 re-moor owns that restore).
local function applyBoatStats(boat: BoatRecord, profile: ProfileData.Profile)
	local upgrades = profile.upgrades
	local hullSpeed, hullHp = hullStatsFor(upgrades.boatTier)
	local maxSpeed = hullSpeed * (1 + sailBonusFor(upgrades.sailsTier))
	-- Terminal speed = thrust / DRAG_LINEAR (the constant pair's own rule),
	-- so thrust follows the effective max speed including the sail bonus.
	boat.maxSpeed = maxSpeed
	boat.thrustAccel = maxSpeed * DRAG_LINEAR

	local hull = boat.hull
	hull:SetAttribute("maxHp", hullHp)
	if not boat.wrecked then
		hull:SetAttribute("hullHp", hullHp)
	end
	boat.model:SetAttribute(WorldConfig.BOAT_MAX_SPEED_ATTRIBUTE, maxSpeed)

	local bannerRaw = (profile :: any).crewBanner
	local bannerText = if type(bannerRaw) == "string" then bannerRaw else ""
	boat.model:SetAttribute(WorldConfig.CREW_BANNER_ATTRIBUTE, bannerText)
	HullBuilder.applyTierDecor(boat.model, hull, upgrades.boatTier, bannerText)

	applyRam(boat, upgrades.ramTier)
	applyFigurehead(boat, upgrades.figurehead)
end

--------------------------------------------------------------------
-- Per-player boats (audit 1.1): one boat per player, built on join and
-- moored in a free slot; despawned when the owner leaves (slot released).
--------------------------------------------------------------------
local function despawnBoat(player: Player)
	local boat = boatsByUserId[player.UserId]
	if boat == nil then
		return
	end
	-- Flush any open sailing leg before the model goes (best effort — the
	-- owner may already be leaving, in which case the session odometer dies
	-- with them, §9.2).
	closeSailLeg(boat)
	boatsByUserId[player.UserId] = nil
	lastFallRecovery[player.UserId] = nil -- fall-watchdog debounce entry (watchdog above)
	lastRecallAt[player.UserId] = nil -- dockTier recall cooldown cleanup (Slice C1)
	for index = #boats, 1, -1 do
		if boats[index] == boat then
			table.remove(boats, index)
		end
	end
	boat.model:Destroy()
end

local function ensureBoat(player: Player)
	if boatsByUserId[player.UserId] ~= nil then
		return
	end
	local boat = buildBoat(player)
	setupBoarding(boat)
	setupOwnership(boat)
	setupWreckWatch(boat)
	print(
		string.format("[BoatService] %s moored for %s at slot %d", boat.model.Name, tostring(player.UserId), boat.slot)
	)
	-- §4.1 stat application (OQ-1: per-player boats): the profile loads
	-- ASYNC after the boat exists, so poll until it is in (bounded by the
	-- 60 s load-then-kick budget, CONTRACT §3.3) and apply the owner's
	-- tiers. Until then the rig runs the shipped M2 tier-1 baseline —
	-- byte-identical behavior for fresh profiles.
	task.spawn(function()
		for _ = 1, PROFILE_APPLY_MAX_WAIT_TICKS do
			if player.Parent == nil or boat.model.Parent == nil then
				return -- left (or despawned) before the profile landed
			end
			if ProfileService.isLoaded(player) then
				local profile = ProfileService.getProfile(player)
				if profile ~= nil then
					applyBoatStats(boat, profile)
					print(
						string.format(
							"[BoatService] %s stats applied (boatTier %s, sailsTier %s)",
							boat.model.Name,
							tostring(profile.upgrades.boatTier),
							tostring(profile.upgrades.sailsTier)
						)
					)
				end
				return
			end
			task.wait(PROFILE_APPLY_WAIT_TICK)
		end
		warn(
			"[BoatService] profile for "
				.. tostring(player.UserId)
				.. " never signalled load — boat keeps M2 baseline stats"
		)
	end)
end

--------------------------------------------------------------------
-- Boot: dock recall bell + one boat per player (including anyone who
-- joined before this script ran).
--------------------------------------------------------------------
setupRecallBell()
for _, player in Players:GetPlayers() do
	ensureBoat(player)
end
Players.PlayerAdded:Connect(ensureBoat)
Players.PlayerRemoving:Connect(despawnBoat)

print(
	string.format(
		"[BoatService] %d mooring slots along X at Z = 1520; one boat per player; bounds |x| ≤ %d, %d ≤ z ≤ %d; "
			.. "§4.1 stats + sail odometer live; ring the bell to recall",
		MOORING_SLOT_COUNT,
		BOUNDS_XZ,
		BOUNDS_Z_MIN,
		BOUNDS_Z_MAX
	)
)

local BoatService = {}

--------------------------------------------------------------------
-- Public seams (server-only consumers; zero client authority, §5.1)
--------------------------------------------------------------------

-- §4.1 stat seam (SPEC-M3 §11.1: BoatService owns "hull/sail stat
-- application"): re-applies the owner's upgrades to their live boat. The
-- purchase path (EconomyService, SPEC-M3 §11.2) calls this after a
-- hull/sail/ram/figurehead commit — buying tier N REPLACES the hull, so
-- hullHp refills to the new ladder max.
function BoatService.applyStats(player: Player)
	local boat = boatsByUserId[player.UserId]
	if boat == nil then
		return
	end
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return -- profile not loaded yet; the ensureBoat poll applies later
	end
	applyBoatStats(boat, profile)
end

-- §4.1 record resolution shared by the two tuning accessors below: fail
-- closed (nil) unless the model is a live, named PlayerBoat rig.
local function resolveBoatRecord(boat: Model): BoatRecord?
	if typeof(boat) ~= "Instance" or not boat:IsA("Model") then
		return nil
	end
	local ownerId = tonumber(string.match(boat.Name, "^PlayerBoat_(%d+)$"))
	if ownerId == nil then
		return nil
	end
	local record = boatsByUserId[ownerId]
	if record == nil or record.model ~= boat then
		return nil
	end
	return record
end

-- §4.3 hull-pass seam (SPEC-M4-M5-LiveOps §4.3 path 2; CrewService consumer):
-- the boat's OWN effective max speed (§4.1 stat application, including the
-- sails bonus) — the auto-scoop gate "at speed ≤ MAX_SPEED" must read the
-- per-boat cap, never a hardcoded constant (CONTRACT §3.4's 8 studs/s is
-- stale: the shipped tier-1 baseline is 11, OQ-13-locked, and higher tiers
-- sail faster). Returns nil for a model that is not a live boat (fail
-- closed — the consumer skips the scoop).
function BoatService.maxSpeedFor(boat: Model): number?
	local record = resolveBoatRecord(boat)
	return if record ~= nil then record.maxSpeed else nil
end

-- Thrust seam (C-36 TDD sweep): the boat's effective thrust accel
-- (studs/s^2). Terminal speed = thrust / DRAG_LINEAR (the constant pair's
-- own rule, TUNE block above), so thrust pairs 1:1 with maxSpeedFor at
-- DRAG_LINEAR = 1 — applyBoatStats derives it as maxSpeed × DRAG_LINEAR.
-- Exposed read-only so the TDD suite pins the pairing; same fail-closed
-- resolution as maxSpeedFor.
function BoatService.thrustAccelFor(boat: Model): number?
	local record = resolveBoatRecord(boat)
	return if record ~= nil then record.thrustAccel else nil
end

-- Soft-authority bounds seam (CONTRACT §3.4 containment box, widened for the
-- rescaled archipelago — BOUNDS_* in the TUNE block): the pure predicate the
-- 2 s bounds loop applies. Exposed read-only so the TDD suite pins the
-- constants behaviorally; server-only posture like the seams above (§5.1).
function BoatService.isInBounds(position: Vector3): boolean
	return isInBounds(position)
end

-- C-38 mooring-geometry seams (BoatTdd.spec.luau's regression suite): read-
-- only views of the mooring/wreck geometry the suite pins numerically — the
-- hull CFrame per slot (the buildBoat placement), the G1 pin predicate, and
-- the geometry tunables. Same server-only posture as the seams above (§5.1).
type MooringTunables = {
	floatTargetHeight: number,
	hullSize: Vector3,
	mooringSlotCount: number,
	wreckSinkDepth: number,
}

function BoatService.mooringHullCFrame(slot: number): CFrame
	return mooringCFrame(slot) * BOAT_YAW
end

function BoatService.shorePinAllowedAt(position: Vector3): boolean
	return shorePinAllowed(position)
end

function BoatService.mooringTunables(): MooringTunables
	return {
		floatTargetHeight = FLOAT_TARGET_HEIGHT,
		hullSize = HULL_SIZE,
		mooringSlotCount = MOORING_SLOT_COUNT,
		wreckSinkDepth = WRECK_SINK_DEPTH,
	}
end

function BoatService.recallCooldownFor(player: Player): number
	return recallCooldownFor(player)
end

-- §9.2 sail_two_k quest seam (the integrator's notifySailed(studs) hook):
-- registers the listener BoatService notifies with (player, studs) batches
-- of server-integrated sailed distance. Replaces any previous listener.
function BoatService.setSailListener(fn: ((player: Player, studs: number) -> ())?)
	sailListener = fn
end

-- Dev / Testing helpers
function BoatService.getBoatForPlayer(player: Player): Model?
	local record = boatsByUserId[player.UserId]
	return if record ~= nil then record.model else nil
end

function BoatService.setBoatSpeed(userId: number, speed: number): ()
	local record = boatsByUserId[userId]
	if record ~= nil then
		record.maxSpeed = speed
		record.thrustAccel = speed
	end
end

function BoatService.teleportBoat(userId: number, targetCFrame: CFrame): ()
	local record = boatsByUserId[userId]
	if record ~= nil then
		record.hull.CFrame = targetCFrame
		record.lastValidCF = targetCFrame
		record.hull.AssemblyLinearVelocity = Vector3.zero
		record.hull.AssemblyAngularVelocity = Vector3.zero
	end
end

return BoatService
