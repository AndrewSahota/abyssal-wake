--!strict
-- DevToolsTdd.spec.luau — C-36 TDD sweep for the "dev commands & admin" unit:
--   src/server/DevCommandService/** (developer gate disjuncts, command
--                                    parsing/validation pure parts)
--   src/shared/AdminUsers/**        (the pinned-UserId scan the gate consumes)
--   src/shared/Branding/**          (constant integrity, frozen shape — no
--                                    coverage existed at all before this spec)
--
-- DevCommandService is a full server service (game:GetService, remotes,
-- TextChatService, sibling service requires), which Lune cannot resolve, so it
-- is compiled here with loadstring into an environment stubbing exactly its
-- collaborators (run.luau's QuestService loader posture, SocialTdd.spec's
-- harness pattern). The production modules are never modified; AdminUsers and
-- Branding are pure and required directly.
--
-- Determinism: the harness's WaitForChild returns immediately (no timeout
-- waits), there is no wall-clock use, no task scheduling is exercised, and
-- table.freeze is never called here (Lune 0.11 throws on re-freeze; frozenness
-- is asserted via failing write pcalls only).

local fs = require("@lune/fs")
local roblox = require("@lune/roblox")

local AdminUsers = require("../shared/AdminUsers")
local Branding = require("../shared/Branding")

local BASE_ENV = getfenv()

--------------------------------------------------------------------------------
-- Harness — compiles src/server/DevCommandService/init.luau with stubs
--------------------------------------------------------------------------------

local function makeSignal(): any
	local listeners: { any } = {}
	local signal: any = {}
	function signal:Connect(fn: any): any
		table.insert(listeners, fn)
		return {
			Disconnect = function() end,
		}
	end
	function signal:Fire(...)
		for _, fn in listeners do
			fn(...)
		end
	end
	return signal
end

local function makeFakeInstance(): any
	local inst: any = {
		Name = "",
		FindFirstChild = function(_self: any, _name: string): any
			return nil
		end,
	}
	inst.Triggered = makeSignal()
	return inst
end

local function createHarness(): any
	local records = {
		setBoatSpeedCalls = {} :: { any },
		teleportBoatCalls = {} :: { any },
		startEventCalls = {} :: { any },
		spawnSkiffForCalls = {} :: { any },
		remoteFires = {} :: { any },
		feedback = {} :: { string },
	}
	local flags = { isStudio = false }

	-- NOTE: DevCommandService calls these collaborators with dot syntax
	-- (BoatService.setBoatSpeed(userId, speed)), so the fakes take no self.
	local boatService: any
	boatService = {
		boatForPlayer = { name = "boat" } :: any,
		getBoatForPlayer = function(_player: any): any
			return boatService.boatForPlayer
		end,
		setBoatSpeed = function(userId: any, speed: any)
			table.insert(records.setBoatSpeedCalls, { userId = userId, speed = speed })
		end,
		teleportBoat = function(userId: any, cf: any)
			table.insert(records.teleportBoatCalls, { userId = userId, cf = cf })
		end,
	}
	local krakenService: any = {
		startEvent = function(boat: any, userId: any): boolean
			table.insert(records.startEventCalls, { boat = boat, userId = userId })
			return true
		end,
	}
	local combatService: any = {
		spawnSkiffFor = function(boat: any, userId: any, hostile: any): boolean
			table.insert(records.spawnSkiffForCalls, { boat = boat, userId = userId, hostile = hostile })
			return true
		end,
	}

	local adminUsersSentinel = {}
	local boatSentinel, krakenSentinel, combatSentinel = {}, {}, {}
	local scriptParent = {
		WaitForChild = function(_self: any, name: string): any
			if name == "BoatService" then
				return boatSentinel
			elseif name == "KrakenService" then
				return krakenSentinel
			elseif name == "CombatService" then
				return combatSentinel
			end
			error("DevCommandService harness: unexpected script.Parent child " .. tostring(name))
		end,
	}

	local devCommandRemote: any = {
		OnServerEvent = makeSignal(),
		FireClient = function(_self: any, _player: any, message: any)
			table.insert(records.remoteFires, message)
		end,
	}
	local remotesNode = {
		WaitForChild = function(_self: any, name: string, _timeout: number?): any
			if name == "DevCommand" then
				return devCommandRemote
			end
			error("DevCommandService harness: unexpected Remotes child " .. tostring(name))
		end,
	}
	local sharedNode = {
		WaitForChild = function(_self: any, name: string): any
			if name == "AdminUsers" then
				return adminUsersSentinel
			end
			error("DevCommandService harness: unexpected Shared child " .. tostring(name))
		end,
	}
	local replicatedStorage = {
		WaitForChild = function(_self: any, name: string, _timeout: number?): any
			if name == "Remotes" then
				return remotesNode
			elseif name == "Shared" then
				return sharedNode
			end
			error("DevCommandService harness: unexpected ReplicatedStorage child " .. tostring(name))
		end,
	}

	local runService = {
		IsStudio = function(_self: any): boolean
			return flags.isStudio
		end,
	}
	local players = {
		PlayerAdded = makeSignal(),
		GetPlayers = function(_self: any)
			return {}
		end,
	}
	local textChatService = {
		FindFirstChild = function(_self: any, _name: string): any
			return nil
		end,
	}

	local gameMock: any = {
		CreatorId = 1,
		GetService = function(_self: any, serviceName: string): any
			if serviceName == "Players" then
				return players
			elseif serviceName == "ReplicatedStorage" then
				return replicatedStorage
			elseif serviceName == "RunService" then
				return runService
			elseif serviceName == "TextChatService" then
				return textChatService
			end
			error("DevCommandService harness: unexpected service " .. tostring(serviceName))
		end,
	}

	local env = {
		game = gameMock,
		script = { Parent = scriptParent },
		CFrame = roblox.CFrame,
		Vector3 = roblox.Vector3,
		Instance = {
			new = function(_className: string): any
				return makeFakeInstance()
			end,
		},
		print = function(...)
			local parts: { string } = {}
			for i = 1, select("#", ...) do
				table.insert(parts, tostring((select(i, ...))))
			end
			table.insert(records.feedback, table.concat(parts, " "))
		end,
		require = function(target: any): any
			if target == adminUsersSentinel then
				return AdminUsers
			elseif target == boatSentinel then
				return boatService
			elseif target == krakenSentinel then
				return krakenService
			elseif target == combatSentinel then
				return combatService
			end
			error("DevCommandService harness: unexpected require target " .. tostring(target))
		end,
	}
	setmetatable(env, { __index = BASE_ENV })

	local path = "src/server/DevCommandService/init.luau"
	local source = fs.readFile(path)
	local chunk = assert(loadstring(source, "=" .. path))
	setfenv(chunk, env)
	local service = chunk() :: any

	-- The module prints an "online" banner at load; drop it so tests only see
	-- command feedback.
	records.feedback = {}

	return {
		service = service,
		records = records,
		flags = flags,
		gameMock = gameMock,
		boatService = boatService,
		players = players,
		devCommandRemote = devCommandRemote,
	}
end

local harness = createHarness()

local function resetHarness()
	harness.flags.isStudio = false
	harness.gameMock.CreatorId = 1
	harness.boatService.boatForPlayer = { name = "boat" }
	harness.records.setBoatSpeedCalls = {}
	harness.records.teleportBoatCalls = {}
	harness.records.startEventCalls = {}
	harness.records.spawnSkiffForCalls = {}
	harness.records.remoteFires = {}
	harness.records.feedback = {}
end

local function feedbackContains(needle: string): boolean
	for _, message in harness.records.feedback do
		if string.find(message, needle, 1, true) ~= nil then
			return true
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- Branding — constant integrity + frozen shape (previously untested)
--------------------------------------------------------------------------------

return function()
	describe("Branding", function()
		it("exposes the pinned working-title displayName", function()
			expect(Branding.CONFIG.displayName).to.equal("Kraken Seas (working title)")
		end)

		it("displayName is a clean non-empty string with no stray whitespace", function()
			local name = Branding.CONFIG.displayName
			expect(type(name)).to.equal("string")
			expect(#name > 0).to.equal(true)
			expect(name).to.equal(string.match(name, "^%s*(.-)%s*$") :: string)
		end)

		it("is frozen — writes to CONFIG or the module error", function()
			expect(pcall(function()
				Branding.CONFIG.displayName = "Renamed"
			end)).to.equal(false)
			expect(pcall(function()
				(Branding.CONFIG :: any).newField = true
			end)).to.equal(false)
			expect(pcall(function()
				(Branding :: any).newField = true
			end)).to.equal(false)
		end)
	end)

	--------------------------------------------------------------------------------
	-- Developer gate — the AdminUsers pin + per-site disjuncts (audit issue #11)
	--------------------------------------------------------------------------------

	describe("DevCommandService developer gate", function()
		beforeEach(resetHarness)

		it("accepts the pinned admin UserId even outside Studio and off-owner", function()
			harness.flags.isStudio = false
			harness.gameMock.CreatorId = 1
			local admin = { UserId = AdminUsers.ADMIN_USER_IDS[1], Character = nil }
			expect(harness.service.execute(admin, "help")).to.equal(true)
			expect(#harness.records.feedback > 0).to.equal(true)
		end)

		it("accepts the game owner via the CreatorId disjunct", function()
			harness.flags.isStudio = false
			harness.gameMock.CreatorId = 7
			local owner = { UserId = 7, Character = nil }
			expect(harness.service.execute(owner, "help")).to.equal(true)
			expect(#harness.records.feedback > 0).to.equal(true)
		end)

		it("accepts any user via the IsStudio disjunct", function()
			harness.flags.isStudio = true
			harness.gameMock.CreatorId = 7
			local tester = { UserId = 42, Character = nil }
			expect(harness.service.execute(tester, "help")).to.equal(true)
			expect(#harness.records.feedback > 0).to.equal(true)
		end)

		it("silently rejects non-developers — no feedback, no remote fire", function()
			harness.flags.isStudio = false
			harness.gameMock.CreatorId = 7
			local outsider = { UserId = 42, Character = nil }
			expect(harness.service.execute(outsider, "kraken")).to.equal(false)
			expect(harness.service.execute(outsider, "speed", "120")).to.equal(false)
			expect(#harness.records.feedback).to.equal(0)
			expect(#harness.records.remoteFires).to.equal(0)
			expect(#harness.records.startEventCalls).to.equal(0)
			expect(#harness.records.setBoatSpeedCalls).to.equal(0)
		end)
	end)

	--------------------------------------------------------------------------------
	-- Command parsing & validation (pure parts of execute)
	--------------------------------------------------------------------------------

	describe("DevCommandService command parsing", function()
		beforeEach(resetHarness)

		-- UserId 1 = the default gameMock.CreatorId in resetHarness, so `dev`
		-- passes the CreatorId disjunct of the developer gate.
		local dev = { UserId = 1, Character = nil }

		it("routes a chat message through PlayerAdded/Chatted (unified entry)", function()
			local chatter: any = {
				UserId = 1,
				Character = nil,
				Chatted = makeSignal(),
			}
			harness.players.PlayerAdded:Fire(chatter)
			chatter.Chatted:Fire("/speed 90")
			expect(#harness.records.setBoatSpeedCalls).to.equal(1)
			expect(harness.records.setBoatSpeedCalls[1].userId).to.equal(1)
			expect(harness.records.setBoatSpeedCalls[1].speed).to.equal(90)
		end)

		it("ignores non-string commands on the remote entry path", function()
			harness.devCommandRemote.OnServerEvent:Fire(dev, 123, nil)
			expect(#harness.records.feedback).to.equal(0)
			expect(#harness.records.setBoatSpeedCalls).to.equal(0)
		end)

		it("trims whitespace, lowercases, and strips / ! - prefixes", function()
			expect(harness.service.execute(dev, "  /SPEED  ", "75")).to.equal(true)
			expect(#harness.records.setBoatSpeedCalls).to.equal(1)
			expect(harness.records.setBoatSpeedCalls[1].speed).to.equal(75)

			expect(harness.service.execute(dev, "!kraken")).to.equal(true)
			expect(#harness.records.startEventCalls).to.equal(1)

			expect(harness.service.execute(dev, "-TP", "HARBOR")).to.equal(true)
			expect(#harness.records.teleportBoatCalls).to.equal(1)
		end)

		it("validates speed: rejects non-numeric, zero and negative with usage feedback", function()
			for _, bad in { "abc", "0", "-5", "" } do
				resetHarness()
				expect(harness.service.execute(dev, "speed", bad)).to.equal(true)
				expect(#harness.records.setBoatSpeedCalls).to.equal(0)
				expect(feedbackContains("Usage: /speed")).to.equal(true)
			end
		end)

		it("BUG: rejects non-finite speeds (NaN and inf) instead of corrupting the boat", function()
			for _, bad in { "nan", "inf", "-inf" } do
				resetHarness()
				expect(harness.service.execute(dev, "speed", bad)).to.equal(true)
				expect(#harness.records.setBoatSpeedCalls).to.equal(0)
				expect(feedbackContains("Usage: /speed")).to.equal(true)
			end
		end)

		it('BUG: parses commands with doubled internal whitespace ("/speed  120")', function()
			expect(harness.service.execute(dev, "/speed  120")).to.equal(true)
			expect(#harness.records.setBoatSpeedCalls).to.equal(1)
			expect(harness.records.setBoatSpeedCalls[1].speed).to.equal(120)
		end)

		it("teleports boat and reports named destinations, aliases included", function()
			expect(harness.service.execute(dev, "tp", "cherry")).to.equal(true)
			expect(#harness.records.teleportBoatCalls).to.equal(1)
			expect(feedbackContains("Teleported to Cherry Lagoon Approach")).to.equal(true)

			resetHarness()
			expect(harness.service.execute(dev, "teleport", "harbor")).to.equal(true)
			expect(#harness.records.teleportBoatCalls).to.equal(1)
			expect(feedbackContains("Teleported to Harbor Pier")).to.equal(true)
		end)

		it("rejects unknown tp destinations with the destination list", function()
			expect(harness.service.execute(dev, "tp", "atlantis")).to.equal(true)
			expect(#harness.records.teleportBoatCalls).to.equal(0)
			expect(feedbackContains("Usage: /tp")).to.equal(true)
		end)

		it("teleports the player alone when no boat is spawned", function()
			harness.boatService.boatForPlayer = nil
			expect(harness.service.execute(dev, "tp", "kraken")).to.equal(true)
			expect(#harness.records.teleportBoatCalls).to.equal(0)
			expect(feedbackContains("Teleported to Deep Kraken Band")).to.equal(true)
		end)

		it("demands a boat before kraken/pirate events", function()
			harness.boatService.boatForPlayer = nil
			expect(harness.service.execute(dev, "kraken")).to.equal(true)
			expect(#harness.records.startEventCalls).to.equal(0)
			expect(feedbackContains("Spawn or board your boat first")).to.equal(true)

			expect(harness.service.execute(dev, "skiff")).to.equal(true)
			expect(#harness.records.spawnSkiffForCalls).to.equal(0)
			expect(feedbackContains("Spawn or board your boat first")).to.equal(true)
		end)

		it("starts the kraken event on the caller's boat", function()
			expect(harness.service.execute(dev, "kraken")).to.equal(true)
			expect(#harness.records.startEventCalls).to.equal(1)
			expect(harness.records.startEventCalls[1].userId).to.equal(1)
		end)

		it("spawns a hostile (non-dev) skiff for pirate/skiff aliases", function()
			expect(harness.service.execute(dev, "pirate")).to.equal(true)
			expect(#harness.records.spawnSkiffForCalls).to.equal(1)
			expect(harness.records.spawnSkiffForCalls[1].hostile).to.equal(false)
		end)

		it("returns false for unknown commands — same silent signal as rejection", function()
			expect(harness.service.execute(dev, "foo")).to.equal(false)
			expect(#harness.records.feedback).to.equal(0)
		end)

		it("accepts an empty/nil command without error", function()
			expect(harness.service.execute(dev, "")).to.equal(false)
			expect(harness.service.execute(dev, "   ")).to.equal(false)
		end)
	end)
end
