--!strict

local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.UITheme)
local GearModal = require(script.Parent.GearModal)
local IndexModal = require(script.Parent.IndexModal)
local RebirthModal = require(script.Parent.RebirthModal)
local SellModal = require(script.Parent.SellModal)
local ShakerModal = require(script.Parent.ShakerModal)
local ShopModal = require(script.Parent.ShopModal)
local palette = Theme.Palette

type Deps = {
	playerGui: PlayerGui,
	initial: Theme.Snapshot,
	requestUpgrade: () -> (),
	requestRebirth: () -> (),
	requestSell: (SellModal.Payload) -> (),
	requestShake: (ShakerModal.Payload) -> (),
	initialShakeEnabled: boolean,
	setShakeEnabled: (boolean) -> (),
}
type Modal = { root: Frame, close: TextButton, update: (Theme.Snapshot) -> () }

local HUDController = {}

local function layer(parent: Instance, name: string, depth: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundTransparency = 1
	frame.Active = false
	frame.ZIndex = depth
	frame.Parent = parent
	return frame
end

function HUDController.start(deps: Deps)
	local gui = Instance.new("ScreenGui")
	gui.Name = "BobaHUD"
	gui.ResetOnSpawn = false
	-- Core UI insets combine the hardware safe area and the Roblox topbar.
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = deps.playerGui

	local hud = layer(gui, "HUD", 1)
	local modalLayer = layer(gui, "Modals", 2)
	local messages = layer(gui, "Messages", 4)

	local menuArea = layer(gui, "MenuArea", 3)
	local menu = Instance.new("UIListLayout")
	menu.VerticalAlignment = Enum.VerticalAlignment.Center
	menu.SortOrder = Enum.SortOrder.LayoutOrder
	menu.Parent = menuArea

	local footer = layer(hud, "Footer", 1)
	footer.AnchorPoint = Vector2.new(0, 1)
	footer.Position = UDim2.new(0, 12, 1, -10)
	footer.Size = UDim2.new(1, -24, 0, 84)

	local stats = layer(footer, "Stats", 1)
	-- Keep the middle 40% clear for the native Backpack, including room for the outlines.
	stats.Size = UDim2.new(0.3, -8, 1, 0)
	local speedRow = layer(stats, "SpeedRow", 1)
	speedRow.Size = UDim2.new(1, 0, 0, 44)
	local speedLimit = Instance.new("UISizeConstraint")
	speedLimit.MaxSize = Vector2.new(132, 44)
	speedLimit.Parent = speedRow
	local speed = Theme.label(speedRow, "Speed 16", 22)
	speed.Size = UDim2.new(1, -48, 0, 43)
	speed.TextXAlignment = Enum.TextXAlignment.Left
	speed.TextColor3 = palette.speed
	Theme.fitText(speed, 22)
	local plus = Theme.button(speedRow, "+", palette.shop, 28)
	plus.AnchorPoint = Vector2.new(1, 0)
	plus.Position = UDim2.fromScale(1, 0)
	plus.Size = UDim2.fromOffset(Theme.MinTouchTarget, Theme.MinTouchTarget)

	local cash = Theme.label(stats, "$0", 29)
	cash.Position = UDim2.fromOffset(0, 44)
	cash.Size = UDim2.new(1, 0, 0, 24)
	cash.TextColor3 = palette.cash
	cash.TextXAlignment = Enum.TextXAlignment.Left
	Theme.fitText(cash, 29)
	local cashLimit = Instance.new("UISizeConstraint")
	cashLimit.MaxSize = Vector2.new(142, 29)
	cashLimit.Parent = cash
	local income = Theme.label(stats, "+$0/s", 17)
	income.Position = UDim2.fromOffset(0, 70)
	income.Size = UDim2.new(1, 0, 0, 16)
	income.TextColor3 = palette.cash
	income.TextXAlignment = Enum.TextXAlignment.Left
	Theme.fitText(income, 17)

	local rush = Theme.label(footer, "Rush Hour --:--", 17)
	rush.AnchorPoint = Vector2.new(1, 1)
	rush.Position = UDim2.fromScale(1, 1)
	rush.Size = UDim2.new(0.3, -8, 0, 44)
	rush.BackgroundColor3 = palette.body
	rush.BackgroundTransparency = 0
	Theme.round(rush, 14)
	Theme.outline(rush, 3)
	Theme.fitText(rush, 17)
	local rushLimit = Instance.new("UISizeConstraint")
	rushLimit.MaxSize = Vector2.new(170, 44)
	rushLimit.Parent = rush
	local inset = Instance.new("UIPadding")
	inset.PaddingLeft = UDim.new(0, 6)
	inset.PaddingRight = UDim.new(0, 6)
	inset.Parent = rush

	local banner = Theme.label(hud, "Cross the line and grab a Boba!", 30)
	banner.Name = "TutorialBanner"
	banner.AnchorPoint = Vector2.new(0.5, 0)
	banner.Size = UDim2.new(0.86, 0, 0, Theme.BannerHeight)
	banner.TextColor3 = palette.rebirth
	Theme.fitText(banner, 30)

	local toast = Theme.label(messages, "", 20)
	toast.Name = "Toast"
	toast.Active = false
	toast.Interactable = false
	toast.AnchorPoint = Vector2.new(0.5, 0)
	toast.Size = UDim2.new(0.68, 0, 0, Theme.ToastHeight)
	toast.BackgroundColor3 = palette.body
	toast.BackgroundTransparency = 0.06
	toast.TextWrapped = true
	Theme.fitText(toast, 20)
	toast.Visible = false
	Theme.round(toast, 10)
	Theme.outline(toast, 3)
	local toastLimit = Instance.new("UISizeConstraint")
	toastLimit.MaxSize = Vector2.new(440, Theme.ToastHeight)
	toastLimit.Parent = toast
	local toastGeneration = 0

	local gearShop = GearModal.create(modalLayer)
	local speedShop = ShopModal.create(modalLayer, deps.requestUpgrade)
	local sell = SellModal.create(modalLayer, deps.requestSell)
	local shaker = ShakerModal.create(modalLayer, deps.requestShake)
	local shopRoot, _, shopContent, shopClose = Theme.modal(modalLayer, "ROBU\u{58} SHOP", palette.shop, 400, 244)
	local shopHeading = Theme.label(shopContent, "COMING SOON!", 30)
	shopHeading.Size = UDim2.new(1, 0, 0, 38)
	local shopMessage =
		Theme.label(shopContent, "Special Robu\u{78} items, boosts & perks are brewing! Come back soon.", 22)
	shopMessage.Position = UDim2.fromOffset(0, 42)
	shopMessage.Size = UDim2.new(1, 0, 0, 54)
	shopMessage.TextWrapped = true
	Theme.fitText(shopMessage, 22)
	local shopDismiss = Theme.button(shopContent, "Close", palette.shop, 22)
	shopDismiss.AnchorPoint = Vector2.new(0.5, 0)
	shopDismiss.Position = UDim2.new(0.5, 0, 0, 106)
	shopDismiss.Size = UDim2.fromOffset(144, Theme.MinTouchTarget)
	local shop: Modal = { root = shopRoot, close = shopClose, update = function() end }
	local indexModal = IndexModal.create(modalLayer)
	local rebirth = RebirthModal.create(modalLayer, deps.requestRebirth)
	local codesRoot, _, codesContent, codesClose = Theme.modal(modalLayer, "Codes", palette.codes, 340, 156)
	local codesMessage = Theme.label(codesContent, "Codes coming soon!", 26)
	codesMessage.Size = UDim2.new(1, 0, 0, 56)
	Theme.fitText(codesMessage, 26)
	local codes: Modal = { root = codesRoot, close = codesClose, update = function() end }
	local settingsRoot, _, settingsContent, settingsClose =
		Theme.modal(modalLayer, "Settings", palette.settings, 340, 156)
	local toggleRows = Instance.new("UIListLayout")
	toggleRows.SortOrder = Enum.SortOrder.LayoutOrder
	toggleRows.Padding = UDim.new(0, 8)
	toggleRows.Parent = settingsContent
	local shakeToggle = Theme.button(settingsContent, "", palette.settings, 24)
	shakeToggle.Size = UDim2.new(1, 0, 0, 48)
	shakeToggle.LayoutOrder = 1
	Theme.fitText(shakeToggle, 24)
	local shakeEnabled = deps.initialShakeEnabled
	local function setShakeEnabled(enabled: boolean)
		shakeEnabled = enabled
		shakeToggle.Text = if enabled then "Camera Shake: ON" else "Camera Shake: OFF"
	end
	setShakeEnabled(shakeEnabled)
	shakeToggle.Activated:Connect(function()
		setShakeEnabled(not shakeEnabled)
		deps.setShakeEnabled(shakeEnabled)
	end)
	local settings: Modal = { root = settingsRoot, close = settingsClose, update = function() end }
	local active: Modal? = nil
	local snapshot = deps.initial
	local known: Theme.Discoveries = {}
	local receivedState = false
	local unread = 0
	local badge: TextLabel? = nil
	local rushEndsAt: number? = nil
	local menuButtons: { TextButton } = {}

	local chaseClearance = 0
	local function layout()
		local size = hud.AbsoluteSize
		local phone = Theme.isPhone(size)
		local portrait = phone and size.X < Theme.PhoneWidth
		local touch = UserInputService.TouchEnabled
		local controlBottom = if touch
			then math.max(Theme.thumbstickHeight(size), Theme.JumpZone.height, Theme.BackpackZone.height) + 8
			else 10
		footer.Position = UDim2.new(0, 12, 1, -controlBottom)
		stats.Size = if phone then UDim2.fromOffset(if portrait then 112 else 132, 84) else UDim2.new(0.3, -8, 1, 0)
		rush.Size = if phone then UDim2.fromOffset(if portrait then 108 else 128, 44) else UDim2.new(0.3, -8, 0, 44)
		local bannerHeight = if phone and not portrait then 24 else Theme.BannerHeight
		local toastHeight = if phone and not portrait then 29 else Theme.ToastHeight
		local messageWidth = if phone and not portrait then math.min(410, size.X - 304) else size.X - 24
		banner.Size = if phone
			then UDim2.fromOffset(messageWidth, bannerHeight)
			elseif touch then UDim2.fromOffset(math.min(size.X * 0.86, size.X - 240), bannerHeight)
			else UDim2.new(0.86, 0, 0, bannerHeight)
		toast.Size = if phone then UDim2.fromOffset(messageWidth, toastHeight) else UDim2.new(0.68, 0, 0, toastHeight)
		local menuTop = if portrait then chaseClearance + 7 else 7
		menuArea.Position = if phone then UDim2.fromOffset(10, menuTop) else UDim2.fromOffset(12, 12)
		menuArea.Size = if phone
			then UDim2.new(1, -20, 0, 48)
			elseif touch then UDim2.fromOffset(
				100,
				math.max(248, size.Y - controlBottom - footer.Size.Y.Offset - 20)
			)
			else UDim2.new(0, 100, 1, -107)
		menu.Parent = if phone then nil else menuArea
		menu.Padding = UDim.new(0, 7)
		for index, button in menuButtons do
			if phone then
				local buttonWidth = if portrait then math.floor((size.X - 52) / 5) else 62
				local step = buttonWidth + 8
				local x = if portrait or index <= 3
					then (index - 1) * step
					else size.X - 20 - buttonWidth - (5 - index) * step
				button.Position = UDim2.fromOffset(x, 0)
				button.Size = UDim2.fromOffset(buttonWidth, 48)
			else
				button.Position = UDim2.fromOffset(0, 0)
				button.Size = UDim2.fromOffset(100, 44)
			end
		end
		local messageTop = if portrait
			then chaseClearance + 62
			elseif phone then math.max(chaseClearance, 56)
			else chaseClearance
		banner.Position = UDim2.new(0.5, 0, 0, messageTop + 3)
		local toastTop = if banner.Visible then 3 + bannerHeight + Theme.MessageGap else Theme.MessageGap
		toast.Position = if phone
				and not portrait
				and active
			then UDim2.new(0.5, 0, 1, -toastHeight - 8)
			else UDim2.new(0.5, 0, 0, messageTop + toastTop)
		local modalTop = if portrait then messageTop + toastTop + toastHeight + 2 elseif phone then 56 else 0
		modalLayer.Position = UDim2.fromOffset(0, modalTop)
		modalLayer.Size = UDim2.new(1, 0, 1, -modalTop)
	end
	hud:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	local insetChanged = GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(layout)

	local function updateBadge()
		if badge then
			badge.Visible = unread > 0
			badge.Text = tostring(unread)
		end
	end

	local function closeModal()
		if active then
			active.root.Visible = false
			if active == shaker then
				shaker.clearSelection()
			end
			active = nil
			layout()
		end
	end

	local modals: { [string]: Modal } = {}
	local function openModal(key: string): boolean
		local modal = modals[key]
		if not modal then
			return false
		end
		if active == modal then
			return true
		end
		closeModal()
		active = modal
		layout()
		if modal == indexModal then
			unread = 0
			updateBadge()
		end
		modal.update(snapshot)
		modal.root.Visible = true
		return true
	end

	local function bindModal(label: string, order: number, color: Color3, modal: Modal): TextButton
		modals[label] = modal
		local button = Theme.button(menuArea, label, color, 21)
		Theme.fitText(button, 21)
		button.LayoutOrder = order
		table.insert(menuButtons, button)
		button.Activated:Connect(function()
			if active == modal then
				closeModal()
			else
				openModal(label)
			end
		end)
		modal.close.Activated:Connect(closeModal)
		return button
	end

	bindModal("Shop", 1, palette.shop, shop)
	badge = Theme.badge(bindModal("Index", 2, palette.index, indexModal))
	bindModal("Rebirth", 3, palette.rebirth, rebirth)
	bindModal("Codes", 4, palette.codes, codes)
	bindModal("Settings", 5, palette.settings, settings)
	shopDismiss.Activated:Connect(closeModal)
	modals.GearShop = gearShop
	gearShop.close.Activated:Connect(closeModal)
	modals.SpeedShop = speedShop
	speedShop.close.Activated:Connect(closeModal)
	modals.Sell = sell
	sell.close.Activated:Connect(closeModal)
	modals.Shaker = shaker
	shaker.close.Activated:Connect(closeModal)
	plus.Activated:Connect(function()
		openModal("SpeedShop")
	end)

	local escape = UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not gameProcessed and input.KeyCode == Enum.KeyCode.Escape then
			closeModal()
		end
	end)
	local function updateRush()
		local deadline = rushEndsAt
		local remaining = if deadline then deadline - Workspace:GetServerTimeNow() else nil
		rush.Text = if remaining == nil
			then "Rush Hour --:--"
			elseif remaining <= 0 then "Rush Hour!"
			else "Rush Hour in " .. Theme.time(remaining)
		rush.BackgroundColor3 = if remaining and remaining <= 0 then palette.red else palette.body
	end
	local elapsed = 0
	local clock = RunService.Heartbeat:Connect(function(dt)
		elapsed += dt
		if elapsed >= 0.25 and rushEndsAt then
			elapsed = 0
			updateRush()
		end
	end)
	gui.Destroying:Connect(function()
		escape:Disconnect()
		clock:Disconnect()
		insetChanged:Disconnect()
		menu:Destroy()
		toastGeneration += 1
	end)

	local function render(state: Theme.Snapshot)
		speed.Text = string.format("Speed %g", state.walkSpeed)
		cash.Text = Theme.money(state.cash)
		income.Text = "+" .. Theme.money(state.cashPerSecond) .. "/s"
		banner.Visible = not state.tutorialDone
		banner.Text = if state.tutorialStep == "return"
			then "Place on an empty pedestal in YOUR CAFE!"
			else "Cross the line and grab a Boba!"
		layout()
		rushEndsAt = state.rushHourEndsAt
		if not rushEndsAt and state.rushHourRemaining then
			rushEndsAt = Workspace:GetServerTimeNow() + state.rushHourRemaining
		end
		updateRush()
	end
	render(snapshot)

	return {
		destroy = function()
			gui:Destroy()
		end,
		openModal = openModal,
		setChaseClearance = function(pixels: number)
			chaseClearance = pixels
			layout()
		end,
		setShakeEnabled = setShakeEnabled,
		update = function(state: Theme.Snapshot)
			snapshot = state
			for mutation, group in state.index do
				local seen = known[mutation] or {}
				known[mutation] = seen
				for id in group do
					if not seen[id] then
						seen[id] = true
						if receivedState and active ~= indexModal then
							unread += 1
						end
					end
				end
			end
			receivedState = true
			updateBadge()
			render(state)
			if active then
				active.update(state)
			end
		end,
		showToast = function(message: string)
			toastGeneration += 1
			local generation = toastGeneration
			toast.Text = message
			toast.Visible = true
			task.delay(3, function()
				if generation == toastGeneration then
					toast.Visible = false
				end
			end)
		end,
	}
end

return HUDController
