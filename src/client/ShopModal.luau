--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local EventCatalog = require(ReplicatedStorage.Shared.EventCatalog)
local GearCatalog = require(ReplicatedStorage.Shared.GearCatalog)
local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette

local ShopModal = {}

function ShopModal.create(parent: Instance, requestUpgrade: () -> ())
	local root, _, content, close = Theme.modal(parent, "SPEED SHOP", palette.shop, 520, 176)
	local speed = Theme.panel(content, "SpeedUpgrade", palette.tile, 12, 3)
	speed.Size = UDim2.new(1, 0, 0, 89)

	local title = Theme.label(speed, "", 26)
	title.Position = UDim2.fromOffset(14, 9)
	title.Size = UDim2.new(1, -192, 0, 34)
	Theme.fitText(title, 26)
	title.TextXAlignment = Enum.TextXAlignment.Left
	local comparison = Theme.label(speed, "", 20)
	comparison.Position = UDim2.fromOffset(14, 45)
	comparison.Size = title.Size
	Theme.fitText(comparison, 20)
	comparison.TextXAlignment = Enum.TextXAlignment.Left

	local button = Theme.button(speed, "Upgrade", palette.shop, 22)
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -10, 0.5, 0)
	button.Size = UDim2.fromOffset(152, 55)
	Theme.fitText(button, 22)
	button.Activated:Connect(requestUpgrade)

	local function update(snapshot: Theme.Snapshot)
		local nextLevel = Catalog.SpeedLevels[snapshot.speedLevel + 1]
		title.Text = "Speed Level " .. snapshot.speedLevel
		local speedText = "Speed " .. Theme.formatSpeed(snapshot.walkSpeed)
		if nextLevel then
			local gearedSpeed = nextLevel.walkSpeed * GearCatalog.getSpeedMultiplier(snapshot.equippedShoe)
			local carried = snapshot.carriedBoba
			local nextSpeed = if snapshot.carrying and carried
				then gearedSpeed * Catalog.getCarryMultiplier(carried.bobaId, carried.mutation)
				else gearedSpeed * (if snapshot.carrying then 0.75 else 1)
			speedText ..= " → " .. Theme.formatSpeed(
				nextSpeed * EventCatalog.getWalkSpeedMultiplier(snapshot.activeEvent)
			)
		end
		comparison.Text = speedText
		button.Text = if not nextLevel
			then "MAX"
			elseif nextLevel.requiredRebirth > snapshot.rebirthTier then "Rebirth " .. nextLevel.requiredRebirth
			else "Upgrade " .. Theme.money(nextLevel.cost)
		button.Interactable = nextLevel ~= nil
		button.BackgroundColor3 = if nextLevel and snapshot.cash >= nextLevel.cost then palette.shop else palette.muted
	end

	return { root = root, close = close, update = update }
end

return ShopModal
