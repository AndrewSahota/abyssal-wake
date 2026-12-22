--!strict
-- NPCBuilder spec (src/server/IslandService/NPCBuilder.luau —
-- SPEC-DIALOGUE-INTEGRATION §5.1). The builder is pure procedural Luau over
-- Roblox instances, but it resolves its collaborators through the instance
-- tree (game:GetService CollectionService / ReplicatedStorage, and
-- script.Parent.Kits.Palettes), which Lune cannot resolve — run.luau loads it
-- through a loadstring environment stubbing those seams with @lune/roblox
-- instances (the Kits/Islands loader posture). The loaded module arrives here
-- via TestEZ's extraEnvironment as TestShared.NPCBuilder; its CollectionService
-- mock ships as TestShared.NPCBuilderCollectionService.

-- The §5.1 exact R15 segment names (the full block-rig hierarchy).
local EXPECTED_PARTS: { string } = {
	"HumanoidRootPart",
	"LowerTorso",
	"UpperTorso",
	"Head",
	"LeftUpperArm",
	"LeftLowerArm",
	"LeftHand",
	"RightUpperArm",
	"RightLowerArm",
	"RightHand",
	"LeftUpperLeg",
	"LeftLowerLeg",
	"LeftFoot",
	"RightUpperLeg",
	"RightLowerLeg",
	"RightFoot",
}

-- The spec §5.1 signature accessories (primitive-built, no external assets).
local SIGNATURE_ACCESSORIES: { [string]: string } = {
	harbor_master = "BicorneHat",
	pagoda_elder = "BambooStaff",
	reef_diver = "ReefGoggles",
}

