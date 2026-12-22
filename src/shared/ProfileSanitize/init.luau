--!strict
-- ProfileSanitize — the load-path profile sanitizer (CONTRACT §1/§2.4;
-- SPEC-M4-M5-LiveOps §12.4). F1 extraction #10: moved VERBATIM from
-- server/ProfileService's local sanitizeProfile — same coercions, same
-- defaults, same registry-key filtering, zero behavior change. The server
-- aliases this module's sanitize as its sanitizeProfile (a single local),
-- so every call site there is unchanged.
--
-- Pure Luau: requires only its Shared siblings — ProfileData (the frozen
-- registries every unknown-key filter validates against, §2.4) and
-- ProductCatalog (RECEIPT_LEDGER_CAP for the receiptLedger cap — consumed
-- verbatim, never restated, CONTRACT §3.2). The sibling require is the
-- Telemetry precedent (init.luau: `require(script.Types)` — direct child
-- access); src/tests/run.luau's Lune loader stubs the script tree for the
-- spec, the production module is never reshaped for it.
--
-- What sanitize does (the moved function's own contract):
-- Coerce whatever the DataStore returned into a valid live Profile
-- (CONTRACT §1: non-table -> newProfile(); run migrate; coerce doubloons /
-- upgrades / stats fields to numbers >= 0; questFlags to a table; rebuild
-- treasureInventory keeping only valid catalog entries; §2.4 v2 fields; the
-- §12.4 v3 fields — every field the schema carries is coerced here).

local ProfileData = require(script.Parent.ProfileData)
local ProductCatalog = require(script.Parent.ProductCatalog)

local ProfileSanitize = {}

----------------------------------------------------------------------
-- Types (CONTRACT §1 schema)
----------------------------------------------------------------------

export type TreasureEntry = {
	itemId: string,
	count: number,
}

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
	figurehead: string, -- equipped figurehead id; cosmetic ONLY (§2.1)
}

-- SPEC-M3 §2.2 (schema v2) state tables.
export type DailyState = {
	boardDay: number, -- UTC day the quest board was rolled (§9.2)
	questIds: { string }, -- 3 rolled catalog ids; {} until the first roll
	progress: { [string]: number },
	claimed: { [string]: true },
	freeMapDay: number, -- UTC day the free marked chart is valid (§9.5)
	freeMapIsland: string, -- islandId or "" (§2.4 closed set)
	freeMapUsed: boolean,
}

export type WagesState = {
	paidThroughDay: number, -- UTC day-rate dedup (§4.4)
}

export type StreakRepairState = {
	offerDay: number, -- repair-offer window (§9.4)
	previousStreak: number, -- streak value a paid repair restores
}

-- SPEC-M4-M5-LiveOps §12.4 (schema v3) state shapes — structurally identical
-- to ProfileData's OwnedCosmetic / EquippedCosmetic / CratePityState (§12.4);
-- this module keeps its own type block (the TreasureEntry precedent above).
export type OwnedCosmetic = {
	itemId: string, -- ProductCatalog cosmetic id (§8.2/§9.2 launch set)
	acquiredAt: number, -- unix seconds (os.time() at grant, §8.5)
}

export type EquippedCosmetic = {
	slot: string, -- ProductCatalog/Telemetry CosmeticSlot (§8.6)
	itemId: string,
}

export type CratePityState = {
	rollsSinceLegendary: number, -- >= CRATE legendaryForcedAt ⇒ forced (§9.3.3)
	rollsSinceMythic: number, -- >= CRATE mythicForcedAt ⇒ forced Mythic (§9.3.4)
	totalCratesOpened: number, -- lifetime crate count (§9.3.1)
}

