--!strict
-- JungleIsland.luau
-- Procedural Island Builder for Jungle Ruins (Island ID: 6, Coordinates: -3860, -2660).
-- Implements ground-up voxel terrain and instanced CC0 mesh props per WP-06
-- and SPEC-ARCHIPELAGO-CREATIVE-BIBLE.md §3 (Island 4), mirroring the canonical
-- pilot architecture established in CherryIsland.luau (SPEC-CHERRY-LAGOON-REFRESH).
-- Legacy CSG terrace assembly retired; vendor stand, quest board, and dig site
-- coordinates are owned by IslandService and are never shifted here.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local IslandService = script.Parent.Parent
local Kits = (IslandService :: any).Kits
local Palettes = require(Kits.Palettes)
local DockKit = require(Kits.DockKit)
local FoliageKit = require(Kits.FoliageKit)
local LandmarkKit = require(Kits.LandmarkKit)
local MapKit = require(ReplicatedStorage.Shared.MapKit)

local JungleIsland = {
	NAME = "JungleRuins",
	COORDINATES = Vector3.new(-3860, 2, -2660),
	FOOTPRINT = Vector2.new(1645, 1560),
	ELEVATION_RANGE = Vector2.new(2, 88),
	BIOME_ID = "JungleRuins",
	ISLAND_ID = "JungleIsland",
	VOXEL_BOUNDS = { x0 = -4684, z0 = -3440, x1 = -3036, z1 = -1880, y0 = -16, y1 = 76 },
}

local PALETTE = Palettes.JungleRuins
local PIER_ANCHOR = CFrame.new(-2983, 2, -2560) * CFrame.Angles(0, math.rad(90), 0)
local ZIGGURAT_SUMMIT_CENTER = Vector3.new(-3860, 26, -2660)
local PYRAMID_CEILING_Y = 88
local VOXEL_CELL = 4
local VOXEL_CHUNK = 32

function JungleIsland.bounds()
	return {
		center = JungleIsland.COORDINATES,
		size = Vector3.new(
			JungleIsland.FOOTPRINT.X,
			JungleIsland.ELEVATION_RANGE.Y - JungleIsland.ELEVATION_RANGE.X,
			JungleIsland.FOOTPRINT.Y
		),
		elevationMin = JungleIsland.ELEVATION_RANGE.X,
		elevationMax = JungleIsland.ELEVATION_RANGE.Y,
	}
end

-- Closed-form Signed Distance Field elevation function H(x, z)
local function computeElevation(x: number, z: number): number
	-- 1. Normalized Radial Ellipse centered at (-3860, -2660), footprint (1645, 1560)
	local dxNorm = (x - -3860) / 822.5
	local dzNorm = (z - -2660) / 780.0
	local rNorm = math.sqrt(dxNorm * dxNorm + dzNorm * dzNorm)

	-- 2. Baseline Landmass Function (H_base)
	local hBase: number
	if rNorm >= 1.0 then
		hBase = -16.0
	else
		hBase = 2.0 + 36.0 * math.clamp(1.0 - rNorm, 0.0, 1.0)
	end

	-- 3. Ancient Ziggurat Pyramid Apex (H_ziggurat) centered at (-3860, -2660)
	local dxZiggurat = x - -3860
	local dzZiggurat = z - -2660
	local distSqZiggurat = dxZiggurat * dxZiggurat + dzZiggurat * dzZiggurat
	local hZiggurat = 46.0 * math.exp(-distSqZiggurat / (2 * 180 * 180))

	-- 4. Mountain River Gouge Valley (H_river)
	local riverDist = (z - -2660) + 0.35 * (x - -3860)
	local hRiver = -22.0 * math.exp(-(riverDist * riverDist) / (2 * 45 * 45))

	-- 5. Secondary Eastern Plateau Lookout (H_plateau) centered at (-3400, -2400)
	local dxPlateau = x - -3400
	local dzPlateau = z - -2400
	local distSqPlateau = dxPlateau * dxPlateau + dzPlateau * dzPlateau
	local hPlateau = 18.0 * math.exp(-distSqPlateau / (2 * 110 * 110))

	local h = hBase + hZiggurat + hRiver + hPlateau

	-- 6. Dredged Pier Pocket: outer berths (X in [-3040, -2920], Z in [-2640, -2480])
	-- Guarantees deep navigable water for boat spawns/arrivals.
	if x >= -3040 and x <= -2920 and z >= -2640 and z <= -2480 then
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

