--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local EventCatalog = require(ReplicatedStorage.Shared.EventCatalog)
local GearCatalog = require(ReplicatedStorage.Shared.GearCatalog)
local BaristaDash = require(script.Parent.BaristaDash)
local BaristaThrow = require(script.Parent.BaristaThrow)

local bat = GearCatalog.getGear("BobaStrawBat")
local trap = GearCatalog.getGear("TapiocaTrap")
local STUN_SECONDS = assert(bat and bat.kind == "hit" and bat.stunSeconds, "Missing bat stun duration")
local TRAP_STUN_SECONDS = assert(trap and trap.kind == "hit" and trap.trapStunSeconds, "Missing trap stun duration")

type Catalog = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog))
type CatalogZone = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog).Zones[1])
type StateService = typeof(require(script.Parent.PlayerStateService))
type Runway = typeof(require(script.Parent.RunwayService))
type SwingResult = "stunned" | "alreadyStunned" | "ineligible"

type Carrier = { player: Player, position: Vector3, carrying: boolean, originZoneId: string?, pickupId: string }
type Zone = { id: string, position: Vector3, minZ: number?, maxZ: number? }
type BaristaState = "sleeping" | "chasing" | "returning"
type StrideJoint = { motor: Motor6D, restC0: CFrame, spaced: boolean }
type StrideJoints = {
	leftHip: StrideJoint?,
	rightHip: StrideJoint?,
	leftShoulder: StrideJoint?,
	rightShoulder: StrideJoint?,
	torso: StrideJoint?,
	neck: StrideJoint?,
}
type Barista = {
	zone: Zone,
	model: Model,
	humanoid: Humanoid?,
	aggroAlert: BillboardGui?,
	sleepAlert: BillboardGui?,
	sleepLabel: TextLabel?,
	stunAlert: BillboardGui?,
	trapAlert: BillboardGui?,
	dashAlert: BillboardGui?,
	dashHighlight: Highlight?,
	stumbleAlert: BillboardGui?,
	dash: BaristaDash.Dash?,
	throw: BaristaThrow.Throw?,
	attackSlot: BaristaThrow.AttackSlot,
	chaseActiveFrom: number,
	dashAutoRotate: boolean?,
	dashResumeFallback: boolean?,
	root: BasePart?,
	frozenRoot: BasePart?,
	stunActive: boolean,
	trapActive: boolean,
	-- Keep the deadlines after expiry to track hits until the Bobarista sleeps.
	stunnedUntil: number?,
	trappedUntil: number?,
	state: BaristaState,
	homePosition: Vector3,
	homeCFrame: CFrame,
	chaseSpeed: number,
	lastBonkAt: number?,
	wakeUntil: number?,
	target: Carrier?,
	fogChaseTime: number?,
	givenUp: { [Player]: string },
	strideJoints: StrideJoints?,
	stridePhase: number,
}

local STEP_INTERVAL = 0.2
local WAKE_DELAY = 0.4
local BONK_DISTANCE = 5
local BONK_COOLDOWN = 1.5
local TUMBLE_DURATION = 0.6
local HOME_DISTANCE = 2
local CHASE_TO_RETURN_SPEED_RATIO = 1.18
local STRIDE_CYCLE = 2 * math.pi
local PHASE_SPEED: { [string]: number } = { sleeping = 1.8, chasing = 9, returning = 6 }

local playerState: StateService
local tumbleTokens: { [Humanoid]: number } = {}
local nextTumbleToken = 0

local BaristaAIService = {}

local function strideAngles(phase: number, state: string, waking: boolean?): (number, number, number, number)
	if state == "chasing" then
		if waking == true then
			return 0, 0, 0.12, 0
		end
		local swing = math.sin(phase)
		return 0.72 * swing, 0.55 * swing, 0.16, 0
	elseif state == "returning" then
		local swing = math.sin(phase)
		return 0.4 * swing, 0.3 * swing, 0.04, 0
	end
	return 0, 0, 0, 0.06 * math.sin(phase)
end

function BaristaAIService.computeStrideAngles(phase: number, state: BaristaState, waking: boolean?)
	if typeof(phase) ~= "number" or not (math.abs(phase) < math.huge) then
		phase = 0
	end
	local hip, arm, lean, head = strideAngles(phase, state, waking)
	return {
		leftHip = hip,
		rightHip = -hip,
		leftShoulder = -arm,
		rightShoulder = arm,
		torsoLean = lean,
		headPitch = head,
	}
end

