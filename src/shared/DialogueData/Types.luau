--!strict
-- DialogueData/Types — pure data contracts for the headless NPC dialogue
-- layer (SPEC-DIALOGUE-SYSTEM §2/§7). This file requires NOTHING: no
-- services, no instances, no sibling modules — the schema is exactly the
-- spec's §2 field sets, transcribed verbatim (consumers invent no fields).
-- DialogueValidator reads these types; the eight Catalogs/*.luau files build
-- them; DialogueService (server) consumes them through the DialogueData
-- facade. Client rendering is PC1's lane and touches nothing here.

--------------------------------------------------------------------------------
-- Types (SPEC-DIALOGUE-SYSTEM §2)
--------------------------------------------------------------------------------

-- Prerequisite predicate attached to a DialogueChoice. Evaluation order and
-- reason strings are fixed by DialogueValidator.isConditionMet (spec §3).
export type DialogueCondition = {
	requiredFlags: { string }?, -- every flag must be present in profile.questFlags
	forbiddenFlags: { string }?, -- NO flag may be present (post-completion hiding)
	minDoubloons: number?, -- profile.doubloons >= minDoubloons
	requiredItem: { itemId: string, count: number }?, -- held count across ALL treasureInventory stacks >= count
	requiredChart: string?, -- profile.mapsOwned[chart] == true (CHART_CATALOG ids)
	minBoatTier: number?, -- profile.upgrades.boatTier >= minBoatTier
	activeEventId: string?, -- the LiveOps event id currently running must equal this
}

-- The mutation payload a choice can carry. DialogueService applies the
-- returned deltas ONLY after Validator.canExecuteChoice passes (spec §3).
-- Doubloon grants fire as DoubloonDelta(newTotal, "dialogueReward") — the
-- source is registered once in ProfileData.DOUBLOON_SOURCES (§11.3 rule 4).
export type DialogueReward = {
	id: string, -- action id, unique per NPC; seeds the default completion flag
	doubloons: number?, -- granted via the "dialogueReward" source (TUNE AT PLAYTEST, 25–150 band)
	consumedItem: { itemId: string, count: number }?, -- removed from treasureInventory (server prunes emptied stacks)
	grantFlag: string?, -- explicit flag key override; default is "dlg:done:<npcId>:<id>"
	triggerQuestType: string?, -- a REAL DAILY_QUEST_CATALOG id the service may trigger; never an invented id
	clientSignal: string?, -- e.g. "openShop:boatStand", "revealWaypoint:SmugglersAtoll" — echoed to the client on success
}

-- One selectable line in a DialogueNode. condition + action are evaluated
-- atomically by canExecuteChoice: a choice with a failing side is never
-- partially applied (spec §3).
export type DialogueChoice = {
	id: string, -- unique per NPC (aggregator fails fast on duplicates)
	label: string, -- client button text (catalog rule: ≤ 40 chars)
	nextNodeId: string?, -- resolves within the SAME NPC; nil = the conversation ends here
	condition: DialogueCondition?,
	action: DialogueReward?,
}

-- One dialogue screen. eventOverride swaps the text (never the choices) when
-- the named LiveOps event is active — ids come from LiveOpsConfig only.
export type DialogueNode = {
	id: string, -- unique per NPC
	speakerName: string,
	speakerTitle: string?,
	text: string,
	eventOverride: { eventId: string, text: string }?,
	choices: { DialogueChoice }, -- non-terminal nodes carry >= 1 (catalog rule)
}

-- One NPC's full tree — the unit DialogueService validates and walks.
-- worldAnchor is the STATIC fallback position; see CANONICAL_ANCHORS below.
export type NPCProfile = {
	npcId: string,
	displayName: string,
	islandId: string, -- a real IslandService dig-site island id
	worldAnchor: { x: number, y: number, z: number },
	rootNodeId: string,
	nodes: { [string]: DialogueNode },
	actions: { [string]: DialogueReward }?, -- optional npcId-wide action lookup keyed by action id
}

--------------------------------------------------------------------------------
-- CANONICAL_ANCHORS (SPEC-DIALOGUE-SYSTEM §7)
--
-- STATIC FALLBACK ONLY: dynamic resolution via the CollectionService tag
-- "NPCAnchor" + NPCId attribute is authoritative in DialogueService; these
-- values are the C-22 planned modernized island centers — re-verify against
-- the tree after Claim C-22 merges. Catalogs reference this table (they never
-- re-hardcode coordinates), and Dialogue.spec asserts each NPC's
-- worldAnchor matches its entry here.
--------------------------------------------------------------------------------

local CANONICAL_ANCHORS: { [string]: { x: number, y: number, z: number } } = {
	harbor_master = { x = -410, y = 3.5, z = 880 },
	pagoda_elder = { x = 1330, y = 2.5, z = -2320 },
	reef_diver = { x = -2480, y = 2.5, z = 2530 },
	contraband_jack = { x = 5140, y = 2.5, z = 450 },
	bone_scavenger = { x = 6180, y = 2.5, z = -3700 },
	ruin_explorer = { x = -3860, y = 2.5, z = -2660 },
	captured_mate = { x = -6290, y = 2.5, z = -5090 },
	beacon_keeper = { x = 3410, y = 2.5, z = -9590 },
}

-- Deep freeze (same policy as CombatData: these tables cross service
-- boundaries and no consumer may mutate them).
local function freezeDeep(value: any): ()
	if type(value) ~= "table" then
		return
	end
	local tbl = value :: { [any]: any }
	for _, item in tbl do
		freezeDeep(item)
	end
	if not table.isfrozen(tbl) then
		-- The guard is REQUIRED: shared anchors are frozen TWICE — a catalog's
		-- worldAnchor IS its CANONICAL_ANCHORS entry, already frozen by
		-- Types.luau — and table.freeze THROWS on an already-frozen table
		-- ("table is already frozen", metatable or not — verified in this
		-- runtime). CombatData's guard-free freezeDeep never re-visits a
		-- frozen table, so it needs no guard.
		table.freeze(tbl)
	end
end

freezeDeep(CANONICAL_ANCHORS)

return table.freeze({
	CANONICAL_ANCHORS = CANONICAL_ANCHORS,
})
