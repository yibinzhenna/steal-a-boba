--!strict

local TUNING = table.freeze({
	firstZone = 4,
	lastZone = 5,
	firstDelay = 0.6,
	attackGap = 1,
	warningSeconds = 1.2,
	leadSeconds = 0.08,
	lingerSeconds = 0.3,
	minFleeSpeed = 6,
	maxDistance = 50,
	safeBuffer = 40,
	hitRadius = 3,
	dodgeClearance = 6,
	edgeInset = 2,
	markerSize = 8,
	markerY = 1.2,
	obstacleSize = 3,
	obstacleY = 1,
	arcHeight = 7,
	slowMultiplier = 0.7,
	slowSeconds = 0.8,
})

type Kind = "dash" | "throw"
export type AttackSlot = { kind: Kind?, readyAt: number, carrier: AttackSlot? }
export type CarrierAttacks = { slot: AttackSlot, thrownPickupId: string? }
type Bounds = { minX: number, maxX: number, minZ: number, maxZ: number }
export type CoinWall = { minZ: number, maxZ: number }
type Prop = PVInstance
type Pending = {
	slot: AttackSlot,
	origin: Vector3,
	landing: Vector3,
	impactAt: number,
	expiresAt: number,
	previous: Vector3,
	previousAt: number,
}
export type Throw = { marker: Prop, obstacle: Prop, parent: Instance, pending: Pending? }

local BaristaThrow = { tuning = TUNING }

function BaristaThrow.newAttackSlot(): AttackSlot
	return { readyAt = 0 }
end

local function available(slot: AttackSlot, kind: Kind, now: number): boolean
	return slot.readyAt ~= math.huge and (slot.kind == kind or now >= slot.readyAt)
end

function BaristaThrow.canAttack(slot: AttackSlot, carrier: AttackSlot, kind: Kind, now: number): boolean
	return available(slot, kind, now) and available(carrier, kind, now)
end

function BaristaThrow.beginAttack(slot: AttackSlot, carrier: AttackSlot, kind: Kind)
	slot.kind, slot.readyAt, slot.carrier = kind, math.huge, carrier
	carrier.kind, carrier.readyAt = kind, math.huge
end

function BaristaThrow.endAttack(slot: AttackSlot, now: number)
	local carrier = slot.carrier
	if carrier then
		slot.readyAt = now + TUNING.attackGap
		carrier.readyAt = slot.readyAt
		slot.carrier = nil
	end
end

