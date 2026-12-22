--!strict
-- Islands.spec.luau
-- TestEZ specification validating all 8 Phase 2 Island Builders,
-- ArchipelagoBuilder master orchestrator, and AtmosphereController.
-- Specifications: 00-Docs/KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md (§1, §2.2, §3.2, §3.4).

return function()
	local Islands = TestShared.Islands
	local AtmosphereController = TestShared.AtmosphereController
	local Roblox = TestShared.Roblox
	local Vector3 = Roblox.Vector3
	local Instance = Roblox.Instance

	local HarborIsland = Islands.HarborIsland
	local CherryIsland = Islands.CherryIsland
	local WhisperingCoveIsland = Islands.WhisperingCoveIsland
	local SmugglersAtollIsland = Islands.SmugglersAtollIsland
	local DesertIsland = Islands.DesertIsland
	local JungleIsland = Islands.JungleIsland
	local PirateFortIsland = Islands.PirateFortIsland
	local BurntIsland = Islands.BurntIsland
	local ArchipelagoBuilder = Islands.ArchipelagoBuilder

	-- SPEC-ARCHIPELAGO-MODERNIZATION §1: centers expanded outward from the
	-- Harbor Bay anchor by S = √3 ≈ 1.732, 3×-area footprints, elevated
	-- ceilings. dockCheckCenter sits in the open approach lane just past each
	-- rescaled pier's berths (over the dredged WATER_POCKETS water).
	local ISLAND_SPECS = {
		{
			id = "HarborBay",
			name = "HarborIsland",
			module = HarborIsland,
			expectedCoord = Vector3.new(-400, 2, 800),
			expectedFootprint = Roblox.Vector2.new(1560, 1385),
			expectedElevation = Roblox.Vector2.new(2, 56),
			dockApproachDir = Vector3.new(0, 0, 1),
			dockCheckCenter = Vector3.new(-320, 4, 1640),
		},
		{
			id = "CherryLagoon",
			name = "CherryIsland",
			module = CherryIsland,
			expectedCoord = Vector3.new(1330, 2, -2320),
			expectedFootprint = Roblox.Vector2.new(1040, 950),
			expectedElevation = Roblox.Vector2.new(2, 42),
			dockApproachDir = Vector3.new(0, 0, 1),
			dockCheckCenter = Vector3.new(1330, 4, -1815),
		},
		{
			id = "WhisperingCove",
			name = "WhisperingCoveIsland",
			module = WhisperingCoveIsland,
			expectedCoord = Vector3.new(-2480, 2, 2530),
			expectedFootprint = Roblox.Vector2.new(865, 865),
			expectedElevation = Roblox.Vector2.new(2, 68),
			dockApproachDir = Vector3.new(0, 0, -1),
			dockCheckCenter = Vector3.new(-2480, 4, 1975),
		},
		{
			id = "SmugglersAtoll",
			name = "SmugglersAtollIsland",
			module = SmugglersAtollIsland,
			expectedCoord = Vector3.new(5140, 2, 450),
			expectedFootprint = Roblox.Vector2.new(780, 690),
			expectedElevation = Roblox.Vector2.new(2, 26),
			dockApproachDir = Vector3.new(-1, 0, 0),
			dockCheckCenter = Vector3.new(4645, 4, 450),
		},
		{
			id = "DesertShoals",
			name = "DesertIsland",
			module = DesertIsland,
			expectedCoord = Vector3.new(6180, 2, -3700),
			expectedFootprint = Roblox.Vector2.new(1470, 1300),
			expectedElevation = Roblox.Vector2.new(2, 62),
			dockApproachDir = Vector3.new(-1, 0, 0),
			dockCheckCenter = Vector3.new(5320, 4, -3650),
		},
		{
			id = "JungleRuins",
			name = "JungleIsland",
			module = JungleIsland,
			expectedCoord = Vector3.new(-3860, 2, -2660),
			expectedFootprint = Roblox.Vector2.new(1645, 1560),
			expectedElevation = Roblox.Vector2.new(2, 88),
			dockApproachDir = Vector3.new(1, 0, 0),
			dockCheckCenter = Vector3.new(-2890, 4, -2560),
		},
		{
			id = "PirateFort",
			name = "PirateFortIsland",
			module = PirateFortIsland,
			expectedCoord = Vector3.new(-6290, 2, -5090),
			expectedFootprint = Roblox.Vector2.new(1125, 1040),
			expectedElevation = Roblox.Vector2.new(2, 78),
			dockApproachDir = Vector3.new(1, 0, 0),
			dockCheckCenter = Vector3.new(-5580, 4, -5090),
		},
		{
			id = "BurntIsland",
			name = "BurntIsland",
			module = BurntIsland,
			expectedCoord = Vector3.new(3410, 2, -9590),
			expectedFootprint = Roblox.Vector2.new(1560, 1560),
			expectedElevation = Roblox.Vector2.new(2, 104),
			dockApproachDir = Vector3.new(0, 0, 1),
			dockCheckCenter = Vector3.new(3410, 4, -8660),
		},
	}

	local function assertAllDescendantsAnchored(container: any)
		for _, desc in container:GetDescendants() do
			if desc:IsA("BasePart") then
				expect(desc.Anchored).to.equal(true)
			end
		end
	end

	--------------------------------------------------------------------------------
	-- 1. Island Builders & Anchored Models
	--------------------------------------------------------------------------------

	describe("Island Builders", function()
		it("exports build() as a factory function on all 8 islands", function()
			for _, spec in ISLAND_SPECS do
				expect(typeof(spec.module.build)).to.equal("function")
			end
		end)

		it("builds anchored Models for all 8 islands with correct names", function()
			for _, spec in ISLAND_SPECS do
				local islandModel = spec.module.build(nil)
				expect(islandModel).to.be.ok()
				expect(islandModel:IsA("Model")).to.equal(true)
				expect(islandModel.Name).to.equal(spec.name)

				local partCount = 0
				for _, desc in islandModel:GetDescendants() do
					if desc:IsA("BasePart") then
						partCount += 1
						expect(desc.Anchored).to.equal(true)
					end
				end
				expect(partCount > 50).to.equal(true)
			end
		end)

		it("enforces Fisch aesthetic non-colliding flags on small decor", function()
			for _, spec in ISLAND_SPECS do
				local islandModel = spec.module.build(nil)
				local decorativeCount = 0
				for _, desc in islandModel:GetDescendants() do
					if
						desc:IsA("BasePart")
						and desc.CastShadow == false
						and desc.CanCollide == false
						and desc.CanTouch == false
						and desc.CanQuery == false
					then
						decorativeCount += 1
					end
				end
				expect(decorativeCount > 0).to.equal(true)
			end
		end)
	end)

	--------------------------------------------------------------------------------
	-- 2. Coordinates, Elevations & Footprints (§2.2)
	--------------------------------------------------------------------------------

	describe("Geography & Nautical Coordinates (§2.2)", function()
		it("exports matching coordinates, footprints, and elevation ranges on every island module", function()
			for _, spec in ISLAND_SPECS do
				local coord = spec.module.COORDINATES
				local footprint = spec.module.FOOTPRINT
				local elev = spec.module.ELEVATION_RANGE

				expect(coord).to.be.ok()
				expect(coord.X).to.equal(spec.expectedCoord.X)
				expect(coord.Z).to.equal(spec.expectedCoord.Z)

				expect(footprint).to.be.ok()
				expect(footprint.X).to.equal(spec.expectedFootprint.X)
				expect(footprint.Y).to.equal(spec.expectedFootprint.Y)

				expect(elev).to.be.ok()
				expect(elev.X).to.equal(spec.expectedElevation.X)
				expect(elev.Y).to.equal(spec.expectedElevation.Y)
			end
		end)

		it("ArchipelagoBuilder.getIslandCoordinates() carries all 8 canonical coordinates", function()
			local coords = ArchipelagoBuilder.getIslandCoordinates()
			for _, spec in ISLAND_SPECS do
				local islandPos = coords[spec.name] or coords[spec.id]
				expect(islandPos).to.be.ok()
				expect(islandPos.X).to.equal(spec.expectedCoord.X)
				expect(islandPos.Z).to.equal(spec.expectedCoord.Z)
			end
		end)

		it("ArchipelagoBuilder.getIslandBounds() defines bounding boxes matching §2.2 footprints", function()
			local bounds = ArchipelagoBuilder.getIslandBounds()
			for _, spec in ISLAND_SPECS do
				local b = bounds[spec.name] or bounds[spec.id]
				expect(b).to.be.ok()
				expect(b.center.X).to.equal(spec.expectedCoord.X)
				expect(b.center.Z).to.equal(spec.expectedCoord.Z)
				expect(b.size.X).to.equal(spec.expectedFootprint.X)
				expect(b.size.Z).to.equal(spec.expectedFootprint.Y)
				expect(b.elevationMin).to.equal(spec.expectedElevation.X)
				expect(b.elevationMax).to.equal(spec.expectedElevation.Y)
			end
		end)

		it("places island parts centered around nautical coordinates", function()
			for _, spec in ISLAND_SPECS do
				local islandModel = spec.module.build(nil)
				local minX, maxX = math.huge, -math.huge
				local minZ, maxZ = math.huge, -math.huge
				local maxY = -math.huge

				for _, desc in islandModel:GetDescendants() do
					if desc:IsA("BasePart") then
						local pos = desc.CFrame.Position
						if pos.X < minX then
							minX = pos.X
						end
						if pos.X > maxX then
							maxX = pos.X
						end
						if pos.Z < minZ then
							minZ = pos.Z
						end
						if pos.Z > maxZ then
							maxZ = pos.Z
						end
						if pos.Y > maxY then
							maxY = pos.Y
						end
					end
				end

				local centerX = (minX + maxX) / 2
				local centerZ = (minZ + maxZ) / 2

				-- Check that the geometric center is within 100 studs of canonical island center
				expect(math.abs(centerX - spec.expectedCoord.X) < 100).to.equal(true)
				expect(math.abs(centerZ - spec.expectedCoord.Z) < 100).to.equal(true)

				-- Check that peak elevation reaches into the island's elevation profile
				expect(maxY >= spec.expectedElevation.X).to.equal(true)
			end
		end)

		it("enforces 4-stud voxel grid alignment on all 8 islands", function()
			for _, spec in ISLAND_SPECS do
				local vb = spec.module.VOXEL_BOUNDS
				expect(vb).to.be.ok()
				expect(vb.x0 % 4).to.equal(0)
				expect(vb.z0 % 4).to.equal(0)
				expect(vb.x1 % 4).to.equal(0)
				expect(vb.z1 % 4).to.equal(0)
				expect(vb.y0 % 4).to.equal(0)
				expect(vb.y1 % 4).to.equal(0)
				expect((vb.x1 - vb.x0) % 4).to.equal(0)
				expect((vb.z1 - vb.z0) % 4).to.equal(0)
				expect((vb.y1 - vb.y0) % 4).to.equal(0)
				expect(vb.x1 > vb.x0).to.equal(true)
				expect(vb.z1 > vb.z0).to.equal(true)
				expect(vb.y1 > vb.y0).to.equal(true)
			end
		end)
	end)

	--------------------------------------------------------------------------------
	-- 3. Dock Clearances & Water Pockets
	--------------------------------------------------------------------------------

	describe("Dock Clearance & Water Pockets", function()
		it("provides standardized dock piers with MooringNode on every island", function()
			for _, spec in ISLAND_SPECS do
				local islandModel = spec.module.build(nil)
				local pierFound = false
				local mooringNodeFound = false

				for _, desc in islandModel:GetDescendants() do
					if desc:IsA("Model") and (desc.Name:find("Pier") or desc.Name:find("Dock")) then
						pierFound = true
					end
					if desc:IsA("Attachment") and desc.Name == "MooringNode" then
						mooringNodeFound = true
					end
				end

				expect(pierFound).to.equal(true)
				expect(mooringNodeFound).to.equal(true)
			end
		end)

		it("defines harbor approach water pockets carved >= 8 studs deep for all 8 islands", function()
			local pockets = ArchipelagoBuilder.getWaterPockets()
			for _, spec in ISLAND_SPECS do
				local pocket = pockets[spec.name] or pockets[spec.id]
				expect(pocket).to.be.ok()
				-- SPEC-ARCHIPELAGO-MODERNIZATION §4 item 2: dredged berths are
				-- >= 16 studs deep so deep-keel vessels clear the dock lane.
				expect(pocket.depth >= 16).to.equal(true)
				expect(pocket.size.Y >= 16).to.equal(true)
				-- Every pocket is >= 100 studs across on both horizontal axes.
				expect(pocket.size.X >= 100).to.equal(true)
				expect(pocket.size.Z >= 100).to.equal(true)
			end
		end)

		it("enforces the 60-stud clearance law in front of docks (zero tall obstructions)", function()
			for _, spec in ISLAND_SPECS do
				local islandModel = spec.module.build(nil)
				local checkCenter = spec.dockCheckCenter
				local boxHalfWidth = 25
				local boxHalfLength = 25

				-- Look for any tall obstacle (solid cliff, tree trunk, building) protruding above water level
				-- within the 60-stud approach zone directly in front of the dock
				local obstructions = 0
				for _, desc in islandModel:GetDescendants() do
					if desc:IsA("BasePart") then
						local isDockPart = false
						local cur: any = desc
						while cur and cur ~= islandModel do
							if cur:IsA("Model") and (cur.Name:find("Dock") or cur.Name:find("Pier")) then
								isDockPart = true
								break
							end
							cur = cur.Parent
						end

						if not isDockPart then
							local pos = desc.CFrame.Position
							local inX = math.abs(pos.X - checkCenter.X) <= boxHalfWidth
							local inZ = math.abs(pos.Z - checkCenter.Z) <= boxHalfLength
							if inX and inZ and pos.Y > 6 then
								-- Tall part detected in dock approach lane
								obstructions += 1
							end
						end
					end
				end

				expect(obstructions).to.equal(0)
			end
		end)

		it("ArchipelagoBuilder provides DevTeleports for docks and landmarks on all 8 islands", function()
			local teleports = ArchipelagoBuilder.getDevTeleports()
			for _, spec in ISLAND_SPECS do
				local entry = teleports[spec.name] or teleports[spec.id]
				expect(entry).to.be.ok()
				expect(entry.Dock).to.be.ok()
				expect(entry.Landmark).to.be.ok()
			end

			local tempRoot = Instance.new("Folder")
			local folder = ArchipelagoBuilder.buildDevTeleports(tempRoot)
			expect(folder).to.be.ok()
			expect(folder.Name).to.equal("DevTeleports")

			for _, spec in ISLAND_SPECS do
				local dockMarker = folder:FindFirstChild(spec.name .. "_Dock")
				local landmarkMarker = folder:FindFirstChild(spec.name .. "_Landmark")
				expect(dockMarker).to.be.ok()
				expect(landmarkMarker).to.be.ok()
			end
		end)
	end)

	--------------------------------------------------------------------------------
	-- 4. Part Budget Audit (< 12,000 Parts Engine Budget)
	--------------------------------------------------------------------------------

	describe("Archipelago Part Budget Audit", function()
		it("ArchipelagoBuilder.BUDGET_MAX_PARTS is 12,000", function()
			expect(ArchipelagoBuilder.BUDGET_MAX_PARTS).to.equal(12000)
		end)

		it("buildArchipelago assembles all 8 islands into Workspace.Islands under the budget", function()
			local root = Instance.new("Folder")
			local islandsFolder = ArchipelagoBuilder.buildArchipelago(root)
			expect(islandsFolder).to.be.ok()
			expect(islandsFolder.Name).to.equal("Islands")

			for _, spec in ISLAND_SPECS do
				local model = islandsFolder:FindFirstChild(spec.name)
				expect(model).to.be.ok()
				expect(model:IsA("Model")).to.equal(true)
			end

			local totalParts = ArchipelagoBuilder.countArchipelagoParts(islandsFolder)
			expect(totalParts > 500).to.equal(true)
			expect(totalParts < ArchipelagoBuilder.BUDGET_MAX_PARTS).to.equal(true)

			assertAllDescendantsAnchored(islandsFolder)
		end)

		it("rings every shoreline with 4 non-collidable water collars (32 total, SPEC §2)", function()
			-- SPEC-ARCHIPELAGO-MODERNIZATION §2: "Island coastlines incorporate
			-- vertical non-collidable water collars so 45° chamfered rock skirts
			-- do not launch hulls upon collision." 4 parts × 8 islands = 32.
			local root = Instance.new("Folder")
			local collars = ArchipelagoBuilder.buildShoreCollars(root)
			expect(collars).to.be.ok()
			expect(collars.Name).to.equal("ShoreWaterCollars")

			local collarCount = 0
			for _, desc in collars:GetChildren() do
				if desc:IsA("BasePart") and desc.Name:find("ShoreWaterCollar") then
					collarCount += 1
					expect(desc.Anchored).to.equal(true)
					expect(desc.CanCollide).to.equal(false)
					expect(desc.CanTouch).to.equal(false)
					expect(desc.CanQuery).to.equal(false)
					expect(desc.CastShadow).to.equal(false)
					expect(desc.Transparency).to.equal(1)
				end
			end
			expect(collarCount).to.equal(32)
		end)
	end)

	--------------------------------------------------------------------------------
	-- 4b. Archipelago Coord/Bounds Integrity (TDD sweep)
	--------------------------------------------------------------------------------

	describe("Archipelago Coord/Bounds Integrity (TDD sweep)", function()
		it("island module geography matches the canonical ArchipelagoBuilder tables", function()
			local coords = ArchipelagoBuilder.getIslandCoordinates()
			for _, spec in ISLAND_SPECS do
				local canonical = coords[spec.id]
				expect(canonical).to.be.ok()
				expect(canonical.X).to.equal(spec.module.COORDINATES.X)
				expect(canonical.Y).to.equal(spec.module.COORDINATES.Y)
				expect(canonical.Z).to.equal(spec.module.COORDINATES.Z)
			end
		end)

		it("biome-id and island-name keys alias the same bounds, pockets and teleports", function()
			local bounds = ArchipelagoBuilder.getIslandBounds()
			local pockets = ArchipelagoBuilder.getWaterPockets()
			local teleports = ArchipelagoBuilder.getDevTeleports()
			for _, spec in ISLAND_SPECS do
				expect(bounds[spec.id] == bounds[spec.name]).to.equal(true)
				expect(pockets[spec.id] == pockets[spec.name]).to.equal(true)
				expect(teleports[spec.id] == teleports[spec.name]).to.equal(true)
			end
		end)

		it("bounds() on every island module matches its exported geography", function()
			for _, spec in ISLAND_SPECS do
				local b = spec.module.bounds()
				expect(b).to.be.ok()
				expect(b.center.X).to.equal(spec.module.COORDINATES.X)
				expect(b.center.Z).to.equal(spec.module.COORDINATES.Z)
				expect(b.size.X).to.equal(spec.module.FOOTPRINT.X)
				expect(b.size.Z).to.equal(spec.module.FOOTPRINT.Y)
				expect(b.elevationMin).to.equal(spec.module.ELEVATION_RANGE.X)
				expect(b.elevationMax).to.equal(spec.module.ELEVATION_RANGE.Y)
			end
		end)

		it("VOXEL_BOUNDS fully contain the canonical footprint", function()
			for _, spec in ISLAND_SPECS do
				local vb = spec.module.VOXEL_BOUNDS
				local c = spec.module.COORDINATES
				local fp = spec.module.FOOTPRINT
				expect(vb.x0 <= c.X - fp.X / 2 + 4).to.equal(true)
				expect(vb.x1 >= c.X + fp.X / 2 - 4).to.equal(true)
				expect(vb.z0 <= c.Z - fp.Y / 2 + 4).to.equal(true)
				expect(vb.z1 >= c.Z + fp.Y / 2 - 4).to.equal(true)
				-- Terrain voxels extend below sea level so shorelines key correctly.
				expect(vb.y0 <= 0).to.equal(true)
			end
		end)

		it("query exports clone their tables (callers cannot mutate canonical data)", function()
			local coords = ArchipelagoBuilder.getIslandCoordinates()
			coords.HarborBay = Vector3.new(0, 0, 0)
			expect(ArchipelagoBuilder.getIslandCoordinates().HarborBay.X).to.equal(-400)
		end)

		it("countArchipelagoParts(nil) is 0 and the countParts alias matches", function()
			expect(ArchipelagoBuilder.countArchipelagoParts(nil)).to.equal(0)
			expect(typeof(ArchipelagoBuilder.countParts)).to.equal("function")

			local root = Instance.new("Folder")
			local part = Instance.new("Part")
			part.Parent = root
			expect(ArchipelagoBuilder.countParts(root)).to.equal(1)
		end)

		it("buildDevTeleports is idempotent (no duplicate markers on rebuild)", function()
			local root = Instance.new("Folder")
			local first = ArchipelagoBuilder.buildDevTeleports(root)
			local count = #first:GetChildren()
			expect(count).to.equal(16)

			local second = ArchipelagoBuilder.buildDevTeleports(root)
			expect(second == first).to.equal(true)
			expect(#first:GetChildren()).to.equal(count)
		end)

		it("buildShoreCollars is idempotent (still 32 collars after rebuild)", function()
			local root = Instance.new("Folder")
			local first = ArchipelagoBuilder.buildShoreCollars(root)
			local second = ArchipelagoBuilder.buildShoreCollars(root)
			expect(second == first).to.equal(true)

			local collars = 0
			for _, desc in second:GetChildren() do
				if desc:IsA("BasePart") then
					collars += 1
				end
			end
			expect(collars).to.equal(32)
		end)
	end)

	--------------------------------------------------------------------------------
	-- 5. AtmosphereController Zone Presets (§3.2 & §3.4)
	--------------------------------------------------------------------------------

	describe("AtmosphereController Presets (§3.2 & §3.4)", function()
		it("exports all 8 island biomes and OpenSea preset", function()
			local presets = AtmosphereController.getPresets()
			expect(presets).to.be.ok()
			expect(presets.OpenSea).to.be.ok()

			local REQUIRED_BIOMES = {
				"HarborBay",
				"CherryLagoon",
				"WhisperingCove",
				"SmugglersAtoll",
				"DesertShoals",
				"JungleRuins",
				"PirateFort",
				"BurntIsland",
			}

			for _, biome in REQUIRED_BIOMES do
				expect(presets[biome]).to.be.ok()
			end
		end)

		it("OpenSea baseline matches §3.2 tuned parameters", function()
			local preset = AtmosphereController.getPreset("OpenSea")
			expect(preset).to.be.ok()
			if preset then
				expect(preset.Brightness).to.equal(2.65)
				expect(preset.ClockTime).to.equal(13.5)
				expect(preset.Ambient).to.equal(Roblox.Color3.fromRGB(140, 145, 155))
				expect(preset.OutdoorAmbient).to.equal(Roblox.Color3.fromRGB(160, 165, 175))
				expect(preset.ColorShift_Top).to.equal(Roblox.Color3.fromRGB(255, 245, 225))
				expect(preset.ColorShift_Bottom).to.equal(Roblox.Color3.fromRGB(0, 0, 0))

				expect(preset.Atmosphere.Density).to.equal(0.22)
				expect(preset.Atmosphere.Offset).to.equal(0.15)
				expect(preset.Atmosphere.Haze).to.equal(0.5)
				expect(preset.Atmosphere.Glare).to.equal(0.1)

				expect(preset.ColorCorrection.Brightness).to.equal(0.02)
				expect(preset.ColorCorrection.Contrast).to.equal(0.12)
				expect(preset.ColorCorrection.Saturation).to.equal(0.28)

				expect(preset.Bloom.Intensity).to.equal(0.65)
				expect(preset.Bloom.Size).to.equal(22)
				expect(preset.Bloom.Threshold).to.equal(1.8)

				expect(preset.SunRays.Intensity).to.equal(0.06)
				expect(preset.SunRays.Spread).to.equal(0.55)
			end
		end)

		it("registers all 8 geographic zones matching §2.2 centers", function()
			local zones = AtmosphereController.getIslandZones()
			expect(#zones).to.equal(8)

			-- SPEC-ARCHIPELAGO-MODERNIZATION Phase 5.5: transition radii scale
			-- by the 1.732× linear grid factor (old core/outer × √3).
			local EXPECTED_RADII = {
				HarborBay = { 606, 693 },
				CherryLagoon = { 433, 606 },
				WhisperingCove = { 381, 606 },
				SmugglersAtoll = { 346, 520 },
				DesertShoals = { 606, 779 },
				JungleRuins = { 693, 779 },
				PirateFort = { 485, 693 },
				BurntIsland = { 693, 866 },
			}

			for _, spec in ISLAND_SPECS do
				local matched = false
				for _, zone in zones do
					if zone.name == spec.id or zone.name == spec.name then
						matched = true
						expect(zone.center.X).to.equal(spec.expectedCoord.X)
						expect(zone.center.Z).to.equal(spec.expectedCoord.Z)
						local radii = EXPECTED_RADII[spec.id]
						expect(radii).to.be.ok()
						expect(zone.coreRadius).to.equal(radii[1])
						expect(zone.transitionRadius).to.equal(radii[2])
						break
					end
				end
				expect(matched).to.equal(true)
			end
		end)

		it("evaluatePosition calculates correct dominant biomes at island centers", function()
			local _, harborBiome, harborWeight = AtmosphereController.evaluatePosition(Vector3.new(-400, 2, 800))
			expect(harborBiome).to.equal("HarborBay")
			expect(harborWeight > 0.8).to.equal(true)

			local _, burntBiome, burntWeight = AtmosphereController.evaluatePosition(Vector3.new(3410, 2, -9590))
			expect(burntBiome).to.equal("BurntIsland")
			expect(burntWeight > 0.8).to.equal(true)

			local _, cherryBiome, cherryWeight = AtmosphereController.evaluatePosition(Vector3.new(1330, 2, -2320))
			expect(cherryBiome).to.equal("CherryLagoon")
			expect(cherryWeight > 0.8).to.equal(true)

			local _, seaBiome, _ = AtmosphereController.evaluatePosition(Vector3.new(0, 0, 15000))
			expect(seaBiome).to.equal("OpenSea")
		end)

		it("setTargetBiome and getTargetBiome handle biome overrides", function()
			AtmosphereController.setTargetBiome("PirateFort")
			expect(AtmosphereController.getTargetBiome()).to.equal("PirateFort")

			AtmosphereController.setTargetBiome(nil)
			expect(AtmosphereController.getTargetBiome()).to.equal(nil)
		end)
	end)
end
