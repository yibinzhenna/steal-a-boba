--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BobaLevels = require(ReplicatedStorage.Shared.BobaLevels)
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local EventCatalog = require(ReplicatedStorage.Shared.EventCatalog)
local SellModal = require(script.Parent.SellModal)
local Theme = require(script.Parent.UITheme)
local palette = Theme.Palette

local GAP = 8
local TOUCH = Theme.MinTouchTarget
local TILE_HEIGHT = 124
local DETAILS_HEIGHT = 262
local BACK_SPACE = 45

export type Requests = {
	requestStoreBoba: ({ uid: number? }) -> (),
	requestEquipBoba: ({ uid: number }) -> (),
	requestSwapBoba: ({ uid: number, slotIndex: number }) -> (),
	requestEquipBest: ({}) -> (),
	requestUnlockSlot: ({ slotIndex: number }) -> (),
	requestSellStoredBoba: ({ uid: number }) -> (),
	requestSell: (SellModal.Payload) -> (),
}

type Tile = {
	button: TextButton,
	outline: UIStroke,
	name: TextLabel,
	level: TextLabel,
	equipped: TextLabel,
	assetName: string?,
	preview: ViewportFrame?,
}

local InventoryModal = {}

local function text(parent: Instance, name: string, copy: string, size: number): TextLabel
	local label = Theme.label(parent, copy, size)
	label.Name = name
	Theme.fitText(label, size)
	return label
end

local function action(parent: Instance, name: string, copy: string, color: Color3): TextButton
	local button = Theme.button(parent, copy, color, 18)
	button.Name = name
	button.TextWrapped = true
	Theme.fitText(button, 18)
	return button
end

local function makeTile(grid: ScrollingFrame, uid: number): Tile
	local button = Instance.new("TextButton")
	button.Name = "Boba_" .. string.format("%.0f", uid)
	button.Text = ""
	Theme.round(button, 10)
	local outline = Theme.outline(button, 3)

	local name = text(button, "BobaName", "", 18)
	name.TextWrapped = true
	local level = text(button, "Level", "", 15)
	level.Position = UDim2.new(0, 4, 1, -22)
	level.Size = UDim2.new(0.4, -4, 0, 18)
	local equipped = text(button, "Equipped", "Equipped", 14)
	equipped.Position = UDim2.new(0.4, 0, 1, -22)
	equipped.Size = UDim2.new(0.6, -4, 0, 18)
	button.Parent = grid
	return { button = button, outline = outline, name = name, level = level, equipped = equipped }
end

local function updateTile(tile: Tile, owned: Theme.OwnedBoba, slot: number?, order: number)
	local boba = assert(Catalog.getBoba(owned.bobaId))
	if tile.assetName ~= boba.assetName then
		if tile.preview then
			tile.preview:Destroy()
			tile.preview = nil
		end
		tile.assetName = boba.assetName
	end
	-- Replicated cup models can arrive after their first snapshot.
	if not tile.preview then
		local preview = Theme.bobaViewport(tile.button, boba.assetName, false)
		if preview then
			preview.Name = "Preview"
			preview.Position = UDim2.fromOffset(4, 2)
			preview.Size = UDim2.new(1, -8, 1, -48)
			tile.preview = preview
		end
	end
	tile.button.BackgroundColor3 = if tile.preview then palette.tile else boba.color
	tile.button.LayoutOrder = order
	tile.name.Text = boba.name
	tile.name.Position = if tile.preview then UDim2.new(0, 4, 1, -46) else UDim2.fromOffset(4, 2)
	tile.name.Size = if tile.preview then UDim2.new(1, -8, 0, 24) else UDim2.new(1, -8, 1, -24)
	tile.level.Text = "Lv " .. owned.level
	tile.equipped.Visible = slot ~= nil
end

