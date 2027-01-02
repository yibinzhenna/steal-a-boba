--!strict

-- Lune resolves its built-in packages at runtime.
local loadLunePackage: (string) -> any = require :: any
local fs = loadLunePackage("@lune/fs")
local luau = loadLunePackage("@lune/luau")
local roblox = loadLunePackage("@lune/roblox")

local services = {
	"PlayerStateService",
	"DataService",
	"CodeCatalog",
	"BaseService",
	"CoinWallService",
	"RunwayService",
	"EventService",
	"BaristaAIService",
	"BaristaDash",
	"BaristaThrow",
	"GearService",
	"ShoeVisuals",
}
local scanned = { "src/server/Bootstrap.server.luau", "tools/verify/gameplay_check.luau" }
assert(fs.isFile("src/server/AssetFallback.luau"), "Missing AssetFallback module")
for _, name in services do
	table.insert(scanned, "src/server/" .. name .. ".luau")
end

for _, path in scanned do
	local source = fs.readFile(path)
	assert(string.sub(source, 1, 9) == "--!strict", path .. " must use strict mode")
	for _, banned in
		{
			"Market" .. "placeService",
			"PromptProduct" .. "Purchase",
			"PromptGame" .. "PassPurchase",
			"rbxasset" .. "id://",
		}
	do
		assert(not string.find(string.lower(source), string.lower(banned), 1, true), path .. " contains " .. banned)
	end
end

local function compileSources(dir: string): number
	local count = 0
	for _, name in fs.readDir(dir) do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			count += compileSources(path)
		elseif string.match(name, "%.luau$") then
			luau.compile(fs.readFile(path))
			count += 1
		end
	end
	return count
end

local compiled = compileSources("src")
local catalog = luau.load(fs.readFile("src/shared/BobaCatalog.luau"), {
	environment = { Color3 = roblox.Color3 },
})()

local persistence: any = { weatherRandom = { value = 0.99, calls = 0 } }
persistence.cafeCatalog = luau.load(fs.readFile("src/shared/CafeCatalog.luau"))()
persistence.eventCatalog = luau.load(fs.readFile("src/shared/EventCatalog.luau"), {
	environment = { Color3 = roblox.Color3 },
})()
function persistence.weatherRng(): number
	persistence.weatherRandom.calls += 1
	return persistence.weatherRandom.value
end

-- Lune supplies the Instance hierarchy and Roblox value types. Mock engine signals,
-- scheduling, and pivots to run the real service entry points without physics.
local function signal()
	local listeners: { (...any) -> () } = {}
	return {
		ListenerCount = function(_self: any): number
			return #listeners
		end,
		Connect = function(_self: any, listener: (...any) -> ())
			table.insert(listeners, listener)
			return {
				Disconnect = function()
					local index = table.find(listeners, listener)
					if index then
						table.remove(listeners, index)
					end
				end,
			}
		end,
		Fire = function(_self: any, ...: any)
			for _, listener in listeners do
				listener(...)
			end
		end,
	}
end

local function newInstanceSignal()
	local events: { [any]: any } = {}
	return function(instance: any)
		local event = events[instance]
		if not event then
			event = signal()
			events[instance] = event
		end
		return event
	end
end

local instanceSignal = newInstanceSignal()
roblox.implementProperty("BasePart", "Touched", instanceSignal)
roblox.implementProperty("Instance", "ChildAdded", newInstanceSignal())
roblox.implementProperty("Instance", "ChildRemoved", newInstanceSignal())
roblox.implementProperty("ProximityPrompt", "Triggered", instanceSignal)
roblox.implementProperty("ProximityPrompt", "PromptButtonHoldBegan", newInstanceSignal())
roblox.implementProperty("ProximityPrompt", "PromptButtonHoldEnded", newInstanceSignal())
roblox.implementProperty("Tool", "Activated", instanceSignal)
roblox.implementProperty("Humanoid", "Died", instanceSignal)
roblox.implementProperty("Player", "CharacterAdded", instanceSignal)
roblox.implementProperty("Player", "CharacterRemoving", newInstanceSignal())
roblox.implementProperty("Player", "CharacterAppearanceLoaded", newInstanceSignal())
roblox.implementProperty("RemoteEvent", "OnServerEvent", instanceSignal)
persistence.kicks = {}
roblox.implementMethod("Player", "Kick", function(player: any, message: string)
	persistence.kicks[player] = message
end)
persistence.poseTracks = {}
roblox.implementMethod("Animator", "LoadAnimation", function(animator: any, animation: any)
	assert(not animation:GetAttribute("FailLoad"), "Unable to load pose")
	local track = { Animation = animation, IsPlaying = false, Looped = false, PlayCount = 0, Destroyed = false }
	function track:Play()
		self.IsPlaying = true
		self.PlayCount += 1
	end
	function track:Stop()
		self.IsPlaying = false
	end
	function track:Destroy()
		assert(not self.IsPlaying, "The pose must stop before destruction")
		self.Destroyed = true
	end
	persistence.poseTracks[animator.Parent] = track
	return track
end)
function persistence.reparentTool(tool: any, container: any)
	local previous = tool.Parent
	tool.Parent = container
	if previous then
		previous.ChildRemoved:Fire(tool)
	end
	container.ChildAdded:Fire(tool)
end
roblox.implementMethod("Instance", "WaitForChild", function(instance: Instance, name: string)
	return instance:FindFirstChild(name)
end)
roblox.implementMethod("BasePart", "CanSetNetworkOwnership", function()
	return false
end)
roblox.implementMethod("Humanoid", "MoveTo", function(humanoid: Humanoid, position: Vector3)
	humanoid:SetAttribute("MoveTarget", position)
end)
roblox.implementMethod("Humanoid", "ChangeState", function(humanoid: Humanoid, state: Enum.HumanoidStateType)
	humanoid:SetAttribute("LastState", state.Name)
end)
roblox.implementMethod("Model", "GetPivot", function(model: Model)
	return if model.PrimaryPart then model.PrimaryPart.CFrame * model.PrimaryPart.PivotOffset else model.WorldPivot
end)
roblox.implementMethod("Model", "GetBoundingBox", function(model: Model)
	local frame = if model.PrimaryPart then model.PrimaryPart.CFrame else roblox.CFrame.identity
	local low = roblox.Vector3.new(math.huge, math.huge, math.huge)
	local high = -low
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			for _, x in { -0.5, 0.5 } do
				for _, y in { -0.5, 0.5 } do
					for _, z in { -0.5, 0.5 } do
						local corner = part.CFrame * (part.Size * roblox.Vector3.new(x, y, z))
						local point = frame:PointToObjectSpace(corner)
						low = roblox.Vector3.new(
							math.min(low.X, point.X),
							math.min(low.Y, point.Y),
							math.min(low.Z, point.Z)
						)
						high = roblox.Vector3.new(
							math.max(high.X, point.X),
							math.max(high.Y, point.Y),
							math.max(high.Z, point.Z)
						)
					end
				end
			end
		end
	end
	return frame * roblox.CFrame.new((low + high) / 2), high - low
end)
roblox.implementMethod("Model", "PivotTo", function(model: Model, frame: CFrame)
	local offset = frame * model:GetPivot():Inverse()
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CFrame = offset * part.CFrame
			part.Position = part.CFrame.Position
		end
	end
	if not model.PrimaryPart then
		model.WorldPivot = frame
	end
end)

local clock = 100
local background: { thread } = {}
local players: { any } = {}
local heartbeat = signal()
local playerService = {
	PlayerAdded = signal(),
	PlayerRemoving = signal(),
	GetPlayers = function()
		return players
	end,
	GetPlayerFromCharacter = function(_self: any, character: any)
		for _, player in players do
			if player.Character == character then
				return player
			end
		end
		return nil
	end,
}
local emitted: { [any]: number } = {}
roblox.implementMethod("ParticleEmitter", "Emit", function(emitter: any, count: number)
	assert(not emitter:GetAttribute("MissingEmit"), "Emit unavailable")
	emitted[emitter] = count
end)
local cleanup: { [any]: number } = {}
local delayed: { { at: number, callback: () -> () } } = {}
local engine: { [string]: any } = {
	Players = playerService,
	RunService = { Heartbeat = heartbeat },
	Debris = {
		AddItem = function(_self: any, instance: any, seconds: number)
			cleanup[instance] = clock + seconds
		end,
	},
}
persistence.levels = luau.load(fs.readFile("src/shared/BobaLevels.luau"))()
local env = {
	script = { Parent = { PlayerStateService = "PlayerStateService", CafeVisuals = "CafeVisuals" } },
	require = (function()
		local gear = luau.load(fs.readFile("src/shared/GearCatalog.luau"))()
		return function(module: any): any
			if module.Name == "GearCatalog" then
				return gear
			elseif module == "PlayerStateService" then
				return persistence.stateModule
			elseif module == "CafeVisuals" then
				return persistence.cafeVisuals
			elseif module.Name == "CafeCatalog" then
				return persistence.cafeCatalog
			elseif module.Name == "BobaLevels" then
				return persistence.levels
			elseif module.Name == "EventCatalog" then
				return persistence.eventCatalog
			end
			return catalog
		end
	end)(),
	game = {
		GetService = function(_self: any, name: string)
			return engine[name]
		end,
	},
	task = {
		spawn = function(callback: (...any) -> (), ...: any)
			local thread = coroutine.create(callback)
			table.insert(background, thread)
			local ok, failure = coroutine.resume(thread, ...)
			assert(ok, failure)
		end,
		wait = coroutine.yield,
		delay = function(seconds: number, callback: () -> ())
			table.insert(delayed, { at = clock + seconds, callback = callback })
		end,
	},
	os = {
		clock = function()
			return clock
		end,
	},
	Instance = roblox.Instance,
	Enum = roblox.Enum,
	CFrame = roblox.CFrame,
	Vector3 = roblox.Vector3,
	Color3 = roblox.Color3,
	UDim2 = roblox.UDim2,
}

local function tick(seconds: number)
	clock += seconds
	for instance, at in cleanup do
		if clock >= at then
			instance:Destroy()
			cleanup[instance] = nil
		end
	end
	for index = #delayed, 1, -1 do
		if clock >= delayed[index].at then
			table.remove(delayed, index).callback()
		end
	end
	for _, thread in table.clone(background) do
		if coroutine.status(thread) ~= "dead" then
			local ok, failure = coroutine.resume(thread)
			assert(ok, failure)
		end
	end
	for index = #background, 1, -1 do
		if coroutine.status(background[index]) == "dead" then
			table.remove(background, index)
		end
	end
end

local function loadService(name: string, serviceEnv: any?): any
	local environment = serviceEnv or env
	if name == "BaristaAIService" then
		environment = table.clone(environment)
		environment.script = { Parent = { BaristaDash = "BaristaDash", BaristaThrow = "BaristaThrow" } }
		local loadModule = environment.require
		environment.require = function(module: any)
			if module == "BaristaDash" or module == "BaristaThrow" then
				return loadService(module, serviceEnv)
			end
			return loadModule(module)
		end
	end
	return luau.load(fs.readFile("src/server/" .. name .. ".luau"), { environment = environment })()
end

local function make(class: string, name: string, parent: any?): any
	local instance = roblox.Instance.new(class)
	if instance:IsA("Model") then
		instance.WorldPivot = roblox.CFrame.identity
	end
	instance.Name = name
	instance.Parent = parent
	return instance
end

local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame
local function cframesMatch(actual: CFrame, expected: CFrame): boolean
	local actualComponents = { actual:GetComponents() }
	local expectedComponents = { expected:GetComponents() }
	for index, component in actualComponents do
		if math.abs(component - expectedComponents[index]) > 0.0001 then
			return false
		end
	end
	return true
end

local function part(name: string, parent: any, x: number, y: number, z: number): any
	local instance = make("Part", name, parent)
	instance.CFrame = CFrame.new(x, y, z)
	instance.Position = instance.CFrame.Position
	instance.Size = Vector3.new(2, 1, 2)
	instance.Anchored = true
	instance.AssemblyLinearVelocity = Vector3.zero
	return instance
end

engine.Workspace = make("Folder", "Workspace")
engine.ReplicatedStorage = make("Folder", "ReplicatedStorage")
make("ModuleScript", "GearCatalog", make("Folder", "Shared", engine.ReplicatedStorage))
make("ModuleScript", "EventCatalog", engine.ReplicatedStorage.Shared)
make("ModuleScript", "BobaLevels", engine.ReplicatedStorage.Shared)
make("ModuleScript", "CafeCatalog", engine.ReplicatedStorage.Shared)
make("ModuleScript", "BobaCatalog", engine.ReplicatedStorage.Shared)
persistence.cafeVisuals = loadService("CafeVisuals")
persistence.Events = loadService("EventService")
do
	local coinWallEnv: any = table.clone(env)
	function persistence.requestClock(): number
		return clock + (persistence.coinWallElapsed or 0)
	end
	coinWallEnv.os = { clock = persistence.requestClock }
	persistence.coinWalls = loadService("CoinWallService", coinWallEnv)
end
local State = loadService("PlayerStateService")
persistence.stateModule = State
function persistence.pedestal(state: any, boba: any): any
	boba.uid = State.allocateBobaUid(state)
	boba.xp = boba.xp or 0
	return boba
end
local Base = loadService("BaseService")
local Runway: any
do
	local runwayEnv: any = table.clone(env)
	runwayEnv.math = table.clone(math)
	runwayEnv.math.random = function()
		return persistence.spawnRoll or math.random()
	end
	-- Keep the original rotation fixture for legacy scenarios driven by the shared clock.
	local rotationEntries =
		{ persistence.eventCatalog.getEvent("SodaShower"), persistence.eventCatalog.getEvent("SnowDay") }
	function persistence.enableFullRotation()
		for index, entry in persistence.eventCatalog.Events do
			rotationEntries[index] = entry
		end
	end
	local eventModule = {
		Tuning = persistence.Events.Tuning,
		new = function(getCycle: any, onChanged: any, rng: any)
			return persistence.Events.new(getCycle, onChanged, rng, rotationEntries)
		end,
	}
	runwayEnv.script = { Parent = { EventService = eventModule, CoinWallService = persistence.coinWalls } }
	runwayEnv.require = function(module: any)
		return if module == eventModule or module == persistence.coinWalls then module else env.require(module)
	end
	Runway = loadService("RunwayService", runwayEnv)
end
local Barista = loadService("BaristaAIService")
local map = make("Folder", "Map", engine.Workspace)
local runtime = make("Folder", "Runtime", engine.Workspace)
local activeBobas = make("Folder", "ActiveBobas", runtime)
local activeBaristas = make("Folder", "ActiveBaristas", runtime)
local placedBobas = make("Folder", "PlacedBobas", runtime)
local boundary = 10
local safeZone = make("Folder", "SafeZone", map)
local line = part("SafeZoneLine", safeZone, 0, 0, boundary - 1)
line:SetAttribute("SafeZoneZ", boundary)
local bases = make("Folder", "Bases", map)
for index = 1, 6 do
	local base = make("Model", "Base_" .. index, bases)
	base.WorldPivot = CFrame.new(index * 26, 0, -42)
	part("SpawnPoint", base, index * 26, 0, -40)
	part("CollectZone", base, index * 26, 0, -36)
	local pedestals = make("Folder", "Pedestals", base)
	for slot = 1, 10 do
		local pedestal = make("Folder", "Pedestal_" .. slot, pedestals)
		local anchor = part("SlotAnchor", pedestal, index * 26 + slot, 1, -42)
		anchor.Size = Vector3.new(2, 3, 2)
		anchor.CFrame *= CFrame.Angles(math.rad(15), math.rad(30), 0)
	end
end

bases.Base_4.Pedestals.Pedestal_2.SlotAnchor:Destroy()
bases.Base_6.CollectZone:Destroy()
do
	local leftover = make("Model", "Base_7", bases)
	part("CollectZone", leftover, 7 * 26, 0, -36)
	local pedestal = make("Folder", "Pedestal_1", make("Folder", "Pedestals", leftover))
	part("SlotAnchor", pedestal, 7 * 26 + 1, 1, -42)
	make("TextLabel", "OwnerLabel", leftover).Text = "OPEN CAFE"
end

local studioPlacePrompt = make("ProximityPrompt", "PlacePrompt", bases.Base_1.Pedestals.Pedestal_5.SlotAnchor)
make("Attachment", "PromptPoint", bases.Base_1.Pedestals.Pedestal_10.SlotAnchor)
local studioPendingSign = make("BillboardGui", "PendingCashSign", bases.Base_2.CollectZone)
local ownerLabel = make("TextLabel", "OwnerLabel", make("SurfaceGui", "StudioSign", bases.Base_2))
ownerLabel.Text = "OPEN CAFE"
local fallbackLabel = make("TextLabel", "Text", make("BillboardGui", "Label", part("OwnerSign", bases.Base_3, 0, 0, 0)))
local ownerButton = make("TextButton", "OwnerLabel", bases.Base_4)
local assets = make("Folder", "Assets", engine.ReplicatedStorage)
local bobas = make("Folder", "Bobas", assets)
for _, boba in catalog.Bobas do
	local model = make("Model", boba.assetName, bobas)
	local cup = part("Cup", model, 0, 0, 0)
	cup.CanCollide = false
	cup.CanQuery = false
	cup.PivotOffset = roblox.CFrame.new(0, -cup.Size.Y / 2, 0)
	model.PrimaryPart = cup
	part("Straw", model, 0, 1, 0)
end
local tools = make("Folder", "Tools", assets)
local bat = make("Tool", "BobaStrawBat", tools)
part("Handle", bat, 0, 0, 0)
part("Handle", make("Tool", "TapiocaTrap", tools), 0, 0, 0)

local runwayMap = make("Folder", "Runway", map)
local rushSign = make("Model", "RushHourSign", map)
local countdownLabel =
	make("TextLabel", "CountdownLabel", make("SurfaceGui", "SurfaceGui", part("Board", rushSign, 0, 0, 0)))
local baristaAssets = make("Folder", "Baristas", assets)
for _, zone in catalog.Zones do
	local area = make("Folder", zone.id, runwayMap)
	local centerZ = boundary + (zone.index - 0.5) * 48
	local floor = part("Floor", area, 0, -0.5, centerZ)
	floor.Size = Vector3.new(42, 1, 48)
	local pads = make("Folder", "SpawnPads", area)
	part("Pad_1", pads, 0, 0, centerZ)
	part("Pad_2", pads, 10, 0, centerZ)
	local waypoints = make("Folder", "PatrolWaypoints", area)
	part("WP_2", waypoints, -10, 0, centerZ)
	part("WP_1", waypoints, 0, 0, centerZ)

	if zone.index ~= 2 then
		local speedSign = make("Model", "SpeedSign", area)
		local board = if zone.index == 4 then make("Folder", "Board", speedSign) else part("Board", speedSign, 0, 0, 0)
		local surface = make("SurfaceGui", "SurfaceGui", board)
		local label = make(if zone.index == 3 then "TextButton" else "TextLabel", "SpeedLabel", surface)
		label.Text = "Studio default"
	end

	local template = make("Model", zone.id, baristaAssets)
	template.PrimaryPart = part("HumanoidRootPart", template, 0, 0, 0)
	if zone.index == 1 then
		part("Head", template, 0, 2, 0)
		make("Motor6D", "LeftHip", template.PrimaryPart)
	else
		template:SetAttribute("Fallback", true)
	end
	template:SetAttribute("WalkSpeed", 99)
	make("Humanoid", "Humanoid", template).WalkSpeed = 99
end

persistence.walls = {}
for index, startZ in { [2] = 96, [3] = 208, [4] = 336, [5] = 480 } do
	local wall = make("Model", "CoinWall", runwayMap[catalog.Zones[index].id])
	local barrier = part("Barrier", wall, 0, 13.35, startZ + 7 + 2.75)
	barrier.Size = Vector3.new(72 + 8 * index, 26.7, 5.5)
	barrier.Transparency = 1
	barrier.CanCollide = false
	barrier.CanTouch = false
	barrier.CanQuery = false
	wall.PrimaryPart = barrier
	local visual = part("Visual", wall, 0, 13.35, startZ + 7)
	visual.Transparency = 1
	visual.CanCollide = false
	visual:SetAttribute("ShownTransparency", 0)
	local gui = make("SurfaceGui", "SurfaceGui", part("PriceBoard", wall, 0, 13.35, startZ + 7))
	gui.Enabled = false
	make("TextLabel", "PriceLabel", gui).Text = "True??"
	persistence.walls[index] = wall
end

local updates: { [any]: any } = {}
local toasts: { [any]: string } = {}
local toastCounts: { [any]: number } = {}
local codeResults: { [any]: any } = {}
local effectReveals: { [any]: { any } } = {}
roblox.implementMethod("RemoteEvent", "FireClient", function(remote: any, player: any, payload: any, ...: any)
	if remote.Name == "StateSync" then
		updates[player] = payload
		if persistence.observeSync then
			persistence.observeSync(player, payload)
		end
	elseif remote.Name == "Toast" then
		assert(not string.find(payload, "Barista", 1, true), "Player-facing text must use Bobarista")
		toasts[player] = payload
		toastCounts[player] = (toastCounts[player] or 0) + 1
		player:SetAttribute("ToastKind", ...)
	elseif remote.Name == "RedeemCode" then
		assert(select("#", ...) == 0, "RedeemCode sends only its result")
		codeResults[player] = payload
	elseif remote.Name == "EffectRevealed" then
		assert(select("#", ...) == 0, "EffectRevealed sends only its payload")
		local reveals = effectReveals[player] or {}
		effectReveals[player] = reveals
		table.insert(reveals, { payload = payload, carrying = updates[player].carrying })
	end
end)

function persistence.loadModule(dataGame: any?, log: ((string) -> ())?): any
	local dataEnv: any = table.clone(env)
	dataEnv.game = dataGame or env.game
	dataEnv.print = log or print
	dataEnv.os = {
		time = function()
			return math.floor(clock)
		end,
	}
	return luau.load(fs.readFile("src/server/DataService.luau"), { environment = dataEnv })()
end

function persistence.fakeStore(records: { [string]: any }?): any
	return {
		records = records or {},
		calls = 0,
		GetAsync = function(self: any, key: string): any
			return self.records[key]
		end,
		UpdateAsync = function(self: any, key: string, transform: (any) -> any): any
			self.calls += 1
			if self.beforeUpdate then
				self.beforeUpdate(key, transform)
			end
			local result = transform(self.records[key])
			if result ~= nil then
				self.records[key] = result
			end
			if self.afterUpdate then
				self.afterUpdate(key)
			end
			return result
		end,
	}
end

local remotes: any
persistence.store = persistence.fakeStore()
do
	local remotesModule = luau.load(fs.readFile("src/shared/Remotes.luau"), { environment = env })()
	-- Expose modules through the storage hierarchy used by Bootstrap.
	local shared = engine.ReplicatedStorage.Shared
	local remotesScript = make("ModuleScript", "Remotes", shared)
	local catalogScript = make("ModuleScript", "BobaCatalog", shared)
	persistence.module = persistence.loadModule()
	local bootstrapEnv: any = table.clone(env)
	bootstrapEnv.os = { clock = persistence.requestClock }
	bootstrapEnv.game = table.clone(env.game)
	bootstrapEnv.game.BindToClose = function(_, callback: () -> ())
		persistence.close = callback
	end
	bootstrapEnv.script = {
		Parent = {
			AssetFallback = { ensureAssets = function() end },
			CodeCatalog = loadService("CodeCatalog"),
			PlayerStateService = State,
			DataService = {
				new = function(deps)
					deps.store = persistence.store
					deps.clock = function()
						return clock
					end
					deps.jobId = "bootstrap"
					return persistence.module.new(deps)
				end,
			},
			BaseService = Base,
			CoinWallService = persistence.coinWalls,
			RunwayService = setmetatable({
				init = function(bobaCatalog, state, worldMap, assetRoot, pickups, reveal)
					Runway.init(bobaCatalog, state, worldMap, assetRoot, pickups, reveal, {
						clock = function()
							return clock + (persistence.runwayClockOffset or 0)
						end,
						rng = persistence.weatherRng,
					})
				end,
			}, { __index = Runway }),
			BaristaAIService = Barista,
		},
	}
	local modules = {
		[remotesScript] = remotesModule,
		[catalogScript] = catalog,
	}
	bootstrapEnv.require = function(module: any)
		return modules[module] or (if typeof(module) == "Instance" then env.require(module) else module)
	end
	bootstrapEnv.script.Parent.ShoeVisuals = loadService("ShoeVisuals", bootstrapEnv)
	bootstrapEnv.script.Parent.GearService = loadService("GearService", bootstrapEnv)
	luau.load(fs.readFile("src/server/Bootstrap.server.luau"), { environment = bootstrapEnv })()
	remotes = engine.ReplicatedStorage.Remotes
end

local passed, rejected = 0, 0
local function expect(result: any, label: string)
	assert(result, label)
	passed += 1
end
local function reject(result: any, label: string)
	assert(not result, "Expected rejection: " .. label)
	rejected += 1
end

expect(countdownLabel.Text == "04:00", "Rush Hour sign directly under Map is initialized from the timer")

local function checkPlacePrompts(base: any, unlockedSlots: number)
	for slot = 1, 10 do
		local anchor = base.Pedestals["Pedestal_" .. slot]:FindFirstChild("SlotAnchor")
		if anchor then
			local host = anchor:FindFirstChild("PromptPoint") or anchor
			local prompt = host.PlacePrompt
			expect(
				#host:GetChildren() == (if slot <= 4 then 1 else 2)
					and anchor.CanQuery
					and prompt:IsA("ProximityPrompt")
					and prompt.ActionText == "Place"
					and prompt.ObjectText == "Pedestal " .. slot
					and prompt.HoldDuration == 0
					and prompt.MaxActivationDistance == 10
					and not prompt.RequiresLineOfSight
					and prompt.Enabled == (slot <= unlockedSlots),
				base.Name .. " slot " .. slot .. " has the configured PlacePrompt"
			)
		end
	end
end

for index = 1, 6 do
	checkPlacePrompts(bases["Base_" .. index], 0)
end
expect(studioPlacePrompt.Triggered:ListenerCount() == 1, "The Studio PlacePrompt is reused and wired once")
expect(
	bases.Base_1.Pedestals.Pedestal_10.SlotAnchor.PromptPoint.UnlockPrompt:IsA("ProximityPrompt"),
	"UnlockPrompt uses the slot's PromptPoint when it exists"
)

local function carriedTools(player: any): { any }
	local result = {}
	for _, container in { player.Character, player.Backpack } do
		for _, child in container:GetChildren() do
			if child:IsA("Tool") and child:GetAttribute("CarriedBobaTool") == true then
				table.insert(result, child)
			end
		end
	end
	return result
end

function persistence.checkCarryCup(player: any, model: any, handle: any)
	local carrying = State.getState(player).carrying
	local boba = catalog.getBoba(carrying.bobaId)
	expect(
		handle:IsA("BasePart")
			and (handle.Size - Vector3.new(0.6, 0.6, 0.6)).Magnitude < 0.001
			and handle.Transparency == 1
			and not handle.Anchored
			and not handle.CanCollide
			and not handle.CanTouch
			and not handle.CanQuery
			and handle.Massless,
		"Carried Boba Handle is invisible, massless and noninteractive"
	)
	local template = bobas[boba.assetName]
	expect(cframesMatch(model:GetPivot(), handle.CFrame), "The bottom-center cup pivot rests at the Handle")
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part.Parent == model then
			local original = template[part.Name]
			local offset = template:GetPivot():ToObjectSpace(original.CFrame)
			local weld = part:FindFirstChildOfClass("WeldConstraint")
			expect(
				part.Size == original.Size * 0.5
					and cframesMatch(part.CFrame, handle.CFrame * (offset.Rotation + offset.Position * 0.5))
					and not part.Anchored
					and not part.CanCollide
					and not part.CanTouch
					and not part.CanQuery
					and part.Massless
					and weld
					and weld.Part0 == handle
					and weld.Part1 == part,
				"Each visual part is half-size and welded to the Handle"
			)
		end
	end
	reject(model:FindFirstChildWhichIsA("ProximityPrompt", true), "carried visual has no prompt")
end

local function checkCarriedTool(player: any): any
	local tools = carriedTools(player)
	local tool = tools[1]
	local carrying = State.getState(player).carrying
	local boba = catalog.getBoba(carrying.bobaId)
	local name = if carrying.mutation == "Normal" then boba.name else "[" .. carrying.mutation .. "] " .. boba.name
	if carrying.revealed and carrying.effect then
		name = carrying.effect .. " " .. name
	end
	expect(
		#tools == 1
			and tool.Parent == player.Character
			and tool.Name == name
			and tool:GetAttribute("BobaId") == carrying.bobaId
			and tool:GetAttribute("Mutation") == carrying.mutation
			and tool.RequiresHandle
			and not tool.CanBeDropped
			and not player.Character:FindFirstChild("HeldBoba"),
		"Safe-zone carry auto-equips exactly one named and tagged Boba Tool"
	)
	persistence.checkCarryCup(player, assert(tool:FindFirstChildOfClass("Model")), tool.Handle)
	return tool
end

function persistence.checkHeldBoba(player: any, hand: any?): any
	local character = player.Character
	local held = assert(character:FindFirstChild("HeldBoba"), "Expected an in-hand Boba")
	expect(held:IsA("Model") and next(held:GetAttributes()) == nil, "HeldBoba has a neutral name and no attributes")
	expect(#carriedTools(player) == 0, "In-hand carry has no Boba Tool in Character or Backpack")
	local weld = assert(held:FindFirstChildOfClass("WeldConstraint"))
	expect(
		weld.Part0 == (hand or character.HumanoidRootPart) and weld.Part1 == held.Handle,
		"HeldBoba is welded to the expected hand or root"
	)
	expect(held.Cup:IsA("Model"), "Held cup uses a neutral name")
	for _, instance in held:GetDescendants() do
		reject(
			instance:GetAttribute("BobaId") or instance:GetAttribute("Mutation"),
			"Held visual strips identity attributes"
		)
	end
	reject(held:FindFirstChildWhichIsA("BillboardGui", true), "HeldBoba has no billboard labels")
	reject(held:FindFirstChildWhichIsA("ProximityPrompt", true), "HeldBoba has no prompts")
	persistence.checkCarryCup(player, held.Cup, held.Handle)
	return held
end

function persistence.noCarryVisual(player: any): boolean
	return #carriedTools(player) == 0
		and not player.Character:FindFirstChild("HeldBoba")
		and not player.Backpack:FindFirstChild("HeldBoba")
end

local function checkGrabPrompt(pickup: any, holdTime: number?): any
	local prompt
	local count = 0
	for _, instance in pickup:GetDescendants() do
		if instance:IsA("ProximityPrompt") or instance.Name == "GrabPrompt" then
			prompt = instance
			count += 1
		end
	end
	expect(count == 1 and prompt:IsA("ProximityPrompt") and prompt.Name == "GrabPrompt", "Pickup has one GrabPrompt")
	local host = prompt.Parent
	expect(
		host:IsA("BasePart") and host.CanQuery and not host.CanCollide and not host.CanTouch,
		"GrabPrompt host is queryable, noncolliding and nontouchable"
	)
	expect(
		prompt.ActionText == "Grab"
			and prompt.ObjectText == catalog.getBoba(pickup:GetAttribute("BobaId")).name
			and prompt.Enabled
			and (holdTime == nil or prompt.HoldDuration == holdTime)
			and prompt.MaxActivationDistance == 12
			and not prompt.RequiresLineOfSight
			and prompt.GamepadKeyCode == roblox.Enum.KeyCode.ButtonX
			and prompt.KeyboardKeyCode == roblox.Enum.KeyCode.E,
		"GrabPrompt uses the catalog name and expected input settings"
	)
	return prompt
end

for _, pickup in activeBobas:GetChildren() do
	local boba = catalog.getBoba(pickup:GetAttribute("BobaId"))
	checkGrabPrompt(pickup, catalog.getGrabHoldTime(boba.rarity))
end

function persistence.grabPickup(who: any, pickup: any, instantPayload: any?)
	local prompt = assert(pickup:FindFirstChild("GrabPrompt", true))
	if prompt.HoldDuration > 0 then
		prompt.PromptButtonHoldBegan:Fire(who)
		clock += prompt.HoldDuration
		prompt.Triggered:Fire(who)
	else
		Runway.grab(who, instantPayload or pickup)
	end
end

local function makePlayer(index: number): any
	local player = make("Player", "Player_" .. index)
	local character = make("Model", player.Name)
	character.PrimaryPart = part("HumanoidRootPart", character, index * 26, 3, -40)
	part("Head", character, index * 26, 5, -40)
	make("Humanoid", "Humanoid", character).Health = 100
	make("Backpack", "Backpack", player)
	player.Character = character
	player.UserId = index
	player.DisplayName = "Cafe Owner " .. index
	table.insert(players, player)
	return player
end

do
	local walls = persistence.walls
	persistence.coinWallElapsed = 0
	local function poll(seconds: number)
		persistence.coinWallElapsed += seconds
		tick(0)
	end
	for index, price in { [2] = "$1.5K", [3] = "$9K", [4] = "$25K", [5] = "$55K" } do
		local wall = walls[index]
		local surface = wall.PriceBoard.SurfaceGui
		expect(
			wall:GetAttribute("ZoneIndex") == index
				and wall:GetAttribute("UnlockCost") == catalog.Zones[index].unlockCost
				and surface.PriceLabel.Text == price,
			"Coin wall exposes its zone, cost, and formatted price"
		)
		expect(
			not surface.Enabled
				and wall.Visual.Transparency == 1
				and wall.Visual:GetAttribute("ShownTransparency") == 0
				and not wall.Visual.CanCollide
				and wall.Barrier.Transparency == 1
				and not wall.Barrier.CanCollide
				and not wall.Barrier.CanTouch
				and not wall.Barrier.CanQuery,
			"Coin wall setup preserves Studio visibility and collision"
		)
	end

	local function leave(guest: any)
		playerService.PlayerRemoving:Fire(guest)
		table.remove(players, assert(table.find(players, guest)))
	end

	local guest = makePlayer(490)
	local root = guest.Character.PrimaryPart
	local barrier = walls[2].Barrier
	local function move(x: number, y: number, z: number)
		guest.Character:PivotTo(CFrame.new(x, y, z))
	end
	local function buy(index: number)
		persistence.coinWallElapsed += 0.16
		remotes.UnlockZone.OnServerEvent:Fire(guest, { zoneIndex = index })
	end

	persistence.store.records.player_490 = { cash = 100000 }
	local loading = true
	persistence.store.beforeUpdate = function()
		persistence.store.beforeUpdate = nil
		repeat
			coroutine.yield()
		until not loading
	end
	playerService.PlayerAdded:Fire(guest)
	local state = State.getState(guest)
	local farZ = barrier.CFrame.Z + barrier.Size.Z / 2
	local frontZ = barrier.CFrame.Z - barrier.Size.Z / 2
	local insideZ = farZ + 5
	state.cash = 100000
	move(0, 3, insideZ)
	buy(2)
	poll(0.25)
	expect(
		root.Position.Z == insideZ and state.unlockedZone == 1 and state.cash == 100000,
		"Loading blocks both purchases and push-back"
	)
	reject(guest:GetAttribute("UnlockedZone"), "The player attribute waits for profile load")
	loading = false
	poll(0)
	expect(
		guest:GetAttribute("UnlockedZone") == 1 and updates[guest].unlockedZone == 1,
		"The loaded profile mirrors unlocks to the player attribute and StateSync"
	)
	move(17, 3, farZ + 4)
	poll(0.25)
	expect(root.Position.Z == farZ + 4, "Four studs past the far face is still allowed")
	local beforePush = toastCounts[guest] or 0
	local carrying = { bobaId = "classic_milk_tea", mutation = "Normal", pickupId = "wall-test" }
	state.carrying = carrying
	for attempt = 1, 2 do
		move(17, 3, if attempt == 1 then farZ + 4.125 else walls[4].Barrier.CFrame.Z)
		poll(0.25)
		expect(
			root.Position == Vector3.new(17, 3, frontZ - 2) and state.carrying == carrying,
			"Push-back uses the first locked wall, preserves X and Y, and keeps the carried Boba"
		)
	end
	expect(toastCounts[guest] == beforePush + 1, "Repeated push-backs throttle the toast")
	move(0, 3, insideZ)
	poll(3)
	expect(toastCounts[guest] == beforePush + 2, "A push-back can toast again after the cooldown")
	buy(2)
	expect(toasts[guest] == "Put down your Boba first!", "Carrying prevents purchases")
	state.carrying = nil
	guest.Character.Humanoid.Health = 0
	buy(2)
	expect(state.unlockedZone == 1 and state.cash == 100000, "Dead players cannot purchase")
	guest.Character.Humanoid.Health = 100
	buy(3)
	expect(toasts[guest] == "Choose the next locked wall.", "Purchases must follow gate order")
	for _, payload in
		{
			2,
			{},
			{ zoneIndex = "2" },
			{ zoneIndex = 2.5 },
			{ zoneIndex = 0 },
			{ zoneIndex = 6 },
			{ zoneIndex = 0 / 0 },
			{ zoneIndex = math.huge },
			{ zoneIndex = 2, cash = 0 },
		}
	do
		local count = toastCounts[guest]
		persistence.coinWallElapsed += 0.16
		remotes.UnlockZone.OnServerEvent:Fire(guest, payload)
		expect(
			toastCounts[guest] == count + 1 and state.unlockedZone == 1 and state.cash == 100000,
			"Malformed unlock requests cannot mutate progress"
		)
	end
	persistence.coinWallElapsed += 0.16
	remotes.UnlockZone.OnServerEvent:Fire(guest, { zoneIndex = 2 }, 3)
	expect(state.unlockedZone == 1 and state.cash == 100000, "Unlock remote rejects extra arguments")
	state.cash = 1499
	buy(2)
	expect(state.cash == 1499 and toasts[guest] == "You need more cash to unlock this zone.", "Cash is required")
	state.cash = 1500
	move(0, 3, frontZ - 20.125)
	buy(2)
	expect(state.cash == 1500 and toasts[guest] == "Move closer to the coin wall.", "Out-of-range purchase fails")
	move(barrier.Size.X / 2 + 20.125, 3, barrier.CFrame.Z)
	buy(2)
	expect(state.unlockedZone == 1 and state.cash == 1500, "The distance limit also applies beside a wide wall")
	move(barrier.Size.X / 2 + 20, 3, barrier.CFrame.Z)
	buy(2)
	expect(
		state.cash == 0
			and state.unlockedZone == 2
			and guest:GetAttribute("UnlockedZone") == 2
			and updates[guest].unlockedZone == 2
			and updates[guest].cash == 0
			and guest:GetAttribute("ToastKind") == "success",
		"Standing 20 studs beside the box works even when its center is far away"
	)

	local second = walls[3].Barrier
	move(second.Size.X / 2 - 1, 3, second.CFrame.Z)
	state.cash = 9000
	local count = toastCounts[guest]
	remotes.UnlockZone.OnServerEvent:Fire(guest, { zoneIndex = 3 })
	expect(
		state.unlockedZone == 2 and state.cash == 9000 and toastCounts[guest] == count,
		"Immediate follow-up requests are rate-limited before purchase or toast"
	)
	buy(2)
	expect(state.unlockedZone == 2 and state.cash == 9000, "Repeat purchase cannot charge again")
	buy(3)
	expect(state.unlockedZone == 3 and state.cash == 0, "Standing inside the wide barrier has zero distance")
	state.cash = catalog.getRebirthTier(1).requiredCash
	remotes.Rebirth.OnServerEvent:Fire(guest)
	expect(
		state.rebirthLevel == 1 and state.unlockedZone == 3 and guest:GetAttribute("UnlockedZone") == 3,
		"Rebirth preserves unlock progress"
	)
	leave(guest)
	local saved = persistence.store.records.player_490
	expect(saved.version == 1 and saved.unlockedZone == 3, "Final save persists unlocks in schema version 1")
	local rejoined = makePlayer(490)
	playerService.PlayerAdded:Fire(rejoined)
	expect(
		State.getState(rejoined).unlockedZone == 3
			and rejoined:GetAttribute("UnlockedZone") == 3
			and updates[rejoined].unlockedZone == 3,
		"Saved unlocks round-trip through a rejoin"
	)
	leave(rejoined)

	local data = persistence.module
	local discovered = { ["brown_sugar_tiger:Gold"] = true, ["midnight_galaxy:invalid"] = true }
	local placed = { { slot = 2, bobaId = "midnight_galaxy", mutation = "Normal" } }
	expect(data.sanitize({ discovered = discovered }).unlockedZone == 4, "Legacy discoveries grant the deepest zone")
	expect(data.sanitize({ pedestals = placed }).unlockedZone == 5, "Legacy placed Bobas grant their zone")
	expect(
		data.sanitize({ discovered = discovered, pedestals = placed }).unlockedZone == 5
			and data.sanitize({ unlockedZone = 2, discovered = discovered, pedestals = placed }).unlockedZone == 2,
		"Migration uses both sources only when unlock progress is absent"
	)
	for _, invalid in { 0, 6, 1.5, math.huge, 0 / 0, "3" } do
		expect(data.sanitize({ unlockedZone = invalid }).unlockedZone == 1, "Invalid saved unlocks default to zone one")
	end

	guest = makePlayer(491)
	playerService.PlayerAdded:Fire(guest)
	root = guest.Character.PrimaryPart
	state = State.getState(guest)
	local function tryGrab(pickup: any)
		persistence.coinWallElapsed += 0.16
		guest.Character:PivotTo(CFrame.new(pickup:GetPivot().Position))
		remotes.GrabBoba.OnServerEvent:Fire(guest, pickup)
	end
	for _, pickup in activeBobas:GetChildren() do
		if pickup:GetAttribute("ZoneId") == catalog.Zones[3].id then
			tryGrab(pickup)
			expect(
				not state.carrying
					and pickup.Parent == activeBobas
					and toasts[guest] == "Unlock that Boba's zone first!",
				"A locked-zone pad pickup is refused with a toast"
			)
			break
		end
	end
	state.carrying = { bobaId = "taro_pearl", mutation = "Normal", pickupId = "wall-drop-test" }
	local pickups = activeBobas:GetChildren()
	assert(Runway.dropCarriedBoba(guest, "manual", CFrame.new(0, 3, boundary + 1)))
	local drop
	for _, pickup in activeBobas:GetChildren() do
		if not table.find(pickups, pickup) then
			drop = pickup
			break
		end
	end
	assert(drop and drop:GetAttribute("ZoneId") == catalog.Zones[1].id)
	tryGrab(drop)
	expect(
		not state.carrying and toasts[guest] == "Unlock that Boba's zone first!",
		"A floor drop uses its catalog zone"
	)
	drop:PivotTo(CFrame.new(0, 3, boundary - 2))
	tryGrab(drop)
	expect(not state.carrying and toasts[guest] == "Unlock that Boba's zone first!", "A safe-zone drop is also gated")

	walls[2].Parent = nil
	walls[3].Barrier:Destroy()
	move(4, 5, walls[4].Barrier.CFrame.Z - 10)
	poll(0.25)
	expect(root.Position.Z == walls[4].Barrier.CFrame.Z - 10, "Missing walls do not push back players")
	tryGrab(drop)
	expect(state.carrying and state.carrying.bobaId == "taro_pearl", "A cup from a zone with no Barrier is grabbable")
	Runway.clearCarriedVisual(guest)
	state.carrying = nil
	state.cash = 80000
	move(4, 5, walls[5].Barrier.CFrame.Z)
	poll(0.25)
	local fourth = walls[4].Barrier
	expect(root.Position.Z == fourth.CFrame.Z - fourth.Size.Z / 2 - 2, "Push-back skips both absent and invalid walls")
	buy(2)
	buy(3)
	buy(5)
	expect(state.unlockedZone == 1 and state.cash == 80000, "Ungated zones and later gated zones cannot be purchased")
	buy(4)
	expect(state.unlockedZone == 4 and state.cash == 55000, "Buying the first gated zone skips both missing gates")

	local fifth = walls[5].Barrier
	fifth.CFrame *= CFrame.Angles(0, math.rad(30), 0)
	local side = fifth.CFrame:PointToWorldSpace(Vector3.new(fifth.Size.X / 2 + 19, 0, 0))
	move(side.X, side.Y, side.Z)
	buy(5)
	expect(state.unlockedZone == 5 and state.cash == 0, "Purchase distance follows the rotated barrier box")
	State.freezePlayer(guest)
	state.unlockedZone = 4
	state.cash = 55000
	buy(5)
	expect(state.unlockedZone == 4 and state.cash == 55000, "Frozen players cannot purchase")
	leave(guest)

	-- The remaining gameplay scenarios use a map without coin walls.
	for _, wall in walls do
		wall:Destroy()
	end
	persistence.coinWallElapsed = nil
end

for index = 1, 7 do
	local player = makePlayer(index)
	local state = State.addPlayer(player)
	if index == 2 then
		state.pendingCash = 1.25
	end
	Base.assignPlayer(player, state)
	local snapshot = State.getSnapshot(player)
	expect(snapshot.cashPerSecond == 0 and snapshot.cashPerSecond == snapshot.incomePerSec, "Join reports zero income")
	if index <= 6 then
		expect(state.baseId == "Base_" .. index, "Lowest free base assigned in order")
		checkPlacePrompts(bases[state.baseId], catalog.StartingSlots)
	else
		reject(state.baseId, "seventh player has no base")
		expect(toasts[player] == "All cafe bases are occupied.", "Unassigned player received toast")
	end
end
do
	local leftover = bases.Base_7
	expect(leftover.OwnerLabel.Text == "OPEN CAFE", "Leftover base owner label is untouched")
	expect(leftover.CollectZone.Touched:ListenerCount() == 0, "Leftover base has no collection handler")
	reject(leftover:FindFirstChild("PendingCashSign", true), "leftover base has no pending cash sign")
	reject(leftover:FindFirstChild("PlacePrompt", true), "leftover base has no place prompt")
end
expect(
	studioPendingSign.Parent == bases.Base_2.CollectZone
		and #bases.Base_2.CollectZone:GetChildren() == 1
		and studioPendingSign.Enabled
		and studioPendingSign:FindFirstChildOfClass("TextLabel").Text == "COLLECT $1",
	"Claim reuses an existing sign and shows starting pending cash"
)
reject(bases.Base_6:FindFirstChild("PendingCashSign", true), "claim without a Collect Zone creates no sign")
do
	local withoutZone = players[6]
	local state = State.getState(withoutZone)
	state.pendingCash = 2.5
	Base.collectCash(withoutZone)
	expect(state.cash == 2 and state.pendingCash == 0.5, "CollectCash works without a Collect Zone sign")
end
local released = players[2]
expect(ownerLabel.Text == released.DisplayName .. "'s Cafe", "Studio owner label uses the display name")
expect(fallbackLabel.Text == players[3].DisplayName .. "'s Cafe", "Fallback OwnerSign label is wired")
expect(ownerButton.Text == players[4].DisplayName .. "'s Cafe", "OwnerLabel supports a TextButton")
reject(bases.Base_1:FindFirstChild("OwnerLabel", true), "base claimed with no owner label")
Runway.removePlayer(released)
Base.removePlayer(released, State.getState(released))
checkPlacePrompts(bases.Base_2, 0)
expect(ownerLabel.Text == "OPEN CAFE", "Released base displays OPEN CAFE")
reject(studioPendingSign.Parent, "released base no longer displays its pending cash sign")
State.removePlayer(released)
table.remove(players, 2)
reject(State.getState(released), "player state removed")
Base.assignPlayer(players[6], State.getState(players[6]))
expect(State.getState(players[6]).baseId == "Base_2", "A released base is reusable")

local player, attacker = players[1], players[2]
local live = State.getState(player)
local boba = catalog.Bobas[1]
local sample = { bobaId = boba.id, mutation = "Gold", pickupId = "sample" }
local zoneId = boba.zoneId
do
	local text, visible = Base.formatPendingCash(1234.9)
	expect(text == "COLLECT $1234" and visible, "Pending cash sign formats whole cash")
	for _, pending in { 0.99, 0, -2, 0 / 0, math.huge } do
		local hiddenText, shown = Base.formatPendingCash(pending)
		expect(hiddenText == "COLLECT $0", "Hidden pending cash formats safely")
		reject(shown, "invalid or fractional pending cash is hidden")
	end
end
expect(State.getSafeZoneZ(map) == boundary, "SafeZoneZ attribute wins over position")
line:SetAttribute("SafeZoneZ", nil)
expect(State.getSafeZoneZ(map) == boundary - 1, "Missing boundary attribute falls back to position")
expect(State.getSafeZoneZ(runtime) == 0, "Missing safe zone line falls back to zero")
line:SetAttribute("SafeZoneZ", boundary)
expect(State.isOnRunway(boundary + 0.01, boundary), "Positive Z is runway")
reject(State.isOnRunway(boundary, boundary), "boundary is safe")
reject(State.isOnRunway(boundary - 0.01, boundary), "negative side is safe")

local grab = { carrying = false, pickupExists = true, pickupClaimed = false, distance = 12, maxDistance = 12, now = 4 }
expect(Runway.canGrab(grab), "An unclaimed pickup at the range limit is grabbable")
local invalidGrabs: { { [string]: any } } = {
	{ distance = 12.01 },
	{ carrying = true },
	{ pickupExists = false },
	{ pickupClaimed = true },
	{ lockedUntil = 4.1 },
}
for _, case in invalidGrabs do
	local changed: { [string]: any } = table.clone(grab)
	for key, value in case do
		changed[key] = value
	end
	local field = next(case)
	reject(Runway.canGrab(changed), "invalid grab " .. tostring(field))
end

local state = State.createState()
state.unlockedSlots = catalog.MaxSlots
state.baseId = "Base_1"
reject(Base.canDeposit(state, boundary - 1, boundary, 3), "deposit without a Boba")
state.carrying = sample
do
	local runwaySlot, runwayMessage = Base.canDeposit(state, boundary + 1, boundary, 3)
	local distantSlot, distantMessage = Base.canDeposit(state, boundary - 1, boundary, 20.01)
	local expectedMessage = "Bring your Boba back to your own cafe and place it on a pedestal."
	reject(runwaySlot, "deposit on runway")
	reject(distantSlot, "deposit far from own Collect Zone")
	expect(
		runwayMessage == expectedMessage and distantMessage == expectedMessage,
		"deposit rejection directs to a pedestal"
	)
end
state.baseId = nil
reject(Base.canDeposit(state, boundary - 1, boundary, 3), "deposit with no base")
state.baseId = "Base_1"

state.carrying = nil
reject(Base.rebirthState(state), "rebirth without required cash")
state.cash = catalog.getRebirthTier(1).requiredCash
state.pendingCash = 16
state.speedLevel = 2
state.trapCharges = 1
expect(Base.rebirthState(state), "Cash alone qualifies for rebirth")
expect(state.trapCharges == 1, "Rebirth preserves trap charges")
expect(
	state.cash == 0
		and state.pendingCash == 0
		and state.rebirthLevel == 1
		and state.rebirthMulti == 1.5
		and state.speedLevel == 1,
	"Rebirth resets cash, pending cash and speed, and grants a permanent multiplier"
)
state.carrying = sample
local slot = Base.canDeposit(state, boundary, boundary, 20)
expect(slot == 1, "Deposit accepted at the range limit on the safe side")
Base.depositState(state, slot)
expect(
	state.tutorialDone and state.discovered[boba.id .. ":Gold"] and not state.carrying,
	"Deposit completes tutorial and discovery"
)
expect(
	state.incomePerSec == boba.baseIncome * 1.5 * 1.5 and state.pedestals[1].incomePerSec == state.incomePerSec,
	"Income applies both multipliers once"
)
for index = 2, 10 do
	state.carrying = sample
	expect(Base.canDeposit(state, boundary, boundary, 4) == index, "Deposit chooses first free pedestal")
	Base.depositState(state, index)
end
state.carrying = sample
reject(Base.canDeposit(state, boundary, boundary, 4), "ten pedestals full")

state.pendingCash = 0.75
local earned = state.incomePerSec
Base.accrueIncome(state, 1)
expect(state.cash == 0 and state.pendingCash == 0.75 + earned, "Income accrues only to pending cash")
local amount = Base.collectState(state, 30)
expect(
	amount == math.floor(0.75 + earned) and state.cash == amount and state.pendingCash < 1,
	"Collect rounds down and banks the remainder"
)
Base.accrueIncome(state, 1)
reject(Base.collectState(state, 30.1, 30), "cash collection cooldown")
expect(Base.collectState(state, 30.25, 30), "cash collection after cooldown")

state.cash = catalog.getSpeedLevel(2).cost - 1
reject(Base.upgradeState(state), "speed upgrade with insufficient cash")
state.cash += 1
expect(Base.upgradeState(state) and state.cash == 0 and state.speedLevel == 2, "Upgrade spends server cash")
do
	local carrySpeed = catalog.getSpeedLevel(2).walkSpeed * 0.79
	expect(state.walkSpeed == carrySpeed, "A Common Gold carry slows upgraded speed")
	state.carrying = table.clone(sample)
	for _, effect in catalog.Effects do
		state.carrying.effect = effect.id
		State.recalcStats(state)
		expect(state.walkSpeed == carrySpeed, effect.id .. " does not affect carry speed")
	end
end
state.carrying = nil
State.recalcStats(state)
expect(state.walkSpeed == catalog.getSpeedLevel(2).walkSpeed, "Releasing the cup restores upgraded speed")
state.speedLevel = #catalog.SpeedLevels
reject(Base.upgradeState(state), "max speed level")
state.cash = catalog.getRebirthTier(2).requiredCash
expect(Base.rebirthState(state), "Rebirth succeeds with occupied pedestals")
expect(
	#state.pedestals == 3 and state.incomePerSec == 3 * boba.baseIncome * 1.5 * 2 and state.rebirthMulti == 2,
	"Rebirth keeps three pedestals and applies the new income multiplier"
)
state.rebirthLevel = #catalog.RebirthTiers - 1
reject(Base.rebirthState(state), "max rebirth tier")

local function movePlayer(who: any, position: any)
	who.Character:PivotTo(CFrame.new(position))
end

function persistence.elapseReturnTime(who: any)
	local root = assert(State.getLivingRoot(who))
	local carrySpeed = State.getState(who).walkSpeed
	clock += 0.5 * math.max(0, root.Position.Z - boundary - 20) / (carrySpeed * 1.2) + 0.001
end

local function checkSnapshotIncome(snapshot: any, tier: number, label: string)
	local total = 0
	local rebirth = catalog.getRebirthTier(tier)
	for _, pedestal in snapshot.pedestals do
		local entry = catalog.getBoba(pedestal.bobaId)
		local mutation = catalog.getMutation(pedestal.mutation)
		local effect = catalog.getEffect(pedestal.effect)
		local multiplier = mutation.incomeMultiplier + (if effect then effect.incomeMultiplier - 1 else 0)
		local expected = entry.baseIncome
			* multiplier
			* persistence.levels.incomeMultiplier(pedestal.level)
			* rebirth.cashMultiplier
			* (1 + snapshot.indexIncomeBonus)
		expect(pedestal.incomePerSec == expected, label .. " includes the exact pedestal income")
		total += expected
	end
	expect(snapshot.cashPerSecond == total and snapshot.incomePerSec == total, label .. " includes both income fields")
	reject(#snapshot.pedestals > 0 and snapshot.cashPerSecond == 0, label .. " never zeros occupied pedestal income")
end

local function pickupInZone(id: string?, originZoneId: string?): any
	local targetZoneId = originZoneId or zoneId
	for _, pickup in activeBobas:GetChildren() do
		if pickup:GetAttribute("ZoneId") == targetZoneId and (not id or pickup:GetAttribute("PickupId") == id) then
			return pickup
		end
	end
	error("Expected pickup in " .. targetZoneId)
end

local function spawnTestPickup(player: any, id: string, mutation: string): any
	local bobaEntry = catalog.getBoba(id)
	local pad = runwayMap[bobaEntry.zoneId].SpawnPads.Pad_1
	State.getState(player).carrying = { bobaId = id, mutation = mutation, pickupId = "test" }
	local previous = activeBobas:GetChildren()
	assert(Runway.dropCarriedBoba(player, "manual", pad.CFrame))
	for _, candidate in activeBobas:GetChildren() do
		if not table.find(previous, candidate) then
			return candidate
		end
	end
	error("Expected a spawned pickup for " .. id)
end

expect(
	#activeBobas:GetChildren() == 10 and #activeBaristas:GetChildren() == 5,
	"All five zones spawn Bobas and a Barista"
)
do
	local Vector2 = roblox.Vector2
	local dt, wakeDelay, bonkDistance = 0.005, 0.4, 5
	local zoneLength = 176
	local nestXs = { 32, -32, 32, -32, 32 }
	local chaseSpeeds = { 10.62, 18.8, 23.0, 28.2, 32.8 }
	local recommendedSpeeds = { 16, 25, 32, 41, 50 }

	-- Vector2 stores runway coordinates as (X, Z).
	local function simulateEscape(
		nest: Vector2,
		pad: Vector2,
		carrySpeed: number,
		chaseSpeed: number
	): (number, boolean)
		local barista = nest
		local elapsed, timeToSafety = 0, pad.Y / carrySpeed
		local closestGap = (pad - barista).Magnitude
		while elapsed < timeToSafety and closestGap > bonkDistance do
			local nextTime = math.min(elapsed + dt, timeToSafety)
			local player = Vector2.new(pad.X, math.max(0, pad.Y - carrySpeed * nextTime))
			-- Clip movement to the portion of this step after waking and before safety.
			local chaseTime = math.max(0, nextTime - math.max(elapsed, wakeDelay))
			local offset = player - barista
			if chaseTime > 0 and offset.Magnitude > 0 then
				barista += offset.Unit * math.min(offset.Magnitude, chaseSpeed * chaseTime)
			end
			closestGap = math.min(closestGap, (player - barista).Magnitude)
			elapsed = nextTime
		end
		-- A gap below 5 at Z 0 crossed the contact threshold before reaching safety.
		local caught = closestGap < bonkDistance or (closestGap == bonkDistance and elapsed < timeToSafety)
		return closestGap, caught
	end

	local zoneStartZ = 0
	for index, zone in catalog.Zones do
		expect(
			zone.chaseSpeed == chaseSpeeds[index] and zone.recommendedSpeed == recommendedSpeeds[index],
			zone.id .. " uses the tuned chase and recommended speeds"
		)
		local nest = Vector2.new(nestXs[index], zoneStartZ + zoneLength / 2)
		zoneStartZ += zoneLength
		local cup = catalog.getBobasByZone(zone.id)[1]
		local carryMultiplier = catalog.getCarryMultiplier(cup.id, "Normal")
		if index == 1 then
			local starterSpeed = catalog.SpeedLevels[1].walkSpeed
			expect(starterSpeed == 16 and cup.rarity == "Common", "Zone 1 uses a starter carrying a Normal Common")
			local starterPad = nest - Vector2.new(0, 18.33)
			local gap = simulateEscape(nest, starterPad, starterSpeed * carryMultiplier, zone.chaseSpeed)
			expect(gap > bonkDistance, "A starter carrying a Normal Common escapes Zone 1")
			print(string.format("Zone 1 starter closest gap %.2f studs", gap))
		else
			local sidePad = nest + Vector2.new(18.33, 0)
			local carrySpeed = zone.recommendedSpeed * carryMultiplier
			local gap = simulateEscape(nest, sidePad, carrySpeed, zone.chaseSpeed)
			expect(
				gap >= 7,
				string.format("%s must keep at least 7 studs at recommended speed (closest gap %.4f)", zone.id, gap)
			)
			local slowerGap, caught = simulateEscape(nest, sidePad, carrySpeed * 0.9, zone.chaseSpeed)
			expect(
				caught,
				string.format("%s must catch a carrier at 90%% speed before Z 0 (closest gap %.4f)", zone.id, slowerGap)
			)
			print(string.format("Zone %d closest gap %.2f studs at recommended speed, caught at 90%%", index, gap))
		end

		if index == 5 then
			local maxPlayer = State.createState()
			maxPlayer.speedLevel = #catalog.SpeedLevels
			maxPlayer.equippedShoe = "BobaBlitz"
			State.recalcStats(maxPlayer)
			expect(
				maxPlayer.speedLevel == 15 and math.abs(maxPlayer.walkSpeed - 61.2) < 0.001,
				"Level 15 with Boba Blitz has an uncarried speed of 61.2"
			)
			local sidePad = nest + Vector2.new(18.33, 0)
			local carrySpeed = maxPlayer.walkSpeed * carryMultiplier
			local gap = simulateEscape(nest, sidePad, carrySpeed, zone.chaseSpeed)
			expect(gap > bonkDistance, "A max-speed player carrying a Normal Secret escapes Zone 5")
			print(string.format("Zone 5 max speed: %.2f carrying, closest gap %.2f studs", carrySpeed, gap))
		end
	end
	expect(zoneStartZ == 880, "Escape simulation covers the 880-stud runway")
end
do
	local Dash = loadService("BaristaDash")
	local Throw = loadService("BaristaThrow")
	local dt, wakeDelay, aiInterval, bonkDistance = 1 / 120, 0.4, 0.2, 5
	local bounds = { minX = -72, maxX = 72, minZ = 0, maxZ = 880 }
	local walls = {}
	for index = 2, 5 do
		local front = (index - 1) * 176 + 10
		table.insert(walls, { minZ = front, maxZ = front + 5.5 })
	end
	local decisionOffsets = { 0, 0.06, 0.13 }
	local routes = {
		{ name = "side", offset = Vector3.new(18.33, 0, 0) },
		{ name = "near-left", offset = Vector3.new(-12.96, 0, -12.96) },
		{ name = "near-right", offset = Vector3.new(12.96, 0, -12.96) },
	}

	for _, test in
		{
			{ lateral = Dash.tuning.dodgeLateral - 0.1, phase = "recovery" },
			{ lateral = Dash.tuning.dodgeLateral, phase = "stumble" },
			{ lateral = -Dash.tuning.dodgeLateral - 0.1, phase = "stumble" },
		}
	do
		local dash = assert(Dash.new(3))
		local origin, target = Vector3.new(10, 0, 440), Vector3.new(10, 0, 424)
		Dash.watchCarry(dash, 0)
		expect(Dash.tryStart(dash, Dash.tuning.firstDelay, origin, target, bounds, 0), "Threshold test starts a dash")
		local start = Dash.advance(dash, dash.deadline, origin, target, 23, bounds, 0)
		-- An earlier sidestep does not count if the carrier is back on the line at burst end.
		local mid = Dash.advance(dash, dash.updatedAt + 0.2, start, target + Vector3.new(15, 0, 0), 23, bounds, 0)
		local targetAtEnd = target + Vector3.new(test.lateral, 20, -80)
		Dash.advance(dash, dash.deadline, mid, targetAtEnd, 23, bounds, 0)
		expect(
			dash.phase == test.phase,
			"Burst outcome uses perpendicular XZ distance at its end, including the threshold"
		)
	end

	local function simulate(
		index: number,
		padOffset: Vector3,
		mode: "baseline" | "dodge" | "one" | "all",
		aiOffset: number,
		reaction: number?,
		sidestepSeconds: number,
		throwMode: ("dodge" | "miss")?
	)
		local zone = catalog.Zones[index]
		local cup = catalog.getBobasByZone(zone.id)[1]
		local speed = zone.recommendedSpeed * catalog.getCarryMultiplier(cup.id, "Normal")
		local barista = Vector3.new(if index == 4 then -32 else 32, 0, (index - 0.5) * 176)
		local playerPosition = barista + padOffset
		local chaseTarget = barista
		local wakeAt = aiOffset + wakeDelay
		local dash = if mode ~= "baseline" then assert(Dash.new(index)) else nil
		if dash then
			Dash.watchCarry(dash, wakeAt)
		end
		local props = if throwMode then make("Folder", "SimThrowProps", nil) else nil
		local throw = if props then assert(Throw.new(index, nil, props)) else nil
		local slot = if throw then Throw.newAttackSlot() else nil
		local attacks = if throw then { slot = Throw.newAttackSlot() } else nil
		local throws, hits, slowUntil = 0, 0, 0
		local throwDodgeAt, throwSide = math.huge, 0

		local frame, now, nextDecision = 0, 0, aiOffset + aiInterval
		local firstFrameAt = if aiOffset == 0 then dt else aiOffset % dt
		local dodgeAt, side = math.huge, 0
		local fired, stumbles, closest, bonked = 0, 0, math.huge, false
		local firstDirection
		local sampleDelay = math.ceil(0.5 / dt)
		local cycles: { { frame: number, gap: number? } } = {}
		local gap = (playerPosition - barista).Magnitude
		local gapAtFrame: { number } = {}
		while playerPosition.Z > 0 and not bonked do
			frame += 1
			local dodge = now >= dodgeAt - 1e-8 and now < dodgeAt + sidestepSeconds - 1e-8
			local dodgeThrow = now >= throwDodgeAt - 1e-8 and now < throwDodgeAt + 0.4 - 1e-8
			local heading = Vector3.new(if dodge then side elseif dodgeThrow then throwSide else 0, 0, -1).Unit
			local velocity = heading * (speed * (if now < slowUntil then Throw.tuning.slowMultiplier else 1))
			local timeToSafety = playerPosition.Z / -velocity.Z
			local frameTime = firstFrameAt + (frame - 1) * dt
			local playerSeconds = math.min(frameTime - now, timeToSafety)
			local nextTime = now + playerSeconds
			local decision = nextTime >= nextDecision - 1e-8
			local beforePlayer, beforeBarista = playerPosition, barista
			playerPosition += velocity * playerSeconds
			if playerSeconds == timeToSafety then
				playerPosition = Vector3.new(playerPosition.X, 0, 0)
			end
			assert(
				playerPosition.X > bounds.minX and playerPosition.X < bounds.maxX,
				"The full-speed diagonal sidestep fits inside the runway"
			)

			if not dash or not dash.phase then
				-- A humanoid advances toward the last MoveTo point between AI decisions.
				local offset = chaseTarget - barista
				if offset.Magnitude > 0 then
					barista += offset.Unit * math.min(zone.chaseSpeed * playerSeconds, offset.Magnitude)
				end
			end
			if throw and Throw.advance(throw, nextTime, playerPosition, 0) then
				hits += 1
				slowUntil = nextTime + Throw.tuning.slowSeconds
			end
			if decision then
				nextDecision += aiInterval
				if playerPosition.Z > 0 and (not dash or dash.phase ~= "burst") then
					bonked = Barista.canContactBonk((playerPosition - barista).Magnitude, nextTime)
				end
				if
					dash
					and not bonked
					and (mode ~= "one" or fired == 0)
					and (not attacks or Throw.canAttack(slot, attacks.slot, "dash", nextTime))
					and Dash.tryStart(dash, nextTime, barista, playerPosition, bounds, 0)
				then
					if attacks then
						Throw.beginAttack(slot, attacks.slot, "dash")
					end
					chaseTarget = barista
				elseif (not dash or not dash.phase) and nextTime >= wakeAt - 1e-8 then
					chaseTarget = playerPosition
					if
						throw
						and not bonked
						and Throw.tryStart(
							throw,
							slot,
							attacks,
							"carry",
							nextTime,
							wakeAt,
							barista,
							playerPosition,
							velocity,
							speed,
							bounds,
							0,
							walls
						)
					then
						throws += 1
						if throwMode == "dodge" then
							throwDodgeAt = nextTime + assert(reaction)
							throwSide = if playerPosition.X > 0 then -1 else 1
						end
					end
				end
			end

			local phase
			if dash and dash.phase and not bonked then
				local deadline = dash.deadline
				local endpoint, _, segment =
					Dash.advance(dash, nextTime, barista, playerPosition, zone.chaseSpeed, bounds, 0)
				barista, phase = endpoint, segment
				if not dash.phase then
					chaseTarget = playerPosition
					if slot then
						Throw.endAttack(slot, nextTime)
						local remaining = if segment
							then math.clamp(nextTime - deadline, 0, playerSeconds)
							else playerSeconds
						local offset = chaseTarget - barista
						if offset.Magnitude > 0 then
							barista += offset.Unit * math.min(zone.chaseSpeed * remaining, offset.Magnitude)
						end
					end
				end
				if phase == "burst" and dash.phase == "stumble" then
					stumbles += 1
				elseif phase == "windup" and dash.phase == "burst" then
					fired += 1
					firstDirection = firstDirection or dash.direction
					if reaction then
						dodgeAt = nextTime + reaction
						-- Take the diagonal with more runway on its side.
						side = if playerPosition.X > 0 then -1 else 1
					end
				end
			end

			gap = (playerPosition - barista).Magnitude
			-- Relative motion gives the minimum simultaneous gap within this step.
			local instantaneous =
				Dash.closestPoint(beforePlayer - beforeBarista, playerPosition - barista, Vector3.zero).Magnitude
			if phase == "burst" then
				local contact = Dash.closestPoint(beforeBarista, barista, playerPosition)
				bonked = Barista.canContactBonk((playerPosition - contact).Magnitude, nextTime)
			end
			closest = math.min(closest, instantaneous)
			if mode == "baseline" and playerPosition.Z > 0 then
				gapAtFrame[frame] = gap
			end
			if phase and dash and not dash.phase and not bonked then
				table.insert(cycles, { frame = frame + sampleDelay, gap = nil })
			end
			local cycle = cycles[#cycles]
			if cycle and frame == cycle.frame and playerPosition.Z > 0 and not bonked then
				cycle.gap = gap
			end
			now = nextTime
		end
		if throw then
			Throw.cancel(throw, now)
			throw.marker:Destroy()
			throw.obstacle:Destroy()
			props:Destroy()
		end

		return {
			throws = throws,
			hits = hits,
			time = now,
			closest = closest,
			bonked = bonked,
			fired = fired,
			stumbles = stumbles,
			firstDirection = firstDirection,
			cycles = cycles,
			arrivalGap = if bonked then nil else gap,
			gapAtFrame = gapAtFrame,
		}
	end

	local function cycleChange(cycle, baseline): number
		return assert(cycle.gap, "Pursuit continued for half a second after the cycle")
			- assert(baseline.gapAtFrame[cycle.frame], "Cycle has a matching baseline sample")
	end

	local function arrivalChange(run, baseline): number
		return assert(run.arrivalGap, "Carrier escapes") - assert(baseline.arrivalGap, "Baseline escapes")
	end

	local function metrics(run, baseline): string
		local changes = {}
		for _, cycle in run.cycles do
			if cycle.gap then
				table.insert(changes, string.format("%+.2f", cycleChange(cycle, baseline)))
			end
		end
		local arrival = if run.bonked then "bonked" else string.format("%+.2f", arrivalChange(run, baseline))
		return string.format("%d / %s / %s", run.fired, table.concat(changes, ", "), arrival)
	end

	print("Zone / route | No-dash arrival gap | Dodge | One ignored | All ignored")
	print("Dash cells show bursts / gap change 0.5s after each cycle / arrival gap change (studs vs no dash)")
	local minGain, maxGain = math.huge, -math.huge
	local minCost, maxCost = math.huge, -math.huge
	local minArrival, maxArrival = math.huge, -math.huge
	local twoDashRuns = 0
	for index = 3, 5 do
		for _, route in routes do
			local label = string.format("%d / %s", index, route.name)
			local baseline = simulate(index, route.offset, "baseline", 0, nil, 0)
			local dodge = simulate(index, route.offset, "dodge", 0, 0.25, 0.70)
			local one = simulate(index, route.offset, "one", 0, nil, 0)
			local all = simulate(index, route.offset, "all", 0, nil, 0)
			print(
				string.format(
					"%s | %.2f | %s | %s | %s",
					label,
					baseline.arrivalGap,
					metrics(dodge, baseline),
					metrics(one, baseline),
					metrics(all, baseline)
				)
			)
			for _, offset in decisionOffsets do
				local control = if offset == 0
					then baseline
					else simulate(index, route.offset, "baseline", offset, nil, 0)
				local timing = string.format("%s at decision offset %.2f", label, offset)
				expect(not control.bonked and control.closest > bonkDistance, timing .. " escapes without dashes")

				local ignored = if offset == 0 then one else simulate(index, route.offset, "one", offset, nil, 0)
				expect(
					ignored.fired == 1 and not ignored.bonked,
					timing .. " fires once and the straight carrier escapes"
				)
				local direction = assert(ignored.firstDirection)
				expect(direction.Z < -0.9, timing .. " locks toward home")
				if route.name ~= "side" and offset == 0 then
					expect(math.abs(direction.X) > 0.001, timing .. " locks a slightly diagonal line from a near pad")
				end
				expect(ignored.stumbles == 0, timing .. " never mistakes a straight run for a dodge")
				local cost = -cycleChange(assert(ignored.cycles[1], timing .. " completes short recovery"), control)
				expect(cost >= 1.75 and cost <= 6.25, string.format("%s single-dash cost %.2f studs", timing, cost))
				minCost, maxCost = math.min(minCost, cost), math.max(maxCost, cost)

				local ignoredAll = if offset == 0 then all else simulate(index, route.offset, "all", offset, nil, 0)
				expect(
					ignoredAll.fired > 0
						and ignoredAll.fired <= Dash.tuning.maxDashesPerChase
						and ignoredAll.stumbles == 0,
					timing .. " straight chase respects the cap and stays in normal recovery"
				)
				local oneArrival = arrivalChange(ignored, control)
				expect(oneArrival <= -cost + 0.75, timing .. " retains the first dash cost at arrival")
				if route.name ~= "side" then
					expect(ignoredAll.fired == 2 and not ignoredAll.bonked, timing .. " escapes both near-pad dashes")
				end
				if ignoredAll.fired == 2 and not ignoredAll.bonked then
					twoDashRuns += 1
					local second =
						cycleChange(assert(ignoredAll.cycles[2], timing .. " completes both cycles"), control)
					expect(second <= -cost - 1.5, timing .. " loses at least 1.5 more studs after the second cycle")
					local allArrival = arrivalChange(ignoredAll, control)
					expect(
						allArrival <= second + 0.75 and allArrival <= oneArrival - 1.5,
						timing .. " retains the additional cost at arrival"
					)
				end

				for _, reaction in { 0.20, 0.25, 0.30, 0.35, 0.40 } do
					for _, duration in { 0.65, 0.70, 0.75 } do
						local dodger = simulate(index, route.offset, "dodge", offset, reaction, duration)
						local sidestep = string.format("%s, reaction %.2f, sidestep %.2f", timing, reaction, duration)
						expect(
							dodger.stumbles > 0 and not dodger.bonked and dodger.closest > bonkDistance,
							sidestep .. " triggers stumble and clears the bonk radius"
						)
						expect(dodger.time > control.time, sidestep .. " costs forward progress")
						local gain =
							cycleChange(assert(dodger.cycles[1], sidestep .. " completes its first cycle"), control)
						expect(
							gain >= -0.75 and gain <= 6.5,
							string.format("%s dodge gain %+.2f studs", sidestep, gain)
						)
						minGain, maxGain = math.min(minGain, gain), math.max(maxGain, gain)
						local arrival = arrivalChange(dodger, control)
						expect(
							arrival >= -0.75 and arrival <= 6.5,
							string.format("%s dodge arrival change %+.2f studs", sidestep, arrival)
						)
						minArrival, maxArrival = math.min(minArrival, arrival), math.max(maxArrival, arrival)
					end
				end
			end
		end
	end
	expect(twoDashRuns > 0, "The route sweep exercises two ignored dashes")
	print(string.format("Dodge arrival sweep (studs): %+.2f to %+.2f", minArrival, maxArrival))
	print(
		string.format(
			"First-cycle sweep (studs): dodge gain %+.2f to %+.2f, one ignored cost %.2f to %.2f",
			minGain,
			maxGain,
			minCost,
			maxCost
		)
	)

	local function combinedMetrics(run, control): string
		return if run.bonked then "caught" else string.format("%+.2f escape", arrivalChange(run, control))
	end

	print("Zone / route | No attacks (studs) | Dodge both (Δ) | Miss throw (Δ) | Ignore both (Δ)")
	for index = 4, 5 do
		for _, route in routes do
			local label = string.format("%d / %s", index, route.name)
			local control = simulate(index, route.offset, "baseline", 0, nil, 0)
			local dodge = simulate(index, route.offset, "dodge", 0, 0.25, 0.70, "dodge")
			local miss = simulate(index, route.offset, "dodge", 0, 0.25, 0.70, "miss")
			local ignore = simulate(index, route.offset, "all", 0, nil, 0, "miss")
			print(
				string.format(
					"%s | %.2f | %s | %s | %s",
					label,
					control.arrivalGap,
					combinedMetrics(dodge, control),
					combinedMetrics(miss, control),
					combinedMetrics(ignore, control)
				)
			)
			expect(
				ignore.throws == 1 and ignore.hits == 1 and ignore.fired > 0,
				label .. " ignoring both exercises the stack"
			)
			for _, offset in decisionOffsets do
				for _, reaction in { 0.20, 0.25, 0.30, 0.35, 0.40 } do
					local timing = string.format("%s at offset %.2f, reaction %.2f", label, offset, reaction)
					local dodger = simulate(index, route.offset, "dodge", offset, reaction, 0.70, "dodge")
					expect(
						dodger.throws == 1
							and dodger.hits == 0
							and dodger.stumbles > 0
							and not dodger.bonked
							and dodger.closest > bonkDistance,
						timing .. " dodges throw and dash and escapes"
					)
					local missed = simulate(index, route.offset, "dodge", offset, reaction, 0.70, "miss")
					expect(missed.throws == 1 and missed.hits == 1, timing .. " straight run takes one throw hit")
					if route.name ~= "side" then
						expect(
							missed.stumbles > 0 and not missed.bonked and missed.closest > bonkDistance,
							timing .. " escapes after missing the throw and dodging dashes"
						)
					end
				end
			end
		end
	end
end
for _, entry in catalog.Zones do
	local model = activeBaristas[entry.id]
	local home = runwayMap[entry.id].PatrolWaypoints.WP_1.CFrame.Position
	local adornee = model.PrimaryPart
	if entry.index == 1 then
		home += Vector3.new(0, model.Humanoid.HipHeight + model.PrimaryPart.Size.Y / 2, 0)
		adornee = model.Head
	end
	expect(
		math.abs(model.Humanoid.WalkSpeed - entry.chaseSpeed / 1.18) < 0.001,
		entry.id .. " derives its return speed from the catalog despite the template speed settings"
	)
	local sign = runwayMap[entry.id]:FindFirstChild("SpeedSign")
	if entry.index == 2 then
		expect(sign == nil, "Missing speed sign is left alone")
	elseif entry.index == 3 or entry.index == 4 then
		expect(sign.Board.SurfaceGui.SpeedLabel.Text == "Studio default", "Malformed speed sign is left alone")
	else
		expect(
			sign.Board.SurfaceGui.SpeedLabel.Text == "Recommended Speed " .. entry.recommendedSpeed,
			entry.id .. " speed sign displays the catalog recommendation"
		)
	end
	local sleep = assert(model:FindFirstChild("SleepAlert", true))
	local aggro = assert(model:FindFirstChild("AggroAlert", true))
	local label = assert(sleep:FindFirstChildOfClass("TextLabel"))
	local stroke = assert(label:FindFirstChildOfClass("UIStroke"))
	expect(cframesMatch(model:GetPivot(), CFrame.new(home)), entry.id .. " starts at WP_1 facing -Z")
	expect(
		sleep:IsA("BillboardGui")
			and sleep.Adornee == adornee
			and sleep.Parent == adornee
			and aggro.Adornee == adornee
			and sleep.StudsOffset == Vector3.new(0, 3.5, 0)
			and sleep.AlwaysOnTop
			and sleep.MaxDistance == 100
			and sleep.Size == roblox.UDim2.fromOffset(72, 40),
		entry.id .. " mounts a readable sleep billboard"
	)
	expect(
		label.Text == "ZZZ"
			and label.Font == roblox.Enum.Font.GothamBlack
			and label.TextColor3 == roblox.Color3.fromRGB(110, 210, 255)
			and label.TextScaled
			and label.BackgroundTransparency == 1
			and stroke.Color == roblox.Color3.fromRGB(32, 24, 20)
			and stroke.Thickness == 3,
		entry.id .. " uses sky blue GothamBlack sleep text with a dark stroke"
	)
	expect(sleep.Enabled, entry.id .. " starts asleep")
	reject(aggro.Enabled, entry.id .. " starts with its aggro alert hidden")
end
local pickup = pickupInZone()
local pickupId = pickup:GetAttribute("PickupId")
Runway.onCharacterAdded(player, player.Character)
movePlayer(player, pickup:GetPivot().Position + Vector3.new(0, 2, 0))
do
	local character = player.Character
	local right = part("RightHand", character, 3, 4, 5)
	local grip = make("Attachment", "RightGripAttachment", right)
	grip.CFrame = CFrame.new(0, -0.2, 0.1) * CFrame.Angles(0, math.pi / 4, 0)
	part("LeftHand", character, -3, 4, 5)
	part("Right Arm", character, 5, 4, 5)
	part("Left Arm", character, -5, 4, 5)
	local animate = make("LocalScript", "Animate", character)
	local animation = make("Animation", "ToolNoneAnim", make("StringValue", "toolnone", animate))
	local label = make("BillboardGui", "TemplateLabel", bobas[catalog.getBoba(pickup:GetAttribute("BobaId")).assetName])
	Runway.grab(player, pickup.PrimaryPart)
	label:Destroy()
	local held = persistence.checkHeldBoba(player, character.RightHand)
	expect(cframesMatch(held.Cup:GetPivot(), right.CFrame * grip.CFrame), "The R15 cup matches the right grip frame")
	local pose = assert(persistence.poseTracks[character.Humanoid])
	expect(
		character.Humanoid:FindFirstChildOfClass("Animator")
			and pose.Animation == animation
			and pose.IsPlaying
			and pose.Looped,
		"Grabbing loads the character's own Animate tool pose and plays it looped"
	)
	local batTool = player.Backpack.BobaStrawBat
	persistence.reparentTool(batTool, character)
	expect(
		persistence.checkHeldBoba(player, character.LeftHand) == held and not pose.IsPlaying,
		"Equipping a bat moves the cup left"
	)
	persistence.reparentTool(batTool, player.Backpack)
	expect(
		persistence.checkHeldBoba(player, character.RightHand) == held and pose.IsPlaying and pose.PlayCount == 2,
		"Unequipping moves the same cup back and resumes the pose"
	)
end
expect(live.carrying and live.carrying.pickupId == pickupId, "Grab consumes the selected pickup")
expect(toasts[player] == "Place your Boba on an empty pedestal at your cafe.", "Grab toast points to a free pedestal")
expect(player.Backpack:FindFirstChild("BobaStrawBat"), "The straw bat remains in the Backpack")
expect(#activeBobas:GetChildren() == 9 and pickup.Parent == nil, "The claimed pickup was removed")
movePlayer(attacker, player.Character:GetPivot().Position)
Runway.grab(attacker, pickupId)
reject(State.getState(attacker).carrying, "another player cannot claim the removed pickup")
remotes.DepositBoba.OnServerEvent:Fire(player)
expect(live.carrying and #placedBobas:GetChildren() == 0, "Remote deposit from runway leaves carry intact")

local collect = bases.Base_1.CollectZone
local pendingSign = assert(collect:FindFirstChild("PendingCashSign"))
local pendingLabel = assert(pendingSign:FindFirstChildOfClass("TextLabel"))
expect(
	pendingSign:IsA("BillboardGui")
		and pendingSign.Adornee == collect
		and pendingSign.StudsOffset == Vector3.new(0, 4.5, 0)
		and pendingLabel:FindFirstChildOfClass("UIStroke"),
	"Claim mounts the outlined pending cash sign above the Collect Zone"
)
reject(pendingSign.Enabled, "new base has no pending cash to show")
local untappedCash = live.cash
live.pendingCash = 4.75
local snapshotBeforeTouch = updates[player]
persistence.elapseReturnTime(player)
movePlayer(player, collect.Position + Vector3.new(0, 2, 0))
bases.Base_2.CollectZone.Touched:Fire(player.Character.PrimaryPart)
expect(live.carrying, "Touching another player's Collect Zone cannot deposit")
reject(
	live.cash ~= untappedCash or live.pendingCash ~= 4.75 or updates[player] ~= snapshotBeforeTouch,
	"another player's Collect Zone cannot collect or sync"
)
collect.Touched:Fire(player.Character.PrimaryPart)
expect(
	live.carrying and player.Character:FindFirstChild("HeldBoba") and #placedBobas:GetChildren() == 0,
	"Own Collect Zone touch leaves the Boba carried"
)
expect(
	live.cash == untappedCash + 4
		and live.pendingCash == 0.75
		and updates[player].cash == live.cash
		and toasts[player] == "Collected 4 cash.",
	"Own Collect Zone collects whole pending cash"
)
live.pendingCash = 2.75
Base.collectCash(player)
reject(live.cash ~= untappedCash + 4 or live.pendingCash ~= 2.75, "touch and remote share the collection cooldown")
live.pendingCash = 0
do
	local anchor = bases.Base_1.Pedestals.Pedestal_1.SlotAnchor
	anchor.PlacePrompt.Triggered:Fire(player)
	local pose = persistence.poseTracks[player.Character.Humanoid]
	expect(
		not live.carrying
			and persistence.noCarryVisual(player)
			and pose.Destroyed
			and player.Character.ChildAdded:ListenerCount() == 0
			and player.Character.ChildRemoved:ListenerCount() == 0,
		"PlacePrompt consumes the in-hand cup, pose, and equip connections before the safe-zone poll"
	)
	reject(anchor.PlacePrompt.Enabled, "occupied pedestal disables its PlacePrompt")
end
reject(runtime:FindFirstChild("DepositBurst", true), "deposit with absent VFX creates no burst")
expect(updates[player].tutorialDone and #updates[player].pedestals == 1, "Deposit synchronizes the snapshot")
expect(
	cframesMatch(placedBobas:GetChildren()[1]:GetPivot(), bases.Base_1.Pedestals.Pedestal_1.SlotAnchor.CFrame),
	"Without a Customers folder the cup sits directly on the SlotAnchor"
)
checkSnapshotIncome(updates[player], 0, "Deposit and touch collection")
updates[player].pedestals[1].incomePerSec = -1
table.clear(updates[player].discovered)
expect(live.pedestals[1].incomePerSec > 0 and next(live.discovered), "Snapshot mutations cannot change server data")
checkSnapshotIncome(State.getSnapshot(player), 0, "Snapshot after client-side edits")
reject(live.cashPerSecond, "the HUD field is kept out of the player state")

rushSign.Parent = nil
tick(6)
expect(countdownLabel.Text == "04:00", "Timer runs safely with no Rush Hour sign")
rushSign:Destroy()
rushSign = make("Model", "RushHourSign", runwayMap)
countdownLabel = make("TextLabel", "Text", make("Folder", "CountdownLabel", rushSign))
expect(
	live.pendingCash == 6 * live.incomePerSec and #activeBobas:GetChildren() == 10,
	"Income tick accrues and runway refills"
)
expect(
	pendingSign.Enabled and pendingLabel.Text == string.format("COLLECT $%.0f", math.floor(live.pendingCash)),
	"Passive income shows the whole pending cash on the sign"
)
Base.collectCash(player)
expect(live.cash > 0 and live.pendingCash < 1, "Collect remote handler banks cash")
checkSnapshotIncome(updates[player], 0, "Collect remote handler")
reject(pendingSign.Enabled, "CollectCash hides the sign with only fractional cash left")
live.pendingCash = 2
collect.Touched:Fire(player.Character.PrimaryPart)
reject(live.pendingCash ~= 2, "remote and touch share the collection cooldown")
live.pendingCash = 0.75
tick(0.25)
local quietSnapshot, quietToasts = updates[player], toastCounts[player]
collect.Touched:Fire(player.Character.PrimaryPart)
reject(
	updates[player] ~= quietSnapshot or toastCounts[player] ~= quietToasts or live.pendingCash ~= 0.75,
	"fractional cash without a carried Boba is a quiet no-op"
)
expect(countdownLabel.Text == "03:54", "Replacement sign under Map.Runway updates during the normal phase")
live.cash = catalog.getRebirthTier(1).requiredCash
Base.rebirth(player)
expect(#placedBobas:GetChildren() == 1 and live.rebirthMulti == 1.5, "Rebirth restores the kept cup visual")
checkSnapshotIncome(updates[player], 1, "Rebirth")

local countdown, inRush = Runway.rushHourAt(239.2)
expect(countdown == 1 and not inRush, "Countdown rounds up during normal phase")
for _, case in
	{
		{ seconds = 0, rush = false, text = "00:00" },
		{ seconds = 125, rush = false, text = "02:05" },
		{ seconds = 240, rush = false, text = "04:00" },
		{ seconds = 45, rush = true, text = "RUSH HOUR! 00:45" },
		{ seconds = -1.5, rush = false, text = "00:00" },
		{ seconds = 59.9, rush = false, text = "00:59" },
		{ seconds = 3605, rush = false, text = "60:05" },
	}
do
	expect(Runway.formatRushHourCountdown(case.seconds, case.rush) == case.text, "Formatted countdown " .. case.text)
end
tick(340 - clock)
expect(countdownLabel.Text == "RUSH HOUR! 01:00", "Countdown label enters Rush Hour")
expect(
	updates[player].isRushHour and updates[player].rushHourRemaining == 60,
	"Rush Hour starts and syncs at 240 seconds"
)
expect(toasts[player] == "Rush Hour has started!", "Rush Hour start toast")
tick(60)
expect(
	not updates[player].isRushHour and updates[player].rushHourRemaining == 240,
	"Rush Hour ends and resets countdown"
)
expect(toasts[player] == "Rush Hour has ended.", "Rush Hour end toast")
expect(countdownLabel.Text == "04:00", "Countdown label returns to the normal phase")

do
	live.unlockedSlots = catalog.MaxSlots
	table.clear(live.pedestals)
	Base.restorePedestals(player)
	local customers = make("Folder", "Customers", assets)
	local second = make("Model", "Customer_2", customers)
	second.PrimaryPart = part("Body", second, 0, 0, 0)
	local first = make("Model", "Customer_1", customers)
	first.PrimaryPart = part("Body", first, 0, 2, 0)
	local hand = make("Model", "Hand", first)
	local cupAnchor = part("CupAnchor", hand, 0.5, 2, -1)
	cupAnchor.CFrame *= CFrame.Angles(0, math.pi / 4, 0)
	for _, instance in { first.PrimaryPart, second.PrimaryPart, cupAnchor } do
		instance.Anchored = false
		instance.CanCollide = true
		instance.CanTouch = true
	end
	make("Folder", "Customer_0", customers)

	local function checkCustomerParts(customer: any)
		for _, instance in customer:GetDescendants() do
			if instance:IsA("BasePart") then
				expect(
					instance.Anchored and not instance.CanCollide and not instance.CanTouch,
					string.format(
						"Placed %s.%s is anchored with collision and touch disabled",
						customer.Name,
						instance.Name
					)
				)
			end
		end
	end

	local function anchorAt(slot: number): any
		return bases.Base_1.Pedestals["Pedestal_" .. slot].SlotAnchor
	end

	local function grabSample(entry: any): any
		local pickup = spawnTestPickup(player, entry.id, "Gold")
		local runwayPosition = pickup:GetPivot().Position + Vector3.new(0, 2, 0)
		movePlayer(player, runwayPosition)
		Runway.grab(player, pickup)
		persistence.checkHeldBoba(player, player.Character.RightHand)
		local pose = persistence.poseTracks[player.Character.Humanoid]
		persistence.elapseReturnTime(player)
		movePlayer(player, collect.Position)
		tick(0.1)
		local tool = checkCarriedTool(player)
		expect(
			pose.Destroyed
				and player.Character.ChildAdded:ListenerCount() == 0
				and player.Character.ChildRemoved:ListenerCount() == 0,
			"Safe-zone swap stops the hold pose and disconnects the hand watchers"
		)
		movePlayer(player, runwayPosition)
		return tool
	end

	local function depositSample(bobaIndex: number, slot: number, chooseSlot: boolean): (any, any)
		local entry = catalog.Bobas[bobaIndex]
		live.carrying = { bobaId = entry.id, mutation = "Gold", pickupId = "customer-test" }
		movePlayer(player, collect.Position + Vector3.new(0, 2, 0))
		tick(0.16)
		if chooseSlot then
			remotes.DepositBoba.OnServerEvent:Fire(player, slot)
		else
			remotes.DepositBoba.OnServerEvent:Fire(player)
		end
		expect(live.pedestals[#live.pedestals].slot == slot, "Deposit remote fills the expected slot")
		return assert(placedBobas:FindFirstChild(entry.assetName)), anchorAt(slot)
	end

	local firstSlot = anchorAt(5)
	local tool = grabSample(catalog.Bobas[1])
	expect(tool.Name == "[Gold] Classic Milk Tea", "Gold tool uses the mutation prefix")
	tool.Parent = player.Backpack
	expect(live.carrying and tool.Parent == player.Backpack, "Unequipping preserves server carry state")
	local duplicate = tool:Clone()
	duplicate.Parent = player.Character
	do
		local prompt = firstSlot.PlacePrompt
		prompt.Triggered:Fire(player)
		expect(live.carrying, "A distant PlacePrompt trigger is rejected")
		movePlayer(player, firstSlot.Position)
		movePlayer(attacker, firstSlot.Position)
		local attackerState = State.getState(attacker)
		attackerState.carrying = sample
		prompt.Triggered:Fire(attacker)
		expect(attackerState.carrying and #attackerState.pedestals == 0, "A non-owner carrier cannot place")
		local attackerBaseId = attackerState.baseId
		attackerState.baseId = "Base_1"
		prompt.Triggered:Fire(attacker)
		expect(attackerState.carrying and #attackerState.pedestals == 0, "A matching base ID alone cannot place")
		attackerState.baseId = attackerBaseId
		attackerState.carrying = nil
		player.Character.Humanoid.Health = 0
		prompt.Triggered:Fire(player)
		expect(live.carrying, "A dead owner cannot place")
		player.Character.Humanoid.Health = 100
		prompt.Triggered:Fire(player)
		expect(
			not live.carrying
				and #live.pedestals == 1
				and live.pedestals[1].slot == 5
				and tool.Parent == nil
				and duplicate.Parent == nil
				and #carriedTools(player) == 0,
			"Slot 5 places the Boba and destroys marked tools from Character and Backpack"
		)
		reject(prompt.Enabled, "Slot 5 disables its PlacePrompt")
		anchorAt(7).PlacePrompt.Triggered:Fire(player)
		expect(#live.pedestals == 1, "A non-carrier cannot place")
	end
	local firstCup = assert(placedBobas:FindFirstChild(catalog.Bobas[1].assetName))
	local firstCustomer = assert(placedBobas:FindFirstChild("Customer_1"))
	checkCustomerParts(firstCustomer)
	local handFrame = firstCustomer:FindFirstChild("CupAnchor", true).CFrame
	expect(
		cframesMatch(firstCustomer:GetPivot(), firstSlot.CFrame * CFrame.new(0, firstSlot.Size.Y / 2, 0)),
		"Customer pivot matches the SlotAnchor frame offset by half its height along local Y"
	)
	expect(
		cframesMatch(firstCup:GetPivot(), handFrame),
		"Slot 5 selects Customer_1 and mounts the cup at its nested CupAnchor"
	)
	checkSnapshotIncome(updates[player], 1, "Deposit after rebirth with a Gold cup")

	tool = grabSample(catalog.Bobas[3])
	movePlayer(player, firstSlot.Position)
	firstSlot.PlacePrompt.Triggered:Fire(player)
	expect(live.carrying and #live.pedestals == 1, "Occupied PlacePrompt cannot replace its Boba")
	movePlayer(player, collect.Position)
	for _, invalid in { 0, 11, 2.5, "3", 5, math.huge, 0 / 0 } do
		tick(0.16)
		local before = toastCounts[player]
		remotes.DepositBoba.OnServerEvent:Fire(player, invalid)
		expect(
			live.carrying
				and #live.pedestals == 1
				and toastCounts[player] == before + 1
				and player:GetAttribute("ToastKind") == "warning",
			"Deposit remote warns and rejects slot " .. tostring(invalid)
		)
	end
	tick(0.16)
	remotes.DepositBoba.OnServerEvent:Fire(player, 7, 1)
	expect(live.carrying and #live.pedestals == 1, "Deposit remote rejects extra arguments")
	remotes.DepositBoba.OnServerEvent:Fire(player, 7)
	expect(live.carrying, "Explicit slot requests respect the DepositBoba rate limit")
	tick(0.16)
	remotes.DepositBoba.OnServerEvent:Fire(player, 7)
	expect(
		not live.carrying
			and tool.Parent == nil
			and #carriedTools(player) == 0
			and #updates[player].pedestals == 2
			and updates[player].pedestals[1].slot == 5
			and updates[player].pedestals[2].slot == 7,
		"Explicit DepositBoba creates slot 7 and syncs both sparse slots"
	)
	reject(anchorAt(7).PlacePrompt.Enabled, "Remote placement disables its PlacePrompt")
	checkSnapshotIncome(updates[player], 1, "Sparse slots 5 and 7")
	local thirdCup = assert(placedBobas:FindFirstChild(catalog.Bobas[3].assetName))
	local repeatCustomer = false
	for _, visual in placedBobas:GetChildren() do
		if visual.Name == "Customer_1" and visual ~= firstCustomer then
			checkCustomerParts(visual)
			repeatCustomer = cframesMatch(thirdCup:GetPivot(), visual:FindFirstChild("CupAnchor", true).CFrame)
		end
	end
	expect(repeatCustomer, "Slot 7 cycles back to Customer_1")

	local secondCup, secondSlot = depositSample(2, 2, true)
	local secondCustomer = placedBobas:FindFirstChild("Customer_2")
	expect(secondCustomer, "Slot 2 selects Customer_2")
	checkCustomerParts(secondCustomer)
	expect(
		cframesMatch(secondCup:GetPivot(), secondSlot.CFrame),
		"Customer without a CupAnchor keeps the cup at the SlotAnchor"
	)
	checkSnapshotIncome(updates[player], 1, "Multiple occupied pedestals")

	first.Parent = nil
	second.Parent = nil
	local fourthCup, fourthSlot = depositSample(4, 1, false)
	expect(
		cframesMatch(fourthCup:GetPivot(), fourthSlot.CFrame),
		"Customers folder without models falls back to the bare cup"
	)
	reject(#placedBobas:GetChildren() ~= 7, "a missing customer model does not add a visual")
	tick(1)
	expect(pendingSign.Enabled, "New customers accrue visible pending cash")
	collect.Touched:Fire(player.Character.PrimaryPart)
	reject(pendingSign.Enabled, "Collect Zone touch hides the sign after banking cash")
	checkSnapshotIncome(updates[player], 1, "Touch collection after rebirth")
	tick(1)
	expect(pendingSign.Enabled, "Pending cash becomes visible again after another tick")
	live.cash = catalog.getRebirthTier(2).requiredCash
	Base.rebirth(player)
	expect(
		#placedBobas:GetChildren() == 3
			and not firstCustomer.Parent
			and not firstCup.Parent
			and not thirdCup.Parent
			and #updates[player].pedestals == 3,
		"Rebirth clears old customers and respawns the kept cups"
	)
	reject(pendingSign.Enabled, "rebirth hides the pending cash sign")
	checkSnapshotIncome(updates[player], 2, "Rebirth after customer deposits")
	for slot = 1, catalog.MaxSlots do
		local anchor = anchorAt(slot)
		local host = anchor:FindFirstChild("PromptPoint") or anchor
		expect(host.PlacePrompt.Enabled == (slot > 3), "Rebirth refreshes PlacePrompt " .. slot)
	end

	first.Parent = customers
	depositSample(1, 4, false)
	expect(#placedBobas:GetChildren() == 5, "A new customer and cup join the three kept cups before leaving")
	checkCustomerParts(assert(placedBobas:FindFirstChild("Customer_1")))
	customers:Destroy()
	second:Destroy()
end

local function countRareAndMutated(rush: boolean): (number, number)
	local seed = 197
	local function random(): number
		seed = seed * 16807 % 2147483647
		return seed / 2147483647
	end
	local rare, mutated = 0, 0
	for _ = 1, 2000 do
		if Runway.pickBoba(zoneId, rush, random).rarity == "Rare" then
			rare += 1
		end
		if Runway.pickMutation(rush, random).id ~= "Normal" then
			mutated += 1
		end
	end
	return rare, mutated
end

local normalRare, normalMutated = countRareAndMutated(false)
local rushRare, rushMutated = countRareAndMutated(true)
expect(rushRare > normalRare and rushMutated > normalMutated, "Rush Hour boosts rare Bobas and mutations")

local bonk = {
	now = 10,
	lastBonkAt = 8.5,
	cooldown = 1.5,
	attackerZ = boundary + 2,
	targetZ = boundary + 1,
	safeZoneZ = boundary,
	distance = 8,
	maxDistance = 8,
	targetCarrying = true,
}
expect(Runway.canBonk(bonk), "Bat accepts nearby carrier on runway after cooldown")
local invalidBonks: { { [string]: number } } =
	{ { attackerZ = boundary }, { targetZ = boundary }, { distance = 8.01 }, { lastBonkAt = 8.6 } }
for _, case in invalidBonks do
	local changed: { [string]: any } = table.clone(bonk)
	for key, value in case do
		changed[key] = value
	end
	local field = next(case)
	reject(Runway.canBonk(changed), "invalid bat hit " .. tostring(field))
end
local emptyTarget: { [string]: any } = table.clone(bonk)
emptyTarget.targetCarrying = false
reject(Runway.canBonk(emptyTarget), "bat target has no Boba")

local function grabFromRunway(who: any, originZoneId: string?)
	local available = pickupInZone(nil, originZoneId)
	movePlayer(who, available:GetPivot().Position + Vector3.new(0, 2, 0))
	persistence.grabPickup(who, available, available:GetAttribute("PickupId"))
	expect(State.getState(who).carrying, "Player grabs a runway pickup")
end

local starterBat = bat:Clone()
starterBat.Parent = attacker.Backpack
Runway.onCharacterAdded(attacker, attacker.Character)
Runway.onCharacterAdded(attacker, attacker.Character)
Runway.onCharacterAdded(player, player.Character)
local equipped = attacker.Backpack.BobaStrawBat
expect(equipped and not equipped.Handle.Anchored, "Fallback bat has an unanchored handle")
expect(equipped == starterBat and equipped.Activated:ListenerCount() == 1, "StarterPack bat is adopted and wired once")
local rival = players[3]
grabFromRunway(player)
local victimPosition = player.Character:GetPivot().Position
movePlayer(attacker, victimPosition + Vector3.new(5, 0, 0))
movePlayer(rival, victimPosition + Vector3.new(3, 0, 0))
equipped.Activated:Fire()
expect(live.carrying, "A bat in the Backpack cannot hit")
equipped.Parent = attacker.Character
local countBefore = #activeBobas:GetChildren()
local attackerToasts = toastCounts[attacker] or 0
equipped.Activated:Fire()
expect(
	not live.carrying and persistence.noCarryVisual(player) and #activeBobas:GetChildren() == countBefore + 1,
	"Equipped bat knocks a carrier 5 studs away past a non-carrier 2 studs away"
)
expect(
	toasts[player] == "A straw bat knocked your Boba loose!" and toasts[attacker] == "You knocked a Boba loose!",
	"Both players receive bat feedback"
)
expect(toastCounts[attacker] == attackerToasts + 1, "One activation of the adopted bat produces one bonk")
Runway.grab(player, pickupInZone())
reject(live.carrying, "bonked player is locked out of re-grabbing")

local position = Vector3.new(0, 0, boundary + 3)
local zone = { id = zoneId, position = position, minZ = boundary, maxZ = boundary + 48 }
local zone2Id = catalog.Zones[2].id
local carrier = { player = player, position = position, carrying = true, originZoneId = zone2Id :: string? }
reject(Barista.decideTarget(zone, { carrier }, boundary), "Zone 1 ignores a Zone 2 Boba carrier inside Zone 1")
carrier.originZoneId = zoneId
carrier.carrying = false
reject(Barista.decideTarget(zone, { carrier }, boundary), "Barista ignores a player without a Boba")
carrier.carrying = true
carrier.position = Vector3.new(0, 3, boundary + 49)
expect(Barista.decideTarget(zone, { carrier }, boundary) == carrier, "Barista pursues its own Boba outside its zone")
carrier.position = Vector3.new(0, 3, boundary)
reject(Barista.decideTarget(zone, { carrier }, boundary), "Barista disengages at the Safe Zone line")
carrier.originZoneId = nil
carrier.position = Vector3.new(0, 3, boundary + 48)
expect(
	Barista.decideTarget(zone, { carrier }, boundary) == carrier,
	"Unknown origin uses the inclusive upper floor bound"
)
carrier.position = Vector3.new(0, 3, boundary + 49)
reject(Barista.decideTarget(zone, { carrier }, boundary), "Unknown origin outside the floor bounds is ignored")
carrier.position = position
reject(
	Barista.decideTarget({ id = zoneId, position = position }, { carrier }, boundary),
	"Barista without floor bounds ignores unknown origins"
)
reject(Barista.canContactBonk(5.01, 10), "Barista out of contact range")
reject(Barista.canContactBonk(5, 10, 9), "Barista cooldown")

do
	for _, offset in
		{
			Vector3.zero,
			Vector3.new(12, 0, -100),
			Vector3.new(-12, 0, 100),
			Vector3.new(3e38, 0, -3e38),
			Vector3.new(-3e38, 0, 3e38),
		}
	do
		local velocity = Barista.knockbackVelocity(-offset, offset)
		local horizontalSpeed = math.sqrt(velocity.X ^ 2 + velocity.Z ^ 2)
		expect(
			velocity.Z < 0 and velocity.Y == 18 and math.abs(horizontalSpeed - 37) < 0.001,
			"Knockback is finite with controlled speed toward the Safe Zone"
		)
		expect(math.sign(velocity.X) == math.sign(offset.X), "Knockback lateral direction follows the hit offset")
	end
end

tick(2)
grabFromRunway(player)
local swingPosition = Vector3.new(0, 2, boundary + 3)
movePlayer(attacker, swingPosition)
movePlayer(rival, swingPosition + Vector3.new(2, 0, 0))
movePlayer(player, swingPosition - Vector3.new(0, 0, 5))
countBefore = #activeBobas:GetChildren()
equipped.Activated:Fire()
expect(
	live.carrying and player.Character:FindFirstChild("HeldBoba") and #activeBobas:GetChildren() == countBefore,
	"Safe Zone protects the carrier 5 studs away with a non-carrier 2 studs from the attacker"
)

local barista = activeBaristas[zoneId]
local baristaPosition = barista:GetPivot().Position
local alert = assert(barista:FindFirstChild("AggroAlert", true))
local sleepAlert = assert(barista:FindFirstChild("SleepAlert", true))
local walkSpeed = barista.Humanoid.WalkSpeed
local function rigIsSleeping(): boolean
	return sleepAlert.Enabled and not alert.Enabled and barista.Humanoid.WalkSpeed == walkSpeed
end
expect(
	alert.Adornee == barista.Head
		and alert.StudsOffset == Vector3.new(0, 3.5, 0)
		and alert:FindFirstChildOfClass("TextLabel").Text == "!",
	"Rigged Barista has an alert above its head"
)
expect(
	catalog.Zones[1].chaseSpeed == 10.62 and catalog.Zones[1].chaseSpeed < catalog.SpeedLevels[1].walkSpeed,
	"Zone 1 chase speed is 10.62, below starter WalkSpeed"
)
heartbeat:Fire(0.2)
reject(not rigIsSleeping(), "a carrier in the Safe Zone cannot wake a sleeping Barista")
movePlayer(rival, baristaPosition + Vector3.new(8, 0, 0))
heartbeat:Fire(0.2)
reject(not rigIsSleeping(), "a non-carrier in the zone cannot wake a sleeping Barista")
movePlayer(player, baristaPosition + Vector3.new(12, 0, 0))
local previousMove = barista.Humanoid:GetAttribute("MoveTarget")
heartbeat:Fire(0.2)
expect(
	alert.Enabled
		and not sleepAlert.Enabled
		and math.abs(barista.Humanoid.WalkSpeed - catalog.Zones[1].chaseSpeed) < 0.001,
	"Rigged Barista shows the alert and speeds up during a chase"
)
expect(
	barista:GetPivot().Position == baristaPosition
		and barista:GetPivot().LookVector.X > 0.99
		and barista.Humanoid:GetAttribute("MoveTarget") == previousMove,
	"The rigged Bobarista faces the target and stays still on wake"
)
tick(0.2)
heartbeat:Fire(0.2)
expect(barista.Humanoid:GetAttribute("MoveTarget") == previousMove, "The rig holds during the wake beat")
tick(0.21)
heartbeat:Fire(0.21)
expect(
	barista.Humanoid:GetAttribute("MoveTarget") == player.Character:GetPivot().Position,
	"The rig starts moving after the wake beat"
)
do
	local fallback = activeBaristas[zone2Id]
	local aggro = assert(fallback:FindFirstChild("AggroAlert", true))
	local sleep = assert(fallback:FindFirstChild("SleepAlert", true))
	local home = fallback:GetPivot()
	local speed = fallback.Humanoid.WalkSpeed
	local chaseSpeed = catalog.getZone(zone2Id).chaseSpeed
	local chaseTarget = home.Position + Vector3.new(18, 0, 0)
	movePlayer(player, chaseTarget)
	heartbeat:Fire(0.2)
	reject(aggro.Enabled or not sleep.Enabled, "Zone 2 sleeps when a Zone 1 Boba enters Zone 2")
	expect(alert.Enabled and not sleepAlert.Enabled, "Zone 1 keeps chasing its Boba into Zone 2")

	local safePosition = Vector3.new(0, 2, boundary)
	movePlayer(player, safePosition)
	heartbeat:Fire(0.2)
	expect(live.carrying, "Crossing the Safe Zone line prevents a Barista hit")
	expect(rigIsSleeping(), "Crossing SafeZoneZ puts the rigged Barista back to sleep")

	grabFromRunway(rival, zone2Id)
	expect(catalog.getBoba(State.getState(rival).carrying.bobaId).zoneId == zone2Id, "Rival steals a Zone 2 Boba")
	movePlayer(rival, chaseTarget)
	heartbeat:Fire(0.2)
	expect(
		aggro.Enabled
			and not sleep.Enabled
			and fallback:GetPivot().Position == home.Position
			and fallback:GetPivot().LookVector.X > 0.99,
		"Zone 2 immediately wakes and faces the carrier"
	)
	movePlayer(rival, safePosition)
	heartbeat:Fire(0.2)
	expect(
		sleep.Enabled and not aggro.Enabled and cframesMatch(fallback:GetPivot(), home),
		"Losing the target during the wake beat sends the Bobarista back to sleep"
	)
	movePlayer(rival, chaseTarget)
	heartbeat:Fire(0.2)
	tick(0.2)
	heartbeat:Fire(0.2)
	expect(fallback:GetPivot().Position == home.Position, "The fallback stays still during the wake beat")
	tick(0.21)
	heartbeat:Fire(0.21)
	expect(fallback:GetPivot().Position.X > home.Position.X, "The fallback starts moving after 0.4 seconds")
	local afterWake = fallback:GetPivot().Position
	tick(0.2)
	heartbeat:Fire(0.2)
	expect(
		math.abs((fallback:GetPivot().Position - afterWake).Magnitude - chaseSpeed * 0.2) < 0.001,
		"Zone 2 moves at chase speed after waking"
	)
	for _, entry in catalog.Zones do
		if entry.id ~= zone2Id then
			local other = activeBaristas[entry.id]
			reject(other:FindFirstChild("AggroAlert", true).Enabled, "Zone 2 theft leaves " .. entry.id .. " asleep")
			expect(
				other:FindFirstChild("SleepAlert", true).Enabled,
				"Zone 2 theft leaves the other sleep alerts visible"
			)
		end
	end

	movePlayer(rival, baristaPosition + Vector3.new(12, 0, 0))
	heartbeat:Fire(0.2)
	expect(aggro.Enabled and not sleep.Enabled, "Zone 2 keeps chasing its Boba through Zone 1")
	expect(
		rigIsSleeping() and sleepAlert:FindFirstChildOfClass("TextLabel").Text == "ZZZ",
		"Zone 1 stays asleep as the Zone 2 carrier runs past"
	)
	local beforeReturn = fallback:GetPivot().Position
	movePlayer(rival, safePosition)
	heartbeat:Fire(0.2)
	expect(
		not aggro.Enabled and math.abs((fallback:GetPivot().Position - beforeReturn).Magnitude - speed * 0.2) < 0.001,
		"Crossing SafeZoneZ sends the fallback Barista home at walk speed"
	)
	reject(sleep.Enabled, "returning Barista stays awake away from home")
	movePlayer(rival, chaseTarget)
	local beforeReaggro = fallback:GetPivot().Position
	heartbeat:Fire(0.2)
	expect(
		aggro.Enabled
			and not sleep.Enabled
			and math.abs((fallback:GetPivot().Position - beforeReaggro).Magnitude - chaseSpeed * 0.2) < 0.001,
		"Re-aggro from returning resumes movement immediately"
	)

	movePlayer(rival, safePosition)
	for _ = 1, 5 do
		heartbeat:Fire(0.2)
	end
	expect(
		sleep.Enabled and not aggro.Enabled and cframesMatch(fallback:GetPivot(), home),
		"Returning fallback Barista parks at home facing -Z and falls asleep"
	)
	expect(Runway.dropCarriedBoba(rival, "barista"), "Return the Zone 2 Boba for later checks")
end
movePlayer(player, baristaPosition + Vector3.new(12, 0, 0))
heartbeat:Fire(0.2)
expect(alert.Enabled, "Alert is active before contact")
movePlayer(player, barista:GetPivot().Position + Vector3.new(0, 2, 0))
do
	local root = player.Character.PrimaryPart
	local humanoid = player.Character.Humanoid
	local dropCarriedBoba = Runway.dropCarriedBoba
	local attempted = false
	Runway.dropCarriedBoba = function(who: Player, reason: string)
		attempted = who == player and reason == "barista"
		return false
	end
	root.AssemblyLinearVelocity = Vector3.zero
	humanoid.PlatformStand = false
	heartbeat:Fire(0.2)
	Runway.dropCarriedBoba = dropCarriedBoba
	expect(attempted and live.carrying, "Contact attempts a drop and preserves the Boba when the drop fails")
	reject(
		humanoid.PlatformStand or root.AssemblyLinearVelocity ~= Vector3.zero,
		"A failed Barista bonk applies neither knockback nor tumble"
	)
end
heartbeat:Fire(0.2)
expect(
	not live.carrying
		and persistence.noCarryVisual(player)
		and toasts[player] == "An Angry Bobarista knocked your Boba loose!",
	"Bobarista contact drops the carried Boba and removes the held cup"
)
expect(rigIsSleeping(), "Bonking puts the rigged Barista back to sleep at home")
do
	local velocity = player.Character.PrimaryPart.AssemblyLinearVelocity
	local humanoid = player.Character.Humanoid
	expect(velocity.Z < 0 and velocity.Y > 0, "Contact bonk applies knockback toward the Safe Zone")
	expect(humanoid.PlatformStand, "Contact bonk starts a tumble")
	tick(0.6)
	reject(humanoid.PlatformStand, "Contact tumble ends after 0.6 seconds")
	expect(humanoid:GetAttribute("LastState") == "GettingUp", "Contact tumble requests the GettingUp state")

	Barista.applyTumble(humanoid)
	tick(0.4)
	Barista.applyTumble(humanoid)
	tick(0.25)
	expect(humanoid.PlatformStand, "The first timer leaves the refreshed tumble active")
	tick(0.35)
	reject(humanoid.PlatformStand, "The refreshed tumble ends on the second timer")

	local model = make("Model", "TumbleTest")
	for _, condition in { "dead", "unparented" } do
		local interrupted = make("Humanoid", "Humanoid", model)
		interrupted.Health = 100
		Barista.applyTumble(interrupted)
		expect(interrupted.PlatformStand, "Tumble starts before the Humanoid becomes " .. condition)
		if condition == "dead" then
			interrupted.Health = 0
		else
			interrupted.Parent = nil
		end
		tick(0.6)
		reject(interrupted:GetAttribute("LastState"), "Recovery skips GettingUp for a " .. condition .. " Humanoid")
	end
end

reject(runtime:FindFirstChild("BonkBurst", true), "both bonk sources work without a burst prefab")
reject(runtime:FindFirstChild("RarityBeam", true), "all rarities spawn without a beam prefab")

tick(2)
grabFromRunway(player)
local oldCharacter = player.Character
local weld = assert(persistence.checkHeldBoba(player, oldCharacter.RightHand):FindFirstChildOfClass("WeldConstraint"))
local previousPickups = activeBobas:GetChildren()
movePlayer(player, Vector3.new(0, 2, boundary - 2))
oldCharacter.Humanoid.Health = 0
oldCharacter.Humanoid.Died:Fire()
expect(
	not live.carrying and persistence.noCarryVisual(player) and persistence.poseTracks[oldCharacter.Humanoid].Destroyed,
	"Death cleans the held cup and pose and drops the Boba"
)
expect(weld.Parent == nil, "Death destroys the carry weld")
local droppedOnRunway = false
for _, dropped in activeBobas:GetChildren() do
	if not table.find(previousPickups, dropped) then
		droppedOnRunway = dropped:GetPivot().Position.Z > boundary
		break
	end
end
expect(droppedOnRunway, "Death inside the Safe Zone drops the Boba strictly on the runway side")

Runway.onCharacterRemoving(player, oldCharacter)
local respawn = oldCharacter:Clone()
respawn.Humanoid.Health = 100
player.Character = respawn
Runway.onCharacterAdded(player, respawn)
grabFromRunway(player)
do
	local held = persistence.checkHeldBoba(player, respawn.RightHand)
	Runway.onCharacterRemoving(player, respawn)
	expect(held.Parent == nil and not live.carrying, "Character removal drops and cleans the held cup")
	grabFromRunway(player)
	held = persistence.checkHeldBoba(player, respawn.RightHand)
	local pose = persistence.poseTracks[respawn.Humanoid]
	live.carrying = nil
	Runway.onCharacterRemoving(player, respawn)
	expect(
		held.Parent == nil
			and pose.Destroyed
			and respawn.ChildAdded:ListenerCount() == 0
			and respawn.ChildRemoved:ListenerCount() == 0,
		"Character removal cleans the cup, pose and equip connections even if carry state is missing"
	)
	grabFromRunway(player)
	held = persistence.checkHeldBoba(player, respawn.RightHand)
	local nextCharacter = respawn:Clone()
	player.Character = nextCharacter
	local extra = held:Clone()
	extra.Parent = player.Backpack
	Runway.removePlayer(player)
	expect(
		held.Parent == nil and extra.Parent == nil and persistence.noCarryVisual(player),
		"Leave cleans both Characters and the Backpack"
	)
end
Base.removePlayer(player, live)
State.removePlayer(player)
expect(not live.carrying and not live.baseId and #carriedTools(player) == 0, "Leaving releases carry and base")
checkPlacePrompts(bases.Base_1, 0)
reject(#placedBobas:GetChildren() > 0, "leaving removes both the customer and cup")
reject(pendingSign.Parent, "leaving removes the pending cash sign")

local vfx = make("Folder", "VFX", assets)
local bonkPrefab = make("Attachment", "BonkBurst", vfx)
local bonkEmitter = make("ParticleEmitter", "Sparks", bonkPrefab)
bonkEmitter:SetAttribute("EmitCount", 7)
local depositPrefab = make("Folder", "DepositBurst", vfx)
local depositPart = part("Core", depositPrefab, 0, 0, 0)
depositPart.Anchored = false
depositPart.CanCollide = true
make("ParticleEmitter", "Sparkles", depositPart)
make("Beam", "RarityBeam", vfx)

-- Reuse the actual bat and Barista entry points with optional assets installed.
local victim = rival
local victimState = State.getState(victim)
grabFromRunway(victim)
local hitPosition = victim.Character:GetPivot().Position
movePlayer(attacker, hitPosition + Vector3.new(3, 0, 0))
equipped.Activated:Fire()
local batBurst = assert(runtime:FindFirstChild("BonkBurst", true))
expect(not victimState.carrying and batBurst.Parent.CFrame.Position == hitPosition, "Bat burst appears at the hit")
expect(emitted[batBurst.Sparks] == 7 and cleanup[batBurst.Parent] == clock + 2, "Bat emit count and Debris lifetime")
tick(2)
expect(batBurst.Parent == nil, "Debris removes the burst and its host")

grabFromRunway(victim)
hitPosition = barista:GetPivot().Position + Vector3.new(0, 2, 0)
movePlayer(victim, hitPosition)
heartbeat:Fire(0.2)
local baristaBurst = assert(runtime:FindFirstChild("BonkBurst", true))
expect(
	not victimState.carrying and baristaBurst.Parent.CFrame.Position == hitPosition,
	"Barista burst appears at the hit"
)
expect(
	emitted[baristaBurst.Sparks] == 7 and cleanup[baristaBurst.Parent] == clock + 2,
	"Barista burst emits and cleans up"
)
tick(2)
grabFromRunway(victim)
movePlayer(victim, barista:GetPivot().Position + Vector3.new(12, 0, 0))
persistence.checkHeldBoba(victim)
reject(victim.Character.Humanoid:FindFirstChildOfClass("Animator"), "Missing Animate skips the hold pose")
heartbeat:Fire(0.2)
expect(alert.Enabled, "Barista is chasing before a manual drop")
expect(Runway.dropCarriedBoba(victim, "manual"), "Manual drop succeeds with VFX present")
expect(persistence.noCarryVisual(victim), "Manual drop destroys the held cup")
heartbeat:Fire(0.2)
expect(rigIsSleeping(), "A manual drop puts the rigged Barista back to sleep on the next AI step")
reject(runtime:FindFirstChild("BonkBurst", true), "manual drop does not play a bonk burst")
reject(Runway.dropCarriedBoba(victim, "bonk"), "bonk without a carried cup does not succeed")
reject(runtime:FindFirstChild("BonkBurst", true), "failed bonk does not play a burst")

grabFromRunway(victim)
local victimBase = bases[victimState.baseId]
persistence.elapseReturnTime(victim)
movePlayer(victim, victimBase.Pedestals.Pedestal_1.SlotAnchor.Position)
victimBase.Pedestals.Pedestal_1.SlotAnchor.PlacePrompt.Triggered:Fire(victim)
local depositBurst = assert(runtime:FindFirstChild("DepositBurst"))
expect(
	not victimState.carrying and depositBurst.Core.CFrame == victimBase.Pedestals.Pedestal_1.SlotAnchor.CFrame,
	"Deposit burst appears at the chosen pedestal"
)
expect(
	emitted[depositBurst.Core.Sparkles] == 12
		and depositBurst.Core.Anchored
		and not depositBurst.Core.CanCollide
		and cleanup[depositBurst] == clock + 2,
	"Folder burst emits the default count and uses noncolliding anchored parts"
)
tick(2)
reject(runtime:FindFirstChild("DepositBurst"), "deposit burst expires")

local rarityCases = {
	{ id = "classic_milk_tea", beam = false },
	{ id = "honey_pearl_tea", beam = false },
	{ id = "matcha_latte", beam = false },
	{ id = "brown_sugar_tiger", beam = false },
	{ id = "taro_pearl", beam = true },
	{ id = "midnight_galaxy", beam = true },
}
local function dropRarity(id: string): any
	return spawnTestPickup(victim, id, "Normal")
end

local legendaryPickup
for _, case in rarityCases do
	local rarityPickup = dropRarity(case.id)
	local beam = rarityPickup:FindFirstChild("RarityBeam", true)
	if case.beam then
		expect(
			beam
				and beam.Parent == rarityPickup.PrimaryPart
				and beam.Attachment0.Parent == rarityPickup.PrimaryPart
				and beam.Attachment1.Parent == rarityPickup.PrimaryPart,
			"Beam has both endpoints on the pickup for " .. case.id
		)
	else
		reject(beam, "no beam for " .. case.id)
	end
	if case.id == "taro_pearl" then
		legendaryPickup = rarityPickup
	end
end

do
	local grabbedBeam = legendaryPickup.PrimaryPart.RarityBeam
	movePlayer(victim, legendaryPickup:GetPivot().Position + Vector3.new(0, 2, 0))
	Runway.grab(victim, legendaryPickup:GetAttribute("PickupId"))
	expect(victimState.carrying and grabbedBeam.Parent == nil, "Grabbing destroys the pickup beam")
	reject(persistence.checkHeldBoba(victim):FindFirstChild("RarityBeam", true), "carry clone has no rarity beam")
	expect(Runway.dropCarriedBoba(victim, "manual"), "Legendary Boba returns to the runway")
	local legendaryZone = catalog.Zones[3].id
	local legendaryPad = runwayMap[legendaryZone].SpawnPads.Pad_1
	local legendaryFrame = legendaryPad.CFrame * CFrame.new(0, legendaryPad.Size.Y / 2, 0)
	for _, candidate in activeBobas:GetChildren() do
		if cframesMatch(candidate:GetPivot(), legendaryFrame) then
			movePlayer(victim, legendaryFrame.Position + Vector3.new(0, 2, 0))
			persistence.grabPickup(victim, candidate)
			break
		end
	end
	expect(victimState.carrying, "Grabbing a Legendary pad cup frees a pad")
	local beforeRefill = activeBobas:GetChildren()
	tick(6)
	local refilledBeam
	for _, candidate in activeBobas:GetChildren() do
		if cframesMatch(candidate:GetPivot(), legendaryFrame) and not table.find(beforeRefill, candidate) then
			refilledBeam = candidate:FindFirstChild("RarityBeam", true)
		end
	end
	expect(refilledBeam, "A scheduled Legendary refill spawns with a beam")
	expect(Runway.dropCarriedBoba(victim, "manual"), "Legendary pad cup drops to the floor")
	for _ = 1, 2 do
		dropRarity("taro_pearl")
	end
	expect(refilledBeam:IsDescendantOf(activeBobas), "Floor drops preserve the scheduled pad pickup and its beam")
	for _, instance in engine.Workspace:GetDescendants() do
		if instance.Name == "RarityBeam" then
			expect(instance:IsDescendantOf(activeBobas), "Every live rarity beam belongs to a runway pickup")
		end
	end
end

-- A bare emitter needs a host even when Runtime, Debris, and the pedestal anchor are missing.
depositPrefab:Destroy()
local bareDeposit = make("ParticleEmitter", "DepositBurst", vfx)
bareDeposit.Enabled = false
bareDeposit:SetAttribute("MissingEmit", true)
local debris = engine.Debris
engine.Debris = nil
runtime.Parent = nil
grabFromRunway(victim)
persistence.elapseReturnTime(victim)
movePlayer(victim, victimBase.CollectZone.Position + Vector3.new(0, 2, 0))
Base.deposit(victim)
local fallbackBurst = assert(engine.Workspace:FindFirstChild("DepositBurst", true))
expect(
	fallbackBurst.Parent.Parent == engine.Workspace
		and fallbackBurst.Parent.CFrame == victimBase.CollectZone.CFrame
		and fallbackBurst.Enabled,
	"Deposit without Runtime or an anchor hosts the emitter at the Collect Zone and falls back to Enabled"
)
tick(0.1)
reject(fallbackBurst.Enabled, "fallback emission is disabled after a brief pulse")
tick(2)
reject(engine.Workspace:FindFirstChild("DepositBurst", true), "delayed cleanup removes the burst without Debris")
runtime.Parent = engine.Workspace
engine.Debris = debris

for _, reason in { "death", "leave" } do
	grabFromRunway(victim)
	expect(Runway.dropCarriedBoba(victim, reason), reason .. " drop succeeds with VFX present")
	reject(runtime:FindFirstChild("BonkBurst", true), reason .. " drop does not play a bonk burst")
end

vfx.RarityBeam:Destroy()
for _, class in { "Attachment", "ParticleEmitter" } do
	local prefab = make(class, "RarityBeam", vfx)
	local rarePickup = dropRarity("taro_pearl")
	local effect = rarePickup.PrimaryPart:FindFirstChild("RarityBeam")
	expect(effect and effect:IsA(class), class .. " rarity prefab mounts directly on the pickup part")
	prefab:Destroy()
end

local classic = dropRarity("classic_milk_tea")
local prompt = checkGrabPrompt(classic, 0)
local classicPosition = classic:GetPivot().Position
movePlayer(victim, classicPosition + Vector3.new(13, 0, 0))
prompt.Triggered:Fire(victim, 0)
reject(victimState.carrying or classic.Parent ~= activeBobas, "distant prompt trigger leaves the pickup available")
movePlayer(victim, classicPosition + Vector3.new(0, 2, 0))
local templatePrompt = make("ProximityPrompt", "TemplatePrompt", bobas[catalog.Bobas[1].assetName].PrimaryPart)
roblox.implementMethod("Humanoid", "EquipTool", function(humanoid: any, tool: any)
	local owner = playerService:GetPlayerFromCharacter(humanoid.Parent)
	assert(tool.Parent == owner.Backpack, "EquipTool should receive a tool in the Backpack")
	persistence.reparentTool(tool, humanoid.Parent)
	humanoid:SetAttribute("EquippedToolName", tool.Name)
end)
do
	local character = victim.Character
	local right = part("Right Arm", character, 3, 4, 5)
	local left = part("Left Arm", character, -3, 4, 5)
	local animate = make("LocalScript", "Animate", character)
	local animation = make("Animation", "ToolNoneAnim", make("StringValue", "toolnone", animate))
	animation:SetAttribute("FailLoad", true)
	prompt.Triggered:Fire(victim, 0)
	local held = persistence.checkHeldBoba(victim, right)
	expect(
		cframesMatch(held.Cup:GetPivot(), right.CFrame * CFrame.new(0, -right.Size.Y / 2, 0)),
		"The R6 cup rests at the end of the right arm"
	)
	reject(
		persistence.poseTracks[character.Humanoid],
		"A failed animation load leaves the carry in hand without a pose"
	)
	local tool = make("Tool", "Gear", victim.Backpack)
	persistence.reparentTool(tool, character)
	persistence.checkHeldBoba(victim, left)
	right:Destroy()
	left:Destroy()
	persistence.reparentTool(tool, victim.Backpack)
	persistence.checkHeldBoba(victim)
	persistence.reparentTool(tool, character)
	persistence.checkHeldBoba(victim)
	persistence.reparentTool(tool, victim.Backpack)
	tool:Destroy()
	animate:Destroy()
end
templatePrompt:Destroy()
expect(
	victimState.carrying and victimState.carrying.bobaId == "classic_milk_tea",
	"Nearby prompt grabs Classic Milk Tea"
)
expect(classic.Parent == nil and prompt.Parent == nil, "Grabbing destroys the pickup and its prompt")
persistence.checkHeldBoba(victim)

local otherPickup = pickupInZone()
local otherPrompt = checkGrabPrompt(otherPickup)
local originalCarry = victimState.carrying
movePlayer(victim, otherPickup:GetPivot().Position + Vector3.new(0, 2, 0))
otherPrompt.Triggered:Fire(victim, 0)
reject(victimState.carrying ~= originalCarry or otherPickup.Parent ~= activeBobas, "already carrying blocks a prompt")

local previousCharacter = attacker.Character
Runway.onCharacterRemoving(attacker, previousCharacter)
local newCharacter = previousCharacter:Clone()
attacker.Character = newCharacter
bat.Handle.Name = "Straw"
bat.RequiresHandle = true
Runway.onCharacterAdded(attacker, newCharacter)
local respawnBat = attacker.Backpack.BobaStrawBat
expect(respawnBat ~= equipped and respawnBat.Straw:IsA("BasePart"), "Respawn clones the handleless bat")
reject(respawnBat.RequiresHandle, "a differently named bat part does not satisfy RequiresHandle")
respawnBat.Parent = newCharacter
Runway.onCharacterAdded(attacker, newCharacter)
expect(
	respawnBat.Parent == newCharacter and respawnBat.Activated:ListenerCount() == 1,
	"Equipped respawn bat stays wired once"
)
movePlayer(attacker, victim.Character:GetPivot().Position + Vector3.new(3, 0, 0))
local beforeDrop = activeBobas:GetChildren()
attackerToasts = toastCounts[attacker]
respawnBat.Activated:Fire()
expect(not victimState.carrying and toastCounts[attacker] == attackerToasts + 1, "Respawned bat bonks once")

local respawnedPickup
for _, candidate in activeBobas:GetChildren() do
	if not table.find(beforeDrop, candidate) then
		respawnedPickup = candidate
		break
	end
end
expect(
	respawnedPickup and respawnedPickup:GetAttribute("BobaId") == "classic_milk_tea",
	"Bonk drops the Boba on the runway"
)
local freshPrompt = checkGrabPrompt(respawnedPickup, 0)
expect(freshPrompt ~= prompt, "Dropped Boba has a fresh enabled prompt")
movePlayer(victim, respawnedPickup:GetPivot().Position + Vector3.new(0, 2, 0))
freshPrompt.Triggered:Fire(victim, 0)
reject(victimState.carrying or respawnedPickup.Parent ~= activeBobas, "bonk lockout blocks a nearby prompt trigger")
tick(1.5)
freshPrompt.Triggered:Fire(victim, 0)
expect(victimState.carrying and freshPrompt.Parent == nil, "Dropped Boba can be grabbed by prompt after lockout")

do
	local carrier = players[4]
	local carrierState = State.getState(carrier)
	local originZone = runwayMap[catalog.Zones[5].id]
	local padA, padB = originZone.SpawnPads.Pad_1, originZone.SpawnPads.Pad_2
	padA.CFrame *= CFrame.Angles(0, math.rad(20), 0)
	local function padTop(pad: BasePart): CFrame
		return pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)
	end
	local frameA, frameB = padTop(padA), padTop(padB)
	local hit = CFrame.new(-8, 3, boundary + 2)
	local floor = runwayMap[zoneId].Floor
	local floorDrop = CFrame.new(hit.X, floor.Position.Y + floor.Size.Y / 2, hit.Z)
	local function grabCup(who: any, cup: any)
		local id = cup:GetAttribute("PickupId")
		movePlayer(who, cup:GetPivot().Position + Vector3.new(0, 2, 0))
		persistence.grabPickup(who, cup)
		assert(State.getState(who).carrying.pickupId == id)
	end
	local function pickupsAt(frame: CFrame): { any }
		local matches = {}
		for _, cup in activeBobas:GetChildren() do
			if cframesMatch(cup:GetPivot(), frame) then
				table.insert(matches, cup)
			end
		end
		return matches
	end
	local function cupAt(frame: CFrame): any
		local matches = pickupsAt(frame)
		assert(#matches == 1, "Expected exactly one pickup at " .. tostring(frame.Position))
		return matches[1]
	end
	local function originPadCount(): number
		return #pickupsAt(frameA) + #pickupsAt(frameB)
	end
	local function dropNew(who: any, reason: string, frame: CFrame, lockout: number?): any
		local before = activeBobas:GetChildren()
		expect(Runway.dropCarriedBoba(who, reason, frame, lockout), reason .. " spawns the carried Boba")
		local spawned
		for _, cup in activeBobas:GetChildren() do
			if not table.find(before, cup) then
				assert(not spawned, "Drop should spawn only one pickup")
				spawned = cup
			end
		end
		return assert(spawned)
	end
	local function checkReturn(returned: any, carrying: any, frame: CFrame, floorDrop: boolean?): any
		expect(
			returned:GetAttribute("BobaId") == carrying.bobaId
				and returned:GetAttribute("Mutation") == carrying.mutation,
			"Barista return preserves BobaId and Mutation"
		)
		expect(cframesMatch(returned:GetPivot(), frame), "Barista return matches the target frame")
		expect(
			returned:GetAttribute("ZoneId") == originZone.Name
				and returned:FindFirstChild("RarityBeam", true)
				and originPadCount() <= 2,
			"Secret return has a rarity beam and stays within the origin zone cap"
		)
		return checkGrabPrompt(returned, if floorDrop then 0 else 1.5)
	end

	-- Empty the deep zone so its next refill starts with two known pad pickups.
	for _, cup in activeBobas:GetChildren() do
		if cup.Parent == activeBobas and cup:GetAttribute("ZoneId") == originZone.Name then
			grabCup(carrier, cup)
			assert(Runway.dropCarriedBoba(carrier, "manual", hit))
		end
	end
	make("Beam", "RarityBeam", vfx)
	tick(6)
	local original = cupAt(frameA)
	local originalPrompt = original:FindFirstChild("GrabPrompt", true)
	grabCup(carrier, cupAt(frameB))
	assert(Runway.dropCarriedBoba(carrier, "manual", hit))
	expect(Runway.setEffectOnPickup(original, "Frosty"), "Set effect on the original pad pickup")
	grabCup(carrier, original)
	local carrying = carrierState.carrying
	expect(carrying.effect == "Frosty", "Grab preserves the original effect")
	movePlayer(carrier, hit.Position)
	local returned = dropNew(carrier, "barista", hit, 1.5)
	local returnedPrompt = checkReturn(returned, carrying, frameA)
	expect(
		returnedPrompt ~= originalPrompt
			and originalPrompt.Parent == nil
			and (returned:GetPivot().Position - hit.Position).Magnitude > 12,
		"Barista bonk creates a fresh prompt on the original pad far from the hit"
	)
	tick(6)
	expect(
		cupAt(frameA) == returned and cupAt(frameB) and originPadCount() == 2,
		"Refill respects the returned cup's pad"
	)

	grabCup(carrier, returned)
	carrying = carrierState.carrying
	expect(carrying.effect == "Frosty", "Bobarista return to original pad keeps the effect")
	tick(6)
	local occupant = cupAt(frameA)
	local occupantBeam = assert(occupant:FindFirstChild("RarityBeam", true))
	local occupantPrompt = assert(occupant:FindFirstChild("GrabPrompt", true))
	local otherPadCup = cupAt(frameB)
	returned = dropNew(carrier, "barista", hit)
	checkReturn(returned, carrying, frameA)
	expect(
		occupant.Parent == nil
			and occupantBeam.Parent == nil
			and occupantPrompt.Parent == nil
			and cupAt(frameB) == otherPadCup
			and originPadCount() == 2,
		"Returning to an occupied pad recycles its cup, prompt and beam"
	)

	grabCup(carrier, returned)
	carrying = carrierState.carrying
	expect(carrying.effect == "Frosty", "Bobarista return keeps the effect when it replaces the pad occupant")
	local helper = players[5]
	State.getState(helper).carrying = carrying
	local padless = dropNew(helper, "manual", padA.CFrame)
	returned = dropNew(carrier, "barista", hit)
	checkReturn(returned, carrying, frameA)
	expect(
		padless.Parent == activeBobas and cupAt(frameB) == otherPadCup,
		"A pad return leaves the floor pickup and the other pad cup"
	)

	-- Exercise the equipped Straw Bat with the victim far from their origin.
	grabCup(carrier, returned)
	expect(carrierState.carrying.effect == "Frosty", "Bobarista return keeps the effect alongside a floor pickup")
	movePlayer(carrier, hit.Position)
	movePlayer(attacker, hit.Position + Vector3.new(3, 0, 0))
	local beforeBat = activeBobas:GetChildren()
	respawnBat.Activated:Fire()
	local pvpDrop
	for _, cup in pickupsAt(floorDrop) do
		if not table.find(beforeBat, cup) then
			pvpDrop = cup
		end
	end
	expect(
		pvpDrop and not carrierState.carrying and pvpDrop:GetPivot().Position.Y >= floorDrop.Y,
		"Straw Bat drops at the victim's floor surface"
	)
	reject(#pickupsAt(frameA) ~= 0, "Straw Bat does not return the cup to the origin pad")
	grabCup(helper, pvpDrop)
	expect(State.getState(helper).carrying.effect == "Frosty", "PvP bonk drop keeps the effect")
	Runway.clearCarriedVisual(helper)
	State.getState(helper).carrying = nil

	tick(6)
	grabCup(carrier, cupAt(frameB))
	assert(Runway.dropCarriedBoba(carrier, "manual", hit))
	expect(Runway.setEffectOnPickup(cupAt(frameA), "Stormy"), "Set effect before a fallback return")
	grabCup(carrier, cupAt(frameA))
	carrying = carrierState.carrying
	padA:Destroy()
	returned = dropNew(carrier, "barista", hit)
	checkReturn(returned, carrying, frameB)
	expect(cupAt(frameB) == returned, "A destroyed origin pad redirects the cup to the free pad in its zone")

	for _, action in { "deposit", "manual", "removePlayer" } do
		grabCup(carrier, returned)
		carrying = carrierState.carrying
		if action == "deposit" then
			expect(carrying.effect == "Stormy", "Bobarista keeps the effect when it uses a free fallback pad")
		elseif action == "removePlayer" then
			expect(Runway.setEffectOnCarried(carrier, "Fizzy"), "Set an effect before leaving")
		end
		if action == "deposit" then
			persistence.elapseReturnTime(carrier)
			movePlayer(carrier, bases[carrierState.baseId].CollectZone.Position)
			Base.deposit(carrier)
		elseif action == "removePlayer" then
			movePlayer(carrier, hit.Position)
			Runway.removePlayer(carrier)
			returned = cupAt(frameB)
			expect(
				returned:GetAttribute("BobaId") == carrying.bobaId
					and returned:GetAttribute("Mutation") == carrying.mutation,
				"Leave returns the carried Boba to its pad"
			)
			-- Move the returned cup so the next drop checks only the carrier's cleared origin.
			grabCup(helper, returned)
			expect(State.getState(helper).carrying.effect == "Fizzy", "Leave returns the effect to the runway")
			assert(Runway.dropCarriedBoba(helper, "manual", hit))
		else
			movePlayer(carrier, hit.Position)
			assert(Runway.dropCarriedBoba(carrier, "manual", hit))
		end
		expect(not carrierState.carrying, action .. " clears the carried state")

		-- Seed state without grabbing to observe cleanup before another grab can overwrite the origin.
		carrierState.carrying = { bobaId = carrying.bobaId, mutation = "Gold", pickupId = carrying.pickupId }
		local groundCup = dropNew(carrier, "barista", hit)
		reject(
			not cframesMatch(groundCup:GetPivot(), floorDrop) or #pickupsAt(frameB) ~= 0,
			action .. " leaves no stale origin for a carry without a grab"
		)
		grabCup(carrier, groundCup)
		local newReturn = dropNew(carrier, "barista", hit)
		local firstZonePads = runwayMap[zoneId].SpawnPads
		expect(
			newReturn:GetAttribute("ZoneId") == zoneId
				and newReturn:GetAttribute("Mutation") == "Gold"
				and (
					cframesMatch(newReturn:GetPivot(), padTop(firstZonePads.Pad_1))
					or cframesMatch(newReturn:GetPivot(), padTop(firstZonePads.Pad_2))
				),
			"Grabbing a floor pickup after " .. action .. " returns it to a pad in its own zone"
		)
		tick(6)
		returned = cupAt(frameB)
	end

	expect(Runway.setEffectOnPickup(returned, "Spicy"), "Set effect before losing all pads")
	grabCup(carrier, returned)
	carrying = carrierState.carrying
	padB:Destroy()
	returned = dropNew(carrier, "barista", hit)
	checkReturn(returned, carrying, frameB, true)
	expect(cupAt(frameB) == returned, "With no usable pads, the saved pickup pivot is used")
	local beforeEmptyBonk = #activeBobas:GetChildren()
	reject(Runway.dropCarriedBoba(carrier, "barista", hit, 1.5), "Barista bonk without a carried Boba")
	expect(#activeBobas:GetChildren() == beforeEmptyBonk, "Empty Barista bonk spawns nothing")
	grabCup(carrier, returned)
	expect(carrierState.carrying.effect == "Spicy", "Fallback to the saved origin pivot keeps the effect")
	Runway.clearCarriedVisual(carrier)
	carrierState.carrying = nil
end

do
	local fallback = activeBaristas[catalog.Zones[2].id]
	local aggro = assert(fallback:FindFirstChild("AggroAlert", true))
	local sleep = assert(fallback:FindFirstChild("SleepAlert", true))
	local home = fallback:GetPivot()
	for _, reason in { "bonk", "manual drop" } do
		tick(2)
		if victimState.carrying then
			expect(Runway.dropCarriedBoba(victim, "barista"), "Return the earlier Zone 1 pickup")
		end
		grabFromRunway(victim, zone2Id)
		movePlayer(victim, home.Position + Vector3.new(18, 0, 0))
		heartbeat:Fire(0.2)
		expect(aggro.Enabled and not sleep.Enabled, "Fallback Barista chases before " .. reason)
		local displaced = home.Position + Vector3.new(10, 4, 0)
		fallback:PivotTo(CFrame.new(displaced))
		if reason == "bonk" then
			movePlayer(victim, displaced)
		else
			expect(Runway.dropCarriedBoba(victim, "manual"), "Manual drop ends fallback chase")
		end
		heartbeat:Fire(0.2)
		expect(
			not victimState.carrying
				and not aggro.Enabled
				and math.abs(fallback:GetPivot().Position.X - (displaced.X - fallback.Humanoid.WalkSpeed * 0.2))
					< 0.001,
			"Fallback Barista returns at walk speed after " .. reason
		)
		reject(sleep.Enabled, "fallback Barista stays awake while returning after " .. reason)
		for _ = 1, 3 do
			heartbeat:Fire(0.2)
		end
		expect(
			sleep.Enabled and not aggro.Enabled and cframesMatch(fallback:GetPivot(), home),
			"Fallback Barista parks and sleeps after " .. reason
		)
	end
end

do
	local seller = makePlayer(10)
	local state = State.addPlayer(seller)
	state.unlockedSlots = catalog.MaxSlots
	Base.assignPlayer(seller, state)
	local base = bases[state.baseId]
	local otherVisuals = placedBobas:GetChildren()
	local customers = make("Folder", "Customers", assets)
	local customer = make("Model", "BoothTestCustomer", customers)
	customer.PrimaryPart = part("Body", customer, 0, 0, 0)
	part("CupAnchor", customer, 0.5, 2, -1)
	local sell = remotes.SellBoba.OnServerEvent
	local shake = remotes.ShakeBobas.OnServerEvent
	local roll, rolls = 0, 0
	Base.setShakeRng(function()
		rolls += 1
		return roll
	end)

	local function anchorAt(slot: number): any
		return base.Pedestals["Pedestal_" .. slot].SlotAnchor
	end

	local function visualsAt(slot: number): { any }
		local visuals = {}
		for _, visual in placedBobas:GetChildren() do
			if visual:GetAttribute("PedestalSlot") == slot and not table.find(otherVisuals, visual) then
				table.insert(visuals, visual)
			end
		end
		return visuals
	end

	local function unchangedVisuals(before: { any }): boolean
		local after = placedBobas:GetChildren()
		if #before ~= #after then
			return false
		end
		for _, visual in before do
			if visual.Parent ~= placedBobas then
				return false
			end
		end
		return true
	end

	local function place(slot: number, mutation: string, bobaId: string?)
		state.carrying = { bobaId = bobaId or boba.id, mutation = mutation, pickupId = "booth-test" }
		local anchor = anchorAt(slot)
		movePlayer(seller, anchor.Position)
		anchor.PlacePrompt.Triggered:Fire(seller)
		expect(not state.carrying and #visualsAt(slot) == 2, "Test pedestal holds a tagged customer and cup")
	end

	local function checkRejected(event: any, who: any, warning: boolean, label: string, ...: any)
		local liveState = State.getState(who)
		local before = State.getSnapshot(who)
		local sync, toastCount = updates[who], toastCounts[who] or 0
		local visuals, carry, priorRolls = placedBobas:GetChildren(), liveState.carrying, rolls
		event:Fire(who, ...)
		local changed = liveState.cash ~= before.cash
			or liveState.pendingCash ~= before.pendingCash
			or liveState.incomePerSec ~= before.incomePerSec
			or liveState.carrying ~= carry
			or #liveState.pedestals ~= #before.pedestals
		for index, pedestal in liveState.pedestals do
			local prev = before.pedestals[index]
			if
				not prev
				or prev.slot ~= pedestal.slot
				or prev.bobaId ~= pedestal.bobaId
				or prev.mutation ~= pedestal.mutation
				or prev.incomePerSec ~= pedestal.incomePerSec
			then
				changed = true
			end
		end
		reject(changed or updates[who] ~= sync or rolls ~= priorRolls or not unchangedVisuals(visuals), label)
		if warning then
			expect(
				toastCounts[who] == toastCount + 1 and who:GetAttribute("ToastKind") == "warning",
				label .. " sends a warning"
			)
		else
			expect((toastCounts[who] or 0) == toastCount, label .. " sends no toast")
		end
	end

	local function deny(event: any, label: string, ...: any)
		tick(0.16)
		checkRejected(event, seller, true, label, ...)
	end

	local function sellAll()
		tick(0.16)
		local cash, total = state.cash, 0
		for _, pedestal in state.pedestals do
			total += catalog.getSellPrice(pedestal.bobaId, pedestal.mutation)
		end
		sell:Fire(seller, { mode = "all" })
		expect(
			state.cash == cash + total
				and updates[seller].cash == cash + total
				and toasts[seller] == "Sold for $" .. total .. "!"
				and #state.pedestals == 0
				and unchangedVisuals(otherVisuals),
			"Selling all credits one total and clears only the owner's pedestals and visuals"
		)
		checkSnapshotIncome(updates[seller], state.rebirthLevel, "Selling all")
		checkPlacePrompts(base, catalog.MaxSlots)
	end

	local pickup = spawnTestPickup(seller, boba.id, "Diamond")
	movePlayer(seller, pickup:GetPivot().Position + Vector3.new(0, 2, 0))
	Runway.grab(seller, pickup)
	local held = persistence.checkHeldBoba(seller)
	deny(sell, "Selling a carried Boba on the runway", { mode = "carried" })
	deny(sell, "Selling with a non-table payload", "carried")
	deny(sell, "Selling with no arguments")
	deny(sell, "Selling with extra arguments", { mode = "carried" }, nil)
	persistence.elapseReturnTime(seller)
	movePlayer(seller, anchorAt(1).Position)
	deny(sell, "Selling with an invalid mode", { mode = "bogus" })
	local tool = checkCarriedTool(seller)
	local spare = tool:Clone()
	spare.Parent = seller.Backpack
	local price = catalog.getSellPrice(boba.id, "Diamond")
	local cash = state.cash
	tick(0.16)
	sell:Fire(seller, { mode = "carried" })
	expect(
		state.cash == cash + price
			and not state.carrying
			and held.Parent == nil
			and tool.Parent == nil
			and spare.Parent == nil
			and persistence.noCarryVisual(seller)
			and seller.Character.Humanoid.WalkSpeed == catalog.SpeedLevels[1].walkSpeed
			and updates[seller].cash == cash + price
			and not updates[seller].carrying
			and toasts[seller] == "Sold for $" .. price .. "!",
		"Selling carried credits the price, clears both tools and restores walk speed"
	)
	deny(sell, "Selling without a carried Boba", { mode = "carried" })
	deny(sell, "Selling an empty slot", { mode = "slot", slotIndex = 1 })
	deny(sell, "Selling all with empty pedestals", { mode = "all" })
	for _, invalid in { 0, 11, 1.5, 0 / 0, math.huge, "1" } do
		deny(sell, "Selling invalid slot " .. tostring(invalid), { mode = "slot", slotIndex = invalid })
	end
	local noBase = makePlayer(11)
	local noBaseState = State.addPlayer(noBase)
	noBaseState.carrying = { bobaId = boba.id, mutation = "Gold", pickupId = "no-base-test" }
	checkRejected(sell, noBase, true, "Selling without an owned cafe", { mode = "carried" })

	place(7, "Gold")
	place(2, "Diamond")
	place(5, "Normal")
	local removed, kept = visualsAt(2), visualsAt(7)
	price = catalog.getSellPrice(boba.id, "Diamond")
	cash = state.cash
	tick(0.16)
	sell:Fire(seller, { mode = "slot", slotIndex = 2 })
	expect(
		state.cash == cash + price
			and updates[seller].cash == cash + price
			and #state.pedestals == 2
			and removed[1].Parent == nil
			and removed[2].Parent == nil
			and kept[1].Parent == placedBobas
			and kept[2].Parent == placedBobas
			and anchorAt(2).PlacePrompt.Enabled
			and not anchorAt(7).PlacePrompt.Enabled,
		"Selling one slot credits its price and removes only its customer and cup"
	)
	checkSnapshotIncome(updates[seller], state.rebirthLevel, "Selling one slot")
	checkRejected(
		sell,
		seller,
		false,
		"Rate-limit blocks selling a second occupied slot",
		{ mode = "slot", slotIndex = 7 }
	)
	sellAll()

	place(7, "Gold")
	place(2, "Normal")
	place(5, "Diamond")
	place(1, "Normal")
	place(8, "Gold", catalog.Bobas[2].id)
	place(9, "Galaxy")
	for _, case in
		{
			{ "non-table slot list", "123" },
			{ "too few slots", { 2, 5 } },
			{ "too many slots", table.create(11, 2) },
			{ "all duplicate slots", { 1, 1, 1 } },
			{ "partially duplicate slots", { 1, 2, 2 } },
			{ "extra string key", { 2, 5, 7, extra = 4 } },
			{ "hole", { [1] = 2, [3] = 5, [4] = 7 } },
			{ "out-of-range key", { 2, 5, 7, [0] = 9 } },
			{ "different Boba", { 2, 5, 8 } },
			{ "empty slot", { 2, 5, 6 } },
			{ "max mutation", { 2, 5, 9 } },
		}
	do
		deny(shake, "Shaking with " .. case[1], { slotIndices = case[2] })
	end
	for _, invalid in { 0, 11, 1.5, 0 / 0, math.huge, "7" } do
		deny(shake, "Shaking invalid slot " .. tostring(invalid), { slotIndices = { 2, 5, invalid } })
	end
	deny(shake, "Shaking with a non-table payload", true)
	deny(shake, "Shaking with no arguments")
	deny(shake, "Shaking with extra arguments", { slotIndices = { 2, 5, 7 } }, {})
	movePlayer(seller, Vector3.new(0, 2, boundary + 1))
	deny(shake, "Shaking on the runway", { slotIndices = { 2, 5, 7 } })
	movePlayer(seller, anchorAt(2).Position)

	local function checkShakeResult(slots: { number }, target: number, mutation: string, success: boolean)
		local before = {}
		for _, slot in slots do
			for _, visual in visualsAt(slot) do
				table.insert(before, visual)
			end
		end
		tick(2)
		local cash, pending, count, priorRolls = state.cash, state.pendingCash, #state.pedestals, rolls
		shake:Fire(seller, { slotIndices = slots })
		expect(
			state.cash == cash
				and state.pendingCash == pending
				and #state.pedestals == count - #slots + 1
				and rolls == priorRolls + 1,
			"Shaking replaces the submitted pedestals with one Boba and rolls once"
		)
		for _, visual in before do
			expect(visual.Parent == nil, "Shaking destroys each submitted customer and cup")
		end
		for _, slot in slots do
			expect(anchorAt(slot).PlacePrompt.Enabled == (slot ~= target), "Shaking refreshes the submitted prompts")
		end
		local result
		for _, pedestal in updates[seller].pedestals do
			if pedestal.slot == target then
				result = pedestal
				break
			end
		end
		expect(
			result and result.bobaId == boba.id and result.mutation == mutation,
			"Shaker result uses the lowest slot"
		)
		local visuals = visualsAt(target)
		local cup = if visuals[1]:GetAttribute("BobaId") then visuals[1] else visuals[2]
		local clone = if cup == visuals[1] then visuals[2] else visuals[1]
		expect(
			#visuals == 2
				and cup:GetAttribute("Mutation") == mutation
				and cframesMatch(
					clone:GetPivot(),
					anchorAt(target).CFrame * CFrame.new(0, anchorAt(target).Size.Y / 2, 0)
				)
				and cframesMatch(cup:GetPivot(), clone.CupAnchor.CFrame),
			"Shaker places the customer at the pedestal and mounts the result at its CupAnchor"
		)
		checkSnapshotIncome(updates[seller], state.rebirthLevel, "Shaker")
		if success then
			local burstAtTarget = false
			for _, effect in runtime:GetChildren() do
				if effect.Name == "BurstOrigin" and effect:FindFirstChild("DepositBurst") then
					burstAtTarget = burstAtTarget or cframesMatch(effect.CFrame, anchorAt(target).CFrame)
				end
			end
			expect(
				updates[seller].discovered[boba.id .. ":" .. mutation]
					and toasts[seller] == "Shaker Success! Upgraded to " .. mutation .. " " .. boba.name .. "!"
					and burstAtTarget,
				"Successful shake discovers the upgrade and plays a burst at the target"
			)
		else
			expect(
				toasts[seller] == "Shaker fizzled — kept 1 " .. boba.name .. "!",
				"Failed shake reports the kept Boba"
			)
			reject(runtime:FindFirstChild("DepositBurst", true), "Failed shake plays no burst")
		end
	end

	local unselected = visualsAt(8)
	checkShakeResult({ 7, 5, 2 }, 2, "Rainbow", true)
	expect(
		unselected[1].Parent == placedBobas and unselected[2].Parent == placedBobas,
		"Shake keeps unselected visuals"
	)
	place(7, "Gold")
	checkRejected(shake, seller, false, "Rate-limit blocks a second valid shake", { slotIndices = { 7, 2, 1 } })
	roll = 0.999
	checkShakeResult({ 7, 2, 1 }, 1, "Rainbow", false)
	sellAll()

	for _, case in
		{
			{ 3, 0.5, false },
			{ 3, 0.6, false },
			{ 4, 0.6, true },
			{ 4, 0.7, false },
			{ 5, 0.8, true },
			{ 5, 0.85, false },
			{ 6, 0.9, true },
			{ 6, 0.95, false },
		}
	do
		roll = case[2]
		local slots = {}
		for slot = case[1], 1, -1 do
			place(slot, "Normal")
			table.insert(slots, slot)
		end
		checkShakeResult(slots, 1, if case[3] then "Gold" else "Normal", case[3])
		sellAll()
	end
	Base.setShakeRng(nil)
	Base.removePlayer(seller, state)
	State.removePlayer(seller)
	State.removePlayer(noBase)
	customers:Destroy()
end

do
	local promptMap = make("Folder", "PromptPointTestMap", nil)
	local promptBases = make("Folder", "Bases", promptMap)
	local base = make("Model", "Base_1", promptBases)
	local pedestals = make("Folder", "Pedestals", base)
	local anchors = {}
	for slot = 1, 4 do
		anchors[slot] = part("SlotAnchor", make("Folder", "Pedestal_" .. slot, pedestals), slot * 5, 1, -42)
	end
	local point = make("Attachment", "PromptPoint", anchors[1])
	local studioPrompt = make("ProximityPrompt", "PlacePrompt", point)
	local legacyPrompt = make("ProximityPrompt", "PlacePrompt", anchors[2])
	local legacyPoint = make("Attachment", "PromptPoint", anchors[2])
	local newPoint = make("Attachment", "PromptPoint", anchors[4])
	local visuals = make("Folder", "PlacedBobas", nil)
	local promptEnv = table.clone(env)
	-- This fixture checks prompt wiring and shares player state with the running cafe service.
	promptEnv.task = table.clone(env.task)
	promptEnv.task.spawn = function() end
	local promptBase = loadService("BaseService", promptEnv)
	promptBase.init(catalog, State, Runway, promptMap, visuals)

	expect(studioPrompt.Parent == point and point.PlacePrompt == studioPrompt, "Reuses a prompt on PromptPoint")
	expect(
		legacyPrompt.Parent == legacyPoint and #anchors[2]:GetChildren() == 1,
		"Moves the legacy prompt to PromptPoint"
	)
	expect(
		anchors[3].PlacePrompt.Parent == anchors[3] and #anchors[3]:GetChildren() == 1,
		"Falls back to the SlotAnchor when PromptPoint is absent"
	)
	expect(newPoint.PlacePrompt.Parent == newPoint, "Creates a new prompt on PromptPoint")

	local guest = makePlayer(12)
	local state = State.addPlayer(guest)
	promptBase.assignPlayer(guest, state)
	for slot, prompt in { studioPrompt, legacyPrompt, anchors[3].PlacePrompt, newPoint.PlacePrompt } do
		expect(prompt.Triggered:ListenerCount() == 1 and prompt.Enabled, "Each PlacePrompt is wired once")
		state.carrying = { bobaId = boba.id, mutation = "Normal", pickupId = "prompt-point-test" }
		movePlayer(guest, anchors[slot].Position)
		prompt.Triggered:Fire(guest)
		expect(
			#state.pedestals == slot and state.pedestals[slot].slot == slot and not prompt.Enabled,
			"PlacePrompt deposits at its pedestal"
		)
	end
	promptBase.removePlayer(guest, state)
	State.removePlayer(guest)
end

do
	local alternateMap = make("Folder", "NestTestMap", nil)
	local alternateRunway = make("Folder", "Runway", alternateMap)
	local alternateBaristas = make("Folder", "ActiveBaristas", nil)
	local zones = {}
	for index, entry in catalog.Zones do
		zones[index] = make("Folder", entry.id, alternateRunway)
	end

	local competing = make("Folder", "PatrolWaypoints", zones[1])
	part("WP_1", competing, 0, 0, 34)
	part("Waypoint_1", competing, 6, 0, 34)
	local nest = part("NestSpot", zones[1], 12, 1, 34)
	nest.CFrame *= CFrame.Angles(0, math.pi / 2, 0)

	local named = make("Folder", "PatrolWaypoints", zones[2])
	make("Folder", "NestSpot", zones[2])
	part("WP_1", named, 0, 0, 82)
	part("Waypoint_1", named, 7, 0, 82)

	local unordered = make("Folder", "PatrolWaypoints", zones[3])
	make("Folder", "A", unordered)
	part("WP_10", unordered, 10, 0, 130)
	part("Z", unordered, 9, 0, 130)
	part("WP_2", unordered, 2, 0, 130)

	part("NestSpot", zones[4], 4, 0, 178)
	make("Folder", "WP_1", make("Folder", "PatrolWaypoints", zones[5]))

	loadService("BaristaAIService").init(catalog, State, Runway, alternateMap, assets, alternateBaristas)
	local rig = alternateBaristas[zones[1].Name]
	local rigHome = nest.CFrame.Position + Vector3.new(0, rig.Humanoid.HipHeight + rig.PrimaryPart.Size.Y / 2, 0)
	expect(cframesMatch(rig:GetPivot(), CFrame.new(rigHome)), "NestSpot wins and the rig faces -Z above the ground")
	expect(alternateBaristas[zones[2].Name]:GetPivot().Position.X == 7, "Waypoint_1 takes priority over WP_1")
	expect(alternateBaristas[zones[3].Name]:GetPivot().Position.X == 2, "Numbered waypoints sort numerically")
	expect(alternateBaristas[zones[4].Name]:GetPivot().Position.X == 4, "NestSpot works without PatrolWaypoints")
	reject(alternateBaristas:FindFirstChild(zones[5].Name), "a zone without a valid home does not spawn a Barista")

	named.WP_1:Destroy()
	part("Zebra", unordered, 8, 0, 130)
	part("Anchor", unordered, 5, 0, 130)
	local namedBaristas = make("Folder", "ActiveBaristas", nil)
	loadService("BaristaAIService").init(catalog, State, Runway, alternateMap, assets, namedBaristas)
	expect(namedBaristas[zones[2].Name]:GetPivot().Position.X == 7, "A lone Waypoint_1 is a valid home")
	expect(namedBaristas[zones[3].Name]:GetPivot().Position.X == 5, "Other home parts sort by name")
	alternateBaristas:Destroy()
	namedBaristas:Destroy()
end

do
	local angles = Barista.computeStrideAngles
	local chasing = angles(math.pi / 2, "chasing")
	local returning = angles(math.pi / 2, "returning")
	expect(chasing.leftHip > returning.leftHip and returning.leftHip > 0, "Chase stride is larger than return stride")
	expect(chasing.torsoLean > returning.torsoLean and returning.torsoLean >= 0, "Chasing leans farther forward")
	local waking = angles(math.pi / 2, "chasing", true)
	expect(waking.torsoLean > 0 and waking.torsoLean <= 0.2, "Wake pose leans slightly forward")
	for _, key in { "leftHip", "rightHip", "leftShoulder", "rightShoulder" } do
		expect(waking[key] == 0, "Wake pose holds " .. key .. " at rest")
	end

	local function invalidAngle(pose: { [string]: number }): boolean
		for _, angle in pose do
			if not (math.abs(angle) <= 1) then
				return true
			end
		end
		return false
	end

	for _, state in { "chasing", "returning" } do
		for _, phase in { math.pi / 2, 3 * math.pi / 2 } do
			local pose = angles(phase, state)
			expect(
				pose.leftHip * pose.rightHip < 0
					and pose.leftShoulder * pose.rightShoulder < 0
					and pose.leftHip * pose.rightShoulder > 0
					and pose.leftHip * pose.leftShoulder < 0,
				state .. " limbs alternate with opposite-side arm and leg in sync"
			)
		end
	end
	for _, state in { "sleeping", "chasing", "returning" } do
		for index = 0, 24 do
			reject(invalidAngle(angles(index * math.pi / 12, state)), state .. " stays finite across the cycle")
		end
		reject(invalidAngle(angles(1e6, state)), state .. " stays bounded at a large phase")
		reject(invalidAngle(angles(1e308, state)), state .. " stays bounded at a huge finite phase")
		local zero = angles(0, state)
		for _, invalid in { 0 / 0, math.huge, -math.huge, "invalid" } do
			local pose = angles(invalid, state)
			for key, expected in zero do
				reject(pose[key] ~= expected, state .. " treats invalid phase as zero for " .. key)
			end
		end
	end
	local sleeping = angles(math.pi / 2, "sleeping")
	for _, key in { "leftHip", "rightHip", "leftShoulder", "rightShoulder", "torsoLean" } do
		expect(sleeping[key] == 0, "Sleep holds " .. key .. " at rest")
	end
	expect(math.abs(sleeping.headPitch) > 0 and math.abs(sleeping.headPitch) <= 0.12, "Sleep has a gentle head nod")
	for key, expected in sleeping do
		expect(angles(math.pi / 2, "unknown")[key] == expected, "Unknown state uses the sleeping pose for " .. key)
	end
end

do
	local strideMap = make("Folder", "StrideTestMap", nil)
	local strideRunway = make("Folder", "Runway", strideMap)
	local strideAssets = make("Folder", "Assets", nil)
	local templates = make("Folder", "Baristas", strideAssets)
	local spawned = make("Folder", "ActiveBaristas", nil)
	local rest = CFrame.new(0.25, 0.5, -0.125)
	local leftR6Rest = rest * CFrame.Angles(0, -math.pi / 2, 0)
	local rightR6Rest = rest * CFrame.Angles(0, math.pi / 2, 0)
	local r15Limbs = { "LeftHip", "RightHip", "LeftShoulder", "RightShoulder" }
	for index = 1, 3 do
		local id = catalog.Zones[index].id
		local area = make("Folder", id, strideRunway)
		part("NestSpot", area, 0, 0, 30)
		part("Floor", area, 0, 0, 30).Size = Vector3.new(40, 1, 40)
		local template = make("Model", id, templates)
		template.PrimaryPart = part("HumanoidRootPart", template, 0, 0, 0)
		make("Humanoid", "Humanoid", template)
		local head = part("Head", template, 0, 2, 0)
		if index == 1 then
			for _, name in r15Limbs do
				make("Motor6D", name, template.PrimaryPart).C0 = rest
			end
			make("Motor6D", "Left Hip", template.PrimaryPart).C0 = leftR6Rest
			make("Motor6D", "Neck", head).C0 = rest
			make("Motor6D", "Waist", template.PrimaryPart).C0 = rest
		elseif index == 2 then
			make("Motor6D", "Left Hip", template.PrimaryPart).C0 = leftR6Rest
			make("Motor6D", "Right Hip", template.PrimaryPart).C0 = rightR6Rest
			make("Folder", "LeftHip", template.PrimaryPart)
		else
			template:SetAttribute("Fallback", true)
		end
	end

	local strideHeartbeat = signal()
	local mainRunService, mainPlayers = engine.RunService, engine.Players
	local targetRoot = part("TargetRoot", nil, 12, 0, 30)
	local strideState =
		{ carrying = { bobaId = "unknown", pickupId = "stride" } :: { bobaId: string, pickupId: string }? }
	engine.RunService = { Heartbeat = strideHeartbeat }
	engine.Players = {
		GetPlayers = function()
			return { player }
		end,
	}
	local state = setmetatable({
		getState = function()
			return strideState
		end,
		getLivingRoot = function()
			return targetRoot
		end,
	}, { __index = State })
	local chaseSamples: { number } = {}
	local trapAll = false
	local chaseRunway = setmetatable({
		recordChaseTime = function(who: any, seconds: number)
			expect(who == player, "Chase credit goes to the selected carrier")
			table.insert(chaseSamples, seconds)
		end,
	}, { __index = Runway })
	local swing = loadService("BaristaAIService").init(
		catalog,
		state,
		chaseRunway,
		strideMap,
		strideAssets,
		spawned,
		function()
			return trapAll
		end
	)
	engine.RunService, engine.Players = mainRunService, mainPlayers

	local r15 = spawned[catalog.Zones[1].id]
	local r6 = spawned[catalog.Zones[2].id]
	local fallback = spawned[catalog.Zones[3].id]
	local root = r15.PrimaryPart
	local r6Left, r6Right = r6.PrimaryPart["Left Hip"], r6.PrimaryPart["Right Hip"]
	local neck = r15.Head.Neck
	local home = r15:GetPivot()
	local fallbackHome = fallback:GetPivot()
	strideHeartbeat:Fire(0.2)
	expect(root.LeftHip.C0 == rest and neck.C0 == rest, "The wake beat holds limbs and head at rest")
	expect(#chaseSamples == 0, "Wake time earns no Spicy chase credit")
	expect(root.Waist.C0.UpVector.Z < 0, "The wake beat tips the torso toward the front")
	expect(r15.Humanoid:GetAttribute("MoveTarget") == nil, "The wake beat holds the rig in place")

	tick(0.41)
	strideHeartbeat:Fire(0.05)
	local chase = Barista.computeStrideAngles(0.05 * 9, "chasing")
	expect(
		cframesMatch(root.LeftHip.C0, rest * CFrame.Angles(chase.leftHip, 0, 0))
			and r15.Humanoid:GetAttribute("MoveTarget") == nil,
		"R15 stride starts on local X between AI steps"
	)
	expect(
		cframesMatch(r6Left.C0, leftR6Rest * CFrame.Angles(0, 0, -chase.leftHip))
			and cframesMatch(r6Right.C0, rightR6Rest * CFrame.Angles(0, 0, chase.rightHip)),
		"A partial R6 rig swings both mirrored hips on local Z"
	)
	expect(cframesMatch(root["Left Hip"].C0, leftR6Rest), "The unspaced Motor6D wins when both names exist")
	local previous = root.LeftHip.C0
	strideHeartbeat:Fire(0.05)
	reject(cframesMatch(root.LeftHip.C0, previous), "Successive substep Heartbeats cannot leave the stride frozen")
	for _, name in r15Limbs do
		reject(cframesMatch(root[name].C0, rest), name .. " swings while chasing")
	end

	strideHeartbeat:Fire(0.2)
	expect(
		#chaseSamples == 1 and math.abs(chaseSamples[1] - 0.01) < 1e-8,
		"Overlapping Bobaristas share one active chase sample"
	)
	tick(0.2)
	strideHeartbeat:Fire(0.2)
	expect(#chaseSamples == 2 and chaseSamples[2] == 0.2, "An active step credits time once")
	for index, model in { r15, r6, fallback } do
		model:PivotTo(home * CFrame.new(index, 0, 0))
		assert(swing(model:GetPivot().Position, 0.5, clock) == "stunned", "Expected a fresh bat stun")
	end
	tick(0.2)
	strideHeartbeat:Fire(0.2)
	expect(#chaseSamples == 2, "Stunned Bobaristas provide no Spicy credit")
	tick(1.1)
	trapAll = true
	strideHeartbeat:Fire(0.2)
	trapAll = false
	expect(#chaseSamples == 2, "Trapped Bobaristas provide no Spicy chase credit")
	tick(0.35)
	strideHeartbeat:Fire(0.2)
	expect(
		#chaseSamples == 3 and math.abs(chaseSamples[3] - 0.05) < 1e-8,
		"Only time after the trap expires earns credit"
	)

	r15:PivotTo(home * CFrame.new(6, 0, 0))
	fallback:PivotTo(fallbackHome)
	strideState.carrying = nil
	strideHeartbeat:Fire(0.2)
	local returning = Barista.computeStrideAngles(0.2 * 6, "returning")
	expect(
		cframesMatch(root.LeftHip.C0, rest * CFrame.Angles(returning.leftHip, 0, 0))
			and cframesMatch(root.Waist.C0, rest * CFrame.Angles(-returning.torsoLean, 0, 0)),
		"Returning applies the calmer stride and lean"
	)
	for _, name in r15Limbs do
		reject(cframesMatch(root[name].C0, rest), name .. " swings while returning")
	end
	r15:PivotTo(home)
	strideHeartbeat:Fire(0.2)
	for _, name in { "LeftHip", "RightHip", "LeftShoulder", "RightShoulder", "Waist" } do
		expect(root[name].C0 == rest and cframesMatch(root[name].C0, rest), name .. " exactly restores its authored C0")
	end
	expect(
		cframesMatch(neck.C0, rest * CFrame.Angles(Barista.computeStrideAngles(0.2 * 1.8, "sleeping").headPitch, 0, 0))
			and neck.C0 ~= rest,
		"Sleeping applies only a small Neck offset"
	)
	reject(
		fallback:FindFirstChildWhichIsA("Motor6D", true),
		"A jointless fallback stays jointless after animation steps"
	)
	do
		local position = home.Position
		local nearStun = r15:FindFirstChild("StunAlert", true)
		local middleStun = r6:FindFirstChild("StunAlert", true)
		local farStun = fallback:FindFirstChild("StunAlert", true)
		r15:PivotTo(home * CFrame.new(1, 0, 0))
		r6:PivotTo(home * CFrame.new(2, 0, 0))
		fallback:PivotTo(home * CFrame.new(3, 0, 0))
		reject(swing(position, 0.5, clock), "A swing with no Bobaristas in range misses")
		expect(swing(position, 4, clock) == "ineligible" and not nearStun.Enabled, "A sleeping Bobarista takes no stun")
		strideState.carrying = { bobaId = "unknown", pickupId = "stride-new" }
		r15.Parent = nil
		strideHeartbeat:Fire(0.2)
		r15.Parent = spawned
		r6:PivotTo(home * CFrame.new(2, 0, 0))
		fallback:PivotTo(home * CFrame.new(3, 0, 0))
		expect(
			swing(position, 4, clock) == "stunned"
				and not nearStun.Enabled
				and middleStun.Enabled
				and not farStun.Enabled,
			"A nearer sleeping Bobarista does not block the nearest eligible one"
		)
		tick(1.01)
		strideHeartbeat:Fire(0.05)
		expect(
			swing(position, 4, clock) == "stunned"
				and not nearStun.Enabled
				and not middleStun.Enabled
				and farStun.Enabled,
			"A nearer Bobarista whose stun expired does not block a farther eligible one"
		)
		expect(
			swing(position, 4, clock) == "alreadyStunned",
			"A swing reports the used stun when no eligible Bobarista is in range"
		)
	end
	r6Left:Destroy()
	r15:Destroy()
	strideState.carrying = nil
	tick(1.01)
	strideHeartbeat:Fire(0.2)
	expect(cframesMatch(r6Right.C0, rightR6Rest), "Heartbeat tolerates a destroyed joint and a destroyed rig")
end

do
	local trapHeartbeat = signal()
	local spawned = make("Folder", "TrapDurationBaristas", nil)
	local targetRoot = part("TrapDurationTarget", nil, 0, 0, 0)
	local carried: { bobaId: string, pickupId: string }?
	local testState = setmetatable({
		getState = function()
			return { carrying = carried, walkSpeed = 16 }
		end,
		getLivingRoot = function()
			return targetRoot
		end,
	}, { __index = State })
	local testRunway = setmetatable({
		recordChaseTime = function() end,
	}, { __index = Runway })
	local mainRunService, mainPlayers = engine.RunService, engine.Players
	engine.RunService = { Heartbeat = trapHeartbeat }
	engine.Players = {
		GetPlayers = function()
			return { player }
		end,
	}
	local armed = false
	local triggers = 0
	loadService("BaristaAIService").init(catalog, testState, testRunway, map, assets, spawned, function()
		if armed then
			triggers += 1
		end
		return armed
	end)
	engine.RunService, engine.Players = mainRunService, mainPlayers

	local function step(seconds: number)
		tick(seconds)
		trapHeartbeat:Fire(seconds)
	end
	for index, zone in catalog.Zones do
		local id = zone.id
		local model = spawned[id]
		local label = model:FindFirstChild("TrapAlert", true)
		local home = model:GetPivot().Position
		local chasePosition = home + Vector3.new(100, 0, 0)
		targetRoot.Position = chasePosition
		carried = { bobaId = catalog.getBobasByZone(id)[1].id, pickupId = id }
		step(0.2)
		step(0.41)

		armed = true
		local before = model:GetPivot()
		step(0.2)
		expect(triggers == index and label.Enabled, "Chasing Bobarista triggers one trap in zone " .. index)
		local function checkStopped()
			expect(label.Enabled and model:GetPivot() == before, "Trap holds the Bobarista in zone " .. index)
			if index == 1 then
				expect(
					model.Humanoid.WalkSpeed == 0
						and model.PrimaryPart.Anchored
						and model.Humanoid:GetAttribute("MoveTarget") == before.Position,
					"Trap clears the rig's move target and holds it at zero speed"
				)
			end
		end
		checkStopped()
		targetRoot.Position = Vector3.zero
		step(0.289)
		checkStopped()
		step(0.010)
		checkStopped()

		targetRoot.Position = chasePosition
		step(0.002)
		reject(label.Enabled, "Trap expires at 0.3 seconds in zone " .. index)
		step(0.2)
		if index == 1 then
			expect(
				not model.PrimaryPart.Anchored
					and math.abs(model.Humanoid.WalkSpeed - zone.chaseSpeed) < 0.001
					and model.Humanoid:GetAttribute("MoveTarget") == chasePosition,
				"The rig resumes pursuit at full speed after the trap expires"
			)
		else
			local moved = (model:GetPivot().Position - before.Position).Magnitude
			expect(math.abs(moved - zone.chaseSpeed * 0.201) < 0.001, "Fallback regains full speed in zone " .. index)
		end
		expect(triggers == index, "An expired trap still uses the chase limit in zone " .. index)
		armed = false
	end
	local lastZone = catalog.Zones[5].id
	local fallback = spawned[lastZone]
	local home = map.Runway[lastZone].PatrolWaypoints.WP_1.CFrame
	fallback:PivotTo(home)
	carried = nil
	armed = true
	step(0.2)
	expect(triggers == 5 and fallback:FindFirstChild("SleepAlert", true).Enabled, "The expired chase ends at the nest")
	carried = { bobaId = catalog.getBobasByZone(lastZone)[1].id, pickupId = "fresh-return" }
	step(0.2)
	expect(triggers == 5, "A sleeping Bobarista cannot trigger a trap as it first wakes")
	armed = false
	fallback:PivotTo(home * CFrame.new(10, 0, 0))
	carried = nil
	step(0.2)
	armed = true
	step(0.2)
	expect(triggers == 5, "Even an untrapped Bobarista leaves traps alone while returning")
	spawned:Destroy()
end

function persistence.makeShoePair(shoes: any, id: string): any
	local pair = make("Model", id, shoes)
	for index, side in { "Left", "Right" } do
		local shoe = make("Model", side .. "Shoe", pair)
		shoe:SetAttribute("ShoeId", id)
		local sole = part("Sole", shoe, index, 2, 3)
		sole.CFrame *= CFrame.Angles(0.2, -0.3, 0.1)
		local attachment = make("Attachment", "FootAttachment", sole)
		attachment.CFrame = CFrame.new(0.1, 0.3, -0.2) * CFrame.Angles(-0.4, 0.5 * index, 0.2)
		local upper = part("Upper", shoe, index, 2.6, 2.8)
		upper.CFrame *= CFrame.Angles(0.1, 0.2, -0.3)
		shoe.PrimaryPart = upper
		upper.PivotOffset = CFrame.new(0.1, 0.2, 0.3)
		local weld = make("WeldConstraint", "TemplateWeld", upper)
		weld.Part0, weld.Part1 = sole, upper
		make("Script", "VisualScript", upper)
		make("LocalScript", "VisualLocalScript", sole)
		make("ModuleScript", "VisualModule", shoe)
	end
	return pair
end

function persistence.makeFoot(character: any, name: string, index: number): any
	local foot = part(name, character, character.PrimaryPart.Position.X + index, 1, -40)
	foot.Size = Vector3.new(1.1, index * 0.5 + 0.4, 1.4)
	foot.CFrame *= CFrame.Angles(0.2 * index, -0.4, 0.3)
	return foot
end

function persistence.checkWornShoes(character: any, pair: any, isR6: boolean?): any
	local folder = assert(character:FindFirstChild("WornShoes"), "The character wears the equipped shoes")
	local folders = 0
	for _, child in character:GetChildren() do
		if child.Name == "WornShoes" then
			folders += 1
		end
	end
	expect(folders == 1 and folder:IsA("Folder") and #folder:GetChildren() == 2, "Exactly one shoe pair is worn")
	for _, side in { "Left", "Right" } do
		local name = side .. "Shoe"
		local shoe = assert(folder:FindFirstChild(name), name .. " is mounted")
		local template = pair[name]
		local foot = character[side .. (if isR6 then " Leg" else "Foot")]
		local sole = shoe.Sole
		local target = foot.CFrame * CFrame.new(0, -foot.Size.Y / 2 + 0.16, 0)
		expect(
			shoe:IsA("Model")
				and shoe:GetAttribute("ShoeId") == pair.Name
				and cframesMatch(sole.CFrame * sole.FootAttachment.CFrame, target),
			name .. " follows the limb's orientation and sits 0.16 studs above its bottom center"
		)
		expect(
			cframesMatch(
				sole.CFrame:ToObjectSpace(shoe.Upper.CFrame),
				template.Sole.CFrame:ToObjectSpace(template.Upper.CFrame)
			),
			name .. " preserves the upper's position and rotation relative to Sole"
		)
		local footWeld, upperWeld = false, false
		for _, descendant in shoe:GetDescendants() do
			if descendant:IsA("WeldConstraint") and descendant.Part0 == sole then
				footWeld = footWeld or descendant.Part1 == foot
				upperWeld = upperWeld or descendant.Part1 == shoe.Upper
			elseif descendant:IsA("BasePart") then
				expect(
					not descendant.Anchored
						and descendant.Massless
						and not descendant.CanCollide
						and not descendant.CanTouch
						and not descendant.CanQuery,
					"Shoe parts are massless, unanchored and noninteractive"
				)
			end
		end
		expect(footWeld and upperWeld, "Sole is welded to the foot and the upper")
		reject(shoe:FindFirstChildWhichIsA("LuaSourceContainer", true), "The worn shoe contains no scripts")
	end
	return folder
end

function persistence.verify()
	local function newPersistence(store: any, onSleep: ((number) -> ())?): (any, { number }, (number) -> (), { string })
		local now = 5000
		local delays: { number } = {}
		local warnings: { string } = {}
		local function advance(seconds: number)
			now += seconds
		end
		local service = persistence.module.new({
			store = store,
			jobId = "test",
			autoStart = false,
			freezePlayer = State.freezePlayer,
			warn = function(message: string)
				table.insert(warnings, message)
			end,
			clock = function()
				return now
			end,
			sleep = function(seconds: number)
				table.insert(delays, seconds)
				advance(seconds)
				if onSleep then
					onSleep(now - 5000)
				end
			end,
		})
		return service, delays, advance, warnings
	end

	local function seedEconomy(state: any)
		state.cash = 10000
		state.pendingCash = 19.25
		for slot = 1, 3 do
			table.insert(
				state.pedestals,
				persistence.pedestal(state, { slot = slot, bobaId = boba.id, mutation = "Normal", incomePerSec = 0 })
			)
		end
		State.recalcStats(state)
	end

	local function checkFrozenActions(guest: any, state: any)
		local base = assert(bases:FindFirstChild(state.baseId))
		local previousCarry = state.carrying
		local carrying = { bobaId = boba.id, mutation = "Normal", pickupId = "frozen", effect = "Frosty" }
		local cash, pending, speed, rebirth = state.cash, state.pendingCash, state.speedLevel, state.rebirthLevel
		local pedestalCount = #state.pedestals
		local toastCount = toastCounts[guest]
		state.carrying = nil
		local pickup = pickupInZone()
		movePlayer(guest, pickup:GetPivot().Position)
		Runway.grab(guest, pickup)
		checkGrabPrompt(pickup).Triggered:Fire(guest)
		reject(state.carrying or pickup.Parent ~= activeBobas, "A frozen player cannot grab from the runway")

		state.carrying = carrying
		movePlayer(guest, base.CollectZone.Position)
		reject(Runway.revealCarriedEffect(guest) or carrying.revealed, "A frozen player cannot reveal a carried effect")
		Base.deposit(guest, 4)
		Base.sellBoba(guest, { mode = "carried" })
		Base.shakeBobas(guest, { slotIndices = { 1, 2, 3 } }, function()
			return 0
		end)
		Base.collectCash(guest)
		base.CollectZone.Touched:Fire(guest.Character.PrimaryPart)
		Base.upgradeSpeed(guest)
		Base.rebirth(guest)
		local anchor = base.Pedestals.Pedestal_4.SlotAnchor
		movePlayer(guest, anchor.Position)
		anchor.PlacePrompt.Triggered:Fire(guest)
		expect(
			state.carrying == carrying
				and state.cash == cash
				and state.pendingCash == pending
				and state.speedLevel == speed
				and state.rebirthLevel == rebirth
				and #state.pedestals == pedestalCount
				and toastCounts[guest] == toastCount,
			"Frozen players cannot sell, deposit, shake, collect, upgrade, rebirth, or place"
		)
		state.carrying = previousCarry
	end

	do
		local nan = 0 / 0
		for _, bad in { -1, math.huge, -math.huge, nan, "10", {}, false } do
			local profile =
				persistence.module.sanitize({ cash = bad, pendingCash = bad, speedLevel = bad, rebirthLevel = bad })
			expect(
				profile.cash == 0 and profile.pendingCash == 0 and profile.speedLevel == 1 and profile.rebirthLevel == 0,
				"Bad currency and level values use defaults"
			)
		end
		local fractional = persistence.module.sanitize({ speedLevel = 1.5, rebirthLevel = 1.5 })
		expect(fractional.speedLevel == 1 and fractional.rebirthLevel == 0, "Fractional levels use defaults")
		local aboveMax = persistence.module.sanitize({ speedLevel = 16, rebirthLevel = 16 })
		expect(
			aboveMax.speedLevel == 1 and aboveMax.rebirthLevel == #catalog.RebirthTiers - 1,
			"Clamp high rebirth saves"
		)
		reject(next(persistence.module.migrate(nil)), "nil migrate returns an empty record")
		reject(next(persistence.module.migrate(42)), "non-table migrate returns an empty record")
		expect(
			persistence.module.sanitize(nil).settings.cameraShake
				and persistence.module.sanitize(nil).settings.gearVisible == true
				and persistence.module.sanitize(42).speedLevel == 1,
			"Invalid saves use defaults"
		)
		local partial = { cash = 14 }
		expect(
			persistence.module.migrate(partial).version == 1 and partial.version == nil,
			"Missing version migrates without mutation"
		)
		local profile = persistence.module.sanitize({
			version = 99,
			cash = 14,
			pendingCash = 2.5,
			speedLevel = 5,
			rebirthLevel = 3,
			pedestals = {
				{ slot = 10, bobaId = "taro_pearl", mutation = "Diamond", incomePerSec = 999 },
				{ slot = 2, bobaId = "classic_milk_tea", mutation = "Gold" },
				{ slot = 2, bobaId = "taro_pearl", mutation = "Normal" },
				{ slot = 0, bobaId = "taro_pearl", mutation = "Normal" },
				{ slot = 21, bobaId = "taro_pearl", mutation = "Normal" },
				{ slot = 2.5, bobaId = "taro_pearl", mutation = "Normal" },
				{ slot = nan, bobaId = "taro_pearl", mutation = "Normal" },
				{ slot = "3", bobaId = "taro_pearl", mutation = "Normal" },
				{ slot = 3, bobaId = "unknown", mutation = "Normal" },
				{ slot = 4, bobaId = "taro_pearl", mutation = "unknown" },
				false,
			},
			discovered = {
				["classic_milk_tea:Gold"] = true,
				["taro_pearl:Normal"] = false,
				["taro_pearl:Diamond"] = 1,
				["taro_pearl:unknown"] = true,
				["unknown:Normal"] = true,
				["taro_pearl"] = true,
				["taro_pearl:Gold:Gold"] = true,
				[1] = true,
			},
			tutorialDone = 1,
			ownedGear = { BobaStrawBat = false, TapiocaTrap = "yes", UnknownGear = true },
			settings = { cameraShake = "off", gearVisible = "off", arbitrary = true },
			carrying = {},
			arbitrary = 123,
			lockedBy = {},
			lockedAt = nan,
		})
		expect(
			profile.version == 1
				and profile.cash == 14
				and profile.pendingCash == 2.5
				and profile.speedLevel == 5
				and profile.rebirthLevel == 3,
			"Unknown versions preserve valid fields in the v1 schema"
		)
		for _, invalid in { -1, 1.5, "2", false, {}, nan, math.huge } do
			expect(
				persistence.module.sanitize({ trapCharges = invalid }).trapCharges == 0,
				"Invalid trap charges load as zero"
			)
		end
		for charges = 0, 3 do
			expect(
				persistence.module.sanitize({ trapCharges = charges }).trapCharges == math.min(charges, 1),
				"Valid charges load with the current cap"
			)
		end
		expect(
			#profile.pedestals == 2
				and profile.pedestals[1].slot == 2
				and profile.pedestals[1].bobaId == "classic_milk_tea"
				and profile.pedestals[1].mutation == "Gold"
				and profile.pedestals[2].slot == 10
				and profile.pedestals[2].incomePerSec == nil,
			"Sanitization sorts valid slots, keeps the first duplicate, and drops unknown pedestal fields"
		)
		local discovery = next(profile.discovered)
		expect(
			discovery == "classic_milk_tea:Gold"
				and profile.discovered[discovery] == true
				and next(profile.discovered, discovery) == nil,
			"Only known discovery keys with a true value survive"
		)
		expect(
			profile.ownedGear.BobaStrawBat == false
				and profile.ownedGear.TapiocaTrap
				and profile.settings.cameraShake
				and profile.settings.gearVisible == true,
			"Explicit gear booleans survive and invalid gear and setting values default"
		)
		reject(
			profile.tutorialDone or profile.ownedGear.UnknownGear or profile.settings.arbitrary,
			"Invalid nested fields"
		)
		reject(
			profile.arbitrary or profile.carrying or profile.lockedBy or profile.lockedAt,
			"Unknown top-level fields and invalid lock metadata"
		)
		for _, id in { 12, false, "Sneakers", "UnknownGear", "TapiocaTrap" } do
			local gearProfile = persistence.module.sanitize({
				ownedGear = { UnknownGear = true, RunningShoes = "yes" },
				equippedShoe = id,
			})
			reject(
				gearProfile.equippedShoe or gearProfile.ownedGear.UnknownGear,
				"Drops invalid or unowned shoe selections"
			)
			expect(gearProfile.ownedGear.RunningShoes == false, "Invalid shoe ownership default is false")
		end
		local badTables =
			persistence.module.sanitize({ pedestals = 1, discovered = false, ownedGear = "gear", settings = 0 })
		expect(
			next(badTables.pedestals) == nil
				and next(badTables.discovered) == nil
				and badTables.ownedGear.BobaStrawBat
				and badTables.ownedGear.TapiocaTrap
				and badTables.settings.cameraShake
				and badTables.settings.gearVisible == true,
			"Invalid container types load their defaults"
		)
	end

	do
		local state = State.createState()
		local data = newPersistence(persistence.fakeStore({
			player_100 = {
				version = 1,
				speedLevel = 5,
				ownedGear = { Sneakers = true, RunningShoes = true, RocketBoots = true, GalaxyKicks = true },
				equippedShoe = "GalaxyKicks",
			},
		}))
		expect(data.loadPlayer({ UserId = 100 }, state), "An old level 5 save loads")
		expect(
			state.speedLevel == 5
				and state.ownedGear.Sneakers
				and state.ownedGear.RunningShoes
				and state.ownedGear.RocketBoots
				and state.ownedGear.GalaxyKicks
				and state.equippedShoe == "GalaxyKicks"
				and not state.ownedGear.CometKicks
				and not state.ownedGear.BobaBlitz,
			"An old save restores the old ladder and gear and defaults both new shoes to unowned"
		)
		State.recalcStats(state)
		expect(state.walkSpeed == 26 * 1.42, "Old equipped gear applies the current speed boost")
	end

	do
		local playerA, playerB = { UserId = 101 }, { UserId = 101 }
		local state = State.createState()
		local store = persistence.fakeStore({ player_101 = { cash = 14 } })
		local data, _, advance = newPersistence(store)
		expect(data.loadPlayer(playerA, state) and data.getSession(playerA).loaded, "Old versionless profile loads")
		expect(
			state.cash == 14
				and state.pendingCash == 0
				and state.speedLevel == 1
				and state.rebirthLevel == 0
				and #state.pedestals == 0
				and next(state.discovered) == nil
				and not state.tutorialDone
				and state.ownedGear.BobaStrawBat
				and state.ownedGear.TapiocaTrap
				and state.ownedGear.Sneakers == false
				and state.ownedGear.RunningShoes == false
				and state.ownedGear.RocketBoots == false
				and state.ownedGear.GalaxyKicks == false
				and state.ownedGear.CometKicks == false
				and state.ownedGear.BobaBlitz == false
				and state.equippedShoe == nil
				and state.settings.cameraShake
				and state.settings.gearVisible == true,
			"Old saves load with starter gear and default settings"
		)
		expect(state.trapCharges == 0, "Legacy saves missing trap charges start with zero")
		advance(60)
		data.autosave()
		expect(
			store.calls == 1 and store.records.player_101.lastSeen == 5000,
			"An idle autosave keeps the load timestamp and skips writing"
		)

		state.cash, state.pendingCash, state.speedLevel, state.rebirthLevel = 500, 90.25, 4, 2
		state.pedestals = {
			persistence.pedestal(state, { slot = 4, bobaId = "taro_pearl", mutation = "Rainbow", incomePerSec = 123 }),
		}
		state.discovered["taro_pearl:Rainbow"] = true
		state.tutorialDone, state.ownedGear.TapiocaTrap, state.settings.cameraShake = true, false, false
		state.settings.gearVisible = false
		state.trapCharges = 1
		state.ownedGear.RunningShoes, state.equippedShoe = true, "RunningShoes"
		state.carrying, state.baseId = { bobaId = "taro_pearl", mutation = "Normal", pickupId = "runway" }, "Base_1"
		data.autosave()
		expect(
			store.calls == 2
				and store.records.player_101.cash == 500
				and store.records.player_101.lockedBy == "test"
				and store.records.player_101.lockedAt == 5060
				and store.records.player_101.lastSeen == 5060,
			"Dirty autosave writes the profile, last-seen timestamp, and lock"
		)
		data.autosave()
		expect(store.calls == 2, "Successful autosave makes the session clean")
		-- This autosave is in flight when the player leaves with newer progress.
		state.cash = 501
		store.beforeUpdate = function()
			store.beforeUpdate = nil
			coroutine.yield()
		end
		env.task.spawn(data.autosave)
		state.cash = 502
		data.onPlayerRemoving(playerA)
		reject(data.getSession(playerA), "Leaving detaches the session immediately")
		expect(store.calls == 3, "Final save waits for the older autosave")
		state.cash = 0
		advance(10)
		tick(0)
		local saved = store.records.player_101
		expect(
			store.calls == 4 and saved.lastSeen == 5070 and saved.lockedBy == nil and saved.lockedAt == nil,
			"Final save stamps the server time and releases the lock"
		)
		reject(
			saved.carrying
				or saved.baseId
				or saved.walkSpeed
				or saved.rebirthMulti
				or saved.incomePerSec
				or saved.pedestals[1].incomePerSec,
			"Stored data excludes carrying, base assignment, and derived stats"
		)
		local rejoined = State.createState()
		expect(data.loadPlayer(playerB, rejoined), "Same UserId can rejoin after final save")
		expect(
			rejoined.cash == 502
				and rejoined.trapCharges == 1
				and saved.version == 1
				and saved.trapCharges == 1
				and rejoined.pendingCash == 90.25
				and rejoined.speedLevel == 4
				and rejoined.rebirthLevel == 2
				and rejoined.tutorialDone
				and rejoined.discovered["taro_pearl:Rainbow"]
				and rejoined.ownedGear.BobaStrawBat
				and rejoined.ownedGear.TapiocaTrap == false
				and rejoined.ownedGear.RunningShoes
				and rejoined.equippedShoe == "RunningShoes"
				and rejoined.settings.cameraShake == false
				and rejoined.settings.gearVisible == false
				and #rejoined.pedestals == 1
				and rejoined.pedestals[1].slot == 4
				and rejoined.pedestals[1].bobaId == "taro_pearl"
				and rejoined.pedestals[1].mutation == "Rainbow"
				and not rejoined.carrying,
			"All v1 fields round-trip and the carried Boba stays out of the save"
		)
		expect(persistence.module.serialize(rejoined).version == 1, "Serialization emits the current schema version")
		data.onPlayerRemoving(playerB)
	end

	do
		local old = { version = 1, settings = { cameraShake = false } }
		local store = persistence.fakeStore({ player_115 = old })
		local playerKey, state = { UserId = 115 }, State.createState()
		expect(state.settings.gearVisible == true, "New player state defaults to visible gear")
		local data = newPersistence(store)
		expect(
			data.loadPlayer(playerKey, state)
				and state.settings.gearVisible == true
				and state.settings.cameraShake == false,
			"Version 1 saves with camera shake only default to visible gear"
		)
		state.settings.gearVisible = false
		data.autosave()
		expect(
			store.calls == 2 and store.records.player_115.settings.gearVisible == false,
			"A change to gear visibility alone marks the profile dirty"
		)
		data.onPlayerRemoving(playerKey)
	end

	do
		local playerKey = { UserId = 110 }
		local state = State.createState()
		local store = persistence.fakeStore({ player_110 = { cash = 81, extension = "keep" } })
		local data, _, advance = newPersistence(store)
		expect(data.loadPlayer(playerKey, state), "Idle lock fixture loads")
		advance(300)
		data.autosave()
		expect(
			store.calls == 2
				and store.records.player_110.lockedBy == "test"
				and store.records.player_110.lockedAt == 5300
				and store.records.player_110.lastSeen == 5300
				and store.records.player_110.cash == 81
				and store.records.player_110.extension == "keep",
			"A clean session refreshes its lock and last-seen timestamp after five minutes"
		)
		data.autosave()
		expect(store.calls == 2, "A refreshed clean lock skips the next autosave")
		for _ = 1, 5 do
			advance(300)
			data.autosave()
		end
		advance(1)
		local other = persistence.module.new({
			store = store,
			jobId = "other server",
			autoStart = false,
			clock = function()
				return 6801
			end,
			sleep = function() end,
		})
		reject(
			other.loadPlayer(playerKey, State.createState()),
			"Idle lock still blocks another server after 30 minutes"
		)
	end

	for _, stall in { false, true } do
		local playerA, playerB = { UserId = 111 }, { UserId = 111 }
		local state = State.createState()
		local store = persistence.fakeStore()
		local finalWrite: thread?
		local loadFailures = 0
		local data, waits = newPersistence(store, function(elapsed)
			if not stall and elapsed >= 10 and finalWrite then
				local ok, failure = coroutine.resume(finalWrite)
				assert(ok, failure)
				finalWrite = nil
				store.beforeUpdate = function()
					loadFailures += 1
					if loadFailures <= 3 then
						error("temporary load failure")
					end
				end
			end
		end)
		expect(data.loadPlayer(playerA, state), "Quick rejoin fixture loads")
		state.cash = 82
		store.beforeUpdate = function()
			store.beforeUpdate = nil
			finalWrite = coroutine.running()
			coroutine.yield()
		end
		data.onPlayerRemoving(playerA)
		local rejoined = State.createState()
		local loaded = data.loadPlayer(playerB, rejoined)
		if stall then
			reject(loaded, "A rejoin falls back when the departing session stays reserved")
			local elapsed = 0
			for _, seconds in waits do
				elapsed += seconds
			end
			expect(
				elapsed == 20 and store.calls == 2 and data.getSession(playerB).saveDisabled,
				"Reservation wait is bounded"
			)
			local ok, failure = coroutine.resume(assert(finalWrite))
			assert(ok, failure)
		else
			expect(
				loaded and rejoined.cash == 82 and loadFailures == 4 and store.calls == 6,
				"Quick rejoin waits for a slow final save and still has all four load attempts"
			)
		end
	end

	do
		local original = { version = 1, cash = 700 }
		local store = persistence.fakeStore({ player_102 = original })
		store.beforeUpdate = function()
			error("temporary failure")
		end
		local data, delays = newPersistence(store)
		local playerA, playerB = { UserId = 102 }, { UserId = 103 }
		local state = State.createState()
		reject(data.loadPlayer(playerA, state), "Exhausted load retries")
		reject(data.loadPlayer(playerB, State.createState()), "Second load exhausts retries")
		expect(
			data.getSession(playerA).saveDisabled
				and not data.getSession(playerA).loaded
				and state.cash == 0
				and store.calls == 8
				and #delays == 6
				and delays[1] == 1
				and delays[2] == 2
				and delays[3] == 4,
			"Failed load uses defaults, disables saves, and backs off exponentially"
		)
		state.cash = 1
		data.autosave()
		data.onPlayerRemoving(playerA)
		data.onBindToClose()
		expect(store.calls == 8 and store.records.player_102 == original, "No save path writes after failure")
	end

	do
		local playerKey = { UserId = 104 }
		local original = { cash = 800, lockedBy = "other", lockedAt = 4000 }
		local store = persistence.fakeStore({ player_104 = original })
		local blocked = newPersistence(store)
		reject(blocked.loadPlayer(playerKey, State.createState()), "A fresh foreign lock blocks load through retries")
		expect(
			blocked.getSession(playerKey).saveDisabled and store.records.player_104 == original,
			"A blocked load keeps the record"
		)
		store.records.player_104.lockedAt = 3199
		local data = newPersistence(store)
		local state = State.createState()
		expect(
			data.loadPlayer(playerKey, state) and store.records.player_104.lockedBy == "test",
			"A stale lock is taken over"
		)
		local own = newPersistence(store)
		expect(own.loadPlayer(playerKey, State.createState()), "This JobId can load its own lock")
	end

	do
		local guest = makePlayer(116)
		local store = persistence.fakeStore()
		local data, _, _, warnings = newPersistence(store)
		local state = State.addPlayer(guest, true)
		expect(data.loadPlayer(guest, state), "Stolen lease fixture loads")
		State.finishLoading(guest)
		Base.assignPlayer(guest, state)
		seedEconomy(state)
		expect(State.isReady(guest) and state.incomePerSec > 0, "The player is ready and earns income before takeover")
		local takeover = {
			version = 1,
			cash = 999,
			pedestals = state.pedestals,
			lastSeen = 4900,
			lockedBy = "new server",
			lockedAt = 5000,
		}
		store.records.player_116 = takeover
		data.autosave()
		expect(
			data.getSession(guest).saveDisabled and not State.isReady(guest) and State.getState(guest) == state,
			"Lost ownership disables saves and freezes the player while retaining state"
		)
		expect(
			persistence.kicks[guest] == "Your save was opened on another server. Please rejoin."
				and #warnings == 1
				and string.find(warnings[1], "Autosave lost ownership", 1, true),
			"Lost ownership requests a kick with the rejoin message and logs a warning"
		)
		State.finishLoading(guest)
		reject(State.isReady(guest), "Finishing loading cannot thaw a frozen player")
		checkFrozenActions(guest, state)
		local pending = state.pendingCash
		tick(2)
		expect(state.pendingCash == pending, "A frozen player stops accruing income after lease loss")

		data.autosave()
		reject(data.loadPlayer(guest, state), "The frozen session cannot load again to claim offline cash")
		expect(
			store.calls == 2
				and store.records.player_116 == takeover
				and takeover.cash == 999
				and state.cash == 10000
				and not State.getSnapshot(guest).offlineEarnings,
			"A lost lease leaves the remote record and offline earnings untouched"
		)
		takeover.lockedBy, takeover.lockedAt = nil, nil
		local rejoin = { UserId = 116 }
		expect(
			data.loadPlayer(rejoin, State.createState()),
			"Lease loss releases the local key before the player leaves"
		)
		local record = store.records.player_116
		data.onPlayerRemoving(guest)
		expect(
			store.calls == 3 and store.records.player_116 == record,
			"Frozen leave cannot overwrite a replacement session"
		)
		data.onPlayerRemoving(rejoin)
		Base.removePlayer(guest, state)
		State.removePlayer(guest)
		State.addPlayer(guest)
		expect(State.isReady(guest), "Player removal clears the frozen flag")
		State.removePlayer(guest)
		table.remove(players, assert(table.find(players, guest)))
	end

	do
		local guest = { UserId = 117 }
		local state = State.addPlayer(guest)
		local store = persistence.fakeStore()
		local data, _, _, warnings = newPersistence(store)
		expect(data.loadPlayer(guest, state), "Transient autosave fixture loads")
		state.cash = 42
		store.beforeUpdate = function(key, transform)
			transform(store.records[key])
			error("temporary failure before commit")
		end
		local kicked = false
		guest.Kick = function()
			kicked = true
		end
		data.autosave()
		expect(
			State.isReady(guest) and not kicked and not data.getSession(guest).saveDisabled and #warnings == 0,
			"A transient autosave error leaves the player ready and saving enabled"
		)
		expect(store.records.player_117.cash ~= 42, "A failed autosave leaves the previous save in place")
		store.beforeUpdate = nil
		data.autosave()
		data.autosave()
		expect(
			store.calls == 3 and store.records.player_117.cash == 42 and store.records.player_117.lockedBy == "test",
			"The next autosave retries after an error and a successful retry marks the profile clean"
		)
		data.onPlayerRemoving(guest)
		State.removePlayer(guest)
	end

	for _, viaShutdown in { false, true } do
		local guest = { UserId = 118 }
		local kicked = false
		guest.Kick = function()
			kicked = true
		end
		local state = State.addPlayer(guest)
		local store = persistence.fakeStore()
		local data, _, _, warnings = newPersistence(store, function()
			tick(0)
		end)
		expect(data.loadPlayer(guest, state), "Autosave and final save race fixture loads")
		state.cash = 42
		store.beforeUpdate = function()
			store.beforeUpdate = nil
			coroutine.yield()
		end
		env.task.spawn(data.autosave)
		local newer = { cash = 101, lockedBy = "new server", lockedAt = 5000 }
		store.records.player_118 = newer
		if viaShutdown then
			data.onBindToClose()
		else
			data.onPlayerRemoving(guest)
			tick(0)
		end
		reject(kicked, "A lost autosave racing with its own final save cannot kick")
		expect(State.isReady(guest) ~= viaShutdown, "Only shutdown freezes the leaving player in the race")
		expect(
			store.calls == 3
				and store.records.player_118 == newer
				and #warnings == 1
				and string.find(warnings[1], "Final save lost ownership", 1, true),
			"The queued final save handles lost ownership once and keeps the newer profile"
		)
		State.removePlayer(guest)
	end

	for _, owner in { "foreign", "empty" } do
		local store = persistence.fakeStore()
		local data, delays, _, warnings = newPersistence(store)
		local guest, state = { UserId = 119 }, State.createState()
		expect(data.loadPlayer(guest, state), "Rejected final save fixture loads")
		state.cash = 42
		local newer = { cash = 99, lockedBy = if owner == "foreign" then "new server" else "" }
		store.records.player_119 = newer
		data.onPlayerRemoving(guest)
		expect(
			store.calls == 2
				and #delays == 0
				and store.records.player_119 == newer
				and #warnings == 1
				and string.find(warnings[1], "Final save lost ownership", 1, true),
			"A first final attempt rejects a foreign or empty lock, warns, and stops without retries"
		)
	end

	for _, emptyLock in { false, true } do
		local store = persistence.fakeStore()
		local data, delays, _, warnings = newPersistence(store)
		local guest, state = { UserId = 120 }, State.createState()
		expect(data.loadPlayer(guest, state), "Ambiguous final save fixture loads")
		state.cash = 52
		local committed
		store.afterUpdate = function(key)
			store.afterUpdate = nil
			committed = store.records[key]
			if emptyLock then
				committed.lockedBy = ""
			end
			error("final write committed but its response failed")
		end
		data.onPlayerRemoving(guest)
		expect(
			store.calls == 3
				and #delays == 1
				and delays[1] == 1
				and #warnings == 0
				and store.records.player_120 == committed
				and committed.cash == 52
				and committed.lockedBy == (if emptyLock then "" else nil)
				and not committed.lockedAt,
			"A final retry accepts the cleared lock from the same save's ambiguous commit without writing or warning"
		)
	end

	for _, viaShutdown in { false, true } do
		local store = persistence.fakeStore()
		local data, delays, advance, warnings = newPersistence(store)
		local guest, state = { UserId = 121 }, State.createState()
		expect(data.loadPlayer(guest, state), "Final save failure fixture loads")
		store.beforeUpdate = function()
			if viaShutdown then
				advance(24.5)
			end
			error("store offline")
		end
		if viaShutdown then
			data.onBindToClose()
			expect(store.calls == 2 and #delays == 1 and delays[1] == 0.5, "Shutdown stops retries at the deadline")
		else
			data.onPlayerRemoving(guest)
			expect(
				store.calls == 5 and #delays == 3 and delays[1] == 1 and delays[2] == 2 and delays[3] == 4,
				"Final save errors use all attempts with the existing retry delays"
			)
		end
		expect(
			#warnings == 1 and string.find(warnings[1], "Final save failed", 1, true),
			"An exhausted or deadline-limited final save logs a warning"
		)
		State.removePlayer(guest)
	end

	for _, ownLast in { false, true } do
		local guest = { UserId = 122 }
		local state = State.addPlayer(guest)
		local store = persistence.fakeStore()
		local data, _, _, warnings = newPersistence(store)
		expect(data.loadPlayer(guest, state), "Retried transform fixture loads")
		local own = store.records.player_122
		local foreign = { cash = 999, lockedBy = "new server", lockedAt = 5000 }
		state.cash = 65
		local firstResult
		store.beforeUpdate = function(key, transform)
			store.beforeUpdate = nil
			firstResult = transform(if ownLast then foreign else own)
			store.records[key] = if ownLast then own else foreign
		end
		data.autosave()
		expect(
			store.calls == 2 and (firstResult == nil) == ownLast and State.isReady(guest) == ownLast,
			"Autosave follows the last transform invocation when the owner changes during UpdateAsync"
		)
		if ownLast then
			expect(store.records.player_122.cash == 65 and #warnings == 0, "A final transform with our lock commits")
		else
			expect(
				store.records.player_122 == foreign and #warnings == 1,
				"A final transform with a foreign lock aborts"
			)
		end
		data.onPlayerRemoving(guest)
		State.removePlayer(guest)
	end

	do
		local original = {
			cash = 44,
			lastSeen = 4900,
			pedestals = { { slot = 1, bobaId = "classic_milk_tea", mutation = "Normal" } },
			extension = { value = true },
		}
		local store = persistence.fakeStore({ player_105 = original })
		local data = newPersistence(store)
		local playerKey = { UserId = 105 }
		local state = State.createState()
		store.beforeUpdate = function()
			store.beforeUpdate = nil
			coroutine.yield()
		end
		local outcome
		env.task.spawn(function()
			outcome = data.loadPlayer(playerKey, state)
		end)
		data.onPlayerRemoving(playerKey)
		data.autosave()
		expect(store.calls == 1, "Leaving mid-load does not write a blank profile")
		tick(0)
		local record = store.records.player_105
		expect(
			outcome == false
				and store.calls == 1
				and record == original
				and state.cash == 0
				and not data.getSession(playerKey),
			"A load transform after departure leaves the eligible record untouched"
		)
	end

	for _, stall in { false, true } do
		local store = persistence.fakeStore()
		local now = 5000
		local data = persistence.module.new({
			store = store,
			jobId = "shutdown",
			autoStart = false,
			clock = function()
				return now
			end,
			sleep = function(seconds: number)
				now += seconds
				tick(0)
			end,
		})
		for id = 106, 108 do
			local state = State.createState()
			expect(data.loadPlayer({ UserId = id }, state), "Shutdown fixture loads")
			state.cash = id
		end
		local started = 0
		store.beforeUpdate = function()
			started += 1
			repeat
				coroutine.yield()
			until not stall
		end
		data.onBindToClose()
		expect(started == 3, "Shutdown starts every final save before waiting for slow writes")
		if stall then
			expect(now - 5000 >= 25 and now - 5000 < 25.2, "Shutdown stops waiting at its deadline")
		else
			for id = 106, 108 do
				local record = store.records["player_" .. id]
				expect(
					record.cash == id and not record.lockedBy,
					"Shutdown saves each dirty profile and releases its lock"
				)
			end
			expect(now - 5000 < 1, "Shutdown returns as soon as the saves complete")
		end
		stall = false
		tick(0)
	end

	for _, mode in
		{
			"missing service",
			"unpublished Studio",
			"Studio access to APIs is not allowed",
			"You must publish this place to the web to access DataStore",
			"DataStore can't be accessed from client",
		}
	do
		local hasStore = mode ~= "unpublished Studio" and mode ~= "missing service"
		local engineCalls = 0
		local engineGame = {
			GameId = if mode == "unpublished Studio" then 0 elseif hasStore then 123 else nil,
			JobId = if mode == "missing service" then nil else "studio",
			GetService = function(_: any, name: string): any
				if name == "ReplicatedStorage" then
					return engine.ReplicatedStorage
				end
				if name ~= "DataStoreService" then
					return nil
				end
				engineCalls += 1
				if hasStore then
					return {
						GetDataStore = function(_: any, name: string)
							expect(name == "StealABoba_v1", "The configured DataStore name matches v1")
							return {
								UpdateAsync = function()
									error(mode)
								end,
							}
						end,
					}
				end
				return nil
			end,
		}
		local logs: { string } = {}
		local module = persistence.loadModule(engineGame, function(message: string)
			table.insert(logs, message)
		end)
		local data = module.new({ autoStart = false })
		local playerKey = { UserId = 109 }
		local state = State.createState()
		expect(data.loadPlayer(playerKey, state), mode .. " loads through the memory store")
		state.cash = 78
		data.onPlayerRemoving(playerKey)
		local rejoined = State.createState()
		expect(
			data.loadPlayer({ UserId = 109 }, rejoined) and rejoined.cash == 78,
			mode .. " keeps a save across a server-local rejoin"
		)
		expect(engineCalls == (if mode == "unpublished Studio" then 0 else 1), mode .. " selects the fallback once")
		engineGame.GameId = 0
		module.new({ autoStart = false })
		expect(
			#logs == 1 and string.find(logs[1], "using in-memory save", 1, true),
			"Memory fallback logs once per module"
		)
	end

	for _, firstSucceeds in { false, true } do
		local store = persistence.fakeStore()
		local engineGame = {
			GameId = 123,
			JobId = "studio",
			GetService = function(_: any, name: string): any
				if name == "ReplicatedStorage" then
					return engine.ReplicatedStorage
				end
				return {
					GetDataStore = function()
						return store
					end,
				}
			end,
		}
		store.beforeUpdate = function()
			if store.calls == 1 then
				if firstSucceeds then
					return
				end
				error("temporary failure")
			end
			error("You must publish this place to the web to access DataStore")
		end
		local data = persistence.loadModule(engineGame).new({ autoStart = false, sleep = function() end })
		if firstSucceeds then
			expect(data.loadPlayer({ UserId = 112 }, State.createState()), "Engine store succeeds on the first request")
		end
		reject(
			data.loadPlayer({ UserId = 113 }, State.createState()),
			"Studio errors on later requests keep the engine store"
		)
		expect(store.calls == (if firstSucceeds then 5 else 4), "Later Studio errors retry without falling back")
	end

	do
		local guest = makePlayer(2901)
		local key = "player_2901"
		persistence.store.records[key] = { version = 1, settings = { cameraShake = false, gearVisible = false } }
		local cleaned = persistence.module.sanitize({
			redeemedCodes = { retired = true, invalid = false, other = "true", [1] = true },
			settings = { soundEnabled = "off" },
		})
		local onlyCode = next(cleaned.redeemedCodes)
		expect(
			onlyCode == "retired" and next(cleaned.redeemedCodes, onlyCode) == nil and cleaned.settings.soundEnabled,
			"Save sanitization keeps retired redemptions and defaults malformed Sound settings"
		)

		local redeem = remotes.RedeemCode.OnServerEvent
		local function checkResult(reason: string?, reward: number?, ...: any)
			local count = toastCounts[guest] or 0
			local previous = codeResults[guest]
			redeem:Fire(guest, ...)
			local result = codeResults[guest]
			expect(
				result ~= previous
					and result.ok == (reason == nil)
					and result.reason == reason
					and result.reward == reward
					and type(result.message) == "string"
					and #result.message > 0,
				"RedeemCode returns the expected result"
			)
			if reason == "rate_limited" then
				expect(toastCounts[guest] == count, "Throttled redemptions do not flood toasts")
			else
				expect(toastCounts[guest] == count + 1 and toasts[guest] == result.message, "Redemption sends a toast")
			end
		end

		persistence.store.beforeUpdate = function()
			persistence.store.beforeUpdate = nil
			coroutine.yield()
		end
		playerService.PlayerAdded:Fire(guest)
		local state = State.getState(guest)
		checkResult("not_ready", nil, { code = "WELCOME" })
		expect(state.cash == 0 and next(state.redeemedCodes) == nil, "Loading redemptions grant nothing")
		tick(1)
		expect(
			State.isReady(guest)
				and next(state.redeemedCodes) == nil
				and state.settings.soundEnabled
				and updates[guest].settings.soundEnabled
				and not state.settings.cameraShake
				and not state.settings.gearVisible,
			"Old saves default redemption history and Sound while preserving existing settings"
		)
		for _, args in
			{
				table.pack(),
				table.pack("WELCOME"),
				table.pack({ code = "WELCOME", extra = true }),
				table.pack({ code = "WELCOME" }, nil),
			}
		do
			checkResult("invalid_payload", nil, table.unpack(args, 1, args.n))
			tick(0.5)
			checkResult("rate_limited", nil, { code = "WELCOME" })
			tick(0.5)
		end
		for _, value in { false, "", " \t\n ", string.rep(" ", 26) .. "WELCOME", string.rep("é", 17) } do
			checkResult("invalid_code", nil, { code = value })
			tick(1)
		end
		checkResult("unknown_code", nil, { code = "NOTACODE" })
		expect(state.cash == 0 and next(state.redeemedCodes) == nil, "Invalid attempts grant nothing")
		tick(1)
		checkResult(nil, 2400, { code = " \tWeLcOmE\r\n " })
		expect(
			state.cash == 2400
				and state.redeemedCodes.welcome
				and updates[guest].cash == 2400
				and updates[guest].redeemedCodes == nil,
			"Redemption grants cash and syncs the wallet while keeping code history on the server"
		)
		tick(1)
		checkResult("already_redeemed", nil, { code = "WELCOME" })
		expect(state.cash == 2400, "Duplicate redemption grants nothing")

		local set = remotes.UpdateSetting.OnServerEvent
		local beforeSetting = updates[guest]
		set:Fire(guest, { key = "soundEnabled", value = false, extra = true })
		expect(updates[guest] == beforeSetting, "Sound rejects extra setting fields")
		tick(0.25)
		set:Fire(guest, { key = "soundEnabled", value = false })
		expect(
			state.settings.soundEnabled == false
				and updates[guest].settings.soundEnabled == false
				and beforeSetting.settings.soundEnabled,
			"Sound toggles off in a fresh settings snapshot"
		)

		playerService.PlayerRemoving:Fire(guest)
		expect(
			persistence.store.records[key].redeemedCodes.welcome
				and persistence.store.records[key].settings.soundEnabled == false,
			"Leaving saves the redemption and Sound preference"
		)
		-- Reuse the mock Player to also check that leave cleared its cooldown.
		playerService.PlayerAdded:Fire(guest)
		state = State.getState(guest)
		checkResult("already_redeemed", nil, { code = "welcome" })
		expect(
			state.cash == 2400
				and state.settings.soundEnabled == false
				and updates[guest].settings.soundEnabled == false,
			"Rejoining restores cash, redemption history, and Sound"
		)
		set:Fire(guest, { key = "soundEnabled", value = true })
		expect(state.settings.soundEnabled and updates[guest].settings.soundEnabled, "Sound toggles back on")
		tick(1)
		checkResult(nil, 4500, { code = "BOBA" })
		local other = makePlayer(2902)
		playerService.PlayerAdded:Fire(other)
		local guestResult = codeResults[guest]
		redeem:Fire(other, { code = "SWEETSTART" })
		expect(
			codeResults[other].ok
				and codeResults[other].reward == 6000
				and State.getState(other).cash == 6000
				and codeResults[guest] == guestResult,
			"Redemption cooldowns and results are scoped to each player"
		)
		State.freezePlayer(guest)
		tick(1)
		checkResult("not_ready", nil, { code = "SWEETSTART" })
		expect(state.cash == 6900 and state.redeemedCodes.sweetstart == nil, "Frozen profiles cannot redeem")
		playerService.PlayerRemoving:Fire(other)
		table.remove(players, assert(table.find(players, other)))
		playerService.PlayerRemoving:Fire(guest)
		table.remove(players, assert(table.find(players, guest)))
	end

	do
		local customers = assets:FindFirstChild("Customers") or make("Folder", "Customers", assets)
		local customer = make("Model", "AA_PersistenceCustomer", customers)
		customer.PrimaryPart = part("CupAnchor", customer, 0, 2, 0)
		local gearAssets = make("Folder", "Gear", assets)
		local savedPair = persistence.makeShoePair(make("Folder", "Shoes", gearAssets), "RunningShoes")
		local guest = makePlayer(201)
		persistence.makeFoot(guest.Character, "LeftFoot", 1)
		persistence.makeFoot(guest.Character, "RightFoot", 2)
		local key = "player_201"
		persistence.store.records[key] = {
			version = 1,
			pendingCash = 12.5,
			speedLevel = 4,
			rebirthLevel = 2,
			pedestals = { { slot = 2, bobaId = "classic_milk_tea", mutation = "Gold" } },
			tutorialDone = true,
			ownedGear = { RunningShoes = true, TapiocaTrap = false },
			trapCharges = 3,
			equippedShoe = "RunningShoes",
		}
		local resumeLoad = false
		persistence.store.beforeUpdate = function()
			persistence.store.beforeUpdate = nil
			repeat
				coroutine.yield()
			until resumeLoad
		end
		playerService.PlayerAdded:Fire(guest)
		local state = State.getState(guest)
		reject(guest.Backpack:FindFirstChild("Tapioca Trap x1"), "The trap Tool waits for the profile to load")
		guest.CharacterAppearanceLoaded:Fire(guest.Character)
		reject(guest.Character:FindFirstChild("WornShoes"), "Shoes wait for the profile to load")
		local base = assert(bases[state.baseId], "Restored player has a cafe base")
		do
			local pickup = pickupInZone()
			movePlayer(guest, pickup:GetPivot().Position)
			remotes.GrabBoba.OnServerEvent:Fire(guest, pickup)
			checkGrabPrompt(pickup).Triggered:Fire(guest)
			reject(state.carrying or pickup.Parent ~= activeBobas, "Remote and GrabPrompt cannot grab during load")

			local carrying = { bobaId = "classic_milk_tea", mutation = "Normal", pickupId = "loading" }
			state.carrying = carrying
			state.unlockedSlots = catalog.MaxSlots
			state.cash = 10000
			state.pendingCash = 5.75
			for slot = 7, 9 do
				table.insert(
					state.pedestals,
					persistence.pedestal(state, {
						bobaId = "classic_milk_tea",
						mutation = "Normal",
						slot = slot,
						incomePerSec = 0,
					})
				)
			end
			State.recalcStats(state)
			local snapshot = updates[guest]
			local collectZone = base.CollectZone
			movePlayer(guest, collectZone.Position)
			remotes.DepositBoba.OnServerEvent:Fire(guest, 1)
			remotes.SellBoba.OnServerEvent:Fire(guest, { mode = "carried" })
			remotes.ShakeBobas.OnServerEvent:Fire(guest, { slotIndices = { 7, 8, 9 } })
			remotes.DropBoba.OnServerEvent:Fire(guest)
			remotes.CollectCash.OnServerEvent:Fire(guest)
			collectZone.Touched:Fire(guest.Character.PrimaryPart)
			remotes.UpgradeSpeed.OnServerEvent:Fire(guest)
			movePlayer(guest, base.SpawnPoint.Position)
			remotes.BuyGear.OnServerEvent:Fire(guest, { gearId = "Sneakers" })
			remotes.BuyGear.OnServerEvent:Fire(guest, { gearId = "TapiocaTrap" })
			expect(state.trapCharges == 0 and state.cash == 10000, "Trap purchases are blocked while loading")
			remotes.EquipGear.OnServerEvent:Fire(guest, { gearId = "Sneakers" })
			reject(state.ownedGear.Sneakers or state.equippedShoe, "Gear requests are blocked while the profile loads")
			remotes.UpdateSetting.OnServerEvent:Fire(guest, { key = "gearVisible", value = false })
			remotes.UpdateSetting.OnServerEvent:Fire(guest, { key = "cameraShake", value = false })
			expect(
				state.settings.gearVisible and state.settings.cameraShake,
				"Setting requests are blocked during load"
			)
			remotes.Rebirth.OnServerEvent:Fire(guest)
			local anchor = base.Pedestals.Pedestal_1.SlotAnchor
			movePlayer(guest, anchor.Position)
			anchor.PlacePrompt.Triggered:Fire(guest)
			expect(
				updates[guest] == snapshot and state.carrying == carrying,
				"Loading blocks gameplay requests and prompts"
			)
			tick(2)
			expect(
				state.cash == 10000
					and state.pendingCash == 5.75
					and state.speedLevel == 1
					and state.rebirthLevel == 0
					and #state.pedestals == 3
					and state.incomePerSec > 0,
				"Loading preserves progress and pauses pending income"
			)
			state.carrying = nil
		end
		resumeLoad = true
		tick(0)
		persistence.checkWornShoes(guest.Character, savedPair)
		local slot = base.Pedestals.Pedestal_2.SlotAnchor
		local restoredCup, restoredCustomer
		for _, model in placedBobas:GetChildren() do
			if model:GetAttribute("PedestalSlot") == 2 then
				if model.Name == customer.Name then
					restoredCustomer = model
				elseif model:GetAttribute("BobaId") == "classic_milk_tea" then
					restoredCup = model
				end
			end
		end
		expect(
			restoredCup
				and restoredCustomer
				and cframesMatch(restoredCup:GetPivot(), restoredCustomer.CupAnchor.CFrame)
				and cframesMatch(restoredCustomer:GetPivot(), slot.CFrame * CFrame.new(0, slot.Size.Y / 2, 0)),
			"Bootstrap restores the cup on the customer at the saved pedestal"
		)
		reject(slot.PlacePrompt.Enabled, "Restored occupied slot disables PlacePrompt")
		expect(base.Pedestals.Pedestal_1.SlotAnchor.PlacePrompt.Enabled, "Restored empty slot enables PlacePrompt")
		local income = catalog.computeIncome("classic_milk_tea", "Gold", 2)
		local restoredSpeed = catalog.getSpeedLevel(4).walkSpeed * 1.2
		expect(
			updates[guest].incomePerSec == income
				and updates[guest].cashPerSecond == income
				and state.rebirthMulti == 2
				and math.abs(guest.Character.Humanoid.WalkSpeed - restoredSpeed) < 0.001
				and updates[guest].equippedShoe == "RunningShoes"
				and updates[guest].ownedGear.RunningShoes
				and updates[guest].tutorialDone,
			"Bootstrap recalculates income and speed and syncs the restored tutorial state"
		)
		local sign = base.CollectZone:FindFirstChild("PendingCashSign")
		expect(
			sign.Enabled and sign:FindFirstChildOfClass("TextLabel").Text == "COLLECT $12",
			"Restore updates the cash sign"
		)
		do
			local oldCharacter = guest.Character
			local oldTrapTool = guest.Backpack:FindFirstChild("Tapioca Trap x1")
			expect(
				state.trapCharges == 1 and updates[guest].trapCharges == 1 and oldTrapTool and oldTrapTool:IsA("Tool"),
				"A legacy save with three charges loads and syncs one, granting a Tool even with the ownership flag off"
			)
			oldTrapTool.Parent = oldCharacter
			guest.CharacterRemoving:Fire(oldCharacter)
			reject(oldTrapTool.Parent, "Character removal destroys the equipped trap Tool")
			reject(oldCharacter:FindFirstChild("WornShoes"), "Character removal clears the worn shoes")
			expect(guest.CharacterAppearanceLoaded:ListenerCount() == 0, "Character removal disconnects appearance")
			local respawned = oldCharacter:Clone()
			guest.Character = respawned
			guest.CharacterAdded:Fire(respawned)
			local worn = persistence.checkWornShoes(respawned, savedPair)
			guest.CharacterAppearanceLoaded:Fire(oldCharacter)
			expect(worn.Parent == respawned, "A stale appearance event leaves the current shoes alone")
			guest.CharacterAppearanceLoaded:Fire(respawned)
			persistence.checkWornShoes(respawned, savedPair)
			expect(guest.CharacterAppearanceLoaded:ListenerCount() == 1, "Respawn replaces the appearance connection")
			expect(
				math.abs(respawned.Humanoid.WalkSpeed - restoredSpeed) < 0.001,
				"Respawn reapplies equipped shoe speed"
			)
			expect(
				guest.Backpack:FindFirstChild("Tapioca Trap x1").Activated:ListenerCount() == 1,
				"Respawn grants a fresh trap Tool"
			)
		end
		remotes.CollectCash.OnServerEvent:Fire(guest)
		expect(state.cash == 12 and state.pendingCash == 0.5, "The first request after restore can collect saved cash")
		tick(1.1)
		expect(state.pendingCash >= 0.5 + income, "Income resumes once the save is loaded")
		state.cash = 59
		playerService.PlayerRemoving:Fire(guest)
		table.remove(players, assert(table.find(players, guest)))
		reject(State.getState(guest), "Bootstrap removes the leaving player state")
		expect(guest.CharacterAppearanceLoaded:ListenerCount() == 0, "Player leave disconnects appearance")
		reject(guest.Character:FindFirstChild("WornShoes"), "Player leave clears the worn shoes")
		reject(guest.Backpack:FindFirstChild("Tapioca Trap x1"), "Player leave removes the trap Tool from the Backpack")
		expect(
			persistence.store.records[key].cash == 59
				and not persistence.store.records[key].lockedBy
				and not restoredCup.Parent
				and not restoredCustomer.Parent,
			"Bootstrap saves before removing the player's placed visuals"
		)

		local abandoned = makePlayer(202)
		persistence.store.records.player_202 = { cash = 184 }
		persistence.store.beforeUpdate = function()
			persistence.store.beforeUpdate = nil
			coroutine.yield()
		end
		playerService.PlayerAdded:Fire(abandoned)
		playerService.PlayerRemoving:Fire(abandoned)
		table.remove(players, assert(table.find(players, abandoned)))
		tick(0)
		reject(State.getState(abandoned), "A late Bootstrap load cannot resurrect a leaving player")
		expect(
			persistence.store.records.player_202.cash == 184
				and not persistence.store.records.player_202.lockedBy
				and abandoned.CharacterAdded:ListenerCount() == 0,
			"Leaving mid-load releases the lock and disconnects character handlers"
		)
		playerService.PlayerAdded:Fire(abandoned)
		reject(State.getState(abandoned), "A stale join callback cannot claim a base after the player leaves")

		local failed = makePlayer(203)
		persistence.store.beforeUpdate = function()
			error("DataStore unavailable")
		end
		playerService.PlayerAdded:Fire(failed)
		for _, seconds in { 1, 2, 4 } do
			tick(seconds)
		end
		expect(
			State.getState(failed).cash == 0
				and toasts[failed] == "Couldn't load your save. Progress won't be saved this session.",
			"Bootstrap warns players who have to play on defaults"
		)
		local failedState = State.getState(failed)
		failedState.pendingCash = 4.75
		remotes.CollectCash.OnServerEvent:Fire(failed)
		expect(failedState.cash == 4 and failedState.pendingCash == 0.75, "Gameplay opens when a load fails")
		expect(
			failed:GetAttribute("UnlockedZone") == 1 and updates[failed].unlockedZone == 1,
			"Save-disabled play mirrors the default unlock"
		)
		Base.removePlayer(failed, failedState)

		persistence.store.beforeUpdate = nil
		local closing, second, late = makePlayer(204), makePlayer(205), makePlayer(206)
		playerService.PlayerAdded:Fire(closing)
		playerService.PlayerAdded:Fire(second)
		local closingState, secondState = State.getState(closing), State.getState(second)
		expect(State.isReady(closing) and State.isReady(second), "Both shutdown fixtures load and become ready")
		seedEconomy(closingState)
		secondState.cash = 125
		local pickup = pickupInZone()
		movePlayer(closing, pickup:GetPivot().Position)
		persistence.grabPickup(closing, pickup)
		local carry = assert(closingState.carrying)
		Runway.awardCarriedEffect(closing, "Frosty")
		persistence.elapseReturnTime(closing)
		local lateProfile = {
			cash = 206,
			lastSeen = clock - 100,
			pedestals = { { slot = 1, bobaId = "classic_milk_tea", mutation = "Normal" } },
			extension = "preserve late profile",
		}
		persistence.store.records.player_206 = lateProfile
		persistence.store.beforeUpdate = function()
			persistence.store.beforeUpdate = nil
			coroutine.yield()
		end
		playerService.PlayerAdded:Fire(late)
		local lateState = State.getState(late)
		reject(State.isReady(late), "The late player is still loading as shutdown begins")

		local serialize = persistence.module.serialize
		local snapshots = 0
		persistence.module.serialize = function(state)
			expect(
				not State.isReady(closing)
					and not State.isReady(second)
					and not State.isReady(failed)
					and not State.isReady(late),
				"Shutdown freezes every session before serializing any profile"
			)
			snapshots += 1
			return serialize(state)
		end
		persistence.store.beforeUpdate = function(key)
			if key ~= "player_206" then
				coroutine.yield()
			end
		end
		local calls = persistence.store.calls
		env.task.spawn(persistence.close)
		persistence.module.serialize = serialize
		expect(snapshots == 2, "Shutdown snapshots the loaded players and skips the failed and loading sessions")
		checkFrozenActions(closing, closingState)
		local rolls = persistence.weatherRandom.calls
		Runway.recordChaseTime(closing, persistence.Events.Tuning.spicyChaseSeconds)
		expect(persistence.weatherRandom.calls == rolls, "A frozen player's chase cannot roll for a carry effect")
		tick(1.1)
		expect(
			closingState.pendingCash == 19.25 and closingState.incomePerSec > 0,
			"Shutdown pauses the accrual loop while keeping the saved state"
		)
		expect(
			closingState.carrying == carry and not carry.revealed and #carriedTools(closing) == 0,
			"The reveal and equip loop skips a frozen carrier after they return to the plaza"
		)
		local lateRecord = persistence.store.records.player_206
		expect(
			not State.isReady(late)
				and lateState.cash == 0
				and lateRecord == lateProfile
				and not State.getSnapshot(late).offlineEarnings,
			"A load transform during shutdown leaves gameplay disabled and the eligible record untouched"
		)
		State.finishLoading(late)
		reject(State.isReady(late), "A load finishing during shutdown leaves the player frozen")
		local closingRecord, secondRecord = persistence.store.records.player_204, persistence.store.records.player_205
		expect(
			closingRecord.cash == 10000
				and closingRecord.pendingCash == 19.25
				and #closingRecord.pedestals == 3
				and secondRecord.cash == 125
				and not closingRecord.lockedBy
				and not closingRecord.lockedAt
				and not secondRecord.lockedBy
				and not secondRecord.lockedAt,
			"Bootstrap saves both shutdown snapshots and releases their locks"
		)
		for _, leaving in { closing, second, late, failed } do
			playerService.PlayerRemoving:Fire(leaving)
			table.remove(players, assert(table.find(players, leaving)))
		end
		expect(persistence.store.calls == calls + 2, "Shutdown writes each loaded snapshot and the late load aborts")
		customer:Destroy()
		gearAssets:Destroy()
	end

	do
		local function offlineProfile(lastSeen: number?): any
			return {
				cash = 70,
				pendingCash = 2.5,
				rebirthLevel = 2,
				lastSeen = lastSeen,
				discovered = { ["classic_milk_tea:Gold"] = true, ["honey_pearl_tea:Normal"] = true },
				pedestals = {
					{ slot = 1, uid = 1, bobaId = "classic_milk_tea", mutation = "Gold", effect = "Frosty", xp = 30 },
					{ slot = 3, uid = 2, bobaId = "honey_pearl_tea", mutation = "Normal", xp = 29 },
				},
				storage = { { uid = 3, bobaId = "taro_pearl", mutation = "Galaxy", effect = "Stormy", xp = 301 } },
			}
		end
		local guest = make("Player", "OfflineEarningsGuest")
		guest.UserId = 207
		local key = "player_207"
		local rate = (5 * (1.5 + 2 - 1) * 1.04 * 2 + 12 * 2) * 1.1
		local function expectedAmount(seconds: number): number
			return math.floor(rate * 0.25 * seconds)
		end
		State.setEventProvider(function()
			return "MeteorShower", 60
		end)
		for _, elapsed in { 61, 43200, -60, 0 } do
			local original = offlineProfile(5000)
			local store = persistence.fakeStore({ [key] = original })
			local data, _, advance = newPersistence(store)
			local state = State.addPlayer(guest, true)
			advance(elapsed)
			local secondsAway = math.clamp(elapsed, 0, 28800)
			local amount = expectedAmount(secondsAway)
			expect(data.loadPlayer(guest, state), "An eligible profile loads with elapsed seconds " .. elapsed)
			local committed = store.records[key]
			expect(
				store.calls == 1
					and committed.lockedBy == "test"
					and committed.lastSeen == 5000 + elapsed
					and committed.cash == 70 + amount
					and state.cash == committed.cash
					and state.pendingCash == 2.5,
				"The load commits capped, whole wallet cash at the 25% pedestal rate alongside lastSeen"
			)
			expect(
				state.pedestals[1].xp == 30
					and state.pedestals[2].xp == 29
					and state.storage[1].xp == 301
					and committed.pedestals[1].xp == 30
					and committed.pedestals[2].xp == 29
					and committed.storage[1].xp == 301,
				"Offline income grants no XP to pedestals or storage"
			)
			reject(persistence.module.serialize(state).lastSeen, "lastSeen stays out of state serialization")
			State.recalcStats(state)
			State.syncPlayer(guest)
			expect(
				updates[guest].indexIncomeBonus == 0.1
					and updates[guest].activeEvent == "MeteorShower"
					and math.abs(updates[guest].cashPerSecond - 2 * rate) < 1e-8,
				"Live income uses the same leveled Index rate with the active weather multiplier"
			)
			reject(updates[guest].offlineEarnings, "Loading StateSync does not deliver the popup")
			State.finishLoading(guest)
			State.syncPlayer(guest)
			local popup = updates[guest].offlineEarnings
			if amount > 0 then
				expect(
					popup and popup.secondsAway == secondsAway and popup.amount == amount,
					"First post-load StateSync includes the capped time and whole cash grant"
				)
			else
				reject(popup, "A zero or backwards gap has no popup")
			end
			State.syncPlayer(guest)
			reject(updates[guest].offlineEarnings, "Later StateSync omits the popup")
			data.onPlayerRemoving(guest)
			State.removePlayer(guest)
			local rejoined = State.addPlayer(guest, true)
			expect(
				data.loadPlayer(guest, rejoined) and rejoined.cash == 70 + amount,
				"An immediate rejoin pays no more"
			)
			State.finishLoading(guest)
			State.syncPlayer(guest)
			reject(updates[guest].offlineEarnings, "An immediate rejoin has no popup")
			data.onPlayerRemoving(guest)
			State.removePlayer(guest)
		end

		for _, bad in { -1, 0 / 0, math.huge, -math.huge, "4900", false, {} } do
			reject(persistence.module.sanitize({ lastSeen = bad }).lastSeen, "Invalid lastSeen is discarded")
		end
		expect(persistence.module.sanitize({ lastSeen = 0 }).lastSeen == 0, "A zero timestamp is valid")
		local old = offlineProfile(nil)
		reject(persistence.module.sanitize(old).lastSeen, "A legacy profile has no lastSeen")
		local store = persistence.fakeStore({ [key] = old })
		local data, _, advance = newPersistence(store)
		local state = State.addPlayer(guest, true)
		expect(
			data.loadPlayer(guest, state) and state.cash == 70 and store.records[key].lastSeen == 5000,
			"A legacy save pays zero and begins tracking lastSeen on its first load"
		)
		State.finishLoading(guest)
		State.syncPlayer(guest)
		reject(updates[guest].offlineEarnings, "A legacy save has no first-load popup")
		advance(30)
		data.onPlayerRemoving(guest)
		State.removePlayer(guest)
		expect(store.records[key].lastSeen == 5030, "Leaving advances the legacy save timestamp")
		advance(60)
		state = State.addPlayer(guest, true)
		expect(
			data.loadPlayer(guest, state) and state.cash == 70 + expectedAmount(60),
			"A legacy profile earns from its final save on the next rejoin"
		)
		data.onPlayerRemoving(guest)
		State.removePlayer(guest)
		State.addPlayer(guest)
		State.syncPlayer(guest)
		reject(updates[guest].offlineEarnings, "Removal clears a popup that was never sent")
		State.removePlayer(guest)

		for _, recover in { true, false } do
			local ambiguousStore = persistence.fakeStore({ [key] = offlineProfile(4900) })
			local ambiguousData = newPersistence(ambiguousStore)
			local ambiguousState = State.addPlayer(guest, true)
			ambiguousStore.afterUpdate = function()
				ambiguousStore.afterUpdate = nil
				if not recover then
					ambiguousStore.beforeUpdate = function()
						if ambiguousStore.calls <= 4 then
							error("load request failed")
						end
					end
				end
				error("load committed but its reply was lost")
			end
			expect(
				ambiguousData.loadPlayer(guest, ambiguousState) == recover,
				"An ambiguous load uses the usual retries"
			)
			local record = ambiguousStore.records[key]
			State.finishLoading(guest)
			State.syncPlayer(guest)
			if recover then
				expect(
					record.cash == 70 + expectedAmount(100)
						and record.lastSeen == 5001
						and ambiguousState.cash == record.cash
						and updates[guest].offlineEarnings.amount == expectedAmount(100)
						and updates[guest].offlineEarnings.secondsAway == 100,
					"A confirmed retry preserves the initial grant and updates the timestamp without paying again"
				)
			else
				expect(
					record.cash == 70
						and record.lastSeen == 4900
						and record.lockedBy == nil
						and ambiguousState.cash == 0
						and not updates[guest].offlineEarnings,
					"An exhausted ambiguous load rolls back its grant when the store becomes reachable"
				)
			end
			ambiguousData.onPlayerRemoving(guest)
			State.removePlayer(guest)
		end

		for _, reason in { "store failure", "foreign lock", "retry", "frozen", "shutdown", "late departure" } do
			local original = offlineProfile(4900)
			local guardedStore = persistence.fakeStore({ [key] = original })
			local guardedData = newPersistence(guardedStore)
			local guardedState = State.addPlayer(guest, true)
			local zeroGap = offlineProfile(5000)
			if reason == "store failure" then
				guardedStore.beforeUpdate = function(_, transform)
					if guardedStore.calls <= 4 then
						expect(transform(original).cash > 70, "Failed request evaluates an eligible transform")
						error("request failed before commit")
					end
				end
			elseif reason == "foreign lock" then
				original.lockedBy, original.lockedAt = "another server", 5000
			elseif reason == "retry" then
				guardedStore.beforeUpdate = function(_, transform)
					expect(transform(original).cash > 70, "Discarded transform calculates a grant")
					guardedStore.records[key] = zeroGap
				end
			elseif reason == "frozen" then
				State.freezePlayer(guest)
			elseif reason == "shutdown" then
				guardedData.onBindToClose()
			else
				guardedStore.afterUpdate = function()
					guardedStore.afterUpdate = nil
					expect(guardedStore.records[key].cash > 70, "The departing load had a committed grant")
					guardedData.onPlayerRemoving(guest)
				end
			end

			local loaded = guardedData.loadPlayer(guest, guardedState)
			local record = guardedStore.records[key]
			expect(
				loaded == (reason == "retry")
					and guardedState.cash == (if loaded then 70 else 0)
					and record.cash == 70
					and record.lastSeen == (if loaded then 5000 else 4900),
				reason .. " leaves offline cash ungranted"
			)
			if reason == "frozen" or reason == "shutdown" then
				expect(guardedStore.calls == 0, reason .. " stops the load before any write")
			elseif reason == "foreign lock" then
				expect(
					guardedStore.calls == 4 and record == original,
					"Lock-wait transforms leave the record untouched"
				)
			elseif reason == "late departure" then
				reject(record.lockedBy or record.lockedAt, "A cancelled late commit releases its lease")
			end
			State.finishLoading(guest)
			State.syncPlayer(guest)
			reject(updates[guest].offlineEarnings, reason .. " sends no offline popup")
			guardedData.onPlayerRemoving(guest)
			State.removePlayer(guest)
		end
	end
end

function persistence.verifyGear()
	local gearAssets = make("Folder", "Gear", assets)
	local shoes = make("Folder", "Shoes", gearAssets)
	for _, name in { "Sneakers", "RunningShoes", "RocketBoots", "GalaxyKicks", "CometKicks", "BobaBlitz" } do
		persistence.makeShoePair(shoes, name)
	end
	local trapTemplate = make("Model", "TapiocaTrap", gearAssets)
	trapTemplate:SetAttribute("VisualTestMarker", true)
	local base = part("Base", trapTemplate, 6, 2, -7)
	base.Size = Vector3.new(4, 0.4, 4)
	base.CFrame *= CFrame.Angles(0.2, 0.3, 0.1)
	base.PivotOffset = CFrame.new(0.5, -0.1, 0)
	base.Anchored = false
	base.CanCollide = false
	base.CanTouch = true
	base.CanQuery = true
	local detail = part("Detail", make("Model", "Decoration", trapTemplate), 7, 3, -7)
	detail.Anchored = false
	detail.CanCollide = false
	detail.CanTouch = true
	detail.CanQuery = true
	make("Script", "VisualScript", detail)
	make("ModuleScript", "VisualModule", detail)
	make("ProximityPrompt", "VisualPrompt", detail)

	local shopper = makePlayer(210)
	local character = shopper.Character
	local leftFoot = persistence.makeFoot(character, "LeftFoot", 1)
	local rightFoot = persistence.makeFoot(character, "RightFoot", 2)
	local carrierPlayer = makePlayer(211)
	persistence.store.records.player_211 = { version = 1, trapCharges = 0 }
	playerService.PlayerAdded:Fire(shopper)
	playerService.PlayerAdded:Fire(carrierPlayer)
	local state = State.getState(shopper)
	local carriedByVictim = State.getState(carrierPlayer)
	local trapTool
	expect(
		state.trapCharges == 0 and updates[shopper].trapCharges == 0,
		"New profiles start and sync with zero charges"
	)
	reject(shopper.Backpack:FindFirstChild("Tapioca Trap x1"), "A new player spawns without a trap Tool")
	for _, child in carrierPlayer.Backpack:GetChildren() do
		expect(child.Name == "BobaStrawBat", "A saved zero balance grants no trap Tool on spawn")
	end

	local buy, equip = remotes.BuyGear.OnServerEvent, remotes.EquipGear.OnServerEvent
	local set = remotes.UpdateSetting.OnServerEvent
	local function request(remote: any, payload: any)
		tick(0.2)
		remote:Fire(shopper, payload)
	end
	local function checkSpeed(speed: number, label: string)
		expect(
			math.abs(shopper.Character.Humanoid.WalkSpeed - speed) < 0.001
				and math.abs(updates[shopper].walkSpeed - speed) < 0.001,
			label
		)
	end
	do
		local payload = { gearId = "TapiocaTrap" }
		local plaza = Vector3.new(0, 2, boundary - 3)
		movePlayer(shopper, plaza)
		state.cash = 249
		request(buy, payload)
		expect(state.cash == 249 and state.trapCharges == 0, "Unaffordable trap purchase preserves balances")
		state.cash = 1000
		movePlayer(shopper, Vector3.new(0, 2, boundary + 3))
		request(buy, payload)
		expect(state.cash == 1000 and state.trapCharges == 0, "Cannot buy charges on the runway")
		movePlayer(shopper, plaza)
		character.Humanoid.Health = 0
		request(buy, payload)
		expect(state.cash == 1000 and state.trapCharges == 0, "Dead players cannot buy charges")
		character.Humanoid.Health = 100
		for _, bad in { "TapiocaTrap", {}, { gearId = {} }, { gearId = "Unknown" } } do
			request(buy, bad)
			expect(state.cash == 1000 and state.trapCharges == 0, "Malformed requests cannot buy charges")
		end
		tick(0.2)
		buy:Fire(shopper, payload, {})
		expect(state.cash == 1000 and state.trapCharges == 0, "BuyGear rejects extra remote arguments")
		request(buy, payload)
		trapTool = shopper.Backpack:FindFirstChild("Tapioca Trap x1")
		expect(
			state.cash == 750
				and state.trapCharges == 1
				and updates[shopper].trapCharges == 1
				and trapTool
				and trapTool:IsA("Tool")
				and trapTool:FindFirstChild("Handle")
				and trapTool.Activated:ListenerCount() == 1,
			"Buying the first charge syncs the balance and grants a Tool from Assets.Tools"
		)
		request(buy, payload)
		expect(state.cash == 750 and state.trapCharges == 1, "Cannot buy a second charge at the cap")

		movePlayer(carrierPlayer, plaza)
		carriedByVictim.unlockedZone, carriedByVictim.cash = 2, 1000
		tick(0.2)
		buy:Fire(carrierPlayer, payload)
		expect(
			carriedByVictim.cash == 0
				and carriedByVictim.trapCharges == 1
				and carrierPlayer.Backpack:FindFirstChild("Tapioca Trap x1"),
			"Charges cost the unlocked zone price and immediately grant the Tool"
		)
		carriedByVictim.unlockedZone = 1
	end
	local function buyTrapFor(who: any)
		movePlayer(who, Vector3.new(0, 2, boundary - 3))
		State.getState(who).cash = 250
		tick(0.2)
		buy:Fire(who, { gearId = "TapiocaTrap" })
		return assert(who.Backpack:FindFirstChild("Tapioca Trap x1"))
	end
	movePlayer(shopper, Vector3.new(0, 2, boundary - 3))
	state.cash = 60000
	request(buy, { gearId = "GalaxyKicks" })
	expect(
		state.cash == 60000
			and not state.ownedGear.GalaxyKicks
			and toasts[shopper] == "Reach Rebirth 1 to unlock Galaxy Kicks!",
		"Galaxy Kicks require Rebirth 1 even with enough cash"
	)
	state.cash = 1499
	request(buy, { gearId = "Sneakers" })
	reject(state.ownedGear.Sneakers or state.cash ~= 1499, "Cannot buy shoes without enough cash")
	request(equip, { gearId = "Sneakers" })
	reject(state.equippedShoe, "Cannot equip unowned shoes")
	state.cash = 5000
	for _, payload in { 7, "Sneakers", {}, { gearId = 7 }, { gearId = "Unknown" }, { gearId = "BobaStrawBat" } } do
		request(buy, payload)
		reject(state.cash ~= 5000 or state.ownedGear.Sneakers, "BuyGear rejects malformed or non-shoe request")
	end
	movePlayer(shopper, Vector3.new(0, 2, boundary + 3))
	request(buy, { gearId = "Sneakers" })
	reject(state.ownedGear.Sneakers or state.cash ~= 5000, "Cannot buy shoes on the runway")
	movePlayer(shopper, Vector3.new(0, 2, boundary - 3))
	request(buy, { gearId = "Sneakers" })
	expect(
		state.cash == 3500
			and state.ownedGear.Sneakers
			and updates[shopper].ownedGear.Sneakers
			and toasts[shopper] == "Shoes purchased!",
		"Cash purchase grants ownership, shows feedback and updates the snapshot"
	)
	reject(state.equippedShoe or character:FindFirstChild("WornShoes"), "Buying a shoe does not equip it")
	local cashBeforeRunningShoes = state.cash + 15000
	state.cash = cashBeforeRunningShoes
	buy:Fire(shopper, { gearId = "RunningShoes" })
	reject(
		state.ownedGear.RunningShoes or state.cash ~= cashBeforeRunningShoes,
		"BuyGear rate-limits consecutive requests when the second purchase is affordable"
	)
	request(buy, { gearId = "Sneakers" })
	expect(state.cash == cashBeforeRunningShoes, "Buying an owned shoe leaves cash intact")
	request(equip, { gearId = "Sneakers", walkSpeed = 1000 })
	expect(updates[shopper].equippedShoe == "Sneakers", "EquipGear synchronizes the equipped shoe")
	do
		local sneakers, running = shoes.Sneakers, shoes.RunningShoes
		local worn = persistence.checkWornShoes(character, sneakers)
		expect(sneakers.LeftShoe.Upper.Anchored and sneakers.LeftShoe.Upper.VisualScript, "Templates remain intact")
		make("Folder", "WornShoes", character)
		request(equip, { gearId = "Sneakers" })
		reject(worn.Parent, "Refresh clears the previous visuals")
		for _ = 1, 2 do
			shopper.CharacterAppearanceLoaded:Fire(character)
			persistence.checkWornShoes(character, sneakers)
		end

		request(buy, { gearId = "RunningShoes" })
		expect(state.equippedShoe == "Sneakers", "Buying another shoe preserves the equipped pair")
		request(equip, { gearId = "RunningShoes" })
		persistence.checkWornShoes(character, running)
		checkSpeed(16 * 1.2, "Swapping shoes applies the new multiplier")
		for _, missing in
			{ shoes, running, running.RightShoe, running.RightShoe.Sole, running.RightShoe.Sole.FootAttachment }
		do
			local parent = missing.Parent
			missing.Parent = nil
			shopper.CharacterAppearanceLoaded:Fire(character)
			reject(character:FindFirstChild("WornShoes"), "Incomplete assets leave no worn shoe parts")
			checkSpeed(16 * 1.2, "Missing assets preserve the shoe multiplier")
			missing.Parent = parent
		end

		rightFoot:Destroy()
		request(equip, { gearId = "RunningShoes" })
		reject(character:FindFirstChild("WornShoes"), "A missing foot leaves no worn shoe parts")
		rightFoot = persistence.makeFoot(character, "RightFoot", 2)
		shopper.CharacterAppearanceLoaded:Fire(character)
		persistence.checkWornShoes(character, running)
		leftFoot.Name, rightFoot.Name = "Left Leg", "Right Leg"
		shopper.CharacterAppearanceLoaded:Fire(character)
		persistence.checkWornShoes(character, running, true)
		leftFoot.Name, rightFoot.Name = "LeftFoot", "RightFoot"
	end
	request(equip, { gearId = "Sneakers" })
	equip:Fire(shopper, {})
	expect(state.equippedShoe == "Sneakers", "EquipGear rate-limits consecutive requests")
	for _, payload in
		{ 7, { gearId = false }, { gearId = "Unknown" }, { gearId = "TapiocaTrap" }, { gearId = "RocketBoots" } }
	do
		request(equip, payload)
		expect(state.equippedShoe == "Sneakers", "EquipGear rejects bad types and unowned or non-shoe gear")
	end
	checkSpeed(16 * 1.1, "Equipping uses the server shoe multiplier")
	remotes.UpgradeSpeed.OnServerEvent:Fire(shopper)
	expect(state.speedLevel == 2, "Speed upgrades are available with shoes equipped")
	local leveledSpeed = catalog.getSpeedLevel(2).walkSpeed
	checkSpeed(leveledSpeed * 1.1, "Shoe multiplier stacks with speed level")
	grabFromRunway(shopper, zoneId)
	local carryMultiplier = catalog.getCarryMultiplier(state.carrying.bobaId, state.carrying.mutation)
	checkSpeed(leveledSpeed * 1.1 * carryMultiplier, "Carry slowdown applies after the shoe multiplier")
	do
		local held = persistence.checkHeldBoba(shopper)
		local heldBat = shopper.Backpack.BobaStrawBat
		heldBat.Parent = character
		local carrying = state.carrying
		local previousSettings = updates[shopper].settings
		request(set, { key = "gearVisible", value = false })
		reject(character:FindFirstChild("WornShoes"), "Hiding gear removes the worn shoes")
		expect(
			state.equippedShoe == "Sneakers"
				and state.settings.gearVisible == false
				and updates[shopper].settings.gearVisible == false
				and previousSettings.gearVisible == true,
			"Visibility preserves the equipped shoe and syncs a fresh settings snapshot"
		)
		expect(
			state.carrying == carrying and held.Parent == character and heldBat.Parent == character,
			"Hiding shoes preserves the carried Boba and held gear"
		)
		checkSpeed(leveledSpeed * 1.1 * carryMultiplier, "Hiding gear preserves speed while carrying")
		set:Fire(shopper, { key = "gearVisible", value = true })
		reject(state.settings.gearVisible, "Consecutive setting requests are rate-limited")
		request(set, { key = "cameraShake", value = false })
		expect(
			state.settings.cameraShake == false and updates[shopper].settings.cameraShake == false,
			"Camera shake updates state and the synced settings"
		)
		shopper.CharacterAppearanceLoaded:Fire(character)
		reject(character:FindFirstChild("WornShoes"), "Appearance refresh respects saved gear visibility")
		request(set, { key = "gearVisible", value = true })
		persistence.checkWornShoes(character, shoes.Sneakers)
		heldBat.Parent = shopper.Backpack
	end
	do
		for _, args in
			{
				table.pack(),
				table.pack("gearVisible"),
				table.pack({}),
				table.pack({ key = "gearVisible" }),
				table.pack({ value = false }),
				table.pack({ key = 1, value = false }),
				table.pack({ key = "unknown", value = false }),
				table.pack({ key = "gearVisible", value = "false" }),
				table.pack({ key = "cameraShake", value = 1 }),
				table.pack({ key = "gearVisible", value = false, extra = true }),
				table.pack({ key = "gearVisible", value = false }, nil),
			}
		do
			tick(0.2)
			local snapshot = updates[shopper]
			set:Fire(shopper, table.unpack(args, 1, args.n))
			expect(
				updates[shopper] == snapshot and state.settings.gearVisible and state.settings.cameraShake == false,
				"Malformed setting requests leave state and StateSync alone"
			)
		end
	end
	Runway.dropCarriedBoba(shopper, "manual")
	checkSpeed(leveledSpeed * 1.1, "Dropping removes carry slowdown")
	state.cash = catalog.getRebirthTier(1).requiredCash
	remotes.Rebirth.OnServerEvent:Fire(shopper)
	expect(
		state.cash == 0
			and state.rebirthLevel == 1
			and state.speedLevel == 1
			and state.ownedGear.Sneakers
			and state.equippedShoe == "Sneakers",
		"Rebirth resets speed and preserves owned and equipped shoes"
	)
	local starterSpeed = catalog.SpeedLevels[1].walkSpeed
	checkSpeed(starterSpeed * 1.1, "Rebirth applies the equipped shoe multiplier to starter speed")
	request(equip, {})
	reject(state.equippedShoe or updates[shopper].equippedShoe, "Empty equip payload unequips shoes")
	reject(character:FindFirstChild("WornShoes"), "Unequip removes both shoes")
	checkSpeed(starterSpeed, "Unequip restores starter speed")
	movePlayer(shopper, Vector3.new(0, 2, boundary - 3))
	state.cash = 60000
	request(buy, { gearId = "GalaxyKicks" })
	expect(state.cash == 0 and updates[shopper].ownedGear.GalaxyKicks, "Rebirth 1 unlocks the Galaxy Kicks purchase")

	local rig = activeBaristas[zoneId]
	local home = runwayMap[zoneId].PatrolWaypoints.WP_1.Position
	rig:PivotTo(CFrame.new(home + Vector3.new(0, 2, 0)))
	local aggro = rig:FindFirstChild("AggroAlert", true)
	local sleep = rig:FindFirstChild("SleepAlert", true)
	local dizzy = rig:FindFirstChild("StunAlert", true)
	local trapped = rig:FindFirstChild("TrapAlert", true)
	local hip = rig.PrimaryPart.LeftHip
	local testTraps = runtime.ActiveTraps
	local steps = function(seconds: number)
		tick(seconds)
		heartbeat:Fire(0.2)
	end
	local attackerBat = shopper.Backpack.BobaStrawBat
	attackerBat.Parent = shopper.Character
	local secondBat = carrierPlayer.Backpack.BobaStrawBat
	secondBat.Parent = carrierPlayer.Character
	local otherZoneCarry =
		{ bobaId = catalog.getBobasByZone(catalog.Zones[2].id)[1].id, mutation = "Normal", pickupId = "gear-test" }
	local rigPos = rig:GetPivot().Position
	rig:PivotTo(CFrame.new(rigPos + Vector3.new(4, 0, 0)))
	steps(0.2)
	expect(not aggro.Enabled and not sleep.Enabled, "A never-stunned Bobarista away from home starts returning")
	movePlayer(shopper, rig:GetPivot().Position)
	local beforeReturning = toastCounts[shopper]
	attackerBat.Activated:Fire()
	expect(
		toastCounts[shopper] == beforeReturning and not dizzy.Enabled,
		"A swing at a never-stunned returning Bobarista shows no toast"
	)
	rig:PivotTo(CFrame.new(rigPos))
	movePlayer(shopper, rigPos + Vector3.new(-1, 0, 0))
	movePlayer(carrierPlayer, rigPos + Vector3.new(6, 0, 0))
	carriedByVictim.carrying = sample
	steps(0.2)
	steps(0.41)
	expect(aggro.Enabled, "Bobarista chases the nearby carrier before either gear effect")
	attackerBat.Activated:Fire()
	expect(carriedByVictim.carrying and not dizzy.Enabled, "The quiet swing still consumes the bat cooldown")
	tick(1.5)
	attackerBat.Activated:Fire()
	expect(not carriedByVictim.carrying and not dizzy.Enabled, "A non-carrier bonks the player before the Bobarista")

	tick(1.5)
	carriedByVictim.carrying = sample
	state.carrying = otherZoneCarry
	attackerBat.Activated:Fire()
	expect(
		carriedByVictim.carrying
			and dizzy.Enabled
			and not aggro.Enabled
			and rig.PrimaryPart.Anchored
			and cframesMatch(hip.C0, CFrame.identity),
		"A carrying attacker stuns the Bobarista first, stopping the rig and resting its stride"
	)
	state.carrying = nil
	movePlayer(carrierPlayer, rigPos + Vector3.new(3, 0, 0))
	steps(0.4)
	local function expectBatWarning(tool: any, who: any, label: string)
		local count = toastCounts[who] or 0
		tool.Activated:Fire()
		expect(
			toastCounts[who] == count + 1
				and toasts[who] == "That Bobarista can only take one bat hit per chase."
				and who:GetAttribute("ToastKind") == "warning",
			label
		)
	end
	expectBatWarning(secondBat, carrierPlayer, "A second swinger gets a warning during the stun")
	steps(0.59)
	expect(carriedByVictim.carrying and dizzy.Enabled, "A stunned Bobarista cannot contact-bonk before one second")
	movePlayer(carrierPlayer, rigPos + Vector3.new(6, 0, 0))
	steps(0.011)
	expect(aggro.Enabled and not dizzy.Enabled and not rig.PrimaryPart.Anchored, "At one second the chase resumes")
	tick(0.51)
	state.carrying = otherZoneCarry
	local beforeFallback = toastCounts[shopper]
	attackerBat.Activated:Fire()
	expect(
		not dizzy.Enabled
			and not carriedByVictim.carrying
			and toastCounts[shopper] == beforeFallback + 1
			and toasts[shopper] == "You knocked a Boba loose!",
		"A carrying swinger falls through to a PvP bonk without a bat warning"
	)
	state.carrying = nil
	steps(1.51)
	local beforeSleeping = toastCounts[carrierPlayer]
	secondBat.Activated:Fire()
	expect(
		sleep.Enabled
			and not dizzy.Enabled
			and not rig.PrimaryPart.Anchored
			and toastCounts[carrierPlayer] == beforeSleeping,
		"A swing at a sleeping Bobarista shows no toast"
	)

	local trapToastCount = toastCounts[shopper] or 0
	local function expectTrapWarning(message: string)
		trapToastCount += 1
		expect(
			toastCounts[shopper] == trapToastCount
				and toasts[shopper] == message
				and shopper:GetAttribute("ToastKind") == "warning",
			"Trap rejection sends one warning: " .. message
		)
	end

	movePlayer(shopper, Vector3.new(0, 3, boundary - 1))
	trapTool.Parent = shopper.Character
	trapTool.Activated:Fire()
	reject(testTraps:FindFirstChild("TapiocaTrap"), "Trap placement requires the runway")
	expectTrapWarning("Tapioca Traps can only be placed on the runway.")
	tick(1)
	trapTool.Activated:Fire()
	movePlayer(shopper, home + Vector3.new(30, 3, 0))
	trapTool.Activated:Fire()
	expect(toastCounts[shopper] == trapToastCount, "Repeated trap rejections share a two-second warning limit")
	tick(1.01)
	trapTool.Activated:Fire()
	reject(testTraps:FindFirstChild("TapiocaTrap"), "Trap placement requires floor under the player")
	expectTrapWarning("Can't place a Tapioca Trap here.")
	tick(2.01)
	local feet = home + Vector3.new(1, 0, -1)
	movePlayer(shopper, feet + Vector3.new(0, 3, 0))
	shopper.Character.Humanoid.Health = 0
	trapTool.Activated:Fire()
	reject(testTraps:FindFirstChild("TapiocaTrap"), "Dead players cannot place traps")
	shopper.Character.Humanoid.Health = 100
	trapTool.Parent = shopper.Backpack
	trapTool.Activated:Fire()
	reject(testTraps:FindFirstChild("TapiocaTrap"), "A trap in the Backpack cannot be activated")
	expect(toastCounts[shopper] == trapToastCount, "Invalid trap activations stay silent")
	expect(state.trapCharges == 1, "Failed placements preserve charges")
	attackerBat.Parent = shopper.Backpack
	trapTool.Parent = shopper.Character
	do
		local left = part("LeftHand", character, 0, 0, 0)
		local animate = make("LocalScript", "Animate", character)
		make("Animation", "ToolNoneAnim", make("StringValue", "toolnone", animate))
		grabFromRunway(shopper, zoneId)
		persistence.checkHeldBoba(shopper, left)
		reject(persistence.poseTracks[character.Humanoid], "Grabbing with a trap equipped starts without a carry pose")
	end
	trapToastCount = toastCounts[shopper]
	movePlayer(shopper, feet + Vector3.new(0, 3, 0))
	trapTool.Activated:Fire()
	expect(toastCounts[shopper] == trapToastCount, "Successful trap placement sends no rejection warning")
	expect(
		state.trapCharges == 0 and updates[shopper].trapCharges == 0 and not trapTool.Parent,
		"Successful placement spends and syncs the charge and removes the equipped Tool"
	)
	local pad = testTraps:FindFirstChild("TapiocaTrap")
	expect(
		pad
			and pad:IsA("Model")
			and pad ~= trapTemplate
			and pad:GetAttribute("VisualTestMarker")
			and pad.PrimaryPart == pad.Base
			and pad.Decoration:FindFirstChild("Detail"),
		"Trap placement works while carrying, cloning the asset and using Base when PrimaryPart is unset"
	)
	expect(Runway.dropCarriedBoba(shopper, "manual"), "Trap placement preserves the Boba until it is dropped")
	attackerBat.Parent = shopper.Character
	trapToastCount = toastCounts[shopper]
	local floor = runwayMap[zoneId].Floor
	expect(
		cframesMatch(
			pad.Base.CFrame * CFrame.new(0, -pad.Base.Size.Y / 2, 0),
			CFrame.new(feet.X, floor.Position.Y + floor.Size.Y / 2, feet.Z)
		),
		"The bottom of Base sits flat on the runway floor at the player's feet"
	)
	for _, instance in pad:GetDescendants() do
		if instance:IsA("BasePart") then
			expect(
				instance.Anchored and not instance.CanCollide and not instance.CanTouch and not instance.CanQuery,
				instance.Name .. " is anchored and excluded from collisions, touches and queries"
			)
		end
	end
	reject(
		pad:FindFirstChildWhichIsA("LuaSourceContainer", true) or pad:FindFirstChildWhichIsA("ProximityPrompt", true),
		"The placed clone strips scripts and prompts"
	)
	trapTool = buyTrapFor(shopper)
	movePlayer(shopper, feet + Vector3.new(0, 3, 0))
	trapTool.Parent = shopper.Character
	steps(11.81)
	trapToastCount = toastCounts[shopper]
	trapTool.Activated:Fire()
	expectTrapWarning("Your Tapioca Trap is still active.")
	expect(state.trapCharges == 1, "An active trap blocks placement without spending")
	expect(
		sleep.Enabled and #testTraps:GetChildren() == 1 and pad.Parent == testTraps,
		"Sleeping Bobaristas leave traps alone and owners can only place one"
	)
	steps(7.98)
	expect(pad.Parent == testTraps, "Untriggered traps remain before 20 seconds")
	steps(0.011)
	reject(testTraps:FindFirstChild("TapiocaTrap"), "Untriggered traps despawn after 20 seconds")
	expect(state.trapCharges == 1, "An expired trap gives no refund")

	trapTemplate.Parent = nil
	local placedAt = clock
	trapTool.Activated:Fire()
	pad = testTraps:FindFirstChild("TapiocaTrap")
	expect(
		pad and pad:IsA("Part") and pad:FindFirstChildWhichIsA("TextLabel", true).Text == "TAPIOCA TRAP",
		"Missing Assets.Gear.TapiocaTrap falls back to a labeled pad with the held Tool template present"
	)
	grabFromRunway(carrierPlayer, zoneId)
	movePlayer(carrierPlayer, rig:GetPivot().Position + Vector3.new(11, 0, 0))
	steps(0.2)
	expect(aggro.Enabled and pad.Parent == testTraps, "A sleeping Bobarista wakes before it can trigger a trap")
	attackerBat.Activated:Fire()
	expect(dizzy.Enabled, "Sleeping resets the bat limit, allowing a stun during the next wake beat")
	steps(placedAt + 0.749 - clock)
	expect(pad.Parent == testTraps and not trapped.Enabled, "Traps are unarmed just before 0.75 seconds")
	steps(placedAt + 0.75 - clock)
	expect(
		trapped.Enabled and dizzy.Enabled and rig.PrimaryPart.Anchored and #testTraps:GetChildren() == 0,
		"At 0.75 seconds the trap can trigger, and the overlapping stun still freezes the rig"
	)

	local helper = makePlayer(212)
	playerService.PlayerAdded:Fire(helper)
	local helperTrap = buyTrapFor(helper)
	helperTrap.Parent = helper.Character
	movePlayer(helper, feet + Vector3.new(0, 3, 0))
	helperTrap.Activated:Fire()
	local secondPad = assert(testTraps:FindFirstChild("TapiocaTrap"))

	steps(placedAt + 1.051 - clock)
	expect(
		not trapped.Enabled and dizzy.Enabled and rig.PrimaryPart.Anchored,
		"Trap expiry leaves the overlapping bat stun in place"
	)
	steps(placedAt + 1.211 - clock)
	expect(
		aggro.Enabled
			and not dizzy.Enabled
			and not rig.PrimaryPart.Anchored
			and math.abs(rig.Humanoid.WalkSpeed - catalog.Zones[1].chaseSpeed) < 0.001,
		"The Bobarista resumes full chase speed when both effects have expired"
	)
	steps(0.5)
	expect(secondPad.Parent == testTraps, "An already-trapped Bobarista leaves a second player's armed trap alone")

	expect(Runway.dropCarriedBoba(carrierPlayer, "manual"), "Drop the Boba during the chase")
	rig:PivotTo(CFrame.new(feet + Vector3.new(3, 2, 0)))
	steps(0.2)
	expect(not aggro.Enabled and not sleep.Enabled, "A Bobarista away from its nest starts returning")
	expectBatWarning(attackerBat, shopper, "A returning Bobarista that was already stunned still triggers the warning")
	expect(not dizzy.Enabled and secondPad.Parent == testTraps, "A returning Bobarista ignores both gear effects")
	grabFromRunway(carrierPlayer, zoneId)
	movePlayer(carrierPlayer, rig:GetPivot().Position + Vector3.new(7, 0, 0))
	steps(0.2)
	steps(0.2)
	expect(aggro.Enabled and secondPad.Parent == testTraps, "Regrabbing before sleep preserves the trap limit")
	expectBatWarning(secondBat, carrierPlayer, "Regrabbing before sleep preserves the bat limit")
	expect(not dizzy.Enabled, "Regrabbing during a return does not allow a second stun")

	expect(Runway.dropCarriedBoba(carrierPlayer, "manual"), "End the chase by letting the Bobarista reach its nest")
	rig:PivotTo(CFrame.new(rigPos))
	steps(0.5)
	expect(sleep.Enabled and secondPad.Parent == testTraps, "Sleeping resets the limits and leaves the trap intact")
	grabFromRunway(carrierPlayer, zoneId)
	movePlayer(carrierPlayer, rig:GetPivot().Position + Vector3.new(11, 0, 0))
	steps(0.2)
	steps(0.41)
	expect(
		trapped.Enabled and #testTraps:GetChildren() == 0,
		"A second owner's trap can help the carrier once a new chase begins"
	)
	attackerBat.Activated:Fire()
	expect(
		trapped.Enabled and dizzy.Enabled and rig.PrimaryPart.Anchored,
		"A fresh bat stun also works on a trapped Bobarista"
	)
	expect(Runway.dropCarriedBoba(carrierPlayer, "manual"), "End the new chase")

	trapTool = buyTrapFor(shopper)
	movePlayer(shopper, feet + Vector3.new(0, 3, 0))
	trapTool.Parent = shopper.Character
	tick(placedAt + 19.99 - clock)
	trapToastCount = toastCounts[shopper]
	trapTool.Activated:Fire()
	reject(testTraps:FindFirstChild("TapiocaTrap"), "A consumed trap still imposes a 20-second placement cooldown")
	expectTrapWarning("Your Tapioca Trap is recharging.")
	expect(state.trapCharges == 1, "Cooldown rejection spends nothing")
	tick(0.01)
	trapTool.Activated:Fire()
	expect(
		testTraps:FindFirstChild("TapiocaTrap")
			and state.trapCharges == 0
			and updates[shopper].trapCharges == 0
			and not trapTool.Parent,
		"Spending the last charge removes the Tool and leaves the placed trap"
	)
	expect(toastCounts[shopper] == trapToastCount, "Successful placement after cooldown sends no rejection warning")
	tick(8)
	expect(#testTraps:GetChildren() == 1, "The old trap's despawn callback cannot remove its replacement")

	playerService.PlayerRemoving:Fire(helper)
	table.remove(players, assert(table.find(players, helper)))
	movePlayer(shopper, Vector3.new(0, 2, boundary - 3))
	state.unlockedZone, state.cash = 5, 10000
	request(buy, { gearId = "TapiocaTrap" })
	trapTool = assert(shopper.Backpack:FindFirstChild("Tapioca Trap x1"))
	expect(state.cash == 0 and state.trapCharges == 1, "Zone five purchase restores a depleted Tool")
	state.unlockedZone = 1
	for _, shoe in
		{
			{ id = "CometKicks", tier = 2, price = 120000, multiplier = 1.55 },
			{ id = "BobaBlitz", tier = 3, price = 500000, multiplier = 1.7 },
		}
	do
		state.cash = shoe.price
		request(buy, { gearId = shoe.id })
		expect(state.cash == shoe.price and not state.ownedGear[shoe.id], shoe.id .. " is locked before its tier")
		state.cash = catalog.getRebirthTier(shoe.tier).requiredCash
		remotes.Rebirth.OnServerEvent:Fire(shopper)
		expect(state.rebirthLevel == shoe.tier, shoe.id .. " unlocks at its required tier")
		state.cash = shoe.price
		request(buy, { gearId = shoe.id })
		expect(state.cash == 0 and state.ownedGear[shoe.id], shoe.id .. " can be purchased for its catalog price")
		request(equip, { gearId = shoe.id })
		expect(updates[shopper].equippedShoe == shoe.id, shoe.id .. " can be equipped")
		persistence.checkWornShoes(character, shoes[shoe.id])
		checkSpeed(starterSpeed * shoe.multiplier, shoe.id .. " applies its multiplier")
	end
	state.cash = catalog.getRebirthTier(4).requiredCash
	remotes.Rebirth.OnServerEvent:Fire(shopper)
	expect(state.rebirthLevel == 4, "Rebirth 4 unlocks the last speed level")
	state.speedLevel, state.cash = 14, 300000
	tick(0.2)
	remotes.UpgradeSpeed.OnServerEvent:Fire(shopper)
	expect(
		state.speedLevel == 15 and state.cash == 0 and updates[shopper].speedLevel == 15,
		"UpgradeSpeed purchases level 15 for its catalog price"
	)
	checkSpeed(61.2, "Level 15 with Boba Blitz reaches the top uncarried speed")
	state.cash = 1000000
	tick(0.2)
	remotes.UpgradeSpeed.OnServerEvent:Fire(shopper)
	expect(
		state.speedLevel == 15 and state.cash == 1000000 and toasts[shopper] == "Your speed is already maxed out.",
		"UpgradeSpeed stops at level 15"
	)

	playerService.PlayerRemoving:Fire(shopper)
	playerService.PlayerRemoving:Fire(carrierPlayer)
	table.remove(players, assert(table.find(players, shopper)))
	table.remove(players, assert(table.find(players, carrierPlayer)))
	expect(#testTraps:GetChildren() == 0, "Owner leave removes the active trap")
	reject(trapTool.Parent, "Owner leave removes the replenished trap Tool")
	local saved = persistence.store.records.player_210
	expect(
		saved.version == 1
			and saved.speedLevel == 15
			and saved.ownedGear.CometKicks
			and saved.ownedGear.BobaBlitz
			and saved.equippedShoe == "BobaBlitz",
		"Both new shoes and the top level are stored in the existing save format"
	)
	local rejoined = makePlayer(210)
	playerService.PlayerAdded:Fire(rejoined)
	local restored = updates[rejoined]
	expect(
		saved.trapCharges == 1 and restored.trapCharges == 1 and rejoined.Backpack:FindFirstChild("Tapioca Trap x1"),
		"Rejoining recreates the Tool with the saved charge count"
	)
	expect(
		restored.speedLevel == 15
			and restored.ownedGear.CometKicks
			and restored.ownedGear.BobaBlitz
			and restored.equippedShoe == "BobaBlitz"
			and math.abs(restored.walkSpeed - 61.2) < 0.001,
		"Rejoining restores both new shoes, the equipped pair, and level 15 speed"
	)
	playerService.PlayerRemoving:Fire(rejoined)
	table.remove(players, assert(table.find(players, rejoined)))
	gearAssets:Destroy()
	trapTemplate:Destroy()
end

function persistence.verifyEffects()
	local bobaId = boba.id
	local baseIncome = boba.baseIncome
	expect(catalog.computeIncome(bobaId, "Galaxy", 0, "Stormy") == baseIncome * 8.5, "Galaxy Stormy earns 8.5x")
	expect(catalog.computeIncome(bobaId, "Galaxy", 3, "Stormy") == baseIncome * 8.5 * 3, "Rebirth multiplies the stack")
	expect(catalog.getSellPrice(bobaId, "Galaxy", "Stormy") == baseIncome * 8.5 * 12, "Sell price uses the stack")
	for _, effectId in { "Unknown", "Normal" } do
		expect(
			catalog.computeIncome(bobaId, "Gold", 2, effectId) == catalog.computeIncome(bobaId, "Gold", 2, nil)
				and catalog.getSellPrice(bobaId, "Gold", effectId) == catalog.getSellPrice(bobaId, "Gold", nil),
			"Unknown effects act like nil"
		)
	end
	local profile = persistence.module.sanitize({
		version = 1,
		pedestals = {
			{ slot = 1, bobaId = bobaId, mutation = "Gold" },
			{ slot = 2, bobaId = bobaId, mutation = "Gold", effect = "Unknown" },
			{ slot = 3, bobaId = bobaId, mutation = "Gold", effect = 4 },
			{ slot = 4, bobaId = bobaId, mutation = "Gold", effect = "Fizzy" },
		},
	})
	expect(profile.version == 1 and #profile.pedestals == 4, "Effects use the existing save version and slot rules")
	for index = 1, 3 do
		local entry = profile.pedestals[index]
		expect(
			entry.effect == nil and entry.slot == index and entry.bobaId == bobaId and entry.mutation == "Gold",
			"An absent or invalid effect leaves the saved pedestal intact"
		)
	end
	expect(profile.pedestals[4].effect == "Fizzy", "Sanitize retains a known effect")

	local guest = makePlayer(301)
	playerService.PlayerAdded:Fire(guest)
	local state = State.getState(guest)
	local base = bases[assert(state.baseId)]
	local spot = base.CollectZone.Position
	reject(remotes.EffectRevealed.OnServerEvent:ListenerCount() > 0, "No inbound effect remote")
	reject(Runway.setEffectOnCarried(guest, "Spicy"), "Setter requires a carried Boba")
	reject(Runway.setEffectOnPickup("missing", "Spicy"), "Setter requires a live pickup")

	local function grab(pickup: any)
		movePlayer(guest, pickup:GetPivot().Position + Vector3.new(0, 2, 0))
		Runway.grab(guest, pickup)
		return persistence.checkHeldBoba(guest)
	end

	local function checkHidden(model: any)
		local instances = model:GetDescendants()
		table.insert(instances, model)
		for _, instance in instances do
			reject(string.find(instance.Name, "Effect_", 1, true), "Hidden Boba has no effect model")
			for key, value in instance:GetAttributes() do
				reject(string.find(string.lower(key), "effect", 1, true), "Hidden Boba has no effect attribute")
				reject(catalog.getEffect(value), "Hidden Boba has no effect ID in attributes")
			end
		end
	end

	local function checkHiddenCarry(held: any, eventCount: number)
		checkHidden(held)
		local snapshot = updates[guest].carrying
		for key in snapshot do
			expect(key == "bobaId" or key == "mutation" or key == "pickupId", "Hidden StateSync carrying keys")
		end
		expect(held.Name == "HeldBoba" and #carriedTools(guest) == 0, "Hidden carry has no inventory Tool")
		expect(#(effectReveals[guest] or {}) == eventCount, "Hidden Boba emits no reveal event")
		for _, effect in catalog.Effects do
			reject(string.find(toasts[guest], effect.id, 1, true), "Hidden effect is absent from toasts")
		end
	end

	local function checkReveal(index: number, effectId: string)
		local reveals = effectReveals[guest]
		expect(reveals and #reveals == index, "EffectRevealed fires once for this carry")
		local payload, synced = reveals[index].payload, reveals[index].carrying
		local keys = 0
		for _ in payload do
			keys += 1
		end
		expect(
			keys == 3 and payload.effect == effectId and payload.bobaId == bobaId and payload.mutation == "Gold",
			"EffectRevealed sends exactly bobaId, mutation, and effect"
		)
		expect(synced.effect == effectId and synced.revealed == nil, "Reveal syncs before clearing the carried Boba")
	end

	local pickup = spawnTestPickup(guest, bobaId, "Gold")
	local pickupId = pickup:GetAttribute("PickupId")
	expect(Runway.setEffectOnPickup(pickupId, "Stormy"), "Set an unclaimed pickup effect by ID")
	expect(Runway.setEffectOnPickup(pickup, nil), "Clear a pickup effect by Model")
	local cloneBoba = Runway.cloneBoba
	Runway.cloneBoba = function(id: string, mutation: string)
		reject(Runway.setEffectOnPickup(pickup, "Stormy"), "Setter rejects a pickup during claim")
		return cloneBoba(id, mutation)
	end
	local held = grab(pickup)
	Runway.cloneBoba = cloneBoba
	reject(state.carrying.effect, "Cleared pickup is grabbed without an effect")
	checkHiddenCarry(held, 0)
	persistence.elapseReturnTime(guest)
	movePlayer(guest, spot)
	tick(0.1)
	local tool = checkCarriedTool(guest)
	expect(held.Parent == nil, "An effectless carry also swaps at the safe-zone poll")
	expect(not effectReveals[guest], "An effectless Boba crossing does not fire")
	expect(Runway.setEffectOnCarried(guest, "Frosty"), "Setter applies an effect in the safe zone")
	checkReveal(1, "Frosty")
	expect(
		tool.Name == "Frosty [Gold] " .. boba.name and not tool:FindFirstChild("Effect_Frosty", true),
		"Missing visual assets preserve the immediate reveal and name"
	)
	expect(Runway.setEffectOnCarried(guest, nil), "Setter clears a revealed effect")
	expect(
		tool.Name == "[Gold] " .. boba.name and not updates[guest].carrying.effect,
		"Clear updates tool and snapshot"
	)
	Base.sellBoba(guest, { mode = "carried" })

	local effectAssets = make("Folder", "BobaEffects", assets)
	for _, entry in catalog.Effects do
		local model = make("Model", entry.vfxName, effectAssets)
		model:SetAttribute("BobaId", bobaId)
		model:SetAttribute("Mutation", "Gold")
		model.PrimaryPart = part("Root", model, 0, 0, 0)
		model.PrimaryPart.Transparency = 1
		part("Decoration", model, 2, 3, -1)
		make("Script", "AssetScript", model)
		local weld = make("WeldConstraint", "TemplateWeld", model.PrimaryPart)
		weld.Part0, weld.Part1 = bobas[bobaId].PrimaryPart, model.PrimaryPart
	end
	local shell = part("CupShell", bobas[bobaId], 0, 0, 0)
	local customers = make("Folder", "Customers", assets)
	local customer = make("Model", "EffectsCustomer", customers)
	customer.PrimaryPart = part("CupAnchor", customer, 1, 2, -1)

	local function checkVisual(cup: any, effectId: string, scale: number): any
		local entry = catalog.getEffect(effectId)
		local visual = assert(cup:FindFirstChild(entry.vfxName))
		local template = effectAssets[entry.vfxName]
		local offset = template:GetPivot():ToObjectSpace(template.Decoration.CFrame)
		expect(
			cframesMatch(visual:GetPivot(), cup:GetPivot())
				and visual.Decoration.Size == template.Decoration.Size * scale
				and cframesMatch(visual.Decoration.CFrame, cup:GetPivot() * (offset.Rotation + offset.Position * scale)),
			"Effect aligns to the cup pivot at the cup's scale"
		)
		reject(visual:FindFirstChildWhichIsA("LuaSourceContainer", true), "Effect clones have no scripts")
		local mount = cup:FindFirstChild("CupShell", true) or cup.PrimaryPart
		for _, part in { visual.Root, visual.Decoration } do
			expect(
				part.Massless and not part.Anchored and not part.CanCollide and not part.CanTouch and not part.CanQuery,
				"Effect parts are unanchored, massless, and noninteractive"
			)
			local weld = part:FindFirstChildOfClass("WeldConstraint")
			expect(
				weld and weld.Part1 == part and weld.Part0 == (if part == visual.Root then mount else visual.Root),
				"Effect parts remain welded after scaling and replace the template's external weld"
			)
		end
		return visual
	end

	pickup = spawnTestPickup(guest, bobaId, "Gold")
	expect(Runway.setEffectOnPickup(pickup, "Spicy"), "Set a runway effect with assets available")
	reject(Runway.setEffectOnPickup(pickup, "Unknown"), "Pickup setter rejects an unknown effect")
	checkHidden(pickup)
	held = grab(pickup)
	expect(state.carrying.effect == "Spicy", "Grab preserves the server-only effect")
	reject(Runway.setEffectOnCarried(guest, "Unknown"), "Carried setter rejects an unknown effect")
	expect(Runway.setEffectOnCarried(guest, "Spicy"), "Carried setter accepts a valid effect on the runway")
	checkHiddenCarry(held, 1)
	tick(0.1)
	checkHiddenCarry(held, 1)

	persistence.elapseReturnTime(guest)
	movePlayer(guest, Vector3.new(0, 2, boundary))
	expect(Runway.setEffectOnCarried(guest, "Spicy"), "A setter can reveal an in-hand effect before the safe-zone poll")
	checkReveal(2, "Spicy")
	expect(persistence.checkHeldBoba(guest) == held, "An in-hand reveal does not create the Tool early")
	local inHandEffect = checkVisual(held.Cup, "Spicy", 0.5)
	expect(Runway.setEffectOnCarried(guest, "Stormy"), "A setter updates a revealed effect while held")
	reject(inHandEffect.Parent, "Replacing a revealed in-hand effect removes its old visual")
	checkVisual(held.Cup, "Stormy", 0.5)
	expect(
		persistence.checkHeldBoba(guest) == held,
		"Replacing an in-hand effect keeps the cup free of identity attributes"
	)
	expect(Runway.setEffectOnCarried(guest, "Spicy"), "Restore the original effect before the swap")
	tick(0.1)
	tool = checkCarriedTool(guest)
	local cup = tool:FindFirstChildOfClass("Model")
	local spicy = checkVisual(cup, "Spicy", 0.5)
	expect(
		tool.Name == "Spicy [Gold] " .. boba.name
			and guest.Character.Humanoid:GetAttribute("EquippedToolName") == tool.Name,
		"Safe-zone swap equips the Tool with its final name"
	)
	movePlayer(guest, Vector3.new(0, 2, boundary + 4))
	tick(0.1)
	expect(
		checkCarriedTool(guest) == tool and spicy.Parent == cup and updates[guest].carrying.effect == "Spicy",
		"Walking back keeps the same Tool and its revealed effect"
	)
	movePlayer(guest, spot)
	tick(0.1)
	expect(checkCarriedTool(guest) == tool, "Returning to safety does not create another Tool")
	checkReveal(2, "Spicy")
	expect(Runway.setEffectOnCarried(guest, "Stormy"), "A revealed effect can be replaced")
	reject(spicy.Parent, "Replacing a revealed effect removes the old visual")
	local stormy = checkVisual(cup, "Stormy", 0.5)
	expect(
		#effectReveals[guest] == 2 and updates[guest].carrying.effect == "Stormy",
		"Replacement syncs without re-firing"
	)
	expect(Runway.setEffectOnCarried(guest, nil), "Clear a revealed effect with an attached visual")
	reject(stormy.Parent or updates[guest].carrying.effect, "Clearing removes both the visual and the synced effect")
	expect(Runway.setEffectOnCarried(guest, "Stormy"), "Restore the effect on the same carry")
	stormy = checkVisual(cup, "Stormy", 0.5)

	movePlayer(guest, Vector3.new(0, 2, boundary + 4))
	local before = activeBobas:GetChildren()
	remotes.DropBoba.OnServerEvent:Fire(guest)
	reject(stormy.Parent or tool.Parent, "Dropping destroys the revealed effect and Tool")
	for _, candidate in activeBobas:GetChildren() do
		if not table.find(before, candidate) then
			pickup = candidate
			break
		end
	end
	checkHidden(pickup)
	held = grab(pickup)
	checkHiddenCarry(held, 2)
	expect(state.carrying.effect == "Stormy", "Manual drop retains the server-only effect when grabbed again")

	persistence.elapseReturnTime(guest)
	movePlayer(guest, spot)
	remotes.DepositBoba.OnServerEvent:Fire(guest, 1)
	checkReveal(3, "Stormy")
	expect(
		not state.carrying
			and held.Parent == nil
			and persistence.noCarryVisual(guest)
			and updates[guest].pedestals[1].effect == "Stormy"
			and state.discovered[bobaId .. ":Gold"]
			and not state.discovered[bobaId .. ":Gold:Stormy"],
		"Deposit reveals, transfers the effect, and keeps the existing discovery key"
	)
	checkSnapshotIncome(updates[guest], state.rebirthLevel, "Effect deposit")

	local function placedCup(): any
		for _, model in placedBobas:GetChildren() do
			if model:GetAttribute("BobaId") == bobaId and model:FindFirstChild("Effect_Stormy") then
				return model
			end
		end
		error("Expected the customer's Stormy cup")
	end

	local placed = placedCup()
	local placedEffect = checkVisual(placed, "Stormy", 1)
	local customerClone = placedBobas:FindFirstChild(customer.Name)
	expect(cframesMatch(placed:GetPivot(), customerClone.CupAnchor.CFrame), "Placed effect follows the customer's cup")
	playerService.PlayerRemoving:Fire(guest)
	table.remove(players, assert(table.find(players, guest)))
	local saved = persistence.store.records.player_301
	expect(
		saved.version == 1 and saved.pedestals[1].effect == "Stormy" and not saved.carrying,
		"V1 save stores the effect"
	)
	reject(placedEffect.Parent, "Leaving cleans up the placed effect")

	guest = makePlayer(301)
	playerService.PlayerAdded:Fire(guest)
	state = State.getState(guest)
	expect(
		updates[guest].pedestals[1].effect == "Stormy" and not effectReveals[guest],
		"Rejoin restores the placed effect"
	)
	checkSnapshotIncome(updates[guest], state.rebirthLevel, "Restored effect")
	local template = bobas[bobaId]
	template.Parent = nil
	Base.restorePedestals(guest)
	local anchor = base.Pedestals.Pedestal_1.SlotAnchor
	local pedestalEffect = assert(anchor:FindFirstChild("Effect_Stormy"))
	expect(cframesMatch(pedestalEffect:GetPivot(), anchor.CFrame), "Missing cup falls back to the pedestal anchor")
	template.Parent = bobas
	shell:Destroy()
	Base.restorePedestals(guest)
	reject(pedestalEffect.Parent, "Restoring the cup cleans up the fallback effect")
	placedEffect = checkVisual(placedCup(), "Stormy", 1)

	local cash = state.cash
	movePlayer(guest, spot)
	Base.sellBoba(guest, { mode = "slot", slotIndex = 1 })
	expect(state.cash == cash + baseIncome * 5 * 12, "Slot sell pays the Stormy Gold price")
	reject(placedEffect.Parent, "Slot sell destroys the effect")
	pickup = spawnTestPickup(guest, bobaId, "Gold")
	expect(Runway.setEffectOnPickup(pickup, "Spicy"), "Set an effect before a carried sale")
	grab(pickup)
	persistence.elapseReturnTime(guest)
	movePlayer(guest, spot)
	cash = state.cash
	Base.sellBoba(guest, { mode = "carried" })
	checkReveal(1, "Spicy")
	expect(not state.carrying and state.cash == cash + baseIncome * 3.5 * 12, "Carried sale reveals and pays the boost")

	for _, success in { true, false } do
		state.pedestals = {
			persistence.pedestal(
				state,
				{ slot = 1, bobaId = bobaId, mutation = "Gold", effect = "Fizzy", incomePerSec = 0 }
			),
			persistence.pedestal(
				state,
				{ slot = 2, bobaId = bobaId, mutation = "Normal", effect = "Stormy", incomePerSec = 0 }
			),
			persistence.pedestal(
				state,
				{ slot = 3, bobaId = bobaId, mutation = "Normal", effect = "Spicy", incomePerSec = 0 }
			),
		}
		Base.restorePedestals(guest)
		Base.shakeBobas(guest, { slotIndices = { 3, 2, 1 } }, function()
			return if success then 0 else 0.99
		end)
		local result = updates[guest].pedestals[1]
		expect(
			#state.pedestals == 1
				and result.slot == 1
				and result.effect == "Stormy"
				and result.mutation == (if success then "Diamond" else "Gold"),
			"Shaker keeps the strongest effect on either outcome"
		)
		checkVisual(placedCup(), "Stormy", 1)
	end
	table.insert(
		state.pedestals,
		persistence.pedestal(
			state,
			{ slot = 2, bobaId = bobaId, mutation = "Normal", effect = "Fizzy", incomePerSec = 0 }
		)
	)
	Base.restorePedestals(guest)
	cash = state.cash
	Base.sellBoba(guest, { mode = "all" })
	expect(state.cash == cash + baseIncome * (5 + 1.25) * 12, "Sell all sums each boosted price")
	playerService.PlayerRemoving:Fire(guest)
	table.remove(players, assert(table.find(players, guest)))
	customers:Destroy()
	effectAssets:Destroy()
end

function persistence.verifyRotation()
	local tuning = persistence.Events.Tuning
	expect(tuning.spicyChaseSeconds == 15 and tuning.spicyChance == 0.15, "Spicy chase tuning")
	local elapsed = 0
	local roll = 0.3
	local syncs = 0
	local function makeRotation(entries: { any })
		return persistence.Events.new(function()
			return math.floor(elapsed / 300), elapsed % 300, select(2, Runway.rushHourAt(elapsed))
		end, function()
			syncs += 1
		end, function()
			return roll
		end, entries)
	end
	local entries = {
		{ id = "Light", weight = 1 },
		{ id = "Heavy", weight = 3 },
	}
	local rotation = makeRotation(entries)
	local starts, ends = 0, 0
	rotation.registerHooks("Heavy", {
		onStart = function()
			starts += 1
		end,
		onEnd = function()
			ends += 1
		end,
	})
	local function check(at: number, id: string?, remaining: number)
		elapsed = at
		rotation.update()
		local actual, seconds = rotation.getState()
		expect(actual == id and seconds == remaining, "Weather state at cycle time " .. at)
	end
	check(89.99, nil, 0)
	check(90, "Heavy", 60)
	check(149.5, "Heavy", 1)
	check(150, nil, 0)
	for at = 240, 299 do
		check(at, nil, 0)
	end
	check(389.99, nil, 0)
	check(390, "Light", 60)
	check(690, "Heavy", 60)
	expect(starts == 2 and ends == 1 and syncs == 4, "Start and end hooks and sync run once per transition")
	elapsed, roll = 90, 0.24
	local lightRotation = makeRotation(entries)
	lightRotation.update()
	expect(lightRotation.getState() == "Light", "Weighted choice uses the first quarter for weight 1 of 4")
	local one = makeRotation({ entries[1] })
	local empty = makeRotation({})
	for _, at in { 90, 150, 390 } do
		elapsed = at
		one.update()
		empty.update()
		expect(one.getState() == (if at == 150 then nil else "Light"), "A single event can repeat")
		local id, seconds = empty.getState()
		expect(id == nil and seconds == 0, "An empty catalog stays inactive")
	end
end

function persistence.verifyWeather()
	local random = persistence.weatherRandom
	local cycle = math.floor((clock - 100) / 300) + 1
	local function at(phase: number)
		tick(100 + cycle * 300 + phase - clock)
	end
	local function join(index: number): (any, any)
		local guest = makePlayer(index)
		playerService.PlayerAdded:Fire(guest)
		return guest, State.getState(guest)
	end

	local guest, state = join(401)
	local spot = bases[assert(state.baseId)].CollectZone.Position
	local function grab(cup: any): any
		movePlayer(guest, cup:GetPivot().Position + Vector3.new(0, 2, 0))
		assert(State.isReady(guest), "Expected ready weather guest")
		assert(cup.Parent == activeBobas, "Expected live weather pickup")
		assert(State.getLivingRoot(guest), "Expected living weather guest")
		persistence.grabPickup(guest, cup)
		return assert(state.carrying, "Expected weather test Boba")
	end
	local function sell()
		persistence.elapseReturnTime(guest)
		movePlayer(guest, spot)
		Base.sellBoba(guest, { mode = "carried" })
		assert(not state.carrying, "Expected carried sale")
	end
	local function leave(who: any)
		playerService.PlayerRemoving:Fire(who)
		table.remove(players, assert(table.find(players, who)))
	end
	local function checkHiddenCarrying()
		local held = persistence.checkHeldBoba(guest)
		for _, effect in catalog.Effects do
			reject(held:FindFirstChild(effect.vfxName, true), "Weather effect stays out of in-hand visuals")
			reject(string.find(toasts[guest], effect.id, 1, true), "Weather unlock stays out of pickup toasts")
		end
		for key in updates[guest].carrying do
			expect(key == "bobaId" or key == "mutation" or key == "pickupId", "Weather carry state stays private")
		end
	end
	local function checkReveal(effect: string, count: number)
		local history = effectReveals[guest]
		expect(
			history
				and #history == count
				and history[count].payload.effect == effect
				and history[count].carrying.effect == effect,
			"The reveal and its snapshot report the final " .. effect .. " effect once"
		)
	end
	local function nextPickup(previous: { any }): any
		for _, pickup in activeBobas:GetChildren() do
			if not table.find(previous, pickup) then
				return pickup
			end
		end
		error("Expected a new pickup")
	end
	local function setUpSoda(): (any, any)
		at(89.9)
		expect(
			updates[guest].activeEvent == nil and updates[guest].eventRemaining == 0,
			"Clear weather before second 90"
		)
		for _, cup in activeBobas:GetChildren() do
			Runway.setEffectOnPickup(cup, nil)
		end
		local sample = pickupInZone(nil, catalog.Zones[2].id)
		local protected = pickupInZone(nil, catalog.Zones[3].id)
		expect(Runway.awardPickupEffect(protected, "Spicy"), "Earn an effect on a live pickup")
		reject(Runway.awardPickupEffect(protected, "Spicy"), "Equal pickup award keeps existing effect")
		reject(Runway.awardPickupEffect(protected, "Frosty"), "Weaker pickup award keeps existing effect")
		random.value = 0
		local calls = random.calls
		at(90)
		if updates[guest].activeEvent == "SodaShower" then
			expect(
				random.calls - calls == #activeBobas:GetChildren(),
				"Soda start rolls only for effectless live pickups"
			)
		end
		return sample, protected
	end

	local sample, protected = setUpSoda()
	if updates[guest].activeEvent ~= "SodaShower" then
		cycle += 1
		sample, protected = setUpSoda()
	end
	expect(updates[guest].activeEvent == "SodaShower" and updates[guest].eventRemaining == 60, "Soda start sync")
	local firstSnapshot: any
	persistence.observeSync = function(who: any, snapshot: any)
		if who.UserId == 402 and not firstSnapshot then
			firstSnapshot = snapshot
		end
	end
	local late = join(402)
	persistence.observeSync = nil
	expect(
		firstSnapshot.activeEvent == "SodaShower" and firstSnapshot.eventRemaining == 60,
		"Late join first StateSync"
	)
	leave(late)

	expect(grab(protected).effect == "Spicy", "Soda start preserves an existing effect")
	sell()
	expect(grab(sample).effect == "Fizzy", "Soda start secretly awards Fizzy")
	checkHiddenCarrying()
	local before = activeBobas:GetChildren()
	tick(6)
	local fresh = nextPickup(before)
	sell()
	expect(grab(fresh).effect == "Fizzy", "Soda awards fresh fillZones pickups")
	Runway.setEffectOnCarried(guest, nil)
	for _, reason in { "manual", "barista" } do
		before = activeBobas:GetChildren()
		local calls = random.calls
		expect(Runway.dropCarriedBoba(guest, reason), "Drop or return during Soda Shower")
		expect(
			random.calls == calls and grab(nextPickup(before)).effect == nil,
			"Drops and returns skip the fresh roll"
		)
	end
	sell()
	-- A failed fresh roll uses the same threshold as the start roll.
	sample = pickupInZone(nil, catalog.Zones[2].id)
	grab(sample)
	before = activeBobas:GetChildren()
	random.value = 0.25
	tick(6)
	fresh = nextPickup(before)
	sell()
	expect(grab(fresh).effect == nil, "Soda roll at 25 percent fails")
	sell()

	at(149.9)
	expect(updates[guest].activeEvent == "SodaShower" and updates[guest].eventRemaining == 1, "Soda final second")
	at(150)
	expect(
		updates[guest].activeEvent == nil and updates[guest].eventRemaining == 0,
		"Event end sync without income tick"
	)
	random.value = 0.35
	at(240)
	expect(updates[guest].isRushHour and not updates[guest].activeEvent, "Rush Hour and weather are exclusive")
	expect(toasts[guest] == "Rush Hour has started!", "Storm roll at 35 percent fails")
	cycle += 1

	at(89.9)
	sample = spawnTestPickup(guest, boba.id, "Gold")
	grab(sample)
	random.value = 0
	at(90)
	expect(updates[guest].activeEvent == "SnowDay", "Next cycle rotates to Snow Day")
	local calls = random.calls
	local revealCount = #(effectReveals[guest] or {})
	sell()
	expect(random.calls == calls and #effectReveals[guest] == revealCount, "Snow eligibility begins at grab")

	at(145)
	sample = spawnTestPickup(guest, boba.id, "Gold")
	grab(sample)
	before = activeBobas:GetChildren()
	Runway.dropCarriedBoba(guest, "manual")
	local dropped = nextPickup(before)
	at(149.7)
	sample = spawnTestPickup(guest, boba.id, "Gold")
	grab(sample)
	checkHiddenCarrying()
	local cash = state.cash
	at(150)
	do
		local held = persistence.checkHeldBoba(guest)
		sell()
		expect(
			held.Parent == nil and persistence.noCarryVisual(guest),
			"Selling before the poll cleans the in-hand cup"
		)
	end
	revealCount += 1
	checkReveal("Frosty", revealCount)
	expect(
		state.cash == cash + catalog.getSellPrice(boba.id, "Gold", "Frosty"),
		"Late Snow arrival boosts fallback sale"
	)

	grab(dropped)
	calls = random.calls
	sell()
	expect(random.calls == calls and #effectReveals[guest] == revealCount, "Drop clears Snow eligibility")

	cycle += 2
	at(90)
	-- This cycle sees Soda again. Skip to the next Snow event for deposit and competing rolls.
	cycle += 1
	at(90)
	expect(updates[guest].activeEvent == "SnowDay", "Snow returns after Soda")
	sample = spawnTestPickup(guest, boba.id, "Gold")
	grab(sample)
	random.value = 0.35
	calls = random.calls
	persistence.elapseReturnTime(guest)
	movePlayer(guest, spot)
	reject(Runway.revealCarriedEffect(guest), "Snow roll at 35 percent fails")
	random.value = 0
	reject(Runway.revealCarriedEffect(guest), "Snow roll does not retry after failure")
	expect(random.calls == calls + 1, "One Snow roll per carry")
	sell()

	sample = spawnTestPickup(guest, boba.id, "Gold")
	grab(sample)
	reject(Runway.awardCarriedEffect(guest, "Unknown"), "Unknown carried award fails")
	expect(Runway.awardCarriedEffect(guest, "Fizzy"), "Weaker effect available before Snow roll")
	reject(Runway.awardCarriedEffect(guest, "Fizzy"), "Equal carried award keeps existing effect")
	persistence.elapseReturnTime(guest)
	movePlayer(guest, spot)
	Base.deposit(guest)
	revealCount += 1
	checkReveal("Frosty", revealCount)
	expect(state.pedestals[1].effect == "Frosty", "Fallback deposit uses the stronger Snow effect")

	sample = spawnTestPickup(guest, boba.id, "Gold")
	grab(sample)
	Runway.recordChaseTime(guest, 14.9)
	reject(state.carrying.effect, "Less than fifteen seconds of chase earns no effect")
	Runway.recordChaseTime(guest, 0.1)
	expect(state.carrying.effect == "Spicy", "Fifteen total chase seconds earns Spicy")
	checkHiddenCarrying()
	calls = random.calls
	Runway.recordChaseTime(guest, 20)
	expect(random.calls == calls, "Spicy rolls once on a successful carry")
	sell()
	revealCount += 1
	checkReveal("Spicy", revealCount)
	expect(random.calls == calls + 1, "Snow resolves before reveal and keeps the stronger Spicy effect")

	for _, startsInSafeZone in { false, true } do
		sample = spawnTestPickup(guest, boba.id, "Gold")
		expect(Runway.setEffectOnPickup(sample, "Fizzy"), "Set a weaker effect before the Snow Day grab")
		if startsInSafeZone then
			sample:PivotTo(CFrame.new(0, 2, boundary + 1))
			movePlayer(guest, Vector3.new(0, 2, boundary))
			Runway.grab(guest, sample)
		else
			grab(sample)
			persistence.checkHeldBoba(guest)
			persistence.elapseReturnTime(guest)
			movePlayer(guest, spot)
			tick(0.1)
		end
		local tool = checkCarriedTool(guest)
		revealCount += 1
		checkReveal("Frosty", revealCount)
		expect(
			tool.Name == "Frosty [Gold] " .. boba.name
				and guest.Character.Humanoid:GetAttribute("EquippedToolName") == tool.Name,
			"Snow Day settles Frosty before equipping on a safe-zone grab or the first safe-zone poll"
		)
		sell()
	end

	at(150)
	sample = spawnTestPickup(guest, boba.id, "Gold")
	grab(sample)
	Runway.recordChaseTime(guest, 14)
	before = activeBobas:GetChildren()
	Runway.dropCarriedBoba(guest, "manual")
	grab(nextPickup(before))
	calls = random.calls
	Runway.recordChaseTime(guest, 1)
	expect(random.calls == calls, "Drop resets chase time")
	random.value = 0.15
	Runway.recordChaseTime(guest, 14)
	random.value = 0
	Runway.recordChaseTime(guest, 10)
	expect(random.calls == calls + 1 and not state.carrying.effect, "Spicy roll at 15 percent fails once per carry")
	sell()

	-- Clear the runway without advancing the spawn loop, then let Rush Hour fill it.
	local function emptyRunway()
		for _, pickup in activeBobas:GetChildren() do
			grab(pickup)
			Runway.clearCarriedVisual(guest)
			state.carrying = nil
		end
	end
	at(239)
	emptyRunway()
	calls = random.calls
	at(240)
	local stormToast = "A storm zapped a Boba somewhere on the runway!"
	expect(
		toasts[guest] == stormToast and random.calls == calls + 2,
		"Rush starts with a storm roll and one target draw"
	)
	expect(#activeBobas:GetChildren() > 1, "Rush Hour fills the runway before choosing a storm target")
	local zaps = 0
	for _, pickup in activeBobas:GetChildren() do
		reject(pickup:FindFirstChild("Effect_Stormy", true) or pickup:GetAttribute("Effect"), "Storm pickup is hidden")
		if grab(pickup).effect == "Stormy" then
			zaps += 1
			checkHiddenCarrying()
		end
		Runway.clearCarriedVisual(guest)
		state.carrying = nil
	end
	expect(zaps == 1, "Exactly one fresh Rush Hour pickup gets Stormy")
	calls = random.calls
	tick(1)
	expect(random.calls == calls, "Storm rolls once per Rush Hour")

	cycle += 1
	at(239)
	emptyRunway()
	local detachedPads = {}
	for _, zone in runwayMap:GetChildren() do
		local pads = zone:FindFirstChild("SpawnPads")
		if pads then
			detachedPads[zone] = pads
			pads.Parent = nil
		end
	end
	calls = random.calls
	at(240)
	expect(random.calls == calls + 1 and #activeBobas:GetChildren() == 0, "Storm rolls with an empty runway")
	expect(toasts[guest] == "Rush Hour has started!", "Empty storm has no zap toast")
	for zone, pads in detachedPads do
		pads.Parent = zone
	end
	leave(guest)
	tick(6)
end

function persistence.verifyModifiers(previousId: string)
	persistence.enableFullRotation()
	local cycle = math.floor((clock - 100) / 300) + 1
	local function at(phase: number)
		tick(100 + cycle * 300 + phase - clock)
	end
	local function selectEvent(id: string)
		local total, midpoint = 0, nil
		for _, event in persistence.eventCatalog.Events do
			if event.id ~= previousId then
				if event.id == id then
					midpoint = total + event.weight / 2
				end
				total += event.weight
			end
		end
		persistence.weatherRandom.value = assert(midpoint) / total
		previousId = id
	end
	local guest = makePlayer(403)
	playerService.PlayerAdded:Fire(guest)
	local state = State.getState(guest)
	local spot = bases[assert(state.baseId)].CollectZone.Position
	local function startEvent(id: string)
		selectEvent(id)
		at(90)
		expect(updates[guest].activeEvent == id and updates[guest].eventRemaining == 60, id .. " start sync")
	end
	local function endEvent()
		at(150)
		expect(not updates[guest].activeEvent and updates[guest].eventRemaining == 0, "Modifier end sync")
		cycle += 1
	end
	local function stock(count: number)
		state.unlockedSlots = catalog.MaxSlots
		state.pedestals = {}
		for slot = 1, count do
			table.insert(
				state.pedestals,
				persistence.pedestal(state, { slot = slot, bobaId = boba.id, mutation = "Normal", incomePerSec = 0 })
			)
		end
		Base.restorePedestals(guest)
	end
	local function checkIncome(multiplier: number)
		local snapshot = updates[guest]
		local baseRate = boba.baseIncome * persistence.levels.incomeMultiplier(snapshot.pedestals[1].level)
		expect(
			snapshot.cashPerSecond == baseRate * multiplier
				and snapshot.incomePerSec == snapshot.cashPerSecond
				and snapshot.pedestals[1].incomePerSec == baseRate
				and state.incomePerSec == baseRate,
			"Weather boosts only the snapshot income totals"
		)
		local pending = state.pendingCash
		tick(1)
		local earned = state.pendingCash - pending
		expect(math.abs(earned - baseRate * multiplier) < 1e-6, "Income tick uses the current weather rate")
	end
	stock(1)
	startEvent("HeatWave")
	checkIncome(1.5)
	endEvent()
	checkIncome(1)

	local function grab(cup: any)
		movePlayer(guest, cup:GetPivot().Position + Vector3.new(0, 2, 0))
		persistence.grabPickup(guest, cup)
		assert(state.carrying, "Expected modifier test carry")
	end
	local function clearCarry()
		Runway.clearCarriedVisual(guest)
		state.carrying = nil
		State.recalcStats(state)
		State.applyWalkSpeed(guest)
	end
	state.ownedGear.Sneakers = true
	state.equippedShoe = "Sneakers"
	grab(spawnTestPickup(guest, boba.id, "Normal"))
	local carrySpeed = catalog.SpeedLevels[1].walkSpeed * 1.1 * 0.80
	local npcSpeed = barista.Humanoid.WalkSpeed
	local function checkSpeed(multiplier: number)
		expect(
			math.abs(guest.Character.Humanoid.WalkSpeed - carrySpeed * multiplier) < 0.001
				and updates[guest].walkSpeed == carrySpeed * multiplier
				and state.walkSpeed == carrySpeed
				and barista.Humanoid.WalkSpeed == npcSpeed,
			"Wind changes player speed, stacking with shoes and carrying"
		)
	end
	startEvent("WindyDay")
	checkSpeed(1.2)
	endEvent()
	checkSpeed(1)
	clearCarry()

	local function checkSales(multiplier: number)
		local price = catalog.getSellPrice(boba.id, "Normal")
		for _, mode in { "carried", "slot", "all" } do
			if mode == "carried" then
				grab(spawnTestPickup(guest, boba.id, "Normal"))
				persistence.elapseReturnTime(guest)
			else
				stock(if mode == "all" then 2 else 1)
			end
			movePlayer(guest, spot)
			local cash = state.cash
			Base.sellBoba(guest, { mode = mode, slotIndex = 1 })
			local soldFor = price * multiplier * (if mode == "all" then 2 else 1)
			expect(
				state.cash - cash == soldFor and toasts[guest] == "Sold for $" .. soldFor .. "!",
				mode .. " sale price"
			)
		end
		local stored = State.makeStoredBoba(state, {
			uid = State.allocateBobaUid(state),
			bobaId = boba.id,
			mutation = "Normal",
			xp = 9000,
		})
		table.insert(state.storage, stored)
		local cash, pending = state.cash, state.pendingCash
		remotes.SellStoredBoba.OnServerEvent:Fire(guest, { uid = stored.uid })
		expect(
			#state.storage == 0
				and #updates[guest].storage == 0
				and state.cash - cash == price * multiplier
				and state.pendingCash == pending,
			"Stored sale uses event pricing, ignores level and preserves pending cash"
		)
	end
	startEvent("SugarRush")
	checkSales(2)
	endEvent()
	checkSales(1)

	local function shake(indices: { number }, roll: number, expected: string)
		stock(#indices)
		Base.shakeBobas(guest, { slotIndices = indices }, function()
			return roll
		end)
		expect(#state.pedestals == 1 and state.pedestals[1].mutation == expected, "Shaker uses current weather odds")
	end
	startEvent("LuckyRainbow")
	shake({ 1, 2, 3 }, 0.64, "Gold")
	shake({ 1, 2, 3 }, 0.65, "Normal")
	shake({ 1, 2, 3, 4, 5, 6 }, 0.99, "Gold")
	shake({ 1, 2, 3, 4, 5, 6 }, 1, "Normal")
	stock(2)
	Base.shakeBobas(guest, { slotIndices = { 1, 2 } }, function()
		error("Invalid shake count cannot roll even during Lucky Rainbow")
	end)
	expect(#state.pedestals == 2 and catalog.getShakeSuccessChance(2) == 0, "Invalid counts stay at zero odds")
	endEvent()
	shake({ 1, 2, 3 }, 0.64, "Normal")

	-- A roll of 0.8 lands on Gold with Meteor weights and Normal with clear weather weights.
	local function fixedRoll()
		return 0.8
	end
	expect(Runway.pickMutation(false, fixedRoll, "MeteorShower").id == "Gold", "Meteor buffs mutation selection")
	expect(Runway.pickMutation(false, fixedRoll).id == "Normal", "Clear weather mutation selection")
	for _, cup in activeBobas:GetChildren() do
		grab(cup)
		clearCarry()
	end
	persistence.spawnRoll = 0.1
	at(82)
	local normal = pickupInZone(nil, catalog.Zones[1].id)
	local effected = pickupInZone(nil, catalog.Zones[3].id)
	expect(Runway.setEffectOnPickup(effected, "Spicy"), "Set a hidden effect before Meteor")
	local effectedPosition = effected:GetPivot().Position
	local effectAssets = make("Folder", "BobaEffects", assets)
	local spicy = make("Model", "Effect_Spicy", effectAssets)
	spicy.PrimaryPart = part("Root", spicy, 0, 0, 0)
	local dropped = spawnTestPickup(guest, catalog.getBobasByZone(catalog.Zones[2].id)[1].id, "Normal")
	local mutationZone = catalog.Zones[4].id
	grab(pickupInZone(nil, mutationZone))
	clearCarry()
	persistence.spawnRoll = 0.9
	at(88)
	local mutated
	for _, cup in activeBobas:GetChildren() do
		if cup:GetAttribute("ZoneId") == mutationZone and cup:GetAttribute("Mutation") == "Gold" then
			mutated = cup
		end
	end
	assert(mutated, "Expected existing mutated pad pickup")
	local before = activeBobas:GetChildren()
	local originalPosition = normal:GetPivot().Position
	persistence.spawnRoll = 0.8
	selectEvent("MeteorShower")
	local holdPrompt = checkGrabPrompt(effected, 0.75)
	local sleep = activeBaristas[catalog.Zones[3].id]:FindFirstChild("SleepAlert", true)
	local sleepLabel = sleep:FindFirstChildOfClass("TextLabel")
	movePlayer(guest, effectedPosition + Vector3.new(0, 2, 0))
	holdPrompt.PromptButtonHoldBegan:Fire(guest)
	expect(sleepLabel.Text == "?", "Holding an effected pad cup sets the zone cue")
	movePlayer(guest, originalPosition + Vector3.new(0, 2, 0))
	-- Let a grab request reach the window before the scheduled weather poll.
	clock = 100 + cycle * 300 + 90
	Runway.grab(guest, normal)
	reject(state.carrying or normal.Parent, "Grab cannot claim a replaced pickup at Meteor start")
	expect(sleepLabel.Text == "ZZZ", "Meteor replacement clears the old pickup's hold cue")
	expect(updates[guest].activeEvent == "MeteorShower" and updates[guest].eventRemaining == 60, "Meteor start sync")
	tick(0)
	checkIncome(2)
	expect(
		not effected.Parent and dropped.Parent == activeBobas and mutated.Parent == activeBobas,
		"Meteor replaces Normal pad pickups with effects and preserves floor drops and mutations"
	)
	local function atPad(position: Vector3): any
		for _, cup in activeBobas:GetChildren() do
			if cup:GetPivot().Position == position then
				return cup
			end
		end
		error("Expected a pickup on the pad")
	end
	for _, sample in { { position = originalPosition }, { position = effectedPosition, effect = "Spicy" } } do
		local replacement = atPad(sample.position)
		expect(
			not table.find(before, replacement) and replacement:GetAttribute("Mutation") == "Gold",
			"Meteor rerolls Normal at the same pad"
		)
		local visible = replacement:GetDescendants()
		table.insert(visible, replacement)
		for _, instance in visible do
			for name, value in instance:GetAttributes() do
				reject(string.find(string.lower(name), "effect", 1, true), "Reroll has no effect attribute")
				reject(catalog.getEffect(value), "Reroll has no effect ID in attributes")
			end
		end
		reject(replacement:FindFirstChild("Effect_Spicy", true), "Reroll has no effect visuals")
		if sample.effect then
			local replacementPrompt = checkGrabPrompt(replacement, 0.75)
			movePlayer(guest, sample.position + Vector3.new(0, 2, 0))
			replacementPrompt.Triggered:Fire(guest)
			reject(state.carrying, "A mutated replacement needs a fresh hold")
		end
		grab(replacement)
		expect(
			state.carrying.effect == sample.effect and not state.carrying.revealed,
			"Reroll carries effects secretly"
		)
		clearCarry()
	end
	effectAssets:Destroy()
	tick(6)
	expect(atPad(originalPosition):GetAttribute("Mutation") == "Gold", "Meteor also boosts routine fresh spawns")
	grab(atPad(originalPosition))
	clearCarry()
	endEvent()
	checkIncome(1)
	expect(atPad(originalPosition):GetAttribute("Mutation") == "Normal", "Routine spawn weights revert after Meteor")
	persistence.spawnRoll = nil

	local rivalGuest = makePlayer(404)
	playerService.PlayerAdded:Fire(rivalGuest)
	local rivalState = State.getState(rivalGuest)
	rivalState.cash = 250
	movePlayer(rivalGuest, Vector3.new(0, 2, boundary - 3))
	remotes.BuyGear.OnServerEvent:Fire(rivalGuest, { gearId = "TapiocaTrap" })
	local home = CFrame.new(baristaPosition)
	barista:PivotTo(home)
	local function setCarrier(who: any, pickupId: string, offset: Vector3)
		State.getState(who).carrying = { bobaId = boba.id, mutation = "Normal", pickupId = pickupId }
		movePlayer(who, home.Position + offset)
	end
	local function stepAI(seconds: number)
		tick(seconds)
		heartbeat:Fire(seconds)
	end
	stepAI(0.25)
	startEvent("FoggyMorning")
	setCarrier(guest, "fog-test", Vector3.new(0, 0, 71))
	stepAI(0.25)
	expect(alert.Enabled, "Fog starts a chase beyond 70 studs")
	local moveTargetBeforeWake = barista.Humanoid:GetAttribute("MoveTarget")
	stepAI(0.25)
	expect(
		barista.Humanoid:GetAttribute("MoveTarget") == moveTargetBeforeWake,
		"Fog holds movement during the wake beat"
	)
	stepAI(0.25)
	expect(
		barista.Humanoid:GetAttribute("MoveTarget") == guest.Character:GetPivot().Position,
		"Fog pursues a carrier across zone boundaries"
	)

	stepAI(5.75)
	expect(alert.Enabled, "After 5.85 active seconds in fog the wake beat has not used up the chase timer")
	movePlayer(rivalGuest, home.Position + Vector3.new(1, 0, 0))
	local batTool = rivalGuest.Backpack.BobaStrawBat
	batTool.Parent = rivalGuest.Character
	batTool.Activated:Fire()
	local trapTool = rivalGuest.Backpack:FindFirstChild("Tapioca Trap x1")
	trapTool.Parent = rivalGuest.Character
	trapTool.Activated:Fire()
	local fogTrap = barista:FindFirstChild("TrapAlert", true)
	local fogStun = barista:FindFirstChild("StunAlert", true)
	stepAI(0.75)
	expect(fogTrap.Enabled and fogStun.Enabled, "Stun pauses the fog timer through the start of a trap")
	stepAI(0.26)
	expect(
		fogTrap.Enabled and not fogStun.Enabled and barista.Humanoid.WalkSpeed == 0 and barista.PrimaryPart.Anchored,
		"The trap keeps the Bobarista stopped after the bat stun ends"
	)

	barista:PivotTo(home + Vector3.new(6, 0, 0))
	stepAI(0.25)
	expect(
		not fogTrap.Enabled and not alert.Enabled and barista.Humanoid:GetAttribute("MoveTarget") == home.Position,
		"The remaining active chase time resumes after the trap and reaches six seconds in fog"
	)
	movePlayer(guest, home.Position + Vector3.new(0, 0, 16))
	stepAI(0.25)
	reject(alert.Enabled, "Fog won't re-aggro the same carry after giving up")

	endEvent()
	stepAI(0.25)
	reject(alert.Enabled, "The same carry stays suppressed after fog ends")
	setCarrier(guest, "fog-new-carry", Vector3.new(0, 0, 16))
	stepAI(0.25)
	expect(
		barista.Humanoid:GetAttribute("MoveTarget") == guest.Character:GetPivot().Position,
		"A new pickup clears the previous carry's suppression"
	)

	startEvent("HeatWave")
	endEvent()
	at(89)
	setCarrier(guest, "carry-into-fog", Vector3.new(0, 0, 71))
	stepAI(0.75)
	expect(
		alert.Enabled and barista.Humanoid:GetAttribute("MoveTarget") == guest.Character:GetPivot().Position,
		"The Bobarista is already pursuing the carry before fog starts"
	)
	startEvent("FoggyMorning")
	heartbeat:Fire(0.25)
	stepAI(5.75)
	expect(alert.Enabled, "A chase underway before fog starts gets a full fog timer")
	setCarrier(rivalGuest, "fog-rival", Vector3.new(0, 0, 12))
	stepAI(0.25)
	expect(
		barista.Humanoid:GetAttribute("MoveTarget") == rivalGuest.Character:GetPivot().Position,
		"Fog still selects the nearest eligible carry"
	)
	rivalState.carrying = nil
	stepAI(0.25)
	stepAI(5.75)
	expect(alert.Enabled, "Switching targets resets the fog timer")
	movePlayer(guest, spot)
	stepAI(0.25)
	reject(alert.Enabled, "Fog chase stops at the safe zone")
	movePlayer(guest, home.Position + Vector3.new(0, 0, 71))
	stepAI(0.25)
	stepAI(0.75)
	expect(alert.Enabled, "Stopping the chase resets the fog timer for that carry")
	stepAI(4.75)
	endEvent()
	stepAI(6)
	expect(alert.Enabled, "The ongoing chase has no time limit after fog ends")
	startEvent("HeatWave")
	endEvent()
	startEvent("FoggyMorning")
	heartbeat:Fire(0.25)
	stepAI(5.75)
	expect(alert.Enabled, "Another fog event starts a new timer for the ongoing chase")
	stepAI(0.25)
	reject(alert.Enabled, "An ongoing chase gives up six seconds after fog starts")
	endEvent()
	setCarrier(rivalGuest, "clear-rival", Vector3.new(0, 0, 12))
	stepAI(0.25)
	expect(
		barista.Humanoid:GetAttribute("MoveTarget") == rivalGuest.Character:GetPivot().Position,
		"Clear weather restores nearest-target selection"
	)
	for _, who in { guest, rivalGuest } do
		State.getState(who).carrying = nil
		playerService.PlayerRemoving:Fire(who)
		table.remove(players, assert(table.find(players, who)))
	end
end

persistence.verifyGear()
persistence.verifyEffects()
persistence.verifyRotation()
persistence.verifyWeather()
persistence.verifyModifiers("SnowDay")

do
	local cycleStart = 100 + (math.floor((clock - 100) / 300) + 1) * 300
	local function at(phase: number)
		tick(cycleStart + phase - clock)
	end
	local function face(sign: any, faceName: string, titleClass: string, titleText: string): (any, any)
		local gui = make("SurfaceGui", faceName, sign)
		gui.Face = if faceName == "Front" then roblox.Enum.NormalId.Front else roblox.Enum.NormalId.Back
		local title = make(titleClass, "EventTitle", gui)
		title.Text = titleText
		title.TextScaled = false
		local timer = if titleClass == "TextLabel"
			then make("TextButton", "CountdownLabel", gui)
			else make("TextLabel", "Timer", make("Folder", "CountdownLabel", gui))
		return title, timer
	end

	rushSign:Destroy()
	local sign = make("Part", "RushHourSign", map)
	local frontTitle, frontTimer = face(sign, "Front", "TextLabel", "  rush Hour ")
	local backTitle, backTimer = face(sign, "Back", "TextButton", "RUSH HOUR")
	local function checkSign(title: string, timer: string)
		expect(frontTitle.Text == title and backTitle.Text == title, "Event title on both faces at " .. timer)
		expect(frontTimer.Text == timer and backTimer.Text == timer, "Event timer on both faces at " .. timer)
	end

	at(0)
	checkSign("NEXT EVENT IN", "01:30")
	expect(frontTitle.TextScaled and backTitle.TextScaled, "Event titles scale on both faces")
	at(89.9)
	checkSign("NEXT EVENT IN", "00:01")
	persistence.weatherRandom.value = 0.9
	at(90)
	checkSign("LUCKY RAINBOW", "01:00")
	at(149.9)
	checkSign("LUCKY RAINBOW", "00:01")
	at(150)
	checkSign("NEXT EVENT IN", "01:30")
	at(240)
	checkSign("RUSH HOUR", "01:00")
	at(300)
	checkSign("NEXT EVENT IN", "01:30")

	sign:Destroy()
	at(301)
	sign = make("Part", "RushHourSign", runwayMap)
	local title, timer = face(sign, "Front", "TextLabel", "Rush Hour")
	at(302)
	expect(title.Text == "NEXT EVENT IN" and timer.Text == "01:28", "Replacement sign resolves under Map.Runway")
	expect(title.TextScaled, "Replacement sign title scales")
	local movedTitle, otherTimer = face(sign, "Back", "TextButton", "rush hour")
	at(303)
	expect(movedTitle.Text == "NEXT EVENT IN" and otherTimer.Text == "01:27", "An added face joins the event clock")
	title:Destroy()
	movedTitle.Parent = map
	at(304)
	expect(timer.Text == "03:56" and otherTimer.Text == "03:56", "Removing both titles restores both legacy timers")
	at(540)
	expect(movedTitle.Text == "NEXT EVENT IN", "A title moved out of the sign is no longer written")
	expect(timer.Text == "RUSH HOUR! 01:00", "Legacy timer keeps the Rush Hour prefix")
	movedTitle:Destroy()
end

function persistence.pickupAt(frame: CFrame): any
	for _, pickup in activeBobas:GetChildren() do
		if cframesMatch(pickup:GetPivot(), frame) then
			return pickup
		end
	end
	error("Expected a pickup at " .. tostring(frame.Position))
end

function persistence.dropResult(action: () -> ()): any
	local before = activeBobas:GetChildren()
	action()
	for _, pickup in activeBobas:GetChildren() do
		if not table.find(before, pickup) then
			return pickup
		end
	end
	error("Expected a new pickup")
end

function persistence.verifyRunwayCarries(previousEvent: string)
	local guest, batUser = makePlayer(601), makePlayer(602)
	playerService.PlayerAdded:Fire(guest)
	playerService.PlayerAdded:Fire(batUser)
	local state = State.getState(guest)
	local base = bases[assert(state.baseId)]
	local home = base.CollectZone.Position
	local anchor = base.Pedestals.Pedestal_1.SlotAnchor
	local pad = runwayMap[catalog.Zones[4].id].SpawnPads.Pad_1
	local padFrame = pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)
	local random = persistence.weatherRandom
	local cycleStart = 100 + (math.floor((clock - 100) / 300) + 1) * 300
	local function startEvent(id: string)
		local weight, midpoint = 0, nil
		for _, event in persistence.eventCatalog.Events do
			if event.id ~= previousEvent then
				if event.id == id then
					midpoint = weight + event.weight / 2
				end
				weight += event.weight
			end
		end
		random.value = assert(midpoint) / weight
		tick(cycleStart + 90 - clock)
		expect(State.getActiveEvent() == id, "Started " .. id .. " for the runway regression")
		previousEvent = id
		cycleStart += 300
	end
	local function checkPrivate(instance: any)
		local privateFields =
			{ "frostyRolled", "spicyRolled", "tripClock", "grabZ", "grabbedAt", "tripSpeed", "carrySpeed" }
		local instances = instance:GetDescendants()
		table.insert(instances, instance)
		for _, item in instances do
			for _, field in privateFields do
				reject(item:GetAttribute(field) ~= nil, field .. " stays out of instance attributes")
			end
		end
		for _, field in privateFields do
			local snapshot = updates[guest]
			reject(
				snapshot[field] or (snapshot.carrying and snapshot.carrying[field]),
				field .. " stays out of StateSync"
			)
		end
	end
	local carriedFrom: Vector3
	local function grab(cup: any, offsetZ: number?)
		local id = cup:GetAttribute("PickupId")
		checkPrivate(cup)
		carriedFrom = cup:GetPivot().Position + Vector3.new(0, 2, offsetZ or 0)
		movePlayer(guest, carriedFrom)
		persistence.grabPickup(guest, cup)
		expect(state.carrying and state.carrying.pickupId == id, "Grabbed the selected runway cup")
		checkPrivate(persistence.checkHeldBoba(guest))
	end
	local function revealCount(): number
		return #(effectReveals[guest] or {})
	end
	local function checkRejected(calls: number, reveals: number, toastsBefore: number)
		expect(
			not state.carrying
				and not updates[guest].carrying
				and persistence.noCarryVisual(guest)
				and guest.Character.Humanoid:GetAttribute("EquippedToolName") == nil,
			"Too-fast arrival clears and syncs the carry without equipping a Tool"
		)
		expect(
			toasts[guest] == "That was too fast! Your Boba went back."
				and guest:GetAttribute("ToastKind") == "warning"
				and toastCounts[guest] == toastsBefore + 1,
			"Too-fast arrival sends only the return warning"
		)
		expect(random.calls == calls and revealCount() == reveals, "Too-fast arrival never rolls or reveals an effect")
	end
	persistence.spawnRoll = 0.1
	grab(persistence.pickupAt(padFrame))
	Runway.clearCarriedVisual(guest)
	state.carrying = nil
	tick(6)
	startEvent("SnowDay")

	local cup = persistence.pickupAt(padFrame)
	local bobaId = cup:GetAttribute("BobaId")
	expect(cup:GetAttribute("Mutation") == "Normal", "The test cup can be rerolled by Meteor")
	assert(Runway.setEffectOnPickup(cup, "Fizzy"))
	for _, attempt in
		{
			{
				position = home,
				act = function()
					reject(Runway.revealCarriedEffect(guest), "Direct reveal rejects an immediate arrival")
				end,
				collect = true,
			},
			{
				position = home,
				act = function()
					tick(0.1)
				end,
			},
			{
				position = anchor.Position,
				act = function()
					anchor.PlacePrompt.Triggered:Fire(guest)
				end,
			},
			{
				position = home,
				act = function()
					remotes.DepositBoba.OnServerEvent:Fire(guest, 1)
				end,
			},
			{
				position = home,
				act = function()
					remotes.SellBoba.OnServerEvent:Fire(guest, { mode = "carried" })
				end,
			},
			{
				position = home,
				act = function()
					Runway.setEffectOnCarried(guest, "Fizzy")
				end,
			},
		}
	do
		grab(cup)
		expect(state.carrying.effect == "Fizzy", "Returning too fast preserves the carried effect")
		movePlayer(guest, attempt.position)
		if attempt.collect then
			local cash = state.cash
			state.pendingCash = 4
			base.CollectZone.Touched:Fire(guest.Character.PrimaryPart)
			expect(
				state.carrying and state.cash == cash + 4,
				"Collect Zone still pays while a carry awaits verification"
			)
		end
		local cash, placed = state.cash, #placedBobas:GetChildren()
		local calls, reveals, toastsBefore = random.calls, revealCount(), toastCounts[guest]
		attempt.act()
		checkRejected(calls, reveals, toastsBefore)
		expect(
			state.cash == cash
				and #state.pedestals == 0
				and #placedBobas:GetChildren() == placed
				and anchor.PlacePrompt.Enabled,
			"Too-fast actions neither sell the cup nor place it on a pedestal"
		)
		cup = persistence.pickupAt(padFrame)
		expect(
			cup:GetAttribute("BobaId") == bobaId and cup:GetAttribute("Mutation") == "Normal",
			"The too-fast return restores the same cup to its original pad"
		)
	end
	expect(not persistence.kicks[guest] and State.isReady(guest), "Too-fast arrivals leave the player in the game")

	-- The same cup still has both rolls available after a premature drop and the rejected arrivals.
	assert(Runway.setEffectOnPickup(cup, nil))
	grab(cup)
	random.value = 0.99
	local calls = random.calls
	Runway.recordChaseTime(guest, 14)
	cup = persistence.dropResult(function()
		remotes.DropBoba.OnServerEvent:Fire(guest)
	end)
	grab(cup)
	Runway.recordChaseTime(guest, 1)
	expect(random.calls == calls, "Chase credit is reset and dropping early leaves both rolls available")
	Runway.recordChaseTime(guest, 14)
	expect(random.calls == calls + 1, "Spicy can roll after dropping and regrabbing before the threshold")
	persistence.elapseReturnTime(guest)
	movePlayer(guest, home)
	reject(Runway.revealCarriedEffect(guest), "The first Frosty roll can miss on a verified return")
	expect(
		state.carrying and not state.carrying.effect and random.calls == calls + 2,
		"Waiting long enough allows Frosty after early drops and rejected arrivals"
	)
	tick(0.1)
	checkPrivate(checkCarriedTool(guest))

	random.value = 0
	for _, reason in { "manual", "bonk", "death", "barista", "leave", "too-fast" } do
		movePlayer(guest, carriedFrom)
		cup = persistence.dropResult(function()
			if reason == "bonk" then
				movePlayer(batUser, guest.Character:GetPivot().Position + Vector3.new(3, 0, 0))
				local bat = batUser.Backpack.BobaStrawBat
				persistence.reparentTool(bat, batUser.Character)
				bat.Activated:Fire()
				clock += 1.6
			elseif reason == "death" then
				guest.Character.Humanoid.Died:Fire()
			elseif reason == "leave" then
				Runway.removePlayer(guest)
			elseif reason == "too-fast" then
				-- Start a new carry of this same cup on a pad to exercise the rejection path.
				local returned = persistence.dropResult(function()
					Runway.dropCarriedBoba(guest, "barista")
				end)
				grab(returned)
				movePlayer(guest, home)
				Runway.revealCarriedEffect(guest)
			else
				assert(Runway.dropCarriedBoba(guest, reason))
			end
		end)
		expect(not state.carrying, reason .. " ends the carry")
		grab(cup)
		calls = random.calls
		Runway.recordChaseTime(guest, 15)
		persistence.elapseReturnTime(guest)
		movePlayer(guest, home)
		Runway.revealCarriedEffect(guest)
		expect(
			state.carrying and not state.carrying.effect and random.calls == calls,
			reason .. " preserves both missed rolls across regrab"
		)
	end

	movePlayer(guest, carriedFrom)
	assert(Runway.setEffectOnCarried(guest, "Fizzy"))
	cup = persistence.dropResult(function()
		assert(Runway.dropCarriedBoba(guest, "barista"))
	end)
	local meteorFrame = cup:GetPivot()
	persistence.spawnRoll = 0.8
	startEvent("MeteorShower")
	expect(not cup.Parent, "Meteor replaces the Normal pad pickup with both rolls used")
	cup = persistence.pickupAt(meteorFrame)
	expect(cup:GetAttribute("Mutation") == "Gold", "Meteor rerolls the mutation on the pad")
	startEvent("SnowDay")
	grab(cup)
	expect(state.carrying.effect == "Fizzy", "Meteor keeps the cup's effect")
	calls = random.calls
	Runway.recordChaseTime(guest, 15)
	persistence.elapseReturnTime(guest)
	movePlayer(guest, home)
	expect(Runway.revealCarriedEffect(guest) and random.calls == calls, "Meteor preserves both roll flags")
	Base.sellBoba(guest, { mode = "carried" })

	-- A boundary grab uses the player's position even when the cup itself is still on the runway.
	cup = spawnTestPickup(guest, boba.id, "Gold")
	cup:PivotTo(CFrame.new(0, 2, boundary + 10))
	movePlayer(guest, Vector3.new(0, 2, boundary))
	random.value = 0
	calls = random.calls
	persistence.grabPickup(guest, cup)
	expect(
		state.carrying and state.carrying.effect == "Frosty" and random.calls == calls + 1,
		"A safe-zone grab immediately verifies and rolls Frosty"
	)
	checkPrivate(checkCarriedTool(guest))
	Base.sellBoba(guest, { mode = "carried" })

	local inside = Vector3.new(0, 2, boundary)
	local outside = Vector3.new(0, 2, boundary + 5)
	local function manualDrop(useRemote: boolean?): any
		local dropped = persistence.dropResult(function()
			if useRemote then
				remotes.DropBoba.OnServerEvent:Fire(guest)
			else
				assert(Runway.dropCarriedBoba(guest, "manual"))
			end
		end)
		checkPrivate(dropped)
		return dropped
	end
	local function startTrip()
		local sample = spawnTestPickup(guest, bobaId, "Normal")
		assert(Runway.setEffectOnPickup(sample, "Fizzy"))
		grab(sample)
	end

	for _, path in { "outside", "inside", "drop inside", "chain", "bonk", "death" } do
		startTrip()
		local firstDrop = if path == "chain" then outside + Vector3.new(0, 0, 54) else outside
		movePlayer(guest, if path == "drop inside" then inside else firstDrop)
		-- Moving and dropping in the same poll interval must retain the unverified trip.
		clock += 0.05
		if path == "bonk" then
			cup = persistence.dropResult(function()
				movePlayer(batUser, outside + Vector3.new(3, 0, 0))
				local bat = batUser.Character:FindFirstChild("BobaStrawBat") or batUser.Backpack.BobaStrawBat
				persistence.reparentTool(bat, batUser.Character)
				bat.Activated:Fire()
			end)
			clock += 1.6
		elseif path == "death" then
			cup = persistence.dropResult(function()
				guest.Character.Humanoid.Died:Fire()
			end)
		else
			cup = manualDrop(path == "drop inside")
		end
		if path == "chain" then
			for step = 1, 3 do
				grab(cup)
				movePlayer(guest, firstDrop - Vector3.new(0, 0, step * 18))
				cup = manualDrop()
			end
		end
		local fromInside = path == "inside" or path == "drop inside"
		if not fromInside then
			grab(cup)
		end
		movePlayer(guest, inside)
		guest.Character.Humanoid:SetAttribute("EquippedToolName", nil)
		local beforeCalls, beforeReveals, beforeToasts = random.calls, revealCount(), toastCounts[guest]
		local returned = persistence.dropResult(function()
			if fromInside then
				persistence.grabPickup(guest, cup)
			else
				reject(Runway.revealCarriedEffect(guest), path .. " regrab rejects early arrival")
			end
		end)
		checkRejected(beforeCalls, beforeReveals, beforeToasts)
		if path == "inside" then
			-- The returned cup can start a fresh trip from a pad close to home.
			returned:PivotTo(CFrame.new(outside))
			movePlayer(guest, outside)
			persistence.grabPickup(guest, returned)
			movePlayer(guest, inside)
			expect(Runway.revealCarriedEffect(guest), "A too-fast pad return clears the trip clock")
			Base.sellBoba(guest, { mode = "carried" })
		end
	end

	startTrip()
	local originalZ = carriedFrom.Z
	local speed = state.walkSpeed
	local midpoint = (originalZ + boundary) / 2
	clock += (originalZ - midpoint) / speed
	movePlayer(guest, Vector3.new(0, 2, midpoint))
	cup = manualDrop()
	grab(cup)
	clock += (midpoint - boundary) / speed
	movePlayer(guest, inside)
	expect(Runway.revealCarriedEffect(guest), "A normal-speed trip succeeds after dropping and regrabbing")
	movePlayer(guest, Vector3.new(0, 2, originalZ))
	cup = manualDrop()
	grab(cup)
	movePlayer(guest, inside)
	reject(Runway.revealCarriedEffect(guest), "Dropping a verified cup starts a fresh clock on the runway")
	expect(not state.carrying, "The fresh clock rejects an immediate return")

	local secondState = State.getState(batUser)
	for _, fasterSecond in { false, true } do
		state.speedLevel = if fasterSecond then 1 else 3
		secondState.speedLevel = if fasterSecond then 3 else 1
		startTrip()
		local firstSpeed = state.walkSpeed
		originalZ = carriedFrom.Z
		movePlayer(guest, outside)
		cup = manualDrop()
		local secondSpeed = catalog.getSpeedLevel(secondState.speedLevel).walkSpeed
			* catalog.getCarryMultiplier(bobaId, "Normal")
		clock += Runway.minReturnSeconds(originalZ, boundary, math.max(firstSpeed, secondSpeed)) + 0.001
		movePlayer(batUser, inside)
		Runway.grab(batUser, cup)
		expect(
			secondState.carrying and secondState.carrying.revealed and not cup.Parent,
			"A verified safe-zone regrab uses the faster carry speed for either player"
		)
		checkCarriedTool(batUser)
		assert(Runway.dropCarriedBoba(batUser, "barista"))
	end
	state.speedLevel = 1

	startTrip()
	originalZ = carriedFrom.Z
	movePlayer(guest, outside)
	cup = manualDrop()
	movePlayer(batUser, outside)
	Runway.grab(batUser, cup)
	expect(secondState.carrying and not cup.Parent, "The middle carrier picked up the dropped cup")
	local fastSpeed = secondState.walkSpeed
	expect(
		fastSpeed > catalog.getSpeedLevel(1).walkSpeed * catalog.getCarryMultiplier(bobaId, "Normal"),
		"The middle carrier is faster than either other carrier"
	)
	cup = persistence.dropResult(function()
		assert(Runway.dropCarriedBoba(batUser, "manual"))
	end)
	secondState.speedLevel = 1
	grab(cup)
	clock += Runway.minReturnSeconds(originalZ, boundary, fastSpeed) + 0.001
	movePlayer(guest, inside)
	expect(Runway.revealCarriedEffect(guest), "A later drop preserves the speed of the fastest earlier carrier")
	Base.sellBoba(guest, { mode = "carried" })

	for _, reason in { "barista", "leave" } do
		startTrip()
		cup = manualDrop()
		grab(cup)
		persistence.elapseReturnTime(guest)
		cup = persistence.dropResult(function()
			assert(Runway.dropCarriedBoba(guest, reason))
		end)
		grab(cup)
		movePlayer(guest, inside)
		reject(Runway.revealCarriedEffect(guest), reason .. " pad return starts a fresh clock")
		expect(not state.carrying, "The fresh clock rejects an immediate return")
	end

	local windZone = catalog.Zones[2].id
	local windCup = pickupInZone(nil, windZone)
	local windPrompt = checkGrabPrompt(windCup, 0.5)
	local windSleep = activeBaristas[windZone]:FindFirstChild("SleepAlert", true)
	local windLabel = windSleep:FindFirstChildOfClass("TextLabel")
	local windOnlyStart = windCup:GetPivot().Position + Vector3.new(12 + state.walkSpeed * 0.44, 0, 0)
	movePlayer(guest, windOnlyStart)
	windPrompt.PromptButtonHoldBegan:Fire(guest)
	expect(windLabel.Text == "ZZZ", "The wind-only starting distance is rejected in clear weather")
	startEvent("WindyDay")
	movePlayer(guest, windOnlyStart)
	windPrompt.PromptButtonHoldBegan:Fire(guest)
	expect(windLabel.Text == "?", "Windy Day extends the hold-start range with the speed boost")
	windPrompt.PromptButtonHoldEnded:Fire(guest)

	state.speedLevel = 2
	state.ownedGear.Sneakers = true
	state.equippedShoe = "Sneakers"
	local baseCarrySpeed = catalog.getSpeedLevel(2).walkSpeed * 1.1 * 0.63
	expect(Runway.minReturnSeconds(boundary, boundary, baseCarrySpeed) == 0, "The safe-zone line has no minimum")
	expect(Runway.minReturnSeconds(boundary + 30, boundary, 0) == math.huge, "Zero speed cannot verify a deep return")
	local function windCarry(): number
		local sample = spawnTestPickup(guest, bobaId, "Galaxy")
		grab(sample, 8)
		expect(
			state.walkSpeed == baseCarrySpeed
				and math.abs(guest.Character.Humanoid.WalkSpeed - baseCarrySpeed * 1.2) < 0.001,
			"Wind boosts the humanoid once on top of speed level, shoes, and carry slowdown"
		)
		local grabZ = State.getLivingRoot(guest).Position.Z
		local minimum = 0.5 * (grabZ - boundary - 20) / (baseCarrySpeed * 1.2)
		expect(Runway.minReturnSeconds(grabZ, boundary, state.walkSpeed) == minimum, "Return time uses actual grab Z")
		movePlayer(guest, home)
		return minimum
	end
	local minimum = windCarry()
	-- This would pass if either the pad's Z or the wind-boosted humanoid speed were used.
	persistence.runwayClockOffset = minimum - 0.05
	Runway.revealCarriedEffect(guest)
	reject(state.carrying, "Wind carry below the minimum is rejected")
	clock += persistence.runwayClockOffset
	persistence.runwayClockOffset = 0
	minimum = windCarry()
	persistence.runwayClockOffset = minimum + 0.001
	Runway.revealCarriedEffect(guest)
	expect(state.carrying, "Wind carry above the minimum passes using the injected clock")
	-- Lower the speed so the same elapsed time would now fail a second check.
	state.equippedShoe = nil
	State.recalcStats(state)
	movePlayer(guest, Vector3.new(0, 2, boundary + 40))
	tick(0)
	movePlayer(guest, home)
	tick(0)
	checkCarriedTool(guest)
	expect(state.carrying and not state.carrying.effect, "A verified effectless carry can cross home again")
	Base.sellBoba(guest, { mode = "carried" })
	clock += persistence.runwayClockOffset
	persistence.runwayClockOffset = 0
	persistence.spawnRoll = nil
	for _, who in { guest, batUser } do
		playerService.PlayerRemoving:Fire(who)
		table.remove(players, assert(table.find(players, who)))
	end
end

persistence.verifyRunwayCarries("LuckyRainbow")

function persistence.verifyFloorDrops()
	local guest = makePlayer(603)
	playerService.PlayerAdded:Fire(guest)
	local state = State.getState(guest)
	-- Begin with filled pads and no live floor drops.
	tick(61)
	local pads = activeBobas:GetChildren()
	local zoneTwo = catalog.Zones[2].id
	local floorBobaId = catalog.getBobasByZone(zoneTwo)[1].id
	local zoneOnePad = runwayMap[zoneId].SpawnPads.Pad_2
	local zoneOneFrame = zoneOnePad.CFrame * CFrame.new(0, zoneOnePad.Size.Y / 2, 0)
	local function grab(cup: any)
		local id = cup:GetAttribute("PickupId")
		movePlayer(guest, cup:GetPivot().Position + Vector3.new(0, 2, 0))
		persistence.grabPickup(guest, cup, id)
		expect(state.carrying and state.carrying.pickupId == id and not cup.Parent, "Grabbing consumes the pickup")
	end
	local drops = {}
	for index = 1, 10 do
		local id = if index == 1 or index == 5 then floorBobaId else boba.id
		drops[index] = spawnTestPickup(guest, id, "Gold")
	end
	for _, cup in pads do
		expect(cup.Parent == activeBobas, "Ten floor drops leave every pad cup in place")
	end
	expect(#activeBobas:GetChildren() == #pads + 10, "A full pad population can coexist with ten floor drops")
	local consumedPadCup = persistence.pickupAt(zoneOneFrame)
	grab(consumedPadCup)
	Runway.clearCarriedVisual(guest)
	state.carrying = nil
	tick(6)
	expect(
		persistence.pickupAt(zoneOneFrame) ~= consumedPadCup,
		"Pads refill in a zone with more than three floor drops"
	)

	local oldestZone = drops[1]:GetAttribute("ZoneId")
	drops[11] = spawnTestPickup(guest, boba.id, "Gold")
	expect(
		oldestZone == zoneTwo and drops[11]:GetAttribute("ZoneId") == zoneId and not drops[1].Parent,
		"The eleventh floor drop evicts the oldest floor drop in another zone"
	)
	for index = 2, 11 do
		expect(drops[index].Parent == activeBobas, "Only the oldest floor drop was evicted")
	end
	expect(#activeBobas:GetChildren() == #pads + 10, "The floor cap applies server-wide")
	grab(drops[5])
	drops[12] = persistence.dropResult(function()
		assert(Runway.dropCarriedBoba(guest, "manual"))
	end)
	expect(
		drops[2].Parent == activeBobas and drops[12].Parent == activeBobas and #activeBobas:GetChildren() == #pads + 10,
		"Regrabbing frees a floor slot without evicting the oldest remaining drop"
	)

	local zone = runwayMap[zoneTwo]
	local spawnPads = zone.SpawnPads
	local pad = spawnPads.Pad_1
	local frame = pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)
	local fallbackSource = persistence.pickupAt(frame)
	grab(fallbackSource)
	spawnPads.Parent = nil
	local remaining = activeBobas:GetChildren()
	local fallback = persistence.dropResult(function()
		assert(Runway.dropCarriedBoba(guest, "barista"))
	end)
	spawnPads.Parent = zone
	expect(cframesMatch(fallback:GetPivot(), frame) and not drops[2].Parent, "Padless return uses the floor cap")
	for _, cup in remaining do
		if cup ~= drops[2] then
			expect(cup.Parent == activeBobas, "Padless return evicts only the oldest floor drop")
		end
	end
	-- Advance only the injected clock. The next grab must prune before the scheduled poll runs.
	local fallbackId = fallback:GetAttribute("PickupId")
	movePlayer(guest, frame.Position + Vector3.new(0, 2, 0))
	persistence.runwayClockOffset = 60
	Runway.grab(guest, fallbackId)
	reject(state.carrying or fallback.Parent, "Padless return expires at 60 seconds before a grab can claim it")
	for index = 3, 12 do
		reject(drops[index].Parent, "Grab prunes all expired floor drops")
	end

	local staleA = spawnTestPickup(guest, boba.id, "Gold")
	local staleB = spawnTestPickup(guest, floorBobaId, "Gold")
	persistence.runwayClockOffset += 60
	local fresh = spawnTestPickup(guest, boba.id, "Gold")
	reject(staleA.Parent or staleB.Parent, "Floor spawn prunes expired drops even below the cap")
	persistence.runwayClockOffset += 59
	tick(0)
	expect(fresh.Parent == activeBobas, "The scheduled prune keeps a 59-second floor drop")
	persistence.runwayClockOffset += 1
	tick(0)
	reject(fresh.Parent, "The scheduled prune expires a floor drop at 60 seconds")
	for _, cup in pads do
		if cup ~= consumedPadCup and cup ~= fallbackSource then
			expect(cup.Parent == activeBobas, "Floor expiry leaves pad cups in place")
		end
	end
	clock += persistence.runwayClockOffset
	persistence.runwayClockOffset = 0
	playerService.PlayerRemoving:Fire(guest)
	table.remove(players, assert(table.find(players, guest)))
end

persistence.verifyFloorDrops()

do
	local zone = catalog.Zones[2].id
	local wall = make("Folder", "CoinWall", runwayMap[zone])
	part("Barrier", wall, 0, 0, 1000)
	local holder, rival = makePlayer(604), makePlayer(605)
	playerService.PlayerAdded:Fire(holder)
	playerService.PlayerAdded:Fire(rival)
	local state, rivalState = State.getState(holder), State.getState(rival)
	rivalState.unlockedZone = 2
	local cup = pickupInZone(nil, zone)
	local prompt = checkGrabPrompt(cup, 0.5)
	local id = cup:GetAttribute("PickupId")
	local near = cup:GetPivot().Position + Vector3.new(0, 2, 0)
	local far = near + Vector3.new(13, 0, 0)
	local tooFar = near + Vector3.new(30, 0, 0)
	local rig = activeBaristas[zone]
	local sleep = rig:FindFirstChild("SleepAlert", true)
	local label = sleep:FindFirstChildOfClass("TextLabel")
	local otherZone = catalog.Zones[3].id
	local otherSleep = activeBaristas[otherZone]:FindFirstChild("SleepAlert", true)
	local otherLabel = otherSleep:FindFirstChildOfClass("TextLabel")
	local grabRemote = remotes.GrabBoba.OnServerEvent
	movePlayer(holder, near)
	movePlayer(rival, near)

	prompt.PromptButtonHoldBegan:Fire(holder)
	expect(label.Text == "ZZZ", "Coin-wall lock prevents starting a hold")
	state.unlockedZone = 2
	clock += 0.5
	grabRemote:Fire(holder, id)
	reject(state.carrying, "Unlocking a zone cannot validate a previously blocked hold or bypass the prompt")
	grabRemote:Fire(rival, cup)
	reject(rivalState.carrying, "Remote instance payload also requires a hold")

	movePlayer(holder, tooFar)
	prompt.PromptButtonHoldBegan:Fire(holder)
	expect(label.Text == "ZZZ", "A distant player cannot start a hold")
	movePlayer(holder, near)
	clock += 0.5
	prompt.Triggered:Fire(holder)
	reject(state.carrying, "Moving into range cannot validate a rejected hold start")
	state.carrying = { bobaId = boba.id, mutation = "Normal", pickupId = "hold-test" }
	prompt.PromptButtonHoldBegan:Fire(holder)
	expect(label.Text == "ZZZ", "A player already carrying cannot start a hold")
	assert(Runway.dropCarriedBoba(holder, "bonk", nil, 1.5))
	prompt.PromptButtonHoldBegan:Fire(holder)
	expect(label.Text == "?", "A hold can start during pickup lockout")
	clock += 0.5
	prompt.Triggered:Fire(holder)
	reject(state.carrying, "Pickup lockout still blocks a mature hold at completion")
	expect(label.Text == "ZZZ", "A locked-out finish consumes the hold")
	clock += 1

	local loading = makePlayer(607)
	local loadingState = State.addPlayer(loading, true)
	loadingState.unlockedZone = 2
	movePlayer(loading, near)
	prompt.PromptButtonHoldBegan:Fire(loading)
	expect(label.Text == "ZZZ", "A player whose save is loading cannot start a hold")
	State.finishLoading(loading)
	clock += 0.5
	prompt.Triggered:Fire(loading)
	reject(loadingState.carrying, "Loading a save cannot validate a previously blocked hold")
	State.removePlayer(loading)
	table.remove(players, assert(table.find(players, loading)))

	prompt.PromptButtonHoldBegan:Fire(holder)
	expect(sleep.Enabled and label.Text == "?" and otherLabel.Text == "ZZZ", "Only the sleeping zone shows the cue")
	clock += 0.24
	prompt.Triggered:Fire(holder)
	reject(state.carrying, "A trigger before the latency allowance is rejected")
	expect(label.Text == "ZZZ", "An early attempt consumes its hold and clears the cue")
	clock += 0.5
	prompt.Triggered:Fire(holder)
	reject(state.carrying, "A consumed hold cannot be used a second time")

	prompt.PromptButtonHoldBegan:Fire(holder)
	clock += 0.24
	prompt.PromptButtonHoldEnded:Fire(holder)
	expect(label.Text == "ZZZ", "Early release clears the cue immediately")
	clock += 0.5
	prompt.Triggered:Fire(holder)
	reject(state.carrying, "An early release never matures into a valid hold")

	movePlayer(holder, far)
	prompt.PromptButtonHoldBegan:Fire(holder)
	expect(label.Text == "?", "A hold can start slightly beyond the grab distance")
	clock += 0.5
	grabRemote:Fire(holder, id)
	reject(state.carrying, "A mature hold still requires the player to be in range")
	movePlayer(holder, near)
	prompt.Triggered:Fire(holder)
	reject(state.carrying, "An out-of-range attempt consumes its hold")

	prompt.PromptButtonHoldBegan:Fire(holder)
	clock += 0.5
	prompt.PromptButtonHoldEnded:Fire(holder)
	expect(label.Text == "ZZZ", "A completed release clears the cue during trigger grace")
	clock += 0.51
	prompt.Triggered:Fire(holder)
	reject(state.carrying, "A completed release expires after its trigger grace")

	prompt.PromptButtonHoldBegan:Fire(holder)
	clock += 0.5
	holder.Character.Humanoid.Health = 0
	holder.Character.Humanoid.Died:Fire()
	expect(label.Text == "ZZZ", "Death clears a hold and its cue")
	holder.Character.Humanoid.Health = 100
	prompt.Triggered:Fire(holder)
	reject(state.carrying, "A hold cannot survive death")

	prompt.PromptButtonHoldBegan:Fire(holder)
	local newCharacter = holder.Character:Clone()
	holder.Character = newCharacter
	holder.CharacterAdded:Fire(newCharacter)
	movePlayer(holder, near)
	expect(label.Text == "ZZZ", "Respawn clears the old character's hold")
	clock += 0.5
	prompt.Triggered:Fire(holder)
	reject(state.carrying, "A hold cannot carry over to a new character")

	prompt.PromptButtonHoldBegan:Fire(holder)
	playerService.PlayerRemoving:Fire(holder)
	table.remove(players, assert(table.find(players, holder)))
	expect(label.Text == "ZZZ", "Leaving clears the player's hold and cue")

	prompt.PromptButtonHoldBegan:Fire(rival)
	expect(label.Text == "?", "Another player can start a hold after the original holder leaves")
	tick(3.51)
	expect(label.Text == "ZZZ", "The runway poll clears a stale hold and its cue")
	prompt.Triggered:Fire(rival)
	reject(rivalState.carrying, "A stale active hold cannot claim the pickup")

	local contender = makePlayer(606)
	playerService.PlayerAdded:Fire(contender)
	local contenderState = State.getState(contender)
	contenderState.unlockedZone = 2
	local otherCup = pickupInZone(nil, otherZone)
	local otherPrompt = checkGrabPrompt(otherCup, 0.75)
	local otherNear = otherCup:GetPivot().Position + Vector3.new(0, 2, 0)
	movePlayer(contender, otherNear)
	otherPrompt.PromptButtonHoldBegan:Fire(contender)
	expect(otherLabel.Text == "?", "First hold sets its zone cue")
	clock += 0.75
	movePlayer(rival, far)
	prompt.PromptButtonHoldBegan:Fire(rival)
	movePlayer(contender, near)
	prompt.PromptButtonHoldBegan:Fire(contender)
	expect(otherLabel.Text == "ZZZ" and label.Text == "?", "Switching holds updates both zone cues")
	movePlayer(contender, otherNear)
	otherPrompt.Triggered:Fire(contender)
	reject(contenderState.carrying, "Switching holds invalidates the first mature hold")
	movePlayer(contender, near)
	clock += 0.26
	prompt.PromptButtonHoldEnded:Fire(contender)
	movePlayer(contender, otherNear)
	otherPrompt.PromptButtonHoldBegan:Fire(contender)
	movePlayer(contender, near)
	expect(label.Text == "?" and otherLabel.Text == "?", "Switching a released hold preserves the other player's cue")
	prompt.Triggered:Fire(contender)
	reject(contenderState.carrying, "Switching holds invalidates the first hold during release grace")
	prompt.PromptButtonHoldBegan:Fire(contender)
	movePlayer(rival, near)
	prompt.PromptButtonHoldBegan:Fire(rival)
	prompt.PromptButtonHoldEnded:Fire(rival)
	expect(label.Text == "?", "One player's release leaves the other player's cue active")
	clock += 0.1
	local triggered = prompt.Triggered
	triggered:Fire(rival)
	triggered:Fire(contender)
	expect(
		rivalState.carrying and not contenderState.carrying,
		"A hold started outside grab range can finish in range after a duplicate start and release"
	)
	expect(not cup.Parent and label.Text == "ZZZ", "Removing the claimed cup clears the losing hold and cue")

	local dropped = persistence.dropResult(function()
		assert(Runway.dropCarriedBoba(rival, "bonk", nil, 1.5))
	end)
	checkGrabPrompt(dropped, 0)
	movePlayer(contender, dropped:GetPivot().Position + Vector3.new(0, 2, 0))
	grabRemote:Fire(contender, dropped:GetAttribute("PickupId"))
	expect(contenderState.carrying and not dropped.Parent, "An Epic floor drop can be grabbed remotely without a hold")

	local nextCup = pickupInZone(nil, zone)
	local nextPrompt = checkGrabPrompt(nextCup, 0.5)
	movePlayer(rival, nextCup:GetPivot().Position + Vector3.new(0, 2, 0))
	clock += 1.25
	nextPrompt.PromptButtonHoldBegan:Fire(rival)
	expect(label.Text == "?", "A hold can start just before pickup lockout expires")
	clock += 0.5
	grabRemote:Fire(rival, nextCup)
	expect(rivalState.carrying and not nextCup.Parent, "A hold started during lockout can finish after it expires")

	wall:Destroy()
	for _, who in { rival, contender } do
		playerService.PlayerRemoving:Fire(who)
		table.remove(players, assert(table.find(players, who)))
	end
end

function persistence.verifyIndexSetDeposits()
	local state = State.createState()
	state.unlockedSlots = catalog.MaxSlots
	state.cash = 17
	state.pendingCash = 3
	local function deposit(bobaId: string, mutation: string, slot: number)
		state.carrying = { bobaId = bobaId, mutation = mutation, pickupId = "index-set-test" }
		Base.depositState(state, slot)
	end

	for index, zone in catalog.Zones do
		local pair = catalog.getBobasByZone(zone.id)
		deposit(pair[1].id, "Gold", index * 2 - 1)
		expect(
			state.pedestals[1].incomePerSec == 5 * 1.5 * (1 + (index - 1) / 10),
			"A single cup from the next zone earns no set bonus"
		)
		deposit(pair[2].id, "Rainbow", index * 2)
		expect(state.pedestals[1].incomePerSec == 5 * 1.5 * (1 + index / 10), "Each completed pair adds 10%")
	end
	table.remove(state.pedestals)
	deposit("classic_milk_tea", "Galaxy", 10)
	expect(state.pedestals[1].incomePerSec == 5 * 1.5 * 1.5, "All five sets cap at 50% despite extra mutations")
	expect(state.cash == 17 and state.pendingCash == 3, "Index discoveries and set milestones grant no immediate cash")
end

persistence.verifyIndexSetDeposits()

function persistence.verifyBobaStorage()
	local key = "player_607"
	local id = "classic_milk_tea"
	local levels = persistence.levels
	local data = persistence.module
	local legacy = data.sanitize({ version = 1, pedestals = { { slot = 4, bobaId = id, mutation = "Normal" } } })
	expect(legacy.version == 1 and #legacy.storage == 0 and legacy.pedestals[1].xp == 0, "Legacy inventory defaults")
	expect(legacy.pedestals[1].uid == 1 and legacy.nextBobaUid == 2, "Legacy pedestal gets a fresh uid")
	local function record(uid: number?, xp: number?, slot: number?): any
		return { uid = uid, xp = xp, slot = slot, bobaId = id, mutation = "Normal" }
	end
	local repaired = data.sanitize({
		nextBobaUid = 5,
		pedestals = { record(11, 29, 4), record(nil, nil, 1), record(11, 30, 5) },
		storage = { record(20, 95), record(11, math.huge), record(1.5, levels.MaxTotalXp + 1) },
	})
	expect(
		repaired.pedestals[1].uid == 21
			and repaired.pedestals[2].uid == 11
			and repaired.pedestals[3].uid == 22
			and repaired.storage[1].uid == 20
			and repaired.storage[2].uid == 23
			and repaired.storage[3].uid == 24
			and repaired.nextBobaUid == 25
			and repaired.storage[2].xp == 0
			and repaired.storage[3].xp == levels.MaxTotalXp,
		"Load repairs missing, duplicate and invalid uids across both locations above all valid uids"
	)
	local capped = table.create(31, record(nil, 0))
	expect(#data.sanitize({ storage = capped }).storage == 30, "Load enforces storage cap")

	persistence.store.records[key] = {
		version = 1,
		unlockedZone = 5,
		nextBobaUid = 5,
		pedestals = { record(10, 29, 8) },
		storage = { record(11, 95) },
		discovered = {
			["honey_pearl_tea:Diamond"] = true,
			["matcha_latte:Gold"] = true,
			["matcha_cream_boba:Rainbow"] = true,
			["ube_cloud_boba:Normal"] = true,
			["classic_milk_tea:Invalid"] = true,
			["classic_milk_tea:Normal:Spicy"] = true,
			["taro_pearl:Normal"] = false,
			["unknown:Normal"] = true,
		},
	}
	local savedRequestOffset = persistence.coinWallElapsed
	local function fire(who: any, name: string, ...: any)
		persistence.coinWallElapsed = (persistence.coinWallElapsed or 0) + 0.16
		remotes[name].OnServerEvent:Fire(who, ...)
	end
	local function leave(who: any)
		playerService.PlayerRemoving:Fire(who)
		table.remove(players, assert(table.find(players, who)))
	end
	tick(0)
	local guest = makePlayer(607)
	playerService.PlayerAdded:Fire(guest)
	local state = State.getState(guest)
	local base = bases[state.baseId]
	local home = base.CollectZone.Position
	movePlayer(guest, home)
	local pending, oldRate = state.pendingCash, updates[guest].cashPerSecond
	local oldModels = placedBobas:GetChildren()
	tick(1)
	local snapshot = updates[guest]
	local pedestal, stored = snapshot.pedestals[1], snapshot.storage[1]
	expect(
		#snapshot.completedIndexSets == 1
			and snapshot.completedIndexSets[1] == catalog.Zones[2].id
			and snapshot.indexIncomeBonus == 0.1
			and snapshot.discovered["classic_milk_tea:Invalid"] == nil
			and snapshot.discovered["classic_milk_tea:Normal:Spicy"] == nil
			and snapshot.discovered["taro_pearl:Normal"] == nil
			and snapshot.discovered["unknown:Normal"] == nil,
		"Legacy saves derive sets only from valid, true discovery keys"
	)
	expect(
		state.pedestals[1].xp == 30
			and state.storage[1].xp == 95
			and state.nextBobaUid == 12
			and state.pendingCash == pending + oldRate
			and snapshot.storageCap == 30,
		"Ready tick pays the old rate and gives XP only to the pedestal"
	)
	expect(
		pedestal.uid == 10
			and pedestal.slot == 8
			and pedestal.level == 2
			and pedestal.xp == 0
			and pedestal.xpToNext == 60
			and pedestal.incomePerSec == 5 * 1.04 * 1.1
			and pedestal.sellPrice == 60
			and stored.uid == 11
			and stored.bobaId == id
			and stored.mutation == "Normal"
			and stored.effect == nil
			and stored.level == 3
			and stored.xp == 5
			and stored.xpToNext == 85
			and stored.incomePerSec == 5 * 1.08 * 1.1
			and stored.sellPrice == 60
			and snapshot.incomePerSec
				== pedestal.incomePerSec * persistence.eventCatalog.getIncomeMultiplier(snapshot.activeEvent),
		"Snapshot exposes progress, level-scaled rates and base sale pricing for both locations"
	)
	for _, model in oldModels do
		expect(model.Parent == placedBobas, "Level-up keeps existing visuals")
	end

	local actions = {
		StoreBoba = { uid = 10 },
		EquipBoba = { uid = 11, slotIndex = 4 },
		SwapBoba = { uid = 11, slotIndex = 8 },
		EquipBest = {},
		SellStoredBoba = { uid = 11 },
	}
	local loading = makePlayer(608)
	local loadingState = State.addPlayer(loading, true)
	loadingState.unlockedSlots = catalog.MaxSlots
	Base.assignPlayer(loading, loadingState)
	loadingState.pedestals[1] = State.makePedestal(record(10, 29), 8)
	loadingState.storage[1] = State.makeStoredBoba(loadingState, record(11, 95))
	State.recalcStats(loadingState)
	movePlayer(loading, home)
	local loadingSnapshot, loadingToasts = updates[loading], toastCounts[loading]
	for name, payload in actions do
		fire(loading, name, payload)
		reject(
			updates[loading] ~= loadingSnapshot or toastCounts[loading] ~= loadingToasts,
			name .. " is gated while loading"
		)
	end
	tick(1)
	expect(
		loadingState.pedestals[1].uid == 10
			and loadingState.pedestals[1].xp == 29
			and loadingState.storage[1].uid == 11
			and loadingState.cash == 0
			and loadingState.pendingCash == 0,
		"A loading player gains neither income nor XP"
	)
	leave(loading)

	local function refuse(name: string, payload: any, expectedToast: string)
		local previous = updates[guest]
		fire(guest, name, payload)
		reject(updates[guest] ~= previous or toasts[guest] ~= expectedToast, name .. " rejects " .. expectedToast)
	end
	movePlayer(guest, Vector3.new(home.X, home.Y, boundary + 1))
	for name, payload in actions do
		refuse(name, payload, "Head back to the plaza first.")
	end
	movePlayer(guest, home)
	local baseId = state.baseId
	state.baseId = nil
	refuse("EquipBest", {}, "You need a cafe base first.")
	state.baseId = baseId
	guest.Character.Humanoid.Health = 0
	refuse("EquipBest", {}, "Wait until you respawn to manage your Bobas.")
	guest.Character.Humanoid.Health = 100
	for name in actions do
		refuse(name, false, "That request didn't work. Try again!")
		if name ~= "EquipBest" then
			for _, uid in { 0, -1, 1.25, 0 / 0, math.huge, "10", false, {} } do
				refuse(name, { uid = uid }, "Choose a valid Boba ID.")
			end
			refuse(
				name,
				{ uid = 900, slotIndex = if name == "SwapBoba" then 8 else nil },
				if name == "StoreBoba" then "That Boba isn't on a pedestal." else "That Boba isn't in storage."
			)
		end
	end
	for _, name in { "EquipBoba", "SwapBoba" } do
		for _, slotIndex in { 0, 21, 1.25, 0 / 0, math.huge, "8", false, {} } do
			refuse(name, { uid = 11, slotIndex = slotIndex }, "Choose a pedestal from 1 to 20.")
		end
		refuse(name, { uid = 11, slotIndex = 11 }, "That seat is locked.")
	end
	refuse("StoreBoba", {}, "Grab a Boba to store first.")
	refuse("EquipBest", { uid = 11 }, "That request didn't work. Try again!")
	refuse("EquipBoba", { uid = 11, slotIndex = 8 }, "That pedestal is occupied.")
	refuse("SwapBoba", { uid = 11 }, "Choose a pedestal from 1 to 20.")
	refuse("SwapBoba", { uid = 11, slotIndex = 1 }, "That pedestal is empty.")
	local function prompt(slot: number): any
		return base.Pedestals["Pedestal_" .. slot].SlotAnchor:FindFirstChild("PlacePrompt", true)
	end

	pending = state.pendingCash
	fire(guest, "StoreBoba", { uid = 10 })
	expect(#state.pedestals == 0 and #state.storage == 2 and prompt(8).Enabled, "Store frees the pedestal and prompt")
	fire(guest, "EquipBoba", { uid = 10, slotIndex = 4 })
	expect(state.pedestals[1].slot == 4 and not prompt(4).Enabled, "Equip uses the selected pedestal")
	fire(guest, "SwapBoba", { uid = 11, slotIndex = 4 })
	expect(state.pedestals[1].uid == 11 and state.storage[1].uid == 10, "Swap exchanges the two uids")
	fire(guest, "EquipBoba", { uid = 10 })
	expect(state.pedestals[2].slot == 1 and #state.storage == 0, "Equip defaults to the first free slot")
	fire(guest, "StoreBoba", { uid = 10 })
	expect(state.pendingCash == pending, "Moving Bobas leaves the previously earned cafe bank intact")

	leave(guest)
	local saved = persistence.store.records[key]
	expect(
		saved.version == 1
			and saved.nextBobaUid == 12
			and saved.pedestals[1].uid == 11
			and saved.pedestals[1].xp == 95
			and saved.storage[1].uid == 10
			and saved.storage[1].xp == 31
			and saved.storage[1].incomePerSec == nil
			and saved.completedIndexSets == nil
			and saved.indexIncomeBonus == nil,
		"Save contains total XP and uids with no derived income"
	)
	tick(120)
	guest = makePlayer(607)
	playerService.PlayerAdded:Fire(guest)
	state = State.getState(guest)
	base = bases[state.baseId]
	home = base.CollectZone.Position
	movePlayer(guest, home)
	expect(
		state.pedestals[1].uid == 11
			and state.pedestals[1].xp == 95
			and state.storage[1].uid == 10
			and state.storage[1].xp == 31
			and state.nextBobaUid == 12
			and state.pendingCash == pending,
		"Round trip restores inventory and bank without offline XP"
	)

	local function startCarry(bobaId: string)
		local cup = spawnTestPickup(guest, bobaId, "Normal")
		assert(Runway.setEffectOnPickup(cup, "Spicy"))
		movePlayer(guest, cup:GetPivot().Position + Vector3.new(0, 2, 0))
		persistence.grabPickup(guest, cup)
		assert(state.carrying and not state.carrying.revealed, "Expected an unrevealed carry")
	end
	startCarry("matcha_latte")
	refuse("StoreBoba", {}, "Head back to the plaza first.")
	movePlayer(guest, home)
	fire(guest, "StoreBoba", {})
	expect(
		not state.carrying
			and #state.storage == 1
			and state.nextBobaUid == 12
			and toasts[guest] == "That was too fast! Your Boba went back.",
		"Store obeys the too-fast return rule before allocating a uid"
	)
	startCarry(id)
	persistence.elapseReturnTime(guest)
	movePlayer(guest, home)
	expect(Runway.revealCarriedEffect(guest) and state.carrying.revealed, "The returned Boba can be revealed")
	expect(not state.discovered[id .. ":Normal"] and updates[guest].indexIncomeBonus == 0.1, "Reveal grants no set")
	local cashBeforeSale = state.cash
	fire(guest, "SellBoba", { mode = "carried" })
	expect(
		not state.carrying
			and not state.discovered[id .. ":Normal"]
			and updates[guest].indexIncomeBonus == 0.1
			and state.cash == cashBeforeSale + catalog.getSellPrice(id, "Normal", "Spicy"),
		"Carried sale keeps the catalog price and grants no discovery"
	)
	startCarry(id)
	tick(1)
	persistence.elapseReturnTime(guest)
	movePlayer(guest, home)
	local cashBeforeStore, pendingBeforeStore = state.cash, state.pendingCash
	expect(
		not state.discovered[id .. ":Normal"] and updates[guest].indexIncomeBonus == 0.1,
		"Carry alone grants no set"
	)
	fire(guest, "StoreBoba", {})
	expect(
		not state.carrying
			and persistence.noCarryVisual(guest)
			and state.storage[2].uid == 12
			and state.storage[2].xp == 0
			and state.storage[2].effect == "Spicy"
			and state.discovered[id .. ":Normal"]
			and guest.Character.Humanoid.WalkSpeed == updates[guest].walkSpeed,
		"Safe carried store reveals, discovers, allocates zero XP, and restores tools and speed"
	)
	expect(
		updates[guest].indexIncomeBonus == 0.2
			and updates[guest].completedIndexSets[1] == catalog.Zones[1].id
			and #updates[guest].completedIndexSets == 2
			and state.pedestals[1].incomePerSec == 5 * 1.08 * 1.2
			and state.storage[1].incomePerSec == 5 * 1.04 * 1.2
			and state.storage[2].incomePerSec == 5 * 3 * 1.2
			and state.cash == cashBeforeStore
			and state.pendingCash == pendingBeforeStore,
		"Store-carried completes a set and refreshes both inventories without a cash payout"
	)

	while #state.storage < 30 do
		table.insert(state.storage, State.makeStoredBoba(state, record(State.allocateBobaUid(state), 0)))
	end
	refuse("StoreBoba", { uid = 11 }, "Your Boba storage is full.")
	state.carrying = { bobaId = id, mutation = "Normal", pickupId = "cap" }
	refuse("StoreBoba", {}, "Your Boba storage is full.")
	expect(state.carrying.pickupId == "cap", "Full storage preserves the held Boba")
	state.carrying = nil

	local total = #state.pedestals + #state.storage
	fire(guest, "EquipBest", {})
	expect(
		#state.pedestals == 10
			and #state.storage == total - 10
			and state.pedestals[1].uid == 12
			and state.pedestals[2].uid == 11
			and state.pedestals[3].uid == 10,
		"Equip Best honors effects and levels before ranking tied Bobas"
	)
	for slot = 5, 10 do
		expect(state.pedestals[slot - 1].uid < state.pedestals[slot].uid, "Equip Best ranks equal income by uid")
	end
	local seen = {}
	for _, list in { state.pedestals, state.storage } do
		for _, cup in list do
			reject(seen[cup.uid], "Equip Best cannot duplicate a uid")
			seen[cup.uid] = true
		end
	end
	refuse("EquipBoba", { uid = state.storage[1].uid }, "Your pedestals are full.")
	while #state.storage < 30 do
		table.insert(state.storage, State.makeStoredBoba(state, record(State.allocateBobaUid(state), 0)))
	end
	local boundaryUid = state.pedestals[10].uid
	local incoming = state.storage[1].uid
	fire(guest, "SwapBoba", { uid = incoming, slotIndex = 10 })
	expect(
		state.pedestals[10].uid == incoming and state.storage[1].uid == boundaryUid and #state.storage == 30,
		"Swap works with full storage"
	)
	fire(guest, "EquipBest", {})
	expect(state.pedestals[10].uid == boundaryUid and #state.storage == 30, "Equip Best works across a full-cap tie")
	fire(guest, "SellBoba", { mode = "all" })
	expect(#state.pedestals == 0 and #state.storage == 30, "Sell All only clears pedestals")

	for slot, xp in { 31, 100, 105 } do
		local input = record(State.allocateBobaUid(state), xp)
		input.bobaId = "taro_pearl"
		table.insert(state.pedestals, State.makePedestal(input, slot))
	end
	Base.restorePedestals(guest)
	local nextUid = state.nextBobaUid
	Base.setShakeRng(function()
		return 0
	end)
	fire(guest, "ShakeBobas", { slotIndices = { 1, 2, 3 } })
	Base.setShakeRng(nil)
	expect(
		#state.pedestals == 1
			and state.pedestals[1].uid == nextUid
			and state.pedestals[1].xp == 105
			and updates[guest].pedestals[1].level == 3
			and updates[guest].pedestals[1].xp == 15,
		"Shaker gives its output a fresh uid and the highest input total XP"
	)
	expect(
		state.discovered["taro_pearl:Gold"]
			and updates[guest].indexIncomeBonus == 0.3
			and state.pedestals[1].incomePerSec == 65 * 1.5 * 1.08 * 1.3
			and state.storage[1].incomePerSec
				== catalog.computeIncome(
					state.storage[1].bobaId,
					state.storage[1].mutation,
					0,
					state.storage[1].effect,
					levels.incomeMultiplier(levels.levelFromTotalXp(state.storage[1].xp)),
					0.3
				),
		"Shaker output discovery refreshes both inventories with the new set bonus"
	)
	state.pedestals[1].xp = levels.MaxTotalXp - 1
	State.recalcStats(state)
	Base.accrueIncome(state, 4)
	local maxed = State.getSnapshot(guest).pedestals[1]
	expect(
		state.pedestals[1].xp == levels.MaxTotalXp and maxed.level == 25 and maxed.xp == 0 and maxed.xpToNext == 0,
		"Pedestal XP and progress cap at level 25"
	)
	state.cash = catalog.getRebirthTier(1).requiredCash
	nextUid = state.nextBobaUid
	fire(guest, "Rebirth")
	expect(
		updates[guest].indexIncomeBonus == 0.3 and state.incomePerSec > 0,
		"Rebirth keeps sets and earns income from retained Bobas"
	)
	expect(
		#state.storage == 0 and #state.pedestals == 3 and state.pendingCash == 0 and state.nextBobaUid == nextUid,
		"Rebirth keeps three Bobas on pedestals, clears storage and keeps the uid counter"
	)
	startCarry(id)
	persistence.elapseReturnTime(guest)
	movePlayer(guest, home)
	fire(guest, "StoreBoba", {})
	expect(state.storage[1].uid == nextUid and state.nextBobaUid == nextUid + 1, "Rebirth does not reissue a uid")
	leave(guest)
	guest = makePlayer(607)
	playerService.PlayerAdded:Fire(guest)
	expect(
		updates[guest].indexIncomeBonus == 0.3
			and #updates[guest].completedIndexSets == 3
			and updates[guest].storage[1].incomePerSec == 5 * 3 * 1.5 * 1.3,
		"Newly completed sets and boosted storage survive rejoin after rebirth"
	)
	leave(guest)
	persistence.coinWallElapsed = savedRequestOffset
end

persistence.verifyBobaStorage()

function persistence.verifySeatMigration()
	local data = persistence.module
	local fresh = data.serialize(State.createState())
	expect(fresh.version == 1 and fresh.unlockedSlots == 4, "Fresh saves record four seats in schema v1")
	expect(data.sanitize(fresh).unlockedSlots == 4, "Fresh state round-trips with four seats")
	fresh.unlockedSlots = nil
	expect(data.sanitize(fresh).unlockedSlots == 4, "Legacy starter defaults alone are not progress")
	expect(data.sanitize(nil).unlockedSlots == 4 and data.sanitize({}).unlockedSlots == 4, "Empty saves start at four")

	local id = "classic_milk_tea"
	for field, value in
		{
			rebirthLevel = 1,
			discovered = { [id .. ":Normal"] = true },
			speedLevel = 2,
			pedestals = { { slot = 8, bobaId = id, mutation = "Normal" } },
			storage = { { bobaId = id, mutation = "Normal" } },
			ownedGear = { Sneakers = true },
			equippedShoe = "Sneakers",
			unlockedZone = 2,
			tutorialDone = true,
			cash = 1,
			pendingCash = 0.25,
		}
	do
		expect(data.sanitize({ [field] = value }).unlockedSlots == 10, "Legacy seat migration recognizes " .. field)
	end
	for _, value in { "7", true, {}, 0 / 0, math.huge, -math.huge, 7.5 } do
		expect(
			data.sanitize({ unlockedSlots = value, cash = 1 }).unlockedSlots == 4,
			"Invalid seat count defaults to four"
		)
	end
	for _, case in { { -5, 4 }, { 0, 4 }, { 7, 7 }, { 15, 10 } } do
		expect(
			data.sanitize({ unlockedSlots = case[1] }).unlockedSlots == case[2],
			"Finite integers clamp to seat limits"
		)
	end
	for _, value in { 5, false } do
		local profile = data.sanitize({
			unlockedSlots = value,
			pedestals = { { slot = 9, bobaId = id, mutation = "Normal" }, { slot = 3, bobaId = id, mutation = "Gold" } },
		})
		expect(
			profile.unlockedSlots == 9 and #profile.pedestals == 2,
			"Highest occupied seat survives a lower seat count"
		)
	end
end

function persistence.verifySeatPurchases()
	local savedRequestOffset = persistence.coinWallElapsed
	local function fire(who: any, name: string, ...: any)
		persistence.coinWallElapsed = (persistence.coinWallElapsed or 0) + 0.16
		remotes[name].OnServerEvent:Fire(who, ...)
	end
	local function leave(who: any)
		playerService.PlayerRemoving:Fire(who)
		table.remove(players, assert(table.find(players, who)))
	end
	local guest = makePlayer(641)
	local ready = false
	persistence.store.beforeUpdate = function()
		persistence.store.beforeUpdate = nil
		repeat
			coroutine.yield()
		until ready
	end
	playerService.PlayerAdded:Fire(guest)
	local state = State.getState(guest)
	local baseId = assert(state.baseId)
	local base = bases[baseId]
	local function anchor(slot: number): any
		return base.Pedestals["Pedestal_" .. slot].SlotAnchor
	end
	local function unlockPrompt(slot: number): any
		local point = anchor(slot):FindFirstChild("PromptPoint") or anchor(slot)
		return point.UnlockPrompt
	end
	local function checkUnlockPrompts(unlocked: number?)
		local prices = { "1,000", "5,000", "15,000", "40,000", "100,000", "250,000" }
		for slot = 5, 10 do
			local point = anchor(slot):FindFirstChild("PromptPoint") or anchor(slot)
			local prompt = unlockPrompt(slot)
			expect(
				prompt.Enabled == (unlocked ~= nil and slot == unlocked + 1)
					and prompt.Parent == point
					and prompt.ActionText == "Unlock Seat"
					and prompt.ObjectText == "Seat " .. slot .. " - $" .. prices[slot - 4]
					and prompt.HoldDuration == 0.75
					and prompt.MaxActivationDistance == 10,
				"Seat " .. slot .. " has the configured unlock prompt"
			)
			reject(prompt.Enabled and point.PlacePrompt.Enabled, "Seat prompts never overlap")
		end
	end
	local function locks(): { any }
		local found = {}
		for _, visual in placedBobas:GetChildren() do
			if visual.Name == "PedestalLock" then
				table.insert(found, visual)
			end
		end
		return found
	end
	local function checkLocks(unlocked: number): { any }
		local current = locks()
		expect(#current == 10 - unlocked, "There is one lock per locked seat")
		for slot = unlocked + 1, 10 do
			local partAnchor = anchor(slot)
			local top = partAnchor.CFrame * CFrame.new(0, partAnchor.Size.Y / 2, 0)
			local matches = 0
			for _, lock in current do
				if cframesMatch(lock:GetPivot(), top) then
					matches += 1
				end
			end
			expect(matches == 1, "Seat " .. slot .. " has a lock at the anchor top with the anchor's rotation")
		end
		return current
	end

	local first, firstPrompt = anchor(5), unlockPrompt(5)
	local near = first.Position + Vector3.new(0, 10, 0)
	movePlayer(guest, near)
	local function refusePurchase(label: string, attempt: () -> ())
		local cash, unlocked, snapshot = state.cash, state.unlockedSlots, updates[guest]
		attempt()
		reject(state.cash ~= cash or state.unlockedSlots ~= unlocked or updates[guest] ~= snapshot, label)
	end
	state.cash = 1000
	refusePurchase("Loading owner cannot buy through either entry point", function()
		firstPrompt.Triggered:Fire(guest)
		fire(guest, "UnlockSlot", { slotIndex = 5 })
	end)
	ready = true
	tick(0)
	expect(State.isReady(guest) and updates[guest].nextSlotCost == 1000, "Fresh owner can buy seat five after loading")
	checkUnlockPrompts(4)
	reject(#locks() > 0, "Absent asset leaves the prompt usable by itself")

	state.cash = 999
	refusePurchase("Insufficient cash is rejected by prompt and remote", function()
		firstPrompt.Triggered:Fire(guest)
		fire(guest, "UnlockSlot", { slotIndex = 5 })
	end)
	state.cash = 1000000
	for _, payload in { {}, true, { slotIndex = 5, extra = true }, { slotIndex = 5, [1] = true } } do
		refusePurchase("Malformed purchase payload", function()
			fire(guest, "UnlockSlot", payload)
		end)
	end
	refusePurchase("Missing payload and extra arguments", function()
		fire(guest, "UnlockSlot")
		fire(guest, "UnlockSlot", { slotIndex = 5 }, true)
	end)
	for _, slot in { 0, 4, 6, 11, -5, 0 / 0, math.huge, -math.huge, 5.5, "5", false, {} } do
		refusePurchase("Invalid or out-of-order seat " .. tostring(slot), function()
			fire(guest, "UnlockSlot", { slotIndex = slot })
		end)
	end
	local otherOwner
	for _, candidate in players do
		local candidateState = State.getState(candidate)
		if
			candidate ~= guest
			and candidateState
			and candidateState.baseId
			and State.isReady(candidate)
			and State.getLivingRoot(candidate)
		then
			otherOwner = candidate
			break
		end
	end
	assert(otherOwner, "Expected another cafe owner")
	local otherState = State.getState(otherOwner)
	local otherCash, otherSlots = otherState.cash, otherState.unlockedSlots
	local otherPivot = otherOwner.Character:GetPivot()
	otherState.cash = 1000000
	movePlayer(otherOwner, near)
	refusePurchase("Non-owner cannot trigger the seat prompt", function()
		firstPrompt.Triggered:Fire(otherOwner)
	end)
	expect(
		otherState.cash == 1000000 and otherState.unlockedSlots == otherSlots,
		"Another cafe's prompt cannot buy the visitor a seat"
	)
	otherState.cash = otherCash
	otherOwner.Character:PivotTo(otherPivot)
	local visitor = makePlayer(642)
	local visitorState = State.addPlayer(visitor)
	visitorState.cash = 1000
	movePlayer(visitor, near)
	fire(visitor, "UnlockSlot", { slotIndex = 5 })
	expect(visitorState.cash == 1000 and visitorState.unlockedSlots == 4, "Player without a base cannot buy seats")
	leave(visitor)
	movePlayer(guest, near + Vector3.new(0, 0.01, 0))
	refusePurchase("Prompt rejects triggers beyond ten studs", function()
		firstPrompt.Triggered:Fire(guest)
	end)
	local originalPosition = first.Position
	first.Position = Vector3.new(near.X, near.Y, boundary + 1)
	movePlayer(guest, first.Position)
	refusePurchase("Neither entry point can purchase on the runway", function()
		firstPrompt.Triggered:Fire(guest)
		fire(guest, "UnlockSlot", { slotIndex = 5 })
	end)
	first.Position = originalPosition
	movePlayer(guest, near)
	guest.Character.Humanoid.Health = 0
	refusePurchase("Dead owner cannot purchase from either entry point", function()
		firstPrompt.Triggered:Fire(guest)
		fire(guest, "UnlockSlot", { slotIndex = 5 })
	end)
	guest.Character.Humanoid.Health = 100

	local function bobaRecord(): any
		return { uid = State.allocateBobaUid(state), bobaId = "classic_milk_tea", mutation = "Normal", xp = 0 }
	end
	for _ = 1, 6 do
		table.insert(state.storage, State.makeStoredBoba(state, bobaRecord()))
	end
	local uid = state.storage[1].uid
	fire(guest, "EquipBoba", { uid = uid, slotIndex = 5 })
	expect(
		#state.storage == 6 and #state.pedestals == 0 and toasts[guest] == "That seat is locked.",
		"Equip rejects a locked seat"
	)
	fire(guest, "EquipBest", {})
	expect(#state.storage == 2 and #state.pedestals == 4, "Equip Best stops at the last unlocked seat")
	for _, pedestal in state.pedestals do
		expect(pedestal.slot <= 4, "Equip Best only uses unlocked seats")
	end
	state.carrying = { bobaId = "classic_milk_tea", mutation = "Normal", pickupId = "seat_test" }
	local carrying = state.carrying
	local home = base.CollectZone.Position
	movePlayer(guest, home)
	reject(Base.canDeposit(state, home.Z, boundary, 0, 5), "canDeposit rejects a locked target")
	reject(
		Base.canDeposit(state, home.Z, boundary, 0),
		"canDeposit cannot fill locked seats when unlocked seats are full"
	)
	fire(guest, "DepositBoba", 5)
	expect(
		state.carrying == carrying and #state.pedestals == 4 and toasts[guest] == "That seat is locked.",
		"Deposit rejects a locked target"
	)
	fire(guest, "DepositBoba")
	expect(state.carrying == carrying and #state.pedestals == 4, "Default deposit cannot fill a locked seat")
	movePlayer(guest, first.Position)
	first.PlacePrompt.Triggered:Fire(guest)
	expect(state.carrying == carrying and #state.pedestals == 4, "Locked PlacePrompt cannot deposit")
	state.carrying = nil

	-- Simulate an inconsistent in-memory layout to exercise guards that would normally see empty locked seats.
	local placedCount = #placedBobas:GetChildren()
	for slot = 5, 7 do
		table.insert(state.pedestals, State.makePedestal(bobaRecord(), slot))
	end
	Base.restorePedestals(guest)
	expect(#placedBobas:GetChildren() == placedCount, "Restore skips locked pedestals")
	fire(guest, "SwapBoba", { uid = state.storage[1].uid, slotIndex = 5 })
	expect(
		toasts[guest] == "That seat is locked." and #state.storage == 2 and #state.pedestals == 7,
		"Swap rejects a locked target"
	)
	for _, slots in { { 1, 2, 5 }, { 5, 6, 7 } } do
		fire(guest, "ShakeBobas", { slotIndices = slots })
		expect(
			toasts[guest] == "That seat is locked." and #state.pedestals == 7,
			"Shake rejects locked inputs and targets"
		)
	end
	table.clear(state.pedestals)
	table.clear(state.storage)
	Base.restorePedestals(guest)
	movePlayer(guest, near)
	state.cash = 1000
	firstPrompt.Triggered:Fire(guest)
	expect(
		state.unlockedSlots == 5
			and state.cash == 0
			and updates[guest].unlockedSlots == 5
			and updates[guest].nextSlotCost == 5000,
		"Seat five purchases at the prompt range limit without a lock asset"
	)
	expect(
		toasts[guest] == "Seat 5 unlocked!" and guest:GetAttribute("ToastKind") == "success",
		"Purchase sends a seat success toast"
	)
	checkPlacePrompts(base, 5)
	checkUnlockPrompts(5)
	state.cash = 1000000
	refusePurchase("Stale prompt and remote retry cannot charge again", function()
		firstPrompt.Triggered:Fire(guest)
		fire(guest, "UnlockSlot", { slotIndex = 5 })
	end)

	local props = make("Folder", "Props", assets)
	local invalidTemplate = part("PedestalLock", props, 0, 0, 0)
	Base.restorePedestals(guest)
	reject(#locks() > 0, "A non-model lock template is skipped")
	invalidTemplate:Destroy()
	local template = make("Model", "PedestalLock", props)
	template.Archivable = false
	Base.restorePedestals(guest)
	reject(#locks() > 0, "A non-archivable lock template is skipped")
	template.Archivable = true
	template.PrimaryPart = part("Base", template, 0, 1, 0)
	template.PrimaryPart.PivotOffset = CFrame.new(0, -template.PrimaryPart.Size.Y / 2, 0)
	local detail = part("Detail", template, 0, 2, 0)
	detail.Anchored, detail.CanCollide, detail.CanTouch, detail.CanQuery = false, true, true, true
	make("Script", "TemplateScript", detail)
	make("ProximityPrompt", "TemplatePrompt", detail)
	local rotatedAnchor = anchor(6)
	local originalCFrame = rotatedAnchor.CFrame
	rotatedAnchor.CFrame *= CFrame.Angles(math.rad(15), math.rad(30), 0)
	Base.restorePedestals(guest)
	for _, lock in checkLocks(5) do
		for _, partInstance in { lock.PrimaryPart, lock.Detail } do
			expect(
				partInstance.Anchored
					and not partInstance.CanCollide
					and not partInstance.CanTouch
					and not partInstance.CanQuery,
				"Lock parts are anchored and noninteractive"
			)
		end
		reject(
			lock:FindFirstChildWhichIsA("LuaSourceContainer", true)
				or lock:FindFirstChildWhichIsA("ProximityPrompt", true),
			"Lock strips template scripts and prompts"
		)
	end
	rotatedAnchor.CFrame = originalCFrame
	local oldLocks = locks()
	Base.restorePedestals(guest)
	for _, lock in oldLocks do
		reject(lock.Parent, "Restore replaces existing lock models")
	end
	checkLocks(5)

	for slot = 6, 10 do
		local price = catalog.getSlotUnlockCost(slot)
		state.cash = price + 1000000
		local prompt = unlockPrompt(slot)
		local oldLocks = locks()
		if slot % 2 == 0 then
			fire(guest, "UnlockSlot", { slotIndex = slot })
			movePlayer(guest, anchor(slot).Position)
			prompt.Triggered:Fire(guest)
		else
			movePlayer(guest, anchor(slot).Position)
			prompt.Triggered:Fire(guest)
			fire(guest, "UnlockSlot", { slotIndex = slot })
		end
		expect(
			state.unlockedSlots == slot
				and state.cash == 1000000
				and updates[guest].unlockedSlots == slot
				and updates[guest].cash == 1000000
				and updates[guest].nextSlotCost == catalog.getSlotUnlockCost(slot + 1),
			"Prompt and remote arriving in either order only purchase seat " .. slot .. " once"
		)
		local removed = 0
		for _, lock in oldLocks do
			if not lock.Parent then
				removed += 1
			end
		end
		expect(removed == 1, "Purchase removes exactly one lock")
		checkLocks(slot)
		checkPlacePrompts(base, slot)
		checkUnlockPrompts(slot)
		if slot == 7 then
			state.cash = catalog.getRebirthTier(1).requiredCash
			fire(guest, "Rebirth")
			expect(
				state.rebirthLevel == 1 and state.unlockedSlots == 7 and updates[guest].unlockedSlots == 7,
				"Rebirth preserves paid seats"
			)
			checkLocks(7)
			checkUnlockPrompts(7)
		end
	end
	leave(guest)
	checkUnlockPrompts(nil)
	expect(persistence.store.records.player_641.unlockedSlots == 10, "Purchased seats are saved on leave")

	local successor = makePlayer(643)
	persistence.store.records.player_643 = { unlockedSlots = 7 }
	playerService.PlayerAdded:Fire(successor)
	expect(
		updates[successor].baseId == baseId
			and updates[successor].unlockedSlots == 7
			and updates[successor].nextSlotCost == 40000,
		"Reassigned base applies the next owner's saved seats"
	)
	local successorLocks = checkLocks(7)
	checkUnlockPrompts(7)
	leave(successor)
	checkUnlockPrompts(nil)
	checkPlacePrompts(base, 0)
	for _, lock in successorLocks do
		reject(lock.Parent, "Leaving destroys the owner's remaining locks")
	end
	local freshOwner = makePlayer(644)
	playerService.PlayerAdded:Fire(freshOwner)
	expect(updates[freshOwner].baseId == baseId, "Released cafe is reassigned again")
	checkLocks(4)
	checkUnlockPrompts(4)
	leave(freshOwner)
	reject(#locks() > 0, "No lock models remain after release")
	props:Destroy()
	persistence.coinWallElapsed = savedRequestOffset
end

persistence.verifySeatMigration()
persistence.verifySeatPurchases()

function persistence.verifyRebirth()
	local tierOneCost = catalog.getRebirthTier(1).requiredCash
	local tierTwoCost = catalog.getRebirthTier(2).requiredCash
	local function candidate(uid: number, xp: number, slot: number?): any
		return { uid = uid, xp = xp, slot = slot, bobaId = "classic_milk_tea", mutation = "Galaxy", effect = "Frosty" }
	end
	local existingVisuals = placedBobas:GetChildren()
	local function getCafeVisuals(): { any }
		local visuals = {}
		for _, model in placedBobas:GetChildren() do
			if not table.find(existingVisuals, model) then
				table.insert(visuals, model)
			end
		end
		return visuals
	end
	local guest = makePlayer(645)
	local profile = {
		version = 1,
		cash = tierOneCost - 1,
		pendingCash = 17,
		rebirthLevel = 0,
		speedLevel = 12,
		unlockedZone = 4,
		unlockedSlots = 7,
		tutorialDone = true,
		trapCharges = 1,
		ownedGear = { GalaxyKicks = true, BobaBlitz = true },
		equippedShoe = "BobaBlitz",
		settings = { cameraShake = false, gearVisible = false, soundEnabled = false },
		redeemedCodes = { welcome = true },
		discovered = { ["classic_milk_tea:Galaxy"] = true, ["honey_pearl_tea:Normal"] = true },
		nextBobaUid = 71,
		pedestals = {
			{ uid = 20, xp = 29, slot = 5, bobaId = "matcha_cream_boba", mutation = "Normal" },
			candidate(50, 308, 6),
			candidate(40, 308, 7),
		},
		storage = {
			candidate(70, 309),
			candidate(30, 308),
			candidate(60, 309),
			{ uid = 10, xp = 500, bobaId = "honey_pearl_tea", mutation = "Normal" },
		},
	}
	persistence.store.records.player_645 = profile
	playerService.PlayerAdded:Fire(guest)
	local state = State.getState(guest)
	local base = bases[state.baseId]
	local sign = base.CollectZone.PendingCashSign
	local savedOffset = persistence.coinWallElapsed
	local function fire(name: string, ...: any)
		persistence.coinWallElapsed = (persistence.coinWallElapsed or 0) + 0.16
		remotes[name].OnServerEvent:Fire(guest, ...)
	end
	local function checkSpeed(speed: number, label: string)
		expect(state.walkSpeed == speed and math.abs(guest.Character.Humanoid.WalkSpeed - speed) < 0.001, label)
	end
	expect(
		state.rebirthLevel == 0
			and state.speedLevel == 12
			and state.equippedShoe == "BobaBlitz"
			and state.ownedGear.GalaxyKicks
			and state.ownedGear.BobaBlitz
			and sign.Enabled,
		"Legacy Speed Lv 12 and both owned shoes load at Rebirth 0"
	)
	checkSpeed(33 * 1.7, "The legacy equipped shoe multiplies the saved Speed Lv 12")
	fire("EquipGear", {})
	expect(state.equippedShoe == nil, "A saved gated shoe can be unequipped")
	checkSpeed(33, "Unequipping preserves grandfathered speed")
	fire("EquipGear", { gearId = "GalaxyKicks" })
	checkSpeed(33 * 1.42, "Saved Galaxy Kicks can be equipped at Rebirth 0")
	fire("EquipGear", { gearId = "BobaBlitz" })
	checkSpeed(33 * 1.7, "Saved Boba Blitz can be re-equipped at Rebirth 0")

	local preview = updates[guest].rebirthPreview
	local nextTier = preview.nextTier
	expect(
		preview.cost == tierOneCost
			and nextTier.tier == 1
			and nextTier.cashMultiplier == 1.5
			and table.concat(nextTier.unlockedSpeedLevels, ",") == "9,10"
			and table.concat(nextTier.unlockedShoes, ",") == "GalaxyKicks"
			and table.concat(preview.resets, ",") == "cash,pendingCash,speedLevel,otherBobas",
		"Rebirth preview gives the price, multiplier, unlocks and resets"
	)
	local uids, xp = { 60, 70, 50 }, { 309, 309, 308 }
	local baseIncome = 5 * 6 * persistence.levels.incomeMultiplier(5)
	local currentIncome = baseIncome * 1.1
	expect(#preview.keptBobas == 3, "Preview keeps exactly three eligible Bobas")
	for slot, uid in uids do
		local boba = preview.keptBobas[slot]
		expect(
			boba.uid == uid
				and boba.bobaId == "classic_milk_tea"
				and boba.mutation == "Galaxy"
				and boba.effect == "Frosty"
				and boba.level == 5
				and boba.income == currentIncome,
			"Preview ranks leveled income, XP, pedestal position and uid at rank " .. slot
		)
	end

	local function capture(value: any): () -> boolean
		local fields = table.clone(value)
		local childChecks: { () -> boolean } = {}
		for _, field in fields do
			if type(field) == "table" then
				table.insert(childChecks, capture(field))
			end
		end
		return function()
			for key, field in fields do
				if value[key] ~= field then
					return false
				end
			end
			for key in value do
				if fields[key] == nil then
					return false
				end
			end
			for _, unchanged in childChecks do
				if not unchanged() then
					return false
				end
			end
			return true
		end
	end
	local function refuseRebirth(message: string)
		local unchanged, snapshot = capture(state), updates[guest]
		fire("Rebirth")
		expect(unchanged() and updates[guest] == snapshot and toasts[guest] == message, message)
	end
	refuseRebirth("You need " .. tierOneCost .. " cash to rebirth.")
	state.cash = tierOneCost
	state.carrying = table.clone(sample)
	State.recalcStats(state)
	refuseRebirth("Drop or place the Boba you're carrying before rebirthing!")
	state.carrying = nil

	local oldPedestals, oldStorage = state.pedestals, state.storage
	local oldVisuals = getCafeVisuals()
	expect(#oldVisuals == 3, "The legacy cafe loads all three placed Boba models")
	local preserved = {}
	for _, field in
		{
			"ownedGear",
			"equippedShoe",
			"trapCharges",
			"discovered",
			"unlockedSlots",
			"unlockedZone",
			"nextBobaUid",
			"tutorialDone",
			"settings",
			"redeemedCodes",
			"baseId",
		}
	do
		preserved[field] = state[field]
	end
	local preservedValues = capture(preserved)
	fire("Rebirth")
	expect(
		state.cash == 0
			and state.pendingCash == 0
			and state.speedLevel == 1
			and state.rebirthLevel == 1
			and state.rebirthMulti == 1.5
			and not sign.Enabled,
		"Rebirth resets balances and speed, advances the tier, and clears the pending sign"
	)
	expect(
		#state.pedestals == 3
			and state.pedestals ~= oldPedestals
			and #state.storage == 0
			and state.storage ~= oldStorage,
		"Rebirth replaces both inventories with the kept pedestals and empty storage"
	)
	for field, value in preserved do
		expect(state[field] == value, "Rebirth preserves " .. field)
	end
	expect(
		preservedValues() and updates[guest].indexIncomeBonus == 0.1,
		"Rebirth leaves preserved values and Index bonus intact"
	)
	local newIncome = baseIncome * 1.5 * 1.1
	for slot, uid in uids do
		local boba = state.pedestals[slot]
		local snapshot = updates[guest]
		expect(
			boba.uid == uid
				and boba.slot == slot
				and boba.xp == xp[slot]
				and boba.incomePerSec == newIncome
				and boba.bobaId == preview.keptBobas[slot].bobaId
				and boba.mutation == preview.keptBobas[slot].mutation
				and boba.effect == preview.keptBobas[slot].effect
				and snapshot.pedestals[slot].level == 5
				and snapshot.rebirthPreview.keptBobas[slot].income == newIncome,
			"Rebirth places the previewed Boba with its exact identity and new income on slot " .. slot
		)
	end
	checkSpeed(16 * 1.7, "The retained shoe multiplier applies immediately to base speed")
	expect(state.incomePerSec == 3 * newIncome, "The server immediately sums income from the kept Bobas")
	checkSnapshotIncome(updates[guest], 1, "Rebirth sync")
	local rebuiltSlots = {}
	for _, model in oldVisuals do
		reject(model.Parent, "Rebirth clears the old placed cup model")
	end
	local rebuiltVisuals = getCafeVisuals()
	expect(#rebuiltVisuals == 3, "The reborn cafe has three Boba models")
	for _, model in rebuiltVisuals do
		rebuiltSlots[model:GetAttribute("PedestalSlot")] = model.Name
	end
	for slot = 1, catalog.MaxSlots do
		local anchor = base.Pedestals["Pedestal_" .. slot].SlotAnchor
		local host = anchor:FindFirstChild("PromptPoint") or anchor
		expect(
			rebuiltSlots[slot] == (if slot <= 3 then "classic_milk_tea" else nil)
				and host.PlacePrompt.Enabled == (slot > 3 and slot <= 7)
				and (slot <= 4 or host.UnlockPrompt.Enabled == (slot == 8)),
			"Rebirth restores the visual and seat prompts for slot " .. slot
		)
	end
	local unchanged, snapshot = capture(state), updates[guest]
	remotes.Rebirth.OnServerEvent:Fire(guest)
	expect(unchanged() and updates[guest] == snapshot, "An immediate repeat remote leaves the reborn state intact")
	refuseRebirth("You need " .. tierTwoCost .. " cash to rebirth.")

	state.cash = 1000000
	for level = 2, 10 do
		fire("UpgradeSpeed")
		expect(state.speedLevel == level, "Rebirth 1 can reach Speed Lv " .. level)
	end
	local balance = state.cash
	fire("UpgradeSpeed")
	expect(
		state.speedLevel == 10 and state.cash == balance and toasts[guest] == "Reach Rebirth 2 to unlock Speed Lv 11!",
		"After the reset, Speed Lv 11 requires Rebirth 2"
	)
	local starter = State.createState()
	starter.speedLevel = 8
	local upgraded, message = Base.upgradeState(starter)
	expect(
		not upgraded and starter.speedLevel == 8 and message == "Reach Rebirth 1 to unlock Speed Lv 9!",
		"T0 speed gate precedes cash check"
	)

	state.rebirthLevel = #catalog.RebirthTiers - 1
	State.recalcStats(state)
	local maxPreview = State.getSnapshot(guest).rebirthPreview
	expect(
		maxPreview.cost == nil and maxPreview.nextTier == nil and #maxPreview.keptBobas == 3,
		"Max-tier preview keeps the list and omits the next tier"
	)
	refuseRebirth("You have reached the highest rebirth tier.")
	playerService.PlayerRemoving:Fire(guest)
	table.remove(players, assert(table.find(players, guest)))
	persistence.coinWallElapsed = savedOffset
end

persistence.verifyRebirth()

function persistence.verifyCafeUpgrades()
	local cafe = persistence.cafeCatalog
	local decorations = cafe.Decorations
	local firstId = decorations[1].id
	local savedOffset = persistence.coinWallElapsed
	local function fire(who: any, name: string, ...: any)
		persistence.coinWallElapsed = (persistence.coinWallElapsed or 0) + 0.16
		remotes[name].OnServerEvent:Fire(who, ...)
	end
	local function leave(who: any)
		playerService.PlayerRemoving:Fire(who)
		table.remove(players, assert(table.find(players, who)))
	end
	local function entry(bobaId: string?, slot: number?): any
		return { bobaId = bobaId or "classic_milk_tea", mutation = "Normal", slot = slot, xp = 0 }
	end
	local data = persistence.module
	local old = data.sanitize({ cash = 29, unlockedSlots = 7, pedestals = { entry(nil, 7) } })
	expect(
		not old.secondFloor
			and not next(old.ownedDecorations)
			and #old.displayedDecorations == 0
			and old.cash == 29
			and old.unlockedSlots == 7
			and old.pedestals[1].slot == 7,
		"Old saves keep their cafe and default all upgrade fields"
	)
	local owned, ordered = {}, {}
	local upgradeBudget = cafe.SecondFloorCost + catalog.SlotUnlockCosts[10]
	for _, decoration in decorations do
		owned[decoration.id] = true
		table.insert(ordered, decoration.id)
		upgradeBudget += decoration.price
	end
	local grandfathered = data.sanitize({
		secondFloor = false,
		unlockedSlots = 4,
		ownedDecorations = owned,
		displayedDecorations = ordered,
		pedestals = { entry(nil, 20), entry(nil, 21) },
	})
	expect(
		grandfathered.secondFloor
			and grandfathered.unlockedSlots == 10
			and #grandfathered.pedestals == 1
			and grandfathered.pedestals[1].slot == 20
			and #grandfathered.displayedDecorations == 8,
		"A valid upper seat grandfathers the floor and its placed Boba"
	)
	owned[decorations[8].id] = "true"
	owned.unknown = true
	local dirtyDisplay = {
		[1] = "unknown",
		[2] = decorations[8].id,
		[3] = firstId,
		[4] = firstId,
		[6] = decorations[2].id,
		[7] = decorations[3].id,
		[8] = decorations[4].id,
		[9] = decorations[5].id,
		other = decorations[6].id,
	}
	local cleaned = data.sanitize({ secondFloor = 1, ownedDecorations = owned, displayedDecorations = dirtyDisplay })
	expect(
		not cleaned.secondFloor
			and not cleaned.ownedDecorations.unknown
			and not cleaned.ownedDecorations[decorations[8].id]
			and table.concat(cleaned.displayedDecorations, ",") == table.concat(ordered, ",", 1, 4),
		"Sanitization accepts only true ownership and truncates unique owned displays in saved slot order"
	)

	local guest = makePlayer(646)
	persistence.store.records.player_646 = { unlockedSlots = 9, cash = upgradeBudget + 1_000_000 }
	local loading = true
	persistence.store.beforeUpdate = function()
		persistence.store.beforeUpdate = nil
		while loading do
			coroutine.yield()
		end
	end
	playerService.PlayerAdded:Fire(guest)
	local state = State.getState(guest)
	local baseId = state.baseId
	local base = bases[baseId]
	fire(guest, "BuySecondFloor", {})
	fire(guest, "BuyDecoration", { decorationId = firstId })
	expect(state.cash == 0 and not state.secondFloor and not next(state.ownedDecorations), "Cafe remotes wait for load")
	loading = false
	tick(0)
	local function refuse(who: any, name: string, ...: any)
		local before = updates[who]
		local progress = State.getState(who)
		local cash = progress.cash
		fire(who, name, ...)
		expect(
			progress.cash == cash and updates[who] == before,
			name .. " rejects the request without changing cash or syncing"
		)
	end
	refuse(guest, "BuySecondFloor", {})
	expect(
		not state.secondFloor and updates[guest].maxSlot == 10 and updates[guest].decorationSlots == 4,
		"Nine seats gate floor purchases"
	)
	fire(guest, "UnlockSlot", { slotIndex = 10 })
	expect(state.unlockedSlots == 10, "UnlockSlot still buys the last ground seat")
	local cash = state.cash
	state.cash = 0
	refuse(guest, "BuySecondFloor", {})
	refuse(guest, "BuyDecoration", { decorationId = firstId })
	state.cash = cash

	local peer = makePlayer(647)
	local peerState = State.addPlayer(peer)
	peerState.cash = cash
	peerState.unlockedSlots = 10
	peerState.ownedDecorations[firstId] = true
	for _, id in { "", baseId } do
		peerState.baseId = if id ~= "" then id else nil
		refuse(peer, "BuySecondFloor", {})
		refuse(peer, "BuyDecoration", { decorationId = decorations[2].id })
		refuse(peer, "SetDecorationDisplayed", { decorationId = firstId, displayed = true })
	end
	peerState.baseId = nil

	for _, name in { "BuySecondFloor", "BuyDecoration", "SetDecorationDisplayed" } do
		refuse(guest, name)
		refuse(guest, name, true)
		refuse(guest, name, {}, nil)
		refuse(guest, name, { decorationId = firstId, displayed = true, baseId = baseId })
	end
	refuse(guest, "BuyDecoration", { decorationId = false })
	refuse(guest, "BuyDecoration", { decorationId = "unknown" })
	refuse(guest, "SetDecorationDisplayed", { decorationId = "unknown", displayed = true })
	refuse(guest, "SetDecorationDisplayed", { decorationId = firstId, displayed = 1 })
	refuse(guest, "SetDecorationDisplayed", { decorationId = firstId, displayed = true })
	movePlayer(guest, Vector3.new(0, 3, boundary + 5))
	refuse(guest, "BuySecondFloor", {})
	refuse(guest, "BuyDecoration", { decorationId = firstId })
	movePlayer(guest, base.CollectZone.Position)

	for index, decoration in decorations do
		local balance = state.cash
		fire(guest, "BuyDecoration", { decorationId = decoration.id })
		expect(
			state.cash == balance - decoration.price
				and updates[guest].ownedDecorations[decoration.id]
				and #state.displayedDecorations == 0
				and updates[guest].decorationBonus == 0,
			"Decoration " .. index .. " is purchased without displaying it"
		)
		refuse(guest, "BuyDecoration", { decorationId = decoration.id })
	end
	for index = 1, 4 do
		fire(guest, "SetDecorationDisplayed", { decorationId = ordered[index], displayed = true })
	end
	refuse(guest, "SetDecorationDisplayed", { decorationId = firstId, displayed = true })
	refuse(guest, "SetDecorationDisplayed", { decorationId = ordered[5], displayed = true })
	expect(
		#state.displayedDecorations == 4
			and #base.DisplayedDecorations:GetChildren() == 4
			and base.DisplayedDecorations["Tea Plant"].DecorationLabel.TextLabel.Text == "Tea Plant",
		"Four displays are allowed downstairs and missing assets get labeled placeholders"
	)
	fire(guest, "SetDecorationDisplayed", { decorationId = firstId, displayed = false })
	expect(
		#state.displayedDecorations == 3 and state.ownedDecorations[firstId],
		"Taking down a decoration preserves ownership"
	)
	fire(guest, "SetDecorationDisplayed", { decorationId = firstId, displayed = true })
	local displayOrder = table.clone(state.displayedDecorations)

	for _ = 1, 11 do
		table.insert(state.storage, State.makeStoredBoba(state, persistence.pedestal(state, entry())))
	end
	fire(guest, "EquipBest", {})
	expect(#state.pedestals == 10 and #state.storage == 1, "Equip Best stops at ten without the floor")
	local storageUid = state.storage[1].uid
	local hidden = State.makePedestal(persistence.pedestal(state, entry()), 20)
	table.insert(state.pedestals, hidden)
	Base.restorePedestals(guest)
	expect(
		not base:FindFirstChild("SecondFloor") and not base.Pedestals:FindFirstChild("Pedestal_20"),
		"Restore does not expose upper pedestals without ownership"
	)
	for _, visual in placedBobas:GetChildren() do
		reject(visual:GetAttribute("PedestalSlot") == 20, "Restore skips the locked upper Boba")
	end
	refuse(guest, "EquipBoba", { uid = storageUid, slotIndex = 11 })
	refuse(guest, "SwapBoba", { uid = storageUid, slotIndex = 20 })
	refuse(guest, "StoreBoba", { uid = hidden.uid })
	refuse(guest, "SellBoba", { mode = "slot", slotIndex = 20 })
	refuse(guest, "ShakeBobas", { slotIndices = { 1, 2, 20 } })
	table.remove(state.pedestals)
	state.carrying = { bobaId = "classic_milk_tea", mutation = "Normal", pickupId = "upstairs" }
	refuse(guest, "DepositBoba", 21)
	expect(toasts[guest] == "Choose a pedestal from 1 to 20.", "Deposit reports the complete slot range")
	refuse(guest, "DepositBoba", 11)
	refuse(guest, "DepositBoba")
	expect(state.carrying and #state.pedestals == 10, "Deposit preserves the carry when all usable seats are filled")

	cash = state.cash
	fire(guest, "BuySecondFloor", {})
	local floor, snapshot = base.SecondFloor, updates[guest]
	expect(
		state.cash == cash - cafe.SecondFloorCost
			and snapshot.secondFloor
			and snapshot.unlockedSlots == 10
			and snapshot.maxSlot == 20
			and snapshot.secondFloorCost == cafe.SecondFloorCost
			and snapshot.decorationSlots == 8,
		"Floor purchase charges once and grants all ten upper seats in StateSync"
	)
	refuse(guest, "BuySecondFloor", {})
	expect(base.SecondFloor == floor, "A repeated purchase keeps the same floor")
	local deck = floor.FallbackDeck
	for slot = 11, 20 do
		local seat = base.Pedestals["Pedestal_" .. slot]
		local offset = deck.CFrame:PointToObjectSpace(seat.CFrame.Position)
		expect(
			seat.Anchored
				and seat.SlotAnchor.PlacePrompt.Enabled
				and seat.CFrame.Y - seat.Size.Y / 2 == deck.CFrame.Y + deck.Size.Y / 2,
			"Fallback seat " .. slot .. " rests on the deck with a working prompt"
		)
		expect(
			math.abs(offset.X) + seat.Size.X / 2 <= deck.Size.X / 2
				and math.abs(offset.Z) + seat.Size.Z / 2 <= deck.Size.Z / 2,
			"The deck covers the full footprint of seat " .. slot
		)
	end
	local groundY = base.CollectZone.CFrame.Y - base.CollectZone.Size.Y / 2
	local ladder = floor.Ladder
	expect(deck.Anchored and deck.CanCollide, "Fallback has a solid deck")
	expect(
		ladder:IsA("TrussPart")
			and ladder.Anchored
			and ladder.CFrame.Y - ladder.Size.Y / 2 == groundY
			and ladder.CFrame.Y + ladder.Size.Y / 2 >= deck.CFrame.Y + deck.Size.Y / 2,
		"The ladder reaches the deck from ground level"
	)
	local posts, landingRails = 0, 0
	for _, part in floor:GetChildren() do
		expect(part.Anchored, "Fallback floor parts are anchored")
		if part.Name == "Post" then
			posts += 1
			expect(part.CFrame.Y - part.Size.Y / 2 == groundY, "Corner posts reach the ground")
		elseif part.Name == "LandingRail" then
			landingRails += 1
			local offset = deck.CFrame:PointToObjectSpace(part.CFrame.Position)
			expect(
				math.abs(offset.X) - part.Size.X / 2 > ladder.Size.X / 2,
				"Landing rails leave the ladder opening clear"
			)
		end
	end
	expect(posts == 4 and landingRails == 4, "Fallback includes corner supports and split landing rails")
	local anchor = base.Pedestals.Pedestal_20.SlotAnchor
	peerState.carrying = table.clone(state.carrying)
	peerState.baseId = baseId
	movePlayer(peer, anchor.CFrame.Position)
	anchor.PlacePrompt.Triggered:Fire(peer)
	expect(
		peerState.carrying and anchor.PlacePrompt.Enabled,
		"An upper prompt rejects visitors even with a spoofed base id"
	)
	peerState.baseId = nil
	leave(peer)

	fire(guest, "DepositBoba", 11)
	expect(
		not state.carrying and state.pedestals[#state.pedestals].slot == 11,
		"DepositBoba places on an owned upper seat"
	)
	fire(guest, "EquipBoba", { uid = storageUid, slotIndex = 20 })
	expect(#state.storage == 0 and not anchor.PlacePrompt.Enabled, "EquipBoba uses slot 20")
	local swap = State.makeStoredBoba(state, persistence.pedestal(state, entry()))
	table.insert(state.storage, swap)
	fire(guest, "SwapBoba", { uid = swap.uid, slotIndex = 20 })
	expect(
		state.pedestals[#state.pedestals].uid == swap.uid and state.storage[1].uid == storageUid,
		"Swap uses slot 20"
	)
	fire(guest, "StoreBoba", { uid = swap.uid })
	expect(#state.storage == 2 and anchor.PlacePrompt.Enabled, "Store frees the upper seat")
	state.carrying = { bobaId = "classic_milk_tea", mutation = "Normal", pickupId = "prompt_upstairs" }
	movePlayer(guest, anchor.CFrame.Position)
	anchor.PlacePrompt.Triggered:Fire(guest)
	expect(not state.carrying and not anchor.PlacePrompt.Enabled, "Fallback upper prompt places a Boba")
	fire(guest, "SellBoba", { mode = "slot", slotIndex = 20 })
	expect(anchor.PlacePrompt.Enabled, "Selling from slot 20 frees its prompt")
	fire(guest, "EquipBest", {})
	expect(
		#state.pedestals == 13 and #state.storage == 0 and state.pedestals[13].slot == 13,
		"Equip Best fills upper seats"
	)
	Base.setShakeRng(function()
		return 0
	end)
	fire(guest, "ShakeBobas", { slotIndices = { 11, 12, 13 } })
	Base.setShakeRng(nil)
	expect(
		#state.pedestals == 11 and state.pedestals[11].slot == 11 and state.pedestals[11].mutation == "Gold",
		"Shaker uses owned upper seats"
	)

	for index = 5, 8 do
		fire(guest, "SetDecorationDisplayed", { decorationId = ordered[index], displayed = true })
		table.insert(displayOrder, ordered[index])
	end
	refuse(guest, "SetDecorationDisplayed", { decorationId = ordered[8], displayed = true })
	expect(
		#state.displayedDecorations == 8
			and #base.DisplayedDecorations:GetChildren() == 8
			and updates[guest].decorationBonus == 0.5,
		"Eight owned displays reach the decoration cap and duplicate requests do not add a ninth"
	)
	for _, boba in catalog.Bobas do
		state.discovered[boba.id .. ":Normal"] = true
	end
	local stored = State.makeStoredBoba(state, persistence.pedestal(state, entry()))
	table.insert(state.storage, stored)
	Base.restorePedestals(guest)
	snapshot = State.getSnapshot(guest)
	local total = 0
	for _, pedestal in state.pedestals do
		local rate = catalog.computeIncome(pedestal.bobaId, pedestal.mutation, 0) * 2
		expect(pedestal.incomePerSec == rate, "Pedestal income includes decorations and Index")
		total += rate
	end
	expect(
		snapshot.incomePerSec == total * persistence.eventCatalog.getIncomeMultiplier(snapshot.activeEvent)
			and snapshot.indexIncomeBonus == 0.5
			and snapshot.storage[1].incomePerSec == 10
			and snapshot.rebirthPreview.keptBobas[1].income == 15,
		"StateSync and the rebirth preview include both capped boosts"
	)
	expect(
		not base.Pedestals.Pedestal_11.SlotAnchor.PlacePrompt.Enabled,
		"Restore displays the Boba upstairs and disables its prompt"
	)
	leave(guest)
	local saved = persistence.store.records.player_646
	expect(
		saved.secondFloor
			and saved.unlockedSlots == 10
			and saved.ownedDecorations[firstId]
			and table.concat(saved.displayedDecorations, ",") == table.concat(displayOrder, ",")
			and saved.pedestals[11].slot == 11,
		"Leave serializes floor, seats, ownership, display order and upper pedestal Bobas"
	)
	expect(
		not floor.Parent
			and not base:FindFirstChild("DisplayedDecorations")
			and not base.Pedestals:FindFirstChild("Pedestal_20"),
		"Release removes the upgrades"
	)

	local newcomer = makePlayer(648)
	playerService.PlayerAdded:Fire(newcomer)
	expect(
		updates[newcomer].baseId == baseId
			and not updates[newcomer].secondFloor
			and not base:FindFirstChild("SecondFloor"),
		"A fresh owner of the same cafe sees no floor"
	)
	leave(newcomer)

	saved.lastSeen = clock - 20
	local reload = makePlayer(646)
	playerService.PlayerAdded:Fire(reload)
	state = State.getState(reload)
	snapshot = updates[reload]
	expect(
		snapshot.secondFloor
			and snapshot.ownedDecorations[firstId]
			and table.concat(snapshot.displayedDecorations, ",") == table.concat(displayOrder, ",")
			and base:FindFirstChild("SecondFloor")
			and snapshot.pedestals[11].slot == 11
			and snapshot.offlineEarnings.amount == math.floor(total * 0.25 * 20),
		"Rejoin restores upgrades and upper Bobas, and offline earnings include saved displays"
	)
	local kept = snapshot.rebirthPreview.keptBobas
	fire(reload, "Rebirth")
	snapshot = updates[reload]
	expect(
		snapshot.rebirthLevel == 1
			and snapshot.secondFloor
			and snapshot.unlockedSlots == 10
			and snapshot.ownedDecorations[firstId]
			and table.concat(snapshot.displayedDecorations, ",") == table.concat(displayOrder, ",")
			and #snapshot.pedestals == 3
			and #snapshot.storage == 0
			and #base.DisplayedDecorations:GetChildren() == 8,
		"Rebirth keeps the floor, seats and decorations and refreshes their visuals"
	)
	for slot, boba in snapshot.pedestals do
		expect(
			boba.slot == slot and boba.uid == kept[slot].uid,
			"Rebirth keeps the ranked Boba on ground seat " .. slot
		)
	end
	expect(base.Pedestals.Pedestal_11.SlotAnchor.PlacePrompt.Enabled, "Rebirth frees the upper seats")
	State.freezePlayer(reload)
	refuse(reload, "BuySecondFloor", {})
	refuse(reload, "BuyDecoration", { decorationId = firstId })
	refuse(reload, "SetDecorationDisplayed", { decorationId = firstId, displayed = false })
	leave(reload)
	persistence.coinWallElapsed = savedOffset
end

persistence.verifyCafeUpgrades()

do
	local art = make("Folder", "Cafe", assets)
	local template = make("Model", "SecondFloor", art)
	part("Deck", template, 0, 12, 0).Size = Vector3.new(22, 1, 16)
	local base = make("Model", "ArtCafe")
	base.WorldPivot = CFrame.new(80, 2, -40) * CFrame.Angles(0, math.pi / 2, 0)
	local pedestals = make("Folder", "Pedestals", base)
	local authored = make("Model", "Pedestal_11", pedestals)
	local anchor = part("SlotAnchor", authored, 76, 16, -37)
	local decorSlots = make("Folder", "DecorSlots", base)
	local decorAnchor = part("Slot_1", decorSlots, 82, 3, -45)
	local decorAssets = make("Folder", "Decorations", assets)
	local tea = make("Model", "tea_plant", decorAssets)
	part("Pot", tea, 0, 1, 0).Anchored = false

	local visuals = persistence.cafeVisuals
	local cafe = visuals.new(base, nil, nil)
	expect(authored.Parent == nil, "Authored upper pedestals are hidden while unowned")
	local seats = visuals.showSecondFloor(cafe)
	expect(
		base.SecondFloor ~= template
			and cframesMatch(base.SecondFloor:GetPivot(), base:GetPivot())
			and authored.Parent == pedestals
			and seats[11].anchor == anchor
			and seats[12].pedestal.CFrame.Y - 0.5 == base.SecondFloor.Deck.CFrame.Y + 0.5,
		"Studio floor follows the base pivot and supports both authored and fallback upper seats"
	)
	visuals.refreshDecorations(cafe, { "tea_plant" })
	local mounted = base.DisplayedDecorations.tea_plant
	expect(
		mounted ~= tea
			and mounted.Pot.Anchored
			and not mounted.Pot.CanCollide
			and cframesMatch(mounted:GetPivot(), decorAnchor.CFrame * CFrame.new(0, decorAnchor.Size.Y / 2, 0)),
		"Studio decorations use the display anchors"
	)
	visuals.refreshDecorations(cafe, nil)
	visuals.hideSecondFloor(cafe)
	expect(
		authored.Parent == nil and not base:FindFirstChild("SecondFloor") and not mounted.Parent,
		"Art is hidden on release"
	)
	expect(visuals.showSecondFloor(cafe)[11].anchor == anchor, "The same authored pedestal can be assigned again")
	visuals.hideSecondFloor(cafe)
	authored:Destroy()
	art:Destroy()
	decorAssets:Destroy()
	base:Destroy()
end

do
	-- Deterministic solo pacing on the uniform runway from difficulty-queue.md (place v21/v22).
	type Cup = { baseIncome: number, xp: number }
	type Cafe = {
		cash: number,
		speedLevel: number,
		shoeMultiplier: number,
		seats: number,
		unlockedZone: number,
		cups: { Cup },
	}
	type ZoneRun = {
		baseIncome: number,
		holdSeconds: number,
		returnSecondsPerStud: number,
		padZ: number,
		runwayDistance: number,
	}

	local levels = persistence.levels
	local shoes = env.require(engine.ReplicatedStorage.Shared.GearCatalog).getShoes()
	local zoneLength, nestX, padOffset, wallInset = 176, 32, 12.96, 10
	-- Approximate the fixture's 46 studs of plaza depth and a 38-stud lateral approach.
	local plazaDistance, turnaroundSeconds = 60, 3
	local zoneRuns: { ZoneRun } = {}
	-- RunwayService's normal spawn weights. Average income and return time
	-- separately so slow carries contribute their full share of travel time.
	local mutationWeights = { Normal = 88, Gold = 8, Diamond = 3, Rainbow = 0.9, Galaxy = 0.1 }
	for _, zone in catalog.Zones do
		local padZ = (zone.index - 0.5) * zoneLength - padOffset
		-- Average the two near-pad diagonals from (0, 0). Alternating nest sides mirror the X distances.
		local innerDistance = math.sqrt(padZ ^ 2 + (nestX - padOffset) ^ 2)
		local outerDistance = math.sqrt(padZ ^ 2 + (nestX + padOffset) ^ 2)
		local run = {
			baseIncome = 0,
			holdSeconds = 0,
			returnSecondsPerStud = 0,
			padZ = padZ,
			runwayDistance = (innerDistance + outerDistance) / 2,
		}
		local totalWeight = 0
		for _, boba in catalog.getBobasByZone(zone.id) do
			local pickWeight = if boba.rarity == "Common" then 80 else 20
			for _, mutation in catalog.Mutations do
				local weight = pickWeight * assert(mutationWeights[mutation.id], "Missing pacing mutation weight")
				totalWeight += weight
				run.baseIncome += weight * boba.baseIncome * mutation.incomeMultiplier
				run.holdSeconds += weight * catalog.getGrabHoldTime(boba.rarity)
				run.returnSecondsPerStud += weight / catalog.getCarryMultiplier(boba.id, mutation.id)
			end
		end
		assert(totalWeight > 0, "No cups to simulate in " .. zone.id)
		run.baseIncome /= totalWeight
		run.holdSeconds /= totalWeight
		run.returnSecondsPerStud /= totalWeight
		zoneRuns[zone.index] = run
	end

	local function cupIncome(cup: Cup): number
		return cup.baseIncome * levels.incomeMultiplier(levels.levelFromTotalXp(cup.xp))
	end

	local function cafeIncome(cafe: Cafe, rebirthMultiplier: number): number
		local income = 0
		for _, cup in cafe.cups do
			income += cupIncome(cup)
		end
		-- Assume both cups are discovered as soon as a zone is unlocked.
		return income * rebirthMultiplier * (1 + math.min(cafe.unlockedZone, 5) / 10)
	end

	local function accrue(cafe: Cafe, rebirthMultiplier: number, seconds: number): number
		local earned = 0
		while seconds > 0 do
			local step = math.min(seconds, 1)
			earned += cafeIncome(cafe, rebirthMultiplier) * step
			for _, cup in cafe.cups do
				cup.xp = math.min(cup.xp + step * levels.XpPerSecond, levels.MaxTotalXp)
			end
			seconds -= step
		end
		return earned
	end

	local function walkSpeed(cafe: Cafe): number
		return catalog.SpeedLevels[cafe.speedLevel].walkSpeed * cafe.shoeMultiplier
	end

	local function highestRecommendedZone(speed: number, unlockedZone: number): number
		for index = unlockedZone, 1, -1 do
			if speed >= catalog.Zones[index].recommendedSpeed then
				return index
			end
		end
		error("Speed is below the starter zone recommendation")
	end

	local function checkChase(zoneIndex: number, speed: number)
		local zone, run = catalog.Zones[zoneIndex], zoneRuns[zoneIndex]
		-- Compare the guard's travel after the 0.4 s wake delay with the carrier's
		-- travel from the grab to Z 0 along the same path. Ignore special attacks.
		local returnSeconds = run.runwayDistance * run.returnSecondsPerStud / speed
		local chaseDistance = zone.chaseSpeed * math.max(0, returnSeconds - 0.4)
		assert(chaseDistance < run.runwayDistance, "Typical return outrun by " .. zone.name .. " at speed " .. speed)
	end

	local function bestShoeMultiplier(tier: number): number
		local best = 1
		for _, shoe in shoes do
			if shoe.requiredRebirth <= tier then
				best = math.max(best, shoe.speedMultiplier)
			end
		end
		return best
	end

	local function tierSpeedCap(tier: number): number
		local bestWalkSpeed = catalog.SpeedLevels[1].walkSpeed
		for _, speed in catalog.SpeedLevels do
			if speed.requiredRebirth > tier then
				break
			end
			bestWalkSpeed = speed.walkSpeed
		end
		return bestWalkSpeed * bestShoeMultiplier(tier)
	end

	local function spendCash(cafe: Cafe, tier: number, rebirthMultiplier: number, targetCash: number)
		-- Buy the cheapest useful upgrade at the cafe, taking the best
		-- affordable shoe as the shoe option. Save once rebirth is about a
		-- minute away at the current income. Speed wins ties, then shoe, seat, wall.
		while targetCash - cafe.cash > cafeIncome(cafe, rebirthMultiplier) * 60 do
			local speed = catalog.SpeedLevels[cafe.speedLevel + 1]
			local speedCost = if speed and speed.requiredRebirth <= tier then speed.cost else math.huge
			local shoeCost, shoeMultiplier = math.huge, cafe.shoeMultiplier
			for _, shoe in shoes do
				if
					shoe.requiredRebirth <= tier
					and shoe.price <= cafe.cash
					and shoe.speedMultiplier > shoeMultiplier
				then
					shoeCost, shoeMultiplier = shoe.price, shoe.speedMultiplier
				end
			end
			local seatCost = if #cafe.cups == cafe.seats then catalog.SlotUnlockCosts[cafe.seats + 1] else nil
			local zone = catalog.Zones[cafe.unlockedZone + 1]
			local wallCost = if zone and walkSpeed(cafe) >= zone.recommendedSpeed then zone.unlockCost else math.huge
			local cost = math.min(speedCost, shoeCost, seatCost or math.huge, wallCost)
			if cost > cafe.cash then
				break
			end
			cafe.cash -= cost
			if cost == speedCost then
				cafe.speedLevel += 1
			elseif cost == shoeCost then
				cafe.shoeMultiplier = shoeMultiplier
			elseif cost == seatCost then
				cafe.seats += 1
			else
				-- Budget the wall on departure and buy it on the way into the zone.
				cafe.unlockedZone += 1
			end
		end
	end

	local function deposit(cafe: Cafe, baseIncome: number)
		local cup = { baseIncome = baseIncome, xp = 0 }
		if #cafe.cups < cafe.seats then
			table.insert(cafe.cups, cup)
			return
		end
		local lowestSlot, lowestIncome = 1, math.huge
		for slot, placed in cafe.cups do
			local income = cupIncome(placed)
			if income < lowestIncome then
				lowestSlot, lowestIncome = slot, income
			end
		end
		if cupIncome(cup) > lowestIncome then
			cafe.cups[lowestSlot] = cup
		end
	end

	local cafe: Cafe =
		{ cash = 0, speedLevel = 1, shoeMultiplier = 1, seats = catalog.StartingSlots, unlockedZone = 1, cups = {} }
	local previousMinutes, previousSafeZone = 0, 0
	local starterGoal = catalog.SpeedLevels[8]
	assert(
		starterGoal.requiredRebirth == 0
			and starterGoal.walkSpeed * bestShoeMultiplier(0) >= catalog.Zones[3].recommendedSpeed,
		"Tier 0 must reach zone 3's recommended speed with Speed Lv 8 and ungated shoes"
	)
	for zoneIndex = 1, 3 do
		checkChase(zoneIndex, catalog.Zones[zoneIndex].recommendedSpeed)
	end
	print("Rebirth pacing (first-minute income is the kept cups' average $/s)")
	print("Place v21/v22 runway from Z 0 to 880, five 176-stud zones. Average of both near-pad routes from X 0.")
	print("Nests at X ±32. Near pads at X ±19.04 or ±44.96, Z 75.04/251.04/427.04/603.04/779.04.")
	print("Plaza walk is 60 studs each way at unencumbered speed (46 Z, ~38 X). Return on the runway at carry speed.")
	print("The chase starts after a 0.4 s wake delay and ends at Z 0. Deposit and turnaround take 3 s.")
	print("Buy walls at Z 186/362/538/714 on the outbound leg. The purchase adds no detour or delay.")
	print("Solo, clear weather, weighted cups and mutations, no effects or special attacks.")
	print("Both cups count toward the index at zone unlock. Placed cups gain 1 XP/s. Rebirth keeps three cups with XP.")
	print("Tier | Next | Minutes | Max speed | Safe zone at cap | Zone run | Before $/s | First minute $/s | Kept")
	for index, tier in catalog.RebirthTiers do
		local speedCap = tierSpeedCap(tier.tier)
		local safeZone = highestRecommendedZone(speedCap, #catalog.Zones)
		checkChase(safeZone, speedCap)
		assert(safeZone >= previousSafeZone, "Max safe zone regressed at rebirth " .. tier.tier)
		previousSafeZone = safeZone
		local nextTier = catalog.RebirthTiers[index + 1]
		if not nextTier then
			print(
				string.format(
					"%4d |    - |       - | %9.2f | %16d |        - |          - |                - |    -",
					tier.tier,
					speedCap,
					safeZone
				)
			)
			break
		end

		local elapsed, highestRun = 0, 0
		while cafe.cash < nextTier.requiredCash do
			assert(elapsed < 60 * 60, "Rebirth pacing exceeded one hour at tier " .. tier.tier)
			local zoneAtDeparture = cafe.unlockedZone
			spendCash(cafe, tier.tier, tier.cashMultiplier, nextTier.requiredCash)
			local plannedZone = cafe.unlockedZone
			local speed = walkSpeed(cafe)
			local zoneIndex = highestRecommendedZone(speed, plannedZone)
			local run = zoneRuns[zoneIndex]
			checkChase(zoneIndex, speed)
			local outboundSeconds = (plazaDistance + run.runwayDistance) / speed
			local returnSeconds = (plazaDistance + run.runwayDistance * run.returnSecondsPerStud) / speed
			local tripSeconds = outboundSeconds + run.holdSeconds + returnSeconds
			-- The wall cost was reserved by the spending policy. Apply each unlock and its
			-- index bonus when the straight outbound route crosses the wall's leading edge.
			cafe.unlockedZone = zoneAtDeparture
			local earnings, walkedSeconds = 0, 0
			for wallZone = zoneAtDeparture + 1, plannedZone do
				local wallZ = (wallZone - 1) * zoneLength + wallInset
				local wallSeconds = (plazaDistance + run.runwayDistance * wallZ / run.padZ) / speed
				earnings += accrue(cafe, tier.cashMultiplier, wallSeconds - walkedSeconds)
				cafe.unlockedZone = wallZone
				walkedSeconds = wallSeconds
			end
			earnings += accrue(cafe, tier.cashMultiplier, tripSeconds - walkedSeconds)
			deposit(cafe, run.baseIncome)
			-- Collect after each return. Keeping the fractional pending remainder
			-- in this balance gives the same affordability for whole-dollar prices.
			cafe.cash += earnings + accrue(cafe, tier.cashMultiplier, turnaroundSeconds)
			elapsed += tripSeconds + turnaroundSeconds
			highestRun = math.max(highestRun, zoneIndex)
		end

		local before = cafeIncome(cafe, tier.cashMultiplier)
		table.sort(cafe.cups, function(a, b)
			local aIncome, bIncome = cupIncome(a), cupIncome(b)
			return if aIncome == bIncome then a.xp > b.xp else aIncome > bIncome
		end)
		while #cafe.cups > State.RebirthKeepCount do
			table.remove(cafe.cups)
		end
		cafe.cash, cafe.speedLevel = 0, 1
		-- Measure the kept cups in isolation without advancing the real sim.
		local firstMinute = table.clone(cafe)
		firstMinute.cups = {}
		for _, cup in cafe.cups do
			table.insert(firstMinute.cups, table.clone(cup))
		end
		local after = accrue(firstMinute, nextTier.cashMultiplier, 60) / 60
		local minutes = elapsed / 60
		print(
			string.format(
				"%4d | %4d | %7.2f | %9.2f | %16d | %8d | %10.2f | %16.2f | %4d",
				tier.tier,
				nextTier.tier,
				minutes,
				speedCap,
				safeZone,
				highestRun,
				before,
				after,
				#cafe.cups
			)
		)
		if tier.tier == 0 then
			assert(safeZone >= 3 and highestRun >= 3, "Tier 0 must unlock and run zone 3 before rebirth")
		end
		if tier.tier <= 2 then
			assert(minutes >= 5 and minutes <= 15, "Early rebirth should take 5–15 minutes at tier " .. tier.tier)
		end
		if previousMinutes > 0 then
			local ratio = minutes / previousMinutes
			assert(ratio >= 0.8 and ratio <= 2.5, "Rebirth pacing jump at tier " .. tier.tier .. ": " .. ratio)
		end
		assert(
			#cafe.cups == 3 and before > 0 and after > 0 and after >= before * 0.4,
			"Rebirth lost too much income at tier " .. tier.tier
		)
		previousMinutes = minutes
	end
end

function persistence.verifyThrowRules()
	local Throw = loadService("BaristaThrow")
	local tune = Throw.tuning
	local props = make("Folder", "ThrowTemplates", nil)
	local markerTemplate = part("WarningMarker", props, 0, 0, 0)
	markerTemplate:SetAttribute("Art", true)
	local obstacleTemplate = make("Model", "ThrownObstacle", props)
	obstacleTemplate.PrimaryPart = part("Core", obstacleTemplate, 0, 0, 0)
	local decoration = part("Detail", obstacleTemplate, 0, 1, 0)
	decoration.Anchored = false
	decoration.CanCollide, decoration.CanTouch, decoration.CanQuery = true, true, true

	local active = make("Folder", "ThrowProps", nil)
	for zone = 1, 3 do
		expect(Throw.new(zone, props, active) == nil, "Zones 1–3 cannot create a throw")
	end
	local first, second = assert(Throw.new(4, props, active)), assert(Throw.new(5, nil, active))
	local slotA, slotB = Throw.newAttackSlot(), Throw.newAttackSlot()
	local carrier = { slot = Throw.newAttackSlot() }
	local rival = { slot = Throw.newAttackSlot() }
	local bounds = { minX = -72, maxX = 72, minZ = 0, maxZ = 880 }
	local walls = { { minZ = 538, maxZ = 543.5 } }
	local velocity = Vector3.new(0, 0, -30)
	local target = Vector3.new(0, 3, 606)
	local function start(throw, slot, attacks, pickupId, now, position, heading)
		return Throw.tryStart(
			throw,
			slot,
			attacks,
			pickupId,
			now,
			0,
			position + Vector3.new(0, 0, 18),
			position,
			heading or velocity,
			30,
			bounds,
			0,
			walls
		)
	end

	reject(start(first, slotA, carrier, "one", 2, Vector3.new(71, 3, 606)), "Marked area would clip a side wall")
	reject(start(first, slotA, carrier, "one", 2, Vector3.new(0, 3, 40)), "Carrier is within 40 studs of safety")
	reject(start(first, slotA, carrier, "one", 2, Vector3.new(0, 3, 75)), "Landing would be inside the safety buffer")
	reject(start(first, slotA, carrier, "one", 2, Vector3.new(0, 3, 582)), "Landing overlaps a full-width coin wall")
	reject(start(first, slotA, carrier, "one", 2, Vector3.new(0, 3, 548)), "Carrier is too close to a coin wall")
	expect(start(first, slotA, carrier, "one", 2, Vector3.new(67, 3, 606)), "A side-wall throw leaves an inward dodge")
	expect(first.marker:GetAttribute("Art") and first.obstacle:IsA("Model"), "Throw props clone the supplied assets")
	for _, visual in { first.marker, first.obstacle.Core, first.obstacle.Detail } do
		expect(
			visual.Anchored and not visual.CanCollide and not visual.CanTouch and not visual.CanQuery,
			"Every throw art part is inert"
		)
	end
	Throw.cancel(first, 3)
	expect(first.marker.Parent == nil and first.obstacle.Parent == nil, "Cancel hides both pooled props")
	reject(start(second, slotB, carrier, "one", 10, target), "A second Bobarista cannot throw at the same carry")
	reject(Throw.canAttack(slotA, rival.slot, "dash", 3.99), "Throw delays a dash by the same guard on a new target")
	reject(Throw.canAttack(slotB, carrier.slot, "dash", 3.99), "Throw delays another guard's dash on the same carrier")
	expect(Throw.canAttack(slotB, carrier.slot, "dash", 4), "The full one-second attack gap permits a dash")
	Throw.beginAttack(slotB, carrier.slot, "dash")
	reject(start(first, slotA, carrier, "two", 10, target), "A dash in progress blocks a different guard's throw")
	Throw.endAttack(slotB, 10)
	reject(start(second, slotB, rival, "rival", 10.99, target), "A finished dash delays a throw by the same guard")
	reject(start(first, slotA, carrier, "two", 10.99, target), "A finished dash delays another guard's throw")
	expect(start(second, slotB, carrier, "two", 11, target), "A new carry gets its own throw after the dash gap")
	expect(
		second.marker:GetAttribute("Fallback") and second.obstacle:GetAttribute("Fallback"),
		"Missing art has clear fallbacks"
	)
	local landing = second.pending.landing
	local impact = second.pending.impactAt
	local before, after = landing + Vector3.new(0, 2, 12), landing + Vector3.new(0, 2, -12)
	reject(Throw.advance(second, impact - 0.02, after, 0), "Crossing the mark during the warning cannot hit")
	reject(Throw.advance(second, impact - 0.01, before, 0), "The full warning remains safe")
	expect(
		second.marker.Parent == active
			and math.abs(second.marker.CFrame.Z - landing.Z) < 0.001
			and math.abs(second.marker.CFrame.Y - tune.markerY) < 0.001,
		"The marker keeps its landing position and height throughout the warning"
	)
	expect(Throw.advance(second, impact + 0.02, after, 0), "Sweep catches a carrier who crosses between samples")
	expect(
		second.pending == nil and second.marker.Parent == nil and second.obstacle.Parent == nil,
		"A hit clears the pooled props"
	)
	local reusable = first.marker
	expect(
		start(first, slotA, rival, "rival", 15, target) and first.marker == reusable,
		"A later throw reuses the same prop"
	)
	reject(Throw.advance(first, 15 + tune.warningSeconds, nil, 0), "No carry at impact cancels without a hit")
	expect(
		first.pending == nil and first.marker.Parent == nil and first.obstacle.Parent == nil,
		"Invalid target cleans up"
	)
	expect(start(first, slotA, rival, "later", 18, target), "A fresh carry can start another throw")
	landing, impact = first.pending.landing, first.pending.impactAt
	before, after = landing + Vector3.new(0, 2, 12), landing + Vector3.new(0, 2, -12)
	reject(Throw.advance(first, impact, before, 0), "A carrier outside the landing area stays at full speed")
	expect(
		first.marker.Parent == nil
			and first.obstacle.Parent == active
			and (first.obstacle:GetPivot().Position - landing).Magnitude < 0.001,
		"After the warning, the obstacle lands at the marked spot"
	)
	reject(Throw.advance(first, impact + 1, after, 0), "A sweep that reaches the mark after expiry misses")
	expect(first.pending == nil and first.obstacle.Parent == nil, "A missed obstacle expires")
	for _, throw in { first, second } do
		throw.marker:Destroy()
		throw.obstacle:Destroy()
	end
	active:Destroy()
	props:Destroy()
end

function persistence.verifySlowComposition()
	local tune = loadService("BaristaThrow").tuning
	local stateService = loadService("PlayerStateService")
	stateService.init(catalog, remotes.StateSync, remotes.Toast)
	local carrier = makePlayer(680)
	table.remove(players, assert(table.find(players, carrier)))
	local state = stateService.addPlayer(carrier)
	local humanoid = carrier.Character.Humanoid
	local event: string? = nil
	stateService.setEventProvider(function()
		return event, 0
	end)
	local cup = catalog.getBobasByZone(catalog.Zones[5].id)[1]
	state.carrying = { bobaId = cup.id, pickupId = "one", mutation = "Normal" }
	stateService.recalcStats(state)
	stateService.slowCarry(carrier, "one", tune.slowMultiplier, tune.slowSeconds)
	event = "WindyDay"
	stateService.applyAllWalkSpeeds()
	expect(
		math.abs(humanoid.WalkSpeed - state.walkSpeed * 1.2 * tune.slowMultiplier) < 0.001,
		"Event speed changes compose with a throw slow"
	)
	state.carrying = nil
	stateService.recalcStats(state)
	stateService.applyWalkSpeed(carrier)
	expect(
		math.abs(humanoid.WalkSpeed - state.walkSpeed * 1.2) < 0.001,
		"Ending the carry removes the slow immediately"
	)
	tick(tune.slowSeconds / 2)
	state.carrying = { bobaId = cup.id, pickupId = "two", mutation = "Gold" }
	stateService.recalcStats(state)
	stateService.applyWalkSpeed(carrier)
	expect(math.abs(humanoid.WalkSpeed - state.walkSpeed * 1.2) < 0.001, "The new carry starts at its own speed")
	stateService.slowCarry(carrier, "two", tune.slowMultiplier, tune.slowSeconds)
	tick(tune.slowSeconds / 2 + 0.001)
	expect(
		math.abs(humanoid.WalkSpeed - state.walkSpeed * 1.2 * tune.slowMultiplier) < 0.001,
		"The first carry's timer cannot clear a new slow"
	)
	event = nil
	stateService.applyAllWalkSpeeds()
	tick(tune.slowSeconds / 2)
	expect(math.abs(humanoid.WalkSpeed - state.walkSpeed) < 0.001, "Expiry restores the current event and carry speed")
	stateService.removePlayer(carrier)
end

function persistence.verifyDashRuntime()
	local Dash = loadService("BaristaDash")
	local Throw = loadService("BaristaThrow")
	local tune = Dash.tuning
	expect(tune.stumbleSeconds > tune.recoverySeconds, "Stumble lasts longer than normal recovery")
	local dashMap = make("Folder", "DashMap", nil)
	local dashRunway = make("Folder", "Runway", dashMap)
	local dashAssets = make("Folder", "DashAssets", nil)
	local templates = baristaAssets:Clone()
	templates.Parent = dashAssets
	local rig = templates[catalog.Zones[3].id]
	rig:SetAttribute("Fallback", nil)
	rig.PrimaryPart.AssemblyLinearVelocity = Vector3.zero
	make("Motor6D", "Waist", rig.PrimaryPart).C0 = CFrame.identity
	for index, entry in catalog.Zones do
		local zone = make("Folder", entry.id, dashRunway)
		local z = (index - 0.5) * 176
		part("Floor", zone, 0, -0.5, z).Size = Vector3.new(144, 1, 176)
		part("NestSpot", zone, 0, 0, z)
	end

	local carrier, rival = makePlayer(678), makePlayer(679)
	playerService.PlayerAdded:Fire(carrier)
	playerService.PlayerAdded:Fire(rival)
	tick(0)
	expect(State.isReady(carrier) and State.isReady(rival), "Dash test players finish loading")
	local function carry(who: any, index: number)
		local cup = catalog.getBobasByZone(catalog.Zones[index].id)[1]
		State.getState(who).carrying = { bobaId = cup.id, mutation = "Normal", pickupId = "dash-" .. who.UserId }
	end

	local function fixture(index: number)
		local signalForDash = signal()
		local fixtureClock, armed = clock, false
		local savedService = engine.RunService
		local savedPlayers = engine.Players
		engine.RunService = { Heartbeat = signalForDash }
		engine.Players = {
			GetPlayers = function()
				return { carrier, rival }
			end,
		}
		local testEnv = table.clone(env)
		testEnv.os = {
			clock = function()
				return fixtureClock
			end,
		}
		local state = setmetatable({
			getActiveEvent = function()
				return nil
			end,
		}, { __index = State })
		local chaseRunway = setmetatable({ recordChaseTime = function() end }, { __index = Runway })
		local spawned = make("Folder", "DashRuntime", nil)
		local swing = loadService("BaristaAIService", testEnv).init(
			catalog,
			state,
			chaseRunway,
			dashMap,
			dashAssets,
			spawned,
			function()
				local consumed = armed
				armed = false
				return consumed
			end
		)
		engine.RunService, engine.Players = savedService, savedPlayers
		local model = spawned[catalog.Zones[index].id]
		local home = model:GetPivot()
		local alert = model:FindFirstChild("DashAlert", true)
		local highlight = model:FindFirstChild("DashHighlight")
		local stumble = model:FindFirstChild("StumbleAlert", true)
		local f = {
			model = model,
			alert = alert,
			highlight = highlight,
			stumble = stumble,
			home = home,
			swing = swing,
			folder = spawned,
		}
		function f.step(seconds: number)
			fixtureClock += seconds
			signalForDash:Fire(seconds)
		end
		function f.now()
			return fixtureClock
		end
		function f.arm()
			armed = true
		end
		function f.place(position: Vector3, offset: Vector3)
			model:PivotTo(CFrame.new(position))
			movePlayer(carrier, position + offset)
		end
		function f.clear(label: string)
			expect(
				model:GetAttribute("DashState") == nil
					and model:GetAttribute("DashTargetUserId") == nil
					and not (alert and alert.Enabled)
					and not (highlight and highlight.Enabled)
					and not (stumble and stumble.Enabled),
				label
			)
			if index == 3 then
				expect(
					math.abs(model.PrimaryPart.Waist.C0.UpVector.Z + math.sin(tune.stumbleLean)) > 0.01,
					label .. " and the backward pose is cleared"
				)
			end
		end
		function f.windup()
			f.place(home.Position, Vector3.new(0, 0, -16))
			f.step(0.2)
			local began = f.now()
			for _ = 1, 16 do
				f.place(home.Position, Vector3.new(0, 0, -16))
				f.step(0.2)
				f.clear("Dash cannot start during the wake beat or first three active seconds")
			end
			f.place(home.Position, Vector3.new(0, 0, -16))
			f.step(0.201)
			local waited = f.now() - began
			expect(waited >= 3.4 - 1e-6 and waited <= 3.61, "First dash starts three active seconds after wake")
			expect(
				model:GetAttribute("DashState") == "windup"
					and model:GetAttribute("DashTargetUserId") == carrier.UserId
					and alert.Enabled
					and highlight.Enabled
					and not stumble.Enabled
					and alert.TextLabel.Text == "DASH!",
				"Windup shows the reused dash warning and highlight"
			)
		end
		function f.checkStumble()
			expect(
				model:GetAttribute("DashState") == "stumble"
					and model:GetAttribute("DashTargetUserId") == carrier.UserId
					and stumble.Enabled
					and stumble.TextLabel.Text == "STUMBLE!"
					and not alert.Enabled
					and not highlight.Enabled,
				"A dodged burst shows only the prebuilt stumble cue"
			)
			if index == 3 then
				expect(
					model.Humanoid.WalkSpeed == 0
						and math.abs(model.PrimaryPart.Waist.C0.UpVector.Z + math.sin(tune.stumbleLean)) < 0.001,
					"The stopped rig holds a backward stumble pose after the stride update"
				)
			end
		end
		function f.enterStumble()
			f.windup()
			f.step(tune.windupSeconds + 0.001)
			movePlayer(carrier, home.Position + Vector3.new(18, 0, -85))
			f.step(tune.burstSeconds + 0.001)
			f.checkStumble()
		end
		function f.beginThrow()
			local state = State.getState(carrier)
			State.recalcStats(state)
			State.applyWalkSpeed(carrier)
			carrier.Character.PrimaryPart.AssemblyLinearVelocity = Vector3.new(0, 0, -state.walkSpeed)
			for _ = 1, 10 do
				f.place(home.Position, Vector3.new(0, 0, -18))
				f.step(0.2)
				local marker = spawned:FindFirstChild("WarningMarker")
				if marker then
					return marker
				end
			end
			error("Expected a running late-zone carrier to draw a throw")
		end
		function f.destroy()
			spawned:Destroy()
		end

		carry(carrier, index)
		return f
	end

	for index = 1, 5 do
		local f = fixture(index)
		if index <= 2 then
			expect(f.alert == nil and f.highlight == nil and f.stumble == nil, "Zones 1–2 have no dash instances")
			for _ = 1, 40 do
				f.place(f.home.Position, Vector3.new(0, 0, -16))
				f.step(0.2)
				f.clear("A sustained chase in zones 1–2 never dashes")
			end
		else
			f.windup()
			local first = f.now()
			local baseSpeed = catalog.Zones[index].chaseSpeed
			local before = f.model:GetPivot().Position
			local midTarget = f.home.Position + Vector3.new(8, 0, -16)
			movePlayer(carrier, midTarget)
			f.step(0.4)
			local moved = f.model:GetPivot().Position - before
			if index == 3 then
				expect(
					f.model.Humanoid.WalkSpeed == 0
						and not f.model.Humanoid.AutoRotate
						and math.abs(f.model.PrimaryPart.Waist.C0.UpVector.Z + math.sin(tune.windupLean)) < 0.001,
					"Windup drives the rig directly and combines its lean with the stride pose"
				)
			end
			local tracked = (midTarget - before).Unit * (0.4 * tune.windupSpeed * baseSpeed)
			expect((moved - tracked).Magnitude < 0.001, "Windup slows the Bobarista and tracks a lateral move")
			expect(f.model:GetAttribute("DashState") == "windup", "Warning persists midway through windup")
			local endTarget = f.home.Position + Vector3.new(-10, 0, -19)
			movePlayer(carrier, endTarget)
			f.step(0.401)
			expect(
				f.model:GetAttribute("DashState") == "burst" and not f.alert.Enabled and not f.highlight.Enabled,
				"Burst begins after the telegraph"
			)
			before = f.model:GetPivot().Position
			local locked = (endTarget - before).Unit
			local burstElapsed = 0
			for _, x in { 30, -55 } do
				movePlayer(carrier, f.home.Position + Vector3.new(x, 0, -40))
				f.step(0.2)
				burstElapsed += 0.2
				local expected = before + locked * (burstElapsed * tune.burstSpeed * baseSpeed)
				expect(
					(f.model:GetPivot().Position - expected).Magnitude < 0.001,
					"Burst locks to the end-of-windup carrier position and ignores later lateral moves"
				)
			end
			f.step(tune.burstSeconds - burstElapsed + 0.001)
			f.checkStumble()
			before = f.model:GetPivot().Position
			f.step(tune.stumbleSeconds - 0.01)
			local stumbleDistance = (f.model:GetPivot().Position - before).Magnitude
			expect(
				f.model:GetAttribute("DashState") == "stumble"
					and math.abs(stumbleDistance - (tune.stumbleSeconds - 0.01) * tune.stumbleSpeed * baseSpeed)
						< 0.001,
				"Stumble advances at reduced speed while its cue remains visible"
			)
			local freshTarget = f.home.Position + Vector3.new(35, 0, -80)
			movePlayer(carrier, freshTarget)
			f.step(0.015)
			f.clear("Stumble expires and clears its cue")
			if index == 3 then
				expect(
					f.model.Humanoid.AutoRotate and math.abs(f.model.Humanoid.WalkSpeed - baseSpeed) < 0.001,
					"Stumble expiry restores the rig's movement controls"
				)
				expect(
					f.model.Humanoid:GetAttribute("MoveTarget") == freshTarget,
					"Stumble expiry between AI decisions immediately sends the rig toward the live carrier"
				)
			else
				local after = f.model:GetPivot().Position
				f.step(0.025)
				expect(
					(f.model:GetPivot().Position - freshTarget).Magnitude < (after - freshTarget).Magnitude,
					"Fallback keeps pursuing between AI decisions after stumble"
				)
			end
			while f.now() + 0.2 < first + tune.cooldown do
				f.place(f.home.Position, Vector3.new(0, 0, -16))
				f.step(0.2)
				f.clear("A new dash is suppressed for the cooldown")
			end
			f.place(f.home.Position, Vector3.new(0, 0, -16))
			f.step(0.21)
			expect(f.model:GetAttribute("DashState") == "windup" and f.alert.Enabled, "Cooldown allows a new dash")
			f.step(tune.windupSeconds + 0.001)
			movePlayer(carrier, f.home.Position + Vector3.new(0, 0, -85))
			f.step(tune.burstSeconds + 0.001)
			expect(
				f.model:GetAttribute("DashState") == "recovery" and not f.stumble.Enabled,
				"A straight carrier triggers short recovery"
			)
			before = f.model:GetPivot().Position
			f.step(tune.recoverySeconds - 0.01)
			expect(
				f.model:GetAttribute("DashState") == "recovery" and f.model:GetPivot().Position == before,
				"Short recovery holds position"
			)
			freshTarget = f.home.Position + Vector3.new(10, 0, -85)
			movePlayer(carrier, freshTarget)
			f.step(0.015)
			f.clear("Short recovery expires")
			if index == 3 then
				expect(
					f.model.Humanoid:GetAttribute("MoveTarget") == freshTarget,
					"Recovery expiry between AI decisions immediately sends the rig toward the live carrier"
				)
			else
				local expected = before + (freshTarget - before).Unit * (0.005 * baseSpeed)
				expect(
					(f.model:GetPivot().Position - expected).Magnitude < 0.001,
					"Fallback resumes toward the live carrier on the recovery-expiry heartbeat"
				)
			end
			expect(
				f.model:FindFirstChild("DashAlert", true) == f.alert
					and f.model:FindFirstChild("StumbleAlert", true) == f.stumble,
				"Dash and stumble cues reuse the spawn instances"
			)
		end
		f.destroy()
	end

	do
		local f = fixture(3)
		for _ = 1, 20 do
			f.place(f.home.Position, Vector3.new(0, 0, -tune.maxDistance - 10))
			f.step(0.2)
		end
		f.clear("A target beyond the range band cannot start a dash")
		f.place(f.home.Position, Vector3.new(0, 0, -7))
		f.step(0.2)
		f.clear("A target inside the minimum distance cannot start a dash")
		f.place(Vector3.new(0, 0, 54), Vector3.new(0, 0, -16))
		f.step(0.2)
		f.clear("A target within the safe-zone buffer cannot start a dash")
		f.place(Vector3.new(0, 0, 38), Vector3.new(0, 0, 16))
		f.step(0.2)
		f.clear("A Bobarista within the safe-zone buffer cannot start a dash")
		f.place(Vector3.new(49, 0, 440), Vector3.new(17, 0, 0))
		f.step(0.2)
		expect(f.model:GetAttribute("DashState") == "windup", "Dashes use the 144-stud floor width")
		f.step(0.801)
		movePlayer(carrier, Vector3.new(55, 0, 452))
		f.step(0.6)
		expect(
			math.abs(f.model:GetPivot().Position.X - (72 - tune.edgeInset)) < 0.001
				and f.model:GetAttribute("DashState") == "stumble",
			"A wall-bound burst stops at the floor edge inset"
		)
		f.destroy()
	end

	for _, edge in
		{
			{ startZ = 60, targetZ = 44, minMaxZ = tune.safeBuffer },
			{ startZ = 860, targetZ = 876, minMaxZ = 880 - tune.edgeInset },
		}
	do
		local f = fixture(3)
		for _ = 1, 20 do
			f.place(f.home.Position, Vector3.new(0, 0, -tune.maxDistance - 10))
			f.step(0.2)
		end
		f.place(Vector3.new(0, 0, edge.startZ), Vector3.new(0, 0, edge.targetZ - edge.startZ))
		f.step(0.2)
		expect(f.model:GetAttribute("DashState") == "windup", "A legal dash can aim toward a runway boundary")
		f.step(0.801)
		movePlayer(carrier, Vector3.new(15, 0, edge.startZ))
		f.step(0.6)
		expect(
			math.abs(f.model:GetPivot().Position.Z - edge.minMaxZ) < 0.001
				and f.model:GetAttribute("DashState") == "stumble",
			"A dodged burst clips to the safe buffer or runway end and stumbles"
		)
		f.destroy()
	end

	do
		local f = fixture(3)
		f.windup()
		f.step(tune.windupSeconds + 0.001)
		local start = f.model:GetPivot().Position
		local burstStep = 0.3
		local segmentLength = tune.burstSpeed * catalog.Zones[3].chaseSpeed * burstStep
		local offset = Vector3.new(0, 0, -segmentLength / 2)
		expect(offset.Magnitude > 5, "Both ends of the burst sample miss a point contact")
		movePlayer(carrier, start + offset)
		f.step(burstStep)
		expect(
			State.getState(carrier).carrying == nil and carrier.Character.Humanoid.PlatformStand,
			"Swept burst contact drops the Boba and applies the existing bonk"
		)
		f.clear("A swept bonk cancels the burst")
		f.destroy()
	end

	for _, reason in { "stun", "trap" } do
		local f = fixture(3)
		f.enterStumble()
		if reason == "stun" then
			expect(f.swing(f.model:GetPivot().Position, 1, f.now()) == "stunned", "Bat cancels a stumble")
			f.clear("Stun clears the dash visuals immediately")
			local stoppedAt = f.model:GetPivot().Position
			f.step(0.05)
			expect(
				f.model.PrimaryPart.Anchored
					and f.model.Humanoid:GetAttribute("MoveTarget") == stoppedAt
					and f.model:GetPivot().Position == stoppedAt,
				"A stunned rig stays stopped between AI decisions"
			)
		else
			f.arm()
			f.step(0.05)
			f.clear("Trap clears the dash visuals on the next heartbeat")
			expect(
				f.model.Humanoid:GetAttribute("MoveTarget") == f.model:GetPivot().Position
					and f.model.Humanoid.WalkSpeed == 0
					and f.model.PrimaryPart.Anchored,
				"A trap cancellation stops the rig between AI decisions"
			)
		end

		local chaseOffset = Vector3.new(0, 0, -16)
		for _ = 2, tune.maxDashesPerChase do
			f.place(f.home.Position, chaseOffset)
			f.step(tune.cooldown + 0.2)
			expect(f.model:GetAttribute("DashState") == "windup", "The same chase can spend its remaining dash")
			f.step(tune.windupSeconds + 0.001)
			movePlayer(carrier, f.home.Position + Vector3.new(0, 0, -85))
			f.step(tune.burstSeconds + 0.001)
			f.step(tune.recoverySeconds + 0.001)
			f.clear("The final dash recovers")
		end
		f.place(f.home.Position, chaseOffset)
		f.step(tune.cooldown + 0.2)
		f.clear(reason .. " did not refund the canceled dash after cooldown")

		if reason == "stun" then
			local activeCarry = State.getState(carrier).carrying
			activeCarry.pickupId ..= "-new"
		else
			movePlayer(carrier, Vector3.zero)
			f.step(0.2)
			f.clear("Entering safety ends the capped chase")
			f.place(f.home.Position, chaseOffset)
		end
		f.step(0.2)
		f.clear("A fresh chase starts with its first-dash delay")
		f.place(f.home.Position, chaseOffset)
		f.step(tune.firstDelay + 0.6)
		expect(f.model:GetAttribute("DashState") == "windup", reason .. " case resets the cap on the next chase")
		f.destroy()
	end

	do
		local f = fixture(4)
		local state = State.getState(carrier)
		local tuneThrow = Throw.tuning
		local marker = f.beginThrow()
		local landing = marker.CFrame.Position
		carry(rival, 1)
		State.recalcStats(State.getState(rival))
		State.applyWalkSpeed(rival)
		movePlayer(rival, landing)
		local rivalSpeed = rival.Character.Humanoid.WalkSpeed
		local baseSpeed = state.walkSpeed
		local humanoid = carrier.Character.Humanoid
		local eventMultiplier = persistence.eventCatalog.getWalkSpeedMultiplier(State.getActiveEvent())
		movePlayer(carrier, landing + Vector3.new(0, 2, 12))
		f.step(tuneThrow.warningSeconds - 0.01)
		expect(marker.Parent == f.folder, "The server keeps the warning visible until impact")
		movePlayer(carrier, landing + Vector3.new(0, 2, -12))
		f.step(0.03)
		expect(
			f.folder:FindFirstChild("ThrownObstacle") == nil
				and marker.Parent == nil
				and state.carrying ~= nil
				and state.walkSpeed == baseSpeed
				and math.abs(humanoid.WalkSpeed - baseSpeed * eventMultiplier * tuneThrow.slowMultiplier) < 0.001
				and rival.Character.Humanoid.WalkSpeed == rivalSpeed
				and State.getState(rival).carrying ~= nil,
			"Server sweep slows only the intended carrier, keeps both Bobas held and preserves validation speed"
		)
		state.speedLevel, state.equippedShoe = 3, "GalaxyKicks"
		State.recalcStats(state)
		State.applyWalkSpeed(carrier)
		expect(
			math.abs(humanoid.WalkSpeed - state.walkSpeed * eventMultiplier * tuneThrow.slowMultiplier) < 0.001,
			"Changing speed level and shoes during a hit recomputes the slowed speed"
		)
		tick(tuneThrow.slowSeconds - 0.001)
		expect(
			math.abs(humanoid.WalkSpeed - state.walkSpeed * eventMultiplier * tuneThrow.slowMultiplier) < 0.001,
			"Slow holds for the tuned duration"
		)
		tick(0.002)
		eventMultiplier = persistence.eventCatalog.getWalkSpeedMultiplier(State.getActiveEvent())
		expect(
			math.abs(humanoid.WalkSpeed - state.walkSpeed * eventMultiplier) < 0.001,
			"Expiry restores speed with the current shoes, level, carry and event"
		)
		state.speedLevel, state.equippedShoe = 1, nil
		State.getState(rival).carrying = nil
		local nextZone = catalog.Zones[5].id
		local nextGuard = f.folder[nextZone]
		local nextHome = nextGuard:GetPivot()
		local nextCup = catalog.getBobasByZone(nextZone)[1]
		state.carrying.bobaId = nextCup.id
		State.recalcStats(state)
		local function runPastNextGuard()
			for _ = 1, 11 do
				nextGuard:PivotTo(nextHome)
				movePlayer(carrier, nextHome.Position + Vector3.new(0, 0, -18))
				f.step(0.2)
				if f.folder:FindFirstChild("WarningMarker") then
					return true
				end
			end
			return false
		end
		reject(runPastNextGuard(), "Another late-zone guard respects the same carry's spent throw")
		state.carrying = { bobaId = nextCup.id, pickupId = "next-carry", mutation = "Normal" }
		expect(runPastNextGuard(), "Another late-zone guard can throw on the next carry")
		movePlayer(carrier, Vector3.zero)
		f.step(0.05)
		f.destroy()
	end

	for _, reason in { "trap", "stun", "target change", "chase end", "bonk", "drop", "death" } do
		local f = fixture(5)
		f.beginThrow()
		if reason == "trap" then
			f.arm()
		elseif reason == "stun" then
			expect(f.swing(f.model:GetPivot().Position, 1, f.now()) == "stunned", "Swing stuns a throwing guard")
			expect(f.folder:FindFirstChild("WarningMarker") == nil, "Stun cancels immediately")
		elseif reason == "target change" then
			carry(rival, 5)
			movePlayer(rival, f.model:GetPivot().Position + Vector3.new(0, 0, -8))
			f.step(0.2)
			State.getState(rival).carrying = nil
		elseif reason == "chase end" then
			movePlayer(carrier, Vector3.zero)
		elseif reason == "bonk" then
			movePlayer(carrier, f.model:GetPivot().Position)
			f.step(0.2)
			expect(State.getState(carrier).carrying == nil, "Contact can still bonk while a throw is pending")
		elseif reason == "drop" then
			expect(Runway.dropCarriedBoba(carrier, "manual"), "Drop ends the pending throw's carry")
		elseif reason == "death" then
			carrier.Character.Humanoid.Health = 0
		end
		f.step(0.05)
		expect(
			f.folder:FindFirstChild("WarningMarker") == nil and f.folder:FindFirstChild("ThrownObstacle") == nil,
			reason .. " cancels the pending throw and clears both visuals"
		)
		carrier.Character.Humanoid.Health = 100
		carrier.Character.PrimaryPart.AssemblyLinearVelocity = Vector3.zero
		f.destroy()
	end

	for _, reason in { "target change", "chase end", "bonk", "drop", "deposit", "death", "leave" } do
		local f = fixture(3)
		if reason == "death" then
			tick(1.6)
			local live = State.getState(carrier)
			live.carrying, live.unlockedZone = nil, 3
			local pickup = pickupInZone(nil, catalog.Zones[3].id)
			movePlayer(carrier, pickup:GetPivot().Position + Vector3.new(0, 2, 0))
			persistence.grabPickup(carrier, pickup)
			expect(live.carrying ~= nil, "The death case uses a grabbed Boba with a carried visual")
		end
		f.enterStumble()
		local throwFixture
		if reason == "deposit" or reason == "leave" then
			throwFixture = fixture(4)
			throwFixture.beginThrow()
		end
		if reason == "target change" then
			carry(rival, 3)
			movePlayer(rival, f.model:GetPivot().Position + Vector3.new(0, 0, -13))
			f.step(0.2)
			f.clear("Switching to a nearer carrier cancels the old dash")
			f.model:PivotTo(f.home)
			movePlayer(rival, f.home.Position + Vector3.new(0, 0, -16))
			movePlayer(carrier, Vector3.zero)
			f.step(tune.cooldown + 0.2)
			expect(
				f.model:GetAttribute("DashState") == "windup"
					and f.model:GetAttribute("DashTargetUserId") == rival.UserId,
				"A dash against the new carrier publishes the new UserId"
			)
			State.getState(rival).carrying = nil
		elseif reason == "chase end" then
			movePlayer(carrier, Vector3.new(0, 0, 0))
		elseif reason == "bonk" then
			movePlayer(carrier, f.model:GetPivot().Position)
			f.step(0.2)
			expect(
				State.getState(carrier).carrying == nil and carrier.Character.Humanoid.PlatformStand,
				"Contact during a stumble drops the Boba and applies the existing bonk"
			)
		elseif reason == "drop" then
			remotes.DropBoba.OnServerEvent:Fire(carrier)
		elseif reason == "deposit" then
			local base = bases[updates[carrier].baseId]
			movePlayer(carrier, base.CollectZone.Position)
			remotes.DepositBoba.OnServerEvent:Fire(carrier, 1)
			expect(#State.getState(carrier).pedestals == 1, "The test carrier successfully deposits")
		elseif reason == "death" then
			carrier.Character.Humanoid.Health = 0
			carrier.Character.Humanoid.Died:Fire()
		elseif reason == "leave" then
			playerService.PlayerRemoving:Fire(carrier)
		end

		f.step(0.05)
		f.clear(reason .. " clears DashState and all dash cues")
		if
			reason == "chase end"
			or reason == "drop"
			or reason == "deposit"
			or reason == "death"
			or reason == "leave"
		then
			expect(
				f.model.Humanoid:GetAttribute("MoveTarget") == f.model:GetPivot().Position,
				reason .. " leaves the rig stopped between AI decisions"
			)
		end
		if reason == "drop" or reason == "deposit" or reason == "death" then
			expect(State.getState(carrier).carrying == nil, reason .. " really ends the carry")
		end
		if reason == "death" then
			carrier.Character.Humanoid.Health = 100
		end
		if throwFixture then
			throwFixture.step(0.05)
			expect(
				throwFixture.folder:FindFirstChild("WarningMarker") == nil
					and throwFixture.folder:FindFirstChild("ThrownObstacle") == nil,
				reason .. " clears the warning and obstacle on the next Heartbeat"
			)
			carrier.Character.PrimaryPart.AssemblyLinearVelocity = Vector3.zero
			throwFixture.destroy()
		end
		f.destroy()
	end
	playerService.PlayerRemoving:Fire(rival)
	table.remove(players, assert(table.find(players, carrier)))
	table.remove(players, assert(table.find(players, rival)))
	dashMap:Destroy()
	dashAssets:Destroy()
end

persistence.verifyThrowRules()
persistence.verifySlowComposition()
persistence.verifyDashRuntime()
persistence.verify()

local baristaSource = fs.readFile("src/server/BaristaAIService.luau")
local heartbeatStart = assert(string.find(baristaSource, "Heartbeat:Connect", 1, true))
reject(string.find(baristaSource, "Instance.new", heartbeatStart, true), "Barista steps never create Instances")

assert(rejected >= 98, "Expected at least 98 negative cases")
print(string.format("Verified %d Luau files, %d passing cases, and %d negative cases", compiled, passed, rejected))
print("gameplay_check: OK")
