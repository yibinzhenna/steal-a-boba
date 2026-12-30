--!strict

local EventCatalog = require(game:GetService("ReplicatedStorage").Shared.EventCatalog)
local EventService = require(script.Parent.EventService)
local CoinWalls = require(script.Parent.CoinWallService)

type Catalog = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog))
type Boba = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog).Bobas[1])
type Mutation = typeof(require(game.ReplicatedStorage.Shared.BobaCatalog).Mutations[1])
type StateService = typeof(require(script.Parent.PlayerStateService))
type Carrying = typeof(assert(require(script.Parent.PlayerStateService).createState().carrying, "Carrying type"))
type Rng = () -> number
type EventOptions = { clock: (() -> number)?, rng: Rng? }
type SignLabel = TextLabel | TextButton
type RollFlags = { frostyRolled: boolean, spicyRolled: boolean }
type TripClock = {
	grabZ: number,
	grabbedAt: number,
	carrySpeed: number,
}
type CarryOrigin = RollFlags & {
	zone: Zone,
	pad: BasePart?,
	cframe: CFrame,
	snowEligible: boolean,
	chaseSeconds: number,
	grabZ: number,
	grabbedAt: number,
	tripSpeed: number?,
	verifiedHome: boolean,
}

type GrabCheck = {
	carrying: boolean,
	pickupExists: boolean,
	pickupClaimed: boolean,
	distance: number,
	maxDistance: number,
	now: number?,
	lockedUntil: number?,
}

type BonkCheck = {
	now: number,
	lastBonkAt: number?,
	cooldown: number,
	attackerZ: number,
	targetZ: number,
	safeZoneZ: number,
	distance: number,
	maxDistance: number,
	targetCarrying: boolean,
}

type Zone = {
	id: string,
	pads: { BasePart },
	spawnPads: Instance?,
	floor: CFrame?,
	size: Vector3?,
}

type GrabHold = { character: Model, startedAt: number, graceUntil: number? }

type Pickup = RollFlags & {
	carrying: Carrying,
	model: Model,
	zone: Zone,
	claimed: boolean,
	serial: number,
	pad: BasePart?,
	holdTime: number,
	holds: { [Player]: GrabHold },
	expiresAt: number?,
	tripClock: TripClock?,
}

type InHand = {
	container: Model,
	weld: WeldConstraint,
	pose: AnimationTrack?,
	connections: { RBXScriptConnection },
}
type CarriedVisual = {
	character: Model,
	handle: BasePart,
	cup: Model,
	inHand: InHand?,
	tool: Tool?,
	effect: Model?,
}

local GRAB_DISTANCE = 12
local HOLD_SLACK = 0.25
local HOLD_START_LEAD_TIME = 0.4
local HOLD_GRACE = 0.5
local HOLD_STALE_AFTER = 3
local BONK_DISTANCE = 8
local BONK_COOLDOWN = 1.5
local BONK_LOCKOUT = 1.5
local SPAWN_INTERVAL = 6
local REVEAL_INTERVAL = 0.1
local NORMAL_SECONDS = 240
local RUSH_SECONDS = 60
local MAX_ZONE_PICKUPS = 3
local MAX_FLOOR_DROPS = 10
local FLOOR_DROP_LIFETIME = 60
local MUTATION_WEIGHTS = { 88, 8, 3, 0.9, 0.1 }

local catalog: Catalog
local playerState: StateService
local map: Instance
local activeBobas: Folder
local assets: Instance
local effectRevealed: RemoteEvent
local effectWeld: WeldConstraint
local carriedToolTemplate: Tool
local rushHourSign: Instance?
local rushHourTitles: { [SignLabel]: boolean } = {}
type BaristaSwing = (Vector3, number, number) -> ("stunned" | "alreadyStunned" | "ineligible")?
local swingAtBarista: BaristaSwing?
local setWakingCue: ((string, boolean) -> ())?
local players: Players
local clock: () -> number = os.clock
local weather: typeof(EventService.new(function()
	return 0, 0, false
end, function() end))

local zones: { Zone } = {}
local pickups: { [string]: Pickup } = {}
local carriedVisuals: { [Player]: CarriedVisual } = {}
local carriedOrigins: { [Player]: CarryOrigin } = {}
local lockedUntil: { [Player]: number } = {}
local bats: { [Player]: Tool } = {}
local lastBonkAt: { [Player]: number } = {}
local serial = 0

local RunwayService = {}

local function weightedIndex(weights: { number }, rng: Rng): number
	local total = 0
	for _, weight in weights do
		total += weight
	end
	local roll = rng() * total
	for index, weight in weights do
		roll -= weight
		if roll < 0 then
			return index
		end
	end
	return #weights
end

function RunwayService.pickBoba(zoneId: string, isRushHour: boolean, rng: Rng): Boba?
	local bobas = catalog.getBobasByZone(zoneId)
	if #bobas == 0 then
		return nil
	end
	local weights: { number } = {}
	for index, boba in bobas do
		weights[index] = if boba.rarity == "Common" then 80 elseif isRushHour then 50 else 20
	end
	return bobas[weightedIndex(weights, rng)]
end

function RunwayService.pickMutation(isRushHour: boolean, rng: Rng, eventId: string?): Mutation
	local weights = MUTATION_WEIGHTS
	local multiplier = if isRushHour then 3 else EventCatalog.getMutationWeightMultiplier(eventId)
	if multiplier ~= 1 then
		weights = table.clone(weights)
		for index = 2, #weights do
			weights[index] *= multiplier
		end
	end
	return catalog.Mutations[weightedIndex(weights, rng)]
end

local function cycleAt(elapsed: number): (number, number, boolean)
	local duration = NORMAL_SECONDS + RUSH_SECONDS
	local phase = elapsed % duration
	return math.floor(elapsed / duration), phase, phase >= NORMAL_SECONDS
end

-- The countdown always shows seconds until the next phase change.
function RunwayService.rushHourAt(elapsed: number): (number, boolean)
	local _, phase, isRushHour = cycleAt(elapsed)
	if not isRushHour then
		return math.ceil(NORMAL_SECONDS - phase), false
	end
	return math.ceil(NORMAL_SECONDS + RUSH_SECONDS - phase), true
end

function RunwayService.formatRushHourCountdown(remainingSeconds: number, isRushHour: boolean): string
	local seconds = math.floor(math.max(remainingSeconds, 0))
	return string.format(
		"%s%02d:%02d",
		if isRushHour then "RUSH HOUR! " else "",
		math.floor(seconds / 60),
		seconds % 60
	)
end

local function writeRecommendedSpeedSign(zone: Folder, speed: number)
	local sign = zone:FindFirstChild("SpeedSign")
	if not sign or not (sign:IsA("Model") or sign:IsA("Folder")) then
		return
	end
	local board = sign:FindFirstChild("Board")
	local surface = if board and board:IsA("BasePart") then board:FindFirstChild("SurfaceGui") else nil
	local label = if surface and surface:IsA("SurfaceGui") then surface:FindFirstChild("SpeedLabel") else nil
	if label and label:IsA("TextLabel") then
		label.Text = string.format("Recommended Speed %d", speed)
	end
end

local function signIsParented(sign: Instance): boolean
	return sign.Parent ~= nil
end