local function preparePart(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
end

local function makeProp(props: Instance?, name: string, isMarker: boolean): Prop
	local template = props and props:FindFirstChild(name)
	if
		template
		and template.Archivable
		and (template:IsA("BasePart") or (template:IsA("Model") and template:FindFirstChildWhichIsA("BasePart", true)))
	then
		local prop = (template :: PVInstance):Clone()
		if prop:IsA("BasePart") then
			preparePart(prop)
		end
		for _, descendant in prop:GetDescendants() do
			if descendant:IsA("BasePart") then
				preparePart(descendant)
			end
		end
		return prop
	end
	local part = Instance.new("Part")
	part.Name = name
	part:SetAttribute("Fallback", true)
	part.Material = Enum.Material.Neon
	if isMarker then
		part.Shape = Enum.PartType.Cylinder
		part.Size = Vector3.new(0.12, TUNING.markerSize, TUNING.markerSize)
		part.PivotOffset = CFrame.Angles(0, 0, -math.pi / 2)
		part.Color = Color3.fromRGB(255, 174, 45)
		part.Transparency = 0.35
	else
		part.Shape = Enum.PartType.Ball
		part.Size = Vector3.one * TUNING.obstacleSize
		part.Color = Color3.fromRGB(230, 83, 49)
	end
	preparePart(part)
	return part
end

function BaristaThrow.new(zoneIndex: number, props: Instance?, parent: Instance): Throw?
	if zoneIndex < TUNING.firstZone or zoneIndex > TUNING.lastZone then
		return nil
	end
	return {
		marker = makeProp(props, "WarningMarker", true),
		obstacle = makeProp(props, "ThrownObstacle", false),
		parent = parent,
	}
end

local function pivot(prop: Prop, position: Vector3)
	local frame = CFrame.new(position)
	if prop:IsA("Model") then
		prop:PivotTo(frame)
	elseif prop:IsA("BasePart") then
		prop.CFrame = frame * prop.PivotOffset:Inverse()
	end
end

local function clearOfCoinWall(z: number, margin: number, walls: { CoinWall }): boolean
	for _, wall in walls do
		if z >= wall.minZ - margin and z <= wall.maxZ + margin then
			return false
		end
	end
	return true
end

local function fits(bounds: Bounds, position: Vector3, inset: number, safeZoneZ: number): boolean
	return position.X >= bounds.minX + inset
		and position.X <= bounds.maxX - inset
		and position.Z > math.max(bounds.minZ, safeZoneZ + TUNING.safeBuffer) + inset
		and position.Z <= bounds.maxZ - inset
end

function BaristaThrow.tryStart(
	throw: Throw,
	slot: AttackSlot,
	carrier: CarrierAttacks,
	pickupId: string,
	now: number,
	activeFrom: number,
	origin: Vector3,
	target: Vector3,
	velocity: Vector3,
	carrySpeed: number,
	bounds: Bounds,
	safeZoneZ: number,
	walls: { CoinWall }
): boolean
	if
		throw.pending
		or carrier.thrownPickupId == pickupId
		or not BaristaThrow.canAttack(slot, carrier.slot, "throw", now)
		or now < activeFrom + TUNING.firstDelay
		or velocity.Z > -TUNING.minFleeSpeed
		or (target - origin).Magnitude > TUNING.maxDistance
		or origin.Z <= safeZoneZ + TUNING.safeBuffer
		or not fits(bounds, target, 0, safeZoneZ)
		or not clearOfCoinWall(target.Z, TUNING.dodgeClearance, walls)
	then
		return false
	end

	local direction = Vector3.new(velocity.X, 0, velocity.Z).Unit
	local lead = carrySpeed * (TUNING.warningSeconds + TUNING.leadSeconds)
	local landing = Vector3.new(target.X, TUNING.obstacleY, target.Z) + direction * lead
	local markerRadius = TUNING.markerSize / 2
	if not fits(bounds, landing, markerRadius, safeZoneZ) or not clearOfCoinWall(landing.Z, markerRadius, walls) then
		return false
	end
	local dodge = Vector3.new(-direction.Z, 0, direction.X) * TUNING.dodgeClearance
	local function hasRoom(side: Vector3): boolean
		local endpoint = landing + side
		return fits(bounds, target + side, TUNING.edgeInset, safeZoneZ)
			and fits(bounds, endpoint, TUNING.edgeInset, safeZoneZ)
			and clearOfCoinWall(endpoint.Z, TUNING.edgeInset, walls)
	end
	if not hasRoom(dodge) and not hasRoom(-dodge) then
		return false
	end

	BaristaThrow.beginAttack(slot, carrier.slot, "throw")
	carrier.thrownPickupId = pickupId
	local impactAt = now + TUNING.warningSeconds
	throw.pending = {
		slot = slot,
		origin = origin,
		landing = landing,
		impactAt = impactAt,
		expiresAt = impactAt + TUNING.lingerSeconds,
		previous = target,
		previousAt = now,
	}
	pivot(throw.marker, Vector3.new(landing.X, TUNING.markerY, landing.Z))
	pivot(throw.obstacle, origin)
	throw.marker.Parent = throw.parent
	throw.obstacle.Parent = throw.parent
	return true
end

function BaristaThrow.cancel(throw: Throw, now: number)
	local pending = throw.pending
	if pending then
		throw.marker.Parent = nil
		throw.obstacle.Parent = nil
		BaristaThrow.endAttack(pending.slot, now)
		throw.pending = nil
	end
end

-- Sweep the target across only the part of the frame when the obstacle was on the ground.
local function sweptHit(pending: Pending, now: number, target: Vector3): boolean
	local elapsed = now - pending.previousAt
	local from, to = target, target
	if elapsed > 0 then
		from = pending.previous:Lerp(target, math.max(0, (pending.impactAt - pending.previousAt) / elapsed))
		to = pending.previous:Lerp(target, math.min(1, (pending.expiresAt - pending.previousAt) / elapsed))
	end
	local offset = Vector3.new(from.X - pending.landing.X, 0, from.Z - pending.landing.Z)
	local segment = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	local lengthSquared = segment:Dot(segment)
	local fraction = if lengthSquared > 0 then math.clamp(-offset:Dot(segment) / lengthSquared, 0, 1) else 0
	return (offset + segment * fraction).Magnitude <= TUNING.hitRadius
end

function BaristaThrow.advance(throw: Throw, now: number, target: Vector3?, safeZoneZ: number): boolean
	local pending = throw.pending
	if not pending then
		return false
	end
	if not target or target.Z <= safeZoneZ + TUNING.safeBuffer then
		BaristaThrow.cancel(throw, now)
		return false
	end
	if now < pending.impactAt then
		local flight = math.clamp(1 - (pending.impactAt - now) / TUNING.warningSeconds, 0, 1)
		local arc = Vector3.yAxis * (4 * TUNING.arcHeight * flight * (1 - flight))
		pivot(throw.obstacle, pending.origin:Lerp(pending.landing, flight) + arc)
	else
		if throw.marker.Parent then
			throw.marker.Parent = nil
			pivot(throw.obstacle, pending.landing)
		end
		local hit = sweptHit(pending, now, target)
		if hit or now >= pending.expiresAt then
			BaristaThrow.cancel(throw, now)
			return hit
		end
	end
	pending.previous, pending.previousAt = target, now
	return false
end

return BaristaThrow
