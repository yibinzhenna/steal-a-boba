--!strict

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.UITheme)
local IndexModal = require(script.Parent.IndexModal)
local RebirthModal = require(script.Parent.RebirthModal)
local ShopModal = require(script.Parent.ShopModal)
local palette = Theme.Palette

type Deps = {
	playerGui: PlayerGui,
	initial: Theme.Snapshot,
	requestUpgrade: () -> (),
	requestRebirth: () -> (),
}
type Modal = { root: Frame, close: TextButton, update: (Theme.Snapshot) -> () }

local HUDController = {}

local function layer(parent: Instance, name: string, depth: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundTransparency = 1
	frame.ZIndex = depth
	frame.Parent = parent
	return frame
end

function HUDController.start(deps: Deps)
	local gui = Instance.new("ScreenGui")
	gui.Name = "BobaHUD"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = deps.playerGui

	local hud = layer(gui, "HUD", 1)
	local modalLayer = layer(gui, "Modals", 2)
	local messages = layer(gui, "Messages", 4)

	local menuArea = layer(gui, "MenuArea", 3)
	local menu = Instance.new("UIListLayout")
	menu.VerticalAlignment = Enum.VerticalAlignment.Center
	menu.SortOrder = Enum.SortOrder.LayoutOrder
	menu.Padding = UDim.new(0, 7)
	menu.Parent = menuArea

	local footer = layer(hud, "Footer", 1)
	footer.AnchorPoint = Vector2.new(0, 1)
	footer.Position = UDim2.new(0, 12, 1, -10)
	footer.Size = UDim2.new(1, -24, 0, 84)

	local stats = layer(footer, "Stats", 1)
	stats.Size = UDim2.new(0.31, -4, 1, 0)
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
	plus.Size = UDim2.fromOffset(44, 44)
	plus.Activated:Connect(deps.requestUpgrade)

	local cash = Theme.label(stats, "$0", 29)
	cash.Position = UDim2.fromOffset(0, 44)
	cash.Size = UDim2.new(0.62, 0, 0, 24)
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

	local hotbar = layer(footer, "Hotbar", 1)
	hotbar.AnchorPoint = Vector2.new(0.5, 1)
	hotbar.Position = UDim2.fromScale(0.5, 1)
	hotbar.Size = UDim2.new(0.36, 0, 0, 48)
	local hotbarLimit = Instance.new("UISizeConstraint")
	hotbarLimit.MaxSize = Vector2.new(272, 48)
	hotbarLimit.Parent = hotbar
	local slots: { [string]: { frame: Frame, text: TextLabel } } = {}
	for index, gear in Theme.Gear do
		local slot = Theme.panel(hotbar, "Slot" .. index, palette.body, 11, 3)
		slot.Position = UDim2.new((index - 1) * 0.5, if index == 1 then 0 else 4, 0, 0)
		slot.Size = UDim2.new(0.5, -4, 1, 0)
		local key = Theme.label(slot, tostring(index), 17)
		key.Position = UDim2.fromOffset(3, 2)
		key.Size = UDim2.fromOffset(17, 19)
		key.TextColor3 = palette.index
		local name = Theme.label(slot, gear.name, 17)
		name.Position = UDim2.fromOffset(23, 2)
		name.Size = UDim2.new(1, -27, 1, -4)
		name.TextWrapped = true
		Theme.fitText(name, 17)
		slots[gear.id] = { frame = slot, text = name }
	end

	local rush = Theme.label(footer, "Rush Hour --:--", 17)
	rush.AnchorPoint = Vector2.new(1, 1)
	rush.Position = UDim2.fromScale(1, 1)
	rush.Size = UDim2.new(0.29, 0, 0, 44)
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
	toast.AnchorPoint = Vector2.new(0.5, 0)
	toast.Size = UDim2.new(0.68, 0, 0, Theme.ToastHeight)
	toast.BackgroundColor3 = palette.body
	toast.BackgroundTransparency = 0.06
	toast.TextTruncate = Enum.TextTruncate.AtEnd
	toast.Visible = false
	Theme.round(toast, 10)
	Theme.outline(toast, 3)
	local toastLimit = Instance.new("UISizeConstraint")
	toastLimit.MaxSize = Vector2.new(440, Theme.ToastHeight)
	toastLimit.Parent = toast
	local toastGeneration = 0

	local shop = ShopModal.create(modalLayer, deps.requestUpgrade)
	local indexModal = IndexModal.create(modalLayer)
	local rebirth = RebirthModal.create(modalLayer, deps.requestRebirth)
	local codesRoot, _, codesContent, codesClose = Theme.modal(modalLayer, "Codes", palette.codes, 340, 156)
	local codesMessage = Theme.label(codesContent, "Codes coming soon!", 26)
	codesMessage.Size = UDim2.fromScale(1, 1)
	local codes: Modal = { root = codesRoot, close = codesClose, update = function() end }
	local active: Modal? = nil
	local snapshot = deps.initial
	local known: Theme.Discoveries = {}
	local receivedState = false
	local unread = 0
	local badge: TextLabel? = nil
	local rushEndsAt: number? = nil
	local menuButtons: { TextButton } = {}

	local function layout()
		local compact = active ~= nil and hud.AbsoluteSize.X < Theme.CompactWidth
		menuArea.Position = if compact then UDim2.fromOffset(10, 7) else UDim2.fromOffset(12, 12)
		menuArea.Size = if compact then UDim2.new(1, -20, 0, 44) else UDim2.new(0, 100, 1, -107)
		menu.FillDirection = if compact then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical
		for _, button in menuButtons do
			button.Size = if compact then UDim2.new(0.25, -6, 0, 44) else UDim2.fromOffset(100, 44)
		end
		local messageTop = if compact then Theme.CompactMenuHeight else 0
		banner.Parent = if compact then messages else hud
		banner.Position = UDim2.new(0.5, 0, 0, messageTop + 3)
		local toastTop = if banner.Visible then 3 + Theme.BannerHeight + Theme.MessageGap else Theme.MessageGap
		toast.Position = UDim2.new(0.5, 0, 0, messageTop + toastTop)
	end
	hud:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)

	local function updateBadge()
		if badge then
			badge.Visible = unread > 0
			badge.Text = tostring(unread)
		end
	end

	local function closeModal()
		if active then
			active.root.Visible = false
			active = nil
			layout()
		end
	end

	local function bindModal(label: string, order: number, color: Color3, modal: Modal): TextButton
		local button = Theme.button(menuArea, label, color, 21)
		button.LayoutOrder = order
		table.insert(menuButtons, button)
		button.Activated:Connect(function()
			local wasOpen = active == modal
			closeModal()
			if not wasOpen then
				active = modal
				layout()
				if modal == indexModal then
					unread = 0
					updateBadge()
				end
				modal.update(snapshot)
				modal.root.Visible = true
			end
		end)
		modal.close.Activated:Connect(closeModal)
		return button
	end

	bindModal("Shop", 1, palette.shop, shop)
	badge = Theme.badge(bindModal("Index", 2, palette.index, indexModal))
	bindModal("Rebirth", 3, palette.rebirth, rebirth)
	bindModal("Codes", 4, palette.codes, codes)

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
		toastGeneration += 1
	end)

	local function render(state: Theme.Snapshot)
		speed.Text = string.format("Speed %g", state.walkSpeed)
		cash.Text = Theme.money(state.cash)
		income.Text = "+" .. Theme.money(state.cashPerSecond) .. "/s"
		for id, slot in slots do
			local owned = state.ownedGear[id] == true
			slot.text.TextColor3 = if owned then palette.speed else palette.muted
			slot.frame.BackgroundColor3 = if owned then palette.body else palette.dark
		end
		banner.Visible = not state.tutorialDone
		banner.Text = if state.tutorialStep == "return"
			then "Run back to YOUR BASE!"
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
