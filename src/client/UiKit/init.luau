--!strict
-- UiKit — Shared nautical blocky-stylized UI design system for Kraken Seas.
-- Re-implements the fwjelaa UI craft patterns (P1 stacked currency pills,
-- P2 objective capsules, P6 color-accented toast stack, P8 floating popups,
-- P9 chunky outlined pill buttons with highlight gradient + drop shadow,
-- P10 bottom-center readout bar, P11 flat outlined icon glyphs) from scratch
-- in pure --!strict Luau. No external kit code or copyrighted assets.

local TweenService = game:GetService("TweenService")

local UiKit = {}

--------------------------------------------------------------------
-- Design Tokens (Nautical Navy / Warm Gold / Coral Danger Palette)
--------------------------------------------------------------------

UiKit.Colors = {
	-- Surfaces
	NavyDark = Color3.fromRGB(16, 26, 42),
	NavyBase = Color3.fromRGB(22, 36, 58),
	NavyLight = Color3.fromRGB(34, 54, 84),
	NavyDeep = Color3.fromRGB(10, 16, 26),

	-- Outlines & Shadows
	Outline = Color3.fromRGB(10, 14, 22),
	OutlineGold = Color3.fromRGB(92, 58, 12),
	Shadow = Color3.fromRGB(6, 10, 18),

	-- Accents
	Gold = Color3.fromRGB(255, 208, 64),
	GoldLight = Color3.fromRGB(255, 238, 148),
	GoldDark = Color3.fromRGB(214, 142, 24),
	Coral = Color3.fromRGB(242, 92, 84),
	CoralDark = Color3.fromRGB(178, 48, 44),
	Teal = Color3.fromRGB(48, 194, 186),
	TealDark = Color3.fromRGB(22, 118, 122),
	Emerald = Color3.fromRGB(68, 208, 112),
	EmeraldDark = Color3.fromRGB(30, 122, 62),
	Amber = Color3.fromRGB(248, 174, 54),

	-- Text
	TextPrimary = Color3.fromRGB(255, 248, 228),
	TextGold = Color3.fromRGB(255, 220, 96),
	TextMuted = Color3.fromRGB(172, 188, 212),
	TextDark = Color3.fromRGB(20, 22, 28),

	-- Toast Accents (P6 left-edge status bar)
	Success = Color3.fromRGB(72, 214, 118),
	Warning = Color3.fromRGB(250, 186, 62),
	Error = Color3.fromRGB(242, 86, 78),
	Info = Color3.fromRGB(64, 186, 238),
}

UiKit.Typography = {
	Bold = Enum.Font.FredokaOne,
	Medium = Enum.Font.GothamBold,
	Body = Enum.Font.GothamMedium,
	Fallback = Enum.Font.GothamBold,
}

-- Real nautical/tactile UI audio constants (placeholder-free Roblox sound IDs
-- safe for runtime playback; tune volume/pitch at playtest).
UiKit.Sounds = {
	CoinGain = { Id = "rbxasset://sounds/button.wav", Volume = 0.4, Speed = 1.35 },
	CoinSpend = { Id = "rbxasset://sounds/switch.wav", Volume = 0.45, Speed = 0.92 },
	UiClick = { Id = "rbxasset://sounds/switch.wav", Volume = 0.25, Speed = 1.25 },
	Alert = { Id = "rbxasset://sounds/button.wav", Volume = 0.35, Speed = 0.85 },
}

UiKit.Layout = {
	ThumbZoneFraction = 0.25,
	ThumbSafeMargin = 10,
	MinTouchTarget = 48,
	PillStrokeThickness = 2.5,
	CardStrokeThickness = 3,
}

--------------------------------------------------------------------
-- Formatters
--------------------------------------------------------------------

