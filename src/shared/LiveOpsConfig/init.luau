--!strict
-- LiveOpsConfig — frozen Shared pure-data tables for the M4 weekly event
-- framework and the post-launch region-drop pipeline (SPEC-M4-M5-LiveOps
-- §6/§7; §16 Shared layer). Dependency-free like ProfileData: no services,
-- no instances, no requires. Consumers invent no values and no ids — the
-- server reads these tables verbatim (CONTRACT §3.2 policy) and applies
-- modifier math inside the owning services' server logic (§6.4 step 3),
-- never here.
--
-- Event windows are computed server-side from os.time() + this config
-- (§6.4 step 1 — clients never compute event state, PROTOCOL §5.1); window
-- state is never persisted (§14: tolerate — a crashed server recomputes
-- the window on boot). M4 adds NO schema change: event participation
-- bookkeeping is session-scoped (§12.4).

local LiveOpsConfig = {}

--------------------------------------------------------------------------------
-- Types
--------------------------------------------------------------------------------

-- Closed modifier-kind union — the §6.3 launch set, VERBATIM. The PC2 Lane A2
-- extension (COORDINATION.md C-8: goldenCurrent, fleetSurge) authorizes union
-- growth but does not need it — see the FLAG note below the type. A new kind
-- is added here, once, never as a raw string at a call site (same policy as
-- ProfileData.DOUBLOON_SOURCES). Multipliers scale a server-side quantity;
-- the bump kind is an additive offset (tier bump). Dig loot-table weights are
-- NEVER a modifier kind (§6.4 step 3 — published odds stay published,
-- PROTOCOL §2.2); the closed union makes a dig-weight kind unrepresentable at
-- the type level, and the LiveOpsConfig spec pins the EXACT kind set so one
-- cannot slip in.
--
-- PC2 Lane A2 FLAG (closest safe version, per the directive): the two new
-- events REUSE existing kinds instead of shipping new ones. A kind is only
-- meaningful when a consumer applies it at an application site (§6.4 step 3
-- — "modifier applied inside the relevant service's server logic"); the A2
-- fix constraints freeze the four consumer services, so no new application
-- site can come online — a new kind would either be inert (no consumer reads
-- it) or a synonym of an existing seam. goldenCurrent therefore hooks the
-- plunder doubloon yield via the existing pirateLootMultiplier kind, and
-- fleetSurge hooks the deep-band kraken roll via the existing
-- krakenChanceMultiplier kind — both application sites already shipped and
-- already published-odds-safe (see the LAUNCH_EVENTS entries).
export type EventModifierKind =
	"saleMultiplier"
	| "krakenChanceMultiplier"
	| "krakenLootTierBump"
	| "pirateChanceMultiplier"
	| "pirateLootMultiplier"

export type EventModifier = {
	kind: EventModifierKind, -- what the owning service multiplies/offsets (§6.4 step 3)
	-- multiplier ≥ 1, or the additive offset for the bump kinds (tier bump /
	-- percentage-point bump ≥ 0 — §6.3, PC2 Lane A2)
	value: number,
}

-- One LAUNCH_EVENTS entry (§6.3 table, verbatim). id is the server catalog
-- id carried by the Event* telemetry payloads (§6.6 EventWindowStart/
-- EventParticipated/EventRewardGranted); name is the banner/UI display
-- string; propTags toggle tagged dressing props at the harbor when the
-- window opens (§6.4 step 2 — CollectionService tags, PROTOCOL §5.4).
export type EventDef = {
	id: string,
	name: string,
	modifiers: { EventModifier }, -- empty = dressing-only event (petalRegatta, §6.3)
	propTags: { string }, -- repo PascalCase tag convention (PlayerBoat, MarkedSite, …)
	-- OPTIONAL per-event participation-reward override (PC2 Lane A2
	-- extension, flagged): nil = the global PARTICIPATION_REWARD rule applies
	-- verbatim (3 days → RegattaFlag). When present, rewardItemId MUST be a
	-- cosmetic id that already exists in a frozen catalog (a ProductCatalog
	-- PRODUCTS/CRATE itemId — LiveOpsConfig is dependency-free and cannot
	-- verify that itself; the LiveOpsConfig spec enforces it against the
	-- frozen catalogs), and rewardDays MUST be ≥ 1 and ≤
	-- EVENT_ROTATION.windowLengthDays.
	rewardItemId: string?,
	rewardDays: number?,
}

