# TradeService

## Overview
Server manager for vendor commerce, handling "Sell All" proximity prompt interactions and per-item inventory sales at tagged harbor and island vendor stands.

## Interface
- `TradeService.setSaleListener(fn: SaleListener): ()` — Registers quest progress listener for treasure sale events.
- `TradeService.sellAll(player: Player): ()` — Sells all non-quest treasure items from a player's inventory in a single transaction.
- `TradeService.sellStack(player: Player, itemId: string, count: number): ()` — Validates and sells a single held stack of treasure items.

## Invariants
- Client/Server: Server authoritative validation on all remote events.
- Distance Verification: Requests over `SellTreasure` require caller character root part to be within `MAX_TRADE_DISTANCE` (15 studs) of an active tagged `VendorStand`.
- Progression Item Immunity: Items flagged with `questKey == true` in `TREASURE_CATALOG` cannot be liquidated; "Sell All" skips them, and per-item sell requests reject fail-silent.
- Stack Validation: `sellStack` requires the sent count to match the full held stack count of that item; partial stack splits reject.
- Ordering Covenant: `ProfileSync` must fire STRICTLY prior to `DoubloonDelta(newTotal, "sell")` so client audio chimes correspond to matching balances.
- Event Multipliers: Integrates `LiveOpsService.getModifier("saleMultiplier")`, scaling doubloon revenue during festival windows while rounding to whole integers.

## Side Effects
- Binds `ProximityPrompt` on tagged `VendorStand` parts in `Workspace`.
- Connects to `SellTreasure` RemoteEvent.
- Dispatches `ProfileSync` and `DoubloonDelta` RemoteEvents to clients.
- Modifies player doubloons, inventory stacks, and `stats.sells` in `ProfileService`.
- Emits `FirstSale` telemetry event.

## Verification
- Run: `lune run src/tests/run.luau`
