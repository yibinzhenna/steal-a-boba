--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local CafeCatalog = require(ReplicatedStorage.Shared.CafeCatalog)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local AssetFallback = require(script.Parent.AssetFallback)

local function ensureFolder(parent: Instance, name: string): Folder?
	local existing = parent:FindFirstChild(name)
	if existing then
		if existing:IsA("Folder") then
			return existing
		end
		warn("Expected a Folder at " .. existing:GetFullName())
		return nil
	end

	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

local remotes = Remotes.ensureRemotes()
local runtime = ensureFolder(Workspace, "Runtime")
local activeBobas = runtime and ensureFolder(runtime, "ActiveBobas")
local activeBaristas = runtime and ensureFolder(runtime, "ActiveBaristas")

AssetFallback.ensureAssets()

local PlayerState = require(script.Parent.PlayerStateService)
local DataService = require(script.Parent.DataService)
local Base = require(script.Parent.BaseService)
local CoinWalls = require(script.Parent.CoinWallService)
local Runway = require(script.Parent.RunwayService)
local Baristas = require(script.Parent.BaristaAIService)
local Gear = require(script.Parent.GearService)
local ShoeVisuals = require(script.Parent.ShoeVisuals)
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)

local function getRemote(name: string): RemoteEvent
	local remote = remotes:FindFirstChild(name)
	assert(remote and remote:IsA("RemoteEvent"), "Expected RemoteEvent " .. name)
	return remote
end

assert(runtime and activeBobas and activeBaristas, "Expected runtime folders")
local placedBobas = assert(ensureFolder(runtime, "PlacedBobas"))
local activeTraps = assert(ensureFolder(runtime, "ActiveTraps"))
local map = assert(Workspace:FindFirstChild("Map"))
local assets = assert(ReplicatedStorage:FindFirstChild("Assets"))

PlayerState.init(Catalog, getRemote("StateSync"), getRemote("Toast"))
CoinWalls.init(Catalog, PlayerState, map)
Base.init(Catalog, PlayerState, Runway, map, placedBobas)
Runway.init(Catalog, PlayerState, map, assets, activeBobas, getRemote("EffectRevealed"))
Gear.init(PlayerState, map, assets, activeTraps, Runway.getTrapFloor)
local swingAtBarista, setBaristaWakingCue =
	Baristas.init(Catalog, PlayerState, Runway, map, assets, activeBaristas, Gear.consumeTrapAt)
Runway.setBaristaSwing(swingAtBarista)
Runway.setBaristaWakingCue(setBaristaWakingCue)
local data = DataService.new({ freezePlayer = PlayerState.freezePlayer })
if game.BindToClose then
	game:BindToClose(data.onBindToClose)
end

local connections: { [Player]: { RBXScriptConnection } } = {}
local requests: { [Player]: { [string]: number } } = {}

local function addPlayer(player: Player)
	if PlayerState.getState(player) or not table.find(Players:GetPlayers(), player) then
		return
	end
	local state = PlayerState.addPlayer(player, true)
	Base.assignPlayer(player, state)

	local function characterAdded(character: Model)
		ShoeVisuals.onCharacterAdded(player, character)
		task.spawn(Runway.onCharacterAdded, player, character)
		task.spawn(Gear.giveTrap, player, character)
		task.spawn(function()
			character:WaitForChild("HumanoidRootPart", 5)
			if player.Character == character and PlayerState.getState(player) then
				Base.spawnCharacter(player, character)
				PlayerState.applyWalkSpeed(player)
			end
		end)
	end

	connections[player] = {
		player.CharacterAdded:Connect(characterAdded),
		player.CharacterRemoving:Connect(function(character)
			ShoeVisuals.onCharacterRemoving(player, character)
			Runway.onCharacterRemoving(player, character)
			Gear.onCharacterRemoving(player, character)
		end),
	}
	if player.Character then
		characterAdded(player.Character)
	end
	PlayerState.syncPlayer(player)
	task.spawn(function()
		if PlayerState.getState(player) ~= state then
			return
		end
		local loaded = data.loadPlayer(player, state)
		if PlayerState.getState(player) ~= state or data.isShuttingDown() then
			return
		end
		if loaded then
			Base.restorePedestals(player)
			PlayerState.applyWalkSpeed(player)
		else
			local session = data.getSession(player)
			if not session or not session.saveDisabled then
				return
			end
			PlayerState.sendToast(player, "Couldn't load your save. Progress won't be saved this session.", "warning")
		end
		PlayerState.finishLoading(player)
		PlayerState.syncPlayer(player)
		ShoeVisuals.refresh(player)
		if player.Character then
			Gear.giveTrap(player, player.Character)
		end
	end)
