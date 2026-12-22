# KrakenService

## Overview
Server director for the multi-phase Kraken boss encounter, controlling deep-water encounter rolls, telegraph sequences, tentacle hull pinning, whirlpool gravitational pull forces, eye combat windows, and reward distribution.

## Interface
- `KrakenService.startEvent(boat: Model, ownerUserId: number): boolean` — Initiates the multi-phase Kraken boss encounter targeting the specified vessel.
- `KrakenService.isEventActive(): boolean` — Returns true if a Kraken boss encounter is currently in progress.

## Invariants
- Encounter Director Limits:
  - Deep kraken waters restricted to `Z <= -1650`.
  - Guaranteed 100% encounter on a player's first deep water voyage (tracked via `questFlags["KrakenWatersSeen"]`).
  - Session pity: 3 consecutive empty deep voyages guarantees an encounter on the 4th.
  - Concurrency cap: maximum 1 concurrent Kraken boss encounter server-wide.
  - Mutual suppression: target vessel receives `KrakenEncounter` tag, disabling pirate skiff ambush rolls.
- Encounter Phases:
  - Phase 1 (Grab): 4 tentacle rigs weld to hull, imposing x0.2 throttle dampening via `KrakenPinned` attribute. Tentacles are destroyed by stern cannon fire.
  - Phase 2 (Pull): `VectorForce` pulls the vessel inward toward whirlpool center; escaping beyond 120 studs breaks the pull, while whirlpool center contact inflicts 25 hull damage.
  - Phase 3 (Eye): 15-second vulnerability window against Kraken Eye (150 HP).
- Defeat & Loot: Defeat drops a crew-bound loot chest (80–150 doubloons + item drop, pity guarantee on `krakenRelic` capped at 120 attempts) and broadcasts a filtered server announcement via `TextService:FilterStringAsync`.

## Side Effects
- Spawns and cleans up tentacle models, eye assemblies, and force constraints in `Workspace`.
- Fires `EncounterAlert` and `KrakenBanner` RemoteEvents.
- Credits doubloons and loot to crew profiles via `ProfileService`.
- Emits `KrakenPhaseStart` and `KrakenPhaseEnd` telemetry events.

## Verification
- Run: `lune run src/tests/run.luau`
