local roblox = require("@lune/roblox")
local fs = require("@lune/fs")

local function hex(h: string): any
	local r = tonumber(h:sub(2, 3), 16) or 255
	local g = tonumber(h:sub(4, 5), 16) or 255
	local b = tonumber(h:sub(6, 7), 16) or 255
	return roblox.Color3.fromRGB(r, g, b)
end

local assetsRoot = roblox.Instance.new("Folder")
assetsRoot.Name = "Assets"

-- Helper to construct a base prototype model
local function createModel(parentFolder: any, name: string): any
	local m = roblox.Instance.new("Model")
	m.Name = name
	m.Parent = parentFolder
	return m
end

local function createPart(parent: any, name: string, size: any, cf: any, color: any, material: any): any
	local p = roblox.Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.Size = size
	p.CFrame = cf or roblox.CFrame.new()
	p.Color = color
	p.Material = material or roblox.Enum.Material.SmoothPlastic
	p.Parent = parent
	return p
end

--------------------------------------------------------------------------------
-- Common Prototype Factories
--------------------------------------------------------------------------------

local function buildBlossomTreeLarge(parent: any): any
	local m = createModel(parent, "BlossomTree_Large")
	local trunk = createPart(
		m,
		"Trunk",
		roblox.Vector3.new(6, 36, 6),
		roblox.CFrame.new(0, 18, 0),
		hex("#694028"),
		roblox.Enum.Material.Wood
	)
	m.PrimaryPart = trunk
	createPart(
		m,
		"Canopy_Base",
		roblox.Vector3.new(28, 12, 28),
		roblox.CFrame.new(0, 34, 0),
		roblox.Color3.fromRGB(255, 180, 210),
		roblox.Enum.Material.LeafyGrass
	)
	createPart(
		m,
		"Canopy_Mid",
		roblox.Vector3.new(22, 10, 22),
		roblox.CFrame.new(0, 40, 0),
		roblox.Color3.fromRGB(255, 195, 220),
		roblox.Enum.Material.LeafyGrass
	)
	createPart(
		m,
		"Canopy_Top",
		roblox.Vector3.new(14, 8, 14),
		roblox.CFrame.new(0, 45, 0),
		roblox.Color3.fromRGB(255, 210, 230),
		roblox.Enum.Material.LeafyGrass
	)
	local light = roblox.Instance.new("PointLight")
	light.Name = "BlossomGlow"
	light.Range = 24
	light.Color = roblox.Color3.fromRGB(255, 180, 210)
	light.Brightness = 1.5
	light.Parent = trunk
	return m
end

local function buildBlossomTreeMedium(parent: any): any
	local m = createModel(parent, "BlossomTree_Medium")
	local trunk = createPart(
		m,
		"Trunk",
		roblox.Vector3.new(3, 18, 3),
		roblox.CFrame.new(0, 9, 0),
		hex("#734B30"),
		roblox.Enum.Material.Wood
	)
	m.PrimaryPart = trunk
	createPart(
		m,
		"Canopy_Lower",
		roblox.Vector3.new(16, 8, 16),
		roblox.CFrame.new(0, 17, 0),
		roblox.Color3.fromRGB(255, 185, 215),
		roblox.Enum.Material.LeafyGrass
	)
	createPart(
		m,
		"Canopy_Upper",
		roblox.Vector3.new(11, 6, 11),
		roblox.CFrame.new(0, 22, 0),
		roblox.Color3.fromRGB(255, 200, 225),
		roblox.Enum.Material.LeafyGrass
	)
	return m
end

local function buildPalmTreeMedium(parent: any): any
	local m = createModel(parent, "PalmTree_Medium")
	local trunk = createPart(
		m,
		"Trunk",
		roblox.Vector3.new(2.4, 20, 2.4),
		roblox.CFrame.new(0, 10, 0),
		hex("#7A583A"),
		roblox.Enum.Material.Wood
	)
	m.PrimaryPart = trunk
	createPart(
		m,
		"Fronds_Base",
		roblox.Vector3.new(18, 2, 18),
		roblox.CFrame.new(0, 19.5, 0),
		roblox.Color3.fromRGB(80, 140, 60),
		roblox.Enum.Material.LeafyGrass
	)
	createPart(
		m,
		"Fronds_Top",
		roblox.Vector3.new(12, 3, 12),
		roblox.CFrame.new(0, 21, 0),
		roblox.Color3.fromRGB(95, 160, 70),
		roblox.Enum.Material.LeafyGrass
	)
	return m
