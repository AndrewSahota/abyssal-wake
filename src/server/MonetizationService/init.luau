--!strict
-- MonetizationService — Kraken Seas M5: the Robux purchase layer
-- (SPEC-M4-M5-LiveOps §8), the Captain's Cosmetic Crate + pity engine (§9),
-- and the VIP / social-perk boundaries (§10). Self-booting like every other
-- service: the require binds MarketplaceService.ProcessReceipt (§8.5).
--
-- §8.5 PURCHASE FLOW — the numbered contract this module implements:
--   1. the client can only PROMPT a native MarketplaceService purchase — it
--      never grants, prices, or owns purchase state. The M5 shop UI prompts
--      with the NUMERIC dashboard ids from PRODUCT_ID_MAP below (dev-product
--      ids are Creator-dashboard-assigned numbers); this server validates
--      against ProductCatalog's semantic ids, consumed verbatim — no prices,
--      odds, caps or grants are invented here (CONTRACT §3.2 policy).
--   2. ProcessReceipt validates ReceiptId ∉ profile.receiptLedger FIRST
--      (idempotency: a replayed receipt re-returns PurchaseGranted WITHOUT
--      granting again, firing telemetry, or syncing — but ONLY after
--      re-confirming that entry is durable, step 6a; R-3 order pin: the
--      scan runs before product resolution and the cap gate), then
--      productId ∈ ProductCatalog — an unknown id DEFERS (NotProcessedYet,
--      rate-limited ops warn; never cleared unpaid — see CAPS AND PAID
--      RECEIPTS below), and a weekly-capped product at/over its counter's
--      cap DEFERS until the Friday reconcile (issue #6).
--   3. Grants per the ProductDef.grant descriptor, consumed verbatim:
--      cosmetic → ownedCosmetics append {itemId, acquiredAt}; booster →
--      boosterActiveUntil (a REAL unix-seconds timer, §8.3.3) extended while
--      active + boostersThisWeek; VIP → vip flag + the shared +2 storage
--      perk (§10.1); storage/whistle → lifetime perk markers; crate → the
--      full §9.3 pity roll (the grant NEVER rides a client-triggered remote).
--   4. Appends ReceiptId to the ledger, keeping the LAST
--      ProductCatalog.RECEIPT_LEDGER_CAP entries (tuned in ProductCatalog) -- TUNE AT PLAYTEST.
--   5. NEVER touches doubloons: no purchase path fires DoubloonDelta — crate
--      duplicates compensate in non-currency Style Vouchers (§9.2), so the
--      Robux→doubloon pipeline PROTOCOL §2.1 bans cannot exist. There is no
--      DoubloonDelta call site in this file, and DOUBLOON_SOURCES has no
--      purchase-add source to misuse (the 2026-11-08 review fix, §8.5.5).
--   6. Returns PurchaseGranted ONLY after the grant+ledger entry is DURABLE
--      (C1 audit fix #1): ProfileService.forceSave — a save through the
--      per-session queue — must confirm the DataStore write first. On any
--      TRANSIENT failure (profile still loading, player gone, unexpected
--      grant error, save failure) returns NotProcessedYet so Roblox retries —
--      a paid receipt is NEVER dropped (§14 purchases posture: Compensate via
--      the ledger), and an unconfirmed grant is never acked (vault rule:
--      grants are confirmed only after save — a crash within the old 60s
--      autosave window used to lose both the ledger entry and the grant and
--      re-deliver the receipt into a double grant).
--   6a. Retry convergence: a ReceiptId already found in the IN-MEMORY ledger
--      is NOT confirmed on the memory entry alone — forceSave is re-attempted
--      and the receipt confirmed only once a save succeeds. The in-memory
--      ledger guarantees the retry can never double-grant.
--   7. Fires PurchaseCompleted (§8.6) after the ledger append, then one
--      ProfileSync so the client's profile copy sees the grant (a state
--      change WITHOUT a doubloon change syncs only — EconomyService :450-453
--      precedent; the sync-then-delta covenant has no delta here to order).
--
-- ETHICS GUARDRAILS — as code, not comments:
--   * Zero-stat-selling (§8.4, PROTOCOL §2.1): every grant below is
--     cosmetics / sanctioned-capped-convenience / social ONLY. This module
--     contains no code path to damage, reload/fire rate, HP, speed, dig
--     odds, or any progression gate, and invents no grant the catalog does
--     not declare; the §13 M5 gate diffs ProductCatalog's grants against
--     the §8.4 list — a stat-bearing grant is a release blocker.
--   * The booster multiplier applies to doubloon GAINS only (§8.3.1):
--     consumers read profile.boosterActiveUntil and scale their own payout
--     math. Dig loot-table weights and drop rates are untouchable from here.
--   * Weekly caps (booster 3/week §8.2/§8.3.5, crate 3/week §9.2) are
--     enforced server-side on the profile against the SAME Friday 00:00 UTC
--     clock the event windows use (§8.3.2): weekIndexAt() re-derives the
--     LiveOpsService anchor (init.luau:268-275) from the single
--     LiveOpsConfig.EVENT_ROTATION source, with the same +1 wday correction
--     and the same boot self-check — the two clocks cannot drift.
--   * VIP boundaries (§10.2): profile.vip is consumed ONLY for social
--     surfaces (crew-banner text here; lounge/horn/firework by the
--     integrator's emote/lounge code). No stat gain, no loot roll, no
--     doubloon gain, and no gameplay NPC ever reads the flag (§10.2.1-5);
--     removing VIP leaves no orphan progression advantage (§10.2.6 — the
--     only persistent artifacts are cosmetics and the cosmetic-storage slot
--     count, both §8.1-permitted vectors).
--   * ALL user-authored text passes TextService:FilterStringAsync
--     SERVER-side, with the §10.3.2 length cap applied BEFORE filtering;
--     the returned artifact is the FILTERED result, never the raw input
--     (§10.3.1). Telemetry carries UserIds + catalog ids/enums only — no
--     name/text/message field exists in any payload below (§10.3.3).
--
-- CAPS AND PAID RECEIPTS (R-3 ruling, 2026-11-13 — replaces the pre-R-3
-- "honor any delivered receipt" policy flagged for the spec owner): Roblox
-- charges before the callback fires and the client prompts natively (§8.5
-- step 1), and Roblox re-delivers any receipt whose ProcessReceipt callback
-- did NOT return PurchaseGranted — that re-delivery (typically the next
-- join / server session) is the re-grant carrier. So a charge that cannot
-- be granted YET is DEFERRED with NotProcessedYet — never stranded (the
-- protocol §2.1 player-first rule: charged Robux must never be stranded)
-- and never cleared with nothing granted (the pre-R-3 unknown-product
-- behavior was exactly that: charged money dropped with no retry path,
-- issue #5). processReceipt decides in exactly this order:
--   1. IDEMPOTENCY FIRST (§8.5 step 2/6a): the ReceiptId already in the
--      ledger re-returns PurchaseGranted (durable save re-confirmed) — a
--      re-delivered receipt for a grant ALREADY MADE never re-hits the cap
--      gate below (the grant that pushed a weekly counter TO the cap must
--      not make its own retry read as cap-deferred).
--   2. UNKNOWN PRODUCT (no PRODUCT_ID_MAP row or no catalog def) →
--      NotProcessedYet + a rate-limited ops warn (once per productId per
--      server session, pointing at the M5 registration checklist). NO
--      ledger append, NO grant.
--   3. WEEKLY-CAP GATE (issue #6 — caps enforced server-side on ALL
--      purchase paths, including out-of-band native prompts): a booster/
--      crate receipt when the profile's weekly counter is ALREADY at/over
--      the cap → NotProcessedYet. NO grant, NO counter increment (the
--      counter increments ONLY on a real grant, inside the step-4
--      transaction), NO ledger append. The Friday 00:00 UTC reconcile
--      resets the counters, Roblox re-delivers, the receipt then grants —
--      the cap ceiling holds and the money defers rather than strands.
--   4. Known product within cap → the §8.5 steps 3+4+6+7 grant transaction
--      runs unchanged and returns PurchaseGranted only after the durable
--      save.
-- The decision itself is the pure decideReceiptAction export below; the
-- server-controlled shop gates (validateRollCrateRequest /
-- validateBoosterPurchase) still stop the sanctioned path from ever
-- prompting past a cap — the receipt gate covers the out-of-band remainder.
-- §8.5 step 4 is unchanged: the ledger appends ONLY on real grants (the
-- ReceiptLedger two-primitive contract is untouched by all of the above).
--
-- REMOTES (§12.5 — created ONLY by main.server.lua; CONTRACT §4). The three
-- M5 C→S remotes are one-line bridges into this module's validated,
-- fail-silent APIs. The integrator binds them next to the M3/M4 seams
-- (main.server.lua:276-342 pattern) once the M5 shop ships:
--
--   local equipRemote = remotesFolder:WaitForChild("EquipCosmetic")
--   equipRemote.OnServerEvent:Connect(function(player, itemId, slot)
--       -- §12.5 validation (itemId ∈ ownedCosmetics; slot in the closed
--       -- enum) runs inside equipCosmetic — malformed payloads fail silent.
--       MonetizationService.equipCosmetic(player, itemId, slot)
--   end)
--
--   local bannerRemote = remotesFolder:WaitForChild("SetCrewBanner")
--   bannerRemote.OnServerEvent:Connect(function(player, text)
--       -- §12.5 validation (≤24 chars pre-filter; filtered server-side;
--       -- VIP-only) runs inside setCrewBanner, which returns the FILTERED
--       -- artifact for the integrator's session-scoped render (see the
--       -- storage flag on the function).
--       MonetizationService.setCrewBanner(player, text)
--   end)
--
--   local rollRemote = remotesFolder:WaitForChild("RollCrate")
--   rollRemote.OnServerEvent:Connect(function(player, crateId)
--       -- §12.5: "crateId known; cratesThisWeek < 3; Robux side handled via
--       -- ProcessReceipt — this remote only surfaces results". The roll
--       -- runs inside ProcessReceipt (a paid grant can never depend on a
--       -- client call), so the handler SURFACES the stored result:
--       if not MonetizationService.validateCrateId(crateId) then
--           return
--       end
--       local result = MonetizationService.takeLastCrateResult(player)
--       if result ~= nil then
--           rollRemote:FireClient(player, result)
--       end
--   end)
--
--   validateRollCrateRequest (the full §12.5 gate: crateId known + crate
--   surfaced + cratesThisWeek < cap after the weekly reconcile) is provided
--   for a fresh-roll INITIATION wiring — it is intentionally NOT in the
--   surfacing handler above, because after the 3rd legitimate crate
--   cratesThisWeek == 3 and the §12.5 "< 3" gate would refuse to surface
--   that crate's own paid result. If a future schema adds a crate-credit
--   field so rolls can move out of ProcessReceipt, the RollCrate handler
--   becomes validateRollCrateRequest → rollCrateNow — flagged for the spec
--   owner (§12.4's locked field list has no crate-credit field).
--
-- Zero client authority: every entry point is either a server callback
-- (ProcessReceipt) or re-validates its whole payload server-side and fails
-- silent (PROTOCOL §5.1; EconomyService §11.2 discipline). No yield sits
-- between a validator and its commit.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

local LiveOpsConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LiveOpsConfig"))
local ProductCatalog = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProductCatalog"))
local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
-- F1 extraction #10: the §8.5 step 4 ledger primitives moved to a frozen
-- shared module — append is the inline keep-the-last-cap write pair, contains
-- is this module's §8.5 step 2 idempotency scan's linear compare shape.
-- Behavior is unchanged; the cap stays consumed from ProductCatalog, never
-- restated (CONTRACT §3.2).
local ReceiptLedger = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ReceiptLedger"))
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
-- The PityGuaranteedTier / VipPerk / CosmeticSlot unions used at telemetry
-- call sites live in Telemetry's Types sibling; requiring it directly is the
-- same relationship EconomyService uses (init.luau:56-59).
local Types = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"):WaitForChild("Types"))
-- Server sibling (EconomyService :63 pattern — script.Parent is the Server
-- folder; Rojo maps src/server/<Name>/init.luau to a module inside it).
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))

local MonetizationService = {}

--------------------------------------------------------------------------------
-- Types
--------------------------------------------------------------------------------

-- MarketplaceService.ProcessReceipt's receipt payload — the structural
-- subset this module reads (Roblox's full type carries more fields; a
-- narrower accepted record is assignment-compatible with the callback).
type ReceiptInfo = {
	PlayerId: number,
	ProductId: number,
	ReceiptId: string,
}

-- One crate roll, surfaced to the client through the RollCrate handler (see
-- the REMOTES block). The paid grant (cosmetic or voucher) is ALREADY on the
-- profile when this is surfaced — surfacing is UI, never the grant path.
export type CrateRollResult = {
	crateId: string,
	rarity: Types.CrateRarity,
	itemId: string, -- the rolled cosmetic id (the §9.2 odds-row item)
	wasDuplicate: boolean, -- already owned → compensated with a Style Voucher (§9.2)
	grantedItemId: string?, -- the cosmetic granted THIS roll; nil when duplicate
	voucherGranted: boolean,
	pityForced: boolean, -- the §9.3 engine forced this roll's tier
	guaranteedTier: Types.PityGuaranteedTier?, -- set iff pityForced
	rollsSinceMythic: number, -- the counter at the roll (incremented BEFORE it, §9.3.2)
}

--------------------------------------------------------------------------------
-- Tunables
--------------------------------------------------------------------------------

-- §10.3.2 length caps, applied BEFORE filtering -- TUNE AT PLAYTEST. The
-- nameplate's 20-char cap lives in ProductCatalog.NAMEPLATE_TEXT_CAP_CHARS
-- (the catalog owns purchase constants; the banner is not a purchase).
local BANNER_TEXT_CAP_CHARS = 24

-- FLAGGED DECISION (see ProductCatalog CRATE comment): §12.4 stores
-- styleVouchers as a BARE count — per-voucher rarity ceilings are NOT
-- persisted, so which published §9.2 bound applies at redemption is a
-- MonetizationService/spec-owner decision. This module bounds EVERY voucher
-- at "common" — the strictest published row — so redemption can never
-- over-deliver against the odds board (a common duplicate must not be able
-- to mint a mythic item; that would break the published compensation). The
-- cost: rarer duplicates' vouchers under-deliver (25%/10%/4.9%/0.1% of
-- rolls). Fixing it needs a schema field for the bound — spec owner's call.
local VOUCHER_REDEMPTION_BOUND: ProductCatalog.CrateRarity = "common"

