# CombatData

## Overview
Pure-data Shared combat configuration and spatial nautical classifier for Kraken Seas (coordinator Shared Combat Contract & SPEC-M2 §11.1, extended in M3). Provides deterministic threat odds, cannonball ballistics, enemy health tables, 3-phase kraken encounter tuning, and geographic water classification for client and server combat services without external dependencies.

## Interface
- `CombatData.DAMAGE: DamageConfig`: Cannonball direct (25) and splash (12) damage values.
- `CombatData.CANNON: CannonConfig`: Stern cannon ballistics: reload cooldown (1.2 s), muzzle velocity (140 studs/s), gravity (196.2 studs/s²), and max traverse arc (±60°).
- `CombatData.ENCOUNTER_ODDS: { [WatersId]: EncounterOddsRow }`: Threat roll odds per travel leg across all waters zones (`harbor`, `midSea`, `deepKrakenBand`, `desert`, `jungle`, `burntApproach`, `burnt`, `cherry`, `cherryLagoon`, `whisperingCove`, `smugglersAtoll`, `pirateFort`).
- `CombatData.PIRATE_TIERS: PirateTiers`: Hostile boat hull HP ratings: skiff (60 HP), sloop (120 HP).
- `CombatData.KRAKEN: KrakenConfig`: 3-phase kraken event parameters: pinning tentacles (4), tentacle HP (50), eye HP (150), and eye surfaced window (15 s).
- `CombatData.WATERS: WatersConfig`: Canonical waters geometry boundaries: harbor center `Vector3.new(-400, 0, 800)`, safe harbor radius (650 studs), and deep kraken trench threshold (`Z <= -4500`).
- `CombatData.ISLAND_WATERS: { IslandWatersZone }`: Ordered spatial bounding zones for 8 archipelago islands and the Burnt Island approach.
- `CombatData.waters(position: Vector3): WatersId`: Pure spatial classifier mapping World 3D coordinates to canonical `WatersId`.
- Exported Types: `WatersId`, `WatersConfig`, `EncounterOddsRow`, `DamageConfig`, `CannonConfig`, `PirateTier`, `PirateTiers`, `KrakenConfig`, `IslandWatersZone`.

## Invariants
- Deep Immutability: All exported tables and nested entries are recursively frozen with `table.freeze` via internal `freezeDeep`.
- Deterministic Spatial Classification Order: Safe harbor zone (< 650 studs) evaluates first (guaranteeing zero threats), followed by island coastal zones in exact array order (checking `burntApproach` 400-stud ambush before general `burnt` waters), followed by the deep kraken trench (`Z <= -4500`), defaulting to `midSea`.
- Published Odds Law: Safe harbor guarantees 0% threat rolls; `deepKrakenBand` is the exclusive zone for kraken encounter rolls (0.15 chance, 0% pirate rolls); island rows govern pirate encounters and never add unrolled kraken odds.
- Custom Boat Physics Compatibility: Works in tandem with vehicle control invariants requiring `VehicleSeat.MaxSpeed = 0` and `VehicleSeat.Torque = 0` to disable default PGS motors for custom propulsion forces.
- Pure Planar Math: Ignores altitude (Y axis), computing planar XZ Euclidean distance and axis-aligned bounding boxes safely on both client and server.

## Side Effects
- None (pure mathematical classifier and frozen data).

## Verification
- Run: `lune run src/tests/run.luau`
