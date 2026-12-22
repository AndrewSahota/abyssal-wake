--!strict
-- Telemetry — pure Shared event module for the Kraken Seas v1 funnel
-- (SPEC-M5 §2). Frozen event-name constants, one typed builder per catalog
-- event, and an internal queue whose flush() is deliberately a drain-and-return
-- stub: the future server-side AnalyticsService wrapper is the transport.
-- No services, no instances, no remotes, no HTTP; once-per-player guards
-- (boardedOnce, firstIslandOnce, ...) live in the emitting services.

local Types = require(script.Types)

local Telemetry = {}

--------------------------------------------------------------------------------
-- Event name constants (SPEC-M5 §2.2 — emitters reference these, never raw strings)
--------------------------------------------------------------------------------

local EVENTS: { [string]: Types.EventName } = table.freeze({
	Joined = "Joined",
	BoardedBoat = "BoardedBoat",
	FirstIsland = "FirstIsland",
	FirstTreasure = "FirstTreasure",
	FirstSale = "FirstSale",
	Day2Return = "Day2Return",
	PirateAmbushStart = "PirateAmbushStart",
	PirateAmbushEnd = "PirateAmbushEnd",
	KrakenPhaseStart = "KrakenPhaseStart",
	KrakenPhaseEnd = "KrakenPhaseEnd",
	BoatDestroyed = "BoatDestroyed",
	UpgradePurchased = "UpgradePurchased",
	QuestCompleted = "QuestCompleted",
	MuseumDonated = "MuseumDonated",
	IslandUnlocked = "IslandUnlocked",
	CrewJoined = "CrewJoined",
	PlayerScooped = "PlayerScooped",
	-- SPEC-M3 §14.2 — M3 progression events (catalog extension, not a rename).
	MapChartPurchased = "MapChartPurchased",
	WagePaid = "WagePaid",
	DailyQuestsGenerated = "DailyQuestsGenerated",
	StreakRepaired = "StreakRepaired",
	PityGuaranteeHit = "PityGuaranteeHit",
	PurchaseRejected = "PurchaseRejected",
	-- SPEC-M4-M5-LiveOps §12.3 — M4 co-op & live-ops events (catalog
	-- extension, not a rename). CrewJoined/PlayerScooped already sit above
	-- (SPEC-M5 §1.4) and are not repeated.
	RoleChanged = "RoleChanged",
	NpcHired = "NpcHired",
	Overboard = "Overboard",
	SquadQuestAccepted = "SquadQuestAccepted",
	SquadQuestCompleted = "SquadQuestCompleted",
	EventWindowStart = "EventWindowStart",
	EventParticipated = "EventParticipated",
	EventRewardGranted = "EventRewardGranted",
	RegionDropShipped = "RegionDropShipped",
	-- SPEC-M4-M5-LiveOps §12.3 — M5 monetization & session events (catalog
	-- extension, not a rename). Product/crate ids come from ProductCatalog —
	-- emitters never pass raw id strings. PityTriggered (M5 crate pity, §9.3)
	-- stays distinct from the M3 dig-pity PityGuaranteeHit.
	PurchaseCompleted = "PurchaseCompleted",
	BoosterActivated = "BoosterActivated",
	CosmeticEquipped = "CosmeticEquipped",
	CrateRolled = "CrateRolled",
	PityTriggered = "PityTriggered",
	VipPerkUsed = "VipPerkUsed",
	SessionEnded = "SessionEnded",
	-- PC2 Lane A2 — A-lane week (goldenCurrent / fleetSurge): the plunder
	-- doubloon payout (catalog extension, not a rename). goldenCurrent /
	-- fleetSurge are LiveOpsConfig.LAUNCH_EVENTS ids — they ride the EXISTING
	-- EventWindowStart / EventParticipated / EventRewardGranted events above
	-- and add no catalog names of their own; PlunderCollected is the one new
	-- event the A-lane yield measurement needs.
	PlunderCollected = "PlunderCollected",
})

Telemetry.EVENTS = EVENTS

Telemetry.FUNNEL_EVENTS = table.freeze({ "Joined", "BoardedBoat", "FirstIsland", "FirstTreasure", "FirstSale" })

local funnelStage: { [Types.EventName]: number } = {}
for index, eventName in Telemetry.FUNNEL_EVENTS do
	funnelStage[eventName] = index
end

--------------------------------------------------------------------------------
-- Envelope construction (SPEC-M5 §1.1)
--------------------------------------------------------------------------------

local function envelope(eventName: Types.EventName, userId: number, data: { [string]: any }): Types.Envelope
	return {
		event = eventName,
		userId = userId,
		t = os.time(),
		data = data,
	}
end

--------------------------------------------------------------------------------
-- Typed builders — one per catalog event; callers pass pre-validated values,
-- builders never read game state (SPEC-M5 §2.2).
--------------------------------------------------------------------------------

