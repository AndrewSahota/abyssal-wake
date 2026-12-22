--!strict
-- ProfileSanitize spec (src/shared/ProfileSanitize/init.luau).
--
-- ProfileSanitize is pure Luau but requires its Shared siblings through the
-- Roblox instance tree (script.Parent.ProfileData / script.Parent.
-- ProductCatalog, the Telemetry Types precedent); Lune has no instance tree,
-- so run.luau loads it through a loadstring environment that stubs `script`
-- and `require` (the CombatData Vector3-stub pattern). The loaded module
-- arrives here via TestEZ's extraEnvironment as `TestShared.ProfileSanitize`.
-- ProfileData/ProductCatalog are pure and required directly for fixtures.

local ProfileData = require("../shared/ProfileData")
local ProductCatalog = require("../shared/ProductCatalog")

-- A minimal v1-shaped payload (CONTRACT.md §1, pre-M3) — the shape migrate's
-- v2/v3 branches are keyed to backfill, mirroring ProfileData.spec's fixture.
local function makeV1Profile()
	return {
		schemaVersion = 1,
		doubloons = 25,
		upgrades = {
			boatTier = 1,
			sailsTier = 0,
			cannonTier = 0,
			crewLevel = 0,
		},
		treasureInventory = { { itemId = "pearl", count = 2 } },
		questFlags = { beaconLit = true },
		stats = { digs = 7, sells = 3 },
		streakDays = 2,
		lastActiveDay = 19000,
	}
end

