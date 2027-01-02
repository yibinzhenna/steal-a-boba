--!strict

export type Discoveries = { [string]: { [string]: boolean } }
export type CarriedBoba = { bobaId: string, mutation: string, effect: string? }
export type PedestalBoba = CarriedBoba & { slot: number }
export type OwnedBoba = CarriedBoba & {
	uid: number,
	level: number,
	xp: number,
	xpToNext: number,
	sellPrice: number,
	incomePerSec: number,
}
export type EquippedBoba = OwnedBoba & { slot: number }
export type SettingKey = "cameraShake" | "gearVisible" | "soundEnabled"
export type Settings = { cameraShake: boolean, gearVisible: boolean, soundEnabled: boolean }
export type SettingPayload = { key: SettingKey, value: boolean }

export type OfflineEarnings = { secondsAway: number, amount: number }

export type RebirthKeptBoba = CarriedBoba & { uid: number, level: number, income: number }
export type RebirthNextTier = {
	tier: number,
	cashMultiplier: number,
	unlockedSpeedLevels: { number },
	unlockedShoes: { string },
}
export type RebirthPreview = {
	keptBobas: { RebirthKeptBoba },
	cost: number?,
	nextTier: RebirthNextTier?,
	resets: { string },
	unavailable: boolean,
}

export type Snapshot = {
	secondFloor: boolean,
	secondFloorCost: number,
	maxSlot: number,
	ownedDecorations: { [string]: boolean },
	displayedDecorations: { string },
	decorationSlots: number,
	decorationBonus: number,
	offlineEarnings: OfflineEarnings?,
	cash: number,
	cashPerSecond: number,
	isRushHour: boolean,
	activeEvent: string?,
	eventRemaining: number,
	speedLevel: number,
	walkSpeed: number,
	rebirthTier: number,
	tutorialDone: boolean,
	carrying: boolean,
	carriedBoba: CarriedBoba?,
	tutorialStep: "grab" | "return",
	index: Discoveries,
	completedIndexSets: { string },
	indexIncomeBonus: number,
	baseId: string?,
	baseIndex: number?,
	pedestals: { [number]: boolean },
	pedestalBobas: { PedestalBoba },
	equippedBobas: { EquippedBoba },
	storage: { OwnedBoba },
	storageCap: number,
	unlockedSlots: number,
	unlockedZone: number,
	trapCharges: number,
	ownedGear: { [string]: boolean },
	equippedShoe: string?,
	settings: Settings,
	rebirthPreview: RebirthPreview?,
}

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local Theme = {}

function Theme.samePedestalBobas(previous: { PedestalBoba }?, current: { PedestalBoba }): boolean
	if not previous or #previous ~= #current then
		return false
	end

	-- State normalization sorts pedestal Bobas by slot.
	for index, boba in current do
		local old = previous[index]
		if
			old.slot ~= boba.slot
			or old.bobaId ~= boba.bobaId
			or old.mutation ~= boba.mutation
			or old.effect ~= boba.effect
		then
			return false
		end
	end
	return true
end

local rgb = Color3.fromRGB
Theme.Palette = table.freeze({
	outline = rgb(12, 14, 23),
	shop = rgb(74, 205, 65),
	index = rgb(64, 176, 251),
	inventory = rgb(20, 167, 151),
	rebirth = rgb(255, 190, 53),
	codes = rgb(93, 112, 147),
	settings = rgb(113, 82, 170),
	cash = rgb(109, 247, 110),
	speed = rgb(241, 246, 255),
	body = rgb(33, 43, 64),
	tile = rgb(59, 73, 101),
	dark = rgb(23, 31, 48),
	muted = rgb(113, 127, 152),
	warning = rgb(255, 172, 81),
	red = rgb(240, 64, 72),
})
Theme.Font = (Enum.Font :: any).FredokaOne or Enum.Font.GothamBlack
Theme.MinTouchTarget = 44
Theme.PhoneWidth = 550
Theme.PhoneHeight = 480
Theme.MenuColumns = 2
Theme.MenuButtonWidth = 108
Theme.MenuButtonHeight = 45
Theme.MenuTouchButtonHeight = 52
Theme.MenuRowHeight = 48
Theme.MenuGap = 8
Theme.MenuLeft = 12
Theme.MenuSideGap = 17
Theme.BannerHeight = 35
Theme.ToastHeight = 38
Theme.MessageGap = 7
Theme.WelcomePopupGap = 5
Theme.JumpZone = table.freeze({ width = 112, height = 112 })
Theme.ThumbstickZone = table.freeze({ widthFraction = 0.4, portraitHeight = 210, landscapeHeight = 126 })
Theme.BackpackZone = table.freeze({ widthFraction = 0.4, height = 86 })

