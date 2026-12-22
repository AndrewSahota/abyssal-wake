--!strict
-- Lune entry point for the Kraken Seas test suite (lune 0.11.1, pinned in
-- aftman.toml). Run from the p0-mirror root:
--
--   lune run src/tests/run.luau
--
-- Drives the vendored TestEZ (src/tests/vendor/TestEZ — roblox/testez,
-- Apache-2.0) TestPlanner/TestRunner directly — TestBootstrap is not used
-- because it enumerates Roblox Instances — and reports with the simple
-- reporter defined below. Exits with code 1 if any test failed.

local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local TestEnum = require("./vendor/TestEZ/TestEnum")
local TestPlanner = require("./vendor/TestEZ/TestPlanner")
local TestRunner = require("./vendor/TestEZ/TestRunner")

--------------------------------------------------------------------------------
-- Roblox-global stubs
--
-- CombatData (src/shared/CombatData/init.luau) reads the Roblox global
-- Vector3 at load time (WATERS / ISLAND_WATERS geometry). Lune's _G is NOT
-- shared with required modules (verified in this runtime: a global set in the
-- entry script is invisible inside require()d modules), so the module is
-- compiled here with loadstring into an environment that stubs Vector3
-- minimally. The production module is never modified.
--------------------------------------------------------------------------------

