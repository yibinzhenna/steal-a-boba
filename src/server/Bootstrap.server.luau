--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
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

Remotes.ensureRemotes()

local runtime = ensureFolder(Workspace, "Runtime")
if runtime then
	ensureFolder(runtime, "ActiveBobas")
	ensureFolder(runtime, "ActiveBaristas")
end

AssetFallback.ensureAssets()
print("Steal a Boba server ready")