local function writeSignLabel(label: SignLabel, text: string, scaleText: boolean)
	if label:IsA("TextLabel") then
		if scaleText and not label.TextScaled then
			label.TextScaled = true
		end
		if label.Text ~= text then
			label.Text = text
		end
		return
	end
	local button = label :: TextButton
	if scaleText and not button.TextScaled then
		button.TextScaled = true
	end
	if button.Text ~= text then
		button.Text = text
	end
end

local function updateRushHourSign(elapsed: number)
	local sign = rushHourSign
	if sign then
		-- The verifier invalidates destroyed Instance handles.
		local ok, parented = pcall(signIsParented, sign)
		if not ok or not parented then
			sign = nil
		end
	end
	if not sign then
		local runway = map:FindFirstChild("Runway")
		sign = map:FindFirstChild("RushHourSign") or (runway and runway:FindFirstChild("RushHourSign"))
		rushHourSign = sign
	end
	if not sign then
		table.clear(rushHourTitles)
		return
	end

	local titles: { [SignLabel]: boolean } = {}
	local countdowns: { SignLabel } = {}
	for _, descendant in sign:GetDescendants() do
		if descendant:IsA("TextLabel") or descendant:IsA("TextButton") then
			if rushHourTitles[descendant] then
				titles[descendant] = true
			elseif string.match(string.upper(descendant.Text), "^%s*RUSH HOUR%s*$") then
				local surface = descendant:FindFirstAncestorWhichIsA("SurfaceGui")
				if surface and (surface == sign or surface:IsDescendantOf(sign)) then
					titles[descendant] = true
				end
			end
			if descendant.Name == "CountdownLabel" then
				table.insert(countdowns, descendant)
			end
		elseif descendant.Name == "CountdownLabel" then
			local label = descendant:FindFirstChildWhichIsA("TextLabel", true)
			if label then
				table.insert(countdowns, label)
			end
		end
	end
	-- Keep titles already rewritten by the server, and release labels no longer on the sign.
	rushHourTitles = titles

	local remaining, isRushHour = RunwayService.rushHourAt(elapsed)
	local hasTitles = next(titles) ~= nil
	if hasTitles then
		local title = "RUSH HOUR"
		if not isRushHour then
			local eventId, eventRemaining = weather.getState()
			local event = EventCatalog.getEvent(eventId)
			if event then
				title = string.upper(event.name)
				remaining = eventRemaining
			else
				title = "NEXT EVENT IN"
				local _, phase = cycleAt(elapsed)
				local weatherStart = EventService.Tuning.startSeconds
				if phase < weatherStart then
					remaining = math.min(remaining, math.ceil(weatherStart - phase))
				end
			end
		end
		for label in titles do
			writeSignLabel(label, title, true)
		end
	end

	local text = RunwayService.formatRushHourCountdown(remaining, isRushHour and not hasTitles)
	for _, label in countdowns do
		writeSignLabel(label, text, false)
	end
end

function RunwayService.canGrab(check: GrabCheck): boolean
	return not check.carrying
		and check.pickupExists
		and not check.pickupClaimed
		and check.distance <= check.maxDistance
		and (check.now == nil or check.lockedUntil == nil or check.now >= check.lockedUntil)
end

function RunwayService.canBonk(check: BonkCheck): boolean
	return check.targetCarrying
		and check.distance <= check.maxDistance
		and (check.lastBonkAt == nil or check.now - check.lastBonkAt >= check.cooldown)
		and playerState.isOnRunway(check.attackerZ, check.safeZoneZ)
		and playerState.isOnRunway(check.targetZ, check.safeZoneZ)
end

function RunwayService.getFloorBounds(floor: Instance?): (CFrame?, Vector3?)
	if floor and floor:IsA("BasePart") then
		return floor.CFrame, floor.Size
	elseif floor and floor:IsA("Model") and floor:FindFirstChildWhichIsA("BasePart", true) then
		return floor:GetBoundingBox()
	end
	return nil, nil
end

function RunwayService.cloneBoba(bobaId: string, mutation: string): Model?
	local boba = catalog.getBoba(bobaId)
	local bobas = assets:FindFirstChild("Bobas")
	local template = boba and bobas and bobas:FindFirstChild(boba.assetName)
	if not template or not template:IsA("Model") or not template.PrimaryPart then
		return nil
	end
	local clone = template:Clone()
	clone:SetAttribute("BobaId", bobaId)
	clone:SetAttribute("Mutation", mutation)
	for _, instance in clone:GetDescendants() do
		if instance:IsA("BasePart") then
			instance.Anchored = true
			instance.CanCollide = false
			instance.CanTouch = false
		end
	end
	return clone
end

local function cloneEffect(assetRoot: Instance?, name: string): Instance?
	local vfx = assetRoot and assetRoot:FindFirstChild("VFX")
	local template = vfx and vfx:FindFirstChild(name)
	return if template and template.Archivable then template:Clone() else nil
end

local function positionEffect(effect: Instance, frame: CFrame, instances: { Instance })
	local offset: CFrame?
	if effect:IsA("BasePart") then
		offset = frame * effect.CFrame:Inverse()
	elseif effect:IsA("Model") then
		effect:PivotTo(frame)
	elseif effect:IsA("Folder") then
		local firstPart = effect:FindFirstChildWhichIsA("BasePart", true)
		if firstPart then
			offset = frame * firstPart.CFrame:Inverse()
		end
	end
	for _, instance in instances do
		if instance:IsA("BasePart") then
			if offset then
				instance.CFrame = offset * instance.CFrame
			end
			instance.Anchored = true
			instance.CanCollide = false
			instance.CanTouch = false
			instance.CanQuery = false
		end
	end
end

local function needsEffectMount(instance: Instance): boolean
	local parent = instance.Parent
	return (instance:IsA("Attachment") or instance:IsA("ParticleEmitter"))
		and not (parent and (parent:IsA("BasePart") or parent:IsA("Attachment")))
end

function RunwayService.playBurst(name: "DepositBurst" | "BonkBurst", frame: CFrame)
	local assetRoot: Instance? = assets
	if name == "DepositBurst" then
		local storage = game:GetService("ReplicatedStorage")
		assetRoot = storage and storage:FindFirstChild("Assets")
	end
	local effect = cloneEffect(assetRoot, name)
	if not effect then
		return
	end
	local world = game:GetService("Workspace")
	local parent = world:FindFirstChild("Runtime") or world
	local instances = effect:GetDescendants()
	table.insert(instances, effect)
	positionEffect(effect, frame, instances)

	local cleanup = effect
	local host: BasePart?
	for _, instance in instances do
		if needsEffectMount(instance) then
			if not host then
				local part = Instance.new("Part")
				part.Name = "BurstOrigin"
				part.CFrame = frame
				part.Transparency = 1
				part.Anchored = true
				part.CanCollide = false
				part.CanTouch = false
				part.CanQuery = false
				host = part
				if effect:IsA("Attachment") or effect:IsA("ParticleEmitter") then
					cleanup = part
				else
					part.Parent = effect
				end
			end
			instance.Parent = host
		end
	end
	cleanup.Parent = parent
	for _, instance in instances do
		if instance:IsA("ParticleEmitter") then
			local count = instance:GetAttribute("EmitCount") or effect:GetAttribute("EmitCount")
			local emitted = pcall(function()
				instance:Emit(if typeof(count) == "number" then math.max(0, math.floor(count)) else 12)
			end)
			if not emitted then
				instance.Enabled = true
				task.delay(0.1, function()
					if instance.Parent then
						instance.Enabled = false
					end
				end)
			end
		end
	end
	local debris = game:GetService("Debris")
	if debris then
		debris:AddItem(cleanup, 2)
	else
		task.delay(2, function()
			cleanup:Destroy()
		end)
	end
