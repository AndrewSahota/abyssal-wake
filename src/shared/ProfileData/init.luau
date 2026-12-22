--!strict
-- ProfileData — shared, dependency-free data for the Kraken Seas loop.
-- Contract: 01-Projects/kraken-seas/CONTRACT.md §1 (schema) and §2 module 2.
-- Source: port of 01-Projects/alchemy-alley/src/shared/ProfileData/init.luau,
-- reschema'd (coins → doubloons, seeds/blossoms/plots → upgrades +
-- treasureInventory + questFlags + stats). Pure data + tiny helpers only:
-- no services, no instances, no requires.
--
-- M3 (SPEC-M3 §2.5): the schema advances to v2 (§2.2) and the frozen
-- progression catalogs live here — TREASURE_CATALOG / DIG_WEIGHTS growth
-- (§7.1/§7.2), SHOP_CATALOG (§4), CHART_CATALOG (§5.2), DAILY_QUEST_CATALOG
-- (§9.2), PITY_REGISTRY (§7.4), the canonical DOUBLOON_SOURCES union (§11.3)
-- and the DAY_WAGES rates (§4.4). Consumers invent no odds and no prices:
-- server and client read these tables verbatim (CONTRACT §3.2 policy).
--
-- M5 (SPEC-M4-M5-LiveOps §12.4): the schema advances to v3 — the M5
-- monetization fields (ownedCosmetics, equippedCosmetics, vip, the booster/
-- crate weekly counters, styleVouchers, the crate pity table, receiptLedger,
-- lastSeen) join via a migrate branch APPENDED after M3's v2 branch, keyed
-- on schemaVersion < 3, backfilling exactly the §12.4 defaults and touching
-- nothing v1/v2.

local ProfileData = {}

--------------------------------------------------------------------------------
-- Types
--------------------------------------------------------------------------------

-- One entry of the treasureInventory array. Kept as an ARRAY of {itemId,
-- count} — never a dict — because DataStore dictionaries are lossy for
-- arbitrary keys; the array shape survives a round trip (CONTRACT.md §1).
export type TreasureStack = {
	itemId: string,
	count: number,
}

-- Persistent upgrade tiers. boatTier/sailsTier/cannonTier/crewLevel are
-- pre-carried from M1 (CONTRACT.md §1; defaults 1,0,0,0 — never change for
-- existing players); the M3 fields below are consumed by the §4 purchase
-- tracks (SPEC-M3 §2.2).
export type Upgrades = {
	boatTier: number,
	sailsTier: number,
	cannonTier: number,
	crewLevel: number,
	-- SPEC-M3 §2.2 (schema v2):
	ramTier: number, -- 0–2, combat track (§4.2)
	dockTier: number, -- 1–3, mooring slots + recall (§4.3)
	museumWing: number, -- 0–2, display capacity (§4.3/§8.2)
	crewQuarters: number, -- 0–3, NPC cap (§4.3/§4.4)
	figurehead: string, -- EQUIPPED figurehead id; cosmetic ONLY, zero stats (§2.1)
}

-- Daily layer state (SPEC-M3 §2.2/§9). boardDay/freeMapDay are UTC day
-- numbers: math.floor(os.time() / 86400), the same convention as
-- lastActiveDay (§9.1).
export type DailyState = {
	boardDay: number, -- day the current quest board was rolled (§9.2)
	questIds: { string }, -- the 3 rolled catalog ids; {} until the first roll
	progress: { [string]: number }, -- server-side counters only (§9.2 step 4)
	claimed: { [string]: true }, -- reward-granted markers
	freeMapDay: number, -- day the free marked chart is valid (§9.5)
	freeMapIsland: string, -- host islandId or "" (§2.4 closed set: ISLAND_IDS)
	freeMapUsed: boolean,
}

-- Day-wage dedup (SPEC-M3 §2.2/§4.4): the whole roster is hired per UTC day.
export type WagesState = {
	paidThroughDay: number,
}

-- Forgiving-streak repair offer (SPEC-M3 §2.2/§9.4).
export type StreakRepairState = {
	offerDay: number, -- day the repair-offer window opened
	previousStreak: number, -- streak value a paid repair restores
}

-- One entry of the ownedCosmetics array (SPEC-M4-M5-LiveOps §12.4). Kept as
-- an ARRAY of {itemId, acquiredAt} — never a dict — same DataStore
-- round-trip rule as TreasureStack (CONTRACT.md §1).
export type OwnedCosmetic = {
	itemId: string, -- ProductCatalog cosmetic id (§8.2/§9.2 launch set)
	acquiredAt: number, -- unix seconds (os.time() at grant, §8.5)
}

-- One entry of the equippedCosmetics array (SPEC-M4-M5-LiveOps §12.4):
-- ARRAY of {slot, itemId}. slot is a Telemetry CosmeticSlot value (§8.6);
-- M3's upgrades.figurehead doubloon track is NEVER touched by M5 cosmetics
-- (§12.4 "never touched" column).
export type EquippedCosmetic = {
	slot: string,
	itemId: string,
}

-- Crate pity counters (SPEC-M4-M5-LiveOps §9.3/§12.4). Distinct from the M3
-- dig-pity profile.pityCounters (§7.4) — both persist, neither subsumes the
-- other. Both roll counters increment BEFORE every crate roll (§9.3.2).
export type CratePityState = {
	rollsSinceLegendary: number, -- >= CRATE legendaryForcedAt ⇒ forced Legendary-or-better (§9.3.3)
	rollsSinceMythic: number, -- >= CRATE mythicForcedAt ⇒ forced Mythic (§9.3.4)
	totalCratesOpened: number, -- lifetime crate count (§9.3.1)
}

export type Profile = {
	schemaVersion: number,
	doubloons: number,
	upgrades: Upgrades,
	treasureInventory: { TreasureStack },
	questFlags: { [string]: true }, -- set semantics: presence = flag set
	-- Dialogue namespace (SPEC-DIALOGUE-SYSTEM §6): DialogueService writes
	-- `dlg:done:<npcId>:<actionId> = true` completion/idempotency flags into
	-- this set (plus any explicit action grantFlag). String-keyed, value
	-- always true — zero schema impact; sanitize already keeps any key.
	stats: {
		digs: number,
		sells: number,
	},
	streakDays: number,
	lastActiveDay: number, -- UTC day number: math.floor(os.time() / 86400)
	-- SPEC-M3 §2.2 additions (schema v2), set/counter semantics throughout:
	figureheadsOwned: { [string]: true }, -- OWNED purchasable figureheads (§4.1); "none" is implicit and never stored
	pityCounters: { [string]: number }, -- keyed ONLY by PITY_REGISTRY.tracked ids (§7.4)
	mapsOwned: { [string]: true }, -- chart ids per CHART_CATALOG (§5.2)
	collection: { [string]: true }, -- uniques donated to the museum (§8)
	daily: DailyState,
	wages: WagesState,
	streakRepair: StreakRepairState,
	streakGraceLastDay: number, -- once-per-7-days grace token (§9.4)
	-- SPEC-M4-M5-LiveOps §12.4 additions (schema v3). Grants arrive ONLY via
	-- ProcessReceipt (§8.5); ProcessReceipt never changes the doubloon
	-- balance, so no purchase path fires DoubloonDelta (§8.5 step 5).
	ownedCosmetics: { OwnedCosmetic }, -- array, DataStore-safe (§12.4)
	equippedCosmetics: { EquippedCosmetic }, -- array of {slot, itemId} (§12.4)
	vip: boolean, -- §8.2 VIP Pass; social-only boundary rules §10.1/§10.2
	boosterActiveUntil: number, -- unix seconds; 0 = none — a REAL timer (§8.3.3)
	boostersThisWeek: number, -- cap 3/week (§8.2/§8.3.2), Friday 00:00 UTC reset
	cratesThisWeek: number, -- cap 3/week (§9.2), same clock as events (§8.3.2)
	styleVouchers: number, -- §9.2 non-currency duplicate compensation (bare count)
	pity: CratePityState, -- §9.3 crate pity (distinct from pityCounters §7.4)
	receiptLedger: { string }, -- last RECEIPT_LEDGER_CAP (see ProductCatalog) ReceiptIds; idempotency (§8.5 step 4)
	lastSeen: number, -- unix seconds; backs Day2Return (SPEC-M5-Telemetry-Schema §1.2 row 6)
	crewBanner: string, -- VIP custom boat banner text (empty = none, Slice C0)
}

