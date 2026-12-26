--!strict

type Catalog = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog))
type StateService = typeof(require(script.Parent.PlayerStateService))
type Runway = typeof(require(script.Parent.RunwayService))

type Carrier = { player: Player, position: Vector3, carrying: boolean, originZoneId: string? }
type Zone = { id: string, position: Vector3, minZ: number?, maxZ: number? }
type Barista = {
	zone: Zone,
	model: Model,
	humanoid: Humanoid?,
	aggroAlert: BillboardGui?,
	chasing: boolean,
	waypoints: { BasePart },
	waypointIndex: number,
	walkSpeed: number,
	lastBonkAt: number?,
}

local STEP_INTERVAL = 0.2
local BONK_DISTANCE = 5
local BONK_COOLDOWN = 1.5
local WAYPOINT_DISTANCE = 2
local CHASE_SPEED_MULTIPLIER = 1.18

local playerState: StateService

local BaristaAIService = {}

function BaristaAIService.chaseSpeed(patrolSpeed: number): number
	return patrolSpeed * CHASE_SPEED_MULTIPLIER
end

function BaristaAIService.decideTarget(baristaZone: Zone, carriers: { Carrier }, safeZoneZ: number): (Carrier?, number)
	local nearest: Carrier?
	local minDistance = math.huge
	local minZ, maxZ = baristaZone.minZ, baristaZone.maxZ
	for _, carrier in carriers do
		local z = carrier.position.Z
		if not carrier.carrying or not playerState.isOnRunway(z, safeZoneZ) then
			continue
		end
		-- Floor bounds take priority. A floorless zone uses the carried Boba's catalog zone.
		local inZone = if minZ and maxZ then z > minZ and z <= maxZ else carrier.originZoneId == baristaZone.id
		if inZone then
			local distance = (carrier.position - baristaZone.position).Magnitude
			if distance < minDistance then
				nearest, minDistance = carrier, distance
			end
		end
	end
	return nearest, minDistance
end

function BaristaAIService.canContactBonk(distance: number, now: number, lastBonkAt: number?): boolean
	return distance <= BONK_DISTANCE and (lastBonkAt == nil or now - lastBonkAt >= BONK_COOLDOWN)
end

local function createAggroAlert(model: Model): BillboardGui?
	local head = model:FindFirstChild("Head", true)
	local adornee = if head and head:IsA("BasePart")
		then head
		else model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	if not adornee then
		return nil
	end
	local alert = Instance.new("BillboardGui")
	alert.Name = "AggroAlert"
	alert.Adornee = adornee
	alert.StudsOffset = Vector3.new(0, 3.5, 0)
	alert.Size = UDim2.fromOffset(48, 48)
	alert.AlwaysOnTop = true
	alert.MaxDistance = 100
	alert.Enabled = false

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.Text = "!"
	label.TextColor3 = Color3.fromRGB(255, 84, 68)
	label.TextScaled = true
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(32, 24, 20)
	stroke.Thickness = 3
	stroke.Parent = label
	label.Parent = alert
	alert.Parent = adornee
	return alert
end

local function spawnBarista(zone: Instance, index: number, template: Model, folder: Folder, runway: Runway): Barista?
	local waypointFolder = zone:FindFirstChild("PatrolWaypoints")
	local waypoints: { BasePart } = {}
	if waypointFolder then
		for _, child in waypointFolder:GetChildren() do
			if child:IsA("BasePart") and string.match(child.Name, "^WP_%d+$") then
				table.insert(waypoints, child)
			end
		end
	end
	if #waypoints == 0 then
		return nil
	end
	table.sort(waypoints, function(a, b)
		return (tonumber(string.sub(a.Name, 4)) or 0) < (tonumber(string.sub(b.Name, 4)) or 0)
	end)

	local model = template:Clone()
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	local speed = 12 + index * 1.5
	if humanoid and humanoid.WalkSpeed ~= speed then
		humanoid.WalkSpeed = speed
	end
	-- The fallback is a display model with no joints, so move it as an anchored model.
	local rigged = humanoid ~= nil and root ~= nil and root:IsA("BasePart") and model:GetAttribute("Fallback") ~= true
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = not rigged
			if not rigged then
				part.CanCollide = false
			end
		end
	end
	local first = waypoints[1]
	local start = first.CFrame
	if rigged and humanoid and root and root:IsA("BasePart") then
		start += Vector3.new(0, humanoid.HipHeight + root.Size.Y / 2, 0)
	end
	model:PivotTo(start)
	model.Parent = folder
	if rigged and root and root:IsA("BasePart") and root:CanSetNetworkOwnership() then
		root:SetNetworkOwner(nil)
	end

	local minZ: number?
	local maxZ: number?
	local floor, size = runway.getFloorBounds(zone:FindFirstChild("Floor"))
	if floor and size then
		local extentZ = (
			math.abs(floor.RightVector.Z) * size.X
			+ math.abs(floor.UpVector.Z) * size.Y
			+ math.abs(floor.LookVector.Z) * size.Z
		) / 2
		minZ, maxZ = floor.Position.Z - extentZ, floor.Position.Z + extentZ
	end
	return {
		zone = { id = zone.Name, position = start.Position, minZ = minZ, maxZ = maxZ },
		model = model,
		humanoid = if rigged then humanoid else nil,
		aggroAlert = createAggroAlert(model),
		chasing = false,
		waypoints = waypoints,
		waypointIndex = 1,
		walkSpeed = speed,
		lastBonkAt = nil,
	}
