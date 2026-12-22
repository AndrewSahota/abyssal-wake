# LiveOpsConfig

## Overview
Frozen Shared pure-data tables defining the M4/M5 weekly live-ops event framework and post-launch region drop pipeline (SPEC-M4-M5-LiveOps §6/§7). Dictates the calendar rotation schedule, event modifiers, decorative harbor prop tags, participation rewards, and region drop templates without external service dependencies.

## Interface
- `LiveOpsConfig.EVENT_ROTATION: { rotationWeekdayUtc: number, rotationHourUtc: number, windowLengthDays: number }`: Real-time weekly schedule anchored on Friday 00:00 UTC with 7-day rotation windows.
- `LiveOpsConfig.LAUNCH_EVENTS: { EventDef }`: 6 rotating live events evaluated in array order (`doubloonFestival`, `krakenSeason`, `petalRegatta`, `pirateArmada`, `goldenCurrent`, `fleetSurge`).
- `LiveOpsConfig.PARTICIPATION_REWARD: { requiredDays: number, rewardItemId: string }`: Global default participation rule: 3 distinct UTC active days in a window awards cosmetic "RegattaFlag" (zero stats).
- `LiveOpsConfig.REGION_DROP_TEMPLATE: { cadenceDays: number, padSizeStudsMin: number, padSizeStudsMax: number, taskSiteCountMin: number, taskSiteCountMax: number, landmarkHeightStudsMin: number }`: Parameters governing post-launch island expansion (inert in M4/M5).
- Exported Types: `EventModifierKind`, `EventModifier`, `EventDef`.

## Invariants
- Server-Authoritative Event Windows: Window state is calculated strictly server-side from `os.time()` against the Friday 00:00 UTC anchor; clients never authoritatively compute event states.
- Published Odds Protection: Event modifiers strictly NEVER modify dig loot-table weights or published RNG drop rates (PROTOCOL §2.2). Modifiers only scale payout values (`saleMultiplier`, `pirateLootMultiplier`) or encounter chances (`krakenChanceMultiplier`, `pirateChanceMultiplier`, `krakenLootTierBump`).
- Non-Stacking Booster Law: `goldenCurrent` plunder yield increases do not stack with doubloon booster multipliers (CombatService applies no boosters), preserving the non-stacking booster guarantee (§8.3.4).
- Ethical Live-Ops Standard: Real timers only; manufactured urgency and artificial scarcity copy are prohibited (PROTOCOL §2.2). Event cosmetics are gameplay-earned, never sold.
- Read-Only Immutability: Outer configuration tables are protected with `table.freeze`.

## Side Effects
- None (pure frozen data table).

## Verification
- Run: `lune run src/tests/run.luau`
