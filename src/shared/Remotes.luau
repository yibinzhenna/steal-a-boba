--!strict

export type RemoteClass = "RemoteEvent" | "RemoteFunction"

local Definitions: { [string]: RemoteClass } = {
	GrabBoba = "RemoteEvent",
	DepositBoba = "RemoteEvent",
	SellBoba = "RemoteEvent",
	StoreBoba = "RemoteEvent",
	EquipBoba = "RemoteEvent",
	SwapBoba = "RemoteEvent",
	EquipBest = "RemoteEvent",
	SellStoredBoba = "RemoteEvent",
	ShakeBobas = "RemoteEvent",
	DropBoba = "RemoteEvent",
	CollectCash = "RemoteEvent",
	UpgradeSpeed = "RemoteEvent",
	UnlockZone = "RemoteEvent",
	UnlockSlot = "RemoteEvent",
	BuySecondFloor = "RemoteEvent",
	BuyDecoration = "RemoteEvent",
	SetDecorationDisplayed = "RemoteEvent",
	BuyGear = "RemoteEvent",
	EquipGear = "RemoteEvent",
	UpdateSetting = "RemoteEvent",
	RedeemCode = "RemoteEvent",
	Rebirth = "RemoteEvent",
	StateSync = "RemoteEvent",
	EffectRevealed = "RemoteEvent",
	Toast = "RemoteEvent",
}
table.freeze(Definitions)

local function ensureRemotes(): Instance
	local storage = game:GetService("ReplicatedStorage")
	local existingFolder = storage:FindFirstChild("Remotes")
	local folder: Folder
	if existingFolder then
		if not existingFolder:IsA("Folder") then
			warn("Expected a Folder at " .. existingFolder:GetFullName())
			return existingFolder
		end
		folder = existingFolder
	else
		folder = Instance.new("Folder")
		folder.Name = "Remotes"
		folder.Parent = storage
	end

	for name, class in Definitions do
		local existing = folder:FindFirstChild(name)
		if not existing then
			local remote = Instance.new(class)
			remote.Name = name
			remote.Parent = folder
		elseif existing.ClassName ~= class then
			warn("Expected a " .. class .. " at " .. existing:GetFullName())
		end
	end
	return folder
end

local function getRemote(name: string): Instance
	local storage = game:GetService("ReplicatedStorage")
	return storage:WaitForChild("Remotes"):WaitForChild(name)
end

local function waitForRemotes(): { [string]: Instance }
	local remotes: { [string]: Instance } = {}
	for name in Definitions do
		remotes[name] = getRemote(name)
	end
	return remotes
end

return table.freeze({
	Definitions = Definitions,
	ensureRemotes = ensureRemotes,
	getRemote = getRemote,
	waitForRemotes = waitForRemotes,
})
