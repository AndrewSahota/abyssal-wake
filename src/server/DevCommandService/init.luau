--!strict
-- DevCommandService — Developer & Playtest Controls for Kraken Seas.
-- Handles both the DevCommand RemoteEvent (from the on-screen Dev Menu)
-- and player chat messages (/kraken, /pirate, /skiff, /speed, /tp, /help).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")

local BoatService = require(script.Parent:WaitForChild("BoatService")) :: any
local KrakenService = require(script.Parent:WaitForChild("KrakenService")) :: any
local CombatService = require(script.Parent:WaitForChild("CombatService")) :: any
local AdminUsers = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("AdminUsers"))

local remotesFolder = ReplicatedStorage:WaitForChild("Remotes", 5) :: Folder?
local devCommandRemote: RemoteEvent? = if remotesFolder ~= nil
	then remotesFolder:WaitForChild("DevCommand", 5) :: RemoteEvent?
	else nil

local DevCommandService = {}

-- DEV AUTHORIZATION (audit issue #11): dev commands are for the game creator
-- only. For a personal game, game.CreatorId IS the owner's UserId; for a group
-- game CreatorId is the group id and this check must become a whitelist. The
-- client's DEV MENU builds only for the creator too (DevGuiController), but the
-- server gate is the real boundary — chat/TextChatCommand entry paths cannot be
-- hidden client-side.
-- Admin account (issue #17): pin the UserId, not the display name — usernames
-- are renameable. The shared pin lives in Shared/AdminUsers (single source,
-- 5 call sites).

local function isDeveloper(player: Player): boolean
	if AdminUsers.isAdminUserId(player.UserId) then
		return true
	end
	return RunService:IsStudio() or player.UserId == game.CreatorId
end

local function sendFeedback(player: Player, message: string)
	print(string.format("[DevCommand] (%s): %s", tostring(player.UserId), message))

	-- Send to client UI via RemoteEvent
	if devCommandRemote ~= nil then
		pcall(function()
			devCommandRemote:FireClient(player, message)
		end)
	end

	-- Also show in chat if TextChatService is active
	pcall(function()
		local textChannels = TextChatService:FindFirstChild("TextChannels")
		if textChannels then
			local general = textChannels:FindFirstChild("RBXGeneral") :: any
			if general and typeof(general.DisplaySystemMessage) == "function" then
				general:DisplaySystemMessage(string.format("<font color='#00FFFF'><b>[DEV]</b> %s</font>", message))
			end
		end
	end)
end

function DevCommandService.execute(player: Player, rawCommand: string, rawArg: any?): boolean
	-- Audit issue #11: single chokepoint for all three entry paths (RemoteEvent,
	-- player.Chatted, TextChatCommand). Non-developers get nothing — not even a
	-- rejection signal that would confirm the commands exist.
	if not isDeveloper(player) then
		return false
	end

	local cmd = string.lower(string.match(rawCommand or "", "^%s*(.-)%s*$") or "")
	-- Strip leading /, !, - if present
	if string.sub(cmd, 1, 1) == "/" or string.sub(cmd, 1, 1) == "!" or string.sub(cmd, 1, 1) == "-" then
		cmd = string.sub(cmd, 2)
	end

	-- If arg is embedded in command string (e.g. from chat "speed 120" or "tp kraken").
	-- Collapse runs of whitespace first so doubled spaces ("/speed  120") still
	-- split into a single empty-token-free command + arg pair.
	cmd = string.gsub(cmd, "%s+", " ")
	local tokens = string.split(cmd, " ")
	cmd = tokens[1] or ""
	local argStr = if rawArg ~= nil then tostring(rawArg) else tokens[2]

	local boat = BoatService.getBoatForPlayer(player)

	if cmd == "kraken" then
		if boat == nil then
			sendFeedback(player, "Spawn or board your boat first to summon the Kraken!")
			return true
		end
		local started = KrakenService.startEvent(boat, player.UserId)
		if started then
			sendFeedback(player, "The sea churns... Kraken summoned!")
		else
			sendFeedback(player, "A Kraken event is already active!")
		end
		return true
	elseif cmd == "pirate" or cmd == "skiff" then
		if boat == nil then
			sendFeedback(player, "Spawn or board your boat first to summon pirates!")
			return true
		end
		local spawned = CombatService.spawnSkiffFor(boat, player.UserId, false)
		if spawned then
			sendFeedback(player, "Hostile pirate skiff spotted and closing in!")
		else
			sendFeedback(player, "Could not spawn pirate skiff (server cap or cooldown active).")
		end
		return true
	elseif cmd == "speed" then
		local newSpeed = tonumber(argStr)
		-- NaN ("nan") and infinity ("inf") parse to non-finite numbers that slip
		-- both the nil and <= 0 checks and would corrupt the boat's physics
		-- state — reject them explicitly (DevToolsTdd.spec).
		if newSpeed == nil or newSpeed ~= newSpeed or newSpeed == math.huge or newSpeed <= 0 then
			sendFeedback(player, "Usage: /speed <number> (e.g. /speed 75 or /speed 120)")
			return true
		end
		BoatService.setBoatSpeed(player.UserId, newSpeed)
		sendFeedback(player, string.format("Boat speed set to %.0f studs/s!", newSpeed))
		return true
	elseif cmd == "tp" or cmd == "teleport" then
		local dest = string.lower(argStr or "")
		local targetCF: CFrame? = nil
		local destName = ""

		-- Island destinations are HARBOR-FACING SHORELINE APPROACH points, not
		-- bare centers (SPEC-ARCHIPELAGO-MODERNIZATION §1): the island center
		-- offset toward Harbor Bay (-400, 800) by half the larger footprint
		-- dimension + 80 studs margin, Y = 2.5 — arrivals land at the water/
		-- shore edge instead of inside terraced landmasses whose summits now
		-- reach Y 42-104. Harbor itself stays at the pier spawn.
		if dest == "kraken" or dest == "deep" then
			targetCF = CFrame.new(0, 0.5, -8600)
			destName = "Deep Kraken Band (Z = -8600)"
		elseif dest == "harbor" or dest == "dock" or dest == "spawn" then
			targetCF = CFrame.new(-400, 2.5, 1490)
			destName = "Harbor Pier (-400, 2.5, 1490)"
		elseif dest == "cherry" then
			targetCF = CFrame.new(1040, 2.5, -1795)
			destName = "Cherry Lagoon Approach (1040, 2.5, -1795)"
		elseif dest == "burnt" then
			targetCF = CFrame.new(3115, 2.5, -8780)
			destName = "Burnt Island Approach (3115, 2.5, -8780)"
		elseif dest == "whispering" or dest == "reef" then
			targetCF = CFrame.new(-2085, 2.5, 2200)
			destName = "Whispering Cove Approach (-2085, 2.5, 2200)"
		elseif dest == "smuggler" or dest == "cove" then
			targetCF = CFrame.new(4670, 2.5, 480)
			destName = "Smuggler's Atoll Approach (4670, 2.5, 480)"
		elseif dest == "desert" then
			targetCF = CFrame.new(5505, 2.5, -3240)
			destName = "Desert Shoals Approach (5505, 2.5, -3240)"
		elseif dest == "jungle" then
			targetCF = CFrame.new(-3220, 2.5, -2020)
			destName = "Jungle Ruins Approach (-3220, 2.5, -2020)"
		elseif dest == "pirate" or dest == "den" then
			targetCF = CFrame.new(-5835, 2.5, -4635)
			destName = "Pirate Fort Approach (-5835, 2.5, -4635)"
		else
			sendFeedback(player, "Usage: /tp [harbor|cherry|whispering|smuggler|desert|jungle|pirate|burnt|kraken]")
			return true
		end

		if targetCF ~= nil then
			if boat ~= nil then
				BoatService.teleportBoat(player.UserId, targetCF)
			end
			local character = player.Character
			if character then
				local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
				if hrp then
					hrp.CFrame = targetCF + Vector3.new(0, 3, 0)
				end
			end
			sendFeedback(player, string.format("Teleported to %s!", destName))
		end
		return true
	elseif cmd == "help" or cmd == "commands" then
		sendFeedback(
			player,
			"Commands: /kraken, /pirate, /speed <num>, /tp [harbor|cherry|whispering|smuggler|desert|jungle|pirate|burnt|kraken]"
		)
		return true
	end

	return false
end

-- 1. RemoteEvent listener (from client Dev Menu UI)
if devCommandRemote ~= nil then
	devCommandRemote.OnServerEvent:Connect(function(player: Player, command: any, arg1: any?)
		if typeof(command) == "string" then
			DevCommandService.execute(player, command, arg1)
		end
	end)
end

-- 2. Chat listener (works with /kraken, !kraken, kraken, etc.)
local function hookPlayer(player: Player)
	player.Chatted:Connect(function(message: string)
		DevCommandService.execute(player, message, nil)
	end)
end

Players.PlayerAdded:Connect(hookPlayer)
for _, player in Players:GetPlayers() do
	hookPlayer(player)
end

-- 3. TextChatService command registration (modern chat fallback)
pcall(function()
	local commandsFolder = TextChatService:FindFirstChild("TextChatCommands")
	if not commandsFolder then
		commandsFolder = Instance.new("Folder")
		commandsFolder.Name = "TextChatCommands"
		commandsFolder.Parent = TextChatService
	end

	local cmdDefs = {
		{ name = "DevKraken", alias = "/kraken" },
		{ name = "DevPirate", alias = "/pirate" },
		{ name = "DevSkiff", alias = "/skiff" },
		{ name = "DevSpeed", alias = "/speed" },
		{ name = "DevTp", alias = "/tp" },
		{ name = "DevHelp", alias = "/help" },
	}

	for _, def in cmdDefs do
		if not commandsFolder:FindFirstChild(def.name) then
			local cmd = Instance.new("TextChatCommand")
			cmd.Name = def.name
			cmd.PrimaryAlias = def.alias
			cmd.Triggered:Connect(function(textSource, rawText)
				local player = Players:GetPlayerByUserId(textSource.UserId)
				if player then
					DevCommandService.execute(player, rawText, nil)
				end
			end)
			cmd.Parent = commandsFolder
		end
	end
end)

print("[DevCommandService] online: RemoteEvent + Chat (/kraken, /pirate, /skiff, /speed, /tp, /help) ready")

return DevCommandService
