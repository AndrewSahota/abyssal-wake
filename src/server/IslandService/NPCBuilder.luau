--!strict
-- NPCBuilder — procedural R15 NPC rig factory (SPEC-DIALOGUE-INTEGRATION §5.1).
--
-- Spawns the 8 canonical archipelago NPCs as anchored primitive-block rigs in
-- PURE LUAU: no binary meshes, no textures, no frozen PropsKit reads, no
-- Studio-authored models (spec Alternative C rejected — Kraken Seas is a
-- code-first procedural pipeline, so the rigs build identically in Studio,
-- in CI under Lune, and on every server restart).
--
-- Contract (§5.1, all exact):
--   * R15 block hierarchy: HumanoidRootPart + torso + head + 3-segment limbs,
--     everything ANCHORED, CanCollide on the root ONLY, CastShadow on.
--   * Humanoid billboard suppression: DisplayDistanceType = None,
--     HealthDisplayType = AlwaysOff.
--   * One distinctive accessory per NPC, built from basic primitives
--     (bicorne hat / bamboo staff / reef goggles for the §5.1 trio, plus a
--     signature prop for the other five) so no two dockside NPCs read alike.
--   * Biome palette normalization through the §5.1 ISLAND_TO_BIOME dictionary
--     and Palettes.get (the frozen kit palettes — zero new color sources).
--   * §5.1 ProximityPrompt on HumanoidRootPart ("Talk" / npc.displayName /
--     MaxActivationDistance 16 / HoldDuration 0 / no line-of-sight) — the
--     Types.NPCProfile INVARIANT is `displayName`, never `name`.
--   * HumanoidRootPart carries CollectionService tag "NPCAnchor" + attribute
--     NPCId — the EXACT seam DialogueService's anchor resolution consumes
--     (tagged parts authoritative, Types.CANONICAL_ANCHORS stays the
--     headless fallback).
--
-- Geometry: the rig's HumanoidRootPart is built exactly AT spawnCFrame (the
-- caller lifts by ROOT_LIFT to place the feet on the spawn surface — the
-- spawn points in IslandService are ground-contact coordinates). Part sizes
-- are TUNE AT PLAYTEST (visual lane); the §5.1 CONTRACT properties above are
-- pinned by src/tests/NPCBuilder.spec.luau.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DialogueData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("DialogueData"))
local Palettes = require((script.Parent :: any).Kits.Palettes)

--------------------------------------------------------------------------------
-- §5.1 biome normalization
--------------------------------------------------------------------------------

-- The §5.1 dictionary, VERBATIM. The three abbreviated spec keys (cove /
-- smuggler / pirate) are kept exactly as written; the REAL DialogueData
-- catalog islandIds (whispering_cove / smugglers_atoll / pirate_fort — the
-- dig-site ids NPCProfile.islandId actually carries) are appended as aliases
-- so normalization is TOTAL over the live catalog without altering the spec's
-- own rows. buildRig fails fast on any islandId neither set covers.
local ISLAND_TO_BIOME: { [string]: string } = {
	harbor = "HarborBay",
	cherry_blossom = "CherryLagoon",
	cove = "WhisperingCove",
	smuggler = "SmugglersAtoll",
	desert = "DesertShoals",
	jungle = "JungleRuins",
	pirate = "PirateFort",
	burnt = "BurntIsland",
	-- Real catalog islandId aliases (DialogueData NPCProfile.islandId values)
	whispering_cove = "WhisperingCove",
	smugglers_atoll = "SmugglersAtoll",
	pirate_fort = "PirateFort",
}

--------------------------------------------------------------------------------
-- Rig geometry (block R15 — TUNE HERE AT PLAYTEST)
--
-- Offsets are relative to the HumanoidRootPart center (the hip): legs stack
-- BELOW it, torso/head ABOVE it. ROOT_LIFT is the root-center-to-ground
-- distance (feet bottom at -2.1 relative), so a rig built at spawnCFrame
-- + (0, ROOT_LIFT, 0) stands exactly ON its spawn surface.
--------------------------------------------------------------------------------

