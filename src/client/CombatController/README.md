# CombatController

## Overview
CombatController manages client-side naval combat UI, aim telemetry, and immediate audiovisual juice for Kraken Seas M2 (SPEC-M2 §6/§13/§14, SHARED COMBAT CONTRACT). When a player occupies the "GunnerSeat" of a tagged "PlayerBoat" (detected via `Humanoid.SeatPart`), it mounts an aim crosshair and arc gauge mirroring the server's horizontal angle clamps (`±CANNON.maxArcDeg`), provides fire controls across desktop (left-click or F) and mobile touch (64×64 px FIRE button), drives zero-latency camera recoil shake, mounts local 3D muzzle flash and cannon boom audio, renders bounded impact VFX with floating damage popups, presents encounter and server-wide Kraken defeat banners, and spawns state-driven hull smoke when boat health drops below 50%.

## Interface
- Public Functions:
  - `CombatController.init(): ()`: Idempotent initializer. Builds or borrows the combat layer within `KrakenHud` (or fallback ScreenGui), binds remotes (`FireCannon`, `CannonHit`, `EncounterAlert`, `KrakenBanner`), binds touch firing interactions, and attaches seat watchers to the local player's character. Must be invoked after `HudController.init()`.
  - `CombatController.destroy(): ()`: Full teardown method. Disconnects remote and input listeners, unbinds recoil render steps, and destroys all locally created combat GUI components and `CombatFxClient` workspace instances.
- Subdirectories:
  - None (leaf module).

## Invariants
- Server Authoritative Combat: All firing commands (`FireCannon`) send raw camera look vectors to the server. The server performs all muzzle elevation (18°), angle arc clamping, cooldown checks, raycast ballistics, and damage calculations. The client performs prediction and feedback only.
- Boat Physics: Custom vector forces govern all boat navigation and recoil dynamics; legacy PGS motors are disabled on all vehicle seats (`VehicleSeat.MaxSpeed = 0` and `VehicleSeat.Torque = 0`) to prevent physical oscillation and bucking in water.
- Touch Ergonomics: The touch FIRE pill is placed strictly above the bottom 25% thumb-safe zone (`THUMB_ZONE_FRACTION = 0.25`, `THUMB_SAFE_MARGIN = 8`) on the right rail to prevent accidental steering input conflicts.
- Honest UI (Zero Fake Affordances): Tapping FIRE during cannon reload pulses the reload cooldown strip without firing false server events. Missing remotes degrade gracefully with client warnings instead of stalling initialization.
- Bounded VFX Lifetimes: All muzzle flashes, smoke puffs, damage popups, and splash/splinter impact debris use strict `Debris:AddItem` timeouts (between 0.15s and 1.5s) and bounded particle count emissions, preventing memory leaks and instance accumulation.

## Side Effects
- Fires client-to-server remote: `FireCannon(cameraLook: Vector3)`.
- Listens to server-to-client remotes: `CannonHit`, `EncounterAlert`, `KrakenBanner`.
- Creates and manages the `CombatFxClient` folder under `Workspace`.
- Temporarily modifies camera rotation via `RunService:BindToRenderStep` for recoil shake during firing.
- Spawns 3D spatial sounds (`rbxassetid://3149249837`), PointLights, ParticleEmitters, and Billboards on boat `CannonMount` and impact coordinates.
- Attaches temporary `ParticleEmitter` instances to the boat `Hull` when `hullHp < 0.5 * maxHp`.

## Verification
- Run: `lune run src/tests/run.luau`
