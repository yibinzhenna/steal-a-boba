--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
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

	local function updatePedestals(pedestals: { Theme.PedestalBoba })
		for _, child in list:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end

		local total = 0
		for _, pedestal in pedestals do
			local boba = Catalog.getBoba(pedestal.bobaId)
			local mutation = Catalog.getMutation(pedestal.mutation)
			if not boba or not mutation then
				continue
			end
			local slot = pedestal.slot
			local price = Catalog.getSellPrice(pedestal.bobaId, pedestal.mutation)
			total += price

			local row = Theme.panel(list, "Pedestal", palette.tile, 10, 3)
			row.LayoutOrder = slot
			row.Size = UDim2.new(1, 0, 0, 64)
			local pedestalName = Theme.label(row, "Pedestal #" .. slot, 16)
			pedestalName.TextXAlignment = Enum.TextXAlignment.Left
			pedestalName.Position = UDim2.fromOffset(10, 5)
			pedestalName.Size = UDim2.fromOffset(94, 26)
			Theme.fitText(pedestalName, 16)
			local badge = Theme.mutationBadge(row, mutation.id, mutation.color)
			badge.Position = UDim2.fromOffset(100, 5)
			badge.Size = UDim2.fromOffset(68, 26)
			local name = Theme.label(row, boba.name, 20)
			name.TextXAlignment = Enum.TextXAlignment.Left
			name.Position = UDim2.fromOffset(10, 33)
			name.Size = UDim2.new(1, -146, 0, 25)
			Theme.fitText(name, 20)
			local button = sellButton(row)
			button.Text = string.format("Sell $%.0f", price)
			button.Activated:Connect(function()
				if root.Visible then
					requestSell({ mode = "slot", slotIndex = slot })
				end
			end)
		end

		list.Visible = total > 0
		sellAll.Visible = list.Visible
		sellAll.Text = string.format("Sell All Cafe Bobas ($%.0f)", total)
	end

	local previousPedestals: { Theme.PedestalBoba }? = nil
	local previousCarried: Theme.CarriedBoba? = nil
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
		local pedestalsChanged = not Theme.samePedestalBobas(previousPedestals, pedestals)
		local carriedChanged = if carried
			then not previousCarried
				or previousCarried.bobaId ~= carried.bobaId
				or previousCarried.mutation ~= carried.mutation
			else previousCarried ~= nil
		if not pedestalsChanged and not carriedChanged then
			return
		end

		if pedestalsChanged then
			previousPedestals = pedestals
			updatePedestals(pedestals)
		end

		previousCarried = carried
		local carriedInfo = if carried then Catalog.getBoba(carried.bobaId) else nil
		held.Visible = carriedInfo ~= nil
		if carried and carriedInfo then
			heldName.Text = "Held Boba: " .. carried.mutation .. " " .. carriedInfo.name
			heldSell.Text = string.format("Sell $%.0f", Catalog.getSellPrice(carried.bobaId, carried.mutation))
		end
		layout()
		empty.Visible = not held.Visible and not list.Visible
	end

	return { root = root, close = close, update = update }
end

return SellModal
