# Telemetry

## Overview
Pure Shared telemetry event definitions, typed envelope builders, and FIFO buffer stub for game funnel analysis, progression monitoring, and monetization metrics (SPEC-M5 §1–§3; SPEC-M3 §14; SPEC-M4-M5-LiveOps §12.3). Provides strict privacy enforcement, closed event enums, and transport-agnostic queuing for upstream analytics dispatchers.

## Interface
- `Telemetry.EVENTS: { [string]: Types.EventName }`: Frozen dictionary containing 40 canonical event name constants (SPEC-M5 §1–§3, SPEC-M3 §14, SPEC-M4-M5-LiveOps §12.3, and the PC2 Lane A2 `PlunderCollected` — 39 pre-A2 names + 1).
- `Telemetry.FUNNEL_EVENTS: { string }`: Frozen array of core acquisition funnel stages (`"Joined"`, `"BoardedBoat"`, `"FirstIsland"`, `"FirstTreasure"`, `"FirstSale"`).
- Typed Envelope Builders:
  - Funnel & Retention: `newJoined`, `newBoardedBoat`, `newFirstIsland`, `newFirstTreasure`, `newFirstSale`, `newDay2Return`.
  - Threats & Combat: `newPirateAmbushStart`, `newPirateAmbushEnd`, `newKrakenPhaseStart`, `newKrakenPhaseEnd`, `newBoatDestroyed`.
  - Progression & Economy: `newUpgradePurchased`, `newQuestCompleted`, `newMuseumDonated`, `newIslandUnlocked`, `newCrewJoined`, `newPlayerScooped`, `newMapChartPurchased`, `newWagePaid`, `newDailyQuestsGenerated`, `newStreakRepaired`, `newPityGuaranteeHit`, `newPurchaseRejected`.
  - Co-op & Live-Ops: `newRoleChanged`, `newNpcHired`, `newOverboard`, `newSquadQuestAccepted`, `newSquadQuestCompleted`, `newEventWindowStart`, `newEventParticipated`, `newEventRewardGranted`, `newRegionDropShipped`, `newPlunderCollected`.
  - Monetization & Session: `newPurchaseCompleted`, `newBoosterActivated`, `newCosmeticEquipped`, `newCrateRolled`, `newPityTriggered`, `newVipPerkUsed`, `newSessionEnded`.
- Queue Operations:
  - `Telemetry.push(envelope: Types.Envelope): ()`: Enqueues an event into the FIFO buffer (evicting oldest on overflow).
  - `Telemetry.flush(): { Types.Envelope }`: Drains and returns the current batch of buffered envelopes.
  - `Telemetry.pendingCount(): number`: Returns the number of currently buffered envelopes.
  - `Telemetry.droppedCount(): number`: Total count of evicted events due to buffer capacity saturation.
  - `Telemetry.funnelStageOf(eventName: Types.EventName): number?`: Returns 1-based index for core funnel events.
- Submodules:
  - `Types`: [Types.luau](./Types.luau) - Closed unions and structural payload contracts (`EventName`, `Envelope`, `AmbushOutcome`, `KrakenPhase`, `DestructionCause`, `UpgradeId`, `PurchaseRemote`, `PurchaseRejectReason`, `CrewRole`, `NpcCrewRole`, `OverboardCause`, `ProductType`, `CosmeticSlot`, `CrateRarity`, `PityGuaranteedTier`, `VipPerk`, etc.).

## Invariants
- PII and Privacy Compliance: User tracking is restricted to integer `userId`; player names, display names, and freeform text are strictly prohibited (SPEC-M5 §3.1; Protocol §2.4).
- Closed Union Payload Values: All string parameters must originate from closed enums or frozen catalog IDs (`ProductCatalog`, `LiveOpsConfig`, `ProfileData`); unvalidated string literals are banned.
- Bounded Ring Buffer: FIFO buffer is capped at 256 envelopes (`MAX_QUEUE`); when full, index 1 is evicted to ensure real-time funnel signals survive during high churn.
- Transport Decoupling: Contains zero network, remote event, HTTP, or service calls; batch transport is owned entirely by server-side analytics handlers.

## Side Effects
- `Telemetry.push` mutates internal queue state and increments `droppedCount` on overflow.
- `Telemetry.flush` clears the internal queue array.

## Verification
- Run: `lune run src/tests/run.luau`
