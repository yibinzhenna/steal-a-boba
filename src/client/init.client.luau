--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local CafeCatalog = require(ReplicatedStorage.Shared.CafeCatalog)
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local BobaLevels = require(ReplicatedStorage.Shared.BobaLevels)
local EventCatalog = require(ReplicatedStorage.Shared.EventCatalog)
local GearCatalog = require(ReplicatedStorage.Shared.GearCatalog)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Theme = require(script.UITheme)
local HUDController = require(script.HUDController)
local WelcomeBackPopup = require(script.WelcomeBackPopup)
local BoothPrompts = require(script.BoothPrompts)
local TutorialArrows = require(script.TutorialArrows)
local HeistUrgency = require(script.HeistUrgency)
local SoundController = require(script.SoundController)
local WeatherController = require(script.WeatherController)
local CoinWallController = require(script.CoinWallController)

local function matchingField(data: { [string]: any }, accepts: (any) -> boolean, ...: string): any
	for index = 1, select("#", ...) do
		local key = select(index, ...)
		local value = rawget(data, key)
		if accepts(value) then
			return value
		end
	end
	return nil
end

local function numberField(data: { [string]: any }, ...: string): number?
	return matchingField(data, function(value)
		return type(value) == "number" and value >= 0 and value < math.huge
	end, ...)
end

local function tableField(data: { [string]: any }, ...: string): { [any]: any }?
	return matchingField(data, function(value)
		return type(value) == "table"
	end, ...)
end

local function normalizeOfflineEarnings(data: { [string]: any }): Theme.OfflineEarnings?
	local offline = tableField(data, "offlineEarnings")
	if not offline then
		return nil
	end
	local secondsAway = numberField(offline, "secondsAway")
	local amount = numberField(offline, "amount")
	-- Finite secondsAway outside 0..28800 drops the whole offlineEarnings field without clamping.
	if not secondsAway or secondsAway > 28800 or not amount or amount <= 0 then
		return nil
	end
	-- Keep the server's exact values, including both endpoints of the time range.
	return { secondsAway = secondsAway, amount = amount }
end

local function normalizeIndex(raw: { [any]: any }): Theme.Discoveries
	local result: Theme.Discoveries = {}
	local function mark(bobaId: any, mutationId: any)
		if type(bobaId) ~= "string" or not Catalog.getBoba(bobaId) then
			return
		end
		if type(mutationId) ~= "string" or not Catalog.getMutation(mutationId) then
			return
		end
		local group = result[mutationId] or {}
		result[mutationId] = group
		group[bobaId] = true
	end

	local function markKey(key: string)
		local bobaId, mutationId = string.match(key, "^([^:]+):([^:]+)$")
		mark(bobaId or key, mutationId or "Normal")
	end

	for key, value in next, raw do
		if type(key) == "number" and type(value) == "string" then
			markKey(value)
		elseif type(key) == "string" then
			if value == true then
				markKey(key)
			elseif type(value) == "table" then
				local mutationFirst = Catalog.getMutation(key) ~= nil
				for innerKey, discovered in next, value do
					if discovered == true then
						if mutationFirst then
							mark(innerKey, key)
						else
							mark(key, innerKey)
						end
					end
				end
			end
		end
	end
	return result
end

local function normalizeCompletedIndexSets(raw: { [any]: any }): { string }
	local positions: { number } = {}
	for key, value in next, raw do
		if type(key) == "number" and key >= 1 and key % 1 == 0 and type(value) == "string" then
			table.insert(positions, key)
		end
	end
	table.sort(positions)
	local sets: { string } = {}
	for _, position in positions do
		table.insert(sets, raw[position])
	end
	return sets
end

local function normalizePedestals(raw: { [any]: any }): { [number]: boolean }
	local occupied: { [number]: boolean } = {}
	for key, value in next, raw do
		local slot = if type(key) == "string" then tonumber(key) else key
		if type(key) == "number" and type(value) == "table" then
			local entrySlot = rawget(value, "slot")
			local alias = rawget(value, "Slot")
			if entrySlot ~= nil or alias ~= nil then
				slot = if type(entrySlot) == "number" then entrySlot else alias
			end
		end
		if
			(value == true or type(value) == "table" or type(value) == "string")
			and type(slot) == "number"
			and slot >= 1
			and slot <= CafeCatalog.MaxSlots
			and slot % 1 == 0
		then
			occupied[slot] = true
		end
	end
	return occupied
