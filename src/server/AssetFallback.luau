--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)

local CREAM = Color3.fromRGB(247, 225, 185)
local CARAMEL = Color3.fromRGB(181, 121, 73)
local GREEN = Color3.fromRGB(103, 231, 81)
local ZONE_LENGTH = 48

local function place(instance: Instance, parent: Instance, name: string)
	instance.Name = name
	instance:SetAttribute("Fallback", true)
	instance.Parent = parent
end

local function ensureContainer(parent: Instance, name: string, class: "Folder" | "Model"): (Instance?, boolean)
	local existing = parent:FindFirstChild(name)
	if existing then
		if existing:IsA("Folder") or existing:IsA("Model") then
			return existing, false
		end
		warn("Expected a container at " .. existing:GetFullName())
		return nil, false
	end

	local container = Instance.new(class)
	place(container, parent, name)
	return container, true
end

local function newPart(size: Vector3, position: Vector3, color: Color3): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.Size = size
	part.Position = position
	part.Color = color
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	return part
end

local function label(part: BasePart, title: string)
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(180, 32)
	gui.StudsOffsetWorldSpace = Vector3.new(0, part.Size.Y / 2 + 1, 0)
	gui.MaxDistance = 120

	local textLabel = Instance.new("TextLabel")
	textLabel.BackgroundTransparency = 1
	textLabel.Size = UDim2.fromScale(1, 1)
	textLabel.Font = Enum.Font.GothamBlack
	textLabel.Text = title
	textLabel.TextColor3 = Color3.new(1, 1, 1)
	textLabel.TextStrokeTransparency = 0
	textLabel.TextScaled = true
	place(textLabel, gui, "Text")
	place(gui, part, "Label")
end

local function ensurePart(
	parent: Instance,
	name: string,
	size: Vector3,
	position: Vector3,
	color: Color3,
	title: string?
): Part?
	if parent:FindFirstChild(name) then
		return nil
	end

	local part = newPart(size, position, color)
	if title then
		label(part, title)
	end
	place(part, parent, name)
	return part
end

local function ensureSafeZone(map: Instance): number
	local safeZone, created = ensureContainer(map, "SafeZone", "Folder")
	if not safeZone then
		return 0
	end
	if created then
		ensurePart(safeZone, "Ground", Vector3.new(224, 1, 58), Vector3.new(0, -0.5, -29), CREAM)
	end

	local line = ensurePart(safeZone, "SafeZoneLine", Vector3.new(224, 0.1, 1), Vector3.zero, GREEN, "SAFE ZONE")
	if line then
		line:SetAttribute("SafeZoneZ", line.Position.Z)
		line.CanCollide = false
	else
		local existing = safeZone:FindFirstChild("SafeZoneLine")
		if existing and existing:IsA("BasePart") then
			local boundary = existing:GetAttribute("SafeZoneZ")
			return if type(boundary) == "number" then boundary else existing.Position.Z
		end
	end
	return 0
end

local function ensurePedestal(pedestals: Instance, index: number, position: Vector3)
	local name = "Pedestal_" .. index
	local existing = pedestals:FindFirstChild(name)
	local pedestal: Instance
	if existing then
		pedestal = existing
	else
		local platform = newPart(Vector3.new(3, 1, 3), position, CARAMEL)
		place(platform, pedestals, name)
		pedestal = platform
	end

	local top = position + Vector3.new(0, 0.5, 0)
	if pedestal:IsA("BasePart") then
		top = pedestal.CFrame:PointToWorldSpace(Vector3.new(0, pedestal.Size.Y / 2, 0))
	elseif pedestal:IsA("Model") then
		local frame, size = pedestal:GetBoundingBox()
		top = frame:PointToWorldSpace(Vector3.new(0, size.Y / 2, 0))
	end

	local anchor = ensurePart(pedestal, "SlotAnchor", Vector3.new(0.3, 0.3, 0.3), top, CREAM)
	if anchor then
		anchor.CanCollide = false
		anchor.Transparency = 1
	end
end

