--!strict
-- main.server.lua - the SOLE server entrypoint for Kraken Seas (CONTRACT §3.1).
-- Order of operations:
--   1. Create ReplicatedStorage.Remotes and ALL twenty-four RemoteEvents at runtime
--      (FindFirstChild-guarded, no pre-placed instances - CONTRACT §4), BEFORE
--      any service require. Every service WaitForChild's these remotes; if this
--      bootstrap did not create them first, every player load would hang on
--      WaitForChild. The four M2 combat remotes, the five M3 purchase/board
--      remotes, the four M4 co-op/live-ops remotes (SPEC-M4-M5-LiveOps
--      §12.5: CrewRoleState / AcceptSquadQuest / EventStateRequest, plus the
--      SquadQuestState push CrewQuestService declares - §5.3 step 3 has no
--      §12.5 row, so the S→C name is declared once here and flagged in the
--      build report), and the three M5 monetization remotes (§12.5:
--      EquipCosmetic / SetCrewBanner / RollCrate — all C→S; RollCrate replies
--      on the same remote, the EventStateRequest pattern) ride the same
--      guarded loop (M2-BUILD-STATE §3.2; SPEC-M3 §11.2).
--   2. Place the §2 SpawnLocation (with the REQUIRED 180° rotation).
--   3. Require services in contract order: ProfileService -> BoatService ->
--      IslandService -> TradeService, then the M2 tail CombatService ->
--      KrakenService -> CrewService (SPEC-M2 §0; M2-BUILD-STATE §3.2), then
--      the M3 services EconomyService -> QuestService -> MuseumService
--      (SPEC-M3 §11.1), then the M4 tail CrewQuestService -> LiveOpsService
--      (SPEC-M4-M5-LiveOps §16), then the M5 tail MonetizationService ->
--      AnalyticsService (§16 rows; AnalyticsService AFTER ProfileService so
--      its PlayerRemoving leave-flush connects after ProfileService's
--      SessionEnded push — AnalyticsService/init.luau:46-53 wiring note;
--      MonetizationService after LiveOpsService so the Friday-clock shared
--      anchor reads are already proven). Each service binds its remote
--      handlers at require time; MonetizationService binds ProcessReceipt.
--      IslandService actually boots during BoatService's require (it needs
--      isInDockZone - the module cache makes the later require a no-op), so
--      every downstream consumer sees a fully-built world. LiveOpsService
--      likewise boots early through the module cache: TradeService/
--      CombatService/KrakenService consume its getModifier seams in their
--      own server logic (§6.4 step 3), so the first of them require-renders
--      it - the explicit require below stays for the chain and the
--      nil-guard. None of the requires can hang: every WaitForChild below
--      resolves against instances created at step 1 / files in src/server,
--      and MonetizationService/AnalyticsService yield only on those same
--      bounded Shared waits.
--   4. Bind the M3/M4 cross-service seams (the SPEC-M3 §9.2 source events
--      into QuestService's notify* API, the M4 squad-layer feeds into
--      CrewQuestService's notify* API, and the event-participation bridges
--      into LiveOpsService.notifyQualifyingAction - the wiring the owning
--      builders documented but were not allowed to make), plus the three M5
--      remote bridges into MonetizationService's validated, fail-silent APIs
--      (the snippets documented in MonetizationService/init.luau's REMOTES
--      block: §12.5 validation runs inside the module; the bridges stay
--      one-liners). No gameplay rules live here: every handler is a one-line
--      bridge into a service API that re-validates everything server-side.
-- Nothing else may be a server entrypoint: no other .server.lua script, and no
-- gameplay, save, or remote logic lives here.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

--------------------------------------------------------------------------------
-- Remote creation (CONTRACT §4: names are exact; every service depends on them)
--------------------------------------------------------------------------------

