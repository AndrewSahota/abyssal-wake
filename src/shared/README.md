# shared

## Overview
Authoritative, dependency-free contracts, frozen catalogs, spatial classifiers, profile schemas, and telemetry definitions shared across server and client boundaries in Kraken Seas. Modules under `src/shared` contain pure Luau logic and static data structures without direct dependencies on Roblox services, network remotes, or game world instances.

Key architectural boundaries enforced across this subtree:
- Single-Writer Profile & Receipt Enclave: `src/shared/ProfileData/*` and `src/server/ProfileService` form a strict single-writer session enclave. ProfileData schemas are versioned (v3) and strictly read-only for consumers. `ReceiptLedger` guarantees bounded (512 entries ≈ 20 KB), durable, and idempotent transaction deduplication without granting doubloons (`DoubloonDelta` separation).
- Custom Boat Physics Compatibility: Spatial and threat systems align with the physics contract where `VehicleSeat.MaxSpeed = 0` and `VehicleSeat.Torque = 0` disable legacy PGS motors to support custom vector force propulsion.
- Authoritative Client/Server Validation: Shared contracts define canonical remote event payloads, catalog prices, telemetry envelopes, and published encounter odds. Clients only request prompts or render configurations; all state mutations are validated server-side.

## Subdirectories & Boundaries
- Branding: [Branding/README.md](./Branding/README.md) - Single source of truth for user-facing game title and brand identity configuration.
- CombatData: [CombatData/README.md](./CombatData/README.md) - Deep-frozen combat parameters, cannon ballistics, enemy health tables, encounter odds, and spatial waters classifier.
- LiveOpsConfig: [LiveOpsConfig/README.md](./LiveOpsConfig/README.md) - Weekly live-ops rotation schedule, event modifiers, decorative prop tags, and participation reward rules.
- ProductCatalog: [ProductCatalog/README.md](./ProductCatalog/README.md) - Robux product catalog, cosmetic crate odds, doubloon booster rules, spend limits, and zero-stat monetization covenant.
- ProfileData: [ProfileData/README.md](./ProfileData/README.md) - Canonical player profile schema (v3), progression catalogs, wage tables, chart ladders, and sequential migration logic.
- ProfileSanitize: [ProfileSanitize/README.md](./ProfileSanitize/README.md) - Defensive DataStore profile sanitization, NaN protection, catalog verification, and self-healing normalization.
- ReceiptLedger: [ReceiptLedger/README.md](./ReceiptLedger/README.md) - Bounded (512 entries) in-place FIFO array primitives for marketplace receipt idempotency.
- Telemetry: [Telemetry/README.md](./Telemetry/README.md) - Closed event schemas, typed envelope builders, and bounded in-memory buffer for privacy-compliant analytics.

## Verification
- Run: `lune run src/tests/run.luau`