-- Rarity ranking for the §9.2 "rarity or lower" rules (order = the odds-table
-- order, ProductCatalog.CrateRarity).
local RARITY_RANK: { [ProductCatalog.CrateRarity]: number } = {
	common = 1,
	rare = 2,
	epic = 3,
	legendary = 4,
	mythic = 5,
}
local RANK_LEGENDARY = RARITY_RANK.legendary :: number
local RANK_MYTHIC = RARITY_RANK.mythic :: number

-- questFlags key prefixes (set semantics, ProfileData init.luau:109;
-- sanitize keeps every string→true key, Shared/ProfileSanitize —
-- the LiveOpsService day-marker precedent, NOT a schema change). Prefixes
-- are distinct from LiveOpsService's EventDay_/EventCosmetic_ and
-- QuestService's dig flag so no parse can collide.
--   MonCapWeek_<weekIndex>  — the weekly-cap epoch (§8.3.2 Friday clock)
--   MonPerk_<perk>          — lifetime one-shot perk ownership
local WEEK_CAP_FLAG_PREFIX = "MonCapWeek_"
local PERK_FLAG_PREFIX = "MonPerk_"

local function perkFlagKey(perk: string): string
	return PERK_FLAG_PREFIX .. perk
end

-- Numeric dev-product registration (the §8.5 step 2 seam): MarketplaceService
-- receipts arrive with the NUMERIC id assigned by the Creator dashboard;
-- ProductCatalog's semantic ids are what this server validates against.
-- Register each dashboard id → catalog id once the products exist — the map
-- is the ONLY place numeric ids live. EMPTY AT SHIP (ids cannot exist before
-- registration): until rows are added, every receipt DEFERS with a rate-
-- limited ops warn (see processReceipt — R-3: never cleared unpaid). TUNE AT
-- REGISTRATION. The M5 shop UI prompts with
-- getProductIdForCatalog(catalogId) so the UI and this map cannot disagree.
local PRODUCT_ID_MAP: { [number]: string } = {
	-- [1234567890] = "hullWrapSingle", -- EXAMPLE shape — TUNE AT REGISTRATION
}

--------------------------------------------------------------------------------
-- Friday 00:00 UTC weekly clock (§8.3.2 — the events clock, shared pattern)
--------------------------------------------------------------------------------

local ROTATION = LiveOpsConfig.EVENT_ROTATION

