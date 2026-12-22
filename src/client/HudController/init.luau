--!strict
-- HudController — client HUD for Kraken Seas M1 (CONTRACT.md §3.7).
-- Owns, in one ScreenGui "KrakenHud":
--   * Doubloon counter (top-left) — tracks ProfileSync ONLY.
--   * Interactive "Board" prompt button (bottom-center, ≥48 px, above the
--     bottom-25% thumb-safe zone). It NEVER seats a player directly: tapping
--     it drives the Seat's server-handled ProximityPrompt via
--     InputHoldBegin/InputHoldEnd; BoatService seat:Sit stays the only
--     boarding trigger (CONTRACT.md §3.4/§3.7, audit §4.1). The desktop
--     world-prompt flow is unchanged — the button is an additional path,
--     mainly for touch.
--   * Interactive "Dig" prompt button near a tagged DigSite pad — tapping it
--     drives IslandService's hold-1.5 s server-handled ProximityPrompt the
--     same way (audit §4.1).
--   * Objective waypoint (audit §4.2): RETIRED in M3 — SPEC-M3 §13.3 (which
--     cites AUDIT §4.2 fog-blindness as its provenance) moves the objective
--     pointer into CompassController's priority compass bar. The old strip
--     pointed at ONE fixed position forever (the Cherry dig site) and would
--     contradict the compass on 4 of the 5 islands; one top-of-screen
--     navigation element instead of two. CombatController's banner slot
--     (BANNER_TOP_Y = 46) sits directly below the compass bar either way.
--   * Inventory strip at the tagged VendorStand: tapping an item fires
--     SellTreasure(itemId, FULL held stack count) (CONTRACT.md §3.6/§3.7).
--   * Doubloon feedback per SPEC-M3 §11.4: on DoubloonDelta(amount, source)
--     ONLY if the latest ProfileSync shows doubloons == amount; on mismatch
--     fire RequestSync and SKIP the sound (CONTRACT.md §3.7 — load path fires
--     sync BEFORE delta; the gate covers ALL sources). Verified adds play the
--     existing chime; verified SPEND sources (§11.3 union: hire, purchase,
--     wage, streakRepair) play a distinct short coin-spend click, never the
--     chime. Sources are resolved through the frozen Shared DOUBLOON_SOURCES
--     constant — no raw strings here.
--   * M3 daily chip (§9.2/§13.1): "N/3 daily quests" top-right (below the compass bar), ≥48 px,
--     tappable — opens the ShopController board panel through the opener
--     registered via HudController.setBoardOpener (one-way require: Shop →
--     Hud, never the reverse, so no require cycle).
--   * DigResult toasts — this module is the ONLY DigResult consumer
--     (CONTRACT.md §4). M3 siblings reuse the same toast stack through
--     HudController.showToast and flash the counter through
--     HudController.flashCounter (§13.2 unaffordable-tap feedback).
-- No text tutorial (plan §7). Remotes are consumed WaitForChild-only;
-- creation is main.server.lua's job (CONTRACT.md §3.1/§4).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")

local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))

