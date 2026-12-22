--!strict
-- PirateFortIsland.luau
-- Procedural Island Builder for Pirate Fort (Coordinates: -6290, -5090).
-- Implements ground-up voxel terrain and instanced CC0 mesh props per WP-07
-- and SPEC-ARCHIPELAGO-CREATIVE-BIBLE.md §3 (Island 5), mirroring the canonical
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

local PirateFortIsland = {
	NAME = "PirateFort",
	COORDINATES = Vector3.new(-6290, 2, -5090),
	FOOTPRINT = Vector2.new(1125, 1040),
	ELEVATION_RANGE = Vector2.new(2, 78),
	BIOME_ID = "PirateFort",
	ISLAND_ID = "PirateFortIsland",
	VOXEL_BOUNDS = { x0 = -6852, z0 = -5612, x1 = -5728, z1 = -4568, y0 = -16, y1 = 80 },
}

local PALETTE = Palettes.PirateFort
local PIER_ANCHOR = CFrame.new(-5665, 2, -5090) * CFrame.Angles(0, math.rad(90), 0)
local FORT_SUMMIT_CENTER = Vector3.new(-6290, 37, -5090)
local SKULL_CEILING_Y = 78
local VOXEL_CELL = 4
local VOXEL_CHUNK = 32

function PirateFortIsland.bounds()
	return {
		center = PirateFortIsland.COORDINATES,
		size = Vector3.new(
			PirateFortIsland.FOOTPRINT.X,
			PirateFortIsland.ELEVATION_RANGE.Y - PirateFortIsland.ELEVATION_RANGE.X,
			PirateFortIsland.FOOTPRINT.Y
		),
		elevationMin = PirateFortIsland.ELEVATION_RANGE.X,
		elevationMax = PirateFortIsland.ELEVATION_RANGE.Y,
	}
end

-- Closed-form Signed Distance Field elevation function H(x, z)
local function computeElevation(x: number, z: number): number
	-- 1. Normalized Radial Ellipse centered at (-6290, -5090), footprint (1125, 1040)
	local dxNorm = (x - -6290) / 562.5
	local dzNorm = (z - -5090) / 520.0
	local rNorm = math.sqrt(dxNorm * dxNorm + dzNorm * dzNorm)

	-- 2. Baseline Landmass Function (H_base)
	local hBase: number
	if rNorm >= 1.0 then
		hBase = -16.0
	else
		hBase = 2.0 + 32.0 * math.clamp(1.0 - rNorm, 0.0, 1.0)
	end

	-- 3. Skull Rock Bastion Crag (H_skull) centered at (-6290, -5090)
	local dxSkull = x - -6290
	local dzSkull = z - -5090
	local distSqSkull = dxSkull * dxSkull + dzSkull * dzSkull
	local hSkull = 42.0 * math.exp(-distSqSkull / (2 * 110 * 110))

	-- 4. Deep Sea Chasm / Moat Trench (H_chasm) centered at (-6080, -5200)
	local dxChasm = x - -6080
	local dzChasm = z - -5200
	local distSqChasm = dxChasm * dxChasm + dzChasm * dzChasm
	local hChasm = -26.0 * math.exp(-distSqChasm / (2 * 70 * 70))

	-- 5. Guarding Sea Stack Pinnacle (H_stackEast) centered at (-5900, -4900)
	local dxStack = x - -5900
	local dzStack = z - -4900
	local distSqStack = dxStack * dxStack + dzStack * dzStack
	local hStackEast = 28.0 * math.exp(-distSqStack / (2 * 55 * 55))

	local h = hBase + hSkull + hChasm + hStackEast

	-- 6. Dredged Pier Pocket: outer berths (X in [-5725, -5605], Z in [-5170, -5010])
	-- Guarantees deep navigable water for boat spawns/arrivals.
	if x >= -5725 and x <= -5605 and z >= -5170 and z <= -5010 then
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

-- Slope and Altitude Material Selector (Pirate Fort biome palette:
-- black Basalt shores and crags, Slate terraces, weathered Rock caps)
local function getMaterial(y: number, slopeDeg: number): Enum.Material
	if y <= 2 then
		return Enum.Material.Basalt
	elseif slopeDeg >= 50 then
		return Enum.Material.Basalt
	elseif y >= 30 then
		return Enum.Material.Rock
	else
		return Enum.Material.Slate
	end
end

-- Voxel Terrain Carving Routine
local function generateVoxelTerrain()
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if not terrain or not (terrain :: any).WriteVoxelChannels then
		return
	end

	-- Material Color Palette Tinting (WP-07 biome palette pin)
	pcall(function()
		local t = terrain :: any
		t:SetMaterialColor(Enum.Material.Basalt, Color3.fromHex("#18181A"))
		t:SetMaterialColor(Enum.Material.Rock, Color3.fromHex("#373538"))
		t:SetMaterialColor(Enum.Material.Slate, Color3.fromHex("#48464A"))
	end)

	local vb = PirateFortIsland.VOXEL_BOUNDS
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
			warn(string.format("[PirateFortIsland] WriteVoxelChannels failed: %s", tostring(err)))
		end

		if os.clock() - t0 > 0.008 then
			task.wait()
			t0 = os.clock()
		end
	end
