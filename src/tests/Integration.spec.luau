--!strict
-- Integration.spec.luau
-- TestEZ specification validating full Phase 3 Integration across:
-- 1. IslandService 8-island archipelago assembly & tagged commercial stands
-- 2. Outer island outposts with active interaction tags and dig sites
-- 3. CompassController canonical coordinates in POINTS
-- 4. CombatData.waters() classification of safe harbor and kraken waters
-- Specifications: 00-Docs/KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md (§1, §2.2, §3).

local AdminUsers = require("../shared/AdminUsers")
local ProfileData = require("../shared/ProfileData")
local ProductCatalog = require("../shared/ProductCatalog")
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")

--------------------------------------------------------------------------------
-- IslandService gate loader (C-36 TDD sweep). Since C-37 the registered
-- integration harness's ReplicatedStorage.Shared stub carries a REAL
-- Shared/AdminUsers child (run.luau requires the frozen module and binds it
-- exactly like ProfileData), so gate calls through TestShared.IslandService
-- work — the describe below pins that seam. This loader still exists because
-- the gate tests need a CONTROLLABLE ProfileService fake (loaded/unloaded
-- profiles swapped per case) and a sandboxed CollectionService store, which
-- the registered harness's shared mocks cannot provide per-test. Same posture
-- as ReceiptDecision.spec: the production module is compiled here with
-- loadstring into an environment stubbing exactly what it touches — the REAL
-- Shared/AdminUsers and ProfileData modules, the harness's real Telemetry, a
-- controllable ProfileService fake, and @lune/roblox instances for the world
-- boot. The production module is never reshaped.
--------------------------------------------------------------------------------

local function makeSignal(): any
	return {
		Connect = function(_self: any, _fn: any)
			return { Disconnect = function() end }
		end,
	}
end

-- Deterministic LCG Random mock (run.luau's createRandomMock shape — the
-- @lune/roblox Random type is not exposed in this build).
local function createRandomMock(): any
	local RandomMock = {}
	RandomMock.__index = RandomMock
	function RandomMock.new(seed: number?)
		local s = (seed or 1234567) % 2147483647
		if s <= 0 then
			s = s + 2147483646
		end
		return setmetatable({ _state = s }, RandomMock)
	end
	function RandomMock:NextNumber(min: number?, max: number?): number
		local low = min or 0
		local high = max or 1
		self._state = (self._state * 48271) % 2147483647
		local norm = (self._state - 1) / 2147483646
		return low + norm * (high - low)
	end
	function RandomMock:NextInteger(min: number, max: number): number
		self._state = (self._state * 48271) % 2147483647
		local norm = (self._state - 1) / 2147483646
		local res = math.floor(min + norm * (max - min + 1))
		return math.clamp(res, min, max)
	end
	return RandomMock
end