--------------------------------------------------------------------
-- HUD feel constants — TUNE HERE AT PLAYTEST
--------------------------------------------------------------------
-- Thumb-safe zone: the bottom 25% of the screen on touch devices. Every
-- actionable prompt's BOTTOM edge sits at (1 - THUMB_ZONE_FRACTION) of screen
-- height, minus THUMB_SAFE_MARGIN px of extra clearance.
local THUMB_ZONE_FRACTION = 0.25
local THUMB_SAFE_MARGIN = 8 -- px extra clearance above the thumb zone
-- Contract minimum prompt height is 48 px; built at 64 px for touch comfort.
local MIN_PROMPT_HEIGHT = 48
local BOARD_PROMPT_HEIGHT = 64 -- px (>= MIN_PROMPT_HEIGHT)
local DIG_PROMPT_HEIGHT = 56 -- px (>= MIN_PROMPT_HEIGHT)
local PROMPT_WIDTH = 240 -- px
-- Distance (studs) at which the Board prompt shows. Mirrors BoatService's
-- BOARD_PROMPT_MAX_DISTANCE = 16 so the HUD pointer and the real trigger
-- agree on "near" (16 covers boarding straight off the dock end — see the
-- constant's comment in BoatService).
local BOARD_PROMPT_DISTANCE = 16
-- Distance (studs) for the Dig context prompt. Mirrors IslandService's
-- DIG_PROMPT_MAX_DISTANCE = 8 so the pointer never shows before the pad's
-- own ProximityPrompt is actually in range.
local DIG_PROMPT_DISTANCE = 8
-- Distance (studs) at which the sell strip shows. Slightly generous vs
-- TradeService's SELL_PROMPT_MAX_DISTANCE = 12 so the strip is up before the
-- player reaches the world "Sell All" prompt.
local SELL_STRIP_DISTANCE = 14
-- Context poll cadence (s): distance checks at 10 Hz are cheap and prompt
-- visibility does not need frame-rate precision.
local CONTEXT_POLL_INTERVAL = 0.1
-- Prompt show/hide fade (s). The Board prompt FADES on Sit (CONTRACT.md §3.7).
local PROMPT_FADE_TIME = 0.15
-- DigResult toasts: width, lifetime, fade, and max on screen (oldest is culled).
local TOAST_WIDTH = 280 -- px (toast label and ToastStack frame width)
local TOAST_DURATION = 2.5
local TOAST_FADE_TIME = 0.2
local TOAST_MAX_STACK = 4
-- Board/Dig pulse (Highlight breathing) period (s).
local PULSE_TIME = 0.6
-- Doubloon chime & coin-spend click: real tactile audio from UiKit.Sounds
local CHIME_SOUND_ID = UiKit.Sounds.CoinGain.Id
local CHIME_VOLUME = UiKit.Sounds.CoinGain.Volume
local CHIME_PLAYBACK_SPEED = UiKit.Sounds.CoinGain.Speed
local SPEND_SOUND_ID = UiKit.Sounds.CoinSpend.Id
local SPEND_VOLUME = UiKit.Sounds.CoinSpend.Volume
local SPEND_PLAYBACK_SPEED = UiKit.Sounds.CoinSpend.Speed

-- Counter flash (§13.2): the doubloon counter briefly blinks gold when a
-- panel reports an unaffordable tap, so the "Need N more doubloons" toast
-- points at something on screen.
local COUNTER_FLASH_TIME = 0.45 -- s total on+fade-back (TUNE)

-- CollectionService tags set by the geometry builders (CONTRACT.md §2).
local DIG_SITE_TAG = "DigSite"
local VENDOR_STAND_TAG = "VendorStand"
-- World instance names from the contract/sibling services. M1.7 repair:
-- BoatService builds the boat as Model "PlayerBoat_<userId>" tagged
-- "PlayerBoat" (BoatService/init.luau:196,216), so the seat is found through
-- the tag — the legacy Model "Boat" name no longer exists to be looked up.
local PLAYER_BOAT_TAG = "PlayerBoat" -- CollectionService tag on the boat Model
local SEAT_NAME = "DriverSeat" -- ...with VehicleSeat "DriverSeat"
local REMOTES_FOLDER_NAME = "Remotes"

-- Exact toast strings (CONTRACT.md §3.7).
local SUCCESS_TOAST_FORMAT = "Found %s!"
local FAILURE_TOAST_TEXT = "Nothing here…"
-- Daily chip (§9.2 board chip mirrored in the HUD corner): "%d/%d daily
-- quests". 3 = the board's quest count (§9.2 rolls 3 slots A/B/C).
local DAILY_QUEST_SLOTS = 3 -- §9.2 rolls 3 slots A/B/C
local DAILY_CHIP_TEXT_FORMAT = "%d/%d daily quests"
-- Chip fallback while no board has synced yet (first ProfileSync fills it).
local DAILY_CHIP_INITIAL_TEXT = "Daily quests —"

-- Palette (UiKit nautical navy / warm gold / coral family)
local COLOR_PANEL = UiKit.Colors.NavyDark
local COLOR_GOLD_TEXT = UiKit.Colors.TextGold
local COLOR_PROMPT_BG = UiKit.Colors.NavyBase
local COLOR_PROMPT_TEXT = UiKit.Colors.TextPrimary
local COLOR_SUCCESS_BG = UiKit.Colors.Success
local COLOR_FAILURE_BG = UiKit.Colors.Error
local PROMPT_BG_TRANSPARENCY = 0

--------------------------------------------------------------------
-- Remotes (WaitForChild-only access; created by main.server.lua at boot)
--------------------------------------------------------------------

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

type TreasureStack = ProfileData.TreasureStack

local HudController = {}

local initialized = false
local running = false
local connections: { RBXScriptConnection } = {}
local ownedInstances: { Instance } = {}

-- Latest server-truth profile (from ProfileSync). DoubloonDelta chime
-- validation and sell-tap counts read from here — never from local guesses.
local latestProfile: ProfileData.Profile? = nil
-- Validated stacks from the latest ProfileSync, for the sell strip.
local stripStacks: { TreasureStack } = {}

-- GUI references (built in HudController.init). The ScreenGui itself is
-- tracked in ownedInstances and destroyed there.
local counterPill: Frame? = nil
local counterLabel: TextLabel? = nil
local hudScreenGui: ScreenGui? = nil
local lastDoubloons: number? = nil
local hullBar: Frame? = nil
local hullBarFill: Frame? = nil
local hullBarLabel: TextLabel? = nil
local boardButton: TextButton? = nil
local digButton: TextButton? = nil
local stripFrame: Frame? = nil
local stripHeader: TextLabel? = nil
local toastFrame: Frame? = nil
local chimeSound: Sound? = nil
local spendSound: Sound? = nil
local counterFlashTween: Tween? = nil

-- M3 daily chip (§9.2/§13.1): top-right, tappable. The tap routes to the
-- board-panel opener ShopController registers via setBoardOpener; before
-- that registration lands (init order) the tap still responds — an honest
-- toast pointing at the harbor QuestBoard (zero fake UI, §13.2).
local dailyChip: TextButton? = nil
local boardOpener: (() -> ())? = nil

-- The world ProximityPrompts the HUD buttons currently drive, refreshed by
-- updateContexts: the Seat's "BoardPrompt" (BoatService parents it to
-- DriverSeat) and the dig pad's "DigPrompt" (IslandService parents it to the
-- tagged pad). Nil whenever the matching HUD button is hidden.
local boardPrompt: ProximityPrompt? = nil
local digPrompt: ProximityPrompt? = nil

