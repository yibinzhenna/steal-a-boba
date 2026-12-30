--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local PROJECT_PATH = "default.project.json"
local CATALOG_PATH = "src/shared/BobaCatalog.luau"
local FALLBACK_PATH = "src/server/AssetFallback.luau"
local REMOTES_PATH = "src/shared/Remotes.luau"
local BOOTSTRAP_PATH = "src/server/Bootstrap.server.luau"

local zoneIds = { "Zone1_MilkTea", "Zone2_Matcha", "Zone3_Taro", "Zone4_BrownSugar", "Zone5_MidnightGalaxy" }
local starterIds = { "classic_milk_tea", "matcha_latte", "taro_pearl", "brown_sugar_tiger", "midnight_galaxy" }
local zoneBands = { { "Common", "Rare" }, { "Epic" }, { "Legendary" }, { "Mythic" }, { "Secret" } }
local scales = { 1.2, 1.3, 1.4, 1.5, 1.6 }
local rarityIds = { "Common", "Rare", "Epic", "Legendary", "Mythic", "Secret" }
local mutationIds = { "Normal", "Gold", "Diamond", "Rainbow", "Galaxy" }

local function validateProject(project: any)
	local tree = project.tree
	assert(project.name == "steal-a-boba" and tree["$className"] == "DataModel", "Wrong project name or root")
	assert(tree.ReplicatedStorage.Shared["$path"] == "src/shared", "Wrong shared path")
	assert(tree.ServerScriptService.Server["$path"] == "src/server", "Wrong server path")
	assert(tree.StarterPlayer.StarterPlayerScripts.Client["$path"] == "src/client", "Wrong client path")

	for _, name in { "ReplicatedStorage", "Workspace", "Lighting", "StarterPlayer" } do
		assert(tree[name]["$ignoreUnknownInstances"] == true, name .. " must preserve unknown instances")
	end
	assert(
		tree.StarterPlayer.StarterPlayerScripts["$ignoreUnknownInstances"] == true,
		"Client parent must preserve unknown instances"
	)
	assert(tree.Workspace.Map == nil, "Map must be Studio-owned")
	assert(tree.ReplicatedStorage.Assets == nil, "Assets must be Studio-owned")
	assert(tree.ReplicatedStorage.Remotes == nil, "Remotes must be server-owned")
	for name in tree.Lighting do
		assert(name == "$ignoreUnknownInstances" or name == "$className", "Lighting contents must be Studio-owned")
	end
end

local function validateSource(path: string, source: string)
	local lower = string.lower(source)
	for _, word in { "rbxassetid", "robux", "gamepass", "developerproduct", "productid" } do
		assert(not string.find(lower, word, 1, true), path .. " contains " .. word)
	end

	if path == FALLBACK_PATH or path == REMOTES_PATH or path == BOOTSTRAP_PATH then
		assert(not string.find(source, ":%s*Destroy%s*%("), path .. " contains a Destroy call")
	end
	if path == FALLBACK_PATH then
		local findChild = string.find(source, ":%s*FindFirstChild%s*%(")
		local create = string.find(source, "Instance%.new%s*%(")
		assert(
			findChild and create and findChild < create,
			"AssetFallback must check for existing children before creating"
		)
	end
end

