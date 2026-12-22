--!strict
-- DialogueData/Catalogs/WhisperingCove — reef_diver "Coral Coral" tree
-- (SPEC-DIALOGUE-SYSTEM §7/§8). Pure data: requires only the package Types module. Cryptic
-- tide-prophecy flavor, a warning against shallow reef navigation (the REAL
-- hazard: IslandService REEF_DPS = 5 damage per second inside the reef
-- band), a compass hint toward Smuggler's Atoll via clientSignal
-- "revealWaypoint:SmugglersAtoll", and a traveler check gated on the REAL
-- "desert_chart" id (CHART_CATALOG). No invented game figures.

local Types = require(script.Parent.Parent.Types)

local reefRouteAction: Types.DialogueReward = {
	id = "reef_route",
	doubloons = 25, -- TUNE AT PLAYTEST
	clientSignal = "revealWaypoint:SmugglersAtoll",
}

local WhisperingCove: Types.NPCProfile = {
	npcId = "reef_diver",
	displayName = "Coral Coral",
	islandId = "whispering_cove",
	worldAnchor = Types.CANONICAL_ANCHORS.reef_diver,
	rootNodeId = "greet",
	nodes = {
		greet = {
			id = "greet",
			speakerName = "Coral Coral",
			speakerTitle = "Reef Diver",
			text = "Coral Coral sees what the tide brings in. You came in loud — the cove heard you a mile out.",
			choices = {
				{
					id = "ask_reefs",
					label = "How do I avoid the reefs?",
					nextNodeId = "reef_warning",
				},
				{
					id = "ask_compass",
					label = "Which way to better waters?",
					nextNodeId = "compass_hint",
				},
				{
					-- Traveler check: the desert chart (CHART_CATALOG) marks the
					-- deep-water route a prophecy-teller would respect.
					id = "ask_prophecy",
					label = "Heard any tide prophecies?",
					nextNodeId = "tide_prophecy",
					condition = {
						requiredChart = "desert_chart",
					},
				},
			},
		},
		reef_warning = {
			id = "reef_warning",
			speakerName = "Coral Coral",
			speakerTitle = "Reef Diver",
			text = "The shallow reefs scrape five damage a second — hold for the deep channel and mind your speed.",
			choices = {
				{
					id = "reef_end",
					label = "Deep channel it is.",
					nextNodeId = nil, -- terminal
				},
			},
		},
		compass_hint = {
			id = "compass_hint",
			speakerName = "Coral Coral",
			speakerTitle = "Reef Diver",
			text = "Smuggler's Atoll lies east where the stilted docks lean crooked. Divers call the ring honest — mostly.",
			choices = {
				{
					id = "mark_route",
					label = "Point me east.",
					nextNodeId = nil, -- terminal
					action = reefRouteAction,
				},
			},
		},
		tide_prophecy = {
			id = "tide_prophecy",
			speakerName = "Coral Coral",
			speakerTitle = "Reef Diver",
			text = "When the desert moon drowns, the cove speaks twice: once for the patient, once for the greedy. Listen once.",
			choices = {
				{
					id = "prophecy_end",
					label = "I'll listen once.",
					nextNodeId = nil, -- terminal
				},
			},
		},
	},
	actions = {
		reef_route = reefRouteAction,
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

freezeDeep(WhisperingCove)

return WhisperingCove