-- One entry of a DIG_WEIGHTS roll table. The terminal entry has itemId = nil
-- ("nothing dug"); its weight is the remainder 1 - Σ(other weights).
export type DigEntry = {
	itemId: string?, -- nil only for the terminal entry
	weight: number, -- probability, e.g. petalRelic = 0.05
}

-- SPEC-M3 §7.1 "Island tier": the source island's region-tier band (§6.4:
-- Cherry 1 · Desert 1–2 · Jungle 2–3 · Burnt 3), transcribed verbatim as a
-- closed string set ("1-2" = the spec's "1–2"). Display/reference data — no
-- M3 logic branches on it.
export type TreasureTier = "1" | "1-2" | "2-3" | "3"

-- Catalog value for one treasure item (TREASURE_CATALOG[itemId]).
export type TreasureDef = {
	displayName: string,
	doubloonValue: number, -- payout per unit when sold at the VendorStand; 0 for questKey items
	tier: TreasureTier, -- island tier band (§7.1)
	questKey: boolean, -- true = gate/quest item: never sellable (§5.2/§7.1), consumed by charts/quests
}

-- Purchase track of a SHOP_CATALOG ladder (SPEC-M3 §4): which stand sells it.
export type ShopTrack = "boat" | "combat" | "harbor" | "crew"

-- One tier row of a tiered SHOP_CATALOG ladder, e.g. SHOP_CATALOG.boatTier.tiers[2].
export type ShopTier = {
	tier: number, -- the tier this row grants
	cost: number, -- doubloons; 0 = the owned default tier (never purchased)
	prereqTier: number, -- tier of the same id that must be owned to buy this row
	stats: { [string]: number }, -- frozen stat payload, consumed verbatim (§2.5)
}

-- One row of the figurehead variant set (SHOP_CATALOG.figurehead.variants).
-- Cosmetic ONLY — stats is always empty (§2.1: zero-stat cosmetics, §4.1).
export type FigureheadVariant = {
	id: string, -- figurehead id: upgrades.figurehead enum + figureheadsOwned key
	cost: number, -- 0 for "none" (implicitly owned and never stored, §2.2)
	stats: { [string]: number },
}

-- CHART_CATALOG value (SPEC-M3 §5.2). Table iteration order is never relied
-- on: CHART_LADDER below fixes the strict gate order Desert → Jungle → Burnt.
export type ChartDef = {
	islandId: string,
	cost: number, -- TUNE AT PLAYTEST (§5.2)
	keyItemId: string?, -- gate item consumed by the purchase (§5.2); nil = none
	keyItemCount: number, -- 0 when keyItemId is nil, else 1
}

-- DAILY_QUEST_CATALOG value (SPEC-M3 §9.2). objective/source are descriptors
-- of the server-tracked counter and the server hook that reports it; the
-- client never reports quest progress (§9.2 step 4).
export type QuestSlot = "easy" | "medium" | "hard"
export type QuestDef = {
	slot: QuestSlot,
	objective: string,
	reward: number, -- doubloons, TUNE AT PLAYTEST (§9.3: 40–150 per quest)
	source: string, -- server event hook, verbatim from the §9.2 table
}

-- PITY_REGISTRY (SPEC-M3 §7.4): an item is pity-tracked iff its published
-- rate ≤ 2%. L11 locks the ceiling at 120.
export type PityRegistry = {
	ceiling: number, -- the guaranteed hit lands no later than this many rolls
	forcedAt: number, -- counter >= forcedAt ⇒ the roll is forced (§7.4 step 2)
	tracked: { [string]: true }, -- serpentCrown 1% · emberCrown 1% · krakenRelic 2%
}

-- DOUBLOON_SOURCES (SPEC-M3 §11.3): the one canonical DoubloonDelta source
-- union, with per-source kind and named owner. No later spec may re-declare
-- the enum; a new source is added here, once, with its owner. amount stays
-- the NEW total, never a delta (§11.3 rule 1); ProfileSync STRICTLY precedes
-- DoubloonDelta on every doubloon-changing path (PROTOCOL §5.1 covenant).
export type DoubloonSourceKind = "add" | "spend"
export type DoubloonSourceDef = {
	id: string, -- the source string fired as DoubloonDelta's 2nd argument
	kind: DoubloonSourceKind, -- add ⇒ reward chime; spend ⇒ coin-spend click (§11.4)
	owner: string, -- the named emitting service (§11.3 table)
	addedIn: string, -- milestone that introduced the source (§11.3)
}

--------------------------------------------------------------------------------
-- Treasure catalog — every itemId that may live in profile.treasureInventory
-- (CONTRACT.md §1 + SPEC-M3 §7.1). Sell payout = doubloonValue × stack count;
-- derived totals are never stored. questKey items (doubloonValue 0) are gate
-- or gather items: TradeService never sells them (§7.1), charts/quests
-- consume them (§5.2/§6.3).
-- §7.1: the M1 entries' existing values stay byte-identical
-- (pearl = 15, shell = 5, petalRelic = 40); they only gain tier/questKey.
--------------------------------------------------------------------------------

ProfileData.TREASURE_CATALOG = {
	shell = {
		displayName = "Seashell",
		doubloonValue = 5,
		tier = "1",
		questKey = false,
	},
	pearl = {
		displayName = "Pearl",
		doubloonValue = 15,
		tier = "1",
		questKey = false,
	},
	petalRelic = {
		displayName = "Petal Relic",
		doubloonValue = 40,
		tier = "1",
		questKey = false,
	},
	-- SPEC-M3 §7.1 — Desert (tier band 1–2). TUNE AT PLAYTEST (values).
	wreckScrap = {
		displayName = "Wreck Scrap",
		doubloonValue = 6,
		tier = "1-2",
		questKey = false,
	},
	desertGlass = {
		displayName = "Desert Glass",
		doubloonValue = 12,
		tier = "1-2",
		questKey = false,
	},
	skeletonMapPiece = {
		displayName = "Skeleton Map Piece",
		doubloonValue = 0,
		tier = "1-2",
		questKey = true, -- Jungle chart key (§5.1)
	},
	-- SPEC-M3 §7.1 — Jungle (tier band 2–3). TUNE AT PLAYTEST (values).
	ruinCoin = {
		displayName = "Ruin Coin",
		doubloonValue = 30,
		tier = "2-3",
		questKey = false,
	},
	jadeIdol = {
		displayName = "Jade Idol",
		doubloonValue = 80,
		tier = "2-3",
		questKey = false,
	},
	monkeyTotem = {
		displayName = "Monkey Totem",
		doubloonValue = 120,
		tier = "2-3",
		questKey = false,
	},
	serpentCrown = {
		displayName = "Serpent Crown",
		doubloonValue = 400,
		tier = "2-3",
		questKey = false, -- pity-tracked (§7.4)
	},
	rareWood = {
		displayName = "Rare Wood",
		doubloonValue = 0,
		tier = "2-3",
		questKey = true, -- gather quest (§6.3) — not in any dig table (§7.2)
	},
	spireFruit = {
		displayName = "Spire Fruit",
		doubloonValue = 0,
		tier = "2-3",
		questKey = true, -- gather quest (§6.3) — not in any dig table (§7.2)
	},
	lanternSigil = {
		displayName = "Lantern Sigil",
		doubloonValue = 0,
		tier = "2-3",
		questKey = true, -- Burnt chart key (§6.3)
	},
	-- SPEC-M3 §7.1 — Burnt (tier 3). TUNE AT PLAYTEST (values).
	ashGem = {
		displayName = "Ash Gem",
		doubloonValue = 45,
		tier = "3",
		questKey = false,
	},
	salvagePlate = {
		displayName = "Salvage Plate",
		doubloonValue = 65,
		tier = "3",
		questKey = false,
	},
	fireOpal = {
		displayName = "Fire Opal",
		doubloonValue = 150,
		tier = "3",
		questKey = false,
	},
	emberCrown = {
		displayName = "Ember Crown",
		doubloonValue = 500,
		tier = "3",
		questKey = false, -- pity-tracked (§7.4); first museum centerpiece (§8.4)
	},
	-- SPEC-M3 §7.1 — kraken domain (tier band 2–3). Value/tier defined here;
	-- the roll happens in M2's CombatData kraken loot table (KrakenService
	-- flips the weight to 2% and wires the pity counter in M3, §7.4).
	krakenRelic = {
		displayName = "Kraken Relic",
		doubloonValue = 450,
		tier = "2-3",
		questKey = false, -- pity-tracked (§7.4)
	},
	beaconLens = {
		displayName = "Beacon Lens",
		doubloonValue = 0,
		tier = "3",
		questKey = true, -- beacon multi-step (§6.3) — not in any dig table (§7.2)
	},
}