-- SPEC-M5 §1.2 — funnel + retention events.

function Telemetry.newJoined(userId: number): Types.Envelope
	return envelope(EVENTS.Joined, userId, {})
end

function Telemetry.newBoardedBoat(userId: number, boatTier: number): Types.Envelope
	return envelope(EVENTS.BoardedBoat, userId, { boatTier = boatTier })
end

function Telemetry.newFirstIsland(userId: number, islandId: string, travelSeconds: number): Types.Envelope
	return envelope(EVENTS.FirstIsland, userId, { islandId = islandId, travelSeconds = travelSeconds })
end

function Telemetry.newFirstTreasure(userId: number, itemId: string): Types.Envelope
	return envelope(EVENTS.FirstTreasure, userId, { itemId = itemId })
end

function Telemetry.newFirstSale(userId: number, payout: number, newTotal: number, itemsSold: number): Types.Envelope
	return envelope(EVENTS.FirstSale, userId, {
		payout = payout,
		newTotal = newTotal,
		itemsSold = itemsSold,
	})
end

function Telemetry.newDay2Return(userId: number, daysSinceLast: number): Types.Envelope
	return envelope(EVENTS.Day2Return, userId, { daysSinceLast = daysSinceLast })
end

-- SPEC-M5 §1.3 — M2 forward-looking combat events.

function Telemetry.newPirateAmbushStart(
	userId: number,
	ambushId: string,
	boatTier: number,
	playerCount: number
): Types.Envelope
	return envelope(EVENTS.PirateAmbushStart, userId, {
		ambushId = ambushId,
		boatTier = boatTier,
		playerCount = playerCount,
	})
end

function Telemetry.newPirateAmbushEnd(
	userId: number,
	ambushId: string,
	outcome: Types.AmbushOutcome,
	durationSeconds: number
): Types.Envelope
	return envelope(EVENTS.PirateAmbushEnd, userId, {
		ambushId = ambushId,
		outcome = outcome,
		durationSeconds = durationSeconds,
	})
end

function Telemetry.newKrakenPhaseStart(
	userId: number,
	phase: Types.KrakenPhase,
	boatTier: number,
	playerCount: number
): Types.Envelope
	return envelope(EVENTS.KrakenPhaseStart, userId, {
		phase = phase,
		boatTier = boatTier,
		playerCount = playerCount,
	})
end

function Telemetry.newKrakenPhaseEnd(
	userId: number,
	phase: Types.KrakenPhase,
	cleared: boolean,
	durationSeconds: number
): Types.Envelope
	return envelope(EVENTS.KrakenPhaseEnd, userId, {
		phase = phase,
		cleared = cleared,
		durationSeconds = durationSeconds,
	})
end

function Telemetry.newBoatDestroyed(
	userId: number,
	cause: Types.DestructionCause,
	boatTier: number,
	aboardCount: number
): Types.Envelope
	return envelope(EVENTS.BoatDestroyed, userId, {
		cause = cause,
		boatTier = boatTier,
		aboardCount = aboardCount,
	})
end

-- SPEC-M5 §1.4 — M3/M4 forward-looking progression & social events.

function Telemetry.newUpgradePurchased(
	userId: number,
	upgradeId: Types.UpgradeId,
	tier: number,
	cost: number,
	balanceAfter: number
): Types.Envelope
	return envelope(EVENTS.UpgradePurchased, userId, {
		upgradeId = upgradeId,
		tier = tier,
		cost = cost,
		balanceAfter = balanceAfter,
	})
end

function Telemetry.newQuestCompleted(userId: number, questId: string, rewardDoubloons: number): Types.Envelope
	return envelope(EVENTS.QuestCompleted, userId, { questId = questId, rewardDoubloons = rewardDoubloons })
end

function Telemetry.newMuseumDonated(userId: number, itemId: string, duplicate: boolean): Types.Envelope
	return envelope(EVENTS.MuseumDonated, userId, { itemId = itemId, duplicate = duplicate })
end

function Telemetry.newIslandUnlocked(userId: number, islandId: string, unlockIndex: number): Types.Envelope
	return envelope(EVENTS.IslandUnlocked, userId, { islandId = islandId, unlockIndex = unlockIndex })
end

function Telemetry.newCrewJoined(userId: number, crewSize: number): Types.Envelope
	return envelope(EVENTS.CrewJoined, userId, { crewSize = crewSize })
end

function Telemetry.newPlayerScooped(userId: number, scooperUserId: number, rescuedUserId: number): Types.Envelope
	return envelope(EVENTS.PlayerScooped, userId, {
		scooperUserId = scooperUserId,
		rescuedUserId = rescuedUserId,
	})
end

