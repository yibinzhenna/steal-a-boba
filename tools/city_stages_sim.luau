--!strict
-- Standalone proposal. Run from the repository root with lune run tools/city_stages_sim.luau.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local catalog = luau.load(fs.readFile("src/shared/BobaCatalog.luau"), { environment = { Color3 = roblox.Color3 } })()
local gear = require("../src/shared/GearCatalog")
local cafes = require("../src/shared/CafeCatalog")
local levels = require("../src/shared/BobaLevels")
local shoes = gear.getShoes()
local speedLevels = catalog.SpeedLevels
local tiers = catalog.RebirthTiers

local zoneLength, nestX, nearOffset, wallInset = 176, 32, 12.96, 10
local plazaDistance, turnaroundSeconds, wakeSeconds = 60, 3, 0.4
local rebirthKeepCount, benchmarkSeats, indexPerSet = 3, 6, 0.05
local mutationWeights = { Normal = 88, Gold = 8, Diamond = 3, Rainbow = 0.9, Galaxy = 0.1 }

type CupSpec = { id: string, rarity: string, income: number, isNew: boolean, carryReference: string }
type Stage = {
	city: string,
	drink: string,
	id: string,
	wall: number,
	recommended: number,
	chase: number,
	scale: number,
	trap: number,
	requiredRebirth: number,
	cups: { CupSpec },
}

local function existing(id: string): CupSpec
	local cup = assert(catalog.getBoba(id), id)
	return { id = id, rarity = cup.rarity, income = cup.baseIncome, isNew = false, carryReference = id }
end

local function newCup(id: string, reference: string, income: number): CupSpec
	assert(not catalog.getBoba(id), "New ID already in catalog: " .. id)
	return { id = id, rarity = existing(reference).rarity, income = income, isNew = true, carryReference = reference }
end

local function stage(city, drink, id, wall, recommended, chase, scale, trap, requiredRebirth, cups): Stage
	return {
		city = city,
		drink = drink,
		id = id,
		wall = wall,
		recommended = recommended,
		chase = chase,
		scale = scale,
		trap = trap,
		requiredRebirth = requiredRebirth,
		cups = cups,
	}
end

local stages = {
	stage("Riverside", "Classic Milk Tea", "Zone1_MilkTea", 0, 16, 10.62, 1.20, 250, 0, {
		existing("classic_milk_tea"),
		newCup("vanilla_milk_tea", "classic_milk_tea", 11),
	}),
	stage("Diamond Bar", "Honey Pearl", "Zone2_Matcha", 3000, 18, 12.20, 1.24, 1000, 0, {
		existing("honey_pearl_tea"),
		newCup("honey_jasmine_boba", "honey_pearl_tea", 15),
	}),
	stage("Rowland Heights", "Matcha", "Zone3_Taro", 7000, 23, 15.40, 1.28, 2500, 0, {
		existing("matcha_latte"),
		existing("matcha_cream_boba"),
	}),
	stage("Garden Grove", "Vietnamese Coffee Boba", "Zone4_BrownSugar", 15000, 26, 17.00, 1.32, 5000, 0, {
		newCup("vietnamese_coffee_boba", "matcha_latte", 45),
		newCup("condensed_milk_coffee_boba", "matcha_latte", 54),
	}),
	stage("Irvine", "Taro", "Zone5_MidnightGalaxy", 18000, 30.9, 20.30, 1.36, 10000, 0, {
		existing("taro_pearl"),
		existing("ube_cloud_boba"),
	}),
	stage("Arcadia", "Brown Sugar", "Zone6_BrownSugar", 35000, 33.5, 20.80, 1.40, 15000, 0, {
		existing("brown_sugar_tiger"),
		existing("caramel_pearls"),
	}),
	stage("San Gabriel (626)", "Cheese Foam", "Zone7_CheeseFoam", 60000, 39.6, 24.60, 1.44, 22000, 0, {
		newCup("cheese_foam_boba", "brown_sugar_tiger", 180),
		newCup("roasted_oolong_cheese_foam", "brown_sugar_tiger", 200),
	}),
	stage("Milpitas", "Mango Pomelo", "Zone8_MangoPomelo", 95000, 43.5, 27.00, 1.48, 30000, 0, {
		newCup("mango_pomelo_boba", "brown_sugar_tiger", 210),
		newCup("coconut_mango_pomelo", "brown_sugar_tiger", 230),
	}),
	stage("San Jose", "Strawberry Matcha", "Zone9_StrawberryMatcha", 120000, 48, 28.50, 1.52, 40000, 0, {
		newCup("strawberry_matcha_boba", "midnight_galaxy", 240),
		newCup("strawberry_matcha_cream", "midnight_galaxy", 255),
	}),
	stage("Alhambra", "Lychee Oolong", "Zone10_LycheeOolong", 140000, 54, 32.00, 1.56, 52000, 0, {
		newCup("lychee_oolong_boba", "midnight_galaxy", 265),
		newCup("lychee_oolong_jelly", "midnight_galaxy", 280),
	}),
	stage("San Francisco", "Sunset Black Sesame", "Zone11_SunsetBlackSesame", 165000, 60, 35.00, 1.60, 66000, 0, {
		newCup("sunset_black_sesame", "midnight_galaxy", 290),
		newCup("black_sesame_cream", "midnight_galaxy", 310),
	}),
	stage("Koreatown LA", "Midnight Galaxy", "Zone12_MidnightGalaxy", 185000, 61.1, 36.00, 1.64, 82000, 5, {
		existing("midnight_galaxy"),
		existing("stardust_boba"),
	}),
}

