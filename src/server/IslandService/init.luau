--!strict
-- IslandService - Full cutover to Fisch-styled organic archipelago
-- (KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md §1, §2.2, §3).
--
-- Responsibilities:
-- 1. Full cutover: Requires ArchipelagoBuilder from script.Islands.ArchipelagoBuilder
--    to assemble the 8 Fisch-styled islands into Workspace.Islands.
-- 2. Retire legacy flat greybox plinths (buildPlinth) while preserving all gameplay hooks:
--    - Dig sites across all 8 islands rolling existing loot tables and pity engine.
--    - Harbor commercial stands: VendorStand, ShopStand, CartographerStand, DailyQuestBoard,
--      MuseumKiosk, 6 starting MuseumPodiums, CrewQuarters, and VIP clubhouse.
--    - Outposts on the 7 outer islands: place tagged VendorStand and quest boards near docks.
--    - Water plane and horizon part covering the organic sea extents (Y = -0.05).
--    - Island task props: Oasis canteens, Jungle gather nodes, Jungle lantern puzzle,
--      Burnt beacon towers + lens gather nodes, mystery dig site, daily marked site, and reef hazard.
--    - Dockside NPC rigs (SPEC-DIALOGUE-INTEGRATION §5.1): the 8 procedural
--      archipelago NPCs via NPCBuilder, tagged NPCAnchor for DialogueService.
--    - Island gating soft barriers at canonical coordinates.
-- 3. Preserve all existing public service functions, telemetry emissions, and exported methods.

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
local WorldConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WorldConfig"))
-- Issue #17 admin pin — the shared single source (5 call sites, C-19 → C-21).
local AdminUsers = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("AdminUsers"))
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))
local ArchipelagoBuilder = require((script :: any).Islands.ArchipelagoBuilder)
-- Dockside NPC rigs (SPEC-DIALOGUE-INTEGRATION §5.1): the procedural R15
-- factory whose tagged roots are DialogueService's authoritative anchors.
local NPCBuilder = require((script :: any).NPCBuilder)

--------------------------------------------------------------------------------
-- Tunables & Constants
--------------------------------------------------------------------------------

-- Hybrid water optimization (fwjelaa MapKit benchmark):
-- Keep real Terrain water ONLY in targeted ~700-stud pockets around the 8
-- islands (8 studs deep: Y -8..0 so swimming/buoyancy works cleanly near every
-- berth without the 30,000x30,000 voxel fill draw-call trap). The open sea
-- horizon is finished with ONE flat stylized Part (`SeaHorizon`) at Y = -0.05.
local WATER_NAME = "Water"
local WATER_POCKET_SIZE = Vector3.new(700, 8, 700)
local WATER_TINT = Color3.fromRGB(13, 105, 172)

-- Hybrid water horizon (PROTOCOL §3.2): ONE flat tinted Part finishes the far
-- horizon beyond the terrain pockets. Sits 0.05 studs BELOW the terrain water
-- top (Y = -0.05) so it never Z-fights with the island pockets.
local HORIZON_PART_NAME = "SeaHorizon"
local HORIZON_PART_SIZE = Vector3.new(50000, 1, 50000)
local HORIZON_PART_CENTER = Vector3.new(0, -0.55, -3000)
local HORIZON_PART_COLOR = WATER_TINT
local HORIZON_PART_TRANSPARENCY = 0.12
local HORIZON_PART_REFLECTANCE = 0.15

-- Harbor commercial stands (§13.4 & SPEC-ARCHIPELAGO-MODERNIZATION Phase 4).
-- Rescaled Harbor arrival square is X [-440, -240], Z [1290, 1490]
-- (HarborIsland builder); the pier gangway lands at Z ~ 1488. CUJ 1 keeps the
-- dock -> market walk under 25 s, so every stand sits ON the arrival square
-- (X -350..-250, Z ~ 1445-1490) a few studs from the pier foot.
local VENDOR_STAND_NAME = "VendorStand"
local VENDOR_STAND_TAG = "VendorStand"
local VENDOR_STAND_SIZE = Vector3.new(8, 3, 6)
local VENDOR_STAND_POSITION = Vector3.new(-300, 3.5, 1460)
local VENDOR_STAND_COLOR = Color3.fromRGB(106, 74, 48)

local SHOP_STAND_TAG = "ShopStand"
local SHOP_STAND_SIZE = Vector3.new(8, 3, 6)
local SHOP_STAND_POSITION = Vector3.new(-270, 3.5, 1460)
local SHOP_STAND_COLOR = Color3.fromRGB(176, 141, 87)

local CARTOGRAPHER_STAND_TAG = "CartographerStand"
local CARTOGRAPHER_STAND_SIZE = Vector3.new(8, 3, 6)
local CARTOGRAPHER_STAND_POSITION = Vector3.new(-330, 3.5, 1460)
local CARTOGRAPHER_STAND_COLOR = Color3.fromRGB(99, 128, 134)

local QUEST_BOARD_TAG = "QuestBoard"
local QUEST_BOARD_SIZE = Vector3.new(6, 4, 1)
local QUEST_BOARD_POSITION = Vector3.new(-350, 4, 1460)
local QUEST_BOARD_COLOR = Color3.fromRGB(94, 70, 46)

local MUSEUM_KIOSK_TAG = "MuseumKiosk"
local MUSEUM_KIOSK_SIZE = Vector3.new(8, 3, 6)
local MUSEUM_KIOSK_POSITION = Vector3.new(-255, 3.5, 1460)
local MUSEUM_KIOSK_COLOR = Color3.fromRGB(176, 174, 170)

-- Museum podiums (6 starting podiums arranged behind the Museum kiosk)
local MUSEUM_PODIUM_TAG = "MuseumPodium"
local MUSEUM_PODIUM_SIZE = Vector3.new(2, 1.5, 2)
local MUSEUM_PODIUM_POSITIONS: { Vector3 } = {
	Vector3.new(-270, 2.75, 1475),
	Vector3.new(-262, 2.75, 1475),
	Vector3.new(-254, 2.75, 1475),
	Vector3.new(-270, 2.75, 1483),
	Vector3.new(-262, 2.75, 1483),
	Vector3.new(-254, 2.75, 1483),
}
local MUSEUM_PODIUM_COLOR = Color3.fromRGB(200, 198, 192)
local MUSEUM_PODIUM_GLOW_COLOR = Color3.fromRGB(255, 213, 128)

local CREW_QUARTERS_TAG = "CrewQuarters"
local CREW_QUARTERS_BASE_SIZE = Vector3.new(10, 6, 8)
local CREW_QUARTERS_BASE_POSITION = Vector3.new(-245, 5, 1470)
local CREW_QUARTERS_ROOF_SIZE = Vector3.new(12, 1, 10)
local CREW_QUARTERS_ROOF_POSITION = Vector3.new(-245, 8.5, 1470)
local CREW_QUARTERS_COLOR = Color3.fromRGB(104, 84, 62)

--------------------------------------------------------------------------------
-- M5 VIP Clubhouse (SPEC-M4-M5-LiveOps §10.1/§10.2)
-- Sits off the Harbor arrival square, centered at (-420, 2, 1450).
--------------------------------------------------------------------------------
local VIP_CLUBHOUSE_NAME = "VipClubhouse"
local VIP_CLUBHOUSE_TAG = "VipClubhouse"
local VIP_CLUBHOUSE_WALL_COLOR = Color3.fromRGB(58, 62, 84)
local VIP_CLUBHOUSE_TRIM_COLOR = Color3.fromRGB(212, 175, 96)
local VIP_CLUBHOUSE_ROOF_COLOR = Color3.fromRGB(70, 66, 62)
local VIP_CLUBHOUSE_FURNITURE_COLOR = Color3.fromRGB(104, 84, 62)
local VIP_CLUBHOUSE_DOOR_COLOR = Color3.fromRGB(120, 85, 55)
local VIP_WALL_HEIGHT = 8
local VIP_WALL_THICKNESS = 1

local VIP_DOOR_NAME = "VipClubhouseDoor"
local VIP_DOOR_SIZE = Vector3.new(1, 6, 4)
local VIP_DOOR_POSITION = Vector3.new(-408, 5, 1450)
local VIP_ROOF_SIZE = Vector3.new(26, 1, 16)
local VIP_ROOF_POSITION = Vector3.new(-420, 10.5, 1450)

local VIP_PROMPT_DISTANCE = 10
local VIP_DOOR_PROMPT_HOLD = 0.5
local VIP_EMOTE_PROMPT_HOLD = 0.5

local VIP_INTERIOR_WAYPOINT = Vector3.new(-420, 3.5, 1450)
local VIP_EXTERIOR_WAYPOINT = Vector3.new(-404, 3.5, 1450)

local VIP_HORN_NAME = "VipClubhouseHorn"
local VIP_HORN_SIZE = Vector3.new(1, 2.5, 1)
local VIP_HORN_POSITION = Vector3.new(-428, 3.25, 1446)
local VIP_HORN_COOLDOWN_SECONDS = 10
local VIP_HORN_ROLL_OFF_STUDS = 150
local VIP_HORN_SOUND_ID = "rbxasset://sounds/electronicpingshort.wav"
local VIP_HORN_PLAYBACK_SPEED = 0.35

local VIP_FIREWORKS_NAME = "VipClubhouseFireworks"
local VIP_FIREWORKS_SIZE = Vector3.new(2, 1.2, 2)
local VIP_FIREWORKS_POSITION = Vector3.new(-428, 2.6, 1454)
local VIP_FIREWORK_COOLDOWN_SECONDS = 20
local VIP_FIREWORK_BURST_HEIGHT = 14
local VIP_FIREWORK_PARTICLE_COUNT = 60
local VIP_FIREWORK_COLOR_SEQUENCE = ColorSequence.new(Color3.fromRGB(255, 213, 128), Color3.fromRGB(255, 96, 96))

--------------------------------------------------------------------------------
-- Outposts on the 7 Outer Islands (on each builder's flat Y 2 arrival square,
-- a few studs from the rescaled pier foot)
--------------------------------------------------------------------------------
type OutpostSpec = {
	islandName: string,
	standPosition: Vector3,
	boardPosition: Vector3,
}

local OUTER_ISLAND_OUTPOSTS: { OutpostSpec } = {
	{
		islandName = "CherryLagoon",
		standPosition = Vector3.new(1340, 3.5, -1955),
		boardPosition = Vector3.new(1320, 4, -1955),
	},
	{
		islandName = "WhisperingCove",
		standPosition = Vector3.new(-2500, 3.5, 2150),
		boardPosition = Vector3.new(-2515, 4, 2140),
	},
	{
		islandName = "SmugglersAtoll",
		standPosition = Vector3.new(4775, 3.5, 430),
		boardPosition = Vector3.new(4775, 4, 465),
	},
	{
		islandName = "DesertShoals",
		standPosition = Vector3.new(5490, 3.5, -3610),
		boardPosition = Vector3.new(5465, 4, -3610),
	},
	{
		islandName = "JungleRuins",
		standPosition = Vector3.new(-3077, 3.5, -2642),
		boardPosition = Vector3.new(-3117, 4, -2642),
	},
	{
		islandName = "PirateFort",
		standPosition = Vector3.new(-5845, 3.5, -5080),
		boardPosition = Vector3.new(-5845, 4, -5120),
	},
	{
		islandName = "BurntIsland",
		standPosition = Vector3.new(3445, 3.5, -8845),
		boardPosition = Vector3.new(3405, 4, -8845),
	},
}

--------------------------------------------------------------------------------
-- Dockside NPC rigs (SPEC-DIALOGUE-INTEGRATION §5.1/§8 item 2)
--------------------------------------------------------------------------------

