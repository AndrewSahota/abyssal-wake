--!strict
-- MuseumService — Kraken Seas M3: the harbor museum & collection (SPEC-M3 §8,
-- PLAN §6 Collection row + Harbor row; PLAN §3 island 4 hub).
--
-- Owns (SPEC-M3 §11.1 service map row): podiums, donations, the collection
-- board data, the centerpiece slot rule and the legendary banner. Required
-- from main.server.lua like every other service (self-booting at require).
--
-- DONATION (SPEC-M3 §8.3 numbered flow, verbatim):
--   1. the client's museum panel (ShopController, §11.1) fires
--      DonateArtifact(itemId); the §8.3 step-1 "prompts a museum podium" is
--      client UX — the podiums built here bind NO server prompt (a
--      parameterless prompt cannot choose the donated item, and a prompt that
--      does nothing server-side is fake UI, PROTOCOL §4.2).
--   2. server validates (§11.2 DonateArtifact row): itemId ∈ TREASURE_CATALOG,
--      questKey == false, count >= 1 SERVER-READ from treasureInventory, a
--      free podium slot for the current museumWing tier, and <= 20 studs of a
--      MuseumPodium. Every rejection is fail-silent (PROTOCOL §5.1 — no
--      throw) and fires the §14.2 PurchaseRejected rejection telemetry
--      (closed enums only). Malformed payloads and a not-yet-loaded profile
--      return without telemetry (nothing validated to report).
--   3. inventory decremented by 1 (merge rules inverted — IslandService
--      mergeTreasure, init.luau:213), collection[itemId] = true (§2.2 field;
--      idempotent for duplicates).
--   4. first time this unique: bonus doubloonValue x 1 (OQ-4) — ProfileSync
--      STRICTLY precedes DoubloonDelta(newTotal, "museumBonus") (PROTOCOL
--      §5.1 covenant; §11.3 rule 3; amount = the NEW total, §11.3 rule 1).
--      Duplicates: no payout.
--   5. MuseumDonated(itemId, duplicate) telemetry (§14.1 — the typed builder
--      already exists in Shared Telemetry).
--   6. the collection board (X/14) ships INSIDE the profile payload via the
--      same ProfileSync (§11.2: no new S->C remotes); the client renders X/14
--      from this server-authoritative set + the same frozen catalog. The
--      kiosk's odds tables (§7.3 item 3) are client rendering of the frozen
--      Shared tables — no server work here.
--
-- CAPACITY MODEL (§8.2 ladder via §4.3): kiosk 6 / Wing 1 16 / Wing 2 32
-- display slots. First-time uniques fill slots up to the wing capacity.
-- Duplicates go to "duplicate-flagged spare podiums" (§8.1) — read here as
-- the slots beyond the unique lineup (capacity - unique count: 0 at kiosk,
-- 2 at Wing 1, 18 at Wing 2 — §4.3's "full collection is displayable from
-- Wing 1"). Duplicate displays are SESSION-SCOPED server state: the v2
-- schema (§2.2) persists only `collection` ({[itemId]: true}), so a donated
-- duplicate occupies a spare podium for this session and does not survive a
-- rejoin (the unique collection does). Selling duplicates is the spec's
-- other path (§8.1 "or simply sold as normal loot").
--
-- CENTERPIECE + BANNER (§8.4, OQ-5): emberCrown displays on the dedicated
-- centerpiece plinth at Wing 2 and in a standard slot until then
-- (displaySlotFor; krakenRelic is legendary for the banner but always
-- standard-slot). The FIRST legendary donation (emberCrown or krakenRelic —
-- §7.1's two "legendary artifact" rows) fires the server-wide banner
-- "The crew of <DisplayName> enshrined <name>!" composed here and passed
-- through TextService:FilterStringAsync (broadcast) with the nameless
-- fallback on ANY filter error — never an unfiltered broadcast (PROTOCOL
-- §2.4). This is the M2 §8.3 pattern applied verbatim (KrakenService
-- broadcastDefeatBanner, init.luau:1144-1159).
--
-- DEVIATIONS FLAGGED (ask / CODE-WINS ledger — not silently chosen):
--   * TRANSPORT REUSE: the legendary banner rides the EXISTING KrakenBanner
--     S->C remote (§11.2: "No new S->C remotes"; CombatController's banner
--     seam renders any text gold-on-teal, init.luau:1162-1167). The remote
--     NAME is kraken-specific — flagged to the M4/M5 spec owners for a
--     rename decision (e.g. a generic "Announcement").
--   * BANNER FALLBACK string is the ask's fully nameless "A legendary
--     collection enshrined it!"; §8.4's literal names the item ("...the
--     Ember Crown!"). Implemented the ask's string (one variant-agnostic
--     fallback for both legendary items).
--   * PurchaseRejected (§14.2) is emitted here as a hand-built Telemetry
--     envelope: the §14.2 catalog addition (event name + typed builder) is
--     the Shared Telemetry owner's file; this envelope matches its contract
--     (remote/reason closed enums) and must move onto the builder when it
--     exists.
--   * MUSEUM_BONUS_SOURCE reads the frozen §11.3 Shared union
--     (ProfileData.DOUBLOON_SOURCES.museumBonus.id — the constant has landed;
--     same seam as TradeService's SELL_SOURCE).
--   * WORLD: one SHARED kiosk build — capacity is per-player logic read from
--     profile.upgrades.museumWing; §8.1's per-player "display instance
--     (podium + item + nameplate)" rendering is client/M4 scope. The shared
--     tagged podiums are the §8.3 step-2 interaction + range anchors.
--
-- PITY OWNERSHIP (§7.4/§14): MuseumService NEVER rolls pity and NEVER
-- touches profile.pityCounters — IslandService (dig items) and KrakenService
-- (krakenRelic) own the rolls and the PityGuaranteeHit emissions. Nothing in
-- this file reads or writes that field.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")
local Workspace = game:GetService("Workspace")

local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
-- Server sibling (TradeService pattern, init.luau:28): script.Parent is the
-- Server folder, so ProfileService is a SIBLING require, not a deep one.
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))

