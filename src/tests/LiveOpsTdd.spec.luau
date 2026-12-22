--!strict
-- LiveOpsTdd spec (C-36 TDD sweep — live-ops/telemetry/analytics unit).
-- Covers the three untested surfaces the C-36 audit found in the unit:
--   1. Shared/Telemetry  — payload-shape contract of the typed builders, the
--      closed/frozen event catalog, the funnel helper, and the bounded queue
--      (push / flush / drop-oldest / droppedCount). No spec covered ANY of it.
--   2. Server/AnalyticsService — the M5 transport's privacy gates (rule-5
--      forbidden keys, closed namespace whitelist), payload flattening, the
--      PurchaseCompleted economy event, and the aggregation counters
--      (getCounters / drainNow). Stub-loaded with loadstring like
--      EventCalendar.spec — the module binds game services and self-boots.
--   3. Server/LiveOpsService — the participation bookkeeping (EventDay_ day
--      markers, EventParticipated day-dedup with utcDay, the per-event
--      reward grant with ownedCosmetics delivery, the stale-marker sweep),
--      getModifier's identity defaults, mid-window getWindowState, the
--      shipRegionDrop server validation, and the §12.5 EventStateRequest
--      rate gate. Same stub-load posture, with os.time AND os.clock pinned
--      so every test is deterministic (no wall-clock waits).
--
-- EventCalendar.spec pins the 52-week rotation math (computeWindow); this
-- file does NOT re-derive that — it covers what the two existing unit specs
-- left untested.

local fs = require("@lune/fs")
local roblox = require("@lune/roblox")

local LiveOpsConfig = require("../shared/LiveOpsConfig")

--------------------------------------------------------------------------------
-- Telemetry shim (the run.luau loadTelemetry posture — the module resolves
-- its Types submodule through the Roblox instance tree, script.Types, which
-- Lune cannot resolve). Each call returns a FRESH instance with its own
-- queue, so tests never observe another spec's pushed envelopes.
--------------------------------------------------------------------------------

local function loadTelemetryShim(): any
	local typesPath = "src/shared/Telemetry/Types.luau"
	local typesMod = assert(loadstring(fs.readFile(typesPath), "=" .. typesPath))()

	local initPath = "src/shared/Telemetry/init.luau"
	local chunk = assert(loadstring(fs.readFile(initPath), "=" .. initPath))
	local fakeScript = { Types = typesMod }
	setfenv(
		chunk,
		setmetatable({
			script = fakeScript,
			require = function(target: any): any
				if target == fakeScript.Types then
					return typesMod
				end
				error("Telemetry (LiveOpsTdd shim): unexpected require target " .. tostring(target))
			end,
		}, { __index = getfenv(chunk) })
	)
	return chunk()
end

--------------------------------------------------------------------------------
-- AnalyticsService stub loader. The real module binds Players /
-- ReplicatedStorage / the Roblox AnalyticsService backend and self-boots a
-- cadence loop; under the stub task.spawn is a no-op (the loop never runs —
-- drains happen only through drainNow, fully deterministic).
--------------------------------------------------------------------------------

type AnalyticsHarness = {
	module: any,
	logs: { { [string]: any } },
	player: any,
	getCounters: () -> { [string]: number },
	push: (envelope: any) -> (),
	drain: () -> (),
	backend: { throwNext: boolean },
}

local function loadAnalyticsService(telemetry: any): AnalyticsHarness
	local logs: { { [string]: any } } = {}
	local backend = { throwNext = false }
	local fakeAnalyticsService = {
		LogCustomEvent = function(_self: any, player: any, eventName: any, _value: any, customFields: any)
			table.insert(logs, {
				kind = "custom",
				player = player,
				eventName = eventName,
				fields = customFields,
			})
			if backend.throwNext then
				error("AnalyticsService unavailable (stub)")
			end
		end,
		LogEconomyEvent = function(
			_self: any,
			player: any,
			flowType: any,
			currencyType: any,
			amount: any,
			endingBalance: any,
			transactionType: any,
			itemSku: any,
			customFields: any
		)
			table.insert(logs, {
				kind = "economy",
				player = player,
				flowType = flowType,
				currencyType = currencyType,
				amount = amount,
				endingBalance = endingBalance,
				transactionType = transactionType,
				itemSku = itemSku,
				customFields = customFields,
			})
			if backend.throwNext then
				error("AnalyticsService unavailable (stub)")
			end
		end,
	}

	local livePlayer = roblox.Instance.new("Player")
	livePlayer.UserId = 4242
	local fakePlayers = {
		PlayerRemoving = {
			Connect = function(_self: any, _fn: any)
				return { Disconnect = function() end }
			end,
		},
		GetPlayerByUserId = function(_self: any, userId: number): any
			if userId == livePlayer.UserId then
				return livePlayer
			end
			return nil
		end,
	}
	local bindToCloseBox: { fns: { any } } = { fns = {} }

	local typesMod = assert(loadstring(fs.readFile("src/shared/Telemetry/Types.luau"), "=types2"))()
	local telemetryNode: any = { Name = "Telemetry" }
	function telemetryNode:WaitForChild(name: string): any
		if name == "Types" then
			return "ANALYTICS_TYPES_SENTINEL"
		end
		error("AnalyticsService (LiveOpsTdd shim): unexpected telemetry child " .. tostring(name))
	end
	local fakeShared = {
		WaitForChild = function(_self: any, name: string): any
			if name == "Telemetry" then
				return telemetryNode
			end
			error("AnalyticsService (LiveOpsTdd shim): unexpected shared child " .. tostring(name))
		end,
	}
	local fakeRS = {
		WaitForChild = function(_self: any, name: string): any
			if name == "Shared" then
				return fakeShared
			end
			error("AnalyticsService (LiveOpsTdd shim): unexpected ReplicatedStorage child " .. tostring(name))
		end,
	}
	local fakeGame = {
		GetService = function(_self: any, serviceName: string): any
			if serviceName == "Players" then
				return fakePlayers
			elseif serviceName == "AnalyticsService" then
				return fakeAnalyticsService
			elseif serviceName == "ReplicatedStorage" then
				return fakeRS
			end
			error("AnalyticsService (LiveOpsTdd shim): unexpected service " .. tostring(serviceName))
		end,
		BindToClose = function(_self: any, fn: any)
			table.insert(bindToCloseBox.fns, fn)
		end,
	}

	local function stubRequire(target: any): any
		if target == telemetryNode then
			return telemetry
		elseif target == "ANALYTICS_TYPES_SENTINEL" then
			return typesMod
		end
		error("AnalyticsService (LiveOpsTdd shim): unexpected require target " .. tostring(target))
	end

	local source = fs.readFile("src/server/AnalyticsService/init.luau")
	local chunk = assert(loadstring(source, "=src/server/AnalyticsService/init.luau"))
	setfenv(
		chunk,
		setmetatable({
			game = fakeGame,
			require = stubRequire,
			Enum = { AnalyticsEconomyFlowType = { Source = "Source" } },
			task = { spawn = function() end, wait = function() end },
			print = function() end,
			warn = function() end,
		}, { __index = getfenv(chunk) })
	)
	local mod = chunk()

	return {
		module = mod,
		logs = logs,
		player = livePlayer,
		getCounters = function(): { [string]: number }
			return mod.getCounters()
		end,
		push = function(envelope: any)
			telemetry.push(envelope)
		end,
		drain = function()
			mod.drainNow("LiveOpsTdd.spec")
		end,
		backend = backend,
	}
