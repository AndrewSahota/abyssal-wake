--!strict
-- EventCalendar spec (DUAL-PC-MASTER-PLAN Phase 2, deliverable 2): the
-- live-ops rotation's long-horizon determinism — 52 consecutive weeks from a
-- fixed epoch, pinned from BOTH sides.
--
-- DERIVATION METHOD (independent re-derivation, NOT a snapshot table):
-- The production rotation is a pure function of the clock (LiveOpsService
-- computeWindow, init.luau:281-293): windowNumber = floor((now − anchorWeek0)
-- / windowSeconds) + 1 and event = LAUNCH_EVENTS[((windowNumber − 1) %
-- #LAUNCH_EVENTS) + 1]. It is re-derived here from first principles:
--   * the anchor instant is found WITHOUT the production arithmetic — the
--     test scans UTC epoch days 0..6 with os.date("!*t", d*86400) for the
--     first day whose Lua wday equals the config's rotationWeekdayUtc + 1
--     (the documented 1=Sunday→Lua-wday correction) and stamps the config's
--     rotationHourUtc on it;
--   * each week's expected event id is computed by LOCAL floor/mod math over
--     that independently-found anchor, against a cycle id list TRANSCRIBED
--     by hand into this file (then asserted equal to LiveOpsConfig's
--     LAUNCH_EVENTS ids, so config drift is caught too).
-- The production side is the REAL code: LiveOpsService is stub-loaded under
-- Lune (same loadstring posture as MonetizationWeeklyCaps.spec — it binds
-- game services and self-boots) once per week with a fake os.time(), so
-- computeWindow runs for real inside its boot path and getWindowState()
-- returns what production would serve. Neither side calls the other: the
-- expectation is computed by this file's math, the actual by the shipped
-- module, and the test catches any future drift between them.
--
-- Also pinned:
--   * every week's window start/end lands exactly on Friday 00:00 UTC and
--     matches MonetizationService's WEEK_CAP_ANCHOR cadence (§8.3.2: the
--     weekly caps reset on the SAME Friday 00:00 UTC clock as events) — the
--     real WEEK_CAP_ANCHOR table + weekCapMarker() from a stub-loaded
--     MonetizationService, compared against this file's independent anchors;
--   * no week has an empty/malformed event: the served id/name are non-empty
--     and resolve to a LAUNCH_EVENTS def carrying the full EventDef shape
--     (id/name repeated, modifiers array, propTags array).

local LiveOpsConfig = require("../shared/LiveOpsConfig")
local ProductCatalog = require("../shared/ProductCatalog")
local ReceiptLedger = require("../shared/ReceiptLedger")
local roblox = require("@lune/roblox")
local fs = require("@lune/fs")

local ROTATION = LiveOpsConfig.EVENT_ROTATION

--------------------------------------------------------------------------------
-- Independent expectation inputs (transcribed — the production tables are
-- only used to VERIFY these transcriptions, never to compute the answer)
--------------------------------------------------------------------------------

-- The rotation cycle in array order, transcribed by hand from
-- LiveOpsConfig.LAUNCH_EVENTS (LiveOpsConfig init.luau:118-209). The test
-- asserts this list against the real config below, so an order change or an
-- added event fails loudly here before the 52-week pin can pass vacuously.
local EXPECTED_CYCLE_IDS = {
	"doubloonFestival",
	"krakenSeason",
	"petalRegatta",
	"pirateArmada",
	"goldenCurrent",
	"fleetSurge",
}

-- The fixed epoch: 2026-01-02 00:00:00 UTC, a Friday. 52 windows from here.
local EPOCH = 1767312000
local WEEK_SECONDS = 604800 -- 7 × 86400; asserted against the config below

-- Lua wday for Friday (1 = Sunday). Derived from the config's numbering (the
-- documented +1 correction, LiveOpsService init.luau:260-266) but verified
-- against os.date itself in the independent-anchor scan: the scan only
-- accepts a day whose real UTC weekday matches.
local EXPECTED_ANCHOR_WDAY_LUA = ROTATION.rotationWeekdayUtc + 1

--------------------------------------------------------------------------------
-- Stub loaders (loadstring + require-time environment stubs — the production
-- modules are never reshaped for these tests)
--------------------------------------------------------------------------------

