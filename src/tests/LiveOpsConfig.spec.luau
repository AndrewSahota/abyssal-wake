-- LiveOpsConfig spec (src/shared/LiveOpsConfig/init.luau).
-- Pure-Luau module: required directly by Lune.

local LiveOpsConfig = require("../shared/LiveOpsConfig")
local ProductCatalog = require("../shared/ProductCatalog")

-- The closed §6.3 modifier-kind union, VERBATIM — the PC2 Lane A2 events
-- (goldenCurrent/fleetSurge, COORDINATION.md C-8 — flagged for spec §6.3)
-- reuse it instead of growing it (the consumer services are frozen by the
-- A2 fix constraints, so no new application site can come online; see the
-- FLAG note in LiveOpsConfig). This is pinned as the EXACT set below so a
-- dig loot-table weight kind can never be added to LiveOpsConfig without
-- this spec failing first (§6.4 step 3 hard rule / PROTOCOL §2.2).
local MODIFIER_KINDS = {
	saleMultiplier = true,
	krakenChanceMultiplier = true,
	krakenLootTierBump = true,
	pirateChanceMultiplier = true,
	pirateLootMultiplier = true,
}

local MODIFIER_KIND_COUNT = 5

-- Additive kinds (offsets, not multipliers): value ≥ 0, not ≥ 1. Mirrors
-- LiveOpsService's ADDITIVE_KINDS (kept in sync by hand there).
local ADDITIVE_KINDS = {
	krakenLootTierBump = true,
}

-- Cosmetic itemIds in the frozen catalogs (PRODUCTS cosmetic grants + CRATE
-- odds) — per-event reward overrides (PC2 Lane A2) must draw from EXISTING
-- ids; none may be invented.
local frozenCatalogCosmeticIds = {}
for _, product in ProductCatalog.PRODUCTS do
	if product.grant ~= nil and product.grant.kind == "cosmetic" then
		for _, item in product.grant.items do
			frozenCatalogCosmeticIds[item.itemId] = true
		end
	end
end
for _, entry in ProductCatalog.CRATE.odds do
	if entry.itemId ~= nil then
		frozenCatalogCosmeticIds[entry.itemId] = true
	end
end