--------------------------------------------------------------------------------
-- Tunables
--------------------------------------------------------------------------------

-- CollectionService tag the §8.3 step-1 prompt targets (name exact, §8.3).
local MUSEUM_PODIUM_TAG = "MuseumPodium"
-- Kiosk model name (idempotency guard, buildMainIsland pattern).
local MUSEUM_KIOSK_NAME = "MuseumKiosk"
-- Plinth attribute (§8.4's dedicated centerpiece plinth marker).
local CENTERPIECE_ATTRIBUTE = "Centerpiece"

-- §8.3 step 2 / §11.2 row: the donating player's character root must be
-- within this of a tagged MuseumPodium. The gate FAILS CLOSED: no tagged
-- podium, or no live character root, rejects "range" (TradeService
-- isPlayerAtStand precedent).
-- TUNE HERE AT PLAYTEST
local DONATE_MAX_DISTANCE = 20

-- OQ-4 (locked default): first-time unique pays doubloonValue x 1.
-- TUNE HERE AT PLAYTEST
local MUSEUM_BONUS_MULTIPLIER = 1

-- §4.3/§8.2 display capacity ladder, keyed by museumWing tier (§2.2: 0-2).
-- TUNE HERE AT PLAYTEST
local CAPACITY_BY_WING = { [0] = 6, [1] = 16, [2] = 32 }

-- §8.4: only emberCrown takes the dedicated plinth (at Wing 2).
local CENTERPIECE_ITEM = "emberCrown"
-- §7.1's two "legendary artifact" rows (OQ-5: the banner covers both). The
-- string-keyed annotation lets donate() index it with an arbitrary itemId;
-- frozen AFTER assignment (a generic table.freeze return does not assign
-- into an indexer-annotated local under a strict resolver).
local LEGENDARY_IDS: { [string]: boolean } = {
	emberCrown = true,
	krakenRelic = true,
}
table.freeze(LEGENDARY_IDS)

-- §11.3 canonical union: "museumBonus" is the M3 ADD source owned by
-- MuseumService (reward chime client-side, §11.4). Read from the frozen
-- Shared constant (§11.3 rule 4: no raw source strings scattered) — the M3
-- ProfileData extension has landed in this tree (ProfileData:797-812,
-- frozen).
local MUSEUM_BONUS_SOURCE = ProfileData.DOUBLOON_SOURCES.museumBonus.id

-- §8.4 banner (M2 §8.3 template shape, museum variant).
local BANNER_TEMPLATE = "The crew of %s enshrined %s!"
-- Nameless fallback on ANY filter error (ask; §8.4's literal names the item —
-- see the header deviation note). Never an unfiltered broadcast.
local BANNER_FALLBACK = "A legendary collection enshrined it!"

-- §14.2 PurchaseRejected `remote` closed enum value for this service.
local REJECT_REMOTE = "DonateArtifact"

-- Bounded remote waits with warn-and-degrade (KrakenService pattern,
-- init.luau:326-358): the kraken-style flex paths degrade individually and
-- donations disable with a warn instead of hanging the boot.
local REMOTE_WAIT_TIMEOUT = 30
-- How long to wait before warning about a missing MuseumPodium tag (the
-- TradeService waitForVendorStand pattern, init.luau:268-294).
local PODIUM_TAG_WARN_TIMEOUT = 10

--------------------------------------------------------------------------------
-- Remotes (created ONLY by main.server.lua — CONTRACT §4; bounded waits,
-- warn-and-degrade like KrakenService init.luau:326-358: a missing remote
-- degrades exactly its own path instead of hanging the boot). Declared BEFORE
-- the functions below consume them (banner + donation), bound at the bottom.
--------------------------------------------------------------------------------

local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local donateRemote = remotesFolder:WaitForChild("DonateArtifact", REMOTE_WAIT_TIMEOUT)
local doubloonDeltaRemote = remotesFolder:WaitForChild("DoubloonDelta", REMOTE_WAIT_TIMEOUT)
local krakenBannerRemote = remotesFolder:WaitForChild("KrakenBanner", REMOTE_WAIT_TIMEOUT)

local donateEvent = donateRemote :: RemoteEvent?
local doubloonDelta = doubloonDeltaRemote :: RemoteEvent?
local krakenBanner = krakenBannerRemote :: RemoteEvent?

if donateEvent == nil then
	warn(
		"[MuseumService] DonateArtifact missing after "
			.. REMOTE_WAIT_TIMEOUT
			.. "s — donations are disabled (is main.server.lua creating the M3 remote list, §11.2?)"
	)
end
if doubloonDelta == nil then
	warn("[MuseumService] DoubloonDelta missing — first-donation bonuses still persist, but no client chime fires")
end
if krakenBanner == nil then
	warn("[MuseumService] KrakenBanner missing — the §8.4 legendary banner is disabled")
end

--------------------------------------------------------------------------------
-- Kiosk geometry (greybox, art bible §11 blocky). ALL positions TUNE HERE AT
-- PLAYTEST — the spec pins no museum coordinates. Sits on the Main Island
-- hub (top surface Y = 2, IslandService init.luau:42-45) across the spawn
-- path from the VendorStand (14, 3.5, 570): a podium row along X at Z = 544
-- and the centerpiece plinth just harbor-side at Z = 552. One SHARED build —
-- see the header WORLD deviation note.
--------------------------------------------------------------------------------

local PODIUM_SIZE = Vector3.new(2, 3, 2)
local PODIUM_ROW_START = Vector3.new(-34, 3.5, 544) -- first podium center; row runs +X
local PODIUM_SPACING = 5
local KIOSK_PODIUM_COUNT = 6 -- the day-1 kiosk tier's display slots (§8.2)
local PLINTH_SIZE = Vector3.new(4, 5, 4)
local PLINTH_POSITION = Vector3.new(-21.5, 4.5, 552)
local PODIUM_COLOR = Color3.fromRGB(106, 74, 48) -- VendorStand wood (IslandService)
local PLINTH_COLOR = Color3.fromRGB(176, 141, 87) -- gold-leaf greybox

--------------------------------------------------------------------------------
-- Catalog (cast-once idiom, TradeService init.luau:80-84)
--------------------------------------------------------------------------------

-- The §7.1 catalog extension adds `tier` + `questKey` to TreasureDef; the v1
-- type does not carry them yet, so index through this local shape. questKey
-- stays OPTIONAL on purpose: the v1 entries (shell/pearl/petalRelic) are
-- collectible uniques with questKey absent — only an EXPLICIT true blocks
-- donation (§8.3 step 2's "questKey == false" rejects gate items). `tier` is
-- deliberately NOT in this shape: this module never branches on it (the
-- staged §7.1 catalog types it as a string tier band — display data only).
type TreasureDefM3 = {
	displayName: string,
	doubloonValue: number,
	questKey: boolean?,
}

local TREASURE_CATALOG = ProfileData.TREASURE_CATALOG :: { [string]: TreasureDefM3 }

-- §14.2 PurchaseRejected `reason` closed enum (this service uses range /
-- capacity / duplicate / invalid; the full union is pinned for the type).
type RejectReason = "balance" | "range" | "prereq" | "capacity" | "duplicate" | "invalid"

type DisplaySlot = "standard" | "centerpiece"

--------------------------------------------------------------------------------
-- Small helpers
--------------------------------------------------------------------------------

-- A catalog entry is a collectible unique iff it exists and is not an
-- explicit questKey item (§7.1: the 14-entry non-questKey set).
local function isUniqueItemId(itemId: string): boolean
	local def = TREASURE_CATALOG[itemId]
	return def ~= nil and def.questKey ~= true
end

-- The collectible unique count DERIVED from the frozen catalog (§8.1's "14
-- in M3") — never hardcoded; it follows whatever the catalog ships.
local TOTAL_UNIQUE_COUNT = 0
do
	for itemId in TREASURE_CATALOG do
		if isUniqueItemId(itemId) then
			TOTAL_UNIQUE_COUNT += 1
		end
	end
end

-- Boot validation (KrakenService's loot-id check idiom, init.luau:363-367):
-- a legendary id missing from the catalog means the §7.1 extension has not
-- landed in ProfileData — the banner and those donations degrade (unknown id
-- rejects "invalid") instead of erroring.
for legendaryId in LEGENDARY_IDS do
	if TREASURE_CATALOG[legendaryId] == nil then
		warn(
			"[MuseumService] legendary id "
				.. legendaryId
				.. " is not in ProfileData.TREASURE_CATALOG — has the SPEC-M3 §7.1 catalog extension landed?"
		)
	end
end

-- Read-only view of the profile's collection set. v1-tolerant: the v2 field
-- (§2.2) is guaranteed by sanitize once ProfileData lands; before that, an
-- absent field reads as an empty collection. NEVER write through this.
local function collectionOf(profile: ProfileData.Profile): { [string]: true }
	local raw = (profile :: any).collection
	return if type(raw) == "table" then raw else {}
end

-- Read-or-create the profile's collection set for the COMMIT path (creates
-- on the live profile so the write persists; sanitize owns validation, §2.4).
local function ensureCollection(profile: ProfileData.Profile): { [string]: true }
	local raw = (profile :: any).collection
	if type(raw) ~= "table" then
		raw = {}
		(profile :: any).collection = raw
	end
	return raw :: { [string]: true }
end

-- museumWing tier for capacity math (§2.2: number 0-2). Sanitize clamps
-- (§2.4); this reader re-clamps fail-safely so a hostile value can never
-- index CAPACITY_BY_WING out of range.
local function museumWingTier(profile: ProfileData.Profile): number
	local wing = (profile :: any).upgrades.museumWing
	if type(wing) ~= "number" then
		return 0
	end
	return math.clamp(math.floor(wing), 0, 2)
end

local function capacityForWing(wing: number): number
	local capacity = CAPACITY_BY_WING[wing]
	return if type(capacity) == "number" then capacity else CAPACITY_BY_WING[0]
end

-- Duplicate-flagged spare podiums (§8.1/§4.3): the slots beyond the unique
-- lineup — capacity minus the collectible unique count, floored at 0.
local function spareCapacityForWing(wing: number): number
	return math.max(0, capacityForWing(wing) - TOTAL_UNIQUE_COUNT)
end

-- Server-side board data (§8.3 step 6): how many distinct collectible
-- uniques the player has donated. Only uniques count even if a hostile
-- collection somehow carries other catalog ids (donations never write them).
local function collectionUniqueCount(collection: { [string]: true }): number
	local count = 0
	for itemId in collection do
		if isUniqueItemId(itemId) then
			count += 1
		end
	end
	return count
end

-- The player's held stack of one item, or nil (CONTRACT §1: the inventory is
-- an ARRAY of {itemId, count} — the count is SERVER-READ, never trusted from
-- the client, §8.3 step 2 / §11.2).
local function findHeldStack(profile: ProfileData.Profile, itemId: string): ProfileData.TreasureStack?
	for _, stack in ipairs(profile.treasureInventory) do
		if stack.itemId == itemId then
			return stack
		end
	end
	return nil
end

-- §14.2 PurchaseRejected — the fail-silent rejection telemetry. Hand-built
-- envelope (header deviation note): the event name and typed builder are the
-- §14.2 Shared-Telemetry addition; both fields are closed enums (§14.2), no
-- PII. TUNE on emission cadence (§14.2: may be sampled if noisy).
local function rejectDonation(player: Player, reason: RejectReason): ()
	Telemetry.push({
		event = "PurchaseRejected" :: any,
		userId = player.UserId,
		t = os.time(),
		data = { remote = REJECT_REMOTE, reason = reason },
	})
end

--------------------------------------------------------------------------------
-- Range gate (§8.3 step 2: "<= 20 studs of a MuseumPodium"; §11.2 row).
-- Mirrors TradeService isPlayerAtStand (init.luau:136-147) but scans the
-- nearest tagged podium — donations are valid at ANY MuseumPodium.
--------------------------------------------------------------------------------

local function nearestPodiumDistance(player: Player): number?
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root == nil or not root:IsA("BasePart") then
		return nil -- no live character = out of range (fail closed)
	end
	local nearest: number? = nil
	for _, inst in ipairs(CollectionService:GetTagged(MUSEUM_PODIUM_TAG)) do
		if inst:IsA("BasePart") then
			local dist = (root.Position - inst.Position).Magnitude
			if nearest == nil or dist < nearest then
				nearest = dist
			end
		end
	end
	return nearest -- nil when no tagged podium exists: fail closed
end

--------------------------------------------------------------------------------
-- Legendary banner (§8.4, OQ-5). The M2 §8.3 pattern verbatim: compose with
-- the owner's DisplayName, FilterStringAsync (broadcast), nameless fallback
-- on ANY filter error — never an unfiltered broadcast (PROTOCOL §2.4).
-- TRANSPORT: the EXISTING KrakenBanner remote (header deviation note).
--------------------------------------------------------------------------------

local function broadcastLegendaryBanner(owner: Player, itemId: string): ()
	local banner = krakenBanner
	if banner == nil then
		return -- degraded at boot with a warning
	end
	local def = TREASURE_CATALOG[itemId]
	local label = if def ~= nil then def.displayName else itemId
	local composed = string.format(BANNER_TEMPLATE, owner.DisplayName, label)
	local ok, filtered = pcall(function(): string
		local result = TextService:FilterStringAsync(composed, owner.UserId, Enum.TextFilterContext.PublicChat)
		return result:GetNonChatStringForBroadcastAsync()
	end)
	if not ok or type(filtered) ~= "string" or filtered == "" then
		banner:FireAllClients(BANNER_FALLBACK)
		return
	end
	banner:FireAllClients(filtered)
end

-- FIRST legendary donation only (§8.4 "First legendary donation"): true iff
-- no OTHER legendary is already in the collection. Called only from the
-- first-time branch, so collection[itemId] was nil here.
local function isFirstLegendary(collection: { [string]: true }, itemId: string): boolean
	for legendaryId in LEGENDARY_IDS do
		if legendaryId ~= itemId and collection[legendaryId] == true then
			return false
		end
	end
	return true
end

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

-- Session-scoped duplicate displays (header CAPACITY MODEL note): the v2
-- schema persists only `collection`, so spare-podium duplicates are counted
-- per join and cleared on leave.
local duplicateDisplays: { [number]: number } = {}

--------------------------------------------------------------------------------
-- The donation (§8.3 flow verbatim). Exposed for tests / direct callers;
-- the remote callback below is a thin validator over this (TradeService
-- onSellTreasure pattern). Returns true iff the donation committed.
--------------------------------------------------------------------------------

local MuseumService = {}

-- INTEGRATOR SEAM (SPEC-M3 §9.2 "MuseumService" → donate_artifact): one
-- committed donation, attributed to the donor. Fired at the END of donate() —
-- after the donation's own ProfileSync → DoubloonDelta(museumBonus) pair —
-- so a donation that completes a daily quest produces two clean sync-then-
-- delta pairs in order (PROTOCOL §5.1 covenant holds on both). The wiring in
-- main.server.lua bridges this to QuestService.notifyDonated (player-first,
-- server-only progress — the client never reports it).
local donationListener: ((player: Player, itemId: string) -> ())? = nil

function MuseumService.setDonationListener(fn: ((player: Player, itemId: string) -> ())?)
	donationListener = fn
end

function MuseumService.donate(player: Player, itemId: unknown): boolean
	-- §11.2: typeof string — malformed payloads fail silent, no telemetry.
	if type(itemId) ~= "string" then
		return false
	end

	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return false -- profile not loaded yet: nothing to validate against
	end

	-- §8.3 step 2a: itemId ∈ TREASURE_CATALOG and questKey == false. Both are
	-- semantic rejections (a well-formed id that must not donate) -> telemetry.
	local def = TREASURE_CATALOG[itemId]
	if def == nil then
		rejectDonation(player, "invalid") -- unknown id
		return false
	end
	if def.questKey == true then
		rejectDonation(player, "invalid") -- §7.1: gate/quest items are never donatable
		return false
	end

	-- §8.3 step 2b: <= 20 studs of a MuseumPodium (fail closed).
	local podDist = nearestPodiumDistance(player)
	if podDist == nil then
		rejectDonation(player, "range")
		return false
	end
	if podDist > DONATE_MAX_DISTANCE then
		rejectDonation(player, "range")
		return false
	end

	-- §8.3 step 2c: count >= 1 SERVER-READ (the client sends only the itemId).
	local stack = findHeldStack(profile, itemId)
	if stack == nil then
		rejectDonation(player, "invalid")
		return false
	end
	if stack.count < 1 then
		rejectDonation(player, "invalid")
		return false
	end

	-- §8.3 step 2d: a free podium slot for the CURRENT museumWing tier (§8.2).
	local wing = museumWingTier(profile)
	local collection = ensureCollection(profile)
	local duplicate = collection[itemId] == true
	if duplicate then
		-- Duplicate -> a duplicate-flagged SPARE podium only (§8.1): beyond
		-- the unique lineup (0 at kiosk, 2 at Wing 1, 18 at Wing 2). No free
		-- spare -> "duplicate" rejection (§14.2 reason enum).
		if (duplicateDisplays[player.UserId] or 0) >= spareCapacityForWing(wing) then
			rejectDonation(player, "duplicate")
			return false
		end
	else
		-- First-time unique -> a standard display slot up to wing capacity.
		-- Full -> "capacity" (§8.2's "Museum is full — expand the wing" toast
		-- is client-rendered from the rejection reason).
		if collectionUniqueCount(collection) >= capacityForWing(wing) then
			rejectDonation(player, "capacity")
			return false
		end
	end

	-- §8.3 step 3: decrement by 1 (merge rules inverted — IslandService
	-- mergeTreasure init.luau:213 — and the array never carries a zero
	-- stack), then collection[itemId] = true (idempotent for duplicates).
	-- No yield sits between the validation above and this commit.
	stack.count -= 1
	if stack.count <= 0 then
		local index = table.find(profile.treasureInventory, stack)
		if index ~= nil then
			table.remove(profile.treasureInventory, index)
		end
	end
	collection[itemId] = true

	local bonus = 0
	if not duplicate then
		-- §8.3 step 4 (OQ-4 x1): first-time unique bonus.
		bonus = def.doubloonValue * MUSEUM_BONUS_MULTIPLIER
		profile.doubloons += bonus
	else
		-- Duplicate display fills a spare podium for this session (header
		-- CAPACITY MODEL note). No payout, no DoubloonDelta.
		duplicateDisplays[player.UserId] = (duplicateDisplays[player.UserId] or 0) + 1
	end

	-- COVENANT (PROTOCOL §5.1; §11.3 rule 3): ProfileSync STRICTLY precedes
	-- DoubloonDelta, and amount = the NEW total (§11.3 rule 1). A bare
	-- fireSync with no delta is correct for duplicates (IslandService's
	-- post-dig sync precedent, init.luau:282).
	ProfileService.fireSync(player)
	if not duplicate then
		local delta = doubloonDelta
		if delta ~= nil then
			delta:FireClient(player, profile.doubloons, MUSEUM_BONUS_SOURCE)
		end
	end

	-- §8.3 step 5: MuseumDonated(itemId, duplicate) (§14.1 named owner).
	Telemetry.push(Telemetry.newMuseumDonated(player.UserId, itemId, duplicate))

	-- §8.4: the FIRST legendary donation fires the server-wide flex banner.
	if not duplicate and LEGENDARY_IDS[itemId] == true and isFirstLegendary(collection, itemId) then
		broadcastLegendaryBanner(player, itemId)
	end

	-- §8.3 step 6: the board update IS the sync already fired — the client
	-- renders X/14 from the server-authoritative collection set.

	-- Integrator seam (see the block comment above setDonationListener): the
	-- quest hook fires LAST so its sync-then-delta pair (a completing quest
	-- auto-grants a reward, §9.2 step 5) never precedes this donation's pair.
	local listener = donationListener
	if listener ~= nil then
		listener(player, itemId)
	end

	return true
end

-- §8.4 centerpiece slot rule: emberCrown rides the dedicated plinth at Wing
-- 2, a standard slot until then (krakenRelic is banner-legendary but always
-- standard-slot). Pure server-side board-data helper for the client renderer.
function MuseumService.displaySlotFor(profile: ProfileData.Profile, itemId: string): DisplaySlot
	if itemId == CENTERPIECE_ITEM and museumWingTier(profile) >= 2 then
		return "centerpiece"
	end
	return "standard"
end

-- Server-computed collection board total (§8.3 step 6): owned uniques; the
-- client pairs it with TOTAL_UNIQUE_COUNT-derived catalog data for "X/14".
function MuseumService.ownedUniqueCount(profile: ProfileData.Profile): number
	return collectionUniqueCount(collectionOf(profile))
end

--------------------------------------------------------------------------------
-- Kiosk build (§11.1: MuseumService owns podiums). Idempotent on the model
-- name (buildMainIsland pattern, IslandService init.luau:476-503). One
-- shared greybox: podium row + centerpiece plinth, every part tagged
-- MuseumPodium so the §8.3 range gate reaches the whole kiosk.
--------------------------------------------------------------------------------

local function makePart(name: string, size: Vector3, position: Vector3, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = CFrame.new(position)
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

function MuseumService.buildMuseumKiosk(): Model?
	local existing = Workspace:FindFirstChild(MUSEUM_KIOSK_NAME)
	if existing ~= nil then
		return if existing:IsA("Model") then existing else nil
	end

	local kiosk = Instance.new("Model")
	kiosk.Name = MUSEUM_KIOSK_NAME

	for index = 0, KIOSK_PODIUM_COUNT - 1 do
		local podium = makePart(
			"MuseumPodium" .. index,
			PODIUM_SIZE,
			PODIUM_ROW_START + Vector3.new(index * PODIUM_SPACING, 0, 0), -- TUNE HERE AT PLAYTEST
			kiosk
		)
		podium.Material = Enum.Material.WoodPlanks
		podium.Color = PODIUM_COLOR
		CollectionService:AddTag(podium, MUSEUM_PODIUM_TAG)
	end

	-- §8.4's dedicated centerpiece plinth (emberCrown at Wing 2; the plinth
	-- carries the marker attribute — the per-player slot assignment is
	-- displaySlotFor + the client renderer).
	local plinth = makePart("MuseumCenterpiecePlinth", PLINTH_SIZE, PLINTH_POSITION, kiosk) -- TUNE HERE AT PLAYTEST
	plinth.Material = Enum.Material.Slate
	plinth.Color = PLINTH_COLOR
	plinth:SetAttribute(CENTERPIECE_ATTRIBUTE, true)
	CollectionService:AddTag(plinth, MUSEUM_PODIUM_TAG)

	kiosk.Parent = Workspace
	return kiosk
end

--------------------------------------------------------------------------------
-- Remote binding (declared above, bound at require time — main.server.lua
-- §3.1 order). Thin remote validator (TradeService onSellTreasure pattern,
-- init.luau:238): payload type before any game state; donate() re-validates
-- for direct callers. Malformed payloads fail silent with no telemetry
-- (PROTOCOL §5.1).
--------------------------------------------------------------------------------

local function onDonateArtifact(player: Player, itemId: unknown): ()
	if type(itemId) ~= "string" then
		return
	end
	MuseumService.donate(player, itemId)
end

--------------------------------------------------------------------------------
-- Lifecycle: clear session-scoped duplicate displays on leave (the unique
-- collection persists in the profile; KrakenService's PlayerRemoving idiom).
--------------------------------------------------------------------------------

Players.PlayerRemoving:Connect(function(player: Player)
	duplicateDisplays[player.UserId] = nil
end)

--------------------------------------------------------------------------------
-- Init: build the kiosk, warn if the tag never appears, bind the remote at
-- require time (main.server.lua §3.1 order).
--------------------------------------------------------------------------------

MuseumService.buildMuseumKiosk()

task.delay(PODIUM_TAG_WARN_TIMEOUT, function()
	if #CollectionService:GetTagged(MUSEUM_PODIUM_TAG) == 0 then
		warn(
			"[MuseumService] no BasePart tagged '"
				.. MUSEUM_PODIUM_TAG
				.. "' after "
				.. PODIUM_TAG_WARN_TIMEOUT
				.. "s — the range gate fails closed, so every DonateArtifact rejects 'range'"
		)
	end
end)

if donateEvent ~= nil then
	donateEvent.OnServerEvent:Connect(onDonateArtifact)
end

table.freeze(MuseumService)

print(
	"[MuseumService] online: DonateArtifact (§8.3 flow), capacity ladder 6/16/32 (wing 0/1/2), "
		.. tostring(TOTAL_UNIQUE_COUNT)
		.. " collectible uniques from the frozen catalog, centerpiece plinth + legendary banner wired"
)

return MuseumService