local REMOTE_NAMES: { string } = {
	-- Dev / Testing
	"DevCommand", -- (command: string, arg: any) - C->S and S->C

	-- C->S
	"RequestSync", -- () - fired once by client bootstrap
	"SellTreasure", -- (itemId: string, count: number) - count = full held stack

	-- M3 purchase/board (SPEC-M3 §11.2; validation matrices live in the
	-- owning services — EconomyService / MuseumService / QuestService; all
	-- fail-silent, no throw — §5.1)
	-- C->S
	"PurchaseUpgrade", -- (upgradeId: string) - SHOP_CATALOG ladder id or figurehead variant
	"PurchaseChart", -- (chartId: string) - CHART_CATALOG gate chart; consumes the OQ-7 key item
	"HireCrewDay", -- (no args) - §4.4 day-wage roster hire
	"DonateArtifact", -- (itemId: string) - §8.3 museum donation
	"RepairStreak", -- (no args) - §9.4 streak repair offer

	-- S->C
	"ProfileSync", -- (profile: Profile) - ALWAYS precedes a DoubloonDelta
	"DoubloonDelta", -- (amount: number, source: string) - amount = NEW total
	"DigResult", -- (success: boolean, itemId: string?, doubloons: number)

	-- M2 combat (SHARED COMBAT CONTRACT; M2-BUILD-STATE §3.2; names exact)
	-- C->S
	"FireCannon", -- (aimVector: Vector3) - gunner fire; the server clamps into the arc
	-- S->C
	"CannonHit", -- (position: Vector3, damage: number, kind "direct"|"splash"|"tentacle"|"pirate")
	"EncounterAlert", -- (encounterType: string, message: string) - ambush/kraken alert
	"KrakenBanner", -- (text: string) - server-wide kraken-kill banner (SPEC-M2 §8)
	"KrakenState", -- (payload: { active, phase, center, radius, startsAt, duration, stormIntensity }) - S->C telegraph/storm state (Slice C0)
	"OverboardState", -- (payload: { overboard: boolean, remainingSeconds: number?, message: string? }) - S->C rescue HUD state (Slice C0)

	-- M4 co-op/live-ops (SPEC-M4-M5-LiveOps §12.5; validation matrices live in
	-- the owning services - CrewService / CrewQuestService / LiveOpsService)
	-- C->S
	"AcceptSquadQuest", -- (questId: string) - §12.5 accept gate, validated in CrewQuestService
	"EventStateRequest", -- (no args) - NO client producer exists yet (tracked gap —
	--               LiveOpsService/init.luau's §12.5 block); LiveOpsService replies
	--               on the same remote
	-- S->C
	"CrewRoleState", -- (seats: { { seatId, role, occupantUserId?, occupantNpcId? } }) - full map per §2.2
	"SquadQuestState", -- (payload: { questId, objective, target, progress, islandId, state }) - §5.3 step 3

	-- M5 monetization (SPEC-M4-M5-LiveOps §12.5; validation lives inside
	-- MonetizationService — the §8-§10 owning service; the main.server.lua
	-- bindings are the one-line bridges its REMOTES block documents)
	-- C->S
	"EquipCosmetic", -- (itemId: string, slot: string) - itemId ∈ ownedCosmetics, slot in the closed enum
	"SetCrewBanner", -- (text: string) - VIP-only; ≤24 chars pre-filter; filtered server-side (§10.3)
	"RollCrate", -- (crateId: string) - crateId known; SURFACES the receipt-driven roll (the roll
	--               itself runs inside ProcessReceipt, §8.5 step 3 — a paid grant
	--               never rides a client call); replies on THIS remote
	--               (EventStateRequest pattern)

	-- M6 dialogue (SPEC-DIALOGUE-SYSTEM §5; validation lives in
	-- DialogueService — rate 5/s per player, write health, proximity ≤ 28,
	-- and the §4 step-8 validator chokepoint before ANY mutation)
	-- C->S
	"DialogueAction", -- (npcId: string, choiceId: string) - choice request; re-validated server-side
	-- S->C
	"DialogueActionResult", -- (success: boolean, npcId: string, actionId: string, clientSignal: string?, reason: string?)
}

local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
if remotesFolder == nil then
	remotesFolder = Instance.new("Folder")
	remotesFolder.Name = "Remotes"
	remotesFolder.Parent = ReplicatedStorage
end

for _, remoteName in ipairs(REMOTE_NAMES) do
	if remotesFolder:FindFirstChild(remoteName) == nil then
		local remote = Instance.new("RemoteEvent")
		remote.Name = remoteName
		remote.Parent = remotesFolder
	end
end

--------------------------------------------------------------------------------
-- Spawn: clustered at the harbor pier (art bible §11) — rescaled per
-- SPEC-ARCHIPELAGO-MODERNIZATION Phase 5.2, the pier apron sits on the south
-- shoreline of the expanded Harbor Bay footprint (1560 x 1385) at
-- Z ≈ 1492.5, with the spawn pad on the apron at Z = 1490, so the player
-- spawns seconds from boarding. The 180° rotation is REQUIRED: identity
-- LookVector is -Z and the boat moors at HIGHER Z (open harbor water south
-- of the pier), so without it the player spawns facing away from the boat.
-- Sits on the Harbor Bay pier shoreline (Y = 2.5).
--------------------------------------------------------------------------------

local spawnLocation = Workspace:FindFirstChild("SpawnLocation") :: SpawnLocation?
if spawnLocation == nil then
	spawnLocation = Instance.new("SpawnLocation")
	spawnLocation.Name = "SpawnLocation"
	spawnLocation.Size = Vector3.new(6, 1, 6)
	spawnLocation.Anchored = true
	spawnLocation.Neutral = true
	spawnLocation.TopSurface = Enum.SurfaceType.Smooth
	spawnLocation.BottomSurface = Enum.SurfaceType.Smooth
	spawnLocation.Parent = Workspace
end
spawnLocation.CFrame = CFrame.new(-400, 2.5, 1490) * CFrame.Angles(0, math.pi, 0)

--------------------------------------------------------------------------------
-- Sky: adventurous-dramatic mood (art bible §11 — deeper tones, dramatic
-- skies, still colorful). No service module owns Lighting, so the bootstrap
-- owns it, SpawnLocation-style (FindFirstChild-guarded, idempotent).
--
-- OWNERSHIP SPLIT (audit: the old server-side fog/sun tune was dead code):
-- the client AtmosphereController re-baselines ClockTime = 13.5 /
-- GeographicLatitude = 25 at init (init.luau:730-731) and rewrites Atmosphere
-- Density / Haze / Offset / Glare / Color / Decay from biome presets every
-- RenderStepped frame (applyToLighting, init.luau:673-714) — the presets span
-- Density 0.18-0.45 / Haze 0.35-1.50 across the biome tables, so any server
-- tune of those is dead in live play and is NOT set here. (The stale audit-4.2
-- claim that Cherry Blossom Island sits "~1500 studs out, center Z = -1200"
-- is gone with it: the modernized CherryLagoon zone is centered at
-- (1330, 0, -2320) — AtmosphereController/init.luau:451-452 — roughly 3,570
-- studs from the harbor, and the biome presets own the fog that serves it.)
-- ExposureCompensation is KEPT below: NO client code writes it (grep
-- src/client for ExposureCompensation → zero matches), so the bootstrap is
-- its sole writer and removing it would change live exposure.
-- The Atmosphere instance itself is still created here (idempotent): the
-- client reuses it via FindFirstChildOfClass (AtmosphereController/init.luau
-- :742-750), and the create-only defaults below only cover the pre-client
-- window.
--------------------------------------------------------------------------------

local Lighting = game:GetService("Lighting")
Lighting.ExposureCompensation = 0.1 -- sole writer: no client code sets this
local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
if atmosphere == nil then
	atmosphere = Instance.new("Atmosphere")
	atmosphere.Offset = 0.25
	atmosphere.Glare = 0.2
	atmosphere.Color = Color3.fromRGB(199, 216, 224)
	atmosphere.Decay = Color3.fromRGB(88, 104, 120)
	atmosphere.Parent = Lighting
end
if Workspace.Terrain:FindFirstChildOfClass("Clouds") == nil then
	local clouds = Instance.new("Clouds")
	clouds.Cover = 0.58
	clouds.Density = 0.42
	clouds.Color = Color3.fromRGB(235, 240, 245)
	clouds.Enabled = true
	clouds.Parent = Workspace.Terrain
end

--------------------------------------------------------------------------------
-- Service wiring (CONTRACT §3.1: ProfileService -> BoatService -> IslandService
-- -> TradeService; M2 tail per SPEC-M2 §0 + M2-BUILD-STATE §3.2: Combat ->
-- Kraken -> Crew)
--------------------------------------------------------------------------------

local serverFolder = script.Parent :: Instance

-- 1. Profiles first: session-locked persistence, owns load-time ProfileSync +
--    DoubloonDelta("starter") and the RequestSync reply.
local ProfileService = require(serverFolder:WaitForChild("ProfileService"))

-- 2. Boats second: builds the greybox boat, owns boarding + drive authority.
local BoatService = require(serverFolder:WaitForChild("BoatService"))

-- 3. Islands third: builds Main + Cherry Blossom islands, owns the dig site
--    and the DigResult path (digs are ProximityPrompt-driven server-side —
--    the dead C→S DigTreasure remote was removed; no client code ever fired
--    it).
local IslandService = require(serverFolder:WaitForChild("IslandService"))

-- 4. Trade: owns the VendorStand sell prompt and the SellTreasure path.
local TradeService = require(serverFolder:WaitForChild("TradeService"))

-- 5. Combat: the stern cannon + the encounter director / pirate skiffs
--    (SPEC-M2 §4-§6). Consumes FireCannon / CannonHit / EncounterAlert and
--    credits plunder through ProfileService's sync-then-delta pattern.
local CombatService = require(serverFolder:WaitForChild("CombatService"))

-- 6. Kraken: the 3-phase kraken event (SPEC-M2 §7) and the server-wide
--    kraken-kill banner (SPEC-M2 §8) sent through KrakenBanner.
local KrakenService = require(serverFolder:WaitForChild("KrakenService"))

-- 7. Crew: the hired NPC crew (SPEC-M3 §4.4 — the M2 CrewMaster stand hire is
--    RETIRED per OQ-14; CrewService exposes CrewService.spawnHiredCrew for
--    EconomyService's wage commit and keeps the M2 patcher repair behavior).
local CrewService = require(serverFolder:WaitForChild("CrewService"))

-- 8. Economy: the M3 purchase economy (SPEC-M3 §11.2) — binds the
--    PurchaseUpgrade / PurchaseChart / HireCrewDay remotes and the harbor
--    stand prompts at require time. Requires CrewService (the spawnHiredCrew
--    read) and IslandService (the §5.2 gate-open call), both already booted.
local EconomyService = require(serverFolder:WaitForChild("EconomyService"))

-- 9. Quests: the M3 daily layer (SPEC-M3 §9) — binds the RepairStreak remote,
--    the QuestBoard prompt, and the join-load daily trigger at require time.
local QuestService = require(serverFolder:WaitForChild("QuestService"))

-- 10. Museum: donations + collection (SPEC-M3 §8) — binds the DonateArtifact
--     remote and builds the kiosk at require time.
local MuseumService = require(serverFolder:WaitForChild("MuseumService"))

-- 11. CrewQuest: the M4 squad layer (SPEC-M4-M5-LiveOps §5) — binds the
--     AcceptSquadQuest remote (the §12.5 validation pattern) and runs the
--     per-boat objectives + the abandon watchdog at require time. After
--     Museum so the M3 board/boot is fully up before the 4th slot's data
--     layer comes online.
local CrewQuestService = require(serverFolder:WaitForChild("CrewQuestService"))

-- 12. LiveOps: the weekly event framework (SPEC-M4-M5-LiveOps §6) —
--     publishes the event window, toggles the tagged dressing, binds
--     EventStateRequest, and exposes getModifier for Trade/Combat/Kraken.
--     Usually a module-cache no-op by this line: those three services apply
--     the §6.4 step 3 modifiers inside their own server logic, so the first
--     of them already required (booted) this module — kept explicit for the
--     contract chain and the nil-guard below.
local LiveOpsService = require(serverFolder:WaitForChild("LiveOpsService"))

-- 13. Monetization: the M5 purchase layer (SPEC-M4-M5-LiveOps §8-§10) — binds
--     MarketplaceService.ProcessReceipt at require time and exposes the
--     validated cosmetics/crate/banner APIs the three M5 remote bridges below
--     call. Consumes only Shared + ProfileService + LiveOpsConfig, so this
--     require cannot hang and cannot recurse (its Friday-clock derivation
--     re-reads LiveOpsConfig; it never requires a service sibling other than
--     the already-cached ProfileService).
local MonetizationService = require(serverFolder:WaitForChild("MonetizationService"))

-- 14. Analytics: the M5 telemetry transport (§12.2 item 5 / §16 row) — self-
--     boots its 30 s drain, leave-flush and BindToClose flush at require.
--     AFTER ProfileService (connection order = require order: the leave-flush
--     must drain the SessionEnded that ProfileService's PlayerRemoving
--     handler pushes while the Player is still resolvable — the wiring note
--     at AnalyticsService/init.luau:46-53) and after MonetizationService so
--     the purchase-path rows it drains exist. Creates no remotes (§12.5 has
--     no row for it).
local AnalyticsService = require(serverFolder:WaitForChild("AnalyticsService"))

-- 15. DevCommands: developer / playtest chat commands (/kraken, /pirate, /speed, /tp).
local _DevCommandService = require(serverFolder:WaitForChild("DevCommandService"))

-- 16. Dialogue: the M6 NPC dialogue authority (SPEC-DIALOGUE-SYSTEM §4) —
--     STATELESS (no node cursor; every request re-validated against the
--     shared DialogueData contract). The two M6 remotes above exist at this
--     point, so init() fetches them immediately and binds the DialogueAction
--     handler (the C-23 staged recipe's require + init hunk).
local DialogueService = require(serverFolder:WaitForChild("DialogueService"))
DialogueService.init()

--------------------------------------------------------------------------------
-- M3 cross-service quest-hook wiring (SPEC-M3 §9.2 source events into
-- QuestService's server-only notify* API — the integrator's seams, documented
-- by the owning builders: IslandService.setDigListener, BoatService.
-- setSailListener, TradeService.setSaleListener, CombatService.
-- setAmbushWonListener, MuseumService.setDonationListener). Zero
-- client-reported progress (§9.2 step 4): every hook is player-first and
-- server-derived. Each handler is a pure bridge — the receiving hook
-- re-validates its payload and runs the daily trigger, and each source fires
-- its listener AFTER its own sync→delta pair, so a quest reward's
-- sync-then-delta never precedes the event that earned it (PROTOCOL §5.1
-- covenant holds on every path).
--
-- M4 wiring rides the same bridges (the owning builders' documented seams):
-- every validated source event also feeds CrewQuestService's squad
-- objectives (§5.3 step 2 — server-only notify* API) and
-- LiveOpsService.notifyQualifyingAction (§6.4 step 4 — the first qualifying
-- action per UTC day drops the persistent participation day-marker). The
-- island-cache share (§5.2 row 2) is wired inside QuestService's §6.3 task
-- hooks, where the completions happen (QuestService/init.luau).
--------------------------------------------------------------------------------

-- "IslandService dig" — one VALIDATED dig (item or terminal nil), fired after
-- the dig's own post-dig sync. successful = the dig yielded an item; the
-- §9.2 dig_three_cherry counts only successful digs, desert_wreck_two /
-- three_island_dig count either way (QuestService.notifyDig's contract). The
-- squad digs shape counts any validated dig (CrewQuestService.notifyDig's
-- contract — "digs", not "successful digs").
IslandService.setDigListener(function(player: Player, siteId: string, islandId: string, itemId: string?)
	local successful = itemId ~= nil
	QuestService.notifyDig(player, islandId, siteId, successful)
	CrewQuestService.notifyDig(player, islandId, successful)
	LiveOpsService.notifyQualifyingAction(player)
end)

-- "BoatService odometer" — studs sailed on one leg, attributed to the boat's
-- owner, in 25-stud mid-leg batches + leg close (BoatService notifySailed).
BoatService.setSailListener(function(player: Player, studs: number)
	QuestService.notifySailed(player, studs)
	LiveOpsService.notifyQualifyingAction(player)
end)

-- "TradeService sell" — the doubloon payout of one committed sale (both the
-- Sell All prompt and per-item SellTreasure paths), fired after the sale's
-- own sync→delta.
TradeService.setSaleListener(function(player: Player, doubloonsGained: number)
	QuestService.notifySold(player, doubloonsGained)
	LiveOpsService.notifyQualifyingAction(player)
end)

-- "CombatService (M2 interface)" — one won pirate ambush (outcome "won"
-- reaches the listener only from sinkSkiff; fled/lost never count). The
-- squad ambush shape evaluates its own "2+ aboard" condition server-side
-- (CrewQuestService.notifyAmbushWon).
CombatService.setAmbushWonListener(function(player: Player)
	QuestService.notifyAmbushWon(player)
	CrewQuestService.notifyAmbushWon(player)
	LiveOpsService.notifyQualifyingAction(player)
end)

-- "MuseumService" — one committed artifact donation (first-time uniques AND
-- duplicates — §9.2's objective is "donate 1 artifact", any catalog item),
-- fired after the donation's own sync→delta.
MuseumService.setDonationListener(function(player: Player, itemId: string)
	QuestService.notifyDonated(player, itemId)
	LiveOpsService.notifyQualifyingAction(player)
end)

-- "DialogueService" — one dialogue choice whose action carries
-- triggerQuestType (SPEC-DIALOGUE-INTEGRATION §5.2/§5.3), fired AFTER the
-- request's own sync→delta pair (the same bridge covenant as every M3/M4
-- source above). The receiver is the public notify-by-questId seam C-23's
-- recipe caveat asked for: QuestService.notifyDialogueQuest re-validates the
-- id against the frozen DAILY_QUEST_CATALOG and today's rolled board, then
-- advances it through the internal addQuestProgress path (§5.1 fail-closed).
-- npcId / actionId are echoed for context only — the receiver keys on the
-- questId alone.
DialogueService.setDialogueCompleteListener(
	function(player: Player, questType: string, _npcId: string, _actionId: string)
		QuestService.notifyDialogueQuest(player, questType)
	end
)

--------------------------------------------------------------------------------
-- M5 remote bridges (SPEC-M4-M5-LiveOps §12.5) — the exact bindings the
-- MonetizationService REMOTES block documents (MonetizationService/init.luau
-- REMOTES header, "The integrator binds them next to the M3/M4 seams"). Every
-- handler is a one-liner into a MonetizationService API that re-validates the
-- whole payload server-side and fails silent (PROTOCOL §5.1) — malformed
-- payloads never reach profile state. Zero doubloon movement on any of these
-- paths: equip/banner/crate-surfacing change no currency (§8.5 step 5), so
-- there is no ProfileSync-before-DoubloonDelta ordering to preserve here —
-- equipCosmetic fires its own sync-only ProfileSync (no doubloon change → no
-- delta, the EconomyService :416-419 precedent) and the other two touch no
-- profile state at all.
--------------------------------------------------------------------------------

-- EquipCosmetic (C→S): §12.5 validation (itemId ∈ ownedCosmetics; slot in the
-- closed enum; the item's catalog slot must match) runs inside
-- MonetizationService.equipCosmetic — malformed payloads fail silent and
-- return false with no state change. M3's upgrades.figurehead is never
-- touched (§12.4 "never touched" column).
local equipCosmeticRemote = remotesFolder:WaitForChild("EquipCosmetic") :: RemoteEvent
equipCosmeticRemote.OnServerEvent:Connect(function(player: Player, itemId: unknown, slot: unknown)
	MonetizationService.equipCosmetic(player, itemId, slot)
end)

-- SetCrewBanner (C→S): VIP-only; ≤24 utf8 chars BEFORE filtering; filtered
-- SERVER-side with the broadcast variant (§10.3) — all inside
-- MonetizationService.setCrewBanner, which returns the FILTERED artifact or
-- nil (fail closed on any violation / filter failure / empty artifact).
-- Slice C0: persists the filtered banner onto profile.crewBanner, replicates
-- via Player attribute "CrewBanner" (and Boat model attribute when spawned),
-- and pushes ProfileSync so clients/boats stay in sync.
local bannerRemote = remotesFolder:WaitForChild("SetCrewBanner") :: RemoteEvent
bannerRemote.OnServerEvent:Connect(function(player: Player, text: unknown)
	local filtered = MonetizationService.setCrewBanner(player, text) -- fail-closed inside (§10.3)
	if filtered == nil then
		return
	end
	local profile = ProfileService.getProfile(player)
	if profile ~= nil then
		(profile :: any).crewBanner = filtered
		ProfileService.fireSync(player)
	end
	player:SetAttribute("CrewBanner", filtered)
	local boat = BoatService.getBoatForPlayer(player)
	if boat ~= nil then
		boat:SetAttribute("CrewBanner", filtered)
	end
end)

-- RollCrate (C→S): the roll runs INSIDE ProcessReceipt (a paid grant is
-- atomic with the receipt ledger — it can never depend on a client call,
-- §8.5 step 3 / §14), so this handler only SURFACES the stored result, per
-- the documented snippet. validateCrateId is the §12.5 "crateId known" col;
-- validateRollCrateRequest (the full "< 3" gate) is deliberately NOT applied
-- here — after the 3rd legitimate crate cratesThisWeek == 3 and the gate
-- would refuse to surface that crate's own paid result (see
-- MonetizationService's REMOTES block). Result is one-shot
-- (takeLastCrateResult): a lost surfacing loses UI only, never the grant.
local rollCrateRemote = remotesFolder:WaitForChild("RollCrate") :: RemoteEvent
rollCrateRemote.OnServerEvent:Connect(function(player: Player, crateId: unknown)
	if not MonetizationService.validateCrateId(crateId) then
		return
	end
	local result = MonetizationService.takeLastCrateResult(player)
	if result ~= nil then
		rollCrateRemote:FireClient(player, result)
	end
end)

--------------------------------------------------------------------------------
-- Boot signal
--------------------------------------------------------------------------------

if
	ProfileService == nil
	or BoatService == nil
	or IslandService == nil
	or TradeService == nil
	or CombatService == nil
	or KrakenService == nil
	or CrewService == nil
	or EconomyService == nil
	or QuestService == nil
	or MuseumService == nil
	or CrewQuestService == nil
	or LiveOpsService == nil
	or MonetizationService == nil
	or AnalyticsService == nil
then
	warn("[kraken-seas] a service module failed to initialize")
	return
end

print(
	"[kraken-seas] server bootstrapped: 26 remotes created, services required "
		.. "(Profile -> Boat -> Island -> Trade -> Combat -> Kraken -> Crew -> Economy -> Quest -> Museum "
		.. "-> CrewQuest -> LiveOps -> Monetization -> Analytics), "
		.. "M3 quest-hook + M4 squad/live-ops wiring bound, M5 remote bridges + ProcessReceipt + telemetry transport online"
)
