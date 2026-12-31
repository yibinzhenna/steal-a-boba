--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GearCatalog = require(ReplicatedStorage.Shared.GearCatalog)
local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette
local TRAP_ID = "TapiocaTrap"

export type Payload = { gearId: string? }

local GearModal = {}

function GearModal.create(parent: Instance, requestBuy: (Payload) -> (), requestEquip: (Payload) -> ())
	local root, _, content, close = Theme.modal(parent, "GEAR SHOP", palette.shop, 520, 301)
	local latest: Theme.Snapshot?

	local function section(text: string, y: number)
		local heading = Theme.label(content, text, 24)
		heading.Position = UDim2.fromOffset(4, y)
		heading.Size = UDim2.new(1, -8, 0, 28)
		heading.TextXAlignment = Enum.TextXAlignment.Left
		Theme.fitText(heading, 24)
	end

	local function cardLabel(card: Frame, text: string, y: number, height: number, size: number): TextLabel
		local label = Theme.label(card, text, size)
		label.Position = UDim2.fromOffset(12, y)
		label.Size = UDim2.new(1, -138, 0, height)
		label.TextXAlignment = Enum.TextXAlignment.Left
		Theme.fitText(label, size)
		return label
	end

	local function cardAt(name: string, y: number): Frame
		local card = Theme.panel(content, name, palette.tile, 10, 3)
		card.Position = UDim2.fromOffset(4, y)
		card.Size = UDim2.new(1, -8, 0, 62)
		return card
	end

	local function actionButton(card: Frame): TextButton
		local button = Theme.button(card, "", palette.shop, 19)
		button.AnchorPoint = Vector2.new(1, 0.5)
		button.Position = UDim2.new(1, -10, 0.5, 0)
		button.Size = UDim2.fromOffset(112, math.max(48, Theme.MinTouchTarget))
		Theme.fitText(button, 19)
		return button
	end

	section("Hit Gears", 4)
	local trapCount: TextLabel
	local trapButton: TextButton
	local trapExtraHeight = 30
	local statuses: { [string]: TextLabel } = {}
	for index, gear in Theme.Gear do
		local card = cardAt(gear.id, 38 + (index - 1) * 70)
		cardLabel(card, gear.name, 6, 25, 22)
		local entry = GearCatalog.getGear(gear.id)
		local effect: string?
		if entry and entry.kind == "hit" then
			if entry.stunSeconds then
				effect = string.format("Stuns for %gs, once per chase", entry.stunSeconds)
			elseif entry.trapSecondsByZone then
				local durations = entry.trapSecondsByZone
				effect = string.format(
					"Slows for %g-%gs, once per chase",
					math.min(table.unpack(durations)),
					math.max(table.unpack(durations))
				)
			end
		end
		if gear.id == TRAP_ID then
			card.Size += UDim2.fromOffset(0, trapExtraHeight)
			trapCount = cardLabel(card, "", 30, 20, 18)
			trapCount.TextColor3 = palette.cash
			if effect then
				local effectLabel = cardLabel(card, effect, 50, 36, 16)
				effectLabel.TextWrapped = true
			end
			trapButton = actionButton(card)
			trapButton.Activated:Connect(function()
				local snapshot = latest
				if root.Visible and snapshot and snapshot.trapCharges < GearCatalog.TrapChargeCap then
					requestBuy({ gearId = TRAP_ID })
				end
			end)
			continue
		end
		if effect then
			local effectLabel = cardLabel(card, effect, 32, 22, 16)
			effectLabel.Size = UDim2.new(1, -24, 0, 22)
		end

		local status = Theme.label(card, "", 18)
		status.AnchorPoint = Vector2.new(1, 0.5)
		status.Position = UDim2.new(1, -10, 0, 18)
		status.Size = UDim2.fromOffset(112, 24)
		Theme.fitText(status, 18)
		status.BackgroundColor3 = palette.body
		status.BackgroundTransparency = 0
		Theme.round(status, 10)
		statuses[gear.id] = status
	end

	section("Speed Gears", 178 + trapExtraHeight)
	local shoes = GearCatalog.getShoes()
	local firstShoeY, cardStep = 212 + trapExtraHeight, 70
	-- Reserve space through the last offset-positioned card, including the modal's vertical padding.
	content.CanvasSize = UDim2.fromOffset(0, firstShoeY + #shoes * cardStep + 8)
	local buttons: { [string]: TextButton } = {}
	for index, shoe in shoes do
		local id = shoe.id
		local card = cardAt(id, firstShoeY + (index - 1) * cardStep)
		cardLabel(card, shoe.name, 6, 25, 22)
		cardLabel(card, string.format("%gx Speed", shoe.speedMultiplier), 32, 22, 17)

		local button = actionButton(card)
		buttons[id] = button
		button.Activated:Connect(function()
			local snapshot = latest
			if not root.Visible or not snapshot then
				return
			end
			if not snapshot.ownedGear[id] then
				requestBuy({ gearId = id })
			elseif snapshot.equippedShoe == id then
				requestEquip({})
			else
				requestEquip({ gearId = id })
			end
		end)
	end

	local function update(snapshot: Theme.Snapshot)
		latest = snapshot
		local full = snapshot.trapCharges >= GearCatalog.TrapChargeCap
		local price = GearCatalog.getTrapChargePrice(snapshot.unlockedZone)
		trapCount.Text = string.format("%d/%d", snapshot.trapCharges, GearCatalog.TrapChargeCap)
		trapButton.Text = if full then "FULL" else "Buy " .. Theme.money(price)
		trapButton.BackgroundColor3 = if full or snapshot.cash < price then palette.muted else palette.shop
		for id, status in statuses do
			local owned = snapshot.ownedGear[id] == true
			status.Text = if owned then "Owned" else "Locked"
			status.TextColor3 = if owned then palette.cash else palette.speed
		end
		for _, shoe in shoes do
			local button = buttons[shoe.id]
			if snapshot.ownedGear[shoe.id] then
				local equipped = snapshot.equippedShoe == shoe.id
				button.Text = if equipped then "Equipped" else "Equip"
				button.BackgroundColor3 = if equipped then palette.index else palette.shop
			else
				button.Text = if shoe.requiredRebirth > snapshot.rebirthTier
					then "Rebirth " .. shoe.requiredRebirth
					else "Buy " .. Theme.money(shoe.price)
				button.BackgroundColor3 = if snapshot.cash < shoe.price then palette.muted else palette.shop
			end
		end
	end

	return { root = root, close = close, update = update }
end

return GearModal