--- Shortens large numbers for stable pill width (e.g., 12450 -> "12.4K").
function UiKit.formatCompact(value: number): string
	local abs = math.abs(value)
	local sign = if value < 0 then "-" else ""
	if abs >= 999_950_000 then
		return string.format("%s%.1fB", sign, abs / 1_000_000_000)
	elseif abs >= 999_950 then
		return string.format("%s%.1fM", sign, abs / 1_000_000)
	elseif abs >= 10_000 then
		return string.format("%s%.1fK", sign, abs / 1_000)
	else
		-- Comma-grouped integer for values < 10,000
		local intVal = math.floor(abs + 0.5)
		local formatted = tostring(intVal)
		local k = 0
		repeat
			formatted, k = string.gsub(formatted, "^(%d+)(%d%d%d)", "%1,%2")
		until k == 0
		return sign .. formatted
	end
end

--------------------------------------------------------------------
-- Primitive Decorators
--------------------------------------------------------------------

function UiKit.addCorner(parent: Instance, radius: number): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
	return corner
end

function UiKit.addStroke(
	parent: Instance,
	color: Color3?,
	thickness: number?,
	transparency: number?,
	applyMode: Enum.ApplyStrokeMode?
): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Color = if color ~= nil then color else UiKit.Colors.Outline
	stroke.Thickness = if thickness ~= nil then thickness else UiKit.Layout.PillStrokeThickness
	stroke.Transparency = if transparency ~= nil then transparency else 0
	stroke.ApplyStrokeMode = if applyMode ~= nil then applyMode else Enum.ApplyStrokeMode.Border
	stroke.LineJoinMode = Enum.LineJoinMode.Round
	stroke.Parent = parent
	return stroke
end

function UiKit.addTextStroke(label: TextLabel | TextButton, thickness: number?, color: Color3?): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Color = if color ~= nil then color else UiKit.Colors.Outline
	stroke.Thickness = if thickness ~= nil then thickness else 1.8
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.LineJoinMode = Enum.LineJoinMode.Round
	stroke.Parent = label
	return stroke
end

function UiKit.addGradient(parent: Instance, topColor: Color3, bottomColor: Color3, rotation: number?): UIGradient
	local grad = Instance.new("UIGradient")
	grad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, topColor),
		ColorSequenceKeypoint.new(1, bottomColor),
	})
	grad.Rotation = if rotation ~= nil then rotation else 90
	grad.Parent = parent
	return grad
end

--- Adds a subtle bright top highlight gloss bar inside a pill or chunky button (P9 recipe).
function UiKit.addTopHighlight(parent: GuiObject, cornerRadius: number?): Frame
	local gloss = Instance.new("Frame")
	gloss.Name = "TopHighlight"
	gloss.Position = UDim2.fromOffset(4, 2)
	gloss.Size = UDim2.new(1, -8, 0.36, 0)
	gloss.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	gloss.BackgroundTransparency = 0.82
	gloss.BorderSizePixel = 0
	gloss.Active = false
	gloss.ZIndex = parent.ZIndex
	UiKit.addCorner(gloss, math.max(2, (cornerRadius or 10) - 2))
	UiKit.addGradient(gloss, Color3.fromRGB(255, 255, 255), Color3.fromRGB(255, 255, 255), 90)
	gloss.Parent = parent
	return gloss
end

--- Adds a grounded bottom drop-shadow layer behind a rounded card/pill.
function UiKit.addShadow(parent: GuiObject, offsetY: number?, cornerRadius: number?): Frame
	local shadow = Instance.new("Frame")
	shadow.Name = "DropShadow"
	shadow.Position = UDim2.fromOffset(0, offsetY or 3)
	shadow.Size = UDim2.fromScale(1, 1)
	shadow.BackgroundColor3 = UiKit.Colors.Shadow
	shadow.BackgroundTransparency = 0.45
	shadow.BorderSizePixel = 0
	shadow.Active = false
	shadow.ZIndex = math.max(0, parent.ZIndex - 1)
	UiKit.addCorner(shadow, cornerRadius or 10)
	shadow.Parent = parent
	return shadow
end

--------------------------------------------------------------------
-- Spring / Tween Micro-Interactions
--------------------------------------------------------------------