export type SegmentColorKey = "Ground" | "StructuresWood" | "Skin"

type SegmentSpec = {
	name: string,
	size: Vector3,
	offset: Vector3,
	colorKey: SegmentColorKey,
}

type AccessoryPartSpec = {
	name: string,
	size: Vector3,
	offset: Vector3,
	colorKey: string, -- a Palette field name (Palettes.get(biome)[colorKey])
}

type AccessorySpec = {
	name: string,
	parts: { AccessoryPartSpec },
}

-- Root-to-ground distance (feet bottom sits at -ROOT_LIFT relative to the
-- root center). Exported: IslandService lifts its ground-contact spawn
-- points by this before calling buildRig.
local ROOT_LIFT = 2.1

local SKIN_COLOR = Color3.fromRGB(255, 205, 158) -- shared warm skin tone; palettes drive clothing/props

local RIG_SEGMENTS: { SegmentSpec } = {
	-- §5.1 root: the only CanCollide part; the model pivot.
	{ name = "HumanoidRootPart", size = Vector3.new(2, 2, 1), offset = Vector3.new(0, 0, 0), colorKey = "Ground" },
	-- Torso stack (above the hip root)
	{ name = "LowerTorso", size = Vector3.new(2, 1, 1), offset = Vector3.new(0, 0.5, 0), colorKey = "StructuresWood" },
	{
		name = "UpperTorso",
		size = Vector3.new(2, 1.1, 1),
		offset = Vector3.new(0, 1.55, 0),
		colorKey = "StructuresWood",
	},
	{ name = "Head", size = Vector3.new(1.4, 1.4, 1.4), offset = Vector3.new(0, 2.8, 0), colorKey = "Skin" },
	-- Left arm
	{
		name = "LeftUpperArm",
		size = Vector3.new(0.9, 1, 0.9),
		offset = Vector3.new(-1.45, 1.55, 0),
		colorKey = "Ground",
	},
	{
		name = "LeftLowerArm",
		size = Vector3.new(0.8, 1, 0.8),
		offset = Vector3.new(-1.45, 0.55, 0),
		colorKey = "Ground",
	},
	{ name = "LeftHand", size = Vector3.new(0.7, 0.5, 0.7), offset = Vector3.new(-1.45, -0.2, 0), colorKey = "Skin" },
	-- Right arm
	{
		name = "RightUpperArm",
		size = Vector3.new(0.9, 1, 0.9),
		offset = Vector3.new(1.45, 1.55, 0),
		colorKey = "Ground",
	},
	{
		name = "RightLowerArm",
		size = Vector3.new(0.8, 1, 0.8),
		offset = Vector3.new(1.45, 0.55, 0),
		colorKey = "Ground",
	},
	{ name = "RightHand", size = Vector3.new(0.7, 0.5, 0.7), offset = Vector3.new(1.45, -0.2, 0), colorKey = "Skin" },
	-- Left leg (below the hip root)
	{
		name = "LeftUpperLeg",
		size = Vector3.new(0.9, 0.9, 0.9),
		offset = Vector3.new(-0.55, -0.45, 0),
		colorKey = "Ground",
	},
	{
		name = "LeftLowerLeg",
		size = Vector3.new(0.8, 0.8, 0.8),
		offset = Vector3.new(-0.55, -1.3, 0),
		colorKey = "Ground",
	},
	{
		name = "LeftFoot",
		size = Vector3.new(0.8, 0.4, 1.1),
		offset = Vector3.new(-0.55, -1.9, 0.15),
		colorKey = "StructuresWood",
	},
	-- Right leg
	{
		name = "RightUpperLeg",
		size = Vector3.new(0.9, 0.9, 0.9),
		offset = Vector3.new(0.55, -0.45, 0),
		colorKey = "Ground",
	},
	{
		name = "RightLowerLeg",
		size = Vector3.new(0.8, 0.8, 0.8),
		offset = Vector3.new(0.55, -1.3, 0),
		colorKey = "Ground",
	},
	{
		name = "RightFoot",
		size = Vector3.new(0.8, 0.4, 1.1),
		offset = Vector3.new(0.55, -1.9, 0.15),
		colorKey = "StructuresWood",
	},
}

