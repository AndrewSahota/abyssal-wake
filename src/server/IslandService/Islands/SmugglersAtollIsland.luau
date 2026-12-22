--!strict
-- SmugglersAtollIsland.luau
-- Procedural Island Builder for Smuggler's Atoll (Island ID: 3, Coordinates: 5140, 450).
-- Implements ground-up voxel terrain and instanced CC0 mesh props per WP-04
-- and SPEC-ARCHIPELAGO-CREATIVE-BIBLE.md §3 (Island 2), mirroring the canonical
-- pilot architecture established in CherryIsland.luau (SPEC-CHERRY-LAGOON-REFRESH).
-- Legacy CSG terrace/sea-stack assembly retired; vendor stand, quest board, and
-- dig site coordinates are owned by IslandService and are never shifted here.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local IslandService = script.Parent.Parent
local Kits = (IslandService :: any).Kits
local Palettes = require(Kits.Palettes)
local DockKit = require(Kits.DockKit)
local FoliageKit = require(Kits.FoliageKit)
local LandmarkKit = require(Kits.LandmarkKit)
local MapKit = require(ReplicatedStorage.Shared.MapKit)

local SmugglersAtollIsland = {}

SmugglersAtollIsland.NAME = "SmugglersAtoll"
SmugglersAtollIsland.COORDINATES = Vector3.new(5140, 2, 450)
SmugglersAtollIsland.FOOTPRINT = Vector2.new(780, 690)
SmugglersAtollIsland.ELEVATION_RANGE = Vector2.new(2, 26)
SmugglersAtollIsland.BIOME = "SmugglersAtoll"
SmugglersAtollIsland.BIOME_ID = "SmugglersAtoll"
SmugglersAtollIsland.ISLAND_ID = "SmugglersAtollIsland"
SmugglersAtollIsland.VOXEL_BOUNDS = { x0 = 4748, z0 = 104, x1 = 5532, z1 = 800, y0 = -16, y1 = 16 }

local PALETTE = Palettes.SmugglersAtoll
local PIER_ANCHOR = CFrame.new(4712, 2, 450) * CFrame.Angles(0, math.rad(-90), 0)
local WATCHTOWER_CENTER = Vector3.new(5140, 10, 450)
local WATCHTOWER_CEILING_Y = 26
local VOXEL_CELL = 4
local VOXEL_CHUNK = 32

function SmugglersAtollIsland.bounds()
	return {
		center = SmugglersAtollIsland.COORDINATES,
		size = Vector3.new(
			SmugglersAtollIsland.FOOTPRINT.X,
			SmugglersAtollIsland.ELEVATION_RANGE.Y - SmugglersAtollIsland.ELEVATION_RANGE.X,
			SmugglersAtollIsland.FOOTPRINT.Y
		),
		elevationMin = SmugglersAtollIsland.ELEVATION_RANGE.X,
		elevationMax = SmugglersAtollIsland.ELEVATION_RANGE.Y,
	}
end

-- Closed-form Signed Distance Field elevation function H(x, z)
local function computeElevation(x: number, z: number): number
	-- 1. Normalized Radial Ellipse centered at (5140, 450), footprint (780, 690)
	local dxNorm = (x - 5140) / 390
	local dzNorm = (z - 450) / 345
	local rNorm = math.sqrt(dxNorm * dxNorm + dzNorm * dzNorm)

	-- 2. Baseline Landmass Function (H_base)
	local hBase: number
	if rNorm >= 1.0 then
		hBase = -16.0
	else
		hBase = 2.0 + 8.0 * math.clamp(1.0 - rNorm, 0.0, 1.0)
	end

	-- 3. Central Lagoon Basin (H_basin) centered at (5100, 450)
	local dxBasin = x - 5100
	local dzBasin = z - 450
	local distSqBasin = dxBasin * dxBasin + dzBasin * dzBasin
	local hBasin = -14.0 * math.exp(-distSqBasin / (2 * 120 * 120))

	-- 4. Eastern Dune Mound (H_dune) centered at (5280, 420)
	local dxDune = x - 5280
	local dzDune = z - 420
	local distSqDune = dxDune * dxDune + dzDune * dzDune
	local hDune = 8.0 * math.exp(-distSqDune / (2 * 90 * 90))

	-- 5. Raised Crescent Sandbar Ring (H_ring) at radius ~ 0.75
	local ringDist = rNorm - 0.75
	local hRing = 4.0 * math.exp(-(ringDist * ringDist) / (2 * 0.12 * 0.12))

	local h = hBase + hBasin + hDune + hRing

	-- 6. Shallow Channel Reef Sill (X in [4850, 4950], Z in [430, 470])
	-- Sill bottom rises to Y = -1.0 to block boat keels while permitting player swimming.
	if x >= 4850 and x <= 4950 and z >= 430 and z <= 470 then
		if h < -1.0 then
			h = -1.0
		end
	end

	-- 7. Dredged Pier Pocket: outer berths (X in [4640, 4760], Z in [375, 525])
	-- Guarantees deep navigable water for boat spawns/arrivals.
	if x >= 4640 and x <= 4760 and z >= 375 and z <= 525 then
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