-- Slope and Altitude Material Selector (Jungle Ruins biome palette:
-- canopy LeafyGrass, deep Grass, river Mud and weathered Rock faces)
local function getMaterial(y: number, slopeDeg: number): Enum.Material
	if y <= 2 then
		return Enum.Material.Mud
	elseif slopeDeg >= 50 or y >= 40 then
		return Enum.Material.Rock
	elseif y >= 16 then
		return Enum.Material.Grass
	else
		return Enum.Material.LeafyGrass
	end
end

-- Voxel Terrain Carving Routine
local function generateVoxelTerrain()
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if not terrain or not (terrain :: any).WriteVoxelChannels then
		return
	end

	-- Material Color Palette Tinting (WP-06 biome palette pin)
	pcall(function()
		local t = terrain :: any
		t:SetMaterialColor(Enum.Material.Grass, Color3.fromHex("#27462D"))
		t:SetMaterialColor(Enum.Material.LeafyGrass, Color3.fromHex("#305838"))
		t:SetMaterialColor(Enum.Material.Rock, Color3.fromHex("#787D7A"))
		t:SetMaterialColor(Enum.Material.Mud, Color3.fromHex("#4B3A2A"))
	end)

	local vb = JungleIsland.VOXEL_BOUNDS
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
			warn(string.format("[JungleIsland] WriteVoxelChannels failed: %s", tostring(err)))
		end

		if os.clock() - t0 > 0.008 then
			task.wait()
			t0 = os.clock()
		end
	end
end

