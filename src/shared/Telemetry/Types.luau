--!strict
-- Telemetry types — the v1 event catalog (SPEC-M5 §1), extended by M3
-- (SPEC-M3 §14), M4 and M5 (SPEC-M4-M5-LiveOps §12.3: same envelope, same
-- privacy rules — extend, never rename).
-- Types only; constants, builders, queue and the funnel helper live in
-- init.luau. Every string payload field must be a server-defined catalog id
-- or one of the closed enums below — user-authored text is forbidden here
-- (SPEC-M5 §3, Protocol §2.4).

export type EventName =
	"Joined"
	| "BoardedBoat"
	| "FirstIsland"
	| "FirstTreasure"
	| "FirstSale"
	| "Day2Return"
	| "PirateAmbushStart"
	| "PirateAmbushEnd"
	| "KrakenPhaseStart"
	| "KrakenPhaseEnd"
	| "BoatDestroyed"
	| "UpgradePurchased"
	| "QuestCompleted"
	| "MuseumDonated"
	| "IslandUnlocked"
	| "CrewJoined"
	| "PlayerScooped"
	| "MapChartPurchased"
	| "WagePaid"
	| "DailyQuestsGenerated"
	| "StreakRepaired"
	| "PityGuaranteeHit"
	| "PurchaseRejected"
	| "RoleChanged"
	| "NpcHired"
	| "Overboard"
	| "SquadQuestAccepted"
	| "SquadQuestCompleted"
	| "EventWindowStart"
	| "EventParticipated"
	| "EventRewardGranted"
	| "RegionDropShipped"
	| "PurchaseCompleted"
	| "BoosterActivated"
	| "CosmeticEquipped"
	| "CrateRolled"
	| "PityTriggered"
	| "VipPerkUsed"
	| "SessionEnded"
	-- PC2 Lane A2 — A-lane week (goldenCurrent / fleetSurge) plunder-payout
	-- event (catalog extension, not a rename — same envelope, same privacy
	-- rules, server-side emission only).
	| "PlunderCollected"

-- Closed enums declared once so payload types can reference them (SPEC-M5 §3.2).
export type AmbushOutcome = "won" | "fled" | "lost"
-- KrakenPhase amended per SPEC-M2 §15.3 BEFORE the first KrakenPhaseStart
-- emitter landed (KrakenService): the shipped "tentacle"|"maw"|"enraged"
-- names matched nothing in PLAN §4 / SPEC-M2 §7.3's phase list, so the closed
-- enum now carries the design's own phase names. No payload field changed
-- (KrakenPhaseStartData / KrakenPhaseEndData below are untouched).
-- (M3 relocation note: this file was authored against a stale pre-M2 tree;
-- the orchestrator restored the M2 enum here — do not regress it.)
export type KrakenPhase = "grab" | "pull" | "eye"
export type DestructionCause = "pirate" | "kraken" | "reef" | "other"
-- SPEC-M3 §14.1: catalog union, not a rename — the M3 upgrade keys join the
-- M5 enum ("boatTier" | "sailsTier" | "cannonTier" | "crewLevel" stay first).
export type UpgradeId =
	"boatTier"
	| "sailsTier"
	| "cannonTier"
	| "crewLevel"
	| "ramTier"
	| "dockTier"
	| "museumWing"
	| "crewQuarters"
-- SPEC-M3 §14.2 PurchaseRejected closed enums.
export type PurchaseRemote = "PurchaseUpgrade" | "PurchaseChart" | "HireCrewDay" | "DonateArtifact" | "RepairStreak"
export type PurchaseRejectReason = "balance" | "range" | "prereq" | "capacity" | "duplicate" | "invalid"
-- SPEC-M4-M5-LiveOps §12.3 closed enums (§2.8/§3.5/§4.6 tables).
export type CrewRole = "Driver" | "Gunner" | "Patcher" | "Passenger"
export type NpcCrewRole = "Patcher" | "Gunner" -- hired NPC roles only (§3.5); humans may hold any CrewRole
export type OverboardCause = "knockback" | "fell" | "unknown"
-- SPEC-M4-M5-LiveOps §8.6/§9.2/§10.4/§12.3 closed enums (M5 monetization).
-- ProductType is verbatim from the §8.6 PurchaseCompleted row; CosmeticSlot
-- covers the §8.1 cosmetic-vector equip slots (ProductCatalog grants carry
-- the matching slot strings); CrateRarity is the §9.2 odds-table order;
-- VipPerk is verbatim from §10.4. ProductCatalog mirrors these unions
-- (dependency-free Shared data cannot require Telemetry) — keep in sync.
export type ProductType = "cosmetic" | "booster" | "convenience" | "vip" | "crate"
export type CosmeticSlot =
	"hullWrap"
	| "figurehead"
	| "sailEmblem"
	| "avatarTitle" -- §8.1 names the class; no launch item equips it yet
	| "particleWake"
	| "crewSkin"
	| "nameplate"
