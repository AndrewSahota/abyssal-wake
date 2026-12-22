--!strict
-- NpcAmbientController — Lightweight client-side ambient animation for
-- dockside/island NPC rigs tagged "AmbientNpc" (zero server physics cost).
-- Provides subtle idle breathing, gentle torso sway, and proximity head
-- look-at-player, distance-culled beyond 80 studs.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local NpcAmbientController = {}

local TAG = "AmbientNpc"
local MAX_DISTANCE = 80 -- studs
local BREATH_AMPLITUDE = 0.08 -- studs
local BREATH_FREQ = 2.0 -- rad/s
local SWAY_DEG = 2.2
local LOOK_MAX_YAW_DEG = 38

type NpcCache = {
	head: BasePart?,
	headBase: CFrame?,
	upperTorso: BasePart?,
	torsoBase: CFrame?,
	root: BasePart?,
	phase: number,
}

local initialized = false
local connection: RBXScriptConnection? = nil
local cached: { [Model]: NpcCache } = {}
local elapsed = 0

local function ensureCache(model: Model): NpcCache?
	local existing = cached[model]
	if existing ~= nil then
		return existing
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	local head = model:FindFirstChild("Head")
	local torso = model:FindFirstChild("UpperTorso") or model:FindFirstChild("Torso")
	if root == nil or not root:IsA("BasePart") then
		return nil
	end
	local entry: NpcCache = {
		head = if head ~= nil and head:IsA("BasePart") then head else nil,
		headBase = if head ~= nil and head:IsA("BasePart") then head.CFrame else nil,
		upperTorso = if torso ~= nil and torso:IsA("BasePart") then torso else nil,
		torsoBase = if torso ~= nil and torso:IsA("BasePart") then torso.CFrame else nil,
		root = root,
		phase = (math.abs(root.Position.X * 0.17 + root.Position.Z * 0.31) % (math.pi * 2)),
	}
	cached[model] = entry
	return entry
end

local function onHeartbeat(dt: number)
	elapsed += math.min(dt, 0.05)
	local player = Players.LocalPlayer
	local char = if player ~= nil then player.Character else nil
	local playerRoot = if char ~= nil then char:FindFirstChild("HumanoidRootPart") else nil
	local playerPos: Vector3? = if playerRoot ~= nil and playerRoot:IsA("BasePart") then playerRoot.Position else nil

	for model, entry in cached do
		if model.Parent == nil or entry.root == nil or entry.root.Parent == nil then
			cached[model] = nil
		end
	end

	for _, inst in CollectionService:GetTagged(TAG) do
		if not inst:IsA("Model") then
			continue
		end
		local entry = ensureCache(inst)
		if entry == nil or entry.root == nil then
			continue
		end
		if playerPos ~= nil and (playerPos - entry.root.Position).Magnitude > MAX_DISTANCE then
			continue
		end

		local breath = math.sin(elapsed * BREATH_FREQ + entry.phase)
		local sway = math.rad(math.sin(elapsed * (BREATH_FREQ * 0.5) + entry.phase) * SWAY_DEG)

		if entry.upperTorso ~= nil and entry.torsoBase ~= nil then
			entry.upperTorso.CFrame = entry.torsoBase
				* CFrame.new(0, breath * BREATH_AMPLITUDE, 0)
				* CFrame.Angles(0, sway, 0)
		end

		if entry.head ~= nil and entry.headBase ~= nil then
			local lookYaw = 0
			if playerPos ~= nil then
				local toPlayer = entry.headBase:PointToObjectSpace(playerPos)
				local rawYaw = math.atan2(-toPlayer.X, -toPlayer.Z)
				lookYaw = math.clamp(rawYaw, -math.rad(LOOK_MAX_YAW_DEG), math.rad(LOOK_MAX_YAW_DEG))
			end
			entry.head.CFrame = entry.headBase
				* CFrame.new(0, breath * BREATH_AMPLITUDE * 1.15, 0)
				* CFrame.Angles(0, lookYaw, 0)
		end
	end
end

function NpcAmbientController.init()
	if initialized then
		return
	end
	initialized = true
	pcall(function()
		connection = RunService.Heartbeat:Connect(onHeartbeat)
	end)
end

function NpcAmbientController.destroy()
	if connection ~= nil then
		connection:Disconnect()
		connection = nil
	end
	cached = {}
	initialized = false
end

return NpcAmbientController