end

local function addRarityBeam(model: Model, bobaId: string)
	local boba = catalog.getBoba(bobaId)
	local primary = model.PrimaryPart
	if not boba or (boba.rarity ~= "Legendary" and boba.rarity ~= "Secret") or not primary then
		return
	end
	local effect = cloneEffect(assets, "RarityBeam")
	if not effect then
		return
	end
	local frame = model:GetPivot()
	local instances = effect:GetDescendants()
	table.insert(instances, effect)
	positionEffect(effect, frame, instances)
	local mount: Instance = if effect:IsA("Attachment")
			or effect:IsA("ParticleEmitter")
			or effect:IsA("Beam")
		then primary
		else model
	effect.Parent = mount

	local function endpoint(attachment: Attachment?, height: number): Attachment
		if attachment and attachment:IsDescendantOf(model) then
			return attachment
		end
		local point = Instance.new("Attachment")
		point.CFrame = primary.CFrame:ToObjectSpace(frame * CFrame.new(0, height, 0))
		point.Parent = primary
		return point
	end
	for _, instance in instances do
		if needsEffectMount(instance) then
			instance.Parent = primary
			if instance:IsA("Attachment") then
				instance.CFrame = primary.CFrame:ToObjectSpace(frame) * instance.CFrame
			end
		end
		if instance:IsA("Beam") then
			instance.Attachment0 = endpoint(instance.Attachment0, 0)
			instance.Attachment1 = endpoint(instance.Attachment1, 6)
		end
	end
	if effect:IsA("Attachment") then
		effect.CFrame = primary.CFrame:ToObjectSpace(frame)
	end
end

local function isLivePickup(pickup: Pickup): boolean
	return not pickup.claimed and pickup.model.Parent == activeBobas
end

local function canReachPickup(player: Player, pickup: Pickup, root: BasePart, carrying: boolean): boolean
	return isLivePickup(pickup)
		and RunwayService.canGrab({
			carrying = carrying,
			pickupExists = true,
			pickupClaimed = false,
			distance = (root.Position - pickup.model:GetPivot().Position).Magnitude,
			maxDistance = GRAB_DISTANCE,
			now = os.clock(),
			lockedUntil = lockedUntil[player],
		})
end

local function isPickupZoneLocked(unlockedZone: number, pickup: Pickup): boolean
	local boba = catalog.getBoba(pickup.carrying.bobaId)
	return boba ~= nil and CoinWalls.isZoneLocked(unlockedZone, boba.zoneId)
end

local function updateWakingCue(zone: Zone)
	if not setWakingCue then
		return
	end
	for _, pickup in pickups do
		if pickup.zone == zone and isLivePickup(pickup) then
			for _, hold in pickup.holds do
				if not hold.graceUntil then
					setWakingCue(zone.id, true)
					return
				end
			end
		end
	end
	setWakingCue(zone.id, false)
end

local function clearHold(player: Player, pickup: Pickup)
	local hold = pickup.holds[player]
	if hold then
		pickup.holds[player] = nil
		if not hold.graceUntil then
			updateWakingCue(pickup.zone)
		end
	end
end

local function clearPlayerHolds(player: Player, keep: Pickup?)
	for _, pickup in pickups do
		if pickup ~= keep then
			clearHold(player, pickup)
		end
	end
end

local function holdExpired(pickup: Pickup, hold: GrabHold, now: number): boolean
	local graceUntil = hold.graceUntil
	return if graceUntil then now >= graceUntil else now >= hold.startedAt + pickup.holdTime + HOLD_STALE_AFTER
end

local function pruneHolds(now: number)
	for _, pickup in pickups do
		for player, hold in pickup.holds do
			if player.Character ~= hold.character or holdExpired(pickup, hold, now) or not isLivePickup(pickup) then
				clearHold(player, pickup)
			end
		end
	end
end

local function beginHold(player: Player, pickup: Pickup)
	local state = playerState.getState(player)
	local character = player.Character
	local root = playerState.getLivingRoot(player)
	if
		not state
		or not character
		or not root
		or not playerState.isReady(player)
		or state.carrying
		or not isLivePickup(pickup)
		or isPickupZoneLocked(state.unlockedZone, pickup)
	then
		return
	end
	local walkSpeed = state.walkSpeed * EventCatalog.getWalkSpeedMultiplier(playerState.getActiveEvent())
	if
		(root.Position - pickup.model:GetPivot().Position).Magnitude
		> GRAB_DISTANCE + walkSpeed * HOLD_START_LEAD_TIME
	then
		return
	end
	local now = clock()
	local hold = pickup.holds[player]
	if hold and hold.character == character and not hold.graceUntil and not holdExpired(pickup, hold, now) then
		return
	end
	pickup.holds[player] = { character = character, startedAt = now }
	clearPlayerHolds(player, pickup)
	updateWakingCue(pickup.zone)
end

local function endHold(player: Player, pickup: Pickup)
	local hold = pickup.holds[player]
	if not hold or hold.graceUntil then
		return
	end
	local now = clock()
	if holdExpired(pickup, hold, now) or now - hold.startedAt < pickup.holdTime - HOLD_SLACK then
		clearHold(player, pickup)
	else
		-- Roblox can report the release before Triggered, even for a completed hold.
		hold.graceUntil = now + HOLD_GRACE
		updateWakingCue(pickup.zone)
	end
end

local function removePickup(pickup: Pickup)
	pickups[pickup.carrying.pickupId] = nil
	if next(pickup.holds) then
		table.clear(pickup.holds)
		updateWakingCue(pickup.zone)
	end
	pickup.model:Destroy()
end

local function pruneFloorDrops(now: number): (number, Pickup?)
	local count = 0
	local oldest: Pickup?
	for _, pickup in pickups do
		local expiresAt = pickup.expiresAt
		if expiresAt then
			if now >= expiresAt then
				removePickup(pickup)
			else
				count += 1
				if not oldest or pickup.serial < oldest.serial then
					oldest = pickup
				end
			end
		end
	end
	return count, oldest
end