end

local function buildRockSpireA(parent: any, color1: any?, color2: any?): any
	local m = createModel(parent, "RockSpire_A")
	local rock = createPart(
		m,
		"Spire",
		roblox.Vector3.new(6, 18, 6),
		roblox.CFrame.new(0, 9, 0),
		color1 or roblox.Color3.fromRGB(130, 125, 120),
		roblox.Enum.Material.Basalt
	)
	m.PrimaryPart = rock
	createPart(
		m,
		"SpireCap",
		roblox.Vector3.new(4, 8, 4),
		roblox.CFrame.new(0, 18, 0),
		color2 or roblox.Color3.fromRGB(150, 145, 140),
		roblox.Enum.Material.Rock
	)
	return m
end

local function buildRockSpireLarge(parent: any): any
	local m = createModel(parent, "RockSpire_Large")
	local rock = createPart(
		m,
		"Spire",
		roblox.Vector3.new(14, 48, 14),
		roblox.CFrame.new(0, 24, 0),
		hex("#454348"),
		roblox.Enum.Material.Basalt
	)
	m.PrimaryPart = rock
	createPart(
		m,
		"SpireCap",
		roblox.Vector3.new(10, 24, 10),
		roblox.CFrame.new(0, 48, 0),
		hex("#58555A"),
		roblox.Enum.Material.Rock
	)
	createPart(
		m,
		"Peak",
		roblox.Vector3.new(5, 12, 5),
		roblox.CFrame.new(0, 60, 0),
		hex("#706C72"),
		roblox.Enum.Material.Slate
	)
	return m
end

local function buildDockBollard(parent: any): any
	local m = createModel(parent, "DockBollard")
	local post = createPart(
		m,
		"Post",
		roblox.Vector3.new(1.4, 3.2, 1.4),
		roblox.CFrame.new(0, 1.6, 0),
		roblox.Color3.fromRGB(133, 94, 66),
		roblox.Enum.Material.Wood
	)
	m.PrimaryPart = post
	createPart(
		m,
		"Cap",
		roblox.Vector3.new(1.8, 0.5, 1.8),
		roblox.CFrame.new(0, 3.2, 0),
		roblox.Color3.fromRGB(100, 70, 50),
		roblox.Enum.Material.Wood
	)
	return m
end

local function buildMarketCrateA(parent: any): any
	local m = createModel(parent, "MarketCrate_A")
	local crate = createPart(
		m,
		"Crate",
		roblox.Vector3.new(3, 3, 3),
		roblox.CFrame.new(0, 1.5, 0),
		roblox.Color3.fromRGB(160, 120, 80),
		roblox.Enum.Material.WoodPlanks
	)
	m.PrimaryPart = crate
	return m
end

local function buildCargoCrateA(parent: any): any
	local m = createModel(parent, "CargoCrate_A")
	local crate = createPart(
		m,
		"Crate",
		roblox.Vector3.new(3.5, 3.5, 3.5),
		roblox.CFrame.new(0, 1.75, 0),
		hex("#6B5238"),
		roblox.Enum.Material.WoodPlanks
	)
	m.PrimaryPart = crate
	createPart(
		m,
		"IronBand",
		roblox.Vector3.new(3.6, 0.4, 3.6),
		roblox.CFrame.new(0, 1.75, 0),
		hex("#3A3835"),
		roblox.Enum.Material.Metal
	)
	return m
end

local function buildMarketBarrelA(parent: any): any
	local m = createModel(parent, "MarketBarrel_A")
	local barrel = createPart(
		m,
		"Barrel",
		roblox.Vector3.new(2.8, 3.8, 2.8),
		roblox.CFrame.new(0, 1.9, 0),
		roblox.Color3.fromRGB(120, 85, 55),
		roblox.Enum.Material.Wood
	)
	m.PrimaryPart = barrel
	return m
end