function Theme.isPhone(size: Vector2): boolean
	return size.X < Theme.PhoneWidth or size.Y < Theme.PhoneHeight
end

function Theme.thumbstickHeight(size: Vector2): number
	return if size.X < Theme.PhoneWidth
		then Theme.ThumbstickZone.portraitHeight
		else Theme.ThumbstickZone.landscapeHeight
end

Theme.Gear = table.freeze({
	table.freeze({ id = "BobaStrawBat", name = "Boba Straw Bat" }),
	table.freeze({ id = "TapiocaTrap", name = "Tapioca Trap" }),
})

function Theme.formatSpeed(speed: number): string
	local formatted = string.format("%.2f", speed)
	return (formatted:gsub("0+$", ""):gsub("%.$", ""))
end

function Theme.money(amount: number): string
	local suffixes = { "K", "M", "B", "T", "Qa", "Qi" }
	local magnitude = math.abs(amount)
	local sign = if amount < 0 then "-" else ""
	if magnitude < 1000 then
		return sign .. "$" .. tostring(math.floor(magnitude))
	end
	for index, suffix in suffixes do
		local scaled = magnitude / (1000 ^ index)
		if scaled < 999.95 or index == #suffixes then
			local formatted = if scaled < 1000 then string.format("%.1f", scaled) else string.format("%.1e", scaled)
			return sign .. "$" .. string.gsub(formatted, "%.0$", "") .. suffix
		end
	end
	return "$0"
end

function Theme.round(gui: GuiObject, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = gui
end

function Theme.outline(gui: GuiObject, thickness: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = Theme.Palette.outline
	stroke.Thickness = thickness
	stroke.Parent = gui
	return stroke
end

function Theme.gloss(gui: GuiObject)
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)),
		ColorSequenceKeypoint.new(0.47, rgb(248, 248, 248)),
		ColorSequenceKeypoint.new(0.5, rgb(224, 224, 224)),
		ColorSequenceKeypoint.new(1, rgb(181, 185, 200)),
	})
	gradient.Parent = gui
end

local function textStyle(object: TextLabel | TextButton | TextBox, text: string, size: number)
	local gui = object :: any
	gui.Font = Theme.Font
	gui.Text = text
	gui.TextSize = size
	gui.TextColor3 = Color3.new(1, 1, 1)
	gui.TextStrokeColor3 = Theme.Palette.outline
	gui.TextStrokeTransparency = 0
end

function Theme.label(parent: Instance, text: string, size: number): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	textStyle(label, text, size)
	label.Parent = parent
	return label
end

function Theme.fitText(gui: TextLabel | TextButton | TextBox, maxSize: number): UITextSizeConstraint
	(gui :: any).TextScaled = true
	local limit = Instance.new("UITextSizeConstraint")
	limit.MinTextSize = 12
	limit.MaxTextSize = maxSize
	limit.Parent = gui
	return limit
end

function Theme.searchBox(parent: Instance): TextBox
	local box = Instance.new("TextBox")
	textStyle(box, "", 22)
	box.Name = "Search"
	box.PlaceholderText = "Search..."
	box.PlaceholderColor3 = rgb(194, 208, 228)
	box.ClearTextOnFocus = false
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.BackgroundColor3 = Theme.Palette.dark
	Theme.round(box, 10)
	Theme.outline(box, 3)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 12)
	padding.PaddingRight = UDim.new(0, 12)
	padding.Parent = box
	box.Parent = parent
	return box
end

function Theme.panel(parent: Instance, name: string, color: Color3, radius: number, thickness: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundColor3 = color
	Theme.round(frame, radius)
	Theme.outline(frame, thickness)
	frame.Parent = parent
	return frame
end

function Theme.scrollList(parent: Instance, name: string, color: Color3): ScrollingFrame
	local list = Instance.new("ScrollingFrame")
	list.Name = name
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.CanvasSize = UDim2.fromOffset(0, 0)
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.ScrollingDirection = Enum.ScrollingDirection.Y
	list.ScrollBarThickness = 6
	list.ScrollBarImageColor3 = color

	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 7)
	layout.Parent = list
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 4)
	padding.PaddingBottom = UDim.new(0, 4)
	padding.PaddingLeft = UDim.new(0, 4)
	padding.PaddingRight = UDim.new(0, 10)
	padding.Parent = list
	list.Parent = parent
	return list