local function spawnPickup(
	zone: Zone,
	bobaId: string,
	mutation: string,
	frame: CFrame,
	pad: BasePart?,
	replacement: Pickup?,
	effect: string?,
	rolls: RollFlags?,
	tripClock: TripClock?
): Pickup?
	local model = RunwayService.cloneBoba(bobaId, mutation)
	if not model then
		return nil
	end
	if replacement then
		removePickup(replacement)
	end
	local expiresAt: number?
	if not pad then
		local now = clock()
		local count, oldest = pruneFloorDrops(now)
		while count >= MAX_FLOOR_DROPS and oldest do
			removePickup(oldest)
			count, oldest = pruneFloorDrops(now)
		end
		expiresAt = now + FLOOR_DROP_LIFETIME
	end
	serial += 1
	local id = tostring(serial)
	model:SetAttribute("PickupId", id)
	model:SetAttribute("ZoneId", zone.id)
	model:PivotTo(frame)
	addRarityBeam(model, bobaId)
	local boba = catalog.getBoba(bobaId)
	local holdTime = if pad and boba then catalog.getGrabHoldTime(boba.rarity) else 0
	local carrying: Carrying = { bobaId = bobaId, mutation = mutation, pickupId = id, effect = effect }
	local pickup: Pickup = {
		carrying = carrying,
		model = model,
		zone = zone,
		claimed = false,
		serial = serial,
		pad = pad,
		holdTime = holdTime,
		holds = {},
		expiresAt = expiresAt,
		tripClock = tripClock,
		frostyRolled = rolls ~= nil and rolls.frostyRolled,
		spicyRolled = rolls ~= nil and rolls.spicyRolled,
	}
	pickups[id] = pickup
	local host = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	if host then
		host.CanQuery = true
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "GrabPrompt"
		prompt.ActionText = "Grab"
		prompt.ObjectText = (boba and boba.name) or bobaId
		prompt.Enabled = true
		prompt.HoldDuration = holdTime
		prompt.MaxActivationDistance = GRAB_DISTANCE
		prompt.RequiresLineOfSight = false
		prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		if holdTime > 0 then
			prompt.PromptButtonHoldBegan:Connect(function(player)
				beginHold(player, pickup)
			end)
			prompt.PromptButtonHoldEnded:Connect(function(player)
				endHold(player, pickup)
			end)
		end
		prompt.Triggered:Connect(function(player)
			RunwayService.grab(player, id)
		end)
		prompt.Parent = host
	end
	model.Parent = activeBobas
	return pickup
end

local function zonePopulation(zone: Zone): (number, Pickup?)
	local count = 0
	local oldest: Pickup?
	for _, pickup in pickups do
		if pickup.zone == zone and pickup.pad then
			count += 1
			if not oldest or pickup.serial < oldest.serial then
				oldest = pickup
			end
		end
	end
	return count, oldest
end

local function isUsablePad(zone: Zone, pad: BasePart): boolean
	local spawnPads = zone.spawnPads
	return pad.Parent ~= nil and spawnPads ~= nil and spawnPads.Parent ~= nil and pad:IsDescendantOf(spawnPads)
end

local function pickupOnPad(pad: BasePart): Pickup?
	for _, pickup in pickups do
		if pickup.pad == pad then
			return pickup
		end
	end
	return nil
end

local function padTop(pad: BasePart): CFrame
	return pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)
end

local function spawnFreshPickup(zone: Zone, pad: BasePart, isRushHour: boolean, replacement: Pickup?): Pickup?
	local boba = RunwayService.pickBoba(zone.id, isRushHour, math.random)
	if not boba then
		return nil
	end
	local eventId = weather.getState()
	local mutation = RunwayService.pickMutation(isRushHour, math.random, eventId)
	local effect = replacement and replacement.carrying.effect
	local pickup = spawnPickup(zone, boba.id, mutation.id, padTop(pad), pad, replacement, effect, replacement)
	if pickup and not effect and weather.rollFizzy() then
		RunwayService.awardPickupEffect(pickup.carrying.pickupId, "Fizzy")
	end
	return pickup
end

local function fillZones(isRushHour: boolean)
	for _, zone in zones do
		local count = zonePopulation(zone)
		local cap = math.min(#zone.pads, MAX_ZONE_PICKUPS)
		for _, pad in zone.pads do
			if count >= cap then
				break
			end
			if isUsablePad(zone, pad) and not pickupOnPad(pad) and spawnFreshPickup(zone, pad, isRushHour) then
				count += 1
			end
		end
	end
end

local function scaleCarriedBoba(model: Model)
	local scaled = pcall(function()
		model:ScaleTo(0.5)
	end)
	if scaled then
		return
	end
	local pivot = model:GetPivot()
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			local offset = pivot:ToObjectSpace(part.CFrame)
			local pivotOffset = part.PivotOffset
			part.Size *= 0.5
			part.CFrame = pivot * (offset.Rotation + offset.Position * 0.5)
			part.PivotOffset = pivotOffset.Rotation + pivotOffset.Position * 0.5
		end
	end
end

local function weldEffectPart(part0: BasePart, part1: BasePart)
	local weld = effectWeld:Clone()
	weld.Part0 = part0
	weld.Part1 = part1
	weld.Parent = part1
end

local function clearBobaAttributes(instance: Instance)
	instance:SetAttribute("BobaId", nil)
	instance:SetAttribute("Mutation", nil)
end

local function isCarryLabel(instance: Instance): boolean
	return instance:IsA("BillboardGui") or instance:IsA("SurfaceGui") or instance:IsA("Humanoid")
end

function RunwayService.attachBobaEffect(target: Model | BasePart, effectId: string?, held: boolean?): Model?
	local entry = catalog.getEffect(effectId)
	if not entry then
		return nil
	end
	local folder = assets:FindFirstChild("BobaEffects")
	local template = folder and folder:FindFirstChild(entry.vfxName)
	if not template or not template:IsA("Model") or not template.Archivable then
		return nil
	end
	local mount: BasePart?
	if target:IsA("Model") then
		local shell = target:FindFirstChild("CupShell", true)
		mount = if shell and shell:IsA("BasePart") then shell else target.PrimaryPart
	else
		mount = target
	end
	if not mount then
		return nil
	end

	local effect = template:Clone()
	local root = effect:FindFirstChild("Root", true)
	if not root or not root:IsA("BasePart") then
		effect:Destroy()
		return nil
	end
	local parts: { BasePart } = {}
	for _, instance in effect:GetDescendants() do
		if
			instance:IsA("LuaSourceContainer")
			or instance:IsA("JointInstance")
			or instance:IsA("WeldConstraint")
			or (held and (isCarryLabel(instance) or instance:IsA("ProximityPrompt")))
		then
			instance:Destroy()
		elseif instance:IsA("BasePart") then
			instance.Anchored = false
			instance.CanCollide = false
			instance.CanTouch = false
			instance.CanQuery = false
			instance.Massless = true
			table.insert(parts, instance)
		end
	end
	-- The held cup is already scaled. Match it before creating welds at the final offsets.
	if held then
		clearBobaAttributes(effect)
		for _, instance in effect:GetDescendants() do
			clearBobaAttributes(instance)
		end
		scaleCarriedBoba(effect)
	end
	effect:PivotTo(if target:IsA("Model") then target:GetPivot() else target.CFrame)
	for _, part in parts do
		if part ~= root then
			weldEffectPart(root, part)
		end
	end
	weldEffectPart(mount, root)
	effect.Parent = target
	return effect
end

local function carriedToolName(carrying: Carrying): string
	local boba = assert(catalog.getBoba(carrying.bobaId))
	local name = if carrying.mutation == "Normal"
		then boba.name
		else string.format("[%s] %s", carrying.mutation, boba.name)
	return if carrying.revealed and carrying.effect then carrying.effect .. " " .. name else name
end

local function refreshCarriedEffect(player: Player, carrying: Carrying)
	local visual = carriedVisuals[player]
	if visual then
		if visual.effect then
			visual.effect:Destroy()
		end
		visual.effect = if carrying.revealed
			then RunwayService.attachBobaEffect(visual.cup, carrying.effect, true)
			else nil
		if visual.tool then
			visual.tool.Name = carriedToolName(carrying)
		end
	end
end

function RunwayService.minReturnSeconds(grabZ: number, safeZoneZ: number, carrySpeed: number): number
	local distance = math.max(0, (grabZ - safeZoneZ) - 20)
	if distance == 0 then
		return 0
	end
	return if carrySpeed > 0 then 0.5 * distance / (carrySpeed * 1.2) else math.huge
end

function RunwayService.revealCarriedEffect(player: Player): boolean
	if not playerState.isReady(player) then
		return false
	end
	local state = playerState.getState(player)
	local carrying = state and state.carrying
	if not state or not carrying or carrying.revealed then
		return false
	end
	local root = playerState.getLivingRoot(player)
	local safeZoneZ = playerState.getSafeZoneZ(map)
	if not root or playerState.isOnRunway(root.Position.Z, safeZoneZ) then
		return false
	end
	local origin = carriedOrigins[player]
	if origin and not origin.verifiedHome then
		-- The stored carry speed includes shoes and carry slowdown. Allow for wind once.
		local carrySpeed = math.max(origin.tripSpeed or 0, state.walkSpeed)
		local minElapsed = RunwayService.minReturnSeconds(origin.grabZ, safeZoneZ, carrySpeed)
		if clock() - origin.grabbedAt < minElapsed then
			RunwayService.dropCarriedBoba(player, "tooFast")
			return false
		end
		origin.verifiedHome = true
	end
	if origin and origin.snowEligible and not origin.frostyRolled then
		origin.frostyRolled = true
		origin.snowEligible = false
		if weather.rollFrosty() then
			RunwayService.awardCarriedEffect(player, "Frosty")
		end
	end
	local effect = carrying.effect
	if not effect then
		return false
	end
	carrying.revealed = true
	refreshCarriedEffect(player, carrying)
	playerState.syncPlayer(player)
	effectRevealed:FireClient(player, { bobaId = carrying.bobaId, mutation = carrying.mutation, effect = effect })
	return true
end

local function createCarriedVisual(model: Model, character: Model, frame: CFrame): CarriedVisual
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.6, 0.6, 0.6)
	handle.Transparency = 1
	handle.CanCollide = false
	handle.CanTouch = false
	handle.CanQuery = false
	handle.Massless = true
	handle.Anchored = false
	handle.CFrame = frame
	scaleCarriedBoba(model)
	model:PivotTo(handle.CFrame)
	for _, instance in model:GetDescendants() do
		if instance:IsA("BasePart") then
			instance.Massless = true
			instance.CanCollide = false
			instance.CanTouch = false
			instance.CanQuery = false
			instance.Anchored = false
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = handle
			weld.Part1 = instance
			weld.Parent = instance
		elseif instance:IsA("ProximityPrompt") or isCarryLabel(instance) then
			instance:Destroy()
		end
	end
	return { character = character, handle = handle, cup = model }
