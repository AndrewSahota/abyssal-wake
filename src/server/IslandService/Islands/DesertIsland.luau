--!strict
-- DesertIsland.luau
-- Procedural Island Builder for Desert Shoals (Island ID: 4, Coordinates: 6180, -3700).
-- Implements ground-up voxel terrain and instanced CC0 mesh props per WP-05
-- and SPEC-ARCHIPELAGO-CREATIVE-BIBLE.md §3 (Island 3), mirroring the canonical
-- pilot architecture established in CherryIsland.luau (SPEC-CHERRY-LAGOON-REFRESH).
-- Legacy CSG terrace/mesa assembly retired; vendor stand, quest board, and
-- dig site coordinates are owned by IslandService and are never shifted here.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local IslandService = script.Parent.Parent
local Kits = (IslandService :: any).Kits
local Palettes = require(Kits.Palettes)
local DockKit = require(Kits.DockKit)
local FoliageKit = require(Kits.FoliageKit)
local LandmarkKit = require(Kits.LandmarkKit)
local MapKit = require(ReplicatedStorage.Shared.MapKit)

local DesertIsland = {}

DesertIsland.NAME = "DesertShoals"
DesertIsland.COORDINATES = Vector3.new(6180, 2, -3700)
DesertIsland.FOOTPRINT = Vector2.new(1470, 1300)
DesertIsland.ELEVATION_RANGE = Vector2.new(2, 62)
DesertIsland.BIOME = "DesertShoals"
DesertIsland.ISLAND_ID = "DesertIsland"
DesertIsland.BIOME_ID = "DesertShoals"
DesertIsland.VOXEL_BOUNDS = { x0 = 5440, z0 = -4352, x1 = 6920, z1 = -3048, y0 = -16, y1 = 56 }

local PALETTE = Palettes.DesertShoals
local PIER_ANCHOR = CFrame.new(5398, 2, -3650) * CFrame.Angles(0, math.rad(-90), 0)
local MESA_SUMMIT_CENTER = Vector3.new(6180, 26, -3700)
local SHIPWRECK_CEILING_Y = 62
local VOXEL_CELL = 4
local VOXEL_CHUNK = 32

function DesertIsland.bounds()
	return {
		center = DesertIsland.COORDINATES,
		size = Vector3.new(
			DesertIsland.FOOTPRINT.X,
			DesertIsland.ELEVATION_RANGE.Y - DesertIsland.ELEVATION_RANGE.X,
			DesertIsland.FOOTPRINT.Y
		),
		elevationMin = DesertIsland.ELEVATION_RANGE.X,
		elevationMax = DesertIsland.ELEVATION_RANGE.Y,
	}
end

-- Closed-form Signed Distance Field elevation function H(x, z)
local function computeElevation(x: number, z: number): number
	-- 1. Normalized Radial Ellipse centered at (6180, -3700), footprint (1470, 1300)
	local dxNorm = (x - 6180) / 735
	local dzNorm = (z - -3700) / 650
	local rNorm = math.sqrt(dxNorm * dxNorm + dzNorm * dzNorm)

	-- 2. Baseline Landmass Function (H_base)
	local hBase: number
	if rNorm >= 1.0 then
		hBase = -16.0
	else
		hBase = 2.0 + 22.0 * math.clamp(1.0 - rNorm, 0.0, 1.0)
	end

	-- 3. Central Arid Mesa Ridge (H_mesa) centered at (6180, -3700)
	local dxMesa = x - 6180
	local dzMesa = z - -3700
	local distSqMesa = dxMesa * dxMesa + dzMesa * dzMesa
	local hMesa = 24.0 * math.exp(-distSqMesa / (2 * 160 * 160))

	-- 4. Wind-Sculpted Dune Waves (H_dunes)
	local hDunes = 4.5 * math.sin(0.035 * x + 0.025 * z) * math.clamp(1.0 - rNorm, 0.0, 1.0)

	-- 5. Sunken Oasis Canyon Gulch (H_canyon) centered at (6350, -3850)
	local dxCanyon = x - 6350
	local dzCanyon = z - -3850
	local distSqCanyon = dxCanyon * dxCanyon + dzCanyon * dzCanyon
	local hCanyon = -20.0 * math.exp(-distSqCanyon / (2 * 80 * 80))

	local h = hBase + hMesa + hDunes + hCanyon

	-- 6. Dredged Pier Pocket: outer berths (X in [5340, 5460], Z in [-3750, -3550])
	-- Guarantees deep navigable water for boat spawns/arrivals.
	if x >= 5340 and x <= 5460 and z >= -3750 and z <= -3550 then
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

