--!strict

local GearCatalog = require(game:GetService("ReplicatedStorage").Shared.GearCatalog)

type StateService = typeof(require(script.Parent.PlayerStateService))
type Trap = { visual: Instance, position: Vector3, armedAt: number, expiresAt: number }
type EquippedTool = { character: Model, tool: Tool }

local TRAP_ID = "TapiocaTrap"
local trapGear = GearCatalog.getGear(TRAP_ID)
local TRAP_COOLDOWN =
	assert(trapGear and trapGear.kind == "hit" and trapGear.trapCooldownSeconds, "Missing trap cooldown")
local TRAP_ARM_SECONDS =
	assert(trapGear and trapGear.kind == "hit" and trapGear.trapArmSeconds, "Missing trap arm time")
local TRAP_LIFETIME =
	assert(trapGear and trapGear.kind == "hit" and trapGear.trapLifetimeSeconds, "Missing trap lifetime")
local TRAP_RADIUS = assert(trapGear and trapGear.kind == "hit" and trapGear.trapRadius, "Missing trap radius")
local TRAP_WARNING_INTERVAL =
	assert(trapGear and trapGear.kind == "hit" and trapGear.trapWarningIntervalSeconds, "Missing trap warning interval")

local playerState: StateService
local map: Instance
local assets: Instance
local activeTraps: Folder
local getTrapFloor: (Vector3) -> CFrame?
local traps: { [Player]: Trap } = {}
local lastPlaced: { [Player]: number } = {}
local lastTrapWarning: { [Player]: number } = {}
local tools: { [Player]: EquippedTool } = {}

local GearService = {}

function GearService.init(
	stateService: StateService,
	worldMap: Instance,
	assetRoot: Instance,
	trapFolder: Folder,
	floorAt: (Vector3) -> CFrame?
)
	playerState = stateService
	map = worldMap
	assets = assetRoot
	activeTraps = trapFolder
	getTrapFloor = floorAt
end

local function getShoe(id: unknown)
	local gear = if type(id) == "string" then GearCatalog.getGear(id) else nil
	return if gear and gear.kind == "speed" then gear else nil
end

function GearService.equipGear(player: Player, payload: { [string]: unknown })
	local state = playerState.getState(player)
	if not state or not playerState.isReady(player) then
		return
	end
	local shoe = getShoe(payload.gearId)
	if payload.gearId ~= nil and (not shoe or not state.ownedGear[shoe.id]) then
		playerState.sendToast(player, "Choose a pair of shoes you own.", "warning")
		return
	end
	state.equippedShoe = if shoe then shoe.id else nil
	playerState.recalcStats(state)
	playerState.applyWalkSpeed(player)
	require(script.Parent.ShoeVisuals).refresh(player)
	playerState.syncPlayer(player)
end

local function trapToolTemplate(): Instance?
	local toolAssets = assets:FindFirstChild("Tools")
	return toolAssets and toolAssets:FindFirstChild(TRAP_ID)
end

local function cloneTrapPad(frame: CFrame): Model?
	local gearAssets = assets:FindFirstChild("Gear")
	local template = gearAssets and gearAssets:FindFirstChild(TRAP_ID)
	if not template or not template:IsA("Model") or not template.Archivable then
		return nil
	end
	local model = template:Clone()
	for _, instance in model:GetDescendants() do
		if instance:IsA("BasePart") then
			instance.Anchored = true
			instance.CanCollide = false
			instance.CanTouch = false
			instance.CanQuery = false
		elseif instance:IsA("LuaSourceContainer") or instance:IsA("ProximityPrompt") then
			instance:Destroy()
		end
	end
	local base = model:FindFirstChild("Base", true)
	if not base or not base:IsA("BasePart") then
		model:Destroy()
		return nil
	end
	model.PrimaryPart = model.PrimaryPart or base
	local pivotFromBase = base.CFrame:ToObjectSpace(model:GetPivot())
	model:PivotTo(frame * CFrame.new(0, base.Size.Y / 2, 0) * pivotFromBase)
	return model
