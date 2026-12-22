# CrewHudController

## Overview
CrewHudController manages the cooperative crew and squad HUD layer for Kraken Seas M4 (SPEC-M4-M5-LiveOps §2.5, §4.5, §5.3). Mounted onto the shared `KrakenHud` ScreenGui, it provides four core interfaces: (1) a read-only role card displaying the local player's server-assigned vessel role (Captain, Gunner, Lookout, Swab) from `CrewRoleState`, (2) a 64×64 px touch-safe "Scoop Up" rescue button that proxies interaction to world `ScoopUpPrompt` instances for overboard crewmates, (3) a live squad quest objective tracker reflecting progress from `SquadQuestState`, and (4) an overboard alert banner and countdown ring displaying the remaining swim-back window.

## Interface
- Public Functions:
  - `CrewHudController.init()`: Connects remote listeners (`CrewRoleState`, `SquadQuestState`, `EncounterAlert`), builds the role card, scoop action button, quest tracker, and overboard banner on `KrakenHud`, and starts context proximity polling. Idempotent.
  - `CrewHudController.destroy()`: Cleans up crew UI components, stops context polling timers, cancels active tweens, and disconnects remote connections.
- Subdirectories:
  - None (leaf module).

## Invariants
- Server Authoritative State: The role card and squad quest chip strictly reflect validated server state pushes (`CrewRoleState`, `SquadQuestState`). The client performs zero speculative or client-side prediction of crew roles.
- Safe Rescue Affordance: The "Scoop Up" action button never directly moves or alters player character state; it drives the server-handled `ScoopUpPrompt` ProximityPrompt via `InputHoldBegin` and `InputHoldEnd`, preserving server authority over rescue boundaries.
- Ergonomic Thumb Zone: The 64×64 px scoop action button is anchored on the right rail and positioned strictly above the bottom 25% thumb-safe zone (`THUMB_ZONE_FRACTION = 0.25`, `THUMB_SAFE_MARGIN = 8`), stacked directly above CombatController's fire button slot.
- Fail-Silent Architecture: Missing remote references or malformed payloads degrade corresponding HUD elements gracefully without throwing uncaught exceptions or impeding client bootstrap.

## Side Effects
- Listens to server-to-client remotes: `CrewRoleState`, `SquadQuestState`, `EncounterAlert`.
- Drives world `ProximityPrompt` ("ScoopUpPrompt") on overboard player characters.
- Parents visual HUD components under `PlayerGui.KrakenHud`.
- Triggers notifications via `HudController.showToast`.

## Verification
- Run: `lune run src/tests/run.luau`
