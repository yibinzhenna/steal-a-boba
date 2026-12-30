--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local EventCatalog = require(ReplicatedStorage.Shared.EventCatalog)
local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette

export type Payload = { slotIndices: { number } }
type Chip = { pedestal: Theme.PedestalBoba, button: TextButton, stroke: UIStroke }

local ShakerModal = {}

function ShakerModal.create(parent: Instance, requestShake: (Payload) -> ())
	local root, _, content, close = Theme.modal(parent, "BOBA SHAKER", palette.settings, 400, 374)
	local subtitle =
		Theme.label(content, "Combine 3+ of the same Boba for a higher mutation! More Bobas = higher chance.", 17)
	subtitle.Size = UDim2.new(1, 0, 0, 40)
	subtitle.TextWrapped = true
	Theme.fitText(subtitle, 17)

	local list = Theme.scrollList(content, "ShakeChoices", palette.index)

	local helper = Theme.label(list, "Place 3+ of the same Boba on your pedestals to shake!", 18)
	helper.Size = UDim2.new(1, 0, 0, 42)
	helper.TextWrapped = true
	Theme.fitText(helper, 18)

	local readout = Theme.label(content, "", 18)
	readout.TextWrapped = true
	readout.TextXAlignment = Enum.TextXAlignment.Left

	readout.Size = UDim2.new(1, -128, 0, 28)
	Theme.fitText(readout, 18)
	local target = Theme.mutationBadge(content, "", palette.tile)
	target.AnchorPoint = Vector2.new(1, 0)

	target.Size = UDim2.fromOffset(120, 26)
	local shake = Theme.button(content, "SHAKE!", palette.muted, 25)

	shake.Size = UDim2.new(1, 0, 0, 46)

	local chips: { Chip } = {}
	local selected: { [number]: boolean } = {}
	local selectedBobaId: string? = nil
	local selectedSlots: { number } = {}
	local previousPedestals: { Theme.PedestalBoba }? = nil
	local shakeBonus = 0

	local function layout()
		local phone = Theme.isPhone(root.AbsoluteSize)
		local listHeight = if phone then #chips * 63 + (if helper.Visible then 49 else 0) + 8 else 150
		list.ScrollingEnabled = not phone
		list.Position = UDim2.fromOffset(0, 44)
		list.Size = UDim2.new(1, 0, 0, listHeight)
		readout.Position = UDim2.fromOffset(0, 49 + listHeight)
		target.Position = UDim2.new(1, 0, 0, 50 + listHeight)
		shake.Position = UDim2.fromOffset(0, 83 + listHeight)
	end
	root:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	layout()

	local function refreshSelection()
		local slots: { number } = {}
		local highest = 0
		for _, chip in chips do
			local pedestal = chip.pedestal
			local picked = selected[pedestal.slot] == true
			chip.button.BackgroundColor3 = if picked then palette.settings else palette.tile
			chip.stroke.Color = if picked then palette.index else palette.outline
			if picked then
				table.insert(slots, pedestal.slot)
				highest = math.max(highest, Catalog.getMutationIndex(pedestal.mutation) or 0)
			end
		end
		table.sort(slots)
		selectedSlots = slots

		local count = #slots
		local mutation = Catalog.Mutations[highest]
		local nextMutation = mutation and Catalog.getNextMutation(mutation.id)
		local enabled = count >= 3 and nextMutation ~= nil
		shake.Interactable = enabled
		shake.BackgroundColor3 = if enabled then palette.settings else palette.muted
		readout.Text = if enabled
			then string.format(
				"%d selected — %.0f%% upgrade chance",
				count,
				math.min(1, Catalog.getShakeSuccessChance(count) + shakeBonus) * 100
			)
			elseif count > 0 then count .. " selected — pick 3+ matching Bobas"
			else "Pick 3+ matching Bobas"
		readout.Size = UDim2.new(1, if nextMutation then -128 else 0, 0, 28)
		target.Visible = nextMutation ~= nil
		if nextMutation then
			target.Text = "Next: " .. nextMutation.id
			target.BackgroundColor3 = nextMutation.color
		end
	end

	local function clearSelection()
		table.clear(selected)
		selectedBobaId = nil
		refreshSelection()
	end

	shake.Activated:Connect(function()
		if root.Visible and shake.Interactable then
			requestShake({ slotIndices = selectedSlots })
		end
	end)
	clearSelection()

	local function update(snapshot: Theme.Snapshot)
		local pedestals = snapshot.pedestalBobas
		local bonus = EventCatalog.getShakeBonus(snapshot.activeEvent)
		local bonusChanged = bonus ~= shakeBonus
		shakeBonus = bonus
		if Theme.samePedestalBobas(previousPedestals, pedestals) then
			if bonusChanged then
				refreshSelection()
			end
			return
		end
		previousPedestals = pedestals

		for _, chip in chips do
			chip.button:Destroy()
		end
		table.clear(chips)

		local groups: { [string]: { Theme.PedestalBoba } } = {}
		local groupOrder: { string } = {}
		for _, pedestal in pedestals do
			if Catalog.getNextMutation(pedestal.mutation) then
				local group = groups[pedestal.bobaId]
				if not group then
					group = {}
					groups[pedestal.bobaId] = group
					table.insert(groupOrder, pedestal.bobaId)
				end
				table.insert(group, pedestal)
			end
		end

		local canFuse = false
		for _, id in groupOrder do
			local group = groups[id]
			local boba = Catalog.getBoba(id)
			if not boba then
				continue
			end
			canFuse = canFuse or #group >= 3
			for _, pedestal in group do
				local mutation = Catalog.getMutation(pedestal.mutation)
				if not mutation then
					continue
				end
				local slot = pedestal.slot
				local button = Theme.button(list, "", palette.tile, 18)
				button.Name = "PedestalChoice"
				button.LayoutOrder = #chips + 1
				button.Size = UDim2.new(1, 0, 0, 56)

				local pedestalName = Theme.label(button, "Pedestal #" .. slot, 16)
				pedestalName.TextXAlignment = Enum.TextXAlignment.Left
				pedestalName.Position = UDim2.fromOffset(10, 4)
				pedestalName.Size = UDim2.new(1, -116, 0, 23)
				local name = Theme.label(button, boba.name, 20)
				name.TextXAlignment = Enum.TextXAlignment.Left
				name.Position = UDim2.fromOffset(10, 26)
				name.Size = UDim2.new(1, -116, 0, 25)
				Theme.fitText(name, 20)
				local badge = Theme.mutationBadge(button, mutation.id, mutation.color)
				badge.AnchorPoint = Vector2.new(1, 0.5)
				badge.Position = UDim2.new(1, -10, 0.5, 0)
				local effect = Catalog.getEffect(pedestal.effect)
				if effect then
					badge.Position = UDim2.new(1, -10, 0, 18)
					local effectName = Theme.label(button, effect.id, 16)
					effectName.AnchorPoint = Vector2.new(1, 0)
					effectName.Position = UDim2.new(1, -10, 0, 33)
					effectName.Size = UDim2.fromOffset(88, 18)
					effectName.TextColor3 = effect.color
					Theme.fitText(effectName, 16)
				end

				local stroke = button:FindFirstChildWhichIsA("UIStroke") :: UIStroke
				table.insert(chips, { pedestal = pedestal, button = button, stroke = stroke })
				button.Activated:Connect(function()
					if not root.Visible then
						return
					end
					if selectedBobaId ~= id then
						table.clear(selected)
						selectedBobaId = id
					end
					selected[slot] = not selected[slot]
					refreshSelection()
				end)
			end
		end
		helper.Visible = not canFuse
		clearSelection()
		layout()
	end

	return { root = root, close = close, update = update, clearSelection = clearSelection }
end

return ShakerModal
