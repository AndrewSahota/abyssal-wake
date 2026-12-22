# AtmosphereController

## Overview
AtmosphereController is the client-side environmental lighting and visual atmosphere manager for Kraken Seas (§3.2, §3.4 of KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md). It monitors the local player's character or camera position in the world and dynamically evaluates spatial proximity against the 8 island biomes and the open sea. By computing smoothstep distance weights across each island's core and transition radii, it interpolates Lighting, Atmosphere, ColorCorrectionEffect, BloomEffect, and SunRaysEffect properties every frame to provide continuous, immersive visual transitions without abrupt lighting pops. It also provides developer teleport keybinds in Studio for rapid biome testing.

## Interface
- Exported Types:
  - `LightingSettings`: Table configuring Brightness, ClockTime, Ambient, OutdoorAmbient, ColorShift_Top, ColorShift_Bottom, EnvironmentDiffuseScale, EnvironmentSpecularScale, and ShadowSoftness.
  - `AtmosphereSettings`: Table configuring Density, Offset, Color, Decay, Haze, and Glare.
  - `ColorCorrectionSettings`: Table configuring Brightness, Contrast, Saturation, and TintColor.
  - `BloomSettings`: Table configuring Intensity, Size, and Threshold.
  - `SunRaysSettings`: Table configuring Intensity and Spread.
  - `BiomePreset`: Consolidated table grouping flattened lighting properties and sub-category setting dictionaries.
  - `IslandZone`: Spatial zone definition containing name, center (Vector3), coreRadius, transitionRadius, teleportPosition, and preset.
- Public Fields:
  - `AtmosphereController.Presets: { [string]: BiomePreset }`: Dictionary containing presets for OpenSea, HarborBay, CherryLagoon, WhisperingCove, SmugglersAtoll, DesertShoals, JungleRuins, PirateFort, and BurntIsland, plus their aliases.
  - `AtmosphereController.Zones: { IslandZone }`: Array of geographic island boundary definitions for all 8 islands.
- Public Functions:
  - `AtmosphereController.init()`: Idempotent initialization. Creates or binds post-processing effects in Lighting, establishes the maritime baseline, connects the `RunService.RenderStepped` frame update loop, and registers Studio dev teleport keybinds.
  - `AtmosphereController.setTargetBiome(biome: string?)`: Forces an active biome preset override by name, or passes `nil` to resume dynamic distance-based blending.
  - `AtmosphereController.getTargetBiome(): string?`: Returns the name of the forced biome override, or `nil` if dynamic blending is active.
  - `AtmosphereController.getCurrentBiome(): string`: Returns the name of the currently dominant active biome.
  - `AtmosphereController.getPresets(): { [string]: BiomePreset }`: Returns the full dictionary of registered biome presets and aliases.
  - `AtmosphereController.getPreset(name: string): BiomePreset?`: Retrieves a specific preset by name or fuzzy normalized string query.
  - `AtmosphereController.getIslandZones(): { IslandZone }`: Returns the array of the 8 island geographic zones.
  - `AtmosphereController.evaluatePosition(pos: Vector3): (BiomePreset, string, number)`: Pure mathematical calculation returning the blended target preset, dominant biome name, and blend weight for an arbitrary 3D position.
  - `AtmosphereController.teleportToBiome(biomeName: string): boolean`: Teleports the local character's PrimaryPart to the canonical dock/center coordinates for the specified biome.
  - `AtmosphereController.teleportToIsland(index: number): boolean`: Teleports the local character to an island zone by numerical index (1 to 8).
- Subdirectories:
  - None (leaf module).

## Invariants
- Visual Continuity: Frame-by-frame exponential damping (`dt * 3.0`) and smoothstep boundary blending (`alpha * alpha * (3 - 2 * alpha)`) ensure zero visual pop or harsh step-function transitions across biome perimeters.
- Maritime Baseline: Global open sea baseline adheres to §3.2 Sunny Maritime Baseline specifications (`Brightness = 2.65`, `ClockTime = 13.5`, `LightingStyle = Soft`, `GlobalShadows = true`).
- Studio-Only Teleports: Development keybinds (numeric keys 0-8 and keypad 0-8) are gated behind `RunService:IsStudio()` and never activate in live production servers.
- Read-Only on Server State: Evaluates local player positions and post-processing purely on the client without emitting remote events or mutating authoritative game state.

## Side Effects
- Creates or retrieves post-processing instances (`Atmosphere`, `ColorCorrectionEffect`, `BloomEffect`, `SunRaysEffect`) parented to `game:GetService("Lighting")`.
- Mutates global properties on `Lighting` and child post-processing instances during `RunService.RenderStepped`.
- Alters `Character.PrimaryPart.CFrame` when developer teleport functions are executed.
- Binds keyboard event listeners via `UserInputService.InputBegan` in Studio sessions.

## Verification
- Run: `lune run src/tests/run.luau`
