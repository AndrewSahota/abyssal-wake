--!strict
-- ShopController/Views — Extracted UiKit-powered UI pattern builders for
-- ShopController (fwjelaa P3 tabbed list-rows & grid cards, P4 rarity-tinted
-- 4x3 inventory/wardrobe grid with count badges & outline selection, P7 reward
-- modal with equal-sized Later/Claim pills, plus dimmed modal backdrop).

local UiKit = require(script.Parent.Parent:WaitForChild("UiKit"))

local Views = {}

local RARITY_TINT: { [string]: Color3 } = {
	common = Color3.fromRGB(58, 70, 92),
	rare = Color3.fromRGB(40, 94, 148),
	epic = Color3.fromRGB(108, 56, 152),
	legendary = Color3.fromRGB(182, 128, 28),
	mythic = Color3.fromRGB(186, 48, 72),
}

--- Creates a dimmed modal backdrop behind open shop/reward panels.
function Views.createBackdrop(parent: ScreenGui, onDismiss: (() -> ())?): TextButton
	local backdrop = Instance.new("TextButton")
	backdrop.Name = "ShopBackdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Color3.fromRGB(6, 10, 18)
	backdrop.BackgroundTransparency = 0.5
	backdrop.BorderSizePixel = 0
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Visible = false
	backdrop.ZIndex = 1
	backdrop.Parent = parent
	if onDismiss ~= nil then
		backdrop.Activated:Connect(onDismiss)
	end
	return backdrop
end

--- P3 chunky tab chip row (e.g. Featured / Upgrades / Charts / Store).
function Views.createTabBar(
	parent: Instance,
	tabs: { { id: string, label: string } },
	activeId: string,
	onSelect: (id: string) -> ()
): Frame
	local bar = Instance.new("Frame")
	bar.Name = "TabBar"
	bar.Size = UDim2.new(1, -12, 0, 48)
	bar.BackgroundTransparency = 1

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 6)
	layout.Parent = bar

	for idx, tab in ipairs(tabs) do
		local isActive = tab.id == activeId
		local btn = UiKit.createPillButton(
			"Tab_" .. tab.id,
			tab.label,
			if isActive then "primary" else "secondary",
			UDim2.new(0, 112, 0, 42)
		)
		btn.LayoutOrder = idx
		btn.TextSize = 14
		btn.Activated:Connect(function()
			onSelect(tab.id)
		end)
		btn.Parent = bar
	end

	bar.Parent = parent
	return bar
end

--- P3 wide list row: icon badge | title + one-line benefit | right-aligned price pill.
function Views.createListRow(
	parent: Instance,
	layoutOrder: number,
	titleText: string,
	benefitText: string,
	priceText: string,
	affordable: boolean,
	owned: boolean,
	onBuy: (() -> ())?
): Frame
	local row = Instance.new("Frame")
	row.Name = "ShopRow_" .. tostring(layoutOrder)
	row.LayoutOrder = layoutOrder
	row.Size = UDim2.new(1, -8, 0, 74)
	row.BackgroundColor3 = UiKit.Colors.NavyBase
	row.BackgroundTransparency = 0.08
	row.BorderSizePixel = 0
	UiKit.addCorner(row, 12)
	UiKit.addGradient(row, UiKit.Colors.NavyLight, UiKit.Colors.NavyDark, 90)
	UiKit.addStroke(row, UiKit.Colors.Outline, 2.2)

	local icon = UiKit.createIconBadge(if owned then "hull" else "coin", 36)
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, 10, 0.5, 0)
	icon.Parent = row

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromOffset(56, 10)
	title.Size = UDim2.new(1, -172, 0, 22)
	title.Font = UiKit.Typography.Medium
	title.TextSize = 16
	title.TextColor3 = UiKit.Colors.TextPrimary
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Text = titleText
	UiKit.addTextStroke(title, 1.3)
	title.Parent = row

	local benefit = Instance.new("TextLabel")
	benefit.Name = "Benefit"
	benefit.BackgroundTransparency = 1
	benefit.Position = UDim2.fromOffset(56, 34)
	benefit.Size = UDim2.new(1, -172, 0, 28)
	benefit.Font = UiKit.Typography.Body
	benefit.TextSize = 13
	benefit.TextColor3 = UiKit.Colors.TextMuted
	benefit.TextXAlignment = Enum.TextXAlignment.Left
	benefit.TextWrapped = true
	benefit.Text = benefitText
	benefit.Parent = row

	if owned then
		local chip = Instance.new("TextLabel")
		chip.Name = "OwnedChip"
		chip.AnchorPoint = Vector2.new(1, 0.5)
		chip.Position = UDim2.new(1, -10, 0.5, 0)
		chip.Size = UDim2.fromOffset(96, 42)
		chip.BackgroundColor3 = UiKit.Colors.EmeraldDark
		chip.Font = UiKit.Typography.Medium
		chip.TextSize = 14
		chip.TextColor3 = UiKit.Colors.TextPrimary
		chip.Text = "OWNED"
		UiKit.addCorner(chip, 10)
		UiKit.addStroke(chip, UiKit.Colors.Outline, 2)
		chip.Parent = row
	else
		local buyBtn = UiKit.createPillButton(
			"PricePill",
			priceText,
			if affordable then "primary" else "muted",
			UDim2.fromOffset(102, 48)
		)
		buyBtn.AnchorPoint = Vector2.new(1, 0.5)
		buyBtn.Position = UDim2.new(1, -10, 0.5, 0)
		buyBtn.TextSize = 14
		if onBuy ~= nil then
			buyBtn.Activated:Connect(onBuy)
		end
		buyBtn.Parent = row
	end

	row.Parent = parent
	return row
