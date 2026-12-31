--!strict

export type Decoration = {
	id: string,
	name: string,
	price: number,
	bonus: number,
}

local Decorations: { Decoration } = {
	table.freeze({ id = "tea_plant", name = "Tea Plant", price = 180_000, bonus = 0.03 }),
	table.freeze({ id = "menu_board", name = "Menu Board", price = 1_500_000, bonus = 0.04 }),
	table.freeze({ id = "pearl_lamp", name = "Pearl Lamp", price = 7_500_000, bonus = 0.05 }),
	table.freeze({ id = "matcha_fountain", name = "Matcha Fountain", price = 17_000_000, bonus = 0.06 }),
	table.freeze({ id = "taro_lantern", name = "Taro Lantern", price = 33_000_000, bonus = 0.07 }),
	table.freeze({ id = "golden_shaker", name = "Golden Shaker", price = 62_000_000, bonus = 0.08 }),
	table.freeze({ id = "tiger_statue", name = "Tiger Statue", price = 83_000_000, bonus = 0.09 }),
	table.freeze({ id = "galaxy_display", name = "Galaxy Display", price = 162_000_000, bonus = 0.12 }),
}

local byId: { [string]: Decoration } = {}
for _, decoration in Decorations do
	byId[decoration.id] = decoration
end

local function getDecoration(id: unknown): Decoration?
	return if type(id) == "string" then byId[id] else nil
end

local function getDisplayLimit(secondFloor: boolean): number
	return if secondFloor then 8 else 4
end

local function sumDisplayedBonuses(displayed: { string }): number
	local bonus = 0
	for _, id in displayed do
		local decoration = getDecoration(id)
		if decoration then
			bonus += decoration.bonus
		end
	end
	return bonus
end

return table.freeze({
	MaxSlots = 20,
	SecondFloorCost = 10_000_000,
	Decorations = table.freeze(Decorations),
	getDecoration = getDecoration,
	getDisplayLimit = getDisplayLimit,
	sumDisplayedBonuses = sumDisplayedBonuses,
})