-- Slope and Altitude Material Selector (Desert Shoals biome palette:
-- bleached Sand dunes, ochre Sandstone mesa walls, weathered Rock caps)
local function getMaterial(y: number, slopeDeg: number): Enum.Material
	if y <= 5 then
		return Enum.Material.Sand
	elseif slopeDeg >= 45 then
		return Enum.Material.Rock
	elseif y >= 26 then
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

	-- Material Color Palette Tinting (WP-05 biome palette pin)
	pcall(function()
		local t = terrain :: any
		t:SetMaterialColor(Enum.Material.Sand, Color3.fromHex("#D7C59A"))
		t:SetMaterialColor(Enum.Material.Sandstone, Color3.fromHex("#A88E5C"))
		t:SetMaterialColor(Enum.Material.Rock, Color3.fromHex("#87785F"))
	end)

	-- Footprint X [5440, 6920], Z [-4352, -3048]; aligned to 4-stud voxel grid
	-- (370 x 326 columns).
	local vb = DesertIsland.VOXEL_BOUNDS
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
			warn(string.format("[DesertIsland] WriteVoxelChannels failed: %s", tostring(err)))
		end

		if os.clock() - t0 > 0.008 then
			task.wait()
			t0 = os.clock()
		end
	end
end

--- Builds and returns the assembled DesertIsland Model at (6180, 2, -3700).
function DesertIsland.build(parent: Instance?): Model
	local model = Instance.new("Model")
	model.Name = "DesertIsland"
	model:SetAttribute("IslandId", "DesertShoals")
	model:SetAttribute("BiomeId", "DesertShoals")
	model:SetAttribute("IslandName", "DesertShoals")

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

	makeBoundaryMarker("Bound_North", CFrame.new(6180, 2, -3049))
	makeBoundaryMarker("Bound_South", CFrame.new(6180, 2, -4351))
	makeBoundaryMarker("Bound_West", CFrame.new(5444, 2, -3700))
	makeBoundaryMarker("Bound_East", CFrame.new(6916, 2, -3700))
	makeBoundaryMarker("Bound_Summit", CFrame.new(6180, 62, -3700))

	local centerAnchor = Instance.new("Part")
	centerAnchor.Name = "CenterAnchor"
	centerAnchor.Anchored = true
	centerAnchor.Size = Vector3.new(4, 1, 4)
	centerAnchor.CFrame = CFrame.new(6180, 2, -3700)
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
	plinth.Size = Vector3.new(45, 2, 45)
	plinth.CFrame = CFrame.new(5490, 1, -3610)
	plinth.Color = PALETTE.PathRockTrim
	plinth.Material = Enum.Material.Sandstone
	plinth.Parent = structuresFolder

	-- Multi-berth pier over the dredged pocket: deck extends eastward from the
	-- western shore over deep water; alongside berths face the open water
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
	-- 4. Hero Landmark: Perched Galleon Shipwreck Mast
	----------------------------------------------------------------------------
	-- Base plateaus at the mesa terrace Y 26; the derived height lifts the
	-- crow's nest masthead to the island's Y: 62 elevation ceiling.
	local shipwreckMast = LandmarkKit.createShipwreckMast(
		CFrame.new(MESA_SUMMIT_CENTER),
		PALETTE,
		{ height = SHIPWRECK_CEILING_Y - MESA_SUMMIT_CENTER.Y }
	)
	shipwreckMast.Parent = landmarksFolder

	----------------------------------------------------------------------------
	-- 5. Poisson Scatter & Instanced Mesh Props
	----------------------------------------------------------------------------
	local assetFolder = ReplicatedStorage:FindFirstChild("Assets")
	local desertAssets = if assetFolder then assetFolder:FindFirstChild("DesertShoals") else nil

	local exclusionZones: { MapKit.Zone } = {
		{ center = Vector2.new(5398, -3650), radius = 40 }, -- Pier
		{ min = Vector2.new(5460, -3640), max = Vector2.new(5520, -3580) }, -- Arrival square
		{ center = Vector2.new(5490, -3610), radius = 15 }, -- Vendor stand
		{ center = Vector2.new(5465, -3610), radius = 15 }, -- Quest board
		{ center = Vector2.new(6350, -3850), radius = 80 }, -- Oasis canyon center
	}

	-- Canonical dig site spots across the 4 wreck clusters (IslandService-owned)
	for _, spot in
		{
			Vector2.new(5470, -3690),
			Vector2.new(5490, -3665),
			Vector2.new(5470, -3640),
			Vector2.new(5515, -3690),
			Vector2.new(5535, -3670),
			Vector2.new(5515, -3650),
			Vector2.new(5555, -3640),
			Vector2.new(5575, -3660),
			Vector2.new(5555, -3680),
			Vector2.new(5520, -3610),
			Vector2.new(5540, -3590),
			Vector2.new(5500, -3585),
		}
	do
		table.insert(exclusionZones, { center = spot, radius = 12 })
	end

	local rawPoints = MapKit.Scatter.poisson(Vector2.new(5470, -4330), Vector2.new(6890, -3070), 45, 61803700)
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

	if desertAssets and #scatterPoints > 0 then
		local prototypes: { FoliageKit.PrototypeDef } = {
			{ name = "Cactus_Saguaro", weight = 25, minScale = 0.85, maxScale = 1.25 },
			{ name = "RockSpire_A", weight = 15, minScale = 0.8, maxScale = 1.2 },
			{ name = "RibCage_A", weight = 10, minScale = 0.9, maxScale = 1.3 },
			{ name = "MarketCrate_A", weight = 10, minScale = 0.9, maxScale = 1.2 },
			{ name = "Driftwood_A", weight = 20, minScale = 0.8, maxScale = 1.3 },
			{ name = "PebbleCluster", weight = 20, minScale = 0.8, maxScale = 1.4 },
		}

		FoliageKit.scatterInstancedMeshes({
			AssetFolder = desertAssets,
			Prototypes = prototypes,
			Points = scatterPoints,
			Parent = decorationsFolder,
			Seed = 61803700,
		})
	else
		-- Graceful procedural fallback dressing while the DesertShoals asset
		-- prototypes are not yet bundled in ReplicatedStorage.Assets.
		local fallbackClusters = {
			{
				variant = "Palm" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(5900, computeElevation(5900, -3400), -3400),
				options = { Seed = 41, Count = 4, SurfaceNormal = computeNormal(5900, -3400) },
			},
			{
				variant = "Palm" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(6400, computeElevation(6400, -3400), -3400),
				options = { Seed = 42, Count = 3, SurfaceNormal = computeNormal(6400, -3400) },
			},
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(6600, computeElevation(6600, -3900), -3900),
				options = { Seed = 43, Count = 4, SurfaceNormal = computeNormal(6600, -3900) },
			},
			{
				variant = "Crate" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(5700, computeElevation(5700, -3800), -3800),
				options = { Seed = 44, Count = 3, SurfaceNormal = computeNormal(5700, -3800) },
			},
		}

		for _, cluster in fallbackClusters do
			local dressed = FoliageKit.createFoliageCluster(cluster.variant, cluster.cf, PALETTE, cluster.options)
			dressed.Parent = foliageFolder
		end

		local cactusPositions = {
			Vector2.new(5800, -3300),
			Vector2.new(6550, -3500),
			Vector2.new(6700, -3900),
			Vector2.new(6000, -4100),
		}
		for index, pos in cactusPositions do
			local cactus = FoliageKit.createCactus(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y), pos.Y) * CFrame.Angles(0, 0.6 * index, 0),
				PALETTE,
				{ Seed = 120 + index }
			)
			cactus.Parent = foliageFolder
		end

		local bushPositions = {
			Vector2.new(5950, -3900),
			Vector2.new(6250, -3200),
			Vector2.new(6750, -3300),
			Vector2.new(6100, -4200),
		}
		for index, pos in bushPositions do
			local bush = FoliageKit.createBush(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y) + 0.1, pos.Y),
				PALETTE,
				{ Seed = 220 + index }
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

return DesertIsland