end

local function fallbackTrapPad(frame: CFrame): Part
	local pad = Instance.new("Part")
	pad.Size = Vector3.new(4, 0.3, 4)
	pad.CFrame = frame * CFrame.new(0, pad.Size.Y / 2, 0)
	pad.Color = Color3.fromRGB(190, 118, 70)
	pad.Anchored = true
	pad.CanCollide = false
	pad.CanTouch = false
	pad.CanQuery = false

	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(100, 24)
	gui.StudsOffset = Vector3.new(0, 0.6, 0)
	gui.MaxDistance = 60
	gui.Parent = pad

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.Text = "TAPIOCA TRAP"
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0
	label.TextScaled = true
	label.Parent = gui
	return pad
end

local function removeTrap(player: Player, trap: Trap)
	traps[player] = nil
	trap.visual:Destroy()
end

local function warnTrapPlacement(player: Player, now: number, message: string)
	local last = lastTrapWarning[player]
	if last and now - last < TRAP_WARNING_INTERVAL then
		return
	end
	lastTrapWarning[player] = now
	playerState.sendToast(player, message, "warning")
end

local function updateTrapTool(player: Player, equipped: EquippedTool, charges: number)
	if charges == 0 then
		tools[player] = nil
		equipped.tool:Destroy()
	else
		equipped.tool.Name = "Tapioca Trap x" .. charges
	end
end

local function placeTrap(player: Player, tool: Tool)
	local state = playerState.getState(player)
	local root = playerState.getLivingRoot(player)
	local equipped = tools[player]
	if not state or state.trapCharges <= 0 or not root or not playerState.isReady(player) then
		return
	end
	if not equipped or equipped.tool ~= tool or tool.Parent ~= player.Character then
		return
	end
	local now = os.clock()
	local last = lastPlaced[player]
	local active = traps[player]
	if active and now < active.expiresAt then
		warnTrapPlacement(player, now, "Your Tapioca Trap is still active.")
		return
	end
	if last and now - last < TRAP_COOLDOWN then
		warnTrapPlacement(player, now, "Your Tapioca Trap is recharging.")
		return
	end
	if active then
		removeTrap(player, active)
	end
	local position = root.Position
	if not playerState.isOnRunway(position.Z, playerState.getSafeZoneZ(map)) then
		warnTrapPlacement(player, now, "Tapioca Traps can only be placed on the runway.")
		return
	end
	local frame = getTrapFloor(position)
	if not frame then
		warnTrapPlacement(player, now, "Can't place a Tapioca Trap here.")
		return
	end

	local visual: Instance = cloneTrapPad(frame) or fallbackTrapPad(frame)
	visual.Name = TRAP_ID
	visual.Parent = activeTraps
	local trap: Trap = {
		visual = visual,
		position = frame.Position,
		armedAt = now + TRAP_ARM_SECONDS,
		expiresAt = now + TRAP_LIFETIME,
	}
	traps[player] = trap
	lastPlaced[player] = now
	state.trapCharges -= 1
	updateTrapTool(player, equipped, state.trapCharges)
	playerState.syncPlayer(player)
	task.delay(TRAP_LIFETIME, function()
		if traps[player] == trap then
			removeTrap(player, trap)
		end
	end)
end

function GearService.consumeTrapAt(position: Vector3, now: number): boolean
	local nearestOwner: Player?
	local nearestDistance = TRAP_RADIUS
	for owner, trap in traps do
		local offset = position - trap.position
		local distance = Vector3.new(offset.X, 0, offset.Z).Magnitude
		if now >= trap.armedAt and now < trap.expiresAt and distance <= nearestDistance then
			nearestOwner, nearestDistance = owner, distance
		end
	end
	if nearestOwner then
		removeTrap(nearestOwner, traps[nearestOwner])
		return true
	end
	return false
end

