-- MonetizationWeeklyCaps spec (Phase 1 PC2, deliverable 3: receipt/cap test
-- coverage).
--
-- Pins the §8.3.2 weekly-cap clock and reconcile (MonetizationService's pure
-- core — WEEK_CAP_ANCHOR / weekCapMarker / reconcileWeeklyCapsInProfile,
-- exported for tests this package), the §8.2/§9.2 weekly-cap gates, the C1
-- fix #4 isWriteSuspended adoption gate in processReceipt, and ReceiptLedger's
-- documented NO-dedupe append semantics.
--
-- The ANCHOR under test is the anchor THE CODE ACTUALLY USES: the tests
-- derive every boundary instant from MonetizationService.WEEK_CAP_ANCHOR —
-- the very constants reconcileWeeklyCapsInProfile consumes, derived from
-- LiveOpsConfig.EVENT_ROTATION (the frozen config, passed nowhere else) —
-- so the suite and the production clock cannot disagree.
--
-- MonetizationService is a SERVER service: it binds game services at require
-- time (MarketplaceService/Players/ReplicatedStorage/TextService) and self-
-- boots, so it cannot be required directly under Lune. Same posture as
-- run.luau's loadProfileSanitize stub: the module is compiled here with
-- loadstring into an environment that stubs exactly what it touches at
-- require time. The PRODUCTION module is never reshaped for this — the stubs
-- make the spec exercise the real exported code against the real
-- LiveOpsConfig / ProductCatalog / ReceiptLedger and the real Telemetry
-- (arriving via TestShared, loaded by run.luau with its own script stub).

local ProductCatalog = require("../shared/ProductCatalog")
local ReceiptLedger = require("../shared/ReceiptLedger")
local LiveOpsConfig = require("../shared/LiveOpsConfig")
local roblox = require("@lune/roblox")

local ROTATION = LiveOpsConfig.EVENT_ROTATION

--------------------------------------------------------------------------------
-- MonetizationService loader (loadstring + stubbed require-time globals)
--------------------------------------------------------------------------------

local function makeSignal()
	return {
		Connect = function(_self, _fn)
			return { Disconnect = function() end }
		end,
	}
end

local function loadMonetizationService(telemetry)
	-- Mutable controls the tests flip per case: the fake ProfileService's
	-- getProfile/isWriteSuspended answers and the fake Player the fake
	-- Players service hands back for receipt lookups.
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

	-- The require targets, as sentinels handed out by the stubbed instance
	-- tree; the require stub maps each back to the real (pure, Lune-loadable)
	-- module. Telemetry is the REAL module run.luau loaded through its own
	-- script stub. Telemetry/Types is consumed only in type positions (erased
	-- at runtime), so an empty table stands in for it.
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
			error("fakeTelemetry (Lune stub): unexpected WaitForChild " .. tostring(name))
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
			error("fakeShared (Lune stub): unexpected WaitForChild " .. tostring(name))
		end,
	}
	local fakeServerFolder = {
		WaitForChild = function(_self, name)
			if name == "ProfileService" then
				return sentinelProfileService
			end
			error("fakeServer (Lune stub): unexpected WaitForChild " .. tostring(name))
		end,
	}
	local fakeReplicatedStorage = {
		WaitForChild = function(_self, name)
			if name == "Shared" then
				return fakeSharedFolder
			end
			error("fakeReplicatedStorage (Lune stub): unexpected WaitForChild " .. tostring(name))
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
			error("fakeGame (Lune stub): unexpected service " .. tostring(serviceName))
		end,
	}

	local RandomMock = {}
	RandomMock.__index = RandomMock
	function RandomMock.new(seed)
		return setmetatable({ _seed = seed or 0 }, RandomMock)
	end
	function RandomMock:NextNumber(min, max)
		local low = min or 0
		local high = max or 1
		return low + math.random() * (high - low)
	end
	function RandomMock:NextInteger(min, max)
		return math.random(min, max)
	end

	local requireMap = {
		[sentinelLiveOpsConfig] = LiveOpsConfig,
		[sentinelProductCatalog] = ProductCatalog,
		[sentinelProfileData] = require("../shared/ProfileData"),
		[sentinelReceiptLedger] = ReceiptLedger,
		[sentinelTelemetry] = telemetry,
		[sentinelTypes] = {},
		[sentinelProfileService] = fakeProfileService,
	}

	local fs = require("@lune/fs")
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
				error("MonetizationService (Lune stub): unexpected require target " .. tostring(target))
			end,
			Enum = roblox.Enum,
			Random = RandomMock,
			task = { spawn = function() end, wait = function() end },
		}, { __index = getfenv(chunk) })
	)
	local monetization = chunk()

	return {
		MonetizationService = monetization,
		MarketplaceService = fakeMarketplaceService,
		control = control,
	}
