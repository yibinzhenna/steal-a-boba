--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette

local ShopModal = {}

function ShopModal.create(parent: Instance, requestUpgrade: () -> ())
	local root, _, content, close = Theme.modal(parent, "SPEED SHOP", palette.shop, 520, 315)
	local speed = Theme.panel(content, "SpeedUpgrade", palette.tile, 12, 3)
	speed.Size = UDim2.new(1, 0, 0, 89)

	local title = Theme.label(speed, "", 26)
	title.Position = UDim2.fromOffset(14, 9)
	title.Size = UDim2.new(1, -192, 0, 34)
	title.TextXAlignment = Enum.TextXAlignment.Left
	local comparison = Theme.label(speed, "", 20)
	comparison.Position = UDim2.fromOffset(14, 45)
	comparison.Size = title.Size
	comparison.TextXAlignment = Enum.TextXAlignment.Left

	local button = Theme.button(speed, "Upgrade", palette.shop, 22)
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -10, 0.5, 0)
	button.Size = UDim2.fromOffset(152, 55)
	button.Activated:Connect(requestUpgrade)

	local gearTitle = Theme.label(content, "Gear", 24)
	gearTitle.Position = UDim2.fromOffset(0, 96)
	gearTitle.Size = UDim2.new(1, 0, 0, 29)
	gearTitle.TextXAlignment = Enum.TextXAlignment.Left
	local statuses = {}
	for index, gear in Theme.Gear do
		local card = Theme.panel(content, "GearItem", palette.tile, 10, 3)
		card.Position = UDim2.fromOffset(0, 130 + (index - 1) * 50)
		card.Size = UDim2.new(1, 0, 0, 44)
		local name = Theme.label(card, gear.name, 21)
		name.Position = UDim2.fromOffset(12, 0)
		name.Size = UDim2.new(1, -144, 1, 0)
		name.TextXAlignment = Enum.TextXAlignment.Left
		local status = Theme.label(card, "Owned", 18)
		status.AnchorPoint = Vector2.new(1, 0)
		status.Position = UDim2.new(1, -12, 0, 0)
		status.Size = UDim2.fromOffset(120, 44)
		status.TextXAlignment = Enum.TextXAlignment.Right
		statuses[gear.id] = status
	end

	local function update(snapshot: Theme.Snapshot)
		local nextLevel = Catalog.SpeedLevels[snapshot.speedLevel + 1]
		title.Text = "Speed Level " .. snapshot.speedLevel
		comparison.Text = if nextLevel
			then string.format("Speed %g → %g", snapshot.walkSpeed, nextLevel.walkSpeed)
			else string.format("Speed %g", snapshot.walkSpeed)
		button.Text = if nextLevel then "Upgrade " .. Theme.money(nextLevel.cost) else "MAX"
		button.Interactable = nextLevel ~= nil
		button.BackgroundColor3 = if nextLevel and snapshot.cash >= nextLevel.cost then palette.shop else palette.muted
		for id, label in statuses do
			local owned = snapshot.ownedGear[id] == true
			label.Text = if owned then "Owned" else "Unavailable"
			label.TextColor3 = if owned then palette.cash else palette.speed
		end
	end

	return { root = root, close = close, update = update }
end

return ShopModal
