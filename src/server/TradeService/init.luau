--!strict
-- TradeService - VendorStand selling for Kraken Seas M1 (CONTRACT.md §3.6).
-- Two sell paths, both server-side:
--   1. ProximityPrompt (ActionText "Sell All") on the tagged VendorStand part:
--      sells the ENTIRE sellable treasureInventory, then keeps the rest.
--   2. SellTreasure(itemId, count) remote (CONTRACT.md §4) for the HUD's
--      per-item taps: count is validated to be the FULL held stack of that
--      item - the only count the M1 client ever sends (CONTRACT.md §3.7).
-- M3 questKey rule (SPEC-M3 §7.1, OQ-9 — documented deviation from M1's
-- sell-everything): "Sell All" SKIPS questKey items (gate/quest items are
-- KEPT — selling one by accident would hard-block progression, worse than
-- the convenience) and per-item SellTreasure REJECTS them fail-silent.
-- Everything else on both paths (validation order, the MAX_TRADE_DISTANCE
-- range gate, the "sell" source) is byte-identical to the M1 behavior.
-- Range gate (audit §4.3): the remote path only processes while the player's
-- character is within MAX_TRADE_DISTANCE of the tagged VendorStand; the Sell
-- All prompt path is engine-gated by the prompt's MaxActivationDistance.
-- Out-of-range requests are rejected with NO side effects.
-- Both paths: stats.sells += 1, doubloons += payout, then fire ProfileSync
-- FIRST and DoubloonDelta(newTotal, "sell") SECOND. The order is load-bearing:
-- HudController plays the chime only if the latest received ProfileSync shows
-- doubloons == amount, so sync MUST precede delta (CONTRACT.md §3.6/§3.7).
-- FirstSale funnel (SPEC-M3 §14.1 — TradeService is the named M5-catalog
-- emitter): fires ONCE per profile on the first qualifying sale (a sale is
-- always questKey-free now — the skip rule makes questKey sales impossible),
-- via Telemetry.push + the M1 print-to-log convention. It rides the same
-- sync-first commit as the sale itself and can no longer be suppressed by
-- the M3 change (SPEC-M3 §14.3: "must not regress").
-- Remotes are consumed via bounded WaitForChild with warn-and-degrade
-- (getRemote below; the MuseumService/CrewService pattern); creation is
-- main.server.lua's job (CONTRACT.md §3.1/§4). The VendorStand Part itself is built and tagged
-- `VendorStand` by the §2 geometry builder (IslandService); this module binds
-- the prompt to the first tagged BasePart and warns if none appears.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