export type Profile = {
	schemaVersion: number,
	doubloons: number,
	upgrades: Upgrades,
	treasureInventory: { TreasureEntry }, -- array, never a dict (DataStore-safe)
	questFlags: { [string]: true }, -- set-semantics
	stats: {
		digs: number,
		sells: number,
	},
	streakDays: number,
	lastActiveDay: number,
	-- SPEC-M3 §2.2 additions (schema v2):
	figureheadsOwned: { [string]: true }, -- owned purchasable figureheads; "none" never stored
	pityCounters: { [string]: number }, -- PITY_REGISTRY.tracked keys only (§7.4)
	mapsOwned: { [string]: true }, -- chart ids per CHART_CATALOG (§5.2)
	collection: { [string]: true }, -- museum uniques (§8)
	daily: DailyState,
	wages: WagesState,
	streakRepair: StreakRepairState,
	streakGraceLastDay: number, -- once-per-7-days grace token (§9.4)
	-- SPEC-M4-M5-LiveOps §12.4 additions (schema v3). Grants arrive ONLY via
	-- ProcessReceipt (§8.5); ProcessReceipt never changes the doubloon
	-- balance, so no purchase path fires DoubloonDelta (§8.5 step 5). Shapes
	-- mirror ProfileData's OwnedCosmetic/EquippedCosmetic/CratePityState
	-- (§12.4); sanitizeProfile coerces every one of these (fail-silent, §2.4
	-- posture), and lastSeen is stamped os.time() on every successful load.
	ownedCosmetics: { OwnedCosmetic }, -- array, DataStore-safe (§12.4)
	equippedCosmetics: { EquippedCosmetic }, -- array of {slot, itemId} (§12.4)
	vip: boolean, -- §8.2 VIP Pass; social-only boundary rules §10.1/§10.2
	boosterActiveUntil: number, -- unix seconds; 0 = none — a REAL timer (§8.3.3)
	boostersThisWeek: number, -- cap 3/week (§8.2/§8.3.5), Friday 00:00 UTC reset
	cratesThisWeek: number, -- cap 3/week (§9.2), same clock as events (§8.3.2)
	styleVouchers: number, -- §9.2 non-currency duplicate compensation (bare count)
	pity: CratePityState, -- §9.3 crate pity (distinct from pityCounters §7.4)
	receiptLedger: { string }, -- last RECEIPT_LEDGER_CAP (512) ReceiptIds; idempotency (§8.5 step 4)
	lastSeen: number, -- unix seconds; backs Day2Return (§1.2 row 6); stamped on load
}

----------------------------------------------------------------------
-- Profile normalization
----------------------------------------------------------------------

