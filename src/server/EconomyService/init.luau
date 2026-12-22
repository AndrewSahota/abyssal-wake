--!strict
-- EconomyService — the M3 purchase economy (SPEC-M3 §4 tracks, §5.2 chart
-- flow, §11.2 validation matrix, §11.3 spend sources, §14 telemetry).
--
-- Owns, server-authoritatively (§11.1): the Upgrade Shop / Cartographer /
-- Crew Quarters purchase paths and the four-track SHOP_CATALOG ladder:
--   PurchaseUpgrade(upgradeId) — Tracks A/B/C/D ladders + figurehead variants
--                                (§4.1-§4.4); DoubloonDelta source "purchase"
--   PurchaseChart(chartId)     — CHART_CATALOG gate charts (§5.1/§5.2);
--                                consumes the OQ-7 key item server-side
--   HireCrewDay()              — per-UTC-day roster hire (§4.4, OQ-2);
--                                DoubloonDelta source "wage"
--
-- M3 §4.4 ownership note: this service is the single owner of the crew hire
-- economy — it supersedes M2's CrewMaster hire with grandfathering
-- (crewLevel ≥ 1 keeps level 1's meaning, OQ-14). CrewService's patcher
-- spawn/repair behavior is REUSED, not reimplemented: HireCrewDay pays the
-- DAY_WAGES total, then calls the integrator-exposed CrewService seam
-- (spawnHiredCrew — see the wage commit below for the exact signature).
--
-- Covenant (PROTOCOL §5.1, CONTRACT §3.7): on every commit ProfileSync fires
-- STRICTLY before DoubloonDelta; the delta's amount is the NEW total, never
-- a delta (§11.3 rule 1); sources come from ProfileData.DOUBLOON_SOURCES —
-- no raw source strings scattered (§11.3 rule 4).
--
-- Validation (§11.2 columns, all fail-silent, no throw — §5.1): every remote
-- payload is type-checked, catalog-checked, ordering/ownership-checked,
-- balance- and proximity-checked (player root ≤ 20 studs of the owning stand;
-- a missing stand or character fails CLOSED). Every matrix violation fires
-- PurchaseRejected from the closed §14.2 enums via Shared/Telemetry, and one
-- purchase per player is in flight at a time (§11.2; the commit paths are
-- synchronous, so the guard is belt to the no-yield suspenders). A request
-- arriving while the profile is not loaded yet is VOID, not rejected: it
-- fires nothing — there is no "not loaded" reason in the §14.2 enum, and the
-- TradeService (:213) / CrewService (:480) precedent is a silent return. The
-- same void posture covers the suspension guard: while the session lock is
-- lost and unreclaimed (isWriteSuspendedForCommit — a commit could not
-- persist), every commit path returns silently BEFORE any validation, for
-- the same enum-less reason (no §14.2 reject reason fits a suspended write).
--
-- Telemetry: UpgradePurchased (§14.1), MapChartPurchased / WagePaid /
-- PurchaseRejected (§14.2) — Shared/Telemetry builders pushed to the
-- flush-stub queue; M3 does not build the transport (§14 preamble).
--
-- Remotes are created ONLY by main.server.lua (CONTRACT §4; the integrator
-- appends the three §11.2 names to REMOTE_NAMES); this module WaitForChild's
-- them. The stand PARTS are built + tagged by the World builder (IslandService
-- buildM3Stand: "NO prompt is created here") — this module binds the stand
-- prompts and documents the dockTier read path for BoatService below.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
-- The closed §14.2 enums (PurchaseRemote / PurchaseRejectReason) and the
-- UpgradeId union live in Telemetry's Types sibling; requiring it directly is
-- the same relationship Telemetry/init.luau itself uses (script.Types).
local Types = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"):WaitForChild("Types"))
-- script.Parent is the Server folder (Rojo maps src/server/<Name>/init.luau to
-- a ModuleScript inside ServerScriptService.Server), so the services below are
-- SIBLINGS: script.Parent, not script.Parent.Parent (TradeService :25-28).
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))
local IslandService = require(script.Parent:WaitForChild("IslandService"))
local CrewService = require(script.Parent:WaitForChild("CrewService"))
-- §11.1 stat seam: applyStats re-applies the buyer's upgrades to their live
-- boat after each commit (no cycle — BoatService's sibling requires are
-- ProfileService/IslandService only, neither requires this module).
local BoatService = require(script.Parent:WaitForChild("BoatService"))

--------------------------------------------------------------------------------
-- Tunables (feel/config knobs for the playtest)
--------------------------------------------------------------------------------

-- §11.2 proximity gate (all three remotes): player root ≤ 20 studs of the
-- owning stand. TUNE HERE AT PLAYTEST.
local PURCHASE_RANGE_STUDS = 20

