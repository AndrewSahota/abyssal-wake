--!strict
-- DialogueData/Catalogs/PirateFort — captured_mate "Barnaby" tree
-- (SPEC-DIALOGUE-SYSTEM §7/§8). Pure data: requires only the package Types module. Fortress
-- lore and plunder/kraken warnings; the raid-guidance branch is gated on
-- minBoatTier = 2 (spec §8 item 12 — a tier-1 starter hull cannot attempt
-- it; the boundary is exercised in Dialogue.spec). No invented game figures.

local Types = require(script.Parent.Parent.Types)

local raidPactAction: Types.DialogueReward = {
	id = "raid_pact",
	doubloons = 75, -- TUNE AT PLAYTEST
}

local PirateFort: Types.NPCProfile = {
	npcId = "captured_mate",
	displayName = "Barnaby",
	islandId = "pirate_fort",
	worldAnchor = Types.CANONICAL_ANCHORS.captured_mate,
	rootNodeId = "greet",
	nodes = {
		greet = {
			id = "greet",
			speakerName = "Barnaby",
			speakerTitle = "Captured Mate",
			text = "Barnaby, captured mate — captured, not kept. The fort's crew counts hulls that moor too close.",
			choices = {
				{
					-- §8 item 12: raid guidance needs a hull that survives the
					-- curtain fire — boatTier >= 2 (SHOP_CATALOG Track A).
					id = "ask_raid",
					label = "How do we hit the fort stores?",
					nextNodeId = "raid_guidance",
					condition = {
						minBoatTier = 2,
					},
				},
				{
					id = "ask_fort",
					label = "Who built this bastion?",
					nextNodeId = "fortress_lore",
				},
				{
					id = "ask_waters",
					label = "What hunts these waters?",
					nextNodeId = "plunder_warn",
				},
			},
		},
		raid_guidance = {
			id = "raid_guidance",
			speakerName = "Barnaby",
			speakerTitle = "Captured Mate",
			text = "A tier-2 hull takes their curtain fire and still rows home. Wait for the watch change; the gate stands open a breath.",
			choices = {
				{
					-- Reward completion choice, re-gated on the §8 item 12 tier:
					-- the service is STATELESS (it scans every node for the choiceId),
					-- so the raid_guidance entry gate alone cannot stop a tier-1
					-- client from naming plan_raid directly (Harbor's re-gate pattern).
					id = "plan_raid",
					label = "I'll wait for the watch change.",
					nextNodeId = nil, -- terminal
					condition = {
						minBoatTier = 2,
					},
					action = raidPactAction,
				},
			},
		},
		fortress_lore = {
			id = "fortress_lore",
			speakerName = "Barnaby",
			speakerTitle = "Captured Mate",
			text = "Basalt stacks and stolen cannon — the crew that raised it never paid a shipwright a doubloon.",
			choices = {
				{
					id = "fort_end",
					label = "Stolen cannon, then. Fair.",
					nextNodeId = nil, -- terminal
				},
			},
		},
		plunder_warn = {
			id = "plunder_warn",
			speakerName = "Barnaby",
			speakerTitle = "Captured Mate",
			text = "The deep band past this island is kraken water. When the sea goes still, be somewhere else.",
			choices = {
				{
					id = "warn_end",
					label = "Still sea, gone sailor.",
					nextNodeId = nil, -- terminal
				},
			},
		},
	},
	actions = {
		raid_pact = raidPactAction,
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

freezeDeep(PirateFort)

return PirateFort