end

-- TestShared (run.luau's extraEnvironment table) is injected into the spec's
-- ROOT callback environment only, so the loader runs inside `return function()`
-- below — the module-scope helpers close over these locals, assigned before
-- any describe/it registers or runs.
local loaded: any
local MonetizationService: any
local ANCHOR: any

--------------------------------------------------------------------------------
-- Test helpers over the anchor the code actually uses
--------------------------------------------------------------------------------

local function boundaryAfter(weekIndex: number): number
	return ANCHOR.week0 + (weekIndex + 1) * ANCHOR.weekSeconds
end

-- A profile whose counters belong to `weekIndex` (the epoch marker is set,
-- so a reconcile inside that week is a no-op) plus any extra questFlags.
local function makeProfile(weekIndex: number, boosters: number, crates: number, extraFlags): any
	local flags = {}
	flags[MonetizationService.weekCapMarker(ANCHOR.week0 + weekIndex * ANCHOR.weekSeconds)] = true
	if extraFlags ~= nil then
		for key, value in extraFlags do
			flags[key] = value
		end
	end
	return {
		boostersThisWeek = boosters,
		cratesThisWeek = crates,
		questFlags = flags,
	}
end

local function countKeys(flags): number
	local count = 0
	for _ in flags do
		count += 1
	end
	return count
end

return function()
	loaded = loadMonetizationService(TestShared.Telemetry)
	MonetizationService = loaded.MonetizationService
	ANCHOR = MonetizationService.WEEK_CAP_ANCHOR

	--------------------------------------------------------------------------------
	-- The §8.3.2 anchor (MonetizationService.WEEK_CAP_ANCHOR)
	--------------------------------------------------------------------------------

	describe("MonetizationService.WEEK_CAP_ANCHOR — the §8.3.2 Friday 00:00 UTC clock", function()
		it("converts the config's 1=Sunday weekday into Lua wday (the +1 correction)", function()
			expect(ROTATION.rotationWeekdayUtc).to.equal(5)
			expect(ANCHOR.wdayLua).to.equal(6)
		end)

		it("lands exactly on the configured weekday and hour in UTC (the boot self-check's pin)", function()
			local probe = os.date("!*t", ANCHOR.week0)
			expect(probe.wday).to.equal(ANCHOR.wdayLua)
			expect(probe.wday).to.equal(6) -- FRIDAY, not Thursday (5 in Lua wday)
			expect(probe.hour).to.equal(ROTATION.rotationHourUtc)
			expect(probe.hour).to.equal(0)
		end)

		it("anchors week 0 at the first Friday 00:00 UTC instant (1970-01-02, unix 86400)", function()
			expect(ANCHOR.week0).to.equal(86400)
		end)

		it("uses the config's window length as the week length", function()
			expect(ANCHOR.weekSeconds).to.equal(ROTATION.windowLengthDays * 86400)
			expect(ANCHOR.weekSeconds).to.equal(604800)
		end)
	end)

	--------------------------------------------------------------------------------
	-- The reconcile: the Friday 00:00 UTC boundary
	--------------------------------------------------------------------------------

	describe("reconcileWeeklyCapsInProfile — the Friday 00:00 UTC boundary", function()
		it("does NOT reset the counters one second before the boundary (out-of-window timestamp)", function()
			local weekIndex = 100
			local boundary = boundaryAfter(weekIndex)
			local profile = makeProfile(weekIndex, 3, 3)
			MonetizationService.reconcileWeeklyCapsInProfile(profile, boundary - 1)
			expect(profile.boostersThisWeek).to.equal(3)
			expect(profile.cratesThisWeek).to.equal(3)
		end)

		it("does NOT reset mid-window — every same-week timestamp is a no-op", function()
			local weekIndex = 200
			local weekStart = ANCHOR.week0 + weekIndex * ANCHOR.weekSeconds
			local profile = makeProfile(weekIndex, 2, 1)
			MonetizationService.reconcileWeeklyCapsInProfile(profile, weekStart + 60)
			MonetizationService.reconcileWeeklyCapsInProfile(profile, weekStart + ANCHOR.weekSeconds - 1)
			expect(profile.boostersThisWeek).to.equal(2)
			expect(profile.cratesThisWeek).to.equal(1)
			-- still the same single epoch marker
			expect(countKeys(profile.questFlags)).to.equal(1)
		end)

		it("resets BOTH counters to 0 exactly AT the boundary (Friday 00:00 UTC)", function()
			local weekIndex = 100
			local boundary = boundaryAfter(weekIndex)
			-- The boundary instant IS the configured anchor weekday and hour.
			local probe = os.date("!*t", boundary)
			expect(probe.wday).to.equal(ANCHOR.wdayLua)
			expect(probe.hour).to.equal(0)

			local profile = makeProfile(weekIndex, 3, 3)
			MonetizationService.reconcileWeeklyCapsInProfile(profile, boundary)
			expect(profile.boostersThisWeek).to.equal(0)
			expect(profile.cratesThisWeek).to.equal(0)
		end)

		it("stamps the new week's epoch marker and sweeps every older one, keeping non-cap questFlags", function()
			local weekIndex = 100
			local boundary = boundaryAfter(weekIndex)
			local oldMarker = MonetizationService.weekCapMarker(ANCHOR.week0 + weekIndex * ANCHOR.weekSeconds)
			local olderMarker = MonetizationService.weekCapMarker(ANCHOR.week0 + (weekIndex - 1) * ANCHOR.weekSeconds)
			local profile = makeProfile(weekIndex, 1, 1, {
				[olderMarker] = true, -- a swept leftover from two weeks back
				MonPerk_extraStorage = true, -- a lifetime perk marker — NOT a cap marker
				EventDay_3 = true, -- a LiveOps day marker — NOT a cap marker
			})
			MonetizationService.reconcileWeeklyCapsInProfile(profile, boundary)
			expect(profile.questFlags[MonetizationService.weekCapMarker(boundary)]).to.equal(true)
			expect(profile.questFlags[oldMarker]).never.to.be.ok()
			expect(profile.questFlags[olderMarker]).never.to.be.ok()
			expect(profile.questFlags.MonPerk_extraStorage).to.equal(true)
			expect(profile.questFlags.EventDay_3).to.equal(true)
			-- exactly: the new epoch marker + the two non-cap keys
			expect(countKeys(profile.questFlags)).to.equal(3)
		end)

		it(
			"resets a PAST-CAP counter to 0 at the boundary — the honest out-of-band count never carries over",
			function()
				-- CAPS AND PAID RECEIPTS (MonetizationService header): an
				-- out-of-band receipt is HONORED and counted honestly past 3; the
				-- reconcile's job is the week boundary, and at the boundary the
				-- inflated counter goes to 0 like any other.
				local weekIndex = 100
				local boundary = boundaryAfter(weekIndex)
				local profile = makeProfile(weekIndex, 7, 5)
				MonetizationService.reconcileWeeklyCapsInProfile(profile, boundary)
				expect(profile.boostersThisWeek).to.equal(0)
				expect(profile.cratesThisWeek).to.equal(0)
			end
		)

		it("is idempotent within the same week (a second reconcile changes nothing)", function()
			local weekIndex = 300
			local weekStart = ANCHOR.week0 + weekIndex * ANCHOR.weekSeconds
			local profile = makeProfile(weekIndex, 1, 2)
			MonetizationService.reconcileWeeklyCapsInProfile(profile, weekStart + 5)
			MonetizationService.reconcileWeeklyCapsInProfile(profile, weekStart + 5)
			expect(profile.boostersThisWeek).to.equal(1)
			expect(profile.cratesThisWeek).to.equal(2)
			expect(countKeys(profile.questFlags)).to.equal(1)
		end)
	end)

	--------------------------------------------------------------------------------
	-- The 3/week caps (§8.2/§8.3.5, §9.2) through the exported gates
	--------------------------------------------------------------------------------

	describe("the weekly counters vs the 3/week caps (§8.2/§8.3.5, §9.2)", function()
		it("the frozen caps are 3/week for BOTH boosters and crates", function()
			expect(ProductCatalog.BOOSTER_FINE_PRINT.maxPerWeek).to.equal(3)
			expect(ProductCatalog.CRATE.caps.maxPerWeek).to.equal(3)
		end)

		it("validateBoosterPurchase admits below the cap and refuses AT the cap", function()
			-- The marker stamp MUST track the live clock: validateBoosterPurchase
			-- reconciles against os.time() (the REAL current week), so a marker
			-- stamped at a fixed epoch week is always a past week — the gate's
			-- reconcile resets the counter to 0 before the "< cap" check runs
			-- and the below-cap branch never evaluates a nonzero count (the
			-- admission assertion passes vacuously). Derive the current week
			-- index exactly as the production core's weekIndexAt does:
			-- math.floor((now - ANCHOR.week0) / ANCHOR.weekSeconds).
			local now = os.time()
			local currentWeekIndex = math.floor((now - ANCHOR.week0) / ANCHOR.weekSeconds)
			local profile = makeProfile(currentWeekIndex, 2, 0)
			loaded.control.profile = profile
			expect(MonetizationService.validateBoosterPurchase(loaded.control.player, "doubloonBooster")).to.equal(true)
			-- the reconcile was a no-op (same-week marker): the gate saw the
			-- nonzero count 2, not a reset 0
			expect(profile.boostersThisWeek).to.equal(2)
			profile.boostersThisWeek = 3
			expect(MonetizationService.validateBoosterPurchase(loaded.control.player, "doubloonBooster")).to.equal(
				false
			)
		end)

		it("a week rollover re-opens the booster cap gate (reset ⇒ gate true again)", function()
			-- A counter of 3 with NO current-week epoch marker is exactly the
			-- stored state a fresh week starts from: the gate's reconcile must
			-- reset the counter and re-open the gate.
			local profile = {
				boostersThisWeek = 3,
				cratesThisWeek = 0,
				questFlags = { MonPerk_extraStorage = true },
			}
			loaded.control.profile = profile
			expect(MonetizationService.validateBoosterPurchase(loaded.control.player, "doubloonBooster")).to.equal(true)
			expect(profile.boostersThisWeek).to.equal(0)
			expect(profile.questFlags[MonetizationService.weekCapMarker(os.time())]).to.equal(true)
		end)

		it(
			"the crate gate stays closed at launch (§17 Q2 surfacedAtLaunch = false) regardless of the counter",
			function()
				expect(ProductCatalog.CRATE.surfacedAtLaunch).to.equal(false)
				loaded.control.profile = makeProfile(400, 0, 0)
				expect(MonetizationService.validateRollCrateRequest(loaded.control.player, ProductCatalog.CRATE.id)).to.equal(
					false
				)
			end
		)

		it("rejects an unknown crateId at the gate (§12.5 col 1)", function()
			loaded.control.profile = makeProfile(400, 0, 0)
			expect(MonetizationService.validateRollCrateRequest(loaded.control.player, "notACrate")).to.equal(false)
			expect(MonetizationService.validateCrateId(ProductCatalog.CRATE.id)).to.equal(true)
			expect(MonetizationService.validateCrateId(12345)).to.equal(false)
		end)
	end)

	--------------------------------------------------------------------------------
	-- processReceipt: the isWriteSuspended adoption gate (C1 fix #4, money
	-- paths) — driven through the MarketplaceService.ProcessReceipt binding
	-- the module installs at require time.
	--------------------------------------------------------------------------------

	describe("processReceipt — the isWriteSuspended gate (C1 fix #4 adoption, money paths)", function()
		it("returns NotProcessedYet while writes are suspended and mutates NOTHING", function()
			local profile = makeProfile(400, 2, 1)
			profile.receiptLedger = {}
			loaded.control.profile = profile
			loaded.control.writeSuspended = true

			local decision = loaded.MarketplaceService.ProcessReceipt({
				PlayerId = loaded.control.player.UserId,
				ProductId = 999999,
				ReceiptId = "receipt-suspended",
			})
			expect(decision).to.equal(roblox.Enum.ProductPurchaseDecision.NotProcessedYet)
			-- no counter, marker, or ledger write — the gate runs before ANY
			-- profile mutation
			expect(profile.boostersThisWeek).to.equal(2)
			expect(profile.cratesThisWeek).to.equal(1)
			expect(#profile.receiptLedger).to.equal(0)
			expect(countKeys(profile.questFlags)).to.equal(1)

			loaded.control.writeSuspended = false
		end)

		it(
			"defers a receipt for an unregistered productId once writes resume — NotProcessedYet, no grant, no ledger append (R-3)",
			function()
				-- PRODUCT_ID_MAP is EMPTY AT SHIP (ids cannot exist before
				-- registration). R-3 (2026-11-13): an unknown-product receipt is
				-- DEFERRED (NotProcessedYet), never cleared — the pre-R-3
				-- warn-and-clear acked charged money with nothing granted and
				-- no retry path (issue #5). Pinned here as the counter-neutral,
				-- ledger-neutral deferral the cap tests rely on.
				expect(next(MonetizationService.PRODUCT_ID_MAP)).never.to.be.ok()
				local profile = makeProfile(400, 2, 1)
				profile.receiptLedger = {}
				loaded.control.profile = profile
				loaded.control.writeSuspended = false

				local decision = loaded.MarketplaceService.ProcessReceipt({
					PlayerId = loaded.control.player.UserId,
					ProductId = 999999,
					ReceiptId = "receipt-unregistered",
				})
				expect(decision).to.equal(roblox.Enum.ProductPurchaseDecision.NotProcessedYet)
				-- R-3 order: the reconcile now runs BEFORE the decision core
				-- (the cap gate must read post-reconcile counters), and this
				-- profile carries a stale week-400 marker — so the Friday
				-- reconcile legitimately reset the counters to 0. The pin is
				-- that the DEFERRAL itself touched nothing further: no grant
				-- increment, no ledger append.
				expect(profile.boostersThisWeek).to.equal(0)
				expect(profile.cratesThisWeek).to.equal(0)
				expect(#profile.receiptLedger).to.equal(0)
			end
		)
	end)

	--------------------------------------------------------------------------------
	-- ReceiptLedger: the documented NO-dedupe append semantics
	--------------------------------------------------------------------------------

	describe("ReceiptLedger.append — documented NO-dedupe semantics", function()
		it("keeps a duplicate receipt id as two separate ledger entries", function()
			local ledger = {}
			ReceiptLedger.append(ledger, "receipt-dup", 8)
			ReceiptLedger.append(ledger, "receipt-dup", 8)
			expect(#ledger).to.equal(2)
			expect(ledger[1]).to.equal("receipt-dup")
			expect(ledger[2]).to.equal("receipt-dup")
			expect(ReceiptLedger.contains(ledger, "receipt-dup")).to.equal(true)
		end)

		it("a duplicate append consumes cap budget like any other append (no compaction)", function()
			local ledger = {}
			for _ = 1, 6 do
				ReceiptLedger.append(ledger, "receipt-dup", 4)
			end
			-- every entry survived the window as its own copy — none deduped
			expect(#ledger).to.equal(4)
			for index = 1, 4 do
				expect(ledger[index]).to.equal("receipt-dup")
			end
		end)
	end)
end
