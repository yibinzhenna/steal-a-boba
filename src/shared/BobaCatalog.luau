--!strict

export type Rarity = "Common" | "Rare" | "Epic" | "Legendary" | "Mythic" | "Secret"

export type Zone = {
	id: string,
	index: number,
	unlockCost: number,
	name: string,
	rarities: { Rarity },
	baristaScale: number,
	chaseSpeed: number,
	recommendedSpeed: number,
	color: Color3,
}

export type Boba = {
	id: string,
	name: string,
	zoneId: string,
	rarity: Rarity,
	baseIncome: number,
	color: Color3,
	assetName: string,
}

export type Mutation = { id: string, incomeMultiplier: number, color: Color3, vfxName: string? }
export type Effect = { id: string, incomeMultiplier: number, color: Color3, vfxName: string }
export type SpeedLevel = { level: number, cost: number, walkSpeed: number, requiredRebirth: number }
export type RebirthTier = { tier: number, requiredCash: number, cashMultiplier: number }

local rgb = Color3.fromRGB

local StartingSlots = 4
local MaxSlots = 10
local SlotUnlockCosts: { [number]: number? } = table.freeze({
	[5] = 1000,
	[6] = 5000,
	[7] = 15000,
	[8] = 40000,
	[9] = 100000,
	[10] = 250000,
})

local function getSlotUnlockCost(slot: number): number?
	return SlotUnlockCosts[slot]
end

local Zones: { Zone } = {
	{
		id = "Zone1_MilkTea",
		index = 1,
		unlockCost = 0,
		name = "Milk Tea",
		rarities = { "Common", "Rare" },
		baristaScale = 1.2,
		chaseSpeed = 10.62,
		recommendedSpeed = 16,
		color = rgb(232, 192, 146),
	},
	{
		id = "Zone2_Matcha",
		index = 2,
		unlockCost = 1500,
		name = "Matcha",
		rarities = { "Epic" },
		baristaScale = 1.3,
		chaseSpeed = 18.8,
		recommendedSpeed = 25,
		color = rgb(146, 209, 96),
	},
	{
		id = "Zone3_Taro",
		index = 3,
		unlockCost = 9000,
		name = "Taro",
		rarities = { "Legendary" },
		baristaScale = 1.4,
		chaseSpeed = 23.0,
		recommendedSpeed = 32,
		color = rgb(194, 160, 224),
	},
	{
		id = "Zone4_BrownSugar",
		index = 4,
		unlockCost = 25000,
		name = "Brown Sugar",
		rarities = { "Mythic" },
		baristaScale = 1.5,
		chaseSpeed = 28.2,
		recommendedSpeed = 41,
		color = rgb(218, 146, 60),
	},
	{
		id = "Zone5_MidnightGalaxy",
		index = 5,
		unlockCost = 55000,
		name = "Midnight Galaxy",
		rarities = { "Secret" },
		baristaScale = 1.6,
		chaseSpeed = 32.8,
		recommendedSpeed = 50,
		color = rgb(62, 62, 128),
	},
}

local function cup(id: string, name: string, zone: Zone, rarity: Rarity, baseIncome: number, color: Color3): Boba
	return {
		id = id,
		name = name,
		zoneId = zone.id,
		rarity = rarity,
		baseIncome = baseIncome,
		color = color,
		assetName = id,
	}
end

