--!strict
-- ProfileData spec (src/shared/ProfileData/init.luau).
-- Pure-Luau module: required directly by Lune.

local ProfileData = require("../shared/ProfileData")

-- A minimal v1-shaped payload (CONTRACT.md §1, pre-M3): exactly the fields
-- v1 carried, no §2.2 (v2) and no §12.4 (v3) fields.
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

return function()
	describe("newProfile", function()
		it("returns the frozen v3 default shape", function()
			local profile = ProfileData.newProfile()
			expect(profile.schemaVersion).to.equal(3)
			expect(profile.doubloons).to.equal(25)
			expect(profile.upgrades.boatTier).to.equal(1)
			expect(profile.upgrades.sailsTier).to.equal(0)
			expect(profile.upgrades.cannonTier).to.equal(0)
			expect(profile.upgrades.crewLevel).to.equal(0)
			expect(profile.upgrades.dockTier).to.equal(1) -- §2.2: dock starts at 1
			expect(profile.upgrades.ramTier).to.equal(0)
			expect(profile.upgrades.museumWing).to.equal(0)
			expect(profile.upgrades.crewQuarters).to.equal(0)
			expect(profile.upgrades.figurehead).to.equal("none")
			expect(profile.vip).to.equal(false)
			expect(profile.styleVouchers).to.equal(0)
			expect(profile.lastSeen).to.equal(0)
		end)

		it("clones nested state so two profiles never share tables", function()
			local a = ProfileData.newProfile()
			local b = ProfileData.newProfile()
			a.treasureInventory[1] = { itemId = "pearl", count = 1 }
			a.daily.questIds[1] = "dig_three_cherry"
			a.daily.progress["dig_three_cherry"] = 1
			a.daily.claimed["dig_three_cherry"] = true
			expect(#b.treasureInventory).to.equal(0)
			expect(#b.daily.questIds).to.equal(0)
			expect(b.daily.progress["dig_three_cherry"]).never.to.be.ok()
			expect(b.daily.claimed["dig_three_cherry"]).never.to.be.ok()
			expect(#a.daily.questIds).to.equal(1)
		end)
	end)

	describe("migrate", function()
		it("steps a v1 profile through v2 to v3 in one pass", function()
			local profile = ProfileData.migrate(makeV1Profile())
			expect(profile.schemaVersion).to.equal(3)
		end)

		it("backfills the v2 §2.2 fields with their defaults", function()
			local profile = ProfileData.migrate(makeV1Profile())
			expect(profile.upgrades.ramTier).to.equal(0)
			expect(profile.upgrades.dockTier).to.equal(1)
			expect(profile.upgrades.museumWing).to.equal(0)
			expect(profile.upgrades.crewQuarters).to.equal(0)
			expect(profile.upgrades.figurehead).to.equal("none")
			expect(profile.figureheadsOwned).to.be.a("table")
			expect(profile.pityCounters).to.be.a("table")
			expect(profile.mapsOwned).to.be.a("table")
			expect(profile.collection).to.be.a("table")
			expect(profile.streakGraceLastDay).to.equal(0)
		end)

		it("backfills exactly the §12.4 v3 fields with their defaults", function()
			local profile = ProfileData.migrate(makeV1Profile())
			expect(profile.ownedCosmetics).to.be.a("table")
			expect(#profile.ownedCosmetics).to.equal(0)
			expect(profile.equippedCosmetics).to.be.a("table")
			expect(#profile.equippedCosmetics).to.equal(0)
			expect(profile.vip).to.equal(false)
			expect(profile.boosterActiveUntil).to.equal(0)
			expect(profile.boostersThisWeek).to.equal(0)
			expect(profile.cratesThisWeek).to.equal(0)
			expect(profile.styleVouchers).to.equal(0)
			expect(profile.pity).to.be.a("table")
			expect(profile.pity.rollsSinceLegendary).to.equal(0)
			expect(profile.pity.rollsSinceMythic).to.equal(0)
			expect(profile.pity.totalCratesOpened).to.equal(0)
			expect(profile.receiptLedger).to.be.a("table")
			expect(#profile.receiptLedger).to.equal(0)
			expect(profile.lastSeen).to.equal(0)
		end)

		it("touches nothing v1 while backfilling (doubloons, pre-carried tiers, loot, streaks)", function()
			local profile = ProfileData.migrate(makeV1Profile())
			expect(profile.doubloons).to.equal(25)
			expect(profile.upgrades.boatTier).to.equal(1)
			expect(profile.upgrades.sailsTier).to.equal(0)
			expect(profile.upgrades.cannonTier).to.equal(0)
			expect(profile.upgrades.crewLevel).to.equal(0)
			expect(profile.treasureInventory[1].itemId).to.equal("pearl")
			expect(profile.treasureInventory[1].count).to.equal(2)
			expect(profile.questFlags.beaconLit).to.equal(true)
			expect(profile.stats.digs).to.equal(7)
			expect(profile.stats.sells).to.equal(3)
			expect(profile.streakDays).to.equal(2)
			expect(profile.lastActiveDay).to.equal(19000)
		end)

		it("guards a hostile/wrong-typed schemaVersion (resets to 1) instead of throwing", function()
			-- 0 / 0 is NaN: a number for which `NaN < 1` is false, so an
			-- unguarded reset-to-1 test would let NaN through every
			-- version-stepped branch (schemaVersion < 2 / < 3 are false for
			-- NaN too) — a profile stuck at NaN would skip ALL future
			-- migration branches.
			for _, hostile in { "7", true, {}, -3, 0 / 0 } do
				local profile = makeV1Profile()
				profile.schemaVersion = hostile
				local ok, result = pcall(ProfileData.migrate, profile)
				expect(ok).to.equal(true)
				expect(result.schemaVersion).to.equal(3)
			end
		end)

		it("migrates a nil schemaVersion through both branches", function()
			local profile = makeV1Profile()
			profile.schemaVersion = nil
			expect(ProfileData.migrate(profile).schemaVersion).to.equal(3)
		end)

		it("steps a v2-shaped profile straight into the v3 branch", function()
			local profile = ProfileData.migrate(makeV1Profile())
			profile.ownedCosmetics = nil -- simulate a stored v2 payload
			profile.schemaVersion = 2
			local migrated = ProfileData.migrate(profile)
			expect(migrated.schemaVersion).to.equal(3)
			expect(#migrated.ownedCosmetics).to.equal(0)
			expect(migrated.doubloons).to.equal(25)
		end)
	end)

	describe("TREASURE_CATALOG", function()
		it("completes every entry with name, value, tier band and questKey", function()
			local tiers = { ["1"] = true, ["1-2"] = true, ["2-3"] = true, ["3"] = true }
			for itemId, def in ProfileData.TREASURE_CATALOG do
				expect(#def.displayName > 0).to.equal(true)
				expect(type(def.doubloonValue) == "number" and def.doubloonValue >= 0).to.equal(true)
				expect(tiers[def.tier]).to.equal(true)
				expect(type(def.questKey) == "boolean").to.equal(true)
				expect(#itemId > 0).to.equal(true)
			end
		end)

		it("makes questKey and doubloonValue == 0 the same set (gate items are never sellable)", function()
			for _, def in ProfileData.TREASURE_CATALOG do
				expect(def.questKey == (def.doubloonValue == 0)).to.equal(true)
			end
		end)

		it("keeps the M1 values byte-identical (shell 5, pearl 15, petalRelic 40)", function()
			expect(ProfileData.TREASURE_CATALOG.shell.doubloonValue).to.equal(5)
			expect(ProfileData.TREASURE_CATALOG.pearl.doubloonValue).to.equal(15)
			expect(ProfileData.TREASURE_CATALOG.petalRelic.doubloonValue).to.equal(40)
		end)
	end)

	describe("DIG_WEIGHTS", function()
		it("sums every site's roll table to exactly 1 with a nil-itemId terminal entry", function()
			for siteId, entries in ProfileData.DIG_WEIGHTS do
				local total = 0
				for i, entry in entries do
					expect(entry.weight >= 0 and entry.weight <= 1).to.equal(true)
					if i < #entries then
						expect(type(entry.itemId) == "string").to.equal(true)
					else
						expect(entry.itemId).never.to.be.ok() -- terminal "nothing dug"
					end
					total += entry.weight
				end
				expect(total).to.be.near(1, 1e-9)
				expect(#siteId > 0).to.equal(true)
			end
		end)

		it("only rolls items the treasure catalog knows", function()
			for _, entries in ProfileData.DIG_WEIGHTS do
				for _, entry in entries do
					if entry.itemId ~= nil then
						expect(ProfileData.TREASURE_CATALOG[entry.itemId]).to.be.ok()
					end
				end
			end
		end)

		it("keeps gather quest items out of every dig table (§7.2 closing note)", function()
			local gatherItems = { rareWood = true, spireFruit = true, beaconLens = true }
			for _, entries in ProfileData.DIG_WEIGHTS do
				for _, entry in entries do
					expect(gatherItems[entry.itemId]).never.to.be.ok()
				end
			end
		end)

		it("publishes the pity-tracked dig odds at or below the 2% registry threshold", function()
			expect(ProfileData.PITY_REGISTRY.tracked.serpentCrown).to.equal(true)
			expect(ProfileData.PITY_REGISTRY.tracked.emberCrown).to.equal(true)
			for _, entries in ProfileData.DIG_WEIGHTS do
				for _, entry in entries do
					if entry.itemId == "serpentCrown" or entry.itemId == "emberCrown" then
						expect(entry.weight <= 0.02).to.equal(true)
					end
				end
			end
		end)

		it("shares one roll table per island across its sites", function()
			local digWeights = ProfileData.DIG_WEIGHTS
			expect(digWeights.desert_wreck_a).to.equal(digWeights.desert_wreck_d)
			expect(digWeights.jungle_ruin_a).to.equal(digWeights.jungle_ruin_f)
			expect(digWeights.burnt_village_a).to.equal(digWeights.burnt_village_e)
		end)
	end)

	describe("PITY_REGISTRY", function()
		it("locks the ceiling at 120 with the forced hit one roll earlier", function()
			expect(ProfileData.PITY_REGISTRY.ceiling).to.equal(120)
			expect(ProfileData.PITY_REGISTRY.forcedAt).to.equal(119)
			expect(ProfileData.PITY_REGISTRY.forcedAt < ProfileData.PITY_REGISTRY.ceiling).to.equal(true)
		end)

		it("tracks exactly the three ≤2% items", function()
			local tracked = 0
			for itemId in ProfileData.PITY_REGISTRY.tracked do
				tracked += 1
				expect(ProfileData.TREASURE_CATALOG[itemId]).to.be.ok()
			end
			expect(tracked).to.equal(3)
		end)
	end)

	describe("SHOP_CATALOG", function()
		it("sells every ladder on one of the four frozen tracks", function()
			local tracks = { boat = true, combat = true, harbor = true, crew = true }
			for ladderId, ladder in ProfileData.SHOP_CATALOG do
				expect(tracks[ladder.track]).to.equal(true)
				expect(#ladderId > 0).to.equal(true)
			end
		end)

		it("chains every tier ladder's prereqTier to the previous row and prices tiers above 0", function()
			for _, ladder in ProfileData.SHOP_CATALOG do
				if ladder.tiers ~= nil then
					local previousTier = nil
					for i, row in ladder.tiers do
						expect(type(row.tier) == "number" and row.tier >= 0).to.equal(true)
						expect(row.cost >= 0).to.equal(true)
						if i > 1 then
							expect(row.cost > 0).to.equal(true) -- only the owned default is free
							expect(row.prereqTier).to.equal(previousTier)
						else
							expect(row.cost).to.equal(0)
						end
						for _, statValue in row.stats do
							expect(type(statValue) == "number" and statValue >= 0).to.equal(true)
						end
						previousTier = row.tier
					end
				end
			end
		end)

		it("locks boat tier 1's speed at 11 (MAX_SPEED, OQ-13)", function()
			expect(ProfileData.SHOP_CATALOG.boatTier.tiers[1].stats.speed).to.equal(11)
		end)

		it("keeps figurehead variants cosmetic-only (zero stats) with only 'none' free", function()
			for _, variant in ProfileData.SHOP_CATALOG.figurehead.variants do
				local statCount = 0
				for _ in variant.stats do
					statCount += 1
				end
				expect(statCount).to.equal(0)
				if variant.id == "none" then
					expect(variant.cost).to.equal(0)
				else
					expect(variant.cost > 0).to.equal(true)
				end
			end
		end)

		it("derives FIGUREHEAD_IDS from the variant set, including 'none'", function()
			for _, variant in ProfileData.SHOP_CATALOG.figurehead.variants do
				expect(ProfileData.FIGUREHEAD_IDS[variant.id]).to.equal(true)
			end
			expect(ProfileData.FIGUREHEAD_IDS.none).to.equal(true)
		end)
	end)

	describe("CHART_CATALOG / CHART_LADDER", function()
		it("orders the strict gate Desert → Jungle → Burnt with ascending costs", function()
			local ladder = ProfileData.CHART_LADDER
			expect(#ladder).to.equal(3)
			expect(ladder[1]).to.equal("desert_chart")
			expect(ladder[2]).to.equal("jungle_chart")
			expect(ladder[3]).to.equal("burnt_chart")
			expect(ProfileData.CHART_CATALOG.desert_chart.cost).to.equal(350)
			expect(ProfileData.CHART_CATALOG.jungle_chart.cost).to.equal(900)
			expect(ProfileData.CHART_CATALOG.burnt_chart.cost).to.equal(2000)
		end)

		it("gates chart purchases on questKey items the dig tables actually drop", function()
			for _, chartId in ProfileData.CHART_LADDER do
				local chart = ProfileData.CHART_CATALOG[chartId]
				expect(ProfileData.ISLAND_IDS[chart.islandId]).to.equal(true)
				if chart.keyItemId ~= nil then
					expect(chart.keyItemCount).to.equal(1)
					local keyDef = ProfileData.TREASURE_CATALOG[chart.keyItemId]
					expect(keyDef).to.be.ok()
					expect(keyDef.questKey).to.equal(true) -- can never have been sold
				else
					expect(chart.keyItemCount).to.equal(0)
				end
			end
		end)
	end)

	describe("DAILY_QUEST_CATALOG / DAILY_QUEST_SLOTS", function()
		it("keeps every quest reward inside the §9.3 40–150 band", function()
			for _, quest in ProfileData.DAILY_QUEST_CATALOG do
				expect(quest.reward >= 40 and quest.reward <= 150).to.equal(true)
				expect(quest.slot == "easy" or quest.slot == "medium" or quest.slot == "hard").to.equal(true)
				expect(#quest.objective > 0).to.equal(true)
				expect(#quest.source > 0).to.equal(true)
			end
		end)

		it("builds each rotation pool from the catalog without drift", function()
			-- DUAL-PC-MASTER-PLAN Phase 2: pools widened from {4, 3, 3}.
			local poolSizes = { easy = 7, medium = 6, hard = 6 }
			for slot, pool in ProfileData.DAILY_QUEST_SLOTS do
				expect(#pool).to.equal(poolSizes[slot])
				for _, questId in pool do
					local quest = ProfileData.DAILY_QUEST_CATALOG[questId]
					expect(quest).to.be.ok()
					expect(quest.slot).to.equal(slot)
				end
			end
		end)
	end)

	describe("DOUBLOON_SOURCES", function()
		it("declares each source once with a matching id field, closed kind and a named owner", function()
			for sourceId, def in ProfileData.DOUBLOON_SOURCES do
				expect(def.id).to.equal(sourceId)
				expect(def.kind == "add" or def.kind == "spend").to.equal(true)
				expect(#def.owner > 0).to.equal(true)
				expect(#def.addedIn > 0).to.equal(true)
			end
		end)
	end)

	describe("freezing", function()
		it("freezes the outer catalog tables (shared island roll tables make this load-bearing)", function()
			expect(table.isfrozen(ProfileData)).to.equal(true)
			expect(table.isfrozen(ProfileData.TREASURE_CATALOG)).to.equal(true)
			expect(table.isfrozen(ProfileData.DIG_WEIGHTS)).to.equal(true)
			expect(table.isfrozen(ProfileData.SHOP_CATALOG)).to.equal(true)
			expect(table.isfrozen(ProfileData.PITY_REGISTRY)).to.equal(true)
			expect(table.isfrozen(ProfileData.DEFAULT_PROFILE)).to.equal(true)
		end)
	end)
end