local NPC_FOLDER_NAME = "NPCs"

-- Ground-contact spawn points, one per canonical NPC. harbor_master is the
-- SPEC-mandated Harbor pier apron point (Vector3.new(-340, 3.5, 1495)); the 7
-- outer NPCs sit on their island's dockside outpost arrival square, midway
-- between the tagged VendorStand and QuestBoard parts (so the rig clears
-- either prop; Y = 2 is the builders' flat arrival-square surface —
-- TUNE HERE AT PLAYTEST). These are the §5.4 client watchdog's NPC anchors in
-- the world; Types.CANONICAL_ANCHORS stays the headless fallback, untouched.
local NPC_SPAWN_POINTS: { [string]: Vector3 } = {
	harbor_master = Vector3.new(-340, 3.5, 1495),
	pagoda_elder = Vector3.new(1330, 2, -1955),
	reef_diver = Vector3.new(-2508, 2, 2145),
	contraband_jack = Vector3.new(4775, 2, 448),
	bone_scavenger = Vector3.new(5478, 2, -3610),
	ruin_explorer = Vector3.new(-3097, 2, -2642),
	captured_mate = Vector3.new(-5845, 2, -5100),
	beacon_keeper = Vector3.new(3425, 2, -8845),
}

-- Builds the 8 rigs into Workspace.NPCs. buildRig takes the RIG ROOT CFrame,
-- so each ground-contact point lifts by the builder's root-to-ground offset
-- and the rig's feet land exactly on the spawn surface.
local function buildNpcs()
	local npcsFolder = Workspace:FindFirstChild(NPC_FOLDER_NAME)
	if npcsFolder == nil then
		npcsFolder = Instance.new("Folder")
		npcsFolder.Name = NPC_FOLDER_NAME
		npcsFolder.Parent = Workspace
	end
	for npcId, position in NPC_SPAWN_POINTS do
		if (npcsFolder :: Instance):FindFirstChild(npcId) == nil then
			local rig = NPCBuilder.buildRig(npcId, CFrame.new(position + Vector3.new(0, NPCBuilder.ROOT_LIFT, 0)))
			rig.Parent = npcsFolder
		end
	end
end

--------------------------------------------------------------------------------
-- Dig Sites & Loot Tables across all 8 Islands
--------------------------------------------------------------------------------
local DIG_NODE_TAG = "DigSite"
local MARKED_SITE_TAG = "MarkedSite"
local DIG_NODE_MOUND_SIZE = Vector3.new(6, 1.5, 6)
local DIG_NODE_CAP_SIZE = Vector3.new(4, 1.5, 4)

local DIG_NODE_MOUND_COLOR = Color3.fromRGB(112, 80, 52)
local DIG_NODE_CAP_COLOR = Color3.fromRGB(88, 62, 42)
local DESERT_MOUND_COLOR = Color3.fromRGB(196, 168, 112)
local DESERT_CAP_COLOR = Color3.fromRGB(168, 142, 92)
local JUNGLE_MOUND_COLOR = Color3.fromRGB(74, 58, 40)
local JUNGLE_CAP_COLOR = Color3.fromRGB(58, 46, 32)
local BURNT_MOUND_COLOR = Color3.fromRGB(62, 58, 55)
local BURNT_CAP_COLOR = Color3.fromRGB(48, 45, 43)
local BURNT_EMBER_COLOR = Color3.fromRGB(255, 110, 50)

-- DIGS_PER_NODE stays 2 per the 2026-11-14 economy ruling (P2-2). With the
-- 3 s respawn a solo player sustains ~1 dig/4 s, so visit haul is
-- time-limited, not supply-limited; LedgerSim maps its DIGS_PER_VISIT = 7
-- haul basis onto this affordance (tools/LedgerSim.luau TUNE).
local DIGS_PER_NODE = 2
local DIG_NODE_RESPAWN_DELAY = 3

local DIG_PROMPT_ACTION_TEXT = "Dig"
local DIG_PROMPT_OBJECT_TEXT = "Treasure"
local DIG_PROMPT_OBJECT_TEXT_MARKED = "Marked Site"
local DIG_PROMPT_HOLD_DURATION = 1.5 -- seconds hold; CONTRACT §3.5
local DIG_PROMPT_MAX_DISTANCE = 8
local DIG_SERVER_RANGE = 12
local DIG_COOLDOWN = 1.0

local PITY_RATE_THRESHOLD = 0.02
local PITY_CEILING = 120
local PITY_FORCE_AT = 119

type DigSiteDefinition = {
	siteId: string,
	islandId: string,
	spots: { Vector3 },
	moundColor: Color3,
	capColor: Color3,
	rollTableRefKey: string?,
}

-- Every spot sits on the builder's flat Y 2 arrival square on the
-- harbor-facing shoreline (dig pads spawn at spot.Y, so terraced interior
-- ground would float/bury them — SPEC Phase 4 keeps dig clusters dock-side).
local ALL_ISLAND_DIG_SITES: { DigSiteDefinition } = {
	-- 1. Harbor Bay (arrival square X -440..-240, Z 1290..1490)
	{
		siteId = "harbor_bay_dig",
		islandId = "harbor",
		spots = {
			Vector3.new(-380, 2, 1330),
			Vector3.new(-300, 2, 1350),
			Vector3.new(-420, 2, 1400),
			Vector3.new(-340, 2, 1440),
			Vector3.new(-260, 2, 1420),
		},
		moundColor = Color3.fromRGB(120, 100, 70),
		capColor = Color3.fromRGB(90, 75, 50),
		rollTableRefKey = "cherry_blossom",
	},
	-- 2. Cherry Lagoon (arrival square X 1255..1405, Z -2045..-1885)
	{
		siteId = "cherry_blossom",
		islandId = "cherry_blossom",
		spots = {
			Vector3.new(1280, 2, -1920),
			Vector3.new(1330, 2, -1920),
			Vector3.new(1380, 2, -1920),
			Vector3.new(1280, 2, -1990),
			Vector3.new(1380, 2, -1990),
			Vector3.new(1300, 2, -2020),
			Vector3.new(1360, 2, -2020),
		},
		moundColor = DIG_NODE_MOUND_COLOR,
		capColor = DIG_NODE_CAP_COLOR,
		rollTableRefKey = "cherry_blossom",
	},
	-- 3. Whispering Cove (arrival square X -2570..-2390, Z 2070..2210)
	{
		siteId = "whispering_cove_dig",
		islandId = "whispering_cove",
		spots = {
			Vector3.new(-2540, 2, 2090),
			Vector3.new(-2460, 2, 2090),
			Vector3.new(-2430, 2, 2130),
			Vector3.new(-2540, 2, 2180),
			Vector3.new(-2450, 2, 2190),
		},
		moundColor = Color3.fromRGB(90, 100, 110),
		capColor = Color3.fromRGB(60, 75, 85),
		rollTableRefKey = "cherry_blossom",
	},
	-- 4. Smugglers Atoll (arrival square X 4720..4860, Z 350..550)
	{
		siteId = "smugglers_atoll_dig",
		islandId = "smugglers_atoll",
		spots = {
			Vector3.new(4740, 2, 390),
			Vector3.new(4800, 2, 390),
			Vector3.new(4840, 2, 400),
			Vector3.new(4740, 2, 470),
			Vector3.new(4830, 2, 480),
		},
		moundColor = DESERT_MOUND_COLOR,
		capColor = DESERT_CAP_COLOR,
		rollTableRefKey = "desert_wreck_a",
	},
	-- 5. Desert Island (4 wreck sites on the arrival square X 5460..5620, Z -3730..-3570)
	{
		siteId = "desert_wreck_a",
		islandId = "desert",
		spots = {
			Vector3.new(5470, 2, -3690),
			Vector3.new(5490, 2, -3665),
			Vector3.new(5470, 2, -3640),
		},
		moundColor = DESERT_MOUND_COLOR,
		capColor = DESERT_CAP_COLOR,
		rollTableRefKey = "desert_wreck_a",
	},
	{
		siteId = "desert_wreck_b",
		islandId = "desert",
		spots = {
			Vector3.new(5515, 2, -3690),
			Vector3.new(5535, 2, -3670),
			Vector3.new(5515, 2, -3650),
		},
		moundColor = DESERT_MOUND_COLOR,
		capColor = DESERT_CAP_COLOR,
		rollTableRefKey = "desert_wreck_b",
	},
	{
		siteId = "desert_wreck_c",
		islandId = "desert",
		spots = {
			Vector3.new(5555, 2, -3640),
			Vector3.new(5575, 2, -3660),
			Vector3.new(5555, 2, -3680),
		},
		moundColor = DESERT_MOUND_COLOR,
		capColor = DESERT_CAP_COLOR,
		rollTableRefKey = "desert_wreck_c",
	},
	{
		siteId = "desert_wreck_d",
		islandId = "desert",
		spots = {
			Vector3.new(5520, 2, -3610),
			Vector3.new(5540, 2, -3590),
			Vector3.new(5500, 2, -3585),
		},
		moundColor = DESERT_MOUND_COLOR,
		capColor = DESERT_CAP_COLOR,
		rollTableRefKey = "desert_wreck_d",
	},
	-- 6. Jungle Island (6 ruin sites on the arrival square X -3180..-3040, Z -2650..-2470)
	{
		siteId = "jungle_ruin_a",
		islandId = "jungle",
		spots = {
			Vector3.new(-3165, 2, -2520),
			Vector3.new(-3145, 2, -2535),
			Vector3.new(-3170, 2, -2550),
		},
		moundColor = JUNGLE_MOUND_COLOR,
		capColor = JUNGLE_CAP_COLOR,
		rollTableRefKey = "jungle_ruin_a",
	},
	{
		siteId = "jungle_ruin_b",
		islandId = "jungle",
		spots = {
			Vector3.new(-3115, 2, -2520),
			Vector3.new(-3095, 2, -2535),
			Vector3.new(-3125, 2, -2550),
		},
		moundColor = JUNGLE_MOUND_COLOR,
		capColor = JUNGLE_CAP_COLOR,
		rollTableRefKey = "jungle_ruin_b",
	},
	{
		siteId = "jungle_ruin_c",
		islandId = "jungle",
		spots = {
			Vector3.new(-3065, 2, -2520),
			Vector3.new(-3045, 2, -2535),
			Vector3.new(-3075, 2, -2550),
		},
		moundColor = JUNGLE_MOUND_COLOR,
		capColor = JUNGLE_CAP_COLOR,
		rollTableRefKey = "jungle_ruin_c",
	},
	{
		siteId = "jungle_ruin_d",
		islandId = "jungle",
		spots = {
			Vector3.new(-3165, 2, -2590),
			Vector3.new(-3145, 2, -2605),
			Vector3.new(-3170, 2, -2618),
		},
		moundColor = JUNGLE_MOUND_COLOR,
		capColor = JUNGLE_CAP_COLOR,
		rollTableRefKey = "jungle_ruin_d",
	},
	{
		siteId = "jungle_ruin_e",
		islandId = "jungle",
		spots = {
			Vector3.new(-3115, 2, -2590),
			Vector3.new(-3095, 2, -2605),
			Vector3.new(-3125, 2, -2618),
		},
		moundColor = JUNGLE_MOUND_COLOR,
		capColor = JUNGLE_CAP_COLOR,
		rollTableRefKey = "jungle_ruin_e",
	},
	{
		siteId = "jungle_ruin_f",
		islandId = "jungle",
		spots = {
			Vector3.new(-3065, 2, -2590),
			Vector3.new(-3045, 2, -2605),
			Vector3.new(-3075, 2, -2618),
		},
		moundColor = JUNGLE_MOUND_COLOR,
		capColor = JUNGLE_CAP_COLOR,
		rollTableRefKey = "jungle_ruin_f",
	},
	-- 7. Pirate Fort (arrival square X -5940..-5750, Z -5210..-4970)
	{
		siteId = "pirate_fort_dig",
		islandId = "pirate_fort",
		spots = {
			Vector3.new(-5900, 2, -5040),
			Vector3.new(-5840, 2, -5020),
			Vector3.new(-5790, 2, -5050),
			Vector3.new(-5900, 2, -5130),
			Vector3.new(-5820, 2, -5150),
		},
		moundColor = Color3.fromRGB(70, 70, 75),
		capColor = Color3.fromRGB(50, 50, 55),
		rollTableRefKey = "burnt_village_a",
	},
	-- 8. Burnt Island (5 village sites on the arrival square X 3310..3510, Z -8920..-8810)
	{
		siteId = "burnt_village_a",
		islandId = "burnt",
		spots = {
			Vector3.new(3315, 2, -8890),
			Vector3.new(3335, 2, -8910),
			Vector3.new(3355, 2, -8885),
		},
		moundColor = BURNT_MOUND_COLOR,
		capColor = BURNT_CAP_COLOR,
		rollTableRefKey = "burnt_village_a",
	},
	{
		siteId = "burnt_village_b",
		islandId = "burnt",
		spots = {
			Vector3.new(3370, 2, -8900),
			Vector3.new(3390, 2, -8880),
			Vector3.new(3380, 2, -8915),
		},
		moundColor = BURNT_MOUND_COLOR,
		capColor = BURNT_CAP_COLOR,
		rollTableRefKey = "burnt_village_b",
	},
	{
		siteId = "burnt_village_c",
		islandId = "burnt",
		spots = {
			Vector3.new(3440, 2, -8900),
			Vector3.new(3460, 2, -8915),
			Vector3.new(3420, 2, -8915),
		},
		moundColor = BURNT_MOUND_COLOR,
		capColor = BURNT_CAP_COLOR,
		rollTableRefKey = "burnt_village_c",
	},
	{
		siteId = "burnt_village_d",
		islandId = "burnt",
		spots = {
			Vector3.new(3315, 2, -8830),
			Vector3.new(3335, 2, -8835),
			Vector3.new(3320, 2, -8815),
		},
		moundColor = BURNT_MOUND_COLOR,
		capColor = BURNT_CAP_COLOR,
		rollTableRefKey = "burnt_village_d",
	},
	{
		siteId = "burnt_village_e",
		islandId = "burnt",
		spots = {
			Vector3.new(3450, 2, -8830),
			Vector3.new(3470, 2, -8815),
			Vector3.new(3430, 2, -8815),
		},
		moundColor = BURNT_MOUND_COLOR,
		capColor = BURNT_CAP_COLOR,
		rollTableRefKey = "burnt_village_e",
	},
}

