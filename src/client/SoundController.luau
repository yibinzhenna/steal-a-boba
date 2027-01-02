--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

export type Cue =
	"Grab"
	| "Place"
	| "Bonk"
	| "Collect"
	| "Sell"
	| "ShakeSuccess"
	| "ShakeFail"
	| "RushHourStart"
	| "Upgrade"
	| "Click"

local COOLDOWN = 0.12
local MAX_PLAYING = 6
local MAX_LIFETIME = 15
local SoundController = {}

function SoundController.cueForToast(message: string): Cue?
	if message == "Place your Boba on an empty pedestal at your cafe." then
		return "Grab"
	elseif message == "Rush Hour has started!" then
		return "RushHourStart"
	elseif
		message == "You knocked a Boba loose!"
		or message == "A straw bat knocked your Boba loose!"
		or message == "An Angry Bobarista knocked your Boba loose!"
	then
		return "Bonk"
	elseif string.match(message, "^Deposited ") then
		return "Place"
	elseif string.match(message, "^Collected .+ cash%.$") then
		return "Collect"
	elseif string.match(message, "^Sold for %$") then
		return "Sell"
	elseif string.match(message, "^Shaker Success! Upgraded to ") then
		return "ShakeSuccess"
	elseif string.match(message, "^Shaker fizzled") then
		return "ShakeFail"
	elseif string.match(message, "^Speed upgraded to level ") then
		return "Upgrade"
	end
	return nil
end

function SoundController.start()
	local existing = SoundService:FindFirstChild("GameSounds")
	local group = if existing and existing:IsA("SoundGroup") then existing else Instance.new("SoundGroup")
	local ownsGroup = group ~= existing
	group.Name = "GameSounds"
	group.Volume = 1
	group.Parent = SoundService
	local function routeSound(instance: Instance)
		if instance:IsA("Sound") and not instance.SoundGroup then
			instance.SoundGroup = group
		end
	end
	local routing: { RBXScriptConnection } = {}
	for _, container in { Workspace, SoundService } do
		table.insert(routing, container.DescendantAdded:Connect(routeSound))
		for _, descendant in container:GetDescendants() do
			routeSound(descendant)
		end
	end
	local destroyed = false
	local lastPlayed: { [Cue]: number } = {}
	local playing: { [Sound]: () -> () } = {}
	local count = 0

	local function setEnabled(value: boolean)
		if destroyed then
			return
		end
		group.Volume = if value then 1 else 0
	end

	local function play(cue: Cue)
		if destroyed or count >= MAX_PLAYING then
			return
		end
		local now = os.clock()
		local previous = lastPlayed[cue]
		if previous and now - previous < COOLDOWN then
			return
		end
		local assets = ReplicatedStorage:FindFirstChild("Assets")
		local sounds = assets and assets:FindFirstChild("Sounds")
		local template = sounds and sounds:FindFirstChild(cue)
		if not template or not template:IsA("Sound") or not template.Archivable then
			return
		end

		local sound = template:Clone()
		sound.PlayOnRemove = false
		local ended: RBXScriptConnection? = nil
		local timeout: thread? = nil
		local function cleanup()
			if not playing[sound] then
				return
			end
			playing[sound] = nil
			count -= 1
			if ended then
				ended:Disconnect()
			end
			if timeout then
				task.cancel(timeout)
			end
			sound:Stop()
			sound:Destroy()
		end

		playing[sound] = cleanup
		count += 1
		lastPlayed[cue] = now
		ended = sound.Ended:Connect(cleanup)
		timeout = task.delay(MAX_LIFETIME, function()
			timeout = nil
			cleanup()
		end)
		routeSound(sound)
		sound.Parent = SoundService
		sound:Play()
	end

	return {
		play = play,
		setEnabled = setEnabled,
		destroy = function()
			destroyed = true
			for _, connection in routing do
				connection:Disconnect()
			end
			for _, cleanup in playing do
				cleanup()
			end
			if ownsGroup then
				group:Destroy()
			end
		end,
	}
end

return SoundController