end

local function normalizeBoba(raw: unknown): Theme.CarriedBoba?
	if type(raw) ~= "table" then
		return nil
	end
	local entry = raw :: { [string]: unknown }
	local bobaId = rawget(entry, "bobaId")
	if type(bobaId) ~= "string" or not Catalog.getBoba(bobaId) then
		return nil
	end
	local mutation = rawget(entry, "mutation")
	local effect = Catalog.getEffect(rawget(entry, "effect"))
	return {
		bobaId = bobaId,
		mutation = if type(mutation) == "string" and Catalog.getMutation(mutation) then mutation else "Normal",
		effect = if effect then effect.id else nil,
	}
end

local function normalizePedestalBobas(raw: { [any]: any }): { Theme.PedestalBoba }
	local bobas: { Theme.PedestalBoba } = {}
	local seen: { [number]: boolean } = {}
	for _, entry in next, raw do
		if type(entry) ~= "table" then
			continue
		end
		local slot = rawget(entry, "slot")
		if
			type(slot) ~= "number"
			or not (slot >= 1 and slot <= CafeCatalog.MaxSlots and slot % 1 == 0)
			or seen[slot]
		then
			continue
		end
		local boba = normalizeBoba(entry)
		if boba then
			seen[slot] = true
			table.insert(bobas, { slot = slot, bobaId = boba.bobaId, mutation = boba.mutation, effect = boba.effect })
		end
	end
	table.sort(bobas, function(a, b)
		return a.slot < b.slot
	end)
	return bobas
end

local function normalizeOwnedBoba(entry: any, seen: { [number]: boolean }): Theme.OwnedBoba?
	local boba = normalizeBoba(entry)
	if not boba then
		return nil
	end
	local uid = numberField(entry, "uid")
	if not uid or uid < 1 or uid > 2 ^ 53 - 1 or uid % 1 ~= 0 or seen[uid] then
		return nil
	end
	seen[uid] = true
	local rawLevel = numberField(entry, "level") or 1
	local level = if rawLevel % 1 == 0 and rawLevel >= 1 and rawLevel <= BobaLevels.MaxLevel then rawLevel else 1
	local maxed = level == BobaLevels.MaxLevel
	return {
		uid = uid,
		bobaId = boba.bobaId,
		mutation = boba.mutation,
		effect = boba.effect,
		level = level,
		xp = if maxed then 0 else numberField(entry, "xp") or 0,
		xpToNext = if maxed then 0 else numberField(entry, "xpToNext") or 0,
		sellPrice = numberField(entry, "sellPrice") or 0,
		incomePerSec = numberField(entry, "incomePerSec") or 0,
	}
end

local function normalizeInventory(pedestals: { [any]: any }, storage: { [any]: any })
	local equipped: { Theme.EquippedBoba } = {}
	local stored: { Theme.OwnedBoba } = {}
	local seen: { [number]: boolean } = {}
	local slots: { [number]: boolean } = {}
	for _, entry in next, pedestals do
		if type(entry) ~= "table" then
			continue
		end
		local slot = numberField(entry, "slot")
		if not slot or slot < 1 or slot > CafeCatalog.MaxSlots or slot % 1 ~= 0 or slots[slot] then
			continue
		end
		local boba = normalizeOwnedBoba(entry, seen)
		if boba then
			local placed = boba :: Theme.EquippedBoba
			placed.slot = slot
			table.insert(equipped, placed)
			slots[slot] = true
		end
	end
	for _, entry in next, storage do
		local boba = normalizeOwnedBoba(entry, seen)
		if boba then
			table.insert(stored, boba)
		end
	end
	return equipped, stored
end