--- Ensures a UIScale child exists on a GuiObject for non-destructive spring animations.
function UiKit.ensureScale(target: GuiObject): UIScale
	local existing = target:FindFirstChildOfClass("UIScale")
	if existing ~= nil then
		return existing
	end
	local scale = Instance.new("UIScale")
	scale.Scale = 1
	scale.Parent = target
	return scale
end

--- Attaches tactile hover & press squash/bounce feedback to a button.
function UiKit.attachButtonFeel(button: GuiButton, hoverScale: number?, pressScale: number?): { RBXScriptConnection }
	local scale = UiKit.ensureScale(button)
	local hScale = hoverScale or 1.05
	local pScale = pressScale or 0.93
	local currentTween: Tween? = nil
	local conns: { RBXScriptConnection } = {}

	local function animateTo(targetScale: number, duration: number, style: Enum.EasingStyle)
		if currentTween ~= nil then
			currentTween:Cancel()
		end
		local ok, tween = pcall(function()
			return TweenService:Create(
				scale,
				TweenInfo.new(duration, style, Enum.EasingDirection.Out),
				{ Scale = targetScale }
			)
		end)
		if ok and tween ~= nil then
			currentTween = tween
			tween:Play()
		else
			scale.Scale = targetScale
		end
	end

	local okEnter = pcall(function()
		table.insert(
			conns,
			button.MouseEnter:Connect(function()
				animateTo(hScale, 0.12, Enum.EasingStyle.Back)
			end)
		)
	end)
	if okEnter then
		table.insert(
			conns,
			button.MouseLeave:Connect(function()
				animateTo(1, 0.14, Enum.EasingStyle.Quad)
			end)
		)
		table.insert(
			conns,
			button.MouseButton1Down:Connect(function()
				animateTo(pScale, 0.06, Enum.EasingStyle.Quad)
			end)
		)
		table.insert(
			conns,
			button.MouseButton1Up:Connect(function()
				animateTo(hScale, 0.16, Enum.EasingStyle.Back)
			end)
		)
	end

	return conns
end

--- Pops a modal/card in with a snappy overshoot scale tween.
function UiKit.popIn(target: GuiObject, fromScale: number?, duration: number?)
	local scale = UiKit.ensureScale(target)
	target.Visible = true
	scale.Scale = fromScale or 0.86
	local ok, tween = pcall(function()
		return TweenService:Create(
			scale,
			TweenInfo.new(duration or 0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Scale = 1 }
		)
	end)
	if ok and tween ~= nil then
		tween:Play()
	else
		scale.Scale = 1
	end
end

--- Quick pulse pop (e.g. counter gain, toast arrival, badge update).
function UiKit.pulseScale(target: GuiObject, peakScale: number?, duration: number?)
	local scale = UiKit.ensureScale(target)
	scale.Scale = peakScale or 1.12
	local ok, tween = pcall(function()
		return TweenService:Create(
			scale,
			TweenInfo.new(duration or 0.24, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Scale = 1 }
		)
	end)
	if ok and tween ~= nil then
		tween:Play()
	else
		scale.Scale = 1
	end
end

--------------------------------------------------------------------
-- Component Factories (P1, P6, P8, P9, P10, P11)
--------------------------------------------------------------------

export type PillVariant = "primary" | "secondary" | "danger" | "success" | "teal" | "muted"

local function variantPalette(variant: PillVariant): (Color3, Color3, Color3, Color3)
	if variant == "primary" then
		return UiKit.Colors.GoldLight, UiKit.Colors.GoldDark, UiKit.Colors.OutlineGold, UiKit.Colors.TextDark
	elseif variant == "danger" then
		return UiKit.Colors.Coral, UiKit.Colors.CoralDark, UiKit.Colors.Outline, UiKit.Colors.TextPrimary
	elseif variant == "success" then
		return UiKit.Colors.Emerald, UiKit.Colors.EmeraldDark, UiKit.Colors.Outline, UiKit.Colors.TextPrimary
	elseif variant == "teal" then
		return UiKit.Colors.Teal, UiKit.Colors.TealDark, UiKit.Colors.Outline, UiKit.Colors.TextPrimary
	elseif variant == "muted" then
		return Color3.fromRGB(64, 72, 86), Color3.fromRGB(40, 46, 56), UiKit.Colors.Outline, UiKit.Colors.TextMuted
	else
		return UiKit.Colors.NavyLight, UiKit.Colors.NavyDark, UiKit.Colors.Outline, UiKit.Colors.TextPrimary
	end
