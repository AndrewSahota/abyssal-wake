--!strict
-- QuestService - the M3 daily layer: deterministic quest board, progress
-- counters, auto-granted rewards, forgiving streaks, free marked map
-- (SPEC-M3 §9; §9.1 anti-urgency frame governs every choice here).
--
-- Owns (§11.1): the daily roll, progress counters, streak & repair, free map.
-- Emits (§14.1/§14.2): QuestCompleted, DailyQuestsGenerated, StreakRepaired,
-- and Day2Return on ≥1-day-gap joins (task-assigned to this flow; §14.1's
-- named owner is ProfileService, which does not emit it — flagged deviation).
--
-- ZERO CLIENT AUTHORITY (§9.2 step 4, PROTOCOL §5.1): progress arrives ONLY
-- through the server-only notify* API below, which the integrator wires from
-- the owning services (IslandService digs/tasks, TradeService sells,
-- BoatService odometer, CombatService ambush wins, MuseumService donations).
-- The client never reports progress and there is no claim button: rewards are
-- auto-granted (§9.2 step 5, §4.2 zero fake UI).
--
-- TRIGGER MODEL — "first profile-touch of a UTC day" (§9.2 step 1, §9.5
-- step 1): ensureDailyState() runs on join-load (polled after ProfileService's
-- load) and at the top of every notify*/repair entry point; it fires the daily
-- trigger exactly once per player-UTC-day (guard: daily.boardDay ~= today).
-- The frozen port updateStreak (ProfileService, CONTRACT §3.3) runs BEFORE any
-- service can read the profile, so the trigger has two branches:
--   * JOIN branch (lastActiveDay == today): the port already applied today's
--     increment (gap 1) or provisional reset (gap ≥ 2 / brand-new). The true
--     gap is reconstructed as today - daily.boardDay (boardDay tracks the last
--     daily-layer day == the pre-port lastActiveDay), and the pre-port streak
--     is read from the LAST-KNOWN-STREAK SHADOW: streakRepair.previousStreak
--     is maintained by this service at every trigger/repair, so the §9.4
--     grace continuation (restore previousStreak + 1) and the repair offer
--     (§9.4 step 4) survive the port's reset. The only semantic stretch is
--     that previousStreak also holds a non-offer value on ordinary days —
--     sanitize keeps it a number ≥ 0 and no other reader exists.
--   * ROLLOVER branch (lastActiveDay ~= today: a session crossed UTC
--     midnight): the port has not run today, so §9.4 steps 2-7 run verbatim
--     on live values (gap = today - lastActiveDay; the break case stamps
--     streakDays = 1 provisionally itself).
-- §9.4 step 6 (gap 0) falls out naturally: a same-day rejoin has
-- boardDay == today and never triggers.
--
-- DEPENDENCIES (hard): the M3 data foundation's ProfileData v2 —
-- DAILY_QUEST_CATALOG / CHART_CATALOG / CHART_LADDER / ISLAND_IDS /
-- DOUBLOON_SOURCES and the daily/streakRepair/streakGraceLastDay profile
-- fields (§2.2/§2.5). If they are missing the daily layer disables itself
-- with a boot warn (fail-silent posture, §5.1) instead of killing the server.
--
-- ISLAND-SERVICE MARKED-SITE SEAM (§9.5, the World builder's documented
-- spawn/despawn API), late-bound to avoid any require-order cycle:
--   IslandService.spawnMarkedSite(islandId: string, day: number): boolean
--       — builds siteId "marked_<day>" (KEEP STABLE, §9.5 step 2) internally,
--         self-despawns the previous pad (one pad per day, no stacking,
--         §9.5 step 4), and owns the always-yields re-normalized roll
--         (§9.5 step 3) + the freeMapUsed flip (§2.2). False = fail silent.
--   IslandService.despawnMarkedSite() — spawn-time expiry covers our flow;
--         this service never needs to call it.
-- Missing seam: warn-once and degrade; the integrator aligns per the builder
-- summaries.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))
-- M5 booster multiplier (SPEC-M4-M5-LiveOps §8.3.1): the frozen catalog owns
-- the constant — no multiplier is invented here (CONTRACT §3.2 policy).
local ProductCatalog = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProductCatalog"))

--------------------------------------------------------------------------------
-- Remotes (created ONLY by main.server.lua at boot — CONTRACT §4). DoubloonDelta
-- is an M1 core remote; RepairStreak is the §11.2 M3 remote the integrator
-- appends to REMOTE_NAMES — bounded wait + warn-and-degrade (KrakenService
-- idiom) so a wiring gap disables repair instead of hanging the boot.
--------------------------------------------------------------------------------

local REMOTE_WAIT_TIMEOUT = 30

local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local doubloonDeltaRemote = remotesFolder:WaitForChild("DoubloonDelta") :: RemoteEvent
local repairStreakRemote = remotesFolder:WaitForChild("RepairStreak", REMOTE_WAIT_TIMEOUT) :: RemoteEvent?

if repairStreakRemote == nil then
	warn(
		"[QuestService] RepairStreak missing after "
			.. REMOTE_WAIT_TIMEOUT
			.. "s — streak repair is disabled (is the §11.2 remote in main.server.lua's REMOTE_NAMES?)"
	)
end