--------------------------------------------------------------------------------
-- Dig weights — ONE ordered weighted table per siteId, one roll per dig,
-- first hit wins (CONTRACT.md §1). IslandService consumes this table
-- verbatim; it invents no odds. Odds modifiers must multiply an entry's
-- `weight` only. The terminal entry (itemId = nil) covers everything
-- unrolled: weight = the remainder so the table always sums to 1.
--
-- SPEC-M3 §7.2: every site on an island indexes that island's table (keys
-- stay per-siteId; values are SHARED per island — the desert_wreck_*/… keys
-- all reference the same locals below, so a site never drifts from its
-- island's published odds). The three new island tables are TUNE AT
-- PLAYTEST; Cherry Blossom's table is unchanged (CONTRACT §3.2 verbatim).
-- Gather quest items (rareWood, spireFruit, beaconLens) are deliberately NOT
-- in any dig table: they drop from their named task interactions with
-- deterministic 1-per-task completion (§7.2 closing note).
--
-- CONSUMER WARNING (carried over from alchemy-alley PlotService fix): the
-- terminal entry has itemId = nil, so indexing a lookup map with it raises
-- "table index is nil" and kills the server boot. If you ever build an
-- itemId-keyed map from a roll table, guard each entry first:
--   if type(entry.itemId) == "string" then map[entry.itemId] = entry end
--------------------------------------------------------------------------------

-- Desert (sites desert_wreck_a..d, §7.2). TUNE AT PLAYTEST.
local DESERT_DIGS: { DigEntry } = {
	{
		itemId = "wreckScrap",
		weight = 0.45,
	},
	{
		itemId = "desertGlass",
		weight = 0.25,
	},
	{
		itemId = "skeletonMapPiece",
		weight = 0.08,
	},
	{
		-- Terminal "nothing dug" entry: itemId = nil, weight = 1 - Σ(weights).
		itemId = nil,
		weight = 0.22,
	},
}

-- Jungle (sites jungle_ruin_a..f, §7.2). serpentCrown is pity-tracked
-- (published 1% ≤ 2%, §7.4). TUNE AT PLAYTEST.
local JUNGLE_DIGS: { DigEntry } = {
	{
		itemId = "ruinCoin",
		weight = 0.40,
	},
	{
		itemId = "jadeIdol",
		weight = 0.18,
	},
	{
		itemId = "monkeyTotem",
		weight = 0.08,
	},
	{
		itemId = "serpentCrown",
		weight = 0.01,
	},
	{
		itemId = nil,
		weight = 0.33,
	},
}

-- Burnt (sites burnt_village_a..e, §7.2). emberCrown is pity-tracked
-- (published 1% ≤ 2%, §7.4). TUNE AT PLAYTEST.
local BURNT_DIGS: { DigEntry } = {
	{
		itemId = "ashGem",
		weight = 0.35,
	},
	{
		itemId = "salvagePlate",
		weight = 0.25,
	},
	{
		itemId = "fireOpal",
		weight = 0.12,
	},
	{
		itemId = "emberCrown",
		weight = 0.01,
	},
	{
		itemId = nil,
		weight = 0.27,
	},
}

ProfileData.DIG_WEIGHTS = {
	cherry_blossom = {
		{
			itemId = "shell",
			weight = 0.50,
		},
		{
			itemId = "pearl",
			weight = 0.30,
		},
		{
			itemId = "petalRelic",
			weight = 0.05,
		},
		{
			-- Terminal "nothing dug" entry: itemId = nil, weight = 1 - Σ(weights).
			itemId = nil,
			weight = 0.15,
		},
	},
	-- Desert (§7.2) — 4 depleting wreck sites (§6.3).
	desert_wreck_a = DESERT_DIGS,
	desert_wreck_b = DESERT_DIGS,
	desert_wreck_c = DESERT_DIGS,
	desert_wreck_d = DESERT_DIGS,
	-- Jungle (§7.2) — 6 ruin sites (§6.3).
	jungle_ruin_a = JUNGLE_DIGS,
	jungle_ruin_b = JUNGLE_DIGS,
	jungle_ruin_c = JUNGLE_DIGS,
	jungle_ruin_d = JUNGLE_DIGS,
	jungle_ruin_e = JUNGLE_DIGS,
	jungle_ruin_f = JUNGLE_DIGS,
	-- Burnt (§7.2) — 5 depleting village sites (§6.3).
	burnt_village_a = BURNT_DIGS,
	burnt_village_b = BURNT_DIGS,
	burnt_village_c = BURNT_DIGS,
	burnt_village_d = BURNT_DIGS,
	burnt_village_e = BURNT_DIGS,
}

