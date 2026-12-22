# IslandService

## Overview
Server-authoritative world manager that builds the 8-island archipelago, establishes terrain water and sea horizon planes, registers commercial stands and outposts, governs dig sites with pity counters, manages island interaction props, and enforces island navigation gate boundaries.

## Interface
- `IslandService.tryCollectCanteen(player: Player, canteenPart: BasePart): number` — Collects freshwater canteen task prop at DesertShoals.
- `IslandService.tryGatherNode(player: Player, nodePart: BasePart): string?` — Harvests resource nodes at JungleRuins or BurntIsland.
- `IslandService.tryLightLantern(player: Player, lanternPart: BasePart): number` — Advances the sequential lantern puzzle at JungleRuins.
- `IslandService.tryInstallBeaconLens(player: Player, towerPart: BasePart): (number, boolean)` — Installs focusing lens at BurntIsland beacon towers.
- `IslandService.isIslandUnlocked(player: Player, islandId: string): boolean` — Checks if a player has met the progression gate criteria for an island.
- `IslandService.setIslandUnlocked(player: Player, islandId: string): boolean` — Unlocks an island progression gate for a player.
- `IslandService.spawnMarkedSite(islandId: string, day: number): boolean` — Spawns the daily marked dig site for active free maps.
- `IslandService.despawnMarkedSite(): ()` — Despawns the current marked dig site.
- `IslandService.isInDockZone(position: Vector3): boolean` — Determines if a world coordinate falls within a safe harbor mooring zone.
- `IslandService.setDigListener(fn: ((player: Player, siteId: string, islandId: string, itemId: string?) -> ())?): ()` — Binds server quest hook for treasure dig events.
- `IslandService.FLAG_BEACON_TOWER_PREFIX: string` — Prefix string for beacon tower quest flags.
- `IslandService.FLAG_OASIS_CANTEEN_PREFIX: string` — Prefix string for canteen quest flags.

### Subdirectories & Boundaries
- [Islands](./Islands/README.md): Procedural island builders and master archipelago orchestrator.
- [Kits](./Kits/README.md): Pure Luau procedural asset factories for cliffs, piers, foliage, landmarks, and props.

## Invariants
- Terrain water top surface sits strictly at Y = 0 as the universal buoyancy baseline for boat physics.
- Far-horizon ocean finishing part sits at Y = -0.05 (0.05 studs below water) to prevent visual Z-fighting and surface collisions.
- Distance and cooldown validation are strictly server-authoritative; client dig requests beyond maximum range or during active cooldown fail silently.
- Dig site loot distribution preserves rare item pity counters (<= 2% items, pity guarantee at 120 attempts) inside persistent profile data.
- Island gating enforces soft boundaries at canonical coordinates, warning and pushing back unauthorized vessels.

## Side Effects
- Instantiates procedural archipelago models, water geometry, outposts, and commercial stands in `Workspace`.
- Handles digs server-side via the dig mound's `ProximityPrompt.Triggered` (the old C→S `DigTreasure` RemoteEvent binding was removed — no client code ever fired it); fires `DigResult` and `ProfileSync` to clients.
- Pushes `TreasureDug` and `FirstTreasure` events to the server telemetry queue.
- Modifies player profile state in `ProfileService` upon successful dig or task completion.

## Verification
- Run: `lune run src/tests/run.luau`
