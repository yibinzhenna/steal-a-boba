--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.UITheme)

type Cleanup = () -> ()

local function zoneIndex(value: unknown, minimum: number): number?
	if type(value) == "number" and value >= minimum and value <= 5 and value % 1 == 0 then
		return value
	end
	return nil
end

local function findBarrier(wall: Instance): BasePart?
	local barrier = wall:FindFirstChild("Barrier")
	return if barrier and barrier:IsA("BasePart") then barrier else nil
end

local function unlockCost(wall: Instance): number?
	local cost = wall:GetAttribute("UnlockCost")
	return if type(cost) == "number" and cost >= 0 and cost < math.huge then cost else nil
end

local function watchChildren(parent: Instance, name: string?, watch: (Instance) -> Cleanup): Cleanup
	local children: { [Instance]: Cleanup } = {}
	local function add(child: Instance)
		if child.Parent == parent and (not name or child.Name == name) and not children[child] then
			children[child] = watch(child)
		end
	end
	local added = parent.ChildAdded:Connect(add)
	local removed = parent.ChildRemoved:Connect(function(child)
		local cleanup = children[child]
		if cleanup and child.Parent ~= parent then
			children[child] = nil
			cleanup()
		end
	end)
	for _, child in parent:GetChildren() do
		add(child)
	end
	return function()
		added:Disconnect()
		removed:Disconnect()
		for _, cleanup in children do
			cleanup()
		end
		table.clear(children)
	end
end

local function makePrompt(player: Player, barrier: BasePart, cost: number, requestUnlock: () -> ())
	local attachment = Instance.new("Attachment")
	attachment.Name = "CoinWallPrompt"
	local function positionPrompt()
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local x = if root and root:IsA("BasePart") then barrier.CFrame:PointToObjectSpace(root.Position).X else 0
		local halfSize = barrier.Size * 0.5
		attachment.Position =
			Vector3.new(math.clamp(x, -halfSize.X, halfSize.X), math.min(4, halfSize.Y) - halfSize.Y, -halfSize.Z)
	end
	positionPrompt()
	attachment.Parent = barrier

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Unlock"
	prompt.ObjectText = Theme.money(cost)
	prompt.HoldDuration = 0.5
	prompt.RequiresLineOfSight = false
	prompt.Parent = attachment

	local triggered = prompt.Triggered:Connect(requestUnlock)
	local tracking = RunService.Heartbeat:Connect(positionPrompt)
	return prompt, function()
		tracking:Disconnect()
		triggered:Disconnect()
		attachment:Destroy()
	end
end

local function watchWall(player: Player, wall: Instance, updatePrompt: () -> ()): Cleanup
	local parts: { [BasePart]: RBXScriptConnection } = {}
	local surfaces: { [SurfaceGui]: boolean } = {}
	local barrier = findBarrier(wall)
	local locked = false

	local function updatePart(part: BasePart)
		local transparency = part:GetAttribute("ShownTransparency")
		part.Transparency = if locked and type(transparency) == "number" then transparency else 1
		part.CanCollide = locked and part == barrier
	end

	local function updateWall()
		local unlocked = zoneIndex(player:GetAttribute("UnlockedZone"), 1)
		local zone = zoneIndex(wall:GetAttribute("ZoneIndex"), 2)
		locked = unlocked ~= nil and zone ~= nil and zone > unlocked
		for part in parts do
			updatePart(part)
		end
		for surface in surfaces do
			surface.Enabled = locked
		end
	end

	local function gateChanged()
		updateWall()
		updatePrompt()
	end

	local function childChanged(child: Instance)
		if child.Name == "Barrier" then
			barrier = findBarrier(wall)
			gateChanged()
		end
	end

	local function add(descendant: Instance)
		if not descendant:IsDescendantOf(wall) then
			return
		end
		if descendant:IsA("BasePart") and not parts[descendant] then
			parts[descendant] = descendant:GetAttributeChangedSignal("ShownTransparency"):Connect(function()
				updatePart(descendant)
			end)
			updatePart(descendant)
		elseif descendant:IsA("SurfaceGui") then
			surfaces[descendant] = true
			descendant.Enabled = locked
		end
	end

	local function remove(descendant: Instance)
		if descendant:IsA("BasePart") then
			local connection = parts[descendant]
			if connection then
				connection:Disconnect()
				parts[descendant] = nil
				descendant.Transparency = 1
				descendant.CanCollide = false
			end
		elseif descendant:IsA("SurfaceGui") and surfaces[descendant] then
			surfaces[descendant] = nil
			descendant.Enabled = false
		end
	end

	local connections = {
		wall.DescendantAdded:Connect(add),
		wall.DescendantRemoving:Connect(remove),
		wall.ChildAdded:Connect(childChanged),
		wall.ChildRemoved:Connect(childChanged),
		wall:GetAttributeChangedSignal("ZoneIndex"):Connect(gateChanged),
		wall:GetAttributeChangedSignal("UnlockCost"):Connect(updatePrompt),
		player:GetAttributeChangedSignal("UnlockedZone"):Connect(updateWall),
	}
	updateWall()
	for _, descendant in wall:GetDescendants() do
		add(descendant)
	end
	return function()
		for _, connection in connections do
			connection:Disconnect()
		end
		for part in parts do
			remove(part)
		end
		for surface in surfaces do
			remove(surface)
		end
	end
