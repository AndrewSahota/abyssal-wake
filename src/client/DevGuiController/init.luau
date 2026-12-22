--!strict
-- DevGuiController — On-screen Developer & Playtest Panel for Kraken Seas.
-- Provides a clean, 1-click GUI for summoning the Kraken, spawning pirate skiffs,
-- adjusting boat speed, and teleporting to key world zones.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local AdminUsers = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("AdminUsers"))

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

local remotesFolder = ReplicatedStorage:WaitForChild("Remotes", 5) :: Folder?
local devCommandRemote: RemoteEvent? = if remotesFolder ~= nil
	then remotesFolder:WaitForChild("DevCommand", 5) :: RemoteEvent?
	else nil

local DevGuiController = {}

local screenGui: ScreenGui? = nil
local mainPanel: Frame? = nil
local statusLabel: TextLabel? = nil

local function fireDev(command: string, arg: any?)
	if devCommandRemote ~= nil then
		devCommandRemote:FireServer(command, arg)
	end
	if statusLabel ~= nil then
		statusLabel.Text = "Sent: " .. command .. (if arg ~= nil then " " .. tostring(arg) else "")
	end
end

local function makeButton(
	parent: Instance,
	text: string,
	size: UDim2,
	pos: UDim2,
	bgColor: Color3,
	onClick: () -> ()
): TextButton
	local btn = Instance.new("TextButton")
	btn.Size = size
	btn.Position = pos
	btn.BackgroundColor3 = bgColor
	btn.Text = text
	btn.TextColor3 = Color3.fromRGB(255, 255, 255)
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 13
	btn.AutoButtonColor = true

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = btn

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(255, 255, 255)
	stroke.Transparency = 0.8
	stroke.Parent = btn

	btn.Activated:Connect(onClick)
	btn.Parent = parent
	return btn
end

function DevGuiController.toggle()
	if mainPanel ~= nil then
		mainPanel.Visible = not mainPanel.Visible
	end
end

