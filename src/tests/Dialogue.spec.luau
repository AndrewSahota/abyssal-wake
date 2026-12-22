--!strict
-- DialogueData spec (src/shared/DialogueData/** + the two authorized
-- carve-out touchpoints: ProfileData's dialogueReward source and the questFlags
-- dialogue-namespace doc).
-- DialogueData's package modules require each other through the Roblox
-- instance tree (the ProfileSanitize/Telemetry precedent), which Lune cannot
-- resolve, so run.luau loads them through a loadstring environment that stubs
-- `script` and `require` (the ProfileSanitize posture). The loaded module
-- arrives here via TestEZ's extraEnvironment as `TestShared.DialogueData`;
-- LiveOpsConfig/ProfileData are pure and required directly.

local LiveOpsConfig = require("../shared/LiveOpsConfig")
local ProfileData = require("../shared/ProfileData")

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

-- The 8 canonical npcId → islandId pairs (SPEC-DIALOGUE-SYSTEM §7/§8; the
-- island ids are the REAL IslandService dig-site ids).
local CANONICAL_ISLANDS: { [string]: string } = {
	harbor_master = "harbor",
	pagoda_elder = "cherry_blossom",
	reef_diver = "whispering_cove",
	contraband_jack = "smugglers_atoll",
	bone_scavenger = "desert",
	ruin_explorer = "jungle",
	captured_mate = "pirate_fort",
	beacon_keeper = "burnt",
}

-- The stable §7/§8 island order the aggregator must preserve.
local EXPECTED_ORDER: { string } = {
	"harbor_master",
	"pagoda_elder",
	"reef_diver",
	"contraband_jack",
	"bone_scavenger",
	"ruin_explorer",
	"captured_mate",
	"beacon_keeper",
}

-- A valid full Profile (a fresh newProfile() clone — never the shared
-- DEFAULT_PROFILE) with test tweaks applied on top.
local function makeProfile(overrides: { [string]: any }?): ProfileData.Profile
	local profile = ProfileData.newProfile()
	if overrides ~= nil then
		for key, value in overrides :: { [string]: any } do
			(profile :: any)[key] = value
		end
	end
	return profile
end

-- The service's consumption routine, mirrored EXACTLY from EconomyService's
-- consumeKeyItem (EconomyService/init.luau :274): reverse loop, stacks whose
-- count drops to 0 are REMOVED so the array never carries count-0 husks
-- (CONTRACT §1 array-shape rule).
local function consumeItem(profile: ProfileData.Profile, itemId: string, count: number)
	local remaining = count
	for index = #profile.treasureInventory, 1, -1 do
		local stack = profile.treasureInventory[index]
		if stack.itemId == itemId then
			if stack.count <= remaining then
				remaining -= stack.count
				table.remove(profile.treasureInventory, index)
			else
				stack.count -= remaining
				remaining = 0
			end
			if remaining == 0 then
				break
			end
		end
	end
end

return function()
	local DialogueData = TestShared.DialogueData
	local Types = DialogueData.Types
	local Validator = DialogueData.Validator

	-- One choice by id within a node.
	local function findChoice(npc: Types.NPCProfile, nodeId: string, choiceId: string): Types.DialogueChoice
		for _, choice in npc.nodes[nodeId].choices do
			if choice.id == choiceId then
				return choice
			end
		end
		error("no choice '" .. choiceId .. "' in node '" .. nodeId .. "' of '" .. npc.npcId .. "'")
	end

	--------------------------------------------------------------------------------
	-- Catalog registry
	--------------------------------------------------------------------------------

	describe("catalog registry", function()
		it("registers exactly the 8 canonical npcIds", function()
			local npcs = DialogueData.getAllNPCs()
			expect(#npcs).to.equal(8)
			for _, npc in npcs do
				expect(CANONICAL_ISLANDS[npc.npcId] ~= nil).to.equal(true)
				expect(DialogueData.getNPC(npc.npcId)).to.equal(npc)
			end
		end)

		it("keeps the stable §7/§8 island order", function()
			local npcs = DialogueData.getAllNPCs()
			for index, npcId in EXPECTED_ORDER do
				expect(npcs[index].npcId).to.equal(npcId)
			end
		end)

		it("getNPC returns nil for unknown ids", function()
			expect(DialogueData.getNPC("kraken_boss")).to.equal(nil)
		end)

		it("getIslandNPCs returns exactly the island's NPC", function()
			for npcId, islandId in CANONICAL_ISLANDS do
				local islandNpcs = DialogueData.getIslandNPCs(islandId)
				expect(#islandNpcs).to.equal(1)
				expect(islandNpcs[1].npcId).to.equal(npcId)
			end
			expect(#DialogueData.getIslandNPCs("midSea")).to.equal(0)
		end)
	end)

	--------------------------------------------------------------------------------
	-- Catalog integrity (all 8 NPCs)
	--------------------------------------------------------------------------------

	describe("catalog integrity (all 8 NPCs)", function()
		local npcs = DialogueData.getAllNPCs()

		it("gives every NPC a resolvable rootNodeId", function()
			for _, npc in npcs do
				expect(npc.nodes[npc.rootNodeId] ~= nil).to.equal(true)
			end
		end)

		it("resolves every choice.nextNodeId or leaves it nil-by-design", function()
			for _, npc in npcs do
				for _, node in npc.nodes do
					for _, choice in node.choices do
						if choice.nextNodeId ~= nil then
							expect(npc.nodes[choice.nextNodeId :: string] ~= nil).to.equal(true)
						end
					end
				end
			end
		end)

		it("has no unreachable nodes (every node walks from the root)", function()
			for _, npc in npcs do
				local visited: { [string]: true } = {}
				local queue = { npc.rootNodeId }
				while #queue > 0 do
					local nodeId = table.remove(queue) :: string
					if visited[nodeId] then
						continue
					end
					visited[nodeId] = true
					for _, choice in npc.nodes[nodeId].choices do
						if choice.nextNodeId ~= nil then
							table.insert(queue, choice.nextNodeId :: string)
						end
					end
				end
				local nodeCount = 0
				for _ in npc.nodes do
					nodeCount += 1
				end
				local visitCount = 0
				for _ in visited do
					visitCount += 1
				end
				expect(visitCount).to.equal(nodeCount)
			end
		end)

		it("carries no duplicate choice ids within an NPC (and every node has a choice)", function()
			for _, npc in npcs do
				local seenChoices: { [string]: true } = {}
				for _, node in npc.nodes do
					expect(#node.choices >= 1).to.equal(true)
					for _, choice in node.choices do
						expect(seenChoices[choice.id]).never.to.be.ok()
						seenChoices[choice.id] = true
					end
				end
			end
		end)

		it("uses only real IslandService dig-site island ids", function()
			for _, npc in npcs do
				expect(npc.islandId).to.equal(CANONICAL_ISLANDS[npc.npcId])
			end
		end)

		it("matches worldAnchor to CANONICAL_ANCHORS per NPC", function()
			for _, npc in npcs do
				local anchor = Types.CANONICAL_ANCHORS[npc.npcId]
				expect(anchor ~= nil).to.equal(true)
				expect(npc.worldAnchor.x).to.equal(anchor.x)
				expect(npc.worldAnchor.y).to.equal(anchor.y)
				expect(npc.worldAnchor.z).to.equal(anchor.z)
			end
		end)

		it("keeps choice labels and node texts non-empty", function()
			for _, npc in npcs do
				expect(#npc.displayName > 0).to.equal(true)
				expect(#npc.rootNodeId > 0).to.equal(true)
				for _, node in npc.nodes do
					expect(#node.id > 0).to.equal(true)
					expect(#node.speakerName > 0).to.equal(true)
					expect(#node.text > 0).to.equal(true)
					for _, choice in node.choices do
						expect(#choice.id > 0).to.equal(true)
						expect(#choice.label > 0).to.equal(true)
						expect(#choice.label <= 40).to.equal(true)
					end
				end
			end
		end)

		it("indexes every choice action in the NPC's actions map", function()
			for _, npc in npcs do
				expect(npc.actions ~= nil).to.equal(true)
				for _, node in npc.nodes do
					for _, choice in node.choices do
						if choice.action ~= nil then
							local action = npc.actions :: { [string]: Types.DialogueReward }
							expect(action[choice.action.id]).to.equal(choice.action)
						end
					end
				end
			end
		end)

		it("deep-freezes every catalog table", function()
			for _, npc in npcs do
				expect(table.isfrozen(npc)).to.equal(true)
				expect(table.isfrozen(npc.nodes)).to.equal(true)
				expect(table.isfrozen(npc.actions)).to.equal(true)
				expect(table.isfrozen(npc.worldAnchor)).to.equal(true)
				for _, node in npc.nodes do
					expect(table.isfrozen(node)).to.equal(true)
					expect(table.isfrozen(node.choices)).to.equal(true)
					for _, choice in node.choices do
						expect(table.isfrozen(choice)).to.equal(true)
					end
				end
				for _, action in npc.actions :: { [string]: Types.DialogueReward } do
					expect(table.isfrozen(action)).to.equal(true)
				end
			end
			expect(table.isfrozen(Types.CANONICAL_ANCHORS)).to.equal(true)
			expect(table.isfrozen(DialogueData)).to.equal(true)
			expect(table.isfrozen(Validator)).to.equal(true)
		end)
	end)

	--------------------------------------------------------------------------------
	-- Real-id pins (catalogs may cite ONLY real ids)
	--------------------------------------------------------------------------------

	describe("real-id pins", function()
		it("cites only TREASURE_CATALOG item ids", function()
			for _, npc in DialogueData.getAllNPCs() do
				for _, node in npc.nodes do
					for _, choice in node.choices do
						if choice.condition ~= nil and choice.condition.requiredItem ~= nil then
							local requiredItem = choice.condition.requiredItem :: { itemId: string, count: number }
							expect(ProfileData.TREASURE_CATALOG[requiredItem.itemId] ~= nil).to.equal(true)
						end
						if choice.action ~= nil and choice.action.consumedItem ~= nil then
							local consumedItem = choice.action.consumedItem :: { itemId: string, count: number }
							expect(ProfileData.TREASURE_CATALOG[consumedItem.itemId] ~= nil).to.equal(true)
						end
					end
				end
			end
		end)

		it("cites only CHART_CATALOG chart ids", function()
			for _, npc in DialogueData.getAllNPCs() do
				for _, node in npc.nodes do
					for _, choice in node.choices do
						if choice.condition ~= nil and choice.condition.requiredChart ~= nil then
							local chart = choice.condition.requiredChart :: string
							expect(ProfileData.CHART_CATALOG[chart] ~= nil).to.equal(true)
						end
					end
				end
			end
		end)

		it("cites only LiveOpsConfig event ids", function()
			local eventIds: { [string]: true } = {}
			for _, event in LiveOpsConfig.LAUNCH_EVENTS do
				eventIds[event.id] = true
			end
			for _, npc in DialogueData.getAllNPCs() do
				for _, node in npc.nodes do
					if node.eventOverride ~= nil then
						local eventOverride = node.eventOverride :: { eventId: string, text: string }
						expect(eventIds[eventOverride.eventId]).to.equal(true)
					end
					for _, choice in node.choices do
						if choice.condition ~= nil and choice.condition.activeEventId ~= nil then
							expect(eventIds[choice.condition.activeEventId :: string]).to.equal(true)
						end
					end
				end
			end
		end)

		it("cites only DAILY_QUEST_CATALOG triggerQuestType ids", function()
			for _, npc in DialogueData.getAllNPCs() do
				for _, node in npc.nodes do
					for _, choice in node.choices do
						if choice.action ~= nil and choice.action.triggerQuestType ~= nil then
							local questId = choice.action.triggerQuestType :: string
							expect(ProfileData.DAILY_QUEST_CATALOG[questId] ~= nil).to.equal(true)
						end
					end
				end
			end
		end)

		it("keeps every reward doubloon value inside the 25-150 TUNE band", function()
			for _, npc in DialogueData.getAllNPCs() do
				for _, node in npc.nodes do
					for _, choice in node.choices do
						if choice.action ~= nil and choice.action.doubloons ~= nil then
							local amount = choice.action.doubloons :: number
							expect(amount >= 25 and amount <= 150).to.equal(true)
						end
					end
				end
			end
		end)
	end)

	--------------------------------------------------------------------------------
	-- revealWaypoint clientSignal consistency (SPEC-DIALOGUE-INTEGRATION §5.4 /
	-- WP-02 Task 3)
	--
	-- CompassController is a client UI module and NOT Lune-loadable, so the
	-- compass's known island id set is mirrored here as PURE DATA (source of
	-- truth: src/client/CompassController/init.luau POINTS/ISLAND_DISPLAY +
	-- ISLAND_ALIASES + normalizeIslandKey). The cross-check fails loudly the
	-- moment a catalog adds a "revealWaypoint:<id>" clientSignal that no
	-- island defines — the same data-mirror posture as the rollBoardForDay
	-- pin in the QuestService bridging tests below.
	--------------------------------------------------------------------------------

	describe("revealWaypoint clientSignal consistency", function()
		-- Mirrored verbatim from CompassController POINTS keys.
		local KNOWN_ISLAND_KEYS: { [string]: boolean } = {
			harbor = true,
			cherry_blossom = true,
			whispering_cove = true,
			smugglers_atoll = true,
			desert = true,
			jungle = true,
			pirate_fort = true,
			burnt = true,
			vendor = true,
			museum = true,
		}

		-- Mirrored verbatim from CompassController ISLAND_ALIASES.
		local ISLAND_ALIASES: { [string]: string } = {
			harborbay = "harbor",
			harborisland = "harbor",
			cherrylagoon = "cherry_blossom",
			cherryisland = "cherry_blossom",
			whisperingcove = "whispering_cove",
			whisperingcoveisland = "whispering_cove",
			smugglersatoll = "smugglers_atoll",
			smugglersatollisland = "smugglers_atoll",
			desertshoals = "desert",
			desertisland = "desert",
			jungleruins = "jungle",
			jungleisland = "jungle",
			piratefort = "pirate_fort",
			piratefortisland = "pirate_fort",
			burntisland = "burnt",
		}

		-- Mirrored EXACTLY from CompassController normalizeIslandKey.
		local function normalizeIslandKey(key: string): string
			local direct = string.lower(key)
			if KNOWN_ISLAND_KEYS[direct] then
				return direct
			end
			local stripped = string.gsub(direct, "[%s_%-]", "")
			if ISLAND_ALIASES[stripped] ~= nil then
				return ISLAND_ALIASES[stripped]
			end
			local noIsland = string.gsub(stripped, "island$", "")
			if ISLAND_ALIASES[noIsland] ~= nil then
				return ISLAND_ALIASES[noIsland]
			end
			return direct
		end

		it("resolves every revealWaypoint clientSignal to a known island", function()
			local signalCount = 0
			for _, npc in DialogueData.getAllNPCs() do
				for _, node in npc.nodes do
					for _, choice in node.choices do
						-- clientSignal rides the action's DialogueReward (echoed
						-- to the client on success — Types.luau).
						local action = choice.action
						if action ~= nil and type(action.clientSignal) == "string" then
							local islandId = string.match(action.clientSignal :: string, "^revealWaypoint:(.+)$")
							if islandId ~= nil then
								signalCount += 1
								expect(KNOWN_ISLAND_KEYS[normalizeIslandKey(islandId)]).to.equal(true)
							end
						end
					end
				end
			end
			-- The two live §5.4 signals stay pinned (Harbor → CherryLagoon,
			-- WhisperingCove → SmugglersAtoll): a catalog that drops them all
			-- should be a deliberate, reviewed change, never an accident.
			expect(signalCount >= 2).to.equal(true)
		end)
	end)

	--------------------------------------------------------------------------------
	-- Condition evaluation (spec §3 fixed order)
	--------------------------------------------------------------------------------

	describe("isConditionMet", function()
		it("passes an empty condition for any profile", function()
			local profile = makeProfile()
			local ok, reason = Validator.isConditionMet(profile, "harbor_master", {}, nil)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)
		end)

		it("requires every requiredFlag", function()
			local profile = makeProfile({ questFlags = { flagA = true, flagB = true } })
			local ok, reason =
				Validator.isConditionMet(profile, "harbor_master", { requiredFlags = { "flagA", "flagB" } }, nil)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)

			local partial = makeProfile({ questFlags = { flagA = true } })
			local ok2, reason2 =
				Validator.isConditionMet(partial, "harbor_master", { requiredFlags = { "flagA", "flagB" } }, nil)
			expect(ok2).to.equal(false)
			expect(reason2).to.equal("missing_flag")
		end)

		it("rejects when any forbiddenFlag is present", function()
			local condition = { forbiddenFlags = { "dlg:done:pagoda_elder:petal_blessing" } }
			local clean = makeProfile()
			local ok, reason = Validator.isConditionMet(clean, "pagoda_elder", condition, nil)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)

			local done = makeProfile({ questFlags = { ["dlg:done:pagoda_elder:petal_blessing"] = true } })
			local ok2, reason2 = Validator.isConditionMet(done, "pagoda_elder", condition, nil)
			expect(ok2).to.equal(false)
			expect(reason2).to.equal("forbidden_flag")
		end)

		it("enforces minDoubloons with an exact >= boundary", function()
			local condition = { minDoubloons = 100 }
			local ok, reason =
				Validator.isConditionMet(makeProfile({ doubloons = 100 }), "harbor_master", condition, nil)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)
			local ok2, reason2 =
				Validator.isConditionMet(makeProfile({ doubloons = 99 }), "harbor_master", condition, nil)
			expect(ok2).to.equal(false)
			expect(reason2).to.equal("insufficient_doubloons")
		end)

		it("counts requiredItem across ALL stacks, including split stacks", function()
			local condition = { requiredItem = { itemId = "petalRelic", count = 3 } }
			local split = makeProfile({
				treasureInventory = {
					{ itemId = "petalRelic", count = 2 },
					{ itemId = "shell", count = 1 },
					{ itemId = "petalRelic", count = 1 },
				},
			})
			local ok, reason = Validator.isConditionMet(split, "pagoda_elder", condition, nil)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)

			local short = makeProfile({
				treasureInventory = {
					{ itemId = "petalRelic", count = 2 },
					{ itemId = "shell", count = 1 },
					{ itemId = "petalRelic", count = 1 },
				},
			})
			local ok2, reason2 = Validator.isConditionMet(
				short,
				"pagoda_elder",
				{ requiredItem = { itemId = "petalRelic", count = 5 } },
				nil
			)
			expect(ok2).to.equal(false)
			expect(reason2).to.equal("missing_item")
		end)

		it("requires the exact chart in mapsOwned", function()
			local condition = { requiredChart = "desert_chart" }
			local ok, reason = Validator.isConditionMet(
				makeProfile({ mapsOwned = { desert_chart = true } }),
				"bone_scavenger",
				condition,
				nil
			)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)
			local ok2, reason2 = Validator.isConditionMet(
				makeProfile({ mapsOwned = { jungle_chart = true } }),
				"bone_scavenger",
				condition,
				nil
			)
			expect(ok2).to.equal(false)
			expect(reason2).to.equal("missing_chart")
		end)

		it("enforces minBoatTier with an exact boundary", function()
			local condition = { minBoatTier = 2 }
			local ok, reason =
				Validator.isConditionMet(makeProfile({ upgrades = { boatTier = 2 } }), "captured_mate", condition, nil)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)
			local ok2, reason2 =
				Validator.isConditionMet(makeProfile({ upgrades = { boatTier = 1 } }), "captured_mate", condition, nil)
			expect(ok2).to.equal(false)
			expect(reason2).to.equal("boat_tier")
		end)

		it("rejects an activeEventId mismatch (including when no event is active)", function()
			local condition = { activeEventId = "goldenCurrent" }
			local ok, reason = Validator.isConditionMet(makeProfile(), "contraband_jack", condition, "goldenCurrent")
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)
			local ok2, reason2 = Validator.isConditionMet(makeProfile(), "contraband_jack", condition, "pirateArmada")
			expect(ok2).to.equal(false)
			expect(reason2).to.equal("event_mismatch")
			local ok3, reason3 = Validator.isConditionMet(makeProfile(), "contraband_jack", condition, nil)
			expect(ok3).to.equal(false)
			expect(reason3).to.equal("event_mismatch")
		end)

		it("returns the FIRST failure's reason in the spec's fixed order", function()
			-- requiredFlags fails before the also-unmet minDoubloons.
			local ok, reason = Validator.isConditionMet(
				makeProfile({ doubloons = 0 }),
				"harbor_master",
				{ requiredFlags = { "nope" }, minDoubloons = 100 },
				nil
			)
			expect(ok).to.equal(false)
			expect(reason).to.equal("missing_flag")
		end)
	end)

	--------------------------------------------------------------------------------
	-- canExecuteAction (spec §3)
	--------------------------------------------------------------------------------

	describe("canExecuteAction", function()
		local petalBlessing = DialogueData.getNPC("pagoda_elder").actions.petal_blessing

		it("derives the default completion flag key dlg:done:<npcId>:<actionId>", function()
			local fresh = makeProfile({
				treasureInventory = { { itemId = "petalRelic", count = 3 } },
			})
			local ok, reason = Validator.canExecuteAction(fresh, "pagoda_elder", petalBlessing)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)

			local done = makeProfile({ questFlags = { ["dlg:done:pagoda_elder:petal_blessing"] = true } })
			local ok2, reason2 = Validator.canExecuteAction(done, "pagoda_elder", petalBlessing)
			expect(ok2).to.equal(false)
			expect(reason2).to.equal("already_done")
		end)

		it("lets an explicit grantFlag override the derived key", function()
			local action: Types.DialogueReward = { id = "custom", grantFlag = "custom:flag" }
			-- The DERIVED key being set does not block a grantFlag action.
			local derivedOnly = makeProfile({ questFlags = { ["dlg:done:harbor_master:custom"] = true } })
			local ok, reason = Validator.canExecuteAction(derivedOnly, "harbor_master", action)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)
			-- The OVERRIDE key being set does block it.
			local overridden = makeProfile({ questFlags = { ["custom:flag"] = true } })
			local ok2, reason2 = Validator.canExecuteAction(overridden, "harbor_master", action)
			expect(ok2).to.equal(false)
			expect(reason2).to.equal("already_done")
		end)

		it("rejects idempotency BEFORE affordability (already_done wins)", function()
			local doneAndPoor = makeProfile({
				doubloons = 0,
				questFlags = { ["dlg:done:pagoda_elder:petal_blessing"] = true },
			})
			local ok, reason = Validator.canExecuteAction(doneAndPoor, "pagoda_elder", petalBlessing)
			expect(ok).to.equal(false)
			expect(reason).to.equal("already_done")
		end)

		it("rejects when the consumed item is short across stacks", function()
			local action: Types.DialogueReward = {
				id = "scrap_trade",
				consumedItem = { itemId = "wreckScrap", count = 4 },
			}
			local short = makeProfile({
				treasureInventory = {
					{ itemId = "wreckScrap", count = 1 },
					{ itemId = "wreckScrap", count = 1 },
				},
			})
			local ok, reason = Validator.canExecuteAction(short, "bone_scavenger", action)
			expect(ok).to.equal(false)
			expect(reason).to.equal("insufficient_item")

			local covered = makeProfile({
				treasureInventory = {
					{ itemId = "wreckScrap", count = 1 },
					{ itemId = "wreckScrap", count = 3 },
				},
			})
			local ok2, reason2 = Validator.canExecuteAction(covered, "bone_scavenger", action)
			expect(ok2).to.equal(true)
			expect(reason2).to.equal(nil)
		end)
	end)

	--------------------------------------------------------------------------------
	-- canExecuteChoice (spec §3 atomic combine)
	--------------------------------------------------------------------------------

	describe("canExecuteChoice", function()
		it("allows a choice whose condition and action both pass", function()
			local npc = DialogueData.getNPC("pagoda_elder")
			local choice = findChoice(npc, "greet", "present_petals")
			local rich = makeProfile({
				treasureInventory = { { itemId = "petalRelic", count = 3 } },
			})
			local ok, reason = Validator.canExecuteChoice(rich, "pagoda_elder", choice, nil)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)
		end)

		it("rejects with the condition's reason when the condition fails", function()
			local npc = DialogueData.getNPC("pagoda_elder")
			local choice = findChoice(npc, "greet", "present_petals")
			local poor = makeProfile() -- no petalRelic at all
			local ok, reason = Validator.canExecuteChoice(poor, "pagoda_elder", choice, nil)
			expect(ok).to.equal(false)
			expect(reason).to.equal("missing_item")
		end)

		it("rejects with the action's reason when only the action fails (atomic)", function()
			local npc = DialogueData.getNPC("harbor_master")
			local choice = findChoice(npc, "tides", "mark_tides")
			-- Condition passes (briefing flag set) but the action is already done.
			local done = makeProfile({
				questFlags = {
					["dlg:done:harbor_master:briefed"] = true,
					["dlg:done:harbor_master:tides_read"] = true,
				},
			})
			local ok, reason = Validator.canExecuteChoice(done, "harbor_master", choice, nil)
			expect(ok).to.equal(false)
			expect(reason).to.equal("already_done")
		end)
	end)

	--------------------------------------------------------------------------------
	-- applyActionDeltas (spec §3, pure)
	--------------------------------------------------------------------------------

	describe("applyActionDeltas", function()
		it("reports the doubloons delta, the consumed item echo, and the flag key", function()
			local action = DialogueData.getNPC("pagoda_elder").actions.petal_blessing
			local profile = makeProfile()
			local delta, consumedItem, flagKey = Validator.applyActionDeltas(profile, "pagoda_elder", action)
			expect(delta).to.equal(120)
			expect(consumedItem ~= nil).to.equal(true)
			expect((consumedItem :: { itemId: string, count: number }).itemId).to.equal("petalRelic")
			expect((consumedItem :: { itemId: string, count: number }).count).to.equal(3)
			expect(flagKey).to.equal("dlg:done:pagoda_elder:petal_blessing")
		end)

		it("returns the grantFlag override as the commit key", function()
			local action: Types.DialogueReward = { id = "custom", grantFlag = "custom:flag", doubloons = 30 }
			local profile = makeProfile()
			local delta, consumedItem, flagKey = Validator.applyActionDeltas(profile, "harbor_master", action)
			expect(delta).to.equal(30)
			expect(consumedItem).to.equal(nil)
			expect(flagKey).to.equal("custom:flag")
		end)

		it("defaults the delta to 0 for an action without doubloons and always derives a key", function()
			local action: Types.DialogueReward = { id = "noted" }
			local profile = makeProfile()
			local delta, _consumedItem, flagKey = Validator.applyActionDeltas(profile, "harbor_master", action)
			expect(delta).to.equal(0)
			expect(flagKey).to.equal("dlg:done:harbor_master:noted")
		end)

		it("never mutates the profile (pure)", function()
			local action = DialogueData.getNPC("pagoda_elder").actions.petal_blessing
			local profile = makeProfile({
				doubloons = 50,
				treasureInventory = { { itemId = "petalRelic", count = 3 } },
			})
			local doubloonsBefore = profile.doubloons
			local stacksBefore = #profile.treasureInventory
			local flagsBefore = 0
			for _ in profile.questFlags do
				flagsBefore += 1
			end
			Validator.applyActionDeltas(profile, "pagoda_elder", action)
			expect(profile.doubloons).to.equal(doubloonsBefore)
			expect(#profile.treasureInventory).to.equal(stacksBefore)
			local flagsAfter = 0
			for _ in profile.questFlags do
				flagsAfter += 1
			end
			expect(flagsAfter).to.equal(flagsBefore)
		end)
	end)

	--------------------------------------------------------------------------------
	-- Replay prevention — CUJ 2 end-to-end, purely simulated (CUJ 3)
	--------------------------------------------------------------------------------

	describe("replay prevention (CUJ 2 → CUJ 3)", function()
		it("makes the petal blessing one-shot through the derived flag", function()
			local npc = DialogueData.getNPC("pagoda_elder")
			local choice = findChoice(npc, "greet", "present_petals")
			expect(choice.id).to.equal("present_petals")

			-- Pass 1: the traveler presents 3 sacred petals.
			local overrides = {
				doubloons = 25,
				treasureInventory = {
					{ itemId = "petalRelic", count = 2 },
					{ itemId = "shell", count = 1 },
					{ itemId = "petalRelic", count = 1 },
				},
			}
			local first = makeProfile(overrides)
			local ok, reason = Validator.canExecuteChoice(first, "pagoda_elder", choice, nil)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)

			-- The service applies the deltas to a fresh clone of the same state.
			local second = makeProfile(overrides)
			local delta, consumedItem, flagKey =
				Validator.applyActionDeltas(second, "pagoda_elder", choice.action :: Types.DialogueReward)
			second.doubloons += delta
			local item = consumedItem :: { itemId: string, count: number }
			consumeItem(second, item.itemId, item.count)
			second.questFlags[flagKey] = true

			-- The consume idiom pruned the emptied petalRelic stacks (array-shape rule).
			expect(#second.treasureInventory).to.equal(1)
			expect(second.treasureInventory[1].itemId).to.equal("shell")
			expect(second.doubloons).to.equal(25 + 120)
			expect(second.questFlags[flagKey]).to.equal(true)

			-- Pass 2: re-opening the dialogue — CUJ 3 rejects the replay. The
			-- choice's forbiddenFlags condition fires FIRST in the atomic
			-- combine (hiding the option client-side); the raw action still
			-- reports the server-level already_done idempotency.
			local ok2, reason2 = Validator.canExecuteChoice(second, "pagoda_elder", choice, nil)
			expect(ok2).to.equal(false)
			expect(reason2).to.equal("forbidden_flag")
			local ok3, reason3 =
				Validator.canExecuteAction(second, "pagoda_elder", choice.action :: Types.DialogueReward)
			expect(ok3).to.equal(false)
			expect(reason3).to.equal("already_done")
		end)

		it("hides the consumed option and offers the blessed greeting alternative instead", function()
			local npc = DialogueData.getNPC("pagoda_elder")
			local petals = findChoice(npc, "greet", "present_petals")
			local alternative = findChoice(npc, "greet", "blessed_visit")

			local blessed = makeProfile({
				questFlags = { ["dlg:done:pagoda_elder:petal_blessing"] = true },
			})
			local okPetals, reasonPetals = Validator.canExecuteChoice(blessed, "pagoda_elder", petals, nil)
			expect(okPetals).to.equal(false)
			expect(reasonPetals).to.equal("forbidden_flag")

			local okAlt, reasonAlt = Validator.canExecuteChoice(blessed, "pagoda_elder", alternative, nil)
			expect(okAlt).to.equal(true)
			expect(reasonAlt).to.equal(nil)

			local unblessed = makeProfile()
			local okAlt2, reasonAlt2 = Validator.canExecuteChoice(unblessed, "pagoda_elder", alternative, nil)
			expect(okAlt2).to.equal(false)
			expect(reasonAlt2).to.equal("missing_flag")
		end)
	end)

	--------------------------------------------------------------------------------
	-- Catalog-level gating spot checks
	--------------------------------------------------------------------------------

	describe("catalog gating", function()
		it("stages the harbor lore arc behind the briefing/tide-read flags", function()
			local npc = DialogueData.getNPC("harbor_master")
			local askTides = findChoice(npc, "greet", "ask_tides")
			local askLore = findChoice(npc, "greet", "ask_lore")

			local fresh = makeProfile()
			local okTides, reasonTides = Validator.canExecuteChoice(fresh, "harbor_master", askTides, nil)
			expect(okTides).to.equal(false)
			expect(reasonTides).to.equal("missing_flag")
			local okLore, _reason = Validator.canExecuteChoice(fresh, "harbor_master", askLore, nil)
			expect(okLore).to.equal(false)

			local briefed = makeProfile({ questFlags = { ["dlg:done:harbor_master:briefed"] = true } })
			local okTides2, reasonTides2 = Validator.canExecuteChoice(briefed, "harbor_master", askTides, nil)
			expect(okTides2).to.equal(true)
			expect(reasonTides2).to.equal(nil)
			local okLore2, reasonLore2 = Validator.canExecuteChoice(briefed, "harbor_master", askLore, nil)
			expect(okLore2).to.equal(false)
			expect(reasonLore2).to.equal("missing_flag")

			local caughtUp = makeProfile({
				questFlags = {
					["dlg:done:harbor_master:briefed"] = true,
					["dlg:done:harbor_master:tides_read"] = true,
				},
			})
			local okLore3, reasonLore3 = Validator.canExecuteChoice(caughtUp, "harbor_master", askLore, nil)
			expect(okLore3).to.equal(true)
			expect(reasonLore3).to.equal(nil)
		end)

		it("gates the cove prophecy behind the desert chart", function()
			local npc = DialogueData.getNPC("reef_diver")
			local askProphecy = findChoice(npc, "greet", "ask_prophecy")
			local ok, reason = Validator.canExecuteChoice(makeProfile(), "reef_diver", askProphecy, nil)
			expect(ok).to.equal(false)
			expect(reason).to.equal("missing_chart")
			local ok2, reason2 = Validator.canExecuteChoice(
				makeProfile({ mapsOwned = { desert_chart = true } }),
				"reef_diver",
				askProphecy,
				nil
			)
			expect(ok2).to.equal(true)
			expect(reason2).to.equal(nil)
		end)

		it("gates the smuggler event deal on the goldenCurrent live event", function()
			local npc = DialogueData.getNPC("contraband_jack")
			local eventDeal = findChoice(npc, "wares", "event_deal")
			local ok, reason = Validator.canExecuteChoice(makeProfile(), "contraband_jack", eventDeal, nil)
			expect(ok).to.equal(false)
			expect(reason).to.equal("event_mismatch")
			local ok2, reason2 =
				Validator.canExecuteChoice(makeProfile(), "contraband_jack", eventDeal, "goldenCurrent")
			expect(ok2).to.equal(true)
			expect(reason2).to.equal(nil)
		end)

		it("gates the pirate raid branch at the boatTier 2 boundary", function()
			local npc = DialogueData.getNPC("captured_mate")
			local askRaid = findChoice(npc, "greet", "ask_raid")
			local ok, reason = Validator.canExecuteChoice(makeProfile(), "captured_mate", askRaid, nil)
			expect(ok).to.equal(false)
			expect(reason).to.equal("boat_tier")
			local ok2, reason2 =
				Validator.canExecuteChoice(makeProfile({ upgrades = { boatTier = 2 } }), "captured_mate", askRaid, nil)
			expect(ok2).to.equal(true)
			expect(reason2).to.equal(nil)
		end)

		it("re-gates the raid reward choice at the boatTier 2 boundary (stateless service)", function()
			local npc = DialogueData.getNPC("captured_mate")
			local planRaid = findChoice(npc, "raid_guidance", "plan_raid")
			local ok, reason = Validator.canExecuteChoice(makeProfile(), "captured_mate", planRaid, nil)
			expect(ok).to.equal(false)
			expect(reason).to.equal("boat_tier")
			local ok2, reason2 =
				Validator.canExecuteChoice(makeProfile({ upgrades = { boatTier = 2 } }), "captured_mate", planRaid, nil)
			expect(ok2).to.equal(true)
			expect(reason2).to.equal(nil)
		end)
	end)

	--------------------------------------------------------------------------------
	-- CANONICAL_ANCHORS literal pins (SPEC-DIALOGUE-SYSTEM §7)
	--------------------------------------------------------------------------------

	describe("CANONICAL_ANCHORS literal pins", function()
		-- Regression insurance against a Types typo: the catalog-integrity test
		-- above compares worldAnchor to CANONICAL_ANCHORS tautologically (both
		-- sides come from the module), so it cannot catch a wrong coordinate.
		-- The 8 triples below are the SPEC §7 values, transcribed literally.
		it("matches the 8 spec §7 anchor triples exactly", function()
			local EXPECTED_ANCHORS: { [string]: { x: number, y: number, z: number } } = {
				harbor_master = { x = -410, y = 3.5, z = 880 },
				pagoda_elder = { x = 1330, y = 2.5, z = -2320 },
				reef_diver = { x = -2480, y = 2.5, z = 2530 },
				contraband_jack = { x = 5140, y = 2.5, z = 450 },
				bone_scavenger = { x = 6180, y = 2.5, z = -3700 },
				ruin_explorer = { x = -3860, y = 2.5, z = -2660 },
				captured_mate = { x = -6290, y = 2.5, z = -5090 },
				beacon_keeper = { x = 3410, y = 2.5, z = -9590 },
			}
			expect(#DialogueData.getAllNPCs()).to.equal(8)
			for npcId, expected in EXPECTED_ANCHORS do
				local anchor = Types.CANONICAL_ANCHORS[npcId]
				expect(anchor ~= nil).to.equal(true)
				expect(anchor.x).to.equal(expected.x)
				expect(anchor.y).to.equal(expected.y)
				expect(anchor.z).to.equal(expected.z)
			end
			-- No extra entries either: the pin is exact, not a superset check.
			for npcId in Types.CANONICAL_ANCHORS do
				expect(EXPECTED_ANCHORS[npcId] ~= nil).to.equal(true)
			end
		end)
	end)

	--------------------------------------------------------------------------------
	-- notifyDialogueQuest bridging (SPEC-DIALOGUE-INTEGRATION §5.3)
	--
	-- QuestService arrives through TestShared (run.luau loads the real
	-- src/server/QuestService/init.luau under service stubs — the same posture
	-- as the IslandService integration loader). The harness's fake
	-- ProfileService + DoubloonDelta remote record every fire so the tests can
	-- pin the sync→delta covenant addQuestProgress inherits.
	--------------------------------------------------------------------------------

	describe("notifyDialogueQuest bridging", function()
		local QuestService = TestShared.QuestService
		local harness = TestShared.QuestHarness
		local player = { UserId = 4242 } -- server-only API: identity is the only shape notifyDialogueQuest reads

		-- The §9.2 roll rule, replicated EXACTLY from QuestService (pools are
		-- the sorted catalog ids per slot; board[slotIndex] =
		-- pool[(dayNumber % #pool) + 1]) so the test derives today's board
		-- deterministically without a QuestService-internal read.
		local function rollBoardForDay(dayNumber: number): { string }
			local pools: { [string]: { string } } = { easy = {}, medium = {}, hard = {} }
			for questId, def in ProfileData.DAILY_QUEST_CATALOG do
				table.insert((pools :: any)[def.slot :: string], questId)
			end
			for _, pool in pools do
				table.sort(pool)
			end
			local board: { string } = {}
			for slotIndex, slot in { "easy", "medium", "hard" } do
				local pool = pools[slot]
				board[slotIndex] = pool[(dayNumber % #pool) + 1]
			end
			return board
		end

		it("rejects a non-string questId and an unknown catalog id", function()
			local profile = ProfileData.newProfile()
			harness.profile = profile
			expect(QuestService.notifyDialogueQuest(player, nil)).to.equal(false)
			expect(QuestService.notifyDialogueQuest(player, 12345)).to.equal(false)
			expect(QuestService.notifyDialogueQuest(player, "not_a_quest")).to.equal(false)
			-- Nothing was touched: no board roll side effects on the profile's
			-- daily layer beyond what ensureDailyState legitimately did, and no
			-- progress for the bogus id.
			expect(profile.daily.progress["not_a_quest"]).never.to.be.ok()
		end)

		it("ignores a real catalog id that is off today's board (pool id)", function()
			local board = rollBoardForDay(math.floor(os.time() / 86400))
			local offBoard: string? = nil
			for questId in ProfileData.DAILY_QUEST_CATALOG do
				if table.find(board, questId) == nil then
					offBoard = questId
					break
				end
			end
			expect(offBoard ~= nil).to.equal(true)

			local profile = ProfileData.newProfile()
			harness.profile = profile
			expect(QuestService.notifyDialogueQuest(player, offBoard :: string)).to.equal(false)
			expect(profile.daily.progress[offBoard :: string]).never.to.be.ok()
			expect(profile.daily.claimed[offBoard :: string]).never.to.be.ok()
		end)

		it("advances an on-board quest's daily progress (or completes a target-1 quest)", function()
			local onBoard = rollBoardForDay(math.floor(os.time() / 86400))[1]
			local profile = ProfileData.newProfile()
			harness.profile = profile
			local doubloonsBefore = profile.doubloons

			expect(QuestService.notifyDialogueQuest(player, onBoard)).to.equal(true)

			local completed = profile.daily.claimed[onBoard] == true
			if completed then
				-- A target-1 board quest: addQuestProgress auto-granted the
				-- frozen catalog reward through the §5.1 sync→delta covenant.
				local def = ProfileData.DAILY_QUEST_CATALOG[onBoard]
				expect(profile.doubloons).to.equal(doubloonsBefore + def.reward)
			else
				expect(profile.daily.progress[onBoard]).to.equal(1)
				expect(profile.doubloons).to.equal(doubloonsBefore)
			end
		end)

		it("completes and auto-grants the frozen reward when driven to target", function()
			local onBoard = rollBoardForDay(math.floor(os.time() / 86400))[1]
			local profile = ProfileData.newProfile()
			harness.profile = profile
			local doubloonsBefore = profile.doubloons

			-- Drive the quest to target one notify at a time (increment is 1).
			-- Max catalog target is 5000 (sail_five_k), so the loop is bounded.
			local claimed = false
			for _ = 1, 5001 do
				expect(QuestService.notifyDialogueQuest(player, onBoard)).to.equal(true)
				if profile.daily.claimed[onBoard] == true then
					claimed = true
					break
				end
			end
			expect(claimed).to.equal(true)

			local def = ProfileData.DAILY_QUEST_CATALOG[onBoard]
			expect(profile.doubloons).to.equal(doubloonsBefore + def.reward)

			-- The §3.3 covenant rides addQuestProgress unchanged: the last two
			-- harness events are ProfileSync STRICTLY before DoubloonDelta,
			-- with the frozen "quest" source id.
			local events = harness.events
			local lastDelta = events[#events]
			expect(lastDelta ~= nil and lastDelta.kind == "delta").to.equal(true)
			expect(lastDelta.source).to.equal(ProfileData.DOUBLOON_SOURCES.quest.id)
			expect(lastDelta.amount).to.equal(profile.doubloons)
			local lastSync = events[#events - 1]
			expect(lastSync ~= nil and lastSync.kind == "sync").to.equal(true)
		end)

		it("rolls the daily board on first touch (ensureDailyState runs)", function()
			local profile = ProfileData.newProfile()
			harness.profile = profile
			expect(profile.daily.boardDay).to.equal(0)
			expect(QuestService.notifyDialogueQuest(player, "dig_any_five") or true).to.equal(true)
			expect(profile.daily.boardDay).to.equal(math.floor(os.time() / 86400))
			expect(#profile.daily.questIds).to.equal(3)
		end)
	end)

	--------------------------------------------------------------------------------
	-- DOUBLOON_SOURCES registration (ProfileData carve-out)
	--------------------------------------------------------------------------------

	describe("DOUBLOON_SOURCES registration", function()
		it("registers the dialogueReward source for DialogueService", function()
			local source = ProfileData.DOUBLOON_SOURCES.dialogueReward
			expect(source ~= nil).to.equal(true)
			expect(source.id).to.equal("dialogueReward")
			expect(source.kind).to.equal("add")
			expect(source.owner).to.equal("DialogueService")
			expect(source.addedIn).to.equal("M6")
		end)

		it("keeps the pre-existing 13 sources untouched", function()
			expect(ProfileData.DOUBLOON_SOURCES.sell.kind).to.equal("add")
			expect(ProfileData.DOUBLOON_SOURCES.purchase.kind).to.equal("spend")
			expect(ProfileData.DOUBLOON_SOURCES.scoopTip.owner).to.equal("CrewService")
			local count = 0
			for _ in ProfileData.DOUBLOON_SOURCES do
				count += 1
			end
			expect(count).to.equal(14)
		end)
	end)

	--------------------------------------------------------------------------------
	-- isConditionMet edge cases + §3 fixed-order pins beyond flags-vs-doubloons
	--
	-- The reason strings are the DialogueActionResult contract consumers match
	-- on verbatim (DialogueValidator header), so EVERY adjacent pair of the
	-- fixed field order is pinned, not just the first one.
	--------------------------------------------------------------------------------

	describe("isConditionMet edge cases + order pins", function()
		it("passes vacuously on empty flag arrays", function()
			local ok, reason = Validator.isConditionMet(
				makeProfile(),
				"harbor_master",
				{ requiredFlags = {}, forbiddenFlags = {} },
				nil
			)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)
		end)

		it("passes a zero-count requiredItem against an empty inventory", function()
			local ok, reason = Validator.isConditionMet(
				makeProfile(),
				"pagoda_elder",
				{ requiredItem = { itemId = "petalRelic", count = 0 } },
				nil
			)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)
		end)

		it("passes minDoubloons = 0 at zero doubloons", function()
			local ok, reason =
				Validator.isConditionMet(makeProfile({ doubloons = 0 }), "harbor_master", { minDoubloons = 0 }, nil)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)
		end)

		it("reports forbidden_flag before an also-unmet minDoubloons", function()
			local ok, reason = Validator.isConditionMet(
				makeProfile({ doubloons = 0, questFlags = { done = true } }),
				"harbor_master",
				{ forbiddenFlags = { "done" }, minDoubloons = 100 },
				nil
			)
			expect(ok).to.equal(false)
			expect(reason).to.equal("forbidden_flag")
		end)

		it("reports missing_item before an also-unmet requiredChart", function()
			local ok, reason = Validator.isConditionMet(
				makeProfile({ mapsOwned = {} }),
				"bone_scavenger",
				{ requiredItem = { itemId = "petalRelic", count = 1 }, requiredChart = "desert_chart" },
				nil
			)
			expect(ok).to.equal(false)
			expect(reason).to.equal("missing_item")
		end)

		it("reports missing_chart before an also-unmet minBoatTier", function()
			local ok, reason = Validator.isConditionMet(
				makeProfile({ upgrades = { boatTier = 0 }, mapsOwned = {} }),
				"captured_mate",
				{ requiredChart = "desert_chart", minBoatTier = 2 },
				nil
			)
			expect(ok).to.equal(false)
			expect(reason).to.equal("missing_chart")
		end)

		it("reports boat_tier before an also-unmet activeEventId", function()
			local ok, reason = Validator.isConditionMet(
				makeProfile({ upgrades = { boatTier = 0 } }),
				"captured_mate",
				{ minBoatTier = 2, activeEventId = "goldenCurrent" },
				nil
			)
			expect(ok).to.equal(false)
			expect(reason).to.equal("boat_tier")
		end)
	end)

	--------------------------------------------------------------------------------
	-- canExecuteChoice atomic shape (no condition / no action legs)
	--------------------------------------------------------------------------------

	describe("canExecuteChoice atomic shape", function()
		it("passes a choice with neither condition nor action (pure navigation)", function()
			local ok, reason =
				Validator.canExecuteChoice(makeProfile(), "harbor_master", { id = "nav", label = "Go on" }, nil)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)
		end)

		it("validates the action even when the condition is absent", function()
			local choice: Types.DialogueChoice = {
				id = "repeat_me",
				label = "Again",
				action = { id = "repeat_me", doubloons = 30 },
			}
			local ok, reason = Validator.canExecuteChoice(makeProfile(), "harbor_master", choice, nil)
			expect(ok).to.equal(true)
			expect(reason).to.equal(nil)

			local done = makeProfile({ questFlags = { ["dlg:done:harbor_master:repeat_me"] = true } })
			local ok2, reason2 = Validator.canExecuteChoice(done, "harbor_master", choice, nil)
			expect(ok2).to.equal(false)
			expect(reason2).to.equal("already_done")
		end)
	end)

	--------------------------------------------------------------------------------
	-- CANONICAL_ANCHORS shared-table identity (Types.luau freeze-guard contract)
	--
	-- The literal-value pin above cannot catch a catalog re-hardcoding its
	-- coordinates into a fresh equal-valued table; the contract is that a
	-- catalog's worldAnchor IS the shared frozen CANONICAL_ANCHORS entry, so
	-- the freeze guard in init.luau/Types.luau stays load-bearing.
	--------------------------------------------------------------------------------

	describe("CANONICAL_ANCHORS shared-table identity", function()
		it("binds every catalog worldAnchor to the SAME table object as its anchor entry", function()
			for _, npc in DialogueData.getAllNPCs() do
				expect(npc.worldAnchor).to.equal(Types.CANONICAL_ANCHORS[npc.npcId])
			end
		end)
	end)

	--------------------------------------------------------------------------------
	-- DialogueService request pipeline (src/server/DialogueService/init.luau —
	-- SPEC-DIALOGUE-SYSTEM §4 execution flow)
	--
	-- The real server module is compiled here with loadstring into an
	-- environment stubbing game/script/require with harness fakes (the
	-- CombatData.spec local-loader posture; run.luau is not this lane's file).
	-- os.clock is a CONTROLLABLE fake, so the rate-limit tests are fully
	-- deterministic (no wall-clock waits). The remotes are plain-table mocks
	-- that record every reply, pinning gate order, the 0.2s SERVED-request
	-- interval, the flat 28-stud cutoff, and the §3.3 sync→delta covenant.
	--------------------------------------------------------------------------------

	describe("DialogueService request pipeline (Lune stub)", function()
		local Roblox = TestShared.Roblox
		local ServiceTypes = DialogueData.Types

		local function makeHarness(): any
			local fs = require("@lune/fs")
			local path = "src/server/DialogueService/init.luau"
			local source = fs.readFile(path)
			local chunk = assert(loadstring(source, "=" .. path))

			local state = {
				clock = 0,
				profile = nil :: any,
				writeSuspended = false,
				activeEventId = nil :: string?,
				events = {} :: { { [string]: any } },
				taggedAnchors = {} :: { any },
			}

			local dummySignal = {
				Connect = function(_self: any, _fn: any)
					return { Disconnect = function() end }
				end,
			}

			local actionHandler = nil :: ((player: any, npcId: any, choiceId: any) -> ())?

			local actionRemote = {
				Name = "DialogueAction",
				OnServerEvent = {
					Connect = function(_self: any, fn: any)
						actionHandler = fn
						return { Disconnect = function() end }
					end,
				},
			}
			local resultRemote = {
				Name = "DialogueActionResult",
				FireClient = function(
					_self: any,
					_player: any,
					success: any,
					npcId: any,
					choiceId: any,
					clientSignal: any,
					reason: any
				)
					table.insert(state.events, {
						kind = "result",
						success = success,
						npcId = npcId,
						choiceId = choiceId,
						clientSignal = clientSignal,
						reason = reason,
					})
				end,
			}
			local deltaRemote = {
				Name = "DoubloonDelta",
				FireClient = function(_self: any, _player: any, amount: any, doubloonSource: any)
					table.insert(state.events, { kind = "delta", amount = amount, source = doubloonSource })
				end,
			}

			local fakeProfileService = {
				isWriteSuspended = function(_self: any, _player: any): boolean
					return state.writeSuspended
				end,
				getProfile = function(_self: any, _player: any): any
					return state.profile
				end,
				fireSync = function(_self: any, _player: any)
					table.insert(state.events, { kind = "sync" })
				end,
			}
			local fakeLiveOpsService = {
				getActiveEvent = function(): any
					return { id = state.activeEventId }
				end,
			}

			local fakeServerParent = {
				WaitForChild = function(_self: any, name: string): any
					if name == "ProfileService" then
						return fakeProfileService
					elseif name == "LiveOpsService" then
						return fakeLiveOpsService
					end
					error("DialogueService (Lune stub): unexpected script.Parent WaitForChild " .. name)
				end,
			}

			local dialogueDataNode = {
				Types = DialogueData.Types,
				DialogueValidator = DialogueData.Validator,
				WaitForChild = function(self: any, name: string): any
					return (self :: any)[name]
				end,
			}
			local sharedNode = {
				ProfileData = ProfileData,
				DialogueData = dialogueDataNode,
				WaitForChild = function(self: any, name: string): any
					return (self :: any)[name]
				end,
			}
			local remotesNode = {
				DialogueAction = actionRemote,
				DialogueActionResult = resultRemote,
				DoubloonDelta = deltaRemote,
				WaitForChild = function(self: any, name: string, _timeout: number?): any
					return (self :: any)[name]
				end,
			}
			local replicatedStorageNode = {
				Shared = sharedNode,
				Remotes = remotesNode,
				WaitForChild = function(self: any, name: string): any
					return (self :: any)[name]
				end,
				FindFirstChild = function(self: any, name: string): any
					return (self :: any)[name]
				end,
			}

			local gameMock = {
				GetService = function(_self: any, serviceName: string): any
					if serviceName == "Players" then
						return { PlayerRemoving = dummySignal }
					elseif serviceName == "ReplicatedStorage" then
						return replicatedStorageNode
					elseif serviceName == "CollectionService" then
						return {
							GetTagged = function(_self2: any, _tag: string): any
								return state.taggedAnchors
							end,
						}
					end
					error("game:GetService (DialogueService Lune stub): unexpected service " .. tostring(serviceName))
				end,
			}

			-- Deterministic time: the harness clock stands in for os.clock.
			local fakeOs = setmetatable({
				clock = function(): number
					return state.clock
				end,
			}, { __index = os })

			local resolvable = {
				[ProfileData] = true,
				[DialogueData.Types] = true,
				[DialogueData.Validator] = true,
				[dialogueDataNode] = DialogueData,
				[fakeProfileService] = true,
				[fakeLiveOpsService] = true,
			}
			setfenv(
				chunk,
				setmetatable({
					script = { Parent = fakeServerParent, Name = "DialogueService" },
					game = gameMock,
					os = fakeOs,
					Vector3 = Roblox.Vector3,
					require = function(target: any): any
						local resolved = resolvable[target]
						if resolved == true then
							return target
						elseif resolved ~= nil then
							return resolved
						end
						error("DialogueService (Lune stub): unexpected require target " .. tostring(target))
					end,
				}, { __index = getfenv(chunk) })
			)

			local harness = {
				state = state,
				send = function(_self: any, player: any, npcId: any, choiceId: any)
					expect(actionHandler ~= nil).to.equal(true)
					local handler = actionHandler :: any
					handler(player, npcId, choiceId)
				end,
			}
			harness.service = chunk()
			harness.service.init()
			return harness
		end

		-- A fake Player: nil position = no character (GetPivot unreachable).
		local function makePlayer(userId: number, position: any?): any
			local character = nil
			if position ~= nil then
				character = {
					GetPivot = function()
						return { Position = position }
					end,
				}
			end
			return { UserId = userId, Character = character }
		end

		local function lastResult(events: { { [string]: any } }): any
			for index = #events, 1, -1 do
				if events[index].kind == "result" then
					return events[index]
				end
			end
			return nil
		end

		local function resultCount(events: { { [string]: any } }): number
			local count = 0
			for _, event in events do
				if event.kind == "result" then
					count += 1
				end
			end
			return count
		end

		local function anchorVector(npcId: string): any
			local anchor = ServiceTypes.CANONICAL_ANCHORS[npcId]
			return TestShared.Roblox.Vector3.new(anchor.x, anchor.y, anchor.z)
		end

		it("serves the first request and drops an inside-interval repeat fail-silently", function()
			local h = makeHarness()
			h.state.profile = makeProfile({ questFlags = { ["dlg:done:harbor_master:briefed"] = true } })
			h.state.clock = 100
			local near = makePlayer(11, anchorVector("harbor_master"))
			h:send(near, "harbor_master", "ask_waters")
			expect(resultCount(h.state.events)).to.equal(1)
			expect(lastResult(h.state.events).success).to.equal(true)

			-- 0.05s after the serve: inside the 0.2s interval → NO reply at all
			-- (dropped fail-silently, NFR §1's 5 calls/sec/player ceiling).
			h.state.clock = 100.05
			h:send(near, "harbor_master", "ask_waters")
			expect(resultCount(h.state.events)).to.equal(1)
		end)

		it("refreshes the cooldown only on SERVED requests", function()
			local h = makeHarness()
			h.state.profile = makeProfile()
			local near = makePlayer(12, anchorVector("harbor_master"))
			h.state.clock = 100
			h:send(near, "harbor_master", "ask_waters") -- served
			h.state.clock = 100.05
			h:send(near, "harbor_master", "ask_waters") -- dropped, no reply
			-- 0.24 past the last SERVE but only 0.19 past the DROP: the drop
			-- must NOT have refreshed the timestamp, so this is served.
			h.state.clock = 100.24
			h:send(near, "harbor_master", "ask_waters")
			expect(resultCount(h.state.events)).to.equal(2)
			expect(lastResult(h.state.events).success).to.equal(true)
		end)

		it("serves a player exactly at the 28-stud cutoff and rejects one just past it", function()
			local h = makeHarness()
			h.state.profile = makeProfile()
			local near = makePlayer(21, anchorVector("harbor_master") + TestShared.Roblox.Vector3.new(28, 0, 0))
			h:send(near, "harbor_master", "ask_waters")
			expect(lastResult(h.state.events).success).to.equal(true)
			expect(lastResult(h.state.events).reason).to.equal(nil)

			local h2 = makeHarness()
			h2.state.profile = makeProfile()
			local far = makePlayer(22, anchorVector("harbor_master") + TestShared.Roblox.Vector3.new(29, 0, 0))
			h2:send(far, "harbor_master", "ask_waters")
			expect(lastResult(h2.state.events).success).to.equal(false)
			expect(lastResult(h2.state.events).reason).to.equal("OutOfRange")
		end)

		it("bounds against the TAGGED anchor when one exists (CollectionService beats canonical)", function()
			local h = makeHarness()
			h.state.profile = makeProfile()
			table.insert(h.state.taggedAnchors, {
				IsA = function(_self: any, className: string)
					return className == "BasePart"
				end,
				GetAttribute = function(_self: any, attributeName: string): any
					if attributeName == "NPCId" then
						return "harbor_master"
					end
					return nil
				end,
				Position = TestShared.Roblox.Vector3.new(0, 50, 0),
			})
			-- 10 studs from the tagged part, ~1000 studs from the canonical
			-- fallback: a served reply proves the tagged anchor was used.
			h:send(makePlayer(31, TestShared.Roblox.Vector3.new(10, 50, 0)), "harbor_master", "ask_waters")
			expect(lastResult(h.state.events).success).to.equal(true)
		end)

		it("rejects non-string args with empty echoes and no lookup", function()
			local h = makeHarness()
			h.state.profile = makeProfile()
			h:send(makePlayer(41, nil), 123, nil)
			local result = lastResult(h.state.events)
			expect(result.reason).to.equal("InvalidArgs")
			expect(result.npcId).to.equal("")
			expect(result.choiceId).to.equal("")
		end)

		it("checks write health BEFORE anchor resolution (SessionBusy wins over UnknownNpc)", function()
			local h = makeHarness()
			h.state.writeSuspended = true
			h.state.profile = makeProfile()
			h:send(makePlayer(42, TestShared.Roblox.Vector3.new(0, 0, 0)), "no_such_npc", "whatever")
			expect(lastResult(h.state.events).reason).to.equal("SessionBusy")
		end)

		it("resolves the anchor BEFORE the character check (UnknownNpc wins over NoCharacter)", function()
			local h = makeHarness()
			h.state.profile = makeProfile()
			h:send(makePlayer(43, nil), "kraken_boss", "ask_waters")
			expect(lastResult(h.state.events).reason).to.equal("UnknownNpc")
		end)

		it("bounds proximity BEFORE the profile lookup (OutOfRange wins over NoProfile)", function()
			local h = makeHarness()
			h.state.profile = nil
			h:send(
				makePlayer(44, anchorVector("harbor_master") + TestShared.Roblox.Vector3.new(29, 0, 0)),
				"harbor_master",
				"ask_waters"
			)
			expect(lastResult(h.state.events).reason).to.equal("OutOfRange")
		end)

		it("checks the character BEFORE the profile (NoCharacter wins over NoProfile)", function()
			local h = makeHarness()
			h.state.profile = nil
			h:send(makePlayer(45, nil), "harbor_master", "ask_waters")
			expect(lastResult(h.state.events).reason).to.equal("NoCharacter")
		end)

		it("rejects a nil profile with NoProfile", function()
			local h = makeHarness()
			h:send(makePlayer(46, anchorVector("harbor_master")), "harbor_master", "ask_waters")
			expect(lastResult(h.state.events).reason).to.equal("NoProfile")
		end)

		it("rejects an unknown choice on a known NPC (stateless lookup)", function()
			local h = makeHarness()
			h.state.profile = makeProfile()
			h:send(makePlayer(47, anchorVector("harbor_master")), "harbor_master", "not_a_choice")
			expect(lastResult(h.state.events).reason).to.equal("UnknownChoice")
		end)

		it("applies the deltas, commits the flag, prunes the consumed stacks, and syncs BEFORE the delta", function()
			local h = makeHarness()
			h.state.profile = makeProfile({
				doubloons = 25,
				treasureInventory = {
					{ itemId = "petalRelic", count = 2 },
					{ itemId = "shell", count = 1 },
					{ itemId = "petalRelic", count = 1 },
				},
			})
			h:send(makePlayer(51, anchorVector("pagoda_elder")), "pagoda_elder", "present_petals")
			local profile = h.state.profile
			expect(profile.doubloons).to.equal(25 + 120)
			expect(#profile.treasureInventory).to.equal(1)
			expect(profile.treasureInventory[1].itemId).to.equal("shell")
			expect(profile.questFlags["dlg:done:pagoda_elder:petal_blessing"]).to.equal(true)

			local result = lastResult(h.state.events)
			expect(result.success).to.equal(true)
			expect(result.npcId).to.equal("pagoda_elder")
			expect(result.choiceId).to.equal("present_petals")

			-- §3.3 covenant: the harness's last two pre-result events are sync
			-- STRICTLY before delta; the delta carries the NEW total and the
			-- frozen dialogueReward source id (§11.3 rules 1 + 4).
			local events = h.state.events
			expect(events[#events - 1].kind).to.equal("delta")
			expect(events[#events - 1].amount).to.equal(profile.doubloons)
			expect(events[#events - 1].source).to.equal("dialogueReward")
			expect(events[#events - 2].kind).to.equal("sync")
		end)

		it("echoes the action's clientSignal on success and nil for pure navigation", function()
			local h = makeHarness()
			h.state.profile = makeProfile()
			h:send(makePlayer(52, anchorVector("harbor_master")), "harbor_master", "accept_briefing")
			local result = lastResult(h.state.events)
			expect(result.success).to.equal(true)
			expect(result.clientSignal).to.equal("revealWaypoint:CherryLagoon")
			expect(h.state.profile.questFlags["dlg:done:harbor_master:briefed"]).to.equal(true)

			local nav = makeHarness()
			nav.state.profile = makeProfile()
			nav:send(makePlayer(53, anchorVector("harbor_master")), "harbor_master", "ask_waters")
			local navResult = lastResult(nav.state.events)
			expect(navResult.success).to.equal(true)
			expect(navResult.clientSignal).to.equal(nil)
			-- A pure-navigation choice sends nothing but its reply: no sync, no delta.
			for _, event in nav.state.events do
				expect(event.kind).to.equal("result")
			end
		end)

		it("re-validates the committed state after the cooldown (replay → forbidden_flag, granted once)", function()
			local h = makeHarness()
			h.state.profile = makeProfile({
				doubloons = 0,
				treasureInventory = { { itemId = "petalRelic", count = 3 } },
			})
			h.state.clock = 200
			h:send(makePlayer(61, anchorVector("pagoda_elder")), "pagoda_elder", "present_petals")
			expect(lastResult(h.state.events).success).to.equal(true)

			-- Past the 0.2s interval the gate passes; the committed flag (via the
			-- choice's forbiddenFlags condition in the atomic combine) rejects.
			h.state.clock = 200.3
			h:send(makePlayer(61, anchorVector("pagoda_elder")), "pagoda_elder", "present_petals")
			local result = lastResult(h.state.events)
			expect(result.success).to.equal(false)
			expect(result.reason).to.equal("forbidden_flag")
			expect(h.state.profile.doubloons).to.equal(120) -- granted exactly once
		end)

		it("propagates the LiveOps window through the validator (event_mismatch, then pass)", function()
			local h = makeHarness()
			h.state.profile = makeProfile()
			local near = makePlayer(71, anchorVector("contraband_jack"))
			h:send(near, "contraband_jack", "event_deal")
			expect(lastResult(h.state.events).success).to.equal(false)
			expect(lastResult(h.state.events).reason).to.equal("event_mismatch")

			h.state.activeEventId = "goldenCurrent"
			h.state.clock += 0.3
			h:send(near, "contraband_jack", "event_deal")
			expect(lastResult(h.state.events).success).to.equal(true)
		end)
	end)
end