-- Pulse highlight, re-parented onto whatever the current prompt points at.
local pulseHighlight: Highlight? = nil
local pulseTween: Tween? = nil

-- Fade tokens: each setPromptVisible call bumps the token so a stale
-- "hide finished" callback cannot hide a prompt button that was re-shown.
local fadeTokens: { [TextButton]: number } = {}

--------------------------------------------------------------------
-- Small UI helpers (greybox primitives only)
--------------------------------------------------------------------

local function makeCorner(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

-- Bottom-center anchor above the thumb-safe zone, shared by all prompts.
local function thumbSafePosition(): UDim2
	return UDim2.new(0.5, 0, 1 - THUMB_ZONE_FRACTION, -THUMB_SAFE_MARGIN)
end

local function buildPromptButton(name: string, text: string, height: number): TextButton
	local button = UiKit.createPillButton(name, text, "primary", UDim2.fromOffset(PROMPT_WIDTH, height))
	button.AnchorPoint = Vector2.new(0.5, 1)
	button.Position = thumbSafePosition()
	button.TextSize = 24
	button.Visible = false -- hidden until the context poll shows it
	return button
end

local function setPromptVisible(button: TextButton, visible: boolean, baseTransparency: number)
	local token = (fadeTokens[button] or 0) + 1
	fadeTokens[button] = token
	if visible then
		button.Visible = true
		button.BackgroundTransparency = 1
		button.TextTransparency = 1
		TweenService:Create(
			button,
			TweenInfo.new(PROMPT_FADE_TIME),
			{ BackgroundTransparency = baseTransparency, TextTransparency = 0 }
		):Play()
	else
		if not button.Visible then
			return
		end
		TweenService
			:Create(button, TweenInfo.new(PROMPT_FADE_TIME), { BackgroundTransparency = 1, TextTransparency = 1 })
			:Play()
		task.delay(PROMPT_FADE_TIME, function()
			if fadeTokens[button] == token and button.Parent ~= nil then
				button.Visible = false
			end
		end)
	end
end

local function startPulse(target: BasePart)
	if pulseHighlight ~= nil and pulseHighlight.Adornee == target then
		return -- already pulsing this target
	end
	if pulseTween ~= nil then
		pulseTween:Cancel()
		pulseTween = nil
	end
	if pulseHighlight == nil then
		local highlight = Instance.new("Highlight")
		highlight.Name = "HudPulse"
		highlight.FillColor = COLOR_GOLD_TEXT
		highlight.OutlineColor = Color3.fromRGB(255, 230, 120)
		highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		pulseHighlight = highlight
		table.insert(ownedInstances, highlight)
	end
	local highlight = pulseHighlight :: Highlight
	highlight.Adornee = target
	highlight.Parent = target
	highlight.FillTransparency = 0.35
	pulseTween = TweenService:Create(
		highlight,
		TweenInfo.new(PULSE_TIME, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ FillTransparency = 0.85 }
	)
	pulseTween:Play()
end

local function stopPulse()
	if pulseTween ~= nil then
		pulseTween:Cancel()
		pulseTween = nil
	end
	if pulseHighlight ~= nil then
		pulseHighlight:Destroy()
		pulseHighlight = nil
	end
end

--------------------------------------------------------------------
-- Sell strip: tapping an item fires SellTreasure(itemId, FULL held count)
--------------------------------------------------------------------

-- Count lookup happens at TAP time from the latest ProfileSync, so the count
-- we send is always the full held stack (CONTRACT.md §3.6/§3.7) — never a
-- count captured when the button was built.
local function sellStack(itemId: string)
	local profile = latestProfile
	if profile == nil then
		return -- no sync yet: nothing authoritative to sell against
	end
	for _, stack in ipairs(profile.treasureInventory) do
		if type(stack.itemId) == "string" and stack.itemId == itemId then
			if type(stack.count) == "number" and stack.count > 0 and stack.count % 1 == 0 then
				getRemote("SellTreasure"):FireServer(itemId, stack.count)
			end
			return
		end
	end
end

local function rebuildStrip()
	local frame = stripFrame
	local header = stripHeader
	if frame == nil or header == nil then
		return
	end
	for _, child in frame:GetChildren() do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end
	if #stripStacks == 0 then
		header.Text = "Sell — nothing to sell"
		return
	end
	for index, stack in ipairs(stripStacks) do
		-- Guarded entry use: stripStacks was validated in onProfileSync, but
		-- re-check before indexing the catalog (nil entries must not kill UI).
		local itemId = stack.itemId
		local def = if type(itemId) == "string" then ProfileData.TREASURE_CATALOG[itemId] else nil
		if def ~= nil then
			local button = Instance.new("TextButton")
			button.Name = "Sell_" .. itemId
			button.LayoutOrder = index
			button.Size = UDim2.new(1, 0, 0, MIN_PROMPT_HEIGHT)
			button.BackgroundColor3 = COLOR_PROMPT_BG
			button.BackgroundTransparency = 0.25
			button.TextColor3 = COLOR_PROMPT_TEXT
			button.Font = Enum.Font.Gotham
			button.TextSize = 18
			button.Text = string.format(
				"%s x%d  —  %d doubloons",
				def.displayName,
				stack.count,
				def.doubloonValue * stack.count
			)
			makeCorner(button, 8)
			button.Activated:Connect(function()
				sellStack(itemId)
			end)
			button.Parent = frame
		end
	end
end

--------------------------------------------------------------------
-- M3 daily chip (§9.2 board chip mirrored in the HUD corner, §13.1):
-- top-right, ≥48 px tall, outside the bottom-25% thumb zone, tappable —
-- opens the board panel through the registered opener (zero fake UI: before
-- ShopController registers, the tap still responds with an honest toast).
-- Declared BEFORE the remote handlers: onProfileSync refreshes the chip.
--------------------------------------------------------------------

local DAILY_CHIP_WIDTH = 210 -- px (fits "3/3 daily quests" at 18 pt)
local DAILY_CHIP_HEIGHT = 48 -- px (§13.1 chip minimum)
-- Top-RIGHT, but BELOW the compass bar: CompassController's full-width bar
-- (y 0..48, DisplayOrder 12) owns the top strip, so the chip docks under it
-- — the counter keeps the top-left slot it has held since M1.
local DAILY_CHIP_TOP_Y = 56 -- px (bar bottom 48 + 8 px inset)

local function buildDailyChip(gui: ScreenGui): TextButton
	local chip = UiKit.createPillButton(
		"DailyQuestChip",
		DAILY_CHIP_INITIAL_TEXT,
		"teal",
		UDim2.fromOffset(DAILY_CHIP_WIDTH, DAILY_CHIP_HEIGHT)
	)
	chip.AnchorPoint = Vector2.new(1, 0)
	chip.Position = UDim2.new(1, -12, 0, DAILY_CHIP_TOP_Y)
	chip.TextSize = 16
	chip.Parent = gui
	return chip
end

-- Completed = reward-granted markers among the board's quests (QuestService
-- sets claimed[questId] = true when the reward auto-grants — the no-claim-
-- button flow, §9.2 step 5). Only rows on the CURRENT board count. The
-- `daily` sub-table arrives with the ProfileData v2 payload (§2.2); it is
-- read through `any` here so the chip stays valid against either wire shape
-- (missing field → 0/3, fail-silent posture §5.1).
local function completedQuestCount(profile: ProfileData.Profile?): number
	if profile == nil then
		return 0
	end
	local daily = (profile :: any).daily
	if type(daily) ~= "table" then
		return 0
	end
	if type(daily.questIds) ~= "table" or type(daily.claimed) ~= "table" then
		return 0
	end
	local completed = 0
	for _, questId in daily.questIds :: { any } do
		if type(questId) == "string" and daily.claimed[questId] == true then
			completed += 1
		end
	end
	return math.min(completed, DAILY_QUEST_SLOTS) -- the board rolls 3 quests (§9.2)
