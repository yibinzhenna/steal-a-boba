--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette

local mutationOrder = { "Normal", "Gold", "Diamond", "Rainbow", "Galaxy" }
local milestoneTarget = math.ceil(0.75 * #Catalog.Bobas)

local IndexModal = {}

function IndexModal.create(parent: Instance)
	local root, header, content, close = Theme.modal(parent, "Index", palette.index, 630, 372)
	local subtitle = Theme.label(header, "", 23)
	subtitle.Position = UDim2.fromOffset(126, 0)
	subtitle.Size = UDim2.fromOffset(150, 66)
	subtitle.TextXAlignment = Enum.TextXAlignment.Left

	local search = Theme.searchBox(content)
	search.Position = UDim2.fromOffset(140, 2)
	search.Size = UDim2.new(1, -249, 0, 52)
	local count = Theme.label(content, "0 / " .. #Catalog.Bobas, 23)
	count.AnchorPoint = Vector2.new(1, 0)
	count.Position = UDim2.fromScale(1, 0)
	count.Size = UDim2.fromOffset(102, 48)

	local tabs: { TextButton } = {}
	local tabStrokes: { UIStroke } = {}
	for index, id in mutationOrder do
		local mutation = assert(Catalog.getMutation(id))
		local tab = Theme.button(content, id, mutation.color, 20)
		tab.Position = UDim2.fromOffset(1, 2 + (index - 1) * 56)
		tab.Size = UDim2.fromOffset(122, 51)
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
	grid.Position = UDim2.fromOffset(136, 61)
	grid.Size = UDim2.new(1, -136, 1, -104)
	grid.CanvasSize = UDim2.fromOffset(0, 0)
	grid.AutomaticCanvasSize = Enum.AutomaticSize.Y
	grid.ScrollingDirection = Enum.ScrollingDirection.Y
	grid.ScrollBarThickness = 6
	grid.ScrollBarImageColor3 = palette.index
	grid.Parent = content

	local layout = Instance.new("UIGridLayout")
	layout.CellSize = UDim2.new(1 / 3, -9, 0, 90)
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
	track.AnchorPoint = Vector2.new(0, 1)
	track.Position = UDim2.new(0, 140, 1, 0)
	track.Size = UDim2.new(1, -140, 0, 34)

	local selected = 1
	local discoveries: Theme.Discoveries = {}
	local function render(retryPreviews: boolean)
		local mutationId = mutationOrder[selected]
		local known = discoveries[mutationId] or {}
		local query = string.lower(search.Text)
		local discovered = 0
		local matches = 0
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
		subtitle.Text = mutationId
		subtitle.TextColor3 = assert(Catalog.getMutation(mutationId)).color
		count.Text = string.format("%d / %d", discovered, #Catalog.Bobas)
		local progress = math.min(discovered, milestoneTarget)
		fill.Size = UDim2.fromScale(progress / milestoneTarget, 1)
		fill.BackgroundColor3 = subtitle.TextColor3
		milestone.Text = "Collect 75% " .. mutationId .. string.format(" Bobas  (%d / %d)", progress, milestoneTarget)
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
			render(true)
		end,
	}
end

return IndexModal
