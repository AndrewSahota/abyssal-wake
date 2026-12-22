--!strict
-- HarborIsland.luau
-- Procedural Island Builder for Main Harbor Bay (ID: 0, Coordinates: -400, 800 — ANCHOR).
-- Implements ground-up voxel terrain and instanced CC0 mesh props per WP-09
-- and SPEC-ARCHIPELAGO-CREATIVE-BIBLE.md §3 (Island 7), mirroring the canonical
-- pilot architecture established in CherryIsland.luau (SPEC-CHERRY-LAGOON-REFRESH).
-- Legacy CSG terrace assembly retired; dig site coordinates are owned by
-- IslandService and are never shifted here.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local IslandService = script.Parent.Parent
local Kits = (IslandService :: any).Kits
local Palettes = require(Kits.Palettes)
local DockKit = require(Kits.DockKit)
local FoliageKit = require(Kits.FoliageKit)
local LandmarkKit = require(Kits.LandmarkKit)
local MapKit = require(ReplicatedStorage.Shared.MapKit)

local HarborIsland = {}

HarborIsland.NAME = "HarborBay"
HarborIsland.COORDINATES = Vector3.new(-400, 2, 800)
HarborIsland.FOOTPRINT = Vector2.new(1560, 1385)
HarborIsland.ELEVATION_RANGE = Vector2.new(2, 56)
HarborIsland.BIOME = "HarborBay"
HarborIsland.BIOME_ID = "HarborBay"
HarborIsland.ISLAND_ID = "HarborIsland"
HarborIsland.VOXEL_BOUNDS = { x0 = -1180, z0 = 108, x1 = 380, z1 = 1492, y0 = -16, y1 = 44 }

local PALETTE = Palettes.HarborBay
local PIER_ANCHOR = CFrame.new(-320, 2, 1555)
local LIGHTHOUSE_CENTER = Vector3.new(-400, 26, 480)
local LIGHTHOUSE_CEILING_Y = 56
local VOXEL_CELL = 4
local VOXEL_CHUNK = 32

function HarborIsland.bounds()
	return {
		center = HarborIsland.COORDINATES,
		size = Vector3.new(
			HarborIsland.FOOTPRINT.X,
			HarborIsland.ELEVATION_RANGE.Y - HarborIsland.ELEVATION_RANGE.X,
			HarborIsland.FOOTPRINT.Y
		),
		elevationMin = HarborIsland.ELEVATION_RANGE.X,
		elevationMax = HarborIsland.ELEVATION_RANGE.Y,
	}
end

-- Closed-form Signed Distance Field elevation function H(x, z)
local function computeElevation(x: number, z: number): number
	-- 1. Normalized Radial Ellipse centered at (-400, 800), footprint (1560, 1385)
	local dxNorm = (x - -400) / 780.0
	local dzNorm = (z - 800) / 692.5
	local rNorm = math.sqrt(dxNorm * dxNorm + dzNorm * dzNorm)

	-- 2. Baseline Landmass Function (H_base)
	local hBase: number
	if rNorm >= 1.0 then
		hBase = -16.0
	else
		hBase = 2.0 + 20.0 * math.clamp(1.0 - rNorm, 0.0, 1.0)
	end

	-- 3. Promontory Lighthouse Bluff (H_lighthouse) centered at (-400, 480)
	local dxLighthouse = x - -400
	local dzLighthouse = z - 480
	local distSqLighthouse = dxLighthouse * dxLighthouse + dzLighthouse * dzLighthouse
	local hLighthouse = 28.0 * math.exp(-distSqLighthouse / (2 * 130 * 130))

	-- 4. Sheltered Harbor Amphitheater Bowl (H_bowl) centered at (-350, 1300)
	local dxBowl = x - -350
	local dzBowl = z - 1300
	local distSqBowl = dxBowl * dxBowl + dzBowl * dzBowl
	local hBowl = -16.0 * math.exp(-distSqBowl / (2 * 160 * 160))

	-- 5. Stepped Town Terraces (H_townTier) centered at (-300, 950)
	local dxTown = x - -300
	local dzTown = z - 950
	local distSqTown = dxTown * dxTown + dzTown * dzTown
	local hTownTier = 10.0 * math.exp(-distSqTown / (2 * 140 * 140))

	local h = hBase + hLighthouse + hBowl + hTownTier

	-- 6. Dredged Harbor Pocket & Mooring Basins (X in [-450, -200], Z in [1480, 1660])
	-- Guarantees deep navigable water for boat spawns/arrivals.
	if x >= -450 and x <= -200 and z >= 1480 and z <= 1660 then
		if h > -16.0 then
			h = -16.0
		end
	end

	return h