export type CrateRarity = "common" | "rare" | "epic" | "legendary" | "mythic"
export type PityGuaranteedTier = "legendary" | "mythic" -- §12.3 PityTriggered guaranteedTier
export type VipPerk = "lounge" | "horn" | "firework" | "banner" | "storage"

export type Envelope = {
	event: EventName,
	userId: number, -- Roblox UserId only; never Name/DisplayName (SPEC-M5 §3.1)
	t: number, -- unix seconds, stamped by the builder via os.time()
	data: { [string]: any },
}

--------------------------------------------------------------------------------
-- Per-event payloads (SPEC-M5 §1.2–§1.4)
--------------------------------------------------------------------------------

-- SPEC-M5 §1.2 — funnel + retention events.
export type JoinedData = {}
export type BoardedBoatData = { boatTier: number }
export type FirstIslandData = { islandId: string, travelSeconds: number }
export type FirstTreasureData = { itemId: string }
export type FirstSaleData = { payout: number, newTotal: number, itemsSold: number }
export type Day2ReturnData = { daysSinceLast: number }

-- SPEC-M5 §1.3 — M2 forward-looking combat events.
export type PirateAmbushStartData = { ambushId: string, boatTier: number, playerCount: number }
export type PirateAmbushEndData = { ambushId: string, outcome: AmbushOutcome, durationSeconds: number }
export type KrakenPhaseStartData = { phase: KrakenPhase, boatTier: number, playerCount: number }
export type KrakenPhaseEndData = { phase: KrakenPhase, cleared: boolean, durationSeconds: number }
export type BoatDestroyedData = { cause: DestructionCause, boatTier: number, aboardCount: number }

-- SPEC-M5 §1.4 — M3/M4 forward-looking progression & social events.
export type UpgradePurchasedData = { upgradeId: UpgradeId, tier: number, cost: number, balanceAfter: number }
export type QuestCompletedData = { questId: string, rewardDoubloons: number }
export type MuseumDonatedData = { itemId: string, duplicate: boolean }
export type IslandUnlockedData = { islandId: string, unlockIndex: number }
export type CrewJoinedData = { crewSize: number }
export type PlayerScoopedData = { scooperUserId: number, rescuedUserId: number }

-- SPEC-M3 §14.2 — M3 progression events (same envelope, same privacy rules,
-- server-side emission only). Payload fields verbatim from the §14.2 table.
export type MapChartPurchasedData = {
	chartId: string, -- CHART_CATALOG id (§5.2)
	cost: number, -- >= 0
	keyItemConsumed: string, -- TREASURE_CATALOG id or "none" (§5.2)
	balanceAfter: number, -- >= 0
}
export type WagePaidData = {
	npcCount: number, -- >= 1
	totalWage: number, -- >= 0
	crewLevel: number, -- >= 1
	balanceAfter: number, -- >= 0
}
export type DailyQuestsGeneratedData = {
	boardDay: number, -- UTC day number (§9.2)
	questIds: { string }, -- array of 3 DAILY_QUEST_CATALOG ids
}
export type StreakRepairedData = {
	cost: number, -- >= 0
	restoredStreak: number, -- >= 1
}
export type PityGuaranteeHitData = {
	itemId: string, -- PITY_REGISTRY.tracked id (§7.4)
	rollsSpent: number, -- 1–120
}
export type PurchaseRejectedData = {
	remote: PurchaseRemote, -- closed enum (§14.2)
	reason: PurchaseRejectReason, -- closed enum (§14.2)
}