end

local function updateDailyChip()
	local chip = dailyChip
	if chip == nil then
		return
	end
	chip.Text = string.format(DAILY_CHIP_TEXT_FORMAT, completedQuestCount(latestProfile), DAILY_QUEST_SLOTS)
end

--------------------------------------------------------------------
-- Remote handlers
--------------------------------------------------------------------

-- ProfileSync(profile): the ONLY source of truth for the counter and the
-- strip. DoubloonDelta never moves the counter (CONTRACT.md §3.7).
local function onProfileSync(payload: unknown)
	if type(payload) ~= "table" then
		return
	end
	local data = payload :: any
	if type(data.doubloons) ~= "number" then
		return
	end
	latestProfile = data :: ProfileData.Profile

	local prev = lastDoubloons
	lastDoubloons = data.doubloons

	local label = counterLabel
	if label ~= nil then
		label.Text = UiKit.formatCompact(data.doubloons)
		if prev ~= nil and prev ~= data.doubloons and hudScreenGui ~= nil then
			local delta = data.doubloons - prev
			local sign = if delta > 0 then "+" else ""
			local col = if delta > 0 then UiKit.Colors.Success else UiKit.Colors.Coral
			UiKit.spawnFloatingNumber(hudScreenGui, UDim2.fromOffset(120, 96), sign .. UiKit.formatCompact(delta), col)
			if counterPill ~= nil then
				UiKit.pulseScale(counterPill, 1.1, 0.2)
			end
		end
	end

	-- Rebuild the strip's stacks, keeping only entries sanitize would keep:
	-- itemId known to the catalog, count a positive integer (CONTRACT.md §1).
	local stacks: { TreasureStack } = {}
	if type(data.treasureInventory) == "table" then
		for _, entry in ipairs(data.treasureInventory) do
			if type(entry) == "table" then
				local itemId = (entry :: any).itemId
				local count = (entry :: any).count
				if
					type(itemId) == "string"
					and ProfileData.TREASURE_CATALOG[itemId] ~= nil
					and type(count) == "number"
					and count > 0
					and count % 1 == 0
				then
					table.insert(stacks, { itemId = itemId, count = count })
				end
			end
		end
	end
	stripStacks = stacks
	rebuildStrip()
	updateDailyChip() -- M3: the chip counts the fresh board's claimed quests
end

