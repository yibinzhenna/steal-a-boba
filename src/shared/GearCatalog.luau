--!strict

type HitGear = {
	id: string,
	kind: "hit",
	price: number,
	ownedByDefault: boolean,
	stunSeconds: number?,
	trapSeconds: number?,
	trapCooldownSeconds: number?,
	trapArmSeconds: number?,
	trapSpeedMultiplier: number?,
	trapSecondsByZone: { number }?,
}
type Shoe = { id: string, name: string, kind: "speed", price: number, ownedByDefault: boolean, speedMultiplier: number }
type Gear = HitGear | Shoe

local function shoe(id: string, name: string, price: number, multiplier: number): Shoe
	local entry: Shoe = {
		id = id,
		name = name,
		kind = "speed",
		price = price,
		ownedByDefault = false,
		speedMultiplier = multiplier,
	}
	return table.freeze(entry)
end

local shoes = table.freeze({
	shoe("Sneakers", "Sneakers", 1500, 1.1),
	shoe("RunningShoes", "Running Shoes", 28000, 1.25),
	shoe("RocketBoots", "Rocket Boots", 64000, 1.4),
	shoe("GalaxyKicks", "Galaxy Kicks", 190000, 1.6),
	shoe("CometKicks", "Comet Kicks", 206000, 1.75),
	shoe("BobaBlitz", "Boba Blitz", 510000, 1.83),
})
local entries: { [string]: Gear } = {
	BobaStrawBat = { id = "BobaStrawBat", kind = "hit", price = 0, ownedByDefault = true, stunSeconds = 1 },
	TapiocaTrap = {
		id = "TapiocaTrap",
		kind = "hit",
		price = 0,
		ownedByDefault = true,
		trapSeconds = 2,
		trapCooldownSeconds = 20,
		trapArmSeconds = 0.75,
		trapSpeedMultiplier = 0.3,
		trapSecondsByZone = table.freeze({ 2.0, 1.8, 1.6, 1.4, 1.2 }),
	},
}
for _, entry in entries do
	table.freeze(entry)
end
for _, entry in shoes do
	entries[entry.id] = entry
end

local function getGear(id: string): Gear?
	return entries[id]
end

local function getShoes(): { Shoe }
	return shoes
end

local function getSpeedMultiplier(equippedShoeId: string?): number
	local entry = equippedShoeId and getGear(equippedShoeId)
	return if entry and entry.kind == "speed" then entry.speedMultiplier else 1
end

return table.freeze({
	Gear = table.freeze(entries),
	getGear = getGear,
	getShoes = getShoes,
	getSpeedMultiplier = getSpeedMultiplier,
})
