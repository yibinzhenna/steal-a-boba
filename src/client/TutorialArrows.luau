--!strict

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.UITheme)

local TutorialArrows = {}
local ARROW_COUNT = 8
local BASE_CAPTURE_RADIUS = 8
local BASE_POINTS = { "SpawnPoint", "CollectZone" }

local function basePoint(base: Instance): BasePart?
	for _, name in BASE_POINTS do
		local part = base:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			return part
		end
	end
	return nil
end

local function isOwner(value: any, player: Player): boolean
	return value == player.UserId or value == tostring(player.UserId) or value == player.Name
end

local function hasOwner(base: Instance, player: Player): boolean
	if isOwner(base:GetAttribute("OwnerUserId"), player) or isOwner(base:GetAttribute("Owner"), player) then
		return true
	end
	local sign = base:FindFirstChild("OwnerSign")
	if not sign then
		return false
	end
	if isOwner(sign:GetAttribute("OwnerUserId"), player) or isOwner(sign:GetAttribute("Owner"), player) then
		return true
	end
	for _, child in sign:GetDescendants() do
		if child:IsA("TextLabel") then
			local text = child.Text
			if text == player.Name or text == player.Name .. "'s Base" or text == player.DisplayName .. "'s Base" then
				return true
			end
		end
	end
	return false
end

local function findBase(
	map: Instance,
	player: Player,
	position: Vector3,
	baseIndex: number?,
	remembered: BasePart?
): (BasePart?, BasePart?)
	local bases = map:FindFirstChild("Bases")
	if not bases then
		return nil, nil
	end
	local named = if baseIndex then bases:FindFirstChild("Base_" .. baseIndex) else nil
	local assigned = named and basePoint(named)
	if assigned then
		return assigned, nil
	end
	for _, base in bases:GetChildren() do
		if hasOwner(base, player) then
			return basePoint(base), nil
		end
	end
	if baseIndex then
		return nil, nil
	end

	if remembered and not remembered:IsDescendantOf(bases) then
		remembered = nil
	end
	local safeZone = map:FindFirstChild("SafeZone")
	local line = safeZone and safeZone:FindFirstChild("SafeZoneLine")
	if not line or not line:IsA("BasePart") then
		return remembered, remembered
	end
	local safeZoneZ = line:GetAttribute("SafeZoneZ")
	local boundary = if type(safeZoneZ) == "number" then safeZoneZ else line.Position.Z
	if position.Z > boundary then
		return remembered, remembered
	end

	local nearest = nil
	local nearestDistance = BASE_CAPTURE_RADIUS
	for _, base in bases:GetChildren() do
		for _, name in BASE_POINTS do
			local point = base:FindFirstChild(name)
			if point and point:IsA("BasePart") and point.Position.Z <= boundary then
				local distance = (position - point.Position).Magnitude
				if distance < nearestDistance then
					nearest = basePoint(base)
					nearestDistance = distance
				end
			end
		end
	end
	remembered = nearest or remembered
	return remembered, remembered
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
	local zone = runway and runway:FindFirstChild("Zone1_MilkTea")
	if not zone then
		return nil, nil
	end
	local floor = zone:FindFirstChild("Floor")
	if floor and floor:IsA("BasePart") then
		return floor, floor.Position + Vector3.new(0, floor.Size.Y / 2, 0)
	elseif floor and floor:IsA("Model") then
		return floor, floor:GetPivot().Position
	elseif zone:IsA("Model") then
		return zone, zone:GetPivot().Position
	end
	local pads = zone:FindFirstChild("SpawnPads")
	local pad = pads and pads:FindFirstChildWhichIsA("BasePart")
	return pad, if pad then pad.Position else nil
end

function TutorialArrows.start()
	local player = Players.LocalPlayer
	local character: Model? = nil
	local characterRoot: BasePart? = nil
	local rememberedBase: BasePart? = nil
	local targetInstance: Instance? = nil
	local target: Vector3? = nil
	local pulse = 0
	local untilResolve = 0
	local returning = false
	local baseIndex: number? = nil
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
		rememberedBase = nil
		targetInstance = nil
		target = nil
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
		local current = character
		local root = current and current:FindFirstChild("HumanoidRootPart")
		characterRoot = if root and root:IsA("BasePart") then root else nil
		local map = Workspace:FindFirstChild("Map")
		if not map or not characterRoot then
			rememberedBase = nil
			targetInstance = nil
			target = nil
			return
		end
		local base, fallback = findBase(map, player, characterRoot.Position, baseIndex, rememberedBase)
		rememberedBase = fallback
		if returning then
			targetInstance = base
			target = if base then base.Position else nil
		else
			targetInstance, target = zonePoint(map)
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
			if untilResolve <= 0 then
				untilResolve = 1
				resolve()
			end
			local root = characterRoot
			local destination = target
			local anchor = targetInstance
			local origin = Vector3.zero
			local delta = Vector3.zero
			if root and root.Parent and destination and anchor and anchor:IsDescendantOf(Workspace) then
				origin = root.Position
				delta = destination - origin
			end
			local length = Vector2.new(delta.X, delta.Z).Magnitude
			local spacing = math.min(6, length / (ARROW_COUNT + 1))
			local camera = Workspace.CurrentCamera
			for index, arrow in pool do
				if not camera or spacing < 0.65 or length <= 6 then
					arrow.billboard.Enabled = false
					continue
				end
				local wave = math.sin(pulse * 7 - index * 0.7)
				local fraction = spacing * index / length
				local position = origin + delta * fraction + Vector3.new(0, 0.9 + wave * 0.48, 0)
				local heading = screenHeading(camera, position, delta * (spacing / length))
				arrow.billboard.Enabled = heading ~= nil
				if heading then
					arrow.part.Position = position
					arrow.glyph.Rotation = heading
					arrow.glyph.TextSize = 26 + wave * 4
					arrow.glyph.TextColor3 = Theme.Palette.red:Lerp(Color3.new(1, 0.6, 0.56), (wave + 1) * 0.3)
				end
			end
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
				if returning ~= nextReturning or baseIndex ~= snapshot.baseIndex then
					returning = nextReturning
					baseIndex = snapshot.baseIndex
					untilResolve = 0
				end
			end
		end,
		destroy = destroy,
	}
end

return TutorialArrows
