--!strict

local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette

local GearModal = {}

function GearModal.create(parent: Instance)
	local root, _, content, close = Theme.modal(parent, "GEAR SHOP", palette.shop, 520, 301)

	local function section(text: string, y: number)
		local heading = Theme.label(content, text, 24)
		heading.Position = UDim2.fromOffset(0, y)
		heading.Size = UDim2.new(1, 0, 0, 28)
		heading.TextXAlignment = Enum.TextXAlignment.Left
	end

	section("Hit Gears", 0)
	local statuses: { [string]: TextLabel } = {}
	for index, gear in Theme.Gear do
		local card = Theme.panel(content, "GearItem", palette.tile, 10, 3)
		card.Position = UDim2.fromOffset(0, 34 + (index - 1) * 49)
		card.Size = UDim2.new(1, 0, 0, 42)

		local name = Theme.label(card, gear.name, 22)
		name.Position = UDim2.fromOffset(12, 0)
		name.Size = UDim2.new(1, -164, 1, 0)
		Theme.fitText(name, 22)
		name.TextXAlignment = Enum.TextXAlignment.Left

		local status = Theme.label(card, "", 18)
		status.AnchorPoint = Vector2.new(1, 0.5)
		status.Position = UDim2.new(1, -10, 0.5, 0)
		status.Size = UDim2.fromOffset(128, 28)
		Theme.fitText(status, 18)
		status.BackgroundColor3 = palette.body
		status.BackgroundTransparency = 0
		Theme.round(status, 10)
		statuses[gear.id] = status
	end

	section("Speed Gears", 133)
	local note = Theme.panel(content, "SpeedGearNote", palette.tile, 10, 3)
	note.Position = UDim2.fromOffset(0, 168)
	note.Size = UDim2.new(1, 0, 0, 42)
	local noteText = Theme.label(note, "Speed Gears — Coming Soon!", 22)
	noteText.Size = UDim2.fromScale(1, 1)
	Theme.fitText(noteText, 22)

	local function update(snapshot: Theme.Snapshot)
		for id, status in statuses do
			local owned = id == "BobaStrawBat" and snapshot.ownedGear[id] == true
			status.Text = if id == "TapiocaTrap" then "Coming Soon" elseif owned then "Owned" else "Locked"
			status.TextColor3 = if owned then palette.cash else palette.speed
		end
	end

	return { root = root, close = close, update = update }
end

return GearModal