end

--------------------------------------------------------------------------------
-- LiveOpsService stub loader. Pinned os.time + os.clock (deterministic),
-- controlled profile box (the ProfileService harness fake), real remote
-- folder mocks (KrakenBanner + EventStateRequest), and a CollectionService
-- stub with a working tag store so the prop-toggle path actually runs.
--------------------------------------------------------------------------------

type LiveOpsHarness = {
	module: any,
	profileBox: { value: any },
	syncLog: { string },
	bannerLog: { string },
	stateReplies: { any },
	stateHandler: { fn: any },
	tagStore: { [string]: { any } },
	addTag: (inst: any, tag: string) -> (),
	telemetry: any,
}

local function loadLiveOpsService(fakeNowRef: { now: number }, fakeClockRef: { clk: number }): LiveOpsHarness
	local telemetry = loadTelemetryShim()

	local profileBox: { value: any } = { value = nil }
	local syncLog: { string } = {}
	local fakeProfileService = {
		getProfile = function(_player: any): any
			return profileBox.value
		end,
		isLoaded = function(_player: any): boolean
			return profileBox.value ~= nil
		end,
		fireSync = function(_player: any)
			table.insert(syncLog, "sync")
		end,
	}

	local tagStore: { [string]: { any } } = {}
	local addedCallbacks: { [string]: { any } } = {}
	local function makeSignal()
		return {
			Connect = function(_self: any, _fn: any)
				return { Disconnect = function() end }
			end,
		}
	end
	local fakeCollectionService = {
		GetTagged = function(_self: any, tag: string): { any }
			return tagStore[tag] or {}
		end,
		GetInstanceAddedSignal = function(_self: any, tag: string): any
			addedCallbacks[tag] = addedCallbacks[tag] or {}
			local callbacks = addedCallbacks[tag]
			return {
				Connect = function(_self2: any, fn: any)
					table.insert(callbacks, fn)
					return { Disconnect = function() end }
				end,
			}
		end,
		GetInstanceRemovedSignal = function(_self: any, _tag: string): any
			return makeSignal()
		end,
	}
	local function addTag(inst: any, tag: string)
		tagStore[tag] = tagStore[tag] or {}
		table.insert(tagStore[tag], inst)
		for _, fn in (addedCallbacks[tag] or {}) do
			fn(inst)
		end
	end

	local bannerLog: { string } = {}
	local bannerRemote: any = {
		FireAllClients = function(_self: any, text: string)
			table.insert(bannerLog, text)
		end,
	}
	local stateReplies: { any } = {}
	local stateHandler: { fn: any } = { fn = nil }
	local stateRemote: any = {
		OnServerEvent = {
			Connect = function(_self: any, fn: any)
				stateHandler.fn = fn
				return { Disconnect = function() end }
			end,
		},
		FireClient = function(_self: any, player: any, state: any)
			table.insert(stateReplies, { player = player, state = state })
		end,
	}
	local fakeRemotesFolder = {
		WaitForChild = function(_self: any, name: string, _timeout: number?): any
			if name == "KrakenBanner" then
				return bannerRemote
			elseif name == "EventStateRequest" then
				return stateRemote
			end
			return nil
		end,
	}

	local sentinelLiveOpsConfig = { Name = "LiveOpsConfig" }
	local sentinelProductCatalog = { Name = "ProductCatalog" }
	local sentinelProfileData = { Name = "ProfileData" }
	local sentinelTelemetry = { Name = "Telemetry" }
	local fakeSharedFolder = {
		WaitForChild = function(_self: any, name: string): any
			if name == "LiveOpsConfig" then
				return sentinelLiveOpsConfig
			elseif name == "ProductCatalog" then
				return sentinelProductCatalog
			elseif name == "ProfileData" then
				return sentinelProfileData
			elseif name == "Telemetry" then
				return sentinelTelemetry
			end
			error("LiveOpsService (LiveOpsTdd shim): unexpected Shared child " .. tostring(name))
		end,
	}
	local fakeRS = {
		WaitForChild = function(_self: any, name: string): any
			if name == "Remotes" then
				return fakeRemotesFolder
			elseif name == "Shared" then
				return fakeSharedFolder
			end
			error("LiveOpsService (LiveOpsTdd shim): unexpected ReplicatedStorage child " .. tostring(name))
		end,
	}
	local fakeGame = {
		GetService = function(_self: any, serviceName: string): any
			if serviceName == "CollectionService" then
				return fakeCollectionService
			elseif serviceName == "ReplicatedStorage" then
				return fakeRS
			end
			error("LiveOpsService (LiveOpsTdd shim): unexpected service " .. tostring(serviceName))
		end,
	}
	local sentinelProfileService = { Name = "ProfileService" }
	local requireMap = {
		[sentinelLiveOpsConfig] = LiveOpsConfig,
		[sentinelProductCatalog] = require("../shared/ProductCatalog"),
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
					WaitForChild = function(_self: any, _name: string): any
						return sentinelProfileService
					end,
				},
			},
			require = function(target: any): any
				local mod = requireMap[target]
				if mod ~= nil then
					return mod
				end
				error("LiveOpsService (LiveOpsTdd shim): unexpected require target " .. tostring(target))
			end,
			os = setmetatable({
				time = function(): number
					return fakeNowRef.now
				end,
				clock = function(): number
					return fakeClockRef.clk
				end,
			}, { __index = os }),
			task = { spawn = function() end, wait = function() end },
			print = function() end,
			warn = function() end,
		}, { __index = getfenv(chunk) })
	)
	local mod = chunk()
	telemetry.flush() -- drop the boot EventWindowStart so tests assert only their own pushes

	return {
		module = mod,
		profileBox = profileBox,
		syncLog = syncLog,
		bannerLog = bannerLog,
		stateReplies = stateReplies,
		stateHandler = stateHandler,
		tagStore = tagStore,
		addTag = addTag,
		telemetry = telemetry,
	}