-- Per-source feedback kind (SPEC-M3 §11.4 over the §11.3 canonical union):
-- spend sources (hire/purchase/wage/streakRepair) get the coin-spend click;
-- everything else (adds — and any source not yet in the frozen union, e.g.
-- the M2-era self-flagged "plunder"/"krakenLoot", which are loot adds) gets
-- the reward chime. The union lives in the frozen Shared DOUBLOON_SOURCES
-- constant — this module reads it, it never re-declares kinds (§11.3 rule 4).
local function isSpendSource(source: unknown): boolean
	if type(source) ~= "string" then
		return false -- malformed source: add-chime is the neutral default
	end
	local sources = (ProfileData :: any).DOUBLOON_SOURCES
	if type(sources) ~= "table" then
		return false -- constant not landed: chime (fail-silent posture, §5.1)
	end
	local def = (sources :: { [string]: any })[source]
	if type(def) ~= "table" then
		return false
	end
	return def.kind == "spend"
end

-- DoubloonDelta(amount, source): amount = NEW total (CONTRACT.md §4).
-- Sound ONLY if the latest ProfileSync shows doubloons == amount; on
-- mismatch (or no sync yet) fire RequestSync and skip the sound — the gate
-- covers ALL sources (SPEC-M3 §11.4; CONTRACT.md §3.7). Verified events then
-- pick the sound by source kind (§11.4): spend → click, add → chime.
local function onDoubloonDelta(amount: unknown, source: unknown)
	if type(amount) ~= "number" then
		return
	end
	local profile = latestProfile
	if profile ~= nil and profile.doubloons == amount then
		if isSpendSource(source) then
			local click = spendSound
			if click ~= nil then
				click:Play()
			end
		else
			local sound = chimeSound
			if sound ~= nil then
				sound:Play()
			end
		end
	else
		getRemote("RequestSync"):FireServer()
	end
end

-- Toast stack writer — P6 top-right color-accented bars with slide/fade.
local function pushToast(text: string, backgroundColor: Color3)
	local frame = toastFrame
	if frame == nil then
		return
	end

	-- Cap the stack: cull the oldest toast beyond TOAST_MAX_STACK.
	local existing: { GuiObject } = {}
	for _, child in frame:GetChildren() do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			table.insert(existing, child :: GuiObject)
		end
	end
	while #existing >= TOAST_MAX_STACK do
		local oldest = table.remove(existing, 1)
		if oldest ~= nil then
			oldest:Destroy()
		end
	end

	local toast = UiKit.createToast(text, backgroundColor, TOAST_WIDTH)
	toast.Parent = frame
	UiKit.popIn(toast, 0.88, 0.18)

	task.delay(TOAST_DURATION, function()
		if toast.Parent == nil then
			return -- HUD destroyed while the toast was pending
		end
		local tween = TweenService:Create(toast, TweenInfo.new(TOAST_FADE_TIME), { BackgroundTransparency = 1 })
		tween:Play()
		for _, desc in toast:GetDescendants() do
			if desc:IsA("TextLabel") then
				TweenService:Create(desc, TweenInfo.new(TOAST_FADE_TIME), { TextTransparency = 1 }):Play()
			elseif desc:IsA("Frame") then
				TweenService:Create(desc, TweenInfo.new(TOAST_FADE_TIME), { BackgroundTransparency = 1 }):Play()
			elseif desc:IsA("UIStroke") then
				TweenService:Create(desc, TweenInfo.new(TOAST_FADE_TIME), { Transparency = 1 }):Play()
			end
		end
		task.wait(TOAST_FADE_TIME)
		if toast.Parent ~= nil then
			toast:Destroy()
		end
	end)
end

-- DigResult(success, itemId, doubloons): the ONLY consumer (CONTRACT.md §4).
-- doubloons is always 0 in M1 and is deliberately not bound here.
-- Mapping: success + catalog-known itemId -> success toast; anything else
-- (failure, or a "dug nothing" success with itemId nil/unknown) -> failure
-- toast. CONTRACT.md §3.5's terminal nil roll must surface as *something*.
local function onDigResult(success: unknown, itemId: unknown)
	local isSuccess = success == true
	local text = FAILURE_TOAST_TEXT
	local backgroundColor = COLOR_FAILURE_BG
	if isSuccess and type(itemId) == "string" then
		local def = ProfileData.TREASURE_CATALOG[itemId]
		if def ~= nil then
			text = string.format(SUCCESS_TOAST_FORMAT, def.displayName)
			backgroundColor = COLOR_SUCCESS_BG
		end
	end
	pushToast(text, backgroundColor)
end

-- Counter flash (§13.2): pulse the doubloon pill coral/gold on unaffordable tap.
local function flashCounter()
	local pill = counterPill
	local label = counterLabel
	if label == nil then
		return
	end
	if counterFlashTween ~= nil then
		counterFlashTween:Cancel()
		counterFlashTween = nil
	end
	if pill ~= nil then
		UiKit.pulseScale(pill, 1.14, 0.28)
	end
	label.TextColor3 = UiKit.Colors.Coral
	counterFlashTween = TweenService:Create(
		label,
		TweenInfo.new(COUNTER_FLASH_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ TextColor3 = COLOR_GOLD_TEXT }
	)
	counterFlashTween:Play()
end

--------------------------------------------------------------------
-- World context polling: which prompt applies right now?
--------------------------------------------------------------------

local seatPart: VehicleSeat? = nil

