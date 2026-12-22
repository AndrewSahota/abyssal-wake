-- LedgerSim — Monte Carlo doubloon-ladder simulator for Kraken Seas.
--
-- Run from the MIRROR ROOT (p9-mirror) with the pinned Lune binary:
--
--   C:\Users\admin\.aftman\tool-storage\lune-org\lune\0.11.1\lune.exe run tools/LedgerSim.luau
--
-- WHAT IT IS
--   Replaces DOUBLOON-LEDGER.md §5's point-estimate ladder math with a
--   distribution: 10,000 simulated player arcs per session-length band
--   (20 / 30 / 45 min), each arc digging with REAL loot odds, rolling REAL
--   daily boards, buying the ladder greedily in the canonical order.
--
-- DATA POLICY
--   The frozen shared tables (ProfileData / CombatData / LiveOpsConfig) are
--   REQUIRED from src/ — never re-transcribed. The shape gate below fails
--   loudly (error, non-zero exit) if those tables change shape.
--   Constants that live in SERVER services (QuestService streak ladder +
--   island-task payouts, KrakenService kraken loot roll) are transcribed
--   here ONLY because those modules require Roblox instance-tree globals and
--   cannot load under Lune; each carries its file:line citation and a
--   TRANSCRIBED tag. src/** is read-only: this tool never writes there.
--   tools/ is OUTSIDE the rojo build: default.project.json maps only
--   src/shared, src/server, src/client (verified this session), so this file
--   never ships into the place.
--
-- DETERMINISM
--   Fixed base seed (printed); every run (3 bands + sensitivity) derives its
--   own xorshift32 stream from it. Same binary + same tables = same output.
--
-- NOT MODELED (see MONTE-CARLO-LEDGER.md caveats):
--   multiplayer squad/cache incomes, the Robux doubloon booster, pirate
--   plunder ambushes (encounter loot is deepKrakenBand-only per the sim
--   contract), player skill variance. The REAL PITY_REGISTRY rule IS modeled.

local fs = require("@lune/fs")

local SEED = 20261111 -- fixed; printed in the banner
local ARCS = 10000 -- arcs per run
local SESSION_CAP = 400 -- hard stop per arc (censor guard)

--------------------------------------------------------------------------------
-- Frozen-table loading (REAL tables, required from src/ — never transcribed)
--------------------------------------------------------------------------------

-- ProfileData is pure Luau: direct require (same pattern as
-- src/tests/ProfileData.spec.luau:4).
local ProfileData = require("../src/shared/ProfileData")
-- LiveOpsConfig is pure Luau: direct require.
local LiveOpsConfig = require("../src/shared/LiveOpsConfig")

-- CombatData reads the Roblox global Vector3 at LOAD time (WATERS /
-- ISLAND_WATERS geometry). Lune's _G is not shared with required modules, so
-- — exactly like src/tests/run.luau:31-52 — the module is compiled here with
-- loadstring into an environment that stubs Vector3 minimally. The production
-- module is never modified.
local Vector3Stub = {}
do
	local metatable = {}
	function Vector3Stub.new(x: number, y: number, z: number)
		return setmetatable({
			X = x,
			Y = y,
			Z = z,
			Magnitude = math.sqrt(x * x + y * y + z * z),
		}, metatable)
	end
	metatable.__sub = function(a, b)
		return Vector3Stub.new(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
	end
end

local CombatData
do
	local source = fs.readFile("src/shared/CombatData/init.luau") -- run from the mirror root
	local chunk = assert(loadstring(source, "=src/shared/CombatData/init.luau"))
	setfenv(chunk, setmetatable({ Vector3 = Vector3Stub }, { __index = getfenv(chunk) }))
	CombatData = chunk()
end

--------------------------------------------------------------------------------
-- Shape gate — the sim BREAKS LOUDLY if the frozen tables change shape.
-- Every check is structural (sums, key sets, ladder continuity), not a
-- transcription of gameplay values.
--------------------------------------------------------------------------------

local function fail(msg: string)
	error("[LedgerSim shape-gate] " .. msg, 0)
end

-- 1. TREASURE_CATALOG must cover every itemId the dig tables and the kraken
--    loot roll can produce, and the two chart keys must stay questKey.
local function assertTreasure(itemId: string)
	local def = ProfileData.TREASURE_CATALOG[itemId]
	if type(def) ~= "table" or type(def.doubloonValue) ~= "number" then
		fail("TREASURE_CATALOG is missing a valued entry for '" .. tostring(itemId) .. "'")
	end
end

assertTreasure("skeletonMapPiece")
assertTreasure("lanternSigil")
if ProfileData.TREASURE_CATALOG.skeletonMapPiece.questKey ~= true then
	fail("skeletonMapPiece must stay questKey (jungle chart gate, ProfileData §5.2)")
end
if ProfileData.TREASURE_CATALOG.lanternSigil.questKey ~= true then
	fail("lanternSigil must stay questKey (burnt chart gate, ProfileData §5.2)")
end

-- 2. DIG_WEIGHTS: every site table sums to exactly 1 with a terminal nil-id
--    entry; every non-terminal id exists in TREASURE_CATALOG; all sites of an
--    island share ONE table (the read-only rule ProfileData §7.2 relies on).
local DIG_SITES_BY_ISLAND = {
	cherry = { "cherry_blossom" },
	desert = { "desert_wreck_a", "desert_wreck_b", "desert_wreck_c", "desert_wreck_d" },
	jungle = { "jungle_ruin_a", "jungle_ruin_b", "jungle_ruin_c", "jungle_ruin_d", "jungle_ruin_e", "jungle_ruin_f" },
	burnt = { "burnt_village_a", "burnt_village_b", "burnt_village_c", "burnt_village_d", "burnt_village_e" },
}
local ISLAND_DIG_TABLE: { [string]: { any } } = {}
for island, sites in DIG_SITES_BY_ISLAND do
	local first
	for _, site in sites do
		local tbl = ProfileData.DIG_WEIGHTS[site]
		if type(tbl) ~= "table" or #tbl == 0 then
			fail("DIG_WEIGHTS is missing site table '" .. site .. "'")
		end
		local sum = 0
		local terminalSeen = false
		for _, entry in tbl do
			sum += entry.weight
			if entry.itemId == nil then
				terminalSeen = true
			else
				assertTreasure(entry.itemId)
			end
		end
		if not terminalSeen then
			fail("DIG_WEIGHTS['" .. site .. "'] lost its terminal (itemId = nil) entry")
		end
		if math.abs(sum - 1) > 1e-9 then
			fail("DIG_WEIGHTS['" .. site .. "'] weights sum to " .. sum .. " (must be 1)")
		end
		first = first or tbl
		if first ~= tbl then
			fail("DIG_WEIGHTS sites of island '" .. island .. "' no longer share one table")
		end
	end
	ISLAND_DIG_TABLE[island] = first
end

-- 3. Charts: CHART_LADDER pins the strict gate order; CHART_CATALOG must
--    carry exactly those ids, aimed at ISLAND_IDS, with positive costs.
if #ProfileData.CHART_LADDER ~= 3 then
	fail("CHART_LADDER must stay the 3-chart Desert → Jungle → Burnt gate order")
end
if
	ProfileData.CHART_LADDER[1] ~= "desert_chart"
	or ProfileData.CHART_LADDER[2] ~= "jungle_chart"
	or ProfileData.CHART_LADDER[3] ~= "burnt_chart"
then
	fail("CHART_LADDER gate order changed — the sim's progression phases are invalid")
end
for _, chartId in ProfileData.CHART_LADDER do
	local def = ProfileData.CHART_CATALOG[chartId]
	if type(def) ~= "table" or type(def.cost) ~= "number" or def.cost <= 0 then
		fail("CHART_CATALOG['" .. chartId .. "'] lost a positive cost")
	end
	if ProfileData.ISLAND_IDS[def.islandId] ~= true then
		fail("CHART_CATALOG['" .. chartId .. "'].islandId is not in ISLAND_IDS")
	end
end

-- 4. SHOP_CATALOG: the tracks this sim's ladder buys must still exist with a
--    continuous prereqTier chain covering every tier the ladder orders.
local function trackTierRow(track: string, tier: number): any
	local def = ProfileData.SHOP_CATALOG[track]
	if type(def) ~= "table" or type(def.tiers) ~= "table" then
		fail("SHOP_CATALOG." .. track .. " is missing its tiers ladder")
	end
	for _, row in def.tiers do
		if row.tier == tier then
			return row
		end
	end
	fail("SHOP_CATALOG." .. track .. " no longer has a tier " .. tier .. " row")
end

local TRACK_TIERS_NEEDED = {
	boatTier = { 2, 3, 4, 5 },
	sailsTier = { 1, 2, 3 },
	cannonTier = { 1, 2, 3, 4 },
	ramTier = { 1, 2 },
	dockTier = { 2, 3 },
	museumWing = { 1, 2 },
	crewQuarters = { 1, 2, 3 },
	crewLevel = { 1, 2, 3, 4, 5 },
}
for track, tiers in TRACK_TIERS_NEEDED do
	local prevTier
	if track == "boatTier" or track == "dockTier" then
		prevTier = 1 -- these tracks START owned at tier 1 (DEFAULT_PROFILE)
	else
		prevTier = 0
	end
	for _, tier in tiers do
		local row = trackTierRow(track, tier)
		if row.prereqTier ~= prevTier then
			fail(
				"SHOP_CATALOG."
					.. track
					.. " tier "
					.. tier
					.. " prereqTier is "
					.. tostring(row.prereqTier)
					.. " (expected "
					.. prevTier
					.. " — ladder continuity broken)"
			)
		end
		if type(row.cost) ~= "number" or row.cost <= 0 then
			fail("SHOP_CATALOG." .. track .. " tier " .. tier .. " lost its positive cost")
		end
		prevTier = tier
	end
end
if type(ProfileData.SHOP_CATALOG.figurehead.variants) ~= "table" then
	fail("SHOP_CATALOG.figurehead lost its variants set")
end
local figureheadBuys = 0
for _, variant in ProfileData.SHOP_CATALOG.figurehead.variants do
	if variant.cost > 0 then
		figureheadBuys += 1
	end
end
if figureheadBuys ~= 4 then
	fail("SHOP_CATALOG.figurehead must keep exactly 4 purchasable cosmetic variants")
end

-- 5. Wages + crew composition source rows.
if type(ProfileData.DAY_WAGES.patcher) ~= "number" or type(ProfileData.DAY_WAGES.gunner) ~= "number" then
	fail("DAY_WAGES lost its patcher/gunner rates")
end
for _, tier in { 1, 2, 3, 4, 5 } do
	local row = trackTierRow("crewLevel", tier)
	if type(row.stats.patchers) ~= "number" or type(row.stats.gunners) ~= "number" then
		fail("crewLevel tier " .. tier .. " lost its roster composition stats")
	end
end

-- 6. Daily board: slot pools non-empty; every pool id exists in the catalog
--    with the matching slot (the roll is pool[(day % #pool) + 1], QuestService
--    :274-304).
local SLOT_ORDER = { "easy", "medium", "hard" }
for _, slot in SLOT_ORDER do
	local pool = ProfileData.DAILY_QUEST_SLOTS[slot]
	if type(pool) ~= "table" or #pool == 0 then
		fail("DAILY_QUEST_SLOTS." .. slot .. " pool is empty — board roll invalid")
	end
	for _, questId in pool do
		local def = ProfileData.DAILY_QUEST_CATALOG[questId]
		if type(def) ~= "table" then
			fail("DAILY_QUEST_SLOTS." .. slot .. " references unknown catalog id '" .. questId .. "'")
		end
		if def.slot ~= slot then
			fail("DAILY_QUEST_CATALOG['" .. questId .. "'].slot no longer matches its pool")
		end
		if type(def.reward) ~= "number" then
			fail("DAILY_QUEST_CATALOG['" .. questId .. "'] lost its reward")
		end
	end
end

-- 7. Encounters: harbor stays a zero-threat zone; the deep band stays the
--    ONLY kraken roll surface (CombatData :149-157).
if CombatData.ENCOUNTER_ODDS.harbor.skiff ~= 0 or CombatData.ENCOUNTER_ODDS.harbor.kraken ~= 0 then
	fail("ENCOUNTER_ODDS.harbor is no longer a zero row — harbor-zero invariant broken")
end
if CombatData.ENCOUNTER_ODDS.deepKrakenBand.kraken <= 0 then
	fail("ENCOUNTER_ODDS.deepKrakenBand.kraken must stay > 0 (the only kraken roll surface)")
end

-- 8. LiveOps rotation: the sim samples the 6-entry weekly rotation; a shape
--    change must break loudly, not silently re-index.
if type(LiveOpsConfig.LAUNCH_EVENTS) ~= "table" or #LiveOpsConfig.LAUNCH_EVENTS ~= 6 then
	fail("LAUNCH_EVENTS must stay a 6-entry rotation array (6-week cycle)")
end
local MODIFIER_KINDS = {
	saleMultiplier = true,
	krakenChanceMultiplier = true,
	krakenLootTierBump = true,
	pirateChanceMultiplier = true,
	pirateLootMultiplier = true,
}
for _, event in LiveOpsConfig.LAUNCH_EVENTS do
	if type(event.id) ~= "string" or type(event.modifiers) ~= "table" then
		fail("LAUNCH_EVENTS entry lost its id/modifiers shape")
	end
	for _, modifier in event.modifiers do
		if not MODIFIER_KINDS[modifier.kind] then
			fail(
				"LAUNCH_EVENTS['" .. event.id .. "'] carries unknown modifier kind '" .. tostring(modifier.kind) .. "'"
			)
		end
	end
end
if type(LiveOpsConfig.EVENT_ROTATION.windowLengthDays) ~= "number" then
	fail("EVENT_ROTATION lost windowLengthDays")
end

-- 9. DEFAULT_PROFILE starter grant must stay numeric.
if type(ProfileData.DEFAULT_PROFILE.doubloons) ~= "number" then
	fail("DEFAULT_PROFILE.doubloons is not a number — starter grant unknown")
end

-- 10. Ladder cross-check against DOUBLOON-LEDGER §2: the greedy ladder this
--     sim walks must price out to 50,950 (one-time ladder total). If the
--     frozen prices move, this fires BEFORE the results can mislead.
local LEDGER_LADDER_TOTAL = 50950 -- DOUBLOON-LEDGER.md §2 (code-verified there)

--------------------------------------------------------------------------------
-- TRANSCRIBED constants (server services — NOT requirable under Lune).
-- Each carries its source citation; drift there is NOT caught by the shape
-- gate (documented caveat in MONTE-CARLO-LEDGER.md).
--------------------------------------------------------------------------------

-- KrakenService/init.luau:245-259 — kraken chest loot (CombatData carries no
-- kraken loot table; the odds live in the service as named constants).
local KRAKEN_LOOT_DOUBLOON_MIN = 80 -- KrakenService/init.luau:245 (TUNE there)
local KRAKEN_LOOT_DOUBLOON_MAX = 150 -- KrakenService/init.luau:246 (TUNE there)
local KRAKEN_LOOT_ITEM_ROLLS = { -- KrakenService/init.luau:254-259, ordered first-hit
	{ itemId = "pearl", upTo = 0.45 },
	{ itemId = "shell", upTo = 0.8 },
	{ itemId = "petalRelic", upTo = 0.98 },
	{ itemId = "krakenRelic", upTo = 1.0 },
}

-- QuestService/init.luau:159-168 — streak ladder (paid on increment, flat at 8+).
local STREAK_LADDER = { [2] = 25, [3] = 40, [4] = 55, [5] = 75, [6] = 100, [7] = 150 }
local LADDER_FLAT_MIN = 8 -- QuestService/init.luau:167
local LADDER_FLAT_REWARD = 150 -- QuestService/init.luau:168

-- QuestService/init.luau:236-242 — §6.3 island-task one-time payouts.
local CANTEEN_TASK_REWARD = 60 -- :236
local RARE_WOOD_TASK_REWARD = 90 -- :237
local SPIRE_FRUIT_TASK_REWARD = 75 -- :239
local LANTERN_TASK_REWARD = 100 -- :240 (also grants 1× lanternSigil, :1386)
local BEACON_TASK_REWARD = 150 -- :241
local MYSTERY_TASK_REWARD = 200 -- :242

-- Recomputed from the CURRENT tree (the old §4 values were pre-pivot geometry):
-- straight-line studs from DOCK_ZONE_CENTER (-400, 2, 1180;
-- IslandService/init.luau:643) to each island center — desert/jungle/burnt at
-- IslandService/init.luau:601-603, cherry (CherryLagoon 600, 2, -1000) at
-- ArchipelagoBuilder.luau:81 (CherryIsland.luau:85's builder comment agrees).
-- One-way sail studs. TUNE (the §4 travel model is itself playtest-pending).
local ISLAND_DISTANCE = { cherry = 2398, desert = 4829, jungle = 3109, burnt = 6749 }
local ISLAND_ORDER = { "cherry", "desert", "jungle", "burnt" } -- progression order

--------------------------------------------------------------------------------
-- TUNE — sim throughput / behaviour parameters (NOT code values).
-- These are the §4 assumptions the ledger itself labels playtest-pending.
-- Sensitivity re-runs DIGS_PER_VISIT / DIG_CYCLE_SECONDS / DAY_PLAY_MINUTES
-- at ±20%.
--------------------------------------------------------------------------------

local TUNE = {
	SESSION_MINUTES = 30, -- per-band override (20 / 30 / 45)
	DAY_PLAY_MINUTES = 90, -- daily layer spread over ~1.5 h/day (ledger §4)
	DIG_CYCLE_SECONDS = 12, -- 1.5 s hold + roll + walk (ledger §4)
	-- R-3 economy ruling 2026-11-14: 7 digs per 30-min solo visit. Game-side
	-- mapping (C-21): IslandService dig affordances make supply non-binding —
	-- DIGS_PER_NODE = 2 with a 3 s respawn ≈ 1 dig/4 s sustained vs the 12 s
	-- DIG_CYCLE_SECONDS this visit model assumes, so 7 digs/visit is
	-- comfortably deliverable; the marked site adds +1 guaranteed dig/day
	-- (MARKED_SITE_DIGS = 1, daily rotation), not per-visit. DIGS_PER_NODE
	-- stays 2 (P2-2 constraint).
	DIGS_PER_VISIT = 7, -- haul basis (ledger §4, SPEC-M3 §3.1)
	SELL_SECONDS = 14, -- Sell All stop per visit (ledger §4)
	KRAKEN_LEGS_PER_BURNT_VISIT = 2, -- out-leg + home-leg in band water (TUNE)
	ARC_START_DAY = 1001, -- fixed board-roll anchor (determinism; 1001 = 7×143, a window boundary — 1000 landed mid-window; rotation phase itself TUNE)
	-- Island-task completion schedule: the era-day (days since that island's
	-- chart was bought) on which each §6.3 one-time task completes. TUNE.
	TASK_ERA_DAY = {
		canteen = 2, -- desert era
		rareWood = 1, -- jungle era
		spireFruit = 3, -- jungle era (3 gathers)
		lantern = 5, -- jungle era — grants the burnt chart key (QuestService :1386)
		beacon = 1, -- burnt era
		mystery = 4, -- burnt era
	},
}

--------------------------------------------------------------------------------
-- Deterministic RNG — xorshift32, upper 24 bits per draw. Fixed seed; every
-- run derives an independent stream (base seed + runIndex * 7919).
--------------------------------------------------------------------------------

local function makeRng(seed: number): () -> number
	local x = seed % 2147483647
	if x == 0 then
		x = 1
	end
	return function()
		x = bit32.bxor(x, bit32.lshift(x, 13))
		x = bit32.bxor(x, bit32.rshift(x, 17))
		x = bit32.bxor(x, bit32.lshift(x, 5))
		return bit32.rshift(x, 8) / 16777216 -- [0, 1)
	end
end

local function rngRange(rng: () -> number, lo: number, hi: number): number
	return lo + math.floor(rng() * (hi - lo + 1)) -- inclusive integer
end

--------------------------------------------------------------------------------
-- Daily board — replicates QuestService rollBoardForDay (pools sorted,
-- pool[(dayNumber % #pool) + 1] per slot; QuestService :274-304).
--------------------------------------------------------------------------------

local pools = { easy = {}, medium = {}, hard = {} }
for questId, def in ProfileData.DAILY_QUEST_CATALOG do
	local pool = pools[def.slot]
	if pool then
		table.insert(pool, questId)
	end
end
for _, pool in pools do
	table.sort(pool)
end

local function rollBoardForDay(dayNumber: number): { string }
	local board = {}
	for slotIndex, slot in SLOT_ORDER do
		local pool = pools[slot]
		board[slotIndex] = pool[(dayNumber % #pool) + 1]
	end
	return board
end

--------------------------------------------------------------------------------
-- Ladder — the canonical greedy purchase order from DOUBLOON-LEDGER §5's
-- phase structure (A: hull/sails + desert chart; B: jungle-era buys in row
-- order; C: burnt-era buys in row order), every cost read from the frozen
-- tables at load.
--------------------------------------------------------------------------------

-- type LadderItem = { kind: "track"|"chart"|"figurehead", track: string?, tier: number?,
-- 	chartId: string?, variantIndex: number?, cost: number, label: string }
-- (local type aliases are not supported by this Lune build's parser)

local LADDER = {}
local function addTrack(track: string, tier: number)
	local row = trackTierRow(track, tier)
	table.insert(LADDER, {
		kind = "track",
		track = track,
		tier = tier,
		cost = row.cost,
		label = track .. " T" .. tier,
	})
end
local function addChart(chartId: string)
	table.insert(LADDER, {
		kind = "chart",
		chartId = chartId,
		cost = ProfileData.CHART_CATALOG[chartId].cost,
		label = chartId,
	})
end
local function addFigurehead(variantIndex: number)
	table.insert(LADDER, {
		kind = "figurehead",
		variantIndex = variantIndex,
		cost = ProfileData.SHOP_CATALOG.figurehead.variants[variantIndex].cost,
		label = "figurehead:" .. ProfileData.SHOP_CATALOG.figurehead.variants[variantIndex].id,
	})
end

-- Phase A (ledger §5 row A): T2 hull, desert chart, sails T1.
addTrack("boatTier", 2)
addChart("desert_chart")
addTrack("sailsTier", 1)
-- Phase B (ledger §5 row B, row order).
addChart("jungle_chart")
addTrack("boatTier", 3)
addTrack("sailsTier", 2)
addTrack("cannonTier", 1)
addTrack("cannonTier", 2)
addTrack("cannonTier", 3)
addTrack("ramTier", 1)
addTrack("dockTier", 2)
addTrack("crewQuarters", 1)
addTrack("crewLevel", 1)
addTrack("crewQuarters", 2)
addTrack("crewLevel", 2)
addTrack("crewLevel", 3)
addTrack("museumWing", 1)
-- Phase C (ledger §5 row C, row order).
addChart("burnt_chart")
addTrack("boatTier", 4)
addTrack("boatTier", 5)
addTrack("sailsTier", 3)
addTrack("cannonTier", 4)
addTrack("ramTier", 2)
addTrack("dockTier", 3)
addTrack("museumWing", 2)
addTrack("crewQuarters", 3)
addTrack("crewLevel", 4)
addTrack("crewLevel", 5)
addFigurehead(2)
addFigurehead(3)
addFigurehead(4)
addFigurehead(5)

-- ALTERNATE ladder (diagnostic only): the ask's parenthetical gloss
-- "(boat/cannons/sails → charts → the rest)" applied within each §5 phase —
-- boat/cannon/sails (incl. ram) tiers FIRST, then the phase's chart, then the
-- rest. DOUBLOON-LEDGER §5's own rows put the chart first in phases B/C; this
-- cohort quantifies how much that interpretation moves the median.
local LADDER_ALT = {}
local function addTrackAlt(track: string, tier: number)
	local row = trackTierRow(track, tier)
	table.insert(LADDER_ALT, {
		kind = "track",
		track = track,
		tier = tier,
		cost = row.cost,
		label = track .. " T" .. tier,
	})
end
local function addChartAlt(chartId: string)
	table.insert(LADDER_ALT, {
		kind = "chart",
		chartId = chartId,
		cost = ProfileData.CHART_CATALOG[chartId].cost,
		label = chartId,
	})
end
local function addFigureheadAlt(variantIndex: number)
	table.insert(LADDER_ALT, {
		kind = "figurehead",
		variantIndex = variantIndex,
		cost = ProfileData.SHOP_CATALOG.figurehead.variants[variantIndex].cost,
		label = "figurehead:" .. ProfileData.SHOP_CATALOG.figurehead.variants[variantIndex].id,
	})
end
-- Phase A alt: boat/sails, then chart.
addTrackAlt("boatTier", 2)
addTrackAlt("sailsTier", 1)
addChartAlt("desert_chart")
-- Phase B alt: boat/sails/cannons/ram, then chart, then the rest.
addTrackAlt("boatTier", 3)
addTrackAlt("sailsTier", 2)
addTrackAlt("cannonTier", 1)
addTrackAlt("cannonTier", 2)
addTrackAlt("cannonTier", 3)
addTrackAlt("ramTier", 1)
addChartAlt("jungle_chart")
addTrackAlt("dockTier", 2)
addTrackAlt("crewQuarters", 1)
addTrackAlt("crewLevel", 1)
addTrackAlt("crewQuarters", 2)
addTrackAlt("crewLevel", 2)
addTrackAlt("crewLevel", 3)
addTrackAlt("museumWing", 1)
-- Phase C alt: boat/sails/cannons/ram, then chart, then the rest.
addTrackAlt("boatTier", 4)
addTrackAlt("boatTier", 5)
addTrackAlt("sailsTier", 3)
addTrackAlt("cannonTier", 4)
addTrackAlt("ramTier", 2)
addChartAlt("burnt_chart")
addTrackAlt("dockTier", 3)
addTrackAlt("museumWing", 2)
addTrackAlt("crewQuarters", 3)
addTrackAlt("crewLevel", 4)
addTrackAlt("crewLevel", 5)
addFigureheadAlt(2)
addFigureheadAlt(3)
addFigureheadAlt(4)
addFigureheadAlt(5)

local function ladderSum(list): number
	local sum = 0
	for _, item in list do
		sum += item.cost
	end
	return sum
end
if ladderSum(LADDER) ~= LEDGER_LADDER_TOTAL then
	fail("greedy ladder prices out to " .. ladderSum(LADDER) .. ", DOUBLOON-LEDGER §2 says " .. LEDGER_LADDER_TOTAL)
end
if ladderSum(LADDER_ALT) ~= LEDGER_LADDER_TOTAL then
	fail("alt ladder prices out to " .. ladderSum(LADDER_ALT) .. ", DOUBLOON-LEDGER §2 says " .. LEDGER_LADDER_TOTAL)
end

--------------------------------------------------------------------------------
-- Event multipliers for a sim day: the weekly rotation, entry
-- ((week) % 6) + 1 per LAUNCH_EVENTS' documented order (LiveOpsConfig :104).
-- Anchor TUNE: the arc starts on a window boundary.
--------------------------------------------------------------------------------

local function eventForDay(dayIndex: number): (string, number, number)
	local week = math.floor(dayIndex / LiveOpsConfig.EVENT_ROTATION.windowLengthDays)
	local event = LiveOpsConfig.LAUNCH_EVENTS[(week % #LiveOpsConfig.LAUNCH_EVENTS) + 1]
	local saleMult = 1
	local krakenChanceMult = 1
	for _, modifier in event.modifiers do
		if modifier.kind == "saleMultiplier" then
			saleMult = modifier.value
		elseif modifier.kind == "krakenChanceMultiplier" then
			krakenChanceMult = modifier.value
		end
		-- krakenLootTierBump / pirateChanceMultiplier / pirateLootMultiplier:
		-- not modeled (no loot-tier system in the sim; pirate encounters out
		-- of scope — deepKrakenBand is the only roll surface here).
	end
	return event.id :: string, saleMult, krakenChanceMult
end

--------------------------------------------------------------------------------
-- Arc simulation
--------------------------------------------------------------------------------

-- type RunConfig = { label: string, sessionMinutes: number, dayPlayMinutes: number,
-- 	digsPerVisit: number, digCycleSeconds: number, rng: () -> number, ladder: { any } }
-- type ArcResult = { sessions: number, censored: boolean,
-- 	income: { [string]: number }, spend: { [string]: number },
-- 	islandSessions: { [string]: number }, islandSales: { [string]: number } }
-- (local type aliases are not supported by this Lune build's parser)

local function incomeAdd(bucket: { [string]: number }, source: string, amount: number)
	if amount > 0 then
		bucket[source] = (bucket[source] or 0) + amount
	end
end

-- One weighted dig roll against the REAL island table (first hit wins,
-- terminal nil entry = nothing dug). Real PITY rule (IslandService :894-925,
-- KrakenService :1149-1184): pre-roll check — counter >= forcedAt forces the
-- hit; then after EVERY roll, the rolled pity item resets to 0 and every
-- OTHER pity-tracked item in the table +1s (so a miss increments — including
-- a terminal "nothing dug" — and a hit resets). Counters clamped to the
-- registry ceiling exactly like IslandService :922-927 (per item per arc).
local function rollDig(rng: () -> number, island: string, pity: { [string]: number }): string?
	local pityRegistry = ProfileData.PITY_REGISTRY
	local pityIds = {}
	for _, entry in ISLAND_DIG_TABLE[island] do
		if entry.itemId ~= nil and pityRegistry.tracked[entry.itemId] then
			table.insert(pityIds, entry.itemId)
		end
	end
	for _, pityId in pityIds do
		if (pity[pityId] or 0) >= pityRegistry.forcedAt then
			pity[pityId] = 0 -- forced hit resets (IslandService :901-914 + :918-919)
			return pityId
		end
	end
	local r = rng()
	local cumulative = 0
	local rolled: string? = nil
	for _, entry in ISLAND_DIG_TABLE[island] do
		cumulative += entry.weight
		if r < cumulative then
			rolled = entry.itemId
			break
		end
	end
	for _, pityId in pityIds do
		if rolled == pityId then
			pity[pityId] = 0 -- hit resets (IslandService :918-919)
		else
			pity[pityId] = math.clamp((pity[pityId] or 0) + 1, 0, pityRegistry.ceiling) -- miss +1 (IslandService :921-927)
		end
	end
	return rolled
end

local function simulateArc(cfg: RunConfig, arcIndex: number): ArcResult
	local rng = cfg.rng
	local result = {
		sessions = 0,
		censored = false,
		income = {},
		spend = {},
		islandSessions = {},
		islandSales = {},
	}

	-- Player state (mirrors DEFAULT_PROFILE starting shape, sim-scoped).
	local doubloons = ProfileData.DEFAULT_PROFILE.doubloons -- starter grant (25)
	incomeAdd(result.income, "starter", ProfileData.DEFAULT_PROFILE.doubloons)
	local ownedTier = {
		boatTier = 1, -- owned at start (DEFAULT_PROFILE.upgrades)
		sailsTier = 0,
		cannonTier = 0,
		ramTier = 0,
		dockTier = 1, -- owned at start (DEFAULT_PROFILE.upgrades)
		museumWing = 0,
		crewQuarters = 0,
		crewLevel = 0,
	}
	local chartsOwned = {}
	local keyItems = { skeletonMapPiece = 0, lanternSigil = 0 }
	local donated = {} -- museum uniques: once per item, ever
	local pity = {} -- pityCounters (PITY_REGISTRY keys)
	local ladderNext = 1
	local streak = 0
	local tasksDone = {}
	local eraStartDay = {} -- island → sim day its chart was bought (cherry = day 1)

	local sessionSeconds = cfg.sessionMinutes * 60
	local sessionsPerDay = math.max(1, math.floor(cfg.dayPlayMinutes / cfg.sessionMinutes + 0.5))

	local function currentIsland(): string
		local best = "cherry"
		for _, island in ISLAND_ORDER do
			local chartId: string? = nil
			for _, chart in ProfileData.CHART_LADDER do
				if ProfileData.CHART_CATALOG[chart].islandId == island then
					chartId = chart
				end
			end
			if island == "cherry" or (chartId ~= nil and chartsOwned[chartId]) then
				best = island
			end
		end
		return best
	end

	local function effectiveSpeed(): number
		local hull = trackTierRow("boatTier", ownedTier.boatTier).stats.speed
		local bonus = 0
		for _, row in ProfileData.SHOP_CATALOG.sailsTier.tiers do
			if row.tier == ownedTier.sailsTier then
				bonus = row.stats.speedBonusPercent
			end
		end
		return hull * (1 + bonus / 100) -- BoatService applyBoatStats (ledger §4)
	end

	local function tryBuyLadder(dayIndex: number): { string }
		-- STRICT canonical-order greedy: only the FIRST unbought ladder item
		-- (cfg.ladder[ladderNext]) is ever purchasable — the walk never skips
		-- ahead past an unaffordable item (skipping would drain the bank into
		-- cheap later-phase items — figureheads before the jungle chart — and
		-- stretch the low-EV desert era; caught by the one-arc trace). A gated
		-- chart blocks the ladder until its key item drops.
		local boughtLabels = {}
		local progressed = true
		while progressed and ladderNext <= #cfg.ladder do
			progressed = false
			local item = cfg.ladder[ladderNext]
			if doubloons >= item.cost then
				if item.kind == "chart" then
					local gateId = ProfileData.CHART_CATALOG[item.chartId :: string].keyItemId
					if gateId ~= nil and (keyItems[gateId] or 0) < 1 then
						break -- gate item not yet dug/gathered: ladder blocks here
					end
				end
				doubloons -= item.cost
				result.spend.purchase = (result.spend.purchase or 0) + item.cost
				table.insert(boughtLabels, item.label)
				if item.kind == "track" then
					ownedTier[item.track :: string] = item.tier
				elseif item.kind == "chart" then
					chartsOwned[item.chartId :: string] = true
					local gateId = ProfileData.CHART_CATALOG[item.chartId :: string].keyItemId
					if gateId ~= nil then
						keyItems[gateId] = (keyItems[gateId] or 0) - 1 -- consumed (EconomyService :529-532)
					end
					eraStartDay[currentIsland()] = dayIndex
				elseif item.kind == "figurehead" then
					-- cosmetic only; no state the sim reads
				end
				ladderNext += 1
				progressed = true
			end
		end
		return boughtLabels
	end

	-- Day-scoped board-counter accumulators.
	local dayStats = {
		totalDigs = 0,
		successDigs = 0, -- digs that yielded an item (dig_any_five: QuestService :975-976)
		digsByIsland = {},
		successDigsByIsland = {}, -- dig_three_cherry counts successful digs only (QuestService :950, :972-974)
		sailed = 0,
		sold = 0,
		saleEvents = 0,
		donations = 0,
		gathered = {}, -- rareWood / spireFruit / beacon flags set on task days
	}
	local sessionsToday = 0
	local dayIndex = 0

	while result.sessions < SESSION_CAP do
		if sessionsToday == 0 then
			dayIndex += 1
			streak += 1 -- plays daily (TUNE: no missed days)
			dayStats = {
				totalDigs = 0,
				successDigs = 0,
				digsByIsland = {},
				successDigsByIsland = {},
				sailed = 0,
				sold = 0,
				saleEvents = 0,
				donations = 0,
				gathered = {},
			}
		end

		local island = currentIsland()
		local speed = effectiveSpeed()
		local visitSeconds = (2 * ISLAND_DISTANCE[island]) / speed
			+ cfg.digsPerVisit * cfg.digCycleSeconds
			+ TUNE.SELL_SECONDS
		local exactVisits = sessionSeconds / visitSeconds
		local digs = math.floor(exactVisits * cfg.digsPerVisit)
		local saleEvents = math.floor(exactVisits) -- one Sell All per visit
		local sailedStuds = exactVisits * 2 * ISLAND_DISTANCE[island]

		local _, saleMult, krakenChanceMult = eventForDay(TUNE.ARC_START_DAY + dayIndex)

		-- Dig rolls (REAL DIG_WEIGHTS sampling).
		local haulValue = 0
		for _ = 1, digs do
			local itemId = rollDig(rng, island, pity)
			if itemId ~= nil then
				-- Successful dig (yielded an item) — dig_three_cherry /
				-- dig_any_five progress on these only (QuestService :950-951,
				-- :972-976), not on raw attempts.
				dayStats.successDigs += 1
				dayStats.successDigsByIsland[island] = (dayStats.successDigsByIsland[island] or 0) + 1
				local def = ProfileData.TREASURE_CATALOG[itemId]
				if def.questKey then
					keyItems[itemId] = (keyItems[itemId] or 0) + 1
				elseif not donated[itemId] then
					donated[itemId] = true -- first unique: museum at face value
					dayStats.donations += 1
					incomeAdd(result.income, "museumBonus", def.doubloonValue)
				else
					haulValue += def.doubloonValue
				end
			end
		end

		-- Encounter loot: deepKrakenBand ONLY (sim contract). Burnt is the
		-- only island whose waters reach the band (CombatData WATERS:
		-- deepKrakenBandMaxZ = -4500, burnt center Z -5200). The harbor zero
		-- row means no encounter loot anywhere else by construction.
		if island == "burnt" then
			-- KRAKEN_LEGS_PER_BURNT_VISIT is per VISIT: the session runs
			-- floor(exactVisits) visits (the fractional trailing visit digs but
			-- never completes a leg) — previously the 2 legs were rolled once
			-- per SESSION, under-counting band legs by ~exactVisits×.
			for _ = 1, math.floor(exactVisits) * TUNE.KRAKEN_LEGS_PER_BURNT_VISIT do
				local chance = math.min(CombatData.ENCOUNTER_ODDS.deepKrakenBand.kraken * krakenChanceMult, 1)
				if rng() < chance then
					local loot = rngRange(rng, KRAKEN_LOOT_DOUBLOON_MIN, KRAKEN_LOOT_DOUBLOON_MAX)
					incomeAdd(result.income, "krakenLoot", loot)
					doubloons += loot
					-- krakenRelic pity (KrakenService :1149-1184, identical rule
					-- to the dig tables): pre-roll forced check at forcedAt,
					-- rolled relic resets, every other loot roll +1s the counter.
					local relicItem: string? = nil
					if (pity.krakenRelic or 0) >= ProfileData.PITY_REGISTRY.forcedAt then
						relicItem = "krakenRelic" -- forced hit (KrakenService :1152-1155)
						pity.krakenRelic = 0
					else
						local r = rng()
						for _, roll in KRAKEN_LOOT_ITEM_ROLLS do
							if r < roll.upTo then
								relicItem = roll.itemId
								break
							end
						end
						if relicItem == "krakenRelic" then
							pity.krakenRelic = 0 -- hit resets (KrakenService :1179-1180)
						else
							pity.krakenRelic = (pity.krakenRelic or 0) + 1 -- miss +1 (KrakenService :1177-1183)
						end
					end
					if relicItem ~= nil then
						local def = ProfileData.TREASURE_CATALOG[relicItem]
						if def ~= nil and def.doubloonValue > 0 then
							if not donated[relicItem] then
								donated[relicItem] = true
								dayStats.donations += 1
								incomeAdd(result.income, "museumBonus", def.doubloonValue)
							else
								haulValue += def.doubloonValue
							end
						end
					end
				end
			end
		end

		-- Sell All at visit end: haul × event saleMultiplier (festival ×1.25
		-- seam, TradeService :172-173). Robux booster excluded (see header).
		local sold = math.floor(haulValue * saleMult)
		incomeAdd(result.income, "sell", sold)
		doubloons += sold
		result.islandSessions[island] = (result.islandSessions[island] or 0) + 1
		result.islandSales[island] = (result.islandSales[island] or 0) + sold

		-- Accumulate the day's board counters.
		dayStats.totalDigs += digs
		dayStats.digsByIsland[island] = (dayStats.digsByIsland[island] or 0) + digs
		dayStats.sailed += sailedStuds
		dayStats.sold += sold
		dayStats.saleEvents += saleEvents

		result.sessions += 1
		sessionsToday += 1

		-- Greedy purchases at every session end.
		local boughtLabels = tryBuyLadder(dayIndex)

		if cfg.trace and arcIndex == 1 and result.sessions <= 45 then
			print(
				string.format(
					"[trace] s%02d day %d %-7s digs %2d sold %5d bank %6d key{skel %d lant %d} bought: %s",
					result.sessions,
					dayIndex,
					island,
					digs,
					sold,
					doubloons,
					keyItems.skeletonMapPiece or 0,
					keyItems.lanternSigil or 0,
					#boughtLabels > 0 and table.concat(boughtLabels, ", ") or "-"
				)
			)
		end

		if ladderNext > #cfg.ladder then
			return result -- ladder complete
		end

		-- Day boundary: the daily layer lands once per day.
		if sessionsToday >= sessionsPerDay then
			local board = rollBoardForDay(TUNE.ARC_START_DAY + dayIndex)

			-- §6.3 island tasks (TUNE schedule, era-relative days).
			local desertEraDay = dayIndex - (eraStartDay.desert or math.huge)
			local jungleEraDay = dayIndex - (eraStartDay.jungle or math.huge)
			local burntEraDay = dayIndex - (eraStartDay.burnt or math.huge)
			local function completeTask(taskId: string, reward: number, extraSigil: boolean?)
				if not tasksDone[taskId] then
					tasksDone[taskId] = true
					incomeAdd(result.income, "quest", reward)
					doubloons += reward
					if extraSigil then
						keyItems.lanternSigil = (keyItems.lanternSigil or 0) + 1
					end
					if taskId == "rareWood" then
						dayStats.gathered.rareWood = true
					elseif taskId == "spireFruit" then
						dayStats.gathered.spireFruit = true
					elseif taskId == "beacon" then
						dayStats.gathered.beacon = true
					end
				end
			end
			if desertEraDay >= TUNE.TASK_ERA_DAY.canteen then
				completeTask("canteen", CANTEEN_TASK_REWARD)
			end
			if jungleEraDay >= TUNE.TASK_ERA_DAY.rareWood then
				completeTask("rareWood", RARE_WOOD_TASK_REWARD)
			end
			if jungleEraDay >= TUNE.TASK_ERA_DAY.spireFruit then
				completeTask("spireFruit", SPIRE_FRUIT_TASK_REWARD)
			end
			if jungleEraDay >= TUNE.TASK_ERA_DAY.lantern then
				completeTask("lantern", LANTERN_TASK_REWARD, true)
			end
			if burntEraDay >= TUNE.TASK_ERA_DAY.beacon then
				completeTask("beacon", BEACON_TASK_REWARD)
			end
			if burntEraDay >= TUNE.TASK_ERA_DAY.mystery then
				completeTask("mystery", MYSTERY_TASK_REWARD)
			end

			-- Board counters → completion (only the 3 rolled ids progress/pay).
			-- dig_three_cherry / dig_any_five count SUCCESSFUL digs
			-- (QuestService :950-951, :972-976); desert_wreck_* still counts
			-- raw attempts ("2 digs", not "2 successful digs" — :951-952,
			-- :978-980), so it reads digsByIsland (attempts).
			for _, questId in board do
				local done = false
				if questId == "dig_three_cherry" then
					done = (dayStats.successDigsByIsland.cherry or 0) >= 3
				elseif questId == "dig_any_five" then
					done = dayStats.successDigs >= 5
				elseif questId == "desert_wreck_two" then
					done = (dayStats.digsByIsland.desert or 0) >= 2
				elseif questId == "desert_wreck_five" then
					done = (dayStats.digsByIsland.desert or 0) >= 5
				elseif questId == "three_sales" then
					done = dayStats.saleEvents >= 3
				elseif questId == "sell_hundred" then
					done = dayStats.sold >= 100
				elseif questId == "sail_two_k" then
					done = dayStats.sailed >= 2000
				elseif questId == "sail_five_k" then
					done = dayStats.sailed >= 5000
				elseif questId == "donate_artifact" then
					done = dayStats.donations >= 1
				elseif questId == "donate_two_artifacts" then
					done = dayStats.donations >= 2
				elseif questId == "jungle_wood" then
					done = dayStats.gathered.rareWood == true
				elseif questId == "jungle_fruit" then
					done = dayStats.gathered.spireFruit == true
				elseif questId == "light_beacon" then
					done = dayStats.gathered.beacon == true
				end
				-- two_island_dig / three_island_dig: the sim digs ONE island per
				-- day → never complete (conservative; caveat in doc).
				-- win_ambush / ambush_two_wins: pirate encounters out of scope
				-- (kraken-band-only loot) → never complete.
				-- deliver_petal_box: progress-inert in shipped code
				-- (DOUBLOON-LEDGER §7).
				if done then
					local reward = ProfileData.DAILY_QUEST_CATALOG[questId].reward
					incomeAdd(result.income, "quest", reward)
					doubloons += reward
				end
			end

			-- Streak ladder (QuestService ladderRewardFor :366-371).
			local streakReward: number? = nil
			if streak >= LADDER_FLAT_MIN then
				streakReward = LADDER_FLAT_REWARD
			else
				streakReward = STREAK_LADDER[streak]
			end
			if streakReward ~= nil then
				incomeAdd(result.income, "streak", streakReward)
				doubloons += streakReward
			end

			-- Day wages (EconomyService :598-648; rates DAY_WAGES; roster
			-- composition from the owned crewLevel tier's stats).
			if ownedTier.crewLevel >= 1 then
				local crewRow = trackTierRow("crewLevel", ownedTier.crewLevel)
				local wage = crewRow.stats.patchers * ProfileData.DAY_WAGES.patcher
					+ crewRow.stats.gunners * ProfileData.DAY_WAGES.gunner
				if wage > 0 then
					result.spend.wage = (result.spend.wage or 0) + wage
					doubloons -= wage
				end
			end

			sessionsToday = 0
		end
	end

	result.censored = true
	return result
end

--------------------------------------------------------------------------------
-- Run + report
--------------------------------------------------------------------------------

local function runCohort(label: string, overrides: { [string]: any }?, runIndex: number)
	local cfg = {
		label = label,
		sessionMinutes = TUNE.SESSION_MINUTES,
		dayPlayMinutes = TUNE.DAY_PLAY_MINUTES,
		digsPerVisit = TUNE.DIGS_PER_VISIT,
		digCycleSeconds = TUNE.DIG_CYCLE_SECONDS,
		ladder = LADDER, -- primary: DOUBLOON-LEDGER §5 phase-row order
		trace = false,
		rng = makeRng(SEED + runIndex * 7919),
	}
	if overrides then
		for key, value in overrides do
			cfg[key] = value
		end
	end
	if cfg.debug then
		print(
			string.format(
				"[debug] cohort '%s': ladder[1..3] = %s, %s, %s",
				cfg.label,
				cfg.ladder[1].label,
				cfg.ladder[2].label,
				cfg.ladder[3].label
			)
		)
	end

	local results: { ArcResult } = {}
	for arcIndex = 1, ARCS do
		table.insert(results, simulateArc(cfg, arcIndex))
	end
	return results
end

local function percentile(sorted: { number }, p: number): number
	local index = math.floor(p / 100 * (#sorted - 1) + 0.5) + 1
	if index < 1 then
		index = 1
	end
	if index > #sorted then
		index = #sorted
	end
	return sorted[index]
end

local SOURCE_ORDER = { "sell", "quest", "streak", "museumBonus", "krakenLoot", "starter" }
local SOURCE_LABEL = {
	sell = "sell (dig hauls, festival-scaled)",
	quest = "quest (daily board + §6.3 island tasks)",
	streak = "streak (daily login ladder)",
	museumBonus = "museumBonus (first-unique donations)",
	krakenLoot = "krakenLoot (deep-band chest)",
	starter = "starter (one-time grant)",
}

local function reportBand(label: string, bandMinutes: number, results: { ArcResult }, compareSessions: number?)
	local sessions = {}
	local censored = 0
	local inWindow = 0
	local incomeTotals = {}
	local spendTotals = {}
	local totalIncome = 0
	local totalHours = 0
	for _, arc in results do
		table.insert(sessions, arc.sessions)
		if arc.censored then
			censored += 1
		end
		if arc.sessions >= 33 and arc.sessions <= 50 then
			inWindow += 1
		end
		local arcIncome = 0
		for _, source in SOURCE_ORDER do
			local amount = arc.income[source] or 0
			incomeTotals[source] = (incomeTotals[source] or 0) + amount
			arcIncome += amount
		end
		totalIncome += arcIncome
		totalHours += arc.sessions * bandMinutes / 60 -- band's OWN session length (runCohort runs band-length sessions, not TUNE.SESSION_MINUTES)
		for sink, amount in arc.spend do
			spendTotals[sink] = (spendTotals[sink] or 0) + amount
		end
	end
	table.sort(sessions)

	local p10 = percentile(sessions, 10)
	local p50 = percentile(sessions, 50)
	local p90 = percentile(sessions, 90)
	local mean = 0
	for _, s in sessions do
		mean += s
	end
	mean = mean / #sessions

	print(string.rep("=", 78))
	print("BAND: " .. label)
	print(string.rep("-", 78))
	print(
		string.format(
			"sessions-to-ladder-completion  p10 = %d   median = %d   p90 = %d   (mean %.1f)",
			p10,
			p50,
			p90,
			mean
		)
	)
	print(
		string.format(
			"arcs inside the 33-50 contract window: %d / %d  (%.1f%%)   censored >%d: %d",
			inWindow,
			#results,
			100 * inWindow / #results,
			SESSION_CAP,
			censored
		)
	)
	if compareSessions ~= nil then
		print(string.format("DOUBLOON-LEDGER §5 point estimate for this band: ~%d sessions", compareSessions))
	end
	print("")
	print(string.format("%-44s %10s %8s", "income source", "dbls/hour", "share"))
	for _, source in SOURCE_ORDER do
		local perHour = (incomeTotals[source] or 0) / totalHours
		print(
			string.format(
				"%-44s %10.1f %7.1f%%",
				SOURCE_LABEL[source],
				perHour,
				100 * (incomeTotals[source] or 0) / totalIncome
			)
		)
	end
	print(string.format("%-44s %10.1f %7.1f%%", "TOTAL income", totalIncome / totalHours, 100))
	print("")
	print(string.format("%-44s %10s %8s", "spend sink", "dbls/hour", "share"))
	for _, sink in { "purchase", "wage" } do
		print(
			string.format(
				"%-44s %10.1f %7.1f%%",
				sink,
				(spendTotals[sink] or 0) / totalHours,
				100 * (spendTotals[sink] or 0) / totalIncome
			)
		)
	end
	print(string.rep("=", 78))
	print("")

	-- Arc-structure census: mean sessions dug per island + mean sales there
	-- (shows where the arc's time actually goes).
	local islandSessionsMean = {}
	local islandSalesMean = {}
	for _, island in ISLAND_ORDER do
		local sTotal, vTotal = 0, 0
		for _, arc in results do
			sTotal += arc.islandSessions[island] or 0
			vTotal += arc.islandSales[island] or 0
		end
		islandSessionsMean[island] = sTotal / #results
		islandSalesMean[island] = vTotal / #results
	end
	print(string.format("  %-10s %18s %12s", "island", "sessions dug", "sales dbls"))
	for _, island in ISLAND_ORDER do
		print(string.format("  %-10s %18.1f %12.0f", island, islandSessionsMean[island], islandSalesMean[island]))
	end
	print(string.rep("=", 78))
	print("")

	return { p10 = p10, p50 = p50, p90 = p90, mean = mean, inWindowPct = 100 * inWindow / #results }
end

--------------------------------------------------------------------------------
-- Main: 3 bands + sensitivity (30-min band, 3 parameters × ±20%)
--------------------------------------------------------------------------------

print("LedgerSim — Kraken Seas Monte Carlo doubloon ladder")
print(string.format("SEED = %d (fixed; xorshift32 streams per run: seed + runIndex*7919)", SEED))
print(
	string.format(
		"arcs per run = %d · session cap = %d · ladder total = %d dbls",
		ARCS,
		SESSION_CAP,
		ladderSum(LADDER)
	)
)
print("")

local bands = {
	{ minutes = 20, ledgerEstimate = 75, runIndex = 1 },
	{ minutes = 30, ledgerEstimate = 44, runIndex = 2 },
	{ minutes = 45, ledgerEstimate = 32, runIndex = 3 },
}

local bandResults = {}
for _, band in bands do
	local results =
		runCohort(band.minutes .. "-min sessions", { sessionMinutes = band.minutes, trace = false }, band.runIndex)
	bandResults[band.minutes] = reportBand(band.minutes .. "-min sessions", band.minutes, results, band.ledgerEstimate)
end

-- Verdicts vs the 33-50 contract window (rule stated in MONTE-CARLO-LEDGER.md).
local function verdict(band: { p10: number, p50: number, p90: number }): string
	if band.p10 >= 33 and band.p90 <= 50 then
		return "CONFIRMS (entire p10-p90 inside the window)"
	elseif band.p50 > 50 then
		return "FAILS (median past the 50-session ceiling)"
	elseif band.p50 < 33 then
		return "OVERRUNS-EARLY (median below the 33-session floor)"
	else
		return "CLOSES-MARGINALLY (median inside, tail crosses a window edge)"
	end
end

print("VERDICTS vs the 33-50 contract window (SPEC-M3 :165):")
for _, band in bands do
	print(
		string.format(
			"  %2d-min: %s  (p10 %d / median %d / p90 %d, %.1f%% of arcs in-window)",
			band.minutes,
			verdict(bandResults[band.minutes]),
			bandResults[band.minutes].p10,
			bandResults[band.minutes].p50,
			bandResults[band.minutes].p90,
			bandResults[band.minutes].inWindowPct
		)
	)
end
print("")

--------------------------------------------------------------------------------
-- Sensitivity — 30-min band, 3 candidate parameters × ±20%, ranked by how far
-- they move the median. Top-2 reported with their ±20% numbers.
--------------------------------------------------------------------------------

local SENS_PARAMS = {
	{ key = "digsPerVisit", display = "DIGS_PER_VISIT (7)", scale = TUNE.DIGS_PER_VISIT },
	{ key = "digCycleSeconds", display = "DIG_CYCLE_SECONDS (12)", scale = TUNE.DIG_CYCLE_SECONDS },
	{ key = "dayPlayMinutes", display = "DAY_PLAY_MINUTES (90)", scale = TUNE.DAY_PLAY_MINUTES },
}

print(string.rep("=", 78))
print("SENSITIVITY — 30-min band median sessions, each parameter at ±20%")
print(string.rep("-", 78))

local baseMedian = bandResults[30].p50
local rankings = {}
for paramIndex, param in SENS_PARAMS do
	local deltas = {}
	for _, direction in { -0.2, 0.2 } do
		local value = param.scale * (1 + direction)
		local results = runCohort(
			"30-min · " .. param.display .. " × " .. tostring(1 + direction),
			{ sessionMinutes = 30, [param.key] = value },
			100 + paramIndex * 10 + (direction < 0 and 1 or 2)
		)
		local sessions = {}
		for _, arc in results do
			table.insert(sessions, arc.sessions)
		end
		table.sort(sessions)
		local median = percentile(sessions, 50)
		local p10 = percentile(sessions, 10)
		local p90 = percentile(sessions, 90)
		table.insert(deltas, {
			direction = direction,
			value = value,
			median = median,
			p10 = p10,
			p90 = p90,
			delta = median - baseMedian,
		})
	end
	local absDelta = math.max(math.abs(deltas[1].delta), math.abs(deltas[2].delta))
	table.insert(rankings, {
		display = param.display,
		low = deltas[1],
		high = deltas[2],
		absDelta = absDelta,
	})
	print(
		string.format(
			"%-26s  −20%% → p10 %2d / med %2d / p90 %2d (Δmed %+d)   +20%% → p10 %2d / med %2d / p90 %2d (Δmed %+d)",
			param.display,
			deltas[1].p10,
			deltas[1].median,
			deltas[1].p90,
			deltas[1].delta,
			deltas[2].p10,
			deltas[2].median,
			deltas[2].p90,
			deltas[2].delta
		)
	)
end

table.sort(rankings, function(a, b)
	return a.absDelta > b.absDelta
end)

print("")
print("RANKED by |Δmedian| (base 30-min median = " .. baseMedian .. "):")
for rank, entry in rankings do
	print(string.format("  %d. %-26s max |Δmedian| = %d sessions", rank, entry.display, entry.absDelta))
end
print("")
print("TOP-2 most-moving parameters (±20% detail):")
for rank = 1, 2 do
	local entry = rankings[rank]
	print(
		string.format(
			"  %d. %s: −20%% median %d, +20%% median %d (base %d)",
			rank,
			entry.display,
			entry.low.median,
			entry.high.median,
			baseMedian
		)
	)
end
print("")
print("Done. Deterministic run — re-running with the same seed and tables reproduces every number above.")

--------------------------------------------------------------------------------
-- Diagnostic: ladder-order interpretation (30-min band). Primary = §5 row
-- order (chart first in phases B/C). Alt = the ask's parenthetical gloss
-- (boat/cannons/sails → chart → rest within each phase).
--------------------------------------------------------------------------------

local altResults =
	runCohort("30-min · alt ladder order", { sessionMinutes = 30, ladder = LADDER_ALT, debug = true }, 900)
local altSessions = {}
local altMean = 0
for _, arc in altResults do
	table.insert(altSessions, arc.sessions)
	altMean += arc.sessions
end
altMean = altMean / #altSessions
table.sort(altSessions)
print(string.rep("=", 78))
print("DIAGNOSTIC — ladder-order interpretation, 30-min band")
print(
	string.format(
		"  primary (§5 row order):          p10 %d / median %d / p90 %d  (mean %.2f)",
		bandResults[30].p10,
		bandResults[30].p50,
		bandResults[30].p90,
		bandResults[30].mean
	)
)
print(
	string.format(
		"  alt (boat/sails/cannons first):  p10 %d / median %d / p90 %d  (mean %.2f)",
		percentile(altSessions, 10),
		percentile(altSessions, 50),
		percentile(altSessions, 90),
		altMean
	)
)
print(string.rep("=", 78))