local function normalizeRebirthNextTier(raw: { [any]: any }): Theme.RebirthNextTier?
	local tier = numberField(raw, "tier")
	local multiplier = numberField(raw, "cashMultiplier")
	if not tier or tier < 1 or not Catalog.getRebirthTier(tier) or not multiplier or multiplier <= 0 then
		return nil
	end

	local speedLevels: { number } = {}
	for _, level in ipairs(tableField(raw, "unlockedSpeedLevels") or {}) do
		if type(level) == "number" and level >= 1 and level < math.huge and level % 1 == 0 then
			table.insert(speedLevels, level)
		end
	end
	local shoes: { string } = {}
	for _, id in ipairs(tableField(raw, "unlockedShoes") or {}) do
		local gear = if type(id) == "string" then GearCatalog.getGear(id) else nil
		if gear and gear.kind == "speed" then
			table.insert(shoes, gear.id)
		end
	end
	return { tier = tier, cashMultiplier = multiplier, unlockedSpeedLevels = speedLevels, unlockedShoes = shoes }
end

local function normalizeRebirthPreview(data: { [string]: any }): Theme.RebirthPreview?
	local raw = tableField(data, "rebirthPreview")
	if not raw then
		return nil
	end
	local keptBobas: { Theme.RebirthKeptBoba } = {}
	local seen: { [number]: boolean } = {}
	for _, entry in ipairs(tableField(raw, "keptBobas") or {}) do
		local boba = normalizeBoba(entry)
		local mutation = if boba then rawget(entry, "mutation") else nil
		if not boba or type(mutation) ~= "string" or not Catalog.getMutation(mutation) then
			continue
		end
		local uid = numberField(entry, "uid")
		local level = numberField(entry, "level")
		local income = numberField(entry, "income")
		if
			not uid
			or uid < 1
			or uid > 2 ^ 53 - 1
			or uid % 1 ~= 0
			or seen[uid]
			or not level
			or level < 1
			or level > BobaLevels.MaxLevel
			or level % 1 ~= 0
			or not income
		then
			continue
		end
		seen[uid] = true
		table.insert(keptBobas, {
			uid = uid,
			bobaId = boba.bobaId,
			mutation = boba.mutation,
			effect = boba.effect,
			level = level,
			income = income,
		})
		if #keptBobas == 3 then
			break
		end
	end
	local resets: { string } = {}
	for _, key in ipairs(tableField(raw, "resets") or {}) do
		if type(key) == "string" then
			table.insert(resets, key)
		end
	end
	local cost = numberField(raw, "cost")
	local tier = tableField(raw, "nextTier")
	local nextTier = if tier then normalizeRebirthNextTier(tier) else nil
	-- Both fields must be absent on the wire for max tier. A malformed or partial offer is unavailable.
	local unavailable = if rawget(raw, "cost") == nil and rawget(raw, "nextTier") == nil
		then false
		else cost == nil or nextTier == nil
	return { keptBobas = keptBobas, cost = cost, nextTier = nextTier, resets = resets, unavailable = unavailable }
end

