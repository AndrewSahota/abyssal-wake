# ShopController

## Overview
ShopController manages the client progression, commerce, quest, and monetization interface surfaces for Kraken Seas M3/M4/M5 (SPEC-M3 §4/§5.2/§7.3/§8.3-8.4/§9/§11.1/§13.1-13.2; SPEC-M4-M5 §8/§9/§10/§15). Hosted inside the `KrakenShopPanels` ScreenGui, it provides dock-left panel interfaces for Vessel Upgrades (Tracks A/B/C), Nautical Charts (§5.2 island unlock progression), the Daily Quest Board (with streak progression, OQ-6 tomorrow previews, and M4 squad quests), the Museum Collection (artifact donations and locked exhibits), Crew Quarters (daily crew hiring), and Island Dig Odds transparency tables (§7.3 exact percentages and pity counters). It also houses M5 ethical monetization panels: the Product Store (Robux products), the Cosmetic Crate Odds Board (with visible drop tables and pity guarantees prior to purchase affordances), active Booster timers and weekly purchase caps, and the Wardrobe grid (cosmetic equipping, Style Vouchers, and VIP membership perks).

## Interface
- Public Functions:
  - `ShopController.open(panelId: string, siteId: string?)`: Opens the specified UI panel (`"shop"`, `"charts"`, `"board"`, `"museum"`, `"quarters"`, `"odds"`, `"store"`, `"crate_odds"`, `"wardrobe"`, `"vip"`) with optional island/site context.
  - `ShopController.init()`: Initializes panel elements, binds ProximityPrompt triggers for world vendor stands and quest boards, establishes stand proximity polling, registers buy button callbacks, and links into `HudController` opener hooks. Idempotent.
  - `ShopController.destroy()`: Closes open panels, disconnects prompt and input connections, and destroys the `KrakenShopPanels` ScreenGui.
- Subdirectories:
  - None (leaf module).

## Invariants
- Frozen Catalog Truth: Displays prices, probabilities, item statistics, and requirements verbatim from frozen shared catalog tables (`SHOP_CATALOG`, `CHART_CATALOG`, `DAILY_QUEST_CATALOG`, `DIG_WEIGHTS`, `PITY_REGISTRY`, `ProductCatalog`). The client never invents or rounds odds, prices, or inventory thresholds.
- Server-Authoritative Validation: Client UI interactions represent purchase and action requests only. The client fires intent remotes (`PurchaseUpgrade`, `PurchaseChart`, `HireCrewDay`, `DonateArtifact`, `RepairStreak`, `AcceptSquadQuest`, `EquipCosmetic`) or requests native purchase prompts via `MarketplaceService:PromptProductPurchase`. All authority checks, currency deductions, and profile updates occur on the server and synchronize back via `ProfileSync`.
- Single Source Branding: The displayed game title is derived exclusively from `Branding.CONFIG.displayName` (§15.1/§15.3). No hardcoded strings exist in UI copy.
- Ethical Monetization Constraints: Cosmetic crate drop rates and pity counters are displayed prominently before any purchase action, and crate purchase affordances remain gated by `CRATE.surfacedAtLaunch == true`. Boosters enforce weekly purchase limits (`BOOSTER_FINE_PRINT.maxPerWeek = 3`) and show honest remaining timers without artificial countdown timers or FOMO dark patterns.
- Zero Fake UI: Tapping an unaffordable upgrade or item provides clear toast feedback ("Need N more doubloons") and flashes the HUD counter via `HudController.flashCounter()`, rather than ignoring the click or silently dropping the request.

## Side Effects
- Creates and parents `ScreenGui` named `KrakenShopPanels` into `PlayerGui`.
- Fires client-to-server remotes: `PurchaseUpgrade`, `PurchaseChart`, `HireCrewDay`, `DonateArtifact`, `RepairStreak`, `AcceptSquadQuest`, `EquipCosmetic`.
- Invokes native Robux purchase prompts via `MarketplaceService:PromptProductPurchase`.
- Dispatches feedback notifications to `HudController.showToast` and visual blinks via `HudController.flashCounter`.
- Interacts with world `ProximityPrompt` instances (`QuestBoardPrompt`, vendor stand prompts).

## Verification
- Run: `lune run src/tests/run.luau`
