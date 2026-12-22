# ProfileSanitize

## Overview
Load-path profile validation and sanitization engine for player DataStores (CONTRACT §1/§2.4; SPEC-M4-M5-LiveOps §12.4). Executes defensive normalization on incoming stored blobs, repairing corrupted types, filtering invalid catalog keys, clamping numeric upgrade bounds, and capping receipt histories.

## Interface
- `ProfileSanitize.sanitize(stored: any): Profile`: Robust normalization pipeline converting arbitrary DataStore payloads into validated, type-safe `Profile` records.
- Exported Types: `TreasureEntry`, `Upgrades`, `DailyState`, `WagesState`, `StreakRepairState`, `OwnedCosmetic`, `EquippedCosmetic`, `CratePityState`, `Profile`.

## Invariants
- Fail-Silent Robustness: Never throws on corrupt, hostile, or mistyped DataStore payloads; non-table inputs seamlessly initialize via `ProfileData.newProfile()`.
- NaN Shielding: Explicit `x ~= x` guards on all numeric properties reject IEEE 754 NaN values, preventing session corruption.
- Closed-Set Catalog Filtering: Validates all set keys and inventory item IDs against frozen `ProfileData` tables (`TREASURE_CATALOG`, `FIGUREHEAD_IDS`, `PITY_REGISTRY`, `CHART_CATALOG`), discarding unverified entries.
- Bound Enforcements: Strictly clamps upgrade tiers to authorized limits (`ramTier` 0–2, `dockTier` 1–3, `museumWing` 0–2, `crewQuarters` 0–3) and defaults unrecognized figurehead IDs to `"none"`.
- Quest Board Self-Healing: If quest filtering leaves fewer than 3 valid daily quest IDs, resets `daily.boardDay = 0` to trigger an immediate fresh re-roll on the server.
- Receipt Cap Trimming: Trims `receiptLedger` down to `ProductCatalog.RECEIPT_LEDGER_CAP` (512 receipts) by evicting the oldest entries from the head.

## Side Effects
- Mutates input tables in-place during normalization and returns the sanitized `Profile`.

## Verification
- Run: `lune run src/tests/run.luau`