local function buildLanternStand(parent: any): any
	local m = createModel(parent, "LanternStand")
	local post = createPart(
		m,
		"Post",
		roblox.Vector3.new(0.8, 6.0, 0.8),
		roblox.CFrame.new(0, 3.0, 0),
		roblox.Color3.fromRGB(60, 50, 45),
		roblox.Enum.Material.Wood
	)
	m.PrimaryPart = post

	local lanternBox = createPart(
		m,
		"LanternBox",
		roblox.Vector3.new(1.8, 1.8, 1.8),
		roblox.CFrame.new(0, 5.2, 0),
		roblox.Color3.fromRGB(240, 230, 200),
		roblox.Enum.Material.Neon
	)
	createPart(
		m,
		"Roof",
		roblox.Vector3.new(2.6, 0.6, 2.6),
		roblox.CFrame.new(0, 6.3, 0),
		roblox.Color3.fromRGB(180, 40, 40),
		roblox.Enum.Material.SmoothPlastic
	)

	local light = roblox.Instance.new("PointLight")
	light.Name = "LanternLight"
	light.Range = 16
	light.Color = roblox.Color3.fromRGB(255, 200, 140)
	light.Brightness = 2.0
	light.Parent = lanternBox
	return m
end

local function buildPetalCluster(parent: any): any
	local m = createModel(parent, "PetalCluster")
	local petal = createPart(
		m,
		"Petals",
		roblox.Vector3.new(3.5, 0.3, 3.5),
		roblox.CFrame.new(0, 0.15, 0),
		roblox.Color3.fromRGB(255, 182, 193),
		roblox.Enum.Material.SmoothPlastic
	)
	m.PrimaryPart = petal
	return m
end

local function buildKelpCluster(parent: any): any
	local m = createModel(parent, "KelpCluster")
	local base = createPart(
		m,
		"Kelp_Base",
		roblox.Vector3.new(2.5, 6.0, 2.5),
		roblox.CFrame.new(0, 3.0, 0),
		roblox.Color3.fromRGB(30, 95, 75),
		roblox.Enum.Material.Grass
	)
	m.PrimaryPart = base
	createPart(
		m,
		"Kelp_Top",
		roblox.Vector3.new(3.5, 4.0, 3.5),
		roblox.CFrame.new(0, 7.0, 0),
		roblox.Color3.fromRGB(45, 125, 95),
		roblox.Enum.Material.Grass
	)
	return m
end

local function buildShellCluster(parent: any): any
	local m = createModel(parent, "ShellCluster")
	local shell = createPart(
		m,
		"Shells",
		roblox.Vector3.new(3.0, 0.4, 3.0),
		roblox.CFrame.new(0, 0.2, 0),
		roblox.Color3.fromRGB(245, 235, 215),
		roblox.Enum.Material.Sandstone
	)
	m.PrimaryPart = shell
	return m
end

local function buildCampfire(parent: any): any
	local m = createModel(parent, "Campfire")
	local pit = createPart(
		m,
		"FirePit",
		roblox.Vector3.new(4.0, 0.6, 4.0),
		roblox.CFrame.new(0, 0.3, 0),
		hex("#4A4540"),
		roblox.Enum.Material.Slate
	)
	m.PrimaryPart = pit
	local fire = createPart(
		m,
		"Coals",
		roblox.Vector3.new(2.0, 0.8, 2.0),
		roblox.CFrame.new(0, 0.6, 0),
		roblox.Color3.fromRGB(255, 100, 30),
		roblox.Enum.Material.Neon
	)
	local light = roblox.Instance.new("PointLight")
	light.Name = "FireGlow"
	light.Range = 20
	light.Color = roblox.Color3.fromRGB(255, 140, 40)
	light.Brightness = 2.5
	light.Parent = fire
	return m
end

local function buildDriftwoodA(parent: any): any
	local m = createModel(parent, "Driftwood_A")
	local log = createPart(
		m,
		"Log",
		roblox.Vector3.new(1.8, 1.4, 7.0),
		roblox.CFrame.new(0, 0.7, 0),
		hex("#857A6B"),
		roblox.Enum.Material.Wood
	)
	m.PrimaryPart = log
	return m
end