-- SPEC-M3 §14.2 — M3 progression events. Same envelope, same privacy rules,
-- server-side emission only (§14 preamble); payload fields verbatim from the
-- §14.2 table. Emission cadence is TUNE AT PLAYTEST (e.g. PurchaseRejected
-- may be sampled if noisy); the M5 flush-stub transport seam is unchanged.

function Telemetry.newMapChartPurchased(
	userId: number,
	chartId: string,
	cost: number,
	keyItemConsumed: string,
	balanceAfter: number
): Types.Envelope
	return envelope(EVENTS.MapChartPurchased, userId, {
		chartId = chartId,
		cost = cost,
		keyItemConsumed = keyItemConsumed,
		balanceAfter = balanceAfter,
	})
end

function Telemetry.newWagePaid(
	userId: number,
	npcCount: number,
	totalWage: number,
	crewLevel: number,
	balanceAfter: number
): Types.Envelope
	return envelope(EVENTS.WagePaid, userId, {
		npcCount = npcCount,
		totalWage = totalWage,
		crewLevel = crewLevel,
		balanceAfter = balanceAfter,
	})
end

function Telemetry.newDailyQuestsGenerated(userId: number, boardDay: number, questIds: { string }): Types.Envelope
	return envelope(EVENTS.DailyQuestsGenerated, userId, {
		boardDay = boardDay,
		questIds = questIds,
	})
end

function Telemetry.newStreakRepaired(userId: number, cost: number, restoredStreak: number): Types.Envelope
	return envelope(EVENTS.StreakRepaired, userId, {
		cost = cost,
		restoredStreak = restoredStreak,
	})
end

function Telemetry.newPityGuaranteeHit(userId: number, itemId: string, rollsSpent: number): Types.Envelope
	return envelope(EVENTS.PityGuaranteeHit, userId, {
		itemId = itemId,
		rollsSpent = rollsSpent,
	})
end

function Telemetry.newPurchaseRejected(
	userId: number,
	remote: Types.PurchaseRemote,
	reason: Types.PurchaseRejectReason
): Types.Envelope
	return envelope(EVENTS.PurchaseRejected, userId, {
		remote = remote,
		reason = reason,
	})
end

-- SPEC-M4-M5-LiveOps §12.3 — M4 co-op & live-ops events. Same envelope,
-- same privacy rules, server-side emission only (§12.3 preamble); payload
-- fields verbatim from the §12.3 table. Event ids come from
-- LiveOpsConfig.LAUNCH_EVENTS — emitters never pass raw id strings.
-- PlayerScooped/CrewJoined already exist above (SPEC-M5 §1.4) — not
-- duplicated here.

function Telemetry.newRoleChanged(userId: number, role: Types.CrewRole, isNpc: boolean): Types.Envelope
	return envelope(EVENTS.RoleChanged, userId, { role = role, isNpc = isNpc })
end

function Telemetry.newNpcHired(userId: number, role: Types.NpcCrewRole, fee: number, crewLevel: number): Types.Envelope
	return envelope(EVENTS.NpcHired, userId, {
		role = role,
		fee = fee,
		crewLevel = crewLevel,
	})
end

function Telemetry.newOverboard(userId: number, cause: Types.OverboardCause): Types.Envelope
	return envelope(EVENTS.Overboard, userId, { cause = cause })
end

function Telemetry.newSquadQuestAccepted(userId: number, questId: string, crewSize: number): Types.Envelope
	return envelope(EVENTS.SquadQuestAccepted, userId, { questId = questId, crewSize = crewSize })
end

function Telemetry.newSquadQuestCompleted(
	userId: number,
	questId: string,
	payoutEach: number,
	participants: number
): Types.Envelope
	return envelope(EVENTS.SquadQuestCompleted, userId, {
		questId = questId,
		payoutEach = payoutEach,
		participants = participants,
	})
end

function Telemetry.newEventWindowStart(userId: number, eventId: string, durationSeconds: number): Types.Envelope
	return envelope(EVENTS.EventWindowStart, userId, {
		eventId = eventId,
		durationSeconds = durationSeconds,
	})
end

-- PC2 Lane A2 (A-lane): utcDay added ADDITIVELY — first qualifying action
-- per player per event per UTC day, deduped by LiveOpsService's EventDay_*
-- day-flag bookkeeping (no separate state). Same event name, same eventId
-- field; utcDay is omitted when a legacy two-arg call does not pass it.
function Telemetry.newEventParticipated(userId: number, eventId: string, utcDay: number?): Types.Envelope
	return envelope(
		EVENTS.EventParticipated,
		userId,
		if utcDay ~= nil then { eventId = eventId, utcDay = utcDay } else { eventId = eventId }
	)
end

function Telemetry.newEventRewardGranted(userId: number, eventId: string, rewardItemId: string): Types.Envelope
	return envelope(EVENTS.EventRewardGranted, userId, {
		eventId = eventId,
		rewardItemId = rewardItemId,
	})
