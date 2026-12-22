# ProductCatalog

## Overview
Frozen Shared monetization catalog and commercial ethics ruleset for Kraken Seas (SPEC-M4-M5-LiveOps §8/§9). Houses definitions for all 10 Robux products, the Captain's Cosmetic Crate odds table, child-safety spend limits, booster mechanics, and receipt ledger capacity constants without external dependencies.

## Interface
- `ProductCatalog.BOOSTER_FINE_PRINT: { multiplier: number, durationSeconds: number, maxActive: number, maxPerWeek: number }`: Booster operational rules (1.5× doubloon gains, 3600 s duration, 1 active max, 3/week cap).
- `ProductCatalog.PRODUCTS: { ProductDef }`: Array of 10 launch Robux products (`hullWrapSingle`, `hullWrapBundle`, `figurehead`, `sailEmblem`, `crewSkinPack`, `boatNameplate`, `doubloonBooster`, `extraStorageSlots`, `quickTravelWhistle`, `vipPass`).
- `ProductCatalog.CRATE: CrateDef`: Captain's Cosmetic Crate definition: weighted first-hit-wins odds table, pity limits (`legendaryForcedAt = 60`, `mythicForcedAt = 120`), weekly spend cap (`maxPerWeek = 3`), and surface flag (`surfacedAtLaunch = false`).
- `ProductCatalog.RECEIPT_LEDGER_CAP: number`: Maximum receipts tracked per profile (512 entries).
- `ProductCatalog.NAMEPLATE_TEXT_CAP_CHARS: number`: Boat nameplate string length cap (20 characters) applied prior to server-side moderation filtering.
- `ProductCatalog.PRODUCT_INDEX: { [string]: ProductDef }`: O(1) lookup map of all product and crate definitions by ID.
- `ProductCatalog.getProduct(productId: string): ProductDef?`: Resolution function querying `PRODUCT_INDEX`.
- Exported Types: `ProductType`, `CosmeticSlot`, `CrateRarity`, `VipPerk`, `CosmeticItem`, `ProductGrant`, `ProductCaps`, `ProductDef`, `CrateOddsEntry`, `CrateDef`.

## Invariants
- Zero-Stat-Selling Covenant: Strictly no product or crate item grants gameplay advantages, boat speed, damage, reload speed, health, dig odds, or progression unlocks (§8.4).
- Doubloon Separation Law: Purchase processing (`ProcessReceipt`) never grants doubloons or fires `DoubloonDelta` (§8.5 step 5); duplicate crate rolls grant non-currency Style Vouchers (§9.2).
- Booster Invariants: Doubloon boosters scale currency gains only (§8.3.1), never loot-table weights. Boosters do not stack multiplier values; purchasing while active extends remaining time by 3600 seconds (§8.3.4).
- Synchronized Spend Ceilings: Weekly caps on boosters and crates reset on the synchronized Friday 00:00 UTC live-ops clock (`LiveOpsConfig.EVENT_ROTATION`).
- Authoritative Pricing: Clients only prompt native purchase UI; the server authoritatively validates receipt product IDs against `PRODUCT_INDEX`.
- Ledger Sizing: Profile receipt ledger is bounded at `RECEIPT_LEDGER_CAP` (512 receipts ≈ 20 KB), guaranteeing DataStore safety.

## Side Effects
- None (pure frozen catalog data and lookup function).

## Verification
- Run: `lune run src/tests/run.luau`
