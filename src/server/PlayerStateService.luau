--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BobaLevels = require(ReplicatedStorage.Shared.BobaLevels)
local CafeCatalog = require(ReplicatedStorage.Shared.CafeCatalog)
local EventCatalog = require(ReplicatedStorage.Shared.EventCatalog)
local GearCatalog = require(ReplicatedStorage.Shared.GearCatalog)

type CarryingSnapshot = { bobaId: string, mutation: string, pickupId: string, effect: string? }
export type Carrying = CarryingSnapshot & { revealed: boolean? }
export type OwnedBoba = { uid: number, bobaId: string, mutation: string, effect: string?, xp: number }
export type StoredBoba = OwnedBoba & { incomePerSec: number }
export type Pedestal = StoredBoba & { slot: number }
type BobaSnapshot = StoredBoba & { level: number, xpToNext: number, sellPrice: number }
export type OfflineEarnings = { secondsAway: number, amount: number }
export type RebirthKeptBoba = {
	uid: number,
	bobaId: string,
	mutation: string,
	effect: string?,
	level: number,
	income: number,
}
export type RebirthNextTier = {
	tier: number,
	cashMultiplier: number,
	unlockedSpeedLevels: { number },
	unlockedShoes: { string },
}
export type RebirthPreview = {
	keptBobas: { RebirthKeptBoba },
	cost: number?,
	nextTier: RebirthNextTier?,
	resets: { string },
}
export type Settings = { cameraShake: boolean, gearVisible: boolean, soundEnabled: boolean }

type PlayerProgress = {
	cash: number,
	pendingCash: number,
	incomePerSec: number,
	speedLevel: number,
	walkSpeed: number,
	rebirthLevel: number,
	rebirthMulti: number,
	unlockedZone: number,
	unlockedSlots: number,
	secondFloor: boolean,
	ownedDecorations: { [string]: boolean },
	displayedDecorations: { string },
	baseId: string?,
	-- Each discovery is keyed by bobaId .. ":" .. mutation.
	discovered: { [string]: boolean },
	tutorialDone: boolean,
	trapCharges: number,
	ownedGear: { [string]: boolean },
	equippedShoe: string?,
	settings: Settings,
}

export type PlayerState = PlayerProgress & {
	carrying: Carrying?,
	pedestals: { Pedestal },
	storage: { StoredBoba },
	nextBobaUid: number,
	redeemedCodes: { [string]: boolean },
}
export type Snapshot = PlayerProgress & {
	offlineEarnings: OfflineEarnings?,
	rebirthPreview: RebirthPreview,
	completedIndexSets: { string },
	indexIncomeBonus: number,
	nextSlotCost: number?,
	secondFloorCost: number,
	maxSlot: number,
	decorationSlots: number,
	decorationBonus: number,
	carrying: CarryingSnapshot?,
	pedestals: { BobaSnapshot & { slot: number } },
	storage: { BobaSnapshot },
	storageCap: number,
	rushHourRemaining: number,
	isRushHour: boolean,
	activeEvent: string?,
	eventRemaining: number,
	cashPerSecond: number,
}

type Catalog = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog))
type RushHourProvider = () -> (number, boolean)

local states: { [Player]: PlayerState } = {}
local carrySlows: { [Player]: { carry: Carrying, humanoid: Humanoid, untilTime: number, multiplier: number } } = {}
local loading: { [Player]: boolean } = {}
local frozen: { [Player]: boolean } = {}
local offlineEarnings: { [Player]: OfflineEarnings } = {}
local catalog: Catalog
local stateSync: RemoteEvent
local toast: RemoteEvent
local rushHourProvider: RushHourProvider = function()
	return 0, false
end

local eventProvider: () -> (string?, number) = function()
	return nil, 0
end

local PlayerStateService = {
	StorageCap = 30,
	MaxBobaUid = 2 ^ 53 - 1,
	RebirthKeepCount = 3,
}

function PlayerStateService.getBobaUid(value: unknown): number?
	return if type(value) == "number"
			and value >= 1
			and value <= PlayerStateService.MaxBobaUid
			and value % 1 == 0
		then value
		else nil