--------------------------------------------------------------------------------
-- EVENT_ROTATION — the real weekly schedule (§6.2). os.date("!*t", t) is
-- UTC: Lua wday numbers 1 = Sunday … 5 = Thursday, 6 = Friday … 7 = Saturday.
-- The rotationWeekdayUtc value below (5) is FRIDAY in the CONFIG numbering —
-- LiveOpsService converts it into Lua wday (+1, its ANCHOR_WDAY_LUA), so
-- exactly one of {config value, offset} changes when the §18 Q7 slot is
-- retuned, never both. The anchor itself is arbitrary (open question §18 Q7:
-- confirm the slot for the target audience's timezone) — live-ops rule: real
-- timers only, no fake urgency (PROTOCOL §2.2), and a missed window returns
-- on its next rotation.
--------------------------------------------------------------------------------

local EVENT_ROTATION = {
	rotationWeekdayUtc = 5, -- Friday -- TUNE AT PLAYTEST (§6.2; §18 Q7)
	rotationHourUtc = 0, -- 00:00 UTC -- TUNE AT PLAYTEST (§6.2; §18 Q7)
	windowLengthDays = 7, -- all event content unlimited within the window (§6.2)
}
LiveOpsConfig.EVENT_ROTATION = EVENT_ROTATION

--------------------------------------------------------------------------------
-- LAUNCH_EVENTS — the §6.3 launch set, verbatim (4 rotating types -- TUNE
-- AT PLAYTEST) + the PC2 Lane A2 extension (goldenCurrent, fleetSurge —
-- COORDINATION.md C-8; flagged for spec §6.3), 6 rotating types total.
-- ARRAY, and the array order IS the rotation order: window
-- N after the anchor rotates to entry ((N - 1) % #LAUNCH_EVENTS) + 1 —
-- with 6 entries the two PC2 events rotate on the 5th and 6th slots of every
-- 6-week cycle.
-- Each entry repeats its id as a field (DOUBLOON_SOURCES pattern) so a
-- consumer never keys off a bare index. Values are consumed server-side
-- only (§6.4 step 3): saleMultiplier scales TradeService sale value;
-- krakenChanceMultiplier scales KrakenService's deep-band kraken encounter
-- chance (also Fleet Surge's seam, below); krakenLootTierBump is the +1
-- kraken loot tier; pirateChanceMultiplier scales CombatService ambush
-- chance; pirateLootMultiplier scales the plunder doubloon yield (also
-- Golden Current's seam, below). No event touches dig loot-table
-- weights (PROTOCOL §2.2).
--------------------------------------------------------------------------------

local LAUNCH_EVENTS: { EventDef } = {
	{
		id = "doubloonFestival",
		name = "Doubloon Festival",
		modifiers = {
			{ kind = "saleMultiplier", value = 1.25 }, -- sale value ×1.25 -- TUNE AT PLAYTEST (§6.3)
		},
		propTags = { "EventDoubloonFestival" }, -- harbor bunting + gold accents (§6.3)
	},
	{
		id = "krakenSeason",
		name = "Kraken Season",
		modifiers = {
			{ kind = "krakenChanceMultiplier", value = 1.5 }, -- encounter chance ×1.5 -- TUNE AT PLAYTEST (§6.3)
			{ kind = "krakenLootTierBump", value = 1 }, -- kraken loot tier +1 -- TUNE AT PLAYTEST (§6.3)
		},
		propTags = { "EventKrakenSeason" }, -- storm palette shift, deeper Atmosphere (§6.3, within PROTOCOL §3.2 ranges)
	},
	{
		id = "petalRegatta",
		name = "Petal Regatta",
		modifiers = {}, -- dressing-only: petal density up + race checkpoints, no server modifier (§6.3)
		propTags = { "EventPetalRegatta" }, -- pink dressing reuse (§6.3)
	},
	{
		id = "pirateArmada",
		name = "Pirate Armada",
		modifiers = {
			{ kind = "pirateChanceMultiplier", value = 1.5 }, -- ambush chance ×1.5 -- TUNE AT PLAYTEST (§6.3)
			{ kind = "pirateLootMultiplier", value = 1.5 }, -- pirate loot ×1.5 -- TUNE AT PLAYTEST (§6.3)
		},
		propTags = { "EventPirateArmada" }, -- extra sails on horizon silhouettes (§6.3)
	},
	{
		-- PC2 Lane A2 (COORDINATION.md C-8): doubloon GAIN multiplier window.
		-- SHIPPED SEAM (FLAGGED — closest safe version, per the directive's
		-- fallback language): the plunder doubloon yield, via the existing
		-- §6.3 pirateLootMultiplier kind. This is the ONLY doubloon-gain
		-- application site the LiveOpsService modifier plumbing reaches
		-- without editing the four consumer services: TradeService's sale
		-- seam already multiplies the booster factor at the same expression
		-- (TradeService init.luau:173), so a gain event there would stack
		-- with the booster and break the directive's never-stacks rule, and
		-- the QuestService/CrewQuestService payout paths expose NO event seam
		-- in the frozen consumers at all. STACKING RULE (explicit): the
		-- plunder yield is never booster-scaled (CombatService applies no
		-- booster at any of its seams), so Golden Current's factor and the
		-- booster's factor can never multiply — the §8.3.4 "boosters never
		-- stack" rule holds by construction, no max() gate needed. GAINS
		-- only: the published 15-30 plunder roll stays published (the
		-- multiplier scales the yielded doubloons, never an item-roll weight
		-- — the CombatService plunder comment documents this exact pattern),
		-- and dig loot-table weights plus every other published odds table
		-- are untouched (PROTOCOL §2.2).
		id = "goldenCurrent",
		name = "Golden Current",
		modifiers = {
			{ kind = "pirateLootMultiplier", value = 1.5 }, -- plunder doubloons ×1.5 -- TUNE AT PLAYTEST (PC2 Lane A2)
		},
		propTags = { "EventGoldenCurrent" }, -- shimmering gold-current dressing (PC2 Lane A2)
		rewardItemId = "figureheadGildedTide", -- EXISTING frozen-catalog cosmetic (ProductCatalog figurehead SKU) — no id invented
		rewardDays = 3, -- PARTICIPATION_REWARD-consistent: 3 days of one window
	},
	{
		-- PC2 Lane A2 (COORDINATION.md C-8): deep-band hostile-encounter
		-- elevation. SHIPPED SEAM (FLAGGED — closest safe version): the
		-- deepKrakenBand kraken roll, via the existing §6.3
		-- krakenChanceMultiplier kind — the ONLY hostile roll in band water
		-- (CombatService's per-leg pirate roll is gated
		-- `waters ~= "deepKrakenBand"`) and the only encounter surface the
		-- frozen KrakenService exposes to live-ops. ×1.33 ≈ the directive's
		-- "+N percentage points" example at the published 0.15 base
		-- (CombatData ENCOUNTER_ODDS.deepKrakenBand.kraken = 0.15 → ≈0.20 for
		-- the window), clamped ≤ 1 at the roll; the §4.3 pity/first-contact
		-- guarantee stays exactly 1 (the multiplier rides the non-pity branch
		-- only). The harbor is not band water (CombatData.waters classifies
		-- the harbor first), so the harbor zero-encounter invariant holds,
		-- and NO roll surface is added outside the band — deepKrakenBand
		-- stays the ONLY kraken roll. The frozen ENCOUNTER_ODDS table itself
		-- is never modified (the odds TERM is scaled at the roll, the same
		-- published-odds-safe pattern Kraken Season ships on this seam, §6.4
		-- step 3).
		id = "fleetSurge",
		name = "Fleet Surge",
		modifiers = {
			{ kind = "krakenChanceMultiplier", value = 1.33 }, -- deep-band kraken roll ×1.33 (0.15 → ≈0.20) -- TUNE AT PLAYTEST (PC2 Lane A2)
		},
		propTags = { "EventFleetSurge" }, -- hostile sails massing on the horizon (PC2 Lane A2)
		rewardItemId = "emblemKrakenMark", -- EXISTING frozen-catalog cosmetic (ProductCatalog sailEmblem SKU) — no id invented
		rewardDays = 3, -- PARTICIPATION_REWARD-consistent: 3 days of one window
	},
}
LiveOpsConfig.LAUNCH_EVENTS = LAUNCH_EVENTS

--------------------------------------------------------------------------------
-- PARTICIPATION_REWARD — gameplay-earned event cosmetic (§6.3): play on 3
-- separate days of one window → the "RegattaFlag" sail emblem. Earned, not
-- bought — the event must not become a storefront (PROTOCOL §2.1).
-- requiredDays counts distinct UTC days with a first qualifying action
-- inside one window; tracking is per player + window, session-scoped
-- bookkeeping in LiveOpsService (no schema change, §12.4).
--
-- This is the DEFAULT rule for every window. An event entry may override it
-- per-event (EventDef.rewardItemId/rewardDays, PC2 Lane A2 — flagged);
-- overrides MUST use cosmetic ids that already exist in a frozen ProductCatalog
-- (the spec enforces this). Note RegattaFlag itself is the §6.3-named event
-- cosmetic granted as a questFlags ownership marker (MonetizationService
-- init.luau:332), not a ProductCatalog SKU — pre-existing §6.3 shape, kept
-- verbatim.
--------------------------------------------------------------------------------

local PARTICIPATION_REWARD = {
	requiredDays = 3, -- separate days of one window -- TUNE AT PLAYTEST (§6.3)
	rewardItemId = "RegattaFlag", -- cosmetic id, zero stats (§6.3)
}
LiveOpsConfig.PARTICIPATION_REWARD = PARTICIPATION_REWARD

--------------------------------------------------------------------------------
-- REGION_DROP_TEMPLATE — post-launch content-drop parameters (§7.2),
-- INERT in M4: the 5-island roster is the M1–M3 scope (§7.1 fence, locked)
-- and the first actual drop ships post-launch — M4 only builds and
-- rehearses the pipeline (§7.3). One drop = 1 island region + 1 loot tier
-- + 1 encounter tier + 1 map-tier gate + 1 marketplace-dressing wardrobe
-- (§7.2); the gate stays doubloon-bought (§7.2, PLAN §6 maps). A broken
-- drop reverts by disabling its tags/config row — no destructive place
-- edit (§7.3 step 10).
--------------------------------------------------------------------------------

local REGION_DROP_TEMPLATE = {
	cadenceDays = 14, -- one region drop every 14 days -- TUNE AT PLAYTEST (§7.2)
	padSizeStudsMin = 800, -- art-bible rectangle pads, 800²–1200² -- TUNE AT PLAYTEST (§7.2, PLAN §11)
	padSizeStudsMax = 1200,
	taskSiteCountMin = 2, -- 2–4 task sites per dropped region -- TUNE AT PLAYTEST (§7.2)
	taskSiteCountMax = 4,
	landmarkHeightStudsMin = 40, -- landmark ≥40 studs tall, silhouette through haze -- TUNE AT PLAYTEST (§7.2, PROTOCOL §3.1)
}
LiveOpsConfig.REGION_DROP_TEMPLATE = REGION_DROP_TEMPLATE

--------------------------------------------------------------------------------
-- Freezing - constants are read-only from every consumer (same shallow-
-- freeze policy as ProfileData: outer tables frozen at the top level, entry
-- tables read-only by convention — consumers must not mutate them).
--------------------------------------------------------------------------------

table.freeze(LiveOpsConfig.EVENT_ROTATION)
table.freeze(LiveOpsConfig.LAUNCH_EVENTS)
table.freeze(LiveOpsConfig.PARTICIPATION_REWARD)
table.freeze(LiveOpsConfig.REGION_DROP_TEMPLATE)
table.freeze(LiveOpsConfig)

return LiveOpsConfig