end

--- Creates a P9 chunky outlined pill button with gradient, top gloss, and hover/press feel.
function UiKit.createPillButton(name: string, text: string, variant: PillVariant?, size: UDim2?): TextButton
	local topC, botC, strokeC, textC = variantPalette(variant or "secondary")
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.Size = size or UDim2.fromOffset(180, UiKit.Layout.MinTouchTarget)
	btn.BackgroundColor3 = topC
	btn.BackgroundTransparency = 0
	btn.BorderSizePixel = 0
	btn.Text = text
	btn.TextColor3 = textC
	btn.Font = UiKit.Typography.Medium
	btn.TextSize = 18
	btn.AutoButtonColor = false
	btn.Active = true

	UiKit.addCorner(btn, 12)
	UiKit.addGradient(btn, topC, botC, 90)
	UiKit.addStroke(btn, strokeC, UiKit.Layout.PillStrokeThickness)
	UiKit.addTopHighlight(btn, 12)
	if variant ~= "primary" then
		UiKit.addTextStroke(btn, 1.4, UiKit.Colors.Outline)
	end
	UiKit.attachButtonFeel(btn)
	return btn
end

--- Creates a stylized card panel (thick border, subtle vertical gradient, rounded corners).
function UiKit.createCard(name: string, size: UDim2, bgTransparency: number?): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Size = size
	frame.BackgroundColor3 = UiKit.Colors.NavyBase
	frame.BackgroundTransparency = if bgTransparency ~= nil then bgTransparency else 0.08
	frame.BorderSizePixel = 0
	UiKit.addCorner(frame, 14)
	UiKit.addGradient(frame, UiKit.Colors.NavyLight, UiKit.Colors.NavyDark, 90)
	UiKit.addStroke(frame, UiKit.Colors.Outline, UiKit.Layout.CardStrokeThickness)
	return frame
end

--- P11 crisp outlined glyph badge (built procedurally — zero external image dependency).
function UiKit.createIconBadge(kind: "coin" | "quest" | "hull" | "crew" | "compass" | "skull", size: number?): Frame
	local s = size or 28
	local badge = Instance.new("Frame")
	badge.Name = "Icon_" .. kind
	badge.Size = UDim2.fromOffset(s, s)
	badge.BorderSizePixel = 0
	badge.Active = false

	local glyph = Instance.new("TextLabel")
	glyph.Name = "Glyph"
	glyph.Size = UDim2.fromScale(1, 1)
	glyph.BackgroundTransparency = 1
	glyph.Font = UiKit.Typography.Bold
	glyph.TextSize = math.floor(s * 0.6)
	glyph.Active = false
	glyph.Parent = badge

	if kind == "coin" then
		badge.BackgroundColor3 = UiKit.Colors.Gold
		UiKit.addCorner(badge, math.floor(s / 2))
		UiKit.addGradient(badge, UiKit.Colors.GoldLight, UiKit.Colors.GoldDark, 90)
		UiKit.addStroke(badge, UiKit.Colors.Outline, 2.2)
		glyph.Text = "D"
		glyph.TextColor3 = UiKit.Colors.OutlineGold
	elseif kind == "quest" then
		badge.BackgroundColor3 = UiKit.Colors.Teal
		UiKit.addCorner(badge, 8)
		UiKit.addGradient(badge, UiKit.Colors.Teal, UiKit.Colors.TealDark, 90)
		UiKit.addStroke(badge, UiKit.Colors.Outline, 2)
		glyph.Text = "!"
		glyph.TextColor3 = UiKit.Colors.TextPrimary
		UiKit.addTextStroke(glyph, 1.2)
	elseif kind == "hull" then
		badge.BackgroundColor3 = UiKit.Colors.Emerald
		UiKit.addCorner(badge, 8)
		UiKit.addGradient(badge, UiKit.Colors.Emerald, UiKit.Colors.EmeraldDark, 90)
		UiKit.addStroke(badge, UiKit.Colors.Outline, 2)
		glyph.Text = "+"
		glyph.TextColor3 = UiKit.Colors.TextPrimary
		UiKit.addTextStroke(glyph, 1.2)
	elseif kind == "crew" then
		badge.BackgroundColor3 = UiKit.Colors.Amber
		UiKit.addCorner(badge, math.floor(s / 2))
		UiKit.addStroke(badge, UiKit.Colors.Outline, 2)
		glyph.Text = "C"
		glyph.TextColor3 = UiKit.Colors.Outline
	elseif kind == "skull" then
		badge.BackgroundColor3 = UiKit.Colors.Coral
		UiKit.addCorner(badge, math.floor(s / 2))
		UiKit.addStroke(badge, UiKit.Colors.Outline, 2)
		glyph.Text = "!"
		glyph.TextColor3 = UiKit.Colors.TextPrimary
		UiKit.addTextStroke(glyph, 1.2)
	else
		badge.BackgroundColor3 = UiKit.Colors.NavyLight
		UiKit.addCorner(badge, math.floor(s / 2))
		UiKit.addStroke(badge, UiKit.Colors.Gold, 2)
		glyph.Text = "N"
		glyph.TextColor3 = UiKit.Colors.TextGold
	end

	return badge
