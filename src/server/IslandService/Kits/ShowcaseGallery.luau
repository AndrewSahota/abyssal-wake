--!strict
-- ShowcaseGallery.luau
-- Exhibition showroom assembling samples of every modular kit for inspection in Roblox Studio:
-- - Palettes: 8 official biome color swatches and neon elements
-- - CliffKit: Stepped cliffs, corner wedges, sea stacks, and ramp inclines
-- - DockKit: SimpleFlat and MultiLevel piers, pilings, bollards, and hanging lanterns
-- - PropsKit: Individual props and 3-5 pre-composed story clusters
-- - FoliageKit: High-canopy trees and organic ground understory clutter
-- - LandmarkKit: All 8 soaring island landmarks
--
-- All geometry is anchored, cleanly organized into named section models, and positioned
-- on an exhibition showroom grid with negative space for clear camera framing.

local Palettes = require(script.Parent.Palettes)
local CliffKit = require(script.Parent.CliffKit)
local DockKit = require(script.Parent.DockKit)
local PropsKit = require(script.Parent.PropsKit)
local FoliageKit = require(script.Parent.FoliageKit)
local LandmarkKit = require(script.Parent.LandmarkKit)

local ShowcaseGallery = {}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function makePlinth(
	parent: Instance,
	name: string,
	cframe: CFrame,
	size: Vector3,
	color: BrickColor,
	topSurfaceStuds: boolean?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.BrickColor = color
	part.Material = Enum.Material.SmoothPlastic
	part.Anchored = true
	part.CanCollide = true
	part.CanTouch = false
	part.CanQuery = true
	part.CastShadow = true
	part.TopSurface = if topSurfaceStuds then Enum.SurfaceType.Studs else Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function makeLabelPlaque(parent: Instance, text: string, cframe: CFrame): Part
	local plaque = Instance.new("Part")
	plaque.Name = "ExhibitLabel_" .. text
	plaque.Size = Vector3.new(8, 1.2, 2.4)
	plaque.CFrame = cframe
	plaque.BrickColor = BrickColor.new("Dark stone grey")
	plaque.Material = Enum.Material.SmoothPlastic
	plaque.Anchored = true
	plaque.CanCollide = false
	plaque.CanTouch = false
	plaque.CanQuery = false
	plaque.CastShadow = false
	plaque.TopSurface = Enum.SurfaceType.Smooth
	plaque.BottomSurface = Enum.SurfaceType.Smooth

	-- Top plate
	local plate = Instance.new("Part")
	plate.Name = "Plate"
	plate.Size = Vector3.new(7.2, 0.2, 1.8)
	plate.CFrame = cframe * CFrame.new(0, 0.65, 0)
	plate.BrickColor = BrickColor.new("Light brick yellow")
	plate.Material = Enum.Material.SmoothPlastic
	plate.Anchored = true
	plate.CanCollide = false
	plate.CanTouch = false
	plate.CanQuery = false
	plate.CastShadow = false
	plate.Parent = plaque

	plaque.Parent = parent
	return plaque
end

--------------------------------------------------------------------------------
-- Section 1: Biome Palettes Display
--------------------------------------------------------------------------------

function ShowcaseGallery.createPalettesSection(originCF: CFrame): Model
	local section = Instance.new("Model")
	section.Name = "Section_Palettes"

	local biomes: { { id: Palettes.BiomeId, name: string } } = {
		{ id = "HarborBay", name = "Harbor Bay" },
		{ id = "CherryLagoon", name = "Cherry Lagoon" },
		{ id = "WhisperingCove", name = "Whispering Cove" },
		{ id = "SmugglersAtoll", name = "Smuggler's Atoll" },
		{ id = "DesertShoals", name = "Desert Shoals" },
		{ id = "JungleRuins", name = "Jungle Ruins" },
		{ id = "PirateFort", name = "Pirate Fort" },
		{ id = "BurntIsland", name = "Burnt Island" },
	}

	local swatchKeys: { { key: string, name: string, yOffset: number } } = {
		{ key = "Ground", name = "Ground", yOffset = 0 },
		{ key = "PathRockTrim", name = "PathRockTrim", yOffset = 0 },
		{ key = "StructuresWood", name = "StructuresWood", yOffset = 0 },
		{ key = "Foliage", name = "Foliage", yOffset = 0 },
		{ key = "InteractableAccent", name = "InteractableAccent", yOffset = 0 },
		{ key = "NeonElement", name = "NeonElement", yOffset = 0 },
	}

	local spacingX = 40
	local startX = -((#biomes - 1) * spacingX) / 2

	for i, biomeInfo in ipairs(biomes) do
		local xPos = startX + (i - 1) * spacingX
		local biomeCF = originCF * CFrame.new(xPos, 0, 0)
		local palette = Palettes.get(biomeInfo.id)

		local biomeModel = Instance.new("Model")
		biomeModel.Name = "Palette_" .. biomeInfo.id

		-- Display Pedestal
		makePlinth(
			biomeModel,
			"Plinth",
			biomeCF * CFrame.new(0, 0.5, 0),
			Vector3.new(32, 1, 16),
			BrickColor.new("Dark stone grey")
		)
		makeLabelPlaque(biomeModel, biomeInfo.name, biomeCF * CFrame.new(0, 1.2, 9))

		-- 6 Swatch Blocks
		local swatchSpacingX = 4.8
		local swatchStartX = -((#swatchKeys - 1) * swatchSpacingX) / 2
		for sIdx, swatchInfo in ipairs(swatchKeys) do
			local sx = swatchStartX + (sIdx - 1) * swatchSpacingX
			local colorVal = (palette :: any)[swatchInfo.key] :: Color3

			local swatchPart = Instance.new("Part")
			swatchPart.Name = "Swatch_" .. swatchInfo.name
			swatchPart.Size = Vector3.new(4, 3, 4)
			swatchPart.CFrame = biomeCF * CFrame.new(sx, 2.5, 0)
			swatchPart.Color = colorVal
			swatchPart.Material = if swatchInfo.key == "NeonElement"
				then Enum.Material.Neon
				else Enum.Material.SmoothPlastic
			swatchPart.Anchored = true
			swatchPart.CanCollide = true
			swatchPart.CanTouch = false
			swatchPart.CanQuery = true
			swatchPart.CastShadow = swatchInfo.key ~= "NeonElement"
			swatchPart.Parent = biomeModel
		end

		biomeModel.Parent = section
	end

	return section
end

--------------------------------------------------------------------------------
-- Section 2: Cliffs & Topography (CliffKit)
--------------------------------------------------------------------------------

function ShowcaseGallery.createCliffSection(originCF: CFrame): Model
	local section = Instance.new("Model")
	section.Name = "Section_Cliffs"

	local harborPal = Palettes.get("HarborBay")

	-- 1. Stepped Cliff
	local cliffCF = originCF * CFrame.new(-150, 0, 0)
	makePlinth(
		section,
		"Plinth_SteppedCliff",
		cliffCF * CFrame.new(0, 0.5, 0),
		Vector3.new(60, 1, 60),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "SteppedCliff", cliffCF * CFrame.new(0, 1.2, 34))
	local cliff = CliffKit.createSteppedCliff(cliffCF * CFrame.new(0, 1, 0), harborPal, {
		size = Vector3.new(40, 24, 40),
		steps = 4,
	})
	cliff.Parent = section

	-- 2. Corner Wedge
	local wedgeCF = originCF * CFrame.new(-50, 0, 0)
	makePlinth(
		section,
		"Plinth_CornerWedge",
		wedgeCF * CFrame.new(0, 0.5, 0),
		Vector3.new(60, 1, 60),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "CornerWedge", wedgeCF * CFrame.new(0, 1.2, 34))
	local wedge = CliffKit.createCornerWedge(wedgeCF * CFrame.new(0, 1, 0), harborPal, {
		size = Vector3.new(36, 24, 36),
		steps = 4,
	})
	wedge.Parent = section

	-- 3. Sea Stack
	local stackCF = originCF * CFrame.new(50, 0, 0)
	makePlinth(
		section,
		"Plinth_SeaStack",
		stackCF * CFrame.new(0, 0.5, 0),
		Vector3.new(60, 1, 60),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "SeaStack", stackCF * CFrame.new(0, 1.2, 34))
	local stack = CliffKit.createSeaStack(stackCF * CFrame.new(0, 1, 0), harborPal, {
		height = 36,
		baseRadius = 14,
		topRadius = 10,
		tiers = 5,
	})
	stack.Parent = section

	-- 4. Ramp Incline
	local rampCF = originCF * CFrame.new(150, 0, 0)
	makePlinth(
		section,
		"Plinth_RampIncline",
		rampCF * CFrame.new(0, 0.5, 0),
		Vector3.new(60, 1, 60),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "RampIncline", rampCF * CFrame.new(0, 1.2, 34))
	local ramp = CliffKit.createRampIncline(rampCF * CFrame.new(0, 1, 15) * CFrame.Angles(0, math.pi, 0), harborPal, {
		width = 18,
		rise = 18,
		length = 40,
	})
	ramp.Parent = section

	return section
end

--------------------------------------------------------------------------------
-- Section 3: Pier & Docks (DockKit)
--------------------------------------------------------------------------------

function ShowcaseGallery.createDockSection(originCF: CFrame): Model
	local section = Instance.new("Model")
	section.Name = "Section_Docks"

	local harborBrickPal = Palettes.toBrickColors(Palettes.get("HarborBay"))

	-- 1. Simple Flat Pier
	local flatCF = originCF * CFrame.new(-100, 0, 0)
	makePlinth(
		section,
		"Plinth_SimpleFlatPier",
		flatCF * CFrame.new(0, 0.5, 0),
		Vector3.new(70, 1, 80),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "SimpleFlatPier", flatCF * CFrame.new(0, 1.2, 44))
	local flatPier = DockKit.createSimpleFlatPier(flatCF * CFrame.new(0, 4, 0), {
		palette = harborBrickPal,
		length = 56,
		width = 16,
		height = 8,
	})
	flatPier.Parent = section

	-- 2. Multi-Level Pier (with steps and ladder)
	local multiCF = originCF * CFrame.new(100, 0, 0)
	makePlinth(
		section,
		"Plinth_MultiLevelPier",
		multiCF * CFrame.new(0, 0.5, 0),
		Vector3.new(70, 1, 80),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "MultiLevelPier", multiCF * CFrame.new(0, 1.2, 44))
	local multiPier = DockKit.createMultiLevelPier(multiCF * CFrame.new(0, 6, 0), {
		palette = harborBrickPal,
		length = 64,
		width = 16,
		height = 10,
	})
	multiPier.Parent = section

	-- 3. Standalone Components (Bollard and Lantern)
	local compCF = originCF * CFrame.new(0, 0, 0)
	makePlinth(
		section,
		"Plinth_DockComponents",
		compCF * CFrame.new(0, 0.5, 0),
		Vector3.new(30, 1, 30),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "DockComponents", compCF * CFrame.new(0, 1.2, 18))

	local bollard = DockKit.createBollard(compCF * CFrame.new(-6, 1, 0), harborBrickPal)
	bollard.Parent = section

	local lantern = DockKit.createLanternPost(compCF * CFrame.new(6, 1, 0), harborBrickPal)
	lantern.Parent = section

	return section
end

--------------------------------------------------------------------------------
-- Section 4: Props & Story Clusters (PropsKit)
--------------------------------------------------------------------------------

function ShowcaseGallery.createPropsSection(originCF: CFrame): Model
	local section = Instance.new("Model")
	section.Name = "Section_Props"

	local harborBrickPal = Palettes.toBrickColors(Palettes.get("HarborBay"))

	-- Row A: Individual Props
	local rowACF = originCF * CFrame.new(0, 0, -35)

	-- 1. Merchant Shack
	local shackCF = rowACF * CFrame.new(-120, 0, 0)
	makePlinth(
		section,
		"Plinth_MerchantShack",
		shackCF * CFrame.new(0, 0.5, 0),
		Vector3.new(36, 1, 36),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "MerchantShack", shackCF * CFrame.new(0, 1.2, 21))
	local shack = PropsKit.createMerchantShack(shackCF * CFrame.new(0, 1, 0), harborBrickPal)
	shack.Parent = section

	-- 2. Market Stall
	local stallCF = rowACF * CFrame.new(-40, 0, 0)
	makePlinth(
		section,
		"Plinth_MarketStall",
		stallCF * CFrame.new(0, 0.5, 0),
		Vector3.new(30, 1, 30),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "MarketStall", stallCF * CFrame.new(0, 1.2, 18))
	local stall = PropsKit.createMarketStall(stallCF * CFrame.new(0, 1, 0), harborBrickPal)
	stall.Parent = section

	-- 3. Treasure Chests (Closed & Open)
	local chestCF = rowACF * CFrame.new(30, 0, 0)
	makePlinth(
		section,
		"Plinth_Chests",
		chestCF * CFrame.new(0, 0.5, 0),
		Vector3.new(24, 1, 24),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "TreasureChests", chestCF * CFrame.new(0, 1.2, 15))
	local closedChest = PropsKit.createTreasureChest(chestCF * CFrame.new(-4, 1, 0), harborBrickPal, false)
	closedChest.Parent = section
	local openChest = PropsKit.createTreasureChest(chestCF * CFrame.new(4, 1, 0), harborBrickPal, true)
	openChest.Parent = section

	-- 4. Crates & Barrels
	local crateCF = rowACF * CFrame.new(100, 0, 0)
	makePlinth(
		section,
		"Plinth_CratesBarrels",
		crateCF * CFrame.new(0, 0.5, 0),
		Vector3.new(28, 1, 28),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "CratesAndBarrels", crateCF * CFrame.new(0, 1.2, 17))
	local crate1 = PropsKit.createCrate(crateCF * CFrame.new(-5, 1, 0), harborBrickPal)
	crate1.Parent = section
	local barrel1 = PropsKit.createBarrel(crateCF * CFrame.new(0, 1, 0), harborBrickPal, false)
	barrel1.Parent = section
	local barrelTipped = PropsKit.createBarrel(crateCF * CFrame.new(5, 1, 0), harborBrickPal, true)
	barrelTipped.Parent = section

	-- Row B: Pre-composed Organic Clusters (3-5 prop asymmetry)
	local rowBCF = originCF * CFrame.new(0, 0, 35)

	-- 1. Cargo Cluster
	local cargoCF = rowBCF * CFrame.new(-120, 0, 0)
	makePlinth(
		section,
		"Plinth_CargoCluster",
		cargoCF * CFrame.new(0, 0.5, 0),
		Vector3.new(32, 1, 32),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "CargoCluster", cargoCF * CFrame.new(0, 1.2, 19))
	local cargoCluster = PropsKit.createCargoCluster(cargoCF * CFrame.new(0, 1, 0), harborBrickPal)
	cargoCluster.Parent = section

	-- 2. Market Stall Cluster
	local stallClusterCF = rowBCF * CFrame.new(-40, 0, 0)
	makePlinth(
		section,
		"Plinth_MarketCluster",
		stallClusterCF * CFrame.new(0, 0.5, 0),
		Vector3.new(36, 1, 36),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "MarketCluster", stallClusterCF * CFrame.new(0, 1.2, 21))
	local stallCluster = PropsKit.createMarketStallCluster(stallClusterCF * CFrame.new(0, 1, 0), harborBrickPal)
	stallCluster.Parent = section

	-- 3. Campsite Cluster
	local campCF = rowBCF * CFrame.new(40, 0, 0)
	makePlinth(
		section,
		"Plinth_CampsiteCluster",
		campCF * CFrame.new(0, 0.5, 0),
		Vector3.new(36, 1, 36),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "CampsiteCluster", campCF * CFrame.new(0, 1.2, 21))
	local campsite = PropsKit.createCampsiteCluster(campCF * CFrame.new(0, 1, 0), harborBrickPal)
	campsite.Parent = section

	-- 4. Ruined Timbers Cluster
	local wreckCF = rowBCF * CFrame.new(120, 0, 0)
	makePlinth(
		section,
		"Plinth_RuinedTimbers",
		wreckCF * CFrame.new(0, 0.5, 0),
		Vector3.new(36, 1, 36),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "RuinedTimbers", wreckCF * CFrame.new(0, 1.2, 21))
	local timbers = PropsKit.createRuinedTimbersCluster(wreckCF * CFrame.new(0, 1, 0), harborBrickPal)
	timbers.Parent = section

	return section
end

--------------------------------------------------------------------------------
-- Section 5: Botanical & Foliage Garden (FoliageKit)
--------------------------------------------------------------------------------

function ShowcaseGallery.createFoliageSection(originCF: CFrame): Model
	local section = Instance.new("Model")
	section.Name = "Section_Foliage"

	-- Row A: Trees & Large Flora (Z = -28)
	local rowACF = originCF * CFrame.new(0, 0, -28)

	-- 1. Palm Tree (Smuggler's Atoll)
	local palmCF = rowACF * CFrame.new(-120, 0, 0)
	makePlinth(
		section,
		"Plinth_PalmTree",
		palmCF * CFrame.new(0, 0.5, 0),
		Vector3.new(30, 1, 30),
		BrickColor.new("Sand yellow")
	)
	makeLabelPlaque(section, "PalmTree", palmCF * CFrame.new(0, 1.2, 18))
	local palm = FoliageKit.createPalmTree(palmCF * CFrame.new(0, 1, 0), "SmugglersAtoll")
	palm.Parent = section

	-- 2. Cherry Blossom Tree (Cherry Lagoon)
	local cherryCF = rowACF * CFrame.new(-60, 0, 0)
	makePlinth(
		section,
		"Plinth_CherryBlossom",
		cherryCF * CFrame.new(0, 0.5, 0),
		Vector3.new(30, 1, 30),
		BrickColor.new("Mint")
	)
	makeLabelPlaque(section, "CherryBlossom", cherryCF * CFrame.new(0, 1.2, 18))
	local cherry = FoliageKit.createCherryBlossomTree(cherryCF * CFrame.new(0, 1, 0), "CherryLagoon")
	cherry.Parent = section

	-- 3. Jungle Canopy Tree (Jungle Ruins)
	local jungleCF = rowACF * CFrame.new(0, 0, 0)
	makePlinth(
		section,
		"Plinth_JungleTree",
		jungleCF * CFrame.new(0, 0.5, 0),
		Vector3.new(30, 1, 30),
		BrickColor.new("Earth green")
	)
	makeLabelPlaque(section, "JungleTree", jungleCF * CFrame.new(0, 1.2, 18))
	local jungle = FoliageKit.createJungleTree(jungleCF * CFrame.new(0, 1, 0), "JungleRuins")
	jungle.Parent = section

	-- 4. Charred Burnt Tree (Burnt Island)
	local burntCF = rowACF * CFrame.new(60, 0, 0)
	makePlinth(
		section,
		"Plinth_BurntTree",
		burntCF * CFrame.new(0, 0.5, 0),
		Vector3.new(30, 1, 30),
		BrickColor.new("Basalt")
	)
	makeLabelPlaque(section, "BurntTree", burntCF * CFrame.new(0, 1.2, 18))
	local burnt = FoliageKit.createBurntTree(burntCF * CFrame.new(0, 1, 0), "BurntIsland")
	burnt.Parent = section

	-- 5. Desert Cactus (Desert Shoals)
	local cactusCF = rowACF * CFrame.new(120, 0, 0)
	makePlinth(
		section,
		"Plinth_Cactus",
		cactusCF * CFrame.new(0, 0.5, 0),
		Vector3.new(30, 1, 30),
		BrickColor.new("Brick yellow")
	)
	makeLabelPlaque(section, "DesertCactus", cactusCF * CFrame.new(0, 1.2, 18))
	local cactus = FoliageKit.createCactus(cactusCF * CFrame.new(0, 1, 0), "DesertShoals")
	cactus.Parent = section

	-- Row B: Ground Flora & Clutter (Z = 28)
	local rowBCF = originCF * CFrame.new(0, 0, 28)

	-- 1. Bush
	local bushCF = rowBCF * CFrame.new(-120, 0, 0)
	makePlinth(
		section,
		"Plinth_Bush",
		bushCF * CFrame.new(0, 0.5, 0),
		Vector3.new(20, 1, 20),
		BrickColor.new("Shamrock")
	)
	makeLabelPlaque(section, "Bush", bushCF * CFrame.new(0, 1.2, 13))
	local bush = FoliageKit.createBush(bushCF * CFrame.new(0, 1, 0), "HarborBay")
	bush.Parent = section

	-- 2. Grass Clump
	local grassCF = rowBCF * CFrame.new(-60, 0, 0)
	makePlinth(
		section,
		"Plinth_GrassClump",
		grassCF * CFrame.new(0, 0.5, 0),
		Vector3.new(20, 1, 20),
		BrickColor.new("Shamrock")
	)
	makeLabelPlaque(section, "GrassClump", grassCF * CFrame.new(0, 1.2, 13))
	local grass = FoliageKit.createGrassClump(grassCF * CFrame.new(0, 1, 0), "HarborBay")
	grass.Parent = section

	-- 3. Shore Reeds
	local reedsCF = rowBCF * CFrame.new(0, 0, 0)
	makePlinth(
		section,
		"Plinth_ShoreReeds",
		reedsCF * CFrame.new(0, 0.5, 0),
		Vector3.new(20, 1, 20),
		BrickColor.new("Teal")
	)
	makeLabelPlaque(section, "ShoreReeds", reedsCF * CFrame.new(0, 1.2, 13))
	local reeds = FoliageKit.createShoreReeds(reedsCF * CFrame.new(0, 1, 0), "WhisperingCove")
	reeds.Parent = section

	-- 4. Fallen Blossom Patch
	local petalsCF = rowBCF * CFrame.new(60, 0, 0)
	makePlinth(
		section,
		"Plinth_BlossomPatch",
		petalsCF * CFrame.new(0, 0.5, 0),
		Vector3.new(20, 1, 20),
		BrickColor.new("Mint")
	)
	makeLabelPlaque(section, "BlossomPatch", petalsCF * CFrame.new(0, 1.2, 13))
	local petals = FoliageKit.createFallenBlossomPatch(petalsCF * CFrame.new(0, 1, 0), "CherryLagoon")
	petals.Parent = section

	-- 5. Pebble Cluster
	local pebbleCF = rowBCF * CFrame.new(120, 0, 0)
	makePlinth(
		section,
		"Plinth_PebbleCluster",
		pebbleCF * CFrame.new(0, 0.5, 0),
		Vector3.new(20, 1, 20),
		BrickColor.new("Earth green")
	)
	makeLabelPlaque(section, "PebbleCluster", pebbleCF * CFrame.new(0, 1.2, 13))
	local pebbles = FoliageKit.createPebbleCluster(pebbleCF * CFrame.new(0, 1, 0), "JungleRuins")
	pebbles.Parent = section

	return section
end

--------------------------------------------------------------------------------
-- Section 6: Hero Landmarks Exhibition Avenue (LandmarkKit)
--------------------------------------------------------------------------------

function ShowcaseGallery.createLandmarksSection(originCF: CFrame): Model
	local section = Instance.new("Model")
	section.Name = "Section_Landmarks"

	local landmarkPitch = 90
	local startX = -((8 - 1) * landmarkPitch) / 2

	-- 1. Grand Harbor Lighthouse (Y: 82)
	local lhCF = originCF * CFrame.new(startX + 0 * landmarkPitch, 0, 0)
	makePlinth(
		section,
		"Plinth_Lighthouse",
		lhCF * CFrame.new(0, 0.5, 0),
		Vector3.new(50, 1, 50),
		BrickColor.new("Light brick yellow")
	)
	makeLabelPlaque(section, "GrandHarborLighthouse", lhCF * CFrame.new(0, 1.2, 28))
	local lighthouse = LandmarkKit.createLighthouse(lhCF * CFrame.new(0, 1, 0), Palettes.get("HarborBay"))
	lighthouse.Parent = section

	-- 2. Ancient Pink Blossom Tree (Y: 65)
	local blossomCF = originCF * CFrame.new(startX + 1 * landmarkPitch, 0, 0)
	makePlinth(
		section,
		"Plinth_BlossomTree",
		blossomCF * CFrame.new(0, 0.5, 0),
		Vector3.new(50, 1, 50),
		BrickColor.new("Medium stone grey")
	)
	makeLabelPlaque(section, "AncientBlossomTree", blossomCF * CFrame.new(0, 1.2, 28))
	local blossom = LandmarkKit.createBlossomTree(blossomCF * CFrame.new(0, 1, 0), Palettes.get("CherryLagoon"))
	blossom.Parent = section

	-- 3. Twin Pierced Sea Arches (Y: 48)
	local archesCF = originCF * CFrame.new(startX + 2 * landmarkPitch, 0, 0)
	makePlinth(
		section,
		"Plinth_SeaArches",
		archesCF * CFrame.new(0, 0.5, 0),
		Vector3.new(65, 1, 50),
		BrickColor.new("Dark stone grey")
	)
	makeLabelPlaque(section, "TwinSeaArches", archesCF * CFrame.new(0, 1.2, 28))
	local arches = LandmarkKit.createSeaArches(archesCF * CFrame.new(0, 1, 0), Palettes.get("WhisperingCove"))
	arches.Parent = section

	-- 4. Smuggler's Watchtower (Y: 44)
	local towerCF = originCF * CFrame.new(startX + 3 * landmarkPitch, 0, 0)
	makePlinth(
		section,
		"Plinth_Watchtower",
		towerCF * CFrame.new(0, 0.5, 0),
		Vector3.new(50, 1, 50),
		BrickColor.new("Sand yellow")
	)
	makeLabelPlaque(section, "SmugglersWatchtower", towerCF * CFrame.new(0, 1.2, 28))
	local tower = LandmarkKit.createWatchtower(towerCF * CFrame.new(0, 1, 0), Palettes.get("SmugglersAtoll"))
	tower.Parent = section

	-- 5. Galleon Shipwreck Mast (Y: 68)
	local mastCF = originCF * CFrame.new(startX + 4 * landmarkPitch, 0, 0)
	makePlinth(
		section,
		"Plinth_ShipwreckMast",
		mastCF * CFrame.new(0, 0.5, 0),
		Vector3.new(50, 1, 50),
		BrickColor.new("Brick yellow")
	)
	makeLabelPlaque(section, "GalleonShipwreckMast", mastCF * CFrame.new(0, 1.2, 28))
	local mast = LandmarkKit.createShipwreckMast(mastCF * CFrame.new(0, 1, 0), Palettes.get("DesertShoals"))
	mast.Parent = section

	-- 6. Overgrown Stone Ruin Spire (Y: 85)
	local spireCF = originCF * CFrame.new(startX + 5 * landmarkPitch, 0, 0)
	makePlinth(
		section,
		"Plinth_RuinSpire",
		spireCF * CFrame.new(0, 0.5, 0),
		Vector3.new(55, 1, 55),
		BrickColor.new("Earth green")
	)
	makeLabelPlaque(section, "OvergrownRuinSpire", spireCF * CFrame.new(0, 1.2, 31))
	local spire = LandmarkKit.createRuinSpire(spireCF * CFrame.new(0, 1, 0), Palettes.get("JungleRuins"))
	spire.Parent = section

	-- 7. Skull Rock & Cannon Bastion (Y: 64)
	local skullCF = originCF * CFrame.new(startX + 6 * landmarkPitch, 0, 0)
	makePlinth(
		section,
		"Plinth_SkullBastion",
		skullCF * CFrame.new(0, 0.5, 0),
		Vector3.new(55, 1, 55),
		BrickColor.new("Dark stone grey")
	)
	makeLabelPlaque(section, "SkullBastion", skullCF * CFrame.new(0, 1.2, 31))
	local skull = LandmarkKit.createSkullBastion(skullCF * CFrame.new(0, 1, 0), Palettes.get("PirateFort"))
	skull.Parent = section

	-- 8. Smoking Volcanic Spire (Y: 92)
	local volcanoCF = originCF * CFrame.new(startX + 7 * landmarkPitch, 0, 0)
	makePlinth(
		section,
		"Plinth_VolcanicSpire",
		volcanoCF * CFrame.new(0, 0.5, 0),
		Vector3.new(55, 1, 55),
		BrickColor.new("Basalt")
	)
	makeLabelPlaque(section, "SmokingVolcanicSpire", volcanoCF * CFrame.new(0, 1.2, 31))
	local volcano = LandmarkKit.createVolcanicSpire(volcanoCF * CFrame.new(0, 1, 0), Palettes.get("BurntIsland"))
	volcano.Parent = section

	return section
end

--------------------------------------------------------------------------------
-- Master Gallery Assembler
--------------------------------------------------------------------------------

function ShowcaseGallery.buildGallery(originCFrame: CFrame?): Model
	local baseCF = originCFrame or CFrame.new(0, 10, 0)

	local gallery = Instance.new("Model")
	gallery.Name = "ShowcaseGallery"

	-- Main Courtyard Centerpiece Floor
	local centerFloor = Instance.new("Part")
	centerFloor.Name = "ShowroomPlazaBase"
	centerFloor.Size = Vector3.new(720, 2, 720)
	centerFloor.CFrame = baseCF * CFrame.new(0, -1, 350)
	centerFloor.BrickColor = BrickColor.new("Dark stone grey")
	centerFloor.Material = Enum.Material.SmoothPlastic
	centerFloor.Anchored = true
	centerFloor.CanCollide = true
	centerFloor.CanTouch = false
	centerFloor.CanQuery = true
	centerFloor.CastShadow = false
	centerFloor.TopSurface = Enum.SurfaceType.Smooth
	centerFloor.BottomSurface = Enum.SurfaceType.Smooth
	centerFloor.Parent = gallery
	gallery.PrimaryPart = centerFloor

	-- Section 1: Biome Palettes (Z = 0)
	local palettesSection = ShowcaseGallery.createPalettesSection(baseCF * CFrame.new(0, 0, 0))
	palettesSection.Parent = gallery

	-- Section 2: Cliffs & Topography (Z = 120)
	local cliffsSection = ShowcaseGallery.createCliffSection(baseCF * CFrame.new(0, 0, 120))
	cliffsSection.Parent = gallery

	-- Section 3: Docks & Piers (Z = 240)
	local docksSection = ShowcaseGallery.createDockSection(baseCF * CFrame.new(0, 0, 240))
	docksSection.Parent = gallery

	-- Section 4: Props & Clusters (Z = 370)
	local propsSection = ShowcaseGallery.createPropsSection(baseCF * CFrame.new(0, 0, 370))
	propsSection.Parent = gallery

	-- Section 5: Foliage & Trees (Z = 500)
	local foliageSection = ShowcaseGallery.createFoliageSection(baseCF * CFrame.new(0, 0, 500))
	foliageSection.Parent = gallery

	-- Section 6: Hero Landmarks (Z = 670)
	local landmarksSection = ShowcaseGallery.createLandmarksSection(baseCF * CFrame.new(0, 0, 670))
	landmarksSection.Parent = gallery

	return gallery
end

-- Convenient alias
ShowcaseGallery.create = ShowcaseGallery.buildGallery

return table.freeze(ShowcaseGallery)
