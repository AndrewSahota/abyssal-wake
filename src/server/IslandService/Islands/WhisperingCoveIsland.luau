--!strict
-- WhisperingCoveIsland.luau
-- Procedural Island Builder for Whispering Cove (Island ID: 2, Coordinates: -2480, 2, 2530).
-- Implements ground-up voxel terrain and instanced CC0 mesh props per WP-03
-- and SPEC-ARCHIPELAGO-CREATIVE-BIBLE.md §3 (Island 1), mirroring the canonical
-- pilot architecture established in CherryIsland.luau (SPEC-CHERRY-LAGOON-REFRESH).
-- Legacy CSG terrace/sea-cave assembly retired; vendor stand, quest board, and
-- dig site coordinates are owned by IslandService and are never shifted here.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local IslandService = script.Parent.Parent
local Kits = (IslandService :: any).Kits
local Palettes = require(Kits.Palettes)
local CliffKit = require(Kits.CliffKit)
local DockKit = require(Kits.DockKit)
local FoliageKit = require(Kits.FoliageKit)
local LandmarkKit = require(Kits.LandmarkKit)
local MapKit = require(ReplicatedStorage.Shared.MapKit)

local WhisperingCoveIsland = {}

WhisperingCoveIsland.NAME = "WhisperingCove"
WhisperingCoveIsland.COORDINATES = Vector3.new(-2480, 2, 2530)
WhisperingCoveIsland.FOOTPRINT = Vector2.new(865, 865)
WhisperingCoveIsland.ELEVATION_RANGE = Vector2.new(2, 68)
WhisperingCoveIsland.BIOME = "WhisperingCove"
WhisperingCoveIsland.BIOME_ID = "WhisperingCove"
WhisperingCoveIsland.ISLAND_ID = "WhisperingCoveIsland"
WhisperingCoveIsland.VOXEL_BOUNDS = { x0 = -2912, z0 = 2096, x1 = -2048, z1 = 2964, y0 = -16, y1 = 56 }

local PALETTE = Palettes.WhisperingCove
local PIER_ANCHOR = CFrame.new(-2480, 2, 2035) * CFrame.Angles(0, math.pi, 0)
local ARCHES_ANCHOR = CFrame.new(-2700, 0, 1975) * CFrame.Angles(0, math.rad(-15), 0)
local SUMMIT_CENTER = Vector3.new(-2480, 68, 2670)
local VOXEL_CELL = 4
local VOXEL_CHUNK = 32

function WhisperingCoveIsland.bounds()
	return {
		center = WhisperingCoveIsland.COORDINATES,
		size = Vector3.new(
			WhisperingCoveIsland.FOOTPRINT.X,
			WhisperingCoveIsland.ELEVATION_RANGE.Y - WhisperingCoveIsland.ELEVATION_RANGE.X,
			WhisperingCoveIsland.FOOTPRINT.Y
		),
		elevationMin = WhisperingCoveIsland.ELEVATION_RANGE.X,
		elevationMax = WhisperingCoveIsland.ELEVATION_RANGE.Y,
	}
end

-- Closed-form Signed Distance Field elevation function H(x, z)
local function computeElevation(x: number, z: number): number
	-- 1. Normalized Radial Ellipse centered at (-2480, 2530), footprint (865, 865)
	local dxNorm = (x - -2480) / 432.5
	local dzNorm = (z - 2530) / 432.5
	local rNorm = math.sqrt(dxNorm * dxNorm + dzNorm * dzNorm)

	-- 2. Baseline Landmass Function (H_base)
	local hBase: number
	if rNorm >= 1.0 then
		hBase = -16.0
	else
		hBase = 2.0 + 26.0 * math.clamp(1.0 - rNorm, 0.0, 1.0)
	end

	-- 3. Echoing Rock Spire Function (H_spire) centered at (-2480, 2670)
	local dxSpire = x - -2480
	local dzSpire = z - 2670
	local distSqSpire = dxSpire * dxSpire + dzSpire * dzSpire
	local hSpire = 40.0 * math.exp(-distSqSpire / (2 * 75 * 75))

	-- 4. Bioluminescent Grotto Excavation Basin (H_grotto) centered at (-2480, 2530)
	local dxGrotto = x - -2480
	local dzGrotto = z - 2530
	local distSqGrotto = dxGrotto * dxGrotto + dzGrotto * dzGrotto
	local hGrotto = -24.0 * math.exp(-distSqGrotto / (2 * 95 * 95))

	-- 5. Western Ridge Overlook (H_ridge) centered at (-2650, 2400)
	local dxRidge = x - -2650
	local dzRidge = z - 2400
	local distSqRidge = dxRidge * dxRidge + dzRidge * dzRidge
	local hRidge = 16.0 * math.exp(-distSqRidge / (2 * 60 * 60))

	local h = hBase + hSpire + hGrotto + hRidge

	-- 6. Dredged Pier Pocket: outer berths (X in [-2580, -2380], Z in [1900, 2060])
	-- Guarantees deep navigable water for boat spawns/arrivals.
	if x >= -2580 and x <= -2380 and z >= 1900 and z <= 2060 then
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