-- Coerce whatever the DataStore returned into a valid live Profile
-- (CONTRACT §1: non-table -> newProfile(); run migrate; coerce doubloons /
-- upgrades / stats fields to numbers >= 0; questFlags to a table; rebuild
-- treasureInventory keeping only valid catalog entries; §2.4 v2 fields; the
-- §12.4 v3 fields — every field the schema carries is coerced here).
function ProfileSanitize.sanitize(stored: any): Profile
	local profile: Profile
	if type(stored) == "table" then
		profile = stored :: Profile
	else
		profile = ProfileData.newProfile()
	end
	local migrated = ProfileData.migrate(profile)
	if type(migrated) ~= "table" then
		migrated = profile
	end

	-- Doubloons: must be a number >= 0. Every floor below additionally
	-- rejects NaN via the `x ~= x` test — NaN is a number and NaN < 0 is
	-- false, so a raw NaN would pass an unguarded floor into the live
	-- session (and poison every consumer that reads it).
	if type(migrated.doubloons) ~= "number" or migrated.doubloons ~= migrated.doubloons or migrated.doubloons < 0 then
		migrated.doubloons = 0
	end

	-- Upgrades: each field must be a number >= 0 (§1 defaults live in
	-- ProfileData; a missing sub-table falls back to a fresh default copy).
	local upgrades = migrated.upgrades
	if type(upgrades) ~= "table" then
		upgrades = ProfileData.newProfile().upgrades
		migrated.upgrades = upgrades
	end
	if type(upgrades.boatTier) ~= "number" or upgrades.boatTier ~= upgrades.boatTier or upgrades.boatTier < 0 then
		upgrades.boatTier = 0
	end
	if type(upgrades.sailsTier) ~= "number" or upgrades.sailsTier ~= upgrades.sailsTier or upgrades.sailsTier < 0 then
		upgrades.sailsTier = 0
	end
	if
		type(upgrades.cannonTier) ~= "number"
		or upgrades.cannonTier ~= upgrades.cannonTier
		or upgrades.cannonTier < 0
	then
		upgrades.cannonTier = 0
	end
	if type(upgrades.crewLevel) ~= "number" or upgrades.crewLevel ~= upgrades.crewLevel or upgrades.crewLevel < 0 then
		upgrades.crewLevel = 0
	end

	-- SPEC-M3 §2.4 (schema v2): coerce every new numeric upgrade to a number
	-- >= its floor and clamp to the §2.2 ceilings. Defaults mirror
	-- DEFAULT_PROFILE (dockTier floors at 1 — the §2.2 default).
	if type(upgrades.ramTier) ~= "number" or upgrades.ramTier ~= upgrades.ramTier or upgrades.ramTier < 0 then
		upgrades.ramTier = 0
	end
	if upgrades.ramTier > 2 then
		upgrades.ramTier = 2
	end
	if type(upgrades.dockTier) ~= "number" or upgrades.dockTier ~= upgrades.dockTier or upgrades.dockTier < 1 then
		upgrades.dockTier = 1
	end
	if upgrades.dockTier > 3 then
		upgrades.dockTier = 3
	end
	if
		type(upgrades.museumWing) ~= "number"
		or upgrades.museumWing ~= upgrades.museumWing
		or upgrades.museumWing < 0
	then
		upgrades.museumWing = 0
	end
	if upgrades.museumWing > 2 then
		upgrades.museumWing = 2
	end
	if
		type(upgrades.crewQuarters) ~= "number"
		or upgrades.crewQuarters ~= upgrades.crewQuarters
		or upgrades.crewQuarters < 0
	then
		upgrades.crewQuarters = 0
	end
	if upgrades.crewQuarters > 3 then
		upgrades.crewQuarters = 3
	end
	-- upgrades.figurehead: closed §4.1 enum (FIGUREHEAD_IDS includes "none");
	-- unknown -> default. Fail-silent (§2.4).
	if type(upgrades.figurehead) ~= "string" or ProfileData.FIGUREHEAD_IDS[upgrades.figurehead] ~= true then
		upgrades.figurehead = "none"
	end

	-- Stats: each field must be a number >= 0.
	local stats = migrated.stats
	if type(stats) ~= "table" then
		stats = ProfileData.newProfile().stats
		migrated.stats = stats
	end
	if type(stats.digs) ~= "number" or stats.digs ~= stats.digs or stats.digs < 0 then
		stats.digs = 0
	end
	if type(stats.sells) ~= "number" or stats.sells ~= stats.sells or stats.sells < 0 then
		stats.sells = 0
	end

	-- Streak fields (v1): must be numbers >= 0. updateStreak() does
	-- `today - profile.lastActiveDay` and `profile.streakDays + 1` in the
	-- un-pcalled load path, and QuestService.runDailyTrigger compares
	-- streakDays against the reward ladder, so a stored nil/string/boolean/
	-- table would throw after the DataStore claim. Coerce fail-silent (same
	-- pattern as doubloons/stats above); lastActiveDay == 0 is the documented
	-- brand-new-profile value, so a corrupt streak restarts at 1 instead of
	-- killing the load.
	if
		type(migrated.streakDays) ~= "number"
		or migrated.streakDays ~= migrated.streakDays
		or migrated.streakDays < 0
	then
		migrated.streakDays = 0
	end
	if
		type(migrated.lastActiveDay) ~= "number"
		or migrated.lastActiveDay ~= migrated.lastActiveDay
		or migrated.lastActiveDay < 0
	then
		migrated.lastActiveDay = 0
	end

	-- questFlags: rebuild as a strict true-set. Only string keys with a true
	-- value survive — writing with a nil key would raise "table index is nil"
	-- and kill the load (nil-key guard pattern, cf. alchemy PlotService's
	-- mutationById build over the nil-id terminal config entry).
	local questFlags = migrated.questFlags
	if type(questFlags) ~= "table" then
		questFlags = {}
		migrated.questFlags = questFlags
	end
	local cleanedFlags: { [string]: true } = {}
	for key, value in questFlags :: { [any]: any } do
		if type(key) == "string" and value == true then
			cleanedFlags[key] = true
		end
	end
	migrated.questFlags = cleanedFlags

	-- treasureInventory: array, never a dict (DataStore-safe). Keep only
	-- entries whose itemId is a string present in TREASURE_CATALOG and whose
	-- count is a positive integer; anything else (including a nil itemId) is
	-- dropped rather than indexed (nil-key guard).
	local inventory = migrated.treasureInventory
	if type(inventory) ~= "table" then
		inventory = {}
		migrated.treasureInventory = inventory
	end
	local cleanedInventory: { TreasureEntry } = {}
	for _, entry in inventory :: { any } do
		if type(entry) == "table" then
			local item = (entry :: any).itemId
			local count = (entry :: any).count
			if type(item) == "string" and ProfileData.TREASURE_CATALOG[item] ~= nil then
				if type(count) == "number" and count > 0 and count % 1 == 0 then
					table.insert(cleanedInventory, { itemId = item, count = count })
				end
			end
		end
	end
	migrated.treasureInventory = cleanedInventory

	----------------------------------------------------------------------
	-- SPEC-M3 §2.4 sanitize extensions (schema v2). All fail-silent: every
	-- block rebuilds/coerces in place, never throws, and leaves the v1
	-- rules above untouched (CONTRACT §1). Set-semantics tables keep only
	-- keys that are known catalog/chart/quest/figurehead ids.
	----------------------------------------------------------------------

	-- figureheadsOwned: only §4.1's purchasable figurehead ids survive, with
	-- a true value. "none" is implicitly owned and never stored (§2.2), so
	-- it is not a valid stored key.
	local figureheadsOwned = migrated.figureheadsOwned
	if type(figureheadsOwned) ~= "table" then
		figureheadsOwned = {}
		migrated.figureheadsOwned = figureheadsOwned
	end
	local cleanedFigureheads: { [string]: true } = {}
	for figureheadId, value in figureheadsOwned :: { [any]: any } do
		if
			type(figureheadId) == "string"
			and value == true
			and figureheadId ~= "none"
			and ProfileData.FIGUREHEAD_IDS[figureheadId] == true
		then
			cleanedFigureheads[figureheadId] = true
		end
	end
	migrated.figureheadsOwned = cleanedFigureheads

	-- pityCounters: only §7.4 registry keys with positive-integer values
	-- survive; everything else drops (a 0 counter is equivalent to absent).
	local pityCounters = migrated.pityCounters
	if type(pityCounters) ~= "table" then
		pityCounters = {}
		migrated.pityCounters = pityCounters
	end
	local cleanedPity: { [string]: number } = {}
	for pityItemId, rolls in pityCounters :: { [any]: any } do
		if
			type(pityItemId) == "string"
			and ProfileData.PITY_REGISTRY.tracked[pityItemId] == true
			and type(rolls) == "number"
			and rolls > 0
			and rolls % 1 == 0
		then
			cleanedPity[pityItemId] = rolls
		end
	end
	migrated.pityCounters = cleanedPity

	-- mapsOwned: only known chart ids survive (§5.2 CHART_CATALOG).
	local mapsOwned = migrated.mapsOwned
	if type(mapsOwned) ~= "table" then
		mapsOwned = {}
		migrated.mapsOwned = mapsOwned
	end
	local cleanedMaps: { [string]: true } = {}
	for chartId, value in mapsOwned :: { [any]: any } do
		if type(chartId) == "string" and value == true and ProfileData.CHART_CATALOG[chartId] ~= nil then
			cleanedMaps[chartId] = true
		end
	end
	migrated.mapsOwned = cleanedMaps

	-- collection: only known treasure itemIds survive (TREASURE_CATALOG —
	-- the §7.1 growth keeps questKey items valid here too).
	local collection = migrated.collection
	if type(collection) ~= "table" then
		collection = {}
		migrated.collection = collection
	end
	local cleanedCollection: { [string]: true } = {}
	for collectedItemId, value in collection :: { [any]: any } do
		if
			type(collectedItemId) == "string"
			and value == true
			and ProfileData.TREASURE_CATALOG[collectedItemId] ~= nil
		then
			cleanedCollection[collectedItemId] = true
		end
	end
	migrated.collection = cleanedCollection

	-- daily: coerce every §2.2 field; questIds re-validated against the
	-- §9.2 catalog; claimed keeps only catalog ids. Fewer than 3 valid
	-- questIds is left as-is after filtering — QuestService re-rolls
	-- (§9.2), never crashes on a bad payload (§2.4).
	local daily = migrated.daily
	if type(daily) ~= "table" then
		daily = ProfileData.newProfile().daily
		migrated.daily = daily
	end
	if type(daily.boardDay) ~= "number" or daily.boardDay ~= daily.boardDay or daily.boardDay < 0 then
		daily.boardDay = 0
	end
	local questIds = daily.questIds
	if type(questIds) ~= "table" then
		questIds = {}
		daily.questIds = questIds
	end
	local cleanedQuestIds: { string } = {}
	for _, questId in questIds :: { any } do
		if type(questId) == "string" and ProfileData.DAILY_QUEST_CATALOG[questId] ~= nil then
			table.insert(cleanedQuestIds, questId)
		end
	end
	daily.questIds = cleanedQuestIds
	-- If the catalog filter above dropped board members, the stored board is
	-- left with dead slots for the whole UTC day (QuestService's
	-- `profile.daily.boardDay ~= today` re-roll guard would block a re-roll).
	-- Reset boardDay so today's roll happens fresh (3 = the §9.2 A/B/C slot
	-- count; 0 is the brand-new "never rolled" value).
	if #cleanedQuestIds < 3 then
		daily.boardDay = 0
	end

	local dailyProgress = daily.progress
	if type(dailyProgress) ~= "table" then
		dailyProgress = {}
		daily.progress = dailyProgress
	end
	local cleanedProgress: { [string]: number } = {}
	for progressQuestId, count in dailyProgress :: { [any]: any } do
		if type(progressQuestId) == "string" and ProfileData.DAILY_QUEST_CATALOG[progressQuestId] ~= nil then
			cleanedProgress[progressQuestId] = if type(count) == "number" and count > 0 then count else 0
		end
	end
	daily.progress = cleanedProgress

	local dailyClaimed = daily.claimed
	if type(dailyClaimed) ~= "table" then
		dailyClaimed = {}
		daily.claimed = dailyClaimed
	end
	local cleanedClaimed: { [string]: true } = {}
	for claimedQuestId, value in dailyClaimed :: { [any]: any } do
		if
			type(claimedQuestId) == "string"
			and value == true
			and ProfileData.DAILY_QUEST_CATALOG[claimedQuestId] ~= nil
		then
			cleanedClaimed[claimedQuestId] = true
		end
	end
	daily.claimed = cleanedClaimed

	if type(daily.freeMapDay) ~= "number" or daily.freeMapDay ~= daily.freeMapDay or daily.freeMapDay < 0 then
		daily.freeMapDay = 0
	end
	-- daily.freeMapIsland: closed island-id set (§2.4); unknown -> "".
	if type(daily.freeMapIsland) ~= "string" or ProfileData.ISLAND_IDS[daily.freeMapIsland] ~= true then
		daily.freeMapIsland = ""
	end
	if type(daily.freeMapUsed) ~= "boolean" then
		daily.freeMapUsed = false
	end

	-- wages / streakRepair / streakGraceLastDay: numbers >= 0 (§2.4 floors).
	local wages = migrated.wages
	if type(wages) ~= "table" then
		wages = ProfileData.newProfile().wages
		migrated.wages = wages
	end
	if
		type(wages.paidThroughDay) ~= "number"
		or wages.paidThroughDay ~= wages.paidThroughDay
		or wages.paidThroughDay < 0
	then
		wages.paidThroughDay = 0
	end

	local streakRepair = migrated.streakRepair
	if type(streakRepair) ~= "table" then
		streakRepair = ProfileData.newProfile().streakRepair
		migrated.streakRepair = streakRepair
	end
	if
		type(streakRepair.offerDay) ~= "number"
		or streakRepair.offerDay ~= streakRepair.offerDay
		or streakRepair.offerDay < 0
	then
		streakRepair.offerDay = 0
	end
	if
		type(streakRepair.previousStreak) ~= "number"
		or streakRepair.previousStreak ~= streakRepair.previousStreak
		or streakRepair.previousStreak < 0
	then
		streakRepair.previousStreak = 0
	end

	if
		type(migrated.streakGraceLastDay) ~= "number"
		or migrated.streakGraceLastDay ~= migrated.streakGraceLastDay
		or migrated.streakGraceLastDay < 0
	then
		migrated.streakGraceLastDay = 0
	end

	----------------------------------------------------------------------
	-- SPEC-M4-M5-LiveOps §12.4 sanitize extensions (schema v3). All
	-- fail-silent, same posture as the §2.4 block above: every block
	-- rebuilds/coerces in place, never throws, and leaves the v1/v2 rules
	-- untouched (CONTRACT §1). ProfileData.migrate's v3 branch
	-- (init.luau:1071-1119) nil-backfills the defaults; THESE coercions
	-- repair corrupt NON-nil values, which migrate deliberately leaves alone
	-- — before this block such a value (vip = "yes", boostersThisWeek = -5,
	-- receiptLedger = "x", ...) reached the live session untouched.
	-- lastSeen IS coerced here (below): the reclaim-adopt path
	-- (ProfileService heartbeatJob → SessionMerge.mergeInto) merges sanitize's
	-- output into the live session WITHOUT the load-time os.time() stamp, so
	-- sanitize's own output must carry a valid number even though both load
	-- paths still stamp over it afterwards.
	----------------------------------------------------------------------

	-- ownedCosmetics: the §12.4 ARRAY shape of {itemId, acquiredAt} entries.
	-- Entries that are not tables, carry a non-string itemId, or a
	-- negative/non-number acquiredAt drop; survivors keep their order.
	-- Catalog-membership enforcement stays at the grant/equip paths
	-- (MonetizationService) — sanitize only repairs shape.
	local ownedCosmetics = migrated.ownedCosmetics
	if type(ownedCosmetics) ~= "table" then
		ownedCosmetics = {}
		migrated.ownedCosmetics = ownedCosmetics
	end
	local cleanedOwned: { OwnedCosmetic } = {}
	for _, entry in ownedCosmetics :: { any } do
		if type(entry) == "table" then
			local itemId = (entry :: any).itemId
			local acquiredAt = (entry :: any).acquiredAt
			if type(itemId) == "string" and type(acquiredAt) == "number" and acquiredAt >= 0 then
				table.insert(cleanedOwned, { itemId = itemId, acquiredAt = acquiredAt })
			end
		end
	end
	migrated.ownedCosmetics = cleanedOwned

	-- equippedCosmetics: the §12.4 ARRAY shape of {slot, itemId} entries —
	-- same shape-only posture. The closed slot enum and ownership checks run
	-- at the equip remote (MonetizationService.validateEquipCosmetic);
	-- readers (getEquippedMap, renderers) tolerate unknown slots.
	local equippedCosmetics = migrated.equippedCosmetics
	if type(equippedCosmetics) ~= "table" then
		equippedCosmetics = {}
		migrated.equippedCosmetics = equippedCosmetics
	end
	local cleanedEquipped: { EquippedCosmetic } = {}
	for _, entry in equippedCosmetics :: { any } do
		if type(entry) == "table" then
			local slot = (entry :: any).slot
			local equippedItemId = (entry :: any).itemId
			if type(slot) == "string" and type(equippedItemId) == "string" then
				table.insert(cleanedEquipped, { slot = slot, itemId = equippedItemId })
			end
		end
	end
	migrated.equippedCosmetics = cleanedEquipped

	-- vip: strict boolean (§8.2 flag; the §10.2 consumers fail closed on a
	-- corrupt flag — sanitize heals the stored value instead).
	if type(migrated.vip) ~= "boolean" then
		migrated.vip = false
	end

	-- boosterActiveUntil: unix seconds >= 0; 0 = none (§8.3.3 real timer).
	if
		type(migrated.boosterActiveUntil) ~= "number"
		or migrated.boosterActiveUntil ~= migrated.boosterActiveUntil
		or migrated.boosterActiveUntil < 0
	then
		migrated.boosterActiveUntil = 0
	end

	-- Week counters (§8.3.2/§9.2) + styleVouchers (§9.2): numbers >= 0 — the
	-- same floor the v1 stats block uses. The Friday 00:00 UTC reconcile
	-- (MonetizationService.reconcileWeeklyCapsInProfile) owns the weekly
	-- reset; sanitize never clamps a live counter toward the cap.
	if
		type(migrated.boostersThisWeek) ~= "number"
		or migrated.boostersThisWeek ~= migrated.boostersThisWeek
		or migrated.boostersThisWeek < 0
	then
		migrated.boostersThisWeek = 0
	end
	if
		type(migrated.cratesThisWeek) ~= "number"
		or migrated.cratesThisWeek ~= migrated.cratesThisWeek
		or migrated.cratesThisWeek < 0
	then
		migrated.cratesThisWeek = 0
	end
	if
		type(migrated.styleVouchers) ~= "number"
		or migrated.styleVouchers ~= migrated.styleVouchers
		or migrated.styleVouchers < 0
	then
		migrated.styleVouchers = 0
	end

	-- pity: the §9.3 crate counters — numbers >= 0 (distinct from the
	-- dig-pity pityCounters coerced above; both persist, neither subsumes
	-- the other, ProfileData §12.4).
	local pity = migrated.pity
	if type(pity) ~= "table" then
		pity = ProfileData.newProfile().pity
		migrated.pity = pity
	end
	if
		type(pity.rollsSinceLegendary) ~= "number"
		or pity.rollsSinceLegendary ~= pity.rollsSinceLegendary
		or pity.rollsSinceLegendary < 0
	then
		pity.rollsSinceLegendary = 0
	end
	if
		type(pity.rollsSinceMythic) ~= "number"
		or pity.rollsSinceMythic ~= pity.rollsSinceMythic
		or pity.rollsSinceMythic < 0
	then
		pity.rollsSinceMythic = 0
	end
	if
		type(pity.totalCratesOpened) ~= "number"
		or pity.totalCratesOpened ~= pity.totalCratesOpened
		or pity.totalCratesOpened < 0
	then
		pity.totalCratesOpened = 0
	end

	-- receiptLedger: an array of strings, capped at the LAST
	-- ProductCatalog.RECEIPT_LEDGER_CAP entries — the same keep-the-last
	-- policy as MonetizationService.appendReceipt (§8.5 step 4). Non-string
	-- entries drop (a corrupt id must never satisfy the §8.5 step 2
	-- idempotency compare); the cap constant is consumed verbatim from the
	-- frozen catalog (CONTRACT §3.2 — never restated).
	local receiptLedger = migrated.receiptLedger
	if type(receiptLedger) ~= "table" then
		receiptLedger = {}
		migrated.receiptLedger = receiptLedger
	end
	local cleanedLedger: { string } = {}
	for _, receiptId in receiptLedger :: { any } do
		if type(receiptId) == "string" then
			table.insert(cleanedLedger, receiptId)
		end
	end
	while #cleanedLedger > ProductCatalog.RECEIPT_LEDGER_CAP do
		table.remove(cleanedLedger, 1)
	end
	migrated.receiptLedger = cleanedLedger

	-- lastSeen: unix seconds >= 0 (§12.4). Sanitize's contract is to return a
	-- fully-coerced Profile: the reclaim-adopt path (heartbeatJob → mergeInto)
	-- adopts this output into the live session WITHOUT the load-time
	-- os.time() stamp, so a corrupt stored lastSeen ("1720000500", true, ...)
	-- would otherwise reach the live session here and poison the Day2Return
	-- gap arithmetic (os.time() - lastSeen). Both load paths still stamp
	-- os.time() over this immediately after sanitize.
	if type(migrated.lastSeen) ~= "number" or migrated.lastSeen ~= migrated.lastSeen or migrated.lastSeen < 0 then
		migrated.lastSeen = 0
	end

	return migrated :: Profile
end

table.freeze(ProfileSanitize)
return ProfileSanitize
