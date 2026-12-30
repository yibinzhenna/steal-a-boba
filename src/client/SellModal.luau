--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local EventCatalog = require(ReplicatedStorage.Shared.EventCatalog)
local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette

export type Payload = { mode: "carried" } | { mode: "slot", slotIndex: number } | { mode: "all" }

local SellModal = {}

function SellModal.create(parent: Instance, requestSell: (Payload) -> ())
	local root, _, content, close = Theme.modal(parent, "SELL BOBAS", palette.shop, 400, 374)

	local held = Theme.panel(content, "HeldBoba", palette.settings, 10, 3)
	held.Size = UDim2.new(1, 0, 0, 64)
	held.Visible = false
	local heldName = Theme.label(held, "", 20)
	heldName.Position = UDim2.fromOffset(10, 4)
	heldName.Size = UDim2.new(1, -146, 1, -8)
	heldName.TextXAlignment = Enum.TextXAlignment.Left
	heldName.TextWrapped = true
	Theme.fitText(heldName, 20)
	local heldEffect = Theme.label(held, "", 16)
	heldEffect.Position = UDim2.fromOffset(10, 43)
	heldEffect.Size = UDim2.new(1, -146, 0, 17)
	heldEffect.TextXAlignment = Enum.TextXAlignment.Left
	Theme.fitText(heldEffect, 16)
	heldEffect.Visible = false

	local function sellButton(card: Frame): TextButton
		local button = Theme.button(card, "", palette.shop, 19)
		button.AnchorPoint = Vector2.new(1, 0.5)
		button.Position = UDim2.new(1, -8, 0.5, 0)
		button.Size = UDim2.fromOffset(124, 44)
		Theme.fitText(button, 19)
		return button
	end

	local heldSell = sellButton(held)
	heldSell.Activated:Connect(function()
		if root.Visible and held.Visible then
			requestSell({ mode = "carried" })
		end
	end)

	local list = Theme.scrollList(content, "PedestalList", palette.shop)
	local sellAll = Theme.button(content, "", palette.shop, 22)
	sellAll.Position = UDim2.fromOffset(0, 231)
	sellAll.Size = UDim2.new(1, 0, 0, 46)
	sellAll.Visible = false
	Theme.fitText(sellAll, 22)
	sellAll.Activated:Connect(function()
		if root.Visible and sellAll.Visible then
			requestSell({ mode = "all" })
		end
	end)

	local empty = Theme.label(content, "Steal a Boba from the runway first!", 23)
	empty.Size = UDim2.new(1, 0, 0, 72)
	Theme.fitText(empty, 23)
	empty.TextWrapped = true

	local pedestalPrices: { [TextButton]: number } = {}
	local pedestalTotal = 0
	local function updatePedestals(pedestals: { Theme.PedestalBoba })
		for _, child in list:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end

		table.clear(pedestalPrices)
		pedestalTotal = 0
		for _, pedestal in pedestals do
			local boba = Catalog.getBoba(pedestal.bobaId)
			local mutation = Catalog.getMutation(pedestal.mutation)
			if not boba or not mutation then
				continue
			end
			local slot = pedestal.slot
			local effect = Catalog.getEffect(pedestal.effect)
			local price = Catalog.getSellPrice(pedestal.bobaId, pedestal.mutation, pedestal.effect)
			pedestalTotal += price

			local row = Theme.panel(list, "Pedestal", palette.tile, 10, 3)
			row.LayoutOrder = slot
			row.Size = UDim2.new(1, 0, 0, 64)
			local pedestalName = Theme.label(row, "Pedestal #" .. slot, 16)
			pedestalName.TextXAlignment = Enum.TextXAlignment.Left
			pedestalName.Position = UDim2.fromOffset(10, 4)
			pedestalName.Size = UDim2.new(1, -224, 0, 22)
			Theme.fitText(pedestalName, 16)
			local badge = Theme.mutationBadge(row, mutation.id, mutation.color)
			badge.Position = UDim2.new(1, -208, 0, 4)
			badge.Size = UDim2.fromOffset(68, 22)
			local name = Theme.label(row, boba.name, 20)
			name.TextXAlignment = Enum.TextXAlignment.Left
			name.Position = UDim2.fromOffset(10, if effect then 25 else 31)
			name.Size = UDim2.new(1, -146, 0, if effect then 20 else 25)
			Theme.fitText(name, 20)
			if effect then
				local effectName = Theme.label(row, effect.id, 16)
				effectName.Position = UDim2.fromOffset(10, 45)
				effectName.Size = UDim2.new(1, -146, 0, 16)
				effectName.TextXAlignment = Enum.TextXAlignment.Left
				effectName.TextColor3 = effect.color
				Theme.fitText(effectName, 16)
			end
			local button = sellButton(row)
			pedestalPrices[button] = price
			button.Activated:Connect(function()
				if root.Visible then
					requestSell({ mode = "slot", slotIndex = slot })
				end
			end)
		end

		list.Visible = pedestalTotal > 0
		sellAll.Visible = list.Visible
	end

	local previousPedestals: { Theme.PedestalBoba }? = nil
	local previousCarried: Theme.CarriedBoba? = nil
	local previousMultiplier = 1
	local function layout()
		local phone = Theme.isPhone(root.AbsoluteSize)
		local top = if held.Visible then 72 else 0
		local listHeight = if phone then #(previousPedestals or {}) * 71 + 8 else 223 - top
		list.ScrollingEnabled = not phone
		list.Position = UDim2.fromOffset(0, top)
		list.Size = UDim2.new(1, 0, 0, listHeight)
		sellAll.Position = UDim2.fromOffset(0, top + listHeight + 8)
	end
	root:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	layout()

	local function update(snapshot: Theme.Snapshot)
		local pedestals = snapshot.pedestalBobas
		local carried = snapshot.carriedBoba
		local multiplier = EventCatalog.getSellMultiplier(snapshot.activeEvent)
		local multiplierChanged = multiplier ~= previousMultiplier
		previousMultiplier = multiplier
		local pedestalsChanged = not Theme.samePedestalBobas(previousPedestals, pedestals)
		local carriedChanged = if carried
			then not previousCarried
				or previousCarried.bobaId ~= carried.bobaId
				or previousCarried.mutation ~= carried.mutation
				or previousCarried.effect ~= carried.effect
			else previousCarried ~= nil
		if not pedestalsChanged and not carriedChanged and not multiplierChanged then
			return
		end

		if pedestalsChanged then
			previousPedestals = pedestals
			updatePedestals(pedestals)
		end
		if pedestalsChanged or multiplierChanged then
			for button, price in pedestalPrices do
				button.Text = string.format("Sell $%.0f", price * multiplier)
			end
			sellAll.Text = string.format("Sell All Cafe Bobas ($%.0f)", pedestalTotal * multiplier)
		end

		previousCarried = carried
		local carriedInfo = if carried then Catalog.getBoba(carried.bobaId) else nil
		local effect = if carried then Catalog.getEffect(carried.effect) else nil
		heldEffect.Visible = effect ~= nil
		held.Visible = carriedInfo ~= nil
		if carried and carriedInfo then
			heldName.Text = "Held Boba: " .. carried.mutation .. " " .. carriedInfo.name
			heldName.Size = UDim2.new(1, -146, 0, if effect then 39 else 56)
			heldSell.Text = string.format(
				"Sell $%.0f",
				Catalog.getSellPrice(carried.bobaId, carried.mutation, carried.effect) * multiplier
			)
			if effect then
				heldEffect.Text = effect.id
				heldEffect.TextColor3 = effect.color
			end
		end
		if pedestalsChanged or carriedChanged then
			layout()
		end
		empty.Visible = not held.Visible and not list.Visible
	end

	return { root = root, close = close, update = update }
end

return SellModal