function InventoryModal.create(parent: Instance, requests: Requests)
	local root, header, content, close = Theme.modal(parent, "INVENTORY", palette.inventory, 720, 490)
	local body = header.Parent :: Frame
	local equippedCount = text(content, "EquippedCount", "", 19)
	local storageCount = text(content, "StorageCount", "", 19)
	local equipBest = action(content, "EquipBest", "Equip Best", palette.inventory)
	local storeCarried = action(content, "StoreCarried", "Store carried Boba", palette.index)
	local unlockSeat = action(content, "UnlockSeat", "", palette.rebirth)
	storeCarried.Visible = false
	unlockSeat.Visible = false
	local cafe = action(content, "Cafe", "Cafe", palette.shop)
	local headerActions = { equipBest, unlockSeat, storeCarried, cafe }

	local grid = Instance.new("ScrollingFrame")
	grid.Name = "InventoryGrid"
	grid.BackgroundTransparency = 1
	grid.BorderSizePixel = 0
	grid.CanvasSize = UDim2.fromOffset(0, 0)
	grid.AutomaticCanvasSize = Enum.AutomaticSize.Y
	grid.ScrollingDirection = Enum.ScrollingDirection.Y
	grid.ScrollBarThickness = 6
	grid.ScrollBarImageColor3 = palette.inventory
	grid.VerticalScrollBarInset = Enum.ScrollBarInset.Always
	grid.Parent = content

	local layout = Instance.new("UIGridLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.CellPadding = UDim2.fromOffset(GAP, GAP)
	layout.Parent = grid
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 4)
	padding.PaddingBottom = UDim.new(0, 4)
	padding.PaddingLeft = UDim.new(0, 4)
	padding.PaddingRight = UDim.new(0, 4)
	padding.Parent = grid

	local empty = text(content, "Empty", "No Bobas yet", 22)
	local details = Theme.panel(content, "BobaDetails", palette.tile, 10, 3)
	details.Visible = false
	local detailName = text(details, "BobaName", "", 24)
	local back = action(details, "Back", "Back to inventory", palette.settings)

	local function stat(name: string): TextLabel
		local label = text(details, name, "", 17)
		label.Size = UDim2.new(0.5, -16, 0, 24)
		return label
	end

	detailName.Size = UDim2.new(1, -16, 0, 32)
	back.Position = UDim2.fromOffset(8, 6)
	back.Size = UDim2.fromOffset(134, TOUCH)

	local rarity = stat("Rarity")
	local mutation = stat("Mutation")
	local effect = stat("Effect")
	local level = stat("Level")
	local income = stat("Income")
	local price = stat("SellPrice")
	local detailStats = { rarity, mutation, effect, level, income, price }
	local track, fill, xpLabel = Theme.progress(details, palette.inventory, 15)
	track.Size = UDim2.new(1, -16, 0, 28)

	local move = action(details, "Move", "", palette.inventory)
	move.Size = UDim2.new(0.5, -12, 0, TOUCH)
	local sell = action(details, "Sell", "", palette.red)
	sell.Size = move.Size

	local tiles: { [number]: Tile } = {}
	local ownedByUid: { [number]: Theme.OwnedBoba } = {}
	local slots: { [number]: number } = {}
	local weakest: Theme.EquippedBoba? = nil
	local selectedUid: number? = nil
	local hasFreeSlot = true
	local nextSeat: number? = nil
	local sellMultiplier = 1
	local sellArmed = false

	local function resize()
		-- Theme.modal reserves four pixels on each side and space for its scrollbar.
		local width = body.Size.X.Offset + content.Size.X.Offset - GAP - content.ScrollBarThickness
		local height = body.Size.Y.Offset + content.Size.Y.Offset - 8
		local twoRows = width < 500
		local headerItems: { GuiObject } = { equippedCount, storageCount }
		for _, button in headerActions do
			if button.Visible then
				table.insert(headerItems, button)
			end
		end
		for index, item in headerItems do
			local secondRow = twoRows and index > 2
			local columns = if secondRow then #headerItems - 2 elseif twoRows then 2 else #headerItems
			local column = if secondRow then index - 3 else index - 1
			item.Position = UDim2.new(column / columns, 4, 0, if secondRow then TOUCH + GAP else 0)
			item.Size = UDim2.new(1 / columns, -8, 0, TOUCH)
		end

		local top = if twoRows then 2 * (TOUCH + GAP) else TOUCH + GAP
		local split = width >= 540 and height >= top + 4 + DETAILS_HEIGHT - BACK_SPACE
		local splitDetails = split and details.Visible
		grid.Visible = (split or not details.Visible) and next(tiles) ~= nil
		back.Visible = details.Visible and not grid.Visible
		grid.Position = UDim2.fromOffset(0, top)
		local gridHeight = math.max(TOUCH, height - top)
		grid.Size = UDim2.new(if splitDetails then 0.55 else 1, 0, 0, gridHeight)
		local columns = if splitDetails or width < 385 then 2 elseif width < 560 then 3 else 4
		layout.CellSize = UDim2.new(1 / columns, -GAP, 0, math.clamp(gridHeight - GAP, TOUCH, TILE_HEIGHT))
		empty.Visible = next(tiles) == nil
		empty.Position = grid.Position
		empty.Size = UDim2.new(1, 0, 0, TOUCH)
		details.Position = UDim2.new(if splitDetails then 0.55 else 0, 4, 0, top + 4)
		local backSpace = if splitDetails then 0 else BACK_SPACE
		details.Size = UDim2.new(if splitDetails then 0.45 else 1, -8, 0, DETAILS_HEIGHT - BACK_SPACE + backSpace)
		detailName.Position = UDim2.fromOffset(8, 6 + backSpace)
		for index, label in detailStats do
			local column = (index - 1) % 2
			local row = math.floor((index - 1) / 2)
			label.Position = UDim2.new(column * 0.5, 8, 0, 41 + row * 24 + backSpace)
		end
		track.Position = UDim2.fromOffset(8, 118 + backSpace)
		move.Position = UDim2.fromOffset(8, 158 + backSpace)
		sell.Position = UDim2.new(0.5, 4, 0, 158 + backSpace)
	end

	local function updateDetails()
		local boba = if selectedUid then ownedByUid[selectedUid] else nil
		if not boba then
			details.Visible = false
			return
		end
		local info = assert(Catalog.getBoba(boba.bobaId))
		local effectInfo = Catalog.getEffect(boba.effect)
		details.Visible = true
		detailName.Text = info.name
		rarity.Text = info.rarity
		rarity.TextColor3 = info.color:Lerp(Color3.new(1, 1, 1), 0.45)
		mutation.Text = boba.mutation
		effect.Text = "Effect: " .. (if effectInfo then effectInfo.id else "None")
		effect.TextColor3 = if effectInfo then effectInfo.color else Color3.new(1, 1, 1)
		level.Text = "Lv " .. boba.level
		income.Text = Theme.money(boba.incomePerSec) .. "/s"
		local sellPrice = Theme.money(boba.sellPrice * sellMultiplier)
		price.Text = "Value " .. sellPrice
		sell.Text = if sellArmed then "Confirm?" else "Sell " .. sellPrice

		local maxed = boba.level == BobaLevels.MaxLevel
		local total = boba.xp + boba.xpToNext
		fill.Size = UDim2.fromScale(if maxed then 1 elseif total > 0 then boba.xp / total else 0, 1)
		xpLabel.Text = if maxed then "MAX" else string.format("%.0f / %.0f XP", boba.xp, total)

		move.Visible = true
		if slots[boba.uid] then
			move.Text = "Unequip"
		elseif hasFreeSlot then
			move.Text = "Equip"
		elseif weakest then
			move.Text = "Swap: " .. assert(Catalog.getBoba(weakest.bobaId)).name
		else
			move.Visible = false
		end
	end

	local function resetSell()
		sellArmed = false
		updateDetails()
	end

	local function selectBoba(uid: number?)
		if selectedUid == uid then
			return
		end
		if selectedUid and tiles[selectedUid] then
			tiles[selectedUid].outline.Color = palette.outline
		end
		selectedUid = uid
		if uid then
			tiles[uid].outline.Color = Color3.new(1, 1, 1)
		end
		resetSell()
		content.CanvasPosition = Vector2.zero
		resize()
	end

	back.Activated:Connect(function()
		selectBoba(nil)
	end)
	equipBest.Activated:Connect(function()
		if root.Visible then
			requests.requestEquipBest({})
		end
	end)
	unlockSeat.Activated:Connect(function()
		if root.Visible and nextSeat then
			requests.requestUnlockSlot({ slotIndex = nextSeat })
		end
	end)
	storeCarried.Activated:Connect(function()
		if root.Visible and storeCarried.Visible then
			requests.requestStoreBoba({})
		end
	end)
	move.Activated:Connect(function()
		local uid = selectedUid
		if not root.Visible or not uid or not move.Visible then
			return
		end
		if slots[uid] then
			requests.requestStoreBoba({ uid = uid })
		elseif hasFreeSlot then
			requests.requestEquipBoba({ uid = uid })
		elseif weakest then
			requests.requestSwapBoba({ uid = uid, slotIndex = weakest.slot })
		end
	end)
	sell.Activated:Connect(function()
		local uid = selectedUid
		if not root.Visible or not uid then
			return
		end
		if not sellArmed then
			sellArmed = true
			updateDetails()
			return
		end
		resetSell()
		local slot = slots[uid]
		if slot then
			requests.requestSell({ mode = "slot", slotIndex = slot })
		else
			requests.requestSellStoredBoba({ uid = uid })
		end
	end)

	local function update(snapshot: Theme.Snapshot)
		local equipped = table.clone(snapshot.equippedBobas)
		table.sort(equipped, function(a, b)
			return a.slot < b.slot
		end)
		local stored = table.clone(snapshot.storage)
		table.sort(stored, function(a, b)
			if a.incomePerSec == b.incomePerSec then
				return a.uid < b.uid
			end
			return a.incomePerSec > b.incomePerSec
		end)
		storageCount.Text = string.format("Storage %d/%d", #stored, snapshot.storageCap)
		storeCarried.Visible = snapshot.carrying
		local slotToUnlock = snapshot.unlockedSlots + 1
		local unlockCost = Catalog.getSlotUnlockCost(slotToUnlock)
		nextSeat = if unlockCost then slotToUnlock else nil
		unlockSeat.Visible = nextSeat ~= nil
		unlockSeat.Text = if unlockCost then "Unlock seat " .. Theme.money(unlockCost) else ""
		sellMultiplier = EventCatalog.getSellMultiplier(snapshot.activeEvent)

		table.clear(ownedByUid)
		table.clear(slots)
		weakest = nil
		local occupiedUnlocked = 0
		local seatCount = if snapshot.secondFloor then snapshot.maxSlot else snapshot.unlockedSlots
		for _, boba in equipped do
			slots[boba.uid] = boba.slot
			if boba.slot > seatCount then
				continue
			end
			occupiedUnlocked += 1
			if
				not weakest
				or boba.incomePerSec < weakest.incomePerSec
				or (boba.incomePerSec == weakest.incomePerSec and boba.uid < weakest.uid)
			then
				weakest = boba
			end
		end
		equippedCount.Text = string.format("Equipped %d/%d", occupiedUnlocked, seatCount)
		hasFreeSlot = occupiedUnlocked < seatCount

		local function upsert(boba: Theme.OwnedBoba, order: number)
			local uid = boba.uid
			ownedByUid[uid] = boba
			local tile = tiles[uid]
			if not tile then
				local created = makeTile(grid, uid)
				created.button.Activated:Connect(function()
					if root.Visible and ownedByUid[uid] then
						selectBoba(uid)
					end
				end)
				tiles[uid] = created
				tile = created
			end
			updateTile(tile, boba, slots[uid], order)
		end
		for order, boba in equipped do
			upsert(boba, order)
		end
		for order, boba in stored do
			upsert(boba, #equipped + order)
		end
		for uid, tile in tiles do
			if not ownedByUid[uid] then
				tile.button:Destroy()
				tiles[uid] = nil
			end
		end
		if selectedUid and not ownedByUid[selectedUid] then
			selectBoba(nil)
		else
			updateDetails()
			resize()
		end
	end

	body:GetPropertyChangedSignal("Size"):Connect(resize)
	root:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	resize()
	return { root = root, close = close, update = update, resetSell = resetSell, cafe = cafe }
end

return InventoryModal
