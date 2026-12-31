--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CafeCatalog = require(ReplicatedStorage.Shared.CafeCatalog)
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)

type Seat = { pedestal: Instance, anchor: BasePart }
export type Cafe = {
	base: Instance,
	pedestals: Instance?,
	ground: CFrame,
	floorOrigin: CFrame,
	authoredSeats: { [number]: Instance },
	upperSeats: { [number]: Seat },
	floor: Model?,
	deck: CFrame?,
	deckSize: Vector3?,
	decorations: Folder?,
}

local DECK_HEIGHT = 11
local DECK_SIZE = Vector3.new(22, 1, 16)
local CREAM = Color3.fromRGB(247, 224, 189)
local CARAMEL = Color3.fromRGB(165, 101, 65)
local MATCHA = Color3.fromRGB(132, 173, 112)

local CafeVisuals = {}

local function findPart(parent: Instance?, name: string): BasePart?
	local part = parent and parent:FindFirstChild(name)
	return if part and part:IsA("BasePart") then part else nil
end

function CafeVisuals.new(base: Instance, collectZone: BasePart?, spawnPoint: BasePart?): Cafe
	local pedestals = base:FindFirstChild("Pedestals")
	local authoredSeats: { [number]: Instance } = {}
	for slot = Catalog.MaxSlots + 1, CafeCatalog.MaxSlots do
		local pedestal = pedestals and pedestals:FindFirstChild("Pedestal_" .. slot)
		if pedestal then
			authoredSeats[slot] = pedestal
			pedestal.Parent = nil
		end
	end

	local support = collectZone or spawnPoint
	local pivot = if base:IsA("Model") then base:GetPivot() else CFrame.identity
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
	for slot = 1, Catalog.MaxSlots do
		local pedestal = pedestals and pedestals:FindFirstChild("Pedestal_" .. slot)
		local anchor = findPart(pedestal, "SlotAnchor")
		if anchor then
			local point = pivot:PointToObjectSpace(anchor.CFrame.Position)
			minX, maxX = math.min(minX, point.X), math.max(maxX, point.X)
			minZ, maxZ = math.min(minZ, point.Z), math.max(maxZ, point.Z)
		end
	end
	local center = if minX < math.huge
		then pivot:PointToWorldSpace(Vector3.new((minX + maxX) / 2, 0, (minZ + maxZ) / 2))
		else if support then support.CFrame.Position else pivot.Position
	local groundY = if support then support.CFrame.Y - support.Size.Y / 2 else center.Y
	local ground = CFrame.new(center.X, groundY, center.Z) * pivot.Rotation
	return {
		base = base,
		pedestals = pedestals,
		ground = ground,
		floorOrigin = pivot,
		authoredSeats = authoredSeats,
		upperSeats = {},
	}
end

local function cloneAsset(folderName: string, name: string, solid: boolean): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local folder = assets and assets:FindFirstChild(folderName)
	local template = folder and folder:FindFirstChild(name)
	if not template or not template:IsA("Model") or not template.Archivable then
		return nil
	end
	local clone = template:Clone()
	for _, child in clone:GetDescendants() do
		if child:IsA("LuaSourceContainer") or child:IsA("ProximityPrompt") then
			child:Destroy()
		elseif child:IsA("BasePart") then
			child.Anchored = true
			if not solid then
				child.CanCollide = false
				child.CanTouch = false
				child.CanQuery = false
			end
		end
	end
	return clone
end

local function makePart(parent: Instance, name: string, size: Vector3, frame: CFrame, color: Color3): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = frame
	part.Color = color
	part.Anchored = true
	part.Parent = parent
	return part
end

local function makeDeck(floor: Model, ground: CFrame): BasePart
	local deck = makePart(floor, "FallbackDeck", DECK_SIZE, ground * CFrame.new(0, DECK_HEIGHT - 0.5, 0), CREAM)
	deck.CanCollide = true
	local edgeX, edgeZ = DECK_SIZE.X / 2 - 0.5, DECK_SIZE.Z / 2 - 0.5
	local railHeight, openingHalfWidth = 3, 2
	local postHeight = DECK_HEIGHT + railHeight
	for _, x in { -edgeX, edgeX } do
		for _, z in { -edgeZ, edgeZ } do
			makePart(floor, "Post", Vector3.new(1, postHeight, 1), ground * CFrame.new(x, postHeight / 2, z), CARAMEL)
		end
	end
	for _, side in { -1, 1 } do
		makePart(
			floor,
			"LandingPost",
			Vector3.new(0.5, railHeight, 0.5),
			ground * CFrame.new(side * openingHalfWidth, DECK_HEIGHT + railHeight / 2, edgeZ),
			CARAMEL
		)
	end
	for _, y in { DECK_HEIGHT + 1.25, DECK_HEIGHT + railHeight - 0.25 } do
		makePart(floor, "BackRail", Vector3.new(edgeX * 2, 0.5, 0.5), ground * CFrame.new(0, y, -edgeZ), CARAMEL)
		for _, side in { -1, 1 } do
			makePart(
				floor,
				"SideRail",
				Vector3.new(0.5, 0.5, edgeZ * 2),
				ground * CFrame.new(side * edgeX, y, 0),
				CARAMEL
			)
			makePart(
				floor,
				"LandingRail",
				Vector3.new(edgeX - openingHalfWidth, 0.5, 0.5),
				ground * CFrame.new(side * (edgeX + openingHalfWidth) / 2, y, edgeZ),
				CARAMEL
			)
		end
	end
	local ladder = Instance.new("TrussPart")
	ladder.Name = "Ladder"
	ladder.Size = Vector3.new(2, DECK_HEIGHT + 1, 2)
	ladder.CFrame = ground * CFrame.new(0, (DECK_HEIGHT + 1) / 2, DECK_SIZE.Z / 2 + 1)
	ladder.Color = CARAMEL
	ladder.Anchored = true
	ladder.Parent = floor
	return deck