end

function Theme.mutationBadge(parent: Instance, text: string, color: Color3): TextLabel
	local badge = Theme.label(parent, text, 15)
	badge.Size = UDim2.fromOffset(88, 26)
	badge.BackgroundColor3 = color
	badge.BackgroundTransparency = 0
	Theme.round(badge, 8)
	Theme.outline(badge, 2)
	Theme.fitText(badge, 15)
	return badge
end

local buttonClickHandler: (() -> ())? = nil

function Theme.setButtonClickHandler(handler: (() -> ())?)
	buttonClickHandler = handler
end

function Theme.button(parent: Instance, text: string, color: Color3, textSize: number): TextButton
	local button = Instance.new("TextButton")
	button.AutoButtonColor = false
	button.BackgroundColor3 = color
	textStyle(button, text, textSize)
	Theme.round(button, 11)
	Theme.outline(button, 4)
	Theme.gloss(button)

	local scale = Instance.new("UIScale")
	scale.Parent = button
	local tween: Tween? = nil
	local hovered = false
	local pressed = false
	local function animate()
		if tween then
			tween:Cancel()
			tween:Destroy()
		end
		local target = if not button.Interactable
			then 1
			elseif pressed then 0.94
			elseif hovered and not UserInputService.TouchEnabled then 1.035
			else 1
		local nextTween = TweenService:Create(scale, TweenInfo.new(0.12, Enum.EasingStyle.Quad), { Scale = target })
		tween = nextTween
		nextTween:Play()
	end
	button.MouseEnter:Connect(function()
		hovered = true
		animate()
	end)
	button.MouseLeave:Connect(function()
		hovered = false
		pressed = false
		animate()
	end)
	button.InputBegan:Connect(function(input)
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			pressed = true
			animate()
		end
	end)
	button.InputEnded:Connect(function(input)
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			pressed = false
			animate()
		end
	end)
	button:GetPropertyChangedSignal("Interactable"):Connect(animate)
	local click: RBXScriptConnection? = nil
	if buttonClickHandler then
		click = button.Activated:Connect(function()
			if button.Interactable and buttonClickHandler then
				buttonClickHandler()
			end
		end)
	end
	button.Destroying:Connect(function()
		if click then
			click:Disconnect()
		end
		if tween then
			tween:Destroy()
		end
	end)
	button.Parent = parent
	return button
end

function Theme.menuButton(
	parent: Instance,
	text: string,
	color: Color3,
	textSize: number,
	faceSize: number?
): TextButton
	local button = Theme.button(parent, text, color, textSize)
	assert(button:FindFirstChildWhichIsA("UIGradient")):Destroy()
	assert(button:FindFirstChildWhichIsA("UICorner")):Destroy()
	assert(button:FindFirstChildWhichIsA("UIStroke")):Destroy()

	local face: GuiObject = button
	if faceSize then
		button.BackgroundTransparency = 1
		button.TextTransparency = 1
		button.TextStrokeTransparency = 1
		local label = Theme.label(button, text, textSize)
		label.Name = "ButtonFace"
		label.AnchorPoint = Vector2.new(0.5, 0.5)
		label.Position = UDim2.fromScale(0.5, 0.5)
		label.Size = UDim2.fromOffset(faceSize, faceSize)
		label.Active = false
		label.Interactable = false
		face = label
	end
	face.BackgroundColor3 = color
	face.BackgroundTransparency = 0
	face.BorderSizePixel = 0
	Theme.round(face, 4)
	Theme.outline(face, 3)

	local edge = Instance.new("Frame")
	edge.Name = "InnerEdge"
	edge.Position = UDim2.fromOffset(2, 2)
	edge.Size = UDim2.new(1, -4, 1, -4)
	edge.BackgroundTransparency = 1
	edge.Active = false
	edge.Interactable = false
	Theme.round(edge, 2)
	Theme.outline(edge, 1).Color = color:Lerp(Color3.new(1, 1, 1), 0.45)
	edge.Parent = face

	local lip = Instance.new("Frame")
	lip.Name = "BottomLip"
	lip.Position = UDim2.new(0, 2, 1, -4)
	lip.Size = UDim2.new(1, -4, 0, 3)
	lip.BorderSizePixel = 0
	lip.BackgroundColor3 = color:Lerp(Theme.Palette.outline, 0.32)
	lip.Active = false
	lip.Interactable = false
	Theme.round(lip, 1)
	lip.Parent = face
	return button
