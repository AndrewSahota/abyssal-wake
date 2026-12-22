--!strict
-- ProductCatalog — the frozen M5 monetization catalog (SPEC-M4-M5-LiveOps
-- §8/§9; §16 Shared layer). Dependency-free like ProfileData: no services,
-- no instances, no requires. The server validates every purchase against
-- these tables verbatim and invents no prices, no odds, no caps (CONTRACT
-- §3.2 policy); the client renders them (§8.5 step 1: the client can only
-- PROMPT a native purchase — it never grants, prices, or owns purchase
-- state).
--
-- ETHICS COVENANT pinned here so no consumer can miss it:
--   * Zero-stat-selling (§8.4): no product grants, boosts, or accelerates
--     damage, reload/fire rate, HP, speed, dig odds, quest payout rates
--     (outside the sanctioned capped booster), NPC strength, map-tier
--     access, or any progression gate. The §13 M5 gate diffs every grant
--     below against that list — a stat-bearing grant is a release blocker.
--   * ProcessReceipt NEVER changes the doubloon balance: no purchase path
--     fires DoubloonDelta (§8.5 step 5); crate duplicates compensate in
--     non-currency Style Vouchers (§9.2), never doubloons.
--   * Boosters multiply doubloon GAINS only (§8.3.1) — never dig loot-table
--     weights (published odds stay published, PROTOCOL §2.2), never drop
--     rates.
--   * Stock is unlimited everywhere — no scarcity, no urgency copy (§9.4,
--     PROTOCOL §2.2). The weekly caps below are spend ceilings on the
--     Friday 00:00 UTC events clock (§8.3.2), never stock limits.
--
-- Display strings here are per-item catalog data (the TREASURE_CATALOG
-- displayName / LiveOpsConfig EventDef.name precedent). The game-level name
-- renders ONLY from Branding (§15) — no game name appears in this file.

local ProductCatalog = {}

--------------------------------------------------------------------------------
-- Types
--------------------------------------------------------------------------------

-- Closed product-type union (§8.6/§12.3 PurchaseCompleted productType).
-- Mirrors the Telemetry Types.ProductType enum verbatim — dependency-free
-- Shared data cannot require Telemetry, so the two are kept in sync by pin.
export type ProductType = "cosmetic" | "booster" | "convenience" | "vip" | "crate"

-- Closed cosmetic equip-slot union, covering the §8.1 cosmetic vector
-- (hull wraps, figureheads, sail emblems, avatar titles, particle wakes,
-- crew uniform skins, boat nameplate). Mirrors the Telemetry Types.
-- CosmeticSlot enum — keep in sync.
export type CosmeticSlot =
	"hullWrap"
	| "figurehead"
	| "sailEmblem"
	| "avatarTitle" -- §8.1 names the class; no launch item equips it yet
	| "particleWake"
	| "crewSkin"
	| "nameplate"

-- Closed crate rarity union, in §9.2 table order. Mirrors the Telemetry
-- Types.CrateRarity enum — keep in sync.
export type CrateRarity = "common" | "rare" | "epic" | "legendary" | "mythic"

-- Closed VIP perk union, verbatim from §10.4 VipPerkUsed. Mirrors the
-- Telemetry Types.VipPerk enum — keep in sync.
export type VipPerk = "lounge" | "horn" | "firework" | "banner" | "storage"

-- One granted cosmetic. itemId is a server-defined catalog id: the §8.2
-- table names item CLASSES ("1 wrap"), so the concrete launch ids below are
-- the frozen launch set — TUNE AT PLAYTEST (re-skinning ids never touches
-- the product/odds structure). NOTE for the spec owner: §12.4 forbids
-- touching upgrades.figurehead (M3's doubloon figurehead track, SPEC-M3
-- §4.1), so §8.2's Robux figurehead equips through equippedCosmetics
-- instead; how the two figurehead tracks coexist on one boat model is a
-- MonetizationService/render decision this catalog does not make.
export type CosmeticItem = {
	itemId: string,
	slot: CosmeticSlot,
}