local Vector3 = {}
do
	local metatable = {}
	function Vector3.new(x: number, y: number, z: number)
		return setmetatable({
			X = x,
			Y = y,
			Z = z,
			Magnitude = math.sqrt(x * x + y * y + z * z),
		}, metatable)
	end
	metatable.__sub = function(a, b)
		return Vector3.new(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
	end
end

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

local function loadSharedModule(path: string): any
	local source = fs.readFile(path)
	local chunk = assert(loadstring(source, "=" .. path))
	setfenv(chunk, setmetatable({ Vector3 = Vector3 }, { __index = getfenv(chunk) }))
	return chunk()
end

local function loadMapKit(): any
	local source = fs.readFile("src/shared/MapKit.luau")
	local chunk = assert(loadstring(source, "=src/shared/MapKit.luau"))
	setfenv(
		chunk,
		setmetatable({
			Vector2 = roblox.Vector2,
			Vector3 = roblox.Vector3,
			Random = roblox.Random or createRandomMock(),
		}, { __index = getfenv(chunk) })
	)
	return chunk()
end
local loadedMapKit = loadMapKit()

--------------------------------------------------------------------------------
-- ProfileSanitize (src/shared/ProfileSanitize/init.luau — F1 extraction #10)
--
-- Pure Luau, but it requires its Shared siblings through the Roblox instance
-- tree (script.Parent.ProfileData / script.Parent.ProductCatalog — the
-- Telemetry `require(script.Types)` precedent), which Lune cannot resolve.
-- Same posture as the CombatData stub above: the module is compiled here
-- with loadstring into an environment that stubs `script` (a minimal
-- parent tree holding the already-loaded pure siblings) and `require`
-- (resolves exactly those sibling instances). The production module is
-- never modified.
--------------------------------------------------------------------------------

local function loadProfileSanitize(): any
	local siblings = {
		ProfileData = require("../shared/ProfileData"),
		ProductCatalog = require("../shared/ProductCatalog"),
	}
	local path = "src/shared/ProfileSanitize/init.luau"
	local source = fs.readFile(path)
	local chunk = assert(loadstring(source, "=" .. path))
	local fakeScript = {
		Parent = {
			ProfileData = siblings.ProfileData,
			ProductCatalog = siblings.ProductCatalog,
		},
	}
	setfenv(
		chunk,
		setmetatable({
			script = fakeScript,
			require = function(target: any): any
				for _, sibling in siblings do
					if target == sibling then
						return sibling
					end
				end
				error("ProfileSanitize (Lune stub): unexpected require target " .. tostring(target))
			end,
		}, { __index = getfenv(chunk) })
	)
	return chunk()
end

--------------------------------------------------------------------------------
-- DialogueData (src/shared/DialogueData/** — Claim C-23 part A)
--
-- Pure Luau, but the package's modules require each other through the Roblox
-- instance tree (script.Types / script.DialogueValidator / script.Catalogs.
-- <Name> inside the folder-module init; script.Parent.Parent.Types from the
-- catalogs; script.Parent.Parent.ProfileData from DialogueValidator — the
-- ProfileSanitize/Telemetry instance-require precedent), which Lune cannot
-- resolve: `script` is nil for directly required modules. Same posture as
-- the ProfileSanitize stub above: every package module is compiled here with
-- loadstring into an environment that stubs `script` (a minimal
-- Shared → DialogueData → Catalogs tree) and `require` (resolves exactly the
-- package's own module tables plus ProfileData). The production modules are
-- never modified.
--------------------------------------------------------------------------------

local function loadDialogueData(): any
	local ProfileData = require("../shared/ProfileData")
	local dir = "src/shared/DialogueData/"

	-- The fake instance tree, shaped like Rojo's build: Shared.ProfileData +
	-- Shared.DialogueData (folder-module) → { Types, DialogueValidator,
	-- Catalogs (Folder) → the 8 catalog modules }.
	local dialogueData: { [string]: any } = {}
	local catalogsFolder: { [string]: any } = { Parent = dialogueData }
	local sharedFolder = { ProfileData = ProfileData }
	dialogueData.Catalogs = catalogsFolder
	dialogueData.Parent = sharedFolder

	local resolvable = { [ProfileData] = true }
	local function stubRequire(target: any): any
		if resolvable[target] then
			return target
		end
		error("DialogueData (Lune stub): unexpected require target " .. tostring(target))
	end

	local function load(name: string, scriptNode: { [string]: any }, subDir: string?): any
		local path = dir .. (subDir or "") .. name .. ".luau"
		local source = fs.readFile(path)
		local chunk = assert(loadstring(source, "=" .. path))
		setfenv(
			chunk,
			setmetatable({
				script = scriptNode,
				require = stubRequire,
			}, { __index = getfenv(chunk) })
		)
		local mod = chunk()
		resolvable[mod] = true
		return mod
	end

	dialogueData.Types = load("Types", {})
	dialogueData.DialogueValidator = load("DialogueValidator", { Parent = dialogueData })
	for _, name in
		{
			"Harbor",
			"Cherry",
			"WhisperingCove",
			"SmugglersAtoll",
			"Desert",
			"Jungle",
			"PirateFort",
			"Burnt",
		}
	do
		catalogsFolder[name] = load(name, { Parent = catalogsFolder }, "Catalogs/")
	end
	-- init.luau returns the frozen facade and freezes the fake tree node with
	-- it — the last load, after every child it requires through `script`.
	return load("init", dialogueData)
end

--------------------------------------------------------------------------------
-- Phase 1 Modular Kits loader
--------------------------------------------------------------------------------

local function loadKits(): { [string]: any }
	local RandomMock = createRandomMock()

	local kitEnv = {
		Instance = roblox.Instance,
		Vector3 = roblox.Vector3,
		Vector2 = roblox.Vector2,
		CFrame = roblox.CFrame,
		Color3 = roblox.Color3,
		BrickColor = roblox.BrickColor,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		NumberRange = roblox.NumberRange,
		Enum = roblox.Enum,
		Random = RandomMock,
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
	}
	local baseEnv = getfenv()
	setmetatable(kitEnv, { __index = baseEnv })

	local kits: { [string]: any } = {}
	local fakeKitsFolder = {}

	local function loadKit(name: string): any
		local path = "src/server/IslandService/Kits/" .. name .. ".luau"
		local source = fs.readFile(path)
		local chunk = assert(loadstring(source, "=" .. path))
		local moduleEnv = table.clone(kitEnv)
		moduleEnv.script = { Parent = fakeKitsFolder }
		moduleEnv.require = function(target: any): any
			if
				(typeof(target) == "Instance" and target.Name == "MapKit")
				or (typeof(target) == "table" and target.Name == "MapKit")
			then
				return loadedMapKit
			end
			for k, v in pairs(fakeKitsFolder) do
				if target == v then
					return kits[k]
				end
			end
			error("Unexpected require in " .. name .. ": " .. tostring(target))
		end
		setfenv(chunk, moduleEnv)
		local mod = chunk()
		kits[name] = mod
		fakeKitsFolder[name] = mod
		return mod
	end

	loadKit("Palettes")
	loadKit("CliffKit")
	loadKit("DockKit")
	loadKit("PropsKit")
	loadKit("FoliageKit")
	loadKit("LandmarkKit")
	loadKit("ShowcaseGallery")

	return kits
end

--------------------------------------------------------------------------------
-- Phase 2 Islands & AtmosphereController loader
--------------------------------------------------------------------------------

local function loadIslands(kits: { [string]: any }): { [string]: any }
	local RandomMock = createRandomMock()

	local islandEnv = {
		Instance = roblox.Instance,
		Vector3 = roblox.Vector3,
		Vector2 = roblox.Vector2,
		CFrame = roblox.CFrame,
		Color3 = roblox.Color3,
		BrickColor = roblox.BrickColor,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		NumberRange = roblox.NumberRange,
		Enum = roblox.Enum,
		Random = RandomMock,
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
		print = print,
	}
	local fakeCherryBlossom = roblox.Instance.new("Folder")
	fakeCherryBlossom.Name = "CherryBlossom"
	for _, protoName in
		{
			"BlossomTree_Large",
			"BlossomTree_Medium",
			"RockSpire_A",
			"DockBollard",
			"MarketCrate_A",
			"MarketBarrel_A",
			"LanternStand",
			"PetalCluster",
		}
	do
		local m = roblox.Instance.new("Model")
		m.Name = protoName
		local p = roblox.Instance.new("Part")
		p.Name = "Primary"
		p.Anchored = true
		p.Parent = m
		m.PrimaryPart = p
		m.Parent = fakeCherryBlossom
	end

	local fakeAssets = roblox.Instance.new("Folder")
	fakeAssets.Name = "Assets"
	fakeCherryBlossom.Parent = fakeAssets

	local fakeShared = roblox.Instance.new("Folder")
	fakeShared.Name = "Shared"
	local fakeMapKit = roblox.Instance.new("Folder")
	fakeMapKit.Name = "MapKit"
	fakeMapKit.Parent = fakeShared

	local fakeReplicatedStorage = roblox.Instance.new("Folder")
	fakeReplicatedStorage.Name = "ReplicatedStorage"
	fakeAssets.Parent = fakeReplicatedStorage
	fakeShared.Parent = fakeReplicatedStorage

	local fakeWorkspace = {
		FindFirstChildOfClass = function(_self: any, _className: string): any
			return nil
		end,
		Terrain = nil,
	}

	islandEnv.workspace = fakeWorkspace
	islandEnv.game = {
		GetService = function(_self: any, serviceName: string): any
			if serviceName == "ReplicatedStorage" then
				return fakeReplicatedStorage
			elseif serviceName == "Workspace" then
				return fakeWorkspace
			end
			error("game:GetService (islandEnv Lune mock): unexpected service " .. tostring(serviceName))
		end,
	}

	islandEnv.task = {
		spawn = function() end,
		wait = function() end,
	}

	local baseEnv = getfenv()
	setmetatable(islandEnv, { __index = baseEnv })

	local islands: { [string]: any } = {}
	local fakeKitsFolder = table.clone(kits)
	fakeKitsFolder.FindFirstChild = function(self: any, name: string): any
		return self[name]
	end
	local fakeIslandsFolder = {}
	fakeIslandsFolder.FindFirstChild = function(self: any, name: string): any
		return self[name]
	end
	local fakeIslandService = {
		Kits = fakeKitsFolder,
		Islands = fakeIslandsFolder,
		FindFirstChild = function(self: any, name: string): any
			return self[name]
		end,
	}
	fakeKitsFolder.Parent = fakeIslandService
	fakeIslandsFolder.Parent = fakeIslandService

	local function loadIsland(name: string): any
		local path = "src/server/IslandService/Islands/" .. name .. ".luau"
		local source = fs.readFile(path)
		local chunk = assert(loadstring(source, "=" .. path))
		local moduleEnv = table.clone(islandEnv)
		moduleEnv.script = {
			Name = name,
			Parent = fakeIslandsFolder,
		}
		moduleEnv.require = function(target: any): any
			if target == fakeMapKit or (typeof(target) == "Instance" and target.Name == "MapKit") then
				return loadedMapKit
			end
			for k, v in pairs(fakeKitsFolder) do
				if target == v then
					return kits[k]
				end
			end
			for k, v in pairs(fakeIslandsFolder) do
				if target == v then
					return islands[k]
				end
			end
			for _, v in pairs(islands) do
				if target == v then
					return v
				end
			end
			error("Unexpected require in " .. name .. ": " .. tostring(target))
		end
		setfenv(chunk, moduleEnv)
		local mod = chunk()
		islands[name] = mod
		fakeIslandsFolder[name] = mod
		return mod
	end

	loadIsland("HarborIsland")
	loadIsland("CherryIsland")
	loadIsland("WhisperingCoveIsland")
	loadIsland("SmugglersAtollIsland")
	loadIsland("DesertIsland")
	loadIsland("JungleIsland")
	loadIsland("PirateFortIsland")
	loadIsland("BurntIsland")
	loadIsland("ArchipelagoBuilder")

	return islands
end

local function loadAtmosphereController(): any
	local path = "src/client/AtmosphereController/init.luau"
	local source = fs.readFile(path)
	local chunk = assert(loadstring(source, "=" .. path))
	local env = {
		Instance = roblox.Instance,
		Vector3 = roblox.Vector3,
		Vector2 = roblox.Vector2,
		CFrame = roblox.CFrame,
		Color3 = roblox.Color3,
		BrickColor = roblox.BrickColor,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		NumberRange = roblox.NumberRange,
		Enum = roblox.Enum,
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
		print = print,
		game = {
			GetService = function(_self: any, _serviceName: string): any
				return nil
			end,
		},
	}
	setmetatable(env, { __index = getfenv() })
	setfenv(chunk, env)
	return chunk()
end

local function loadTelemetry(): any
	local typesPath = "src/shared/Telemetry/Types.luau"
	local typesSource = fs.readFile(typesPath)
	local typesChunk = assert(loadstring(typesSource, "=" .. typesPath))
	local typesMod = typesChunk()

	local path = "src/shared/Telemetry/init.luau"
	local source = fs.readFile(path)
	local chunk = assert(loadstring(source, "=" .. path))
	local fakeScript = {
		Types = typesMod,
	}
	setfenv(
		chunk,
		setmetatable({
			script = fakeScript,
			require = function(target: any): any
				if target == fakeScript.Types then
					return typesMod
				end
				error("Telemetry (Lune stub): unexpected require target " .. tostring(target))
			end,
		}, { __index = getfenv() })
	)
	return chunk()
end

local function loadIslandIntegration(
	_kits: { [string]: any },
	islands: { [string]: any },
	profileData: any,
	combatData: any,
	telemetry: any,
	adminUsers: any
): {
	Workspace: any,
	CollectionService: any,
	IslandService: any,
	CompassController: any,
}
	local taggedStore: { [string]: { [any]: boolean } } = {}
	local instanceTags: { [any]: { [string]: boolean } } = {}

	local function unwrap(inst: any): any
		if type(inst) == "table" then
			local ok, val = pcall(function()
				return inst._realInstance
			end)
			if ok and val ~= nil then
				return val
			end
		end
		return inst
	end

	local CollectionServiceMock = {
		AddTag = function(_self: any, inst: any, tag: string)
			local real = unwrap(inst)
			if not taggedStore[tag] then
				taggedStore[tag] = {}
			end
			taggedStore[tag][real] = true
			if not instanceTags[real] then
				instanceTags[real] = {}
			end
			instanceTags[real][tag] = true
		end,
		RemoveTag = function(_self: any, inst: any, tag: string)
			local real = unwrap(inst)
			if taggedStore[tag] then
				taggedStore[tag][real] = nil
			end
			if instanceTags[real] then
				instanceTags[real][tag] = nil
			end
		end,
		HasTag = function(_self: any, inst: any, tag: string): boolean
			local real = unwrap(inst)
			return instanceTags[real] ~= nil and instanceTags[real][tag] == true
		end,
		GetTagged = function(_self: any, tag: string): { any }
			local list = {}
			if taggedStore[tag] then
				for inst in pairs(taggedStore[tag]) do
					table.insert(list, inst)
				end
			end
			return list
		end,
		GetInstanceAddedSignal = function(_self: any, _tag: string)
			return {
				Connect = function()
					return {
						Disconnect = function() end,
					}
				end,
			}
		end,
		GetInstanceRemovedSignal = function(_self: any, _tag: string)
			return {
				Connect = function()
					return {
						Disconnect = function() end,
					}
				end,
			}
		end,
	}

	-- Production Destroy semantics: destroying an instance drops its
	-- CollectionService tags with it. The mock's tag store is plain tables
	-- keyed by the real instance, so a Destroy that only removes the instance
	-- from its parent would leave the tags behind and GetTagged would
	-- over-count despawned instances (e.g. despawnMarkedSite's site.pad:Destroy()
	-- never calls RemoveTag). The cull is hooked on the wrapped-instance proxy
	-- Destroy path below (wrapInstance) — the seam this harness controls for
	-- every instance IslandService creates through Instance.new.
	local function cullDestroyedTags(real: any)
		local tags = instanceTags[real]
		if tags == nil then
			return
		end
		for tag in pairs(tags) do
			local store = taggedStore[tag]
			if store ~= nil then
				store[real] = nil
			end
		end
		instanceTags[real] = nil
	end

	local fakeWorkspace = roblox.Instance.new("Folder")
	fakeWorkspace.Name = "Workspace"

	local terrain = roblox.Instance.new("Folder")
	terrain.Name = "Terrain"
	terrain.Parent = fakeWorkspace

	local terrainProxy = {
		FillBlock = function(_self: any, _cf: any, _size: any, _mat: any) end,
		WaterColor = roblox.Color3.new(),
	}

	local workspaceProxy = setmetatable({
		_realInstance = fakeWorkspace,
		Terrain = terrainProxy,
	}, {
		__index = function(_t, k)
			if k == "Terrain" then
				return terrainProxy
			end
			local val = fakeWorkspace[k]
			if type(val) == "function" then
				return function(_self, ...)
					local args = { ... }
					for i = 1, select("#", ...) do
						args[i] = unwrap(args[i])
					end
					return val(fakeWorkspace, unpack(args))
				end
			end
			return val
		end,
		__newindex = function(_t, k, v)
			fakeWorkspace[k] = unwrap(v)
		end,
	})

	local proxyMap = setmetatable({}, { __mode = "k" })

	local dummySignal = {
		Connect = function(_self: any, _fn: any)
			return {
				Disconnect = function() end,
			}
		end,
	}

	local function wrapInstance(inst: any): any
		if inst == nil then
			return nil
		end
		local existing = proxyMap[inst]
		if existing then
			return existing
		end

		local proxy = {}
		proxy._realInstance = inst
		proxy.Triggered = dummySignal
		proxy.OnServerEvent = dummySignal
		proxy.OnClientEvent = dummySignal
		proxy.Activated = dummySignal
		proxy.WaitForChild = function(_self: any, name: string, _timeout: number?)
			local child = inst:FindFirstChild(name)
			if child then
				return wrapInstance(child)
			end
			local newChild = roblox.Instance.new("Folder")
			newChild.Name = name
			newChild.Parent = inst
			return wrapInstance(newChild)
		end

		setmetatable(proxy, {
			__index = function(_t, k)
				if k == "Triggered" or k == "OnServerEvent" or k == "OnClientEvent" or k == "Activated" then
					return dummySignal
				end
				if k == "Destroy" then
					-- Cull the instance's tags BEFORE the real Destroy: after
					-- @lune/roblox destroys an instance it is detached from the
					-- DOM and further property access panics.
					cullDestroyedTags(inst)
					return function(_self: any)
						return inst:Destroy()
					end
				end
				local val = inst[k]
				if type(val) == "function" then
					return function(_self, ...)
						local args = { ... }
						for i = 1, select("#", ...) do
							args[i] = unwrap(args[i])
						end
						return val(inst, unpack(args))
					end
				end
				return val
			end,
			__newindex = function(_t, k, v)
				inst[k] = unwrap(v)
			end,
			__tostring = function()
				return tostring(inst)
			end,
		})

		proxyMap[inst] = proxy
		return proxy
	end

	local function safeInstanceNew(className: string, parent: any?): any
		local real = roblox.Instance.new(className)
		if parent ~= nil then
			real.Parent = unwrap(parent)
		end
		return wrapInstance(real)
	end

	local fakeRemotes = roblox.Instance.new("Folder")
	fakeRemotes.Name = "Remotes"
	local digTreasure = safeInstanceNew("RemoteEvent", fakeRemotes)
	digTreasure.Name = "DigTreasure"
	local digResult = safeInstanceNew("RemoteEvent", fakeRemotes)
	digResult.Name = "DigResult"

	local fakeShared = roblox.Instance.new("Folder")
	fakeShared.Name = "Shared"
	local fakeProfileDataInst = roblox.Instance.new("Folder")
	fakeProfileDataInst.Name = "ProfileData"
	fakeProfileDataInst.Parent = fakeShared
	local fakeCombatDataInst = roblox.Instance.new("Folder")
	fakeCombatDataInst.Name = "CombatData"
	fakeCombatDataInst.Parent = fakeShared
	local fakeTelemetryInst = roblox.Instance.new("Folder")
	fakeTelemetryInst.Name = "Telemetry"
	fakeTelemetryInst.Parent = fakeShared
	local fakeMapKitInst = roblox.Instance.new("Folder")
	fakeMapKitInst.Name = "MapKit"
	fakeMapKitInst.Parent = fakeShared
	-- Shared/AdminUsers (issue #17 admin pin): IslandService requires it at load
	-- (init.luau:31) and calls AdminUsers.isAdminUserId from isIslandUnlocked and
	-- enforceIslandGates. The REAL frozen module is bound below (loaded exactly
	-- like ProfileData — it is pure/frozen with zero requires), so gate calls
	-- through TestShared.IslandService do not resolve AdminUsers to `{}`.
	local fakeAdminUsersInst = roblox.Instance.new("Folder")
	fakeAdminUsersInst.Name = "AdminUsers"
	fakeAdminUsersInst.Parent = fakeShared

	local fakeCherryBlossomInst = roblox.Instance.new("Folder")
	fakeCherryBlossomInst.Name = "CherryBlossom"
	for _, protoName in
		{
			"BlossomTree_Large",
			"BlossomTree_Medium",
			"RockSpire_A",
			"DockBollard",
			"MarketCrate_A",
			"MarketBarrel_A",
			"LanternStand",
			"PetalCluster",
		}
	do
		local m = roblox.Instance.new("Model")
		m.Name = protoName
		local p = roblox.Instance.new("Part")
		p.Name = "Primary"
		p.Anchored = true
		p.Parent = m
		m.PrimaryPart = p
		m.Parent = fakeCherryBlossomInst
	end
	local fakeAssetsInst = roblox.Instance.new("Folder")
	fakeAssetsInst.Name = "Assets"
	fakeCherryBlossomInst.Parent = fakeAssetsInst

	local fakeReplicatedStorage = roblox.Instance.new("Folder")
	fakeReplicatedStorage.Name = "ReplicatedStorage"
	fakeRemotes.Parent = fakeReplicatedStorage
	fakeShared.Parent = fakeReplicatedStorage
	fakeAssetsInst.Parent = fakeReplicatedStorage

	local replicatedStorageProxy = wrapInstance(fakeReplicatedStorage)

	local fakePlayers = {
		PlayerRemoving = dummySignal,
		PlayerAdded = dummySignal,
		LocalPlayer = { UserId = 1 },
	}

	local fakeRunService = {
		Heartbeat = dummySignal,
		RenderStepped = dummySignal,
	}

	local fakeDebris = {
		AddItem = function(_self: any, _item: any, _lifetime: number?) end,
	}

	local gameMock = {
		GetService = function(_self: any, serviceName: string): any
			if serviceName == "Workspace" then
				return workspaceProxy
			elseif serviceName == "CollectionService" then
				return CollectionServiceMock
			elseif serviceName == "ReplicatedStorage" then
				return replicatedStorageProxy
			elseif serviceName == "RunService" then
				return fakeRunService
			elseif serviceName == "Players" then
				return fakePlayers
			elseif serviceName == "Debris" then
				return fakeDebris
			end
			error("game:GetService (Lune mock): unexpected service " .. tostring(serviceName))
		end,
	}

	local RandomMock = createRandomMock()

	local baseEnv = {
		Instance = {
			new = safeInstanceNew,
		},
		Vector3 = roblox.Vector3,
		Vector2 = roblox.Vector2,
		CFrame = roblox.CFrame,
		Color3 = roblox.Color3,
		BrickColor = roblox.BrickColor,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		NumberRange = roblox.NumberRange,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Enum = roblox.Enum,
		Random = RandomMock,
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
			spawn = function() end,
			wait = function() end,
		},
		game = gameMock,
		Workspace = workspaceProxy,
	}
	setmetatable(baseEnv, { __index = getfenv() })

	-- 1. Load CompassController
	local compassPath = "src/client/CompassController/init.luau"
	local compassSource = fs.readFile(compassPath)
	local compassChunk = assert(loadstring(compassSource, "=" .. compassPath))
	local compassEnv = table.clone(baseEnv)
	local fakeHudController = {
		getProfile = function()
			return nil
		end,
	}
	local fakeShopController = {}
	local fakeCompassParent = {
		WaitForChild = function(_self: any, name: string): any
			if name == "HudController" then
				return fakeHudController
			elseif name == "ShopController" then
				return fakeShopController
			end
			return {}
		end,
	}
	compassEnv.script = {
		Name = "CompassController",
		Parent = fakeCompassParent,
	}
	compassEnv.require = function(target: any): any
		local realTarget = unwrap(target)
		if realTarget == fakeProfileDataInst or (type(target) == "table" and target.Name == "ProfileData") then
			return profileData
		elseif realTarget == fakeCombatDataInst or (type(target) == "table" and target.Name == "CombatData") then
			return combatData
		elseif realTarget == fakeHudController or (type(target) == "table" and target == fakeHudController) then
			return fakeHudController
		elseif realTarget == fakeShopController or (type(target) == "table" and target == fakeShopController) then
			return fakeShopController
		end
		return {}
	end
	setfenv(compassChunk, compassEnv)
	local compassController = compassChunk()

	-- 2. Load IslandService
	local islandServicePath = "src/server/IslandService/init.luau"
	local islandServiceSource = fs.readFile(islandServicePath)
	local islandServiceChunk = assert(loadstring(islandServiceSource, "=" .. islandServicePath))
	local islandServiceEnv = table.clone(baseEnv)

	local fakeProfileService = {
		isLoaded = function(_player: any): boolean
			return false
		end,
		getProfile = function(_player: any): any
			return nil
		end,
	}
	local fakeServerParent = {
		WaitForChild = function(_self: any, name: string): any
			if name == "ProfileService" then
				return fakeProfileService
			end
			return {}
		end,
	}
	local fakeIslandsSubfolder = {
		ArchipelagoBuilder = islands.ArchipelagoBuilder,
	}
	-- NPCBuilder child stub (SPEC-DIALOGUE-INTEGRATION §5.1): IslandService's
	-- boot calls buildRig per NPC spawn point; under the integration mock the
	-- real builder's collaborators are not wired, so a minimal stub returns a
	-- bare Model (the spawn path only parents it to Workspace.NPCs).
	local fakeNPCBuilderStub = {
		buildRig = function(_npcId: string, _spawnCFrame: any)
			-- wrapped: IslandService parents the returned Model to a proxied
			-- folder, and Lune cannot assign a raw userdata's parent to a
			-- proxy table.
			return wrapInstance(roblox.Instance.new("Model"))
		end,
	}
	islandServiceEnv.script = {
		Name = "IslandService",
		Parent = fakeServerParent,
		Islands = fakeIslandsSubfolder,
		NPCBuilder = fakeNPCBuilderStub,
	}
	islandServiceEnv.require = function(target: any): any
		local realTarget = unwrap(target)
		if target == fakeNPCBuilderStub or realTarget == fakeNPCBuilderStub then
			return fakeNPCBuilderStub
		elseif realTarget == fakeProfileDataInst or (type(target) == "table" and target.Name == "ProfileData") then
			return profileData
		elseif realTarget == fakeCombatDataInst or (type(target) == "table" and target.Name == "CombatData") then
			return combatData
		elseif realTarget == fakeTelemetryInst or (type(target) == "table" and target.Name == "Telemetry") then
			return telemetry
		elseif realTarget == fakeMapKitInst or (typeof(target) == "Instance" and target.Name == "MapKit") then
			return loadedMapKit
		elseif realTarget == fakeAdminUsersInst or (type(target) == "table" and target.Name == "AdminUsers") then
			return adminUsers
		elseif target == islands.ArchipelagoBuilder or realTarget == fakeIslandsSubfolder.ArchipelagoBuilder then
			local rawBuilder = islands.ArchipelagoBuilder
			return {
				buildArchipelago = function(p: any)
					return rawBuilder.buildArchipelago(unwrap(p))
				end,
				countArchipelagoParts = rawBuilder.countArchipelagoParts,
				getIslandCoordinates = rawBuilder.getIslandCoordinates,
				getIslandBounds = rawBuilder.getIslandBounds,
				getWaterPockets = rawBuilder.getWaterPockets,
				getDevTeleports = rawBuilder.getDevTeleports,
				buildDevTeleports = function(p: any)
					return rawBuilder.buildDevTeleports(unwrap(p))
				end,
			}
		elseif realTarget == fakeProfileService or (type(target) == "table" and target == fakeProfileService) then
			return fakeProfileService
		end
		return {}
	end
	setfenv(islandServiceChunk, islandServiceEnv)
	local islandService = islandServiceChunk()

	return {
		Workspace = workspaceProxy,
		CollectionService = CollectionServiceMock,
		IslandService = islandService,
		CompassController = compassController,
	}
end

--------------------------------------------------------------------------------
-- NPCBuilder loader (src/server/IslandService/NPCBuilder.luau —
-- SPEC-DIALOGUE-INTEGRATION §5.1)
--
-- Pure procedural Luau over Roblox instances, but it resolves its
-- collaborators through the instance tree (game:GetService
-- CollectionService/ReplicatedStorage and script.Parent.Kits.Palettes — the
-- IslandService folder-module shape), which Lune cannot resolve. Same posture
-- as the Kits loader: the module is compiled here with loadstring into an
-- environment stubbing `game`, `script`, and `require` with @lune/roblox
-- instances and the already-loaded Palettes module. A real tag store backs
-- CollectionService so the spec can assert the NPCAnchor contract. The
-- production module is never modified.
--------------------------------------------------------------------------------

local function loadNPCBuilder(dialogueData: any, palettes: any): (any, any)
	local taggedStore: { [string]: { [any]: boolean } } = {}

	local CollectionServiceMock = {
		AddTag = function(_self: any, inst: any, tag: string)
			if not taggedStore[tag] then
				taggedStore[tag] = {}
			end
			taggedStore[tag][inst] = true
		end,
		RemoveTag = function(_self: any, inst: any, tag: string)
			if taggedStore[tag] then
				taggedStore[tag][inst] = nil
			end
		end,
		HasTag = function(_self: any, inst: any, tag: string): boolean
			return taggedStore[tag] ~= nil and taggedStore[tag][inst] == true
		end,
		GetTagged = function(_self: any, tag: string): { any }
			local list = {}
			if taggedStore[tag] then
				for inst in pairs(taggedStore[tag]) do
					table.insert(list, inst)
				end
			end
			return list
		end,
		GetInstanceAddedSignal = function(_self: any, _tag: string)
			return {
				Connect = function()
					return {
						Disconnect = function() end,
					}
				end,
			}
		end,
	}

	local sharedNode = {
		DialogueData = {},
		WaitForChild = function(self: any, name: string): any
			return (self :: any)[name]
		end,
	}
	local replicatedStorageNode = {
		Shared = sharedNode,
		WaitForChild = function(self: any, name: string): any
			return (self :: any)[name]
		end,
	}

	local gameMock = {
		GetService = function(_self: any, serviceName: string): any
			if serviceName == "CollectionService" then
				return CollectionServiceMock
			elseif serviceName == "ReplicatedStorage" then
				return replicatedStorageNode
			end
			error("game:GetService (NPCBuilder Lune stub): unexpected service " .. tostring(serviceName))
		end,
	}

	-- The folder-module shape: NPCBuilder is a child of the IslandService
	-- ModuleScript, sibling of the Kits folder (Rojo folds src/server/
	-- IslandService into ModuleScript + children).
	local fakeIslandService = {}
	local fakeKitsFolder = { Palettes = palettes, Parent = fakeIslandService }
	fakeIslandService.Kits = fakeKitsFolder

	local path = "src/server/IslandService/NPCBuilder.luau"
	local source = fs.readFile(path)
	local chunk = assert(loadstring(source, "=" .. path))
	setfenv(
		chunk,
		setmetatable({
			Instance = roblox.Instance,
			Vector3 = roblox.Vector3,
			Vector2 = roblox.Vector2,
			CFrame = roblox.CFrame,
			Color3 = roblox.Color3,
			Enum = roblox.Enum,
			script = { Parent = fakeIslandService, Name = "NPCBuilder" },
			game = gameMock,
			require = function(target: any): any
				if target == sharedNode.DialogueData then
					return dialogueData
				elseif target == palettes then
					return palettes
				end
				error("NPCBuilder (Lune stub): unexpected require target " .. tostring(target))
			end,
		}, { __index = getfenv(chunk) })
	)
	return chunk(), CollectionServiceMock
end

--------------------------------------------------------------------------------
-- QuestService loader (src/server/QuestService/init.luau —
-- SPEC-DIALOGUE-INTEGRATION §5.3's notifyDialogueQuest seam)
--
-- A full server service (remotes, ProfileService, CollectionService stand
-- bindings, the join-load poll), so the real module is compiled here with
-- loadstring into an environment stubbing `game`, `script`, and `require`:
-- ProfileService is a harness fake whose profile the tests swap per case and
-- whose fireSync is recorded; the two remotes are plain-table mocks that
-- record every FireClient; late-bound siblings (IslandService /
-- CrewQuestService) resolve nil immediately so the marked-site seam degrades
-- the way it does in production when a require misses. Telemetry/ProfileData/
-- ProductCatalog are the real pure modules. The production module is never
-- modified.
--------------------------------------------------------------------------------

local function loadQuestService(profileData: any, productCatalog: any, telemetry: any): (any, any)
	local state = { profile = nil :: any, events = {} :: { { [string]: any } } }

	local fakeProfileService = {
		isLoaded = function(_player: any): boolean
			return true
		end,
		getProfile = function(_player: any): any
			return state.profile
		end,
		fireSync = function(_player: any)
			table.insert(state.events, { kind = "sync" })
		end,
	}

	local dummySignal = {
		Connect = function(_self: any, _fn: any)
			return {
				Disconnect = function() end,
			}
		end,
	}

	local function makeRemoteMock(name: string)
		return {
			Name = name,
			OnServerEvent = dummySignal,
			FireClient = function(_self: any, _player: any, amount: number, source: string)
				table.insert(state.events, { kind = "delta", amount = amount, source = source })
			end,
		}
	end

	local sharedNode = {
		ProfileData = {},
		ProductCatalog = {},
		Telemetry = {},
		WaitForChild = function(self: any, name: string): any
			return (self :: any)[name]
		end,
	}
	local remotesNode = {
		DoubloonDelta = makeRemoteMock("DoubloonDelta"),
		RepairStreak = makeRemoteMock("RepairStreak"),
		WaitForChild = function(self: any, name: string, _timeout: number?): any
			return (self :: any)[name]
		end,
	}
	local replicatedStorageNode = {
		Shared = sharedNode,
		Remotes = remotesNode,
		WaitForChild = function(self: any, name: string): any
			return (self :: any)[name]
		end,
	}

	local gameMock = {
		GetService = function(_self: any, serviceName: string): any
			if serviceName == "Players" then
				return {
					PlayerAdded = dummySignal,
					PlayerRemoving = dummySignal,
					GetPlayers = function(_self2: any)
						return {}
					end,
				}
			elseif serviceName == "ReplicatedStorage" then
				return replicatedStorageNode
			elseif serviceName == "CollectionService" then
				return {
					GetTagged = function(_self2: any, _tag: string)
						return {}
					end,
					GetInstanceAddedSignal = function(_self2: any, _tag: string)
						return dummySignal
					end,
				}
			end
			error("game:GetService (QuestService Lune stub): unexpected service " .. tostring(serviceName))
		end,
	}

	-- script.Parent.WaitForChild: ProfileService resolves to the harness fake;
	-- the late-bound siblings resolve nil IMMEDIATELY (no 30 s sleep) so their
	-- seams degrade exactly as the production warn-once paths do.
	local fakeServerParent = {
		WaitForChild = function(_self: any, name: string, _timeout: number?): any
			if name == "ProfileService" then
				return fakeProfileService
			end
			return nil
		end,
	}

	local path = "src/server/QuestService/init.luau"
	local source = fs.readFile(path)
	local chunk = assert(loadstring(source, "=" .. path))
	setfenv(
		chunk,
		setmetatable({
			script = { Parent = fakeServerParent, Name = "QuestService" },
			game = gameMock,
			task = {
				spawn = function(_fn: any) end,
				wait = function(_seconds: number?) end,
			},
			require = function(target: any): any
				if target == sharedNode.ProfileData then
					return profileData
				elseif target == sharedNode.ProductCatalog then
					return productCatalog
				elseif target == sharedNode.Telemetry then
					return telemetry
				elseif target == fakeProfileService then
					return fakeProfileService
				end
				error("QuestService (Lune stub): unexpected require target " .. tostring(target))
			end,
		}, { __index = getfenv(chunk) })
	)
	return chunk(), state
end

local loadedKits = loadKits()
local loadedIslands = loadIslands(loadedKits)
local loadedAtmosphere = loadAtmosphereController()
local loadedTelemetry = loadTelemetry()
local loadedProfileData = require("../shared/ProfileData")
-- AdminUsers is pure + frozen with zero requires (see its file header), so it
-- is required directly — the same posture as ProfileData above. The harness's
-- fakeShared stub carries an AdminUsers child and IslandService's require
-- resolves it to THIS real module, never a mirrored copy that could drift.
local loadedAdminUsers = require("../shared/AdminUsers")
local loadedProductCatalog = require("../shared/ProductCatalog")
local loadedCombatData = loadSharedModule("src/shared/CombatData/init.luau")
local loadedWorldConfig = loadSharedModule("src/shared/WorldConfig/init.luau")
local loadedDialogueData = loadDialogueData()
local loadedNPCBuilder, npcBuilderCollectionService = loadNPCBuilder(loadedDialogueData, loadedKits.Palettes)
local loadedQuestService, questHarness = loadQuestService(loadedProfileData, loadedProductCatalog, loadedTelemetry)
local integrated = loadIslandIntegration(
	loadedKits,
	loadedIslands,
	loadedProfileData,
	loadedCombatData,
	loadedTelemetry,
	loadedAdminUsers
)

-- ProfileData / ProductCatalog / LiveOpsConfig are pure Luau (no services, no
-- instances, no Roblox globals at load time — see their file headers), so
-- they are required directly. CombatData needs the Vector3 stub above and
-- ProfileSanitize needs the script-tree stub above it.
local shared = {
	Vector3 = Vector3,
	CombatData = loadedCombatData,
	WorldConfig = loadedWorldConfig,
	ProfileSanitize = loadProfileSanitize(),
	DialogueData = loadedDialogueData,
	Kits = loadedKits,
	Islands = loadedIslands,
	NPCBuilder = loadedNPCBuilder,
	NPCBuilderCollectionService = npcBuilderCollectionService,
	QuestService = loadedQuestService,
	QuestHarness = questHarness,
	AtmosphereController = loadedAtmosphere,
	Telemetry = loadedTelemetry,
	IslandService = integrated.IslandService,
	CompassController = integrated.CompassController,
	Workspace = integrated.Workspace,
	CollectionService = integrated.CollectionService,
	Roblox = roblox,
	MapKit = loadedMapKit,
}

--------------------------------------------------------------------------------
-- Suite
--------------------------------------------------------------------------------

local modules = {
	{ method = require("./AdminUsers.spec"), path = { "AdminUsers" }, pathStringForSorting = "adminusers" },
	{ method = require("./BoatTdd.spec"), path = { "BoatTdd" }, pathStringForSorting = "boattdd" },
	{ method = require("./CombatData.spec"), path = { "CombatData" }, pathStringForSorting = "combatdata" },
	{ method = require("./DevToolsTdd.spec"), path = { "DevToolsTdd" }, pathStringForSorting = "devtoolstdd" },
	{ method = require("./Dialogue.spec"), path = { "Dialogue" }, pathStringForSorting = "dialogue" },
	{
		method = require("./EventCalendar.spec"),
		path = { "EventCalendar" },
		pathStringForSorting = "eventcalendar",
	},
	{ method = require("./Integration.spec"), path = { "Integration" }, pathStringForSorting = "integration" },
	{ method = require("./Islands.spec"), path = { "Islands" }, pathStringForSorting = "islands" },
	{ method = require("./Kits.spec"), path = { "Kits" }, pathStringForSorting = "kits" },
	{ method = require("./NPCBuilder.spec"), path = { "NPCBuilder" }, pathStringForSorting = "npcbuilder" },
	{ method = require("./LiveOpsConfig.spec"), path = { "LiveOpsConfig" }, pathStringForSorting = "liveopsconfig" },
	{ method = require("./LiveOpsTdd.spec"), path = { "LiveOpsTdd" }, pathStringForSorting = "liveopstdd" },
	{ method = require("./MapKit.spec"), path = { "MapKit" }, pathStringForSorting = "mapkit" },
	{ method = require("./MathUtil.spec"), path = { "MathUtil" }, pathStringForSorting = "mathutil" },
	{
		method = require("./MonetizationWeeklyCaps.spec"),
		path = { "MonetizationWeeklyCaps" },
		pathStringForSorting = "monetizationweeklycaps",
	},
	{ method = require("./ProductCatalog.spec"), path = { "ProductCatalog" }, pathStringForSorting = "productcatalog" },
	{ method = require("./ProfileData.spec"), path = { "ProfileData" }, pathStringForSorting = "profiledata" },
	{
		method = require("./ProfileSanitize.spec"),
		path = { "ProfileSanitize" },
		pathStringForSorting = "profilesanitize",
	},
	{
		method = require("./ReceiptDecision.spec"),
		path = { "ReceiptDecision" },
		pathStringForSorting = "receiptdecision",
	},
	{ method = require("./ReceiptLedger.spec"), path = { "ReceiptLedger" }, pathStringForSorting = "receiptledger" },
	{ method = require("./SocialTdd.spec"), path = { "SocialTdd" }, pathStringForSorting = "socialtdd" },
	{ method = require("./WorldConfig.spec"), path = { "WorldConfig" }, pathStringForSorting = "worldconfig" },
}

-- `TestShared` is injected into every spec through TestEZ's extraEnvironment
-- (TestPlanner.createPlan → TestPlan node environments), which is how the
-- CombatData spec reaches the stub-loaded module and the Vector3 stub.
-- (Named TestShared, not `shared`, because selene's global_usage lint
-- forbids the legacy Roblox `shared` global; it is declared in testez.yml.)
local plan = TestPlanner.createPlan(modules, nil, { TestShared = shared })
local results = TestRunner.runPlan(plan)

--------------------------------------------------------------------------------
-- Simple text reporter + exit code
--------------------------------------------------------------------------------

local STATUS_SYMBOLS = {
	[TestEnum.TestStatus.Success] = "+",
	[TestEnum.TestStatus.Failure] = "-",
	[TestEnum.TestStatus.Skipped] = "~",
}

local function reportNode(node, level: number)
	local symbol = STATUS_SYMBOLS[node.status] or "?"
	print(("%s[%s] %s"):format((" "):rep(3 * level), symbol, node.planNode.phrase))
	for _, child in node.children do
		reportNode(child, level + 1)
	end
	if #node.errors > 0 then
		for _, message in node.errors do
			print(("%s    %s"):format((" "):rep(3 * level), (message:gsub("\n", "\n    "))))
		end
	end
end

print("Kraken Seas tests (TestEZ under Lune)")
print("")
for _, child in results.children do
	reportNode(child, 0)
end
print("")
print(("%d passed, %d failed, %d skipped"):format(results.successCount, results.failureCount, results.skippedCount))

if results.failureCount > 0 or #results.errors > 0 then
	process.exit(1)
end
process.exit(0)
