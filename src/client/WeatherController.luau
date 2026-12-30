--!strict

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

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
}

local particles: { [string]: Particles } = {
	SodaShower = {
		color = ColorSequence.new(rgb(194, 255, 117), rgb(107, 217, 74)),
		rate = 26,
		direction = Enum.NormalId.Top,
		speed = NumberRange.new(4, 9),
		lifetime = NumberRange.new(0.8, 1.5),
		size = NumberSequence.new(0.22, 0.48),
	},
	SnowDay = {
		color = ColorSequence.new(rgb(255, 255, 255), rgb(171, 222, 255)),
		rate = 32,
		direction = Enum.NormalId.Bottom,
		speed = NumberRange.new(5, 10),
		lifetime = NumberRange.new(1, 1.6),
		size = NumberSequence.new(0.36, 0.18),
	},
	WindyDay = {
		color = ColorSequence.new(rgb(199, 239, 228), rgb(244, 255, 251)),
		rate = 18,
		direction = Enum.NormalId.Right,
		speed = NumberRange.new(28, 42),
		lifetime = NumberRange.new(0.65, 1.1),
		size = NumberSequence.new(0.5, 0.34),
		streak = true,
	},
	SugarRush = {
		color = ColorSequence.new(rgb(255, 112, 177), rgb(255, 215, 236)),
		rate = 22,
		direction = Enum.NormalId.Top,
		speed = NumberRange.new(1, 5),
		lifetime = NumberRange.new(0.55, 1.2),
		size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.08),
			NumberSequenceKeypoint.new(0.35, 0.55),
			NumberSequenceKeypoint.new(1, 0.05),
		}),
	},
	MeteorShower = {
		color = ColorSequence.new(rgb(250, 244, 255), rgb(151, 107, 255)),
		rate = 19,
		direction = Enum.NormalId.Bottom,
		speed = NumberRange.new(31, 45),
		lifetime = NumberRange.new(0.7, 1.25),
		size = NumberSequence.new(0.85, 0.4),
		streak = true,
	},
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

	local particleStyle = particles[id]
	if particleStyle or id == "LuckyRainbow" then
		local anchor = Instance.new("Part")
		anchor.Name = "CameraWeather"
		anchor.Anchored = true
		anchor.Transparency = 1
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.CastShadow = false
		anchor.Size = Vector3.new(48, 12, 40)
		anchor.Parent = folder

		if particleStyle then
			local emitter = Instance.new("ParticleEmitter")
			emitter.Name = id
			emitter.Rate = 0
			emitter.Color = particleStyle.color
			emitter.EmissionDirection = particleStyle.direction
			emitter.Speed = particleStyle.speed
			emitter.Lifetime = particleStyle.lifetime
			emitter.Size = particleStyle.size
			emitter.SpreadAngle = Vector2.new(15, 15)
			emitter.LightInfluence = 0.25
			emitter.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.2, 0.27),
				NumberSequenceKeypoint.new(1, 1),
			})
			if particleStyle.streak then
				emitter.Orientation = Enum.ParticleOrientation.VelocityParallel
				emitter.Squash = NumberSequence.new(-0.85)
			end
			emitter.Parent = anchor
			change(emitter, { Rate = particleStyle.rate })
		else
			for index, color in rainbow do
				local height = 10 - (index - 1) * 1.55
				local left = Instance.new("Attachment")
				left.CFrame = CFrame.new(-66, height, -115) * CFrame.Angles(0, 0, math.pi / 2)
				left.Parent = anchor
				local right = Instance.new("Attachment")
				right.CFrame = CFrame.new(66, height, -115) * CFrame.Angles(0, 0, -math.pi / 2)
				right.Parent = anchor
				local band = Instance.new("Beam")
				band.Attachment0 = left
				band.Attachment1 = right
				band.CurveSize0 = 32
				band.CurveSize1 = 32
				band.Segments = 36
				band.FaceCamera = true
				band.Color = ColorSequence.new(color)
				band.Transparency = NumberSequence.new(0.34)
				band.Width0 = 0
				band.Width1 = 0
				band.Parent = anchor
				change(band, { Width0 = 1.65, Width1 = 1.65 })
			end
		end

		local function follow()
			local camera = Workspace.CurrentCamera
			if camera then
				local view = camera.CFrame
				-- The particle box stays ahead of the view. The rainbow's beam
				-- attachments already place the arc forward and above center.
				anchor.CFrame = if particleStyle then view * CFrame.new(0, 2, -24) else view
			end
		end
		follow()
		followCamera = RunService.RenderStepped:Connect(follow)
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
		change(atmosphere, { Density = math.clamp(atmosphere.Density + 0.14, 0.27, 0.45) })
	elseif id == "LuckyRainbow" then
		tint(rgb(255, 231, 198), 0.23)
	elseif id == "MeteorShower" then
		change(Lighting, { ClockTime = Lighting.ClockTime + math.clamp(17.8 - Lighting.ClockTime, -2, 4) })
		tint(rgb(216, 205, 255), 0.28)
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
			pulse(0.11, 0.10, function()
				pulse(-0.06, 0.18, function()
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
