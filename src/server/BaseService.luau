--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BobaLevels = require(ReplicatedStorage.Shared.BobaLevels)
local CafeCatalog = require(ReplicatedStorage.Shared.CafeCatalog)
local EventCatalog = require(ReplicatedStorage.Shared.EventCatalog)

local CafeVisuals = require(script.Parent.CafeVisuals)
local PlayerStates = require(script.Parent.PlayerStateService)

type Catalog = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog))
type StateService = typeof(PlayerStates)
type PlayerState = PlayerStates.PlayerState
type OwnedBoba = PlayerStates.OwnedBoba
type Pedestal = PlayerStates.Pedestal
type StoredBoba = PlayerStates.StoredBoba
type Effect = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog).Effects[1])
type BobaVisuals = {
	cloneBoba: (string, string) -> Model?,
	clearCarriedVisual: (Player) -> (),
	attachBobaEffect: (Model | BasePart, string?, boolean?) -> Model?,
	revealCarriedEffect: (Player) -> boolean,
	playBurst: ("DepositBurst" | "BonkBurst", CFrame) -> (),
}

type Base = {
	collectZone: BasePart?,
	spawnPoint: BasePart?,
	ownerLabel: Instance?,
	anchors: { [number]: BasePart },
	placePrompts: { [number]: ProximityPrompt },
	unlockPrompts: { [number]: ProximityPrompt },
	locks: { [number]: Model },
	cafe: CafeVisuals.Cafe,
	upperConnections: { [number]: RBXScriptConnection },
}

type ShakeSelection = {
	slots: { [number]: boolean },
	count: number,
	targetSlot: number,
	highestMutationIndex: number,
	xp: number,
	bobaId: string,
	effect: string?,
}

local BASE_COUNT = 6
local DEPOSIT_DISTANCE = 20
local PLACE_DISTANCE = 10
local COLLECT_COOLDOWN = 0.25
local SLOT_RANGE_MESSAGE = "Choose a pedestal from 1 to " .. CafeCatalog.MaxSlots .. "."

local catalog: Catalog
local playerState: StateService
local bobaVisuals: BobaVisuals
local map: Instance
local placedBobas: Folder

local bases: { [string]: Base } = {}
local owners: { [string]: Player } = {}
local placed: { [Player]: { [number]: { Model } } } = {}
local lastCollect: { [Player]: number } = {}
local shakeRng: (() -> number)?
local refreshCafe: (string, Base, PlayerState?) -> ()

local BaseService = {}

function BaseService.claimBase<T>(assignments: { [string]: T }, owner: T, available: { [string]: Base }?): string?
	for index = 1, BASE_COUNT do
		local id = "Base_" .. index
		if assignments[id] == nil and (available == nil or available[id] ~= nil) then
			assignments[id] = owner
			return id
		end
	end
	return nil
end

function BaseService.releaseBase<T>(assignments: { [string]: T }, id: string?, owner: T)
	if id and assignments[id] == owner then
		assignments[id] = nil
	end
end

local function findPedestalIndex(state: PlayerState, slot: number): number?
	for index, pedestal in state.pedestals do
		if pedestal.slot == slot then
			return index
		end
	end
	return nil
end

local function isOccupied(state: PlayerState, slot: number): boolean
	return findPedestalIndex(state, slot) ~= nil
end

local function getSlotIndex(slot: unknown): number?
	if type(slot) == "number" and slot >= 1 and slot <= CafeCatalog.MaxSlots and slot % 1 == 0 then
		return slot
	end
	return nil
end

function BaseService.isSlotAvailable(state: PlayerState, slot: number): boolean
	return getSlotIndex(slot) ~= nil
		and (if slot <= catalog.MaxSlots then slot <= state.unlockedSlots else state.secondFloor)
end

local function getSlotLimit(state: PlayerState): number
	return if state.secondFloor then CafeCatalog.MaxSlots else state.unlockedSlots
end

local function findFreeSlot(state: PlayerState): number?
	for slot = 1, getSlotLimit(state) do
		if BaseService.isSlotAvailable(state, slot) and not isOccupied(state, slot) then
			return slot
		end
	end
	return nil
end

local function refreshPlacePrompts(base: Base, state: PlayerState?)
	for slot, prompt in base.placePrompts do
		prompt.Enabled = state ~= nil and BaseService.isSlotAvailable(state, slot) and not isOccupied(state, slot)
	end
end

local function cloneSeatLock(anchor: BasePart): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local props = assets and assets:FindFirstChild("Props")
	local template = props and props:FindFirstChild("PedestalLock")
	if not template or not template:IsA("Model") or not template.Archivable then
		return nil
	end

	local lock = template:Clone()
	local primary = lock:FindFirstChild("Base", true)
	if primary and primary:IsA("BasePart") then
		lock.PrimaryPart = primary
	end
	for _, instance in lock:GetDescendants() do
		if instance:IsA("LuaSourceContainer") or instance:IsA("ProximityPrompt") then
			instance:Destroy()
		elseif instance:IsA("BasePart") then
			instance.Anchored = true
			instance.CanCollide = false
			instance.CanTouch = false
			instance.CanQuery = false
		end
	end
	lock:PivotTo(anchor.CFrame * CFrame.new(0, anchor.Size.Y / 2, 0))
	lock.Parent = placedBobas
	return lock
end

local function refreshSeatUnlocks(base: Base, state: PlayerState?)
	for slot, prompt in base.unlockPrompts do
		prompt.Enabled = state ~= nil and slot == state.unlockedSlots + 1
		local lock = base.locks[slot]
		if state and not BaseService.isSlotAvailable(state, slot) then
			if not lock then
				local newLock = cloneSeatLock(base.anchors[slot])
				if newLock then
					base.locks[slot] = newLock
				end
			end
		elseif lock then
			lock:Destroy()
			base.locks[slot] = nil
		end
	end
end

