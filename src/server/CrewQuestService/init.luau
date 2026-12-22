--!strict
-- CrewQuestService — the M4 squad layer: ONE squad slot on the M3 harbor
-- board, shared payouts, server-side per-boat objectives (SPEC-M4-M5-LiveOps
-- §5; PLAN §5 line 56 "Squad quests from the harbor board reward shared
-- payouts; all aboard share island loot").
--
-- Owns (§5, §16 service map): the daily squad roll, the squad slot's accept
-- validation, per-boat objective tracking, the §5.2 shared payouts (squad
-- payout 80 each / island cache 25 + 1 item) and the abandon watchdog.
-- Emits (§12.3): SquadQuestAccepted, SquadQuestCompleted — this service is
-- their named owner. Fires no other telemetry (the island cache has no §12.3
-- event — same posture as QuestService's §6.3 task payouts, init.luau :499).
--
-- SESSION-SCOPED (§12.4): M4 adds NO schema change and NO schemaVersion bump
-- — squad state lives in module tables keyed by the boat's owner UserId and
-- dies with the server. A crash abandons the quest; payouts are granted
-- atomically at completion only (risk posture §14 "Squad quest state:
-- Tolerate").
--
-- ZERO CLIENT AUTHORITY (§5.3 step 2, PROTOCOL §5.1): crew membership is
-- server fact read from the live world — the §5.2 "aboard" predicate (seated
-- or on-deck, within the boat's bounding box + 10 studs) over real Players
-- only. No client ever declares crew membership, progress, or position; the
-- client renders what SquadQuestState pushes (§5.3 step 3).
--
-- THE SQUAD SLOT (§5.1): the M3 board keeps its 3 individual slots
-- (profile.daily — QuestService's, untouched); the squad slot is the 4th,
-- one quest per boat per UTC day, rolled by the same deterministic
-- dayNumber % poolSize rule over a PINNED array (§9.2 step 2 convention —
-- hash iteration order never decides the board). The board UI stays
-- client-rendered (ShopController, from ProfileSync for the daily three +
-- SquadQuestState for the squad row); this service is the data + authority.
--
-- ACCEPT VALIDATION PATTERN (§12.5 AcceptSquadQuest — the integrator's
-- remote; every check fails SILENT, §5.6 step 3 negative test):
--   1. payload is exactly one string (extra/missing/mistyped args drop);
--   2. questId == today's deterministic squad roll ("questId in today's
--      catalog", §12.5);
--   3. the acceptor's context boat exists (the tagged PlayerBoat they are
--      physically aboard, else their own PlayerBoat_<userId> — the
--      CrewService name+tag seam, CrewService/init.luau :201-213);
--   4. the acceptor stands ≤ 15 studs of a tagged QuestBoard stand (§12.5
--      "player at board"; tag KEEP STABLE, IslandService :70);
--   5. ≥ 2 real humans in that boat's crew, server-verified: humans seated
--      in or on-deck within the boat's bbox + 10 studs, UNION the acceptor.
--      The union is forced by the shipped harbor geometry — the QuestBoard
--      stands at (-414, 4, 870) (QUEST_BOARD_POSITION, IslandService :72)
--      and the mooring slots at Z = 1220 (BoatService :144, slots
--      :301-304), ≈350 studs apart, so a player cannot be
--      simultaneously aboard and at the board; every solo configuration
--      still fails (one human alone aboard → crew 1; one human alone at the
--      board → crew 1) (flagged deviation, see the build report);
--   6. the boat has no active squad quest and has not completed one today
--      (§5.1 "Squad quest: 1 ... daily"; an ABANDONED slot returns to the
--      board and may be re-taken, §5.3 step 5).
--
-- INTEGRATOR WIRING (mirrors main.server.lua's M3 quest-hook block; every
-- handler here re-validates and fails silent — the bridge is one line):
--   IslandService.setDigListener(fn)       → also call CrewQuestService.
--       notifyDig(player, islandId, itemId ~= nil) inside the existing
--       QuestService bridge (main.server.lua :205-207).
--   CombatService.setAmbushWonListener(fn) → also call CrewQuestService.
--       notifyAmbushWon(player) — `player` is the attacked boat's owner
--       (CombatService/init.luau :957-979 resolves it).
--   petal-box task script                  → call CrewQuestService.
--       notifyTaskCompleted(player, "petal_box") — the M3 note stands: no
--       petal-box prop exists yet (QuestService/init.luau :926-934), so the
--       task shape stays progress-inert until the task script wires it.
--   island-task completion hooks           → call CrewQuestService.
--       notifyIslandTaskCompleted(player, islandId) wherever an island task
--       completes (the QuestService-bound §6.3 hooks: canteen/lantern/
--       beacon/gather/mystery) to run the §5.2 island-cache share.
--   REMOTE_NAMES (main.server.lua)         → append "AcceptSquadQuest"
--       (C→S) and "SquadQuestState" (S→C — the §5.3 step 3 crew-HUD push AND
--       the §5.3 step 1 pre-accept board row, `board = true` payloads;
--       §12.5's table names no S→C surface for it, so the name is declared
--       here once and flagged in the build report).
--
-- PAYOUT COVENANT (PROTOCOL §5.1, CONTRACT §3.3/§3.6): every payout mutates
-- the profile → ProfileService.fireSync STRICTLY first → DoubloonDelta with
-- the NEW total second; sources come from ProfileData.DOUBLOON_SOURCES
-- ("squadPayout"/"islandCache", pre-declared — §11.3 rule 4, never raw
-- strings).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))
-- M5 booster multiplier (SPEC-M4-M5-LiveOps §8.3.1): the frozen catalog owns
-- the constant — no multiplier is invented here (CONTRACT §3.2 policy).
local ProductCatalog = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProductCatalog"))
local WorldConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WorldConfig"))

--------------------------------------------------------------------------------
-- Remotes (created ONLY by main.server.lua at boot — CONTRACT §4). DoubloonDelta
-- is an M1 core remote (unbounded wait, QuestService :77 idiom);
-- AcceptSquadQuest is §12.5's C→S remote and SquadQuestState the §5.3 step 3
-- S→C push — both bounded waits + warn-and-degrade (QuestService's
-- RepairStreak idiom :74-86) so a wiring gap disables the squad slot instead
-- of hanging the boot.
--------------------------------------------------------------------------------

local REMOTE_WAIT_TIMEOUT = 30

local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local doubloonDeltaRemote = remotesFolder:WaitForChild("DoubloonDelta") :: RemoteEvent
local acceptSquadQuestRemote = remotesFolder:WaitForChild("AcceptSquadQuest", REMOTE_WAIT_TIMEOUT) :: RemoteEvent?
local squadQuestStateRemote = remotesFolder:WaitForChild("SquadQuestState", REMOTE_WAIT_TIMEOUT) :: RemoteEvent?

if acceptSquadQuestRemote == nil then
	warn(
		"[CrewQuestService] AcceptSquadQuest missing after "
			.. REMOTE_WAIT_TIMEOUT
			.. "s — the squad slot cannot be accepted (is the §12.5 remote in main.server.lua's REMOTE_NAMES?)"
	)
end
if squadQuestStateRemote == nil then
	warn(
		"[CrewQuestService] SquadQuestState missing after "
			.. REMOTE_WAIT_TIMEOUT
			.. "s — squad progress cannot reach the crew HUD (§5.3 step 3)"
	)
end

--------------------------------------------------------------------------------
-- Frozen squad catalog (§5.1). Frozen data in-service per the M4 ask — a
-- small Shared table would work too, but LiveOpsConfig owns the event
-- framework and ProfileData the M1–M3 catalogs; the squad shapes are §5.1
-- content, so they live with their only consumer. Consumers invent nothing:
-- the objective strings are §5.1's shape texts verbatim.
--
-- `target` values are the numeric form of each shape (QuestService's
-- QUEST_TARGETS convention, :176-191):
--   * squad_digs_together — "N fish-together digs at one island": N is NOT
--     pinned by §5.1; 3 mirrors the comparable solo dig daily
--     (dig_three_cherry, reward 60 vs the squad's 80 each — §5.2's ratio).
--     TUNE HERE AT PLAYTEST.
--   * squad_ambush_together / squad_petal_box_together — "survive 1" /
--     "deliver the ... box": target 1, pinned by the shape text.
-- `islandLocked` (digs shape): the first crew dig pins the island; digs
-- elsewhere do not count ("at one island", §5.1).
-- `taskId` (task shape): the QuestService task seam id (§5.1's petal box →
-- "petal_box", QuestService/init.luau :942 — KEEP STABLE with that file).
--------------------------------------------------------------------------------

export type SquadShape = "digs" | "ambush" | "task"

export type SquadQuestDef = {
	shape: SquadShape,
	objective: string, -- §5.1 shape text verbatim (display; server-defined, no user text)
	target: number, -- TUNE HERE AT PLAYTEST where the spec leaves N open
	islandLocked: boolean?, -- digs shape only
	taskId: string?, -- task shape only
}

local SQUAD_QUEST_CATALOG: { [string]: SquadQuestDef } = {
	squad_digs_together = {
		shape = "digs",
		objective = "catch N fish-together digs at one island", -- §5.1 verbatim
		target = 3, -- TUNE HERE AT PLAYTEST (analogue: dig_three_cherry = 3)
		islandLocked = true,
	},
	squad_ambush_together = {
		shape = "ambush",
		objective = "survive 1 pirate ambush with 2+ aboard", -- §5.1 verbatim
		target = 1,
	},
	squad_petal_box_together = {
		shape = "task",
		objective = "deliver the petal box with the whole crew aboard", -- §5.1 verbatim
		target = 1,
		taskId = "petal_box", -- KEEP STABLE with QuestService's task seam (:934-945)
	},
}

-- Rotation pool: the catalog's ids in a PINNED array order (§9.2 step 2
-- convention — same day = same squad quest on every server and rejoin).
local SQUAD_QUEST_ROTATION: { string } = {
	"squad_digs_together",
	"squad_ambush_together",
	"squad_petal_box_together",
}

--------------------------------------------------------------------------------
-- Tunables — every value the spec marks "-- TUNE AT PLAYTEST" or leaves open
--------------------------------------------------------------------------------

local function utcDay(): number
	return math.floor(os.time() / 86400)
end

-- §5.2: "80 doubloons to EACH participant -- TUNE AT PLAYTEST (vs 60 for a
-- comparable solo daily quest)". Q3 default: flat 80, no crew-size scaling.
local SQUAD_PAYOUT_EACH = 80 -- TUNE HERE AT PLAYTEST

