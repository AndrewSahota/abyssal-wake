--!strict
-- DialogueData/Catalogs/Desert — bone_scavenger "Scraps" tree
-- (SPEC-DIALOGUE-SYSTEM §7/§8). Pure data: requires only the package Types module. Wreck
-- excavation lore; the deep-ruins branch is gated on the REAL "desert_chart"
-- id (CHART_CATALOG); the exchange action consumes 4× wreckScrap (a REAL
-- TREASURE_CATALOG id, Desert dig table) for doubloons. No invented game
-- figures.

local Types = require(script.Parent.Parent.Types)

local scrapTradeAction: Types.DialogueReward = {
	id = "scrap_trade",
	doubloons = 60, -- TUNE AT PLAYTEST
	consumedItem = { itemId = "wreckScrap", count = 4 },
}

local ruinSecretAction: Types.DialogueReward = {
	id = "ruin_secret",
	doubloons = 80, -- TUNE AT PLAYTEST
}

local Desert: Types.NPCProfile = {
	npcId = "bone_scavenger",
	displayName = "Scraps",
	islandId = "desert",
	worldAnchor = Types.CANONICAL_ANCHORS.bone_scavenger,
	rootNodeId = "greet",
	nodes = {
		greet = {
			id = "greet",
			speakerName = "Scraps",
			speakerTitle = "Bone Scavenger",
			text = "Scraps digs where the wrecks cough up iron. Bring scrap, leave doubloons — and don't touch the ribs.",
			choices = {
				{
					id = "trade_scrap",
					label = "Trade 4 wreck scrap.",
					nextNodeId = nil, -- terminal
					action = scrapTradeAction,
				},
				{
					id = "ask_wrecks",
					label = "What sank all these wrecks?",
					nextNodeId = "wreck_talk",
				},
				{
					-- Chart-gated deep-ruins branch (desert_chart, CHART_CATALOG).
					id = "ask_ruins",
					label = "What's under the deep dunes?",
					nextNodeId = "deep_ruins",
					condition = {
						requiredChart = "desert_chart",
					},
				},
			},
		},
		wreck_talk = {
			id = "wreck_talk",
			speakerName = "Scraps",
			speakerTitle = "Bone Scavenger",
			text = "Storms and worse. The ribs ain't whales, friend — whatever picked those hulls clean had more arms than two.",
			choices = {
				{
					id = "wreck_end",
					label = "More arms than two. Noted.",
					nextNodeId = nil, -- terminal
				},
			},
		},
		deep_ruins = {
			id = "deep_ruins",
			speakerName = "Scraps",
			speakerTitle = "Bone Scavenger",
			text = "Under the dunes there's a doorway older than the charts. The glass out there hums when the wind lines up.",
			choices = {
				{
					id = "dig_secret",
					label = "I'll dig where it hums.",
					nextNodeId = nil, -- terminal
					action = ruinSecretAction,
				},
			},
		},
	},
	actions = {
		scrap_trade = scrapTradeAction,
		ruin_secret = ruinSecretAction,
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

freezeDeep(Desert)

return Desert
