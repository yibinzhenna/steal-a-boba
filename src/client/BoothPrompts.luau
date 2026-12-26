--!strict

local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")

type Deps = {
	localPlayer: Player,
	openModal: (string) -> boolean,
}

local BoothPrompts = {}
local TAG = "BoothPrompt"
local modalKeys: { [string]: string } = {
	TreadmillZone = "SpeedShop",
	SellBooth = "Rebirth",
	BobaShakerBooth = "Index",
	GearBooth = "SpeedShop",
}

local function findBooths(): Instance?
	local map = Workspace:FindFirstChild("Map")
	return if map then map:FindFirstChild("Booths") else nil
end

local function fallbackBoothId(prompt: Instance): string?
	local anchor = prompt.Parent
	local booth = if anchor then anchor.Parent else nil
	local booths = findBooths()
	if
		prompt.Name == TAG
		and anchor
		and anchor.Name == "PromptAnchor"
		and booth
		and booths
		and booth.Parent == booths
	then
		return booth.Name
	end
	return nil
end

function BoothPrompts.start(deps: Deps)
	local bound: { [Instance]: { RBXScriptConnection } } = {}

	local function unbind(prompt: Instance)
		local connections = bound[prompt]
		if connections then
			bound[prompt] = nil
			for _, connection in connections do
				connection:Disconnect()
			end
		end
	end

	local function bind(prompt: Instance)
		if not prompt:IsA("ProximityPrompt") or bound[prompt] then
			return
		end

		bound[prompt] = {
			prompt.Triggered:Connect(function(triggeringPlayer)
				if triggeringPlayer ~= deps.localPlayer then
					return
				end
				local attribute = prompt:GetAttribute("BoothId")
				local boothId = if type(attribute) == "string" and attribute ~= ""
					then attribute
					else fallbackBoothId(prompt)
				local key = if boothId then modalKeys[boothId] else nil
				if key then
					deps.openModal(key)
				end
			end),
			prompt.Destroying:Connect(function()
				unbind(prompt)
			end),
			prompt.AncestryChanged:Connect(function()
				if
					not prompt:IsDescendantOf(game)
					or (not CollectionService:HasTag(prompt, TAG) and not fallbackBoothId(prompt))
				then
					unbind(prompt)
				end
			end),
		}
	end

	local function bindFallback(instance: Instance)
		if instance.Name == TAG and instance:IsA("ProximityPrompt") and fallbackBoothId(instance) then
			bind(instance)
		end
	end

	local tagAdded = CollectionService:GetInstanceAddedSignal(TAG):Connect(bind)
	local tagRemoved = CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(instance)
		unbind(instance)
		bindFallback(instance)
	end)
	local descendantAdded = Workspace.DescendantAdded:Connect(bindFallback)

	for _, instance in CollectionService:GetTagged(TAG) do
		bind(instance)
	end
	local booths = findBooths()
	if booths then
		for _, descendant in booths:GetDescendants() do
			bindFallback(descendant)
		end
	end

	return {
		destroy = function()
			tagAdded:Disconnect()
			tagRemoved:Disconnect()
			descendantAdded:Disconnect()
			for prompt in bound do
				unbind(prompt)
			end
		end,
	}
end

return BoothPrompts