end

local function watchRunway(player: Player, runway: Instance): Cleanup
	local lastRequests: { [Instance]: number } = {}
	local prompt: ProximityPrompt? = nil
	local promptWall: Instance? = nil
	local promptBarrier: BasePart? = nil
	local stopPrompt: Cleanup? = nil
	local running = true

	local function nextGate(): (Instance?, BasePart?, number?)
		local unlocked = zoneIndex(player:GetAttribute("UnlockedZone"), 1)
		if not unlocked or not runway:IsDescendantOf(Workspace) then
			return nil, nil, nil
		end
		local nextWall, nextBarrier, nextIndex = nil, nil, nil
		for _, zone in runway:GetChildren() do
			local wall = zone:FindFirstChild("CoinWall")
			if wall then
				local index = zoneIndex(wall:GetAttribute("ZoneIndex"), 2)
				local barrier = findBarrier(wall)
				if barrier and index and index > unlocked and (not nextIndex or index < nextIndex) then
					nextWall, nextBarrier, nextIndex = wall, barrier, index
				end
			end
		end
		return nextWall, nextBarrier, nextIndex
	end

	local function clearPrompt()
		if stopPrompt then
			stopPrompt()
			stopPrompt = nil
			prompt = nil
			promptWall = nil
			promptBarrier = nil
		end
	end

	local function updatePrompt()
		if not running then
			return
		end
		local wall, barrier = nextGate()
		local cost = wall and unlockCost(wall)
		if not wall or not barrier or not cost then
			clearPrompt()
		elseif prompt and wall == promptWall and barrier == promptBarrier then
			prompt.ObjectText = Theme.money(cost)
		else
			clearPrompt()
			local function requestUnlock()
				local nextWall, nextBarrier, zone = nextGate()
				local now = os.clock()
				if nextWall ~= wall or nextBarrier ~= barrier or not zone or not unlockCost(wall) then
					return
				end
				if now - (lastRequests[wall] or -math.huge) < 0.5 then
					return
				end
				local folder = ReplicatedStorage:FindFirstChild("Remotes")
				local unlockRemote = folder and folder:FindFirstChild("UnlockZone")
				if unlockRemote and unlockRemote:IsA("RemoteEvent") then
					lastRequests[wall] = now
					unlockRemote:FireServer({ zoneIndex = zone })
				end
			end
			promptWall, promptBarrier = wall, barrier
			prompt, stopPrompt = makePrompt(player, barrier, cost, requestUnlock)
		end
	end

	local unlockedChanged = player:GetAttributeChangedSignal("UnlockedZone"):Connect(updatePrompt)
	local stopZones = watchChildren(runway, nil, function(zone)
		return watchChildren(zone, "CoinWall", function(wall)
			local stopWall = watchWall(player, wall, updatePrompt)
			updatePrompt()
			return function()
				stopWall()
				lastRequests[wall] = nil
				updatePrompt()
			end
		end)
	end)
	return function()
		running = false
		unlockedChanged:Disconnect()
		clearPrompt()
		stopZones()
	end
end

local CoinWallController = {}

function CoinWallController.start()
	local player = Players.LocalPlayer
	local stop = watchChildren(Workspace, "Map", function(map)
		return watchChildren(map, "Runway", function(runway)
			return watchRunway(player, runway)
		end)
	end)
	return { destroy = stop }
end

return CoinWallController