local function normalize(payload: unknown): Theme.Snapshot
	local data: { [string]: any } = if type(payload) == "table" then payload :: { [string]: any } else {}
	local speedLevel = math.max(1, math.floor(numberField(data, "speedLevel", "SpeedLevel") or 1))
	local speed = Catalog.getSpeedLevel(speedLevel)
	local baseId: string? = matchingField(data, function(value)
		return type(value) == "string" and string.match(value, "^Base_[1-6]$") ~= nil
	end, "baseId", "BaseId")
	local baseIndex: number? = matchingField(data, function(value)
		return type(value) == "number" and value >= 1 and value <= 6 and value % 1 == 0
	end, "baseIndex", "BaseIndex")
	if not baseIndex then
		local baseName = baseId or rawget(data, "baseName")
		if type(baseName) == "string" then
			baseIndex = tonumber(string.match(baseName, "^Base_([1-6])$") or "")
		end
	end

	local trapCharges = numberField(data, "trapCharges") or 0
	local rawGear = tableField(data, "ownedGear", "gear")
	local ownedGear: { [string]: boolean } = {}
	for id, gear in GearCatalog.Gear do
		ownedGear[id] = if rawGear then rawget(rawGear, id) == true else gear.ownedByDefault
	end
	if rawGear then
		for key, value in next, rawGear do
			if type(key) == "number" and type(value) == "string" and ownedGear[value] ~= nil then
				ownedGear[value] = true
			end
		end
	end
	local shoeId = rawget(data, "equippedShoe")
	local shoe = if type(shoeId) == "string" then GearCatalog.getGear(shoeId) else nil
	local rawCarrying = matchingField(data, function(value)
		local kind = type(value)
		return kind == "boolean" or kind == "string" or kind == "table"
	end, "carrying", "carryingBoba", "isCarrying")
	local carrying = rawCarrying ~= nil and rawCarrying ~= false
	local rawStep = rawget(data, "tutorialStep")
	local step: "grab" | "return" = if rawStep == "return" or (rawStep ~= "grab" and carrying) then "return" else "grab"
	local tutorialDone = matchingField(data, function(value)
		return type(value) == "boolean"
	end, "tutorialDone", "TutorialDone") == true
	local pedestals = tableField(data, "pedestals") or {}
	local equipped, stored = normalizeInventory(pedestals, tableField(data, "storage") or {})
	local storageCap = numberField(data, "storageCap") or 30
	local unlockedSlots = rawget(data, "unlockedSlots")
	local settings = tableField(data, "settings") or {}
	local event = EventCatalog.getEvent(rawget(data, "activeEvent"))
	local indexIncomeBonus = rawget(data, "indexIncomeBonus")

	local ownedDecorations: { [string]: boolean } = {}
	local rawOwned = tableField(data, "ownedDecorations") or {}
	for _, decoration in CafeCatalog.Decorations do
		if rawget(rawOwned, decoration.id) == true then
			ownedDecorations[decoration.id] = true
		end
	end
	local rawDisplayed = tableField(data, "displayedDecorations") or {}
	local positions: { number } = {}
	for key, id in next, rawDisplayed do
		if type(key) == "number" and key >= 1 and key % 1 == 0 and type(id) == "string" and ownedDecorations[id] then
			table.insert(positions, key)
		end
	end
	table.sort(positions)
	local displayedDecorations: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, key in positions do
		local id = rawDisplayed[key]
		if not seen[id] then
			seen[id] = true
			table.insert(displayedDecorations, id)
		end
	end
	local maxSlot = rawget(data, "maxSlot")
	local decorationSlots = rawget(data, "decorationSlots")

	return {
		secondFloor = rawget(data, "secondFloor") == true,
		secondFloorCost = numberField(data, "secondFloorCost") or CafeCatalog.SecondFloorCost,
		maxSlot = if maxSlot == CafeCatalog.MaxSlots then CafeCatalog.MaxSlots else Catalog.MaxSlots,
		ownedDecorations = ownedDecorations,
		displayedDecorations = displayedDecorations,
		decorationSlots = if decorationSlots == CafeCatalog.getDisplayLimit(true)
			then CafeCatalog.getDisplayLimit(true)
			else CafeCatalog.getDisplayLimit(false),
		decorationBonus = math.min(numberField(data, "decorationBonus") or 0, 0.5),
		offlineEarnings = normalizeOfflineEarnings(data),
		cash = numberField(data, "cash", "Cash") or 0,
		cashPerSecond = numberField(data, "cashPerSecond", "incomePerSecond", "CashPerSecond") or 0,
		isRushHour = rawget(data, "isRushHour") == true,
		activeEvent = if event then event.id else nil,
		eventRemaining = numberField(data, "eventRemaining") or 0,
		speedLevel = speedLevel,
		walkSpeed = numberField(data, "walkSpeed", "WalkSpeed") or (if speed then speed.walkSpeed else 16),
		rebirthTier = math.floor(numberField(data, "rebirthLevel", "rebirthTier", "rebirths", "RebirthTier") or 0),
		tutorialDone = tutorialDone,
		carrying = carrying,
		carriedBoba = normalizeBoba(rawget(data, "carrying")),
		tutorialStep = step,
		index = normalizeIndex(tableField(data, "index", "discovered", "Index") or {}),
		completedIndexSets = normalizeCompletedIndexSets(tableField(data, "completedIndexSets") or {}),
		indexIncomeBonus = if type(indexIncomeBonus) == "number" and indexIncomeBonus == indexIncomeBonus
			then math.clamp(indexIncomeBonus, 0, 0.5)
			else 0,
		baseId = baseId,
		baseIndex = baseIndex,
		pedestals = normalizePedestals(pedestals),
		pedestalBobas = normalizePedestalBobas(pedestals),
		equippedBobas = equipped,
		storage = stored,
		storageCap = if storageCap >= 1 and storageCap <= 2 ^ 53 - 1 and storageCap % 1 == 0 then storageCap else 30,
		unlockedSlots = if type(unlockedSlots) == "number" and unlockedSlots % 1 == 0
			then math.clamp(unlockedSlots, Catalog.StartingSlots, Catalog.MaxSlots)
			else Catalog.MaxSlots,
		unlockedZone = numberField(data, "unlockedZone") or 1,
		trapCharges = if trapCharges % 1 == 0 and trapCharges <= GearCatalog.TrapChargeCap then trapCharges else 0,
		ownedGear = ownedGear,
		equippedShoe = if shoe and shoe.kind == "speed" then shoe.id else nil,
		settings = {
			cameraShake = rawget(settings, "cameraShake") ~= false,
			gearVisible = rawget(settings, "gearVisible") ~= false,
			soundEnabled = rawget(settings, "soundEnabled") ~= false,
		},
		rebirthPreview = normalizeRebirthPreview(data),
	}
