--!strict
-- CombatData spec (src/shared/CombatData/init.luau).
--
-- CombatData is loaded by run.luau through a loadstring environment that
-- stubs the Roblox global Vector3 (the module reads it at load time); the
-- loaded module and the same Vector3 stub arrive here via TestEZ's
-- extraEnvironment as the `TestShared` table (declared in testez.yml).

-- C-36 TDD sweep: the CombatService harness below also compiles
-- src/server/CombatService/init.luau from disk with loadstring, so it needs
-- Lune's filesystem library.
local fs = require("@lune/fs")

return function()
	local CombatData = TestShared.CombatData
	local Vector3 = TestShared.Vector3

	describe("DAMAGE", function()
		it("carries the frozen direct/splash values", function()
			expect(CombatData.DAMAGE.direct).to.equal(25)
			expect(CombatData.DAMAGE.splash).to.equal(12)
		end)

		it("direct hits out-damage splash", function()
			expect(CombatData.DAMAGE.direct > CombatData.DAMAGE.splash).to.equal(true)
		end)
	end)

	describe("CANNON", function()
		it("carries the rescaled naval combat values", function()
			expect(CombatData.CANNON.cooldown).to.equal(1.2)
			expect(CombatData.CANNON.velocity).to.equal(280)
			expect(CombatData.CANNON.gravity).to.equal(196.2)
			expect(CombatData.CANNON.maxArcDeg).to.equal(75)
			expect(CombatData.CANNON.minElevationDeg).to.equal(4)
			expect(CombatData.CANNON.maxElevationDeg).to.equal(42)
			expect(CombatData.CANNON.inheritVelocityFactor > 0).to.equal(true)
		end)

		it("is sane (positive cooldown, velocity, gravity; arc within a half circle; ordered elevation)", function()
			expect(CombatData.CANNON.cooldown > 0).to.equal(true)
			expect(CombatData.CANNON.velocity > 0).to.equal(true)
			expect(CombatData.CANNON.gravity > 0).to.equal(true)
			expect(CombatData.CANNON.maxArcDeg > 0 and CombatData.CANNON.maxArcDeg <= 180).to.equal(true)
			expect(CombatData.CANNON.minElevationDeg < CombatData.CANNON.maxElevationDeg).to.equal(true)
		end)
	end)

	describe("RAM", function()
		it("carries frozen bow ram combat tunables", function()
			expect(CombatData.RAM.minSpeed > 0).to.equal(true)
			expect(CombatData.RAM.hitRadius > 0).to.equal(true)
			expect(CombatData.RAM.cooldown > 0).to.equal(true)
			expect(CombatData.RAM.knockbackSpeed > 0).to.equal(true)
			expect(table.isfrozen(CombatData.RAM)).to.equal(true)
		end)
	end)

	describe("PIRATE_TIERS", function()
		it("ships exactly skiff + sloop with ascending hull HP and rescaled combat stats", function()
			expect(CombatData.PIRATE_TIERS.skiff.hp).to.equal(60)
			expect(CombatData.PIRATE_TIERS.sloop.hp).to.equal(140)
			expect(CombatData.PIRATE_TIERS.skiff.hp < CombatData.PIRATE_TIERS.sloop.hp).to.equal(true)
			expect(CombatData.PIRATE_TIERS.skiff.maxSpeed >= 90).to.equal(true)
			expect(CombatData.PIRATE_TIERS.sloop.maxSpeed > CombatData.PIRATE_TIERS.skiff.maxSpeed).to.equal(true)
			expect(CombatData.PIRATE_TIERS.sloop.ballDamage > CombatData.PIRATE_TIERS.skiff.ballDamage).to.equal(true)
			expect(CombatData.PIRATE_TIERS.sloop.volleyInterval < CombatData.PIRATE_TIERS.skiff.volleyInterval).to.equal(
				true
			)
		end)
	end)

	describe("KRAKEN", function()
		it("carries the 3-phase event config", function()
			expect(CombatData.KRAKEN.grabTentacles).to.equal(4)
			expect(CombatData.KRAKEN.tentacleHp).to.equal(50)
			expect(CombatData.KRAKEN.eyeHp).to.equal(150)
			expect(CombatData.KRAKEN.eyeWindow).to.equal(15)
		end)

		it("eye out-scales a single tentacle", function()
			expect(CombatData.KRAKEN.eyeHp > CombatData.KRAKEN.tentacleHp).to.equal(true)
		end)
	end)

	describe("ENCOUNTER_ODDS", function()
		it("keeps the harbor a safe zone (no pirate, no kraken)", function()
			expect(CombatData.ENCOUNTER_ODDS.harbor.skiff).to.equal(0)
			expect(CombatData.ENCOUNTER_ODDS.harbor.kraken).to.equal(0)
		end)

		it("keeps the kraken roll surface ONLY on the deepKrakenBand row", function()
			for watersId, row in CombatData.ENCOUNTER_ODDS do
				if watersId ~= "deepKrakenBand" then
					expect(row.kraken).to.equal(0)
				end
			end
			expect(CombatData.ENCOUNTER_ODDS.deepKrakenBand.kraken).to.equal(0.15)
			expect(CombatData.ENCOUNTER_ODDS.deepKrakenBand.skiff).to.equal(0)
		end)

		it("guarantees the burnt approach ambush (skiff = 1)", function()
			expect(CombatData.ENCOUNTER_ODDS.burntApproach.skiff).to.equal(1)
		end)

		it("publishes no unreachable row (every key is a classifier output)", function()
			-- Published odds nothing rolls are banned (PROTOCOL §2.2): every
			-- ENCOUNTER_ODDS key must be either a literal waters() itself can
			-- return (harbor / midSea / deepKrakenBand) or the watersId of an
			-- ISLAND_WATERS zone — the only two sources the classifier emits.
			local classifierOutputs = {
				harbor = true,
				midSea = true,
				deepKrakenBand = true,
			}
			for _, zone in CombatData.ISLAND_WATERS do
				classifierOutputs[zone.watersId] = true
			end
			for watersId in CombatData.ENCOUNTER_ODDS do
				expect(classifierOutputs[watersId] == true).to.equal(true)
			end
		end)

		it("keeps every chance cell a valid probability and every row live", function()
			for _, row in CombatData.ENCOUNTER_ODDS do
				expect(row.skiff >= 0 and row.skiff <= 1).to.equal(true)
				expect(row.kraken >= 0 and row.kraken <= 1).to.equal(true)
				expect(row.liveInM2).to.equal(true)
				expect(row.patrols >= 0).to.equal(true)
			end
		end)
	end)

	describe("WATERS geometry", function()
		it("carries the rescaled §2.2 harbor circle and kraken trench edge", function()
			expect(CombatData.WATERS.harborCenter.X).to.equal(-400)
			expect(CombatData.WATERS.harborCenter.Z).to.equal(800)
			-- 650 × 1.732 linear grid factor; covers the 1560x1385 footprint.
			expect(CombatData.WATERS.harborRadius).to.equal(1130)
			-- Kraken trench rescaled to surround Burnt Island (3410, -9590).
			expect(CombatData.WATERS.deepKrakenBandMaxZ).to.equal(-8500)
		end)

		it("ISLAND_WATERS rects are footprint halves + 150-stud coastal margin", function()
			-- Rect extents are CENTER-RELATIVE halfX/halfZ (IslandWatersZone
			-- contract): each island's rescaled §1 footprint half + 150 margin.
			local EXPECTED = {
				{ islandId = "burnt", cx = 3410, cz = -9590, halfX = 930, halfZ = 930 },
				{ islandId = "pirate_fort", cx = -6290, cz = -5090, halfX = 715, halfZ = 670 },
				{ islandId = "jungle", cx = -3860, cz = -2660, halfX = 975, halfZ = 930 },
				{ islandId = "desert", cx = 6180, cz = -3700, halfX = 885, halfZ = 800 },
				{ islandId = "smugglers_atoll", cx = 5140, cz = 450, halfX = 540, halfZ = 495 },
				{ islandId = "whispering_cove", cx = -2480, cz = 2530, halfX = 585, halfZ = 585 },
				{ islandId = "cherry_blossom", cx = 1330, cz = -2320, halfX = 670, halfZ = 625 },
			}
			for _, expected in EXPECTED do
				local found = false
				for _, zone in CombatData.ISLAND_WATERS do
					if zone.islandId == expected.islandId and zone.halfX ~= nil then
						found = true
						expect(zone.center.X).to.equal(expected.cx)
						expect(zone.center.Z).to.equal(expected.cz)
						expect(zone.halfX).to.equal(expected.halfX)
						expect(zone.halfZ).to.equal(expected.halfZ)
						break
					end
				end
				expect(found).to.equal(true)
			end
		end)

		it("keeps the burnt approach ambush a 700-stud circle and harbor a 1130 circle", function()
			local burntApproachFound = false
			local harborFound = false
			for _, zone in CombatData.ISLAND_WATERS do
				if zone.watersId == "burntApproach" then
					burntApproachFound = true
					-- §4.2's 400-stud approach × 1.732 grid factor.
					expect(zone.approachRadius).to.equal(700)
					expect(zone.center.X).to.equal(3410)
					expect(zone.center.Z).to.equal(-9590)
				elseif zone.watersId == "harbor" and zone.islandId == "harbor" then
					harborFound = true
					expect(zone.radius).to.equal(1130)
					expect(zone.halfX).to.equal(nil)
					expect(zone.halfZ).to.equal(nil)
				end
			end
			expect(burntApproachFound).to.equal(true)
			expect(harborFound).to.equal(true)
		end)
	end)

	describe("waters()", function()
		it("classifies the harbor center and safe zone as harbor", function()
			expect(CombatData.waters(Vector3.new(-400, 0, 800))).to.equal("harbor")
			expect(CombatData.waters(Vector3.new(-400, 2, 800))).to.equal("harbor")
			expect(CombatData.waters(Vector3.new(-400, 0, 1400))).to.equal("harbor")
			-- The rescaled 1130-stud safe circle now covers the world origin
			-- (894 studs from the harbor anchor) and the whole §1 footprint.
			expect(CombatData.waters(Vector3.new(0, 2, 630))).to.equal("harbor")
			expect(CombatData.waters(Vector3.new(0, 0, 0))).to.equal("harbor")
			expect(CombatData.waters(Vector3.new(-400, 0, 800 + 1120))).to.equal("harbor")
		end)

		it("classifies open sea outside harbor and island zones as midSea", function()
			expect(CombatData.waters(Vector3.new(-400, 0, 800 + 1140))).to.equal("midSea")
			expect(CombatData.waters(Vector3.new(-400, 0, 1940))).to.equal("midSea")
			expect(CombatData.waters(Vector3.new(0, 0, 4000))).to.equal("midSea")
			expect(CombatData.waters(Vector3.new(0, 0, -2000))).to.equal("midSea")
		end)

		it("classifies the deep kraken band at Z <= -8500 outside the island zones", function()
			expect(CombatData.waters(Vector3.new(0, 0, -8500))).to.equal("deepKrakenBand")
			expect(CombatData.waters(Vector3.new(0, 0, -9000))).to.equal("deepKrakenBand")
			expect(CombatData.waters(Vector3.new(0, 0, -8499))).to.equal("midSea")
		end)

		it("routes the burnt island center and its 700-stud approach to burntApproach", function()
			expect(CombatData.waters(Vector3.new(3410, 0, -9590))).to.equal("burntApproach")
			expect(CombatData.waters(Vector3.new(3410, 0, -9300))).to.equal("burntApproach")
			-- Exactly on the approach radius still rolls the guaranteed ambush.
			expect(CombatData.waters(Vector3.new(3410, 0, -8890))).to.equal("burntApproach")
		end)

		it("classifies island coastal zones at canonical §2.2 coordinates", function()
			-- 800 studs south of Burnt center: past the 700-stud approach
			-- circle, inside the 930 halfZ burnt rect — and the island row
			-- wins even though the point sits past the -8500 band edge.
			expect(CombatData.waters(Vector3.new(3410, 0, -8790))).to.equal("burnt")
			expect(CombatData.waters(Vector3.new(-6290, 0, -5090))).to.equal("pirateFort")
			expect(CombatData.waters(Vector3.new(-3860, 0, -2660))).to.equal("jungle")
			expect(CombatData.waters(Vector3.new(6180, 0, -3700))).to.equal("desert")
			expect(CombatData.waters(Vector3.new(5140, 0, 450))).to.equal("smugglersAtoll")
			expect(CombatData.waters(Vector3.new(-2480, 0, 2530))).to.equal("whisperingCove")
			expect(CombatData.waters(Vector3.new(1330, 0, -2320))).to.equal("cherryLagoon")
		end)
	end)

	describe("table.isfrozen()", function()
		it("deep-freezes every exported table", function()
			expect(table.isfrozen(CombatData)).to.equal(true)
			expect(table.isfrozen(CombatData.DAMAGE)).to.equal(true)
			expect(table.isfrozen(CombatData.CANNON)).to.equal(true)
			expect(table.isfrozen(CombatData.ENCOUNTER_ODDS)).to.equal(true)
			expect(table.isfrozen(CombatData.ENCOUNTER_ODDS.harbor)).to.equal(true)
			expect(table.isfrozen(CombatData.PIRATE_TIERS)).to.equal(true)
			expect(table.isfrozen(CombatData.KRAKEN)).to.equal(true)
			expect(table.isfrozen(CombatData.WATERS)).to.equal(true)
			expect(table.isfrozen(CombatData.ISLAND_WATERS)).to.equal(true)
		end)
	end)

	--------------------------------------------------------------------------------
	-- C-36 TDD sweep — chance-multiplier seam (SPEC-M4-M5-LiveOps §6.3).
	-- The frozen odds term x event multiplier, clamped <= 1, is currently
	-- restated inline in BOTH consumers (CombatService's per-leg skiff roll,
	-- KrakenService's band roll) and therefore untestable under Lune; the
	-- pure seam below is the single definition both must consume.
	--------------------------------------------------------------------------------

	describe("scaledEncounterOdds (kraken/pirate chance-multiplier seam)", function()
		it("scales a base odds term by the live-ops multiplier", function()
			expect(CombatData.scaledEncounterOdds(0.25, 1.5)).to.equal(0.375) -- midSea skiff x Pirate Armada 1.5
			expect(CombatData.scaledEncounterOdds(0.15, 2)).to.equal(0.3) -- deepKrakenBand kraken x Kraken Season 1.5+ margin
			expect(CombatData.scaledEncounterOdds(0.25, 1)).to.equal(0.25) -- no event: identity
		end)

		it("clamps the product at 1 and keeps a zero base at zero", function()
			expect(CombatData.scaledEncounterOdds(0.25, 5)).to.equal(1) -- never exceeds certainty
			expect(CombatData.scaledEncounterOdds(0, 10)).to.equal(0) -- harbor/safe rows stay zero under any multiplier
		end)
	end)

	--------------------------------------------------------------------------------
	-- C-36 TDD sweep — CombatService under a Lune harness (src/server/
	-- CombatService/init.luau compiled with loadstring into a stub environment,
	-- same posture as run.luau's QuestService loader). Exercised here:
	--   * isInBounds — the SPEC-M2 §11.3 "boat in bounds" gate, hand-synced
	--     with BoatService's server box (BoatService/init.luau:151-155);
	--   * the spawnSkiffFor seam — must report whether a skiff actually
	--     spawned and must materialize a tagged, hp-carrying skiff model.
	-- Model:GetPivot is unsupported by Lune 0.11.1, so the target boat is a
	-- duck-typed proxy exposing only GetPivot.
	--------------------------------------------------------------------------------

	describe("CombatService (Lune harness)", function()
		local roblox = TestShared.Roblox
		local profileData = require("../shared/ProfileData")

		-- Deterministic LCG PRNG (same shape as run.luau's createRandomMock;
		-- roblox.Random is nil under Lune). Seed pinned so spawn geometry and
		-- the harbor-mirror roll are reproducible.
		local function createRandomMock(seed: number): any
			local rngClass = {}
			function rngClass.new(_cls: any): any
				local state = { _s = seed % 2147483647 }
				function state:NextNumber(min: number?, max: number?): number
					local low = min or 0
					local high = max or 1
					state._s = (state._s * 48271) % 2147483647
					local norm = (state._s - 1) / 2147483646
					return low + norm * (high - low)
				end
				function state:NextInteger(min: number, max: number): number
					state._s = (state._s * 48271) % 2147483647
					local norm = (state._s - 1) / 2147483646
					return math.clamp(math.floor(min + norm * (max - min + 1)), min, max)
				end
				return state
			end
			return rngClass
		end

		local function loadCombatService(): (any, any)
			local function makeSignal(): any
				return {
					Connect = function(_self: any, _fn: any)
						return { Disconnect = function() end }
					end,
				}
			end
			-- Remote fakes: broadcast methods are no-ops (no test asserts on
			-- remote traffic; the skiff path fires none before the seam returns).
			local function makeRemote(name: string): any
				return {
					Name = name,
					OnServerEvent = makeSignal(),
					FireAllClients = function(_self: any) end,
					FireClient = function(_self: any) end,
				}
			end

			local remotesFolder = {
				FireCannon = makeRemote("FireCannon"),
				CannonHit = makeRemote("CannonHit"),
				DoubloonDelta = makeRemote("DoubloonDelta"),
				EncounterAlert = makeRemote("EncounterAlert"),
				WaitForChild = function(self: any, name: string, _timeout: number?)
					return self[name]
				end,
			}
			local worldConfigChunk = assert(loadstring(fs.readFile("src/shared/WorldConfig/init.luau"), "=WorldConfig"))
			setfenv(
				worldConfigChunk,
				setmetatable({ Vector3 = roblox.Vector3 }, { __index = getfenv(worldConfigChunk) })
			)
			local worldConfig = worldConfigChunk()
			local sharedFolder = {
				CombatData = CombatData,
				ProfileData = profileData,
				Telemetry = TestShared.Telemetry,
				WorldConfig = worldConfig,
				WaitForChild = function(self: any, name: string, _timeout: number?)
					return self[name]
				end,
			}
			local replicatedStorage = {
				Remotes = remotesFolder,
				Shared = sharedFolder,
				WaitForChild = function(self: any, name: string, _timeout: number?)
					return self[name]
				end,
			}
			local fakeProfileService = {
				getProfile = function(_self: any, _player: any)
					return nil
				end,
				fireSync = function(_self: any) end,
			}
			-- No live-ops event under test: every modifier reads 1.
			local fakeLiveOpsService = {
				getModifier = function(_self: any, _kind: string)
					return 1
				end,
			}
			local serverParent = {
				ProfileService = fakeProfileService,
				LiveOpsService = fakeLiveOpsService,
				WaitForChild = function(self: any, name: string, _timeout: number?)
					return self[name]
				end,
			}
			local taggedStore: { [string]: { [any]: boolean } } = {}
			local function unwrap(inst: any): any
				if type(inst) == "table" and rawget(inst, "_real") ~= nil then
					return rawget(inst, "_real")
				end
				return inst
			end
			local collectionService = {
				AddTag = function(_self: any, inst: any, tag: string)
					taggedStore[tag] = taggedStore[tag] or {}
					taggedStore[tag][unwrap(inst)] = true
				end,
				RemoveTag = function(_self: any, inst: any, tag: string)
					if taggedStore[tag] ~= nil then
						taggedStore[tag][unwrap(inst)] = nil
					end
				end,
				HasTag = function(_self: any, inst: any, tag: string)
					return taggedStore[tag] ~= nil and taggedStore[tag][unwrap(inst)] == true
				end,
				GetTagged = function(_self: any, tag: string)
					local list = {}
					if taggedStore[tag] ~= nil then
						for inst in pairs(taggedStore[tag]) do
							table.insert(list, inst)
						end
					end
					return list
				end,
				GetInstanceAddedSignal = function(_self: any, _tag: string)
					return makeSignal()
				end,
				GetInstanceRemovedSignal = function(_self: any, _tag: string)
					return makeSignal()
				end,
			}
			local players = {
				GetPlayerByUserId = function(_self: any, _userId: number)
					return nil
				end,
				PlayerRemoving = makeSignal(),
			}
			-- Workspace stand-in: real Workspace + Terrain instances, so
			-- CombatService's module-scope `workspace.Terrain` read (init.luau
			-- playerInclude) and skiff parenting both work under Lune.
			local workspaceInstance = roblox.Instance.new("Workspace")
			local wsProxy = setmetatable({
				GetServerTimeNow = function()
					return 1000
				end,
				SetAttribute = function(_self: any, key: string, value: any)
					workspaceInstance:SetAttribute(key, value)
				end,
				GetAttribute = function(_self: any, key: string)
					return workspaceInstance:GetAttribute(key)
				end,
			}, {
				__index = workspaceInstance,
				__newindex = function(_t: any, k: string, v: any)
					(workspaceInstance :: any)[k] = v
				end,
			})
			local instanceMock = {
				new = function(className: string)
					if className == "Sound" then
						return {
							Name = "Sound",
							SoundId = "",
							Volume = 1,
							Looped = false,
							RollOffMode = nil,
							RollOffMinDistance = 0,
							RollOffMaxDistance = 0,
							PlaybackSpeed = 1,
							Parent = nil,
							Play = function() end,
							Stop = function() end,
							Destroy = function() end,
						}
					end
					local real = roblox.Instance.new(className)
					return setmetatable({ _real = real }, {
						__index = function(_t: any, k: string)
							local v = (real :: any)[k]
							if type(v) == "function" then
								return function(_self: any, ...)
									return v(real, ...)
								end
							end
							return v
						end,
						__newindex = function(_t: any, k: string, v: any)
							if k == "Parent" then
								if v == wsProxy then
									real.Parent = workspaceInstance
								elseif type(v) == "table" and rawget(v, "_real") ~= nil then
									real.Parent = rawget(v, "_real")
								else
									real.Parent = v
								end
							elseif
								(k == "Part0" or k == "Part1" or k == "Attachment0" or k == "PrimaryPart")
								and type(v) == "table"
							then
								if rawget(v, "_real") ~= nil then
									(real :: any)[k] = rawget(v, "_real")
								end
								return
							else
								(real :: any)[k] = v
							end
						end,
					})
				end,
			}
			local terrainInstance = roblox.Instance.new("Terrain")
			terrainInstance.Parent = workspaceInstance
			local gameMock = {
				GetService = function(_self: any, serviceName: string): any
					if serviceName == "CollectionService" then
						return collectionService
					elseif serviceName == "Debris" then
						return { AddItem = function(_s: any, _item: any, _t: number?) end }
					elseif serviceName == "Players" then
						return players
					elseif serviceName == "ReplicatedStorage" then
						return replicatedStorage
					elseif serviceName == "RunService" then
						return { Heartbeat = makeSignal() }
					elseif serviceName == "TweenService" then
						return {
							Create = function(_self: any, _inst: any, _info: any, _props: any)
								return { Cancel = function() end, Play = function() end }
							end,
						}
					end
					error("game:GetService (CombatService Lune stub): unexpected service " .. serviceName)
				end,
			}

			local resolvable = {
				[CombatData] = true,
				[profileData] = true,
				[TestShared.Telemetry] = true,
				[worldConfig] = true,
				[fakeProfileService] = true,
				[fakeLiveOpsService] = true,
			}
			local source = fs.readFile("src/server/CombatService/init.luau")
			local chunk = assert(loadstring(source, "=src/server/CombatService/init.luau"))
			setfenv(
				chunk,
				setmetatable({
					game = gameMock,
					script = { Parent = serverParent },
					workspace = wsProxy,
					Instance = instanceMock,
					Vector3 = roblox.Vector3,
					CFrame = roblox.CFrame,
					Color3 = roblox.Color3,
					Enum = roblox.Enum,
					Random = createRandomMock(20261118),
					PhysicalProperties = roblox.PhysicalProperties,
					ColorSequence = roblox.ColorSequence,
					NumberSequence = roblox.NumberSequence,
					NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
					NumberRange = roblox.NumberRange,
					Vector2 = roblox.Vector2,
					-- Sweep params are plain-table mocks: the sweep loop never
					-- runs under the harness (Heartbeat is a no-op signal), only
					-- the module-scope construction is exercised.
					RaycastParams = {
						new = function(_cls: any): any
							return {
								FilterType = nil,
								IgnoreWater = false,
								RespectCanCollide = false,
								FilterDescendantsInstances = {},
							}
						end,
					},
					task = {
						spawn = function(_fn: any) end,
						wait = function(_seconds: number?) end,
						delay = function(_seconds: number?, _fn: any) end,
					},
					require = function(target: any): any
						if resolvable[target] then
							return target
						end
						error("CombatService (Lune stub): unexpected require target " .. tostring(target))
					end,
				}, { __index = getfenv(chunk) })
			)
			local service = chunk()
			return service, {
				workspace = workspaceInstance,
				collectionService = collectionService,
			}
		end

		local CombatService, harness = loadCombatService()

		it("keeps every ISLAND_WATERS zone center inside the FireCannon play bounds", function()
			-- Every island's waters-zone center (CombatData ISLAND_WATERS, the
			-- rescaled §2.2 coordinates) must accept FireCannon: the §11.3
			-- "boat in bounds" gate mirrors BoatService's rescaled server box
			-- (BOUNDS_XZ 14000 / BOUNDS_Z_MIN -16000 / BOUNDS_Z_MAX 6000).
			for _, zone in CombatData.ISLAND_WATERS do
				local center = zone.center
				expect(CombatService.isInBounds(roblox.Vector3.new(center.X, 0.5, center.Z))).to.equal(true)
			end
		end)

		it("rejects positions outside BoatService's rescaled box or the waterline Y band", function()
			expect(CombatService.isInBounds(roblox.Vector3.new(14100, 0.5, 0))).to.equal(false)
			expect(CombatService.isInBounds(roblox.Vector3.new(0, 0.5, -16100))).to.equal(false)
			expect(CombatService.isInBounds(roblox.Vector3.new(0, 0.5, 6100))).to.equal(false)
			expect(CombatService.isInBounds(roblox.Vector3.new(0, -3, 0))).to.equal(false)
			expect(CombatService.isInBounds(roblox.Vector3.new(0, 21, 0))).to.equal(false)
		end)

		it("spawnSkiffFor materializes a tagged skiff and reports the spawn", function()
			-- Duck-typed target boat (Model:GetPivot is unsupported by Lune);
			-- mid-sea position so the harbor-mirror branch never fires.
			local boat = {
				GetPivot = function()
					return roblox.CFrame.new(0, 0.5, 4000)
				end,
			}
			expect(CombatService.spawnSkiffFor(boat, 1, false)).to.equal(true)
			local skiffFound = nil :: any
			for _, child in harness.workspace:GetChildren() do
				if (child.Name :: string):match("^PirateSkiff_") ~= nil then
					skiffFound = child
				end
			end
			expect(skiffFound ~= nil).to.equal(true)
			expect(harness.collectionService:HasTag(skiffFound, "CombatTarget")).to.equal(true)
			expect(skiffFound:GetAttribute("hp")).to.equal(CombatData.PIRATE_TIERS.skiff.hp)
			expect(skiffFound:FindFirstChild("Bowsprit") ~= nil).to.equal(true)
			expect(skiffFound:FindFirstChild("Sail1") ~= nil).to.equal(true)
		end)

		it("solveShotVelocity adds inherited horizontal boat velocity", function()
			local dir = roblox.Vector3.new(0, 0, -1)
			local boatVel = roblox.Vector3.new(0, 5, -100)
			local vel = CombatService.solveShotVelocity(dir, boatVel)
			expect(
				math.abs(vel.Z - -(CombatData.CANNON.velocity + 100 * CombatData.CANNON.inheritVelocityFactor)) < 1e-3
			).to.equal(true)
			expect(math.abs(vel.Y) < 1e-3).to.equal(true)
		end)

		it("solveElevationRad clamps to [minElevationDeg, maxElevationDeg]", function()
			local flatAim = roblox.Vector3.new(0, 0, -1)
			local elevLow = CombatService.solveElevationRad(roblox.Vector3.new(0, -1, -1), nil, nil)
			expect(math.abs(elevLow - math.rad(CombatData.CANNON.minElevationDeg)) < 1e-3).to.equal(true)
			local elevHigh = CombatService.solveElevationRad(roblox.Vector3.new(0, 1, 0.1), nil, nil)
			expect(math.abs(elevHigh - math.rad(CombatData.CANNON.maxElevationDeg)) < 1e-3).to.equal(true)
			local elevSolved =
				CombatService.solveElevationRad(flatAim, roblox.Vector3.new(0, 2, 0), roblox.Vector3.new(0, 2, -160))
			expect(
				elevSolved >= math.rad(CombatData.CANNON.minElevationDeg)
					and elevSolved <= math.rad(CombatData.CANNON.maxElevationDeg)
			).to.equal(true)
		end)

		it("spawnSkiffFor spawns a stylized Tier 2 sloop with 2 masts and sloop HP", function()
			local boat = {
				GetPivot = function()
					return roblox.CFrame.new(0, 0.5, 4000)
				end,
			}
			expect(CombatService.spawnSkiffFor(boat, 2, false, "sloop")).to.equal(true)
			local sloopFound = nil :: any
			for _, child in harness.workspace:GetChildren() do
				if (child.Name :: string):match("^PirateSloop_") ~= nil then
					sloopFound = child
				end
			end
			expect(sloopFound ~= nil).to.equal(true)
			expect(sloopFound:GetAttribute("hp")).to.equal(CombatData.PIRATE_TIERS.sloop.hp)
			expect(sloopFound:GetAttribute("pirateTier")).to.equal("sloop")
			expect(sloopFound:FindFirstChild("Mast2") ~= nil).to.equal(true)
			expect(sloopFound:FindFirstChild("Sail2") ~= nil).to.equal(true)
			expect(sloopFound:FindFirstChild("Bowsprit") ~= nil).to.equal(true)
			local hull = sloopFound:FindFirstChild("Hull")
			expect(hull ~= nil and hull:FindFirstChild("DamageSmoke") ~= nil).to.equal(true)
		end)
	end)

	describe("KrakenService (Lune harness)", function()
		local roblox = TestShared.Roblox
		local profileData = require("../shared/ProfileData")
		local worldConfigChunk = assert(loadstring(fs.readFile("src/shared/WorldConfig/init.luau"), "=WorldConfig"))
		setfenv(worldConfigChunk, setmetatable({ Vector3 = roblox.Vector3 }, { __index = getfenv(worldConfigChunk) }))
		local worldConfig = worldConfigChunk()

		local function loadKrakenService(): (any, any)
			local function makeSignal(): any
				return {
					Connect = function(_self: any, _fn: any)
						return { Disconnect = function() end }
					end,
				}
			end
			local lastKrakenState: any = nil
			local function makeRemote(name: string): any
				return {
					Name = name,
					OnServerEvent = makeSignal(),
					FireAllClients = function(_self: any, payload: any)
						if name == "KrakenState" then
							lastKrakenState = payload
						end
					end,
					FireClient = function(_self: any) end,
				}
			end
			local remotesFolder = {
				KrakenBanner = makeRemote("KrakenBanner"),
				KrakenState = makeRemote("KrakenState"),
				CannonHit = makeRemote("CannonHit"),
				EncounterAlert = makeRemote("EncounterAlert"),
				DoubloonDelta = makeRemote("DoubloonDelta"),
				WaitForChild = function(self: any, name: string, _timeout: number?)
					return self[name]
				end,
			}
			local sharedFolder = {
				CombatData = CombatData,
				ProfileData = profileData,
				Telemetry = TestShared.Telemetry,
				WorldConfig = worldConfig,
				WaitForChild = function(self: any, name: string, _timeout: number?)
					return self[name]
				end,
			}
			local replicatedStorage = {
				Remotes = remotesFolder,
				Shared = sharedFolder,
				WaitForChild = function(self: any, name: string, _timeout: number?)
					return self[name]
				end,
			}
			local fakeProfileService = {
				getProfile = function(_self: any, _player: any)
					return nil
				end,
				fireSync = function(_self: any) end,
			}
			local fakeLiveOpsService = {
				getModifier = function(_self: any, _kind: string)
					return 1
				end,
			}
			local serverParent = {
				ProfileService = fakeProfileService,
				LiveOpsService = fakeLiveOpsService,
				WaitForChild = function(self: any, name: string, _timeout: number?)
					return self[name]
				end,
			}
			local workspaceInstance = roblox.Instance.new("Workspace")
			local wsProxy = setmetatable({
				GetServerTimeNow = function()
					return 1000
				end,
				SetAttribute = function(_self: any, key: string, value: any)
					workspaceInstance:SetAttribute(key, value)
				end,
				GetAttribute = function(_self: any, key: string)
					return workspaceInstance:GetAttribute(key)
				end,
			}, {
				__index = workspaceInstance,
				__newindex = function(_t: any, k: string, v: any)
					(workspaceInstance :: any)[k] = v
				end,
			})
			local instanceMock = {
				new = function(className: string)
					if className == "Sound" then
						return {
							Name = "Sound",
							SoundId = "",
							Volume = 1,
							Looped = false,
							RollOffMode = nil,
							RollOffMinDistance = 0,
							RollOffMaxDistance = 0,
							PlaybackSpeed = 1,
							Parent = nil,
							Play = function() end,
							Stop = function() end,
							Destroy = function() end,
						}
					end
					local real = roblox.Instance.new(className)
					return setmetatable({ _real = real }, {
						__index = function(_t: any, k: string)
							local v = (real :: any)[k]
							if type(v) == "function" then
								return function(_self: any, ...)
									return v(real, ...)
								end
							end
							return v
						end,
						__newindex = function(_t: any, k: string, v: any)
							if k == "Parent" then
								if v == wsProxy then
									real.Parent = workspaceInstance
								elseif type(v) == "table" and rawget(v, "_real") ~= nil then
									real.Parent = rawget(v, "_real")
								else
									real.Parent = v
								end
							elseif
								(k == "Part0" or k == "Part1" or k == "Attachment0" or k == "PrimaryPart")
								and type(v) == "table"
							then
								if rawget(v, "_real") ~= nil then
									(real :: any)[k] = rawget(v, "_real")
								end
								return
							else
								(real :: any)[k] = v
							end
						end,
					})
				end,
			}
			local collectionService = {
				AddTag = function() end,
				RemoveTag = function() end,
				HasTag = function()
					return false
				end,
				GetTagged = function()
					return {}
				end,
				GetInstanceAddedSignal = makeSignal,
				GetInstanceRemovedSignal = makeSignal,
			}
			local gameMock = {
				BindToClose = function() end,
				GetService = function(_self: any, serviceName: string): any
					if serviceName == "CollectionService" then
						return collectionService
					elseif serviceName == "Debris" then
						return { AddItem = function() end }
					elseif serviceName == "Players" then
						return {
							GetPlayerByUserId = function()
								return nil
							end,
							PlayerRemoving = makeSignal(),
						}
					elseif serviceName == "ReplicatedStorage" then
						return replicatedStorage
					elseif serviceName == "RunService" then
						return { Heartbeat = makeSignal() }
					elseif serviceName == "SoundService" then
						return roblox.Instance.new("SoundService")
					elseif serviceName == "TextService" then
						return {}
					elseif serviceName == "TweenService" then
						return {
							Create = function()
								return { Cancel = function() end, Play = function() end, Completed = makeSignal() }
							end,
						}
					end
					error("unexpected service " .. serviceName)
				end,
			}
			local rngState = { _s = 12345 }
			local rngMock = {
				new = function()
					local s = rngState
					function s:NextNumber(min: number?, max: number?): number
						local lo = min or 0
						local hi = max or 1
						s._s = (s._s * 48271) % 2147483647
						return lo + ((s._s - 1) / 2147483646) * (hi - lo)
					end
					function s:NextInteger(min: number, max: number): number
						s._s = (s._s * 48271) % 2147483647
						return math.clamp(math.floor(min + ((s._s - 1) / 2147483646) * (max - min + 1)), min, max)
					end
					return s
				end,
			}
			local resolvable = {
				[CombatData] = true,
				[profileData] = true,
				[TestShared.Telemetry] = true,
				[worldConfig] = true,
				[fakeProfileService] = true,
				[fakeLiveOpsService] = true,
			}
			local source = fs.readFile("src/server/KrakenService/init.luau")
			local chunk = assert(loadstring(source, "=src/server/KrakenService/init.luau"))
			setfenv(
				chunk,
				setmetatable({
					game = gameMock,
					script = { Parent = serverParent },
					workspace = wsProxy,
					Instance = instanceMock,
					Vector3 = roblox.Vector3,
					CFrame = roblox.CFrame,
					Color3 = roblox.Color3,
					Enum = roblox.Enum,
					TweenInfo = {
						new = function()
							return {}
						end,
					},
					Random = rngMock,
					task = {
						spawn = function() end,
						wait = function() end,
						delay = function() end,
					},
					require = function(target: any): any
						if resolvable[target] then
							return target
						end
						error("unexpected require " .. tostring(target))
					end,
				}, { __index = getfenv(chunk) })
			)
			local service = chunk()
			return service,
				{
					workspace = workspaceInstance,
					getLastKrakenState = function()
						return lastKrakenState
					end,
				}
		end

		local KrakenService, kh = loadKrakenService()

		it("uses rescaled PULL_ACCEL and 28x10 hull grab offsets", function()
			local t = KrakenService.getTuning()
			expect(t.pullAccel).to.equal(78)
			expect(t.grabSpacingAlong).to.equal(10)
			expect(t.grabSpacingAcross).to.equal(8)
		end)

		it("broadcasts KrakenState and sets StormIntensity on startEvent", function()
			local hull = roblox.Instance.new("Part")
			hull.Name = "Hull"
			local boat = roblox.Instance.new("Model")
			hull.Parent = boat
			boat.PrimaryPart = hull
			local proxyBoat = {
				FindFirstChild = function(_self: any, name: string)
					return boat:FindFirstChild(name)
				end,
				GetPivot = function()
					return roblox.CFrame.new(0, 0.5, -9000)
				end,
			}
			expect(KrakenService.startEvent(proxyBoat, 1)).to.equal(true)
			local state = kh.getLastKrakenState()
			expect(state ~= nil).to.equal(true)
			expect(state.active).to.equal(true)
			expect(state.phase).to.equal("telegraph")
			expect(state.stormIntensity > 0).to.equal(true)
			expect(kh.workspace:GetAttribute(worldConfig.STORM_INTENSITY_ATTRIBUTE)).to.equal(state.stormIntensity)
		end)
	end)
end