--------------------------------------------------------------------------------
-- SHOP_CATALOG — the frozen four-track purchase ladder (SPEC-M3 §4.1–§4.4).
-- One shop stand ("Upgrade Shop", tag ShopStand) sells tracks boat/combat/
-- harbor; the crew track is sold at the Crew Quarters (CrewQuarters). The
-- client renders this table; the server validates against the same table
-- (§4, §2.5 — zero client authority). Every price/stat is TUNE AT PLAYTEST
-- except boatTier tier 1's speed, LOCKED at 11 (the code's MAX_SPEED,
-- BoatService/init.luau:54, canonical per SPEC-M2 §2 — OQ-13).
--
-- Shape: ladder ids are the profile/upgrade keys (the UpgradePurchased
-- upgradeId union, SPEC-M5 §1.4 + §14.1); each carries its track and either
-- `tiers` (ordered ladder rows) or, for figureheads, `variants` (a cosmetic
-- set, not a ladder). cost = 0 rows are the owned default tiers.
--------------------------------------------------------------------------------

ProfileData.SHOP_CATALOG = {
	-- §4.1 Track A — hulls (buying tier N replaces the hull; previous hull is
	-- retired, no refund). TUNE AT PLAYTEST except tier 1 speed (LOCKED 11).
	boatTier = {
		track = "boat",
		tiers = {
			-- Tier 1: owned at start; speed LOCKED at 11 (MAX_SPEED,
			-- BoatService/init.luau:54 — SPEC-M2 §2 canonical, OQ-13).
			{ tier = 1, cost = 0, prereqTier = 0, stats = { speed = 11, hullHp = 100 } },
			{ tier = 2, cost = 400, prereqTier = 1, stats = { speed = 13, hullHp = 150 } },
			{ tier = 3, cost = 1200, prereqTier = 2, stats = { speed = 15, hullHp = 220 } },
			{ tier = 4, cost = 3000, prereqTier = 3, stats = { speed = 17, hullHp = 320 } },
			{ tier = 5, cost = 6500, prereqTier = 4, stats = { speed = 20, hullHp = 450 } },
		},
	},
	-- §4.1 Track A — sails (effective speed = hull speed × (1 + bonus/100);
	-- tier 3 max effective speed 20 × 1.25 = 25 studs/s). TUNE AT PLAYTEST.
	sailsTier = {
		track = "boat",
		tiers = {
			{ tier = 0, cost = 0, prereqTier = 0, stats = { speedBonusPercent = 0 } },
			{ tier = 1, cost = 150, prereqTier = 0, stats = { speedBonusPercent = 8 } },
			{ tier = 2, cost = 400, prereqTier = 1, stats = { speedBonusPercent = 16 } },
			{ tier = 3, cost = 900, prereqTier = 2, stats = { speedBonusPercent = 25 } },
		},
	},
	-- §4.1 Track A — figureheads: cosmetic ONLY, zero stats (§2.1). "none" is
	-- implicitly owned and never stored in figureheadsOwned (§2.2). Buying a
	-- figurehead grants ownership AND equips it; re-equipping is free (§4.1).
	figurehead = {
		track = "boat",
		variants = {
			{ id = "none", cost = 0, stats = {} },
			{ id = "goldenKraken", cost = 300, stats = {} }, -- TUNE AT PLAYTEST
			{ id = "petalCrest", cost = 250, stats = {} }, -- TUNE AT PLAYTEST
			{ id = "sunSkull", cost = 250, stats = {} }, -- TUNE AT PLAYTEST
			{ id = "stormGull", cost = 300, stats = {} }, -- TUNE AT PLAYTEST
		},
	},
	-- §4.2 Track B — cannon tiers (consumed by M2 CombatService; M3 owns the
	-- purchase + schema). Doubloons ONLY — never Robux (§2.1/§3.3).
	-- TUNE AT PLAYTEST.
	cannonTier = {
		track = "combat",
		tiers = {
			-- Tier 0: owned — the SHIPPED M2 baseline (CombatData DAMAGE.direct /
			-- CANNON.cooldown). SPEC-M3 §4.2's printed 10/4.0 row contradicted the
			-- shipped tuning it calls the baseline; code wins (M2-BUILD-STATE §1
			-- frozen values), so tiers 1-4 are rescaled strictly above it.
			-- TUNE HERE AT PLAYTEST (flagged deviation for the spec owner).
			{ tier = 0, cost = 0, prereqTier = 0, stats = { damage = 25, reloadSeconds = 1.2 } },
			{ tier = 1, cost = 250, prereqTier = 0, stats = { damage = 30, reloadSeconds = 1.1 } },
			{ tier = 2, cost = 600, prereqTier = 1, stats = { damage = 38, reloadSeconds = 1.0 } },
			{ tier = 3, cost = 1500, prereqTier = 2, stats = { damage = 48, reloadSeconds = 0.9 } },
			{ tier = 4, cost = 3200, prereqTier = 3, stats = { damage = 60, reloadSeconds = 0.8 } },
		},
	},
	-- §4.2 Track B — ram (consumed by M2 CollisionService contact handler).
	-- selfDamagePercent = share of standard hull contact damage taken.
	-- Tier 0 has no ram: self-damage n/a, encoded 0. TUNE AT PLAYTEST.
	ramTier = {
		track = "combat",
		tiers = {
			-- Tier 0: owned (no ram).
			{ tier = 0, cost = 0, prereqTier = 0, stats = { ramDamage = 0, selfDamagePercent = 0 } },
			-- Tier 1: bow ram model appears. Tier 2: reinforced ram model.
			{ tier = 1, cost = 500, prereqTier = 0, stats = { ramDamage = 25, selfDamagePercent = 100 } },
			{ tier = 2, cost = 1400, prereqTier = 1, stats = { ramDamage = 45, selfDamagePercent = 75 } },
		},
	},
	-- §4.3 Track C — dock tier (mooring slots + recall bell cooldown; tier 3
	-- recall is instant ⇒ 0). TUNE AT PLAYTEST.
	dockTier = {
		track = "harbor",
		tiers = {
			-- Tier 1: owned (M1 geometry).
			{ tier = 1, cost = 0, prereqTier = 0, stats = { mooringSlots = 6, recallCooldownSeconds = 30 } },
			{ tier = 2, cost = 1200, prereqTier = 1, stats = { mooringSlots = 10, recallCooldownSeconds = 15 } },
			{ tier = 3, cost = 3500, prereqTier = 2, stats = { mooringSlots = 16, recallCooldownSeconds = 0 } },
		},
	},
	-- §4.3 Track C — museum wing (display capacity, §8.2; the harbor kiosk is
	-- open from day 1). centerpiecePlinth 1 = the Wing-2 legendary plinth
	-- (§8.4). TUNE AT PLAYTEST.
	museumWing = {
		track = "harbor",
		tiers = {
			-- Tier 0: owned (harbor kiosk).
			{ tier = 0, cost = 0, prereqTier = 0, stats = { displaySlots = 6, centerpiecePlinth = 0 } },
			{ tier = 1, cost = 1500, prereqTier = 0, stats = { displaySlots = 16, centerpiecePlinth = 0 } },
			{ tier = 2, cost = 4000, prereqTier = 1, stats = { displaySlots = 32, centerpiecePlinth = 1 } },
		},
	},
	-- §4.3 Track C — crew quarters (NPC hiring cap, consumed by §4.4).
	-- TUNE AT PLAYTEST.
	crewQuarters = {
		track = "harbor",
		tiers = {
			{ tier = 0, cost = 0, prereqTier = 0, stats = { npcCap = 0 } }, -- owned (no NPC hiring)
			{ tier = 1, cost = 800, prereqTier = 0, stats = { npcCap = 2 } },
			{ tier = 2, cost = 2000, prereqTier = 1, stats = { npcCap = 3 } },
			{ tier = 3, cost = 4500, prereqTier = 2, stats = { npcCap = 5 } },
		},
	},
	-- §4.4 Track D — crewLevel ladder (M3 owns the crew hire economy here,
	-- superseding M2's CrewMaster hire with grandfathering: crewLevel >= 1
	-- keeps level 1's meaning — OQ-14). Effective NPC cap =
	-- min(rosterSize, quarters npcCap). patchers/gunners fix the NPC fill-in
	-- composition (patcher first, then gunner — PLAN §5). TUNE AT PLAYTEST.
	crewLevel = {
		track = "crew",
		tiers = {
			-- Tier 0: owned (real players only).
			{ tier = 0, cost = 0, prereqTier = 0, stats = { rosterSize = 0, patchers = 0, gunners = 0 } },
			{ tier = 1, cost = 300, prereqTier = 0, stats = { rosterSize = 1, patchers = 1, gunners = 0 } },
			{ tier = 2, cost = 700, prereqTier = 1, stats = { rosterSize = 2, patchers = 1, gunners = 1 } },
			{ tier = 3, cost = 1500, prereqTier = 2, stats = { rosterSize = 3, patchers = 2, gunners = 1 } },
			{ tier = 4, cost = 2600, prereqTier = 3, stats = { rosterSize = 4, patchers = 2, gunners = 2 } },
			{ tier = 5, cost = 4000, prereqTier = 4, stats = { rosterSize = 5, patchers = 3, gunners = 2 } },
		},
	},
}

-- Closed figurehead id set (§4.1), DERIVED from SHOP_CATALOG.figurehead so
-- the shop ladder and the sanitizer can never disagree. Includes "none" (a
-- valid upgrades.figurehead value); figureheadsOwned additionally never
-- stores "none" (§2.2).
local FIGUREHEAD_IDS: { [string]: true } = {}
for _, variant in ProfileData.SHOP_CATALOG.figurehead.variants do
	FIGUREHEAD_IDS[variant.id] = true
end
ProfileData.FIGUREHEAD_IDS = FIGUREHEAD_IDS

--------------------------------------------------------------------------------
-- DAY_WAGES — day-wages per NPC per UTC day, paid at hire (SPEC-M3 §4.4).
-- The whole roster is hired with one action; UTC-day dedup via
-- wages.paidThroughDay. TUNE AT PLAYTEST.
--------------------------------------------------------------------------------

ProfileData.DAY_WAGES = {
	patcher = 40,
	gunner = 60,
}

--------------------------------------------------------------------------------
-- CHART_CATALOG — the frozen map-tier gate catalog (SPEC-M3 §5.2).
-- Purchase consumes keyItemCount × keyItemId from treasureInventory when
-- keyItemId is non-nil; key items are questKey and can never have been sold
-- (§5.2/§7.1). CHART_LADDER is the strict gate order — consumers iterate IT
-- for "prior chart owned" checks, never table iteration order.
-- TUNE AT PLAYTEST (costs).
--------------------------------------------------------------------------------

local CHART_CATALOG: { [string]: ChartDef } = {
	desert_chart = {
		islandId = "desert",
		cost = 350,
		keyItemId = nil,
		keyItemCount = 0,
	},
	jungle_chart = {
		islandId = "jungle",
		cost = 900,
		keyItemId = "skeletonMapPiece",
		keyItemCount = 1,
	},
	burnt_chart = {
		islandId = "burnt",
		cost = 2000,
		keyItemId = "lanternSigil",
		keyItemCount = 1,
	},
}
ProfileData.CHART_CATALOG = CHART_CATALOG

ProfileData.CHART_LADDER = { "desert_chart", "jungle_chart", "burnt_chart" }

--------------------------------------------------------------------------------
-- DAILY_QUEST_CATALOG — the frozen daily quest board pool (SPEC-M3 §9.2).
-- Rewards are TUNE AT PLAYTEST (§9.3: 40–150 per quest, 120–340/day across
-- the three slots). Progress increments arrive from server services only;
-- the client never reports progress (§9.2 step 4). Rewards are granted
-- automatically on completion with ProfileSync then DoubloonDelta(newTotal,
-- "quest") — §9.2 step 5, §5.1 covenant.
--------------------------------------------------------------------------------

local DAILY_QUEST_CATALOG: { [string]: QuestDef } = {
	dig_three_cherry = {
		slot = "easy",
		objective = "3 successful digs on Cherry Blossom",
		reward = 60,
		source = "IslandService dig",
	},
	sell_hundred = {
		slot = "easy",
		objective = "sell ≥ 100 doubloons of loot in a day",
		reward = 50,
		source = "TradeService sell",
	},
	sail_two_k = {
		slot = "easy",
		objective = "sail ≥ 2,000 studs",
		reward = 40,
		source = "BoatService odometer",
	},
	deliver_petal_box = {
		slot = "easy",
		objective = "Cherry fetch task (PLAN §3 island 1)",
		reward = 75,
		source = "island task script",
	},
	desert_wreck_two = {
		slot = "medium",
		objective = "2 digs in the Desert wreck",
		reward = 90,
		source = "IslandService dig",
	},
	win_ambush = {
		slot = "medium",
		objective = "win 1 pirate ambush",
		reward = 100,
		source = "CombatService (M2 interface)",
	},
	donate_artifact = {
		slot = "medium",
		objective = "donate 1 artifact",
		reward = 80,
		source = "MuseumService",
	},
	jungle_wood = {
		slot = "hard",
		objective = "gather 1× rareWood",
		reward = 120,
		source = "island task script",
	},
	light_beacon = {
		slot = "hard",
		objective = "install 1× beaconLens",
		reward = 150,
		source = "island task script",
	},
	three_island_dig = {
		slot = "hard",
		objective = "dig on 3 different islands in a day",
		reward = 130,
		source = "IslandService dig",
	},
	-- DUAL-PC-MASTER-PLAN Phase 2 (quest-pool 12+): the entries below widen
	-- each slot's rotation pool. Every counter derives from a hook
	-- QuestService ALREADY exposes (notifyDig / notifySold / notifySailed /
	-- notifyAmbushWon / notifyDonated / notifyGather) — no new server hook
	-- and no new remote was added. Rewards stay inside the §9.3 40–150 band,
	-- and ONLY the day's 3 rolled board ids progress/pay (§9.2/§9.3: the
	-- published 120–340/day total stays "sum of one pick per slot" — the
	-- widened pool never pays off-board; enforced in QuestService.
	-- addQuestProgress). TUNE AT PLAYTEST (rewards).
	dig_any_five = {
		slot = "easy",
		objective = "5 successful digs anywhere",
		reward = 55, -- TUNE AT PLAYTEST (§9.3 band)
		source = "IslandService dig",
	},
	two_island_dig = {
		slot = "easy",
		-- Chart dependency spelled out (§9.2 objective wording): a second
		-- island requires the Desert chart (§8.2, CHART_CATALOG), so a
		-- chart-less new player cannot finish this the day it rolls.
		objective = "dig on 2 different islands in a day (2nd island needs a chart)",
		reward = 65, -- TUNE AT PLAYTEST (§9.3 band)
		source = "IslandService dig",
	},
	three_sales = {
		slot = "easy",
		-- "complete", not "make": the counter is one per validated
		-- TradeService commitSale call (a multi-item "Sell All" prompt is ONE
		-- sale), so 3 presses of Sell All completes it.
		objective = "complete 3 sales at the VendorStand",
		reward = 45, -- TUNE AT PLAYTEST (§9.3 band)
		source = "TradeService sell",
	},
	sail_five_k = {
		slot = "medium",
		objective = "sail ≥ 5,000 studs",
		reward = 85, -- TUNE AT PLAYTEST (§9.3 band)
		source = "BoatService odometer",
	},
	sell_five_hundred = {
		slot = "medium",
		objective = "sell ≥ 500 doubloons of loot in a day",
		reward = 95, -- TUNE AT PLAYTEST (§9.3 band)
		source = "TradeService sell",
	},
	donate_two_artifacts = {
		slot = "medium",
		objective = "donate 2 artifacts",
		reward = 85, -- TUNE AT PLAYTEST (§9.3 band)
		source = "MuseumService",
	},
	ambush_two_wins = {
		slot = "hard",
		objective = "win 2 pirate ambushes",
		reward = 140, -- TUNE AT PLAYTEST (§9.3 band)
		source = "CombatService (M2 interface)",
	},
	jungle_fruit = {
		slot = "hard",
		objective = "gather 3× spireFruit",
		reward = 110, -- TUNE AT PLAYTEST (§9.3 band)
		source = "island task script",
	},
	desert_wreck_five = {
		slot = "hard",
		objective = "5 digs in the Desert wreck",
		reward = 145, -- TUNE AT PLAYTEST (§9.3 band)
		source = "IslandService dig",
	},
}
ProfileData.DAILY_QUEST_CATALOG = DAILY_QUEST_CATALOG