local function ensureBases(bases: Instance, boundary: number)
	for index = 1, 6 do
		local name = "Base_" .. index
		local base, created = ensureContainer(bases, name, "Model")
		if not base then
			continue
		end

		local center = Vector3.new((index - 3.5) * 26, 0, boundary - 43)
		if created and base:IsA("Model") then
			base.WorldPivot = CFrame.new(center)
		end
		local spawn = ensurePart(base, "SpawnPoint", Vector3.new(4, 0.2, 4), center + Vector3.new(0, 0.1, 8), CREAM)
		if spawn then
			spawn.Transparency = 1
			spawn.CanCollide = false
		end
		ensurePart(base, "CollectZone", Vector3.new(5, 0.2, 4), center + Vector3.new(0, 0.1, 3), GREEN, "CollectZone")
		ensurePart(base, "OwnerSign", Vector3.new(6, 3, 0.5), center + Vector3.new(0, 1.5, -9), CARAMEL, name)
		local pedestals = ensureContainer(base, "Pedestals", "Folder")
		if pedestals then
			for slot = 1, 10 do
				local x = ((slot - 1) % 5 - 2) * 4
				local z = -6 + math.floor((slot - 1) / 5) * 4
				ensurePedestal(pedestals, slot, center + Vector3.new(x, 0.5, z))
			end
		end
	end
end

local function ensureBooths(booths: Instance, boundary: number)
	for index, name in { "SellBooth", "TreadmillZone", "BobaShakerBooth", "GearBooth" } do
		ensurePart(
			booths,
			name,
			Vector3.new(12, 2, 8),
			Vector3.new((index - 2.5) * 26, 1, boundary - 14),
			CARAMEL,
			name
		)
	end
end

local function ensureRunway(runway: Instance, boundary: number)
	for _, zone in Catalog.Zones do
		local container = ensureContainer(runway, zone.id, "Folder")
		if not container then
			continue
		end

		local center = Vector3.new(0, 0, boundary + (zone.index - 0.5) * ZONE_LENGTH)
		local floor = ensurePart(
			container,
			"Floor",
			Vector3.new(42, 1, ZONE_LENGTH),
			center - Vector3.new(0, 0.5, 0),
			zone.color,
			zone.id .. ".Floor"
		)
		if floor then
			floor:SetAttribute("ZoneIndex", zone.index)
			floor.TopSurface = Enum.SurfaceType.Studs
		else
			local existing = container:FindFirstChild("Floor")
			if existing and existing:IsA("BasePart") then
				center = existing.Position + Vector3.new(0, existing.Size.Y / 2, 0)
			elseif existing and existing:IsA("Model") then
				local frame, size = existing:GetBoundingBox()
				center = frame.Position + Vector3.new(0, size.Y / 2, 0)
			end
		end

		local pads = ensureContainer(container, "SpawnPads", "Folder")
		if pads and not pads:FindFirstChildWhichIsA("BasePart") then
			for index = 1, 2 do
				local position = center + Vector3.new((index - 1.5) * 16, 0.15, 0)
				ensurePart(pads, "Pad_" .. index, Vector3.new(4, 0.3, 4), position, zone.color:Lerp(CREAM, 0.45))
			end
		end

		local waypoints = ensureContainer(container, "PatrolWaypoints", "Folder")
		if waypoints then
			for index = 1, 2 do
				local position = center + Vector3.new((index - 1.5) * 26, 0.15, -7)
				local waypoint = ensurePart(waypoints, "WP_" .. index, Vector3.new(1, 0.3, 1), position, CREAM)
				if waypoint then
					waypoint.CanCollide = false
					waypoint.Transparency = 1
				end
			end
		end
	end
end

local function ensureMap()
	local map = ensureContainer(Workspace, "Map", "Folder")
	if not map then
		return
	end

	local boundary = ensureSafeZone(map)
	local bases = ensureContainer(map, "Bases", "Folder")
	if bases then
		ensureBases(bases, boundary)
	end
	local booths = ensureContainer(map, "Booths", "Folder")
	if booths then
		ensureBooths(booths, boundary)
	end
	local runway = ensureContainer(map, "Runway", "Folder")
	if runway then
		ensureRunway(runway, boundary)
	end
end