end

local function loadHoldPose(character: Model): AnimationTrack?
	local animate = character:FindFirstChild("Animate")
	local toolnone = animate and animate:FindFirstChild("toolnone")
	local animation = toolnone and toolnone:FindFirstChild("ToolNoneAnim")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or not animation or not animation:IsA("Animation") then
		return nil
	end
	local existingAnimator = humanoid:FindFirstChildOfClass("Animator")
	local animator: Animator = existingAnimator or Instance.new("Animator")
	if not existingAnimator then
		animator.Parent = humanoid
	end
	local pose = animator:LoadAnimation(animation)
	pose.Priority = Enum.AnimationPriority.Action
	pose.Looped = true
	return pose
end

local function holdInHand(visual: CarriedVisual, root: BasePart)
	local character = visual.character
	local container = Instance.new("Model")
	container.Name = "HeldBoba"
	visual.cup.Name = "Cup"
	clearBobaAttributes(visual.cup)
	for _, instance in visual.cup:GetDescendants() do
		clearBobaAttributes(instance)
	end
	visual.handle.Parent = container
	visual.cup.Parent = container
	container.PrimaryPart = visual.handle
	local weld = Instance.new("WeldConstraint")
	weld.Part1 = visual.handle
	weld.Parent = container
	local held: InHand = { container = container, weld = weld, connections = {} }
	visual.inHand = held

	local function updateHand()
		local hasTool = character:FindFirstChildOfClass("Tool") ~= nil
		local hand = character:FindFirstChild(if hasTool then "LeftHand" else "RightHand")
		if not hand or not hand:IsA("BasePart") then
			hand = character:FindFirstChild(if hasTool then "Left Arm" else "Right Arm")
		end
		local mount = if hand and hand:IsA("BasePart") then hand else root
		if weld.Part0 ~= mount then
			local grip = mount:FindFirstChild(if hasTool then "LeftGripAttachment" else "RightGripAttachment")
			local offset = if grip and grip:IsA("Attachment")
				then grip.CFrame
				elseif mount.Name == "Left Arm" or mount.Name == "Right Arm" then CFrame.new(
					0,
					-mount.Size.Y / 2,
					0
				)
				else CFrame.identity
			weld.Enabled = false
			container:PivotTo(mount.CFrame * offset)
			weld.Part0 = mount
			weld.Enabled = true
		end
		if hasTool then
			if held.pose then
				held.pose:Stop()
			end
		else
			pcall(function()
				local pose = held.pose or loadHoldPose(character)
				held.pose = pose
				if pose and not pose.IsPlaying then
					pose:Play()
				end
			end)
		end
	end

	local function onToolChanged(child: Instance)
		if child:IsA("Tool") and visual.inHand == held then
			updateHand()
		end
	end
	held.connections = { character.ChildAdded:Connect(onToolChanged), character.ChildRemoved:Connect(onToolChanged) }
	updateHand()
	container.Parent = character
end

local function stopHolding(visual: CarriedVisual, held: InHand)
	visual.inHand = nil
	for _, connection in held.connections do
		connection:Disconnect()
	end
	if held.pose then
		held.pose:Stop()
		held.pose:Destroy()
	end
end

local function equipCarriedTool(player: Player, visual: CarriedVisual, carrying: Carrying)
	local tool = carriedToolTemplate:Clone()
	tool.Name = carriedToolName(carrying)
	tool:SetAttribute("BobaId", carrying.bobaId)
	tool:SetAttribute("Mutation", carrying.mutation)
	local held = visual.inHand
	if held then
		stopHolding(visual, held)
		held.weld:Destroy()
	end
	visual.handle.Parent = tool
	visual.cup.Parent = tool
	if held then
		held.container:Destroy()
		visual.cup.Name = assert(catalog.getBoba(carrying.bobaId)).assetName
		visual.cup:SetAttribute("BobaId", carrying.bobaId)
		visual.cup:SetAttribute("Mutation", carrying.mutation)
	end
	visual.tool = tool
	local character = visual.character
	local backpack = player:FindFirstChildOfClass("Backpack")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	tool.Parent = backpack or character
	if backpack and humanoid then
		pcall(function()
			humanoid:EquipTool(tool)
		end)
	end
	if tool.Parent ~= character then
		tool.Parent = character
	end
end

local function clearCarryInstances(container: Instance?)
	if container then
		for _, child in container:GetChildren() do
			if
				(child:IsA("Tool") and child:GetAttribute("CarriedBobaTool") == true)
				or (child:IsA("Model") and child.Name == "HeldBoba")
			then
				child:Destroy()
			end
		end
	end
end

