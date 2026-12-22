# LiveOpsService

## Overview
Server coordinator for the recurring 6-week live-ops event calendar, providing deterministic event rotation, harbor cosmetic dressing toggles, gameplay modifier query seams for consuming services, and event telemetry tracking.

## Interface
- `LiveOpsService.getModifier(kind: LiveOpsConfig.EventModifierKind): number` — Queries the active numerical multiplier for gameplay mechanics (`saleMultiplier`, `krakenChanceMultiplier`, `pirateChanceMultiplier`, `pirateLootMultiplier`).
- `LiveOpsService.getActiveEvent(): LiveOpsConfig.EventDef` — Returns the current active weekly event definition.
- `LiveOpsService.getWindowState(): { eventId: string, secondsRemaining: number, windowIndex: number }` — Returns current event window metadata and countdown timer.
- `LiveOpsService.notifyQualifyingAction(player: Player): ()` — Notifies player participation in an active weekly event for telemetry tracking.
- `LiveOpsService.shipRegionDrop(regionId: string, dropIndex: number): ()` — Records content drop telemetry for scheduled live-ops updates.

## Invariants
- Clock-derived state: Weekly event windows are calculated purely from clock arithmetic anchored to Friday 00:00 UTC over `LiveOpsConfig.LAUNCH_EVENTS`. Zero persistent event state in DataStore.
- Decoupled modifier application: Consumer services (`TradeService`, `CombatService`, `KrakenService`) query modifiers via `getModifier` and integrate them into their own internal calculations; `LiveOpsService` never mutates external services directly.
- Geometry toggling: Harbor visual dressing changes are achieved strictly by toggling the transparency and collidability of pre-authored instances tagged via CollectionService.
- Client synchronization rate limit: Client `EventStateRequest` invocations are rate-limited to 1 Hz per player; excess calls drop silently.

## Side Effects
- Connects to `EventStateRequest` RemoteEvent and returns window state payloads to requesting clients.
- Adjusts properties on tagged harbor decoration instances under `Workspace`.
- Broadcasts server-wide event rotation announcements via `KrakenBanner` RemoteEvent.
- Emits `EventWindowStart`, `EventParticipated`, and `RegionDropShipped` telemetry events.

## Verification
- Run: `lune run src/tests/run.luau`
