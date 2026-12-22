# HudController

## Overview
HudController serves as the core foundational client HUD manager for Kraken Seas M1-M3 (CONTRACT.md §3.7). It constructs and manages the primary `KrakenHud` ScreenGui (DisplayOrder 10), hosting the persistent top-left doubloon counter, context-sensitive interaction prompts ("Board" near player boat seats and "Dig" near island dig sites), the VendorStand inventory selling dock strip, verified doubloon transaction audio feedback, the M3 daily quest summary chip, and the central system toast notification stack (`DigResult` and sister controller announcements).

## Interface
- Public Functions:
  - `HudController.getProfile(): ProfileData.Profile?`: Returns the latest local read-only snapshot of the player profile received from authoritative `ProfileSync` payloads.
  - `HudController.showToast(text: string, backgroundColor: Color3?)`: Posts an animated notification toast to the central HUD toast stack with automatic lifetime culling.
  - `HudController.flashCounter()`: Triggers a transient gold highlight animation on the doubloon counter (utilized for unaffordable purchase taps or error states).
  - `HudController.setBoardOpener(opener: (() -> ())?)`: Registers the callback handler invoked when the player taps the daily quest HUD chip.
  - `HudController.buildScreenGui(name: string, displayOrder: number): ScreenGui`: Shared factory utility used across client controllers to generate standardized ScreenGui containers.
  - `HudController.init()`: Initializes the core HUD layer, binds network remotes (`ProfileSync`, `DoubloonDelta`, `DigResult`), establishes 10 Hz spatial proximity polling, and registers character lifecycle events. Idempotent.
  - `HudController.destroy()`: Cleans up HUD elements, disconnects remote listeners, terminates proximity polling loops, and resets internal state.
- Subdirectories:
  - None (leaf module).

## Invariants
- Single-Writer Profile Synchronization: The local profile cache is strictly read-only on the client; state modifications occur exclusively via server-authoritative `ProfileSync` network packets.
- Proxied Interaction Prompts: The on-screen "Board" and "Dig" buttons never seat characters or award treasure items directly. Instead, they drive the server's authoritative `ProximityPrompt` instances via `InputHoldBegin` and `InputHoldEnd`, preserving server validation over proximity and interaction duration.
- Boat Physics Invariant: Custom vector forces govern boat locomotion; vehicle seats enforce `VehicleSeat.MaxSpeed = 0` and `VehicleSeat.Torque = 0` to disable default PGS motors and prevent severe buoyancy bucking in ocean water.
- Doubloon Delta Verification Gate: When a `DoubloonDelta` event arrives, audio playback is strictly gated by whether the current `ProfileSync` doubloon total matches the event amount. On mismatch, the client suppresses audio and emits `RequestSync` to heal synchronization drift.
- Ergonomic Thumb Zone: All actionable prompt elements ("Board", "Dig", Sell buttons) keep their bottom bounding edge above the lower 25% screen height threshold (`THUMB_ZONE_FRACTION = 0.25`, `THUMB_SAFE_MARGIN = 8`).

## Side Effects
- Creates and parents `ScreenGui` named `KrakenHud` into `PlayerGui`.
- Listens to server-to-client remotes: `ProfileSync`, `DoubloonDelta`, `DigResult`.
- Fires client-to-server remotes: `SellTreasure(itemId, count)`, `RequestSync`.
- Drives world `ProximityPrompt` instances on boat seats and dig sites.
- Plays built-in audio effects: doubloon earn chime (`electronicpingshort.wav`) and spend click (`snap.mp3`).

## Verification
- Run: `lune run src/tests/run.luau`
