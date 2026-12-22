--!strict
-- ReceiptDecision spec (C-21 package 1: the R-3 rulings for issues #5/#6).
--
-- Pins MonetizationService.decideReceiptAction — the R-3 (2026-11-13) pure
-- receipt decision core: nil catalogDef → "deferUnknown"; a weekly-capped
-- booster/crate def at/over its counter's cap → "deferCap"; otherwise
-- "grant". The deferral is the NotProcessedYet path: Roblox re-delivers any
-- receipt whose ProcessReceipt callback did not return PurchaseGranted
-- (typically the next join), which is the re-grant carrier — charged money
-- defers to the Friday reconcile rather than strands (PROTOCOL §2.1) and is
-- never cleared unpaid (issue #5), and the cap ceiling holds server-side on
-- ALL purchase paths including out-of-band native prompts (issue #6).
--
-- Also pins the processReceipt WIRING of that core end-to-end for the one
-- case reachable with the frozen EMPTY-at-ship PRODUCT_ID_MAP (unknown
-- product → NotProcessedYet, ledger untouched, warn rate-limited once per
-- productId per server session), and the ReceiptLedger append/contains
-- interplay this package must not break (the two-primitive contract —
-- append/contains stay unchanged; the ledger still records only real grants).
--
-- Same posture as MonetizationWeeklyCaps.spec: MonetizationService is a
-- SERVER service that self-boots at require time, so it is compiled here
-- with loadstring into an environment stubbing exactly what it touches; the
-- PRODUCTION module is never reshaped. The core under test is exercised
-- against the real ProductCatalog defs (the frozen launch tables), and the
-- loader adds one extra stub over the weekly-caps spec: a warn collector, so
-- the rate-limited ops alert is assertable.

local ProductCatalog = require("../shared/ProductCatalog")
local ReceiptLedger = require("../shared/ReceiptLedger")
local roblox = require("@lune/roblox")

--------------------------------------------------------------------------------
-- MonetizationService loader (loadstring + stubbed require-time globals —
-- the MonetizationWeeklyCaps.spec loader, plus the warn collector)
--------------------------------------------------------------------------------

local function makeSignal()
	return {
		Connect = function(_self, _fn)
			return { Disconnect = function() end }
		end,
	}
end

local function loadMonetizationService(telemetry)
	local control = {
		profile = nil,
		writeSuspended = false,
		player = { UserId = 4242 },
		warns = {},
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
		[sentinelLiveOpsConfig] = require("../shared/LiveOpsConfig"),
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
			-- The warn collector: every warn the module fires under these
			-- tests lands here (the boot self-check warns nothing on a sane
			-- anchor, so the table stays clean until a test defers).
			warn = function(message)
				table.insert(control.warns, tostring(message))
			end,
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
-- ROOT callback environment only — same assignment order as
-- MonetizationWeeklyCaps.spec.
local loaded: any
local MonetizationService: any

-- A receipt-shaped profile (v3 fields the receipt path touches) with the
-- given weekly counters and an empty ledger. The questFlags stamp is the
-- CURRENT week's epoch marker (the makeProfile pattern in
-- MonetizationWeeklyCaps.spec) so the reconcile processReceipt runs before
-- its decision core is a no-op and the counters survive to the assertions.
local function makeReceiptProfile(boosters: number, crates: number): any
	return {
		boostersThisWeek = boosters,
		cratesThisWeek = crates,
		questFlags = { [MonetizationService.weekCapMarker(os.time())] = true },
		receiptLedger = {},
	}
end

local function countWarnsContaining(control: any, needle: string): number
	local count = 0
	for _, message in control.warns do
		if string.find(message, needle, 1, true) ~= nil then
			count += 1
		end
	end
	return count
end

return function()
	loaded = loadMonetizationService(TestShared.Telemetry)
	MonetizationService = loaded.MonetizationService

	--------------------------------------------------------------------------------
	-- decideReceiptAction: the R-3 pure decision core
	--------------------------------------------------------------------------------

	describe("MonetizationService.decideReceiptAction — the R-3 receipt decision core", function()
		it(
			'returns "deferUnknown" for a nil catalogDef (an unknown product defers, never clears — issue #5)',
			function()
				-- nil is decisive regardless of the counter: an unknown product
				-- has no cap to evaluate.
				expect(MonetizationService.decideReceiptAction(nil, 0)).to.equal("deferUnknown")
				expect(MonetizationService.decideReceiptAction(nil, 99)).to.equal("deferUnknown")
			end
		)

		it('returns "grant" for a known capped product below the cap', function()
			local booster = ProductCatalog.getProduct("doubloonBooster")
			local crate = ProductCatalog.getProduct(ProductCatalog.CRATE.id)
			expect(booster).to.be.ok()
			expect(crate).to.be.ok()
			expect(MonetizationService.decideReceiptAction(booster, 1)).to.equal("grant")
			expect(MonetizationService.decideReceiptAction(booster, 2)).to.equal("grant")
			expect(MonetizationService.decideReceiptAction(crate, 1)).to.equal("grant")
		end)

		it('returns "deferCap" exactly AT the cap (3/week §8.2/§8.3.5, §9.2)', function()
			local booster = ProductCatalog.getProduct("doubloonBooster")
			local crate = ProductCatalog.getProduct(ProductCatalog.CRATE.id)
			expect(MonetizationService.decideReceiptAction(booster, 3)).to.equal("deferCap")
			expect(MonetizationService.decideReceiptAction(crate, 3)).to.equal("deferCap")
		end)

		it('returns "deferCap" over the cap (an honest out-of-band count defers too)', function()
			local booster = ProductCatalog.getProduct("doubloonBooster")
			local crate = ProductCatalog.getProduct(ProductCatalog.CRATE.id)
			expect(MonetizationService.decideReceiptAction(booster, 4)).to.equal("deferCap")
			expect(MonetizationService.decideReceiptAction(booster, 7)).to.equal("deferCap")
			expect(MonetizationService.decideReceiptAction(crate, 5)).to.equal("deferCap")
		end)

		it('returns "grant" at cap minus one — the boundary is AT the cap, not past it', function()
			local booster = ProductCatalog.getProduct("doubloonBooster")
			local crate = ProductCatalog.getProduct(ProductCatalog.CRATE.id)
			expect(ProductCatalog.BOOSTER_FINE_PRINT.maxPerWeek).to.equal(3)
			expect(MonetizationService.decideReceiptAction(booster, 2)).to.equal("grant")
			expect(MonetizationService.decideReceiptAction(crate, 2)).to.equal("grant")
		end)

		it(
			'treats uncapped products as "grant" at any weekly count (the real catalog encoding: caps = {} → maxPerWeek nil)',
			function()
				-- The real launch defs: hullWrapSingle and sailEmblem carry
				-- caps = {} (§8.2 "unlimited stock", no weekly cap) and the
				-- nameplate carries maxPerBoat but NO maxPerWeek — none of
				-- them may ever cap-defer, whatever the counter says.
				local hullWrap = ProductCatalog.getProduct("hullWrapSingle")
				local sailEmblem = ProductCatalog.getProduct("sailEmblem")
				local nameplate = ProductCatalog.getProduct("boatNameplate")
				expect(hullWrap.caps.maxPerWeek).never.to.be.ok()
				expect(sailEmblem.caps.maxPerWeek).never.to.be.ok()
				expect(nameplate.caps.maxPerWeek).never.to.be.ok()
				expect(MonetizationService.decideReceiptAction(hullWrap, 0)).to.equal("grant")
				expect(MonetizationService.decideReceiptAction(hullWrap, 999)).to.equal("grant")
				expect(MonetizationService.decideReceiptAction(sailEmblem, 999)).to.equal("grant")
				expect(MonetizationService.decideReceiptAction(nameplate, 999)).to.equal("grant")
			end
		)

		it("caps ONLY the booster/crate kinds — every other kind grants at any count", function()
			-- The cap gate reads the grant KIND (the kind-level ceiling
			-- constants BOOSTER_FINE_PRINT.maxPerWeek / CRATE.caps.maxPerWeek),
			-- not the def's own caps table: kinds outside booster/crate have
			-- no weekly cap on the receipt path, whatever count arrives.
			expect(MonetizationService.decideReceiptAction({ grant = { kind = "cosmetic" } }, 999)).to.equal("grant")
			expect(MonetizationService.decideReceiptAction({ grant = { kind = "convenience" } }, 999)).to.equal("grant")
			expect(MonetizationService.decideReceiptAction({ grant = { kind = "vip" } }, 999)).to.equal("grant")
		end)

		it("re-opens the grant after a Friday-reset-style counter reset — the re-delivery window", function()
			-- The deferral contract: at the cap the receipt defers; when the
			-- Friday 00:00 UTC reconcile zeroes the counter, the SAME receipt
			-- (Roblox re-delivered it) grants. Nothing else needs to change.
			local booster = ProductCatalog.getProduct("doubloonBooster")
			expect(MonetizationService.decideReceiptAction(booster, 3)).to.equal("deferCap")
			expect(MonetizationService.decideReceiptAction(booster, 0)).to.equal("grant")
			local crate = ProductCatalog.getProduct(ProductCatalog.CRATE.id)
			expect(MonetizationService.decideReceiptAction(crate, 3)).to.equal("deferCap")
			expect(MonetizationService.decideReceiptAction(crate, 0)).to.equal("grant")
		end)
	end)

	--------------------------------------------------------------------------------
	-- processReceipt consumes the core (the end-to-end wiring reachable with
	-- the frozen EMPTY-at-ship PRODUCT_ID_MAP)
	--------------------------------------------------------------------------------

	describe("processReceipt — the decision core wired end-to-end (R-3 deferrals)", function()
		it(
			"returns NotProcessedYet for an unknown productId — no grant, no ledger append, no counter touch",
			function()
				expect(next(MonetizationService.PRODUCT_ID_MAP)).never.to.be.ok()
				local profile = makeReceiptProfile(2, 1)
				loaded.control.profile = profile
				table.clear(loaded.control.warns)

				local decision = loaded.MarketplaceService.ProcessReceipt({
					PlayerId = loaded.control.player.UserId,
					ProductId = 111222333,
					ReceiptId = "receipt-decision-unknown",
				})
				expect(decision).to.equal(roblox.Enum.ProductPurchaseDecision.NotProcessedYet)
				expect(#profile.receiptLedger).to.equal(0)
				expect(profile.boostersThisWeek).to.equal(2)
				expect(profile.cratesThisWeek).to.equal(1)
				-- the ops alert fired, naming the product id and the registration fix
				expect(countWarnsContaining(loaded.control, "111222333")).to.equal(1)
			end
		)

		it(
			"repairs a MISSING questFlags table and defers instead of throwing (ensureV3Shape covers the receipt path)",
			function()
				-- ensureV3Shape repairs every v3 field the receipt path touches
				-- EXCEPT questFlags — yet the step right after it
				-- (reconcileWeeklyCapsInProfile) indexes
				-- profile.questFlags[marker], and grantProduct writes perk
				-- markers into it. A profile that reaches ProcessReceipt with
				-- no questFlags table (the "corrupt value slipped past
				-- sanitize / a future code path wrote before load" scenario
				-- ensureV3Shape's header documents) must NOT turn the paid
				-- receipt into a thrown error — that error re-fires on every
				-- Roblox re-delivery and the receipt never converges.
				local profile = makeReceiptProfile(0, 0)
				profile.questFlags = nil
				loaded.control.profile = profile
				table.clear(loaded.control.warns)

				local decision = loaded.MarketplaceService.ProcessReceipt({
					PlayerId = loaded.control.player.UserId,
					ProductId = 555000111,
					ReceiptId = "receipt-questflags-missing",
				})
				-- the receipt DEFERS (unknown product); it does not throw
				expect(decision).to.equal(roblox.Enum.ProductPurchaseDecision.NotProcessedYet)
				-- and the repair landed: the reconcile stamped the current
				-- week's epoch marker into the repaired table
				expect(profile.questFlags[MonetizationService.weekCapMarker(os.time())]).to.equal(true)
			end
		)

		it(
			"repairs a NON-TABLE questFlags value the same way (the receipt path never indexes a corrupt type)",
			function()
				local profile = makeReceiptProfile(1, 1)
				profile.questFlags = 7 -- corrupt: wrong type entirely
				loaded.control.profile = profile

				local decision = loaded.MarketplaceService.ProcessReceipt({
					PlayerId = loaded.control.player.UserId,
					ProductId = 555000112,
					ReceiptId = "receipt-questflags-wrongtype",
				})
				expect(decision).to.equal(roblox.Enum.ProductPurchaseDecision.NotProcessedYet)
				expect(type(profile.questFlags)).to.equal("table")
				expect(profile.questFlags[MonetizationService.weekCapMarker(os.time())]).to.equal(true)
			end
		)

		it("rate-limits the unknown-product ops alert to once per productId per server session", function()
			-- Roblox re-delivers a NotProcessedYet receipt indefinitely; the
			-- warn must NOT re-fire on every retry (the warnedSuspendedByUser
			-- pattern). Same product id, two distinct receipts.
			loaded.control.profile = makeReceiptProfile(0, 0)
			table.clear(loaded.control.warns)

			for _, receiptId in { "receipt-decision-retry-1", "receipt-decision-retry-2" } do
				local decision = loaded.MarketplaceService.ProcessReceipt({
					PlayerId = loaded.control.player.UserId,
					ProductId = 888777666,
					ReceiptId = receiptId,
				})
				expect(decision).to.equal(roblox.Enum.ProductPurchaseDecision.NotProcessedYet)
			end
			expect(countWarnsContaining(loaded.control, "888777666")).to.equal(1)
			expect(#loaded.control.profile.receiptLedger).to.equal(0)
		end)
	end)

	--------------------------------------------------------------------------------
	-- ReceiptLedger: the idempotency interplay this package must not break
	-- (the two-primitive contract — append/contains unchanged)
	--------------------------------------------------------------------------------

	describe("ReceiptLedger idempotency interplay — the two-primitive pin", function()
		it(
			"contains sees an appended ReceiptId and not a different one (the processReceipt scan's exact shape)",
			function()
				local ledger = {}
				expect(ReceiptLedger.contains(ledger, "receipt-alpha")).to.equal(false)
				ReceiptLedger.append(ledger, "receipt-alpha", ProductCatalog.RECEIPT_LEDGER_CAP)
				expect(ReceiptLedger.contains(ledger, "receipt-alpha")).to.equal(true)
				expect(ReceiptLedger.contains(ledger, "receipt-beta")).to.equal(false)
				ReceiptLedger.append(ledger, "receipt-beta", ProductCatalog.RECEIPT_LEDGER_CAP)
				expect(ReceiptLedger.contains(ledger, "receipt-beta")).to.equal(true)
				expect(ReceiptLedger.contains(ledger, "receipt-alpha")).to.equal(true)
			end
		)
	end)
end