local Bobas = {
	cup("classic_milk_tea", "Classic Milk Tea", Zones[1], "Common", 5, rgb(229, 188, 144)),
	cup("honey_pearl_tea", "Honey Pearl Tea", Zones[1], "Rare", 12, rgb(243, 197, 109)),
	cup("matcha_latte", "Matcha Latte", Zones[2], "Epic", 28, rgb(150, 193, 103)),
	cup("matcha_cream_boba", "Matcha Cream Boba", Zones[2], "Epic", 34, rgb(174, 217, 125)),
	cup("taro_pearl", "Taro Pearl", Zones[3], "Legendary", 65, rgb(187, 151, 219)),
	cup("ube_cloud_boba", "Ube Cloud Boba", Zones[3], "Legendary", 78, rgb(168, 130, 213)),
	cup("brown_sugar_tiger", "Brown Sugar Tiger", Zones[4], "Mythic", 145, rgb(195, 119, 57)),
	cup("caramel_pearls", "Caramel Pearls", Zones[4], "Mythic", 165, rgb(232, 159, 75)),
	cup("midnight_galaxy", "Midnight Galaxy", Zones[5], "Secret", 320, rgb(78, 68, 145)),
	cup("stardust_boba", "Stardust Boba", Zones[5], "Secret", 375, rgb(124, 103, 200)),
}

local Rarities: { { id: Rarity, vfxName: string, grabHoldTime: number } } = {
	{ id = "Common", vfxName = "RarityAura_Common", grabHoldTime = 0 },
	{ id = "Rare", vfxName = "RarityAura_Rare", grabHoldTime = 0 },
	{ id = "Epic", vfxName = "RarityAura_Epic", grabHoldTime = 0.5 },
	{ id = "Legendary", vfxName = "RarityAura_Legendary", grabHoldTime = 0.75 },
	{ id = "Mythic", vfxName = "RarityAura_Mythic", grabHoldTime = 1 },
	{ id = "Secret", vfxName = "RarityAura_Secret", grabHoldTime = 1.5 },
}

local Mutations: { Mutation } = {
	{ id = "Normal", incomeMultiplier = 1, color = rgb(245, 235, 218) },
	{ id = "Gold", incomeMultiplier = 1.5, color = rgb(255, 202, 64), vfxName = "Mutation_Gold" },
	{ id = "Diamond", incomeMultiplier = 2.25, color = rgb(131, 232, 248), vfxName = "Mutation_Diamond" },
	{ id = "Rainbow", incomeMultiplier = 3.5, color = rgb(255, 129, 183), vfxName = "Mutation_Rainbow" },
	{ id = "Galaxy", incomeMultiplier = 5, color = rgb(134, 107, 235), vfxName = "Mutation_Galaxy" },
}

local Effects: { Effect } = {
	{ id = "Fizzy", incomeMultiplier = 1.25, color = rgb(134, 225, 79), vfxName = "Effect_Fizzy" },
	{ id = "Frosty", incomeMultiplier = 2, color = rgb(167, 227, 255), vfxName = "Effect_Frosty" },
	{ id = "Spicy", incomeMultiplier = 3, color = rgb(235, 66, 54), vfxName = "Effect_Spicy" },
	{ id = "Stormy", incomeMultiplier = 4.5, color = rgb(255, 214, 71), vfxName = "Effect_Stormy" },
}

local SpeedLevels: { SpeedLevel } = {
	{ level = 1, cost = 0, walkSpeed = 16, requiredRebirth = 0 },
	{ level = 2, cost = 400, walkSpeed = 18, requiredRebirth = 0 },
	{ level = 3, cost = 900, walkSpeed = 20, requiredRebirth = 0 },
	{ level = 4, cost = 1800, walkSpeed = 23, requiredRebirth = 0 },
	{ level = 5, cost = 3500, walkSpeed = 26, requiredRebirth = 0 },
	{ level = 6, cost = 6000, walkSpeed = 27, requiredRebirth = 0 },
	{ level = 7, cost = 9000, walkSpeed = 28, requiredRebirth = 0 },
	{ level = 8, cost = 13000, walkSpeed = 29, requiredRebirth = 0 },
	{ level = 9, cost = 18000, walkSpeed = 30, requiredRebirth = 1 },
	{ level = 10, cost = 24000, walkSpeed = 31, requiredRebirth = 1 },
	{ level = 11, cost = 32000, walkSpeed = 32, requiredRebirth = 2 },
	{ level = 12, cost = 45000, walkSpeed = 33, requiredRebirth = 2 },
	{ level = 13, cost = 70000, walkSpeed = 34, requiredRebirth = 3 },
	{ level = 14, cost = 150000, walkSpeed = 35, requiredRebirth = 3 },
	{ level = 15, cost = 300000, walkSpeed = 36, requiredRebirth = 4 },
}