-- Equip slot for the same catalog ids (PRODUCTS cosmetic grants + CRATE odds
-- rows — the same verbatim index MonetizationService builds at init.luau
-- :336-348 and LiveOpsService's grant path re-derives): an event reward
-- override must be an EQUIPPABLE catalog cosmetic. LiveOpsService
-- grantEventReward delivers catalog-backed overrides as a §12.4
-- ownedCosmetics entry equippable via EquipCosmetic; an id WITHOUT a slot
-- would silently fall back to the marker-only RegattaFlag shape
-- (MonetizationService init.luau:330-335) — pinned out below so the gap the
-- PC2 review caught (real SKUs granted as invisible questFlags markers)
-- cannot reopen.
local frozenCatalogCosmeticSlots = {}
for _, product in ProductCatalog.PRODUCTS do
	if product.grant ~= nil and product.grant.kind == "cosmetic" then
		for _, item in product.grant.items do
			frozenCatalogCosmeticSlots[item.itemId] = item.slot
		end
	end
end
for _, entry in ProductCatalog.CRATE.odds do
	if entry.itemId ~= nil and entry.slot ~= nil then
		frozenCatalogCosmeticSlots[entry.itemId] = entry.slot
	end
end

return function()
	describe("EVENT_ROTATION", function()
		it("carries the Friday 00:00 UTC / 7-day window schedule", function()
			expect(LiveOpsConfig.EVENT_ROTATION.rotationWeekdayUtc).to.equal(5) -- Friday
			expect(LiveOpsConfig.EVENT_ROTATION.rotationHourUtc).to.equal(0)
			expect(LiveOpsConfig.EVENT_ROTATION.windowLengthDays).to.equal(7)
		end)
	end)

	describe("LAUNCH_EVENTS", function()
		it("ships the 6 rotating events (§6.3 four + PC2 Lane A2 two) with unique ids and display names", function()
			expect(#LiveOpsConfig.LAUNCH_EVENTS).to.equal(6)
			local seen = {}
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				expect(seen[event.id]).never.to.be.ok()
				seen[event.id] = true
				expect(#event.id > 0).to.equal(true)
				expect(#event.name > 0).to.equal(true)
			end
			-- The rotation must actually surface the PC2 events: they exist as
			-- rotation entries (array order is the rotation order).
			local ids = {}
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				ids[event.id] = true
			end
			expect(ids.goldenCurrent).to.equal(true)
			expect(ids.fleetSurge).to.equal(true)
		end)

		it("tags every event's harbor props with the repo PascalCase Event<Tag> convention", function()
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				expect(#event.propTags >= 1).to.equal(true)
				local expectedTag = "Event" .. event.id:sub(1, 1):upper() .. event.id:sub(2)
				expect(event.propTags[1]).to.equal(expectedTag)
			end
		end)

		it("stays inside the closed §6.3 modifier-kind union (PC2 reuses it — no dig loot-table weights)", function()
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				for _, modifier in event.modifiers do
					expect(MODIFIER_KINDS[modifier.kind]).to.equal(true)
					-- Multiplier kinds scale (≥ 1); additive kinds offset (≥ 0).
					if ADDITIVE_KINDS[modifier.kind] then
						expect(modifier.value >= 0).to.equal(true)
					else
						expect(modifier.value >= 1).to.equal(true)
					end
				end
			end
		end)

		it("pins the modifier-kind union to the EXACT allowed set (a dig-weight kind cannot slip in)", function()
			local used = {}
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				for _, modifier in event.modifiers do
					used[modifier.kind] = true
				end
			end
			-- Every used kind is in the pinned union…
			for kind in used do
				expect(MODIFIER_KINDS[kind]).to.equal(true)
			end
			-- …and the pinned union itself is exactly the §6.3 set (the PC2
			-- events reuse it — see the LiveOpsConfig FLAG note) —
			-- growing it requires a deliberate spec-evolution edit here, and
			-- no kind name carries a dig/loot-weight meaning (§6.4 step 3,
			-- PROTOCOL §2.2).
			local count = 0
			for kind in MODIFIER_KINDS do
				count += 1
				expect(kind:find("dig") == nil).to.equal(true)
				expect(kind:find("weight") == nil).to.equal(true)
			end
			expect(count).to.equal(MODIFIER_KIND_COUNT)
		end)

		it(
			"keeps goldenCurrent a single doubloon-GAIN multiplier on the plunder seam (never a booster surface)",
			function()
				for _, event in LiveOpsConfig.LAUNCH_EVENTS do
					if event.id == "goldenCurrent" then
						expect(#event.modifiers).to.equal(1)
						-- pirateLootMultiplier = the plunder doubloon yield
						-- (CombatService crate plunder) — a doubloon-GAIN seam the
						-- M5 booster never scales, so the §8.3.4 never-stacks rule
						-- holds by construction (see the LiveOpsConfig entry).
						expect(event.modifiers[1].kind).to.equal("pirateLootMultiplier")
						expect(event.modifiers[1].value).to.equal(1.5)
					end
				end
			end
		)

		it("keeps fleetSurge a bounded deep-band multiplier that cannot push the band odds past 1", function()
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				if event.id == "fleetSurge" then
					expect(#event.modifiers).to.equal(1)
					-- krakenChanceMultiplier = the deepKrakenBand kraken roll —
					-- the ONLY hostile roll in band water and the only
					-- encounter surface the frozen KrakenService exposes to
					-- live-ops (harbor is classified before the band, so the
					-- harbor zero-encounter invariant is untouched).
					expect(event.modifiers[1].kind).to.equal("krakenChanceMultiplier")
					-- Bounded elevation: strictly > 1 (the event must do
					-- something) and ≤ 2 — at the published 0.15 deep-band base
					-- (CombatData ENCOUNTER_ODDS.deepKrakenBand.kraken) the
					-- roll stays ≤ 0.30, far under the consumer's
					-- math.min(…, 1) clamp; ×1.33 ≈ the PC2 ask's "+5 pp"
					-- example (0.15 → ≈0.20).
					expect(event.modifiers[1].value > 1).to.equal(true)
					expect(event.modifiers[1].value <= 2).to.equal(true)
				end
			end
		end)

		it("keeps petalRegatta dressing-only (empty modifiers)", function()
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				if event.id == "petalRegatta" then
					expect(#event.modifiers).to.equal(0)
				end
			end
		end)

		it("carries the §6.3 + PC2 launch modifier values verbatim", function()
			local expected = {
				doubloonFestival = { saleMultiplier = 1.25 },
				krakenSeason = { krakenChanceMultiplier = 1.5, krakenLootTierBump = 1 },
				pirateArmada = { pirateChanceMultiplier = 1.5, pirateLootMultiplier = 1.5 },
				goldenCurrent = { pirateLootMultiplier = 1.5 },
				fleetSurge = { krakenChanceMultiplier = 1.33 },
			}
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				local wanted = expected[event.id]
				if wanted ~= nil then
					local actual = {}
					for _, modifier in event.modifiers do
						expect(actual[modifier.kind]).never.to.be.ok()
						actual[modifier.kind] = modifier.value
					end
					for kind, value in wanted do
						expect(actual[kind]).to.equal(value)
					end
				end
			end
		end)
	end)

	describe("PARTICIPATION_REWARD", function()
		it("requires 3 event days — inside one 7-day window — and pays a cosmetic id", function()
			expect(LiveOpsConfig.PARTICIPATION_REWARD.requiredDays).to.equal(3)
			expect(LiveOpsConfig.PARTICIPATION_REWARD.requiredDays <= LiveOpsConfig.EVENT_ROTATION.windowLengthDays).to.equal(
				true
			)
			expect(#LiveOpsConfig.PARTICIPATION_REWARD.rewardItemId > 0).to.equal(true)
			expect(LiveOpsConfig.PARTICIPATION_REWARD.rewardItemId).to.equal("RegattaFlag")
		end)
	end)

	describe("per-event participation rewards (PC2 Lane A2)", function()
		it("uses only EXISTING frozen-catalog cosmetic ids — none invented", function()
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				if event.rewardItemId ~= nil then
					expect(frozenCatalogCosmeticIds[event.rewardItemId]).to.equal(true)
				end
			end
		end)

		it(
			"grants every override reward as an EQUIPPABLE catalog cosmetic (ownedCosmetics delivery, not a marker-only id)",
			function()
				for _, event in LiveOpsConfig.LAUNCH_EVENTS do
					if event.rewardItemId ~= nil then
						-- A catalog slot must exist for every override id: the
						-- grant lands in profile.ownedCosmetics (LiveOpsService
						-- grantEventReward) and EquipCosmetic re-resolves the slot
						-- from the frozen catalog (MonetizationService
						-- init.luau:902-918). Only RegattaFlag — the GLOBAL default,
						-- not an override — keeps the flagged marker-only shape.
						expect(frozenCatalogCosmeticSlots[event.rewardItemId] ~= nil).to.equal(true)
					end
				end
			end
		)

		it("keeps override day counts inside one window (1..windowLengthDays)", function()
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				if event.rewardDays ~= nil then
					expect(event.rewardDays >= 1).to.equal(true)
					expect(event.rewardDays <= LiveOpsConfig.EVENT_ROTATION.windowLengthDays).to.equal(true)
				end
			end
		end)

		it("carries the PC2 event overrides verbatim", function()
			local overrides = {}
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				if event.rewardItemId ~= nil or event.rewardDays ~= nil then
					overrides[event.id] = { itemId = event.rewardItemId, days = event.rewardDays }
				end
			end
			local overrideCount = 0
			for _ in overrides do
				overrideCount += 1
			end
			expect(overrideCount).to.equal(2)
			expect(overrides.goldenCurrent.itemId).to.equal("figureheadGildedTide")
			expect(overrides.goldenCurrent.days).to.equal(3)
			expect(overrides.fleetSurge.itemId).to.equal("emblemKrakenMark")
			expect(overrides.fleetSurge.days).to.equal(3)
		end)

		it("leaves the §6.3 launch events on the global default reward", function()
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				if
					event.id == "doubloonFestival"
					or event.id == "krakenSeason"
					or event.id == "petalRegatta"
					or event.id == "pirateArmada"
				then
					expect(event.rewardItemId).never.to.be.ok()
					expect(event.rewardDays).never.to.be.ok()
				end
			end
		end)
	end)

	describe("REGION_DROP_TEMPLATE", function()
		it("keeps an inert 14-day post-launch cadence with sane ranges", function()
			local template = LiveOpsConfig.REGION_DROP_TEMPLATE
			expect(template.cadenceDays).to.equal(14)
			expect(template.padSizeStudsMin <= template.padSizeStudsMax).to.equal(true)
			expect(template.taskSiteCountMin <= template.taskSiteCountMax).to.equal(true)
			expect(template.landmarkHeightStudsMin >= 40).to.equal(true)
		end)
	end)

	describe("freezing", function()
		it("freezes the outer config tables", function()
			expect(table.isfrozen(LiveOpsConfig)).to.equal(true)
			expect(table.isfrozen(LiveOpsConfig.EVENT_ROTATION)).to.equal(true)
			expect(table.isfrozen(LiveOpsConfig.LAUNCH_EVENTS)).to.equal(true)
			expect(table.isfrozen(LiveOpsConfig.PARTICIPATION_REWARD)).to.equal(true)
			expect(table.isfrozen(LiveOpsConfig.REGION_DROP_TEMPLATE)).to.equal(true)
		end)
	end)
end