-- §5.2 island-cache row: "every crew member aboard receives 1 cache item +
-- 25 doubloons -- TUNE AT PLAYTEST".
local CACHE_DOUBLOONS = 25 -- TUNE HERE AT PLAYTEST
-- §5.2 names "1 cache item" without an id and no TREASURE_CATALOG entry is
-- declared for it; defaulting to the lowest-value published item (shell,
-- doubloonValue 5 — a token share, never a balance driver) rather than
-- inventing a new catalog entry. TUNE HERE AT PLAYTEST / spec-owner
-- ratification (flagged in the build report).
local CACHE_ITEM_ID = "shell"
-- §5.2 "aboard": "within the boat's bounding box +10 studs" (spec-pinned).
local ABOARD_MARGIN_STUDS = 10
-- §12.5 accept gate: "player at board (≤15 studs -- TUNE AT PLAYTEST)".
local BOARD_PROXIMITY_STUDS = 15
-- §5.3 step 5 / ask pin: abandon after 60 s with <2 humans aboard. Note the
-- tension with the digs shape (the crew is ashore digging — see the build
-- report); the number is TUNE AT PLAYTEST per spec.
local ABANDON_GRACE_SECONDS = 60 -- TUNE HERE AT PLAYTEST
-- §5.1 squad-slot gate: "requires ≥2 real humans aboard -- TUNE AT PLAYTEST".
local MIN_CREW_HUMANS = 2

