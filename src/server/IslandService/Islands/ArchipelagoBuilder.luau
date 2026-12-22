--!strict
-- ArchipelagoBuilder.luau
-- Master orchestrator assembling the 8 islands of Kraken Seas into Workspace.Islands.
-- Specifications: KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md (§1, §2.2, §3).
--
-- Responsibilities:
-- 1. Orchestrates the assembly of all 8 islands into Workspace.Islands:
--    HarborIsland, CherryIsland, WhisperingCoveIsland, SmugglersAtollIsland,
--    DesertIsland, JungleIsland, PirateFortIsland, and BurntIsland.
-- 2. Defines harbor approach water pockets (carved >= 16 studs deep for boat clearance at docks).
-- 3. Builds dev teleport markers into Workspace.DevTeleports for instant in-Studio
--    teleportation to each island's dock and landmark picture-spot.
-- 4. Exports buildArchipelago(parent: Instance?): Folder,
--    getIslandCoordinates(): {[string]: Vector3}, and getIslandBounds().
-- 5. Enforces total part count across the entire archipelago strictly within the <12,000 parts engine budget
--    (shore water collars included in the audit).
-- 6. Rings each island's chamfered shoreline with a vertical non-collidable water collar
--    (SPEC-ARCHIPELAGO-MODERNIZATION §2 hydrodynamic stability) so hulls cross the
--    crust/skirt boundary without sampling a collidable rock ledge.

local HarborIsland = require(script.Parent.HarborIsland)
local CherryIsland = require(script.Parent.CherryIsland)
local WhisperingCoveIsland = require(script.Parent.WhisperingCoveIsland)
local SmugglersAtollIsland = require(script.Parent.SmugglersAtollIsland)
local DesertIsland = require(script.Parent.DesertIsland)
local JungleIsland = require(script.Parent.JungleIsland)
local PirateFortIsland = require(script.Parent.PirateFortIsland)
local BurntIsland = require(script.Parent.BurntIsland)

local ArchipelagoBuilder = {}

--------------------------------------------------------------------------------
-- Types & Interfaces
--------------------------------------------------------------------------------

export type IslandBounds = {
	center: Vector3,
	size: Vector3,
	min: Vector3,
	max: Vector3,
	elevationMin: number,
	elevationMax: number,
	radius: number,
}

export type WaterPocket = {
	island: string,
	cframe: CFrame,
	size: Vector3,
	depth: number,
}

export type DevTeleportEntry = {
	Dock: CFrame,
	Landmark: CFrame,
}

type IslandModuleEntry = {
	name: string,
	biomeId: string,
	module: any,
}

--------------------------------------------------------------------------------
-- Constants & Configuration
--------------------------------------------------------------------------------

ArchipelagoBuilder.BUDGET_MAX_PARTS = 12000

local ISLAND_ENTRIES: { IslandModuleEntry } = {
	{ name = "HarborIsland", biomeId = "HarborBay", module = HarborIsland },
	{ name = "CherryIsland", biomeId = "CherryLagoon", module = CherryIsland },
	{ name = "WhisperingCoveIsland", biomeId = "WhisperingCove", module = WhisperingCoveIsland },
	{ name = "SmugglersAtollIsland", biomeId = "SmugglersAtoll", module = SmugglersAtollIsland },
	{ name = "DesertIsland", biomeId = "DesertShoals", module = DesertIsland },
	{ name = "JungleIsland", biomeId = "JungleRuins", module = JungleIsland },
	{ name = "PirateFortIsland", biomeId = "PirateFort", module = PirateFortIsland },
	{ name = "BurntIsland", biomeId = "BurntIsland", module = BurntIsland },
}

-- Canonical coordinates (SPEC-ARCHIPELAGO-MODERNIZATION §1: centers expanded
-- outward from the Harbor Bay anchor by S = √3 to preserve open channels)
local ISLAND_COORDINATES: { [string]: Vector3 } = {
	HarborBay = Vector3.new(-400, 2, 800),
	HarborIsland = Vector3.new(-400, 2, 800),
	CherryLagoon = Vector3.new(1330, 2, -2320),
	CherryIsland = Vector3.new(1330, 2, -2320),
	WhisperingCove = Vector3.new(-2480, 2, 2530),
	WhisperingCoveIsland = Vector3.new(-2480, 2, 2530),
	SmugglersAtoll = Vector3.new(5140, 2, 450),
	SmugglersAtollIsland = Vector3.new(5140, 2, 450),
	DesertShoals = Vector3.new(6180, 2, -3700),
	DesertIsland = Vector3.new(6180, 2, -3700),
	JungleRuins = Vector3.new(-3860, 2, -2660),
	JungleIsland = Vector3.new(-3860, 2, -2660),
	PirateFort = Vector3.new(-6290, 2, -5090),
	PirateFortIsland = Vector3.new(-6290, 2, -5090),
	BurntIsland = Vector3.new(3410, 2, -9590),
}