end

-- Iron Brazier: dark metal bowl with a red point light (WP-07 ramparts pin)
local function createIronBrazier(name: string, cf: CFrame, parent: Instance): Model
	local brazier = Instance.new("Model")
	brazier.Name = name

	local bowl = Instance.new("Part")
	bowl.Name = "Bowl"
	bowl.Anchored = true
	bowl.CanCollide = true
	bowl.CanTouch = true
	bowl.CanQuery = true
	bowl.CastShadow = true
	bowl.Material = Enum.Material.CorrodedMetal
	bowl.Color = Color3.fromRGB(40, 38, 40)
	bowl.Shape = Enum.PartType.Cylinder
	bowl.Size = Vector3.new(1.6, 4, 4)
	bowl.CFrame = cf * CFrame.Angles(0, 0, math.rad(90))
	bowl.Parent = brazier

	local pedestal = Instance.new("Part")
	pedestal.Name = "Pedestal"
	pedestal.Anchored = true
	pedestal.CanCollide = true
	pedestal.CanTouch = true
	pedestal.CanQuery = true
	pedestal.CastShadow = true
	pedestal.Material = Enum.Material.CorrodedMetal
	pedestal.Color = Color3.fromRGB(30, 28, 30)
	pedestal.Size = Vector3.new(1.2, 4, 1.2)
	pedestal.CFrame = cf * CFrame.new(0, -2.8, 0)
	pedestal.Parent = brazier

	local flame = Instance.new("Part")
	flame.Name = "Flame"
	flame.Anchored = true
	flame.CanCollide = false
	flame.CanTouch = false
	flame.CanQuery = false
	flame.CastShadow = false
	flame.Material = Enum.Material.Neon
	flame.Color = Color3.fromHex("#FF0000")
	flame.Size = Vector3.new(1.4, 2, 1.4)
	flame.CFrame = cf * CFrame.new(0, 1.6, 0)
	flame.Parent = brazier

	local light = Instance.new("PointLight")
	light.Name = "BrazierLight"
	light.Color = Color3.fromHex("#FF0000")
	light.Range = 20
	light.Brightness = 2
	light.Shadows = false
	light.Parent = flame

	brazier.Parent = parent

	return brazier
end