-- Watchdog cadence: 1 s is plenty against a 60 s grace window.
local ABANDON_CHECK_INTERVAL = 1 -- TUNE HERE AT PLAYTEST

-- World seams (KEEP STABLE with the owning builders):
local QUESTBOARD_TAG = "QuestBoard" -- IslandService :113
local PLAYER_BOAT_TAG = "PlayerBoat" -- BoatService :328
local BOAT_MODEL_PREFIX = "PlayerBoat_" -- BoatService :308

--------------------------------------------------------------------------------
-- Catalog readiness (QuestService :131-142 idiom): the frozen constants this
-- service cannot run without; missing → the squad layer disables itself.
--------------------------------------------------------------------------------

local DOUBLOON_SOURCES = ProfileData.DOUBLOON_SOURCES :: { [string]: ProfileData.DoubloonSourceDef }
local ISLAND_IDS = ProfileData.ISLAND_IDS :: { [string]: true }
local TREASURE_CATALOG = ProfileData.TREASURE_CATALOG :: { [string]: ProfileData.TreasureDef }

local catalogsReady = DOUBLOON_SOURCES ~= nil
	and ISLAND_IDS ~= nil
	and TREASURE_CATALOG ~= nil
	and DOUBLOON_SOURCES.squadPayout ~= nil
	and DOUBLOON_SOURCES.islandCache ~= nil
	and TREASURE_CATALOG[CACHE_ITEM_ID] ~= nil
if not catalogsReady then
	warn(
		"[CrewQuestService] ProfileData constants missing or cache item '"
			.. CACHE_ITEM_ID
			.. "' not in TREASURE_CATALOG — the squad layer is disabled (is the M3 foundation landed?)"
	)
end

--------------------------------------------------------------------------------
-- State (session-scoped, §12.4: no schema, nothing persists). One active
-- squad quest per boat, keyed by the boat's OWNER UserId (the model name
-- "PlayerBoat_<ownerUserId>" is stable per session, BoatService :308).
--------------------------------------------------------------------------------

type SquadQuestState = {
	questId: string,
	def: SquadQuestDef,
	boardDay: number,
	boatOwnerUserId: number, -- the boat the quest rides
	crewUserIds: { number }, -- server-verified roster at accept (the participants)
	progress: number,
	islandId: string, -- digs shape: the pinned island ("" until the first dig)
	belowQuorumSince: number?, -- os.clock() the aboard count first dropped < 2
}

local activeQuestByBoatOwner: { [number]: SquadQuestState } = {}
-- Boat-owner day the squad slot was COMPLETED (blocks a same-day re-take;
-- abandon deliberately does NOT set this — the slot returns to the board,
-- §5.3 step 5).
local completedDayByBoatOwner: { [number]: number } = {}
-- Roster reverse index: userId → the boat-owner UserId whose quest they are
-- in (notify seams + join re-push). Never holds Player references.
local questByCrewUserId: { [number]: number } = {}

local CrewQuestService = {}