function RunwayService.clearCarriedVisual(player: Player)
	carriedOrigins[player] = nil
	local visual = carriedVisuals[player]
	carriedVisuals[player] = nil
	if visual then
		local held = visual.inHand
		if held then
			stopHolding(visual, held)
			held.container:Destroy()
		elseif visual.tool then
			visual.tool:Destroy()
		else
			visual.cup:Destroy()
			visual.handle:Destroy()
		end
		if visual.character ~= player.Character then
			clearCarryInstances(visual.character)
		end
	end
	clearCarryInstances(player.Character)
	clearCarryInstances(player:FindFirstChildOfClass("Backpack"))
end

local function findPickup(payload: string | Instance): Pickup?
	if typeof(payload) == "string" then
		return pickups[payload]
	end
	local model = payload
	while model.Parent and model.Parent ~= activeBobas do
		model = model.Parent
	end
	if model.Parent == activeBobas then
		local id = model:GetAttribute("PickupId")
		local pickup = if typeof(id) == "string" then pickups[id] else nil
		if pickup and pickup.model == model then
			return pickup
		end
	end
	return nil
end

function RunwayService.setEffectOnPickup(pickupIdOrModel: string | Instance, effectId: string?): boolean
	if effectId ~= nil and not catalog.getEffect(effectId) then
		return false
	end
	local pickup = findPickup(pickupIdOrModel)
	if not pickup or pickup.claimed or pickup.model.Parent ~= activeBobas then
		return false
	end
	pickup.carrying.effect = effectId
	return true
end

function RunwayService.setEffectOnCarried(player: Player, effectId: string?): boolean
	if effectId ~= nil and not catalog.getEffect(effectId) then
		return false
	end
	local state = playerState.getState(player)
	local carrying = state and state.carrying
	if not state or not carrying then
		return false
	end
	carrying.effect = effectId
	if carrying.revealed then
		refreshCarriedEffect(player, carrying)
	end
	if not RunwayService.revealCarriedEffect(player) and state.carrying then
		playerState.syncPlayer(player)
	end
	return true
end

local function awardEffect(carrying: Carrying, effectId: string): boolean
	local earned = catalog.getEffect(effectId)
	local current = catalog.getEffect(carrying.effect)
	if not earned or (current and earned.incomeMultiplier <= current.incomeMultiplier) then
		return false
	end
	carrying.effect = earned.id
	return true
end

function RunwayService.awardPickupEffect(pickupIdOrModel: string | Instance, effectId: string): boolean
	local pickup = findPickup(pickupIdOrModel)
	return pickup ~= nil and isLivePickup(pickup) and awardEffect(pickup.carrying, effectId)
end

function RunwayService.awardCarriedEffect(player: Player, effectId: string): boolean
	local state = playerState.getState(player)
	local carrying = state and state.carrying
	-- A reveal is final for this carry. Earned effects stay private until then.
	return carrying ~= nil and not carrying.revealed and awardEffect(carrying, effectId)
end

function RunwayService.recordChaseTime(player: Player, seconds: number)
	if not playerState.isReady(player) then
		return
	end
	local origin = carriedOrigins[player]
	local state = playerState.getState(player)
	local carrying = state and state.carrying
	local threshold = EventService.Tuning.spicyChaseSeconds
	if not origin or not carrying or carrying.revealed or origin.spicyRolled then
		return
	end
	origin.chaseSeconds += seconds
	-- Allow for floating-point error from summing AI steps.
	if origin.chaseSeconds >= threshold - 1e-9 then
		origin.spicyRolled = true
		if weather.rollSpicy() then
			RunwayService.awardCarriedEffect(player, "Spicy")
		end
	end
end