end

local function styleCollectSigns()
	local signs: { [TextLabel]: { limit: UITextSizeConstraint, wasScaled: boolean } } = {}
	local function style(candidate: Instance)
		local sign = candidate.Parent
		local zone = sign and sign.Parent
		local base = zone and zone.Parent
		local bases = base and base.Parent
		local map = bases and bases.Parent
		if
			not candidate:IsA("TextLabel")
			or signs[candidate]
			or not sign
			or not sign:IsA("BillboardGui")
			or sign.Name ~= "PendingCashSign"
			or not zone
			or zone.Name ~= "CollectZone"
			or not base
			or not string.match(base.Name, "^Base_%d+$")
			or not bases
			or bases.Name ~= "Bases"
			or not map
			or map.Name ~= "Map"
			or map.Parent ~= Workspace
		then
			return
		end
		local wasScaled = candidate.TextScaled
		local limit = Theme.fitText(candidate, 32)
		signs[candidate] = { limit = limit, wasScaled = wasScaled }
	end
	local function release(label: TextLabel)
		local entry = signs[label]
		if entry then
			signs[label] = nil
			entry.limit:Destroy()
			label.TextScaled = entry.wasScaled
		end
	end
	local added = Workspace.DescendantAdded:Connect(style)
	local removing = Workspace.DescendantRemoving:Connect(function(descendant)
		if descendant:IsA("TextLabel") then
			release(descendant)
		end
	end)
	for _, descendant in Workspace:GetDescendants() do
		style(descendant)
	end
	return function()
		added:Disconnect()
		removing:Disconnect()
		for label in signs do
			release(label)
		end
	end
end

local events: { [string]: RemoteEvent? } = {}
-- The server replies in request order without echoing an ID. Keep closed requests in the queue until their reply.
local redeemReplies: { number } = {}
local stopCollectSigns = styleCollectSigns()
local player = Players.LocalPlayer
local sound = SoundController.start()
local weather = WeatherController.start()
local coinWalls = CoinWallController.start()
Theme.setButtonClickHandler(function()
	sound.play("Click")
end)
local function isShakeEnabled(): boolean
	return player:GetAttribute("CameraShakeEnabled") ~= false
end