-- §9.2 step 2 rotation pools, in the catalog's published table order: slot A
-- rolls from easy, B from medium, C from hard, selected by
-- dayNumber % poolSize. The arrays FIX the pool order so the deterministic
-- roll is identical for every player and every rejoin — hash iteration
-- order must never decide it (§5.1 integrity; same day = same board).
ProfileData.DAILY_QUEST_SLOTS = {
	-- DUAL-PC-MASTER-PLAN Phase 2: pools widened (easy 7, medium 6, hard 6).
	-- The roll order is pinned by QuestService's pool sort (dayNumber %
	-- poolSize over the SORTED ids), so the array order here is documentation,
	-- but it is kept in the catalog's published order like before.
	easy = {
		"dig_three_cherry",
		"sell_hundred",
		"sail_two_k",
		"deliver_petal_box",
		"dig_any_five",
		"two_island_dig",
		"three_sales",
	},
	medium = {
		"desert_wreck_two",
		"win_ambush",
		"donate_artifact",
		"sail_five_k",
		"sell_five_hundred",
		"donate_two_artifacts",
	},
	hard = {
		"jungle_wood",
		"light_beacon",
		"three_island_dig",
		"ambush_two_wins",
		"jungle_fruit",
		"desert_wreck_five",
	},
}

--------------------------------------------------------------------------------
-- PITY_REGISTRY — deterministic bad-luck mitigation (SPEC-M3 §7.4). An item
-- is pity-tracked iff its published rate ≤ 2%: serpentCrown 1% (Jungle dig),
-- emberCrown 1% (Burnt dig), krakenRelic 2% (M2 CombatData kraken loot table,
-- activated in M3 — emitter is KrakenService for that item, IslandService for
-- the dig items). L11 locks the ceiling at 120; counter >= forcedAt forces
-- the hit and resets the counter to 0 (§7.4 step 2). Counters persist in
-- profile.pityCounters; sanitize keeps only registry keys (§2.4).
--------------------------------------------------------------------------------

