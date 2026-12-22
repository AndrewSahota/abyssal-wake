# Tests

## Overview
Test runner harness and unit/integration test suites running under Lune. It validates pure Luau business logic, mathematical models, island procedural generators, configuration integrity, live-ops scheduling, receipt idempotency ledgers, and profile sanitization rules without requiring a live Roblox Studio session.

## Interface
- Test Runner Entrypoint: `run.luau` (executed via `lune run src/tests/run.luau`)
- Spec Discovery Patterns: Spec modules matching `*.spec.luau` returning test definition functions passed to `TestPlanner.createPlan`
- TestEZ Integration: Third-party testing framework (`vendor/TestEZ`, roblox/testez, Apache-2.0) driven headless via `TestPlanner` and `TestRunner`
- Verified Test Suites:
  - `CombatData.spec.luau`: Validates damage values, cannon physics constants, pirate ship tiers, Kraken phase encounters, and coordinate-based water classification.
  - `EventCalendar.spec.luau`: Validates weekly LiveOps calendar rotation, 52-week epoch alignment, and Friday 00:00 UTC cycle synchronization.
  - `Integration.spec.luau`: End-to-end archipelago generation, commercial stand placement, outpost generation, and coordinate mapping against `CompassController`.
  - `Islands.spec.luau`: Procedural island generation, bounding boxes, dock water pockets (>= 8 studs deep), 60-stud clearance rules, and the 12,000 part budget limit.
  - `Kits.spec.luau`: Procedural building kits (Palettes, CliffKit, DockKit, PropsKit, FoliageKit, LandmarkKit, ShowcaseGallery) and asset generation.
  - `LiveOpsConfig.spec.luau`: Rotation schedules, boost configurations, and event definition schemas.
  - `MonetizationWeeklyCaps.spec.luau`: Product purchase limits, weekly reset tracking, and per-user purchase ledger state.
  - `ProductCatalog.spec.luau`: Product definitions, dev product IDs, game passes, pricing, and catalog consistency.
  - `ProfileData.spec.luau`: Schema structure, versioning, default state templates, and single-writer invariants.
  - `ProfileSanitize.spec.luau`: Fail-safe sanitization, schema migration (v1 -> v3), hostile input clamping/coercion, and receipt ledger retention.
  - `ReceiptLedger.spec.luau`: Idempotency ledger append and membership queries, bounded FIFO retention (`RECEIPT_LEDGER_CAP = 512`), and mutation safety.
- Subdirectories:
  - `vendor/TestEZ`: Third-party testing framework providing `TestPlanner`, `TestRunner`, and assertion primitives.

## Invariants
- All 4 quality gates must pass: `selene src` (0 errors, 0 warnings), `stylua --check src` (clean), `lune run src/tests/run.luau` (0 failures), and `rojo build default.project.json --output kraken-seas.rbxlx`.
- Tests run headless in Lune with mocked Roblox environment where needed (`roblox.Instance`, `roblox.Vector3`, `CollectionServiceMock`, etc.).
- ProfileData and ReceiptLedger invariants: Session-locked, single-writer enclaves and strict FIFO cap retention must be asserted without data loss.
- Zero PGS motor dependency: Vehicle and boat tests honor `VehicleSeat.MaxSpeed = 0` and `VehicleSeat.Torque = 0` invariants where physics components are modeled.
- Test runner exits with status code 0 on all tests passing, and status code 1 on any test failure or execution error.

## Side Effects
- None: Pure unit and integration test assertions running in-memory under Lune with no DataModel or network persistence.

## Verification
- Run: `lune run src/tests/run.luau`