end

--- P4 rarity-tinted 4-column inventory/wardrobe slot grid with count badges & outline selection.
export type SlotItem = {
	id: string,
	label: string,
	count: number?,
	rarity: string?,
	selected: boolean?,
}

function Views.createInventoryGrid(parent: Instance, items: { SlotItem }, onSelect: ((id: string) -> ())?): Frame
	local gridFrame = Instance.new("Frame")
	gridFrame.Name = "InventoryGrid"
	gridFrame.Size = UDim2.new(1, -8, 0, 0)
	gridFrame.AutomaticSize = Enum.AutomaticSize.Y
	gridFrame.BackgroundTransparency = 1

	local grid = Instance.new("UIGridLayout")
	grid.CellSize = UDim2.fromOffset(82, 82)
	grid.CellPadding = UDim2.fromOffset(8, 8)
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.Parent = gridFrame

	for idx, item in ipairs(items) do
		local tint = RARITY_TINT[item.rarity or "common"] or RARITY_TINT.common
		local slot = Instance.new("TextButton")
		slot.Name = "Slot_" .. item.id
		slot.LayoutOrder = idx
		slot.BackgroundColor3 = tint
		slot.BorderSizePixel = 0
		slot.Text = ""
		slot.AutoButtonColor = false
		UiKit.addCorner(slot, 10)
		UiKit.addStroke(
			slot,
			if item.selected then UiKit.Colors.Gold else UiKit.Colors.Outline,
			if item.selected then 3.2 else 2.2
		)
		UiKit.attachButtonFeel(slot, 1.06, 0.94)

		local nameLabel = Instance.new("TextLabel")
		nameLabel.BackgroundTransparency = 1
		nameLabel.Position = UDim2.fromOffset(4, 10)
		nameLabel.Size = UDim2.new(1, -8, 1, -28)
		nameLabel.Font = UiKit.Typography.Medium
		nameLabel.TextSize = 12
		nameLabel.TextColor3 = UiKit.Colors.TextPrimary
		nameLabel.TextWrapped = true
		nameLabel.Text = item.label
		UiKit.addTextStroke(nameLabel, 1.1)
		nameLabel.Parent = slot

		if item.count ~= nil and item.count > 1 then
			local badge = Instance.new("TextLabel")
			badge.Name = "CountBadge"
			badge.AnchorPoint = Vector2.new(1, 1)
			badge.Position = UDim2.new(1, -4, 1, -4)
			badge.Size = UDim2.fromOffset(30, 18)
			badge.BackgroundColor3 = UiKit.Colors.NavyDeep
			badge.Font = UiKit.Typography.Medium
			badge.TextSize = 11
			badge.TextColor3 = UiKit.Colors.TextGold
			badge.Text = "x" .. tostring(item.count)
			UiKit.addCorner(badge, 6)
			UiKit.addStroke(badge, UiKit.Colors.Outline, 1.4)
			badge.Parent = slot
		end

		if onSelect ~= nil then
			slot.Activated:Connect(function()
				onSelect(item.id)
			end)
		end
		slot.Parent = gridFrame
	end

	gridFrame.Parent = parent
	return gridFrame
end

--- P7 centered reward modal with equal-sized Later / Claim pills.
function Views.showRewardModal(
	parent: ScreenGui,
	titleText: string,
	rewardText: string,
	onClaim: () -> (),
	onLater: (() -> ())?
): Frame
	local existing = parent:FindFirstChild("RewardModal")
	if existing ~= nil then
		existing:Destroy()
	end

	local card = UiKit.createCard("RewardModal", UDim2.fromOffset(340, 210), 0.04)
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.44)
	card.ZIndex = 30
	UiKit.addStroke(card, UiKit.Colors.Gold, 3)

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromOffset(16, 18)
	title.Size = UDim2.new(1, -32, 0, 32)
	title.Font = UiKit.Typography.Bold
	title.TextSize = 24
	title.TextColor3 = UiKit.Colors.TextGold
	title.Text = titleText
	UiKit.addTextStroke(title, 2)
	title.Parent = card

	local body = Instance.new("TextLabel")
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(20, 62)
	body.Size = UDim2.new(1, -40, 0, 56)
	body.Font = UiKit.Typography.Medium
	body.TextSize = 18
	body.TextColor3 = UiKit.Colors.TextPrimary
	body.TextWrapped = true
	body.Text = rewardText
	body.Parent = card

	local laterBtn = UiKit.createPillButton("LaterButton", "Later", "secondary", UDim2.fromOffset(140, 48))
	laterBtn.AnchorPoint = Vector2.new(0, 1)
	laterBtn.Position = UDim2.new(0, 18, 1, -18)
	laterBtn.Activated:Connect(function()
		card:Destroy()
		if onLater ~= nil then
			onLater()
		end
	end)
	laterBtn.Parent = card

	local claimBtn = UiKit.createPillButton("ClaimButton", "Claim", "success", UDim2.fromOffset(140, 48))
	claimBtn.AnchorPoint = Vector2.new(1, 1)
	claimBtn.Position = UDim2.new(1, -18, 1, -18)
	claimBtn.Activated:Connect(function()
		card:Destroy()
		onClaim()
	end)
	claimBtn.Parent = card

	card.Parent = parent
	UiKit.popIn(card, 0.84, 0.24)
	return card
end

return Views