-- script.Parent is the Server folder (Rojo maps src/server/<Name>/init.luau to
-- a ModuleScript inside ServerScriptService.Server), so ProfileService is a
-- SIBLING: script.Parent, not script.Parent.Parent.
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))
local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
-- FirstSale builder (SPEC-M5 §2 Shared module; M5-catalog event, M3 emitter
-- per SPEC-M3 §14.1). Pure Shared, server-side push only.
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
-- M5 booster multiplier (SPEC-M4-M5-LiveOps §8.3.1): the frozen catalog owns
-- the constant — no multiplier is invented here (CONTRACT §3.2 policy).
local ProductCatalog = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProductCatalog"))
-- M4 live-ops sibling (SPEC-M4-M5-LiveOps §6.4 step 3): the Doubloon
-- Festival's saleMultiplier is applied INSIDE the owning service's server
-- logic, and commitSale is the single-point seam BOTH sell paths funnel
-- through (LiveOpsService's documented modifier seam). Requiring the sibling
-- here boots it at this chain slot — after the world build (IslandService
-- boots during BoatService's require) and before main.server.lua's own
-- explicit require hits the module cache. No cycle: LiveOpsService consumes
-- only Shared + ProfileService.
local LiveOpsService = require(script.Parent:WaitForChild("LiveOpsService"))

--------------------------------------------------------------------------------
-- Tunables (feel/config knobs for the playtest)
--------------------------------------------------------------------------------

-- CollectionService tag the VendorStand geometry builder must set (§2).
local VENDOR_STAND_TAG = "VendorStand"

-- Prompt text + feel on the stand.
local SELL_ALL_ACTION_TEXT = "Sell All"
local SELL_PROMPT_OBJECT_TEXT = "Vendor Stand"
local SELL_PROMPT_HOLD_DURATION = 0 -- instant trigger; selling is safe + repeatable
local SELL_PROMPT_MAX_DISTANCE = 12 -- studs; stand is 8x3x6, this reaches the player

-- Remote-path range gate (audit §4.3): how far (studs) the selling player's
-- character may be from the tagged VendorStand for SellTreasure to process.
-- The Sell All prompt path is gated by SELL_PROMPT_MAX_DISTANCE instead.
-- TUNE HERE AT PLAYTEST
local MAX_TRADE_DISTANCE = 24

-- How long (s) to keep waiting for a tagged VendorStand before warning.
-- Waiting continues after the warn (the builder may be slow in Studio).
local VENDOR_STAND_WAIT_TIMEOUT = 10

-- DoubloonDelta `source` enum for sells (§4: {"starter","sell"}); read from
-- the frozen Shared union (§11.3 rule 4: no raw source strings scattered).
local SELL_SOURCE = ProfileData.DOUBLOON_SOURCES.sell.id

--------------------------------------------------------------------------------
-- Remotes (WaitForChild access; created by main.server.lua at boot).
-- Bounded waits with warn-and-degrade (MuseumService init.luau:156-189 /
-- CrewService init.luau:214-239 pattern): a missing remote degrades exactly
-- its own path instead of hanging the boot or erroring on the nil.
-- TradeService resolves lazily through getRemote below (unlike the Museum/
-- Crew module-load resolution) rather than at require time, so the degrade
-- warn is ONCE per remote name — commitSale fires per sale and a degraded
-- DoubloonDelta must not warn-spam (or re-block) on every sale. After a
-- timed-out resolve the remote is degraded permanently, matching the house
-- pattern where resolution happens once and a miss disables the surface.
--------------------------------------------------------------------------------

-- How long (s) each remote WaitForChild may block before warn-and-degrade.
local REMOTE_WAIT_TIMEOUT = 30

local remotesFolder: Instance? = nil
local remotesFolderMissing = false
local remoteCache: { [string]: RemoteEvent } = {}
local remoteDegraded: { [string]: boolean } = {}

-- RemoteEvent for `name`, or nil after REMOTE_WAIT_TIMEOUT — callers nil-guard
-- and degrade their own path. When remotes exist the cache semantics are
-- unchanged: the first resolve is memoized and every later call returns it.
local function getRemote(name: string): RemoteEvent?
	if remoteDegraded[name] then
		return nil -- already timed out once: degrade silently, never re-block per sale
	end
	local cached = remoteCache[name]
	if cached == nil then
		if remotesFolder == nil and not remotesFolderMissing then
			remotesFolder = ReplicatedStorage:WaitForChild("Remotes", REMOTE_WAIT_TIMEOUT)
			if remotesFolder == nil then
				remotesFolderMissing = true
				warn(
					"[TradeService] Remotes folder missing after "
						.. REMOTE_WAIT_TIMEOUT
						.. "s — sell remotes degrade instead of hanging the boot (remotes are created by"
						.. " main.server.lua, CONTRACT §4)"
				)
			end
		end
		if remotesFolder ~= nil then
			cached = remotesFolder:WaitForChild(name, REMOTE_WAIT_TIMEOUT) :: RemoteEvent?
		end
		if cached == nil then
			remoteDegraded[name] = true
			warn(
				"[TradeService] "
					.. name
					.. " missing after "
					.. REMOTE_WAIT_TIMEOUT
					.. "s — that sell path degrades instead of hanging the boot (remotes are created by"
					.. " main.server.lua, CONTRACT §4)"
			)
			return nil
		end
		remoteCache[name] = cached
	end
	return cached
end

--------------------------------------------------------------------------------
-- Sell helpers
--------------------------------------------------------------------------------

-- The catalog is a string-keyed map at runtime, but ProfileData leaves it
-- unannotated (a sealed table), so indexing it with an arbitrary itemId
-- string fails strict type checking. Cast once to the exported TreasureDef
-- map; the cast is sound (entries match the shape). The §7.1 extension
-- carries `questKey: boolean` — true = gate/quest item, never sellable
-- (§5.2/§7.1).
local TREASURE_CATALOG = ProfileData.TREASURE_CATALOG :: { [string]: ProfileData.TreasureDef }

-- §7.1 / OQ-9: true only for a questKey catalog entry — those are never
-- sold (kept by Sell All, rejected by SellTreasure) because a gate item
-- sold by accident would hard-block progression.
local function isQuestKey(itemId: string): boolean
	local def = TREASURE_CATALOG[itemId]
	return def ~= nil and def.questKey == true
end

-- M5 doubloon booster (SPEC-M4-M5-LiveOps §8.3): the ×1.5 multiplier applies
-- to doubloon GAINS only — sale values are §8.3.1's first named surface.
-- Consumers read profile.boosterActiveUntil (§12.4, a REAL unix-seconds
-- timer) and scale their own payout math; the multiplier constant is consumed
-- verbatim from the frozen BOOSTER_FINE_PRINT. Boosters never stack (§8.3.4 —
-- one timer field; extending is MonetizationService's receipt path), and dig
-- loot-table weights / drop rates are never read on this path (§8.3.1).
-- Defensively tolerant of a corrupt timer (a payout path must never throw —
-- the same posture as stackPayout below); ProfileData.migrate backfills the
-- field on every load, so this only guards pre-migration drift.
local function boosterMultiplier(profile: ProfileData.Profile): number
	local activeUntil = (profile :: any).boosterActiveUntil
	if type(activeUntil) ~= "number" or activeUntil <= os.time() then
		return 1
	end
	return ProductCatalog.BOOSTER_FINE_PRINT.multiplier
end

-- INTEGRATOR SEAM state (SPEC-M3 §9.2 "TradeService sell" → sell_hundred):
-- declared before commitSale so the commit can reference it; the public
-- setter lives on the TradeService table below (after its declaration).
-- Fired at the END of commitSale — after the sale's own ProfileSync →
-- DoubloonDelta pair — so a sale that completes a daily quest produces two
-- clean sync-then-delta pairs in order (sale delta validates against the sale
-- sync, the QuestService reward delta against its own later sync; PROTOCOL
-- §5.1 covenant holds on both). The wiring in main.server.lua bridges this to
-- QuestService.notifySold (player-first, server-only progress — the client
-- never reports it). Both sell paths funnel through commitSale, so Sell All
-- and per-item SellTreasure are covered by one seam.
type SaleListener = ((player: Player, doubloonsGained: number) -> ())?
local saleListener: SaleListener = nil

-- Shared commit for BOTH sell paths (CONTRACT.md §3.6): increment stats.sells,
-- add doubloons, fire ProfileSync BEFORE DoubloonDelta so the client chime
-- validation (sync.doubloons == amount) passes, and fire the FirstSale
-- funnel event once per profile (SPEC-M3 §14.1: TradeService owns the
-- emitter; a sale here is always questKey-free — the §7.1 skip rule makes
-- questKey sales impossible, so the funnel cannot regress).
local function commitSale(player: Player, profile: ProfileData.Profile, doubloonsGained: number, itemsSold: number)
	-- M4 Doubloon Festival (SPEC-M4-M5-LiveOps §6.3) × M5 booster (§8.3.1):
	-- scale the FINAL payout once, here — the single-point seam both sell
	-- paths funnel through. The published per-item doubloonValue (stackPayout
	-- above) is untouched, so published values stay published (PROTOCOL §2.2);
	-- dig loot-table weights are never a modifier kind (§6.4 step 3 hard
	-- rule). Round half-up ONCE at the end to keep doubloons integral — the
	-- boosted payout rounds, never the base value (LiveOpsService
	-- .getModifier's documented application; both multipliers are pure
	-- factors, so the shared rounding is exact). With no active event and no
	-- booster both factors are 1 and this is the identity.
	local payout =
		math.floor(doubloonsGained * LiveOpsService.getModifier("saleMultiplier") * boosterMultiplier(profile) + 0.5)
	local isFirstSale = profile.stats.sells == 0
	profile.stats.sells += 1
	profile.doubloons += payout

	-- ORDER IS LOAD-BEARING: ProfileSync FIRST, DoubloonDelta SECOND. HudController
	-- plays the chime only if the latest ProfileSync shows doubloons == amount
	-- (§3.7); reversed, every chime would fail validation and fire RequestSync.
	ProfileService.fireSync(player)
	-- Nil-guard degrade (MuseumService init.luau:184-185 posture): the sale
	-- persists and the sync fires; only the client chime is lost when
	-- DoubloonDelta is missing (getRemote has already warned once).
	local doubloonDelta = getRemote("DoubloonDelta")
	if doubloonDelta ~= nil then
		doubloonDelta:FireClient(player, profile.doubloons, SELL_SOURCE)
	end

	-- FirstSale (§14.1 payload: payout, newTotal, itemsSold) — server-side
	-- Telemetry.push (SPEC-M5 §2) plus the M1 print-to-log convention. Once
	-- per profile: stats.sells is persistent, so a rejoin cannot re-fire it.
	-- Reports the boosted payout: the sale honestly yielded that many
	-- doubloons under the active event / booster.
	if isFirstSale then
		Telemetry.push(Telemetry.newFirstSale(player.UserId, payout, profile.doubloons, itemsSold))
		print(
			string.format(
				"[Funnel] FirstSale: %s (payout %d, newTotal %d, %d items)",
				tostring(player.UserId),
				payout,
				profile.doubloons,
				itemsSold
			)
		)
	end

	-- Integrator seam (see the block comment above setSaleListener): the
	-- quest hook fires LAST so its sync-then-delta pair (a completing quest
	-- auto-grants a reward, §9.2 step 5) never precedes this sale's pair.
	-- sell_hundred counts the boosted payout — during a festival the sale
	-- genuinely yielded the boosted amount.
	local listener = saleListener
	if listener ~= nil then
		listener(player, payout)
	end
end

-- Payout for one inventory stack, or nil if the entry is malformed or unknown
-- to the catalog. Defensive: sanitize (ProfileService) already rebuilds the
-- inventory to valid {itemId ∈ TREASURE_CATALOG, count = positive integer},
-- but a hostile or legacy entry must never kill the whole Sell All loop.
local function stackPayout(stack: ProfileData.TreasureStack): number?
	if type(stack.itemId) ~= "string" then
		return nil
	end
	local def = TREASURE_CATALOG[stack.itemId]
	if def == nil then
		return nil
	end
	if type(stack.count) ~= "number" or stack.count <= 0 or stack.count % 1 ~= 0 then
		return nil
	end
	return def.doubloonValue * stack.count
end

-- First tagged VendorStand BasePart, or nil.
local function findTaggedVendorStand(): BasePart?
	for _, inst in ipairs(CollectionService:GetTagged(VENDOR_STAND_TAG)) do
		if inst:IsA("BasePart") then
			return inst
		end
	end
	return nil
end

-- Nearest tagged VendorStand BasePart to `position`, or nil if none exist.
-- Shared across all 7 outer-island outposts + the harbor stand so players can
-- sell plunder at whichever VendorStand is closest.
local function findNearestVendorStand(position: Vector3): (BasePart?, number)
	local nearest: BasePart? = nil
	local nearestDist = math.huge
	for _, inst in ipairs(CollectionService:GetTagged(VENDOR_STAND_TAG)) do
		if inst:IsA("BasePart") then
			local dist = (position - inst.Position).Magnitude
			if dist < nearestDist then
				nearest = inst
				nearestDist = dist
			end
		end
	end
	return nearest, nearestDist
end

-- §4.3 range gate for the SellTreasure remote path: true only while the
-- player's character root is within MAX_TRADE_DISTANCE studs of ANY tagged
-- VendorStand. FAILS CLOSED - no tagged stand yet, or no live character root,
-- counts as out of range, so selling remotely from an unbuilt world or while
-- dead/respawning is impossible.
local function isPlayerAtStand(player: Player): boolean
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root == nil or not root:IsA("BasePart") then
		return false -- no live character = out of range
	end
	local stand, dist = findNearestVendorStand(root.Position)
	if stand == nil then
		return false -- stand not built/tagged yet: nowhere to sell at
	end
	return dist <= MAX_TRADE_DISTANCE
end

local TradeService = {}

-- Public setter for the §9.2 sale seam (state declared above commitSale —
-- see that block comment for the ordering + sync→delta rationale).
function TradeService.setSaleListener(fn: SaleListener)
	saleListener = fn
end

-- Path 1: Sell All prompt. Sells every SELLABLE stack (per-item payout =
-- TREASURE_CATALOG[itemId].doubloonValue x count), keeping the rest (§3.6).
-- Kept stacks: questKey items (SPEC-M3 §7.1 / OQ-9 — never sold, kept so a
-- gate item cannot be lost) and entries the catalog no longer knows (they
-- are unsellable; sanitize drops them on next load anyway).
-- No-op (no sells increment, no sync) when there is nothing to sell.
function TradeService.sellAll(player: Player)
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return -- profile not loaded yet; nothing to sell
	end

	local total = 0
	local stackCount = 0
	local remaining: { ProfileData.TreasureStack } = {}
	for _, stack in ipairs(profile.treasureInventory) do
		-- §7.1: questKey stacks are kept, never sold — checked before the
		-- payout so the skip is independent of the value the entry carries.
		if type(stack.itemId) == "string" and isQuestKey(stack.itemId) then
			table.insert(remaining, stack)
			continue
		end
		-- Guarded iteration: stackPayout validates every entry before use.
		local payout = stackPayout(stack)
		if payout ~= nil then
			total += payout
			stackCount += 1
		else
			table.insert(remaining, stack)
		end
	end

	if stackCount == 0 then
		return -- nothing sellable (empty, wholly invalid, or questKey-only)
	end

	profile.treasureInventory = remaining
	commitSale(player, profile, total, stackCount)
end

-- Path 2 handler body, split out so the remote callback stays a thin
-- validator. `count` must equal the FULL held stack of `itemId` - the only
-- count the M1 client sends (§3.6/§3.7); partial counts and oversells are
-- rejected without side effects. The player's character must also be within
-- MAX_TRADE_DISTANCE of the VendorStand (§4.3 range gate); out-of-range
-- requests are rejected with no side effects. M3 §7.1: questKey items are
-- rejected fail-silent (never removed from the inventory).
function TradeService.sellStack(player: Player, itemId: string, count: number)
	-- Payload validation (server-authoritative: never trust client args).
	if type(itemId) ~= "string" or type(count) ~= "number" then
		return
	end
	local def = TREASURE_CATALOG[itemId]
	if def == nil then
		return -- unknown itemId (§3.6: validate itemId in TREASURE_CATALOG)
	end
	-- §7.1 / OQ-9: questKey items never sell (fail-silent reject — no state
	-- change). Checked before the range gate so a hostile spoofed-distance
	-- request learns nothing about the stand's location either.
	if def.questKey == true then
		return
	end
	if count <= 0 or count % 1 ~= 0 then
		return -- positive integers only
	end

	-- §4.3 range gate: selling is a "sail back to harbor" action, so the
	-- remote path must reach the stand just like the Sell All prompt path
	-- (SELL_PROMPT_MAX_DISTANCE). Out of range - or no stand, or no live
	-- character - rejects here with NO side effects (no sells increment, no
	-- sync, no delta).
	if not isPlayerAtStand(player) then
		return
	end

	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return -- profile not loaded yet
	end

	local heldCount: number? = nil
	local heldIndex: number? = nil
	for index, stack in ipairs(profile.treasureInventory) do
		if stack.itemId == itemId then
			heldCount = stack.count
			heldIndex = index
			break
		end
	end

	-- count = the full held stack, exactly. Zero held or a partial/oversell
	-- count is a silent reject (no sells increment, no sync, no delta).
	if heldIndex == nil or heldCount == nil or count ~= heldCount then
		return
	end

	table.remove(profile.treasureInventory, heldIndex)
	commitSale(player, profile, def.doubloonValue * count, count)
end

-- Remote entrypoint: validate payload types BEFORE any game state changes.
local function onSellTreasure(player: Player, itemId: unknown, count: unknown)
	if type(itemId) ~= "string" or type(count) ~= "number" then
		return
	end
	TradeService.sellStack(player, itemId, count)
end

--------------------------------------------------------------------------------
-- VendorStand prompt binding - the stand Part is built + tagged by the §2
-- geometry builder (IslandService). TradeService only waits for the tag
-- (findTaggedVendorStand above is shared with the §4.3 range gate).
--------------------------------------------------------------------------------

local function bindVendorStandPrompt(stand: BasePart)
	if stand:FindFirstChildOfClass("ProximityPrompt") ~= nil then
		return -- another prompt already bound; do not stack a second one
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = SELL_ALL_ACTION_TEXT
	prompt.ObjectText = SELL_PROMPT_OBJECT_TEXT
	prompt.HoldDuration = SELL_PROMPT_HOLD_DURATION
	prompt.MaxActivationDistance = SELL_PROMPT_MAX_DISTANCE
	prompt.RequiresLineOfSight = false
	-- SERVER-side handling (§3.6): the client never decides what is sold.
	prompt.Triggered:Connect(function(player: Player)
		TradeService.sellAll(player)
	end)
	prompt.Parent = stand
end

local function waitForVendorStand()
	local foundAny = false
	for _, inst in ipairs(CollectionService:GetTagged(VENDOR_STAND_TAG)) do
		if inst:IsA("BasePart") then
			bindVendorStandPrompt(inst)
			foundAny = true
		end
	end
	-- Keep listening permanently so all 7 outer-island outpost VendorStands
	-- receive a Sell All prompt as they appear (bindVendorStandPrompt is idempotent).
	CollectionService:GetInstanceAddedSignal(VENDOR_STAND_TAG):Connect(function(inst)
		if inst:IsA("BasePart") then
			foundAny = true
			bindVendorStandPrompt(inst)
		end
	end)
	if not foundAny then
		task.delay(VENDOR_STAND_WAIT_TIMEOUT, function()
			if not foundAny and findTaggedVendorStand() == nil then
				warn(
					"[TradeService] no BasePart tagged '"
						.. VENDOR_STAND_TAG
						.. "' after "
						.. VENDOR_STAND_WAIT_TIMEOUT
						.. "s - still waiting; the §2 geometry builder must "
						.. 'CollectionService:AddTag(stand, "'
						.. VENDOR_STAND_TAG
						.. '")'
				)
			end
		end)
	end
end

--------------------------------------------------------------------------------
-- Init: bind remote + prompt at require time (main.server.lua §3.1 order).
--------------------------------------------------------------------------------

-- Nil-guard degrade (MuseumService init.luau:177-183 posture): per-item
-- SellTreasure selling simply never binds when the remote is missing (getRemote
-- has already warned once) — the Sell All prompt path still works, and module
-- load completes instead of erroring on the nil.
local sellTreasure = getRemote("SellTreasure")
if sellTreasure ~= nil then
	sellTreasure.OnServerEvent:Connect(onSellTreasure)
end
waitForVendorStand()

table.freeze(TradeService)
return TradeService
