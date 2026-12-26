--!strict

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.UITheme)

local HeistUrgency = {}
local RENDER_STEP = "HeistUrgency"
local PROXIMITY_RANGE = 45
local WARNING_RANGE = 35
local SHAKE_RANGE = 25
local BONK_DURATION = 0.4
local RECENT_CARRY_WINDOW = 0.75
local AMBER = Color3.fromRGB(240, 137, 44)
local CRIMSON = Color3.fromRGB(184, 22, 52)

local function getSafeZoneZ(): number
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

function HeistUrgency.start()
	local player = Players.LocalPlayer
	local gui = Instance.new("ScreenGui")
	gui.Name = "HeistUrgency"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.DisplayOrder = -1
	gui.Parent = player:WaitForChild("PlayerGui")

	local edges = {
		makeEdge(gui, "Top", 0, 0, UDim2.fromScale(1, 0.1), 90),
		makeEdge(gui, "Bottom", 0, 0.9, UDim2.fromScale(1, 0.1), 270),
		makeEdge(gui, "Left", 0, 0, UDim2.fromScale(0.1, 1), 0),
		makeEdge(gui, "Right", 0.9, 0, UDim2.fromScale(0.1, 1), 180),
	}

	local warning = Theme.label(gui, "BARISTA INCOMING! RUN!", 30)
	warning.Name = "BaristaWarning"
	warning.AnchorPoint = Vector2.new(0.5, 0)
	warning.Size = UDim2.new(1, -Theme.MenuGutter - 12, 0, 32)
	warning.TextStrokeTransparency = 1
	warning.Visible = false
	warning.Active = false
	Theme.fitText(warning, 30)
	local stroke = Theme.outline(warning, 3)
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Color = Color3.new(0, 0, 0)

	local carrying = false
	local carryClearedAt = -math.huge
	local punchUntil = -math.huge
	local camera: Camera? = nil
	local baseFov: number? = nil
	local unshakenCFrame: CFrame? = nil
	local shakenCFrame: CFrame? = nil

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

	RunService:BindToRenderStep(RENDER_STEP, Enum.RenderPriority.Camera.Value + 1, function(dt)
		local now = os.clock()
		local current = Workspace.CurrentCamera
		clearShake(camera)
		if current ~= camera then
			restoreFov(camera)
			camera = current
		end

		local character = player.Character
		local root = if carrying and character then character:FindFirstChild("HumanoidRootPart") else nil
		local position = if root and root:IsA("BasePart") then root.Position else nil
		local active = position ~= nil and position.Z > getSafeZoneZ()
		local distance = if active and position then nearestBaristaDistance(position) else math.huge
		local proximity = math.clamp(1 - distance / PROXIMITY_RANGE, 0, 1)
		local pulse = (math.sin(now * 6) + 1) / 2
		local tint = AMBER:Lerp(CRIMSON, 0.35 + 0.65 * proximity)
		for _, edge in edges do
			edge.Visible = active
			edge.BackgroundTransparency = if active then 0.88 - 0.2 * proximity - 0.05 * pulse else 1
			if active then
				edge.BackgroundColor3 = tint
			end
		end
		warning.Visible = active and distance <= WARNING_RANGE
		if warning.Visible then
			local inset = GuiService:GetGuiInset()
			local compactOffset = if gui.AbsoluteSize.X < Theme.CompactWidth then Theme.CompactMenuHeight else 0
			local messageHeight = 3 + Theme.BannerHeight + Theme.ToastHeight + 2 * Theme.MessageGap
			warning.Position = UDim2.new(0.5, Theme.MenuGutter / 2, 0, inset.Y + compactOffset + messageHeight)
			warning.TextTransparency = 0.14 * pulse
			stroke.Transparency = warning.TextTransparency
		end

		if not current then
			return
		end
		if active and not baseFov then
			baseFov = current.FieldOfView
		end
		local base = baseFov
		if base then
			local target = if active then math.min(120, base + 6 + 6 * proximity) else base
			local nextFov = current.FieldOfView + (target - current.FieldOfView) * (1 - math.exp(-10 * dt))
			if not active and math.abs(nextFov - base) < 0.02 then
				restoreFov(current)
			else
				current.FieldOfView = nextFov
			end
		end

		local micro = if active then math.clamp(1 - distance / SHAKE_RANGE, 0, 1) * 0.08 else 0
		local punch = math.clamp((punchUntil - now) / BONK_DURATION, 0, 1) * 0.3
		local shake = micro + punch
		if shake > 0 then
			local pose = current.CFrame
			unshakenCFrame = pose
			current.CFrame = pose
				* CFrame.new(shake * math.sin(now * 51), shake * math.cos(now * 43), 0)
				* CFrame.Angles(0, 0, shake * 0.07 * math.sin(now * 46))
			shakenCFrame = current.CFrame
		end
	end)

	return {
		update = function(snapshot: Theme.Snapshot)
			if carrying and not snapshot.carrying then
				carryClearedAt = os.clock()
			end
			carrying = snapshot.carrying
		end,
		onToast = function(message: string, _kind: string?)
			local now = os.clock()
			if
				(carrying or now - carryClearedAt <= RECENT_CARRY_WINDOW)
				and (
					message == "An Angry Barista knocked your Boba loose!"
					or message == "A straw bat knocked your Boba loose!"
				)
			then
				punchUntil = now + BONK_DURATION
				carryClearedAt = -math.huge
			end
		end,
		destroy = function()
			RunService:UnbindFromRenderStep(RENDER_STEP)
			clearShake(camera)
			restoreFov(camera)
			gui:Destroy()
		end,
	}
end

return HeistUrgency