end

function Theme.badge(button: TextButton): TextLabel
	local badge = Theme.label(button, "", 15)
	badge.AnchorPoint = Vector2.new(1, 0)
	badge.Position = UDim2.new(1, 9, 0, -6)
	badge.Size = UDim2.fromOffset(26, 26)
	badge.BackgroundColor3 = Theme.Palette.red
	badge.BackgroundTransparency = 0
	badge.Visible = false
	badge.ZIndex = button.ZIndex + 1
	Theme.round(badge, 13)
	Theme.outline(badge, 2)
	return badge
end

function Theme.progress(parent: Instance, color: Color3, textSize: number): (Frame, Frame, TextLabel)
	local track = Theme.panel(parent, "Progress", Theme.Palette.dark, 11, 3)
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = color
	fill.Size = UDim2.fromScale(0, 1)
	Theme.round(fill, 10)
	Theme.gloss(fill)
	fill.Parent = track
	local label = Theme.label(track, "", textSize)
	label.Size = UDim2.fromScale(1, 1)
	label.ZIndex = track.ZIndex + 1
	return track, fill, label
end

local function modalHeader(body: Frame, title: string, color: Color3): (Frame, TextButton)
	local header = Theme.panel(body, "Header", color, 15, 4)
	header.Size = UDim2.new(1, 0, 0, 66)
	Theme.gloss(header)

	local sheen = Instance.new("Frame")
	sheen.Name = "Sheen"
	sheen.Size = UDim2.fromScale(1, 1)
	sheen.BackgroundColor3 = Color3.new(1, 1, 1)
	sheen.ClipsDescendants = true
	Theme.round(sheen, 15)
	sheen.Parent = header
	local light = Instance.new("UIGradient")
	light.Rotation = 26
	light.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.42, 1),
		NumberSequenceKeypoint.new(0.49, 0.72),
		NumberSequenceKeypoint.new(0.56, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	light.Offset = Vector2.new(-1, 0)
	light.Parent = sheen

	local heading = Theme.label(header, title, 34)
	heading.Position = UDim2.fromOffset(18, 0)
	heading.Size = UDim2.new(1, -100, 1, 0)
	heading.TextXAlignment = Enum.TextXAlignment.Left
	Theme.fitText(heading, 34)
	local close = Theme.button(header, "X", Theme.Palette.red, 26)
	close.AnchorPoint = Vector2.new(1, 0.5)
	close.Position = UDim2.new(1, -7, 0.5, 0)
	close.Size = UDim2.fromOffset(62, 55)

	local sweep = TweenService:Create(
		light,
		TweenInfo.new(1.7, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1, false, 2.5),
		{ Offset = Vector2.new(1, 0) }
	)
	local overlay = body.Parent :: Frame
	overlay:GetPropertyChangedSignal("Visible"):Connect(function()
		if overlay.Visible then
			light.Offset = Vector2.new(-1, 0)
			sweep:Play()
		else
			sweep:Cancel()
		end
	end)
	overlay.Destroying:Connect(function()
		sweep:Destroy()
	end)
	return header, close
end

function Theme.modal(
	parent: Instance,
	title: string,
	color: Color3,
	width: number,
	height: number
): (Frame, Frame, ScrollingFrame, TextButton)
	local root = Instance.new("Frame")
	root.Name = title .. "Modal"
	root.Size = UDim2.fromScale(1, 1)
	root.BackgroundTransparency = 1
	root.Active = false
	root.Visible = false
	root:SetAttribute("PreferredWidth", width)
	root.Parent = parent

	local body = Theme.panel(root, "Body", Theme.Palette.body, 15, 4)
	body.AnchorPoint = Vector2.new(0.5, 0.5)
	body.Position = UDim2.fromScale(0.5, 0.5)
	body.Size = UDim2.fromOffset(width, height)
	body.BackgroundTransparency = 0.08
	local header, close = modalHeader(body, title, color)
	local content = Instance.new("ScrollingFrame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.CanvasSize = UDim2.fromOffset(0, 0)
	content.AutomaticCanvasSize = Enum.AutomaticSize.Y
	content.ScrollingDirection = Enum.ScrollingDirection.Y
	content.ScrollBarThickness = 6
	content.VerticalScrollBarInset = Enum.ScrollBarInset.Always
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 4)
	padding.PaddingRight = UDim.new(0, 4)
	padding.PaddingTop = UDim.new(0, 4)
	padding.PaddingBottom = UDim.new(0, 4)
	padding.Parent = content
	content.Parent = body

	local preferredHeight = height
	local wasPhone: boolean? = nil
	local function resize()
		local available = root.AbsoluteSize
		local phone = Theme.isPhone(available)
		if phone ~= wasPhone then
			content.CanvasPosition = Vector2.zero
			wasPhone = phone
		end
		local gutter = parent:GetAttribute("MenuGutter")
		local left = if type(gutter) == "number" then gutter else 8
		local headerHeight = if phone then 52 else 66
		local bodyWidth = math.max(1, math.min(width, available.X - left - 8))
		local targetHeight = if phone then math.max(preferredHeight, headerHeight + 10 + 150) else preferredHeight
		local bodyHeight = math.max(1, math.min(targetHeight, available.Y - (if phone then 8 else 12)))
		-- Leave room for the outlines inside the scrolling window.
		content.Position = UDim2.fromOffset(if phone then 10 else 16, headerHeight + (if phone then 5 else 6))
		content.Size = UDim2.new(1, if phone then -20 else -32, 1, -headerHeight - (if phone then 10 else 12))
		header.Size = UDim2.new(1, 0, 0, headerHeight)
		close.Size = if phone then UDim2.fromOffset(48, 46) else UDim2.fromOffset(62, 55)
		body.Size = UDim2.fromOffset(bodyWidth, bodyHeight)
		body.Position = UDim2.fromOffset(math.max(available.X / 2, left + bodyWidth / 2), available.Y / 2)
	end
	root:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	parent:GetAttributeChangedSignal("MenuGutter"):Connect(resize)
	root:GetAttributeChangedSignal("PreferredHeight"):Connect(function()
		local value = root:GetAttribute("PreferredHeight")
		preferredHeight = if type(value) == "number" then value else height
		resize()
	end)
	resize()
	return root, header, content, close
end

function Theme.bobaViewport(parent: Instance, assetName: string, silhouette: boolean): ViewportFrame?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local bobas = assets and assets:FindFirstChild("Bobas")
	local source = bobas and bobas:FindFirstChild(assetName)
	if not source or not source:IsA("Model") or not source:FindFirstChildWhichIsA("BasePart", true) then
		return nil
	end
	local clone = source:Clone()
	if not clone then
		return nil
	end
	for _, child in clone:GetDescendants() do
		if child:IsA("LuaSourceContainer") or child:IsA("LayerCollector") then
			child:Destroy()
		elseif silhouette then
			if child:IsA("Decal") or child:IsA("SurfaceAppearance") then
				child:Destroy()
			elseif child:IsA("BasePart") then
				child.Color = Theme.Palette.outline
				child.Material = Enum.Material.SmoothPlastic
				child.Reflectance = 0
				child.Transparency = 0
				if child:IsA("MeshPart") then
					child.TextureID = ""
				end
			elseif child:IsA("SpecialMesh") then
				child.TextureId = ""
			end
		end
	end
	local frame = Instance.new("ViewportFrame")
	frame.BackgroundTransparency = 1
	frame.Ambient = rgb(200, 200, 200)
	frame.LightDirection = Vector3.new(-1, -1, -1)
	clone.Parent = frame
	local bounds, size = clone:GetBoundingBox()
	local direction = Vector3.new(0.62, 0.33, 1).Unit
	local camera = Instance.new("Camera")
	camera.FieldOfView = 35
	camera.CFrame = CFrame.lookAt(bounds.Position + direction * size.Magnitude * 1.55, bounds.Position)
	camera.Parent = frame
	frame.CurrentCamera = camera
	frame.Parent = parent
	return frame
end

return Theme
