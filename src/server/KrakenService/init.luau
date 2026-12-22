--!strict
-- KrakenService — Kraken Seas M2: the 3-phase kraken event (SPEC-M2 §7,
-- PLAN §4) plus the deep-waters encounter roll that triggers it (SPEC-M2
-- §4.2-§4.3). The last M2 module; required from main.server.lua like every
-- other service (self-booting: the require runs the director + wiring).
--
-- TRIGGER (SPEC-M2 §4.2-§4.3): one kraken roll per manned LEG that touches
-- the deep kraken band (CombatData.waters: Z <= -8500, WATERS
-- .deepKrakenBandMaxZ), scheduled 6-10 s
-- after band entry so the threat approaches, rolled against
-- CombatData.ENCOUNTER_ODDS.deepKrakenBand.kraken (0.15 — consumed verbatim,
-- no odds invented here). Overrides:
--   * guaranteed 100% FIRST-EVER contact per player —
--     profile.questFlags["KrakenWatersSeen"] absent -> the roll fires at 100%
--     and the flag is set when it does (deterministic first contact, §4.3);
--   * session PITY — 3 consecutive dry kraken-water legs make the next band
--     leg roll at 100% (§4.3; per-session server state, a rejoin resets it);
--   * per-crew cooldown 300 s after any event ends (§4.1 rule 3);
--   * server cap — at most ONE live kraken event per server (§7.2);
--   * encounters only target MANNED boats (§4.1 rule 5) and mutual threat
--     suppression (§4.1 rule 4): a live pirate ambush postpones the kraken
--     roll, and while the event runs the target boat carries the
--     "KrakenEncounter" tag that CombatService's director already checks
--     before spawning skiffs (CombatService/init.luau director roll, the
--     HasTag(boat, "KrakenEncounter") checks) — the deep band itself never
--     rolls pirates (CombatService/init.luau director roll, the
--     waters ~= "deepKrakenBand" guard).
--
-- EVENT (SPEC-M2 §7.3, numbers from frozen CombatData.KRAKEN where it
-- carries them — tentacleHp 50, eyeHp 150, eyeWindow 15, grabTentacles 4):
--   TELEGRAPH (5 s) rumble + whirlpool forms beside the boat, no damage,
--     cancellable on wreck/dock/abandon -> GRAB: grabTentacles blocky rigs
--     rise (3 s), lunge (0.8 s) and WELD to the hull (§7.2 tip weld); each
--     tentacle is a "CombatTarget" (hp = KRAKEN.tentacleHp) destroyed via
--     the standard SetAttribute("hp") projectile contract — the crew shoots
--     them off. While pinned, BoatService scales driver thrust x0.2 through
--     the "KrakenPinned" hull attribute, and the assembly is server-owned
--     so the fight is authoritative. A 30 s zero-damage safety valve
--     releases everything (no loot, no penalty — §7.3 step 3).
--   THE PULL: drift toward the whirlpool center at PULL_ACCEL (a KrakenService
--     VectorForce on the hull — server-written constraint properties drive
--     the assembly under BoatService's ownership model, BoatService
--     init.luau:496-567); escape radius 120, cap 30 s; 1 replacement
--     tentacle (30 HP) 50% of the time; destroying it ends the pull early.
--     Escaping = RELEASE (submerge, no loot). Crossing within 25 studs of
--     the center = 25 hull damage + wreck interrupt (§7.3 step 7, §10.1).
--   THE EYE: the eye assembly surfaces for KRAKEN.eyeWindow seconds, a
--     "CombatTarget" with hp = KRAKEN.eyeHp; killed -> DEFEATED (loot +
--     server-wide filtered banner), window expires -> submerge (a bonus
--     window, never a punishment — §7.3 step 6).
--   WRECK INTERRUPT: target boat destroyed/despawned/abandoned at ANY phase
--     -> release, submerge, no loot (§7.3 step 7).
--
-- DEFEAT (SPEC-M2 §7.5 + §8): crew-bound-120s loot chest (doubloons 80-150
-- + one item roll: pearl 45% -> shell 35% -> petalRelic 18% -> krakenRelic
-- 2% — the relic row is weight-0-gated OFF in M2 and ACTIVATED in M3, SPEC-M3
-- §7.1/§7.4: pityCounters["krakenRelic"] runs the identical forced-roll rule
-- (counter >= 119 -> forced hit, reset, ceiling 120) and forced hits emit
-- PityGuaranteeHit("krakenRelic", rollsSpent)) that is NEVER public, granted
-- through ProfileService with the sync-BEFORE-DoubloonDelta covenant;
-- KrakenBanner S->C fires "The crew of <DisplayName> bested the Kraken!"
-- through TextService:FilterStringAsync (broadcast context) with the nameless
-- fallback on any filter error — never an unfiltered broadcast (PROTOCOL
-- §2.4). The banner + defeat sting fire immediately at the kill so the M2
-- exit criterion's "within 1 s" holds (SPEC-M2 §16 check 7).
--
-- TELEMETRY (SPEC-M5 §1.3 catalog, named owner KrakenService, server-side
-- only): KrakenPhaseStart/KrakenPhaseEnd for the grab|pull|eye phases
-- (Types.luau enum amended per SPEC-M2 §15.3 before these emitters landed).
-- TELEGRAPH is not a catalog phase and emits nothing; no other event name is
-- invented here (the CombatService no-invented-names precedent).
--
-- AUDIO (AUDIO-PACK.md §1 monster trio, TODO-9 — KrakenService is the named
-- owner): mon_kraken_rumble loops on the whirlpool surface point through
-- TELEGRAPH + GRAB (Linear 100/1200), mon_tentacle_grab fires per pin (the
-- row's short 2.30 s alternate for the 0.8 s snap, pitch-varied per §2.2),
-- mon_kraken_defeat_sting plays 2D server-wide under the banner, and the
-- §13.1 eye-roar beat uses the rumble row's recorded roar alternate. Cue
-- fallbacks (splash, wood splinter) are the SHARED COMBAT CONTRACT ids.
--
-- Remotes are created ONLY by main.server.lua (CONTRACT §4). None of them
-- is load-bearing here — the state machine, damage contract, loot and
-- telemetry run without any remote — so each is consumed with a bounded
-- wait and a warn-and-degrade instead of a hard disable (CombatService's
-- bounded-wait pattern, init.luau:234-258).

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local CombatData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CombatData"))
local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
local WorldConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WorldConfig"))
-- Server sibling; the loot grant mirrors CombatService's plunder credits
-- (mutate live profile -> fireSync -> DoubloonDelta(newTotal, source)).
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))
-- M4 live-ops sibling (SPEC-M4-M5-LiveOps §6.4 step 3): the Kraken Season's
-- krakenChanceMultiplier is applied INSIDE this service's band roll (the
-- §6.3 encounter-chance modifier). Usually a module-cache no-op by this
-- line — TradeService (earlier in main.server.lua's chain) already booted
-- the module; no cycle either way (it consumes only Shared + ProfileService).
local LiveOpsService = require(script.Parent:WaitForChild("LiveOpsService"))

local KrakenService = {}

--------------------------------------------------------------------
-- Frozen config (consumed verbatim — SPEC-M2 §11.1, no odds invented)
--------------------------------------------------------------------

local KRAKEN = CombatData.KRAKEN
local ENCOUNTER_ODDS = CombatData.ENCOUNTER_ODDS

--------------------------------------------------------------------
-- Phase tuning (SPEC-M2 §7.3; constants CombatData.KRAKEN does not carry)
--------------------------------------------------------------------
-- TELEGRAPH length (§7.3 step 1). Not a telemetry phase (§15.3 enum).
local TELEGRAPH_DURATION = 5 -- TUNE HERE AT PLAYTEST
-- GRAB safety valve (§7.3 step 3): zero tentacle damage for this long
-- releases everything with no loot and no penalty.
local GRAB_SAFETY_WINDOW = 30 -- TUNE HERE AT PLAYTEST
-- THE PULL (§7.3 step 4): drift accel toward the whirlpool center (~60% of
-- Tier-1 130 thrust so full throttle wins), escape radius, phase cap, and
-- the 50% replacement-tentacle roll with its 30 HP.
local PULL_ACCEL = 78 -- TUNE HERE AT PLAYTEST
local PULL_ESCAPE_RADIUS = 140 -- TUNE HERE AT PLAYTEST
local PULL_CAP = 30 -- TUNE HERE AT PLAYTEST
local PULL_SPARE_CHANCE = 0.5 -- TUNE HERE AT PLAYTEST
local PULL_SPARE_HP = 30 -- TUNE HERE AT PLAYTEST (§7.3 step 4)
-- Wreck interrupt (§7.3 step 7 + §10.1): crossing within this of the
-- whirlpool center deals this hull damage once and ends the event.
local WRECK_CENTER_RADIUS = 25 -- TUNE HERE AT PLAYTEST
local WRECK_CENTER_DAMAGE = 25 -- TUNE HERE AT PLAYTEST (§10.1)
-- BoatService thrust-scale seam from frozen WorldConfig.
local KRAKEN_PINNED_ATTRIBUTE = WorldConfig.KRAKEN_PINNED_ATTRIBUTE
local STORM_INTENSITY_ATTRIBUTE = WorldConfig.STORM_INTENSITY_ATTRIBUTE

--------------------------------------------------------------------
-- Rig + whirlpool tuning (SPEC-M2 §7.2)
--------------------------------------------------------------------
-- Per tentacle: 7 blocky segments, 8 studs each, width tapering 6 -> 2,
-- total reach ~= 56 studs ~= the spec's ~50 (§7.2). The chain is Motor6D-
-- joined and TweenService-animated on joint Transform — pure code, no art.
local TENTACLE_SEGMENTS = 7 -- TUNE HERE AT PLAYTEST (§7.2)
local TENTACLE_SEGMENT_LENGTH = 8 -- TUNE HERE AT PLAYTEST (§7.2)
local TENTACLE_WIDTH_START = 6 -- TUNE HERE AT PLAYTEST (§7.2 taper)
local TENTACLE_WIDTH_END = 2 -- TUNE HERE AT PLAYTEST (§7.2 taper)
-- Root depth in HULL-LOCAL Y (the hull center rides ~0.5 above the water
-- plane, so the world root sits ~0.5 deeper). Deep enough that the folded
-- start pose is fully hidden below the surface.
local TENTACLE_ROOT_LOCAL_Y = -45 -- TUNE HERE AT PLAYTEST
-- Rise tween 3 s, grab snap 0.8 s, release/retreat tween 1.5 s (§7.2, TUNE).
local RISE_TIME = 3 -- TUNE HERE AT PLAYTEST
local GRAB_SNAP_TIME = 0.8 -- TUNE HERE AT PLAYTEST
local RELEASE_TIME = 1.5 -- TUNE HERE AT PLAYTEST
-- Destroyed-tentacle splash-launch (§7.3 step 2): a 0.3 s upward hop before
-- the sink, so each kill reads as a pop.
local LAUNCH_TIME = 0.3 -- TUNE HERE AT PLAYTEST
local LAUNCH_HEIGHT = 8 -- TUNE HERE AT PLAYTEST
local TENTACLE_SINK_DEPTH = 90 -- TUNE HERE AT PLAYTEST (clears the tallest pose)
-- The fold joint's bent start pose (90 deg lays the chain flat underwater,
-- pointing away from the hull — see buildTentacle for the joint algebra).
local TENTACLE_FOLD_DEG = 90 -- TUNE HERE AT PLAYTEST
-- Grab lunge (the snap bend toward the hull, §7.2): the tip joint folds
-- ~75 deg and the joint above it ~20 deg, dropping the tip across the
-- gunwale.
local LUNGE_TIP_DEG = 75 -- TUNE HERE AT PLAYTEST
local LUNGE_UPPER_DEG = 20 -- TUNE HERE AT PLAYTEST
-- Hull-local root offsets for the grab tentacles scaled to the 28×10 hull:
-- along = forward axis (half-length 14), across = beam (half-width 5 + grip margin).
local GRAB_SPACING_ALONG = 10 -- TUNE HERE AT PLAYTEST
local GRAB_SPACING_ACROSS = 8 -- TUNE HERE AT PLAYTEST
-- Whirlpool (§7.2): flat ring radius 60, server-tweened spin 120 deg/s.
local WHIRLPOOL_RADIUS = 60 -- TUNE HERE AT PLAYTEST (§7.2)
local WHIRLPOOL_SPIN_SECONDS = 3 -- TUNE HERE AT PLAYTEST (360 deg / 3 s = 120 deg/s)
local WHIRLPOOL_OFFSET = 90 -- TUNE HERE AT PLAYTEST (forms beside the boat)
local WHIRLPOOL_SURFACE_Y = 0.05 -- TUNE HERE AT PLAYTEST (just above the water plane)
local WHIRLPOOL_SPOKE_COUNT = 3 -- 120 deg symmetry matches the spin cycle
local WHIRLPOOL_SPOKE_LENGTH = 48 -- TUNE HERE AT PLAYTEST
local WHIRLPOOL_SPOKE_WIDTH = 3 -- TUNE HERE AT PLAYTEST
local WHIRLPOOL_DISC_ALPHA = 0.35 -- TUNE HERE AT PLAYTEST
local WHIRLPOOL_SPOKE_ALPHA = 0.5 -- TUNE HERE AT PLAYTEST
local DISSIPATE_TIME = 2 -- TUNE HERE AT PLAYTEST (fade-out at teardown)
-- StormIntensity attribute values broadcast to client atmosphere controllers.
local STORM_INTENSITY_CALM = 0
local STORM_INTENSITY_TELEGRAPH = 0.65
local STORM_INTENSITY_GRAB = 1.0
local STORM_INTENSITY_PULL = 0.85
local STORM_INTENSITY_EYE = 0.9
-- THE EYE (§7.3 step 6): 16x16x16 blocky head + 8x8x1 Neon eye; surfaces
-- over EYE_SURFACE_TIME, then stays surfaced for KRAKEN.eyeWindow; sinks
-- over 3 s (§7.3 step 8).
local EYE_HEAD_SIZE = 16 -- TUNE HERE AT PLAYTEST (§7.3 step 6)
local EYE_PUPIL_SIZE = 8 -- TUNE HERE AT PLAYTEST (§7.3 step 6)
local EYE_HIDDEN_Y = -26 -- TUNE HERE AT PLAYTEST (fully submerged start)
local EYE_SURFACE_Y = 4 -- TUNE HERE AT PLAYTEST (head half above water)
local EYE_SURFACE_TIME = 2 -- TUNE HERE AT PLAYTEST
local EYE_SINK_TIME = 3 -- TUNE HERE AT PLAYTEST (§7.3 step 8)
local EYE_SINK_DEPTH = 60 -- TUNE HERE AT PLAYTEST

