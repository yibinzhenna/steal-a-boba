--!strict

export type Event = { id: string, name: string, description: string, color: Color3, weight: number }

local Events: { Event } = {
	{
		id = "SodaShower",
		name = "Soda Shower",
		description = "Fizzy soda rain! Some Bobas on the runway turn Fizzy.",
		color = Color3.fromRGB(142, 225, 86),
		weight = 1,
	},
	{
		id = "SnowDay",
		name = "Snow Day",
		description = "Snowy day! Bobas you grab might turn Frosty.",
		color = Color3.fromRGB(171, 222, 255),
		weight = 1,
	},
}

local byId: { [string]: Event } = {}
for _, event in Events do
	byId[event.id] = table.freeze(event)
end

local function getEvent(id: unknown): Event?
	return if type(id) == "string" then byId[id] else nil
end

return table.freeze({ Events = table.freeze(Events), getEvent = getEvent })
