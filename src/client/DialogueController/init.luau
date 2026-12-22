--!strict
-- DialogueController — the client dialogue layer (SPEC-DIALOGUE-INTEGRATION
-- §5.4). Owns, in one "DialogueGui" ScreenGui (DisplayOrder 15,
-- ResetOnSpawn=false — HudController.buildScreenGui):
--
--   * The bottom-screen dialogue card: anchored at (0.5, 1) against the
--     Y = 0.75 line (NFR §3 thumb-zone exemption — strictly above the bottom
--     25% mobile joystick/button band), responsive width clamped 280..520 px
--     to the viewport, AutomaticSize.Y so landscape viewports never clip,
--     and choices hosted in a touch-scrolling ScrollingFrame with 44px
--     minimum touch targets and 6px spacing.
--   * Node walking over the shared DialogueData catalog (client-tracked
--     cursor — the server is STATELESS and re-validates every choice; the
--     client cursor is display convenience only, never authority).
--   * The network seam: DialogueAction (npcId, choiceId) out,
--     DialogueActionResult in; successful clientSignals dispatch to
--     ShopController.open(track) for "openShop:<track>" and to
--     CompassController.flashWaypoint(islandId) for "revealWaypoint:<islandId>".
--   * Spatial watchdog (Heartbeat, active-dialogue-only — NFR §1 zero idle
--     cost): at ≥ 16 studs (80% leash) the card border pulses amber; at
--     > 20 studs the card closes gracefully BEFORE any invalid request can
--     reach the server's 28-stud cutoff (the §7.2 hysteresis buffer).
--   * Horizontal-only vessel dampening (§5.4 / AGENTS.md Rule 4): while the
--     local player is seated in a VehicleSeat with dialogue open, exponential
--     decay math.exp(-2.5 * dt) applies to XZ linear velocity and yaw angular
--     velocity on the seat's AssemblyRootPart — Y (the custom buoyancy
--     solver's vertical domain) is NEVER touched.
--   * Driver authority breakout: deliberate Throttle/Steer input (or foot
--     MoveDirection) immediately dismisses dialogue and restores full control.
--   * Approach speed gating: with dialogue-relevant prompts shown while a
--     vessel moves faster than 25 studs/s, the prompt locally requires a
--     0.25s hold and a "Slow down to dock" toast fires (prevents
--     prompt-to-leash thrashing).
--   * Bidirectional modal exclusivity (§5.5): openDialogue() calls
--     ShopController.closeAll(); ShopController.open() calls back into
--     DialogueController.close().
--   * Damage dismissal: a negative Humanoid.Health delta immediately closes
--     the active card (combat always outranks conversation).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local HudController = require(script.Parent:WaitForChild("HudController"))
local ShopController = require(script.Parent:WaitForChild("ShopController"))
local CompassController = require(script.Parent:WaitForChild("CompassController"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))
local DialogueDataFolder = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("DialogueData")
local Types = require(DialogueDataFolder:WaitForChild("Types"))
local DialogueData = require(DialogueDataFolder)

--------------------------------------------------------------------
-- Tunables — TUNE HERE AT PLAYTEST (spec §5.4/NFR §3 pinned values)
--------------------------------------------------------------------

