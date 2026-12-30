--!strict

local MAX_LEVEL = 25
local XP_PER_SECOND = 1
local XP_COST_PER_LEVEL = 30
local INCOME_BONUS_PER_LEVEL = 0.04

local function totalXpForLevel(level: number): number
	local previousLevels = math.clamp(level, 1, MAX_LEVEL) - 1
	return XP_COST_PER_LEVEL * previousLevels * (previousLevels + 1) / 2
end

local MAX_TOTAL_XP = totalXpForLevel(MAX_LEVEL)

local function xpCost(level: number): number
	return if level >= MAX_LEVEL then 0 else XP_COST_PER_LEVEL * level
end

local function levelFromTotalXp(totalXp: number): number
	local xp = math.clamp(totalXp, 0, MAX_TOTAL_XP)
	return math.floor((1 + math.sqrt(1 + 8 * xp / XP_COST_PER_LEVEL)) / 2)
end

local function progress(totalXp: number): (number, number, number)
	local level = levelFromTotalXp(totalXp)
	if level == MAX_LEVEL then
		return level, 0, 0
	end
	local xp = math.max(0, totalXp) - totalXpForLevel(level)
	return level, xp, xpCost(level) - xp
end

local function incomeMultiplier(level: number): number
	return 1 + INCOME_BONUS_PER_LEVEL * (math.clamp(level, 1, MAX_LEVEL) - 1)
end

return table.freeze({
	MaxLevel = MAX_LEVEL,
	MaxTotalXp = MAX_TOTAL_XP,
	XpPerSecond = XP_PER_SECOND,
	xpCost = xpCost,
	totalXpForLevel = totalXpForLevel,
	levelFromTotalXp = levelFromTotalXp,
	progress = progress,
	incomeMultiplier = incomeMultiplier,
})
