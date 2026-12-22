--!strict
-- CrewService — Kraken Seas M3: the hired NPC crew (SPEC-M3 §4.4, the single
-- owner of the crew hire economy — supersedes M2 §9.2–9.3 per the 2026-11-08
-- review; OQ-14 grandfathering is EconomyService's roster read, see below).
--
-- M2 RETIREMENT (§4.4/OQ-14): the M2-era dock CrewMaster stand, its hire
-- ProximityPrompt, the one-time 100-doubloon hire, and the per-voyage
-- wage-10/refund model are REMOVED — this module no longer builds the stand
-- (the CartographerStand owns the §13.4 coordinates (-14, 3.5, 570), and the
-- World builder's IslandService never built a CrewMaster part), fires no
-- DoubloonDelta, and pushes no telemetry ("hire"/"wageRefund" stay in the
-- §11.3 union as M2-era history, no longer emitted — ProfileData DOUBLOON_SOURCES
-- note). Grandfathering (OQ-14): a profile at crewLevel >= 1 keeps it — level 1
-- means the same thing in both specs (roster of 1 patcher); the 300-doubloon
-- ladder price applies only to crewLevel = 0 players. Nothing in this module
-- gates on crewLevel: the roster composition arrives pre-computed from the
-- frozen SHOP_CATALOG rows by EconomyService.commitHireCrewDay.
--
-- HIRE FLOW (§4.4 wage flow, EconomyService-owned): Crew Quarters prompt →
-- HireCrewDay remote → EconomyService validates (quarters cap, roster from
-- crewLevel, OQ-2 per-UTC-day dedup via wages.paidThroughDay, balance ≥
-- DAY_WAGES total, ≤ 20 studs) → commits ProfileSync STRICTLY before
-- DoubloonDelta(newTotal, "wage") + WagePaid → calls the seam THIS MODULE
-- EXPOSES for the integrator wiring:
--   CrewService.spawnHiredCrew(player: Player, patchers: number, gunners: number) -> ()
-- The composition is patcher first, then gunner (§4.4), already capped to
-- min(roster size, quarters npcCap) by the caller.
--
-- NPC BEHAVIOR (the M2 patcher is REUSED, not reimplemented):
--   * Patcher: blocky humanoid welded to the hull at the aft-port station,
--     Massless + CanCollide false, frozen (PlatformStand + disabled states,
--     RequiresNeck false) so nothing fights the hull's drive physics. Repairs
--     the hull's contract "hullHp" attribute — M2 shipped +4/s; M4 §3.1 sets
--     the NPC patcher to +6/s (see the tunables + header M4 note) — while
--     hullHp < 80, paused while the hull is Anchored, never touches
--     hullHp <= 0 (the wreck path owns that state, SPEC-M2 §10.3). Hammer
--     knocks while actively repairing (AUDIO-PACK §1 has no hammer cue — the
--     pack's recorded wood-impact alternate 9120888980, low volume,
--     pitch-jittered per AUDIO-PACK §2.2).
--   * Gunner (NEW, §4.4 "M3 unlocks the gunner slot"): same frozen rig family
--     at the aft-starboard station. MANS THE STERN CANNON at hostiles through
--     CombatService's projectile pipeline — server-owned, the SAME validation
--     as a player FireCannon shot minus the seat requirement (cannon present,
--     boat in bounds, per-owner reload cooldown, arc clamp via clampAim). The
--     targeting/aim decisions live here; every rule that gates the shot lives
--     in CombatService.fireGunnerShot (the integrator-added seam), so the NPC
--     can never out-fire a seated player: both share the boat's ONE reload
--     pool (one physical stern cannon).
--   * Cleanup: owner leave, owner character death, or the boat model leaving
--     the DataModel (wreck/despawn — SPEC-M2 §9.4 "Patcher despawns with the
--     boat", kept verbatim from M2). The M2 note stands: crew does not
--     re-embark after cleanup; §4.4's answer is the per-day rehire (a death
--     mid-day leaves the crew gone until the next day's hire — wages.
--     paidThroughDay blocks a same-day rehire; TUNE candidate for playtest).
--
-- DAY LIFECYCLE (§4.4 step 5, OQ-2): the crew is hired per UTC day. At the
-- next UTC day the rigs despawn (unhired) — the greybox of "NPCs stand at the
-- quarters, visibly idle" (per-player NPC dressing is M4 polish; a despawned
-- crew and an idle-at-the-quarters crew have the same gameplay surface: the
-- boat works without them, no lockout, no penalty — §2.3). TUNE HERE AT
-- PLAYTEST if the idle-NPC dressing is wanted earlier.
--
--------------------------------------------------------------------------------
-- M4 (SPEC-M4-M5-LiveOps §2/§3/§4) — roles, NPC backfill, scoop-up. The M3
-- hire economics above are untouched; the sections below extend them.
--
-- ROLE STATE (§2.2): roles bind by CollectionService tag on the seat
-- instances (PROTOCOL §5.4) — BoatService's builder tags every role seat at
-- build ("RoleSeat" + RoleSeatDriver/RoleSeatGunner/RoleSeatPatcher/
-- RoleSeatPassenger, BoatService buildBoat). This module listens to seat
-- Occupant changes server-side: a seated player's session role IS the seat's
-- tag (server fact, never a client claim); roles switch by standing up and
-- sitting elsewhere — no menu, no remote (§2.2 step 4). The §2.6 escape rule
-- holds by construction: no role logic gates any seat, the Driver seat is
-- always takeable.
--
-- CrewRoleState (S→C, §2.2 replication + §12.5 remote row; created ONLY by
-- main.server.lua — the integrator must add the name to REMOTE_NAMES): fired
-- to ALL clients on every occupancy change (§2.2 step 3's ≤ 0.5 s HUD budget
-- — one full-map event, never deltas):
--     (seats: { { seatId: string, role: CrewRole,
--                occupantUserId: number?, occupantNpcId: string? } })
--   seatId        "<boat model name>/<seat name>" (stable per boat session)
--   role          "Driver" | "Gunner" | "Patcher" | "Passenger"
--                 (Telemetry/Types.luau CrewRole enum)
--   occupantUserId  the seated human's UserId, else nil
--   occupantNpcId   "npc:<ownerUserId>:<patcher|gunner>:<slot>" when a hired
--                 NPC mans the seat (§3.4 logical occupancy — see the NPC
--                 section), else nil
--   Exactly one occupant field is non-nil when the seat is occupied; an
--   unoccupied seat carries both nils. The CrewHud builder renders the role
--   card from this event (top-right, read-only, §2.5) — it appears only
--   after first BoardedBoat (§2.4 FTUE guard: this module adds no pre-board
--   UI of any kind). Bounded wait + warn-and-degrade (MuseumService idiom):
--   if the remote is missing, the role state is still tracked and telemeted
--   server-side, just not replicated.
--
-- NPC BACKFILL (§2.2 step 6, §3.4): a Patcher/Gunner role seat empty for
-- NPC_FILL_DELAY s is filled by a hired NPC of that role — ONLY while no
-- human is seated anywhere on that boat (the §2.2 step 6 guard: any seated
-- human "could take it"), and never by displacing a seated human (a human
-- boarding yields the seat back to the NPC's standing behavior instantly).
-- GREYBOX NOTE (code wins): the shipped M2/M3 rigs are WELDED FROZEN
-- humanoids (PlatformStand, Seating disabled — M2 kept-verbatim repair
-- contract), so §3.4's "walks to" ships as LOGICAL seat occupancy: the role
-- map lists the NPC against the seat, the rig stays at its M3 station
-- animating its behavior from there. Physically re-docking a welded rig
-- onto a client-owned hull assembly would fight the hull's drive physics
-- (M2-BUILD-STATE G3) — TUNE candidate for the playtest if the walk is
-- wanted for real (needs an unfrozen rig + server-side locomotion pass).
-- The rig's BEHAVIOR is station-independent: the patcher repairs its hull,
-- the gunner fires its cannon, exactly as at the M3 stations.
--
-- NPC PATCHER (§3.1): repairs the hull at REPAIR_RATE (6 HP/s — the §3.1
-- table's value, TUNE; M2 shipped 4 — superseded per the locked M4 default
-- "NPC patcher 6 HP/s vs human 10 HP/s"; the 6 stays weaker than the §2.3
-- human patcher's 10) within NPC_PATCHER_RANGE studs of the rig (§2.3's
-- station-coverage rule), same ceiling/pause/negative-hp guards as M3.
--
-- NPC GUNNER (§3.1, reconciled with the M3 fireGunnerShot seam — ONE
-- pipeline kept): the shot still leaves the muzzle ONLY through
-- CombatService.fireGunnerShot (same cannon, same per-owner reload pool,
-- same arc clamp, same owner cannonTier). M4 adds the §3.1 fire-permission
-- config around it: the gunner re-aims every NPC_GUNNER_FIRE_INTERVAL s,
-- only at a hostile within NPC_GUNNER_RANGE studs of the hull, and pulls
-- the trigger on NPC_GUNNER_HIT_CHANCE of those beats (a missed roll = hold
-- fire that beat; the ball itself still flies real ballistics — the roll
-- gates the trigger, not the flight). CONFLICT FLAGGED: shipped M3 cadence
-- was a 0.5 s aim-check bounded by the shared 1.2 s reload (≈ 1 ball/1.2 s,
-- 100% fire permission); §3.1's "every 4 s at 60%" supersedes it per the
-- locked M4 defaults. NPCs never dig island tasks (§3.3 — the loop's feel
-- is the player's): rigs never touch the DigTreasure path, and they never
-- leave their boat.
--
-- SCOOP-UP (§4): overboard detection is server-side at a 0.5 s beat (§4.1:
-- Swimming state + root Y below the surface + > 60 studs from any island
-- pad). On trigger: Overboard telemetry, a 20 s swim-back window (§4.2 —
-- RECONCILED to the spec value; see the SWIM_BACK_WINDOW note for the M2
-- 25 s story), +50% walkspeed while Overboard, and a "Scoop Up" prompt for
-- humans within 10 studs. Three scoop paths (§4.3): human prompt (0.5 s
-- hold), hull pass within 12 studs at ≤ the boat's own max speed
-- (BoatService.maxSpeedFor), hired-NPC auto-scoop after 2 s within 10 studs
-- of the rescued player's OWN boat (solo parity, §3.3 — one overboard
-- player per crew record, so "one at a time, nearest first" is structural).
-- On any scoop: deck placement, the "RESCUED!" crew banner rides the
-- EXISTING KrakenBanner remote (the M3 museum precedent — server-constant
-- text, no user content, no filtering needed), and human scoopers only
-- receive the +5 scoopTip (ProfileSync STRICTLY before DoubloonDelta, amount
-- = NEW total, source from ProfileData.DOUBLOON_SOURCES). Edge cases per
-- §4.4: kraken "The Pull" needs no special case (the boat is pinned, so
-- path 2 rarely fires; paths 1/3 + the expiry teleport still rescue — the
-- Pull cannot softlock a crew); a scooper going overboard mid-prompt fails
-- the server-side re-validation (prompt state is cancelled with the
-- Overboard clear); multiple overboard players are independent records;
-- a player leaving clears their record; and the whole-crew-overboard
-- fail-safe extends the teleport-aboard to 40 s total regardless of
-- distance. ZERO inventory or doubloon loss on any path — inventory lives
-- in the server-side profile, and the §4.2 dock respawn is a plain
-- LoadCharacter (the M2 §10.3.2 precedent).
-- CLIENT SURFACE (for the CrewHud builder — nothing built here): the swim-
-- back ring is a 20 s countdown + "Overboard!" banner rendered from a
-- CrewRoleState-adjacent note — the window itself is server-enforced; the
-- scoop prompt is a native ProximityPrompt (HoldDuration 0.5, 10 studs) so
-- touch devices get the engine's ≥48 px button — the HUD may add the
-- standard 64×64 px action button driving it via InputHoldBegin/InputHoldEnd
-- (HudController's Board-prompt pattern); the chime on +5 is the DoubloonDelta
-- "scoopTip" add-chime (HudController's verified-add gate).
--
-- WRECK INTERPLAY (M2 §10.3 frozen — documented, not changed): the wreck
-- path's 5 s harbor auto-respawn (BoatService §10.3.2) remains the recovery
-- contract for wreck-launched crew. A wreck victim CAN be scooped inside
-- that window (tip + banner fire; §10.3.1's "swim-back redirected to the
-- harbor spawn" then lands them at the dock at 5 s regardless — zero loss
-- either way). Suppressing the respawn for already-scooped players would
-- need a BoatService↔CrewService seam and is a TUNE candidate, not an M4
-- behavior change to the frozen wreck path.
--
-- Remotes consumed: CrewRoleState (new S→C, degraded without it),
-- DoubloonDelta + KrakenBanner (existing, degraded without them). This
-- module still touches no profile WRITE except the §4.3 scoopTip add, which
-- follows ProfileService's sync-then-delta covenant (§11.3 rule 3); the hire
-- itself remains EconomyService's (§11.1 service map).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

-- script.Parent is the Server folder (Rojo maps src/server/<Name>/init.luau to
-- a ModuleScript inside ServerScriptService.Server), so CombatService is a
-- SIBLING: script.Parent, not script.Parent.Parent (TradeService :25-28).
-- No require cycle: CombatService consumes only Shared + ProfileService, and
-- in main.server.lua's chain it boots before this module (cached either way).
local CombatService = require(script.Parent:WaitForChild("CombatService"))

-- M4 siblings + Shared (main.server.lua order: Profile -> Boat -> ... ->
-- Crew, so both are cached by the time this require runs; neither requires
-- this module — no cycle):
--   * ProfileService: the scoopTip profile read/write + ProfileSync (§4.3),
--     and the crewLevel fact for NpcHired (§3.5).
--   * BoatService: maxSpeedFor — the §4.3 hull-pass gate reads the boat's
--     OWN effective cap (§4.1 stat application), never a hardcoded number.
local ProfileService = require(script.Parent:WaitForChild("ProfileService"))
local BoatService = require(script.Parent:WaitForChild("BoatService"))
local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))
local Telemetry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Telemetry"))
local WorldConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WorldConfig"))

--------------------------------------------------------------------------------
-- Remotes (created ONLY by main.server.lua — CONTRACT §4; bounded waits,
-- warn-and-degrade like MuseumService init.luau:168-189: a missing remote
-- degrades exactly its own path instead of hanging the boot).
--------------------------------------------------------------------------------

local REMOTE_WAIT_TIMEOUT = 30

local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local crewRoleStateRemote = remotesFolder:WaitForChild("CrewRoleState", REMOTE_WAIT_TIMEOUT) :: RemoteEvent?
local doubloonDeltaRemote = remotesFolder:WaitForChild("DoubloonDelta", REMOTE_WAIT_TIMEOUT) :: RemoteEvent?
-- Dedicated overboard/rescue remote (Slice C0): replaces overloading
-- KrakenBanner/EncounterAlert with { overboard, remainingSeconds?, message? }.
local overboardStateRemote = remotesFolder:WaitForChild("OverboardState", REMOTE_WAIT_TIMEOUT) :: RemoteEvent?

if crewRoleStateRemote == nil then
	warn(
		"[CrewService] CrewRoleState missing after "
			.. REMOTE_WAIT_TIMEOUT
			.. "s — the role map is tracked + telemeted server-side only (is the M4 remote row in main.server.lua's REMOTE_NAMES?)"
	)
end
if doubloonDeltaRemote == nil then
	warn("[CrewService] DoubloonDelta missing — scoop tips still persist, but no client chime fires")
end
if overboardStateRemote == nil then
	warn("[CrewService] OverboardState missing — the overboard/rescue HUD notifications are disabled")
end

-- The NPC gunner seam, captured late-bound (EconomyService's
-- (CrewService :: any).spawnHiredCrew idiom): CombatService degrade-returns
-- when the M2 remotes are missing (its warn-and-degrade guard), and in that
-- mode its public seam is absent — the gunners idle instead of erroring the
-- Heartbeat loop. In the normal boot (main.server.lua creates ALL remotes
-- before ANY require) both are always present.
local findHostileTargeting: ((boat: Model) -> BasePart?)? = (CombatService :: any).findHostileTargeting
local fireGunnerShot: ((boat: Model, aim: Vector3) -> boolean)? = (CombatService :: any).fireGunnerShot
if findHostileTargeting == nil or fireGunnerShot == nil then
	warn(
		"[CrewService] CombatService.findHostileTargeting/fireGunnerShot missing (combat degraded) — NPC gunners idle"
	)
end

--------------------------------------------------------------------------------
-- Tunables (feel/config knobs for the playtest)
--------------------------------------------------------------------------------

-- UTC day boundary — the same convention as ProfileService's updateStreak,
-- EconomyService.utcDay and QuestService.utcDay (§9.1; OQ-2).
local function utcDay(): number
	return math.floor(os.time() / 86400)
end

-- Repair loop (M2 task constants — M4 §3.1 supersedes the rate: the NPC
-- patcher repairs at 6 HP/s, the §3.1 table's value and the locked M4
-- default "NPC patcher 6 HP/s vs human 10 HP/s" (M2 shipped 4 — flagged in
-- the header; still weaker than the §2.3 human patcher's 10 HP/s so humans
-- matter). Ceiling, anchor pause and the hullHp <= 0 guard are the M2
-- shipped tuning, kept.
local REPAIR_RATE = 6 -- hull HP per second -- TUNE AT PLAYTEST (§3.1)
-- Scales with the vessel's current tier maxHP (80% ceiling on every tier).
local REPAIR_CEILING_FRACTION = 0.8
local KNOCK_INTERVAL = 1 -- s between hammer knocks while actively repairing
-- §2.3/§3.1 station coverage: the patcher repairs only within this many
-- studs of its rig (the "nearest breach within 20 studs" gate — trivially
-- true for a rig welded to the hull it repairs, load-bearing if breach
-- geometry ever lands off-station).
local NPC_PATCHER_RANGE = 20 -- studs -- TUNE AT PLAYTEST (§3.1)

-- Hammer knock (AUDIO-PACK §1 has no hammer cue; soft generic knock per the
-- M2 ask — the pack's recorded wood-impact alternate, "Wood Hits Board Impacts
-- On Fence Post 7", 0.50 s measured, ProSoundEffects licensed partner).
local SOUND_KNOCK = "rbxassetid://9120888980"
local KNOCK_VOLUME = 0.35 -- soft (AUDIO-PACK §2.4 mix-headroom discipline)
local KNOCK_ROLLOFF_MODE = Enum.RollOffMode.Inverse -- 3D at the patcher (AUDIO-PACK §2.3)
local KNOCK_MIN_DISTANCE = 8 -- TUNE HERE AT PLAYTEST
local KNOCK_MAX_DISTANCE = 60 -- TUNE HERE AT PLAYTEST
local KNOCK_PITCH_JITTER = 0.05 -- per-play variation, AUDIO-PACK §2.2 rapid re-trigger rule

-- Crew rig (greybox blocky humanoid; SPEC-M2 §9.4 station = aft-port, M3 adds
-- the §4.4 gunner at aft-starboard). Hull-local axes: BoatService's BOAT_YAW
-- lays the 14-stud hull length along world Z with the bow at -Z, so hull-local
-- +X = bow, -X = stern, and world port (-X) = hull-local -Z.
local PATCHER_MODEL_NAME = "CrewPatcher" -- KEEP STABLE (client-facing, M2)
local GUNNER_MODEL_NAME = "CrewGunner" -- KEEP STABLE (client-facing, new)
local PATCHER_DISPLAY_NAME = "Patcher"
local GUNNER_DISPLAY_NAME = "Gunner"
local LEG_WIDTH = 1
local LEG_HEIGHT = 2
local TORSO_WIDTH = 2
local TORSO_HEIGHT = 2
local ARM_WIDTH = 1
local ARM_LENGTH = 2
local HEAD_SIZE = 1.2
local ARM_RAISE_DEG = 110 -- right arm swung forward-up holding the hammer (idle pose)
local PATCHER_TORSO_COLOR = Color3.fromRGB(40, 84, 96) -- deep teal sailcloth
local GUNNER_TORSO_COLOR = Color3.fromRGB(96, 62, 40) -- gunpowder brown (M3 accent, TUNE)
local CREW_SKIN_COLOR = Color3.fromRGB(214, 171, 121) -- tan
local CREW_LEG_COLOR = Color3.fromRGB(72, 70, 68) -- ash
local PATCHER_HAMMER_COLOR = Color3.fromRGB(96, 66, 42) -- dark wood
-- Station spacing for the rescaled 28x10 hull: one rig per ladder slot,
-- staggered stern-ward along hull-local X; patchers on port (-Z), gunners on
-- starboard (+Z). Keeps up to 4 rigs/side cleanly inside the ±14x±5 deck.
local CREW_STATION_BASE = Vector3.new(-6, 0, -3.5)
local CREW_STATION_SPACING = 2.5 -- studs between same-role rigs

-- NPC gunner fire cadence (§3.1, RECONCILED — see the header conflict flag):
-- the gunner re-aims every NPC_GUNNER_FIRE_INTERVAL seconds, fires only at a
-- hostile within NPC_GUNNER_RANGE studs, and pulls the trigger on
-- NPC_GUNNER_HIT_CHANCE of those beats. The shot itself is still gated
-- inside CombatService.fireGunnerShot by the SAME per-owner reload cooldown
-- as player shots (one physical cannon) — this config only decides when the
-- NPC attempts the (already-validated) shot; the ball flies real ballistics
-- either way. Shipped M3 cadence was 0.5 s (≈ 1 ball/1.2 s at 100% fire
-- permission); §3.1's "every 4 s at 60% hit chance, 300 studs" supersedes.
local NPC_GUNNER_FIRE_INTERVAL = 4 -- s -- TUNE AT PLAYTEST (§3.1)
local NPC_GUNNER_HIT_CHANCE = 0.6 -- fraction of beats that fire -- TUNE AT PLAYTEST (§3.1)
local NPC_GUNNER_RANGE = 300 -- studs -- TUNE AT PLAYTEST (§3.1)

-- Input sanity cap on spawnHiredCrew's composition (the §4.4 ladder tops out
-- at roster 5; a hostile or buggy caller cannot stack a hull with NPCs).
local CREW_MAX_NPCS = 8

-- States the frozen rig must never enter (PlatformStand parks it in Physics;
-- this keeps the disabled set explicit instead of relying on one flag).
local FROZEN_HUMANOID_STATES: { Enum.HumanoidStateType } = {
	Enum.HumanoidStateType.Jumping,
	Enum.HumanoidStateType.Climbing,
	Enum.HumanoidStateType.Swimming,
	Enum.HumanoidStateType.Freefall,
	Enum.HumanoidStateType.FallingDown,
	Enum.HumanoidStateType.GettingUp,
	Enum.HumanoidStateType.Ragdoll,
	Enum.HumanoidStateType.Seated,
}

--------------------------------------------------------------------------------
-- M4 tunables (SPEC-M4-M5-LiveOps §2/§3/§4 — TUNE HERE AT PLAYTEST)
--------------------------------------------------------------------------------

-- §2.2 role state: the seat tag the boat builder stamps on every role seat
-- (BoatService ROLE_SEAT_TAG — KEEP STABLE, cross-file binding contract),
-- plus the role each per-seat tag maps to. Tags are the PROTOCOL §5.4
-- binding; names are BoatService's to set, this table to read.
local ROLE_SEAT_TAG = "RoleSeat"
local ROLE_BY_TAG: { [string]: string } = table.freeze({
	RoleSeatDriver = "Driver",
	RoleSeatGunner = "Gunner",
	RoleSeatPatcher = "Patcher",
	RoleSeatPassenger = "Passenger",
})

-- §2.2 step 6 / §3.4: seconds a Patcher/Gunner role seat stays empty before
-- a hired NPC of that role mans it (logical occupancy — see the header
-- greybox note). A human boarding cancels the fill AND yields the seat back.
local NPC_FILL_DELAY = 5 -- s -- TUNE AT PLAYTEST (§2.2 step 6)

-- §4.1 overboard trigger: the server check runs at a 0.5 s beat; a player is
-- Overboard when Swimming, below the water surface (water top Y = 0,
-- CONTRACT §2), and further than 60 studs from every island pad (dipping
-- near shore is not "overboard").
local CREW_BEAT_INTERVAL = 0.5 -- s -- TUNE AT PLAYTEST (§4.1)
local OVERBOARD_MIN_DEPTH_Y = -1.0 -- studs -- TUNE AT PLAYTEST (§4.1)
local OVERBOARD_PAD_DISTANCE = 60 -- studs -- TUNE AT PLAYTEST (§4.1)

-- §4.1 cause attribution: knockback = the M2 ragdoll signature
-- (PlatformStand) is live at detection; "fell" = the player was aboard (or
-- on their own deck) within this many seconds before going in; anything
-- else is "unknown". Pure telemetry labeling — the mechanics never branch
-- on the cause. TUNE AT PLAYTEST.
local FELL_PROVENANCE_WINDOW = 10 -- s -- TUNE AT PLAYTEST

-- §4.2 swim-back window: 20 s (TUNE AT PLAYTEST — the locked M4 default).
-- RECONCILIATION FLAGGED: SPEC-M2 §10.2 pins the timer at 25 s, but the
-- shipped M2 code never implemented it (BoatService's §10.3.1 comment states
-- this verbatim) and no HUD ring exists in HudController — so there is no
-- shipped value to preserve and §4.2's 20 s lands cleanly; the M2 spec
-- stays 25 s until its owner reconciles.
local SWIM_BACK_WINDOW = 20 -- s -- TUNE AT PLAYTEST (§4.2)
-- +50% walkspeed while Overboard (§4.2) — swim speed derives from
-- WalkSpeed, so the boost applies in water too. Restored exactly on clear.
local SWIM_SPEED_MULT = 1.5 -- TUNE AT PLAYTEST (§4.2)
-- §4.2 expiry: teleport aboard when the boat is within this range; else a
-- plain dock respawn — zero inventory or doubloon loss (the profile owns
-- both; the M2 §10.3.2 LoadCharacter precedent).
local EXPIRY_TELEPORT_RANGE = 150 -- studs -- TUNE AT PLAYTEST (§4.2)
-- §4.4 whole-crew-overboard fail-safe: with nobody left aboard the boat,
-- the expiry teleport targets the boat REGARDLESS of distance after this
-- many seconds total (fail-safe against the 20 s window being too tight).
local WHOLE_CREW_FAILSAFE = 40 -- s total -- TUNE AT PLAYTEST (§4.4)
-- "Aboard" for the fail-safe check: a human seated in any role seat of the
-- boat, or standing on deck within this radius of the hull center, above
-- the waterline. TUNE AT PLAYTEST.
local DECK_ABSENCE_RADIUS = 15 -- studs -- TUNE AT PLAYTEST

-- §4.3 scoop paths. Human prompt: within 10 studs, 0.5 s hold (the native
-- ProximityPrompt renders the ≥48 px touch button; CrewHud may add the
-- standard 64×64 action button on top — header note). Hull pass: any hull
-- within 12 studs moving at ≤ its OWN max speed (BoatService.maxSpeedFor —
-- CONTRACT §3.4's "8 studs/s" figure is stale; OQ-13 locked tier 1 at 11 and
-- higher tiers are faster). NPC auto-scoop: after 2 s within 10 studs of the
-- rescued player's own boat (solo parity — NPCs cannot leave their hull).
local SCOOP_PROMPT_DISTANCE = 10 -- studs -- TUNE AT PLAYTEST (§4.3)
local SCOOP_PROMPT_HOLD = 0.5 -- s -- TUNE AT PLAYTEST (§4.3)
local HULL_PASS_SCOOP_DISTANCE = 12 -- studs -- TUNE AT PLAYTEST (§4.3)
local NPC_SCOOP_DELAY = 2 -- s -- TUNE AT PLAYTEST (§4.3)
local NPC_SCOOP_DISTANCE = 10 -- studs -- TUNE AT PLAYTEST (§4.3)

-- §4.3 Good-Samaritan tip: flat +5 doubloons to HUMAN scoopers only (NPCs
-- don't earn wages twice) — open question §18 Q10 taken at the spec default.
-- The DoubloonDelta source is the canonical constant, never a raw string.
local SCOOP_TIP_DOUBLOONS = 5 -- TUNE AT PLAYTEST (§4.3; §18 Q10)
local RESCUED_BANNER_TEXT = "RESCUED!" -- server constant, no user content

-- Island shorelines come from the shared frozen WorldConfig.ISLAND_SHORELINES
-- (single source of truth across BoatService, CombatService, KrakenService,
-- CrewService, IslandService).

--------------------------------------------------------------------------------
-- Types + state
--------------------------------------------------------------------------------

type CrewKind = "patcher" | "gunner"

type CrewRig = {
	kind: CrewKind,
	model: Model,
	hull: BasePart,
	boat: Model,
	knockSound: Sound?, -- patchers only
	knockAcc: number, -- seconds of active repair since the last knock
	fireAcc: number, -- seconds since the gunner's last aim attempt
	npcId: string, -- §3.4 identity in the CrewRoleState map (assigned at spawn)
}

type CrewRecord = {
	ownerUserId: number,
	hiredDay: number, -- UTC day the wage hire was committed (§4.4 step 5)
	rigs: { CrewRig },
	connections: { RBXScriptConnection },
}

-- Closed enums pinned locally to Telemetry/Types.luau (BoatService's
-- WreckCause idiom, init.luau:1075) — the Shared file owns the canonical
-- union; these mirror it for strict typing at the call sites.
type CrewRole = "Driver" | "Gunner" | "Patcher" | "Passenger" -- Types.luau:70
type OverboardCause = "knockback" | "fell" | "unknown" -- Types.luau:72

-- One tracked role seat (§2.2): the tag-derived role, the replication id,
-- the NPC logically manning it (§3.4 — nil when a human holds it or it is
-- empty), and the empty-since clock that arms the §2.2 step 6 backfill.
type SeatRoleRecord = {
	role: CrewRole,
	seatId: string,
	npcId: string?,
	emptySince: number?,
	connection: RBXScriptConnection,
}

-- One overboard player (§4): the swim-back window state, the walkspeed
-- boost to restore, the human scoop prompt, and the pending NPC-scoop
-- beat. Per-player records — §4.4's "each tracked independently".
type OverboardRecord = {
	player: Player,
	character: Model,
	humanoid: Humanoid,
	root: BasePart,
	baseWalkSpeed: number,
	cause: OverboardCause,
	overboardAt: number, -- os.clock() seconds (the window clock)
	prompt: ProximityPrompt?,
	npcScoopAt: number?, -- os.clock() deadline of the pending NPC scoop
	connections: { RBXScriptConnection },
}

-- UserId-keyed so we never hold Player references after leave (IslandService
-- pattern). One hired crew per player: the day's wage hire replaces the
-- previous composition idempotently (EconomyService's paidThroughDay guard
-- makes the double-call unreachable; despawn-first is defense-in-depth).
local crewByUserId: { [number]: CrewRecord } = {}

-- §2.2 role state: every live role seat tagged by the boat builder, keyed by
-- the seat instance. Seats register via the CollectionService tag signal
-- (boats are built per join, so tags appear after boot) and are pruned when
-- their boat leaves the DataModel.
local seatRoles: { [Seat]: SeatRoleRecord } = {}

-- §4 overboard state, UserId-keyed (never hold stale Player refs — the
-- record's player field is cleared with the record on leave).
local overboard: { [number]: OverboardRecord } = {}

-- §4.1 cause attribution: the last os.clock() each player was seen aboard
-- (seated in a role seat or standing on their own deck).
local lastAboardAt: { [number]: number } = {}

-- §12.3 CrewJoined dedup: one event per player per session (the Telemetry
-- header's once-per-player-guard idiom lives in the emitting service);
-- cleared on leave with the rest of the per-player state.
local crewJoinedFired: { [number]: boolean } = {}

local rng = Random.new()

--------------------------------------------------------------------------------
-- Lookup helpers
--------------------------------------------------------------------------------

-- The contract names boats exactly "PlayerBoat_<userId>" (BoatService :330)
-- and tags the model "PlayerBoat" (:350). BoatService's boatsByUserId map is
-- module-private, so boats are resolved through that public name + tag seam.
local function findPlayerBoatModel(player: Player): Model?
	local boat = workspace:FindFirstChild("PlayerBoat_" .. tostring(player.UserId))
	if boat == nil or not boat:IsA("Model") then
		return nil
	end
	if not CollectionService:HasTag(boat, "PlayerBoat") then
		return nil
	end
	return boat
end

local function findHull(boat: Model): BasePart?
	local hull = boat:FindFirstChild("Hull")
	if hull ~= nil and hull:IsA("BasePart") then
		return hull
	end
	return nil
end

-- The contract names boats exactly "PlayerBoat_<userId>" (BoatService :330;
-- CombatService boatOwnerUserId :931 is the same parse) — the owner id is
-- read from the name, never from a client.
local function boatOwnerUserId(boat: Model): number?
	return tonumber(string.match(boat.Name, "^PlayerBoat_(%d+)$"))
end

-- §4.1: horizontal distance from the nearest island shoreline (0 inside a rect).
local function horizontalPadDistance(position: Vector3): number
	local nearest = math.huge
	for _, shore in WorldConfig.ISLAND_SHORELINES do
		local distance = WorldConfig.distanceToShore(position, shore)
		if distance < nearest then
			nearest = distance
		end
	end
	return nearest
end

-- The humans "aboard" `boat` (the §4.4 definition — seated in any of the
-- boat's role seats, or standing on deck above the waterline within
-- DECK_ABSENCE_RADIUS of the hull center), as DISTINCT UserIds. Humans only:
-- NPCs never sit (§3.4) and the deck walk iterates Players, so this is the
-- ≥2-real-humans count the squad gate and §12.3 CrewJoined need. Defined
-- here so both `onSeatOccupantChanged` (CrewJoined) and `hasHumanAboard`
-- (§4.4 fail-safe) read ONE definition of aboard.
local function humansAboardUserIds(boat: Model): { number }
	local userIds: { number } = {}
	local seen: { [number]: boolean } = {}
	for seat, seatRecord in seatRoles do
		if seatRecord == nil or seat.Parent ~= boat then
			continue
		end
		local occupant = seat.Occupant
		if occupant ~= nil then
			local character = occupant.Parent
			local player = if character ~= nil then Players:GetPlayerFromCharacter(character) else nil
			if player ~= nil and not seen[player.UserId] then
				seen[player.UserId] = true
				table.insert(userIds, player.UserId)
			end
		end
	end
	local hull = findHull(boat)
	if hull ~= nil then
		for _, player in Players:GetPlayers() do
			if seen[player.UserId] then
				continue -- already counted in a role seat
			end
			local character = player.Character
			local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
			if
				root ~= nil
				and root:IsA("BasePart")
				and root.Position.Y > 0.5 -- above the waterline: on deck, not swimming
				and (root.Position - hull.Position).Magnitude <= DECK_ABSENCE_RADIUS
			then
				seen[player.UserId] = true
				table.insert(userIds, player.UserId)
			end
		end
	end
	return userIds
end

--------------------------------------------------------------------------------
-- §2.2 Role state: seat→role binding via the builder's CollectionService
-- tags, server-side Occupant listening, and the one CrewRoleState S→C payload
-- (shape documented in the header for the integrator's remote). Roles are
-- server-assigned fact — nothing here reads a client claim (PROTOCOL §5.1).
--------------------------------------------------------------------------------

local function roleOfSeat(seat: Instance): CrewRole?
	for tag, role in ROLE_BY_TAG do
		if CollectionService:HasTag(seat, tag) then
			return role :: CrewRole
		end
	end
	return nil
end

-- The §2.2 replication event: the FULL seat→occupant map on every change
-- (§2.2 step 3 — one event, no deltas; clients render from it). Degraded
-- mode (remote missing at boot): state stays current server-side, the
-- telemetry below still fires, nothing replicates.
local function broadcastRoleState()
	local remote = crewRoleStateRemote
	if remote == nil then
		return
	end
	local seatsPayload: { { [string]: any } } = {}
	for seat, seatRecord in seatRoles do
		if seat.Parent == nil then
			continue -- destroyed with its boat; the beat prunes the record
		end
		local entry: { [string]: any } = {
			seatId = seatRecord.seatId,
			role = seatRecord.role,
			occupantUserId = nil,
			occupantNpcId = seatRecord.npcId,
		}
		local occupant = seat.Occupant
		if occupant ~= nil then
			local character = occupant.Parent
			local player = if character ~= nil then Players:GetPlayerFromCharacter(character) else nil
			if player ~= nil then
				entry.occupantUserId = player.UserId
				entry.occupantNpcId = nil -- a seated human outranks any NPC fill
			end
		end
		table.insert(seatsPayload, entry)
	end
	remote:FireAllClients(seatsPayload)
end

-- Occupancy is the role assignment (§2.2 step 2): on a human sitting, their
-- session role becomes the seat's tag and RoleChanged fires (§2.8); on a
-- human vacating, the fill window arms. NPC rigs never seat:Sit (frozen),
-- so Occupant is always a human or nil — the §3.4 logical fill writes
-- npcId directly, never through this handler.
local function onSeatOccupantChanged(seat: Seat)
	local seatRecord = seatRoles[seat]
	if seatRecord == nil then
		return
	end
	local occupant = seat.Occupant
	if occupant == nil then
		seatRecord.emptySince = os.clock() -- arms the §2.2 step 6 backfill
		broadcastRoleState()
		return
	end
	local character = occupant.Parent
	local player = if character ~= nil then Players:GetPlayerFromCharacter(character) else nil
	if player == nil then
		return -- non-human occupant: inert (NPCs never physically sit)
	end
	seatRecord.npcId = nil -- §3.4: the human takes the seat, the NPC yields
	seatRecord.emptySince = nil
	Telemetry.push(Telemetry.newRoleChanged(player.UserId, seatRecord.role :: any, false))
	-- §12.3 CrewJoined (SPEC-M5 §1.4 "crewSize ≥ 2, size after join"; the §5.6
	-- step 2 exit test has it fire for EACH player): a human seating on a boat
	-- that carries ≥ 2 humans is the crew moment — every human aboard gets one
	-- envelope keyed to their own UserId with the server-counted size after
	-- this join (counted seat/deck fact, never a client claim, PROTOCOL §5.1).
	-- Once per player per session (crewJoinedFired, cleared on leave) so
	-- re-seating never spams the funnel.
	local boat = seat.Parent
	if boat ~= nil and boat:IsA("Model") then
		local aboardUserIds = humansAboardUserIds(boat)
		if #aboardUserIds >= 2 then
			for _, aboardUserId in aboardUserIds do
				if not crewJoinedFired[aboardUserId] then
					crewJoinedFired[aboardUserId] = true
					Telemetry.push(Telemetry.newCrewJoined(aboardUserId, #aboardUserIds))
				end
			end
		end
	end
	broadcastRoleState()
end

local function registerSeat(seat: Instance)
	if not seat:IsA("Seat") then
		return
	end
	local seatSeat = seat :: Seat
	if seatRoles[seatSeat] ~= nil then
		return
	end
	local role = roleOfSeat(seat)
	if role == nil then
		return -- "RoleSeat" without a role tag: builder contract broken, skip
	end
	local boat = seatSeat.Parent
	local boatName = if boat ~= nil and boat:IsA("Model") then boat.Name else "Boat"
	seatRoles[seatSeat] = {
		role = role,
		seatId = boatName .. "/" .. seatSeat.Name,
		npcId = nil,
		emptySince = nil,
		connection = seatSeat:GetPropertyChangedSignal("Occupant"):Connect(function()
			onSeatOccupantChanged(seatSeat)
		end),
	}
	onSeatOccupantChanged(seatSeat) -- a tagged seat may already be occupied
end

-- "Could take it" guard (§2.2 step 6): any human seated anywhere on this
-- boat blocks the NPC backfill — a seated crewmate is positioned to hop
-- seats, so the NPC stays at its station until nobody is seated.
local function anyHumanSeated(boat: Model): boolean
	for seat, seatRecord in seatRoles do
		if seatRecord == nil or seat.Parent ~= boat then
			continue
		end
		local occupant = seat.Occupant
		if occupant ~= nil then
			local character = occupant.Parent
			if character ~= nil and Players:GetPlayerFromCharacter(character) ~= nil then
				return true
			end
		end
	end
	return false
end

-- §4.4 fail-safe "whole crew overboard, boat adrift": nobody aboard = no
-- human in any role seat AND no human standing on deck (above the waterline,
-- within DECK_ABSENCE_RADIUS of the hull center). Reads the same aboard
-- definition as the §12.3 CrewJoined emitter (humansAboardUserIds).
local function hasHumanAboard(boat: Model): boolean
	return #humansAboardUserIds(boat) > 0
end

--------------------------------------------------------------------------------
-- Crew rig (the M2 buildPatcher generalized over the §4.4 roles; every part
-- is Massless + CanCollide false and the humanoid is frozen exactly as M2)
--------------------------------------------------------------------------------

local function makePart(name: string, size: Vector3, cf: CFrame, color: Color3, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cf
	part.Color = color
	part.Massless = true -- the hull's buoyancy spring must not feel the rig
	part.CanCollide = false -- no physics fighting with seats/players
	part.CanQuery = false -- never a raycast target (cannon sweeps, prompts)
	part.CanTouch = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function weldTo(a: BasePart, b: BasePart)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = a
	weld.Part1 = b
	weld.Parent = b
end

-- Builds one crew humanoid at the hull-local station and returns
-- (model, knockSound?). The model is NOT yet parented — the spawner wires the
-- cleanup connections first, then parents it under the boat Model so a boat
-- despawn takes the rigs with it (SPEC-M2 §9.4). WeldConstraints lock the
-- relative CFrames below when the model enters the DataModel, exactly like
-- BoatService's rig assembly. Feet on the deck (hull-local deck top =
-- Size.Y / 2); root shares the torso band (R6 convention).
local function buildCrewRig(kind: CrewKind, hull: BasePart, slotIndex: number): (Model, Sound?)
	local isPatcher = kind == "patcher"
	local torsoColor = if isPatcher then PATCHER_TORSO_COLOR else GUNNER_TORSO_COLOR
	local displayName = if isPatcher then PATCHER_DISPLAY_NAME else GUNNER_DISPLAY_NAME
	local stationZ = if isPatcher then CREW_STATION_BASE.Z else -CREW_STATION_BASE.Z -- port vs starboard
	local stationX = CREW_STATION_BASE.X - (slotIndex - 1) * CREW_STATION_SPACING

	local model = Instance.new("Model")
	model.Name = if isPatcher then PATCHER_MODEL_NAME else GUNNER_MODEL_NAME

	local rootY = hull.Size.Y / 2 + LEG_HEIGHT + TORSO_HEIGHT / 2
	local rootCF = hull.CFrame * CFrame.new(stationX, rootY, stationZ) * CFrame.Angles(0, -math.pi / 2, 0) -- face the bow (hull-local +X)

	local root = makePart("HumanoidRootPart", Vector3.new(TORSO_WIDTH, TORSO_HEIGHT, 1), rootCF, torsoColor, model)
	root.Transparency = 1

	local torso = makePart("Torso", Vector3.new(TORSO_WIDTH, TORSO_HEIGHT, 1), rootCF, torsoColor, model)

	local head = makePart(
		"Head",
		Vector3.new(HEAD_SIZE, HEAD_SIZE, HEAD_SIZE),
		rootCF * CFrame.new(0, TORSO_HEIGHT / 2 + HEAD_SIZE / 2, 0),
		CREW_SKIN_COLOR,
		model
	)

	local leftArm = makePart(
		"LeftArm",
		Vector3.new(ARM_WIDTH, ARM_LENGTH, 1),
		rootCF * CFrame.new(-((TORSO_WIDTH + ARM_WIDTH) / 2), 0, 0),
		CREW_SKIN_COLOR,
		model
	)

	local rightArm = makePart(
		"RightArm",
		Vector3.new(ARM_WIDTH, ARM_LENGTH, 1),
		rootCF * CFrame.new((TORSO_WIDTH + ARM_WIDTH) / 2, 0, 0) * CFrame.Angles(math.rad(ARM_RAISE_DEG), 0, 0),
		CREW_SKIN_COLOR,
		model
	)

	-- Patchers hold the hammer; gunners hold the raised arm bare (the stern
	-- cannon itself is BoatService's mount — the rig is dressing, the shot is
	-- CombatService's pipeline).
	local hammer: Part? = nil
	if isPatcher then
		hammer = makePart(
			"Hammer",
			Vector3.new(0.5, 0.5, 1.6),
			rightArm.CFrame * CFrame.new(0, -(ARM_LENGTH / 2 + 0.3), 0) * CFrame.Angles(0, 0, math.rad(90)),
			PATCHER_HAMMER_COLOR,
			model
		)
		hammer.Material = Enum.Material.Wood
	end

	local legOffsetY = -(TORSO_HEIGHT / 2 + LEG_HEIGHT / 2)
	local leftLeg = makePart(
		"LeftLeg",
		Vector3.new(LEG_WIDTH, LEG_HEIGHT, 1),
		rootCF * CFrame.new(-LEG_WIDTH / 2, legOffsetY, 0),
		CREW_LEG_COLOR,
		model
	)
	local rightLeg = makePart(
		"RightLeg",
		Vector3.new(LEG_WIDTH, LEG_HEIGHT, 1),
		rootCF * CFrame.new(LEG_WIDTH / 2, legOffsetY, 0),
		CREW_LEG_COLOR,
		model
	)

	weldTo(hull, root) -- the one hull attachment: everything else hangs off root
	weldTo(root, torso)
	weldTo(root, head)
	weldTo(root, leftArm)
	weldTo(root, rightArm)
	weldTo(root, leftLeg)
	weldTo(root, rightLeg)
	if hammer ~= nil then
		weldTo(rightArm, hammer)
	end

	model.PrimaryPart = root

	-- Frozen display humanoid (no AI, no balance forces, no death physics —
	-- cleanup is explicit Destroy). RequiresNeck false: this rig is welded,
	-- it has no Neck Motor6D, and a default Humanoid would instantly die.
	local humanoid = Instance.new("Humanoid")
	humanoid.MaxHealth = 100
	humanoid.Health = 100
	humanoid.DisplayName = displayName
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.RequiresNeck = false
	humanoid.PlatformStand = true -- no upright/balance forces: the welds own the pose
	humanoid.AutoRotate = false
	humanoid.BreakJointsOnDeath = false
	for _, state in FROZEN_HUMANOID_STATES do
		humanoid:SetStateEnabled(state, false)
	end
	humanoid.Parent = model

	-- 3D hammer-knock emitter on the torso (AUDIO-PACK §2.3 placement).
	local knockSound: Sound? = nil
	if isPatcher then
		local sound = Instance.new("Sound")
		sound.Name = "Knock"
		sound.SoundId = SOUND_KNOCK
		sound.Volume = KNOCK_VOLUME
		sound.RollOffMode = KNOCK_ROLLOFF_MODE
		sound.RollOffMinDistance = KNOCK_MIN_DISTANCE
		sound.RollOffMaxDistance = KNOCK_MAX_DISTANCE
		sound.Looped = false
		sound.Parent = torso
		knockSound = sound
	end

	return model, knockSound
end

--------------------------------------------------------------------------------
-- Crew lifecycle
--------------------------------------------------------------------------------

local function despawnCrew(userId: number)
	local record = crewByUserId[userId]
	if record == nil then
		return
	end
	crewByUserId[userId] = nil
	for _, connection in record.connections do
		connection:Disconnect()
	end
	-- §3.4 cleanup: release any role seat this crew's rigs held (logical
	-- occupancy dies with the hire — day rollover, owner leave, owner death,
	-- or the boat leaving the DataModel), then replicate the emptied seats.
	local released = false
	for _, rig in record.rigs do
		for _, seatRecord in seatRoles do
			if seatRecord.npcId == rig.npcId then
				seatRecord.npcId = nil
				released = true
			end
		end
		rig.model:Destroy()
	end
	if released then
		broadcastRoleState()
	end
end

local function playKnock(rig: CrewRig)
	local sound = rig.knockSound
	if sound == nil then
		return
	end
	sound.PlaybackSpeed = 1 + rng:NextNumber(-KNOCK_PITCH_JITTER, KNOCK_PITCH_JITTER)
	sound:Play()
end

--------------------------------------------------------------------------------
-- Public surface (declared BEFORE spawnHiredCrew so the §11.2-documented
-- signature is on the frozen table when EconomyService's late-bound
-- (CrewService :: any).spawnHiredCrew read fires).
--------------------------------------------------------------------------------

local CrewService = {}

--------------------------------------------------------------------------------
-- spawnHiredCrew — the integrator-exposed seam EconomyService.commitHireCrewDay
-- calls (§4.4 step 3) after the wage commit (ProfileSync -> DoubloonDelta ->
-- WagePaid are already done; this seam's failure must never read as a purchase
-- failure, which is why the caller wraps it in pcall). Fails silent with a
-- warn when the boat is missing — the wage stays committed (§4.4 step 4 is
-- already fired), and the crew simply is not aboard (TUNE: a bounded retry).
--------------------------------------------------------------------------------

function CrewService.spawnHiredCrew(player: Player, patchers: number, gunners: number)
	-- Payload sanity (server-internal call, but never trust a count blindly):
	-- non-negative integers, at least one NPC, bounded composition.
	if
		type(patchers) ~= "number"
		or type(gunners) ~= "number"
		or patchers % 1 ~= 0
		or gunners % 1 ~= 0
		or patchers < 0
		or gunners < 0
		or patchers + gunners < 1
		or patchers + gunners > CREW_MAX_NPCS
	then
		return
	end
	if player.Parent == nil then
		return -- left mid-hire: nothing to crew
	end

	-- Idempotent replace (§4.4: one hired composition per player per day).
	despawnCrew(player.UserId)

	local boat = findPlayerBoatModel(player)
	if boat == nil then
		warn(
			"[CrewService] spawnHiredCrew: no PlayerBoat_"
				.. tostring(player.UserId)
				.. " — wage committed, NPCs not spawned"
		)
		return
	end
	local hull = findHull(boat)
	if hull == nil then
		warn("[CrewService] spawnHiredCrew: boat has no Hull part — wage committed, NPCs not spawned")
		return
	end

	local record: CrewRecord = {
		ownerUserId = player.UserId,
		hiredDay = utcDay(),
		rigs = {},
		connections = {},
	}

	-- §3.5 NpcHired payload facts: crewLevel is the profile FACT the roster
	-- derives from (EconomyService reads the same field in commitHireCrewDay);
	-- fee is THIS NPC's M3 §4.4 day-wage, read from the frozen DAY_WAGES
	-- constant — never a raw number (M4 defines no prices, §3.1). A missing
	-- profile skips the telemetry fail-silent (crew still spawns).
	local profile = ProfileService.getProfile(player)
	local crewLevel: number? = nil
	if profile ~= nil then
		local level = profile.upgrades.crewLevel
		if type(level) == "number" and (level :: number) >= 1 then
			crewLevel = level
		end
	end

	for index = 1, patchers do
		local model, knockSound = buildCrewRig("patcher", hull, index)
		local npcId = "npc:" .. tostring(player.UserId) .. ":patcher:" .. tostring(index)
		table.insert(record.rigs, {
			kind = "patcher",
			model = model,
			hull = hull,
			boat = boat,
			knockSound = knockSound,
			knockAcc = 0,
			fireAcc = 0,
			npcId = npcId,
		})
		-- §3.5: one NpcHired per NPC, from the M3 hire flow (this seam IS the
		-- hire flow's spawn step — EconomyService.commitHireCrewDay calls it
		-- after its own ProfileSync -> DoubloonDelta("wage") -> WagePaid, so
		-- the ordering covenant is EconomyService's and holds).
		if crewLevel ~= nil then
			Telemetry.push(
				Telemetry.newNpcHired(
					player.UserId,
					"Patcher" :: any,
					ProfileData.DAY_WAGES.patcher,
					crewLevel :: number
				)
			)
		end
	end
	for index = 1, gunners do
		local model, knockSound = buildCrewRig("gunner", hull, index)
		local npcId = "npc:" .. tostring(player.UserId) .. ":gunner:" .. tostring(index)
		table.insert(record.rigs, {
			kind = "gunner",
			model = model,
			hull = hull,
			boat = boat,
			knockSound = knockSound,
			knockAcc = 0,
			fireAcc = rng:NextNumber(0, NPC_GUNNER_FIRE_INTERVAL), -- desync multi-gunners
			npcId = npcId,
		})
		if crewLevel ~= nil then
			Telemetry.push(
				Telemetry.newNpcHired(player.UserId, "Gunner" :: any, ProfileData.DAY_WAGES.gunner, crewLevel :: number)
			)
		end
	end

	-- Boat removal (wreck path or owner leave): the welds cannot outlive the
	-- hull — drop the whole record with it (SPEC-M2 §9.4, kept from M2).
	table.insert(
		record.connections,
		hull.AncestryChanged:Connect(function()
			if not hull:IsDescendantOf(game) then
				despawnCrew(player.UserId)
			end
		end)
	)

	-- Owner death is a cleanup trigger (M2 behavior kept verbatim; the crew
	-- does not re-embark — §4.4's answer is the next day's wage hire).
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid ~= nil then
		table.insert(
			record.connections,
			humanoid.Died:Connect(function()
				despawnCrew(player.UserId)
			end)
		)
	end

	crewByUserId[player.UserId] = record

	-- Parent LAST: a despawn between record insertion and parenting cannot
	-- leak a rig (the record's models are destroyed by despawnCrew either way).
	for _, rig in record.rigs do
		rig.model.Parent = boat
	end
end

--------------------------------------------------------------------------------
-- Per-beat behavior: §4.4 step 5 rollover despawn, the M2 patcher repair loop
-- (M4 retunes the RATE to §3.1's 6 HP/s — see the tunables; ceiling 80,
-- anchor pause, and the hullHp <= 0 guard are the shipped M2 tuning, kept
-- verbatim — the wreck path owns hullHp <= 0, SPEC-M2 §10.3; the knock rides
-- the same gate so a paused patcher is silent), and the §4.4 NPC gunner
-- (mans the stern cannon at hostiles through CombatService.fireGunnerShot —
-- the SAME validation as a player shot minus the seat requirement; the
-- shared per-owner cooldown means the NPC can never out-fire a seated player
-- on the one physical cannon; M4 wraps the seam in the §3.1 range +
-- hit-chance + interval fire-permission config).
--------------------------------------------------------------------------------

local function stepPatchers(rig: CrewRig, dt: number)
	local hull = rig.hull
	if hull.Parent == nil then
		return
	end
	if hull.Anchored then
		rig.knockAcc = 0
		return
	end
	local hullHp = hull:GetAttribute("hullHp")
	local maxHp = hull:GetAttribute("maxHp")
	if typeof(hullHp) ~= "number" or typeof(maxHp) ~= "number" then
		return -- boat not built to the contract's attribute seam: fail closed
	end
	if hullHp <= 0 or hullHp >= maxHp * REPAIR_CEILING_FRACTION then
		rig.knockAcc = 0
		return
	end
	-- §3.1 "nearest breach within 20 studs": the patcher repairs only within
	-- NPC_PATCHER_RANGE of its rig (§2.3 station coverage). The rig is welded
	-- to the hull it repairs, so this holds by construction today — it stays
	-- as the contract for the seat-filled/standing cases and any future
	-- off-station breach geometry.
	local rigRoot = rig.model.PrimaryPart
	if rigRoot == nil or (rigRoot.Position - hull.Position).Magnitude > NPC_PATCHER_RANGE then
		rig.knockAcc = 0
		return
	end
	local repairCeiling = maxHp * REPAIR_CEILING_FRACTION
	local newHp = math.min(hullHp + REPAIR_RATE * dt, repairCeiling)
	hull:SetAttribute("hullHp", newHp)
	rig.knockAcc += dt
	if rig.knockAcc >= KNOCK_INTERVAL then
		rig.knockAcc = 0
		playKnock(rig)
	end
end

local function stepGunners(rig: CrewRig, dt: number)
	rig.fireAcc += dt
	if rig.fireAcc < NPC_GUNNER_FIRE_INTERVAL then
		return
	end
	rig.fireAcc = 0
	local boat = rig.boat
	if boat.Parent == nil then
		return
	end
	-- Target: the hostile skiff currently attacking THIS boat (CombatService's
	-- live encounter state; no hostile = no shot — the gunner never fires at
	-- nothing or at other crews' ambushes). Aim at the hostile hull's center;
	-- CombatService.fireGunnerShot runs the player-shot pipeline (bounds,
	-- shared reload cooldown, arc clamp) and rejects silently when the shot
	-- is not clean. Gravity + the fixed muzzle elevation apply exactly as for
	-- a player aiming at the hull — no NPC-only accuracy bonus (TUNE: lead).
	local findHostile = findHostileTargeting
	local fireShot = fireGunnerShot
	if findHostile == nil or fireShot == nil then
		return -- combat degraded at boot (module-top warn): gunners idle
	end
	local hostileHull = findHostile(boat)
	if hostileHull == nil then
		return
	end
	-- §3.1 range gate: the hostile must be within NPC_GUNNER_RANGE studs of
	-- this boat's hull (the "nearest hostile within 300 studs" rule — the
	-- findHostileTargeting seam already returns the one hostile attacking
	-- THIS boat, so it is the nearest by construction).
	if (hostileHull.Position - rig.hull.Position).Magnitude > NPC_GUNNER_RANGE then
		return
	end
	-- §3.1 hit-chance gate: 60% of beats pull the trigger (a missed roll is a
	-- held shot — the ball, when it does fly, remains a real projectile; the
	-- roll gates the trigger, never the flight). TUNE AT PLAYTEST.
	if rng:NextNumber() >= NPC_GUNNER_HIT_CHANCE then
		return
	end
	-- fireGunnerShot's magnitude gate (CombatService AIM_MAGNITUDE_MIN/MAX,
	-- 0.9-1.1) accepts only a near-UNIT aim direction — the player path sends
	-- the camera's LookVector (CombatController:858) — so a raw world POSITION
	-- can never pass it (any hull sits far off the world origin) and the shot
	-- would be rejected before clampAim ever runs. Send the unit bearing from
	-- this hull to the hostile's center: clampAim consumes only the horizontal
	-- component and re-raises the fixed muzzle elevation, so the ball still
	-- flies at the hostile hull exactly as the comment above promises.
	-- Degenerate separation fails closed (clampAim's own 1e-3 idiom).
	local toHostile = hostileHull.Position - rig.hull.Position
	if toHostile.Magnitude < 1e-3 then
		return
	end
	fireShot(boat, toHostile.Unit)
end

local function stepCrew(dt: number)
	local today = utcDay()
	for userId, record in crewByUserId do
		if record.hiredDay ~= today then
			-- §4.4 step 5: next UTC day the crew is unhired. Despawn is the
			-- greybox of the idle-at-the-quarters dressing (header note).
			despawnCrew(userId)
			continue
		end
		for _, rig in record.rigs do
			if rig.kind == "patcher" then
				stepPatchers(rig, dt)
			else
				stepGunners(rig, dt)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- §4 Scoop-up: server-authoritative overboard detection (0.5 s beat), the
-- §4.2 swim-back window, and the §4.3 scoop paths. Zero inventory or
-- doubloon loss on every path (§4.2 — inventory/doubloons live in the
-- server-side profile, CONTRACT §1).
--------------------------------------------------------------------------------

-- Drop one player's Overboard state: restore the exact pre-boost walkspeed,
-- kill the prompt, void the window, and push OverboardState { overboard = false }.
-- Idempotent; the §4.4 edge cases all land here (scoop, expiry, death, leave).
local function clearOverboard(player: Player, message: string?)
	local record = overboard[player.UserId]
	if record == nil then
		return
	end
	overboard[player.UserId] = nil
	for _, connection in record.connections do
		connection:Disconnect()
	end
	local prompt = record.prompt
	if prompt ~= nil and prompt.Parent ~= nil then
		prompt:Destroy()
	end
	local humanoid = record.humanoid
	if humanoid.Parent ~= nil then
		humanoid.WalkSpeed = record.baseWalkSpeed -- restore, never re-add
	end
	if player.Parent ~= nil and overboardStateRemote ~= nil then
		overboardStateRemote:FireClient(player, {
			overboard = false,
			message = message,
		})
	end
end

-- §4.3 deck placement: a spot just above the hull top (the hull IS the deck
-- in the greybox; a few studs of drop lands the character on deck). PivotTo
-- on the character is the shipped teleport pattern (BoatService bounds
-- correction/recall); the character is its own assembly, so this cannot drag
-- the hull — even when a driver client owns it.
local function placeOnDeck(boat: Model, player: Player): boolean
	local hull = findHull(boat)
	if hull == nil then
		return false
	end
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if character == nil or root == nil or not root:IsA("BasePart") then
		return false
	end
	character:PivotTo(hull.CFrame * CFrame.new(0, hull.Size.Y / 2 + 3, 0))
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	return true
end

-- §4.3 Good-Samaritan tip: +5 doubloons to HUMAN scoopers only (§18 Q10
-- spec default). COVENANT (PROTOCOL §5.1; §11.3 rule 3): ProfileSync
-- STRICTLY precedes DoubloonDelta, amount = the NEW total (§11.3 rule 1),
-- source from the canonical DOUBLOON_SOURCES constant — the MuseumService
-- donate commit is the same pattern (MuseumService/init.luau:536-542).
local function payScoopTip(scooper: Player)
	local profile = ProfileService.getProfile(scooper)
	if profile == nil then
		return -- profile not loaded yet: the rescue stands, the tip skips
	end
	profile.doubloons += SCOOP_TIP_DOUBLOONS
	ProfileService.fireSync(scooper)
	local delta = doubloonDeltaRemote
	if delta ~= nil then
		delta:FireClient(scooper, profile.doubloons, ProfileData.DOUBLOON_SOURCES.scoopTip.id)
	end
end

-- The shared scoop commit (all §4.3 paths): clear the Overboard state, place
-- the rescued player on a deck spot, fire the crew-wide "RESCUED!" banner,
-- and pay the human scooper. scooper == nil is the NPC path (no PlayerScooped
-- telemetry — SPEC-M5 §3 is UserIds-only and an NPC has none — and no tip:
-- NPCs don't earn wages twice, §4.3).
local function executeScoop(record: OverboardRecord, scooper: Player?)
	local rescued = record.player
	if rescued.Parent == nil then
		clearOverboard(rescued)
		return -- left mid-scoop: nothing to place, nothing to pay (§4.4)
	end
	clearOverboard(rescued, RESCUED_BANNER_TEXT)

	local deckBoat: Model? = nil
	if scooper ~= nil then
		deckBoat = findPlayerBoatModel(scooper)
	end
	local placed = false
	if deckBoat ~= nil then
		placed = placeOnDeck(deckBoat, rescued)
	end
	if not placed then
		local ownBoat = findPlayerBoatModel(rescued)
		if ownBoat ~= nil then
			placed = placeOnDeck(ownBoat, rescued)
		end
	end
	if not placed and scooper ~= nil then
		-- No boat in play (a swimming/foot scooper): land beside the scooper.
		local scooperCharacter = scooper.Character
		local scooperRoot = if scooperCharacter ~= nil then scooperCharacter:FindFirstChild("HumanoidRootPart") else nil
		local rescuedCharacter = rescued.Character
		local rescuedRoot = if rescuedCharacter ~= nil then rescuedCharacter:FindFirstChild("HumanoidRootPart") else nil
		if
			scooperRoot ~= nil
			and scooperRoot:IsA("BasePart")
			and rescuedCharacter ~= nil
			and rescuedRoot ~= nil
			and rescuedRoot:IsA("BasePart")
		then
			rescuedCharacter:PivotTo(scooperRoot.CFrame * CFrame.new(0, 0, 2))
			rescuedRoot.AssemblyLinearVelocity = Vector3.zero
		end
	end

	if scooper ~= nil then
		Telemetry.push(Telemetry.newPlayerScooped(scooper.UserId, scooper.UserId, rescued.UserId))
		payScoopTip(scooper)
	end
	print(
		string.format(
			"[CrewService] scoop: player %d rescued%s",
			rescued.UserId,
			if scooper ~= nil
				then " by player " .. scooper.UserId .. " (+" .. SCOOP_TIP_DOUBLOONS .. " scoopTip)"
				else " by NPC crew"
		)
	)
end

-- §4.3 path 1: the prompt's Triggered. Client-initiated, so everything is
-- re-validated server-side (the board-prompt precedent, BoatService
-- makeBoardPrompt :623-638) — including §4.4's "scooper goes overboard
-- mid-prompt": an Overboard scooper fails here and their own record's
-- cleanup cancels any held prompt state. No partial state exists: the scoop
-- is one commit.
local function onHumanScoop(record: OverboardRecord, scooper: Player)
	if overboard[record.player.UserId] ~= record then
		return -- already scooped / expired / cleared
	end
	if scooper == record.player or scooper.Parent == nil then
		return -- no self-scoop, no left-player scoop
	end
	if overboard[scooper.UserId] ~= nil then
		return -- §4.4: the scooper is overboard themselves
	end
	local scooperCharacter = scooper.Character
	local scooperRoot = if scooperCharacter ~= nil then scooperCharacter:FindFirstChild("HumanoidRootPart") else nil
	local scooperHumanoid = if scooperCharacter ~= nil then scooperCharacter:FindFirstChildOfClass("Humanoid") else nil
	if
		scooperRoot == nil
		or not scooperRoot:IsA("BasePart")
		or scooperHumanoid == nil
		or scooperHumanoid.Health <= 0
	then
		return
	end
	local distance = (scooperRoot.Position - record.root.Position).Magnitude
	if distance ~= distance or distance > SCOOP_PROMPT_DISTANCE then
		return -- NaN fails the compare first; the engine does not
		-- server-validate trigger distance (board-prompt precedent)
	end
	executeScoop(record, scooper)
end

-- §4.1 provenance: was this player aboard as of NOW (seated in any role
-- seat, or standing on their own deck above the waterline)? Runs at the
-- beat for non-overboard players so the "fell" cause has a clock to read.
local function playerIsAboard(player: Player, root: BasePart): boolean
	for seat in seatRoles do
		local occupant = seat.Occupant
		if occupant ~= nil then
			local character = occupant.Parent
			if character ~= nil and Players:GetPlayerFromCharacter(character) == player then
				return true
			end
		end
	end
	local ownBoat = findPlayerBoatModel(player)
	if ownBoat ~= nil then
		local hull = findHull(ownBoat)
		if
			hull ~= nil
			and root.Position.Y > 0.5
			and (root.Position - hull.Position).Magnitude <= DECK_ABSENCE_RADIUS
		then
			return true
		end
	end
	return false
end

local function markOverboard(player: Player, humanoid: Humanoid, root: BasePart, now: number)
	local userId = player.UserId
	local character = player.Character
	if character == nil then
		return
	end
	-- §4.1 cause attribution — a telemetry label only, nothing branches on
	-- it: PlatformStand is the M2 knockback signature (the §10.2.1 ragdoll
	-- launch sets it for 2 s); a recent aboard-presence reads as "fell";
	-- anything else is "unknown".
	local cause: OverboardCause = "unknown"
	if humanoid.PlatformStand then
		cause = "knockback"
	elseif (now - (lastAboardAt[userId] or -math.huge)) <= FELL_PROVENANCE_WINDOW then
		cause = "fell"
	end

	local record: OverboardRecord = {
		player = player,
		character = character,
		humanoid = humanoid,
		root = root,
		baseWalkSpeed = humanoid.WalkSpeed,
		cause = cause,
		overboardAt = now,
		prompt = nil,
		npcScoopAt = nil,
		connections = {},
	}
	overboard[userId] = record

	-- Dedicated OverboardState S→C payload (Slice C0): starts the overboard
	-- banner + 20 s swim-back countdown ring on the overboard player's HUD.
	if overboardStateRemote ~= nil then
		overboardStateRemote:FireClient(player, {
			overboard = true,
			remainingSeconds = SWIM_BACK_WINDOW,
			message = "Overboard!",
		})
	end

	-- §4.2: +50% walkspeed while Overboard (Roblox swim speed derives from
	-- WalkSpeed, so the boost holds in the water too). Restored exactly on
	-- clear — this module owns no other WalkSpeed writes.
	humanoid.WalkSpeed = record.baseWalkSpeed * SWIM_SPEED_MULT

	Telemetry.push(Telemetry.newOverboard(userId, cause))

	-- §4.3 path 1: the human scoop prompt on the overboard character (native
	-- ProximityPrompt — the engine's touch button is ≥48 px; the CrewHud
	-- builder may add the standard 64×64 action button on top). The overboard
	-- player sees their own prompt too; the server rejects self-scoops.
	local prompt = Instance.new("ProximityPrompt")
	-- Name is KEEP STABLE with CrewHudController's SCOOP_PROMPT_NAME: the
	-- client's 64×64 action button scans for exactly this prompt (§4.5).
	prompt.Name = "ScoopUpPrompt"
	prompt.ActionText = "Scoop Up"
	prompt.ObjectText = "Crewmate"
	prompt.HoldDuration = SCOOP_PROMPT_HOLD
	prompt.MaxActivationDistance = SCOOP_PROMPT_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Enabled = true
	prompt.Parent = root
	prompt.Triggered:Connect(function(scooper: Player)
		onHumanScoop(record, scooper)
	end)
	record.prompt = prompt

	-- §4.4 hygiene: death or character replacement voids the window (a
	-- respawned character is a fresh state; the §4.2 dock respawn is itself
	-- a LoadCharacter and trips the same handler).
	table.insert(
		record.connections,
		humanoid.Died:Connect(function()
			clearOverboard(player)
		end)
	)
	table.insert(
		record.connections,
		player.CharacterRemoving:Connect(function(removed: Model)
			if removed == record.character then
				clearOverboard(player)
			end
		end)
	)

	print(
		string.format(
			"[CrewService] player %d is OVERBOARD (cause %s) — %d s swim-back window",
			userId,
			cause,
			SWIM_BACK_WINDOW
		)
	)
end

--------------------------------------------------------------------------------
-- The server beat (0.5 s — the §4.1 cadence): seat bookkeeping, §2.2 step 6
-- NPC backfill, overboard detection + processing. One loop keeps the cadence
-- contract in one place.
--------------------------------------------------------------------------------

-- Destroyed seats (boat despawn / wreck rebuild) drop their records.
local function pruneSeatRoles(): boolean
	local changed = false
	for seat, seatRecord in seatRoles do
		if seat.Parent == nil then
			seatRecord.connection:Disconnect()
			seatRoles[seat] = nil
			changed = true
		end
	end
	return changed
end

-- §2.2 step 6 / §3.4 NPC backfill: a Patcher/Gunner role seat empty for
-- NPC_FILL_DELAY s takes a hired NPC of that role — ONLY while no human is
-- seated anywhere on that boat ("could take it", §2.2 step 6) and never by
-- displacing a human (the Occupant handler yields the seat the moment a
-- human sits). §3.2's fill order is inherent: the seat's tag names the role
-- and the rig must exist in the hired composition (patchers are hired
-- first, then gunners — EconomyService commitHireCrewDay).
local function npcFillBeat(now: number): boolean
	local changed = false
	for seat, seatRecord in seatRoles do
		if seat.Parent == nil or seatRecord.npcId ~= nil or seat.Occupant ~= nil then
			continue
		end
		if seatRecord.role ~= "Patcher" and seatRecord.role ~= "Gunner" then
			continue -- NPCs fill crew roles only — never Driver, never benches
		end
		local boat = seat.Parent
		if boat == nil or not boat:IsA("Model") or not CollectionService:HasTag(boat, "PlayerBoat") then
			continue
		end
		local ownerUserId = boatOwnerUserId(boat)
		if ownerUserId == nil then
			continue
		end
		local crewRecord = crewByUserId[ownerUserId]
		if crewRecord == nil or crewRecord.hiredDay ~= utcDay() then
			continue -- no live hire today (§4.4 day lifecycle)
		end
		if anyHumanSeated(boat) then
			continue
		end
		if seatRecord.emptySince == nil or now - seatRecord.emptySince < NPC_FILL_DELAY then
			continue
		end
		local wantedKind: CrewKind = if seatRecord.role == "Patcher" then "patcher" else "gunner"
		for _, rig in crewRecord.rigs do
			if rig.kind ~= wantedKind then
				continue
			end
			local alreadyManning = false
			for _, other in seatRoles do
				if other.npcId == rig.npcId then
					alreadyManning = true
					break
				end
			end
			if alreadyManning then
				continue -- extra roster rigs stay at their M3 stations
			end
			-- Logical occupancy (header greybox note): the role map lists the
			-- NPC against the seat; the frozen rig keeps animating its
			-- behavior from the M3 station — the gunner's cannon and the
			-- patcher's repairs are station-independent.
			seatRecord.npcId = rig.npcId
			seatRecord.emptySince = nil
			changed = true
			-- §2.8: an NPC assumed the role — the envelope keys the boat
			-- owner (the NPC's hire lives on their profile).
			Telemetry.push(Telemetry.newRoleChanged(ownerUserId, seatRecord.role :: any, true))
			break
		end
	end
	return changed
end

local function overboardBeat(now: number)
	-- (a) Aboard-provenance + §4.1 trigger detection, per player.
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
		if character == nil or root == nil or not root:IsA("BasePart") or humanoid == nil or humanoid.Health <= 0 then
			continue -- the record handlers clear state on death/removal
		end
		if overboard[player.UserId] == nil then
			if playerIsAboard(player, root) then
				lastAboardAt[player.UserId] = now
			end
			-- GetState can throw on a mid-teardown humanoid; the guard keeps
			-- the beat alive (fail-silent — the next beat re-checks).
			local swimming = false
			pcall(function()
				swimming = humanoid:GetState() == Enum.HumanoidStateType.Swimming
			end)
			if
				swimming
				and root.Position.Y < OVERBOARD_MIN_DEPTH_Y
				and horizontalPadDistance(root.Position) > OVERBOARD_PAD_DISTANCE
			then
				markOverboard(player, humanoid, root, now)
			end
		end
	end

	-- (b) Per-overboard processing: the three scoop paths + §4.2 expiry.
	-- Multiple overboard players are independent records (§4.4). Clearing a
	-- record mid-loop only ever removes the CURRENT key (Lua iteration rule),
	-- so the loop stays well-defined.
	for userId, record in overboard do
		local player = record.player
		if player.Parent == nil or record.root.Parent == nil or record.humanoid.Parent == nil then
			clearOverboard(player)
			continue
		end
		local root = record.root

		-- §4.3 path 2: hull pass — ANY boat hull within 12 studs moving at ≤
		-- its OWN effective max speed (BoatService.maxSpeedFor; nil = not a
		-- live boat record: fail closed). The tip goes to the passing boat's
		-- seated Driver; an adrift empty hull scoops with no tip (no human
		-- scooper — §4.3 "human scoopers only").
		local scooped = false
		for _, boatInstance in CollectionService:GetTagged("PlayerBoat") do
			if not boatInstance:IsA("Model") then
				continue
			end
			local hull = findHull(boatInstance)
			if hull == nil then
				continue
			end
			local distance = (root.Position - hull.Position).Magnitude
			if distance ~= distance or distance > HULL_PASS_SCOOP_DISTANCE then
				continue -- NaN fails the compare first
			end
			local maxSpeed = BoatService.maxSpeedFor(boatInstance)
			if maxSpeed == nil then
				continue
			end
			local velocity = hull.AssemblyLinearVelocity
			local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
			if speed > (maxSpeed :: number) then
				continue -- §4.3 "at speed ≤ MAX_SPEED" — the boat's own cap
			end
			local driver: Player? = nil
			for seat, seatRecord in seatRoles do
				if seatRecord.role ~= "Driver" or seat.Parent ~= boatInstance then
					continue
				end
				local occupant = seat.Occupant
				local character = if occupant ~= nil then occupant.Parent else nil
				driver = if character ~= nil then Players:GetPlayerFromCharacter(character) else nil
				break
			end
			executeScoop(record, driver)
			scooped = true
			break -- one scoop per beat per overboard player
		end
		if scooped then
			continue
		end

		-- §4.3 path 3: NPC auto-scoop — the rescued player's OWN hired crew
		-- (solo parity, §3.3) scoops after NPC_SCOOP_DELAY s within
		-- NPC_SCOOP_DISTANCE studs of their boat. One crew record per player
		-- makes §4.4's "one at a time, nearest first" structural: each
		-- record's NPCs serve exactly their owner.
		local ownBoat = findPlayerBoatModel(player)
		if ownBoat ~= nil then
			local ownHull = findHull(ownBoat)
			local crewRecord = crewByUserId[player.UserId]
			if ownHull ~= nil and crewRecord ~= nil and crewRecord.hiredDay == utcDay() and #crewRecord.rigs >= 1 then
				local distance = (root.Position - ownHull.Position).Magnitude
				if record.npcScoopAt == nil and distance <= NPC_SCOOP_DISTANCE then
					record.npcScoopAt = now + NPC_SCOOP_DELAY
				elseif
					record.npcScoopAt ~= nil
					and now >= (record.npcScoopAt :: number)
					and distance <= NPC_SCOOP_DISTANCE
				then
					record.npcScoopAt = nil
					executeScoop(record, nil)
					continue
				end
			end
		end

		-- §4.2 expiry: at SWIM_BACK_WINDOW — teleport aboard when the boat is
		-- within EXPIRY_TELEPORT_RANGE, else the dock respawn (zero loss).
		-- §4.4 fail-safe: whole crew overboard (nobody aboard the boat)
		-- extends the aboard-teleport to WHOLE_CREW_FAILSAFE total,
		-- regardless of distance — the Pull cannot softlock a crew.
		local elapsed = now - record.overboardAt
		if elapsed < SWIM_BACK_WINDOW then
			continue
		end
		local hullDistance = math.huge
		if ownBoat ~= nil then
			local ownHull = findHull(ownBoat)
			if ownHull ~= nil then
				hullDistance = (root.Position - ownHull.Position).Magnitude
			end
		end
		local crewless = ownBoat ~= nil and not hasHumanAboard(ownBoat)
		if hullDistance <= EXPIRY_TELEPORT_RANGE or (crewless and elapsed >= WHOLE_CREW_FAILSAFE) then
			clearOverboard(player)
			if ownBoat ~= nil then
				placeOnDeck(ownBoat, player)
			end
			print(string.format("[CrewService] player %d swim-back expired — teleported aboard", userId))
		else
			-- §4.2: respawn at last dock — the harbor SpawnLocation (the
			-- place's only SpawnLocation, main.server.lua :87-97; the M2
			-- §10.3.2 LoadCharacter precedent). The CharacterRemoving
			-- handler clears the record.
			player:LoadCharacter()
			print(string.format("[CrewService] player %d swim-back expired — dock respawn (zero loss)", userId))
		end
	end
end

--------------------------------------------------------------------------------
-- Init: consume the builder's role-seat tags, start the per-frame crew loop
-- AND the 0.5 s server beat, and bind leave cleanup at require time (main.
-- server.lua's require IS the boot signal, §3.1). The M4 remotes were
-- WaitForChild'd at the top (bounded, warn-and-degrade).
--------------------------------------------------------------------------------

local function findTierRow(track: any, tier: number): any
	if type(track) ~= "table" or type(track.tiers) ~= "table" then
		return nil
	end
	for _, row in track.tiers do
		if row.tier == tier then
			return row
		end
	end
	return nil
end

-- Auto-re-embark paid crew when a player's boat spawns/recalls while
-- wages.paidThroughDay is still active for the current UTC day.
local function tryAutoReembarkForBoat(boat: Instance)
	if not boat:IsA("Model") then
		return
	end
	local ownerUserId = boatOwnerUserId(boat)
	if ownerUserId == nil then
		return
	end
	local player = Players:GetPlayerByUserId(ownerUserId)
	if player == nil or player.Parent == nil then
		return
	end
	local profile = ProfileService.getProfile(player)
	if profile == nil or profile.wages == nil then
		return
	end
	if profile.wages.paidThroughDay ~= utcDay() then
		return
	end
	local existing = crewByUserId[ownerUserId]
	if existing ~= nil and #existing.rigs >= 1 and existing.rigs[1].boat == boat and existing.hiredDay == utcDay() then
		return
	end
	local shopCatalog = (ProfileData :: any).SHOP_CATALOG
	if type(shopCatalog) ~= "table" then
		return
	end
	local quartersRow = findTierRow(shopCatalog.crewQuarters, profile.upgrades.crewQuarters)
	local levelRow = findTierRow(shopCatalog.crewLevel, profile.upgrades.crewLevel)
	if quartersRow == nil or levelRow == nil or quartersRow.stats.npcCap < 1 or levelRow.stats.rosterSize < 1 then
		return
	end
	local cap = math.min(levelRow.stats.rosterSize, quartersRow.stats.npcCap)
	local patchers = math.min(levelRow.stats.patchers, cap)
	local gunners = math.min(levelRow.stats.gunners, cap - patchers)
	if patchers + gunners >= 1 then
		CrewService.spawnHiredCrew(player, patchers, gunners)
	end
end

-- §2.1: seats already tagged (boats built before this require) plus every
-- future boat's seats (boats are built per join, so tags keep appearing).
for _, seat in CollectionService:GetTagged(ROLE_SEAT_TAG) do
	registerSeat(seat)
end
CollectionService:GetInstanceAddedSignal(ROLE_SEAT_TAG):Connect(registerSeat)

-- Auto-re-embark paid crew on boat recall/respawn (same UTC day).
for _, boat in CollectionService:GetTagged("PlayerBoat") do
	task.defer(tryAutoReembarkForBoat, boat)
end
CollectionService:GetInstanceAddedSignal("PlayerBoat"):Connect(function(boat: Instance)
	task.defer(tryAutoReembarkForBoat, boat)
end)

RunService.Heartbeat:Connect(stepCrew)

-- §4.1 cadence: the 0.5 s server beat owns overboard detection + the scoop
-- paths, and rides the seat prune + §2.2 step 6 NPC backfill so the role
-- map's cadence contract lives in one loop.
task.spawn(function()
	while true do
		task.wait(CREW_BEAT_INTERVAL)
		local now = os.clock()
		local seatsChanged = pruneSeatRoles()
		local fillChanged = npcFillBeat(now)
		if seatsChanged or fillChanged then
			broadcastRoleState()
		end
		overboardBeat(now)
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	despawnCrew(player.UserId)
	-- §4.4 "player leaves while Overboard": the record closes with the leave.
	-- (No closing telemetry — the frozen §4.6 Overboard payload carries only
	-- `cause`, and §4.4's outcome="left" would need a schema field M4 must
	-- not add; flagged in the build result.)
	clearOverboard(player)
	lastAboardAt[player.UserId] = nil
	crewJoinedFired[player.UserId] = nil
end)

print(
	"[CrewService] M3 crew economics + M4 co-op online: spawnHiredCrew(player, patchers, gunners) exposed for "
		.. "EconomyService (§4.4; M2 CrewMaster stand + hire prompt retired per OQ-14); patchers repair 6 hullHp/s "
		.. "below 80 while unanchored (§3.1); NPC gunners man the stern cannon at hostiles via "
		.. "CombatService.fireGunnerShot (4 s beat, 60% trigger, 300 studs, §3.1); role seats bind by CollectionService "
		.. "tag (§2.2), NPC backfill after 5 s (§3.4), overboard + scoop live at the 0.5 s server beat (§4)"
)

table.freeze(CrewService)
return CrewService