end

--- P1 stacked currency pill (top-left glanceable icon + outlined numeral).
function UiKit.createCurrencyPill(name: string, iconKind: "coin" | "quest" | "hull" | "crew"): (Frame, TextLabel)
	local pill = Instance.new("Frame")
	pill.Name = name
	pill.Size = UDim2.fromOffset(176, 40)
	pill.BackgroundColor3 = UiKit.Colors.NavyDark
	pill.BackgroundTransparency = 0.14
	pill.BorderSizePixel = 0
	pill.Active = false
	UiKit.addCorner(pill, 20)
	UiKit.addGradient(pill, UiKit.Colors.NavyLight, UiKit.Colors.NavyDark, 90)
	UiKit.addStroke(pill, UiKit.Colors.Outline, 2.5)
	UiKit.addTopHighlight(pill, 20)

	local icon = UiKit.createIconBadge(iconKind, 30)
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, 5, 0.5, 0)
	icon.Parent = pill

	local label = Instance.new("TextLabel")
	label.Name = "Value"
	label.BackgroundTransparency = 1
	label.Position = UDim2.fromOffset(42, 0)
	label.Size = UDim2.new(1, -50, 1, 0)
	label.Font = UiKit.Typography.Medium
	label.TextSize = 20
	label.TextColor3 = UiKit.Colors.TextGold
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = "—"
	label.Active = false
	UiKit.addTextStroke(label, 1.8)
	label.Parent = pill

	return pill, label
end

--- P6 toast notification with colored left-edge status accent bar.
function UiKit.createToast(text: string, accentColor: Color3, width: number?): Frame
	local w = width or 290
	local toast = Instance.new("Frame")
	toast.Name = "HudToast"
	toast.Size = UDim2.fromOffset(w, 44)
	toast.BackgroundColor3 = UiKit.Colors.NavyDark
	toast.BackgroundTransparency = 0.08
	toast.BorderSizePixel = 0
	toast.Active = false
	UiKit.addCorner(toast, 10)
	UiKit.addStroke(toast, UiKit.Colors.Outline, 2)

	local accent = Instance.new("Frame")
	accent.Name = "Accent"
	accent.Position = UDim2.fromOffset(3, 5)
	accent.Size = UDim2.new(0, 5, 1, -10)
	accent.BackgroundColor3 = accentColor
	accent.BorderSizePixel = 0
	accent.Active = false
	UiKit.addCorner(accent, 3)
	accent.Parent = toast

	local label = Instance.new("TextLabel")
	label.Name = "Message"
	label.BackgroundTransparency = 1
	label.Position = UDim2.fromOffset(14, 0)
	label.Size = UDim2.new(1, -20, 1, 0)
	label.Font = UiKit.Typography.Medium
	label.TextSize = 15
	label.TextColor3 = UiKit.Colors.TextPrimary
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.Text = text
	label.Active = false
	UiKit.addTextStroke(label, 1.3)
	label.Parent = toast

	return toast