-- §4 / §13.4 stand tags — built + tagged by the World builder (IslandService
-- :105/:109/:138). One shop stand sells Tracks A/B/C; the crew track is sold
-- at the Crew Quarters (§4: "crew track sold at the Crew Quarters").
local SHOP_STAND_TAG = "ShopStand"
local CARTOGRAPHER_STAND_TAG = "CartographerStand"
local CREW_QUARTERS_TAG = "CrewQuarters"

-- Stand prompt feel (the affordance the client's ShopController opens panels
-- from). Instant hold: opening a panel spends nothing — the CrewMaster's 1 s
-- hold guarded a SPEND (CrewService :98), these prompts do not spend.
-- TUNE HERE AT PLAYTEST.
local STAND_PROMPT_HOLD = 0
local STAND_PROMPT_MAX_DISTANCE = 12 -- studs; TradeService's prompt/remote split (:42-48)

-- How long (s) to warn once about a missing tagged stand before giving up
-- waiting (the wait itself continues — TradeService :52 pattern).
local STAND_WAIT_TIMEOUT = 10

--------------------------------------------------------------------------------
-- Remotes (WaitForChild-only access; created by main.server.lua at boot)
--------------------------------------------------------------------------------

local remotesFolder: Instance? = nil
local remoteCache: { [string]: RemoteEvent } = {}

local function getRemote(name: string): RemoteEvent
	local cached = remoteCache[name]
	if cached == nil then
		if remotesFolder == nil then
			remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
		end
		cached = remotesFolder:WaitForChild(name) :: RemoteEvent
		remoteCache[name] = cached
	end
	return cached
end

--------------------------------------------------------------------------------
-- Catalogs — consumed VERBATIM, never invented (§2.5/§3.2 policy).
--------------------------------------------------------------------------------

-- The catalog is a string-keyed map at runtime, but ProfileData leaves
-- SHOP_CATALOG unannotated (a sealed table of nine known keys), so indexing
-- it with an arbitrary upgradeId string fails strict type checking. Cast once
-- to the runtime map shape; the cast is sound (every entry matches the
-- ShopEntry shape) — same precedent as TradeService's TREASURE_CATALOG cast
-- (:80-84). CHART_CATALOG / FIGUREHEAD_IDS / DOUBLOON_SOURCES are annotated
-- { [string]: T } upstream and index directly.
type ShopEntry = {
	track: ProfileData.ShopTrack,
	tiers: { ProfileData.ShopTier }?,
	variants: { ProfileData.FigureheadVariant }?,
}
local SHOP_CATALOG = ProfileData.SHOP_CATALOG :: { [string]: ShopEntry }

-- §11.3 rule 4: spend sources referenced from the canonical union, never raw
-- strings. EconomyService owns "purchase" and "wage" (§11.3 owner column).
local SOURCE_PURCHASE: string = ProfileData.DOUBLOON_SOURCES.purchase.id
local SOURCE_WAGE: string = ProfileData.DOUBLOON_SOURCES.wage.id

-- §14.1 "catalog union, not a rename": "figurehead" is a SHOP_CATALOG key
-- (SHOP_CATALOG.figurehead) whose purchase §14.1 attributes to
-- UpgradePurchased, but the foundation's UpgradeId union (Telemetry/Types
-- :47-55) carries only the eight ladder ids. The cast is pinned here and
-- flagged in the build report for the catalog owner — one union member, no
-- payload change.
local FIGUREHEAD_UPGRADE_ID: Types.UpgradeId = "figurehead" :: any

-- The §14.2 PurchaseRejected `remote` closed enum values this service emits.
local REMOTE_PURCHASE_UPGRADE: Types.PurchaseRemote = "PurchaseUpgrade"
local REMOTE_PURCHASE_CHART: Types.PurchaseRemote = "PurchaseChart"
local REMOTE_HIRE_CREW_DAY: Types.PurchaseRemote = "HireCrewDay"

-- The SHOP_CATALOG ladder ids that map 1:1 onto upgrades.* numeric tiers
-- (§4.1-§4.4). The figurehead track is variant-based, not a ladder — its id
-- ("figurehead") is deliberately NOT here.
local LADDER_IDS: { [string]: true } = {
	boatTier = true,
	sailsTier = true,
	cannonTier = true,
	ramTier = true,
	dockTier = true,
	museumWing = true,
	crewQuarters = true,
	crewLevel = true,
}

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

-- §11.2 "one purchase in flight per player": UserId-keyed (no Player
-- references held — IslandService pattern), set for the duration of one
-- guarded handler. The commit paths never yield between the last validation
-- and the mutation, so the window is the handler body itself.
local purchaseInFlight: { [number]: boolean } = {}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

-- The ladder row granting `tier`, or nil. Catalog iteration order is never
-- relied on (ProfileData's sealed literal happens to be ascending, but
-- sailsTier proves tier N can sit at array position N+1) — scan for the row.
local function findTierRow(entry: ShopEntry, tier: number): ProfileData.ShopTier?
	local rows = entry.tiers
	if rows == nil then
		return nil
	end
	for _, row in rows do
		if row.tier == tier then
			return row
		end
	end
	return nil
