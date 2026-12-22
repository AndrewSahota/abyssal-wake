--!strict
-- ProfileService: session-locked DataStore v2 profile persistence.
--
-- Verbatim port of alchemy-alley src/server/ProfileService/init.luau
-- (CONTRACT.md §3.3). All lock/autosave/retry/memory-mode behavior is
-- carried over unchanged:
--   claim   -> atomic UpdateAsync that takes the lock if it is absent, ours, or
--              stale (older than LOCK_STALE_SECONDS); otherwise retries.
--   reclaim -> one global heartbeat loop re-asserts every held lock every 30s.
--   release -> a single UpdateAsync that writes the final data AND clears the
--              lock, so a successful final write IS the release. Release is
--              never issued while data is unsaved.
--
-- Load policy: retry the claim until 60s total, then kick the player — never
-- an infinite spawn wait.
-- Save-failure policy: retry 3x at 5s backoff, then HOLD the lock and keep
-- retrying in the background. Autosave failures keep the lock and retry.
-- Exactly ONE autosave loop exists (60s interval) plus one global 30s
-- lock-refresh heartbeat (that heartbeat is the "30s retry-reclaim", not a
-- second autosave timer).
--
-- Remote creation is NOT this module's job: server/main.server.lua creates
-- ReplicatedStorage.Remotes and every RemoteEvent before requiring services;
-- this module only ever WaitForChild's them (CONTRACT.md §3.1/§4).
--
-- FTUE: when a profile loads this module fires ProfileSync (full state) and
-- then DoubloonDelta(amount, "starter") to that player — sync BEFORE delta,
-- always, on every path (load, memory-mode, sell) so the client's chime rule
-- (latest ProfileSync shows doubloons == amount) can hold.
--
-- M3 (SPEC-M3 §2.3/§2.4): sanitize runs migrate() first — the v2 branch
-- backfills the §2.2 fields on every older payload — then extends the same
-- fail-silent coercion rules to the new fields. Load/lock/save behavior is
-- unchanged; the source enum is the frozen §11.3 union (ProfileData).
--
-- F1 extraction #10: the §2.4/§12.4 sanitizer moved VERBATIM to
-- Shared/ProfileSanitize (it needs ProfileData's registries for the
-- unknown-key filters and ProductCatalog's RECEIPT_LEDGER_CAP for the
-- receiptLedger cap). This module aliases ProfileSanitize.sanitize as the
-- sanitizeProfile local, so every call site below is unchanged.
--
-- M5 (SPEC-M4-M5-LiveOps §12.4/§12.3): profile.lastSeen (the v3 field whose
-- default/backfill ProfileData owns) is stamped os.time() on every successful
-- load, and SessionEnded(durationSeconds) pushes on PlayerRemoving — both ride
-- the Shared/Telemetry queue drained by the M5 AnalyticsService transport.
-- Day2Return is NOT fired here: QuestService's daily-layer join gap already
-- emits it (derivation QuestService/init.luau:667-673, emission :782-784) and
-- duplicating it would double-count. Joined (SPEC-M5-Telemetry-Schema §1.2 row 1; §12.2 item 1 —
-- all 6 canonical events fire through the Shared/Telemetry queue, not
-- print-to-log) pushes on BOTH load paths after the sync/delta pair, keeping
-- the M1 print-to-log convention alongside (the FirstSale emitter's posture,
-- TradeService/init.luau:188-199). The §12.4 v3 fields are sanitized by
-- Shared/ProfileSanitize (fail-silent coercions, same posture as the §2.4 v2
-- block) — the receipt ledger cap is consumed from ProductCatalog there,
-- never restated (CONTRACT §3.2).
--
-- C1 SESSION-LOCK HARDENING (audit findings #1-#4):
--   * Lease margin (fix #2): LOCK_STALE_SECONDS is 3x RECLAIM_INTERVAL, not
--     equal to it — a stale threshold of one heartbeat period let a single
--     failed refresh age a live lease out to stealable; the heartbeat also
--     retries a failed refresh within the same cycle now.
--   * In-flight loads (fix #3): loads inside their claim loop are tracked in
--     pendingLoads so BindToClose cancels/finishes them and PlayerRemoving
--     aborts them (a won claim is released without join-time stamps).
--   * Durability seam (fix #1): forceSave(player) enqueues one save THROUGH
--     the per-session queue and yields until it confirms, returning whether
--     the DataStore write actually succeeded. Paid grants confirm only after
--     it returns true (MonetizationService.processReceipt).
--   * Write-health seam (fix #4): isWriteSuspended(player) is true exactly
--     while a live session has lockLost set and its data not yet reclaimed.
--     While true, writes are suspended. Reclaim no longer wholesale-replaces
--     session.data: it merges the store's copy INTO the live tables in place
--     (C-4 remainder, mergeInto below), so dict-shaped references handed out
--     via getProfile survive — but their CONTENT is adopted from the store,
--     and writes made while suspended never persist. Money paths check it
--     before mutating (MonetizationService.processReceipt, EconomyService's
--     purchase/wage commits, Phase 1 PC2); getProfile's return behavior is
--     unchanged.

local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
-- F1 extraction #10: the §2.4/§12.4 sanitizer lives in Shared/ProfileSanitize
-- (moved verbatim; it consumes ProfileData's registries for the unknown-key
-- filters and ProductCatalog's RECEIPT_LEDGER_CAP for the §8.5 step 4
-- keep-the-last-cap receiptLedger policy — never restated).
local ProfileSanitize = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileSanitize"))

-- SPEC-M4-M5-LiveOps §12.3 — SessionEnded rides the same Shared/Telemetry
-- queue every other server emitter pushes into; the backend transport is the
-- M5 AnalyticsService wrapper (Telemetry.flush() is its drain-and-return seam).
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))

-- Issue #17 admin pin — the shared single source (5 call sites, C-19 → C-21).
local AdminUsers = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("AdminUsers"))

-- C-4 remainder (Phase 1 PC2) / C1 fix #4 pure core, extracted verbatim to
-- Shared-testable pure Luau (SessionMerge.spec coverage via ProfileSanitize.spec):
-- deepCopy / isArrayShaped / mergeInto and the isWriteSuspended core.
local SessionMerge = require(script.SessionMerge)

----------------------------------------------------------------------
-- Constants
----------------------------------------------------------------------

local DATASTORE_NAME = "KrakenSeas_Profiles_v1"
local KEY_PREFIX = "Player_"
local RECLAIM_INTERVAL = 30 -- global heartbeat cadence ("30s retry-reclaim")
-- C1 audit fix #2 (lease margin) + M1 reclaim-window fix (kick budget): the
-- stale threshold must satisfy two competing budgets at once.
--   * Reclaim window: a crashed server's lock must become claimable strictly
--     BEFORE a rejoining player's LOAD_TIMEOUT_SECONDS (60s) kick, or the
--     rejoin can never reclaim and the player is kicked with the data
--     stranded under a dead lease. At 45s the strict `>` in tryClaim first
--     admits the stale lock at crash + ~46s; any rejoin's kick deadline is
--     rejoin + 60s, always past crash + 60s, so ~14s of claim-retry budget
--     (CLAIM_RETRY_SECONDS cadence) survives inside the kick window. (The
--     old 90s = 3x cadence failed this: claimable only at crash + 60..90s,
--     at or past the kick.)
--   * Lease margin: the threshold must still exceed one heartbeat period
--     with margin so a failed refresh cannot age a LIVE lease out to
--     stealable (the C-4 finding #2 concern). 45s = 1.5x the cadence leaves
--     only half a period of raw margin, so that margin now rests on the
--     same-cycle refresh retries below (HEARTBEAT_REFRESH_TRIES attempts at
--     HEARTBEAT_RETRY_WAIT spacing): a live lease ages past 45s only when
--     refreshing fails across two consecutive full heartbeat cycles
--     including all in-cycle retries — sustained DataStore failure, not one
--     dropped write (one cycle of failure still leaves ~15s of margin).
local LOCK_STALE_SECONDS = RECLAIM_INTERVAL * 1.5
local HEARTBEAT_REFRESH_TRIES = 3 -- same-cycle retries for a failed lock refresh
local HEARTBEAT_RETRY_WAIT = 2 -- seconds between those same-cycle refresh retries
local LOAD_TIMEOUT_SECONDS = 60 -- kick threshold for an unresolved claim
local CLAIM_RETRY_SECONDS = 2 -- delay between claim attempts while loading
local SAVE_RETRIES = 3 -- extra attempts after the first save failure
local SAVE_RETRY_BACKOFF = 5 -- seconds between those attempts
local BACKGROUND_RETRY_SECONDS = 10 -- cadence of the background hold-the-lock retry
local AUTOSAVE_INTERVAL = 60 -- the one and only autosave loop
local SHUTDOWN_BUDGET = 25 -- BindToClose headroom inside Roblox's ~30s window
local SHUTDOWN_POLL_SECONDS = 0.25 -- BindToClose drain-loop cadence
-- C2 audit fix #9: the read-only RequestSync remote replies with a FULL
-- ProfileSync payload on every firing, so it is rate-limited per player (the
-- vault's remote pattern: rate -> arg count -> validators -> handler).
local REQUEST_SYNC_MIN_INTERVAL = 1.5 -- seconds between served requests per player -- TUNE HERE AT PLAYTEST

----------------------------------------------------------------------
-- Types (CONTRACT.md §1 schema)
----------------------------------------------------------------------

export type TreasureEntry = {
	itemId: string,
	count: number,
}

export type Upgrades = {
	boatTier: number,
	sailsTier: number,
	cannonTier: number,
	crewLevel: number,
	-- SPEC-M3 §2.2 (schema v2):
	ramTier: number, -- 0–2, combat track (§4.2)
	dockTier: number, -- 1–3, mooring slots + recall (§4.3)
	museumWing: number, -- 0–2, display capacity (§4.3/§8.2)
	crewQuarters: number, -- 0–3, NPC cap (§4.3/§4.4)
	figurehead: string, -- equipped figurehead id; cosmetic ONLY (§2.1)
}

-- SPEC-M3 §2.2 (schema v2) state tables.
export type DailyState = {
	boardDay: number, -- UTC day the quest board was rolled (§9.2)
	questIds: { string }, -- 3 rolled catalog ids; {} until the first roll
	progress: { [string]: number },
	claimed: { [string]: true },
	freeMapDay: number, -- UTC day the free marked chart is valid (§9.5)
	freeMapIsland: string, -- islandId or "" (§2.4 closed set)
	freeMapUsed: boolean,
}

export type WagesState = {
	paidThroughDay: number, -- UTC day-rate dedup (§4.4)
}

export type StreakRepairState = {
	offerDay: number, -- repair-offer window (§9.4)
	previousStreak: number, -- streak value a paid repair restores
}

-- SPEC-M4-M5-LiveOps §12.4 (schema v3) state shapes — structurally identical
-- to ProfileData's OwnedCosmetic / EquippedCosmetic / CratePityState (§12.4);
-- this module keeps its own type block (the TreasureEntry precedent above).
export type OwnedCosmetic = {
	itemId: string, -- ProductCatalog cosmetic id (§8.2/§9.2 launch set)
	acquiredAt: number, -- unix seconds (os.time() at grant, §8.5)
}

export type EquippedCosmetic = {
	slot: string, -- ProductCatalog/Telemetry CosmeticSlot (§8.6)
	itemId: string,
}

export type CratePityState = {
	rollsSinceLegendary: number, -- >= CRATE legendaryForcedAt ⇒ forced (§9.3.3)
	rollsSinceMythic: number, -- >= CRATE mythicForcedAt ⇒ forced Mythic (§9.3.4)
	totalCratesOpened: number, -- lifetime crate count (§9.3.1)
}

export type Profile = {
	schemaVersion: number,
	doubloons: number,
	upgrades: Upgrades,
	treasureInventory: { TreasureEntry }, -- array, never a dict (DataStore-safe)
	questFlags: { [string]: true }, -- set-semantics
	stats: {
		digs: number,
		sells: number,
	},
	streakDays: number,
	lastActiveDay: number,
	-- SPEC-M3 §2.2 additions (schema v2):
	figureheadsOwned: { [string]: true }, -- owned purchasable figureheads; "none" never stored
	pityCounters: { [string]: number }, -- PITY_REGISTRY.tracked keys only (§7.4)
	mapsOwned: { [string]: true }, -- chart ids per CHART_CATALOG (§5.2)
	collection: { [string]: true }, -- museum uniques (§8)
	daily: DailyState,
	wages: WagesState,
	streakRepair: StreakRepairState,
	streakGraceLastDay: number, -- once-per-7-days grace token (§9.4)
	-- SPEC-M4-M5-LiveOps §12.4 additions (schema v3). Grants arrive ONLY via
	-- ProcessReceipt (§8.5); ProcessReceipt never changes the doubloon
	-- balance, so no purchase path fires DoubloonDelta (§8.5 step 5). Shapes
	-- mirror ProfileData's OwnedCosmetic/EquippedCosmetic/CratePityState
	-- (§12.4); sanitizeProfile coerces every one of these (fail-silent, §2.4
	-- posture), and lastSeen is stamped os.time() on every successful load.
	ownedCosmetics: { OwnedCosmetic }, -- array, DataStore-safe (§12.4)
	equippedCosmetics: { EquippedCosmetic }, -- array of {slot, itemId} (§12.4)
	vip: boolean, -- §8.2 VIP Pass; social-only boundary rules §10.1/§10.2
	boosterActiveUntil: number, -- unix seconds; 0 = none — a REAL timer (§8.3.3)
	boostersThisWeek: number, -- cap 3/week (§8.2/§8.3.5), Friday 00:00 UTC reset
	cratesThisWeek: number, -- cap 3/week (§9.2), same clock as events (§8.3.2)
	styleVouchers: number, -- §9.2 non-currency duplicate compensation (bare count)
	pity: CratePityState, -- §9.3 crate pity (distinct from pityCounters §7.4)
	receiptLedger: { string }, -- last ≤512 ReceiptIds; idempotency (§8.5 step 4)
	lastSeen: number, -- unix seconds; backs Day2Return (§1.2 row 6); stamped on load
}

type Lock = {
	jobId: string,
	ts: number,
}

type StoredEntry = {
	data: Profile?,
	lock: Lock?,
}

type Session = {
	userId: number,
	startedAt: number, -- unix seconds of the load — SessionEnded duration base (§12.3)
	key: string,
	data: Profile,
	memory: boolean, -- DataStore unavailable (Studio without API access): no persistence, no locks
	closed: boolean, -- final save + release completed (or memory-mode session ended)
	releasing: boolean, -- final save+release in progress; autosave stays off
	lockLost: boolean, -- another server holds the lock; writes are blocked
	warnedLost: boolean,
	retrying: boolean, -- background retry task active
	cancelRequested: boolean, -- C1 fix #3: leave/shutdown asked the claim loop to abort
	-- H1 durability fix: bumped on every reclaim adopt AND on every
	-- finalSaveAndRelease. forceSave captures it at enqueue so its in-job
	-- closed-branch proof (below) can tell "the final release write carried
	-- the enqueue-time data" from "the release raced us / an adopt changed
	-- the data after we captured — persistence unproven".
	dataGeneration: number,
	queue: { [number]: () -> () },
	pumping: boolean,
}

----------------------------------------------------------------------
-- State
----------------------------------------------------------------------

local sessions: { [number]: Session } = {}
-- C1 audit fix #3: loads that have started but not yet registered a session
-- (still inside their claim loop). BindToClose and PlayerRemoving consult
-- this map alongside `sessions` — before it existed, a player joined inside
-- the up-to-60s claim window was invisible to shutdown: a won lock sat
-- abandoned (reclaimable only after stale) and the load-time stamps were lost.
local pendingLoads: { [number]: Session } = {}
local remoteCache: { [string]: RemoteEvent } = {}
local remotesFolder: Instance? = nil
-- C2 audit fix #9: last-SERVED RequestSync timestamps, keyed by userId
-- (os.clock seconds; the RequestSync handler below consults it). A stale
-- entry for a departed player is harmless and bounded — one number per
-- userId — and PlayerRemoving clears it anyway (below).
local lastSyncServedAt: { [number]: number } = {}

local dataStore: DataStore? = nil
do
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore(DATASTORE_NAME)
	end)
	if ok and store ~= nil then
		dataStore = store :: DataStore
	else
		-- Studio with API access off lands here: run memory-only instead of
		-- failing every load and kicking everyone.
		warn("[ProfileService] DataStore unavailable; running memory-only: " .. tostring(store))
	end
end

-- game.JobId is "" in Studio; synthesize a stable per-server session id.
local JOB_ID = if game.JobId ~= "" then game.JobId else "studio-" .. HttpService:GenerateGUID(false)

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------

local function deepCopy(value: any): any
	return SessionMerge.deepCopy(value)
end

-- C-4 remainder (Phase 1 PC2): the array-shape heuristic and the deep-merge
-- rules live in SessionMerge (moved verbatim; see its header for the full
-- contract). The reclaim adopt below (heartbeatJob) merges the sanitized
-- store copy INTO the live session.data in place, so the nested dict tables
-- getProfile handed out keep their identity while their content is adopted.
local function mergeInto(existing: { [any]: any }, incoming: { [any]: any }): ()
	SessionMerge.mergeInto(existing, incoming)
end

local function getRemotesFolder(): Instance
	if remotesFolder == nil then
		remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
	end
	return remotesFolder
end

local function getRemote(name: string): RemoteEvent
	local cached = remoteCache[name]
	if cached == nil then
		cached = getRemotesFolder():WaitForChild(name) :: RemoteEvent
		remoteCache[name] = cached
	end
	return cached
end

local function fireProfileSync(player: Player, profile: Profile)
	-- Full state on every send, same wire encoding as the DataStore.
	getRemote("ProfileSync"):FireClient(player, deepCopy(profile))
end

-- (player, amount, source) — the old CoinDelta's middle `delta` argument is
-- DELETED, not renamed (CONTRACT.md §3.3/§4). amount = the NEW total.
-- source is one of ProfileData.DOUBLOON_SOURCES (the canonical §11.3 union —
-- emitters reference the frozen constant, never raw strings, §11.3 rule 4).
local function fireDoubloonDelta(player: Player, amount: number, source: string)
	getRemote("DoubloonDelta"):FireClient(player, amount, source)
end

-- Serialize every DataStore operation for one key through a per-session queue
-- so claim / heartbeat / autosave / release never interleave.
local function enqueue(session: Session, job: () -> ())
	table.insert(session.queue, job)
	if session.pumping then
		return
	end
	session.pumping = true
	task.spawn(function()
		while true do
			local nextJob = table.remove(session.queue, 1)
			if nextJob == nil then
				session.pumping = false
				return
			end
			nextJob()
		end
	end)
end

----------------------------------------------------------------------
-- Profile normalization
----------------------------------------------------------------------

-- F1 extraction #10: the §2.4/§12.4 sanitizer moved VERBATIM to
-- Shared/ProfileSanitize (same coercions, same defaults, same registry-key
-- filtering). The local alias keeps every call site below unchanged; the
-- moved function's own contract comment lives there now.
local sanitizeProfile = ProfileSanitize.sanitize

local function updateStreak(profile: Profile)
	local today = math.floor(os.time() / 86400)
	if profile.lastActiveDay == today then
		return
	end
	local gap = today - profile.lastActiveDay
	-- lastActiveDay == 0 marks a brand-new profile; a gap > 1 day breaks a streak.
	profile.streakDays = if profile.lastActiveDay == 0 or gap > 1 then 1 else profile.streakDays + 1
	profile.lastActiveDay = today
end

----------------------------------------------------------------------
-- DataStore operations (all guarded by per-session queue)
----------------------------------------------------------------------

-- Atomic claim. Returns (claimed, storedData). Only takes the lock when it is
-- absent, already ours (re-entrant), or stale — never from a live session.
local function tryClaim(session: Session): (boolean, Profile?)
	local store = dataStore
	if store == nil then
		return true, nil
	end
	local claimed = false
	local storedData: Profile? = nil
	local now = os.time()
	local ok, err = pcall(function()
		store:UpdateAsync(session.key, function(stored: any)
			if type(stored) == "table" then
				storedData = stored.data
				local lock = stored.lock
				if lock == nil or lock.jobId == JOB_ID or (now - (lock.ts or 0)) > LOCK_STALE_SECONDS then
					claimed = true
					return { data = stored.data, lock = { jobId = JOB_ID, ts = now } :: Lock }
				end
				return stored -- a live lock is held elsewhere; leave untouched
			end
			-- No stored entry: fresh player with a free lock.
			claimed = true
			return { data = nil, lock = { jobId = JOB_ID, ts = now } :: Lock }
		end)
	end)
	if not ok then
		warn("[ProfileService] claim failed for " .. session.key .. ": " .. tostring(err))
		return false, nil
	end
	return claimed, if claimed then storedData else nil
end

-- One atomic write. Writes a snapshot of session.data only if we still hold
-- the lock. With release=true the lock is cleared in the same write, so a
-- successful write IS the release. Returns (written, lostLock).
local function attemptWrite(session: Session, release: boolean): (boolean, boolean)
	local store = dataStore
	if store == nil then
		return true, false
	end
	local snapshot = deepCopy(session.data)
	local written = false
	local lost = false
	local now = os.time()
	local ok, err = pcall(function()
		store:UpdateAsync(session.key, function(stored: any)
			local lock = if type(stored) == "table" then stored.lock else nil
			if lock ~= nil and lock.jobId == JOB_ID then
				written = true
				if release then
					return { data = snapshot, lock = nil } :: StoredEntry
				end
				return { data = snapshot, lock = { jobId = JOB_ID, ts = now } :: Lock }
			end
			lost = true
			-- Do not touch the key: someone else owns it now.
			return if type(stored) == "table" then stored else nil
		end)
	end)
	if not ok then
		warn("[ProfileService] write failed for " .. session.key .. ": " .. tostring(err))
		return false, false
	end
	return written, lost
end

-- Save with the contract retry policy: 1 attempt + 3 retries at 5s backoff.
local function saveWithRetries(session: Session): boolean
	if session.lockLost then
		return false
	end
	for attempt = 1, SAVE_RETRIES + 1 do
		local written, lostLock = attemptWrite(session, false)
		if lostLock then
			session.lockLost = true
			if not session.warnedLost then
				session.warnedLost = true
				warn("[ProfileService] lost session lock for " .. session.key .. "; writes suspended")
			end
			return false
		end
		if written then
			return true
		end
		if attempt <= SAVE_RETRIES then
			task.wait(SAVE_RETRY_BACKOFF)
		end
	end
	return false
end

-- Hold-the-lock background retry: keeps attempting (and releases if a final
-- release is pending) until it succeeds or the lock is provably gone.
local function startBackgroundRetry(session: Session)
	if session.retrying or session.memory then
		return
	end
	session.retrying = true
	task.spawn(function()
		while not session.closed and not session.lockLost do
			task.wait(BACKGROUND_RETRY_SECONDS)
			if session.closed or session.lockLost then
				break
			end
			local written, lostLock = attemptWrite(session, session.releasing)
			if lostLock then
				session.lockLost = true
				if not session.warnedLost then
					session.warnedLost = true
					warn("[ProfileService] lost session lock for " .. session.key .. "; writes suspended")
				end
			elseif written and session.releasing then
				session.closed = true
				sessions[session.userId] = nil
				pendingLoads[session.userId] = nil -- C1 fix #3: a pending load's release landed via this retry
			end
		end
		session.retrying = false
	end)
end

local function finalSaveAndRelease(session: Session)
	if session.closed or session.releasing then
		return
	end
	session.releasing = true
	-- H1 durability fix: every release attempt bumps the generation so an
	-- in-flight forceSave captured earlier cannot mistake this release's
	-- write for proof that its enqueue-time data persisted (see forceSave's
	-- closed-branch proof).
	session.dataGeneration += 1
	if session.memory then
		session.closed = true
		sessions[session.userId] = nil
		return
	end
	for attempt = 1, SAVE_RETRIES + 1 do
		local written, lostLock = attemptWrite(session, true)
		if lostLock then
			session.lockLost = true
			warn("[ProfileService] cannot release " .. session.key .. ": lock taken over; unsaved data NOT written")
			return
		end
		if written then
			session.closed = true
			sessions[session.userId] = nil
			return
		end
		if attempt <= SAVE_RETRIES then
			task.wait(SAVE_RETRY_BACKOFF)
		end
	end
	-- Never release with unsaved data: keep the lock, retry in background.
	warn("[ProfileService] final save failed for " .. session.key .. "; holding lock and retrying in background")
	startBackgroundRetry(session)
end

-- Heartbeat job: refresh our held lock; if it was taken over, try to reclaim
-- it (tryClaim only succeeds against an absent or stale lock).
local function heartbeatJob(session: Session)
	local store = dataStore
	if store == nil or session.closed or session.memory then
		return
	end
	if not session.lockLost then
		-- C1 audit fix #2: a failed refresh no longer warns-and-skips. One
		-- transient DataStore error used to leave the lease unrefreshed for a
		-- full RECLAIM_INTERVAL; with the stale threshold above one heartbeat
		-- period and these same-cycle retries carrying the rest of the lease
		-- margin (see LOCK_STALE_SECONDS), a single failure cannot age a live
		-- lease out to stealable.
		local lastErr: any = nil
		for attempt = 1, HEARTBEAT_REFRESH_TRIES do
			local lost = false
			local now = os.time()
			local ok, err = pcall(function()
				store:UpdateAsync(session.key, function(stored: any)
					local lock = if type(stored) == "table" then stored.lock else nil
					if lock ~= nil and lock.jobId == JOB_ID then
						return { data = stored.data, lock = { jobId = JOB_ID, ts = now } :: Lock }
					end
					lost = true
					return if type(stored) == "table" then stored else nil
				end)
			end)
			if ok then
				lastErr = nil
				if lost then
					session.lockLost = true
					if not session.warnedLost then
						session.warnedLost = true
						warn("[ProfileService] session lock for " .. session.key .. " not held; attempting reclaim")
					end
				end
				break
			end
			lastErr = err
			if attempt < HEARTBEAT_REFRESH_TRIES then
				task.wait(HEARTBEAT_RETRY_WAIT)
			end
		end
		if lastErr ~= nil then
			warn("[ProfileService] heartbeat failed for " .. session.key .. ": " .. tostring(lastErr))
		end
		return
	end
	-- Lock lost on a previous pass: keep retrying the reclaim each heartbeat.
	local claimed, storedData = tryClaim(session)
	if claimed then
		session.lockLost = false
		session.warnedLost = false
		if storedData ~= nil then
			-- Whatever the other server wrote while it held the lock is
			-- authoritative; adopt it so we never clobber newer data.
			-- C-4 remainder (Phase 1 PC2): adopt by MERGING INTO the live
			-- session.data (see mergeInto for the rules) instead of the old
			-- wholesale `session.data = sanitizeProfile(storedData)` assignment,
			-- which orphaned every nested-table reference consumers hold. After
			-- the merge the CONTENT mirrors the other server's stored state
			-- exactly (merged keys overwritten by incoming, keys absent from
			-- incoming removed), so the adopt-authoritative-data semantics are
			-- unchanged — only the identities differ: dict-shaped subtrees keep
			-- theirs, so references handed out via getProfile stay live. Array
			-- and scalar values replace wholesale; sanitizeProfile's rebuild is
			-- the complete authoritative shape, which makes the removal pass
			-- sound.
			mergeInto(session.data :: { [any]: any }, sanitizeProfile(storedData) :: { [any]: any })
			-- H1 durability fix: the adopt rewrote session.data's content from
			-- the store (it can drop writes made before the adopt). Bump so an
			-- in-flight forceSave captured before this adopt can never claim a
			-- later release write rode its enqueue-time data.
			session.dataGeneration += 1
		end
		warn("[ProfileService] reclaimed session lock for " .. session.key)
		if session.releasing and not session.closed then
			startBackgroundRetry(session)
		end
	end
end

local function autosaveJob(session: Session)
	if session.closed or session.releasing or session.memory or session.lockLost then
		return
	end
	if not saveWithRetries(session) and not session.lockLost then
		warn("[ProfileService] autosave failed for " .. session.key .. "; holding lock, retrying in background")
		startBackgroundRetry(session)
	end
end

----------------------------------------------------------------------
-- Load / save lifecycle
----------------------------------------------------------------------

local function applyAdminBypass(player: Player, data: Profile)
	-- Admin account pin (issue #17): the shared pin lives in Shared/AdminUsers
	-- (single source, 5 call sites) — UserId 971637216 (= MaxGalaxy555).
	if AdminUsers.isAdminUserId(player.UserId) or player.UserId == game.CreatorId then
		data.vip = true
		data.doubloons = math.max(data.doubloons or 0, 999999)
		data.mapsOwned = {
			desert_chart = true,
			jungle_chart = true,
			burnt_chart = true,
		}
		-- H2 fix: sails/cannon are clamped to SHOP_CATALOG's REAL tops
		-- (sailsTier tiers 0-3, cannonTier tiers 0-4 — ProfileData
		-- SHOP_CATALOG.sailsTier/.cannonTier). The old 5/5 had no catalog
		-- row, so every consumer fell back to defaults (BoatService
		-- sailBonusFor returned +0% sails, CombatService cannonStatsFor
		-- returned the tier-0 baseline) — the admin was WEAKER than buyers.
		data.upgrades.boatTier = 5
		data.upgrades.sailsTier = 3
		data.upgrades.cannonTier = 4
		data.upgrades.crewLevel = 5
		data.upgrades.ramTier = 2
		data.upgrades.dockTier = 3
		data.upgrades.museumWing = 2
		data.upgrades.crewQuarters = 3
		data.boosterActiveUntil = os.time() + 31536000
		-- H2 fix: only REAL FIGUREHEAD_IDS members are granted (derived from
		-- SHOP_CATALOG.figurehead.variants). The previous ids do not exist in
		-- the catalog, so the sanitizer stripped them on every reload.
		data.figureheadsOwned = {
			goldenKraken = true,
			petalCrest = true,
			sunSkull = true,
			stormGull = true,
		}
	end
end

local function loadForPlayer(player: Player)
	local userId = player.UserId
	local existing = sessions[userId]
	if existing ~= nil then
		if existing.closed then
			-- Defensive: a finished session was left behind; clear it and load.
			sessions[userId] = nil
		else
			-- A previous session for this user is still winding down (final
			-- save + release in flight, possibly on the hold-the-lock background
			-- retry). End it and wait for it to leave `sessions` — claiming under
			-- it would let two same-server sessions (same JOB_ID, re-entrant
			-- claim) interleave writes on one key. Polling is the join trigger:
			-- nothing else re-fires a load once the old session closes.
			enqueue(existing, function()
				finalSaveAndRelease(existing)
			end)
			local deadline = os.clock() + LOAD_TIMEOUT_SECONDS
			while sessions[userId] ~= nil and os.clock() < deadline do
				task.wait(CLAIM_RETRY_SECONDS)
			end
			if sessions[userId] ~= nil then
				-- Old session could not release (contract-mandated hold-the-lock
				-- policy on unrecoverable save failure). Kick rather than strand
				-- the rejoin silently with no profile for the whole session.
				player:Kick("Your data failed to load. Please rejoin in a moment.")
				return
			end
		end
	end
	-- C1 fix #3: a previous load for this user may still be inside its claim
	-- loop (it never registered a session, so the wind-down above could not
	-- see it). Cancel it and wait for it to clear — claiming under it would
	-- re-entrantly win the same JOB_ID lock and let two same-server sessions
	-- interleave writes on one key (the hazard the wind-down comment guards).
	local pending = pendingLoads[userId]
	if pending ~= nil then
		pending.cancelRequested = true
		local pendingDeadline = os.clock() + LOAD_TIMEOUT_SECONDS
		while pendingLoads[userId] ~= nil and os.clock() < pendingDeadline do
			task.wait(CLAIM_RETRY_SECONDS)
		end
		if pendingLoads[userId] ~= nil then
			-- The cancelled load could not finish winding down (e.g. its
			-- release is stuck in the hold-the-lock retry). Same posture as
			-- the wind-down kick above: kick rather than strand the rejoin.
			player:Kick("Your data failed to load. Please rejoin in a moment.")
			return
		end
	end
	local session: Session = {
		userId = userId,
		startedAt = os.time(), -- §12.3: SessionEnded durationSeconds base
		key = KEY_PREFIX .. tostring(userId),
		data = ProfileData.newProfile(),
		memory = dataStore == nil,
		closed = false,
		releasing = false,
		lockLost = false,
		warnedLost = false,
		retrying = false,
		cancelRequested = false,
		dataGeneration = 0,
		queue = {},
		pumping = false,
	}

	if session.memory then
		session.data = sanitizeProfile(nil)
		applyAdminBypass(player, session.data)
		updateStreak(session.data)
		-- §12.4: stamp lastSeen on every successful load (both paths below).
		session.data.lastSeen = os.time()
		sessions[userId] = session
		fireProfileSync(player, session.data)
		fireDoubloonDelta(player, session.data.doubloons, ProfileData.DOUBLOON_SOURCES.starter.id)
		-- Joined (SPEC-M5-Telemetry-Schema §1.2 row 1; §12.2 item 1 — not
		-- print-to-log): push through the Shared/Telemetry queue the M5
		-- AnalyticsService transport drains, keeping the M1 print-to-log
		-- convention alongside (the FirstSale emitter's posture). Memory-mode
		-- path; the DataStore path below is identical.
		Telemetry.push(Telemetry.newJoined(player.UserId))
		print("[Funnel] Joined: " .. tostring(player.UserId))
		return
	end

	-- Claim loop: retry until LOAD_TIMEOUT_SECONDS total, then kick.
	-- C1 fix #3: the load is registered in pendingLoads BEFORE the loop and
	-- cleared on every exit, so BindToClose / PlayerRemoving can see (and
	-- cleanly finish or cancel) a session that has not reached `sessions` yet.
	pendingLoads[userId] = session
	local deadline = os.clock() + LOAD_TIMEOUT_SECONDS
	local claimed = false
	local storedData: Profile? = nil
	while not claimed do
		if player.Parent == nil or session.cancelRequested then
			pendingLoads[userId] = nil
			return -- left / shutdown-cancelled while loading; nothing was claimed
		end
		claimed, storedData = tryClaim(session)
		if claimed then
			break
		end
		if session.cancelRequested then
			pendingLoads[userId] = nil
			return -- leave/shutdown cancelled a still-unclaimed load
		end
		if os.clock() >= deadline then
			pendingLoads[userId] = nil
			player:Kick("Your data failed to load. Please rejoin in a moment.")
			return
		end
		task.wait(CLAIM_RETRY_SECONDS)
	end

	-- The claim was WON. If the player is gone or leave/shutdown cancelled the
	-- load, release the won lock WITHOUT applying join-time stamps: adopt the
	-- stored data as-is (never release a default newProfile over it) and
	-- persist+release. No yields sit between this check and session
	-- registration below, so a concurrent PlayerRemoving/BindToClose sees
	-- either this path or the registered session — never neither.
	if player.Parent == nil or session.cancelRequested then
		-- Kept in pendingLoads until the release write lands so BindToClose's
		-- wait covers it (cleared inside the queued job below; the
		-- hold-the-lock background retry clears it if the release must retry).
		session.data = sanitizeProfile(storedData)
		enqueue(session, function()
			finalSaveAndRelease(session)
			if session.closed then
				pendingLoads[userId] = nil
			end
		end)
		return
	end

	pendingLoads[userId] = nil
	session.data = sanitizeProfile(storedData)
	applyAdminBypass(player, session.data)
	updateStreak(session.data)
	-- §12.4: stamp lastSeen on every successful load (memory path above). The
	-- write overwrites whatever the store carried, so a corrupt stored value is
	-- healed by the first successful load — no extra sanitize branch needed.
	session.data.lastSeen = os.time()

	sessions[userId] = session
	fireProfileSync(player, session.data)
	fireDoubloonDelta(player, session.data.doubloons, ProfileData.DOUBLOON_SOURCES.starter.id)
	-- Joined (SPEC-M5-Telemetry-Schema §1.2 row 1; §12.2 item 1 — not
	-- print-to-log): same push as the memory-mode path above, after this
	-- path's sync/delta pair.
	Telemetry.push(Telemetry.newJoined(player.UserId))
	print("[Funnel] Joined: " .. tostring(player.UserId))
end

----------------------------------------------------------------------
-- Global loops
----------------------------------------------------------------------

-- THE autosave loop (exactly one, 60s interval).
task.spawn(function()
	while true do
		task.wait(AUTOSAVE_INTERVAL)
		for _, session in sessions do
			if not session.closed and not session.releasing and not session.memory then
				enqueue(session, autosaveJob)
			end
		end
	end
end)

-- Global lock-refresh heartbeat (the "30s retry-reclaim" of the pattern).
task.spawn(function()
	while true do
		task.wait(RECLAIM_INTERVAL)
		for _, session in sessions do
			if not session.closed and not session.memory then
				enqueue(session, heartbeatJob)
			end
		end
	end
end)

----------------------------------------------------------------------
-- Player lifecycle + remotes
----------------------------------------------------------------------

Players.PlayerAdded:Connect(function(player)
	task.spawn(loadForPlayer, player)
end)
for _, player in Players:GetPlayers() do
	task.spawn(loadForPlayer, player)
end

Players.PlayerRemoving:Connect(function(player)
	-- C2 audit fix #9: drop the departed player's sync-rate timestamp (stale
	-- entries were bounded anyway; this keeps the table exact).
	lastSyncServedAt[player.UserId] = nil
	-- C1 fix #3: a load still inside its claim loop is invisible to `sessions`.
	-- Cancel it: a loop still waiting exits without claiming; one that already
	-- won the claim releases the won lock WITHOUT applying join-time stamps
	-- (its next cancel check sees this flag). The claim loop's own
	-- player.Parent checks cover the same leave, this just makes it immediate.
	local pending = pendingLoads[player.UserId]
	if pending ~= nil then
		pending.cancelRequested = true
	end
	local session = sessions[player.UserId]
	if session ~= nil and not session.closed and not session.releasing then
		-- SPEC-M4-M5-LiveOps §12.3 SessionEnded (owner: ProfileService) —
		-- durationSeconds from session start (the load), ≥ 0 clamped. Pushed
		-- BEFORE the final save+release is enqueued; the M5 AnalyticsService
		-- transport's own PlayerRemoving drain (it must be required after this
		-- service, so its handler runs second) forwards it while the Player is
		-- still resolvable. Under the same guard, so it fires at most once per
		-- session. Day2Return is NOT duplicated here (see header note).
		Telemetry.push(Telemetry.newSessionEnded(player.UserId, math.max(0, os.time() - session.startedAt)))
		enqueue(session, function()
			finalSaveAndRelease(session)
		end)
	end
end)

local function countUnclosed(): number
	local count = 0
	for _, session in sessions do
		if not session.closed then
			count += 1
		end
	end
	return count
end

game:BindToClose(function()
	if next(sessions) == nil and next(pendingLoads) == nil then
		return
	end
	-- All sessions save+release in parallel (independent per-key queues).
	for _, session in sessions do
		enqueue(session, function()
			finalSaveAndRelease(session)
		end)
	end
	-- C1 fix #3: a load that has started but not yet registered a session
	-- (still inside its claim loop) is invisible to `sessions`. Ask it to
	-- stop: a loop that already won the claim releases the won lock (stored
	-- data, no join stamps) through its own queue; one still waiting exits
	-- without claiming. The wait below covers them via pendingLoads.
	-- M2 shutdown-drain fix: this used to run ONCE before the drain loop, so
	-- a load that registered mid-drain (PlayerAdded firing after the scan
	-- above) claimed fully but was never cancelled and never enqueued for a
	-- final save. Re-scan pendingLoads and re-apply cancelRequested INSIDE
	-- the loop every iteration: each late load is then either cancelled
	-- (still unclaimed — its loop exits without claiming) or, having already
	-- won the claim, enqueues its own finalSaveAndRelease through the
	-- won-claim branch in loadForPlayer. Re-applying is idempotent.
	local deadline = os.clock() + SHUTDOWN_BUDGET
	while (countUnclosed() > 0 or next(pendingLoads) ~= nil) and os.clock() < deadline do
		for _, pending in pendingLoads do
			pending.cancelRequested = true
		end
		task.wait(SHUTDOWN_POLL_SECONDS)
	end
	local remaining = countUnclosed()
	local pendingRemaining = 0
	for _ in pendingLoads do
		pendingRemaining += 1
	end
	if remaining > 0 or pendingRemaining > 0 then
		warn(
			"[ProfileService] shutdown budget elapsed with "
				.. tostring(remaining + pendingRemaining)
				.. " profile(s) unsaved; locks held for background retry"
		)
	end
end)

-- Client bootstrap fires RequestSync once; reply with a full ProfileSync.
-- C2 audit fix #9: per-player rate gate FIRST (the vault's remote pattern:
-- rate -> arg count -> validators -> handler; this remote takes no args and
-- has no validator beyond the loaded-session check). A firing within
-- REQUEST_SYNC_MIN_INTERVAL of this player's last SERVED one is ignored
-- fail-silently; only an actually-served reply refreshes the timestamp, so
-- the cooldown measures payload sends. Stale entries are harmless and
-- bounded (one number per userId; cleared in PlayerRemoving above).
task.spawn(function()
	getRemote("RequestSync").OnServerEvent:Connect(function(player: Player)
		local lastServedAt = lastSyncServedAt[player.UserId]
		if lastServedAt ~= nil and (os.clock() - lastServedAt) < REQUEST_SYNC_MIN_INTERVAL then
			return -- inside the per-player cooldown: ignored fail-silently
		end
		local session = sessions[player.UserId]
		if session ~= nil and not session.closed then
			lastSyncServedAt[player.UserId] = os.clock()
			fireProfileSync(player, session.data)
		end
	end)
end)

----------------------------------------------------------------------
-- Public API
----------------------------------------------------------------------

local ProfileService = {}

-- Live mutable profile for the player, or nil while loading / after kick.
-- Mutators (IslandService, TradeService) edit this table in place, then call
-- ProfileService.fireSync(player) so the client receives full state.
function ProfileService.getProfile(player: Player): Profile?
	local session = sessions[player.UserId]
	if session == nil or session.closed then
		return nil
	end
	return session.data
end

-- True while the player has a live (non-closed) session; false while loading / after leave.
function ProfileService.isLoaded(player: Player): boolean
	return sessions[player.UserId] ~= nil and not sessions[player.UserId].closed
end

-- Push a full ProfileSync for a player with a loaded profile.
function ProfileService.fireSync(player: Player)
	local session = sessions[player.UserId]
	if session ~= nil and not session.closed then
		fireProfileSync(player, session.data)
	end
end

-- C1 audit fix #1: durable-save seam. Enqueues ONE save through the
-- per-session job queue (the claim/heartbeat/autosave/release serialization
-- invariant — never a bypass) and yields until that job has run, returning
-- whether the DataStore write actually succeeded. Consumers that must confirm
-- a grant before acking it (MonetizationService.processReceipt) await this:
-- a false return means the caller must NOT confirm (the data stays in memory
-- and later saves — or the receipt retry's own forceSave — converge it).
function ProfileService.forceSave(player: Player): boolean
	local session = sessions[player.UserId]
	if session == nil or session.closed then
		return false
	end
	if session.memory then
		-- Memory mode (Studio without API access) has no store to confirm
		-- against; the existing posture treats memory writes as successful.
		-- (H1 durability fix: memory sessions never reach the generation
		-- proof below — there is no store write to prove anything about.)
		return true
	end
	-- H1 durability fix: capture the generation BEFORE enqueueing. Both
	-- events that can orphan the enqueue-time data — a reclaim heartbeat
	-- adopting other-server content (which can drop the grant) and a
	-- finalSaveAndRelease — bump dataGeneration, so the in-job proof below
	-- can distinguish a provably-inclusive release write from a race.
	local capturedGeneration = session.dataGeneration
	local done = false
	local succeeded = false
	enqueue(session, function()
		if session.closed then
			-- The final save+release completed since the capture. Equality
			-- means NEITHER a reclaim adopt NOR a finalSaveAndRelease ran
			-- after the capture, so the release write confirmed here
			-- completed before the capture, while session.data still was
			-- exactly the enqueue-time data the grant mutated. A mismatch
			-- means the release raced us (or a reclaim adopt changed the
			-- data between the grant and that write): the grant's
			-- persistence is unproven, so do NOT ack it — never repeat the
			-- old unconditional "rode that write" ack, which a reclaim
			-- heartbeat between the grant and the save could defeat.
			succeeded = capturedGeneration == session.dataGeneration
		else
			succeeded = saveWithRetries(session)
		end
		done = true
	end)
	while not done do
		task.wait(0.05)
	end
	return succeeded
end

-- C1 audit fix #4: write-health seam. True EXACTLY while a live session has
-- lockLost set and its data has not yet been reclaimed: every write is
-- suspended while true. On reclaim the store's copy is merged INTO the live
-- session.data in place (C-4 remainder, mergeInto above) — the nested dict
-- tables getProfile handed out keep their identity, but their content is
-- adopted from the store, so in-place mutations made while this read true
-- never persist. Consumers MUST check this before important writes (the
-- money paths adopted it in Phase 1 PC2: MonetizationService.processReceipt
-- and EconomyService's purchase/wage commit paths). getProfile's return
-- behavior is unchanged; after a successful reclaim this reads false again.
function ProfileService.isWriteSuspended(player: Player): boolean
	-- Pure core extracted to SessionMerge (unit-tested; same predicate).
	return SessionMerge.isWriteSuspended(sessions[player.UserId])
end

return ProfileService
