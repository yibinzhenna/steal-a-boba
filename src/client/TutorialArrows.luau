--!strict

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.UITheme)

local TutorialArrows = {}
local ARROW_COUNT = 8
local MIN_ARROW_SPACING = 4.5
local FIRST_ZONE = "Zone1_MilkTea"
local BASE_POINTS = { "CollectZone", "SpawnPoint" }

local function basePoint(base: Instance): (Instance?, Vector3?)
	for _, name in BASE_POINTS do
		local part = base:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			return part, part.Position
		end
	end
	if base:IsA("Model") then
		return base, base:GetPivot().Position
	end
	return nil, nil
end

local function isOwner(value: unknown, player: Player): boolean
	return value == player.UserId or value == tostring(player.UserId) or value == player.Name
end

local function matchesOwnerText(text: string, player: Player): boolean
	return text == player.DisplayName .. "'s Cafe"
		or text == player.Name .. "'s Cafe"
		or text == player.DisplayName .. "'s Base"
		or text == player.Name .. "'s Base"
end

local function hasOwner(base: Instance, player: Player): boolean
	if isOwner(base:GetAttribute("OwnerUserId"), player) or isOwner(base:GetAttribute("Owner"), player) then
		return true
	end
	local label = base:FindFirstChild("OwnerLabel", true)
	if label then
		local text = if label:IsA("TextLabel") then label.Text elseif label:IsA("TextButton") then label.Text else nil
		if text and matchesOwnerText(text, player) then
			return true
		end
	end
	local sign = base:FindFirstChild("OwnerSign")
	if not sign then
		return false
	end
	if isOwner(sign:GetAttribute("OwnerUserId"), player) or isOwner(sign:GetAttribute("Owner"), player) then
		return true
	end
	for _, child in sign:GetDescendants() do
		if child:IsA("TextLabel") and matchesOwnerText(child.Text, player) then
			return true
		end
	end
	return false
end

local function findOwnedBase(container: Instance, player: Player): Instance?
	for _, base in container:GetChildren() do
		if string.match(base.Name, "^Base_[1-6]$") and hasOwner(base, player) then
			return base
		end
	end
	return nil
end

local function findBaseInstance(map: Instance, player: Player, baseId: string?): Instance?
	local bases = map:FindFirstChild("Bases")
	local base: Instance?
	if baseId then
		if bases then
			base = bases:FindFirstChild(baseId)
		else
			local safeZone = map:FindFirstChild("SafeZone")
			base = (safeZone and safeZone:FindFirstChild(baseId)) or map:FindFirstChild(baseId)
		end
	elseif bases then
		base = findOwnedBase(bases, player)
	else
		local safeZone = map:FindFirstChild("SafeZone")
		base = (safeZone and findOwnedBase(safeZone, player)) or findOwnedBase(map, player)
	end
	return base
end

local function findBase(map: Instance, player: Player, baseId: string?): (Instance?, Vector3?)
	local base = findBaseInstance(map, player, baseId)
	if base then
		return basePoint(base)
	end
	return nil, nil
end

local function pedestalPoint(anchor: Instance): (Instance?, Vector3?)
	local promptPoint = anchor:FindFirstChild("PromptPoint")
	if promptPoint and promptPoint:IsA("BasePart") then
		return promptPoint, promptPoint.Position
	elseif promptPoint and promptPoint:IsA("Attachment") then
		return promptPoint, promptPoint.WorldPosition
	elseif anchor:IsA("BasePart") then
		return anchor, anchor.Position
	elseif anchor:IsA("PVInstance") then
		return anchor, anchor:GetPivot().Position
	end
	return nil, nil
end

local function nearestEmptyPedestal(
	base: Instance,
	origin: Vector3,
	occupied: { [number]: boolean },
	unlockedSlots: number
): (Instance?, Vector3?)
	local pedestals = base:FindFirstChild("Pedestals")
	local directAnchor = if not pedestals then base:FindFirstChild("SlotAnchor") else nil
	local directSlot = directAnchor and (directAnchor:GetAttribute("Slot") or 1)
	local nearest: Instance? = nil
	local destination: Vector3? = nil
	local bestDistance = math.huge
	for slot = 1, unlockedSlots do
		if occupied[slot] then
			continue
		end
		local pedestal = (pedestals or base):FindFirstChild("Pedestal_" .. slot)
		local anchor = (pedestal and pedestal:FindFirstChild("SlotAnchor"))
			or (if slot == directSlot then directAnchor else nil)
		if anchor then
			local instance, point = pedestalPoint(anchor)
			if point then
				local dx, dz = point.X - origin.X, point.Z - origin.Z
				local distance = dx * dx + dz * dz
				if distance < bestDistance then
					nearest, destination = instance, point
					bestDistance = distance
				end
			end
		end
	end
	return nearest, destination