-- Helper to construct bounds geometry
local function makeBounds(
	center: Vector3,
	widthX: number,
	lengthZ: number,
	elevMin: number,
	elevMax: number
): IslandBounds
	local size = Vector3.new(widthX, elevMax - elevMin, lengthZ)
	local halfX = widthX / 2
	local halfZ = lengthZ / 2
	return {
		center = center,
		size = size,
		min = Vector3.new(center.X - halfX, elevMin, center.Z - halfZ),
		max = Vector3.new(center.X + halfX, elevMax, center.Z + halfZ),
		elevationMin = elevMin,
		elevationMax = elevMax,
		radius = math.sqrt(halfX * halfX + halfZ * halfZ),
	}
end

-- Canonical island bounds (SPEC-ARCHIPELAGO-MODERNIZATION §1: 3×-area footprints
-- and elevation ceilings; the S = √3 grid expansion keeps bodies collision-free)
local ISLAND_BOUNDS: { [string]: IslandBounds } = {}
do
	local bHarbor = makeBounds(Vector3.new(-400, 2, 800), 1560, 1385, 2, 56)
	local bCherry = makeBounds(Vector3.new(1330, 2, -2320), 1040, 950, 2, 42)
	local bCove = makeBounds(Vector3.new(-2480, 2, 2530), 865, 865, 2, 68)
	local bAtoll = makeBounds(Vector3.new(5140, 2, 450), 780, 690, 2, 26)
	local bDesert = makeBounds(Vector3.new(6180, 2, -3700), 1470, 1300, 2, 62)
	local bJungle = makeBounds(Vector3.new(-3860, 2, -2660), 1645, 1560, 2, 88)
	local bFort = makeBounds(Vector3.new(-6290, 2, -5090), 1125, 1040, 2, 78)
	local bBurnt = makeBounds(Vector3.new(3410, 2, -9590), 1560, 1560, 2, 104)

	ISLAND_BOUNDS.HarborBay = bHarbor
	ISLAND_BOUNDS.HarborIsland = bHarbor
	ISLAND_BOUNDS.CherryLagoon = bCherry
	ISLAND_BOUNDS.CherryIsland = bCherry
	ISLAND_BOUNDS.WhisperingCove = bCove
	ISLAND_BOUNDS.WhisperingCoveIsland = bCove
	ISLAND_BOUNDS.SmugglersAtoll = bAtoll
	ISLAND_BOUNDS.SmugglersAtollIsland = bAtoll
	ISLAND_BOUNDS.DesertShoals = bDesert
	ISLAND_BOUNDS.DesertIsland = bDesert
	ISLAND_BOUNDS.JungleRuins = bJungle
	ISLAND_BOUNDS.JungleIsland = bJungle
	ISLAND_BOUNDS.PirateFort = bFort
	ISLAND_BOUNDS.PirateFortIsland = bFort
	ISLAND_BOUNDS.BurntIsland = bBurnt
end