local PITY_REGISTRY: PityRegistry = {
	ceiling = 120,
	forcedAt = 119,
	tracked = {
		serpentCrown = true,
		emberCrown = true,
		krakenRelic = true,
	},
}
ProfileData.PITY_REGISTRY = PITY_REGISTRY

--------------------------------------------------------------------------------
-- DOUBLOON_SOURCES — the canonical §11.3 union (all milestones), verbatim:
-- {"starter","sell","hire","wageRefund","purchase","wage","quest",
-- "streak","streakRepair","museumBonus","squadPayout","islandCache",
-- "scoopTip"}. Every emitter references these constants — no raw source
-- strings scattered (§11.3 rule 4). Direction is per-source: "add" sources
-- play the reward chime, "spend" sources the coin-spend click (§11.4) — an
-- add source must never be reused for a spend or vice versa (§11.3 rule 2).
-- hire/wageRefund are M2-era history: no longer emitted once M3 retires the
-- CrewMaster stand (§4.4/OQ-14) but they stay in the union for old payloads.
--------------------------------------------------------------------------------

local DOUBLOON_SOURCES: { [string]: DoubloonSourceDef } = {
	starter = { id = "starter", kind = "add", owner = "ProfileService", addedIn = "M1" },
	sell = { id = "sell", kind = "add", owner = "TradeService", addedIn = "M1" },
	hire = { id = "hire", kind = "spend", owner = "CrewService", addedIn = "M2" },
	wageRefund = { id = "wageRefund", kind = "add", owner = "CrewService", addedIn = "M2" },
	purchase = { id = "purchase", kind = "spend", owner = "EconomyService", addedIn = "M3" },
	wage = { id = "wage", kind = "spend", owner = "EconomyService", addedIn = "M3" },
	quest = { id = "quest", kind = "add", owner = "QuestService", addedIn = "M3" },
	streak = { id = "streak", kind = "add", owner = "QuestService", addedIn = "M3" },
	streakRepair = { id = "streakRepair", kind = "spend", owner = "QuestService", addedIn = "M3" },
	museumBonus = { id = "museumBonus", kind = "add", owner = "MuseumService", addedIn = "M3" },
	squadPayout = { id = "squadPayout", kind = "add", owner = "CrewQuestService", addedIn = "M4" },
	islandCache = { id = "islandCache", kind = "add", owner = "CrewQuestService", addedIn = "M4" },
	scoopTip = { id = "scoopTip", kind = "add", owner = "CrewService", addedIn = "M4" },
	dialogueReward = { id = "dialogueReward", kind = "add", owner = "DialogueService", addedIn = "M6" },
}
ProfileData.DOUBLOON_SOURCES = DOUBLOON_SOURCES

--------------------------------------------------------------------------------
-- ISLAND_IDS — the closed island-id set for §2.4 freeMapIsland validation.
-- "desert"/"jungle"/"burnt" are §5.2's chart islandIds; "cherry_blossom" is
-- the existing M1 cherry identifier (IslandService dig siteId and the
-- DIG_WEIGHTS key — the code has no other cherry island id). Unknown ids
-- sanitize to "" (§2.4); a new island is added here, once.
--------------------------------------------------------------------------------