end

function PlayerStateService.allocateBobaUid(state: PlayerState): number
	local uid = state.nextBobaUid
	assert(uid <= PlayerStateService.MaxBobaUid, "Boba uid counter exhausted")
	state.nextBobaUid += 1
	return uid
end

function PlayerStateService.makePedestal(boba: OwnedBoba, slot: number): Pedestal
	return {
		slot = slot,
		uid = boba.uid,
		bobaId = boba.bobaId,
		mutation = boba.mutation,
		effect = boba.effect,
		xp = boba.xp,
		incomePerSec = 0,
	}
end

function PlayerStateService.init(bobaCatalog: Catalog, stateRemote: RemoteEvent, toastRemote: RemoteEvent)
	catalog = bobaCatalog
	stateSync = stateRemote
	toast = toastRemote
end

function PlayerStateService.createState(): PlayerState
	local speed = catalog.SpeedLevels[1]
	local rebirth = catalog.RebirthTiers[1]
	local ownedGear: { [string]: boolean } = {}
	for id, gear in GearCatalog.Gear do
		ownedGear[id] = gear.ownedByDefault
	end
	return {
		cash = 0,
		pendingCash = 0,
		incomePerSec = 0,
		speedLevel = speed.level,
		walkSpeed = speed.walkSpeed,
		rebirthLevel = rebirth.tier,
		rebirthMulti = rebirth.cashMultiplier,
		unlockedZone = 1,
		unlockedSlots = catalog.StartingSlots,
		secondFloor = false,
		ownedDecorations = {},
		displayedDecorations = {},
		carrying = nil,
		baseId = nil,
		pedestals = {},
		storage = {},
		nextBobaUid = 1,
		discovered = {},
		tutorialDone = false,
		trapCharges = GearCatalog.StartingTrapCharges,
		ownedGear = ownedGear,
		equippedShoe = nil,
		settings = { cameraShake = true, gearVisible = true, soundEnabled = true },
		redeemedCodes = {},
	}
end

function PlayerStateService.addPlayer(player: Player, loadPending: boolean?): PlayerState
	local state = states[player]
	if not state then
		state = PlayerStateService.createState()
		states[player] = state
		if loadPending then
			loading[player] = true
		end
	end
	return state
end

function PlayerStateService.isReady(player: Player): boolean
	return states[player] ~= nil and not loading[player] and not frozen[player]
end

function PlayerStateService.isFrozen(player: Player): boolean
	return frozen[player] == true
end

function PlayerStateService.freezePlayer(player: Player)
	frozen[player] = true
	offlineEarnings[player] = nil
end

function PlayerStateService.setOfflineEarnings(player: Player, earnings: OfflineEarnings)
	offlineEarnings[player] = earnings
end

function PlayerStateService.finishLoading(player: Player)
	local state = states[player]
	if state then
		player:SetAttribute("UnlockedZone", state.unlockedZone)
	end
	loading[player] = nil
end

function PlayerStateService.removePlayer(player: Player)
	loading[player] = nil
	frozen[player] = nil
	offlineEarnings[player] = nil
	states[player] = nil
	carrySlows[player] = nil
end

function PlayerStateService.getState(player: Player): PlayerState?
	return states[player]
end

local function isBobaDiscovered(discovered: { [string]: boolean }, bobaId: string): boolean
	for _, mutation in catalog.Mutations do
		if discovered[bobaId .. ":" .. mutation.id] == true then
			return true
		end
	end
	return false
end