end

local function occupancyChanged(
	previous: { [number]: boolean },
	current: { [number]: boolean },
	unlockedSlots: number
): boolean
	for slot = 1, unlockedSlots do
		if previous[slot] ~= current[slot] then
			return true
		end
	end
	return false
end

local function screenHeading(camera: Camera, origin: Vector3, direction: Vector3): number?
	local start = camera:WorldToViewportPoint(origin)
	local finish = camera:WorldToViewportPoint(origin + direction)
	local dx, dy = finish.X - start.X, finish.Y - start.Y
	if start.Z <= 0 or finish.Z <= 0 or dx * dx + dy * dy < 1 then
		return nil
	end
	return math.deg(math.atan2(dy, dx))
end

local function zonePoint(map: Instance): (Instance?, Vector3?)
	local runway = map:FindFirstChild("Runway")
	local zone = runway and runway:FindFirstChild(FIRST_ZONE)
	if not zone then
		return nil, nil
	end
	local pads = zone:FindFirstChild("SpawnPads")
	if pads then
		local sum = Vector3.zero
		local count = 0
		for _, pad in pads:GetDescendants() do
			if pad:IsA("BasePart") then
				sum += pad.Position
				count += 1
			end
		end
		if count > 0 then
			return pads, sum / count
		end
	end
	local floor = zone:FindFirstChild("Floor")
	if floor and floor:IsA("PVInstance") then
		return floor, floor:GetPivot().Position
	elseif zone:IsA("Model") then
		return zone, zone:GetPivot().Position
	end
	return nil, nil
end

local function nearestPickup(activeBobas: Instance, origin: Vector3): (Instance?, Vector3?)
	local nearest: Instance? = nil
	local destination: Vector3? = nil
	local bestDistance = math.huge
	local bestInFirstZone = false
	for _, boba in activeBobas:GetChildren() do
		local point = if boba:IsA("Model")
			then boba:GetPivot().Position
			elseif boba:IsA("BasePart") then boba.Position
			else nil
		if point then
			local inFirstZone = boba:GetAttribute("ZoneId") == FIRST_ZONE
			local distance = (point - origin).Magnitude
			if
				(inFirstZone and not bestInFirstZone) or (inFirstZone == bestInFirstZone and distance < bestDistance)
			then
				nearest = boba
				destination = point
				bestDistance = distance
				bestInFirstZone = inFirstZone
			end
		end
	end
	return nearest, destination
end

