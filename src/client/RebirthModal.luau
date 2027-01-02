--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local GearCatalog = require(ReplicatedStorage.Shared.GearCatalog)
local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette

type KeptCard = { frame: Frame, name: TextLabel, details: TextLabel }

local RebirthModal = {}
local RESET_NAMES: { [string]: string } = {
	cash = "Cash",
	pendingCash = "Pending cash",
	speedLevel = "Speed level (back to 1)",
	otherBobas = "All other Bobas",
}

local function caption(parent: Instance, text: string, size: number): TextLabel
	local label = Theme.label(parent, text, size)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextWrapped = true
	return label
end

local function keptCard(parent: Instance): KeptCard
	local frame = Theme.panel(parent, "KeptBoba", palette.tile, 10, 3)
	return { frame = frame, name = caption(frame, "", 16), details = caption(frame, "", 14) }
end

function RebirthModal.create(parent: Instance, requestRebirth: () -> ())
	local root, _, content, close = Theme.modal(parent, "REBIRTH", palette.rebirth, 720, 630)
	local function column(name: string): Frame
		local frame = Instance.new("Frame")
		frame.Name = name
		frame.BackgroundTransparency = 1
		frame.Parent = content
		return frame
	end

	local left = column("RebirthPlan")
	local right = column("RebirthOutcome")
	local current = caption(left, "", 16)
	local nextHeading = caption(right, "", 16)
	nextHeading.TextColor3 = palette.rebirth
	local speedUnlocks = caption(right, "", 14)
	local shoeUnlocks = caption(right, "", 14)
	local progress, fill, cashText = Theme.progress(left, palette.shop, 18)
	cashText.TextWrapped = true
	Theme.fitText(cashText, 18).MinTextSize = 14
	local kept = caption(left, "", 14)
	local cards = { keptCard(left), keptCard(left), keptCard(left) }
	local keep = caption(right, "", 14)
	local resets = caption(right, "", 14)
	local status = caption(left, "Rebirth preview unavailable.", 14)
	local cta = Theme.button(left, "Rebirth", palette.rebirth, 22)
	cta.Interactable = false
	cta.Visible = false
	cta.Activated:Connect(function()
		if cta.Interactable then
			requestRebirth()
		end
	end)

	local resetLines: { string } = {}
	local reasonCount = 1
	local currentTier = ""
	local wasWide: boolean? = nil
	local wasCompact: boolean? = nil
	local function layout()
		local size = root.AbsoluteSize
		local wide = size.X >= (if size.Y < 400 then 650 else 600)
		local compact = wide and size.Y < 400
		if wide ~= wasWide or compact ~= wasCompact then
			content.CanvasPosition = Vector2.zero
			wasWide, wasCompact = wide, compact
		end

		local gap = if compact then 4 else 8
		local y = 0
		local function place(gui: GuiObject, height: number)
			if gui.Visible then
				gui.Position = UDim2.fromOffset(0, y)
				gui.Size = UDim2.new(1, 0, 0, height)
				y += height + gap
			end
		end

		current.TextSize = if compact then 14 else 16
		current.Text = if compact and kept.Visible then currentTier else "Current: " .. currentTier
		place(current, if compact then 20 else 24)
		if compact and kept.Visible then
			current.Size = UDim2.new(0.49, -2, 0, 20)
			kept.Position = UDim2.new(0.49, 2, 0, 0)
			kept.Size = UDim2.new(0.51, -2, 0, 20)
		else
			place(kept, 20)
		end
		for _, card in cards do
			place(card.frame, if compact then 22 else 46)
			card.name.TextSize = if compact then 14 else 16
			card.name.Position = UDim2.fromOffset(if compact then 5 else 6, 0)
			card.name.Size = if compact then UDim2.new(0.36, -3, 1, 0) else UDim2.new(1, -12, 0, 24)
			card.details.Position = if compact then UDim2.new(0.36, 4, 0, 0) else UDim2.fromOffset(6, 24)
			card.details.Size = if compact then UDim2.new(0.64, -7, 1, 0) else UDim2.new(1, -12, 0, 22)
		end
		if compact and cta.Visible then
			progress.Position = UDim2.fromOffset(0, y)
			progress.Size = UDim2.new(0.67, -4, 0, 22)
			cta.Position = UDim2.new(0.67, 4, 0, y)
			cta.Size = UDim2.new(0.33, -4, 0, Theme.MinTouchTarget)
			if status.Visible then
				status.Position = UDim2.fromOffset(0, y + 24)
				status.Size = UDim2.new(0.67, -4, 0, 18 * reasonCount + 4)
			end
			y += math.max(Theme.MinTouchTarget, if status.Visible then 28 + 18 * reasonCount else 0) + gap
		else
			place(status, 18 * reasonCount + 4)
			place(progress, 28)
			place(cta, Theme.MinTouchTarget)
		end
		local leftHeight = y - gap
		left.Size = if wide then UDim2.new(0.6, -6, 0, leftHeight) else UDim2.new(1, 0, 0, leftHeight)

		y = 0
		if compact then
			gap = 2
		end
		nextHeading.TextSize = if compact then 14 else 16
		place(nextHeading, if compact then 20 elseif wide then 40 else 24)
		place(speedUnlocks, if compact then 20 else 22)
		place(shoeUnlocks, if compact then 20 else 22)
		local resetCount = #resetLines
		if compact then
			resets.Text = "Resets: " .. table.concat(resetLines, "\n")
			if resetLines[1] == RESET_NAMES.cash and resetLines[2] == RESET_NAMES.pendingCash then
				resets.Text = "Resets: " .. resetLines[1] .. " · " .. table.concat(resetLines, "\n", 2)
				resetCount -= 1
			end
		else
			resets.Text = "Resets\n" .. table.concat(resetLines, "\n")
			resetCount += 1
		end
		place(resets, 16 * resetCount + 4)
		keep.Text = if compact
			then "You keep: shoes, gear, Index\nTrap charges, seats, coin walls\nSecond floor and decorations"
			else "You keep: shoes, gear, trap charges, Index, seats, coin walls, second floor and decorations."
		place(keep, if compact then 52 else 56)
		local rightHeight = math.max(0, y - gap)
		right.Visible = rightHeight > 0
		right.Position = if wide then UDim2.new(0.6, 6, 0, 0) else UDim2.fromOffset(0, leftHeight + gap)
		right.Size = if wide then UDim2.new(0.4, -6, 0, rightHeight) else UDim2.new(1, 0, 0, rightHeight)
		local height = if wide
			then math.max(leftHeight, rightHeight)
			else leftHeight + (if right.Visible then gap + rightHeight else 0)

		-- Match Theme.modal's scroll padding and the space it reserves around the header.
		local canvasHeight = height + 8
		content.CanvasSize = UDim2.fromOffset(0, canvasHeight)
		root:SetAttribute("PreferredHeight", canvasHeight + (if Theme.isPhone(size) then 62 else 78))
	end

	local function update(snapshot: Theme.Snapshot)
		local tier = Catalog.getRebirthTier(snapshot.rebirthTier)
		currentTier =
			string.format("Rebirth %d · %gx income", snapshot.rebirthTier, if tier then tier.cashMultiplier else 1)
		local preview = snapshot.rebirthPreview
		local available = preview ~= nil and not preview.unavailable
		local cost = if available and preview then preview.cost else nil
		local nextTier = if available and preview then preview.nextTier else nil
		local hasOffer = cost ~= nil and nextTier ~= nil
		local speeds, shoes = {}, {}
		if nextTier then
			nextHeading.Text = string.format("Rebirth %d unlocks %gx income", nextTier.tier, nextTier.cashMultiplier)
			for _, level in nextTier.unlockedSpeedLevels do
				table.insert(speeds, tostring(level))
			end
			for _, id in nextTier.unlockedShoes do
				local shoe = GearCatalog.getGear(id)
				if shoe and shoe.kind == "speed" then
					table.insert(shoes, shoe.name)
				end
			end
		end
		speedUnlocks.Text = "Speed Lv " .. table.concat(speeds, ", ")
		shoeUnlocks.Text = "Shoes: " .. table.concat(shoes, ", ")
		nextHeading.Visible = hasOffer
		speedUnlocks.Visible = hasOffer and #speeds > 0
		shoeUnlocks.Visible = hasOffer and #shoes > 0
		if cost then
			fill.Size = UDim2.fromScale(if cost == 0 then 1 else math.clamp(snapshot.cash / cost, 0, 1), 1)
			cashText.Text = "Cost: " .. Theme.money(snapshot.cash) .. " / " .. Theme.money(cost)
		end
		progress.Visible = hasOffer

		local bobas = if preview and hasOffer then preview.keptBobas else {}
		kept.Text = if #bobas == 0 then "Bobas kept: none" else "Bobas kept (level and XP)"
		kept.Visible = hasOffer
		for index, card in cards do
			local boba = bobas[index]
			if boba then
				local entry = Catalog.getBoba(boba.bobaId)
				card.name.Text = if entry then entry.name else boba.bobaId
				card.details.Text =
					string.format("%s · Lv %d · %s/s", boba.mutation, boba.level, Theme.money(boba.income))
			end
			card.frame.Visible = boba ~= nil
		end
		keep.Visible = hasOffer
		resetLines = {}
		if preview and hasOffer then
			for _, key in preview.resets do
				local name = RESET_NAMES[key]
				if name then
					table.insert(resetLines, name)
				end
			end
		end
		resets.Visible = #resetLines > 0

		local reasons = {}
		if not available then
			table.insert(reasons, "Rebirth preview unavailable.")
		elseif not hasOffer then
			table.insert(reasons, "You reached max Rebirth!")
		elseif cost then
			if snapshot.cash < cost then
				table.insert(reasons, "Need " .. Theme.money(cost - snapshot.cash) .. " more")
			end
			if snapshot.carrying then
				table.insert(reasons, "Place or drop the Boba first.")
			end
		end
		status.Text = table.concat(reasons, "\n")
		reasonCount = #reasons
		status.Visible = reasonCount > 0
		local canRebirth = hasOffer and #reasons == 0
		cta.Interactable = canRebirth
		cta.BackgroundColor3 = if canRebirth then palette.rebirth else palette.muted
		cta.Visible = hasOffer
		layout()
	end

	root:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	return { root = root, close = close, update = update }
end

return RebirthModal