function BaristaAIService.decideTarget(
	baristaZone: Zone,
	carriers: { Carrier },
	safeZoneZ: number,
	givenUp: { [Player]: string }?
): (Carrier?, number)
	local nearest: Carrier?
	local minDistance = math.huge
	local minZ, maxZ = baristaZone.minZ, baristaZone.maxZ
	for _, carrier in carriers do
		local z = carrier.position.Z
		if
			not carrier.carrying
			or not playerState.isOnRunway(z, safeZoneZ)
			or (givenUp and givenUp[carrier.player] == carrier.pickupId)
		then
			continue
		end
		local inZone = if carrier.originZoneId ~= nil
			then carrier.originZoneId == baristaZone.id
			else minZ ~= nil and maxZ ~= nil and z > minZ and z <= maxZ
		if inZone then
			local distance = (carrier.position - baristaZone.position).Magnitude
			if distance < minDistance then
				nearest, minDistance = carrier, distance
			end
		end
	end
	return nearest, minDistance
end

local function clearEndedCarries(barista: Barista)
	for player, pickupId in barista.givenUp do
		local state = playerState.getState(player)
		local current = state and state.carrying
		if not current or current.pickupId ~= pickupId then
			barista.givenUp[player] = nil
		end
	end
end

local function sameCarry(a: Carrier?, b: Carrier?): boolean
	return a ~= nil and b ~= nil and b.carrying and a.player == b.player and a.pickupId == b.pickupId
end

function BaristaAIService.canContactBonk(distance: number, now: number, lastBonkAt: number?): boolean
	return distance <= BONK_DISTANCE and (lastBonkAt == nil or now - lastBonkAt >= BONK_COOLDOWN)
end

function BaristaAIService.knockbackVelocity(baristaPos: Vector3, playerPos: Vector3): Vector3
	local lateral = (playerPos.X - baristaPos.X) * 0.25
	-- Normalize in scalar precision to avoid overflow in Vector3 magnitude for large offsets.
	lateral = if lateral == lateral then math.clamp(lateral, -2e38, 2e38) else 0
	local scale = 37 / math.sqrt(lateral * lateral + 1)
	return Vector3.new(lateral * scale, 18, -scale)
end

function BaristaAIService.applyTumble(humanoid: Humanoid)
	if humanoid.Parent == nil or humanoid.Health <= 0 then
		return
	end
	nextTumbleToken += 1
	local token = nextTumbleToken
	tumbleTokens[humanoid] = token
	humanoid.PlatformStand = true
	task.delay(TUMBLE_DURATION, function()
		if tumbleTokens[humanoid] ~= token then
			return
		end
		tumbleTokens[humanoid] = nil
		if humanoid.Parent and humanoid.Health > 0 then
			humanoid.PlatformStand = false
			pcall(function()
				humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
			end)
		end
	end)
end

local function applyBonk(player: Player, baristaPosition: Vector3)
	local character = player.Character
	if not character then
		return
	end
	local root = playerState.getCharacterRoot(character) or character.PrimaryPart
	if root then
		pcall(function()
			root.AssemblyLinearVelocity = BaristaAIService.knockbackVelocity(baristaPosition, root.Position)
		end)
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		BaristaAIService.applyTumble(humanoid)
	end
end

local function createAlert(
	adornee: BasePart,
	name: string,
	message: string,
	color: Color3,
	size: UDim2,
	enabled: boolean
): (BillboardGui, TextLabel)
	local alert = Instance.new("BillboardGui")
	alert.Name = name
	alert.Adornee = adornee
	alert.StudsOffset = Vector3.new(0, 3.5, 0)
	alert.Size = size
	alert.AlwaysOnTop = true
	alert.MaxDistance = 100
	alert.Enabled = enabled

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.Text = message
	label.TextColor3 = color
	label.TextScaled = true
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(32, 24, 20)
	stroke.Thickness = 3
	stroke.Parent = label
	label.Parent = alert
	alert.Parent = adornee
	return alert, label
end

local function resolveHome(zone: Instance): BasePart?
	local nest = zone:FindFirstChild("NestSpot")
	if nest and nest:IsA("BasePart") then
		return nest
	end

	local folder = zone:FindFirstChild("PatrolWaypoints")
	if not folder then
		return nil
	end
	for _, name in { "Waypoint_1", "WP_1" } do
		local waypoint = folder:FindFirstChild(name)
		if waypoint and waypoint:IsA("BasePart") then
			return waypoint
		end
	end

	local waypoints: { BasePart } = {}
	for _, child in folder:GetChildren() do
		if child:IsA("BasePart") then
			table.insert(waypoints, child)
		end
	end
	table.sort(waypoints, function(a, b)
		local aNumber = tonumber(string.match(a.Name, "^WP_(%d+)$") or "")
		local bNumber = tonumber(string.match(b.Name, "^WP_(%d+)$") or "")
		-- Sort numbered waypoints together at the WP_ prefix, then by number.
		local aKey = if aNumber then "WP_" else a.Name
		local bKey = if bNumber then "WP_" else b.Name
		if aKey ~= bKey then
			return aKey < bKey
		end
		if aNumber and bNumber and aNumber ~= bNumber then
			return aNumber < bNumber
		end
		return a.Name < b.Name
	end)
	return waypoints[1]
