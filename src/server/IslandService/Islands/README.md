# IslandService/Islands

## Overview
Procedural island builders and master archipelago orchestrator assembling the 8 canonical islands of Kraken Seas (HarborBay, CherryLagoon, WhisperingCove, SmugglersAtoll, DesertShoals, JungleRuins, PirateFort, and BurntIsland) under Fisch-style low-poly modular aesthetics.

## Interface
- `ArchipelagoBuilder.BUDGET_MAX_PARTS: number` — Maximum engine part budget ceiling (12,000 parts).
- `ArchipelagoBuilder.getIslandCoordinates(): { [string]: Vector3 }` — Returns canonical coordinate map for all 8 islands.
- `ArchipelagoBuilder.getIslandBounds(): { [string]: IslandBounds }` — Returns AABB and radial boundary definitions per island.
- `ArchipelagoBuilder.getWaterPockets(): { [string]: WaterPocket }` — Returns dock water pocket carving volumes.
- `ArchipelagoBuilder.getDevTeleports(): { [string]: DevTeleportEntry }` — Returns dock and landmark teleport CFrame targets.
- `ArchipelagoBuilder.countArchipelagoParts(root: Instance?): number` — Tallies total parts across the archipelago hierarchy.
- `ArchipelagoBuilder.carveWaterPockets(terrain: any?): ()` — Carves navigable channels into Terrain water at island docks.
- `ArchipelagoBuilder.buildDevTeleports(parent: Instance?): Folder` — Spawns Studio teleport marker parts under `Workspace.DevTeleports`.
- `ArchipelagoBuilder.buildArchipelago(parent: Instance?): Folder` — Orchestrates and instantiates all 8 island models under `Workspace.Islands`.
- Island Module Exports (`HarborIsland`, `CherryIsland`, `WhisperingCoveIsland`, `SmugglersAtollIsland`, `DesertIsland`, `JungleIsland`, `PirateFortIsland`, `BurntIsland`):
  - `NAME: string` — Canonical biome/island identifier string.
  - `COORDINATES: Vector3` — World position center.
  - `FOOTPRINT: Vector2` — Horizontal dimensions (X, Z).
  - `ELEVATION_RANGE: Vector2` — Minimum and maximum elevation range (Y).
  - `BIOME: string` — Associated biome name.
  - `build(parent: Instance?): Model` — Factory building and parenting the individual island model.

## Invariants
- Archipelago part count across all 8 islands strictly constrained to < 12,000 parts engine budget.
- All structural parts (cliffs, tiers, piers, foundations) must be `Anchored = true` with `CanCollide = true`.
- Small decorative props (pebbles, fallen petals, clutter) must have `CanCollide = false`, `CanTouch = false`, and `CanQuery = false` to eliminate physics solver overhead.
- Every island dock must provide an anchored `MooringNode` part and maintain a 60-stud obstruction-free approach fairway with >= 8 studs water depth clearance.

## Side Effects
- Instantiates and parents models and base parts into `Workspace.Islands` and `Workspace.DevTeleports`.
- Mutates smooth terrain voxels when water pockets are carved.

## Verification
- Run: `lune run src/tests/run.luau`
