--!strict
-- CombatData — shared, dependency-free combat constants for Kraken Seas M2.
-- Sources: coordinator SHARED COMBAT CONTRACT + SPEC-M2 §11.1
-- (00-Docs/SPECS/SPEC-M2-Threats.md). Pure data: no services, no instances,
-- no requires. Consumers (CombatService / KrakenService / CrewService) take
-- these tables verbatim and invent no odds (SPEC-M2 §11.1).
--
-- M3 extension (SPEC-M3 §6.4 — "M3 simply adds rows and flips liveInM2
-- flags; the director never changes"): the Desert / Jungle / Burnt encounter
-- rows + the ISLAND_WATERS coastal-zone classifier branches. Encounter odds
-- remain single-source-of-truth HERE.
--
-- Where the coordinator contract states a constant, that value ships even
-- when SPEC-M2 recorded a different earlier figure; the displaced spec
-- figure is kept in the trailing comment so playtest retuning sees both.
-- Every tunable is flagged "-- TUNE AT PLAYTEST".

local CombatData = {}

--------------------------------------------------------------------------------
-- Types
--------------------------------------------------------------------------------

-- Waters id returned by CombatData.waters(position). M3 extends the
-- encounter system per island (Desert / Jungle / Burnt, SPEC-M2 §4.2) by
-- adding union members plus matching rows in ENCOUNTER_ODDS and classifier
-- branches — the consuming services never change. Organic archipelago
-- geography (§2.2) completes the 8-island roster with Cherry Lagoon,
-- Whispering Cove, Smugglers Atoll, and Pirate Fort.
export type WatersId =
	"harbor"
	| "midSea"
	| "deepKrakenBand"
	| "desert"
	| "jungle"
	| "burntApproach"
	| "burnt"
	| "cherryLagoon"
	| "whisperingCove"
	| "smugglersAtoll"
	| "pirateFort"

-- Waters classification geometry. The harbor pair mirrors IslandService's
-- DOCK_ZONE_CENTER / DOCK_ZONE_RADIUS (src/server/IslandService/init.luau:150-151);
-- CombatData cannot require IslandService (zero requires), so the two
-- definitions must be kept in sync by hand.
export type WatersConfig = {
	harborCenter: Vector3, -- "at harbor" zone center
	harborRadius: number, -- ≤ this distance of harborCenter = harbor waters
	deepKrakenBandMaxZ: number, -- position.Z ≤ this = deep kraken band
}

-- One ENCOUNTER_ODDS row: per-leg roll chance per threat, 0..1 (SPEC-M2
-- §4.2's "Pirate roll per leg" / "Kraken roll per leg" columns). `liveInM2`
-- is SPEC-M2 §4.2's "Live in M2?" column carried as data (SPEC-M3 §6.4 flips
-- it true for the M3-shipped islands) — documentation for the published-odds
-- UI, never read by the director. `patrols` is §6.4's "Pirate presence"
-- column made numeric (Jungle 1 sloop patrol, Burnt 2 — §4.2): ambient-patrol
-- system is unbuilt, so no consumer reads it yet; the number lives here so
-- the single source of truth carries the whole row.
export type EncounterOddsRow = {
	skiff: number, -- pirate skiff roll chance per leg
	kraken: number, -- kraken roll chance per leg
	liveInM2: boolean, -- row's waters are live encounter content (§4.2/§6.4)
	patrols: number, -- ambient patrol sloops circling these waters (§6.4; unread)
}

-- Cannonball damage by kind (SPEC-M2 §6.4). Damageable targets are any
-- Model/BasePart tagged "CombatTarget" carrying a number "hp" attribute;
-- projectiles damage via SetAttribute("hp", newHp) (SHARED COMBAT CONTRACT).
export type DamageConfig = {
	direct: number, -- direct hit on a CombatTarget
	splash: number, -- splash hit near a water/terrain impact
}

-- Base stern cannon (SPEC-M2 §6.2-§6.4).
export type CannonConfig = {
	cooldown: number, -- seconds between shots (reload gate)
	velocity: number, -- muzzle speed, studs/s
	gravity: number, -- projectile gravity, studs/s^2
	maxArcDeg: number, -- fire arc off the stern-facing axis; server clamps to ±
	minElevationDeg: number, -- minimum muzzle elevation clamp (deg)
	maxElevationDeg: number, -- maximum muzzle elevation clamp (deg)
	inheritVelocityFactor: number, -- fraction of boat horizontal velocity inherited by shots
}

-- Bow ram contact combat config (Slice C0/C2; replaces unwired CollisionService).
export type RamConfig = {
	minSpeed: number, -- minimum closing speed (studs/s) to trigger a ram hit
	hitRadius: number, -- bow sweep radius (studs)
	cooldown: number, -- seconds between ram hits per attacker boat
	knockbackSpeed: number, -- horizontal impulse applied to hit targets (studs/s)
}

-- One pirate tier (SPEC-M2 §5.3).
export type PirateTier = {
	hp: number, -- hull HP of this tier's boat
	maxSpeed: number, -- pursuit speed (studs/s)
	circleSpeed: number, -- orbit speed (studs/s)
	thrustAccel: number, -- acceleration (studs/s^2)
	ballDamage: number, -- hull damage per landed ball
	ballSpeed: number, -- enemy cannonball muzzle speed (studs/s)
	volleyInterval: number, -- seconds between volleys
	lootMin: number, -- min doubloon plunder
	lootMax: number, -- max doubloon plunder
}

export type PirateTiers = {
	skiff: PirateTier,
	sloop: PirateTier,
}

-- Kraken 3-phase event config (SPEC-M2 §7).
export type KrakenConfig = {
	grabTentacles: number, -- tentacles pinning the boat in GRAB
	tentacleHp: number, -- HP per pinning tentacle
	eyeHp: number, -- HP of the Eye surfaced in THE EYE
	eyeWindow: number, -- seconds THE EYE stays surfaced
}

--------------------------------------------------------------------------------
-- DAMAGE — cannonball damage by kind (SPEC-M2 §6.4).
--------------------------------------------------------------------------------

local DAMAGE: DamageConfig = {
	direct = 25, -- TUNE AT PLAYTEST
	splash = 12, -- TUNE AT PLAYTEST
}

--------------------------------------------------------------------------------
-- CANNON — base stern cannon. Rescaled for 130–236 stud/s ships and 90–180 stud
-- standoff range: velocity 280 gives flat range v^2/g ≈ 400 studs at 45° and
-- reaches 180 studs easily at low elevation. Elevation clamps let clients aim
-- vertically instead of being locked to 18°.
--------------------------------------------------------------------------------

local CANNON: CannonConfig = {
	cooldown = 1.2, -- TUNE AT PLAYTEST
	velocity = 280, -- TUNE AT PLAYTEST (was 140 pre-rescale)
	gravity = 196.2, -- TUNE AT PLAYTEST
	maxArcDeg = 75, -- TUNE AT PLAYTEST (widened from 60 for responsive broadside/stern chase)
	minElevationDeg = 4, -- TUNE AT PLAYTEST
	maxElevationDeg = 42, -- TUNE AT PLAYTEST
	inheritVelocityFactor = 0.65, -- TUNE AT PLAYTEST (boats never outrun their own shots)
}

local RAM: RamConfig = {
	minSpeed = 35, -- TUNE AT PLAYTEST
	hitRadius = 12, -- TUNE AT PLAYTEST
	cooldown = 1.5, -- TUNE AT PLAYTEST
	knockbackSpeed = 45, -- TUNE AT PLAYTEST
}

--------------------------------------------------------------------------------
-- ENCOUNTER_ODDS — the encounter waters table (SPEC-M2 §4.2), keyed by
-- WatersId so M3 extends per-island rows as data. Coordinator contract
-- values map onto rows as:
--   harbor         = 0    → harbor row: every threat 0 (never rolls)
--   midSeaSkiff    = 0.25 → midSea.skiff (the contract collapses SPEC-M2
--                            §4.2's cherry-coastal 8% / open-sea 12% rows
--                            into one mid-sea row)
--   deepKrakenBand = 0.15 → deepKrakenBand.kraken
-- The zero cells are SPEC-M2 §4.2's own: kraken never rolls mid-sea, and
-- pirates never roll the kraken band or the harbor.
--
-- M3 adds the §4.2 Desert / Jungle / Burnt rows (SPEC-M3 §6.4 — the director
-- never changes, so these rows + the ISLAND_WATERS classifier branches below
-- are the whole encounter edit; SPEC-M3 §6.4 table cites them):
--   desert        = 10% skiff per leg, no kraken (§4.2 Desert row; §6.4)
--   jungle        = 35% skiff per leg + 1 patrol, no kraken (§4.2 Jungle row)
--   burntApproach = guaranteed (1.0) on legs rolling within 700 studs of
--                   Burnt center (§4.2's 400 rescaled by the 1.732× grid
--                   factor), no island-local kraken roll (§4.2 approach
--                   row's 100% ambush)
--   burnt         = 35% skiff per leg after the approach (§4.2 subsequent
--                   legs row)
-- The kraken roll surface stays ONLY on the deepKrakenBand row:
-- KrakenService's band director (SPEC-M2 §4.2-§4.3, untouched by M3) rolls
-- exactly ENCOUNTER_ODDS.deepKrakenBand.kraken and only in band waters, and
-- the island rows must carry skiff odds, which the pirate director's
-- `waters ~= "deepKrakenBand"` gate requires. A nonzero kraken cell on an
-- island row would be published odds nothing rolls — banned (PROTOCOL §2.2).
-- Burnt's "kraken waters: yes" (§6.4) is the band that surrounds it in open
-- water: the classifier keeps every z ≤ deepKrakenBandMaxZ outside the
-- island coastal zones in the band (M2 domain, untouched).
--------------------------------------------------------------------------------

local ENCOUNTER_ODDS: { [WatersId]: EncounterOddsRow } = {
	harbor = {
		skiff = 0, -- TUNE AT PLAYTEST (SPEC-M2 §4.2: harbor is a safe zone)
		kraken = 0, -- TUNE AT PLAYTEST
		liveInM2 = true, -- shipped in M2 (§4.2)
		patrols = 0, -- TUNE AT PLAYTEST (§6.4 presence)
	},
	midSea = {
		skiff = 0.25, -- TUNE AT PLAYTEST
		kraken = 0, -- TUNE AT PLAYTEST (SPEC-M2 §4.2: open-sea kraken 0%)
		liveInM2 = true, -- shipped in M2 (§4.2)
		patrols = 0, -- TUNE AT PLAYTEST (§6.4 presence)
	},
	deepKrakenBand = {
		skiff = 0, -- TUNE AT PLAYTEST (SPEC-M2 §4.2: kraken-band pirate 0%)
		kraken = 0.15, -- TUNE AT PLAYTEST
		liveInM2 = true, -- shipped in M2 (§4.2)
		patrols = 0, -- TUNE AT PLAYTEST (§6.4 presence)
	},
	desert = {
		skiff = 0.1, -- TUNE AT PLAYTEST (SPEC-M2 §4.2 Desert row / SPEC-M3 §6.4)
		kraken = 0, -- TUNE AT PLAYTEST (§6.4 Desert row: kraken waters no)
		liveInM2 = true, -- flipped by M3: the island ships this milestone (§6.4)
		patrols = 0, -- TUNE AT PLAYTEST (§6.4: "light skiff traffic")
	},
	jungle = {
		skiff = 0.35, -- TUNE AT PLAYTEST (SPEC-M2 §4.2 Jungle row / SPEC-M3 §6.4)
		kraken = 0, -- TUNE AT PLAYTEST (§6.4 Jungle row: kraken waters no)
		liveInM2 = true, -- flipped by M3: the island ships this milestone (§6.4)
		patrols = 1, -- TUNE AT PLAYTEST (§4.2/§6.4: 1 visible sloop patrol)
	},
	burntApproach = {
		skiff = 1, -- TUNE AT PLAYTEST (§4.2/§6.4: 100% guaranteed on the approach)
		kraken = 0, -- TUNE AT PLAYTEST (band row owns the kraken roll — see above)
		liveInM2 = true, -- flipped by M3: the island ships this milestone (§6.4)
		patrols = 2, -- TUNE AT PLAYTEST (§6.4: "2 sloop patrols")
	},
	burnt = {
		skiff = 0.35, -- TUNE AT PLAYTEST (§4.2 subsequent-legs row / §6.4)
		kraken = 0, -- TUNE AT PLAYTEST (band row owns the kraken roll — see above)
		liveInM2 = true, -- flipped by M3: the island ships this milestone (§6.4)
		patrols = 2, -- TUNE AT PLAYTEST (§6.4: "2 sloop patrols")
	},
	cherryLagoon = {
		skiff = 0.08, -- TUNE AT PLAYTEST (SPEC-M2 §4.2: Cherry Blossom coastal 8%)
		kraken = 0, -- TUNE AT PLAYTEST
		liveInM2 = true,
		patrols = 0,
	},
	whisperingCove = {
		skiff = 0.1, -- TUNE AT PLAYTEST (calm grotto coastal waters)
		kraken = 0, -- TUNE AT PLAYTEST
		liveInM2 = true,
		patrols = 0,
	},
	smugglersAtoll = {
		skiff = 0.15, -- TUNE AT PLAYTEST (hidden sandbars coastal waters)
		kraken = 0, -- TUNE AT PLAYTEST
		liveInM2 = true,
		patrols = 0,
	},
	pirateFort = {
		skiff = 0.4, -- TUNE AT PLAYTEST (western war zone fortress)
		kraken = 0, -- TUNE AT PLAYTEST
		liveInM2 = true,
		patrols = 2,
	},
}

--------------------------------------------------------------------------------
-- PIRATE_TIERS — hostile-boat hull HP by tier (SPEC-M2 §5.3).
--------------------------------------------------------------------------------

local PIRATE_TIERS: PirateTiers = {
	skiff = {
		hp = 60, -- TUNE AT PLAYTEST (SPEC-M2 §5.3 T1)
		maxSpeed = 98, -- TUNE AT PLAYTEST (~0.75 × tier-1 player 130)
		circleSpeed = 52, -- TUNE AT PLAYTEST (~0.4 × own max + brisk strafe)
		thrustAccel = 100, -- TUNE AT PLAYTEST
		ballDamage = 8, -- TUNE AT PLAYTEST
		ballSpeed = 240, -- TUNE AT PLAYTEST (slower than player's 280)
		volleyInterval = 3.5, -- TUNE AT PLAYTEST
		lootMin = 20, -- TUNE AT PLAYTEST
		lootMax = 40, -- TUNE AT PLAYTEST
	},
	sloop = {
		hp = 140, -- TUNE AT PLAYTEST (SPEC-M2 §5.3 T2)
		maxSpeed = 120, -- TUNE AT PLAYTEST (pressures tier 2–3 hulls)
		circleSpeed = 62, -- TUNE AT PLAYTEST
		thrustAccel = 115, -- TUNE AT PLAYTEST
		ballDamage = 14, -- TUNE AT PLAYTEST
		ballSpeed = 260, -- TUNE AT PLAYTEST
		volleyInterval = 2.8, -- TUNE AT PLAYTEST
		lootMin = 45, -- TUNE AT PLAYTEST
		lootMax = 80, -- TUNE AT PLAYTEST
	},
}

--------------------------------------------------------------------------------
-- KRAKEN — 3-phase event config (SPEC-M2 §7). Coordinator contract values;
-- SPEC-M2 §7.3 recorded 2-4 grab tentacles (typical 3), 40 tentacle HP and
-- a 60 HP eye — the contract's 4 / 50 / 150 win. eyeWindow matches §7.3.
--------------------------------------------------------------------------------

local KRAKEN: KrakenConfig = {
	grabTentacles = 4, -- TUNE AT PLAYTEST
	tentacleHp = 50, -- TUNE AT PLAYTEST
	eyeHp = 150, -- TUNE AT PLAYTEST
	eyeWindow = 15, -- TUNE AT PLAYTEST (SPEC-M2 §7.3: 15 s window)
}

--------------------------------------------------------------------------------
-- WATERS — classification geometry for CombatData.waters().
-- Organic archipelago geometry (00-Docs/KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md §2.2,
-- rescaled per SPEC-ARCHIPELAGO-MODERNIZATION §1 / Phase 5.6):
--   Harbor center (-400, 0, 800) with 1130-stud radius (safe harbor waters, 0
--   threats; 650 × 1.732 linear grid factor — kept in hand-sync with the
--   ISLAND_WATERS harbor row below).
--   Deep kraken trench: Z <= -8500 north of Burnt Island (SPEC-M2 §4.2, §7.1
--   band edge rescaled to the expanded ocean grid).
-- Island coastal zones in ISLAND_WATERS are evaluated before the deep band,
-- keeping island shorelines governed by their respective threat/odds rows.
--------------------------------------------------------------------------------

local WATERS: WatersConfig = {
	harborCenter = Vector3.new(-400, 0, 800), -- TUNE AT PLAYTEST (§2.2 canonical anchor, unchanged)
	harborRadius = 1130, -- TUNE AT PLAYTEST (safe harbor waters, 0 threat encounters; covers the 1560x1385 footprint)
	deepKrakenBandMaxZ = -8500, -- TUNE AT PLAYTEST (Kraken trench: Z <= -8500 around Burnt Island, expanded grid)
}

-- Island coastal waters for all 8 islands centered at the rescaled §2.2
-- coordinates (SPEC-ARCHIPELAGO-MODERNIZATION §1), checked in table order by
-- waters() BEFORE the deep kraken trench.
-- Rect extents (halfX, halfZ, CENTER-RELATIVE to zone.center) match each
-- island's expanded footprint plus a 150-stud coastal margin so the
-- surrounding waters roll island-local encounter odds; circular radius /
-- approachRadius zones are used where a band shape is required.
export type IslandWatersZone = {
	islandId: string?, -- canonical island identifier
	watersId: WatersId, -- the row this zone routes to
	center: Vector3, -- island center (XZ used; Y ignored)
	radius: number?, -- circular zone radius around center
	halfX: number?, -- rect band half-width along X, CENTER-RELATIVE (nil = radius-only zone)
	halfZ: number?, -- rect half-depth along Z, CENTER-RELATIVE
	minZ: number?, -- rect band north edge, ABSOLUTE world Z, inclusive
	maxZ: number?, -- rect band south edge, ABSOLUTE world Z, inclusive
	approachRadius: number?, -- circular §6.4 approach guarantee, checked FIRST
}

-- TUNE AT PLAYTEST (rect halves: island footprint half-extent + 150-stud
-- coastal margin; circles scaled by the 1.732× linear grid factor)
local ISLAND_WATERS: { IslandWatersZone } = {
	{
		-- §6.4/§4.2 Burnt approach: guaranteed ambush within 700 studs of
		-- center (400 × 1.732 for the expanded footprint) — checked before
		-- the burnt band so its 100% row wins.
		islandId = "burnt",
		watersId = "burntApproach",
		center = Vector3.new(3410, 0, -9590),
		approachRadius = 700, -- TUNE AT PLAYTEST (§4.2 approach row, rescaled)
	},
	{
		islandId = "burnt",
		watersId = "burnt",
		center = Vector3.new(3410, 0, -9590),
		halfX = 930, -- TUNE AT PLAYTEST (footprint 1560x1560 + 150 margin)
		halfZ = 930, -- TUNE AT PLAYTEST
	},
	{
		islandId = "pirate_fort",
		watersId = "pirateFort",
		center = Vector3.new(-6290, 0, -5090),
		halfX = 715, -- TUNE AT PLAYTEST (footprint 1125x1040 + 150 margin)
		halfZ = 670, -- TUNE AT PLAYTEST
	},
	{
		islandId = "jungle",
		watersId = "jungle",
		center = Vector3.new(-3860, 0, -2660),
		halfX = 975, -- TUNE AT PLAYTEST (footprint 1645x1560 + 150 margin)
		halfZ = 930, -- TUNE AT PLAYTEST
	},
	{
		islandId = "desert",
		watersId = "desert",
		center = Vector3.new(6180, 0, -3700),
		halfX = 885, -- TUNE AT PLAYTEST (footprint 1470x1300 + 150 margin)
		halfZ = 800, -- TUNE AT PLAYTEST
	},
	{
		islandId = "smugglers_atoll",
		watersId = "smugglersAtoll",
		center = Vector3.new(5140, 0, 450),
		halfX = 540, -- TUNE AT PLAYTEST (footprint 780x690 + 150 margin)
		halfZ = 495, -- TUNE AT PLAYTEST
	},
	{
		islandId = "whispering_cove",
		watersId = "whisperingCove",
		center = Vector3.new(-2480, 0, 2530),
		halfX = 585, -- TUNE AT PLAYTEST (footprint 865x865 + 150 margin)
		halfZ = 585, -- TUNE AT PLAYTEST
	},
	{
		islandId = "cherry_blossom",
		watersId = "cherryLagoon",
		center = Vector3.new(1330, 0, -2320),
		halfX = 670, -- TUNE AT PLAYTEST (footprint 1040x950 + 150 margin)
		halfZ = 625, -- TUNE AT PLAYTEST
	},
	{
		islandId = "harbor",
		watersId = "harbor",
		center = Vector3.new(-400, 0, 800),
		radius = 1130, -- TUNE AT PLAYTEST (safe harbor waters, 0 threat encounters; mirrors WATERS.harborRadius)
	},
}

CombatData.DAMAGE = DAMAGE
CombatData.CANNON = CANNON
CombatData.RAM = RAM
CombatData.ENCOUNTER_ODDS = ENCOUNTER_ODDS
CombatData.PIRATE_TIERS = PIRATE_TIERS
CombatData.KRAKEN = KRAKEN
CombatData.WATERS = WATERS
CombatData.ISLAND_WATERS = ISLAND_WATERS

--------------------------------------------------------------------------------
-- waters(position) — THE shared classifier (coordinator contract: one
-- definition for every combat service). Pure: reads only the frozen tables
-- above, no service state; safe on client and server. Classification order:
-- the harbor safe zone wins first, then the island coastal zones in table
-- order (burntApproach → burnt → pirateFort → jungle → desert → smugglersAtoll
-- → whisperingCove → cherryLagoon → harbor), then the deep kraken trench
-- (Z <= -8500 north of Burnt Island), and everything else is mid-sea.
--------------------------------------------------------------------------------

function CombatData.waters(position: Vector3): WatersId
	local waters = CombatData.WATERS
	local flatHarbor = Vector3.new(position.X - waters.harborCenter.X, 0, position.Z - waters.harborCenter.Z)
	if flatHarbor.Magnitude <= waters.harborRadius then
		return "harbor"
	end
	for _, zone in CombatData.ISLAND_WATERS do
		local flat = Vector3.new(position.X - zone.center.X, 0, position.Z - zone.center.Z)
		local approachRadius = zone.approachRadius
		if approachRadius ~= nil and flat.Magnitude <= approachRadius then
			return zone.watersId
		end
		local radius = zone.radius
		if radius ~= nil and flat.Magnitude <= radius then
			return zone.watersId
		end
		local halfX = zone.halfX
		local halfZ = zone.halfZ
		if halfX ~= nil and halfZ ~= nil and math.abs(flat.X) <= halfX and math.abs(flat.Z) <= halfZ then
			return zone.watersId
		end
		local minZ = zone.minZ
		local maxZ = zone.maxZ
		if halfX ~= nil and minZ ~= nil and maxZ ~= nil and math.abs(flat.X) <= halfX then
			-- minZ/maxZ are ABSOLUTE world-Z edges (IslandWatersZone contract
			-- above). The pre-rescale form also tested flat.Z (center-relative)
			-- against those same edges, so neither edge convention could be
			-- consumed correctly: with absolute edges the relative clause was
			-- dead, and with relative edges the absolute clause failed for any
			-- island off the origin — halfX/minZ/maxZ rect bands never matched
			-- (audit finding, fixed here). Center-relative rects use the
			-- halfX/halfZ branch above instead.
			local zLow = math.min(minZ, maxZ)
			local zHigh = math.max(minZ, maxZ)
			if position.Z >= zLow and position.Z <= zHigh then
				return zone.watersId
			end
		end
	end
	if position.Z <= waters.deepKrakenBandMaxZ then
		return "deepKrakenBand"
	end
	return "midSea"
end

--------------------------------------------------------------------------------
-- scaledEncounterOdds(base, multiplier) — the ONE live-ops chance-multiplier
-- seam (SPEC-M4-M5-LiveOps §6.3): the frozen ENCOUNTER_ODDS term scales by
-- the event multiplier, clamped ≤ 1; roll semantics stay with the consumers.
-- KrakenService's band roll and CombatService's per-leg skiff roll both
-- consume this instead of restating `math.min(base * multiplier, 1)`, so the
-- §4.3 pity/first-contact guarantees (which pass base = 1 unmultiplied) and
-- the published-odds table stay the single source of truth. Tested by the
-- CombatData spec's scaledEncounterOdds describe.
--------------------------------------------------------------------------------

function CombatData.scaledEncounterOdds(base: number, multiplier: number): number
	return math.min(base * multiplier, 1)
end

--------------------------------------------------------------------------------
-- Freezing — deep-frozen (unlike ProfileData's shallow policy, combat rows
-- cross service boundaries and no consumer may mutate them). Vector3 values
-- are immutable userdata and need no freeze.
--------------------------------------------------------------------------------

local function freezeDeep(value: any): ()
	if type(value) ~= "table" then
		return
	end
	local tbl = value :: { [any]: any }
	for _, item in tbl do
		freezeDeep(item)
	end
	table.freeze(tbl)
end

freezeDeep(DAMAGE)
freezeDeep(CANNON)
freezeDeep(RAM)
freezeDeep(ENCOUNTER_ODDS)
freezeDeep(PIRATE_TIERS)
freezeDeep(KRAKEN)
freezeDeep(WATERS)
freezeDeep(ISLAND_WATERS)
table.freeze(CombatData)

return CombatData
