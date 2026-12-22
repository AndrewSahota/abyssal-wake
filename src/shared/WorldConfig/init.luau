--!strict
-- WorldConfig — single frozen source of truth for Kraken Seas world geometry,
-- island shorelines, soft-authority bounds, and cross-service combat/loot
-- constants (Slice C0). Pure data: no services, no instances, no requires.
--
-- Consumers (BoatService, CombatService, KrakenService, CrewService,
-- IslandService) read these tables verbatim instead of maintaining hand-synced
-- duplicates.

local WorldConfig = {}

--------------------------------------------------------------------------------
-- Types
--------------------------------------------------------------------------------

export type BoundsConfig = {
	xz: number, -- |X| <= xz
	zMin: number, -- Z >= zMin
	zMax: number, -- Z <= zMax
	yMin: number, -- hull containment Y lower limit
	yMax: number, -- hull containment Y upper limit
	cannonYMin: number, -- tighter waterline Y lower limit for firing platforms
	cannonYMax: number, -- tighter waterline Y upper limit for firing platforms
	whirlpoolMargin: number, -- safety inset so kraken pull never hits teleport-correction
}

export type IslandShoreline = {
	islandId: string,
	centerX: number,
	centerZ: number,
	halfX: number,
	halfZ: number,
	minZ: number,
	maxZ: number,
}

export type LootBobConfig = {
	seconds: number,
	yMin: number,
	yMax: number,
	promptHold: number,
}

--------------------------------------------------------------------------------
-- Sea & World Constants
--------------------------------------------------------------------------------

WorldConfig.WATER_Y = 0
WorldConfig.KRAKEN_PINNED_ATTRIBUTE = "KrakenPinned"
WorldConfig.CREW_BANNER_ATTRIBUTE = "CrewBanner"
WorldConfig.STORM_INTENSITY_ATTRIBUTE = "StormIntensity"
WorldConfig.BOAT_SPEED_ATTRIBUTE = "CurrentSpeed"
WorldConfig.BOAT_MAX_SPEED_ATTRIBUTE = "EffectiveMaxSpeed"

-- Expanded archipelago containment box (S = sqrt(3) rescaled grid).
WorldConfig.BOUNDS = {
	xz = 14000,
	zMin = -16000,
	zMax = 6000,
	yMin = -20,
	yMax = 50,
	cannonYMin = -2,
	cannonYMax = 20,
	whirlpoolMargin = 200,
} :: BoundsConfig

-- Safe harbor zone center/radius (mirrors CombatData.WATERS.harborCenter/Radius).
WorldConfig.HARBOR_CENTER = Vector3.new(-400, 0, 800)
WorldConfig.HARBOR_RADIUS = 1130
WorldConfig.DEEP_KRAKEN_BAND_MAX_Z = -8500

-- Harbor dock / spawn / mooring anchors (rescaled Harbor Bay south shoreline).
WorldConfig.SPAWN_POSITION = Vector3.new(-400, 2.5, 1490)
WorldConfig.BOAT_SPAWN_POSITION = Vector3.new(-400, 0.5, 1520)
WorldConfig.RECALL_BELL_POSITION = Vector3.new(-396, 3, 1488)
WorldConfig.MOORING_SLOT_COUNT = 8
WorldConfig.MOORING_SLOT_SPACING = 20

-- Mid-corridor Cherry pontoon anchorage (Harbor pier -> Cherry dock midpoint).
WorldConfig.PONTOON_POSITION = Vector3.new(505, 0.5, -167.5)
WorldConfig.PONTOON_RADIUS = 30

-- Shared loot crate / kraken chest bob feel.
WorldConfig.PLUNDER_BOB = {
	seconds = 1.2,
	yMin = 0.75,
	yMax = 1.05,
	promptHold = 0.5,
} :: LootBobConfig

-- Canonical 8-island shoreline AABBs (SPEC-ARCHIPELAGO-MODERNIZATION §1).
-- Order matches BoatService/CrewService legacy tables.
WorldConfig.ISLAND_SHORELINES = {
	{
		islandId = "harbor",
		centerX = -400,
		centerZ = 800,
		halfX = 780,
		halfZ = 693,
		minZ = 107,
		maxZ = 1493,
	},
	{
		islandId = "cherry_blossom",
		centerX = 1330,
		centerZ = -2320,
		halfX = 520,
		halfZ = 475,
		minZ = -2795,
		maxZ = -1845,
	},
	{
		islandId = "whispering_cove",
		centerX = -2480,
		centerZ = 2530,
		halfX = 433,
		halfZ = 433,
		minZ = 2097,
		maxZ = 2963,
	},
	{
		islandId = "smugglers_atoll",
		centerX = 5140,
		centerZ = 450,
		halfX = 390,
		halfZ = 345,
		minZ = 105,
		maxZ = 795,
	},
	{
		islandId = "desert",
		centerX = 6180,
		centerZ = -3700,
		halfX = 735,
		halfZ = 650,
		minZ = -4350,
		maxZ = -3050,
	},
	{
		islandId = "jungle",
		centerX = -3860,
		centerZ = -2660,
		halfX = 823,
		halfZ = 780,
		minZ = -3440,
		maxZ = -1880,
	},
	{
		islandId = "pirate_fort",
		centerX = -6290,
		centerZ = -5090,
		halfX = 563,
		halfZ = 520,
		minZ = -5610,
		maxZ = -4570,
	},
	{
		islandId = "burnt",
		centerX = 3410,
		centerZ = -9590,
		halfX = 780,
		halfZ = 780,
		minZ = -10370,
		maxZ = -8810,
	},
} :: { IslandShoreline }

--------------------------------------------------------------------------------
-- Pure helpers
--------------------------------------------------------------------------------

function WorldConfig.isInBounds(position: Vector3): boolean
	local b = WorldConfig.BOUNDS
	return math.abs(position.X) <= b.xz
		and position.Z >= b.zMin
		and position.Z <= b.zMax
		and position.Y >= b.yMin
		and position.Y <= b.yMax
end

function WorldConfig.isInCannonBounds(position: Vector3): boolean
	local b = WorldConfig.BOUNDS
	return math.abs(position.X) <= b.xz
		and position.Z >= b.zMin
		and position.Z <= b.zMax
		and position.Y >= b.cannonYMin
		and position.Y <= b.cannonYMax
end

function WorldConfig.distanceToShore(position: Vector3, shore: IslandShoreline): number
	local dx = math.max(math.abs(position.X - shore.centerX) - shore.halfX, 0)
	local dz = math.max(math.max(shore.minZ - position.Z, position.Z - shore.maxZ), 0)
	return math.sqrt(dx * dx + dz * dz)
end

function WorldConfig.isWithinShoreDistance(position: Vector3, maxDistance: number): boolean
	local maxDistSq = maxDistance * maxDistance
	for _, shore in WorldConfig.ISLAND_SHORELINES do
		local dx = math.max(math.abs(position.X - shore.centerX) - shore.halfX, 0)
		local dz = math.max(math.max(shore.minZ - position.Z, position.Z - shore.maxZ), 0)
		if dx * dx + dz * dz <= maxDistSq then
			return true
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- Freezing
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

freezeDeep(WorldConfig)

return WorldConfig
