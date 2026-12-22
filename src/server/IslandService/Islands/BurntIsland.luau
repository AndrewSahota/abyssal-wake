--!strict
-- BurntIsland.luau
-- Procedural Island Builder for Burnt Island (Kraken Deep / Volcanic Trench, ID: 8).
-- Implements ground-up voxel terrain and instanced CC0 mesh props per WP-08
-- and SPEC-ARCHIPELAGO-CREATIVE-BIBLE.md §3 (Island 6), mirroring the canonical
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

local BurntIsland = {}

BurntIsland.NAME = "BurntIsland"
BurntIsland.COORDINATES = Vector3.new(3410, 2, -9590)
BurntIsland.FOOTPRINT = Vector2.new(1560, 1560)
BurntIsland.ELEVATION_RANGE = Vector2.new(2, 104)
BurntIsland.BIOME = "BurntIsland"
BurntIsland.BIOME_ID = "BurntIsland"
BurntIsland.ISLAND_ID = "BurntIsland"
BurntIsland.VOXEL_BOUNDS = { x0 = 2628, z0 = -10372, x1 = 4192, z1 = -8808, y0 = -16, y1 = 80 }

local PALETTE = Palettes.BurntIsland
local PIER_ANCHOR = CFrame.new(3410, 2, -8760)
local CALDERA_CENTER = Vector3.new(3410, 42, -9590)
local VOLCANIC_CEILING_Y = 104
local VOXEL_CELL = 4
local VOXEL_CHUNK = 32

function BurntIsland.bounds()
	return {
		center = BurntIsland.COORDINATES,
		size = Vector3.new(
			BurntIsland.FOOTPRINT.X,
			BurntIsland.ELEVATION_RANGE.Y - BurntIsland.ELEVATION_RANGE.X,
			BurntIsland.FOOTPRINT.Y
		),
		elevationMin = BurntIsland.ELEVATION_RANGE.X,
		elevationMax = BurntIsland.ELEVATION_RANGE.Y,
	}
end

-- Closed-form Signed Distance Field elevation function H(x, z)
local function computeElevation(x: number, z: number): number
	-- 1. Normalized Radial Ellipse centered at (3410, -9590), footprint (1560, 1560)
	local dxNorm = (x - 3410) / 780.0
	local dzNorm = (z - -9590) / 780.0
	local rNorm = math.sqrt(dxNorm * dxNorm + dzNorm * dzNorm)

	-- 2. Baseline Landmass Function (H_base)
	local hBase: number
	if rNorm >= 1.0 then
		hBase = -16.0
	else
		hBase = 2.0 + 38.0 * math.clamp(1.0 - rNorm, 0.0, 1.0)
	end

	-- 3. Volcanic Caldera Cone & Horn (H_spire) centered at (3410, -9590)
	local dxSpire = x - 3410
	local dzSpire = z - -9590
	local distSqSpire = dxSpire * dxSpire + dzSpire * dzSpire
	local hSpire = 62.0 * math.exp(-distSqSpire / (2 * 150 * 150))

	-- 4. Central Inverted Magma Crater Basin (H_caldera) centered at (3410, -9590)
	local hCaldera = -28.0 * math.exp(-distSqSpire / (2 * 75 * 75))

	-- 5. Flanking Lava Vent / Fumarole Ledge (H_flankVent) centered at (3700, -9350)
	local dxVent = x - 3700
	local dzVent = z - -9350
	local distSqVent = dxVent * dxVent + dzVent * dzVent
	local hFlankVent = 18.0 * math.exp(-distSqVent / (2 * 90 * 90))

	local h = hBase + hSpire + hCaldera + hFlankVent

	-- 6. Dredged Pier Pocket: outer berths (X in [3310, 3510], Z in [-8820, -8700])
	-- Guarantees deep navigable water for boat spawns/arrivals.
	if x >= 3310 and x <= 3510 and z >= -8820 and z <= -8700 then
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

-- Slope and Altitude Material Selector (Burnt Island biome palette:
-- ash Ground shores, Basalt crags, glowing CrackedLava upper cone)
local function getMaterial(y: number, slopeDeg: number): Enum.Material
	if y <= 2 then
		return Enum.Material.Ground
	elseif slopeDeg >= 55 then
		return Enum.Material.Basalt
	elseif y >= 58 then
		return Enum.Material.CrackedLava
	else
		return Enum.Material.Basalt
	end
end