local DISPLAY_ORDER = 15 -- §5.4: above ShopController's commerce panels
local LEASH_WARN_DISTANCE = 16 -- 80% leash: amber border pulse (CUJ 3)
local LEASH_CLOSE_DISTANCE = 20 -- client watchdog cutoff (8-stud hysteresis before the server's 28)
local DAMPENING_RATE = 2.5 -- §5.4: math.exp(-2.5 * dt) horizontal decay (≈ smooth stop < 1.2 s)
local APPROACH_SPEED_GATE = 25 -- studs/s: above this, prompts require a hold (CUJ 2)
local APPROACH_HOLD_SECONDS = 0.25
local CARD_MARGIN_X = 32
local CARD_MIN_WIDTH = 280
local CARD_MAX_WIDTH = 520
local CARD_BOTTOM_SCALE = 0.75 -- bottom edge against the thumb-zone line
local CARD_BOTTOM_OFFSET = -16
local CHOICE_MIN_HEIGHT = 44 -- NFR §3: 44px minimum touch target
local CHOICE_SPACING = 6 -- NFR §3: 6px vertical spacing
local CHOICES_MAX_HEIGHT = 176 -- scroll beyond ~3.5 choices (mobile landscape safety)
local BORDER_THICKNESS = 2
local BORDER_PULSE_RATE = 6 -- rad/s of the amber pulse

local COLOR_CARD = UiKit.Colors.NavyBase
local COLOR_TEXT = UiKit.Colors.TextPrimary
local COLOR_BORDER = UiKit.Colors.Gold
local COLOR_AMBER = UiKit.Colors.Amber -- CUJ 3 leash-warning pulse

--------------------------------------------------------------------
-- Module state
--------------------------------------------------------------------

local DialogueController = {}

local initialized = false
local connections: { RBXScriptConnection } = {}

local gui: ScreenGui? = nil
local card: Frame? = nil
local borderStroke: UIStroke? = nil
local speakerLabel: TextLabel? = nil
local bodyLabel: TextLabel? = nil
local statusLabel: TextLabel? = nil
local choicesFrame: ScrollingFrame? = nil

local activeNpc: Types.NPCProfile? = nil
local activeAnchor: BasePart? = nil
local currentNode: Types.DialogueNode? = nil
local dialogueActionRemote: RemoteEvent? = nil

local currentHumanoid: Humanoid? = nil
local humanoidConnection: RBXScriptConnection? = nil
local lastHealth: number? = nil
local gatedPrompt: ProximityPrompt? = nil -- prompt locally given an approach-gate hold

--------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------

local function isActive(): boolean
	return activeNpc ~= nil
end

local function getHumanoid(): Humanoid?
	local player = Players.LocalPlayer
	local character = if player ~= nil then player.Character else nil
	if character == nil then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or not humanoid:IsA("Humanoid") then
		return nil
	end
	return humanoid
end

-- Responsive card width (§5.4): clamp(280..520, viewport - 32).
local function computeCardWidth(): number
	local camera = workspace.CurrentCamera
	local viewportWidth = if camera ~= nil then camera.ViewportSize.X else CARD_MIN_WIDTH
	return math.min(CARD_MAX_WIDTH, math.max(CARD_MIN_WIDTH, viewportWidth - CARD_MARGIN_X))
end

--------------------------------------------------------------------
-- UI construction (§5.4)
--------------------------------------------------------------------

local function makeCorner(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function buildGui()
	local player = Players.LocalPlayer
	if player == nil then
		return
	end
	gui = HudController.buildScreenGui("DialogueGui", DISPLAY_ORDER)

	card = Instance.new("Frame")
	card.Name = "DialogueCard"
	card.AnchorPoint = Vector2.new(0.5, 1)
	-- Bottom edge sits ABOVE the bottom-25% thumb zone (NFR §3); -16 px of
	-- breathing room keeps the card off the screen edge.
	card.Position = UDim2.new(0.5, 0, CARD_BOTTOM_SCALE, CARD_BOTTOM_OFFSET)
	card.Size = UDim2.new(0, CARD_MIN_WIDTH, 0, 0)
	card.AutomaticSize = Enum.AutomaticSize.Y -- §5.4: landscape viewports never clip text
	card.BackgroundColor3 = COLOR_CARD
	card.BackgroundTransparency = 0.05
	card.BorderSizePixel = 0
	card.Visible = false
	card.Active = true -- swallow touches on the card itself
	makeCorner(card, 14)
	UiKit.addGradient(card, UiKit.Colors.NavyLight, UiKit.Colors.NavyDark, 90)
	card.Parent = gui

	borderStroke = Instance.new("UIStroke")
	borderStroke.Name = "CardBorder"
	borderStroke.Thickness = BORDER_THICKNESS
	borderStroke.Color = COLOR_BORDER
	borderStroke.Transparency = 0.3
	borderStroke.Parent = card

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 12)
	padding.PaddingBottom = UDim.new(0, 12)
	padding.PaddingLeft = UDim.new(0, 14)
	padding.PaddingRight = UDim.new(0, 14)
	padding.Parent = card

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.Parent = card

	speakerLabel = Instance.new("TextLabel")
	speakerLabel.Name = "Speaker"
	speakerLabel.Size = UDim2.new(1, 0, 0, 18)
	speakerLabel.BackgroundTransparency = 1
	speakerLabel.Font = Enum.Font.GothamBold
	speakerLabel.TextSize = 16
	speakerLabel.TextColor3 = COLOR_TEXT
	speakerLabel.TextXAlignment = Enum.TextXAlignment.Left
	speakerLabel.Text = ""
	speakerLabel.Active = false
	speakerLabel.LayoutOrder = 1
	speakerLabel.Parent = card

	bodyLabel = Instance.new("TextLabel")
	bodyLabel.Name = "Body"
	bodyLabel.Size = UDim2.new(1, 0, 0, 0)
	bodyLabel.AutomaticSize = Enum.AutomaticSize.Y
	bodyLabel.BackgroundTransparency = 1
	bodyLabel.Font = Enum.Font.Gotham
	bodyLabel.TextSize = 15
	bodyLabel.TextColor3 = COLOR_TEXT
	bodyLabel.TextXAlignment = Enum.TextXAlignment.Left
	bodyLabel.TextYAlignment = Enum.TextYAlignment.Top
	bodyLabel.TextWrapped = true
	bodyLabel.Text = ""
	bodyLabel.Active = false
	bodyLabel.LayoutOrder = 2
	bodyLabel.Parent = card

	statusLabel = Instance.new("TextLabel")
	statusLabel.Name = "Status"
	statusLabel.Size = UDim2.new(1, 0, 0, 16)
	statusLabel.BackgroundTransparency = 1
	statusLabel.Font = Enum.Font.GothamMedium
	statusLabel.TextSize = 13
	statusLabel.TextColor3 = COLOR_AMBER
	statusLabel.TextXAlignment = Enum.TextXAlignment.Left
	statusLabel.TextWrapped = true
	statusLabel.Text = ""
	statusLabel.Visible = false
	statusLabel.Active = false
	statusLabel.LayoutOrder = 3
	statusLabel.Parent = card

	-- Touch-scrolling choices frame (§5.4): content taller than the cap
	-- scrolls instead of clipping on low-height mobile landscape viewports.
	choicesFrame = Instance.new("ScrollingFrame")
	choicesFrame.Name = "Choices"
	choicesFrame.Size = UDim2.new(1, 0, 0, 0)
	choicesFrame.BackgroundTransparency = 1
	choicesFrame.BorderSizePixel = 0
	choicesFrame.ScrollBarThickness = 6
	choicesFrame.ScrollingDirection = Enum.ScrollingDirection.Y
	choicesFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
	choicesFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
	choicesFrame.Active = true
	choicesFrame.LayoutOrder = 4
	choicesFrame.Parent = card

	local choiceLayout = Instance.new("UIListLayout")
	choiceLayout.FillDirection = Enum.FillDirection.Vertical
	choiceLayout.SortOrder = Enum.SortOrder.LayoutOrder
	choiceLayout.Padding = UDim.new(0, CHOICE_SPACING)
	choiceLayout.Parent = choicesFrame
end

--------------------------------------------------------------------
-- Node rendering + network seam (§5.4)
--------------------------------------------------------------------

local function clearChoices()
	local frame = choicesFrame
	if frame == nil then
		return
	end
	for _, child in frame:GetChildren() do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end
end

local function onChoiceActivated(choice: Types.DialogueChoice)
	local npc = activeNpc
	local remote = dialogueActionRemote
	if npc == nil or remote == nil then
		return
	end
	-- §5.4 network seam: (npcId, choiceId). The server is stateless and
	-- re-validates everything — no client-side gating pretends authority.
	remote:FireServer(npc.npcId, choice.id)
end

local function showNode(node: Types.DialogueNode)
	local npc = activeNpc
	local cardFrame = card
	if npc == nil or cardFrame == nil then
		return
	end
	currentNode = node

	local speaker = speakerLabel
	local body = bodyLabel
	local status = statusLabel
	local frame = choicesFrame
	if speaker == nil or body == nil or status == nil or frame == nil then
		return
	end

	if node.speakerTitle ~= nil then
		speaker.Text = string.format("%s — %s", node.speakerName, node.speakerTitle :: string)
	else
		speaker.Text = node.speakerName
	end
	body.Text = node.text
	status.Visible = false
	status.Text = ""

	clearChoices()
	for index, choice in node.choices do
		local button = UiKit.createPillButton(
			"Choice_" .. choice.id,
			choice.label,
			"secondary",
			UDim2.new(1, -8, 0, CHOICE_MIN_HEIGHT)
		)
		button.TextSize = 15
		button.TextWrapped = true
		button.LayoutOrder = index
		button.Parent = frame
		button.Activated:Connect(function()
			onChoiceActivated(choice)
		end)
	end
	-- Height caps so 6+ choices scroll instead of pushing the card past the
	-- thumb-safe line (NFR §3 landscape safety).
	frame.Size = UDim2.new(1, 0, 0, math.min(#node.choices * (CHOICE_MIN_HEIGHT + CHOICE_SPACING), CHOICES_MAX_HEIGHT))

	cardFrame.Size = UDim2.new(0, computeCardWidth(), 0, 0)
	UiKit.popIn(cardFrame, 0.92, 0.18)
end

local function dispatchClientSignal(signal: string)
	-- §5.4 client-signal dispatcher.
	local track = string.match(signal, "^openShop:(.+)$")
	if track ~= nil then
		DialogueController.close()
		ShopController.open(track)
		return
	end
	local islandId = string.match(signal, "^revealWaypoint:(.+)$")
	if islandId ~= nil then
		-- §5.4 dispatch target (WP-02): the flash is pure transient client
		-- feedback. The boolean result is deliberately ignored — an unknown
		-- islandId degrades silently in CompassController (no warn spam).
		CompassController.flashWaypoint(islandId)
	end
end

local function onDialogueActionResult(success: any, npcId: any, actionId: any, clientSignal: any, reason: any)
	local npc = activeNpc
	if npc == nil then
		return
	end
	if type(npcId) ~= "string" or npcId ~= npc.npcId then
		return -- stale/foreign reply (card switched or closed): ignore
	end
	if success ~= true then
		-- Stateless server rejection (prereq/range/rate/...): surface the
		-- typed reason inline and keep the card open — the conversation is
		-- still spatially valid; only this choice was refused.
		local status = statusLabel
		if status ~= nil then
			status.Text = "… " .. (if type(reason) == "string" then reason else "unavailable")
			status.Visible = true
		end
		return
	end
	if type(clientSignal) == "string" and #clientSignal > 0 then
		dispatchClientSignal(clientSignal)
		if activeNpc == nil then
			return -- dispatch closed the card (openShop exclusivity)
		end
	end
	-- Navigate the client cursor: resolve the echoed actionId in the CURRENT
	-- node (the server's actionId echoes the client's choiceId — CONTRACT §4).
	local node = currentNode
	if node ~= nil then
		for _, choice in node.choices do
			if choice.id == actionId then
				local nextNodeId = choice.nextNodeId
				if nextNodeId ~= nil then
					local nextNode = npc.nodes[nextNodeId]
					if nextNode ~= nil then
						showNode(nextNode)
						return
					end
				end
				break
			end
		end
	end
	-- nil nextNodeId (or an unresolvable node): the conversation ends here —
	-- CUJ 1's clean dismissal.
	DialogueController.close()
end

--------------------------------------------------------------------
-- Watchdog + dampening (Heartbeat — §5.4; zero idle cost, NFR §1)
--------------------------------------------------------------------

local function updateBorder(pulsing: boolean)
	local stroke = borderStroke
	if stroke == nil then
		return
	end
	if pulsing then
		-- CUJ 3: amber pulse between 16 and 20 studs.
		local phase = 0.5 + 0.5 * math.sin(os.clock() * BORDER_PULSE_RATE)
		stroke.Color = COLOR_AMBER
		stroke.Transparency = 0.1 + 0.5 * phase
	else
		stroke.Color = COLOR_BORDER
		stroke.Transparency = 0.3
	end
end

local function onHeartbeat(dt: number)
	if not isActive() then
		return -- NFR §1: idle frames pay nothing
	end

	local humanoid = getHumanoid()
	if humanoid == nil then
		DialogueController.close() -- dead/respawning: nothing to leash
		return
	end

	-- §5.4 horizontal-only vessel dampening + driver authority breakout.
	local seat = humanoid.SeatPart
	if seat ~= nil and seat:IsA("VehicleSeat") then
		local vehicleSeat = seat :: VehicleSeat
		if vehicleSeat.Throttle ~= 0 or vehicleSeat.Steer ~= 0 or humanoid.MoveDirection.Magnitude > 0 then
			-- Deliberate driver input: dialogue dismisses IMMEDIATELY and full
			-- vessel control is restored (CUJ 2).
			DialogueController.close()
			return
		end
		local rootPart = vehicleSeat.AssemblyRootPart
		if rootPart ~= nil then
			-- Frame-rate independent exponential decay on XZ linear + yaw
			-- angular velocity. Y is NEVER touched: dampening must not fight
			-- the custom buoyancy solver (AGENTS.md Rule 4, spec §2.4).
			local decay = math.exp(-DAMPENING_RATE * dt)
			local vel = rootPart.AssemblyLinearVelocity
			rootPart.AssemblyLinearVelocity = Vector3.new(vel.X * decay, vel.Y, vel.Z * decay)
			local ang = rootPart.AssemblyAngularVelocity
			rootPart.AssemblyAngularVelocity = Vector3.new(ang.X, ang.Y * decay, ang.Z)
		end
	end

	-- Spatial watchdog (CUJ 3): character pivot vs NPC anchor.
	local anchor = activeAnchor
	local character = Players.LocalPlayer.Character
	if anchor == nil or anchor.Parent == nil or character == nil then
		DialogueController.close()
		return
	end
	local distance = (character:GetPivot().Position - anchor.Position).Magnitude
	if distance > LEASH_CLOSE_DISTANCE then
		-- Graceful client-side close BEFORE an invalid request can reach the
		-- server's 28-stud cutoff (§7.2 hysteresis buffer).
		DialogueController.close()
		return
	end
	updateBorder(distance >= LEASH_WARN_DISTANCE)
end

--------------------------------------------------------------------
-- Prompt binding + approach speed gating (§5.4 / CUJ 2)
--------------------------------------------------------------------

local function bindAnchor(anchor: Instance)
	if not anchor:IsA("BasePart") then
		return
	end
	local npcId = anchor:GetAttribute("NPCId")
	if type(npcId) ~= "string" then
		return
	end
	local prompt = anchor:FindFirstChildOfClass("ProximityPrompt")
	if prompt == nil then
		return
	end
	table.insert(
		connections,
		prompt.Triggered:Connect(function()
			-- §5.4: openDialogue() enforces modal exclusivity via
			-- ShopController.closeAll() before the card renders.
			local npc = DialogueData.getNPC(npcId :: string)
			if npc == nil then
				return -- anchor without a catalog row: a data desync, ignore quietly
			end
			activeNpc = npc
			activeAnchor = anchor :: BasePart
			local humanoid = getHumanoid()
			if humanoid ~= nil then
				lastHealth = humanoid.Health -- rebaseline: damage DURING dialogue dismisses
			end
			ShopController.closeAll() -- §5.5 bidirectional exclusivity (open side)
			showNode(npc.nodes[npc.rootNodeId])
		end)
	)
end

local function onPromptShown(prompt: ProximityPrompt)
	local parent = prompt.Parent
	if parent == nil or parent:GetAttribute("NPCId") == nil then
		return -- not an NPC talk prompt
	end
	-- CUJ 2 approach speed gating: a vessel faster than 25 studs/s gets a
	-- brief hold requirement + a hint, preventing prompt-to-leash thrashing.
	local humanoid = getHumanoid()
	local seat = if humanoid ~= nil then humanoid.SeatPart else nil
	if seat ~= nil and seat:IsA("VehicleSeat") then
		local rootPart = (seat :: VehicleSeat).AssemblyRootPart
		local speed = if rootPart ~= nil then rootPart.AssemblyLinearVelocity.Magnitude else 0
		if speed > APPROACH_SPEED_GATE then
			gatedPrompt = prompt
			prompt.HoldDuration = APPROACH_HOLD_SECONDS
			HudController.showToast("Slow down to dock")
		end
	end
end

local function onPromptHidden(prompt: ProximityPrompt)
	if gatedPrompt == prompt then
		prompt.HoldDuration = 0 -- restore the §5.1 instant-activate contract
		gatedPrompt = nil
	end
end

--------------------------------------------------------------------
-- Damage dismissal (§5.4)
--------------------------------------------------------------------

local function onHealthChanged(newHealth: number)
	local humanoid = currentHumanoid
	if humanoid == nil then
		return
	end
	if lastHealth ~= nil and newHealth < lastHealth and isActive() then
		-- Any negative health delta dismisses dialogue (combat outranks
		-- conversation, §5.4).
		DialogueController.close()
	end
	lastHealth = newHealth
end

local function onCharacterAdded(character: Model)
	if humanoidConnection ~= nil then
		humanoidConnection:Disconnect()
		humanoidConnection = nil
	end
	-- Bounded wait only (AGENTS.md §3: no unbounded WaitForChild).
	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid ~= nil and humanoid:IsA("Humanoid") then
		currentHumanoid = humanoid
		lastHealth = humanoid.Health
		humanoidConnection = humanoid.HealthChanged:Connect(onHealthChanged)
	end
end

--------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------

-- Closes the active dialogue card (§5.4 exported seam). Idempotent: a no-op
-- with no card open. ShopController.open() and every watchdog path land here.
function DialogueController.close()
	activeNpc = nil
	activeAnchor = nil
	currentNode = nil
	if gatedPrompt ~= nil then
		gatedPrompt.HoldDuration = 0
		gatedPrompt = nil
	end
	if card ~= nil then
		card.Visible = false
	end
end

-- Boots the controller (§6.7: after ShopController.init(), before
-- CompassController.init()). Idempotent.
function DialogueController.init()
	if initialized then
		return
	end
	local player = Players.LocalPlayer
	if player == nil then
		warn("[DialogueController] no LocalPlayer — dialogue gui not built")
		return
	end
	initialized = true

	buildGui()
	if gui == nil then
		initialized = false
		warn("[DialogueController] DialogueGui failed to build")
		return
	end

	-- §5.4 network seam. The remotes are created by main.server.lua's step-1
	-- loop (CONTRACT §4) before any client can require this module.
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	dialogueActionRemote = remotes:WaitForChild("DialogueAction") :: RemoteEvent
	local resultRemote = remotes:WaitForChild("DialogueActionResult") :: RemoteEvent
	table.insert(
		connections,
		resultRemote.OnClientEvent:Connect(function(...)
			onDialogueActionResult(...)
		end)
	)

	-- §5.1/§5.4 prompt binding: the world's tagged NPCAnchor roots (built by
	-- NPCBuilder at IslandService require time).
	for _, anchor in CollectionService:GetTagged("NPCAnchor") do
		bindAnchor(anchor)
	end
	table.insert(connections, CollectionService:GetInstanceAddedSignal("NPCAnchor"):Connect(bindAnchor))

	table.insert(connections, ProximityPromptService.PromptShown:Connect(onPromptShown))
	table.insert(connections, ProximityPromptService.PromptHidden:Connect(onPromptHidden))
	table.insert(connections, RunService.Heartbeat:Connect(onHeartbeat))
	table.insert(connections, player.CharacterAdded:Connect(onCharacterAdded))
	table.insert(
		connections,
		player.CharacterRemoving:Connect(function()
			DialogueController.close() -- respawn hygiene: no card across a death
		end)
	)
	if player.Character ~= nil then
		onCharacterAdded(player.Character :: Model)
	end

	print("[DialogueController] dialogue gui built; prompts, leash, dampening + modal exclusivity live")
end

-- Tears the controller down (symmetry with CompassController.destroy).
function DialogueController.destroy()
	initialized = false
	for _, conn in connections do
		conn:Disconnect()
	end
	connections = {}
	if humanoidConnection ~= nil then
		humanoidConnection:Disconnect()
		humanoidConnection = nil
	end
	DialogueController.close()
	currentHumanoid = nil
	lastHealth = nil
	if gui ~= nil and gui.Parent ~= nil then
		gui:Destroy()
	end
	gui = nil
	card = nil
	borderStroke = nil
	speakerLabel = nil
	bodyLabel = nil
	statusLabel = nil
	choicesFrame = nil
end

return DialogueController