local function makeSignal()
	return {
		Connect = function(_self, _fn)
			return { Disconnect = function() end }
		end,
	}
end

-- Loads the REAL LiveOpsService with os.time() pinned to `fakeNow`, so the
-- boot-path computeWindow publishes exactly the window production would
-- serve at that instant. The rotation loop (task.spawn) is stubbed off.
local function loadLiveOpsServiceAt(fakeNow: number, telemetry: any): any
	local fakeCollectionService = {
		GetTagged = function(_self, _tag)
			return {}
		end,
		GetInstanceAddedSignal = function(_self, _tag)
			return makeSignal()
		end,
		GetInstanceRemovedSignal = function(_self, _tag)
			return makeSignal()
		end,
	}

	-- Remotes folder returns nil for every remote (bounded-wait path): the
	-- module warns and degrades to banner-less/window-display-less, which is
	-- the shipped posture for a missing remote.
	local fakeRemotesFolder = {
		WaitForChild = function(_self, _name, _timeout)
			return nil
		end,
	}
	local sentinelLiveOpsConfig = { Name = "LiveOpsConfig" }
	local sentinelProductCatalog = { Name = "ProductCatalog" }
	local sentinelProfileData = { Name = "ProfileData" }
	local sentinelTelemetry = { Name = "Telemetry" }
	local fakeSharedFolder = {
		WaitForChild = function(_self, name)
			if name == "LiveOpsConfig" then
				return sentinelLiveOpsConfig
			elseif name == "ProductCatalog" then
				return sentinelProductCatalog
			elseif name == "ProfileData" then
				return sentinelProfileData
			elseif name == "Telemetry" then
				return sentinelTelemetry
			end
			error("fakeShared (EventCalendar stub): unexpected WaitForChild " .. tostring(name))
		end,
	}
	local fakeReplicatedStorage = {
		WaitForChild = function(_self, name)
			if name == "Remotes" then
				return fakeRemotesFolder
			elseif name == "Shared" then
				return fakeSharedFolder
			end
			error("fakeReplicatedStorage (EventCalendar stub): unexpected WaitForChild " .. tostring(name))
		end,
	}
	local sentinelProfileService = { Name = "ProfileService" }
	local fakeProfileService = {
		getProfile = function(_player)
			return nil
		end,
		isLoaded = function(_player)
			return false
		end,
		fireSync = function(_player) end,
	}
	local fakeGame = {
		GetService = function(_self, serviceName)
			if serviceName == "CollectionService" then
				return fakeCollectionService
			elseif serviceName == "ReplicatedStorage" then
				return fakeReplicatedStorage
			end
			error("fakeGame (EventCalendar stub): unexpected service " .. tostring(serviceName))
		end,
	}

	local requireMap = {
		[sentinelLiveOpsConfig] = LiveOpsConfig,
		[sentinelProductCatalog] = ProductCatalog,
		[sentinelProfileData] = require("../shared/ProfileData"),
		[sentinelTelemetry] = telemetry,
		[sentinelProfileService] = fakeProfileService,
	}

	local source = fs.readFile("src/server/LiveOpsService/init.luau")
	local chunk = assert(loadstring(source, "=src/server/LiveOpsService/init.luau"))
	setfenv(
		chunk,
		setmetatable({
			game = fakeGame,
			script = {
				Parent = {
					WaitForChild = function(_self, _name)
						return sentinelProfileService
					end,
				},
			},
			require = function(target)
				local module = requireMap[target]
				if module ~= nil then
					return module
				end
				error("LiveOpsService (EventCalendar stub): unexpected require target " .. tostring(target))
			end,
			-- os.time pinned, os.date (the boot self-check) stays real.
			os = setmetatable({
				time = function()
					return fakeNow
				end,
			}, { __index = os }),
			-- The rotation loop must never run under the stub: no-op spawn.
			task = { spawn = function() end, wait = function() end },
			print = function() end, -- 52 loads × boot prints: keep the report readable
			-- The nil-remotes boot path warns-and-degrades on EVERY load
			-- (banner/state remote waits fall through to the real warn): keep
			-- the report readable.
			warn = function() end,
		}, { __index = getfenv(chunk) })
	)
	return chunk()
end

