--!strict
-- AnalyticsService: the M5 telemetry transport — the seam SPEC-M5-Telemetry-Schema
-- §2.2 reserved and SPEC-M4-M5-LiveOps §16 rows as "Telemetry flush wrapper →
-- backend transport". Server-only: nothing here is reachable from a client
-- (§5.1 zero client authority; §13.3 privacy).
--
-- Contract (SPEC-M4-M5-LiveOps §12.2 item 5, §13.2 surface 2, §14 telemetry row):
--   * Drain Shared/Telemetry's queue every FLUSH_INTERVAL seconds on a server
--     heartbeat-driven accumulator loop (the same task.wait-loop idiom as
--     ProfileService's autosave / lock-refresh loops) and forward each envelope
--     to Roblox AnalyticsService: every event as a LogCustomEvent, plus a
--     LogEconomyEvent for PurchaseCompleted's priceRobux (§13.2 "custom +
--     economy events carrying priceRobux") so §13.1's ARPDAU (Robux revenue ÷
--     DAU) is computable per-day from first-party events.
--   * Final flush on game:BindToClose (inside PROTOCOL §5.3's 25 s headroom)
--     and on Players.PlayerRemoving (§12.2 item 5). Every forward is a
--     non-yielding call, so both final flushes complete inside the shutdown
--     budget by construction.
--   * Every forward is pcall-guarded: the analytics backend is unavailable in
--     Studio memory-mode — degrade silently, NEVER block gameplay (§14
--     telemetry row: tolerate losing ≤ one 30 s flush batch on a hard crash).
--   * Privacy gate (SPEC-M5-Telemetry-Schema §3): any envelope whose payload
--     carries a field named name / displayName / text / message / chat or any
--     *Text/*Name field (rule 5's schema lint) is REJECTED whole and counted —
--     the key name and payload are never echoed to the log. Remaining payload
--     values are flattened to primitives for customFields (arrays of catalog
--     ids join deterministically; nested dictionaries strip). Rule 2's "string
--     values are catalog ids / closed enums" is enforced at the emitters and
--     the review checklist — this transport cannot verify catalog membership,
--     only rule 5's field names and value shapes.
--   * Event whitelist: only names in Telemetry.EVENTS forward, so the backend
--     event namespace stays closed to the frozen catalog.
--
-- Player resolution: every current AnalyticsService Log* method takes a Player
-- as its first argument and there is no player-less overload (verified against
-- the Roblox Creator docs this session). Envelopes whose userId cannot resolve
-- to a live Player are dropped and counted — the §14 tolerate posture. That
-- affects exactly two shapes today:
--   * LiveOpsService's server-actor rows (SERVER_ACTOR_USER_ID = 0:
--     EventWindowStart / RegionDropShipped — that service also prints them to
--     the server log, so the data is not wholly lost);
--   * rows still queued when their player departed (a leave-flush covers the
--     common case: the SessionEnded that ProfileService pushes inside its
--     PlayerRemoving handler is forwarded by THIS module's leave-flush, which
--     runs after it and while the Player instance is still resolvable).
-- Connection order is require order, so this module MUST be required from
-- main.server.lua after ProfileService (see the wiring note below).
--
-- WIRING (integrator note — main.server.lua is not this ask's file): add
--   local AnalyticsService = require(serverFolder:WaitForChild("AnalyticsService"))
-- to the §16 service chain (after ProfileService; before the boot nil-guard),
-- plus the nil-guard check. Without that require this module never boots and
-- the queue drains nowhere. It creates no remotes (§12.5 has no row for it).
--
--------------------------------------------------------------------------------
-- M5 EXIT VERIFICATION (SPEC-M4-M5-LiveOps §12.2) — DOCUMENTED, NOT WIRED.
-- The exit criterion is verified Main-PC, in ONE live-server session with
-- DataStore access ON (item 3):
--   1. Trigger all 6 canonical events (§12.1 table): join (Joined),
--      board a boat (BoardedBoat), reach Cherry Blossom Island (FirstIsland),
--      dig a catalog item (FirstTreasure), sell at the VendorStand (FirstSale),
--      and rejoin after a ≥ 1 UTC-day gap for Day2Return — that last one is
--      QuestService's daily-layer join gap (QuestService/init.luau:604-610 and
--      :719-721), not a profile-layer event.
--   2. Open Creator Hub → Analytics (Custom events, and Economy events) for
--      the experience and observe all 6 within 60 s of the triggering actions
--      (item 3 -- TUNE AT PLAYTEST of the observation window). The 30 s flush
--      cadence + backend ingestion latency is the floor this window must beat.
--   3. Item 4's sync-order check rides the same session: FirstSale pushes
--      AFTER the sync→delta pair at TradeService's shared sell commit
--      (TradeService/init.luau:156-157 sync/delta, :165 push), never before.
--   4. Data health cross-check: AnalyticsService.getCounters() (below) and
--      Telemetry.droppedCount() — nonzero drops/derejections deflate the §13.1
--      metrics (ANALYTICS-PLAN §6 panel 4); do not read trend conclusions off
--      a session with nonzero counters.
-- PREREQ RESOLVED (was flagged in the build report): all 6 canonical events
-- now push into the queue this module drains — Joined (ProfileService, both
-- load paths), BoardedBoat + FirstIsland (BoatService), FirstTreasure
-- (IslandService), FirstSale (TradeService) and Day2Return (QuestService) —
-- ANALYTICS-PLAN §7 item 1 emitter wiring. Each keeps the M1 print-to-log
-- line alongside the push (the FirstSale emitter's posture); §12.2 item 1's
-- "not print-to-log" is about the data path, which is this transport.
-- Items 4-5 are satisfied by this file.
--------------------------------------------------------------------------------

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Analytics = game:GetService("AnalyticsService")

local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
local Types = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"):WaitForChild("Types"))

----------------------------------------------------------------------
-- Constants
----------------------------------------------------------------------

-- §12.2 item 5 -- TUNE AT PLAYTEST (the 30 s cadence; a shorter one only
-- trades log volume for fresher dashboards, ANALYTICS-PLAN §6 panel 4).
local FLUSH_INTERVAL = 30

-- SPEC-M5-Telemetry-Schema §3 rule 5 schema lint: the exact forbidden field
-- names (lowercased); the *Text/*Name suffixes are checked in isForbiddenKey.
local FORBIDDEN_KEYS: { [string]: boolean } = table.freeze({
	name = true,
	displayname = true,
	text = true,
	message = true,
	chat = true,
})

----------------------------------------------------------------------
-- State
----------------------------------------------------------------------

-- Backend namespace closed to the frozen catalog (§2.1 constants — emitters
-- reference these, never raw strings).
local KNOWN_EVENTS: { [string]: boolean } = {}
for _, eventName in Telemetry.EVENTS do
	KNOWN_EVENTS[eventName] = true
end

-- Data-health counters (ANALYTICS-PLAN §6 panel 4 analog). Counts only — a
-- rejected envelope's key names and payload are never echoed to any log.
local counters = {
	forwarded = 0, -- rows that reached a Log* call without erroring
	serverActorEvents = 0, -- userId == 0 server-actor rows (no Player for Log*)
	rejectedPii = 0, -- §3 rule 5 violations: whole envelope dropped
	unknownEvent = 0, -- event name outside Telemetry.EVENTS
	unresolvable = 0, -- non-zero userId not a live Player (e.g. departed)
	strippedFields = 0, -- payload fields flattened away (unsupported shapes)
	failed = 0, -- pcall rejections from AnalyticsService (Studio degrade)
}

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------

local function isForbiddenKey(key: string): boolean
	local lower = string.lower(key)
	if FORBIDDEN_KEYS[lower] then
		return true
	end
	-- Rule 5's *Text / *Name suffix ban, case-insensitive.
	if #lower >= 4 and (string.sub(lower, -4) == "text" or string.sub(lower, -4) == "name") then
		return true
	end
	return false
end

-- Flatten one payload value to a customFields-compatible primitive. Returns
-- (true, primitive) or (false, nil) for shapes the field dictionary cannot
-- carry (nested dictionaries, empty tables) — the FIELD is stripped
-- (fail-silent), the envelope is not rejected: §3 rule 5 rejection is
-- key-based only. Today's only non-primitive payload is
-- DailyQuestsGenerated.questIds (Types.luau:151-154) — an array of catalog ids.
local function flattenValue(value: any): (boolean, any)
	local valueType = type(value)
	if valueType == "number" or valueType == "boolean" or valueType == "string" then
		return true, value
	end
	if valueType ~= "table" then
		return false, nil
	end
	-- Arrays of strings/numbers join into one deterministic string of
	-- server-defined ids — still no user text (§3 rule 2).
	local parts: { string } = {}
	local count = 0
	for index, item in value do
		if type(index) ~= "number" or index ~= count + 1 then
			return false, nil -- non-array shape: strip
		end
		local itemType = type(item)
		if itemType == "string" or itemType == "number" then
			count += 1
			parts[count] = tostring(item)
		else
			return false, nil
		end
	end
	if count == 0 then
		return false, nil
	end
	return true, table.concat(parts, ",")
end

local function resolvePlayer(userId: any): Player?
	-- Type-check first: a malformed envelope must never throw here — this runs
	-- outside the Log* pcall and every throw would break the §14 "never block
	-- gameplay" posture. Non-numbers drop like server-actor rows.
	if type(userId) ~= "number" then
		return nil
	end
	-- LiveOpsService's SERVER_ACTOR_USER_ID = 0 marks "the server itself";
	-- GetPlayerByUserId(0) returns nil and the row drops (header note).
	if userId <= 0 then
		return nil
	end
	return Players:GetPlayerByUserId(userId)
end

-- Forward one envelope: whitelist → §3 rule 5 lint → player resolution →
-- pcall-guarded LogCustomEvent, plus the §13.2 economy event for priceRobux.
-- Returns true only when the custom event reached its Log* call. Every
-- malformed-shape exit is a counted drop, never a throw.
local function forwardEnvelope(envelope: Types.Envelope): boolean
	-- Hand-built envelopes (MuseumService's PurchaseRejected,
	-- MuseumService/init.luau:341) ride the same gates — so the shape checks
	-- below are runtime checks, not just type-level ones.
	if type(envelope) ~= "table" then
		counters.unknownEvent += 1
		return false
	end
	-- Closed namespace: only catalog names forward.
	local eventName = envelope.event
	if type(eventName) ~= "string" or not KNOWN_EVENTS[eventName] then
		counters.unknownEvent += 1
		return false
	end
	local data = envelope.data
	if type(data) ~= "table" then
		-- Malformed envelope: treat as a schema violation and drop whole.
		counters.rejectedPii += 1
		return false
	end
	-- §3 rule 5: ONE forbidden key rejects the WHOLE envelope. Never echo the
	-- key name or payload — the warn carries the catalog event name only.
	for key in data do
		if type(key) == "string" and isForbiddenKey(key) then
			counters.rejectedPii += 1
			warn("[AnalyticsService] rejected envelope: forbidden payload field (event=" .. eventName .. ")")
			return false
		end
	end
	-- Server-actor telemetry (userId == 0, e.g. LiveOpsService EventWindowStart
	-- / RegionDropShipped): Roblox AnalyticsService:Log* requires a live Player
	-- instance, so account these cleanly without incrementing unresolvable/errors.
	if envelope.userId == 0 then
		counters.serverActorEvents += 1
		return true
	end
	local player = resolvePlayer(envelope.userId)
	if player == nil then
		counters.unresolvable += 1
		return false
	end
	-- Flatten the payload to customFields primitives; unsupported shapes strip
	-- (fail-silent) and count.
	local customFields: { [string]: any } = {}
	for key, value in data do
		if type(key) == "string" then
			local carried, flatValue = flattenValue(value)
			if carried then
				customFields[key] = flatValue
			else
				counters.strippedFields += 1
			end
		end
	end
	-- Every forward is pcall-guarded: no analytics backend in Studio
	-- memory-mode — degrade silently, never block gameplay (§14).
	local ok = pcall(function()
		Analytics:LogCustomEvent(player, eventName, 1, customFields)
	end)
	if not ok then
		counters.failed += 1
		return false
	end
	-- §13.2 economy surface: PurchaseCompleted ALSO logs an economy event
	-- carrying priceRobux (the only payload with one, Types.luau:218-222) so
	-- §13.1 ARPDAU is computable. transactionType "IAP": every §8.2 product is
	-- a paid Robux product; endingBalance 0 because the game carries no Robux
	-- balance (§8.5: ProcessReceipt never touches doubloons) — amount carries
	-- the revenue.
	if eventName == Telemetry.EVENTS.PurchaseCompleted then
		local priceRobux = data.priceRobux
		local productId = data.productId
		if type(priceRobux) == "number" and type(productId) == "string" then
			local economyFields = if type(data.productType) == "string" then { productType = data.productType } else nil
			local economyOk = pcall(function()
				Analytics:LogEconomyEvent(
					player,
					Enum.AnalyticsEconomyFlowType.Source,
					"Robux",
					priceRobux,
					0,
					"IAP",
					productId,
					economyFields
				)
			end)
			if not economyOk then
				counters.failed += 1
			end
		end
	end
	counters.forwarded += 1
	return true
end

-- Atomically drain the queue (Telemetry.flush swaps the table, so concurrent
-- drain triggers — cadence / leave / shutdown — can never double-send a row)
-- and forward the batch. Non-yielding end to end.
local function drain(reason: string): ()
	local batch: { Types.Envelope } = Telemetry.flush()
	for _, envelope in batch do
		forwardEnvelope(envelope)
	end
	if #batch > 0 then
		print(
			string.format(
				"[AnalyticsService] flushed %d event(s) (%s): forwarded=%d serverActor=%d rejectedPii=%d unresolvable=%d failed=%d",
				#batch,
				reason,
				counters.forwarded,
				counters.serverActorEvents,
				counters.rejectedPii,
				counters.unresolvable,
				counters.failed
			)
		)
	end
end

----------------------------------------------------------------------
-- Loops + lifecycle
----------------------------------------------------------------------

-- §12.2 item 5: drain every FLUSH_INTERVAL seconds -- TUNE AT PLAYTEST. A
-- task.wait accumulator loop — the same heartbeat-driven idiom as
-- ProfileService's autosave loop (ProfileService/init.luau:876-885).
task.spawn(function()
	while true do
		task.wait(FLUSH_INTERVAL)
		drain("cadence")
	end
end)

-- Final flush on player leave (§12.2 item 5). Runs after ProfileService's
-- PlayerRemoving handler (connection order = require order; the wiring note
-- above pins this module after ProfileService), so the SessionEnded that
-- handler pushes is inside this drain — and the leaving Player is still
-- resolvable during PlayerRemoving, so its own queued rows forward here.
Players.PlayerRemoving:Connect(function(_player: Player)
	drain("playerLeave")
end)

-- Final flush on shutdown, inside the 25 s BindToClose budget (§12.2 item 5;
-- PROTOCOL §5.3 headroom inside Roblox's ~30 s window — the same budget
-- ProfileService's SHUTDOWN_BUDGET reserves). The drain is fully non-yielding,
-- so it completes inside that budget by construction.
game:BindToClose(function()
	drain("shutdown")
end)

----------------------------------------------------------------------
-- Public API
----------------------------------------------------------------------

local AnalyticsService = {}

-- Manual off-cadence drain for the Main-PC §12.2 exit verification (observe
-- counters between triggers without waiting out the 30 s cadence).
function AnalyticsService.drainNow(reason: string): ()
	drain(reason)
end

-- Data-health counters for the §12.2 exit cross-check (counts only — no
-- payload exposure). Snapshot copy, never the live table.
function AnalyticsService.getCounters(): { [string]: number }
	return table.clone(counters)
end

return AnalyticsService
