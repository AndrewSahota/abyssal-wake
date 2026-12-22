--!strict
-- DialogueData/Catalogs/Jungle — ruin_explorer "Dr. Aris" tree
-- (SPEC-DIALOGUE-SYSTEM §7/§8). Pure data: requires only the package Types module. Ziggurat
-- lore; the chart branch is gated on the REAL "jungle_chart" id
-- (CHART_CATALOG); the exchange action consumes 1× jadeIdol (a REAL
-- TREASURE_CATALOG id, Jungle dig table) for a larger reward. The field-work
-- action sets triggerQuestType to "dig_any_five" — a REAL DAILY_QUEST_CATALOG
-- id (ProfileData), never an invented one. No other invented game figures.

local Types = require(script.Parent.Parent.Types)

local idolExchangeAction: Types.DialogueReward = {
	id = "idol_exchange",
	doubloons = 150, -- TUNE AT PLAYTEST
	consumedItem = { itemId = "jadeIdol", count = 1 },
}

local surveyLeadAction: Types.DialogueReward = {
	id = "survey_lead",
	doubloons = 40, -- TUNE AT PLAYTEST
	-- Real DAILY_QUEST_CATALOG id (ProfileData §9.2); DialogueService decides
	-- whether/when the trigger fires — this table only names it.
	triggerQuestType = "dig_any_five",
}

local Jungle: Types.NPCProfile = {
	npcId = "ruin_explorer",
	displayName = "Dr. Aris",
	islandId = "jungle",
	worldAnchor = Types.CANONICAL_ANCHORS.ruin_explorer,
	rootNodeId = "greet",
	nodes = {
		greet = {
			id = "greet",
			speakerName = "Dr. Aris",
			speakerTitle = "Ruin Explorer",
			text = "Dr. Aris, ruin society. The ziggurat predates every chart we own — help me and I'll make it worth your salt.",
			choices = {
				{
					id = "offer_idol",
					label = "Offer the jade idol.",
					nextNodeId = nil, -- terminal
					action = idolExchangeAction,
				},
				{
					-- Chart-gated ziggurat branch (jungle_chart, CHART_CATALOG).
					id = "ask_ziggurat",
					label = "What do you know of the ziggurat?",
					nextNodeId = "ziggurat_lore",
					condition = {
						requiredChart = "jungle_chart",
					},
				},
				{
					id = "ask_work",
					label = "Any field work going?",
					nextNodeId = "field_work",
				},
			},
		},
		ziggurat_lore = {
			id = "ziggurat_lore",
			speakerName = "Dr. Aris",
			speakerTitle = "Ruin Explorer",
			text = "The stepped pyramid keeps its own calendar; every stone we catalog shifts the count. The canopy hides the rest.",
			choices = {
				{
					id = "ziggurat_end",
					label = "Let it keep its calendar.",
					nextNodeId = nil, -- terminal
				},
			},
		},
		field_work = {
			id = "field_work",
			speakerName = "Dr. Aris",
			speakerTitle = "Ruin Explorer",
			text = "A good survey needs five clean digs, anywhere the soil turns. Fill my ledger and the society pays.",
			choices = {
				{
					id = "take_survey",
					label = "I'll take the survey.",
					nextNodeId = nil, -- terminal
					action = surveyLeadAction,
				},
			},
		},
	},
	actions = {
		idol_exchange = idolExchangeAction,
		survey_lead = surveyLeadAction,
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

freezeDeep(Jungle)

return Jungle
