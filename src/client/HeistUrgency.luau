--!strict

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.UITheme)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local HeistUrgency = {}
local RENDER_STEP = "HeistUrgency"
local PROXIMITY_RANGE = 50
local WARNING_RANGE = 45
local SHAKE_RANGE = 40
local BONK_FLASH_DURATION = 0.35
local BONK_SHAKE_DURATION = 0.38
local RECENT_CARRY_WINDOW = 0.75
local DROP_DEBOUNCE = 0.3
local DARK_RED = Color3.fromRGB(112, 8, 31)
local CRIMSON = Color3.fromRGB(217, 18, 53)
local CHASE_RED = Color3.fromRGB(235, 40, 40)
local DASH_WARNINGS: { [string]: { priority: number, text: string } } = {
	windup = { priority = 3, text = "DASH! MOVE SIDEWAYS" },
	burst = { priority = 2, text = "DASH!" },
	stumble = { priority = 1, text = "DODGED!" },
}

local function disconnectAll(connections: { RBXScriptConnection })
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
end

function HeistUrgency.getSafeZoneZ(): number
	local map = Workspace:FindFirstChild("Map")
	local safeZone = map and map:FindFirstChild("SafeZone")
	local line = safeZone and safeZone:FindFirstChild("SafeZoneLine")
	if line then
		local boundary = line:GetAttribute("SafeZoneZ")
		if typeof(boundary) == "number" then
			return boundary
		end
		if line:IsA("BasePart") then
			return line.Position.Z
		end
	end
	return 0
end

local function nearestBaristaDistance(position: Vector3): number
	local runtime = Workspace:FindFirstChild("Runtime")
	local baristas = runtime and runtime:FindFirstChild("ActiveBaristas")
	local nearest = math.huge
	if baristas then
		for _, barista in baristas:GetChildren() do
			local point = if barista:IsA("Model")
				then barista:GetPivot().Position
				elseif barista:IsA("BasePart") then barista.Position
				else nil
			if point then
				nearest = math.min(nearest, (point - position).Magnitude)
			end
		end
	end
	return nearest
end

local function makeEdge(gui: ScreenGui, side: string, x: number, y: number, size: UDim2, rotation: number): Frame
	local edge = Instance.new("Frame")
	edge.Name = "UrgencyEdge" .. side
	edge.Size = size
	edge.Position = UDim2.fromScale(x, y)
	edge.BorderSizePixel = 0
	edge.BackgroundTransparency = 1
	edge.Visible = false
	edge.Active = false
	edge.Parent = gui

	local gradient = Instance.new("UIGradient")
	gradient.Rotation = rotation
	gradient.Transparency = NumberSequence.new(0, 1)
	gradient.Parent = edge
	return edge
end

local function styleChaseText(label: TextLabel, maxSize: number, thickness: number): (UIStroke, UITextSizeConstraint)
	label.TextColor3 = CHASE_RED
	label.TextStrokeTransparency = 1
	label.BorderSizePixel = 0
	local limit = Theme.fitText(label, maxSize)

	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Color = Theme.Palette.outline
	stroke.Thickness = thickness
	stroke.Parent = label
	return stroke, limit
end