local function validateCatalog(catalog: any)
	local zones, bobas, rarities, mutations = catalog.Zones, catalog.Bobas, catalog.Rarities, catalog.Mutations
	assert(#zones == #zoneIds, "Expected 5 zones")
	assert(#bobas == 10, "Expected 10 bobas")
	assert(#rarities == #rarityIds, "Expected 6 rarities")
	assert(#mutations == #mutationIds, "Expected 5 mutations")

	local zoneIndices: { [string]: number } = {}
	local zoneCounts: { [string]: number } = {}
	local incomeBands: { [string]: { minimum: number, maximum: number } } = {}
	for index, id in zoneIds do
		local zone = zones[index]
		assert(zone.id == id and zone.index == index, "Wrong zone order or id")
		assert(zone.baristaScale == scales[index], "Wrong barista scale in " .. id)
		assert(type(zone.name) == "string" and typeof(zone.color) == "Color3", "Invalid zone display data")
		assert(#zone.rarities == #zoneBands[index], "Wrong zone rarity count for " .. id)
		for bandIndex, rarity in zoneBands[index] do
			assert(zone.rarities[bandIndex] == rarity, "Wrong rarity band for " .. id)
		end
		zoneIndices[id] = index
		zoneCounts[id] = 0
	end
	for index, id in rarityIds do
		local rarity = rarities[index]
		assert(rarity.id == id and rarity.vfxName == "RarityAura_" .. id, "Wrong rarity order or aura")
		incomeBands[id] = { minimum = math.huge, maximum = 0 }
	end

	local bobasById: { [string]: any } = {}
	for _, boba in bobas do
		local zoneIndex = zoneIndices[boba.zoneId]
		assert(zoneIndex, "Invalid boba zoneId")
		assert(table.find(zoneBands[zoneIndex], boba.rarity), "Invalid rarity for boba zone")
		assert(type(boba.id) == "string" and string.match(boba.id, "^[a-z][a-z0-9_]*$"), "Invalid boba id")
		assert(not bobasById[boba.id], "Duplicate boba id")
		assert(boba.assetName == boba.id, "Boba assetName must equal its id")
		assert(type(boba.name) == "string" and typeof(boba.color) == "Color3", "Invalid boba display data")
		assert(
			type(boba.baseIncome) == "number" and boba.baseIncome > 0 and boba.baseIncome < math.huge,
			"Invalid baseIncome"
		)
		bobasById[boba.id] = boba
		zoneCounts[boba.zoneId] += 1
		local band = incomeBands[boba.rarity]
		band.minimum = math.min(band.minimum, boba.baseIncome)
		band.maximum = math.max(band.maximum, boba.baseIncome)
	end
	for index, id in starterIds do
		local boba = bobasById[id]
		assert(boba and boba.zoneId == zoneIds[index], "Missing or misplaced starter " .. id)
		assert(zoneCounts[zoneIds[index]] == 2, "Expected two bobas in each zone")
	end
	local lastIncome = 0
	for _, id in rarityIds do
		local band = incomeBands[id]
		assert(band.maximum > 0, "Missing rarity " .. id)
		assert(band.minimum > lastIncome, "Income must increase by rarity")
		lastIncome = band.maximum
	end

	local raritySpeed = { 0.80, 0.77, 0.74, 0.71, 0.68, 0.65 }
	local mutationPenalty = { 0, 0.01, 0.02, 0.03, 0.05 }
	for _, boba in bobas do
		local rarityIndex = assert(table.find(rarityIds, boba.rarity))
		for index, mutation in mutationIds do
			local expected = raritySpeed[rarityIndex] - mutationPenalty[index]
			assert(
				math.abs(catalog.getCarryMultiplier(boba.id, mutation) - expected) < 1e-9,
				"Wrong carry multiplier for " .. boba.id .. " with " .. mutation
			)
		end
	end
	assert(catalog.getCarryMultiplier("midnight_galaxy", "Galaxy") == 0.60, "Secret Galaxy is at the carry floor")
	for _, invalid in { "unknown", 0 / 0, false, {} } do
		assert(catalog.getCarryMultiplier(invalid, "Normal") == 0.75, "Invalid Boba ID uses carry fallback")
		assert(catalog.getCarryMultiplier(starterIds[1], invalid) == 0.75, "Invalid mutation uses carry fallback")
	end
	assert(catalog.getCarryMultiplier(nil, "Normal") == 0.75, "Missing Boba ID uses carry fallback")
	assert(catalog.getCarryMultiplier(starterIds[1], nil) == 0.75, "Missing mutation uses carry fallback")

	local lastMutation = 0
	for index, id in mutationIds do
		local mutation = mutations[index]
		local multiplier = mutation.incomeMultiplier
		assert(mutation.id == id and typeof(mutation.color) == "Color3", "Wrong mutation order or color")
		assert(
			type(multiplier) == "number" and multiplier > lastMutation and multiplier < math.huge,
			"Mutation multipliers must increase"
		)
		if index == 1 then
			assert(multiplier == 1 and mutation.vfxName == nil, "Normal must have multiplier 1 and no VFX")
		else
			assert(mutation.vfxName == "Mutation_" .. id, "Wrong mutation VFX")
		end
		lastMutation = multiplier
	end

	local costs = { 0, 1000, 1450, 2100, 3050, 4400, 6400, 9300, 13500, 19550, 28350, 70000, 110000, 170000, 260000 }
	local speeds = { 16, 18, 20, 23, 26, 27, 28, 29, 30, 30.5, 31, 31.5, 32, 32.4, 32.8 }
	assert(#catalog.SpeedLevels == #costs, "Expected 15 speed levels")
	local lastCost, lastSpeed = -1, 0
	for index, speed in catalog.SpeedLevels do
		assert(speed.level == index, "Wrong speed level order")
		assert(speed.cost > lastCost and speed.cost < math.huge, "Speed costs must increase")
		assert(speed.walkSpeed > lastSpeed and speed.walkSpeed < math.huge, "Walk speed must increase")
		assert(
			speed.cost == costs[index] and speed.walkSpeed == speeds[index],
			"Wrong speed balance at level " .. index
		)
		lastCost, lastSpeed = speed.cost, speed.walkSpeed
	end

	assert(#catalog.RebirthTiers >= 2, "Missing rebirth upgrades")
	local lastRequirement, lastMultiplier = -1, 0
	for index, rebirth in catalog.RebirthTiers do
		local requirement = rebirth.requiredCash or rebirth.requiredSpeed
		assert(rebirth.tier == index - 1, "Wrong rebirth tier order")
		assert(requirement > lastRequirement and requirement < math.huge, "Rebirth requirements must increase")
		assert(
			rebirth.cashMultiplier > lastMultiplier and rebirth.cashMultiplier < math.huge,
			"Rebirth multipliers must increase"
		)
		assert(index ~= 1 or rebirth.cashMultiplier == 1, "Starting rebirth multiplier must be 1")
		lastRequirement, lastMultiplier = requirement, rebirth.cashMultiplier
	end
end

local function validateHelpers(catalog: any)
	for _, zone in catalog.Zones do
		assert(catalog.getZone(zone.id) == zone and #catalog.getBobasByZone(zone.id) == 2, "Broken zone lookup")
	end
	for _, speed in catalog.SpeedLevels do
		assert(catalog.getSpeedLevel(speed.level) == speed, "Broken speed lookup")
	end
	for _, boba in catalog.Bobas do
		assert(catalog.getBoba(boba.id) == boba, "Broken boba lookup")
		assert(table.find(catalog.getBobasByZone(boba.zoneId), boba), "Missing boba in zone lookup")
		assert(table.find(catalog.getBobasByRarity(boba.rarity), boba), "Missing boba in rarity lookup")
		for index, mutation in catalog.Mutations do
			assert(catalog.getMutation(mutation.id) == mutation, "Broken mutation lookup")
			assert(catalog.getNextMutation(mutation.id) == catalog.Mutations[index + 1], "Broken mutation ladder")
			local sellPrice = math.max(10, math.floor(boba.baseIncome * mutation.incomeMultiplier * 12))
			assert(catalog.getSellPrice(boba.id, mutation.id) == sellPrice, "Incorrect sell price")
			for _, rebirth in catalog.RebirthTiers do
				assert(catalog.getRebirthTier(rebirth.tier) == rebirth, "Broken rebirth lookup")
				local expected = boba.baseIncome * mutation.incomeMultiplier * rebirth.cashMultiplier
				assert(catalog.computeIncome(boba.id, mutation.id, rebirth.tier) == expected, "Incorrect income")
			end
		end
	end
	for _, income in
		{
			catalog.computeIncome("unknown", "Normal", 0) or 0,
			catalog.computeIncome(starterIds[1], "unknown", 0) or 0,
			catalog.computeIncome(starterIds[1], "Normal", -1) or 0,
		}
	do
		assert(income == 0, "Unknown income inputs must be safe")
	end
	local normalPrice = catalog.getSellPrice(starterIds[1], "Normal")
	assert(normalPrice > 0 and catalog.getSellPrice(starterIds[1], nil) == normalPrice, "Missing Normal sell price")
	assert(catalog.getSellPrice(starterIds[1], "unknown") == normalPrice, "Unknown mutation must sell as Normal")
	assert(catalog.getSellPrice(starterIds[1], 1) == normalPrice, "Non-string mutation must sell as Normal")
	for _, invalid in { "unknown", false, 1, {} } do
		assert(catalog.getSellPrice(invalid, "Gold") == 0, "Invalid Boba must sell for zero")
		assert(catalog.getNextMutation(invalid) == nil, "Invalid mutation must have no next tier")
	end
	assert(catalog.getSellPrice(nil, "Gold") == 0 and catalog.getNextMutation(nil) == nil, "Missing IDs must be safe")
	for count, chance in { [0] = 0, 0, 0, 0.50, 0.70, 0.85, 0.95, [10] = 0.95 } do
		assert(catalog.getShakeSuccessChance(count) == chance, "Incorrect Shaker chance for " .. count)
	end
	for _, invalid in { 3.5, 0 / 0, math.huge, -math.huge, "3", false } do
		assert(catalog.getShakeSuccessChance(invalid) == 0, "Invalid Shaker count must have zero chance")
	end
	assert(catalog.getShakeSuccessChance(nil) == 0, "Missing Shaker count must have zero chance")
end

local projectSource = fs.readFile(PROJECT_PATH)
validateSource(PROJECT_PATH, projectSource)
local project = serde.decode("json", projectSource)
validateProject(project)

local function verifySources(directory: string): number
	local compiled = 0
	for _, name in fs.readDir(directory) do
		local path = directory .. "/" .. name
		if fs.isDir(path) then
			compiled += verifySources(path)
		else
			local source = fs.readFile(path)
			validateSource(path, source)
			if string.match(name, "%.luau$") then
				luau.compile(source)
				compiled += 1
			end
		end
	end
	return compiled
end

local compiled = verifySources("src")
local catalogSource = fs.readFile(CATALOG_PATH)
local catalogEnv = { environment = { Color3 = roblox.Color3 } }
local catalog = luau.load(catalogSource, catalogEnv)()
validateCatalog(catalog)
validateHelpers(catalog)

local effects = catalog.Effects
local expectedEffects = {
	{ id = "Fizzy", multiplier = 1.25 },
	{ id = "Frosty", multiplier = 2 },
	{ id = "Spicy", multiplier = 3 },
	{ id = "Stormy", multiplier = 4.5 },
}
assert(table.isfrozen(effects) and #effects == #expectedEffects, "Expected four frozen effects")
for index, expected in expectedEffects do
	local effect = effects[index]
	assert(
		table.isfrozen(effect) and effect.id == expected.id and effect == catalog.getEffect(expected.id),
		expected.id
	)
	assert(effect.incomeMultiplier == expected.multiplier and effect.vfxName == "Effect_" .. expected.id, expected.id)
	assert(typeof(effect.color) == "Color3", "Missing effect color for " .. expected.id)
end
assert(catalog.getEffect("unknown") == nil and catalog.getEffect(nil) == nil, "Invalid effect lookup")

local events = luau.load(fs.readFile("src/shared/EventCatalog.luau"), catalogEnv)()
local expectedEvents = {
	SodaShower = { name = "Soda Shower", weight = 2 },
	SnowDay = { name = "Snow Day", weight = 2 },
	HeatWave = { name = "Heat Wave", weight = 1, incomeMultiplier = 1.5 },
	WindyDay = { name = "Windy Day", weight = 1, walkSpeedMultiplier = 1.2 },
	FoggyMorning = { name = "Foggy Morning", weight = 1, fogChaseSeconds = 6 },
	SugarRush = { name = "Sugar Rush", weight = 1, sellMultiplier = 2 },
	LuckyRainbow = { name = "Lucky Rainbow", weight = 1, shakeBonus = 0.15 },
	MeteorShower = { name = "Meteor Shower", weight = 0.5, incomeMultiplier = 2, mutationWeightMultiplier = 4 },
}
local modifiers = {
	{ field = "incomeMultiplier", helper = events.getIncomeMultiplier, neutral = 1 },
	{ field = "walkSpeedMultiplier", helper = events.getWalkSpeedMultiplier, neutral = 1 },
	{ field = "sellMultiplier", helper = events.getSellMultiplier, neutral = 1 },
	{ field = "shakeBonus", helper = events.getShakeBonus, neutral = 0 },
	{ field = "mutationWeightMultiplier", helper = events.getMutationWeightMultiplier, neutral = 1 },
	{ field = "fogChaseSeconds", helper = events.getFogChaseSeconds, neutral = nil },
}
assert(table.isfrozen(events) and table.isfrozen(events.Events) and #events.Events == 8, "Expected eight frozen events")
for _, event in events.Events do
	assert(table.isfrozen(event) and event == events.getEvent(event.id), "Frozen event lookup")
	local expected = assert(expectedEvents[event.id], "Unexpected weather event")
	assert(event.name == expected.name and event.weight == expected.weight, event.id)
	for _, modifier in modifiers do
		assert(event[modifier.field] == expected[modifier.field], event.id .. " catalog " .. modifier.field)
		assert(
			modifier.helper(event.id) == (expected[modifier.field] or modifier.neutral),
			event.id .. " helper " .. modifier.field
		)
	end
	expectedEvents[event.id] = nil
	assert(type(event.description) == "string" and #event.description > 0, "Missing event description")
	assert(typeof(event.color) == "Color3", "Invalid event color")
end
assert(events.getEvent(nil) == nil and events.getEvent("unknown") == nil, "Invalid event lookup")
for _, modifier in modifiers do
	assert(modifier.helper(nil) == modifier.neutral and modifier.helper("unknown") == modifier.neutral, modifier.field)
end
assert(events.getEvent("FoggyMorning").description == "It's foggy! Bobaristas lose you faster.", "Fog description")
assert(events.getFogChaseSeconds(123) == nil, "Invalid fog event ID has no chase limit")

-- Exercise the floor with a low-income Boba fixture because every live price exceeds $10.
local lowIncomeSource, replaced = string.gsub(catalogSource, "baseIncome = baseIncome,", "baseIncome = 0.5,", 1)
assert(replaced == 1, "Missing sell price fixture")
local lowIncomeCatalog = luau.load(lowIncomeSource, catalogEnv)()
local lowIncomeBoba = lowIncomeCatalog.Bobas[1]
assert(lowIncomeCatalog.getSellPrice(lowIncomeBoba.id, "Normal") == 10, "Sell price must floor at $10")

local gear = luau.load(fs.readFile("src/shared/GearCatalog.luau"))()
assert(table.isfrozen(gear) and table.isfrozen(gear.Gear) and table.isfrozen(gear.getShoes()), "Freeze gear data")
local expectedShoes = {
	{ id = "Sneakers", name = "Sneakers", price = 1500, multiplier = 1.1 },
	{ id = "RunningShoes", name = "Running Shoes", price = 24000, multiplier = 1.25 },
	{ id = "RocketBoots", name = "Rocket Boots", price = 65000, multiplier = 1.4 },
	{ id = "GalaxyKicks", name = "Galaxy Kicks", price = 110000, multiplier = 1.6 },
	{ id = "CometKicks", name = "Comet Kicks", price = 180000, multiplier = 1.75 },
	{ id = "BobaBlitz", name = "Boba Blitz", price = 400000, multiplier = 1.83 },
}
local shoes = gear.getShoes()
assert(#shoes == #expectedShoes, "Expected six shoes")
local lastShoePrice, lastShoeMultiplier = 0, 1
for index, expected in expectedShoes do
	local shoe = shoes[index]
	assert(shoe.id == expected.id and shoe.name == expected.name and shoe == gear.getGear(expected.id), expected.id)
	assert(shoe.kind == "speed" and shoe.price == expected.price and shoe.ownedByDefault == false, shoe.id)
	assert(table.isfrozen(shoe) and gear.getSpeedMultiplier(shoe.id) == expected.multiplier, shoe.id)
	assert(shoe.price > lastShoePrice and shoe.speedMultiplier > lastShoeMultiplier, "Shoe upgrades must increase")
	lastShoePrice, lastShoeMultiplier = shoe.price, shoe.speedMultiplier
end
assert(
	math.abs(catalog.SpeedLevels[#catalog.SpeedLevels].walkSpeed * lastShoeMultiplier - 60.024) < 0.001,
	"Expected a top uncarried speed of about 60"
)

local function cheapestSpeedCost(target: number): number
	local cheapest, upgradeCost = math.huge, 0
	for _, level in catalog.SpeedLevels do
		upgradeCost += level.cost
		if level.walkSpeed >= target then
			cheapest = math.min(cheapest, upgradeCost)
		end
		-- Shoes can be purchased directly, and only one pair contributes to speed.
		for _, shoe in shoes do
			if level.walkSpeed * shoe.speedMultiplier >= target then
				cheapest = math.min(cheapest, upgradeCost + shoe.price)
			end
		end
	end
	return cheapest
end

local expectedIncome = { 51, 186, 429, 930 }
for index = 2, #catalog.Zones do
	local previousCups = catalog.getBobasByZone(catalog.Zones[index - 1].id)
	local income = 0
	for _, cup in previousCups do
		income += catalog.computeIncome(cup.id, "Normal", 0)
	end
	local sixCupIncome = income / #previousCups * 6
	assert(sixCupIncome == expectedIncome[index - 1], "Unexpected Normal cup income from the preceding zone")
	local zone = catalog.Zones[index]
	local minutes = cheapestSpeedCost(zone.recommendedSpeed) / sixCupIncome / 60
	assert(math.abs(minutes - index) <= 0.75, string.format("%s pacing is %.2f minutes", zone.id, minutes))
end

local bat, trap = gear.getGear("BobaStrawBat"), gear.getGear("TapiocaTrap")
assert(bat.id == "BobaStrawBat" and bat.kind == "hit" and bat.price == 0 and bat.stunSeconds == 1, "Starter bat")
assert(
	trap.id == "TapiocaTrap"
		and trap.kind == "hit"
		and trap.price == 0
		and trap.trapSeconds == 2
		and trap.trapCooldownSeconds == 20
		and trap.trapArmSeconds == 0.75
		and trap.trapSpeedMultiplier == 0.3,
	"Tapioca Trap"
)
assert(
	table.isfrozen(trap.trapSecondsByZone) and #trap.trapSecondsByZone == #catalog.Zones,
	"Frozen trap zone durations"
)
for index, seconds in { 2, 1.8, 1.6, 1.4, 1.2 } do
	assert(trap.trapSecondsByZone[index] == seconds, "Trap duration for zone " .. index)
end
assert(
	bat.ownedByDefault and trap.ownedByDefault and table.isfrozen(bat) and table.isfrozen(trap),
	"Freeze starter gear"
)
assert(gear.getGear("unknown") == nil, "Unknown gear lookup")
assert(gear.getSpeedMultiplier(nil) == 1 and gear.getSpeedMultiplier("unknown") == 1, "Default shoe multiplier")
assert(gear.getSpeedMultiplier(bat.id) == 1 and gear.getSpeedMultiplier(trap.id) == 1, "Hit gear does not affect speed")

local remotes = luau.load(fs.readFile(REMOTES_PATH))()
assert(remotes.Definitions.SellBoba == "RemoteEvent", "Missing SellBoba RemoteEvent")
assert(remotes.Definitions.ShakeBobas == "RemoteEvent", "Missing ShakeBobas RemoteEvent")
assert(remotes.Definitions.BuyGear == "RemoteEvent", "Missing BuyGear RemoteEvent")
assert(remotes.Definitions.EquipGear == "RemoteEvent", "Missing EquipGear RemoteEvent")
assert(remotes.Definitions.EffectRevealed == "RemoteEvent", "Missing EffectRevealed RemoteEvent")

local function copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local result = {}
	for key, child in value do
		result[key] = copy(child)
	end
	return result
end

local rejected = 0
local function expectRejected(reason: string, validate: () -> ())
	local ok, failure = pcall(validate)
	assert(not ok and string.find(tostring(failure), reason, 1, true), "Expected rejection for " .. reason)
	rejected += 1
end

local function rejectCatalog(reason: string, mutate: (any) -> ())
	local changed = copy(catalog)
	mutate(changed)
	expectRejected(reason, function()
		validateCatalog(changed)
	end)
end

rejectCatalog("Invalid boba zoneId", function(data)
	data.Bobas[1].zoneId = "unknown"
end)
rejectCatalog("Duplicate boba id", function(data)
	data.Bobas[2].id = data.Bobas[1].id
end)
rejectCatalog("Invalid baseIncome", function(data)
	data.Bobas[1].baseIncome = 0
end)
rejectCatalog("Expected 5 mutations", function(data)
	table.remove(data.Mutations)
end)
rejectCatalog("Normal must have multiplier 1", function(data)
	data.Mutations[1].incomeMultiplier = 1.25
end)
rejectCatalog("Speed costs must increase", function(data)
	data.SpeedLevels[2].cost = data.SpeedLevels[1].cost
end)
expectRejected("Workspace must preserve unknown instances", function()
	local changed = copy(project)
	changed.tree.Workspace["$ignoreUnknownInstances"] = nil
	validateProject(changed)
end)
expectRejected("contains rbxassetid", function()
	validateSource(CATALOG_PATH, fs.readFile(CATALOG_PATH) .. '\nreturn "rbxassetid://1"')
end)
expectRejected("contains a Destroy call", function()
	validateSource(FALLBACK_PATH, fs.readFile(FALLBACK_PATH) .. "\nscript:Destroy()")
end)

print(
	string.format(
		"Verified %d zones, %d bobas, %d mutations, %d Luau files, and %d negative cases",
		#catalog.Zones,
		#catalog.Bobas,
		#catalog.Mutations,
		compiled,
		rejected
	)
)
print("catalog_check: OK")