function TutorialArrows.start()
	local player = Players.LocalPlayer
	local character: Model? = nil
	local characterRoot: BasePart? = nil
	local targetInstance: Instance? = nil
	local target: Vector3? = nil
	local pickupFolder: Instance? = nil
	local pulse = 0
	local untilResolve = 0
	local returning = false
	local baseId: string? = nil
	local occupied: { [number]: boolean } = {}
	local lastSlot = 0
	local stopped = false

	local pool: { { part: Part, billboard: BillboardGui, glyph: TextLabel } } = {}
	local folder: Folder? = nil
	local heartbeat: RBXScriptConnection? = nil
	local added: RBXScriptConnection? = nil
	local removing: RBXScriptConnection? = nil

	local function clearCharacter()
		if heartbeat then
			heartbeat:Disconnect()
			heartbeat = nil
		end
		if folder then
			folder:Destroy()
			folder = nil
		end
		table.clear(pool)
		character = nil
		characterRoot = nil
		targetInstance = nil
		target = nil
		pickupFolder = nil
	end

	local function destroy()
		stopped = true
		clearCharacter()
		if added then
			added:Disconnect()
			added = nil
		end
		if removing then
			removing:Disconnect()
			removing = nil
		end
	end

	local function resolve()
		untilResolve = 1
		local current = character
		local root = current and current:FindFirstChild("HumanoidRootPart")
		characterRoot = if root and root:IsA("BasePart") then root else nil
		targetInstance = nil
		target = nil
		pickupFolder = nil
		if not characterRoot then
			return
		end
		local map = Workspace:FindFirstChild("Map")
		if returning then
			if map then
				local base = findBaseInstance(map, player, baseId)
				if base then
					targetInstance, target = nearestEmptyPedestal(base, characterRoot.Position, occupied, lastSlot)
					if not targetInstance then
						targetInstance, target = findBase(map, player, baseId)
					end
				end
			end
			return
		end
		local runtime = Workspace:FindFirstChild("Runtime")
		local activeBobas = runtime and runtime:FindFirstChild("ActiveBobas")
		if activeBobas then
			targetInstance, target = nearestPickup(activeBobas, characterRoot.Position)
			if targetInstance then
				pickupFolder = activeBobas
				return
			end
		end
		if map then
			targetInstance, target = zonePoint(map)
		end
	end

	local function draw()
		local root = characterRoot
		local destination = target
		local origin = Vector3.zero
		local delta = Vector3.zero
		if root and root.Parent and destination then
			origin = root.Position
			delta = destination - origin
		end
		local length = Vector2.new(delta.X, delta.Z).Magnitude
		local visibleCount = math.min(ARROW_COUNT, math.floor(length / MIN_ARROW_SPACING))
		local camera = Workspace.CurrentCamera
		for index, arrow in pool do
			if not camera or index > visibleCount then
				arrow.billboard.Enabled = false
				continue
			end
			local wave = math.sin(pulse * 7 - index * 0.7)
			local fraction = (index - 0.5) / visibleCount
			local position = origin + delta * fraction + Vector3.new(0, 0.9 + wave * 0.48, 0)
			local heading = screenHeading(camera, position, delta / visibleCount)
			arrow.billboard.Enabled = heading ~= nil
			if heading then
				arrow.part.Position = position
				arrow.glyph.Rotation = heading
				arrow.glyph.TextSize = 26 + wave * 4
				arrow.glyph.TextColor3 = Theme.Palette.red:Lerp(Color3.new(1, 0.6, 0.56), (wave + 1) * 0.3)
			end
		end
	end

	local function attach(newCharacter: Model)
		clearCharacter()
		character = newCharacter
		local trail = Instance.new("Folder")
		trail.Name = "LocalTutorialArrows"
		trail.Parent = Workspace
		folder = trail
		for index = 1, ARROW_COUNT do
			local part = Instance.new("Part")
			part.Name = "Arrow" .. index
			part.Size = Vector3.new(0.2, 0.2, 0.2)
			part.Transparency = 1
			part.Color = Theme.Palette.red
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
			part.CastShadow = false
			part.Parent = trail

			local billboard = Instance.new("BillboardGui")
			billboard.Size = UDim2.fromOffset(34, 34)
			billboard.MaxDistance = 120
			billboard.Enabled = false
			billboard.Parent = part
			local glyph = Theme.label(billboard, "▶", 28)
			glyph.Size = UDim2.fromScale(1, 1)
			glyph.TextColor3 = Theme.Palette.red
			pool[index] = { part = part, billboard = billboard, glyph = glyph }
		end

		untilResolve = 0
		heartbeat = RunService.Heartbeat:Connect(function(dt)
			untilResolve -= dt
			pulse += dt
			local anchor = targetInstance
			local pickedUp = pickupFolder ~= nil and anchor ~= nil and anchor.Parent ~= pickupFolder
			if untilResolve <= 0 or pickedUp or (anchor and not anchor:IsDescendantOf(Workspace)) then
				resolve()
			end
			draw()
		end)
	end

	added = player.CharacterAdded:Connect(attach)
	removing = player.CharacterRemoving:Connect(function(oldCharacter)
		if character == oldCharacter then
			clearCharacter()
		end
	end)
	if player.Character then
		attach(player.Character)
	end

	return {
		update = function(snapshot: Theme.Snapshot)
			if snapshot.tutorialDone then
				destroy()
			elseif not stopped then
				local nextReturning = snapshot.tutorialStep == "return"
				local nextLastSlot = if snapshot.secondFloor then snapshot.maxSlot else snapshot.unlockedSlots
				if
					returning ~= nextReturning
					or baseId ~= snapshot.baseId
					or (
						nextReturning
						and (lastSlot ~= nextLastSlot or occupancyChanged(occupied, snapshot.pedestals, lastSlot))
					)
				then
					occupied = snapshot.pedestals
					lastSlot = nextLastSlot
					returning = nextReturning
					baseId = snapshot.baseId
					resolve()
					draw()
				end
			end
		end,
		destroy = destroy,
	}
end

return TutorialArrows