function DevGuiController.init()
	if screenGui ~= nil then
		return
	end

	-- Admin account pin (issue #17): UserId, not the renameable name — the
	-- shared pin lives in Shared/AdminUsers (single source, 5 call sites).
	if
		not AdminUsers.isAdminUserId(Players.LocalPlayer.UserId)
		and Players.LocalPlayer.UserId ~= game.CreatorId
		and not RunService:IsStudio()
	then
		return
	end

	screenGui = Instance.new("ScreenGui")
	screenGui.Name = "DevMenuGui"
	screenGui.ResetOnSpawn = false
	screenGui.DisplayOrder = 100 -- Top layer

	-- 1. Floating Toggle Button (top-left below currency pill, clear of DailyQuestChip at top-right y=56..104)
	local toggleBtn = Instance.new("TextButton")
	toggleBtn.Name = "DevToggleButton"
	toggleBtn.Size = UDim2.fromOffset(115, 32)
	toggleBtn.Position = UDim2.new(0, 12, 0, 108)
	toggleBtn.BackgroundColor3 = Color3.fromRGB(20, 30, 45)
	toggleBtn.BackgroundTransparency = 0.2
	toggleBtn.Text = "🛠️ DEV MENU"
	toggleBtn.TextColor3 = Color3.fromRGB(0, 240, 255)
	toggleBtn.Font = Enum.Font.GothamBold
	toggleBtn.TextSize = 13

	local tCorner = Instance.new("UICorner")
	tCorner.CornerRadius = UDim.new(0, 6)
	tCorner.Parent = toggleBtn

	local tStroke = Instance.new("UIStroke")
	tStroke.Color = Color3.fromRGB(0, 200, 255)
	tStroke.Transparency = 0.4
	tStroke.Thickness = 1.5
	tStroke.Parent = toggleBtn

	toggleBtn.Activated:Connect(function()
		DevGuiController.toggle()
	end)
	toggleBtn.Parent = screenGui

	-- 2. Main Window Panel
	local panel = Instance.new("Frame")
	panel.Name = "DevPanel"
	panel.Size = UDim2.fromOffset(330, 480)
	panel.Position = UDim2.new(0, 12, 0, 148)
	panel.BackgroundColor3 = Color3.fromRGB(15, 22, 33)
	panel.BackgroundTransparency = 0.05
	panel.Visible = false
	mainPanel = panel

	local pCorner = Instance.new("UICorner")
	pCorner.CornerRadius = UDim.new(0, 10)
	pCorner.Parent = panel

	local pStroke = Instance.new("UIStroke")
	pStroke.Color = Color3.fromRGB(0, 180, 230)
	pStroke.Thickness = 1.5
	pStroke.Parent = panel

	-- Header Title
	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -40, 0, 35)
	title.Position = UDim2.fromOffset(12, 5)
	title.BackgroundTransparency = 1
	title.Text = "🛠️ Playtest Controls"
	title.TextColor3 = Color3.fromRGB(240, 245, 255)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 16
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = panel

	-- Close [X] Button
	local closeBtn = Instance.new("TextButton")
	closeBtn.Size = UDim2.fromOffset(28, 28)
	closeBtn.Position = UDim2.new(1, -34, 0, 8)
	closeBtn.BackgroundColor3 = Color3.fromRGB(60, 25, 25)
	closeBtn.Text = "✕"
	closeBtn.TextColor3 = Color3.fromRGB(255, 120, 120)
	closeBtn.Font = Enum.Font.GothamBold
	closeBtn.TextSize = 14
	local cCorner = Instance.new("UICorner")
	cCorner.CornerRadius = UDim.new(0, 6)
	cCorner.Parent = closeBtn
	closeBtn.Activated:Connect(function()
		panel.Visible = false
	end)
	closeBtn.Parent = panel

	-- Section A: Boat Speed
	local speedSection = Instance.new("TextLabel")
	speedSection.Size = UDim2.new(1, -24, 0, 20)
	speedSection.Position = UDim2.fromOffset(12, 45)
	speedSection.BackgroundTransparency = 1
	speedSection.Text = "⚡ BOAT SPEED (STUDS/S)"
	speedSection.TextColor3 = Color3.fromRGB(0, 200, 255)
	speedSection.Font = Enum.Font.GothamBold
	speedSection.TextSize = 11
	speedSection.TextXAlignment = Enum.TextXAlignment.Left
	speedSection.Parent = panel

	makeButton(
		panel,
		"25 (Slow)",
		UDim2.fromOffset(70, 28),
		UDim2.fromOffset(12, 70),
		Color3.fromRGB(35, 45, 60),
		function()
			fireDev("speed", 25)
		end
	)
	makeButton(
		panel,
		"75 (Base)",
		UDim2.fromOffset(70, 28),
		UDim2.fromOffset(88, 70),
		Color3.fromRGB(25, 75, 100),
		function()
			fireDev("speed", 75)
		end
	)
	makeButton(
		panel,
		"120 (Fast)",
		UDim2.fromOffset(72, 28),
		UDim2.fromOffset(164, 70),
		Color3.fromRGB(30, 90, 70),
		function()
			fireDev("speed", 120)
		end
	)
	makeButton(
		panel,
		"200 (Warp)",
		UDim2.fromOffset(76, 28),
		UDim2.fromOffset(242, 70),
		Color3.fromRGB(90, 40, 100),
		function()
			fireDev("speed", 200)
		end
	)

	-- Section B: Encounters
	local encounterSection = Instance.new("TextLabel")
	encounterSection.Size = UDim2.new(1, -24, 0, 20)
	encounterSection.Position = UDim2.fromOffset(12, 110)
	encounterSection.BackgroundTransparency = 1
	encounterSection.Text = "⚔️ SPAWN ENCOUNTERS"
	encounterSection.TextColor3 = Color3.fromRGB(255, 180, 60)
	encounterSection.Font = Enum.Font.GothamBold
	encounterSection.TextSize = 11
	encounterSection.TextXAlignment = Enum.TextXAlignment.Left
	encounterSection.Parent = panel

	makeButton(
		panel,
		"🐙 Summon Kraken",
		UDim2.fromOffset(148, 36),
		UDim2.fromOffset(12, 134),
		Color3.fromRGB(70, 20, 35),
		function()
			fireDev("kraken", nil)
		end
	)
	makeButton(
		panel,
		"🏴‍☠️ Spawn Pirate Skiff",
		UDim2.fromOffset(150, 36),
		UDim2.fromOffset(168, 134),
		Color3.fromRGB(30, 45, 80),
		function()
			fireDev("pirate", nil)
		end
	)

	-- Section C: Teleport Zones
	local tpSection = Instance.new("TextLabel")
	tpSection.Size = UDim2.new(1, -24, 0, 20)
	tpSection.Position = UDim2.fromOffset(12, 182)
	tpSection.BackgroundTransparency = 1
	tpSection.Text = "📍 TELEPORT BOAT & PLAYER"
	tpSection.TextColor3 = Color3.fromRGB(140, 230, 100)
	tpSection.Font = Enum.Font.GothamBold
	tpSection.TextSize = 11
	tpSection.TextXAlignment = Enum.TextXAlignment.Left
	tpSection.Parent = panel

	makeButton(
		panel,
		"🌊 Deep Kraken",
		UDim2.fromOffset(96, 26),
		UDim2.fromOffset(12, 204),
		Color3.fromRGB(25, 40, 55),
		function()
			fireDev("tp", "kraken")
		end
	)
	makeButton(
		panel,
		"⚓ Harbor Pier",
		UDim2.fromOffset(96, 26),
		UDim2.fromOffset(114, 204),
		Color3.fromRGB(25, 40, 55),
		function()
			fireDev("tp", "harbor")
		end
	)
	makeButton(
		panel,
		"🌸 Cherry",
		UDim2.fromOffset(96, 26),
		UDim2.fromOffset(216, 204),
		Color3.fromRGB(45, 30, 45),
		function()
			fireDev("tp", "cherry")
		end
	)
	makeButton(
		panel,
		"🐚 Whispering",
		UDim2.fromOffset(96, 26),
		UDim2.fromOffset(12, 234),
		Color3.fromRGB(25, 45, 55),
		function()
			fireDev("tp", "whispering")
		end
	)
	makeButton(
		panel,
		"📦 Smuggler",
		UDim2.fromOffset(96, 26),
		UDim2.fromOffset(114, 234),
		Color3.fromRGB(40, 35, 25),
		function()
			fireDev("tp", "smuggler")
		end
	)
	makeButton(
		panel,
		"☀️ Desert",
		UDim2.fromOffset(96, 26),
		UDim2.fromOffset(216, 234),
		Color3.fromRGB(55, 45, 25),
		function()
			fireDev("tp", "desert")
		end
	)
	makeButton(
		panel,
		"🌿 Jungle",
		UDim2.fromOffset(96, 26),
		UDim2.fromOffset(12, 264),
		Color3.fromRGB(25, 50, 30),
		function()
			fireDev("tp", "jungle")
		end
	)
	makeButton(
		panel,
		"🏴‍☠️ Pirate Den",
		UDim2.fromOffset(96, 26),
		UDim2.fromOffset(114, 264),
		Color3.fromRGB(45, 25, 25),
		function()
			fireDev("tp", "pirate")
		end
	)
	makeButton(
		panel,
		"🔥 Burnt Isle",
		UDim2.fromOffset(96, 26),
		UDim2.fromOffset(216, 264),
		Color3.fromRGB(55, 30, 25),
		function()
			fireDev("tp", "burnt")
		end
	)

	-- Section D: Status feedback
	local status = Instance.new("TextLabel")
	status.Name = "StatusLabel"
	status.Size = UDim2.new(1, -24, 0, 30)
	status.Position = UDim2.new(0, 12, 1, -42)
	status.BackgroundColor3 = Color3.fromRGB(10, 15, 22)
	status.Text = "Ready (Press F2 or click button to toggle)"
	status.TextColor3 = Color3.fromRGB(180, 220, 255)
	status.Font = Enum.Font.Gotham
	status.TextSize = 12
	status.TextWrapped = true
	local sCorner = Instance.new("UICorner")
	sCorner.CornerRadius = UDim.new(0, 4)
	sCorner.Parent = status
	status.Parent = panel
	statusLabel = status

	panel.Parent = screenGui
	screenGui.Parent = playerGui

	-- Listen for server feedback on DevCommand Remote
	if devCommandRemote ~= nil then
		devCommandRemote.OnClientEvent:Connect(function(msg: string)
			if statusLabel ~= nil and typeof(msg) == "string" then
				statusLabel.Text = msg
			end
		end)
	end

	-- Keyboard toggle (F2)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed then
			return
		end
		if input.KeyCode == Enum.KeyCode.F2 then
			DevGuiController.toggle()
		end
	end)

	print("[DevGuiController] initialized: on-screen toggle button + F2 shortcut bound")
end

return DevGuiController
