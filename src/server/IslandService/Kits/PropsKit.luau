--!strict
-- PropsKit.luau
-- FROZEN (2026-11-15): stable foundation per SPEC-ARCHIPELAGO-MODERNIZATION.md Phase 2.5 — do not modify without orchestrator approval.
-- Modular prop and cluster factory library for Kraken Seas.
-- Complies with Fisch aesthetic specification and Level Design laws:
-- - Individual props: merchant shacks, crates, barrels, market stalls, treasure chests
-- - Pre-composed organic clusters: createCargoCluster, createMarketStallCluster, createCampsiteCluster, createRuinedTimbersCluster
-- - 3–5 prop asymmetry (1 large, 2 medium, 2 small) with negative space
-- - Designated 'VendorCounter' parts for optional CollectionService tags / ProximityPrompts
-- - Sourced BrickColors from Palettes.luau
-- - All parts Anchored=true; decorative parts CastShadow=false, CanTouch=false, CanQuery=false

local PropsKit = {}

export type BrickColorPalette = {
	Ground: BrickColor,
	PathRockTrim: BrickColor,
	StructuresWood: BrickColor,
	Foliage: BrickColor,
	InteractableAccent: BrickColor,
	NeonElement: BrickColor,
}

export type Color3Palette = {
	Ground: Color3,
	PathRockTrim: Color3,
	StructuresWood: Color3,
	Foliage: Color3,
	InteractableAccent: Color3,
	NeonElement: Color3,
}

export type Palette = BrickColorPalette | Color3Palette

local DEFAULT_PALETTE: BrickColorPalette = {
	Ground = BrickColor.new("Shamrock"),
	PathRockTrim = BrickColor.new("Light brick yellow"),
	StructuresWood = BrickColor.new("Reddish brown"),
	Foliage = BrickColor.new("Sea green"),
	InteractableAccent = BrickColor.new("Bright blue"),
	NeonElement = BrickColor.new("Toothpaste"),
}

local function toBrickColors(p: any): BrickColorPalette
	return {
		Ground = if typeof(p.Ground) == "BrickColor" then p.Ground else BrickColor.new(p.Ground),
		PathRockTrim = if typeof(p.PathRockTrim) == "BrickColor"
			then p.PathRockTrim
			else BrickColor.new(p.PathRockTrim),
		StructuresWood = if typeof(p.StructuresWood) == "BrickColor"
			then p.StructuresWood
			else BrickColor.new(p.StructuresWood),
		Foliage = if typeof(p.Foliage) == "BrickColor" then p.Foliage else BrickColor.new(p.Foliage),
		InteractableAccent = if typeof(p.InteractableAccent) == "BrickColor"
			then p.InteractableAccent
			else BrickColor.new(p.InteractableAccent),
		NeonElement = if typeof(p.NeonElement) == "BrickColor" then p.NeonElement else BrickColor.new(p.NeonElement),
	}
end

local function getActivePalette(customPalette: any): BrickColorPalette
	if customPalette then
		if typeof(customPalette) == "table" then
			if customPalette.StructuresWood then
				return toBrickColors(customPalette)
			elseif customPalette.palette and customPalette.palette.StructuresWood then
				return toBrickColors(customPalette.palette)
			end
		end
	end

	local success, PalettesModule = pcall(function()
		return require(script.Parent.Palettes)
	end)
	if success and type(PalettesModule) == "table" then
		if PalettesModule.toBrickColors and PalettesModule.HarborBay then
			return PalettesModule.toBrickColors(PalettesModule.HarborBay)
		end
		local p = PalettesModule.HarborBay
			or (PalettesModule.Palettes and PalettesModule.Palettes.HarborBay)
			or (PalettesModule.get and PalettesModule.get("HarborBay"))
		if p then
			return toBrickColors(p)
		end
	end

	return DEFAULT_PALETTE
end