end

local function removePlayer(player: Player)
	local state = PlayerState.getState(player)
	if not state then
		return
	end
	data.onPlayerRemoving(player)
	local playerConnections = connections[player]
	if playerConnections then
		for _, connection in playerConnections do
			connection:Disconnect()
		end
	end
	connections[player] = nil
	requests[player] = nil
	CoinWalls.removePlayer(player)
	Runway.removePlayer(player)
	Gear.removePlayer(player)
	ShoeVisuals.removePlayer(player)
	Base.removePlayer(player, state)
	PlayerState.removePlayer(player)
end

Players.PlayerAdded:Connect(addPlayer)
Players.PlayerRemoving:Connect(removePlayer)
for _, player in Players:GetPlayers() do
	addPlayer(player)
end

local function allowRequest(player: Player, name: string): boolean
	if not PlayerState.isReady(player) then
		return false
	end
	local now = os.clock()
	local times = requests[player] or {}
	requests[player] = times
	local last = times[name]
	if last and now - last < 0.15 then
		return false
	end
	times[name] = now
	return true
end

local function connectAction(name: string, action: (Player) -> ())
	getRemote(name).OnServerEvent:Connect(function(player: Player, ...: unknown)
		if select("#", ...) == 0 and allowRequest(player, name) then
			action(player)
		end
	end)
end

getRemote("GrabBoba").OnServerEvent:Connect(function(player: Player, payload: unknown, ...: unknown)
	if select("#", ...) ~= 0 then
		return
	end
	if typeof(payload) == "Instance" or (typeof(payload) == "string" and #payload <= 32) then
		if allowRequest(player, "GrabBoba") then
			Runway.grab(player, payload)
		end
	end
end)
getRemote("DepositBoba").OnServerEvent:Connect(function(player: Player, ...: unknown)
	if not allowRequest(player, "DepositBoba") then
		return
	end
	local count = select("#", ...)
	local slotIndex = ...
	if count == 0 then
		Base.deposit(player)
	elseif count == 1 and typeof(slotIndex) == "number" then
		Base.deposit(player, slotIndex)
	else
		PlayerState.sendToast(player, "Choose a pedestal from 1 to " .. CafeCatalog.MaxSlots .. ".", "warning")
	end
end)
local function connectTableAction(name: string, action: (Player, { [string]: unknown }) -> ())
	getRemote(name).OnServerEvent:Connect(function(player: Player, ...: unknown)
		if not allowRequest(player, name) then
			return
		end
		local payload = ...
		if select("#", ...) == 1 and typeof(payload) == "table" then
			action(player, payload :: { [string]: unknown })
		else
			PlayerState.sendToast(player, "That request didn't work. Try again!", "warning")
		end
	end)
end

connectTableAction("SellBoba", Base.sellBoba)
connectTableAction("StoreBoba", Base.storeBoba)
connectTableAction("EquipBoba", Base.equipBoba)
connectTableAction("SwapBoba", Base.swapBoba)
connectTableAction("EquipBest", Base.equipBest)
connectTableAction("SellStoredBoba", Base.sellStoredBoba)
connectTableAction("ShakeBobas", Base.shakeBobas)
connectTableAction("BuyGear", Gear.buyGear)
connectTableAction("UnlockZone", CoinWalls.unlockZone)
connectTableAction("UnlockSlot", Base.unlockSlot)
connectTableAction("BuySecondFloor", Base.buySecondFloor)
connectTableAction("BuyDecoration", Base.buyDecoration)
connectTableAction("SetDecorationDisplayed", Base.setDecorationDisplayed)
connectTableAction("EquipGear", Gear.equipGear)
connectTableAction("UpdateSetting", function(player, payload)
	local key, value = payload.key, payload.value
	if (key ~= "gearVisible" and key ~= "cameraShake") or type(value) ~= "boolean" then
		return
	end
	for field in payload do
		if field ~= "key" and field ~= "value" then
			return
		end
	end
	local state = PlayerState.getState(player)
	if state then
		state.settings[key] = value
		ShoeVisuals.refresh(player)
		PlayerState.syncPlayer(player)
	end
end)
connectAction("DropBoba", function(player)
	Runway.dropCarriedBoba(player, "manual")
end)
connectAction("CollectCash", Base.collectCash)
connectAction("UpgradeSpeed", Base.upgradeSpeed)
connectAction("Rebirth", Base.rebirth)

print("Steal a Boba server ready")