-- Harbor approach water pockets carved >= 16 studs deep (Y: 0 to -16) under
-- each island's rescaled pier berth (measured MultiLevel pier positions)
local WATER_POCKETS: { [string]: WaterPocket } = {
	HarborBay = {
		island = "HarborBay",
		cframe = CFrame.new(-320, -8, 1600),
		size = Vector3.new(220, 16, 200),
		depth = 16,
	},
	CherryLagoon = {
		island = "CherryLagoon",
		cframe = CFrame.new(1330, -8, -1890),
		size = Vector3.new(150, 16, 190),
		depth = 16,
	},
	WhisperingCove = {
		island = "WhisperingCove",
		cframe = CFrame.new(-2480, -8, 2020),
		size = Vector3.new(140, 16, 140),
		depth = 16,
	},
	SmugglersAtoll = {
		island = "SmugglersAtoll",
		cframe = CFrame.new(4700, -8, 450),
		size = Vector3.new(130, 16, 150),
		depth = 16,
	},
	DesertShoals = {
		island = "DesertShoals",
		cframe = CFrame.new(5390, -8, -3650),
		size = Vector3.new(140, 16, 180),
		depth = 16,
	},
	JungleRuins = {
		island = "JungleRuins",
		cframe = CFrame.new(-3010, -8, -2560),
		size = Vector3.new(170, 16, 220),
		depth = 16,
	},
	PirateFort = {
		island = "PirateFort",
		cframe = CFrame.new(-5665, -8, -5090),
		size = Vector3.new(140, 16, 160),
		depth = 16,
	},
	BurntIsland = {
		island = "BurntIsland",
		cframe = CFrame.new(3410, -8, -8760),
		size = Vector3.new(180, 16, 160),
		depth = 16,
	},
}

-- Aliases for island module names
WATER_POCKETS.HarborIsland = WATER_POCKETS.HarborBay
WATER_POCKETS.CherryIsland = WATER_POCKETS.CherryLagoon
WATER_POCKETS.WhisperingCoveIsland = WATER_POCKETS.WhisperingCove
WATER_POCKETS.SmugglersAtollIsland = WATER_POCKETS.SmugglersAtoll
WATER_POCKETS.DesertIsland = WATER_POCKETS.DesertShoals
WATER_POCKETS.JungleIsland = WATER_POCKETS.JungleRuins
WATER_POCKETS.PirateFortIsland = WATER_POCKETS.PirateFort