function BaseService.canDeposit(
	state: PlayerState,
	playerZ: number,
	safeZoneZ: number,
	distance: number,
	slotIndex: number?
): (number?, string?)
	if slotIndex ~= nil then
		if not getSlotIndex(slotIndex) then
			return nil, SLOT_RANGE_MESSAGE
		end
		if not BaseService.isSlotAvailable(state, slotIndex) then
			return nil, "That seat is locked."
		end
		if isOccupied(state, slotIndex) then
			return nil, "That pedestal is occupied."
		end
	end
	if not state.carrying then
		return nil, "Grab a Boba first."
	end
	if not state.baseId then
		return nil, "You need a cafe base to deposit a Boba."
	end
	if playerState.isOnRunway(playerZ, safeZoneZ) or not (distance <= DEPOSIT_DISTANCE) then
		return nil, "Bring your Boba back to your own cafe and place it on a pedestal."
	end
	local slot = slotIndex or findFreeSlot(state)
	return slot, if slot then nil else "Your pedestals are full."
end

local function takeCarriedBoba(state: PlayerState): OwnedBoba
	local carrying = assert(state.carrying, "Expected a carried Boba")
	local boba = {
		uid = playerState.allocateBobaUid(state),
		bobaId = carrying.bobaId,
		mutation = carrying.mutation,
		effect = carrying.effect,
		xp = 0,
	}
	state.discovered[boba.bobaId .. ":" .. boba.mutation] = true
	state.carrying = nil
	return boba
end

function BaseService.depositState(state: PlayerState, slot: number): Pedestal
	assert(BaseService.isSlotAvailable(state, slot), "Cannot deposit into a locked or invalid slot")
	local pedestal = playerState.makePedestal(takeCarriedBoba(state), slot)
	table.insert(state.pedestals, pedestal)
	state.tutorialDone = true
	playerState.recalcStats(state)
	return pedestal
end

function BaseService.accrueIncome(state: PlayerState, seconds: number, eventId: string?)
	-- Pay the elapsed interval at its existing rate, then advance pedestal XP.
	state.pendingCash += state.incomePerSec * EventCatalog.getIncomeMultiplier(eventId) * seconds
	local leveledUp = false
	for _, pedestal in state.pedestals do
		if pedestal.xp < BobaLevels.MaxTotalXp then
			local previousLevel = BobaLevels.levelFromTotalXp(pedestal.xp)
			pedestal.xp = math.min(BobaLevels.MaxTotalXp, pedestal.xp + seconds * BobaLevels.XpPerSecond)
			leveledUp = leveledUp or BobaLevels.levelFromTotalXp(pedestal.xp) > previousLevel
		end
	end
	if leveledUp then
		playerState.recalcStats(state)
	end
end

function BaseService.formatPendingCash(pendingCash: number): (string, boolean)
	if pendingCash >= 1 and pendingCash < math.huge then
		return string.format("COLLECT $%.0f", math.floor(pendingCash)), true
	end
	return "COLLECT $0", false
end

function BaseService.collectState(state: PlayerState, now: number, previousCollect: number?): number?
	if previousCollect and now - previousCollect < COLLECT_COOLDOWN then
		return nil
	end
	local amount = math.floor(state.pendingCash)
	if amount < 1 then
		return nil
	end
	state.pendingCash -= amount
	state.cash += amount
	return amount
end

function BaseService.upgradeState(state: PlayerState): (boolean, string)
	local level = catalog.getSpeedLevel(state.speedLevel + 1)
	if not level then
		return false, "Your speed is already maxed out."
	end
	if state.rebirthLevel < level.requiredRebirth then
		return false, "Reach Rebirth " .. level.requiredRebirth .. " to unlock Speed Lv " .. level.level .. "!"
	end
	if state.cash < level.cost then
		return false, "You need " .. level.cost .. " cash to upgrade speed."
	end
	state.cash -= level.cost
	state.speedLevel = level.level
	playerState.recalcStats(state)
	return true, "Speed upgraded to level " .. level.level .. "."
end

function BaseService.rebirthState(state: PlayerState): (boolean, string)
	local tier = catalog.getRebirthTier(state.rebirthLevel + 1)
	if not tier then
		return false, "You have reached the highest rebirth tier."
	end
	if state.carrying ~= nil then
		return false, "Drop or place the Boba you're carrying before rebirthing!"
	end
	if state.cash < tier.requiredCash then
		return false, "You need " .. tier.requiredCash .. " cash to rebirth."
	end
	local keptPedestals: { Pedestal } = {}
	for slot, boba in playerState.getRebirthKeptBobas(state) do
		keptPedestals[slot] = playerState.makePedestal(boba, slot)
	end

	state.cash = 0
	state.pendingCash = 0
	state.speedLevel = 1
	state.pedestals = keptPedestals
	state.storage = {}
	state.rebirthLevel = tier.tier
	playerState.recalcStats(state)
	return true, "Rebirth complete! Your income multiplier is " .. tier.cashMultiplier .. "x."
end

local function clearPlacedSlot(player: Player, slot: number)
	local slots = placed[player]
	local visuals = slots and slots[slot]
	if visuals then
		for _, model in visuals do
			model:Destroy()
		end
		slots[slot] = nil
	end
end

local function clearPlaced(player: Player)
	local slots = placed[player]
	if slots then
		for slot in slots do
			clearPlacedSlot(player, slot)
		end
		placed[player] = nil
	end
end

local function getOwnedBase(player: Player, id: string?): Base?
	return if id and owners[id] == player then bases[id] else nil
end

local function getPendingCashSign(collectZone: BasePart?): BillboardGui?
	local sign = collectZone and collectZone:FindFirstChild("PendingCashSign")
	return if sign and sign:IsA("BillboardGui") then sign else nil
end

