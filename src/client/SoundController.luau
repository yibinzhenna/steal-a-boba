--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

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
	local enabled = true
	local destroyed = false
	local lastPlayed: { [Cue]: number } = {}
	local playing: { [Sound]: () -> () } = {}
	local count = 0

	local function setEnabled(value: boolean)
		if destroyed then
			return
		end
		enabled = value
		if not enabled then
			for _, cleanup in playing do
				cleanup()
			end
		end
	end

	local function play(cue: Cue)
		if not enabled or count >= MAX_PLAYING then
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
		sound.Parent = SoundService
		sound:Play()
	end

	return {
		play = play,
		isEnabled = function()
			return enabled
		end,
		setEnabled = setEnabled,
		destroy = function()
			setEnabled(false)
			destroyed = true
		end,
	}
end

return SoundController
