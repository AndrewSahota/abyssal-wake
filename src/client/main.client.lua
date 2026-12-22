--!strict
-- main.client.lua - the SOLE client entrypoint for Kraken Seas (CONTRACT §3.7).
-- Rojo maps src/client to StarterPlayerScripts.Client (default.project.json),
-- so this LocalScript runs once per player; HudController, CombatController,
-- ShopController and CompassController are sibling ModuleScripts and do not
-- self-start.
-- Nothing else may be a client entrypoint: no gameplay/UI logic lives here.

local clientFolder = script.Parent :: Instance
local HudController = require(clientFolder:WaitForChild("HudController"))
-- CombatController is the M2 combat layer (SPEC-M2 §6/§13/§14). Its header
-- prescribes exactly this bootstrap shape: require the sibling and call init()
-- ONCE, after HudController.init(), so it can borrow the "KrakenHud" ScreenGui
-- HudController may have built (CombatController/init.luau:553-558, in
-- buildGui: FindFirstChild("KrakenHud") at :556).
local CombatController = require(clientFolder:WaitForChild("CombatController"))
-- ShopController is the M3 progression UI (SPEC-M3 §7.3/§8.3-8.4/§9/§13.1-13.2):
-- shop / quest board / museum collection / crew quarters / chart panels +
-- the §7.3 dig-odds panel. It borrows the KrakenHud family helpers and the
-- toast/counter surface through HudController's public API, so it inits
-- after HudController (and registers its board opener onto the daily chip).
local ShopController = require(clientFolder:WaitForChild("ShopController"))
-- DialogueController is the M6 dialogue UI (SPEC-DIALOGUE-INTEGRATION §5.4):
-- the bottom-screen dialogue card over the shared DialogueData catalogs, the
-- 16/20-stud leash watchdog, horizontal-only vessel dampening, and the
-- bidirectional modal exclusivity with ShopController (§5.5). It requires
-- ShopController + CompassController at its top, so it inits AFTER
-- ShopController.init() (§6.7's exact slot) and BEFORE CompassController.
local DialogueController = require(clientFolder:WaitForChild("DialogueController"))
-- CompassController is the M3 compass (SPEC-M3 §13.3, OQ-11): top-of-screen
-- priority waypoint bar. It reads the profile through HudController and opens
-- ShopController's chart panel from locked-island markers, so it inits last.
local CompassController = require(clientFolder:WaitForChild("CompassController"))
-- CrewHudController is the M4 crew HUD (SPEC-M4-M5-LiveOps §2.5/§4.5/§5.3;
-- §16 client row): the read-only role card, the 64×64 scoop action button,
-- the squad tracker chip, and the overboard banner + countdown ring. It only
-- reads server pushes (CrewRoleState / SquadQuestState / EncounterAlert) and
-- HudController's public toast surface, so it inits after the existing
-- controllers (its header pins "after HudController.init()"; the last slot
-- keeps it clear of the panels and rails the earlier controllers build).
local CrewHudController = require(clientFolder:WaitForChild("CrewHudController"))
local DevGuiController = require(clientFolder:WaitForChild("DevGuiController"))
local AtmosphereController = require(clientFolder:WaitForChild("AtmosphereController"))
local VfxController = require(clientFolder:WaitForChild("VfxController"))
local CameraController = require(clientFolder:WaitForChild("CameraController"))
local NpcAmbientController = require(clientFolder:WaitForChild("NpcAmbientController"))

HudController.init()
CombatController.init()
ShopController.init()
DialogueController.init() -- SPEC-DIALOGUE-INTEGRATION §6.7: after Shop, before Compass
CompassController.init()
CrewHudController.init()
DevGuiController.init()
AtmosphereController.init()
VfxController.init()
CameraController.init()
NpcAmbientController.init()
