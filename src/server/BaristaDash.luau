--!strict

local DASH = table.freeze({
	firstZone = 3,
	lastZone = 5,
	firstDelay = 3,
	cooldown = 6,
	minDistance = 8,
	maxDistance = 28,
	safeBuffer = 40,
	edgeInset = 3,
	windupSeconds = 0.8,
	windupSpeed = 0.2,
	burstSeconds = 0.95,
	burstSpeed = 1.92,
	dodgeLateral = 5,
	recoverySeconds = 0.14,
	stumbleSeconds = 0.65,
	stumbleSpeed = 0.4,
	maxDashesPerChase = 2,
	windupLean = 0.48,
	burstLean = 0.32,
	stumbleLean = -0.42,
})

export type Phase = "windup" | "burst" | "recovery" | "stumble"
export type Bounds = { minX: number, maxX: number, minZ: number, maxZ: number }
export type Dash = {
	phase: Phase?,
	deadline: number,
	updatedAt: number,
	direction: Vector3,
	burstStart: Vector3,
	dashesThisChase: number,
	chaseReadyAt: number,
	cooldownUntil: number,
}

local BaristaDash = { tuning = DASH }

function BaristaDash.new(zoneIndex: number): Dash?
	if zoneIndex < DASH.firstZone or zoneIndex > DASH.lastZone then
		return nil
	end
	return {
		phase = nil,
		deadline = 0,
		updatedAt = 0,
		direction = Vector3.zero,
		burstStart = Vector3.zero,
		dashesThisChase = 0,
		chaseReadyAt = math.huge,
		cooldownUntil = 0,
	}
end

function BaristaDash.cancel(dash: Dash)
	dash.phase = nil
end

function BaristaDash.watchCarry(dash: Dash, activeFrom: number?)
	BaristaDash.cancel(dash)
	dash.dashesThisChase = 0
	dash.chaseReadyAt = if activeFrom then activeFrom + DASH.firstDelay else math.huge
end

local function flatOffset(origin: Vector3, target: Vector3): Vector3
	return Vector3.new(target.X - origin.X, 0, target.Z - origin.Z)
end

local function inside(bounds: Bounds, position: Vector3, safeZoneZ: number): boolean
	return position.X >= bounds.minX + DASH.edgeInset
		and position.X <= bounds.maxX - DASH.edgeInset
		and position.Z >= math.max(bounds.minZ + DASH.edgeInset, safeZoneZ + DASH.safeBuffer)
		and position.Z <= bounds.maxZ - DASH.edgeInset
end

function BaristaDash.tryStart(
	dash: Dash,
	now: number,
	position: Vector3,
	target: Vector3,
	bounds: Bounds,
	safeZoneZ: number
): boolean
	if
		dash.phase
		or dash.dashesThisChase >= DASH.maxDashesPerChase
		or now < dash.chaseReadyAt
		or now < dash.cooldownUntil
		or not inside(bounds, position, safeZoneZ)
		or not inside(bounds, target, safeZoneZ)
		or target.Z <= safeZoneZ + DASH.safeBuffer
	then
		return false
	end
	local offset = flatOffset(position, target)
	local distance = offset.Magnitude
	if distance < DASH.minDistance or distance > DASH.maxDistance then
		return false
	end

	dash.phase = "windup"
	dash.dashesThisChase += 1
	dash.deadline = now + DASH.windupSeconds
	dash.updatedAt = now
	dash.cooldownUntil = now + DASH.cooldown
	dash.direction = offset.Unit
	return true
end

local function roomToEdge(value: number, direction: number, low: number, high: number): number
	if direction > 0 then
		return (high - value) / direction
	elseif direction < 0 then
		return (low - value) / direction
	end
	return math.huge
end

local function advanceAlong(
	position: Vector3,
	direction: Vector3,
	distance: number,
	bounds: Bounds,
	safeZoneZ: number
): (Vector3, boolean)
	local lowX, highX = bounds.minX + DASH.edgeInset, bounds.maxX - DASH.edgeInset
	local lowZ, highZ =
		math.max(bounds.minZ + DASH.edgeInset, safeZoneZ + DASH.safeBuffer), bounds.maxZ - DASH.edgeInset
	local room =
		math.min(roomToEdge(position.X, direction.X, lowX, highX), roomToEdge(position.Z, direction.Z, lowZ, highZ))
	local endpoint = position + direction * math.max(0, math.min(distance, room))
	return Vector3.new(math.clamp(endpoint.X, lowX, highX), position.Y, math.clamp(endpoint.Z, lowZ, highZ)),
		distance >= room
end

-- The returned phase describes the segment that just moved, even if its deadline
-- also changed the phase for the next frame. Each cue gets its full duration.
function BaristaDash.advance(
	dash: Dash,
	now: number,
	position: Vector3,
	target: Vector3,
	chaseSpeed: number,
	bounds: Bounds,
	safeZoneZ: number
): (Vector3, Vector3, Phase?)
	local phase: Phase? = dash.phase
	if not phase then
		return position, dash.direction, nil
	end
	if not inside(bounds, position, safeZoneZ) or target.Z <= safeZoneZ + DASH.safeBuffer then
		BaristaDash.cancel(dash)
		return position, dash.direction, nil
	end
	local seconds = math.max(0, math.min(now, dash.deadline) - dash.updatedAt)
	if phase == "windup" then
		local offset = flatOffset(position, target)
		if offset.Magnitude > 0 then
			dash.direction = offset.Unit
		end
	end
	local direction = dash.direction
	if phase == "stumble" then
		local offset = flatOffset(position, target)
		if offset.Magnitude > 0 then
			direction = offset.Unit
		end
	end
	local endpoint, reachedEdge = position, false
	if phase == "windup" or phase == "burst" then
		local rate = if phase == "windup" then DASH.windupSpeed else DASH.burstSpeed
		endpoint, reachedEdge = advanceAlong(position, direction, seconds * chaseSpeed * rate, bounds, safeZoneZ)
	elseif phase == "stumble" then
		local distance = math.min(seconds * chaseSpeed * DASH.stumbleSpeed, flatOffset(position, target).Magnitude)
		endpoint = advanceAlong(position, direction, distance, bounds, safeZoneZ)
	end

	dash.updatedAt = now
	if phase == "windup" and now >= dash.deadline then
		local offset = flatOffset(endpoint, target)
		if offset.Magnitude > 0 then
			dash.direction = offset.Unit
		end
		dash.burstStart = endpoint
		dash.phase = "burst"
		dash.deadline = now + DASH.burstSeconds
	elseif phase == "burst" and (reachedEdge or now >= dash.deadline) then
		-- The XZ determinant gives distance to the infinite line because direction is a unit vector.
		local offset = flatOffset(dash.burstStart, target)
		local lateral = math.abs(direction.X * offset.Z - direction.Z * offset.X)
		local dodged = lateral >= DASH.dodgeLateral
		dash.phase = if dodged then "stumble" else "recovery"
		dash.deadline = now + (if dodged then DASH.stumbleSeconds else DASH.recoverySeconds)
	elseif (phase == "recovery" or phase == "stumble") and now >= dash.deadline then
		BaristaDash.cancel(dash)
	end
	return endpoint, direction, phase
end

function BaristaDash.closestPoint(start: Vector3, finish: Vector3, target: Vector3): Vector3
	local segment = finish - start
	local lengthSquared = segment:Dot(segment)
	if lengthSquared == 0 then
		return start
	end
	local fraction = math.clamp((target - start):Dot(segment) / lengthSquared, 0, 1)
	return start + segment * fraction
end

return BaristaDash
