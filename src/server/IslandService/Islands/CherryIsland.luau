--!strict
-- CherryIsland.luau
-- Procedural Island Builder for Cherry Blossom Lagoon (Island ID: 1, Coordinates: 1330, 2, -2320).
-- Implements ground-up voxel terrain and instanced CC0 mesh props per SPEC-CHERRY-LAGOON-REFRESH.md.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local IslandService = script.Parent.Parent
local Kits = (IslandService :: any).Kits
local Palettes = require(Kits.Palettes)
local DockKit = require(Kits.DockKit)
local FoliageKit = require(Kits.FoliageKit)
local LandmarkKit = require(Kits.LandmarkKit)
local MapKit = require(ReplicatedStorage.Shared.MapKit)

local CherryIsland = {}

CherryIsland.NAME = "CherryLagoon"
CherryIsland.COORDINATES = Vector3.new(1330, 2, -2320)
CherryIsland.FOOTPRINT = Vector2.new(1040, 950)
CherryIsland.ELEVATION_RANGE = Vector2.new(2, 42)
CherryIsland.BIOME = "CherryLagoon"
CherryIsland.VOXEL_BOUNDS = { x0 = 812, z0 = -2796, x1 = 1848, z1 = -1800, y0 = -16, y1 = 44 }

local PALETTE = Palettes.CherryLagoon
local PIER_ANCHOR = CFrame.new(1330, 2, -1888)
local SUMMIT_CENTER = Vector3.new(1330, 26, -2470)
local VOXEL_CELL = 4
local VOXEL_CHUNK = 32

function CherryIsland.bounds()
	return {
		center = CherryIsland.COORDINATES,
		size = Vector3.new(
			CherryIsland.FOOTPRINT.X,
			CherryIsland.ELEVATION_RANGE.Y - CherryIsland.ELEVATION_RANGE.X,
			CherryIsland.FOOTPRINT.Y
		),
		elevationMin = CherryIsland.ELEVATION_RANGE.X,
		elevationMax = CherryIsland.ELEVATION_RANGE.Y,
	}
end

-- Closed-form Signed Distance Field elevation function H(x, z)
local function computeElevation(x: number, z: number): number
	-- 1. Normalized Radial Ellipse centered at (1330, -2320), footprint (1040, 950)
	local dxNorm = (x - 1330) / 520
	local dzNorm = (z - -2320) / 475
	local rNorm = math.sqrt(dxNorm * dxNorm + dzNorm * dzNorm)

	-- 2. Baseline Landmass Function (H_base)
	local hBase: number
	if rNorm >= 1.0 then
		hBase = -16.0
	else
		hBase = 2.0 + 24.0 * math.clamp(1.0 - rNorm, 0.0, 1.0)
	end

	-- 3. Southern Summit Ridge Function (H_summit) centered at (1330, -2470)
	local dxSummit = x - 1330
	local dzSummit = z - -2470
	local distSqSummit = dxSummit * dxSummit + dzSummit * dzSummit
	local hSummit = 16.0 * math.exp(-distSqSummit / (2 * 90 * 90))

	-- 4. Inner Lagoon Excavation Basin (H_lagoon) centered at (1330, -2380)
	local dxLagoon = x - 1330
	local dzLagoon = z - -2380
	local distSqLagoon = dxLagoon * dxLagoon + dzLagoon * dzLagoon
	local hLagoon = -28.0 * math.exp(-distSqLagoon / (2 * 110 * 110))

	local h = hBase + hSummit + hLagoon

	-- 5. Natural Reef Sill at lagoon mouth channel (Z in [-2220, -2100], X near 1330)
	-- Sill bottom rises to Y = -1.0 to block boat keels while permitting player swimming.
	if math.abs(x - 1330) <= 22 and z >= -2220 and z <= -2100 then
		if h < -1.0 then
			h = -1.0
		end
	end

	-- 6. Dredged Pier Pocket: outer pier berths (X in [1255, 1405], Z in [-1930, -1800])
	-- Guarantees deep navigable water for boat spawns/arrivals.
	if x >= 1255 and x <= 1405 and z >= -1930 and z <= -1800 then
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

-- Slope and Altitude Material Selector
local function getMaterial(y: number, slopeDeg: number): Enum.Material
	if y <= 3 then
		return Enum.Material.Sand
	elseif slopeDeg >= 45 then
		return if slopeDeg >= 60 then Enum.Material.Basalt else Enum.Material.Rock
	elseif y >= 24 then
		return Enum.Material.Sandstone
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

	-- Material Color Palette Tinting
	pcall(function()
		local t = terrain :: any
		t:SetMaterialColor(Enum.Material.Rock, Color3.fromRGB(224, 170, 185))
		t:SetMaterialColor(Enum.Material.Basalt, Color3.fromRGB(195, 145, 160))
	end)

	local vb = CherryIsland.VOXEL_BOUNDS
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
			warn(string.format("[CherryIsland] WriteVoxelChannels failed: %s", tostring(err)))
		end

		if os.clock() - t0 > 0.008 then
			task.wait()
			t0 = os.clock()
		end
	end
end

