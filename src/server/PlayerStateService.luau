--!strict

export type Carrying = { bobaId: string, mutation: string, pickupId: string }
export type Pedestal = { slot: number, bobaId: string, mutation: string, incomePerSec: number }

export type PlayerState = {
	cash: number,
	pendingCash: number,
	incomePerSec: number,
	speedLevel: number,
	walkSpeed: number,
	rebirthLevel: number,
	rebirthMulti: number,
	carrying: Carrying?,
	baseId: string?,
	pedestals: { Pedestal },
	-- Each discovery is keyed by bobaId .. ":" .. mutation.
	discovered: { [string]: boolean },
	tutorialDone: boolean,
}

export type Snapshot = PlayerState & { rushHourRemaining: number, isRushHour: boolean, cashPerSecond: number }

type Catalog = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog))
type RushHourProvider = () -> (number, boolean)

local CARRY_SLOW = 0.75
local states: { [Player]: PlayerState } = {}
local catalog: Catalog
local stateSync: RemoteEvent
local toast: RemoteEvent
local rushHourProvider: RushHourProvider = function()
	return 0, false
end

local PlayerStateService = {}

function PlayerStateService.init(bobaCatalog: Catalog, stateRemote: RemoteEvent, toastRemote: RemoteEvent)
	catalog = bobaCatalog
	stateSync = stateRemote
	toast = toastRemote
end

function PlayerStateService.createState(): PlayerState
	local speed = catalog.SpeedLevels[1]
	local rebirth = catalog.RebirthTiers[1]
	return {
		cash = 0,
		pendingCash = 0,
		incomePerSec = 0,
		speedLevel = speed.level,
		walkSpeed = speed.walkSpeed,
		rebirthLevel = rebirth.tier,
		rebirthMulti = rebirth.cashMultiplier,
		carrying = nil,
		baseId = nil,
		pedestals = {},
		discovered = {},
		tutorialDone = false,
	}
end

function PlayerStateService.addPlayer(player: Player): PlayerState
	local state = states[player]
	if not state then
		state = PlayerStateService.createState()
		states[player] = state
	end
	return state
end

function PlayerStateService.removePlayer(player: Player)
	states[player] = nil
end

function PlayerStateService.getState(player: Player): PlayerState?
	return states[player]
end

function PlayerStateService.recalcStats(state: PlayerState)
	local income = 0
	for _, pedestal in state.pedestals do
		pedestal.incomePerSec = catalog.computeIncome(pedestal.bobaId, pedestal.mutation, state.rebirthLevel) or 0
		income += pedestal.incomePerSec
	end
	state.incomePerSec = income
	local speed = catalog.getSpeedLevel(state.speedLevel) or catalog.SpeedLevels[1]
	state.walkSpeed = speed.walkSpeed * (if state.carrying then CARRY_SLOW else 1)
end

function PlayerStateService.setRushHourProvider(provider: RushHourProvider)
	rushHourProvider = provider
end

function PlayerStateService.getSnapshot(player: Player): Snapshot?
	local state = states[player]
	if not state then
		return nil
	end
	PlayerStateService.recalcStats(state)
	local snapshot = table.clone(state) :: Snapshot
	snapshot.cashPerSecond = state.incomePerSec
	snapshot.carrying = if state.carrying then table.clone(state.carrying) else nil
	snapshot.discovered = table.clone(state.discovered)
	snapshot.pedestals = table.create(#state.pedestals)
	for index, pedestal in state.pedestals do
		snapshot.pedestals[index] = table.clone(pedestal)
	end
	snapshot.rushHourRemaining, snapshot.isRushHour = rushHourProvider()
	return snapshot
end

function PlayerStateService.syncPlayer(player: Player)
	local snapshot = PlayerStateService.getSnapshot(player)
	if snapshot then
		stateSync:FireClient(player, snapshot)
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
	if state and humanoid then
		humanoid.WalkSpeed = state.walkSpeed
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