end

local function findStrideJoint(model: Model, name: string, alternate: string?, spacedAlternate: boolean?): StrideJoint?
	local motor = model:FindFirstChild(name, true)
	if motor and motor:IsA("Motor6D") then
		return { motor = motor, restC0 = motor.C0, spaced = false }
	end
	if alternate then
		motor = model:FindFirstChild(alternate, true)
		if motor and motor:IsA("Motor6D") then
			return { motor = motor, restC0 = motor.C0, spaced = spacedAlternate == true }
		end
	end
	return nil
end

local function cacheStrideJoints(model: Model): StrideJoints?
	local joints = {
		leftHip = findStrideJoint(model, "LeftHip", "Left Hip", true),
		rightHip = findStrideJoint(model, "RightHip", "Right Hip", true),
		leftShoulder = findStrideJoint(model, "LeftShoulder", "Left Shoulder", true),
		rightShoulder = findStrideJoint(model, "RightShoulder", "Right Shoulder", true),
		neck = findStrideJoint(model, "Neck"),
		torso = findStrideJoint(model, "Waist") or findStrideJoint(model, "RootJoint", "Root"),
	}
	return if next(joints) then joints else nil
end

local function isDescendantOf(instance: Instance, ancestor: Instance): boolean
	return instance:IsDescendantOf(ancestor)
end

local function poseJoint(model: Model, joint: StrideJoint?, angle: number, torso: boolean?)
	if not joint then
		return
	end
	-- The verifier invalidates destroyed Instance handles.
	local ok, attached = pcall(isDescendantOf, joint.motor, model)
	if not ok or not attached then
		return
	end
	local restC0 = joint.restC0
	local pose = restC0
	if angle ~= 0 then
		if torso then
			-- Rotate about the parent part's X axis so positive lean tips up toward rig front (-Z).
			pose *= CFrame.fromAxisAngle(restC0:VectorToObjectSpace(Vector3.xAxis), -angle)
		elseif joint.spaced then
			-- R6 limbs swing about local Z. The mirrored mounts point Z in opposite directions.
			local sign = if restC0.ZVector.X < 0 then -1 else 1
			pose *= CFrame.Angles(0, 0, sign * angle)
		else
			-- R15 limbs and the Neck pitch about local X.
			pose *= CFrame.Angles(angle, 0, 0)
		end
	end
	if joint.motor.C0 ~= pose then
		joint.motor.C0 = pose
	end
end

local function animateStride(barista: Barista, delta: number, now: number, resting: boolean?)
	local joints = barista.strideJoints
	local model = barista.model
	if not joints then
		return
	end
	local wakeUntil = barista.wakeUntil
	local state = if resting then "sleeping" else barista.state
	local waking = state == "chasing" and wakeUntil ~= nil and now < wakeUntil
	if resting then
		barista.stridePhase = 0
	elseif not waking then
		barista.stridePhase = (barista.stridePhase + delta * PHASE_SPEED[state]) % STRIDE_CYCLE
	end
	local hip, arm, lean, head = strideAngles(barista.stridePhase, state, waking)
	local dashPhase = barista.dash and barista.dash.phase
	if dashPhase == "windup" then
		lean = BaristaDash.tuning.windupLean
	elseif dashPhase == "burst" then
		lean = BaristaDash.tuning.burstLean
	elseif dashPhase == "stumble" then
		hip, arm, lean = 0, 0, BaristaDash.tuning.stumbleLean
	end
	poseJoint(model, joints.leftHip, hip)
	poseJoint(model, joints.rightHip, -hip)
	poseJoint(model, joints.leftShoulder, -arm)
	poseJoint(model, joints.rightShoulder, arm)
	poseJoint(model, joints.torso, lean, true)
	poseJoint(model, joints.neck, head)
end

local function movementSpeed(barista: Barista): number
	if barista.trapActive or (barista.dash and barista.dash.phase) then
		return 0
	end
	if barista.state == "chasing" then
		return barista.chaseSpeed
	end
	return barista.chaseSpeed / CHASE_TO_RETURN_SPEED_RATIO
end