local ISLAND_IDS: { [string]: true } = {
	cherry_blossom = true,
	desert = true,
	jungle = true,
	burnt = true,
}
ProfileData.ISLAND_IDS = ISLAND_IDS

--------------------------------------------------------------------------------
-- DEFAULT_PROFILE — starter state per CONTRACT.md §1, schema v3 (SPEC-M3
-- §2.2 + SPEC-M4-M5-LiveOps §12.4). Pre-carried defaults are UNCHANGED from
-- v1 (doubloons = 25; upgrades boatTier/sailsTier/cannonTier/crewLevel =
-- 1,0,0,0) so no existing player's default silently moves. Do NOT mutate
-- this table or hand it to a player: use newProfile() for a fresh, unshared
-- copy per session.
--------------------------------------------------------------------------------

ProfileData.DEFAULT_PROFILE = {
	schemaVersion = 3,
	doubloons = 25, -- starter doubloons (unchanged from v1)
	upgrades = {
		boatTier = 1,
		sailsTier = 0,
		cannonTier = 0,
		crewLevel = 0,
		-- SPEC-M3 §2.2 v2 defaults (dockTier starts at 1; everything else at floor):
		ramTier = 0,
		dockTier = 1,
		museumWing = 0,
		crewQuarters = 0,
		figurehead = "none", -- equipped figurehead; cosmetic ONLY (§2.1)
	},
	treasureInventory = {},
	questFlags = {},
	stats = {
		digs = 0,
		sells = 0,
	},
	streakDays = 0,
	lastActiveDay = 0,
	figureheadsOwned = {}, -- §4.1: "none" is implicit, never stored
	pityCounters = {}, -- §7.4: registry keys only
	mapsOwned = {}, -- §5.2 chart ids
	collection = {}, -- §8 museum uniques
	daily = {
		boardDay = 0,
		questIds = {}, -- array of 3 catalog ids once QuestService rolls (§9.2)
		progress = {},
		claimed = {},
		freeMapDay = 0,
		freeMapIsland = "",
		freeMapUsed = false,
	},
	wages = {
		paidThroughDay = 0,
	},
	streakRepair = {
		offerDay = 0,
		previousStreak = 0,
	},
	streakGraceLastDay = 0,
	-- SPEC-M4-M5-LiveOps §12.4 v3 defaults — zero/empty throughout: grants
	-- arrive via ProcessReceipt only (§8.5). EXACTLY the §12.4 field list;
	-- nothing else is added and no v1/v2 default above moves.
	ownedCosmetics = {},
	equippedCosmetics = {},
	vip = false,
	boosterActiveUntil = 0,
	boostersThisWeek = 0,
	cratesThisWeek = 0,
	styleVouchers = 0,
	pity = {
		rollsSinceLegendary = 0,
		rollsSinceMythic = 0,
		totalCratesOpened = 0,
	},
	receiptLedger = {},
	lastSeen = 0,
	crewBanner = "",
}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

-- Fresh, unshared copy of DEFAULT_PROFILE for one player session.
-- table.clone each sub-table: a shallow clone of the top level alone would
-- share `upgrades`/`treasureInventory`/`questFlags`/`stats` (and the v2
-- state tables) between players and leak one player's loot into another's
-- save. The default shape is now TWO levels deep — daily nests
-- questIds/progress/claimed — so those three are cloned explicitly below on
-- top of the per-sub-table clones.
function ProfileData.newProfile(): Profile
	local default = ProfileData.DEFAULT_PROFILE
	local profile: Profile = {
		schemaVersion = default.schemaVersion,
		doubloons = default.doubloons,
		upgrades = table.clone(default.upgrades) :: Upgrades,
		treasureInventory = table.clone(default.treasureInventory) :: { TreasureStack },
		questFlags = table.clone(default.questFlags) :: { [string]: true },
		stats = table.clone(default.stats) :: { digs: number, sells: number },
		streakDays = default.streakDays,
		lastActiveDay = default.lastActiveDay,
		figureheadsOwned = table.clone(default.figureheadsOwned) :: { [string]: true },
		pityCounters = table.clone(default.pityCounters) :: { [string]: number },
		mapsOwned = table.clone(default.mapsOwned) :: { [string]: true },
		collection = table.clone(default.collection) :: { [string]: true },
		daily = table.clone(default.daily) :: DailyState,
		wages = table.clone(default.wages) :: WagesState,
		streakRepair = table.clone(default.streakRepair) :: StreakRepairState,
		streakGraceLastDay = default.streakGraceLastDay,
		-- SPEC-M4-M5-LiveOps §12.4 v3 fields — cloned per sub-table like the
		-- v2 state tables above (a shared table would leak one player's
		-- cosmetics/receipts into another's save). pity holds numbers only,
		-- so a single clone covers it.
		ownedCosmetics = table.clone(default.ownedCosmetics) :: { OwnedCosmetic },
		equippedCosmetics = table.clone(default.equippedCosmetics) :: { EquippedCosmetic },
		vip = default.vip,
		boosterActiveUntil = default.boosterActiveUntil,
		boostersThisWeek = default.boostersThisWeek,
		cratesThisWeek = default.cratesThisWeek,
		styleVouchers = default.styleVouchers,
		pity = table.clone(default.pity) :: CratePityState,
		receiptLedger = table.clone(default.receiptLedger) :: { string },
		lastSeen = default.lastSeen,
		crewBanner = default.crewBanner,
	}
	-- daily's nested tables need their own clones (two-level shape — the M1
	-- "one level deep" note no longer holds): sharing them would leak one
	-- player's rolled board into another's save.
	profile.daily.questIds = table.clone(default.daily.questIds) :: { string }
	profile.daily.progress = table.clone(default.daily.progress) :: { [string]: number }
	profile.daily.claimed = table.clone(default.daily.claimed) :: { [string]: true }
	return profile
end