end

-- Analytical Surface Normal evaluation via central difference gradient
local function computeNormal(x: number, z: number): Vector3
	local delta = 2.0
	local hx1 = computeElevation(x + delta, z)
	local hx0 = computeElevation(x - delta, z)
	local hz1 = computeElevation(x, z + delta)
	local hz0 = computeElevation(x, z - delta)
	local dhdx = (hx1 - hx0) / (2 * delta)
	local dhdz = (hz1 - hz0) / (2 * delta)
	local n = Vector3.new(-dhdx, 1, -dhdz)
	return if n.Magnitude > 1e-4 then n.Unit else Vector3.yAxis
end

local function clamp01(v: number): number
	return math.clamp(v, 0, 1)
end

-- Slope and Altitude Material Selector (Harbor Bay biome palette:
-- beach Sand, town Grass, Sandstone bluffs and Cobblestone cliff faces)
local function getMaterial(y: number, slopeDeg: number): Enum.Material
	if y <= 2.5 then
		return Enum.Material.Sand
	elseif slopeDeg >= 50 then
		return Enum.Material.Cobblestone
	elseif y >= 14 then
		return Enum.Material.Sandstone
	else
		return Enum.Material.Grass
	end
end

-- Voxel Terrain Carving Routine
local function generateVoxelTerrain()
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if not terrain or not (terrain :: any).WriteVoxelChannels then
		return
	end

	-- Material Color Palette Tinting (WP-09 biome palette pin)
	pcall(function()
		local t = terrain :: any
		t:SetMaterialColor(Enum.Material.Grass, Color3.fromHex("#5B9A4C"))
		t:SetMaterialColor(Enum.Material.Sandstone, Color3.fromHex("#F0D5A0"))
		t:SetMaterialColor(Enum.Material.Cobblestone, Color3.fromHex("#A5A096"))
		t:SetMaterialColor(Enum.Material.Sand, Color3.fromHex("#E6D7B4"))
	end)

	local vb = HarborIsland.VOXEL_BOUNDS
	local x0, z0, x1, z1, y0, y1 = vb.x0, vb.z0, vb.x1, vb.z1, vb.y0, vb.y1

	local nx = (x1 - x0) / VOXEL_CELL
	local nz = (z1 - z0) / VOXEL_CELL
	local ny = (y1 - y0) / VOXEL_CELL

	local t0 = os.clock()

	for c0 = 1, nx, VOXEL_CHUNK do
		local c1 = math.min(nx, c0 + VOXEL_CHUNK - 1)
		local mats, solid, liquid = {}, {}, {}

		for i = c0, c1 do
			local mi, si, li = table.create(ny), table.create(ny), table.create(ny)
			for j = 1, ny do
				mi[j], si[j], li[j] = table.create(nz), table.create(nz), table.create(nz)
			end

			for k = 1, nz do
				local x = x0 + (i - 0.5) * VOXEL_CELL
				local z = z0 + (k - 0.5) * VOXEL_CELL
				local h = computeElevation(x, z)
				local norm = computeNormal(x, z)
				local slopeDeg = math.deg(math.acos(math.clamp(norm.Y, -1, 1)))
				local mat = getMaterial(h, slopeDeg)

				for j = 1, ny do
					local cellBottom = y0 + (j - 1) * VOXEL_CELL
					local occ = clamp01((h - cellBottom) / VOXEL_CELL)
					local wet = if cellBottom < 0 then clamp01(clamp01((0 - cellBottom) / VOXEL_CELL) - occ) else 0

					mi[j][k] = if occ > 0 then mat else (if wet > 0 then Enum.Material.Water else Enum.Material.Air)
					si[j][k] = occ
					li[j][k] = wet
				end
			end

			table.insert(mats, mi)
			table.insert(solid, si)
			table.insert(liquid, li)
		end

		local region =
			Region3.new(Vector3.new(x0 + (c0 - 1) * VOXEL_CELL, y0, z0), Vector3.new(x0 + c1 * VOXEL_CELL, y1, z1))

		local success, err = pcall(function()
			local t = terrain :: any
			t:WriteVoxelChannels(region, VOXEL_CELL, {
				SolidMaterial = mats,
				SolidOccupancy = solid,
				LiquidOccupancy = liquid,
			})
		end)
		if not success then
			warn(string.format("[HarborIsland] WriteVoxelChannels failed: %s", tostring(err)))
		end

		if os.clock() - t0 > 0.008 then
			task.wait()
			t0 = os.clock()
		end
	end