--------------------------------------------------------------------------------
-- Types (local mirrors of the foundation's frozen shapes — §2.2/§2.5)
--------------------------------------------------------------------------------

type QuestSlot = "easy" | "medium" | "hard"

type QuestDef = {
	slot: QuestSlot,
	objective: string,
	reward: number, -- doubloons, TUNE AT PLAYTEST (§9.3)
	source: string, -- server hook descriptor, verbatim from the §9.2 table
}

type ChartDef = {
	islandId: string,
	cost: number,
	keyItemId: string?,
	keyItemCount: number,
}

type DoubloonSourceDef = {
	id: string,
	kind: string, -- "add" | "spend" (§11.3)
	owner: string,
	addedIn: string,
}

--------------------------------------------------------------------------------
-- Frozen catalogs (§2.5: consumers invent no odds, no prices — read verbatim)
--------------------------------------------------------------------------------

local DAILY_QUEST_CATALOG = ProfileData.DAILY_QUEST_CATALOG :: { [string]: QuestDef }
local CHART_CATALOG = ProfileData.CHART_CATALOG :: { [string]: ChartDef }
local ISLAND_IDS = ProfileData.ISLAND_IDS :: { [string]: true }

-- The canonical §11.3 union: source ids come from here, never raw strings.
local DOUBLOON_SOURCES = ProfileData.DOUBLOON_SOURCES :: { [string]: DoubloonSourceDef }

-- Catalog cast mirrors TradeService/KrakenService: TREASURE_CATALOG is
-- string-keyed at runtime but sealed in types, so cast once for strict indexing.
local TREASURE_CATALOG = ProfileData.TREASURE_CATALOG :: { [string]: ProfileData.TreasureDef }

-- Foundation readiness: every constant this service cannot run without.
local catalogsReady = DAILY_QUEST_CATALOG ~= nil
	and CHART_CATALOG ~= nil
	and ISLAND_IDS ~= nil
	and DOUBLOON_SOURCES ~= nil
	and ProfileData.CHART_LADDER ~= nil
if not catalogsReady then
	warn(
		"[QuestService] ProfileData v2 catalogs missing "
			.. "(DAILY_QUEST_CATALOG / CHART_CATALOG / CHART_LADDER / ISLAND_IDS / DOUBLOON_SOURCES) "
			.. "— the daily layer is disabled (is the M3 foundation landed?)"
	)
end

--------------------------------------------------------------------------------
-- Tunables
--------------------------------------------------------------------------------

-- UTC day boundary: the REAL day, same convention as lastActiveDay (§9.1;
-- ProfileData/init.luau lastActiveDay comment).
local function utcDay(): number
	return math.floor(os.time() / 86400)
end

-- Streak ladder (§9.4): paid on increment. 8+ is 150 flat (caps inflation,
-- §3.3). TUNE HERE AT PLAYTEST.
local STREAK_LADDER: { [number]: number } = {
	[2] = 25,
	[3] = 40,
	[4] = 55,
	[5] = 75,
	[6] = 100,
	[7] = 150,
}
local LADDER_FLAT_MIN = 8 -- new streakDays ≥ this pays the flat reward
local LADDER_FLAT_REWARD = 150 -- TUNE HERE AT PLAYTEST

-- Streak repair curve (§9.4 step 5, OQ-3 locked default):
-- min(300, max(50, 25 × previousStreak)). TUNE HERE AT PLAYTEST.
local REPAIR_COST_MAX = 300
local REPAIR_COST_MIN = 50
local REPAIR_COST_PER_STREAK_DAY = 25

-- Grace: one free miss per 7 days (§9.4 step 3 — "more than 7 days ago (or 0)").
local GRACE_WINDOW_DAYS = 7 -- TUNE HERE AT PLAYTEST

-- §9.2 quest completion targets — the numeric form of the catalog's objective
-- column (DAILY_QUEST_CATALOG carries descriptors only; these are pinned to
-- §9.2's objectives, not invented). Unknown ids are dropped silently (§9.2
-- step 6), so a catalog change never reads a stale target.
local QUEST_TARGETS: { [string]: number } = {
	dig_three_cherry = 3, -- "3 successful digs on Cherry Blossom"
	sell_hundred = 100, -- "sell ≥ 100 doubloons of loot in a day"
	sail_two_k = 2000, -- "sail ≥ 2,000 studs"
	deliver_petal_box = 1, -- "Cherry fetch task (PLAN §3 island 1)"
	desert_wreck_two = 2, -- "2 digs in the Desert wreck"
	win_ambush = 1, -- "win 1 pirate ambush"
	donate_artifact = 1, -- "donate 1 artifact"
	jungle_wood = 1, -- "gather 1× rareWood"
	light_beacon = 1, -- "install 1× beaconLens"
	three_island_dig = 3, -- "dig on 3 different islands in a day"
	-- DUAL-PC-MASTER-PLAN Phase 2 (quest-pool 12+): the widened pool's
	-- targets. Every one of these rides an EXISTING notify* hook below — no
	-- new server hook, no new remote, no other service touched.
	dig_any_five = 5, -- "5 successful digs anywhere"
	two_island_dig = 2, -- "dig on 2 different islands in a day (2nd island needs a chart)"
	three_sales = 3, -- "complete 3 sales at the VendorStand" (one per validated notifySold call)
	sail_five_k = 5000, -- "sail ≥ 5,000 studs"
	sell_five_hundred = 500, -- "sell ≥ 500 doubloons of loot in a day"
	donate_two_artifacts = 2, -- "donate 2 artifacts"
	ambush_two_wins = 2, -- "win 2 pirate ambushes"
	jungle_fruit = 3, -- "gather 3× spireFruit"
	desert_wreck_five = 5, -- "5 digs in the Desert wreck"
}

-- Hook input sanity caps (server-side defense against a wired-up bug flooding
-- a counter; legit play never approaches these). TUNE HERE AT PLAYTEST.
local MAX_SOLD_PER_CALL = 1000000
local MAX_SAILED_PER_CALL = 20000

-- Desert wreck siteIds are desert_wreck_a..d (§6.2 / DIG_WEIGHTS keys); the
-- wreck quest counts digs by this siteId prefix (§9.2 "2 digs in the Desert
-- wreck"). KEEP STABLE with the World builder's site naming.
local DESERT_WRECK_SITE_PREFIX = "desert_wreck"

-- three_island_dig's day-scoped distinct-island set lives in questFlags
-- (CONTRACT §1 set semantics, the CherryBlossomDug pattern) under this prefix;
-- the daily trigger clears exactly these keys on reset. KEEP STABLE.
local DIG_ISLAND_FLAG_PREFIX = "DailyDigIsland_"

--------------------------------------------------------------------------------
-- §6.3 island-task "quest" payouts — the reward-path column of §6.3's task
-- table. §11.3 names THIS service the "quest" source owner, and IslandService's
-- hook headers (:1954-1956/:2029-2030/:2088-2089/:346-349) hand every payout
-- off to here off the persisted questFlags. Amounts are the spec's pinned
-- values (never invented, §2.5) — TUNE HERE AT PLAYTEST. Each payout is
-- one-time per player: the lantern/beacon solves and the canteen set are
-- IslandService's exported FLAG_* contract (read via getIslandService), the
-- gather/mystery markers are QuestService-owned flags below (sanitize keeps
-- any questFlags key set to true, ProfileService :333-348).
--------------------------------------------------------------------------------

local CANTEEN_TASK_TARGET = 3 -- §6.3 "3 oasis canteens" (IslandService's DesertCanteen1..3 set)
local CANTEEN_TASK_REWARD = 60 -- §6.3 "find water" payout -- TUNE HERE AT PLAYTEST
local RARE_WOOD_TASK_REWARD = 90 -- §6.3 Jungle gather "1× rareWood" payout -- TUNE HERE AT PLAYTEST
local SPIRE_FRUIT_TASK_TARGET = 3 -- §6.3 Jungle gather "3× spireFruit"
local SPIRE_FRUIT_TASK_REWARD = 75 -- §6.3 payout -- TUNE HERE AT PLAYTEST
local LANTERN_TASK_REWARD = 100 -- §6.3 lantern-puzzle payout -- TUNE HERE AT PLAYTEST
local BEACON_TASK_REWARD = 150 -- §6.3 relight-the-beacons payout -- TUNE HERE AT PLAYTEST
local MYSTERY_TASK_REWARD = 200 -- §6.3 one-time mystery-dig payout -- TUNE HERE AT PLAYTEST

-- QuestService-owned one-time payout markers (never cleared; distinct from the
-- daily layer's DailyDigIsland_ set, which the trigger resets). KEEP STABLE
-- once a profile has shipped with them.
local FLAG_DESERT_WATER_FOUND = "DesertWaterFound" -- canteen ×3 complete
local FLAG_JUNGLE_WOOD_GATHERED = "JungleRareWoodTask" -- rareWood gather task paid
local FLAG_JUNGLE_FRUIT_GATHERED = "JungleSpireFruitTask" -- spireFruit ×3 gather task paid
local FLAG_BURNT_MYSTERY_DUG = "BurntMysteryDug" -- mystery dig narrative beat done

-- Marked-site siteId "marked_<day>" (§9.5 step 2, KEEP STABLE) is built by
-- the World builder's spawnMarkedSite internally — this service passes the
-- UTC day number only.

-- M1 island: always unlocked, the free map's host when no chart is owned
-- (§9.5 step 1 "highest-tier island the player has unlocked"; ISLAND_IDS base).
local DEFAULT_FREE_MAP_ISLAND = "cherry_blossom"

-- Profile load wait: ProfileService kicks at 60 s; poll a little past that and
-- give up quietly (the kick already handled the failure).
local PROFILE_LOAD_POLL_SECONDS = 0.25
local PROFILE_LOAD_WAIT_SECONDS = 70

--------------------------------------------------------------------------------
-- Rotation (§9.2 steps 1-3): slot A from the easy pool, B from medium, C from
-- hard, selected by dayNumber % poolSize per slot. The catalog is a string-
-- keyed dict, so each pool is SORTED to pin the roll order — same day = same
-- board on every server and every rejoin (§9.2 step 2 determinism, §5.1).
--------------------------------------------------------------------------------

local SLOT_ORDER: { QuestSlot } = { "easy", "medium", "hard" } -- §9.2: A/B/C slots

local pools: { [QuestSlot]: { string } } = {
	easy = {},
	medium = {},
	hard = {},
}
for questId, def in DAILY_QUEST_CATALOG do
	local pool = pools[def.slot] -- unknown slot values miss and drop (§9.2 step 6 posture)
	if pool ~= nil then
		table.insert(pool, questId)
	end
end
for _, pool in pools do
	table.sort(pool)
end

local rotationReady = true
for _, slot in SLOT_ORDER do
	if #pools[slot] == 0 then
		rotationReady = false
		warn("[QuestService] DAILY_QUEST_CATALOG has no '" .. slot .. "' quests — board roll disabled")
	end
end

local function rollBoardForDay(dayNumber: number): { string }
	local board: { string } = {}
	for slotIndex, slot in SLOT_ORDER do
		local pool = pools[slot]
		board[slotIndex] = pool[(dayNumber % #pool) + 1] -- §9.2 step 2: dayNumber % poolSize
	end
	return board
end

--------------------------------------------------------------------------------
-- State (server-wide; no per-player module state — everything per-player is
-- profile data, §2.2, so a rejoin mid-day re-derives cleanly)
--------------------------------------------------------------------------------

-- Late-bound IslandService (marked-site seam) cache; nil = lookup failed.
local islandServiceCache: any = nil
local islandServiceLookupDone = false
local warnedMissingSpawnSeam = false
local warnedSpawnRejected = false

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Small helpers
--------------------------------------------------------------------------------

-- M5 doubloon booster (SPEC-M4-M5-LiveOps §8.3): quest payouts (the §9.2
-- daily rewards + the §6.3 island-task payouts) and streak payouts (the §9.4
-- ladder) are doubloon GAINS, so the ×1.5 applies while
-- profile.boosterActiveUntil (§12.4, a REAL unix-seconds timer) is in the
-- future. The multiplier constant is consumed verbatim from the frozen
-- BOOSTER_FINE_PRINT (§8.3.1); boosters never stack (§8.3.4 — one timer
-- field; extending is MonetizationService's receipt path); dig loot-table
-- weights / drop rates are never read on any path here (§8.3.1). SPENDS are
-- never scaled — the streak repair (source "streakRepair", a §11.3 spend)
-- pays its full published cost under a booster. Round half-up so the boosted
-- payout rounds, never the base value (the TradeService commitSale
-- convention). Defensively tolerant of a corrupt timer (a payout path must
-- never throw — the same posture as emitTelemetry below);
-- ProfileData.migrate backfills the field on every load, so this only guards
-- pre-migration drift.
local function boosterMultiplier(profile: ProfileData.Profile): number
	local activeUntil = (profile :: any).boosterActiveUntil
	if type(activeUntil) ~= "number" or activeUntil <= os.time() then
		return 1
	end
	return ProductCatalog.BOOSTER_FINE_PRINT.multiplier
end

-- The boosted integral gain for one payout: floor(amount × booster + 0.5).
-- Identity (amount unchanged) with no active booster.
local function boostDoubloonGain(profile: ProfileData.Profile, amount: number): number
	return math.floor(amount * boosterMultiplier(profile) + 0.5)
end

-- §14 emission (server-only, M5 envelope). The M3 builders land with the
-- foundation's Telemetry extension (QuestCompleted/Day2Return shipped in M2);
-- the guarded call keeps the daily layer alive if Shared is briefly out of
-- sync with this file.
local function emitTelemetry(build: any, ...): ()
	if type(build) ~= "function" then
		return
	end
	local ok, envelope = pcall(build, ...)
	if ok and envelope ~= nil then
		Telemetry.push(envelope)
	end
end

-- §9.4 ladder: reward for the NEW streakDays, nil below the ladder's first rung.
local function ladderRewardFor(newStreakDays: number): number?
	if newStreakDays >= LADDER_FLAT_MIN then
		return LADDER_FLAT_REWARD
	end
	return STREAK_LADDER[newStreakDays]
end

-- §9.4 step 5 / OQ-3: min(300, max(50, 25 × previousStreak)).
local function repairCostFor(previousStreak: number): number
	return math.min(REPAIR_COST_MAX, math.max(REPAIR_COST_MIN, REPAIR_COST_PER_STREAK_DAY * previousStreak))
end

-- §9.4 step 3: grace is available when streakGraceLastDay is more than
-- GRACE_WINDOW_DAYS days ago (or 0).
local function graceAvailable(profile: ProfileData.Profile, today: number): boolean
	local lastGraceDay = profile.streakGraceLastDay
	return lastGraceDay == 0 or (today - lastGraceDay) > GRACE_WINDOW_DAYS
end

-- §9.5 step 1: the highest-tier island the player has unlocked. CHART_LADDER
-- is tier-ordered (desert → jungle → burnt, §5.2), so walk it backward and
-- take the first owned chart's island; no chart owned → the always-unlocked
-- M1 island. Validated against the closed ISLAND_IDS set (§2.4 posture).
local function highestUnlockedIslandId(profile: ProfileData.Profile): string
	local ladder = ProfileData.CHART_LADDER :: { string }
	for index = #ladder, 1, -1 do
		local chartId = ladder[index]
		if profile.mapsOwned[chartId] == true then
			local chart = CHART_CATALOG[chartId]
			if chart ~= nil and ISLAND_IDS[chart.islandId] then
				return chart.islandId
			end
		end
	end
	return DEFAULT_FREE_MAP_ISLAND
end

--------------------------------------------------------------------------------
-- Marked-site seam (§9.5): late-bound IslandService. The World builder
-- documents spawn/despawn functions for QuestService (it decides when/where —
-- i.e. HERE); binding lazily at trigger time avoids any require-order cycle
-- through the integrator's chain. Missing seam: warn once, degrade.
--------------------------------------------------------------------------------

local function getIslandService(): any?
	if islandServiceLookupDone then
		return islandServiceCache
	end
	islandServiceLookupDone = true
	local moduleScript = script.Parent:WaitForChild("IslandService", REMOTE_WAIT_TIMEOUT)
	if moduleScript == nil then
		warn("[QuestService] IslandService not found — marked-site pads cannot spawn (§9.5)")
		return nil
	end
	local ok, mod = pcall(require, moduleScript :: ModuleScript)
	if not ok or type(mod) ~= "table" then
		warn("[QuestService] IslandService require failed — marked-site pads cannot spawn (§9.5)")
		return nil
	end
	islandServiceCache = mod
	return islandServiceCache
end

-- §9.5 step 2: spawn the day's marked pad on the host island's landing beach.
-- The World builder's spawnMarkedSite(islandId, day) builds siteId
-- marked_<day>, self-despawns the previous pad (one pad per day, no stacking,
-- §9.5 step 4 — also what makes repeat same-day triggers from other players
-- migrate the pad idempotently), and owns the always-yields re-normalized
-- roll (§9.5 step 3) + the freeMapUsed flip on dig (§2.2). This service
-- decides only when (the daily trigger) and which host island (§9.5 step 1).
local function spawnMarkedPad(hostIslandId: string, day: number)
	local islands = getIslandService()
	if islands == nil then
		return
	end
	local spawnFn = islands.spawnMarkedSite
	if type(spawnFn) ~= "function" then
		if not warnedMissingSpawnSeam then
			warnedMissingSpawnSeam = true
			warn(
				"[QuestService] IslandService.spawnMarkedSite(islandId, day) missing — the free map's pad cannot spawn (§9.5 step 2; integrator: align the World builder's seam)"
			)
		end
		return
	end
	-- False = unknown host island or its frozen roll table missing (§5.1 fail
	-- silent); warned once so a bad ISLAND_IDS/CHART_CATALOG pairing surfaces.
	local spawned = spawnFn(hostIslandId, day)
	if spawned == false and not warnedSpawnRejected then
		warnedSpawnRejected = true
		warn("[QuestService] IslandService.spawnMarkedSite rejected host island '" .. hostIslandId .. "' (§9.5)")
	end
end

--------------------------------------------------------------------------------
-- M4 squad-layer seam (SPEC-M4-M5-LiveOps §5, the squad builder's documented
-- integrator wiring), late-bound to keep main.server.lua's require chain
-- intact (CrewQuestService boots after MuseumService; the same lazy posture
-- as getIslandService above — by the time any hook or board read fires, the
-- module is cached). Missing module: fail silent — the squad layer warns for
-- itself when ITS dependencies are missing; a wholly absent module file is a
-- build break the gates catch.
--------------------------------------------------------------------------------

local crewQuestServiceCache: any = nil
local crewQuestLookupDone = false

local function getCrewQuestService(): any?
	if crewQuestLookupDone then
		return crewQuestServiceCache
	end
	crewQuestLookupDone = true
	local moduleScript = script.Parent:WaitForChild("CrewQuestService", REMOTE_WAIT_TIMEOUT)
	if moduleScript == nil then
		return nil
	end
	local ok, mod = pcall(require, moduleScript :: ModuleScript)
	if not ok or type(mod) ~= "table" then
		return nil
	end
	crewQuestServiceCache = mod
	return crewQuestServiceCache
end

--------------------------------------------------------------------------------
-- Completion core (§9.2 steps 5-6): progress counters are server-side only;
-- on reaching the target the reward is auto-granted — no claim button — with
-- ProfileSync STRICTLY before DoubloonDelta(newTotal, "quest") (PROTOCOL §5.1
-- covenant; amount is the NEW total, §11.3 rule 1).
--------------------------------------------------------------------------------

local function addQuestProgress(player: Player, profile: ProfileData.Profile, questId: string, increment: number)
	local def = DAILY_QUEST_CATALOG[questId]
	if def == nil then
		return -- §9.2 step 6: unknown quest ids from any path are dropped silently
	end
	-- §9.2/§9.3: the daily layer is the day's 3-slot board — ONLY the ids the
	-- deterministic roll put on today's board progress and auto-grant. The
	-- other catalog ids are the wider rotation POOL (the Phase-2 widening);
	-- they pay nothing off-board, so the published daily total stays "sum of
	-- one pick per slot" (§9.3: 120–340/day) no matter how large the pool
	-- grows. Same-day guarantee: ensureDailyState has already rolled the board
	-- before any hook runs, so daily.questIds is always set here.
	local boardIds = profile.daily.questIds
	if boardIds == nil or table.find(boardIds, questId) == nil then
		return -- off-board catalog id: stays in the pool for a future day's roll
	end
	local target = QUEST_TARGETS[questId]
	if target == nil then
		return
	end
	if profile.daily.claimed[questId] == true then
		return -- already completed today: reward granted once
	end

	local current = profile.daily.progress[questId] or 0
	if current >= target then
		return
	end
	local updated = math.min(target, current + increment)
	profile.daily.progress[questId] = updated
	if updated < target then
		return
	end

	-- Completion: auto-grant (§9.2 step 5). ORDER IS LOAD-BEARING: mutate →
	-- fireSync → DoubloonDelta, exactly like TradeService.commitSale. The M5
	-- booster scales the quest payout (§8.3.1); the telemetry reports the
	-- BOOSTED reward — what the quest genuinely granted.
	local granted = boostDoubloonGain(profile, def.reward)
	profile.doubloons += granted
	profile.daily.claimed[questId] = true
	ProfileService.fireSync(player)
	doubloonDeltaRemote:FireClient(player, profile.doubloons, DOUBLOON_SOURCES.quest.id)
	emitTelemetry(Telemetry.newQuestCompleted, player.UserId, questId, granted)
end

-- three_island_dig / two_island_dig bookkeeping: mark the island in the
-- day-scoped questFlags set and count it once (both distinct-island counters
-- advance only on a NEWLY marked island, so progress IS the distinct count).
-- Shared by notifyDig and notifyIslandDigSet.
local function markIslandDug(player: Player, profile: ProfileData.Profile, islandId: string)
	local flagKey = DIG_ISLAND_FLAG_PREFIX .. islandId
	if profile.questFlags[flagKey] ~= true then
		profile.questFlags[flagKey] = true
		addQuestProgress(player, profile, "two_island_dig", 1)
		addQuestProgress(player, profile, "three_island_dig", 1)
	end
end

--------------------------------------------------------------------------------
-- §6.3 island-task reward layer. Server-side inventory reads/writes mirror
-- IslandService's mergeTreasure/countTreasure (:926/:939 — the treasureInventory
-- ARRAY shape is CONTRACT §1); the beacon install and chart purchases are the
-- only other cross-service consumers, with their own copies (EconomyService
-- :253/:268). The commit helper keeps the load-bearing order — mutate →
-- ProfileSync FIRST, DoubloonDelta(newTotal, "quest") SECOND (PROTOCOL §5.1
-- covenant; amount is the NEW total, §11.3 rule 1) — exactly like
-- addQuestProgress above.
--------------------------------------------------------------------------------

-- Server-authoritative merge into the treasureInventory ARRAY (never a dict,
-- CONTRACT §1): +1 to an existing stack, else append a fresh stack.
local function mergeTreasure(profile: ProfileData.Profile, itemId: string)
	for _, stack in ipairs(profile.treasureInventory) do
		if stack.itemId == itemId then
			stack.count += 1
			return
		end
	end
	table.insert(profile.treasureInventory, { itemId = itemId, count = 1 })
end

-- Server-read count of one item across stacks (questKey gather items never
-- sell and nothing consumes them, so the count IS the gather count, §6.3).
local function countTreasure(profile: ProfileData.Profile, itemId: string): number
	local total = 0
	for _, stack in ipairs(profile.treasureInventory) do
		if stack.itemId == itemId then
			total += stack.count
		end
	end
	return total
end

-- §6.3 payout commit: guard already done by the caller. Doubloons + ONE
-- sync→delta pair; fires no telemetry (QuestCompleted is the daily board's
-- event, §14.1 — these are island tasks, not board quests). The M5 booster
-- scales the island-task payout too (§8.3.1: a "quest" source gain).
local function payIslandTaskReward(player: Player, profile: ProfileData.Profile, amount: number)
	profile.doubloons += boostDoubloonGain(profile, amount)
	ProfileService.fireSync(player)
	doubloonDeltaRemote:FireClient(player, profile.doubloons, DOUBLOON_SOURCES.quest.id)
end

-- §6.3 payout with a one-time questFlags marker (the marker write and the
-- doubloons ride the same sync→delta pair, so a double-trigger cannot double-pay).
-- Returns true only when THIS call paid (i.e. the task completion moment —
-- the M4 island-cache bridge below fires on that transition, never on a
-- re-trigger of an already-completed task).
local function payIslandTaskOnce(
	player: Player,
	profile: ProfileData.Profile,
	amount: number,
	markerFlag: string
): boolean
	if profile.questFlags[markerFlag] == true then
		return false -- already paid: one-time per player, ever
	end
	profile.questFlags[markerFlag] = true
	payIslandTaskReward(player, profile, amount)
	return true
end

-- M4 §5.2 island-cache bridge (the squad builder's documented integrator
-- wiring: "island-task completion hooks → CrewQuestService.
-- notifyIslandTaskCompleted(player, islandId) wherever an island task
-- completes"). Fired from the §6.3 hooks below exactly on a task's
-- completion payout/flag transition. islandId: IslandService exports no
-- part→island seam and both GatherNode and the beacon-lens nodes exist on
-- two islands, so the prompt hooks pass nil — CrewQuestService.
-- notifyIslandTaskCompleted validates the id and keys the share off the
-- completer's boat, not the island (its §5.2 predicate); the mystery dig
-- passes the dig's real islandId. Fail silent when the squad layer is
-- absent (§5.1 posture).
local function notifyIslandTaskCompletedFor(player: Player, islandId: string?)
	local crewQuest = getCrewQuestService()
	if crewQuest ~= nil and type(crewQuest.notifyIslandTaskCompleted) == "function" then
		crewQuest.notifyIslandTaskCompleted(player, islandId)
	end
end

--------------------------------------------------------------------------------
-- The daily trigger (§9.2 step 1 / §9.4 / §9.5 step 1): fires once per
-- player-UTC-day. See the TRIGGER MODEL note in the header for the JOIN vs
-- ROLLOVER branch rationale.
--------------------------------------------------------------------------------

local function runDailyTrigger(player: Player, profile: ProfileData.Profile, today: number)
	-- Expired-offer normalization (both branches): an offer from an earlier day
	-- was never repaired (§9.4 step 5: same session only) — the port already
	-- grew/reset the streak from the provisional 1, so re-align the
	-- last-known-streak shadow with the CURRENT value and clear the window.
	-- (§11.2's offerDay == today check is the enforcement; a session spanning
	-- midnight therefore loses its offer — spec-letter choice.)
	if profile.streakRepair.offerDay ~= 0 and profile.streakRepair.offerDay ~= today then
		profile.streakRepair.offerDay = 0
		profile.streakRepair.previousStreak = profile.streakDays
	end

	local ladderPaid = false
	local joinGapForDay2: number? = nil

	if profile.lastActiveDay == today then
		-- JOIN branch: the port ran its streak update at today's load.
		local boardDay = profile.daily.boardDay
		-- The last-known-streak shadow: what this layer left streakDays at after
		-- the last processed day == the pre-port value the port consumed today.
		local lastKnown = profile.streakRepair.previousStreak
		if boardDay > 0 then
			local gap = today - boardDay
			-- Day2Return (§14.1): join with a ≥1-day-old daily-layer day. Only
			-- for daily-layer-processed profiles, where boardDay == the pre-port
			-- lastActiveDay and today - boardDay IS the join gap; boardDay == 0
			-- (brand-new / pre-M3) cannot derive one and is skipped.
			if gap >= 1 then
				joinGapForDay2 = gap
			end
			if gap == 1 then
				-- §9.4 step 2: the port already did streakDays += 1 for the gap-1
				-- join; pay the ladder for the NEW value, source "streak" (§11.3).
				local reward = ladderRewardFor(profile.streakDays)
				if reward ~= nil then
					profile.doubloons += boostDoubloonGain(profile, reward)
					ladderPaid = true
				end
			elseif gap == 2 and graceAvailable(profile, today) then
				-- §9.4 step 3: one free miss per 7 days — the port RESET
				-- streakDays to 1 for this gap-2 join, so restore the
				-- continuation from the last-known-streak shadow and pay.
				profile.streakDays = lastKnown + 1
				profile.streakGraceLastDay = today
				local reward = ladderRewardFor(profile.streakDays)
				if reward ~= nil then
					profile.doubloons += boostDoubloonGain(profile, reward)
					ladderPaid = true
				end
			elseif gap >= 2 then
				-- §9.4 step 4: broken. The port already stamped the provisional
				-- streakDays = 1; open the repair offer around the pre-break
				-- streak (the shadow).
				profile.streakRepair.offerDay = today
				profile.streakRepair.previousStreak = lastKnown
			end
			-- gap == 0 cannot occur: the trigger only fires when boardDay ~= today.
		end
		-- boardDay == 0 falls through: first daily-layer processing (brand-new
		-- profile, or a pre-M3 profile whose board was never rolled). The port's
		-- result already matches M1/M2 streak semantics, so adopt it as-is: no
		-- ladder (a brand-new streak is 1, below the ladder's first rung), no
		-- grace consumption, no repair offer for a streak this layer has never
		-- observed, and no Day2Return (a join gap cannot be derived).
	else
		-- ROLLOVER branch: the session crossed UTC midnight; the port has not
		-- run today, so lastActiveDay is still the true last-active day and
		-- §9.4 steps 2-7 run verbatim on live values.
		local gap = today - profile.lastActiveDay
		if gap == 1 then
			profile.streakDays += 1 -- §9.4 step 2
			local reward = ladderRewardFor(profile.streakDays)
			if reward ~= nil then
				profile.doubloons += boostDoubloonGain(profile, reward)
				ladderPaid = true
			end
		elseif gap == 2 and graceAvailable(profile, today) then
			profile.streakDays += 1 -- §9.4 step 3: continuation, not a reset
			profile.streakGraceLastDay = today
			local reward = ladderRewardFor(profile.streakDays)
			if reward ~= nil then
				profile.doubloons += boostDoubloonGain(profile, reward)
				ladderPaid = true
			end
		else
			-- §9.4 step 4: broken — stamp the offer around the LIVE pre-break
			-- streak, then the provisional 1.
			profile.streakRepair.offerDay = today
			profile.streakRepair.previousStreak = profile.streakDays
			profile.streakDays = 1
		end
	end

	-- §9.2 steps 2-3: roll the deterministic board, reset progress/claimed.
	profile.daily.questIds = rollBoardForDay(today)
	profile.daily.progress = {}
	profile.daily.claimed = {}
	profile.daily.boardDay = today

	-- §9.5 step 1 (same trigger): free daily marked map for the highest
	-- unlocked island, unused until IslandService's dig flips it (§2.2).
	profile.daily.freeMapDay = today
	profile.daily.freeMapIsland = highestUnlockedIslandId(profile)
	profile.daily.freeMapUsed = false
	spawnMarkedPad(profile.daily.freeMapIsland, today)

	-- Clear the day-scoped distinct-island dig set (three_island_dig).
	for flagKey in profile.questFlags do
		if string.sub(flagKey, 1, #DIG_ISLAND_FLAG_PREFIX) == DIG_ISLAND_FLAG_PREFIX then
			profile.questFlags[flagKey] = nil
		end
	end

	-- §9.4 step 7: lastActiveDay = today in all cases (the port already did on
	-- the join path; the rollover path needs it).
	profile.lastActiveDay = today

	-- Last-known-streak shadow maintenance: unless the repair offer is open
	-- TODAY (the field IS the repair value then — left untouched so the §9.4
	-- step 5 repair can read the pre-break streak), it records the current
	-- streak for the next grace continuation / repair offer.
	if profile.streakRepair.offerDay ~= today then
		profile.streakRepair.previousStreak = profile.streakDays
		profile.streakRepair.offerDay = 0
	end

	-- ONE ProfileSync for the whole daily batch, then any delta (§5.1 covenant:
	-- sync STRICTLY precedes DoubloonDelta; the board/free-map state ships in
	-- the profile payload — compass data included, §9.5 step 5).
	ProfileService.fireSync(player)
	if ladderPaid then
		doubloonDeltaRemote:FireClient(player, profile.doubloons, DOUBLOON_SOURCES.streak.id)
	end

	-- §14.2: DailyQuestsGenerated(boardDay, questIds) — once per player-day
	-- (§9.2 step 3), emitted after the roll is committed and synced.
	emitTelemetry(Telemetry.newDailyQuestsGenerated, player.UserId, today, profile.daily.questIds)

	-- Retention telemetry after the sync/delta pair (§14.1 Day2Return).
	if joinGapForDay2 ~= nil then
		emitTelemetry(Telemetry.newDay2Return, player.UserId, joinGapForDay2)
	end
end

-- Gate for every entry point: loaded profile, migrated v2 fields, and the
-- trigger run at most once per player-UTC-day (§9.4 step 6 falls out of the
-- boardDay guard — a same-day rejoin never re-triggers).
local function ensureDailyState(player: Player): ProfileData.Profile?
	if not catalogsReady or not rotationReady then
		return nil
	end
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return nil -- still loading / kicked: fail-silent (§5.1)
	end
	if profile.daily == nil or profile.streakRepair == nil then
		return nil -- sanitize has not migrated this payload: nothing safe to touch
	end
	local today = utcDay()
	if profile.daily.boardDay ~= today then
		runDailyTrigger(player, profile, today)
	end
	return profile
end

--------------------------------------------------------------------------------
-- RepairStreak remote (§11.2: no args; streakRepair.offerDay == today; player
-- within STREAK_REPAIR_PROXIMITY_STUDS of the QuestBoard stand; balance ≥
-- repair cost; all validation fail-silent, no throw — §5.1). Rejections fire
-- PurchaseRejected with the §14.2 closed enums ("RepairStreak" / reason).
--
-- DEVIATION (audit fix #7, flagged): §11.2's RepairStreak validation row
-- carries NO distance clause (its four sibling remotes are each pinned to
-- "≤ 20 studs" of a stand), but this is the only client-fired doubloon spend
-- and every sibling gates fail-closed, so the closest consistent anchor is
-- enforced here: the daily layer's own physical surface, the QuestBoard stand
-- this service binds below (:1197-1201) — the same tagged set CrewQuestService's
-- isNearQuestBoard (:365-372) scans for its board gate. Range rejections use
-- the siblings' closed "range" reason, BEFORE any spend.
--------------------------------------------------------------------------------

-- The repair gate's anchor + range. The tag is the World builder's stand tag
-- (KEEP STABLE — the same string the board binding below keeps in
-- QUESTBOARD_TAG, :1174, and CrewQuestService re-declares at :222); the
-- 15 studs is CrewQuestService's BOARD_PROXIMITY_STUDS (:210). TUNE HERE AT
-- PLAYTEST.
local STREAK_REPAIR_STAND_TAG = "QuestBoard" -- KEEP STABLE (World builder's stand tag)
local STREAK_REPAIR_PROXIMITY_STUDS = 15 -- TUNE HERE AT PLAYTEST

local function rejectRepair(player: Player, reason: string)
	emitTelemetry(Telemetry.newPurchaseRejected, player.UserId, "RepairStreak", reason)
end

-- The repair gate's stand scan (CrewQuestService's isNearQuestBoard :365-372
-- verbatim shape — the tagged set is one stand, so the linear scan is fine).
-- FAILS CLOSED: no tagged stand yet counts as out of range (the
-- EconomyService isPlayerNearStand :233-243 posture).
local function isNearQuestBoard(root: BasePart): boolean
	for _, inst in CollectionService:GetTagged(STREAK_REPAIR_STAND_TAG) do
		if inst:IsA("BasePart") and (root.Position - inst.Position).Magnitude <= STREAK_REPAIR_PROXIMITY_STUDS then
			return true
		end
	end
	return false
end

local function onRepairStreak(player: Player, ...)
	if select("#", ...) ~= 0 then
		rejectRepair(player, "invalid") -- §11.2 payload: (no args)
		return
	end
	if repairStreakRemote == nil then
		return -- unwired remote cannot reach here; defense-in-depth
	end

	-- Audit fix #7: proximity gate, BEFORE any state work or spend (the
	-- siblings' order — shape, range, prereqs, balance; EconomyService
	-- isPlayerNearStand :233-243). Fail-closed: no live character root or no
	-- tagged stand yet counts as out of range, rejected with the §14.2 closed
	-- "range" reason like every sibling spend remote.
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root == nil or not root:IsA("BasePart") then
		rejectRepair(player, "range")
		return
	end
	if not isNearQuestBoard(root) then
		rejectRepair(player, "range")
		return
	end

	-- The repair UI is only reachable after today's trigger ran; this also
	-- covers a client that fires the remote before the join-load poll lands.
	local profile = ensureDailyState(player)
	if profile == nil then
		return
	end

	-- §9.4 step 5 window: the offer exists only on the break day (§11.2:
	-- offerDay == today).
	if profile.streakRepair.offerDay ~= utcDay() then
		rejectRepair(player, "prereq")
		return
	end

	local previousStreak = profile.streakRepair.previousStreak
	if type(previousStreak) ~= "number" or previousStreak < 1 or previousStreak % 1 ~= 0 then
		rejectRepair(player, "prereq") -- a malformed offer restores nothing
		return
	end

	-- §9.4 step 5 / OQ-3 curve, checked against the server-side balance.
	local cost = repairCostFor(previousStreak)
	if profile.doubloons < cost then
		rejectRepair(player, "balance")
		return
	end

	-- Commit (no yield between the last validation and here, so a double-fire
	-- cannot double-spend): pay the cost, restore the streak, pay the ladder.
	-- §9.4 step 5 names ONE delta source for the repair transaction
	-- ("streakRepair", §11.3 spend): the ladder add rides the same balance and
	-- the same sync→delta pair.
	profile.doubloons -= cost
	profile.streakDays = previousStreak + 1
	local restoredStreak = profile.streakDays
	local reward = ladderRewardFor(restoredStreak)
	-- NOT booster-scaled (§8.3.1: the multiplier applies to doubloon GAINS
	-- only): this ladder add rides the §9.4 step 5 repair transaction, whose
	-- ONE delta source is the §11.3 "streakRepair" spend — the cost is never
	-- discounted either (§11: one streak machine, no overriding rules).
	if reward ~= nil then
		profile.doubloons += reward
	end
	profile.streakRepair.offerDay = 0
	profile.streakRepair.previousStreak = restoredStreak -- shadow follows the live streak

	-- ORDER IS LOAD-BEARING: ProfileSync FIRST, DoubloonDelta SECOND.
	ProfileService.fireSync(player)
	doubloonDeltaRemote:FireClient(player, profile.doubloons, DOUBLOON_SOURCES.streakRepair.id)

	-- §14.2: StreakRepaired(cost, restoredStreak).
	emitTelemetry(Telemetry.newStreakRepaired, player.UserId, cost, restoredStreak)
end

if repairStreakRemote ~= nil then
	repairStreakRemote.OnServerEvent:Connect(onRepairStreak)
end

--------------------------------------------------------------------------------
-- SERVER-ONLY hook API (the integrator wires these from the owning services;
-- §9.2's source column; the client NEVER reports progress). All hooks are
-- player-first — progress is per-profile, so every path that knows what
-- happened also knows who. Every hook validates its payload and fails
-- silently (§5.1); unknown quest ids drop silently (§9.2 step 6). Each hook
-- runs the daily trigger first, so a session crossing UTC midnight rolls the
-- new day lazily on the next event.
--------------------------------------------------------------------------------

local QuestService = {}

-- "IslandService dig" — one validated dig, wired by the integrator from
-- IslandService.setDigListener(fn) (the World builder's documented seam:
-- fn(player, siteId, islandId, itemId) fires once per VALIDATED dig) as
-- notifyDig(player, islandId, siteId, itemId ~= nil). successful = the dig
-- yielded an item; optional (default true) so a wiring that does not know the
-- flag still counts digs: dig_three_cherry counts only successful digs
-- (§9.2 objective wording), desert_wreck_two counts digs at desert_wreck_*
-- sites either way ("2 digs", not "2 successful digs").
function QuestService.notifyDig(player: Player, islandId: unknown, siteId: unknown, successful: unknown)
	if type(islandId) ~= "string" or type(siteId) ~= "string" then
		return
	end
	local countedSuccessful = true
	if successful ~= nil then
		if type(successful) ~= "boolean" then
			return
		end
		countedSuccessful = successful
	end
	local profile = ensureDailyState(player)
	if profile == nil then
		return
	end

	if ISLAND_IDS[islandId] then
		markIslandDug(player, profile, islandId) -- two_island_dig + three_island_dig
	end
	if islandId == "cherry_blossom" and countedSuccessful then
		addQuestProgress(player, profile, "dig_three_cherry", 1)
		-- No petal_box prop exists in live gameplay: a successful Cherry Blossom
		-- dig also fulfills deliver_petal_box so 100% of rolled dailies can finish.
		addQuestProgress(player, profile, "deliver_petal_box", 1)
	end
	if countedSuccessful then
		addQuestProgress(player, profile, "dig_any_five", 1) -- any-island successful digs (Phase 2)
	end
	if string.sub(siteId, 1, #DESERT_WRECK_SITE_PREFIX) == DESERT_WRECK_SITE_PREFIX then
		addQuestProgress(player, profile, "desert_wreck_two", 1)
		addQuestProgress(player, profile, "desert_wreck_five", 1) -- same wreck-prefix counter, higher target (Phase 2)
	end

	-- §6.3 mystery dig ("what burned this place?"): the emberCrown roll already
	-- rode the §7.4 pity flow inside IslandService's performDig; the one-time
	-- 200-"quest" payout + questFlags marker are guarded HERE (IslandService
	-- :346-349 hands the (player, siteId) pair over; the world site persists
	-- for other players, so one-time is per player via the flag, not the site).
	-- Paid on the validated dig itself, merge or not — the narrative beat is
	-- the dig, not the loot. Filter on IslandService's exported MYSTERY_SITE_ID
	-- (KEEP STABLE, IslandService init.luau :2095), never a hardcoded id; nil seam = no payout
	-- (fail silent, §5.1).
	local islands = getIslandService()
	local mysterySiteId = if islands ~= nil then islands.MYSTERY_SITE_ID else nil
	if type(mysterySiteId) == "string" and siteId == mysterySiteId then
		-- The completion moment is the one-time payout; the M4 island-cache
		-- share rides that transition with the dig's real islandId.
		if payIslandTaskOnce(player, profile, MYSTERY_TASK_REWARD, FLAG_BURNT_MYSTERY_DUG) then
			notifyIslandTaskCompletedFor(player, islandId)
		end
	end
end

-- "IslandService dig" — the site-less variant for three_island_dig: marks the
-- island as dug-on today without a per-site count (for a wiring that only
-- knows the island). Same day-scoped set as notifyDig.
function QuestService.notifyIslandDigSet(player: Player, islandId: unknown)
	if type(islandId) ~= "string" or not ISLAND_IDS[islandId] then
		return
	end
	local profile = ensureDailyState(player)
	if profile == nil then
		return
	end
	markIslandDug(player, profile, islandId)
end

-- "TradeService sell" — doubloons gained from one sale (payout, not the new
-- balance). Accumulates toward sell_hundred (§9.2: "sell ≥ 100 doubloons").
function QuestService.notifySold(player: Player, amount: unknown)
	if type(amount) ~= "number" or amount <= 0 or amount ~= amount or amount == math.huge then
		return
	end
	local counted = math.floor(amount)
	if counted <= 0 or counted > MAX_SOLD_PER_CALL then
		return
	end
	local profile = ensureDailyState(player)
	if profile == nil then
		return
	end
	addQuestProgress(player, profile, "sell_hundred", counted)
	addQuestProgress(player, profile, "sell_five_hundred", counted) -- same doubloons-sold counter, higher target (Phase 2)
	addQuestProgress(player, profile, "three_sales", 1) -- one per VALIDATED sale call (Phase 2)
end

-- "BoatService odometer" — studs sailed on one leg. Accumulates toward
-- sail_two_k (§9.2: "sail ≥ 2,000 studs").
function QuestService.notifySailed(player: Player, studs: unknown)
	if type(studs) ~= "number" or studs <= 0 or studs ~= studs or studs == math.huge then
		return
	end
	local counted = math.floor(studs)
	if counted <= 0 or counted > MAX_SAILED_PER_CALL then
		return
	end
	local profile = ensureDailyState(player)
	if profile == nil then
		return
	end
	addQuestProgress(player, profile, "sail_two_k", counted)
	addQuestProgress(player, profile, "sail_five_k", counted) -- same odometer counter, higher target (Phase 2)
end

-- "CombatService (M2 interface)" — one won pirate ambush (win_ambush).
function QuestService.notifyAmbushWon(player: Player)
	local profile = ensureDailyState(player)
	if profile == nil then
		return
	end
	addQuestProgress(player, profile, "win_ambush", 1)
	addQuestProgress(player, profile, "ambush_two_wins", 1) -- same ambush-win counter, higher target (Phase 2)
end

-- "MuseumService" — one artifact donation committed (donate_artifact). Any
-- catalog item counts; the item id is validated against TREASURE_CATALOG.
function QuestService.notifyDonated(player: Player, itemId: unknown)
	if type(itemId) ~= "string" then
		return
	end
	if TREASURE_CATALOG[itemId] == nil then
		return
	end
	local profile = ensureDailyState(player)
	if profile == nil then
		return
	end
	addQuestProgress(player, profile, "donate_artifact", 1)
	addQuestProgress(player, profile, "donate_two_artifacts", 1) -- same donation counter, higher target (Phase 2)
end

-- "island task script" — one gather-node pickup (IslandService's GatherNode
-- path). jungle_wood completes on 1× rareWood (§9.2); other item ids count
-- for no quest today and drop silently.
function QuestService.notifyGather(player: Player, itemId: unknown)
	if type(itemId) ~= "string" then
		return
	end
	if TREASURE_CATALOG[itemId] == nil then
		return
	end
	local profile = ensureDailyState(player)
	if profile == nil then
		return
	end
	if itemId == "rareWood" then
		addQuestProgress(player, profile, "jungle_wood", 1)
	elseif itemId == "spireFruit" then
		addQuestProgress(player, profile, "jungle_fruit", 1) -- gather-node pickup, §6.3 Jungle (Phase 2)
	end
end

-- "island task script" — one beacon-lens install (IslandService's BeaconTower
-- path). light_beacon completes on the first install (§9.2).
function QuestService.notifyBeaconInstalled(player: Player)
	local profile = ensureDailyState(player)
	if profile == nil then
		return
	end
	addQuestProgress(player, profile, "light_beacon", 1)
end

-- "island task script" — the generic island-task seam the integrator wires
-- for fetch/one-shot tasks that are neither a dig, a gather, nor a beacon
-- (e.g. IslandService.tryCollectCanteen's find-water micro-quest family).
-- deliver_petal_box completes on taskId "petal_box" (§9.2's Cherry fetch
-- task, PLAN §3 island 1 — note §6.3 ships no Cherry task prop, so the quest
-- stays progress-inert until a task script wires this seam; it never blocks
-- anything: uncompleted quests just don't carry over, §9.1). Unknown taskIds
-- drop silently (§9.2 step 6).
function QuestService.notifyTaskCompleted(player: Player, taskId: unknown)
	if type(taskId) ~= "string" then
		return
	end
	local profile = ensureDailyState(player)
	if profile == nil then
		return
	end
	if taskId == "petal_box" then
		addQuestProgress(player, profile, "deliver_petal_box", 1)
	end
end

-- "dialogue bridge" — the PUBLIC notify-by-questId seam the C-23 staged
-- recipe asked for (SPEC-DIALOGUE-INTEGRATION §5.3): main.server.lua bridges
-- DialogueService.setDialogueCompleteListener here for choices whose action
-- carries triggerQuestType. Validates the questId is a REAL DAILY_QUEST_CATALOG
-- id on TODAY'S board, then advances it through the same internal
-- addQuestProgress path every notify* hook uses — booster scaling, the
-- doubloon auto-grant, the §5.1 ProfileSync→DoubloonDelta covenant, and
-- newQuestCompleted telemetry all ride unchanged. Returns whether progress
-- was advanced so the integrator can treat a false as a clean rejection.
-- Fail-closed (§5.1): non-string ids, unknown catalog ids, unloaded profiles,
-- and off-board pool ids all return false and touch nothing.
function QuestService.notifyDialogueQuest(player: Player, questId: unknown): boolean
	if type(questId) ~= "string" or DAILY_QUEST_CATALOG[questId] == nil then
		return false
	end
	local profile = ensureDailyState(player)
	if profile == nil or profile.daily.questIds == nil then
		return false
	end
	if table.find(profile.daily.questIds, questId) == nil then
		return false
	end
	addQuestProgress(player, profile, questId, 1)
	return true
end

-- Board-data read for server-side consumers (the client renders the board
-- from ProfileSync, not from here). Returns today's 3 ids without touching
-- state; nil while the profile is absent/unmigrated.
function QuestService.getBoardQuestIds(player: Player): { string }?
	local profile = ProfileService.getProfile(player)
	if profile == nil or profile.daily == nil then
		return nil
	end
	return profile.daily.questIds
end

-- M4 squad slot row for the board panel (SPEC-M4-M5-LiveOps §5.1/§5.3 step 1
-- — the board keeps its 3 individual slots and gains one squad slot). The
-- daily three ride ProfileSync's schema-closed profile.daily (§12.4 M4 row:
-- no schema change, so the squad row cannot ride it); the squad def lives in
-- CrewQuestService, so the board render data exposes it through THIS read —
-- getSquadQuestForDay is that service's documented integrator seam
-- ("server-only reads for the integrator's board panel"): today's
-- deterministic squad roll (id) + its frozen def (objective/target for
-- display), or nil/nil while the squad layer is disabled or absent (fail
-- silent, §5.1). Pure read — no state touched.
function QuestService.getSquadBoardSlot(): (string?, any)
	local crewQuest = getCrewQuestService()
	if crewQuest == nil or type(crewQuest.getSquadQuestForDay) ~= "function" then
		return nil, nil
	end
	return crewQuest.getSquadQuestForDay(utcDay())
end

--------------------------------------------------------------------------------
-- QuestBoard stand binding (§13.4 coordinates; §9.2 board UI). The World
-- builder built the prop and its tag; this service binds the PROMPT only:
-- triggering opens nothing server-side — the client (ShopController) renders
-- the board from the ProfileSync payload (daily.questIds/progress/claimed +
-- the frozen DAILY_QUEST_CATALOG for display text). The tomorrow-preview row
-- is the client computing tomorrow's ids with the same §9.2 rule over
-- boardDay + 1 (OQ-6 keeps the row; the schema is closed, §2.2, so no extra
-- wire field ships). Zero fake UI (§13.2): the prompt exists so the client
-- has a real trigger surface.
--------------------------------------------------------------------------------

local QUESTBOARD_TAG = "QuestBoard" -- KEEP STABLE (World builder's stand tag)
local QUESTBOARD_PROMPT_NAME = "QuestBoardPrompt" -- KEEP STABLE (client seam)
local QUESTBOARD_PROMPT_DISTANCE = 8 -- matches the M1 stand prompts (DIG_PROMPT_MAX_DISTANCE)

local function bindQuestBoardStand(inst: Instance)
	if not inst:IsA("BasePart") then
		return
	end
	if inst:FindFirstChild(QUESTBOARD_PROMPT_NAME) ~= nil then
		return -- idempotent: never duplicate the prompt
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = QUESTBOARD_PROMPT_NAME
	prompt.ActionText = "Daily Board"
	prompt.ObjectText = "Quests"
	prompt.HoldDuration = 0 -- instant open: nothing un-skippable in the daily layer (§9.1)
	prompt.MaxActivationDistance = QUESTBOARD_PROMPT_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = inst
	-- NO server Triggered handler (§9.2 board UI opens client-side from
	-- ProfileSync; the server's job is the tag seam + the data).
end

for _, inst in CollectionService:GetTagged(QUESTBOARD_TAG) do
	bindQuestBoardStand(inst)
end
-- Stands may be built after this require (require-order); keep the seam live.
CollectionService:GetInstanceAddedSignal(QUESTBOARD_TAG):Connect(bindQuestBoardStand)

--------------------------------------------------------------------------------
-- INTEGRATOR WIRING — §6.3 task-prop prompts. IslandService's hook header
-- (init.luau :1927-1930) documents these prompts as QuestService's ("binds by
-- tag"); the World builder built the tagged props + the server-authoritative
-- try* hooks and left the prompt binding to this service, and the QUESTS
-- builder could not bridge hooks into the notify* API — that cross-service
-- wiring is the integrator's (landed HERE, the documented owner, in the same
-- idiom as the QuestBoard binding above). Server-side Triggered handlers
-- only: every task hook delegates to an IslandService try* seam that
-- re-validates range + profile load server-side (its isInTaskRange /
-- TASK_SERVER_RANGE = 12, IslandService :504, §5.1), so the prompt is the reach
-- affordance, never the authority. Zero client-reported progress: results map
-- into the notify* API above, or — where no daily-catalog quest exists — into
-- IslandService's persisted questFlags (per-tag notes below).
--
-- §6.3 REWARD-PATH LAYER (landed here; §11.3's "quest" owner): the task hooks
-- below grant the §6.3 reward-path column on top of IslandService's
-- server-authoritative hooks — gather 90/75, canteen 60, lantern 100 + the
-- lanternSigil Burnt gate item (via mergeTreasure above), beacon 150, mystery
-- 200 — using the tunables/flags in the Tunables block. Amounts are the spec's
-- pinned values, never invented (§2.5). The §9.2 daily quests stay wired as
-- before (jungle_wood via notifyGather, light_beacon via
-- notifyBeaconInstalled); a task trigger can complete a daily quest AND pay a
-- §6.3 payout — each takes its own sync→delta pair (§5.1 covenant). With the
-- lanternSigil grant live, burnt_chart is purchasable and the §5.1 gate ladder
-- runs Desert → Jungle → Burnt end-to-end.
--------------------------------------------------------------------------------

local TASK_PROP_PROMPT_DISTANCE = 8 -- mirrors DIG_PROMPT_MAX_DISTANCE (IslandService :360); each hook delegates to an IslandService try* seam that re-checks its TASK_SERVER_RANGE (12)
local TASK_PROP_PROMPT_HOLD = 0.5 -- TUNE HERE AT PLAYTEST (short hold deters lantern double-tap resets; §3.5's 1.5 s is the dig pad's contract value)

local function bindTaskPropsForTag(
	tag: string, -- KEEP STABLE with IslandService's tag constant (:616/:627/:636/:654)
	actionText: string,
	objectText: string,
	onTriggered: (player: Player, part: BasePart) -> ()
)
	local function bind(inst: Instance)
		if not inst:IsA("BasePart") then
			return
		end
		if inst:FindFirstChildOfClass("ProximityPrompt") ~= nil then
			return -- idempotent: never duplicate a prompt on a task prop
		end
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "TaskPrompt" -- server-handled; no client seam reads this
		prompt.ActionText = actionText
		prompt.ObjectText = objectText
		prompt.HoldDuration = TASK_PROP_PROMPT_HOLD
		prompt.MaxActivationDistance = TASK_PROP_PROMPT_DISTANCE
		prompt.RequiresLineOfSight = false
		prompt.Triggered:Connect(function(player: Player)
			onTriggered(player, inst :: BasePart)
		end)
		prompt.Parent = inst
	end
	for _, inst in CollectionService:GetTagged(tag) do
		bind(inst)
	end
	-- Props are built at IslandService's require (before this service in the
	-- chain), but keep the seam live for require-order resilience anyway.
	CollectionService:GetInstanceAddedSignal(tag):Connect(bind)
end

-- §6.3 gather quests: the hook is deterministic 1/item/day per player
-- (server-gated; nil = out of range / already gathered today / not loaded).
-- A granted catalog item feeds jungle_wood through notifyGather (§9.2); the
-- §6.3 90/75 "quest" payouts pay once per player off the server-read
-- inventory (rareWood/spireFruit are questKey — they never sell and nothing
-- consumes them, so the count IS the gather count, §6.3). KEEP STABLE with
-- IslandService's node item ids (:1774-1777).
bindTaskPropsForTag("GatherNode", "Gather", "Gather Node", function(player: Player, part: BasePart)
	local islands = getIslandService()
	if islands == nil then
		return
	end
	local itemId = islands.tryGatherNode(player, part)
	if itemId == nil then
		return
	end
	QuestService.notifyGather(player, itemId)

	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return
	end
	if itemId == "rareWood" and countTreasure(profile, "rareWood") >= 1 then
		if payIslandTaskOnce(player, profile, RARE_WOOD_TASK_REWARD, FLAG_JUNGLE_WOOD_GATHERED) then
			notifyIslandTaskCompletedFor(player, nil) -- M4 §5.2 island-cache share
		end
	elseif itemId == "spireFruit" and countTreasure(profile, "spireFruit") >= SPIRE_FRUIT_TASK_TARGET then
		if payIslandTaskOnce(player, profile, SPIRE_FRUIT_TASK_REWARD, FLAG_JUNGLE_FRUIT_GATHERED) then
			notifyIslandTaskCompletedFor(player, nil) -- M4 §5.2 island-cache share
		end
	end
end)

-- §6.3 relight-the-beacons: the hook consumes 1× beaconLens server-side and
-- persists BurntBeaconInstalled1..3 (+ BurntBeaconsLit) in questFlags.
-- Freshness: tryInstallBeaconLens returns the installed count BOTH for a
-- fresh install and for a re-trigger on an already-lit tower (which consumes
-- nothing), so the daily quest may only advance on a NEW install — read the
-- tower's persisted flag before the hook runs (World builder sets TowerIndex,
-- IslandService :1845; a missing attribute still runs the hook but notifies
-- nothing — no false daily progress).
bindTaskPropsForTag("BeaconTower", "Install Lens", "Beacon Tower", function(player: Player, part: BasePart)
	local islands = getIslandService()
	if islands == nil then
		return
	end
	local profile = ProfileService.getProfile(player)
	local index = part:GetAttribute("TowerIndex")
	local wasInstalled = false
	local wasAllLit = false
	if profile ~= nil then
		wasAllLit = profile.questFlags[islands.FLAG_BEACONS_SOLVED] == true
	end
	if profile ~= nil and type(index) == "number" then
		wasInstalled = profile.questFlags[islands.FLAG_BEACON_TOWER_PREFIX .. tostring(index)] == true
	end
	islands.tryInstallBeaconLens(player, part)
	if
		not wasInstalled
		and profile ~= nil
		and type(index) == "number"
		and profile.questFlags[islands.FLAG_BEACON_TOWER_PREFIX .. tostring(index)] == true
	then
		QuestService.notifyBeaconInstalled(player)
	end
	-- §6.3 beacon payout: 150-"quest" off the all-lit flag's false→true
	-- transition (IslandService :2088-2089 hands it off; the flag is the
	-- one-time marker — it persists and is never unset). That transition IS
	-- the task completion: the M4 §5.2 island-cache share rides it.
	if profile ~= nil and not wasAllLit and profile.questFlags[islands.FLAG_BEACONS_SOLVED] == true then
		payIslandTaskReward(player, profile, BEACON_TASK_REWARD)
		notifyIslandTaskCompletedFor(player, nil)
	end
end)

-- §6.3 "find water" micro-quest: the hook persists DesertCanteen1..3 in
-- questFlags (rejoin-safe; idempotent per canteen) and returns the collected
-- count. NO daily-catalog quest id exists for it (notifyTaskCompleted maps
-- petal_box only — a petal-box prop was never built); the §6.3 60-"quest"
-- payout fires when the 3rd canteen lands (one-time via the payout marker —
-- the hook keeps returning 3 on re-triggers).
bindTaskPropsForTag("OasisCanteen", "Collect Water", "Oasis Canteen", function(player: Player, part: BasePart)
	local islands = getIslandService()
	if islands == nil then
		return
	end
	local collected = islands.tryCollectCanteen(player, part)
	if collected >= CANTEEN_TASK_TARGET then
		local profile = ProfileService.getProfile(player)
		-- `and` short-circuits: the one-time payout (== the completion moment)
		-- only runs on a loaded profile, and the M4 §5.2 island-cache share
		-- rides its true return.
		if profile ~= nil and payIslandTaskOnce(player, profile, CANTEEN_TASK_REWARD, FLAG_DESERT_WATER_FOUND) then
			notifyIslandTaskCompletedFor(player, nil)
		end
	end
end)

-- §6.3 lantern puzzle: the hook runs the server-authoritative order check
-- (a wrong lantern resets this player's sequence AND the shared lamp visuals)
-- and persists the solve via FLAG_LANTERN_SOLVED. No daily-catalog quest id
-- exists for it; off that flag's false→true transition THIS binding grants
-- the §6.3 reward — 1× lanternSigil (the Burnt chart key, §5.1 step 4, granted
-- via mergeTreasure) + the 100-"quest" payout in ONE sync→delta pair. This is
-- what un-dead-ends the §5.1 ladder at tier 3. Re-triggers return early on
-- wasSolved, so the sigil can never double-merge.
bindTaskPropsForTag("LanternPuzzle", "Light", "Lantern", function(player: Player, part: BasePart)
	local islands = getIslandService()
	if islands == nil then
		return
	end
	local profile = ProfileService.getProfile(player)
	local wasSolved = profile ~= nil and profile.questFlags[islands.FLAG_LANTERN_SOLVED] == true
	islands.tryLightLantern(player, part)
	if profile == nil or wasSolved then
		return
	end
	if profile.questFlags[islands.FLAG_LANTERN_SOLVED] ~= true then
		return -- puzzle not (yet) solved this trigger: nothing to reward
	end
	mergeTreasure(profile, "lanternSigil") -- frozen §7.1 catalog id (questKey, §5.2)
	payIslandTaskReward(player, profile, LANTERN_TASK_REWARD)
	notifyIslandTaskCompletedFor(player, nil) -- M4 §5.2 island-cache share (solve == completion)
end)

--------------------------------------------------------------------------------
-- Player lifecycle: run the daily trigger on the join path (first profile-
-- touch of the UTC day) by polling for the loaded profile, bounded by
-- ProfileService's own 60 s kick. Mid-session rollovers are covered lazily by
-- ensureDailyState at the top of every hook/repair entry point.
--------------------------------------------------------------------------------

local function onPlayerAdded(player: Player)
	task.spawn(function()
		local deadline = os.clock() + PROFILE_LOAD_WAIT_SECONDS
		while os.clock() < deadline do
			if player.Parent == nil then
				return -- left before load: nothing to trigger
			end
			if ProfileService.isLoaded(player) then
				break
			end
			task.wait(PROFILE_LOAD_POLL_SECONDS)
		end
		if player.Parent ~= nil and ProfileService.isLoaded(player) then
			ensureDailyState(player)
		end
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end

return QuestService