-- SPEC-M4-M5-LiveOps §12.3 — M4 co-op & live-ops events (catalog extension,
-- not a rename — same envelope, same privacy rules, server-side emission
-- only). Payload fields verbatim from the §12.3 table; CrewJoined and
-- PlayerScooped already exist above (SPEC-M5 §1.4) and are not re-declared.
export type RoleChangedData = {
	role: CrewRole, -- closed enum (§2.8)
	isNpc: boolean, -- NPC seat-fill vs human occupancy (§3.4)
}
export type NpcHiredData = {
	role: NpcCrewRole, -- closed enum (§3.5)
	fee: number, -- >= 0 — the M3 §4.4 day-wage total; M4 defines no prices (§3.1)
	crewLevel: number, -- >= 1 (§3.5)
}
export type OverboardData = {
	cause: OverboardCause, -- closed enum (§4.6)
}
export type SquadQuestAcceptedData = {
	questId: string, -- squad quest catalog id (§5.1)
	crewSize: number, -- >= 2 real humans aboard at accept time, server-verified (§5.3 step 2)
}
export type SquadQuestCompletedData = {
	questId: string,
	payoutEach: number, -- >= 0 — flat 80 per participant -- TUNE AT PLAYTEST (§5.2)
	participants: number, -- >= 1 — fired per participant at completion (§5.3 step 4)
}
export type EventWindowStartData = {
	eventId: string, -- LiveOpsConfig.LAUNCH_EVENTS id (§6.6)
	durationSeconds: number, -- >= 0
}
export type EventParticipatedData = {
	eventId: string, -- LiveOpsConfig.LAUNCH_EVENTS id; first qualifying action per player per UTC day (§6.4 step 4, A-lane amendment)
	utcDay: number?, -- PC2 Lane A2: UTC day index of that action (os.time() // 86400); omitted by legacy two-arg calls
}
export type EventRewardGrantedData = {
	eventId: string,
	rewardItemId: string, -- LiveOpsConfig.PARTICIPATION_REWARD.rewardItemId (§6.3)
}
export type RegionDropShippedData = {
	regionId: string, -- post-launch drop region id (§7.3 step 5 Shared table)
	dropIndex: number, -- >= 1 — ordinal of the shipped drop
}

-- SPEC-M4-M5-LiveOps §12.3 — M5 monetization & session events (catalog
-- extension, not a rename — same envelope, same privacy rules, server-side
-- emission only). Payload fields verbatim from the §12.3 table; ids come
-- from ProductCatalog — emitters never pass raw id strings. No purchase
-- path fires DoubloonDelta (§8.5 step 5), so no payload carries currency
-- fields. PityTriggered is the M5 CRATE pity event (§9.3) and stays
-- distinct from the M3 dig-pity PityGuaranteeHit (SPEC-M3 §14.2) — neither
-- renames the other.
export type PurchaseCompletedData = {
	productId: string, -- ProductCatalog id (§8.6)
	priceRobux: number, -- >= 0
	productType: ProductType, -- closed enum (§8.6)
}
export type BoosterActivatedData = {
	multiplier: number, -- >= 1 (§8.6; doubloon GAINS only, §8.3.1)
	durationSeconds: number, -- >= 0 (§8.6)
}
export type CosmeticEquippedData = {
	itemId: string, -- ProductCatalog cosmetic id (§8.6)
	slot: CosmeticSlot, -- closed enum (§8.6)
}
export type CrateRolledData = {
	crateId: string, -- ProductCatalog.CRATE id (§12.5 RollCrate)
	rarity: CrateRarity, -- closed enum (§12.3)
	pityForced: boolean, -- the §9.3 engine forced this roll's tier
	rollsSinceMythic: number, -- counter at the roll (incremented BEFORE it, §9.3.2)
}
export type PityTriggeredData = {
	crateId: string,
	guaranteedTier: PityGuaranteedTier, -- closed enum legendary/mythic (§12.3)
}
export type VipPerkUsedData = {
	perk: VipPerk, -- closed enum (§10.4)
}
export type SessionEndedData = {
	durationSeconds: number, -- >= 0 (§12.3; owner ProfileService)
}

-- PC2 Lane A2 — A-lane week (goldenCurrent / fleetSurge) plunder-payout
-- event (catalog extension, not a rename — same envelope, same privacy
-- rules, server-side emission only). Rides CombatService's crate-plunder
-- doubloon payout: doubloons is the YIELDED amount (after the
-- pirateLootMultiplier seam, e.g. goldenCurrent's ×1.5), so the per-event
-- yield is measurable from this row alone — no config join needed.
export type PlunderCollectedData = {
	doubloons: number, -- >= 1 — yielded doubloons credited to the profile
}

return nil
