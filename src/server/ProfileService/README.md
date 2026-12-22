# ProfileService

## Overview
Session-locked DataStore v2 persistence manager acting as the single-writer authority for player profiles, managing atomic lease acquisition, background autosaves, durable save barriers, write suspension on lock loss, and schema migration (v1 -> v2 -> v3).

## Interface
- `ProfileService.getProfile(player: Player): Profile?` — Retrieves the active in-memory profile table for a connected player.
- `ProfileService.isLoaded(player: Player): boolean` — Returns true if the player's profile is loaded and the session lock is held.
- `ProfileService.fireSync(player: Player): ()` — Serializes and replicates the current profile state to the client via `ProfileSync`.
- `ProfileService.forceSave(player: Player): boolean` — Enqueues an immediate profile save through the session queue and yields until confirmed durable in DataStore.
- `ProfileService.isWriteSuspended(player: Player): boolean` — Returns true if the session lock is lost or unreclaimed, indicating that profile writes must suspend.

## Invariants
- ProfileData & Receipts: `src/shared/ProfileData/*` and `src/server/ProfileService` are single-writer, session-locked enclaves. Durable receipt saving with `forceSave` barrier before `PurchaseGranted`.
- Session Locking & Leases:
  - Locks are claimed and released atomically via `UpdateAsync`.
  - Reclaim heartbeat runs every 30 seconds to refresh held leases.
  - Stale lock timeout is set to 45 seconds (1.5x heartbeat interval), guaranteeing that crashed locks unlock before the 60-second player join kick timeout.
  - Release is executed exclusively upon successful final DataStore save.
- Write Suspension & Reclaim Merging:
  - When lock renewal fails, `isWriteSuspended` becomes true; dependent transaction services must void or abort mutations.
  - Successful reclaim merges the DataStore copy into existing in-memory tables in place to preserve active table references.
- Sync Order Covenant:
  - `ProfileSync` must fire STRICTLY prior to `DoubloonDelta` on any state update so client balance displays match the authoritative profile state.
- Durability Barrier:
  - `forceSave` yields until the DataStore write is confirmed; `MonetizationService.ProcessReceipt` requires `forceSave(player) == true` before returning `PurchaseGranted`.

## Side Effects
- Reads and writes player records in `DataStoreService` under `"KrakenSeas_Profiles_v1"`.
- Binds to `Players.PlayerAdded`, `Players.PlayerRemoving`, and `game:BindToClose`.
- Dispatches `ProfileSync` and `DoubloonDelta` RemoteEvents.
- Kicks players exceeding the 60-second load claim timeout.
- Pushes `Joined` and `SessionEnded` telemetry events.

## Verification
- Run: `lune run src/tests/run.luau`
