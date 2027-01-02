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
local unlockCosts = { 0, 1500, 9000, 25000, 55000 }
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
		assert(zone.unlockCost == unlockCosts[index], "Wrong coin wall price in " .. id)
		assert(type(zone.name) == "string" and typeof(zone.color) == "Color3", "Invalid zone display data")
		assert(#zone.rarities == #zoneBands[index], "Wrong zone rarity count for " .. id)
		for bandIndex, rarity in zoneBands[index] do
			assert(zone.rarities[bandIndex] == rarity, "Wrong rarity band for " .. id)
		end
		zoneIndices[id] = index
		zoneCounts[id] = 0
	end
	local holdTimes = { 0, 0, 0.5, 0.75, 1, 1.5 }
	for index, id in rarityIds do
		local rarity = rarities[index]
		assert(rarity.id == id and rarity.vfxName == "RarityAura_" .. id, "Wrong rarity order or aura")
		assert(
			rarity.grabHoldTime == holdTimes[index] and catalog.getGrabHoldTime(id) == holdTimes[index],
			"Wrong pad grab hold time for " .. id
		)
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

	local costs = { 0, 400, 900, 1800, 3500, 6000, 9000, 13000, 18000, 24000, 32000, 45000, 70000, 150000, 300000 }
	local speeds = { 16, 18, 20, 23, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36 }
	local requiredTiers = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4 }
	assert(#catalog.SpeedLevels == #costs, "Expected 15 speed levels")
	local lastCost, lastSpeed = -1, 0
	for index, speed in catalog.SpeedLevels do
		assert(speed.level == index, "Wrong speed level order")
		assert(speed.requiredRebirth == requiredTiers[index], "Wrong speed rebirth gate at level " .. index)
		assert(speed.cost > lastCost and speed.cost < math.huge, "Speed costs must increase")
		assert(speed.walkSpeed > lastSpeed and speed.walkSpeed < math.huge, "Walk speed must increase")
		assert(
			speed.cost == costs[index] and speed.walkSpeed == speeds[index],
			"Wrong speed balance at level " .. index
		)
		lastCost, lastSpeed = speed.cost, speed.walkSpeed
	end

	local multipliers = { 1, 1.5, 2, 3, 4.5, 6.5, 9.5, 14 }
	assert(#catalog.RebirthTiers == #multipliers, "Expected eight rebirth tiers")
	assert(catalog.RebirthTiers[1].requiredCash == 0, "Starter rebirth tier must be free")
	local lastRequirement, lastMultiplier = -1, 0
	for index, rebirth in catalog.RebirthTiers do
		local requirement = rebirth.requiredCash
		assert(rebirth.tier == index - 1, "Wrong rebirth tier order")
		assert(requirement > lastRequirement and requirement < math.huge, "Rebirth requirements must increase")
		assert(
			rebirth.cashMultiplier > lastMultiplier and rebirth.cashMultiplier < math.huge,
			"Rebirth multipliers must increase"
		)
		assert(rebirth.cashMultiplier == multipliers[index], "Wrong rebirth multiplier")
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
	local speedUnlocks = { "9,10", "11,12", "13,14", "15" }
	for tier = -1, #catalog.RebirthTiers do
		assert(
			table.concat(catalog.getUnlockedSpeedLevels(tier), ",") == (speedUnlocks[tier] or ""),
			"Wrong speed unlocks"
		)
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
assert(catalog.StartingSlots == 4 and catalog.MaxSlots == 10, "Expected four starting seats and ten total")
do
	local path = "src/shared/CafeCatalog.luau"
	local source = fs.readFile(path)
	validateSource(path, source)
	local cafe = luau.load(source)()
	assert(cafe.MaxSlots == catalog.MaxSlots + 10, "The second floor adds ten seats")
	assert(cafe.getDisplayLimit(false) == 4 and cafe.getDisplayLimit(true) == 8, "Cafe display limits")
	-- Cash per second by tier from the #59 pacing simulation.
	local incomeByTier = { [0] = 763, 4_097, 13_535, 22_029, 34_286, 51_320, 77_192 }
	local floorMinutes = cafe.SecondFloorCost / incomeByTier[2] / 60
	assert(
		cafe.SecondFloorCost % 1 == 0 and floorMinutes >= 10 and floorMinutes <= 15,
		"Floor takes 10–15 minutes at T2"
	)
	assert(#cafe.Decorations == 8 and cafe.getDecoration("unknown") == nil and cafe.getDecoration(false) == nil)
	local decorationTiers = { 0, 1, 2, 3, 4, 5, 5, 6 }
	local previousPrice = 0
	local previousMinutes = 0
	local ids = {}
	for index, decoration in cafe.Decorations do
		assert(decoration.id:match("^[a-z_]+$") and #decoration.name > 0, "Decoration asset id and display name")
		assert(not table.find(ids, decoration.id) and cafe.getDecoration(decoration.id) == decoration)
		assert(decoration.price > previousPrice and decoration.price % 1 == 0, "Ascending cash prices")
		assert(decoration.bonus > 0 and table.isfrozen(decoration), "Positive, immutable decoration bonus")
		local minutes = decoration.price / incomeByTier[decorationTiers[index]] / 60
		assert(minutes > previousMinutes, "Decoration purchase times rise at their expected tiers")
		previousMinutes = minutes
		if index == 1 then
			assert(minutes >= 3 and minutes <= 5, "First decoration takes 3–5 minutes at T0")
		elseif index == #cafe.Decorations then
			assert(minutes >= 30 and minutes <= 40, "Last decoration takes 30–40 minutes at T6")
		end
		ids[index], previousPrice = decoration.id, decoration.price
	end
	local rawBonus = cafe.sumDisplayedBonuses(ids)
	assert(rawBonus > 0.5 and catalog.capDecorationBonus(rawBonus) == 0.5, "Decorations reach the shared +50% cap")
	local base = catalog.computeIncome(starterIds[1], "Normal", 0)
	assert(catalog.computeIncome(starterIds[1], "Normal", 0, nil, nil, 0.5, rawBonus) == base * 2)
	assert(catalog.computeIncome(starterIds[1], "Normal", 0, nil, nil, 0.2, 0.1) == base * (1 + 0.2 + 0.1))
end
for index, cost in { 1000, 5000, 15000, 40000, 100000, 250000 } do
	local slot = index + 4
	assert(catalog.SlotUnlockCosts[slot] == cost and catalog.getSlotUnlockCost(slot) == cost, "Wrong seat price")
end
for _, slot in { -1, 0, 1, 2, 3, 4, 5.5, 11, math.huge, 0 / 0 } do
	assert(catalog.getSlotUnlockCost(slot) == nil, "Expected no price outside the purchasable seats")
end
validateCatalog(catalog)
validateHelpers(catalog)

local levels = luau.load(fs.readFile("src/shared/BobaLevels.luau"))()
assert(levels.MaxLevel == 25 and levels.XpPerSecond == 1 and levels.MaxTotalXp == 9000)
for level = 1, levels.MaxLevel do
	local total = 15 * level * (level - 1)
	local cost = if level == levels.MaxLevel then 0 else 30 * level
	assert(levels.totalXpForLevel(level) == total and levels.xpCost(level) == cost, "Incorrect level curve")
	assert(levels.levelFromTotalXp(total) == level, "Exact threshold must advance level")
	assert(levels.incomeMultiplier(level) == 1 + 0.04 * (level - 1), "Incorrect level multiplier")
	local current, progress, remaining = levels.progress(total)
	assert(current == level and progress == 0 and remaining == cost, "Incorrect progress at threshold")
	if cost > 0 then
		current, progress, remaining = levels.progress(total + cost - 1)
		assert(current == level and progress == cost - 1 and remaining == 1, "Incorrect progress before level-up")
	end
end
assert(levels.levelFromTotalXp(1e10) == levels.MaxLevel, "XP must respect the level cap")
assert(
	catalog.computeIncome(starterIds[1], "Gold", 1, "Stormy", levels.incomeMultiplier(6))
		== catalog.getBoba(starterIds[1]).baseIncome * 5 * 1.2 * 1.5,
	"Level multiplier must stack with mutation, effect and rebirth"
)
assert(
	catalog.computeIncome(starterIds[1], "Gold", 1, "Stormy", levels.incomeMultiplier(6), 0.5)
		== catalog.getBoba(starterIds[1]).baseIncome * 5 * 1.2 * 1.5 * 1.5,
	"Index bonus belongs in the additive bonus group after rebirth"
)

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
	{ id = "Sneakers", name = "Sneakers", price = 1500, multiplier = 1.1, requiredRebirth = 0 },
	{ id = "RunningShoes", name = "Running Shoes", price = 15000, multiplier = 1.2, requiredRebirth = 0 },
	{ id = "RocketBoots", name = "Rocket Boots", price = 30000, multiplier = 1.3, requiredRebirth = 0 },
	{ id = "GalaxyKicks", name = "Galaxy Kicks", price = 60000, multiplier = 1.42, requiredRebirth = 1 },
	{ id = "CometKicks", name = "Comet Kicks", price = 120000, multiplier = 1.55, requiredRebirth = 2 },
	{ id = "BobaBlitz", name = "Boba Blitz", price = 500000, multiplier = 1.7, requiredRebirth = 3 },
}
local shoes = gear.getShoes()
assert(#shoes == #expectedShoes, "Expected six shoes")
local lastShoePrice, lastShoeMultiplier = 0, 1
for index, expected in expectedShoes do
	local shoe = shoes[index]
	assert(shoe.id == expected.id and shoe.name == expected.name and shoe == gear.getGear(expected.id), expected.id)
	assert(shoe.kind == "speed" and shoe.price == expected.price and shoe.ownedByDefault == false, shoe.id)
	assert(shoe.requiredRebirth == expected.requiredRebirth, "Wrong shoe rebirth gate for " .. shoe.id)
	assert(table.isfrozen(shoe) and gear.getSpeedMultiplier(shoe.id) == expected.multiplier, shoe.id)
	assert(shoe.price > lastShoePrice and shoe.speedMultiplier > lastShoeMultiplier, "Shoe upgrades must increase")
	lastShoePrice, lastShoeMultiplier = shoe.price, shoe.speedMultiplier
end
local shoeUnlocks = { "GalaxyKicks", "CometKicks", "BobaBlitz" }
for tier = -1, #catalog.RebirthTiers do
	assert(table.concat(gear.getUnlockedShoes(tier), ",") == (shoeUnlocks[tier] or ""), "Wrong shoe unlocks")
end
local topSpeed = catalog.SpeedLevels[#catalog.SpeedLevels].walkSpeed * lastShoeMultiplier
assert(math.abs(topSpeed - 61.2) < 0.001, "Expected a top uncarried speed of 61.2")
assert(topSpeed <= 62, "Top uncarried speed must be at most 62")

local levelSpend: { number } = { 0 }
for level = 2, #catalog.SpeedLevels do
	levelSpend[level] = levelSpend[level - 1] + catalog.SpeedLevels[level].cost
end

local shoeOptions = table.clone(shoes)
shoeOptions[0] = { price = 0, speedMultiplier = 1 }
-- Only the best owned shoe affects future steps: better shoes can be bought directly,
-- and buying a weaker shoe adds cost without increasing speed.
type SpeedState = { level: number, bestShoe: number }

local function cheapestSpeedStep(target: number, startingStates: { SpeedState }): (number, { SpeedState })
	local cheapest = math.huge
	local nextStates: { SpeedState } = {}
	for level, entry in catalog.SpeedLevels do
		for shoeIndex = 0, #shoes do
			local shoe = shoeOptions[shoeIndex]
			if entry.walkSpeed * shoe.speedMultiplier < target then
				continue
			end
			local cost = math.huge
			for _, start in startingStates do
				if level >= start.level and shoeIndex >= start.bestShoe then
					local shoeCost = if shoeIndex == start.bestShoe then 0 else shoe.price
					cost = math.min(cost, levelSpend[level] - levelSpend[start.level] + shoeCost)
				end
			end
			if cost == math.huge or cost > cheapest then
				continue
			end
			if cost < cheapest then
				cheapest = cost
				table.clear(nextStates)
			end
			table.insert(nextStates, { level = level, bestShoe = shoeIndex })
		end
	end
	assert(#nextStates > 0, "No path to speed " .. target)
	return cheapest, nextStates
end

local expectedIncome = { 51, 186, 429, 930, 2085 }
local function sixCupIncome(zoneIndex: number): number
	local cups = catalog.getBobasByZone(catalog.Zones[zoneIndex].id)
	local income = 0
	for _, cup in cups do
		income += catalog.computeIncome(cup.id, "Normal", 0)
	end
	local total = income / #cups * 6
	assert(total == expectedIncome[zoneIndex], "Unexpected Normal cup income from zone " .. zoneIndex)
	return total
end

local states: { SpeedState } = { { level = 1, bestShoe = 0 } }
local pacingBounds = { [2] = { 1.2, 2 }, [3] = { 1.8, 3 }, [4] = { 2.5, 4 }, [5] = { 3.5, 5 } }
for index = 2, #catalog.Zones do
	local cost, nextStates = cheapestSpeedStep(catalog.Zones[index].recommendedSpeed, states)
	local minutes = cost / (sixCupIncome(index - 1) * 60)
	local pacing = string.format("Zone %d costs %d cash and takes %.2f minutes", index, cost, minutes)
	local bounds = pacingBounds[index]
	assert(minutes >= bounds[1] and minutes <= bounds[2], pacing)
	print(pacing)
	states = nextStates
end

local endgameCost = cheapestSpeedStep(topSpeed, states)
local endgameMinutes = endgameCost / (sixCupIncome(#catalog.Zones) * 60)
local endgamePacing = string.format("Endgame costs %d cash and takes %.2f minutes", endgameCost, endgameMinutes)
assert(endgameMinutes > 6, endgamePacing)
print(endgamePacing)

assert(gear.TrapChargeCap == 3 and gear.StartingTrapCharges == 2, "Trap charge cap and starting balance")
local trapChargePrices = { 250, 1000, 2500, 5000, 10000 }
assert(#gear.TrapChargePrices == #catalog.Zones, "One trap charge price per zone")
for zone, price in trapChargePrices do
	assert(gear.TrapChargePrices[zone] == price and gear.getTrapChargePrice(zone) == price, "Zone trap charge price")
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
for _, name in { "StoreBoba", "EquipBoba", "SwapBoba", "EquipBest", "SellStoredBoba" } do
	assert(remotes.Definitions[name] == "RemoteEvent", "Missing inventory RemoteEvent " .. name)
end
assert(remotes.Definitions.ShakeBobas == "RemoteEvent", "Missing ShakeBobas RemoteEvent")
assert(remotes.Definitions.BuyGear == "RemoteEvent", "Missing BuyGear RemoteEvent")
assert(remotes.Definitions.EquipGear == "RemoteEvent", "Missing EquipGear RemoteEvent")
assert(remotes.Definitions.UnlockZone == "RemoteEvent", "Missing UnlockZone RemoteEvent")
assert(remotes.Definitions.UnlockSlot == "RemoteEvent", "Missing UnlockSlot RemoteEvent")
for _, name in { "BuySecondFloor", "BuyDecoration", "SetDecorationDisplayed" } do
	assert(remotes.Definitions[name] == "RemoteEvent", "Missing cafe RemoteEvent " .. name)
end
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
