--!strict
-- ShopController — client progression UI, M3
-- (SPEC-M3 §4/§5.2/§7.3/§8.3-8.4/§9/§11.1/§13.1-13.2) + the M5 monetization
-- surfaces (SPEC-M4-M5-LiveOps §8/§9/§10/§15; §16 client row: "shop UI, odds
-- board, booster/VIP surfaces"). The game's name renders ONLY from
-- Branding.CONFIG.displayName (§15.1/§15.3) — no literal game name in this
-- file. Owns, in one
-- "KrakenShopPanels" ScreenGui (DisplayOrder above KrakenHud's 10):
--
--   * Five dock-left panels — shop (Tracks A/B/C), charts (§5.2), daily
--     board (§9.2), museum collection (§8.3-8.4) and crew quarters (§4.4) —
--     plus the §7.3 "Dig Odds" panel. Every panel renders the FROZEN Shared
--     catalogs verbatim (§2.5: consumers invent no odds and no prices); the
--     server validates the same tables (§11.2) and this UI only requests.
--   * Open paths (§13.4: nothing auto-opens): right-edge context buttons
--     appear within 20 studs of a tagged stand (mirroring the §11.2
--     proximity gates), stand ProximityPrompts (QuestService's documented
--     QuestBoardPrompt seam, QuestService/init.luau:1175-1195, and Economy's stand
--     prompts) open their panel on Triggered, and HudController's daily chip
--     opens the board. One tap closes; the HUD counter stays visible.
--   * Buy rows: 64×64 px buy buttons right-aligned in ≥48 px rows, all
--     interactive content above the bottom-25% thumb zone (§13.1).
--   * Zero fake UI (§13.2): an unaffordable tap still responds — toast
--     "Need N more doubloons" + the counter flashes (via HudController);
--     out-of-range taps toast "Walk closer to the stand" instead of dying
--     silently server-side; maxed/owned rows are state labels, deliberately
--     not button-styled.
--   * §7.3 odds transparency: the dig-odds panel prints the island's
--     DIG_WEIGHTS table as exact percentages plus live pity counters
--     ("37/120 digs toward guaranteed", OQ-8 exact) from ProfileSync; the
--     museum panel shows all four island tables permanently (§7.3 step 3)
--     and the marked-site rule "Always yields an item" (§7.3 step 4).
--   * Board extras: streak row ("Streak: N days — tomorrow: +X") with the
--     §9.4 repair offer when one is open, and the OQ-6 tomorrow-preview row
--     computed with QuestService's exact §9.2 roll rule over boardDay + 1.
--   * M4 squad row (§5.1/§5.3 step 1): the board's fourth slot, rendered
--     from CrewQuestService's SquadQuestState `board = true` pushes; the
--     "requires 2+ crew" state is readable before commitment (no bait) and
--     the Take affordance fires AcceptSquadQuest — the server re-validates
--     everything (§12.5), so a solo tap fails silently (§5.6 step 3).
--   * M5 store panel (§8.2/§8.5): product rows rendered verbatim from the
--     frozen ProductCatalog (name, R$ price, type badge, grant + caps) —
--     unlimited-stock presentation, no timers and no urgency copy on any
--     shop item (§9.4). A buy tap ONLY prompts the native
--     MarketplaceService:PromptProductPurchase (§8.5 step 1: the client
--     never grants, prices, or owns purchase state); the server's
--     ProcessReceipt answers via ProfileSync (v3 fields, §12.4). Catalog
--     ids map to Roblox developer-product ids in PRODUCT_ROBUX_IDS below —
--     an unmapped product's tap responds with a toast, never a dead button.
--   * M5 odds board (§9.2/§9.3): the Captain's Cosmetic Crate odds table
--     (ordered, first-hit-wins, exact percentages) + live pity counters
--     ("Guaranteed Legendary within N rolls") from the server-truth
--     profile.pity — visible BEFORE any crate purchase surface: the only
--     buy affordance sits at the BOTTOM of this panel, one tap after the
--     store's crate row. The purchase row itself renders only when
--     CRATE.surfacedAtLaunch is true (§17 Q2 locked default: machinery
--     built, NOT surfaced at launch — off by default).
--   * M5 booster display (§8.3): real remaining time on an OWNED booster
--     (a 1 Hz refresh of a live label — §8.3.3: rendering an owned item's
--     true timer is honest, not manufactured urgency) + the weekly
--     purchase counter against BOOSTER_FINE_PRINT.maxPerWeek, which also
--     GATES the booster row's prompt (§8.3.5 cap: at 3/week the row is a
--     state label, never a button — the crate buy row's gate shape,
--     rendering from the server-synced counter).
--   * M5 wardrobe panel (§8.2/§10/§12.5): the owned-cosmetics grid with
--     equip taps firing EquipCosmetic(itemId, slot) — slots derived from
--     the frozen catalog, never client-invented; the Style Voucher count
--     + redemption rules (§9.2 non-currency compensation); and the VIP
--     surface (§10.1 perks + status, with a store jump when not owned).
--
-- No purchase logic here: taps fire PurchaseUpgrade / PurchaseChart /
-- HireCrewDay / DonateArtifact / RepairStreak (created ONLY by
-- main.server.lua, CONTRACT §4), prompt native Robux purchases (§8.5
-- step 1), or fire EquipCosmetic — and the server's answer arrives as
-- ProfileSync (+ DoubloonDelta for doubloon paths; NO purchase path ever
-- fires DoubloonDelta, §8.5 step 5). HudController plays the per-source
-- sound.

local CollectionService = game:GetService("CollectionService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local ProductCatalog = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProductCatalog"))
local Branding = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Branding"))
local LiveOpsConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LiveOpsConfig"))
local HudController = require(script.Parent:WaitForChild("HudController"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))
local Views = require(script:WaitForChild("Views"))

--------------------------------------------------------------------
-- Frozen catalogs (SPEC-M3 §2.5 — read verbatim, never restated). Read
-- through `any` so the module fails soft if a catalog is missing: the panels
-- degrade to a "catalog unavailable" state (QuestService's readiness
-- posture) instead of erroring the client.
--------------------------------------------------------------------

local CATALOGS: any = ProfileData
local SHOP_CATALOG: { [string]: any }? = CATALOGS.SHOP_CATALOG
local CHART_CATALOG: { [string]: any }? = CATALOGS.CHART_CATALOG
local CHART_LADDER: { string }? = CATALOGS.CHART_LADDER
local DAILY_QUEST_CATALOG: { [string]: any }? = CATALOGS.DAILY_QUEST_CATALOG
local TREASURE_CATALOG: { [string]: any }? = CATALOGS.TREASURE_CATALOG
local DIG_WEIGHTS: { [string]: any }? = CATALOGS.DIG_WEIGHTS
local PITY_REGISTRY: { [string]: any }? = CATALOGS.PITY_REGISTRY
local DAY_WAGES: { [string]: any }? = CATALOGS.DAY_WAGES

-- M5 frozen catalogs (SPEC-M4-M5-LiveOps §8/§9/§15 — read verbatim, same
-- fail-soft posture; the store/odds/wardrobe panels degrade to a state
-- header when missing). Branding.CONFIG.displayName is the ONE source of
-- the game's user-visible name (§15.1/§15.3 — no literal name below).
local M5_CATALOG: any = ProductCatalog
local PRODUCTS: { any }? = M5_CATALOG.PRODUCTS
local CRATE: any = M5_CATALOG.CRATE
local BOOSTER_FINE_PRINT: any = M5_CATALOG.BOOSTER_FINE_PRINT
local BRANDING: any = Branding
local OPS_CONFIG: any = LiveOpsConfig
local m5CatalogsReady = PRODUCTS ~= nil and CRATE ~= nil and BOOSTER_FINE_PRINT ~= nil

-- itemId → equip slot, built once from the frozen catalog only (§12.5
-- EquipCosmetic's slot must come from catalog truth — the client never
-- invents one). Covers the §8.2 cosmetic products AND the §9.2 crate odds
-- items. An owned cosmetic that is NOT in this index (e.g. an event-earned
-- item — LiveOpsConfig PARTICIPATION_REWARD carries no slot) renders as a
-- state row with no equip tap: fail-closed, zero fake UI (§13.2).
local COSMETIC_INDEX: { [string]: string } = {}
if PRODUCTS ~= nil then
	for _, product in PRODUCTS :: { any } do
		if type(product) == "table" and type(product.grant) == "table" and product.grant.kind == "cosmetic" then
			for _, item in product.grant.items :: { any } do
				if type(item) == "table" and type(item.itemId) == "string" and type(item.slot) == "string" then
					COSMETIC_INDEX[item.itemId] = item.slot
				end
			end
		end
	end
end
if CRATE ~= nil and type(CRATE.odds) == "table" then
	for _, entry in CRATE.odds :: { any } do
		if type(entry) == "table" and type(entry.itemId) == "string" and type(entry.slot) == "string" then
			COSMETIC_INDEX[entry.itemId] = entry.slot
		end
	end
end

--------------------------------------------------------------------
-- Tunables — TUNE HERE AT PLAYTEST
--------------------------------------------------------------------

