--!strict
-- SocialTdd.spec.luau — C-36 TDD sweep for the "crew, trade & museum" unit:
--   src/server/CrewService/**   (ISLAND_PADS sync, spawnHiredCrew, patcher/gunner beats)
--   src/server/TradeService/**  (trade math + validation, sync→delta covenant)
--   src/server/MuseumService/** (donation flow, capacity/upgrade tracks, banner)
--
-- The three server services resolve collaborators through the Roblox instance
-- tree (game:GetService, script.Parent:WaitForChild), which Lune cannot
-- resolve, so each service is compiled here with loadstring into an
-- environment stubbing exactly its collaborators (run.luau's QuestService
-- loader posture). The production modules are never modified.
--
-- Determinism: os.time/os.clock are stubbed per load (the day-rollover test
-- advances the stubbed clock — never a real wait), the CrewService beat loop's
-- task.spawn is a no-op so no while/true loop is entered, and the NPC gunner's
-- Random is a fixed midpoint mock (every trigger roll lands at 0.5, below the
-- §3.1 0.6 fire chance). table.freeze is only ever called on freshly built
-- module tables (one load per environment), so Lune 0.11's re-freeze throw
-- cannot hit.

local fs = require("@lune/fs")
local roblox = require("@lune/roblox")

local ProfileData = require("../shared/ProfileData")
local ProductCatalog = require("../shared/ProductCatalog")

local BASE_ENV = getfenv()

local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame
local Color3 = roblox.Color3

--------------------------------------------------------------------------------
-- Environment + mock library
--------------------------------------------------------------------------------

local function loadModule(path: string, env: { [string]: any }): any
	local source = fs.readFile(path)
	local chunk = assert(loadstring(source, "=" .. path))
	setfenv(chunk, setmetatable(env, { __index = BASE_ENV }))
	return chunk()
end

local WorldConfig = loadModule("src/shared/WorldConfig/init.luau", { Vector3 = Vector3 })

local function makeSignal(): any
	local listeners: { any } = {}
	local signal: any = {}
	function signal:Connect(fn: any): any
		local entry = { fn = fn, connected = true }
		table.insert(listeners, entry)
		return {
			Connected = true,
			Disconnect = function()
				entry.connected = false
			end,
		}
	end
	function signal:Fire(...)
		for _, entry in listeners do
			if entry.connected then
				entry.fn(...)
			end
		end
	end
	return signal
end

local CLASS_BASES: { [string]: { string } } = {
	Part = { "BasePart" },
	Seat = { "BasePart" },
	VehicleSeat = { "BasePart" },
	SpawnLocation = { "BasePart" },
	Model = {},
	Humanoid = {},
	Sound = {},
	WeldConstraint = {},
	ProximityPrompt = {},
	RemoteEvent = {},
	Folder = {},
	Workspace = {},
}

-- Pure-table Instance mock: property writes are plain fields (with Parent
-- maintaining the parent's child list and CFrame mirroring .Position), every
-- instance carries the few methods the loaded services use.
local function makeInstance(className: string): any
	local children: { any } = {}
	local attributes: { [string]: any } = {}
	local propSignals: { [string]: any } = {}
	local inst: any
	inst = setmetatable({
		_class = className,
		_children = children,
		_attributes = attributes,
		_propSignals = propSignals,
		_destroyed = false,
		Name = className,
		Parent = nil,
		Anchored = false,
		Triggered = makeSignal(),
		OnServerEvent = makeSignal(),
		OnClientEvent = makeSignal(),
		Activated = makeSignal(),
		Died = makeSignal(),
		AncestryChanged = makeSignal(),
	}, {
		__newindex = function(_t: any, k: string, v: any)
			if k == "Parent" then
				local old = rawget(inst, "Parent")
				if type(old) == "table" and old._children ~= nil then
					for index, child in old._children do
						if child == inst then
							table.remove(old._children, index)
							break
						end
					end
				end
				rawset(inst, "Parent", v)
				if type(v) == "table" and v._children ~= nil then
					table.insert(v._children, inst)
				end
			elseif k == "CFrame" then
				rawset(inst, "CFrame", v)
				-- Lune's typeof reports "CFrame" (not "userdata") for real CFrames.
				if type(v) == "table" or typeof(v) == "CFrame" then
					rawset(inst, "Position", v.Position)
				end
			else
				rawset(inst, k, v)
			end
		end,
	})
	local function isDestroyed(): boolean
		return rawget(inst, "_destroyed") == true
	end
	local methods: { [string]: any } = {
		GetChildren = function(_self: any): { any }
			local out: { any } = {}
			for _, child in children do
				if not isDestroyed() and not child._destroyed then
					table.insert(out, child)
				end
			end
			return out
		end,
		FindFirstChild = function(_self: any, name: string): any
			for _, child in children do
				if not child._destroyed and child.Name == name then
					return child
				end
			end
			return nil
		end,
		FindFirstChildOfClass = function(_self: any, class: string): any
			for _, child in children do
				if not child._destroyed and child._class == class then
					return child
				end
			end
			return nil
		end,
		IsA = function(_self: any, class: string): boolean
			if class == "Instance" then
				return true
			end
			local ownClass = rawget(inst, "_class")
			if ownClass == class then
				return true
			end
			for _, base in (CLASS_BASES[ownClass] or {}) do
				if base == class then
					return true
				end
			end
			return false
		end,
		IsDescendantOf = function(_self: any, ancestor: any): boolean
			local cursor = rawget(inst, "Parent")
			while cursor ~= nil do
				if cursor == ancestor then
					return true
				end
				cursor = if type(cursor) == "table" then rawget(cursor, "Parent") else nil
			end
			return false
		end,
		SetAttribute = function(_self: any, key: string, value: any)
			attributes[key] = value
		end,
		GetAttribute = function(_self: any, key: string): any
			return attributes[key]
		end,
		GetAttributeChangedSignal = function(_self: any, key: string): any
			local store = "attr:" .. key
			if propSignals[store] == nil then
				propSignals[store] = makeSignal()
			end
			return propSignals[store]
		end,
		GetPropertyChangedSignal = function(_self: any, key: string): any
			if propSignals[key] == nil then
				propSignals[key] = makeSignal()
			end
			return propSignals[key]
		end,
		WaitForChild = function(_self: any, name: string, _timeout: number?): any
			return inst:FindFirstChild(name)
		end,
		Destroy = function(_self: any)
			rawset(inst, "_destroyed", true)
			rawset(inst, "Parent", nil)
		end,
		PivotTo = function(_self: any, cf: any)
			rawset(inst, "_pivot", cf)
		end,
		Play = function(_self: any)
			rawset(inst, "_played", (rawget(inst, "_played") or 0) + 1)
		end,
		SetStateEnabled = function(_self: any, _state: any, _enabled: boolean) end,
		GetState = function(_self: any): any
			return nil
		end,
	}
	for name, fn in methods do
		rawset(inst, name, fn)
	end
	return inst
end

local function makePlayers(): any
	local list: { any } = {}
	local players: any = {
		PlayerAdded = makeSignal(),
		PlayerRemoving = makeSignal(),
		_list = list,
	}
	function players:GetPlayers(): { any }
		local out: { any } = {}
		for _, player in list do
			table.insert(out, player)
		end
		return out
	end
	function players:GetPlayerFromCharacter(character: any): any
		if type(character) == "table" then
			return character._player
		end
		return nil
	end
	function players:add(player: any)
		table.insert(list, player)
	end
	return players
end

local function makePlayer(userId: number, players: any): any
	local player: any = {
		UserId = userId,
		Name = "P" .. tostring(userId),
		DisplayName = "Player" .. tostring(userId),
		Parent = players,
		Character = nil,
		CharacterRemoving = makeSignal(),
		_loadCharacterCalls = 0,
	}
	player.LoadCharacter = function(_self: any)
		player._loadCharacterCalls += 1
	end
	local character = makeInstance("Model")
	character.Name = "Char_" .. tostring(userId)
	character._player = player
	local root = makeInstance("Part")
	root.Name = "HumanoidRootPart"
	root.Position = Vector3.new(0, 0, 0)
	root.Parent = character
	local humanoid = makeInstance("Humanoid")
	humanoid.Health = 100
	humanoid.WalkSpeed = 16
	humanoid.Parent = character
	player.Character = character
	player._root = root
	player._humanoid = humanoid
	if players ~= nil then
		players:add(player)
	end
	return player
end

local function makeGame(services: { [string]: any }): any
	local gameMock: any = {}
	function gameMock.GetService(_self: any, name: string): any
		local service = services[name]
		if service == nil then
			error("SocialTdd game mock: unexpected GetService(" .. tostring(name) .. ")")
		end
		return service
	end
	return gameMock
end

local function makeCollectionService(): any
	local tags: { [string]: { [any]: boolean } } = {}
	local addedSignals: { [string]: any } = {}
	local coll: any = {}
	function coll:AddTag(inst: any, tag: string)
		if tags[tag] == nil then
			tags[tag] = {}
		end
		local wasTagged = tags[tag][inst] == true
		tags[tag][inst] = true
		if not wasTagged and addedSignals[tag] ~= nil then
			addedSignals[tag]:Fire(inst)
		end
	end
	function coll:RemoveTag(inst: any, tag: string)
		if tags[tag] ~= nil then
			tags[tag][inst] = nil
		end
	end
	function coll:HasTag(inst: any, tag: string): boolean
		return tags[tag] ~= nil and tags[tag][inst] == true
	end
	function coll:GetTagged(tag: string): { any }
		local out: { any } = {}
		if tags[tag] ~= nil then
			for inst in pairs(tags[tag]) do
				table.insert(out, inst)
			end
		end
		return out
	end
	function coll:GetInstanceAddedSignal(tag: string): any
		if addedSignals[tag] == nil then
			addedSignals[tag] = makeSignal()
		end
		return addedSignals[tag]
	end
	return coll
end

-- Lazily materialized Enum: Enum.Any.Token returns a stable unique token, so
-- identity comparisons (GetState() == Enum.HumanoidStateType.Swimming) hold.
local enumRoot: any
enumRoot = setmetatable({}, {
	__index = function(_t: any, enumType: string): any
		local item = setmetatable({}, {
			__index = function(_t2: any, token: string): any
				return { enumType = enumType, token = token }
			end,
		})
		rawset(enumRoot, enumType, item)
		return item
	end,
})

--------------------------------------------------------------------------------
-- Per-service harness state + loaders
--------------------------------------------------------------------------------

type HarnessState = {
	fired: { any },
	warns: { string },
	prints: { any },
	order: { any },
	osTime: number,
	osClock: number,
	liveOpsMultiplier: { [string]: number },
	profileState: any,
	telemetryState: any,
	telemetryModule: any,
	players: any,
	collection: any,
	workspaceMock: any,
	heartbeat: any,
	combat: any,
	textFilter: any,
	findCalls: number,
	stand: any,
}

local function makeState(): HarnessState
	return {
		fired = {},
		warns = {},
		prints = {},
		order = {},
		osTime = 1764600000, -- fixed instant, never the real clock
		osClock = 0,
		liveOpsMultiplier = {},
		profileState = nil,
		telemetryState = nil,
		telemetryModule = nil,
		players = nil,
		collection = nil,
		workspaceMock = nil,
		heartbeat = nil,
		combat = nil,
		textFilter = nil,
		findCalls = 0,
		stand = nil,
	}
end

local function makeProfileServiceFake(state: HarnessState): any
	local stateRef = state
	local svc: any = {
		isLoaded = function(_player: any): boolean
			return stateRef.profileState.profile ~= nil
		end,
		getProfile = function(_player: any): any
			return stateRef.profileState.profile
		end,
		fireSync = function(player: any)
			table.insert(stateRef.profileState.syncs, player)
			table.insert(stateRef.order, { kind = "sync", player = player })
		end,
	}
	return svc
end

local function makeTelemetryFake(state: HarnessState): any
	local stateRef = state
	local function builder(eventName: string): any
		return function(userId: number, ...)
			return { event = eventName, userId = userId, data = { ... } }
		end
	end
	local telemetry: any = {
		newFirstSale = builder("FirstSale"),
		newMuseumDonated = builder("MuseumDonated"),
		newCrewJoined = builder("CrewJoined"),
		newRoleChanged = builder("RoleChanged"),
		newNpcHired = builder("NpcHired"),
		newOverboard = builder("Overboard"),
		newPlayerScooped = builder("PlayerScooped"),
	}
	function telemetry.push(envelope: any)
		table.insert(stateRef.telemetryState.pushed, envelope)
	end
	state.telemetryModule = telemetry
	return telemetry
end

local function makeRemoteFake(state: HarnessState, name: string): any
	local stateRef = state
	local remote = makeInstance("RemoteEvent")
	remote.Name = name
	function remote:FireClient(player: any, ...)
		local args = { ... }
		table.insert(stateRef.fired, { remote = name, player = player, args = args })
		table.insert(stateRef.order, { kind = "delta", remote = name, player = player, args = args })
	end
	function remote:FireAllClients(...)
		local args = { ... }
		table.insert(stateRef.fired, { remote = name, allClients = true, args = args })
		table.insert(stateRef.order, { kind = "deltaAll", remote = name, args = args })
	end
	return remote
end

local function makeReplicatedStorage(state: HarnessState, remotes: { [string]: any }): any
	local telemetry = makeTelemetryFake(state)
	state.telemetryState = { pushed = {} }
	local shared: any = {
		ProfileData = ProfileData,
		ProductCatalog = ProductCatalog,
		Telemetry = telemetry,
		WorldConfig = WorldConfig,
	}
	function shared:WaitForChild(name: string, _timeout: number?): any
		return (shared :: any)[name]
	end
	local remotesNode = table.clone(remotes) :: any
	function remotesNode:WaitForChild(name: string, _timeout: number?): any
		return (remotesNode :: any)[name]
	end
	local rs: any = {
		Shared = shared,
		Remotes = remotesNode,
	}
	function rs:WaitForChild(name: string, _timeout: number?): any
		return (rs :: any)[name]
	end
	return rs
end

local function baseServiceEnv(state: HarnessState, services: { [string]: any }, serverFakes: { [string]: any }): any
	local serverParent: any = {}
	function serverParent:WaitForChild(name: string, _timeout: number?): any
		return serverFakes[name]
	end
	local resolvable: { [any]: boolean } = {
		[ProfileData] = true,
		[ProductCatalog] = true,
		[WorldConfig] = true,
		[state.telemetryModule] = true,
	}
	for _, fake in serverFakes do
		resolvable[fake] = true
	end
	local env = {
		game = makeGame(services),
		script = { Parent = serverParent },
		Instance = {
			new = function(className: string, _parent: any?): any
				return makeInstance(className)
			end,
		},
		Enum = enumRoot,
		Vector3 = Vector3,
		CFrame = CFrame,
		Color3 = Color3,
		task = {
			spawn = function() end, -- the CrewService beat loop must never run
			wait = function() end,
			delay = function() end,
			defer = function() end,
		},
		os = {
			time = function(): number
				return state.osTime
			end,
			clock = function(): number
				return state.osClock
			end,
			date = os.date,
		},
		warn = function(message: string)
			table.insert(state.warns, message)
		end,
		print = function(...)
			table.insert(state.prints, { ... })
		end,
		require = function(target: any): any
			if resolvable[target] then
				return target
			end
			error("SocialTdd require mock: unexpected require target " .. tostring(target))
		end,
	}
	return env
end

local function loadTradeService(state: HarnessState): any
	state.profileState = { profile = nil, syncs = {} }
	local profileSvc = makeProfileServiceFake(state)
	local collection = makeCollectionService()
	state.collection = collection
	state.players = makePlayers()
	local rs = makeReplicatedStorage(state, {
		DoubloonDelta = makeRemoteFake(state, "DoubloonDelta"),
		SellTreasure = makeRemoteFake(state, "SellTreasure"),
	})
	local liveOps = {
		getModifier = function(kind: string): number
			return state.liveOpsMultiplier[kind] or 1
		end,
	}
	local stand = makeInstance("Part")
	stand.Name = "VendorStand"
	stand.Position = Vector3.new(0, 0, 0)
	collection:AddTag(stand, "VendorStand")
	state.stand = stand
	local env = baseServiceEnv(state, { ReplicatedStorage = rs, CollectionService = collection }, {
		ProfileService = profileSvc,
		LiveOpsService = liveOps,
	})
	return loadModule("src/server/TradeService/init.luau", env)
end

local function loadMuseumService(state: HarnessState): any
	state.profileState = { profile = nil, syncs = {} }
	local profileSvc = makeProfileServiceFake(state)
	local collection = makeCollectionService()
	state.collection = collection
	state.players = makePlayers()
	state.textFilter = { error = false, filtered = nil }
	local textService = {
		FilterStringAsync = function(_self: any, text: string, _userId: number, _context: any): any
			if state.textFilter.error then
				error("filter boom")
			end
			local result = if state.textFilter.filtered ~= nil then state.textFilter.filtered else text
			return {
				GetNonChatStringForBroadcastAsync = function(): string
					return result
				end,
			}
		end,
	}
	local workspaceMock = makeInstance("Workspace")
	state.workspaceMock = workspaceMock
	local rs = makeReplicatedStorage(state, {
		DonateArtifact = makeRemoteFake(state, "DonateArtifact"),
		DoubloonDelta = makeRemoteFake(state, "DoubloonDelta"),
		KrakenBanner = makeRemoteFake(state, "KrakenBanner"),
	})
	local env = baseServiceEnv(state, {
		CollectionService = collection,
		Players = state.players,
		ReplicatedStorage = rs,
		TextService = textService,
		Workspace = workspaceMock,
	}, { ProfileService = profileSvc })
	return loadModule("src/server/MuseumService/init.luau", env)
end

local function makeCrewServiceEnv(state: HarnessState, combatFake: any?): any
	state.profileState = { profile = nil, syncs = {} }
	local profileSvc = makeProfileServiceFake(state)
	local collection = makeCollectionService()
	state.collection = collection
	state.players = makePlayers()
	local runService = { Heartbeat = makeSignal() }
	state.heartbeat = runService.Heartbeat
	local workspaceMock = makeInstance("Workspace")
	state.workspaceMock = workspaceMock
	local rawFindChild = workspaceMock.FindFirstChild
	function workspaceMock:FindFirstChild(name: string): any
		state.findCalls += 1
		return rawFindChild(workspaceMock, name)
	end
	local rs = makeReplicatedStorage(state, {
		CrewRoleState = makeRemoteFake(state, "CrewRoleState"),
		DoubloonDelta = makeRemoteFake(state, "DoubloonDelta"),
		OverboardState = makeRemoteFake(state, "OverboardState"),
	})
	local boatService = {
		maxSpeedFor = function(_boat: any): number?
			return nil
		end,
	}
	if combatFake == nil then
		state.combat = { hostile = nil, fires = {} }
	end
	local combat = combatFake
		or {
			findHostileTargeting = function(_boat: any): any
				return state.combat.hostile
			end,
			fireGunnerShot = function(_boat: any, aim: any): boolean
				table.insert(state.combat.fires, { aim = aim })
				return true
			end,
		}
	local env = baseServiceEnv(state, {
		CollectionService = collection,
		Players = state.players,
		ReplicatedStorage = rs,
		RunService = runService,
	}, {
		CombatService = combat,
		ProfileService = profileSvc,
		BoatService = boatService,
	})
	env.workspace = workspaceMock
	env.Random = {
		new = function(): any
			-- Fixed midpoint mock: every NextNumber lands exactly halfway — the
			-- gunner's trigger roll (0.5) always sits below the §3.1 0.6 fire
			-- chance, and the desync roll returns exactly 2.0 of the 4 s beat.
			return {
				NextNumber = function(_self: any, min: number?, max: number?): number
					local low = min or 0
					local high = max or 1
					return low + (high - low) * 0.5
				end,
			}
		end,
	}
	return env
end

local function loadCrewService(state: HarnessState): any
	local env = makeCrewServiceEnv(state)
	return loadModule("src/server/CrewService/init.luau", env)
end

local function makeCrewBoat(state: HarnessState, userId: number): (any, any)
	local boat = makeInstance("Model")
	boat.Name = "PlayerBoat_" .. tostring(userId)
	state.collection:AddTag(boat, "PlayerBoat")
	local hull = makeInstance("Part")
	hull.Name = "Hull"
	hull.Size = Vector3.new(4, 1, 12)
	hull.CFrame = CFrame.new(0, 0, 0)
	hull:SetAttribute("hullHp", 40)
	hull:SetAttribute("maxHp", 100)
	hull.Parent = boat
	boat.Parent = state.workspaceMock
	return boat, hull
end

local function countChildrenNamed(boat: any, name: string): number
	local count = 0
	for _, child in boat:GetChildren() do
		if child.Name == name and not child._destroyed then
			count += 1
		end
	end
	return count
end

local function makeTradeProfile(): any
	return {
		doubloons = 100,
		upgrades = { museumWing = 0 },
		treasureInventory = {},
		stats = { digs = 0, sells = 0 },
	}
end

local function makeMuseumProfile(): any
	return {
		doubloons = 100,
		upgrades = { museumWing = 0 },
		treasureInventory = {},
		stats = { digs = 0, sells = 0 },
	}
end

-- Catalog id helpers (derived, never hardcoded — a frozen-catalog edit cannot
-- silently break the assertions).
local function idWithValue(value: number): string?
	for itemId, def in ProfileData.TREASURE_CATALOG do
		if def.questKey ~= true and def.doubloonValue == value then
			return itemId
		end
	end
	return nil
end

local function firstQuestKeyId(): string?
	for itemId, def in ProfileData.TREASURE_CATALOG do
		if def.questKey == true then
			return itemId
		end
	end
	return nil
end

local function firstUniqueIds(count: number): { string }
	local out: { string } = {}
	for itemId, def in ProfileData.TREASURE_CATALOG do
		if def.questKey ~= true then
			table.insert(out, itemId)
		end
		if #out >= count then
			break
		end
	end
	return out
end

-- Count collectible uniques the same way MuseumService derives its board total.
local TOTAL_UNIQUE_COUNT = 0
for _itemId, def in ProfileData.TREASURE_CATALOG do
	if def.questKey ~= true then
		TOTAL_UNIQUE_COUNT += 1
	end
end

local function pushedEvent(state: HarnessState, eventName: string): any?
	for _, envelope in state.telemetryState.pushed do
		if envelope.event == eventName then
			return envelope
		end
	end
	return nil
end

--------------------------------------------------------------------------------
-- Suite
--------------------------------------------------------------------------------

return function()
	--------------------------------------------------------------------------------
	-- WorldConfig.ISLAND_SHORELINES sync: both CrewService and BoatService now
	-- consume the single frozen WorldConfig table (no hand-synced duplicates),
	-- and every row must derive from ArchipelagoBuilder canonical bounds.
	--------------------------------------------------------------------------------

	local function parseRectTable(path: string, tableName: string): { { number } }
		local source = fs.readFile(path)
		local start = string.find(source, tableName, 1, true)
		assert(start ~= nil, "table " .. tableName .. " not found in " .. path)
		local openBrace = string.find(source, "{", start :: number, true)
		local closeBrace = string.find(source, "\n}", openBrace :: number, true)
		local body = string.sub(source, openBrace :: number, closeBrace :: number)
		local rows: { { number } } = {}
		for cx, hx, minZ, maxZ in
			string.gmatch(
				body,
				"centerX%s*=%s*(-?%d+)%s*,.-halfX%s*=%s*(-?%d+)%s*,.-minZ%s*=%s*(-?%d+)%s*,%s*maxZ%s*=%s*(-?%d+)"
			)
		do
			table.insert(rows, {
				tonumber(cx) :: number,
				tonumber(hx) :: number,
				tonumber(minZ) :: number,
				tonumber(maxZ) :: number,
			})
		end
		return rows
	end

	local function parseCanonicalBounds(): { { number } }
		local source = fs.readFile("src/server/IslandService/Islands/ArchipelagoBuilder.luau")
		local rows: { { number } } = {}
		for _name, cx, _cy, cz, w, l in
			string.gmatch(
				source,
				"local%s+b(%w+)%s*=%s*makeBounds%(Vector3%.new%((-?%d+),%s*(%d+),%s*(-?%d+)%),%s*(%d+),%s*(%d+)"
			)
		do
			table.insert(rows, {
				tonumber(cx) :: number,
				tonumber(cz) :: number,
				tonumber(w) :: number,
				tonumber(l) :: number,
			})
		end
		return rows
	end

	local WORLD_SHORES = parseRectTable("src/shared/WorldConfig/init.luau", "WorldConfig.ISLAND_SHORELINES =")
	local CREW_SOURCE = fs.readFile("src/server/CrewService/init.luau")
	local BOAT_SOURCE = fs.readFile("src/server/BoatService/init.luau")
	local CANONICAL = parseCanonicalBounds()

	describe("WorldConfig.ISLAND_SHORELINES sync", function()
		it("is consumed by both CrewService and BoatService instead of hand-synced duplicates", function()
			expect(#WORLD_SHORES).to.equal(8)
			expect(string.find(CREW_SOURCE, "WorldConfig.ISLAND_SHORELINES", 1, true) ~= nil).to.equal(true)
			expect(string.find(CREW_SOURCE, "local ISLAND_PADS", 1, true) == nil).to.equal(true)
			expect(string.find(BOAT_SOURCE, "WorldConfig", 1, true) ~= nil).to.equal(true)
			expect(string.find(BOAT_SOURCE, "local ISLAND_SHORELINES", 1, true) == nil).to.equal(true)
		end)

		it(
			"derives every shoreline from the ArchipelagoBuilder canonical bounds (halfX = width/2, Z span floor..ceil)",
			function()
				expect(#CANONICAL).to.equal(8)
				for index, pad in WORLD_SHORES do
					local cx = CANONICAL[index][1]
					local cz = CANONICAL[index][2]
					local w = CANONICAL[index][3]
					local l = CANONICAL[index][4]
					expect(pad[1]).to.equal(cx)
					expect(pad[2]).to.equal(math.ceil(w / 2))
					expect(pad[3]).to.equal(math.floor(cz - l / 2))
					expect(pad[4]).to.equal(math.ceil(cz + l / 2))
					expect(pad[3] < pad[4]).to.equal(true)
				end
			end
		)
	end)

	--------------------------------------------------------------------------------
	-- CrewService.spawnHiredCrew — payload validation + spawn lifecycle
	--------------------------------------------------------------------------------

	describe("CrewService.spawnHiredCrew", function()
		it("rejects malformed compositions silently, before any boat lookup or warn", function()
			local state = makeState()
			local service = loadCrewService(state)
			local player = makePlayer(7, state.players)

			service.spawnHiredCrew(player, 1.5, 0) -- fractional
			service.spawnHiredCrew(player, -1, 1) -- negative
			service.spawnHiredCrew(player, 0, 0) -- empty composition
			service.spawnHiredCrew(player, 5, 4) -- 9 > CREW_MAX_NPCS (8)
			service.spawnHiredCrew(player, 0 / 0, 1) -- NaN
			service.spawnHiredCrew(player, math.huge, 0) -- inf

			expect(#state.warns).to.equal(0)
			expect(state.findCalls).to.equal(0)
		end)

		it("skips a player who already left (Parent nil) with no side effects", function()
			local state = makeState()
			local service = loadCrewService(state)
			local player = makePlayer(8, state.players)
			player.Parent = nil
			service.spawnHiredCrew(player, 1, 0)
			expect(#state.warns).to.equal(0)
			expect(state.findCalls).to.equal(0)
		end)

		it("warns and spawns nothing when the owner has no PlayerBoat model", function()
			local state = makeState()
			local service = loadCrewService(state)
			local player = makePlayer(9, state.players)
			service.spawnHiredCrew(player, 2, 0)
			expect(#state.warns).to.equal(1)
			expect(state.findCalls).to.equal(1)
		end)

		it("spawns the hired composition as frozen CrewPatcher/CrewGunner rigs parented to the boat", function()
			local state = makeState()
			local service = loadCrewService(state)
			local player = makePlayer(10, state.players)
			local boat, _hull = makeCrewBoat(state, 10)
			_ = _hull

			service.spawnHiredCrew(player, 2, 1)

			expect(countChildrenNamed(boat, "CrewPatcher")).to.equal(2)
			expect(countChildrenNamed(boat, "CrewGunner")).to.equal(1)
			for _, child in boat:GetChildren() do
				if child.Name == "CrewPatcher" or child.Name == "CrewGunner" then
					local humanoid = child:FindFirstChildOfClass("Humanoid")
					expect(humanoid ~= nil).to.equal(true)
					expect(humanoid.PlatformStand).to.equal(true)
					expect(humanoid.RequiresNeck).to.equal(false)
				end
			end
		end)

		it("replaces the previous composition idempotently (old rigs destroyed)", function()
			local state = makeState()
			local service = loadCrewService(state)
			local player = makePlayer(11, state.players)
			local boat, _hull = makeCrewBoat(state, 11)
			_ = _hull

			service.spawnHiredCrew(player, 1, 0)
			service.spawnHiredCrew(player, 1, 1)

			expect(countChildrenNamed(boat, "CrewPatcher")).to.equal(1)
			expect(countChildrenNamed(boat, "CrewGunner")).to.equal(1)
		end)
	end)

	--------------------------------------------------------------------------------
	-- CrewService patcher beat — repair math (§3.1: 6 HP/s, ceiling 80, anchor
	-- pause, hullHp <= 0 guard, fail-closed attribute seam)
	--------------------------------------------------------------------------------

	describe("CrewService patcher repair beat", function()
		it("repairs at 6 HP/s, clamps at the hull's own maxHp below the ceiling, and stops at the ceiling", function()
			local state = makeState()
			local service = loadCrewService(state)
			local player = makePlayer(20, state.players)
			local _boat, hull = makeCrewBoat(state, 20)
			_ = _boat
			service.spawnHiredCrew(player, 1, 0)

			state.heartbeat:Fire(1)
			expect(hull:GetAttribute("hullHp")).to.equal(46)

			-- 78 -> min(84, min(80, 100)) = 80: the ceiling clamp, then it stops.
			hull:SetAttribute("hullHp", 78)
			state.heartbeat:Fire(1)
			expect(hull:GetAttribute("hullHp")).to.equal(80)
			state.heartbeat:Fire(1)
			expect(hull:GetAttribute("hullHp")).to.equal(80)

			-- Scaled ceiling (0.8 * maxHp): a 70 HP hull stops at 56 HP, and a
			-- higher-tier 200 HP hull repairs past the old flat 80 up to 160 HP.
			hull:SetAttribute("maxHp", 70)
			hull:SetAttribute("hullHp", 52)
			state.heartbeat:Fire(1)
			expect(hull:GetAttribute("hullHp")).to.equal(56)
			state.heartbeat:Fire(1)
			expect(hull:GetAttribute("hullHp")).to.equal(56)

			hull:SetAttribute("maxHp", 200)
			hull:SetAttribute("hullHp", 156)
			state.heartbeat:Fire(1)
			expect(hull:GetAttribute("hullHp")).to.equal(160)
			state.heartbeat:Fire(1)
			expect(hull:GetAttribute("hullHp")).to.equal(160)
		end)

		it("pauses while the hull is Anchored and never touches hullHp <= 0 or non-number attributes", function()
			local state = makeState()
			local service = loadCrewService(state)
			local player = makePlayer(21, state.players)
			local _boat, hull = makeCrewBoat(state, 21)
			_ = _boat
			service.spawnHiredCrew(player, 1, 0)

			hull.Anchored = true
			hull:SetAttribute("hullHp", 30)
			state.heartbeat:Fire(1)
			expect(hull:GetAttribute("hullHp")).to.equal(30)

			hull.Anchored = false
			hull:SetAttribute("hullHp", 0)
			state.heartbeat:Fire(1)
			expect(hull:GetAttribute("hullHp")).to.equal(0)

			hull:SetAttribute("hullHp", "corrupt")
			state.heartbeat:Fire(1)
			expect(hull:GetAttribute("hullHp")).to.equal("corrupt")
		end)

		it("despawns the whole crew at the next UTC day (stubbed clock, no waits)", function()
			local state = makeState()
			local service = loadCrewService(state)
			local player = makePlayer(22, state.players)
			local boat, _hull = makeCrewBoat(state, 22)
			_ = _hull
			service.spawnHiredCrew(player, 1, 1)
			expect(countChildrenNamed(boat, "CrewPatcher")).to.equal(1)

			state.osTime += 86400
			state.heartbeat:Fire(0.1)

			expect(countChildrenNamed(boat, "CrewPatcher")).to.equal(0)
			expect(countChildrenNamed(boat, "CrewGunner")).to.equal(0)
		end)
	end)

	--------------------------------------------------------------------------------
	-- CrewService gunner beat — §3.1 fire-permission config around the
	-- CombatService.fireGunnerShot seam
	--------------------------------------------------------------------------------

	describe("CrewService gunner fire beat", function()
		it("holds fire until the 4 s beat, then fires at the §3.1 cadence with a unit aim bearing", function()
			local state = makeState()
			local service = loadCrewService(state)
			local player = makePlayer(30, state.players)
			local boat, hull = makeCrewBoat(state, 30)
			local hostile = makeInstance("Part")
			hostile.Position = Vector3.new(0, 0, 100)
			state.combat.hostile = hostile

			service.spawnHiredCrew(player, 0, 1)

			-- Desync roll is the fixed 2.0 of 4 s, so the first trigger is the
			-- 4th 0.5 s beat; hold fire before it.
			for _ = 1, 3 do
				state.heartbeat:Fire(0.5)
			end
			expect(#state.combat.fires).to.equal(0)

			for _ = 1, 9 do
				state.heartbeat:Fire(0.5)
			end
			expect(#state.combat.fires).to.equal(2) -- beats 4 and 12: the 4 s cadence

			local aim = state.combat.fires[1].aim
			expect(aim.X).to.equal(0)
			expect(aim.Z).to.equal(1)
			expect(aim.Magnitude).to.equal(1)
			_ = boat
			_ = hull
		end)

		it("never fires at a hostile beyond the 300 stud §3.1 range", function()
			local state = makeState()
			local service = loadCrewService(state)
			local player = makePlayer(31, state.players)
			makeCrewBoat(state, 31)
			local hostile = makeInstance("Part")
			hostile.Position = Vector3.new(0, 0, 400)
			state.combat.hostile = hostile

			service.spawnHiredCrew(player, 0, 1)
			for _ = 1, 16 do
				state.heartbeat:Fire(0.5)
			end
			expect(#state.combat.fires).to.equal(0)
		end)

		it("never fires without a live hostile, and idles with a boot warn when combat is degraded", function()
			local state = makeState()
			local service = loadCrewService(state)
			local player = makePlayer(32, state.players)
			makeCrewBoat(state, 32)
			service.spawnHiredCrew(player, 0, 1)
			for _ = 1, 16 do
				state.heartbeat:Fire(0.5)
			end
			expect(#state.combat.fires).to.equal(0)

			-- Degraded seam: a second load whose CombatService carries neither
			-- seam — the module warns once and the gunner idles without error.
			local degradedState = makeState()
			local degradedEnv = makeCrewServiceEnv(degradedState, {})
			loadModule("src/server/CrewService/init.luau", degradedEnv)
			expect(#degradedState.warns > 0).to.equal(true)
		end)
	end)

	--------------------------------------------------------------------------------
	-- TradeService — trade math + validation
	--------------------------------------------------------------------------------

	describe("TradeService.sellAll", function()
		it("sells every sellable stack, keeps questKey and unknown stacks, and pays the exact sum", function()
			local state = makeState()
			local service = loadTradeService(state)
			local player = makePlayer(40, state.players)
			local profile = makeTradeProfile()
			local value5 = idWithValue(5) :: string
			local value15 = idWithValue(15) :: string
			local questId = firstQuestKeyId() :: string
			profile.treasureInventory = {
				{ itemId = value5, count = 2 },
				{ itemId = value15, count = 1 },
				{ itemId = questId, count = 3 },
				{ itemId = "unknownItemId", count = 2 },
			}
			state.profileState.profile = profile

			service.sellAll(player)

			local expectedTotal = 2 * 5 + 15
			expect(profile.doubloons).to.equal(100 + expectedTotal)
			expect(profile.stats.sells).to.equal(1)
			expect(#profile.treasureInventory).to.equal(2)
			expect(profile.treasureInventory[1].itemId).to.equal(questId)
			expect(profile.treasureInventory[2].itemId).to.equal("unknownItemId")

			-- Covenant: ProfileSync FIRST, DoubloonDelta(newTotal, "sell") SECOND.
			expect(#state.order).to.equal(2)
			expect(state.order[1].kind).to.equal("sync")
			expect(state.order[2].kind).to.equal("delta")
			expect(state.order[2].remote).to.equal("DoubloonDelta")
			expect(state.order[2].args[1]).to.equal(100 + expectedTotal)
			expect(state.order[2].args[2]).to.equal(ProfileData.DOUBLOON_SOURCES.sell.id)

			local firstSale = pushedEvent(state, "FirstSale")
			expect(firstSale ~= nil).to.equal(true)
		end)

		it("is a no-op (no sells, no sync, no delta) when nothing is sellable", function()
			local state = makeState()
			local service = loadTradeService(state)
			local player = makePlayer(41, state.players)
			local profile = makeTradeProfile()
			local questId = firstQuestKeyId() :: string
			profile.treasureInventory = { { itemId = questId, count = 2 } }
			state.profileState.profile = profile

			service.sellAll(player)

			expect(profile.stats.sells).to.equal(0)
			expect(profile.doubloons).to.equal(100)
			expect(#profile.treasureInventory).to.equal(1)
			expect(#state.order).to.equal(0)
		end)

		it("fires FirstSale exactly once per profile", function()
			local state = makeState()
			local service = loadTradeService(state)
			local player = makePlayer(42, state.players)
			local profile = makeTradeProfile()
			local value5 = idWithValue(5) :: string
			profile.treasureInventory = { { itemId = value5, count = 1 } }
			state.profileState.profile = profile

			service.sellAll(player)
			profile.treasureInventory = { { itemId = value5, count = 1 } }
			service.sellAll(player)

			local firstSaleCount = 0
			for _, envelope in state.telemetryState.pushed do
				if envelope.event == "FirstSale" then
					firstSaleCount += 1
				end
			end
			expect(firstSaleCount).to.equal(1)
		end)
	end)

	describe("TradeService.sellStack", function()
		it("rejects unknown ids, questKey items, and non-positive or fractional counts with no side effects", function()
			local state = makeState()
			local service = loadTradeService(state)
			local player = makePlayer(43, state.players)
			local profile = makeTradeProfile()
			local value15 = idWithValue(15) :: string
			local questId = firstQuestKeyId() :: string
			profile.treasureInventory = { { itemId = value15, count = 2 }, { itemId = questId, count = 1 } }
			state.profileState.profile = profile

			service.sellStack(player, "notACatalogId", 2)
			service.sellStack(player, questId, 1)
			service.sellStack(player, value15, 0)
			service.sellStack(player, value15, -1)
			service.sellStack(player, value15, 1.5)

			expect(profile.stats.sells).to.equal(0)
			expect(profile.doubloons).to.equal(100)
			expect(#profile.treasureInventory).to.equal(2)
			expect(#state.order).to.equal(0)
		end)

		it("rejects partial and oversell counts — only the FULL held stack sells", function()
			local state = makeState()
			local service = loadTradeService(state)
			local player = makePlayer(44, state.players)
			local profile = makeTradeProfile()
			local value15 = idWithValue(15) :: string
			profile.treasureInventory = { { itemId = value15, count = 2 } }
			state.profileState.profile = profile

			service.sellStack(player, value15, 1) -- partial
			expect(#state.order).to.equal(0)
			service.sellStack(player, value15, 3) -- oversell
			expect(#state.order).to.equal(0)
			expect(#profile.treasureInventory).to.equal(1)

			service.sellStack(player, value15, 2) -- the full stack
			expect(#profile.treasureInventory).to.equal(0)
			expect(profile.doubloons).to.equal(100 + 2 * 15)
			expect(profile.stats.sells).to.equal(1)
			expect(#state.order).to.equal(2)
		end)

		it("fails the range gate closed: no stand, no character, or beyond MAX_TRADE_DISTANCE rejects", function()
			local state = makeState()
			local service = loadTradeService(state)
			local player = makePlayer(45, state.players)
			local profile = makeTradeProfile()
			local value5 = idWithValue(5) :: string
			profile.treasureInventory = { { itemId = value5, count = 1 } }
			state.profileState.profile = profile

			-- No tagged stand at all.
			state.collection:RemoveTag(state.stand, "VendorStand")
			service.sellStack(player, value5, 1)
			expect(#state.order).to.equal(0)

			-- Stand back, but no live character root.
			state.collection:AddTag(state.stand, "VendorStand")
			local savedCharacter = player.Character
			player.Character = nil
			service.sellStack(player, value5, 1)
			expect(#state.order).to.equal(0)

			-- Character present but beyond the gate.
			player.Character = savedCharacter
			player._root.Position = Vector3.new(30, 0, 0)
			service.sellStack(player, value5, 1)
			expect(#state.order).to.equal(0)

			-- Exactly at the gate: inside, the sale commits.
			player._root.Position = Vector3.new(24, 0, 0)
			service.sellStack(player, value5, 1)
			expect(#state.order).to.equal(2)
			expect(profile.doubloons).to.equal(105)
		end)

		it("applies the ×1.5 booster with one final half-up rounding (15 → 23)", function()
			local state = makeState()
			local service = loadTradeService(state)
			local player = makePlayer(46, state.players)
			local profile = makeTradeProfile()
			local value15 = idWithValue(15) :: string
			profile.treasureInventory = { { itemId = value15, count = 1 } }
			state.profileState.profile = profile
			profile.boosterActiveUntil = state.osTime + 60

			service.sellStack(player, value15, 1)
			expect(profile.doubloons).to.equal(123)
		end)

		it(
			"scales the payout by the LiveOps saleMultiplier seam and reports the boosted payout to the listener",
			function()
				local state = makeState()
				local service = loadTradeService(state)
				state.liveOpsMultiplier.saleMultiplier = 1.25
				local player = makePlayer(47, state.players)
				local profile = makeTradeProfile()
				local value15 = idWithValue(15) :: string
				profile.treasureInventory = { { itemId = value15, count = 1 } }
				state.profileState.profile = profile

				local listenerCalls: { number } = {}
				service.setSaleListener(function(_player: any, doubloonsGained: number)
					table.insert(listenerCalls, doubloonsGained)
				end)

				-- floor(15 * 1.25 + 0.5) = 19 (18.75 rounds half-up once).
				service.sellStack(player, value15, 1)
				expect(profile.doubloons).to.equal(119)
				expect(listenerCalls[1]).to.equal(19)

				-- Booster × festival stack: floor(15 * 1.25 * 1.5 + 0.5) = 28 (28.125).
				profile.boosterActiveUntil = state.osTime + 60
				profile.treasureInventory = { { itemId = value15, count = 1 } }
				service.sellStack(player, value15, 1)
				expect(profile.doubloons).to.equal(119 + 28)
				expect(listenerCalls[2]).to.equal(28)
			end
		)

		it("ignores a corrupt booster timer (a payout path must never throw)", function()
			local state = makeState()
			local service = loadTradeService(state)
			local player = makePlayer(48, state.players)
			local profile = makeTradeProfile()
			local value15 = idWithValue(15) :: string
			profile.treasureInventory = { { itemId = value15, count = 1 } }
			state.profileState.profile = profile
			profile.boosterActiveUntil = "corrupt"

			service.sellStack(player, value15, 1)
			expect(profile.doubloons).to.equal(115)
		end)
	end)

	--------------------------------------------------------------------------------
	-- MuseumService — donation flow, capacity/upgrade tracks, banner
	--------------------------------------------------------------------------------

	describe("MuseumService kiosk", function()
		it("builds the shared kiosk: six podiums + the centerpiece plinth, all tagged MuseumPodium", function()
			local state = makeState()
			loadMuseumService(state)
			local kiosk = state.workspaceMock:FindFirstChild("MuseumKiosk")
			expect(kiosk ~= nil).to.equal(true)
			local podiumCount = 0
			for _, child in kiosk:GetChildren() do
				if string.find(child.Name, "MuseumPodium", 1, true) then
					podiumCount += 1
				end
			end
			expect(podiumCount).to.equal(6)
			expect(#state.collection:GetTagged("MuseumPodium")).to.equal(7)
		end)
	end)

	describe("MuseumService.donate validation", function()
		local function standOnPodium(player: any)
			-- The kiosk's first podium center is (-34, 3.5, 544) — stand on it.
			player._root.Position = Vector3.new(-34, 4.5, 544)
		end

		it("fails silent on malformed payloads (no telemetry)", function()
			local state = makeState()
			local service = loadMuseumService(state)
			local player = makePlayer(50, state.players)
			state.profileState.profile = makeMuseumProfile()

			expect(service.donate(player, 42)).to.equal(false)
			expect(#state.telemetryState.pushed).to.equal(0)
		end)

		it("rejects unknown ids and questKey items with a PurchaseRejected 'invalid' envelope", function()
			local state = makeState()
			local service = loadMuseumService(state)
			local player = makePlayer(51, state.players)
			standOnPodium(player)
			local profile = makeMuseumProfile()
			profile.treasureInventory = { { itemId = idWithValue(5) :: string, count = 1 } }
			state.profileState.profile = profile

			expect(service.donate(player, "notACatalogId")).to.equal(false)
			expect(service.donate(player, firstQuestKeyId() :: string)).to.equal(false)

			local rejected = 0
			for _, envelope in state.telemetryState.pushed do
				if envelope.event == "PurchaseRejected" then
					rejected += 1
					expect(envelope.data.remote).to.equal("DonateArtifact")
					expect(envelope.data.reason).to.equal("invalid")
				end
			end
			expect(rejected).to.equal(2)
			expect(profile.doubloons).to.equal(100)
		end)

		it("fails the range gate closed: no podium in reach rejects with 'range'", function()
			local state = makeState()
			local service = loadMuseumService(state)
			local player = makePlayer(52, state.players)
			local profile = makeMuseumProfile()
			local value5 = idWithValue(5) :: string
			profile.treasureInventory = { { itemId = value5, count = 1 } }
			state.profileState.profile = profile

			-- Far from every kiosk podium (the kiosk sits around (-34..-9, 544)).
			player._root.Position = Vector3.new(0, 2, 0)
			expect(service.donate(player, value5)).to.equal(false)
			expect(pushedEvent(state, "PurchaseRejected").data.reason).to.equal("range")
			expect(profile.doubloons).to.equal(100)
		end)

		it("rejects a not-held or empty stack with 'invalid'", function()
			local state = makeState()
			local service = loadMuseumService(state)
			local player = makePlayer(53, state.players)
			standOnPodium(player)
			local profile = makeMuseumProfile()
			local value5 = idWithValue(5) :: string
			local value15 = idWithValue(15) :: string
			profile.treasureInventory = { { itemId = value15, count = 1 } }
			state.profileState.profile = profile

			expect(service.donate(player, value5)).to.equal(false) -- not held
			expect(pushedEvent(state, "PurchaseRejected").data.reason).to.equal("invalid")

			profile.treasureInventory[1].count = 0
			expect(service.donate(player, value15)).to.equal(false) -- count < 1
			_ = value5
		end)
	end)

	describe("MuseumService donation commit + upgrade tracks", function()
		local function standOnPodium(player: any)
			player._root.Position = Vector3.new(-34, 4.5, 544)
		end

		it(
			"commits a first-time unique: inventory decrement, bonus payout, sync→delta order, museumBonus source",
			function()
				local state = makeState()
				local service = loadMuseumService(state)
				local player = makePlayer(54, state.players)
				standOnPodium(player)
				local profile = makeMuseumProfile()
				local value5 = idWithValue(5) :: string
				profile.treasureInventory = { { itemId = value5, count = 2 } }
				state.profileState.profile = profile

				expect(service.donate(player, value5)).to.equal(true)

				expect(profile.treasureInventory[1].count).to.equal(1)
				expect((profile :: any).collection[value5]).to.equal(true)
				expect(profile.doubloons).to.equal(105)
				expect(#state.order).to.equal(2)
				expect(state.order[1].kind).to.equal("sync")
				expect(state.order[2].kind).to.equal("delta")
				expect(state.order[2].args[1]).to.equal(105)
				expect(state.order[2].args[2]).to.equal(ProfileData.DOUBLOON_SOURCES.museumBonus.id)
				expect(pushedEvent(state, "MuseumDonated") ~= nil).to.equal(true)
			end
		)

		it("removes a spent stack from the inventory", function()
			local state = makeState()
			local service = loadMuseumService(state)
			local player = makePlayer(55, state.players)
			standOnPodium(player)
			local profile = makeMuseumProfile()
			local value5 = idWithValue(5) :: string
			profile.treasureInventory = { { itemId = value5, count = 1 } }
			state.profileState.profile = profile

			expect(service.donate(player, value5)).to.equal(true)
			expect(#profile.treasureInventory).to.equal(0)
		end)

		it("enforces the §8.2 capacity ladder (kiosk 6) and unlocks at the next wing tier", function()
			local state = makeState()
			local service = loadMuseumService(state)
			local player = makePlayer(56, state.players)
			standOnPodium(player)
			local profile = makeMuseumProfile()
			local heldUniques = firstUniqueIds(TOTAL_UNIQUE_COUNT)
			profile.collection = {}
			for index = 1, 6 do
				profile.collection[heldUniques[index]] = true
			end
			profile.treasureInventory = { { itemId = heldUniques[7], count = 1 } }
			state.profileState.profile = profile

			-- Kiosk tier 0: the 6 unique slots are full.
			expect(service.donate(player, heldUniques[7])).to.equal(false)
			expect(pushedEvent(state, "PurchaseRejected").data.reason).to.equal("capacity")

			-- Wing upgrade track: tier 1 (16 slots) accepts the same donation.
			profile.upgrades.museumWing = 1
			expect(service.donate(player, heldUniques[7])).to.equal(true)
			expect(profile.doubloons).to.equal(100 + ProfileData.TREASURE_CATALOG[heldUniques[7]].doubloonValue)
		end)

		it("routes duplicates to spare podiums only (0 at kiosk, 2 at wing 1) with no payout and no delta", function()
			local state = makeState()
			local service = loadMuseumService(state)
			local player = makePlayer(57, state.players)
			standOnPodium(player)
			local profile = makeMuseumProfile()
			local value5 = idWithValue(5) :: string
			profile.treasureInventory = { { itemId = value5, count = 5 } }
			state.profileState.profile = profile

			expect(service.donate(player, value5)).to.equal(true) -- first-time unique
			expect(service.donate(player, value5)).to.equal(false) -- kiosk spare = 0
			expect(pushedEvent(state, "PurchaseRejected").data.reason).to.equal("duplicate")

			profile.upgrades.museumWing = 1 -- spare capacity 2
			expect(service.donate(player, value5)).to.equal(true)
			expect(service.donate(player, value5)).to.equal(true)
			expect(service.donate(player, value5)).to.equal(false) -- spare exhausted

			-- Duplicates pay nothing: the only doubloon movement was the first bonus.
			expect(profile.doubloons).to.equal(105)
			local deltaCount = 0
			for _, entry in state.order do
				if entry.kind == "delta" then
					deltaCount += 1
				end
			end
			expect(deltaCount).to.equal(1)
		end)

		it("clears session-scoped duplicate displays on leave (PlayerRemoving)", function()
			local state = makeState()
			local service = loadMuseumService(state)
			local player = makePlayer(58, state.players)
			standOnPodium(player)
			local profile = makeMuseumProfile()
			local value5 = idWithValue(5) :: string
			profile.treasureInventory = { { itemId = value5, count = 4 } }
			state.profileState.profile = profile

			expect(service.donate(player, value5)).to.equal(true)
			profile.upgrades.museumWing = 1
			expect(service.donate(player, value5)).to.equal(true)
			expect(service.donate(player, value5)).to.equal(true)
			expect(service.donate(player, value5)).to.equal(false)

			state.players.PlayerRemoving:Fire(player)
			expect(service.donate(player, value5)).to.equal(true) -- session reset
		end)

		it("derives the collection board total from owned uniques only, and slots the centerpiece at wing 2", function()
			local state = makeState()
			local service = loadMuseumService(state)
			local profile = makeMuseumProfile()
			profile.collection = {
				[idWithValue(5) :: string] = true,
				[idWithValue(15) :: string] = true,
				[firstQuestKeyId() :: string] = true,
			}
			expect(service.ownedUniqueCount(profile)).to.equal(2)

			profile.upgrades.museumWing = 1
			expect(service.displaySlotFor(profile, "emberCrown")).to.equal("standard")
			profile.upgrades.museumWing = 2
			expect(service.displaySlotFor(profile, "emberCrown")).to.equal("centerpiece")
			expect(service.displaySlotFor(profile, "krakenRelic")).to.equal("standard")
		end)

		it(
			"fires the legendary banner once — first legendary only — through the text filter, falling back on filter errors",
			function()
				local state = makeState()
				local service = loadMuseumService(state)
				local player = makePlayer(59, state.players)
				standOnPodium(player)
				local profile = makeMuseumProfile()
				profile.treasureInventory = {
					{ itemId = "krakenRelic", count = 1 },
					{ itemId = "emberCrown", count = 1 },
				}
				state.profileState.profile = profile

				expect(service.donate(player, "krakenRelic")).to.equal(true)
				local banners = 0
				local bannerText: string? = nil
				for _, entry in state.fired do
					if entry.remote == "KrakenBanner" and entry.allClients then
						banners += 1
						bannerText = entry.args[1]
					end
				end
				expect(banners).to.equal(1)
				local relicName = ProfileData.TREASURE_CATALOG.krakenRelic.displayName
				expect(string.find(bannerText :: string, player.DisplayName, 1, true) ~= nil).to.equal(true)
				expect(string.find(bannerText :: string, relicName, 1, true) ~= nil).to.equal(true)

				-- The second legendary is NOT the first → no banner.
				expect(service.donate(player, "emberCrown")).to.equal(true)
				banners = 0
				for _, entry in state.fired do
					if entry.remote == "KrakenBanner" and entry.allClients then
						banners += 1
					end
				end
				expect(banners).to.equal(1)

				-- Filter error on a fresh donor: the nameless fallback, never unfiltered text.
				state.textFilter.error = true
				local profile2 = makeMuseumProfile()
				profile2.treasureInventory = { { itemId = "krakenRelic", count = 1 } }
				local player2 = makePlayer(60, state.players)
				standOnPodium(player2)
				state.profileState.profile = profile2
				expect(service.donate(player2, "krakenRelic")).to.equal(true)
				local lastBanner: string? = nil
				for _, entry in state.fired do
					if entry.remote == "KrakenBanner" and entry.allClients then
						lastBanner = entry.args[1]
					end
				end
				expect(lastBanner).to.equal("A legendary collection enshrined it!")
			end
		)
	end)
end