-- Sets part color regardless of whether a Color3 or BrickColor is supplied
local function applyColor(part: BasePart, color: any)
	if typeof(color) == "Color3" then
		part.Color = color
	elseif typeof(color) == "BrickColor" then
		part.BrickColor = color
	end
end

-- Helper to instantiate anchored parts with standardized flags
local function createPart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: any,
	material: Enum.Material?,
	isDecorative: boolean?,
	canCollide: boolean?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	applyColor(part, color)
	part.Material = material or Enum.Material.WoodPlanks
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth

	if isDecorative then
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.CastShadow = false
	else
		part.CanCollide = canCollide ~= false
		part.CanTouch = false -- C-9 project standard
		part.CanQuery = true
		part.CastShadow = true
	end

	return part
end

-- Helper to instantiate cylinder parts (barrels, logs)
local function createCylinder(
	name: string,
	size: Vector3, -- In Roblox cylinders, Size.X is length, Size.Y and Size.Z are diameter
	cframe: CFrame,
	color: any,
	material: Enum.Material?,
	isDecorative: boolean?
): Part
	local cylinder = Instance.new("Part")
	cylinder.Name = name
	cylinder.Shape = Enum.PartType.Cylinder
	cylinder.Size = size
	cylinder.CFrame = cframe
	applyColor(cylinder, color)
	cylinder.Material = material or Enum.Material.WoodPlanks
	cylinder.Anchored = true
	cylinder.TopSurface = Enum.SurfaceType.Smooth
	cylinder.BottomSurface = Enum.SurfaceType.Smooth

	if isDecorative then
		cylinder.CanCollide = false
		cylinder.CanTouch = false
		cylinder.CanQuery = false
		cylinder.CastShadow = false
	else
		cylinder.CanCollide = true
		cylinder.CanTouch = false
		cylinder.CanQuery = true
		cylinder.CastShadow = true
	end

	return cylinder
end

--------------------------------------------------------------------------------
-- INDIVIDUAL PROPS
--------------------------------------------------------------------------------

