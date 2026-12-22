--!strict
-- DialogueData/Catalogs/Cherry — pagoda_elder "Master Ren" tree
-- (SPEC-DIALOGUE-SYSTEM §7/§8). Pure data: requires only the package Types module. THE CUJ 2
-- TREE: the root "Present the sacred petals" choice requires 3× petalRelic
-- (a REAL TREASURE_CATALOG id, Cherry dig table) and consumes them for a
-- doubloon blessing. The derived default flag
-- "dlg:done:pagoda_elder:petal_blessing" implements CUJ 3 — once blessed,
-- the petal option is hidden (forbiddenFlags on the same choice) and a
-- greeting alternative replaces it (requiredFlags on that choice). Only
-- real ids are used; no other game figures are invented.

local Types = require(script.Parent.Parent.Types)

local petalBlessingAction: Types.DialogueReward = {
	id = "petal_blessing",
	doubloons = 120, -- TUNE AT PLAYTEST
	consumedItem = { itemId = "petalRelic", count = 3 },
}

local Cherry: Types.NPCProfile = {
	npcId = "pagoda_elder",
	displayName = "Master Ren",
	islandId = "cherry_blossom",
	worldAnchor = Types.CANONICAL_ANCHORS.pagoda_elder,
	rootNodeId = "greet",
	nodes = {
		greet = {
			id = "greet",
			speakerName = "Master Ren",
			speakerTitle = "Pagoda Elder",
			text = "Welcome, traveler. The pagoda blossoms open only once a season — and only for the patient.",
			choices = {
				{
					-- THE CUJ 2 choice: requires + consumes 3× petalRelic. After
					-- the blessing lands, the derived completion flag makes this
					-- choice fail (already_done server-side; forbidden_flag hides
					-- it client-side) — CUJ 3.
					id = "present_petals",
					label = "Present the sacred petals",
					nextNodeId = nil, -- terminal: the blessing ends the visit
					condition = {
						requiredItem = { itemId = "petalRelic", count = 3 },
						forbiddenFlags = { "dlg:done:pagoda_elder:petal_blessing" },
					},
					action = petalBlessingAction,
				},
				{
					id = "ask_blossoms",
					label = "What makes the petals sacred?",
					nextNodeId = "petal_lore",
				},
				{
					-- CUJ 3 greeting alternative: only offered once blessed.
					id = "blessed_visit",
					label = "I carry your ward, Elder.",
					nextNodeId = "blessed_talk",
					condition = {
						requiredFlags = { "dlg:done:pagoda_elder:petal_blessing" },
					},
				},
			},
		},
		petal_lore = {
			id = "petal_lore",
			speakerName = "Master Ren",
			speakerTitle = "Pagoda Elder",
			text = "Each petal carries a season of blossom-gathered luck; three offerings renew the pagoda's ward.",
			choices = {
				{
					id = "lore_end",
					label = "A fair ward it is.",
					nextNodeId = nil, -- terminal
				},
			},
		},
		blessed_talk = {
			id = "blessed_talk",
			speakerName = "Master Ren",
			speakerTitle = "Pagoda Elder",
			text = "The ward is renewed — walk gently, and the lagoon will favor your sails.",
			choices = {
				{
					id = "thanks_end",
					label = "Thank you, Master Ren.",
					nextNodeId = nil, -- terminal
				},
			},
		},
	},
	actions = {
		petal_blessing = petalBlessingAction,
	},
}

-- Deep freeze (CombatData policy: these tables cross service boundaries).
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

freezeDeep(Cherry)

return Cherry