-- Mystery dig (§6.3)
local MYSTERY_SITE_ID = "burnt_mystery"
local MYSTERY_SITE_SPOT = Vector3.new(3500, 2, -8885)
local MYSTERY_ROLL_TABLE_KEY = "burnt_village_a"

--------------------------------------------------------------------------------
-- Task Props: Canteens, Gather Nodes, Lanterns, Beacon Towers, Marked Site
--------------------------------------------------------------------------------
local TASK_SERVER_RANGE = 12
local GATHERS_PER_NODE_PER_DAY = 1

local OASIS_CANTEEN_TAG = "OasisCanteen"
local OASIS_CANTEEN_SIZE = Vector3.new(1.5, 1.5, 1.5)
local OASIS_CANTEEN_POSITIONS: { Vector3 } = {
	Vector3.new(5610, 2.75, -3700),
	Vector3.new(5595, 2.75, -3665),
	Vector3.new(5605, 2.75, -3625),
}
local OASIS_CANTEEN_COLOR = Color3.fromRGB(150, 108, 60)
local OASIS_CANTEEN_FLAG_PREFIX = "DesertCanteen"

local GATHER_NODE_TAG = "GatherNode"
local GATHER_NODE_WOOD_COLOR = Color3.fromRGB(112, 82, 52)
local GATHER_NODE_FRUIT_COLOR = Color3.fromRGB(120, 200, 60)
local GATHER_NODE_LENS_COLOR = Color3.fromRGB(255, 170, 64)

local LANTERN_PUZZLE_TAG = "LanternPuzzle"
local LANTERN_CORRECT_ORDER: { number } = { 1, 2, 3 }
local LANTERN_SOLVED_FLAG = "JungleLanternsLit"
local LANTERN_POST_SIZE = Vector3.new(0.8, 5, 0.8)
local LANTERN_LAMP_SIZE = Vector3.new(1.2, 1.2, 1.2)
local LANTERN_POST_COLOR = Color3.fromRGB(66, 50, 36)
local LANTERN_LAMP_OFF_COLOR = Color3.fromRGB(60, 60, 60)
local LANTERN_LAMP_LIT_COLOR = Color3.fromRGB(255, 200, 90)
local LANTERN_POSITIONS: { Vector3 } = {
	Vector3.new(-3165, 2, -2485),
	Vector3.new(-3130, 2, -2485),
	Vector3.new(-3095, 2, -2485),
}

local BURNT_BEACON_TOWER_TAG = "BeaconTower"
local BURNT_BEACON_LENS_ITEM = "beaconLens"
local BURNT_BEACON_TOWER_FLAG_PREFIX = "BurntBeaconInstalled"
local BURNT_BEACON_SOLVED_FLAG = "BurntBeaconsLit"
local BURNT_BEACON_BASE_SIZE = Vector3.new(6, 2, 6)
local BURNT_BEACON_SHAFT_SIZE = Vector3.new(3, 10, 3)
local BURNT_BEACON_BRAZIER_SIZE = Vector3.new(2.5, 1.5, 2.5)
local BURNT_BEACON_STONE_COLOR = Color3.fromRGB(88, 84, 82)
local BURNT_BEACON_BRAZIER_OFF_COLOR = Color3.fromRGB(70, 66, 64)
local BURNT_BEACON_BRAZIER_LIT_COLOR = Color3.fromRGB(255, 110, 50)
local BURNT_BEACON_TOWER_POSITIONS: { Vector3 } = {
	Vector3.new(3330, 2, -8860),
	Vector3.new(3400, 2, -8860),
	Vector3.new(3470, 2, -8860),
}
local BURNT_BEACON_LENS_SPOT_OFFSETS: { Vector3 } = {
	Vector3.new(20, 0, 15),
	Vector3.new(20, 0, 15),
	Vector3.new(20, 0, 15),
}

-- Marked site (§9.5)
local MARKED_SITE_PREFIX = "marked_"
local MARKED_SITE_DIGS = 1
local MARKED_BASE_SIZE = Vector3.new(6, 0.5, 6)
local MARKED_BASE_COLOR = Color3.fromRGB(52, 50, 48)
local MARKED_X_COLOR = Color3.fromRGB(255, 170, 64)

local MARKED_HOST_SPOTS: { { islandId: string, weightsRefKey: string, spot: Vector3 } } = {
	{ islandId = "cherry_blossom", weightsRefKey = "cherry_blossom", spot = Vector3.new(1315, 2, -1935) },
	{ islandId = "desert", weightsRefKey = "desert_wreck_a", spot = Vector3.new(5470, 2, -3585) },
	{ islandId = "jungle", weightsRefKey = "jungle_ruin_a", spot = Vector3.new(-3075, 2, -2475) },
	{ islandId = "burnt", weightsRefKey = "burnt_village_a", spot = Vector3.new(3505, 2, -8820) },
}