-- Loads the REAL MonetizationService (same posture as
-- MonetizationWeeklyCaps.spec's loader) to read WEEK_CAP_ANCHOR and
-- weekCapMarker — the anchor constants the §8.3.2 weekly-cap clock actually
-- consumes. Only the require-time bindings are stubbed.
local function loadMonetizationService(telemetry: any): any
	local control = {
		profile = nil,
		writeSuspended = false,
		player = { UserId = 4242 },
	}
	local fakeProfileService = {
		getProfile = function(_player)
			return control.profile
		end,
		isLoaded = function(_player)
			return control.profile ~= nil
		end,
		fireSync = function(_player) end,
		forceSave = function(_player)
			return true
		end,
		isWriteSuspended = function(_player)
			return control.writeSuspended
		end,
	}
	local fakeMarketplaceService = {}
	local fakeTextService = {}
	local fakePlayers = {
		PlayerAdded = makeSignal(),
		PlayerRemoving = makeSignal(),
		GetPlayers = function(_self)
			return {}
		end,
		GetPlayerByUserId = function(_self, userId)
			if userId == control.player.UserId then
				return control.player
			end
			return nil
		end,
	}
	local sentinelLiveOpsConfig = { Name = "LiveOpsConfig" }
	local sentinelProductCatalog = { Name = "ProductCatalog" }
	local sentinelProfileData = { Name = "ProfileData" }
	local sentinelReceiptLedger = { Name = "ReceiptLedger" }
	local sentinelProfileService = { Name = "ProfileService" }
	local sentinelTypes = { Name = "Types" }
	local sentinelTelemetry = {
		Name = "Telemetry",
		WaitForChild = function(_self, name)
			if name == "Types" then
				return sentinelTypes
			end
			error("fakeTelemetry (EventCalendar stub): unexpected WaitForChild " .. tostring(name))
		end,
	}
	local fakeSharedFolder = {
		WaitForChild = function(_self, name)
			if name == "LiveOpsConfig" then
				return sentinelLiveOpsConfig
			elseif name == "ProductCatalog" then
				return sentinelProductCatalog
			elseif name == "ProfileData" then
				return sentinelProfileData
			elseif name == "ReceiptLedger" then
				return sentinelReceiptLedger
			elseif name == "Telemetry" then
				return sentinelTelemetry
			end
			error("fakeShared (EventCalendar stub): unexpected WaitForChild " .. tostring(name))
		end,
	}
	local fakeServerFolder = {
		WaitForChild = function(_self, name)
			if name == "ProfileService" then
				return sentinelProfileService
			end
			error("fakeServer (EventCalendar stub): unexpected WaitForChild " .. tostring(name))
		end,
	}
	local fakeReplicatedStorage = {
		WaitForChild = function(_self, name)
			if name == "Shared" then
				return fakeSharedFolder
			end
			error("fakeReplicatedStorage (EventCalendar stub): unexpected WaitForChild " .. tostring(name))
		end,
	}
	local fakeGame = {
		GetService = function(_self, serviceName)
			if serviceName == "MarketplaceService" then
				return fakeMarketplaceService
			elseif serviceName == "Players" then
				return fakePlayers
			elseif serviceName == "ReplicatedStorage" then
				return fakeReplicatedStorage
			elseif serviceName == "TextService" then
				return fakeTextService
			end
			error("fakeGame (EventCalendar stub): unexpected service " .. tostring(serviceName))
		end,
	}
	local requireMap = {
		[sentinelLiveOpsConfig] = LiveOpsConfig,
		[sentinelProductCatalog] = ProductCatalog,
		[sentinelProfileData] = require("../shared/ProfileData"),
		[sentinelReceiptLedger] = ReceiptLedger,
		[sentinelTelemetry] = telemetry,
		[sentinelTypes] = {},
		[sentinelProfileService] = fakeProfileService,
	}
	local source = fs.readFile("src/server/MonetizationService/init.luau")
	local chunk = assert(loadstring(source, "=src/server/MonetizationService/init.luau"))
	setfenv(
		chunk,
		setmetatable({
			game = fakeGame,
			script = { Parent = fakeServerFolder },
			require = function(target)
				local module = requireMap[target]
				if module ~= nil then
					return module
				end
				error("MonetizationService (EventCalendar stub): unexpected require target " .. tostring(target))
			end,
			Enum = roblox.Enum,
			-- MonetizationService builds its crate RNG at require time
			-- (init.luau:521 Random.new()): a seeded deterministic stand-in.
			Random = setmetatable({}, {
				__index = function(_t, key)
					if key == "new" then
						return function(_seed)
							return {
								NextNumber = function(_self, min, max)
									local low = min or 0
									local high = max or 1
									return math.random(low, high)
								end,
							}
						end
					end
					error("Random (EventCalendar stub): unexpected member " .. tostring(key))
				end,
			}),
			task = { spawn = function() end, wait = function() end },
			print = function() end,
			warn = function() end, -- boot-path warns (missing remotes): keep the report readable
		}, { __index = getfenv(chunk) })
	)
	return chunk()
end

--------------------------------------------------------------------------------
-- The independent expectation (deliberately NOT the production arithmetic:
-- no (ANCHOR_WDAY_LUA - 5) % 7 shortcut — the anchor day is FOUND by asking
-- os.date, and the week math is local floor/mod)
--------------------------------------------------------------------------------

-- First UTC epoch day whose real UTC weekday is the configured anchor
-- weekday, found by scanning the first 7 days of the epoch with os.date.
local function findFirstAnchorDay(): number
	for d = 0, 6 do
		local probe = os.date("!*t", d * 86400) :: any
		if probe.wday == EXPECTED_ANCHOR_WDAY_LUA then
			return d
		end
	end
	error("no anchor weekday found in the first 7 UTC days — the +1 wday correction must have drifted")
end

local firstAnchorDay = findFirstAnchorDay()
local INDEPENDENT_WEEK0 = firstAnchorDay * 86400 + ROTATION.rotationHourUtc * 3600

-- Expected event id for the window whose start is `windowStart`, computed
-- with local floor/mod math over the independent anchor and the transcribed
-- cycle list. N counts whole windows since the anchor (1-based).
local function expectedEventId(windowStart: number): string
	local weekNumber = math.floor((windowStart - INDEPENDENT_WEEK0) / WEEK_SECONDS) + 1
	return EXPECTED_CYCLE_IDS[((weekNumber - 1) % #EXPECTED_CYCLE_IDS) + 1]
end

--------------------------------------------------------------------------------
-- Shared module-scope state. TestEZ injects TestShared into the spec's ROOT
-- callback environment only (MonetizationWeeklyCaps.spec precedent), so the
-- stub loads happen at the top of the root callback below — before any
-- describe/it registers or runs.
--------------------------------------------------------------------------------

local telemetry: any
local monetization: any
local ANCHOR: any

return function()
	telemetry = TestShared.Telemetry
	monetization = loadMonetizationService(telemetry)
	ANCHOR = monetization.WEEK_CAP_ANCHOR

	describe("independent anchor derivation", function()
		it("transcribes the rotation cycle exactly as LiveOpsConfig ships it", function()
			expect(#EXPECTED_CYCLE_IDS).to.equal(#LiveOpsConfig.LAUNCH_EVENTS)
			for i, eventId in EXPECTED_CYCLE_IDS do
				expect(LiveOpsConfig.LAUNCH_EVENTS[i].id).to.equal(eventId)
				expect(#LiveOpsConfig.LAUNCH_EVENTS[i].name > 0).to.equal(true)
			end
		end)

		it("finds the first Friday 00:00 UTC anchor from os.date, not from the production arithmetic", function()
			local probe = os.date("!*t", INDEPENDENT_WEEK0) :: any
			expect(probe.wday).to.equal(EXPECTED_ANCHOR_WDAY_LUA) -- Friday in Lua wday
			expect(probe.hour).to.equal(ROTATION.rotationHourUtc)
			expect(probe.min).to.equal(0)
			-- The fixed epoch itself IS an anchor-aligned Friday 00:00 UTC.
			local epochProbe = os.date("!*t", EPOCH) :: any
			expect(epochProbe.wday).to.equal(EXPECTED_ANCHOR_WDAY_LUA)
			expect(epochProbe.hour).to.equal(0)
			expect(epochProbe.min).to.equal(0)
			expect((EPOCH - INDEPENDENT_WEEK0) % WEEK_SECONDS).to.equal(0)
		end)

		it("keeps the config's window length at exactly the 7-day test week", function()
			expect(ROTATION.windowLengthDays * 86400).to.equal(WEEK_SECONDS)
		end)
	end)

	describe("MonetizationService.WEEK_CAP_ANCHOR — the §8.3.2 shared Friday clock", function()
		it("anchors on the same first-Friday-00:00-UTC instant the test derived independently", function()
			expect(ANCHOR.week0).to.equal(INDEPENDENT_WEEK0)
			expect(ANCHOR.weekSeconds).to.equal(WEEK_SECONDS)
			expect(ANCHOR.wdayLua).to.equal(EXPECTED_ANCHOR_WDAY_LUA)
		end)

		it("indexes every one of the 52 weeks at the same week number the test computes", function()
			local baseWeek = (EPOCH - ANCHOR.week0) / ANCHOR.weekSeconds
			expect(baseWeek % 1).to.equal(0) -- the fixed epoch IS a cap boundary
			for i = 0, 51 do
				local now = EPOCH + i * WEEK_SECONDS
				local marker = monetization.weekCapMarker(now)
				local week = string.match(marker, "^MonCapWeek_(%d+)$")
				expect(week).to.be.a("string")
				expect(tonumber(week :: string)).to.equal(baseWeek + i)
			end
		end)
	end)

	describe("52 consecutive weeks from the fixed epoch (2026-01-02 00:00 UTC)", function()
		it("serves the independently-computed event id for every week", function()
			for i = 0, 51 do
				local now = EPOCH + i * WEEK_SECONDS
				local liveOps = loadLiveOpsServiceAt(now, telemetry)
				local state = liveOps.getWindowState()
				expect(state.eventId).to.equal(expectedEventId(now))
			end
		end)

		it("serves window boundaries exactly on the test's Friday 00:00 UTC grid", function()
			for i = 0, 51 do
				local now = EPOCH + i * WEEK_SECONDS
				local liveOps = loadLiveOpsServiceAt(now, telemetry)
				local state = liveOps.getWindowState()
				expect(state.windowStart).to.equal(now)
				expect(state.windowEnd).to.equal(now + WEEK_SECONDS)
				local probe = os.date("!*t", state.windowStart) :: any
				expect(probe.wday).to.equal(EXPECTED_ANCHOR_WDAY_LUA)
				expect(probe.hour).to.equal(0)
				expect(probe.min).to.equal(0)
			end
		end)

		it("serves a real remaining time at each window's open instant", function()
			for i = 0, 51 do
				local now = EPOCH + i * WEEK_SECONDS
				local liveOps = loadLiveOpsServiceAt(now, telemetry)
				local state = liveOps.getWindowState()
				expect(state.remainingSeconds).to.equal(WEEK_SECONDS)
			end
		end)

		it("never serves an empty or malformed event", function()
			local defsById: { [string]: any } = {}
			for _, def in LiveOpsConfig.LAUNCH_EVENTS do
				defsById[def.id] = def
			end
			for i = 0, 51 do
				local now = EPOCH + i * WEEK_SECONDS
				local liveOps = loadLiveOpsServiceAt(now, telemetry)
				local state = liveOps.getWindowState()
				expect(type(state.eventId)).to.equal("string")
				expect(#state.eventId > 0).to.equal(true)
				expect(type(state.eventName)).to.equal("string")
				expect(#state.eventName > 0).to.equal(true)
				local def = defsById[state.eventId]
				expect(def).to.be.ok() -- the id resolves to a frozen LAUNCH_EVENTS def
				expect(def.id).to.equal(state.eventId) -- the def repeats its id (DOUBLOON_SOURCES pattern)
				expect(def.name).to.equal(state.eventName)
				expect(type(def.modifiers)).to.equal("table") -- array; petalRegatta's is empty by design
				expect(type(def.propTags)).to.equal("table")
				expect(#def.propTags >= 1).to.equal(true) -- every launch event toggles its dressing
				for _, modifier in def.modifiers do
					expect(type(modifier.kind)).to.equal("string")
					expect(type(modifier.value)).to.equal("number")
					expect(modifier.value >= 1).to.equal(true)
				end
			end
		end)
	end)
end