--------------------------------------------------------------------
-- Director tuning (SPEC-M2 §4)
--------------------------------------------------------------------
-- 1 s tick; each manned band entry schedules the leg's single roll 6-10 s
-- out (§4.1 rule 1's approaching-threat window, applied to band entry).
local DIRECTOR_TICK = 1 -- TUNE HERE AT PLAYTEST
local BAND_ROLL_DELAY_MIN = 6 -- TUNE HERE AT PLAYTEST
local BAND_ROLL_DELAY_MAX = 10 -- TUNE HERE AT PLAYTEST
-- Per-crew cooldown after an event ends (§4.1 rule 3).
local KRAKEN_COOLDOWN = 300 -- TUNE HERE AT PLAYTEST (§4.1 rule 3)
-- Session pity (§4.3): 3 consecutive dry kraken-water legs -> the next band
-- leg rolls at 100%. Per-session server state; a rejoin resets it.
local PITY_DRY_LEGS = 3 -- TUNE HERE AT PLAYTEST (§4.3)
-- Roll postponements: the server cap / an unloaded profile / an unmanned
-- boat / the per-crew cooldown retry shortly; a live pirate ambush retries
-- slower (§4.1 rule 4 "vice versa" — one drama event at a time).
local ROLL_POSTPONE_SECONDS = 2 -- TUNE HERE AT PLAYTEST
local ROLL_POSTPONE_BUSY_SECONDS = 5 -- TUNE HERE AT PLAYTEST
-- A hostile skiff inside this radius postpones the kraken roll (T1
-- de-aggro 260 + margin, SPEC-M2 §5.3 — the skiff will break off or be
-- outrun; the roll is postponed, never silently dropped).
local HOSTILE_SUPPRESSION_RADIUS = 280 -- TUNE HERE AT PLAYTEST
-- Abandon grace: a seat hop Driver<->Gunner momentarily zeroes the seated
-- count; only after this continuous gap does the crew count as gone
-- (character death / disembark — cleanup mandate, ask §cleanup).
local ABANDON_GRACE = 3 -- TUNE HERE AT PLAYTEST
-- Leg-end anchorage & containment bounds from frozen WorldConfig.
local PONTOON_POSITION = WorldConfig.PONTOON_POSITION
local PONTOON_RADIUS = WorldConfig.PONTOON_RADIUS
local BOUNDS_XZ = WorldConfig.BOUNDS.xz
local BOUNDS_Z_MIN = WorldConfig.BOUNDS.zMin
local BOUNDS_Z_MAX = WorldConfig.BOUNDS.zMax
local BOUNDS_MARGIN = WorldConfig.BOUNDS.whirlpoolMargin
local BOUNDS_CLAMP_X = BOUNDS_XZ - BOUNDS_MARGIN
local BOUNDS_Z_CLAMP_MIN = BOUNDS_Z_MIN + BOUNDS_MARGIN
local BOUNDS_Z_CLAMP_MAX = BOUNDS_Z_MAX - BOUNDS_MARGIN

--------------------------------------------------------------------
-- Loot (SPEC-M2 §7.5 — CombatData carries NO kraken loot table, so the ask's
-- contract range and §7.5's published odds live here as named constants)
--------------------------------------------------------------------
local KRAKEN_LOOT_DOUBLOON_MIN = 80 -- TUNE HERE AT PLAYTEST (§7.5)
local KRAKEN_LOOT_DOUBLOON_MAX = 150 -- TUNE AT PLAYTEST (§7.5)
-- One ordered first-hit roll (§7.5's published table: pearl 45% -> shell
-- 35% -> petalRelic 18% -> krakenRelic 2%). M3 ACTIVATION (SPEC-M3 §7.1/
-- §7.4, closes SPEC-M2 Q6): the krakenRelic row was gated at weight 0 in
-- M2 (the 0.98..1.00 band yielded nothing); the flip 0 -> 0.02 is this
-- table's fourth row — the published odds are unchanged from §7.5's table.
-- The relic is PITY-TRACKED (published rate 2% ≤ 2% registry, §7.4): the
-- pityCounters["krakenRelic"] bookkeeping runs in the plunder handler below.
local KRAKEN_LOOT_ITEM_ROLLS = {
	{ itemId = "pearl", upTo = 0.45 }, -- TUNE HERE AT PLAYTEST
	{ itemId = "shell", upTo = 0.8 }, -- TUNE HERE AT PLAYTEST
	{ itemId = "petalRelic", upTo = 0.98 }, -- TUNE HERE AT PLAYTEST
	{ itemId = "krakenRelic", upTo = 1 }, -- TUNE HERE AT PLAYTEST (M3: weight 0 -> 0.02)
}
-- Pity engine (SPEC-M3 §7.4, identical rule to IslandService's dig tables):
-- ceiling/forcedAt are consumed VERBATIM from the frozen Shared
-- PITY_REGISTRY (ProfileData §7.4 — counter >= forcedAt forces the hit and
-- resets it, the guarantee lands no later than `ceiling` rolls); never
-- re-stated here. krakenRelic must be registry-tracked or sanitize would
-- drop its counter on every load (§2.4).
local PITY_REGISTRY = ProfileData.PITY_REGISTRY
-- The one pity-tracked item in the kraken table (T = KRAKEN_LOOT_ITEM_ROLLS).
local KRAKEN_PITY_ITEM = "krakenRelic"
if PITY_REGISTRY.tracked[KRAKEN_PITY_ITEM] ~= true then
	warn(
		"[KrakenService] "
			.. KRAKEN_PITY_ITEM
			.. " is not in ProfileData.PITY_REGISTRY.tracked — its pity counter would never persist (§2.4)"
	)
end
-- Crew-bound 120 s, NEVER public — after the bind window the chest despawns
-- instead of going public (§7.5: no theft between crews, ever).
local KRAKEN_LOOT_BIND_TIME = 120 -- TUNE HERE AT PLAYTEST (§7.5)
local KRAKEN_LOOT_PROMPT_DISTANCE = 10 -- TUNE HERE AT PLAYTEST (§5.5 range mirror)
-- Chest bob/prompt feel from frozen WorldConfig.
local KRAKEN_LOOT_BOB_SECONDS = WorldConfig.PLUNDER_BOB.seconds
local KRAKEN_LOOT_BOB_Y_MIN = WorldConfig.PLUNDER_BOB.yMin
local KRAKEN_LOOT_BOB_Y_MAX = WorldConfig.PLUNDER_BOB.yMax
local KRAKEN_LOOT_PROMPT_HOLD = WorldConfig.PLUNDER_BOB.promptHold
-- DoubloonDelta source for the kraken chest. NOT in SPEC-M3 §11.3's
-- canonical union (see CombatService's PLUNDER_SOURCE flag at
-- init.luau:154-158) — flagged to the coordinator like plunder.
local KRAKEN_LOOT_SOURCE = "krakenLoot"

--------------------------------------------------------------------
-- Announcement (SPEC-M2 §8)
--------------------------------------------------------------------
local BANNER_TEMPLATE = "The crew of %s bested the Kraken!"
local BANNER_FALLBACK = "A fearless crew bested the Kraken!" -- §8 step 3 nameless fallback

--------------------------------------------------------------------
-- Audio (AUDIO-PACK.md §1 monster trio + recorded alternates; the splash /
-- splinter ids are the SHARED COMBAT CONTRACT fallbacks)
--------------------------------------------------------------------
local SOUND_KRAKEN_RUMBLE = "rbxassetid://9113980680" -- mon_kraken_rumble
local SOUND_KRAKEN_ROAR = "rbxassetid://9113987603" -- rumble-row alternate (§13.1 eye roar)
local SOUND_KRAKEN_DEFEAT_STING = "rbxassetid://1836473422" -- mon_kraken_defeat_sting
local SOUND_TENTACLE_GRAB = "rbxassetid://9119990321" -- mon_tentacle_grab row's short alternate
local SOUND_SPLASH = "rbxassetid://9125703162" -- combat_splash_impact (contract fallback)
local SOUND_WOOD_SPLINTER = "rbxassetid://9126239755" -- combat_wood_splinter (contract fallback)

type CueParams = {
	rollOffMode: Enum.RollOffMode,
	minDistance: number,
	maxDistance: number,
	volume: number,
	pitchJitter: number,
}

-- Per-cue 3D rolloff (AUDIO-PACK §2.3) + one-shot pitch jitter (§2.2).
local SLIME_PARAMS: CueParams = {
	rollOffMode = Enum.RollOffMode.InverseTapered,
	minDistance = 40,
	maxDistance = 400,
	volume = 0.9,
	pitchJitter = 0.08,
}
local SPLASH_PARAMS: CueParams = {
	rollOffMode = Enum.RollOffMode.Inverse,
	minDistance = 25,
	maxDistance = 300,
	volume = 1,
	pitchJitter = 0.08,
}
local SPLINTER_PARAMS: CueParams = {
	rollOffMode = Enum.RollOffMode.InverseTapered,
	minDistance = 25,
	maxDistance = 350,
	volume = 1,
	pitchJitter = 0.08,
}
local ROAR_PARAMS: CueParams = {
	rollOffMode = Enum.RollOffMode.Linear,
	minDistance = 100,
	maxDistance = 1200,
	volume = 0.9,
	pitchJitter = 0.05,
}

--------------------------------------------------------------------
-- Palette (greybox, blocky — art pass is M6, SPEC-M2 §1.2)
--------------------------------------------------------------------
local TENTACLE_COLOR = Color3.fromRGB(56, 78, 70) -- deep sea-green
local EYE_HEAD_COLOR = Color3.fromRGB(40, 52, 48)
local EYE_PUPIL_COLOR = Color3.fromRGB(255, 196, 84) -- amber Neon
local WHIRLPOOL_COLOR = Color3.fromRGB(28, 44, 52)
local WHIRLPOOL_SPOKE_COLOR = Color3.fromRGB(16, 28, 34)
local CHEST_COLOR = Color3.fromRGB(170, 130, 60)

--------------------------------------------------------------------
-- Remotes (created ONLY by main.server.lua — CONTRACT §4; bounded waits,
-- warn-and-degrade: the kraken state machine needs none of them)
--------------------------------------------------------------------

local REMOTE_WAIT_TIMEOUT = 30
local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local krakenBannerRemote = remotesFolder:WaitForChild("KrakenBanner", REMOTE_WAIT_TIMEOUT)
local krakenStateRemote = remotesFolder:WaitForChild("KrakenState", REMOTE_WAIT_TIMEOUT)
local cannonHitRemote = remotesFolder:WaitForChild("CannonHit", REMOTE_WAIT_TIMEOUT)
local encounterAlertRemote = remotesFolder:WaitForChild("EncounterAlert", REMOTE_WAIT_TIMEOUT)
local doubloonDeltaRemote = remotesFolder:WaitForChild("DoubloonDelta", REMOTE_WAIT_TIMEOUT)

if krakenBannerRemote == nil then
	warn(
		"[KrakenService] KrakenBanner missing after "
			.. REMOTE_WAIT_TIMEOUT
			.. "s — the defeat announcement is disabled (is main.server.lua creating the M2 remote list?)"
	)
end
if krakenStateRemote == nil then
	warn("[KrakenService] KrakenState missing — client boss HUD/storm sync is disabled")
end
if cannonHitRemote == nil then
	warn(
		"[KrakenService] CannonHit missing — grab/center-impact cues are disabled (is main.server.lua creating the M2 remote list?)"
	)
end
if encounterAlertRemote == nil then
	warn(
		"[KrakenService] EncounterAlert missing — kraken crew alerts are disabled (is main.server.lua creating the M2 remote list?)"
	)
end

local krakenBanner = krakenBannerRemote :: RemoteEvent?
local krakenState = krakenStateRemote :: RemoteEvent?
local cannonHit = cannonHitRemote :: RemoteEvent?
local encounterAlert = encounterAlertRemote :: RemoteEvent?
local doubloonDelta = doubloonDeltaRemote :: RemoteEvent? -- M1 remote; warn only if absent

if doubloonDelta == nil then
	warn("[KrakenService] DoubloonDelta missing — loot grants still persist, but no client chime fires")
end

-- The catalog cast mirrors CombatService: TREASURE_CATALOG is string-keyed
-- at runtime but sealed in types, so cast once for strict indexing.
local TREASURE_CATALOG = ProfileData.TREASURE_CATALOG :: { [string]: ProfileData.TreasureDef }
for _, roll in KRAKEN_LOOT_ITEM_ROLLS do
	if TREASURE_CATALOG[roll.itemId] == nil then
		warn("[KrakenService] loot itemId " .. roll.itemId .. " is not in ProfileData.TREASURE_CATALOG")
	end
end

-- profile.pityCounters is schema v2 (SPEC-M3 §2.2; migrate backfills it on
-- every load, §2.3). Tolerated defensively so a pre-v2 in-memory profile
-- never throws: pity just does not persist until migrate runs (fail-silent,
-- §5.1). Mirror of IslandService's getPityCounters (init.luau:701-709);
-- sanitize keeps only registry keys (§2.4).
local function getPityCounters(profile: ProfileData.Profile): { [string]: number }
	local prof = profile :: any
	local counters = prof.pityCounters
	if type(counters) ~= "table" then
		counters = {}
		prof.pityCounters = counters
	end
	return counters :: { [string]: number }
end

--------------------------------------------------------------------
-- Types + state
--------------------------------------------------------------------

-- Telemetry phase names (Types.luau KrakenPhase, amended per SPEC-M2 §15.3).
type TelemetryPhase = "grab" | "pull" | "eye"
type EventPhase = "telegraph" | TelemetryPhase

type Tentacle = {
	model: Model,
	segments: { BasePart },
	joints: { Motor6D }, -- joints[i] connects segments[i] -> segments[i+1]
	tip: BasePart,
	weld: WeldConstraint?,
	riseTween: Tween?,
	lungeTweens: { Tween }?,
	rootLocalCF: CFrame, -- hull-local root pose (tracks the hull every frame)
	grabbed: boolean,
	released: boolean,
	lastHp: number, -- max hp / last polled hp, for the damage valve
}

type KrakenEvent = {
	boat: Model,
	hull: BasePart,
	ownerUserId: number,
	phase: EventPhase,
	phaseStartedAt: number,
	phaseEnded: boolean, -- one KrakenPhaseEnd per phase, every exit path
	whirlpoolModel: Model,
	whirlpoolParts: { BasePart },
	whirlpoolCenter: Vector3,
	whirlpoolSpin: { Tween },
	rumble: Sound,
	pullAttachment: Attachment,
	pullForce: VectorForce,
	grabTentacles: { Tentacle },
	spareTentacle: Tentacle?,
	lastTentacleDamageAt: number, -- GRAB safety-valve clock (§7.3 step 3)
	pullDeadline: number, -- THE PULL cap (§7.3 step 4)
	eyeModel: Model?,
	eyeHead: BasePart?,
	eyeDeadline: number?, -- window expiry (KRAKEN.eyeWindow after surfacing)
	centerDamageDone: boolean, -- one whirlpool-center impact per pull
	pinSet: boolean,
	abandonSince: number?,
	finished: boolean,
}

type KrakenLeg = {
	inLeg: boolean,
	lastWaters: CombatData.WatersId,
	rollAt: number?, -- pending band roll (os.clock()), nil when none
	rolled: boolean, -- this leg's band roll already fired (hit or miss)
	bandTouched: boolean, -- the leg entered the band (pity unit, §4.3)
	krakenFired: boolean, -- an event started during this leg
}

-- Server cap (§7.2): the single live event, or nil.
local activeEvent: KrakenEvent? = nil

-- Per-boat leg state, keyed by the boat MODEL like CombatService's
-- legsByBoat (init.luau:860); cleared when the "PlayerBoat" tag goes away.
local legsByBoat: { [Model]: KrakenLeg } = {}
-- Per-crew session state.
local dryBandLegs: { [number]: number } = {}
local krakenCooldownUntil: { [number]: number } = {}
-- Live loot chests (bounded: BindToClose destroys any survivors).
local activeChests: { [BasePart]: true } = {}

local rng = Random.new()
local tentacleCounter = 0

-- The §7.3 step 8 defeat sting: SoundService-parented = 2D for every client
-- (AUDIO-PACK TODO-9 "2D on all clients, timed under the banner").
local defeatSting = Instance.new("Sound")
defeatSting.Name = "KrakenDefeatSting"
defeatSting.SoundId = SOUND_KRAKEN_DEFEAT_STING
defeatSting.Volume = 1
defeatSting.Parent = SoundService

-- Storm intensity sync (client atmosphere controllers read the attribute + KrakenState remote).
local function broadcastKrakenState(
	active: boolean,
	phase: "telegraph" | "grab" | "pull" | "eye" | "released" | "defeated",
	center: Vector3?,
	radius: number?,
	duration: number?,
	stormIntensity: number
): ()
	workspace:SetAttribute(STORM_INTENSITY_ATTRIBUTE, stormIntensity)
	local remote = krakenState
	if remote ~= nil then
		remote:FireAllClients({
			active = active,
			phase = phase,
			center = center,
			radius = radius,
			startsAt = workspace:GetServerTimeNow(),
			duration = duration,
			stormIntensity = stormIntensity,
		})
	end
end

workspace:SetAttribute(STORM_INTENSITY_ATTRIBUTE, STORM_INTENSITY_CALM)

--------------------------------------------------------------------
-- Small helpers (mirrors of CombatService's)
--------------------------------------------------------------------

local function playCue(position: Vector3, soundId: string, params: CueParams): ()
	-- One-shot 3D cue: invisible temp holder part at the position, bounded
	-- lifetime via Debris (longest one-shot here is the 6.21 s roar).
	local holder = Instance.new("Part")
	holder.Name = "KrakenCue"
	holder.Size = Vector3.one
	holder.CFrame = CFrame.new(position)
	holder.Transparency = 1
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	local sound = Instance.new("Sound")
	sound.SoundId = soundId
	sound.Volume = params.volume
	sound.RollOffMode = params.rollOffMode
	sound.RollOffMinDistance = params.minDistance
	sound.RollOffMaxDistance = params.maxDistance
	local jitter = params.pitchJitter
	sound.PlaybackSpeed = if jitter > 0 then rng:NextNumber(1 - jitter, 1 + jitter) else 1
	sound.Parent = holder
	holder.Parent = workspace
	sound:Play()
	Debris:AddItem(holder, 10)
end

local SEAT_NAMES = { "DriverSeat", "GunnerSeat" }

-- Crew aboard (§4.1 rule 5: encounters only target MANNED boats).
local function seatedCount(boat: Model): number
	local count = 0
	for _, seatName in SEAT_NAMES do
		local seat = boat:FindFirstChild(seatName)
		if seat ~= nil and seat:IsA("VehicleSeat") and seat.Occupant ~= nil then
			count += 1
		end
	end
	return count
end

-- boatTier from the live profile (pre-carried CONTRACT §1 field, >= 1) —
-- mirror of CombatService startEncounter's boatTier read
-- (CombatService/init.luau startEncounter).
local function boatTierFor(userId: number): number
	local owner = Players:GetPlayerByUserId(userId)
	local profile = if owner ~= nil then ProfileService.getProfile(owner) else nil
	if profile ~= nil and type(profile.upgrades.boatTier) == "number" and profile.upgrades.boatTier >= 1 then
		return profile.upgrades.boatTier
	end
	return 1
end

-- §4.1 rule 4 "vice versa": a live pirate ambush inside the suppression
-- radius postpones the kraken roll (never drops it — the skiff breaks off
-- or is outrun, then the roll proceeds).
local function hostileNear(boat: Model): boolean
	local pivot = boat:GetPivot()
	for _, hostile in CollectionService:GetTagged("HostileBoat") do
		if hostile:IsA("Model") then
			if (hostile:GetPivot().Position - pivot.Position).Magnitude <= HOSTILE_SUPPRESSION_RADIUS then
				return true
			end
		end
	end
	return false
end

-- Static server strings only (nothing user-derived — no TextService pass is
-- required here, mirroring CombatService startEncounter's comment).
local function alertCrew(event: KrakenEvent, message: string): ()
	local alert = encounterAlert
	if alert == nil then
		return
	end
	local owner = Players:GetPlayerByUserId(event.ownerUserId)
	if owner ~= nil then
		alert:FireClient(owner, "kraken", message)
	end
	local gunnerSeat = event.boat:FindFirstChild("GunnerSeat")
	if gunnerSeat ~= nil and gunnerSeat:IsA("VehicleSeat") and gunnerSeat.Occupant ~= nil then
		local gunner = Players:GetPlayerFromCharacter(gunnerSeat.Occupant.Parent)
		if gunner ~= nil and gunner.UserId ~= event.ownerUserId then
			alert:FireClient(gunner, "kraken", message)
		end
	end
end

-- The target crew for the crew-bound chest (§7.5): the boat owner plus any
-- crewmate currently seated aboard the target boat. Nobody else — the chest
-- is never public.
local function isTargetCrew(player: Player, ownerUserId: number, boat: Model): boolean
	if player.UserId == ownerUserId then
		return true
	end
	for _, seatName in SEAT_NAMES do
		local seat = boat:FindFirstChild(seatName)
		if seat ~= nil and seat:IsA("VehicleSeat") and seat.Occupant ~= nil then
			local occupant = Players:GetPlayerFromCharacter(seat.Occupant.Parent)
			if occupant ~= nil and occupant.UserId == player.UserId then
				return true
			end
		end
	end
	return false
end

-- Server authority for the pinned fight (mirror of the skiff's
-- SetNetworkOwner(nil), CombatService init.luau buildSkiff): the whole
-- assembly (hull + welded tentacles) simulates server-side, so the pin
-- cannot be nullified client-side (PROTOCOL §5.1). THE PULL hands the
-- assembly back to the driver — §7.3 step 4's escape needs the seated
-- driver's Throttle to replicate (pull accel 6 < thrust 11, §7.4); the
-- drag itself is a server-written constraint property, so it still drives
-- the client-simulated assembly. pcalled — the API errors on anchored parts.
local function claimServerOwnership(hull: BasePart): ()
	pcall(function()
		hull:SetNetworkOwner(nil)
	end)
end

-- Give the boat back to its driver when the kraken stops controlling it
-- (mirrors BoatService setupOwnership's grant, init.luau:453-455).
local function restoreDriverOwnership(event: KrakenEvent): ()
	local seat = event.boat:FindFirstChild("DriverSeat")
	if seat == nil or not seat:IsA("VehicleSeat") or seat.Occupant == nil then
		return
	end
	local player = Players:GetPlayerFromCharacter(seat.Occupant.Parent)
	if player == nil then
		return
	end
	pcall(function()
		event.hull:SetNetworkOwner(player)
	end)
end

--------------------------------------------------------------------
-- Tentacle rig (SPEC-M2 §7.2: 7 blocky Motor6D segments, TweenService on
-- joint Transform, tip welds to the hull while grabbing).
--
-- Joint algebra: joint i connects segments[i] (Part0) to segments[i+1]
-- (Part1); the solver places Part1 at Part0 * C0 * Transform * C1^-1 with
-- C0 = +4 up Part0 and C1 = -4 along Part1, so identity Transform stacks
-- each next segment 8 studs UP and the chain stands vertical from the root.
-- The FOLDED start pose bends joint 1 by TENTACLE_FOLD_DEG about local Z,
-- which points the child chain along Part0's -X; segment 1 is yawed so its
-- local -X faces AWAY from the hull, laying the start pose flat underwater
-- and out of the boat's way. The rise tweens joint 1 back to identity (the
-- drawbridge sweep out of the water); the lunge bends the top two joints
-- toward the hull (local +X faces the hull) so the tip lands across the
-- gunwale, then the WeldConstraint pins tip -> hull.
--------------------------------------------------------------------

local JOINT_C0 = CFrame.new(0, TENTACLE_SEGMENT_LENGTH / 2, 0)
local JOINT_C1 = CFrame.new(0, -TENTACLE_SEGMENT_LENGTH / 2, 0)
local FOLD_JOINT_CF = CFrame.Angles(0, 0, math.rad(TENTACLE_FOLD_DEG))

-- Hull-local root pose for one grab slot: forward = local X, beam = local Z.
local function rootCFruFor(offset: Vector3): CFrame
	local flat = Vector3.new(offset.X, 0, offset.Z)
	local yaw = if flat.Magnitude < 1e-3 then 0 else math.atan2(flat.Z, -flat.X)
	return CFrame.new(offset.X, TENTACLE_ROOT_LOCAL_Y, offset.Z) * CFrame.Angles(0, yaw, 0)
end

local function buildTentacle(rootLocalCF: CFrame, hp: number): Tentacle
	tentacleCounter += 1
	local model = Instance.new("Model")
	model.Name = "KrakenTentacle_" .. tentacleCounter

	local segments: { BasePart } = {}
	local joints: { Motor6D } = {}
	for index = 1, TENTACLE_SEGMENTS do
		local taper = (index - 1) / (TENTACLE_SEGMENTS - 1)
		local width = TENTACLE_WIDTH_START + (TENTACLE_WIDTH_END - TENTACLE_WIDTH_START) * taper
		local segment = Instance.new("Part")
		segment.Name = "Segment" .. index
		segment.Shape = Enum.PartType.Cylinder
		segment.Size = Vector3.new(TENTACLE_SEGMENT_LENGTH + 0.8, width, width)
		segment.Color = TENTACLE_COLOR:Lerp(Color3.fromRGB(38, 56, 54), taper * 0.5)
		segment.Material = Enum.Material.Slate
		segment.TopSurface = Enum.SurfaceType.Smooth
		segment.BottomSurface = Enum.SurfaceType.Smooth
		-- Anchored while rising (the joint solver animates anchored chains);
		-- unanchored at the grab weld so the rig joins the hull's assembly.
		segment.Anchored = true
		segment.CanCollide = false -- the pin is the weld + thrust scale, not collision
		segment.CanQuery = true -- targetable by the projectile Spherecast sweep
		segment.CanTouch = false
		segment.Massless = true -- assembly mass / buoyancy tuning untouched
		segment.Parent = model
		segments[index] = segment

		-- Glowing bioluminescent sucker/weakpoint node along the inner face
		if index >= 2 and index <= TENTACLE_SEGMENTS - 1 then
			local node = Instance.new("Part")
			node.Name = "WeakpointNode" .. index
			node.Shape = Enum.PartType.Ball
			local nodeSize = math.max(width * 0.42, 0.9)
			node.Size = Vector3.new(nodeSize, nodeSize, nodeSize)
			node.Color = Color3.fromRGB(80, 230, 195)
			node.Material = Enum.Material.Neon
			node.Anchored = false
			node.CanCollide = false
			node.CanQuery = true
			node.CanTouch = false
			node.Massless = true
			node.CFrame = segment.CFrame * CFrame.new(width * 0.42, 0, 0)
			node.Parent = model
			local nodeWeld = Instance.new("WeldConstraint")
			nodeWeld.Part0 = segment
			nodeWeld.Part1 = node
			nodeWeld.Parent = node

			TweenService:Create(
				node,
				TweenInfo.new(1.1, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
				{ Transparency = 0.35 }
			):Play()
		end
	end

	-- Place the chain exactly where the joints will hold it (no first-frame
	-- snap): segment 1 upright at the root, segments 2..N folded flat and
	-- stacked outward underwater.
	segments[1].CFrame = rootLocalCF
	local foldedCF = rootLocalCF * JOINT_C0 * FOLD_JOINT_CF * JOINT_C1:Inverse()
	segments[2].CFrame = foldedCF
	for index = 3, TENTACLE_SEGMENTS do
		foldedCF = foldedCF * JOINT_C0 * JOINT_C1:Inverse() -- identity joints: +8 along the chain
		segments[index].CFrame = foldedCF
	end

	for index = 2, TENTACLE_SEGMENTS do
		local joint = Instance.new("Motor6D")
		joint.Name = "Joint" .. index
		joint.Part0 = segments[index - 1]
		joint.Part1 = segments[index]
		joint.C0 = JOINT_C0
		joint.C1 = JOINT_C1
		if index == 2 then
			joint.Transform = FOLD_JOINT_CF -- the folded start pose; rises to identity
		end
		joint.Parent = segments[index]
		joints[index - 1] = joint
	end

	-- SHARED COMBAT CONTRACT damageable surface: tagged model + hp attribute;
	-- CombatService's projectile sweep damages it via SetAttribute("hp").
	CollectionService:AddTag(model, "CombatTarget")
	model:SetAttribute("hp", hp)
	model.PrimaryPart = segments[TENTACLE_SEGMENTS]
	model.Parent = workspace

	return {
		model = model,
		segments = segments,
		joints = joints,
		tip = segments[TENTACLE_SEGMENTS],
		weld = nil,
		riseTween = nil,
		lungeTweens = nil,
		rootLocalCF = rootLocalCF,
		grabbed = false,
		released = false,
		lastHp = hp,
	}
end

-- Keep an un-grabbed rig glued to its hull-local root while it rises (the
-- boat drifts during TELEGRAPH->GRAB and is dragged during THE PULL, so the
-- rig must chase the hull until the weld lands).
local function trackTentacle(tentacle: Tentacle, hull: BasePart): ()
	if tentacle.grabbed or tentacle.released then
		return
	end
	tentacle.segments[1].CFrame = hull.CFrame * tentacle.rootLocalCF
end

local function riseTentacle(tentacle: Tentacle): ()
	-- §7.2 rise tween (3 s): joint 1 uncoils, sweeping the chain up through
	-- the surface. One tween, bounded by the model's lifetime.
	local tween = TweenService:Create(
		tentacle.joints[1],
		TweenInfo.new(RISE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Transform = CFrame.identity }
	)
	tentacle.riseTween = tween
	tween:Play()
	playCue(tentacle.segments[1].Position, SOUND_TENTACLE_GRAB, SLIME_PARAMS)
end

local function lungeAndGrab(tentacle: Tentacle, hull: BasePart, onGrabbed: (() -> ())?): ()
	if tentacle.released then
		return
	end
	-- §7.2 grab snap (0.8 s): the top two joints fold the tip toward the
	-- hull across the gunwale. Back/Out easing gives the motion a snap.
	local lungeTweens = {
		-- joints[i] connects segments[i] -> segments[i+1]; with 7 segments
		-- the array holds 6 joints, the tip joint being joints[6].
		TweenService:Create(
			tentacle.joints[TENTACLE_SEGMENTS - 2], -- upper bend (seg5 -> seg6)
			TweenInfo.new(GRAB_SNAP_TIME, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Transform = CFrame.Angles(0, 0, math.rad(-LUNGE_UPPER_DEG)) }
		),
		TweenService:Create(
			tentacle.joints[TENTACLE_SEGMENTS - 1], -- tip joint (seg6 -> seg7)
			TweenInfo.new(GRAB_SNAP_TIME, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Transform = CFrame.Angles(0, 0, math.rad(-LUNGE_TIP_DEG)) }
		),
	}
	tentacle.lungeTweens = lungeTweens
	for _, tween in lungeTweens do
		tween:Play()
	end

	task.delay(GRAB_SNAP_TIME, function()
		if tentacle.released or tentacle.grabbed or hull.Parent == nil then
			return
		end
		tentacle.grabbed = true
		-- Unanchor FIRST (a weld to an anchored rig would freeze the hull),
		-- then pin the tip to the hull (§7.2 tip weld). Both run in the same
		-- server frame, so the rig never falls free.
		for _, segment in tentacle.segments do
			segment.Anchored = false
		end
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = hull
		weld.Part1 = tentacle.tip
		weld.Parent = tentacle.tip
		tentacle.weld = weld
		-- AUDIO-PACK TODO-9: each pin re-fires the grab cue (short alternate,
		-- pitch-varied) + the hull-strike splinter; CannonHit kind "tentacle"
		-- hands clients the impact moment (damage 0 — grabbing deals no hull
		-- damage in M2, §7.4).
		playCue(tentacle.tip.Position, SOUND_TENTACLE_GRAB, SLIME_PARAMS)
		playCue(tentacle.tip.Position, SOUND_WOOD_SPLINTER, SPLINTER_PARAMS)
		local hit = cannonHit
		if hit ~= nil then
			hit:FireAllClients(tentacle.tip.Position, 0, "tentacle")
		end
		if onGrabbed ~= nil then
			onGrabbed()
		end
	end)
end

local function sinkTentacleRig(tentacle: Tentacle, immediate: boolean): ()
	if immediate then
		tentacle.model:Destroy()
		return
	end
	-- §7.2 release tween (1.5 s): the frozen pose sinks clear of the surface,
	-- then the model dies and every tween with it (bounded lifetimes).
	for _, segment in tentacle.segments do
		TweenService:Create(
			segment,
			TweenInfo.new(RELEASE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ CFrame = segment.CFrame - Vector3.new(0, TENTACLE_SINK_DEPTH, 0) }
		):Play()
	end
	task.delay(RELEASE_TIME + 0.5, function()
		tentacle.model:Destroy()
	end)
end

-- A tentacle leaves the fight: untargetable (tag + hp cleared), unwelded,
-- frozen at its current pose, then sunk (splash-launch first when the crew
-- destroyed it — §7.3 step 2). `immediate` is the shutdown path: destroy.
local function releaseTentacle(tentacle: Tentacle, launch: boolean, immediate: boolean): ()
	if tentacle.released then
		return
	end
	tentacle.released = true
	local riseTween = tentacle.riseTween
	if riseTween ~= nil then
		riseTween:Cancel()
	end
	local lungeTweens = tentacle.lungeTweens
	if lungeTweens ~= nil then
		for _, tween in lungeTweens do
			tween:Cancel()
		end
	end
	CollectionService:RemoveTag(tentacle.model, "CombatTarget")
	tentacle.model:SetAttribute("hp", nil)
	local weld = tentacle.weld
	if weld ~= nil then
		weld:Destroy()
		tentacle.weld = nil
	end
	if immediate then
		tentacle.model:Destroy()
		return
	end
	for _, segment in tentacle.segments do
		segment.Anchored = true -- freeze the pose; the sink tween owns it now
	end
	playCue(tentacle.tip.Position, SOUND_SPLASH, SPLASH_PARAMS)
	if launch then
		for _, segment in tentacle.segments do
			TweenService:Create(
				segment,
				TweenInfo.new(LAUNCH_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ CFrame = segment.CFrame + Vector3.new(0, LAUNCH_HEIGHT, 0) }
			):Play()
		end
	end
	task.delay(if launch then LAUNCH_TIME else 0, function()
		sinkTentacleRig(tentacle, false)
	end)
end

--------------------------------------------------------------------
-- Whirlpool (§7.2): anchored flat disc + 3 spokes at the surface, faded in
-- during TELEGRAPH, orbit-tweened around the center at 120 deg/s (a full
-- 360 deg per repeating cycle, so the loop is seamless), dissipated at
-- teardown. CanQuery false — never a projectile target.
--------------------------------------------------------------------

local function buildWhirlpool(center: Vector3, formTime: number): (Model, { BasePart }, { Tween })
	local model = Instance.new("Model")
	model.Name = "KrakenWhirlpool"
	local parts: { BasePart } = {}
	local spinTweens: { Tween } = {}

	local function register(part: BasePart, startTransparency: number, targetTransparency: number): ()
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Transparency = startTransparency
		part.Parent = model
		table.insert(parts, part)
		-- Formation fade (TELEGRAPH): transparency tween, bounded by teardown.
		TweenService:Create(
			part,
			TweenInfo.new(formTime, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
			{ Transparency = targetTransparency }
		):Play()
		-- Spin (§7.2 120 deg/s): orbit tween around the CENTER (not the
		-- part's own pivot), one full revolution per repeating cycle.
		local offsetCF = CFrame.new(center):Inverse() * part.CFrame
		local targetCF = CFrame.new(center) * CFrame.Angles(0, math.rad(360), 0) * offsetCF
		local spin = TweenService:Create(
			part,
			TweenInfo.new(WHIRLPOOL_SPIN_SECONDS, Enum.EasingStyle.Linear, Enum.EasingDirection.In, -1),
			{ CFrame = targetCF }
		)
		spin:Play()
		table.insert(spinTweens, spin)
	end

	local disc = Instance.new("Part")
	disc.Name = "Disc"
	disc.Shape = Enum.PartType.Cylinder
	disc.Size = Vector3.new(0.4, WHIRLPOOL_RADIUS * 2, WHIRLPOOL_RADIUS * 2)
	disc.Color = WHIRLPOOL_COLOR
	disc.Material = Enum.Material.SmoothPlastic
	disc.CFrame = CFrame.new(center + Vector3.new(0, WHIRLPOOL_SURFACE_Y, 0)) * CFrame.Angles(0, 0, math.rad(90))
	register(disc, 1, WHIRLPOOL_DISC_ALPHA)

	for index = 0, WHIRLPOOL_SPOKE_COUNT - 1 do
		local spoke = Instance.new("Part")
		spoke.Name = "Spoke" .. index
		spoke.Size = Vector3.new(WHIRLPOOL_SPOKE_WIDTH, 0.4, WHIRLPOOL_SPOKE_LENGTH)
		spoke.Color = WHIRLPOOL_SPOKE_COLOR
		spoke.Material = Enum.Material.SmoothPlastic
		spoke.CFrame = CFrame.new(center + Vector3.new(0, WHIRLPOOL_SURFACE_Y + 0.05, 0))
			* CFrame.Angles(0, math.rad(index * (360 / WHIRLPOOL_SPOKE_COUNT)), 0)
			* CFrame.new(0, 0, -(WHIRLPOOL_SPOKE_LENGTH / 2 + 4))
		register(spoke, 1, WHIRLPOOL_SPOKE_ALPHA)
	end

	model.Parent = workspace
	return model, parts, spinTweens
end

local function dissipateWhirlpool(event: KrakenEvent, immediate: boolean): ()
	for _, tween in event.whirlpoolSpin do
		tween:Cancel()
	end
	event.rumble:Stop() -- §13.1: the rumble's lifetime is the formation+grab
	if immediate then
		event.whirlpoolModel:Destroy()
		return
	end
	for _, part in event.whirlpoolParts do
		TweenService:Create(
			part,
			TweenInfo.new(DISSIPATE_TIME, Enum.EasingStyle.Sine, Enum.EasingDirection.In),
			{ Transparency = 1 }
		):Play()
	end
	task.delay(DISSIPATE_TIME, function()
		event.whirlpoolModel:Destroy()
	end)
end

--------------------------------------------------------------------
-- The Eye (§7.3 step 6): 16x16x16 blocky head + 8x8x1 Neon eye welded to
-- its front face, surfacing at the whirlpool center facing the boat. A
-- "CombatTarget" (hp = KRAKEN.eyeHp) for the burst window.
--------------------------------------------------------------------

local function spawnSlapTelegraphRing(position: Vector3, radius: number, color: Color3, duration: number): ()
	local ring = Instance.new("Part")
	ring.Name = "KrakenTelegraphRing"
	ring.Shape = Enum.PartType.Cylinder
	ring.Size = Vector3.new(0.35, 4, 4)
	ring.Color = color
	ring.Material = Enum.Material.Neon
	ring.Transparency = 0.35
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.CFrame = CFrame.new(position.X, WorldConfig.WATER_Y + 0.18, position.Z) * CFrame.Angles(0, 0, math.rad(90))
	ring.Parent = workspace
	TweenService:Create(
		ring,
		TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = Vector3.new(0.35, radius * 2, radius * 2), Transparency = 1 }
	):Play()
	Debris:AddItem(ring, duration + 0.1)
end

local function buildEye(center: Vector3, faceAt: Vector3, hp: number): (Model, BasePart, Tween)
	local model = Instance.new("Model")
	model.Name = "KrakenEye"

	local head = Instance.new("Part")
	head.Name = "Head"
	head.Shape = Enum.PartType.Ball
	head.Size = Vector3.new(EYE_HEAD_SIZE * 1.15, EYE_HEAD_SIZE * 1.1, EYE_HEAD_SIZE * 1.05)
	head.Color = EYE_HEAD_COLOR
	head.Material = Enum.Material.Slate
	head.TopSurface = Enum.SurfaceType.Smooth
	head.BottomSurface = Enum.SurfaceType.Smooth
	head.Anchored = true
	head.CanCollide = false
	head.CanQuery = true
	head.CanTouch = false

	local flatFace = Vector3.new(faceAt.X, center.Y, faceAt.Z)
	local hiddenCF =
		CFrame.lookAt(Vector3.new(center.X, EYE_HIDDEN_Y, center.Z), Vector3.new(flatFace.X, EYE_HIDDEN_Y, flatFace.Z))
	head.CFrame = hiddenCF
	head.Parent = model

	local function weldEyePart(
		name: string,
		shape: Enum.PartType,
		size: Vector3,
		cf: CFrame,
		color: Color3,
		mat: Enum.Material
	): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Shape = shape
		p.Size = size
		p.Color = color
		p.Material = mat
		p.CanCollide = false
		p.CanQuery = true
		p.CanTouch = false
		p.Massless = true
		p.CFrame = cf
		p.Parent = model
		local w = Instance.new("WeldConstraint")
		w.Part0 = head
		w.Part1 = p
		w.Parent = p
		return p
	end

	-- Outer brow ridges / cephalopod hood
	weldEyePart(
		"BrowRidge",
		Enum.PartType.Block,
		Vector3.new(EYE_HEAD_SIZE * 0.9, 3.2, 5.2),
		hiddenCF * CFrame.new(0, EYE_HEAD_SIZE * 0.36, -EYE_HEAD_SIZE * 0.32) * CFrame.Angles(0.35, 0, 0),
		Color3.fromRGB(28, 38, 36),
		Enum.Material.Slate
	)
	-- Outer crimson-amber iris ring
	local iris = weldEyePart(
		"Iris",
		Enum.PartType.Cylinder,
		Vector3.new(1.2, EYE_PUPIL_SIZE * 1.45, EYE_PUPIL_SIZE * 1.45),
		hiddenCF * CFrame.new(0, 0, -(EYE_HEAD_SIZE * 0.48)) * CFrame.Angles(0, math.rad(90), 0),
		Color3.fromRGB(220, 90, 42),
		Enum.Material.Neon
	)
	-- Slit amber weakpoint pupil
	local pupil = weldEyePart(
		"Pupil",
		Enum.PartType.Block,
		Vector3.new(EYE_PUPIL_SIZE * 0.35, EYE_PUPIL_SIZE * 0.95, 1.4),
		hiddenCF * CFrame.new(0, 0, -(EYE_HEAD_SIZE * 0.52)),
		EYE_PUPIL_COLOR,
		Enum.Material.Neon
	)

	-- Weakpoint glow pulse on iris + PointLight
	local eyeLight = Instance.new("PointLight")
	eyeLight.Color = EYE_PUPIL_COLOR
	eyeLight.Brightness = 3.5
	eyeLight.Range = 45
	eyeLight.Parent = pupil

	TweenService:Create(
		iris,
		TweenInfo.new(0.85, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Transparency = 0.25 }
	):Play()
	TweenService:Create(
		eyeLight,
		TweenInfo.new(0.85, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Brightness = 1.6 }
	):Play()

	-- SHARED COMBAT CONTRACT damageable surface.
	CollectionService:AddTag(model, "CombatTarget")
	model:SetAttribute("hp", hp)
	model.PrimaryPart = head
	model.Parent = workspace

	-- Surface tween (§7.3 step 6): rises to the surface over EYE_SURFACE_TIME.
	local surfaceCF = hiddenCF + Vector3.new(0, EYE_SURFACE_Y - EYE_HIDDEN_Y, 0)
	local tween = TweenService:Create(
		head,
		TweenInfo.new(EYE_SURFACE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ CFrame = surfaceCF }
	)
	tween:Play()

	return model, head, tween
end

local function sinkEye(event: KrakenEvent, immediate: boolean): ()
	local eyeModel = event.eyeModel
	local eyeHead = event.eyeHead
	if eyeModel == nil or eyeHead == nil then
		return
	end
	CollectionService:RemoveTag(eyeModel, "CombatTarget")
	eyeModel:SetAttribute("hp", nil)
	event.eyeModel = nil
	event.eyeHead = nil
	if immediate then
		eyeModel:Destroy()
		return
	end
	-- §7.3 step 8: 3 s sink, then destroy (the welded pupil sinks with it).
	TweenService:Create(
		eyeHead,
		TweenInfo.new(EYE_SINK_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ CFrame = eyeHead.CFrame - Vector3.new(0, EYE_SINK_DEPTH, 0) }
	):Play()
	task.delay(EYE_SINK_TIME + 0.5, function()
		eyeModel:Destroy()
	end)
end

--------------------------------------------------------------------
-- Kraken loot chest (SPEC-M2 §7.5) — mirrors CombatService's plunder crate
-- (CombatService/init.luau spawnLootCrate) with the kraken deltas: crew-bound
-- 120 s to the TARGET crew and NEVER public (despawn instead), the 80-150
-- doubloon roll, the ordered item roll with the M3-activated krakenRelic
-- row (2%, §7.4 pity-gated), and the same sync-BEFORE-Delta covenant
-- (mutate -> fireSync -> DoubloonDelta).
--------------------------------------------------------------------

local function despawnChest(chest: BasePart): ()
	if activeChests[chest] ~= nil then
		activeChests[chest] = nil
		chest:Destroy()
	end
end

local function spawnLootChest(position: Vector3, ownerUserId: number, boat: Model): ()
	local chest = Instance.new("Part")
	chest.Name = "KrakenLootChest"
	chest.Size = Vector3.new(2.5, 1.5, 2.5)
	chest.Color = CHEST_COLOR
	chest.Material = Enum.Material.WoodPlanks
	chest.TopSurface = Enum.SurfaceType.Smooth
	chest.BottomSurface = Enum.SurfaceType.Smooth
	-- Floating at the waterline (water top Y = 0, CONTRACT §2), anchored,
	-- with a bounded gentle bob that dies with the chest.
	chest.CFrame = CFrame.new(position.X, KRAKEN_LOOT_BOB_Y_MIN, position.Z)
	chest.Anchored = true
	chest.CanCollide = false
	chest.CanQuery = false
	chest.CanTouch = false

	TweenService:Create(
		chest,
		TweenInfo.new(KRAKEN_LOOT_BOB_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ CFrame = CFrame.new(position.X, KRAKEN_LOOT_BOB_Y_MAX, position.Z) }
	):Play()

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Plunder"
	prompt.ObjectText = "Kraken Hoard"
	prompt.HoldDuration = KRAKEN_LOOT_PROMPT_HOLD
	prompt.MaxActivationDistance = KRAKEN_LOOT_PROMPT_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = chest

	local spawnedAt = os.clock()
	local plundered = false
	prompt.Triggered:Connect(function(player: Player)
		if plundered then
			return
		end
		-- Crew-bound window (§7.5): the target crew only, then the chest
		-- despawns — it NEVER goes public (no theft between crews, ever).
		if os.clock() - spawnedAt < KRAKEN_LOOT_BIND_TIME and not isTargetCrew(player, ownerUserId, boat) then
			return
		end
		-- ProximityPrompt.Triggered is client-initiated; re-verify reach
		-- (SPEC-M2 §11.3 prompt-path row).
		local character = player.Character
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		if root == nil or not root:IsA("BasePart") then
			return
		end
		if (root.Position - chest.Position).Magnitude > KRAKEN_LOOT_PROMPT_DISTANCE then
			return
		end
		local profile = ProfileService.getProfile(player)
		if profile == nil then
			return -- profile not loaded; nothing to credit
		end
		plundered = true

		-- Doubloons 80-150 (§7.5) — TradeService pattern: mutate the live
		-- profile, ProfileSync FIRST, then DoubloonDelta(newTotal, source).
		profile.doubloons += rng:NextInteger(KRAKEN_LOOT_DOUBLOON_MIN, KRAKEN_LOOT_DOUBLOON_MAX)
		-- Item roll — one ordered first-hit roll over §7.5's published table,
		-- pity-gated for krakenRelic (SPEC-M3 §7.4): a counter >= 119 FORCES
		-- the hit before any random roll (the guarantee lands no later than
		-- the 120th roll); otherwise the ordered roll decides and §7.4 step
		-- 4's bookkeeping applies (the rolled pity item resets to 0, every
		-- other pity-tracked item in T increments — T carries exactly one,
		-- krakenRelic). pityCounters ride the profile, so the fireSync below
		-- persists them.
		local counters = getPityCounters(profile)
		local rolledItemId: string? = nil
		local spent = counters[KRAKEN_PITY_ITEM]
		if type(spent) == "number" and spent >= PITY_REGISTRY.forcedAt then
			-- §7.4 step 2 (forced hit): result = krakenRelic, counter = 0.
			rolledItemId = KRAKEN_PITY_ITEM
			counters[KRAKEN_PITY_ITEM] = 0
			local rollsSpent = math.clamp(math.floor(spent) + 1, 1, PITY_REGISTRY.ceiling)
			-- PityGuaranteeHit (SPEC-M5 §1.4 / SPEC-M3 §14.2, emitter
			-- KrakenService for krakenRelic): payload (itemId, rollsSpent),
			-- server-side push through the Shared builders.
			Telemetry.push(Telemetry.newPityGuaranteeHit(player.UserId, KRAKEN_PITY_ITEM, rollsSpent))
			print(
				string.format(
					"[Funnel] PityGuaranteeHit: %s (%s, %d rolls)",
					tostring(player.UserId),
					KRAKEN_PITY_ITEM,
					rollsSpent
				)
			)
		else
			local roll = rng:NextNumber()
			for _, entry in KRAKEN_LOOT_ITEM_ROLLS do
				if roll < entry.upTo then
					rolledItemId = entry.itemId
					break
				end
			end
			-- §7.4 step 4: the rolled pity item resets to 0; every OTHER
			-- pity-tracked item in T increments by 1.
			if rolledItemId == KRAKEN_PITY_ITEM then
				counters[KRAKEN_PITY_ITEM] = 0
			else
				counters[KRAKEN_PITY_ITEM] = (counters[KRAKEN_PITY_ITEM] or 0) + 1
			end
		end
		if rolledItemId ~= nil then
			-- IslandService's inventory-merge pattern (CombatService
			-- init.luau spawnLootCrate mirror): +1 an existing stack, else append.
			local merged = false
			for _, stack in ipairs(profile.treasureInventory) do
				if stack.itemId == rolledItemId then
					stack.count += 1
					merged = true
					break
				end
			end
			if not merged then
				table.insert(profile.treasureInventory, { itemId = rolledItemId, count = 1 })
			end
		end
		ProfileService.fireSync(player)
		local delta = doubloonDelta
		if delta ~= nil then
			delta:FireClient(player, profile.doubloons, KRAKEN_LOOT_SOURCE)
		end

		despawnChest(chest) -- bob tween + prompt die with it
	end)

	activeChests[chest] = true
	chest.Parent = workspace
	task.delay(KRAKEN_LOOT_BIND_TIME, function()
		despawnChest(chest) -- §7.5: despawns at 120 s, never becomes public
	end)
end

--------------------------------------------------------------------
-- Defeat announcement (SPEC-M2 §8): the boat owner's DisplayName goes
-- through FilterStringAsync (broadcast context) before KrakenBanner; any
-- filter failure falls back to the nameless template — never an unfiltered
-- broadcast (PROTOCOL §2.4).
--------------------------------------------------------------------

local function broadcastDefeatBanner(owner: Player): ()
	local banner = krakenBanner
	if banner == nil then
		return -- degraded at boot with a warning
	end
	local composed = string.format(BANNER_TEMPLATE, owner.DisplayName)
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

--------------------------------------------------------------------
-- Telemetry (SPEC-M5 §1.3; named owner KrakenService, server-side only).
-- One KrakenPhaseStart per grab/pull/eye entry and exactly one
-- KrakenPhaseEnd per exit path (wreck/leave included); TELEGRAPH emits
-- nothing — it is not a catalog phase.
--------------------------------------------------------------------

local function emitPhaseStart(event: KrakenEvent, phase: TelemetryPhase): ()
	Telemetry.push(
		Telemetry.newKrakenPhaseStart(
			event.ownerUserId,
			phase,
			boatTierFor(event.ownerUserId),
			math.max(seatedCount(event.boat), 1)
		)
	)
end

local function emitPhaseEnd(event: KrakenEvent, phase: TelemetryPhase, cleared: boolean): ()
	if event.phaseEnded then
		return
	end
	event.phaseEnded = true
	Telemetry.push(Telemetry.newKrakenPhaseEnd(event.ownerUserId, phase, cleared, os.clock() - event.phaseStartedAt))
end

--------------------------------------------------------------------
-- Event lifecycle. Every exit path funnels through finishEvent; every
-- phase exit emits its KrakenPhaseEnd first (one per phase, always).
--------------------------------------------------------------------

local function finishEvent(event: KrakenEvent, reason: string): ()
	if event.finished then
		return
	end
	event.finished = true
	activeEvent = nil
	if event.pinSet then
		event.pinSet = false
		event.hull:SetAttribute(KRAKEN_PINNED_ATTRIBUTE, nil)
	end
	restoreDriverOwnership(event)
	CollectionService:RemoveTag(event.boat, "KrakenEncounter") -- pirate rolls resume
	event.pullForce:Destroy()
	event.pullAttachment:Destroy()
	-- §4.1 rule 3: the per-crew kraken cooldown starts when the event ends.
	krakenCooldownUntil[event.ownerUserId] = os.clock() + KRAKEN_COOLDOWN
	print(string.format("[KrakenService] event ended (%s) for PlayerBoat_%d", reason, event.ownerUserId))
end

-- The kraken lets go of the stage: release every live tentacle, dissipate
-- the whirlpool + tint. The eye is sunk separately (it has its own §7.3
-- step 8 sink on both the defeat and window-expiry paths). `immediate` is
-- the shutdown path: destroy outright instead of tweening.
local function submergeStage(event: KrakenEvent, immediate: boolean): ()
	for _, tentacle in event.grabTentacles do
		releaseTentacle(tentacle, false, immediate)
	end
	local spare = event.spareTentacle
	if spare ~= nil then
		releaseTentacle(spare, false, immediate)
	end
	dissipateWhirlpool(event, immediate)
	workspace:SetAttribute(STORM_INTENSITY_ATTRIBUTE, STORM_INTENSITY_CALM)
end

-- Full submerge = stage + the eye (release/valve/interrupt paths).
local function submergeAll(event: KrakenEvent, immediate: boolean): ()
	sinkEye(event, immediate)
	submergeStage(event, immediate)
end

-- Wreck interrupt / abandon / shutdown (§7.3 step 7): release, submerge, no
-- loot. Emits the live phase's KrakenPhaseEnd(cleared=false) first.
local function interruptEvent(event: KrakenEvent, reason: string, immediate: boolean?): ()
	if event.finished or activeEvent ~= event then
		return
	end
	local phase = event.phase
	if phase == "grab" or phase == "pull" or phase == "eye" then
		emitPhaseEnd(event, phase, false)
	end
	submergeAll(event, immediate == true)
	broadcastKrakenState(
		false,
		"released",
		event.whirlpoolCenter,
		WHIRLPOOL_RADIUS,
		DISSIPATE_TIME,
		STORM_INTENSITY_CALM
	)
	finishEvent(event, reason)
end

--------------------------------------------------------------------
-- Phase transitions
--------------------------------------------------------------------

local function beginGrab(event: KrakenEvent, now: number): ()
	event.phase = "grab"
	event.phaseStartedAt = now
	event.phaseEnded = false
	event.lastTentacleDamageAt = now -- the safety-valve clock starts here
	emitPhaseStart(event, "grab")
	broadcastKrakenState(
		true,
		"grab",
		event.whirlpoolCenter,
		WHIRLPOOL_RADIUS,
		GRAB_SAFETY_WINDOW,
		STORM_INTENSITY_GRAB
	)
	alertCrew(event, "Tentacles have seized your hull — shoot them off!")
	spawnSlapTelegraphRing(event.hull.Position, 34, Color3.fromRGB(80, 230, 195), 1.4)

	-- First weld claims the pin: thrust x0.2 via the BoatService attribute
	-- seam + server ownership for an authoritative fight.
	local function onFirstGrab(): ()
		if not event.pinSet then
			event.pinSet = true
			event.hull:SetAttribute(KRAKEN_PINNED_ATTRIBUTE, true)
			claimServerOwnership(event.hull)
		end
	end

	for index = 1, KRAKEN.grabTentacles do
		-- Spread the roots evenly around the hull (forward = local X,
		-- beam = local Z), offset a quarter-turn so the first tentacle does
		-- not sit dead ahead.
		local angle = (index - 1) * (2 * math.pi / KRAKEN.grabTentacles) + math.pi / 4
		local offset = Vector3.new(math.cos(angle) * GRAB_SPACING_ALONG, 0, math.sin(angle) * GRAB_SPACING_ACROSS)
		local tentacle = buildTentacle(rootCFruFor(offset), KRAKEN.tentacleHp)
		table.insert(event.grabTentacles, tentacle)
		riseTentacle(tentacle)
		task.delay(RISE_TIME, function()
			if not tentacle.released and not event.finished then
				lungeAndGrab(tentacle, event.hull, onFirstGrab)
			end
		end)
	end
end

local function beginPull(event: KrakenEvent, now: number): ()
	-- All pinning tentacles are destroyed: the PIN ends (full thrust again —
	-- §7.3 step 4's "driver must thrust away" needs 11, not 2.2), the DRAG
	-- begins.
	if event.pinSet then
		event.pinSet = false
		event.hull:SetAttribute(KRAKEN_PINNED_ATTRIBUTE, nil)
	end
	restoreDriverOwnership(event) -- the pin ends: §7.3 step 4 needs the seated driver's Throttle to replicate (see claimServerOwnership)
	emitPhaseEnd(event, "grab", true)
	event.phase = "pull"
	event.phaseStartedAt = now
	event.phaseEnded = false
	event.pullDeadline = now + PULL_CAP
	event.centerDamageDone = false
	event.pullForce.Enabled = true
	event.rumble:Stop() -- §13.1: the rumble covers TELEGRAPH + Grab only
	emitPhaseStart(event, "pull")
	broadcastKrakenState(true, "pull", event.whirlpoolCenter, PULL_ESCAPE_RADIUS, PULL_CAP, STORM_INTENSITY_PULL)
	alertCrew(event, "The Kraken is dragging you under — thrust away from the whirlpool!")

	-- §7.3 step 4: 1 replacement tentacle (30 HP) 50% of the time so gunners
	-- have work; destroying it ends the pull early (checked in stepEvent).
	if rng:NextNumber() < PULL_SPARE_CHANCE then
		local angle = rng:NextNumber(0, 2 * math.pi)
		local offset = Vector3.new(math.cos(angle) * GRAB_SPACING_ALONG, 0, math.sin(angle) * GRAB_SPACING_ACROSS)
		local spare = buildTentacle(rootCFruFor(offset), PULL_SPARE_HP)
		event.spareTentacle = spare
		riseTentacle(spare)
		task.delay(RISE_TIME, function()
			if not spare.released and not event.finished then
				lungeAndGrab(spare, event.hull, nil) -- grabs for show + target practice, never pins thrust
			end
		end)
	end
end

local function beginEye(event: KrakenEvent, now: number, pullCleared: boolean): ()
	emitPhaseEnd(event, "pull", pullCleared)
	-- Whatever is left of the grip lets go: the pull resolved, the eye is a
	-- free firefight (§7.3 step 5-6).
	local spare = event.spareTentacle
	if spare ~= nil and not spare.released then
		releaseTentacle(spare, false, false)
	end
	event.phase = "eye"
	event.phaseStartedAt = now
	event.phaseEnded = false
	event.pullForce.Enabled = false
	restoreDriverOwnership(event) -- the boat is the crew's again for the window
	local eyeModel, eyeHead, surfaceTween = buildEye(event.whirlpoolCenter, event.hull.Position, KRAKEN.eyeHp)
	event.eyeModel = eyeModel
	event.eyeHead = eyeHead
	-- Window clock starts when the surfacing completes (§7.3 step 6: the
	-- window is the SURFACED time).
	event.eyeDeadline = now + EYE_SURFACE_TIME + KRAKEN.eyeWindow
	emitPhaseStart(event, "eye")
	broadcastKrakenState(
		true,
		"eye",
		event.whirlpoolCenter,
		WHIRLPOOL_RADIUS,
		EYE_SURFACE_TIME + KRAKEN.eyeWindow,
		STORM_INTENSITY_EYE
	)
	spawnSlapTelegraphRing(event.whirlpoolCenter, 48, EYE_PUPIL_COLOR, EYE_SURFACE_TIME)
	alertCrew(event, "The Kraken's Eye has surfaced — fire!")
	-- AUDIO-PACK §13.1's eye-roar beat: the rumble row's roar alternate at
	-- the surfaced position, audible server-wide (Linear 100/1200).
	surfaceTween.Completed:Connect(function()
		if not event.finished then
			playCue(eyeHead.Position, SOUND_KRAKEN_ROAR, ROAR_PARAMS)
		end
	end)
end

-- DEFEATED (§7.3 step 8): loot chest + server-wide announcement + sting,
-- then the stage winds down. The banner fires FIRST (SPEC-M2 §16 check 7:
-- within 1 s of the kill), the sink/dissipate are parallel visuals.
local function defeatSequence(event: KrakenEvent): ()
	if event.finished or activeEvent ~= event then
		return
	end
	emitPhaseEnd(event, "eye", true)
	local owner = Players:GetPlayerByUserId(event.ownerUserId)
	if owner ~= nil then
		broadcastDefeatBanner(owner)
	end
	defeatSting:Play()
	spawnLootChest(event.whirlpoolCenter, event.ownerUserId, event.boat)
	sinkEye(event, false) -- §7.3 step 8: 3 s sink
	submergeStage(event, false)
	broadcastKrakenState(
		false,
		"defeated",
		event.whirlpoolCenter,
		WHIRLPOOL_RADIUS,
		DISSIPATE_TIME,
		STORM_INTENSITY_CALM
	)
	finishEvent(event, "defeated")
end

--------------------------------------------------------------------
-- Event trigger (the roll's success path): the TELEGRAPH stage.
--------------------------------------------------------------------

local function startEvent(boat: Model, ownerUserId: number): ()
	if activeEvent ~= nil then
		return -- server cap (§7.2): one kraken event per server
	end
	local hull = boat:FindFirstChild("Hull")
	if hull == nil or not hull:IsA("BasePart") then
		return -- cannot pin a boat without its hull
	end
	local now = os.clock()

	-- Whirlpool geometry (§7.3 step 1: forms BESIDE the target boat), fixed
	-- for the whole event; clamped inside the play bounds so the pull can
	-- never drag the boat into BoatService's teleport-correction.
	local pivot = boat:GetPivot()
	local flatForward = Vector3.new(pivot.LookVector.X, 0, pivot.LookVector.Z)
	flatForward = if flatForward.Magnitude < 1e-3 then Vector3.zAxis else flatForward.Unit
	local side = if rng:NextInteger(0, 1) == 0 then 1 else -1
	local lateral = Vector3.new(-flatForward.Z, 0, flatForward.X) * side
	local centerFlattened = pivot.Position + lateral * WHIRLPOOL_OFFSET
	local center = Vector3.new(
		math.clamp(centerFlattened.X, -BOUNDS_CLAMP_X, BOUNDS_CLAMP_X),
		0,
		math.clamp(centerFlattened.Z, BOUNDS_Z_CLAMP_MIN, BOUNDS_Z_CLAMP_MAX)
	)

	local whirlpoolModel, whirlpoolParts, whirlpoolSpin = buildWhirlpool(center, TELEGRAPH_DURATION)

	local forceAttachment = Instance.new("Attachment")
	forceAttachment.Name = "KrakenPullAttachment"
	forceAttachment.Parent = hull

	local pullForce = Instance.new("VectorForce")
	pullForce.Name = "KrakenPullForce"
	pullForce.Attachment0 = forceAttachment
	pullForce.RelativeTo = Enum.ActuatorRelativeTo.World
	pullForce.ApplyAtCenterOfMass = true
	pullForce.Force = Vector3.zero
	pullForce.Enabled = false
	pullForce.Parent = hull

	-- mon_kraken_rumble: looped on the whirlpool's surface point, Linear
	-- 100/1200 (AUDIO-PACK §2.3 row) — "you hear it coming well before the
	-- tentacles". Stopped at pull start / teardown; dies with the model.
	local rumble = Instance.new("Sound")
	rumble.Name = "KrakenRumble"
	rumble.SoundId = SOUND_KRAKEN_RUMBLE
	rumble.Volume = 0.8
	rumble.Looped = true
	rumble.RollOffMode = Enum.RollOffMode.Linear
	rumble.RollOffMinDistance = 100
	rumble.RollOffMaxDistance = 1200
	rumble.Parent = whirlpoolParts[1]
	rumble:Play()

	local event: KrakenEvent = {
		boat = boat,
		hull = hull,
		ownerUserId = ownerUserId,
		phase = "telegraph",
		phaseStartedAt = now,
		phaseEnded = true, -- TELEGRAPH emits no phase events
		whirlpoolModel = whirlpoolModel,
		whirlpoolParts = whirlpoolParts,
		whirlpoolCenter = center,
		whirlpoolSpin = whirlpoolSpin,
		rumble = rumble,
		pullAttachment = forceAttachment,
		pullForce = pullForce,
		grabTentacles = {},
		spareTentacle = nil,
		lastTentacleDamageAt = now,
		pullDeadline = 0,
		eyeModel = nil,
		eyeHead = nil,
		eyeDeadline = nil,
		centerDamageDone = false,
		pinSet = false,
		abandonSince = nil,
		finished = false,
	}
	activeEvent = event

	-- Mutual suppression (§4.1 rule 4): CombatService's director checks this
	-- tag before spawning skiffs (CombatService/init.luau director roll, the
	-- HasTag(boat, "KrakenEncounter") checks); removed at finish.
	CollectionService:AddTag(boat, "KrakenEncounter")

	broadcastKrakenState(true, "telegraph", center, WHIRLPOOL_RADIUS, TELEGRAPH_DURATION, STORM_INTENSITY_TELEGRAPH)
	spawnSlapTelegraphRing(center, WHIRLPOOL_RADIUS, Color3.fromRGB(90, 210, 200), TELEGRAPH_DURATION * 0.6)

	alertCrew(event, "The sea is churning — something huge stirs beneath!")
	print(string.format("[KrakenService] TELEGRAPH vs PlayerBoat_%d (whirlpool at %s)", ownerUserId, tostring(center)))
end

--------------------------------------------------------------------
-- Heartbeat event step: per-frame guards (every phase), phase timers, the
-- pull force + escape/center checks, tentacle tracking + hp polls.
--------------------------------------------------------------------

local function pollTentacles(event: KrakenEvent, list: { Tentacle }, now: number): boolean
	local anyReleased = false
	for _, tentacle in list do
		if not tentacle.released then
			trackTentacle(tentacle, event.hull)
			local hp = tentacle.model:GetAttribute("hp")
			if typeof(hp) == "number" then
				if hp <= 0 then
					-- SHARED COMBAT CONTRACT: the owning service watches
					-- hp <= 0. Splash-launch retreat (§7.3 step 2).
					releaseTentacle(tentacle, true, false)
					anyReleased = true
				elseif hp < tentacle.lastHp then
					tentacle.lastHp = hp
					-- GRAB safety valve (§7.3 step 3): any tentacle damage
					-- postpones the 30 s zero-damage release.
					event.lastTentacleDamageAt = now
				end
			end
		else
			anyReleased = true
		end
	end
	return anyReleased
end

local function allGrabTentaclesReleased(event: KrakenEvent): boolean
	for _, tentacle in event.grabTentacles do
		if not tentacle.released then
			return false
		end
	end
	return true
end

local function stepEvent(event: KrakenEvent, now: number): ()
	-- Live-target guards, every phase (§7.3 step 7: target boat destroyed at
	-- ANY phase -> release, submerge, no loot).
	if event.boat.Parent == nil or event.hull.Parent == nil then
		interruptEvent(event, "boatGone")
		return
	end
	if Players:GetPlayerByUserId(event.ownerUserId) == nil then
		interruptEvent(event, "ownerLeft")
		return
	end
	local hullHp = event.hull:GetAttribute("hullHp")
	if typeof(hullHp) == "number" and hullHp <= 0 then
		-- The boat is wrecked (pirates/reef/whatever owns the wreck path) —
		-- the kraken releases. The wreck itself is the boat side's path.
		interruptEvent(event, "wreck")
		return
	end
	if seatedCount(event.boat) == 0 then
		-- Cleanup mandate: character death / disembark releases the kraken
		-- after the seat-hop grace.
		local since = event.abandonSince
		if since == nil then
			event.abandonSince = now
		elseif now - since >= ABANDON_GRACE then
			interruptEvent(event, "abandoned")
			return
		end
	else
		event.abandonSince = nil
	end

	local phase = event.phase
	if phase == "telegraph" then
		-- §7.3 step 1: cancellable on wreck/dock in this window.
		if CombatData.waters(event.boat:GetPivot().Position) == "harbor" then
			interruptEvent(event, "docked")
			return
		end
		if now >= event.phaseStartedAt + TELEGRAPH_DURATION then
			beginGrab(event, now)
		end
	elseif phase == "grab" then
		pollTentacles(event, event.grabTentacles, now)
		-- GRAB safety valve (§7.3 step 3): 30 s of zero tentacle damage
		-- releases everything — a crew that cannot fight yet is never doomed.
		if now - event.lastTentacleDamageAt >= GRAB_SAFETY_WINDOW then
			emitPhaseEnd(event, "grab", false)
			submergeAll(event, false)
			broadcastKrakenState(
				false,
				"released",
				event.whirlpoolCenter,
				WHIRLPOOL_RADIUS,
				DISSIPATE_TIME,
				STORM_INTENSITY_CALM
			)
			finishEvent(event, "safetyValve")
			return
		end
		-- Every pin destroyed -> THE PULL (§7.3 step 2 -> step 4). Rigs
		-- destroyed mid-rise/mid-lunge handle themselves (their delayed weld
		-- closures no-op on released tentacles), so the pull can start the
		-- moment the last pin is down.
		if allGrabTentaclesReleased(event) then
			beginPull(event, now)
		end
	elseif phase == "pull" then
		local spare = event.spareTentacle
		if spare ~= nil then
			pollTentacles(event, { spare }, now)
		end
		-- THE PULL drift (§7.3 step 4): server-written VectorForce toward the
		-- whirlpool center, horizontal only (buoyancy owns vertical).
		local toCenter = event.whirlpoolCenter - event.hull.Position
		local flat = Vector3.new(toCenter.X, 0, toCenter.Z)
		if flat.Magnitude > 1e-3 then
			event.pullForce.Force = flat.Unit * (PULL_ACCEL * event.hull.AssemblyMass)
		else
			event.pullForce.Force = Vector3.zero
		end
		-- Escape (§7.3 step 5): outside the radius the crew has freed
		-- themselves — RELEASE, no loot, cooldown restarts.
		if flat.Magnitude >= PULL_ESCAPE_RADIUS then
			emitPhaseEnd(event, "pull", true)
			submergeAll(event, false)
			broadcastKrakenState(
				false,
				"released",
				event.whirlpoolCenter,
				WHIRLPOOL_RADIUS,
				DISSIPATE_TIME,
				STORM_INTENSITY_CALM
			)
			finishEvent(event, "escaped")
			return
		end
		-- Whirlpool-center crossing (§7.3 step 7 + §10.1): one 25-damage hull
		-- impact and the wreck interrupt.
		if not event.centerDamageDone and flat.Magnitude <= WRECK_CENTER_RADIUS then
			event.centerDamageDone = true
			local hullAttr = event.hull:GetAttribute("hullHp")
			if typeof(hullAttr) == "number" then
				event.hull:SetAttribute("hullHp", math.max(hullAttr - WRECK_CENTER_DAMAGE, 0))
			end
			local hit = cannonHit
			if hit ~= nil then
				hit:FireAllClients(event.hull.Position, WRECK_CENTER_DAMAGE, "tentacle")
			end
			playCue(event.hull.Position, SOUND_WOOD_SPLINTER, SPLINTER_PARAMS)
			interruptEvent(event, "whirlpoolCenter")
			return
		end
		-- The replacement tentacle destroyed ends the pull early (§7.3
		-- step 4); the cap expiry escalates to THE EYE (§7.3 step 5).
		if spare ~= nil and spare.released then
			beginEye(event, now, true)
			return
		end
		if now >= event.pullDeadline then
			beginEye(event, now, false)
			return
		end
	elseif phase == "eye" then
		-- SHARED COMBAT CONTRACT: the owning service watches hp <= 0.
		local eyeModel = event.eyeModel
		if eyeModel ~= nil then
			local eyeHp = eyeModel:GetAttribute("hp")
			if typeof(eyeHp) == "number" and eyeHp <= 0 then
				defeatSequence(event)
				return
			end
		end
		local deadline = event.eyeDeadline
		if deadline ~= nil and now >= deadline then
			-- Window expired with the Eye alive: submerge, no loot, no
			-- penalty — a bonus window, never a punishment (§7.3 step 6).
			emitPhaseEnd(event, "eye", false)
			sinkEye(event, false)
			submergeStage(event, false)
			broadcastKrakenState(
				false,
				"released",
				event.whirlpoolCenter,
				WHIRLPOOL_RADIUS,
				DISSIPATE_TIME,
				STORM_INTENSITY_CALM
			)
			finishEvent(event, "eyeExpired")
			return
		end
	end
end

RunService.Heartbeat:Connect(function()
	local event = activeEvent
	if event ~= nil and not event.finished then
		stepEvent(event, os.clock())
	end
end)

--------------------------------------------------------------------
-- Encounter director (SPEC-M2 §4): one kraken roll per manned leg that
-- touches the deep band, scheduled BAND_ROLL_DELAY after band entry.
-- Leg definition mirrors CombatService's director (CombatService/init.luau
-- director tick): dock zone / Cherry pontoon / destroyed ends a leg.
--------------------------------------------------------------------

local function finalizeLeg(leg: KrakenLeg, ownerUserId: number): ()
	leg.inLeg = false
	-- §4.3 pity: a kraken-water leg that produced no kraken is a dry leg;
	-- a leg where the kraken fired resets the counter.
	if leg.bandTouched then
		if leg.krakenFired then
			dryBandLegs[ownerUserId] = 0
		else
			dryBandLegs[ownerUserId] = (dryBandLegs[ownerUserId] or 0) + 1
		end
	end
	leg.rollAt = nil
	leg.rolled = false
	leg.bandTouched = false
	leg.krakenFired = false
end

-- Fire (or postpone) a scheduled band roll. Postponements retry; the roll
-- is only SPENT when it can actually resolve (§4.3: the first-contact
-- guarantee is never silently consumed).
local function tryFireBandRoll(
	boat: Model,
	ownerUserId: number,
	leg: KrakenLeg,
	now: number,
	waters: CombatData.WatersId
): ()
	if activeEvent ~= nil then
		leg.rollAt = now + ROLL_POSTPONE_SECONDS -- server cap: one at a time
		return
	end
	if waters ~= "deepKrakenBand" then
		leg.rollAt = nil -- left the band before the roll fired: unspent
		return
	end
	if seatedCount(boat) < 1 then
		leg.rollAt = now + ROLL_POSTPONE_SECONDS -- manned boats only (§4.1 rule 5)
		return
	end
	if (krakenCooldownUntil[ownerUserId] or 0) > now then
		leg.rollAt = now + ROLL_POSTPONE_SECONDS -- §4.1 rule 3 cooldown
		return
	end
	if hostileNear(boat) then
		leg.rollAt = now + ROLL_POSTPONE_BUSY_SECONDS -- §4.1 rule 4 vice versa
		return
	end
	local owner = Players:GetPlayerByUserId(ownerUserId)
	local profile = if owner ~= nil then ProfileService.getProfile(owner) else nil
	if profile == nil then
		leg.rollAt = now + ROLL_POSTPONE_SECONDS -- profile still loading
		return
	end

	leg.rolled = true
	leg.rollAt = nil

	if profile.questFlags["KrakenWatersSeen"] ~= true then
		-- §4.3 guaranteed first-ever contact: fires at 100%; the flag marks
		-- the contact delivered. No fireSync — questFlags have no M2 client
		-- surface, and the autosave/final-save paths persist them.
		profile.questFlags["KrakenWatersSeen"] = true
	else
		-- §4.3 pity: 3 consecutive dry kraken-water legs -> the 4th rolls
		-- at 100%; otherwise the frozen 15% band odds.
		local pity = (dryBandLegs[ownerUserId] or 0) >= PITY_DRY_LEGS
		-- M4 Kraken Season (SPEC-M4-M5-LiveOps §6.3): scale ONLY the frozen
		-- ENCOUNTER_ODDS term by krakenChanceMultiplier through the shared
		-- CombatData.scaledEncounterOdds seam (clamped ≤ 1) — the §4.3
		-- pity/first-contact guarantee above stays exactly 1, and the
		-- published band odds are the base the multiplier reads, never a
		-- modified table. (krakenLootTierBump is documented-only: shipped
		-- kraken loot has no tier concept to offset — LiveOpsService header.)
		local odds = if pity
			then 1
			else CombatData.scaledEncounterOdds(
				ENCOUNTER_ODDS.deepKrakenBand.kraken,
				LiveOpsService.getModifier("krakenChanceMultiplier")
			)
		if rng:NextNumber() >= odds then
			return -- dry roll spent; the leg still counts for pity at its end
		end
	end

	startEvent(boat, ownerUserId)
	if activeEvent ~= nil then
		leg.krakenFired = true
		dryBandLegs[ownerUserId] = 0
	end
end

task.spawn(function()
	while true do
		task.wait(DIRECTOR_TICK)
		local now = os.clock()
		for _, boatInstance in CollectionService:GetTagged("PlayerBoat") do
			if not boatInstance:IsA("Model") then
				continue
			end
			local boat = boatInstance :: Model
			-- The contract names boats exactly "PlayerBoat_<userId>".
			local ownerUserId = tonumber(string.match(boat.Name, "^PlayerBoat_(%d+)$"))
			if ownerUserId == nil then
				continue
			end
			local pivot = boat:GetPivot()
			local waters = CombatData.waters(pivot.Position)
			local leg = legsByBoat[boat]
			if leg == nil then
				leg = {
					inLeg = false,
					lastWaters = waters,
					rollAt = nil,
					rolled = false,
					bandTouched = false,
					krakenFired = false,
				}
				legsByBoat[boat] = leg
			end
			local wasInHarbor = leg.lastWaters == "harbor"
			leg.lastWaters = waters

			-- Leg END (§4): dock zone, Cherry-pontoon anchorage, or wreck
			-- (wrecks arrive through the tag-removed signal below).
			local dockedLeg = waters == "harbor" or (pivot.Position - PONTOON_POSITION).Magnitude <= PONTOON_RADIUS
			if leg.inLeg and dockedLeg then
				finalizeLeg(leg, ownerUserId)
				continue
			end

			-- Leg START: a MANNED boat leaving the dock zone (§4).
			if not leg.inLeg then
				if wasInHarbor and not dockedLeg and seatedCount(boat) >= 1 then
					leg.inLeg = true
				end
				continue
			end

			-- In-leg band entry: schedule the leg's single kraken roll.
			if waters == "deepKrakenBand" then
				leg.bandTouched = true
				if not leg.rolled and leg.rollAt == nil then
					leg.rollAt = now + rng:NextNumber(BAND_ROLL_DELAY_MIN, BAND_ROLL_DELAY_MAX)
				end
			elseif leg.rollAt ~= nil and not leg.rolled then
				leg.rollAt = nil -- left the band before the roll fired: unspent
			end

			-- Pending roll due: fire or postpone.
			if leg.rollAt ~= nil and not leg.rolled and now >= leg.rollAt then
				tryFireBandRoll(boat, ownerUserId, leg, now, waters)
			end
		end
	end
end)

-- Boat gone (despawn/wreck-rebuild): end its leg for the pity books and
-- drop the state (mirrors the keying comment on CombatService legsByBoat).
local function onPlayerBoatRemoved(boat: Instance): ()
	local leg = legsByBoat[boat]
	if leg ~= nil then
		legsByBoat[boat] = nil
		if not leg.inLeg then
			return
		end
		local ownerUserId = tonumber(string.match(boat.Name, "^PlayerBoat_(%d+)$"))
		if ownerUserId ~= nil then
			finalizeLeg(leg, ownerUserId)
		end
	end
end

CollectionService:GetInstanceRemovedSignal("PlayerBoat"):Connect(onPlayerBoatRemoved)

--------------------------------------------------------------------
-- Cleanup: owner leave (event + session tables) and shutdown (immediate
-- teardown of the stage; ProfileService owns the save window).
--------------------------------------------------------------------

Players.PlayerRemoving:Connect(function(player: Player)
	dryBandLegs[player.UserId] = nil
	krakenCooldownUntil[player.UserId] = nil
	local event = activeEvent
	if event ~= nil and event.ownerUserId == player.UserId then
		-- BoatService despawns the boat on leave; the Heartbeat boatGone
		-- guard would catch it too — this makes the release deterministic.
		interruptEvent(event, "ownerLeft")
	end
end)

game:BindToClose(function()
	local event = activeEvent
	if event ~= nil then
		interruptEvent(event, "shutdown", true)
	end
	for chest in activeChests do
		chest:Destroy()
	end
	table.clear(activeChests)
	workspace:SetAttribute(STORM_INTENSITY_ATTRIBUTE, STORM_INTENSITY_CALM)
end)

print(
	"[KrakenService] online: deep-band roll (15%/leg, guaranteed first contact, 3-leg session pity), "
		.. "one event per server, TELEGRAPH->GRAB->PULL->EYE state machine, crew-bound loot + filtered KrakenBanner, "
		.. "KrakenPhase telemetry (grab|pull|eye) wired"
)

function KrakenService.startEvent(boat: Model, ownerUserId: number): boolean
	if activeEvent ~= nil then
		return false
	end
	startEvent(boat, ownerUserId)
	return true
end

function KrakenService.isEventActive(): boolean
	return activeEvent ~= nil
end

function KrakenService.getTuning(): { pullAccel: number, grabSpacingAlong: number, grabSpacingAcross: number }
	return {
		pullAccel = PULL_ACCEL,
		grabSpacingAlong = GRAB_SPACING_ALONG,
		grabSpacingAcross = GRAB_SPACING_ACROSS,
	}
end

return KrakenService