end

--- P8 floating "+N" / "-N" delta popup drifting upward from an anchor GuiObject.
function UiKit.spawnFloatingNumber(parent: Instance, anchorPos: UDim2, text: string, color: Color3)
	local floater = Instance.new("TextLabel")
	floater.Name = "DeltaFloater"
	floater.AnchorPoint = Vector2.new(0.5, 0.5)
	floater.Position = anchorPos
	floater.Size = UDim2.fromOffset(120, 28)
	floater.BackgroundTransparency = 1
	floater.Font = UiKit.Typography.Bold
	floater.TextSize = 22
	floater.TextColor3 = color
	floater.Text = text
	floater.Active = false
	floater.ZIndex = 40
	UiKit.addTextStroke(floater, 2)
	floater.Parent = parent

	local scale = UiKit.ensureScale(floater)
	scale.Scale = 0.65

	local okPop, popTween = pcall(function()
		return TweenService:Create(
			scale,
			TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Scale = 1.15 }
		)
	end)
	if okPop and popTween ~= nil then
		popTween:Play()
	end

	local targetPos = UDim2.new(anchorPos.X.Scale, anchorPos.X.Offset, anchorPos.Y.Scale, anchorPos.Y.Offset - 38)
	local okMove, moveTween = pcall(function()
		return TweenService:Create(
			floater,
			TweenInfo.new(0.85, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Position = targetPos, TextTransparency = 1 }
		)
	end)
	if okMove and moveTween ~= nil then
		moveTween:Play()
	end

	task.delay(0.9, function()
		if floater.Parent ~= nil then
			floater:Destroy()
		end
	end)
end

--- P10 non-interactive bottom-center hull integrity readout bar.
function UiKit.createHullBar(name: string): (Frame, Frame, TextLabel)
	local bar = Instance.new("Frame")
	bar.Name = name
	bar.AnchorPoint = Vector2.new(0.5, 1)
	bar.Position = UDim2.new(0.5, 0, 1, -18)
	bar.Size = UDim2.fromOffset(240, 24)
	bar.BackgroundColor3 = UiKit.Colors.NavyDeep
	bar.BackgroundTransparency = 0.15
	bar.BorderSizePixel = 0
	bar.Active = false
	bar.Visible = false
	UiKit.addCorner(bar, 12)
	UiKit.addStroke(bar, UiKit.Colors.Outline, 2.5)

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Position = UDim2.fromOffset(3, 3)
	fill.Size = UDim2.new(1, -6, 1, -6)
	fill.BackgroundColor3 = UiKit.Colors.Emerald
	fill.BorderSizePixel = 0
	fill.Active = false
	UiKit.addCorner(fill, 9)
	UiKit.addGradient(fill, UiKit.Colors.Emerald, UiKit.Colors.EmeraldDark, 90)
	fill.Parent = bar

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = UiKit.Typography.Medium
	label.TextSize = 13
	label.TextColor3 = UiKit.Colors.TextPrimary
	label.Text = "HULL 100%"
	label.Active = false
	label.ZIndex = bar.ZIndex + 2
	UiKit.addTextStroke(label, 1.4)
	label.Parent = bar

	return bar, fill, label
end

--- Safe Sound builder using UiKit.Sounds entries.
function UiKit.buildSound(parent: Instance, name: string, spec: { Id: string, Volume: number, Speed: number }): Sound
	local sound = Instance.new("Sound")
	sound.Name = name
	sound.SoundId = spec.Id
	sound.Volume = spec.Volume
	sound.PlaybackSpeed = spec.Speed
	sound.Parent = parent
	return sound
end

return UiKit