return function()
	local NPCBuilder = TestShared.NPCBuilder
	local CollectionService = TestShared.NPCBuilderCollectionService
	local DialogueData = TestShared.DialogueData
	local Palettes = TestShared.Kits.Palettes
	-- Lune does not expose the Roblox datatypes as globals; the runner ships
	-- them through TestShared.Roblox (@lune/roblox).
	local CFrame = TestShared.Roblox.CFrame
	local Enum = TestShared.Roblox.Enum

	local function build(npcId: string): any
		return NPCBuilder.buildRig(npcId, CFrame.new(10, 20, 30))
	end

	local function findPart(model: any, name: string): any
		for _, child in model:GetChildren() do
			if child.Name == name and child:IsA("BasePart") then
				return child
			end
		end
		return nil
	end

	--------------------------------------------------------------------------------
	-- Rig assembly (§5.1)
	--------------------------------------------------------------------------------

	describe("rig assembly", function()
		it("builds a Model for every canonical npcId", function()
			for _, npc in DialogueData.getAllNPCs() do
				local model = build(npc.npcId)
				expect(model:IsA("Model")).to.equal(true)
				expect(model.Name).to.equal(npc.npcId)
			end
		end)

		it("errors fail-fast on an unknown npcId", function()
			expect(function()
				build("kraken_boss")
			end).to.throw()
		end)

		it("builds the full R15 block hierarchy (every §5.1 segment, flat children)", function()
			local model = build("harbor_master")
			for _, partName in EXPECTED_PARTS do
				expect(findPart(model, partName) ~= nil).to.equal(true)
			end
			-- Exactly the §5.1 segments + a Humanoid + one accessory model: the
			-- NFR §1 budget counts rig parts, so the hierarchy stays lean.
			local partCount = 0
			for _, descendant in model:GetDescendants() do
				if descendant:IsA("BasePart") then
					partCount += 1
				end
			end
			expect(partCount >= #EXPECTED_PARTS).to.equal(true)
			expect(partCount <= 20).to.equal(true)
		end)

		it("anchors every part and keeps collision on the root only", function()
			for _, npc in DialogueData.getAllNPCs() do
				local model = build(npc.npcId)
				for _, descendant in model:GetDescendants() do
					if descendant:IsA("BasePart") then
						expect(descendant.Anchored).to.equal(true)
						if descendant.Name == "HumanoidRootPart" then
							expect(descendant.CanCollide).to.equal(true)
						else
							expect(descendant.CanCollide).to.equal(false)
						end
					end
				end
			end
		end)

		it("keeps CastShadow enabled on every rig part", function()
			local model = build("pagoda_elder")
			for _, descendant in model:GetDescendants() do
				if descendant:IsA("BasePart") then
					expect(descendant.CastShadow).to.equal(true)
				end
			end
		end)

		it("suppresses the default Humanoid billboards (§5.1 exact properties)", function()
			for _, npc in DialogueData.getAllNPCs() do
				local model = build(npc.npcId)
				local humanoid = model:FindFirstChildOfClass("Humanoid")
				expect(humanoid ~= nil).to.equal(true)
				expect((humanoid :: any).DisplayDistanceType).to.equal(Enum.HumanoidDisplayDistanceType.None)
				expect((humanoid :: any).HealthDisplayType).to.equal(Enum.HumanoidHealthDisplayType.AlwaysOff)
			end
		end)

		it("spawns the rig root exactly at the requested CFrame", function()
			local cf = CFrame.new(-340, 3.5, 1495)
			local model = NPCBuilder.buildRig("harbor_master", cf)
			local root = findPart(model, "HumanoidRootPart")
			expect(root ~= nil).to.equal(true)
			-- Read through CFrame (the property buildRig sets): Lune cannot read
			-- the derived Position property without a reflection default.
			local rootCFrame = (root :: any).CFrame
			expect(rootCFrame.Position.X).to.equal(-340)
			expect(rootCFrame.Position.Y).to.equal(3.5)
			expect(rootCFrame.Position.Z).to.equal(1495)
		end)
	end)

	--------------------------------------------------------------------------------
	-- Anchor + prompt contract (§5.1; DialogueService's anchor-resolution half)
	--------------------------------------------------------------------------------

	describe("anchor + prompt contract", function()
		it("tags the HumanoidRootPart NPCAnchor and sets the NPCId attribute", function()
			for _, npc in DialogueData.getAllNPCs() do
				local model = build(npc.npcId)
				local root = findPart(model, "HumanoidRootPart")
				expect(root ~= nil).to.equal(true)
				expect(CollectionService:GetTagged("NPCAnchor")).to.be.a("table")
				local tagged = false
				for _, inst in CollectionService:GetTagged("NPCAnchor") do
					if inst == root then
						tagged = true
					end
				end
				expect(tagged).to.equal(true)
				expect((root :: any):GetAttribute("NPCId")).to.equal(npc.npcId)
			end
		end)

		it("mounts the §5.1 ProximityPrompt with the exact spec properties", function()
			for _, npc in DialogueData.getAllNPCs() do
				local model = build(npc.npcId)
				local root = findPart(model, "HumanoidRootPart")
				local prompt = (root :: any):FindFirstChildOfClass("ProximityPrompt")
				expect(prompt ~= nil).to.equal(true)
				expect((prompt :: any).ActionText).to.equal("Talk")
				-- §5.1 invariant: Types.NPCProfile uses displayName, not name.
				expect((prompt :: any).ObjectText).to.equal(npc.displayName)
				expect((prompt :: any).MaxActivationDistance).to.equal(16)
				expect((prompt :: any).RequiresLineOfSight).to.equal(false)
				expect((prompt :: any).HoldDuration).to.equal(0)
			end
		end)
	end)

	--------------------------------------------------------------------------------
	-- Palette normalization + accessories (§5.1)
	--------------------------------------------------------------------------------

	describe("palette normalization + accessories", function()
		it("pins the §5.1 ISLAND_TO_BIOME dictionary exactly", function()
			local EXPECTED: { [string]: string } = {
				harbor = "HarborBay",
				cherry_blossom = "CherryLagoon",
				cove = "WhisperingCove",
				smuggler = "SmugglersAtoll",
				desert = "DesertShoals",
				jungle = "JungleRuins",
				pirate = "PirateFort",
				burnt = "BurntIsland",
			}
			for islandId, biome in EXPECTED do
				expect(NPCBuilder.ISLAND_TO_BIOME[islandId]).to.equal(biome)
			end
		end)

		it("resolves every real catalog islandId to a biome (normalization is total)", function()
			for _, npc in DialogueData.getAllNPCs() do
				local biome = NPCBuilder.ISLAND_TO_BIOME[npc.islandId]
				expect(biome ~= nil).to.equal(true)
				expect(Palettes.get(biome :: string) ~= nil).to.equal(true)
			end
		end)

		it("colors the torso from the island biome palette", function()
			for _, npc in DialogueData.getAllNPCs() do
				local model = build(npc.npcId)
				local torso = findPart(model, "UpperTorso")
				expect(torso ~= nil).to.equal(true)
				local palette = Palettes.get(NPCBuilder.ISLAND_TO_BIOME[npc.islandId])
				expect((torso :: any).Color).to.equal(palette.StructuresWood)
			end
		end)

		it("builds the §5.1 signature accessories from primitives", function()
			for npcId, accessoryName in SIGNATURE_ACCESSORIES do
				local model = build(npcId)
				local accessory = model:FindFirstChild(accessoryName)
				expect(accessory ~= nil).to.equal(true)
				expect((accessory :: any):IsA("Model")).to.equal(true)
				local hasPrimitive = false
				for _, descendant in (accessory :: any):GetDescendants() do
					if descendant:IsA("BasePart") then
						hasPrimitive = true
					end
				end
				expect(hasPrimitive).to.equal(true)
			end
		end)

		it("gives every NPC a distinctive accessory (no default-skin rigs)", function()
			for _, npc in DialogueData.getAllNPCs() do
				local model = build(npc.npcId)
				local accessoryCount = 0
				for _, child in model:GetChildren() do
					if child:IsA("Model") then
						accessoryCount += 1
					end
				end
				expect(accessoryCount >= 1).to.equal(true)
			end
		end)
	end)

	--------------------------------------------------------------------------------
	-- Biome aliasing (C-36 TDD sweep): the §5.1 dictionary is extended with the
	-- REAL DialogueData catalog islandIds (whispering_cove / smugglers_atoll /
	-- pirate_fort) so normalization is total over the live catalog without
	-- altering the spec's own rows. These pins keep the alias rows honest.
	--------------------------------------------------------------------------------

	describe("biome aliasing (real catalog islandId aliases)", function()
		it("carries the alias rows for the three abbreviated spec keys' real ids", function()
			expect(NPCBuilder.ISLAND_TO_BIOME["whispering_cove"]).to.equal("WhisperingCove")
			expect(NPCBuilder.ISLAND_TO_BIOME["smugglers_atoll"]).to.equal("SmugglersAtoll")
			expect(NPCBuilder.ISLAND_TO_BIOME["pirate_fort"]).to.equal("PirateFort")
		end)

		it("resolves the alias-island NPCs to a biome palette (buildRig never half-dresses)", function()
			local ALIAS_NPCS: { [string]: string } = {
				reef_diver = "WhisperingCove",
				contraband_jack = "SmugglersAtoll",
				captured_mate = "PirateFort",
			}
			for npcId, biome in ALIAS_NPCS do
				local npc = DialogueData.getNPC(npcId)
				expect(npc).to.be.ok()
				expect((npc :: any).islandId).to.equal(
					npcId == "reef_diver" and "whispering_cove"
						or npcId == "contraband_jack" and "smugglers_atoll"
						or "pirate_fort"
				)
				local model = build(npcId)
				local torso = findPart(model, "UpperTorso")
				expect(torso).to.be.ok()
				expect((torso :: any).Color).to.equal(Palettes.get(biome).StructuresWood)
			end
		end)
	end)
end
