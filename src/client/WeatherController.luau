--!strict

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local EventCatalog = require(ReplicatedStorage.Shared.EventCatalog)

local TRANSITION_TIME = 1.25
local transitionInfo = TweenInfo.new(TRANSITION_TIME, Enum.EasingStyle.Quad)
local rgb = Color3.fromRGB

type Particles = {
	color: ColorSequence,
	rate: number,
	direction: Enum.NormalId,
	speed: NumberRange,
	lifetime: NumberRange,
	size: NumberSequence,
	streak: boolean?,
	lightEmission: number?,
}

local particles: { [string]: Particles } = {
	SodaShower = {
		color = ColorSequence.new(rgb(194, 255, 117), rgb(107, 217, 74)),
		rate = 82,
		direction = Enum.NormalId.Bottom,
		speed = NumberRange.new(16, 25),
		lifetime = NumberRange.new(1.8, 2.6),
		size = NumberSequence.new(0.55, 1.05),
	},
	SnowDay = {
		color = ColorSequence.new(rgb(255, 255, 255), rgb(171, 222, 255)),
		rate = 100,
		direction = Enum.NormalId.Bottom,
		speed = NumberRange.new(9, 15),
		lifetime = NumberRange.new(2.1, 2.9),
		size = NumberSequence.new(0.88, 0.45),
	},
	WindyDay = {
		color = ColorSequence.new(rgb(199, 239, 228), rgb(244, 255, 251)),
		rate = 62,
		direction = Enum.NormalId.Right,
		speed = NumberRange.new(28, 42),
		lifetime = NumberRange.new(0.95, 1.55),
		size = NumberSequence.new(1.2, 0.85),
		streak = true,
	},
	SugarRush = {
		color = ColorSequence.new(rgb(255, 112, 177), rgb(255, 215, 236)),
		rate = 74,
		direction = Enum.NormalId.Top,
		speed = NumberRange.new(3, 7),
		lifetime = NumberRange.new(1.2, 2),
		size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(0.35, 1.35),
			NumberSequenceKeypoint.new(1, 0.12),
		}),
	},
	MeteorShower = {
		color = ColorSequence.new(rgb(250, 244, 255), rgb(151, 107, 255)),
		rate = 9,
		direction = Enum.NormalId.Bottom,
		speed = NumberRange.new(34, 48),
		lifetime = NumberRange.new(1.35, 2),
		size = NumberSequence.new(2.45, 1.1),
		streak = true,
		lightEmission = 0.85,
	},
}

local fizz: Particles = {
	color = ColorSequence.new(rgb(225, 255, 185), rgb(157, 243, 105)),
	rate = 22,
	direction = Enum.NormalId.Top,
	speed = NumberRange.new(4, 9),
	lifetime = NumberRange.new(1.25, 1.9),
	size = NumberSequence.new(0.5, 0.95),
}

local particleHeights: { [string]: number } = {
	SodaShower = 14,
	SnowDay = 12,
	WindyDay = 0,
	SugarRush = -5,
	MeteorShower = 48,
}

local particleTints: { [string]: Color3 } = {
	SodaShower = rgb(204, 255, 169),
	SnowDay = rgb(192, 228, 255),
	WindyDay = rgb(188, 247, 228),
	SugarRush = rgb(255, 180, 219),
}

local rainbow = {
	rgb(255, 124, 138),
	rgb(255, 175, 108),
	rgb(255, 224, 123),
	rgb(154, 239, 162),
	rgb(139, 210, 255),
	rgb(195, 157, 255),
}

type Properties = { [string]: any }
type Transition = { target: Instance, original: Properties, goals: Properties }