local function findSeat(): VehicleSeat?
	local seat = seatPart
	if seat ~= nil and seat.Parent ~= nil then
		return seat
	end
	-- M1.7 repair: boats are Model "PlayerBoat_<userId>" tagged "PlayerBoat"
	-- (BoatService/init.luau:196,216); the legacy Model "Boat" lookup never
	-- matched anything. Scan the tag set and pick the NEAREST boat's
	-- DriverSeat so the Board button works next to other crews' boats.
	local player = Players.LocalPlayer
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root == nil or not root:IsA("BasePart") then
		return nil -- no position to be "near" from; the context poll re-runs
	end
	local position = root.Position
	local nearest: VehicleSeat? = nil
	local nearestDistance = math.huge
	for _, boat in CollectionService:GetTagged(PLAYER_BOAT_TAG) do
		if boat:IsA("Model") then
			local found = boat:FindFirstChild(SEAT_NAME)
			if found ~= nil and found:IsA("VehicleSeat") then
				local distance = (position - found.Position).Magnitude
				if distance < nearestDistance then
					nearestDistance = distance
					nearest = found
				end
			end
		end
	end
	seatPart = nearest
	return nearest
end

-- The ProximityPrompt a context target owns, or nil. BoatService parents
-- "BoardPrompt" to the DriverSeat and IslandService parents "DigPrompt" to
-- the tagged dig pad, so one class lookup covers both without hard-coding
-- either server prompt's name here.
local function findPromptUnder(parent: Instance): ProximityPrompt?
	local found = parent:FindFirstChildOfClass("ProximityPrompt")
	if found ~= nil and found:IsA("ProximityPrompt") then
		return found
	end
	return nil
end

-- Drive a tracked world ProximityPrompt from a HUD button tap (audit §4.1):
-- begin the hold — HoldDuration = 0 prompts (Board) fire Triggered at once,
-- hold prompts (Dig, HoldDuration 1.5 s) complete on the delayed
-- InputHoldEnd. This feeds the prompt's own input path, exactly like a
-- keyboard hold on the desktop prompt; server-side handling and the desktop
-- ProximityPrompt flow are unchanged — the button is an additional path,
-- mainly for touch.
local function activatePrompt(prompt: ProximityPrompt?)
	if prompt == nil or prompt.Parent == nil or not prompt.Enabled then
		return
	end
	prompt:InputHoldBegin()
	-- End slightly AFTER HoldDuration so the hold always completes; for
	-- instant prompts the extra InputHoldEnd is a harmless no-op.
	task.delay(math.max(prompt.HoldDuration + 0.1, 0.15), function()
		if prompt.Parent ~= nil then
			prompt:InputHoldEnd()
		end
	end)
end

-- Nearest tagged BasePart within maxDistance, or nil. Tag sets are tiny in
-- M1 (1 stand, 1 dig pad), so GetTagged per poll is fine and picks up
-- late-built geometry (IslandService is built at server boot).
local function nearestTaggedWithin(tag: string, position: Vector3, maxDistance: number): BasePart?
	local best: BasePart? = nil
	local bestDistance = maxDistance
	for _, inst in ipairs(CollectionService:GetTagged(tag)) do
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
	local player = Players.LocalPlayer
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root == nil or not root:IsA("BasePart") then
		boardPrompt = nil
		digPrompt = nil
		setPromptVisible(boardButton :: TextButton, false, PROMPT_BG_TRANSPARENCY)
		setPromptVisible(digButton :: TextButton, false, PROMPT_BG_TRANSPARENCY)
		if stripFrame ~= nil then
			stripFrame.Visible = false
		end
		stopPulse()
		return
	end
	local rootPosition = root.Position

	-- Board: near the UN-SEATED boat seat. The button drives the Seat's
	-- server-handled ProximityPrompt (§3.4); boarding is still seat:Sit.
	local boardVisible = false
	local seat = findSeat()
	if seat ~= nil and seat.Occupant == nil then
		if (rootPosition - seat.Position).Magnitude <= BOARD_PROMPT_DISTANCE then
			boardVisible = true
			startPulse(seat)
			boardPrompt = findPromptUnder(seat)
		end
	end
	if not boardVisible then
		boardPrompt = nil
	end

	-- Dig: pointer at the nearest tagged pad; the button drives the pad's own
	-- server-handled ProximityPrompt (§3.5).
	local digTarget: BasePart? = nil
	if not boardVisible then
		digTarget = nearestTaggedWithin(DIG_SITE_TAG, rootPosition, DIG_PROMPT_DISTANCE)
	end
	local digVisible = digTarget ~= nil
	digPrompt = if digTarget ~= nil then findPromptUnder(digTarget) else nil

	-- Sell context: inventory strip at the tagged VendorStand.
	local stand = nearestTaggedWithin(VENDOR_STAND_TAG, rootPosition, SELL_STRIP_DISTANCE)
	local stripVisible = stand ~= nil

	-- The strip owns the bottom-center slot; prompts yield while it is up.
	if stripVisible then
		boardVisible = false
		digVisible = false
	end

	setPromptVisible(boardButton :: TextButton, boardVisible, PROMPT_BG_TRANSPARENCY)
	setPromptVisible(digButton :: TextButton, digVisible, PROMPT_BG_TRANSPARENCY)
	if stripFrame ~= nil then
		stripFrame.Visible = stripVisible
	end

	if digVisible and digTarget ~= nil then
		startPulse(digTarget)
	elseif not boardVisible then
		stopPulse()
	end

	-- P10 bottom-center display-only hull integrity bar while aboard a boat.
	local hBar = hullBar
	local hFill = hullBarFill
	local hLabel = hullBarLabel
	if hBar ~= nil and hFill ~= nil and hLabel ~= nil then
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local seated = if humanoid ~= nil and humanoid:IsA("Humanoid") then humanoid.SeatPart else nil
		local boat: Model? = nil
		if seated ~= nil then
			local cur: Instance? = seated
			while cur ~= nil do
				if cur:IsA("Model") and CollectionService:HasTag(cur, PLAYER_BOAT_TAG) then
					boat = cur
					break
				end
				cur = cur.Parent
			end
		end
		if boat ~= nil then
			local hp = boat:GetAttribute("hullHp") or boat:GetAttribute("HullHp")
			local maxHp = boat:GetAttribute("maxHp") or boat:GetAttribute("MaxHp")
			if type(hp) == "number" and type(maxHp) == "number" and maxHp > 0 then
				local frac = math.clamp(hp / maxHp, 0, 1)
				hBar.Visible = true
				hFill.Size = UDim2.new(frac, -6, 1, -6)
				hFill.BackgroundColor3 = if frac > 0.5
					then UiKit.Colors.Emerald
					elseif frac > 0.25 then UiKit.Colors.Amber
					else UiKit.Colors.Coral
				hLabel.Text = string.format("HULL %d%%", math.floor(frac * 100 + 0.5))
			else
				hBar.Visible = false
			end
		else
			hBar.Visible = false
		end
	end