end

function Telemetry.newRegionDropShipped(userId: number, regionId: string, dropIndex: number): Types.Envelope
	return envelope(EVENTS.RegionDropShipped, userId, {
		regionId = regionId,
		dropIndex = dropIndex,
	})
end

-- SPEC-M4-M5-LiveOps §12.3 — M5 monetization & session events. Same envelope,
-- same privacy rules, server-side emission only (§12.3 preamble); payload
-- fields verbatim from the §12.3 table. Product/crate ids come from
-- ProductCatalog — emitters never pass raw id strings. No purchase path
-- fires DoubloonDelta (§8.5 step 5), so these builders carry no currency
-- fields by construction. PityTriggered (M5 crate pity, §9.3) is distinct
-- from PityGuaranteeHit (M3 dig pity, SPEC-M3 §14.2) — both stay in the
-- catalog, neither renamed.

function Telemetry.newPurchaseCompleted(
	userId: number,
	productId: string,
	priceRobux: number,
	productType: Types.ProductType
): Types.Envelope
	return envelope(EVENTS.PurchaseCompleted, userId, {
		productId = productId,
		priceRobux = priceRobux,
		productType = productType,
	})
end

function Telemetry.newBoosterActivated(userId: number, multiplier: number, durationSeconds: number): Types.Envelope
	return envelope(EVENTS.BoosterActivated, userId, {
		multiplier = multiplier,
		durationSeconds = durationSeconds,
	})
end

function Telemetry.newCosmeticEquipped(userId: number, itemId: string, slot: Types.CosmeticSlot): Types.Envelope
	return envelope(EVENTS.CosmeticEquipped, userId, {
		itemId = itemId,
		slot = slot,
	})
end

function Telemetry.newCrateRolled(
	userId: number,
	crateId: string,
	rarity: Types.CrateRarity,
	pityForced: boolean,
	rollsSinceMythic: number
): Types.Envelope
	return envelope(EVENTS.CrateRolled, userId, {
		crateId = crateId,
		rarity = rarity,
		pityForced = pityForced,
		rollsSinceMythic = rollsSinceMythic,
	})
end

function Telemetry.newPityTriggered(
	userId: number,
	crateId: string,
	guaranteedTier: Types.PityGuaranteedTier
): Types.Envelope
	return envelope(EVENTS.PityTriggered, userId, {
		crateId = crateId,
		guaranteedTier = guaranteedTier,
	})
end

function Telemetry.newVipPerkUsed(userId: number, perk: Types.VipPerk): Types.Envelope
	return envelope(EVENTS.VipPerkUsed, userId, { perk = perk })
end

function Telemetry.newSessionEnded(userId: number, durationSeconds: number): Types.Envelope
	return envelope(EVENTS.SessionEnded, userId, { durationSeconds = durationSeconds })
end

-- PC2 Lane A2 — A-lane week (goldenCurrent / fleetSurge) events. Catalog
-- extension, not a rename: same envelope, same privacy rules, server-side
-- emission only. EventParticipated/EventRewardGranted already exist above
-- (SPEC-M4-M5-LiveOps §12.3) and are not re-declared. PlunderCollected
-- rides CombatService's crate-plunder doubloon payout; doubloons is the
-- YIELDED amount (after the pirateLootMultiplier seam, e.g. goldenCurrent's
-- ×1.5) — a number, never a name or free text.

function Telemetry.newPlunderCollected(userId: number, doubloons: number): Types.Envelope
	return envelope(EVENTS.PlunderCollected, userId, { doubloons = doubloons })
end

--------------------------------------------------------------------------------
-- Queue + flush stub (SPEC-M5 §2.2) — the transport seam for a future
-- server-side AnalyticsService wrapper; flush() drains and returns the batch.
--------------------------------------------------------------------------------

local MAX_QUEUE = 256
local queue: { Types.Envelope } = {}
local droppedCount = 0

-- Append; when full, drop the OLDEST event so fresh funnel data survives.
function Telemetry.push(envelope_: Types.Envelope): ()
	if #queue >= MAX_QUEUE then
		table.remove(queue, 1)
		droppedCount += 1
	end
	table.insert(queue, envelope_)
end

function Telemetry.flush(): { Types.Envelope }
	local batch = queue
	queue = {}
	return batch
end

function Telemetry.pendingCount(): number
	return #queue
end

function Telemetry.droppedCount(): number
	return droppedCount
end

--------------------------------------------------------------------------------
-- Funnel-stage helper (SPEC-M5 §2.2) — Joined(1) → ... → FirstSale(5);
-- Day2Return is retention, not a funnel stage.
--------------------------------------------------------------------------------

function Telemetry.funnelStageOf(eventName: Types.EventName): number?
	return funnelStage[eventName]
end

return Telemetry
