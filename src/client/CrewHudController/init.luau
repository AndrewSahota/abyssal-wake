--!strict
-- CrewHudController — the M4 crew HUD (SPEC-M4-M5-LiveOps §2.5, §4.5, §5.3
-- step 3; §16 client/Controllers row). Owns, in one crew layer over the
-- shared "KrakenHud" ScreenGui (CombatController's buildGui precedent,
-- init.luau :552-573 — KrakenHud when present, else an owned fallback):
--   * Role card (read-only, top-right BELOW the objective compass bar and the
--     M3 daily chip): the local player's role from the server's CrewRoleState
--     seat→occupant map (§2.2 step 3: "HUD role card updates within 0.5 s" —
--     this card renders on receipt, so the budget is the server's emission
--     cadence, its owner's contract). Server-assigned fact only: the card
--     renders while the map carries a seat for this player and hides the
--     moment it does not — never a client guess (§5.1). Hidden until the
--     first payload, so nothing renders pre-board (FTUE guard, §2.4).
--   * "Scoop Up" action button: 64×64 px (§2.5/§4.3 standard action size),
--     right rail above the bottom-25% thumb-safe zone, stacked clear of
--     CombatController's FIRE pill slot. It NEVER scoops directly: the tap
--     drives the server-handled "ScoopUpPrompt" world ProximityPrompt via
--     InputHoldBegin/InputHoldEnd (the HudController Board/Dig pattern,
--     :693-705) — the scoop itself is server authority (§4.3 path 1).
--   * Crew quest tracker chip: the squad slot's live objective/progress from
--     the server's SquadQuestState push (§5.3 step 3 "progress replicates to
--     the crew HUD"). Display-only (opening the board stays the daily chip's
--     job — nothing here looks tappable and is not, §2.5 zero fake UI).
--   * Overboard banner + countdown ring: the M2 HUD patterns reused — the
--     CombatController banner capsule shape (:741-813) and the honest
--     bar-form timer of its reload strip (:718-730). Presentation of the
--     §4.2 swim-back window; the server owns the real timer.
--
-- SERVER SURFACES CONSUMED (remotes are created ONLY by main.server.lua —
-- CONTRACT §4; this module WaitForChild's them, bounded + warn-and-degrade
-- on the two M4 pushes so a wiring gap hides the card/chip instead of
-- hanging the client):
--   CrewRoleState  (S→C, §12.5): (seats: { { seatId: string, role: string,
--       occupantUserId: number? } }) — the role card's only input.
--   SquadQuestState (S→C — declared by CrewQuestService, §5.3 step 3; §12.5
--       names no S→C surface for it, flagged): { questId: string,
--       objective: string, target: number, progress: number,
--       islandId: string, state: "active"|"completed"|"abandoned" }.
--   EncounterAlert (S→C, M2): the overboard beat rides the existing
--       server-notice surface — encounterType "overboard" starts the
--       banner+ring, "rescued" clears it (the MuseumService→KrakenBanner
--       reuse precedent; SPEC-M4 §12.5 adds no S→C remote for §4 either).
--       CREWSERVICE OWNER NOTE (KEEP STABLE): fire EncounterAlert("overboard",
--       <optional message>) to the overboard player when §4.1's trigger
--       marks them Overboard, and EncounterAlert("rescued", ...) when the
--       scoop lands (§4.3). A prompt named "ScoopUpPrompt" (KEEP STABLE)
--       parented to the overboard player's character is the touch path this
--       button drives.
-- Doubloon feedback needs NOTHING here: HudController's DoubloonDelta gate
-- already resolves every §11.3 source kind (add → chime — squadPayout /
-- islandCache / scoopTip are all "add"), so the shared payout chime plays
-- through the existing path.
--
-- INTEGRATOR WIRING: main.client.lua adds
--   local CrewHudController = require(clientFolder:WaitForChild("CrewHudController"))
--   CrewHudController.init()
-- after HudController.init() (any later slot works — this module only reads
-- server pushes and HudController's public toast surface). Every wire
-- payload is type-validated before use; malformed payloads degrade the
-- element, never the client (§5.1 fail-silent posture).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

-- KrakenHud family reuse (one-way require: Crew → Hud, never the reverse —
-- no require cycle, the ShopController/CompassController pattern, main.
-- client.lua :20-25): the shared toast stack for the quest-closing beats.
local HudController = require(script.Parent:WaitForChild("HudController"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))

--------------------------------------------------------------------
-- HUD feel constants — TUNE HERE AT PLAYTEST
--------------------------------------------------------------------
-- Thumb-safe zone (PROTOCOL §4.2): the bottom 25% of the screen on touch.
-- The scoop button's BOTTOM edge sits above it with clearance — the same
-- rule HudController (:56-57) and CombatController (:70-71) apply.
local THUMB_ZONE_FRACTION = 0.25
local THUMB_SAFE_MARGIN = 8 -- px extra clearance above the thumb zone

-- "Scoop Up" action button (§2.5/§4.3: 64×64 px standard action size; the
-- ≥48 px §4.2 minimum is the floor, 64 is the build size). Right rail, one
-- button-height above the FIRE pill slot (CombatController :677-697 anchors
-- FIRE at the rail's bottom edge; stacking keeps both reachable on touch).
local SCOOP_BUTTON_SIZE = 64
local SCOOP_BUTTON_MARGIN_X = 16 -- px right-rail inset (CombatController :73)
local SCOOP_BUTTON_STACK_GAP = 8 -- px between the FIRE slot and this button
-- Distance (studs) at which the scoop button shows. Mirrors the server scoop
-- prompt's own 10-stud reach (§4.3 path 1) with the HudController sell-strip
-- convention of showing the pointer slightly BEFORE the world prompt gates
-- (SELL_STRIP_DISTANCE 14 vs the sell gate's server 12, HudController :72-75;
-- the Board/Dig distances instead mirror their gates exactly, :63-71).
local SCOOP_PROMPT_DISTANCE = 12
-- The world prompt this button drives (KEEP STABLE — CrewService M4's seam,
-- see the header note). The button is display+drive only: the prompt's
-- server Triggered handler does the scoop.
local SCOOP_PROMPT_NAME = "ScoopUpPrompt"
-- Context poll cadence (s): prompt visibility does not need frame-rate
-- precision (HudController's CONTEXT_POLL_INTERVAL, :78).
local CONTEXT_POLL_INTERVAL = 0.1
-- Prompt show/hide fade (s) — HudController's PROMPT_FADE_TIME (:80).
local PROMPT_FADE_TIME = 0.15

-- Top-right stack (all read-only, all outside the thumb zone): the compass
-- bar owns y 0..48 (DisplayOrder 12) and the M3 daily chip y 56..104
-- (HudController :383-388), so the crew layer starts at 112.
local ROLE_CARD_TOP_Y = 112 -- px (chip bottom 104 + 8 px inset)
local ROLE_CARD_WIDTH = 210 -- px (matches the daily chip's width)
local ROLE_CARD_HEIGHT = 44 -- px (two 20 px rows + padding)
local TRACKER_TOP_Y = 164 -- px (role card bottom 156 + 8 px inset)
local TRACKER_WIDTH = 210 -- px
local TRACKER_HEIGHT = 56 -- px (title + wrapped objective)

-- Overboard banner + ring (§4.2): the CombatController banner capsule shape
-- one slot BELOW its y 46..94 zone so the two server-notice surfaces can
-- never collide (a kraken banner and an overboard banner may coexist). The
-- M2 fade-in is replaced by a hard show: the beat is timer-critical (the
-- window starts at the alert) and the ring must read immediately.
local BANNER_TOP_Y = 100 -- px (TUNE HERE AT PLAYTEST)
local BANNER_WIDTH = 420 -- px (CombatController BANNER_WIDTH, :76)
local BANNER_HEIGHT = 52 -- px (title + optional sub-line)
-- §4.2 swim-back timer: 20 s -- TUNE AT PLAYTEST. SPEC-M2 §10.2 pinned 25 s
-- for its own swim-back window, but no shipped M2 code implements it
-- (BoatService/init.luau :1021-1022 carries the open finding) and SPEC-M4
-- §4.2 supersedes for the M4 window — 20 s here, flagged in the build report.
local SWIM_BACK_SECONDS = 20
-- The ring's fill bar (the reload strip's honest-timer recipe, greybox bar
-- form of §4.2's "HUD ring timer").
local RING_BAR_HEIGHT = 5 -- px
local RING_BAR_INSET = 6 -- px

-- Exact strings (§4.2 pins the banner text; the chip title follows the
-- daily chip's family, HudController :118-122).
local BANNER_TITLE = "Overboard!"
-- NOTE (sub-line duplication): CrewService fires EncounterAlert("overboard",
-- "Overboard!") — the same string as BANNER_TITLE — so the banner's sub-line
-- repeats the title today (startOverboardPresentation shows any non-empty
-- message). Dedupe belongs at the CrewService seam if a real sub-message is
-- wanted; this payload shape stays stable.
local SCOOP_BUTTON_TEXT = "SCOOP"
local TRACKER_TITLE_FORMAT = "Squad %d/%d"

-- Palette (the KrakenHud greybox family, HudController :124-131 +
-- CombatController's gold/coral accents).
local COLOR_PANEL = UiKit.Colors.NavyDark
local COLOR_GOLD = UiKit.Colors.Gold -- pill base (fire-pill recipe)
local COLOR_GOLD_TEXT = UiKit.Colors.TextGold
local COLOR_TEXT = UiKit.Colors.TextPrimary
local COLOR_CORAL = UiKit.Colors.Coral
local COLOR_SUCCESS_BG = UiKit.Colors.Success
local COLOR_FAILURE_BG = UiKit.Colors.Error
local COLOR_OUTLINE = UiKit.Colors.Outline

--------------------------------------------------------------------
-- Remotes (WaitForChild-only access; created by main.server.lua at boot).
-- The two M4 pushes are bounded waits + warn-and-degrade (QuestService's
-- RepairStreak idiom, init.luau :74-86): a missing remote hides its element
-- instead of hanging the client or faking state.
--------------------------------------------------------------------

local REMOTE_WAIT_TIMEOUT = 30
-- HudController declares the identical constant for its own lookups; named
-- here too so this module's folder access is not hardcoded inline.
local REMOTES_FOLDER_NAME = "Remotes"

local remotesFolder: Instance? = nil
local remoteCache: { [string]: RemoteEvent } = {}

local function getRemote(name: string): RemoteEvent?
	local cached = remoteCache[name]
	if cached == nil then
		if remotesFolder == nil then
			remotesFolder = ReplicatedStorage:WaitForChild(REMOTES_FOLDER_NAME)
		end
		cached = remotesFolder:WaitForChild(name, REMOTE_WAIT_TIMEOUT) :: RemoteEvent?
		if cached == nil then
			warn("[CrewHudController] remote '" .. name .. "' missing — its crew HUD element stays hidden")
			return nil
		end
		remoteCache[name] = cached :: RemoteEvent
	end
	return cached
end

--------------------------------------------------------------------
-- Module state
--------------------------------------------------------------------

local CrewHudController = {}

local initialized = false
local running = false
local connections: { RBXScriptConnection } = {}
local ownedInstances: { Instance } = {}

-- Elements (built in init; destroyed in destroy).
local roleCard: Frame? = nil
local roleLabel: TextLabel? = nil
local seatsLabel: TextLabel? = nil
local trackerChip: Frame? = nil
local trackerTitle: TextLabel? = nil
local trackerBody: TextLabel? = nil
local scoopButton: TextButton? = nil
local bannerFrame: Frame? = nil
local bannerSub: TextLabel? = nil
local ringFill: Frame? = nil

-- Role card visibility: the card renders only while the latest CrewRoleState
-- map carries a seat for THIS player (server-assigned fact; §2.4 FTUE guard).
local roleCardShown = false

-- The world ProximityPrompt the scoop button currently drives (the overboard
-- player's "ScoopUpPrompt" when within range); nil while the button hides.
local scoopPrompt: ProximityPrompt? = nil
-- Fade tokens (HudController :201-203): a stale hide callback must not hide
-- a re-shown button.
local fadeToken = 0

-- Overboard presentation state (banner + ring): started by the server's
-- "overboard" alert, cleared by "rescued", the local humanoid seating
-- (scooped aboard), a respawn, or expiry. Presentation only — the server
-- owns the real §4.2 window.
local overboardDeadline: number? = nil

--------------------------------------------------------------------
-- Small UI helpers (greybox primitives only — the KrakenHud family)
--------------------------------------------------------------------

local function makeCorner(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

-- Scoop button position: right rail, stacked above the FIRE pill slot.
local function scoopButtonPosition(): UDim2
	return UDim2.new(
		1,
		-SCOOP_BUTTON_MARGIN_X,
		1 - THUMB_ZONE_FRACTION,
		-THUMB_SAFE_MARGIN - SCOOP_BUTTON_SIZE - SCOOP_BUTTON_STACK_GAP
	)
end

local function setScoopVisible(visible: boolean)
	local button = scoopButton
	if button == nil then
		return
	end
	fadeToken += 1
	local token = fadeToken
	if visible then
		button.Visible = true
		button.BackgroundTransparency = 1
		button.TextTransparency = 1
		TweenService
			:Create(button, TweenInfo.new(PROMPT_FADE_TIME), { BackgroundTransparency = 0, TextTransparency = 0 })
			:Play()
	else
		if not button.Visible then
			return
		end
		TweenService
			:Create(button, TweenInfo.new(PROMPT_FADE_TIME), { BackgroundTransparency = 1, TextTransparency = 1 })
			:Play()
		task.delay(PROMPT_FADE_TIME, function()
			if token == fadeToken and button.Parent ~= nil then
				button.Visible = false
			end
		end)
	end
end

-- Drive the tracked world ProximityPrompt from the button tap (HudController
-- :693-705 verbatim pattern): begin the hold — the server prompt's
-- HoldDuration (§4.3: 0.5 s) completes on the delayed InputHoldEnd. The
-- server's Triggered handler does the scoop; the button never acts directly.
local function activateScoopPrompt(prompt: ProximityPrompt?)
	if prompt == nil or prompt.Parent == nil or not prompt.Enabled then
		return
	end
	prompt:InputHoldBegin()
	task.delay(math.max(prompt.HoldDuration + 0.1, 0.15), function()
		if prompt.Parent ~= nil then
			prompt:InputHoldEnd()
		end
	end)
end

--------------------------------------------------------------------
-- Role card (read-only, §2.5): rendered from the server's CrewRoleState map.
-- Payload: (seats: { { seatId: string, role: string, occupantUserId: number? } }).
-- Everything is validated; a malformed payload leaves the card as-is.
--------------------------------------------------------------------

local function onCrewRoleState(seats: unknown)
	local player = Players.LocalPlayer
	if type(seats) ~= "table" then
		return
	end
	local myUserId = player.UserId
	local myRole: string? = nil
	local total = 0
	local occupied = 0
	for _, entry in seats :: { any } do
		if type(entry) == "table" then
			local role = (entry :: any).role
			local occupantUserId = (entry :: any).occupantUserId
			if type(role) == "string" then
				total += 1
				if occupantUserId ~= nil then
					if type(occupantUserId) ~= "number" then
						continue -- malformed occupant: skip the entry's count
					end
					occupied += 1
					if occupantUserId == myUserId and myRole == nil then
						myRole = role
					end
				end
			end
		end
	end

	local card = roleCard
	local label = roleLabel
	local seatsRow = seatsLabel
	if card == nil or label == nil or seatsRow == nil then
		return
	end

	if myRole == nil then
		-- No seat for this player in the server's map: nothing to display —
		-- the card hides rather than guessing a role (zero fake UI, §2.5).
		if roleCardShown then
			roleCardShown = false
			card.Visible = false
		end
		return
	end

	label.Text = "Role: " .. myRole
	seatsRow.Text = string.format("Crew seats %d/%d", occupied, total)
	if not roleCardShown then
		roleCardShown = true
		card.Visible = true
	end
end

--------------------------------------------------------------------
-- Crew quest tracker chip (display-only, §5.3 step 3). Payload shape is
-- CrewQuestService's SquadQuestState (validated field by field).
--------------------------------------------------------------------

local function hideTracker()
	local chip = trackerChip
	if chip ~= nil and chip.Visible then
		chip.Visible = false
	end
end

local function onSquadQuestState(payload: unknown)
	if type(payload) ~= "table" then
		return
	end
	local data = payload :: any
	local state = data.state
	local questId = data.questId
	local objective = data.objective
	local target = data.target
	local progress = data.progress
	if type(questId) ~= "string" or type(objective) ~= "string" then
		return
	end
	if type(target) ~= "number" or target <= 0 or type(progress) ~= "number" or progress < 0 then
		return
	end

	if state == "active" then
		local title = trackerTitle
		local body = trackerBody
		local chip = trackerChip
		if chip == nil or title == nil or body == nil then
			return
		end
		title.Text = string.format(TRACKER_TITLE_FORMAT, math.floor(progress), math.floor(target))
		body.Text = objective
		chip.Visible = true
	elseif state == "completed" then
		-- The closing beat rides the shared toast stack; the chip clears (the
		-- payout chime itself comes from HudController's DoubloonDelta path).
		hideTracker()
		HudController.showToast("Squad quest complete!", COLOR_SUCCESS_BG)
	elseif state == "abandoned" then
		-- §5.3 step 5: no partial reward, stated up front — the toast repeats it.
		hideTracker()
		HudController.showToast("Squad quest abandoned — no partial reward", COLOR_FAILURE_BG)
	end
end

--------------------------------------------------------------------
-- Overboard banner + countdown ring (§4.2; M2 HUD patterns reused).
-- Presentation only: started by the server's EncounterAlert("overboard")
-- beat, cleared by "rescued", the local humanoid seating (a scoop placed the
-- player aboard), a respawn, or the window elapsing.
--------------------------------------------------------------------

local function stopOverboardPresentation()
	overboardDeadline = nil
	if bannerFrame ~= nil and bannerFrame.Visible then
		bannerFrame.Visible = false
	end
end

local function startOverboardPresentation(message: unknown)
	local frame = bannerFrame
	if frame == nil then
		return
	end
	local sub = bannerSub
	if sub ~= nil then
		if type(message) == "string" and message ~= "" then
			sub.Text = message
			sub.Visible = true
		else
			sub.Visible = false
		end
	end
	overboardDeadline = os.clock() + SWIM_BACK_SECONDS
	frame.Visible = true
end

local function onOverboardState(payload: unknown)
	if type(payload) ~= "table" then
		return
	end
	local data = payload :: { overboard: unknown, remainingSeconds: unknown, message: unknown }
	if data.overboard == true then
		startOverboardPresentation(data.message)
		if type(data.remainingSeconds) == "number" and data.remainingSeconds > 0 then
			overboardDeadline = os.clock() + data.remainingSeconds
		end
	elseif data.overboard == false then
		stopOverboardPresentation()
	end
end

local function onEncounterAlert(encounterType: unknown, message: unknown)
	if typeof(encounterType) ~= "string" then
		return
	end
	if encounterType == "overboard" then
		startOverboardPresentation(message)
	elseif encounterType == "rescued" then
		stopOverboardPresentation()
	end
end

-- Ring refresh (poll loop): the fill drains linearly over the window; the
-- banner clears on scoop-seat, respawn, or expiry. The fill reaching zero is
-- presentation-only — the server's own expiry handles the real rescue.
local function refreshOverboard()
	local deadline = overboardDeadline
	if deadline == nil then
		return
	end
	local player = Players.LocalPlayer
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	if character == nil or humanoid == nil or humanoid.Seated then
		stopOverboardPresentation() -- scooped aboard (or respawned)
		return
	end
	local remaining = deadline - os.clock()
	if remaining <= 0 then
		stopOverboardPresentation()
		return
	end
	local fill = ringFill
	if fill ~= nil and fill.Parent ~= nil then
		local parent = fill.Parent :: Frame
		local width = parent.AbsoluteSize.X - RING_BAR_INSET * 2
		fill.Size = UDim2.fromOffset(math.max(0, math.floor(width * (remaining / SWIM_BACK_SECONDS))), RING_BAR_HEIGHT)
	end
end

--------------------------------------------------------------------
-- Scoop context polling: the nearest enabled "ScoopUpPrompt" within range.
-- The prompt is parented by CrewService to the overboard player's character
-- (header seam note), so the search scans the other players' characters.
--------------------------------------------------------------------

local function updateScoopContext()
	local player = Players.LocalPlayer
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root == nil or not root:IsA("BasePart") then
		scoopPrompt = nil
		setScoopVisible(false)
		return
	end
	local rootPosition = root.Position

	local nearest: ProximityPrompt? = nil
	local nearestDistance = SCOOP_PROMPT_DISTANCE
	for _, other in Players:GetPlayers() do
		if other == player then
			continue -- the overboard player never scoops themselves
		end
		local otherCharacter = other.Character
		if otherCharacter == nil then
			continue
		end
		local found = otherCharacter:FindFirstChild(SCOOP_PROMPT_NAME, true)
		if found ~= nil and found:IsA("ProximityPrompt") and found.Enabled and found.Parent ~= nil then
			-- The anchor is the prompt's parent part, or the overboard
			-- character's root when CrewService parents the prompt to the
			-- character Model (both are the documented seam's placements).
			local promptParent = found.Parent
			local anchorPart = if promptParent:IsA("BasePart")
				then promptParent
				else otherCharacter:FindFirstChild("HumanoidRootPart")
			local anchor = if anchorPart ~= nil and anchorPart:IsA("BasePart") then anchorPart.Position else nil
			if anchor ~= nil then
				local distance = (rootPosition - anchor).Magnitude
				if distance <= nearestDistance then
					nearestDistance = distance
					nearest = found
				end
			end
		end
	end

	scoopPrompt = nearest
	setScoopVisible(nearest ~= nil)
end

--------------------------------------------------------------------
-- GUI construction (CombatController's shared-surface pattern :552-573)
--------------------------------------------------------------------

local function buildGui(): ScreenGui
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local existing = playerGui:FindFirstChild("KrakenHud")
	if existing ~= nil and existing:IsA("ScreenGui") then
		return existing :: ScreenGui -- shared HUD surface; NOT owned here
	end
	-- Fallback: HudController has not built its ScreenGui (yet) — own one so
	-- the crew layer still renders; tracked in ownedInstances for cleanup.
	local stale = playerGui:FindFirstChild("KrakenCrewHud")
	if stale ~= nil then
		stale:Destroy() -- idempotent re-init
	end
	local crewGui = Instance.new("ScreenGui")
	crewGui.Name = "KrakenCrewHud"
	crewGui.ResetOnSpawn = false
	crewGui.IgnoreGuiInset = true
	crewGui.DisplayOrder = 11
	crewGui.Parent = playerGui
	table.insert(ownedInstances, crewGui)
	return crewGui
end

-- Role card: top-right below the compass bar + daily chip; two read-only
-- rows (role, crew seats). Never Active/Selectable — nothing here is a
-- button (§2.5 "Role switch affordance: none").
local function buildRoleCard(parent: ScreenGui): (Frame, TextLabel, TextLabel)
	local card = Instance.new("Frame")
	card.Name = "CrewRoleCard"
	card.AnchorPoint = Vector2.new(1, 0)
	card.Position = UDim2.new(1, -12, 0, ROLE_CARD_TOP_Y)
	card.Size = UDim2.fromOffset(ROLE_CARD_WIDTH, ROLE_CARD_HEIGHT)
	card.BackgroundColor3 = COLOR_PANEL
	card.BackgroundTransparency = 0.25
	card.Active = false
	card.Selectable = false
	card.Visible = false -- hidden until the server's map carries this player
	makeCorner(card, 10)
	UiKit.addGradient(card, UiKit.Colors.NavyLight, UiKit.Colors.NavyDark, 90)
	UiKit.addStroke(card, UiKit.Colors.Outline, 2.2)

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 2)
	layout.Parent = card

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 3)
	padding.PaddingLeft = UDim.new(0, 10)
	padding.Parent = card

	local label = Instance.new("TextLabel")
	label.Name = "RoleText"
	label.LayoutOrder = 1
	label.BackgroundTransparency = 1
	label.Size = UDim2.new(1, 0, 0, 19)
	label.Font = Enum.Font.GothamBold
	label.TextSize = 18
	label.TextColor3 = COLOR_GOLD_TEXT
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = "Role: —"
	label.Active = false
	label.Parent = card

	local seats = Instance.new("TextLabel")
	seats.Name = "SeatsText"
	seats.LayoutOrder = 2
	seats.BackgroundTransparency = 1
	seats.Size = UDim2.new(1, 0, 0, 16)
	seats.Font = Enum.Font.Gotham
	seats.TextSize = 14
	seats.TextColor3 = COLOR_TEXT
	seats.TextXAlignment = Enum.TextXAlignment.Left
	seats.Text = ""
	seats.Active = false
	seats.Parent = card

	card.Parent = parent
	return card, label, seats
end

-- Tracker chip: display-only squad-slot readout (title + objective). It
-- never looks tappable: no AutoButtonColor, not a TextButton at all.
local function buildTrackerChip(parent: ScreenGui): (Frame, TextLabel, TextLabel)
	local chip = Instance.new("Frame")
	chip.Name = "SquadTrackerChip"
	chip.AnchorPoint = Vector2.new(1, 0)
	chip.Position = UDim2.new(1, -12, 0, TRACKER_TOP_Y)
	chip.Size = UDim2.fromOffset(TRACKER_WIDTH, TRACKER_HEIGHT)
	chip.BackgroundColor3 = COLOR_PANEL
	chip.BackgroundTransparency = 0.25
	chip.Active = false
	chip.Selectable = false
	chip.Visible = false -- hidden until the first SquadQuestState push
	makeCorner(chip, 10)
	UiKit.addGradient(chip, UiKit.Colors.NavyLight, UiKit.Colors.NavyDark, 90)
	UiKit.addStroke(chip, UiKit.Colors.Outline, 2.2)

	local title = Instance.new("TextLabel")
	title.Name = "TrackerTitle"
	title.Position = UDim2.fromOffset(10, 3)
	title.Size = UDim2.new(1, -20, 0, 18)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 16
	title.TextColor3 = COLOR_GOLD_TEXT
	title.TextXAlignment = Enum.TextXAlignment.Left
	-- No idle text: the chip is built Visible=false and only shown after
	-- title.Text is overwritten in onSquadQuestState's "active" branch, so an
	-- idle string can never render (unlike the daily chip, whose idle text is
	-- visible until its first push overwrites it).
	title.Text = ""
	title.Active = false
	title.Parent = chip

	local body = Instance.new("TextLabel")
	body.Name = "TrackerBody"
	body.Position = UDim2.fromOffset(10, 22)
	body.Size = UDim2.new(1, -20, 0, 30)
	body.BackgroundTransparency = 1
	body.Font = Enum.Font.Gotham
	body.TextSize = 13
	body.TextColor3 = COLOR_TEXT
	body.TextXAlignment = Enum.TextXAlignment.Left
	body.TextYAlignment = Enum.TextYAlignment.Top
	body.TextWrapped = true
	body.TextTruncate = Enum.TextTruncate.AtEnd
	body.Text = ""
	body.Active = false
	body.Parent = chip

	chip.Parent = parent
	return chip, title, body
end

-- "Scoop Up" button: 64×64 px, right rail, thumb-safe — the fire pill's
-- recipe (CombatController :680-716) restacked one button higher.
local function buildScoopButton(parent: ScreenGui): TextButton
	local button = Instance.new("TextButton")
	button.Name = "ScoopUpButton"
	button.AnchorPoint = Vector2.new(1, 1)
	button.Position = scoopButtonPosition()
	button.Size = UDim2.fromOffset(SCOOP_BUTTON_SIZE, SCOOP_BUTTON_SIZE)
	button.BackgroundColor3 = COLOR_GOLD
	button.TextColor3 = COLOR_OUTLINE
	button.Font = Enum.Font.GothamBlack
	button.TextSize = 16
	button.Text = SCOOP_BUTTON_TEXT
	-- Interactive (zero fake UI): the tap drives the tracked server prompt.
	button.Active = true
	button.AutoButtonColor = true
	button.Visible = false
	makeCorner(button, SCOOP_BUTTON_SIZE / 2)
	local stroke = Instance.new("UIStroke")
	stroke.Color = COLOR_OUTLINE
	stroke.Thickness = 3
	stroke.Parent = button
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new(Color3.fromRGB(255, 238, 160), Color3.fromRGB(240, 190, 60))
	gradient.Parent = button
	button.Parent = parent
	return button
end

-- Overboard banner + countdown ring: the CombatController banner capsule
-- (:751-787) with a sub-line and the reload strip's honest bar (:718-730)
-- standing in for §4.2's ring (greybox bar form — no image assets).
local function buildOverboardBanner(parent: ScreenGui): (Frame, TextLabel, Frame)
	local frame = Instance.new("Frame")
	frame.Name = "OverboardBanner"
	frame.AnchorPoint = Vector2.new(0.5, 0)
	frame.Position = UDim2.new(0.5, 0, 0, BANNER_TOP_Y)
	frame.Size = UDim2.fromOffset(BANNER_WIDTH, BANNER_HEIGHT)
	frame.BackgroundColor3 = COLOR_FAILURE_BG
	frame.BackgroundTransparency = 0.15
	frame.Active = false -- display-only banner, never styled as a button
	frame.Selectable = false
	frame.Visible = false
	makeCorner(frame, 12)

	local accentBar = Instance.new("Frame")
	accentBar.Name = "BannerAccent"
	accentBar.AnchorPoint = Vector2.new(0, 0.5)
	accentBar.Position = UDim2.new(0, 8, 0.5, 0)
	accentBar.Size = UDim2.new(0, 5, 1, -12)
	accentBar.BackgroundColor3 = COLOR_CORAL
	accentBar.BorderSizePixel = 0
	makeCorner(accentBar, 2)
	accentBar.Parent = frame

	local title = Instance.new("TextLabel")
	title.Name = "BannerText"
	title.Position = UDim2.fromOffset(20, 2)
	title.Size = UDim2.new(1, -28, 0, 22)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 19
	title.TextColor3 = COLOR_TEXT
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = BANNER_TITLE
	title.Active = false
	title.Parent = frame

	local sub = Instance.new("TextLabel")
	sub.Name = "BannerSub"
	sub.Position = UDim2.fromOffset(20, 24)
	sub.Size = UDim2.new(1, -28, 0, 16)
	sub.BackgroundTransparency = 1
	sub.Font = Enum.Font.Gotham
	sub.TextSize = 14
	sub.TextColor3 = COLOR_TEXT
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.TextTruncate = Enum.TextTruncate.AtEnd
	sub.Text = ""
	sub.Visible = false
	sub.Active = false
	sub.Parent = frame

	local fill = Instance.new("Frame")
	fill.Name = "CountdownFill"
	fill.AnchorPoint = Vector2.new(0, 1)
	fill.Position = UDim2.new(0, RING_BAR_INSET, 1, -2)
	fill.Size = UDim2.fromOffset(0, RING_BAR_HEIGHT)
	fill.BackgroundColor3 = COLOR_GOLD
	fill.BackgroundTransparency = 0.2
	fill.BorderSizePixel = 0
	makeCorner(fill, 2)
	fill.Parent = frame

	frame.Parent = parent
	return frame, sub, fill
end

--------------------------------------------------------------------
-- Init / destroy (HudController's lifecycle shape, :962-1077)
--------------------------------------------------------------------

-- Builds the crew HUD and binds the server pushes. Idempotent: a second
-- call is a no-op. The client bootstrap (src/client/main.client.lua) calls
-- this once, after HudController.init().
function CrewHudController.init()
	if initialized then
		return
	end
	initialized = true
	running = true

	local player = Players.LocalPlayer
	if player == nil then
		initialized = false
		running = false
		warn("[CrewHudController] no LocalPlayer — crew HUD not built")
		return
	end

	local screenGui = buildGui()
	roleCard, roleLabel, seatsLabel = buildRoleCard(screenGui)
	trackerChip, trackerTitle, trackerBody = buildTrackerChip(screenGui)
	scoopButton = buildScoopButton(screenGui)
	bannerFrame, bannerSub, ringFill = buildOverboardBanner(screenGui)

	-- The scoop tap drives the tracked server prompt (never scoops directly).
	table.insert(
		connections,
		(scoopButton :: TextButton).Activated:Connect(function()
			activateScoopPrompt(scoopPrompt)
		end)
	)

	-- S→C bindings. A missing remote warn-degrades at getRemote and its
	-- element simply never renders (no fake state, §2.5).
	local crewRoleState = getRemote("CrewRoleState")
	if crewRoleState ~= nil then
		table.insert(connections, crewRoleState.OnClientEvent:Connect(onCrewRoleState))
	end
	local squadQuestState = getRemote("SquadQuestState")
	if squadQuestState ~= nil then
		table.insert(connections, squadQuestState.OnClientEvent:Connect(onSquadQuestState))
	end
	local encounterAlert = getRemote("EncounterAlert")
	if encounterAlert ~= nil then
		table.insert(connections, encounterAlert.OnClientEvent:Connect(onEncounterAlert))
	end

	-- Non-blocking OverboardState listener (matches #11 contract)
	task.spawn(function()
		local remotes = ReplicatedStorage:FindFirstChild(REMOTES_FOLDER_NAME)
			or ReplicatedStorage:WaitForChild(REMOTES_FOLDER_NAME, 10)
		if remotes == nil then
			return
		end
		local ob = remotes:FindFirstChild("OverboardState") or remotes:WaitForChild("OverboardState", 10)
		if ob ~= nil and ob:IsA("RemoteEvent") then
			table.insert(connections, ob.OnClientEvent:Connect(onOverboardState))
		end
	end)

	-- Context poll: scoop prompt visibility + the overboard ring refresh.
	task.spawn(function()
		while running do
			updateScoopContext()
			refreshOverboard()
			task.wait(CONTEXT_POLL_INTERVAL)
		end
	end)

	print("[CrewHudController] crew HUD built; role card + tracker + scoop bound")
end

-- Tears the crew HUD down (disconnects, stops polling, destroys owned
-- instances — the shared KrakenHud is NOT owned here and survives).
function CrewHudController.destroy()
	running = false
	for _, conn in connections do
		conn:Disconnect()
	end
	connections = {}
	for _, inst in ownedInstances do
		inst:Destroy()
	end
	ownedInstances = {}
	roleCard = nil
	roleLabel = nil
	seatsLabel = nil
	trackerChip = nil
	trackerTitle = nil
	trackerBody = nil
	scoopButton = nil
	bannerFrame = nil
	bannerSub = nil
	ringFill = nil
	roleCardShown = false
	scoopPrompt = nil
	fadeToken = 0
	overboardDeadline = nil
	initialized = false
end

return CrewHudController