end

local function horizontalOffset(a: Vector3, b: Vector3): Vector3
	return Vector3.new(b.X - a.X, 0, b.Z - a.Z)
end

local function moveBarista(barista: Barista, destination: Vector3, seconds: number, speed: number)
	if barista.humanoid then
		barista.humanoid:MoveTo(destination)
		return
	end
	local position = barista.zone.position
	local offset = horizontalOffset(position, destination)
	if offset.Magnitude > 0 then
		local direction = offset.Unit
		local nextPosition = position + direction * math.min(offset.Magnitude, speed * seconds)
		barista.model:PivotTo(CFrame.lookAt(nextPosition, nextPosition + direction))
	end
end

local function patrol(barista: Barista, seconds: number)
	local waypoints = barista.waypoints
	local goal = waypoints[barista.waypointIndex].Position
	if horizontalOffset(barista.zone.position, goal).Magnitude <= WAYPOINT_DISTANCE then
		barista.waypointIndex = barista.waypointIndex % #waypoints + 1
		goal = waypoints[barista.waypointIndex].Position
	end
	moveBarista(barista, goal, seconds, barista.walkSpeed)
end

function BaristaAIService.init(
	catalog: Catalog,
	stateService: StateService,
	runway: Runway,
	map: Instance,
	assets: Instance,
	folder: Folder
)
	playerState = stateService
	local players = game:GetService("Players")
	local runService = game:GetService("RunService")
	local mapRunway = map:FindFirstChild("Runway")
	local templates = assets:FindFirstChild("Baristas")
	local baristas: { Barista } = {}
	for _, entry in catalog.Zones do
		local zone = mapRunway and mapRunway:FindFirstChild(entry.id)
		local template = templates and templates:FindFirstChild(entry.id)
		if zone and template and template:IsA("Model") then
			local barista = spawnBarista(zone, entry.index, template, folder, runway)
			if barista then
				table.insert(baristas, barista)
			end
		end
	end

	local elapsed = 0
	local carriers: { Carrier } = {}
	runService.Heartbeat:Connect(function(delta)
		elapsed += delta
		if elapsed < STEP_INTERVAL then
			return
		end
		local step = elapsed
		elapsed = 0
		local safeZoneZ = playerState.getSafeZoneZ(map)
		local now = os.clock()
		table.clear(carriers)
		for _, player in players:GetPlayers() do
			local state = playerState.getState(player)
			local carried = state and state.carrying
			local root = carried and playerState.getLivingRoot(player)
			if carried and root then
				local boba = catalog.getBoba(carried.bobaId)
				table.insert(carriers, {
					player = player,
					position = root.Position,
					carrying = true,
					originZoneId = boba and boba.zoneId,
				})
			end
		end
		for _, barista in baristas do
			barista.zone.position = barista.model:GetPivot().Position
			local target, distance = BaristaAIService.decideTarget(barista.zone, carriers, safeZoneZ)
			if target and BaristaAIService.canContactBonk(distance, now, barista.lastBonkAt) then
				if runway.dropCarriedBoba(target.player, "barista", CFrame.new(target.position), BONK_COOLDOWN) then
					barista.lastBonkAt = now
					target.carrying = false
					target = nil
				end
			end
			local chasing = target ~= nil
			local speed = if chasing then BaristaAIService.chaseSpeed(barista.walkSpeed) else barista.walkSpeed
			if barista.chasing ~= chasing then
				barista.chasing = chasing
				if barista.humanoid then
					barista.humanoid.WalkSpeed = speed
				end
				if barista.aggroAlert then
					barista.aggroAlert.Enabled = chasing
				end
			end
			if target then
				moveBarista(barista, target.position, step, speed)
			else
				patrol(barista, step)
			end
		end
	end)
end

return BaristaAIService