local function syncDash(barista: Barista, now: number)
	local phase = barista.dash and barista.dash.phase
	local target = barista.target
	local userId = if phase and target then target.player.UserId else nil
	if barista.model:GetAttribute("DashTargetUserId") ~= userId then
		barista.model:SetAttribute("DashTargetUserId", userId)
	end
	if not phase and barista.attackSlot.kind == "dash" then
		BaristaThrow.endAttack(barista.attackSlot, now)
	end
	local previous = barista.model:GetAttribute("DashState")
	if previous == phase then
		return
	end
	barista.model:SetAttribute("DashState", phase)
	if barista.dashAlert then
		barista.dashAlert.Enabled = phase == "windup"
	end
	if barista.dashHighlight then
		barista.dashHighlight.Enabled = phase == "windup"
	end
	if barista.stumbleAlert then
		barista.stumbleAlert.Enabled = phase == "stumble"
	end
	if barista.aggroAlert then
		barista.aggroAlert.Enabled = phase ~= "windup"
			and phase ~= "stumble"
			and not barista.stunActive
			and not barista.trapActive
			and barista.state == "chasing"
	end
	local humanoid = barista.humanoid
	if humanoid and (previous == nil or phase == nil) then
		if phase then
			barista.dashAutoRotate = humanoid.AutoRotate
			humanoid.AutoRotate = false
		elseif barista.dashAutoRotate ~= nil then
			humanoid.AutoRotate = barista.dashAutoRotate
			barista.dashAutoRotate = nil
		end
		humanoid.WalkSpeed = movementSpeed(barista)
		humanoid:MoveTo(barista.model:GetPivot().Position)
	end
end

local function updateEffects(barista: Barista, now: number, stateChanged: boolean?)
	local stunnedUntil, trappedUntil = barista.stunnedUntil, barista.trappedUntil
	local stunned = stunnedUntil ~= nil and now < stunnedUntil
	local trapped = trappedUntil ~= nil and now < trappedUntil
	if not stateChanged and stunned == barista.stunActive and trapped == barista.trapActive then
		return
	end
	local wasFrozen = barista.stunActive or barista.trapActive
	local frozen = stunned or trapped
	local trapStarted = trapped and not barista.trapActive
	barista.stunActive = stunned
	barista.trapActive = trapped
	if frozen and barista.dash and barista.dash.phase then
		BaristaDash.cancel(barista.dash)
		syncDash(barista, now)
	elseif trapStarted and barista.humanoid then
		barista.humanoid:MoveTo(barista.model:GetPivot().Position)
	end
	if trapStarted then
		barista.dashResumeFallback = nil
	end
	if frozen and barista.throw then
		BaristaThrow.cancel(barista.throw, now)
	end

	if frozen and not wasFrozen then
		local root = barista.root
		if root and not root.Anchored then
			root.Anchored = true
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			barista.frozenRoot = root
		end
		animateStride(barista, 0, now, true)
	elseif wasFrozen and not frozen then
		local root = barista.frozenRoot
		barista.frozenRoot = nil
		if root then
			root.Anchored = false
			if root:CanSetNetworkOwnership() then
				root:SetNetworkOwner(nil)
			end
		end
	end
	if barista.stunAlert then
		barista.stunAlert.Enabled = stunned
		barista.stunAlert.StudsOffset = Vector3.new(0, if trapped then 5 else 3.5, 0)
	end
	if barista.trapAlert then
		barista.trapAlert.Enabled = trapped
	end
	if barista.aggroAlert then
		local phase = barista.dash and barista.dash.phase
		barista.aggroAlert.Enabled = not stunned
			and not trapped
			and barista.state == "chasing"
			and phase ~= "windup"
			and phase ~= "stumble"
	end
	if barista.sleepAlert then
		barista.sleepAlert.Enabled = barista.state == "sleeping"
	end
	if barista.humanoid then
		barista.humanoid.WalkSpeed = movementSpeed(barista)
	end
end

local function hasParent(model: Model): boolean
	return model.Parent ~= nil
end

local function isSpawned(model: Model): boolean
	local ok, parented = pcall(hasParent, model)
	return ok and parented
end

local function floorExtents(zone: Instance, runway: Runway): BaristaDash.Bounds?
	local floor, size = runway.getFloorBounds(zone:FindFirstChild("Floor"))
	if not floor or not size then
		return nil
	end
	local right, up, look = floor.RightVector, floor.UpVector, floor.LookVector
	local extentX = (math.abs(right.X) * size.X + math.abs(up.X) * size.Y + math.abs(look.X) * size.Z) / 2
	local extentZ = (math.abs(right.Z) * size.X + math.abs(up.Z) * size.Y + math.abs(look.Z) * size.Z) / 2
	return {
		minX = floor.Position.X - extentX,
		maxX = floor.Position.X + extentX,
		minZ = floor.Position.Z - extentZ,
		maxZ = floor.Position.Z + extentZ,
	}
end