-- 1. Wooden Crate (reinforced corners and trim)
function PropsKit.createCrate(cframe: CFrame, customPalette: Palette?, sizeOverride: Vector3?): Model
	local palette = getActivePalette(customPalette)
	local size = sizeOverride or Vector3.new(3, 3, 3)

	local model = Instance.new("Model")
	model.Name = "Crate"

	-- Main crate body
	local body = createPart(
		"CrateBody",
		size,
		cframe * CFrame.new(0, size.Y / 2, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	body.Parent = model
	model.PrimaryPart = body

	-- Corner reinforcement bands
	local trimThickness = 0.2
	local trimWidth = 0.4
	local halfY = size.Y / 2
	local halfZ = size.Z / 2

	-- Top & bottom rim borders (decorative)
	local topRim = createPart(
		"TopRim",
		Vector3.new(size.X + trimThickness, trimWidth, size.Z + trimThickness),
		cframe * CFrame.new(0, size.Y - trimWidth / 2, 0),
		palette.PathRockTrim,
		Enum.Material.WoodPlanks,
		true
	)
	topRim.Parent = model

	local bottomRim = createPart(
		"BottomRim",
		Vector3.new(size.X + trimThickness, trimWidth, size.Z + trimThickness),
		cframe * CFrame.new(0, trimWidth / 2, 0),
		palette.PathRockTrim,
		Enum.Material.WoodPlanks,
		true
	)
	bottomRim.Parent = model

	-- Diagonal cross braces on front/back
	local diagLength = math.sqrt(size.X * size.X + size.Y * size.Y) * 0.85
	local diagAngle = math.atan2(size.Y, size.X)
	local frontBrace = createPart(
		"FrontBrace",
		Vector3.new(diagLength, 0.3, trimThickness),
		cframe * CFrame.new(0, halfY, halfZ + trimThickness / 2) * CFrame.Angles(0, 0, diagAngle),
		palette.PathRockTrim,
		Enum.Material.WoodPlanks,
		true
	)
	frontBrace.Parent = model

	return model
end

-- 2. Wooden Barrel (with iron hoops, supports upright or tipped)
function PropsKit.createBarrel(cframe: CFrame, customPalette: Palette?, isTipped: boolean?): Model
	local palette = getActivePalette(customPalette)
	local height = 3.4
	local diameter = 2.6

	local model = Instance.new("Model")
	model.Name = "Barrel"

	local baseCF = cframe
	if isTipped then
		-- Lie down along ground: cylinder length axis (local X) stays horizontal
		-- and the body rests on its side (center at the radius height).
		baseCF = cframe * CFrame.new(0, diameter / 2, 0)
	else
		-- Stand upright (Roblox cylinder axis is X, so rotate 90 deg around Z to make upright)
		baseCF = cframe * CFrame.new(0, height / 2, 0) * CFrame.Angles(0, 0, math.rad(90))
	end

	-- Main barrel body cylinder (Size: X = height along cylinder axis, Y & Z = diameter)
	local body = createCylinder(
		"BarrelBody",
		Vector3.new(height, diameter, diameter),
		baseCF,
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false
	)
	body.Parent = model
	model.PrimaryPart = body

	-- Decorative Iron Hoop Bands
	local hoopDiameter = diameter + 0.15
	local hoopWidth = 0.25

	local topHoop = createCylinder(
		"TopHoop",
		Vector3.new(hoopWidth, hoopDiameter, hoopDiameter),
		baseCF * CFrame.new(height * 0.3, 0, 0),
		palette.PathRockTrim,
		Enum.Material.Metal,
		true
	)
	topHoop.Parent = model

	local bottomHoop = createCylinder(
		"BottomHoop",
		Vector3.new(hoopWidth, hoopDiameter, hoopDiameter),
		baseCF * CFrame.new(-height * 0.3, 0, 0),
		palette.PathRockTrim,
		Enum.Material.Metal,
		true
	)
	bottomHoop.Parent = model

	return model
end

-- 3. Treasure Chest (with iron bindings, latch, and optional open treasure state)
function PropsKit.createTreasureChest(cframe: CFrame, customPalette: Palette?, isOpen: boolean?): Model
	local palette = getActivePalette(customPalette)
	local width = 3.2
	local height = 1.8
	local depth = 2.2

	local model = Instance.new("Model")
	model.Name = "TreasureChest"

	-- Chest main wooden tub
	local baseCF = cframe * CFrame.new(0, height / 2, 0)
	local base = createPart(
		"ChestBase",
		Vector3.new(width, height, depth),
		baseCF,
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	base.Parent = model
	model.PrimaryPart = base

	-- Iron strap bindings on base
	local strap1 = createPart(
		"Strap1",
		Vector3.new(0.3, height + 0.05, depth + 0.05),
		baseCF * CFrame.new(-width * 0.3, 0, 0),
		palette.PathRockTrim,
		Enum.Material.Metal,
		true
	)
	strap1.Parent = model

	local strap2 = createPart(
		"Strap2",
		Vector3.new(0.3, height + 0.05, depth + 0.05),
		baseCF * CFrame.new(width * 0.3, 0, 0),
		palette.PathRockTrim,
		Enum.Material.Metal,
		true
	)
	strap2.Parent = model

	-- Chest Lid
	local lidHeight = 0.9
	if isOpen then
		-- Lid swung open back at 70 degrees
		local hingeCF = baseCF * CFrame.new(0, height / 2, -depth / 2)
		local lidCF = hingeCF * CFrame.Angles(math.rad(-70), 0, 0) * CFrame.new(0, lidHeight / 2, depth / 2)
		local lid = createPart(
			"ChestLid",
			Vector3.new(width, lidHeight, depth),
			lidCF,
			palette.StructuresWood,
			Enum.Material.WoodPlanks,
			false,
			true
		)
		lid.Parent = model

		-- Gleaming treasure mound inside open chest
		local treasure = createPart(
			"TreasurePile",
			Vector3.new(width - 0.4, 0.6, depth - 0.4),
			baseCF * CFrame.new(0, height / 2 - 0.1, 0),
			palette.InteractableAccent,
			Enum.Material.Neon,
			true
		)
		treasure.Parent = model

		-- Treasure glow
		local light = Instance.new("PointLight")
		light.Name = "TreasureGlow"
		light.Color = Color3.fromRGB(255, 220, 100)
		light.Brightness = 1.5
		light.Range = 10
		light.Shadows = false
		light.Parent = treasure
	else
		-- Closed lid atop the base
		local lidCF = baseCF * CFrame.new(0, height / 2 + lidHeight / 2, 0)
		local lid = createPart(
			"ChestLid",
			Vector3.new(width, lidHeight, depth),
			lidCF,
			palette.StructuresWood,
			Enum.Material.WoodPlanks,
			false,
			true
		)
		lid.Parent = model

		-- Golden latch on front
		local latch = createPart(
			"ChestLatch",
			Vector3.new(0.6, 0.6, 0.2),
			baseCF * CFrame.new(0, height / 2, depth / 2 + 0.1),
			palette.InteractableAccent,
			Enum.Material.Metal,
			true
		)
		latch.Parent = model
	end

	return model
end

-- 4. Market Stall (with striped awning and designated VendorCounter)
function PropsKit.createMarketStall(cframe: CFrame, customPalette: Palette?): Model
	local palette = getActivePalette(customPalette)
	local width = 8.0
	local depth = 6.0
	local height = 8.5

	local model = Instance.new("Model")
	model.Name = "MarketStall"

	-- 4 Corner timber posts
	local postSize = Vector3.new(0.8, height, 0.8)
	local halfW = width / 2 - 0.4
	local halfD = depth / 2 - 0.4

	local postPositions = {
		Vector3.new(-halfW, height / 2, -halfD),
		Vector3.new(halfW, height / 2, -halfD),
		Vector3.new(-halfW, height / 2, halfD),
		Vector3.new(halfW, height / 2, halfD),
	}

	for i, pos in ipairs(postPositions) do
		local post = createPart(
			string.format("Post_%d", i),
			postSize,
			cframe * CFrame.new(pos),
			palette.StructuresWood,
			Enum.Material.WoodPlanks,
			false,
			true
		)
		post.Parent = model
	end

	-- DESIGNATED VENDOR COUNTER (Prominent interaction surface for CollectionService / ProximityPrompts)
	local counterWidth = width - 0.8
	local counterHeight = 2.8
	local counterDepth = 2.4
	local counterCF = cframe * CFrame.new(0, counterHeight / 2, halfD - counterDepth / 2)
	local counter = createPart(
		"VendorCounter", -- Exact designated name required by specification
		Vector3.new(counterWidth, counterHeight, counterDepth),
		counterCF,
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	counter.TopSurface = Enum.SurfaceType.Studs -- Wooden counter top with studs
	counter.Parent = model
	model.PrimaryPart = counter

	-- Back display table / shelf
	local rearTable = createPart(
		"RearShelf",
		Vector3.new(width - 1.2, 2.0, 1.8),
		cframe * CFrame.new(0, 1.0, -halfD + 1.0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	rearTable.Parent = model

	-- Striped Awning Canopy (alternating colored fabric strips over sloped rafters)
	local awningCF = cframe * CFrame.new(0, height - 0.6, 0) * CFrame.Angles(math.rad(-10), 0, 0)
	local stripCount = 5
	local stripWidth = (width + 0.8) / stripCount
	local awningDepth = depth + 1.6

	for i = 1, stripCount do
		local xOffset = -((width + 0.8) / 2) + (i - 0.5) * stripWidth
		local stripColor = (i % 2 == 1) and palette.InteractableAccent or palette.PathRockTrim
		local awningStrip = createPart(
			string.format("AwningStrip_%d", i),
			Vector3.new(stripWidth - 0.05, 0.4, awningDepth),
			awningCF * CFrame.new(xOffset, 0, 0),
			stripColor,
			Enum.Material.Plastic,
			true
		)
		awningStrip.Parent = model
	end

	-- Hanging Lantern on front post
	local lanternCore = createPart(
		"StallLantern",
		Vector3.new(0.8, 1.0, 0.8),
		cframe * CFrame.new(-halfW - 0.4, height - 1.8, halfD),
		palette.NeonElement,
		Enum.Material.Neon,
		true
	)
	lanternCore.Parent = model

	local light = Instance.new("PointLight")
	light.Name = "LanternLight"
	light.Color = Color3.fromRGB(255, 205, 120)
	light.Brightness = 1.8
	light.Range = 16
	light.Shadows = false
	light.Parent = lanternCore

	return model
end

-- 5. Merchant Shack (rustic building with enclosed walls, overhanging roof, and designated VendorCounter)
function PropsKit.createMerchantShack(cframe: CFrame, customPalette: Palette?): Model
	local palette = getActivePalette(customPalette)
	local width = 14.0
	local depth = 12.0
	local wallHeight = 8.0

	local model = Instance.new("Model")
	model.Name = "MerchantShack"

	-- Foundation deck
	local floorDeck = createPart(
		"FloorDeck",
		Vector3.new(width + 2, 0.8, depth + 2),
		cframe * CFrame.new(0, 0.4, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	floorDeck.TopSurface = Enum.SurfaceType.Studs
	floorDeck.Parent = model
	model.PrimaryPart = floorDeck

	-- Back Wall
	local backWall = createPart(
		"BackWall",
		Vector3.new(width, wallHeight, 0.8),
		cframe * CFrame.new(0, wallHeight / 2 + 0.8, -depth / 2 + 0.4),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	backWall.Parent = model

	-- Left Wall
	local leftWall = createPart(
		"LeftWall",
		Vector3.new(0.8, wallHeight, depth - 0.8),
		cframe * CFrame.new(-width / 2 + 0.4, wallHeight / 2 + 0.8, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	leftWall.Parent = model

	-- Right Wall
	local rightWall = createPart(
		"RightWall",
		Vector3.new(0.8, wallHeight, depth - 0.8),
		cframe * CFrame.new(width / 2 - 0.4, wallHeight / 2 + 0.8, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	rightWall.Parent = model

	-- DESIGNATED VENDOR COUNTER (Open front service counter)
	local counterWidth = 8.0
	local counterHeight = 2.8
	local counterDepth = 2.2
	local counter = createPart(
		"VendorCounter", -- Required by specification for CollectionService / ProximityPrompts
		Vector3.new(counterWidth, counterHeight, counterDepth),
		cframe * CFrame.new(0, counterHeight / 2 + 0.8, depth / 2 - counterDepth / 2),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	counter.TopSurface = Enum.SurfaceType.Studs
	counter.Parent = model

	-- Front corner posts
	local postL = createPart(
		"FrontPostL",
		Vector3.new(1.0, wallHeight, 1.0),
		cframe * CFrame.new(-width / 2 + 0.5, wallHeight / 2 + 0.8, depth / 2 - 0.5),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	postL.Parent = model

	local postR = createPart(
		"FrontPostR",
		Vector3.new(1.0, wallHeight, 1.0),
		cframe * CFrame.new(width / 2 - 0.5, wallHeight / 2 + 0.8, depth / 2 - 0.5),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	postR.Parent = model

	-- Slanted Overhanging Roof
	local roofWidth = width + 3.0
	local roofDepth = depth + 3.5
	local roofCF = cframe * CFrame.new(0, wallHeight + 2.0, 0.4) * CFrame.Angles(math.rad(-14), 0, 0)
	local roof = createPart(
		"ShackRoof",
		Vector3.new(roofWidth, 0.6, roofDepth),
		roofCF,
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	roof.Parent = model

	-- Porch hanging lantern with warm point light
	local lantern = createPart(
		"PorchLantern",
		Vector3.new(1.0, 1.2, 1.0),
		cframe * CFrame.new(0, wallHeight + 0.2, depth / 2 + 0.8),
		palette.NeonElement,
		Enum.Material.Neon,
		true
	)
	lantern.Parent = model

	local light = Instance.new("PointLight")
	light.Name = "PorchLight"
	light.Color = Color3.fromRGB(255, 205, 120)
	light.Brightness = 2.0
	light.Range = 22
	light.Shadows = false
	light.Parent = lantern

	return model
end

--------------------------------------------------------------------------------
-- PRE-COMPOSED ORGANIC CLUSTERS (3–5 Prop Asymmetry)
--------------------------------------------------------------------------------

-- 1. Cargo Cluster (1 large crate stack, 2 medium barrels/crates, 2 small crates/tipped barrel)
function PropsKit.createCargoCluster(cframe: CFrame, customPalette: Palette?): Model
	local palette = getActivePalette(customPalette)
	local model = Instance.new("Model")
	model.Name = "CargoCluster"

	-- 1. LARGE (Anchor prop): Heavy cargo crate
	local largeCrate = PropsKit.createCrate(cframe * CFrame.new(-1.2, 0, 0), palette, Vector3.new(4.2, 3.8, 4.2))
	largeCrate.Parent = model
	model.PrimaryPart = largeCrate.PrimaryPart

	-- 2. MEDIUM 1: Upright cargo barrel
	local barrel1 = PropsKit.createBarrel(cframe * CFrame.new(2.4, 0, -0.8), palette, false)
	barrel1.Parent = model

	-- 3. MEDIUM 2: Secondary wooden crate stepped at subtle offset
	local medCrate = PropsKit.createCrate(
		cframe * CFrame.new(1.8, 0, 2.0) * CFrame.Angles(0, math.rad(15), 0),
		palette,
		Vector3.new(2.8, 2.8, 2.8)
	)
	medCrate.Parent = model

	-- 4. SMALL 1: Small crate stacked atop the large crate
	local smallCrate = PropsKit.createCrate(
		cframe * CFrame.new(-1.0, 3.8, 0.4) * CFrame.Angles(0, math.rad(-10), 0),
		palette,
		Vector3.new(2.0, 1.8, 2.0)
	)
	smallCrate.Parent = model

	-- 5. SMALL 2: Tipped barrel resting on its side
	local tippedBarrel =
		PropsKit.createBarrel(cframe * CFrame.new(-3.6, 0, 1.2) * CFrame.Angles(0, math.rad(35), 0), palette, true)
	tippedBarrel.Parent = model

	return model
end

-- 2. Market Stall Cluster (Stall with VendorCounter, flanked by barrel stack, crate duo, and display ware)
function PropsKit.createMarketStallCluster(cframe: CFrame, customPalette: Palette?): Model
	local palette = getActivePalette(customPalette)
	local model = Instance.new("Model")
	model.Name = "MarketStallCluster"

	-- 1. LARGE: Market Stall centerpiece with designated VendorCounter
	local stall = PropsKit.createMarketStall(cframe, palette)
	stall.Parent = model

	-- Propagate PrimaryPart and ensure VendorCounter is top-level accessible
	model.PrimaryPart = stall.PrimaryPart

	-- 2. MEDIUM 1: Barrel pair on left flank
	local leftBarrel1 = PropsKit.createBarrel(cframe * CFrame.new(-5.2, 0, 1.0), palette, false)
	leftBarrel1.Parent = model

	local leftBarrel2 = PropsKit.createBarrel(cframe * CFrame.new(-5.0, 0, -1.4), palette, false)
	leftBarrel2.Parent = model

	-- 3. MEDIUM 2: Crate stack on right flank
	local rightCrate1 = PropsKit.createCrate(
		cframe * CFrame.new(5.2, 0, 0.8) * CFrame.Angles(0, math.rad(8), 0),
		palette,
		Vector3.new(2.8, 2.8, 2.8)
	)
	rightCrate1.Parent = model

	-- 4. SMALL 1: Crate stacked atop right crate
	local rightCrate2 = PropsKit.createCrate(
		cframe * CFrame.new(5.2, 2.8, 0.8) * CFrame.Angles(0, math.rad(-12), 0),
		palette,
		Vector3.new(2.0, 1.8, 2.0)
	)
	rightCrate2.Parent = model

	-- 5. SMALL 2: Small treasure or supply chest tucked into the stall corner
	local chest = PropsKit.createTreasureChest(
		cframe * CFrame.new(-3.4, 0, 2.2) * CFrame.Angles(0, math.rad(-20), 0),
		palette,
		false
	)
	chest.Parent = model

	return model
end

-- 3. Campsite Cluster (Campfire pit, warm PointLight, A-frame lean-to shelter, 2 log benches, supply crate)
function PropsKit.createCampsiteCluster(cframe: CFrame, customPalette: Palette?): Model
	local palette = getActivePalette(customPalette)
	local model = Instance.new("Model")
	model.Name = "CampsiteCluster"

	-- 1. CAMPFIRE CENTERPIECE (Stone ring + crossed logs + neon embers + PointLight)
	local firePitCF = cframe * CFrame.new(0, 0, 0)

	-- Stone ring (6 stones around fire)
	local stoneRadius = 2.2
	for i = 1, 6 do
		local angle = (i / 6) * math.pi * 2
		local stonePos = Vector3.new(math.cos(angle) * stoneRadius, 0.4, math.sin(angle) * stoneRadius)
		local stone = createPart(
			string.format("FireStone_%d", i),
			Vector3.new(1.2, 0.8, 1.2),
			firePitCF * CFrame.new(stonePos),
			palette.PathRockTrim,
			Enum.Material.Slate,
			false,
			true
		)
		stone.Parent = model
	end

	-- Crossed wooden logs
	local log1 = createCylinder(
		"FireLog_1",
		Vector3.new(3.0, 0.6, 0.6),
		firePitCF * CFrame.new(0, 0.4, 0) * CFrame.Angles(0, math.rad(30), 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		true
	)
	log1.Parent = model

	local log2 = createCylinder(
		"FireLog_2",
		Vector3.new(3.0, 0.6, 0.6),
		firePitCF * CFrame.new(0, 0.6, 0) * CFrame.Angles(0, math.rad(-45), 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		true
	)
	log2.Parent = model

	-- Glowing fire core
	local fireCore = createPart(
		"FireCore",
		Vector3.new(1.4, 0.8, 1.4),
		firePitCF * CFrame.new(0, 0.5, 0),
		palette.NeonElement,
		Enum.Material.Neon,
		true
	)
	fireCore.Parent = model
	model.PrimaryPart = fireCore

	local fireLight = Instance.new("PointLight")
	fireLight.Name = "CampfireLight"
	fireLight.Color = Color3.fromRGB(255, 160, 60)
	fireLight.Brightness = 2.5
	fireLight.Range = 20
	fireLight.Shadows = false
	fireLight.Parent = fireCore

	-- 2. LARGE/MEDIUM: A-Frame Lean-to Shelter
	local shelterCF = cframe * CFrame.new(0, 0, -6.5)
	local ridgePole = createCylinder(
		"RidgePole",
		Vector3.new(7.0, 0.6, 0.6),
		shelterCF * CFrame.new(0, 4.5, 0) * CFrame.Angles(0, 0, math.rad(90)),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false
	)
	ridgePole.Parent = model

	-- Slanted canvas tarp
	local tarp = createPart(
		"ShelterTarp",
		Vector3.new(6.8, 0.4, 5.8),
		shelterCF * CFrame.new(0, 2.4, -1.8) * CFrame.Angles(math.rad(42), 0, 0),
		palette.PathRockTrim,
		Enum.Material.Fabric,
		false,
		true
	)
	tarp.Parent = model

	-- 3. MEDIUM 1: Sitting Log Bench 1
	local bench1 = createCylinder(
		"LogBench_1",
		Vector3.new(5.0, 1.2, 1.2),
		cframe * CFrame.new(-3.8, 0.6, 1.0) * CFrame.Angles(0, math.rad(40), math.rad(90)),
		palette.StructuresWood,
		Enum.Material.Wood,
		false
	)
	bench1.Parent = model

	-- 4. MEDIUM 2: Sitting Log Bench 2
	local bench2 = createCylinder(
		"LogBench_2",
		Vector3.new(5.0, 1.2, 1.2),
		cframe * CFrame.new(3.8, 0.6, 1.4) * CFrame.Angles(0, math.rad(-35), math.rad(90)),
		palette.StructuresWood,
		Enum.Material.Wood,
		false
	)
	bench2.Parent = model

	-- 5. SMALL: Supply Crate beside shelter
	local supplyCrate = PropsKit.createCrate(
		shelterCF * CFrame.new(2.8, 0, 1.0) * CFrame.Angles(0, math.rad(15), 0),
		palette,
		Vector3.new(2.2, 2.2, 2.2)
	)
	supplyCrate.Parent = model

	return model
end

-- 4. Ruined Timbers Cluster (Storytelling: broken ship ribs, splintered hull planks, half-buried crate and barrel)
function PropsKit.createRuinedTimbersCluster(cframe: CFrame, customPalette: Palette?): Model
	local palette = getActivePalette(customPalette)
	local model = Instance.new("Model")
	model.Name = "RuinedTimbersCluster"

	-- 1. LARGE: Primary Ship Keel Rib (curved/angled wooden rib jutting up from ground)
	local ribLength1 = 14.0
	local ribCF1 = cframe
		* CFrame.new(-1.8, ribLength1 * 0.4, -0.6)
		* CFrame.Angles(math.rad(-15), math.rad(25), math.rad(32))
	local primaryRib = createPart(
		"KeelRib_1",
		Vector3.new(1.4, ribLength1, 1.4),
		ribCF1,
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	primaryRib.Parent = model
	model.PrimaryPart = primaryRib

	-- 2. MEDIUM 1: Secondary Broken Timber Rib
	local ribLength2 = 10.0
	local ribCF2 = cframe
		* CFrame.new(2.0, ribLength2 * 0.35, 1.2)
		* CFrame.Angles(math.rad(20), math.rad(-15), math.rad(-28))
	local secondaryRib = createPart(
		"KeelRib_2",
		Vector3.new(1.2, ribLength2, 1.2),
		ribCF2,
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	secondaryRib.Parent = model

	-- 3. MEDIUM 2: Half-buried Weathered Cargo Crate (angled as if sunk into sand/shingle)
	local crateCF = cframe * CFrame.new(0.8, 0.4, -1.8) * CFrame.Angles(math.rad(-12), math.rad(18), math.rad(10))
	local sunkenCrate = PropsKit.createCrate(crateCF, palette, Vector3.new(3.2, 3.2, 3.2))
	sunkenCrate.Parent = model

	-- 4. SMALL 1: Half-buried Tipped Barrel
	local barrelCF = cframe * CFrame.new(-3.2, 0.2, 1.8) * CFrame.Angles(math.rad(14), math.rad(-22), math.rad(78))
	local sunkenBarrel = PropsKit.createBarrel(barrelCF, palette, true)
	sunkenBarrel.Parent = model

	-- 5. SMALL 2: Splintered Hull Planks lying on ground
	local plank1 = createPart(
		"DebrisPlank_1",
		Vector3.new(5.4, 0.3, 1.0),
		cframe * CFrame.new(1.2, 0.15, 3.0) * CFrame.Angles(0, math.rad(42), 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		true
	)
	plank1.Parent = model

	local plank2 = createPart(
		"DebrisPlank_2",
		Vector3.new(4.2, 0.3, 0.8),
		cframe * CFrame.new(-2.2, 0.15, -2.4) * CFrame.Angles(0, math.rad(-30), 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		true
	)
	plank2.Parent = model

	return model
end

return PropsKit