-- Slope and Altitude Material Selector (Smuggler's Atoll biome palette:
-- bleached Sand bars and terracotta Sandstone dune faces)
local function getMaterial(y: number, slopeDeg: number): Enum.Material
	if y <= 3 then
		return Enum.Material.Sand
	elseif slopeDeg >= 45 then
		return Enum.Material.Sandstone
	elseif y >= 7 then
		return Enum.Material.Sandstone
	else
		return Enum.Material.Sand
	end
end

-- Voxel Terrain Carving Routine
local function generateVoxelTerrain()
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if not terrain or not (terrain :: any).WriteVoxelChannels then
		return
	end

	-- Material Color Palette Tinting (WP-04 biome palette pin)
	pcall(function()
		local t = terrain :: any
		t:SetMaterialColor(Enum.Material.Sand, Color3.fromHex("#E1D0A8"))
		t:SetMaterialColor(Enum.Material.Sandstone, Color3.fromHex("#CC8E69"))
	end)

	-- Footprint X [4748, 5532], Z [104, 800]; aligned to 4-stud voxel grid
	-- (196 x 174 columns).
	local vb = SmugglersAtollIsland.VOXEL_BOUNDS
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
			warn(string.format("[SmugglersAtollIsland] WriteVoxelChannels failed: %s", tostring(err)))
		end

		if os.clock() - t0 > 0.008 then
			task.wait()
			t0 = os.clock()
		end
	end
end