-- Grant descriptor, consumed verbatim by MonetizationService (§8.5 step 3:
-- cosmetic → owned list; booster → timer + weekly counter; VIP → flag;
-- storage → slot count; crate → one §9.2 roll).
export type ProductGrant =
	{ kind: "cosmetic", items: { CosmeticItem } }
	| { kind: "booster", multiplier: number, durationSeconds: number }
	| { kind: "extraStorage", baseSlots: number, slotDelta: number }
	| { kind: "quickTravelWhistle", cooldownSeconds: number, harborDestinationsOnly: boolean }
	| { kind: "vip", perks: { VipPerk }, includesQuickTravelWhistle: boolean }
	| { kind: "crate", crateId: string }

-- Purchase caps (§8.2 cap column + §9.2). nil = the cap does not apply.
-- Weekly counters reset on the Friday 00:00 UTC events clock (§8.3.2) —
-- LiveOpsConfig.EVENT_ROTATION is the single clock source; this file does
-- NOT restate it, so the two can never drift.
export type ProductCaps = {
	maxPerAccount: number?, -- lifetime per account (§8.2 "1 purchase"/"1 per account")
	maxPerWeek: number?, -- per account per week (§8.2 booster; §9.2 crate)
	maxPerBoat: number?, -- per boat (§8.2 nameplate "1 per boat")
	maxActive: number?, -- concurrent activations (§8.2 booster "max 1 active")
}

-- One PRODUCTS entry (§8.2 table, verbatim prices/types/grants/caps).
export type ProductDef = {
	id: string, -- server catalog id; PurchaseCompleted.productId (§8.6)
	name: string, -- display string, rendered from this config data (§15.3)
	productType: ProductType,
	priceRobux: number, -- TUNE AT PLAYTEST (§8.2)
	grant: ProductGrant,
	caps: ProductCaps,
}

--------------------------------------------------------------------------------
-- BOOSTER_FINE_PRINT — the §8.3 machinery as frozen constants, consumed
-- verbatim by MonetizationService:
--   1. multiplier applies to doubloon GAINS ONLY (§8.3.1) — never dig
--      loot-table weights, never drop rates.
--   2. the weekly cap resets on the Friday 00:00 UTC events clock (§8.3.2
--      — LiveOpsConfig.EVENT_ROTATION owns that clock).
--   3. remaining time is a REAL timer on an owned item (§8.3.3) — rendering
--      it is honest, not manufactured urgency.
--   4. boosters never stack: buying while active EXTENDS by 60 min, same
--      weekly cap (§8.3.4).
--   5. the 3/week cap doubles as the child-safety spend ceiling per young
--      account (§8.3.5).
--------------------------------------------------------------------------------

local BOOSTER_FINE_PRINT = {
	multiplier = 1.5, -- ×1.5 doubloon gains -- TUNE AT PLAYTEST (§8.2)
	durationSeconds = 3600, -- 60 min real time -- TUNE AT PLAYTEST (§8.2)
	maxActive = 1, -- max 1 active; never stacks (§8.3.4)
	maxPerWeek = 3, -- max 3 purchased/week/account (§8.2; §8.3.5)
}
ProductCatalog.BOOSTER_FINE_PRINT = BOOSTER_FINE_PRINT

--------------------------------------------------------------------------------
-- PRODUCTS — the §8.2 table, verbatim (10 products, all prices TUNE AT
-- PLAYTEST). The concrete cosmetic itemIds are the frozen launch set (§8.2
-- names item classes); duplicates are worthless (§9.2), so no grant ever
-- repeats an itemId.
--------------------------------------------------------------------------------