--- Builds and returns the assembled PirateFortIsland Model at (-6290, 2, -5090).
function PirateFortIsland.build(parent: Instance?): Model
	local model = Instance.new("Model")
	model.Name = "PirateFortIsland"
	model:SetAttribute("IslandId", "PirateFort")
	model:SetAttribute("BiomeId", "PirateFort")
	model:SetAttribute("IslandName", "PirateFort")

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

	makeBoundaryMarker("Bound_North", CFrame.new(-6290, 2, -4569))
	makeBoundaryMarker("Bound_South", CFrame.new(-6290, 2, -5611))
	makeBoundaryMarker("Bound_West", CFrame.new(-6853, 2, -5090))
	makeBoundaryMarker("Bound_East", CFrame.new(-5727, 2, -5090))
	makeBoundaryMarker("Bound_Summit", CFrame.new(-6290, 78, -5090))

	local centerAnchor = Instance.new("Part")
	centerAnchor.Name = "CenterAnchor"
	centerAnchor.Anchored = true
	centerAnchor.Size = Vector3.new(4, 1, 4)
	centerAnchor.CFrame = CFrame.new(-6290, 2, -5090)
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
	plinth.Size = Vector3.new(45, 2, 45)
	plinth.CFrame = CFrame.new(-5845, 1, -5100)
	plinth.Color = PALETTE.PathRockTrim
	plinth.Material = Enum.Material.Slate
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
	-- 4. Hero Landmark & Artillery Ramparts
	----------------------------------------------------------------------------
	-- Base plateaus at the crag terrace Y 37; the derived height lifts the
	-- skull crest to the island's Y: 78 elevation ceiling.
	local skullBastion = LandmarkKit.createSkullBastion(
		CFrame.new(FORT_SUMMIT_CENTER),
		PALETTE,
		{ height = SKULL_CEILING_Y - FORT_SUMMIT_CENTER.Y, name = "SkullBastion" }
	)
	skullBastion.Parent = landmarksFolder

	-- Flanking battery platforms with mounted low-poly cannons (guarding the
	-- harbor approach from the east stack pinnacle and the west rise).
	local eastBatteryY = computeElevation(-5900, -4900)
	local westBatteryY = computeElevation(-6450, -5350)

	local eastBattery = LandmarkKit.createCannonBattery(
		CFrame.new(-5900, eastBatteryY, -4900) * CFrame.Angles(0, math.rad(135), 0),
		PALETTE,
		{ height = 10, cannonCount = 2, name = "EastBattery" }
	)
	eastBattery.Parent = landmarksFolder

	local westBattery = LandmarkKit.createCannonBattery(
		CFrame.new(-6450, westBatteryY, -5350) * CFrame.Angles(0, math.rad(-45), 0),
		PALETTE,
		{ height = 10, cannonCount = 2, name = "WestBattery" }
	)
	westBattery.Parent = landmarksFolder

	-- Iron braziers on each battery platform (red point lights, r = 20)
	createIronBrazier("Brazier_East", CFrame.new(-5880, eastBatteryY + 5, -4880), landmarksFolder)
	createIronBrazier("Brazier_West", CFrame.new(-6430, westBatteryY + 5, -5330), landmarksFolder)

	----------------------------------------------------------------------------
	-- 5. Poisson Scatter & Instanced Mesh Props
	----------------------------------------------------------------------------
	local assetFolder = ReplicatedStorage:FindFirstChild("Assets")
	local fortAssets = if assetFolder then assetFolder:FindFirstChild("PirateFort") else nil

	local exclusionZones: { MapKit.Zone } = {
		{ center = Vector2.new(-5665, -5090), radius = 40 }, -- Pier
		{ min = Vector2.new(-5870, -5125), max = Vector2.new(-5820, -5075) }, -- Arrival square
		{ center = Vector2.new(-5845, -5080), radius = 15 }, -- Vendor stand
		{ center = Vector2.new(-5845, -5120), radius = 15 }, -- Quest board
		{ center = Vector2.new(-6080, -5200), radius = 80 }, -- Sea chasm center
		{ center = Vector2.new(-5900, -4900), radius = 35 }, -- East battery platform
		{ center = Vector2.new(-6450, -5350), radius = 35 }, -- West battery platform
	}

	-- Canonical dig site spots (IslandService-owned coordinates)
	for _, spot in
		{
			Vector2.new(-5900, -5040),
			Vector2.new(-5840, -5020),
			Vector2.new(-5790, -5050),
			Vector2.new(-5900, -5130),
			Vector2.new(-5820, -5150),
		}
	do
		table.insert(exclusionZones, { center = spot, radius = 12 })
	end

	local rawPoints = MapKit.Scatter.poisson(Vector2.new(-6830, -5590), Vector2.new(-5750, -4590), 45, 62905090)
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

	if fortAssets and #scatterPoints > 0 then
		local prototypes: { FoliageKit.PrototypeDef } = {
			{ name = "RockSpire_A", weight = 25, minScale = 0.8, maxScale = 1.25 },
			{ name = "MarketBarrel_A", weight = 15, minScale = 0.9, maxScale = 1.2 },
			{ name = "MarketCrate_A", weight = 10, minScale = 0.9, maxScale = 1.2 },
			{ name = "CannonballPile", weight = 10, minScale = 0.9, maxScale = 1.1 },
			{ name = "Driftwood_A", weight = 15, minScale = 0.8, maxScale = 1.3 },
			{ name = "PebbleCluster", weight = 20, minScale = 0.8, maxScale = 1.4 },
		}

		FoliageKit.scatterInstancedMeshes({
			AssetFolder = fortAssets,
			Prototypes = prototypes,
			Points = scatterPoints,
			Parent = decorationsFolder,
			Seed = 62905090,
		})
	else
		-- Graceful procedural fallback dressing while the PirateFort asset
		-- prototypes are not yet bundled in ReplicatedStorage.Assets.
		local fallbackClusters = {
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-6200, computeElevation(-6200, -4800), -4800),
				options = { Seed = 61, Count = 4, SurfaceNormal = computeNormal(-6200, -4800) },
			},
			{
				variant = "Bush" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-6600, computeElevation(-6600, -5100), -5100),
				options = { Seed = 62, Count = 3, SurfaceNormal = computeNormal(-6600, -5100) },
			},
			{
				variant = "Crate" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-6000, computeElevation(-6000, -5400), -5400),
				options = { Seed = 63, Count = 4, SurfaceNormal = computeNormal(-6000, -5400) },
			},
			{
				variant = "Crate" :: FoliageKit.ClusterVariant,
				cf = CFrame.new(-5980, computeElevation(-5980, -4750), -4750),
				options = { Seed = 64, Count = 3, SurfaceNormal = computeNormal(-5980, -4750) },
			},
		}

		for _, cluster in fallbackClusters do
			local dressed = FoliageKit.createFoliageCluster(cluster.variant, cluster.cf, PALETTE, cluster.options)
			dressed.Parent = foliageFolder
		end

		local bushPositions = {
			Vector2.new(-6100, -4700),
			Vector2.new(-6500, -4700),
			Vector2.new(-6700, -5400),
			Vector2.new(-6300, -5500),
		}
		for index, pos in bushPositions do
			local bush = FoliageKit.createBush(
				CFrame.new(pos.X, computeElevation(pos.X, pos.Y) + 0.1, pos.Y),
				PALETTE,
				{ Seed = 240 + index }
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

return PirateFortIsland