end

-- The figurehead variant with `variantId`, or nil (§4.1 variants — a
-- cosmetic SET, not a ladder). "none" is a variant (cost 0, implicitly
-- owned, never stored in figureheadsOwned — §2.2).
local function findFigureheadVariant(variantId: string): ProfileData.FigureheadVariant?
	local variants = SHOP_CATALOG.figurehead.variants
	if variants == nil then
		return nil
	end
	for _, variant in variants do
		if variant.id == variantId then
			return variant
		end
	end
	return nil
end

-- The stand a track is sold at (§4: one shop stand sells Tracks A/B/C; the
-- crew track is sold at the Crew Quarters).
local function standTagForTrack(track: ProfileData.ShopTrack): string
	if track == "crew" then
		return CREW_QUARTERS_TAG
	end
	return SHOP_STAND_TAG
end

-- First tagged BasePart, or nil. Shared by the range gates AND the prompt
-- binding below; the tagged set is tiny (one stand per tag), so a linear
-- scan per request is fine (TradeService :118-129 precedent).
local function findTaggedStand(tag: string): BasePart?
	for _, inst in CollectionService:GetTagged(tag) do
		if inst:IsA("BasePart") then
			return inst
		end
	end
	return nil
end

-- Server-side range re-check (PROTOCOL §5.1): remote payloads are
-- client-initiated and the engine does not server-validate distance
-- (CrewService :214-225 pattern). FAILS CLOSED — no tagged stand yet, or no
-- live character root, counts as out of range.
local function isPlayerNearStand(player: Player, stand: BasePart?): boolean
	if stand == nil then
		return false -- stand not built/tagged yet: nowhere to buy at
	end
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root == nil or not root:IsA("BasePart") then
		return false -- no live character = out of range
	end
	return (root.Position - stand.Position).Magnitude <= PURCHASE_RANGE_STUDS
end