--------------------------------------------------------------------------------
-- M5 doubloon booster (SPEC-M4-M5-LiveOps §8.3): the island-cache doubloons
-- (§5.2 row 2, source "islandCache") are a doubloon GAIN, so the ×1.5 applies
-- while profile.boosterActiveUntil (§12.4, a REAL unix-seconds timer) is in
-- the future. The multiplier constant is consumed verbatim from the frozen
-- BOOSTER_FINE_PRINT (§8.3.1); boosters never stack (§8.3.4 — one timer
-- field; extending is MonetizationService's receipt path); dig loot-table
-- weights / drop rates are never read on any path here (§8.3.1 — the cache
-- ITEM is loot, never scaled). Round half-up so the boosted payout rounds,
-- never the base value (TradeService commitSale convention). Defensively
-- tolerant of a corrupt timer (a payout path must never throw — the §5.1
-- posture); ProfileData.migrate backfills the field on every load, so this
-- only guards pre-migration drift.
-- NOT scaled: the §5.2 squad payout (source "squadPayout") stays flat 80 —
-- §8.3.1's gain list names sale values / quest payouts / cache doubloons and
-- NOT the squad payout (named by omission next to the cache row it does
-- name), and the M5 ask scopes this service to the cache doubloons. FLAGGED
-- for the spec owner: reading "quest payouts" broadly would cover it.
--------------------------------------------------------------------------------

local function boosterMultiplier(profile: ProfileData.Profile): number
	local activeUntil = (profile :: any).boosterActiveUntil
	if type(activeUntil) ~= "number" or activeUntil <= os.time() then
		return 1
	end
	return ProductCatalog.BOOSTER_FINE_PRINT.multiplier
end

local function boostDoubloonGain(profile: ProfileData.Profile, amount: number): number
	return math.floor(amount * boosterMultiplier(profile) + 0.5)
end

--------------------------------------------------------------------------------
-- World reads (server fact — the same seams the owning services use)
--------------------------------------------------------------------------------

-- The tagged boat Model named "PlayerBoat_<userId>", or nil (CrewService's
-- findPlayerBoatModel, :204-213 — BoatService's boatsByUserId is private).
local function findPlayerBoatModel(ownerUserId: number): Model?
	local boat = workspace:FindFirstChild(BOAT_MODEL_PREFIX .. tostring(ownerUserId))
	if boat == nil or not boat:IsA("Model") then
		return nil
	end
	if not CollectionService:HasTag(boat, PLAYER_BOAT_TAG) then
		return nil
	end
	return boat
end

-- Is `root` inside `boat`'s world bounding box inflated by ABOARD_MARGIN_STUDS?
-- Model:GetBoundingBox covers the hull, seats, mast and any NPC crew rigs
-- (all boat children), so the box IS the boat; the +10 margin is §5.2's
-- spec-pinned "bounding box +10 studs". False on an unreadable box (fail
-- closed — nobody counts as aboard off a broken read).
local function isInBoatBox(boat: Model, root: BasePart): boolean
	local ok, boxCF, boxSize = pcall(function()
		return boat:GetBoundingBox()
	end)
	if not ok or boxCF == nil or boxSize == nil then
		return false
	end
	local half = boxSize / 2 + Vector3.new(ABOARD_MARGIN_STUDS, ABOARD_MARGIN_STUDS, ABOARD_MARGIN_STUDS)
	local localPos = boxCF:PointToObjectSpace(root.Position)
	return math.abs(localPos.X) <= half.X and math.abs(localPos.Y) <= half.Y and math.abs(localPos.Z) <= half.Z
end

-- The §5.2 "aboard" set, server-verified: every live Player whose
-- HumanoidRootPart is seated in or on-deck within the boat's bbox + 10
-- studs. NPCs are not Players, so they can never enter the result (§3.3:
-- NPCs never dig island tasks; §5.1: "real humans").
local function humansAboard(boat: Model?): { Player }
	local aboard: { Player } = {}
	if boat == nil or boat.Parent == nil then
		return aboard
	end
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		if root ~= nil and root:IsA("BasePart") and isInBoatBox(boat, root) then
			table.insert(aboard, player)
		end
	end
	return aboard
end

-- True when any tagged QuestBoard stand sits within BOARD_PROXIMITY_STUDS of
-- the player root (EconomyService's findTaggedStand scan, :216-220 — the
-- tagged set is one stand, so the linear scan is fine).
local function isNearQuestBoard(root: BasePart): boolean
	for _, inst in CollectionService:GetTagged(QUESTBOARD_TAG) do
		if inst:IsA("BasePart") and (root.Position - inst.Position).Magnitude <= BOARD_PROXIMITY_STUDS then
			return true
		end
	end
	return false
end

-- The acceptor's context boat: the tagged PlayerBoat they are physically
-- aboard (the §5.2 predicate covers seated + on-deck), else their own boat
-- (the name+tag seam). Nil when neither exists (no boat, no accept). When
-- several moored boats' inflated boxes contain the root (adjacent slots
-- overlap by ~6 studs at the +10 margin), the NEAREST boat's center wins —
-- a between-boats bystander must not silently adopt a neighbor's crew.
local function contextBoatFor(player: Player): Model?
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root ~= nil and root:IsA("BasePart") then
		local best: Model? = nil
		local bestDistance = math.huge
		for _, inst in CollectionService:GetTagged(PLAYER_BOAT_TAG) do
			if inst:IsA("Model") and isInBoatBox(inst :: Model, root) then
				local ok, boxCF = pcall(function()
					return (inst :: Model):GetBoundingBox()
				end)
				local distance = if ok and boxCF ~= nil then (root.Position - boxCF.Position).Magnitude else math.huge
				if distance < bestDistance then
					bestDistance = distance
					best = inst :: Model
				end
			end
		end
		if best ~= nil then
			return best
		end
	end
	return findPlayerBoatModel(player.UserId)
end

-- Boat-owner UserId from a tagged boat Model ("PlayerBoat_<userId>",
-- BoatService :308); nil when the name does not parse.
local function boatOwnerOf(boat: Model): number?
	local name = boat.Name
	if string.sub(name, 1, #BOAT_MODEL_PREFIX) ~= BOAT_MODEL_PREFIX then
		return nil
	end
	return tonumber(string.sub(name, #BOAT_MODEL_PREFIX + 1))
end

--------------------------------------------------------------------------------
-- SquadQuestState push (§5.3 step 3 "progress replicates to the crew HUD").
-- One payload shape, validated again client-side (CrewHudController). Fired
-- to every in-game roster member on accept / progress / completion /
-- abandon; on completion/abandon the payload carries the closing state once
-- and the HUD owns the closing presentation.
--------------------------------------------------------------------------------

local function statePayload(state: SquadQuestState, closingState: string?): { [string]: any }
	return {
		questId = state.questId,
		objective = state.def.objective,
		target = state.def.target,
		progress = state.progress,
		islandId = state.islandId,
		state = closingState or "active",
	}
end

local function pushQuestState(state: SquadQuestState, closingState: string?)
	local remote = squadQuestStateRemote
	if remote == nil then
		return -- unwired remote: the HUD degrades (module-top warn already fired)
	end
	local payload = statePayload(state, closingState)
	for _, userId in state.crewUserIds do
		local member = Players:GetPlayerByUserId(userId)
		if member ~= nil then
			remote:FireClient(member, payload)
		end
	end
end

--------------------------------------------------------------------------------
-- The daily squad roll (§5.1 "daily"; §9.2 step 2 determinism convention):
-- dayNumber % poolSize over the pinned rotation array. (Lives above the §5.3
-- step 1 board row, which reads today's roll for the pre-accept payload.)
--------------------------------------------------------------------------------

local function squadQuestIdForDay(dayNumber: number): string
	return SQUAD_QUEST_ROTATION[(dayNumber % #SQUAD_QUEST_ROTATION) + 1]
end

--------------------------------------------------------------------------------
-- §5.3 step 1 board row — the PRE-ACCEPT squad slot data. The slot must be
-- VISIBLE on the harbor board with its "requires 2+ crew" state before any
-- commitment (no bait, PROTOCOL §2.2 spirit) and the accept affordance must
-- have a questId to send (§5.6 step 3: "crew takes the squad quest at the
-- harbor board"). It rides the SAME SquadQuestState surface as the tracker
-- chip — the header pins that ("ShopController, from ProfileSync for the
-- daily three + SquadQuestState for the squad row") and §12.5 adds no second
-- S→C remote for it. The `board = true` marker + `board*` state names keep
-- these payloads disjoint from the tracker payloads above: CrewHudController's
-- onSquadQuestState switch has no branch for them (falls through silently)
-- and ShopController's board row consumes only these. `state` is the VIEWER'S
-- boat slot, computed from server fact (roster index, else the context boat
-- read) — zero client authority (§5.3 step 2). Fired on join, on accept /
-- completion / abandon (roster), and on the UTC-day rollover beat.
--------------------------------------------------------------------------------

-- KEEP STABLE with ShopController's board-row handler (it switches on these).
local BOARD_STATE_AVAILABLE = "boardAvailable"
local BOARD_STATE_ACTIVE = "boardActive"
local BOARD_STATE_DONE = "boardDone"

local function boardRowPayload(viewer: Player): { [string]: any }?
	if not catalogsReady then
		return nil -- squad layer down: no row renders (zero fake UI, §13.2)
	end
	local questId = squadQuestIdForDay(utcDay())
	local def = SQUAD_QUEST_CATALOG[questId]
	if def == nil then
		return nil
	end
	local rowState = BOARD_STATE_AVAILABLE
	local progress = 0
	local islandId = ""
	local boatOwnerUserId = questByCrewUserId[viewer.UserId]
	if boatOwnerUserId == nil then
		local boat = contextBoatFor(viewer)
		boatOwnerUserId = if boat ~= nil then boatOwnerOf(boat) else nil
	end
	if boatOwnerUserId ~= nil then
		local questState = activeQuestByBoatOwner[boatOwnerUserId]
		if questState ~= nil then
			rowState = BOARD_STATE_ACTIVE
			progress = questState.progress
			islandId = questState.islandId
		elseif completedDayByBoatOwner[boatOwnerUserId] == utcDay() then
			rowState = BOARD_STATE_DONE
		end
	end
	return {
		board = true,
		state = rowState,
		questId = questId,
		objective = def.objective,
		target = def.target,
		progress = progress,
		islandId = islandId,
		minCrew = MIN_CREW_HUMANS,
		payoutEach = SQUAD_PAYOUT_EACH,
	}
end

local function pushBoardRow(viewer: Player)
	local remote = squadQuestStateRemote
	if remote == nil then
		return -- unwired remote: the board row degrades (module-top warn fired)
	end
	local payload = boardRowPayload(viewer)
	if payload ~= nil then
		remote:FireClient(viewer, payload)
	end
end

--------------------------------------------------------------------------------
-- Completion + payout (§5.2 row 1, §5.3 step 4). Participants = the accept
-- roster, still in-game at completion. Each payout: mutate → fireSync →
-- DoubloonDelta(newTotal, "squadPayout") — the covenant order, per player.
-- Telemetry fires per participant (§12.3 SquadQuestCompleted).
--------------------------------------------------------------------------------

local function paySquadPayout(player: Player)
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return -- not loaded / left: VOID, not rejected (EconomyService :35 posture)
	end
	-- NOT booster-scaled (see the M5 block above): the §5.2 squad payout stays
	-- flat — flagged for the spec owner.
	profile.doubloons += SQUAD_PAYOUT_EACH
	ProfileService.fireSync(player) -- STRICTLY first (PROTOCOL §5.1 covenant)
	doubloonDeltaRemote:FireClient(player, profile.doubloons, DOUBLOON_SOURCES.squadPayout.id)
end

local function completeQuest(state: SquadQuestState)
	local participants = 0
	for _, userId in state.crewUserIds do
		local member = Players:GetPlayerByUserId(userId)
		if member ~= nil then
			participants += 1
			paySquadPayout(member)
		end
	end
	-- §12.3: one SquadQuestCompleted per participant (fired AFTER the payouts'
	-- sync→delta pairs land, mirroring main.server.lua's after-the-pair hook
	-- ordering note :193-198).
	for _, userId in state.crewUserIds do
		local member = Players:GetPlayerByUserId(userId)
		if member ~= nil then
			Telemetry.push(
				Telemetry.newSquadQuestCompleted(member.UserId, state.questId, SQUAD_PAYOUT_EACH, participants)
			)
		end
	end

	-- The daily squad slot is consumed for this boat (§5.1 "1 ... daily").
	completedDayByBoatOwner[state.boatOwnerUserId] = state.boardDay
	for _, userId in state.crewUserIds do
		questByCrewUserId[userId] = nil
	end
	activeQuestByBoatOwner[state.boatOwnerUserId] = nil

	pushQuestState(state, "completed")
	-- The roster's board row flips to done-today (the slot is per boat, §5.1 —
	-- other viewers' rows are untouched).
	for _, userId in state.crewUserIds do
		local member = Players:GetPlayerByUserId(userId)
		if member ~= nil then
			pushBoardRow(member)
		end
	end
	print(
		string.format(
			"[CrewQuestService] squad quest '%s' complete — %d doubloons to each of %d participants",
			state.questId,
			SQUAD_PAYOUT_EACH,
			participants
		)
	)
end

-- Abandon (§5.3 step 5): the crew scattered — no partial reward, the slot
-- returns to the board (completedDayByBoatOwner stays unset, so the quest
-- may be re-taken today).
local function abandonQuest(state: SquadQuestState)
	for _, userId in state.crewUserIds do
		questByCrewUserId[userId] = nil
	end
	activeQuestByBoatOwner[state.boatOwnerUserId] = nil
	pushQuestState(state, "abandoned")
	-- §5.3 step 5: the slot RETURNS to the board — the roster's row flips back
	-- to available so a re-take is visible without a rejoin.
	for _, userId in state.crewUserIds do
		local member = Players:GetPlayerByUserId(userId)
		if member ~= nil then
			pushBoardRow(member)
		end
	end
	print(
		string.format(
			"[CrewQuestService] squad quest '%s' abandoned (crew scattered %ds with <2 aboard) — no partial reward",
			state.questId,
			ABANDON_GRACE_SECONDS
		)
	)
end

--------------------------------------------------------------------------------
-- Objective progress (server-only notify seams — the integrator wires them;
-- the client NEVER reports progress, §5.3 step 3 / §9.2 step 4 posture).
-- Every seam: validate → resolve the caller's active quest via the roster
-- index → fail silent.
--------------------------------------------------------------------------------

local function activeQuestFor(player: Player): SquadQuestState?
	local boatOwnerUserId = questByCrewUserId[player.UserId]
	if boatOwnerUserId == nil then
		return nil
	end
	return activeQuestByBoatOwner[boatOwnerUserId]
end

local function addProgress(state: SquadQuestState, increment: number)
	if state.progress >= state.def.target then
		return
	end
	state.progress = math.min(state.def.target, state.progress + increment)
	pushQuestState(state) -- §5.3 step 3: progress replicates to the crew HUD
	if state.progress >= state.def.target then
		completeQuest(state)
	end
end

-- "IslandService dig" — one validated dig by a crew member (the integrator
-- bridges from the existing setDigListener bridge, main.server.lua :205-207).
-- `successful` follows QuestService.notifyDig's contract (:782-791): the
-- §5.1 shape says "digs" (not "successful digs", unlike dig_three_cherry), so
-- any validated dig counts either way; nil = counted. The first crew dig
-- pins quest.islandId; digs at other islands never count ("at one island").
function CrewQuestService.notifyDig(player: Player, islandId: unknown, successful: unknown)
	if type(islandId) ~= "string" or not ISLAND_IDS[islandId] then
		return
	end
	if successful ~= nil and type(successful) ~= "boolean" then
		return
	end
	local state = activeQuestFor(player)
	if state == nil then
		return
	end
	if state.def.shape == "task" and state.def.taskId == "petal_box" then
		-- No petal_box prop exists in live gameplay: a successful Cherry Blossom
		-- dig fulfills the objective so 100% of rolled squad quests are completable.
		if islandId == "cherry_blossom" and successful ~= false then
			addProgress(state, 1)
		end
		return
	end
	if state.def.shape ~= "digs" then
		return
	end
	if state.islandId == "" then
		state.islandId = islandId -- first crew dig pins the island
	elseif state.islandId ~= islandId then
		return -- a dig off the pinned island is not quest progress
	end
	addProgress(state, 1)
end

-- "CombatService (M2 interface)" — one won pirate ambush, credited to the
-- attacked boat's owner (CombatService :957-979 resolves the player). The
-- objective's condition is evaluated HERE: ≥2 humans aboard the quest boat
-- at the win (§5.1 "with 2+ aboard") — an ambush won solo never counts.
function CrewQuestService.notifyAmbushWon(player: Player)
	local state = activeQuestFor(player)
	if state == nil or state.def.shape ~= "ambush" then
		return
	end
	local boat = findPlayerBoatModel(state.boatOwnerUserId)
	if #humansAboard(boat) < MIN_CREW_HUMANS then
		return -- survived without the 2+ aboard the shape requires: no progress
	end
	addProgress(state, 1)
end

-- "island task script" — the petal-box delivery (§5.1 shape 3). The whole
-- crew must be aboard at the delivery: every roster member still in-game
-- satisfies the §5.2 aboard predicate on the quest boat. The petal-box prop
-- was never built (QuestService :926-934) — this seam stays progress-inert
-- until the task script wires it; unknown taskIds drop silently.
function CrewQuestService.notifyTaskCompleted(player: Player, taskId: unknown)
	if type(taskId) ~= "string" then
		return
	end
	local state = activeQuestFor(player)
	if state == nil or state.def.shape ~= "task" or state.def.taskId ~= taskId then
		return
	end
	local boat = findPlayerBoatModel(state.boatOwnerUserId)
	local aboardByUserId: { [number]: boolean } = {}
	for _, member in humansAboard(boat) do
		aboardByUserId[member.UserId] = true
	end
	for _, userId in state.crewUserIds do
		local member = Players:GetPlayerByUserId(userId)
		-- A roster member who left the server no longer blocks completion (the
		-- crew that remains finishes what it can — the §5.3 step 5 scatter rule
		-- is the watchdog's job, not the objective's).
		if member ~= nil and not aboardByUserId[userId] then
			return -- the whole crew is not aboard: no progress (fail silent)
		end
	end
	addProgress(state, 1)
end

--------------------------------------------------------------------------------
-- §5.2 row 2 — the island loot cache. Fired from the island-task completion
-- hooks (the QuestService-bound §6.3 hooks + the petal-box script): every
-- crew member ABOARD the completer's boat at that moment receives 1 cache
-- item + 25 doubloons ("all aboard share island loot", PLAN §5 line 56).
-- The completer earns their own §6.3/task reward upstream; the cache is the
-- sharing vector to whoever is aboard. No squad quest needs to be active
-- (§5.2 scopes the row to "on island-task completion", not to squad state).
-- No telemetry: §12.3 defines no cache event (QuestService §6.3 precedent,
-- init.luau :499-506). Per-player covenant order holds for every recipient.
--------------------------------------------------------------------------------

-- Server-authoritative merge into the treasureInventory ARRAY (never a dict,
-- CONTRACT §1) — QuestService's helper verbatim (:477-485).
local function mergeTreasure(profile: ProfileData.Profile, itemId: string)
	for _, stack in ipairs(profile.treasureInventory) do
		if stack.itemId == itemId then
			stack.count += 1
			return
		end
	end
	table.insert(profile.treasureInventory, { itemId = itemId, count = 1 })
end

function CrewQuestService.notifyIslandTaskCompleted(player: Player, islandId: unknown)
	if not catalogsReady then
		return
	end
	if islandId ~= nil and (type(islandId) ~= "string" or not ISLAND_IDS[islandId]) then
		return
	end
	-- Context boat (the §5.2 predicate): a passenger completer is aboard the
	-- CREW's boat — the cache share must key off that boat's roster, not the
	-- completer's own (an owner-id lookup is nil for passengers).
	local boat = contextBoatFor(player)
	if boat == nil then
		return -- no boat, no crew, no cache
	end
	for _, member in humansAboard(boat) do
		local profile = ProfileService.getProfile(member)
		if profile ~= nil then
			mergeTreasure(profile, CACHE_ITEM_ID)
			-- M5 booster (§8.3.1): cache doubloons are a named gain surface —
			-- the cache ITEM above is loot and is never scaled.
			profile.doubloons += boostDoubloonGain(profile, CACHE_DOUBLOONS)
			ProfileService.fireSync(member) -- STRICTLY first (PROTOCOL §5.1 covenant)
			doubloonDeltaRemote:FireClient(member, profile.doubloons, DOUBLOON_SOURCES.islandCache.id)
		end
	end
end

--------------------------------------------------------------------------------
-- AcceptSquadQuest (C→S, §12.5). Validation per the ACCEPT VALIDATION
-- PATTERN in the header — every failure is SILENT (§5.6 step 3 negative
-- test, PROTOCOL §5.1); §12.3 defines no reject event for this remote.
--------------------------------------------------------------------------------

local function onAcceptSquadQuest(player: Player, ...)
	if select("#", ...) ~= 1 then
		return -- payload is exactly (questId: string), §12.5
	end
	local questId = select(1, ...)
	if type(questId) ~= "string" then
		return
	end
	if not catalogsReady then
		return
	end

	-- Check 2: questId is TODAY'S roll (the squad slot's catalog, §12.5).
	local today = utcDay()
	if questId ~= squadQuestIdForDay(today) then
		return
	end
	local def = SQUAD_QUEST_CATALOG[questId]
	if def == nil then
		return
	end

	-- Check 4: the acceptor is at the board (≤15 studs, §12.5).
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root == nil or not root:IsA("BasePart") then
		return
	end
	if not isNearQuestBoard(root) then
		return
	end

	-- Check 3: the context boat exists.
	local boat = contextBoatFor(player)
	if boat == nil then
		return
	end
	local boatOwnerUserId = boatOwnerOf(boat)
	if boatOwnerUserId == nil then
		return
	end

	-- Check 6: one squad quest per boat per day (§5.1); abandoned slots have
	-- returned to the board and may be re-taken (§5.3 step 5).
	if activeQuestByBoatOwner[boatOwnerUserId] ~= nil then
		return
	end
	if completedDayByBoatOwner[boatOwnerUserId] == today then
		return
	end

	-- Check 5: ≥2 real humans in this boat's crew, server-verified (§5.3
	-- step 2). The acceptor counts as their context boat's crew even while at
	-- the board — the shipped geometry forces it (header, check 5); every
	-- solo configuration still fails (crew 1).
	local crewUserIds: { number } = {}
	local seen: { [number]: boolean } = {}
	for _, member in humansAboard(boat) do
		if not seen[member.UserId] then
			seen[member.UserId] = true
			table.insert(crewUserIds, member.UserId)
		end
	end
	if not seen[player.UserId] then
		table.insert(crewUserIds, player.UserId)
	end
	if #crewUserIds < MIN_CREW_HUMANS then
		return
	end

	local state: SquadQuestState = {
		questId = questId,
		def = def,
		boardDay = today,
		boatOwnerUserId = boatOwnerUserId,
		crewUserIds = crewUserIds,
		progress = 0,
		islandId = "",
		belowQuorumSince = nil,
	}
	activeQuestByBoatOwner[boatOwnerUserId] = state
	for _, userId in crewUserIds do
		questByCrewUserId[userId] = boatOwnerUserId
	end

	-- §12.3: SquadQuestAccepted(questId, crewSize) — acceptor's envelope.
	Telemetry.push(Telemetry.newSquadQuestAccepted(player.UserId, questId, #crewUserIds))
	pushQuestState(state) -- the crew HUD tracker chip populates
	-- The roster's board row flips to the live quest (§5.3 step 1 stays truthful).
	for _, userId in crewUserIds do
		local member = Players:GetPlayerByUserId(userId)
		if member ~= nil then
			pushBoardRow(member)
		end
	end
	print(
		string.format(
			"[CrewQuestService] squad quest '%s' accepted for PlayerBoat_%d (crew %d)",
			questId,
			boatOwnerUserId,
			#crewUserIds
		)
	)
end

if acceptSquadQuestRemote ~= nil then
	acceptSquadQuestRemote.OnServerEvent:Connect(onAcceptSquadQuest)
end

--------------------------------------------------------------------------------
-- Abandon watchdog (§5.3 step 5): fewer than MIN_CREW_HUMANS roster members
-- aboard (the §5.2 predicate) continuously for ABANDON_GRACE_SECONDS → the
-- quest returns to the board, no partial reward. Runs at 1 Hz; the boat
-- despawning (owner left / wreck cleanup) reads as aboard 0 and lets the
-- grace window elapse like any other scatter.
--------------------------------------------------------------------------------

local watchAccumulator = 0
-- The UTC day the board rows were last pushed for; when it flips, every
-- boat's completed-today block and every board row free (§5.1 daily slot).
local boardRowDay = utcDay()

local DIG_ISLAND_EXEMPT_MARGIN = 60 -- studs outside shoreline rect while digging ashore

local function isAnyRosterMemberOnTargetIsland(state: SquadQuestState): boolean
	local targetIsland = state.islandId
	for _, userId in state.crewUserIds do
		local member = Players:GetPlayerByUserId(userId)
		if member == nil then
			continue
		end
		local character = member.Character
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		if root == nil or not root:IsA("BasePart") then
			continue
		end
		for _, shore in WorldConfig.ISLAND_SHORELINES do
			if shore.islandId == "harbor" then
				continue
			end
			if targetIsland ~= "" and shore.islandId ~= targetIsland then
				continue
			end
			if WorldConfig.distanceToShore(root.Position, shore) <= DIG_ISLAND_EXEMPT_MARGIN then
				return true
			end
		end
	end
	return false
end

local function stepWatchdog()
	for boatOwnerUserId, state in activeQuestByBoatOwner do
		-- Exempt squad_digs_together from the 60s aboard-watchdog while crew
		-- members are ashore on the target island digging.
		if state.def.shape == "digs" and isAnyRosterMemberOnTargetIsland(state) then
			state.belowQuorumSince = nil
			continue
		end
		local boat = findPlayerBoatModel(boatOwnerUserId)
		local rosterAboard = 0
		for _, member in humansAboard(boat) do
			if questByCrewUserId[member.UserId] == boatOwnerUserId then
				rosterAboard += 1
			end
		end
		if rosterAboard >= MIN_CREW_HUMANS then
			state.belowQuorumSince = nil
		elseif state.belowQuorumSince == nil then
			state.belowQuorumSince = os.clock()
		elseif os.clock() - state.belowQuorumSince >= ABANDON_GRACE_SECONDS then
			abandonQuest(state)
		end
	end
end

RunService.Heartbeat:Connect(function(dt: number)
	watchAccumulator += dt
	if watchAccumulator >= ABANDON_CHECK_INTERVAL then
		watchAccumulator = 0
		if next(activeQuestByBoatOwner) ~= nil then
			stepWatchdog()
		end
		-- §5.1 daily slot: when the UTC day rolls over, the squad roll changes
		-- and yesterday's completed-today blocks free — re-push the board row
		-- so open boards render today's quest without a rejoin.
		local today = utcDay()
		if today ~= boardRowDay then
			boardRowDay = today
			for _, player in Players:GetPlayers() do
				pushBoardRow(player)
			end
		end
	end
end)

--------------------------------------------------------------------------------
-- Player lifecycle: the roster reverse index must track joins/leaves so the
-- notify seams and the HUD re-push keep working across a rejoin (the quest
-- itself is session-scoped and survives a non-owner member's rejoin; a
-- leaving OWNER's boat despawns and the watchdog abandons within the grace
-- window, §5.3 step 5).
--------------------------------------------------------------------------------

local function relinkPlayer(player: Player)
	for boatOwnerUserId, state in activeQuestByBoatOwner do
		for _, userId in state.crewUserIds do
			if userId == player.UserId then
				questByCrewUserId[player.UserId] = boatOwnerUserId
				-- §5.3 step 3: a rejoined crew member re-receives the live state.
				pushQuestState(state)
				return
			end
		end
	end
end

local function onPlayerAdded(player: Player)
	relinkPlayer(player)
	-- §5.3 step 1: a joining player gets the squad board row (any crew member
	-- can open the harbor board and read the slot before committing).
	pushBoardRow(player)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end

Players.PlayerRemoving:Connect(function(player: Player)
	questByCrewUserId[player.UserId] = nil
	-- The player's session-scoped records die with them; an active quest they
	-- own keeps running until the watchdog abandons it (their boat despawns →
	-- roster aboard drops → the 60 s grace elapses).
end)

--------------------------------------------------------------------------------
-- Server-only reads for the integrator's board panel (the squad slot row's
-- "requires 2+ crew" state, §5.3 step 1) — pure reads, no state touched.
--------------------------------------------------------------------------------

-- Today's squad quest id + its frozen def (id or nil when disabled).
function CrewQuestService.getSquadQuestForDay(day: number): (string?, SquadQuestDef?)
	if not catalogsReady then
		return nil, nil
	end
	local questId = squadQuestIdForDay(day)
	return questId, SQUAD_QUEST_CATALOG[questId]
end

-- The live quest riding a player's crew, for board/HUD-adjacent consumers.
function CrewQuestService.getActiveQuestForPlayer(player: Player): SquadQuestState?
	return activeQuestFor(player)
end

print(
	"[CrewQuestService] squad layer online: 1 squad slot on the harbor board (daily roll "
		.. table.concat(SQUAD_QUEST_ROTATION, "/")
		.. "), payouts "
		.. SQUAD_PAYOUT_EACH
		.. "/each + cache "
		.. CACHE_DOUBLOONS
		.. "+1 "
		.. CACHE_ITEM_ID
		.. ", abandon "
		.. ABANDON_GRACE_SECONDS
		.. "s"
)

table.freeze(CrewQuestService)
return CrewQuestService
