--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CafeCatalog = require(ReplicatedStorage.Shared.CafeCatalog)
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette

export type Requests = {
	requestBuySecondFloor: ({}) -> (),
	requestBuyDecoration: ({ decorationId: string }) -> (),
	requestSetDecorationDisplayed: ({ decorationId: string, displayed: boolean }) -> (),
}

type Card = {
	button: TextButton,
	name: TextLabel,
	details: TextLabel,
	status: TextLabel,
}

local CafeModal = {}

local function label(parent: Instance, name: string, copy: string, size: number): TextLabel
	local text = Theme.label(parent, copy, size)
	text.Name = name
	Theme.fitText(text, size)
	return text
end

local function setEnabled(button: TextButton, enabled: boolean, color: Color3)
	button.Interactable = enabled
	button.BackgroundColor3 = if enabled then color else palette.tile
end

function CafeModal.create(parent: Instance, requests: Requests)
	local root, _, content, close = Theme.modal(parent, "CAFE UPGRADES", palette.inventory, 720, 336)

	local floor = Theme.panel(content, "SecondFloor", palette.index, 10, 3)
	local floorTitle = label(floor, "FloorTitle", "Second Floor", 20)
	local floorStatus = label(floor, "FloorStatus", "", 16)
	local buyFloor = Theme.button(floor, "", palette.shop, 17)
	buyFloor.Name = "BuySecondFloor"
	Theme.fitText(buyFloor, 17)
	buyFloor.AnchorPoint = Vector2.new(1, 0.5)
	buyFloor.Position = UDim2.new(1, -4, 0.5, 0)
	buyFloor.Size = UDim2.fromOffset(110, Theme.MinTouchTarget)
	buyFloor.Activated:Connect(function()
		if root.Visible and buyFloor.Visible and buyFloor.Interactable then
			requests.requestBuySecondFloor({})
		end
	end)

	local summary = label(content, "DisplaySummary", "", 18)
	local cards: { Card } = {}
	local snapshot: Theme.Snapshot? = nil
	for _, decoration in CafeCatalog.Decorations do
		local button = Theme.button(content, "", palette.shop, 16)
		button.Name = decoration.id
		local name = label(button, "DecorationName", decoration.name, 18)
		local details = label(
			button,
			"PriceAndBonus",
			string.format("%s  +%.0f%%", Theme.money(decoration.price), decoration.bonus * 100),
			15
		)
		details.TextColor3 = palette.cash
		local status = label(button, "DecorationStatus", "", 16)
		table.insert(cards, { button = button, name = name, details = details, status = status })
		button.Activated:Connect(function()
			local state = snapshot
			if not state or not root.Visible or not button.Interactable then
				return
			end
			if state.ownedDecorations[decoration.id] then
				requests.requestSetDecorationDisplayed({
					decorationId = decoration.id,
					displayed = table.find(state.displayedDecorations, decoration.id) == nil,
				})
			else
				requests.requestBuyDecoration({ decorationId = decoration.id })
			end
		end)
	end

	local function layout()
		local size = root.AbsoluteSize
		local portrait = size.X < Theme.PhoneWidth
		local compact = not portrait and Theme.isPhone(size)
		local columns = if portrait then 2 else 4
		local floorHeight = if compact then 48 else 60
		local cardHeight = if compact then 46 else 72
		local summaryHeight = if compact then 16 else 22
		local gap = if compact then 4 else 6

		content.ScrollingEnabled = portrait
		if not portrait then
			content.CanvasPosition = Vector2.zero
		end
		floor.Size = UDim2.new(1, 0, 0, floorHeight)
		floorTitle.Position = UDim2.fromOffset(6, 1)
		floorTitle.Size = UDim2.new(1, -124, 0.5, -1)
		floorStatus.Position = UDim2.new(0, 6, 0.5, 0)
		floorStatus.Size = UDim2.new(1, -124, 0.5, -2)
		summary.Position = UDim2.fromOffset(0, floorHeight + gap)
		summary.Size = UDim2.new(1, 0, 0, summaryHeight)
		local top = floorHeight + summaryHeight + 2 * gap
		for index, card in cards do
			local row = math.floor((index - 1) / columns)
			local column = (index - 1) % columns
			card.button.Position = UDim2.new(column / columns, 3, 0, top + row * (cardHeight + gap))
			card.button.Size = UDim2.new(1 / columns, -6, 0, cardHeight)
			for line, text in { card.name, card.details, card.status } do
				text.Position = UDim2.new(0, 3, (line - 1) / 3, 1)
				text.Size = UDim2.new(1, -6, 1 / 3, -2)
			end
		end
	end
	root:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	layout()

	local function update(state: Theme.Snapshot)
		snapshot = state
		local cost = state.secondFloorCost
		local canBuy = not state.secondFloor and state.unlockedSlots >= Catalog.MaxSlots and state.cash >= cost
		buyFloor.Visible = not state.secondFloor
		buyFloor.Text = "Buy " .. Theme.money(cost)
		setEnabled(buyFloor, canBuy, palette.shop)
		floorStatus.Text = if state.secondFloor
			then "Owned"
			elseif state.unlockedSlots < Catalog.MaxSlots then "Unlock all "
				.. tostring(Catalog.MaxSlots)
				.. " ground seats first."
			elseif state.cash < cost then "Need " .. Theme.money(cost - state.cash) .. " more"
			else "Adds " .. tostring(CafeCatalog.MaxSlots - Catalog.MaxSlots) .. " seats and " .. tostring(
				CafeCatalog.getDisplayLimit(true) - CafeCatalog.getDisplayLimit(false)
			) .. " display slots"

		local count = #state.displayedDecorations
		local full = count >= state.decorationSlots
		summary.Text = string.format(
			"Displayed %d/%d   +%.0f%% income, max +%.0f%%",
			count,
			state.decorationSlots,
			state.decorationBonus * 100,
			Catalog.capDecorationBonus(math.huge) * 100
		)
		for index, decoration in CafeCatalog.Decorations do
			local card = cards[index]
			local owned = state.ownedDecorations[decoration.id] == true
			local displayed = table.find(state.displayedDecorations, decoration.id) ~= nil
			local affordable = state.cash >= decoration.price
			card.status.Text = if displayed
				then "Displayed / Hide"
				elseif owned then (if full then "Owned / Slots full" else "Owned / Display")
				elseif affordable then "Buy"
				else "Need " .. Theme.money(decoration.price - state.cash) .. " more"
			setEnabled(
				card.button,
				if owned then displayed or not full else affordable,
				if owned then palette.index else palette.shop
			)
		end
	end

	return { root = root, close = close, update = update }
end

return CafeModal