-- UTC day number — the same convention as lastActiveDay (ProfileData §9.1;
-- ProfileService updateStreak's math.floor(os.time() / 86400)). OQ-2: wages
-- are per-UTC-day.
local function utcDay(): number
	return math.floor(os.time() / 86400)
end

-- Held count across ALL inventory stacks of one itemId (sanitize permits
-- multiple entries of the same item; IslandService's mergeTreasure keeps the
-- array shape, so counting must not assume one stack).
local function countHeld(profile: ProfileData.Profile, itemId: string): number
	local total = 0
	for _, stack in profile.treasureInventory do
		if stack.itemId == itemId then
			total += stack.count
		end
	end
	return total
end

-- OQ-7 (locked for this build): the chart key item is CONSUMED by the
-- purchase, server-side, from treasureInventory. Removes `count` units
-- across stacks; empties drop their entry so the array never carries
-- count-0 husks (CONTRACT §1 array shape preserved; mirrors TradeService's
-- entry removal :233). Precondition: countHeld(profile, itemId) >= count.
local function consumeKeyItem(profile: ProfileData.Profile, itemId: string, count: number)
	local remaining = count
	for index = #profile.treasureInventory, 1, -1 do
		local stack = profile.treasureInventory[index]
		if stack.itemId == itemId then
			if stack.count <= remaining then
				remaining -= stack.count
				table.remove(profile.treasureInventory, index)
			else
				stack.count -= remaining
				remaining = 0
			end
			if remaining == 0 then
				break
			end
		end
	end
end

-- §14.2 PurchaseRejected — the fail-silent rejection telemetry. Closed enums
-- only (payloads are ids/enums, no PII — M5 spec §3); cadence is TUNE AT
-- PLAYTEST per §14.2 if this proves noisy.
local function rejectPurchase(player: Player, remote: Types.PurchaseRemote, reason: Types.PurchaseRejectReason)
	Telemetry.push(Telemetry.newPurchaseRejected(player.UserId, remote, reason))
end

-- Phase 1 PC2 (C1 fix #4 adoption — money paths): true while the player's
-- session lock is lost and unreclaimed (ProfileService.isWriteSuspended).
-- Every write is suspended while true, and reclaim will merge the OTHER
-- server's stored state INTO this session's tables (ProfileService's C-4
-- in-place mergeInto) — a commit made here could not persist and its
-- in-memory mutation would be discarded by the reclaim's removal pass. The
-- §14.2 PurchaseRejectReason closed enum (Telemetry/Types) carries no reason
-- for a suspended write — its reasons are client-validation outcomes, and
-- extending it is a spec change — so every commit path FAILS SILENT on true,
-- the header's void-request posture (the "not loaded" silent return; the
-- TradeService :213 / CrewService :480 precedent for enum-less refusals).
-- FLAGGED for the spec owner: a dedicated §14.2 reason (e.g.
-- "writesSuspended") would make the refusal observable in telemetry.
local function isWriteSuspendedForCommit(player: Player): boolean
	return ProfileService.isWriteSuspended(player)
end

-- Shared commit for BOTH spend sources (TradeService commitSale :89-98,
-- spend direction). Mutations happen at the call site BEFORE this fires.
-- ORDER IS LOAD-BEARING: ProfileSync FIRST, DoubloonDelta SECOND (PROTOCOL
-- §5.1 covenant, CONTRACT §3.7 — HudController validates the spend click
-- against the latest ProfileSync total). amount = the NEW total (§11.3
-- rule 1).
local function commitSpend(player: Player, profile: ProfileData.Profile, source: string)
	ProfileService.fireSync(player)
	getRemote("DoubloonDelta"):FireClient(player, profile.doubloons, source)
end

-- §11.2 "one purchase in flight per player" + the fail-silent guarantee:
-- the guarded body runs inside pcall so an unexpected error can never leak
-- the in-flight flag or throw out of a remote callback (PROTOCOL §5.1). A
-- request while one is in flight is a duplicate submission; an internal
-- error reports "invalid" — both from the closed §14.2 enum.
local function runGuarded(remote: Types.PurchaseRemote, player: Player, body: () -> ())
	if purchaseInFlight[player.UserId] == true then
		rejectPurchase(player, remote, "duplicate")
		return
	end
	purchaseInFlight[player.UserId] = true
	local ok, err = pcall(body)
	purchaseInFlight[player.UserId] = false
	if not ok then
		warn("[EconomyService] " .. remote .. " handler error for " .. tostring(player.UserId) .. ": " .. tostring(err))
		rejectPurchase(player, remote, "invalid")
	end
end

--------------------------------------------------------------------------------
-- PurchaseUpgrade (§4 tracks + §11.2 row 1). Validation column order:
-- typeof string → id ∈ SHOP_CATALOG → next-tier-only ordering (or figurehead
-- owned-state) → balance ≥ cost → root ≤ 20 studs of the OWNING stand.
-- The owning stand comes from the catalog's track (§4), not from the client.
--------------------------------------------------------------------------------

local function commitPurchaseUpgrade(player: Player, upgradeId: unknown)
	-- Phase 1 PC2 (C1 fix #4 adoption): refuse while writes are suspended,
	-- BEFORE any validation telemetry fires (see isWriteSuspendedForCommit —
	-- fail silent; no §14.2 reject reason fits).
	if isWriteSuspendedForCommit(player) then
		return
	end
	-- §11.2 col 1: typeof string.
	if type(upgradeId) ~= "string" then
		rejectPurchase(player, REMOTE_PURCHASE_UPGRADE, "invalid")
		return
	end
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return -- profile not loaded yet: void request (see header)
	end

	local isLadder = LADDER_IDS[upgradeId] == true
	local variant = if isLadder then nil else findFigureheadVariant(upgradeId)
	-- §11.2 col 2: id ∈ SHOP_CATALOG (a ladder id, or a figurehead variant id
	-- living in SHOP_CATALOG.figurehead.variants — §4.1).
	if not isLadder and variant == nil then
		rejectPurchase(player, REMOTE_PURCHASE_UPGRADE, "invalid")
		return
	end

	if isLadder then
		-- Ladder path (§4.1-§4.4). The v2 upgrade keys are sanitized
		-- (ProfileService :287-318); the dynamic-key write is localized to
		-- this cast because Luau cannot prove a runtime string against the
		-- sealed Upgrades type — the id set above is closed.
		local upgrades = profile.upgrades :: any
		local current = upgrades[upgradeId]
		if type(current) ~= "number" then
			rejectPurchase(player, REMOTE_PURCHASE_UPGRADE, "invalid")
			return
		end
		local entry = SHOP_CATALOG[upgradeId]
		-- §11.2 col 3: next-tier-only ordering. There is no tier argument to
		-- spoof — the row is always current+1; a maxed ladder simply has no
		-- next row to grant.
		local nextRow = findTierRow(entry, current + 1)
		if nextRow == nil then
			rejectPurchase(player, REMOTE_PURCHASE_UPGRADE, "prereq")
			return
		end
		-- §11.2 col 4: balance ≥ cost.
		if profile.doubloons < nextRow.cost then
			rejectPurchase(player, REMOTE_PURCHASE_UPGRADE, "balance")
			return
		end
		-- §11.2 col 5: root ≤ 20 studs of the OWNING stand (track → §4 map).
		if not isPlayerNearStand(player, findTaggedStand(standTagForTrack(entry.track))) then
			rejectPurchase(player, REMOTE_PURCHASE_UPGRADE, "range")
			return
		end

		-- Commit. No yield between the last validation and here: a
		-- double-fire cannot double-spend.
		upgrades[upgradeId] = nextRow.tier
		profile.doubloons -= nextRow.cost
		commitSpend(player, profile, SOURCE_PURCHASE)
		-- upgradeId is a LADDER_IDS member: exactly the Types.UpgradeId union.
		Telemetry.push(
			Telemetry.newUpgradePurchased(
				player.UserId,
				upgradeId :: Types.UpgradeId,
				nextRow.tier,
				nextRow.cost,
				profile.doubloons
			)
		)
		-- §11.1 stat seam: the commit changed hull/sail/ram/crewQuarters stats —
		-- re-apply to the live boat now, not on next rejoin (idempotent).
		BoatService.applyStats(player)
		return
	end

	-- Figurehead path (§4.1): variants are a cosmetic set — buying grants
	-- ownership AND equips; re-equipping an owned one (or "none", implicitly
	-- owned) is free and only writes the equipped id (§4.1). Range gate
	-- covers every figurehead action (the variant lives at the shop stand).
	local variantId = variant :: ProfileData.FigureheadVariant
	local owned = variantId.id == "none" or profile.figureheadsOwned[variantId.id] == true
	if owned then
		-- Free re-equip: no money moves, so no balance check (§11.2's balance
		-- column governs purchases); range still applies.
		if profile.upgrades.figurehead == variantId.id then
			rejectPurchase(player, REMOTE_PURCHASE_UPGRADE, "duplicate")
			return
		end
		if not isPlayerNearStand(player, findTaggedStand(SHOP_STAND_TAG)) then
			rejectPurchase(player, REMOTE_PURCHASE_UPGRADE, "range")
			return
		end
		profile.upgrades.figurehead = variantId.id
		-- State change without a doubloon change: ProfileSync only — no
		-- DoubloonDelta (nothing to click), no purchase telemetry (§14.1's
		-- trigger is a successful purchase, and this is not one).
		ProfileService.fireSync(player)
		return
	end

	-- Not owned: a real purchase at the variant price.
	if profile.doubloons < variantId.cost then
		rejectPurchase(player, REMOTE_PURCHASE_UPGRADE, "balance")
		return
	end
	if not isPlayerNearStand(player, findTaggedStand(SHOP_STAND_TAG)) then
		rejectPurchase(player, REMOTE_PURCHASE_UPGRADE, "range")
		return
	end
	profile.figureheadsOwned[variantId.id] = true -- "none" never reaches here (§2.2: never stored)
	profile.upgrades.figurehead = variantId.id -- the purchase equips (§4.1)
	profile.doubloons -= variantId.cost
	commitSpend(player, profile, SOURCE_PURCHASE)
	Telemetry.push(
		Telemetry.newUpgradePurchased(player.UserId, FIGUREHEAD_UPGRADE_ID, 0, variantId.cost, profile.doubloons)
	)
	-- §11.1 stat seam: applyStats also rebuilds the cosmetic figurehead part
	-- (remove-then-add, idempotent per BoatService's §4.2 note).
	BoatService.applyStats(player)
end

--------------------------------------------------------------------------------
-- PurchaseChart (§5.1 gate ladder + §5.2 flow + §11.2 row 2). Validation
-- column order: typeof string → id ∈ CHART_CATALOG → ladder order (prior
-- chart owned) → key-item count server-read from treasureInventory →
-- balance → ≤ 20 studs of the CartographerStand.
--------------------------------------------------------------------------------

local function commitPurchaseChart(player: Player, chartId: unknown)
	-- Phase 1 PC2 (C1 fix #4 adoption): refuse while writes are suspended,
	-- BEFORE any validation telemetry fires (see isWriteSuspendedForCommit —
	-- fail silent; no §14.2 reject reason fits).
	if isWriteSuspendedForCommit(player) then
		return
	end
	-- §11.2 col 1: typeof string.
	if type(chartId) ~= "string" then
		rejectPurchase(player, REMOTE_PURCHASE_CHART, "invalid")
		return
	end
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return -- profile not loaded yet: void request (see header)
	end

	-- §11.2 col 2: id ∈ CHART_CATALOG.
	local def = ProfileData.CHART_CATALOG[chartId]
	if def == nil then
		rejectPurchase(player, REMOTE_PURCHASE_CHART, "invalid")
		return
	end

	-- Replay guard: an owned chart is a duplicate submission (before the
	-- ladder scan — ownership is the strongest fact).
	if profile.mapsOwned[chartId] == true then
		rejectPurchase(player, REMOTE_PURCHASE_CHART, "duplicate")
		return
	end

	-- §5.2 / §11.2 col 3: ladder order — every chart BEFORE this one in the
	-- strict gate order must be owned. CHART_LADDER fixes that order
	-- (ProfileData pins it so consumers never rely on table iteration order).
	for _, priorId in ProfileData.CHART_LADDER do
		if priorId == chartId then
			break -- reached this chart: every prior gate is satisfied
		end
		if profile.mapsOwned[priorId] ~= true then
			rejectPurchase(player, REMOTE_PURCHASE_CHART, "prereq")
			return
		end
	end

	-- §5.1 step 2 (Desert row): "purchasable ... once the player has
	-- completed at least 1 dig anywhere (soft onboarding gate so FTUE is
	-- untouched)". §11.2's column omits it — enforced here verbatim from
	-- §5.1, server-read from stats.digs, and flagged in the build report.
	if chartId == "desert_chart" and profile.stats.digs < 1 then
		rejectPurchase(player, REMOTE_PURCHASE_CHART, "prereq")
		return
	end

	-- §5.2 / §11.2 col 4: the gate key item, server-read from
	-- treasureInventory (OQ-7: consumed on commit below). Key items are
	-- questKey — they can never have been sold (§5.2 closing note).
	local keyItemId = def.keyItemId
	local keyItemConsumed = "none"
	if keyItemId ~= nil and countHeld(profile, keyItemId) < def.keyItemCount then
		rejectPurchase(player, REMOTE_PURCHASE_CHART, "prereq")
		return
	end

	-- §5.2 / §11.2 col 5: balance ≥ cost.
	if profile.doubloons < def.cost then
		rejectPurchase(player, REMOTE_PURCHASE_CHART, "balance")
		return
	end
	-- §5.2 / §11.2 col 6: ≤ 20 studs of the CartographerStand.
	if not isPlayerNearStand(player, findTaggedStand(CARTOGRAPHER_STAND_TAG)) then
		rejectPurchase(player, REMOTE_PURCHASE_CHART, "range")
		return
	end

	-- Commit, §5.2's own order: consume the key (server-side) → grant
	-- mapsOwned → deduct → ProfileSync → DoubloonDelta(newTotal, "purchase")
	-- → call IslandService to open the gate.
	if keyItemId ~= nil then
		consumeKeyItem(profile, keyItemId, def.keyItemCount)
		keyItemConsumed = keyItemId
	end
	profile.mapsOwned[chartId] = true
	profile.doubloons -= def.cost
	commitSpend(player, profile, SOURCE_PURCHASE)
	Telemetry.push(Telemetry.newMapChartPurchased(player.UserId, chartId, def.cost, keyItemConsumed, profile.doubloons))

	-- §5.2 closing step: open the gate via IslandService.setIslandUnlocked
	-- (IslandService :2151-2176, documented for this call site) — it
	-- re-verifies ownership server-side (fail-silent) and emits
	-- IslandUnlocked(islandId, unlockIndex) exactly once per player/island
	-- (§14.1 attribution: IslandService, not EconomyService). pcall so a
	-- seam failure cannot un-own the committed purchase; the barrier also
	-- re-reads mapsOwned live on every future pass.
	local okGate, gateErr = pcall(function()
		IslandService.setIslandUnlocked(player, def.islandId)
	end)
	if not okGate then
		warn("[EconomyService] gate-open seam failed for " .. chartId .. ": " .. tostring(gateErr))
	end
end

--------------------------------------------------------------------------------
-- HireCrewDay (§4.4 wage flow + §11.2 row 3). Validation column order:
-- quarters cap ≥ 1 → roster ≥ 1 (from crewLevel, grandfathered per OQ-14) →
-- UTC day ≠ wages.paidThroughDay → balance ≥ total wage → ≤ 20 studs of the
-- CrewQuarters.
--------------------------------------------------------------------------------

local function commitHireCrewDay(player: Player)
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return -- profile not loaded yet: void request (see header)
	end
	-- Phase 1 PC2 (C1 fix #4 adoption): refuse the wage payout while writes
	-- are suspended, BEFORE any profile mutation (see isWriteSuspendedForCommit
	-- — fail silent; no §14.2 reject reason fits).
	if isWriteSuspendedForCommit(player) then
		return
	end

	-- §4.4 step 2 / §11.2 col 1: quarters cap ≥ 1. The cap is read from the
	-- catalog row (consumers invent no effects — §2.5), not from the raw
	-- tier number; quarters tier 0 has npcCap 0.
	local quartersRow = findTierRow(SHOP_CATALOG.crewQuarters, profile.upgrades.crewQuarters)
	if quartersRow == nil or quartersRow.stats.npcCap < 1 then
		rejectPurchase(player, REMOTE_HIRE_CREW_DAY, "prereq")
		return
	end

	-- §4.4 step 2 / §11.2 col 2: roster ≥ 1. The roster comes from the
	-- CURRENT crewLevel row (OQ-14 grandfathering: an M2 crewLevel ≥ 1
	-- profile keeps it — level 1 means the same thing in both specs); a
	-- corrupt level above the ladder finds no row and rejects fail-silent.
	local crewLevel = profile.upgrades.crewLevel
	local levelRow = findTierRow(SHOP_CATALOG.crewLevel, crewLevel)
	if levelRow == nil or levelRow.stats.rosterSize < 1 then
		rejectPurchase(player, REMOTE_HIRE_CREW_DAY, "prereq")
		return
	end

	-- §4.4 step 2 / §11.2 col 3: UTC day ≠ wages.paidThroughDay (OQ-2
	-- per-UTC-day dedup; a second hire the same day is the duplicate).
	local today = utcDay()
	if profile.wages.paidThroughDay == today then
		rejectPurchase(player, REMOTE_HIRE_CREW_DAY, "duplicate")
		return
	end

	-- Effective cap = min(roster size, quarters cap) (§4.4). Composition is
	-- patcher first, then gunner (PLAN §5, read from the crewLevel row's
	-- catalog stats) — the player pays only for NPCs that actually spawn
	-- (§4.4 step 3: "spawns/activates NPC crew up to effective cap").
	local cap = math.min(levelRow.stats.rosterSize, quartersRow.stats.npcCap)
	local patchersHired = math.min(levelRow.stats.patchers, cap)
	local gunnersHired = math.min(levelRow.stats.gunners, cap - patchersHired)
	local npcCount = patchersHired + gunnersHired
	local totalWage = patchersHired * ProfileData.DAY_WAGES.patcher + gunnersHired * ProfileData.DAY_WAGES.gunner
	if npcCount < 1 then
		rejectPurchase(player, REMOTE_HIRE_CREW_DAY, "prereq")
		return
	end

	-- §4.4 step 2 / §11.2 col 4: balance ≥ total wage (DAY_WAGES: patcher 40
	-- / gunner 60 per NPC per UTC day).
	if profile.doubloons < totalWage then
		rejectPurchase(player, REMOTE_HIRE_CREW_DAY, "balance")
		return
	end
	-- §4.4 step 2 / §11.2 col 5: ≤ 20 studs of the CrewQuarters.
	if not isPlayerNearStand(player, findTaggedStand(CREW_QUARTERS_TAG)) then
		rejectPurchase(player, REMOTE_HIRE_CREW_DAY, "range")
		return
	end

	-- Commit (§4.4 steps 3-4): deduct the total wage, set paidThroughDay,
	-- then ProfileSync STRICTLY before DoubloonDelta(newTotal, "wage").
	profile.doubloons -= totalWage
	profile.wages.paidThroughDay = today
	commitSpend(player, profile, SOURCE_WAGE)
	Telemetry.push(Telemetry.newWagePaid(player.UserId, npcCount, totalWage, crewLevel, profile.doubloons))

	-- §4.4 step 3: spawn/activate the NPC crew through the CrewService seam.
	-- The M2 patcher spawn/repair behavior is CrewService's to keep (§4.4
	-- ownership note: REUSED, not reimplemented here) — but the M2 module
	-- table is frozen EMPTY (CrewService :589-591), so the integrator must
	-- expose the seam this call consumes:
	--   CrewService.spawnHiredCrew(player: Player, patchers: number, gunners: number) -> ()
	-- Late-bound + pcall: the wage is already committed and synced; a seam
	-- failure must never read as a purchase failure. NPC gunner fill for
	-- roster ≥ 2 is the integrator's wiring (this service never implements
	-- gunnery).
	local spawnCrew = (CrewService :: any).spawnHiredCrew
	if type(spawnCrew) == "function" then
		local okCrew, crewErr = pcall(spawnCrew, player, patchersHired, gunnersHired)
		if not okCrew then
			warn("[EconomyService] CrewService.spawnHiredCrew failed: " .. tostring(crewErr))
		end
	else
		warn(
			"[EconomyService] CrewService.spawnHiredCrew not exposed yet (integrator seam); wage committed, NPCs not spawned"
		)
	end
end

--------------------------------------------------------------------------------
-- Public entries — each is the §11.2 in-flight guard + fail-silent wrapper
-- around one commit body. The integrator (or a future prompt path) may call
-- these directly; the remote bindings below are thin pass-throughs.
--------------------------------------------------------------------------------

local EconomyService = {}

function EconomyService.purchaseUpgrade(player: Player, upgradeId: unknown)
	runGuarded(REMOTE_PURCHASE_UPGRADE, player, function()
		commitPurchaseUpgrade(player, upgradeId)
	end)
end

function EconomyService.purchaseChart(player: Player, chartId: unknown)
	runGuarded(REMOTE_PURCHASE_CHART, player, function()
		commitPurchaseChart(player, chartId)
	end)
end

function EconomyService.hireCrewDay(player: Player)
	runGuarded(REMOTE_HIRE_CREW_DAY, player, function()
		commitHireCrewDay(player)
	end)
end

--------------------------------------------------------------------------------
-- Harbor stand prompts (§4, §13.4; the World builder built the tagged props —
-- IslandService buildM3Stand creates NO prompt). One shared prompt per stand,
-- bound FindFirstChild-guarded (TradeService :251-266 pattern). There is no
-- server-side Triggered handler BY DESIGN: a parameterless prompt cannot
-- choose an upgrade (MuseumService :11-13's rationale), and §11.2 allows no
-- new S→C remote — the client's ShopController opens the panel locally on
-- Triggered, and the purchases themselves ride the three remotes above,
-- re-validated server-side regardless of how the panel was opened.
--------------------------------------------------------------------------------

local STAND_PROMPTS: { { tag: string, actionText: string, objectText: string } } = {
	{ tag = SHOP_STAND_TAG, actionText = "Browse Upgrades", objectText = "Upgrade Shop" },
	{ tag = CARTOGRAPHER_STAND_TAG, actionText = "Buy Maps", objectText = "Cartographer" },
	{ tag = CREW_QUARTERS_TAG, actionText = "Hire Crew", objectText = "Crew Quarters" },
}

local function bindStandPrompt(stand: BasePart, actionText: string, objectText: string)
	if stand:FindFirstChildOfClass("ProximityPrompt") ~= nil then
		return -- another prompt already bound; do not stack a second one
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = actionText
	prompt.ObjectText = objectText
	prompt.HoldDuration = STAND_PROMPT_HOLD
	prompt.MaxActivationDistance = STAND_PROMPT_MAX_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = stand
end

local function waitForStands()
	for _, spec in STAND_PROMPTS do
		local stand = findTaggedStand(spec.tag)
		if stand ~= nil then
			bindStandPrompt(stand, spec.actionText, spec.objectText)
		else
			-- Stand not built/tagged yet (World builder still landing or
			-- Studio partial sync): wait for the tag signal instead of
			-- blocking the boot (TradeService :268-294 pattern).
			local conn = CollectionService:GetInstanceAddedSignal(spec.tag):Connect(function(inst)
				if inst:IsA("BasePart") then
					conn:Disconnect()
					bindStandPrompt(inst, spec.actionText, spec.objectText)
				end
			end)
			task.delay(STAND_WAIT_TIMEOUT, function()
				if conn.Connected then
					warn(
						"[EconomyService] no BasePart tagged '"
							.. spec.tag
							.. "' after "
							.. tostring(STAND_WAIT_TIMEOUT)
							.. " — still waiting; the World builder must CollectionService:AddTag(stand, '"
							.. spec.tag
							.. "')"
					)
				end
			end)
		end
	end
end

--------------------------------------------------------------------------------
-- dockTier read path — DOCUMENTATION for BoatService (the §4.3 effects are
-- consumed there, not here; EconomyService only SELLS the tier). When the
-- recall bell triggers / mooring slots are needed, BoatService reads:
--
--   local profile = ProfileService.getProfile(player)
--   local dockTier = profile.upgrades.dockTier           -- §2.2 (default 1)
--   -- the SHOP_CATALOG.dockTier row whose `.tier == dockTier` — SCAN for it,
--   -- never a positional index (rows are tier-keyed, not array-slot-keyed;
--   -- sailsTier puts tier 0 at position 1). EconomyService.findTierRow is
--   -- the reference implementation:
--   local row = <row with row.tier == dockTier>
--   local slots = row.stats.mooringSlots          -- 6 / 10 / 16 (§4.3)
--   local cooldown = row.stats.recallCooldownSeconds -- 30 / 15 / 0 = instant
--
-- Both stats are TUNE AT PLAYTEST in SHOP_CATALOG (§4.3) — BoatService must
-- read them from the catalog, never hard-code, so a playtest re-price can
-- never drift from the shop that sold the tier.
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Init: bind remotes + stands at require time (main.server.lua §3.1 order —
-- the integrator appends EconomyService to the require chain and the three
-- §11.2 remote names to REMOTE_NAMES; every consumer WaitForChild's them).
--------------------------------------------------------------------------------

getRemote("DoubloonDelta") -- warm the spend path so a commit never yields mid-sync (CrewService :573)

getRemote("PurchaseUpgrade").OnServerEvent:Connect(function(player: Player, upgradeId: unknown)
	EconomyService.purchaseUpgrade(player, upgradeId)
end)
getRemote("PurchaseChart").OnServerEvent:Connect(function(player: Player, chartId: unknown)
	EconomyService.purchaseChart(player, chartId)
end)
getRemote("HireCrewDay").OnServerEvent:Connect(function(player: Player)
	EconomyService.hireCrewDay(player)
end)

waitForStands()

print(
	"[EconomyService] purchase remotes bound (PurchaseUpgrade / PurchaseChart / HireCrewDay, §11.2); "
		.. "stand prompts binding to ShopStand / CartographerStand / CrewQuarters tags"
)

table.freeze(EconomyService)
return EconomyService
