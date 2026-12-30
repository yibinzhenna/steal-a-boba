--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local EventCatalog = require(ReplicatedStorage.Shared.EventCatalog)

type Catalog = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog))
type StateService = typeof(require(script.Parent.PlayerStateService))
type PlayerState = typeof(require(script.Parent.PlayerStateService).createState())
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
}

type ShakeSelection = {
	slots: { [number]: boolean },
	count: number,
	targetSlot: number,
	highestMutationIndex: number,
	bobaId: string,
	effect: string?,
}

local BASE_COUNT = 6
local SLOT_COUNT = 10
local DEPOSIT_DISTANCE = 20
local PLACE_DISTANCE = 10
local COLLECT_COOLDOWN = 0.25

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
	if type(slot) == "number" and slot >= 1 and slot <= SLOT_COUNT and slot % 1 == 0 then
		return slot
	end
	return nil
end

local function refreshPlacePrompts(base: Base, state: PlayerState?)
	for slot, prompt in base.placePrompts do
		prompt.Enabled = state ~= nil and not isOccupied(state, slot)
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
			return nil, "Choose a pedestal from 1 to 10."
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
	if slotIndex then
		return slotIndex, nil
	end
	for slot = 1, SLOT_COUNT do
		if not isOccupied(state, slot) then
			return slot, nil
		end
	end
	return nil, "Your pedestals are full."
end

function BaseService.depositState(state: PlayerState, slot: number)
	local carrying = assert(state.carrying, "Deposit requires a carried Boba")
	table.insert(state.pedestals, {
		slot = slot,
		bobaId = carrying.bobaId,
		mutation = carrying.mutation,
		effect = carrying.effect,
		incomePerSec = 0,
	})
	state.discovered[carrying.bobaId .. ":" .. carrying.mutation] = true
	state.tutorialDone = true
	state.carrying = nil
	playerState.recalcStats(state)
end

function BaseService.accrueIncome(state: PlayerState, seconds: number, eventId: string?)
	-- Earnings accumulate in a pending bank until the player collects whole cash.
	state.pendingCash += state.incomePerSec * EventCatalog.getIncomeMultiplier(eventId) * seconds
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
	if state.cash < tier.requiredCash then
		return false, "You need " .. tier.requiredCash .. " cash to rebirth."
	end
	state.cash = 0
	state.pendingCash = 0
	table.clear(state.pedestals)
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
	local id = BaseService.claimBase(owners, player, bases)
	state.baseId = id
	if not id then
		playerState.sendToast(player, "All cafe bases are occupied.", "warning")
		return
	end
	local base = bases[id]
	setOwnerText(base.ownerLabel, player.DisplayName .. "'s Cafe")
	preparePendingCashSign(base.collectZone)
	updatePendingCashSign(base, state.pendingCash)
	refreshPlacePrompts(base, state)
end

function BaseService.removePlayer(player: Player, state: PlayerState)
	clearPlaced(player)
	lastCollect[player] = nil
	local id = state.baseId
	local base = getOwnedBase(player, id)
	if base then
		refreshPlacePrompts(base, nil)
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

local function spawnPlacedBoba(
	player: Player,
	base: Base,
	slot: number,
	bobaId: string,
	mutation: string,
	effect: string?
)
	local anchor = base.anchors[slot]
	if not anchor then
		return
	end
	local slots = placed[player] or {}
	placed[player] = slots
	local visuals: { Model } = {}
	slots[slot] = visuals
	local model = bobaVisuals.cloneBoba(bobaId, mutation)
	if not model then
		local visual = bobaVisuals.attachBobaEffect(anchor, effect)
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
	bobaVisuals.attachBobaEffect(model, effect)
	model.Parent = placedBobas
	table.insert(visuals, model)
end

function BaseService.restorePedestals(player: Player)
	local state = playerState.getState(player)
	if not state then
		return
	end
	playerState.recalcStats(state)
	local base = getOwnedBase(player, state.baseId)
	if base then
		clearPlaced(player)
		for _, pedestal in state.pedestals do
			spawnPlacedBoba(player, base, pedestal.slot, pedestal.bobaId, pedestal.mutation, pedestal.effect)
		end
		refreshPlacePrompts(base, state)
		updatePendingCashSign(base, state.pendingCash)
	end
end

