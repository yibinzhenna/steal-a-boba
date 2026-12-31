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
	local name = caption(frame, "", 20)
	name.Position = UDim2.fromOffset(10, 3)
	name.Size = UDim2.new(1, -20, 0, 24)
	Theme.fitText(name, 20).MinTextSize = 16
	local details = caption(frame, "", 16)
	details.Position = UDim2.fromOffset(10, 27)
	details.Size = UDim2.new(1, -20, 0, 23)
	return { frame = frame, name = name, details = details }
end

function RebirthModal.create(parent: Instance, requestRebirth: () -> ())
	local root, _, content, close = Theme.modal(parent, "REBIRTH", palette.rebirth, 568, 630)
	local current = caption(content, "", 20)
	local nextHeading = caption(content, "", 22)
	nextHeading.TextColor3 = palette.rebirth
	local speedUnlocks = caption(content, "", 16)
	local shoeUnlocks = caption(content, "", 16)
	local progress, fill, cashText = Theme.progress(content, palette.shop, 20)
	Theme.fitText(cashText, 20).MinTextSize = 16
	local kept = caption(content, "", 20)
	local cards = { keptCard(content), keptCard(content), keptCard(content) }
	local keep = caption(content, "You keep: shoes, gear, trap charges, Index, seats and coin walls.", 17)
	local resets = caption(content, "", 17)
	resets.TextYAlignment = Enum.TextYAlignment.Top
	local status = caption(content, "Rebirth preview unavailable.", 18)
	local cta = Theme.button(content, "Rebirth", palette.rebirth, 25)
	cta.Interactable = false
	cta.Visible = false
	cta.Activated:Connect(function()
		if cta.Interactable then
			requestRebirth()
		end
	end)

	local function update(snapshot: Theme.Snapshot)
		local tier = Catalog.getRebirthTier(snapshot.rebirthTier)
		current.Text = string.format(
			"Current: Rebirth %d · %gx income",
			snapshot.rebirthTier,
			if tier then tier.cashMultiplier else 1
		)
		local preview = snapshot.rebirthPreview
		local available = preview ~= nil and not preview.unavailable
		local cost = if available and preview then preview.cost else nil
		local nextTier = if available and preview then preview.nextTier else nil
		local hasOffer = cost ~= nil and nextTier ~= nil
		local y = 0
		local function place(gui: GuiObject, height: number, visible: boolean)
			gui.Visible = visible
			if visible then
				gui.Position = UDim2.fromOffset(0, y)
				gui.Size = UDim2.new(1, 0, 0, height)
				y += height + 8
			end
		end

		place(current, 50, true)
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
		shoeUnlocks.Text = table.concat(shoes, ", ")
		place(nextHeading, 54, hasOffer)
		place(speedUnlocks, 42, hasOffer and #speeds > 0)
		place(shoeUnlocks, 42, hasOffer and #shoes > 0)
		if cost then
			fill.Size = UDim2.fromScale(if cost == 0 then 1 else math.clamp(snapshot.cash / cost, 0, 1), 1)
			cashText.Text = Theme.money(snapshot.cash) .. " / " .. Theme.money(cost)
		end
		place(progress, 34, hasOffer)

		local bobas = if preview and hasOffer then preview.keptBobas else {}
		kept.Text = if #bobas == 0 then "Bobas kept: none" else "Bobas kept (level and XP)"
		place(kept, 28, hasOffer)
		for index, card in cards do
			local boba = bobas[index]
			if boba then
				local entry = Catalog.getBoba(boba.bobaId)
				card.name.Text = if entry then entry.name else boba.bobaId
				card.details.Text =
					string.format("%s · Lv %d · %s/s", boba.mutation, boba.level, Theme.money(boba.income))
			end
			place(card.frame, 54, boba ~= nil)
		end
		place(keep, 46, hasOffer)
		local resetLines = {}
		if preview and hasOffer then
			for _, key in preview.resets do
				local name = RESET_NAMES[key]
				if name then
					table.insert(resetLines, name)
				end
			end
		end
		resets.Text = "Resets\n" .. table.concat(resetLines, "\n")
		place(resets, 22 * (#resetLines + 1) + 4, #resetLines > 0)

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
		place(status, 26 * #reasons + 4, #reasons > 0)
		local canRebirth = hasOffer and #reasons == 0
		cta.Interactable = canRebirth
		cta.BackgroundColor3 = if canRebirth then palette.rebirth else palette.muted
		place(cta, math.max(52, Theme.MinTouchTarget), hasOffer)
		content.CanvasSize = UDim2.fromOffset(0, y)
		root:SetAttribute("PreferredHeight", math.min(630, y + 88))
	end

	return { root = root, close = close, update = update }
end

return RebirthModal
