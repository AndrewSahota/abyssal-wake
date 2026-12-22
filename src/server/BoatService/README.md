# BoatService

## Overview
Server manager for player boat lifecycles, custom physical propulsion (buoyancy, thrust, hydrodynamic drag, and angular steering), network ownership transfer, damage state, wreck sequences, and upgrade stat application.

## Interface
- `BoatService.applyStats(player: Player): ()` — Applies owner profile upgrade tiers (hull HP, speed multipliers, bow ram, figurehead) to their active vessel.
- `BoatService.maxSpeedFor(boat: Model): number?` — Queries the current maximum nautical speed limit for a given vessel.
- `BoatService.setSailListener(fn: ((player: Player, studs: number) -> ())?): ()` — Binds odometer listener for voyage distance quest tracking.
- `BoatService.getBoatForPlayer(player: Player): Model?` — Resolves the active boat model associated with a player.
- `BoatService.setBoatSpeed(userId: number, speed: number): ()` — Developer override setting linear propulsion velocity.
- `BoatService.teleportBoat(userId: number, targetCFrame: CFrame): ()` — Teleports a vessel and its seated crew to a destination CFrame.

## Invariants
- Physics Invariant: `VehicleSeat.MaxSpeed = 0` and `VehicleSeat.Torque = 0` strictly enforced to suppress Roblox default PGS drive motors in favor of custom `VectorForce`, `AngularVelocity`, and `AlignOrientation` solvers.
- Network ownership of the physical boat assembly is delegated to the active seated driver; server retains soft supervisory authority through 2-second interval bounds checking.
- Play boundary enforcement: vessels exceeding geographical boundaries (`|X| <= 2048`, `-5600 <= Z <= 2048`) are clamped and velocity-damped.
- Wreck lifecycle: hull reaching `hullHp <= 0` triggers unseating of occupants, sink tween, harbor respawn, and re-mooring sequence.
- Mooring vs open water anchoring: boats vacated within harbor dock zones anchor immediately; boats vacated on open seas coast to a gradual drift halt.

## Side Effects
- Spawns and configures physical boat assemblies under `Workspace`.
- Assigns part network ownership dynamically to driving players.
- Alters player humanoid seating states and transforms.
- Pushes `BoardedBoat`, `FirstIsland`, and `BoatDestroyed` telemetry events.

## Verification
- Run: `lune run src/tests/run.luau`