local function rainbowOrigin(): Vector3
	local map = Workspace:FindFirstChild("Map")
	local runway = map and map:FindFirstChild("Runway")
	-- Use the final zone so partially streamed floors cannot put the rainbow mid-runway.
	local finalZone = runway and runway:FindFirstChild(Catalog.Zones[#Catalog.Zones].id)
	local floor = finalZone and finalZone:FindFirstChild("Floor")
	local cf: CFrame
	local size: Vector3
	if floor and floor:IsA("BasePart") then
		cf, size = floor.CFrame, floor.Size
	elseif floor and floor:IsA("Model") and floor:FindFirstChildWhichIsA("BasePart", true) then
		cf, size = floor:GetBoundingBox()
	else
		return Vector3.new(0, 0, 520)
	end
	local halfX, halfY, halfZ = size.X / 2, size.Y / 2, size.Z / 2
	local farEdge = cf.Position.Z
		+ math.abs(cf.RightVector.Z) * halfX
		+ math.abs(cf.UpVector.Z) * halfY
		+ math.abs(cf.LookVector.Z) * halfZ
	return Vector3.new(cf.Position.X, cf.Position.Y + halfY, farEdge + 40)
end

local function startLook(id: string, flash: ColorCorrectionEffect?)
	local folder = Instance.new("Folder")
	folder.Name = "ClientWeather"
	-- A replaced CurrentCamera can be destroyed with its descendants.
	-- Keep the local weather here so its anchors survive the swap.
	folder.Parent = Workspace

	local transitions: { Transition } = {}
	local lightingEffects: { Instance } = {}
	local tweens: { Tween } = {}
	local followCamera: RBXScriptConnection?

	local function change(target: Instance, goals: Properties)
		local original: Properties = {}
		for property in goals do
			original[property] = (target :: any)[property]
		end
		table.insert(transitions, { target = target, original = original, goals = goals })
	end

	-- Atmosphere and color correction need to be direct children of Lighting.
	local function tint(color: Color3, strength: number)
		local correction: ColorCorrectionEffect?
		for _, effect in Lighting:GetChildren() do
			if effect:IsA("ColorCorrectionEffect") and effect ~= flash and effect.Enabled then
				correction = effect
				break
			end
		end
		local target = correction or Instance.new("ColorCorrectionEffect")
		if not correction then
			target.Name = "ClientWeatherTint"
			target.Parent = Lighting
			table.insert(lightingEffects, target)
		end
		change(target, { TintColor = target.TintColor:Lerp(color, strength) })
	end

	local function makeAnchor(name: string): Part
		local anchor = Instance.new("Part")
		anchor.Name = name
		anchor.Anchored = true
		anchor.Transparency = 1
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.CastShadow = false
		anchor.Parent = folder
		return anchor
	end

	local particleStyle = particles[id]
	if particleStyle then
		local anchor = makeAnchor("CameraWeather")
		anchor.Size = if id == "MeteorShower" then Vector3.new(144, 16, 144) else Vector3.new(80, 16, 80)
		local function addEmitter(name: string, style: Particles, parent: Instance)
			local emitter = Instance.new("ParticleEmitter")
			emitter.Name = name
			emitter.Rate = 0
			emitter.Color = style.color
			emitter.EmissionDirection = style.direction
			emitter.Speed = style.speed
			emitter.Lifetime = style.lifetime
			emitter.Size = style.size
			emitter.SpreadAngle = Vector2.new(8, 8)
			emitter.LightInfluence = 0.25
			emitter.LightEmission = style.lightEmission or 0
			emitter.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.2, 0.16),
				NumberSequenceKeypoint.new(1, 1),
			})
			if style.streak then
				emitter.Orientation = Enum.ParticleOrientation.VelocityParallel
				emitter.Squash = NumberSequence.new(-0.85)
			end
			emitter.Parent = parent
			change(emitter, { Rate = style.rate })
		end
		local bubbles: BasePart?
		if id == "SodaShower" then
			local fizzAnchor = makeAnchor("SodaFizz")
			fizzAnchor.Size = Vector3.new(56, 12, 56)
			addEmitter("Fizz", fizz, fizzAnchor)
			bubbles = fizzAnchor
		end

		addEmitter(id, particleStyle, anchor)
		local offset = Vector3.new(0, particleHeights[id], 0)
		local fizzOffset = Vector3.new(0, -8, 0)
		local function follow()
			local camera = Workspace.CurrentCamera
			if camera then
				local position = camera.CFrame.Position
				anchor.CFrame = CFrame.new(position + offset)
				if bubbles then
					bubbles.CFrame = CFrame.new(position + fizzOffset)
				end
			end
		end
		follow()
		followCamera = RunService.RenderStepped:Connect(follow)
	elseif id == "LuckyRainbow" then
		local anchor = makeAnchor("RunwayRainbow")
		anchor.CFrame = CFrame.new(rainbowOrigin())
		for index, color in rainbow do
			local inset = (index - 1) * 4
			local span = 142 - inset
			local left = Instance.new("Attachment")
			local right = Instance.new("Attachment")
			-- The first handle adds its attachment's X axis, and the second subtracts it.
			left.CFrame = CFrame.new(-span, 3, 0) * CFrame.Angles(0, 0, math.pi / 3)
			right.CFrame = CFrame.new(span, 3, 0) * CFrame.Angles(0, 0, -math.pi / 3)
			left.Parent = anchor
			right.Parent = anchor
			local band = Instance.new("Beam")
			band.Attachment0 = left
			band.Attachment1 = right
			band.CurveSize0 = 154 - inset * 1.5
			band.CurveSize1 = band.CurveSize0
			band.Segments = 36
			band.FaceCamera = true
			band.Color = ColorSequence.new(color)
			band.LightEmission = 0.45
			band.Transparency = NumberSequence.new(0.22)
			band.Width0 = 0
			band.Width1 = 0
			band.Parent = anchor
			change(band, { Width0 = 3.8, Width1 = 3.8 })
		end
	end

	if id == "HeatWave" then
		tint(rgb(255, 201, 151), 0.46)
	elseif id == "FoggyMorning" then
		local atmosphere = Lighting:FindFirstChildWhichIsA("Atmosphere")
		if not atmosphere then
			atmosphere = Instance.new("Atmosphere")
			atmosphere.Name = "ClientWeatherHaze"
			atmosphere.Density = 0
			atmosphere.Parent = Lighting
			table.insert(lightingEffects, atmosphere)
		end
		change(atmosphere, { Density = math.clamp(atmosphere.Density + 0.28, 0.44, 0.58) })
	elseif id == "LuckyRainbow" then
		tint(rgb(255, 231, 198), 0.23)
	elseif id == "MeteorShower" then
		change(Lighting, { ClockTime = 20.5 })
		tint(rgb(190, 199, 255), 0.34)
	elseif particleTints[id] then
		tint(particleTints[id], 0.24)
	end

	local function stopTweens()
		for _, tween in tweens do
			tween:Cancel()
			tween:Destroy()
		end
		table.clear(tweens)
	end

	local function transition(entering: boolean)
		stopTweens()
		for _, entry in transitions do
			local tween =
				TweenService:Create(entry.target, transitionInfo, if entering then entry.goals else entry.original)
			table.insert(tweens, tween)
			tween:Play()
		end
	end

	transition(true)
	return {
		fadeOut = function()
			transition(false)
		end,
		destroy = function()
			stopTweens()
			if followCamera then
				followCamera:Disconnect()
			end
			for _, entry in transitions do
				for property, value in entry.original do
					(entry.target :: any)[property] = value
				end
			end
			for _, effect in lightingEffects do
				effect:Destroy()
			end
			folder:Destroy()
		end,
	}