local setChaseClearance: ((number) -> ())? = nil
local urgency = HeistUrgency.start(function(pixels)
	if setChaseClearance then
		setChaseClearance(pixels)
	end
end)
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
local hud = HUDController.start({
	playerGui = playerGui,
	initial = normalize(nil),
	isInSafeZone = function()
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		return root ~= nil and root:IsA("BasePart") and root.Position.Z <= HeistUrgency.getSafeZoneZ()
	end,
	initialShakeEnabled = isShakeEnabled(),
	requestRedeemCode = function(payload, generation)
		if events.RedeemCode then
			table.insert(redeemReplies, generation)
			events.RedeemCode:FireServer(payload)
			return true
		end
		return false
	end,
	playEffectReveal = function()
		sound.play("ShakeSuccess")
	end,
	playEventStart = function()
		sound.play("RushHourStart")
	end,
	setShakeEnabled = function(enabled)
		urgency.setShakeEnabled(enabled)
		player:SetAttribute("CameraShakeEnabled", enabled)
	end,
	hasSettingsRemote = function()
		return events.UpdateSetting ~= nil
	end,
	requestSetting = function(payload)
		if events.UpdateSetting then
			events.UpdateSetting:FireServer(payload)
		end
	end,
	requestUpgrade = function()
		if events.UpgradeSpeed then
			events.UpgradeSpeed:FireServer()
		end
	end,
	requestRebirth = function()
		if events.Rebirth then
			events.Rebirth:FireServer()
		end
	end,
	requestBuySecondFloor = function(payload)
		if events.BuySecondFloor then
			events.BuySecondFloor:FireServer(payload)
		end
	end,
	requestBuyDecoration = function(payload)
		if events.BuyDecoration then
			events.BuyDecoration:FireServer(payload)
		end
	end,
	requestSetDecorationDisplayed = function(payload)
		if events.SetDecorationDisplayed then
			events.SetDecorationDisplayed:FireServer(payload)
		end
	end,
	requestBuyGear = function(payload)
		if events.BuyGear then
			events.BuyGear:FireServer(payload)
		end
	end,
	requestEquipGear = function(payload)
		if events.EquipGear then
			events.EquipGear:FireServer(payload)
		end
	end,
	requestSell = function(payload)
		if events.SellBoba then
			events.SellBoba:FireServer(payload)
		end
	end,
	requestStoreBoba = function(payload)
		if events.StoreBoba then
			events.StoreBoba:FireServer(payload)
		end
	end,
	requestEquipBoba = function(payload)
		if events.EquipBoba then
			events.EquipBoba:FireServer(payload)
		end
	end,
	requestSwapBoba = function(payload)
		if events.SwapBoba then
			events.SwapBoba:FireServer(payload)
		end
	end,
	requestEquipBest = function(payload)
		if events.EquipBest then
			events.EquipBest:FireServer(payload)
		end
	end,
	requestUnlockSlot = function(payload)
		if events.UnlockSlot then
			events.UnlockSlot:FireServer(payload)
		end
	end,
	requestSellStoredBoba = function(payload)
		if events.SellStoredBoba then
			events.SellStoredBoba:FireServer(payload)
		end
	end,
	requestShake = function(payload)
		if events.ShakeBobas then
			events.ShakeBobas:FireServer(payload)
		end
	end,
})
local welcomeBack = WelcomeBackPopup.start(playerGui)
setChaseClearance = hud.setChaseClearance
local shakeChanged = player:GetAttributeChangedSignal("CameraShakeEnabled"):Connect(function()
	hud.setShakeEnabled(isShakeEnabled())
end)

local arrows = TutorialArrows.start()
local booths = BoothPrompts.start({ localPlayer = player, openModal = hud.openModal })
local remoteListeners: { [string]: RBXScriptConnection } = {}
local folderListeners: { RBXScriptConnection } = {}
local boundFolder: Folder? = nil