type Run = {
	baseIncome: number,
	normalIncome: number,
	hold: number,
	returnPerStud: number,
	slowestCarry: number,
	padZ: number,
	distance: number,
}
local runs: { Run } = {}
local seenCups, seenZones = {}, {}
assert(#stages == 12 and #tiers == 8 and #speedLevels == 15, "Review proposal against the current ladders")
for index, spec in stages do
	assert(not seenZones[spec.id] and string.match(spec.id, "^Zone" .. index .. "_"), spec.id)
	seenZones[spec.id] = true
	local old = catalog.Zones[index]
	assert(not old or old.id == spec.id, "Changed legacy map ID")
	local padZ = (index - 0.5) * zoneLength - nearOffset
	local inner = math.sqrt(padZ ^ 2 + (nestX - nearOffset) ^ 2)
	local outer = math.sqrt(padZ ^ 2 + (nestX + nearOffset) ^ 2)
	local run = {
		baseIncome = 0,
		normalIncome = 0,
		hold = 0,
		returnPerStud = 0,
		slowestCarry = math.huge,
		padZ = padZ,
		distance = (inner + outer) / 2,
	}
	local totalWeight = 0
	local previous = stages[index - 1]
	if previous then
		assert(spec.wall > previous.wall and spec.trap > previous.trap and spec.scale > previous.scale, spec.id)
		assert(spec.chase > previous.chase and spec.recommended > previous.recommended, spec.id)
	end
	assert(#spec.cups > 0, spec.id)
	for _, cup in spec.cups do
		assert(not seenCups[cup.id], cup.id)
		seenCups[cup.id] = true
		local priorCup = if previous then previous.cups[#previous.cups] else nil
		assert(not priorCup or cup.income > priorCup.income, "Cup income regressed at " .. cup.id)
		run.normalIncome += cup.income / #spec.cups
		local pickWeight = if cup.rarity == "Common" then 80 else 20
		for _, mutation in catalog.Mutations do
			-- Reuse the live carry rule for the same rarity, including mutation penalties.
			local carry = catalog.getCarryMultiplier(cup.carryReference, mutation.id)
			local weight = pickWeight * assert(mutationWeights[mutation.id], mutation.id)
			totalWeight += weight
			run.baseIncome += weight * cup.income * mutation.incomeMultiplier
			run.hold += weight * catalog.getGrabHoldTime(cup.rarity)
			run.returnPerStud += weight / carry
			run.slowestCarry = math.min(run.slowestCarry, carry)
		end
	end
	assert(totalWeight > 0)
	run.baseIncome /= totalWeight
	run.hold /= totalWeight
	run.returnPerStud /= totalWeight
	runs[index] = run
end
for _, cup in catalog.Bobas do
	assert(seenCups[cup.id], "Dropped saved cup ID " .. cup.id)
end

local levelSpend = { 0 }
for level = 2, #speedLevels do
	local entry, previous = speedLevels[level], speedLevels[level - 1]
	assert(entry.cost > previous.cost and entry.walkSpeed > previous.walkSpeed, "Speed ladder regressed")
	assert(entry.requiredRebirth >= previous.requiredRebirth, "Speed gate regressed")
	levelSpend[level] = levelSpend[level - 1] + entry.cost
end
local noShoe = { id = "None", price = 0, speedMultiplier = 1, requiredRebirth = 0 }
local shoeOptions = table.clone(shoes)
shoeOptions[0] = noShoe
for index, shoe in shoes do
	local previous = shoeOptions[index - 1]
	assert(shoe.price > previous.price and shoe.speedMultiplier > previous.speedMultiplier, "Shoe ladder regressed")
	assert(shoe.requiredRebirth >= previous.requiredRebirth, "Shoe gate regressed")
end

local function speedCap(tier: number): number
	local bestLevel, bestShoe = speedLevels[1], noShoe
	for _, level in speedLevels do
		if level.requiredRebirth <= tier then
			bestLevel = level
		end
	end
	for _, shoe in shoes do
		if shoe.requiredRebirth <= tier then
			bestShoe = shoe
		end
	end
	return bestLevel.walkSpeed * bestShoe.speedMultiplier
end

local function highestStage(speed: number, maxStage: number, tier: number): number
	for index = maxStage, 1, -1 do
		local spec = stages[index]
		if speed + 1e-6 >= spec.recommended and tier >= spec.requiredRebirth then
			return index
		end
	end
	error("Below starter speed")
end

local function escapeMargin(index: number, speed: number, returnPerStud: number): number
	-- Same-route pursuit benchmark from #59, with no lead for the near pad.
	local run = runs[index]
	local carryTime = run.distance * returnPerStud / speed
	return run.distance - stages[index].chase * math.max(0, carryTime - wakeSeconds)
end

local function checkEscape(index: number, speed: number): (number, number)
	local run = runs[index]
	local typical = escapeMargin(index, speed, run.returnPerStud)
	local worst = escapeMargin(index, speed, 1 / run.slowestCarry)
	assert(
		speed * run.slowestCarry > stages[index].chase and worst > 5,
		"Near-pad chase infeasible at " .. stages[index].id
	)
	return typical, worst
end

-- Mirror gameplay_check's 2D clear-weather verifier with the proposed near pad geometry.
local function closestNearPadGap(index: number, speed: number): number
	local run, spec = runs[index], stages[index]
	local finish = run.padZ / speed
	local x, z, elapsed = 0, run.padZ + nearOffset, 0
	local closest = math.sqrt(2) * nearOffset
	while elapsed < finish do
		local nextTime = math.min(elapsed + 0.005, finish)
		local playerZ = run.padZ - speed * nextTime
		local dx, dz = nearOffset - x, playerZ - z
		local distance = math.sqrt(dx ^ 2 + dz ^ 2)
		local chase = math.max(0, nextTime - math.max(elapsed, wakeSeconds))
		local fraction = if distance > 0 then math.min(1, spec.chase * chase / distance) else 0
		x += dx * fraction
		z += dz * fraction
		closest = math.min(closest, distance * (1 - fraction))
		elapsed = nextTime
	end
	return closest
end

-- Same incremental frontier as catalog_check, with rebirth gates applied to each candidate.
type Build = { level: number, shoe: number }
local function cheapestStep(spec: Stage, tier: number, starting: { Build }): (number, { Build })
	local cheapest, nextBuilds = math.huge, {}
	for level, entry in speedLevels do
		for shoeIndex = 0, #shoes do
			local shoe = shoeOptions[shoeIndex]
			if
				entry.requiredRebirth > tier
				or shoe.requiredRebirth > tier
				or entry.walkSpeed * shoe.speedMultiplier + 1e-6 < spec.recommended
			then
				continue
			end
			local cost = math.huge
			for _, prior in starting do
				if level >= prior.level and shoeIndex >= prior.shoe then
					local shoeCost = if shoeIndex == prior.shoe then 0 else shoe.price
					cost = math.min(cost, levelSpend[level] - levelSpend[prior.level] + shoeCost)
				end
			end
			if cost == math.huge or cost > cheapest then
				continue
			end
			if cost < cheapest then
				cheapest = cost
				table.clear(nextBuilds)
			end
			table.insert(nextBuilds, { level = level, shoe = shoeIndex })
		end
	end
	assert(#nextBuilds > 0, "No reachable speed build for " .. spec.id)
	return cheapest, nextBuilds
end

print("### Cup roster")
print("| Stage | bobaId / assetName | Status | Rarity | Hold (s) | Base $/s |")
print("| ---: | --- | --- | --- | ---: | ---: |")
for index, spec in stages do
	for _, cup in spec.cups do
		print(
			string.format(
				"| %d | `%s` | %s | %s | %.2f | %d |",
				index,
				cup.id,
				if cup.isNew then "New" else "Existing",
				cup.rarity,
				catalog.getGrabHoldTime(cup.rarity),
				cup.income
			)
		)
	end
end

print("\n### Stage economy")
print(
	"| Stage | City | Drink | zoneId | Wall Z | Wall $ | Chase | Recommended | Scale | Trap $ | Bases $/s | Prev. $/s | Wall min |"
)
print("| ---: | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: |")
for index, spec in stages do
	local previous = runs[index - 1]
	local prevIncome = if previous then previous.normalIncome * benchmarkSeats else 0
	local minutes = if previous then spec.wall / (prevIncome * 60) else 0
	assert(not previous or (minutes >= 1 and minutes <= 2), "Wall pacing out of target at " .. spec.id)
	local bases = {}
	for _, cup in spec.cups do
		table.insert(bases, tostring(cup.income))
	end
	print(
		string.format(
			"| %d | %s | %s | `%s` | %s | %d | %.2f | %.2f | %.2f | %d | %s | %s | %s |",
			index,
			spec.city,
			spec.drink,
			spec.id,
			if previous then tostring((index - 1) * zoneLength + wallInset) else "—",
			spec.wall,
			spec.chase,
			spec.recommended,
			spec.scale,
			spec.trap,
			table.concat(bases, " / "),
			if previous then tostring(prevIncome) else "—",
			if previous then string.format("%.2f", minutes) else "—"
		)
	)
end

print("\n### Speed steps and escape")
print(
	"| Stage | Earliest speed tier | Wall gate | Earliest eligible | Example build | Speed step $ | Wall + step min | With eligible tier multiplier | At recommendation typical / slowest margin (studs) | At build slowest margin (studs) | Slowest near-pad closest gap (studs) |"
)
print("| ---: | --- | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |")
local frontier: { Build } = { { level = 1, shoe = 0 } }
for index, spec in stages do
	local tier = 0
	while tier < #tiers - 1 and speedCap(tier) + 1e-6 < spec.recommended do
		tier += 1
	end
	local eligible = math.max(tier, spec.requiredRebirth)
	local stepCost
	stepCost, frontier = cheapestStep(spec, eligible, frontier)
	local example = frontier[1]
	local shoe = shoeOptions[example.shoe]
	local actual = speedLevels[example.level].walkSpeed * shoe.speedMultiplier
	local typical, worst = checkEscape(index, spec.recommended)
	local _, actualWorst = checkEscape(index, actual)
	local nearGap = closestNearPadGap(index, spec.recommended * runs[index].slowestCarry)
	assert(nearGap > 5, "Near-pad route enters bonk range at " .. spec.id)
	local previous = runs[index - 1]
	local minutes = if previous then (spec.wall + stepCost) / (previous.normalIncome * benchmarkSeats * 60) else nil
	print(
		string.format(
			"| %d | T%d | T%d | T%d | Lv %d %s (%.2f) | %d | %s | %s | %.1f / %.1f | %.1f | %.1f |",
			index,
			tier,
			spec.requiredRebirth,
			eligible,
			example.level,
			shoe.id,
			actual,
			stepCost,
			if minutes then string.format("%.2f", minutes) else "—",
			if minutes then string.format("%.2f", minutes / tiers[eligible + 1].cashMultiplier) else "—",
			typical,
			worst,
			actualWorst,
			nearGap
		)
	)
	if index == #stages then
		assert(eligible >= 5 and eligible <= 7, "Final stage eligibility missed T5–T7")
	end
end

print("\n### Live speed and shoe gates")
print("| Tier | Newly offered Speed levels (speed; price) | Newly offered shoes (multiplier; price) |")
print("| --- | --- | --- |")
for _, tier in tiers do
	local levelLabels, shoeLabels = {}, {}
	for _, entry in speedLevels do
		if entry.requiredRebirth == tier.tier then
			table.insert(levelLabels, string.format("Lv %d (%g; $%d)", entry.level, entry.walkSpeed, entry.cost))
		end
	end
	for _, shoe in shoes do
		if shoe.requiredRebirth == tier.tier then
			table.insert(shoeLabels, string.format("%s (%.2fx; $%d)", shoe.id, shoe.speedMultiplier, shoe.price))
		end
	end
	print(
		string.format(
			"| T%d | %s | %s |",
			tier.tier,
			if #levelLabels > 0 then table.concat(levelLabels, ", ") else "—",
			if #shoeLabels > 0 then table.concat(shoeLabels, ", ") else "—"
		)
	)
end

type Cup = { baseIncome: number, xp: number }
type Cafe = {
	cash: number,
	speedLevel: number,
	shoe: number,
	seats: number,
	unlocked: number,
	cups: { Cup },
	secondFloor: boolean,
	decorations: { string },
}

local function cupIncome(cup: Cup): number
	return cup.baseIncome * levels.incomeMultiplier(levels.levelFromTotalXp(cup.xp))
end

local function income(cafe: Cafe, multiplier: number): number
	local total = 0
	for _, cup in cafe.cups do
		total += cupIncome(cup)
	end
	-- #59 discovers each set on reaching its wall. This is an optimistic Index assumption.
	local decoration = catalog.capDecorationBonus(cafes.sumDisplayedBonuses(cafe.decorations))
	return total * multiplier * (1 + cafe.unlocked * indexPerSet + decoration)
end

local function accrue(cafe: Cafe, multiplier: number, seconds: number): number
	local earnings = 0
	while seconds > 0 do
		local step = math.min(1, seconds)
		earnings += income(cafe, multiplier) * step
		for _, cup in cafe.cups do
			cup.xp = math.min(cup.xp + step * levels.XpPerSecond, levels.MaxTotalXp)
		end
		seconds -= step
	end
	return earnings
end

local function walkSpeed(cafe: Cafe): number
	return speedLevels[cafe.speedLevel].walkSpeed * shoeOptions[cafe.shoe].speedMultiplier
end

local function spend(cafe: Cafe, tier: number, multiplier: number, target: number, cafeUpgrades: boolean)
	while target - cafe.cash > income(cafe, multiplier) * 60 do
		local level = speedLevels[cafe.speedLevel + 1]
		local speedCost = if level and level.requiredRebirth <= tier then level.cost else math.huge
		local shoeCost, bestShoe = math.huge, cafe.shoe
		for index, shoe in shoes do
			if index > bestShoe and shoe.requiredRebirth <= tier and shoe.price <= cafe.cash then
				shoeCost, bestShoe = shoe.price, index
			end
		end
		local seatCost = if #cafe.cups == cafe.seats then catalog.SlotUnlockCosts[cafe.seats + 1] else nil
		local spec = stages[cafe.unlocked + 1]
		local wallCost = if spec
				and tier >= spec.requiredRebirth
				and walkSpeed(cafe) + 1e-6 >= spec.recommended
			then spec.wall
			else math.huge
		local floorCost = if cafeUpgrades
				and not cafe.secondFloor
				and cafe.seats == catalog.MaxSlots
			then cafes.SecondFloorCost
			else math.huge
		local nextDecoration = if cafeUpgrades and #cafe.decorations < cafes.getDisplayLimit(cafe.secondFloor)
			then cafes.Decorations[#cafe.decorations + 1]
			else nil
		local decorCost = if nextDecoration then nextDecoration.price else math.huge
		local cost = math.min(speedCost, shoeCost, seatCost or math.huge, wallCost, floorCost, decorCost)
		if cost > cafe.cash then
			break
		end
		cafe.cash -= cost
		if cost == speedCost then
			cafe.speedLevel += 1
		elseif cost == shoeCost then
			cafe.shoe = bestShoe
		elseif cost == seatCost then
			cafe.seats += 1
		elseif cost == wallCost then
			cafe.unlocked += 1
		elseif cost == floorCost then
			cafe.secondFloor, cafe.seats = true, cafes.MaxSlots
		else
			table.insert(cafe.decorations, assert(nextDecoration).id)
		end
	end
end

local function deposit(cafe: Cafe, baseIncome: number)
	local cup = { baseIncome = baseIncome, xp = 0 }
	if #cafe.cups < cafe.seats then
		table.insert(cafe.cups, cup)
		return
	end
	local lowestSlot, lowestIncome = 1, math.huge
	for slot, placed in cafe.cups do
		local current = cupIncome(placed)
		if current < lowestIncome then
			lowestSlot, lowestIncome = slot, current
		end
	end
	if baseIncome > lowestIncome then
		cafe.cups[lowestSlot] = cup
	end
end

local function trip(
	cafe: Cafe,
	tier: number,
	multiplier: number,
	target: number,
	cafeUpgrades: boolean
): (number, number)
	local departure = cafe.unlocked
	spend(cafe, tier, multiplier, target, cafeUpgrades)
	local planned, speed = cafe.unlocked, walkSpeed(cafe)
	local index = highestStage(speed, planned, tier)
	local run = runs[index]
	checkEscape(index, speed)
	local travel = (2 * plazaDistance + run.distance * (1 + run.returnPerStud)) / speed + run.hold
	cafe.unlocked = departure
	local earnings, walked = 0, 0
	for wallStage = departure + 1, planned do
		local wallZ = (wallStage - 1) * zoneLength + wallInset
		local crossing = (plazaDistance + run.distance * wallZ / run.padZ) / speed
		earnings += accrue(cafe, multiplier, crossing - walked)
		cafe.unlocked, walked = wallStage, crossing
	end
	earnings += accrue(cafe, multiplier, travel - walked)
	deposit(cafe, run.baseIncome)
	cafe.cash += earnings + accrue(cafe, multiplier, turnaroundSeconds)
	return travel + turnaroundSeconds, index
end

local function simulate(cafeUpgrades: boolean)
	local cafe: Cafe = {
		cash = 0,
		speedLevel = 1,
		shoe = 0,
		seats = catalog.StartingSlots,
		unlocked = 1,
		cups = {},
		secondFloor = false,
		decorations = {},
	}
	local firstFinalRun, previousEligible = nil, 0
	print(if cafeUpgrades then "\n### Rebirth pacing with cafe upgrades" else "\n### Rebirth pacing")
	print(
		"| Tier | Next | Next cash | Min | Max speed | Speed-only / gate-eligible stage | Highest run | Before $/s | Kept | Next first min $/s | Seats | Decorations |"
	)
	print("| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
	for index, tier in tiers do
		local nextTier = tiers[index + 1]
		local target = if nextTier then nextTier.requiredCash else math.huge
		local cap = speedCap(tier.tier)
		local speedOnly = #stages
		while cap + 1e-6 < stages[speedOnly].recommended do
			speedOnly -= 1
		end
		local eligible = highestStage(cap, #stages, tier.tier)
		assert(eligible >= previousEligible, "Eligible stages regressed")
		assert(not nextTier or (target > tier.requiredCash and nextTier.cashMultiplier > tier.cashMultiplier))
		previousEligible = eligible
		local elapsed, highestRun = 0, 0
		-- T7 has no rebirth target. Always run the final stage from the T7 reset.
		while if nextTier then cafe.cash < target else highestRun < #stages do
			assert(elapsed < 3 * 60 * 60, "Pacing sim failed to converge")
			local seconds, ran = trip(cafe, tier.tier, tier.cashMultiplier, target, cafeUpgrades)
			elapsed += seconds
			highestRun = math.max(highestRun, ran)
			if ran == #stages and firstFinalRun == nil then
				firstFinalRun = tier.tier
			end
		end
		local before, after, kept = income(cafe, tier.cashMultiplier), nil, nil
		if nextTier then
			table.sort(cafe.cups, function(a, b)
				local aIncome, bIncome = cupIncome(a), cupIncome(b)
				return if aIncome == bIncome then a.xp > b.xp else aIncome > bIncome
			end)
			while #cafe.cups > rebirthKeepCount do
				table.remove(cafe.cups)
			end
			kept = #cafe.cups
			cafe.cash, cafe.speedLevel = 0, 1
			local firstMinute = table.clone(cafe)
			firstMinute.cups = {}
			for _, cup in cafe.cups do
				table.insert(firstMinute.cups, table.clone(cup))
			end
			after = accrue(firstMinute, nextTier.cashMultiplier, 60) / 60
			assert(kept == rebirthKeepCount and before > 0 and after > 0, "Rebirth lost too much income")
		end
		assert(tier.tier ~= 0 or highestRun >= 3, "T0 must run stage 3 before rebirth")
		print(
			string.format(
				"| T%d | %s | %s | %.2f | %.2f | %d / %d | %d | %.2f | %s | %s | %d | %d |",
				tier.tier,
				if nextTier then "T" .. nextTier.tier else "Stage 12 run",
				if nextTier then tostring(target) else "—",
				elapsed / 60,
				cap,
				speedOnly,
				eligible,
				highestRun,
				before,
				if kept then tostring(kept) else "—",
				if after then string.format("%.2f", after) else "—",
				cafe.seats,
				#cafe.decorations
			)
		)
	end
	assert(firstFinalRun and firstFinalRun >= 5 and firstFinalRun <= 7, "First final-stage run missed T5–T7")
	print(string.format("\nFirst stage %d run at T%d.", #stages, firstFinalRun))
end

simulate(false)
simulate(true)

print("\n### Model constants and scale estimates")
print(
	string.format(
		"\nRunway: %d stages × %d studs = %d studs; first / final nest Z %.2f / %.2f; near pads %.2f studs toward Z 0.",
		#stages,
		zoneLength,
		#stages * zoneLength,
		zoneLength / 2,
		(#stages - 0.5) * zoneLength,
		nearOffset
	)
)
print(
	string.format(
		"\nPlaza %.0f studs each way; turnaround %.0f s; wake %.1f s. Index +%.0f%% per set; cap +%.0f%%. Benchmark %d seats.",
		plazaDistance,
		turnaroundSeconds,
		wakeSeconds,
		indexPerSet * 100,
		#stages * indexPerSet * 100,
		benchmarkSeats
	)
)
local hz, step, bases, pads, populatedPads = 60, 0.2, 6, 4, 3
print(
	string.format(
		"\nFrame %.2f ms at %d Hz; decision step %.1f s (%d Hz). Guards/frame %d → %d; guard visits/s %d → %d; decision visits/s %d → %d.",
		1000 / hz,
		hz,
		step,
		1 / step,
		#catalog.Zones,
		#stages,
		#catalog.Zones * hz,
		#stages * hz,
		#catalog.Zones / step,
		#stages / step
	)
)
print(
	string.format(
		"\nAt %d carriers: %d target comparisons/step, %d/s; %d pads, up to %d pad cups; station visits %d per full fill sweep.",
		bases,
		#stages * bases,
		#stages * bases / step,
		#stages * pads,
		#stages * populatedPads,
		#stages * pads
	)
)
local legacyDiscovery, cityDiscovery, cityCups, newCups = {}, {}, 0, 0
for _, spec in stages do
	for _, cup in spec.cups do
		cityCups += 1
		if cup.isNew then
			newCups += 1
		end
		for _, mutation in catalog.Mutations do
			local key = cup.id .. ":" .. mutation.id
			cityDiscovery[key] = true
			if not cup.isNew then
				legacyDiscovery[key] = true
			end
		end
	end
end
local legacyBytes = #serde.encode("json", legacyDiscovery)
local cityBytes = #serde.encode("json", cityDiscovery)
print(
	string.format(
		"\nIndex: %d cups (%d new); %d → %d discovery keys; JSON discovery object %d → %d bytes (+%d).",
		cityCups,
		newCups,
		#catalog.Bobas * #catalog.Mutations,
		cityCups * #catalog.Mutations,
		legacyBytes,
		cityBytes,
		cityBytes - legacyBytes
	)
)

local saveCadence, jointCount = 60, 6
local poseCalls = #stages * hz * jointCount
print(
	string.format(
		"\nPose upper bound: %d joint visits/s; a 12-float32 transform payload would be %.1f kB/s/client before encoding or overhead.",
		poseCalls,
		poseCalls * 12 * 4 / 1000
	)
)
print(
	string.format(
		"\nAt %d dirty players and %d s autosaves: %d writes/min and %.1f kB/min added logical discovery JSON.",
		bases,
		saveCadence,
		bases * 60 / saveCadence,
		(cityBytes - legacyBytes) * bases * 60 / saveCadence / 1000
	)
)
print(
	string.format(
		"\nFor $100/s before Index and decoration bonuses: $%.0f/s after one city set, $%.0f/s at full city Index, $%.0f/s at full Index plus capped decorations.",
		100 * (1 + indexPerSet),
		100 * (1 + #stages * indexPerSet),
		100 * (1 + #stages * indexPerSet + catalog.capDecorationBonus(math.huge))
	)
)

-- Representative normalized DataService shape, with the same owned cups for both formats.
local storageCap = 30 -- PlayerStateService.StorageCap
local function profileBytes(discoveries: { [string]: boolean }, cityFormat: boolean): number
	local profile = {
		version = if cityFormat then 2 else 1,
		cash = tiers[#tiers].requiredCash,
		pendingCash = 0,
		speedLevel = #speedLevels,
		rebirthLevel = #tiers - 1,
		unlockedZone = if cityFormat then #stages else #catalog.Zones,
		unlockedSlots = catalog.MaxSlots,
		secondFloor = true,
		ownedDecorations = {},
		displayedDecorations = {},
		pedestals = {},
		storage = {},
		nextBobaUid = cafes.MaxSlots + storageCap + 1,
		discovered = discoveries,
		tutorialDone = true,
		trapCharges = gear.TrapChargeCap,
		ownedGear = {},
		equippedShoe = shoes[#shoes].id,
		settings = { cameraShake = true, gearVisible = true, soundEnabled = true },
		redeemedCodes = {},
		lockedBy = "00000000-0000-0000-0000-000000000000",
		lockedAt = 1800000000,
		lastSeen = 1800000000,
		legacyCompletedSetCount = if cityFormat then #catalog.Zones else nil,
	}
	for _, decoration in cafes.Decorations do
		profile.ownedDecorations[decoration.id] = true
		table.insert(profile.displayedDecorations, decoration.id)
	end
	for id in gear.Gear do
		profile.ownedGear[id] = true
	end
	for uid = 1, cafes.MaxSlots + storageCap do
		local boba = catalog.Bobas[(uid - 1) % #catalog.Bobas + 1]
		local cup = {
			uid = uid,
			bobaId = boba.id,
			mutation = "Galaxy",
			effect = catalog.Effects[#catalog.Effects].id,
			xp = levels.MaxTotalXp,
			slot = if uid <= cafes.MaxSlots then uid else nil,
		}
		table.insert(if cup.slot then profile.pedestals else profile.storage, cup)
	end
	return #serde.encode("json", profile)
end

print(
	string.format(
		"\nRepresentative full profile JSON with %d placed cups, %d stored cups and all discoveries: %d B legacy → %d B city.",
		cafes.MaxSlots,
		storageCap,
		profileBytes(legacyDiscovery, false),
		profileBytes(cityDiscovery, true)
	)
)