local function buildCactusSaguaro(parent: any): any
	local m = createModel(parent, "Cactus_Saguaro")
	local trunk = createPart(
		m,
		"Trunk",
		roblox.Vector3.new(2.5, 18, 2.5),
		roblox.CFrame.new(0, 9, 0),
		roblox.Color3.fromRGB(60, 115, 65),
		roblox.Enum.Material.SmoothPlastic
	)
	m.PrimaryPart = trunk
	createPart(
		m,
		"Arm_Left",
		roblox.Vector3.new(4.5, 1.8, 1.8),
		roblox.CFrame.new(-2.2, 11, 0),
		roblox.Color3.fromRGB(60, 115, 65),
		roblox.Enum.Material.SmoothPlastic
	)
	createPart(
		m,
		"Branch_Left",
		roblox.Vector3.new(1.8, 6.0, 1.8),
		roblox.CFrame.new(-3.6, 14, 0),
		roblox.Color3.fromRGB(60, 115, 65),
		roblox.Enum.Material.SmoothPlastic
	)
	createPart(
		m,
		"Arm_Right",
		roblox.Vector3.new(4.5, 1.8, 1.8),
		roblox.CFrame.new(2.2, 9, 0),
		roblox.Color3.fromRGB(60, 115, 65),
		roblox.Enum.Material.SmoothPlastic
	)
	createPart(
		m,
		"Branch_Right",
		roblox.Vector3.new(1.8, 5.0, 1.8),
		roblox.CFrame.new(3.6, 11.5, 0),
		roblox.Color3.fromRGB(60, 115, 65),
		roblox.Enum.Material.SmoothPlastic
	)
	return m
end

local function buildRibCageA(parent: any): any
	local m = createModel(parent, "RibCage_A")
	local spine = createPart(
		m,
		"Spine",
		roblox.Vector3.new(2.0, 1.5, 10.0),
		roblox.CFrame.new(0, 1.0, 0),
		hex("#D9D2C5"),
		roblox.Enum.Material.Sandstone
	)
	m.PrimaryPart = spine
	for r = -3, 3, 2 do
		createPart(
			m,
			"Rib_" .. r,
			roblox.Vector3.new(6.0, 4.0, 0.8),
			roblox.CFrame.new(0, 2.5, r),
			hex("#C7C0B2"),
			roblox.Enum.Material.Sandstone
		)
	end
	return m
end

local function buildPebbleCluster(parent: any): any
	local m = createModel(parent, "PebbleCluster")
	local pebble = createPart(
		m,
		"Pebbles",
		roblox.Vector3.new(3.2, 0.5, 3.2),
		roblox.CFrame.new(0, 0.25, 0),
		hex("#6E6B65"),
		roblox.Enum.Material.Slate
	)
	m.PrimaryPart = pebble
	return m
end

local function buildJungleTreeLarge(parent: any): any
	local m = createModel(parent, "JungleTree_Large")
	local trunk = createPart(
		m,
		"Trunk",
		roblox.Vector3.new(5, 38, 5),
		roblox.CFrame.new(0, 19, 0),
		hex("#4A3B2C"),
		roblox.Enum.Material.Wood
	)
	m.PrimaryPart = trunk
	createPart(
		m,
		"Canopy_Bottom",
		roblox.Vector3.new(26, 8, 26),
		roblox.CFrame.new(0, 36, 0),
		roblox.Color3.fromRGB(40, 110, 45),
		roblox.Enum.Material.LeafyGrass
	)
	createPart(
		m,
		"Canopy_Top",
		roblox.Vector3.new(18, 10, 18),
		roblox.CFrame.new(0, 42, 0),
		roblox.Color3.fromRGB(55, 130, 55),
		roblox.Enum.Material.LeafyGrass
	)
	return m
end

local function buildJungleTreeMedium(parent: any): any
	local m = createModel(parent, "JungleTree_Medium")
	local trunk = createPart(
		m,
		"Trunk",
		roblox.Vector3.new(3, 24, 3),
		roblox.CFrame.new(0, 12, 0),
		hex("#554332"),
		roblox.Enum.Material.Wood
	)
	m.PrimaryPart = trunk
	createPart(
		m,
		"Canopy",
		roblox.Vector3.new(16, 8, 16),
		roblox.CFrame.new(0, 22, 0),
		roblox.Color3.fromRGB(45, 120, 50),
		roblox.Enum.Material.LeafyGrass
	)
	return m
end