-- Voxel Terrain Carving Routine
local function generateVoxelTerrain()
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if not terrain or not (terrain :: any).WriteVoxelChannels then
		return
	end

	-- Material Color Palette Tinting (WP-08 biome palette pin)
	pcall(function()
		local t = terrain :: any
		t:SetMaterialColor(Enum.Material.Basalt, Color3.fromHex("#242122"))
		t:SetMaterialColor(Enum.Material.CrackedLava, Color3.fromHex("#FF5500"))
		t:SetMaterialColor(Enum.Material.Ground, Color3.fromHex("#302D2B"))
	end)

	local vb = BurntIsland.VOXEL_BOUNDS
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
			warn(string.format("[BurntIsland] WriteVoxelChannels failed: %s", tostring(err)))
		end

		if os.clock() - t0 > 0.008 then
			task.wait()
			t0 = os.clock()
		end
	end
end

--- Builds and returns the assembled BurntIsland Model at (3410, 2, -9590).
function BurntIsland.build(parent: Instance?): Model
	local model = Instance.new("Model")
	model.Name = "BurntIsland"
	model:SetAttribute("IslandId", "BurntIsland")
	model:SetAttribute("BiomeId", "BurntIsland")
	model:SetAttribute("IslandName", "BurntIsland")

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

	makeBoundaryMarker("Bound_North", CFrame.new(3410, 2, -8809))
	makeBoundaryMarker("Bound_South", CFrame.new(3410, 2, -10371))
	makeBoundaryMarker("Bound_West", CFrame.new(2629, 2, -9590))
	makeBoundaryMarker("Bound_East", CFrame.new(4191, 2, -9590))
	makeBoundaryMarker("Bound_Summit", CFrame.new(3410, 104, -9590))

	local centerAnchor = Instance.new("Part")
	centerAnchor.Name = "CenterAnchor"
	centerAnchor.Anchored = true
	centerAnchor.Size = Vector3.new(4, 1, 4)
	centerAnchor.CFrame = CFrame.new(3410, 2, -9590)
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
	-- 3. Arrival Square Plinth & Northern Multi-Berth Pier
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
	plinth.CFrame = CFrame.new(3425, 1, -8845)
	plinth.Color = PALETTE.PathRockTrim
	plinth.Material = Enum.Material.Basalt
	plinth.Parent = structuresFolder

	-- Multi-berth pier over the dredged pocket: deck extends southward from the
	-- northern shore over deep water; alongside berths face the open water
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
	-- 4. Hero Landmark & Volcanic Plume
	----------------------------------------------------------------------------
	-- Base plateaus at the caldera terrace Y 42; the derived height lifts the
	-- crater crags to the world apex ceiling of Y: 104.
	local volcanicSpire = LandmarkKit.createVolcanicSpire(
		CFrame.new(CALDERA_CENTER),
		PALETTE,
		{ height = VOLCANIC_CEILING_Y - CALDERA_CENTER.Y, name = "VolcanicSpire" }
	)
	volcanicSpire.Parent = landmarksFolder

	-- Crater floor magma fill: glowing neon lake with orange point lighting
	local magmaY = computeElevation(CALDERA_CENTER.X, CALDERA_CENTER.Z)
	local magmaLake = Instance.new("Part")
	magmaLake.Name = "MagmaLake"
	magmaLake.Anchored = true
	magmaLake.CanCollide = true
	magmaLake.CanTouch = true
	magmaLake.CanQuery = true
	magmaLake.CastShadow = true
	magmaLake.Material = Enum.Material.Neon
	magmaLake.Color = Color3.fromHex("#D5733D")
	magmaLake.Size = Vector3.new(110, 2, 110)
	magmaLake.CFrame = CFrame.new(CALDERA_CENTER.X, magmaY + 1, CALDERA_CENTER.Z)
	magmaLake.Parent = landmarksFolder

	local magmaLight = Instance.new("PointLight")
	magmaLight.Name = "MagmaLight"
	magmaLight.Color = Color3.fromHex("#D5733D")
	magmaLight.Range = 28
	magmaLight.Brightness = 2
	magmaLight.Shadows = false
	magmaLight.Parent = magmaLake

	----------------------------------------------------------------------------
	-- 5. Poisson Scatter & Instanced Mesh Props
	----------------------------------------------------------------------------
	local assetFolder = ReplicatedStorage:FindFirstChild("Assets")
	local burntAssets = if assetFolder then assetFolder:FindFirstChild("BurntIsland") else nil

	local exclusionZones: { MapKit.Zone } = {
		{ center = Vector2.new(3410, -8760), radius = 40 }, -- Pier
		{ min = Vector2.new(3395, -8872), max = Vector2.new(3455, -8818) }, -- Arrival square
		{ center = Vector2.new(3445, -8845), radius = 15 }, -- Vendor stand
		{ center = Vector2.new(3405, -8845), radius = 15 }, -- Quest board
		{ center = Vector2.new(3410, -9590), radius = 100 }, -- Caldera magma lake
	}

	-- Canonical dig site spots across the 5 village clusters (IslandService-owned)
	for _, spot in
		{
			Vector2.new(3315, -8890),
			Vector2.new(3335, -8910),
			Vector2.new(3355, -8885),
			Vector2.new(3370, -8900),
			Vector2.new(3390, -8880),
			Vector2.new(3380, -8915),
			Vector2.new(3440, -8900),
			Vector2.new(3460, -8915),
			Vector2.new(3420, -8915),
			Vector2.new(3315, -8830),
			Vector2.new(3335, -8835),
			Vector2.new(3320, -8815),
			Vector2.new(3450, -8830),
			Vector2.new(3470, -8815),
			Vector2.new(3430, -8815),
		}
	do
		table.insert(exclusionZones, { center = spot, radius = 12 })
	end

	local rawPoints = MapKit.Scatter.poisson(Vector2.new(2650, -10350), Vector2.new(4170, -8830), 45, 34109590)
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

	if burntAssets and #scatterPoints > 0 then
		local prototypes: { FoliageKit.PrototypeDef } = {
			{ name = "BurntTree_A", weight = 25, minScale = 0.85, maxScale = 1.25 },
			{ name = "RockSpire_A", weight = 20, minScale = 0.8, maxScale = 1.2 },
			{ name = "EmberCluster", weight = 15, minScale = 0.8, maxScale = 1.3 },
			{ name = "MarketCrate_A", weight = 10, minScale = 0.9, maxScale = 1.2 },
			{ name = "RibCage_A", weight = 10, minScale = 0.9, maxScale = 1.3 },
			{ name = "PebbleCluster", weight = 20, minScale = 0.8, maxScale = 1.4 },
		}

		FoliageKit.scatterInstancedMeshes({
			AssetFolder = burntAssets,
			Prototypes = prototypes,
			Points = scatterPoints,
			Parent = decorationsFolder,
			Seed = 34109590,
		})
	else
		-- Graceful procedural fallback dressing while the BurntIsland asset
		-- prototypes are not yet bundled in ReplicatedStorage.Assets.
		local fallbackClusters = {
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(3000, computeElevation(3000, -9200), -9200),
				options = { Seed = 71, Count = 4, SurfaceNormal = computeNormal(3000, -9200) },
			},
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(3900, computeElevation(3900, -9800), -9800),
				options = { Seed = 72, Count = 3, SurfaceNormal = computeNormal(3900, -9800) },
			},
			{
				variant = "Crate" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(3600, computeElevation(3600, -9100), -9100),
				options = { Seed = 73, Count = 4, SurfaceNormal = computeNormal(3600, -9100) },
			},
			{
				variant = "Crate" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(3100, computeElevation(3100, -9900), -9900),
				options = { Seed = 74, Count = 3, SurfaceNormal = computeNormal(3100, -9900) },
			},
		}

		for _, cluster in fallbackClusters do
			local dressed = FoliageKit.createFoliageCluster(cluster.variant, cluster.cf, PALETTE, cluster.options)
			dressed.Parent = foliageFolder
		end

		local burntTreePositions = {
			Vector2.new(2900, -9400),
			Vector2.new(3950, -9300),
			Vector2.new(3400, -10200),
			Vector2.new(2750, -9900),
		}
		for index, pos in burntTreePositions do
			local burntTree = FoliageKit.createBurntTree(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y), pos.Y) * CFrame.Angles(0, 0.7 * index, 0),
				PALETTE,
				{ Seed = 130 + index }
			)
			burntTree.Parent = foliageFolder
		end

		local bushPositions = {
			Vector2.new(3100, -9000),
			Vector2.new(3800, -9000),
			Vector2.new(2900, -10000),
			Vector2.new(3900, -10100),
		}
		for index, pos in bushPositions do
			local bush = FoliageKit.createBush(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y) + 0.1, pos.Y),
				PALETTE,
				{ Seed = 250 + index }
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

return BurntIsland