end

local function findDeck(floor: Model, ground: CFrame): BasePart?
	local deck = findPart(floor, "Deck")
	if deck then
		return deck
	end
	local largestArea = 0
	for _, child in floor:GetDescendants() do
		if
			child:IsA("BasePart")
			and child.CanCollide
			and child.CFrame.UpVector.Y > 0.99
			and child.CFrame.Y > ground.Y + 4
		then
			local area = child.Size.X * child.Size.Z
			if child.Size.X >= 18 and child.Size.Z >= 12 and area > largestArea then
				largestArea, deck = area, child
			end
		end
	end
	return deck
end

function CafeVisuals.showSecondFloor(cafe: Cafe): { [number]: Seat }
	if cafe.floor then
		return cafe.upperSeats
	end
	local authoredFloor = cloneAsset("Cafe", "SecondFloor", true)
	if authoredFloor then
		authoredFloor:PivotTo(cafe.floorOrigin)
	end
	local floor = authoredFloor or Instance.new("Model")
	local deck = (authoredFloor and findDeck(authoredFloor, cafe.ground)) or makeDeck(floor, cafe.ground)
	local surface = deck.CFrame * CFrame.new(0, deck.Size.Y / 2, 0)
	cafe.deck = surface
	cafe.deckSize = deck.Size
	floor.Name = "SecondFloor"
	floor.Parent = cafe.base
	cafe.floor = floor

	local pedestals: Instance = cafe.pedestals or Instance.new("Folder")
	if not cafe.pedestals then
		pedestals.Name = "Pedestals"
		pedestals.Parent = cafe.base
		cafe.pedestals = pedestals
	end
	for slot = Catalog.MaxSlots + 1, CafeCatalog.MaxSlots do
		local pedestal = cafe.authoredSeats[slot]
		local anchor = findPart(pedestal, "SlotAnchor")
		if pedestal and anchor then
			pedestal.Parent = pedestals
			cafe.upperSeats[slot] = { pedestal = pedestal, anchor = anchor }
			continue
		end
		local index = slot - Catalog.MaxSlots - 1
		local x = (index % 5 - 2) * math.min(4, deck.Size.X / 5)
		local z = if index < 5 then -2.5 else 2.5
		local frame = surface * CFrame.new(x, 0, z)
		local platform =
			makePart(pedestals, "Pedestal_" .. slot, Vector3.new(3, 1, 3), frame * CFrame.new(0, 0.5, 0), MATCHA)
		local point = makePart(platform, "SlotAnchor", Vector3.new(0.3, 0.3, 0.3), frame * CFrame.new(0, 1, 0), CREAM)
		point.Transparency = 1
		point.CanCollide = false
		point.CanTouch = false
		cafe.upperSeats[slot] = { pedestal = platform, anchor = point }
	end
	return cafe.upperSeats
end

local function makeDecoration(parent: Instance, name: string, frame: CFrame)
	local part = makePart(parent, name, Vector3.new(2.5, 2, 1.5), frame * CFrame.new(0, 1, 0), MATCHA)
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	local sign = Instance.new("BillboardGui")
	sign.Name = "DecorationLabel"
	sign.Size = UDim2.fromOffset(112, 24)
	sign.StudsOffset = Vector3.new(0, 1.3, 0)
	sign.MaxDistance = 60
	sign.Parent = part
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = name
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = CREAM
	label.TextStrokeTransparency = 0
	label.TextScaled = true
	label.Parent = sign
end

function CafeVisuals.refreshDecorations(cafe: Cafe, displayed: { string }?)
	if cafe.decorations then
		cafe.decorations:Destroy()
		cafe.decorations = nil
	end
	if not displayed or #displayed == 0 then
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = "DisplayedDecorations"
	local anchors = cafe.base:FindFirstChild("DecorSlots")
	local groundLimit = CafeCatalog.getDisplayLimit(false)
	for index, id in displayed do
		local decoration = CafeCatalog.getDecoration(id)
		if not decoration then
			continue
		end
		local anchor = anchors and anchors:FindFirstChild("Slot_" .. index)
		local frame: CFrame
		if anchor and anchor:IsA("Attachment") then
			frame = anchor.WorldCFrame
		elseif anchor and anchor:IsA("BasePart") then
			frame = anchor.CFrame * CFrame.new(0, anchor.Size.Y / 2, 0)
		else
			local deck, deckSize = cafe.deck, cafe.deckSize
			local surface, size = cafe.ground, DECK_SIZE
			if index > groundLimit and deck and deckSize then
				surface, size = deck, deckSize
			end
			local x = ((index - 1) % groundLimit - 1.5) * math.min(4.5, size.X / groundLimit)
			frame = surface * CFrame.new(x, 0, -size.Z / 2 + 1.5)
		end
		local model = cloneAsset("Decorations", id, false)
		if model then
			model.Name = id
			model:PivotTo(frame)
			model.Parent = folder
		else
			makeDecoration(folder, decoration.name, frame)
		end
	end
	cafe.decorations = folder
	folder.Parent = cafe.base
end

function CafeVisuals.hideSecondFloor(cafe: Cafe)
	for slot, seat in cafe.upperSeats do
		if seat.pedestal == cafe.authoredSeats[slot] then
			seat.pedestal.Parent = nil
		else
			seat.pedestal:Destroy()
		end
	end
	table.clear(cafe.upperSeats)
	if cafe.floor then
		cafe.floor:Destroy()
		cafe.floor = nil
	end
	cafe.deck, cafe.deckSize = nil, nil
end

return CafeVisuals