function HeistUrgency.start(setChaseClearance: (number) -> ())
	local player = Players.LocalPlayer
	local gui = Instance.new("ScreenGui")
	gui.Name = "HeistUrgency"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.ClipToDeviceSafeArea = false
	gui.DisplayOrder = -1
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	gui.Parent = player:WaitForChild("PlayerGui")

	local edges = {
		makeEdge(gui, "Top", 0, 0, UDim2.fromScale(1, 0.14), 90),
		makeEdge(gui, "Bottom", 0, 0.86, UDim2.fromScale(1, 0.14), 270),
		makeEdge(gui, "Left", 0, 0, UDim2.fromScale(0.14, 1), 0),
		makeEdge(gui, "Right", 0.86, 0, UDim2.fromScale(0.14, 1), 180),
	}

	local banner = Theme.label(gui, "RUN!!", 64)
	banner.Name = "RunBanner"
	banner.AnchorPoint = Vector2.new(0.5, 0)
	banner.TextXAlignment = Enum.TextXAlignment.Center
	banner.Visible = false
	banner.Active = false
	local bannerStroke, bannerLimit = styleChaseText(banner, 64, 4)

	local badge = Theme.label(banner, "", 24)
	badge.Name = "BaristaWarning"
	badge.AnchorPoint = Vector2.new(0.5, 0)
	badge.TextXAlignment = Enum.TextXAlignment.Center
	badge.Position = UDim2.new(0.5, 0, 1, 6)
	badge.Visible = false
	badge.Active = false
	local badgeStroke, badgeLimit = styleChaseText(badge, 24, 3)

	local controls = Instance.new("ScreenGui")
	controls.Name = "HeistControls"
	controls.ResetOnSpawn = false
	controls.DisplayOrder = gui.DisplayOrder
	controls.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	controls.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	controls.Parent = gui.Parent
	local drop = Theme.button(controls, "Drop", Theme.Palette.red, 24)
	drop.Name = "DropBoba"
	drop.Font = Enum.Font.GothamBlack
	drop.AnchorPoint = Vector2.new(0.5, 1)
	local strokeScale = 1
	local function layoutControls()
		local size = controls.AbsoluteSize
		local topLeft, bottomRight = GuiService:GetGuiInset()
		-- Reconstruct the core UI width to select the same layout as the HUD.
		local width = math.min(size.X, gui.AbsoluteSize.X - topLeft.X - bottomRight.X)
		local portrait = width < Theme.PhoneWidth
		local phone = Theme.isPhone(Vector2.new(width, size.Y - topLeft.Y))
		local runWidth = if portrait then 180 elseif phone then 160 else 224
		local badgeWidth = if portrait then 290 elseif phone then 272 else 336
		local centeredWidth = math.max(1, gui.AbsoluteSize.X - 2 * math.max(topLeft.X, bottomRight.X) - 12)
		banner.Size =
			UDim2.fromOffset(math.min(runWidth, centeredWidth), if portrait then 57 elseif phone then 51 else 68)
		badge.Size =
			UDim2.fromOffset(math.min(badgeWidth, centeredWidth), if portrait then 34 elseif phone then 32 else 38)
		bannerLimit.MaxTextSize = if portrait then 52 elseif phone then 48 else 64
		badgeLimit.MaxTextSize = if portrait then 22 elseif phone then 21 else 24
		strokeScale = bannerLimit.MaxTextSize / 64
		bannerStroke.Thickness = 4 * strokeScale
		badgeStroke.Thickness = if phone then 2.75 else 3
		local rise = Theme.BackpackZone.height
		if UserInputService.TouchEnabled then
			rise = if portrait then Theme.ThumbstickZone.portraitHeight + 8 else rise + 3
		end
		drop.Position = UDim2.new(0.5, 0, 1, -rise)
		drop.Size = if UserInputService.TouchEnabled
			then UDim2.fromOffset(104, Theme.MinTouchTarget)
			else UDim2.fromOffset(124, 46)
	end
	local connections = {
		controls:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutControls),
		gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutControls),
		GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(layoutControls),
	}
	layoutControls()
	drop.Active = true
	drop.Visible = false

	local clearance = 0
	local carrying = false
	local lastDropAt = -math.huge
	local carryClearedAt = -math.huge
	local bonkedAt = -math.huge
	local shakeEnabled = player:GetAttribute("CameraShakeEnabled") ~= false
	local camera: Camera? = nil
	local baseFov: number? = nil
	local unshakenCFrame: CFrame? = nil
	local shakenCFrame: CFrame? = nil

	local dashWarning: string? = nil
	local dashWarningSuppressed = false
	local models: { [Instance]: { RBXScriptConnection } } = {}
	local runtime: Instance? = nil
	local baristas: Instance? = nil
	local runtimeConnections: { RBXScriptConnection } = {}
	local folderConnections: { RBXScriptConnection } = {}

	local function refreshDashWarning()
		local priority = 0
		dashWarning = nil
		for model in models do
			local target = model:GetAttribute("DashTargetUserId")
			local state = model:GetAttribute("DashState")
			local warning = if typeof(state) == "string" then DASH_WARNINGS[state] else nil
			if target == player.UserId and warning and warning.priority > priority then
				priority = warning.priority
				dashWarning = warning.text
			end
		end
	end

	local function watchModel(model: Instance)
		if model:IsA("Model") and not models[model] then
			models[model] = {
				model:GetAttributeChangedSignal("DashState"):Connect(refreshDashWarning),
				model:GetAttributeChangedSignal("DashTargetUserId"):Connect(refreshDashWarning),
			}
		end
	end

	local function clearBaristas()
		disconnectAll(folderConnections)
		for _, modelConnections in models do
			disconnectAll(modelConnections)
		end
		table.clear(models)
		dashWarning = nil
	end

	local function syncBaristas()
		local folder = runtime and runtime:FindFirstChild("ActiveBaristas")
		if folder == baristas then
			return
		end
		clearBaristas()
		baristas = folder
		if folder then
			folderConnections = {
				folder.ChildAdded:Connect(function(model)
					watchModel(model)
					refreshDashWarning()
				end),
				folder.ChildRemoved:Connect(function(model)
					if models[model] then
						disconnectAll(models[model])
						models[model] = nil
						refreshDashWarning()
					end
				end),
			}
			for _, model in folder:GetChildren() do
				watchModel(model)
			end
			refreshDashWarning()
		end
	end

	local function syncRuntime()
		local current = Workspace:FindFirstChild("Runtime")
		if current == runtime then
			return
		end
		disconnectAll(runtimeConnections)
		runtime = current
		if current then
			runtimeConnections = {
				current.ChildAdded:Connect(syncBaristas),
				current.ChildRemoved:Connect(syncBaristas),
			}
		end
		syncBaristas()
	end

	table.insert(
		connections,
		Workspace.ChildAdded:Connect(function(child)
			if child.Name == "Runtime" then
				syncRuntime()
			end
		end)
	)
	table.insert(
		connections,
		Workspace.ChildRemoved:Connect(function(child)
			if child == runtime then
				syncRuntime()
			end
		end)
	)
	syncRuntime()

	local function clearShake(current: Camera?)
		-- Clear our previous offset if the camera controller has left that pose in place.
		if current and unshakenCFrame and current.CFrame == shakenCFrame then
			current.CFrame = unshakenCFrame
		end
		unshakenCFrame = nil
		shakenCFrame = nil
	end

	local function restoreFov(current: Camera?)
		if current and baseFov then
			current.FieldOfView = baseFov
		end
		baseFov = nil
	end

	local function setShakeEnabled(enabled: boolean)
		shakeEnabled = enabled
		if not enabled then
			clearShake(camera)
		end
	end

	local shakeChanged = player:GetAttributeChangedSignal("CameraShakeEnabled"):Connect(function()
		setShakeEnabled(player:GetAttribute("CameraShakeEnabled") ~= false)
	end)
	local dropActivated = drop.Activated:Connect(function()
		local now = os.clock()
		if not carrying or now - lastDropAt < DROP_DEBOUNCE then
			return
		end
		lastDropAt = now
		local dropRemote = Remotes.getRemote("DropBoba")
		if carrying and dropRemote:IsA("RemoteEvent") then
			dropRemote:FireServer()
		end
	end)

	local function render(dt: number)
		local now = os.clock()
		local current = Workspace.CurrentCamera
		clearShake(camera)
		if current ~= camera then
			restoreFov(camera)
			camera = current
		end

		local character = player.Character
		local humanoid = if carrying and character then character:FindFirstChildWhichIsA("Humanoid") else nil
		local alive = not humanoid or humanoid.Health > 0
		local root = if carrying and character and alive then character:FindFirstChild("HumanoidRootPart") else nil
		local position = if root and root:IsA("BasePart") then root.Position else nil
		local active = position ~= nil and position.Z > HeistUrgency.getSafeZoneZ()
		if position and not active then
			bonkedAt = -math.huge
		end
		local bonkAge = now - bonkedAt
		local flash = bonkAge < BONK_FLASH_DURATION
		local distance = if active and position then nearestBaristaDistance(position) else math.huge
		local proximity = math.clamp(1 - distance / PROXIMITY_RANGE, 0, 1)
		local pulse = (math.sin(now * 6) + 1) / 2
		local tint = DARK_RED:Lerp(CRIMSON, 0.35 + 0.45 * proximity + 0.2 * pulse)
		local transparency = if flash then 0.20 elseif active then 0.45 - 0.06 * pulse - 0.21 * proximity else 1
		for _, edge in edges do
			edge.Visible = active or flash
			edge.BackgroundTransparency = transparency
			edge.BackgroundColor3 = if flash then CRIMSON else tint
		end
		banner.Visible = active
		local warning = if active and not dashWarningSuppressed then dashWarning else nil
		badge.Visible = active and (warning ~= nil or distance <= WARNING_RANGE)
		local nextClearance = 0
		if active then
			local inset = GuiService:GetGuiInset()
			local top = 12
			banner.Position = UDim2.new(0.5, 0, 0, inset.Y + top)
			bannerStroke.Thickness = (4 + 0.8 * pulse) * strokeScale
			nextClearance = top + banner.Size.Y.Offset
			if badge.Visible then
				if warning then
					badge.Text = warning
				else
					badge.Text = string.format("BOBARISTA CHASING! %dm", math.max(1, math.floor(distance + 0.5)))
				end
				nextClearance += badge.Position.Y.Offset + badge.Size.Y.Offset
			end
			nextClearance += 6
		end
		if not badge.Visible then
			badge.Text = ""
		end
		if clearance ~= nextClearance then
			clearance = nextClearance
			setChaseClearance(clearance)
		end

		if not current then
			return
		end
		if active and not baseFov then
			local initialFov = current.FieldOfView
			baseFov = initialFov
			current.FieldOfView = math.min(120, initialFov + 8)
		end
		local base = baseFov
		if base then
			local target = if active then math.min(120, base + 8 + 8 * proximity) else base
			local nextFov = current.FieldOfView + (target - current.FieldOfView) * (1 - math.exp(-10 * dt))
			if not active and math.abs(nextFov - base) < 0.02 then
				restoreFov(current)
			else
				current.FieldOfView = nextFov
			end
		end

		if not shakeEnabled then
			return
		end
		local shake = 0
		if bonkAge < BONK_SHAKE_DURATION then
			shake = 0.45 * (1 - bonkAge / BONK_SHAKE_DURATION)
		elseif active then
			local phase = now % 1.1
			local lub = math.max(0, 1 - math.abs(phase - 0.12) / 0.1)
			local dub = math.max(0, 1 - math.abs(phase - 0.33) / 0.09)
			local heartbeat = 0.05 * lub ^ 2 + 0.03 * dub ^ 2
			local micro = math.clamp(1 - distance / SHAKE_RANGE, 0, 1) * 0.18
			shake = math.max(heartbeat, micro)
		end
		if shake > 0 then
			local pose = current.CFrame
			unshakenCFrame = pose
			current.CFrame = pose
				* CFrame.new(shake * math.sin(now * 51), shake * math.cos(now * 51), 0)
				* CFrame.Angles(0, 0, shake * 0.07 * math.sin(now * 46))
			shakenCFrame = current.CFrame
		end
	end
	local function suppressDashWarning()
		dashWarningSuppressed = true
		render(0)
	end
	table.insert(connections, player.CharacterRemoving:Connect(suppressDashWarning))
	table.insert(connections, player.CharacterAdded:Connect(suppressDashWarning))
	RunService:BindToRenderStep(RENDER_STEP, Enum.RenderPriority.Camera.Value + 1, render)

	return {
		update = function(snapshot: Theme.Snapshot)
			if carrying ~= snapshot.carrying then
				if not snapshot.carrying then
					carryClearedAt = os.clock()
				end
				carrying = snapshot.carrying
				drop.Visible = carrying
			elseif not dashWarningSuppressed then
				return
			end
			dashWarningSuppressed = false
			render(0)
		end,
		onToast = function(message: string, _kind: string?)
			local now = os.clock()
			if
				(carrying or now - carryClearedAt <= RECENT_CARRY_WINDOW)
				and (
					message == "An Angry Bobarista knocked your Boba loose!"
					or message == "A straw bat knocked your Boba loose!"
				)
			then
				bonkedAt = now
				carryClearedAt = -math.huge
				render(0)
			end
		end,
		setShakeEnabled = setShakeEnabled,
		destroy = function()
			carrying = false
			dropActivated:Disconnect()
			shakeChanged:Disconnect()
			RunService:UnbindFromRenderStep(RENDER_STEP)
			clearShake(camera)
			restoreFov(camera)
			setChaseClearance(0)
			disconnectAll(connections)
			disconnectAll(runtimeConnections)
			clearBaristas()
			controls:Destroy()
			gui:Destroy()
		end,
	}
end

return HeistUrgency
