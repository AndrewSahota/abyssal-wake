# CrewService

## Overview
Server manager for player role assignments, hired NPC crew lifecycles (patchers and gunners), autonomous hull damage repair, automated stern cannon fire, and seat occupancy synchronization.

## Interface
- `CrewService.spawnHiredCrew(player: Player, patchers: number, gunners: number): ()` — Spawns and welds hired NPC rigs to designated stations on a player's active vessel.

## Invariants
- Role authority: Player roles (`Driver`, `Gunner`, `Patcher`, `Passenger`) derive strictly from the CollectionService tag of the physical seat occupied; zero client authority over role assignments.
- Physics Invariant: NPC character rigs are instantiated with `Massless = true`, `CanCollide = false`, `PlatformStand = true`, and `RequiresNeck = false` to guarantee zero interference with boat vector force physics.
- Patcher constraints: Repairs hull `hullHp` at +6 HP/s up to 80% maximum health; completely ceases operation while the hull is anchored or if `hullHp <= 0` (deferring to BoatService wreck flow).
- Gunner constraints: Engages hostiles via `CombatService.fireGunnerShot`, sharing the vessel's single physical cannon cooldown and aim arc constraints.
- Backfill rules: Vacated stations are backfilled by idle hired NPCs only when no player is seated anywhere on the vessel.
- Contract persistence: Hired crew remain active for the duration of the UTC calendar day and despawn upon UTC midnight rollover or vessel despawn.

## Side Effects
- Spawns and parents NPC models into player boat hierarchies under `Workspace`.
- Dispatches `CrewRoleState` RemoteEvent updates to all clients upon occupancy changes.
- Incrementally mutates the `hullHp` attribute on active boat models during repairs.

## Verification
- Run: `lune run src/tests/run.luau`