local function buildFernCluster(parent: any): any
	local m = createModel(parent, "FernCluster")
	local fern = createPart(
		m,
		"Ferns",
		roblox.Vector3.new(4.5, 1.8, 4.5),
		roblox.CFrame.new(0, 0.9, 0),
		roblox.Color3.fromRGB(50, 140, 60),
		roblox.Enum.Material.Grass
	)
	m.PrimaryPart = fern
	return m
end

local function buildVinePillarA(parent: any): any
	local m = createModel(parent, "VinePillar_A")
	local pillar = createPart(
		m,
		"Pillar",
		roblox.Vector3.new(3.5, 16, 3.5),
		roblox.CFrame.new(0, 8, 0),
		hex("#6E756B"),
		roblox.Enum.Material.Cobblestone
	)
	m.PrimaryPart = pillar
	createPart(
		m,
		"Vines",
		roblox.Vector3.new(4.0, 12, 4.0),
		roblox.CFrame.new(0, 7, 0),
		roblox.Color3.fromRGB(45, 115, 50),
		roblox.Enum.Material.Grass
	)
	return m
end

local function buildCannonballPile(parent: any): any
	local m = createModel(parent, "CannonballPile")
	local base = createPart(
		m,
		"Base",
		roblox.Vector3.new(3.2, 1.2, 3.2),
		roblox.CFrame.new(0, 0.6, 0),
		hex("#202022"),
		roblox.Enum.Material.Metal
	)
	m.PrimaryPart = base
	createPart(
		m,
		"TopBall",
		roblox.Vector3.new(1.6, 1.6, 1.6),
		roblox.CFrame.new(0, 1.8, 0),
		hex("#2B2B2E"),
		roblox.Enum.Material.Metal
	)
	return m
end

local function buildBurntTreeA(parent: any): any
	local m = createModel(parent, "BurntTree_A")
	local trunk = createPart(
		m,
		"Trunk",
		roblox.Vector3.new(3.5, 26, 3.5),
		roblox.CFrame.new(0, 13, 0),
		hex("#1C1A18"),
		roblox.Enum.Material.Basalt
	)
	m.PrimaryPart = trunk
	createPart(
		m,
		"CharredBranch1",
		roblox.Vector3.new(5.0, 1.4, 1.4),
		roblox.CFrame.new(2.5, 18, 0) * roblox.CFrame.Angles(0, 0, math.rad(25)),
		hex("#181715"),
		roblox.Enum.Material.Basalt
	)
	createPart(
		m,
		"CharredBranch2",
		roblox.Vector3.new(4.5, 1.2, 1.2),
		roblox.CFrame.new(-2.2, 21, 0) * roblox.CFrame.Angles(0, 0, math.rad(-30)),
		hex("#151412"),
		roblox.Enum.Material.Basalt
	)
	return m
end

local function buildEmberCluster(parent: any): any
	local m = createModel(parent, "EmberCluster")
	local mound = createPart(
		m,
		"Mound",
		roblox.Vector3.new(3.5, 0.6, 3.5),
		roblox.CFrame.new(0, 0.3, 0),
		hex("#24201D"),
		roblox.Enum.Material.Ground
	)
	m.PrimaryPart = mound
	local ember = createPart(
		m,
		"Embers",
		roblox.Vector3.new(2.0, 0.4, 2.0),
		roblox.CFrame.new(0, 0.45, 0),
		roblox.Color3.fromRGB(255, 80, 20),
		roblox.Enum.Material.Neon
	)
	local light = roblox.Instance.new("PointLight")
	light.Name = "EmberGlow"
	light.Range = 12
	light.Color = roblox.Color3.fromRGB(255, 90, 25)
	light.Brightness = 2.0
	light.Parent = ember
	return m
end

--------------------------------------------------------------------------------
-- Biome Population
--------------------------------------------------------------------------------

-- 1. CherryBlossom
local cherryFolder = roblox.Instance.new("Folder")
cherryFolder.Name = "CherryBlossom"
cherryFolder.Parent = assetsRoot
buildBlossomTreeLarge(cherryFolder)
buildBlossomTreeMedium(cherryFolder)
buildRockSpireA(
	cherryFolder,
	roblox.Color3.fromRGB(195, 145, 160),
	roblox.Color3.fromRGB(224, 170, 185)
)
buildDockBollard(cherryFolder)
buildMarketCrateA(cherryFolder)
buildMarketBarrelA(cherryFolder)
buildLanternStand(cherryFolder)
buildPetalCluster(cherryFolder)