local function spawnBarista(
	zone: Instance,
	entry: CatalogZone,
	template: Model,
	folder: Folder,
	floor: BaristaDash.Bounds?,
	props: Instance?
): Barista?
	local home = resolveHome(zone)
	if not home then
		return nil
	end

	local model = template:Clone()
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	local speed = entry.chaseSpeed / CHASE_TO_RETURN_SPEED_RATIO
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
	local homePosition = home.CFrame.Position
	if rigged and humanoid and root and root:IsA("BasePart") then
		homePosition += Vector3.new(0, humanoid.HipHeight + root.Size.Y / 2, 0)
	end
	local homeCFrame = CFrame.lookAt(homePosition, homePosition + Vector3.new(0, 0, -1))
	model:PivotTo(homeCFrame)
	model:SetAttribute("DashState", nil)
	model:SetAttribute("DashTargetUserId", nil)
	model.Parent = folder
	if rigged and root and root:IsA("BasePart") and root:CanSetNetworkOwnership() then
		root:SetNetworkOwner(nil)
	end

	local dash = BaristaDash.new(entry.index)
	local dashAlert, dashHighlight, stumbleAlert
	if dash then
		dashHighlight = Instance.new("Highlight")
		dashHighlight.Name = "DashHighlight"
		dashHighlight.FillColor = Color3.fromRGB(255, 160, 63)
		dashHighlight.OutlineColor = Color3.fromRGB(255, 226, 148)
		dashHighlight.DepthMode = Enum.HighlightDepthMode.Occluded
		dashHighlight.Enabled = false
		dashHighlight.Parent = model
	end
	local head = model:FindFirstChild("Head", true)
	local adornee = if head and head:IsA("BasePart")
		then head
		else model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	local aggroAlert, sleepAlert, sleepLabel, stunAlert, trapAlert
	if adornee then
		aggroAlert =
			createAlert(adornee, "AggroAlert", "!", Color3.fromRGB(255, 84, 68), UDim2.fromOffset(48, 48), false)
		sleepAlert, sleepLabel =
			createAlert(adornee, "SleepAlert", "ZZZ", Color3.fromRGB(110, 210, 255), UDim2.fromOffset(72, 40), true)
		stunAlert =
			createAlert(adornee, "StunAlert", "@_@", Color3.fromRGB(255, 218, 108), UDim2.fromOffset(72, 34), false)
		trapAlert =
			createAlert(adornee, "TrapAlert", "TRAPPED", Color3.fromRGB(255, 196, 140), UDim2.fromOffset(96, 30), false)
		if dash then
			dashAlert = createAlert(
				adornee,
				"DashAlert",
				"DASH!",
				Color3.fromRGB(255, 192, 83),
				UDim2.fromOffset(112, 40),
				false
			)
			stumbleAlert = createAlert(
				adornee,
				"StumbleAlert",
				"STUMBLE!",
				Color3.fromRGB(255, 218, 108),
				UDim2.fromOffset(112, 40),
				false
			)
		end
	end
	return {
		zone = { id = zone.Name, position = homePosition, minZ = floor and floor.minZ, maxZ = floor and floor.maxZ },
		model = model,
		humanoid = if rigged then humanoid else nil,
		aggroAlert = aggroAlert,
		sleepAlert = sleepAlert,
		sleepLabel = sleepLabel,
		stunAlert = stunAlert,
		trapAlert = trapAlert,
		dash = dash,
		throw = BaristaThrow.new(entry.index, props, folder),
		attackSlot = BaristaThrow.newAttackSlot(),
		chaseActiveFrom = math.huge,
		dashAlert = dashAlert,
		dashHighlight = dashHighlight,
		stumbleAlert = stumbleAlert,
		root = if rigged and root and root:IsA("BasePart") then root else nil,
		stunActive = false,
		trapActive = false,
		state = "sleeping",
		homePosition = homePosition,
		homeCFrame = homeCFrame,
		chaseSpeed = entry.chaseSpeed,
		lastBonkAt = nil,
		givenUp = {},
		strideJoints = if rigged then cacheStrideJoints(model) else nil,
		stridePhase = 0,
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

local function tryBonk(
	barista: Barista,
	target: Carrier,
	now: number,
	distance: number,
	contactPosition: Vector3,
	runway: Runway
): boolean
	if
		not BaristaAIService.canContactBonk(distance, now, barista.lastBonkAt)
		or not runway.dropCarriedBoba(target.player, "barista", CFrame.new(target.position), BONK_COOLDOWN)
	then
		return false
	end
	barista.lastBonkAt = now
	applyBonk(target.player, contactPosition)
	target.carrying = false
	return true
end

local function liveChaseRoot(barista: Barista, safeZoneZ: number): BasePart?
	local target = barista.target
	if barista.state ~= "chasing" or barista.stunActive or not target or not target.carrying then
		return nil
	end
	local state = playerState.getState(target.player)
	local carrying = state and state.carrying
	if not carrying or carrying.pickupId ~= target.pickupId then
		return nil
	end
	local root = playerState.getLivingRoot(target.player)
	return if root and playerState.isOnRunway(root.Position.Z, safeZoneZ) then root else nil
end

local function resumeDashChase(barista: Barista, safeZoneZ: number, seconds: number)
	local root = liveChaseRoot(barista, safeZoneZ)
	barista.dashResumeFallback = if root and not barista.humanoid then true else nil
	if root then
		barista.zone.position = barista.model:GetPivot().Position
		moveBarista(barista, root.Position, seconds, movementSpeed(barista))
	end
end

local function advanceThrow(barista: Barista, now: number, safeZoneZ: number)
	local throw, target = barista.throw, barista.target
	if not throw or not throw.pending then
		return
	end
	local root = liveChaseRoot(barista, safeZoneZ)
	if BaristaThrow.advance(throw, now, root and root.Position, safeZoneZ) and target then
		local tune = BaristaThrow.tuning
		playerState.slowCarry(target.player, target.pickupId, tune.slowMultiplier, tune.slowSeconds)
	end
end

local function advanceDash(
	barista: Barista,
	now: number,
	delta: number,
	bounds: BaristaDash.Bounds,
	safeZoneZ: number,
	runway: Runway
)
	local dash, target = barista.dash, barista.target
	if not dash or not dash.phase then
		return
	end
	local root = liveChaseRoot(barista, safeZoneZ)
	if not root or not target then
		BaristaDash.cancel(dash)
		syncDash(barista, now)
		return
	end
	target.position = root.Position
	local deadline = dash.deadline
	local position = barista.model:GetPivot().Position
	local endpoint, direction, phase =
		BaristaDash.advance(dash, now, position, target.position, barista.chaseSpeed, bounds, safeZoneZ)
	if phase == "burst" then
		local contact = BaristaDash.closestPoint(position, endpoint, target.position)
		if tryBonk(barista, target, now, (target.position - contact).Magnitude, contact, runway) then
			endpoint = contact
			BaristaDash.watchCarry(dash, nil)
		end
	end
	if phase == "windup" or phase == "burst" or phase == "stumble" then
		barista.model:PivotTo(CFrame.lookAt(endpoint, endpoint + direction))
		local baristaRoot = barista.root
		if baristaRoot then
			baristaRoot.AssemblyLinearVelocity = Vector3.new(0, baristaRoot.AssemblyLinearVelocity.Y, 0)
			baristaRoot.AssemblyAngularVelocity = Vector3.zero
		end
	end
	syncDash(barista, now)
	if not dash.phase then
		-- Recovery already used the part of this frame up to its deadline.
		local seconds = if phase then math.clamp(now - deadline, 0, delta) else delta
		resumeDashChase(barista, safeZoneZ, seconds)
	end
end

local function setState(barista: Barista, state: BaristaState, now: number)
	if barista.state == state then
		return
	end
	barista.state = state
	barista.stridePhase = 0
	if state ~= "chasing" then
		barista.wakeUntil = nil
	end
	if state == "sleeping" then
		barista.stunnedUntil = nil
		barista.trappedUntil = nil
		barista.model:PivotTo(barista.homeCFrame)
		if barista.humanoid then
			local root = barista.model:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") then
				barista.humanoid:MoveTo(root.Position)
			end
		end
	end
	updateEffects(barista, now, true)
end

function BaristaAIService.init(
	catalog: Catalog,
	stateService: StateService,
	runway: Runway,
	map: Instance,
	assets: Instance,
	folder: Folder,
	consumeTrapAt: ((Vector3, number) -> boolean)?
): ((Vector3, number, number) -> SwingResult?, (string, boolean) -> ())
	playerState = stateService
	local players = game:GetService("Players")
	local runService = game:GetService("RunService")
	local mapRunway = map:FindFirstChild("Runway")
	local templates = assets:FindFirstChild("Baristas")
	local props = assets:FindFirstChild("Props")
	local baristas: { Barista } = {}
	local coinWalls: { BaristaThrow.CoinWall } = {}
	local floorBounds: BaristaDash.Bounds?
	for _, entry in catalog.Zones do
		local zone = mapRunway and mapRunway:FindFirstChild(entry.id)
		local template = templates and templates:FindFirstChild(entry.id)
		local floor = zone and floorExtents(zone, runway)
		local coinWall = zone and zone:FindFirstChild("CoinWall")
		local barrier = coinWall and coinWall:FindFirstChild("Barrier")
		if barrier and barrier:IsA("BasePart") then
			local frame, size = barrier.CFrame, barrier.Size
			local halfDepth = (
				math.abs(frame.RightVector.Z) * size.X
				+ math.abs(frame.UpVector.Z) * size.Y
				+ math.abs(frame.LookVector.Z) * size.Z
			) / 2
			table.insert(coinWalls, { minZ = frame.Z - halfDepth, maxZ = frame.Z + halfDepth })
		end
		if zone and template and template:IsA("Model") then
			local barista = spawnBarista(zone, entry, template, folder, floor, props)
			if barista then
				table.insert(baristas, barista)
			end
		end
		if floor then
			-- The continuous runway may span multiple zones during a chase.
			if floorBounds then
				floorBounds.minX = math.max(floorBounds.minX, floor.minX)
				floorBounds.maxX = math.min(floorBounds.maxX, floor.maxX)
				floorBounds.minZ = math.min(floorBounds.minZ, floor.minZ)
				floorBounds.maxZ = math.max(floorBounds.maxZ, floor.maxZ)
			else
				floorBounds = floor
			end
		end
	end
	local boundary = playerState.getSafeZoneZ(map)
	local dashBounds = floorBounds or { minX = -72, maxX = 72, minZ = boundary, maxZ = boundary + 880 }

	local function checkTrap(barista: Barista, position: Vector3, now: number)
		if
			consumeTrapAt
			and barista.state == "chasing"
			and barista.trappedUntil == nil
			and consumeTrapAt(position, now)
		then
			barista.trappedUntil = now + TRAP_STUN_SECONDS
		end
	end

	local elapsed = 0
	local carriers: { Carrier } = {}
	local carriersByPlayer: { [Player]: Carrier } = {}
	local chaseTime: { [Player]: number } = {}
	local carrierAttacks: { [Player]: BaristaThrow.CarrierAttacks } = {}
	runService.Heartbeat:Connect(function(delta)
		elapsed += delta
		local now = os.clock()
		local safeZoneZ = playerState.getSafeZoneZ(map)
		if elapsed < STEP_INTERVAL then
			for _, barista in baristas do
				if not isSpawned(barista.model) then
					if barista.throw then
						BaristaThrow.cancel(barista.throw, now)
					end
					BaristaThrow.endAttack(barista.attackSlot, now)
				else
					local dashing = barista.dash and barista.dash.phase
					if dashing or (barista.throw and barista.throw.pending) then
						checkTrap(barista, barista.model:GetPivot().Position, now)
					end
					updateEffects(barista, now)
					advanceThrow(barista, now, safeZoneZ)
					if not barista.stunActive and not barista.trapActive then
						if barista.dash and barista.dash.phase then
							advanceDash(barista, now, delta, dashBounds, safeZoneZ, runway)
						elseif dashing or barista.dashResumeFallback then
							resumeDashChase(barista, safeZoneZ, delta)
						end
						animateStride(barista, delta, now)
					end
				end
			end
			return
		end
		local step = elapsed
		elapsed = 0
		local activeEvent = playerState.getActiveEvent()
		local fogChaseSeconds = EventCatalog.getFogChaseSeconds(activeEvent)
		for player, attacks in carrierAttacks do
			local state = playerState.getState(player)
			if not state or (not state.carrying and now >= attacks.slot.readyAt) then
				carrierAttacks[player] = nil
			end
		end
		table.clear(carriers)
		table.clear(carriersByPlayer)
		table.clear(chaseTime)
		for _, player in players:GetPlayers() do
			local state = playerState.getState(player)
			local carried = state and state.carrying
			local root = carried and playerState.getLivingRoot(player)
			if carried and root then
				local boba = catalog.getBoba(carried.bobaId)
				local carrier: Carrier = {
					player = player,
					position = root.Position,
					carrying = true,
					originZoneId = boba and boba.zoneId,
					pickupId = carried.pickupId,
				}
				table.insert(carriers, carrier)
				carriersByPlayer[player] = carrier
			end
		end
		for _, barista in baristas do
			if not isSpawned(barista.model) then
				if barista.throw then
					BaristaThrow.cancel(barista.throw, now)
				end
				BaristaThrow.endAttack(barista.attackSlot, now)
				continue
			end
			-- Fallback pursuit after dash exit has already moved on individual frames.
			local movementStep = if barista.dashResumeFallback then delta else step
			barista.dashResumeFallback = nil
			clearEndedCarries(barista)
			if not fogChaseSeconds then
				barista.fogChaseTime = nil
			end
			barista.zone.position = barista.model:GetPivot().Position
			checkTrap(barista, barista.zone.position, now)
			updateEffects(barista, now)
			if barista.stunActive or barista.trapActive then
				local previous = barista.target
				local current = previous and carriersByPlayer[previous.player]
				if
					not current
					or not sameCarry(previous, current)
					or not playerState.isOnRunway(current.position.Z, safeZoneZ)
				then
					barista.fogChaseTime = nil
				end
				continue
			end
			local target, distance = BaristaAIService.decideTarget(barista.zone, carriers, safeZoneZ, barista.givenUp)
			local wakeUntil = if barista.state == "sleeping" then now + WAKE_DELAY else barista.wakeUntil
			-- Credit just the active portion of this AI step.
			local chaseStart = math.max(
				wakeUntil or -math.huge,
				barista.stunnedUntil or -math.huge,
				barista.trappedUntil or -math.huge
			)
			local credit = math.min(step, math.max(0, now - chaseStart))
			if fogChaseSeconds and target then
				local total = barista.fogChaseTime
				-- Start at zero the first time this chase is observed in fog.
				total = if total and sameCarry(barista.target, target) then total + credit else 0
				barista.fogChaseTime = total
				if total >= fogChaseSeconds then
					barista.givenUp[target.player] = target.pickupId
					-- The final active sample shares the same per-player max as other chases.
					chaseTime[target.player] = math.max(chaseTime[target.player] or 0, credit)
					target = nil
				end
			end
			local dash = barista.dash
			local throw = barista.throw
			if not sameCarry(barista.target, target) then
				barista.chaseActiveFrom = if target then math.max(now, wakeUntil or now) else math.huge
				if dash then
					BaristaDash.watchCarry(dash, if target then barista.chaseActiveFrom else nil)
					syncDash(barista, now)
				end
				if throw then
					BaristaThrow.cancel(throw, now)
				end
			end
			if
				target
				and (not dash or dash.phase ~= "burst")
				and tryBonk(barista, target, now, distance, barista.zone.position, runway)
			then
				target = nil
				if dash then
					BaristaDash.watchCarry(dash, nil)
					syncDash(barista, now)
				end
				if throw then
					BaristaThrow.cancel(throw, now)
				end
			end
			barista.target = target
			if target then
				setState(barista, "chasing", now)
				if wakeUntil and now < wakeUntil then
					barista.wakeUntil = wakeUntil
					local position = barista.zone.position
					local offset = horizontalOffset(position, target.position)
					if offset.Magnitude > 0 then
						barista.model:PivotTo(CFrame.lookAt(position, position + offset))
					end
				else
					-- Multiple Bobaristas share the longest overlapping sample.
					chaseTime[target.player] = math.max(chaseTime[target.player] or 0, credit)
					barista.wakeUntil = nil
					advanceThrow(barista, now, safeZoneZ)
					if dash then
						local attacks = carrierAttacks[target.player]
						if not attacks then
							attacks = { slot = BaristaThrow.newAttackSlot() }
							carrierAttacks[target.player] = attacks
						end
						if
							BaristaThrow.canAttack(barista.attackSlot, attacks.slot, "dash", now)
							and BaristaDash.tryStart(
								dash,
								now,
								barista.zone.position,
								target.position,
								dashBounds,
								safeZoneZ
							)
						then
							BaristaThrow.beginAttack(barista.attackSlot, attacks.slot, "dash")
							syncDash(barista, now)
						elseif throw and attacks.thrownPickupId ~= target.pickupId then
							local state = playerState.getState(target.player)
							local root = state and playerState.getLivingRoot(target.player)
							if state and root then
								BaristaThrow.tryStart(
									throw,
									barista.attackSlot,
									attacks,
									target.pickupId,
									now,
									barista.chaseActiveFrom,
									barista.zone.position,
									target.position,
									root.AssemblyLinearVelocity,
									state.walkSpeed * EventCatalog.getWalkSpeedMultiplier(activeEvent),
									dashBounds,
									safeZoneZ,
									coinWalls
								)
							end
						end
					end
					if dash and dash.phase then
						advanceDash(barista, now, delta, dashBounds, safeZoneZ, runway)
					else
						moveBarista(barista, target.position, math.min(credit, movementStep), movementSpeed(barista))
					end
				end
			elseif horizontalOffset(barista.zone.position, barista.homePosition).Magnitude > HOME_DISTANCE then
				setState(barista, "returning", now)
				local returnStep = if barista.trappedUntil
					then math.min(movementStep, now - barista.trappedUntil)
					else movementStep
				moveBarista(barista, barista.homePosition, returnStep, movementSpeed(barista))
			else
				setState(barista, "sleeping", now)
			end
			if not target then
				barista.fogChaseTime = nil
			end
			animateStride(barista, delta, now)
		end
		for player, seconds in chaseTime do
			runway.recordChaseTime(player, seconds)
		end
	end)

	local function swing(position: Vector3, radius: number, now: number): SwingResult?
		local nearest: Barista?
		local minDistance = radius
		local ineligible: SwingResult?
		for _, barista in baristas do
			if isSpawned(barista.model) then
				local distance = (barista.model:GetPivot().Position - position).Magnitude
				if distance <= radius then
					if barista.stunnedUntil ~= nil then
						ineligible = "alreadyStunned"
					elseif barista.state ~= "chasing" then
						ineligible = ineligible or "ineligible"
					elseif not nearest or distance < minDistance then
						nearest, minDistance = barista, distance
					end
				end
			end
		end
		if not nearest then
			return ineligible
		end
		nearest.stunnedUntil = now + STUN_SECONDS
		updateEffects(nearest, now)
		return "stunned"
	end

	local function setWakingCue(zoneId: string, active: boolean)
		for _, barista in baristas do
			local label = barista.sleepLabel
			if barista.zone.id == zoneId and label and isSpawned(barista.model) then
				local text = if active then "?" else "ZZZ"
				if label.Text ~= text then
					label.Text = text
				end
				return
			end
		end
	end

	return swing, setWakingCue
end

return BaristaAIService
