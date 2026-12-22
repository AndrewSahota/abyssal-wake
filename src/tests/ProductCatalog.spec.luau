--!strict
-- ProductCatalog spec (src/shared/ProductCatalog/init.luau).
-- Pure-Luau module: required directly by Lune.

local ProductCatalog = require("../shared/ProductCatalog")

local PRODUCT_TYPES = { cosmetic = true, booster = true, convenience = true, vip = true, crate = true }
local COSMETIC_SLOTS = {
	hullWrap = true,
	figurehead = true,
	sailEmblem = true,
	avatarTitle = true,
	particleWake = true,
	crewSkin = true,
	nameplate = true,
}
local CRATE_RARITIES = { common = true, rare = true, epic = true, legendary = true, mythic = true }

return function()
	describe("PRODUCTS", function()
		it("ships the 10 §8.2 products with unique ids", function()
			expect(#ProductCatalog.PRODUCTS).to.equal(10)
			local seen = {}
			for _, product in ProductCatalog.PRODUCTS do
				expect(seen[product.id]).never.to.be.ok()
				seen[product.id] = true
			end
		end)

		it("gives every product a positive integer price and a closed-union type", function()
			for _, product in ProductCatalog.PRODUCTS do
				expect(product.priceRobux > 0).to.equal(true)
				expect(product.priceRobux % 1).to.equal(0)
				expect(PRODUCT_TYPES[product.productType]).to.equal(true)
				expect(#product.name > 0).to.equal(true)
			end
		end)

		it("matches every cosmetic grant's slots to the closed slot union", function()
			for _, product in ProductCatalog.PRODUCTS do
				if product.grant.kind == "cosmetic" then
					for _, item in product.grant.items do
						expect(COSMETIC_SLOTS[item.slot]).to.equal(true)
						expect(#item.itemId > 0).to.equal(true)
					end
				end
			end
		end)

		it("never repeats a cosmetic itemId across grants (duplicates are worthless, §9.2)", function()
			local seen = {}
			for _, product in ProductCatalog.PRODUCTS do
				if product.grant.kind == "cosmetic" then
					for _, item in product.grant.items do
						expect(seen[item.itemId]).never.to.be.ok()
						seen[item.itemId] = true
					end
				end
			end
		end)

		it("keeps grant.kind consistent with productType", function()
			local expectedKinds = {
				cosmetic = "cosmetic",
				booster = "booster",
				vip = "vip",
				crate = "crate",
			}
			for _, product in ProductCatalog.PRODUCTS do
				local expected = expectedKinds[product.productType]
				if expected ~= nil then
					expect(product.grant.kind).to.equal(expected)
				else
					-- convenience: extraStorage or quickTravelWhistle
					expect(product.grant.kind == "extraStorage" or product.grant.kind == "quickTravelWhistle").to.equal(
						true
					)
				end
			end
		end)

		it("caps the booster with the BOOSTER_FINE_PRINT machinery", function()
			local finePrint = ProductCatalog.BOOSTER_FINE_PRINT
			expect(finePrint.multiplier).to.equal(1.5)
			expect(finePrint.durationSeconds).to.equal(3600)
			expect(finePrint.maxActive).to.equal(1)
			expect(finePrint.maxPerWeek).to.equal(3)
			for _, product in ProductCatalog.PRODUCTS do
				if product.id == "doubloonBooster" then
					expect(product.grant.multiplier).to.equal(finePrint.multiplier)
					expect(product.grant.durationSeconds).to.equal(finePrint.durationSeconds)
					expect(product.caps.maxActive).to.equal(finePrint.maxActive)
					expect(product.caps.maxPerWeek).to.equal(finePrint.maxPerWeek)
				end
			end
		end)

		it("caps lifetime/boat-bound SKUs (extraStorage and vip once per account; nameplate once per boat)", function()
			for _, product in ProductCatalog.PRODUCTS do
				if product.id == "extraStorageSlots" or product.id == "vipPass" then
					expect(product.caps.maxPerAccount).to.equal(1)
				elseif product.id == "boatNameplate" then
					expect(product.caps.maxPerBoat).to.equal(1)
				end
			end
		end)
	end)

	describe("grant integrity", function()
		it("gives every product a non-empty id that resolves back through getProduct", function()
			for _, product in ProductCatalog.PRODUCTS do
				expect(#product.id > 0).to.equal(true)
				expect(ProductCatalog.getProduct(product.id)).to.equal(product)
			end
			-- the crate is indexed alongside the §8.2 rows (PRODUCT_INDEX covers both)
			expect(ProductCatalog.getProduct(ProductCatalog.CRATE.id)).to.equal(ProductCatalog.CRATE)
		end)

		it("keeps the crate's grant.crateId equal to the crate's own id (one id, two fields)", function()
			expect(ProductCatalog.CRATE.grant.crateId).to.equal(ProductCatalog.CRATE.id)
		end)

		it("gives every booster grant a positive multiplier and duration", function()
			for _, product in ProductCatalog.PRODUCTS do
				if product.grant.kind == "booster" then
					expect(product.grant.multiplier > 0).to.equal(true)
					expect(product.grant.durationSeconds > 0).to.equal(true)
				end
			end
		end)

		it("gives the storage grant positive slots and the whistle a positive cooldown", function()
			for _, product in ProductCatalog.PRODUCTS do
				if product.grant.kind == "extraStorage" then
					expect(product.grant.baseSlots > 0).to.equal(true)
					expect(product.grant.slotDelta > 0).to.equal(true)
				elseif product.grant.kind == "quickTravelWhistle" then
					expect(product.grant.cooldownSeconds > 0).to.equal(true)
					expect(type(product.grant.harborDestinationsOnly)).to.equal("boolean")
				end
			end
		end)

		it("keeps the vip perks inside the closed §10.4 VipPerk union", function()
			local VIP_PERKS = { lounge = true, horn = true, firework = true, banner = true, storage = true }
			for _, product in ProductCatalog.PRODUCTS do
				if product.grant.kind == "vip" then
					expect(#product.grant.perks > 0).to.equal(true)
					for _, perk in product.grant.perks do
						expect(VIP_PERKS[perk]).to.equal(true)
					end
				end
			end
		end)
	end)

	describe("CRATE", function()
		it("sums the published odds to exactly 1 with a zero-weight terminal entry last", function()
			local odds = ProductCatalog.CRATE.odds
			expect(#odds).to.equal(6)
			local total = 0
			for i, entry in odds do
				if i < #odds then
					expect(entry.rarity).to.be.ok()
					expect(CRATE_RARITIES[entry.rarity]).to.equal(true)
					expect(#entry.itemId > 0).to.equal(true)
					expect(COSMETIC_SLOTS[entry.slot]).to.equal(true)
					expect(CRATE_RARITIES[entry.voucherRarity]).to.equal(true)
				else
					-- Terminal "beyond the table" entry: §9.2's odds sum to exactly 1.
					expect(entry.rarity).never.to.be.ok()
					expect(entry.itemId).never.to.be.ok()
					expect(entry.slot).never.to.be.ok()
					expect(entry.weight).to.equal(0)
				end
				total += entry.weight
			end
			expect(total).to.be.near(1, 1e-9)
		end)

		it("publishes strictly descending weights down the rarity ladder", function()
			local odds = ProductCatalog.CRATE.odds
			for i = 2, #odds - 1 do
				expect(odds[i - 1].weight > odds[i].weight).to.equal(true)
			end
		end)

		it("pity-forces legendary at 60 and mythic at the ≤120 ceiling", function()
			expect(ProductCatalog.CRATE.legendaryForcedAt).to.equal(60)
			expect(ProductCatalog.CRATE.mythicForcedAt).to.equal(120)
			expect(ProductCatalog.CRATE.legendaryForcedAt < ProductCatalog.CRATE.mythicForcedAt).to.equal(true)
		end)

		it("stays behind a default-off config flag at launch (§17 Q2)", function()
			expect(ProductCatalog.CRATE.surfacedAtLaunch).to.equal(false)
		end)

		it("caps crate purchases at 3/week like the booster cap machinery", function()
			expect(ProductCatalog.CRATE.caps.maxPerWeek).to.equal(3)
		end)
	end)

	describe("PRODUCT_INDEX", function()
		it("indexes every PRODUCTS row plus the crate", function()
			expect(#ProductCatalog.PRODUCTS + 1).to.equal(11)
			for _, product in ProductCatalog.PRODUCTS do
				expect(ProductCatalog.PRODUCT_INDEX[product.id]).to.equal(product)
			end
			expect(ProductCatalog.PRODUCT_INDEX[ProductCatalog.CRATE.id]).to.equal(ProductCatalog.CRATE)
		end)

		it("resolves receipt product ids and rejects unknown ones", function()
			expect(ProductCatalog.getProduct("hullWrapSingle")).to.equal(ProductCatalog.PRODUCT_INDEX.hullWrapSingle)
			expect(ProductCatalog.getProduct("captainsCosmeticCrate")).to.equal(ProductCatalog.CRATE)
			expect(ProductCatalog.getProduct("notARealProduct")).never.to.be.ok()
		end)
	end)

	describe("purchase constants", function()
		it("carries the §8.5 receipt-ledger and nameplate caps", function()
			expect(ProductCatalog.RECEIPT_LEDGER_CAP).to.equal(512)
			expect(ProductCatalog.NAMEPLATE_TEXT_CAP_CHARS).to.equal(20)
		end)
	end)

	describe("freezing", function()
		it("freezes the outer catalog tables", function()
			expect(table.isfrozen(ProductCatalog)).to.equal(true)
			expect(table.isfrozen(ProductCatalog.BOOSTER_FINE_PRINT)).to.equal(true)
			expect(table.isfrozen(ProductCatalog.PRODUCTS)).to.equal(true)
			expect(table.isfrozen(ProductCatalog.CRATE)).to.equal(true)
			expect(table.isfrozen(ProductCatalog.PRODUCT_INDEX)).to.equal(true)
		end)
	end)
end