local PRODUCTS: { ProductDef } = {
	{
		id = "hullWrapSingle",
		name = "Hull Wrap",
		productType = "cosmetic",
		priceRobux = 79, -- §8.2
		grant = { kind = "cosmetic", items = { { itemId = "wrapHarborBlue", slot = "hullWrap" } } },
		caps = {}, -- unlimited stock always — no scarcity (§8.2; PROTOCOL §2.2)
	},
	{
		id = "hullWrapBundle",
		name = "Hull Wrap Bundle (3)",
		productType = "cosmetic",
		priceRobux = 199, -- §8.2
		grant = {
			kind = "cosmetic",
			items = {
				{ itemId = "wrapSunsetSail", slot = "hullWrap" },
				{ itemId = "wrapKrakenCoil", slot = "hullWrap" },
				{ itemId = "wrapPetalfall", slot = "hullWrap" },
			},
		},
		caps = {}, -- unlimited stock (§8.2)
	},
	{
		id = "figurehead",
		name = "Figurehead",
		productType = "cosmetic",
		priceRobux = 149, -- §8.2
		grant = { kind = "cosmetic", items = { { itemId = "figureheadGildedTide", slot = "figurehead" } } },
		caps = {}, -- unlimited stock (§8.2)
	},
	{
		id = "sailEmblem",
		name = "Sail Emblem",
		productType = "cosmetic",
		priceRobux = 49, -- §8.2
		grant = { kind = "cosmetic", items = { { itemId = "emblemKrakenMark", slot = "sailEmblem" } } },
		caps = {}, -- unlimited stock (§8.2)
	},
	{
		id = "crewSkinPack",
		name = "Crew Skin Pack",
		productType = "cosmetic",
		priceRobux = 99, -- §8.2
		grant = {
			kind = "cosmetic",
			items = {
				{ itemId = "skinHarborcoatBlue", slot = "crewSkin" },
				{ itemId = "skinHarborcoatRed", slot = "crewSkin" },
				{ itemId = "skinHarborcoatGold", slot = "crewSkin" },
				{ itemId = "skinHarborcoatGreen", slot = "crewSkin" },
			},
		},
		caps = {}, -- unlimited stock (§8.2)
	},
	{
		-- "Cosmetic (social)": the GRANT is the cosmetic slot; the nameplate's
		-- CUSTOM TEXT is deferred — §12.4 has NO nameplate-text field (locked
		-- open-question default; flagged for the spec owner). When text lands
		-- it must pass TextService:FilterStringAsync server-side with the
		-- ≤20-char cap BELOW applied BEFORE filtering; the stored artifact is
		-- the filtered result, never the raw input (§10.3.1/§10.3.2).
		id = "boatNameplate",
		name = "Boat Nameplate",
		productType = "cosmetic",
		priceRobux = 199, -- §8.2
		grant = { kind = "cosmetic", items = { { itemId = "nameplateBrass", slot = "nameplate" } } },
		caps = { maxPerBoat = 1 }, -- §8.2 "1 per boat"
	},
	{
		id = "doubloonBooster",
		name = "Doubloon Booster",
		productType = "booster",
		priceRobux = 49, -- §8.2
		grant = {
			kind = "booster",
			multiplier = BOOSTER_FINE_PRINT.multiplier, -- doubloon GAINS only (§8.3.1)
			durationSeconds = BOOSTER_FINE_PRINT.durationSeconds,
		},
		caps = {
			maxActive = BOOSTER_FINE_PRINT.maxActive,
			maxPerWeek = BOOSTER_FINE_PRINT.maxPerWeek,
		},
	},
	{
		-- §12.4 gap FLAGGED for the spec owner: no v3 field persists the
		-- purchased slot delta (the §12.4 list is exact/locked), and VIP's
		-- bundled +2 (§10.1 "shared with the standalone convenience SKU; VIP
		-- grants it once") has the same gap — MonetizationService needs a
		-- persistence/derivation decision; NOT solved here by touching the
		-- locked schema.
		id = "extraStorageSlots",
		name = "Extra Storage Slots (+2)",
		productType = "convenience",
		priceRobux = 99, -- §8.2
		grant = { kind = "extraStorage", baseSlots = 6, slotDelta = 2 }, -- 6 → 8 -- TUNE AT PLAYTEST base 6 (§8.2)
		caps = { maxPerAccount = 1 }, -- §8.2 "1 purchase"
	},
	{
		id = "quickTravelWhistle",
		name = "Harbor Quick-Travel Whistle",
		productType = "convenience",
		priceRobux = 149, -- §8.2
		grant = {
			kind = "quickTravelWhistle",
			cooldownSeconds = 120, -- §8.2 cap column -- TUNE AT PLAYTEST
			harborDestinationsOnly = true, -- §8.2 "harbor destinations only"
		},
		caps = {}, -- the §8.2 cap is a USE cooldown (grant above), not a purchase cap
	},
	{
		-- §17 Q4 locked default: the whistle ships BUNDLED with VIP — §8.2's
		-- VIP row and §10.1's perk table omit it, so it rides as a grant
		-- field (VipPerkUsed §10.4 has no "whistle" perk) — flagged for the
		-- spec owner.
		id = "vipPass",
		name = "VIP Pass",
		productType = "vip",
		priceRobux = 399, -- §8.2
		grant = {
			kind = "vip",
			perks = { "lounge", "horn", "firework", "banner", "storage" }, -- §10.1/§10.4 verbatim set
			includesQuickTravelWhistle = true, -- §17 Q4 locked default
		},
		caps = { maxPerAccount = 1 }, -- §8.2 "1 per account"
	},
}
ProductCatalog.PRODUCTS = PRODUCTS

--------------------------------------------------------------------------------
-- CRATE — the Captain's Cosmetic Crate (§9.1/§9.2): the game's ONLY paid
-- roll. The compliance machinery is fully frozen here, but §17 Q2's locked
-- default keeps it OFF the launch surface (surfacedAtLaunch = false):
-- direct-purchase cosmetics are the launch set; the crate panel ships behind
-- a default-off config flag. cratesThisWeek shares the booster's cap
-- machinery, child-safety rationale and Friday 00:00 UTC clock (§9.2,
-- §8.3.2/§8.3.5); no crate path ever fires DoubloonDelta (§8.5 step 5).
-- styleVouchers persists as a BARE count (§12.4) — per-voucher rarity
-- ceilings are NOT stored, so how the per-row voucherRarity bounds below
-- apply at redemption is a MonetizationService/spec-owner decision — flagged.
--------------------------------------------------------------------------------

-- One CRATE.odds entry — the DIG_WEIGHTS entry shape carried over (§9.2:
-- "ordered, first-hit-wins weighted table in the exact DIG_WEIGHTS style, so
-- the same roll primitive serves both; the terminal-entry convention carries
-- over"). The ARRAY order IS the roll order (DAILY_QUEST_SLOTS convention):
-- consumers iterate it in order, never hash iteration. rarity = nil is the
-- TERMINAL entry, weight = the remainder 1 − Σ(published odds).
export type CrateOddsEntry = {
	rarity: CrateRarity?, -- nil ONLY for the terminal entry
	itemId: string?, -- granted cosmetic id; nil only for the terminal entry
	slot: CosmeticSlot?, -- nil only for the terminal entry
	weight: number, -- probability, e.g. mythic = 0.001 (§9.2)
	voucherRarity: CrateRarity?, -- duplicate pays 1 Style Voucher, redeemable up to this rarity or lower (§9.2); nil on terminal
}

export type CrateDef = ProductDef & {
	odds: { CrateOddsEntry }, -- ordered, first-hit-wins; terminal entry last
	legendaryForcedAt: number, -- rollsSinceLegendary >= this ⇒ forced Legendary-or-better -- TUNE AT PLAYTEST (§9.3.3; Legendary consumed, Mythic counter keeps climbing)
	mythicForcedAt: number, -- rollsSinceMythic >= this ⇒ forced Mythic — the protocol's ≤120 guarantee (§9.3.4)
	surfacedAtLaunch: boolean, -- §17 Q2 locked default: machinery built, NOT surfaced at launch
}

local CRATE: CrateDef = {
	id = "captainsCosmeticCrate",
	name = "Captain's Cosmetic Crate",
	productType = "crate",
	priceRobux = 149, -- TUNE AT PLAYTEST (§9.1)
	grant = { kind = "crate", crateId = "captainsCosmeticCrate" },
	caps = { maxPerWeek = 3 }, -- §9.2: capped 3 purchases/week/account (§8.3.2/§8.3.5 machinery)
	odds = {
		-- §9.2 table verbatim (odds + duplicate compensation). Concrete
		-- itemIds are the frozen launch set — the §9.2 table names item
		-- CLASSES (common hull wrap / rare sail emblem / epic figurehead /
		-- legendary particle wake / mythic golden figurehead) — TUNE AT
		-- PLAYTEST.
		{
			rarity = "common",
			itemId = "wrapDriftwood",
			slot = "hullWrap",
			weight = 0.60,
			voucherRarity = "common",
		},
		{
			rarity = "rare",
			itemId = "emblemCompassRose",
			slot = "sailEmblem",
			weight = 0.25,
			voucherRarity = "rare",
		},
		{
			rarity = "epic",
			itemId = "figureheadAbyssGaze",
			slot = "figurehead",
			weight = 0.10,
			voucherRarity = "epic",
		},
		{
			rarity = "legendary",
			itemId = "wakeKrakenInk",
			slot = "particleWake",
			weight = 0.049,
			voucherRarity = "legendary",
		},
		{
			rarity = "mythic",
			itemId = "goldenFigurehead",
			slot = "figurehead",
			weight = 0.001,
			voucherRarity = "mythic",
		},
		{
			-- Terminal "beyond the table" entry: rarity = nil, weight =
			-- 1 − Σ(odds above) = 0, because §9.2's odds sum to exactly 1.
			-- Keep the sum at exactly 1 on any re-tune — a paid roll must
			-- always land a rarity; the terminal entry exists so the same
			-- first-hit-wins primitive as DIG_WEIGHTS serves this table.
			rarity = nil,
			itemId = nil,
			slot = nil,
			weight = 0,
			voucherRarity = nil,
		},
	},
	legendaryForcedAt = 60, -- §9.3.3 -- TUNE AT PLAYTEST
	mythicForcedAt = 120, -- §9.3.4 hard ceiling — pity changes which item a roll yields, never the published odds board (§9.3.5)
	surfacedAtLaunch = false, -- §17 Q2 locked default
}
ProductCatalog.CRATE = CRATE

--------------------------------------------------------------------------------
-- PURCHASE CONSTANTS — §8.5 frozen tunables the catalog owns (the frozen
-- purchase-constants home), consumed by MonetizationService.
--------------------------------------------------------------------------------

-- RECEIPT_LEDGER_CAP sizing (audit #8 ledger cap): 512 × ~40-byte receipt
-- ids ≈ 20 KB worst case per profile. Eviction is bounded by this cap
-- constant, but the churn horizon is NOT: five products carry no purchase
-- cap (hullWrapSingle/hullWrapBundle, figurehead, sailEmblem, crewSkinPack,
-- quickTravelWhistle — unlimited stock, §8.2/§9.4), so a player can append
-- receipts indefinitely and the "oldest id drops" horizon is unbounded.
-- Worst-case size stays ~20 KB at 512 regardless of purchase rate —
-- predictable and DataStore-safe.
ProductCatalog.RECEIPT_LEDGER_CAP = 512 -- last N ReceiptIds kept per profile -- TUNE AT PLAYTEST (§8.5 step 4)
ProductCatalog.NAMEPLATE_TEXT_CAP_CHARS = 20 -- applied BEFORE filtering (§10.3.2); text storage itself is DEFERRED — §12.4 has no nameplate-text field (see the boatNameplate product)

--------------------------------------------------------------------------------
-- PRODUCT_INDEX — id → def lookup covering the §8.2 table AND the §9.1
-- crate, built once here so receipt validation (§8.5 step 2: "validate the
-- product id is in the catalog") can never disagree with the frozen tables.
--------------------------------------------------------------------------------

local PRODUCT_INDEX: { [string]: ProductDef } = {}
for _, product in PRODUCTS do
	PRODUCT_INDEX[product.id] = product
end
PRODUCT_INDEX[CRATE.id] = CRATE
ProductCatalog.PRODUCT_INDEX = PRODUCT_INDEX

-- Catalog membership for receipt validation (§8.5 step 2). Returns the
-- frozen def (a PRODUCTS row or the CRATE) or nil for an unknown id.
function ProductCatalog.getProduct(productId: string): ProductDef?
	return PRODUCT_INDEX[productId]
end

--------------------------------------------------------------------------------
-- Freezing — constants are read-only from every consumer (same shallow-
-- freeze policy as ProfileData/LiveOpsConfig: outer tables frozen at the top
-- level, entry tables read-only by convention — consumers must not mutate
-- them).
--------------------------------------------------------------------------------

table.freeze(ProductCatalog.BOOSTER_FINE_PRINT)
table.freeze(ProductCatalog.PRODUCTS)
table.freeze(ProductCatalog.CRATE)
table.freeze(ProductCatalog.PRODUCT_INDEX)
table.freeze(ProductCatalog)

return ProductCatalog
