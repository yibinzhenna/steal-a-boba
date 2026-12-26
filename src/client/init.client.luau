--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Remotes = require(ReplicatedStorage.Shared.Remotes)

Remotes.waitForRemotes()
print("Steal a Boba client ready")