-- 2. HarborBay
local harborFolder = roblox.Instance.new("Folder")
harborFolder.Name = "HarborBay"
harborFolder.Parent = assetsRoot
buildPalmTreeMedium(harborFolder)
buildMarketCrateA(harborFolder)
buildMarketBarrelA(harborFolder)
buildLanternStand(harborFolder)
buildRockSpireA(harborFolder)
buildPetalCluster(harborFolder)

-- 3. WhisperingCove
local coveFolder = roblox.Instance.new("Folder")
coveFolder.Name = "WhisperingCove"
coveFolder.Parent = assetsRoot
buildRockSpireLarge(coveFolder)
buildRockSpireA(
	coveFolder,
	roblox.Color3.fromRGB(99, 95, 98),
	roblox.Color3.fromRGB(18, 238, 212)
)
buildKelpCluster(coveFolder)
buildLanternStand(coveFolder)
buildMarketCrateA(coveFolder)
buildMarketBarrelA(coveFolder)
buildShellCluster(coveFolder)

-- 4. SmugglersAtoll
local atollFolder = roblox.Instance.new("Folder")
atollFolder.Name = "SmugglersAtoll"
atollFolder.Parent = assetsRoot
buildPalmTreeMedium(atollFolder)
buildCargoCrateA(atollFolder)
buildMarketBarrelA(atollFolder)
buildCampfire(atollFolder)
buildDriftwoodA(atollFolder)
buildShellCluster(atollFolder)

-- 5. DesertShoals
local desertFolder = roblox.Instance.new("Folder")
desertFolder.Name = "DesertShoals"
desertFolder.Parent = assetsRoot
buildCactusSaguaro(desertFolder)
buildRockSpireA(
	desertFolder,
	roblox.Color3.fromRGB(135, 120, 95),
	roblox.Color3.fromRGB(160, 145, 120)
)
buildRibCageA(desertFolder)
buildMarketCrateA(desertFolder)
buildDriftwoodA(desertFolder)
buildPebbleCluster(desertFolder)

-- 6. JungleRuins
local jungleFolder = roblox.Instance.new("Folder")
jungleFolder.Name = "JungleRuins"
jungleFolder.Parent = assetsRoot
buildJungleTreeLarge(jungleFolder)
buildJungleTreeMedium(jungleFolder)
buildFernCluster(jungleFolder)
buildVinePillarA(jungleFolder)
buildMarketCrateA(jungleFolder)
buildRockSpireA(
	jungleFolder,
	roblox.Color3.fromRGB(120, 125, 122),
	roblox.Color3.fromRGB(140, 145, 140)
)

-- 7. PirateFort
local fortFolder = roblox.Instance.new("Folder")
fortFolder.Name = "PirateFort"
fortFolder.Parent = assetsRoot
buildRockSpireA(
	fortFolder,
	roblox.Color3.fromRGB(55, 53, 56),
	roblox.Color3.fromRGB(72, 70, 74)
)
buildMarketBarrelA(fortFolder)
buildMarketCrateA(fortFolder)
buildCannonballPile(fortFolder)
buildDriftwoodA(fortFolder)
buildPebbleCluster(fortFolder)

-- 8. BurntIsland
local burntFolder = roblox.Instance.new("Folder")
burntFolder.Name = "BurntIsland"
burntFolder.Parent = assetsRoot
buildBurntTreeA(burntFolder)
buildRockSpireA(
	burntFolder,
	roblox.Color3.fromRGB(35, 33, 30),
	roblox.Color3.fromRGB(50, 48, 45)
)
buildEmberCluster(burntFolder)
buildMarketCrateA(burntFolder)
buildRibCageA(burntFolder)
buildPebbleCluster(burntFolder)

--------------------------------------------------------------------------------
-- Binary Serialization
--------------------------------------------------------------------------------

local binary = roblox.serializeModel({ assetsRoot })
fs.writeFile("assets/Assets.rbxm", binary)
print("Curated 8-biome Assets.rbxm generated successfully! Size:", #binary, "bytes")
