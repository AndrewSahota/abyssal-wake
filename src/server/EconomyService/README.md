# EconomyService

## Overview
Server-authoritative economy engine managing upgrade ladder purchases (boat hull, sails, cannons, ram, dock, museum wing, crew quarters, figureheads), nautical chart acquisitions, and daily crew wage transactions.

## Interface
- `EconomyService.purchaseUpgrade(player: Player, upgradeId: unknown): ()` — Validates and executes upgrade purchases from `SHOP_CATALOG`.
- `EconomyService.purchaseChart(player: Player, chartId: unknown): ()` — Validates and executes chart acquisitions from `CHART_CATALOG`.
- `EconomyService.hireCrewDay(player: Player): ()` — Validates and executes daily NPC crew hiring contracts.

## Invariants
- Client/Server: Server authoritative validation on all remote events. Validate distance, cooldowns, ownership, and inventory server-side.
- Enclave Ordering Covenant: On every doubloon transaction, `ProfileSync` must fire STRICTLY prior to `DoubloonDelta`. The amount passed to `DoubloonDelta` is the new total balance, never a differential.
- Validation Matrix:
  - Caller root part must reside <= 20 studs from the corresponding stand (`ShopStand`, `CartographerStand`, or `CrewQuarters`).
  - Upgrades require strict sequential progression (`currentTier + 1`).
  - Doubloon balance must be >= purchase cost.
  - Failures fail silently with zero state mutations, emitting `PurchaseRejected` telemetry with closed rejection reason enums.
- Write Suspension Guard: If `ProfileService.isWriteSuspended(player)` is true (indicating lost session lock), transactions void immediately before validation to prevent unpersistable spend.

## Side Effects
- Binds to `PurchaseUpgrade`, `PurchaseChart`, and `HireCrewDay` RemoteEvents.
- Dispatches `ProfileSync` and `DoubloonDelta` RemoteEvents to clients.
- Modifies player profile tables in `ProfileService`.
- Invokes `BoatService.applyStats` to refresh active vessel physical properties.
- Calls `CrewService.spawnHiredCrew` upon wage commitment.
- Pushes `UpgradePurchased`, `MapChartPurchased`, `WagePaid`, and `PurchaseRejected` telemetry events.

## Verification
- Run: `lune run src/tests/run.luau`