-- Instance proxy (run.luau's loadIslandIntegration shape, trimmed): real
-- @lune/roblox instances wrapped so signals the boot connects (ProximityPrompt
-- Triggered, remote OnServerEvent) exist, method calls forward unwrapped, and
-- property assignments unwrap proxied parents.
local function unwrapInstance(inst: any): any
	if type(inst) == "table" then
		local ok, val = pcall(function()
			return (inst :: any)._realInstance
		end)
		if ok and val ~= nil then
			return val
		end
	end
	return inst
end

local function makeInstanceWorld(): any
	local proxyMap = setmetatable({}, { __mode = "k" })

	local function wrapInstance(inst: any): any
		if inst == nil then
			return nil
		end
		local existing = proxyMap[inst]
		if existing ~= nil then
			return existing
		end
		local proxy: any = {
			_realInstance = inst,
			Triggered = makeSignal(),
			OnServerEvent = makeSignal(),
		}
		setmetatable(proxy, {
			__index = function(_t: any, k: any): any
				if k == "Triggered" or k == "OnServerEvent" then
					return proxy[k]
				end
				local val = (inst :: any)[k]
				if type(val) == "function" then
					return function(_self: any, ...)
						local args = { ... }
						for i = 1, select("#", ...) do
							args[i] = unwrapInstance(args[i])
						end
						return val(inst, unpack(args))
					end
				end
				return val
			end,
			__newindex = function(_t: any, k: any, v: any)
				(inst :: any)[k] = unwrapInstance(v)
			end,
		})
		proxyMap[inst] = proxy
		return proxy
	end

	local function safeInstanceNew(className: string, parent: any?): any
		local real = roblox.Instance.new(className)
		if parent ~= nil then
			real.Parent = unwrapInstance(parent)
		end
		return wrapInstance(real)
	end

	local workspaceProxy = safeInstanceNew("Folder")
	workspaceProxy.Name = "Workspace"
	return {
		Instance = { new = safeInstanceNew },
		Workspace = workspaceProxy,
	}
end

local function loadIslandServiceForGates(telemetry: any): any
	local control = { profile = nil :: any, loaded = false }

	local fakeProfileServiceSentinel = {}
	local fakeProfileService = {
		isLoaded = function(_player: any): boolean
			return control.loaded
		end,
		getProfile = function(_player: any): any
			return control.profile
		end,
		fireSync = function(_player: any) end,
	}

	local CollectionServiceMock: any = { tags = {} }
	function CollectionServiceMock:AddTag(inst: any, tag: string)
		self.tags[tag] = self.tags[tag] or {}
		self.tags[tag][inst] = true
	end
	function CollectionServiceMock:RemoveTag(inst: any, tag: string)
		if self.tags[tag] ~= nil then
			self.tags[tag][inst] = nil
		end
	end
	function CollectionServiceMock:HasTag(inst: any, tag: string): boolean
		return self.tags[tag] ~= nil and self.tags[tag][inst] == true
	end
	function CollectionServiceMock:GetTagged(tag: string): { any }
		local list = {}
		if self.tags[tag] ~= nil then
			for inst in pairs(self.tags[tag]) do
				table.insert(list, inst)
			end
		end
		return list
	end
	function CollectionServiceMock:GetInstanceAddedSignal(_tag: string)
		return makeSignal()
	end

	local world = makeInstanceWorld()
	local workspaceFolder = world.Workspace

	local sharedSentinels = { ProfileData = {}, Telemetry = {}, AdminUsers = {}, WorldConfig = {} }
	local worldConfigChunk = assert(loadstring(fs.readFile("src/shared/WorldConfig/init.luau"), "=WorldConfig"))
	setfenv(worldConfigChunk, setmetatable({ Vector3 = roblox.Vector3 }, { __index = getfenv() }))
	local fakeWorldConfig = worldConfigChunk()
	local sharedNode = {
		WaitForChild = function(_self: any, name: string): any
			return sharedSentinels[name]
		end,
	}
	local function makeRemoteMock(name: string): any
		return {
			Name = name,
			OnServerEvent = makeSignal(),
			FireClient = function(_self: any, _player: any, _itemId: any, _siteId: any) end,
		}
	end
	local remotesFolder: any = {
		DigTreasure = makeRemoteMock("DigTreasure"),
		DigResult = makeRemoteMock("DigResult"),
	}
	remotesFolder.WaitForChild = function(_self: any, name: string, _timeout: number?): any
		return remotesFolder[name]
	end
	local fakeReplicatedStorage = {
		WaitForChild = function(_self: any, name: string, _timeout: number?): any
			if name == "Shared" then
				return sharedNode
			elseif name == "Remotes" then
				return remotesFolder
			end
			error("IslandService gate loader: unexpected ReplicatedStorage child " .. tostring(name))
		end,
	}

	local fakePlayers = {
		PlayerAdded = makeSignal(),
		PlayerRemoving = makeSignal(),
		GetPlayers = function(_self: any)
			return {}
		end,
	}

	local archipelagoSentinel = {}
	local npcBuilderSentinel = {}
	local fakeScript: any = {
		Name = "IslandService",
		Parent = {
			WaitForChild = function(_self: any, name: string): any
				if name == "ProfileService" then
					return fakeProfileServiceSentinel
				end
				return nil
			end,
		},
		Islands = { ArchipelagoBuilder = archipelagoSentinel },
		NPCBuilder = npcBuilderSentinel,
	}

	local islandServiceEnv = {
		script = fakeScript,
		Instance = world.Instance,
		Vector3 = roblox.Vector3,
		Vector2 = roblox.Vector2,
		CFrame = roblox.CFrame,
		Color3 = roblox.Color3,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		NumberRange = roblox.NumberRange,
		Enum = roblox.Enum,
		Random = createRandomMock(),
		math = math,
		table = table,
		string = string,
		typeof = typeof,
		type = type,
		tostring = tostring,
		tonumber = tonumber,
		assert = assert,
		error = error,
		pcall = pcall,
		pairs = pairs,
		ipairs = ipairs,
		next = next,
		select = select,
		unpack = unpack,
		warn = warn,
		print = function() end,
		os = os,
		task = {
			spawn = function(_fn: any) end,
			wait = function(_seconds: number?) end,
			delay = function(_seconds: number, _fn: any) end,
		},
		game = {
			GetService = function(_self: any, serviceName: string): any
				if serviceName == "CollectionService" then
					return CollectionServiceMock
				elseif serviceName == "Debris" then
					return { AddItem = function(_self: any, _item: any, _lifetime: number?) end }
				elseif serviceName == "Players" then
					return fakePlayers
				elseif serviceName == "ReplicatedStorage" then
					return fakeReplicatedStorage
				elseif serviceName == "RunService" then
					return { Heartbeat = makeSignal() }
				elseif serviceName == "Workspace" then
					return workspaceFolder
				end
				error("IslandService gate loader: unexpected service " .. tostring(serviceName))
			end,
		},
	}
	setmetatable(islandServiceEnv, { __index = getfenv() })

	local path = "src/server/IslandService/init.luau"
	local source = fs.readFile(path)
	local chunk = assert(loadstring(source, "=" .. path))
	setfenv(chunk, islandServiceEnv)
	islandServiceEnv.require = function(target: any): any
		if target == sharedSentinels.ProfileData then
			return ProfileData
		elseif target == sharedSentinels.Telemetry then
			return telemetry
		elseif target == sharedSentinels.AdminUsers then
			return AdminUsers
		elseif target == sharedSentinels.WorldConfig then
			return fakeWorldConfig
		elseif target == fakeProfileServiceSentinel then
			return fakeProfileService
		elseif target == archipelagoSentinel then
			return {
				buildArchipelago = function(_root: any)
					local folder = world.Instance.new("Folder")
					folder.Name = "Islands"
					return folder
				end,
			}
		elseif target == npcBuilderSentinel then
			return {
				buildRig = function(_npcId: string, _spawnCFrame: any)
					return world.Instance.new("Model")
				end,
				ROOT_LIFT = 2.1,
			}
		end
		error("IslandService gate loader: unexpected require target " .. tostring(target))
	end
	-- `require` must resolve BEFORE the chunk runs (the module requires at load).
	local islandService = chunk()

	return {
		islandService = islandService,
		control = control,
	}
end

return function()
	local CombatData = TestShared.CombatData
	local CompassController = TestShared.CompassController
	local IslandService = TestShared.IslandService
	local Workspace = TestShared.Workspace
	local CollectionService = TestShared.CollectionService
	local Telemetry = TestShared.Telemetry
	local Roblox = TestShared.Roblox
	local Vector3 = Roblox.Vector3

	describe("Archipelago Assembly & Commercial Stands", function()
		it("builds the full 8-island archipelago in Workspace.Islands", function()
			expect(IslandService).to.be.ok()
			local islandsFolder = Workspace:FindFirstChild("Islands")
			expect(islandsFolder).to.be.ok()

			local expectedIslands = {
				"HarborIsland",
				"CherryIsland",
				"WhisperingCoveIsland",
				"SmugglersAtollIsland",
				"DesertIsland",
				"JungleIsland",
				"PirateFortIsland",
				"BurntIsland",
			}

			for _, islandName in ipairs(expectedIslands) do
				local island = islandsFolder:FindFirstChild(islandName)
				expect(island).to.be.ok()
			end
		end)

		it("creates the water plane and sea horizon covering the archipelago", function()
			local water = Workspace:FindFirstChild("Water")
			expect(water).to.be.ok()

			local horizon = Workspace:FindFirstChild("SeaHorizon")
			expect(horizon).to.be.ok()
			-- SPEC-ARCHIPELAGO-MODERNIZATION §4 item 4 + post-playtest polish (#35):
			-- horizon skirt 50000 x 1 x 50000 centered at Y = -0.55 so top sits flush
			-- at Y = -0.05 (seamless with terrain water pockets).
			expect(horizon.Size.X).to.equal(50000)
			expect(horizon.Size.Y).to.equal(1)
			expect(horizon.Size.Z).to.equal(50000)
			expect(math.abs(horizon.CFrame.Position.Y + 0.55) < 0.001).to.equal(true)
			expect(horizon.CFrame.Position.Z).to.equal(-3000)
			expect(horizon.CanCollide).to.equal(false)
		end)

		it("builds all tagged harbor commercial stands and VIP clubhouse", function()
			-- 1. VendorStand
			local vendorStand = Workspace:FindFirstChild("VendorStand")
			expect(vendorStand).to.be.ok()
			expect(CollectionService:HasTag(vendorStand, "VendorStand")).to.equal(true)

			-- 2. ShopStand
			local shopStand = Workspace:FindFirstChild("ShopStand")
			expect(shopStand).to.be.ok()
			expect(CollectionService:HasTag(shopStand, "ShopStand")).to.equal(true)

			-- 3. CartographerStand
			local cartographerStand = Workspace:FindFirstChild("CartographerStand")
			expect(cartographerStand).to.be.ok()
			expect(CollectionService:HasTag(cartographerStand, "CartographerStand")).to.equal(true)

			-- 4. DailyQuestBoard / QuestBoard
			local questBoard = Workspace:FindFirstChild("QuestBoard")
			expect(questBoard).to.be.ok()
			local hasQuestBoardTag = CollectionService:HasTag(questBoard, "QuestBoard")
				or CollectionService:HasTag(questBoard, "DailyQuestBoard")
			expect(hasQuestBoardTag).to.equal(true)

			-- 5. MuseumKiosk & starting MuseumPodiums
			local museumKiosk = Workspace:FindFirstChild("MuseumKiosk")
			expect(museumKiosk).to.be.ok()
			expect(CollectionService:HasTag(museumKiosk, "MuseumKiosk")).to.equal(true)

			local museumPodiums = CollectionService:GetTagged("MuseumPodium")
			expect(#museumPodiums >= 6).to.equal(true)

			-- 6. VIP clubhouse
			local vipClubhouse = Workspace:FindFirstChild("VipClubhouse")
			expect(vipClubhouse).to.be.ok()
			local hasVipTag = CollectionService:HasTag(vipClubhouse, "VipClubhouse")
				or CollectionService:HasTag(vipClubhouse, "VIP clubhouse")
			expect(hasVipTag).to.equal(true)
		end)
	end)

	describe("Outer Island Outposts & Dig Sites", function()
		local outerIslands = {
			"CherryLagoon",
			"WhisperingCove",
			"SmugglersAtoll",
			"DesertShoals",
			"JungleRuins",
			"PirateFort",
			"BurntIsland",
		}

		it("places active VendorStand and QuestBoard outposts on all 7 outer islands", function()
			for _, islandName in ipairs(outerIslands) do
				local standName = "VendorStand_" .. islandName
				local stand = Workspace:FindFirstChild(standName)
				expect(stand).to.be.ok()
				expect(CollectionService:HasTag(stand, "VendorStand")).to.equal(true)

				-- Verify interaction prompt exists
				local prompt = stand:FindFirstChildWhichIsA("ProximityPrompt")
				expect(prompt).to.be.ok()

				local boardName = "QuestBoard_" .. islandName
				local board = Workspace:FindFirstChild(boardName)
				expect(board).to.be.ok()
				expect(CollectionService:HasTag(board, "QuestBoard")).to.equal(true)
			end
		end)

		it("registers active dig sites across the archipelago", function()
			local digSites = CollectionService:GetTagged("DigSite")
			expect(#digSites >= 8).to.equal(true)

			-- Verify each dig site has an active prompt
			for _, site in ipairs(digSites) do
				local prompt = site:FindFirstChildWhichIsA("ProximityPrompt")
				expect(prompt).to.be.ok()
			end
		end)
	end)

	describe("CompassController Coordinates (§2.2)", function()
		it("carries all 8 canonical coordinates in POINTS", function()
			local POINTS = CompassController.POINTS
			expect(POINTS).to.be.ok()

			-- SPEC-ARCHIPELAGO-MODERNIZATION §1 rescaled centers.
			local canonicalCoords = {
				harbor = Vector3.new(-400, 2, 800),
				cherry_blossom = Vector3.new(1330, 2, -2320),
				whispering_cove = Vector3.new(-2480, 2, 2530),
				smugglers_atoll = Vector3.new(5140, 2, 450),
				desert = Vector3.new(6180, 2, -3700),
				jungle = Vector3.new(-3860, 2, -2660),
				pirate_fort = Vector3.new(-6290, 2, -5090),
				burnt = Vector3.new(3410, 2, -9590),
			}

			for key, coord in pairs(canonicalCoords) do
				local point = POINTS[key]
				expect(point).to.be.ok()
				expect((point - coord).Magnitude < 0.01).to.equal(true)
			end
		end)

		it("carries canonical coordinates for harbor commercial stands", function()
			-- SPEC-ARCHIPELAGO-MODERNIZATION Phase 4: harbor commerce moved to
			-- the arrival square (IslandService VENDOR_STAND_POSITION /
			-- MUSEUM_KIOSK_POSITION). The compass stand points must mirror the
			-- REAL built stand positions — read from the placed Workspace parts.
			local vendorStand = Workspace:FindFirstChild("VendorStand")
			expect(vendorStand).to.be.ok()
			-- NOTE: Lune cannot read Part.Position directly (missing default) —
			-- read CFrame.Position, identical world offset.
			expect((vendorStand.CFrame.Position - Vector3.new(-300, 3.5, 1460)).Magnitude < 0.01).to.equal(true)

			local museumKiosk = Workspace:FindFirstChild("MuseumKiosk")
			expect(museumKiosk).to.be.ok()
			expect((museumKiosk.CFrame.Position - Vector3.new(-255, 3.5, 1460)).Magnitude < 0.01).to.equal(true)

			local POINTS = CompassController.POINTS
			expect(POINTS.vendor).to.be.ok()
			expect((POINTS.vendor - vendorStand.CFrame.Position).Magnitude < 0.01).to.equal(true)

			expect(POINTS.museum).to.be.ok()
			expect((POINTS.museum - museumKiosk.CFrame.Position).Magnitude < 0.01).to.equal(true)
		end)

		it("exports human-readable display names for all 8 islands", function()
			local displayNames = {
				harbor = "Harbor",
				cherry_blossom = "Cherry Blossom",
				whispering_cove = "Whispering Cove",
				smugglers_atoll = "Smuggler's Atoll",
				desert = "Desert",
				jungle = "Jungle",
				pirate_fort = "Pirate Fort",
				burnt = "Burnt",
			}

			for id, expectedName in pairs(displayNames) do
				local name = CompassController.islandDisplayName(id)
				expect(name).to.equal(expectedName)
			end
		end)
	end)

	describe("CombatData Waters Classification", function()
		it("classifies the harbor safe zone correctly (zero threat odds)", function()
			local harborCenter = Vector3.new(-400, 0, 800)
			expect(CombatData.waters(harborCenter)).to.equal("harbor")

			-- Rescaled safe circle (1130 studs = 650 × 1.732 grid factor)
			-- now covers the world origin and the whole §1 footprint.
			local insideSafeZone = Vector3.new(-400 + 400, 0, 800)
			expect(CombatData.waters(insideSafeZone)).to.equal("harbor")

			local nearSafeZoneEdge = Vector3.new(-400, 0, 800 + 1120)
			expect(CombatData.waters(nearSafeZoneEdge)).to.equal("harbor")

			-- Safe harbor has zero threat odds
			local harborOdds = CombatData.ENCOUNTER_ODDS.harbor
			expect(harborOdds).to.be.ok()
			expect(harborOdds.skiff).to.equal(0)
			expect(harborOdds.kraken).to.equal(0)
		end)

		it("classifies kraken waters at Z <= -8500 correctly", function()
			local openKrakenTrench = Vector3.new(0, 0, -8600)
			expect(CombatData.waters(openKrakenTrench)).to.equal("deepKrakenBand")

			local deepKrakenTrench = Vector3.new(-1000, 0, -9000)
			expect(CombatData.waters(deepKrakenTrench)).to.equal("deepKrakenBand")

			-- Kraken waters have positive kraken encounter odds
			local krakenOdds = CombatData.ENCOUNTER_ODDS.deepKrakenBand
			expect(krakenOdds).to.be.ok()
			expect(krakenOdds.kraken > 0).to.equal(true)
		end)

		it("classifies open sea outside harbor and island zones as midSea", function()
			local openSea = Vector3.new(0, 0, 4000)
			expect(CombatData.waters(openSea)).to.equal("midSea")

			local openSeaNorth = Vector3.new(-400, 0, 1940)
			expect(CombatData.waters(openSeaNorth)).to.equal("midSea")
		end)
	end)

	--------------------------------------------------------------------------------
	-- Island unlock gates & admin bypass (issue #17 admin pin; C-36 TDD sweep)
	--
	-- Runs against the spec-loaded IslandService (real Shared/AdminUsers): a
	-- non-admin with no readable profile must NOT pass a chart gate, the
	-- pinned admin UserId bypasses every gate before any profile read, and the
	-- unlock telemetry fires once per island per session.
	--------------------------------------------------------------------------------

	describe("Island unlock gates & admin bypass", function()
		local ADMIN_USER_ID = 971637216 -- Shared/AdminUsers.ADMIN_USER_IDS pin
		local nonAdmin = { UserId = 42, Name = "RegularPlayer" }
		local admin = { UserId = ADMIN_USER_ID, Name = "MaxGalaxy555" }
		local UNGATED_ISLANDS = { "harbor", "cherry_blossom", "whispering_cove", "smugglers_atoll", "pirate_fort" }
		local gateLoad = loadIslandServiceForGates(Telemetry)
		local GateIslandService = gateLoad.islandService
		local gateControl = gateLoad.control

		local function countUnlockedEvents(): number
			local count = 0
			for _, envelope in ipairs(Telemetry.flush()) do
				if envelope.event == "IslandUnlocked" then
					count += 1
				end
			end
			return count
		end

		it("locks every gated island for a non-admin when no profile is loaded (fail-closed)", function()
			gateControl.loaded = false
			gateControl.profile = nil
			for _, gate in ipairs(GateIslandService.ISLAND_GATES) do
				expect(GateIslandService.isIslandUnlocked(nonAdmin, gate.islandId)).to.equal(false)
			end
		end)

		it("keeps ungated islands unlocked for a non-admin (no gate config)", function()
			for _, islandId in ipairs(UNGATED_ISLANDS) do
				expect(GateIslandService.isIslandUnlocked(nonAdmin, islandId)).to.equal(true)
			end
		end)

		it("unlocks a gated island exactly when the loaded profile owns its chart", function()
			gateControl.loaded = true
			gateControl.profile = { mapsOwned = { desert_chart = true } }
			expect(GateIslandService.isIslandUnlocked(nonAdmin, "desert")).to.equal(true)
			expect(GateIslandService.isIslandUnlocked(nonAdmin, "jungle")).to.equal(false)
			expect(GateIslandService.isIslandUnlocked(nonAdmin, "burnt")).to.equal(false)

			-- A loaded profile without the chart, or with a corrupt mapsOwned
			-- value, stays locked (fail-closed, not throw).
			gateControl.profile = { mapsOwned = {} }
			expect(GateIslandService.isIslandUnlocked(nonAdmin, "desert")).to.equal(false)
			gateControl.profile = { mapsOwned = "junk" }
			expect(GateIslandService.isIslandUnlocked(nonAdmin, "desert")).to.equal(false)

			gateControl.loaded = false
			gateControl.profile = nil
		end)

		it("bypasses every gate for the pinned admin UserId before any profile read", function()
			gateControl.loaded = false
			gateControl.profile = nil
			for _, gate in ipairs(GateIslandService.ISLAND_GATES) do
				expect(GateIslandService.isIslandUnlocked(admin, gate.islandId)).to.equal(true)
			end
		end)

		it("treats an unknown islandId as unlocked (no gate config exists for it)", function()
			expect(GateIslandService.isIslandUnlocked(nonAdmin, "mystery_island")).to.equal(true)
		end)

		it("carries the three chart gates in CHART_LADDER order (desert 1 → jungle 2 → burnt 3)", function()
			local expectedChartIds = { desert = "desert_chart", jungle = "jungle_chart", burnt = "burnt_chart" }
			expect(#GateIslandService.ISLAND_GATES).to.equal(3)
			for index, gate in ipairs(GateIslandService.ISLAND_GATES) do
				expect(gate.unlockIndex).to.equal(index)
				expect(gate.chartId).to.equal(expectedChartIds[gate.islandId])
			end
		end)

		it("setIslandUnlocked rejects unknown ids and locked non-admins without telemetry", function()
			gateControl.loaded = false
			gateControl.profile = nil
			Telemetry.flush()
			expect(GateIslandService.setIslandUnlocked(nonAdmin, "mystery_island")).to.equal(false)
			expect(GateIslandService.setIslandUnlocked(nonAdmin, "desert")).to.equal(false)
			expect(countUnlockedEvents()).to.equal(0)
		end)

		it("setIslandUnlocked announces each gated island exactly once for an admin", function()
			Telemetry.flush()
			for _, gate in ipairs(GateIslandService.ISLAND_GATES) do
				expect(GateIslandService.setIslandUnlocked(admin, gate.islandId)).to.equal(true)
			end
			-- Same-session repeat for an already-announced island: no new event.
			for _, gate in ipairs(GateIslandService.ISLAND_GATES) do
				expect(GateIslandService.setIslandUnlocked(admin, gate.islandId)).to.equal(true)
			end
			expect(countUnlockedEvents()).to.equal(#GateIslandService.ISLAND_GATES)
		end)
	end)

	--------------------------------------------------------------------------------
	-- Harness shared-stub AdminUsers seam (C-37 remediation). IslandService's
	-- `require(...Shared.AdminUsers)` must resolve to the REAL frozen module
	-- through TestShared.IslandService (run.luau loads it exactly like
	-- ProfileData), not an empty fall-through table — otherwise ANY gate call
	-- through the harness crashes at AdminUsers.isAdminUserId.
	--------------------------------------------------------------------------------

	describe("IslandService harness shared-stub AdminUsers seam", function()
		local admin = { UserId = AdminUsers.ADMIN_USER_IDS[1], Name = "MaxGalaxy555" }
		local nonAdmin = { UserId = 42, Name = "RegularPlayer" }

		it(
			"resolves the real AdminUsers pin: the pinned admin bypasses every gate through TestShared.IslandService",
			function()
				for _, gate in ipairs(IslandService.ISLAND_GATES) do
					expect(IslandService.isIslandUnlocked(admin, gate.islandId)).to.equal(true)
				end
			end
		)

		it(
			"fail-closes a gated island for a non-admin with no readable profile through TestShared.IslandService",
			function()
				expect(IslandService.isIslandUnlocked(nonAdmin, "desert")).to.equal(false)
			end
		)
	end)

	--------------------------------------------------------------------------------
	-- Marked dig-site accounting (spawnMarkedSite / despawnMarkedSite — the
	-- QuestService §9.5 free-map seam the World builder documents).
	--
	-- Since C-37 the harness CollectionService mock culls a destroyed
	-- instance's tags (hooked on the wrapped-instance proxy Destroy path in
	-- run.luau), mirroring production Destroy semantics — GetTagged no longer
	-- over-counts despawned pads, and the GetTagged test below pins that.
	-- Live pads are ALSO counted through Workspace children as an independent
	-- check that the despawn really removes the pad from the world.
	--------------------------------------------------------------------------------

	describe("Marked dig-site accounting", function()
		local DAY = 19400
		local HOST_ISLANDS = { "cherry_blossom", "desert", "jungle", "burnt" }

		local function liveMarkedPads(): { any }
			local pads = {}
			for _, child in ipairs(Workspace:GetChildren()) do
				if child:IsA("BasePart") and child.Name == "DigPad_marked_" .. tostring(DAY) then
					table.insert(pads, child)
				end
			end
			return pads
		end

		it("validates its inputs (unknown island, wrong types, negative day)", function()
			IslandService.despawnMarkedSite()
			expect(IslandService.spawnMarkedSite("harbor", DAY)).to.equal(false)
			expect(IslandService.spawnMarkedSite(nil, DAY)).to.equal(false)
			expect(IslandService.spawnMarkedSite("cherry_blossom", "19400")).to.equal(false)
			expect(IslandService.spawnMarkedSite("cherry_blossom", -1)).to.equal(false)
			expect(#liveMarkedPads()).to.equal(0)
		end)

		it("spawns exactly one tagged pad per host island with the marked_<day> siteId", function()
			for _, islandId in ipairs(HOST_ISLANDS) do
				IslandService.despawnMarkedSite()
				expect(IslandService.spawnMarkedSite(islandId, DAY)).to.equal(true)
				local pads = liveMarkedPads()
				expect(#pads).to.equal(1)
				local pad = pads[1]
				expect(pad:GetAttribute("siteId")).to.equal("marked_" .. tostring(DAY))
				expect(pad:GetAttribute("islandId")).to.equal(islandId)
				expect(CollectionService:HasTag(pad, "DigSite")).to.equal(true)
				expect(CollectionService:HasTag(pad, "MarkedSite")).to.equal(true)
				expect(pad:FindFirstChildWhichIsA("ProximityPrompt")).to.be.ok()
			end
			IslandService.despawnMarkedSite()
		end)

		it("keeps one pad per day: re-spawning on another island despawns the previous pad", function()
			IslandService.despawnMarkedSite()
			expect(IslandService.spawnMarkedSite("cherry_blossom", DAY)).to.equal(true)
			expect(IslandService.spawnMarkedSite("desert", DAY)).to.equal(true)
			expect(#liveMarkedPads()).to.equal(1)
			expect(liveMarkedPads()[1]:GetAttribute("islandId")).to.equal("desert")
			expect(Workspace:FindFirstChild("DigPad_marked_" .. tostring(DAY))).to.be.ok()
			IslandService.despawnMarkedSite()
		end)

		it("despawn removes the pad and is idempotent (double despawn is a no-op)", function()
			IslandService.despawnMarkedSite()
			expect(IslandService.spawnMarkedSite("cherry_blossom", DAY)).to.equal(true)
			IslandService.despawnMarkedSite()
			IslandService.despawnMarkedSite()
			expect(#liveMarkedPads()).to.equal(0)
		end)

		it("a rejected spawn creates no pad and does not disturb a live one", function()
			IslandService.despawnMarkedSite()
			expect(IslandService.spawnMarkedSite("harbor", DAY)).to.equal(false)
			expect(#liveMarkedPads()).to.equal(0)
			expect(IslandService.spawnMarkedSite("cherry_blossom", DAY)).to.equal(true)
			expect(IslandService.spawnMarkedSite(nil, DAY)).to.equal(false)
			expect(IslandService.spawnMarkedSite("cherry_blossom", -1)).to.equal(false)
			expect(#liveMarkedPads()).to.equal(1)
			IslandService.despawnMarkedSite()
		end)

		it("GetTagged no longer counts a despawned pad (Destroy culls tags, mirroring production)", function()
			IslandService.despawnMarkedSite()
			expect(IslandService.spawnMarkedSite("cherry_blossom", DAY)).to.equal(true)
			expect(#CollectionService:GetTagged("MarkedSite")).to.equal(1)
			expect(IslandService.spawnMarkedSite("desert", DAY)).to.equal(true)
			-- Production Destroy semantics: the old pad's tags die with the
			-- instance, so exactly ONE marked pad stays tagged — the new one.
			local tagged = CollectionService:GetTagged("MarkedSite")
			expect(#tagged).to.equal(1)
			expect(tagged[1]:GetAttribute("islandId")).to.equal("desert")
			IslandService.despawnMarkedSite()
			expect(#CollectionService:GetTagged("MarkedSite")).to.equal(0)
		end)
	end)

	--------------------------------------------------------------------------------
	-- Dockside NPC spawn (IslandService buildNpcs — the §5.1 8 canonical rigs)
	--------------------------------------------------------------------------------

	describe("Dockside NPC spawn", function()
		it("builds exactly one rig per canonical NPC into Workspace.NPCs at boot", function()
			local npcsFolder = Workspace:FindFirstChild("NPCs")
			expect(npcsFolder).to.be.ok()
			-- harbor_master + the 7 outer-island NPCs (SPEC-DIALOGUE-INTEGRATION §5.1)
			expect(#npcsFolder:GetChildren()).to.equal(8)
		end)
	end)

	--------------------------------------------------------------------------------
	-- QuestService daily layer (the QuestHarness fake ProfileService/remote
	-- seams from run.luau's loadQuestService; C-36 TDD sweep)
	--
	-- The fake profile is boardDay = 0 so the FIRST notify hook runs the daily
	-- trigger; the trigger stamps profile.daily.boardDay = today, after which
	-- every value-independent assertion below is deterministic (no wall-clock
	-- arithmetic in the spec itself).
	--------------------------------------------------------------------------------

	describe("QuestService daily trigger", function()
		local QuestService = TestShared.QuestService
		local QuestHarness = TestShared.QuestHarness

		local function freshProfile(): any
			return {
				doubloons = 0,
				treasureInventory = {},
				questFlags = {},
				vip = false,
				mapsOwned = {},
				boosterActiveUntil = 0,
				streakDays = 0,
				lastActiveDay = 0,
				streakGraceLastDay = 0,
				streakRepair = { offerDay = 0, previousStreak = 0 },
				daily = {
					boardDay = 0,
					questIds = nil,
					progress = {},
					claimed = {},
					freeMapDay = 0,
					freeMapIsland = "",
					freeMapUsed = true,
				},
			}
		end

		local function resetHarness(profile: any): any
			QuestHarness.profile = profile
			QuestHarness.events = {}
			return profile
		end

		local function deltasFor(source: string?): { any }
			local deltas = {}
			for _, event in ipairs(QuestHarness.events) do
				if event.kind == "delta" and (source == nil or event.source == source) then
					table.insert(deltas, event)
				end
			end
			return deltas
		end

		it("rolls a 3-slot board (one quest per slot) for a brand-new profile without a ladder payout", function()
			local profile = resetHarness(freshProfile())
			local player = { UserId = 201 }
			-- Trigger the daily roll via a no-op task id so the test is independent
			-- of which quests today's UTC day rolled onto the board.
			QuestService.notifyTaskCompleted(player, "unknown_task") -- first profile-touch of the UTC day

			local board = QuestService.getBoardQuestIds(player)
			expect(board).to.be.ok()
			expect(#board).to.equal(3)
			local slotsSeen = {}
			for _, questId in ipairs(board) do
				local def = ProfileData.DAILY_QUEST_CATALOG[questId]
				expect(def).to.be.ok()
				slotsSeen[def.slot] = (slotsSeen[def.slot] or 0) + 1
			end
			expect(slotsSeen.easy).to.equal(1)
			expect(slotsSeen.medium).to.equal(1)
			expect(slotsSeen.hard).to.equal(1)

			-- A brand-new streak is 1: below the §9.4 ladder's first rung, so the
			-- trigger pays nothing and the balance is untouched.
			expect(#deltasFor("streak")).to.equal(0)
			expect(profile.doubloons).to.equal(0)

			-- §9.5: the free marked map is freshly granted and unused.
			expect(profile.daily.freeMapUsed).to.equal(false)
			expect(ProfileData.ISLAND_IDS[profile.daily.freeMapIsland]).to.equal(true)

			-- The trigger fires exactly once per player-UTC-day (§9.4 step 6).
			local boardDay = profile.daily.boardDay
			QuestService.notifyAmbushWon(player)
			expect(profile.daily.boardDay).to.equal(boardDay)
		end)

		it("hosts the free marked map on the highest-tier island the player owns a chart for", function()
			local profile = resetHarness(freshProfile())
			profile.mapsOwned = { burnt_chart = true }
			QuestService.notifySailed({ UserId = 202 }, 10)
			expect(profile.daily.freeMapIsland).to.equal("burnt")
		end)

		it("opens the §9.4 step 4 repair offer around the pre-break streak on a ≥2-day rollover", function()
			local profile = resetHarness(freshProfile())
			profile.streakDays = 12
			profile.streakRepair.previousStreak = 12 -- the layer's last-known-streak shadow
			local player = { UserId = 203 }
			QuestService.notifySailed(player, 10)
			expect(profile.streakDays).to.equal(1) -- provisional post-break value
			expect(profile.streakRepair.offerDay).to.equal(profile.daily.boardDay) -- opens today
			expect(profile.streakRepair.previousStreak).to.equal(12) -- pre-break streak preserved
		end)

		it("pays the §9.4 step 2 ladder for the port-grown streak on a gap-1 join", function()
			local profile = resetHarness(freshProfile())
			local player = { UserId = 204 }
			QuestService.notifySailed(player, 10) -- first trigger stamps boardDay = today (T)
			local today = profile.daily.boardDay

			-- Simulate the port's gap-1 join: streak 1 → 2, board last rolled T-1.
			profile.daily.boardDay = today - 1
			profile.lastActiveDay = today
			profile.streakDays = 2
			profile.streakRepair.previousStreak = 1 -- the shadow left at day T-1
			profile.doubloons = 0

			QuestService.notifySailed(player, 10) -- re-trigger on the gap-1 join
			expect(profile.streakDays).to.equal(2)
			expect(profile.doubloons).to.equal(25) -- STREAK_LADDER[2]
			local streakDeltas = deltasFor("streak")
			expect(#streakDeltas).to.equal(1)
			expect(streakDeltas[1].amount).to.equal(25)
		end)

		it("restores the §9.4 step 3 grace continuation from the shadow on a gap-2 join", function()
			local profile = resetHarness(freshProfile())
			local player = { UserId = 205 }
			QuestService.notifySailed(player, 10)
			local today = profile.daily.boardDay

			-- Simulate the port's gap-2 join: provisional reset to 1, shadow = 5.
			profile.daily.boardDay = today - 2
			profile.lastActiveDay = today
			profile.streakDays = 1
			profile.streakRepair.previousStreak = 5
			profile.doubloons = 0

			QuestService.notifySailed(player, 10) -- re-trigger on the gap-2 join
			expect(profile.streakDays).to.equal(6) -- shadow + 1, NOT the provisional 2
			expect(profile.doubloons).to.equal(100) -- STREAK_LADDER[6]
			expect(profile.streakGraceLastDay).to.equal(today) -- grace consumed today
		end)

		it("normalizes an expired repair offer and clears progress on the next day's trigger", function()
			local profile = resetHarness(freshProfile())
			local player = { UserId = 206 }
			QuestService.notifySailed(player, 10)
			local boardDay = profile.daily.boardDay

			-- Complete a dig (marks the day-scoped island flag), then let an
			-- ancient offer age out and roll the next day. The re-trigger rides a
			-- hook that maps to NO quest (unknown task id) so the assertions below
			-- see the trigger's own reset, not the hook's post-reset increment.
			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true)
			profile.streakRepair.offerDay = 100 -- an unrepaired offer from an earlier day
			profile.streakRepair.previousStreak = 9
			profile.daily.boardDay = 0 -- the daily layer has not run "today" yet
			profile.lastActiveDay = boardDay -- the port ran today (JOIN branch)

			QuestService.notifyTaskCompleted(player, "unknown_task")
			expect(profile.streakRepair.offerDay).to.equal(0)
			expect(profile.streakRepair.previousStreak).to.equal(profile.streakDays)
			-- The board re-rolled: progress and claimed are wiped, the day-scoped
			-- distinct-island dig set is cleared (§9.2 step 3).
			expect(profile.daily.questIds).to.be.ok()
			expect(#profile.daily.questIds).to.equal(3)
			expect(next(profile.daily.progress) == nil).to.equal(true)
			expect(next(profile.daily.claimed) == nil).to.equal(true)
			for flagKey in pairs(profile.questFlags) do
				local isDayScoped = string.sub(flagKey, 1, #"DailyDigIsland_") == "DailyDigIsland_"
				expect(isDayScoped).to.equal(false)
			end
		end)
	end)

	--------------------------------------------------------------------------------
	-- QuestService notify hooks & quest pool. The fixed drive sequence below
	-- completes EVERY quest in the catalog, so the assertions hold no matter
	-- which 3 ids the deterministic roll puts on today's board.
	--------------------------------------------------------------------------------

	describe("QuestService notify hooks & quest pool", function()
		local QuestService = TestShared.QuestService
		local QuestHarness = TestShared.QuestHarness

		-- Mirrors QuestService's private QUEST_TARGETS (the numeric form of the
		-- §9.2 objective column; the Phase-2 pool widening included).
		local QUEST_TARGETS: { [string]: number } = {
			dig_three_cherry = 3,
			sell_hundred = 100,
			sail_two_k = 2000,
			deliver_petal_box = 1,
			desert_wreck_two = 2,
			win_ambush = 1,
			donate_artifact = 1,
			jungle_wood = 1,
			light_beacon = 1,
			three_island_dig = 3,
			dig_any_five = 5,
			two_island_dig = 2,
			three_sales = 3,
			sail_five_k = 5000,
			sell_five_hundred = 500,
			donate_two_artifacts = 2,
			ambush_two_wins = 2,
			jungle_fruit = 3,
			desert_wreck_five = 5,
		}

		local function freshProfile(): any
			return {
				doubloons = 0,
				treasureInventory = {},
				questFlags = {},
				vip = false,
				mapsOwned = {},
				boosterActiveUntil = 0,
				streakDays = 0,
				lastActiveDay = 0,
				streakGraceLastDay = 0,
				streakRepair = { offerDay = 0, previousStreak = 0 },
				daily = {
					boardDay = 0,
					questIds = nil,
					progress = {},
					claimed = {},
					freeMapDay = 0,
					freeMapIsland = "",
					freeMapUsed = true,
				},
			}
		end

		local function resetHarness(profile: any): any
			QuestHarness.profile = profile
			QuestHarness.events = {}
			return profile
		end

		-- Drives every catalog quest to completion through the server-only
		-- notify* API: 5 cherry digs + 5 desert-wreck digs + 1 jungle dig, 5
		-- sales of 100, one 5,000-stud sail, 2 ambush wins, 2 donations, the
		-- wood/fruit gathers, the beacon install and the petal-box task.
		local function driveAllQuests(player: any)
			for _ = 1, 5 do
				QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true)
			end
			for _ = 1, 5 do
				QuestService.notifyDig(player, "desert", "desert_wreck_a", true)
			end
			QuestService.notifyDig(player, "jungle", "jungle_ruin_a", true)
			for _ = 1, 5 do
				QuestService.notifySold(player, 100)
			end
			QuestService.notifySailed(player, 5000)
			QuestService.notifyAmbushWon(player)
			QuestService.notifyAmbushWon(player)
			QuestService.notifyDonated(player, "shell")
			QuestService.notifyDonated(player, "shell")
			QuestService.notifyGather(player, "rareWood")
			QuestService.notifyGather(player, "spireFruit")
			QuestService.notifyGather(player, "spireFruit")
			QuestService.notifyGather(player, "spireFruit")
			QuestService.notifyBeaconInstalled(player)
			QuestService.notifyTaskCompleted(player, "petal_box")
		end

		it("completes every board quest via the notify hooks (auto-grant, source quest, sync→delta order)", function()
			local profile = resetHarness(freshProfile())
			local player = { UserId = 301 }
			-- Trigger the daily roll via a no-op task id so board[1] starts at 0
			-- regardless of which quest today's UTC day rolled (e.g. sail_two_k).
			QuestService.notifyTaskCompleted(player, "unknown_task") -- daily trigger rolls the board
			local board = QuestService.getBoardQuestIds(player)
			expect(board).to.be.ok()

			driveAllQuests(player)

			local expectedTotal = 0
			for _, questId in ipairs(board) do
				local def = ProfileData.DAILY_QUEST_CATALOG[questId]
				expect(def).to.be.ok()
				expect(profile.daily.claimed[questId]).to.equal(true)
				expect(profile.daily.progress[questId]).to.equal(QUEST_TARGETS[questId])
				expectedTotal += def.reward
			end
			expect(profile.doubloons).to.equal(expectedTotal)

			local deltaCount = 0
			local lastKind = nil
			for _, event in ipairs(QuestHarness.events) do
				if event.kind == "delta" then
					-- PROTOCOL §5.1 covenant: ProfileSync STRICTLY precedes every
					-- DoubloonDelta, and quest payouts use the §11.3 "quest" source.
					expect(lastKind).to.equal("sync")
					expect(event.source).to.equal("quest")
					deltaCount += 1
				end
				lastKind = event.kind
			end
			expect(deltaCount).to.equal(#board)
		end)

		it("never progresses off-board pool ids (the widened pool pays nothing off-board)", function()
			local profile = resetHarness(freshProfile())
			local player = { UserId = 302 }
			-- Trigger the daily roll via a no-op task id so board[1] starts at 0
			-- regardless of which quest today's UTC day rolled (e.g. sail_two_k).
			QuestService.notifyTaskCompleted(player, "unknown_task") -- daily trigger rolls the board
			-- Freeze the board to a fixed trio: every dig/sell/gather id below is
			-- then off-board regardless of today's roll.
			profile.daily.questIds = { "sail_two_k", "win_ambush", "light_beacon" }
			profile.daily.progress = {}
			profile.daily.claimed = {}
			local doubloonsBefore = profile.doubloons

			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true)
			QuestService.notifySold(player, 100)
			QuestService.notifyGather(player, "rareWood")
			QuestService.notifyTaskCompleted(player, "petal_box")

			expect(profile.doubloons).to.equal(doubloonsBefore)
			for _, questId in ipairs({ "dig_three_cherry", "sell_hundred", "jungle_wood", "deliver_petal_box" }) do
				expect(profile.daily.claimed[questId]).to.equal(nil)
				expect(profile.daily.progress[questId]).to.equal(nil)
			end
		end)

		it("drops malformed hook payloads silently (zero client authority, §9.2 step 4)", function()
			local profile = resetHarness(freshProfile())
			local player = { UserId = 303 }
			-- The trigger rides a hook that maps to NO quest so the progress table
			-- stays empty apart from the malformed calls below.
			QuestService.notifyTaskCompleted(player, "unknown_task")
			local doubloonsBefore = profile.doubloons

			QuestService.notifyDig(player, nil, "cherry_blossom", true)
			QuestService.notifyDig(player, "cherry_blossom", nil, true)
			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", "yes")
			QuestService.notifyDig(player, "not_an_island", "cherry_blossom", true)
			QuestService.notifySold(player, 0)
			QuestService.notifySold(player, -50)
			QuestService.notifySold(player, 0 / 0)
			QuestService.notifySold(player, math.huge)
			QuestService.notifySold(player, "100")
			QuestService.notifySailed(player, -10)
			QuestService.notifySailed(player, 20001) -- over the hook sanity cap
			QuestService.notifyDonated(player, "not_a_catalog_item")
			QuestService.notifyGather(player, "not_a_catalog_item")

			expect(profile.doubloons).to.equal(doubloonsBefore)
			expect(next(profile.daily.progress) == nil).to.equal(true)
		end)

		it("counts successful digs only for dig_any_five but wreck digs either way", function()
			local profile = resetHarness(freshProfile())
			local player = { UserId = 304 }
			-- Trigger the daily roll via a no-op task id so board[1] starts at 0
			-- regardless of which quest today's UTC day rolled (e.g. sail_two_k).
			QuestService.notifyTaskCompleted(player, "unknown_task") -- daily trigger rolls the board
			-- Pin the board so dig_any_five and desert_wreck_two are both on it.
			profile.daily.questIds = { "dig_any_five", "desert_wreck_two", "jungle_wood" }
			profile.daily.progress = {}
			profile.daily.claimed = {}

			-- 2 successful cherry digs (below dig_any_five's target 5), then 2
			-- UNSUCCESSFUL desert wreck digs (count for the wreck quest either way).
			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true)
			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true)
			QuestService.notifyDig(player, "desert", "desert_wreck_a", false)
			QuestService.notifyDig(player, "desert", "desert_wreck_b", false)

			expect(profile.daily.progress.dig_any_five).to.equal(2) -- unsuccessful digs excluded
			expect(profile.daily.progress.desert_wreck_two).to.equal(2) -- "2 digs", not "2 successful digs"
			expect(profile.daily.claimed.desert_wreck_two).to.equal(true)
			expect(profile.daily.claimed.dig_any_five).to.equal(nil)
		end)

		it("advances distinct-island dig quests once per NEWLY marked island", function()
			local profile = resetHarness(freshProfile())
			local player = { UserId = 305 }
			QuestService.notifySailed(player, 10)
			profile.daily.questIds = { "two_island_dig", "three_island_dig", "sail_two_k" }
			profile.daily.progress = {}
			profile.daily.claimed = {}

			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true)
			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true) -- same island: no advance
			expect(profile.daily.progress.two_island_dig).to.equal(1)
			expect(profile.daily.progress.three_island_dig).to.equal(1)

			QuestService.notifyIslandDigSet(player, "desert")
			QuestService.notifyIslandDigSet(player, "jungle")
			QuestService.notifyIslandDigSet(player, "jungle") -- repeat: no advance

			expect(profile.daily.progress.two_island_dig).to.equal(2)
			expect(profile.daily.progress.three_island_dig).to.equal(3)
			expect(profile.daily.claimed.two_island_dig).to.equal(true)
			expect(profile.daily.claimed.three_island_dig).to.equal(true)
		end)

		it("scales board-quest payouts by the frozen booster multiplier with half-up rounding", function()
			local profile = resetHarness(freshProfile())
			profile.boosterActiveUntil = 2000000000 -- far-future unix seconds: booster live
			local player = { UserId = 306 }
			-- Trigger the daily roll via a no-op task id so board[1] starts at 0
			-- regardless of which quest today's UTC day rolled (e.g. sail_two_k).
			QuestService.notifyTaskCompleted(player, "unknown_task") -- daily trigger rolls the board
			local board = QuestService.getBoardQuestIds(player)

			driveAllQuests(player)

			local expectedTotal = 0
			for _, questId in ipairs(board) do
				local reward = ProfileData.DAILY_QUEST_CATALOG[questId].reward
				expectedTotal += math.floor(reward * ProductCatalog.BOOSTER_FINE_PRINT.multiplier + 0.5)
			end
			expect(profile.doubloons).to.equal(expectedTotal)
		end)

		it("notifyDialogueQuest advances only on-board catalog ids (fail-closed seam)", function()
			local profile = resetHarness(freshProfile())
			local player = { UserId = 307 }
			-- Trigger the daily roll via a no-op task id so board[1] starts at 0
			-- regardless of which quest today's UTC day rolled (e.g. sail_two_k).
			QuestService.notifyTaskCompleted(player, "unknown_task") -- daily trigger rolls the board
			local board = QuestService.getBoardQuestIds(player)
			expect(board).to.be.ok()

			expect(QuestService.notifyDialogueQuest(player, board[1])).to.equal(true)
			expect(profile.daily.progress[board[1]]).to.equal(1)
			expect(QuestService.notifyDialogueQuest(player, "not_a_quest")).to.equal(false)
			expect(QuestService.notifyDialogueQuest(player, nil)).to.equal(false)

			local offBoard = nil
			for questId in pairs(ProfileData.DAILY_QUEST_CATALOG) do
				if table.find(board, questId) == nil then
					offBoard = questId
					break
				end
			end
			expect(offBoard).to.be.ok()
			expect(QuestService.notifyDialogueQuest(player, offBoard)).to.equal(false)
		end)

		it("never double-pays a claimed quest (extra hook calls after completion grant nothing)", function()
			local profile = resetHarness(freshProfile())
			local player = { UserId = 308 }
			QuestService.notifySailed(player, 10)
			profile.daily.questIds = { "dig_three_cherry", "win_ambush", "jungle_wood" }
			profile.daily.progress = {}
			profile.daily.claimed = {}

			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true)
			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true)
			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true) -- completes (60)
			local doubloonsAfterCompletion = profile.doubloons
			expect(profile.doubloons).to.equal(60)

			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true)
			QuestService.notifyDig(player, "cherry_blossom", "cherry_blossom", true)

			expect(profile.doubloons).to.equal(doubloonsAfterCompletion)
			expect(profile.daily.claimed.dig_three_cherry).to.equal(true)
		end)

		it("degrades the squad board slot when CrewQuestService is absent (fail silent)", function()
			local id, def = QuestService.getSquadBoardSlot()
			expect(id).to.equal(nil)
			expect(def).to.equal(nil)
		end)
	end)
end