local function ensureBoba(bobas: Instance, boba: Catalog.Boba)
	if bobas:FindFirstChild(boba.assetName) then
		return
	end

	local model = Instance.new("Model")
	model:SetAttribute("BobaId", boba.id)
	model:SetAttribute("CarryOffset", Vector3.new(0, 2.8, 0))

	local body = newPart(Vector3.new(2.4, 1.9, 1.9), Vector3.new(0, 1.2, 0), boba.color)
	body.Shape = Enum.PartType.Cylinder
	local cupRoll = 90
	body.Orientation = Vector3.new(0, 0, cupRoll)
	-- The cylinder's long axis is local X. Undo the roll to keep the pivot upright.
	body.PivotOffset = CFrame.new(-body.Size.X / 2, 0, 0) * CFrame.Angles(0, 0, -math.rad(cupRoll))
	body.CanCollide = false
	place(body, model, "Cup")
	model.PrimaryPart = body

	local lid = newPart(Vector3.new(0.2, 2, 2), Vector3.new(0, 2.5, 0), CREAM)
	lid.Shape = Enum.PartType.Cylinder
	lid.Orientation = body.Orientation
	lid.CanCollide = false
	place(lid, model, "Lid")
	label(lid, boba.assetName)

	local straw = newPart(Vector3.new(0.24, 0.75, 0.24), Vector3.new(0.28, 2.94, 0), CARAMEL)
	straw.Orientation = Vector3.new(0, 0, -16)
	straw.CanCollide = false
	place(straw, model, "Straw")
	place(model, bobas, boba.assetName)
end

local function ensureBarista(baristas: Instance, zone: Catalog.Zone)
	if baristas:FindFirstChild(zone.id) then
		return
	end

	local model = Instance.new("Model")
	local scale = zone.baristaScale
	local root = newPart(Vector3.new(2, 3, 1) * scale, Vector3.new(0, 1.5 * scale, 0), zone.color)
	root.PivotOffset = CFrame.new(0, -root.Size.Y / 2, 0)
	place(root, model, "HumanoidRootPart")
	model.PrimaryPart = root

	local head = newPart(Vector3.new(1.5, 1.25, 1.25) * scale, Vector3.new(0, 3.625 * scale, 0), CREAM)
	place(head, model, "Head")
	label(head, zone.id)

	local humanoid = Instance.new("Humanoid")
	humanoid.RequiresNeck = false
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	place(humanoid, model, "Humanoid")
	place(model, baristas, zone.id)
end

local function ensureTool(tools: Instance, name: string, size: Vector3)
	if tools:FindFirstChild(name) then
		return
	end

	local tool = Instance.new("Tool")
	local handle = newPart(size, Vector3.new(0, size.Y / 2, 0), CARAMEL)
	handle.CanCollide = false
	place(handle, tool, "Handle")
	label(handle, name)
	place(tool, tools, name)
end

local function ensureAssets()
	ensureMap()

	local assets = ensureContainer(ReplicatedStorage, "Assets", "Folder")
	if not assets then
		return
	end

	local bobas = ensureContainer(assets, "Bobas", "Folder")
	if bobas then
		for _, boba in Catalog.Bobas do
			ensureBoba(bobas, boba)
		end
	end

	local baristas = ensureContainer(assets, "Baristas", "Folder")
	if baristas then
		for _, zone in Catalog.Zones do
			ensureBarista(baristas, zone)
		end
	end

	local vfx = ensureContainer(assets, "VFX", "Folder")
	if vfx then
		local size = Vector3.new(1, 1, 1)
		local position = Vector3.new(0, 0.5, 0)
		for _, rarity in Catalog.Rarities do
			ensurePart(vfx, rarity.vfxName, size, position, CREAM, rarity.vfxName)
		end
		for _, mutation in Catalog.Mutations do
			if mutation.vfxName then
				ensurePart(vfx, mutation.vfxName, size, position, mutation.color, mutation.vfxName)
			end
		end
	end

	local tools = ensureContainer(assets, "Tools", "Folder")
	if tools then
		ensureTool(tools, "BobaStrawBat", Vector3.new(0.5, 3, 0.5))
		ensureTool(tools, "TapiocaTrap", Vector3.new(1.5, 0.5, 1.5))
	end
end

return table.freeze({ ensureAssets = ensureAssets })