--- Builds and returns the assembled SmugglersAtoll Model at (5140, 2, 450).
function SmugglersAtollIsland.build(parent: Instance?): Model
	local model = Instance.new("Model")
	model.Name = "SmugglersAtollIsland"
	model:SetAttribute("IslandId", "SmugglersAtoll")
	model:SetAttribute("BiomeId", "SmugglersAtoll")
	model:SetAttribute("IslandName", "SmugglersAtoll")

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

	makeBoundaryMarker("Bound_North", CFrame.new(5140, 2, 796))
	makeBoundaryMarker("Bound_South", CFrame.new(5140, 2, 104))
	makeBoundaryMarker("Bound_West", CFrame.new(4749, 2, 450))
	makeBoundaryMarker("Bound_East", CFrame.new(5531, 2, 450))
	makeBoundaryMarker("Bound_Summit", CFrame.new(5140, 26, 450))

	local centerAnchor = Instance.new("Part")
	centerAnchor.Name = "CenterAnchor"
	centerAnchor.Anchored = true
	centerAnchor.Size = Vector3.new(4, 1, 4)
	centerAnchor.CFrame = CFrame.new(5140, 2, 450)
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
	-- 3. Arrival Square Plinth & Western Multi-Berth Pier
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
	plinth.Size = Vector3.new(35, 2, 40)
	plinth.CFrame = CFrame.new(4775, 1, 450)
	plinth.Color = PALETTE.PathRockTrim
	plinth.Material = Enum.Material.Sandstone
	plinth.Parent = structuresFolder

	-- Multi-berth pier over the dredged pocket: deck extends eastward from the
	-- western shore over deep water; alongside berths face the open water
	-- channel of the dredged approach.
	local pier = DockKit.createPier(PIER_ANCHOR, {
		variant = "MultiLevel",
		length = 92,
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
	-- 4. Hero Landmark: Hidden Smuggler Watchtower
	----------------------------------------------------------------------------
	-- Base plateaus at WATCHTOWER_CENTER.Y; the derived height lifts the roof
	-- apex to the island's Y: 26 elevation ceiling (WATCHTOWER_CEILING_Y).
	local watchtower = LandmarkKit.createWatchtower(
		CFrame.new(WATCHTOWER_CENTER),
		PALETTE,
		{ height = WATCHTOWER_CEILING_Y - WATCHTOWER_CENTER.Y, name = "SmugglersWatchtower" }
	)
	watchtower.Parent = landmarksFolder

	----------------------------------------------------------------------------
	-- 5. Poisson Scatter & Instanced Mesh Props
	----------------------------------------------------------------------------
	local assetFolder = ReplicatedStorage:FindFirstChild("Assets")
	local atollAssets = if assetFolder then assetFolder:FindFirstChild("SmugglersAtoll") else nil

	local exclusionZones: { MapKit.Zone } = {
		{ center = Vector2.new(4712, 450), radius = 40 }, -- Pier
		{ min = Vector2.new(4750, 420), max = Vector2.new(4800, 480) }, -- Arrival square
		{ center = Vector2.new(4775, 430), radius = 15 }, -- Vendor stand
		{ center = Vector2.new(4775, 465), radius = 15 }, -- Quest board
		{ center = Vector2.new(5100, 450), radius = 80 }, -- Inner basin
	}

	-- Canonical dig site spots (IslandService-owned coordinates)
	for _, spot in
		{
			Vector2.new(4740, 390),
			Vector2.new(4800, 390),
			Vector2.new(4840, 400),
			Vector2.new(4740, 470),
			Vector2.new(4830, 480),
		}
	do
		table.insert(exclusionZones, { center = spot, radius = 12 })
	end

	local rawPoints = MapKit.Scatter.poisson(Vector2.new(4770, 120), Vector2.new(5500, 780), 40, 51400450)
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
		if #scatterPoints >= 70 then
			break
		end
	end

	if atollAssets and #scatterPoints > 0 then
		local prototypes: { FoliageKit.PrototypeDef } = {
			{ name = "PalmTree_Medium", weight = 25, minScale = 0.85, maxScale = 1.2 },
			{ name = "CargoCrate_A", weight = 15, minScale = 0.9, maxScale = 1.2 },
			{ name = "MarketBarrel_A", weight = 10, minScale = 0.9, maxScale = 1.2 },
			{ name = "Campfire", weight = 10, minScale = 0.9, maxScale = 1.1 },
			{ name = "Driftwood_A", weight = 20, minScale = 0.8, maxScale = 1.3 },
			{ name = "ShellCluster", weight = 20, minScale = 0.8, maxScale = 1.4 },
		}

		FoliageKit.scatterInstancedMeshes({
			AssetFolder = atollAssets,
			Prototypes = prototypes,
			Points = scatterPoints,
			Parent = decorationsFolder,
			Seed = 51400450,
		})
	else
		-- Graceful procedural fallback dressing while the SmugglersAtoll asset
		-- prototypes are not yet bundled in ReplicatedStorage.Assets.
		local fallbackClusters = {
			{
				variant = "Palm" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(5320, computeElevation(5320, 300), 300),
				options = { Seed = 31, Count = 4, SurfaceNormal = computeNormal(5320, 300) },
			},
			{
				variant = "Palm" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(5280, computeElevation(5280, 560), 560),
				options = { Seed = 32, Count = 3, SurfaceNormal = computeNormal(5280, 560) },
			},
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(5420, computeElevation(5420, 450), 450),
				options = { Seed = 33, Count = 4, SurfaceNormal = computeNormal(5420, 450) },
			},
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(5200, computeElevation(5200, 620), 620),
				options = { Seed = 34, Count = 3, SurfaceNormal = computeNormal(5200, 620) },
			},
		}

		for _, cluster in fallbackClusters do
			local dressed = FoliageKit.createFoliageCluster(cluster.variant, cluster.cf, PALETTE, cluster.options)
			dressed.Parent = foliageFolder
		end

		local palmPositions = {
			Vector2.new(5000, 250),
			Vector2.new(5060, 640),
			Vector2.new(5480, 380),
			Vector2.new(5440, 560),
		}
		for index, pos in palmPositions do
			local palm = FoliageKit.createPalmTree(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y), pos.Y) * CFrame.Angles(0, 0.5 * index, 0),
				PALETTE,
				{ Seed = 110 + index }
			)
			palm.Parent = foliageFolder
		end

		local bushPositions = {
			Vector2.new(4940, 320),
			Vector2.new(5160, 200),
			Vector2.new(5360, 480),
			Vector2.new(5240, 700),
		}
		for index, pos in bushPositions do
			local bush = FoliageKit.createBush(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y) + 0.1, pos.Y),
				PALETTE,
				{ Seed = 210 + index }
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

return SmugglersAtollIsland
