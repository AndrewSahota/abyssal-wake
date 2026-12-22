# MonetizationService

## Overview
Server manager for Robux purchases, developer product processing via `MarketplaceService.ProcessReceipt`, Captain's Cosmetic Crate roll and pity engine, cosmetic equipment slots, style voucher redemptions, and VIP social features.

## Interface
- `MonetizationService.weekCapMarker(now: number): string` — Computes the weekly cap boundary key aligned with the Friday 00:00 UTC live-ops clock.
- `MonetizationService.reconcileWeeklyCapsInProfile(profile: ProfileData.Profile, now: number): ()` — Resets weekly crate and booster purchase counters across week transitions.
- `MonetizationService.validateEquipCosmetic(player: Player, itemId: unknown, slot: unknown): (boolean, string?)` — Verifies cosmetic ownership and target slot compatibility.
- `MonetizationService.equipCosmetic(player: Player, itemId: unknown, slot: unknown): boolean` — Commits cosmetic attachment to a vessel slot.
- `MonetizationService.redeemStyleVoucher(player: Player, itemId: unknown): boolean` — Exchanges style vouchers for duplicate cosmetic redemption.
- `MonetizationService.getCosmeticStorageSlots(profile: ProfileData.Profile): number` — Calculates effective cosmetic inventory capacity (base + VIP + expansions).
- `MonetizationService.setCrewBanner(player: Player, text: unknown): string?` — Validates, length-bounds, and text-filters custom VIP crew banner strings.
- `MonetizationService.validateCrateId(crateId: unknown): boolean` — Validates cosmetic crate product catalog existence.
- `MonetizationService.validateRollCrateRequest(player: Player, crateId: unknown): boolean` — Validates weekly crate opening caps and storage capacity.
- `MonetizationService.validateBoosterPurchase(player: Player, catalogId: unknown): boolean` — Validates weekly booster purchase availability.
- `MonetizationService.takeLastCrateResult(player: Player): CrateRollResult?` — Retrieves pending crate opening result payload for client presentation.
- `MonetizationService.reconcileWeeklyCaps(player: Player): boolean` — Triggers weekly cap reconciliation for a connected player.
- `MonetizationService.getCatalogIdForProductId(productId: number): string?` — Resolves numeric developer product ID to catalog key.
- `MonetizationService.getProductIdForCatalog(catalogId: string): number?` — Resolves catalog key to numeric developer product ID.

## Invariants
- ProfileData & Receipts: `src/shared/ProfileData/*` and `src/server/ProfileService` are single-writer, session-locked enclaves. Durable receipt saving with `forceSave` barrier before `PurchaseGranted`.
- ProcessReceipt Durability & Idempotency:
  - Idempotent: Received `ReceiptId` is checked against `profile.receiptLedger`. Already-recorded receipts re-return `PurchaseGranted` ONLY after re-verifying persistence via `forceSave`.
  - Durable Save Barrier: `ProfileService.forceSave(player)` must successfully confirm DataStore write before returning `Enum.ProductPurchaseDecision.PurchaseGranted`. Transient errors or write suspension return `NotProcessedYet` to trigger Roblox native retry.
  - No Doubloon Generation: ProcessReceipt never awards soft currency (zero `DoubloonDelta` calls). Duplicate crate rewards yield non-currency Style Vouchers.
  - Zero Pay-to-Win: All monetization offerings are cosmetics, convenience, or social enhancements; zero gameplay stat modifications.
  - Ledger Cap: Stores the rolling buffer of up to `ProductCatalog.RECEIPT_LEDGER_CAP` (512 entries).
- Weekly Purchase Caps: Doubloon boosters (<= 3/week) and crates (<= 3/week) enforce hard weekly caps synchronized to the shared Friday 00:00 UTC anchor.
- Content Filtering: VIP custom banner text is strictly sanitized and passed through `TextService:FilterStringAsync` before replication.

## Side Effects
- Binds `MarketplaceService.ProcessReceipt` callback handler.
- Listens to `EquipCosmetic`, `SetCrewBanner`, and `RollCrate` RemoteEvents.
- Dispatches `ProfileSync` to reflect updated cosmetic inventory and booster timers.
- Forces synchronous DataStore persistence via `ProfileService.forceSave`.
- Pushes `PurchaseCompleted`, `CrateOpened`, `PityGuaranteeHit`, and `CosmeticEquipped` telemetry events.

## Verification
- Run: `lune run src/tests/run.luau`
