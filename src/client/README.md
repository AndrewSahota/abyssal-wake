# Client Subsystem

## Overview
The `src/client` directory contains the complete client-side runtime layer for Kraken Seas. Rojo maps `src/client` directly to `StarterPlayerScripts.Client` (as defined in `default.project.json`). The sole entrypoint for the entire client experience is `main.client.lua` (CONTRACT §3.7), which initializes eight specialized, decoupled controller modules responsible for environmental lighting blending, naval combat UI and juice, archipelago compass navigation, cooperative crew HUDs, developer playtesting dashboards, core gameplay HUDs, progression/commerce panels, and NPC dialogue presentation.

## Interface
- Entrypoint:
  - `main.client.lua`: Sole client entrypoint LocalScript. Requires each sibling controller and executes their respective `.init()` methods in deterministic sequence.
- Subdirectories:
  - [AtmosphereController](AtmosphereController/README.md): Environmental lighting, atmosphere presets, dynamic biome distance blending, and Studio dev teleports.
  - [CombatController](CombatController/README.md): Naval combat HUD, gunner seat aiming arc gauges, touch/desktop fire inputs, zero-latency recoil and VFX feedback.
  - [CompassController](CompassController/README.md): Top-of-screen priority navigation bar, live heading and distance markers, and deep kraken waters warning chips.
  - [CrewHudController](CrewHudController/README.md): Cooperative crew role card, touch-safe "Scoop Up" rescue prompt proxy, squad quest tracking, and overboard swim-back ring.
  - [DevGuiController](DevGuiController/README.md): Gated playtest control panel for boat speed adjustments, encounter summoning, and archipelago teleports.
  - [HudController](HudController/README.md): Core gameplay HUD hosting the doubloon balance counter, proximity board/dig buttons, vendor selling strip, and central toast stack.
  - [ShopController](ShopController/README.md): Progression commerce panels (upgrades, charts, quest board, museum, crew quarters, dig odds) and ethical M5 monetization surfaces.
  - DialogueController (no README): Bottom-screen NPC dialogue card over the shared `DialogueData` catalogs, node walking, spatial leash watchdog, and modal exclusivity with `ShopController` (SPEC-DIALOGUE-INTEGRATION §5.4/§5.5).

## Invariants
- Entrypoint Exclusivity: `main.client.lua` is the sole client entrypoint for Kraken Seas (CONTRACT §3.7). Sibling controller ModuleScripts do not self-start and contain no loose global code.
- Strict Sequential Initialization Order: `main.client.lua` boots controllers in rigid dependency order:
  1. `HudController.init()`: Constructs the foundational `KrakenHud` ScreenGui and initializes profile and toast infrastructure.
  2. `CombatController.init()`: Mounts combat reticles, arc gauges, and banners into the shared HUD.
  3. `ShopController.init()`: Constructs commerce panels and registers its board opener hook onto `HudController`'s daily chip.
  4. `DialogueController.init()`: Builds the `DialogueGui` dialogue card and binds NPC prompts (SPEC-DIALOGUE-INTEGRATION §6.7: after Shop, before Compass).
  5. `CompassController.init()`: Mounts the top navigation bar, referencing `HudController`'s profile cache and linking locked markers to `ShopController.open`.
  6. `CrewHudController.init()`: Attaches crew role cards, scoop affordance, and overboard monitors to `KrakenHud`.
  7. `DevGuiController.init()`: Spawns the authorized developer testing dashboard.
  8. `AtmosphereController.init()`: Configures Lighting baseline post-processing and initiates frame-rate biome blending.
- Client/Server Authority Boundary: Server authoritative validation governs all remote events and state mutations. The client strictly communicates user intents, runs client-side visual prediction, and renders server state.
- Boat Physics Law: Custom vector forces govern boat dynamics; legacy PGS motors are disabled on all vehicle seats (`VehicleSeat.MaxSpeed = 0` and `VehicleSeat.Torque = 0`) to prevent physical oscillation and bucking in water.
- Single-Writer Profile Synchronization: `src/shared/ProfileData/*` and `src/server/ProfileService` represent a single-writer session-locked enclave; client controllers treat player profile data as strictly read-only and synchronize exclusively via `ProfileSync`.
- Touch Ergonomics: All interactive touch buttons and prompts across all client controllers keep their bottom edges strictly above the lower 25% screen height thumb-safe threshold (`THUMB_ZONE_FRACTION = 0.25`, `THUMB_SAFE_MARGIN = 8`).

## Side Effects
- Instantiates ScreenGuis in `PlayerGui`: `KrakenHud`, `KrakenCompass`, `KrakenShopPanels`, `DialogueGui`, `DevMenuGui`.
- Creates and manages transient workspace containers (`CombatFxClient`) and lighting post-processing instances (`Atmosphere`, `ColorCorrectionEffect`, `BloomEffect`, `SunRaysEffect`).
- Subscribes to frame-rate render cycles (`RunService.RenderStepped`, `RunService.Heartbeat`).
- Sends client-to-server remote events: `FireCannon`, `SellTreasure`, `PurchaseUpgrade`, `PurchaseChart`, `HireCrewDay`, `DonateArtifact`, `RepairStreak`, `AcceptSquadQuest`, `EquipCosmetic`, `DialogueAction`, `DevCommand`, `RequestSync`.
- Listens to server-to-client remote events: `ProfileSync`, `DoubloonDelta`, `DigResult`, `CannonHit`, `EncounterAlert`, `KrakenBanner`, `CrewRoleState`, `SquadQuestState`, `DialogueActionResult`.

## Verification
- Run: `lune run src/tests/run.luau`