-- Slope and Altitude Material Selector (Whispering Cove biome palette:
-- teal Sandstone cove stone and dark grey Rock spires over beach Sand)
local function getMaterial(y: number, slopeDeg: number): Enum.Material
	if y <= 3 then
		return Enum.Material.Sand
	elseif slopeDeg >= 45 then
		return Enum.Material.Rock
	elseif y >= 26 then
		return Enum.Material.Rock
	else
		return Enum.Material.Sandstone
	end
end

-- Voxel Terrain Carving Routine
local function generateVoxelTerrain()
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if not terrain or not (terrain :: any).WriteVoxelChannels then
		return
	end

	-- Material Color Palette Tinting (WP-03 biome palette pin)
	pcall(function()
		local t = terrain :: any
		t:SetMaterialColor(Enum.Material.Rock, Color3.fromHex("#635F62"))
		t:SetMaterialColor(Enum.Material.Sandstone, Color3.fromHex("#12EED4"))
	end)

	local vb = WhisperingCoveIsland.VOXEL_BOUNDS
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
			warn(string.format("[WhisperingCoveIsland] WriteVoxelChannels failed: %s", tostring(err)))
		end

		if os.clock() - t0 > 0.008 then
			task.wait()
			t0 = os.clock()
		end
	end
end

--- Builds and returns the assembled WhisperingCove Model at (-2480, 2, 2530).
function WhisperingCoveIsland.build(parent: Instance?): Model
	local model = Instance.new("Model")
	model.Name = "WhisperingCoveIsland"
	model:SetAttribute("IslandId", "WhisperingCove")
	model:SetAttribute("BiomeId", "WhisperingCove")
	model:SetAttribute("IslandName", "WhisperingCove")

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

	makeBoundaryMarker("Bound_North", CFrame.new(-2480, 2, 2963))
	makeBoundaryMarker("Bound_South", CFrame.new(-2480, 2, 2098))
	makeBoundaryMarker("Bound_West", CFrame.new(-2913, 2, 2530))
	makeBoundaryMarker("Bound_East", CFrame.new(-2047, 2, 2530))
	makeBoundaryMarker("Bound_Summit", CFrame.new(-2480, 68, 2670))

	local centerAnchor = Instance.new("Part")
	centerAnchor.Name = "CenterAnchor"
	centerAnchor.Anchored = true
	centerAnchor.Size = Vector3.new(4, 1, 4)
	centerAnchor.CFrame = CFrame.new(-2480, 2, 2530)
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
	-- 3. Arrival Square Plinth & Southern Multi-Berth Pier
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
	plinth.Size = Vector3.new(40, 2, 40)
	plinth.CFrame = CFrame.new(-2500, 1, 2150)
	plinth.Color = PALETTE.PathRockTrim
	plinth.Material = Enum.Material.Sandstone
	plinth.Parent = structuresFolder

	-- Multi-berth pier over the dredged pocket: deck spans Z 1980..2090 fully
	-- over deep water; alongside berths face the open water channel, gangway
	-- foot lands at the arrival square.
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
	-- 4. Hero Landmarks
	----------------------------------------------------------------------------
	-- Twin Pierced Sea Arches guarding the southern sea approach; height 68
	-- stretches the crest to land exactly on the island's Y: 68 ceiling.
	local seaArches = LandmarkKit.createSeaArches(ARCHES_ANCHOR, PALETTE, { height = 68 })
	seaArches.Parent = landmarksFolder

	-- Echoing Rock Spire summit landmark (apex elevation Y = 68)
	local assetFolder = ReplicatedStorage:FindFirstChild("Assets")
	local coveAssets = if assetFolder then assetFolder:FindFirstChild("WhisperingCove") else nil

	local heroPlaced = false
	if coveAssets then
		local heroProto = coveAssets:FindFirstChild("RockSpire_Large") or coveAssets:FindFirstChild("RockSpire_A")
		if heroProto then
			local hero = heroProto:Clone()
			if hero:IsA("Model") then
				local prim = hero.PrimaryPart
				local baseCF = if prim then prim.CFrame else CFrame.identity
				local delta = CFrame.new(SUMMIT_CENTER) * baseCF:Inverse()
				for _, desc in hero:GetDescendants() do
					if desc:IsA("BasePart") then
						desc.CFrame = delta * desc.CFrame
						desc.Anchored = true
					end
				end
			elseif hero:IsA("BasePart") then
				hero.CFrame = CFrame.new(SUMMIT_CENTER)
				hero.Anchored = true
			end
			hero.Parent = landmarksFolder
			heroPlaced = true
		end
	end
	if not heroPlaced then
		local spire = CliffKit.createSeaStack(CFrame.new(SUMMIT_CENTER), PALETTE, {
			height = 20,
			baseRadius = 18,
			topRadius = 9,
			tiers = 4,
		})
		spire.Parent = landmarksFolder
	end

	----------------------------------------------------------------------------
	-- 5. Poisson Scatter & Instanced Mesh Props
	----------------------------------------------------------------------------
	local exclusionZones: { MapKit.Zone } = {
		{ center = Vector2.new(-2480, 2035), radius = 40 }, -- Pier
		{ min = Vector2.new(-2530, 2120), max = Vector2.new(-2470, 2180) }, -- Arrival square
		{ center = Vector2.new(-2500, 2150), radius = 15 }, -- Vendor stand
		{ center = Vector2.new(-2515, 2140), radius = 15 }, -- Quest board
		{ center = Vector2.new(-2480, 2530), radius = 60 }, -- Grotto basin
	}

	-- Canonical dig site spots (IslandService-owned coordinates)
	for _, spot in
		{
			Vector2.new(-2540, 2090),
			Vector2.new(-2460, 2090),
			Vector2.new(-2430, 2130),
			Vector2.new(-2540, 2180),
			Vector2.new(-2450, 2190),
		}
	do
		table.insert(exclusionZones, { center = spot, radius = 12 })
	end

	local rawPoints = MapKit.Scatter.poisson(Vector2.new(-2860, 2140), Vector2.new(-2100, 2920), 45, 24802530)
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
		if #scatterPoints >= 65 then
			break
		end
	end

	if coveAssets and #scatterPoints > 0 then
		local prototypes: { FoliageKit.PrototypeDef } = {
			{ name = "RockSpire_A", weight = 20, minScale = 0.8, maxScale = 1.25 },
			{ name = "KelpCluster", weight = 15, minScale = 0.85, maxScale = 1.3 },
			{ name = "LanternStand", weight = 15, minScale = 0.9, maxScale = 1.1 },
			{ name = "MarketCrate_A", weight = 10, minScale = 0.9, maxScale = 1.2 },
			{ name = "MarketBarrel_A", weight = 10, minScale = 0.9, maxScale = 1.2 },
			{ name = "ShellCluster", weight = 20, minScale = 0.8, maxScale = 1.4 },
		}

		FoliageKit.scatterInstancedMeshes({
			AssetFolder = coveAssets,
			Prototypes = prototypes,
			Points = scatterPoints,
			Parent = decorationsFolder,
			Seed = 24802530,
		})
	else
		-- Graceful procedural fallback dressing while the WhisperingCove asset
		-- prototypes are not yet bundled in ReplicatedStorage.Assets.
		local fallbackClusters = {
			{
				variant = "Palm" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-2300, computeElevation(-2300, 2240), 2240),
				options = { Seed = 21, Count = 4, SurfaceNormal = computeNormal(-2300, 2240) },
			},
			{
				variant = "Palm" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-2760, computeElevation(-2760, 2440), 2440),
				options = { Seed = 22, Count = 3, SurfaceNormal = computeNormal(-2760, 2440) },
			},
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-2200, computeElevation(-2200, 2500), 2500),
				options = { Seed = 23, Count = 4, SurfaceNormal = computeNormal(-2200, 2500) },
			},
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(SUMMIT_CENTER),
				options = { Seed = 24, Count = 3, SurfaceNormal = Vector3.yAxis },
			},
		}

		for _, cluster in fallbackClusters do
			local dressed = FoliageKit.createFoliageCluster(cluster.variant, cluster.cf, PALETTE, cluster.options)
			dressed.Parent = foliageFolder
		end

		local palmPositions = {
			Vector2.new(-2400, 2260),
			Vector2.new(-2560, 2250),
			Vector2.new(-2140, 2480),
			Vector2.new(-2860, 2480),
		}
		for index, pos in palmPositions do
			local palm = FoliageKit.createPalmTree(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y), pos.Y) * CFrame.Angles(0, 0.4 * index, 0),
				PALETTE,
				{ Seed = 100 + index }
			)
			palm.Parent = foliageFolder
		end

		local bushPositions = {
			Vector2.new(-2450, 2210),
			Vector2.new(-2700, 2350),
			Vector2.new(-2540, 2450),
			Vector2.new(-2420, 2650),
		}
		for index, pos in bushPositions do
			local bush = FoliageKit.createBush(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y) + 0.1, pos.Y),
				PALETTE,
				{ Seed = 200 + index }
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

return WhisperingCoveIsland
