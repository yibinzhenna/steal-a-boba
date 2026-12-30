--!strict

type Catalog = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog))
type Zone = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog).Zones[1])
type StateService = typeof(require(script.Parent.PlayerStateService))

local PURCHASE_DISTANCE = 20
local CHECK_INTERVAL = 0.25
local PAST_WALL_DISTANCE = 4
local FRONT_CLEARANCE = 2
local TOAST_COOLDOWN = 3

local catalog: Catalog
local playerState: StateService
local runway: Instance?
local lastPushbackToast: { [Player]: number } = {}

local CoinWallService = {}

local function findWall(zoneId: string): (Instance?, BasePart?)
	local zone = runway and runway:FindFirstChild(zoneId)
	local wall = zone and zone:FindFirstChild("CoinWall")
	local barrier = wall and wall:FindFirstChild("Barrier")
	return wall, if barrier and barrier:IsA("BasePart") then barrier else nil
end

local function nextGate(unlockedZone: number): (Zone?, BasePart?)
	for index = unlockedZone + 1, #catalog.Zones do
		local zone = catalog.Zones[index]
		local _, barrier = findWall(zone.id)
		if barrier then
			return zone, barrier
		end
	end
	return nil, nil
end

function CoinWallService.isZoneLocked(unlockedZone: number, zoneId: string): boolean
	local zone = catalog.getZone(zoneId)
	if not zone or zone.index <= unlockedZone then
		return false
	end
	local _, barrier = findWall(zoneId)
	return barrier ~= nil
end

local function distanceToBarrier(barrier: BasePart, position: Vector3): number
	local point = barrier.CFrame:PointToObjectSpace(position)
	local halfSize = barrier.Size / 2
	return Vector3.new(
		math.max(0, math.abs(point.X) - halfSize.X),
		math.max(0, math.abs(point.Y) - halfSize.Y),
		math.max(0, math.abs(point.Z) - halfSize.Z)
	).Magnitude
end

function CoinWallService.unlockZone(player: Player, payload: { [string]: unknown })
	local state = playerState.getState(player)
	if not state or not playerState.isReady(player) then
		return
	end
	local index = payload.zoneIndex
	if type(index) ~= "number" or not (index >= 1 and index <= #catalog.Zones and index % 1 == 0) then
		playerState.sendToast(player, "Choose a runway zone.", "warning")
		return
	end
	for field in payload do
		if field ~= "zoneIndex" then
			playerState.sendToast(player, "Choose a runway zone.", "warning")
			return
		end
	end
	local zone, barrier = nextGate(state.unlockedZone)
	if not zone or not barrier or zone.index ~= index then
		playerState.sendToast(player, "Choose the next locked wall.", "warning")
		return
	end
	local root = playerState.getLivingRoot(player)
	if not root then
		return
	end
	if state.carrying then
		playerState.sendToast(player, "Put down your Boba first!", "warning")
		return
	end
	if distanceToBarrier(barrier, root.Position) > PURCHASE_DISTANCE then
		playerState.sendToast(player, "Move closer to the coin wall.", "warning")
		return
	end
	if state.cash < zone.unlockCost then
		playerState.sendToast(player, "You need more cash to unlock this zone.", "warning")
		return
	end

	state.cash -= zone.unlockCost
	state.unlockedZone = zone.index
	player:SetAttribute("UnlockedZone", state.unlockedZone)
	playerState.syncPlayer(player)
	playerState.sendToast(player, "Unlocked " .. zone.name .. "!", "success")
end

local function enforce(player: Player, now: number)
	local state = playerState.getState(player)
	if not state or not playerState.isReady(player) then
		return
	end
	local _, barrier = nextGate(state.unlockedZone)
	if not barrier then
		return
	end
	local character = player.Character
	local root = playerState.getLivingRoot(player)
	if not character or not root then
		return
	end
	local frame, halfSize = barrier.CFrame, barrier.Size / 2
	-- Project the oriented box onto world Z to find its front and back edges.
	local halfDepth = math.abs(frame.RightVector.Z) * halfSize.X
		+ math.abs(frame.UpVector.Z) * halfSize.Y
		+ math.abs(frame.LookVector.Z) * halfSize.Z
	if root.Position.Z <= frame.Z + halfDepth + PAST_WALL_DISTANCE then
		return
	end
	local targetZ = frame.Z - halfDepth - FRONT_CLEARANCE
	character:PivotTo(character:GetPivot() + Vector3.new(0, 0, targetZ - root.Position.Z))
	local last = lastPushbackToast[player]
	if not last or now - last >= TOAST_COOLDOWN then
		lastPushbackToast[player] = now
		playerState.sendToast(player, "Unlock the coin wall to go farther.", "warning")
	end
end

function CoinWallService.removePlayer(player: Player)
	lastPushbackToast[player] = nil
end

local function formatPrice(cost: number): string
	if cost < 1000 then
		return "$" .. tostring(cost)
	end
	return "$" .. string.gsub(string.format("%.1f", cost / 1000), "%.0$", "") .. "K"
end

function CoinWallService.init(bobaCatalog: Catalog, stateService: StateService, map: Instance)
	catalog = bobaCatalog
	playerState = stateService
	runway = map:FindFirstChild("Runway")
	for _, zone in catalog.Zones do
		local wall, barrier = findWall(zone.id)
		if wall and barrier then
			wall:SetAttribute("ZoneIndex", zone.index)
			wall:SetAttribute("UnlockCost", zone.unlockCost)
			local board = wall:FindFirstChild("PriceBoard")
			local surface = board and board:FindFirstChild("SurfaceGui")
			local label = if surface and surface:IsA("SurfaceGui") then surface:FindFirstChild("PriceLabel") else nil
			if label and label:IsA("TextLabel") then
				label.Text = formatPrice(zone.unlockCost)
			end
		end
	end

	local players = game:GetService("Players")
	task.spawn(function()
		while true do
			task.wait(CHECK_INTERVAL)
			local now = os.clock()
			for _, player in players:GetPlayers() do
				enforce(player, now)
			end
		end
	end)
end

return CoinWallService