local function getIndexSets(discovered: { [string]: boolean }): ({ string }, number)
	local completed: { string } = {}
	for _, zone in catalog.Zones do
		local bobas = catalog.getBobasByZone(zone.id)
		if #bobas == 2 and isBobaDiscovered(discovered, bobas[1].id) and isBobaDiscovered(discovered, bobas[2].id) then
			table.insert(completed, zone.id)
		end
	end
	return completed, math.min(#completed, 5) / 10
end

local function getBobaIncome(rebirthLevel: number, boba: OwnedBoba, indexBonus: number, decorationBonus: number): number
	return catalog.computeIncome(
		boba.bobaId,
		boba.mutation,
		rebirthLevel,
		boba.effect,
		BobaLevels.incomeMultiplier(BobaLevels.levelFromTotalXp(boba.xp)),
		indexBonus,
		decorationBonus
	) or 0
end

function PlayerStateService.getPedestalIncome(
	pedestals: { OwnedBoba & { slot: number } },
	rebirthLevel: number,
	discovered: { [string]: boolean },
	displayedDecorations: { string }?
): number
	local _, indexBonus = getIndexSets(discovered)
	local decorationBonus = if displayedDecorations then CafeCatalog.sumDisplayedBonuses(displayedDecorations) else 0
	local income = 0
	for _, pedestal in pedestals do
		income += getBobaIncome(rebirthLevel, pedestal, indexBonus, decorationBonus)
	end
	return income
end

local function copyStoredBoba(boba: OwnedBoba, income: number): StoredBoba
	return {
		uid = boba.uid,
		bobaId = boba.bobaId,
		mutation = boba.mutation,
		effect = boba.effect,
		xp = boba.xp,
		incomePerSec = income,
	}
end

function PlayerStateService.makeStoredBoba(state: PlayerState, boba: OwnedBoba): StoredBoba
	local _, indexBonus = getIndexSets(state.discovered)
	local decorationBonus = CafeCatalog.sumDisplayedBonuses(state.displayedDecorations)
	return copyStoredBoba(boba, getBobaIncome(state.rebirthLevel, boba, indexBonus, decorationBonus))
end

function PlayerStateService.getRebirthKeptBobas(state: PlayerState): { StoredBoba }
	local _, indexBonus = getIndexSets(state.discovered)
	local decorationBonus = CafeCatalog.sumDisplayedBonuses(state.displayedDecorations)
	local ranked: { { boba: StoredBoba, income: number, slot: number } } = {}
	for _, pedestal in state.pedestals do
		table.insert(ranked, {
			boba = pedestal,
			income = getBobaIncome(state.rebirthLevel, pedestal, indexBonus, decorationBonus),
			slot = pedestal.slot,
		})
	end
	for _, boba in state.storage do
		table.insert(ranked, {
			boba = boba,
			income = getBobaIncome(state.rebirthLevel, boba, indexBonus, decorationBonus),
			-- Storage sorts after every pedestal on an income and XP tie.
			slot = math.huge,
		})
	end
	table.sort(ranked, function(a, b)
		if a.income ~= b.income then
			return a.income > b.income
		elseif a.boba.xp ~= b.boba.xp then
			return a.boba.xp > b.boba.xp
		elseif a.slot ~= b.slot then
			return a.slot < b.slot
		end
		return a.boba.uid < b.boba.uid
	end)
	local kept: { StoredBoba } = {}
	for index = 1, math.min(#ranked, PlayerStateService.RebirthKeepCount) do
		local entry = ranked[index]
		kept[index] = copyStoredBoba(entry.boba, entry.income)
	end
	return kept
end

function PlayerStateService.recalcStats(state: PlayerState)
	local _, indexBonus = getIndexSets(state.discovered)
	local decorationBonus = CafeCatalog.sumDisplayedBonuses(state.displayedDecorations)
	local income = 0
	for _, pedestal in state.pedestals do
		pedestal.incomePerSec = getBobaIncome(state.rebirthLevel, pedestal, indexBonus, decorationBonus)
		income += pedestal.incomePerSec
	end
	state.incomePerSec = income
	for _, boba in state.storage do
		boba.incomePerSec = getBobaIncome(state.rebirthLevel, boba, indexBonus, decorationBonus)
	end
	local rebirth = catalog.getRebirthTier(state.rebirthLevel) or catalog.RebirthTiers[1]
	state.rebirthMulti = rebirth.cashMultiplier
	local speed = catalog.getSpeedLevel(state.speedLevel) or catalog.SpeedLevels[1]
	local carried = state.carrying
	state.walkSpeed = speed.walkSpeed
		* GearCatalog.getSpeedMultiplier(state.equippedShoe)
		* (if carried then catalog.getCarryMultiplier(carried.bobaId, carried.mutation) else 1)
end

function PlayerStateService.setRushHourProvider(provider: RushHourProvider)
	rushHourProvider = provider
end

function PlayerStateService.setEventProvider(provider: () -> (string?, number))
	eventProvider = provider
end

function PlayerStateService.getActiveEvent(): string?
	local activeEvent = eventProvider()
	return activeEvent
end

local function getBobaSnapshot(boba: StoredBoba): BobaSnapshot
	local level, xp, xpToNext = BobaLevels.progress(boba.xp)
	return {
		uid = boba.uid,
		bobaId = boba.bobaId,
		mutation = boba.mutation,
		effect = boba.effect,
		level = level,
		xp = xp,
		xpToNext = xpToNext,
		incomePerSec = boba.incomePerSec,
		sellPrice = catalog.getSellPrice(boba.bobaId, boba.mutation, boba.effect),
	}
end

local function getRebirthPreview(state: PlayerState): RebirthPreview
	local keptBobas: { RebirthKeptBoba } = {}
	for index, boba in PlayerStateService.getRebirthKeptBobas(state) do
		local level = BobaLevels.progress(boba.xp)
		keptBobas[index] = {
			uid = boba.uid,
			bobaId = boba.bobaId,
			mutation = boba.mutation,
			effect = boba.effect,
			level = level,
			income = boba.incomePerSec,
		}
	end
	local nextRebirth = catalog.getRebirthTier(state.rebirthLevel + 1)
	local nextTier: RebirthNextTier?
	if nextRebirth then
		nextTier = {
			tier = nextRebirth.tier,
			cashMultiplier = nextRebirth.cashMultiplier,
			unlockedSpeedLevels = catalog.getUnlockedSpeedLevels(nextRebirth.tier),
			unlockedShoes = GearCatalog.getUnlockedShoes(nextRebirth.tier),
		}
	end
	return {
		keptBobas = keptBobas,
		cost = if nextRebirth then nextRebirth.requiredCash else nil,
		nextTier = nextTier,
		resets = { "cash", "pendingCash", "speedLevel", "otherBobas" },
	}
end

function PlayerStateService.getSnapshot(player: Player): Snapshot?
	local state = states[player]
	if not state then
		return nil
	end
	local carrying = state.carrying
	-- Inventory shows individual rates. Weather boosts only the cafe total.
	local pedestals: { BobaSnapshot & { slot: number } } = table.create(#state.pedestals)
	for index, pedestal in state.pedestals do
		pedestals[index] = getBobaSnapshot(pedestal) :: BobaSnapshot & { slot: number }
		pedestals[index].slot = pedestal.slot
	end
	local storage: { BobaSnapshot } = table.create(#state.storage)
	for index, boba in state.storage do
		storage[index] = getBobaSnapshot(boba)
	end
	local rushHourRemaining, isRushHour = rushHourProvider()
	local activeEvent, eventRemaining = eventProvider()
	local income = state.incomePerSec * EventCatalog.getIncomeMultiplier(activeEvent)
	local completedIndexSets, indexIncomeBonus = getIndexSets(state.discovered)
	return {
		offlineEarnings = if not loading[player] then offlineEarnings[player] else nil,
		cash = state.cash,
		pendingCash = state.pendingCash,
		incomePerSec = income,
		cashPerSecond = income,
		speedLevel = state.speedLevel,
		walkSpeed = state.walkSpeed * EventCatalog.getWalkSpeedMultiplier(activeEvent),
		rebirthLevel = state.rebirthLevel,
		rebirthMulti = state.rebirthMulti,
		rebirthPreview = getRebirthPreview(state),
		unlockedZone = state.unlockedZone,
		unlockedSlots = state.unlockedSlots,
		nextSlotCost = catalog.getSlotUnlockCost(state.unlockedSlots + 1),
		secondFloor = state.secondFloor,
		secondFloorCost = CafeCatalog.SecondFloorCost,
		maxSlot = if state.secondFloor then CafeCatalog.MaxSlots else catalog.MaxSlots,
		ownedDecorations = table.clone(state.ownedDecorations),
		displayedDecorations = table.clone(state.displayedDecorations),
		decorationSlots = CafeCatalog.getDisplayLimit(state.secondFloor),
		decorationBonus = catalog.capDecorationBonus(CafeCatalog.sumDisplayedBonuses(state.displayedDecorations)),
		carrying = if carrying
			then {
				bobaId = carrying.bobaId,
				mutation = carrying.mutation,
				pickupId = carrying.pickupId,
				effect = if carrying.revealed then carrying.effect else nil,
			}
			else nil,
		baseId = state.baseId,
		pedestals = pedestals,
		storage = storage,
		storageCap = PlayerStateService.StorageCap,
		discovered = table.clone(state.discovered),
		completedIndexSets = completedIndexSets,
		indexIncomeBonus = indexIncomeBonus,
		tutorialDone = state.tutorialDone,
		trapCharges = state.trapCharges,
		ownedGear = table.clone(state.ownedGear),
		equippedShoe = state.equippedShoe,
		settings = table.clone(state.settings),
		rushHourRemaining = rushHourRemaining,
		isRushHour = isRushHour,
		activeEvent = activeEvent,
		eventRemaining = eventRemaining,
	}
end

function PlayerStateService.syncPlayer(player: Player)
	local snapshot = PlayerStateService.getSnapshot(player)
	if snapshot then
		stateSync:FireClient(player, snapshot)
		if snapshot.offlineEarnings then
			offlineEarnings[player] = nil
		end
	end
end

function PlayerStateService.syncAll()
	for player in states do
		PlayerStateService.syncPlayer(player)
	end
end

function PlayerStateService.sendToast(player: Player, message: string, kind: string?)
	toast:FireClient(player, message, kind)
end

function PlayerStateService.applyWalkSpeed(player: Player)
	local state = states[player]
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local slow = carrySlows[player]
	local multiplier = 1
	if
		slow
		and (not state or state.carrying ~= slow.carry or humanoid ~= slow.humanoid or os.clock() >= slow.untilTime)
	then
		carrySlows[player] = nil
	elseif slow then
		multiplier = slow.multiplier
	end
	if state and humanoid then
		humanoid.WalkSpeed = state.walkSpeed
			* EventCatalog.getWalkSpeedMultiplier(PlayerStateService.getActiveEvent())
			* multiplier
	end
end

function PlayerStateService.slowCarry(player: Player, pickupId: string, multiplier: number, seconds: number)
	local state = states[player]
	local carry = state and state.carrying
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not carry or carry.pickupId ~= pickupId or not humanoid or humanoid.Health <= 0 then
		return
	end

	-- Keep the derived walk speed used by runway validation independent of temporary slows.
	local slow = { carry = carry, humanoid = humanoid, untilTime = os.clock() + seconds, multiplier = multiplier }
	carrySlows[player] = slow
	PlayerStateService.applyWalkSpeed(player)
	task.delay(seconds, function()
		if carrySlows[player] == slow then
			carrySlows[player] = nil
			PlayerStateService.applyWalkSpeed(player)
		end
	end)
end

function PlayerStateService.applyAllWalkSpeeds()
	for player in states do
		PlayerStateService.applyWalkSpeed(player)
	end
end

function PlayerStateService.getCharacterRoot(character: Model): BasePart?
	local root = character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

function PlayerStateService.getLivingRoot(player: Player): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if character and humanoid and humanoid.Health > 0 then
		return PlayerStateService.getCharacterRoot(character)
	end
	return nil
end

function PlayerStateService.getSafeZoneZ(map: Instance): number
	local safeZone = map:FindFirstChild("SafeZone")
	local line = safeZone and safeZone:FindFirstChild("SafeZoneLine")
	if line then
		local boundary = line:GetAttribute("SafeZoneZ")
		if typeof(boundary) == "number" then
			return boundary
		end
		if line:IsA("BasePart") then
			return line.Position.Z
		end
	end
	return 0
end

function PlayerStateService.isOnRunway(z: number, safeZoneZ: number): boolean
	return z > safeZoneZ
end

return PlayerStateService