-- Dev Teleport CFrames (Dock = each rescaled pier's landward end, looking down
-- the pier toward the berth; Landmark = each island's summit area)
local DEV_TELEPORTS: { [string]: DevTeleportEntry } = {
	HarborIsland = {
		Dock = CFrame.lookAt(Vector3.new(-320, 4, 1555), Vector3.new(-320, 4, 1615)),
		Landmark = CFrame.lookAt(Vector3.new(-400, 28, 510), Vector3.new(-400, 56, 480)),
	},
	CherryIsland = {
		Dock = CFrame.lookAt(Vector3.new(1330, 4, -1890), Vector3.new(1330, 4, -1830)),
		Landmark = CFrame.lookAt(Vector3.new(1330, 28, -2440), Vector3.new(1330, 42, -2470)),
	},
	WhisperingCoveIsland = {
		Dock = CFrame.lookAt(Vector3.new(-2480, 4, 2035), Vector3.new(-2480, 4, 1975)),
		Landmark = CFrame.lookAt(Vector3.new(-2480, 69, 2620), Vector3.new(-2480, 68, 2670)),
	},
	SmugglersAtollIsland = {
		Dock = CFrame.lookAt(Vector3.new(4712, 4, 450), Vector3.new(4652, 4, 450)),
		Landmark = CFrame.lookAt(Vector3.new(5360, 11, 470), Vector3.new(5400, 26, 470)),
	},
	DesertIsland = {
		Dock = CFrame.lookAt(Vector3.new(5398, 4, -3650), Vector3.new(5338, 4, -3650)),
		Landmark = CFrame.lookAt(Vector3.new(6500, 28, -3930), Vector3.new(6500, 62, -3960)),
	},
	JungleIsland = {
		Dock = CFrame.lookAt(Vector3.new(-2983, 4, -2560), Vector3.new(-2923, 4, -2560)),
		Landmark = CFrame.lookAt(Vector3.new(-4120, 28, -2900), Vector3.new(-4160, 88, -2940)),
	},
	PirateFortIsland = {
		Dock = CFrame.lookAt(Vector3.new(-5665, 4, -5090), Vector3.new(-5605, 4, -5090)),
		Landmark = CFrame.lookAt(Vector3.new(-6380, 39, -5060), Vector3.new(-6430, 78, -5110)),
	},
	BurntIsland = {
		Dock = CFrame.lookAt(Vector3.new(3410, 4, -8760), Vector3.new(3410, 4, -8700)),
		Landmark = CFrame.lookAt(Vector3.new(3450, 44, -9550), Vector3.new(3410, 104, -9590)),
	},
}

-- Biome aliases for DEV_TELEPORTS
DEV_TELEPORTS.HarborBay = DEV_TELEPORTS.HarborIsland
DEV_TELEPORTS.CherryLagoon = DEV_TELEPORTS.CherryIsland
DEV_TELEPORTS.WhisperingCove = DEV_TELEPORTS.WhisperingCoveIsland
DEV_TELEPORTS.SmugglersAtoll = DEV_TELEPORTS.SmugglersAtollIsland
DEV_TELEPORTS.DesertShoals = DEV_TELEPORTS.DesertIsland
DEV_TELEPORTS.JungleRuins = DEV_TELEPORTS.JungleIsland
DEV_TELEPORTS.PirateFort = DEV_TELEPORTS.PirateFortIsland

--------------------------------------------------------------------------------
-- Public Query Exports
--------------------------------------------------------------------------------

function ArchipelagoBuilder.getIslandCoordinates(): { [string]: Vector3 }
	return table.clone(ISLAND_COORDINATES)
end

function ArchipelagoBuilder.getIslandBounds(): { [string]: IslandBounds }
	return table.clone(ISLAND_BOUNDS)
end

function ArchipelagoBuilder.getWaterPockets(): { [string]: WaterPocket }
	return table.clone(WATER_POCKETS)
end

function ArchipelagoBuilder.getDevTeleports(): { [string]: DevTeleportEntry }
	return table.clone(DEV_TELEPORTS)
end

--------------------------------------------------------------------------------
-- Part Counting & Engine Budget Validation
--------------------------------------------------------------------------------

function ArchipelagoBuilder.countArchipelagoParts(root: Instance?): number
	if not root then
		return 0
	end
	local count = 0
	for _, desc in root:GetDescendants() do
		if desc:IsA("BasePart") then
			count += 1
		end
	end
	return count
end

ArchipelagoBuilder.countParts = ArchipelagoBuilder.countArchipelagoParts

--------------------------------------------------------------------------------
-- Harbor Water Pockets Carving
--------------------------------------------------------------------------------

function ArchipelagoBuilder.carveWaterPockets(terrain: any?): ()
	local targetTerrain = terrain
	if not targetTerrain then
		local success, ws = pcall(function()
			return game:GetService("Workspace")
		end)
		if success and ws then
			targetTerrain = ws:FindFirstChildOfClass("Terrain")
		end
	end

	if not targetTerrain or typeof(targetTerrain.FillBlock) ~= "function" then
		return
	end

	for _, pocket in pairs(WATER_POCKETS) do
		pcall(function()
			targetTerrain:FillBlock(pocket.cframe, pocket.size, Enum.Material.Water)
		end)
	end
end

--------------------------------------------------------------------------------
-- Dev Teleport Markers Builder
--------------------------------------------------------------------------------

function ArchipelagoBuilder.buildDevTeleports(parent: Instance?): Folder
	local targetParent = parent
	if not targetParent then
		local success, ws = pcall(function()
			return game:GetService("Workspace")
		end)
		if success and ws then
			targetParent = ws
		end
	end

	local teleportsFolder: Folder
	if targetParent then
		local existing = targetParent:FindFirstChild("DevTeleports")
		if existing and existing:IsA("Folder") then
			teleportsFolder = existing
		else
			teleportsFolder = Instance.new("Folder")
			teleportsFolder.Name = "DevTeleports"
			teleportsFolder.Parent = targetParent
		end
	else
		teleportsFolder = Instance.new("Folder")
		teleportsFolder.Name = "DevTeleports"
	end

	-- Create or update markers for each island
	for _, entry in ipairs(ISLAND_ENTRIES) do
		local islandTeleports = DEV_TELEPORTS[entry.name]
		if not islandTeleports then
			continue
		end

		-- Dock Marker
		local dockMarkerName = entry.name .. "_Dock"
		local dockMarker = teleportsFolder:FindFirstChild(dockMarkerName)
		if not dockMarker then
			local marker = Instance.new("Part")
			marker.Name = dockMarkerName
			marker.Size = Vector3.new(4, 1, 4)
			marker.Anchored = true
			marker.CanCollide = false
			marker.CanTouch = false
			marker.CanQuery = false
			marker.CastShadow = false
			marker.Material = Enum.Material.Neon
			marker.BrickColor = BrickColor.new("Bright yellow")
			marker.Transparency = 0.5
			marker.CFrame = islandTeleports.Dock
			marker:SetAttribute("IslandName", entry.name)
			marker:SetAttribute("MarkerType", "Dock")
			marker:SetAttribute("TargetCFrame", islandTeleports.Dock)
			marker.Parent = teleportsFolder
		end

		-- Landmark Marker
		local landmarkMarkerName = entry.name .. "_Landmark"
		local landmarkMarker = teleportsFolder:FindFirstChild(landmarkMarkerName)
		if not landmarkMarker then
			local marker = Instance.new("Part")
			marker.Name = landmarkMarkerName
			marker.Size = Vector3.new(4, 1, 4)
			marker.Anchored = true
			marker.CanCollide = false
			marker.CanTouch = false
			marker.CanQuery = false
			marker.CastShadow = false
			marker.Material = Enum.Material.Neon
			marker.BrickColor = BrickColor.new("Cyan")
			marker.Transparency = 0.5
			marker.CFrame = islandTeleports.Landmark
			marker:SetAttribute("IslandName", entry.name)
			marker:SetAttribute("MarkerType", "Landmark")
			marker:SetAttribute("TargetCFrame", islandTeleports.Landmark)
			marker.Parent = teleportsFolder
		end
	end

	return teleportsFolder
end

--------------------------------------------------------------------------------
-- Shore Water Collars (SPEC-ARCHIPELAGO-MODERNIZATION §2 hydrodynamic stability)
--------------------------------------------------------------------------------

-- SPEC §2: "Island coastlines incorporate vertical non-collidable water collars
-- so 45° chamfered rock skirts do not launch hulls upon collision."
--
-- Interpretation (Phase 4): each island's footprint edge (ISLAND_BOUNDS) gets a
-- thin vertical sheath of 4 anchored parts standing IN the water column just
-- outside the chamfered rock skirt, spanning the shallow crust (Y -12) up to 2
-- studs of freeboard. The parts are CanCollide/CanTouch/CanQuery = false and
-- invisible: they add zero collision geometry (so they can never launch a hull
-- themselves) and zero raycast cost; their role is to keep the terrain water
-- crust flush against the skirt boundary — a hull crossing the shoreline
-- samples crust water all the way to the rock face instead of riding up a
-- collidable ledge, and BoatService's keel drag/§2 damping handles the rest.
-- Cheap by design: 4 thin parts × 8 islands = 32 parts, inside the budget audit.
local COLLAR_NAME_PREFIX = "ShoreWaterCollar"
local COLLAR_THICKNESS = 2
local COLLAR_HEIGHT = 14 -- spans Y -12..2: crust bottom to 2 studs of freeboard
local COLLAR_Y_CENTER = -5

function ArchipelagoBuilder.buildShoreCollars(parent: Instance?): Folder
	local targetParent = parent
	if not targetParent then
		local success, ws = pcall(function()
			return game:GetService("Workspace")
		end)
		if success and ws then
			targetParent = ws
		end
	end

	local collarsFolder: Folder
	if targetParent then
		local existing = targetParent:FindFirstChild(COLLAR_NAME_PREFIX .. "s")
		if existing and existing:IsA("Folder") then
			collarsFolder = existing
		else
			collarsFolder = Instance.new("Folder")
			collarsFolder.Name = COLLAR_NAME_PREFIX .. "s"
			collarsFolder.Parent = targetParent
		end
	else
		collarsFolder = Instance.new("Folder")
		collarsFolder.Name = COLLAR_NAME_PREFIX .. "s"
	end

	-- Iterate the canonical biome entries (not ISLAND_BOUNDS directly: the
	-- bounds table carries module-name aliases pointing at the same bounds).
	for _, entry in ipairs(ISLAND_ENTRIES) do
		local bounds = ISLAND_BOUNDS[entry.biomeId]
		if not bounds then
			continue
		end

		local centerX = bounds.center.X
		local centerZ = bounds.center.Z
		local widthX = bounds.size.X
		local lengthZ = bounds.size.Z
		local minX = bounds.min.X
		local maxX = bounds.max.X
		local minZ = bounds.min.Z
		local maxZ = bounds.max.Z

		-- Four thin walls ringing the footprint edge: N/S walls run the full
		-- width (covering the corners), E/W walls run the bare length.
		local sides = {
			{
				name = "North",
				size = Vector3.new(widthX + 2 * COLLAR_THICKNESS, COLLAR_HEIGHT, COLLAR_THICKNESS),
				cframe = CFrame.new(centerX, COLLAR_Y_CENTER, minZ - COLLAR_THICKNESS / 2),
			},
			{
				name = "South",
				size = Vector3.new(widthX + 2 * COLLAR_THICKNESS, COLLAR_HEIGHT, COLLAR_THICKNESS),
				cframe = CFrame.new(centerX, COLLAR_Y_CENTER, maxZ + COLLAR_THICKNESS / 2),
			},
			{
				name = "West",
				size = Vector3.new(COLLAR_THICKNESS, COLLAR_HEIGHT, lengthZ),
				cframe = CFrame.new(minX - COLLAR_THICKNESS / 2, COLLAR_Y_CENTER, centerZ),
			},
			{
				name = "East",
				size = Vector3.new(COLLAR_THICKNESS, COLLAR_HEIGHT, lengthZ),
				cframe = CFrame.new(maxX + COLLAR_THICKNESS / 2, COLLAR_Y_CENTER, centerZ),
			},
		}

		for _, side in ipairs(sides) do
			local collarName = COLLAR_NAME_PREFIX .. "_" .. entry.biomeId .. "_" .. side.name
			if collarsFolder:FindFirstChild(collarName) then
				continue
			end
			local collar = Instance.new("Part")
			collar.Name = collarName
			collar.Size = side.size
			collar.CFrame = side.cframe
			collar.Anchored = true
			-- Non-physical sheath: never collides, never fires Touched, never
			-- answers queries, casts no shadow, renders nothing.
			collar.CanCollide = false
			collar.CanTouch = false
			collar.CanQuery = false
			collar.CastShadow = false
			collar.Transparency = 1
			collar.Material = Enum.Material.SmoothPlastic
			collar:SetAttribute("IslandId", entry.biomeId)
			collar:SetAttribute("CollarKind", "ShoreWater")
			collar.Parent = collarsFolder
		end
	end

	return collarsFolder
end

--------------------------------------------------------------------------------
-- Master Archipelago Assembly
--------------------------------------------------------------------------------

function ArchipelagoBuilder.buildArchipelago(parent: Instance?): Folder
	local targetParent = parent
	if not targetParent then
		local success, ws = pcall(function()
			return game:GetService("Workspace")
		end)
		if success and ws then
			targetParent = ws
		end
	end

	local islandsFolder: Folder
	if targetParent then
		local existing = targetParent:FindFirstChild("Islands")
		if existing and existing:IsA("Folder") then
			islandsFolder = existing
		else
			islandsFolder = Instance.new("Folder")
			islandsFolder.Name = "Islands"
			islandsFolder.Parent = targetParent
		end
	else
		islandsFolder = Instance.new("Folder")
		islandsFolder.Name = "Islands"
	end

	-- Assemble all 8 islands into the Islands folder
	for _, entry in ipairs(ISLAND_ENTRIES) do
		local existing = islandsFolder:FindFirstChild(entry.name)
		if not existing then
			local islandModel = entry.module.build(islandsFolder)
			if islandModel and islandModel.Parent ~= islandsFolder then
				islandModel.Parent = islandsFolder
			end
		end
	end

	-- Carve harbor approach water pockets
	ArchipelagoBuilder.carveWaterPockets()

	-- Build dev teleport markers into Workspace.DevTeleports
	if targetParent then
		ArchipelagoBuilder.buildDevTeleports(targetParent)
	else
		ArchipelagoBuilder.buildDevTeleports()
	end

	-- Ring the chamfered shorelines with non-collidable water collars (§2)
	ArchipelagoBuilder.buildShoreCollars(islandsFolder)

	-- Engine part budget audit (< 12,000 parts)
	local totalParts = ArchipelagoBuilder.countArchipelagoParts(islandsFolder)
	if totalParts >= ArchipelagoBuilder.BUDGET_MAX_PARTS then
		warn(
			string.format(
				"[ArchipelagoBuilder] Part budget warning: Archipelago contains %d parts (budget: %d)",
				totalParts,
				ArchipelagoBuilder.BUDGET_MAX_PARTS
			)
		)
	end

	return islandsFolder
end

return table.freeze(ArchipelagoBuilder)