-- A fully-populated VALID v3 profile (every §12.4 field set to a value the
-- real sanitizer's branches accept) — the "passes through unchanged" fixture.
local function makeValidV3Profile()
	local profile = ProfileData.newProfile()
	profile.doubloons = 100
	profile.upgrades.boatTier = 3
	profile.upgrades.sailsTier = 2
	profile.upgrades.cannonTier = 4
	profile.upgrades.crewLevel = 1
	profile.upgrades.ramTier = 2
	profile.upgrades.dockTier = 3
	profile.upgrades.museumWing = 1
	profile.upgrades.crewQuarters = 2
	profile.upgrades.figurehead = "goldenKraken"
	profile.treasureInventory = { { itemId = "pearl", count = 2 }, { itemId = "shell", count = 1 } }
	profile.questFlags = { beaconLit = true }
	profile.stats.digs = 7
	profile.stats.sells = 3
	profile.streakDays = 4
	profile.lastActiveDay = 19000
	profile.figureheadsOwned = { goldenKraken = true }
	profile.pityCounters = { serpentCrown = 5 }
	profile.mapsOwned = { desert_chart = true, jungle_chart = true }
	profile.collection = { shell = true }
	profile.daily.boardDay = 19500
	profile.daily.questIds = { "dig_three_cherry", "win_ambush", "jungle_wood" }
	profile.daily.progress = { dig_three_cherry = 2 }
	profile.daily.claimed = { sell_hundred = true }
	profile.daily.freeMapDay = 19499
	profile.daily.freeMapIsland = "desert"
	profile.daily.freeMapUsed = true
	profile.wages.paidThroughDay = 19498
	profile.streakRepair.offerDay = 19497
	profile.streakRepair.previousStreak = 3
	profile.streakGraceLastDay = 19496
	profile.ownedCosmetics = {
		{ itemId = "wrapHarborBlue", acquiredAt = 1720000000 },
		{ itemId = "figureheadGildedTide", acquiredAt = 1720000100 },
	}
	profile.equippedCosmetics = { { slot = "hullWrap", itemId = "wrapHarborBlue" } }
	profile.vip = true
	profile.boosterActiveUntil = 1720003600
	profile.boostersThisWeek = 2
	profile.cratesThisWeek = 1
	profile.styleVouchers = 3
	profile.pity.rollsSinceLegendary = 12
	profile.pity.rollsSinceMythic = 34
	profile.pity.totalCratesOpened = 9
	profile.receiptLedger = { "receipt-a", "receipt-b", "receipt-c" }
	profile.lastSeen = 1720000500
	return profile
end

return function()
	local ProfileSanitize = TestShared.ProfileSanitize

	describe("non-table payloads", function()
		it("returns a fresh v3 default profile for nil (CONTRACT.md §1)", function()
			local profile = ProfileSanitize.sanitize(nil)
			expect(profile.schemaVersion).to.equal(3)
			expect(profile.doubloons).to.equal(25)
			expect(profile.upgrades.boatTier).to.equal(1)
			expect(profile.upgrades.dockTier).to.equal(1) -- §2.2: dock starts at 1
			expect(profile.upgrades.figurehead).to.equal("none")
			expect(profile.streakDays).to.equal(0)
			expect(profile.lastActiveDay).to.equal(0)
			expect(profile.vip).to.equal(false)
			expect(#profile.receiptLedger).to.equal(0)
			expect(#profile.ownedCosmetics).to.equal(0)
		end)

		it("treats every non-table payload the same (string, boolean, number)", function()
			for _, hostile in { "junk", true, 42 } do
				local profile = ProfileSanitize.sanitize(hostile)
				expect(profile.schemaVersion).to.equal(3)
				expect(profile.doubloons).to.equal(25)
				expect(#profile.treasureInventory).to.equal(0)
			end
		end)

		it("runs migrate() on an empty table (schemaVersion nil -> 1 -> 3 backfill)", function()
			local profile = ProfileSanitize.sanitize({})
			expect(profile.schemaVersion).to.equal(3)
			expect(profile.doubloons).to.equal(0) -- empty table: migrate leaves nil doubloons, sanitize floors to 0
			expect(profile.upgrades.dockTier).to.equal(1)
			expect(profile.figureheadsOwned).to.be.a("table")
			expect(profile.receiptLedger).to.be.a("table")
		end)
	end)

	describe("full v3 profile passes through unchanged", function()
		it("keeps every valid field byte-identical", function()
			local out = ProfileSanitize.sanitize(makeValidV3Profile())
			expect(out.schemaVersion).to.equal(3)
			expect(out.doubloons).to.equal(100)
			expect(out.upgrades.boatTier).to.equal(3)
			expect(out.upgrades.sailsTier).to.equal(2)
			expect(out.upgrades.cannonTier).to.equal(4)
			expect(out.upgrades.crewLevel).to.equal(1)
			expect(out.upgrades.ramTier).to.equal(2)
			expect(out.upgrades.dockTier).to.equal(3)
			expect(out.upgrades.museumWing).to.equal(1)
			expect(out.upgrades.crewQuarters).to.equal(2)
			expect(out.upgrades.figurehead).to.equal("goldenKraken")
			expect(out.stats.digs).to.equal(7)
			expect(out.stats.sells).to.equal(3)
			expect(out.streakDays).to.equal(4)
			expect(out.lastActiveDay).to.equal(19000)
			expect(out.streakGraceLastDay).to.equal(19496)
			expect(out.vip).to.equal(true)
			expect(out.boosterActiveUntil).to.equal(1720003600)
			expect(out.boostersThisWeek).to.equal(2)
			expect(out.cratesThisWeek).to.equal(1)
			expect(out.styleVouchers).to.equal(3)
			expect(out.lastSeen).to.equal(1720000500)
		end)

		it("keeps valid nested state tables and arrays intact", function()
			local out = ProfileSanitize.sanitize(makeValidV3Profile())
			expect(out.questFlags.beaconLit).to.equal(true)
			expect(#out.treasureInventory).to.equal(2)
			expect(out.treasureInventory[1].itemId).to.equal("pearl")
			expect(out.treasureInventory[1].count).to.equal(2)
			expect(out.treasureInventory[2].itemId).to.equal("shell")
			expect(out.figureheadsOwned.goldenKraken).to.equal(true)
			expect(out.pityCounters.serpentCrown).to.equal(5)
			expect(out.mapsOwned.desert_chart).to.equal(true)
			expect(out.mapsOwned.jungle_chart).to.equal(true)
			expect(out.collection.shell).to.equal(true)
			expect(out.daily.boardDay).to.equal(19500)
			expect(#out.daily.questIds).to.equal(3)
			expect(out.daily.questIds[1]).to.equal("dig_three_cherry")
			expect(out.daily.progress.dig_three_cherry).to.equal(2)
			expect(out.daily.claimed.sell_hundred).to.equal(true)
			expect(out.daily.freeMapDay).to.equal(19499)
			expect(out.daily.freeMapIsland).to.equal("desert")
			expect(out.daily.freeMapUsed).to.equal(true)
			expect(out.wages.paidThroughDay).to.equal(19498)
			expect(out.streakRepair.offerDay).to.equal(19497)
			expect(out.streakRepair.previousStreak).to.equal(3)
			expect(#out.ownedCosmetics).to.equal(2)
			expect(out.ownedCosmetics[1].itemId).to.equal("wrapHarborBlue")
			expect(out.ownedCosmetics[1].acquiredAt).to.equal(1720000000)
			expect(out.ownedCosmetics[2].itemId).to.equal("figureheadGildedTide")
			expect(#out.equippedCosmetics).to.equal(1)
			expect(out.equippedCosmetics[1].slot).to.equal("hullWrap")
			expect(out.equippedCosmetics[1].itemId).to.equal("wrapHarborBlue")
			expect(out.pity.rollsSinceLegendary).to.equal(12)
			expect(out.pity.rollsSinceMythic).to.equal(34)
			expect(out.pity.totalCratesOpened).to.equal(9)
			expect(#out.receiptLedger).to.equal(3)
			expect(out.receiptLedger[1]).to.equal("receipt-a")
			expect(out.receiptLedger[3]).to.equal("receipt-c")
		end)

		it("does NOT reset boardDay when exactly 3 valid questIds survived", function()
			-- The moved branch: only #cleanedQuestIds < 3 resets boardDay.
			local out = ProfileSanitize.sanitize(makeValidV3Profile())
			expect(out.daily.boardDay).to.equal(19500)
		end)
	end)

	describe("v1 migration runs inside sanitize", function()
		it("steps a v1 payload to v3 with backfilled defaults, v1 values untouched", function()
			local out = ProfileSanitize.sanitize(makeV1Profile())
			expect(out.schemaVersion).to.equal(3)
			expect(out.doubloons).to.equal(25)
			expect(out.upgrades.boatTier).to.equal(1)
			expect(out.treasureInventory[1].itemId).to.equal("pearl")
			expect(out.questFlags.beaconLit).to.equal(true)
			expect(out.stats.digs).to.equal(7)
			expect(out.streakDays).to.equal(2)
			expect(out.lastActiveDay).to.equal(19000)
			expect(out.upgrades.ramTier).to.equal(0)
			expect(out.upgrades.dockTier).to.equal(1)
			expect(out.vip).to.equal(false)
			expect(#out.receiptLedger).to.equal(0)
		end)
	end)

	describe("doubloons", function()
		it("coerces a hostile/wrong-typed balance to 0 (fail-silent)", function()
			-- 0 / 0 is NaN: a number that fails the floor (NaN < 0 is false),
			-- so the floor's NaN reject must catch it.
			for _, hostile in { "100", true, {}, -5, 0 / 0 } do
				local profile = makeValidV3Profile()
				profile.doubloons = hostile
				expect(ProfileSanitize.sanitize(profile).doubloons).to.equal(0)
			end
		end)

		it("keeps a valid balance untouched", function()
			expect(ProfileSanitize.sanitize(makeValidV3Profile()).doubloons).to.equal(100)
		end)
	end)

	describe("streakDays (v1 branch)", function()
		it("coerces hostile/wrong-typed streakDays to 0", function()
			-- updateStreak() would throw on a non-number after the DataStore
			-- claim; the branch floors anything that is not a number >= 0.
			for _, hostile in { "7", true, {}, -1, 0 / 0 } do
				local profile = makeValidV3Profile()
				profile.streakDays = hostile
				expect(ProfileSanitize.sanitize(profile).streakDays).to.equal(0)
			end
			-- a MISSING field floors too (nil is not a number).
			local profile = makeValidV3Profile()
			profile.streakDays = nil
			expect(ProfileSanitize.sanitize(profile).streakDays).to.equal(0)
		end)

		it("keeps a valid streakDays untouched", function()
			expect(ProfileSanitize.sanitize(makeValidV3Profile()).streakDays).to.equal(4)
		end)
	end)

	describe("lastActiveDay (v1 branch)", function()
		it("coerces hostile/wrong-typed lastActiveDay to 0", function()
			-- 0 is the documented brand-new-profile value, so a corrupt day
			-- restarts the streak rather than killing the load.
			for _, hostile in { "19000", true, {}, -3, 0 / 0 } do
				local profile = makeValidV3Profile()
				profile.lastActiveDay = hostile
				expect(ProfileSanitize.sanitize(profile).lastActiveDay).to.equal(0)
			end
			local profile = makeValidV3Profile()
			profile.lastActiveDay = nil
			expect(ProfileSanitize.sanitize(profile).lastActiveDay).to.equal(0)
		end)

		it("keeps a valid lastActiveDay untouched", function()
			expect(ProfileSanitize.sanitize(makeValidV3Profile()).lastActiveDay).to.equal(19000)
		end)
	end)

	describe("upgrades", function()
		it("falls back to a fresh default copy when upgrades is not a table", function()
			local profile = makeValidV3Profile()
			profile.upgrades = "junk"
			local out = ProfileSanitize.sanitize(profile)
			expect(out.upgrades.boatTier).to.equal(1)
			expect(out.upgrades.sailsTier).to.equal(0)
			expect(out.upgrades.dockTier).to.equal(1)
			expect(out.upgrades.ramTier).to.equal(0)
			expect(out.upgrades.figurehead).to.equal("none")
		end)

		it("floors the four pre-carried tiers at 0 on hostile values", function()
			for _, field in { "boatTier", "sailsTier", "cannonTier", "crewLevel" } do
				for _, hostile in { "2", true, {}, -1, 0 / 0 } do
					local profile = makeValidV3Profile()
					profile.upgrades[field] = hostile
					expect(ProfileSanitize.sanitize(profile).upgrades[field]).to.equal(0)
				end
				local profile = makeValidV3Profile()
				profile.upgrades[field] = nil
				expect(ProfileSanitize.sanitize(profile).upgrades[field]).to.equal(0)
			end
		end)

		it("clamps ramTier to the §2.2 0–2 band (floor 0, ceiling 2)", function()
			local profile = makeValidV3Profile()
			profile.upgrades.ramTier = 5
			expect(ProfileSanitize.sanitize(profile).upgrades.ramTier).to.equal(2)
			profile.upgrades.ramTier = -1
			expect(ProfileSanitize.sanitize(profile).upgrades.ramTier).to.equal(0)
			profile.upgrades.ramTier = "1"
			expect(ProfileSanitize.sanitize(profile).upgrades.ramTier).to.equal(0)
			profile.upgrades.ramTier = 0 / 0
			expect(ProfileSanitize.sanitize(profile).upgrades.ramTier).to.equal(0)
		end)

		it("clamps dockTier to the §2.2 1–3 band (floor 1 — the §2.2 default)", function()
			local profile = makeValidV3Profile()
			profile.upgrades.dockTier = 7
			expect(ProfileSanitize.sanitize(profile).upgrades.dockTier).to.equal(3)
			profile.upgrades.dockTier = 0
			expect(ProfileSanitize.sanitize(profile).upgrades.dockTier).to.equal(1)
			profile.upgrades.dockTier = nil
			expect(ProfileSanitize.sanitize(profile).upgrades.dockTier).to.equal(1)
			profile.upgrades.dockTier = 0 / 0
			expect(ProfileSanitize.sanitize(profile).upgrades.dockTier).to.equal(1)
		end)

		it("clamps museumWing to 0–2 and crewQuarters to 0–3", function()
			local profile = makeValidV3Profile()
			profile.upgrades.museumWing = 3
			profile.upgrades.crewQuarters = 9
			local out = ProfileSanitize.sanitize(profile)
			expect(out.upgrades.museumWing).to.equal(2)
			expect(out.upgrades.crewQuarters).to.equal(3)
			profile.upgrades.museumWing = -1
			profile.upgrades.crewQuarters = "1"
			out = ProfileSanitize.sanitize(profile)
			expect(out.upgrades.museumWing).to.equal(0)
			expect(out.upgrades.crewQuarters).to.equal(0)
			profile.upgrades.museumWing = 0 / 0
			profile.upgrades.crewQuarters = 0 / 0
			out = ProfileSanitize.sanitize(profile)
			expect(out.upgrades.museumWing).to.equal(0)
			expect(out.upgrades.crewQuarters).to.equal(0)
		end)

		it("resets an unknown figurehead to 'none' (closed §4.1 enum)", function()
			for _, hostile in { "notAHead", 3, true } do
				local profile = makeValidV3Profile()
				profile.upgrades.figurehead = hostile
				expect(ProfileSanitize.sanitize(profile).upgrades.figurehead).to.equal("none")
			end
			local profile = makeValidV3Profile()
			profile.upgrades.figurehead = nil
			expect(ProfileSanitize.sanitize(profile).upgrades.figurehead).to.equal("none")
			-- "none" itself is a valid enum member.
			profile.upgrades.figurehead = "none"
			expect(ProfileSanitize.sanitize(profile).upgrades.figurehead).to.equal("none")
		end)
	end)

	describe("stats", function()
		it("falls back to a fresh default copy when stats is not a table", function()
			local profile = makeValidV3Profile()
			profile.stats = 7
			local out = ProfileSanitize.sanitize(profile)
			expect(out.stats.digs).to.equal(0)
			expect(out.stats.sells).to.equal(0)
		end)

		it("floors digs/sells at 0 on hostile values, keeps valid ones", function()
			local profile = makeValidV3Profile()
			profile.stats.digs = "x"
			profile.stats.sells = -2
			local out = ProfileSanitize.sanitize(profile)
			expect(out.stats.digs).to.equal(0)
			expect(out.stats.sells).to.equal(0)
			profile.stats.digs = 0 / 0
			profile.stats.sells = 0 / 0
			out = ProfileSanitize.sanitize(profile)
			expect(out.stats.digs).to.equal(0)
			expect(out.stats.sells).to.equal(0)
		end)
	end)

	describe("questFlags", function()
		it("keeps only string keys with a true value", function()
			local profile = makeValidV3Profile()
			profile.questFlags = {
				beaconLit = true,
				keepMe = true,
				notTrue = false,
				countValue = 3,
				[1] = true,
				[{}] = true,
			}
			local out = ProfileSanitize.sanitize(profile)
			expect(out.questFlags.beaconLit).to.equal(true)
			expect(out.questFlags.keepMe).to.equal(true)
			expect(out.questFlags.notTrue).never.to.be.ok()
			expect(out.questFlags.countValue).never.to.be.ok()
			expect(out.questFlags[1]).never.to.be.ok()
			local count = 0
			for _ in out.questFlags do
				count += 1
			end
			expect(count).to.equal(2)
		end)

		it("falls back to an empty set when questFlags is not a table", function()
			local profile = makeValidV3Profile()
			profile.questFlags = "junk"
			local out = ProfileSanitize.sanitize(profile)
			expect(out.questFlags).to.be.a("table")
			local count = 0
			for _ in out.questFlags do
				count += 1
			end
			expect(count).to.equal(0)
		end)
	end)

	describe("treasureInventory", function()
		it("keeps only catalog items with positive-integer counts, in order", function()
			local profile = makeValidV3Profile()
			profile.treasureInventory = {
				{ itemId = "pearl", count = 2 }, -- kept
				{ itemId = "notARealItem", count = 1 }, -- unknown itemId: dropped
				{ itemId = "shell", count = 0 }, -- non-positive: dropped
				{ itemId = "shell", count = 1.5 }, -- non-integer: dropped
				{ itemId = "shell", count = 3 }, -- kept
				{ count = 2 }, -- nil itemId: dropped
				"junk", -- non-table: dropped
			}
			local out = ProfileSanitize.sanitize(profile)
			expect(#out.treasureInventory).to.equal(2)
			expect(out.treasureInventory[1].itemId).to.equal("pearl")
			expect(out.treasureInventory[1].count).to.equal(2)
			expect(out.treasureInventory[2].itemId).to.equal("shell")
			expect(out.treasureInventory[2].count).to.equal(3)
		end)

		it("falls back to an empty array when treasureInventory is not a table", function()
			local profile = makeValidV3Profile()
			profile.treasureInventory = true
			expect(#ProfileSanitize.sanitize(profile).treasureInventory).to.equal(0)
		end)
	end)

	describe("figureheadsOwned (§2.4 v2 filter)", function()
		it("keeps only purchasable §4.1 ids with a true value — 'none' never stored", function()
			local profile = makeValidV3Profile()
			profile.figureheadsOwned = {
				goldenKraken = true, -- §4.1 variant: kept
				none = true, -- implicit; never a stored key: dropped
				notAHead = true, -- unknown: dropped
				petalCrest = false, -- value must be true: dropped
			}
			local out = ProfileSanitize.sanitize(profile)
			expect(out.figureheadsOwned.goldenKraken).to.equal(true)
			expect(out.figureheadsOwned.none).never.to.be.ok()
			expect(out.figureheadsOwned.notAHead).never.to.be.ok()
			expect(out.figureheadsOwned.petalCrest).never.to.be.ok()
		end)

		it("falls back to an empty set when figureheadsOwned is not a table", function()
			local profile = makeValidV3Profile()
			profile.figureheadsOwned = 5
			expect(ProfileSanitize.sanitize(profile).figureheadsOwned).to.be.a("table")
		end)
	end)

	describe("pityCounters (§7.4 registry filter)", function()
		it("keeps only PITY_REGISTRY.tracked keys with positive-integer values", function()
			local profile = makeValidV3Profile()
			profile.pityCounters = {
				serpentCrown = 12, -- tracked: kept
				krakenRelic = 3, -- tracked: kept
				emberCrown = 0, -- 0 == absent: dropped
				notATrackedItem = 4, -- untracked: dropped
				pearl = 7, -- catalog item but NOT pity-tracked: dropped
				emberCrown2 = -1, -- negative: dropped (and not a real key either)
			}
			local out = ProfileSanitize.sanitize(profile)
			expect(out.pityCounters.serpentCrown).to.equal(12)
			expect(out.pityCounters.krakenRelic).to.equal(3)
			expect(out.pityCounters.emberCrown).never.to.be.ok()
			expect(out.pityCounters.notATrackedItem).never.to.be.ok()
			expect(out.pityCounters.pearl).never.to.be.ok()
		end)

		it("drops non-integer and wrong-typed counters", function()
			local profile = makeValidV3Profile()
			profile.pityCounters = { serpentCrown = 2.5, krakenRelic = "3" }
			local out = ProfileSanitize.sanitize(profile)
			expect(out.pityCounters.serpentCrown).never.to.be.ok()
			expect(out.pityCounters.krakenRelic).never.to.be.ok()
		end)
	end)

	describe("mapsOwned / collection (catalog filters)", function()
		it("keeps only known chart ids in mapsOwned", function()
			local profile = makeValidV3Profile()
			profile.mapsOwned = { desert_chart = true, notAChart = true, burnt_chart = false }
			local out = ProfileSanitize.sanitize(profile)
			expect(out.mapsOwned.desert_chart).to.equal(true)
			expect(out.mapsOwned.notAChart).never.to.be.ok()
			expect(out.mapsOwned.burnt_chart).never.to.be.ok()
		end)

		it("keeps only TREASURE_CATALOG itemIds in collection (questKey items included)", function()
			local profile = makeValidV3Profile()
			profile.collection = { shell = true, rareWood = true, notAThing = true, pearl = 3 }
			local out = ProfileSanitize.sanitize(profile)
			expect(out.collection.shell).to.equal(true)
			expect(out.collection.rareWood).to.equal(true) -- §7.1: questKey items are valid here
			expect(out.collection.notAThing).never.to.be.ok()
			expect(out.collection.pearl).never.to.be.ok()
		end)
	end)

	describe("daily (§2.2 coercions)", function()
		it("falls back to a fresh default copy when daily is not a table", function()
			local profile = makeValidV3Profile()
			profile.daily = "junk"
			local out = ProfileSanitize.sanitize(profile)
			expect(out.daily.boardDay).to.equal(0)
			expect(#out.daily.questIds).to.equal(0)
			expect(out.daily.freeMapIsland).to.equal("")
			expect(out.daily.freeMapUsed).to.equal(false)
		end)

		it("floors boardDay at 0 on hostile values", function()
			local profile = makeValidV3Profile()
			profile.daily.boardDay = -5
			expect(ProfileSanitize.sanitize(profile).daily.boardDay).to.equal(0)
			profile.daily.boardDay = 0 / 0
			expect(ProfileSanitize.sanitize(profile).daily.boardDay).to.equal(0)
		end)

		it("filters questIds against the §9.2 catalog and resets boardDay when fewer than 3 survive", function()
			local profile = makeValidV3Profile()
			profile.daily.questIds = { "dig_three_cherry", "notAQuest", 42, "sell_hundred" }
			local out = ProfileSanitize.sanitize(profile)
			expect(#out.daily.questIds).to.equal(2)
			expect(out.daily.questIds[1]).to.equal("dig_three_cherry")
			expect(out.daily.questIds[2]).to.equal("sell_hundred")
			expect(out.daily.boardDay).to.equal(0) -- dead slots would block today's re-roll
		end)

		it("keeps boardDay when the filtered board still has 3 valid quests", function()
			local profile = makeValidV3Profile()
			profile.daily.questIds = { "dig_three_cherry", "win_ambush", "jungle_wood" }
			expect(ProfileSanitize.sanitize(profile).daily.boardDay).to.equal(19500)
		end)

		it("keeps only catalog progress keys, flooring counts at 0", function()
			local profile = makeValidV3Profile()
			profile.daily.progress = {
				dig_three_cherry = 5, -- kept
				notAQuest = 9, -- unknown key: dropped
				win_ambush = -1, -- non-positive: floored to 0
				jungle_wood = "3", -- wrong type: floored to 0
			}
			local out = ProfileSanitize.sanitize(profile)
			expect(out.daily.progress.dig_three_cherry).to.equal(5)
			expect(out.daily.progress.notAQuest).never.to.be.ok()
			expect(out.daily.progress.win_ambush).to.equal(0)
			expect(out.daily.progress.jungle_wood).to.equal(0)
		end)

		it("keeps only catalog claimed markers with a true value", function()
			local profile = makeValidV3Profile()
			profile.daily.claimed = { sell_hundred = true, notAQuest = true, dig_three_cherry = false }
			local out = ProfileSanitize.sanitize(profile)
			expect(out.daily.claimed.sell_hundred).to.equal(true)
			expect(out.daily.claimed.notAQuest).never.to.be.ok()
			expect(out.daily.claimed.dig_three_cherry).never.to.be.ok()
		end)

		it('validates freeMapIsland against the closed ISLAND_IDS set (unknown -> "")', function()
			for _, hostile in { "atlantis", 7, true } do
				local profile = makeValidV3Profile()
				profile.daily.freeMapIsland = hostile
				expect(ProfileSanitize.sanitize(profile).daily.freeMapIsland).to.equal("")
			end
			local profile = makeValidV3Profile()
			profile.daily.freeMapIsland = nil
			expect(ProfileSanitize.sanitize(profile).daily.freeMapIsland).to.equal("")
			-- Every closed-set id survives.
			for islandId in ProfileData.ISLAND_IDS do
				local islandProfile = makeValidV3Profile()
				islandProfile.daily.freeMapIsland = islandId
				expect(ProfileSanitize.sanitize(islandProfile).daily.freeMapIsland).to.equal(islandId)
			end
		end)

		it("floors freeMapDay at 0 and forces freeMapUsed to a boolean", function()
			local profile = makeValidV3Profile()
			profile.daily.freeMapDay = -2
			profile.daily.freeMapUsed = 1
			local out = ProfileSanitize.sanitize(profile)
			expect(out.daily.freeMapDay).to.equal(0)
			expect(out.daily.freeMapUsed).to.equal(false)
			profile.daily.freeMapDay = 0 / 0
			expect(ProfileSanitize.sanitize(profile).daily.freeMapDay).to.equal(0)
		end)
	end)

	describe("wages / streakRepair / streakGraceLastDay (§2.4 floors)", function()
		it("falls back to fresh defaults when the sub-tables are missing", function()
			local profile = makeValidV3Profile()
			profile.wages = nil
			profile.streakRepair = nil
			local out = ProfileSanitize.sanitize(profile)
			expect(out.wages.paidThroughDay).to.equal(0)
			expect(out.streakRepair.offerDay).to.equal(0)
			expect(out.streakRepair.previousStreak).to.equal(0)
		end)

		it("floors the day fields at 0 on hostile values", function()
			local profile = makeValidV3Profile()
			profile.wages.paidThroughDay = "x"
			profile.streakRepair.offerDay = -1
			profile.streakRepair.previousStreak = true
			profile.streakGraceLastDay = {}
			local out = ProfileSanitize.sanitize(profile)
			expect(out.wages.paidThroughDay).to.equal(0)
			expect(out.streakRepair.offerDay).to.equal(0)
			expect(out.streakRepair.previousStreak).to.equal(0)
			expect(out.streakGraceLastDay).to.equal(0)
			profile.wages.paidThroughDay = 0 / 0
			profile.streakRepair.offerDay = 0 / 0
			profile.streakRepair.previousStreak = 0 / 0
			profile.streakGraceLastDay = 0 / 0
			out = ProfileSanitize.sanitize(profile)
			expect(out.wages.paidThroughDay).to.equal(0)
			expect(out.streakRepair.offerDay).to.equal(0)
			expect(out.streakRepair.previousStreak).to.equal(0)
			expect(out.streakGraceLastDay).to.equal(0)
		end)
	end)

	describe("ownedCosmetics (§12.4 shape-only repair)", function()
		it("keeps well-shaped entries in order and drops non-table/mistyped ones", function()
			local profile = makeValidV3Profile()
			profile.ownedCosmetics = {
				{ itemId = "wrapHarborBlue", acquiredAt = 100 }, -- kept
				"junk", -- non-table: dropped
				{ itemId = "figureheadGildedTide", acquiredAt = "later" }, -- non-number acquiredAt: dropped
				{ itemId = 7, acquiredAt = 200 }, -- non-string itemId: dropped
				{ itemId = "emblemKrakenMark", acquiredAt = -5 }, -- negative acquiredAt: dropped
				{ itemId = "wakeKrakenInk", acquiredAt = 300 }, -- kept
			}
			local out = ProfileSanitize.sanitize(profile)
			expect(#out.ownedCosmetics).to.equal(2)
			expect(out.ownedCosmetics[1].itemId).to.equal("wrapHarborBlue")
			expect(out.ownedCosmetics[1].acquiredAt).to.equal(100)
			expect(out.ownedCosmetics[2].itemId).to.equal("wakeKrakenInk")
			expect(out.ownedCosmetics[2].acquiredAt).to.equal(300)
		end)

		it("repairs SHAPE only — catalog membership is NOT sanitize's job", function()
			-- The moved comment is explicit: enforcement stays at the grant/
			-- equip paths; an unknown-but-well-shaped itemId survives here.
			local profile = makeValidV3Profile()
			profile.ownedCosmetics = { { itemId = "notACatalogItem", acquiredAt = 0 } }
			local out = ProfileSanitize.sanitize(profile)
			expect(#out.ownedCosmetics).to.equal(1)
			expect(out.ownedCosmetics[1].itemId).to.equal("notACatalogItem")
		end)

		it("falls back to an empty array when ownedCosmetics is not a table", function()
			local profile = makeValidV3Profile()
			profile.ownedCosmetics = "x"
			expect(#ProfileSanitize.sanitize(profile).ownedCosmetics).to.equal(0)
		end)
	end)

	describe("equippedCosmetics (§12.4 shape-only repair)", function()
		it("keeps {slot, itemId} string pairs and drops everything else", function()
			local profile = makeValidV3Profile()
			profile.equippedCosmetics = {
				{ slot = "hullWrap", itemId = "wrapHarborBlue" }, -- kept
				{ slot = "figurehead" }, -- missing itemId: dropped
				{ itemId = "emblemKrakenMark" }, -- missing slot: dropped
				{ slot = 7, itemId = "emblemKrakenMark" }, -- wrong-typed slot: dropped
			}
			local out = ProfileSanitize.sanitize(profile)
			expect(#out.equippedCosmetics).to.equal(1)
			expect(out.equippedCosmetics[1].slot).to.equal("hullWrap")
			expect(out.equippedCosmetics[1].itemId).to.equal("wrapHarborBlue")
		end)

		it("falls back to an empty array when equippedCosmetics is not a table", function()
			local profile = makeValidV3Profile()
			profile.equippedCosmetics = 9
			expect(#ProfileSanitize.sanitize(profile).equippedCosmetics).to.equal(0)
		end)
	end)

	describe("vip / boosterActiveUntil / weekly counters / styleVouchers", function()
		it("forces vip to a strict boolean (§10.2 consumers fail closed)", function()
			for _, hostile in { "yes", 1, {} } do
				local profile = makeValidV3Profile()
				profile.vip = hostile
				expect(ProfileSanitize.sanitize(profile).vip).to.equal(false)
			end
			local profile = makeValidV3Profile()
			profile.vip = nil
			expect(ProfileSanitize.sanitize(profile).vip).to.equal(false)
		end)

		it("floors boosterActiveUntil at 0 and keeps a real timer value", function()
			local profile = makeValidV3Profile()
			profile.boosterActiveUntil = -1
			expect(ProfileSanitize.sanitize(profile).boosterActiveUntil).to.equal(0)
			profile.boosterActiveUntil = 0 / 0
			expect(ProfileSanitize.sanitize(profile).boosterActiveUntil).to.equal(0)
			expect(ProfileSanitize.sanitize(makeValidV3Profile()).boosterActiveUntil).to.equal(1720003600)
		end)

		it("floors the weekly counters and styleVouchers at 0 — never clamps toward the cap", function()
			local profile = makeValidV3Profile()
			profile.boostersThisWeek = -5
			profile.cratesThisWeek = "1"
			profile.styleVouchers = nil
			local out = ProfileSanitize.sanitize(profile)
			expect(out.boostersThisWeek).to.equal(0)
			expect(out.cratesThisWeek).to.equal(0)
			expect(out.styleVouchers).to.equal(0)
			profile.boostersThisWeek = 0 / 0
			profile.cratesThisWeek = 0 / 0
			profile.styleVouchers = 0 / 0
			out = ProfileSanitize.sanitize(profile)
			expect(out.boostersThisWeek).to.equal(0)
			expect(out.cratesThisWeek).to.equal(0)
			expect(out.styleVouchers).to.equal(0)
			-- A live counter ABOVE the 3/week cap is left alone: the Friday
			-- reconcile owns the weekly reset, sanitize only repairs floors.
			local over = makeValidV3Profile()
			over.boostersThisWeek = 99
			over.cratesThisWeek = 42
			out = ProfileSanitize.sanitize(over)
			expect(out.boostersThisWeek).to.equal(99)
			expect(out.cratesThisWeek).to.equal(42)
		end)
	end)

	describe("pity (§9.3 crate counters)", function()
		it("falls back to a fresh default copy when pity is not a table", function()
			local profile = makeValidV3Profile()
			profile.pity = "junk"
			local out = ProfileSanitize.sanitize(profile)
			expect(out.pity.rollsSinceLegendary).to.equal(0)
			expect(out.pity.rollsSinceMythic).to.equal(0)
			expect(out.pity.totalCratesOpened).to.equal(0)
		end)

		it("floors each crate counter at 0 and keeps valid values", function()
			local profile = makeValidV3Profile()
			profile.pity.rollsSinceLegendary = "3"
			profile.pity.rollsSinceMythic = -1
			profile.pity.totalCratesOpened = true
			local out = ProfileSanitize.sanitize(profile)
			expect(out.pity.rollsSinceLegendary).to.equal(0)
			expect(out.pity.rollsSinceMythic).to.equal(0)
			expect(out.pity.totalCratesOpened).to.equal(0)
			profile.pity.rollsSinceLegendary = 0 / 0
			profile.pity.rollsSinceMythic = 0 / 0
			profile.pity.totalCratesOpened = 0 / 0
			out = ProfileSanitize.sanitize(profile)
			expect(out.pity.rollsSinceLegendary).to.equal(0)
			expect(out.pity.rollsSinceMythic).to.equal(0)
			expect(out.pity.totalCratesOpened).to.equal(0)
			expect(ProfileSanitize.sanitize(makeValidV3Profile()).pity.rollsSinceMythic).to.equal(34)
		end)
	end)

	describe("receiptLedger (§8.5 step 4)", function()
		it("drops non-string entries and keeps strings in order", function()
			local profile = makeValidV3Profile()
			profile.receiptLedger = { "receipt-a", 42, true, {}, "receipt-b" }
			local out = ProfileSanitize.sanitize(profile)
			expect(#out.receiptLedger).to.equal(2)
			expect(out.receiptLedger[1]).to.equal("receipt-a")
			expect(out.receiptLedger[2]).to.equal("receipt-b")
		end)

		it("caps at the LAST ProductCatalog.RECEIPT_LEDGER_CAP entries, newest kept", function()
			local cap = ProductCatalog.RECEIPT_LEDGER_CAP
			local profile = makeValidV3Profile()
			local stored = {}
			for i = 1, cap + 2 do
				table.insert(stored, "receipt" .. tostring(i))
			end
			profile.receiptLedger = stored
			local out = ProfileSanitize.sanitize(profile)
			expect(#out.receiptLedger).to.equal(cap)
			expect(out.receiptLedger[1]).to.equal("receipt3") -- oldest two dropped
			expect(out.receiptLedger[cap]).to.equal("receipt" .. tostring(cap + 2))
		end)

		it("falls back to an empty ledger when receiptLedger is not a table", function()
			local profile = makeValidV3Profile()
			profile.receiptLedger = "x" -- the exact corrupt shape the v3 block calls out
			expect(#ProfileSanitize.sanitize(profile).receiptLedger).to.equal(0)
		end)
	end)

	describe("lastSeen (v3 block)", function()
		it("coerces hostile/wrong-typed lastSeen to 0 — sanitize's output must be a fully-coerced Profile", function()
			-- sanitize's contract is to coerce EVERY field the schema carries.
			-- The reclaim-adopt path (ProfileService heartbeatJob → mergeInto)
			-- merges sanitize's output into the live session WITHOUT the
			-- load-time os.time() stamp, so a corrupt stored lastSeen that
			-- sanitize let through would reach the live session and poison
			-- the Day2Return gap arithmetic (os.time() - lastSeen).
			for _, hostile in { "1720000500", true, -1, 0 / 0 } do
				local profile = makeValidV3Profile()
				profile.lastSeen = hostile
				expect(ProfileSanitize.sanitize(profile).lastSeen).to.equal(0)
			end
			local profile = makeValidV3Profile()
			profile.lastSeen = nil
			expect(ProfileSanitize.sanitize(profile).lastSeen).to.equal(0)
		end)

		it("heals a string lastSeen carried through a DataStore JSON round trip", function()
			-- DataStore payloads are JSON: a hand-edited / older-version save
			-- can carry lastSeen as a JSON string. sanitize must floor it, not
			-- pass it through to the reclaim adopt.
			local serde = require("@lune/serde")
			local stored = serde.decode("json", '{"schemaVersion":3,"doubloons":25,"lastSeen":"1720000500"}')
			expect(ProfileSanitize.sanitize(stored).lastSeen).to.equal(0)
		end)

		it("keeps a valid lastSeen untouched (the load stamp overwrites it afterwards)", function()
			expect(ProfileSanitize.sanitize(makeValidV3Profile()).lastSeen).to.equal(1720000500)
		end)
	end)

	-- The session-lock/reclaim deep-merge pure core, extracted verbatim from
	-- src/server/ProfileService/init.luau (deepCopy / isArrayShaped /
	-- mergeInto) plus the isWriteSuspended pure core. This block lives in this
	-- registered spec (the only runnable home — src/tests/run.luau is the
	-- integrator's file and new spec files register separately): SessionMerge
	-- is pure Luau and required directly by Lune, same as ProfileData above.
	describe("session merge core (src/server/ProfileService/SessionMerge.luau)", function()
		local function sessionMerge(): any
			return require("../server/ProfileService/SessionMerge")
		end

		it("isArrayShaped: sequential 1..n arrays are true; holes, dicts, empties and non-tables are false", function()
			local isArrayShaped = sessionMerge().isArrayShaped
			expect(isArrayShaped({ "a", "b", "c" })).to.equal(true)
			expect(isArrayShaped({ 1, nil, 3 })).to.equal(false) -- hole: raw count < #t
			expect(isArrayShaped({ a = 1, b = 2 })).to.equal(false) -- dict
			expect(isArrayShaped({})).to.equal(false) -- empty: replace-with-{} semantics
			expect(isArrayShaped("junk")).to.equal(false)
			expect(isArrayShaped(nil)).to.equal(false)
			expect(isArrayShaped({ [1] = 1, [2] = 2, [0] = 0 })).to.equal(false) -- array + stray key
		end)

		it("deepCopy: clones nested tables without sharing structure; scalars pass through", function()
			local deepCopy = sessionMerge().deepCopy
			local nested = { a = { b = { c = 1 } }, arr = { 2, 3 }, n = 7, s = "x" }
			local copy = deepCopy(nested) :: any
			expect(copy ~= nested).to.equal(true)
			expect(copy.a ~= nested.a).to.equal(true)
			expect(copy.a.b ~= nested.a.b).to.equal(true)
			expect(copy.arr ~= nested.arr).to.equal(true)
			expect(copy.a.b.c).to.equal(1)
			expect(copy.arr[2]).to.equal(3)
			expect(copy.n).to.equal(7)
			expect(deepCopy(42)).to.equal(42)
			expect(deepCopy(nil)).never.to.be.ok()
		end)

		it(
			"mergeInto: dict-shaped subtrees keep the existing table's identity and adopt the incoming content",
			function()
				local mergeInto = sessionMerge().mergeInto
				local existing = { pity = { rollsSinceLegendary = 1, rollsSinceMythic = 2 }, doubloons = 10 }
				local incoming = { pity = { rollsSinceLegendary = 40, rollsSinceMythic = 2 }, doubloons = 99 }
				local pityRef = existing.pity
				mergeInto(existing :: { [any]: any }, incoming :: { [any]: any })
				expect(existing.pity).to.equal(pityRef) -- identity preserved: held references stay live
				expect(existing.pity.rollsSinceLegendary).to.equal(40)
				expect(existing.pity.rollsSinceMythic).to.equal(2)
				expect(existing.doubloons).to.equal(99)
			end
		)

		it("mergeInto: arrays and scalars replace wholesale; type mismatches replace too", function()
			local mergeInto = sessionMerge().mergeInto
			local existing = {
				treasureInventory = { { itemId = "pearl", count = 1 } },
				doubloons = 5,
				pity = { rollsSinceLegendary = 3 },
			}
			local incoming = {
				treasureInventory = { { itemId = "shell", count = 9 } },
				doubloons = 77,
				pity = "corrupt", -- type mismatch: existing dict replaced wholesale
			}
			mergeInto(existing :: { [any]: any }, incoming :: { [any]: any })
			expect(#existing.treasureInventory).to.equal(1)
			expect(existing.treasureInventory[1].itemId).to.equal("shell")
			expect(existing.treasureInventory[1].count).to.equal(9)
			expect(existing.doubloons).to.equal(77)
			expect(existing.pity).to.equal("corrupt")
		end)

		it("mergeInto: removal pass drops existing dict keys the incoming copy does not carry", function()
			local mergeInto = sessionMerge().mergeInto
			local existing = { pity = { rollsSinceLegendary = 1, rollsSinceMythic = 2 }, ghostField = true }
			local incoming = { pity = { rollsSinceLegendary = 5 }, doubloons = 1 }
			mergeInto(existing :: { [any]: any }, incoming :: { [any]: any })
			expect(existing.ghostField).never.to.be.ok()
			expect(existing.pity.rollsSinceMythic).never.to.be.ok()
			expect(existing.pity.rollsSinceLegendary).to.equal(5)
			expect(existing.doubloons).to.equal(1)
		end)

		it("mergeInto: the merged content is deep-copied — no structure shared with the incoming payload", function()
			local mergeInto = sessionMerge().mergeInto
			local existing = { pity = { rollsSinceLegendary = 1 } }
			local incoming = { pity = { rollsSinceLegendary = 9 } }
			mergeInto(existing :: { [any]: any }, incoming :: { [any]: any })
			expect(existing.pity ~= incoming.pity).to.equal(true)
			expect(existing.pity.rollsSinceLegendary).to.equal(9)
		end)

		it(
			"reclaim adopt: a sanitized store copy merges into the live profile — identity kept, weekly-cap inputs floored",
			function()
				local mergeInto = sessionMerge().mergeInto
				-- Simulate the other server's stored copy: a corrupt (negative)
				-- weekly counter sanitize must floor, plus adopted state.
				local stored = ProfileData.newProfile()
				stored.boostersThisWeek = -5
				stored.cratesThisWeek = 2
				stored.pity.rollsSinceLegendary = 40
				stored.daily.boardDay = 19500
				stored.daily.questIds = { "dig_three_cherry", "win_ambush", "jungle_wood" }
				local incoming = ProfileSanitize.sanitize(stored)
				expect(incoming.boostersThisWeek).to.equal(0) -- weekly-cap input floored before the adopt

				local live = ProfileData.newProfile()
				live.boostersThisWeek = 2
				live.upgrades.dockTier = 3
				local upgradesRef = live.upgrades
				local dailyRef = live.daily
				mergeInto(live :: { [any]: any }, incoming :: { [any]: any })
				expect(live.boostersThisWeek).to.equal(0) -- adopt-authoritative: incoming overwrites
				expect(live.cratesThisWeek).to.equal(2)
				expect(live.pity.rollsSinceLegendary).to.equal(40)
				expect(live.daily.boardDay).to.equal(19500)
				expect(#live.daily.questIds).to.equal(3)
				expect(live.upgrades).to.equal(upgradesRef) -- dict identity survives the adopt
				expect(live.daily).to.equal(dailyRef)
				-- Adopt-authoritative: the other server's sanitized copy overwrites
				-- even fields the live session had changed while the lock was lost
				-- (here dockTier 3 → the store's default 1). Content mirrors the
				-- store exactly; only identity is preserved.
				expect(live.upgrades.dockTier).to.equal(1)
			end
		)

		it("isWriteSuspended core: true exactly while a session is live, unclosed, and lockLost", function()
			local isWriteSuspended = sessionMerge().isWriteSuspended
			expect(isWriteSuspended(nil)).to.equal(false) -- loading / after kick
			expect(isWriteSuspended({ closed = false, lockLost = false })).to.equal(false)
			expect(isWriteSuspended({ closed = false, lockLost = true })).to.equal(true) -- writes suspended
			expect(isWriteSuspended({ closed = true, lockLost = true })).to.equal(false) -- session over
			expect(isWriteSuspended({ closed = true, lockLost = false })).to.equal(false)
		end)
	end)
end