function GearService.onCharacterRemoving(player: Player, character: Model)
	local equipped = tools[player]
	if equipped and equipped.character == character then
		tools[player] = nil
		equipped.tool:Destroy()
	end
end

function GearService.giveTrap(player: Player, character: Model)
	if not playerState.isReady(player) then
		return
	end
	local backpack = player:FindFirstChildOfClass("Backpack") or player:WaitForChild("Backpack", 5)
	local state = playerState.getState(player)
	if not backpack or player.Character ~= character or not state or state.trapCharges <= 0 then
		return
	end
	local equipped = tools[player]
	if equipped then
		if equipped.character == character then
			updateTrapTool(player, equipped, state.trapCharges)
			return
		end
		GearService.onCharacterRemoving(player, equipped.character)
	end
	local template = trapToolTemplate()
	if not template or not template:IsA("Tool") or not template.Archivable then
		return
	end
	local tool = template:Clone()
	local handle = tool:FindFirstChild("Handle")
	tool.RequiresHandle = handle ~= nil and handle:IsA("BasePart")
	tool.CanBeDropped = false
	for _, instance in tool:GetDescendants() do
		if instance:IsA("BasePart") then
			instance.Anchored = false
			instance.CanCollide = false
			instance.Massless = true
		end
	end
	tool.Activated:Connect(function()
		placeTrap(player, tool)
	end)
	tool.Name = "Tapioca Trap x" .. state.trapCharges
	tools[player] = { character = character, tool = tool }
	tool.Parent = backpack
end

function GearService.buyGear(player: Player, payload: { [string]: unknown })
	local state = playerState.getState(player)
	local root = playerState.getLivingRoot(player)
	if not state or not playerState.isReady(player) or not root then
		return
	end
	local gearId = payload.gearId
	if gearId == TRAP_ID then
		local price = GearCatalog.getTrapChargePrice(state.unlockedZone)
		if playerState.isOnRunway(root.Position.Z, playerState.getSafeZoneZ(map)) then
			playerState.sendToast(player, "Return to the plaza to buy trap charges.", "warning")
		elseif state.trapCharges >= GearCatalog.TrapChargeCap then
			playerState.sendToast(player, "Your Tapioca Trap charges are full.", "warning")
		elseif state.cash < price then
			playerState.sendToast(player, "You need " .. price .. " cash to buy a trap charge.", "warning")
		else
			state.cash, state.trapCharges = state.cash - price, state.trapCharges + 1
			playerState.sendToast(player, "Trap charge purchased!", "success")
			playerState.syncPlayer(player)
			local character = player.Character
			if character then
				GearService.giveTrap(player, character)
			end
		end
		return
	end
	local shoe = getShoe(gearId)
	if not shoe then
		playerState.sendToast(player, "Choose gear to buy.", "warning")
	elseif state.ownedGear[shoe.id] then
		playerState.sendToast(player, "You already own those shoes.", "warning")
	elseif playerState.isOnRunway(root.Position.Z, playerState.getSafeZoneZ(map)) then
		playerState.sendToast(player, "Return to the plaza to buy shoes.", "warning")
	elseif state.rebirthLevel < shoe.requiredRebirth then
		playerState.sendToast(
			player,
			"Reach Rebirth " .. shoe.requiredRebirth .. " to unlock " .. shoe.name .. "!",
			"warning"
		)
	elseif state.cash < shoe.price then
		playerState.sendToast(player, "You need " .. shoe.price .. " cash to buy those shoes.", "warning")
	else
		state.cash -= shoe.price
		state.ownedGear[shoe.id] = true
		playerState.sendToast(player, "Shoes purchased!", "success")
		playerState.syncPlayer(player)
	end
end

function GearService.removePlayer(player: Player)
	local equipped = tools[player]
	if equipped then
		GearService.onCharacterRemoving(player, equipped.character)
	end
	local trap = traps[player]
	if trap then
		removeTrap(player, trap)
	end
	lastPlaced[player] = nil
	lastTrapWarning[player] = nil
end

return GearService
