# MuseumService

## Overview
Server manager for the harbor museum exhibit, governing artifact donations, collection capacity progression across wing upgrade tiers, legendary centerpiece displays, and collection completion rewards.

## Interface
- `MuseumService.setDonationListener(fn: ((player: Player, itemId: string) -> ())?): ()` — Registers quest progress listener for artifact donations.
- `MuseumService.donate(player: Player, itemId: unknown): boolean` — Validates and commits an artifact donation transaction.
- `MuseumService.displaySlotFor(profile: ProfileData.Profile, itemId: string): DisplaySlot` — Computes whether an artifact occupies a standard podium or the Wing 2 centerpiece plinth.
- `MuseumService.ownedUniqueCount(profile: ProfileData.Profile): number` — Counts total unique artifacts recorded in a player's collection.
- `MuseumService.buildMuseumKiosk(): Model?` — Spawns the physical museum kiosk and initial exhibition podiums in the harbor.

## Invariants
- Client/Server: Server authoritative validation on all remote events.
- Donation Validation Gate:
  - Player character root part must be <= 20 studs from a tagged `MuseumPodium`.
  - `itemId` must exist in `TREASURE_CATALOG` and must not possess `questKey == true`.
  - Player inventory must hold >= 1 quantity of the item.
  - Exhibit capacity must accommodate the donation according to the player's `museumWing` upgrade tier (Kiosk: 6, Wing 1: 16, Wing 2: 32).
  - Rejections fail silently with zero state modifications, firing `PurchaseRejected` telemetry.
- Doubloon Ordering Covenant: First-time donations credit a doubloon reward, firing `ProfileSync` STRICTLY prior to `DoubloonDelta(newTotal, "museumBonus")`. Duplicate donations award 0 doubloons.
- Legendary Broadcast Filtering: The first donation of a legendary artifact (`emberCrown` or `krakenRelic`) broadcasts a server announcement filtered through `TextService:FilterStringAsync`.

## Side Effects
- Instantiates museum kiosk and podium models under `Workspace`.
- Binds to `DonateArtifact` RemoteEvent; fires `ProfileSync`, `DoubloonDelta`, and `KrakenBanner` RemoteEvents.
- Decrements player inventory and adds items to the persistent `collection` set in `ProfileService`.
- Pushes `MuseumDonated` and `PurchaseRejected` telemetry events.

## Verification
- Run: `lune run src/tests/run.luau`