end

--- Builds and returns the assembled HarborIsland Model at (-400, 2, 800).
function HarborIsland.build(parent: Instance?): Model
	local model = Instance.new("Model")
	model.Name = "HarborIsland"
	model:SetAttribute("IslandId", "HarborBay")
	model:SetAttribute("BiomeId", "HarborBay")
	model:SetAttribute("IslandName", "HarborBay")

	local terrainFolder = Instance.new("Folder")
	terrainFolder.Name = "Terrain"
	terrainFolder.Parent = model

	local structuresFolder = Instance.new("Folder")
	structuresFolder.Name = "Structures"
	structuresFolder.Parent = model

	local foliageFolder = Instance.new("Folder")
	foliageFolder.Name = "Foliage"
	foliageFolder.Parent = model

	local landmarksFolder = Instance.new("Folder")
	landmarksFolder.Name = "Landmarks"
	landmarksFolder.Parent = model

	local decorationsFolder = Instance.new("Folder")
	decorationsFolder.Name = "Decorations"
	decorationsFolder.Parent = model

	----------------------------------------------------------------------------
	-- 1. Bounds Envelope Model & Boundary Pins (Lune Test Harness Geometric Center Invariant)
	----------------------------------------------------------------------------
	local boundsEnvelope = Instance.new("Model")
	boundsEnvelope.Name = "BoundsEnvelope"
	boundsEnvelope.Parent = terrainFolder

	local function makeBoundaryMarker(name: string, cf: CFrame): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Anchored = true
		p.Transparency = 1
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = false
		p.CastShadow = false
		p.Size = Vector3.new(1, 1, 1)
		p.CFrame = cf
		p.Parent = boundsEnvelope
		return p
	end

	makeBoundaryMarker("Bound_North", CFrame.new(-400, 2, 1493))
	makeBoundaryMarker("Bound_South", CFrame.new(-400, 2, 107))
	makeBoundaryMarker("Bound_West", CFrame.new(-1181, 2, 800))
	makeBoundaryMarker("Bound_East", CFrame.new(381, 2, 800))
	makeBoundaryMarker("Bound_Summit", CFrame.new(-400, 56, 480))

	local centerAnchor = Instance.new("Part")
	centerAnchor.Name = "CenterAnchor"
	centerAnchor.Anchored = true
	centerAnchor.Size = Vector3.new(4, 1, 4)
	centerAnchor.CFrame = CFrame.new(-400, 2, 800)
	centerAnchor.Transparency = 1
	centerAnchor.CanCollide = false
	centerAnchor.CanTouch = false
	centerAnchor.CanQuery = false
	centerAnchor.CastShadow = false
	centerAnchor.Parent = terrainFolder
	model.PrimaryPart = centerAnchor

	----------------------------------------------------------------------------
	-- 2. Voxel Terrain Generation (Studio / Server execution)
	----------------------------------------------------------------------------
	if task and task.spawn then
		task.spawn(generateVoxelTerrain)
	end

	----------------------------------------------------------------------------
	-- 3. Harbor Arrival Square Plinth & Northern Multi-Berth Pier
	----------------------------------------------------------------------------
	-- Paved commercial market plinth at the pier foot; Y = 2 ground contact.
	local plinth = Instance.new("Part")
	plinth.Name = "ArrivalSquarePlinth"
	plinth.Anchored = true
	plinth.CanCollide = true
	plinth.CanTouch = true
	plinth.CanQuery = true
	plinth.CastShadow = true
	plinth.Size = Vector3.new(120, 2, 80)
	plinth.CFrame = CFrame.new(-340, 1, 1460)
	plinth.Color = PALETTE.PathRockTrim
	plinth.Material = Enum.Material.Cobblestone
	plinth.Parent = structuresFolder

	-- Harbor market visual dressing: contrasting sandstone boardwalk strip,
	-- corner lantern posts, and striped timber awnings over the commercial row
	-- (all strictly decorative: CanCollide=false so tags/prompts/walks stay clear).
	local function addDecorPart(name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = cf
		p.Color = color
		p.Material = material
		p.Anchored = true
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = false
		p.CastShadow = false
		p.Parent = decorationsFolder
		return p
	end

	-- Contrasting central pier-to-market runner path
	addDecorPart(
		"MarketRunnerPath",
		Vector3.new(18, 0.12, 82),
		CFrame.new(-320, 2.04, 1460),
		Color3.fromRGB(224, 196, 146),
		Enum.Material.Sandstone
	)
	-- Raised timber curb framing the north/south edges of the arrival square
	addDecorPart(
		"SquareCurbWest",
		Vector3.new(2, 0.6, 80),
		CFrame.new(-400, 2.2, 1460),
		PALETTE.StructuresWood,
		Enum.Material.WoodPlanks
	)
	addDecorPart(
		"SquareCurbEast",
		Vector3.new(2, 0.6, 80),
		CFrame.new(-240, 2.2, 1460),
		PALETTE.StructuresWood,
		Enum.Material.WoodPlanks
	)

	-- Striped market awnings behind the commercial stands (Z = 1460)
	local awningColors = {
		Color3.fromRGB(198, 68, 56), -- coral red
		Color3.fromRGB(246, 238, 218), -- warm canvas
		Color3.fromRGB(28, 118, 152), -- sea teal
		Color3.fromRGB(238, 178, 58), -- gold
	}
	for i, standX in { -350, -330, -300, -270, -255 } do
		local c = awningColors[((i - 1) % #awningColors) + 1]
		addDecorPart(
			"StallAwning_" .. tostring(i),
			Vector3.new(10, 0.4, 7),
			CFrame.new(standX, 9.2, 1460) * CFrame.Angles(math.rad(14), 0, 0),
			c,
			Enum.Material.Fabric
		)
		addDecorPart(
			"StallPostL_" .. tostring(i),
			Vector3.new(0.45, 7.6, 0.45),
			CFrame.new(standX - 4.4, 5.6, 1457.2),
			PALETTE.StructuresWood,
			Enum.Material.Wood
		)
		addDecorPart(
			"StallPostR_" .. tostring(i),
			Vector3.new(0.45, 7.6, 0.45),
			CFrame.new(standX + 4.4, 5.6, 1457.2),
			PALETTE.StructuresWood,
			Enum.Material.Wood
		)
	end

	-- Warm corner lantern posts framing the pier approach
	for idx, pos in
		{
			Vector3.new(-334, 2, 1495),
			Vector3.new(-306, 2, 1495),
			Vector3.new(-388, 2, 1488),
			Vector3.new(-252, 2, 1488),
		}
	do
		local lantern = DockKit.createLanternPost(CFrame.new(pos), PALETTE)
		lantern.Name = "SquareLantern_" .. tostring(idx)
		lantern.Parent = decorationsFolder
	end

	-- Multi-berth pier over the dredged harbor pocket: deck spans the mooring
	-- basins; alongside berths face the open water channel of the approach.
	local pier = DockKit.createPier(PIER_ANCHOR, {
		variant = "MultiLevel",
		length = 110,
		width = 16,
		height = 4,
		berthCount = 3,
		berthSpacing = 20,
		lanternCount = 3,
		bollardCount = 4,
		palette = PALETTE,
	})
	pier.Parent = structuresFolder

	----------------------------------------------------------------------------
	-- 4. Hero Landmark & Lighthouse Beam
	----------------------------------------------------------------------------
	-- Base plateaus at the promontory bluff Y 26; the derived height lifts the
	-- rotating golden beam apex to the island's Y: 56 elevation ceiling.
	local lighthouse = LandmarkKit.createLighthouse(
		CFrame.new(LIGHTHOUSE_CENTER),
		PALETTE,
		{ height = LIGHTHOUSE_CEILING_Y - LIGHTHOUSE_CENTER.Y }
	)
	lighthouse.Parent = landmarksFolder

	----------------------------------------------------------------------------
	-- 5. Poisson Scatter & Instanced Mesh Props
	----------------------------------------------------------------------------
	local assetFolder = ReplicatedStorage:FindFirstChild("Assets")
	local harborAssets = if assetFolder then assetFolder:FindFirstChild("HarborBay") else nil

	local exclusionZones: { MapKit.Zone } = {
		{ center = Vector2.new(-320, 1555), radius = 50 }, -- Pier berths
		{ min = Vector2.new(-450, 1300), max = Vector2.new(-230, 1500) }, -- Arrival square & market
		{ center = Vector2.new(-400, 480), radius = 60 }, -- Lighthouse promontory summit
		{ center = Vector2.new(-350, 1300), radius = 90 }, -- Amphitheater bowl
	}

	-- Canonical dig site spots (IslandService-owned coordinates)
	for _, spot in
		{
			Vector2.new(-380, 1330),
			Vector2.new(-300, 1350),
			Vector2.new(-420, 1400),
			Vector2.new(-340, 1440),
			Vector2.new(-260, 1420),
		}
	do
		table.insert(exclusionZones, { center = spot, radius = 12 })
	end

	local rawPoints = MapKit.Scatter.poisson(Vector2.new(-1160, 130), Vector2.new(360, 1470), 45, 400800)
	local scatterPoints: { FoliageKit.ScatterPoint } = {}

	for _, pt2 in rawPoints do
		if not MapKit.Scatter.excluded(pt2, exclusionZones, 0) then
			local y = computeElevation(pt2.X, pt2.Y)
			if y >= 2.0 then
				local norm = computeNormal(pt2.X, pt2.Y)
				if norm.Y >= 0.707 then -- Slope <= 45 degrees
					table.insert(scatterPoints, {
						position = Vector3.new(pt2.X, y, pt2.Y),
						normal = norm,
					})
				end
			end
		end
		if #scatterPoints >= 75 then
			break
		end
	end

	if harborAssets and #scatterPoints > 0 then
		local prototypes: { FoliageKit.PrototypeDef } = {
			{ name = "PalmTree_Medium", weight = 20, minScale = 0.85, maxScale = 1.2 },
			{ name = "MarketCrate_A", weight = 15, minScale = 0.9, maxScale = 1.2 },
			{ name = "MarketBarrel_A", weight = 15, minScale = 0.9, maxScale = 1.2 },
			{ name = "LanternStand", weight = 15, minScale = 0.9, maxScale = 1.1 },
			{ name = "RockSpire_A", weight = 15, minScale = 0.8, maxScale = 1.2 },
			{ name = "PetalCluster", weight = 20, minScale = 0.8, maxScale = 1.4 },
		}

		FoliageKit.scatterInstancedMeshes({
			AssetFolder = harborAssets,
			Prototypes = prototypes,
			Points = scatterPoints,
			Parent = decorationsFolder,
			Seed = 400800,
		})
	else
		-- Graceful procedural fallback dressing while the HarborBay asset
		-- prototypes are not yet bundled in ReplicatedStorage.Assets.
		local fallbackClusters = {
			{
				variant = "Palm" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-900, computeElevation(-900, 1200), 1200),
				options = { Seed = 81, Count = 4, SurfaceNormal = computeNormal(-900, 1200) },
			},
			{
				variant = "Palm" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-750, computeElevation(-750, 400), 400),
				options = { Seed = 82, Count = 3, SurfaceNormal = computeNormal(-750, 400) },
			},
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-100, computeElevation(-100, 700), 700),
				options = { Seed = 83, Count = 4, SurfaceNormal = computeNormal(-100, 700) },
			},
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-600, computeElevation(-600, 1000), 1000),
				options = { Seed = 84, Count = 3, SurfaceNormal = computeNormal(-600, 1000) },
			},
		}

		for _, cluster in fallbackClusters do
			local dressed = FoliageKit.createFoliageCluster(cluster.variant, cluster.cf, PALETTE, cluster.options)
			dressed.Parent = foliageFolder
		end

		local palmPositions = {
			Vector2.new(-1000, 900),
			Vector2.new(-250, 500),
			Vector2.new(150, 1100),
			Vector2.new(-100, 300),
		}
		for index, pos in palmPositions do
			local palm = FoliageKit.createPalmTree(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y), pos.Y) * CFrame.Angles(0, 0.5 * index, 0),
				PALETTE,
				{ Seed = 140 + index }
			)
			palm.Parent = foliageFolder
		end

		local bushPositions = {
			Vector2.new(-850, 600),
			Vector2.new(-500, 300),
			Vector2.new(0, 900),
			Vector2.new(-700, 1250),
		}
		for index, pos in bushPositions do
			local bush = FoliageKit.createBush(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y) + 0.1, pos.Y),
				PALETTE,
				{ Seed = 260 + index }
			)
			bush.Parent = foliageFolder
		end
	end

	----------------------------------------------------------------------------
	-- Post-Assembly Guarantee: Ensure all parts are Anchored
	----------------------------------------------------------------------------
	for _, desc in model:GetDescendants() do
		if desc:IsA("BasePart") then
			desc.Anchored = true
		end
	end

	if parent then
		model.Parent = parent
	end

	return model
end

return HarborIsland
