--!strict
-- DialogueData/Catalogs/SmugglersAtoll — contraband_jack "Sly Jack" tree
-- (SPEC-DIALOGUE-SYSTEM §7/§8). Pure data: requires only the package Types module. Black-
-- market banter and high-risk exchange flavor. The "wares" node carries an
-- eventOverride on the REAL LiveOps event id "goldenCurrent"
-- (LiveOpsConfig), and one choice is gated on condition activeEventId =
-- "goldenCurrent" — the event-exclusive dialogue demonstration. No invented
-- game figures.

local Types = require(script.Parent.Parent.Types)

local currentDealAction: Types.DialogueReward = {
	id = "current_deal",
	doubloons = 60, -- TUNE AT PLAYTEST
}

local SmugglersAtoll: Types.NPCProfile = {
	npcId = "contraband_jack",
	displayName = "Sly Jack",
	islandId = "smugglers_atoll",
	worldAnchor = Types.CANONICAL_ANCHORS.contraband_jack,
	rootNodeId = "greet",
	nodes = {
		greet = {
			id = "greet",
			speakerName = "Sly Jack",
			speakerTitle = "Stall Keeper",
			text = "Sly Jack trades in what won't float a vendor's ledger. You didn't hear the dock creak from me.",
			choices = {
				{
					id = "ask_wares",
					label = "What's on the stall today?",
					nextNodeId = "wares",
				},
				{
					id = "ask_risk",
					label = "Isn't this a risky harbor?",
					nextNodeId = "risk_talk",
				},
			},
		},
		wares = {
			id = "wares",
			speakerName = "Sly Jack",
			speakerTitle = "Stall Keeper",
			text = "Today's stall: the usual salvage, nothing the museum would ask about.",
			-- Event-exclusive text while the goldenCurrent live-ops event runs.
			eventOverride = {
				eventId = "goldenCurrent",
				text = "The golden current runs — and what it washes in is yours to carry off, friend. Look sharp.",
			},
			choices = {
				{
					-- Event-gated exchange: only executable while goldenCurrent
					-- is the active LiveOps event (service passes the id in).
					id = "event_deal",
					label = "Take the current deal.",
					nextNodeId = nil, -- terminal
					condition = {
						activeEventId = "goldenCurrent",
					},
					action = currentDealAction,
				},
				{
					id = "browse_end",
					label = "Just looking.",
					nextNodeId = nil, -- terminal
				},
			},
		},
		risk_talk = {
			id = "risk_talk",
			speakerName = "Sly Jack",
			speakerTitle = "Stall Keeper",
			text = "Risk is the atoll's rent. Patrols come with the season — sail light, and never anchor in the lagoon mouth.",
			choices = {
				{
					id = "risk_end",
					label = "I sail light.",
					nextNodeId = nil, -- terminal
				},
			},
		},
	},
	actions = {
		current_deal = currentDealAction,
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

freezeDeep(SmugglersAtoll)

return SmugglersAtoll