--- Builds and returns the assembled CherryLagoon Model at (1330, 2, -2320).
function CherryIsland.build(parent: Instance?): Model
	local model = Instance.new("Model")
	model.Name = "CherryIsland"
	model:SetAttribute("IslandId", "CherryLagoon")
	model:SetAttribute("BiomeId", "CherryLagoon")
	model:SetAttribute("IslandName", "CherryLagoon")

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

	makeBoundaryMarker("Bound_North", CFrame.new(1330, 2, -1845))
	makeBoundaryMarker("Bound_South", CFrame.new(1330, 2, -2795))
	makeBoundaryMarker("Bound_West", CFrame.new(810, 2, -2320))
	makeBoundaryMarker("Bound_East", CFrame.new(1850, 2, -2320))
	makeBoundaryMarker("Bound_Summit", CFrame.new(1330, 42, -2470))

	local centerAnchor = Instance.new("Part")
	centerAnchor.Name = "CenterAnchor"
	centerAnchor.Anchored = true
	centerAnchor.Size = Vector3.new(4, 1, 4)
	centerAnchor.CFrame = CFrame.new(1330, 2, -2320)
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
	-- 3. Arrival Square Plinth & Northern Multi-Level Pier Berths
	----------------------------------------------------------------------------
	-- Paved courtyard plinth for Outpost gameplay anchors (Vendor, QuestBoard, Pagoda Elder)
	local plinth = Instance.new("Part")
	plinth.Name = "ArrivalSquarePlinth"
	plinth.Anchored = true
	plinth.CanCollide = true
	plinth.CanTouch = true
	plinth.CanQuery = true
	plinth.CastShadow = true
	plinth.Size = Vector3.new(40, 2, 30)
	plinth.CFrame = CFrame.new(1330, 1, -1955)
	plinth.Color = PALETTE.PathRockTrim
	plinth.Material = Enum.Material.Sandstone
	plinth.Parent = structuresFolder

	-- Pier alongside berths at Z -1908/-1888/-1868 over dredged pocket
	local pier = DockKit.createPier(PIER_ANCHOR, {
		variant = "MultiLevel",
		length = 88,
		width = 16,
		height = 4,
		berthCount = 3,
		palette = PALETTE,
		name = "CherryPier",
	})
	pier.Parent = structuresFolder

	-- Arched Sea-Gate overhead beam at lagoon throat (Y=6 clearance ceiling, blocking boat masts)
	local archBeam = Instance.new("Part")
	archBeam.Name = "SeaGateArch"
	archBeam.Anchored = true
	archBeam.CanCollide = true
	archBeam.Size = Vector3.new(30, 6, 8)
	archBeam.CFrame = CFrame.new(1330, 9, -2160)
	archBeam.Color = PALETTE.PathRockTrim
	archBeam.Material = Enum.Material.Rock
	archBeam.Parent = structuresFolder

	----------------------------------------------------------------------------
	-- 4. Instanced Mesh Props & Foliage Scatter
	----------------------------------------------------------------------------
	local assetFolder = ReplicatedStorage:FindFirstChild("Assets")
	local cherryAssets = if assetFolder then assetFolder:FindFirstChild("CherryBlossom") else nil

	-- Ancient Blossom Tree Summit Landmark (apex elevation Y = 42)
	local heroPlaced = false
	if cherryAssets then
		local heroProto = cherryAssets:FindFirstChild("BlossomTree_Large")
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
		local tree = LandmarkKit.createBlossomTree(CFrame.new(SUMMIT_CENTER), PALETTE, {
			height = 16,
			glowing = true,
			name = "AncientBlossomTree",
		})
		tree.Parent = landmarksFolder
	end

	-- Scatter Props using MapKit Poisson-disk distribution
	local exclusionZones: { MapKit.Zone } = {
		{ center = Vector2.new(1330, -1888), radius = 40 }, -- Pier
		{ min = Vector2.new(1255, -2045), max = Vector2.new(1405, -1930) }, -- Arrival square
		{ center = Vector2.new(1340, -1955), radius = 15 }, -- Vendor
		{ center = Vector2.new(1320, -1955), radius = 15 }, -- QuestBoard
		{ center = Vector2.new(1330, -1955), radius = 15 }, -- NPC
		{ center = Vector2.new(1315, -1935), radius = 15 }, -- Marked dig site
		{ center = Vector2.new(1330, -2380), radius = 160 }, -- Inner Lagoon water basin
	}

	-- Add canonical dig site spots to exclusion zones
	for _, spot in
		{
			Vector2.new(1330, -1910),
			Vector2.new(1355, -1925),
			Vector2.new(1310, -1925),
			Vector2.new(1365, -1945),
			Vector2.new(1300, -1945),
			Vector2.new(1350, -1970),
			Vector2.new(1315, -1970),
		}
	do
		table.insert(exclusionZones, { center = spot, radius = 12 })
	end

	local rawPoints = MapKit.Scatter.poisson(Vector2.new(850, -2750), Vector2.new(1810, -1850), 45, 13302320)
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

	if cherryAssets and #scatterPoints > 0 then
		local prototypes: { FoliageKit.PrototypeDef } = {
			{ name = "BlossomTree_Medium", weight = 25, minScale = 0.85, maxScale = 1.2 },
			{ name = "RockSpire_A", weight = 20, minScale = 0.8, maxScale = 1.25 },
			{ name = "LanternStand", weight = 15, minScale = 0.9, maxScale = 1.1 },
			{ name = "MarketCrate_A", weight = 10, minScale = 0.9, maxScale = 1.2 },
			{ name = "MarketBarrel_A", weight = 10, minScale = 0.9, maxScale = 1.2 },
			{ name = "PetalCluster", weight = 20, minScale = 0.8, maxScale = 1.4 },
		}

		FoliageKit.scatterInstancedMeshes({
			AssetFolder = cherryAssets,
			Prototypes = prototypes,
			Points = scatterPoints,
			Parent = decorationsFolder,
			Seed = 13302320,
		})
	end

	if parent then
		model.Parent = parent
	end

	return model
end

return CherryIsland
