--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette

local mutationOrder = { "Normal", "Gold", "Diamond", "Rainbow", "Galaxy" }
local milestoneTarget = math.ceil(0.75 * #Catalog.Bobas)
local SET_BONUS_PERCENT = 10

type ZoneSet = {
	id: string,
	bobas: { Catalog.Boba },
	panel: Frame,
	title: TextLabel,
	status: TextLabel,
}

local IndexModal = {}

function IndexModal.create(parent: Instance)
	local root, header, content, close = Theme.modal(parent, "Index", palette.index, 630, 490)
	local subtitle = Theme.label(header, "", 23)
	Theme.fitText(subtitle, 23)
	subtitle.TextXAlignment = Enum.TextXAlignment.Left

	local bonus = Theme.label(content, "Index bonus +0%", 22)
	bonus.Name = "IndexBonus"
	bonus.Size = UDim2.new(1, 0, 0, 30)

	local zoneSets: { ZoneSet } = {}
	for _, zone in Catalog.Zones do
		local panel = Theme.panel(content, "ZoneSet", zone.color, 10, 3)
		local title = Theme.label(panel, zone.name, 15)
		title.Name = "ZoneName"
		title.TextWrapped = true

		local bobas = Catalog.getBobasByZone(zone.id)
		local status = Theme.label(panel, string.format("0/%d", #bobas), 16)
		status.Name = "SetStatus"
		status.TextWrapped = true
		table.insert(zoneSets, { id = zone.id, bobas = bobas, panel = panel, title = title, status = status })
	end

	local search = Theme.searchBox(content)
	local count = Theme.label(content, "0 / " .. #Catalog.Bobas, 23)
	count.Name = "DiscoveryCount"
	count.AnchorPoint = Vector2.new(1, 0)

	local tabs: { TextButton } = {}
	local tabStrokes: { UIStroke } = {}
	for index, id in mutationOrder do
		local mutation = assert(Catalog.getMutation(id))
		local tab = Theme.button(content, id, mutation.color, 20)
		Theme.fitText(tab, 20)
		local selection = Theme.outline(tab, 2)
		selection.Color = Color3.new(1, 1, 1)
		selection.Enabled = false
		tabs[index] = tab
		tabStrokes[index] = selection
	end

	local grid = Instance.new("ScrollingFrame")
	grid.Name = "BobaGrid"
	grid.BackgroundTransparency = 1
	grid.BorderSizePixel = 0
	grid.CanvasSize = UDim2.fromOffset(0, 0)
	grid.AutomaticCanvasSize = Enum.AutomaticSize.Y
	grid.ScrollingDirection = Enum.ScrollingDirection.Y
	grid.ScrollBarThickness = 6
	grid.ScrollBarImageColor3 = palette.index
	grid.Parent = content

	local layout = Instance.new("UIGridLayout")
	layout.CellPadding = UDim2.fromOffset(9, 8)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = grid
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 4)
	padding.PaddingBottom = UDim.new(0, 4)
	padding.PaddingLeft = UDim.new(0, 4)
	padding.PaddingRight = UDim.new(0, 8)
	padding.Parent = grid

	local cards = {}
	for index, boba in Catalog.Bobas do
		local card = Theme.panel(grid, "Entry", palette.dark, 10, 3)
		card.LayoutOrder = index

		local name = Theme.label(card, "???", 18)
		name.Position = UDim2.fromOffset(3, 0)
		name.Size = UDim2.new(1, -6, 1, -24)
		name.TextWrapped = true
		Theme.fitText(name, 18)

		local rarity = Theme.label(card, boba.rarity, 15)
		rarity.AnchorPoint = Vector2.new(0, 1)
		rarity.Position = UDim2.fromScale(0, 1)
		rarity.Size = UDim2.new(1, 0, 0, 21)
		rarity.TextColor3 = boba.color:Lerp(Color3.new(1, 1, 1), 0.45)

		table.insert(cards, { card = card, name = name, viewport = nil :: ViewportFrame?, silhouette = true })
	end

	local empty = Theme.label(grid, "No matches", 22)
	empty.LayoutOrder = #Catalog.Bobas + 1
	empty.Visible = false

	local track, fill, milestone = Theme.progress(content, palette.index, 20)

	Theme.fitText(milestone, 20)
	local matches = #Catalog.Bobas
	local function resize()
		local phone = Theme.isPhone(root.AbsoluteSize)
		subtitle.Position = UDim2.fromOffset(if phone then 100 else 126, 0)
		subtitle.Size = UDim2.new(0, if phone then 92 else 150, 1, 0)

		local stacked = root.AbsoluteSize.X < Theme.PhoneWidth
		local narrow = root.AbsoluteSize.X < 370
		local columns = if stacked then 1 else #zoneSets
		local setHeight = if stacked then (if narrow then 44 else 26) else 102
		local rowStride = setHeight + 6
		local setsTop = 34
		local controlsTop = setsTop + math.ceil(#zoneSets / columns) * rowStride
		for index, set in zoneSets do
			local column = (index - 1) % columns
			local row = math.floor((index - 1) / columns)
			set.panel.Position = UDim2.new(column / columns, 2, 0, setsTop + row * rowStride)
			set.panel.Size = UDim2.new(1 / columns, -8, 0, setHeight)
			if stacked then
				local statusWidth = if narrow then 124 else 168
				set.title.Position = UDim2.fromOffset(6, 0)
				set.title.Size = UDim2.new(1, -statusWidth - 18, 1, 0)
				set.title.TextXAlignment = Enum.TextXAlignment.Left
				set.status.Position = UDim2.new(1, -statusWidth - 6, 0, 0)
				set.status.Size = UDim2.new(0, statusWidth, 1, 0)
				set.status.TextXAlignment = Enum.TextXAlignment.Right
			else
				set.title.Position = UDim2.fromOffset(4, 2)
				set.title.Size = UDim2.new(1, -8, 0, 38)
				set.title.TextXAlignment = Enum.TextXAlignment.Center
				set.status.Position = UDim2.fromOffset(4, 40)
				set.status.Size = UDim2.new(1, -8, 0, 60)
				set.status.TextXAlignment = Enum.TextXAlignment.Center
			end
		end
		search.Position = UDim2.fromOffset(if phone then 0 else 140, controlsTop + (if phone then 112 else 2))
		search.Size = UDim2.new(1, if phone then -85 else -249, 0, 52)
		count.Position = UDim2.new(1, 0, 0, controlsTop + (if phone then 112 else 0))
		count.Size = UDim2.fromOffset(if phone then 78 else 102, 48)
		for index, tab in tabs do
			if phone then
				tab.Position =
					UDim2.new(((index - 1) % 3) / 3, 2, 0, controlsTop + 2 + math.floor((index - 1) / 3) * 54)
				tab.Size = UDim2.new(1 / 3, -8, 0, 48)
			else
				tab.Position = UDim2.fromOffset(1, controlsTop + 2 + (index - 1) * 49)
				tab.Size = UDim2.fromOffset(122, 48)
			end
		end
		grid.Position = UDim2.fromOffset(if phone then 0 else 136, controlsTop + (if phone then 211 else 102))
		grid.Size = UDim2.new(
			1,
			if phone then 0 else -136,
			0,
			if phone then math.ceil(math.max(matches, 1) / 2) * 98 + 4 else 181
		)
		grid.ScrollingEnabled = not phone
		layout.CellSize = if phone then UDim2.new(0.5, -9, 0, 90) else UDim2.new(1 / 3, -9, 0, 90)
		track.Position = UDim2.fromOffset(if phone then 0 else 140, controlsTop + (if phone then 170 else 61))
		track.Size = UDim2.new(1, if phone then 0 else -140, 0, 34)
	end
	root:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	local selected = 1
	local discoveries: Theme.Discoveries = {}
	local function updateSets(snapshot: Theme.Snapshot)
		bonus.Text = string.format("Index bonus +%d%%", math.round(snapshot.indexIncomeBonus * 100))
		local completed: { [string]: boolean } = {}
		for _, zoneId in snapshot.completedIndexSets do
			completed[zoneId] = true
		end
		for _, set in zoneSets do
			if completed[set.id] then
				set.status.Text = string.format("SET COMPLETE +%d%%", SET_BONUS_PERCENT)
			else
				local discovered = 0
				for _, boba in set.bobas do
					for _, mutation in Catalog.Mutations do
						local known = discoveries[mutation.id]
						if known and known[boba.id] then
							discovered += 1
							break
						end
					end
				end
				set.status.Text = string.format("%d/%d", discovered, #set.bobas)
			end
		end
	end

	local function render(retryPreviews: boolean)
		local mutationId = mutationOrder[selected]
		local known = discoveries[mutationId] or {}
		local query = string.lower(search.Text)
		local discovered = 0
		matches = 0
		for index, boba in Catalog.Bobas do
			local entry = cards[index]
			local unlocked = known[boba.id] == true
			local visible = query == "" or (unlocked and string.find(string.lower(boba.name), query, 1, true) ~= nil)
			if unlocked then
				discovered += 1
			end
			if visible then
				matches += 1
			end

			entry.card.Visible = visible
			entry.card.BackgroundColor3 = if unlocked then boba.color else palette.dark
			entry.name.Text = if unlocked then boba.name else "???"
			entry.name.TextColor3 = if unlocked then Color3.new(1, 1, 1) else palette.muted
			local silhouette = not unlocked
			if entry.viewport and entry.silhouette ~= silhouette then
				entry.viewport:Destroy()
				entry.viewport = nil
			end
			if visible and retryPreviews and not entry.viewport then
				local preview = Theme.bobaViewport(entry.card, boba.assetName, silhouette)
				if preview then
					preview.Size = UDim2.new(1, 0, 1, -41)
					entry.viewport = preview
					entry.silhouette = silhouette
				end
			end
			local showPreview = entry.viewport ~= nil
			entry.name.Position = if showPreview then UDim2.new(0, 3, 1, -44) else UDim2.fromOffset(3, 0)
			entry.name.Size = if showPreview then UDim2.new(1, -6, 0, 24) else UDim2.new(1, -6, 1, -24)
		end

		empty.Visible = matches == 0
		resize()
		subtitle.Text = mutationId
		subtitle.TextColor3 = assert(Catalog.getMutation(mutationId)).color
		count.Text = string.format("%d / %d", discovered, #Catalog.Bobas)
		local progress = math.min(discovered, milestoneTarget)
		fill.Size = UDim2.fromScale(progress / milestoneTarget, 1)
		fill.BackgroundColor3 = subtitle.TextColor3
		milestone.Text = string.format("%s collection to 75%%  (%d / %d)", mutationId, progress, milestoneTarget)
		for index, stroke in tabStrokes do
			stroke.Enabled = index == selected
		end
	end

	for index, tab in tabs do
		tab.Activated:Connect(function()
			selected = index
			grid.CanvasPosition = Vector2.zero
			render(true)
		end)
	end
	search:GetPropertyChangedSignal("Text"):Connect(function()
		grid.CanvasPosition = Vector2.zero
		render(true)
	end)
	root:GetPropertyChangedSignal("Visible"):Connect(function()
		if not root.Visible then
			search:ReleaseFocus()
		end
	end)
	render(false)

	return {
		root = root,
		close = close,
		update = function(snapshot: Theme.Snapshot)
			discoveries = snapshot.index
			updateSets(snapshot)
			render(true)
		end,
	}
end

return IndexModal
