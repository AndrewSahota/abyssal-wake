--!strict
-- BoatTdd.spec.luau
-- C-36 TDD sweep — BoatService pure parts under a Lune harness
-- (src/server/BoatService/init.luau compiled with loadstring into a stub
-- environment, same posture as CombatData.spec's CombatService loader).
--
-- Exercised here (the unit's pure parts — the full service still needs the
-- Roblox DataModel for players/physics, which Lune cannot provide):
--   * maxSpeedFor — the §4.3 hull-pass fail-closed resolution;
--   * §4.1 stat application — the SHOP_CATALOG ladder consumed verbatim into
--     the per-boat effective speed cap, and the terminal-speed thrust pairing
--     (thrust = maxSpeed × DRAG_LINEAR) exposed through thrustAccelFor;
--   * isInBounds — the soft-authority containment box (CONTRACT §3.4,
--     widened for the rescaled archipelago, BoatService/init.luau:151-155);
--   * mooring geometry (C-38 regression) — every slot's hull box clears every
--     pier piling by ≥ 1 stud, the wreck sink bottom never passes the
--     shallow-water crust bottom, and every mooring slot satisfies
--     shorePinAllowed after the SHORE_ANCHOR_DISTANCE 24 → 30 widening
--     (reviewer ruling; via the mooringTunables / mooringHullCFrame /
--     shorePinAllowedAt read-only seams).
--
-- Lune 0.11.1 gaps (probe-verified) are papered over by an instance proxy:
-- GetPropertyChangedSignal / GetAttributeChangedSignal / Triggered / GetPivot /
-- PivotTo / Sit / SetNetworkOwner are not exposed and AssemblyLinearVelocity /
-- AssemblyAngularVelocity have no readable default — inert stand-ins and a
-- per-proxy velocity store keep the boot path faithful without simulating.

-- File-scope requires: TestEZ's planned-function environment disables
-- `require` (the same posture CombatData.spec's loader uses), so everything
-- the harness needs is captured as upvalues here.
local fs = require("@lune/fs")
local ProfileData = require("../shared/ProfileData")
local realTypeof = typeof

return function()
	local roblox = (TestShared :: any).Roblox

	--------------------------------------------------------------------------------
	-- Instance proxy: real @lune/roblox instances wrapped so the module's boot
	-- path (buildBoat -> setupBoarding/setupOwnership/setupWreckWatch, the
	-- recall bell) runs against the API Lune actually provides.
	--------------------------------------------------------------------------------

	local realOf: { [any]: any } = setmetatable({}, { __mode = "k" }) -- proxy -> real
	local proxyOf: { [any]: any } = setmetatable({}, { __mode = "k" }) -- real -> proxy

	local function unwrapInstance(value: any): any
		if realTypeof(value) ~= "table" then
			return value
		end
		local real = realOf[value]
		return if real ~= nil then real else value
	end

	local function makeSignal(): any
		return {
			Connect = function(_self: any, _fn: any)
				return { Disconnect = function() end }
			end,
		}
	end

	-- Live signal: records Connect handlers so the harness can fire the real
	-- boot path (Players.PlayerAdded -> ensureBoat) without a public seam.
	local function makeLiveSignal(): any
		local handlers: { any } = {}
		return {
			Connect = function(_self: any, fn: any)
				handlers[#handlers + 1] = fn
				return { Disconnect = function() end }
			end,
			_fire = function(_self: any, ...)
				for _, fn in handlers do
					fn(...)
				end
			end,
		}
	end

	local function wrapInstance(inst: any): any
		if inst == nil or realTypeof(inst) ~= "Instance" then
			return inst
		end
		local existing = proxyOf[inst]
		if existing ~= nil then
			return existing
		end
		local proxy: any = {}
		proxyOf[inst] = proxy
		realOf[proxy] = inst
		local velocity: { [string]: any } = {}
		local pivot: any = nil
		setmetatable(proxy, {
			__index = function(_t: any, key: string): any
				-- Missing signal APIs: inert stand-ins (callbacks never fire).
				if key == "GetPropertyChangedSignal" or key == "GetAttributeChangedSignal" then
					return function(_self: any, _name: string): any
						return makeSignal()
					end
				elseif key == "Triggered" then
					return makeSignal()
				elseif key == "SetNetworkOwner" or key == "Sit" then
					return function(_self: any, _arg: any?) end
				elseif key == "GetPivot" then
					return function(_self: any): any
						return if pivot ~= nil then pivot else roblox.CFrame.new()
					end
				elseif key == "PivotTo" then
					return function(_self: any, cf: any)
						pivot = cf
					end
				elseif key == "AssemblyLinearVelocity" or key == "AssemblyAngularVelocity" then
					-- No readable default under Lune: per-proxy virtual store.
					return velocity[key] or roblox.Vector3.zero
				end
				local ok, value = pcall(function()
					return (inst :: any)[key]
				end)
				if not ok then
					return nil
				end
				if realTypeof(value) == "function" then
					return function(_self: any, ...): any
						local args = table.pack(...)
						for i = 1, args.n do
							args[i] = unwrapInstance(args[i])
						end
						local results = table.pack((value :: any)(inst, table.unpack(args, 1, args.n)))
						for i = 1, results.n do
							results[i] = wrapInstance(results[i])
						end
						return table.unpack(results, 1, results.n)
					end
				end
				return wrapInstance(value)
			end,
			__newindex = function(_t: any, key: string, value: any)
				if key == "AssemblyLinearVelocity" or key == "AssemblyAngularVelocity" then
					velocity[key] = value
					return
				end
				(inst :: any)[key] = unwrapInstance(value)
			end,
		})
		return proxy
	end

	--------------------------------------------------------------------------------
	-- Harness: compile src/server/BoatService/init.luau into a stub environment.
	-- The Heartbeat callback and the 2 s bounds loop never run (the loop parks
	-- forever on task.wait), so module state only moves through the seams the
	-- tests drive: ensureBoat (stat application) and the public accessors.
	--------------------------------------------------------------------------------

	local function loadBoatService(): any
		-- UserId -> profile: the §4.1 poll reads ProfileService; tests flip a
		-- user to "loaded" BEFORE ensureBoat so the stat application runs
		-- synchronously inside the spawned poll (no task.wait is reached).
		local loadedProfiles: { [number]: any } = {}

		local telemetryStub = {
			push = function(_payload: any) end,
			newBoardedBoat = function(_userId: number, _tier: number)
				return {}
			end,
			newFirstIsland = function(_userId: number, _islandId: string, _travelSeconds: number)
				return {}
			end,
			newBoatDestroyed = function(_userId: number, _cause: string, _tier: number, _aboard: number)
				return {}
			end,
		}
		local islandServiceStub = {
			isInDockZone = function(_position: any): boolean
				return false
			end,
		}
		local profileServiceStub = {
			isLoaded = function(player: any): boolean
				return loadedProfiles[player.UserId] ~= nil
			end,
			getProfile = function(player: any): any
				return loadedProfiles[player.UserId]
			end,
		}

		local worldConfigStub = TestShared.WorldConfig
		local hullBuilderStub = {
			applyTierDecor = function(_model: any, _hull: any, _tier: number, _banner: string?) end,
			updateBanner = function(_model: any, _hull: any, _banner: string) end,
		}

		local sharedNode = {
			Telemetry = telemetryStub,
			ProfileData = ProfileData,
			WorldConfig = worldConfigStub,
			WaitForChild = function(self: any, name: string, _timeout: number?)
				return self[name]
			end,
		}
		local replicatedStorageNode = {
			Shared = sharedNode,
			WaitForChild = function(self: any, name: string, _timeout: number?)
				return self[name]
			end,
		}
		local serverParentNode = {
			ProfileService = profileServiceStub,
			IslandService = islandServiceStub,
			WaitForChild = function(self: any, name: string, _timeout: number?)
				return self[name]
			end,
		}
		local scriptNode = {
			Parent = serverParentNode,
			HullBuilder = hullBuilderStub,
			WaitForChild = function(self: any, name: string, _timeout: number?)
				return self[name]
			end,
		}

		local resolvable = {
			[telemetryStub] = telemetryStub,
			[ProfileData] = ProfileData,
			[worldConfigStub] = worldConfigStub,
			[hullBuilderStub] = hullBuilderStub,
			[profileServiceStub] = profileServiceStub,
			[islandServiceStub] = islandServiceStub,
		}

		local playersMock = {
			GetPlayers = function(_self: any)
				return {}
			end,
			GetPlayerByUserId = function(_self: any, _userId: number)
				return nil
			end,
			GetPlayerFromCharacter = function(_self: any, _character: any)
				return nil
			end,
			PlayerAdded = makeLiveSignal(),
			PlayerRemoving = makeSignal(),
		}

		local taggedStore: { [string]: { [any]: boolean } } = {}
		local collectionServiceMock = {
			AddTag = function(_self: any, inst: any, tag: string)
				taggedStore[tag] = taggedStore[tag] or {}
				taggedStore[tag][inst] = true
			end,
			HasTag = function(_self: any, inst: any, tag: string)
				return taggedStore[tag] ~= nil and taggedStore[tag][inst] == true
			end,
		}

		local gameMock = {
			GetService = function(_self: any, serviceName: string): any
				if serviceName == "CollectionService" then
					return collectionServiceMock
				elseif serviceName == "Players" then
					return playersMock
				elseif serviceName == "ReplicatedStorage" then
					return replicatedStorageNode
				elseif serviceName == "RunService" then
					return { Heartbeat = makeSignal() }
				elseif serviceName == "TweenService" then
					return {}
				end
				error("BoatService (Lune stub): unexpected service " .. serviceName)
			end,
		}

		local env = {
			game = gameMock,
			script = scriptNode,
			workspace = roblox.Instance.new("Workspace"),
			Instance = {
				new = function(className: string): any
					return wrapInstance(roblox.Instance.new(className))
				end,
			},
			Vector3 = roblox.Vector3,
			CFrame = roblox.CFrame,
			Color3 = roblox.Color3,
			Enum = roblox.Enum,
			PhysicalProperties = roblox.PhysicalProperties,
			-- spawn runs the coroutine until its first task.wait and parks it
			-- there forever (the bounds loop must never advance); wait suspends.
			task = {
				spawn = function(fn: any)
					coroutine.resume(coroutine.create(fn))
				end,
				wait = function(_seconds: number?)
					return coroutine.yield()
				end,
				delay = function(_seconds: number?, _fn: any) end,
			},
			typeof = function(value: any): string
				if realOf[value] ~= nil then
					return "Instance"
				end
				return realTypeof(value)
			end,
			-- the harness keeps the gate output clean; errors still surface
			print = function() end,
			warn = function() end,
			require = function(target: any): any
				local resolved = resolvable[target]
				if resolved ~= nil then
					return resolved
				end
				error("BoatService (Lune stub): unexpected require target " .. realTypeof(target))
			end,
		}

		local source = fs.readFile("src/server/BoatService/init.luau")
		local chunk = assert(loadstring(source, "=src/server/BoatService/init.luau"))
		setfenv(chunk, setmetatable(env, { __index = getfenv(chunk) }))
		local BoatService = chunk()

		return BoatService,
			{
				setProfile = function(userId: number, profile: any)
					loadedProfiles[userId] = profile
				end,
				playerJoined = function(player: any)
					playersMock.PlayerAdded:_fire(player)
				end,
			}
	end

	local BoatService, harness = loadBoatService()

	-- §4.1 expectation helpers — the ladder consumed verbatim from the frozen
	-- Shared SHOP_CATALOG (the spec restates no stats; MAX_SPEED's 130 baseline
	-- pairs with the catalog's LOCKED tier-1 speed of 11).
	local boatRows = ProfileData.SHOP_CATALOG.boatTier.tiers
	local sailRows = ProfileData.SHOP_CATALOG.sailsTier.tiers

	local function expectedEffectiveSpeed(boatTier: number, sailsTier: number): number
		local hullSpeed = 130 * (boatRows[boatTier].stats.speed / 11)
		return hullSpeed * (1 + sailRows[sailsTier + 1].stats.speedBonusPercent / 100)
	end

	local function makePlayer(userId: number): any
		-- Plain-table player: the module only reads UserId (and the §4.1 poll
		-- checks Parent ~= nil before consulting ProfileService).
		return { UserId = userId, Parent = {} }
	end

	local function tierProfile(boatTier: number, sailsTier: number): any
		return {
			upgrades = {
				boatTier = boatTier,
				sailsTier = sailsTier,
				ramTier = 0,
				figurehead = "none",
			},
		}
	end

	--------------------------------------------------------------------------------
	-- C-38 mooring-geometry fixtures — pier piling rects restated VERBATIM from
	-- the frozen geometry sources: HarborIsland.luau:31 PIER_ANCHOR
	-- CFrame.new(-320, 2, 1555) with createPier length 110 / width 16 / height 4
	-- (:303-313); DockKit.luau:99 DEFAULT_PILING_DEPTH 24 (HarborIsland passes
	-- no pilingDepth), :669-670 upperLength = floor(110*0.6) = 66 / lowerLength
	-- 44, :752 junctionZ = 11, :787-794 piling zPositions {-length/2 + 4,
	-- -upperLength/2, junctionZ, upperLength/2, length/2 - 4} at local X =
	-- ±(width/2 - 1) = ±7 (:796-802), :467-478 createPiling size
	-- 2 × (pilingDepth + height) × 2 centered -pilingHeight/2 + 1.2 below the
	-- anchor plane. Every rect the driver derived was pinned by the C-38
	-- scratch SDF driver (G:\Zhepu\.zcode\workspace\tmp-c38-boatfix\verify.luau,
	-- Lune 0.11.1) BEFORE being written here: piles at X [-328,-326] and
	-- [-314,-312], Z rows 1503..1505 / 1521..1523 / 1565..1567 / 1587..1589 /
	-- 1605..1607, Y [-20.8, 7.2]. DockKit itself is frozen (C-38 mandate), so
	-- the suite restates the rects instead of requiring the kit.
	--------------------------------------------------------------------------------
	local PIER_ANCHOR_X, PIER_ANCHOR_Y, PIER_ANCHOR_Z = -320, 2, 1555
	local PIER_LENGTH, PIER_WIDTH, PIER_HEIGHT = 110, 16, 4
	local PILING_DEPTH = 24
	local UPPER_LENGTH = math.floor(PIER_LENGTH * 0.6)
	local LOWER_LENGTH = PIER_LENGTH - UPPER_LENGTH
	local JUNCTION_Z = -LOWER_LENGTH / 2 + UPPER_LENGTH / 2

	local pierPiles: { { minX: number, maxX: number, minZ: number, maxZ: number, minY: number, maxY: number } } = {}
	for _, localZ in { -PIER_LENGTH / 2 + 4, -UPPER_LENGTH / 2, JUNCTION_Z, UPPER_LENGTH / 2, PIER_LENGTH / 2 - 4 } do
		local worldZ = PIER_ANCHOR_Z + localZ
		-- DockKit.luau:467-478: piling height = pilingDepth + height, centered
		-- -pilingHeight/2 + 1.2 below the anchor plane + pier height.
		local pilingHeight = PILING_DEPTH + PIER_HEIGHT
		local centerY = PIER_ANCHOR_Y + PIER_HEIGHT - pilingHeight / 2 + 1.2
		for _, side in { -1, 1 } do
			local centerX = PIER_ANCHOR_X + side * (PIER_WIDTH / 2 - 1)
			table.insert(pierPiles, {
				minX = centerX - 1,
				maxX = centerX + 1,
				minZ = worldZ - 1,
				maxZ = worldZ + 1,
				minY = centerY - pilingHeight / 2,
				maxY = centerY + pilingHeight / 2,
			})
		end
	end

	-- Signed XZ gap between two axis-aligned boxes: positive = separated by
	-- that many studs (corner-diagonal when both axes separate), negative =
	-- overlap depth. Y never separates here — every pile spans Y -20.8..7.2
	-- and the moored hull rides Y -0.75..1.75 — so the XZ gap IS the hull's
	-- clearance to the pile. (C-38 scratch-driver formula verbatim.)
	local function boxGapXZ(
		a: { minX: number, maxX: number, minZ: number, maxZ: number },
		b: { minX: number, maxX: number, minZ: number, maxZ: number }
	): number
		local gapX = math.max(a.minX - b.maxX, b.minX - a.maxX)
		local gapZ = math.max(a.minZ - b.maxZ, b.minZ - a.maxZ)
		if gapX >= 0 and gapZ >= 0 then
			return math.sqrt(gapX * gapX + gapZ * gapZ)
		elseif gapX >= 0 then
			return gapX
		elseif gapZ >= 0 then
			return gapZ
		end
		return -math.min(
			math.min(a.maxX, b.maxX) - math.max(a.minX, b.minX),
			math.min(a.maxZ, b.maxZ) - math.max(a.minZ, b.minZ)
		)
	end

	describe("BoatService (Lune harness)", function()
		describe("maxSpeedFor — fail-closed §4.3 hull-pass resolution", function()
			it("returns nil for a value that is not an Instance", function()
				expect(BoatService.maxSpeedFor({})).to.equal(nil)
			end)

			it("returns nil for an Instance that is not a Model", function()
				local part = wrapInstance(roblox.Instance.new("Part"))
				expect(BoatService.maxSpeedFor(part)).to.equal(nil)
			end)

			it("returns nil for a Model whose name is not PlayerBoat_<id>", function()
				local model = wrapInstance(roblox.Instance.new("Model"))
				model.Name = "KrakenTentacle"
				expect(BoatService.maxSpeedFor(model)).to.equal(nil)
			end)

			it("returns nil for a malformed PlayerBoat_<id> name", function()
				local model = wrapInstance(roblox.Instance.new("Model"))
				model.Name = "PlayerBoat_abc"
				expect(BoatService.maxSpeedFor(model)).to.equal(nil)
			end)

			it("returns nil for a PlayerBoat_<id> with no live record", function()
				local model = wrapInstance(roblox.Instance.new("Model"))
				model.Name = "PlayerBoat_987654"
				expect(BoatService.maxSpeedFor(model)).to.equal(nil)
			end)
		end)

		describe("§4.1 stat application — effective speed and the thrust pairing", function()
			it("a boat whose profile never loads keeps the M2 tier-1 baseline: max speed 130, thrust 130", function()
				local player = makePlayer(7) -- profile never registered -> poll parks
				harness.playerJoined(player)
				local model = BoatService.getBoatForPlayer(player)
				expect(BoatService.maxSpeedFor(model)).to.be.near(130, 1e-9)
				expect(BoatService.thrustAccelFor(model)).to.be.near(130, 1e-9)
			end)

			it("tier 2 hull + sails tier 2 speed the effective cap to the catalog row, thrust following 1:1", function()
				local player = makePlayer(42)
				harness.setProfile(42, tierProfile(2, 2))
				harness.playerJoined(player)
				local model = BoatService.getBoatForPlayer(player)
				local expected = expectedEffectiveSpeed(2, 2) -- (130 + 2) * 1.16
				expect(BoatService.maxSpeedFor(model)).to.be.near(expected, 1e-9)
				expect(BoatService.thrustAccelFor(model)).to.be.near(expected, 1e-9)
			end)

			it("tier 5 hull + sails tier 3 — the top of the ladder, thrust still paired", function()
				local player = makePlayer(101)
				harness.setProfile(101, tierProfile(5, 3))
				harness.playerJoined(player)
				local model = BoatService.getBoatForPlayer(player)
				local expected = expectedEffectiveSpeed(5, 3) -- (130 + 9) * 1.25
				expect(BoatService.maxSpeedFor(model)).to.be.near(expected, 1e-9)
				expect(BoatService.thrustAccelFor(model)).to.be.near(expected, 1e-9)
			end)

			it("stat application writes the tier's hullHp onto the hull attributes", function()
				local player = makePlayer(202)
				harness.setProfile(202, tierProfile(3, 0))
				harness.playerJoined(player)
				local model = BoatService.getBoatForPlayer(player)
				local hull = model:FindFirstChild("Hull")
				expect(hull:GetAttribute("maxHp")).to.equal(boatRows[3].stats.hullHp)
				expect(hull:GetAttribute("hullHp")).to.equal(boatRows[3].stats.hullHp)
			end)
		end)

		describe("isInBounds — the soft-authority containment box", function()
			it("accepts the harbor mooring, the Cherry approach, and the Burnt island center", function()
				expect(BoatService.isInBounds(roblox.Vector3.new(-400, 0.5, 1520))).to.equal(true)
				expect(BoatService.isInBounds(roblox.Vector3.new(1330, 2, -1890))).to.equal(true)
				expect(BoatService.isInBounds(roblox.Vector3.new(3410, 2, -9590))).to.equal(true)
			end)

			it("is inclusive at every face and exclusive one step past it", function()
				local V3 = roblox.Vector3
				-- X faces: |x| <= 14000
				expect(BoatService.isInBounds(V3.new(14000, 2, 0))).to.equal(true)
				expect(BoatService.isInBounds(V3.new(-14000, 2, 0))).to.equal(true)
				expect(BoatService.isInBounds(V3.new(14000.001, 2, 0))).to.equal(false)
				expect(BoatService.isInBounds(V3.new(-14000.001, 2, 0))).to.equal(false)
				-- Z faces: -16000 <= z <= 6000
				expect(BoatService.isInBounds(V3.new(0, 2, -16000))).to.equal(true)
				expect(BoatService.isInBounds(V3.new(0, 2, 6000))).to.equal(true)
				expect(BoatService.isInBounds(V3.new(0, 2, -16000.001))).to.equal(false)
				expect(BoatService.isInBounds(V3.new(0, 2, 6000.001))).to.equal(false)
				-- Y faces: -20 <= y <= 50
				expect(BoatService.isInBounds(V3.new(0, -20, 0))).to.equal(true)
				expect(BoatService.isInBounds(V3.new(0, 50, 0))).to.equal(true)
				expect(BoatService.isInBounds(V3.new(0, -20.001, 0))).to.equal(false)
				expect(BoatService.isInBounds(V3.new(0, 50.001, 0))).to.equal(false)
			end)
		end)

		describe("mooring geometry — C-38 regression (piling clearance, sink depth, shore pin)", function()
			local tunables = BoatService.mooringTunables()
			local slotCount = tunables.mooringSlotCount

			-- Hull AABB for a slot: HULL_SIZE (length 28 along local X, height
			-- 2.5, beam 10) yawed 90° (init.luau:202-203, hull built at :377), so
			-- the beam lies ACROSS world X and the length along world Z.
			local function hullBox(
				slot: number
			): { minX: number, maxX: number, minZ: number, maxZ: number, position: any }
				local position = BoatService.mooringHullCFrame(slot).Position
				return {
					minX = position.X - tunables.hullSize.Z / 2,
					maxX = position.X + tunables.hullSize.Z / 2,
					minZ = position.Z - tunables.hullSize.X / 2,
					maxZ = position.Z + tunables.hullSize.X / 2,
					position = position,
				}
			end

			-- Closest XZ stud clearance from one slot's hull box to ANY pier pile.
			local function minPileGap(slot: number): number
				local hull = hullBox(slot)
				local best = math.huge
				for _, pile in pierPiles do
					best = math.min(best, boxGapXZ(hull, pile))
				end
				return best
			end

			-- Scratch-driver minima for the SHIPPED layout (slot 7 nudged to
			-- X -334; slots 0-6 on the 20-stud grid, all binding against the west
			-- pile column X -328..-326 at the Z 1521..1523 row). Slot 7's OLD
			-- grid position (X -330) computed -2.0 — the 2×2×2.5 piling overlap
			-- this package removes.
			local expectedMinPileGap = { 137, 117, 97, 77, 57, 37, 17, 1 }

			it("every slot's hull box clears every pier piling by >= 1 stud", function()
				-- The clearance IS the XZ gap because Y cannot separate: the moored
				-- hull spans Y -0.75..1.75 (BOAT_SPAWN_CF y 0.5 ± hull height/2),
				-- inside every pile's Y -20.8..7.2. Verify that assumption here so
				-- a future piling that rises above the ride height fails loudly.
				local hullHalfHeight = tunables.hullSize.Y / 2
				for _, pile in pierPiles do
					expect(pile.minY <= 0.5 - hullHalfHeight).to.equal(true)
					expect(pile.maxY >= 0.5 + hullHalfHeight).to.equal(true)
				end
				for slot = 0, slotCount - 1 do
					expect(minPileGap(slot) >= 1).to.equal(true)
					expect(minPileGap(slot)).to.be.near(expectedMinPileGap[slot + 1], 1e-9)
				end
			end)

			it("slot 7 sits at X -334 — off the pier's west piling column, 6 studs of water to slot 6", function()
				local slot7 = hullBox(7)
				expect(slot7.position.X).to.be.near(-334, 1e-9)
				local slot6 = hullBox(6)
				expect(slot7.minX - slot6.maxX).to.be.near(6, 1e-9)
				expect(slot7.minX - slot6.maxX >= 6).to.equal(true)
			end)

			it("the wreck sink never drops the hull bottom below the shallow-water crust bottom (Y -8)", function()
				-- Crust: WATER_FILL_CENTER y -4 with WATER_FILL_SIZE.y 8 -> Y -8..0
				-- (IslandService/init.luau:49-50; open sea only — deep water lives
				-- in the builder's WATER_POCKETS at the pier berths). An open-sea
				-- hull floats at the FLOAT_TARGET_HEIGHT; a moored build centers
				-- at Y 0.5 (BOAT_SPAWN_CF) before the float settles.
				local hullHeight = tunables.hullSize.Y
				local openSeaBottom = tunables.floatTargetHeight - tunables.wreckSinkDepth - hullHeight / 2
				expect(openSeaBottom >= -8).to.equal(true)
				expect(openSeaBottom).to.be.near(-8, 1e-9)
				local mooredBottom = 0.5 - tunables.wreckSinkDepth - hullHeight / 2
				expect(mooredBottom >= -8).to.equal(true)
			end)

			it("every mooring slot satisfies shorePinAllowed after the SHORE_ANCHOR_DISTANCE widening", function()
				-- The harness stubs isInDockZone FALSE, so this exercises the
				-- shoreline leg only: every slot sits 27 studs from the harbor
				-- shoreline rect (Z 1520 vs maxZ 1493), which the 24-stud constant
				-- predating the √3 rescale failed for the 4 dock-zone-outside
				-- slots (0-3). 30 studs re-pins all 8 (reviewer ruling, C-38).
				for slot = 0, slotCount - 1 do
					expect(BoatService.shorePinAllowedAt(hullBox(slot).position)).to.equal(true)
				end
				-- Negative control: mid-ocean vacates must still coast unanchored.
				expect(BoatService.shorePinAllowedAt(roblox.Vector3.new(0, 0.25, -5000))).to.equal(false)
			end)
		end)

		describe("dockTier recall cooldown — Slice C1", function()
			it("scales recall cooldown from 30s (tier 1) to 15s (tier 2) to 0s (tier 3)", function()
				local p1 = makePlayer(9101)
				harness.setProfile(9101, { upgrades = { boatTier = 1, sailsTier = 0, dockTier = 1 } })
				expect(BoatService.recallCooldownFor(p1)).to.equal(30)

				local p2 = makePlayer(9102)
				harness.setProfile(9102, { upgrades = { boatTier = 1, sailsTier = 0, dockTier = 2 } })
				expect(BoatService.recallCooldownFor(p2)).to.equal(15)

				local p3 = makePlayer(9103)
				harness.setProfile(9103, { upgrades = { boatTier = 1, sailsTier = 0, dockTier = 3 } })
				expect(BoatService.recallCooldownFor(p3)).to.equal(0)
			end)
		end)
	end)
end
