# CombatService

## Overview
Server-authoritative combat director managing naval cannon ballistics, projectile simulation, hit registration, hostile pirate encounters, AI skiff tactics (Follow, Circle, Volley, Retreat), and ambush plunder distribution.

## Interface
- `CombatService.setAmbushWonListener(fn: ((player: Player) -> ())?): ()` — Binds server quest hook for pirate ambush victories.
- `CombatService.findHostileTargeting(boat: Model): BasePart?` — Identifies hostile target parts currently engaging a friendly vessel.
- `CombatService.fireGunnerShot(boat: Model, aim: Vector3): boolean` — Executes validated cannon firing logic for human or NPC gunners.
- `CombatService.spawnSkiffFor(targetBoat: Model, targetUserId: number, scripted: boolean?): boolean` — Spawns and initializes an AI pirate skiff targeting a player vessel.

## Invariants
- Client/Server: Server authoritative validation on all remote events. `FireCannon` payload validation checks:
  - Caller must be seated in a verified `GunnerSeat` belonging to a `PlayerBoat`.
  - Player root part must be within 6 studs of the seat.
  - Cannon reload cooldown must have expired.
  - Aim direction vector magnitude must fall strictly between 0.9 and 1.1.
  - Violations fail silently with zero state modifications.
- Projectiles are simulated authoritatively on the server Heartbeat using sphere-casting against `CombatTarget` tagged instances and terrain.
- Threat director enforces safe harbor waters (zero encounters), caps server-wide hostile skiffs at 2, and enforces mutual suppression with `KrakenService` via `KrakenEncounter` boat tagging.
- Sinking pirate skiffs spawns floating loot crates whose recovery triggers ProfileSync strictly prior to DoubloonDelta emission.

## Side Effects
- Spawns projectile parts, VFX cues, and pirate skiff models under `Workspace`.
- Listens to `FireCannon` RemoteEvent; dispatches `CannonHit` and `EncounterAlert` RemoteEvents to clients.
- Awards doubloons and plunder items via `ProfileService`.
- Emits `PirateAmbushStart`, `PirateAmbushEnd`, and `PlunderCollected` telemetry events.

## Verification
- Run: `lune run src/tests/run.luau`
