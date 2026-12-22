# ProfileData

## Overview
Canonical data schema, progression catalogs, and version migration logic for Kraken Seas player profiles (CONTRACT.md §1/§2; SPEC-M3 §2.5; SPEC-M4-M5-LiveOps §12.4). Manages single-writer session data definitions, treasure valuations, island dig drop weights, upgrade tracks, daily NPC wages, navigational charts, daily quests, and v1 → v2 → v3 profile migrations.

## Interface
- `ProfileData.TREASURE_CATALOG: { [string]: TreasureDef }`: Treasure items with display names, sell payouts, island tiers, and questKey flags.
- `ProfileData.DIG_WEIGHTS: { [string]: { [string]: { DigEntry } } }`: First-hit-wins weighted dig tables with terminal fallback entries per island dig site.
- `ProfileData.SHOP_CATALOG: { [string]: any }`: Upgrade ladders specifying costs, prerequisites, and stat payloads across boat, combat, harbor, and crew tracks.
- `ProfileData.FIGUREHEAD_IDS: { [string]: true }`: Valid figurehead identifiers, including `"none"`.
- `ProfileData.DAY_WAGES: { [number]: number }`: Daily NPC crew wage rates keyed by crew level.
- `ProfileData.CHART_CATALOG: { [string]: ChartDef }`: Navigational chart costs and required gating artifacts.
- `ProfileData.CHART_LADDER: { string }`: Strict linear progression order (`"desert_chart"` → `"jungle_chart"` → `"burnt_chart"`).
- `ProfileData.DAILY_QUEST_CATALOG: { [string]: QuestDef }`: Daily quest objectives, rewards, and server trigger hooks.
- `ProfileData.DAILY_QUEST_SLOTS: { string }`: Daily quest slot categories (`"easy"`, `"medium"`, `"hard"`).
- `ProfileData.PITY_REGISTRY: PityRegistry`: Pity threshold settings (forced at 120 rolls) for ultra-rare items (`serpentCrown`, `emberCrown`, `krakenRelic`).
- `ProfileData.DOUBLOON_SOURCES: { [string]: DoubloonSourceDef }`: Canonical closed union of all permitted `DoubloonDelta` source tags.
- `ProfileData.ISLAND_IDS: { [string]: true }`: Canonical island identifier lookup set.
- `ProfileData.DEFAULT_PROFILE: Profile`: Schema version 3 default template.
- `ProfileData.newProfile(): Profile`: Factory generating a deep-cloned, unshared player profile instance.
- `ProfileData.migrate(profile: Profile): Profile`: Idempotent migration pipeline stepping schemas forward through v1 → v2 → v3 on session load.
- Exported Types: `TreasureStack`, `Upgrades`, `DailyState`, `WagesState`, `StreakRepairState`, `OwnedCosmetic`, `EquippedCosmetic`, `CratePityState`, `Profile`, `DigEntry`, `TreasureTier`, `TreasureDef`, `ShopTrack`, `ShopTier`, `FigureheadVariant`, `ChartDef`, `QuestSlot`, `QuestDef`, `PityRegistry`, `DoubloonSourceKind`, `DoubloonSourceDef`.

## Invariants
- Single-Writer Enclave: Profile state is owned exclusively by `src/server/ProfileService`. Schemas are read-only for external consumers; all mutations must be session-locked.
- DataStore Array Encoding: Dictionaries with dynamic keys are lossy in DataStores; `treasureInventory`, `ownedCosmetics`, and `equippedCosmetics` are stored strictly as arrays of objects.
- Multi-Level Deep Isolation: `newProfile()` deep-clones both top-level and nested sub-tables (`daily.questIds`, `daily.progress`, `daily.claimed`) to prevent state cross-contamination between concurrent player profiles.
- Backwards-Compatible Migration: `migrate(profile)` applies nil-backfills only, leaving pre-existing v1/v2 progression data untouched and coercing corrupt version counters fail-silently.
- Immutable Catalogs: Top-level catalog tables are locked with `table.freeze`; consumers never alter shared reference tables.

## Side Effects
- `migrate(profile)` mutates the passed profile table in-place during schema step-up.
- `newProfile()` performs dynamic table allocations.

## Verification
- Run: `lune run src/tests/run.luau`
