--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette

local RebirthModal = {}
local WIDTH = 568
local CASH_ONLY_HEIGHT = 313
local WITH_BOBAS_HEIGHT = 362

local function caption(parent: GuiObject, text: string, y: number): TextLabel
	local label = Theme.label(parent, text, 22)
	label.Position = UDim2.fromOffset(0, y)
	label.Size = UDim2.new(1, 0, 0, 26)
	label.TextXAlignment = Enum.TextXAlignment.Left
	return label
end

function RebirthModal.create(parent: Instance, requestRebirth: () -> ())
	local root, _, content, close = Theme.modal(parent, "REBIRTH", palette.rebirth, WIDTH, CASH_ONLY_HEIGHT)
	local warning = caption(content, "[WARNING] You will lose your cash when you Rebirth", 0)
	warning.TextColor3 = palette.warning
	Theme.fitText(warning, 21)

	local unlockCaption = caption(content, "You Will Unlock:", 27)
	local multiplier = Theme.panel(content, "Multiplier", palette.rebirth, 9, 3)
	multiplier.Position = UDim2.fromOffset(0, 56)
	multiplier.Size = UDim2.new(0.5, -5, 0, 38)
	Theme.gloss(multiplier)
	local multiplierText = Theme.label(multiplier, "", 24)
	multiplierText.Size = UDim2.fromScale(1, 1)

	local tier = Theme.panel(content, "Tier", palette.tile, 9, 3)
	tier.Position = UDim2.new(0.5, 5, 0, 56)
	tier.Size = multiplier.Size
	local tierText = Theme.label(tier, "", 24)
	tierText.Size = UDim2.fromScale(1, 1)
	Theme.fitText(tierText, 24)

	local requirementsCaption = caption(content, "Requirements:", 101)
	local progress, fill, cashText = Theme.progress(content, palette.shop, 22)
	progress.Position = UDim2.fromOffset(0, 130)
	progress.Size = UDim2.new(1, 0, 0, 31)
	Theme.fitText(cashText, 22)

	local row = Instance.new("ScrollingFrame")
	row.Name = "RequiredBobas"
	row.BackgroundTransparency = 1
	row.BorderSizePixel = 0
	row.Position = UDim2.fromOffset(0, 166)
	row.Size = UDim2.new(1, 0, 0, 48)
	row.CanvasSize = UDim2.fromOffset(0, 0)
	row.AutomaticCanvasSize = Enum.AutomaticSize.X
	row.ScrollingDirection = Enum.ScrollingDirection.X
	row.ScrollBarThickness = 4
	row.ScrollBarImageColor3 = palette.rebirth
	row.Parent = content
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.Parent = row
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 4)
	padding.PaddingTop = UDim.new(0, 3)
	padding.PaddingRight = UDim.new(0, 4)
	padding.Parent = row

	local cta = Theme.button(content, "Rebirth", palette.rebirth, 28)
	cta.AnchorPoint = Vector2.new(0.5, 0)
	cta.Position = UDim2.new(0.5, 0, 0, 169)
	cta.Size = UDim2.fromOffset(240, 55)
	cta.Interactable = false
	local canRebirth = false
	cta.Activated:Connect(function()
		if canRebirth then
			requestRebirth()
		end
	end)

	local cards: { [number]: { id: string, frame: Frame, name: TextLabel, status: TextLabel, preview: ViewportFrame? } } =
		{}
	local function update(snapshot: Theme.Snapshot)
		local nextTier = Catalog.getRebirthTier(snapshot.rebirthTier + 1)
		local required: { string } = {}
		if nextTier and snapshot.rebirthRequiredBobas then
			required = snapshot.rebirthRequiredBobas
		end
		local allFound = true
		for index, id in required do
			local boba = Catalog.getBoba(id)
			local card = cards[index]
			if not card or card.id ~= id then
				if card then
					card.frame:Destroy()
				end
				local frame = Theme.panel(row, "Requirement", palette.dark, 8, 2)
				frame.Size = UDim2.fromOffset(177, 43)
				frame.LayoutOrder = index
				local name = Theme.label(frame, if boba then boba.name else id, 15)
				Theme.fitText(name, 15)
				local status = Theme.label(frame, "", 15)
				local newCard =
					{ id = id, frame = frame, name = name, status = status, preview = nil :: ViewportFrame? }
				cards[index] = newCard
				card = newCard
			end
			if boba and not card.preview then
				local preview = Theme.bobaViewport(card.frame, boba.assetName, true)
				if preview then
					preview.Size = UDim2.fromOffset(46, 43)
					card.preview = preview
				end
			end

			local found = false
			for _, discovered in snapshot.index do
				if discovered[id] then
					found = true
					break
				end
			end
			allFound = allFound and found
			local inset = if card.preview then 46 else 4
			card.name.Position = UDim2.fromOffset(inset, 2)
			card.name.Size = UDim2.new(1, -inset - 4, 0, 19)
			card.status.Position = UDim2.fromOffset(inset, 21)
			card.status.Size = card.name.Size
			card.status.Text = if found then "Found" else "???"
			card.status.TextColor3 = if found then palette.cash else palette.muted
		end
		for index = #cards, #required + 1, -1 do
			cards[index].frame:Destroy()
			table.remove(cards, index)
		end
		row.Visible = #required > 0

		local requiredCash = if nextTier then nextTier.requiredCash else 0
		canRebirth = nextTier ~= nil and snapshot.cash >= requiredCash and allFound
		cta.Interactable = canRebirth
		cta.BackgroundColor3 = if canRebirth then palette.rebirth else palette.muted
		cta.Text = if nextTier then "Rebirth" else "MAX"
		root:SetAttribute("PreferredHeight", if row.Visible then WITH_BOBAS_HEIGHT else CASH_ONLY_HEIGHT)
		cta.Position = UDim2.new(0.5, 0, 0, if row.Visible then 218 else 169)
		unlockCaption.Visible = nextTier ~= nil
		requirementsCaption.Visible = nextTier ~= nil
		progress.Visible = nextTier ~= nil
		warning.Visible = nextTier ~= nil
		multiplier.Visible = nextTier ~= nil
		tier.Position = if nextTier then UDim2.new(0.5, 5, 0, 56) else UDim2.new(0.25, 0, 0, 65)
		tierText.Text = if nextTier then "Tier " .. nextTier.tier else "Max tier reached"
		multiplierText.Text = if nextTier then "Cash x" .. nextTier.cashMultiplier else ""
		fill.Size = UDim2.fromScale(if requiredCash > 0 then math.clamp(snapshot.cash / requiredCash, 0, 1) else 0, 1)
		cashText.Text = Theme.money(snapshot.cash) .. " / " .. Theme.money(requiredCash)
	end

	return { root = root, close = close, update = update }
end

return RebirthModal
