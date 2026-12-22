# CompassController

## Overview
CompassController implements the top-of-screen priority navigation bar for Kraken Seas M3 (SPEC-M3 §13.3, §13.1, OQ-11; addressing AUDIT §4.2 fog-blindness). Hosted inside a dedicated `KrakenCompass` ScreenGui, it renders live horizontal heading indicators, edge-clamped direction chevrons, and live stud distances to points of interest across the archipelago. It evaluates a strict four-tier priority chain: (1) Active quest target, (2) Unclaimed free marked treasure site, (3) Next voyage island destination, and (4) Locked islands requiring nautical charts. When navigating near deep waters (Z ≤ -1500 or within CombatData's `deepKrakenBand`), it pins a dedicated high-priority red warning chip. Tapping locked island chips routes the user directly to the corresponding unlock entry in ShopController's chart panel.

## Interface
- Public Functions:
  - `CompassController.init()`: Builds the `KrakenCompass` ScreenGui, initializes marker visual pools, starts target resolution polling (0.5s cadence), and binds the frame rendering loop via `RunService.Heartbeat`. Idempotent.
  - `CompassController.destroy()`: Cleans up all marker instances, disconnects heartbeat and polling loops, and destroys the `KrakenCompass` ScreenGui.
- Subdirectories:
  - None (leaf module).

## Invariants
- Read-Only Telemetry: Emits zero remote network calls to the server. All marker resolutions derive strictly from authoritative profile data (`HudController.getProfile()`) and world tags (`CollectionService:GetTagged("DigSite")`).
- Exact Requirement Fidelity: Locked island chips display exact requirement text sourced from the frozen `CHART_CATALOG` ("Needs Jungle Chart + 1× Skeleton Map Piece") without paraphrasing.
- Viewport Envelope: The compass bar maintains a fixed 48 px height, staying strictly under 10% of total screen height (`BAR_HEIGHT = 48`), parking cleanly above CombatController's encounter banner slot (`BANNER_TOP_Y = 46`).
- Jitter Suppression: Utilizes exponential smoothing (`SMOOTH_RATE = 20`) and rear-heading hysteresis (`REAR_HYSTERESIS_DEG = 150`) to eliminate visual flutter, rapid edge-flipping, and marker popping when turning the camera away from targets.

## Side Effects
- Creates and parents `ScreenGui` named `KrakenCompass` into `PlayerGui`.
- Binds frame-rate animation updates on `RunService.Heartbeat`.
- Interacts with `ShopController.open("charts", islandId)` when locked island markers are clicked.
- Periodically queries `CollectionService` tagged instances in the workspace.

## Verification
- Run: `lune run src/tests/run.luau`