end

--------------------------------------------------------------------
-- GUI construction
--------------------------------------------------------------------

local function buildGui(): ScreenGui
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local stale = playerGui:FindFirstChild("KrakenHud")
	if stale ~= nil then
		stale:Destroy() -- idempotent re-init
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "KrakenHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 10
	gui.Parent = playerGui
	table.insert(ownedInstances, gui)
	return gui
end

local function buildCounter(gui: ScreenGui): (Frame, TextLabel)
	local pill, label = UiKit.createCurrencyPill("DoubloonCounter", "coin")
	pill.Position = UDim2.fromOffset(12, 56) -- cleanly below the 48px compass bar
	pill.Parent = gui
	return pill, label
end

local function buildStrip(gui: ScreenGui): (Frame, TextLabel)
	local frame = Instance.new("Frame")
	frame.Name = "InventoryStrip"
	frame.AnchorPoint = Vector2.new(0.5, 1)
	frame.Position = thumbSafePosition()
	-- Grows UPWARD from the thumb-safe line (bottom anchor + AutomaticSize.Y).
	frame.Size = UDim2.fromOffset(300, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.BackgroundColor3 = COLOR_PANEL
	frame.BackgroundTransparency = 0.2
	frame.Visible = false
	makeCorner(frame, 10)

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 6)
	padding.PaddingBottom = UDim.new(0, 6)
	padding.PaddingLeft = UDim.new(0, 8)
	padding.PaddingRight = UDim.new(0, 8)
	padding.Parent = frame

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 4)
	layout.Parent = frame

	local header = Instance.new("TextLabel")
	header.Name = "StripHeader"
	header.LayoutOrder = 0
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, 24)
	header.TextColor3 = COLOR_GOLD_TEXT
	header.Font = Enum.Font.GothamBold
	header.TextSize = 18
	header.Text = "Sell — nothing to sell"
	header.Parent = frame

	frame.Parent = gui
	return frame, header
end

local function buildToastStack(gui: ScreenGui): Frame
	local frame = Instance.new("Frame")
	frame.Name = "ToastStack"
	frame.AnchorPoint = Vector2.new(1, 0)
	frame.Position = UDim2.new(1, -12, 0, DAILY_CHIP_TOP_Y + DAILY_CHIP_HEIGHT + 8) -- P6 top-right below daily chip
	frame.Size = UDim2.fromOffset(TOAST_WIDTH, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.BackgroundTransparency = 1

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 6)
	layout.Parent = frame

	frame.Parent = gui
	return frame
end

local function buildChime(gui: ScreenGui): Sound
	local sound = Instance.new("Sound")
	sound.Name = "DoubloonChime"
	sound.SoundId = CHIME_SOUND_ID
	sound.Volume = CHIME_VOLUME
	sound.PlaybackSpeed = CHIME_PLAYBACK_SPEED
	sound.Parent = gui
	return sound
end

-- Coin-spend click (§11.4): 2D UI sound on the HUD gui, same posture as the
-- chime — the feedback is about the BALANCE event, not a world position.
local function buildSpendClick(gui: ScreenGui): Sound
	local sound = Instance.new("Sound")
	sound.Name = "CoinSpendClick"
	sound.SoundId = SPEND_SOUND_ID
	sound.Volume = SPEND_VOLUME
	sound.PlaybackSpeed = SPEND_PLAYBACK_SPEED
	sound.Parent = gui
	return sound
end

--------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------

-- M3 sibling surface (one-way requires only — Shop/Compass require Hud, so
-- Hud never requires them back; no require cycles, per the bootstrap rules):
--   * getProfile(): the latest server-truth profile (ProfileSync payload) for
--     panel rendering. Nil until the first sync — callers re-render on their
--     own ProfileSync connections.
--   * showToast(text, bg): the shared toast stack (§13.2 feedback).
--   * flashCounter(): the §13.2 counter flash for unaffordable taps.
--   * setBoardOpener(fn): registers the daily-chip tap target (§9.2).
--   * buildScreenGui(name, displayOrder): ScreenGui factory so M3 panels
--     share KrakenHud's construction rules (ResetOnSpawn false,
--     IgnoreGuiInset, idempotent stale-name destroy).

