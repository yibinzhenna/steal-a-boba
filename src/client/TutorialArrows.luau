--!strict

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.UITheme)

local TutorialArrows = {}
local ARROW_COUNT = 8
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
		if string.match(base.Name, "^Base_[1-8]$") and hasOwner(base, player) then
			return base
		end
	end
	return nil
end

local function findBase(map: Instance, player: Player, baseId: string?): (Instance?, Vector3?)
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
	if base then
		return basePoint(base)
	end
	return nil, nil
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
	local targetInstance: Instance? = nil
	local target: Vector3? = nil
	local pulse = 0
	local untilResolve = 0
	local returning = false
	local baseId: string? = nil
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
			targetInstance = nil
			target = nil
			return
		end
		if returning then
			targetInstance, target = findBase(map, player, baseId)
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
				if returning ~= nextReturning or baseId ~= snapshot.baseId then
					returning = nextReturning
					baseId = snapshot.baseId
					untilResolve = 0
				end
			end
		end,
		destroy = destroy,
	}
end

return TutorialArrows