local RebirthTiers: { RebirthTier } = {
	{ tier = 0, requiredCash = 0, cashMultiplier = 1 },
	{ tier = 1, requiredCash = 75000, cashMultiplier = 1.5 },
	{ tier = 2, requiredCash = 1200000, cashMultiplier = 2 },
	{ tier = 3, requiredCash = 6750000, cashMultiplier = 3 },
	{ tier = 4, requiredCash = 15500000, cashMultiplier = 4.5 },
	{ tier = 5, requiredCash = 27500000, cashMultiplier = 6.5 },
	{ tier = 6, requiredCash = 47000000, cashMultiplier = 9.5 },
	{ tier = 7, requiredCash = 80000000, cashMultiplier = 14 },
}

local zonesById: { [string]: Zone } = {}
local bobasById: { [string]: Boba } = {}
local bobasByZone: { [string]: { Boba } } = {}
local bobasByRarity: { [string]: { Boba } } = {}
local mutationsById: { [string]: Mutation } = {}
local effectsById: { [string]: Effect } = {}
local emptyBobas: { Boba } = table.freeze({})

for _, zone in Zones do
	table.freeze(zone.rarities)
	table.freeze(zone)
	zonesById[zone.id] = zone
	bobasByZone[zone.id] = {}
end
local grabHoldTimes: { [Rarity]: number } = {}
for _, rarity in Rarities do
	table.freeze(rarity)
	bobasByRarity[rarity.id] = {}
	grabHoldTimes[rarity.id] = rarity.grabHoldTime
end
for _, boba in Bobas do
	table.freeze(boba)
	bobasById[boba.id] = boba
	table.insert(bobasByZone[boba.zoneId], boba)
	table.insert(bobasByRarity[boba.rarity], boba)
end
for _, mutation in Mutations do
	table.freeze(mutation)
	mutationsById[mutation.id] = mutation
end
for _, effect in Effects do
	table.freeze(effect)
	effectsById[effect.id] = effect
end
for _, speedLevel in SpeedLevels do
	table.freeze(speedLevel)
end
for _, rebirthTier in RebirthTiers do
	table.freeze(rebirthTier)
end
for _, groups in { bobasByZone, bobasByRarity } do
	for _, group in groups do
		table.freeze(group)
	end
end

local function getBoba(id: string): Boba?
	return bobasById[id]
end

local function getZone(id: string): Zone?
	return zonesById[id]
end

local function getBobasByZone(zoneId: string): { Boba }
	return bobasByZone[zoneId] or emptyBobas
end

local function getBobasByRarity(rarity: string): { Boba }
	return bobasByRarity[rarity] or emptyBobas
end

local function getMutation(id: string): Mutation?
	return mutationsById[id]
end

local carrySpeedPercentByRarity: { [Rarity]: number } = {
	Common = 80,
	Rare = 77,
	Epic = 74,
	Legendary = 71,
	Mythic = 68,
	Secret = 65,
}
local carryPenaltyPercentByMutation: { [string]: number } = {
	Normal = 0,
	Gold = 1,
	Diamond = 2,
	Rainbow = 3,
	Galaxy = 5,
}

local function getCarryMultiplier(bobaId: unknown, mutation: unknown): number
	local boba = if type(bobaId) == "string" then getBoba(bobaId) else nil
	local penalty = if type(mutation) == "string" then carryPenaltyPercentByMutation[mutation] else nil
	if not boba or penalty == nil then
		return 0.75
	end
	return math.max(60, carrySpeedPercentByRarity[boba.rarity] - penalty) / 100
end

local function getEffect(id: unknown): Effect?
	return if type(id) == "string" then effectsById[id] else nil
end