end

--------------------------------------------------------------------------------
-- Shared helpers
--------------------------------------------------------------------------------

-- Anchor epoch math re-derived from the config, mirroring EventCalendar.spec's
-- independent derivation (scan os.date for the first anchor weekday, NOT the
-- production arithmetic).
local ROTATION = LiveOpsConfig.EVENT_ROTATION
local ANCHOR_WDAY_LUA = ROTATION.rotationWeekdayUtc + 1 -- config numbering -> Lua os.date wday
local ANCHOR_FIRST_DAY = (function(): number
	for d = 0, 6 do
		local probe = os.date("!*t", d * 86400) :: any
		if probe.wday == ANCHOR_WDAY_LUA then
			return d
		end
	end
	error("no anchor weekday found in the first 7 UTC days")
end)()
local ANCHOR_WEEK0 = ANCHOR_FIRST_DAY * 86400 + ROTATION.rotationHourUtc * 3600
local WEEK_SECONDS = ROTATION.windowLengthDays * 86400

-- The 1-based window index N whose event is `eventId`, and its start instant.
local function windowFor(eventId: string): (number, number)
	for n = 1, 64 do
		local start = ANCHOR_WEEK0 + (n - 1) * WEEK_SECONDS
		local def = LiveOpsConfig.LAUNCH_EVENTS[((n - 1) % #LiveOpsConfig.LAUNCH_EVENTS) + 1]
		if def.id == eventId then
			return n, start
		end
	end
	error("event not found in 64 windows: " .. eventId)
end

-- Exact data-key-set equality (envelope payload shape pinning).
local function dataKeysEqual(data: { [string]: any }, expected: { string }): boolean
	local seen: { [string]: boolean } = {}
	local count = 0
	for key in data do
		count += 1
		seen[key] = true
	end
	if count ~= #expected then
		return false
	end
	for _, key in expected do
		if not seen[key] then
			return false
		end
	end
	return true
end

return function()
	--------------------------------------------------------------------------------
	-- Telemetry — payload shapes & queue
	--------------------------------------------------------------------------------

	local Telemetry = loadTelemetryShim()

	describe("Telemetry — envelope builders & payload shapes", function()
		it(
			"stamps every envelope with the catalog event name, userId, a unix-t timestamp and the exact typed payload",
			function()
				local cases: {
					{
						call: () -> any,
						name: string,
						userId: number,
						keys: { string },
						check: (data: { [string]: any }) -> boolean,
					}
				} =
					{
						{
							call = function()
								return Telemetry.newJoined(1)
							end,
							name = "Joined",
							userId = 1,
							keys = {},
							check = function()
								return true
							end,
						},
						{
							call = function()
								return Telemetry.newBoardedBoat(1, 3)
							end,
							name = "BoardedBoat",
							userId = 1,
							keys = { "boatTier" },
							check = function(data)
								return data.boatTier == 3
							end,
						},
						{
							call = function()
								return Telemetry.newFirstSale(1, 25, 125, 2)
							end,
							name = "FirstSale",
							userId = 1,
							keys = { "payout", "newTotal", "itemsSold" },
							check = function(data)
								return data.payout == 25 and data.newTotal == 125 and data.itemsSold == 2
							end,
						},
						{
							call = function()
								return Telemetry.newEventWindowStart(0, "goldenCurrent", 604800)
							end,
							name = "EventWindowStart",
							userId = 0,
							keys = { "eventId", "durationSeconds" },
							check = function(data)
								return data.eventId == "goldenCurrent" and data.durationSeconds == 604800
							end,
						},
						{
							call = function()
								return Telemetry.newEventRewardGranted(7, "goldenCurrent", "figureheadGildedTide")
							end,
							name = "EventRewardGranted",
							userId = 7,
							keys = { "eventId", "rewardItemId" },
							check = function(data)
								return data.eventId == "goldenCurrent" and data.rewardItemId == "figureheadGildedTide"
							end,
						},
						{
							call = function()
								return Telemetry.newRegionDropShipped(0, "regionX", 2)
							end,
							name = "RegionDropShipped",
							userId = 0,
							keys = { "regionId", "dropIndex" },
							check = function(data)
								return data.regionId == "regionX" and data.dropIndex == 2
							end,
						},
						{
							call = function()
								return Telemetry.newPlunderCollected(7, 33)
							end,
							name = "PlunderCollected",
							userId = 7,
							keys = { "doubloons" },
							check = function(data)
								return data.doubloons == 33
							end,
						},
						{
							call = function()
								return Telemetry.newPurchaseCompleted(7, "prod1", 199, "crate")
							end,
							name = "PurchaseCompleted",
							userId = 7,
							keys = { "productId", "priceRobux", "productType" },
							check = function(data)
								return data.productId == "prod1"
									and data.priceRobux == 199
									and data.productType == "crate"
							end,
						},
						{
							call = function()
								return Telemetry.newDailyQuestsGenerated(7, 4, { "q1", "q2", "q3" })
							end,
							name = "DailyQuestsGenerated",
							userId = 7,
							keys = { "boardDay", "questIds" },
							check = function(data)
								return data.boardDay == 4 and #data.questIds == 3 and data.questIds[1] == "q1"
							end,
						},
					}
				for _, case in cases do
					local env = case.call()
					expect(env.event).to.equal(Telemetry.EVENTS[case.name])
					expect(env.event).to.equal(case.name)
					expect(env.userId).to.equal(case.userId) -- the server-actor builders carry 0 (§12.3)
					expect(type(env.t)).to.equal("number")
					expect(env.t > 0).to.equal(true)
					expect(dataKeysEqual(env.data, case.keys)).to.equal(true)
					expect(case.check(env.data)).to.equal(true)
				end
			end
		)

		it("carries EventParticipated.utcDay only when the caller passes it (A-lane amendment)", function()
			local legacy = Telemetry.newEventParticipated(7, "fleetSurge")
			expect(dataKeysEqual(legacy.data, { "eventId" })).to.equal(true)
			expect(legacy.data.utcDay).never.to.be.ok()

			local amended = Telemetry.newEventParticipated(7, "fleetSurge", 20261)
			expect(dataKeysEqual(amended.data, { "eventId", "utcDay" })).to.equal(true)
			expect(amended.data.utcDay).to.equal(20261)
		end)

		it("keeps the closed catalog frozen at exactly the shipped 40 names (extensions fail here first)", function()
			expect(table.isfrozen(Telemetry.EVENTS)).to.equal(true)
			local count = 0
			for name in Telemetry.EVENTS do
				count += 1
				expect(Telemetry.EVENTS[name]).to.equal(name) -- name -> itself (DOUBLOON_SOURCES pattern)
			end
			expect(count).to.equal(40)
			expect(table.isfrozen(Telemetry.FUNNEL_EVENTS)).to.equal(true)
			for _, eventName in Telemetry.EVENTS do
				expect(type(eventName)).to.equal("string")
			end
		end)

		it("maps funnelStageOf across Joined..FirstSale (1..5) and returns nil for non-funnel names", function()
			expect(Telemetry.funnelStageOf("Joined")).to.equal(1)
			expect(Telemetry.funnelStageOf("BoardedBoat")).to.equal(2)
			expect(Telemetry.funnelStageOf("FirstIsland")).to.equal(3)
			expect(Telemetry.funnelStageOf("FirstTreasure")).to.equal(4)
			expect(Telemetry.funnelStageOf("FirstSale")).to.equal(5)
			-- Day2Return is retention, not a funnel stage.
			expect(Telemetry.funnelStageOf("Day2Return")).never.to.be.ok()
			expect(Telemetry.funnelStageOf("EventWindowStart")).never.to.be.ok()
		end)

		it("bounds the queue at 256 and drops the OLDEST envelope on overflow so fresh funnel data survives", function()
			Telemetry.flush()
			local beforeDropped = Telemetry.droppedCount()
			for i = 1, 257 do
				Telemetry.push(Telemetry.newJoined(i))
			end
			expect(Telemetry.pendingCount()).to.equal(256)
			expect(Telemetry.droppedCount() - beforeDropped).to.equal(1) -- exactly the 1st was evicted
			local batch = Telemetry.flush()
			expect(#batch).to.equal(256)
			expect(batch[1].userId).to.equal(2) -- the evicted oldest is index 1's envelope
			expect(batch[256].userId).to.equal(257)
			expect(Telemetry.pendingCount()).to.equal(0)
		end)

		it("flush drains the queue completely and droppedCount is cumulative, never reset by flush", function()
			Telemetry.flush()
			local beforeDropped = Telemetry.droppedCount()
			Telemetry.push(Telemetry.newJoined(9))
			local batch = Telemetry.flush()
			expect(#batch).to.equal(1)
			expect(Telemetry.pendingCount()).to.equal(0)
			expect(Telemetry.droppedCount()).to.equal(beforeDropped)
		end)
	end)

	--------------------------------------------------------------------------------
	-- AnalyticsService — transport gates & aggregation counters
	--------------------------------------------------------------------------------

	describe("AnalyticsService — privacy gates & aggregation counters", function()
		local harness: AnalyticsHarness

		beforeEach(function()
			harness = loadAnalyticsService(loadTelemetryShim())
		end)

		it(
			"forwards a whitelisted envelope to LogCustomEvent with the live player and flattened primitive fields",
			function()
				harness.push({ event = "BoardedBoat", userId = 4242, t = 1, data = { boatTier = 3 } } :: any)
				harness.drain()
				expect(#harness.logs).to.equal(1)
				local record = harness.logs[1]
				expect(record.kind).to.equal("custom")
				expect(record.eventName).to.equal("BoardedBoat")
				expect(record.player.UserId).to.equal(4242)
				expect(record.fields.boatTier).to.equal(3)
				expect(harness.getCounters().forwarded).to.equal(1)
			end
		)

		it(
			"joins array-of-id payloads deterministically and strips nested/empty fields, counting the strips",
			function()
				harness.push({
					event = "DailyQuestsGenerated",
					userId = 4242,
					t = 1,
					data = { boardDay = 4, questIds = { "q1", "q2", "q3" }, nested = { a = 1 }, empty = {} },
				})
				harness.drain()
				expect(#harness.logs).to.equal(1)
				local fields = harness.logs[1].fields
				expect(fields.questIds).to.equal("q1,q2,q3") -- deterministic join, still no user text
				expect(fields.nested).never.to.be.ok() -- nested dictionary stripped
				expect(fields.empty).never.to.be.ok() -- empty table stripped
				expect(fields.boardDay).to.equal(4)
				expect(harness.getCounters().strippedFields).to.equal(2)
			end
		)

		it(
			"rejects WHOLE envelopes carrying forbidden payload keys — exact names and *Text/*Name suffixes — never echoing them",
			function()
				-- rule 5 exact names
				harness.push({ event = "Joined", userId = 4242, t = 1, data = { name = "x" } })
				harness.push({ event = "Joined", userId = 4242, t = 1, data = { displayName = "x" } })
				harness.push({ event = "Joined", userId = 4242, t = 1, data = { message = "x" } })
				harness.push({ event = "Joined", userId = 4242, t = 1, data = { chat = "x" } })
				-- rule 5 suffix bans (case-insensitive)
				harness.push({ event = "Joined", userId = 4242, t = 1, data = { playerName = "x" } })
				harness.push({ event = "Joined", userId = 4242, t = 1, data = { displayText = "x" } })
				harness.drain()
				expect(#harness.logs).to.equal(0) -- six rejected rows, zero Log calls
				expect(harness.getCounters().rejectedPii).to.equal(6)
				-- negative control: "renamed" ends in "amed", not "name" — it must forward
				harness.push({ event = "Joined", userId = 4242, t = 1, data = { renamed = "safe-id" } })
				harness.drain()
				expect(#harness.logs).to.equal(1)
				expect(harness.logs[1].fields.renamed).to.equal("safe-id")
			end
		)

		it("drops envelopes whose event name is outside the closed Telemetry.EVENTS namespace", function()
			harness.push({ event = "NotACatalogEvent", userId = 4242, t = 1, data = {} })
			harness.push({ event = 42, userId = 4242, t = 1, data = {} })
			harness.drain()
			expect(#harness.logs).to.equal(0)
			expect(harness.getCounters().unknownEvent).to.equal(2)
		end)

		it(
			"accounts server-actor 0 in serverActorEvents and drops departed/malformed userId rows into unresolvable",
			function()
				harness.push({
					event = "EventWindowStart",
					userId = 0,
					t = 1,
					data = { eventId = "goldenCurrent", durationSeconds = 604800 },
				}) -- server actor
				harness.push({ event = "Joined", userId = 999999, t = 1, data = {} }) -- not in the roster (departed/never joined)
				harness.push({ event = "Joined", userId = "4242", t = 1, data = {} }) -- malformed, never throws
				harness.drain()
				expect(#harness.logs).to.equal(0)
				expect(harness.getCounters().serverActorEvents).to.equal(1)
				expect(harness.getCounters().unresolvable).to.equal(2)
			end
		)

		it("counts backend Log* failures in failed and keeps the transport alive for later rows", function()
			harness.backend.throwNext = true
			harness.push({ event = "Joined", userId = 4242, t = 1, data = {} })
			harness.drain()
			expect(#harness.logs).to.equal(1) -- the Log call WAS reached (it errored inside)
			expect(harness.getCounters().failed).to.equal(1)
			expect(harness.getCounters().forwarded).to.equal(0)
			harness.backend.throwNext = false
			harness.push({ event = "Joined", userId = 4242, t = 1, data = {} })
			harness.drain()
			expect(harness.getCounters().forwarded).to.equal(1)
		end)

		it(
			"logs PurchaseCompleted as BOTH a custom event and an economy event carrying priceRobux (§13.1 ARPDAU)",
			function()
				harness.push({
					event = "PurchaseCompleted",
					userId = 4242,
					t = 1,
					data = { productId = "prod9", priceRobux = 199, productType = "crate" },
				})
				harness.drain()
				expect(#harness.logs).to.equal(2)
				local custom, economy
				for _, record in harness.logs do
					if record.kind == "custom" then
						custom = record
					elseif record.kind == "economy" then
						economy = record
					end
				end
				expect(custom ~= nil).to.equal(true)
				expect(economy ~= nil).to.equal(true)
				expect(economy.currencyType).to.equal("Robux")
				expect(economy.amount).to.equal(199)
				expect(economy.endingBalance).to.equal(0) -- no Robux balance exists (§8.5)
				expect(economy.transactionType).to.equal("IAP")
				expect(economy.itemSku).to.equal("prod9")
				expect(economy.customFields.productType).to.equal("crate")
				-- a malformed price skips ONLY the economy log (the custom event still forwarded)
				harness.push({
					event = "PurchaseCompleted",
					userId = 4242,
					t = 1,
					data = { productId = "prod9", priceRobux = "199", productType = "crate" },
				})
				harness.drain()
				local economyCount = 0
				for _, record in harness.logs do
					if record.kind == "economy" then
						economyCount += 1
					end
				end
				expect(economyCount).to.equal(1) -- still exactly the first one
			end
		)

		it("getCounters returns a snapshot copy — mutating it cannot corrupt the live aggregation state", function()
			harness.push({ event = "Joined", userId = 4242, t = 1, data = {} })
			harness.drain()
			local snapshot = harness.getCounters()
			expect(snapshot.forwarded).to.equal(1)
			snapshot.forwarded = 99999
			expect(harness.getCounters().forwarded).to.equal(1)
		end)

		it("drainNow empties the Telemetry queue atomically (no double-send on concurrent drains)", function()
			harness.push({ event = "Joined", userId = 4242, t = 1, data = {} })
			harness.push({ event = "BoardedBoat", userId = 4242, t = 1, data = { boatTier = 1 } })
			harness.drain()
			expect(#harness.logs).to.equal(2)
			-- a second drain over the emptied queue forwards nothing extra
			harness.drain()
			expect(#harness.logs).to.equal(2)
		end)
	end)

	--------------------------------------------------------------------------------
	-- LiveOpsService — window state & modifier seam
	--------------------------------------------------------------------------------

	describe("LiveOpsService — window state & modifier seam", function()
		it(
			"serves the window's event id/name on the exact 7-day grid with REAL remaining seconds mid-window",
			function()
				local _, windowStart = windowFor("doubloonFestival")
				local now = windowStart + 3 * 86400 -- 3 days INTO the window
				local clock = { now = now }
				local harness = loadLiveOpsService(clock, { clk = 0 })
				local state = harness.module.getWindowState()
				expect(state.eventId).to.equal("doubloonFestival")
				expect(state.eventName).to.equal("Doubloon Festival")
				expect(state.windowStart).to.equal(windowStart)
				expect(state.windowEnd).to.equal(windowStart + WEEK_SECONDS)
				expect(state.remainingSeconds).to.equal(WEEK_SECONDS - 3 * 86400)
				local probe = os.date("!*t", state.windowStart) :: any
				expect(probe.wday).to.equal(ANCHOR_WDAY_LUA)
				expect(probe.hour).to.equal(ROTATION.rotationHourUtc)
			end
		)

		it(
			"getModifier serves the active event's multiplier and additive offset; absent kinds default 1 / 0",
			function()
				-- Kraken Season: krakenChanceMultiplier ×1.5 + krakenLootTierBump +1
				local _, krakenStart = windowFor("krakenSeason")
				local kraken = loadLiveOpsService({ now = krakenStart + 3600 }, { clk = 0 })
				expect(kraken.module.getModifier("krakenChanceMultiplier")).to.equal(1.5)
				expect(kraken.module.getModifier("krakenLootTierBump")).to.equal(1) -- additive kind, present
				expect(kraken.module.getModifier("saleMultiplier")).to.equal(1) -- absent multiplier kind -> identity
				expect(kraken.module.getModifier("pirateLootMultiplier")).to.equal(1)
				-- Petal Regatta is dressing-only: EVERY multiplier defaults to 1 and the additive offset to 0
				local _, petalStart = windowFor("petalRegatta")
				local petal = loadLiveOpsService({ now = petalStart + 3600 }, { clk = 0 })
				expect(petal.module.getModifier("saleMultiplier")).to.equal(1)
				expect(petal.module.getModifier("krakenChanceMultiplier")).to.equal(1)
				expect(petal.module.getModifier("krakenLootTierBump")).to.equal(0) -- absent additive kind -> 0, NOT 1
				expect(petal.module.getModifier("pirateChanceMultiplier")).to.equal(1)
				expect(petal.module.getModifier("pirateLootMultiplier")).to.equal(1)
			end
		)

		it("getActiveEvent returns the frozen LAUNCH_EVENTS def for the served window (id repeats its key)", function()
			local n, start = windowFor("goldenCurrent")
			local harness = loadLiveOpsService({ now = start + 7200 }, { clk = 0 })
			local def = harness.module.getActiveEvent()
			expect(def.id).to.equal("goldenCurrent")
			expect(def).to.equal(LiveOpsConfig.LAUNCH_EVENTS[(((n - 1) % #LiveOpsConfig.LAUNCH_EVENTS) + 1)])
		end)

		it(
			"toggles the active event's tagged dressing ON (authored state) and every other launch event's OFF; late-added props adopt the current state",
			function()
				local _, start = windowFor("krakenSeason")
				local harness = loadLiveOpsService({ now = start + 3600 }, { clk = 0 })

				-- active event's prop: first sight captures the authored pose, then restores it
				local activePart = roblox.Instance.new("Part")
				activePart.Transparency = 0.5
				activePart.CanCollide = true
				activePart.CanQuery = true
				activePart.CanTouch = true
				harness.addTag(activePart, "EventKrakenSeason")
				expect(activePart.Transparency).to.equal(0.5)
				expect(activePart.CanCollide).to.equal(true)
				expect(activePart.CanQuery).to.equal(true)
				expect(activePart.CanTouch).to.equal(true)

				-- a non-active event's prop: hidden (visibility flip, never destroyed)
				local hiddenPart = roblox.Instance.new("Part")
				hiddenPart.Transparency = 0.25
				hiddenPart.CanCollide = true
				hiddenPart.CanQuery = true
				hiddenPart.CanTouch = true
				harness.addTag(hiddenPart, "EventDoubloonFestival")
				expect(hiddenPart.Transparency).to.equal(1)
				expect(hiddenPart.CanCollide).to.equal(false)
				expect(hiddenPart.CanQuery).to.equal(false)
				expect(hiddenPart.CanTouch).to.equal(false)

				-- emitter-style dressing toggles Enabled instead of Transparency
				local hiddenEmitter = roblox.Instance.new("ParticleEmitter")
				hiddenEmitter.Enabled = true
				harness.addTag(hiddenEmitter, "EventDoubloonFestival")
				expect(hiddenEmitter.Enabled).to.equal(false)

				-- the active event's emitter keeps its authored Enabled
				local activeEmitter = roblox.Instance.new("ParticleEmitter")
				activeEmitter.Enabled = true
				harness.addTag(activeEmitter, "EventKrakenSeason")
				expect(activeEmitter.Enabled).to.equal(true)
			end
		)
	end)

	--------------------------------------------------------------------------------
	-- LiveOpsService — participation bookkeeping & reward grant
	--------------------------------------------------------------------------------

	describe("LiveOpsService — participation & reward grant", function()
		it(
			"fails silent for a non-Player argument and for an unloaded profile (never marks, never telemetry)",
			function()
				local _, start = windowFor("goldenCurrent")
				local harness = loadLiveOpsService({ now = start + 3600 }, { clk = 0 })
				local notAPlayer = { UserId = 1 }
				harness.module.notifyQualifyingAction(notAPlayer :: any) -- must not throw
				expect(#harness.telemetry.flush()).to.equal(0)
				harness.profileBox.value = nil
				local player = roblox.Instance.new("Player")
				player.UserId = 777
				harness.module.notifyQualifyingAction(player :: any) -- profile unloaded: silent
				expect(#harness.telemetry.flush()).to.equal(0)
				local markerCount = 0
				harness.profileBox.value = { questFlags = {}, ownedCosmetics = {} }
				harness.module.notifyQualifyingAction(player :: any)
				for _ in harness.profileBox.value.questFlags do
					markerCount += 1
				end
				expect(markerCount).to.equal(1) -- the loaded-profile path still marks
			end
		)

		it(
			"marks ONE EventDay_ marker per UTC day and fires EventParticipated with utcDay exactly once per day",
			function()
				local _, start = windowFor("goldenCurrent")
				local day0 = math.floor((start + 3600) / 86400)
				local clock = { now = start + 3600 } -- first action, 01:00 UTC of the window's first day
				local harness = loadLiveOpsService(clock, { clk = 0 })
				local player = roblox.Instance.new("Player")
				player.UserId = 777
				harness.profileBox.value = { questFlags = {}, ownedCosmetics = {} }

				harness.module.notifyQualifyingAction(player :: any)
				local batch = harness.telemetry.flush()
				expect(#batch).to.equal(1)
				expect(batch[1].event).to.equal("EventParticipated")
				expect(batch[1].data.eventId).to.equal("goldenCurrent")
				expect(batch[1].data.utcDay).to.equal(day0)

				-- same UTC day repeat: deduped by the day marker, no second payload
				harness.module.notifyQualifyingAction(player :: any)
				expect(#harness.telemetry.flush()).to.equal(0)

				-- next UTC day: one new marker, one new EventParticipated carrying day+1
				clock.now += 23 * 3600
				harness.module.notifyQualifyingAction(player :: any)
				batch = harness.telemetry.flush()
				expect(#batch).to.equal(1)
				expect(batch[1].data.utcDay).to.equal(day0 + 1)
			end
		)

		it(
			"grants the per-event override cosmetic exactly at the 3rd DISTINCT day — a real ownedCosmetics entry, never re-granted",
			function()
				local _, start = windowFor("goldenCurrent")
				local clock = { now = start + 3600 }
				local harness = loadLiveOpsService(clock, { clk = 0 })
				local player = roblox.Instance.new("Player")
				player.UserId = 777
				harness.profileBox.value = { questFlags = {}, ownedCosmetics = {} }

				-- day 1 and day 2: participation only, no reward (explicit 01:00 UTC clocks, distinct days)
				harness.module.notifyQualifyingAction(player :: any)
				harness.telemetry.flush()
				clock.now = start + 1 * 86400 + 3600
				harness.module.notifyQualifyingAction(player :: any)
				harness.telemetry.flush()
				expect(#harness.profileBox.value.ownedCosmetics).to.equal(0)

				-- day 3: EventRewardGranted + the §12.4 ownedCosmetics entry + the idempotency marker + fireSync
				clock.now = start + 2 * 86400 + 3600
				harness.module.notifyQualifyingAction(player :: any)
				local batch = harness.telemetry.flush()
				local granted = nil
				for _, env in batch do
					if env.event == "EventRewardGranted" then
						granted = env
					end
				end
				expect(granted ~= nil).to.equal(true)
				expect(granted.data.eventId).to.equal("goldenCurrent")
				expect(granted.data.rewardItemId).to.equal("figureheadGildedTide")
				expect(#harness.profileBox.value.ownedCosmetics).to.equal(1)
				expect(harness.profileBox.value.ownedCosmetics[1].itemId).to.equal("figureheadGildedTide")
				expect(harness.profileBox.value.questFlags["EventCosmetic_figureheadGildedTide"]).to.equal(true)
				expect(#harness.syncLog).to.equal(1) -- the grant rides a fireSync

				-- day 4+: the ownership guard makes the grant idempotent forever
				clock.now = start + 3 * 86400 + 3600
				harness.module.notifyQualifyingAction(player :: any)
				batch = harness.telemetry.flush()
				for _, env in batch do
					expect(env.event).never.to.equal("EventRewardGranted")
				end
				expect(#harness.profileBox.value.ownedCosmetics).to.equal(1) -- ONE array entry, no duplicate
			end
		)

		it(
			"grants the GLOBAL default reward (RegattaFlag) as the marker-only shape for a non-override event",
			function()
				local _, start = windowFor("petalRegatta")
				local clock = { now = start + 3600 }
				local harness = loadLiveOpsService(clock, { clk = 0 })
				local player = roblox.Instance.new("Player")
				player.UserId = 777
				harness.profileBox.value = { questFlags = {}, ownedCosmetics = {} }
				for day = 0, 2 do -- 01:00 UTC of three DISTINCT days (explicit clock, no wall math)
					clock.now = start + day * 86400 + 3600
					harness.module.notifyQualifyingAction(player :: any)
					harness.telemetry.flush()
				end
				-- the 3rd notify's countWindowDays hit 3 distinct days: the grant fired there
				expect(harness.profileBox.value.questFlags["EventCosmetic_RegattaFlag"]).to.equal(true)
				expect(#harness.profileBox.value.ownedCosmetics).to.equal(0) -- RegattaFlag is NOT a catalog SKU: marker-only
			end
		)

		it(
			"sweeps earlier windows' EventDay_ markers on the player's next qualifying action, keeping the reward marker",
			function()
				local _, start = windowFor("goldenCurrent")
				local clock = { now = start + 3600 }
				local harness = loadLiveOpsService(clock, { clk = 0 })
				local player = roblox.Instance.new("Player")
				player.UserId = 777
				harness.profileBox.value = { questFlags = {}, ownedCosmetics = {} }
				for day = 0, 2 do -- 3 distinct days -> the goldenCurrent override reward granted
					clock.now = start + day * 86400 + 3600
					harness.module.notifyQualifyingAction(player :: any)
					harness.telemetry.flush()
				end
				-- jump PAST the window boundary into the next rotation window
				clock.now = start + WEEK_SECONDS + 3600
				harness.module.notifyQualifyingAction(player :: any)
				harness.telemetry.flush()
				local dayMarkers: { string } = {}
				for key in harness.profileBox.value.questFlags do
					if string.sub(key, 1, #"EventDay_") == "EventDay_" then
						table.insert(dayMarkers, key)
					end
				end
				expect(#dayMarkers).to.equal(1) -- ONLY the new window's marker survives
				expect(harness.profileBox.value.questFlags["EventCosmetic_figureheadGildedTide"]).to.equal(true) -- reward marker kept
			end
		)

		it(
			"validates shipRegionDrop server-side: malformed drops emit nothing, a valid drop fires RegionDropShipped + the banner",
			function()
				local _, start = windowFor("doubloonFestival")
				local harness = loadLiveOpsService({ now = start + 3600 }, { clk = 0 })
				harness.module.shipRegionDrop("", 1) -- empty regionId
				harness.module.shipRegionDrop(nil :: any, 1)
				harness.module.shipRegionDrop("regionX", 0) -- dropIndex < 1
				harness.module.shipRegionDrop("regionX", 1.5) -- non-integer ordinal
				harness.module.shipRegionDrop("regionX", "1" :: any) -- wrong type
				expect(#harness.telemetry.flush()).to.equal(0)
				-- bannerLog carries ONLY the boot banner (publishWindowStart) — no drop banner for malformed drops
				expect(#harness.bannerLog).to.equal(1)
				expect(harness.bannerLog[1]).to.equal("Doubloon Festival is live!")

				harness.module.shipRegionDrop("regionX", 2)
				local batch = harness.telemetry.flush()
				expect(#batch).to.equal(1)
				expect(batch[1].event).to.equal("RegionDropShipped")
				expect(batch[1].data.regionId).to.equal("regionX")
				expect(batch[1].data.dropIndex).to.equal(2)
				expect(batch[1].userId).to.equal(0) -- the server actor envelope (§12.3)
				expect(#harness.bannerLog).to.equal(2) -- boot banner + the drop banner
				expect(harness.bannerLog[2]).to.equal("New waters discovered: regionX!")
			end
		)

		it(
			"replies to an UNTHROTTLED EventStateRequest with the full server window table and drops throttled firings",
			function()
				local _, start = windowFor("fleetSurge")
				local clk = { clk = 100 }
				local harness = loadLiveOpsService({ now = start + 3600 }, clk)
				local player = roblox.Instance.new("Player")
				player.UserId = 42
				expect(harness.stateHandler.fn ~= nil).to.equal(true) -- the remote handler connected at boot

				harness.stateHandler.fn(player) -- served
				expect(#harness.stateReplies).to.equal(1)
				local reply = harness.stateReplies[1].state
				expect(reply.eventId).to.equal("fleetSurge")
				expect(reply.eventName).to.equal("Fleet Surge")
				expect(reply.windowStart).to.equal(start)
				expect(reply.windowEnd).to.equal(start + WEEK_SECONDS)
				expect(reply.remainingSeconds).to.equal(WEEK_SECONDS - 3600)

				harness.stateHandler.fn(player) -- same instant: inside the cooldown, NO reply
				expect(#harness.stateReplies).to.equal(1)

				clk.clk += 2 -- past STATE_REQUEST_MIN_INTERVAL: served again
				harness.stateHandler.fn(player)
				expect(#harness.stateReplies).to.equal(2)
			end
		)
	end)
end