-- Schema migration hook. Runs on EVERY load inside sanitize
-- (server/ProfileService), CONTRACT §1 — never a fresh store, never a
-- one-time pass. v1 → v2 (SPEC-M3 §2.3): backfill every §2.2 field with its
-- default, cloned per sub-table from the frozen defaults, and touch NOTHING
-- else — doubloons, the four pre-carried upgrade fields,
-- treasureInventory, questFlags, stats, streakDays, lastActiveDay are
-- already valid v1 values. Backfills are nil-guards only: corrupt (non-nil)
-- values are left for the §2.4 sanitize coercions. Future versions append
-- further branches keyed on schemaVersion.
--
-- v2 → v3 (SPEC-M4-M5-LiveOps §12.4): backfill EXACTLY the §12.4 field list
-- with its defaults, cloned per sub-table from the frozen defaults, and
-- touch NOTHING else — doubloons, upgrades.* (incl. figureheadsOwned),
-- treasureInventory, questFlags, stats, streaks and every other v1/v2 field
-- is already valid. The branch is APPENDED after M3's v2 branch — one
-- migrate pass per load, version-stepped, so a v1 profile runs v2's branch
-- first and lands on v3 in the same pass (§12.4 version-collision note).
function ProfileData.migrate(profile: Profile): Profile
	-- Fail-silent guard: a hostile/corrupt stored schemaVersion (nil, string,
	-- boolean, table) would throw on the comparisons below inside the un-pcalled
	-- load path. Coerce anything non-numeric or negative to 1 so both the v2
	-- and v3 branches run safely (a v1 profile still steps v2→v3 in one load).
	-- The `x ~= x` test rejects NaN: NaN is a number and NaN < 1 is false, so an
	-- unguarded NaN would slip past this reset AND past both version-stepped
	-- branches below (NaN < 2 / NaN < 3 are false too) — the profile would stay
	-- schemaVersion NaN and skip every FUTURE migration branch as well.
	if
		type(profile.schemaVersion) ~= "number"
		or profile.schemaVersion ~= profile.schemaVersion
		or profile.schemaVersion < 1
	then
		profile.schemaVersion = 1
	end
	if profile.schemaVersion < 2 then
		local default = ProfileData.DEFAULT_PROFILE

		-- upgrades: add ONLY the v2 keys — the four pre-carried fields stay
		-- byte-identical (§2.3 step 4). A non-table upgrades is left alone
		-- here; sanitize's fallback replaces it with a complete v2 default.
		if type(profile.upgrades) == "table" then
			local upgrades = profile.upgrades
			if upgrades.ramTier == nil then
				upgrades.ramTier = 0
			end
			if upgrades.dockTier == nil then
				upgrades.dockTier = 1
			end
			if upgrades.museumWing == nil then
				upgrades.museumWing = 0
			end
			if upgrades.crewQuarters == nil then
				upgrades.crewQuarters = 0
			end
			if upgrades.figurehead == nil then
				upgrades.figurehead = "none"
			end
		end

		if profile.figureheadsOwned == nil then
			profile.figureheadsOwned = table.clone(default.figureheadsOwned) :: { [string]: true }
		end
		if profile.pityCounters == nil then
			profile.pityCounters = table.clone(default.pityCounters) :: { [string]: number }
		end
		if profile.mapsOwned == nil then
			profile.mapsOwned = table.clone(default.mapsOwned) :: { [string]: true }
		end
		if profile.collection == nil then
			profile.collection = table.clone(default.collection) :: { [string]: true }
		end

		if type(profile.daily) ~= "table" then
			local daily = table.clone(default.daily) :: DailyState
			daily.questIds = table.clone(default.daily.questIds) :: { string }
			daily.progress = table.clone(default.daily.progress) :: { [string]: number }
			daily.claimed = table.clone(default.daily.claimed) :: { [string]: true }
			profile.daily = daily
		else
			local daily = profile.daily
			if daily.boardDay == nil then
				daily.boardDay = 0
			end
			if daily.questIds == nil then
				daily.questIds = table.clone(default.daily.questIds) :: { string }
			end
			if daily.progress == nil then
				daily.progress = table.clone(default.daily.progress) :: { [string]: number }
			end
			if daily.claimed == nil then
				daily.claimed = table.clone(default.daily.claimed) :: { [string]: true }
			end
			if daily.freeMapDay == nil then
				daily.freeMapDay = 0
			end
			if daily.freeMapIsland == nil then
				daily.freeMapIsland = ""
			end
			if daily.freeMapUsed == nil then
				daily.freeMapUsed = false
			end
		end

		if type(profile.wages) ~= "table" then
			profile.wages = table.clone(default.wages) :: WagesState
		elseif profile.wages.paidThroughDay == nil then
			profile.wages.paidThroughDay = 0
		end

		if type(profile.streakRepair) ~= "table" then
			profile.streakRepair = table.clone(default.streakRepair) :: StreakRepairState
		else
			local streakRepair = profile.streakRepair
			if streakRepair.offerDay == nil then
				streakRepair.offerDay = 0
			end
			if streakRepair.previousStreak == nil then
				streakRepair.previousStreak = 0
			end
		end

		if profile.streakGraceLastDay == nil then
			profile.streakGraceLastDay = 0
		end

		profile.schemaVersion = 2
	end

	-- SPEC-M4-M5-LiveOps §12.4 — the v3 branch, appended AFTER M3's v2
	-- branch (never interleaved): keyed on schemaVersion < 3, backfilling
	-- exactly the §12.4 M5 monetization fields, nil-guards only.
	if profile.schemaVersion < 3 then
		local default = ProfileData.DEFAULT_PROFILE

		if profile.ownedCosmetics == nil then
			profile.ownedCosmetics = table.clone(default.ownedCosmetics) :: { OwnedCosmetic }
		end
		if profile.equippedCosmetics == nil then
			profile.equippedCosmetics = table.clone(default.equippedCosmetics) :: { EquippedCosmetic }
		end
		if profile.vip == nil then
			profile.vip = false
		end
		if profile.boosterActiveUntil == nil then
			profile.boosterActiveUntil = 0
		end
		if profile.boostersThisWeek == nil then
			profile.boostersThisWeek = 0
		end
		if profile.cratesThisWeek == nil then
			profile.cratesThisWeek = 0
		end
		if profile.styleVouchers == nil then
			profile.styleVouchers = 0
		end

		if type(profile.pity) ~= "table" then
			profile.pity = table.clone(default.pity) :: CratePityState
		else
			local pity = profile.pity
			if pity.rollsSinceLegendary == nil then
				pity.rollsSinceLegendary = 0
			end
			if pity.rollsSinceMythic == nil then
				pity.rollsSinceMythic = 0
			end
			if pity.totalCratesOpened == nil then
				pity.totalCratesOpened = 0
			end
		end

		if profile.receiptLedger == nil then
			profile.receiptLedger = table.clone(default.receiptLedger) :: { string }
		end
		if profile.lastSeen == nil then
			profile.lastSeen = 0
		end
		if type((profile :: any).crewBanner) ~= "string" then
			(profile :: any).crewBanner = ""
		end

		profile.schemaVersion = 3
	end
	if type((profile :: any).crewBanner) ~= "string" then
		(profile :: any).crewBanner = ""
	end
	return profile
end

--------------------------------------------------------------------------------
-- Freezing — constants are read-only from every consumer.
-- (table.freeze is shallow; the catalog/default tables stay frozen at the
-- top level and newProfile() copies out of them without mutating them. Same
-- policy as the alchemy-alley source: outer config tables are frozen, their
-- entry tables are not — consumers must treat entry tables as read-only
-- regardless. The DIG_WEIGHTS island locals are SHARED across their island's
-- site keys, which makes that read-only rule load-bearing: mutating one
-- entry would drift every site of the island.)
--------------------------------------------------------------------------------

table.freeze(ProfileData.TREASURE_CATALOG)
table.freeze(ProfileData.DIG_WEIGHTS)
table.freeze(ProfileData.SHOP_CATALOG)
table.freeze(ProfileData.FIGUREHEAD_IDS)
table.freeze(ProfileData.DAY_WAGES)
table.freeze(ProfileData.CHART_CATALOG)
table.freeze(ProfileData.CHART_LADDER)
table.freeze(ProfileData.DAILY_QUEST_CATALOG)
table.freeze(ProfileData.DAILY_QUEST_SLOTS)
table.freeze(ProfileData.PITY_REGISTRY)
table.freeze(ProfileData.DOUBLOON_SOURCES)
table.freeze(ProfileData.ISLAND_IDS)
table.freeze(ProfileData.DEFAULT_PROFILE)
table.freeze(ProfileData)

return ProfileData