-- One distinctive primitive-built accessory per NPC (§5.1 names the harbor /
-- pagoda / reef trio; the other five get their own signature prop so every
-- dockside NPC reads distinctly). Offsets are root-relative; colorKeys index
-- the island biome palette. Sizes TUNE AT PLAYTEST.
local ACCESSORY_SPECS: { [string]: AccessorySpec } = {
	harbor_master = {
		name = "BicorneHat",
		parts = {
			{
				name = "Brim",
				size = Vector3.new(2.6, 0.3, 2.6),
				offset = Vector3.new(0, 3.65, 0),
				colorKey = "StructuresWood",
			},
			{
				name = "Crown",
				size = Vector3.new(1.4, 0.7, 1.4),
				offset = Vector3.new(0, 4.05, 0),
				colorKey = "InteractableAccent",
			},
		},
	},
	pagoda_elder = {
		name = "BambooStaff",
		parts = {
			{
				name = "Shaft",
				size = Vector3.new(0.3, 3.8, 0.3),
				offset = Vector3.new(1.7, 0.9, 0),
				colorKey = "StructuresWood",
			},
			{
				name = "Knob",
				size = Vector3.new(0.5, 0.4, 0.5),
				offset = Vector3.new(1.7, 2.9, 0),
				colorKey = "InteractableAccent",
			},
		},
	},
	reef_diver = {
		name = "ReefGoggles",
		parts = {
			{
				name = "Band",
				size = Vector3.new(1.5, 0.3, 0.25),
				offset = Vector3.new(0, 2.9, 0.72),
				colorKey = "InteractableAccent",
			},
			{
				name = "LeftLens",
				size = Vector3.new(0.4, 0.3, 0.15),
				offset = Vector3.new(-0.35, 2.9, 0.82),
				colorKey = "NeonElement",
			},
			{
				name = "RightLens",
				size = Vector3.new(0.4, 0.3, 0.15),
				offset = Vector3.new(0.35, 2.9, 0.82),
				colorKey = "NeonElement",
			},
		},
	},
	contraband_jack = {
		name = "Sash",
		parts = {
			{
				name = "Band",
				size = Vector3.new(2.2, 0.4, 1.2),
				offset = Vector3.new(0, 1.55, 0),
				colorKey = "InteractableAccent",
			},
		},
	},
	bone_scavenger = {
		name = "ScrapPack",
		parts = {
			{
				name = "Pack",
				size = Vector3.new(1.2, 1.2, 0.8),
				offset = Vector3.new(0, 1.6, -0.9),
				colorKey = "StructuresWood",
			},
		},
	},
	ruin_explorer = {
		name = "FieldSatchel",
		parts = {
			{
				name = "Satchel",
				size = Vector3.new(0.9, 0.7, 0.6),
				offset = Vector3.new(-1.3, 0.2, 0),
				colorKey = "Foliage",
			},
		},
	},
	captured_mate = {
		name = "Spyglass",
		parts = {
			{
				name = "Tube",
				size = Vector3.new(0.5, 0.5, 1.6),
				offset = Vector3.new(1.45, 1.6, -0.4),
				colorKey = "InteractableAccent",
			},
		},
	},
	beacon_keeper = {
		name = "Lantern",
		parts = {
			{
				name = "Lamp",
				size = Vector3.new(0.5, 0.7, 0.5),
				offset = Vector3.new(-1.45, -0.5, 0.2),
				colorKey = "NeonElement",
			},
		},
	},
}

--------------------------------------------------------------------------------
-- Builder
--------------------------------------------------------------------------------

local NPCBuilder = {}