-- Reef shoal (§6.5)
local REEF_HAZARD_TAG = "ReefHazard"
-- Wreck-cause seam (M6): set on the hull the first time reef damage lands;
-- BoatService.wreckCause reads it by name to report cause "reef" (name kept
-- in sync BY HAND with BoatService's REEF_DAMAGED_ATTRIBUTE, same pattern as
-- KrakenService's KRAKEN_PINNED_ATTRIBUTE).
local REEF_DAMAGED_ATTRIBUTE = "ReefDamaged"
local NEW_REEF_CENTER = Vector3.new(2000, 0, -1400)
local REEF_HALF_XZ = 25
local REEF_CONTACT_INFLATE = 8
local REEF_DPS = 5
local REEF_SLOW_FACTOR = 0.6
local REEF_MIN_SPEED_FLOOR = 4
local REEF_ROCKS: { { center: Vector3, size: Vector3, yawDeg: number, color: Color3 } } = {
	{
		center = Vector3.new(1994, 1, -1394),
		size = Vector3.new(10, 6, 8),
		yawDeg = 12,
		color = Color3.fromRGB(105, 100, 96),
	},
	{
		center = Vector3.new(2006, 0.5, -1406),
		size = Vector3.new(8, 7, 10),
		yawDeg = -18,
		color = Color3.fromRGB(96, 92, 88),
	},
	{
		center = Vector3.new(1999, 0, -1399),
		size = Vector3.new(14, 3, 14),
		yawDeg = 0,
		color = Color3.fromRGB(88, 84, 82),
	},
}

--------------------------------------------------------------------------------
-- Island Gating & Dock Zones
--------------------------------------------------------------------------------
-- Rescaled centers (SPEC-ARCHIPELAGO-MODERNIZATION §1); gate pads track the
-- new footprints so the soft barrier sits on the harbor-facing approach.
local DESERT_ISLAND_CENTER = Vector3.new(6180, 2, -3700)
local JUNGLE_ISLAND_CENTER = Vector3.new(-3860, 2, -2660)
local BURNT_ISLAND_CENTER = Vector3.new(3410, 2, -9590)

type IslandGateConfig = {
	islandId: string,
	chartId: string,
	unlockIndex: number,
	center: Vector3,
	padHalfX: number,
	padHalfZ: number,
}
local GATE_OFFSHORE = 150
local GATE_SCAN_INTERVAL = 0.1
local GATE_PUSH_MARGIN = 4
local ISLAND_GATES: { IslandGateConfig } = {
	{
		islandId = "desert",
		chartId = "desert_chart",
		unlockIndex = 1,
		center = DESERT_ISLAND_CENTER,
		padHalfX = 735,
		padHalfZ = 650,
	},
	{
		islandId = "jungle",
		chartId = "jungle_chart",
		unlockIndex = 2,
		center = JUNGLE_ISLAND_CENTER,
		padHalfX = 823,
		padHalfZ = 780,
	},
	{
		islandId = "burnt",
		chartId = "burnt_chart",
		unlockIndex = 3,
		center = BURNT_ISLAND_CENTER,
		padHalfX = 780,
		padHalfZ = 780,
	},
}

-- Harbor sail-leg odometer zone: the rescaled pier foot (HarborIsland
-- PIER_ANCHOR at (-320, 2, 1555), SPEC-ARCHIPELAGO-MODERNIZATION Phase 4).
local DOCK_ZONE_CENTER = Vector3.new(-320, 2, 1555)
local DOCK_ZONE_RADIUS = 80
local LEGACY_DOCK_ZONE_CENTER = Vector3.new(0, 2, 630)

--------------------------------------------------------------------------------
-- Remotes
--------------------------------------------------------------------------------
local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local digResultRemote = remotesFolder:WaitForChild("DigResult") :: RemoteEvent

--------------------------------------------------------------------------------
-- Types & State
--------------------------------------------------------------------------------
local TREASURE_CATALOG = ProfileData.TREASURE_CATALOG :: { [string]: ProfileData.TreasureDef }

type DigSiteRecord = {
	siteId: string,
	islandId: string,
	spots: { Vector3 },
	moundColor: Color3,
	capColor: Color3,
	rollTable: { ProfileData.DigEntry }?,
	respawns: boolean,
	isMarked: boolean,
	pad: BasePart?,
	digsLeft: number,
}

type GatherNodeRecord = {
	itemId: string,
	nodeId: string,
}

local IslandService = {}

local digSites: { [string]: DigSiteRecord } = {}
local lastNodeSpot: { [string]: number } = {}

local gatherNodes: { [BasePart]: GatherNodeRecord } = {}
local lanterns: { [BasePart]: { index: number, lamp: BasePart } } = {}
local beaconTowers: { [BasePart]: { index: number, brazier: BasePart } } = {}
local oasisCanteens: { [BasePart]: { index: number } } = {}

local activeMarkedSiteId: string? = nil

local lastDigAt: { [number]: number } = {}
local firstTreasureOnce: { [number]: boolean } = {}
local gatherDayUsed: { [number]: { [string]: { day: number, count: number } } } = {}
local lanternProgress: { [number]: number } = {}
local gateAnnounced: { [number]: { [string]: true } } = {}
local vipHornLastAt: { [number]: number } = {}
local vipFireworkLastAt: { [number]: number } = {}

local reefSpeedCap: { [Model]: number } = setmetatable({}, { __mode = "k" })
local digRng = Random.new()
local digListener: ((player: Player, siteId: string, islandId: string, itemId: string?) -> ())? = nil

local function currentUtcDay(): number
	return math.floor(os.time() / 86400)
end

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
local function makePart(name: string, size: Vector3, cf: CFrame, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cf
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	-- C-9 project standard: zero Touched consumers project-wide (interaction is
	-- tag/attribute polling); CanQuery stays at its default deliberately.
	part.CanTouch = false
	part.Parent = parent
	return part
end

local function rollDigItem(weights: { ProfileData.DigEntry }): string?
	local roll = digRng:NextNumber()
	for _, entry in ipairs(weights) do
		roll -= entry.weight
		if roll < 0 then
			return entry.itemId
		end
	end
	return nil
end

local pityRegistryByTable: { [{ ProfileData.DigEntry }]: { string } } = {}

local function getPityItems(weights: { ProfileData.DigEntry }): { string }
	local cached = pityRegistryByTable[weights]
	if cached ~= nil then
		return cached
	end
	local items: { string } = {}
	for _, entry in ipairs(weights) do
		if type(entry.itemId) == "string" and entry.weight <= PITY_RATE_THRESHOLD then
			table.insert(items, entry.itemId :: string)
		end
	end
	pityRegistryByTable[weights] = items
	return items
end

local function getPityCounters(profile: ProfileData.Profile): { [string]: number }
	local prof = profile :: any
	local counters = prof.pityCounters
	if type(counters) ~= "table" then
		counters = {}
		prof.pityCounters = counters
	end
	return counters :: { [string]: number }
end

local function mergeTreasure(profile: ProfileData.Profile, itemId: string)
	for _, stack in ipairs(profile.treasureInventory) do
		if stack.itemId == itemId then
			stack.count += 1
			return
		end
	end
	table.insert(profile.treasureInventory, { itemId = itemId, count = 1 })
end

local function countTreasure(profile: ProfileData.Profile, itemId: string): number
	local total = 0
	for _, stack in ipairs(profile.treasureInventory) do
		if stack.itemId == itemId then
			total += stack.count
		end
	end
	return total
end

local function removeTreasure(profile: ProfileData.Profile, itemId: string, amount: number): boolean
	if amount <= 0 or countTreasure(profile, itemId) < amount then
		return false
	end
	local remaining = amount
	for index = #profile.treasureInventory, 1, -1 do
		local stack = profile.treasureInventory[index]
		if stack.itemId == itemId then
			local take = math.min(stack.count, remaining)
			stack.count -= take
			remaining -= take
			if stack.count <= 0 then
				table.remove(profile.treasureInventory, index)
			end
			if remaining <= 0 then
				break
			end
		end
	end
	return remaining <= 0
end

local function renormalizeWithoutTerminal(weights: { ProfileData.DigEntry }): { ProfileData.DigEntry }?
	local total = 0
	for _, entry in ipairs(weights) do
		if type(entry.itemId) == "string" then
			total += entry.weight
		end
	end
	if total <= 0 then
		return nil
	end
	local out: { ProfileData.DigEntry } = {}
	for _, entry in ipairs(weights) do
		if type(entry.itemId) == "string" then
			table.insert(out, {
				itemId = entry.itemId,
				weight = entry.weight / total,
			})
		end
	end
	return out
end

local function isInDigRange(player: Player, site: DigSiteRecord): boolean
	local pad = site.pad
	if pad == nil then
		return false
	end
	local character = player.Character
	if character == nil then
		return false
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return false
	end
	return (root.Position - pad.Position).Magnitude <= DIG_SERVER_RANGE
end

local function isInTaskRange(player: Player, propPart: BasePart): boolean
	local character = player.Character
	if character == nil then
		return false
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return false
	end
	return (root.Position - propPart.Position).Magnitude <= TASK_SERVER_RANGE
end

local function performDig(player: Player, site: DigSiteRecord)
	if site.pad == nil or site.digsLeft <= 0 then
		return
	end

	local now = os.clock()
	local last = lastDigAt[player.UserId]
	if last ~= nil and now - last < DIG_COOLDOWN then
		return
	end
	lastDigAt[player.UserId] = now

	if not ProfileService.isLoaded(player) then
		return
	end
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return
	end

	local markedUsed = false
	if
		string.sub(site.siteId, 1, #MARKED_SITE_PREFIX) == MARKED_SITE_PREFIX
		and profile.daily ~= nil
		and profile.daily.freeMapUsed ~= true
	then
		profile.daily.freeMapUsed = true
		markedUsed = true
	end

	profile.stats.digs += 1

	local weights = site.rollTable
	if weights == nil then
		weights = ProfileData.DIG_WEIGHTS[site.siteId]
	end

	local itemId: string? = nil
	local pityItems: { string } = {}
	if weights ~= nil then
		pityItems = getPityItems(weights)
		local counters = getPityCounters(profile)

		for _, pityId in ipairs(pityItems) do
			local spent = counters[pityId]
			if type(spent) == "number" and spent >= PITY_FORCE_AT and TREASURE_CATALOG[pityId] ~= nil then
				itemId = pityId
				local rollsSpent = math.clamp(math.floor(spent) + 1, 1, PITY_CEILING)
				Telemetry.push(Telemetry.newPityGuaranteeHit(player.UserId, pityId, rollsSpent))
				print(
					string.format(
						"[Funnel] PityGuaranteeHit: %s (%s, %d rolls)",
						tostring(player.UserId),
						pityId,
						rollsSpent
					)
				)
				break
			end
		end

		if itemId == nil then
			itemId = rollDigItem(weights)
		end

		if #pityItems > 0 then
			for _, pityId in ipairs(pityItems) do
				if pityId == itemId then
					counters[pityId] = 0
				else
					local current = counters[pityId] or 0
					counters[pityId] = math.clamp(math.floor(current) + 1, 0, PITY_CEILING)
				end
			end
		end
	end

	local isFirstTreasure = false
	if itemId ~= nil and TREASURE_CATALOG[itemId] ~= nil then
		mergeTreasure(profile, itemId)
		if profile.stats.digs == 1 and not firstTreasureOnce[player.UserId] then
			firstTreasureOnce[player.UserId] = true
			isFirstTreasure = true
			Telemetry.push(Telemetry.newFirstTreasure(player.UserId, itemId))
			print(string.format("[Funnel] FirstTreasure: %s (item %s)", tostring(player.UserId), itemId))
		end
	else
		itemId = nil
	end

	if itemId ~= nil or markedUsed or isFirstTreasure then
		ProfileService.fireSync(player)
	end

	digResultRemote:FireClient(player, itemId, site.siteId)

	site.digsLeft -= 1
	if site.digsLeft <= 0 then
		local pad = site.pad
		site.digsLeft = 0
		if pad ~= nil then
			pad:Destroy()
			site.pad = nil
		end
		if not site.respawns then
			if site.isMarked then
				digSites[site.siteId] = nil
				activeMarkedSiteId = nil
			end
			return
		end
		task.delay(DIG_NODE_RESPAWN_DELAY, function()
			if digSites[site.siteId] == site then
				local spotCount = #site.spots
				local spotIndex = digRng:NextInteger(1, spotCount)
				if spotCount > 1 then
					while spotIndex == lastNodeSpot[site.siteId] do
						spotIndex = digRng:NextInteger(1, spotCount)
					end
				end
				lastNodeSpot[site.siteId] = spotIndex
				local spot = site.spots[spotIndex]
				local nodeName = "DigPad_" .. site.siteId

				local newPad = makePart(
					nodeName,
					DIG_NODE_MOUND_SIZE,
					CFrame.new(spot.X, spot.Y + DIG_NODE_MOUND_SIZE.Y / 2, spot.Z),
					Workspace
				)
				newPad.Material = Enum.Material.Ground
				newPad.Color = site.moundColor
				local cap = makePart(
					nodeName .. "_Cap",
					DIG_NODE_CAP_SIZE,
					CFrame.new(spot.X, spot.Y + DIG_NODE_MOUND_SIZE.Y + DIG_NODE_CAP_SIZE.Y / 2, spot.Z),
					newPad
				)
				cap.Material = Enum.Material.Ground
				cap.Color = site.capColor
				cap.CanCollide = false

				CollectionService:AddTag(newPad, DIG_NODE_TAG)
				newPad:SetAttribute("siteId", site.siteId)
				newPad:SetAttribute("islandId", site.islandId)

				local prompt = Instance.new("ProximityPrompt")
				prompt.Name = "DigPrompt"
				prompt.ActionText = DIG_PROMPT_ACTION_TEXT
				prompt.ObjectText = DIG_PROMPT_OBJECT_TEXT
				prompt.HoldDuration = DIG_PROMPT_HOLD_DURATION
				prompt.MaxActivationDistance = DIG_PROMPT_MAX_DISTANCE
				prompt.RequiresLineOfSight = false
				prompt.Parent = newPad

				site.pad = newPad
				site.digsLeft = DIGS_PER_NODE

				prompt.Triggered:Connect(function(triggeringPlayer: Player)
					if isInDigRange(triggeringPlayer, site) then
						performDig(triggeringPlayer, site)
					end
				end)
			end
		end)
	end

	if digListener ~= nil then
		digListener(player, site.siteId, site.islandId, itemId)
	end
end

local function spawnDigNode(site: DigSiteRecord, avoidSpotIndex: number?)
	local oldPad = site.pad
	if oldPad ~= nil then
		oldPad:Destroy()
		site.pad = nil
	end

	local spotCount = #site.spots
	local spotIndex = digRng:NextInteger(1, spotCount)
	if spotCount > 1 then
		while spotIndex == avoidSpotIndex do
			spotIndex = digRng:NextInteger(1, spotCount)
		end
	end
	lastNodeSpot[site.siteId] = spotIndex

	local spot = site.spots[spotIndex]
	local nodeName = "DigPad_" .. site.siteId

	local pad: Part
	if site.isMarked then
		pad =
			makePart(nodeName, MARKED_BASE_SIZE, CFrame.new(spot.X, spot.Y + MARKED_BASE_SIZE.Y / 2, spot.Z), Workspace)
		pad.Material = Enum.Material.Slate
		pad.Color = MARKED_BASE_COLOR
		local barLength = MARKED_BASE_SIZE.X - 0.5
		for _, yawDeg in ipairs({ 45, -45 }) do
			local bar = makePart(
				nodeName .. "_X",
				Vector3.new(barLength, 0.4, 1.1),
				(pad.CFrame + Vector3.new(0, MARKED_BASE_SIZE.Y / 2 + 0.2, 0)) * CFrame.Angles(0, math.rad(yawDeg), 0),
				pad
			)
			bar.Material = Enum.Material.Neon
			bar.Color = MARKED_X_COLOR
			bar.CanCollide = false
		end
	else
		pad = makePart(
			nodeName,
			DIG_NODE_MOUND_SIZE,
			CFrame.new(spot.X, spot.Y + DIG_NODE_MOUND_SIZE.Y / 2, spot.Z),
			Workspace
		)
		pad.Material = Enum.Material.Ground
		pad.Color = site.moundColor
		local cap = makePart(
			nodeName .. "_Cap",
			DIG_NODE_CAP_SIZE,
			CFrame.new(spot.X, spot.Y + DIG_NODE_MOUND_SIZE.Y + DIG_NODE_CAP_SIZE.Y / 2, spot.Z),
			pad
		)
		cap.Material = Enum.Material.Ground
		cap.Color = site.capColor
		cap.CanCollide = false
	end

	CollectionService:AddTag(pad, DIG_NODE_TAG)
	if site.isMarked then
		CollectionService:AddTag(pad, MARKED_SITE_TAG)
	end
	pad:SetAttribute("siteId", site.siteId)
	pad:SetAttribute("islandId", site.islandId)

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "DigPrompt"
	prompt.ActionText = DIG_PROMPT_ACTION_TEXT
	prompt.ObjectText = if site.isMarked then DIG_PROMPT_OBJECT_TEXT_MARKED else DIG_PROMPT_OBJECT_TEXT
	prompt.HoldDuration = DIG_PROMPT_HOLD_DURATION
	prompt.MaxActivationDistance = DIG_PROMPT_MAX_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = pad

	site.pad = pad
	site.digsLeft = if site.isMarked then MARKED_SITE_DIGS else DIGS_PER_NODE

	prompt.Triggered:Connect(function(triggeringPlayer: Player)
		if isInDigRange(triggeringPlayer, site) then
			performDig(triggeringPlayer, site)
		end
	end)
end

local function registerDigSite(
	siteId: string,
	islandId: string,
	spots: { Vector3 },
	moundColor: Color3,
	capColor: Color3,
	rollTable: { ProfileData.DigEntry }?,
	respawns: boolean?,
	isMarked: boolean?
): DigSiteRecord
	local site: DigSiteRecord = {
		siteId = siteId,
		islandId = islandId,
		spots = spots,
		moundColor = moundColor,
		capColor = capColor,
		rollTable = rollTable,
		respawns = if respawns ~= nil then respawns else true,
		isMarked = if isMarked ~= nil then isMarked else false,
		pad = nil,
		digsLeft = 0,
	}
	digSites[siteId] = site
	spawnDigNode(site, nil)
	return site
end

--------------------------------------------------------------------------------
-- World Construction: Water, Horizon, Commercial Stands, Outposts, Props
--------------------------------------------------------------------------------

local function ensureWater()
	if Workspace:FindFirstChild(WATER_NAME) ~= nil then
		return
	end
	local templateBaseplate = Workspace:FindFirstChild("Baseplate")
	if templateBaseplate ~= nil and templateBaseplate:IsA("BasePart") then
		templateBaseplate:Destroy()
	end
	pcall(function()
		local seen: { [string]: boolean } = {}
		for islandId, shore in WorldConfig.ISLAND_SHORELINES do
			local cx = (shore.minX + shore.maxX) * 0.5
			local cz = (shore.minZ + shore.maxZ) * 0.5
			local key = string.format("%.0f:%.0f", cx, cz)
			if not seen[key] then
				seen[key] = true
				-- Generous padding around Harbor so the pocket edge is never visible from the pier
				local pad = if string.find(string.lower(tostring(islandId)), "harbor") then 2400 else 900
				local sizeX = math.max(WATER_POCKET_SIZE.X, (shore.maxX - shore.minX) + pad)
				local sizeZ = math.max(WATER_POCKET_SIZE.Z, (shore.maxZ - shore.minZ) + pad)
				Workspace.Terrain:FillBlock(
					CFrame.new(cx, -4, cz),
					Vector3.new(sizeX, WATER_POCKET_SIZE.Y, sizeZ),
					Enum.Material.Water
				)
			end
		end
		Workspace.Terrain.WaterColor = WATER_TINT
		Workspace.Terrain.WaterReflectance = 0.15
		Workspace.Terrain.WaterTransparency = 0.3
		Workspace.Terrain.WaterWaveSize = 0.08
		Workspace.Terrain.WaterWaveSpeed = 8
	end)

	local horizon = Instance.new("Part")
	horizon.Name = HORIZON_PART_NAME
	horizon.Size = HORIZON_PART_SIZE
	horizon.CFrame = CFrame.new(HORIZON_PART_CENTER)
	horizon.Anchored = true
	horizon.CanCollide = false
	horizon.CanTouch = false
	horizon.CanQuery = false
	horizon.CastShadow = false
	horizon.Transparency = HORIZON_PART_TRANSPARENCY
	horizon.Reflectance = HORIZON_PART_REFLECTANCE
	horizon.Material = Enum.Material.SmoothPlastic
	horizon.Color = HORIZON_PART_COLOR
	horizon.Parent = Workspace

	local marker = Instance.new("Part")
	marker.Name = WATER_NAME
	marker.Size = Vector3.new(1, 1, 1)
	marker.Position = Vector3.new(0, -100, 0)
	marker.Anchored = true
	marker.CanCollide = false
	marker.Transparency = 1
	marker.Parent = Workspace
end

local function buildM3Stand(name: string, tag: string, position: Vector3, size: Vector3, color: Color3): Part
	local stand = makePart(name, size, CFrame.new(position) * CFrame.Angles(0, math.rad(90), 0), Workspace)
	stand.Material = Enum.Material.WoodPlanks
	stand.Color = color
	CollectionService:AddTag(stand, tag)
	return stand
end

local buildMuseumPodium: (index: number, position: Vector3) -> BasePart

buildMuseumPodium = function(index: number, position: Vector3): BasePart
	local plinth = makePart("MuseumPodium" .. tostring(index), MUSEUM_PODIUM_SIZE, CFrame.new(position), Workspace)
	plinth.Material = Enum.Material.Slate
	plinth.Color = MUSEUM_PODIUM_COLOR
	plinth:SetAttribute("PodiumIndex", index)
	CollectionService:AddTag(plinth, MUSEUM_PODIUM_TAG)
	local glow = makePart(
		"MuseumPodium" .. tostring(index) .. "_Glow",
		Vector3.new(1.4, 0.2, 1.4),
		plinth.CFrame + Vector3.new(0, MUSEUM_PODIUM_SIZE.Y / 2 + 0.1, 0),
		plinth
	)
	glow.Material = Enum.Material.Neon
	glow.Color = MUSEUM_PODIUM_GLOW_COLOR
	glow.CanCollide = false
	return plinth
end

local function buildVipClubhouse(): Model?
	local existing = Workspace:FindFirstChild(VIP_CLUBHOUSE_NAME)
	if existing ~= nil and existing:IsA("Model") then
		return existing
	end

	local clubhouse = Instance.new("Model")
	clubhouse.Name = VIP_CLUBHOUSE_NAME

	local function wall(name: string, size: Vector3, position: Vector3)
		local part = makePart(name, size, CFrame.new(position), clubhouse)
		part.Material = Enum.Material.Slate
		part.Color = VIP_CLUBHOUSE_WALL_COLOR
		return part
	end
	wall(
		"VipWallNorth",
		Vector3.new(24, VIP_WALL_HEIGHT, VIP_WALL_THICKNESS),
		Vector3.new(-420, 2 + VIP_WALL_HEIGHT / 2, 1443)
	)
	wall(
		"VipWallSouth",
		Vector3.new(24, VIP_WALL_HEIGHT, VIP_WALL_THICKNESS),
		Vector3.new(-420, 2 + VIP_WALL_HEIGHT / 2, 1457)
	)
	wall(
		"VipWallWest",
		Vector3.new(VIP_WALL_THICKNESS, VIP_WALL_HEIGHT, 14),
		Vector3.new(-432, 2 + VIP_WALL_HEIGHT / 2, 1450)
	)
	wall(
		"VipWallEastA",
		Vector3.new(VIP_WALL_THICKNESS, VIP_WALL_HEIGHT, 7),
		Vector3.new(-408, 2 + VIP_WALL_HEIGHT / 2, 1446.5)
	)
	wall(
		"VipWallEastB",
		Vector3.new(VIP_WALL_THICKNESS, VIP_WALL_HEIGHT, 7),
		Vector3.new(-408, 2 + VIP_WALL_HEIGHT / 2, 1453.5)
	)
	wall("VipWallLintel", Vector3.new(VIP_WALL_THICKNESS, 2, 4), Vector3.new(-408, 9, 1450))

	local roof = makePart("VipRoof", VIP_ROOF_SIZE, CFrame.new(VIP_ROOF_POSITION), clubhouse)
	roof.Material = Enum.Material.Slate
	roof.Color = VIP_CLUBHOUSE_ROOF_COLOR
	roof.CanCollide = false

	local rug = makePart("VipRug", Vector3.new(12, 0.2, 8), CFrame.new(-419, 2.1, 1451), clubhouse)
	rug.Material = Enum.Material.Fabric
	rug.Color = VIP_CLUBHOUSE_TRIM_COLOR
	rug.CanCollide = false
	local counter = makePart("VipCounter", Vector3.new(10, 3, 2), CFrame.new(-420, 3.5, 1444.8), clubhouse)
	counter.Material = Enum.Material.Wood
	counter.Color = VIP_CLUBHOUSE_FURNITURE_COLOR
	for _, stoolSpot in ipairs({ Vector3.new(-421, 2.75, 1446.5), Vector3.new(-417, 2.75, 1446.5) }) do
		local stool = makePart("VipStool", Vector3.new(1.5, 1.5, 1.5), CFrame.new(stoolSpot), clubhouse)
		stool.Material = Enum.Material.Wood
		stool.Color = VIP_CLUBHOUSE_FURNITURE_COLOR
	end

	for _, lampSpot in ipairs({ Vector3.new(-420, 8, 1443.9), Vector3.new(-420, 8, 1456.1) }) do
		local lamp = makePart("VipLamp", Vector3.new(0.6, 0.6, 0.6), CFrame.new(lampSpot), clubhouse)
		lamp.Material = Enum.Material.Neon
		lamp.Color = VIP_CLUBHOUSE_TRIM_COLOR
		lamp.CanCollide = false
	end

	local door = makePart(VIP_DOOR_NAME, VIP_DOOR_SIZE, CFrame.new(VIP_DOOR_POSITION), clubhouse)
	door.Material = Enum.Material.WoodPlanks
	door.Color = VIP_CLUBHOUSE_DOOR_COLOR

	local horn = makePart(VIP_HORN_NAME, VIP_HORN_SIZE, CFrame.new(VIP_HORN_POSITION), clubhouse)
	horn.Material = Enum.Material.Wood
	horn.Color = VIP_CLUBHOUSE_FURNITURE_COLOR
	local hornBell = makePart("VipHornBell", Vector3.new(1.4, 0.8, 1.4), horn.CFrame + Vector3.new(0, 1.6, 0), horn)
	hornBell.Material = Enum.Material.Neon
	hornBell.Color = VIP_CLUBHOUSE_TRIM_COLOR
	hornBell.CanCollide = false
	local fireworks = makePart(VIP_FIREWORKS_NAME, VIP_FIREWORKS_SIZE, CFrame.new(VIP_FIREWORKS_POSITION), clubhouse)
	fireworks.Material = Enum.Material.WoodPlanks
	fireworks.Color = VIP_CLUBHOUSE_DOOR_COLOR

	CollectionService:AddTag(clubhouse, VIP_CLUBHOUSE_TAG)

	local function vipProfile(player: Player): ProfileData.Profile?
		if not ProfileService.isLoaded(player) then
			return nil
		end
		local profile = ProfileService.getProfile(player)
		if profile == nil or profile.vip ~= true then
			return nil
		end
		return profile
	end

	local function emoteCooldownReady(
		cooldownMap: { [number]: number },
		userId: number,
		cooldownSeconds: number
	): boolean
		local last = cooldownMap[userId]
		return last == nil or (os.clock() - last) >= cooldownSeconds
	end

	local function bindVipPrompt(anchor: BasePart, name: string, actionText: string, objectText: string, hold: number)
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = name
		prompt.ActionText = actionText
		prompt.ObjectText = objectText
		prompt.HoldDuration = hold
		prompt.MaxActivationDistance = VIP_PROMPT_DISTANCE
		prompt.RequiresLineOfSight = false
		prompt.Parent = anchor
		return prompt
	end

	bindVipPrompt(door, "VipDoorPrompt", "Enter the Lounge", "VIP Clubhouse", VIP_DOOR_PROMPT_HOLD).Triggered:Connect(
		function(player: Player)
			if not isInTaskRange(player, door) then
				return
			end
			local character = player.Character
			if character == nil then
				return
			end
			local root = character:FindFirstChild("HumanoidRootPart")
			if not root or not root:IsA("BasePart") then
				return
			end
			if root.Position.X < door.Position.X then
				character:PivotTo(CFrame.new(VIP_EXTERIOR_WAYPOINT))
				return
			end
			if vipProfile(player) == nil then
				return
			end
			character:PivotTo(CFrame.new(VIP_INTERIOR_WAYPOINT))
			Telemetry.push(Telemetry.newVipPerkUsed(player.UserId, "lounge"))
		end
	)

	bindVipPrompt(horn, "VipHornPrompt", "Sound the Horn", "Captain's Horn", VIP_EMOTE_PROMPT_HOLD).Triggered:Connect(
		function(player: Player)
			if not isInTaskRange(player, horn) then
				return
			end
			if vipProfile(player) == nil then
				return
			end
			if not emoteCooldownReady(vipHornLastAt, player.UserId, VIP_HORN_COOLDOWN_SECONDS) then
				return
			end
			vipHornLastAt[player.UserId] = os.clock()

			local sound = horn:FindFirstChild("HornSound")
			if sound == nil or not sound:IsA("Sound") then
				local newSound = Instance.new("Sound")
				newSound.Name = "HornSound"
				newSound.SoundId = VIP_HORN_SOUND_ID
				newSound.PlaybackSpeed = VIP_HORN_PLAYBACK_SPEED
				newSound.RollOffMaxDistance = VIP_HORN_ROLL_OFF_STUDS
				newSound.Volume = 0.8
				newSound.Parent = horn
				sound = newSound
			end
			(sound :: Sound):Play()
			Telemetry.push(Telemetry.newVipPerkUsed(player.UserId, "horn"))
		end
	)

	bindVipPrompt(fireworks, "VipFireworksPrompt", "Launch Fireworks", "Celebration Crate", VIP_EMOTE_PROMPT_HOLD).Triggered:Connect(
		function(player: Player)
			if not isInTaskRange(player, fireworks) then
				return
			end
			if vipProfile(player) == nil then
				return
			end
			if not emoteCooldownReady(vipFireworkLastAt, player.UserId, VIP_FIREWORK_COOLDOWN_SECONDS) then
				return
			end
			vipFireworkLastAt[player.UserId] = os.clock()

			local boatModel = Workspace:FindFirstChild("PlayerBoat_" .. tostring(player.UserId))
			if boatModel == nil or not boatModel:IsA("Model") then
				return
			end

			local boatPivot = boatModel:GetPivot()
			local burstSpot = boatPivot.Position + Vector3.new(0, VIP_FIREWORK_BURST_HEIGHT, 0)

			local anchor = Instance.new("Part")
			anchor.Name = "VipFireworkBurst"
			anchor.Size = Vector3.new(1, 1, 1)
			anchor.CFrame = CFrame.new(burstSpot)
			anchor.Anchored = true
			anchor.CanCollide = false
			anchor.Transparency = 1
			anchor.Parent = Workspace

			local particles = Instance.new("ParticleEmitter")
			particles.Name = "BurstParticles"
			particles.Color = VIP_FIREWORK_COLOR_SEQUENCE
			particles.Size = NumberSequence.new(0.8, 0.1)
			particles.Speed = NumberRange.new(14, 26)
			particles.SpreadAngle = Vector2.new(180, 180)
			particles.Lifetime = NumberRange.new(1.2, 2.0)
			particles.Rate = 0
			particles.Parent = anchor

			particles:Emit(VIP_FIREWORK_PARTICLE_COUNT)
			Debris:AddItem(anchor, 3)
			Telemetry.push(Telemetry.newVipPerkUsed(player.UserId, "firework"))
		end
	)

	clubhouse.Parent = Workspace
	return clubhouse
end

local function buildGatherNode(name: string, itemId: string, spot: Vector3, accentColor: Color3, isWoodPile: boolean)
	local root = makePart(name, Vector3.new(3, 1.5, 2.5), CFrame.new(spot.X, spot.Y + 0.75, spot.Z), Workspace)
	root.Material = Enum.Material.Wood
	root.Color = accentColor
	if isWoodPile then
		local cap = makePart(name .. "_Cap", Vector3.new(2, 1, 1.5), root.CFrame + Vector3.new(0, 1.25, 0), root)
		cap.Material = Enum.Material.Wood
		cap.Color = Color3.new(
			math.max(accentColor.R - 0.1, 0),
			math.max(accentColor.G - 0.1, 0),
			math.max(accentColor.B - 0.1, 0)
		)
		cap.CanCollide = false
	else
		local glint = makePart(name .. "_Glint", Vector3.new(1, 0.4, 1), root.CFrame + Vector3.new(0, 0.95, 0), root)
		glint.Material = Enum.Material.Neon
		glint.Color = accentColor
		glint.CanCollide = false
	end
	root:SetAttribute("GatherItemId", itemId)
	root:SetAttribute("NodeId", name)
	CollectionService:AddTag(root, GATHER_NODE_TAG)
	gatherNodes[root] = { itemId = itemId, nodeId = name }
end

local function buildCommercialStands()
	-- Main Harbor commercial stands
	local stand = makePart(
		VENDOR_STAND_NAME,
		VENDOR_STAND_SIZE,
		CFrame.new(VENDOR_STAND_POSITION) * CFrame.Angles(0, math.rad(90), 0),
		Workspace
	)
	stand.Material = Enum.Material.WoodPlanks
	stand.Color = VENDOR_STAND_COLOR
	CollectionService:AddTag(stand, VENDOR_STAND_TAG)

	buildM3Stand("ShopStand", SHOP_STAND_TAG, SHOP_STAND_POSITION, SHOP_STAND_SIZE, SHOP_STAND_COLOR)
	buildM3Stand(
		"CartographerStand",
		CARTOGRAPHER_STAND_TAG,
		CARTOGRAPHER_STAND_POSITION,
		CARTOGRAPHER_STAND_SIZE,
		CARTOGRAPHER_STAND_COLOR
	)

	local board = makePart("QuestBoard", QUEST_BOARD_SIZE, CFrame.new(QUEST_BOARD_POSITION), Workspace)
	board.Material = Enum.Material.WoodPlanks
	board.Color = QUEST_BOARD_COLOR
	CollectionService:AddTag(board, QUEST_BOARD_TAG)

	buildM3Stand("MuseumKiosk", MUSEUM_KIOSK_TAG, MUSEUM_KIOSK_POSITION, MUSEUM_KIOSK_SIZE, MUSEUM_KIOSK_COLOR)
	for index, position in ipairs(MUSEUM_PODIUM_POSITIONS) do
		buildMuseumPodium(index, position)
	end

	local quartersBase =
		makePart("CrewQuarters", CREW_QUARTERS_BASE_SIZE, CFrame.new(CREW_QUARTERS_BASE_POSITION), Workspace)
	quartersBase.Material = Enum.Material.Wood
	quartersBase.Color = CREW_QUARTERS_COLOR
	CollectionService:AddTag(quartersBase, CREW_QUARTERS_TAG)
	local quartersRoof =
		makePart("CrewQuartersRoof", CREW_QUARTERS_ROOF_SIZE, CFrame.new(CREW_QUARTERS_ROOF_POSITION), quartersBase)
	quartersRoof.Material = Enum.Material.Slate
	quartersRoof.Color = Color3.fromRGB(70, 66, 62)
	quartersRoof.CanCollide = false

	buildVipClubhouse()
end

local function buildOuterIslandOutposts()
	for _, outpost in ipairs(OUTER_ISLAND_OUTPOSTS) do
		local standName = "VendorStand_" .. outpost.islandName
		local existingStand = Workspace:FindFirstChild(standName)
		if not existingStand then
			local stand = makePart(
				standName,
				VENDOR_STAND_SIZE,
				CFrame.new(outpost.standPosition) * CFrame.Angles(0, math.rad(90), 0),
				Workspace
			)
			stand.Material = Enum.Material.WoodPlanks
			stand.Color = VENDOR_STAND_COLOR
			CollectionService:AddTag(stand, VENDOR_STAND_TAG)

			local prompt = Instance.new("ProximityPrompt")
			prompt.ActionText = "Sell All"
			prompt.ObjectText = "Vendor Stand"
			prompt.HoldDuration = 0
			prompt.MaxActivationDistance = 12
			prompt.RequiresLineOfSight = false
			prompt.Triggered:Connect(function(player: Player)
				local success, tradeService = pcall(function()
					return require(script.Parent:WaitForChild("TradeService"))
				end)
				if success and tradeService and typeof((tradeService :: any).sellAll) == "function" then
					(tradeService :: any).sellAll(player)
				end
			end)
			prompt.Parent = stand
		end

		local boardName = "QuestBoard_" .. outpost.islandName
		local existingBoard = Workspace:FindFirstChild(boardName)
		if not existingBoard then
			local board = makePart(boardName, QUEST_BOARD_SIZE, CFrame.new(outpost.boardPosition), Workspace)
			board.Material = Enum.Material.WoodPlanks
			board.Color = QUEST_BOARD_COLOR
			CollectionService:AddTag(board, QUEST_BOARD_TAG)
		end
	end
end

local function buildTaskProps()
	-- Desert Oasis Canteens
	for index, canteenPosition in ipairs(OASIS_CANTEEN_POSITIONS) do
		local canteen =
			makePart("OasisCanteen" .. tostring(index), OASIS_CANTEEN_SIZE, CFrame.new(canteenPosition), Workspace)
		canteen.Material = Enum.Material.Wood
		canteen.Color = OASIS_CANTEEN_COLOR
		canteen:SetAttribute("CanteenIndex", index)
		CollectionService:AddTag(canteen, OASIS_CANTEEN_TAG)
		oasisCanteens[canteen] = { index = index }
	end

	-- Jungle Gather Nodes
	buildGatherNode("JungleRareWoodNode", "rareWood", Vector3.new(-3060, 2, -2485), GATHER_NODE_WOOD_COLOR, true)
	buildGatherNode("JungleSpireFruitNode1", "spireFruit", Vector3.new(-3175, 2, -2638), GATHER_NODE_FRUIT_COLOR, false)
	buildGatherNode("JungleSpireFruitNode2", "spireFruit", Vector3.new(-3060, 2, -2625), GATHER_NODE_FRUIT_COLOR, false)
	buildGatherNode("JungleSpireFruitNode3", "spireFruit", Vector3.new(-3150, 2, -2640), GATHER_NODE_FRUIT_COLOR, false)

	-- Jungle Lantern Puzzle
	for index, lanternPosition in ipairs(LANTERN_POSITIONS) do
		local post = makePart(
			"JungleLantern" .. tostring(index),
			LANTERN_POST_SIZE,
			CFrame.new(lanternPosition + Vector3.new(0, LANTERN_POST_SIZE.Y / 2, 0)),
			Workspace
		)
		post.Material = Enum.Material.Wood
		post.Color = LANTERN_POST_COLOR
		post:SetAttribute("LanternIndex", index)
		CollectionService:AddTag(post, LANTERN_PUZZLE_TAG)
		local lamp = makePart(
			"JungleLantern" .. tostring(index) .. "_Lamp",
			LANTERN_LAMP_SIZE,
			post.CFrame + Vector3.new(0, LANTERN_POST_SIZE.Y / 2 + LANTERN_LAMP_SIZE.Y / 2, 0),
			post
		)
		lamp.Material = Enum.Material.Glass
		lamp.Color = LANTERN_LAMP_OFF_COLOR
		lamp.CanCollide = false
		lanterns[post] = { index = index, lamp = lamp }
	end

	-- Burnt Beacon Towers + Lens Nodes
	for index, towerPosition in ipairs(BURNT_BEACON_TOWER_POSITIONS) do
		local base = makePart(
			"BurntBeaconTower" .. tostring(index),
			BURNT_BEACON_BASE_SIZE,
			CFrame.new(towerPosition + Vector3.new(0, BURNT_BEACON_BASE_SIZE.Y / 2, 0)),
			Workspace
		)
		base.Material = Enum.Material.Slate
		base.Color = BURNT_BEACON_STONE_COLOR
		base:SetAttribute("TowerIndex", index)
		CollectionService:AddTag(base, BURNT_BEACON_TOWER_TAG)
		local shaft = makePart(
			"BurntBeaconTower" .. tostring(index) .. "_Shaft",
			BURNT_BEACON_SHAFT_SIZE,
			base.CFrame + Vector3.new(0, BURNT_BEACON_BASE_SIZE.Y / 2 + BURNT_BEACON_SHAFT_SIZE.Y / 2, 0),
			base
		)
		shaft.Material = Enum.Material.Slate
		shaft.Color = BURNT_BEACON_STONE_COLOR
		shaft.CanCollide = false
		local brazier = makePart(
			"BurntBeaconTower" .. tostring(index) .. "_Brazier",
			BURNT_BEACON_BRAZIER_SIZE,
			shaft.CFrame + Vector3.new(0, BURNT_BEACON_SHAFT_SIZE.Y / 2 + BURNT_BEACON_BRAZIER_SIZE.Y / 2, 0),
			base
		)
		brazier.Material = Enum.Material.Slate
		brazier.Color = BURNT_BEACON_BRAZIER_OFF_COLOR
		brazier.CanCollide = false
		beaconTowers[base] = { index = index, brazier = brazier }

		local lensSpot = towerPosition + BURNT_BEACON_LENS_SPOT_OFFSETS[index]
		buildGatherNode(
			"BurntBeaconLensNode" .. tostring(index),
			BURNT_BEACON_LENS_ITEM,
			lensSpot,
			GATHER_NODE_LENS_COLOR,
			false
		)
	end
end

local function buildReefShoal(): Model?
	local existing = Workspace:FindFirstChild("ReefShoal")
	if existing ~= nil and existing:IsA("Model") then
		return existing
	end

	local shoal = Instance.new("Model")
	shoal.Name = "ReefShoal"
	CollectionService:AddTag(shoal, REEF_HAZARD_TAG)
	for index, rockSpec in ipairs(REEF_ROCKS) do
		local rock = makePart(
			"ReefRock" .. tostring(index),
			rockSpec.size,
			CFrame.new(rockSpec.center) * CFrame.Angles(0, math.rad(rockSpec.yawDeg), 0),
			shoal
		)
		rock.Material = Enum.Material.Slate
		rock.Color = rockSpec.color
	end
	shoal.Parent = Workspace
	return shoal
end

local function registerAllDigSites()
	for _, spec in ipairs(ALL_ISLAND_DIG_SITES) do
		local rollTable = if spec.rollTableRefKey ~= nil then ProfileData.DIG_WEIGHTS[spec.rollTableRefKey] else nil
		registerDigSite(spec.siteId, spec.islandId, spec.spots, spec.moundColor, spec.capColor, rollTable)
	end

	-- Mystery dig site
	local mysteryWeights = ProfileData.DIG_WEIGHTS[MYSTERY_ROLL_TABLE_KEY]
	registerDigSite(
		MYSTERY_SITE_ID,
		"burnt",
		{ MYSTERY_SITE_SPOT },
		BURNT_MOUND_COLOR,
		-- Mystery-site ember cap; deliberately NOT BURNT_BEACON_BRAZIER_LIT_COLOR
		-- despite the same value (different task prop).
		BURNT_EMBER_COLOR,
		mysteryWeights
	)
end

--------------------------------------------------------------------------------
-- Public Service Functions & Gameplay Hooks
--------------------------------------------------------------------------------

function IslandService.tryCollectCanteen(player: Player, canteenPart: BasePart): number
	local canteen = oasisCanteens[canteenPart]
	if canteen == nil then
		return 0
	end
	if not isInTaskRange(player, canteenPart) then
		return 0
	end
	if not ProfileService.isLoaded(player) then
		return 0
	end
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return 0
	end
	local flag = OASIS_CANTEEN_FLAG_PREFIX .. tostring(canteen.index)
	if profile.questFlags[flag] ~= true then
		profile.questFlags[flag] = true
		ProfileService.fireSync(player)
	end
	local collected = 0
	for index = 1, #OASIS_CANTEEN_POSITIONS do
		if profile.questFlags[OASIS_CANTEEN_FLAG_PREFIX .. tostring(index)] == true then
			collected += 1
		end
	end
	return collected
end

function IslandService.tryGatherNode(player: Player, nodePart: BasePart): string?
	local node = gatherNodes[nodePart]
	if node == nil then
		return nil
	end
	if not isInTaskRange(player, nodePart) then
		return nil
	end
	if not ProfileService.isLoaded(player) then
		return nil
	end
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return nil
	end
	local used = gatherDayUsed[player.UserId]
	if used == nil then
		used = {}
		gatherDayUsed[player.UserId] = used
	end
	local today = currentUtcDay()
	local spent = used[node.nodeId]
	if spent ~= nil and spent.day == today and spent.count >= GATHERS_PER_NODE_PER_DAY then
		return nil
	end
	if spent ~= nil and spent.day == today then
		spent.count += 1
	else
		used[node.nodeId] = { day = today, count = 1 }
	end
	mergeTreasure(profile, node.itemId)
	ProfileService.fireSync(player)
	return node.itemId
end

function IslandService.tryLightLantern(player: Player, lanternPart: BasePart): number
	local lantern = lanterns[lanternPart]
	if lantern == nil then
		return 0
	end
	if not isInTaskRange(player, lanternPart) then
		return 0
	end
	if not ProfileService.isLoaded(player) then
		return 0
	end
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return 0
	end
	if profile.questFlags[LANTERN_SOLVED_FLAG] == true then
		return #LANTERN_CORRECT_ORDER
	end
	local progress = lanternProgress[player.UserId] or 0
	if progress >= #LANTERN_CORRECT_ORDER then
		return progress
	end
	if lantern.index ~= LANTERN_CORRECT_ORDER[progress + 1] then
		lanternProgress[player.UserId] = 0
		for _, record in pairs(lanterns) do
			record.lamp.Material = Enum.Material.Glass
			record.lamp.Color = LANTERN_LAMP_OFF_COLOR
		end
		return 0
	end
	progress += 1
	lanternProgress[player.UserId] = progress
	lantern.lamp.Material = Enum.Material.Neon
	lantern.lamp.Color = LANTERN_LAMP_LIT_COLOR
	if progress == #LANTERN_CORRECT_ORDER then
		profile.questFlags[LANTERN_SOLVED_FLAG] = true
		ProfileService.fireSync(player)
	end
	return progress
end

local function countBeaconsInstalled(profile: ProfileData.Profile): number
	local installed = 0
	for index = 1, #BURNT_BEACON_TOWER_POSITIONS do
		if profile.questFlags[BURNT_BEACON_TOWER_FLAG_PREFIX .. tostring(index)] == true then
			installed += 1
		end
	end
	return installed
end

function IslandService.tryInstallBeaconLens(player: Player, towerPart: BasePart): (number, boolean)
	local tower = beaconTowers[towerPart]
	if tower == nil then
		return 0, false
	end
	if not isInTaskRange(player, towerPart) then
		return 0, false
	end
	if not ProfileService.isLoaded(player) then
		return 0, false
	end
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return 0, false
	end
	if profile.questFlags[BURNT_BEACON_SOLVED_FLAG] == true then
		return #BURNT_BEACON_TOWER_POSITIONS, true
	end
	local towerFlag = BURNT_BEACON_TOWER_FLAG_PREFIX .. tostring(tower.index)
	if profile.questFlags[towerFlag] == true then
		return countBeaconsInstalled(profile), false
	end
	if countTreasure(profile, BURNT_BEACON_LENS_ITEM) < 1 then
		return 0, false
	end
	if not removeTreasure(profile, BURNT_BEACON_LENS_ITEM, 1) then
		return 0, false
	end
	profile.questFlags[towerFlag] = true
	if tower.brazier.Material ~= Enum.Material.Neon then
		tower.brazier.Material = Enum.Material.Neon
		tower.brazier.Color = BURNT_BEACON_BRAZIER_LIT_COLOR
	end
	local installed = countBeaconsInstalled(profile)
	if installed >= #BURNT_BEACON_TOWER_POSITIONS then
		profile.questFlags[BURNT_BEACON_SOLVED_FLAG] = true
	end
	ProfileService.fireSync(player)
	return installed, installed >= #BURNT_BEACON_TOWER_POSITIONS
end

local function getGateConfig(islandId: string): IslandGateConfig?
	for _, gate in ipairs(ISLAND_GATES) do
		if gate.islandId == islandId then
			return gate
		end
	end
	return nil
end

function IslandService.isIslandUnlocked(player: Player, islandId: string): boolean
	-- Admin account pin (issue #17): the shared pin lives in Shared/AdminUsers
	-- (single source, 5 call sites) — UserId 971637216 (= MaxGalaxy555).
	if AdminUsers.isAdminUserId(player.UserId) or player.UserId == game.CreatorId then
		return true
	end
	local gate = getGateConfig(islandId)
	if gate == nil then
		return true
	end
	if not ProfileService.isLoaded(player) then
		return false
	end
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return false
	end
	local mapsOwned = (profile :: any).mapsOwned
	if type(mapsOwned) ~= "table" then
		return false
	end
	return mapsOwned[gate.chartId] == true
end

function IslandService.setIslandUnlocked(player: Player, islandId: string): boolean
	local gate = getGateConfig(islandId)
	if gate == nil then
		return false
	end
	if not IslandService.isIslandUnlocked(player, islandId) then
		return false
	end
	local announced = gateAnnounced[player.UserId]
	if announced == nil then
		announced = {}
		gateAnnounced[player.UserId] = announced
	end
	if announced[islandId] ~= true then
		announced[islandId] = true
		Telemetry.push(Telemetry.newIslandUnlocked(player.UserId, islandId, gate.unlockIndex))
	end
	return true
end

local function dampInwardVelocity(hull: BasePart?, outward: Vector3)
	if hull == nil then
		return
	end
	local velocity = hull.AssemblyLinearVelocity
	local inward = -velocity:Dot(outward)
	if inward > 0 then
		hull.AssemblyLinearVelocity = velocity + outward * inward
	end
end

local function enforceIslandGates()
	for _, model in ipairs(CollectionService:GetTagged("PlayerBoat")) do
		if not model:IsA("Model") then
			continue
		end
		local ownerId = tonumber(string.match(model.Name, "^PlayerBoat_(%d+)$"))
		if ownerId == nil then
			continue
		end
		local owner = Players:GetPlayerByUserId(ownerId)
		if owner == nil then
			continue
		end
		if AdminUsers.isAdminUserId(owner.UserId) or owner.UserId == game.CreatorId then
			continue
		end
		local pivot = model:GetPivot()
		local position = pivot.Position
		for _, gate in ipairs(ISLAND_GATES) do
			if IslandService.isIslandUnlocked(owner, gate.islandId) then
				continue
			end
			local halfX = gate.padHalfX + GATE_OFFSHORE
			local halfZ = gate.padHalfZ + GATE_OFFSHORE
			local dx = position.X - gate.center.X
			local dz = position.Z - gate.center.Z
			if math.abs(dx) <= halfX and math.abs(dz) <= halfZ then
				local penX = halfX - math.abs(dx)
				local penZ = halfZ - math.abs(dz)
				local hull = model.PrimaryPart
				if penX < penZ then
					local sign = if dx >= 0 then 1 else -1
					local targetX = gate.center.X + sign * (halfX + GATE_PUSH_MARGIN)
					model:PivotTo(pivot + Vector3.new(targetX - position.X, 0, 0))
					dampInwardVelocity(hull, Vector3.xAxis * sign)
				else
					local sign = if dz >= 0 then 1 else -1
					local targetZ = gate.center.Z + sign * (halfZ + GATE_PUSH_MARGIN)
					model:PivotTo(pivot + Vector3.new(0, 0, targetZ - position.Z))
					dampInwardVelocity(hull, Vector3.zAxis * sign)
				end
				break
			end
		end
	end
end

-- Reef hazard scan. Damage is SAMPLED at the ~10 Hz gate cadence
-- (GATE_SCAN_INTERVAL), not the M3 per-Heartbeat 60 Hz tick: each scan
-- applies REEF_DPS * accumulated dt, so per-second damage matches REEF_DPS
-- only for SUSTAINED contact (present at consecutive scans). A boat that
-- crosses the shoal entirely between two scans takes no damage, and brief
-- contacts are undersampled, not integrated.
local function updateReefHazard(dt: number)
	for _, model in ipairs(CollectionService:GetTagged("PlayerBoat")) do
		if not model:IsA("Model") then
			continue
		end
		local hull = model.PrimaryPart
		if hull == nil then
			continue
		end
		local position = hull.Position
		-- Legacy M3 reef center dropped from this check (L-i): the archipelago
		-- rebuild builds reef geometry only at NEW_REEF_CENTER (buildReefShoal),
		-- so damage can no longer land where no visible reef exists.
		local inContact = math.abs(position.X - NEW_REEF_CENTER.X) <= REEF_HALF_XZ + REEF_CONTACT_INFLATE
			and math.abs(position.Z - NEW_REEF_CENTER.Z) <= REEF_HALF_XZ + REEF_CONTACT_INFLATE
		if inContact then
			local hullHp = hull:GetAttribute("hullHp")
			if type(hullHp) == "number" then
				-- M6 cause seam: tag on FIRST reef damage, else a reef-sunk boat
				-- reports cause "other" (wreckCause only checked the encounter tags).
				if hull:GetAttribute(REEF_DAMAGED_ATTRIBUTE) ~= true then
					hull:SetAttribute(REEF_DAMAGED_ATTRIBUTE, true)
				end
				hull:SetAttribute("hullHp", math.max(hullHp :: number - REEF_DPS * dt, 0))
			end
			local velocity = hull.AssemblyLinearVelocity
			local horizontalSpeed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
			local cap = reefSpeedCap[model]
			if cap == nil then
				cap = math.max(horizontalSpeed, REEF_MIN_SPEED_FLOOR)
				reefSpeedCap[model] = cap
			end
			local allowed = cap * (1 - REEF_SLOW_FACTOR)
			if horizontalSpeed > allowed and horizontalSpeed > 0 then
				local scale = allowed / horizontalSpeed
				hull.AssemblyLinearVelocity = Vector3.new(velocity.X * scale, velocity.Y, velocity.Z * scale)
			end
		elseif reefSpeedCap[model] ~= nil then
			reefSpeedCap[model] = nil
		end
	end
end

function IslandService.spawnMarkedSite(islandId: string, day: number): boolean
	if type(islandId) ~= "string" or type(day) ~= "number" or day < 0 then
		return false
	end
	local hostSpot: Vector3? = nil
	local hostWeightsRefKey: string? = nil
	for _, candidate in ipairs(MARKED_HOST_SPOTS) do
		if candidate.islandId == islandId then
			hostSpot = candidate.spot
			hostWeightsRefKey = candidate.weightsRefKey
			break
		end
	end
	if hostSpot == nil or hostWeightsRefKey == nil then
		return false
	end
	IslandService.despawnMarkedSite()
	local sourceWeights = ProfileData.DIG_WEIGHTS[hostWeightsRefKey]
	if sourceWeights == nil then
		return false
	end
	local rollTable = renormalizeWithoutTerminal(sourceWeights)
	if rollTable == nil then
		return false
	end
	local siteId = MARKED_SITE_PREFIX .. tostring(day)
	registerDigSite(siteId, islandId, { hostSpot }, MARKED_BASE_COLOR, MARKED_X_COLOR, rollTable, false, true)
	activeMarkedSiteId = siteId
	return true
end

function IslandService.despawnMarkedSite()
	if activeMarkedSiteId == nil then
		return
	end
	local site = digSites[activeMarkedSiteId]
	if site ~= nil then
		if site.pad ~= nil then
			site.pad:Destroy()
			site.pad = nil
		end
		digSites[site.siteId] = nil
	end
	activeMarkedSiteId = nil
end

--------------------------------------------------------------------------------
-- Public Exports & Legacy Builders
--------------------------------------------------------------------------------

IslandService.buildMainIsland = function(): Instance?
	ensureWater()
	local islands = ArchipelagoBuilder.buildArchipelago(Workspace)
	buildCommercialStands()
	return islands:FindFirstChild("HarborIsland")
end

IslandService.buildCherryBlossomIsland = function(): Instance?
	ensureWater()
	local islands = ArchipelagoBuilder.buildArchipelago(Workspace)
	return islands:FindFirstChild("CherryIsland")
end

IslandService.buildDesertIsland = function(): Instance?
	ensureWater()
	local islands = ArchipelagoBuilder.buildArchipelago(Workspace)
	return islands:FindFirstChild("DesertIsland")
end

IslandService.buildJungleIsland = function(): Instance?
	ensureWater()
	local islands = ArchipelagoBuilder.buildArchipelago(Workspace)
	return islands:FindFirstChild("JungleIsland")
end

IslandService.buildBurntIsland = function(): Instance?
	ensureWater()
	local islands = ArchipelagoBuilder.buildArchipelago(Workspace)
	return islands:FindFirstChild("BurntIsland")
end

IslandService.buildReefShoal = buildReefShoal
IslandService.buildMuseumPodium = buildMuseumPodium
IslandService.buildVipClubhouse = buildVipClubhouse

IslandService.DOCK_ZONE_CENTER = DOCK_ZONE_CENTER
IslandService.DOCK_ZONE_RADIUS = DOCK_ZONE_RADIUS

function IslandService.isInDockZone(position: Vector3): boolean
	return (position - DOCK_ZONE_CENTER).Magnitude <= DOCK_ZONE_RADIUS
		or (position - LEGACY_DOCK_ZONE_CENTER).Magnitude <= 70
end

IslandService.MYSTERY_SITE_ID = MYSTERY_SITE_ID
IslandService.ISLAND_GATES = ISLAND_GATES

IslandService.FLAG_LANTERN_SOLVED = LANTERN_SOLVED_FLAG
IslandService.FLAG_BEACONS_SOLVED = BURNT_BEACON_SOLVED_FLAG
IslandService.FLAG_BEACON_TOWER_PREFIX = BURNT_BEACON_TOWER_FLAG_PREFIX
IslandService.FLAG_OASIS_CANTEEN_PREFIX = OASIS_CANTEEN_FLAG_PREFIX

function IslandService.setDigListener(fn: ((player: Player, siteId: string, islandId: string, itemId: string?) -> ())?)
	digListener = fn
end

--------------------------------------------------------------------------------
-- Event Connections & Require-Time Assembly Boot
--------------------------------------------------------------------------------

-- (The C→S DigTreasure remote binding was removed: no client code ever fired
-- it — digs run through the server-side ProximityPrompt.Triggered handlers
-- above, which call performDig directly.)

Players.PlayerRemoving:Connect(function(player: Player)
	lastDigAt[player.UserId] = nil
	firstTreasureOnce[player.UserId] = nil
	gatherDayUsed[player.UserId] = nil
	lanternProgress[player.UserId] = nil
	gateAnnounced[player.UserId] = nil
	vipHornLastAt[player.UserId] = nil
	vipFireworkLastAt[player.UserId] = nil
end)

local gateScanAccum = 0
local reefScanAccum = 0
RunService.Heartbeat:Connect(function(dt: number)
	reefScanAccum += dt
	if reefScanAccum >= GATE_SCAN_INTERVAL then
		local reefDt = reefScanAccum
		-- Reset BEFORE the call (matches the gate block below): an error inside
		-- updateReefHazard must not leave the accumulator holding compounding dt.
		reefScanAccum = 0
		updateReefHazard(reefDt)
	end
	gateScanAccum += dt
	if gateScanAccum >= GATE_SCAN_INTERVAL then
		gateScanAccum = 0
		enforceIslandGates()
	end
end)

-- Require is the boot signal for world construction:
-- 1. Assemble sea water and hybrid horizon plane (Y = -0.05).
ensureWater()

-- 2. Assemble the 8 Fisch-styled islands into Workspace.Islands via ArchipelagoBuilder.
ArchipelagoBuilder.buildArchipelago(Workspace)

-- 3. Harbor commercial stands (VendorStand, ShopStand, CartographerStand, QuestBoard, MuseumKiosk, VIP clubhouse).
buildCommercialStands()

-- 4. Outposts on the 7 outer islands near docks.
buildOuterIslandOutposts()

-- 5. Dockside NPC rigs (SPEC-DIALOGUE-INTEGRATION §5.1) — the 8 tagged
--    NPCAnchor roots DialogueService resolves for proximity.
buildNpcs()

-- 6. Island gameplay hooks & task props.
buildTaskProps()
buildReefShoal()
registerAllDigSites()

return IslandService
