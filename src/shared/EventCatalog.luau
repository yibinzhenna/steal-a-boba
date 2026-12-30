--!strict

export type Event = {
	id: string,
	name: string,
	description: string,
	color: Color3,
	weight: number,
	incomeMultiplier: number?,
	walkSpeedMultiplier: number?,
	sellMultiplier: number?,
	shakeBonus: number?,
	mutationWeightMultiplier: number?,
	fogGiveUpDistance: number?,
}

local Events: { Event } = {
	{
		id = "SodaShower",
		name = "Soda Shower",
		description = "Fizzy soda rain! Some Bobas on the runway turn Fizzy.",
		color = Color3.fromRGB(142, 225, 86),
		weight = 2,
	},
	{
		id = "SnowDay",
		name = "Snow Day",
		description = "Snowy day! Bobas you grab might turn Frosty.",
		color = Color3.fromRGB(171, 222, 255),
		weight = 2,
	},
	{
		id = "HeatWave",
		name = "Heat Wave",
		description = "It's hot out! Your cafe earns 50% more cash.",
		color = Color3.fromRGB(255, 152, 68),
		weight = 1,
		incomeMultiplier = 1.5,
	},
	{
		id = "WindyDay",
		name = "Windy Day",
		description = "Catch the breeze and run 20% faster!",
		color = Color3.fromRGB(166, 228, 210),
		weight = 1,
		walkSpeedMultiplier = 1.2,
	},
	{
		id = "FoggyMorning",
		name = "Foggy Morning",
		description = "It's foggy! Get far enough ahead and Bobaristas lose you.",
		color = Color3.fromRGB(198, 199, 224),
		weight = 1,
		fogGiveUpDistance = 70,
	},
	{
		id = "SugarRush",
		name = "Sugar Rush",
		description = "Sweet deal! Sell Bobas for double cash.",
		color = Color3.fromRGB(255, 146, 192),
		weight = 1,
		sellMultiplier = 2,
	},
	{
		id = "LuckyRainbow",
		name = "Lucky Rainbow",
		description = "A lucky rainbow gives the Boba Shaker better odds!",
		color = Color3.fromRGB(255, 215, 90),
		weight = 1,
		shakeBonus = 0.15,
	},
	{
		id = "MeteorShower",
		name = "Meteor Shower",
		description = "Double cafe cash and more mutations on the runway!",
		color = Color3.fromRGB(172, 145, 255),
		weight = 0.5,
		incomeMultiplier = 2,
		mutationWeightMultiplier = 4,
	},
}

local byId: { [string]: Event } = {}
for _, event in Events do
	byId[event.id] = table.freeze(event)
end

local function getEvent(id: unknown): Event?
	return if type(id) == "string" then byId[id] else nil
end

local function getIncomeMultiplier(eventId: unknown): number
	local event = getEvent(eventId)
	return event and event.incomeMultiplier or 1
end

local function getWalkSpeedMultiplier(eventId: unknown): number
	local event = getEvent(eventId)
	return event and event.walkSpeedMultiplier or 1
end

local function getSellMultiplier(eventId: unknown): number
	local event = getEvent(eventId)
	return event and event.sellMultiplier or 1
end

local function getShakeBonus(eventId: unknown): number
	local event = getEvent(eventId)
	return event and event.shakeBonus or 0
end

local function getMutationWeightMultiplier(eventId: unknown): number
	local event = getEvent(eventId)
	return event and event.mutationWeightMultiplier or 1
end

local function getFogGiveUpDistance(eventId: unknown): number?
	local event = getEvent(eventId)
	return event and event.fogGiveUpDistance
end

return table.freeze({
	Events = table.freeze(Events),
	getEvent = getEvent,
	getIncomeMultiplier = getIncomeMultiplier,
	getWalkSpeedMultiplier = getWalkSpeedMultiplier,
	getSellMultiplier = getSellMultiplier,
	getShakeBonus = getShakeBonus,
	getMutationWeightMultiplier = getMutationWeightMultiplier,
	getFogGiveUpDistance = getFogGiveUpDistance,
})
