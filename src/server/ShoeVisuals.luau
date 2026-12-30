--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PlayerState = require(script.Parent.PlayerStateService)

local SHOE_LIFT = 0.16
local WORN_SHOES = "WornShoes"
local characters: { [Player]: { model: Model, appearance: RBXScriptConnection } } = {}

local ShoeVisuals = {}

local function clearShoes(character: Model)
	for _, child in character:GetChildren() do
		if child.Name == WORN_SHOES then
			child:Destroy()
		end
	end
end

local function findFoot(character: Model, side: string): BasePart?
	local foot = character:FindFirstChild(side .. "Foot") or character:FindFirstChild(side .. " Leg")
	return if foot and foot:IsA("BasePart") then foot else nil
end

local function weldParts(sole: BasePart, part: BasePart)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = sole
	weld.Part1 = part
	weld.Parent = sole
end

local function mountShoe(template: Instance?, foot: BasePart, folder: Folder): boolean
	if not template or not template:IsA("Model") or not template.Archivable then
		return false
	end
	local shoe = template:Clone()
	shoe.Parent = folder
	local sole = shoe:FindFirstChild("Sole")
	if not sole or not sole:IsA("BasePart") then
		return false
	end
	local attachment = sole:FindFirstChild("FootAttachment")
	if not attachment or not attachment:IsA("Attachment") then
		return false
	end

	local target = foot.CFrame * CFrame.new(0, -foot.Size.Y / 2 + SHOE_LIFT, 0)
	local soleFrame = target * attachment.CFrame:Inverse()
	-- Move the entire shoe while preserving the authored offsets from Sole.
	shoe:PivotTo(soleFrame * sole.CFrame:ToObjectSpace(shoe:GetPivot()))
	for _, descendant in shoe:GetDescendants() do
		if
			descendant:IsA("LuaSourceContainer")
			or descendant:IsA("JointInstance")
			or descendant:IsA("WeldConstraint")
			or descendant:IsA("RigidConstraint")
		then
			descendant:Destroy()
		end
	end
	for _, part in shoe:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = false
			part.Massless = true
			part.CanCollide = false
			part.CanTouch = false
			part.CanQuery = false
			if part ~= sole then
				weldParts(sole, part)
			end
		end
	end
	weldParts(sole, foot)
	return true
end

function ShoeVisuals.refresh(player: Player)
	local tracked = characters[player]
	local character = tracked and tracked.model
	if not character or player.Character ~= character then
		return
	end
	clearShoes(character)
	local state = PlayerState.getState(player)
	if not state or not state.equippedShoe or state.settings.gearVisible == false then
		return
	end

	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local gear = assets and assets:FindFirstChild("Gear")
	local shoes = gear and gear:FindFirstChild("Shoes")
	local pair = shoes and shoes:FindFirstChild(state.equippedShoe)
	local left, right = findFoot(character, "Left"), findFoot(character, "Right")
	if not pair or not pair:IsA("Model") or not left or not right then
		return
	end

	local folder = Instance.new("Folder")
	folder.Name = WORN_SHOES
	if
		mountShoe(pair:FindFirstChild("LeftShoe"), left, folder)
		and mountShoe(pair:FindFirstChild("RightShoe"), right, folder)
	then
		folder.Parent = character
	else
		folder:Destroy()
	end
end

function ShoeVisuals.removePlayer(player: Player)
	local tracked = characters[player]
	if tracked then
		characters[player] = nil
		tracked.appearance:Disconnect()
		clearShoes(tracked.model)
	end
end

function ShoeVisuals.onCharacterRemoving(player: Player, character: Model)
	local tracked = characters[player]
	if tracked and tracked.model == character then
		ShoeVisuals.removePlayer(player)
	end
end

function ShoeVisuals.onCharacterAdded(player: Player, character: Model)
	if player.Character ~= character then
		return
	end
	ShoeVisuals.removePlayer(player)
	local appearance = player.CharacterAppearanceLoaded:Connect(function(loadedCharacter)
		if loadedCharacter == character and player.Character == character then
			ShoeVisuals.refresh(player)
		end
	end)
	characters[player] = { model = character, appearance = appearance }
	-- Also mount when the character already has its limbs, including when appearance finished before we connected.
	ShoeVisuals.refresh(player)
end

return ShoeVisuals