--- Builds and returns the assembled JungleIsland Model at (-3860, 2, -2660).
function JungleIsland.build(parent: Instance?): Model
	local model = Instance.new("Model")
	model.Name = "JungleIsland"
	model:SetAttribute("IslandId", "JungleRuins")
	model:SetAttribute("BiomeId", "JungleRuins")
	model:SetAttribute("IslandName", "JungleRuins")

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

	makeBoundaryMarker("Bound_North", CFrame.new(-3860, 2, -1879))
	makeBoundaryMarker("Bound_South", CFrame.new(-3860, 2, -3441))
	makeBoundaryMarker("Bound_West", CFrame.new(-4683, 2, -2660))
	makeBoundaryMarker("Bound_East", CFrame.new(-3037, 2, -2660))
	makeBoundaryMarker("Bound_Summit", CFrame.new(-3860, 88, -2660))

	local centerAnchor = Instance.new("Part")
	centerAnchor.Name = "CenterAnchor"
	centerAnchor.Anchored = true
	centerAnchor.Size = Vector3.new(4, 1, 4)
	centerAnchor.CFrame = CFrame.new(-3860, 2, -2660)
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
	-- 3. Arrival Square Plinth & Eastern Multi-Berth Pier
	----------------------------------------------------------------------------
	-- Paved courtyard plinth for Outpost gameplay anchors (Vendor, QuestBoard);
	-- Y = 2 ground contact adjacent to the pier foot.
	local plinth = Instance.new("Part")
	plinth.Name = "ArrivalSquarePlinth"
	plinth.Anchored = true
	plinth.CanCollide = true
	plinth.CanTouch = true
	plinth.CanQuery = true
	plinth.CastShadow = true
	plinth.Size = Vector3.new(50, 2, 45)
	plinth.CFrame = CFrame.new(-3097, 1, -2642)
	plinth.Color = PALETTE.PathRockTrim
	plinth.Material = Enum.Material.Sandstone
	plinth.Parent = structuresFolder

	-- Multi-berth pier over the dredged pocket: deck extends westward from the
	-- eastern shore over deep water; alongside berths face the open water
	-- channel of the dredged approach.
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
	-- 4. Hero Landmark: Ancient Ziggurat Pyramid
	----------------------------------------------------------------------------
	-- Base plateaus at the summit terrace Y 26; the derived height lifts the
	-- summit monolith to the island's Y: 88 elevation ceiling.
	-- NOTE (WP-06 deviation): the packet pins LandmarkKit.createStepPyramid,
	-- which does not exist in the read-only LandmarkKit. createRuinSpire is the
	-- existing stepped-pyramid jungle landmark (4 monumental pyramid terraces +
	-- walkable grand staircase, vertical height scaling = base Y + height), so
	-- the pinned apex contract (26 + 62 = 88) is honored exactly.
	local ziggurat = LandmarkKit.createRuinSpire(
		CFrame.new(ZIGGURAT_SUMMIT_CENTER),
		PALETTE,
		{ height = PYRAMID_CEILING_Y - ZIGGURAT_SUMMIT_CENTER.Y, name = "ZigguratPyramid" }
	)
	ziggurat.Parent = landmarksFolder

	----------------------------------------------------------------------------
	-- 5. Poisson Scatter & Instanced Mesh Props
	----------------------------------------------------------------------------
	local assetFolder = ReplicatedStorage:FindFirstChild("Assets")
	local jungleAssets = if assetFolder then assetFolder:FindFirstChild("JungleRuins") else nil

	-- Mountain River Gouge center line (riverDist = 0 -> z = -2660 - 0.35*(x+3860))
	local riverA = Vector2.new(-4682, -2660 - 0.35 * (-4682 + 3860))
	local riverB = Vector2.new(-3038, -2660 - 0.35 * (-3038 + 3860))

	local exclusionZones: { MapKit.Zone } = {
		{ center = Vector2.new(-2983, -2560), radius = 40 }, -- Pier
		{ min = Vector2.new(-3130, -2672), max = Vector2.new(-3064, -2612) }, -- Arrival square
		{ center = Vector2.new(-3077, -2642), radius = 15 }, -- Vendor stand
		{ center = Vector2.new(-3117, -2642), radius = 15 }, -- Quest board
		{ a = riverA, b = riverB, radius = 90 }, -- River channel center
	}

	-- Canonical dig site spots across the 6 ruin clusters (IslandService-owned)
	for _, spot in
		{
			Vector2.new(-3165, -2520),
			Vector2.new(-3145, -2535),
			Vector2.new(-3170, -2550),
			Vector2.new(-3115, -2520),
			Vector2.new(-3095, -2535),
			Vector2.new(-3125, -2550),
			Vector2.new(-3065, -2520),
			Vector2.new(-3045, -2535),
			Vector2.new(-3075, -2550),
			Vector2.new(-3165, -2590),
			Vector2.new(-3145, -2605),
			Vector2.new(-3170, -2618),
			Vector2.new(-3115, -2590),
			Vector2.new(-3095, -2605),
			Vector2.new(-3125, -2618),
			Vector2.new(-3065, -2590),
			Vector2.new(-3045, -2605),
			Vector2.new(-3075, -2618),
		}
	do
		table.insert(exclusionZones, { center = spot, radius = 12 })
	end

	local rawPoints = MapKit.Scatter.poisson(Vector2.new(-4660, -3420), Vector2.new(-3060, -1900), 45, 38602660)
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

	if jungleAssets and #scatterPoints > 0 then
		local prototypes: { FoliageKit.PrototypeDef } = {
			{ name = "JungleTree_Large", weight = 25, minScale = 0.85, maxScale = 1.25 },
			{ name = "JungleTree_Medium", weight = 20, minScale = 0.85, maxScale = 1.2 },
			{ name = "FernCluster", weight = 20, minScale = 0.8, maxScale = 1.4 },
			{ name = "VinePillar_A", weight = 10, minScale = 0.8, maxScale = 1.2 },
			{ name = "MarketCrate_A", weight = 10, minScale = 0.9, maxScale = 1.2 },
			{ name = "RockSpire_A", weight = 15, minScale = 0.8, maxScale = 1.2 },
		}

		FoliageKit.scatterInstancedMeshes({
			AssetFolder = jungleAssets,
			Prototypes = prototypes,
			Points = scatterPoints,
			Parent = decorationsFolder,
			Seed = 38602660,
		})
	else
		-- Graceful procedural fallback dressing while the JungleRuins asset
		-- prototypes are not yet bundled in ReplicatedStorage.Assets.
		local fallbackClusters = {
			{
				variant = "Palm" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-4200, computeElevation(-4200, -3100), -3100),
				options = { Seed = 51, Count = 4, SurfaceNormal = computeNormal(-4200, -3100) },
			},
			{
				variant = "Palm" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-4100, computeElevation(-4100, -2200), -2200),
				options = { Seed = 52, Count = 3, SurfaceNormal = computeNormal(-4100, -2200) },
			},
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-3500, computeElevation(-3500, -2900), -2900),
				options = { Seed = 53, Count = 4, SurfaceNormal = computeNormal(-3500, -2900) },
			},
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-3300, computeElevation(-3300, -2300), -2300),
				options = { Seed = 54, Count = 3, SurfaceNormal = computeNormal(-3300, -2300) },
			},
		}

		for _, cluster in fallbackClusters do
			local dressed = FoliageKit.createFoliageCluster(cluster.variant, cluster.cf, PALETTE, cluster.options)
			dressed.Parent = foliageFolder
		end

		local bushPositions = {
			Vector2.new(-4400, -2500),
			Vector2.new(-4000, -3200),
			Vector2.new(-3600, -2100),
			Vector2.new(-3200, -3000),
		}
		for index, pos in bushPositions do
			local bush = FoliageKit.createBush(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y) + 0.1, pos.Y),
				PALETTE,
				{ Seed = 230 + index }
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

return JungleIsland
