--!strict
-- DialogueData/Catalogs/Burnt — beacon_keeper "Ignis" tree
-- (SPEC-DIALOGUE-SYSTEM §7/§8). Pure data: requires only the package Types module. Deep-sea
-- kraken warnings and abyssal lore; the exchange action consumes 2× ashGem
-- (a REAL TREASURE_CATALOG id, Burnt dig table) for doubloons; the chart
-- ambition phrased generically around the REAL "burnt_chart" id
-- (CHART_CATALOG) without inventing prices or dates. No invented figures.

local Types = require(script.Parent.Parent.Types)

local ashTradeAction: Types.DialogueReward = {
	id = "ash_trade",
	doubloons = 100, -- TUNE AT PLAYTEST
	consumedItem = { itemId = "ashGem", count = 2 },
}

local Burnt: Types.NPCProfile = {
	npcId = "beacon_keeper",
	displayName = "Ignis",
	islandId = "burnt",
	worldAnchor = Types.CANONICAL_ANCHORS.beacon_keeper,
	rootNodeId = "greet",
	nodes = {
		greet = {
			id = "greet",
			speakerName = "Ignis",
			speakerTitle = "Beacon Keeper",
			text = "Ignis keeps the burnt beacon. The island burned once; the sea remembers, and so do I.",
			choices = {
				{
					id = "offer_ash",
					label = "Trade 2 ash gems.",
					nextNodeId = nil, -- terminal
					action = ashTradeAction,
				},
				{
					id = "ask_kraken",
					label = "How close can I sail to the deep?",
					nextNodeId = "kraken_warn",
				},
				{
					id = "ask_beacon",
					label = "Will the charts reach here?",
					nextNodeId = "beacon_ambition",
				},
			},
		},
		kraken_warn = {
			id = "kraken_warn",
			speakerName = "Ignis",
			speakerTitle = "Beacon Keeper",
			text = "Past the crag the water drops black. The kraken takes three hands to fight and one to mourn — keep your eye sharp.",
			choices = {
				{
					id = "kraken_end",
					label = "Eye sharp, sails ready.",
					nextNodeId = nil, -- terminal
				},
			},
		},
		beacon_ambition = {
			id = "beacon_ambition",
			speakerName = "Ignis",
			speakerTitle = "Beacon Keeper",
			text = "A burnt_chart would put the abyss on paper, but the cartographers want no part of these waters. Perhaps you'll change that.",
			choices = {
				{
					id = "ambition_end",
					label = "Perhaps I will.",
					nextNodeId = nil, -- terminal
				},
			},
		},
	},
	actions = {
		ash_trade = ashTradeAction,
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

freezeDeep(Burnt)

return Burnt