local function placeBoba(player: Player, state: PlayerState, base: Base, slot: number)
	local carrying = state.carrying
	if not carrying then
		return
	end
	bobaVisuals.revealCarriedEffect(player)
	if not state.carrying then
		return
	end
	spawnPlacedBoba(player, base, slot, carrying.bobaId, carrying.mutation, carrying.effect)
	BaseService.depositState(state, slot)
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
	local root = playerState.getLivingRoot(player)
	if not state or not playerState.isReady(player) or not root then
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
			playerState.sendToast(player, "Choose a pedestal from 1 to 10.", "warning")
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
		if #state.pedestals == 0 then
			playerState.sendToast(player, "Your pedestals are empty.", "warning")
			return
		end
		for _, pedestal in state.pedestals do
			price += catalog.getSellPrice(pedestal.bobaId, pedestal.mutation, pedestal.effect)
		end
		table.clear(state.pedestals)
		clearPlaced(player)
	else
		playerState.sendToast(player, "Choose which Boba to sell.", "warning")
		return
	end
	price *= EventCatalog.getSellMultiplier(playerState.getActiveEvent())
	state.cash += price
	playerState.recalcStats(state)
	if mode == "carried" then
		playerState.applyWalkSpeed(player)
	else
		refreshPlacePrompts(base, state)
	end
	playerState.sendToast(player, "Sold for $" .. price .. "!", "success")
	playerState.syncPlayer(player)
end

function BaseService.setShakeRng(rng: (() -> number)?)
	shakeRng = rng
end

local function getShakeSelection(state: PlayerState, indices: unknown): (ShakeSelection?, string?)
	if type(indices) ~= "table" then
		return nil, "Choose 3 to 10 pedestals."
	end
	local list = indices :: { [number]: unknown }
	local length = #list
	if length < 3 or length > SLOT_COUNT then
		return nil, "Choose 3 to 10 pedestals."
	end
	local selected: { [number]: boolean } = {}
	local count, targetSlot, highestMutationIndex = 0, SLOT_COUNT, 0
	local bobaId: string?
	local highestEffect: Effect?
	for key, value in list do
		local position = getSlotIndex(key)
		local slot = getSlotIndex(value)
		if not position or position > length or not slot or selected[slot] then
			return nil, "Choose different pedestals in a list."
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
	local boba = catalog.getBoba(bobaId)
	local mutation = catalog.Mutations[selection.highestMutationIndex]
	local nextMutation = mutation and catalog.getNextMutation(mutation.id)
	if not boba or not nextMutation then
		playerState.sendToast(player, "These Bobas can't upgrade further.", "warning")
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
	table.insert(state.pedestals, {
		slot = targetSlot,
		bobaId = bobaId,
		mutation = result,
		effect = selection.effect,
		incomePerSec = 0,
	})
	spawnPlacedBoba(player, base, targetSlot, bobaId, result, selection.effect)
	refreshPlacePrompts(base, state)
	playerState.recalcStats(state)
	if success then
		state.discovered[bobaId .. ":" .. result] = true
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
		playerState.applyWalkSpeed(player)
		clearPlaced(player)
		local base = getOwnedBase(player, state.baseId)
		if base then
			refreshPlacePrompts(base, state)
			updatePendingCashSign(base, state.pendingCash)
		end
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

local function preparePlacePrompt(id: string, slot: number, anchor: BasePart): ProximityPrompt
	local promptParent = anchor:FindFirstChild("PromptPoint") or anchor
	local existing = promptParent:FindFirstChild("PlacePrompt")
	if (not existing or not existing:IsA("ProximityPrompt")) and promptParent ~= anchor then
		existing = anchor:FindFirstChild("PlacePrompt")
	end
	local prompt = if existing and existing:IsA("ProximityPrompt") then existing else Instance.new("ProximityPrompt")
	prompt.Name = "PlacePrompt"
	prompt.ActionText = "Place"
	prompt.ObjectText = "Pedestal " .. tostring(slot)
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = PLACE_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Enabled = false
	anchor.CanQuery = true
	prompt.Triggered:Connect(function(player: Player)
		local state = playerState.getState(player)
		if
			not state
			or not playerState.isReady(player)
			or state.baseId ~= id
			or not state.carrying
			or isOccupied(state, slot)
		then
			return
		end
		local base = getOwnedBase(player, id)
		local root = playerState.getLivingRoot(player)
		if
			base
			and root
			and (root.Position - anchor.Position).Magnitude <= PLACE_DISTANCE
			and not playerState.isOnRunway(root.Position.Z, playerState.getSafeZoneZ(map))
		then
			placeBoba(player, state, base, slot)
		end
	end)
	prompt.Parent = promptParent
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
		local anchors: { [number]: BasePart } = {}
		local placePrompts: { [number]: ProximityPrompt } = {}
		local pedestals = instance:FindFirstChild("Pedestals")
		for slot = 1, SLOT_COUNT do
			local pedestal = pedestals and pedestals:FindFirstChild("Pedestal_" .. slot)
			local anchor = pedestal and findPart(pedestal, "SlotAnchor")
			if anchor then
				anchors[slot] = anchor
				placePrompts[slot] = preparePlacePrompt(id, slot, anchor)
			end
		end
		bases[id] = {
			collectZone = collectZone,
			spawnPoint = findPart(instance, "SpawnPoint"),
			ownerLabel = findOwnerLabel(instance),
			anchors = anchors,
			placePrompts = placePrompts,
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