-- Thumb-safe zone (mirrors HudController): every interactive element's
-- BOTTOM edge stays above the bottom 25% of the screen.
local THUMB_ZONE_FRACTION = 0.25
local THUMB_SAFE_MARGIN = 8 -- px extra clearance
-- Panel geometry: docked LEFT edge (§13.5 — never the steering zone), below
-- the counter/chip row, ending on the thumb-safe line. Dismissible in one
-- tap and never covering the HUD counter (§13.1).
local PANEL_WIDTH = 400 -- px
local PANEL_TOP_INSET = 64 -- px (clears the counter, top-left 10..46 — the
-- panel docks LEFT so the right-side daily chip at y 56..104 never fights it)
local PANEL_MARGIN = 8 -- px
local MIN_ROW_HEIGHT = 48 -- px (§13.1 row minimum)
local BUY_ROW_HEIGHT = 72 -- px (room for the 64x64 buy button)
local BUY_BUTTON_SIZE = 64 -- px (§13.1 standard)
local CLOSE_BUTTON_SIZE = 48 -- px (§13.1 minimum)
local OPEN_BUTTON_WIDTH = 160 -- px right-edge context buttons
local OPEN_BUTTON_HEIGHT = 48 -- px (§13.1 minimum)
local STATS_TEXT_SIZE = 15
-- Proximity mirrors of the §11.2 server gates (client-side honesty checks —
-- the server re-validates; this only keeps taps from dying silently):
local STAND_OPEN_DISTANCE = 20 -- studs (§11.2 stand columns)
local DIG_ODDS_DISTANCE = 8 -- studs (mirrors IslandService's dig prompt range)
local REPAIR_PROXIMITY_STUDS = 15 -- studs (mirrors QuestService's STREAK_REPAIR_PROXIMITY_STUDS, QuestService/init.luau:831)
-- Context poll cadence (s): mirrors HudController's 10 Hz context poll.
local CONTEXT_POLL_INTERVAL = 0.1
-- Counter-flash panel color feedback
local TOAST_FAIL_BG = Color3.fromRGB(96, 60, 40) -- warm brick (needs-doubloons)

-- M5 store rows are one notch taller than BUY_ROW_HEIGHT: the detail label
-- wraps the grant + caps fine print (§8.2 columns) over up to two lines.
local STORE_ROW_HEIGHT = 84 -- px -- TUNE HERE AT PLAYTEST (fits 2 wrapped lines)
local BOOSTER_TICK_SECONDS = 1 -- s between live booster-timer refreshes (§8.3.3
-- real-timer rendering; a slower tick renders stale seconds) -- TUNE HERE
local WEEKLY_CAP_FALLBACK = 3 -- §8.2/§9.2 verbatim fallback

--------------------------------------------------------------------
-- M5 display maps (ISLAND_DISPLAY precedent :427-438): closed-enum ids from
-- the frozen catalogs → presentation strings. Every VALUE here is a label,
-- never a price, an odd, or a cap — those render from ProductCatalog data.
--------------------------------------------------------------------

local PRODUCT_TYPE_BADGE = {
	cosmetic = "Cosmetic", -- §8.1.1
	booster = "Convenience", -- §8.1.2 (strictly capped, §8.3)
	convenience = "Convenience", -- §8.1.2
	vip = "Social", -- §8.1.3
	crate = "Crate", -- §9.1 (the game's only paid roll)
}

local COSMETIC_SLOT_DISPLAY = {
	hullWrap = "hull wrap",
	figurehead = "figurehead",
	sailEmblem = "sail emblem",
	avatarTitle = "avatar title", -- §8.1 names the class; no launch item equips it
	particleWake = "particle wake",
	crewSkin = "crew skin",
	nameplate = "nameplate",
}

local VIP_PERK_DISPLAY = {
	lounge = "Clubhouse lounge",
	horn = "Horn emote",
	firework = "Firework emote",
	banner = "Custom crew banner",
	storage = "+2 cosmetic storage slots",
}

local RARITY_DISPLAY = {
	common = "Common", -- §9.2 table order
	rare = "Rare",
	epic = "Epic",
	legendary = "Legendary",
	mythic = "Mythic",
}

-- os.date("!*t").wday order (1 = Sunday …) for the shared Friday 00:00 UTC
-- cap-reset clock (§8.3.2: LiveOpsConfig.EVENT_ROTATION is the single clock
-- source — the weekday/hour below are READ from that config, never restated).
local WEEKDAY_NAMES = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }

--------------------------------------------------------------------
-- Robux purchase mapping (§8.5 step 1 — the client can only PROMPT a native
-- MarketplaceService purchase). MarketplaceService needs the NUMERIC
-- developer-product id from the Creator Dashboard; the frozen ProductCatalog
-- ids above are server catalog ids and deliberately carry no Roblox number.
-- TUNE HERE AT CONFIG TIME: fill catalog id → developer-product id once the
-- products are registered on the dashboard. An unmapped id keeps its row
-- fully readable and its tap answers with a toast (§13.2: information,
-- never a dead button) — the mapping is config, so nothing else in this
-- file knows or invents a price or a product number.
--------------------------------------------------------------------

local PRODUCT_ROBUX_IDS: { [string]: number } = {
	-- hullWrapSingle = 000, -- fill from the Creator Dashboard
}

--------------------------------------------------------------------
-- Palette (UiKit nautical navy / warm gold / coral family)
local COLOR_PANEL = UiKit.Colors.NavyDark
local COLOR_ROW_BG = UiKit.Colors.NavyBase
local COLOR_GOLD_TEXT = UiKit.Colors.TextGold
local COLOR_TEXT = UiKit.Colors.TextPrimary
local COLOR_DIM_TEXT = UiKit.Colors.TextMuted
local COLOR_TEAL = UiKit.Colors.Teal
local COLOR_OWNED = UiKit.Colors.Emerald
local BG_TRANSPARENCY = 0.08

--------------------------------------------------------------------
-- Remote names (created ONLY by main.server.lua at boot; WaitForChild only)
--------------------------------------------------------------------

local REMOTES_FOLDER_NAME = "Remotes"
local remotesFolder: Instance? = nil
local remoteCache: { [string]: RemoteEvent } = {}

local function getRemote(name: string): RemoteEvent
	local cached = remoteCache[name]
	if cached == nil then
		if remotesFolder == nil then
			remotesFolder = ReplicatedStorage:WaitForChild(REMOTES_FOLDER_NAME)
		end
		cached = remotesFolder:WaitForChild(name) :: RemoteEvent
		remoteCache[name] = cached
	end
	return cached
end

--------------------------------------------------------------------
-- Module state
--------------------------------------------------------------------

local ShopController = {}

local initialized = false
local running = false
local connections: { RBXScriptConnection } = {}
local ownedInstances: { Instance } = {}

local latestProfile: any = nil -- raw ProfileSync payload (server truth)
-- M4 §5.3 step 1: the squad slot's pre-accept board row (validated slice of
-- CrewQuestService's `board = true` SquadQuestState push); nil until the
-- first push lands or when the squad layer is down (no row renders, §13.2).
local latestSquadBoardRow: any = nil
-- KEEP STABLE with CrewQuestService's board-row payload (its push switches
-- on these exact strings; the crew-HUD tracker chip keys off the unmarked
-- "active"/"completed"/"abandoned" quest payloads and ignores these).
local BOARD_ROW_AVAILABLE = "boardAvailable"
local BOARD_ROW_ACTIVE = "boardActive"
local BOARD_ROW_DONE = "boardDone"
-- M4 squad remotes (§12.5, created ONLY by main.server.lua). Bounded waits at
-- init (CrewQuestService's warn-and-degrade idiom :101-121) — a wiring gap
-- degrades the squad row, never hangs the boot.
local REMOTE_WAIT_TIMEOUT = 30
local acceptSquadQuestRemote: RemoteEvent? = nil
local squadBoardRemote: RemoteEvent? = nil
-- M5 §12.5 EquipCosmetic (wardrobe equip taps). Same bounded-wait posture:
-- a wiring gap degrades the equip taps to a toast, never hangs the boot.
local equipCosmeticRemote: RemoteEvent? = nil
local catalogsReady = SHOP_CATALOG ~= nil
	and CHART_CATALOG ~= nil
	and CHART_LADDER ~= nil
	and DAILY_QUEST_CATALOG ~= nil
	and TREASURE_CATALOG ~= nil
	and DIG_WEIGHTS ~= nil

local gui: ScreenGui? = nil
local backdropButton: TextButton? = nil
local panelFrame: Frame? = nil
local panelTitle: TextLabel? = nil
local panelBody: ScrollingFrame? = nil
local openPanelId: string? = nil
-- The dig site the odds panel was built from (siteId); nil for other panels.
local oddsSiteId: string? = nil
-- The DigSite pad currently in range (for the odds toggle), refreshed by
-- the context poll.
local contextDigSiteId: string? = nil
-- §9.4 step 5: the repair offer is "shown once, dismissible forever for that
-- day" — dismissing the board while the offer is up hides it for the day.
local repairDismissedDay = 0

-- Right-edge context buttons (visibility polled by proximity).
local openButtons: { [string]: TextButton } = {}
local oddsToggleButton: TextButton? = nil
-- M5 §8.3.3: the live booster-remaining label inside the open store panel.
-- Re-created on every renderStore; the 1 Hz tick only touches it while the
-- store panel is openPanelId (a stale ref after close is never written).
local boosterDetailLabel: TextLabel? = nil

--------------------------------------------------------------------
-- Small UI helpers (greybox primitives, HudController's idiom)
--------------------------------------------------------------------

local function makeCorner(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function makeLabel(parent: Instance, name: string): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.TextColor3 = COLOR_TEXT
	label.Font = Enum.Font.Gotham
	label.TextSize = 16
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = ""
	label.Active = false
	label.Parent = parent
	return label
end

-- One list row: detail text block on the left, a 64 px action slot on the
-- right (§13.1 right-aligned). Callers fill the slot with either a buy
-- button (interactive) or a state label (deliberately NOT button-styled).
local function makeRow(body: Instance, layoutOrder: number, height: number): Frame
	local row = Instance.new("Frame")
	row.Name = "Row"
	row.LayoutOrder = layoutOrder
	row.Size = UDim2.new(1, -8, 0, height)
	row.BackgroundColor3 = COLOR_ROW_BG
	row.BackgroundTransparency = BG_TRANSPARENCY
	makeCorner(row, 10)
	UiKit.addGradient(row, UiKit.Colors.NavyLight, UiKit.Colors.NavyDark, 90)
	UiKit.addStroke(row, UiKit.Colors.Outline, 2)
	row.Parent = body
	return row
end

-- 64×64 px buy button, right-aligned in the row (§13.1). Always interactive:
-- an unaffordable tap is handled by onBuyTap's toast + counter flash.
local function makeBuyButton(row: Frame, text: string, affordable: boolean): TextButton
	local button = UiKit.createPillButton(
		"BuyButton",
		text,
		if affordable then "primary" else "muted",
		UDim2.fromOffset(BUY_BUTTON_SIZE, BUY_BUTTON_SIZE)
	)
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -6, 0.5, 0)
	button.TextSize = 14
	button.Parent = row
	return button
end

-- Right-aligned state chip for owned/maxed rows (§13.2: looks like a label,
-- not a dead button).
local function makeStateChip(row: Frame, text: string, color: Color3): TextLabel
	local chip = Instance.new("TextLabel")
	chip.Name = "StateChip"
	chip.AnchorPoint = Vector2.new(1, 0.5)
	chip.Position = UDim2.new(1, -6, 0.5, 0)
	chip.Size = UDim2.fromOffset(BUY_BUTTON_SIZE + 24, MIN_ROW_HEIGHT - 8)
	chip.BackgroundColor3 = COLOR_PANEL
	chip.BackgroundTransparency = 0.45
	chip.TextColor3 = color
	chip.Font = Enum.Font.GothamBold
	chip.TextSize = 15
	chip.Text = text
	chip.Active = false
	chip.Selectable = false
	makeCorner(chip, 10)
	chip.Parent = row
	return chip
end

local function makeSectionHeader(body: Instance, layoutOrder: number, text: string)
	local header = makeLabel(body, "SectionHeader")
	header.LayoutOrder = layoutOrder
	header.Size = UDim2.new(1, -8, 0, 26)
	header.TextColor3 = COLOR_GOLD_TEXT
	header.Font = Enum.Font.GothamBold
	header.TextSize = 17
	header.Text = text
end

--------------------------------------------------------------------
-- Profile access helpers (fail-soft: every field may be absent pre-sync or
-- on a malformed payload — §5.1 posture)
--------------------------------------------------------------------

local function getDoubloons(): number
	local value = if latestProfile ~= nil then (latestProfile :: any).doubloons else nil
	return if type(value) == "number" and value >= 0 then value else 0
end

local function getUpgradeField(field: string, fallback: number): number
	if latestProfile == nil then
		return fallback
	end
	local upgrades = (latestProfile :: any).upgrades
	local value = if type(upgrades) == "table" then upgrades[field] else nil
	return if type(value) == "number" then value else fallback
end

-- §2.2 defaults for the upgrade fields this UI reads (mirror newProfile()'s).
local UPGRADE_DEFAULTS = {
	boatTier = 1,
	sailsTier = 0,
	cannonTier = 0,
	ramTier = 0,
	dockTier = 1,
	museumWing = 0,
	crewQuarters = 0,
	crewLevel = 0,
}

local function getUpgradeTier(field: string): number
	return getUpgradeField(field, UPGRADE_DEFAULTS[field] or 0)
end

-- Top-level numeric profile fields (streakDays / lastActiveDay — CONTRACT §1,
-- NOT under upgrades).
local function getTopNumber(field: string): number
	local value = if latestProfile ~= nil then (latestProfile :: any)[field] else nil
	return if type(value) == "number" then value else 0
end

-- upgrades.figurehead is the §2.2 STRING field ("none" | figurehead id).
local function getUpgradeString(field: string, fallback: string): string
	if latestProfile == nil then
		return fallback
	end
	local upgrades = (latestProfile :: any).upgrades
	local value = if type(upgrades) == "table" then upgrades[field] else nil
	return if type(value) == "string" then value else fallback
end

-- §9.1 day convention: the real UTC day, same as QuestService's math.
local function utcToday(): number
	return math.floor(os.time() / 86400)
end

local function getSetField(setName: string, key: string): boolean
	if latestProfile == nil then
		return false
	end
	local set = (latestProfile :: any)[setName]
	if type(set) ~= "table" then
		return false
	end
	return (set :: { [string]: any })[key] == true
end

-- Held count of one itemId from the server-truth inventory (array of
-- {itemId, count}, CONTRACT §1 shape).
local function getHeldCount(itemId: string): number
	if latestProfile == nil then
		return 0
	end
	local inventory = (latestProfile :: any).treasureInventory
	if type(inventory) ~= "table" then
		return 0
	end
	for _, stack in inventory :: { any } do
		if type(stack) == "table" and stack.itemId == itemId and type(stack.count) == "number" then
			return stack.count
		end
	end
	return 0
end

local function getDayField(path: { string }): number
	local cursor: any = latestProfile
	for _, key in path do
		if type(cursor) ~= "table" then
			return 0
		end
		cursor = cursor[key]
	end
	return if type(cursor) == "number" then cursor else 0
end

--------------------------------------------------------------------
-- M5 profile access (schema v3 fields, ProfileData §12.4 — every field may
-- be absent pre-sync or on an older payload; fail-soft defaults match
-- DEFAULT_PROFILE exactly, never a plausible-looking guess).
--------------------------------------------------------------------

-- Top-level v3 numeric fields (boosterActiveUntil / boostersThisWeek /
-- cratesThisWeek / styleVouchers / lastSeen).
local function getM5Number(field: string): number
	local value = if latestProfile ~= nil then (latestProfile :: any)[field] else nil
	return if type(value) == "number" and value >= 0 then value else 0
end

local function getVip(): boolean
	local value = if latestProfile ~= nil then (latestProfile :: any).vip else nil
	return value == true
end

-- ownedCosmetics itemIds as a set (array of {itemId, acquiredAt}, §12.4).
local function getOwnedCosmeticSet(): { [string]: boolean }
	local owned: { [string]: boolean } = {}
	if latestProfile ~= nil then
		local list = (latestProfile :: any).ownedCosmetics
		if type(list) == "table" then
			for _, entry in list :: { any } do
				if type(entry) == "table" and type(entry.itemId) == "string" then
					owned[entry.itemId] = true
				end
			end
		end
	end
	return owned
end

-- equippedCosmetics as slot → itemId (array of {slot, itemId}, §12.4).
local function getEquippedMap(): { [string]: string }
	local equipped: { [string]: string } = {}
	if latestProfile ~= nil then
		local list = (latestProfile :: any).equippedCosmetics
		if type(list) == "table" then
			for _, entry in list :: { any } do
				if type(entry) == "table" and type(entry.slot) == "string" and type(entry.itemId) == "string" then
					equipped[entry.slot] = entry.itemId
				end
			end
		end
	end
	return equipped
end

-- §9.3 crate pity counters (profile.pity, distinct from pityCounters §7.4).
local function getPityField(field: string): number
	if latestProfile == nil then
		return 0
	end
	local pity = (latestProfile :: any).pity
	local value = if type(pity) == "table" then pity[field] else nil
	return if type(value) == "number" and value >= 0 then value else 0
end

--------------------------------------------------------------------
-- M5 display helpers (all values derived from frozen config data — no
-- invented prices, odds, or cap numbers)
--------------------------------------------------------------------

-- Exact percentages for the odds boards (§9.2 "exact percentages" posture,
-- same as renderOddsTable's dig-odds math): 0.6 → "60%", 0.049 → "4.9%".
local function formatPercent(weight: number): string
	local pct = weight * 100
	if math.abs(pct - math.floor(pct)) < 1e-9 then
		return string.format("%d%%", math.floor(pct + 0.5))
	end
	local text = string.format("%.3f", pct)
	text = text:gsub("0+$", "")
	text = text:gsub("%.$", "")
	return text .. "%"
end

-- §8.3.3 real remaining time, M:SS below an hour, H:MM:SS beyond (boosters
-- never stack — buying while active EXTENDS by 60 min, §8.3.4 — so an
-- owned timer can legitimately exceed one hour).
local function formatRemaining(seconds: number): string
	local total = math.max(0, math.floor(seconds))
	local hours = math.floor(total / 3600)
	local minutes = math.floor((total % 3600) / 60)
	local secs = total % 60
	if hours > 0 then
		return string.format("%d:%02d:%02d", hours, minutes, secs)
	end
	return string.format("%d:%02d", minutes, secs)
end

-- The shared weekly-cap reset schedule (§8.3.2), rendered from
-- LiveOpsConfig.EVENT_ROTATION — the SAME clock as the events (§9.2 crate
-- cap). A factual schedule statement, never a countdown (§9.4).
local function capResetText(): string
	local rotation = OPS_CONFIG.EVENT_ROTATION
	-- The +1 mirrors the servers' ANCHOR_WDAY_LUA correction (Monetization-
	-- Service/LiveOpsService): LiveOpsConfig's rotationWeekdayUtc is 1=Sunday
	-- numbering whose "5 -- Friday" row means Friday only after the +1 Lua
	-- wday shift — without it this renders "Thursday" (M4 carried finding).
	local weekday = if type(rotation) == "table" and type(rotation.rotationWeekdayUtc) == "number"
		then rotation.rotationWeekdayUtc + 1
		else 6
	local hour = if type(rotation) == "table" and type(rotation.rotationHourUtc) == "number"
		then rotation.rotationHourUtc
		else 0
	local dayName = WEEKDAY_NAMES[((weekday - 1) % 7) + 1] or "Friday"
	return string.format("resets %s %02d:00 UTC", dayName, hour)
end

-- §8.2 cap column as a fine-print suffix, derived from the frozen caps
-- table (nil fields produce no text — the cap does not apply).
local function capNote(caps: any): string
	if type(caps) ~= "table" then
		return ""
	end
	local notes: { string } = {}
	if type(caps.maxPerWeek) == "number" then
		table.insert(notes, string.format("max %d per week", caps.maxPerWeek))
	end
	if type(caps.maxPerAccount) == "number" then
		table.insert(notes, string.format("max %d per account", caps.maxPerAccount))
	end
	if type(caps.maxPerBoat) == "number" then
		table.insert(notes, string.format("max %d per boat", caps.maxPerBoat))
	end
	if type(caps.maxActive) == "number" then
		table.insert(notes, string.format("max %d active", caps.maxActive))
	end
	if #notes == 0 then
		return ""
	end
	return " · " .. table.concat(notes, " · ")
end

-- §8.2 grant column as a human line, derived from the frozen grant table.
local function grantSummary(grant: any): string
	if type(grant) ~= "table" then
		return ""
	end
	local kind = grant.kind
	if kind == "cosmetic" and type(grant.items) == "table" then
		local items = grant.items :: { any }
		if #items == 1 and type(items[1]) == "table" then
			local slotDisplay = COSMETIC_SLOT_DISPLAY[items[1].slot] or items[1].slot or "?"
			return string.format("%s (%s)", items[1].itemId, slotDisplay)
		end
		local slots: { string } = {}
		for _, item in items do
			if type(item) == "table" and type(item.slot) == "string" then
				table.insert(slots, COSMETIC_SLOT_DISPLAY[item.slot] or item.slot)
			end
		end
		return string.format("%d× %s", #items, table.concat(slots, "/"))
	elseif kind == "booster" then
		return string.format(
			"×%g doubloon gains for %d min",
			grant.multiplier or 1,
			math.floor((grant.durationSeconds or 0) / 60)
		)
	elseif kind == "extraStorage" then
		return string.format("%d → %d slots", grant.baseSlots or 0, (grant.baseSlots or 0) + (grant.slotDelta or 0))
	elseif kind == "quickTravelWhistle" then
		return string.format("dock→harbor recall · %d s cooldown", grant.cooldownSeconds or 0)
	elseif kind == "vip" then
		local perks = if type(grant.perks) == "table" then #grant.perks else 0
		local whistle = if grant.includesQuickTravelWhistle == true then " + quick-travel whistle" else ""
		return string.format("%d perks%s", perks, whistle)
	elseif kind == "crate" then
		return "1 roll of the published odds below"
	end
	return ""
end

-- §15.3: the game name renders ONLY from Branding.CONFIG.displayName. A
-- missing Branding module leaves the title blank (a name may never be
-- hardcoded here — §15.1).
local function brandingDisplayName(): string
	local config = BRANDING.CONFIG
	if type(config) == "table" and type(config.displayName) == "string" then
		return config.displayName
	end
	warn("[ShopController] Branding.CONFIG missing — panel title renders blank (§15.1)")
	return ""
end

-- §8.5 step 1: prompt the native purchase. The client NEVER grants, prices,
-- or owns purchase state; the server's ProcessReceipt answers via
-- ProfileSync. An unmapped developer-product id answers with a toast —
-- the row stays informative, never dead (§13.2).
local function promptPurchase(product: any)
	local robuxId = PRODUCT_ROBUX_IDS[product.id]
	if type(robuxId) ~= "number" or robuxId <= 0 then
		HudController.showToast("Purchase not configured yet — the developer-product id is pending", TOAST_FAIL_BG)
		return
	end
	MarketplaceService:PromptProductPurchase(Players.LocalPlayer, robuxId)
end

-- §12.5 EquipCosmetic: fire exactly (itemId, slot), slot from the frozen
-- catalog index (never client-invented). The server re-validates ownership
-- and the closed slot enum; unwired remote → toast, not a dead tap.
local function equipCosmetic(itemId: string, slot: string)
	local remote = equipCosmeticRemote
	if remote == nil then
		HudController.showToast("Wardrobe is not wired yet — EquipCosmetic remote missing", TOAST_FAIL_BG)
		return
	end
	remote:FireServer(itemId, slot)
end

--------------------------------------------------------------------
-- Client mirrors of server-side presentation math (display only — the
-- server re-derives everything it validates)
--------------------------------------------------------------------

-- §9.2 step 2 roll mirror for the OQ-6 tomorrow-preview row: pools per slot,
-- SORTED exactly like QuestService (QuestService/init.luau:274-287), picked
-- by pool[(dayNumber % #pool) + 1]. KEEP IN SYNC with QuestService's pools.
local SLOT_ORDER = { "easy", "medium", "hard" }
local previewPools: { [string]: { string } } = { easy = {}, medium = {}, hard = {} }
if DAILY_QUEST_CATALOG ~= nil then
	for questId, def in DAILY_QUEST_CATALOG :: { [string]: any } do
		local pool = previewPools[def.slot]
		if pool ~= nil then
			table.insert(pool, questId)
		end
	end
	for _, pool in previewPools do
		table.sort(pool)
	end
end

local function rollBoardForDay(dayNumber: number): { string }
	local board: { string } = {}
	for _, slot in SLOT_ORDER do
		local pool = previewPools[slot]
		if #pool > 0 then
			table.insert(board, pool[(dayNumber % #pool) + 1])
		end
	end
	return board
end

-- §9.4 ladder mirror for the "tomorrow's reward" readout — KEEP IN SYNC with
-- QuestService STREAK_LADDER (QuestService/init.luau:159-166).
local STREAK_LADDER: { [number]: number } = { [2] = 25, [3] = 40, [4] = 55, [5] = 75, [6] = 100, [7] = 150 }
local LADDER_FLAT_MIN = 8
local LADDER_FLAT_REWARD = 150

local function ladderRewardFor(newStreakDays: number): number?
	if newStreakDays >= LADDER_FLAT_MIN then
		return LADDER_FLAT_REWARD
	end
	return STREAK_LADDER[newStreakDays]
end

-- §9.4 step 5 repair cost curve (OQ-3 locked default) — mirrors
-- QuestService's REPAIR_* constants; the server re-validates the exact cost.
local function repairCostFor(previousStreak: number): number
	return math.min(300, math.max(50, 25 * previousStreak)) -- TUNE HERE AT PLAYTEST
end

-- §6.2 roster names (display only) and the representative DIG_WEIGHTS site
-- per island — per-island tables are shared instances (World builder), so
-- one representative reads the whole island's table.
local ISLAND_DISPLAY = {
	cherry_blossom = "Cherry Blossom",
	desert = "Desert",
	jungle = "Jungle",
	burnt = "Burnt",
}
local ISLAND_ODDS_SITE = {
	cherry_blossom = "cherry_blossom",
	desert = "desert_wreck_a",
	jungle = "jungle_ruin_a",
	burnt = "burnt_village_a",
}

--------------------------------------------------------------------
-- Stats line per track (reads the frozen `stats` fields verbatim, §4)
--------------------------------------------------------------------

local function statsLine(upgradeId: string, stats: any): string
	if type(stats) ~= "table" then
		return ""
	end
	if upgradeId == "boatTier" then
		return string.format("Speed %d · Hull %d HP", stats.speed or 0, stats.hullHp or 0)
	elseif upgradeId == "sailsTier" then
		return string.format("Speed +%d%%", stats.speedBonusPercent or 0)
	elseif upgradeId == "cannonTier" then
		return string.format("Damage %d · Reload %.1fs", stats.damage or 0, stats.reloadSeconds or 0)
	elseif upgradeId == "ramTier" then
		return string.format("Ram %d · Self-damage %d%%", stats.ramDamage or 0, stats.selfDamagePercent or 0)
	elseif upgradeId == "dockTier" then
		return string.format("Slots %d · Recall %ds", stats.mooringSlots or 0, stats.recallCooldownSeconds or 0)
	elseif upgradeId == "museumWing" then
		local plinth = if (stats.centerpiecePlinth or 0) > 0 then " + plinth" else ""
		return string.format("%d display slots%s", stats.displaySlots or 0, plinth)
	elseif upgradeId == "crewQuarters" then
		return string.format("NPC cap %d", stats.npcCap or 0)
	elseif upgradeId == "crewLevel" then
		return string.format(
			"Roster %d — %d patcher(s), %d gunner(s)",
			stats.rosterSize or 0,
			stats.patchers or 0,
			stats.gunners or 0
		)
	end
	return "Cosmetic only" -- figurehead variants carry empty stats (§4.1)
end

local function upgradeTitle(upgradeId: string, tier: number): string
	local names: { [string]: string } = {
		boatTier = "Hull",
		sailsTier = "Sails",
		cannonTier = "Cannon",
		ramTier = "Ram",
		dockTier = "Dock",
		museumWing = "Museum wing",
		crewQuarters = "Crew quarters",
		crewLevel = "Crew level",
	}
	return string.format("%s T%d", names[upgradeId] or upgradeId, tier)
end

--------------------------------------------------------------------
-- Panel body renderers (rebuild the scroll body in place; re-run on open
-- and on every ProfileSync while the panel is visible)
--------------------------------------------------------------------

local function clearBody()
	local body = panelBody
	if body == nil then
		return
	end
	body:ClearAllChildren()
end

local function formatPrice(cost: number): string
	return string.format("Buy\n%d", cost)
end

-- Shared unaffordable-tap feedback (§13.2): toast + counter flash, then the
-- request still fires — the server is the authority; the feedback is honest
-- about the balance as synced.
local function onBuyTap(cost: number, standTag: string, fire: () -> ())
	if cost > getDoubloons() then
		HudController.showToast(string.format("Need %d more doubloons", cost - getDoubloons()), TOAST_FAIL_BG)
		HudController.flashCounter()
		return
	end
	-- §11.2 proximity mirror: keep the tap honest when the panel stayed open
	-- after walking away (server rejects out-of-range silently).
	local character = Players.LocalPlayer.Character
	local pivot = if character ~= nil then character:GetPivot() else nil
	if pivot == nil then
		HudController.showToast("Walk closer to the stand", TOAST_FAIL_BG)
		return
	end
	local nearest: BasePart? = nil
	local nearestDistance = math.huge
	for _, inst in CollectionService:GetTagged(standTag) do
		if inst:IsA("BasePart") then
			local distance = (pivot.Position - inst.Position).Magnitude
			if distance < nearestDistance then
				nearestDistance = distance
				nearest = inst
			end
		end
	end
	if nearest == nil or nearestDistance > STAND_OPEN_DISTANCE then
		HudController.showToast("Walk closer to the stand", TOAST_FAIL_BG)
		return
	end
	fire()
end

-- Ladder rows for one SHOP_CATALOG upgrade (§4). Shows only the next tier —
-- server validates next-tier-only (§11.2); earlier tiers are owned history.
local function renderLadderRows(body: Instance, layoutOrder: number, upgradeId: string, standTag: string): number
	local shop = SHOP_CATALOG
	if shop == nil or shop[upgradeId] == nil then
		return layoutOrder
	end
	local entry = shop[upgradeId]
	local tiers = entry.tiers
	if type(tiers) ~= "table" then
		return layoutOrder
	end
	local current = getUpgradeTier(upgradeId)
	for _, tierRow in tiers :: { any } do
		if type(tierRow) == "table" and tierRow.tier == current + 1 then
			layoutOrder += 1
			local cost = tierRow.cost or 0
			local row = makeRow(body, layoutOrder, BUY_ROW_HEIGHT)
			local title = makeLabel(row, "Title")
			title.Position = UDim2.fromOffset(10, 8)
			title.Size = UDim2.new(1, -90, 0, 20)
			title.Font = Enum.Font.GothamBold
			title.Text = upgradeTitle(upgradeId, tierRow.tier or (current + 1))
			local detail = makeLabel(row, "Detail")
			detail.Position = UDim2.fromOffset(10, 32)
			detail.Size = UDim2.new(1, -90, 0, 34)
			detail.TextSize = STATS_TEXT_SIZE
			detail.TextColor3 = COLOR_DIM_TEXT
			detail.Text = string.format("%s  —  %d doubloons", statsLine(upgradeId, tierRow.stats), cost)
			local button = makeBuyButton(row, formatPrice(cost), cost <= getDoubloons())
			button.Activated:Connect(function()
				onBuyTap(cost, standTag, function()
					getRemote("PurchaseUpgrade"):FireServer(upgradeId)
				end)
			end)
			break -- next tier only (§11.2 next-tier-only ordering)
		end
	end
	return layoutOrder
end

-- Maxed state for a ladder whose next tier doesn't exist.
local function ladderIsMaxed(upgradeId: string): boolean
	local shop = SHOP_CATALOG
	if shop == nil or shop[upgradeId] == nil then
		return true
	end
	local tiers = shop[upgradeId].tiers
	if type(tiers) ~= "table" then
		return true
	end
	local current = getUpgradeTier(upgradeId)
	for _, tierRow in tiers :: { any } do
		if type(tierRow) == "table" and tierRow.tier == current + 1 then
			return false
		end
	end
	return true
end

local function renderMaxedRow(body: Instance, layoutOrder: number, upgradeId: string): number
	layoutOrder += 1
	local row = makeRow(body, layoutOrder, MIN_ROW_HEIGHT)
	local title = makeLabel(row, "Title")
	title.Position = UDim2.fromOffset(10, 0)
	title.Size = UDim2.new(1, -110, 1, 0)
	title.Font = Enum.Font.GothamBold
	title.TextColor3 = COLOR_OWNED
	title.Text = string.format("%s — maxed", upgradeTitle(upgradeId, getUpgradeTier(upgradeId)))
	makeStateChip(row, "MAX", COLOR_OWNED)
	return layoutOrder
end

local function renderShop(body: Instance)
	local order = 0
	-- M5 nav (§8.2/§16): the Robux surfaces have no world stand in this
	-- build, so they are reachable one tap from the harbor shop panel — and
	-- a future MarketStand / WardrobeStand tag lights the right-edge context
	-- buttons via TAG_TO_PANEL (§13.4's proximity idiom, no auto-open).
	order += 1
	local storeNav = makeRow(body, order, MIN_ROW_HEIGHT)
	local storeNavTitle = makeLabel(storeNav, "Title")
	storeNavTitle.Position = UDim2.fromOffset(10, 0)
	storeNavTitle.Size = UDim2.new(1, -90, 1, 0)
	storeNavTitle.Font = Enum.Font.GothamBold
	storeNavTitle.Text = "Captain's Store — Robux items (§8.2)"
	local storeNavButton = makeBuyButton(storeNav, "Open", true)
	storeNavButton.Activated:Connect(function()
		ShopController.open("store")
	end)
	order += 1
	local wardrobeNav = makeRow(body, order, MIN_ROW_HEIGHT)
	local wardrobeNavTitle = makeLabel(wardrobeNav, "Title")
	wardrobeNavTitle.Position = UDim2.fromOffset(10, 0)
	wardrobeNavTitle.Size = UDim2.new(1, -90, 1, 0)
	wardrobeNavTitle.Font = Enum.Font.GothamBold
	wardrobeNavTitle.Text = "Wardrobe — cosmetics, vouchers, VIP (§12.5)"
	local wardrobeNavButton = makeBuyButton(wardrobeNav, "Open", true)
	wardrobeNavButton.Activated:Connect(function()
		ShopController.open("wardrobe")
	end)
	makeSectionHeader(body, order, "Track A — Boat (§4.1)")
	order += 1
	if ladderIsMaxed("boatTier") then
		order = renderMaxedRow(body, order, "boatTier")
	else
		order = renderLadderRows(body, order, "boatTier", "ShopStand")
	end
	if ladderIsMaxed("sailsTier") then
		order = renderMaxedRow(body, order, "sailsTier")
	else
		order = renderLadderRows(body, order, "sailsTier", "ShopStand")
	end
	-- Figureheads (§4.1): cosmetic only, owned set + equipped field (§2.2).
	local shop = SHOP_CATALOG
	if shop ~= nil and type(shop.figurehead) == "table" then
		for _, variant in (shop.figurehead.variants or {}) :: { any } do
			if type(variant) == "table" and type(variant.id) == "string" and variant.id ~= "none" then
				order += 1
				local owned = getSetField("figureheadsOwned", variant.id)
				local isEquipped = getUpgradeString("figurehead", "none") == variant.id
				local cost = variant.cost or 0
				local row = makeRow(body, order, BUY_ROW_HEIGHT)
				local title = makeLabel(row, "Title")
				title.Position = UDim2.fromOffset(10, 8)
				title.Size = UDim2.new(1, -90, 0, 20)
				title.Font = Enum.Font.GothamBold
				title.Text = "Figurehead: " .. variant.id
				local detail = makeLabel(row, "Detail")
				detail.Position = UDim2.fromOffset(10, 32)
				detail.Size = UDim2.new(1, -90, 0, 34)
				detail.TextSize = STATS_TEXT_SIZE
				detail.TextColor3 = COLOR_DIM_TEXT
				detail.Text = if owned and isEquipped
					then "Equipped — cosmetic only"
					else "Cosmetic only — no stats"
				if owned then
					makeStateChip(
						row,
						if isEquipped then "Equipped" else "Owned",
						if isEquipped then COLOR_OWNED else COLOR_GOLD_TEXT
					)
				else
					local button = makeBuyButton(row, formatPrice(cost), cost <= getDoubloons())
					button.Activated:Connect(function()
						onBuyTap(cost, "ShopStand", function()
							getRemote("PurchaseUpgrade"):FireServer(variant.id :: string)
						end)
					end)
				end
			end
		end
	end
	makeSectionHeader(body, order, "Track B — Combat (§4.2)")
	order += 1
	for _, upgradeId in { "cannonTier", "ramTier" } do
		if ladderIsMaxed(upgradeId) then
			order = renderMaxedRow(body, order, upgradeId)
		else
			order = renderLadderRows(body, order, upgradeId, "ShopStand")
		end
	end
	makeSectionHeader(body, order, "Track C — Harbor (§4.3)")
	order += 1
	for _, upgradeId in { "dockTier", "museumWing", "crewQuarters" } do
		if ladderIsMaxed(upgradeId) then
			order = renderMaxedRow(body, order, upgradeId)
		else
			order = renderLadderRows(body, order, upgradeId, "ShopStand")
		end
	end
end

local function chartDisplayName(chartId: string): string
	local charts = CHART_CATALOG
	local islandId = if charts ~= nil and charts[chartId] ~= nil then charts[chartId].islandId else nil
	return string.format("%s Chart", ISLAND_DISPLAY[islandId] or chartId)
end

-- §13.3's exact requirement text, shared with CompassController's locked
-- markers: "Needs <Chart> + <N>× <Key Item>" (key part only when the frozen
-- catalog carries a keyItemId).
local function chartRequirementText(chartId: string): string
	local charts = CHART_CATALOG
	local def = if charts ~= nil then charts[chartId] else nil
	if def == nil then
		return "Needs " .. chartDisplayName(chartId)
	end
	local text = "Needs " .. chartDisplayName(chartId)
	if type(def.keyItemId) == "string" then
		local treasure = TREASURE_CATALOG
		local keyName = def.keyItemId :: string
		if treasure ~= nil and treasure[keyName] ~= nil then
			keyName = treasure[keyName].displayName or keyName
		end
		local count = if type(def.keyItemCount) == "number" then def.keyItemCount else 1
		text = string.format("%s + %d× %s", text, count, keyName)
	end
	return text
end

local function renderCharts(body: Instance)
	local order = 0
	makeSectionHeader(body, order, "Island charts (§5.2)")
	order += 1
	local charts = CHART_CATALOG
	local ladder = CHART_LADDER
	if charts == nil or ladder == nil then
		makeSectionHeader(body, order, "Chart catalog unavailable")
		return
	end
	local priorOwned = true
	for _, chartId in ladder :: { string } do
		order += 1
		local def = charts[chartId]
		local owned = getSetField("mapsOwned", chartId)
		local row = makeRow(body, order, BUY_ROW_HEIGHT)
		local title = makeLabel(row, "Title")
		title.Position = UDim2.fromOffset(10, 8)
		title.Size = UDim2.new(1, -90, 0, 20)
		title.Font = Enum.Font.GothamBold
		title.Text = chartDisplayName(chartId)
		local detail = makeLabel(row, "Detail")
		detail.Position = UDim2.fromOffset(10, 32)
		detail.Size = UDim2.new(1, -90, 0, 34)
		detail.TextSize = STATS_TEXT_SIZE
		detail.TextColor3 = COLOR_DIM_TEXT
		if owned then
			detail.Text = "Chart owned — island unlocked"
		else
			local keyText = chartRequirementText(chartId):gsub("^Needs ", "Requires ")
			detail.Text = string.format("%d doubloons · %s", def.cost or 0, keyText)
		end
		if owned then
			makeStateChip(row, "Owned", COLOR_OWNED)
			priorOwned = true
		elseif priorOwned then
			-- §5.1 step 2's soft onboarding gate: the Desert Chart (and by
			-- ladder order every chart) needs ≥ 1 dig anywhere first.
			local stats = if latestProfile ~= nil then (latestProfile :: any).stats else nil
			local digs = if type(stats) == "table" and type(stats.digs) == "number" then stats.digs else 0
			local cost = def.cost or 0
			local button = makeBuyButton(row, formatPrice(cost), cost <= getDoubloons() and digs >= 1)
			button.Activated:Connect(function()
				if digs < 1 then
					HudController.showToast("Dig once anywhere to open the map tier", TOAST_FAIL_BG)
					return
				end
				onBuyTap(cost, "CartographerStand", function()
					getRemote("PurchaseChart"):FireServer(chartId)
				end)
			end)
			priorOwned = false
		else
			-- Ladder order not reached: state label, not a button (§13.2).
			makeStateChip(row, "Locked", COLOR_DIM_TEXT)
		end
	end
end

local function renderBoard(body: Instance)
	local order = 0
	local daily = if latestProfile ~= nil then (latestProfile :: any).daily else nil
	local questIds: { string } = {}
	if type(daily) == "table" and type(daily.questIds) == "table" then
		for _, questId in daily.questIds :: { any } do
			if type(questId) == "string" then
				table.insert(questIds, questId)
			end
		end
	end
	makeSectionHeader(body, order, "Today's quests (§9.2)")
	order += 1
	local catalog = DAILY_QUEST_CATALOG
	if #questIds == 0 then
		local label = makeLabel(body, "BoardEmpty")
		label.LayoutOrder = order
		label.Size = UDim2.new(1, -8, 0, 30)
		label.Text = if catalogsReady
			then "No board synced yet — visit again in a moment"
			else "Daily catalog unavailable"
		order += 1
	elseif catalog == nil then
		makeSectionHeader(body, order, "Daily catalog unavailable")
		order += 1
	else
		for index, questId in questIds do
			local def = catalog[questId]
			order += 1
			local row = makeRow(body, order, BUY_ROW_HEIGHT)
			local title = makeLabel(row, "Title")
			title.Position = UDim2.fromOffset(10, 8)
			title.Size = UDim2.new(1, -90, 0, 20)
			title.Font = Enum.Font.GothamBold
			title.Text = if type(def) == "table" and type(def.objective) == "string" then def.objective else questId
			local detail = makeLabel(row, "Detail")
			detail.Position = UDim2.fromOffset(10, 32)
			detail.Size = UDim2.new(1, -90, 0, 34)
			detail.TextSize = STATS_TEXT_SIZE
			detail.TextColor3 = COLOR_DIM_TEXT
			local reward = if type(def) == "table" and type(def.reward) == "number" then def.reward else 0
			local progress = 0
			if type(daily) == "table" and type(daily.progress) == "table" then
				local value = (daily.progress :: { [string]: any })[questId]
				if type(value) == "number" then
					progress = value
				end
			end
			-- Completion marker: claimed[questId] == true (the reward
			-- auto-grants server-side; there is no claim button, §9.2 step 5).
			local claimed = false
			if type(daily) == "table" and type(daily.claimed) == "table" then
				claimed = (daily.claimed :: { [string]: any })[questId] == true
			end
			detail.Text = if claimed
				then string.format("Complete — +%d doubloons", reward)
				else string.format("Reward %d doubloons · progress %d", reward, progress)
			if claimed then
				makeStateChip(row, "Done", COLOR_OWNED)
			else
				makeStateChip(row, string.format("%d/3", index), COLOR_DIM_TEXT)
			end
		end
	end

	-- M4 squad slot (§5.1): the board's fourth row, rendered ONLY from the
	-- server's `board = true` SquadQuestState push (latestSquadBoardRow) — no
	-- row while the squad layer is down or before the first push (zero fake
	-- UI, §13.2). The "requires 2+ crew" state is readable before commitment
	-- (§5.3 step 1 — no bait, PROTOCOL §2.2 spirit). Take fires
	-- AcceptSquadQuest(questId); the server re-validates payload, catalog id,
	-- at-board proximity and the ≥2-human crew (§12.5), so an unmet tap dies
	-- silently server-side (§5.6 step 3 negative test, PROTOCOL §5.1) — the
	-- row's requirement text is the up-front honesty, never a client claim.
	if latestSquadBoardRow ~= nil then
		local squad = latestSquadBoardRow
		order += 1
		local squadRow = makeRow(body, order, BUY_ROW_HEIGHT)
		local squadTitle = makeLabel(squadRow, "Title")
		squadTitle.Position = UDim2.fromOffset(10, 8)
		squadTitle.Size = UDim2.new(1, -90, 0, 20)
		squadTitle.Font = Enum.Font.GothamBold
		squadTitle.Text = "Squad — " .. squad.objective
		local squadDetail = makeLabel(squadRow, "Detail")
		squadDetail.Position = UDim2.fromOffset(10, 32)
		squadDetail.Size = UDim2.new(1, -90, 0, 34)
		squadDetail.TextSize = STATS_TEXT_SIZE
		squadDetail.TextColor3 = COLOR_DIM_TEXT
		if squad.state == BOARD_ROW_AVAILABLE then
			squadDetail.Text =
				string.format("Reward %d doubloons each · requires %d+ crew aboard", squad.payoutEach, squad.minCrew)
			local takeButton = makeBuyButton(squadRow, "Take", true)
			takeButton.Activated:Connect(function()
				local remote = acceptSquadQuestRemote
				if remote == nil then
					return -- unwired remote (module-top warn): fail silent (§5.1)
				end
				remote:FireServer(squad.questId) -- §12.5 payload: exactly (questId)
			end)
		elseif squad.state == BOARD_ROW_ACTIVE then
			squadDetail.Text = string.format(
				"In progress %d/%d · reward %d doubloons each",
				squad.progress,
				squad.target,
				squad.payoutEach
			)
			makeStateChip(squadRow, string.format("%d/%d", squad.progress, squad.target), COLOR_TEAL)
		else
			squadDetail.Text = string.format("Complete today — +%d doubloons each", squad.payoutEach)
			makeStateChip(squadRow, "Done", COLOR_OWNED)
		end
	end

	-- Streak row (§9.4; §10.1 reason 4: current number + tomorrow's reward).
	order += 1
	local streakDays = getTopNumber("streakDays")
	local nextReward = ladderRewardFor(streakDays + 1)
	local row = makeRow(body, order, BUY_ROW_HEIGHT)
	local streakTitle = makeLabel(row, "Title")
	streakTitle.Position = UDim2.fromOffset(10, 8)
	streakTitle.Size = UDim2.new(1, -90, 0, 20)
	streakTitle.Font = Enum.Font.GothamBold
	streakTitle.Text = string.format("Streak: %d day(s)", streakDays)
	local streakDetail = makeLabel(row, "Detail")
	streakDetail.Position = UDim2.fromOffset(10, 32)
	streakDetail.Size = UDim2.new(1, -90, 0, 34)
	streakDetail.TextSize = STATS_TEXT_SIZE
	streakDetail.TextColor3 = COLOR_DIM_TEXT
	streakDetail.Text = if nextReward ~= nil
		then string.format("Return tomorrow: +%d doubloons", nextReward)
		else "Return tomorrow to grow the streak"

	-- §9.4 step 5 repair offer (only while one is open and not dismissed).
	-- The offer window compares the offer day against the REAL UTC day
	-- (§9.1's math.floor(os.time()/86400) convention); the server
	-- re-validates offerDay == today on RepairStreak (§11.2).
	local offerDay = getDayField({ "streakRepair", "offerDay" })
	if offerDay > 0 and offerDay == utcToday() and offerDay ~= repairDismissedDay then
		local previousStreak = 0
		local repairDef = if latestProfile ~= nil then (latestProfile :: any).streakRepair else nil
		if type(repairDef) == "table" and type(repairDef.previousStreak) == "number" then
			previousStreak = repairDef.previousStreak
		end
		order += 1
		local repairRow = makeRow(body, order, BUY_ROW_HEIGHT)
		local repairTitle = makeLabel(repairRow, "Title")
		repairTitle.Position = UDim2.fromOffset(10, 8)
		repairTitle.Size = UDim2.new(1, -90, 0, 20)
		repairTitle.Font = Enum.Font.GothamBold
		repairTitle.Text = "Streak broke — repair it?"
		local repairDetail = makeLabel(repairRow, "Detail")
		repairDetail.Position = UDim2.fromOffset(10, 32)
		repairDetail.Size = UDim2.new(1, -90, 0, 34)
		repairDetail.TextSize = STATS_TEXT_SIZE
		repairDetail.TextColor3 = COLOR_DIM_TEXT
		local cost = repairCostFor(previousStreak)
		repairDetail.Text = string.format("Restore %d-day streak for %d doubloons", previousStreak + 1, cost)
		local repairButton = makeBuyButton(repairRow, formatPrice(cost), cost <= getDoubloons())
		repairButton.Activated:Connect(function()
			if cost > getDoubloons() then
				HudController.showToast(string.format("Need %d more doubloons", cost - getDoubloons()), TOAST_FAIL_BG)
				HudController.flashCounter()
				return
			end
			-- §11.2 proximity mirror (onBuyTap's pattern): the server's
			-- RepairStreak gate is fail-closed — the QuestBoard stand within
			-- STREAK_REPAIR_PROXIMITY_STUDS (15, not STAND_OPEN_DISTANCE's 20)
			-- or the tap is rejected silently — so mirror it with the same
			-- threshold and an honest toast.
			local character = Players.LocalPlayer.Character
			local pivot = if character ~= nil then character:GetPivot() else nil
			if pivot == nil then
				HudController.showToast("Walk closer to the stand", TOAST_FAIL_BG)
				return
			end
			local nearest: BasePart? = nil
			local nearestDistance = math.huge
			for _, inst in CollectionService:GetTagged("QuestBoard") do
				if inst:IsA("BasePart") then
					local distance = (pivot.Position - inst.Position).Magnitude
					if distance < nearestDistance then
						nearestDistance = distance
						nearest = inst
					end
				end
			end
			if nearest == nil or nearestDistance > REPAIR_PROXIMITY_STUDS then
				HudController.showToast("Walk closer to the stand", TOAST_FAIL_BG)
				return
			end
			getRemote("RepairStreak"):FireServer()
		end)
	end

	-- OQ-6 tomorrow-preview row: dimmed, computed with QuestService's exact
	-- §9.2 rule over boardDay + 1 (QuestService/init.luau:1167-1169 documents the
	-- client-side computation; the schema ships no extra wire field).
	local boardDay = getDayField({ "daily", "boardDay" })
	if boardDay > 0 and catalog ~= nil then
		order += 1
		local previewRow = makeRow(body, order, BUY_ROW_HEIGHT)
		previewRow.BackgroundTransparency = 0.55 -- dimmed (§9.1 transparency)
		local previewTitle = makeLabel(previewRow, "Title")
		previewTitle.Position = UDim2.fromOffset(10, 8)
		previewTitle.Size = UDim2.new(1, -20, 0, 20)
		previewTitle.Font = Enum.Font.GothamBold
		previewTitle.TextColor3 = COLOR_DIM_TEXT
		previewTitle.Text = "Tomorrow's board (preview)"
		local previewDetail = makeLabel(previewRow, "Detail")
		previewDetail.Position = UDim2.fromOffset(10, 32)
		previewDetail.Size = UDim2.new(1, -20, 0, 34)
		previewDetail.TextSize = STATS_TEXT_SIZE
		previewDetail.TextColor3 = COLOR_DIM_TEXT
		local names: { string } = {}
		for _, questId in rollBoardForDay(boardDay + 1) do
			local def = catalog[questId]
			if type(def) == "table" and type(def.objective) == "string" then
				table.insert(names, def.objective)
			end
		end
		previewDetail.Text = if #names > 0 then table.concat(names, " · ") else "—"
	end
end

-- §8.3-8.4 collection board: X/N uniques (N counted from the frozen
-- catalog's non-questKey set — §8.1's 14 falls out of the data), donate
-- rows, and the permanent odds tables (§7.3 step 3).
local function countUniqueNonQuestKey(): number
	local treasure = TREASURE_CATALOG
	if treasure == nil then
		return 0
	end
	local count = 0
	for _, def in treasure :: { [string]: any } do
		if type(def) == "table" and def.questKey == false then
			count += 1
		end
	end
	return count
end

local function renderOddsTable(body: Instance, order: number, islandId: string, marked: boolean): number
	local weights = DIG_WEIGHTS
	if weights == nil then
		return order
	end
	local siteId = ISLAND_ODDS_SITE[islandId]
	if marked then
		-- The free marked site rolls the host island's table re-normalized
		-- WITHOUT the terminal nil (§9.5 step 3) — published as such. The
		-- host island arrives from daily.freeMapIsland (§2.2); default to
		-- Cherry when absent (QuestService's DEFAULT_FREE_MAP_ISLAND).
		local hostIsland: string = "cherry_blossom"
		local daily = if latestProfile ~= nil then (latestProfile :: any).daily else nil
		if
			type(daily) == "table"
			and type(daily.freeMapIsland) == "string"
			and ISLAND_ODDS_SITE[daily.freeMapIsland] ~= nil
		then
			hostIsland = daily.freeMapIsland :: string
		end
		siteId = ISLAND_ODDS_SITE[hostIsland]
	end
	if siteId == nil or weights[siteId] == nil then
		return order
	end
	local pity = PITY_REGISTRY
	local ceiling = if pity ~= nil and type(pity.ceiling) == "number" then pity.ceiling else 120
	local counters = if latestProfile ~= nil then (latestProfile :: any).pityCounters else nil
	order += 1
	makeSectionHeader(
		body,
		order,
		string.format("%s dig odds%s", ISLAND_DISPLAY[islandId] or islandId, if marked then " — marked site" else "")
	)
	order += 1
	if marked then
		local note = makeLabel(body, "MarkedNote")
		note.LayoutOrder = order
		note.Size = UDim2.new(1, -8, 0, 22)
		note.TextSize = STATS_TEXT_SIZE
		note.TextColor3 = COLOR_GOLD_TEXT
		note.Text = "Always yields an item (§9.5)"
		order += 1
	end
	local treasure = TREASURE_CATALOG
	for _, entry in weights[siteId] :: { any } do
		if type(entry) ~= "table" then
			continue
		end
		order += 1
		local row = makeRow(body, order, MIN_ROW_HEIGHT)
		local label = makeLabel(row, "OddsLabel")
		label.Position = UDim2.fromOffset(10, 0)
		label.Size = UDim2.new(1, -90, 1, 0)
		local percent = math.floor((entry.weight or 0) * 100 + 0.5)
		local itemId = entry.itemId
		if type(itemId) == "string" then
			local name = itemId
			if treasure ~= nil and treasure[itemId] ~= nil then
				name = treasure[itemId].displayName or itemId
			end
			label.Text = string.format("%s — %d%%", name, percent)
		else
			label.TextColor3 = COLOR_DIM_TEXT
			label.Text = string.format("Nothing dug — %d%%", percent)
		end
		-- Live pity counter (§7.3 step 2, OQ-8 exact): only pity-tracked
		-- items, read from the server-truth counters.
		if
			type(itemId) == "string"
			and pity ~= nil
			and type(pity.tracked) == "table"
			and pity.tracked[itemId] == true
		then
			local spent = 0
			if type(counters) == "table" and type(counters[itemId]) == "number" then
				spent = counters[itemId]
			end
			local displayName = itemId
			if treasure ~= nil and treasure[itemId] ~= nil then
				displayName = treasure[itemId].displayName or itemId
			end
			order += 1
			local pityRow = makeRow(body, order, MIN_ROW_HEIGHT - 8)
			pityRow.BackgroundTransparency = 0.5
			local pityLabel = makeLabel(pityRow, "PityLabel")
			pityLabel.Position = UDim2.fromOffset(10, 0)
			pityLabel.Size = UDim2.new(1, -20, 1, 0)
			pityLabel.TextColor3 = COLOR_TEAL
			pityLabel.Text = string.format("%s: %d/%d digs toward guaranteed", displayName, spent, ceiling)
		end
	end
	return order
end

local function renderMuseum(body: Instance)
	local order = 0
	local donated = 0
	local uniqueIds: { string } = {}
	local treasure = TREASURE_CATALOG
	if treasure ~= nil then
		for itemId, def in treasure :: { [string]: any } do
			if type(def) == "table" and def.questKey == false then
				table.insert(uniqueIds, itemId)
				if getSetField("collection", itemId) then
					donated += 1
				end
			end
		end
		table.sort(uniqueIds)
	end
	makeSectionHeader(body, order, string.format("Collection %d/%d uniques (§8.3)", donated, countUniqueNonQuestKey()))
	order += 1
	for _, itemId in uniqueIds do
		local def = treasure :: { [string]: any }
		local displayName = def[itemId].displayName or itemId
		local isDonated = getSetField("collection", itemId)
		local held = getHeldCount(itemId)
		order += 1
		local row = makeRow(body, order, BUY_ROW_HEIGHT)
		local title = makeLabel(row, "Title")
		title.Position = UDim2.fromOffset(10, 8)
		title.Size = UDim2.new(1, -90, 0, 20)
		title.Font = Enum.Font.GothamBold
		title.Text = displayName
		local detail = makeLabel(row, "Detail")
		detail.Position = UDim2.fromOffset(10, 32)
		detail.Size = UDim2.new(1, -90, 0, 34)
		detail.TextSize = STATS_TEXT_SIZE
		detail.TextColor3 = COLOR_DIM_TEXT
		detail.Text = if isDonated then "Donated" else string.format("Held: %d", held)
		if isDonated then
			makeStateChip(row, "Donated", COLOR_OWNED)
		elseif held >= 1 then
			local button = makeBuyButton(row, "Donate", true)
			button.Activated:Connect(function()
				-- §11.2 DonateArtifact proximity: ≤ 20 studs of a
				-- MuseumPodium (client mirror; server re-validates).
				local character = Players.LocalPlayer.Character
				local pivot = if character ~= nil then character:GetPivot() else nil
				local nearPodium = false
				if pivot ~= nil then
					for _, inst in CollectionService:GetTagged("MuseumPodium") do
						if
							inst:IsA("BasePart")
							and (pivot.Position - inst.Position).Magnitude <= STAND_OPEN_DISTANCE
						then
							nearPodium = true
							break
						end
					end
				end
				if not nearPodium then
					HudController.showToast("Walk closer to a museum podium", TOAST_FAIL_BG)
					return
				end
				getRemote("DonateArtifact"):FireServer(itemId)
			end)
		else
			makeStateChip(row, "Dig to find", COLOR_DIM_TEXT)
		end
	end
	makeSectionHeader(body, order, "Published dig odds (§7.3)")
	order += 1
	for _, islandId in { "cherry_blossom", "desert", "jungle", "burnt" } do
		order = renderOddsTable(body, order, islandId, false)
	end
end

local function renderCrew(body: Instance)
	local order = 0
	makeSectionHeader(body, order, "Crew quarters (§4.4)")
	order += 1
	-- Crew level ladder (roster size) — purchased at the quarters stand.
	if ladderIsMaxed("crewLevel") then
		order = renderMaxedRow(body, order, "crewLevel")
	else
		order = renderLadderRows(body, order, "crewLevel", "CrewQuarters")
	end
	-- Day hire: roster composition × frozen DAY_WAGES (§4.4 wage table).
	local wages = DAY_WAGES
	local shop = SHOP_CATALOG
	local roster = { patchers = 0, gunners = 0, size = 0 }
	if shop ~= nil and shop.crewLevel ~= nil and type(shop.crewLevel.tiers) == "table" then
		local currentLevel = getUpgradeTier("crewLevel")
		for _, tierRow in shop.crewLevel.tiers :: { any } do
			if type(tierRow) == "table" and tierRow.tier == currentLevel and type(tierRow.stats) == "table" then
				roster.patchers = tierRow.stats.patchers or 0
				roster.gunners = tierRow.stats.gunners or 0
				roster.size = tierRow.stats.rosterSize or 0
				break
			end
		end
	end
	local patcherWage = if wages ~= nil and type(wages.patcher) == "number" then wages.patcher else 40
	local gunnerWage = if wages ~= nil and type(wages.gunner) == "number" then wages.gunner else 60
	local totalWage = roster.patchers * patcherWage + roster.gunners * gunnerWage
	order += 1
	local row = makeRow(body, order, BUY_ROW_HEIGHT)
	local title = makeLabel(row, "Title")
	title.Position = UDim2.fromOffset(10, 8)
	title.Size = UDim2.new(1, -90, 0, 20)
	title.Font = Enum.Font.GothamBold
	title.Text = string.format("Hire today's crew (roster %d)", roster.size)
	local detail = makeLabel(row, "Detail")
	detail.Position = UDim2.fromOffset(10, 32)
	detail.Size = UDim2.new(1, -90, 0, 34)
	detail.TextSize = STATS_TEXT_SIZE
	detail.TextColor3 = COLOR_DIM_TEXT
	detail.Text = string.format("Patcher %d/day · Gunner %d/day — total %d", patcherWage, gunnerWage, totalWage)
	local paidThroughDay = getDayField({ "wages", "paidThroughDay" })
	local today = utcToday()
	if roster.size == 0 then
		makeStateChip(row, "No roster", COLOR_DIM_TEXT)
	elseif paidThroughDay == today and paidThroughDay > 0 then
		makeStateChip(row, "Paid today", COLOR_OWNED)
	else
		local button = makeBuyButton(row, formatPrice(totalWage), totalWage <= getDoubloons())
		button.Activated:Connect(function()
			onBuyTap(totalWage, "CrewQuarters", function()
				getRemote("HireCrewDay"):FireServer()
			end)
		end)
	end
end

--------------------------------------------------------------------
-- M5 §8.2 store panel: the frozen ProductCatalog PRODUCTS array rendered
-- verbatim (name, R$ price, type badge, grant + caps). Unlimited-stock
-- presentation (§8.2/§9.4): no timers, no scarcity copy, no urgency
-- language on any row — the ONLY live time in this panel is an OWNED
-- booster's real remaining timer (§8.3.3), which the spec pins as honest.
--------------------------------------------------------------------

-- §8.1 vector grouping for the section headers (PRODUCTS array order is
-- already grouped: cosmetics → booster → convenience → vip).
local PRODUCT_SECTION = {
	cosmetic = "Cosmetics",
	booster = "Convenience — capped",
	convenience = "Convenience — capped",
	vip = "Social perks",
}

-- The live §8.3.3 booster line under the booster row. Rewritten by the 1 Hz
-- tick while the store panel is open; re-created on every renderStore.
local function boosterStateText(): string
	local activeUntil = getM5Number("boosterActiveUntil")
	local remaining = activeUntil - os.time()
	local maxPerWeek = if type(BOOSTER_FINE_PRINT) == "table"
			and type(BOOSTER_FINE_PRINT.maxPerWeek) == "number"
		then BOOSTER_FINE_PRINT.maxPerWeek
		else WEEKLY_CAP_FALLBACK
	local multiplier = if type(BOOSTER_FINE_PRINT) == "table"
			and type(BOOSTER_FINE_PRINT.multiplier) == "number"
		then BOOSTER_FINE_PRINT.multiplier
		else 1
	if remaining > 0 then
		-- A REAL timer on an OWNED item (§8.3.3): honest, not urgency.
		return string.format("Active — %s remaining · ×%g doubloon gains", formatRemaining(remaining), multiplier)
	end
	return string.format("Not active — this week %d/%d", getM5Number("boostersThisWeek"), maxPerWeek)
end

local function updateBoosterTimerLabel()
	local label = boosterDetailLabel
	if label == nil then
		return
	end
	label.Text = boosterStateText()
end

local function renderStore(body: Instance)
	boosterDetailLabel = nil
	local order = 0
	if not m5CatalogsReady or PRODUCTS == nil then
		makeSectionHeader(body, order, "M5 catalog unavailable")
		return
	end
	local lastSection: string? = nil
	for _, product in PRODUCTS :: { any } do
		if type(product) ~= "table" or type(product.id) ~= "string" then
			continue
		end
		local section = PRODUCT_SECTION[product.productType]
		if section ~= nil and section ~= lastSection then
			order += 1
			makeSectionHeader(body, order, string.format("%s (§8.2)", section))
			lastSection = section
		end
		order += 1
		local row = makeRow(body, order, STORE_ROW_HEIGHT)
		local title = makeLabel(row, "Title")
		title.Position = UDim2.fromOffset(10, 8)
		title.Size = UDim2.new(1, -90, 0, 20)
		title.Font = Enum.Font.GothamBold
		title.Text = if type(product.name) == "string" then product.name else product.id
		local detail = makeLabel(row, "Detail")
		detail.Position = UDim2.fromOffset(10, 32)
		detail.Size = UDim2.new(1, -90, 0, 44)
		detail.TextSize = STATS_TEXT_SIZE
		detail.TextColor3 = COLOR_DIM_TEXT
		detail.TextWrapped = true
		detail.Text = string.format(
			"%s · R$ %d · %s%s",
			PRODUCT_TYPE_BADGE[product.productType] or product.productType or "?",
			product.priceRobux or 0,
			grantSummary(product.grant),
			capNote(product.caps)
		)
		-- Owned state (§13.2: owned rows are state labels, deliberately not
		-- button-styled). A cosmetic grant whose every itemId is already in
		-- profile.ownedCosmetics reads "Owned" — duplicates are worthless
		-- (§9.2), so re-buying would only waste Robux. Convenience/vip
		-- ownership follows the profile's own v3 fields (vip) or stays a
		-- live prompt (storage/whistle have NO §12.4 ownership field — the
		-- ProductCatalog :223 gap flagged for the spec owner; the frozen
		-- server caps still gate the grant).
		if product.productType == "vip" then
			if getVip() then
				makeStateChip(row, "Owned", COLOR_OWNED)
			else
				local button = makeBuyButton(row, string.format("R$ %d", product.priceRobux or 0), true)
				button.Activated:Connect(function()
					promptPurchase(product)
				end)
			end
		elseif product.grant ~= nil and product.grant.kind == "cosmetic" then
			local owned = getOwnedCosmeticSet()
			local allOwned = true
			for _, item in product.grant.items :: { any } do
				if type(item) == "table" and type(item.itemId) == "string" and owned[item.itemId] ~= true then
					allOwned = false
					break
				end
			end
			if allOwned then
				makeStateChip(row, "Owned", COLOR_OWNED)
			else
				local button = makeBuyButton(row, string.format("R$ %d", product.priceRobux or 0), true)
				button.Activated:Connect(function()
					promptPurchase(product)
				end)
			end
		elseif product.productType == "booster" then
			-- §8.2/§8.3.5 weekly cap (3/week — the child-safety spend ceiling):
			-- prompt availability renders from the SERVER-synced counter
			-- (getM5Number reads the ProfileSync payload), the same gate shape
			-- as the crate buy row (renderCrateOdds §9.2). The server side of
			-- this gate is MonetizationService's weekly reconcile +
			-- validateBoosterPurchase; at the cap the row is a state label,
			-- never a button (§13.2), and the reset line stays a factual
			-- schedule statement (§9.4).
			local bought = getM5Number("boostersThisWeek")
			local cap = if type(BOOSTER_FINE_PRINT) == "table"
					and type(BOOSTER_FINE_PRINT.maxPerWeek) == "number"
				then BOOSTER_FINE_PRINT.maxPerWeek
				else WEEKLY_CAP_FALLBACK
			if bought >= cap then
				detail.Text = string.format("Weekly cap %d/%d reached — %s (§8.3.2)", bought, cap, capResetText())
				makeStateChip(row, string.format("Cap %d/%d", bought, cap), COLOR_DIM_TEXT)
			else
				local button = makeBuyButton(row, string.format("R$ %d", product.priceRobux or 0), true)
				button.Activated:Connect(function()
					promptPurchase(product)
				end)
			end
		else
			local button = makeBuyButton(row, string.format("R$ %d", product.priceRobux or 0), true)
			button.Activated:Connect(function()
				promptPurchase(product)
			end)
		end
		-- §8.3 booster: the live state line rides beneath its row (the pity
		-- sub-row idiom) and carries the ONLY timer in this panel.
		if product.productType == "booster" then
			order += 1
			local stateRow = makeRow(body, order, MIN_ROW_HEIGHT - 8)
			stateRow.BackgroundTransparency = 0.5
			local stateLabel = makeLabel(stateRow, "BoosterState")
			stateLabel.Position = UDim2.fromOffset(10, 0)
			stateLabel.Size = UDim2.new(1, -20, 1, 0)
			stateLabel.TextColor3 = COLOR_TEAL
			stateLabel.Text = boosterStateText()
			boosterDetailLabel = stateLabel
		end
		-- §8.2 VIP: perk names stay visible owned or not (transparent
		-- selling; §10.2 keeps every perk social-only).
		if product.productType == "vip" and type(product.grant) == "table" and type(product.grant.perks) == "table" then
			for _, perk in product.grant.perks :: { any } do
				if type(perk) ~= "string" then
					continue
				end
				order += 1
				local perkRow = makeRow(body, order, MIN_ROW_HEIGHT - 8)
				perkRow.BackgroundTransparency = 0.5
				local perkLabel = makeLabel(perkRow, "VipPerk")
				perkLabel.Position = UDim2.fromOffset(10, 0)
				perkLabel.Size = UDim2.new(1, -20, 1, 0)
				perkLabel.TextColor3 = COLOR_DIM_TEXT
				perkLabel.Text = "· " .. (VIP_PERK_DISPLAY[perk] or perk)
			end
		end
	end

	-- §9.1 crate row: the odds board is ONE TAP from here; the purchase
	-- itself lives at the bottom of that board (or not at all while
	-- CRATE.surfacedAtLaunch is false — §17 Q2 locked default).
	order += 1
	if CRATE ~= nil and type(CRATE.id) == "string" then
		makeSectionHeader(body, order, string.format("%s (§9.1)", CRATE.name or "Crate"))
		order += 1
		local crateRow = makeRow(body, order, STORE_ROW_HEIGHT)
		local crateTitle = makeLabel(crateRow, "Title")
		crateTitle.Position = UDim2.fromOffset(10, 8)
		crateTitle.Size = UDim2.new(1, -90, 0, 20)
		crateTitle.Font = Enum.Font.GothamBold
		crateTitle.Text = "Odds & pity board"
		local crateDetail = makeLabel(crateRow, "Detail")
		crateDetail.Position = UDim2.fromOffset(10, 32)
		crateDetail.Size = UDim2.new(1, -90, 0, 44)
		crateDetail.TextSize = STATS_TEXT_SIZE
		crateDetail.TextColor3 = COLOR_DIM_TEXT
		crateDetail.TextWrapped = true
		crateDetail.Text = if CRATE.surfacedAtLaunch == true
			then string.format(
				"Crate · R$ %d — the published odds + live pity open first; the buy sits at that panel's bottom",
				CRATE.priceRobux or 0
			)
			else "Odds published in advance (§9.2) — purchases open post-launch (§17 Q2)"
		local oddsButton = makeBuyButton(crateRow, "View Odds", true)
		oddsButton.Activated:Connect(function()
			ShopController.open("crateodds")
		end)
	end
end

--------------------------------------------------------------------
-- M5 §9.2/§9.3 odds board: the crate's ordered first-hit-wins table as
-- exact percentages + the LIVE pity counters from server truth. The board
-- is visible regardless of CRATE.surfacedAtLaunch (transparency costs
-- nothing; the purchase surface at the bottom is what the flag gates).
--------------------------------------------------------------------

local function renderCrateOdds(body: Instance)
	local order = 0
	if not m5CatalogsReady or CRATE == nil then
		makeSectionHeader(body, order, "M5 catalog unavailable")
		return
	end
	order += 1
	makeSectionHeader(body, order, string.format("%s — odds (§9.2)", CRATE.name or "Crate"))
	order += 1
	local note = makeLabel(body, "OddsNote")
	note.LayoutOrder = order
	note.Size = UDim2.new(1, -8, 0, 22)
	note.TextSize = STATS_TEXT_SIZE
	note.TextColor3 = COLOR_DIM_TEXT
	note.Text = "Ordered, first-hit-wins · unlimited stock — the weekly cap is a spend ceiling"
	for _, entry in CRATE.odds :: { any } do
		if type(entry) ~= "table" then
			continue
		end
		order += 1
		if entry.rarity == nil then
			-- The terminal entry (DIG_WEIGHTS convention carried over,
			-- §9.2): rarity/itemId nil, weight = the remainder. §9.2's odds
			-- sum to exactly 1, so this renders at 0%.
			local row = makeRow(body, order, MIN_ROW_HEIGHT - 8)
			row.BackgroundTransparency = 0.55
			local label = makeLabel(row, "OddsEntry")
			label.Position = UDim2.fromOffset(10, 0)
			label.Size = UDim2.new(1, -20, 1, 0)
			label.TextColor3 = COLOR_DIM_TEXT
			label.Text = string.format("Beyond the table — %s (terminal entry)", formatPercent(entry.weight or 0))
		else
			local row = makeRow(body, order, MIN_ROW_HEIGHT)
			local label = makeLabel(row, "OddsEntry")
			label.Position = UDim2.fromOffset(10, 0)
			label.Size = UDim2.new(1, -20, 1, 0)
			local slotDisplay = if type(entry.slot) == "string"
				then COSMETIC_SLOT_DISPLAY[entry.slot] or entry.slot
				else "?"
			local itemText = if type(entry.itemId) == "string"
				then string.format("%s (%s)", entry.itemId, slotDisplay)
				else "?"
			label.Text = string.format(
				"%s — %s — %s",
				RARITY_DISPLAY[entry.rarity] or entry.rarity,
				itemText,
				formatPercent(entry.weight or 0)
			)
			if type(entry.voucherRarity) == "string" then
				order += 1
				local dupRow = makeRow(body, order, MIN_ROW_HEIGHT - 8)
				dupRow.BackgroundTransparency = 0.5
				local dupLabel = makeLabel(dupRow, "DupNote")
				dupLabel.Position = UDim2.fromOffset(10, 0)
				dupLabel.Size = UDim2.new(1, -20, 1, 0)
				dupLabel.TextColor3 = COLOR_TEAL
				dupLabel.Text = string.format(
					"Duplicate → 1 Style Voucher, redeemable up to %s — never doubloons (§8.5 step 5)",
					RARITY_DISPLAY[entry.voucherRarity] or entry.voucherRarity
				)
			end
		end
	end

	-- §9.3 pity — LIVE counters from the server-truth profile. §9.3.5: pity
	-- changes which item a roll yields, never the published odds above.
	order += 1
	makeSectionHeader(body, order, "Pity — live counters (§9.3)")
	order += 1
	local legendaryAt = if type(CRATE.legendaryForcedAt) == "number" then CRATE.legendaryForcedAt else 60 -- §9.3.3 -- TUNE AT PLAYTEST
	local mythicAt = if type(CRATE.mythicForcedAt) == "number" then CRATE.mythicForcedAt else 120 -- §9.3.4 hard ceiling
	local sinceLegendary = getPityField("rollsSinceLegendary")
	local sinceMythic = getPityField("rollsSinceMythic")
	local pityEntries = {
		{
			left = math.max(0, legendaryAt - sinceLegendary),
			spent = sinceLegendary,
			ceiling = legendaryAt,
			text = "Guaranteed Legendary within %d rolls",
			forcedText = "Legendary guaranteed on the NEXT roll (§9.3.3 ceiling %d reached)",
		},
		{
			left = math.max(0, mythicAt - sinceMythic),
			spent = sinceMythic,
			ceiling = mythicAt,
			text = "Guaranteed Mythic within %d rolls",
			forcedText = "Mythic guaranteed on the NEXT roll (§9.3.4 hard ceiling %d reached)",
		},
	}
	for _, pityEntry in pityEntries do
		local row = makeRow(body, order, MIN_ROW_HEIGHT - 8)
		row.BackgroundTransparency = 0.5
		local label = makeLabel(row, "PityEntry")
		label.Position = UDim2.fromOffset(10, 0)
		label.Size = UDim2.new(1, -20, 1, 0)
		label.TextColor3 = COLOR_TEAL
		label.Text = if pityEntry.left <= 0
			then string.format(pityEntry.forcedText, pityEntry.ceiling)
			else string.format(
				pityEntry.text .. " (%d/%d toward guaranteed)",
				pityEntry.left,
				pityEntry.spent,
				pityEntry.ceiling
			)
		order += 1
	end
	local totalsRow = makeRow(body, order, MIN_ROW_HEIGHT - 8)
	totalsRow.BackgroundTransparency = 0.5
	local totalsLabel = makeLabel(totalsRow, "PityTotals")
	totalsLabel.Position = UDim2.fromOffset(10, 0)
	totalsLabel.Size = UDim2.new(1, -20, 1, 0)
	totalsLabel.TextColor3 = COLOR_DIM_TEXT
	totalsLabel.Text = string.format(
		"Crates opened: %d · Style Vouchers held: %d",
		getPityField("totalCratesOpened"),
		getM5Number("styleVouchers")
	)

	-- §9.2 purchase surface — the ONLY crate buy affordance, at the BOTTOM
	-- of the odds board so the published odds + pity are always read first
	-- (one tap after the store's crate row). Hidden entirely while
	-- CRATE.surfacedAtLaunch is false (§17 Q2 locked default).
	order += 1
	if CRATE.surfacedAtLaunch == true then
		order += 1
		makeSectionHeader(body, order, "Buy (§9.2)")
		order += 1
		local bought = getM5Number("cratesThisWeek")
		local cap = if type(CRATE.caps) == "table" and type(CRATE.caps.maxPerWeek) == "number"
			then CRATE.caps.maxPerWeek
			else WEEKLY_CAP_FALLBACK
		local row = makeRow(body, order, STORE_ROW_HEIGHT)
		local title = makeLabel(row, "Title")
		title.Position = UDim2.fromOffset(10, 8)
		title.Size = UDim2.new(1, -90, 0, 20)
		title.Font = Enum.Font.GothamBold
		title.Text = CRATE.name or "Crate"
		local detail = makeLabel(row, "Detail")
		detail.Position = UDim2.fromOffset(10, 32)
		detail.Size = UDim2.new(1, -90, 0, 44)
		detail.TextSize = STATS_TEXT_SIZE
		detail.TextColor3 = COLOR_DIM_TEXT
		detail.TextWrapped = true
		if bought >= cap then
			detail.Text = string.format("Weekly cap %d/%d reached — %s (§8.3.2)", bought, cap, capResetText())
			makeStateChip(row, string.format("Cap %d/%d", bought, cap), COLOR_DIM_TEXT)
		else
			detail.Text = string.format(
				"Crate · R$ %d — this week %d/%d · %s (§8.3.2)",
				CRATE.priceRobux or 0,
				bought,
				cap,
				capResetText()
			)
			local button = makeBuyButton(row, string.format("R$ %d", CRATE.priceRobux or 0), true)
			button.Activated:Connect(function()
				promptPurchase(CRATE)
			end)
		end
	else
		order += 1
		local row = makeRow(body, order, MIN_ROW_HEIGHT)
		local label = makeLabel(row, "LaunchOff")
		label.Position = UDim2.fromOffset(10, 0)
		label.Size = UDim2.new(1, -20, 1, 0)
		label.TextColor3 = COLOR_DIM_TEXT
		label.Text = "Crate purchases are off at launch (§17 Q2) — the odds and pity above stay live"
	end
end

--------------------------------------------------------------------
-- M5 §8.2/§10/§12.5 wardrobe panel: the owned-cosmetics grid with equip
-- taps (EquipCosmetic — the server re-validates ownership + the closed
-- slot enum), the Style Voucher surface, and the VIP panel.
--------------------------------------------------------------------

local function renderWardrobe(body: Instance)
	local order = 0
	if not m5CatalogsReady then
		makeSectionHeader(body, order, "M5 catalog unavailable")
		return
	end

	-- Owned cosmetics (§12.4 ownedCosmetics array — server truth; slots
	-- come from COSMETIC_INDEX, never client-invented).
	local ownedSet = getOwnedCosmeticSet()
	local ownedCount = 0
	for _ in ownedSet do
		ownedCount += 1
	end
	order += 1
	makeSectionHeader(body, order, string.format("Owned cosmetics (%d)", ownedCount))
	order += 1
	local ownedList: any = if latestProfile ~= nil then (latestProfile :: any).ownedCosmetics else nil
	if type(ownedList) ~= "table" or ownedCount == 0 then
		local label = makeLabel(body, "WardrobeEmpty")
		label.LayoutOrder = order
		label.Size = UDim2.new(1, -8, 0, 30)
		label.TextSize = STATS_TEXT_SIZE
		label.TextColor3 = COLOR_DIM_TEXT
		label.Text = "Nothing owned yet — cosmetics live in the Captain's Store"
	else
		local equipped = getEquippedMap()
		for _, entry in ownedList :: { any } do
			if type(entry) ~= "table" or type(entry.itemId) ~= "string" then
				continue
			end
			order += 1
			local itemId = entry.itemId
			local slot = COSMETIC_INDEX[itemId]
			local row = makeRow(body, order, BUY_ROW_HEIGHT)
			local title = makeLabel(row, "Title")
			title.Position = UDim2.fromOffset(10, 8)
			title.Size = UDim2.new(1, -90, 0, 20)
			title.Font = Enum.Font.GothamBold
			title.Text = itemId
			local detail = makeLabel(row, "Detail")
			detail.Position = UDim2.fromOffset(10, 32)
			detail.Size = UDim2.new(1, -90, 0, 34)
			detail.TextSize = STATS_TEXT_SIZE
			detail.TextColor3 = COLOR_DIM_TEXT
			if slot == nil then
				-- Not in the frozen catalog (an event-earned item —
				-- LiveOpsConfig PARTICIPATION_REWARD carries no slot): a
				-- state row with NO equip tap. Fail-closed — the §12.5
				-- validator would reject an invented slot. FLAGGED for the
				-- spec owner (zero fake UI, §13.2).
				detail.Text = "Event-earned — equip slot not catalogued (flagged)"
			else
				local slotDisplay = COSMETIC_SLOT_DISPLAY[slot] or slot
				local acquiredAt = if type(entry.acquiredAt) == "number" then entry.acquiredAt else 0
				detail.Text = string.format("Slot: %s · acquired %s", slotDisplay, os.date("!%Y-%m-%d", acquiredAt))
				if equipped[slot] == itemId then
					makeStateChip(row, "Equipped", COLOR_OWNED)
				else
					local button = makeBuyButton(row, "Equip", true)
					button.Activated:Connect(function()
						equipCosmetic(itemId, slot)
					end)
				end
			end
		end
	end

	-- Style Vouchers (§9.2): non-currency duplicate compensation. The count
	-- is server truth (bare §12.4 number); the RULES render from the frozen
	-- crate table. §12.5 defines no redemption remote, so the surface is
	-- informational until the spec owner wires one — flagged, never faked.
	order += 1
	makeSectionHeader(body, order, "Style Vouchers (§9.2)")
	order += 1
	local voucherRow = makeRow(body, order, STORE_ROW_HEIGHT)
	local voucherTitle = makeLabel(voucherRow, "Title")
	voucherTitle.Position = UDim2.fromOffset(10, 8)
	voucherTitle.Size = UDim2.new(1, -90, 0, 20)
	voucherTitle.Font = Enum.Font.GothamBold
	voucherTitle.Text = string.format("Vouchers held: %d", getM5Number("styleVouchers"))
	local voucherDetail = makeLabel(voucherRow, "Detail")
	voucherDetail.Position = UDim2.fromOffset(10, 32)
	voucherDetail.Size = UDim2.new(1, -90, 0, 44)
	voucherDetail.TextSize = STATS_TEXT_SIZE
	voucherDetail.TextColor3 = COLOR_DIM_TEXT
	voucherDetail.TextWrapped = true
	voucherDetail.Text =
		"Duplicates pay a voucher for one un-owned cosmetic at that rarity or lower — never doubloons. Redemption opens with the crate (§17 Q2)."

	-- VIP panel (§10.1): status + the frozen perk list. Emote perks have NO
	-- client-callable surface (§10.1 triggers them in-world, server-side;
	-- §10.2.3: pure audio/VFX), so they render as state rows — a button
	-- here would be fake UI. Not-owned keeps a real Store jump (§10.2.1:
	-- a non-VIP can reach every shop a VIP can).
	order += 1
	makeSectionHeader(body, order, "VIP (§10.1)")
	order += 1
	local vip = getVip()
	local vipProduct: any = nil
	if PRODUCTS ~= nil then
		for _, product in PRODUCTS :: { any } do
			if type(product) == "table" and product.productType == "vip" then
				vipProduct = product
				break
			end
		end
	end
	local vipPrice = if vipProduct ~= nil and type(vipProduct.priceRobux) == "number" then vipProduct.priceRobux else 0
	local vipRow = makeRow(body, order, STORE_ROW_HEIGHT)
	local vipTitle = makeLabel(vipRow, "Title")
	vipTitle.Position = UDim2.fromOffset(10, 8)
	vipTitle.Size = UDim2.new(1, -90, 0, 20)
	vipTitle.Font = Enum.Font.GothamBold
	vipTitle.Text = if vip then "VIP Pass — owned" else "VIP Pass — Social"
	local vipDetail = makeLabel(vipRow, "Detail")
	vipDetail.Position = UDim2.fromOffset(10, 32)
	vipDetail.Size = UDim2.new(1, -90, 0, 44)
	vipDetail.TextSize = STATS_TEXT_SIZE
	vipDetail.TextColor3 = COLOR_DIM_TEXT
	vipDetail.TextWrapped = true
	vipDetail.Text = if vip
		then "Lounge, emotes, banner and +2 storage are active — social perks only (§10.2)"
		else string.format(
			"R$ %d in the Captain's Store — every shop, quest and island stays reachable without it (§10.2)",
			vipPrice
		)
	if vip then
		makeStateChip(vipRow, "Owned", COLOR_OWNED)
	else
		local storeButton = makeBuyButton(vipRow, "Store", true)
		storeButton.Activated:Connect(function()
			ShopController.open("store")
		end)
	end
	if vipProduct ~= nil and type(vipProduct.grant) == "table" and type(vipProduct.grant.perks) == "table" then
		for _, perk in vipProduct.grant.perks :: { any } do
			if type(perk) ~= "string" then
				continue
			end
			order += 1
			local perkRow = makeRow(body, order, MIN_ROW_HEIGHT - 8)
			perkRow.BackgroundTransparency = 0.5
			local perkLabel = makeLabel(perkRow, "VipPerk")
			perkLabel.Position = UDim2.fromOffset(10, 0)
			perkLabel.Size = UDim2.new(1, -20, 1, 0)
			perkLabel.TextColor3 = if vip then COLOR_TEXT else COLOR_DIM_TEXT
			perkLabel.Text =
				string.format("%s — %s", VIP_PERK_DISPLAY[perk] or perk, if vip then "active" else "with VIP")
		end
	end
end

-- §7.3 step 1 dig-odds panel for the nearest targeted site.
local function renderOdds(body: Instance)
	local order = 0
	local siteId = oddsSiteId
	if siteId == nil then
		makeSectionHeader(body, order, "Dig odds")
		return
	end
	local islandId: string? = nil
	local marked = false
	if siteId:sub(1, #"marked_") == "marked_" then
		marked = true
		local daily = if latestProfile ~= nil then (latestProfile :: any).daily else nil
		if type(daily) == "table" and type(daily.freeMapIsland) == "string" then
			islandId = daily.freeMapIsland
		end
		if islandId == nil or ISLAND_DISPLAY[islandId] == nil then
			islandId = "cherry_blossom" -- §9.5 default host
		end
	elseif siteId:sub(1, #"desert_wreck_") == "desert_wreck_" then
		islandId = "desert"
	elseif siteId:sub(1, #"jungle_ruin_") == "jungle_ruin_" then
		islandId = "jungle"
	elseif siteId:sub(1, #"burnt_") == "burnt_" then
		-- prefix "burnt_" covers the §6.2 burnt_village_* sites AND the §6.3
		-- "burnt_mystery" site — both roll the Burnt island table (the mystery
		-- via MYSTERY_ROLL_TABLE_KEY).
		islandId = "burnt"
	else
		islandId = "cherry_blossom" -- M1 siteId "cherry_blossom"
	end
	renderOddsTable(body, order, islandId :: string, marked)
end

--------------------------------------------------------------------
-- Panel shell: dock-left frame + header + scrolling body (§13.1/§13.5)
--------------------------------------------------------------------

local PANEL_TITLES = {
	shop = "Upgrade Shop",
	charts = "Cartographer — Charts",
	board = "Daily Quest Board",
	museum = "Museum & Collection",
	crew = "Crew Quarters",
	odds = "Dig Odds",
	store = "Captain's Store",
	crateodds = "Crate Odds & Pity",
	wardrobe = "Wardrobe",
}

local function rebuildPanel()
	local body = panelBody
	if body == nil then
		return
	end
	clearBody()
	local id = openPanelId
	if id == "shop" then
		renderShop(body)
	elseif id == "charts" then
		renderCharts(body)
	elseif id == "board" then
		renderBoard(body)
	elseif id == "museum" then
		renderMuseum(body)
	elseif id == "crew" then
		renderCrew(body)
	elseif id == "odds" then
		renderOdds(body)
	elseif id == "store" then
		renderStore(body)
	elseif id == "crateodds" then
		renderCrateOdds(body)
	elseif id == "wardrobe" then
		renderWardrobe(body)
	end
	body.CanvasSize = UDim2.new(0, 0, 0, 0) -- AutomaticCanvasSize reflows
	local title = panelTitle
	if title ~= nil and id ~= nil then
		title.Text = PANEL_TITLES[id] or brandingDisplayName() -- §15.3: name from Branding
	end
end

local function closePanel()
	-- §9.4 step 5: dismissing the board while a repair offer is up hides the
	-- offer for the rest of that UTC day ("shown once, dismissible forever
	-- for that day").
	if openPanelId == "board" then
		repairDismissedDay = utcToday()
	end
	openPanelId = nil
	oddsSiteId = nil
	local frame = panelFrame
	if frame ~= nil then
		frame.Visible = false
	end
	if backdropButton ~= nil then
		backdropButton.Visible = false
	end
end

-- Public: close any open commerce panel from OUTSIDE the controller
-- (SPEC-DIALOGUE-INTEGRATION §5.5). The DialogueController's bidirectional
-- modal-exclusivity seam: opening a dialogue card closes commerce interfaces;
-- the wrapper keeps closePanel's §9.4 board-offer dismissal semantics intact.
function ShopController.closeAll()
	closePanel()
end

-- Public: open one panel ("shop" | "charts" | "board" | "museum" | "crew" |
-- "odds"). The compass and HudController's daily chip land here.
function ShopController.open(panelId: string, siteId: string?)
	if not initialized then
		return
	end
	if PANEL_TITLES[panelId] == nil then
		return
	end
	-- Bidirectional modal exclusivity (SPEC-DIALOGUE-INTEGRATION §5.5): any
	-- commerce panel opening dismisses an active dialogue card. The sibling is
	-- fetched lazily INSIDE open() — never at require time — so the require
	-- graph stays acyclic (DialogueController requires this module at its top;
	-- by the time any open() runs, both modules are loaded and cached).
	local DialogueController = require(script.Parent:WaitForChild("DialogueController"))
	DialogueController.close()
	openPanelId = panelId
	oddsSiteId = siteId
	if backdropButton ~= nil then
		backdropButton.Visible = true
	end
	local frame = panelFrame
	if frame ~= nil then
		UiKit.popIn(frame, 0.92, 0.2)
	end
	rebuildPanel()
end

--------------------------------------------------------------------
-- GUI construction
--------------------------------------------------------------------

local function buildPanelFrame(parent: ScreenGui)
	backdropButton = Views.createBackdrop(parent, closePanel)

	local frame = Instance.new("Frame")
	frame.Name = "ShopPanel"
	frame.AnchorPoint = Vector2.new(0, 0)
	frame.Position = UDim2.fromOffset(PANEL_MARGIN, PANEL_TOP_INSET)
	-- Bottom edge on the thumb-safe line: every interactive row above the
	-- bottom-25% zone (§13.1), one-tap dismissible, counter stays visible.
	frame.Size = UDim2.new(0, PANEL_WIDTH, 1 - THUMB_ZONE_FRACTION, -(PANEL_TOP_INSET + THUMB_SAFE_MARGIN))
	frame.BackgroundColor3 = COLOR_PANEL
	frame.BackgroundTransparency = 0.05
	frame.Visible = false
	frame.ZIndex = 5
	makeCorner(frame, 14)
	UiKit.addGradient(frame, UiKit.Colors.NavyLight, UiKit.Colors.NavyDark, 90)
	UiKit.addStroke(frame, UiKit.Colors.Outline, 3)
	frame.Parent = parent

	local title = Instance.new("TextLabel")
	title.Name = "PanelTitle"
	title.Position = UDim2.fromOffset(14, 10)
	title.Size = UDim2.new(1, -80, 0, 30)
	title.BackgroundTransparency = 1
	title.TextColor3 = COLOR_GOLD_TEXT
	title.Font = Enum.Font.GothamBold
	title.TextSize = 21
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = brandingDisplayName() -- §15.3: the game name renders ONLY from Branding
	title.Active = false
	title.Parent = frame

	local closeButton =
		UiKit.createPillButton("CloseButton", "X", "danger", UDim2.fromOffset(CLOSE_BUTTON_SIZE, CLOSE_BUTTON_SIZE))
	closeButton.AnchorPoint = Vector2.new(1, 0)
	closeButton.Position = UDim2.new(1, -10, 0, 10)
	closeButton.TextSize = 20
	closeButton.Parent = frame
	closeButton.Activated:Connect(closePanel)

	local body = Instance.new("ScrollingFrame")
	body.Name = "PanelBody"
	body.Position = UDim2.fromOffset(8, 52)
	body.Size = UDim2.new(1, -16, 1, -62)
	body.BackgroundTransparency = 1
	body.BorderSizePixel = 0
	body.ScrollBarThickness = 6
	body.CanvasSize = UDim2.new(0, 0, 0, 0)
	body.AutomaticCanvasSize = Enum.AutomaticSize.Y
	body.ScrollingDirection = Enum.ScrollingDirection.Y
	body.Parent = frame

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 6)
	layout.Parent = body

	panelFrame = frame
	panelTitle = title
	panelBody = body
end

local function buildOpenButtons(parent: ScreenGui)
	-- Right-edge context column (§13.5: panels/buttons dock the edges),
	-- stacked upward from the thumb-safe line. Each button opens its panel;
	-- visibility is proximity-polled, never auto-opened (§13.4).
	local entries: { { id: string, label: string } } = {
		{ id = "shop", label = "Open Shop" },
		{ id = "charts", label = "Open Charts" },
		{ id = "board", label = "Open Board" },
		{ id = "museum", label = "Open Museum" },
		{ id = "crew", label = "Open Crew" },
		-- M5 entries: stand-gated like the rest (invisible until a
		-- MarketStand / WardrobeStand tag exists — see TAG_TO_PANEL).
		{ id = "store", label = "Open Store" },
		{ id = "wardrobe", label = "Open Wardrobe" },
	}
	local yOffset = THUMB_SAFE_MARGIN
	for index, entry in entries do
		local button = UiKit.createPillButton(
			"Open_" .. entry.id,
			entry.label,
			"teal",
			UDim2.fromOffset(OPEN_BUTTON_WIDTH, OPEN_BUTTON_HEIGHT)
		)
		button.AnchorPoint = Vector2.new(1, 1)
		button.Position = UDim2.new(1, -12, 1 - THUMB_ZONE_FRACTION, -yOffset)
		button.TextSize = 16
		button.Visible = false
		button.Parent = parent
		local id = entry.id
		button.Activated:Connect(function()
			if openPanelId == id then
				closePanel()
			else
				ShopController.open(id)
			end
		end)
		openButtons[id] = button
		yOffset += OPEN_BUTTON_HEIGHT + 6
		if index == #entries then
			-- The odds toggle rides the bottom of the same column.
			local toggle = Instance.new("TextButton")
			toggle.Name = "Open_Odds"
			toggle.AnchorPoint = Vector2.new(1, 1)
			toggle.Position = UDim2.new(1, -12, 1 - THUMB_ZONE_FRACTION, -yOffset)
			toggle.Size = UDim2.fromOffset(OPEN_BUTTON_WIDTH, OPEN_BUTTON_HEIGHT)
			toggle.BackgroundColor3 = COLOR_PANEL
			toggle.BackgroundTransparency = 0.2
			toggle.TextColor3 = COLOR_TEAL
			toggle.Font = Enum.Font.GothamBold
			toggle.TextSize = 18
			toggle.Text = "Dig Odds"
			toggle.Active = true
			toggle.AutoButtonColor = true
			toggle.Visible = false
			makeCorner(toggle, 10)
			toggle.Parent = parent
			toggle.Activated:Connect(function()
				if openPanelId == "odds" then
					closePanel()
				else
					ShopController.open("odds", contextDigSiteId)
				end
			end)
			oddsToggleButton = toggle
		end
	end
end

--------------------------------------------------------------------
-- Context polling + stand prompt seams
--------------------------------------------------------------------

local TAG_TO_PANEL = {
	ShopStand = "shop",
	CartographerStand = "charts",
	QuestBoard = "board",
	MuseumKiosk = "museum",
	MuseumPodium = "museum",
	CrewQuarters = "crew",
	-- M5 seams (no stand carries these tags in the current world build — the
	-- panels stay reachable via renderShop's nav rows until a world pass
	-- tags them; KEEP STABLE with any future MonetizationService/world
	-- stand builder, buildM3Stand precedent IslandService/init.luau:1423).
	MarketStand = "store",
	WardrobeStand = "wardrobe",
}

-- siteId from a dig pad: IslandService names every node "DigPad_" .. siteId
-- (KEEP STABLE, IslandService/init.luau:164-165).
local function siteIdFromPad(pad: Instance): string?
	local name = pad.Name
	if name:sub(1, #"DigPad_") == "DigPad_" then
		return name:sub(#"DigPad_" + 1)
	end
	return nil
end

-- Stand prompts are real trigger surfaces (QuestService binds QuestBoardPrompt
-- with NO server handler — QuestService/init.luau:1193-1194; EconomyService
-- binds the shop stand family): the client opens its panel on Triggered.
local function hookStandPrompt(prompt: ProximityPrompt, panelId: string)
	table.insert(
		connections,
		prompt.Triggered:Connect(function(player: Player)
			if player ~= Players.LocalPlayer then
				return -- another player triggered it; not our surface
			end
			ShopController.open(panelId)
		end)
	)
end

local function bindStandInstance(inst: Instance)
	if not inst:IsA("BasePart") then
		return
	end
	local panelId: string? = nil
	for _, tag in inst:GetTags() do
		local mapped = TAG_TO_PANEL[tag]
		if mapped ~= nil then
			panelId = mapped
			break
		end
	end
	if panelId == nil then
		return
	end
	for _, child in inst:GetChildren() do
		if child:IsA("ProximityPrompt") then
			hookStandPrompt(child, panelId)
		end
	end
	table.insert(
		connections,
		inst.ChildAdded:Connect(function(child: Instance)
			if child:IsA("ProximityPrompt") then
				hookStandPrompt(child, panelId)
			end
		end)
	)
end

local function nearestTaggedWithin(tag: string, position: Vector3, maxDistance: number): BasePart?
	local best: BasePart? = nil
	local bestDistance = maxDistance
	for _, inst in CollectionService:GetTagged(tag) do
		if inst:IsA("BasePart") then
			local distance = (position - inst.Position).Magnitude
			if distance <= bestDistance then
				bestDistance = distance
				best = inst
			end
		end
	end
	return best
end

local function updateContexts()
	local character = Players.LocalPlayer.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root == nil or not root:IsA("BasePart") then
		contextDigSiteId = nil
		for _, button in openButtons do
			button.Visible = false
		end
		if oddsToggleButton ~= nil then
			oddsToggleButton.Visible = false
		end
		return
	end
	local position = root.Position
	for panelId, button in openButtons do
		-- Reverse lookup: which stand tag owns this panel id (first match).
		local visible = false
		for tag, mappedPanel in TAG_TO_PANEL do
			if mappedPanel == panelId and nearestTaggedWithin(tag, position, STAND_OPEN_DISTANCE) ~= nil then
				visible = true
				break
			end
		end
		button.Visible = visible
	end
	local digPad = nearestTaggedWithin("DigSite", position, DIG_ODDS_DISTANCE)
	contextDigSiteId = if digPad ~= nil then siteIdFromPad(digPad) else nil
	if oddsToggleButton ~= nil then
		oddsToggleButton.Visible = contextDigSiteId ~= nil
	end
end

--------------------------------------------------------------------
-- Remote handlers
--------------------------------------------------------------------

local function onProfileSync(payload: unknown)
	if type(payload) ~= "table" then
		return
	end
	latestProfile = payload
	if openPanelId ~= nil then
		rebuildPanel() -- server truth changed while a panel is open
	end
end

--------------------------------------------------------------------
-- M4 squad row (§5.3 step 1): CrewQuestService pushes the squad slot's
-- pre-accept board row over the SAME SquadQuestState surface as the crew-HUD
-- tracker chip, marked `board = true` with `board*` states. The two payload
-- families stay disjoint: the tracker payloads carry no marker (this handler
-- ignores them) and CrewHudController's onSquadQuestState has no branch for
-- the board* states (it ignores these). Validated field by field — a
-- malformed push keeps the previous row (fail silent, §5.1 posture).
--------------------------------------------------------------------

local function onSquadBoardRow(payload: unknown)
	if type(payload) ~= "table" then
		return
	end
	local data = payload :: any
	if data.board ~= true then
		return -- a tracker-chip payload (crew-HUD push), not a board row
	end
	local state = data.state
	if state ~= BOARD_ROW_AVAILABLE and state ~= BOARD_ROW_ACTIVE and state ~= BOARD_ROW_DONE then
		return
	end
	local questId = data.questId
	local objective = data.objective
	local target = data.target
	local payoutEach = data.payoutEach
	local minCrew = data.minCrew
	if type(questId) ~= "string" or type(objective) ~= "string" then
		return
	end
	if type(target) ~= "number" or target <= 0 then
		return
	end
	if type(payoutEach) ~= "number" or payoutEach < 0 then
		return
	end
	if type(minCrew) ~= "number" or minCrew < 2 then
		return
	end
	local progress = data.progress
	latestSquadBoardRow = {
		state = state,
		questId = questId,
		objective = objective,
		target = math.floor(target),
		progress = if type(progress) == "number" and progress >= 0 then math.floor(progress) else 0,
		payoutEach = math.floor(payoutEach),
		minCrew = math.floor(minCrew),
	}
	if openPanelId == "board" then
		rebuildPanel() -- the slot's state changed while the board is open
	end
end

--------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------

-- Builds the panels and binds the seams. Idempotent: a second call is a
-- no-op. The client bootstrap (src/client/main.client.lua) calls this once,
-- after HudController.init() (the chip opener + toast surface it borrows).
function ShopController.init()
	if initialized then
		return
	end
	initialized = true
	running = true

	if not catalogsReady then
		warn("[ShopController] ProfileData v2 catalogs missing — panels degrade to 'catalog unavailable'")
	end
	if not m5CatalogsReady then
		warn(
			"[ShopController] ProductCatalog M5 tables missing — store/odds/wardrobe panels degrade to 'M5 catalog unavailable'"
		)
	end

	local player = Players.LocalPlayer
	if player == nil then
		initialized = false
		running = false
		warn("[ShopController] no LocalPlayer — panels not built")
		return
	end

	gui = HudController.buildScreenGui("KrakenShopPanels", 15)
	table.insert(ownedInstances, gui)
	buildPanelFrame(gui)
	buildOpenButtons(gui)

	-- Daily chip seam (§9.2): the chip's tap opens THIS controller's board.
	HudController.setBoardOpener(function()
		ShopController.open("board")
	end)

	-- Stand prompt seams (bind by tag; prompts may arrive after boot).
	for tag in TAG_TO_PANEL do
		for _, inst in CollectionService:GetTagged(tag) do
			bindStandInstance(inst)
		end
		table.insert(connections, CollectionService:GetInstanceAddedSignal(tag):Connect(bindStandInstance))
	end

	table.insert(connections, getRemote("ProfileSync").OnClientEvent:Connect(onProfileSync))

	-- M4 squad row seams (§5.3 step 1 / §12.5): bounded waits (CrewQuestService's
	-- REMOTE_WAIT_TIMEOUT idiom) — a missing remote degrades to "no squad row /
	-- inert Take tap", never a hung boot. The board row rides SquadQuestState
	-- (`board = true` payloads); the tracker-chip payloads carry no marker and
	-- are ignored by onSquadBoardRow.
	local remotes = ReplicatedStorage:WaitForChild(REMOTES_FOLDER_NAME, REMOTE_WAIT_TIMEOUT)
	if remotes ~= nil then
		remotesFolder = remotes -- warm getRemote's folder cache
		squadBoardRemote = remotes:WaitForChild("SquadQuestState", REMOTE_WAIT_TIMEOUT) :: RemoteEvent?
		acceptSquadQuestRemote = remotes:WaitForChild("AcceptSquadQuest", REMOTE_WAIT_TIMEOUT) :: RemoteEvent?
		-- M5 §12.5 EquipCosmetic (wardrobe equip taps): same bounded-wait
		-- posture. RollCrate is deliberately NOT bound here — ProductCatalog
		-- pins the crate roll inside the server's ProcessReceipt ("crate →
		-- one §9.2 roll", §8.5 step 3), so the client's only crate affordance
		-- is the native purchase prompt; the roll's results arrive via
		-- ProfileSync (pity / ownedCosmetics / styleVouchers, §12.4).
		equipCosmeticRemote = remotes:WaitForChild("EquipCosmetic", REMOTE_WAIT_TIMEOUT) :: RemoteEvent?
	end
	if squadBoardRemote ~= nil then
		table.insert(connections, (squadBoardRemote :: RemoteEvent).OnClientEvent:Connect(onSquadBoardRow))
	else
		warn(
			"[ShopController] SquadQuestState missing after "
				.. REMOTE_WAIT_TIMEOUT
				.. "s — the board renders no squad row (is the M4 remote in main.server.lua's REMOTE_NAMES?)"
		)
	end
	if acceptSquadQuestRemote == nil then
		warn(
			"[ShopController] AcceptSquadQuest missing after "
				.. REMOTE_WAIT_TIMEOUT
				.. "s — the squad slot cannot be accepted (§12.5)"
		)
	end
	if equipCosmeticRemote == nil then
		warn(
			"[ShopController] EquipCosmetic missing after "
				.. REMOTE_WAIT_TIMEOUT
				.. "s — wardrobe equip taps degrade to a toast (is the M5 remote in main.server.lua's REMOTE_NAMES?)"
		)
	end

	-- §8.3.3: the owned booster's remaining time is a REAL timer — a 1 Hz
	-- refresh of the live label while the store panel is open. This is the
	-- only countdown in any shop surface (§9.4 bans the fake ones; a real
	-- timer on an owned item is explicitly honest).
	task.spawn(function()
		while running do
			if openPanelId == "store" then
				updateBoosterTimerLabel()
			end
			task.wait(BOOSTER_TICK_SECONDS)
		end
	end)

	-- Context polling (open-button visibility), HudController's 10 Hz rhythm.
	task.spawn(function()
		while running do
			updateContexts()
			task.wait(CONTEXT_POLL_INTERVAL)
		end
	end)

	print("[ShopController] panels built; board opener registered on the daily chip")
end

-- Tears the panels down (disconnects, stops polling, destroys instances).
function ShopController.destroy()
	running = false
	for _, conn in connections do
		conn:Disconnect()
	end
	connections = {}
	for _, inst in ownedInstances do
		inst:Destroy()
	end
	ownedInstances = {}
	gui = nil
	panelFrame = nil
	panelTitle = nil
	panelBody = nil
	openPanelId = nil
	oddsSiteId = nil
	openButtons = {}
	oddsToggleButton = nil
	contextDigSiteId = nil
	latestProfile = nil
	latestSquadBoardRow = nil
	acceptSquadQuestRemote = nil
	squadBoardRemote = nil
	equipCosmeticRemote = nil
	boosterDetailLabel = nil
	initialized = false
end

return ShopController
