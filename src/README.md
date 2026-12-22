# Kraken Seas Architecture Blueprint

## System Overview

Kraken Seas is an open-world maritime nautical adventure and pirate exploration experience built in pure Luau for Roblox. The game architecture is partitioned into four decoupled subsystems under `src/`:

1. **`client/`**: Client presentation, input capturing, camera recoil, local VFX/audio, and 2D/3D user interface controllers operating under StarterPlayerScripts.
2. **`server/`**: Server-authoritative game services managing persistent session-locked player profiles, procedural world generation, cannonball ballistics, multiplayer squad coordination, vendor commerce, and live boss encounters.
3. **`shared/`**: Dependency-free pure data modules, frozen configuration catalogs, profile schemas (v3), network schemas, deterministic spatial classifiers, and telemetry envelopes.
4. **`tests/`**: Headless Lune (v0.11.1) unit and integration test suites running under TestEZ to verify gameplay math, island budgets, weekly event calendars, and idempotency ledgers.

## Subdirectories & System Boundaries

- [Client](./client/README.md): Client-side controller ecosystem coordinating seven specialized modules (Atmosphere, Combat, Compass, Crew HUD, Dev GUI, HUD, and Shop) with `main.client.lua` as the sole client bootstrap entrypoint.
- [Server](./server/README.md): Authoritative server ecosystem containing `main.server.lua` bootstrap and fifteen specialized game services (Analytics, Boat, Combat, CrewQuest, Crew, DevCommand, Economy, Island, Kraken, LiveOps, Monetization, Museum, Profile, Quest, and Trade).
- [Shared](./shared/README.md): Pure data enclaves and shared contracts establishing schemas and catalogs for Branding, CombatData, LiveOpsConfig, ProductCatalog, ProfileData, ProfileSanitize, ReceiptLedger, and Telemetry.
- [Tests](./tests/README.md): Headless test harness driven by `run.luau` and TestEZ, running 228 automated specifications verifying math, serialization, procedural generation, and idempotency.

## Global Invariants

- **ProfileData & Receipts Single-Writer Enclave**: `src/shared/ProfileData/*` and `src/server/ProfileService` form a single-writer, session-locked enclave. External consumers are strictly read-only. Marketplace receipts are guarded by a durable `forceSave` barrier in `ProfileService` prior to returning `PurchaseGranted`, and recorded into a bounded FIFO `receiptLedger` (cap 512, ~20 KB) with zero currency mutations on native Robux purchases.
- **Custom Vehicle & Boat Physics Invariant**: All vessel seats enforce `VehicleSeat.MaxSpeed = 0` and `VehicleSeat.Torque = 0` to permanently disable Roblox's legacy PGS motor solver. Vessel propulsion, steering, and buoyancy are governed exclusively by custom vector forces (`VectorForce`, `AngularVelocity`, and `AlignOrientation`).
- **Server Authoritative Validation**: Remote events carry player intent only. The server authoritatively validates caller proximity (<= 15-20 studs), cooldowns, seat roles, inventory balances, and ownership before mutating state.
- **Zero-Stat-Selling & Ethical Monetization**: Neither Robux products nor Captain's Crates sell gameplay power, boat speed, cannon damage, or loot odds. Boosters extend duration rather than stacking multipliers, and booster purchases are capped at 3 per week anchored to Friday 00:00 UTC.
- **4-Gate Quality Verification**: All changes across `src/` must satisfy all 4 quality gates: 0 selene linter warnings, clean stylua formatting, 0 test failures under Lune, and clean Rojo place building.

## Global Side Effects

- **DataStore Persistence**: Player progression is persisted to DataStoreService under `KrakenSeas_Profiles_v1` using session locking with 30s heartbeat renewal, 45s stale leases, and 60s fallback kicks.
- **Network Transport**: Server dynamically instantiates 22 `RemoteEvent` instances under `ReplicatedStorage.Remotes` at server bootstrap before requiring any services, preventing client `WaitForChild` deadlocks.
- **Workspace Assemblies**: Dynamic procedural generation constructs 8 archipelago islands, terrain water pockets, and dock moorings under `Workspace.Islands`, bounded to engine part budgets (< 12,000 parts).
- **Telemetry Streaming**: PII-scrubbed gameplay and economy envelopes are queued into a bounded FIFO buffer (cap 256) and drained asynchronously to Roblox AnalyticsService.

## System Verification

- Run: `lune run src/tests/run.luau`