local function zapPickup()
	local live: { Pickup } = {}
	for _, pickup in pickups do
		if isLivePickup(pickup) then
			table.insert(live, pickup)
		end
	end
	if #live == 0 then
		return
	end
	table.sort(live, function(a, b)
		return a.serial < b.serial
	end)
	local selected = live[weather.pickIndex(#live)]
	if RunwayService.awardPickupEffect(selected.carrying.pickupId, "Stormy") then
		for _, player in players:GetPlayers() do
			playerState.sendToast(player, "A storm zapped a Boba somewhere on the runway!")
		end
	end
end

function RunwayService.grab(player: Player, payload: string | Instance)
	local pickup = findPickup(payload)
	local hold = pickup and pickup.holds[player]
	if pickup and hold then
		clearHold(player, pickup)
	end
	local state = playerState.getState(player)
	local character = player.Character
	local root = playerState.getLivingRoot(player)
	if not state or not playerState.isReady(player) or not character or not root then
		return
	end
	local now = clock()
	pruneFloorDrops(now)
	-- Meteor Shower may replace this pickup when the event window opens.
	weather.update()
	if
		not pickup
		or pickups[pickup.carrying.pickupId] ~= pickup
		or not canReachPickup(player, pickup, root, state.carrying ~= nil)
	then
		return
	end

	local carrying = pickup.carrying
	if isPickupZoneLocked(state.unlockedZone, pickup) then
		playerState.sendToast(player, "Unlock that Boba's zone first!", "warning")
		return
	end
	if
		pickup.holdTime > 0
		and (
			not hold
			or hold.character ~= character
			or holdExpired(pickup, hold, now)
			or now - hold.startedAt < pickup.holdTime - HOLD_SLACK
		)
	then
		return
	end

	pickup.claimed = true
	local model = RunwayService.cloneBoba(carrying.bobaId, carrying.mutation)
	if not model then
		pickup.claimed = false
		return
	end
	local grabZ = root.Position.Z
	local atHome = not playerState.isOnRunway(grabZ, playerState.getSafeZoneZ(map))
	local tripClock = pickup.tripClock
	local origin: CarryOrigin = {
		zone = pickup.zone,
		pad = pickup.pad,
		cframe = pickup.model:GetPivot(),
		snowEligible = weather.getState() == "SnowDay",
		chaseSeconds = 0,
		grabZ = if tripClock then tripClock.grabZ else grabZ,
		grabbedAt = if tripClock then tripClock.grabbedAt else now,
		verifiedHome = atHome and not tripClock,
		frostyRolled = pickup.frostyRolled,
		spicyRolled = pickup.spicyRolled,
	}
	carriedOrigins[player] = origin
	removePickup(pickup)
	clearPlayerHolds(player)
	local visual = createCarriedVisual(model, character, root.CFrame)
	carriedVisuals[player] = visual
	state.carrying = carrying
	playerState.recalcStats(state)
	if tripClock then
		origin.tripSpeed = math.max(tripClock.carrySpeed, state.walkSpeed)
	end
	playerState.applyWalkSpeed(player)
	local revealed = false
	if not atHome then
		holdInHand(visual, root)
	else
		revealed = RunwayService.revealCarriedEffect(player)
		if state.carrying ~= carrying then
			return
		end
		equipCarriedTool(player, visual, carrying)
	end
	if not revealed then
		playerState.syncPlayer(player)
	end
	playerState.sendToast(player, "Place your Boba on an empty pedestal at your cafe.", "success")
end

local function dropSpot(position: Vector3, requireFloor: boolean?): (Zone?, CFrame?)
	local safeZoneZ = playerState.getSafeZoneZ(map)
	local bestZone: Zone?
	local bestPoint: Vector3?
	local bestDistance = math.huge
	for _, zone in zones do
		local floor, size = zone.floor, zone.size
		local point: Vector3?
		if floor and size then
			local offset = floor:PointToObjectSpace(position)
			if requireFloor and (math.abs(offset.X) > size.X / 2 or math.abs(offset.Z) > size.Z / 2) then
				continue
			end
			point = floor:PointToWorldSpace(
				Vector3.new(
					math.clamp(offset.X, -size.X / 2, size.X / 2),
					size.Y / 2,
					math.clamp(offset.Z, -size.Z / 2, size.Z / 2)
				)
			)
		elseif not requireFloor and zone.pads[1] then
			local pad = zone.pads[1]
			point = (pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)).Position
		end
		if point then
			if requireFloor then
				if not playerState.isOnRunway(point.Z, safeZoneZ) then
					continue
				end
			else
				point = Vector3.new(point.X, point.Y, math.max(point.Z, safeZoneZ + 1))
			end
			local distance = (Vector3.new(position.X, point.Y, position.Z) - point).Magnitude
			if distance < bestDistance then
				bestDistance = distance
				bestZone = zone
				bestPoint = point
			end
		end
	end
	return bestZone, if bestPoint then CFrame.new(bestPoint) else nil
end

function RunwayService.getTrapFloor(position: Vector3): CFrame?
	local _, frame = dropSpot(position, true)
	return frame
end

local DROP_MESSAGES = {
	manual = "You dropped your Boba.",
	bonk = "A straw bat knocked your Boba loose!",
	barista = "An Angry Bobarista knocked your Boba loose!",
	death = "You dropped your Boba when you fell.",
	tooFast = "That was too fast! Your Boba went back.",
}

local function returnTarget(zone: Zone, originPad: BasePart?): (BasePart?, Pickup?)
	if originPad and table.find(zone.pads, originPad) and isUsablePad(zone, originPad) then
		return originPad, pickupOnPad(originPad)
	end
	local firstOccupiedPad: BasePart?
	local firstOccupant: Pickup?
	for _, pad in zone.pads do
		if isUsablePad(zone, pad) then
			local occupant = pickupOnPad(pad)
			if not occupant then
				return pad, nil
			end
			if not firstOccupiedPad then
				firstOccupiedPad, firstOccupant = pad, occupant
			end
		end
	end
	return firstOccupiedPad, firstOccupant
end

function RunwayService.dropCarriedBoba(
	player: Player,
	reason: string,
	dropCFrame: CFrame?,
	victimLockout: number?
): boolean
	local state = playerState.getState(player)
	local carrying = state and state.carrying
	if not state or not carrying then
		return false
	end
	local character = player.Character
	local root = character and playerState.getCharacterRoot(character)
	local visual = carriedVisuals[player]
	local position = if dropCFrame
		then dropCFrame.Position
		elseif root then root.Position
		elseif visual then visual.handle.Position
		else Vector3.new(0, 0, playerState.getSafeZoneZ(map))
	local origin = carriedOrigins[player]
	if (reason == "barista" or reason == "leave" or reason == "tooFast") and origin then
		local zone = origin.zone
		local pad, occupant = returnTarget(zone, origin.pad)
		local replacement = occupant
		if pad and not replacement then
			local count, oldest = zonePopulation(zone)
			local cap = math.min(#zone.pads, MAX_ZONE_PICKUPS)
			if count >= cap then
				replacement = oldest
			end
		end
		local frame = if pad then padTop(pad) else origin.cframe
		spawnPickup(zone, carrying.bobaId, carrying.mutation, frame, pad, replacement, carrying.effect, origin)
	else
		local zone, frame = dropSpot(position)
		if zone and frame then
			local tripClock: TripClock?
			if origin and not origin.verifiedHome then
				tripClock = {
					grabZ = origin.grabZ,
					grabbedAt = origin.grabbedAt,
					carrySpeed = math.max(origin.tripSpeed or 0, state.walkSpeed),
				}
			end
			spawnPickup(zone, carrying.bobaId, carrying.mutation, frame, nil, nil, carrying.effect, origin, tripClock)
		end
	end

	RunwayService.clearCarriedVisual(player)
	state.carrying = nil
	if reason == "bonk" or reason == "barista" then
		RunwayService.playBurst("BonkBurst", dropCFrame or CFrame.new(position))
	end
	if victimLockout then
		lockedUntil[player] = os.clock() + victimLockout
	end
	playerState.recalcStats(state)
	if reason ~= "leave" then
		playerState.applyWalkSpeed(player)
		playerState.syncPlayer(player)
		local message = DROP_MESSAGES[reason]
		if message then
			playerState.sendToast(player, message, if reason == "manual" then nil else "warning")
		end
	end
	return true
end

function RunwayService.setBaristaSwing(handler: BaristaSwing)
	swingAtBarista = handler
end

function RunwayService.setBaristaWakingCue(handler: (string, boolean) -> ())
	setWakingCue = handler
end

local function swingBat(player: Player, tool: Tool)
	local root = playerState.getLivingRoot(player)
	if not root or not playerState.isReady(player) or tool.Parent ~= player.Character or bats[player] ~= tool then
		return
	end
	local now = os.clock()
	local previousBonk = lastBonkAt[player]
	local safeZoneZ = playerState.getSafeZoneZ(map)
	if
		(previousBonk and now - previousBonk < BONK_COOLDOWN) or not playerState.isOnRunway(root.Position.Z, safeZoneZ)
	then
		return
	end
	lastBonkAt[player] = now

	local target: Player?
	local targetRoot: BasePart?
	local distance = math.huge
	for _, other in players:GetPlayers() do
		if other == player then
			continue
		end
		local otherRoot = playerState.getLivingRoot(other)
		if not otherRoot then
			continue
		end
		local state = playerState.getState(other)
		local separation = (otherRoot.Position - root.Position).Magnitude
		if
			separation < distance
			and RunwayService.canBonk({
				now = now,
				lastBonkAt = previousBonk,
				cooldown = BONK_COOLDOWN,
				attackerZ = root.Position.Z,
				targetZ = otherRoot.Position.Z,
				safeZoneZ = safeZoneZ,
				distance = separation,
				maxDistance = BONK_DISTANCE,
				targetCarrying = state ~= nil and state.carrying ~= nil,
			})
		then
			target, targetRoot, distance = other, otherRoot, separation
		end
	end
	local attacker = playerState.getState(player)
	if (not target or (attacker and attacker.carrying)) and swingAtBarista then
		local result = swingAtBarista(root.Position, BONK_DISTANCE, now)
		if result == "alreadyStunned" and not target then
			playerState.sendToast(player, "That Bobarista can only take one bat hit per chase.", "warning")
		end
		if result == "stunned" or (result ~= nil and not target) then
			return
		end
	end
	if target and targetRoot and RunwayService.dropCarriedBoba(target, "bonk", targetRoot.CFrame, BONK_LOCKOUT) then
		playerState.sendToast(player, "You knocked a Boba loose!", "success")
		playerState.syncPlayer(player)
	end
end

local function clearBat(player: Player)
	local bat = bats[player]
	if bat then
		bats[player] = nil
		bat:Destroy()
	end
end

local function giveBat(player: Player, character: Model)
	local backpack = player:FindFirstChildOfClass("Backpack") or player:WaitForChild("Backpack", 5)
	if not backpack or player.Character ~= character or not playerState.getState(player) then
		return
	end
	local candidate = character:FindFirstChild("BobaStrawBat")
	if not candidate or not candidate:IsA("Tool") then
		candidate = backpack:FindFirstChild("BobaStrawBat")
	end
	local existing = if candidate and candidate:IsA("Tool") then candidate else nil
	local tool: Tool
	if existing then
		tool = existing
	else
		local tools = assets:FindFirstChild("Tools")
		local template = tools and tools:FindFirstChild("BobaStrawBat")
		if not template or not template:IsA("Tool") then
			return
		end
		tool = template:Clone()
	end
	if tool == bats[player] then
		return
	end
	clearBat(player)
	local handle = tool:FindFirstChild("Handle")
	if not handle or not handle:IsA("BasePart") then
		tool.RequiresHandle = false
	end
	for _, instance in tool:GetDescendants() do
		if instance:IsA("BasePart") then
			instance.Anchored = false
			instance.CanCollide = false
			instance.Massless = true
		end
	end
	tool.CanBeDropped = false
	tool.Activated:Connect(function()
		swingBat(player, tool)
	end)
	bats[player] = tool
	if not existing then
		tool.Parent = backpack
	end
end

local function dropFromCharacter(player: Player, character: Model)
	local visual = carriedVisuals[player]
	if visual and visual.character == character then
		local root = playerState.getCharacterRoot(character)
		if not RunwayService.dropCarriedBoba(player, "death", if root then root.CFrame else nil) then
			RunwayService.clearCarriedVisual(player)
		end
	end
end

function RunwayService.onCharacterAdded(player: Player, character: Model)
	if player.Character == character then
		clearPlayerHolds(player)
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 5)
	if player.Character ~= character or not playerState.getState(player) then
		return
	end
	if humanoid and humanoid:IsA("Humanoid") then
		humanoid.Died:Connect(function()
			if player.Character == character then
				clearPlayerHolds(player)
			end
			dropFromCharacter(player, character)
		end)
	end
	giveBat(player, character)
end

function RunwayService.onCharacterRemoving(player: Player, character: Model)
	dropFromCharacter(player, character)
	if player.Character == character then
		clearPlayerHolds(player)
		clearBat(player)
	end
end

function RunwayService.removePlayer(player: Player)
	clearPlayerHolds(player)
	if not RunwayService.dropCarriedBoba(player, "leave") then
		RunwayService.clearCarriedVisual(player)
	end
	clearBat(player)
	lockedUntil[player] = nil
	lastBonkAt[player] = nil
end

function RunwayService.init(
	bobaCatalog: Catalog,
	stateService: StateService,
	worldMap: Instance,
	assetRoot: Instance,
	pickupFolder: Folder,
	revealRemote: RemoteEvent,
	eventOptions: EventOptions?
)
	catalog = bobaCatalog
	playerState = stateService
	map = worldMap
	assets = assetRoot
	activeBobas = pickupFolder
	effectRevealed = revealRemote
	-- Reveals can run from the safe-zone poll. Clone welds from this template.
	effectWeld = Instance.new("WeldConstraint")
	carriedToolTemplate = Instance.new("Tool")
	carriedToolTemplate.CanBeDropped = false
	carriedToolTemplate.RequiresHandle = true
	carriedToolTemplate:SetAttribute("CarriedBobaTool", true)
	rushHourSign = nil
	table.clear(rushHourTitles)
	players = game:GetService("Players")

	local runway = map:FindFirstChild("Runway")
	for _, entry in catalog.Zones do
		local zone = runway and runway:FindFirstChild(entry.id)
		if not zone then
			continue
		end
		if (map:IsA("Folder") or map:IsA("Model")) and runway and runway:IsA("Folder") and zone:IsA("Folder") then
			writeRecommendedSpeedSign(zone, entry.recommendedSpeed)
		end
		local pads: { BasePart } = {}
		local spawnPads = zone:FindFirstChild("SpawnPads")
		if spawnPads then
			for _, child in spawnPads:GetChildren() do
				if child:IsA("BasePart") then
					table.insert(pads, child)
				end
			end
		end
		local floor, size = RunwayService.getFloorBounds(zone:FindFirstChild("Floor"))
		table.insert(zones, { id = entry.id, pads = pads, spawnPads = spawnPads, floor = floor, size = size })
	end

	clock = if eventOptions and eventOptions.clock then eventOptions.clock else os.clock
	local cycleStartedAt = clock()
	weather = EventService.new(function()
		return cycleAt(clock() - cycleStartedAt)
	end, playerState.syncAll, eventOptions and eventOptions.rng)
	weather.registerHooks("SodaShower", {
		onStart = function()
			for id, pickup in pickups do
				if isLivePickup(pickup) and not pickup.carrying.effect and weather.rollFizzy() then
					RunwayService.awardPickupEffect(id, "Fizzy")
				end
			end
		end,
	})
	weather.registerHooks("WindyDay", {
		onStart = playerState.applyAllWalkSpeeds,
		onEnd = playerState.applyAllWalkSpeeds,
	})
	weather.registerHooks("MeteorShower", {
		onStart = function()
			for _, zone in zones do
				for _, pad in zone.pads do
					local pickup = pickupOnPad(pad)
					if
						pickup
						and isUsablePad(zone, pad)
						and isLivePickup(pickup)
						and pickup.carrying.mutation == "Normal"
					then
						spawnFreshPickup(zone, pad, false, pickup)
					end
				end
			end
		end,
	})
	playerState.setEventProvider(weather.getState)
	playerState.setRushHourProvider(function()
		return RunwayService.rushHourAt(clock() - cycleStartedAt)
	end)
	updateRushHourSign(0)
	fillZones(false)
	task.spawn(function()
		while true do
			task.wait(REVEAL_INTERVAL)
			pruneHolds(clock())
			weather.update()
			updateRushHourSign(clock() - cycleStartedAt)
			for player, visual in carriedVisuals do
				if not playerState.isReady(player) then
					continue
				end
				RunwayService.revealCarriedEffect(player)
				if visual.inHand and visual.character == player.Character then
					local state = playerState.getState(player)
					local carrying = state and state.carrying
					local root = playerState.getLivingRoot(player)
					if
						carrying
						and root
						and not playerState.isOnRunway(root.Position.Z, playerState.getSafeZoneZ(map))
					then
						equipCarriedTool(player, visual, carrying)
					end
				end
			end
		end
	end)
	task.spawn(function()
		local lastSpawn = cycleStartedAt
		local rushCycle: number?
		while true do
			task.wait(1)
			local now = clock()
			pruneFloorDrops(now)
			local elapsed = now - cycleStartedAt
			local cycle, _, isRushHour = cycleAt(elapsed)
			local currentRushCycle = if isRushHour then cycle else nil
			local phaseChanged = currentRushCycle ~= rushCycle
			local rushStarted = phaseChanged and isRushHour
			local storm = rushStarted and weather.rollStorm()
			weather.update()
			if phaseChanged then
				rushCycle = currentRushCycle
				for _, player in players:GetPlayers() do
					playerState.sendToast(
						player,
						if isRushHour then "Rush Hour has started!" else "Rush Hour has ended."
					)
				end
				playerState.syncAll()
			end
			if rushStarted or now - lastSpawn >= SPAWN_INTERVAL then
				lastSpawn = now
				fillZones(isRushHour)
			end
			if storm then
				zapPickup()
			end
		end
	end)
end

return RunwayService
