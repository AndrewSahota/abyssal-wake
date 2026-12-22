--!strict
-- CompassController — client compass for Kraken Seas M3
-- (SPEC-M3 §13.3, §13.1, OQ-11; provenance AUDIT §4.2 fog-blindness). Owns,
-- in one "KrakenCompass" ScreenGui (DisplayOrder above KrakenHud's 10):
--
--   * The top-center compass bar: full-width, ≤ 10% of screen height,
--     always present (§13.1). This bar supersedes HudController's retired
--     fixed-objective strip (see HudController's header — §13.3 cites AUDIT
--     §4.2 as its provenance and generalizes the pointer to the priority
--     chain below).
--   * Priority chain (§13.3, highest first — one ACTIVE marker + dimmed
--     secondary markers):
--       1. Active quest target (island/task — mapped from the board's
--          uncompleted quests through the client display table below; the
--          catalog's objective text stays the WHAT),
--       2. Unclaimed free marked site (§9.5 step 5) — dimmed secondary when
--          a quest target outranks it,
--       3. Current voyage destination (next unlocked island's pontoon),
--       4. Locked islands: DIMMED markers with a lock glyph + the EXACT
--          requirement text ("Needs Jungle Chart + 1× Skeleton Map Piece",
--          built from the frozen CHART_CATALOG — never paraphrased). Tapping
--          a locked marker opens ShopController's chart panel (§13.2: even
--          deliberately non-button-styled markers respond).
--   * Kraken-waters warning marker (OQ-11: the M3 compass owns it): a red
--     pinned chip reads "Kraken Waters" while the player's position
--     classifies into CombatData's deepKrakenBand (or its discovery
--     approach, Z ≤ -1500 — SPEC-M2 §7.1's band-discovery line). No other
--     UI carries this warning.
--   * Every marker shows heading (position on the bar + edge arrows past
--     ±60°) + live stud distance (§13.3). Distances > 1000 studs rely on
--     the island landmarks for final approach (§3.1 silhouette rule).
--   * Smooth, stable display: exponential position smoothing and edge-latching
--     hysteresis prevent chip jitter and edge-flipping when looking away.
--
-- Read-only: this controller fires no remotes — the compass only points.
-- Targets re-resolve from ProfileSync (via HudController.getProfile) plus a
-- slow poll for world changes (marked-site spawn/despawn, §9.5).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
-- NOTE: TweenService is deliberately NOT required at module scope — it is
-- resolved lazily inside pulseChip. The Lune test harness
-- (src/tests/run.luau) loads this module under a game:GetService mock with
-- a fixed service allowlist that cannot mock TweenService, and the flash
-- path never runs in tests (pure live-client behavior).

local CombatData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CombatData"))
local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local HudController = require(script.Parent:WaitForChild("HudController"))
local ShopController = require(script.Parent:WaitForChild("ShopController"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))

--------------------------------------------------------------------
-- Frozen catalog reads (SPEC-M3 §2.5 / §5.2; read verbatim, fail-soft)
--------------------------------------------------------------------

local CATALOGS: any = ProfileData
local CHART_CATALOG: { [string]: any }? = CATALOGS.CHART_CATALOG
local CHART_LADDER: { string }? = CATALOGS.CHART_LADDER

--------------------------------------------------------------------
-- Tunables — TUNE HERE AT PLAYTEST
--------------------------------------------------------------------

-- Bar geometry (§13.1): full-width, top-center, ≤ 10% screen height. 48 px
-- is 6.7% of a 720 px viewport. CombatController's banner parks at y 46
-- (BANNER_TOP_Y, parked "below HudController's waypoint strip" — now this
-- bar); the 2 px kiss while a banner is up is cosmetic, banners are
-- transient and display-only.
local BAR_HEIGHT = 48 -- px
local BAR_PAD_X = 6 -- px inner horizontal padding
local ACTIVE_CHIP_WIDTH = 240 -- px
local SECONDARY_CHIP_WIDTH = 190 -- px
local LOCKED_CHIP_WIDTH = 320 -- px (fits the exact requirement text)
local CHIP_HEIGHT = 40 -- px inside the 48 px bar
local MARKER_BEARING_RANGE = 60 -- deg of camera arc mapped across the bar
local TARGET_POLL_INTERVAL = 0.5 -- s (marked-site/quest re-resolve cadence)
local UIKIT_COLORS: any = if type(UiKit) == "table" and type((UiKit :: any).Colors) == "table"
	then (UiKit :: any).Colors
	else nil
local ACTIVE_COLOR = if UIKIT_COLORS ~= nil then UIKIT_COLORS.TextGold else Color3.fromRGB(255, 220, 96) -- gold (objective family)
local LOCKED_COLOR = if UIKIT_COLORS ~= nil then UIKIT_COLORS.TextMuted else Color3.fromRGB(172, 188, 212) -- dimmed grey (§13.3)
local WARNING_COLOR = if UIKIT_COLORS ~= nil then UIKIT_COLORS.Coral else Color3.fromRGB(242, 92, 84) -- kraken-waters red
local SMOOTH_RATE = 20 -- lerp damping rate (1/s) for buttery chip motion
local REAR_HYSTERESIS_DEG = 150 -- deadband threshold to prevent edge flipping jitter
-- Kraken-waters discovery approach (SPEC-M2 §7.1's "marked on the compass as
-- 'Deep Waters' once the player first crosses Z = -1500"). Rescaled for the
-- expanded archipelago grid (SPEC-ARCHIPELAGO-MODERNIZATION Phase 5.4): the
-- deep kraken band edge moved to Z = -8500 (CombatData WATERS.deepKrakenBand
-- MaxZ), and the pre-band discovery run keeps its M2 warning duration by
-- scaling the old 3000-stud approach gap (−1500 vs −4500) by the 1.732×
-- linear grid factor (~5200 studs) — preserves ~40 s of warning at the
-- compensated 130 studs/s cruising speed.
local KRAKEN_APPROACH_Z = -3300 -- TUNE HERE AT PLAYTEST

-- Island landing pontoons + harbor stands the compass points at — mirrored
-- from 8 organic archipelago coordinates (§2.2, rescaled per
-- SPEC-ARCHIPELAGO-MODERNIZATION §1).
-- TUNE HERE WHEN ISLANDS MOVE
local POINTS: { [string]: Vector3 } = {
	harbor = Vector3.new(-400, 2, 800),
	cherry_blossom = Vector3.new(1330, 2, -2320),
	whispering_cove = Vector3.new(-2480, 2, 2530),
	smugglers_atoll = Vector3.new(5140, 2, 450),
	desert = Vector3.new(6180, 2, -3700),
	jungle = Vector3.new(-3860, 2, -2660),
	pirate_fort = Vector3.new(-6290, 2, -5090),
	burnt = Vector3.new(3410, 2, -9590),
	vendor = Vector3.new(-300, 3.5, 1460),
	museum = Vector3.new(-255, 3.5, 1460),
}

local ISLAND_DISPLAY: { [string]: string } = {
	harbor = "Harbor",
	cherry_blossom = "Cherry Blossom",
	whispering_cove = "Whispering Cove",
	smugglers_atoll = "Smuggler's Atoll",
	desert = "Desert",
	jungle = "Jungle",
	pirate_fort = "Pirate Fort",
	burnt = "Burnt",
	vendor = "VendorStand",
	museum = "Museum",
}

-- Aliases to guarantee lookups never fail across PascalCase, snake_case or suffix variants
local ISLAND_ALIASES: { [string]: string } = {
	harborbay = "harbor",
	harborisland = "harbor",
	cherrylagoon = "cherry_blossom",
	cherryisland = "cherry_blossom",
	whisperingcove = "whispering_cove",
	whisperingcoveisland = "whispering_cove",
	smugglersatoll = "smugglers_atoll",
	smugglersatollisland = "smugglers_atoll",
	desertshoals = "desert",
	desertisland = "desert",
	jungleruins = "jungle",
	jungleisland = "jungle",
	piratefort = "pirate_fort",
	piratefortisland = "pirate_fort",
	burntisland = "burnt",
}

-- §13.3 priority 1 — WHERE each quest sends the player, keyed by the frozen
-- DAILY_QUEST_CATALOG ids (the objective text is the WHAT; this maps the
-- bearings). Location-free objectives (win_ambush, sail_two_k, dig_any_five,
-- two_island_dig, three_island_dig, sail_five_k, ambush_two_wins) have no
-- single bearing and fall through to the next priority instead of pointing
-- somewhere false.
local QUEST_TARGETS: { [string]: string } = {
	dig_three_cherry = "cherry_blossom",
	deliver_petal_box = "cherry_blossom",
	desert_wreck_two = "desert",
	jungle_wood = "jungle",
	light_beacon = "burnt",
	sell_hundred = "vendor",
	donate_artifact = "museum",
	-- DUAL-PC-MASTER-PLAN Phase 2 (quest-pool 12+): bearing rows for the five
	-- new ids that point at a single site. dig_any_five, two_island_dig,
	-- sail_five_k and ambush_two_wins are deliberately absent — they are
	-- location-free (any island / multiple islands) and fall through like
	-- win_ambush/sail_two_k above.
	three_sales = "vendor",
	sell_five_hundred = "vendor",
	donate_two_artifacts = "museum",
	desert_wreck_five = "desert",
	jungle_fruit = "jungle",
}

--------------------------------------------------------------------
-- Palette (greybox: matches HudController's panel family)
--------------------------------------------------------------------

local COLOR_PANEL = if UIKIT_COLORS ~= nil then UIKIT_COLORS.NavyDark else Color3.fromRGB(16, 26, 42)
local COLOR_TEXT = if UIKIT_COLORS ~= nil then UIKIT_COLORS.TextPrimary else Color3.fromRGB(255, 248, 228)

--------------------------------------------------------------------
-- Module state
--------------------------------------------------------------------

export type TargetKind = "active" | "secondary" | "locked"

export type Target = {
	id: string,
	kind: TargetKind,
	label: string,
	requirement: string?, -- locked markers carry the exact §13.3 text
	-- Dynamic providers re-read world state (the marked site pad moves);
	-- fixed targets capture their Vector3.
	position: Vector3?,
	provider: (() -> Vector3?)?,
}

type ChipSmoothState = {
	smoothX: number?,
	pinnedEdge: ("left" | "right")?,
}

local CompassController = {}

local initialized = false
local running = false
local connections: { RBXScriptConnection } = {}

local bar: Frame? = nil
local notch: Frame? = nil
local headingReadout: TextLabel? = nil
local warningChip: TextLabel? = nil
local chips: { GuiObject } = {}
local chipStates: { [string]: ChipSmoothState } = {}
local currentTargets: { Target } = {}
local lastSignature = ""

--------------------------------------------------------------------
-- Navigational Helpers (Cardinal, Headings, Aliases)
--------------------------------------------------------------------

local CARDINALS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }

local function getCardinal(degrees: number): string
	local index = math.floor(((degrees + 22.5) % 360) / 45) + 1
	return CARDINALS[index] or "N"
end

local function normalizeIslandKey(key: string): string
	local direct = string.lower(key)
	if POINTS[direct] ~= nil or ISLAND_DISPLAY[direct] ~= nil then
		return direct
	end
	local stripped = string.gsub(direct, "[%s_%-]", "")
	if ISLAND_ALIASES[stripped] ~= nil then
		return ISLAND_ALIASES[stripped]
	end
	local noIsland = string.gsub(stripped, "island$", "")
	if ISLAND_ALIASES[noIsland] ~= nil then
		return ISLAND_ALIASES[noIsland]
	end
	return direct
end

local function islandDisplayName(islandKey: string): string
	local normalized = normalizeIslandKey(islandKey)
	return ISLAND_DISPLAY[normalized] or ISLAND_DISPLAY[islandKey] or islandKey
end

local function pointFor(key: string): Vector3?
	if POINTS[key] ~= nil then
		return POINTS[key]
	end
	local normalized = normalizeIslandKey(key)
	return POINTS[normalized]
end

local function getTargetHeading(position: Vector3, rootPosition: Vector3): (number, string)
	local delta = position - rootPosition
	local heading = (math.deg(math.atan2(delta.X, -delta.Z)) + 360) % 360
	return heading, getCardinal(heading)
end

--------------------------------------------------------------------
-- Target resolution (§13.3 priority chain)
--------------------------------------------------------------------

local function utcToday(): number
	return math.floor(os.time() / 86400) -- §9.1 convention
end

-- The live marked-site pad (§9.5): one at a time, despawned when used or
-- expired — nil when there is nothing to point at.
local function markedSitePart(): BasePart?
	for _, inst in CollectionService:GetTagged("MarkedSite") do
		if inst:IsA("BasePart") then
			return inst
		end
	end
	return nil
end

local function unclaimedMarkedSite(profile: any): BasePart?
	local part = markedSitePart()
	if part == nil then
		return nil
	end
	local daily = if profile ~= nil then profile.daily else nil
	if type(daily) ~= "table" then
		return nil
	end
	if daily.freeMapUsed == true then
		return nil -- claimed: the site despawns server-side; belt and braces
	end
	if type(daily.freeMapDay) ~= "number" or daily.freeMapDay ~= utcToday() then
		return nil -- yesterday's pad lingers only until its silent expiry
	end
	return part
end

local function questTarget(profile: any): string?
	local daily = if profile ~= nil then profile.daily else nil
	if type(daily) ~= "table" or type(daily.questIds) ~= "table" then
		return nil
	end
	for _, questId in daily.questIds :: { any } do
		if type(questId) == "string" then
			local claimed = type(daily.claimed) == "table" and daily.claimed[questId] == true
			local destination = QUEST_TARGETS[questId]
			-- §13.3 priority 1 is the ACTIVE quest target: skip completed
			-- quests and location-free objectives.
			if not claimed and destination ~= nil then
				return destination
			end
		end
	end
	return nil
end

-- §13.3 priority 3: the deepest chart in ladder order the player owns —
-- "next voyage destination (next unlocked island's pontoon)".
local function voyageDestination(profile: any): string
	local owned: string? = nil
	local ladder = CHART_LADDER
	local mapsOwned = if profile ~= nil then profile.mapsOwned else nil
	if ladder ~= nil and type(mapsOwned) == "table" then
		for _, chartId in ladder :: { string } do
			if (mapsOwned :: { [string]: any })[chartId] == true then
				owned = chartId
			end
		end
	end
	if owned ~= nil then
		local charts = CHART_CATALOG
		local islandId = if charts ~= nil and charts[owned] ~= nil then charts[owned].islandId else nil
		if islandId ~= nil and pointFor(islandId) ~= nil then
			return islandId
		end
	end
	return "cherry_blossom" -- M1's open island: the default voyage
end

-- §13.3 priority 4: every unowned chart in ladder order, dimmed, with its
-- EXACT requirement text from the frozen catalog (shared with ShopController
-- — same catalog, same wording rule).
local function chartRequirementText(chartId: string): string
	local charts = CHART_CATALOG
	local def = if charts ~= nil then charts[chartId] else nil
	local islandId = if def ~= nil then def.islandId else nil
	local chartName = string.format("%s Chart", if islandId ~= nil then islandDisplayName(islandId) else chartId)
	local text = "Needs " .. chartName
	if def ~= nil and type(def.keyItemId) == "string" then
		local treasure = CATALOGS.TREASURE_CATALOG
		local keyName = def.keyItemId :: string
		if type(treasure) == "table" and treasure[keyName] ~= nil then
			keyName = treasure[keyName].displayName or keyName
		end
		local count = if type(def.keyItemCount) == "number" then def.keyItemCount else 1
		text = string.format("%s + %d× %s", text, count, keyName)
	end
	return text
end

local function computeTargets(): { Target }
	local targets: { Target } = {}
	local profile = HudController.getProfile()

	-- 1. Active quest target.
	local questDestination = questTarget(profile)
	local activeTaken = false
	if questDestination ~= nil then
		table.insert(targets, {
			id = "quest:" .. questDestination,
			kind = "active" :: TargetKind,
			label = string.format("Quest — %s", islandDisplayName(questDestination)),
			position = pointFor(questDestination),
		})
		activeTaken = true
	end

	-- 2. Unclaimed marked site: active when no quest outranks it, dimmed
	-- secondary otherwise (§9.5 step 5: the compass shows it while
	-- unclaimed).
	local markedPart = unclaimedMarkedSite(profile)
	if markedPart ~= nil then
		table.insert(targets, {
			id = "marked",
			kind = (if activeTaken then "secondary" else "active") :: TargetKind,
			label = "Marked Site ✕",
			position = nil,
			provider = function()
				return if markedPart.Parent ~= nil then markedPart.Position else nil
			end,
		})
		activeTaken = true
	end

	-- 3. Voyage destination: active only when nothing above it exists.
	local voyage = voyageDestination(profile)
	if not activeTaken then
		table.insert(targets, {
			id = "voyage:" .. voyage,
			kind = "active" :: TargetKind,
			label = string.format("Voyage — %s", islandDisplayName(voyage)),
			position = pointFor(voyage),
		})
		activeTaken = true
	end

	-- 4. Locked islands (dimmed, exact requirement text, tap → chart panel).
	local ladder = CHART_LADDER
	local mapsOwned = if profile ~= nil then profile.mapsOwned else nil
	local processedCharts: { [string]: boolean } = {}

	if ladder ~= nil then
		for _, chartId in ladder :: { string } do
			processedCharts[chartId] = true
			local owned = type(mapsOwned) == "table" and (mapsOwned :: { [string]: any })[chartId] == true
			if not owned then
				local charts = CHART_CATALOG
				local def = if charts ~= nil then charts[chartId] else nil
				local islandId = if def ~= nil then def.islandId else nil
				table.insert(targets, {
					id = "locked:" .. chartId,
					kind = "locked" :: TargetKind,
					label = string.format("🔒 %s", if islandId ~= nil then islandDisplayName(islandId) else chartId),
					requirement = chartRequirementText(chartId),
					position = if islandId ~= nil then pointFor(islandId) else nil,
				})
			end
		end
	end

	-- Check any charts in CHART_CATALOG beyond the strict ladder for comprehensive coverage
	local charts = CHART_CATALOG
	if charts ~= nil then
		local extraChartIds: { string } = {}
		for chartId in charts do
			if not processedCharts[chartId] then
				table.insert(extraChartIds, chartId)
			end
		end
		table.sort(extraChartIds)
		for _, chartId in extraChartIds do
			local owned = type(mapsOwned) == "table" and (mapsOwned :: { [string]: any })[chartId] == true
			if not owned then
				local def = charts[chartId]
				local islandId = if def ~= nil then def.islandId else nil
				table.insert(targets, {
					id = "locked:" .. chartId,
					kind = "locked" :: TargetKind,
					label = string.format("🔒 %s", if islandId ~= nil then islandDisplayName(islandId) else chartId),
					requirement = chartRequirementText(chartId),
					position = if islandId ~= nil then pointFor(islandId) else nil,
				})
			end
		end
	end

	return targets
end

local function targetsSignature(targets: { Target }): string
	local parts: { string } = {}
	for _, target in targets do
		table.insert(parts, target.id)
	end
	return table.concat(parts, "|")
end

--------------------------------------------------------------------
-- Chip construction + per-frame placement
--------------------------------------------------------------------

local function buildChip(parent: Frame, target: Target): GuiObject
	if target.kind == "locked" then
		-- §13.2/§13.3 step 4: dimmed, lock glyph + the EXACT requirement text
		-- in one chip; deliberately NOT button-styled (must not look dead if
		-- ignored) yet it still responds — tapping opens the chart panel.
		local button = Instance.new("TextButton")
		button.Name = "Locked_" .. target.id
		button.AutoButtonColor = false -- dimmed on purpose; no hover pop
		button.Active = true
		button.Text = "" -- inner labels handle multi-line layout cleanly
		button.BackgroundColor3 = COLOR_PANEL
		button.BackgroundTransparency = 0.45
		button.BorderSizePixel = 0
		button.ZIndex = 4

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 8)
		corner.Parent = button

		local glyph = Instance.new("TextLabel")
		glyph.Name = "Glyph"
		glyph.AnchorPoint = Vector2.new(0, 0.5)
		glyph.Position = UDim2.new(0, 4, 0.5, 0)
		glyph.Size = UDim2.fromOffset(24, CHIP_HEIGHT)
		glyph.BackgroundTransparency = 1
		glyph.Font = Enum.Font.GothamBold
		glyph.TextSize = 15
		glyph.TextColor3 = LOCKED_COLOR
		glyph.Text = "🔒"
		glyph.Active = false
		glyph.ZIndex = 5
		glyph.Parent = button

		local label = Instance.new("TextLabel")
		label.Name = "Label"
		label.Position = UDim2.fromOffset(30, 3)
		label.Size = UDim2.new(1, -38, 0, 16)
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.Gotham
		label.TextSize = 13
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.TextColor3 = LOCKED_COLOR
		label.Text = string.format("%s — %s", target.label, target.requirement or "")
		label.Active = false
		label.ZIndex = 5
		label.Parent = button

		local distance = Instance.new("TextLabel")
		distance.Name = "Distance"
		distance.Position = UDim2.fromOffset(30, 20)
		distance.Size = UDim2.new(1, -38, 0, 14)
		distance.BackgroundTransparency = 1
		distance.Font = Enum.Font.Gotham
		distance.TextSize = 12
		distance.TextXAlignment = Enum.TextXAlignment.Left
		distance.TextTruncate = Enum.TextTruncate.AtEnd
		distance.TextColor3 = LOCKED_COLOR
		distance.Text = ""
		distance.Active = false
		distance.ZIndex = 5
		distance.Parent = button

		button.Parent = parent
		button.Activated:Connect(function()
			ShopController.open("charts")
		end)
		return button
	end

	-- Active/secondary markers: display-only chips (arrow glyph + label +
	-- distance line). Not tappable — they are pointers, not affordances
	-- (§13.2: nothing tappable-looking is dead; these never look tappable).
	local frame = Instance.new("Frame")
	frame.Name = "Marker_" .. target.id
	frame.BorderSizePixel = 0
	frame.BackgroundColor3 = COLOR_PANEL
	frame.BackgroundTransparency = if target.kind == "active" then 0.25 else 0.5
	frame.ZIndex = if target.kind == "active" then 10 else 8

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = frame
	UiKit.addStroke(frame, if target.kind == "active" then UiKit.Colors.OutlineGold else UiKit.Colors.Outline, 2)
	if target.kind == "active" then
		UiKit.addGradient(frame, UiKit.Colors.NavyLight, UiKit.Colors.NavyDark, 90)
	end

	local glyph = Instance.new("TextLabel")
	glyph.Name = "Glyph"
	glyph.AnchorPoint = Vector2.new(0, 0.5)
	glyph.Position = UDim2.new(0, 4, 0.5, 0)
	glyph.Size = UDim2.fromOffset(24, CHIP_HEIGHT)
	glyph.BackgroundTransparency = 1
	glyph.Font = Enum.Font.GothamBold
	glyph.TextSize = 16
	glyph.TextColor3 = if target.kind == "active" then ACTIVE_COLOR else LOCKED_COLOR
	glyph.Text = "▲"
	glyph.Active = false
	glyph.ZIndex = frame.ZIndex
	glyph.Parent = frame

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.Position = UDim2.fromOffset(30, 3)
	label.Size = UDim2.new(1, -38, 0, 16)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.Gotham
	label.TextSize = 13
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextColor3 = if target.kind == "active" then COLOR_TEXT else LOCKED_COLOR
	label.Text = target.label
	label.Active = false
	label.ZIndex = frame.ZIndex
	label.Parent = frame

	local distance = Instance.new("TextLabel")
	distance.Name = "Distance"
	distance.Position = UDim2.fromOffset(30, 20)
	distance.Size = UDim2.new(1, -38, 0, 14)
	distance.BackgroundTransparency = 1
	distance.Font = Enum.Font.Gotham
	distance.TextSize = 12
	distance.TextXAlignment = Enum.TextXAlignment.Left
	distance.TextTruncate = Enum.TextTruncate.AtEnd
	distance.TextColor3 = if target.kind == "active" then ACTIVE_COLOR else LOCKED_COLOR
	distance.Text = ""
	distance.Active = false
	distance.ZIndex = frame.ZIndex
	distance.Parent = frame

	frame.Parent = parent
	return frame
end

local function rebuildChips(barFrame: Frame)
	for _, chip in chips do
		chip:Destroy()
	end
	chips = {}

	-- Prune stale chip states
	local validIds: { [string]: boolean } = {}
	for _, target in currentTargets do
		validIds[target.id] = true
	end
	for id in chipStates do
		if not validIds[id] then
			chipStates[id] = nil
		end
	end

	for _, target in currentTargets do
		table.insert(chips, buildChip(barFrame, target))
	end
end

-- Camera-relative bearing (HudController.updateWaypoint's idiom): degrees,
-- 0 = straight ahead, positive = to the right. Nil when the camera looks
-- straight up/down (keep the last placement).
local function bearingTo(position: Vector3, rootPosition: Vector3, camera: Camera): number?
	local delta = position - rootPosition
	local flatDelta = Vector3.new(delta.X, 0, delta.Z)
	local flatLook = Vector3.new(camera.CFrame.LookVector.X, 0, camera.CFrame.LookVector.Z)
	if flatLook.Magnitude < 1e-3 then
		return nil
	end
	if flatDelta.Magnitude < 1e-3 then
		return 0 -- standing on the target: straight ahead
	end
	local flatRight = Vector3.new(camera.CFrame.RightVector.X, 0, camera.CFrame.RightVector.Z)
	return math.deg(math.atan2(flatDelta.Unit:Dot(flatRight.Unit), flatDelta.Unit:Dot(flatLook.Unit)))
end

-- Place one chip smoothly by bearing: within ±MARKER_BEARING_RANGE the chip's center
-- maps across the bar; past the range it pins to the bar edge with edge arrows (◀ / ▶).
-- Includes deadband hysteresis and exponential smoothing to completely prevent jitter.
local function placeChip(
	chip: GuiObject,
	target: Target,
	width: number,
	viewportWidth: number,
	rootPosition: Vector3,
	camera: Camera,
	dt: number,
	zIndex: number
)
	local provider = target.provider
	local position = if provider ~= nil then provider() else target.position
	if position == nil then
		chip.Visible = false
		return
	end
	local bearing = bearingTo(position, rootPosition, camera)
	if bearing == nil then
		return -- camera looking straight up/down: keep the last placement
	end

	local targetHeading, cardinal = getTargetHeading(position, rootPosition)
	local distance = math.floor((position - rootPosition).Magnitude + 0.5)

	-- Retrieve or initialize smoothing state
	local state = chipStates[target.id]
	if state == nil then
		state = { smoothX = nil, pinnedEdge = nil }
		chipStates[target.id] = state
	end

	-- Edge pinning hysteresis logic:
	-- When on screen (-MARKER_BEARING_RANGE to MARKER_BEARING_RANGE), unpin edge.
	-- When off screen, lock to edge with a 30° hysteresis threshold to stop edge-flipping.
	local effectiveBearing = bearing
	if bearing >= -MARKER_BEARING_RANGE and bearing <= MARKER_BEARING_RANGE then
		state.pinnedEdge = nil
		effectiveBearing = bearing
	else
		if state.pinnedEdge == "right" then
			if bearing < 0 and bearing > -REAR_HYSTERESIS_DEG then
				state.pinnedEdge = "left"
			end
		elseif state.pinnedEdge == "left" then
			if bearing > 0 and bearing < REAR_HYSTERESIS_DEG then
				state.pinnedEdge = "right"
			end
		else
			state.pinnedEdge = if bearing >= 0 then "right" else "left"
		end

		effectiveBearing = if state.pinnedEdge == "right" then MARKER_BEARING_RANGE else -MARKER_BEARING_RANGE
	end

	local halfBar = viewportWidth / 2 - BAR_PAD_X
	local clamped = math.clamp(effectiveBearing, -MARKER_BEARING_RANGE, MARKER_BEARING_RANGE)
	local targetCenterX = viewportWidth / 2 + (clamped / MARKER_BEARING_RANGE) * (halfBar - width / 2)

	-- Exponential smoothing filter (rate ~20/s)
	local alpha = math.clamp(1 - math.exp(-SMOOTH_RATE * dt), 0.05, 1.0)
	if state.smoothX == nil then
		state.smoothX = targetCenterX
	else
		state.smoothX = state.smoothX + (targetCenterX - state.smoothX) * alpha
	end

	local finalX = math.round(state.smoothX)

	chip.AnchorPoint = Vector2.new(0.5, 0)
	chip.Position = UDim2.fromOffset(finalX, 4)
	chip.Size = UDim2.fromOffset(width, CHIP_HEIGHT)
	chip.ZIndex = zIndex
	chip.Visible = true

	local glyph = chip:FindFirstChild("Glyph")
	if glyph ~= nil and glyph:IsA("TextLabel") then
		if state.pinnedEdge == "right" then
			glyph.Text = "▶" -- target past the right edge of view
		elseif state.pinnedEdge == "left" then
			glyph.Text = "◀" -- target past the left edge of view
		else
			glyph.Text = if target.kind == "locked" then "🔒" else "▲"
		end
	end

	local distanceLabel = chip:FindFirstChild("Distance")
	if distanceLabel ~= nil and distanceLabel:IsA("TextLabel") then
		-- Cleanly display target heading angle + cardinal direction + live stud distance
		distanceLabel.Text = string.format("%03d° %s · %d studs", math.round(targetHeading), cardinal, distance)
	end
end

local function updateBar(stepDt: any)
	local dt = if type(stepDt) == "number" then stepDt else (1 / 60)
	dt = math.clamp(dt, 0.001, 0.1)

	local barFrame = bar
	if barFrame == nil then
		return
	end
	local player = Players.LocalPlayer
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	local camera = workspace.CurrentCamera
	if root == nil or not root:IsA("BasePart") or camera == nil then
		barFrame.Visible = false -- dead/respawning: nothing to point from
		return
	end
	barFrame.Visible = true
	local viewport = camera.ViewportSize
	local rootPosition = root.Position

	-- Current camera heading readout on center tick
	if headingReadout ~= nil then
		local camLook = camera.CFrame.LookVector
		local camFlat = Vector3.new(camLook.X, 0, camLook.Z)
		if camFlat.Magnitude > 1e-3 then
			local camHeading = (math.deg(math.atan2(camFlat.X, -camFlat.Z)) + 360) % 360
			local camCardinal = getCardinal(camHeading)
			headingReadout.Text = string.format("%03d° %s", math.round(camHeading), camCardinal)
		end
	end

	for index, target in currentTargets do
		local chip = chips[index]
		if chip ~= nil then
			local width = if target.kind == "locked"
				then LOCKED_CHIP_WIDTH
				elseif target.kind == "active" then ACTIVE_CHIP_WIDTH
				else SECONDARY_CHIP_WIDTH
			local zIndex = if target.kind == "active" then 10 elseif target.kind == "secondary" then 8 else 4
			placeChip(chip, target, width, viewport.X, rootPosition, camera, dt, zIndex)
		end
	end

	-- OQ-11 kraken-waters warning: the M3 compass owns it. Visible while the
	-- player's position classifies as the deep band or crosses the discovery
	-- approach line; the warning is a pinned zone chip, not a bearing.
	local inKrakenWaters = false
	local position = rootPosition
	if CombatData ~= nil and type(CombatData.waters) == "function" then
		inKrakenWaters = CombatData.waters(position) == "deepKrakenBand"
	end
	if not inKrakenWaters and position.Z <= KRAKEN_APPROACH_Z then
		inKrakenWaters = true -- discovery approach (KRAKEN_APPROACH_Z = -3300, rescaled from SPEC-M2 §7.1's -1500 line)
	end
	local warning = warningChip
	if warning ~= nil then
		warning.Visible = inKrakenWaters
	end
end

--------------------------------------------------------------------
-- Target-set refresh: re-resolve the chain and rebuild chips only when the
-- set actually changed (ProfileSync + a slow world poll).
--------------------------------------------------------------------

local function refreshTargets()
	local targets = computeTargets()
	local signature = targetsSignature(targets)
	if signature ~= lastSignature then
		lastSignature = signature
		currentTargets = targets
		local barFrame = bar
		if barFrame ~= nil then
			rebuildChips(barFrame)
		end
	else
		currentTargets = targets -- same ids: keep the built chips
	end
end

--------------------------------------------------------------------
-- Waypoint flash (SPEC-DIALOGUE-INTEGRATION §5.4 revealWaypoint seam,
-- WP-02): pure TRANSIENT client feedback — this never mutates chart
-- ownership, ProfileData or any persisted state; the chart economy stays
-- untouched. Zero idle cost: no persistent connections — pulses and
-- transient chips are bounded windows that clean up after themselves.
--------------------------------------------------------------------

-- Flash tunables — TUNE HERE AT PLAYTEST
local FLASH_DURATION = 3 -- s total flash window (~3 s pin)
local FLASH_PULSE_LEGS = 6 -- out-and-back pulse legs inside the window (even)
local FLASH_PULSE_STEP = FLASH_DURATION / FLASH_PULSE_LEGS -- s per leg
local FLASH_PULSE_STROKE = 3 -- px peak highlight stroke thickness
local FLASH_COLOR = ACTIVE_COLOR -- gold highlight (objective family)

-- Per-island flash generation: a new flash for the same island bumps the
-- counter and every in-flight pulse/transient loop for that island exits on
-- its next step — tweens replace, never stack (behavior pin 4).
local flashGenerations: { [string]: number } = {}

-- Behavior pin 2 — chip visible (island already charted/shown): pulse that
-- chip in place. A transient UIStroke tweened out-and-back and destroyed
-- afterwards reverts the chip EXACTLY to its prior visual state (no
-- persistent child, no lingering property). Native TweenService only.
local function pulseChip(key: string, generation: number, chip: GuiObject)
	local TweenService = game:GetService("TweenService") -- lazy: see the service-require note above
	local stroke = Instance.new("UIStroke")
	stroke.Name = "FlashPulse"
	stroke.Color = FLASH_COLOR
	stroke.Thickness = 0
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = chip

	task.spawn(function()
		for _ = 1, FLASH_PULSE_LEGS do
			if flashGenerations[key] ~= generation or stroke.Parent == nil then
				break -- replaced by a newer flash (or the chip died)
			end
			local thickness = if stroke.Thickness == 0 then FLASH_PULSE_STROKE else 0
			local tween = TweenService:Create(
				stroke,
				TweenInfo.new(FLASH_PULSE_STEP, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
				{ Thickness = thickness }
			)
			tween:Play()
			tween.Completed:Wait()
		end
		stroke:Destroy()
	end)
end

-- Behavior pin 3's transient highlight chip: built into the compass bar at
-- the island's existing POINTS coordinates, placed every frame by the SAME
-- bearing machinery as permanent chips (placeChip), then destroyed when the
-- flash window ends. Nothing persists: no target-set mutation, no chipState
-- husk, no chart-ownership touch.
local function buildFlashChip(label: string): Frame
	local frame = Instance.new("Frame")
	frame.Name = "FlashChip"
	frame.BorderSizePixel = 0
	frame.BackgroundColor3 = COLOR_PANEL
	frame.BackgroundTransparency = 0.25
	frame.ZIndex = 11

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = frame
	UiKit.addStroke(frame, UiKit.Colors.OutlineGold, 2)
	UiKit.addGradient(frame, UiKit.Colors.NavyLight, UiKit.Colors.NavyDark, 90)

	local glyph = Instance.new("TextLabel")
	glyph.Name = "Glyph"
	glyph.AnchorPoint = Vector2.new(0, 0.5)
	glyph.Position = UDim2.new(0, 4, 0.5, 0)
	glyph.Size = UDim2.fromOffset(24, CHIP_HEIGHT)
	glyph.BackgroundTransparency = 1
	glyph.Font = Enum.Font.GothamBold
	glyph.TextSize = 16
	glyph.TextColor3 = FLASH_COLOR
	glyph.Text = "✦"
	glyph.Active = false
	glyph.ZIndex = frame.ZIndex
	glyph.Parent = frame

	local text = Instance.new("TextLabel")
	text.Name = "Label"
	text.Position = UDim2.fromOffset(30, 3)
	text.Size = UDim2.new(1, -38, 0, 16)
	text.BackgroundTransparency = 1
	text.Font = Enum.Font.Gotham
	text.TextSize = 13
	text.TextXAlignment = Enum.TextXAlignment.Left
	text.TextTruncate = Enum.TextTruncate.AtEnd
	text.TextColor3 = COLOR_TEXT
	text.Text = label
	text.Active = false
	text.ZIndex = frame.ZIndex
	text.Parent = frame

	local distance = Instance.new("TextLabel")
	distance.Name = "Distance"
	distance.Position = UDim2.fromOffset(30, 20)
	distance.Size = UDim2.new(1, -38, 0, 14)
	distance.BackgroundTransparency = 1
	distance.Font = Enum.Font.Gotham
	distance.TextSize = 12
	distance.TextXAlignment = Enum.TextXAlignment.Left
	distance.TextTruncate = Enum.TextTruncate.AtEnd
	distance.TextColor3 = FLASH_COLOR
	distance.Text = ""
	distance.Active = false
	distance.ZIndex = frame.ZIndex
	distance.Parent = frame

	return frame
end

local function flashTransientChip(key: string, generation: number, point: Vector3, barFrame: Frame)
	local flashChip = buildFlashChip(islandDisplayName(key))
	flashChip.Parent = barFrame

	local flashTarget: Target = {
		id = "flash:" .. key,
		kind = "active" :: TargetKind,
		label = islandDisplayName(key),
		position = point,
	}

	task.spawn(function()
		local elapsed = 0
		while elapsed < FLASH_DURATION do
			if flashGenerations[key] ~= generation or flashChip.Parent == nil then
				break -- replaced by a newer flash (or the bar was torn down)
			end
			local dt = RunService.RenderStepped:Wait()
			elapsed += dt

			local player = Players.LocalPlayer
			local character = if player ~= nil then player.Character else nil
			local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
			local camera = workspace.CurrentCamera
			if root ~= nil and root:IsA("BasePart") and camera ~= nil then
				placeChip(
					flashChip,
					flashTarget,
					ACTIVE_CHIP_WIDTH,
					camera.ViewportSize.X,
					root.Position,
					camera,
					dt,
					11
				)
			else
				flashChip.Visible = false -- dead/respawning: hide, keep the window
			end
		end
		flashChip:Destroy()
		chipStates[flashTarget.id] = nil -- no smooth-state husk
	end)
end

-- §5.4 dispatch target: flash a dialogue-revealed waypoint on the compass.
-- islandId is a DialogueData clientSignal island id (e.g. "CherryLagoon",
-- "SmugglersAtoll"), resolved through the controller's normal normalization
-- path (direct POINTS/ISLAND_DISPLAY hit → ISLAND_ALIASES fallback). Returns
-- true when a flash was rendered, false when the id resolves to no known
-- island (caller ignores; no error, no warn spam — behavior pin 1).
--
-- Pin routing: an ACTIVE/SECONDARY chip for the island is "already
-- charted/shown" → pulse it in place (pin 2). A LOCKED chip means the
-- island is uncharted (pin 3's explicit "locked" case) → transient chip.
-- No chip at all → transient chip.
function CompassController.flashWaypoint(islandId: string): boolean
	local key = normalizeIslandKey(islandId)
	local point = POINTS[key]
	if point == nil then
		return false -- unknown island: degrade silently
	end

	-- Replace, don't stack: any in-flight flash for this island is invalidated.
	flashGenerations[key] = (flashGenerations[key] or 0) + 1
	local generation = flashGenerations[key]
	chipStates["flash:" .. key] = nil -- stale transient smooth state

	local barFrame = bar
	if barFrame == nil then
		return false -- compass not built: nothing to flash on
	end

	local shownChip: GuiObject? = nil
	for index, target in currentTargets do
		if target.provider == nil and target.position == point then
			local chip = chips[index]
			if chip ~= nil and chip.Parent ~= nil and target.kind ~= "locked" then
				shownChip = chip
			end
			break
		end
	end

	if shownChip ~= nil then
		pulseChip(key, generation, shownChip)
		return true
	end

	flashTransientChip(key, generation, point, barFrame)
	return true
end

--------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------

-- ProfileSync arrives through this controller's own binding as well: Hud's
-- counter and the shop panels are the payload's primary consumers, but the
-- compass must re-resolve the priority chain when server truth changes
-- (chart purchased, board rolled, marked site claimed). WaitForChild-only
-- per the CONTRACT §4 consumption rule.
local function getProfileSyncConnection(): RBXScriptConnection
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	local profileSync = remotes:WaitForChild("ProfileSync") :: RemoteEvent
	return profileSync.OnClientEvent:Connect(refreshTargets)
end

-- Builds the compass bar and binds its updates. Idempotent: a second call
-- is a no-op. The client bootstrap (src/client/main.client.lua) calls this
-- once, after HudController.init() and ShopController.init() (the profile
-- reader and the chart panel it borrows).
function CompassController.init()
	if initialized then
		return
	end
	initialized = true
	running = true

	local player = Players.LocalPlayer
	if player == nil then
		initialized = false
		running = false
		warn("[CompassController] no LocalPlayer — compass not built")
		return
	end

	local gui = HudController.buildScreenGui("KrakenCompass", 12)
	bar = Instance.new("Frame")
	bar.Name = "CompassBar"
	bar.AnchorPoint = Vector2.new(0.5, 0)
	bar.Position = UDim2.fromScale(0.5, 0)
	bar.Size = UDim2.new(1, 0, 0, BAR_HEIGHT)
	bar.BackgroundColor3 = COLOR_PANEL
	bar.BackgroundTransparency = 0.35
	bar.Active = false -- the bar itself never swallows input
	bar.Selectable = false
	bar.Parent = gui
	-- The corner is inset per-chip; the full-width bar stays square-edged so
	-- it reads as the top strip, not a button.

	-- Current-camera heading notch (center tick; display-only).
	notch = Instance.new("Frame")
	notch.Name = "HeadingNotch"
	notch.AnchorPoint = Vector2.new(0.5, 0)
	notch.Position = UDim2.new(0.5, 0, 0, BAR_HEIGHT - 5)
	notch.Size = UDim2.fromOffset(2, 4)
	notch.BackgroundColor3 = COLOR_TEXT
	notch.BackgroundTransparency = 0.4
	notch.BorderSizePixel = 0
	notch.Active = false
	notch.ZIndex = 3
	notch.Parent = bar

	-- Live center heading readout
	headingReadout = Instance.new("TextLabel")
	headingReadout.Name = "HeadingReadout"
	headingReadout.AnchorPoint = Vector2.new(0.5, 1)
	headingReadout.Position = UDim2.new(0.5, 0, 1, -6)
	headingReadout.Size = UDim2.fromOffset(90, 14)
	headingReadout.BackgroundTransparency = 1
	headingReadout.Font = Enum.Font.GothamMedium
	headingReadout.TextSize = 11
	headingReadout.TextColor3 = COLOR_TEXT
	headingReadout.Text = "000° N"
	headingReadout.Active = false
	headingReadout.Selectable = false
	headingReadout.ZIndex = 3
	headingReadout.Parent = bar

	-- OQ-11 kraken-waters warning chip: pinned right, red, display-only.
	warningChip = Instance.new("TextLabel")
	warningChip.Name = "KrakenWatersWarning"
	warningChip.AnchorPoint = Vector2.new(1, 0)
	warningChip.Position = UDim2.new(1, -10, 0, 4)
	warningChip.Size = UDim2.fromOffset(150, CHIP_HEIGHT)
	warningChip.BackgroundColor3 = COLOR_PANEL
	warningChip.BackgroundTransparency = 0.25
	warningChip.TextColor3 = WARNING_COLOR
	warningChip.Font = Enum.Font.GothamBold
	warningChip.TextSize = 15
	warningChip.Text = "⚠ Kraken Waters"
	warningChip.Active = false
	warningChip.Selectable = false
	warningChip.ZIndex = 12
	local warningCorner = Instance.new("UICorner")
	warningCorner.CornerRadius = UDim.new(0, 8)
	warningCorner.Parent = warningChip
	warningChip.Visible = false
	warningChip.Parent = bar

	-- World/target changes: marked site pads spawn/despawn (§9.5) and the
	-- board re-rolls server-side; ProfileSync covers profile changes, this
	-- signal covers the world, the poll covers everything else cheaply.
	table.insert(connections, CollectionService:GetInstanceAddedSignal("MarkedSite"):Connect(refreshTargets))
	table.insert(connections, CollectionService:GetInstanceRemovedSignal("MarkedSite"):Connect(refreshTargets))
	table.insert(connections, getProfileSyncConnection())

	refreshTargets()

	-- Bearing + distance are camera-relative: update every rendered frame with delta time
	table.insert(connections, RunService.RenderStepped:Connect(updateBar))

	-- Slow poll: quest rolls / chart states that changed without a sync.
	task.spawn(function()
		while running do
			refreshTargets()
			task.wait(TARGET_POLL_INTERVAL)
		end
	end)

	print("[CompassController] compass bar built; priority chain + kraken-waters warning live")
end

-- Tears the compass down (disconnects, stops polling, destroys the gui).
function CompassController.destroy()
	running = false
	for _, conn in connections do
		conn:Disconnect()
	end
	connections = {}
	if bar ~= nil and bar.Parent ~= nil then
		bar:Destroy()
	end
	bar = nil
	notch = nil
	headingReadout = nil
	warningChip = nil
	chips = {}
	chipStates = {}
	-- Invalidate any in-flight waypoint flashes: their transient loops exit
	-- on the next step and their chips died with the bar above.
	for flashKey in flashGenerations do
		flashGenerations[flashKey] += 1
	end
	flashGenerations = {}
	currentTargets = {}
	lastSignature = ""
	initialized = false
end

-- Export module & public helpers for testing and external consumers
CompassController.POINTS = POINTS
CompassController.ISLAND_DISPLAY = ISLAND_DISPLAY
CompassController.pointFor = pointFor
CompassController.islandDisplayName = islandDisplayName
CompassController.bearingTo = bearingTo
CompassController.getTargetHeading = getTargetHeading
CompassController.getCardinal = getCardinal
CompassController.chartRequirementText = chartRequirementText
CompassController.computeTargets = computeTargets

return CompassController
