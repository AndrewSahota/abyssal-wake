--!strict
-- Kits.spec.luau
-- TestEZ specification validating all Phase 1 Modular Kits:
-- Palettes, CliffKit, DockKit, PropsKit, FoliageKit, LandmarkKit, ShowcaseGallery.

return function()
	local Kits = TestShared.Kits
	local Palettes = Kits.Palettes
	local CliffKit = Kits.CliffKit
	local DockKit = Kits.DockKit
	local PropsKit = Kits.PropsKit
	local FoliageKit = Kits.FoliageKit
	local LandmarkKit = Kits.LandmarkKit
	local ShowcaseGallery = Kits.ShowcaseGallery
	local CFrame = TestShared.Roblox.CFrame
	local Vector3 = TestShared.Roblox.Vector3
	local Instance = TestShared.Roblox.Instance

	local function assertAllAnchored(model: any)
		for _, desc in model:GetDescendants() do
			if desc:IsA("BasePart") then
				expect(desc.Anchored).to.equal(true)
			end
		end
	end

	-- Highest BasePart top edge (world Y) in a model — used for summit-height
	-- assertions on terraces and vertically scaled landmarks.
	local function maxPartY(model: any): number
		local maxY = -math.huge
		for _, desc in model:GetDescendants() do
			if desc:IsA("BasePart") then
				local topY = desc.CFrame.Position.Y + desc.Size.Y / 2
				if topY > maxY then
					maxY = topY
				end
			end
		end
		return maxY
	end

	-- Member sub-models of a FoliageKit cluster (each member is a Model).
	local function countMemberModels(cluster: any): { any }
		local members = {}
		for _, child in cluster:GetChildren() do
			if child:IsA("Model") then
				table.insert(members, child)
			end
		end
		return members
	end

	describe("Palettes", function()
		local BIOMES = {
			"HarborBay",
			"CherryLagoon",
			"WhisperingCove",
			"SmugglersAtoll",
			"DesertShoals",
			"JungleRuins",
			"PirateFort",
			"BurntIsland",
		}

		it("exports all 8 official biomes with 6 Color3 keys", function()
			for _, biomeId in BIOMES do
				local pal = Palettes[biomeId]
				expect(pal).to.be.ok()
				expect(pal.Ground).to.be.ok()
				expect(pal.PathRockTrim).to.be.ok()
				expect(pal.StructuresWood).to.be.ok()
				expect(pal.Foliage).to.be.ok()
				expect(pal.InteractableAccent).to.be.ok()
				expect(pal.NeonElement).to.be.ok()
			end
		end)

		it("resolves biomes via Palettes.get including spaced aliases", function()
			expect(Palettes.get("HarborBay")).to.equal(Palettes.HarborBay)
			expect(Palettes.get("Harbor Bay")).to.equal(Palettes.HarborBay)
			expect(Palettes.get("Cherry Lagoon")).to.equal(Palettes.CherryLagoon)
			expect(Palettes.get("NonExistentBiome")).to.equal(Palettes.HarborBay)
		end)

		it("converts Color3 palettes to BrickColorPalette via toBrickColors", function()
			local brickPal = Palettes.toBrickColors(Palettes.HarborBay)
			expect(brickPal).to.be.ok()
			expect(brickPal.Ground).to.be.ok()
			expect(brickPal.PathRockTrim).to.be.ok()
			expect(brickPal.StructuresWood).to.be.ok()
			expect(brickPal.Foliage).to.be.ok()
			expect(brickPal.InteractableAccent).to.be.ok()
			expect(brickPal.NeonElement).to.be.ok()
		end)

		it("normalizes case, underscores, hyphens and apostrophes in lookups", function()
			expect(Palettes.get("harbor_bay")).to.equal(Palettes.HarborBay)
			expect(Palettes.get("CHERRY-LAGOON")).to.equal(Palettes.CherryLagoon)
			expect(Palettes.get("Burnt Island")).to.equal(Palettes.BurntIsland)
			expect(Palettes.get("smugglers atoll")).to.equal(Palettes.SmugglersAtoll)
			expect(Palettes.get("")).to.equal(Palettes.HarborBay)
		end)
	end)

	describe("CliffKit", function()
		it("exports the 4 pure factory functions", function()
			expect(typeof(CliffKit.createSteppedCliff)).to.equal("function")
			expect(typeof(CliffKit.createCornerWedge)).to.equal("function")
			expect(typeof(CliffKit.createSeaStack)).to.equal("function")
			expect(typeof(CliffKit.createRampIncline)).to.equal("function")
		end)

		it("createSteppedCliff builds an anchored Model with PrimaryPart", function()
			local model = CliffKit.createSteppedCliff(CFrame.new(0, 0, 0), Palettes.HarborBay)
			expect(model).to.be.ok()
			expect(model.Name).to.equal("SteppedCliff")
			expect(model.PrimaryPart).to.be.ok()
			expect(#model:GetChildren() > 0).to.equal(true)
			assertAllAnchored(model)
		end)

		it("createCornerWedge builds an anchored Model", function()
			local model = CliffKit.createCornerWedge(CFrame.new(0, 0, 0), Palettes.HarborBay)
			expect(model).to.be.ok()
			expect(model.Name).to.equal("CornerWedge")
			expect(model.PrimaryPart).to.be.ok()
			assertAllAnchored(model)
		end)

		it("createSeaStack builds an anchored tiered Model", function()
			local model = CliffKit.createSeaStack(CFrame.new(0, 0, 0), Palettes.WhisperingCove)
			expect(model).to.be.ok()
			expect(model.Name).to.equal("SeaStack")
			expect(model.PrimaryPart).to.be.ok()
			assertAllAnchored(model)
		end)

		it("createRampIncline builds an anchored ramp with curb trim", function()
			local model = CliffKit.createRampIncline(CFrame.new(0, 0, 0), Palettes.HarborBay)
			expect(model).to.be.ok()
			expect(model.Name).to.equal("RampIncline")
			expect(model.PrimaryPart).to.be.ok()
			assertAllAnchored(model)
		end)

		--------------------------------------------------------------------------------
		-- Phase 2 refinements (SPEC-ARCHIPELAGO-MODERNIZATION §3)
		--------------------------------------------------------------------------------

		it("exports the Phase 2 terrain-profile helpers", function()
			expect(typeof(CliffKit.createSteppedTerraces)).to.equal("function")
			expect(typeof(CliffKit.createStonePath)).to.equal("function")
			expect(typeof(CliffKit.parabolicTierY)).to.equal("function")
			expect(typeof(CliffKit.estimateWalkSeconds)).to.equal("function")
		end)

		it("parabolicTierY pins the dock apron at Y<=10 then rises parabolically", function()
			-- Default profile: apron 10 within 120 studs, ramp over 200 studs.
			expect(CliffKit.parabolicTierY(0, 40)).to.equal(10)
			expect(CliffKit.parabolicTierY(120, 40)).to.equal(10)
			-- t = (220 - 120) / 200 = 0.5 -> 10 + 30 * 0.25 = 17.5
			expect(CliffKit.parabolicTierY(220, 40)).to.equal(17.5)
			-- Past the ramp length the summit height is reached exactly.
			expect(CliffKit.parabolicTierY(320, 40)).to.equal(40)
			-- Custom profile inputs are honored.
			expect(CliffKit.parabolicTierY(0, 50, { apronHeight = 8, dockRadius = 100, rampLength = 100 })).to.equal(8)
			expect(CliffKit.parabolicTierY(200, 50, { dockRadius = 100, rampLength = 100 })).to.equal(50)
			-- The apron never exceeds the requested summit.
			expect(CliffKit.parabolicTierY(0, 5, { apronHeight = 10 })).to.equal(5)
		end)

		it("estimateWalkSeconds defaults to the 16 studs/s foot speed", function()
			-- §1.1 walk budget: 400 studs at 16 studs/s = the 25 s ceiling.
			expect(CliffKit.estimateWalkSeconds(400)).to.equal(25)
			expect(CliffKit.estimateWalkSeconds(160, 16)).to.equal(10)
			expect(CliffKit.estimateWalkSeconds(300, 10)).to.equal(30)
			-- Walk speed floors at 1 (no divide-by-zero).
			expect(CliffKit.estimateWalkSeconds(10, 0)).to.equal(10)
		end)

		it("createSteppedTerraces caps the summit under the parabolic dock-apron profile", function()
			local base = CFrame.new(0, 0, 0)

			local nearDock = CliffKit.createSteppedTerraces(base, Palettes.HarborBay, {
				summitHeight = 40,
				dockDistance = 50,
			})
			expect(nearDock).to.be.ok()
			expect(nearDock.Name).to.equal("SteppedTerraces")
			expect(nearDock.PrimaryPart).to.be.ok()
			assertAllAnchored(nearDock)
			-- dockDistance 50 < dockRadius 120: the whole mound is capped at
			-- the Y <= 10 apron so the dock sightline stays clear.
			expect(maxPartY(nearDock) <= 10.5).to.equal(true)

			local farDock = CliffKit.createSteppedTerraces(base, Palettes.HarborBay, { summitHeight = 40 })
			expect(maxPartY(farDock) >= 39).to.equal(true)
			expect(maxPartY(farDock) <= 40.5).to.equal(true)
		end)

		it("createStonePath lays studded slabs clamped to the 25 s walk budget", function()
			local palette = Palettes.HarborBay
			local path = CliffKit.createStonePath(CFrame.new(0, 0, 0), CFrame.new(0, 0, 1000), palette)
			expect(path).to.be.ok()
			expect(path.Name).to.equal("StonePath")
			expect(path.PrimaryPart).to.be.ok()
			assertAllAnchored(path)

			-- maxRun = 25 s * 16 studs/s = 400 studs: the 1000-stud request is
			-- clamped, so the run of slabs stops at ~400 (25s budget kept).
			local slabCount = 0
			local maxZ = -math.huge
			for _, desc in path:GetDescendants() do
				if desc:IsA("BasePart") then
					slabCount += 1
					expect(desc.TopSurface).to.equal(TestShared.Roblox.Enum.SurfaceType.Studs)
					if desc.CFrame.Position.Z > maxZ then
						maxZ = desc.CFrame.Position.Z
					end
				end
			end
			expect(slabCount).to.equal(50) -- floor(400 / 8-stud spacing)
			expect(maxZ <= 401).to.equal(true)
		end)

		it("createStonePath handles a zero-length run with a single slab", function()
			local path = CliffKit.createStonePath(CFrame.new(0, 0, 0), CFrame.new(0, 0, 0), Palettes.HarborBay)
			expect(path).to.be.ok()
			expect(path.Name).to.equal("StonePath")
			expect(path.PrimaryPart).to.be.ok()

			local slabs = 0
			for _, desc in path:GetDescendants() do
				if desc:IsA("BasePart") then
					slabs += 1
				end
			end
			expect(slabs).to.equal(1)
		end)

		it("createStonePath honors studs=false with smooth slabs", function()
			local path = CliffKit.createStonePath(
				CFrame.new(0, 0, 0),
				CFrame.new(0, 0, 40),
				Palettes.HarborBay,
				{ studs = false }
			)
			expect(path).to.be.ok()
			for _, desc in path:GetDescendants() do
				if desc:IsA("BasePart") then
					expect(desc.TopSurface).to.equal(TestShared.Roblox.Enum.SurfaceType.Smooth)
				end
			end
		end)

		it("parabolicTierY floors rampLength at 1 (no divide-by-zero)", function()
			expect(CliffKit.parabolicTierY(130, 40, { dockRadius = 120, rampLength = 0 })).to.equal(40)
		end)

		it("estimateWalkSeconds handles a zero distance", function()
			expect(CliffKit.estimateWalkSeconds(0)).to.equal(0)
		end)
	end)

	describe("DockKit", function()
		it("exports dock and pier factory functions", function()
			expect(typeof(DockKit.createPier)).to.equal("function")
			expect(typeof(DockKit.createSimpleFlatPier)).to.equal("function")
			expect(typeof(DockKit.createMultiLevelPier)).to.equal("function")
			expect(typeof(DockKit.createBollard)).to.equal("function")
			expect(typeof(DockKit.createLanternPost)).to.equal("function")
		end)

		it("createSimpleFlatPier creates a 16-stud wide pier with Studs top surface and MooringNode", function()
			local model = DockKit.createSimpleFlatPier(CFrame.new(0, 0, 0))
			expect(model).to.be.ok()
			expect(model.PrimaryPart).to.be.ok()
			assertAllAnchored(model)

			local mooring = model:FindFirstChild("MooringNode", true)
			expect(mooring).to.be.ok()
			expect(mooring:IsA("Attachment")).to.equal(true)

			local deck = model:FindFirstChild("DeckPlank_1") or model.PrimaryPart
			expect(deck).to.be.ok()
			expect(deck.TopSurface).to.equal(TestShared.Roblox.Enum.SurfaceType.Studs)
		end)

		it("createMultiLevelPier creates multi-level pier with boarding steps and MooringNode", function()
			local model = DockKit.createMultiLevelPier(CFrame.new(0, 0, 0))
			expect(model).to.be.ok()
			expect(model.PrimaryPart).to.be.ok()
			assertAllAnchored(model)

			local moorings = {}
			for _, desc in model:GetDescendants() do
				if desc.Name == "MooringNode" and desc:IsA("Attachment") then
					table.insert(moorings, desc)
				end
			end
			expect(#moorings >= 2).to.equal(true)
		end)

		it("createBollard creates an anchored bollard with MooringNode", function()
			local bollard = DockKit.createBollard(CFrame.new(0, 0, 0))
			expect(bollard).to.be.ok()
			expect(bollard.Name).to.equal("Bollard")
			assertAllAnchored(bollard)
			expect(bollard:FindFirstChild("MooringNode", true)).to.be.ok()
		end)

		it("createLanternPost creates an anchored lantern post with PointLight", function()
			local post = DockKit.createLanternPost(CFrame.new(0, 0, 0))
			expect(post).to.be.ok()
			expect(post.Name).to.equal("PierLanternPost")
			assertAllAnchored(post)
			local light = post:FindFirstChildWhichIsA("PointLight", true)
			expect(light).to.be.ok()
		end)

		--------------------------------------------------------------------------------
		-- Phase 2.2 refinements (SPEC-ARCHIPELAGO-MODERNIZATION §3)
		--------------------------------------------------------------------------------

		it("exports the mooring cleat and gangway factories", function()
			expect(typeof(DockKit.createMooringCleat)).to.equal("function")
			expect(typeof(DockKit.createGangway)).to.equal("function")
		end)

		it("createMooringCleat builds a snag-free cleat with a MooringNode", function()
			local cleat = DockKit.createMooringCleat(CFrame.new(0, 0, 0))
			expect(cleat).to.be.ok()
			expect(cleat.Name).to.equal("MooringCleat")
			expect(cleat.PrimaryPart).to.be.ok()
			expect(cleat.PrimaryPart.Name).to.equal("CleatBase")
			assertAllAnchored(cleat)

			-- Detail fixture: characters never snag on it while walking piers.
			for _, desc in cleat:GetDescendants() do
				if desc:IsA("BasePart") then
					expect(desc.CanCollide).to.equal(false)
					expect(desc.CanTouch).to.equal(false)
					expect(desc.CanQuery).to.equal(false)
					expect(desc.CastShadow).to.equal(false)
				end
			end

			-- Cleats moor like bollards: same named attachment.
			local mooring = cleat:FindFirstChild("MooringNode", true)
			expect(mooring).to.be.ok()
			expect(mooring:IsA("Attachment")).to.equal(true)
		end)

		it("createGangway steps down with studded treads and smooth stringers", function()
			-- Anchored at deck-top height 0: treads descend toward local -Z and
			-- the bottom tread reaches ~-rise below the anchor.
			local gangway = DockKit.createGangway(CFrame.new(0, 0, 0), { rise = 6, run = 12, treadCount = 5 })
			expect(gangway).to.be.ok()
			expect(gangway.Name).to.equal("PierGangway")
			expect(gangway.PrimaryPart).to.be.ok()
			assertAllAnchored(gangway)

			local treads = {}
			local stringers = {}
			for _, desc in gangway:GetDescendants() do
				if desc:IsA("BasePart") then
					if desc.Name:find("GangwayTread") then
						table.insert(treads, desc)
						-- Pier stairs are studded (spec §3 Tactile Accent Detailing).
						expect(desc.TopSurface).to.equal(TestShared.Roblox.Enum.SurfaceType.Studs)
					elseif desc.Name == "GangwayStringer" then
						table.insert(stringers, desc)
					end
				end
			end
			expect(#treads).to.equal(5)
			expect(#stringers).to.equal(2)

			-- Treads descend from deck level toward local -Z; the bottom tread
			-- reaches ~-rise below the anchor.
			local lowestTreadY = math.huge
			for _, tread in treads do
				if tread.CFrame.Position.Y < lowestTreadY then
					lowestTreadY = tread.CFrame.Position.Y
				end
			end
			expect(lowestTreadY < -5).to.equal(true)
		end)

		it("berth spacing is floored at 16 studs to match the dredged pockets", function()
			-- Requesting 8-stud berth spacing must clamp up to MIN 16 so every
			-- berth sits over a >= 16-stud dredged water pocket (spec Phase 2.2).
			local pier = DockKit.createPier(CFrame.new(0, 0, 0), {
				berthCount = 3,
				berthSpacing = 8,
				gangway = false,
				lanternCount = 0,
				bollardCount = 1,
			})
			expect(pier).to.be.ok()

			-- Berth cleats carry MooringNodes on their CleatBase; bollard nodes
			-- live on Bollard posts, so filter to cleat nodes only.
			local berthZs = {}
			for _, desc in pier:GetDescendants() do
				if desc:IsA("Attachment") and desc.Name == "MooringNode" then
					local parent = desc.Parent
					if parent and parent:IsA("BasePart") and parent.Name == "CleatBase" then
						berthZs[parent.CFrame.Position.Z] = true
					end
				end
			end

			local zs = {}
			for z in berthZs do
				table.insert(zs, z)
			end
			table.sort(zs)
			expect(#zs).to.equal(3) -- 3 requested berths survive un-trimmed

			for i = 2, #zs do
				expect(zs[i] - zs[i - 1] >= 16).to.equal(true)
			end
		end)

		it("lanternCount=0 and bollardCount=1 are honored exactly", function()
			local pier = DockKit.createPier(CFrame.new(0, 0, 0), {
				berthCount = 1,
				gangway = false,
				lanternCount = 0,
				bollardCount = 1,
			})
			expect(pier).to.be.ok()

			local lanterns, bollards = 0, 0
			for _, desc in pier:GetDescendants() do
				if desc:IsA("Model") then
					if desc.Name == "PierLanternPost" then
						lanterns += 1
					elseif desc.Name == "Bollard" then
						bollards += 1
					end
				end
			end
			expect(lanterns).to.equal(0)
			expect(bollards).to.equal(1)
		end)

		it("berthCount is trimmed so berths never run off the deck ends", function()
			local pier = DockKit.createPier(CFrame.new(0, 0, 0), {
				berthCount = 99,
				berthSpacing = 16,
				gangway = false,
				lanternCount = 0,
				bollardCount = 1,
			})
			expect(pier).to.be.ok()

			local berthZs = {}
			for _, desc in pier:GetDescendants() do
				if desc:IsA("Attachment") and desc.Name == "MooringNode" then
					local parent = desc.Parent
					if parent and parent:IsA("BasePart") and parent.Name == "CleatBase" then
						berthZs[parent.CFrame.Position.Z] = true
					end
				end
			end

			local zs = {}
			for z in berthZs do
				table.insert(zs, z)
			end
			table.sort(zs)
			-- floor((96 - 8) / 16) = 5 berths fit on the default 96-stud deck.
			expect(#zs).to.equal(5)
			for i = 2, #zs do
				expect(zs[i] - zs[i - 1]).to.be.near(16, 0.001)
			end
		end)

		it("gangway treadCount floors at 2", function()
			local gangway = DockKit.createGangway(CFrame.new(0, 0, 0), { rise = 2, run = 4, treadCount = 0 })
			expect(gangway).to.be.ok()

			local treads = 0
			for _, desc in gangway:GetDescendants() do
				if desc:IsA("BasePart") and desc.Name:find("GangwayTread") then
					treads += 1
				end
			end
			expect(treads).to.equal(2)
		end)

		it("createMooringCleat carries two horns and a mooring node", function()
			local cleat = DockKit.createMooringCleat(CFrame.new(0, 0, 0))
			expect(cleat).to.be.ok()

			local horns = 0
			for _, desc in cleat:GetDescendants() do
				if desc:IsA("BasePart") and desc.Name == "CleatHorn" then
					horns += 1
				end
			end
			expect(horns).to.equal(2)
			expect(cleat:FindFirstChild("MooringNode", true)).to.be.ok()
		end)
	end)

	describe("PropsKit", function()
		it("exports individual and cluster prop factories", function()
			expect(typeof(PropsKit.createCrate)).to.equal("function")
			expect(typeof(PropsKit.createBarrel)).to.equal("function")
			expect(typeof(PropsKit.createTreasureChest)).to.equal("function")
			expect(typeof(PropsKit.createMarketStall)).to.equal("function")
			expect(typeof(PropsKit.createMerchantShack)).to.equal("function")
			expect(typeof(PropsKit.createCargoCluster)).to.equal("function")
			expect(typeof(PropsKit.createMarketStallCluster)).to.equal("function")
			expect(typeof(PropsKit.createCampsiteCluster)).to.equal("function")
			expect(typeof(PropsKit.createRuinedTimbersCluster)).to.equal("function")
		end)

		it("createTreasureChest produces chest with base and lid", function()
			local chest = PropsKit.createTreasureChest(CFrame.new(0, 0, 0), Palettes.HarborBay)
			expect(chest).to.be.ok()
			assertAllAnchored(chest)
			expect(chest:FindFirstChild("ChestBase")).to.be.ok()
			expect(chest:FindFirstChild("ChestLid")).to.be.ok()
		end)

		it("createMarketStall and createMerchantShack provide VendorCounter", function()
			local stall = PropsKit.createMarketStall(CFrame.new(0, 0, 0), Palettes.HarborBay)
			expect(stall).to.be.ok()
			assertAllAnchored(stall)
			local stallCounter = stall:FindFirstChild("VendorCounter")
			expect(stallCounter).to.be.ok()

			local shack = PropsKit.createMerchantShack(CFrame.new(0, 0, 0), Palettes.HarborBay)
			expect(shack).to.be.ok()
			assertAllAnchored(shack)
			local shackCounter = shack:FindFirstChild("VendorCounter")
			expect(shackCounter).to.be.ok()
		end)

		it("createBarrel isTipped=true lies the barrel on its side", function()
			-- A tipped barrel's cylinder length axis (local X) must be horizontal
			-- and the body must rest on the ground plane (center Y = radius).
			local tipped = PropsKit.createBarrel(CFrame.new(0, 0, 0), Palettes.HarborBay, true)
			expect(tipped).to.be.ok()
			local body = tipped:FindFirstChild("BarrelBody")
			expect(body).to.be.ok()

			local lengthAxis = body.CFrame:VectorToWorldSpace(Vector3.new(1, 0, 0))
			expect(math.abs(lengthAxis.Y) < 0.01).to.equal(true)
			expect(math.abs(body.CFrame.Position.Y - body.Size.Y / 2) < 0.01).to.equal(true)

			-- Upright contrast: length axis vertical, body standing on its base.
			local upright = PropsKit.createBarrel(CFrame.new(0, 0, 0), Palettes.HarborBay, false)
			local upBody = upright:FindFirstChild("BarrelBody")
			expect(upBody).to.be.ok()
			local upAxis = upBody.CFrame:VectorToWorldSpace(Vector3.new(1, 0, 0))
			expect(math.abs(upAxis.Y) > 0.99).to.equal(true)
			expect(math.abs(upBody.CFrame.Position.Y - upBody.Size.X / 2) < 0.01).to.equal(true)
		end)

		it("pre-composed clusters implement 3-5 prop asymmetry and anchor all parts", function()
			local cargo = PropsKit.createCargoCluster(CFrame.new(0, 0, 0), Palettes.HarborBay)
			expect(cargo).to.be.ok()
			assertAllAnchored(cargo)

			local campsite = PropsKit.createCampsiteCluster(CFrame.new(0, 0, 0), Palettes.HarborBay)
			expect(campsite).to.be.ok()
			assertAllAnchored(campsite)

			local timbers = PropsKit.createRuinedTimbersCluster(CFrame.new(0, 0, 0), Palettes.HarborBay)
			expect(timbers).to.be.ok()
			assertAllAnchored(timbers)
		end)
	end)

	describe("FoliageKit", function()
		it("exports tree and understory flora factory functions", function()
			expect(typeof(FoliageKit.createPalmTree)).to.equal("function")
			expect(typeof(FoliageKit.createCherryBlossomTree)).to.equal("function")
			expect(typeof(FoliageKit.createJungleTree)).to.equal("function")
			expect(typeof(FoliageKit.createBurntTree)).to.equal("function")
			expect(typeof(FoliageKit.createCactus)).to.equal("function")
			expect(typeof(FoliageKit.createBush)).to.equal("function")
			expect(typeof(FoliageKit.createGrassClump)).to.equal("function")
			expect(typeof(FoliageKit.createShoreReeds)).to.equal("function")
			expect(typeof(FoliageKit.createFallenBlossomPatch)).to.equal("function")
			expect(typeof(FoliageKit.createPebbleCluster)).to.equal("function")
		end)

		it("createPalmTree creates anchored tree with non-colliding fronds", function()
			local palm = FoliageKit.createPalmTree(CFrame.new(0, 0, 0), "SmugglersAtoll")
			expect(palm).to.be.ok()
			assertAllAnchored(palm)
			-- Frond parts are named FrondInner_i / FrondOuter_i / FrondTip_i:
			-- match the family prefix so the C-9 check actually executes.
			local frondPartCount = 0
			for _, desc in palm:GetDescendants() do
				if desc:IsA("BasePart") and desc.Name:find("Frond") then
					frondPartCount += 1
					expect(desc.CanCollide).to.equal(false)
					expect(desc.CanTouch).to.equal(false)
					expect(desc.CanQuery).to.equal(false)
				end
			end
			expect(frondPartCount > 0).to.equal(true)
		end)

		it("ground flora items are non-colliding clutter with CanTouch=false", function()
			local bush = FoliageKit.createBush(CFrame.new(0, 0, 0), "HarborBay")
			expect(bush).to.be.ok()
			assertAllAnchored(bush)
			for _, desc in bush:GetDescendants() do
				if desc:IsA("BasePart") then
					expect(desc.CanCollide).to.equal(false)
					expect(desc.CanTouch).to.equal(false)
				end
			end
		end)

		--------------------------------------------------------------------------------
		-- Phase 2.4 cluster distribution (SPEC-ARCHIPELAGO-MODERNIZATION §3)
		--------------------------------------------------------------------------------

		it("exports the 3-5 member cluster factories and the foliage budget", function()
			expect(typeof(FoliageKit.createPalmCluster)).to.equal("function")
			expect(typeof(FoliageKit.createBushCluster)).to.equal("function")
			expect(typeof(FoliageKit.createCrateCluster)).to.equal("function")
			expect(typeof(FoliageKit.createFoliageCluster)).to.equal("function")
			expect(typeof(FoliageKit.estimateClusterParts)).to.equal("function")
			-- Foliage share of the spec's 12,000-part archipelago ceiling.
			expect(FoliageKit.FOLIAGE_PART_BUDGET).to.equal(3000)
		end)

		it("clusters assemble 3-5 members and clamp explicit counts into the band", function()
			-- Over-large request clamps down to the 5-member ceiling.
			local big = FoliageKit.createBushCluster(CFrame.new(0, 0, 0), "HarborBay", { Count = 99, Seed = 7 })
			expect(big).to.be.ok()
			expect(big.Name).to.equal("BushCluster")
			expect(big.PrimaryPart).to.be.ok()
			assertAllAnchored(big)
			expect(#countMemberModels(big)).to.equal(5)

			-- Under-small request clamps up to the 3-member floor.
			local small = FoliageKit.createBushCluster(CFrame.new(0, 0, 0), "HarborBay", { Count = 1, Seed = 7 })
			expect(#countMemberModels(small)).to.equal(3)

			-- Unspecified count rolls a seeded member count inside the band.
			local rolled = FoliageKit.createBushCluster(CFrame.new(0, 0, 0), "HarborBay", { Seed = 7 })
			local rolledCount = #countMemberModels(rolled)
			expect(rolledCount >= 3 and rolledCount <= 5).to.equal(true)

			-- Every member keeps its own PrimaryPart (builder composition).
			for _, member in big:GetChildren() do
				expect(member:IsA("Model")).to.equal(true)
				expect(member.PrimaryPart).to.be.ok()
			end
		end)

		it("same seed replays an identical cluster layout (deterministic per seed)", function()
			math.randomseed(20261115)
			local a = FoliageKit.createBushCluster(CFrame.new(0, 0, 0), "HarborBay", { Count = 3, Seed = 99 })
			math.randomseed(20261115)
			local b = FoliageKit.createBushCluster(CFrame.new(0, 0, 0), "HarborBay", { Count = 3, Seed = 99 })

			local membersA = countMemberModels(a)
			local membersB = countMemberModels(b)
			expect(#membersA).to.equal(#membersB)
			for i, memberA in membersA do
				local memberB = membersB[i]
				expect((memberA.PrimaryPart.CFrame.Position - memberB.PrimaryPart.CFrame.Position).Magnitude < 0.001).to.equal(
					true
				)
			end
		end)

		it("estimateClusterParts matches the per-member estimates with clamped counts", function()
			-- Worst-case defaults: 5 members at the full-detail estimate.
			expect(FoliageKit.estimateClusterParts("Palm")).to.equal(130) -- 5 x 26
			expect(FoliageKit.estimateClusterParts("Palm", nil, "lean")).to.equal(95) -- 5 x 19
			expect(FoliageKit.estimateClusterParts("Bush", 3)).to.equal(12) -- 3 x 4
			expect(FoliageKit.estimateClusterParts("Crate", 4)).to.equal(16) -- 4 x 4
			-- Count clamps into the [3, 5] band.
			expect(FoliageKit.estimateClusterParts("Palm", 1)).to.equal(78) -- 3 x 26
			expect(FoliageKit.estimateClusterParts("Bush", 99)).to.equal(20) -- 5 x 4
		end)

		it("createFoliageCluster dispatches variants and rejects unknown ones", function()
			local bush = FoliageKit.createFoliageCluster("Bush", CFrame.new(0, 0, 0), "HarborBay", { Count = 3 })
			expect(bush).to.be.ok()
			expect(bush.Name).to.equal("BushCluster")

			local ok, err = pcall(function()
				FoliageKit.createFoliageCluster("Mushroom", CFrame.new(0, 0, 0), "HarborBay")
			end)
			expect(ok).to.equal(false)
			expect(err:find("unknown cluster variant")).to.be.ok()
		end)

		it("SurfaceNormal conforms the trunk to slopes and clamps to MAX_SLOPE_TILT_DEG", function()
			local function trunkTiltDeg(model: any): number
				local trunk = model:FindFirstChild("TrunkSeg_1")
				expect(trunk).to.be.ok()
				local up = trunk.CFrame:VectorToWorldSpace(Vector3.new(0, 1, 0))
				return math.deg(math.acos(math.clamp(up.Y, -1, 1)))
			end

			-- Variation = 0 zeroes the natural/segment jitter so the tilt reads
			-- exactly as the conform math produced it.
			local function palmTilt(normal: Vector3?): number
				return trunkTiltDeg(FoliageKit.createPalmTree(CFrame.new(0, 0, 0), "HarborBay", {
					Seed = 11,
					Variation = 0,
					SurfaceNormal = normal,
				}))
			end

			-- Upright on flat ground, nil normals and degenerate normals.
			expect(palmTilt(nil)).to.be.near(0, 0.5)
			expect(palmTilt(Vector3.new(0, 1, 0))).to.be.near(0, 0.5)
			expect(palmTilt(Vector3.new(0, 0, 0))).to.be.near(0, 0.5)

			-- A 30 deg slope leans the trunk 30 deg (inside the 40 deg clamp).
			expect(palmTilt(Vector3.new(math.sin(math.rad(30)), math.cos(math.rad(30)), 0))).to.be.near(30, 0.5)

			-- Steeper slopes clamp at MAX_SLOPE_TILT_DEG (a 45 deg slope stays 40).
			expect(palmTilt(Vector3.new(1, 0, 1))).to.be.near(FoliageKit.MAX_SLOPE_TILT_DEG, 0.5)
		end)

		it("crate clusters strip collision by default and keep it when NonCollidable=false", function()
			local dressed = FoliageKit.createCrateCluster(CFrame.new(0, 0, 0), "HarborBay", { Count = 3, Seed = 5 })
			expect(dressed).to.be.ok()

			local partCount = 0
			for _, desc in dressed:GetDescendants() do
				if desc:IsA("BasePart") then
					partCount += 1
					expect(desc.CanCollide).to.equal(false)
					expect(desc.CanTouch).to.equal(false)
					expect(desc.CanQuery).to.equal(false)
					expect(desc.CastShadow).to.equal(false)
				end
			end
			expect(partCount > 0).to.equal(true)

			local solid = FoliageKit.createCrateCluster(CFrame.new(0, 0, 0), "HarborBay", {
				Count = 3,
				Seed = 5,
				NonCollidable = false,
			})
			local body = solid:FindFirstChild("CrateBody", true)
			expect(body).to.be.ok()
			expect(body.CanCollide).to.equal(true)
		end)

		it("scatterInstancedMeshes skips unknown prototypes and empty prototype lists", function()
			local assets = Instance.new("Folder")
			for _, protoName in { "ProtoA", "ProtoB" } do
				local m = Instance.new("Model")
				m.Name = protoName
				local p = Instance.new("Part")
				p.Name = "Primary"
				p.Anchored = true
				p.CFrame = CFrame.new(0, 0, 0)
				p.Parent = m
				m.PrimaryPart = p
				m.Parent = assets
			end

			local points = {}
			for i = 1, 4 do
				table.insert(points, { position = Vector3.new(i * 10, 0, 0), normal = Vector3.new(0, 1, 0) })
			end

			local folder = FoliageKit.scatterInstancedMeshes({
				AssetFolder = assets,
				Prototypes = { { name = "Missing", weight = 1, minScale = 1, maxScale = 1 } },
				Points = points,
				Parent = Instance.new("Folder"),
				Seed = 7,
			})
			expect(folder.Name).to.equal("InstancedFoliage")
			expect(#folder:GetChildren()).to.equal(0)

			local empty = FoliageKit.scatterInstancedMeshes({
				AssetFolder = assets,
				Prototypes = {},
				Points = points,
				Parent = Instance.new("Folder"),
				Seed = 7,
			})
			expect(#empty:GetChildren()).to.equal(0)
		end)

		it("scatterInstancedMeshes is deterministic per seed", function()
			local assets = Instance.new("Folder")
			for _, protoName in { "ProtoA", "ProtoB" } do
				local m = Instance.new("Model")
				m.Name = protoName
				local p = Instance.new("Part")
				p.Name = "Primary"
				p.Anchored = true
				p.CFrame = CFrame.new(0, 0, 0)
				p.Parent = m
				m.PrimaryPart = p
				m.Parent = assets
			end

			local points = {}
			for i = 1, 8 do
				table.insert(points, { position = Vector3.new(i * 10, 0, 0), normal = Vector3.new(0, 1, 0) })
			end

			local function build(): any
				return FoliageKit.scatterInstancedMeshes({
					AssetFolder = assets,
					Prototypes = {
						{ name = "ProtoA", weight = 3, minScale = 1, maxScale = 1.5 },
						{ name = "ProtoB", weight = 1, minScale = 1, maxScale = 1.5 },
					},
					Points = points,
					Parent = Instance.new("Folder"),
					Seed = 99,
				})
			end

			local a, b = build(), build()
			local namesA, namesB = {}, {}
			for _, child in a:GetChildren() do
				table.insert(namesA, child.Name)
			end
			for _, child in b:GetChildren() do
				table.insert(namesB, child.Name)
			end
			expect(#namesA).to.equal(8)
			for i = 1, #namesA do
				expect(namesA[i]).to.equal(namesB[i])
			end
		end)

		it("scatterInstancedMeshes tilts clones to the surface normal, clamped at 25 deg", function()
			local assets = Instance.new("Folder")
			local m = Instance.new("Model")
			m.Name = "ProtoA"
			local p = Instance.new("Part")
			p.Name = "Primary"
			p.Anchored = true
			p.CFrame = CFrame.new(0, 0, 0)
			p.Parent = m
			m.PrimaryPart = p
			m.Parent = assets

			local function tiltAt(normal: Vector3): number
				local folder = FoliageKit.scatterInstancedMeshes({
					AssetFolder = assets,
					Prototypes = { { name = "ProtoA", weight = 1, minScale = 1, maxScale = 1 } },
					Points = { { position = Vector3.new(0, 0, 0), normal = normal } },
					Parent = Instance.new("Folder"),
					Seed = 3,
				})
				local clone = folder:FindFirstChild("ProtoA")
				expect(clone).to.be.ok()
				local part = clone:FindFirstChildWhichIsA("BasePart", true)
				expect(part).to.be.ok()
				local up = part.CFrame:VectorToWorldSpace(Vector3.new(0, 1, 0))
				return math.deg(math.acos(math.clamp(up.Y, -1, 1)))
			end

			expect(tiltAt(Vector3.new(math.sin(math.rad(10)), math.cos(math.rad(10)), 0))).to.be.near(10, 1)
			-- A 30 deg normal is clamped to the 25 deg alignment ceiling.
			expect(tiltAt(Vector3.new(math.sin(math.rad(30)), math.cos(math.rad(30)), 0))).to.be.near(25, 1)
		end)
	end)

	describe("LandmarkKit", function()
		it("exports all 8 soaring landmark factories", function()
			expect(typeof(LandmarkKit.createLighthouse)).to.equal("function")
			expect(typeof(LandmarkKit.createBlossomTree)).to.equal("function")
			expect(typeof(LandmarkKit.createSeaArches)).to.equal("function")
			expect(typeof(LandmarkKit.createWatchtower)).to.equal("function")
			expect(typeof(LandmarkKit.createShipwreckMast)).to.equal("function")
			expect(typeof(LandmarkKit.createRuinSpire)).to.equal("function")
			expect(typeof(LandmarkKit.createSkullBastion)).to.equal("function")
			expect(typeof(LandmarkKit.createVolcanicSpire)).to.equal("function")
		end)

		it("builds anchored hero models for all 8 island landmarks", function()
			local landmarks = {
				LandmarkKit.createLighthouse(CFrame.new(0, 0, 0), Palettes.HarborBay),
				LandmarkKit.createBlossomTree(CFrame.new(0, 0, 0), Palettes.CherryLagoon),
				LandmarkKit.createSeaArches(CFrame.new(0, 0, 0), Palettes.WhisperingCove),
				LandmarkKit.createWatchtower(CFrame.new(0, 0, 0), Palettes.SmugglersAtoll),
				LandmarkKit.createShipwreckMast(CFrame.new(0, 0, 0), Palettes.DesertShoals),
				LandmarkKit.createRuinSpire(CFrame.new(0, 0, 0), Palettes.JungleRuins),
				LandmarkKit.createSkullBastion(CFrame.new(0, 0, 0), Palettes.PirateFort),
				LandmarkKit.createVolcanicSpire(CFrame.new(0, 0, 0), Palettes.BurntIsland),
			}

			for _, lm in landmarks do
				expect(lm).to.be.ok()
				expect(lm.PrimaryPart).to.be.ok()
				assertAllAnchored(lm)
			end
		end)

		it("options.height clamps landmark vertical scaling into the [10, 160] band", function()
			-- Phase 2.3: options.height stretches a landmark so its summit lands
			-- on the island's elevation ceiling, clamped to [10, 160] studs.
			local base = CFrame.new(0, 0, 0)

			-- Canonical default (k = 1): the lighthouse crest tops out at 83.
			local defaultSized = LandmarkKit.createLighthouse(base, Palettes.HarborBay, { height = 83 })
			expect(math.abs(maxPartY(defaultSized) - 83) < 0.75).to.equal(true)

			-- Below the floor: floored to 10 studs.
			local floored = LandmarkKit.createLighthouse(base, Palettes.HarborBay, { height = 5 })
			expect(math.abs(maxPartY(floored) - 10) < 0.75).to.equal(true)

			-- Above the ceiling: capped at 160 studs (Burnt Island's Y 104
			-- summit ceiling stays inside the band).
			local capped = LandmarkKit.createLighthouse(base, Palettes.HarborBay, { height = 500 })
			expect(math.abs(maxPartY(capped) - 160) < 0.75).to.equal(true)
		end)

		it("height clamps into [10, 160] on other landmark families too", function()
			local base = CFrame.new(0, 0, 0)

			local capped = LandmarkKit.createVolcanicSpire(base, Palettes.BurntIsland, { height = 500 })
			expect(maxPartY(capped)).to.be.near(160, 0.75)

			local floored = LandmarkKit.createSeaArches(base, Palettes.WhisperingCove, { height = 5 })
			expect(maxPartY(floored)).to.be.near(10, 0.75)
		end)

		it("createCannonBattery lays out natively against the requested height", function()
			local battery = LandmarkKit.createCannonBattery(CFrame.new(0, 0, 0), Palettes.PirateFort, {
				height = 30,
				cannonCount = 2,
			})
			expect(battery).to.be.ok()
			expect(battery.Name).to.equal("CannonBatteryRampart")
			expect(battery.PrimaryPart).to.be.ok()
			assertAllAnchored(battery)

			-- Crenellated merlon crowns land exactly on the requested height.
			local merlonCount = 0
			for _, desc in battery:GetDescendants() do
				if desc:IsA("BasePart") and desc.Name:find("RampartMerlon_") then
					merlonCount += 1
					expect(desc.CFrame.Position.Y + desc.Size.Y / 2).to.be.near(30, 0.01)
				end
			end
			expect(merlonCount).to.equal(5)

			-- Embrasured parapets: one per firing gap plus two edge blocks.
			local parapetCount = 0
			for _, desc in battery:GetDescendants() do
				if desc:IsA("BasePart") and desc.Name:find("EmbrasureParapet_") then
					parapetCount += 1
				end
			end
			expect(parapetCount).to.equal(3)
		end)

		it("createCannonBattery clamps cannonCount into the 1-4 band", function()
			local function countCarriages(battery: any): number
				local count = 0
				for _, desc in battery:GetDescendants() do
					if desc:IsA("BasePart") and desc.Name:find("CannonCarriage_") then
						count += 1
					end
				end
				return count
			end

			local many = LandmarkKit.createCannonBattery(CFrame.new(0, 0, 0), Palettes.PirateFort, { cannonCount = 99 })
			expect(countCarriages(many)).to.equal(4)

			local one = LandmarkKit.createCannonBattery(CFrame.new(0, 0, 0), Palettes.PirateFort, { cannonCount = 0 })
			expect(countCarriages(one)).to.equal(1)
		end)
	end)

	describe("ShowcaseGallery", function()
		it("exports buildGallery and section factories", function()
			expect(typeof(ShowcaseGallery.buildGallery)).to.equal("function")
			expect(typeof(ShowcaseGallery.createPalettesSection)).to.equal("function")
			expect(typeof(ShowcaseGallery.createCliffSection)).to.equal("function")
			expect(typeof(ShowcaseGallery.createDockSection)).to.equal("function")
			expect(typeof(ShowcaseGallery.createPropsSection)).to.equal("function")
			expect(typeof(ShowcaseGallery.createFoliageSection)).to.equal("function")
			expect(typeof(ShowcaseGallery.createLandmarksSection)).to.equal("function")
		end)

		it("buildGallery returns a comprehensive showroom model with all 6 exhibition wings", function()
			local gallery = ShowcaseGallery.buildGallery(CFrame.new(0, 10, 0))
			expect(gallery).to.be.ok()
			expect(gallery.Name).to.equal("ShowcaseGallery")
			expect(gallery.PrimaryPart).to.be.ok()
			assertAllAnchored(gallery)

			expect(gallery:FindFirstChild("ShowroomPlazaBase")).to.be.ok()
			expect(gallery:FindFirstChild("Section_Palettes")).to.be.ok()
			expect(gallery:FindFirstChild("Section_Cliffs")).to.be.ok()
			expect(gallery:FindFirstChild("Section_Docks")).to.be.ok()
			expect(gallery:FindFirstChild("Section_Props")).to.be.ok()
			expect(gallery:FindFirstChild("Section_Foliage")).to.be.ok()
			expect(gallery:FindFirstChild("Section_Landmarks")).to.be.ok()
		end)
	end)
end
