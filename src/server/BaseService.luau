--!strict

type Catalog = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog))
type StateService = typeof(require(script.Parent.PlayerStateService))
type PlayerState = typeof(require(script.Parent.PlayerStateService).createState())
type BobaVisuals = {
	cloneBoba: (string, string) -> Model?,
	clearCarriedVisual: (Player) -> (),
	playBurst: ("DepositBurst" | "BonkBurst", CFrame) -> (),
}

type Base = {
	collectZone: BasePart?,
	spawnPoint: BasePart?,
	ownerLabel: Instance?,
	anchors: { [number]: BasePart },
}

local BASE_COUNT = 8
local SLOT_COUNT = 10
local DEPOSIT_DISTANCE = 20
local COLLECT_COOLDOWN = 0.25

local catalog: Catalog
local playerState: StateService
local bobaVisuals: BobaVisuals
local map: Instance
local placedBobas: Folder

local bases: { [string]: Base } = {}
local owners: { [string]: Player } = {}
local placed: { [Player]: { Model } } = {}
local lastCollect: { [Player]: number } = {}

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

function BaseService.canDeposit(
	state: PlayerState,
	playerZ: number,
	safeZoneZ: number,
	distance: number
): (number?, string?)
	if not state.carrying then
		return nil, "Grab a Boba first."
	end
	if not state.baseId then
		return nil, "You need a cafe base to deposit a Boba."
	end
	if playerState.isOnRunway(playerZ, safeZoneZ) or not (distance <= DEPOSIT_DISTANCE) then
		return nil, "Bring your Boba to your own Collect Zone."
	end
	for slot = 1, SLOT_COUNT do
		local occupied = false
		for _, pedestal in state.pedestals do
			if pedestal.slot == slot then
				occupied = true
				break
			end
		end
		if not occupied then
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
		incomePerSec = 0,
	})
	state.discovered[carrying.bobaId .. ":" .. carrying.mutation] = true
	state.tutorialDone = true
	state.carrying = nil
	playerState.recalcStats(state)
end

function BaseService.accrueIncome(state: PlayerState, seconds: number)
	-- Earnings accumulate in a pending bank until the player collects whole cash.
	state.pendingCash += state.incomePerSec * seconds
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
	state.rebirthMulti = tier.cashMultiplier
	playerState.recalcStats(state)
	return true, "Rebirth complete! Your income multiplier is " .. tier.cashMultiplier .. "x."
end

local function clearPlaced(player: Player)
	local visuals = placed[player]
	if visuals then
		for _, model in visuals do
			model:Destroy()
		end
		placed[player] = nil
	end
end

local function getOwnedBase(player: Player, id: string?): Base?
	return if id and owners[id] == player then bases[id] else nil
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
	setOwnerText(bases[id].ownerLabel, player.DisplayName .. "'s Cafe")
end

function BaseService.removePlayer(player: Player, state: PlayerState)
	clearPlaced(player)
	lastCollect[player] = nil
	local id = state.baseId
	local base = getOwnedBase(player, id)
	if base then
		setOwnerText(base.ownerLabel, "OPEN CAFE")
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

function BaseService.deposit(player: Player, quiet: boolean?)
	local state = playerState.getState(player)
	local root = playerState.getLivingRoot(player)
	if not state or not root then
		return
	end
	local base = getOwnedBase(player, state.baseId)
	local collectZone = base and base.collectZone
	local distance = if collectZone then (root.Position - collectZone.Position).Magnitude else math.huge
	local slot, rejection = BaseService.canDeposit(state, root.Position.Z, playerState.getSafeZoneZ(map), distance)
	local carrying = state.carrying
	if not slot or not carrying then
		if not quiet and rejection then
			playerState.sendToast(player, rejection, "warning")
		end
		return
	end

	local anchor = base and base.anchors[slot]
	local model = if anchor then bobaVisuals.cloneBoba(carrying.bobaId, carrying.mutation) else nil
	if model and anchor then
		model:PivotTo(anchor.CFrame)
		model.Parent = placedBobas
		local visuals = placed[player] or {}
		placed[player] = visuals
		table.insert(visuals, model)
	end
	BaseService.depositState(state, slot)
	bobaVisuals.clearCarriedVisual(player)
	local effectAnchor = anchor or collectZone
	if effectAnchor then
		bobaVisuals.playBurst("DepositBurst", effectAnchor.CFrame)
	end
	playerState.applyWalkSpeed(player)
	playerState.syncPlayer(player)
	local boba = catalog.getBoba(carrying.bobaId)
	playerState.sendToast(player, "Deposited " .. (if boba then boba.name else "a Boba") .. "!", "success")
end

function BaseService.collectCash(player: Player)
	local state = playerState.getState(player)
	if not state then
		return
	end
	local now = os.clock()
	local amount = BaseService.collectState(state, now, lastCollect[player])
	if amount then
		lastCollect[player] = now
		playerState.syncPlayer(player)
		playerState.sendToast(player, "Collected " .. amount .. " cash.", "success")
	end
end

function BaseService.upgradeSpeed(player: Player)
	local state = playerState.getState(player)
	if not state then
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
	if not state then
		return
	end
	local reborn, message = BaseService.rebirthState(state)
	if reborn then
		clearPlaced(player)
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
		local pedestals = instance:FindFirstChild("Pedestals")
		for slot = 1, SLOT_COUNT do
			local pedestal = pedestals and pedestals:FindFirstChild("Pedestal_" .. slot)
			local anchor = pedestal and findPart(pedestal, "SlotAnchor")
			if anchor then
				anchors[slot] = anchor
			end
		end
		bases[id] = {
			collectZone = collectZone,
			spawnPoint = findPart(instance, "SpawnPoint"),
			ownerLabel = findOwnerLabel(instance),
			anchors = anchors,
		}
		if collectZone then
			collectZone.Touched:Connect(function(hit: BasePart)
				local character = hit:FindFirstAncestorOfClass("Model")
				local player = character and players:GetPlayerFromCharacter(character)
				if player and owners[id] == player then
					BaseService.deposit(player, true)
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
			for _, player in players:GetPlayers() do
				local state = playerState.getState(player)
				if state then
					BaseService.accrueIncome(state, seconds)
				end
			end
			playerState.syncAll()
		end
	end)
end

return BaseService