NPCBuilder.ISLAND_TO_BIOME = ISLAND_TO_BIOME
NPCBuilder.ROOT_LIFT = ROOT_LIFT

-- Builds one anchored procedural R15 rig rooted exactly AT spawnCFrame.
-- Fail-fast (the C-23 aggregator posture): an unknown npcId or an unmapped
-- islandId is a data desync that must never boot half-dressed.
function NPCBuilder.buildRig(npcId: string, spawnCFrame: CFrame): Model
	local npc = DialogueData.getNPC(npcId)
	if npc == nil then
		error("NPCBuilder: unknown npcId '" .. npcId .. "' (no DialogueData catalog row)")
	end
	local biome = ISLAND_TO_BIOME[npc.islandId]
	if biome == nil then
		error("NPCBuilder: islandId '" .. npc.islandId .. "' of '" .. npcId .. "' is unmapped in ISLAND_TO_BIOME")
	end
	local palette = Palettes.get(biome)

	local model = Instance.new("Model")
	model.Name = npcId

	-- §5.1 hierarchy: anchored primitive segments; CanCollide on the root only;
	-- CastShadow on; CanTouch off (the C-9 perf posture — prompts do not need
	-- Touched, and nothing in the repo consumes rig Touched events).
	local rootPart: BasePart? = nil
	for _, segment in RIG_SEGMENTS do
		local part = Instance.new("Part")
		part.Name = segment.name
		part.Size = segment.size
		part.CFrame = spawnCFrame * CFrame.new(segment.offset)
		part.Anchored = true
		part.CanCollide = segment.name == "HumanoidRootPart"
		part.CastShadow = true
		part.CanTouch = false
		if segment.colorKey == "Skin" then
			part.Color = SKIN_COLOR
		else
			part.Color = (palette :: any)[segment.colorKey]
		end
		part.Parent = model
		if segment.name == "HumanoidRootPart" then
			rootPart = part
		end
	end
	local resolvedRoot = rootPart
	if resolvedRoot == nil then
		error("NPCBuilder: rig segments did not produce a HumanoidRootPart")
	end

	-- §5.1 billboard suppression (the exact property pair) + the R15 rig type.
	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R15
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.Parent = model

	-- One distinctive accessory (fail-fast on a missing spec — every canonical
	-- NPC has one, and a new catalog row without an accessory spec is a build
	-- break, not a default-skin rig).
	local accessorySpec = ACCESSORY_SPECS[npcId]
	if accessorySpec == nil then
		error("NPCBuilder: no ACCESSORY_SPECS entry for npcId '" .. npcId .. "'")
	end
	local accessory = Instance.new("Model")
	accessory.Name = accessorySpec.name
	for _, partSpec in accessorySpec.parts do
		local part = Instance.new("Part")
		part.Name = partSpec.name
		part.Size = partSpec.size
		part.CFrame = spawnCFrame * CFrame.new(partSpec.offset)
		part.Anchored = true
		part.CanCollide = false
		part.CastShadow = true
		part.CanTouch = false
		part.Color = (palette :: any)[partSpec.colorKey]
		part.Parent = accessory
	end
	accessory.Parent = model

	-- §5.1 ProximityPrompt on HumanoidRootPart with the exact property set.
	-- displayName (NOT name) — the Types.NPCProfile invariant the spec pins.
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Talk"
	prompt.ObjectText = npc.displayName
	prompt.MaxActivationDistance = 16
	prompt.RequiresLineOfSight = false
	prompt.HoldDuration = 0
	prompt.Parent = resolvedRoot

	-- §5.1 anchor contract: the tagged root + NPCId attribute IS
	-- DialogueService's authoritative anchor-resolution seam (the frozen
	-- Types.CANONICAL_ANCHORS stays the headless fallback).
	CollectionService:AddTag(resolvedRoot, "NPCAnchor")
	CollectionService:AddTag(model, "AmbientNpc")
	resolvedRoot:SetAttribute("NPCId", npcId)

	model.PrimaryPart = resolvedRoot
	return model
end

return NPCBuilder