end

local function start()
	local activeId: string?
	local look: typeof(startLook("", nil))?
	local fadeTimer: thread?
	local flash: ColorCorrectionEffect?
	local flashTween: Tween?
	local flashTimer: thread?
	local destroyed = false

	local function clearLook()
		if fadeTimer then
			task.cancel(fadeTimer)
			fadeTimer = nil
		end
		if look then
			look.destroy()
			look = nil
		end
	end

	local function clearFlash()
		if flashTimer then
			task.cancel(flashTimer)
			flashTimer = nil
		end
		if flashTween then
			flashTween:Destroy()
			flashTween = nil
		end
		if flash then
			flash:Destroy()
			flash = nil
		end
	end

	return {
		update = function(id: string?)
			local event = EventCatalog.getEvent(id)
			local nextId = if event then event.id else nil
			if destroyed or nextId == activeId then
				return
			end
			activeId = nextId
			if nextId then
				clearLook()
				look = startLook(nextId, flash)
			elseif look then
				look.fadeOut()
				fadeTimer = task.delay(TRANSITION_TIME, function()
					fadeTimer = nil
					clearLook()
				end)
			end
		end,
		flashStorm = function()
			if destroyed then
				return
			end
			clearFlash()
			local correction = Instance.new("ColorCorrectionEffect")
			correction.Name = "ClientStormFlash"
			-- Keep this pulse independent of the weather transition and its baseline.
			correction.Parent = Lighting
			flash = correction
			local function pulse(brightness: number, seconds: number, nextPulse: () -> ())
				if flashTween then
					flashTween:Destroy()
				end
				local tween = TweenService:Create(correction, TweenInfo.new(seconds), { Brightness = brightness })
				flashTween = tween
				tween:Play()
				flashTimer = task.delay(seconds, function()
					flashTimer = nil
					nextPulse()
				end)
			end
			pulse(0.15, 0.10, function()
				pulse(-0.085, 0.18, function()
					pulse(0, 0.36, clearFlash)
				end)
			end)
		end,
		destroy = function()
			destroyed = true
			clearLook()
			clearFlash()
		end,
	}
end

return table.freeze({ start = start })