local function preparePendingCashSign(collectZone: BasePart?)
	if not collectZone then
		return
	end
	local sign = getPendingCashSign(collectZone) or Instance.new("BillboardGui")
	sign.Name = "PendingCashSign"
	sign.Adornee = collectZone
	sign.StudsOffset = Vector3.new(0, 4.5, 0)
	sign.AlwaysOnTop = false
	sign.MaxDistance = 90
	sign.Size = UDim2.fromOffset(220, 60)

	local label = sign:FindFirstChildOfClass("TextLabel") or Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextColor3 = Color3.fromRGB(162, 255, 96)
	local stroke = label:FindFirstChildOfClass("UIStroke") or Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(32, 24, 20)
	stroke.Thickness = 3
	stroke.Parent = label
	label.Parent = sign
	sign.Parent = collectZone
end

local function updatePendingCashSign(base: Base?, pendingCash: number)
	local sign = getPendingCashSign(base and base.collectZone)
	if not sign then
		return
	end
	local text, visible = BaseService.formatPendingCash(pendingCash)
	local label = sign:FindFirstChildOfClass("TextLabel")
	if label and label.Text ~= text then
		label.Text = text
	end
	if sign.Enabled ~= visible then
		sign.Enabled = visible
	end
end

local function setOwnerText(label: Instance?, text: string)
	if not label then
		return
	end
	if label:IsA("TextLabel") then
		label.Text = text
		return
	end
	if label:IsA("TextButton") then
		label.Text = text
	end
end

function BaseService.assignPlayer(player: Player, state: PlayerState)
	local id = state.baseId
	if not getOwnedBase(player, id) then
		id = BaseService.claimBase(owners, player, bases)
	end
	state.baseId = id
	if not id then
		playerState.sendToast(player, "All cafe bases are occupied.", "warning")
		return
	end
	local base = bases[id]
	setOwnerText(base.ownerLabel, player.DisplayName .. "'s Cafe")
	preparePendingCashSign(base.collectZone)
	updatePendingCashSign(base, state.pendingCash)
	refreshCafe(id, base, state)
	refreshPlacePrompts(base, state)
	refreshSeatUnlocks(base, state)
end

function BaseService.removePlayer(player: Player, state: PlayerState)
	clearPlaced(player)
	lastCollect[player] = nil
	local id = state.baseId
	local base = getOwnedBase(player, id)
	if id and base then
		refreshCafe(id, base, nil)
		refreshPlacePrompts(base, nil)
		refreshSeatUnlocks(base, nil)
		setOwnerText(base.ownerLabel, "OPEN CAFE")
		local sign = getPendingCashSign(base.collectZone)
		if sign then
			sign:Destroy()
		end
	end
	BaseService.releaseBase(owners, id, player)
	state.baseId = nil
end

function BaseService.spawnCharacter(player: Player, character: Model)
	local state = playerState.getState(player)
	local base = state and getOwnedBase(player, state.baseId)
	local spawn = base and base.spawnPoint
	if spawn and spawn:IsA("SpawnLocation") then
		player.RespawnLocation = spawn
	end
	if spawn and player.Character == character and playerState.getLivingRoot(player) then
		character:PivotTo(spawn.CFrame * CFrame.new(0, spawn.Size.Y / 2 + 3, 0))
	end
end