-- WEEKDAY-NUMBERING CORRECTION — keep in sync with LiveOpsService
-- (init.luau:260-268): LiveOpsConfig annotates rotationWeekdayUtc = 5 as
-- "-- Friday" under a 1=Sunday numbering, but Lua's os.date("!*t").wday runs
-- 1=Sunday…7=Saturday, which makes 5 = THURSDAY. The spec anchor is Friday
-- 00:00 UTC (§6.2), so the config value is converted +1 into Lua wday here.
-- Exactly one of {config value, this offset} changes when §18 Q7 retunes the
-- slot — never both.
local ANCHOR_WDAY_LUA = ROTATION.rotationWeekdayUtc + 1
local ANCHOR_FIRST_DAY = (ANCHOR_WDAY_LUA - 5) % 7
local ANCHOR_WEEK0 = ANCHOR_FIRST_DAY * 86400 + ROTATION.rotationHourUtc * 3600
-- The caps week IS the events window (§8.3.2 "the same Friday 00:00 UTC
-- clock as events"): the divisor is the config's window length, so the cap
-- boundary and the event boundary are the same instant by construction.
local WEEK_SECONDS = ROTATION.windowLengthDays * 86400

-- Whole weeks since the anchor (LiveOpsService computeWindow's windowNumber
-- minus 1 — identical math over the identical anchor).
local function weekIndexAt(now: number): number
	return math.floor((now - ANCHOR_WEEK0) / WEEK_SECONDS)
end

-- Phase 1 PC2 (receipt/cap test coverage): the pure weekly-cap clock exports.
-- The Lune suite must pin the Friday 00:00 UTC boundary against THE ANCHOR
-- THE CODE ACTUALLY USES — these exact constants, never a re-derivation — so
-- the anchor table, the epoch-marker helper and the reconcile itself are
-- exported pure on the module table (the §12.5 validators' "exported for
-- that wiring and for tests" precedent). The alternative considered — moving
-- the pure core into Shared/ReceiptLedger as a second export — was rejected:
-- it would break ReceiptLedger.spec's pinned "exactly the two primitives"
-- export surface (an existing spec file this package must not touch) and
-- split the clock away from this module's boot self-check, which must keep
-- verifying the anchor at require time. WEEK_CAP_ANCHOR is a plain value
-- table (not frozen): it is a derived view over the frozen EVENT_ROTATION,
-- mirroring how PRODUCT_ID_MAP's public alias stays a view over the map.

-- The questFlags epoch marker for the week `now` falls in (the §12.4
-- questFlags-marker epoch — see the reconcile below for the justification).
function MonetizationService.weekCapMarker(now: number): string
	return WEEK_CAP_FLAG_PREFIX .. tostring(weekIndexAt(now))
end

-- Boot self-check (LiveOpsService init.luau:303-323 pattern): the anchor
-- must actually BE the configured weekday and hour in UTC — a loud boot
-- warn, never a silently mis-anchored cap week.
do
	local probe = os.date("!*t", ANCHOR_WEEK0) :: any
	local probeWday = type(probe) == "table" and probe.wday or nil
	local probeHour = type(probe) == "table" and probe.hour or nil
	if probeWday ~= ANCHOR_WDAY_LUA or probeHour ~= ROTATION.rotationHourUtc then
		warn(
			string.format(
				"[MonetizationService] weekly-cap anchor self-check FAILED: anchor computes to wday %s hour %s UTC"
					.. " but the config wants Lua wday %d hour %d — booster/crate caps would reset on the wrong slot"
					.. " (LiveOpsConfig.EVENT_ROTATION vs the ANCHOR_WDAY_LUA correction)",
				tostring(probeWday),
				tostring(probeHour),
				ANCHOR_WDAY_LUA,
				ROTATION.rotationHourUtc
			)
		)
	end
end

-- New events week (Friday 00:00 UTC, §8.3.2): both weekly counters reset
-- together and earlier weeks' markers are swept so the questFlags footprint
-- stays bounded (LiveOpsService sweepStaleDayMarkers precedent,
-- init.luau:575-582). §12.4's locked field list has NO week-stamp field, so
-- the epoch rides a questFlags marker — same non-schema-change justification
-- as the LiveOps day markers; flagged for the spec owner. Pure (profile in,
-- no services, no yields) and exported for the Lune suite (see the export
-- note above) — every live call site goes through this same function, so the
-- tests pin exactly what production runs.
function MonetizationService.reconcileWeeklyCapsInProfile(profile: ProfileData.Profile, now: number): ()
	local marker = WEEK_CAP_FLAG_PREFIX .. tostring(weekIndexAt(now))
	if profile.questFlags[marker] == true then
		return
	end
	profile.boostersThisWeek = 0
	profile.cratesThisWeek = 0
	profile.questFlags[marker] = true
	for key in profile.questFlags do
		if key ~= marker and string.sub(key, 1, #WEEK_CAP_FLAG_PREFIX) == WEEK_CAP_FLAG_PREFIX then
			profile.questFlags[key] = nil -- clearing a non-current key mid-iteration is defined Lua behavior
		end
	end
end

-- The §8.3.2 anchor as one derived view — the same constants the boot
-- self-check above verified and reconcileWeeklyCapsInProfile consumes, so
-- the Lune suite computes boundary instants from THESE numbers.
MonetizationService.WEEK_CAP_ANCHOR = {
	wdayLua = ANCHOR_WDAY_LUA, -- the corrected Lua wday (config value + 1)
	week0 = ANCHOR_WEEK0, -- unix seconds of week 0's first boundary
	weekSeconds = WEEK_SECONDS, -- the config's window length, in seconds
}

--------------------------------------------------------------------------------
-- Catalog-derived indexes (built once from the frozen tables — no odds, no
-- ids, no rarities invented: §3.2 verbatim policy)
--------------------------------------------------------------------------------

-- itemId → equip slot, from every cosmetic grant in the launch set (the
-- §8.2 PRODUCTS cosmetic items + the §9.2 crate odds rows). LiveOpsService's
-- event cosmetic ("RegattaFlag") is NOT here — it is granted as a questFlags
-- marker by the M4 builder (LiveOpsService init.luau:712-754), never enters
-- ownedCosmetics, and therefore cannot equip through EquipCosmetic; flagged
-- for the spec owner (it predates the v3 schema).
local COSMETIC_SLOT_BY_ITEM: { [string]: ProductCatalog.CosmeticSlot } = {}
for _, product in ProductCatalog.PRODUCTS do
	if product.grant.kind == "cosmetic" then
		for _, item in product.grant.items do
			COSMETIC_SLOT_BY_ITEM[item.itemId] = item.slot
		end
	end
end
for _, entry in ProductCatalog.CRATE.odds do
	if entry.itemId ~= nil and entry.slot ~= nil then
		COSMETIC_SLOT_BY_ITEM[entry.itemId] = entry.slot
	end
end

-- itemId → §9.2 rarity, for the "rarity or lower" voucher rules. Crate rows
-- carry their rarity verbatim; direct-launch items inherit their SLOT CLASS's
-- row from the published §9.2 table (Common = hull wrap, Rare = sail emblem,
-- Epic = figurehead, Legendary = particle wake; Mythic's goldenFigurehead is
-- a crate row). Items with no §9.2 class row (crew skins, nameplate, avatar
-- titles) have no derivable rarity and are NOT voucher-redeemable — flagged
-- for the spec owner.
local COSMETIC_RARITY_BY_ITEM: { [string]: ProductCatalog.CrateRarity } = {}
for _, entry in ProductCatalog.CRATE.odds do
	if entry.itemId ~= nil and entry.rarity ~= nil then
		COSMETIC_RARITY_BY_ITEM[entry.itemId] = entry.rarity
	end
end
local SLOT_CLASS_RARITY: { [ProductCatalog.CosmeticSlot]: ProductCatalog.CrateRarity } = {
	hullWrap = "common", -- §9.2 row 1
	sailEmblem = "rare", -- §9.2 row 2
	figurehead = "epic", -- §9.2 row 3
	particleWake = "legendary", -- §9.2 row 4
}
for itemId, slot in COSMETIC_SLOT_BY_ITEM do
	if COSMETIC_RARITY_BY_ITEM[itemId] == nil then
		COSMETIC_RARITY_BY_ITEM[itemId] = SLOT_CLASS_RARITY[slot]
	end
end

-- The closed equip-slot union (§12.5 EquipCosmetic "slot in closed enum"),
-- mirroring ProductCatalog.CosmeticSlot / Telemetry Types.CosmeticSlot —
-- kept in sync by pin (the catalog's own keep-in-sync convention).
local COSMETIC_SLOTS: { [string]: true } = {
	hullWrap = true,
	figurehead = true,
	sailEmblem = true,
	avatarTitle = true,
	particleWake = true,
	crewSkin = true,
	nameplate = true,
}

-- The §8.2 storage constants, consumed verbatim from the catalog row (never
-- restated here). Used only by getCosmeticStorageSlots — the §12.4 gap flag
-- on the extraStorageSlots product (no v3 field persists the slot delta) is
-- resolved by DERIVATION: base 6 + the one-shot MonPerk_extraStorage marker.
local extraStorageDef = ProductCatalog.PRODUCT_INDEX.extraStorageSlots
local BASE_STORAGE_SLOTS = 6 -- §8.2 "6 → 8 slots -- TUNE AT PLAYTEST base 6"
local STORAGE_SLOT_DELTA = 2 -- §8.2 grant column (+2; §10.1 VIP shares it)
if extraStorageDef ~= nil and extraStorageDef.grant.kind == "extraStorage" then
	BASE_STORAGE_SLOTS = extraStorageDef.grant.baseSlots
	STORAGE_SLOT_DELTA = extraStorageDef.grant.slotDelta
else
	warn("[MonetizationService] extraStorageSlots missing from ProductCatalog — storage fell back to 6+2 (§8.2)")
end

--------------------------------------------------------------------------------
-- Profile access + purchase-path hardening
--------------------------------------------------------------------------------

-- ProfileService's exported Profile type and its sanitizeProfile (aliased
-- from Shared/ProfileSanitize — F1 extraction #10) now speak v3 (the §12.4
-- sanitize pass landed in the shared sanitizer — every §12.4 field is
-- coerced fail-silent on every load), and ProfileData.migrate's v3 branch
-- (ProfileData init.luau:1170-1221) nil-backfills the defaults, so every
-- loaded profile carries all §12.4 fields. The shared type is still cast
-- ONCE here at the boundary.
local function getV3Profile(player: Player): ProfileData.Profile?
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return nil -- not loaded yet / session closed: callers fail void or retry
	end
	return profile :: ProfileData.Profile
end

-- Purchase-path hardening (fail-silent posture, PROTOCOL §5.1): belt-and-
-- suspenders behind ProfileService's v3 sanitize pass (see getV3Profile) —
-- if a corrupt NON-nil v3 value ever slipped past sanitize (a future code
-- path writing before load), it would reach the receipt path and turn
-- `+= 1` / `#t` into a thrown error — which processReceipt answers with
-- NotProcessedYet FOREVER (a paid receipt stuck in an infinite retry). These
-- guards cover exactly the v3 state this module touches, mirroring
-- ProfileService's own coercion style; they repair, never reorder.
local function ensureV3Shape(profile: ProfileData.Profile): ()
	if type(profile.receiptLedger) ~= "table" then
		profile.receiptLedger = {}
	end
	if type(profile.questFlags) ~= "table" then
		-- The receipt path indexes this immediately after the repair
		-- (reconcileWeeklyCapsInProfile stamps the week marker here;
		-- grantProduct writes the MonPerk_ markers) — an unrepaird corrupt
		-- value would throw inside processReceipt and re-throw on every
		-- Roblox re-delivery, so the paid receipt could never converge.
		profile.questFlags = {}
	end
	if type(profile.ownedCosmetics) ~= "table" then
		profile.ownedCosmetics = {}
	end
	if type(profile.equippedCosmetics) ~= "table" then
		profile.equippedCosmetics = {}
	end
	if type(profile.styleVouchers) ~= "number" or profile.styleVouchers < 0 then
		profile.styleVouchers = 0
	end
	if type(profile.boostersThisWeek) ~= "number" or profile.boostersThisWeek < 0 then
		profile.boostersThisWeek = 0
	end
	if type(profile.cratesThisWeek) ~= "number" or profile.cratesThisWeek < 0 then
		profile.cratesThisWeek = 0
	end
	if type(profile.boosterActiveUntil) ~= "number" or profile.boosterActiveUntil < 0 then
		profile.boosterActiveUntil = 0
	end
	if type(profile.pity) ~= "table" then
		profile.pity = { rollsSinceLegendary = 0, rollsSinceMythic = 0, totalCratesOpened = 0 }
	end
	if type(profile.pity.rollsSinceLegendary) ~= "number" or profile.pity.rollsSinceLegendary < 0 then
		profile.pity.rollsSinceLegendary = 0
	end
	if type(profile.pity.rollsSinceMythic) ~= "number" or profile.pity.rollsSinceMythic < 0 then
		profile.pity.rollsSinceMythic = 0
	end
	if type(profile.pity.totalCratesOpened) ~= "number" or profile.pity.totalCratesOpened < 0 then
		profile.pity.totalCratesOpened = 0
	end
end

local function isCosmeticOwned(profile: ProfileData.Profile, itemId: string): boolean
	for _, owned in profile.ownedCosmetics do
		if type(owned) == "table" and owned.itemId == itemId then
			return true
		end
	end
	return false
end

-- One-warn-per-session dedupe for the suspended-write receipt warn below
-- (the ProfileService warnedLost pattern, init.luau:544-547): Roblox retries
-- a NotProcessedYet receipt indefinitely, so an undeduped warn re-fires on
-- every retry. UserId-keyed, swept on leave in the handler below (a rejoin
-- is a fresh session and may warn once again).
local warnedSuspendedByUser: { [number]: true } = {}

-- One-warn-per-session dedupe for the unknown-product deferral warn (R-3;
-- the warnedSuspendedByUser pattern above): Roblox retries a NotProcessedYet
-- receipt indefinitely, so an undeduped warn re-fires on every retry.
-- ProductId-keyed per SERVER session — a product id is global, not
-- per-player, so unlike warnedSuspendedByUser there is no PlayerRemoving
-- sweep (the map stays small: one key per mis-registered dashboard id).
local warnedUnknownProductIds: { [number]: true } = {}

-- The last crate roll per user, for the RollCrate surfacing handler. The
-- paid grant is already ON the profile before this is read (rollCrate runs
-- inside ProcessReceipt), so a lost surfacing (crash before the client asks)
-- loses UI only, never the grant; the in-memory map is UserId-keyed and
-- swept on leave (the M3 carried finding about legsByBoat leaks, applied).
local lastCrateResultByUser: { [number]: CrateRollResult } = {}

Players.PlayerRemoving:Connect(function(player)
	lastCrateResultByUser[player.UserId] = nil
	warnedSuspendedByUser[player.UserId] = nil
end)

--------------------------------------------------------------------------------
-- Crate roll machinery (§9.2/§9.3)
--------------------------------------------------------------------------------

local crateRng = Random.new() -- IslandService digRng precedent (init.luau:705)

-- The §9.2/CONTRACT §3.2 primitive, verbatim shape of IslandService's
-- rollDigItem (init.luau:730-738): ONE ordered weighted table, one roll,
-- first hit wins, terminal entry last. For a PAID roll a miss must be
-- impossible (ProductCatalog's terminal-entry note: "a paid roll must always
-- land a rarity"), and the §9.2 odds sum to exactly 1 — so a terminal/
-- under-sum landing is float dust: re-roll (bounded; cannot realistically
-- loop).
local function rollCrateEntry(): ProductCatalog.CrateOddsEntry
	for _ = 1, 4 do
		local roll = crateRng:NextNumber()
		for _, entry in ProductCatalog.CRATE.odds do
			roll -= entry.weight
			if roll < 0 then
				if entry.itemId ~= nil then
					return entry
				end
				break -- terminal-entry dust: re-roll
			end
		end
	end
	-- Unreachable in practice (odds sum to 1); the modal (first) entry keeps
	-- the function total.
	return ProductCatalog.CRATE.odds[1]
end

-- Pity changes WHICH item a roll yields, never the published odds board
-- (§9.3.5): a forced roll re-rolls WITHIN the entries at/above the
-- guaranteed tier, weights normalized — legendary 0.049 vs mythic 0.001 keep
-- their published 49:1 ratio inside the forced set.
local function rollForcedAtLeast(minRank: number): ProductCatalog.CrateOddsEntry
	local candidates: { ProductCatalog.CrateOddsEntry } = {}
	local total = 0
	for _, entry in ProductCatalog.CRATE.odds do
		if entry.rarity ~= nil and (RARITY_RANK[entry.rarity] :: number) >= minRank then
			table.insert(candidates, entry)
			total += entry.weight
		end
	end
	if #candidates == 0 then
		-- Catalog drift (a forced tier with no odds row): degrade to the
		-- published roll rather than crash a paid path.
		return rollCrateEntry()
	end
	local roll = crateRng:NextNumber() * total
	for _, entry in candidates do
		roll -= entry.weight
		if roll < 0 then
			return entry
		end
	end
	return candidates[1] -- float dust: the modal (first) candidate
end

-- The §9.3 pity engine, consumed by the crate receipt path. Counter order is
-- load-bearing: BOTH counters increment BEFORE the roll (§9.3.2); the mythic
-- ceiling is HARD (§9.3.4); forced legendary consumes the legendary counter
-- while the mythic counter keeps climbing (§9.3.3).
local function rollCrate(player: Player, profile: ProfileData.Profile): CrateRollResult
	local pity = profile.pity
	local now = os.time()

	pity.rollsSinceLegendary += 1
	pity.rollsSinceMythic += 1
	local rollsSinceMythicAtRoll = pity.rollsSinceMythic

	local forcedMythic = pity.rollsSinceMythic >= ProductCatalog.CRATE.mythicForcedAt
	local forcedLegendary = pity.rollsSinceLegendary >= ProductCatalog.CRATE.legendaryForcedAt
	local pityForced = forcedMythic or forcedLegendary

	local entry: ProductCatalog.CrateOddsEntry
	local guaranteedTier: Types.PityGuaranteedTier?
	if forcedMythic then
		entry = rollForcedAtLeast(RANK_MYTHIC)
		guaranteedTier = "mythic"
		-- The guarantee landed at mythic, which is Legendary-or-better too:
		-- both counters consume (the M3 §7.4 step-2 consume-and-reset
		-- convention; a pity counter counts rolls SINCE its last hit).
		pity.rollsSinceLegendary = 0
		pity.rollsSinceMythic = 0
	elseif forcedLegendary then
		entry = rollForcedAtLeast(RANK_LEGENDARY)
		guaranteedTier = "legendary"
		pity.rollsSinceLegendary = 0 -- Legendary consumed; the Mythic counter keeps climbing (§9.3.3)
		if entry.rarity == "mythic" then
			-- A mythic landed inside the forced set: rolls-since-mythic is
			-- now 0 by definition, whatever forced the roll.
			pity.rollsSinceMythic = 0
		end
	else
		entry = rollCrateEntry()
		-- Natural hits consume their own counter (same convention).
		if entry.rarity == "legendary" then
			pity.rollsSinceLegendary = 0
		elseif entry.rarity == "mythic" then
			pity.rollsSinceLegendary = 0
			pity.rollsSinceMythic = 0
		end
	end
	pity.totalCratesOpened += 1

	local rarity = entry.rarity :: Types.CrateRarity -- non-nil: terminal entries never return (rollCrateEntry/rollForcedAtLeast)
	local itemId = entry.itemId :: string

	-- §9.2 duplicate compensation: ONE Style Voucher — non-currency, never
	-- doubloons (§8.5 step 5). The per-row voucherRarity bound is NOT
	-- persisted (§12.4 bare count) — see VOUCHER_REDEMPTION_BOUND.
	local wasDuplicate = isCosmeticOwned(profile, itemId)
	local grantedItemId: string? = nil
	local voucherGranted = false
	if wasDuplicate then
		profile.styleVouchers += 1
		voucherGranted = true
	else
		table.insert(profile.ownedCosmetics, { itemId = itemId, acquiredAt = now } :: ProfileData.OwnedCosmetic)
		grantedItemId = itemId
	end

	Telemetry.push(
		Telemetry.newCrateRolled(player.UserId, ProductCatalog.CRATE.id, rarity, pityForced, rollsSinceMythicAtRoll)
	)
	if guaranteedTier ~= nil then
		-- One PityTriggered per forced roll: when both floors trip on the
		-- same roll (mythic ≥ 120 implies legendary ≥ 60), the stronger
		-- guarantee ("mythic") is the reported tier.
		Telemetry.push(Telemetry.newPityTriggered(player.UserId, ProductCatalog.CRATE.id, guaranteedTier))
	end

	return {
		crateId = ProductCatalog.CRATE.id,
		rarity = rarity,
		itemId = itemId,
		wasDuplicate = wasDuplicate,
		grantedItemId = grantedItemId,
		voucherGranted = voucherGranted,
		pityForced = pityForced,
		guaranteedTier = guaranteedTier,
		rollsSinceMythic = rollsSinceMythicAtRoll,
	}
end

--------------------------------------------------------------------------------
-- Grant paths (§8.5 step 3) — pure table writes, no yields, no throws after
-- validation (EconomyService commit discipline)
--------------------------------------------------------------------------------

local function grantCosmeticItem(profile: ProfileData.Profile, item: ProductCatalog.CosmeticItem, now: number): ()
	if isCosmeticOwned(profile, item.itemId) then
		-- Direct-purchase duplicate: §8.2 grants unlimited STOCK, but an
		-- owned cosmetic cannot be owned twice (and nameplate is capped
		-- "1 per boat", §8.2 — same owned-check). Compensation follows
		-- §9.2's principle — one non-currency Style Voucher, never
		-- doubloons (§8.5 step 5). UNSPECIFIED by the spec for direct
		-- purchases — flagged for the spec owner; the M5 shop UI should
		-- mark owned items unpromptable so this is unreachable in practice.
		profile.styleVouchers += 1
		warn("[MonetizationService] duplicate cosmetic purchase honored as a Style Voucher: " .. item.itemId)
		return
	end
	table.insert(profile.ownedCosmetics, { itemId = item.itemId, acquiredAt = now } :: ProfileData.OwnedCosmetic)
end

local function grantProduct(player: Player, profile: ProfileData.Profile, def: ProductCatalog.ProductDef): ()
	local grant = def.grant
	local now = os.time()

	if grant.kind == "cosmetic" then
		for _, item in grant.items do
			grantCosmeticItem(profile, item, now)
		end
	elseif grant.kind == "booster" then
		-- §8.3.4: boosters never stack — buying while active EXTENDS by the
		-- duration (maxActive = 1 is inherent to the single timer field).
		-- §8.3.3: a REAL timer on an owned item — consumers render
		-- boosterActiveUntil - os.time(), never a manufactured countdown.
		local anchor = if profile.boosterActiveUntil > now then profile.boosterActiveUntil else now
		profile.boosterActiveUntil = anchor + grant.durationSeconds
		profile.boostersThisWeek += 1
		if profile.boostersThisWeek > ProductCatalog.BOOSTER_FINE_PRINT.maxPerWeek then
			-- Backstop under R-3 (CAPS AND PAID RECEIPTS above): the receipt
			-- cap gate defers at/over the cap BEFORE grantProduct can run, so
			-- this fires only if a corrupt/unrepaired counter slipped past
			-- (see ensureV3Shape) — still counted honestly, still warned.
			warn(
				string.format(
					"[MonetizationService] booster weekly cap exceeded (%d > %d) — out-of-band receipt honored for user %d",
					profile.boostersThisWeek,
					ProductCatalog.BOOSTER_FINE_PRINT.maxPerWeek,
					player.UserId
				)
			)
		end
		Telemetry.push(Telemetry.newBoosterActivated(player.UserId, grant.multiplier, grant.durationSeconds))
	elseif grant.kind == "extraStorage" then
		local marker = perkFlagKey("extraStorage")
		if profile.questFlags[marker] == true then
			-- Already granted — by this SKU's maxPerAccount = 1 purchase or
			-- by VIP's bundled +2 (§10.1 "shared with the standalone
			-- convenience SKU; VIP grants it once"). The receipt is honored
			-- (charged — CAPS AND PAID RECEIPTS); the perk is NOT doubled.
			warn("[MonetizationService] extra-storage perk already owned — receipt honored, no double grant")
			return
		end
		profile.questFlags[marker] = true
	elseif grant.kind == "quickTravelWhistle" then
		local marker = perkFlagKey("quickTravelWhistle")
		if profile.questFlags[marker] ~= true then
			profile.questFlags[marker] = true
		end
		-- The USE side (cooldownSeconds 120, harborDestinationsOnly — the
		-- grant fields, consumed verbatim) is the integrator's travel
		-- system, which reads this marker; §8.2's cap column is a USE
		-- cooldown, not a purchase cap.
	elseif grant.kind == "vip" then
		if profile.vip then
			-- §8.2 "1 per account": a re-buy is honored (charged), nothing
			-- is re-granted (§10.2.6: no orphan advantage either way).
			warn("[MonetizationService] VIP already active — receipt honored, no double grant")
		else
			profile.vip = true
		end
		-- The shared +2 storage perk rides the SAME lifetime marker as the
		-- standalone SKU — whichever lands first owns it (§10.1).
		local storageMarker = perkFlagKey("extraStorage")
		if profile.questFlags[storageMarker] ~= true then
			profile.questFlags[storageMarker] = true
		end
		-- §17 Q4 locked default: the whistle ships BUNDLED with VIP
		-- (includesQuickTravelWhistle grant field — VipPerkUsed §10.4 has no
		-- "whistle" perk, so ownership is the marker; flagged for the spec
		-- owner along with the bundled-perk omission from §10.1's table).
		if grant.includesQuickTravelWhistle and profile.questFlags[perkFlagKey("quickTravelWhistle")] ~= true then
			profile.questFlags[perkFlagKey("quickTravelWhistle")] = true
		end
		-- §10.2 boundary pin: profile.vip is now true; the lounge/horn/
		-- firework/banner consumption lives on the integrator's social
		-- surfaces (the banner here). NOTHING in this module grants stats,
		-- loot odds, or doubloons from the flag (§8.4/§10.2.2/§10.2.5).
	elseif grant.kind == "crate" then
		if ProductCatalog.CRATE.surfacedAtLaunch ~= true then
			-- §17 Q2 locked default: the crate ships NOT surfaced (direct
			-- purchases are the launch set). The flag is a SHOP-VISIBILITY
			-- gate ONLY — it gates the client surface + validateRollCrate-
			-- Request, NEVER the receipt path: an out-of-band receipt for the
			-- unsurfaced crate is a legitimate purchase and is NOT deferred
			-- for non-cap reasons (R-3, CAPS AND PAID RECEIPTS above) — only
			-- the weekly-cap gate can defer it. The loud warn stays for ops.
			warn(
				"[MonetizationService] crate receipt while surfacedAtLaunch = false — receipt honored, flagged for ops"
			)
		end
		profile.cratesThisWeek += 1
		local crateCap = ProductCatalog.CRATE.caps.maxPerWeek
		if crateCap ~= nil and profile.cratesThisWeek > crateCap then
			-- Backstop under R-3 (see the booster backstop note above): the
			-- receipt cap gate defers at/over the cap BEFORE grantProduct
			-- can run — this fires only on a corrupt/unrepaired counter.
			warn(
				string.format(
					"[MonetizationService] crate weekly cap exceeded (%d > %d) — out-of-band receipt honored for user %d",
					profile.cratesThisWeek,
					crateCap,
					player.UserId
				)
			)
		end
		-- §9.3: the full pity roll executes HERE — the paid grant (cosmetic
		-- or voucher) is atomic with the receipt ledger, never deferred to a
		-- client-triggered remote (§14 purchases posture).
		lastCrateResultByUser[player.UserId] = rollCrate(player, profile)
	else
		-- The ProductGrant union is closed; a catalog extension must add its
		-- branch here (the compiler will force it once the kind exists).
		warn(
			"[MonetizationService] unknown grant kind on product " .. def.id .. " — receipt honored, nothing granted"
		)
	end
end

local function appendReceipt(profile: ProfileData.Profile, receiptId: string): ()
	-- §8.5 step 4: keep the LAST ProductCatalog.RECEIPT_LEDGER_CAP receipts.
	-- F1 extraction #10: the primitive itself lives in Shared/ReceiptLedger —
	-- newest kept, oldest dropped at the cap, no dedupe here (the §8.5 step 2
	-- idempotency scan is upstream, below).
	ReceiptLedger.append(profile.receiptLedger, receiptId, ProductCatalog.RECEIPT_LEDGER_CAP)
end

--------------------------------------------------------------------------------
-- ProcessReceipt (§8.5) — bound once at require time
--------------------------------------------------------------------------------

-- R-3 (2026-11-13) decision core for processReceipt, pure and exported for
-- the Lune suite (the WEEK_CAP_ANCHOR / reconcileWeeklyCapsInProfile pure-
-- export pattern above): pure inputs → pure output, no service, profile or
-- module-state access, so the tests pin exactly what production runs. Frozen
-- semantics:
--   catalogDef == nil                          → "deferUnknown"
--   weekly-capped def, weeklyUseCount >= cap   → "deferCap"
--   otherwise                                  → "grant"
-- "defer" means Enum.ProductPurchaseDecision.NotProcessedYet in the caller:
-- Roblox re-delivers the receipt (typically the next join / server session),
-- which is the R-3 re-grant carrier — charged money defers, never strands
-- (PROTOCOL §2.1), and it defers only TO the Friday 00:00 UTC reconcile,
-- never past it. The weekly-cap encoding is the catalog's ProductCaps one —
-- nil = the cap does not apply (no launch def uses 0, and a non-positive
-- value is treated as uncapped the same way). The cap sources are EXACTLY
-- the ones grantProduct's backstop warns read — BOOSTER_FINE_PRINT.maxPerWeek
-- for the booster kind (the doubloonBooster def's caps.maxPerWeek aliases
-- that same constant) and CRATE.caps.maxPerWeek for the crate kind — so the
-- gate and the counters can never disagree about the ceiling. The deferral
-- carries NO side effect upstream: no counter increment (it happens only
-- inside the §8.5 steps 3+4 grant transaction) and no ledger append (§8.5
-- step 4 appends only on real grants — the ReceiptLedger two-primitive
-- contract is untouched).
-- Adding a weekly-capped product kind means adding its branch here AND in
-- grantProduct's counter increments: the compiler's closed-union check
-- forces the grantProduct side; this side is the reviewer's. Adding a SECOND
-- def of an already-capped kind must alias the same kind constant
-- (BOOSTER_FINE_PRINT.maxPerWeek / CRATE.caps.maxPerWeek) in its caps — a
-- per-def maxPerWeek is NOT read here (kind-level constants are the single
-- ceiling; this matches every enforcement point, see the cap sources above).
function MonetizationService.decideReceiptAction(
	catalogDef: ProductCatalog.ProductDef?,
	weeklyUseCount: number
): "deferCap" | "deferUnknown" | "grant"
	if catalogDef == nil then
		return "deferUnknown"
	end
	local cap: number? = nil
	local kind = catalogDef.grant.kind
	if kind == "booster" then
		cap = ProductCatalog.BOOSTER_FINE_PRINT.maxPerWeek
	elseif kind == "crate" then
		cap = ProductCatalog.CRATE.caps.maxPerWeek
	end
	if cap ~= nil and cap > 0 and weeklyUseCount >= cap then
		return "deferCap"
	end
	return "grant"
end

local function processReceipt(receiptInfo: ReceiptInfo): Enum.ProductPurchaseDecision
	-- Structurally-broken receipt: cannot be safely granted NOR safely
	-- cleared — NotProcessedYet + warn (Roblox retries; this should never
	-- happen from Roblox itself, so the warn is the ops signal).
	if
		type(receiptInfo) ~= "table"
		or type(receiptInfo.ReceiptId) ~= "string"
		or type(receiptInfo.PlayerId) ~= "number"
		or type(receiptInfo.ProductId) ~= "number"
	then
		warn("[MonetizationService] malformed receipt payload — returned NotProcessedYet")
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local player = Players:GetPlayerByUserId(receiptInfo.PlayerId)
	if player == nil then
		-- TRANSIENT: the owner has left / not spawned; Roblox retries the
		-- receipt on their next join (a paid receipt is never dropped, §14).
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local profile = getV3Profile(player)
	if profile == nil then
		-- TRANSIENT: the profile is still loading (EconomyService's
		-- void-on-unloaded rule is for REMOTES; a paid receipt MUST retry,
		-- not void — §8.5 step 6).
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	-- Phase 1 PC2 (C1 fix #4 adoption, money paths): while the session's lock
	-- is lost and unreclaimed, ProfileService.isWriteSuspended is true — every
	-- write is suspended, the durability gate below could never confirm, and
	-- reclaim would adopt the OTHER server's stored state over this session's
	-- tables (ProfileService's C-4 in-place merge). Granting now would build
	-- an in-memory grant (ledger entry, weekly counter, crate roll) that
	-- cannot persist; failing early returns NotProcessedYet so Roblox retries
	-- after the reclaim converges — the ledger has not recorded, so the retry
	-- re-grants cleanly (§8.5 step 6's transient posture). Placed before ANY
	-- decision, including the unregistered-product clear below, so a suspended
	-- session acks nothing it cannot persist — and ahead of ensureV3Shape's
	-- in-memory repair writes too, so a suspended session mutates nothing.
	if ProfileService.isWriteSuspended(player) then
		if warnedSuspendedByUser[player.UserId] ~= true then
			warnedSuspendedByUser[player.UserId] = true
			warn(
				"[MonetizationService] receipt "
					.. receiptInfo.ReceiptId
					.. " arrived while writes are suspended — NotProcessedYet until the lock is reclaimed"
			)
		end
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	ensureV3Shape(profile)

	-- §8.5 step 2, col 2: idempotency — a ReceiptId already in the ledger
	-- was granted on a previous pass; re-return PurchaseGranted with NO
	-- grant, NO telemetry, NO sync (§14: the ledger is the compensation).
	-- C1 audit fix #1 (6a): the memory entry proves the grant was MADE, not
	-- that it SURVIVED a save — re-attempt the durable save and confirm only
	-- once it succeeds (a crash between grant and save re-delivers the
	-- receipt; acking on the memory entry alone would clear it unsaved).
	-- F1 extraction #10: the scan itself is Shared/ReceiptLedger.contains —
	-- the same linear exact-equality compare over the ledger, oldest first.
	-- R-3 ORDER PIN: this scan runs FIRST — before product resolution and
	-- the cap gate below — so a re-delivered receipt for a grant ALREADY
	-- MADE acks on the ledger alone (the grant that pushed a weekly counter
	-- TO the cap must not make its own retry read as cap-deferred).
	if ReceiptLedger.contains(profile.receiptLedger, receiptInfo.ReceiptId) then
		if ProfileService.forceSave(player) then
			return Enum.ProductPurchaseDecision.PurchaseGranted
		end
		warn(
			"[MonetizationService] ledger retry save failed for receipt "
				.. receiptInfo.ReceiptId
				.. " — NotProcessedYet until durable"
		)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	-- Weekly caps reconcile BEFORE any counter work (§8.3.2: the Friday
	-- 00:00 UTC events clock — cheap and idempotent) — and before the R-3
	-- cap gate below, so a Friday rollover re-opens the gate before the
	-- decision reads the counters.
	MonetizationService.reconcileWeeklyCapsInProfile(profile, os.time())

	-- §8.5 step 2, col 1 + the R-3 decision core (decideReceiptAction above):
	-- productId ∈ catalog (via the numeric registration map) → def, then the
	-- pure grant/defer decision. An unregistered id cannot be fulfilled — and
	-- nothing was legitimately sold through the sanctioned surfaces (the shop
	-- prompts from this same map) — but the receipt may be a CHARGED one
	-- Roblox keeps re-delivering, so it is DEFERRED (NotProcessedYet), never
	-- cleared: the pre-R-3 warn-and-clear returned PurchaseGranted with
	-- nothing granted — charged money dropped with no retry path (issue #5).
	-- The rate-limited warn is the ops signal; if this fires in production a
	-- dashboard product exists without a PRODUCT_ID_MAP row — the M5
	-- registration checklist (PRODUCT_ID_MAP above) is the fix. NO ledger
	-- append, NO counter increment on either deferral: §8.5 step 4 appends
	-- ONLY on real grants (the ReceiptLedger two-primitive contract is
	-- untouched), and the weekly counter increments only inside the grant
	-- transaction below.
	local catalogId = PRODUCT_ID_MAP[receiptInfo.ProductId]
	local def: ProductCatalog.ProductDef? = nil
	if catalogId ~= nil then
		def = ProductCatalog.getProduct(catalogId)
	end
	-- The weekly counter this product's cap gates against — the SAME counters
	-- grantProduct increments (booster → boostersThisWeek, crate →
	-- cratesThisWeek); every other kind has no weekly cap here and passes 0.
	local weeklyUseCount = 0
	if def ~= nil then
		if def.grant.kind == "booster" then
			weeklyUseCount = profile.boostersThisWeek
		elseif def.grant.kind == "crate" then
			weeklyUseCount = profile.cratesThisWeek
		end
	end
	local action = MonetizationService.decideReceiptAction(def, weeklyUseCount)
	if action ~= "grant" then
		if action == "deferUnknown" then
			if warnedUnknownProductIds[receiptInfo.ProductId] ~= true then
				warnedUnknownProductIds[receiptInfo.ProductId] = true
				if catalogId == nil then
					warn(
						"[MonetizationService] receipt for unregistered productId "
							.. tostring(receiptInfo.ProductId)
							.. " — DEFERRED (NotProcessedYet), not cleared (R-3: charged money is never"
							.. " stranded) — add it to PRODUCT_ID_MAP (M5 registration checklist)"
					)
				else
					-- Map/catalog drift: PRODUCT_INDEX is built from the same
					-- tables the map's values name, so this is unreachable —
					-- guarded anyway.
					warn(
						"[MonetizationService] PRODUCT_ID_MAP names unknown catalog id "
							.. tostring(catalogId)
							.. " — receipt DEFERRED (NotProcessedYet), not cleared (R-3)"
					)
				end
			end
		else
			-- Issue #6: the weekly counter is at/over the cap — NO grant, NO
			-- counter increment, NO ledger append. The Friday 00:00 UTC
			-- reconcile resets the counter, Roblox re-delivers the receipt,
			-- and the grant transaction below then runs: the cap ceiling
			-- holds server-side and the money defers rather than strands.
			warn(
				"[MonetizationService] receipt for "
					.. tostring(catalogId)
					.. " deferred — weekly cap reached ("
					.. tostring(weeklyUseCount)
					.. " this week): NotProcessedYet until the Friday reconcile (R-3)"
			)
		end
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local grantedDef = def :: ProductCatalog.ProductDef

	-- §8.5 steps 3+4+7 as one transaction: the grant is pure table writes
	-- (no yields) and the ledger append makes the receipt idempotent IN
	-- MEMORY — a retry can never double-grant. The receipt is only CONFIRMED
	-- after step 6's durable save below: PurchaseGranted returns once
	-- forceSave confirms the DataStore write (C1 audit fix #1). Telemetry and
	-- the sync still fire exactly once from the in-memory grant, here, so a
	-- NotProcessedYet save-retry cannot re-fire or drop them (the idempotent
	-- retry path above never re-fires telemetry).
	local ok, grantErr = pcall(grantProduct, player, profile, grantedDef)
	if not ok then
		-- Unexpected grant error: TRANSIENT by policy — Roblox retries; the
		-- ledger has not recorded, so the retry re-grants cleanly.
		warn(
			"[MonetizationService] grant failed for "
				.. tostring(catalogId)
				.. " (receipt "
				.. receiptInfo.ReceiptId
				.. "): "
				.. tostring(grantErr)
		)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	appendReceipt(profile, receiptInfo.ReceiptId)
	Telemetry.push(
		Telemetry.newPurchaseCompleted(player.UserId, grantedDef.id, grantedDef.priceRobux, grantedDef.productType)
	)
	pcall(function()
		ProfileService.fireSync(player) -- state change without a doubloon change: sync only
	end)
	-- Step 6: durability gate. The save rides the per-session queue (serialized
	-- behind claim/heartbeat/autosave/release); a false return means the write
	-- did NOT confirm — NotProcessedYet so Roblox retries, converging through
	-- the idempotency scan above (which re-attempts the save before acking).
	if not ProfileService.forceSave(player) then
		warn(
			"[MonetizationService] durable save failed for receipt "
				.. receiptInfo.ReceiptId
				.. " — NotProcessedYet for retry (grant held in memory)"
		)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

MarketplaceService.ProcessReceipt = function(receiptInfo)
	return processReceipt(receiptInfo)
end

--------------------------------------------------------------------------------
-- Public API — cosmetics (§8.1 / §12.5 EquipCosmetic)
--------------------------------------------------------------------------------

-- §12.5 validation pattern, exposed for the integrator's tests and for a
-- UI-side pre-check: typeof checks → slot in the closed enum → profile
-- loaded → itemId ∈ ownedCosmetics → the item's catalog slot matches the
-- requested slot. Fail reasons are internal strings; remote callers fail
-- silent (PROTOCOL §5.1 — malformed payloads never reach profile state).
function MonetizationService.validateEquipCosmetic(player: Player, itemId: unknown, slot: unknown): (boolean, string?)
	if type(itemId) ~= "string" then
		return false, "invalid"
	end
	if type(slot) ~= "string" or COSMETIC_SLOTS[slot] ~= true then
		return false, "invalid" -- §12.5: slot in the closed enum
	end
	local profile = getV3Profile(player)
	if profile == nil then
		return false, "notLoaded" -- void, not rejected (EconomyService header rule)
	end
	ensureV3Shape(profile)
	if not isCosmeticOwned(profile, itemId) then
		return false, "notOwned" -- §12.5: itemId ∈ ownedCosmetics
	end
	local catalogSlot = COSMETIC_SLOT_BY_ITEM[itemId]
	if catalogSlot ~= nil and catalogSlot ~= slot then
		return false, "slotMismatch" -- an item equips in ITS catalog slot
	end
	return true, "ok"
end

-- The EquipCosmetic remote bridge (§12.5). Applies the validated equip:
-- equippedCosmetics is an ARRAY of {slot, itemId} with one entry per slot —
-- replace-in-place. M3's upgrades.figurehead is NEVER touched (§12.4 "never
-- touched" column): the doubloon figurehead track and the Robux cosmetic
-- figurehead coexist via this separate array; how both render on one boat
-- model is the integrator's render decision (ProductCatalog CosmeticItem
-- NOTE). Fires CosmeticEquipped (§8.6) + one ProfileSync.
function MonetizationService.equipCosmetic(player: Player, itemId: unknown, slot: unknown): boolean
	local ok = MonetizationService.validateEquipCosmetic(player, itemId, slot)
	if not ok then
		return false
	end
	local profile = getV3Profile(player) :: ProfileData.Profile
	local slotValue = slot :: string
	for index = #profile.equippedCosmetics, 1, -1 do
		local equipped = profile.equippedCosmetics[index]
		if type(equipped) == "table" and equipped.slot == slotValue then
			table.remove(profile.equippedCosmetics, index)
		end
	end
	table.insert(
		profile.equippedCosmetics,
		{ slot = slotValue, itemId = itemId :: string } :: ProfileData.EquippedCosmetic
	)
	Telemetry.push(Telemetry.newCosmeticEquipped(player.UserId, itemId :: string, slotValue :: Types.CosmeticSlot))
	ProfileService.fireSync(player)
	return true
end

--------------------------------------------------------------------------------
-- Public API — Style Voucher redemption (§9.2)
--------------------------------------------------------------------------------

-- Redeem ONE Style Voucher for an un-owned cosmetic of the voucher bound's
-- rarity or lower (§9.2 "redeemable for any one un-owned cosmetic of that
-- duplicate's rarity or lower from the M5 catalog"). With §12.4's bare-count
-- storage the bound is VOUCHER_REDEMPTION_BOUND for every voucher (flagged
-- decision above). Fail-silent on every violation; no telemetry event exists
-- for redemption in §12.3's catalog (adding one is the catalog owner's call —
-- flagged). The cosmetic granted here is DOUBLOON-FREE and STAT-FREE (§9.2:
-- vouchers "carry no doubloon, booster, or stat value of any kind").
function MonetizationService.redeemStyleVoucher(player: Player, itemId: unknown): boolean
	if type(itemId) ~= "string" then
		return false
	end
	local profile = getV3Profile(player)
	if profile == nil then
		return false -- void while loading
	end
	ensureV3Shape(profile)
	if profile.styleVouchers <= 0 then
		return false
	end
	if COSMETIC_SLOT_BY_ITEM[itemId] == nil then
		return false -- not an M5 catalog cosmetic
	end
	if isCosmeticOwned(profile, itemId) then
		return false -- §9.2: un-owned targets only
	end
	local rarity = COSMETIC_RARITY_BY_ITEM[itemId]
	if rarity == nil then
		return false -- no §9.2 rarity (crewSkin/nameplate/avatarTitle) — flagged
	end
	if (RARITY_RANK[rarity] :: number) > (RARITY_RANK[VOUCHER_REDEMPTION_BOUND] :: number) then
		return false -- above the redemption bound (see VOUCHER_REDEMPTION_BOUND)
	end
	profile.styleVouchers -= 1
	table.insert(profile.ownedCosmetics, { itemId = itemId, acquiredAt = os.time() } :: ProfileData.OwnedCosmetic)
	ProfileService.fireSync(player)
	return true
end

--------------------------------------------------------------------------------
-- Public API — VIP (§10)
--------------------------------------------------------------------------------

-- Cosmetic storage slots (the §12.4 flagged gap on the extraStorageSlots
-- product, resolved by derivation): the §8.2 base plus the shared one-shot
-- perk marker (the standalone SKU and VIP's bundled +2 land on the SAME
-- marker, §10.1). Consumers (wardrobe UI, integrator) read this instead of
-- inventing their own count.
function MonetizationService.getCosmeticStorageSlots(profile: ProfileData.Profile): number
	local slots = BASE_STORAGE_SLOTS
	if profile.questFlags[perkFlagKey("extraStorage")] == true then
		slots += STORAGE_SLOT_DELTA
	end
	return slots
end

-- The SetCrewBanner remote bridge (§12.5): typeof string → VIP-only
-- (profile.vip) → ≤24 chars BEFORE filtering (§10.3.2, utf8-length so
-- multibyte input cannot under-count) → TextService:FilterStringAsync
-- SERVER-side → the broadcast-filter variant (§10.3.1: crew banners are
-- broadcast-visible to the crew). Returns the FILTERED artifact — the stored
-- artifact is the filtered result, never the raw input — or nil on any
-- violation/filter failure (fail closed).
--
-- FLAGGED for the spec owner: §12.4's locked field list has NO banner-text
-- field, so the filtered artifact cannot PERSIST — it is returned here for
-- the integrator's session-scoped render, and durable banner storage needs
-- the same schema decision as the deferred nameplate text (ProductCatalog
-- boatNameplate NOTE). Nothing on the profile changes, so no ProfileSync
-- fires from this path.
function MonetizationService.setCrewBanner(player: Player, text: unknown): string?
	if type(text) ~= "string" then
		return nil
	end
	local profile = getV3Profile(player)
	if profile == nil then
		return nil
	end
	if profile.vip ~= true then
		return nil -- §10.1/§12.5: VIP-only (fails closed on a corrupt flag)
	end
	local charLen = utf8.len(text)
	if charLen == nil or charLen == 0 or charLen > BANNER_TEXT_CAP_CHARS then
		return nil -- §10.3.2: cap BEFORE filtering; invalid UTF-8 rejects
	end
	local okFiltered, filtered = pcall(function(): string
		local result = TextService:FilterStringAsync(text, player.UserId, Enum.TextFilterContext.PublicChat)
		return result:GetNonChatStringForBroadcastAsync()
	end)
	if not okFiltered or type(filtered) ~= "string" or #filtered == 0 then
		-- Fully-filtered text (empty artifact) or a filter service failure:
		-- reject — fail closed, never store/render raw input (§10.3.1).
		warn("[MonetizationService] crew-banner filter failed or produced empty text — banner rejected")
		return nil
	end
	Telemetry.push(Telemetry.newVipPerkUsed(player.UserId, "banner" :: Types.VipPerk))
	return filtered
end

--------------------------------------------------------------------------------
-- Public API — crate surfacing + §12.5 RollCrate validation pattern
--------------------------------------------------------------------------------

-- §12.5 RollCrate col 1: "crateId known". The crate id is the one frozen
-- ProductCatalog.CRATE id.
function MonetizationService.validateCrateId(crateId: unknown): boolean
	return type(crateId) == "string" and crateId == ProductCatalog.CRATE.id
end

-- The full §12.5 RollCrate gate for a fresh-roll INITIATION wiring:
-- crateId known → crate surfaced (§17 Q2 config flag) → cratesThisWeek < cap
-- after the weekly reconcile (§9.2). NOT used by the surfacing handler (see
-- the REMOTES block for why the "< 3" gate must not refuse to surface the
-- 3rd crate's own paid result).
function MonetizationService.validateRollCrateRequest(player: Player, crateId: unknown): boolean
	if not MonetizationService.validateCrateId(crateId) then
		return false
	end
	local profile = getV3Profile(player)
	if profile == nil then
		return false
	end
	ensureV3Shape(profile)
	if ProductCatalog.CRATE.surfacedAtLaunch ~= true then
		return false -- §17 Q2 locked default: machinery built, surface OFF
	end
	MonetizationService.reconcileWeeklyCapsInProfile(profile, os.time())
	local crateCap = ProductCatalog.CRATE.caps.maxPerWeek
	if crateCap ~= nil and profile.cratesThisWeek >= crateCap then
		return false -- §12.5 / §9.2: cratesThisWeek < 3
	end
	return true
end

-- The booster analogue of validateRollCrateRequest (§8.2/§8.3.2/§8.3.5 — the
-- same §12.5 gate pattern): catalog id known → product IS the booster →
-- profile loaded → boostersThisWeek < maxPerWeek after the weekly reconcile.
-- This is the SERVER-CONTROLLED gate for any booster purchase-initiation
-- wiring (validateRollCrateRequest's role for the crate): the sanctioned
-- path can never breach the 3/week child-safety spend ceiling through it —
-- the shop UI's own prompt gate (ShopController's booster row) renders from
-- the same synced counter. Like the crate gate it is exported for that
-- wiring and for tests; ProcessReceipt now DEFERS out-of-band receipts at/
-- over the cap (CAPS AND PAID RECEIPTS above, R-3), so grantProduct's
-- past-cap warn stays only as a corrupt-counter backstop.
function MonetizationService.validateBoosterPurchase(player: Player, catalogId: unknown): boolean
	if type(catalogId) ~= "string" then
		return false
	end
	local def = ProductCatalog.getProduct(catalogId)
	if def == nil or def.productType ~= "booster" then
		return false
	end
	local profile = getV3Profile(player)
	if profile == nil then
		return false
	end
	ensureV3Shape(profile)
	MonetizationService.reconcileWeeklyCapsInProfile(profile, os.time())
	local boosterCap = ProductCatalog.BOOSTER_FINE_PRINT.maxPerWeek
	if profile.boostersThisWeek >= boosterCap then
		return false -- §8.2/§8.3.5: boostersThisWeek < maxPerWeek
	end
	return true
end

-- Pop the last receipt-driven roll result for this player (one-shot — a
-- result surfaces once). Nil when the player has no un-surfaced roll. The
-- paid grant is already on the profile; this is UI surfacing only.
function MonetizationService.takeLastCrateResult(player: Player): CrateRollResult?
	local result = lastCrateResultByUser[player.UserId]
	lastCrateResultByUser[player.UserId] = nil
	return result
end

--------------------------------------------------------------------------------
-- Public API — weekly caps + numeric-id seam
--------------------------------------------------------------------------------

-- Reconcile the booster/crate weekly counters against the Friday 00:00 UTC
-- events clock (§8.3.2) and sync the client if the week rolled over. The
-- integrator may call this on join so the shop UI's counter view is fresh
-- even before any purchase; the receipt path reconciles regardless.
function MonetizationService.reconcileWeeklyCaps(player: Player): boolean
	local profile = getV3Profile(player)
	if profile == nil then
		return false
	end
	ensureV3Shape(profile)
	local marker = MonetizationService.weekCapMarker(os.time())
	local changed = profile.questFlags[marker] ~= true
	MonetizationService.reconcileWeeklyCapsInProfile(profile, os.time())
	if changed then
		ProfileService.fireSync(player)
	end
	return changed
end

MonetizationService.PRODUCT_ID_MAP = PRODUCT_ID_MAP

-- The §8.5 step 2 seam, both directions: receipts arrive numeric
-- (getCatalogIdForProductId); the M5 shop UI prompts numeric
-- (getProductIdForCatalog) so the UI and this map cannot disagree.
function MonetizationService.getCatalogIdForProductId(productId: number): string?
	return PRODUCT_ID_MAP[productId]
end

-- Join-time reconcile (§8.3.2): a player rejoining in a fresh week must see
-- reset counters before any purchase surface reads them. The receipt and
-- crate paths reconcile regardless; this covers the "no purchase yet" case
-- (the M5 sweep's deadlocked-crate-player finding).
local function reconcileWhenLoaded(player: Player)
	task.spawn(function()
		local deadline = os.clock() + 30
		while not ProfileService.isLoaded(player) and os.clock() < deadline do
			if player.Parent == nil then
				return
			end
			task.wait(0.5)
		end
		if player.Parent ~= nil and ProfileService.isLoaded(player) then
			MonetizationService.reconcileWeeklyCaps(player)
		end
	end)
end

for _, player in Players:GetPlayers() do
	reconcileWhenLoaded(player)
end
Players.PlayerAdded:Connect(reconcileWhenLoaded)

local PRODUCT_ID_REVERSE: { [string]: number } = {}
for numericId, catalogId in PRODUCT_ID_MAP do
	PRODUCT_ID_REVERSE[catalogId] = numericId
end
table.freeze(PRODUCT_ID_MAP)

function MonetizationService.getProductIdForCatalog(catalogId: string): number?
	return PRODUCT_ID_REVERSE[catalogId]
end

--------------------------------------------------------------------------------
-- Boot
--------------------------------------------------------------------------------

print(
	"[MonetizationService] online: ProcessReceipt bound (idempotency ledger, cap "
		.. tostring(ProductCatalog.RECEIPT_LEDGER_CAP)
		.. "), "
		.. tostring(#ProductCatalog.PRODUCTS)
		.. " products + crate machinery (surfacedAtLaunch="
		.. tostring(ProductCatalog.CRATE.surfacedAtLaunch)
		.. "), weekly caps on the Friday 00:00 UTC events clock, zero DoubloonDelta call sites"
)

table.freeze(MonetizationService)
return MonetizationService
