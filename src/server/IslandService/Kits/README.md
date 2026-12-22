# IslandService/Kits

> [!NOTE]
> **Status (2026-11-15, per `00-Docs/SPECS/SPEC-ARCHIPELAGO-MODERNIZATION.md` Phase 2):** `Palettes.luau` and `PropsKit.luau` are **FROZEN** as stable foundations — do not modify without orchestrator approval. `CliffKit.luau`, `DockKit.luau`, `LandmarkKit.luau`, and `FoliageKit.luau` are under active refinement (multi-tier stepped terracing, chamfered 45° wedge trims, parabolic dock sightline profiles with $Y \le 10$ aprons within 120 studs of docks, direct stone path cuts, stud-surface tactile accents, elongated multi-berth piers, summit landmarks up to Y: 104, cluster-based slope-conforming foliage). The interface signatures listed below describe the shipped baseline and will be updated as the refined kits land; new parameters are additive and optional to keep existing island builders working.

## Overview
Pure Luau procedural asset factories producing Fisch-styled low-poly environment geometry, architectural landmarks, natural foliage, docks, cliffs, and market props across all 8 island biomes without external mesh dependencies.

## Interface
- `CliffKit`:
  - `createSteppedCliff(cframe: CFrame, palette: Palette, options: SteppedCliffOptions?): Model`
  - `createCornerWedge(cframe: CFrame, palette: Palette, options: CornerWedgeOptions?): Model`
  - `createSeaStack(cframe: CFrame, palette: Palette, options: SeaStackOptions?): Model`
  - `createRampIncline(cframe: CFrame, palette: Palette, options: RampInclineOptions?): Model`
- `DockKit`:
  - `createBollard(cframe: CFrame, customPalette: Palette?): Model`
  - `createLanternPost(cframe: CFrame, customPalette: Palette?): Model`
  - `createSimpleFlatPier(cframe: CFrame, options: PierOptions?): Model`
  - `createMultiLevelPier(cframe: CFrame, options: PierOptions?): Model`
  - `createPier(cframe: CFrame, options: PierOptions?): Model`
- `FoliageKit`:
  - `createPalmTree(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model`
  - `createCherryBlossomTree(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model`
  - `createJungleTree(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model`
  - `createBurntTree(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model`
  - `createCactus(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model`
  - `createBush(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model`
  - `createGrassClump(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model`
  - `createShoreReeds(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model`
  - `createFallenBlossomPatch(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model`
  - `createPebbleCluster(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model`
- `LandmarkKit`:
  - `createLighthouse(cframe: CFrame?, palette: (Palette | BrickColorPalette)?): Model`
  - `createBlossomTree(cframe: CFrame?, palette: (Palette | BrickColorPalette)?): Model`
  - `createSeaArches(cframe: CFrame?, palette: (Palette | BrickColorPalette)?): Model`
  - `createWatchtower(cframe: CFrame?, palette: (Palette | BrickColorPalette)?): Model`
  - `createShipwreckMast(cframe: CFrame?, palette: (Palette | BrickColorPalette)?): Model`
  - `createRuinSpire(cframe: CFrame?, palette: (Palette | BrickColorPalette)?): Model`
  - `createSkullBastion(cframe: CFrame?, palette: (Palette | BrickColorPalette)?): Model`
  - `createVolcanicSpire(cframe: CFrame?, palette: (Palette | BrickColorPalette)?): Model`
- `Palettes`:
  - Biome definitions: `HarborBay`, `CherryLagoon`, `WhisperingCove`, `SmugglersAtoll`, `DesertShoals`, `JungleRuins`, `PirateFort`, `BurntIsland`
  - `get(biomeId: string): Palette`
  - `toBrickColors(palette: Palette): BrickColorPalette`
- `PropsKit`:
  - `createCrate(cframe: CFrame, customPalette: Palette?, sizeOverride: Vector3?): Model`
  - `createBarrel(cframe: CFrame, customPalette: Palette?, isTipped: boolean?): Model`
  - `createTreasureChest(cframe: CFrame, customPalette: Palette?, isOpen: boolean?): Model`
  - `createMarketStall(cframe: CFrame, customPalette: Palette?): Model`
  - `createMerchantShack(cframe: CFrame, customPalette: Palette?): Model`
  - `createCargoCluster(cframe: CFrame, customPalette: Palette?): Model`
  - `createMarketStallCluster(cframe: CFrame, customPalette: Palette?): Model`
  - `createCampsiteCluster(cframe: CFrame, customPalette: Palette?): Model`
  - `createRuinedTimbersCluster(cframe: CFrame, customPalette: Palette?): Model`
- `ShowcaseGallery`:
  - `buildGallery(originCFrame: CFrame?): Model`
  - Section builders: `createPalettesSection`, `createCliffSection`, `createDockSection`, `createPropsSection`, `createFoliageSection`, `createLandmarksSection`

## Invariants
- Geometry constructed from primitives using `SmoothPlastic` or natural material defaults; zero reliance on external asset IDs.
- PrimaryPart assigned on every compound model for consistent spatial transforms.
- Collision optimization: `CanCollide = false`, `CanTouch = false`, and `CanQuery = false` on decorative and foliage parts.
- Palettes table is deeply frozen upon export.

## Side Effects
- Allocates and configures Roblox Instances (Models, Parts, SurfaceLights, PointLights).

## Verification
- Run: `lune run src/tests/run.luau`