local function cloneCustomer(slot: number, anchor: BasePart): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local folder = assets and assets:FindFirstChild("Customers")
	if not folder then
		return nil
	end
	local customers: { Model } = {}
	for _, child in folder:GetChildren() do
		if child:IsA("Model") then
			table.insert(customers, child)
		end
	end
	if #customers == 0 then
		return nil
	end
	table.sort(customers, function(a, b)
		return a.Name < b.Name
	end)

	local customer = customers[(slot - 1) % #customers + 1]:Clone()
	local instances = customer:GetDescendants()
	table.insert(instances, customer)
	for _, instance in instances do
		if instance:IsA("BasePart") then
			instance.Anchored = true
			instance.CanCollide = false
			instance.CanTouch = false
		end
	end

	customer:PivotTo(anchor.CFrame * CFrame.new(0, anchor.Size.Y / 2, 0))
	return customer
end

local function spawnPlacedBoba(player: Player, base: Base, pedestal: Pedestal)
	local slot = pedestal.slot
	local anchor = base.anchors[slot]
	if not anchor then
		return
	end
	local slots = placed[player] or {}
	placed[player] = slots
	local visuals: { Model } = {}
	slots[slot] = visuals
	local model = bobaVisuals.cloneBoba(pedestal.bobaId, pedestal.mutation)
	if not model then
		local visual = bobaVisuals.attachBobaEffect(anchor, pedestal.effect)
		if visual then
			table.insert(visuals, visual)
		end
		return
	end
	local customer = cloneCustomer(slot, anchor)
	local cupAnchor = customer and customer:FindFirstChild("CupAnchor", true)
	if customer then
		customer:SetAttribute("PedestalSlot", slot)
		customer.Parent = placedBobas
		table.insert(visuals, customer)
	end
	model:PivotTo(if cupAnchor and cupAnchor:IsA("BasePart") then cupAnchor.CFrame else anchor.CFrame)
	model:SetAttribute("PedestalSlot", slot)
	bobaVisuals.attachBobaEffect(model, pedestal.effect)
	model.Parent = placedBobas
	table.insert(visuals, model)
end

function BaseService.restorePedestals(player: Player)
	local state = playerState.getState(player)
	if not state then
		return
	end
	playerState.recalcStats(state)
	local id = state.baseId
	local base = getOwnedBase(player, id)
	if id and base then
		clearPlaced(player)
		refreshSeatUnlocks(base, nil)
		refreshCafe(id, base, state)
		for _, pedestal in state.pedestals do
			if BaseService.isSlotAvailable(state, pedestal.slot) then
				spawnPlacedBoba(player, base, pedestal)
			end
		end
		refreshPlacePrompts(base, state)
		refreshSeatUnlocks(base, state)
		updatePendingCashSign(base, state.pendingCash)
	end
end

local function canAllocateBobaUid(player: Player, state: PlayerState): boolean
	if state.nextBobaUid > playerState.MaxBobaUid then
		playerState.sendToast(player, "Your cafe can't assign another Boba ID.", "warning")
		return false
	end
	return true
end

local function placeBoba(player: Player, state: PlayerState, base: Base, slot: number)
	local carrying = state.carrying
	if not carrying or not canAllocateBobaUid(player, state) then
		return
	end
	bobaVisuals.revealCarriedEffect(player)
	if not state.carrying then
		return
	end
	local pedestal = BaseService.depositState(state, slot)
	spawnPlacedBoba(player, base, pedestal)
	bobaVisuals.clearCarriedVisual(player)
	refreshPlacePrompts(base, state)
	local effectAnchor = base.anchors[slot] or base.collectZone
	if effectAnchor then
		bobaVisuals.playBurst("DepositBurst", effectAnchor.CFrame)
	end
	playerState.applyWalkSpeed(player)
	playerState.syncPlayer(player)
	local boba = catalog.getBoba(carrying.bobaId)
	playerState.sendToast(player, "Deposited " .. (if boba then boba.name else "a Boba") .. "!", "success")
end

local function getPlazaBase(player: Player): (PlayerState?, Base?)
	local state = playerState.getState(player)
	if not state or not playerState.isReady(player) then
		return nil, nil
	end
	local root = playerState.getLivingRoot(player)
	if not root then
		playerState.sendToast(player, "Wait until you respawn to manage your Bobas.", "warning")
		return nil, nil
	end
	if playerState.isOnRunway(root.Position.Z, playerState.getSafeZoneZ(map)) then
		playerState.sendToast(player, "Head back to the plaza first.", "warning")
		return nil, nil
	end
	local base = getOwnedBase(player, state.baseId)
	if not base then
		playerState.sendToast(player, "You need a cafe base first.", "warning")
	end
	return state, base
end

local function purchaseSlot(player: Player, slot: number, cost: number)
	local state, base = getPlazaBase(player)
	if not state or not base then
		return
	end
	if slot ~= state.unlockedSlots + 1 then
		playerState.sendToast(player, "Choose the next locked seat.", "warning")
		return
	end
	if state.cash < cost then
		playerState.sendToast(player, "You need more cash to unlock this seat.", "warning")
		return
	end
	state.cash -= cost
	state.unlockedSlots = slot
	refreshSeatUnlocks(base, state)
	refreshPlacePrompts(base, state)
	playerState.syncPlayer(player)
	playerState.sendToast(player, "Seat " .. slot .. " unlocked!", "success")
end

function BaseService.unlockSlot(player: Player, payload: { [string]: unknown })
	for key in payload do
		if key ~= "slotIndex" then
			playerState.sendToast(player, "Choose a seat to unlock.", "warning")
			return
		end
	end
	local slot = getSlotIndex(payload.slotIndex)
	local cost = slot and catalog.getSlotUnlockCost(slot)
	if not slot or not cost then
		playerState.sendToast(player, "Choose a seat to unlock.", "warning")
		return
	end
	purchaseSlot(player, slot, cost)
end

function BaseService.buySecondFloor(player: Player, payload: { [string]: unknown })
	if next(payload) ~= nil then
		playerState.sendToast(player, "That request didn't work. Try again!", "warning")
		return
	end
	local state, base = getPlazaBase(player)
	if not state or not base then
		return
	end
	if state.secondFloor then
		playerState.sendToast(player, "You already own the second floor.", "warning")
		return
	end
	if state.unlockedSlots ~= catalog.MaxSlots then
		playerState.sendToast(player, "Unlock all 10 ground seats first.", "warning")
		return
	end
	if state.cash < CafeCatalog.SecondFloorCost then
		playerState.sendToast(player, "You need more cash to buy the second floor.", "warning")
		return
	end
	state.cash -= CafeCatalog.SecondFloorCost
	state.secondFloor = true
	BaseService.restorePedestals(player)
	playerState.syncPlayer(player)
	playerState.sendToast(player, "Second floor unlocked!", "success")
end

local function getDecorationRequest(
	player: Player,
	payload: { [string]: unknown },
	allowDisplayed: boolean
): CafeCatalog.Decoration?
	for key in payload do
		if key ~= "decorationId" and not (allowDisplayed and key == "displayed") then
			playerState.sendToast(player, "That request didn't work. Try again!", "warning")
			return nil
		end
	end
	local decoration = CafeCatalog.getDecoration(payload.decorationId)
	if not decoration then
		playerState.sendToast(player, "Choose a cafe decoration.", "warning")
	end
	return decoration
end

function BaseService.buyDecoration(player: Player, payload: { [string]: unknown })
	local decoration = getDecorationRequest(player, payload, false)
	if not decoration then
		return
	end
	local state, base = getPlazaBase(player)
	if not state or not base then
		return
	end
	if state.ownedDecorations[decoration.id] then
		playerState.sendToast(player, "You already own this decoration.", "warning")
		return
	end
	if state.cash < decoration.price then
		playerState.sendToast(player, "You need more cash to buy this decoration.", "warning")
		return
	end
	state.cash -= decoration.price
	state.ownedDecorations[decoration.id] = true
	playerState.syncPlayer(player)
	playerState.sendToast(player, "Bought " .. decoration.name .. "!", "success")
end

function BaseService.setDecorationDisplayed(player: Player, payload: { [string]: unknown })
	local decoration = getDecorationRequest(player, payload, true)
	if not decoration then
		return
	end
	local displayed = payload.displayed
	if type(displayed) ~= "boolean" then
		playerState.sendToast(player, "Choose whether to display this decoration.", "warning")
		return
	end
	local state, base = getPlazaBase(player)
	if not state or not base then
		return
	end
	if not state.ownedDecorations[decoration.id] then
		playerState.sendToast(player, "Buy this decoration first.", "warning")
		return
	end
	local index = table.find(state.displayedDecorations, decoration.id)
	if displayed then
		if index then
			playerState.sendToast(player, "This decoration is already displayed.", "warning")
			return
		end
		if #state.displayedDecorations >= CafeCatalog.getDisplayLimit(state.secondFloor) then
			playerState.sendToast(player, "Your decoration display slots are full.", "warning")
			return
		end
		table.insert(state.displayedDecorations, decoration.id)
	elseif index then
		table.remove(state.displayedDecorations, index)
	else
		return
	end
	CafeVisuals.refreshDecorations(base.cafe, state.displayedDecorations)
	playerState.recalcStats(state)
	playerState.syncPlayer(player)
end

local function creditSale(player: Player, state: PlayerState, price: number)
	price *= EventCatalog.getSellMultiplier(playerState.getActiveEvent())
	state.cash += price
	playerState.sendToast(player, "Sold for $" .. price .. "!", "success")
	playerState.syncPlayer(player)
end

function BaseService.sellBoba(player: Player, payload: { [string]: unknown })
	local state, base = getPlazaBase(player)
	if not state or not base then
		return
	end
	local price = 0
	local mode = payload.mode
	if mode == "carried" then
		local carrying = state.carrying
		if not carrying then
			playerState.sendToast(player, "Grab a Boba to sell first.", "warning")
			return
		end
		bobaVisuals.revealCarriedEffect(player)
		if not state.carrying then
			return
		end
		price = catalog.getSellPrice(carrying.bobaId, carrying.mutation, carrying.effect)
		state.carrying = nil
		bobaVisuals.clearCarriedVisual(player)
	elseif mode == "slot" then
		local slot = getSlotIndex(payload.slotIndex)
		if not slot then
			playerState.sendToast(player, SLOT_RANGE_MESSAGE, "warning")
			return
		end
		if not BaseService.isSlotAvailable(state, slot) then
			playerState.sendToast(player, "That seat is locked.", "warning")
			return
		end
		local index = findPedestalIndex(state, slot)
		if not index then
			playerState.sendToast(player, "That pedestal is empty.", "warning")
			return
		end
		local pedestal = state.pedestals[index]
		price = catalog.getSellPrice(pedestal.bobaId, pedestal.mutation, pedestal.effect)
		table.remove(state.pedestals, index)
		clearPlacedSlot(player, slot)
	elseif mode == "all" then
		local sold = false
		for index = #state.pedestals, 1, -1 do
			local pedestal = state.pedestals[index]
			if BaseService.isSlotAvailable(state, pedestal.slot) then
				price += catalog.getSellPrice(pedestal.bobaId, pedestal.mutation, pedestal.effect)
				table.remove(state.pedestals, index)
				clearPlacedSlot(player, pedestal.slot)
				sold = true
			end
		end
		if not sold then
			playerState.sendToast(player, "Your pedestals are empty.", "warning")
			return
		end
	else
		playerState.sendToast(player, "Choose which Boba to sell.", "warning")
		return
	end
	playerState.recalcStats(state)
	if mode == "carried" then
		playerState.applyWalkSpeed(player)
	else
		refreshPlacePrompts(base, state)
	end
	creditSale(player, state, price)
end

local function getInventoryUid(player: Player, payload: { [string]: unknown }, allowSlot: boolean): number?
	for key in payload do
		if key ~= "uid" and not (allowSlot and key == "slotIndex") then
			playerState.sendToast(player, "That request didn't work. Try again!", "warning")
			return nil
		end
	end
	local uid = playerState.getBobaUid(payload.uid)
	if not uid then
		playerState.sendToast(player, "Choose a valid Boba ID.", "warning")
	end
	return uid
end

local function findBobaByUid(bobas: { StoredBoba } | { Pedestal }, uid: number): number?
	for index = 1, #bobas do
		if bobas[index].uid == uid then
			return index
		end
	end
	return nil
end

local function finishInventoryChange(player: Player, state: PlayerState, base: Base, message: string)
	playerState.recalcStats(state)
	refreshPlacePrompts(base, state)
	playerState.applyWalkSpeed(player)
	playerState.sendToast(player, message, "success")
	playerState.syncPlayer(player)
end

function BaseService.storeBoba(player: Player, payload: { [string]: unknown })
	local state, base = getPlazaBase(player)
	if not state or not base then
		return
	end
	if #state.storage >= playerState.StorageCap then
		playerState.sendToast(player, "Your Boba storage is full.", "warning")
		return
	end
	if next(payload) == nil then
		if not state.carrying then
			playerState.sendToast(player, "Grab a Boba to store first.", "warning")
			return
		end
		if not canAllocateBobaUid(player, state) then
			return
		end
		bobaVisuals.revealCarriedEffect(player)
		if not state.carrying then
			return
		end
		table.insert(state.storage, playerState.makeStoredBoba(state, takeCarriedBoba(state)))
		bobaVisuals.clearCarriedVisual(player)
	else
		local uid = getInventoryUid(player, payload, false)
		if not uid then
			return
		end
		local index = findBobaByUid(state.pedestals, uid)
		if not index then
			playerState.sendToast(player, "That Boba isn't on a pedestal.", "warning")
			return
		end
		local pedestal = state.pedestals[index]
		if not BaseService.isSlotAvailable(state, pedestal.slot) then
			playerState.sendToast(player, "That seat is locked.", "warning")
			return
		end
		table.remove(state.pedestals, index)
		table.insert(state.storage, playerState.makeStoredBoba(state, pedestal))
		clearPlacedSlot(player, pedestal.slot)
	end
	finishInventoryChange(player, state, base, "Boba stored!")
end

local function equipStoredBoba(player: Player, payload: { [string]: unknown }, swap: boolean)
	local state, base = getPlazaBase(player)
	if not state or not base then
		return
	end
	local uid = getInventoryUid(player, payload, true)
	if not uid then
		return
	end
	local explicitSlot = payload.slotIndex ~= nil or swap
	local slot = if explicitSlot then getSlotIndex(payload.slotIndex) else findFreeSlot(state)
	if not slot then
		local message = if explicitSlot then SLOT_RANGE_MESSAGE else "Your pedestals are full."
		playerState.sendToast(player, message, "warning")
		return
	end
	if not BaseService.isSlotAvailable(state, slot) then
		playerState.sendToast(player, "That seat is locked.", "warning")
		return
	end
	local storageIndex = findBobaByUid(state.storage, uid)
	if not storageIndex then
		playerState.sendToast(player, "That Boba isn't in storage.", "warning")
		return
	end
	local pedestalIndex = findPedestalIndex(state, slot)
	local boba = state.storage[storageIndex]
	local pedestal = playerState.makePedestal(boba, slot)
	if swap then
		if not pedestalIndex then
			playerState.sendToast(player, "That pedestal is empty.", "warning")
			return
		end
		state.storage[storageIndex] = playerState.makeStoredBoba(state, state.pedestals[pedestalIndex])
		state.pedestals[pedestalIndex] = pedestal
		clearPlacedSlot(player, slot)
	else
		if pedestalIndex then
			playerState.sendToast(player, "That pedestal is occupied.", "warning")
			return
		end
		table.remove(state.storage, storageIndex)
		table.insert(state.pedestals, pedestal)
	end
	spawnPlacedBoba(player, base, pedestal)
	finishInventoryChange(player, state, base, if swap then "Bobas swapped!" else "Boba equipped!")
end

function BaseService.equipBoba(player: Player, payload: { [string]: unknown })
	equipStoredBoba(player, payload, false)
end

function BaseService.swapBoba(player: Player, payload: { [string]: unknown })
	equipStoredBoba(player, payload, true)
end

function BaseService.equipBest(player: Player, payload: { [string]: unknown })
	local state, base = getPlazaBase(player)
	if not state or not base then
		return
	end
	if next(payload) ~= nil then
		playerState.sendToast(player, "That request didn't work. Try again!", "warning")
		return
	end
	local availableSlots = {}
	for slot = 1, getSlotLimit(state) do
		if BaseService.isSlotAvailable(state, slot) then
			table.insert(availableSlots, slot)
		end
	end
	if #availableSlots == 0 then
		playerState.sendToast(player, "You have no available pedestals.", "warning")
		return
	end
	local previous = {}
	local pedestals = {}
	local candidates: { StoredBoba } = {}
	for _, pedestal in state.pedestals do
		if BaseService.isSlotAvailable(state, pedestal.slot) then
			previous[pedestal.slot] = pedestal
			table.insert(candidates, pedestal)
		else
			table.insert(pedestals, pedestal)
		end
	end
	for _, boba in state.storage do
		table.insert(candidates, boba)
	end
	if #candidates == 0 then
		playerState.sendToast(player, "You have no Bobas to equip.", "warning")
		return
	end
	table.sort(candidates, function(a, b)
		if a.incomePerSec == b.incomePerSec then
			return a.uid < b.uid
		end
		return a.incomePerSec > b.incomePerSec
	end)
	local storage = {}
	for index, boba in candidates do
		local slot = availableSlots[index]
		if slot then
			table.insert(pedestals, playerState.makePedestal(boba, slot))
		else
			table.insert(storage, playerState.makeStoredBoba(state, boba))
		end
	end
	state.pedestals, state.storage = pedestals, storage
	for _, slot in availableSlots do
		local index = findPedestalIndex(state, slot)
		local boba = index and state.pedestals[index]
		local old = previous[slot]
		if (boba and boba.uid) ~= (old and old.uid) then
			clearPlacedSlot(player, slot)
			if boba then
				spawnPlacedBoba(player, base, boba)
			end
		end
	end
	finishInventoryChange(player, state, base, "Best Bobas equipped!")
end

function BaseService.sellStoredBoba(player: Player, payload: { [string]: unknown })
	local state, base = getPlazaBase(player)
	if not state or not base then
		return
	end
	local uid = getInventoryUid(player, payload, false)
	if not uid then
		return
	end
	local index = findBobaByUid(state.storage, uid)
	if not index then
		playerState.sendToast(player, "That Boba isn't in storage.", "warning")
		return
	end
	local boba = state.storage[index]
	table.remove(state.storage, index)
	creditSale(player, state, catalog.getSellPrice(boba.bobaId, boba.mutation, boba.effect))
end

function BaseService.setShakeRng(rng: (() -> number)?)
	shakeRng = rng
end

local function getShakeSelection(state: PlayerState, indices: unknown): (ShakeSelection?, string?)
	local limit = if state.secondFloor then CafeCatalog.MaxSlots else catalog.MaxSlots
	local lengthMessage = "Choose 3 to " .. limit .. " pedestals."
	if type(indices) ~= "table" then
		return nil, lengthMessage
	end
	local list = indices :: { [number]: unknown }
	local length = #list
	if length < 3 or length > limit then
		return nil, lengthMessage
	end
	local selected: { [number]: boolean } = {}
	local count, targetSlot, highestMutationIndex, highestXp = 0, limit, 0, 0
	local bobaId: string?
	local highestEffect: Effect?
	for key, value in list do
		local position = getSlotIndex(key)
		local slot = getSlotIndex(value)
		if not position or position > length or not slot or selected[slot] then
			return nil, "Choose different pedestals in a list."
		end
		if not BaseService.isSlotAvailable(state, slot) then
			return nil, "That seat is locked."
		end
		local index = findPedestalIndex(state, slot)
		if not index then
			return nil, "Choose pedestals with Bobas."
		end
		local pedestal = state.pedestals[index]
		if bobaId and bobaId ~= pedestal.bobaId then
			return nil, "Choose matching Bobas."
		end
		bobaId = pedestal.bobaId
		selected[slot] = true
		count += 1
		targetSlot = math.min(targetSlot, slot)
		highestMutationIndex = math.max(highestMutationIndex, catalog.getMutationIndex(pedestal.mutation) or 0)
		highestXp = math.max(highestXp, pedestal.xp)
		local effect = catalog.getEffect(pedestal.effect)
		if effect and (not highestEffect or effect.incomeMultiplier > highestEffect.incomeMultiplier) then
			highestEffect = effect
		end
	end
	if count ~= length or not bobaId then
		return nil, "Choose pedestals in a list with no gaps."
	end
	return {
		slots = selected,
		count = count,
		targetSlot = targetSlot,
		highestMutationIndex = highestMutationIndex,
		xp = highestXp,
		bobaId = bobaId,
		effect = if highestEffect then highestEffect.id else nil,
	},
		nil
end

function BaseService.shakeBobas(player: Player, payload: { [string]: unknown }, rng: (() -> number)?)
	local state, base = getPlazaBase(player)
	if not state or not base then
		return
	end
	local selection, rejection = getShakeSelection(state, payload.slotIndices)
	if not selection then
		playerState.sendToast(player, rejection or "Choose Bobas to shake.", "warning")
		return
	end
	local bobaId, targetSlot = selection.bobaId, selection.targetSlot
	if not BaseService.isSlotAvailable(state, targetSlot) then
		playerState.sendToast(player, "That seat is locked.", "warning")
		return
	end
	local boba = catalog.getBoba(bobaId)
	local mutation = catalog.Mutations[selection.highestMutationIndex]
	local nextMutation = mutation and catalog.getNextMutation(mutation.id)
	if not boba or not nextMutation then
		playerState.sendToast(player, "These Bobas can't upgrade further.", "warning")
		return
	end

	if not canAllocateBobaUid(player, state) then
		return
	end
	local roll = if rng then rng() elseif shakeRng then shakeRng() else math.random()
	local bonus = EventCatalog.getShakeBonus(playerState.getActiveEvent())
	local success = roll < math.min(1, catalog.getShakeSuccessChance(selection.count) + bonus)
	local result = if success then nextMutation.id else mutation.id
	for index = #state.pedestals, 1, -1 do
		local slot = state.pedestals[index].slot
		if selection.slots[slot] then
			table.remove(state.pedestals, index)
			clearPlacedSlot(player, slot)
		end
	end
	local pedestal = playerState.makePedestal({
		uid = playerState.allocateBobaUid(state),
		xp = selection.xp,
		bobaId = bobaId,
		mutation = result,
		effect = selection.effect,
	}, targetSlot)
	table.insert(state.pedestals, pedestal)
	if success then
		state.discovered[bobaId .. ":" .. result] = true
	end
	spawnPlacedBoba(player, base, pedestal)
	refreshPlacePrompts(base, state)
	playerState.recalcStats(state)
	if success then
		local anchor = base.anchors[targetSlot]
		if anchor then
			bobaVisuals.playBurst("DepositBurst", anchor.CFrame)
		end
		playerState.sendToast(player, "Shaker Success! Upgraded to " .. result .. " " .. boba.name .. "!", "success")
	else
		playerState.sendToast(player, "Shaker fizzled — kept 1 " .. boba.name .. "!", "warning")
	end
	playerState.syncPlayer(player)
end

function BaseService.deposit(player: Player, slotIndex: number?)
	local state = playerState.getState(player)
	local root = playerState.getLivingRoot(player)
	if not state or not playerState.isReady(player) or not root then
		return
	end
	local base = getOwnedBase(player, state.baseId)
	local collectZone = base and base.collectZone
	local distance = if collectZone then (root.Position - collectZone.Position).Magnitude else math.huge
	local slot, rejection =
		BaseService.canDeposit(state, root.Position.Z, playerState.getSafeZoneZ(map), distance, slotIndex)
	if base and slot then
		placeBoba(player, state, base, slot)
	elseif rejection then
		playerState.sendToast(player, rejection, "warning")
	end
end

function BaseService.collectCash(player: Player)
	local state = playerState.getState(player)
	if not state or not playerState.isReady(player) then
		return
	end
	local now = os.clock()
	local amount = BaseService.collectState(state, now, lastCollect[player])
	if amount then
		lastCollect[player] = now
		updatePendingCashSign(getOwnedBase(player, state.baseId), state.pendingCash)
		playerState.syncPlayer(player)
		playerState.sendToast(player, "Collected " .. amount .. " cash.", "success")
	end
end

function BaseService.upgradeSpeed(player: Player)
	local state = playerState.getState(player)
	if not state or not playerState.isReady(player) then
		return
	end
	local upgraded, message = BaseService.upgradeState(state)
	if upgraded then
		playerState.applyWalkSpeed(player)
		playerState.syncPlayer(player)
	end
	playerState.sendToast(player, message, if upgraded then "success" else "warning")
end

function BaseService.rebirth(player: Player)
	local state = playerState.getState(player)
	if not state or not playerState.isReady(player) then
		return
	end
	local reborn, message = BaseService.rebirthState(state)
	if reborn then
		BaseService.restorePedestals(player)
		playerState.applyWalkSpeed(player)
		playerState.syncPlayer(player)
	end
	playerState.sendToast(player, message, if reborn then "success" else "warning")
end

local function findPart(parent: Instance, name: string): BasePart?
	local part = parent:FindFirstChild(name)
	return if part and part:IsA("BasePart") then part else nil
end

local function findOwnerLabel(base: Instance): (TextLabel | TextButton)?
	local label = base:FindFirstChild("OwnerLabel", true)
	if label then
		if label:IsA("TextLabel") or label:IsA("TextButton") then
			return label
		end
		return label:FindFirstChildWhichIsA("TextLabel", true)
	end
	local sign = base:FindFirstChild("OwnerSign")
	if sign then
		local gui = sign:FindFirstChildWhichIsA("SurfaceGui", true) or sign:FindFirstChildWhichIsA("BillboardGui", true)
		return gui and gui:FindFirstChildWhichIsA("TextLabel", true)
	end
	return nil
end

local function prepareSlotPrompt(
	anchor: BasePart,
	name: string,
	actionText: string,
	objectText: string
): ProximityPrompt
	local promptParent = anchor:FindFirstChild("PromptPoint") or anchor
	local existing = promptParent:FindFirstChild(name)
	if (not existing or not existing:IsA("ProximityPrompt")) and promptParent ~= anchor then
		existing = anchor:FindFirstChild(name)
	end
	local prompt = if existing and existing:IsA("ProximityPrompt") then existing else Instance.new("ProximityPrompt")
	prompt.Name = name
	prompt.ActionText = actionText
	prompt.ObjectText = objectText
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = PLACE_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Enabled = false
	prompt.Parent = promptParent
	return prompt
end

local function preparePlacePrompt(id: string, slot: number, anchor: BasePart): (ProximityPrompt, RBXScriptConnection)
	local prompt = prepareSlotPrompt(anchor, "PlacePrompt", "Place", "Pedestal " .. slot)
	anchor.CanQuery = true
	local connection = prompt.Triggered:Connect(function(player: Player)
		local state = playerState.getState(player)
		if
			not state
			or not playerState.isReady(player)
			or state.baseId ~= id
			or not state.carrying
			or not BaseService.isSlotAvailable(state, slot)
			or isOccupied(state, slot)
		then
			return
		end
		local base = getOwnedBase(player, id)
		local root = playerState.getLivingRoot(player)
		if
			base
			and base.anchors[slot] == anchor
			and root
			and (root.Position - anchor.CFrame.Position).Magnitude <= PLACE_DISTANCE
			and not playerState.isOnRunway(root.Position.Z, playerState.getSafeZoneZ(map))
		then
			placeBoba(player, state, base, slot)
		end
	end)
	return prompt, connection
end

refreshCafe = function(id: string, base: Base, state: PlayerState?)
	if state and state.secondFloor then
		for slot, seat in CafeVisuals.showSecondFloor(base.cafe) do
			if not base.anchors[slot] then
				base.anchors[slot] = seat.anchor
				base.placePrompts[slot], base.upperConnections[slot] = preparePlacePrompt(id, slot, seat.anchor)
			end
		end
	else
		for slot, connection in base.upperConnections do
			connection:Disconnect()
			base.placePrompts[slot].Enabled = false
			base.placePrompts[slot] = nil
			base.anchors[slot] = nil
		end
		table.clear(base.upperConnections)
		CafeVisuals.hideSecondFloor(base.cafe)
	end
	CafeVisuals.refreshDecorations(base.cafe, state and state.displayedDecorations)
end

local function prepareUnlockPrompt(id: string, slot: number, anchor: BasePart, cost: number): ProximityPrompt
	local label = string.format("Seat %d - $%d,%03d", slot, math.floor(cost / 1000), cost % 1000)
	local prompt = prepareSlotPrompt(anchor, "UnlockPrompt", "Unlock Seat", label)
	prompt.HoldDuration = 0.75
	prompt.Triggered:Connect(function(player: Player)
		if owners[id] ~= player then
			return
		end
		local root = playerState.getLivingRoot(player)
		if root and (root.Position - anchor.Position).Magnitude <= PLACE_DISTANCE then
			purchaseSlot(player, slot, cost)
		end
	end)
	return prompt
end

function BaseService.init(
	bobaCatalog: Catalog,
	stateService: StateService,
	visuals: BobaVisuals,
	worldMap: Instance,
	folder: Folder
)
	catalog = bobaCatalog
	playerState = stateService
	bobaVisuals = visuals
	map = worldMap
	placedBobas = folder
	local players = game:GetService("Players")
	local container = map:FindFirstChild("Bases")
	for index = 1, BASE_COUNT do
		local id = "Base_" .. index
		local instance = container and container:FindFirstChild(id)
		if not instance then
			continue
		end
		local collectZone = findPart(instance, "CollectZone")
		local spawnPoint = findPart(instance, "SpawnPoint")
		local anchors: { [number]: BasePart } = {}
		local placePrompts: { [number]: ProximityPrompt } = {}
		local unlockPrompts: { [number]: ProximityPrompt } = {}
		local pedestals = instance:FindFirstChild("Pedestals")
		for slot = 1, catalog.MaxSlots do
			local pedestal = pedestals and pedestals:FindFirstChild("Pedestal_" .. slot)
			local anchor = pedestal and findPart(pedestal, "SlotAnchor")
			if anchor then
				anchors[slot] = anchor
				placePrompts[slot] = preparePlacePrompt(id, slot, anchor)
				local cost = catalog.getSlotUnlockCost(slot)
				if cost then
					unlockPrompts[slot] = prepareUnlockPrompt(id, slot, anchor, cost)
				end
			end
		end
		bases[id] = {
			collectZone = collectZone,
			spawnPoint = spawnPoint,
			ownerLabel = findOwnerLabel(instance),
			anchors = anchors,
			placePrompts = placePrompts,
			unlockPrompts = unlockPrompts,
			locks = {},
			cafe = CafeVisuals.new(instance, collectZone, spawnPoint),
			upperConnections = {},
		}
		if collectZone then
			collectZone.Touched:Connect(function(hit: BasePart)
				local character = hit:FindFirstAncestorOfClass("Model")
				local player = character and players:GetPlayerFromCharacter(character)
				if player and owners[id] == player then
					BaseService.collectCash(player)
				end
			end)
		end
	end

	task.spawn(function()
		local lastTick = os.clock()
		while true do
			task.wait(1)
			local now = os.clock()
			local seconds = math.floor(now - lastTick)
			if seconds == 0 then
				continue
			end
			lastTick += seconds
			local activeEvent = playerState.getActiveEvent()
			for _, player in players:GetPlayers() do
				local state = playerState.getState(player)
				if state and playerState.isReady(player) then
					BaseService.accrueIncome(state, seconds, activeEvent)
					updatePendingCashSign(getOwnedBase(player, state.baseId), state.pendingCash)
				end
			end
			playerState.syncAll()
		end
	end)
end

return BaseService
