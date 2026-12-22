# Server

## Overview
Core server execution domain for Kraken Seas, containing the singleton runtime bootstrap script (`main.server.lua`) and fifteen specialized game services. The server subsystem enforces full authoritative validation over boat physics, session-locked profile storage, naval combat, archipelago world construction, daily quests, multiplayer crews, live-ops event cycles, and marketplace monetization.

### Bootstrap Protocol (`main.server.lua`)
- **Remote Creation**: Instantiates `ReplicatedStorage.Remotes` and all 22 contract `RemoteEvent` instances dynamically before any service module is required, preventing client/server `WaitForChild` deadlocks.
- **Spawn Geometry**: Instantiates the canonical harbor `SpawnLocation` with 180° orientation facing out toward the sea docks.
- **Service Dependency Chain**: Requires all fifteen service singletons in strict dependency sequence (`ProfileService` through `AnalyticsService`).
- **Cross-Service Seams**: Binds event listeners between subsystems (digs, combat, voyages, sales, and donations routed into `QuestService`, `CrewQuestService`, and `LiveOpsService`).

## Subdirectories & Boundaries
- [AnalyticsService](./AnalyticsService/README.md) - Server-side telemetry queue drain and privacy-filtered transport to Roblox AnalyticsService.
- [BoatService](./BoatService/README.md) - Vessel physical locomotion (VectorForce/AngularVelocity/AlignOrientation), network ownership, and wreck lifecycle.
- [CombatService](./CombatService/README.md) - Server-authoritative cannon ballistics, projectile simulation, hostile pirate skiff AI, and combat plunder.
- [CrewQuestService](./CrewQuestService/README.md) - Multiplayer squad quest rolls, aboard validation, shared objective tracking, and crew reward distribution.
- [CrewService](./CrewService/README.md) - Player seat role state management and hired NPC crew lifecycles (automated patchers and gunners).
- [DevCommandService](./DevCommandService/README.md) - Administrative command authorization and debug execution chokepoint for Studio and authorized developers.
- [EconomyService](./EconomyService/README.md) - Boat and island upgrade purchases, sea charts, and crew day wages with strict sync-before-delta ordering.
- [IslandService](./IslandService/README.md) - World terrain water, hybrid horizon plane, 8-island archipelago assembly, commercial stands, and dig site pity engine.
- [KrakenService](./KrakenService/README.md) - Multi-phase Kraken boss encounter (Grab, Pull, Eye), tentacle physics welds, whirlpool forces, and defeat rewards.
- [LiveOpsService](./LiveOpsService/README.md) - Deterministic 6-week live-ops event calendar, harbor prop toggling, and gameplay modifier distribution.
- [MonetizationService](./MonetizationService/README.md) - `ProcessReceipt` idempotency ledger, durable save barriers, crate opening pity engine, weekly caps, and VIP features.
- [MuseumService](./MuseumService/README.md) - Harbor museum exhibits, artifact donations, wing tier capacity ladders, and legendary enshrinement broadcasts.
- [ProfileService](./ProfileService/README.md) - Session-locked DataStore v2 persistence, single-writer enclave, write suspension on lock loss, and schema migration.
- [QuestService](./QuestService/README.md) - Daily 3-quest board rolls, auto-granted rewards, streak grace/repair offers, and daily free marked maps.
- [TradeService](./TradeService/README.md) - Proximity-checked vendor stands, inventory sales, quest-item protection, and Doubloon Festival scaling.

## Invariants
- **ProfileData & Receipts Single-Writer Enclave**: `src/shared/ProfileData/*` and `src/server/ProfileService` form a single-writer, session-locked enclave. Durable receipt saving with `forceSave` barrier before returning `PurchaseGranted`.
- **Boat Physics Invariant**: `VehicleSeat.MaxSpeed = 0` and `VehicleSeat.Torque = 0` to disable PGS motors in favor of custom vector forces (`VectorForce`, `AngularVelocity`, `AlignOrientation`).
- **Client/Server Authority**: Server authoritative validation on all remote events. Validate distance, cooldowns, ownership, and inventory server-side.
- **Dynamic Remote Creation**: `main.server.lua` creates `ReplicatedStorage.Remotes` and all 22 `RemoteEvent` instances before requiring services to eliminate `WaitForChild` deadlocks.
- **Sole Entrypoint**: `main.server.lua` is the only `.server.lua` script in the project.

## Side Effects
- Spawns all 22 contract `RemoteEvent` instances in `ReplicatedStorage.Remotes`.
- Instantiates the 180-degree rotated harbor `SpawnLocation`.
- Requires all 15 services in dependency order, binding cross-service notification seams.

## Verification
- Run: `lune run src/tests/run.luau`