function HudController.getProfile(): ProfileData.Profile?
	return latestProfile
end

function HudController.showToast(text: string, backgroundColor: Color3?)
	pushToast(text, if backgroundColor ~= nil then backgroundColor else COLOR_PANEL)
end

function HudController.flashCounter()
	flashCounter()
end

function HudController.setBoardOpener(opener: (() -> ())?)
	boardOpener = opener
end

-- Shared ScreenGui factory (M3 panels live in their own ScreenGuis with a
-- DisplayOrder above KrakenHud's 10 — panels overlay, never fight the HUD).
function HudController.buildScreenGui(name: string, displayOrder: number): ScreenGui
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local stale = playerGui:FindFirstChild(name)
	if stale ~= nil then
		stale:Destroy() -- idempotent re-init
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = displayOrder
	gui.Parent = playerGui
	return gui
end

-- Builds the HUD and binds remotes. Idempotent: a second call is a no-op.
-- The client bootstrap (src/client/main.client.lua) should call this once.
function HudController.init()
	if initialized then
		return
	end
	initialized = true
	running = true

	local player = Players.LocalPlayer
	if player == nil then
		initialized = false
		running = false
		warn("[HudController] no LocalPlayer — HUD not built")
		return
	end

	local gui = buildGui()
	hudScreenGui = gui
	local pill, label = buildCounter(gui)
	counterPill = pill
	counterLabel = label
	local hBar, hFill, hLabel = UiKit.createHullBar("HullIntegrityBar")
	hBar.Parent = gui
	hullBar = hBar
	hullBarFill = hFill
	hullBarLabel = hLabel
	local board = buildPromptButton("BoardPrompt", "BOARD", BOARD_PROMPT_HEIGHT)
	board.Parent = gui
	boardButton = board
	local dig = buildPromptButton("DigPrompt", "Dig", DIG_PROMPT_HEIGHT)
	dig.Parent = gui
	digButton = dig
	local frame, header = buildStrip(gui)
	stripFrame = frame
	stripHeader = header
	toastFrame = buildToastStack(gui)
	chimeSound = buildChime(gui)
	spendSound = buildSpendClick(gui)
	dailyChip = buildDailyChip(gui)

	-- Interactive HUD prompts (audit §4.1): tapping Board/Dig drives the
	-- tracked world ProximityPrompt via InputHoldBegin/InputHoldEnd. Desktop
	-- players can still use the in-world prompt exactly as before; this is an
	-- additional path, mainly for touch.
	table.insert(
		connections,
		board.Activated:Connect(function()
			activatePrompt(boardPrompt)
		end)
	)
	table.insert(
		connections,
		dig.Activated:Connect(function()
			activatePrompt(digPrompt)
		end)
	)

	-- M3 daily chip (§9.2/§13.1): tap opens the board panel via the opener
	-- ShopController registers (setBoardOpener). Until that registration
	-- lands, the tap still responds with an honest pointer (zero fake UI).
	table.insert(
		connections,
		(dailyChip :: TextButton).Activated:Connect(function()
			local opener = boardOpener
			if opener ~= nil then
				opener()
			else
				pushToast("Daily quests live at the harbor Quest Board", COLOR_FAILURE_BG)
			end
		end)
	)

	-- S->C bindings. DigResult is consumed HERE and nowhere else (§4).
	table.insert(connections, getRemote("ProfileSync").OnClientEvent:Connect(onProfileSync))
	table.insert(connections, getRemote("DoubloonDelta").OnClientEvent:Connect(onDoubloonDelta))
	table.insert(connections, getRemote("DigResult").OnClientEvent:Connect(onDigResult))

	-- Context polling (board/dig/strip visibility + pulse target).
	task.spawn(function()
		while running do
			updateContexts()
			task.wait(CONTEXT_POLL_INTERVAL)
		end
	end)

	-- Client bootstrap sync (CONTRACT.md §4: fired once, no args).
	getRemote("RequestSync"):FireServer()

	print("[HudController] HUD built; RequestSync fired")
end

-- Tears the HUD down (disconnects, stops polling, destroys instances).
function HudController.destroy()
	running = false
	for _, conn in connections do
		conn:Disconnect()
	end
	connections = {}
	stopPulse()
	for _, inst in ownedInstances do
		inst:Destroy()
	end
	ownedInstances = {}
	counterPill = nil
	counterLabel = nil
	hudScreenGui = nil
	lastDoubloons = nil
	hullBar = nil
	hullBarFill = nil
	hullBarLabel = nil
	boardButton = nil
	digButton = nil
	stripFrame = nil
	stripHeader = nil
	toastFrame = nil
	chimeSound = nil
	spendSound = nil
	if counterFlashTween ~= nil then
		counterFlashTween:Cancel()
		counterFlashTween = nil
	end
	dailyChip = nil
	boardOpener = nil
	boardPrompt = nil
	digPrompt = nil
	latestProfile = nil
	stripStacks = {}
	fadeTokens = {}
	seatPart = nil
	initialized = false
end

return HudController
