--!strict
-- DialogueData — headless NPC dialogue data layer (SPEC-DIALOGUE-SYSTEM
-- §2/§3/§6/§7/§8), the shared half of registered claim C-23. Pure data +
-- pure helpers: no services, no instances, no remotes — DialogueService
-- (server, built in the claim's parallel lane) consumes this facade
-- verbatim and invents no schema (CONTRACT §3.2 policy). Client UI rendering
-- is PC1's lane: a DialogueController stub is deliberately NOT part of
-- C-23's registered file set.
--
-- C-23 file map (this lane):
--   src/shared/DialogueData/Types.luau            §2 schema + §7 CANONICAL_ANCHORS
--   src/shared/DialogueData/DialogueValidator.luau §3 pure predicates/deltas
--   src/shared/DialogueData/init.luau             this facade/aggregator
--   src/shared/DialogueData/Catalogs/*.luau       the 8 island catalogs (§7/§8)
--   src/shared/DialogueData/README.md             tree-authoring guide
--   src/tests/Dialogue.spec.luau                  the §8 item 18 suite
-- plus the two authorized carve-outs: two CONTRACT.md §4 remote rows and the
-- ProfileData DOUBLOON_SOURCES "dialogueReward" entry. The remaining lane
-- files (server DialogueService + main.server.lua wiring) belong to the
-- claim's server half.
--
-- Aggregator contract: catalogs are required in the stable island order
-- (§7) and indexed by npcId — a duplicate npcId, duplicate node id, or
-- duplicate choice id WITHIN an NPC throws at require time (fail-fast
-- registry; the same violations are asserted independently by
-- Dialogue.spec). Everything is deep-frozen before export.
--
-- Require style: INSTANCE-style requires throughout the package — the
-- codebase's only proven dual-runtime pattern (ProfileSanitize/init.luau
-- `require(script.Parent.ProfileData)`; Telemetry/init.luau
-- `require(script.Types)`). Rojo folds this folder into a single
-- DialogueData ModuleScript (init.luau as its source, the sibling files and
-- the Catalogs folder as its children), so `script` here IS that
-- ModuleScript and every package member is reachable as a child.
-- run.luau's Lune loader stubs the script tree for the spec; production
-- modules are never reshaped for it.

local Types = require(script.Types)
local Validator = require(script.DialogueValidator)

-- Stable island order (SPEC-DIALOGUE-SYSTEM §7/§8): harbor → cherry →
-- whispering cove → smugglers atoll → desert → jungle → pirate fort → burnt.
local ALL_NPCS: { Types.NPCProfile } = {
	require(script.Catalogs.Harbor),
	require(script.Catalogs.Cherry),
	require(script.Catalogs.WhisperingCove),
	require(script.Catalogs.SmugglersAtoll),
	require(script.Catalogs.Desert),
	require(script.Catalogs.Jungle),
	require(script.Catalogs.PirateFort),
	require(script.Catalogs.Burnt),
}

--------------------------------------------------------------------------------
-- Fail-fast registry build
--------------------------------------------------------------------------------

local BY_ID: { [string]: Types.NPCProfile } = {}

for _, npc in ALL_NPCS do
	if BY_ID[npc.npcId] ~= nil then
		error("DialogueData: duplicate npcId '" .. npc.npcId .. "' across catalogs")
	end

	-- Choice ids are unique per NPC (they seed the client's DialogueAction
	-- payload and the dlg:done flag namespace); node ids are unique per NPC
	-- because nextNodeId resolution assumes it. Both are catalog rules that
	-- Dialogue.spec also asserts — enforced here so a bad catalog can never
	-- boot the server.
	local seenNodes: { [string]: true } = {}
	local seenChoices: { [string]: true } = {}
	for _, node in npc.nodes do
		if seenNodes[node.id] then
			error("DialogueData: duplicate node id '" .. node.id .. "' in catalog '" .. npc.npcId .. "'")
		end
		seenNodes[node.id] = true
		for _, choice in node.choices do
			if seenChoices[choice.id] then
				error("DialogueData: duplicate choice id '" .. choice.id .. "' in catalog '" .. npc.npcId .. "'")
			end
			seenChoices[choice.id] = true
		end
	end

	BY_ID[npc.npcId] = npc
end

--------------------------------------------------------------------------------
-- Freezing — deep-frozen (CombatData policy: these tables cross service
-- boundaries and no consumer may mutate them). The catalogs already freeze
-- themselves; the facade freezes its own aggregates.
--------------------------------------------------------------------------------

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

freezeDeep(BY_ID)
freezeDeep(ALL_NPCS)

local DialogueData = {}

function DialogueData.getNPC(npcId: string): Types.NPCProfile?
	return BY_ID[npcId]
end

function DialogueData.getAllNPCs(): { Types.NPCProfile }
	return ALL_NPCS
end

function DialogueData.getIslandNPCs(islandId: string): { Types.NPCProfile }
	local result: { Types.NPCProfile } = {}
	for _, npc in ALL_NPCS do
		if npc.islandId == islandId then
			table.insert(result, npc)
		end
	end
	return result
end

DialogueData.Types = Types
DialogueData.Validator = Validator

table.freeze(DialogueData)

return DialogueData