local function combinedMultiplier(mutation: Mutation?, effectId: string?): number
	local effect = getEffect(effectId)
	return (if mutation then mutation.incomeMultiplier else 1) + (if effect then effect.incomeMultiplier - 1 else 0)
end

local function getSellPrice(bobaId: unknown, mutationId: unknown, effectId: string?): number
	local boba = if type(bobaId) == "string" then getBoba(bobaId) else nil
	if not boba then
		return 0
	end
	local mutation = if type(mutationId) == "string" then getMutation(mutationId) else nil
	local multiplier = combinedMultiplier(mutation, effectId)
	return math.max(10, math.floor(boba.baseIncome * multiplier * 12))
end

local function getMutationIndex(mutationId: unknown): number?
	if type(mutationId) == "string" then
		for index, mutation in Mutations do
			if mutation.id == mutationId then
				return index
			end
		end
	end
	return nil
end

local function getNextMutation(mutationId: unknown): Mutation?
	local index = getMutationIndex(mutationId)
	return if index then Mutations[index + 1] else nil
end

local function getShakeSuccessChance(count: unknown): number
	if type(count) ~= "number" or not (count >= 3 and count < math.huge and count % 1 == 0) then
		return 0
	end
	if count == 3 then
		return 0.50
	elseif count == 4 then
		return 0.70
	elseif count == 5 then
		return 0.85
	end
	return 0.95
end

local function getSpeedLevel(level: number): SpeedLevel?
	return SpeedLevels[level]
end

local function getRebirthTier(tier: number): RebirthTier?
	return RebirthTiers[tier + 1]
end

local function getUnlockedSpeedLevels(tier: number): { number }
	local unlocked: { number } = {}
	if tier > 0 then
		for _, speed in SpeedLevels do
			if speed.requiredRebirth == tier then
				table.insert(unlocked, speed.level)
			end
		end
	end
	return unlocked
end

local function capDecorationBonus(bonus: number): number
	return math.clamp(bonus, 0, 0.5)
end

local function computeIncome(
	bobaId: string,
	mutationId: string,
	rebirthTier: number,
	effectId: string?,
	levelMultiplier: number?,
	indexBonus: number?,
	decorationBonus: number?
): number?
	local boba = getBoba(bobaId)
	local mutation = getMutation(mutationId)
	local rebirth = getRebirthTier(rebirthTier)
	if boba and mutation and rebirth then
		return boba.baseIncome
			* combinedMultiplier(mutation, effectId)
			* (levelMultiplier or 1)
			* rebirth.cashMultiplier
			* (1 + (indexBonus or 0) + capDecorationBonus(decorationBonus or 0))
	end
	return nil
end

return table.freeze({
	StartingSlots = StartingSlots,
	MaxSlots = MaxSlots,
	SlotUnlockCosts = SlotUnlockCosts,
	getSlotUnlockCost = getSlotUnlockCost,
	Zones = table.freeze(Zones),
	Bobas = table.freeze(Bobas),
	Rarities = table.freeze(Rarities),
	Mutations = table.freeze(Mutations),
	Effects = table.freeze(Effects),
	SpeedLevels = table.freeze(SpeedLevels),
	RebirthTiers = table.freeze(RebirthTiers),
	getBoba = getBoba,
	getZone = getZone,
	getBobasByZone = getBobasByZone,
	getBobasByRarity = getBobasByRarity,
	getGrabHoldTime = function(rarity: Rarity): number
		return grabHoldTimes[rarity]
	end,
	getMutation = getMutation,
	getCarryMultiplier = getCarryMultiplier,
	getEffect = getEffect,
	getSellPrice = getSellPrice,
	getMutationIndex = getMutationIndex,
	getNextMutation = getNextMutation,
	getShakeSuccessChance = getShakeSuccessChance,
	getSpeedLevel = getSpeedLevel,
	getRebirthTier = getRebirthTier,
	getUnlockedSpeedLevels = getUnlockedSpeedLevels,
	computeIncome = computeIncome,
	capDecorationBonus = capDecorationBonus,
})
