--!strict
-- LiveOpsService — Kraken Seas M4: the weekly event framework (SPEC-M4-M5-
-- LiveOps §6), the pluggable festival leaderboard interface (§6.5), and the
-- §7 content-drop telemetry emitter. Required from main.server.lua like every
-- other service (self-booting: the require starts the rotation loop and binds
-- its remote handler). LiveOpsService is suggested LAST in the require order
-- (after MuseumService) so the world it toggles props on is already built.
--
-- WINDOW MATH (§6.4 step 1 — server-side only, PROTOCOL §5.1: clients never
-- compute event state): the current 7-day window is PURE CLOCK MATH over
-- os.time() + LiveOpsConfig (the foundation-shipped Shared table, consumed
-- VERBATIM — no ids, names, odds or prices invented here, CONTRACT §3.2
-- policy). N = whole windows since the rotation anchor; the event is
-- LAUNCH_EVENTS[((N - 1) % #LAUNCH_EVENTS) + 1] (LiveOpsConfig
-- init.luau:103-104 — the array order IS the rotation order). Nothing about the
-- window is ever persisted: a crashed server recomputes it on boot with zero
-- loss (§14 posture — Tolerate), a missed window returns on its next rotation
-- (§6.2 no-FOMO), and there is no fake urgency — the countdown the client
-- shows (via EventStateRequest below) is real remaining time (§6.4 step 6).
--
-- WINDOW LIFECYCLE (§6.4 steps 2/5): on boot and at every rotation boundary
-- this module (a) fires a server-wide banner through the M2/M3 KrakenBanner
-- remote — the SPEC-M2 §8 announcement surface, reused, not rebuilt (§6.2) —
-- (b) toggles the event's tagged harbor dressing on and every other launch
-- event's tagged dressing off (CollectionService tags per LiveOpsConfig
-- propTags, PROTOCOL §5.4 — scripts bind to geometry via tags, never runtime
-- world construction: this module only flips visibility of place-authored
-- props), and (c) pushes EventWindowStart telemetry (§6.6).
--
-- MODIFIER SEAMS (§6.4 step 3 — applied INSIDE the owning service's server
-- logic; this module never mutates another service's state). The integrator
-- wires these in main.server.lua next to the existing quest-hook bridges
-- (main.server.lua:199-233 pattern), reading them through
-- LiveOpsService.getModifier(kind) below:
--
--   saleMultiplier (Doubloon Festival ×1.25, §6.3):
--     TradeService's payout hand-off to commitSale (TradeService
--     init.luau:130) is the single-point seam — BOTH sell paths funnel
--     through it (Sell All :260, per-item SellTreasure :320). Scale the
--     final payout once there; keep doubloons integral (round the boosted
--     payout, never the published base value). TradeService.stats.sells and
--     the FirstSale payload then honestly report the boosted payout.
--
--   krakenChanceMultiplier (Kraken Season ×1.5, §6.3):
--     KrakenService's band roll (KrakenService init.luau:1812-1814,
--     `local odds = if pity then 1 else ENCOUNTER_ODDS.deepKrakenBand.kraken`)
--     — multiply ONLY the ENCOUNTER_ODDS term (the §4.3 pity/first-contact
--     guarantee stays 1) and clamp the product ≤ 1.
--
--   pirateChanceMultiplier (Pirate Armada ×1.5, §6.3):
--     CombatService's per-leg skiff roll (CombatService init.luau:1627,
--     `rng:NextNumber() < CombatData.ENCOUNTER_ODDS[waters].skiff`) — same
--     rules: multiply the odds term, clamp ≤ 1. The scripted onboarding
--     ambush (init.luau:1587-1590, FIRST_AMBUSH_LEG) is deterministic, not a
--     chance roll, and stays unmultiplied.
--
--   pirateLootMultiplier (Pirate Armada ×1.5, §6.3):
--     the plunder doubloon roll (CombatService init.luau:1068,
--     rng:NextInteger(PLUNDER_DOUBLOON_MIN, PLUNDER_DOUBLOON_MAX)) — scale
--     the ROLLED amount (round back to an integer). The pearl item grant
--     (init.luau:179) stays as authored.
--
--   krakenLootTierBump (Kraken Season +1, §6.3): DOCUMENTED-ONLY SEAM —
--     shipped KrakenService loot has no tier concept (a flat 80-150 doubloon
--     roll, KrakenService init.luau:239-240/:1134, plus the published
--     first-hit item roll :248-253), so there is nothing to offset yet. The
--     future tiered kraken-loot table reads this additive offset when it
--     exists. No tier table is invented here (CONTRACT §3.2: consume
--     catalogs verbatim).
--
-- PC2 Lane A2 extension (COORDINATION.md C-8; flagged for spec §6.3 — the
-- directive authorizes ≥2 new event types): goldenCurrent and fleetSurge
-- ship as config rows in LiveOpsConfig.LAUNCH_EVENTS reusing EXISTING
-- modifier kinds and their already-shipped application sites. The closed
-- EventModifierKind union is UNCHANGED (FLAG, closest safe version: a new
-- kind only matters when a consumer applies it at a new application site,
-- §6.4 step 3, and the A2 fix constraints freeze the four consumer services
-- — no new site can come online, so a new kind would be inert or a synonym
-- of an existing seam):
--
--   goldenCurrent ×1.5 (PC2 Lane A2): rides the plunder doubloon seam via
--     pirateLootMultiplier (CombatService crate plunder — the rolled 15-30
--     amount is multiplied and rounded half-up, the published roll stays
--     published). A doubloon-GAIN window that can never interact with the
--     M5 booster: CombatService applies no booster at any of its seams (the
--     booster's sale/quest/cache surfaces all live inside the frozen
--     consumer services and expose no event seam), so the §8.3.4 "boosters
--     never stack" rule holds BY CONSTRUCTION — no event factor ever
--     multiplies with the booster. Zero effect on dig loot-table weights or
--     any published odds table.
--
--   fleetSurge ×1.33 (PC2 Lane A2): rides the deep-band kraken seam via
--     krakenChanceMultiplier (KrakenService's band roll —
--     ENCOUNTER_ODDS.deepKrakenBand.kraken × factor, clamped ≤ 1): 0.15 →
--     ≈0.20 for the window, the same published-odds-safe pattern Kraken
--     Season ships on this seam. The §4.3 pity/first-contact guarantee
--     stays exactly 1 (the multiplier rides the non-pity branch only); the
--     harbor is classified before the band (CombatData.waters), so the
--     harbor zero-encounter invariant is untouched, and NO roll surface is
--     added outside the band — deepKrakenBand stays the ONLY kraken roll
--     (CombatService's per-leg pirate roll is gated
--     `waters ~= "deepKrakenBand"`).
--
--   STACKING RULE (explicit, both events): each rides a seam that is never
--   booster-scaled, and windows never co-occur (one rotation window at a
--   time), so no event factor ever multiplies with the booster or with
--   another event's factor.
--
--   HARD RULE (§6.4 step 3 + PROTOCOL §2.2): DIG loot-table weights are
--   NEVER a modifier kind — the closed EventModifierKind union
--   (LiveOpsConfig) makes a dig-weight kind unrepresentable
--   at the type level, and loot multipliers scale DOUBLOON amounts only,
--   never item-roll weights. Published odds stay published.
--
-- PARTICIPATION (§6.4 step 4; LiveOpsConfig PARTICIPATION_REWARD :212-227):
-- the integrator bridges each §9.2 hook handler (dig/sail/sale/ambush-won/
-- donation) to LiveOpsService.notifyQualifyingAction(player). The first
-- qualifying action of a UTC day inside a window drops a persistent
-- questFlags day-marker (set semantics, ProfileData init.luau:76 — this is
-- NOT a schema change: ProfileService sanitizeProfile keeps every
-- string→true key, ProfileService init.luau:333-348). Each FIRST window-day
-- marker (A-lane amendment, PC2 Lane A2 — was: only the window's first day)
-- fires EventParticipated with utcDay; the marker for the window's
-- requiredDays-th distinct day grants the event reward + EventRewardGranted
-- (the day threshold resolves per event — the frozen entry's
-- rewardItemId/rewardDays override, else the global RegattaFlag default).
-- Delivery differs by reward id (grantEventReward below): a frozen-catalog
-- cosmetic override lands as a REAL §12.4 ownedCosmetics entry (equippable
-- through the existing EquipCosmetic path), while RegattaFlag — not a
-- catalog SKU — keeps the pre-existing marker-only questFlags shape flagged
-- for the spec owner at MonetizationService init.luau:330-335. Markers from
-- earlier windows are swept on the player's next qualifying action, so the
-- questFlags footprint stays bounded. No DoubloonDelta ever fires here — the
-- reward is a cosmetic, not a currency payout (§5.2's sync-first covenant
-- governs doubloon payouts; the grant still rides a fireSync so the
-- client's profile copy sees ownership).
--
-- LEADERBOARD (§6.5): interface + no-op provider ONLY (§17 Q1 — the
-- MemoryStore SortedMap implementation is explicitly deferred to M6+; PLAN
-- §8 "(later)"). The future implementation's contract is documented on the
-- type below: weekly partition key, ~30 s write-on-flush cadence, tolerate-
-- not-compensate crash posture (§14), record milestones to the same banner.
--
-- CONTENT DROP (§7): LiveOpsService.shipRegionDrop is the pipeline's
-- telemetry+banner emitter (§7.3 steps 9-10). It is INERT in M4 — the first
-- actual drop is post-launch (§7.1 fence) and no drop content ships here;
-- the drop parameters live in the inert REGION_DROP_TEMPLATE (LiveOpsConfig
-- init.luau:246-253) and the rehearsal checklist lives in the docs (§7.3),
-- not in code. A broken drop reverts by disabling its tags/config row
-- (§7.3 step 10) — this emitter ships only an announcement, never geometry.
--
-- REMOTES (CONTRACT §4: created ONLY by main.server.lua; this module
-- consumes them bounded-wait, warn-and-degrade, KrakenService
-- init.luau:349-382 pattern):
--   KrakenBanner (exists, M2) — the server-wide banner surface, FireAllClients.
--   EventStateRequest (§12.5 — the integrator adds the name to
--     main.server.lua's REMOTE_NAMES) — C→S with no args. NO client
--     producer ships yet: no shipped client code fires this remote — the
--     client bootstrap consumer is tracked for M5, and this server half is
--     live so that client can fire-and-receive on day one. On an
--     UNTHROTTLED firing THIS module replies on the same remote with a
--     server-built state table (eventId, eventName, windowStart,
--     windowEnd, remainingSeconds); a firing inside the per-player
--     STATE_REQUEST_MIN_INTERVAL cooldown gets NO reply (dropped fail-
--     silently by the rate gate below). No payload to validate (no client
--     sends one and none is read — fail-silent by construction, §12.5),
--     and the reply is server fact only (PROTOCOL §5.1). If the remote is
--     absent this module warns and degrades: the window display is
--     disabled, the event framework is not.
--
-- Zero client authority: every call into this module (notifyQualifyingAction,
-- shipRegionDrop) is a server-side API — no remote reaches them directly.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LiveOpsConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LiveOpsConfig"))
local ProductCatalog = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProductCatalog"))
local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
-- Server sibling; participation reads live profiles and the grant rides the
-- join/save flow (ProfileService owns persistence, TradeService :40 pattern).
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))

local LiveOpsService = {}

--------------------------------------------------------------------------------
-- Tunables
--------------------------------------------------------------------------------

-- Bounded waits (KrakenService init.luau:349 pattern). EventStateRequest's
-- wait is SHORT because the integrator may not ship the §12.5 remote in the
-- same build: a long block would stall the whole boot for a degraded path.
local BANNER_REMOTE_WAIT_TIMEOUT = 30 -- TUNE HERE AT PLAYTEST
local STATE_REMOTE_WAIT_TIMEOUT = 5 -- TUNE HERE AT PLAYTEST
-- C2 audit fix #9: the read-only EventStateRequest remote replies with a FULL
-- window table on every UNTHROTTLED firing, so it is rate-limited per player
-- (the vault's remote pattern: rate -> arg count -> validators -> handler).
local STATE_REQUEST_MIN_INTERVAL = 1.5 -- seconds between served requests per player -- TUNE HERE AT PLAYTEST

-- questFlags key prefixes (CONTRACT §1 set semantics; KEEP STABLE — the
-- sweep, the day count and the reward guard all match on these). Format:
--   EventDay_<eventId>_<windowStart>_<utcDay>   — first action that UTC day
--   EventCosmetic_<rewardItemId>                — event-reward idempotency
--                                                 guard: earned once, never
--                                                 re-granted. The REAL
--                                                 ownership of a
--                                                 catalog-backed reward is
--                                                 the §12.4 ownedCosmetics
--                                                 entry grantEventReward
--                                                 appends alongside this
--                                                 marker.
-- eventId comes from LiveOpsConfig.LAUNCH_EVENTS ids (camelCase, no "_"), so
-- the marker parses with one anchored match. Same prefix-key convention as
-- QuestService's DIG_ISLAND_FLAG_PREFIX (QuestService init.luau:206).
local DAY_FLAG_PREFIX = "EventDay_"
local REWARD_FLAG_PREFIX = "EventCosmetic_"
local DAY_FLAG_PATTERN = "^" .. DAY_FLAG_PREFIX .. "(%a+)_(%d+)_(%d+)$"

-- Wake this long AFTER a rotation boundary so the recompute observes the new
-- window (pure clock math — the boundary is exact, the wake needs margin).
local ROLLOVER_GUARD_SECONDS = 1

-- Envelope userId for server-actor events (EventWindowStart, RegionDropShipped
-- — §6.6 "no userId-specific payload beyond envelope" / §12.3): 0 = the
-- server itself. Consumers must never read it as a player id (SPEC-M5
-- Telemetry-Schema §3: the field is a number; 0 is no player).
local SERVER_ACTOR_USER_ID = 0

-- Hidden pose for non-active event dressing (props are toggled by
-- visibility, never destroyed — PROTOCOL §5.4 place-file separation).
local PROP_HIDDEN_TRANSPARENCY = 1

-- The one ADDITIVE modifier kind in §6.3's launch set (a tier offset, not a
-- multiplier — LiveOpsConfig EventModifier type comment). KEPT IN SYNC BY
-- HAND with that union: a new additive kind must be added here AND in
-- LiveOpsConfig.EventModifierKind, once each.
local ADDITIVE_KINDS: { [LiveOpsConfig.EventModifierKind]: boolean } = {
	krakenLootTierBump = true,
}

-- Defaults when the active event carries no modifier of a kind:
-- multiplier kinds default to 1 (identity — "sale value ×1" is a no-op);
-- the additive kind defaults to 0 (no tier bump). A uniform 1.0 default
-- would read the absent bump as "+1 tier always", so the additive default
-- differs by design (getModifier's doc below).
local DEFAULT_MULTIPLIER = 1
local DEFAULT_OFFSET = 0

-- One UTC day in seconds (the window math and utcDay index below).
local SECONDS_PER_DAY = 86400

--------------------------------------------------------------------------------
-- Rotation anchor + window math (pure clock — §6.4 step 1, §14 posture)
--------------------------------------------------------------------------------

local ROTATION = LiveOpsConfig.EVENT_ROTATION
local LAUNCH_EVENTS = LiveOpsConfig.LAUNCH_EVENTS

-- WEEKDAY-NUMBERING CORRECTION (flagged): LiveOpsConfig annotates
-- rotationWeekdayUtc = 5 as "-- Friday" and its header comment reads
-- "wday 1 = Sunday … 5 = Friday … 7 = Saturday" (init.luau:52, :60) — but
-- Lua's os.date("!*t").wday numbers 1=Sunday … 7=Saturday, which makes
-- 5 = THURSDAY and FRIDAY = 6. The spec anchor is Friday 00:00 UTC (§6.2),
-- so this module consumes the config value as that 1=Sunday numbering and
-- converts +1 into Lua wday here. Exactly one of {config value, this
-- offset} should change when the §18 Q7 slot is retuned — never both.
local ANCHOR_WDAY_LUA = ROTATION.rotationWeekdayUtc + 1 -- config numbering -> Lua os.date wday

-- First UTC epoch day whose os.date("!*t").wday == ANCHOR_WDAY_LUA.
-- 1970-01-01 was a Thursday (Lua wday 5), so wday(d) = ((d + 4) % 7) + 1
-- and the first anchor day is d = (ANCHOR_WDAY_LUA - 5) % 7 (d=1 for the
-- Friday anchor — 1970-01-02). The boot self-check below verifies it.
local ANCHOR_FIRST_DAY = (ANCHOR_WDAY_LUA - 5) % 7
local ANCHOR_WEEK0 = ANCHOR_FIRST_DAY * SECONDS_PER_DAY + ROTATION.rotationHourUtc * 3600

type WindowState = {
	event: LiveOpsConfig.EventDef, -- the frozen LAUNCH_EVENTS entry for this window
	start: number, -- epoch seconds the window opens
	endAt: number, -- epoch seconds the window closes
	durationSeconds: number, -- ROTATION.windowLengthDays in seconds (§6.2)
	windowNumber: number, -- 1-based N since the anchor (rotation index input)
}

-- Pure clock math: N = whole windows since the anchor week; event = the
-- (N-1) % #LAUNCH_EVENTS + 1 array entry (LiveOpsConfig init.luau:103-104).
-- Total for any os.time() (Lua % is floored, so pre-1970 clocks still index
-- a valid entry); real servers always land far past the anchor.
local function computeWindow(now: number): WindowState
	local windowSeconds = ROTATION.windowLengthDays * SECONDS_PER_DAY
	local windowNumber = math.floor((now - ANCHOR_WEEK0) / windowSeconds) + 1
	local windowStart = ANCHOR_WEEK0 + (windowNumber - 1) * windowSeconds
	local eventDef = LAUNCH_EVENTS[((windowNumber - 1) % #LAUNCH_EVENTS) + 1]
	return {
		event = eventDef,
		start = windowStart,
		endAt = windowStart + windowSeconds,
		durationSeconds = windowSeconds,
		windowNumber = windowNumber,
	}
end

-- Boot self-check: the anchor must actually BE the configured weekday and
-- hour in UTC. Misfires only if the arithmetic above or the config drift —
-- a loud boot warn, never a silently misrotated schedule.
do
	local probe = os.date("!*t", ANCHOR_WEEK0) :: any
	local probeWday = type(probe) == "table" and probe.wday or nil
	local probeHour = type(probe) == "table" and probe.hour or nil
	if probeWday ~= ANCHOR_WDAY_LUA or probeHour ~= ROTATION.rotationHourUtc then
		warn(
			string.format(
				"[LiveOpsService] rotation anchor self-check FAILED: anchor computes to wday %s hour %s UTC"
					.. " but the config wants Lua wday %d hour %d — rotation would fire on the wrong slot"
					.. " (LiveOpsConfig.EVENT_ROTATION vs the ANCHOR_WDAY_LUA correction)",
				tostring(probeWday),
				tostring(probeHour),
				ANCHOR_WDAY_LUA,
				ROTATION.rotationHourUtc
			)
		)
	end
end

--------------------------------------------------------------------------------
-- Remotes (created ONLY by main.server.lua — CONTRACT §4; bounded waits,
-- warn-and-degrade per the KrakenService pattern)
--------------------------------------------------------------------------------

local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local bannerRemote = remotesFolder:WaitForChild("KrakenBanner", BANNER_REMOTE_WAIT_TIMEOUT) :: RemoteEvent?
local stateRemote = remotesFolder:WaitForChild("EventStateRequest", STATE_REMOTE_WAIT_TIMEOUT) :: RemoteEvent?

if bannerRemote == nil then
	warn(
		"[LiveOpsService] KrakenBanner missing after "
			.. BANNER_REMOTE_WAIT_TIMEOUT
			.. "s — event window banners are disabled (is main.server.lua creating the M2 remote list?)"
	)
end
if stateRemote == nil then
	warn(
		"[LiveOpsService] EventStateRequest missing after "
			.. STATE_REMOTE_WAIT_TIMEOUT
			.. 's — the client window display is degraded (integrator: add "EventStateRequest"'
			.. " to main.server.lua's REMOTE_NAMES, SPEC-M4-M5 §12.5)"
	)
end

-- Server-wide banner (§6.2: reuse the M2 surface, don't rebuild). The texts
-- fired here are STATIC server strings built from LiveOpsConfig names —
-- nothing user-derived, so no TextService pass is required (same rule as
-- KrakenService init.luau:567-569 and CombatService startEncounter).
local function broadcastBanner(text: string): ()
	if bannerRemote == nil then
		return -- degraded at boot with a warning
	end
	bannerRemote:FireAllClients(text)
end

-- Current window state for the §12.5 client bootstrap (and the public
-- getWindowState() below). remainingSeconds is REAL remaining time (§6.4
-- step 6 — honest timer, never a manufactured countdown).
local currentWindow: WindowState? = nil

local function windowStateTable(window: WindowState): {
	eventId: string,
	eventName: string,
	windowStart: number,
	windowEnd: number,
	remainingSeconds: number,
}
	return {
		eventId = window.event.id,
		eventName = window.event.name,
		windowStart = window.start,
		windowEnd = window.endAt,
		remainingSeconds = math.max(window.endAt - os.time(), 0),
	}
end

--------------------------------------------------------------------------------
-- Event dressing props (§6.4 step 2): tagged harbor dressing toggles ON for
-- the active event and OFF for every other launch event. The place file owns
-- the geometry (PROTOCOL §5.4) — props are authored VISIBLE + tagged with
-- their LiveOpsConfig propTags entry; this module captures each tagged
-- instance's authored visibility the FIRST time it sees it (boot or a
-- late-added tag) and hides the non-active sets. An authored-hidden prop
-- therefore stays hidden; a missing tag set is simply a no-op (the dressing
-- is future art work, not this module's dependency).
--------------------------------------------------------------------------------

type SavedPartState = {
	transparency: number,
	canCollide: boolean,
	canQuery: boolean,
	canTouch: boolean,
}

local savedPartState: { [BasePart]: SavedPartState } = {}
local savedEnabledState: { [Instance]: boolean } = {}
local propStateByTag: { [string]: boolean } = {}

-- Apply one instance's on/off pose. First sight captures the authored state
-- BEFORE the first hide, so re-enabling restores exactly what the place
-- shipped. Emitter-style dressing toggles Enabled instead of Transparency.
local function applyPropState(inst: Instance, enabled: boolean): ()
	if inst:IsA("BasePart") then
		local saved = savedPartState[inst]
		if saved == nil then
			saved = {
				transparency = inst.Transparency,
				canCollide = inst.CanCollide,
				canQuery = inst.CanQuery,
				canTouch = inst.CanTouch,
			}
			savedPartState[inst] = saved
		end
		if enabled then
			inst.Transparency = saved.transparency
			inst.CanCollide = saved.canCollide
			inst.CanQuery = saved.canQuery
			inst.CanTouch = saved.canTouch
		else
			inst.Transparency = PROP_HIDDEN_TRANSPARENCY
			inst.CanCollide = false
			inst.CanQuery = false
			inst.CanTouch = false
		end
	elseif inst:IsA("ParticleEmitter") or inst:IsA("Beam") or inst:IsA("Light") then
		local saved = savedEnabledState[inst]
		if saved == nil then
			saved = inst.Enabled
			savedEnabledState[inst] = saved
		end
		inst.Enabled = if enabled then saved else false
	end
end

-- Apply the pose to one instance and its whole subtree (the shared
-- apply-to-subtree loop behind applyTagProps and the late-add signal below).
local function applyPropStateToSubtree(inst: Instance, enabled: boolean): ()
	applyPropState(inst, enabled)
	for _, descendant in inst:GetDescendants() do
		applyPropState(descendant, enabled)
	end
end

local function applyTagProps(tag: string, enabled: boolean): ()
	propStateByTag[tag] = enabled
	for _, inst in CollectionService:GetTagged(tag) do
		applyPropStateToSubtree(inst, enabled)
	end
end

-- Every launch event's propTags, pre-registered OFF, with a late-add signal
-- so props tagged by a future art pass adopt the CURRENT state whenever they
-- appear (mirrors TradeService's GetInstanceAddedSignal prompt binding,
-- init.luau:362-367).
for _, eventDef in LAUNCH_EVENTS do
	for _, tag in eventDef.propTags do
		propStateByTag[tag] = false
		-- Server-lifetime signal: stored nowhere, like KrakenService's
		-- GetInstanceRemovedSignal("PlayerBoat") connection (init.luau:1907).
		CollectionService:GetInstanceAddedSignal(tag):Connect(function(inst: Instance)
			local enabled = propStateByTag[tag] == true
			applyPropStateToSubtree(inst, enabled)
		end)
	end
end

-- Swap the dressing: the active event's tags on, every other launch event's
-- tags off (two events sharing a tag would double-fire; LiveOpsConfig's
-- launch set uses one distinct tag per event).
local function applyEventProps(activeDef: LiveOpsConfig.EventDef): ()
	for _, eventDef in LAUNCH_EVENTS do
		local enabled = eventDef.id == activeDef.id
		for _, tag in eventDef.propTags do
			applyTagProps(tag, enabled)
		end
	end
end

--------------------------------------------------------------------------------
-- Public modifier seam (§6.4 step 3 — see the MODIFIER SEAMS block in the
-- header for the per-service wiring locations and the published-odds rule).
-- The `kind` parameter is the CLOSED LiveOpsConfig.EventModifierKind union,
-- not the ask's loose `string` — LiveOpsConfig init.luau:22-26 forbids raw
-- modifier strings at call sites (the DOUBLOON_SOURCES policy), and the type
-- makes an unknown kind a call-site type error instead of a silent 1.0.
--------------------------------------------------------------------------------

-- Returns the active event's value for `kind`, or the default for that kind:
--   multiplier kinds -> 1 (identity: nothing scales)
--   additive kinds   -> 0 (no offset)
-- Consumers apply the math in their own server logic:
--   value = value * LiveOpsService.getModifier("saleMultiplier")
--   chance = math.min(chance * LiveOpsService.getModifier("krakenChanceMultiplier"), 1)
--   loot = math.floor(loot * LiveOpsService.getModifier("pirateLootMultiplier") + 0.5)
--   tier = tier + LiveOpsService.getModifier("krakenLootTierBump") -- additive
function LiveOpsService.getModifier(kind: LiveOpsConfig.EventModifierKind): number
	local window = currentWindow
	if window == nil then
		return if ADDITIVE_KINDS[kind] then DEFAULT_OFFSET else DEFAULT_MULTIPLIER
	end
	for _, modifier in window.event.modifiers do
		if modifier.kind == kind then
			return modifier.value
		end
	end
	return if ADDITIVE_KINDS[kind] then DEFAULT_OFFSET else DEFAULT_MULTIPLIER
end

-- The frozen LiveOpsConfig event definition currently owning the window.
-- Always non-nil (LAUNCH_EVENTS is non-empty; every window maps to an entry).
function LiveOpsService.getActiveEvent(): LiveOpsConfig.EventDef
	local window = currentWindow
	-- currentWindow is assigned before any consumer can run (the rotation
	-- loop publishes it synchronously at boot, below); the nil branch is
	-- unreachable but typed, so return the rotation head defensively.
	if window == nil then
		return LAUNCH_EVENTS[1]
	end
	return window.event
end

-- Server-side window state (the same table EventStateRequest replies with).
function LiveOpsService.getWindowState(): {
	eventId: string,
	eventName: string,
	windowStart: number,
	windowEnd: number,
	remainingSeconds: number,
}
	local window = currentWindow
	if window == nil then
		return windowStateTable(computeWindow(os.time()))
	end
	return windowStateTable(window)
end

--------------------------------------------------------------------------------
-- Participation (§6.4 step 4): persistent questFlags day markers under
-- DAY_FLAG_PREFIX (set semantics — ProfileData init.luau:76; sanitize keeps
-- every string→true key, ProfileService init.luau:333-348 — NO schema change,
-- §12.4). NOTE (DEVIATION, flagged here — this comment is the record, no
-- build-report dependency): LiveOpsConfig's PARTICIPATION_REWARD comment
-- (init.luau :212-218) sketches session-scoped bookkeeping; this
-- implementation persists the markers instead, because session-scoped
-- day-counting makes the 3-day reward unreachable (a 3-6 min session spans
-- at most one UTC day) and the ask pins the grant to questFlags set
-- semantics. Still zero schema change — the sweep keeps the questFlags
-- footprint bounded (sweepStaleDayMarkers below).
--------------------------------------------------------------------------------

type DayFlagRef = {
	eventId: string,
	windowStart: number,
}

-- Parse "EventDay_<eventId>_<windowStart>_<utcDay>" back to its parts; nil
-- for any non-marker key (the prefix + anchored pattern make foreign
-- "EventDay_*"-prefixed keys impossible to misread).
local function parseDayFlag(key: string): DayFlagRef?
	local eventId, windowStart = string.match(key, DAY_FLAG_PATTERN)
	if type(eventId) ~= "string" or type(windowStart) ~= "string" then
		return nil
	end
	local start = tonumber(windowStart)
	if start == nil then
		return nil
	end
	return { eventId = eventId, windowStart = start }
end

-- Drop markers from EARLIER windows (bounded footprint: the launch set adds
-- at most one marker per participating player per UTC day, swept at the
-- player's next qualifying action). Clearing the current key mid-iteration
-- is defined Lua behavior and the repo's sweep precedent (QuestService
-- init.luau:631-633).
local function sweepStaleDayMarkers(profile: ProfileData.Profile, currentWindowStart: number): ()
	for key in profile.questFlags do
		local parsed = parseDayFlag(key)
		if parsed ~= nil and parsed.windowStart ~= currentWindowStart then
			profile.questFlags[key] = nil
		end
	end
end

-- Distinct UTC days with a first qualifying action inside one window =
-- distinct day markers for that window (one marker per day, so counting
-- keys IS counting days — LiveOpsConfig init.luau:216-218 semantics).
local function countWindowDays(profile: ProfileData.Profile, eventId: string, windowStart: number): number
	local count = 0
	for key in profile.questFlags do
		local parsed = parseDayFlag(key)
		if parsed ~= nil and parsed.eventId == eventId and parsed.windowStart == windowStart then
			count += 1
		end
	end
	return count
end

-- Per-event participation-reward resolution (PC2 Lane A2): the frozen event
-- entry's override when present, the global PARTICIPATION_REWARD otherwise.
-- Both branches are frozen-config reads only — no value is invented here
-- (CONTRACT §3.2).
local function eventRewardDays(event: LiveOpsConfig.EventDef): number
	return if event.rewardDays ~= nil then event.rewardDays else LiveOpsConfig.PARTICIPATION_REWARD.requiredDays
end

local function eventRewardItemId(event: LiveOpsConfig.EventDef): string
	return if event.rewardItemId ~= nil then event.rewardItemId else LiveOpsConfig.PARTICIPATION_REWARD.rewardItemId
end

-- Catalog-backed reward delivery (PC2 Lane A2, fix for the marker-only gap):
-- an override rewardItemId that IS a frozen-catalog cosmetic is granted as
-- REAL ownership — a §12.4 ownedCosmetics array entry, the exact shape
-- MonetizationService's EquipCosmetic validates against (itemId ∈
-- ownedCosmetics + catalog slot, MonetizationService init.luau:902-918) —
-- with the questFlags marker kept purely as the idempotency guard. The slot
-- comes from the frozen catalog grants (PRODUCTS cosmetic grants + CRATE
-- odds rows — the same verbatim index MonetizationService builds at
-- init.luau:336-348). The slot is not persisted (the §12.4 entry shape is
-- {itemId, acquiredAt}); equip re-resolves it from the catalog at
-- EquipCosmetic time. RegattaFlag — the global default reward, NOT a catalog
-- SKU (pre-existing §6.3 shape, flagged for the spec owner at
-- MonetizationService init.luau:330-335) — has no slot here and keeps the
-- marker-only delivery. No id is invented: the index is built from the
-- frozen tables verbatim (CONTRACT §3.2), and the LiveOpsConfig spec pins
-- every override rewardItemId to a catalog id with a slot.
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

-- BOOT-TIME EventDef reward-override validation: the per-event overrides are
-- enforced nowhere else — eventRewardDays/eventRewardItemId below read them
-- at reward time, too late to be loud. LiveOpsConfig states the contract but
-- cannot verify it itself (dependency-free, EventDef comment init.luau:68-75);
-- this module has both frozen catalogs loaded, so every LAUNCH_EVENTS entry
-- is checked ONCE here at boot and a violation warns LOUD at boot — never at
-- reward time (a violating row still serves; the warn names it for the
-- config owner). Mirrors the documented rules:
--   * rewardItemId, when overridden, must have a slot in the catalog index
--     above (PRODUCTS cosmetic grants + CRATE odds rows). The GLOBAL default
--     (PARTICIPATION_REWARD.rewardItemId, RegattaFlag) is deliberately NOT
--     checked — it is not a catalog SKU and is marker-only by design.
--   * rewardDays, when overridden, must be >= 1 and <=
--     EVENT_ROTATION.windowLengthDays (a threshold past the window length
--     would make the reward unreachable within its own window).
for _, eventDef in LAUNCH_EVENTS do
	if eventDef.rewardItemId ~= nil and COSMETIC_SLOT_BY_ITEM[eventDef.rewardItemId] == nil then
		warn(
			string.format(
				"[LiveOpsService] EventDef %s: rewardItemId '%s' has no slot in ProductCatalog"
					.. " (PRODUCTS grants + CRATE odds rows) — its reward would deliver marker-only,"
					.. " never as a real ownedCosmetics entry",
				eventDef.id,
				eventDef.rewardItemId
			)
		)
	end
	if eventDef.rewardDays ~= nil and (eventDef.rewardDays < 1 or eventDef.rewardDays > ROTATION.windowLengthDays) then
		warn(
			string.format(
				"[LiveOpsService] EventDef %s: rewardDays %d outside 1..%d (EVENT_ROTATION.windowLengthDays)"
					.. " — a threshold past the window length can never be reached",
				eventDef.id,
				eventDef.rewardDays,
				ROTATION.windowLengthDays
			)
		)
	end
end

-- Duplicate guard for the grant path (MonetizationService isCosmeticOwned
-- pattern, init.luau:465-472): a player who already owns the override
-- cosmetic (e.g. bought the figurehead before earning it) keeps ONE array
-- entry — the event grant never appends a second one (§9.2: a repeated
-- cosmetic id is worthless, and crate dupes compensate with vouchers, so a
-- second event copy would be dead weight at best).
local function isCosmeticOwned(profile: ProfileData.Profile, itemId: string): boolean
	for _, owned in profile.ownedCosmetics do
		if type(owned) == "table" and owned.itemId == itemId then
			return true
		end
	end
	return false
end

-- §6.4 step 5's "day-count rewards grant": granted the moment the window's
-- requiredDays-th DISTINCT day marker lands (not at window close — a
-- window-close grant would demand the player be online at Friday 00:00 UTC
-- to ever receive it, which no offline path can deliver; deviation from the
-- §6.4 close-of-window sketch flagged to the spec owner via this comment).
-- Idempotent forever via the questFlags ownership marker (the guard above).
-- requiredDays-th is the ACTIVE EVENT's resolved day count (per-event
-- override or the global default, PC2 Lane A2). Delivery: a catalog-backed
-- reward ALSO lands as a real §12.4 ownedCosmetics entry below — the
-- earned cosmetic is equippable through the existing EquipCosmetic path —
-- while a non-catalog id (RegattaFlag) stays marker-only.
local function grantEventReward(player: Player, profile: ProfileData.Profile, event: LiveOpsConfig.EventDef): ()
	local eventId = event.id
	local rewardItemId = eventRewardItemId(event)
	local rewardDays = eventRewardDays(event)
	local rewardFlag = REWARD_FLAG_PREFIX .. rewardItemId
	if profile.questFlags[rewardFlag] == true then
		return -- the reward is granted: earned once, never re-granted
	end
	profile.questFlags[rewardFlag] = true
	if COSMETIC_SLOT_BY_ITEM[rewardItemId] ~= nil then
		-- Frozen-catalog cosmetic (PC2 Lane A2 overrides):
		-- figureheadGildedTide / emblemKrakenMark-class ids deliver the
		-- ADVERTISED cosmetic — a §12.4 ownedCosmetics entry the existing
		-- EquipCosmetic path accepts (MonetizationService init.luau:902-918)
		-- — not just the internal marker. Sanitize repairs this array shape
		-- on load (ProfileSanitize init.luau:471-491); the guard keeps a
		-- corrupt in-memory value from erroring the §9.2 hook handler.
		if type(profile.ownedCosmetics) ~= "table" then
			profile.ownedCosmetics = {}
		end
		if not isCosmeticOwned(profile, rewardItemId) then
			table.insert(
				profile.ownedCosmetics,
				{ itemId = rewardItemId, acquiredAt = os.time() } :: ProfileData.OwnedCosmetic
			)
		end
	end
	-- The marker (+ the ownedCosmetics entry for catalog rewards) rides the
	-- profile copy to the client. This is NOT a doubloon payout, so no
	-- DoubloonDelta fires (ProfileSync precedes DoubloonDelta on every payout
	-- — there is no payout here to sequence).
	ProfileService.fireSync(player)
	Telemetry.push(Telemetry.newEventRewardGranted(player.UserId, eventId, rewardItemId))
	print(
		string.format(
			"[LiveOpsService] EventRewardGranted: user %d earned %s (event %s reached %d days)",
			player.UserId,
			rewardItemId,
			eventId,
			rewardDays
		)
	)
end

-- SERVER-ONLY (the notify* pattern of QuestService §9.2): the integrator's
-- §9.2 hook handlers call this once per qualifying player action. Fail-silent
-- on an unloaded profile.
function LiveOpsService.notifyQualifyingAction(player: Player): ()
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	-- ROTATION-BOUNDARY GUARD: the rotation loop republishes currentWindow up
	-- to ROLLOVER_GUARD_SECONDS (~1 s) AFTER a boundary, so reading the cached
	-- table here would attribute an action fired in that gap to the ENDED
	-- window — stamped, then swept by sweepStaleDayMarkers on the player's
	-- next qualifying action. computeWindow is pure clock math (§6.4 step 1),
	-- so the window is re-read from os.time() at ACTION time and the stamp
	-- lands in whichever window the clock is actually inside. RESIDUAL
	-- (documented, accepted): in that same gap the NEW window's banner/props/
	-- EventWindowStart have not published yet and EventStateRequest replies
	-- still carry the ended window until the loop wakes — the participation
	-- record is correct, only the presentation lags by ~1 s.
	local window = computeWindow(os.time())
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		return -- profile not loaded; nothing to mark
	end

	local eventId = window.event.id
	sweepStaleDayMarkers(profile, window.start)

	local utcDay = math.floor(os.time() / SECONDS_PER_DAY) -- UTC day index (QuestService §9.1 clock)
	local dayFlag = DAY_FLAG_PREFIX .. eventId .. "_" .. tostring(window.start) .. "_" .. tostring(utcDay)
	if profile.questFlags[dayFlag] ~= true then
		profile.questFlags[dayFlag] = true
		-- §6.4 step 4, A-lane amendment (PC2 Lane A2): EventParticipated now
		-- fires on the FIRST qualifying action per player per event per UTC
		-- DAY — deduped by THIS day-flag check itself, no separate state —
		-- and carries utcDay. (Was: once per window, gated on
		-- countWindowDays == 1 — the UTC day is the A-lane measurement unit
		-- the ask pins; countWindowDays stays for the reward threshold
		-- below. The event name and eventId field are unchanged.)
		Telemetry.push(Telemetry.newEventParticipated(player.UserId, eventId, utcDay))
	end

	-- Reward check on every qualifying action (the ownership guard makes the
	-- grant idempotent, so re-checking is free). The day threshold resolves
	-- per-event (override or global default — PC2 Lane A2).
	if countWindowDays(profile, eventId, window.start) >= eventRewardDays(window.event) then
		grantEventReward(player, profile, window.event)
	end
end

--------------------------------------------------------------------------------
-- LeaderboardProvider (§6.5) — interface + no-op provider; the MemoryStore
-- SortedMap implementation is explicitly NOT built (§17 Q1: deferred to M6+,
-- PLAN §8 "(later)"). Future implementation contract (documented, not coded):
--   * partition key = the window start epoch (weekly partition, §6.5)
--   * write-on-flush cadence ~30 s -- TUNE AT PLAYTEST (§6.5 table)
--   * crash posture Tolerate (§14): a lost final flush costs one score
--     update; scores re-derive from profile stats on next join
--   * record milestones post to the SAME server-wide banner (§6.5 row 4)
--------------------------------------------------------------------------------

export type LeaderboardEntry = {
	userId: number, -- Roblox UserId only (SPEC-M5 Telemetry-Schema §3 — never a name)
	score: number,
}

export type LeaderboardProvider = {
	submit: (userId: number, score: number) -> (),
	top: (n: number) -> { LeaderboardEntry },
	around: (userId: number) -> { LeaderboardEntry },
}

-- No-op provider (M4): submissions are accepted and discarded, queries
-- return empty. Every consumer works unchanged when the M6+ implementation
-- swaps in behind the same interface.
local noopLeaderboardProvider: LeaderboardProvider = {
	submit = function(_userId: number, _score: number): ()
		return
	end,
	top = function(_n: number): { LeaderboardEntry }
		return {}
	end,
	around = function(_userId: number): { LeaderboardEntry }
		return {}
	end,
}
table.freeze(noopLeaderboardProvider)
LiveOpsService.LeaderboardProvider = noopLeaderboardProvider

--------------------------------------------------------------------------------
-- §7 content-drop pipeline emitter (INERT in M4 — §7.1 fence: the first
-- actual drop is post-launch; no drop content ships in M4). Live-ops calls
-- shipRegionDrop(regionId, dropIndex) on drop day: it fires RegionDropShipped
-- (§12.3) and the §7.3 step 9 launch-day banner through the same server-wide
-- surface. The drop's parameters live in the inert REGION_DROP_TEMPLATE
-- (LiveOpsConfig init.luau:141-149); the per-drop rehearsal checklist is
-- docs, not code (§7.3). Rollback = disable the drop's tags/config row
-- (§7.3 step 10) — nothing here constructs or edits geometry.
--------------------------------------------------------------------------------

function LiveOpsService.shipRegionDrop(regionId: string, dropIndex: number): ()
	-- Server-side re-validation (PROTOCOL §5.1: every entry point validates).
	if type(regionId) ~= "string" or #regionId == 0 then
		return
	end
	if type(dropIndex) ~= "number" or dropIndex < 1 or dropIndex % 1 ~= 0 then
		return
	end
	Telemetry.push(Telemetry.newRegionDropShipped(SERVER_ACTOR_USER_ID, regionId, dropIndex))
	broadcastBanner("New waters discovered: " .. regionId .. "!")
	print(string.format("[LiveOpsService] RegionDropShipped: %s (drop %d)", regionId, dropIndex))
end

--------------------------------------------------------------------------------
-- §12.5 EventStateRequest handling (server half only — NO client producer
-- exists yet: no shipped client code fires this remote; the M5 client
-- bootstrap is the tracked consumer). The integrator adds the remote name to
-- main.server.lua's REMOTE_NAMES (C→S, no args — §12.5 row); on an
-- UNTHROTTLED firing this module replies ON THE SAME REMOTE with the
-- server-built state table — a firing inside the per-player rate gate below
-- is dropped fail-silently with NO reply. There is no client payload to
-- validate (no client sends one and none is read — fail-silent by
-- construction, §12.5 footer), and the reply is server fact only
-- (PROTOCOL §5.1 — the client never computes event state, §6.4 step 1).
-- A UI consumes windowEnd (UTC epoch) and renders real remaining time only
-- (§6.4 step 6).
--------------------------------------------------------------------------------

-- C2 audit fix #9: rate gate for the read-only sync remote (the vault's
-- remote pattern: rate -> arg count -> validators -> handler — this remote
-- takes no args and has no payload to validate, §12.5). A firing within
-- STATE_REQUEST_MIN_INTERVAL of this player's last SERVED one is ignored
-- fail-silently; only an actually-served reply refreshes the timestamp, so
-- the cooldown measures payload sends. Stale timestamps are harmless and
-- bounded (one number per departed userId); this module has no
-- PlayerRemoving handler, so they are left in place.
local lastStateRequestServedAt: { [number]: number } = {}

if stateRemote ~= nil then
	stateRemote.OnServerEvent:Connect(function(player: Player)
		local lastServedAt = lastStateRequestServedAt[player.UserId]
		if lastServedAt ~= nil and (os.clock() - lastServedAt) < STATE_REQUEST_MIN_INTERVAL then
			return -- inside the per-player cooldown: ignored fail-silently
		end
		local now = os.time()
		local window = currentWindow
		if window == nil or now >= window.endAt then
			window = computeWindow(now)
			currentWindow = window
		end
		lastStateRequestServedAt[player.UserId] = os.clock()
		stateRemote:FireClient(player, windowStateTable(window))
	end)
end

--------------------------------------------------------------------------------
-- Window lifecycle (§6.4 steps 2/5): publish the current window at boot, then
-- sleep until just past each rotation boundary and re-publish. Pure clock
-- math — no store, no timer state to lose; a crashed server simply recomputes
-- on boot (§14). EventWindowStart fires once per server boot per window.
--------------------------------------------------------------------------------

local function publishWindowStart(window: WindowState): ()
	applyEventProps(window.event)
	Telemetry.push(Telemetry.newEventWindowStart(SERVER_ACTOR_USER_ID, window.event.id, window.durationSeconds))
	broadcastBanner(window.event.name .. " is live!")
	print(
		string.format(
			"[LiveOpsService] window %d: %s (%s) %d..%d UTC, %d s remaining; prop tags %s",
			window.windowNumber,
			window.event.name,
			window.event.id,
			window.start,
			window.endAt,
			window.endAt - os.time(),
			table.concat(window.event.propTags, ", ")
		)
	)
end

local bootWindow = computeWindow(os.time())
currentWindow = bootWindow
publishWindowStart(bootWindow)

task.spawn(function()
	while true do
		local window = currentWindow
		if window == nil then
			break -- unreachable: currentWindow is assigned above and below
		end
		local sleepSeconds = (window.endAt - os.time()) + ROLLOVER_GUARD_SECONDS
		task.wait(math.max(sleepSeconds, 1))
		local nextWindow = computeWindow(os.time())
		if nextWindow.start ~= window.start then
			-- §6.4 step 5: window-end banner, then the next window resolves on
			-- rotation (new props, new banner, new EventWindowStart). No
			-- penalty, no FOMO — the old event returns on its next rotation.
			broadcastBanner(window.event.name .. " has ended — thanks for sailing!")
			currentWindow = nextWindow
			publishWindowStart(nextWindow)
		end
	end
end)

print(
	"[LiveOpsService] online: rotation anchored wday "
		.. tostring(ANCHOR_WDAY_LUA)
		.. " "
		.. tostring(ROTATION.rotationHourUtc)
		.. ":00 UTC, 6-event launch set (§6.3 four + PC2 Lane A2 goldenCurrent/fleetSurge), modifier seams exposed (getModifier/getActiveEvent),"
		.. " questFlags participation tracking, LeaderboardProvider no-op (M6+),"
		.. " RegionDropShipped emitter inert (first drop post-launch)"
)

table.freeze(LiveOpsService)
return LiveOpsService