local function unbindRemote(name: string)
	local listener = remoteListeners[name]
	if listener then
		listener:Disconnect()
		remoteListeners[name] = nil
	end
	events[name] = nil
	if name == "RedeemCode" then
		local generation = redeemReplies[#redeemReplies]
		table.clear(redeemReplies)
		if generation then
			hud.showCodeResult(generation, nil)
		end
	end
end

local function bindRemote(remote: Instance)
	local name = remote.Name
	if
		remote.Parent ~= boundFolder
		or not remote:IsA("RemoteEvent")
		-- The shared definitions on older builds do not list UpdateSetting.
		or (name ~= "UpdateSetting" and Remotes.Definitions[name] ~= "RemoteEvent")
		or events[name] == remote
	then
		return
	end
	unbindRemote(name)
	events[name] = remote
	if remote.Name == "StateSync" then
		remoteListeners[name] = remote.OnClientEvent:Connect(function(payload: unknown)
			local snapshot = normalize(payload)
			sound.setEnabled(snapshot.settings.soundEnabled)
			weather.update(snapshot.activeEvent)
			hud.update(snapshot)
			welcomeBack.update(snapshot)
			arrows.update(snapshot)
			urgency.update(snapshot)
		end)
	elseif remote.Name == "RedeemCode" then
		remoteListeners[name] = remote.OnClientEvent:Connect(function(payload: unknown)
			local generation = table.remove(redeemReplies, 1)
			if generation then
				hud.showCodeResult(generation, payload)
			end
		end)
	elseif remote.Name == "EffectRevealed" then
		remoteListeners[name] = remote.OnClientEvent:Connect(function(payload: unknown)
			local boba = normalizeBoba(payload)
			if boba and boba.effect then
				hud.showEffectReveal(boba.bobaId, boba.effect)
			end
		end)
	elseif remote.Name == "Toast" then
		remoteListeners[name] = remote.OnClientEvent:Connect(function(payload: unknown, kind: unknown)
			local message = payload
			if type(payload) == "table" then
				local details = payload :: { [string]: unknown }
				message = rawget(details, "message") or rawget(details, "text")
				kind = kind or rawget(details, "kind")
			end
			if type(message) == "string" then
				local cue: SoundController.Cue? = SoundController.cueForToast(message)
				if cue ~= nil then
					sound.play(cue)
					if cue == "Place" then
						hud.pulseIncome()
					elseif cue == "Upgrade" then
						hud.pulseSpeed()
					elseif cue == "Collect" or cue == "Sell" then
						-- The server confirms earnings here. Save loads and passive income only sync state.
						local amount = tonumber(
							string.match(message, "^Collected (.+) cash%.$")
								or string.match(message, "^Sold for %$(.+)!$")
								or ""
						)
						if amount and amount > 0 then
							hud.pulseCash()
						end
					end
				end
			end
			if
				type(message) == "string"
				and message ~= ""
				and message ~= "Rush Hour has started!"
				and message ~= "Place your Boba on an empty pedestal at your cafe."
			then
				local displayMessage = string.gsub(message, "%f[%a]Barista%f[%A]", "Bobarista")
				displayMessage = string.gsub(displayMessage, "%f[%a]BARISTA%f[%A]", "BOBARISTA")
				hud.showToast(displayMessage)
				if message == "A storm zapped a Boba somewhere on the runway!" then
					weather.flashStorm()
				end
				urgency.onToast(message, if type(kind) == "string" then kind else nil)
			end
		end)
	end
end

local function unbindFolder()
	for _, listener in folderListeners do
		listener:Disconnect()
	end
	table.clear(folderListeners)
	for name in events do
		unbindRemote(name)
	end
	boundFolder = nil
end

local function bindFolder(folder: Instance)
	if
		folder.Name ~= "Remotes"
		or not folder:IsA("Folder")
		or folder.Parent ~= ReplicatedStorage
		or boundFolder == folder
	then
		return
	end
	unbindFolder()
	boundFolder = folder
	table.insert(folderListeners, folder.ChildAdded:Connect(bindRemote))
	table.insert(
		folderListeners,
		folder.ChildRemoved:Connect(function(remote)
			if boundFolder == folder and remote.Parent ~= folder and events[remote.Name] == remote then
				unbindRemote(remote.Name)
				local replacement = folder:FindFirstChild(remote.Name)
				if replacement then
					bindRemote(replacement)
				end
			end
		end)
	)
	for _, remote in folder:GetChildren() do
		bindRemote(remote)
	end
end

local function bindExistingFolder()
	local folder = ReplicatedStorage:FindFirstChild("Remotes")
	if folder then
		bindFolder(folder)
	end
end

local folderAdded = ReplicatedStorage.ChildAdded:Connect(bindFolder)
local folderRemoved = ReplicatedStorage.ChildRemoved:Connect(function(folder)
	if folder == boundFolder and folder.Parent ~= ReplicatedStorage then
		unbindFolder()
		bindExistingFolder()
	end
end)
bindExistingFolder()

script.Destroying:Connect(function()
	shakeChanged:Disconnect()
	Theme.setButtonClickHandler(nil)
	sound.destroy()
	stopCollectSigns()
	setChaseClearance = nil
	welcomeBack.destroy()
	folderAdded:Disconnect()
	folderRemoved:Disconnect()
	unbindFolder()
	hud.destroy()
	arrows.destroy()
	weather.destroy()
	coinWalls.destroy()
	urgency.destroy()
	booths.destroy()
end)
print("Steal a Boba client ready")
