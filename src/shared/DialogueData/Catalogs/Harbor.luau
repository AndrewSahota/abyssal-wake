--!strict
-- DialogueData/Catalogs/Harbor — harbor_master "Captain Corcoran" tree
-- (SPEC-DIALOGUE-SYSTEM §7/§8). Pure data: requires only the package Types module (type
-- position + the shared CANONICAL_ANCHORS table — coordinates are never
-- re-hardcoded here). New-player orientation plus a small STAGED lore arc:
-- stage 2/3 choices are gated by requiredFlags on the previous stage's
-- default completion key ("dlg:done:harbor_master:<actionId>", spec §6) —
-- the arc demonstrates the milestone semantics DialogueService re-validates
-- server-side. Chart lore cites the REAL CHART_CATALOG desert_chart price
-- (350) with a hedged phrasing; no other game figures are invented.

local Types = require(script.Parent.Parent.Types)

-- Stage 1: the navigation briefing. Doubloons TUNE AT PLAYTEST (25–150 band).
local briefedAction: Types.DialogueReward = {
	id = "briefed",
	doubloons = 25, -- TUNE AT PLAYTEST
	clientSignal = "revealWaypoint:CherryLagoon",
}

-- Stage 2: the morning-tide read.
local tidesReadAction: Types.DialogueReward = {
	id = "tides_read",
	doubloons = 40, -- TUNE AT PLAYTEST
}

-- Stage 3: the harbor-lore oath.
local loreSwornAction: Types.DialogueReward = {
	id = "lore_sworn",
	doubloons = 50, -- TUNE AT PLAYTEST
}

local Harbor: Types.NPCProfile = {
	npcId = "harbor_master",
	displayName = "Captain Corcoran",
	islandId = "harbor",
	worldAnchor = Types.CANONICAL_ANCHORS.harbor_master,
	rootNodeId = "greet",
	nodes = {
		greet = {
			id = "greet",
			speakerName = "Captain Corcoran",
			speakerTitle = "Harbor Master",
			text = "Ahoy! Corcoran, harbor master. Moorings fill fast on a market day — mind the bell post.",
			choices = {
				{
					id = "ask_waters",
					label = "How do I sail these waters?",
					nextNodeId = "briefing",
				},
				{
					id = "ask_charts",
					label = "What lies beyond the bay?",
					nextNodeId = "charts_lore",
				},
				{
					-- Stage 2 entry: gated on the stage 1 briefing flag.
					id = "ask_tides",
					label = "Any word on the tides?",
					nextNodeId = "tides",
					condition = {
						requiredFlags = { "dlg:done:harbor_master:briefed" },
					},
				},
				{
					-- Stage 3 entry: gated on the stage 2 tide-read flag.
					id = "ask_lore",
					label = "Tell me the harbor's story.",
					nextNodeId = "lore",
					condition = {
						requiredFlags = { "dlg:done:harbor_master:tides_read" },
					},
				},
			},
		},
		briefing = {
			id = "briefing",
			speakerName = "Captain Corcoran",
			speakerTitle = "Harbor Master",
			text = "Keep to the channel markers and moor at a free slot — the recall bell brings a drifting boat home.",
			choices = {
				{
					id = "accept_briefing",
					label = "Understood, Captain.",
					nextNodeId = nil, -- terminal: the briefing ends the visit
					action = briefedAction,
				},
			},
		},
		charts_lore = {
			id = "charts_lore",
			speakerName = "Captain Corcoran",
			speakerTitle = "Harbor Master",
			text = "The CartographerStand on this pier sells sea charts; the desert_chart ran 350 doubloons last I heard, but prices shift.",
			choices = {
				{
					id = "chart_note",
					label = "I'll save my doubloons.",
					nextNodeId = nil, -- terminal
				},
			},
		},
		tides = {
			id = "tides",
			speakerName = "Captain Corcoran",
			speakerTitle = "Harbor Master",
			text = "The morning tide runs fair past Cherry Blossom Lagoon; afternoon squalls come fast, so sail early.",
			choices = {
				{
					-- Stage 2 completion choice, re-gated on the stage 1 key.
					id = "mark_tides",
					label = "I'll sail on the morning tide.",
					nextNodeId = nil, -- terminal
					condition = {
						requiredFlags = { "dlg:done:harbor_master:briefed" },
					},
					action = tidesReadAction,
				},
			},
		},
		lore = {
			id = "lore",
			speakerName = "Captain Corcoran",
			speakerTitle = "Harbor Master",
			text = "Old hands say the harbor bell was cast from a kraken-wrecked hull. Ring it once for luck — but never twice.",
			choices = {
				{
					-- Stage 3 completion choice, re-gated on the stage 2 key.
					id = "lore_sworn",
					label = "Once for luck, never twice.",
					nextNodeId = nil, -- terminal
					condition = {
						requiredFlags = { "dlg:done:harbor_master:tides_read" },
					},
					action = loreSwornAction,
				},
			},
		},
	},
	actions = {
		briefed = briefedAction,
		tides_read = tidesReadAction,
		lore_sworn = loreSwornAction,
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

freezeDeep(Harbor)

return Harbor
