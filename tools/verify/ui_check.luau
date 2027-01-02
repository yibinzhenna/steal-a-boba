--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

type Sources = { [string]: string }

local clientPath = "src/client/"
local files = {
	"init.client.luau",
	"UITheme.luau",
	"HUDController.luau",
	"WelcomeBackPopup.luau",
	"BoothPrompts.luau",
	"RebirthModal.luau",
	"IndexModal.luau",
	"InventoryModal.luau",
	"CafeModal.luau",
	"ShopModal.luau",
	"GearModal.luau",
	"SellModal.luau",
	"ShakerModal.luau",
	"TutorialArrows.luau",
	"HeistUrgency.luau",
	"SoundController.luau",
	"WeatherController.luau",
	"CoinWallController.luau",
}
local definitions = luau.load(fs.readFile("src/shared/Remotes.luau"))().Definitions
local banned = {
	"rbxasset",
	"assetid",
	"assetdelivery.roblox.com",
	"marketplace.roblox.com/asset",
	"roblox.com/asset",
	"robux",
	"gamepass",
	"game pass",
	"developerproduct",
	"developer product",
	"productid",
	"premium currency",
	"marketplaceservice",
}
local forbiddenCodepoints = {
	{ 0x1100, 0x11FF }, -- Hangul Jamo
	{ 0x2E80, 0x2FFF }, -- CJK radicals and description characters
	{ 0x3000, 0x31FF }, -- CJK punctuation, kana, Bopomofo and Hangul compatibility Jamo
	{ 0x3200, 0x33FF }, -- Enclosed CJK letters and CJK compatibility
	{ 0x3400, 0x4DBF }, -- Han extension A
	{ 0x4E00, 0x9FFF }, -- Han
	{ 0xA960, 0xA97F }, -- Hangul Jamo extended A
	{ 0xAC00, 0xD7FF }, -- Hangul syllables and Jamo extended B
	{ 0xF900, 0xFAFF }, -- Han compatibility ideographs
	{ 0xFE30, 0xFE4F }, -- CJK compatibility forms
	{ 0xFF00, 0xFFEF }, -- Halfwidth and fullwidth forms
	{ 0x1AFF0, 0x1B16F }, -- Kana supplements
	{ 0x20000, 0x2FFFF }, -- Han extensions and compatibility supplement
	{ 0x30000, 0x323AF }, -- Han extensions G and H
}
local artNames = { "cup", "coin", "straw", "pearl", "lid" }
local mutations = { "Normal", "Gold", "Diamond", "Rainbow", "Galaxy" }
local allowedRequests = { UpgradeSpeed = true, Rebirth = true }
local inventoryRequests = {
	StoreBoba = "requestStoreBoba",
	EquipBoba = "requestEquipBoba",
	SwapBoba = "requestSwapBoba",
	EquipBest = "requestEquipBest",
	UnlockSlot = "requestUnlockSlot",
	SellStoredBoba = "requestSellStoredBoba",
}
local cafeRequests = {
	BuySecondFloor = "requestBuySecondFloor",
	BuyDecoration = "requestBuyDecoration",
	SetDecorationDisplayed = "requestSetDecorationDisplayed",
}
local payloadRequests = {
	SellBoba = "requestSell",
	ShakeBobas = "requestShake",
	BuyGear = "requestBuyGear",
	EquipGear = "requestEquipGear",
	UpdateSetting = "requestSetting",
	RedeemCode = "requestRedeemCode",
}
for remote, callback in inventoryRequests do
	payloadRequests[remote] = callback
end
for remote, callback in cafeRequests do
	payloadRequests[remote] = callback
end
local inventoryTitle = "INVENTORY"
local shopTitle = "ROBUX SHOP"
local speedShopTitle = "SPEED SHOP"
local sellTitle = "SELL BOBAS"
local shakerTitle = "BOBA SHAKER"

local function expect(source: string, fragment: string, reason: string)
	assert(string.find(source, fragment, 1, true), reason .. " missing " .. fragment)
end

local function checkFrameName(file: string, name: string)
	local words = string.lower((string.gsub(name, "(%l)(%u)", "%1 %2")))
	for _, word in artNames do
		assert(not string.find(words, "%f[%a]" .. word .. "%f[^%a]"), file .. " decorative frame " .. name)
	end
end

local function validateSource(file: string, source: string)
	if string.match(file, "%.luau$") then
		assert(string.match(source, "^%-%-!strict\r?\n"), file .. " missing --!strict")
		luau.compile(source)
	end
	local lower = string.lower(source)
	for _, phrase in banned do
		assert(not string.find(lower, phrase, 1, true), file .. " banned text " .. phrase)
	end
	for _, word in { "brainrot", "egg", "eggs" } do
		assert(not string.find(lower, "%f[%a]" .. word .. "%f[^%a]"), file .. " forbidden UI copy " .. word)
	end
	for _, coreGui in { "Backpack", "All" } do
		local call = "SetCoreGuiEnabled%s*%(%s*Enum%s*%.%s*CoreGuiType%s*%.%s*" .. coreGui .. "%s*,%s*false%s*,?%s*%)"
		assert(not string.find(source, call), file .. " disables CoreGui " .. coreGui)
	end
	for _, codepoint in utf8.codes(source) do
		for _, range in forbiddenCodepoints do
			assert(codepoint < range[1] or codepoint > range[2], file .. " contains CJK characters")
		end
	end

	for variable in string.gmatch(source, "local%s+([%w_]+)%s*=%s*Instance%.new%s*%(%s*['\"]Frame['\"]") do
		checkFrameName(file, variable)
		for name in string.gmatch(source, "%f[%w_]" .. variable .. "%.Name%s*=%s*['\"]([^'\"]+)['\"]") do
			checkFrameName(file, name)
		end
	end
	for name in string.gmatch(source, "Theme%.panel%s*%(%s*[^,]+,%s*['\"]([^'\"]+)['\"]") do
		checkFrameName(file, name)
	end
end

local function validateRemotes(sources: Sources)
	local requests: { [string]: number } = {}
	local function checkEvent(name: string)
		assert(name == "UpdateSetting" or definitions[name] == "RemoteEvent", "unknown remote " .. name)
	end
	for file, source in sources do
		for name in string.gmatch(source, "remote%.Name%s*==%s*['\"]([^'\"]+)['\"]") do
			checkEvent(name)
		end
		for name in string.gmatch(source, "%f[%w_]events%.([%w_]+)") do
			checkEvent(name)
		end
		for name in string.gmatch(source, "%f[%w_]events%s*%[%s*['\"]([^'\"]+)['\"]") do
			checkEvent(name)
		end
		for name in string.gmatch(source, "Remotes%.getRemote%s*%(%s*['\"]([^'\"]+)['\"]") do
			assert(name ~= "UnlockZone", "UnlockZone lookup must not yield")
			checkEvent(name)
			assert(name ~= "UpdateSetting", "UpdateSetting lookup must not yield")
		end
		assert(
			not string.find(source, ":WaitForChild%s*%(%s*['\"]UpdateSetting['\"]"),
			"UpdateSetting lookup must not yield"
		)
		assert(
			not string.find(source, ":WaitForChild%s*%(%s*['\"]EffectRevealed['\"]"),
			"EffectRevealed lookup must not yield"
		)
		assert(not string.find(source, ":WaitForChild%s*%(%s*['\"]UnlockZone['\"]"), "UnlockZone lookup must not yield")
		for name in string.gmatch(source, "%.Remotes%.([%w_]+)") do
			checkEvent(name)
		end
		for _, method in { "FindFirstChild", "WaitForChild" } do
			local lookup = "%f[%w_][Rr]emotes?%s*:%s*" .. method .. "%s*%(%s*['\"]([^'\"]+)['\"]"
			for name in string.gmatch(source, lookup) do
				checkEvent(name)
			end
		end

		assert(not string.find(source, "InvokeServer", 1, true), file .. " has an unsupported server invocation")
		local found = 0
		for name in string.gmatch("\n" .. source, "\n[ \t]*events%.([%w_]+)%s*:%s*FireServer%s*%(%s*%)") do
			assert(allowedRequests[name], "disallowed request " .. name)
			requests[name] = (requests[name] or 0) + 1
			found += 1
		end
		if file == "init.client.luau" then
			for name, callback in payloadRequests do
				local receiver = "events%." .. name
				local sendPath = "\n[ \t]*"
					.. callback
					.. "%s*=%s*function%s*%(%s*payload"
					.. (if name == "RedeemCode" then ",%s*generation" else "")
					.. "%s*%)%s*if%s+"
					.. receiver
					.. "%s+then%s+"
					.. (if name == "RedeemCode" then "table%.insert%(%s*redeemReplies,%s*generation%s*%)%s+" else "")
					.. receiver
					.. "%s*:%s*FireServer%s*%(%s*payload%s*%)"
					.. (if name == "RedeemCode" then "%s*return true%s+end%s+return false%s+end" else "%s*end%s+end")
				local _, count = string.gsub(source, sendPath, "")
				found += count
				requests[name] = count
			end
		end
		if file == "HeistUrgency.luau" then
			expect(source, 'local dropRemote = Remotes.getRemote("DropBoba")', "DropBoba lookup")
			expect(source, "dropRemote:FireServer()", "DropBoba request with no arguments")
			found += 1
		end
		if file == "CoinWallController.luau" then
			local _, count =
				string.gsub(source, "unlockRemote:FireServer%s*%(%s*{%s*zoneIndex%s*=%s*[%w_]+%s*}%s*%)", "")
			assert(count == 1, "expected one UnlockZone request with a zoneIndex payload")
			found += count
		end
		local _, fireCount = string.gsub(source, "%f[%w_]FireServer%f[^%w_]", "")
		assert(fireCount == found, file .. " has an unsupported request receiver or arguments")
	end
	for request in allowedRequests do
		assert(requests[request] == 1, "missing or duplicate request " .. request)
	end
	for request in payloadRequests do
		assert(requests[request] == 1, "missing or duplicate request " .. request)
	end
	local init = sources["init.client.luau"]
	for _, name in { "StateSync", "Toast", "EffectRevealed", "RedeemCode" } do
		assert(
			string.find(
				init,
				'remote%.Name%s*==%s*"'
					.. name
					.. '"%s*then%s*remoteListeners%[name%]%s*=%s*remote%.OnClientEvent:Connect'
			),
			"missing " .. name .. " listener"
		)
	end
end

local function validate(sources: Sources)
	for _, name in files do
		assert(sources[name], "missing client file " .. name)
	end
	for file, source in sources do
		validateSource(file, source)
	end
	validateRemotes(sources)

	local theme = sources["UITheme.luau"]
	assert(string.find(theme, 'Instance%.new%s*%(%s*"UIStroke"'), "missing UIStroke")
	assert(
		string.find(theme, 'Theme%.panel%(%s*body,%s*"Header",%s*color,%s*%d+,%s*[34]%s*%)'),
		"header outline must be 3–4px"
	)
	for _, fragment in
		{ "UIScale", "AbsoluteSize", "UIGradient", "Offset", "modalHeader", "Boba Straw Bat", "Tapioca Trap" }
	do
		expect(theme, fragment, "Theme")
	end
	for _, modal in
		{
			"RebirthModal.luau",
			"IndexModal.luau",
			"InventoryModal.luau",
			"ShopModal.luau",
			"GearModal.luau",
			"SellModal.luau",
			"ShakerModal.luau",
		}
	do
		expect(sources[modal], "Theme.modal(", modal)
	end

	local hud = sources["HUDController.luau"]
	for _, name in { "HUDController.luau", "init.client.luau", "UITheme.luau" } do
		assert(
			not string.find(string.lower(sources[name]), "%f[%w_]hotbar%f[^%w_]"),
			name .. " contains custom hotbar construction"
		)
	end
	for _, fragment in
		{
			'"BobaHUD"',
			'bindModal("Shop"',
			'bindModal("Index"',
			'bindModal("Rebirth"',
			'bindModal("Codes"',
			'"Cross the line and grab a Boba!"',
			'"Place on an empty pedestal in YOUR CAFE!"',
			'"Speed 16"',
			'"$0"',
			'"+$0/s"',
			"tutorialDone",
			"Enum.KeyCode.Escape",
			"not gameProcessed",
			"closeModal()",
			"messageTop + bannerGap",
			"messageTop + toastTop",
		}
	do
		expect(hud, fragment, "HUD")
	end

	local index = sources["IndexModal.luau"]
	for _, mutation in mutations do
		expect(index, '"' .. mutation .. '"', "Index mutation")
	end
	for _, fragment in { "UIGridLayout", "ScrollingFrame", "collection", "searchBox", "milestoneTarget", '"???"' } do
		expect(index, fragment, "Index")
	end
	expect(index, "math.ceil(0.75 * #Catalog.Bobas)", "Index milestone target")
	expect(
		index,
		'string.format("%s collection to 75%%  (%d / %d)", mutationId, progress, milestoneTarget)',
		"Index milestone progress"
	)
	expect(theme, '"Search..."', "Search placeholder")

	local rebirth = sources["RebirthModal.luau"]
	for _, fragment in
		{
			'"REBIRTH"',
			"snapshot.rebirthPreview",
			"Catalog.getRebirthTier(snapshot.rebirthTier)",
			"Theme.progress",
			"math.clamp",
			"canRebirth",
		}
	do
		expect(rebirth, fragment, "Rebirth")
	end
	local shop = sources["ShopModal.luau"]
	for _, fragment in { "Catalog.SpeedLevels", '"MAX"' } do
		expect(shop, fragment, "Shop")
	end

	local arrows = sources["TutorialArrows.luau"]
	for _, fragment in
		{
			"Zone1_MilkTea",
			'"Bases"',
			"tutorialDone",
			"CharacterRemoving",
			"clearCharacter()",
			"folder:Destroy()",
			"heartbeat:Disconnect()",
			"Anchored = true",
			"CanCollide = false",
			"CanQuery = false",
			"CanTouch = false",
			"baseId ~= snapshot.baseId",
			"WorldToViewportPoint",
			"glyph.Rotation = heading",
			"targetInstance, target = findBase(map, player, baseId)",
		}
	do
		expect(arrows, fragment, "Arrows")
	end
	local tickStart = assert(string.find(arrows, "RunService.Heartbeat:Connect", 1, true), "missing arrow animation")
	assert(not string.find(arrows, "Instance.new", tickStart, true), "arrow animation creates instances")

	local urgency = sources["HeistUrgency.luau"]
	local renderStart = assert(string.find(urgency, "local function render(", 1, true), "missing urgency animation")
	local renderEnd =
		assert(string.find(urgency, "RunService:BindToRenderStep", renderStart, true), "missing urgency binding")
	assert(
		not string.find(string.sub(urgency, renderStart, renderEnd), "Instance%.new"),
		"urgency animation creates instances"
	)
	assert(not string.find(urgency, "UDim2%.fromScale%s*%(%s*1%s*,%s*1%s*%)"), "full-screen urgency backdrop")
	expect(urgency, "edge.Active = false", "urgency edges must let clicks pass through")

	local init = sources["init.client.luau"]
	expect(init, "GearCatalog.Gear", "Gear normalization")
	local start = string.find(init, "HUDController.start(", 1, true)
	local watch = string.find(init, "ReplicatedStorage.ChildAdded:Connect(bindFolder)", 1, true)
	local listen = string.find(init, "OnClientEvent:Connect", 1, true)
	assert(start and watch and listen and start < watch and start < listen, "HUD must start before remote wiring")
	expect(init, "initial = normalize(nil)", "Empty state")
	expect(init, "events[name] == remote", "Remote instance guard")
	expect(init, "ReplicatedStorage.ChildRemoved:Connect", "Remote folder cleanup")
	expect(theme, 'FindFirstChild("Assets")', "Optional Assets")
	expect(theme, 'FindFirstChild("Bobas")', "Optional Bobas")
end

local function readClient(directory: string, sources: Sources)
	for _, name in fs.readDir(clientPath .. directory) do
		local relative = directory .. name
		if fs.isDir(clientPath .. relative) then
			readClient(relative .. "/", sources)
		else
			sources[relative] = fs.readFile(clientPath .. relative)
		end
	end
end

local sources: Sources = {}
readClient("", sources)
validate(sources)

local theme = luau.load(sources["UITheme.luau"], {
	environment = {
		game = {
			GetService = function()
				return {}
			end,
		},
		Color3 = roblox.Color3,
		Enum = { Font = { FredokaOne = "FredokaOne" } },
	},
})()
for _, sample in
	{
		{ 0, "0" },
		{ 100, "100" },
		{ 100.001, "100" },
		{ 17.6, "17.6" },
		{ 14.85, "14.85" },
		{ 99.999, "100" },
	}
do
	assert(theme.formatSpeed(sample[1]) == sample[2], "speed display must round cleanly and keep integer zeros")
end
local catalog = luau.load(fs.readFile("src/shared/BobaCatalog.luau"), { environment = { Color3 = roblox.Color3 } })()
local cafeCatalog = luau.load(fs.readFile("src/shared/CafeCatalog.luau"))()
local bobaLevels = luau.load(fs.readFile("src/shared/BobaLevels.luau"))()
local gearCatalog = luau.load(fs.readFile("src/shared/GearCatalog.luau"))()
local eventCatalog =
	luau.load(fs.readFile("src/shared/EventCatalog.luau"), { environment = { Color3 = roblox.Color3 } })()
local init = sources["init.client.luau"]
local function loadNormalizer(source: string, bobaCatalogOverride: any?, cafeCatalogOverride: any?)
	local first = assert(string.find(source, "local function matchingField", 1, true), "missing normalizer boundary")
	local last = assert(string.find(source, "local events:", first, true), "missing wiring boundary")
	return luau.load(string.sub(source, first, last - 1) .. "\nreturn normalize, normalizeBoba", {
		environment = {
			Catalog = bobaCatalogOverride or catalog,
			Theme = theme,
			GearCatalog = gearCatalog,
			EventCatalog = eventCatalog,
			CafeCatalog = cafeCatalogOverride or cafeCatalog,
			BobaLevels = bobaLevels,
		},
	})()
end
local normalize = loadNormalizer(init)

local function checkEffectNormalization(clientSources: Sources)
	local normalizeEffect = loadNormalizer(clientSources["init.client.luau"])
	local currentTheme = luau.load(clientSources["UITheme.luau"], {
		environment = {
			game = {
				GetService = function()
					return {}
				end,
			},
			Color3 = roblox.Color3,
			Enum = roblox.Enum,
		},
	})()
	local function snapshot(effect: any)
		local boba = { slot = 1, bobaId = "classic_milk_tea", mutation = "Gold", effect = effect }
		return normalizeEffect({ carrying = boba, pedestals = { boba } })
	end
	local hidden = snapshot(nil)
	assert(
		hidden.carriedBoba.effect == nil and hidden.pedestalBobas[1].effect == nil,
		"absent effect must remain hidden"
	)
	local previous = hidden.pedestalBobas
	for _, effect in catalog.Effects do
		local state = snapshot(effect.id)
		assert(state.carriedBoba.effect == effect.id, "normalization must keep valid carried effects")
		assert(state.pedestalBobas[1].effect == effect.id, "normalization must keep valid pedestal effects")
		assert(
			not currentTheme.samePedestalBobas(previous, state.pedestalBobas),
			"pedestal effect changes must be detected"
		)
		assert(
			currentTheme.samePedestalBobas(state.pedestalBobas, snapshot(effect.id).pedestalBobas),
			"identical effects must match"
		)
		previous = state.pedestalBobas
	end
	for _, invalid in { "Unknown", "", 3, true, {} } do
		local state = snapshot(invalid)
		assert(
			state.carriedBoba.effect == nil and state.pedestalBobas[1].effect == nil,
			"normalization must drop invalid effects"
		)
	end
end

checkEffectNormalization(sources)

local function checkGearNormalization(clientSources: Sources)
	local normalizeGear = loadNormalizer(clientSources["init.client.luau"])
	local default = normalizeGear(nil)
	assert(default.ownedGear.BobaStrawBat and default.ownedGear.TapiocaTrap, "default hit gears must be owned")
	assert(default.equippedShoe == nil, "default equipped shoe must be nil")
	local top = normalizeGear({ speedLevel = 15, walkSpeed = 61.2 })
	assert(top.speedLevel == 15 and top.walkSpeed == 61.2, "normalization must preserve the top speed and level")
	for _, shoe in gearCatalog.getShoes() do
		assert(default.ownedGear[shoe.id] == false, "default shoes must be unowned")
		local state = normalizeGear({ ownedGear = { [shoe.id] = true }, equippedShoe = shoe.id })
		assert(state.ownedGear[shoe.id] == true, "shoe ownership must survive normalization")
		assert(state.equippedShoe == shoe.id, "valid equipped shoe must survive normalization")
		for _, input in { { gear = { shoe.id } }, { ownedGear = { shoe.id } } } do
			assert(
				normalizeGear(input).ownedGear[shoe.id],
				"shoe ownership must support array payloads and the gear alias"
			)
		end
	end
	for _, invalid in { "", "MissingShoe", "TapiocaTrap", "BobaStrawBat", 1, true, {} } do
		assert(normalizeGear({ equippedShoe = invalid }).equippedShoe == nil, "invalid equipped shoe must be rejected")
	end
end

checkGearNormalization(sources)

local empty = normalize(nil)
assert(next(empty.pedestals) == nil, "missing pedestal data must leave every slot empty")
assert(empty.carrying == false and empty.carriedBoba == nil and #empty.pedestalBobas == 0, "missing inventory defaults")
local legacyInventory = normalize({ carrying = true, pedestals = { [4] = true } })
assert(
	legacyInventory.carrying == true
		and legacyInventory.pedestals[4] == true
		and legacyInventory.carriedBoba == nil
		and #legacyInventory.pedestalBobas == 0,
	"legacy tutorial flags must remain separate from Boba details"
)
local inventory = normalize({
	carrying = { bobaId = "classic_milk_tea", mutation = "Gold", pickupId = "pickup" },
	pedestals = {
		{ slot = 10, bobaId = "classic_milk_tea", mutation = "Galaxy" },
		{ slot = 2, bobaId = "matcha_latte", mutation = false },
		{ slot = 2, bobaId = "matcha_latte", mutationId = "Diamond" },
		{ slot = 1, bobaId = "taro_pearl", mutation = "Invalid" },
		{ slot = 0, bobaId = "matcha_latte" },
		{ slot = 21, bobaId = "matcha_latte" },
		{ slot = 1.5, bobaId = "matcha_latte" },
		{ slot = "3", bobaId = "matcha_latte" },
		{ slot = 9, bobaId = "unknown" },
		{ slot = 6, bobaId = {} },
		false,
	},
})
assert(
	inventory.carrying == true
		and inventory.pedestals[10] == true
		and inventory.pedestals[2] == true
		and inventory.pedestals[9] == true,
	"tutorial must still receive a boolean carrying flag and an occupancy map"
)
assert(
	inventory.carriedBoba.bobaId == "classic_milk_tea" and inventory.carriedBoba.mutation == "Gold",
	"normalize cataloged carried Boba details"
)
assert(#inventory.pedestalBobas == 3, "drop duplicate and malformed pedestal details")
for index, expected in
	{ { 1, "taro_pearl", "Normal" }, { 2, "matcha_latte", "Normal" }, { 10, "classic_milk_tea", "Galaxy" } }
do
	local row = inventory.pedestalBobas[index]
	assert(
		row.slot == expected[1] and row.bobaId == expected[2] and row.mutation == expected[3],
		"normalize sorted pedestal details"
	)
end
for _, raw in { {}, { bobaId = "missing" }, { bobaId = 11 }, "classic_milk_tea" } do
	assert(normalize({ carrying = raw }).carriedBoba == nil, "reject invalid carried Boba details")
end
for _, raw in { { bobaId = "classic_milk_tea" }, { bobaId = "classic_milk_tea", mutation = "Invalid" } } do
	assert(normalize({ carrying = raw }).carriedBoba.mutation == "Normal", "default carried mutation to Normal")
end
local arrayPedestals = normalize({
	pedestals = { { slot = 4 }, { Slot = 10 }, { slot = 21 }, { slot = 0 }, { slot = 1.5 }, { slot = "6" } },
}).pedestals
assert(arrayPedestals[4] and arrayPedestals[10], "pedestal entries must use their numeric slot fields")
for slot in arrayPedestals do
	assert(slot == 4 or slot == 10, "pedestal entries must ignore invalid slots and array indices")
end
local mappedPedestals = normalize({
	pedestals = { ["2"] = true, ["7"] = {}, [8] = "classic_milk_tea", ["3"] = false, ["21"] = true },
}).pedestals
assert(mappedPedestals[2] and mappedPedestals[7] and mappedPedestals[8], "pedestal occupancy maps must normalize")
for slot in mappedPedestals do
	assert(slot == 2 or slot == 7 or slot == 8, "pedestal maps must ignore false and out-of-range slots")
end
assert(
	empty.cash == 0 and empty.cashPerSecond == 0 and empty.speedLevel == 1 and empty.walkSpeed == 16,
	"incorrect default cash or speed"
)
assert(
	empty.rebirthTier == 0 and not empty.tutorialDone and not empty.carrying and empty.tutorialStep == "grab",
	"incorrect tutorial defaults"
)
assert(next(empty.index) == nil and empty.baseId == nil and empty.baseIndex == nil, "incorrect optional state defaults")
assert(
	empty.ownedGear.BobaStrawBat and empty.ownedGear.TapiocaTrap and empty.rebirthPreview == nil,
	"incorrect default gear or rebirth preview"
)
assert(normalize(true).walkSpeed == 16 and normalize("wrong").cash == 0, "non-table snapshots must use defaults")

local aliases = normalize({
	cash = "bad",
	Cash = 2500,
	incomePerSecond = 12,
	SpeedLevel = 4,
	rebirths = 2,
	TutorialDone = true,
	carryingBoba = {},
	baseName = "Base_6",
	gear = { "TapiocaTrap", "UnknownGear" },
	discovered = {
		classic_milk_tea = true,
		matcha_latte = { Gold = true, Diamond = false },
		Galaxy = { taro_pearl = true, bogus = true },
	},
})
assert(
	aliases.cash == 2500 and aliases.cashPerSecond == 12 and aliases.speedLevel == 4 and aliases.walkSpeed == 23,
	"numeric aliases or catalog walk speed did not resolve"
)
assert(
	aliases.rebirthTier == 2 and aliases.tutorialDone and aliases.carrying and aliases.tutorialStep == "return",
	"tutorial aliases did not resolve"
)
assert(aliases.baseIndex == 6, "base name did not resolve")
assert(
	aliases.ownedGear.TapiocaTrap and not aliases.ownedGear.BobaStrawBat and aliases.ownedGear.UnknownGear == nil,
	"gear array did not normalize"
)
assert(
	aliases.index.Normal.classic_milk_tea and aliases.index.Gold.matcha_latte and aliases.index.Galaxy.taro_pearl,
	"mixed index tables did not normalize"
)
assert(
	not aliases.index.Galaxy.bogus and aliases.index.Diamond == nil,
	"index should ignore false and unknown discoveries"
)

local mixed = normalize({
	CashPerSecond = 20,
	WalkSpeed = 22,
	RebirthTier = 1,
	isCarrying = "matcha_latte",
	tutorialStep = "grab",
	baseIndex = 9,
	BaseIndex = 3,
	ownedGear = { BobaStrawBat = true, TapiocaTrap = false },
	Index = { "matcha_latte", "taro_pearl:Diamond", "taro_pearl:unknown", "x:y:z", false },
})
assert(
	mixed.cashPerSecond == 20 and mixed.walkSpeed == 22 and mixed.rebirthTier == 1,
	"uppercase numeric aliases did not resolve"
)
assert(mixed.baseIndex == 3, "base fallback did not resolve")
assert(
	mixed.carrying and mixed.tutorialStep == "grab" and mixed.ownedGear.BobaStrawBat and not mixed.ownedGear.TapiocaTrap,
	"explicit tutorial step or gear set did not resolve"
)
assert(
	mixed.index.Normal.matcha_latte and mixed.index.Diamond.taro_pearl and mixed.index.unknown == nil,
	"index array did not normalize"
)
local malformed = normalize({ cash = math.huge, cashPerSecond = -1, speedLevel = 0 / 0, index = false, carrying = 12 })
assert(
	malformed.cash == 0 and malformed.cashPerSecond == 0 and malformed.speedLevel == 1 and not malformed.carrying,
	"malformed fields did not use defaults"
)
assert(
	next(malformed.index) == nil and normalize({ speedLevel = 999 }).walkSpeed == 16,
	"missing speed catalog entry did not use default walk speed"
)
assert(
	theme.money(0) == "$0" and theme.money(1200) == "$1.2K" and theme.money(3400000) == "$3.4M",
	"cash formatting was incorrect"
)
assert(theme.money(999970) == "$1M", "rounded cash formatting was incorrect")

local assigned = normalize({ baseId = "Base_2" })
assert(assigned.baseId == "Base_2" and assigned.baseIndex == 2, "baseId must survive normalization")
assert(normalize({ baseId = false, BaseId = "Base_6" }).baseId == "Base_6", "BaseId alias must resolve")
assert(normalize({ baseIndex = 6 }).baseIndex == 6, "baseIndex must accept the sixth base")
for index = 7, 8 do
	local name = "Base_" .. index
	local legacyId = normalize({ baseId = name })
	assert(legacyId.baseId == nil and legacyId.baseIndex == nil, name .. " must be rejected as baseId")
	assert(normalize({ baseName = name }).baseIndex == nil, name .. " must be rejected as baseName")
	assert(normalize({ baseIndex = index }).baseIndex == nil, name .. " must be rejected as baseIndex")
end
local invalidBaseIds: { unknown } = { "Base_0", "Base_9", "Base_22", "Base_2_suffix", "base_2", 2 }
for _, invalid in invalidBaseIds do
	assert(normalize({ baseId = invalid }).baseId == nil, "invalid baseId must be rejected")
end

local function checkArrows(clientSources: Sources)
	local arrows = clientSources["TutorialArrows.luau"]
	local start = assert(string.find(arrows, "local ARROW_COUNT", 1, true))
	local finish = assert(string.find(arrows, "local function zonePoint(", start, true))
	local findBase, screenHeading =
		luau.load(string.sub(arrows, start, finish - 1) .. "\nreturn findBase, screenHeading")()
	local function instance(class: string, name: string, parent: Instance?): Instance
		local item = roblox.Instance.new(class)
		item.Name = name
		item.Parent = parent
		return item
	end
	local map = instance("Folder", "Map", nil)
	local bases = instance("Folder", "Bases", map)
	local base1 = instance("Model", "Base_1", bases)
	local base2 = instance("Model", "Base_2", bases)
	local spawn1 = instance("Part", "SpawnPoint", base1) :: BasePart
	local spawn2 = instance("Part", "SpawnPoint", base2) :: BasePart
	local collect2 = instance("Part", "CollectZone", base2) :: BasePart
	local open = instance("TextLabel", "OwnerLabel", base1) :: TextLabel
	local owner = instance("TextButton", "OwnerLabel", base2) :: TextButton
	local safeZone = instance("Folder", "SafeZone", map)
	local line = instance("Part", "SafeZoneLine", safeZone) :: BasePart
	line:SetAttribute("SafeZoneZ", 0)
	local vector = roblox.Vector3.new
	spawn1.Position = vector(0, 0, -35)
	spawn2.Position = vector(14, 0, -35)
	collect2.Position = vector(14, 0, -45)
	open.Text = "OPEN CAFE"
	owner.Text = "OPEN CAFE"
	local player = { UserId = 42, Name = "Tester", DisplayName = "Cafe Tester" }
	-- Older resolvers used the player's nearby safe-zone position to choose the open cafe.
	local playerPosition = spawn1.Position + vector(0, 2, 0)
	local point, target = findBase(map, player, "Base_2", playerPosition)
	assert(point == collect2 and target == collect2.Position, "assigned baseId must target its CollectZone")
	assert(findBase(map, player, nil, playerPosition) == nil, "open cafes must never be guessed")
	for index = 7, 8 do
		local leftover = instance("Model", "Base_" .. index, bases)
		leftover:SetAttribute("OwnerUserId", player.UserId)
		instance("Part", "SpawnPoint", leftover)
	end
	assert(findBase(map, player, nil, playerPosition) == nil, "leftover bases must be ignored during owner lookup")

	owner.Text = player.DisplayName .. "'s Cafe"
	point, target = findBase(map, player, nil, playerPosition)
	assert(point == collect2 and target == collect2.Position, "Cafe OwnerLabel must resolve its CollectZone")
	assert(
		findBase(map, player, "Base_3", playerPosition) == nil,
		"unavailable assigned baseId must not use a different base"
	)

	owner.Parent = nil
	local sign = instance("Part", "OwnerSign", base2)
	local gui = instance("SurfaceGui", "SurfaceGui", sign)
	local signLabel = instance("TextLabel", "TextLabel", gui) :: TextLabel
	signLabel.Text = player.Name .. "'s Base"
	assert(findBase(map, player, nil) == collect2, "legacy owner sign must resolve the base")
	signLabel.Text = "OPEN CAFE"
	base2:SetAttribute("OwnerUserId", player.UserId)
	assert(findBase(map, player, nil) == collect2, "owner attribute must resolve the base")

	collect2.Parent = nil
	point, target = findBase(map, player, "Base_2")
	assert(point == spawn2 and target == spawn2.Position, "missing CollectZone must fall back to SpawnPoint")
	bases.Parent = nil
	base2.Parent = safeZone
	assert(findBase(map, player, "Base_2") == spawn2, "baseId must resolve under SafeZone when Bases is missing")
	base2.Parent = map
	assert(findBase(map, player, "Base_2") == spawn2, "baseId must resolve under Map when Bases is missing")

	local camera = {
		WorldToViewportPoint = function(_, position)
			return position
		end,
	}
	local origin = vector(0, 0, 5)
	assert(screenHeading(camera, origin, vector(5, 0, 0)) == 0, "right-facing arrow should have zero rotation")
	assert(screenHeading(camera, origin, vector(0, -5, 0)) == -90, "arrow should point upward in screen space")
	assert(screenHeading(camera, origin, vector(0, 0, -10)) == nil, "arrow should hide across the camera plane")
end

local function signal()
	local handlers: { [any]: boolean } = {}
	local connections = 0
	return {
		Connect = function(_, handler)
			connections += 1
			handlers[handler] = true
			return {
				Disconnect = function()
					handlers[handler] = nil
				end,
			}
		end,
		Fire = function(_, ...)
			for handler in table.clone(handlers) do
				handler(...)
			end
		end,
		count = function(_)
			local total = 0
			for _ in handlers do
				total += 1
			end
			return total
		end,
		connectCount = function(_)
			return connections
		end,
	}
end

local function mockInstances(viewport: Vector2)
	local instances: { any } = {}
	local function newInstance(class: string)
		local signals: { [string]: any } = {}
		local attributes: { [string]: any } = {}
		local object: any = {
			ClassName = class,
			Name = class,
			AnchorPoint = roblox.Vector2.zero,
			Position = roblox.UDim2.fromOffset(0, 0),
			Size = roblox.UDim2.fromOffset(0, 0),
			AbsoluteSize = viewport,
			TextBounds = roblox.Vector2.zero,
			ZIndex = 1,
			Visible = true,
			Interactable = true,
			Text = "",
			GetChildren = function(self)
				local children = {}
				for _, child in instances do
					if child.Parent == self then
						table.insert(children, child)
					end
				end
				return children
			end,
			GetPropertyChangedSignal = function(_, property)
				signals[property] = signals[property] or signal()
				return signals[property]
			end,
			GetAttribute = function(_, name)
				return attributes[name]
			end,
			GetAttributeChangedSignal = function(_, name)
				local key = "attribute:" .. name
				signals[key] = signals[key] or signal()
				return signals[key]
			end,
			SetAttribute = function(_, name, value)
				local changed = attributes[name] ~= value
				attributes[name] = value
				local event = signals["attribute:" .. name]
				if changed and event then
					event:Fire()
				end
			end,
			Destroy = function(self)
				for _, child in self:GetChildren() do
					child:Destroy()
				end
				self.Destroying:Fire()
				self.Parent = nil
			end,
			IsDescendantOf = function(self, ancestor)
				local parent = self.Parent
				while parent do
					if parent == ancestor then
						return true
					end
					parent = parent.Parent
				end
				return false
			end,
			GetDescendants = function(self)
				local descendants = {}
				for _, child in instances do
					if child:IsDescendantOf(self) then
						table.insert(descendants, child)
					end
				end
				return descendants
			end,
			IsA = function(self, name)
				return self.ClassName == name
					or (name == "BasePart" and self.ClassName == "Part")
					or (name == "PVInstance" and (self.ClassName == "Part" or self.ClassName == "Model"))
					or (
						name == "GuiObject"
						and (
							self.ClassName == "Frame"
							or self.ClassName == "TextButton"
							or self.ClassName == "TextLabel"
							or self.ClassName == "ScrollingFrame"
						)
					)
			end,
			FindFirstChild = function(self, name)
				for _, child in self:GetChildren() do
					if child.Name == name then
						return child
					end
				end
				return nil
			end,
			FindFirstChildWhichIsA = function(self, name)
				for _, child in self:GetChildren() do
					if child:IsA(name) then
						return child
					end
				end
				return nil
			end,
		}
		for _, event in
			{
				"Activated",
				"MouseEnter",
				"MouseLeave",
				"InputBegan",
				"InputEnded",
				"Destroying",
				"AncestryChanged",
				"DescendantAdded",
				"DescendantRemoving",
				"Triggered",
				"ChildAdded",
				"ChildRemoved",
				"OnClientEvent",
			}
		do
			object[event] = signal()
		end
		if class == "Player" then
			object.CharacterAdded = signal()
			object.CharacterRemoving = signal()
		elseif class == "ColorCorrectionEffect" then
			object.Enabled = true
			object.TintColor = roblox.Color3.new(1, 1, 1)
			object.Brightness = 0
			object.Contrast = 0
			object.Saturation = 0
		elseif class == "Atmosphere" then
			object.Density = 0.3
		elseif class == "Sound" then
			object.Archivable = true
			object.Ended = signal()
			object.Playing = false
			object.Play = function(self)
				self.Playing = true
			end
			object.Stop = function(self)
				self.Playing = false
			end
			object.Clone = function(self)
				local clone = newInstance("Sound")
				clone.Name = self.Name
				clone.PlayOnRemove = self.PlayOnRemove
				return clone
			end
		end
		table.insert(instances, object)
		return object
	end
	return newInstance
end

local function query(node: any, property: string, value: string | number): any
	for _, child in node:GetChildren() do
		if child[property] == value then
			return child
		end
	end
	error("missing " .. value .. " under " .. node.Name)
end

local function rect(node: any, parent: any)
	local size = node.Size
	local inherited = parent.factor or 1
	local scale = inherited
	local width = parent.width * size.X.Scale + size.X.Offset * inherited
	local height = parent.height * size.Y.Scale + size.Y.Offset * inherited
	for _, child in node:GetChildren() do
		if child.ClassName == "UISizeConstraint" then
			width = math.min(width, child.MaxSize.X * inherited)
			height = math.min(height, child.MaxSize.Y * inherited)
		elseif child.ClassName == "UIScale" then
			scale *= child.Scale or 1
		end
	end
	width *= scale / inherited
	height *= scale / inherited
	return {
		x = parent.x
			+ parent.width * node.Position.X.Scale
			+ node.Position.X.Offset * inherited
			- width * node.AnchorPoint.X,
		y = parent.y
			+ parent.height * node.Position.Y.Scale
			+ node.Position.Y.Offset * inherited
			- height * node.AnchorPoint.Y,
		width = width,
		height = height,
		factor = scale,
	}
end

local function contains(outer: any, inner: any): boolean
	return inner.x >= outer.x - 0.01
		and inner.y >= outer.y - 0.01
		and inner.x + inner.width <= outer.x + outer.width + 0.01
		and inner.y + inner.height <= outer.y + outer.height + 0.01
end

local function separate(a: any, b: any): boolean
	return a.x + a.width <= b.x or b.x + b.width <= a.x or a.y + a.height <= b.y or b.y + b.height <= a.y
end

local function checkTouchTarget(bounds: any)
	assert(bounds.width >= 44 and bounds.height >= 44, "touch target must be at least 44px")
end

local function checkReadable(node: any)
	local limit = query(node, "ClassName", "UITextSizeConstraint")
	assert(
		node.TextScaled and limit.MinTextSize >= 12 and limit.MaxTextSize >= limit.MinTextSize,
		"readable " .. node.Name
	)
end

local function checkNativeZones(bounds: any, safe: any, label: string)
	local bottom = safe.y + safe.height
	local thumbHeight = if safe.width < 550 then 210 else 126
	for name, zone in
		{
			["jump-button"] = { x = safe.x + safe.width - 112, y = bottom - 112, width = 112, height = 112 },
			thumbstick = { x = safe.x, y = bottom - thumbHeight, width = safe.width * 0.4, height = thumbHeight },
			Backpack = { x = safe.x + safe.width * 0.3, y = bottom - 86, width = safe.width * 0.4, height = 86 },
		}
	do
		assert(separate(bounds, zone), label .. " overlaps the native " .. name)
	end
end

local function checkFlatButton(face: any, color: Color3)
	assert(not face:FindFirstChildWhichIsA("UIGradient"), "HUD button must have flat fill without gloss")
	assert(face.BackgroundColor3 == color and face.BackgroundTransparency == 0, "HUD button fill")
	local corner = query(face, "ClassName", "UICorner")
	assert(corner.CornerRadius == roblox.UDim.new(0, 4), "HUD button must have 4px corners")
	local outline = query(face, "ClassName", "UIStroke")
	assert(
		outline.ApplyStrokeMode == roblox.Enum.ApplyStrokeMode.Border
			and outline.Color == theme.Palette.outline
			and outline.Thickness >= 2.5
			and outline.Thickness <= 3,
		"HUD button must have a dark border"
	)
	local edge = query(face, "Name", "InnerEdge")
	local edgeStroke = query(edge, "ClassName", "UIStroke")
	assert(
		edge.Position == roblox.UDim2.fromOffset(2, 2)
			and edge.Size == roblox.UDim2.new(1, -4, 1, -4)
			and edge.BackgroundTransparency == 1
			and edgeStroke.Thickness == 1
			and edgeStroke.Color.R >= color.R
			and edgeStroke.Color.G > color.G
			and edgeStroke.Color.B > color.B,
		"HUD button must have a thin light inner edge"
	)
	local lip = query(face, "Name", "BottomLip")
	assert(
		lip.Position.Y == roblox.UDim.new(1, -4)
			and lip.Size.Y == roblox.UDim.new(0, 3)
			and lip.BackgroundColor3.R < color.R
			and lip.BackgroundColor3.G < color.G
			and lip.BackgroundColor3.B < color.B,
		"HUD button must have a solid dark bottom lip"
	)
end

local function menuGeometry(menu: any, area: any, seventh: boolean?): { any }
	if not menu.Visible then
		return {}
	end
	local bounds = rect(menu, area)
	local phone = area.width < 550 or area.height < 480
	local portrait = area.width < 550
	local grid = menu.Size.X.Scale == 0
	assert(type(area.touch) == "boolean", "menu viewport must specify touch input")
	assert(not menu:FindFirstChildWhichIsA("UIListLayout"), "menu must use explicit slots")
	local count = 0
	for _, child in menu:GetChildren() do
		if child.ClassName == "TextButton" then
			count += 1
		end
	end
	assert(count == (if seventh then 7 else 6), "menu button count")
	local result = {}
	local order = if grid
		then { "Shop", "Inventory", "Index", "Rebirth", "Codes", "Settings" }
		else { "Shop", "Index", "Inventory", "Rebirth", "Codes", "Settings" }
	if seventh then
		table.insert(order, "Extra")
	end
	local rows = math.ceil(#order / 2)
	local height = if grid then (bounds.height - (rows - 1) * 8) / rows else 48
	local preferredHeight = if phone or area.touch then 52 else 45
	local width = if grid then math.floor(108 * height / preferredHeight) else 62
	assert(not grid or (height > 0 and height <= preferredHeight), "grid button height must fit its budget")
	for index, text in order do
		local button = query(menu, "Text", text)
		local buttonBounds = rect(button, bounds)
		for _, previous in result do
			assert(separate(previous, buttonBounds), "menu buttons must not overlap")
		end
		assert(buttonBounds.height == height, "menu button height")
		if phone or area.touch then
			checkTouchTarget(buttonBounds)
		end
		if grid then
			assert(button.LayoutOrder == index, "grid menu order")
			assert(buttonBounds.width == width, "grid button width must follow its height scale")
			assert(
				buttonBounds.x == area.x + 12 + (index - 1) % 2 * (width + 8)
					and buttonBounds.y == bounds.y + math.floor((index - 1) / 2) * (height + 8),
				"grid menu geometry or reading order"
			)
		else
			local gap = if portrait
				then math.clamp(math.floor((area.width - 20 - #order * 44) / (#order - 1)), 0, 8)
				else 8
			local rowWidth = if portrait
				then math.max(44, math.floor((area.width - 20 - (#order - 1) * gap) / #order))
				else 62
			local step = rowWidth + gap
			local x = if portrait or index <= 3
				then area.x + 10 + (index - 1) * step
				else area.x + area.width - 10 - rowWidth - (#order - index) * step
			assert(
				buttonBounds.y == bounds.y and buttonBounds.x == x and buttonBounds.width == rowWidth,
				"single-row menu order and geometry"
			)
		end
		assert(contains(bounds, buttonBounds) and contains(area, buttonBounds), "menu button must fit without clipping")
		checkReadable(button)
		assert(query(button, "ClassName", "UITextSizeConstraint").MaxTextSize == 18, "menu text must fit up to 18px")
		checkFlatButton(button, theme.Palette[if text == "Extra" then "settings" else string.lower(text)])
		table.insert(result, buttonBounds)
	end
	if grid then
		assert(bounds.width == 2 * width + 8, "grid must have two columns")
	end
	local indexSlot = if grid then 3 else 2
	local badge = query(query(menu, "Text", "Index"), "ClassName", "TextLabel")
	local badgeBounds = rect(badge, result[indexSlot])
	assert(badge.Position == roblox.UDim2.new(1, 5, 0, -5), "Index unread badge must sit at the top-right corner")
	assert(contains(area, badgeBounds), "Index unread badge must fit in the safe area")
	for index, button in result do
		assert(index == indexSlot or separate(badgeBounds, button), "Index unread badge must clear neighboring buttons")
	end
	return result
end

local function checkModalMenuClearance(bounds: any, buttons: { any })
	for _, button in buttons do
		assert(separate(bounds, button), "modal body must not overlap a menu button")
	end
end

local function checkModalGeometry(body: any, bounds: any, touch: boolean, phone: boolean)
	local header = query(body, "Name", "Header")
	local content = query(body, "Name", "Content")
	local close = query(header, "Text", "X")
	local headerBounds, contentBounds = rect(header, bounds), rect(content, bounds)
	local xBounds = rect(close, headerBounds)
	assert(contains(bounds, headerBounds) and contains(headerBounds, xBounds), "fixed X must fit its header")
	assert(
		contains(bounds, contentBounds) and separate(headerBounds, contentBounds),
		"scroll area must clear fixed header"
	)
	assert(
		content.ClassName == "ScrollingFrame"
			and content.AutomaticCanvasSize == roblox.Enum.AutomaticSize.Y
			and content.ScrollingDirection == roblox.Enum.ScrollingDirection.Y,
		"all modals need vertically scrolling content"
	)
	if body.Parent.Name ~= "GEAR SHOPModal" and body.Parent.Name ~= "REBIRTHModal" then
		assert(content.CanvasSize == roblox.UDim2.fromOffset(0, 0), "modal content must size its canvas automatically")
	end
	if touch then
		checkTouchTarget(xBounds)
		assert(contentBounds.height >= 44, "scroll window must expose a full touch target")
	end
	if phone then
		assert(contentBounds.height >= 150, "phone modal needs at least 150px of visible scroll content")
	end
	local function checkChildren(parent: any, window: any)
		local scrolls = parent.ClassName == "ScrollingFrame"
			and parent.ScrollingEnabled ~= false
			and parent.AutomaticCanvasSize == roblox.Enum.AutomaticSize.Y
		local layout = parent:FindFirstChildWhichIsA("UIListLayout")
		local padding = parent:FindFirstChildWhichIsA("UIPadding")
		local inner = table.clone(window)
		if padding then
			inner.x += padding.PaddingLeft and padding.PaddingLeft.Offset or 0
			inner.y += padding.PaddingTop and padding.PaddingTop.Offset or 0
			inner.width -= (padding.PaddingLeft and padding.PaddingLeft.Offset or 0) + (padding.PaddingRight and padding.PaddingRight.Offset or 0)
		end
		if parent.VerticalScrollBarInset == roblox.Enum.ScrollBarInset.Always then
			inner.width -= parent.ScrollBarThickness
		end
		local cursor = inner.y
		for _, child in parent:GetChildren() do
			if not child:IsA("GuiObject") and child.ClassName ~= "TextBox" then
				continue
			end
			-- Grid entries have their geometry set by UIGridLayout and contain no actions.
			if parent:FindFirstChildWhichIsA("UIGridLayout") then
				break
			end
			local childBounds = rect(child, inner)
			if layout and layout.FillDirection ~= roblox.Enum.FillDirection.Horizontal then
				childBounds.y = cursor
				if child.Visible then
					cursor += childBounds.height + layout.Padding.Offset
				end
			end
			if child.ClassName == "TextButton" or child.ClassName == "TextBox" then
				assert(
					childBounds.x >= inner.x - 0.1 and childBounds.x + childBounds.width <= inner.x + inner.width + 0.1,
					"horizontal clipping of " .. child.Text
				)
				if touch and child.Visible then
					checkTouchTarget(childBounds)
					assert(
						not scrolls or window.height >= childBounds.height - 12,
						"scroll window must expose a usable action"
					)
				end
				if child.Visible then
					assert(
						childBounds.y >= window.y - 0.1
							and (scrolls or childBounds.y + childBounds.height <= window.y + window.height + 0.1),
						"vertical clipping of " .. child.Text
					)
				end
			end
			checkChildren(child, childBounds)
		end
	end
	checkChildren(content, contentBounds)
end

local function screenAreas(width: number, height: number, topInset: number?)
	local touch = width < 900
	local left, right = if width == 812 then 44 else 0, if width == 812 then 24 else 0
	local bottom = if width == 812 then 21 elseif touch then 12 else 0
	local top = topInset or (if width == 812 then 48 else 36)
	local device = { x = left, y = 0, width = width - left - right, height = height - bottom }
	local core = { x = left, y = top, width = device.width, height = device.height - top, touch = touch }
	return core, device, touch
end

local function isPhone(area: any): boolean
	return area.width < 550 or area.height < 480
end

local function checkOpenModalToast(gui: any, area: any, root: any)
	local modals = query(gui, "Name", "Modals")
	local messages = query(gui, "Name", "Messages")
	local toast = query(messages, "Name", "Toast")
	local toastBounds = rect(toast, rect(messages, area))
	local body = query(root, "Name", "Body")
	local bodyBounds = rect(body, rect(root, rect(modals, area)))
	local header = query(body, "Name", "Header")
	local close = rect(query(header, "Text", "X"), rect(header, bodyBounds))
	assert(root.Visible and toast.Visible and toast.Text ~= "", "toast must show while a modal is open")
	assert(messages.ZIndex > modals.ZIndex, "toast must layer above open modals")
	assert(not messages.Active and not toast.Active and not toast.Interactable, "toast must pass input through")
	assert(contains(area, toastBounds) and separate(toastBounds, close), "toast must fit and clear the fixed X")
	local menu = query(gui, "Name", "MenuArea")
	local buttons = menuGeometry(menu, area)
	checkModalMenuClearance(bodyBounds, buttons)
	for _, button in buttons do
		assert(separate(toastBounds, button), "modal toast must clear the menu")
	end
end

local function syncModalGeometry(gui: any, area: any)
	local layer = query(gui, "Name", "Modals")
	local bounds = rect(layer, area)
	for _, root in layer:GetChildren() do
		root.AbsoluteSize = roblox.Vector2.new(bounds.width, bounds.height)
		root:GetPropertyChangedSignal("AbsoluteSize"):Fire()
	end
end

local modalWidths = {
	{ "Shop", shopTitle, 400 },
	{ "SpeedShop", speedShopTitle, 520 },
	{ "GearShop", "GEAR SHOP", 520 },
	{ "Index", "Index", 630 },
	{ "Inventory", inventoryTitle, 720 },
	{ "Cafe", "CAFE UPGRADES", 720 },
	{ "Rebirth", "REBIRTH", 720 },
	{ "Codes", "Codes", 340 },
	{ "Settings", "Settings", 340 },
	{ "Sell", sellTitle, 400 },
	{ "Shaker", shakerTitle, 400 },
}

local function checkActiveModal(gui: any, area: any, root: any, preferredWidth: number, sideGrid: boolean)
	local menu = query(gui, "Name", "MenuArea")
	local layer = query(gui, "Name", "Modals")
	local bounds = rect(query(root, "Name", "Body"), rect(root, rect(layer, area)))
	local gutter = menu.Position.X.Offset + rect(menu, area).width + 17
	local hidden = sideGrid and area.width - gutter - 8 < preferredWidth
	local margin = if sideGrid and not hidden then gutter else 8
	assert(root.Visible and contains(area, bounds), root.Name .. " must fit the safe viewport")
	assert(
		menu.Visible == not hidden,
		root.Name .. " must hide the grid only when its preferred width cannot fit beside it"
	)
	checkModalMenuClearance(bounds, menuGeometry(menu, area))
	if hidden then
		assert(
			math.abs(bounds.x + bounds.width / 2 - (area.x + area.width / 2)) < 0.01,
			"modal must center when the menu is hidden"
		)
	end
	assert(
		bounds.width == math.min(preferredWidth, area.width - margin - 8),
		"modal must use its preferred width when space allows"
	)
end

local function startHUD(
	clientSources: Sources,
	width: number,
	height: number,
	topInset: number?,
	trackButtonClicks: boolean?
)
	local core, device, touch = screenAreas(width, height, topInset)
	local newInstance = mockInstances(roblox.Vector2.new(core.width, core.height))
	local replicated = newInstance("ReplicatedStorage")
	replicated.Shared = {
		BobaCatalog = "Catalog",
		CafeCatalog = "CafeCatalog",
		BobaLevels = "BobaLevels",
		GearCatalog = "GearCatalog",
		EventCatalog = "EventCatalog",
	}
	local clock = 0
	local timerOrder = 0
	local timers: { [any]: { time: number, order: number, callback: () -> () } } = {}
	local tweenGoals: { [any]: any } = {}
	local function delay(seconds: number, callback: () -> ())
		local handle = {}
		timerOrder += 1
		timers[handle] = { time = clock + seconds, order = timerOrder, callback = callback }
		return handle
	end
	local function cancel(handle: any)
		timers[handle] = nil
	end
	local function advance(seconds: number)
		local deadline = clock + seconds
		while true do
			local nextHandle, nextTime, nextOrder = nil, deadline, math.huge
			for handle, timer in timers do
				if timer.time < nextTime or (timer.time == nextTime and timer.order < nextOrder) then
					nextHandle, nextTime, nextOrder = handle, timer.time, timer.order
				end
			end
			if nextHandle == nil then
				break
			end
			clock = nextTime
			local callback = timers[nextHandle].callback
			cancel(nextHandle)
			callback()
		end
		clock = deadline
	end
	local services: { [string]: any } = {
		ReplicatedStorage = replicated,
		Lighting = newInstance("Lighting"),
		Workspace = newInstance("Workspace"),
		SoundService = newInstance("SoundService"),
		advance = advance,
		now = function()
			return clock
		end,
		timers = timers,
		tweenGoals = tweenGoals,
		TweenService = {
			Create = function(_, target, duration, goals)
				local timer
				local function stop()
					if timer then
						cancel(timer)
						timer = nil
					end
					if tweenGoals[target] == goals then
						tweenGoals[target] = nil
					end
				end
				return {
					Play = function()
						stop()
						tweenGoals[target] = goals
						timer = delay(duration, function()
							stop()
							for property, value in goals do
								target[property] = value
							end
						end)
					end,
					Cancel = stop,
					Destroy = stop,
				}
			end,
		},
		UserInputService = {
			InputBegan = signal(),
			TouchEnabled = touch,
			GetPropertyChangedSignal = function()
				return signal()
			end,
		},
		GuiService = {
			GetGuiInset = function()
				return roblox.Vector2.new(core.x, core.y),
					roblox.Vector2.new(width - core.x - core.width, height - device.height)
			end,
			GetPropertyChangedSignal = function()
				return signal()
			end,
		},
		RunService = { Heartbeat = signal(), RenderStepped = signal() },
	}
	services.Lighting.ClockTime = 13.27
	services.Workspace.CurrentCamera = { CFrame = roblox.CFrame.new(2, 3, 4) }
	local modules: { [string]: any } = {
		Catalog = catalog,
		BobaLevels = bobaLevels,
		GearCatalog = gearCatalog,
		EventCatalog = eventCatalog,
		CafeCatalog = cafeCatalog,
	}
	local environment: { [string]: any } = table.clone(roblox)
	local overrides: { [string]: any } = {
		game = {
			GetService = function(_, name)
				return services[name]
			end,
		},
		Instance = { new = newInstance },
		require = function(name: string)
			return assert(modules[name], "missing mock module " .. name)
		end,
		script = {
			Parent = {
				UITheme = "UITheme",
				IndexModal = "IndexModal",
				InventoryModal = "InventoryModal",
				CafeModal = "CafeModal",
				RebirthModal = "RebirthModal",
				ShopModal = "ShopModal",
				GearModal = "GearModal",
				SellModal = "SellModal",
				ShakerModal = "ShakerModal",
			},
		},
		task = {
			delay = delay,
			cancel = cancel,
			defer = function(callback)
				delay(0, callback)
			end,
		},
		os = { clock = services.now },
		TweenInfo = {
			new = function(duration)
				return duration
			end,
		},
	}
	for key, value in overrides do
		environment[key] = value
	end
	for _, name in
		{
			"UITheme",
			"IndexModal",
			"RebirthModal",
			"ShopModal",
			"GearModal",
			"SellModal",
			"InventoryModal",
			"CafeModal",
			"ShakerModal",
			"HUDController",
			"WeatherController",
		}
	do
		modules[name] = luau.load(clientSources[name .. ".luau"], { environment = environment })()
	end
	if trackButtonClicks then
		services.buttonClicks = 0
		modules.UITheme.setButtonClickHandler(function()
			services.buttonClicks += 1
		end)
	end
	local playerGui = newInstance("PlayerGui")
	local shakeChanges: { boolean } = {}
	local requests = { upgrades = 0, rebirths = 0, sells = {}, shakes = {}, gear = {}, inventory = {}, cafe = {} }
	local deps: { [string]: any } = {
		playerGui = playerGui,
		initial = empty,
		isInSafeZone = function()
			return services.inSafeZone == true
		end,
		requestUpgrade = function()
			requests.upgrades += 1
		end,
		requestRebirth = function()
			requests.rebirths += 1
		end,
		requestBuyGear = function(payload)
			table.insert(requests.gear, { remote = "BuyGear", payload = payload })
		end,
		requestEquipGear = function(payload)
			table.insert(requests.gear, { remote = "EquipGear", payload = payload })
		end,
		requestSell = function(payload)
			table.insert(requests.sells, payload)
		end,
		requestShake = function(payload)
			table.insert(requests.shakes, payload)
		end,
		initialShakeEnabled = true,
		requestRedeemCode = function()
			return false
		end,
		playEffectReveal = function() end,
		playEventStart = function()
			services.eventCues = (services.eventCues or 0) + 1
		end,
		hasSettingsRemote = function()
			return false
		end,
		requestSetting = function()
			error("Settings must stay local without UpdateSetting")
		end,
		setShakeEnabled = function(enabled)
			table.insert(shakeChanges, enabled)
		end,
	}
	for remote, callback in inventoryRequests do
		deps[callback] = function(payload)
			table.insert(requests.inventory, { remote = remote, payload = payload })
		end
	end
	for remote, callback in cafeRequests do
		deps[callback] = function(payload)
			table.insert(requests.cafe, { remote = remote, payload = payload })
		end
	end
	local hud = modules.HUDController.start(deps)
	local gui = query(playerGui, "Name", "BobaHUD")
	syncModalGeometry(gui, core)
	return hud, gui, services, newInstance, environment, shakeChanges, requests, modules
end

local function checkArrowTrail(clientSources: Sources)
	local hud, _, services, newInstance, environment = startHUD(clientSources, 667, 375)
	local vector = roblox.Vector3.new
	local function child(class: string, name: string, parent: any): any
		local item = newInstance(class)
		item.Name = name
		item.Parent = parent
		return item
	end
	local workspace = newInstance("Workspace")
	workspace.CurrentCamera = {
		WorldToViewportPoint = function(_, position)
			return vector(position.X, position.Y, 100)
		end,
	}
	local map = child("Folder", "Map", workspace)
	local zone = child("Folder", "Zone1_MilkTea", child("Folder", "Runway", map))
	local floor = child("Part", "Floor", zone)
	floor.GetPivot = function()
		return roblox.CFrame.new(90, 0, 0)
	end
	local pads = child("Folder", "SpawnPads", zone)
	local left = child("Part", "Left", pads)
	left.Position = vector(12, 0, 0)
	local right = child("Part", "Right", child("Folder", "Nested", pads))
	right.Position = vector(36, 0, 0)
	local padScans = 0
	local getDescendants = pads.GetDescendants
	pads.GetDescendants = function(self)
		padScans += 1
		return getDescendants(self)
	end
	local bases = child("Folder", "Bases", map)
	local base = child("Model", "Base_1", bases)
	child("Part", "CollectZone", base).Position = vector(-24, 0, 0)
	local runtime = child("Folder", "Runtime", workspace)
	local active = child("Folder", "ActiveBobas", runtime)
	local carried = child("Folder", "CarriedBobas", runtime)
	local farOther = child("Part", "FarZone2Cup", active)
	farOther.Position = vector(18, 0, 0)
	local farther = child("Part", "FartherMilkTea", active)
	farther.Position = vector(30, 0, 0)
	farther:SetAttribute("ZoneId", "Zone1_MilkTea")
	local nearby = child("Part", "Zone2Cup", active)
	nearby.Position = vector(9, 0, 0)
	nearby:SetAttribute("ZoneId", "Zone2_Matcha")
	local milkTea = child("Model", "MilkTea", active)
	milkTea.GetPivot = function()
		return roblox.CFrame.new(12, 0, 0)
	end
	milkTea:SetAttribute("ZoneId", "Zone1_MilkTea")
	local character = child("Model", "Character", workspace)
	local root = child("Part", "HumanoidRootPart", character)
	root.Position = vector(0, 0, 0)
	local player = {
		Character = character,
		CharacterAdded = signal(),
		CharacterRemoving = signal(),
		UserId = 42,
		Name = "TestPlayer",
		DisplayName = "Test Player",
	}
	services.Players = { LocalPlayer = player }
	services.Workspace = workspace
	local controller = luau.load(clientSources["TutorialArrows.luau"], { environment = environment })().start()
	local trail = query(workspace, "Name", "LocalTutorialArrows")
	assert(#trail:GetChildren() == 8, "arrows must reuse their eight pooled billboards")
	environment.Instance.new = function()
		error("arrow animation creates instances")
	end
	local function step(dt: number)
		services.RunService.Heartbeat:Fire(dt)
	end
	local function visiblePositions(): { number }
		local positions = {}
		for _, part in trail:GetChildren() do
			if query(part, "ClassName", "BillboardGui").Enabled then
				table.insert(positions, part.Position.X)
			end
		end
		table.sort(positions)
		return positions
	end
	local function expectTarget(x: number, reason: string)
		local positions = visiblePositions()
		assert(#positions > 0 and math.abs(positions[1] + positions[#positions] - root.Position.X - x) < 0.01, reason)
	end
	step(0)
	expectTarget(12, "grab must target the nearest Zone 1 boba ahead of a closer Zone 2 boba")
	local positions = visiblePositions()
	assert(#positions == 2, "a 12-stud trail must show two arrows")
	assert(positions[2] - positions[1] >= 4.5, "visible arrows must be at least 4.5 studs apart")
	controller.update(normalize({ tutorialStep = "return", baseId = "Base_1" }))
	expectTarget(-24, "return must synchronously target the player's base")
	controller.update(normalize({ tutorialStep = "return", baseId = "Base_2" }))
	assert(#visiblePositions() == 0, "a changed baseId with no target must hide arrows synchronously")
	controller.update(normalize({ tutorialStep = "return", baseId = "Base_1" }))
	controller.update(normalize({ tutorialStep = "grab", baseId = "Base_1" }))
	expectTarget(12, "return to grab must synchronously redraw toward the pickup")

	milkTea.Parent = carried
	step(0.016)
	expectTarget(30, "reparented pickup must re-resolve on the next heartbeat")
	farther.Parent = nil
	step(0.016)
	expectTarget(9, "without Zone 1, target the closest active boba overall")
	nearby.Parent = nil
	farOther.Parent = nil
	step(0.016)
	expectTarget(24, "empty ActiveBobas must target the SpawnPads centroid including nested pads")
	step(0.016)
	assert(padScans == 1, "valid SpawnPads fallback must not re-resolve every heartbeat")
	active.Parent = nil
	step(1)
	expectTarget(24, "missing ActiveBobas must target the SpawnPads centroid")
	left.Parent = nil
	right.Parent = nil
	step(1)
	expectTarget(90, "an empty SpawnPads folder must fall back to the floor pivot")
	controller.update(normalize({ tutorialStep = "return", baseId = "Base_2" }))
	assert(#visiblePositions() == 0, "a missing assigned base must hide all arrows synchronously")
	active.Parent = runtime
	nearby.Parent = active
	nearby.Position = vector(4.49, 0, 0)
	controller.update(normalize({ tutorialStep = "grab" }))
	assert(#visiblePositions() == 0, "a trail shorter than 4.5 studs must hide all arrows")

	local function pedestal(parent: any, slot: number, position: Vector3): any
		local anchor = child("Part", "SlotAnchor", child("Model", "Pedestal_" .. slot, parent))
		anchor.Position = position
		return anchor
	end
	local otherBase = child("Model", "Base_2", bases)
	otherBase:SetAttribute("OwnerUserId", 99)
	pedestal(child("Folder", "Pedestals", otherBase), 2, vector(8, 0, 0))
	child("TextLabel", "OwnerLabel", base).Text = "Test Player's Cafe"
	local pedestals = child("Folder", "Pedestals", base)
	pedestal(pedestals, 1, vector(10, 0, 0))
	local slot2 = pedestal(pedestals, 2, vector(20, 100, 0))
	pedestal(pedestals, 3, vector(50, 0, 0))
	for slot = 4, 10 do
		pedestal(pedestals, slot, vector(15, 0, 30 * slot))
	end
	local function carry(occupied: any, baseId: string?, unlockedSlots: number?, secondFloor: boolean?)
		controller.update(normalize({
			tutorialStep = "return",
			baseId = baseId,
			pedestals = occupied,
			unlockedSlots = unlockedSlots,
			secondFloor = secondFloor,
			maxSlot = if secondFloor then 20 else 10,
		}))
	end
	local slot1Occupied = { { slot = 1 } }
	carry(slot1Occupied, "Base_1")
	expectTarget(20, "return must target the nearest empty pedestal in the assigned cafe by horizontal distance")
	carry(slot1Occupied, nil)
	expectTarget(20, "return without baseId must target the cafe identified by its owner label")
	root.Position = vector(35, 0, 0)
	step(1)
	expectTarget(20, "equal horizontal pedestal distances must favor the lower slot")
	root.Position = vector(65, 0, 0)
	step(1)
	expectTarget(50, "moving toward another empty pedestal must update the trail on Heartbeat")
	carry({ ["1"] = true, ["3"] = "classic_milk_tea" }, nil)
	expectTarget(20, "string-keyed occupancy changes must retarget the trail synchronously")

	root.Position = vector(0, 0, 0)
	local prompt = child("Part", "PromptPoint", slot2)
	prompt.Position = vector(30, 0, 0)
	step(1)
	expectTarget(30, "pedestal trail must use the PromptPoint part position")
	prompt.Parent = nil
	local attachment = child("Attachment", "PromptPoint", slot2)
	attachment.WorldPosition = vector(40, 0, 0)
	step(1)
	expectTarget(40, "pedestal trail must use the PromptPoint attachment world position")
	attachment.Parent = nil

	local full = {}
	for slot = 1, 10 do
		full[slot] = { slot = slot }
	end
	carry(full, nil)
	expectTarget(-24, "a full cafe must fall back to CollectZone")
	local slot5 = query(query(pedestals, "Name", "Pedestal_5"), "Name", "SlotAnchor")
	slot5.Position = vector(9, 0, 0)
	carry(slot1Occupied, nil, 4)
	expectTarget(20, "return arrows must skip locked seats")
	local allUnlockedOccupied = { { slot = 1 }, { slot = 2 }, { slot = 3 }, { slot = 4 } }
	carry(allUnlockedOccupied, nil, 4)
	expectTarget(-24, "return arrows must fall back when only locked seats are empty")
	carry(allUnlockedOccupied, nil, 5)
	expectTarget(9, "unlocking a seat must retarget the return arrows immediately")
	pedestal(pedestals, 11, vector(8, 0, 0))
	pedestal(pedestals, 20, vector(14, 0, 0))
	carry(full, nil, 10, true)
	expectTarget(8, "second-floor arrows must find an empty upper seat")
	full[11] = { slot = 11 }
	carry(full, nil, 10, true)
	expectTarget(14, "second-floor arrows must skip occupied upper seats")
	pedestals.Parent = nil
	carry(nil, nil)
	expectTarget(-24, "a cafe with no SlotAnchors must fall back to CollectZone")
	pedestal(base, 2, vector(20, 0, 0))
	step(1)
	expectTarget(20, "pedestals directly under a cafe must work without a Pedestals folder")
	child("Part", "SlotAnchor", base).Position = vector(10, 0, 0)
	step(1)
	expectTarget(10, "a SlotAnchor directly under the cafe must work without a Pedestals folder")
	controller.destroy()
	hud.destroy()
	assert(
		trail.Parent == nil and services.RunService.Heartbeat:count() == 0,
		"arrow teardown must remove its pool and heartbeat"
	)
end

local function checkDisplayText(text: string)
	assert(not string.find(string.lower(text), "%f[%a]barista"), "displayed text must use Bobarista")
end

local function indexParts(gui: any)
	local root = query(query(gui, "Name", "Modals"), "Name", "IndexModal")
	local body = query(root, "Name", "Body")
	local content = query(body, "Name", "Content")
	local sets = {}
	for _, child in content:GetChildren() do
		if child.Name == "ZoneSet" then
			table.insert(sets, child)
		end
	end
	assert(#sets == #catalog.Zones, "Index needs one set per zone")
	return root, body, content, sets, query(content, "Name", "IndexBonus")
end

local function checkIndexNormalization(clientSources: Sources)
	local normalizeState = loadNormalizer(clientSources["init.client.luau"])
	for _, payload in { {}, { completedIndexSets = "Zone1_MilkTea", indexIncomeBonus = "0.3" } } do
		local snapshot = normalizeState(payload)
		assert(next(snapshot.completedIndexSets) == nil, "Index sets need an empty default")
		assert(snapshot.indexIncomeBonus == 0, "Index bonus needs a zero default")
	end
	local snapshot = normalizeState({
		completedIndexSets = { [1] = "Zone5_MidnightGalaxy", [2] = false, [4] = "Zone1_MilkTea", extra = "ignored" },
		discovered = {
			["classic_milk_tea:Normal"] = true,
			["classic_milk_tea:Gold"] = true,
			["classic_milk_tea:"] = true,
			["honey_pearl_tea:Diamond"] = false,
			["honey_pearl_tea:Galaxy"] = 1,
			["honey_pearl_tea:unknown"] = true,
			["honey_pearl_tea:Gold:extra"] = true,
			["missing:Normal"] = true,
		},
	})
	local sets = snapshot.completedIndexSets
	assert(
		next(sets, 2) == nil and sets[1] == "Zone5_MidnightGalaxy" and sets[2] == "Zone1_MilkTea",
		"Index sets must keep strings in a dense ordered array"
	)
	assert(
		snapshot.index.Normal
			and snapshot.index.Normal.classic_milk_tea
			and snapshot.index.Gold
			and snapshot.index.Gold.classic_milk_tea,
		"Index must normalize the server discovery dictionary"
	)
	for mutation, bobas in snapshot.index do
		assert(mutation == "Normal" or mutation == "Gold", "Index must ignore invalid dictionary entries")
		for id in bobas do
			assert(id == "classic_milk_tea", "Index must ignore invalid dictionary entries")
		end
	end
	local legacy = normalizeState({ index = { classic_milk_tea = true, honey_pearl_tea = { Diamond = true } } }).index
	assert(legacy.Normal.classic_milk_tea and legacy.Diamond.honey_pearl_tea, "Index must preserve legacy dictionaries")
	for _, sample in { { 0 / 0, 0 }, { -0.1, 0 }, { -math.huge, 0 }, { 0.7, 0.5 }, { math.huge, 0.5 }, { 0.3, 0.3 } } do
		assert(
			normalizeState({ indexIncomeBonus = sample[1] }).indexIncomeBonus == sample[2],
			"Index bonus must clamp safely"
		)
	end
end

local function checkIndexSets(clientSources: Sources)
	local hud, gui, _, newInstance, environment, _, _, modules = startHUD(clientSources, 375, 667)
	local normalizeState = loadNormalizer(clientSources["init.client.luau"])
	local root, body, content, sets, bonus = indexParts(gui)
	local header = query(body, "Name", "Header")
	local grid = query(content, "Name", "BobaGrid")
	local search = query(content, "Name", "Search")
	hud.openModal("Index")
	local subtitle = query(header, "Text", "Normal")
	assert(bonus.Text == "Index bonus +0%", "Index must show the starting bonus")
	for index, zone in catalog.Zones do
		assert(query(sets[index], "Name", "ZoneName").Text == zone.name, "Index must show zone names in catalog order")
		assert(
			query(sets[index], "Name", "SetStatus").Text == "0/" .. #catalog.getBobasByZone(zone.id),
			"Index must show zero discovery progress"
		)
	end

	local catalogVariant = table.clone(catalog)
	catalogVariant.getBobasByZone = function()
		return { catalog.Bobas[1] }
	end
	local variantEnvironment = table.clone(environment)
	variantEnvironment.require = function(name)
		return if name == "Catalog" then catalogVariant else environment.require(name)
	end
	local variant = luau.load(clientSources["IndexModal.luau"], { environment = variantEnvironment })()
		.create(newInstance("Frame"))
	local variantContent = query(query(variant.root, "Name", "Body"), "Name", "Content")
	assert(query(variantContent, "Name", "IndexBonus").Text == "Index bonus +0%", "Index must show the starting bonus")
	assert(
		query(query(variantContent, "Name", "ZoneSet"), "Name", "SetStatus").Text == "0/1",
		"Index denominator must follow the catalog"
	)

	local payload = {
		discovered = {
			["classic_milk_tea:Normal"] = true,
			["classic_milk_tea:Gold"] = true,
			["honey_pearl_tea:Galaxy"] = false,
			["matcha_latte:Diamond"] = true,
			["matcha_cream_boba:Galaxy"] = true,
		},
		completedIndexSets = { "Zone5_MidnightGalaxy" },
		indexIncomeBonus = 0.3,
	}
	modules.UITheme.bobaViewport = function(parent)
		local preview = newInstance("ViewportFrame")
		preview.Parent = parent
		return preview
	end
	hud.update(normalizeState(payload))
	local first, second = query(sets[1], "Name", "SetStatus"), query(sets[2], "Name", "SetStatus")
	local function checkProgress()
		assert(first.Text == "1/2", "Index must count distinct Bobas and ignore false discoveries")
		assert(second.Text == "2/2", "Index must count any mutation and wait for server completion")
	end
	checkProgress()
	assert(query(sets[5], "Name", "SetStatus").Text == "SET COMPLETE +10%", "Index must show server-completed sets")
	assert(bonus.Text == "Index bonus +30%", "Index must show the server bonus")
	local card = query(grid, "LayoutOrder", 1)
	assert(
		query(card, "ClassName", "TextLabel").Text == "Classic Milk Tea",
		"Index card must unlock for the server dictionary"
	)
	local preview = query(card, "ClassName", "ViewportFrame")
	hud.update(normalizeState(payload))
	local _, _, _, afterSets, afterBonus = indexParts(gui)
	assert(afterSets[1] == sets[1] and afterBonus == bonus, "Index must update set UI in place")
	assert(query(card, "ClassName", "ViewportFrame") == preview, "Index must reuse unchanged previews")
	query(content, "Text", "Galaxy").Activated:Fire()
	assert(
		subtitle.Text == "Galaxy" and subtitle.TextColor3 == catalog.getMutation("Galaxy").color,
		"Index header must show the selected mutation"
	)
	assert(query(card, "ClassName", "TextLabel").Text == "???", "Index must switch the card mutation")
	checkProgress()
	search.Text = "no matching boba"
	search:GetPropertyChangedSignal("Text"):Fire()
	assert(not card.Visible, "Index must filter its cards by search")
	checkProgress()
	hud.update(normalizeState({ indexIncomeBonus = 0.5 }))
	assert(bonus.Text == "Index bonus +50%", "Index must show the maximum server bonus")
	assert(
		first.Text == "0/2" and query(sets[5], "Name", "SetStatus").Text == "0/2",
		"Index must clear old set progress"
	)
	for _, child in root:GetDescendants() do
		if type(child.Text) == "string" then
			for _, word in { "cash", "reward", "coin", "claim", "prize" } do
				assert(
					not string.find(string.lower(child.Text), word, 1, true),
					"Index copy must only describe collection progress and bonuses"
				)
			end
		end
	end
end

local function checkIndexTextFit(label: any, bounds: any)
	local textSize = label.TextSize
	if label.TextScaled then
		textSize = query(label, "ClassName", "UITextSizeConstraint").MinTextSize
	end
	textSize *= bounds.factor
	assert(textSize >= 14, "Index set text must be at least 14 px")

	local availableWidth = bounds.width - 4
	local lines = 0
	for paragraph in (label.Text .. "\n"):gmatch("([^\n]*)\n") do
		lines += 1
		local lineWidth = 0
		for word in paragraph:gmatch("%S+") do
			-- Approximate Fredoka Bold advances for lowercase and uppercase, digits and symbols.
			local _, lowercase = word:gsub("%l", "")
			local wordWidth = (lowercase * 0.52 + (#word - lowercase) * 0.62) * textSize
			local spacing = if lineWidth > 0 then 0.33 * textSize else 0
			if label.TextWrapped and lineWidth > 0 and lineWidth + spacing + wordWidth > availableWidth then
				lines += 1
				lineWidth = wordWidth
			else
				lineWidth += spacing + wordWidth
			end
			assert(lineWidth <= availableWidth, "Index set text exceeds label width for " .. label.Text)
		end
	end
	assert(lines * textSize * 1.12 + 4 <= bounds.height, "Index set text exceeds label height for " .. label.Text)
end

local function checkIndexLayout(gui: any, area: any, touch: boolean, phone: boolean)
	local root, body, content, sets, bonus = indexParts(gui)
	local bounds = rect(body, rect(root, rect(root.Parent, area)))
	checkModalGeometry(body, bounds, touch, phone)
	local canvas = rect(content, bounds)
	canvas.x += 4
	canvas.y += 4
	canvas.width -= 8 + content.ScrollBarThickness
	local viewport = table.clone(canvas)
	viewport.height -= 8
	local grid = query(content, "Name", "BobaGrid")
	local gridBounds = rect(grid, canvas)
	local bonusBounds = rect(bonus, canvas)
	assert(contains(viewport, bonusBounds) and bonus.TextSize >= 20, "Index bonus must be readable at the top")
	assert(
		if phone
			then not grid.ScrollingEnabled and content.ScrollingEnabled ~= false
			else math.min(gridBounds.height, viewport.y + viewport.height - gridBounds.y) >= 90,
		"Index must expose a card row on desktop and scroll on phones"
	)
	local parts = { bonusBounds, gridBounds }
	if area.width == 375 and area.height > area.width then
		local firstTab = rect(query(content, "Text", mutations[1]), canvas)
		assert(firstTab.y - canvas.y <= 202, "Index portrait set section must stay within about 200 px")
	end
	for _, name in { "Search", "DiscoveryCount", "Progress" } do
		table.insert(parts, rect(query(content, "Name", name), canvas))
	end
	for _, mutation in mutations do
		table.insert(parts, rect(query(content, "Text", mutation), canvas))
	end
	local previousSet
	for _, set in sets do
		local setBounds = rect(set, canvas)
		assert(setBounds.y >= bonusBounds.y + bonusBounds.height, "Index sets must sit below the bonus")
		assert(
			not previousSet
				or setBounds.y > previousSet.y
				or (setBounds.y == previousSet.y and setBounds.x > previousSet.x),
			"Index sets must follow catalog order on screen"
		)
		previousSet = setBounds
		table.insert(parts, setBounds)
		local title, status = query(set, "Name", "ZoneName"), query(set, "Name", "SetStatus")
		local titleBounds, statusBounds = rect(title, setBounds), rect(status, setBounds)
		checkIndexTextFit(title, titleBounds)
		checkIndexTextFit(status, statusBounds)
		assert(
			contains(setBounds, titleBounds)
				and contains(setBounds, statusBounds)
				and separate(titleBounds, statusBounds),
			"Index set labels must fit without overlap"
		)
	end
	-- The outer scrolling frame extends to the bottom of the grid.
	canvas.height = math.max(viewport.height, gridBounds.y + gridBounds.height - canvas.y)
	for index, part in parts do
		assert(contains(canvas, part), "Index item must fit the scroll canvas")
		for prior = 1, index - 1 do
			assert(separate(part, parts[prior]), "Index content must not overlap")
		end
	end
end

local function checkCompletedIndexLayout(hud: any, gui: any, area: any, touch: boolean, phone: boolean)
	local completed = {}
	for _, zone in catalog.Zones do
		table.insert(completed, zone.id)
	end
	hud.update(normalize({ completedIndexSets = completed, indexIncomeBonus = 0.5 }))
	local _, _, _, sets = indexParts(gui)
	for _, set in sets do
		assert(query(set, "Name", "SetStatus").Text == "SET COMPLETE +10%", "Index must show every completed set")
	end
	checkIndexLayout(gui, area, touch, phone)
end

local function checkHUD(clientSources: Sources, width: number, height: number, topInset: number?)
	local hud, gui, services, _, _, shakeChanges, requests = startHUD(clientSources, width, height, topInset)
	local area, device, touch = screenAreas(width, height, topInset)
	local phone = isPhone(area)
	local menu = query(gui, "Name", "MenuArea")
	local modals = query(gui, "Name", "Modals")
	local messages = query(gui, "Name", "Messages")
	local toast = query(messages, "Name", "Toast")
	local tutorial = messages:FindFirstChild("TutorialBanner")
		or query(query(gui, "Name", "HUD"), "Name", "TutorialBanner")
	local grabText = "Cross the line and grab a Boba!"
	local returnText = "Place on an empty pedestal in YOUR CAFE!"
	assert(tutorial.Visible and tutorial.Text == grabText, "tutorial must show the grab instructions")
	if not phone and (not touch or area.height >= 500) then
		assert(math.abs(tutorial.Size.X.Scale - 0.86) < 0.001, "resting desktop tutorial must use 86% of the viewport")
	end
	local introCarry = normalize({ carrying = true, tutorialStep = "return" })
	hud.update(introCarry)
	assert(not tutorial.Visible, "carrying on the runway must hide the tutorial")
	local runwayToastY = toast.Position.Y.Offset
	local runwayModalY = modals.Position.Y.Offset
	services.inSafeZone = true
	services.RunService.Heartbeat:Fire()
	assert(
		tutorial.Visible and tutorial.Text == returnText,
		"crossing into the safe zone must show the pedestal tutorial"
	)
	assert(toast.Position.Y.Offset > runwayToastY, "tutorial visibility must update the toast layout")
	if phone and area.width < 550 then
		assert(modals.Position.Y.Offset > runwayModalY, "tutorial visibility must update the modal layout")
	end
	services.inSafeZone = false
	services.RunService.Heartbeat:Fire()
	assert(not tutorial.Visible, "walking back onto the runway must hide the pedestal tutorial")
	assert(toast.Position.Y.Offset == runwayToastY, "hiding the tutorial must restore toast placement")
	hud.update(normalize({ tutorialDone = true, carrying = true }))
	services.inSafeZone = true
	services.RunService.Heartbeat:Fire()
	assert(not tutorial.Visible, "the completed tutorial must stay hidden in the safe zone")
	hud.update(normalize({ tutorialDone = true }))
	assert(not tutorial.Visible, "the completed tutorial must stay hidden after dropping")
	hud.update(empty)
	assert(tutorial.Visible and tutorial.Text == grabText, "the grab tutorial must show without a carry")
	services.inSafeZone = false
	local modalBodies: { [any]: boolean } = {}
	for _, title in
		{
			shopTitle,
			speedShopTitle,
			"GEAR SHOP",
			"Index",
			inventoryTitle,
			"REBIRTH",
			"Codes",
			"Settings",
			sellTitle,
			shakerTitle,
		}
	do
		local root = query(modals, "Name", title .. "Modal")
		assert(root.BackgroundTransparency == 1, root.Name .. " must be fully transparent")
		assert(root.Active ~= true, root.Name .. " must let clicks pass through")
		local body = query(root, "Name", "Body")
		modalBodies[body] = true
		local bounds = rect(body, rect(root, rect(modals, area)))
		assert(contains(area, bounds), root.Name .. " must fit in the safe viewport")
	end
	local function checkLayers(parent: any, parentRect: any)
		for _, child in parent:GetChildren() do
			local name = child.Name
			if type(child.Text) == "string" then
				checkDisplayText(child.Text)
			end
			assert(name ~= "Hotbar" and name ~= "Slot1" and name ~= "Slot2", "custom hotbar instance " .. name)
			local childRect = nil
			if parentRect and not modalBodies[child] then
				childRect = rect(child, parentRect)
				local coversScreen = contains(childRect, area)
					or (parent.Parent == modals and contains(childRect, parentRect))
				assert(not coversScreen or child.BackgroundTransparency == 1, "full-screen backdrop " .. name)
				assert(not coversScreen or child.Active ~= true, "full-screen HUD layer intercepts input: " .. name)
			end
			checkLayers(child, childRect)
		end
	end
	checkLayers(gui, area)

	local footerNode = query(query(gui, "Name", "HUD"), "Name", "Footer")
	for _, child in footerNode:GetDescendants() do
		assert(
			type(child.Text) ~= "string" or not string.find(string.lower(child.Text), "rush hour", 1, true),
			"footer must not display Rush Hour"
		)
	end
	local footer = rect(footerNode, area)
	local statsNode = query(footerNode, "Name", "Stats")
	local stats = rect(statsNode, footer)
	local speedRow = query(statsNode, "Name", "SpeedRow")
	local rowBounds = rect(speedRow, stats)
	local speedLabel = query(speedRow, "Text", "Speed 16")
	local cashLabel = query(statsNode, "Text", "$0")
	local incomeLabel = query(statsNode, "Text", "+$0/s")
	assert(contains(area, stats) and contains(area, rowBounds), "stats must fit")
	local portrait = phone and area.width < 550
	local function checkStat(label: any, parent: any, maxSize: number, sampleWidth: number)
		checkReadable(label)
		local bounds = rect(label, parent)
		assert(
			query(label, "ClassName", "UITextSizeConstraint").MaxTextSize == maxSize
				and bounds.height >= math.ceil(maxSize * 1.1)
				and bounds.width >= sampleWidth,
			"stat box must fit its target text size"
		)
		local stroke = label:FindFirstChildWhichIsA("UIStroke")
		assert(
			stroke
				and stroke.ApplyStrokeMode == roblox.Enum.ApplyStrokeMode.Contextual
				and stroke.Color == theme.Palette.outline
				and stroke.Thickness >= 2.5
				and stroke.Thickness <= 3
				and label.TextStrokeTransparency == 1,
			"stat must have a dark contextual stroke with legacy stroke off"
		)
		return bounds
	end
	local speedTarget = if portrait then 23 elseif phone then 25 else 32
	local normalWidth = math.ceil(speedTarget * 5.3)
	local decimalWidth = math.ceil(speedTarget * 7.3)
	local speedBounds = checkStat(speedLabel, rowBounds, speedTarget, math.max(normalWidth, decimalWidth))
	local compactTouch = touch and not phone and area.height < 534
	local cashTarget = if portrait then 27 elseif phone then 30 else 42
	local cashBounds = checkStat(cashLabel, stats, cashTarget, math.ceil(cashTarget * 4.2))
	local incomeTarget = if portrait then 19 elseif phone then 20 else 24
	local incomeBounds = checkStat(incomeLabel, stats, incomeTarget, math.ceil(incomeTarget * 3.1))
	assert(
		cashBounds.x == incomeBounds.x and cashBounds.y + cashBounds.height + 2 == incomeBounds.y,
		"Cash and income must stack"
	)
	if not phone then
		assert(
			cashBounds.height == (if compactTouch then 47 else 52)
				and incomeBounds.height == (if compactTouch then 27 else 30)
				and statsNode.Size.X == roblox.UDim.new(0.28, -12)
				and footer.height == rowBounds.height + cashBounds.height + incomeBounds.height + 4,
			"tablet and desktop stats must use the original footer geometry"
		)
	end
	local plus = query(speedRow, "Text", "+")
	local face = query(plus, "Name", "ButtonFace")
	checkFlatButton(face, theme.Palette.shop)
	assert(
		plus.BackgroundTransparency == 1 and plus.TextTransparency == 1 and not face.Interactable,
		"plus face must pass input through"
	)

	-- Lune does not render glyphs. Simulate both samples, a long value that fills the box,
	-- and stale bounds from before a resize to exercise the position clamp.
	for _, textWidth in { normalWidth, decimalWidth, speedBounds.width, rowBounds.width } do
		speedLabel.TextBounds = roblox.Vector2.new(textWidth, 20)
		speedLabel:GetPropertyChangedSignal("TextBounds"):Fire()
		local speedButton = rect(plus, rowBounds)
		if touch then
			checkTouchTarget(speedButton)
		end
		local visiblePlus = rect(face, speedButton)
		assert(
			visiblePlus.width == 30
				and visiblePlus.height == 30
				and visiblePlus.x == math.min(
					rowBounds.x + textWidth + 7,
					rowBounds.x + rowBounds.width - (speedButton.width + 30) / 2
				)
				and math.abs(visiblePlus.y + visiblePlus.height / 2 - rowBounds.y - rowBounds.height / 2) < 0.01,
			"visible plus must be 30px square and follow the rendered speed text"
		)
		assert(contains(rowBounds, speedButton) and separate(speedButton, cashBounds), "plus must fit above cash")
		if touch then
			checkNativeZones(speedButton, device, "Speed +")
		end
	end
	if touch then
		checkNativeZones(stats, device, "stats")
		checkNativeZones(rowBounds, device, "speed row")
	else
		assert(footer.y + footer.height == area.y + area.height - 10, "desktop footer must keep its native position")
	end
	if not phone then
		assert(stats.x + stats.width <= area.x + area.width * 0.3, "desktop stats must clear Backpack")
	end

	local function checkMenu()
		local menuRect = rect(menu, area)
		local buttons = menuGeometry(menu, area)
		assert(contains(area, menuRect), "menu area must stay within the viewport")
		if not phone then
			assert(
				math.abs(menuRect.y + menuRect.height / 2 - (area.y + 12 + footer.y - 8) / 2) <= 0.5,
				"grid must center above the footer"
			)
		end
		for _, bounds in buttons do
			assert(contains(menuRect, bounds), "six-button menu must fit without clipping")
			assert(separate(bounds, footer), "menu must clear the footer")
			assert(
				separate(bounds, rect(tutorial, area)) and separate(bounds, rect(toast, area)),
				"menu must clear tutorial and toast"
			)
			if touch then
				checkNativeZones(bounds, device, "menu")
			end
		end
		return menuRect
	end

	checkMenu()
	local shopButton = query(menu, "Text", "Shop")
	local shopRoot = query(modals, "Name", shopTitle .. "Modal")
	local shopBody = query(shopRoot, "Name", "Body")
	local shopHeader = query(shopBody, "Name", "Header")
	local shopContent = query(shopBody, "Name", "Content")
	assert(query(shopHeader, "Text", shopTitle).ClassName == "TextLabel", "Shop must render its title")
	query(shopContent, "Text", "COMING SOON!")
	query(shopContent, "Text", "Special Robux items, boosts & perks are brewing! Come back soon.")
	local shopX = query(shopHeader, "Text", "X")
	local shopClose = query(shopContent, "Text", "Close")
	for _, button in { shopX, shopClose } do
		assert(
			query(button, "ClassName", "UICorner").CornerRadius == roblox.UDim.new(0, 11)
				and button:FindFirstChildWhichIsA("UIGradient"),
			"modal buttons must retain their rounded gloss"
		)
	end
	assert(shopClose.ClassName == "TextButton" and shopX.ClassName == "TextButton", "Shop needs both close buttons")
	for _, child in shopRoot:GetDescendants() do
		if child.ClassName == "TextButton" or child.ClassName == "ImageButton" then
			assert(child == shopX or child == shopClose, "Shop must only have Close and X buttons")
		end
		local copy = child.Text
		assert(
			type(copy) ~= "string" or not (string.find(copy, "[Rr]%$") or string.find(copy, "%$%s*%d")),
			"Shop must have no prices"
		)
	end
	shopButton.Activated:Fire()
	assert(shopRoot.Visible, "Shop button must open the Coming Soon modal")
	checkMenu()
	shopButton.Activated:Fire()
	assert(not shopRoot.Visible, "Shop button must close its open modal")
	checkMenu()
	shopButton.Activated:Fire()
	shopX.Activated:Fire()
	assert(not shopRoot.Visible, "X must close the modal")
	shopButton.Activated:Fire()
	services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	assert(not shopRoot.Visible, "Escape must close the modal")
	shopButton.Activated:Fire()
	shopClose.Activated:Fire()
	assert(not shopRoot.Visible, "Close must dismiss the Shop modal")

	local settingsButton = query(menu, "Text", "Settings")
	local settingsRoot = query(modals, "Name", "SettingsModal")
	local settingsBody = query(settingsRoot, "Name", "Body")
	local settingsContent = query(settingsBody, "Name", "Content")
	local settingsHeader = query(settingsBody, "Name", "Header")
	shopButton.Activated:Fire()
	settingsButton.Activated:Fire()
	assert(settingsRoot.Visible and not shopRoot.Visible, "Settings must replace the open Shop modal")
	local toggle = query(settingsContent, "Text", "Camera Shake: ON")
	local gearToggle = query(settingsContent, "Text", "Show Gear: ON")
	local soundToggle = query(settingsContent, "Text", "Sound: ON")
	local layout = settingsContent:FindFirstChildWhichIsA("UIListLayout")
	assert(
		layout and layout.SortOrder == roblox.Enum.SortOrder.LayoutOrder and gearToggle.LayoutOrder > toggle.LayoutOrder,
		"Show Gear must be below Camera Shake"
	)
	assert(soundToggle.LayoutOrder > gearToggle.LayoutOrder, "Sound must be below Show Gear")
	assert(
		gearToggle.ClassName == "TextButton"
			and gearToggle.BackgroundColor3 == toggle.BackgroundColor3
			and gearToggle.Font == toggle.Font
			and gearToggle.Size == toggle.Size
			and toggle.Size.Y.Offset == 48,
		"Settings toggles must share the same 48px button style"
	)
	assert(
		soundToggle.ClassName == toggle.ClassName
			and soundToggle.BackgroundColor3 == toggle.BackgroundColor3
			and soundToggle.Font == toggle.Font
			and soundToggle.Size == toggle.Size,
		"Sound must share the same 48px button style"
	)
	local settingsBounds = rect(settingsBody, rect(settingsRoot, rect(modals, area)))
	local contentBounds = rect(settingsContent, settingsBounds)
	local closeBounds = rect(query(settingsHeader, "Text", "X"), rect(settingsHeader, settingsBounds))
	assert(
		contains(area, closeBounds)
			and separate(contentBounds, closeBounds)
			and closeBounds.width >= 44
			and closeBounds.height >= 44,
		"Settings X must be visible and clear of the rows with a 44px target"
	)
	local padding = settingsContent:FindFirstChildWhichIsA("UIPadding")
	assert(
		contentBounds.height
			>= toggle.Size.Y.Offset
				+ gearToggle.Size.Y.Offset
				+ soundToggle.Size.Y.Offset
				+ 2 * layout.Padding.Offset
				+ padding.PaddingTop.Offset
				+ padding.PaddingBottom.Offset,
		"all three Settings rows must fit in the scroll window"
	)
	gearToggle.Activated:Fire()
	assert(tostring(gearToggle.Text) == "Show Gear: OFF", "Settings must turn gear visibility off")
	gearToggle.Activated:Fire()
	assert(tostring(gearToggle.Text) == "Show Gear: ON", "Settings must turn gear visibility on")
	toggle.Activated:Fire()
	assert(
		tostring(toggle.Text) == "Camera Shake: OFF" and shakeChanges[1] == false,
		"Settings must turn camera shake off"
	)
	toggle.Activated:Fire()
	assert(
		tostring(toggle.Text) == "Camera Shake: ON" and shakeChanges[2] == true,
		"Settings must turn camera shake on"
	)
	hud.setShakeEnabled(false)
	assert(tostring(toggle.Text) == "Camera Shake: OFF", "Settings must reflect external shake preference changes")
	settingsButton.Activated:Fire()
	assert(not settingsRoot.Visible, "re-clicking Settings must close it")
	settingsButton.Activated:Fire()
	query(settingsHeader, "Text", "X").Activated:Fire()
	assert(not settingsRoot.Visible, "X must close Settings")
	settingsButton.Activated:Fire()
	services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	assert(not settingsRoot.Visible, "Escape must close Settings")
	settingsButton.Activated:Fire()
	query(menu, "Text", "Index").Activated:Fire()
	assert(not settingsRoot.Visible, "opening Index must close Settings")
	hud.showToast("Welcome")
	checkOpenModalToast(gui, area, query(modals, "Name", "IndexModal"))
	local menuRect = checkMenu()
	if width < 550 then
		local banner = tutorial
		local bannerRect = rect(banner, area)
		assert(menuRect.y + menuRect.height < bannerRect.y, "compact menu overlaps the tutorial banner")
		assert(bannerRect.y + bannerRect.height < rect(toast, area).y, "compact banner overlaps toast")
		hud.update(normalize({ tutorialDone = true }))
		assert(not banner.Visible and menuRect.y + menuRect.height < rect(toast, area).y, "compact menu overlaps toast")
	end

	checkIndexLayout(gui, area, touch, phone)
	checkCompletedIndexLayout(hud, gui, area, touch, phone)
	local indexBody = query(query(modals, "Name", "IndexModal"), "Name", "Body")
	local indexContent = query(indexBody, "Name", "Content")
	local contentRect = rect(indexContent, rect(indexBody, area))
	local track = query(indexContent, "Name", "Progress")
	local trackRect = rect(track, contentRect)
	local tabs = {}
	local searchRect = rect(query(indexContent, "Name", "Search"), contentRect)
	local gridRect = rect(query(indexContent, "Name", "BobaGrid"), contentRect)
	for _, mutation in mutations do
		local tab = rect(query(indexContent, "Text", mutation), contentRect)
		assert(tab.x >= contentRect.x and tab.x + tab.width <= contentRect.x + contentRect.width, "Index tab width")
		assert(
			separate(tab, trackRect) and separate(tab, searchRect) and separate(tab, gridRect),
			"Index tabs overlap content"
		)
		for _, previous in tabs do
			assert(separate(previous, tab), "Index tabs overlap")
		end
		if not phone then
			assert(contains(contentRect, tab) and tab.x + tab.width < trackRect.x, "desktop Index sidebar")
		end
		table.insert(tabs, tab)
	end

	hud.update(normalize({ index = { Gold = { classic_milk_tea = true, matcha_latte = true, taro_pearl = true } } }))
	query(indexContent, "Text", "Gold").Activated:Fire()
	local target = math.ceil(0.75 * #catalog.Bobas)
	query(track, "Text", string.format("Gold collection to 75%%  (3 / %d)", target))
	local fill = query(track, "Name", "Fill")
	assert(math.abs(fill.Size.X.Scale - 3 / target) < 0.0001, "Index milestone fill disagrees with the count")
	local complete = {}
	for _, boba in catalog.Bobas do
		complete[boba.id] = true
	end
	hud.update(normalize({ index = { Gold = complete } }))
	query(track, "Text", string.format("Gold collection to 75%%  (%d / %d)", target, target))
	assert(fill.Size.X.Scale == 1, "Index milestone should stay full after completion")

	local speedRoot = query(modals, "Name", speedShopTitle .. "Modal")
	local speedBody = query(speedRoot, "Name", "Body")
	local speedHeader = query(speedBody, "Name", "Header")
	local speedContent = query(speedBody, "Name", "Content")
	local speedUpgrade = query(speedContent, "Name", "SpeedUpgrade")
	query(speedHeader, "Text", speedShopTitle)
	hud.update(normalize({ cash = 100, ownedGear = { BobaStrawBat = true } }))
	plus.Activated:Fire()
	assert(speedRoot.Visible, "Speed + must open SpeedShop")
	assert(requests.upgrades == 0, "Speed + must not request an upgrade")
	checkMenu()
	query(speedUpgrade, "Text", "Speed Level 1")
	query(speedUpgrade, "Text", "Speed 16 → 18")
	local upgrade = query(speedUpgrade, "Text", "Upgrade $400")
	upgrade.Activated:Fire()
	assert(requests.upgrades == 1, "Upgrade must call requestUpgrade once")
	local gearTexts = {
		["Gear"] = true,
		["Hit Gears"] = true,
		["Boba Straw Bat"] = true,
		["Tapioca Trap"] = true,
		["Speed Gears"] = true,
		Sneakers = true,
		["Running Shoes"] = true,
		["Rocket Boots"] = true,
		["Galaxy Kicks"] = true,
		["Comet Kicks"] = true,
		["Boba Blitz"] = true,
	}
	for _, child in speedRoot:GetDescendants() do
		assert(not gearTexts[child.Text], "SpeedShop must contain no gear content")
	end

	local gearRoot = query(modals, "Name", "GEAR SHOPModal")
	assert(gearRoot.Active == false, "GearShop must let clicks pass through")
	local gearBody = query(gearRoot, "Name", "Body")
	local gearHeader = query(gearBody, "Name", "Header")
	local gearContent = query(gearBody, "Name", "Content")
	query(gearHeader, "Text", "GEAR SHOP")
	assert(hud.openModal("GearShop") and gearRoot.Visible and not speedRoot.Visible, "GearShop must replace SpeedShop")
	query(gearContent, "Text", "Hit Gears")
	query(gearContent, "Text", "Speed Gears")
	local gearX = query(gearHeader, "Text", "X")
	local gearRootBounds = rect(gearRoot, rect(modals, area))
	local gearBodyBounds = rect(gearBody, gearRootBounds)
	local gearWindow = rect(gearContent, gearBodyBounds)
	local gearCloseBounds = rect(gearX, rect(gearHeader, gearBodyBounds))
	checkTouchTarget(gearCloseBounds)
	assert(
		gearX.Visible and contains(area, gearCloseBounds) and separate(gearCloseBounds, gearWindow),
		"GearShop X must stay visible above the scroll window"
	)
	assert(gearRoot.BackgroundTransparency == 1, "GearShop must have no backdrop")
	assert(
		gearContent.ClassName == "ScrollingFrame"
			and gearContent.AutomaticCanvasSize == roblox.Enum.AutomaticSize.Y
			and gearContent.ScrollingDirection == roblox.Enum.ScrollingDirection.Y,
		"GearShop must scroll vertically to fit its cards"
	)
	local ownedHitGear = { BobaStrawBat = true, TapiocaTrap = false }
	local trapCap = gearCatalog.TrapChargeCap
	local trapStartingCharges = gearCatalog.StartingTrapCharges
	local trapStunDescription =
		string.format("Stuns for %gs, once per chase", gearCatalog.getGear("TapiocaTrap").trapStunSeconds)
	hud.update(
		normalize({ cash = 500000, rebirthLevel = 3, trapCharges = trapStartingCharges, ownedGear = ownedHitGear })
	)
	local batCard = query(gearContent, "Name", "BobaStrawBat")
	local trapCard = query(gearContent, "Name", "TapiocaTrap")
	for _, hit in
		{
			{ batCard, "Boba Straw Bat", "Stuns for 1s, once per chase" },
			{ trapCard, "Tapioca Trap", trapStunDescription },
		}
	do
		checkReadable(query(hit[1], "Text", hit[2]))
		checkReadable(query(hit[1], "Text", hit[3]))
	end
	query(batCard, "Text", "Owned")
	local trapCount = query(trapCard, "Text", string.format("%d/%d", trapStartingCharges, trapCap))
	local trapButton = query(trapCard, "Text", "Buy $250")
	checkReadable(trapCount)
	checkReadable(trapButton)
	local shoes = gearCatalog.getShoes()
	local shoeNames = { "Sneakers", "Running Shoes", "Rocket Boots", "Galaxy Kicks", "Comet Kicks", "Boba Blitz" }
	local prices = { "Buy $1.5K", "Buy $15K", "Buy $30K", "Buy $60K", "Buy $120K", "Buy $500K" }
	local cards, buttons = {}, {}
	local lastBottom = rect(query(gearContent, "Text", "Speed Gears"), gearWindow).y + 28
	local buttonCount = 0
	for _, child in gearRoot:GetDescendants() do
		local caption = tostring(child.Text or "")
		assert(
			child.Name ~= "SpeedUpgrade"
				and not string.find(caption, "Upgrade", 1, true)
				and not string.find(caption, "Speed Level", 1, true),
			"GearShop must contain no Speed Upgrade content"
		)
		assert(not string.find(string.lower(caption), "coming soon", 1, true), "GearShop must contain no Coming Soon")
		assert(child.ClassName ~= "ViewportFrame", "GearShop must contain no ViewportFrames")
		if child.ClassName == "TextButton" then
			buttonCount += 1
		end
	end
	assert(buttonCount == #shoes + 2, "GearShop must have one button per shoe, the trap buy button, and the X")
	local padding = query(gearContent, "ClassName", "UIPadding")
	local canvas = {
		x = gearWindow.x + padding.PaddingLeft.Offset,
		y = gearWindow.y + padding.PaddingTop.Offset,
		width = gearWindow.width
			- padding.PaddingLeft.Offset
			- padding.PaddingRight.Offset
			- gearContent.ScrollBarThickness,
		height = gearWindow.height,
	}
	local trapBounds = rect(trapCard, canvas)
	local trapButtonBounds = rect(trapButton, trapBounds)
	checkTouchTarget(trapButtonBounds)
	assert(contains(trapBounds, trapButtonBounds), "Trap buy button must fit its card")
	for _, caption in { "Tapioca Trap", string.format("%d/%d", trapStartingCharges, trapCap), trapStunDescription } do
		local labelBounds = rect(query(trapCard, "Text", caption), trapBounds)
		assert(
			contains(trapBounds, labelBounds) and separate(labelBounds, trapButtonBounds) and labelBounds.width >= 120,
			"Trap text must have room beside the buy button"
		)
	end
	for index, shoe in shoes do
		local card = query(gearContent, "Name", shoe.id)
		cards[index] = card
		local name = query(card, "Text", shoeNames[index])
		checkReadable(name)
		checkReadable(query(card, "Text", string.format("%gx Speed", shoe.speedMultiplier)))
		local button = query(card, "Text", prices[index])
		buttons[index] = button
		assert(button.ClassName == "TextButton", "each shoe needs a button")
		checkReadable(button)
		local bounds = rect(card, canvas)
		assert(bounds.y >= lastBottom, "shoe cards must appear in catalog order")
		lastBottom = bounds.y + bounds.height
		local buttonBounds = rect(button, bounds)
		checkTouchTarget(buttonBounds)
		assert(contains(bounds, buttonBounds), "shoe button must fit its card")
		local nameBounds = rect(name, bounds)
		assert(
			contains(bounds, nameBounds) and separate(nameBounds, buttonBounds),
			"shoe names must fit beside the button"
		)
		assert(buttonBounds.width == 112, "shoe button must reserve room for buy and equip captions")
		local scrollLimit = math.max(0, gearContent.CanvasSize.Y.Offset - gearWindow.height)
		bounds.y -= math.clamp(lastBottom - (gearWindow.y + gearWindow.height), 0, scrollLimit)
		assert(contains(gearWindow, bounds), "every shoe card must fit in the scroll window")
	end
	assert(
		lastBottom > gearWindow.y + gearWindow.height
			and gearContent.CanvasSize.Y.Offset >= lastBottom - gearWindow.y + padding.PaddingBottom.Offset,
		"the canvas must scroll past the last shoe card with bottom padding"
	)
	local scrollPosition = roblox.Vector2.new(0, 40)
	gearContent.CanvasPosition = scrollPosition

	local sneakers = shoes[1].id
	local sneakerButton = buttons[1]
	local function clickGear(button: any, remote: string, gearId: string?)
		local before = #requests.gear
		local caption, color = button.Text, button.BackgroundColor3
		button.Activated:Fire()
		local request = requests.gear[before + 1]
		local expectedPayload = if gearId then { gearId = gearId } else {}
		assert(
			#requests.gear == before + 1
				and request.remote == remote
				and type(request.payload) == "table"
				and request.payload.gearId == gearId,
			"gear button must send the exact " .. remote .. " payload"
		)
		for key, value in request.payload do
			assert(expectedPayload[key] == value, "gear button must send the exact " .. remote .. " payload")
		end
		assert(button.Text == caption and button.BackgroundColor3 == color, "gear button must wait for StateSync")
	end
	assert(
		trapButton.Size == sneakerButton.Size and trapButton.Position == sneakerButton.Position,
		"Trap and shoe buy buttons share their size and placement"
	)
	clickGear(trapButton, "BuyGear", "TapiocaTrap")
	for zone, caption in { "Buy $250", "Buy $1K", "Buy $2.5K", "Buy $5K", "Buy $10K" } do
		hud.update(normalize({ cash = 500000, unlockedZone = zone, trapCharges = trapStartingCharges }))
		assert(
			trapButton.Text == caption
				and trapButton.BackgroundColor3 == theme.Palette.shop
				and trapCount.Text == string.format("%d/%d", trapStartingCharges, trapCap),
			"Trap prices follow the unlocked zone"
		)
	end
	hud.update(normalize({ cash = 249, trapCharges = trapStartingCharges }))
	assert(
		trapButton.Text == "Buy $250"
			and trapButton.BackgroundColor3 == theme.Palette.muted
			and trapCount.Text == string.format("%d/%d", trapStartingCharges, trapCap),
		"Unaffordable trap charges retain their price and look dimmed"
	)
	hud.update(normalize({ cash = 500000, rebirthLevel = 3, trapCharges = trapCap }))
	assert(
		trapButton.Text == "FULL" and trapCount.Text == string.format("%d/%d", trapCap, trapCap),
		"Trap card shows FULL at the cap"
	)
	local beforeFullClick = #requests.gear
	trapButton.Activated:Fire()
	assert(#requests.gear == beforeFullClick, "FULL must not request a purchase")

	for index, shoe in shoes do
		local button = buttons[index]
		assert(button.BackgroundColor3 == theme.Palette.shop, "affordable shoes must use the shop color")
		clickGear(button, "BuyGear", shoe.id)
	end
	clickGear(sneakerButton, "BuyGear", sneakers)
	hud.update(normalize({ cash = 499, ownedGear = {} }))
	assert(
		sneakerButton.Text == prices[1] and sneakerButton.BackgroundColor3 == theme.Palette.muted,
		"unaffordable Buy must retain its price and look dimmed"
	)
	clickGear(sneakerButton, "BuyGear", sneakers)
	query(batCard, "Text", "Locked")
	assert(
		trapCount.Text == string.format("%d/%d", trapStartingCharges, trapCap),
		"Trap count uses the snapshot charge balance"
	)
	hud.update(normalize({ ownedGear = { [sneakers] = true } }))
	assert(sneakerButton.Text == "Equip", "owned shoe must show Equip")
	clickGear(sneakerButton, "EquipGear", sneakers)
	hud.update(normalize({ ownedGear = { [sneakers] = true }, equippedShoe = sneakers }))
	assert(sneakerButton.Text == "Equipped", "worn shoe must show Equipped")
	clickGear(sneakerButton, "EquipGear", nil)
	clickGear(sneakerButton, "EquipGear", nil)
	hud.update(normalize({ ownedGear = { [sneakers] = true } }))
	assert(sneakerButton.Text == "Equip", "unequip sync must restore Equip")
	assert(gearContent.CanvasPosition == scrollPosition, "GearShop sync must preserve scroll")
	for index, shoe in shoes do
		assert(
			query(gearContent, "Name", shoe.id) == cards[index] and buttons[index].Parent == cards[index],
			"GearShop sync must preserve shoe card instances"
		)
	end
	gearX.Activated:Fire()
	local requestCount = #requests.gear
	sneakerButton.Activated:Fire()
	assert(#requests.gear == requestCount, "hidden GearShop must ignore shoe clicks")
	assert(not gearRoot.Visible, "X must close GearShop")
	hud.openModal("GearShop")
	services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	assert(not gearRoot.Visible, "Escape must close GearShop")
	hud.openModal("GearShop")
	plus.Activated:Fire()
	assert(speedRoot.Visible and not gearRoot.Visible, "SpeedShop must replace GearShop")

	for _, sample in
		{
			{ level = 1, id = "Sneakers", speed = 16 * 1.1, current = "17.6", next = "19.8" },
			{ level = 1, id = "Sneakers", speed = 16 * 1.1 * 0.75, current = "13.2", next = "14.85", carrying = true },
			{ level = 4, id = "RocketBoots", speed = 23 * 1.3, current = "29.9", next = "33.8" },
			{ level = 14, id = "BobaBlitz", speed = 35 * 1.7, current = "59.5", next = "61.2" },
			{
				level = 4,
				id = "RunningShoes",
				speed = 23 * 1.2 * 0.75,
				current = "20.7",
				next = "23.4",
				carrying = true,
			},
		}
	do
		hud.update(normalize({
			speedLevel = sample.level,
			walkSpeed = sample.speed,
			equippedShoe = sample.id,
			carrying = sample.carrying,
		}))
		assert(query(speedRow, "Text", "Speed " .. sample.current), "HUD must show clean boosted speed")
		query(speedUpgrade, "Text", "Speed " .. sample.current .. " → " .. sample.next)
	end
	hud.update(normalize({ speedLevel = 2 }))
	query(speedUpgrade, "Text", "Speed Level 2")
	query(speedUpgrade, "Text", "Speed 18 → 20")
	assert(tostring(upgrade.Text) == "Upgrade $900", "SpeedShop must update the Cash cost")
	hud.update(normalize({ speedLevel = 14, rebirthLevel = 4, equippedShoe = "BobaBlitz", walkSpeed = 35 * 1.7 }))
	query(speedUpgrade, "Text", "Speed Level 14")
	assert(tostring(upgrade.Text) == "Upgrade $300K" and upgrade.Interactable, "level 14 can upgrade")
	hud.update(normalize({ speedLevel = 15, equippedShoe = "BobaBlitz", walkSpeed = 61.2 }))
	query(speedUpgrade, "Text", "Speed Level 15")
	query(speedUpgrade, "Text", "Speed 61.2")
	query(speedRow, "Text", "Speed 61.2")
	assert(tostring(upgrade.Text) == "MAX" and not upgrade.Interactable, "max Speed must disable Upgrade")

	local otherModals: { [string]: string } = {
		Shop = shopTitle,
		Index = "Index",
		Inventory = inventoryTitle,
		Rebirth = "REBIRTH",
		Codes = "Codes",
		Settings = "Settings",
	}
	for label, title in otherModals do
		local otherRoot = query(modals, "Name", title .. "Modal")
		local otherButton = query(menu, "Text", label)
		otherButton.Activated:Fire()
		assert(otherRoot.Visible and not speedRoot.Visible, label .. " must replace SpeedShop")
		plus.Activated:Fire()
		assert(speedRoot.Visible and not otherRoot.Visible, "SpeedShop must replace " .. label)
	end
	query(speedHeader, "Text", "X").Activated:Fire()
	assert(not speedRoot.Visible, "X must close SpeedShop")
	plus.Activated:Fire()
	services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	assert(not speedRoot.Visible, "Escape must close SpeedShop")
	checkMenu()
	syncModalGeometry(gui, area)
	for body in modalBodies do
		checkModalGeometry(body, rect(body, rect(body.Parent, rect(modals, area))), touch, isPhone(area))
	end
end

local function checkBoothModals(clientSources: Sources, width: number, height: number)
	local hud, gui, services, _, _, _, requests = startHUD(clientSources, width, height)
	local modals = query(gui, "Name", "Modals")
	local function open(key: string, title: string)
		assert(hud.openModal(key), "missing " .. key .. " modal")
		for _, root in modals:GetChildren() do
			assert(root.Visible == (root.Name == title .. "Modal"), "only " .. title .. " should be visible")
		end
	end
	local function modalParts(title: string)
		local root = query(modals, "Name", title .. "Modal")
		local body = query(root, "Name", "Body")
		local header = query(body, "Name", "Header")
		query(header, "Text", title)
		for _, child in root:GetDescendants() do
			assert(child.ClassName ~= "ViewportFrame", title .. " must have no viewport art")
		end
		return root, query(body, "Name", "Content"), query(header, "Text", "X")
	end
	local function checkList(content, list, footer)
		assert(
			list.ClassName == "ScrollingFrame"
				and list.AutomaticCanvasSize == roblox.Enum.AutomaticSize.Y
				and list.ScrollingDirection == roblox.Enum.ScrollingDirection.Y,
			"pedestals must be reachable by vertical scrolling"
		)
		local body = content.Parent
		local size = rect(content, rect(body, screenAreas(width, height)))
		local bounds, button = rect(list, size), rect(footer, size)
		assert(
			bounds.width >= 250
				and bounds.height >= 88
				and bounds.y + bounds.height < button.y
				and (list.ScrollingEnabled == false or button.y + button.height <= size.y + size.height + 8),
			"scrolling list and action must fit without overlap"
		)
		local area, _, touch = screenAreas(width, height)
		checkModalGeometry(body, rect(body, rect(body.Parent, rect(modals, area))), touch, isPhone(area))
	end
	local function escape()
		services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	end

	local sellRoot, sell, sellClose = modalParts(sellTitle)
	open("Sell", sellTitle)
	local emptyCopy = query(sell, "Text", "Steal a Boba from the runway first!")
	local held = query(sell, "Name", "HeldBoba")
	local list = query(sell, "Name", "PedestalList")
	assert(emptyCopy.Visible and not held.Visible and not list.Visible, "Sell must show the empty state")

	local milk, taro = "classic_milk_tea", "taro_pearl"
	local raw = { tutorialDone = true, carrying = { bobaId = milk, mutation = "Gold" }, pedestals = {} }
	hud.update(normalize(raw))
	local heldPrice = catalog.getSellPrice(milk, "Gold")
	query(held, "Text", "Held Boba: Gold Classic Milk Tea")
	assert(held.Visible and not emptyCopy.Visible and not list.Visible, "held-only inventory must show the held card")
	query(held, "Text", "Sell $" .. heldPrice).Activated:Fire()
	assert(requests.sells[1].mode == "carried" and requests.sells[1].slotIndex == nil, "held button must sell carried")
	local heldAction = query(held, "Text", "Sell $" .. heldPrice)
	raw.carrying.effect = "Fizzy"
	hud.update(normalize(raw))
	assert(
		heldAction.Text == "Sell $" .. catalog.getSellPrice(milk, "Gold", "Fizzy"),
		"Sell must refresh the held price on an effect-only change"
	)
	local heldEffect = query(held, "Text", "Fizzy")
	assert(
		heldEffect.Visible and heldEffect.TextColor3 == catalog.getEffect("Fizzy").color,
		"held effect must use its catalog color"
	)
	raw.carrying.effect = "Unknown"
	hud.update(normalize(raw))
	assert(
		not heldEffect.Visible and heldAction.Text == "Sell $" .. heldPrice,
		"unknown held effect must clear the label and boost"
	)

	for slot = 10, 1, -1 do
		local id = if slot == 2 then taro else milk
		local mutation = ({
			"Normal",
			"Diamond",
			"Gold",
			"Normal",
			"Rainbow",
			"Normal",
			"Normal",
			"Galaxy",
			"Normal",
			"Normal",
		})[slot]
		local effect = ({ "Fizzy", "Stormy", "Frosty", "Spicy", "Unknown", true })[slot]
		table.insert(raw.pedestals, { slot = slot, bobaId = id, mutation = mutation, effect = effect })
	end
	local state = normalize(raw)
	hud.update(state)
	local total, count = 0, 0
	local rows = {}
	for _, row in list:GetChildren() do
		if row.Name == "Pedestal" then
			count += 1
			rows[count] = row
			local pedestal = state.pedestalBobas[count]
			assert(row.LayoutOrder == count, "Sell rows must be sorted by slot")
			query(row, "Text", "Pedestal #" .. count)
			query(row, "Text", catalog.getBoba(pedestal.bobaId).name)
			assert(
				query(row, "Text", pedestal.mutation).BackgroundColor3 == catalog.getMutation(pedestal.mutation).color,
				"Sell mutation badge must use catalog color"
			)
			local effect = catalog.getEffect(pedestal.effect)
			if effect then
				assert(
					query(row, "Text", effect.id).TextColor3 == effect.color,
					"Sell row effect must use its catalog color"
				)
			end
			local price = catalog.getSellPrice(pedestal.bobaId, pedestal.mutation, pedestal.effect)
			total += price
			local action = query(row, "Text", "Sell $" .. price)
			if count == 2 then
				assert(action.Activated:count() == 1, "Sell slot needs exactly one request connection")
				action.Activated:Fire()
			end
		end
	end
	assert(count == 10, "Sell must list all ten occupied pedestals")
	assert(requests.sells[2].mode == "slot" and requests.sells[2].slotIndex == 2, "slot button must sell its pedestal")
	local sellAll = query(sell, "Text", "Sell All Cafe Bobas ($" .. total .. ")")
	assert(sellAll.Visible and list.Visible, "Sell All must be available with placed Bobas")
	checkList(sell, list, sellAll)
	sellAll.Activated:Fire()
	assert(
		requests.sells[3].mode == "all" and requests.sells[3].slotIndex == nil,
		"Sell All must sell only placed Bobas"
	)
	assert(#requests.sells == 3, "Sell must send once per button activation")
	local scrollPosition = roblox.Vector2.new(0, 120)
	list.CanvasPosition = scrollPosition
	local resync = table.clone(raw)
	resync.cash = 100
	hud.update(normalize(resync))
	local rowCount = 0
	for _, row in list:GetChildren() do
		if row.Name == "Pedestal" then
			rowCount += 1
			assert(rows[row.LayoutOrder] == row, "identical inventory sync must preserve Sell rows")
		end
	end
	assert(rowCount == count and list.CanvasPosition == scrollPosition, "Sell sync must preserve row count and scroll")
	resync.carrying = { bobaId = taro, mutation = "Diamond" }
	hud.update(normalize(resync))
	query(held, "Text", "Held Boba: Diamond Taro Pearl")
	assert(
		rows[2].Parent == list and list.CanvasPosition == scrollPosition,
		"held Boba updates must preserve Sell rows"
	)
	local changedEffect = table.clone(state.pedestalBobas)
	changedEffect[1] = table.clone(changedEffect[1])
	changedEffect[1].effect = "Stormy"
	local effectOnly = table.clone(state)
	effectOnly.pedestalBobas = changedEffect
	hud.update(effectOnly)
	local newRow = query(list, "LayoutOrder", 1)
	assert(
		newRow ~= rows[1] and query(newRow, "Text", "Stormy").Visible,
		"Sell must refresh a pedestal effect-only change"
	)
	local newTotal = total
		- catalog.getSellPrice(milk, "Normal", "Fizzy")
		+ catalog.getSellPrice(milk, "Normal", "Stormy")
	assert(sellAll.Text == "Sell All Cafe Bobas ($" .. newTotal .. ")", "Sell All must refresh the boosted total")
	hud.update(empty)
	assert(
		rows[2].Parent == nil and list:FindFirstChild("Pedestal") == nil and not sellAll.Visible,
		"Sell must remove stale rows"
	)
	sellClose.Activated:Fire()
	assert(not sellRoot.Visible, "X must close Sell")
	open("Sell", sellTitle)
	escape()
	assert(not sellRoot.Visible, "Escape must close Sell")

	local shakerRoot, shaker, shakerClose = modalParts(shakerTitle)
	local choices = query(shaker, "Name", "ShakeChoices")
	local helper = query(choices, "Text", "Place 3+ of the same Boba on your pedestals to shake!")
	local shake = query(shaker, "Text", "SHAKE!")
	open("Shaker", shakerTitle)
	assert(
		helper.Visible and not shake.Interactable and shake.BackgroundColor3 == theme.Palette.muted,
		"empty Shaker must show help and disable SHAKE!"
	)
	hud.update(state)
	assert(not helper.Visible, "a group with at least three eligible Bobas must hide the helper")
	query(shaker, "Text", "Combine 3+ of the same Boba for a higher mutation! More Bobas = higher chance.")
	checkList(shaker, choices, shake)

	local function getChips()
		local chips = {}
		local count = 0
		for _, chip in choices:GetChildren() do
			if chip.ClassName == "TextButton" then
				count += 1
				for _, label in chip:GetChildren() do
					local slot = tonumber(string.match(label.Text, "^Pedestal #(%d+)$"))
					if slot then
						chips[slot] = chip
					end
				end
			end
		end
		return chips, count
	end
	local chips, chipCount = getChips()
	assert(chips[8] == nil and chipCount == 9, "Shaker must exclude the Galaxy pedestal")
	for _, pedestal in state.pedestalBobas do
		if pedestal.slot ~= 8 then
			local chip = assert(chips[pedestal.slot], "Shaker must show every upgradeable pedestal")
			query(chip, "Text", catalog.getBoba(pedestal.bobaId).name)
			assert(
				query(chip, "Text", pedestal.mutation).BackgroundColor3 == catalog.getMutation(pedestal.mutation).color,
				"Shaker chip mutation badge must use catalog color"
			)
			local effect = catalog.getEffect(pedestal.effect)
			if effect then
				assert(
					query(chip, "Text", effect.id).TextColor3 == effect.color,
					"Shaker chip effect must use its catalog color"
				)
			end
		end
	end
	assert(chips[2].LayoutOrder > chips[10].LayoutOrder, "Shaker must group matching Bobas together")
	hud.update(effectOnly)
	local updatedChips = getChips()
	assert(
		updatedChips[1] ~= chips[1] and query(updatedChips[1], "Text", "Stormy").Visible,
		"Shaker must refresh an effect-only change"
	)
	hud.update(state)
	chips = getChips()

	chips[10].Activated:Fire()
	chips[3].Activated:Fire()
	assert(chips[10].BackgroundColor3 ~= chips[1].BackgroundColor3, "selected chips must be highlighted")
	assert(not shake.Interactable, "fewer than three selected Bobas must disable SHAKE!")
	shake.Activated:Fire()
	assert(#requests.shakes == 0, "disabled SHAKE! must send nothing")
	chips[5].Activated:Fire()
	assert(shake.Interactable, "three of one Boba with mixed mutations must enable SHAKE!")
	local function checkChance(count: number, mutation: string)
		query(
			shaker,
			"Text",
			string.format("%d selected — %.0f%% upgrade chance", count, catalog.getShakeSuccessChance(count) * 100)
		)
		local nextMutation = catalog.getNextMutation(mutation)
		local badge = query(shaker, "Text", "Next: " .. nextMutation.id)
		assert(
			badge.Visible and badge.BackgroundColor3 == nextMutation.color,
			"Shaker target must follow the highest mutation"
		)
	end
	checkChance(3, "Rainbow")
	chips[1].Activated:Fire()
	checkChance(4, "Rainbow")
	chips[4].Activated:Fire()
	checkChance(5, "Rainbow")
	chips[7].Activated:Fire()
	checkChance(6, "Rainbow")
	chips[9].Activated:Fire()
	checkChance(7, "Rainbow")
	chips[5].Activated:Fire()
	checkChance(6, "Gold")
	choices.CanvasPosition = scrollPosition
	hud.update(normalize(resync))
	assert(shake.Interactable, "identical pedestal sync must preserve Shaker selection")
	checkChance(6, "Gold")
	local syncedChips, syncedCount = getChips()
	assert(
		syncedCount == chipCount and choices.CanvasPosition == scrollPosition,
		"Shaker sync must preserve chip count and scroll"
	)
	local selectedSlots = { [1] = true, [3] = true, [4] = true, [7] = true, [9] = true, [10] = true }
	for slot, chip in chips do
		local expectedColor = if selectedSlots[slot] then theme.Palette.settings else theme.Palette.tile
		assert(
			chip == syncedChips[slot] and chip.BackgroundColor3 == expectedColor,
			"Shaker sync must preserve chips and highlights"
		)
	end
	shake.Activated:Fire()
	assert(#requests.shakes == 1, "enabled SHAKE! must send one request")
	local selection = requests.shakes[1]
	assert(
		next(selection) == "slotIndices"
			and next(selection, "slotIndices") == nil
			and table.concat(selection.slotIndices, ",") == "1,3,4,7,9,10"
			and #selection.slotIndices == 6,
		"SHAKE! must send exactly the selected slots in ascending order"
	)
	for index in selection.slotIndices do
		assert(
			type(index) == "number" and index % 1 == 0 and index >= 1 and index <= 6,
			"shake slots must be a dense array"
		)
	end
	chips[2].Activated:Fire()
	assert(
		not shake.Interactable and chips[1].BackgroundColor3 == theme.Palette.tile,
		"a different Boba must replace the selection"
	)
	query(shaker, "Text", "1 selected — pick 3+ matching Bobas")
	shake.Activated:Fire()
	assert(#requests.shakes == 1, "incompatible selections must send nothing")

	local function checkCleared(reason: string)
		assert(not shake.Interactable, reason)
		local current = getChips()
		for _, chip in current do
			assert(chip.BackgroundColor3 == theme.Palette.tile, reason)
		end
		query(shaker, "Text", "Pick 3+ matching Bobas")
		shake.Activated:Fire()
		assert(#requests.shakes == 1, "cleared Shaker selection must send nothing")
	end

	for _, slot in { 10, 1, 3 } do
		chips[slot].Activated:Fire()
	end
	local result = table.clone(raw.pedestals)
	table.remove(result, 1) -- Slot 10
	table.remove(result, 7) -- Slot 3
	hud.update(normalize({ pedestals = result }))
	local remaining = getChips()
	assert(remaining[10] == nil and remaining[3] == nil and remaining[1], "Shaker must remove consumed slots")
	checkCleared("removing selected slots must clear Shaker selection")

	for _, replacement in
		{
			{ slot = 10, bobaId = milk, mutation = "Galaxy" },
			{ slot = 10, bobaId = taro, mutation = "Normal" },
		}
	do
		hud.update(state)
		local eligible = getChips()
		for _, slot in { 10, 1, 3 } do
			eligible[slot].Activated:Fire()
		end
		assert(shake.Interactable, "three eligible Bobas must enable SHAKE! before a slot changes")
		local changed = table.clone(raw.pedestals)
		changed[1] = replacement
		hud.update(normalize({ pedestals = changed }))
		local updated = getChips()
		if replacement.mutation == "Galaxy" then
			assert(updated[10] == nil, "Shaker must drop a selected slot that becomes Galaxy")
		else
			query(updated[10], "Text", "Taro Pearl")
		end
		checkCleared("changing a selected slot must clear Shaker selection")
	end

	hud.update(normalize({ pedestals = { raw.pedestals[1], raw.pedestals[3], raw.pedestals[9], raw.pedestals[10] } }))
	assert(helper.Visible, "Shaker must show help when no variant has three eligible Bobas")
	local chip = query(choices, "Name", "PedestalChoice")
	chip.Activated:Fire()
	open("Sell", sellTitle)
	query(shaker, "Text", "Pick 3+ matching Bobas")
	open("Shaker", shakerTitle)
	query(shaker, "Text", "Pick 3+ matching Bobas")
	chip.Activated:Fire()
	shakerClose.Activated:Fire()
	assert(not shakerRoot.Visible, "X must close Shaker")
	open("Shaker", shakerTitle)
	query(shaker, "Text", "Pick 3+ matching Bobas")
	chip.Activated:Fire()
	escape()
	assert(not shakerRoot.Visible, "Escape must close Shaker")
	open("Shaker", shakerTitle)
	query(shaker, "Text", "Pick 3+ matching Bobas")
end

local function checkBooths(clientSources: Sources)
	local hud, gui, services, newInstance, environment = startHUD(clientSources, 375, 667)
	local modals = query(gui, "Name", "Modals")
	local menu = query(gui, "Name", "MenuArea")
	local player = newInstance("Player")
	services.Players = { LocalPlayer = player }
	local workspace = newInstance("Workspace")
	workspace.Parent = environment.game
	services.Workspace = workspace

	local added, removed = signal(), signal()
	local tags: { [any]: boolean } = {}
	services.CollectionService = {
		GetTagged = function(_, tag)
			assert(tag == "BoothPrompt", "initial scan must use the BoothPrompt tag")
			local tagged = {}
			for instance in tags do
				table.insert(tagged, instance)
			end
			return tagged
		end,
		GetInstanceAddedSignal = function(_, tag)
			assert(tag == "BoothPrompt", "added listener must use the BoothPrompt tag")
			return added
		end,
		GetInstanceRemovedSignal = function(_, tag)
			assert(tag == "BoothPrompt", "removed listener must use the BoothPrompt tag")
			return removed
		end,
		HasTag = function(_, instance, tag)
			return tag == "BoothPrompt" and tags[instance] == true
		end,
	}
	local function named(class: string, name: string, parent: any)
		local instance = newInstance(class)
		instance.Name = name
		instance.Parent = parent
		return instance
	end
	local function stream(instance: any, parent: any)
		instance.Parent = parent
		workspace.DescendantAdded:Fire(instance)
		for _, descendant in instance:GetDescendants() do
			workspace.DescendantAdded:Fire(descendant)
		end
	end
	local function expectModal(name: string?, reason: string)
		for _, root in modals:GetChildren() do
			assert(root.Visible == (root.Name == name), reason .. " (" .. root.Name .. ")")
		end
	end
	local function closeModal()
		services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	end
	local opened = 0
	local boothsModule = luau.load(clientSources["BoothPrompts.luau"], { environment = environment })()
	local deps = {
		localPlayer = services.Players.LocalPlayer,
		openModal = function(key)
			opened += 1
			return hud.openModal(key)
		end,
	}

	local treadmill = named("ProximityPrompt", "BoothPrompt", workspace)
	treadmill:SetAttribute("BoothId", "TreadmillZone")
	tags[treadmill] = true
	local listener = boothsModule.start(deps) -- Map is absent at boot.
	treadmill.Triggered:Fire(player)
	expectModal(speedShopTitle .. "Modal", "existing tagged TreadmillZone must open SpeedShop")
	treadmill.Triggered:Fire(player)
	expectModal(speedShopTitle .. "Modal", "retrigger must keep SpeedShop open")
	assert(hud.openModal("Unknown") == false, "unknown modal key must return false")
	expectModal(speedShopTitle .. "Modal", "unknown modal key must preserve the active modal")
	menuGeometry(menu, (screenAreas(375, 667)))

	local sell = named("ProximityPrompt", "BoothPrompt", workspace)
	sell:SetAttribute("BoothId", "SellBooth")
	tags[sell] = true
	added:Fire(sell)
	sell.Triggered:Fire(player)
	expectModal(sellTitle .. "Modal", "streamed tagged SellBooth must switch SpeedShop to Sell")
	closeModal()
	sell.Triggered:Fire(newInstance("Player"))
	expectModal(nil, "another player must not open a modal")
	sell:SetAttribute("BoothId", "Unknown")
	sell.Triggered:Fire(player)
	expectModal(nil, "unknown booth ID must not open a modal")
	sell:SetAttribute("BoothId", "SellBooth")
	tags[sell] = nil
	removed:Fire(sell)
	sell.Triggered:Fire(player)
	expectModal(nil, "tag removal must disconnect a tag-only prompt")

	local map = named("Folder", "Map", nil)
	stream(map, workspace)
	local booths = named("Folder", "Booths", nil)
	local shakerAnchor = named("Part", "PromptAnchor", named("Model", "BobaShakerBooth", booths))
	local shaker = named("ProximityPrompt", "BoothPrompt", shakerAnchor)
	shaker:SetAttribute("BoothId", 42)
	stream(booths, map)
	hud.update(empty)
	hud.update(normalize({ index = { classic_milk_tea = true } }))
	local badge = query(query(menu, "Text", "Index"), "ClassName", "TextLabel")
	assert(badge.Visible, "new discovery must show the Index badge")
	shaker.Triggered:Fire(player)
	expectModal(shakerTitle .. "Modal", "late untagged BobaShakerBooth must open Shaker")
	assert(badge.Visible, "opening Shaker must preserve the Index badge")
	query(menu, "Text", "Index").Activated:Fire()
	expectModal("IndexModal", "left-menu Index must open Index")
	assert(not badge.Visible, "opening Index must clear the Index badge")
	query(menu, "Text", "Rebirth").Activated:Fire()
	expectModal("REBIRTHModal", "left-menu Rebirth must open Rebirth")
	query(menu, "Text", "Shop").Activated:Fire()
	expectModal(shopTitle .. "Modal", "left-menu Shop must open Shop")

	local gearAnchor = named("Part", "PromptAnchor", named("Model", "GearBooth", booths))
	local gear = named("ProximityPrompt", "BoothPrompt", nil)
	tags[gear] = true
	stream(gear, gearAnchor)
	added:Fire(gear)
	local before = opened
	gear.Triggered:Fire(player)
	expectModal("GEAR SHOPModal", "GearBooth without BoothId must open GearShop")
	assert(opened == before + 1, "tag and fallback must bind the prompt only once")
	tags[gear] = nil
	removed:Fire(gear)
	assert(gear.Triggered:count() == 1, "tag removal must keep one valid fallback binding")
	closeModal()
	gear.Triggered:Fire(player)
	expectModal("GEAR SHOPModal", "prompt must still open through fallback after tag removal")

	local decoy = named("Part", "BoothPrompt", nil)
	stream(decoy, gearAnchor)
	tags[decoy] = true
	added:Fire(decoy)
	assert(decoy.Triggered:count() == 0, "non-prompts must not bind")

	closeModal()
	gearAnchor.Parent = nil
	gear.AncestryChanged:Fire(gear, gearAnchor)
	gear.Triggered:Fire(player)
	expectModal(nil, "removal from the game must disconnect a fallback prompt")
	assert(gear.AncestryChanged:count() == 0 and gear.Destroying:count() == 0, "removal must clean up prompt listeners")
	treadmill.Destroying:Fire()
	treadmill.Triggered:Fire(player)
	expectModal(nil, "Destroying must disconnect a tagged prompt")

	listener.destroy()
	shaker.Triggered:Fire(player)
	expectModal(nil, "destroy must disconnect active prompts")
	assert(added:count() == 0 and removed:count() == 0, "destroy must disconnect tag listeners")
	assert(workspace.DescendantAdded:count() == 0, "destroy must disconnect Workspace listener")

	listener = boothsModule.start(deps)
	shaker.Triggered:Fire(player)
	expectModal(shakerTitle .. "Modal", "existing untagged booth prompt must be scanned at boot")
	listener.destroy()
end

local rejected = 0
local function checkRushAnimation(clientSources: Sources)
	local hud, gui, services = startHUD(clientSources, 375, 667)
	local rush = query(query(gui, "Name", "Messages"), "Name", "RushHourBanner")
	assert(not rush.Visible, "Rush banner must be hidden on join")
	local active, normal = normalize({ isRushHour = true }), empty
	hud.update(active)
	assert(not rush.Visible, "Rush banner must skip initial true sync")
	hud.update(active)
	assert(not rush.Visible, "Rush banner must skip true-to-true sync")
	hud.update(normal)
	assert(not rush.Visible, "Rush banner must skip true-to-false sync")
	hud.update(normal)
	assert(not rush.Visible, "Rush banner must skip false-to-false sync")
	hud.update(active)
	assert(rush.Visible, "Rush banner must show on false-to-true sync")
	assert(
		rush.BackgroundTransparency == 1 and not rush.Active and not rush.Interactable,
		"Rush banner must pass input through with no box"
	)
	local labels, strokes = {}, {}
	for _, label in rush:GetChildren() do
		if label:IsA("TextLabel") then
			table.insert(labels, label)
			assert(
				label.BackgroundTransparency == 1 and not label.Active and not label.Interactable,
				"Rush text must have no background and pass input through"
			)
			assert(label.TextColor3 == roblox.Color3.fromRGB(255, 200, 40), "Rush text must be gold")
			assert(
				label.Font == (roblox.Enum.Font.FredokaOne or roblox.Enum.Font.GothamBlack),
				"Rush text must use the theme font"
			)
			assert(label.TextStrokeTransparency == 1, "Rush text must disable legacy outlines")
			local stroke = query(label, "ClassName", "UIStroke")
			assert(
				stroke.ApplyStrokeMode == roblox.Enum.ApplyStrokeMode.Contextual
					and stroke.Color == roblox.Color3.fromRGB(12, 14, 23)
					and stroke.Thickness >= 2
					and stroke.Thickness <= 3,
				"Rush text needs a dark contextual stroke"
			)
			table.insert(strokes, stroke)
			checkReadable(label)
		end
	end
	local title = query(rush, "Text", "RUSH HOUR!")
	for _, label in labels do
		local lowerText = string.lower(label.Text)
		assert(not string.find(lowerText, "3x", 1, true), "Rush banner must not contain 3X")
		assert(
			not string.find(lowerText, "rare bobas 2.5x more often", 1, true),
			"Rush banner must not contain the old subtitle"
		)
	end
	local subtitle = query(rush, "Text", "2X+ MUTATIONS • MORE RARE BOBAS")
	assert(
		#labels == 2 and title.TextSize > subtitle.TextSize and subtitle.TextWrapped,
		"Rush copy must have a smaller wrapping subtitle"
	)
	local scale = query(rush, "ClassName", "UIScale")
	assert(scale.Scale < 1, "Rush pop must start below normal scale")
	services.advance(0.17)
	assert(scale.Scale > 1 and scale.Scale <= 1.1, "Rush pop must tween above normal scale")
	services.advance(0.14)
	assert(scale.Scale == 1, "Rush pop must settle at normal scale")
	services.advance(3.45)
	hud.update(active)
	assert(
		rush.Visible and scale.Scale == 1 and title.TextTransparency == 0,
		"Repeated true sync must preserve the Rush hold"
	)
	services.advance(0.5)
	assert(not rush.Visible, "Rush banner must auto-hide after its hold and fade")
	for _, label in labels do
		assert(label.TextTransparency == 1, "Rush banner must tween both text fades")
	end
	for _, stroke in strokes do
		assert(stroke.Transparency == 1, "Rush banner must tween both stroke fades")
	end
	hud.update(active)
	assert(not rush.Visible, "Repeated true sync must leave the Rush banner hidden")
	hud.update(normal)
	hud.update(active)
	assert(rush.Visible and scale.Scale < 1, "Later Rush cycle must replay the pop")
	for _, label in labels do
		assert(label.TextTransparency == 0, "Later Rush cycle must reset text transparency")
	end
	for _, stroke in strokes do
		assert(stroke.Transparency == 0, "Later Rush cycle must reset stroke transparency")
	end
	services.advance(3.9)
	hud.update(normal)
	hud.update(active)
	services.advance(0.5)
	assert(rush.Visible and title.TextTransparency == 0, "Old Rush fade and timer must leave the new banner visible")
	hud.destroy()
	assert(next(services.timers) == nil, "HUD teardown must cancel Rush tweens and timers")
end

local function checkEffectLayout(hud: any, hudGui: any, services: any, hudArea: any, drop: any?, device: any?)
	local hudLayer = query(hudGui, "Name", "HUD")
	local messages = query(hudGui, "Name", "Messages")
	local menu = query(hudGui, "Name", "MenuArea")
	local rush = query(messages, "Name", "RushHourBanner")
	local toast = query(messages, "Name", "Toast")
	local reveal = query(messages, "Name", "EffectReveal")
	local tutorialLabel = query(hudLayer, "Name", "TutorialBanner")
	local function checkRevealBounds()
		local bounds = rect(reveal, hudArea)
		assert(reveal.Visible and contains(hudArea, bounds), "effect reveal must fit the HUD safe area")
		local footer = query(hudLayer, "Name", "Footer")
		local stats = query(footer, "Name", "Stats")
		local speed = rect(query(stats, "Name", "SpeedRow"), rect(stats, rect(footer, hudArea)))
		local center = bounds.x + bounds.width / 2
		local rightEdge = hudArea.x + hudArea.width - 12
		assert(
			math.abs(center - (hudArea.x + hudArea.width / 2)) < 0.01
				or math.abs(center - (rect(menu, hudArea).x + rect(menu, hudArea).width + 17 + rightEdge) / 2) <= 1
				or math.abs(center - (speed.x + speed.width + 4 + rightEdge) / 2) <= 1,
			"effect reveal must center within its lane"
		)
		for _, label in { rush, tutorialLabel, toast } do
			if label.Visible then
				local neighbor = rect(label, hudArea)
				assert(separate(bounds, neighbor), "effect reveal must clear " .. label.Name)
				if label ~= toast or toast.Position.Y.Scale == 0 then
					assert(bounds.y > neighbor.y + neighbor.height, "effect reveal must stack below " .. label.Name)
				end
			end
		end
		for _, neighbor in menuGeometry(menu, hudArea) do
			assert(separate(bounds, neighbor), "effect reveal must clear the menu")
		end
		assert(not drop or not drop.Visible or separate(bounds, rect(drop, device)), "effect reveal must clear Drop")
		return bounds
	end
	hud.update(normalize({ isRushHour = true }))
	hud.showToast("Welcome")
	services.advance(0.17)
	assert(
		rush.Visible and tutorialLabel.Visible and toast.Visible,
		"reveal geometry must exercise the full message stack"
	)
	checkRevealBounds()
	services.inSafeZone = true
	hud.update(normalize({ carrying = true, isRushHour = true }))
	assert(
		tutorialLabel.Visible and tutorialLabel.Text == "Place on an empty pedestal in YOUR CAFE!",
		"safe-zone tutorial must show with the reveal"
	)
	local stacked = checkRevealBounds()
	hud.openModal("Sell")
	syncModalGeometry(hudGui, hudArea)
	local modalLayer = query(hudGui, "Name", "Modals")
	local sellRoot = query(modalLayer, "Name", "SELL BOBASModal")
	local body = query(sellRoot, "Name", "Body")
	local bodyBounds = rect(body, rect(sellRoot, rect(modalLayer, hudArea)))
	local close =
		rect(query(query(body, "Name", "Header"), "Text", "X"), rect(query(body, "Name", "Header"), bodyBounds))
	checkTouchTarget(close)
	assert(contains(hudArea, close) and separate(close, checkRevealBounds()), "effect reveal must clear the fixed X")
	assert(
		rect(query(body, "Name", "Content"), bodyBounds).height >= 44,
		"effect reveal must leave a usable scroll window"
	)
	services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	services.advance(2.85)
	local withoutToast = checkRevealBounds()
	assert(not toast.Visible and withoutToast.y < stacked.y, "effect reveal must reflow when a toast expires")
	hud.update(normalize({ tutorialDone = true, carrying = true, isRushHour = true }))
	assert(
		not tutorialLabel.Visible and checkRevealBounds().y < withoutToast.y,
		"effect reveal must reflow when the tutorial ends"
	)
end

local function checkNotchedEffectLayout(clientSources: Sources)
	local hud, gui, services = startHUD(clientSources, 812, 375, 58)
	local area = screenAreas(812, 375, 58)
	local reveal = query(query(gui, "Name", "Messages"), "Name", "EffectReveal")
	hud.update(normalize({ tutorialDone = true }))
	hud.setChaseClearance(107)
	hud.showEffectReveal("matcha_cream_boba", "Stormy")
	assert(not reveal.Visible, "effect reveal must defer during the chase on notched phones")
	hud.setChaseClearance(0)
	checkEffectLayout(hud, gui, services, area)
	hud.destroy()
end

local function checkUrgency(
	clientSources: Sources,
	viewportWidth: number?,
	viewportHeight: number?,
	topInset: number?,
	testTouchRegressions: boolean?
)
	local width, height = viewportWidth or 375, viewportHeight or 667
	local insetY = topInset or 36
	local hud, hudGui, services, newInstance, environment = startHUD(clientSources, width, height, insetY)
	local hudArea, device, touch = screenAreas(width, height, insetY)
	local hudLayer = query(hudGui, "Name", "HUD")
	local playerGui = hudGui.Parent
	local function child(class: string, name: string, parent: any): any
		local item = newInstance(class)
		item.Name = name
		item.Parent = parent
		return item
	end
	local workspace = newInstance("Workspace")
	local map = child("Folder", "Map", workspace)
	local safeZone = child("Folder", "SafeZone", map)
	local line = child("Part", "SafeZoneLine", safeZone)
	local vector = roblox.Vector3.new
	line.Position = vector(0, 0, -4)
	line:SetAttribute("SafeZoneZ", 10)
	local character = newInstance("Model")
	local root = child("Part", "HumanoidRootPart", character)
	local humanoid = child("Humanoid", "Humanoid", character)
	humanoid.Health = 100
	root.Position = vector(0, 0, 11)
	local pose = roblox.CFrame.new(1, 2, 3)
	local camera = { FieldOfView = 70, CFrame = pose }
	workspace.CurrentCamera = camera
	services.Workspace = workspace
	local player = newInstance("Player")
	player.UserId = 42
	player.Character = character
	player.WaitForChild = function()
		return playerGui
	end
	services.Players = { LocalPlayer = player }

	local requests = 0
	local remote = newInstance("RemoteEvent")
	remote.FireServer = function(self, ...)
		assert(self == remote and select("#", ...) == 0, "Drop must fire DropBoba with no arguments")
		requests += 1
	end
	services.ReplicatedStorage.Shared.Remotes = "Remotes"
	local requireModule = environment.require
	environment.require = function(name)
		if name == "Remotes" then
			return {
				getRemote = function(remoteName)
					assert(remoteName == "DropBoba", "Drop must look up DropBoba")
					return remote
				end,
			}
		end
		return requireModule(name)
	end

	local now = 0
	local render: ((number) -> ())? = nil
	local renderKey: string? = nil
	environment.os = {
		clock = function()
			return now
		end,
	}
	services.RunService = {
		BindToRenderStep = function(_, name, priority, handler)
			assert(priority == roblox.Enum.RenderPriority.Camera.Value + 1, "shake must run after the camera")
			render = handler
			renderKey = name
		end,
		UnbindFromRenderStep = function(_, name)
			assert(renderKey == name, "destroy must unbind the urgency frame callback")
			render = nil
		end,
	}
	local urgencyModule = luau.load(clientSources["HeistUrgency.luau"], { environment = environment })()
	local clearance = 0
	local urgency = urgencyModule.start(function(pixels)
		clearance = pixels
		hud.setChaseClearance(pixels)
	end)
	local gui = query(playerGui, "Name", "HeistUrgency")
	local banner = query(gui, "Name", "RunBanner")
	local badge = query(banner, "Name", "BaristaWarning")
	local controls = query(playerGui, "Name", "HeistControls")
	assert(controls.ScreenInsets == roblox.Enum.ScreenInsets.DeviceSafeInsets, "Drop needs hardware safe insets")
	assert(
		gui.ScreenInsets == roblox.Enum.ScreenInsets.None
			and gui.ClipToDeviceSafeArea == false
			and controls.DisplayOrder < (hudGui.DisplayOrder or 0),
		"vignette must remain full screen with urgency under modals"
	)
	gui.AbsoluteSize = roblox.Vector2.new(width, height)
	controls.AbsoluteSize = roblox.Vector2.new(device.width, device.height)
	controls:GetPropertyChangedSignal("AbsoluteSize"):Fire()
	local drop = query(controls, "Name", "DropBoba")
	local edge = query(gui, "Name", "UrgencyEdgeTop")
	assert(gui.DisplayOrder == -1 and (hudGui.DisplayOrder or 0) == 0, "open modals must layer above urgency")
	assert(not gui.ResetOnSpawn and not banner.Visible and not drop.Visible, "urgency must persist and start hidden")
	assert(banner.Text == "RUN!!", "runway banner copy")
	local function checkChaseText(label: any, minThickness: number, maxThickness: number): any
		assert(label.BackgroundTransparency == 1, label.Name .. " must have a transparent background")
		assert(label.BorderSizePixel == 0, label.Name .. " must be borderless")
		assert(label.TextColor3 == roblox.Color3.fromRGB(235, 40, 40), label.Name .. " must use red text")
		assert(label.Font == roblox.Enum.Font.FredokaOne, label.Name .. " must use FredokaOne")
		assert(label.TextStrokeTransparency == 1, label.Name .. " must disable the legacy text stroke")
		local stroke = query(label, "ClassName", "UIStroke")
		assert(
			stroke.ApplyStrokeMode == roblox.Enum.ApplyStrokeMode.Contextual
				and math.max(stroke.Color.R, stroke.Color.G, stroke.Color.B) < 0.15
				and stroke.Thickness >= minThickness
				and stroke.Thickness <= maxThickness,
			label.Name .. " must use a dark contextual text stroke"
		)
		for _, child in label:GetChildren() do
			assert(
				(child.ClassName ~= "UIStroke" or child == stroke)
					and child.ClassName ~= "UICorner"
					and child.ClassName ~= "UIGradient"
					and child.ClassName ~= "UIScale",
				label.Name .. " must only style the text"
			)
		end
		checkReadable(label)
		return stroke
	end
	local phone = isPhone(hudArea)
	local portrait = hudArea.width < 550
	local runTextSize = if portrait then 52 elseif phone then 48 else 64
	local badgeTextSize = if portrait then 22 elseif phone then 21 else 24
	local runBox = if portrait then { 180, 57 } elseif phone then { 160, 51 } else { 224, 68 }
	local badgeBox = if portrait then { 290, 34 } elseif phone then { 272, 32 } else { 336, 38 }
	local bannerStroke = checkChaseText(banner, 3, 4.8)
	checkChaseText(badge, 2.75, 3)
	for _, row in { { banner, runTextSize, runBox }, { badge, badgeTextSize, badgeBox } } do
		local label, size, box = row[1], row[2], row[3]
		assert(
			query(label, "ClassName", "UITextSizeConstraint").MaxTextSize == size,
			label.Name .. " must use larger text"
		)
		assert(label.Size.X.Offset == box[1] and label.Size.Y.Offset == box[2], label.Name .. " must use a larger box")
	end
	assert(
		drop.Text == "Drop" and drop.Active and drop.Interactable and drop.Font == roblox.Enum.Font.GothamBlack,
		"Drop button style and input"
	)
	query(drop, "ClassName", "UICorner")
	query(drop, "ClassName", "UIStroke")
	assert(
		drop.AnchorPoint == roblox.Vector2.new(0.5, 1)
			and drop.Position.X.Scale == 0.5
			and drop.Position.X.Offset == 0
			and drop.Position.Y.Scale == 1
			and drop.Position.Y.Offset <= -86,
		"Drop must clear the native Backpack bar"
	)

	local frameCount = 0
	local viewport = { x = 0, y = 0, width = width, height = height }
	local rotations = { Top = 90, Bottom = 270, Left = 0, Right = 180 }
	for _, item in gui:GetDescendants() do
		if item.ClassName == "Frame" then
			frameCount += 1
			local side = string.match(item.Name, "^UrgencyEdge(%a+)$")
			assert(side and rotations[side], "urgency frame must be a named outer band")
			local bounds = rect(item, viewport)
			local horizontal = side == "Top" or side == "Bottom"
			local thickness = if horizontal then bounds.height / viewport.height else bounds.width / viewport.width
			local spansEdge = if horizontal then bounds.width == viewport.width else bounds.height == viewport.height
			local gap = if side == "Top"
				then bounds.y
				elseif side == "Bottom" then viewport.height - bounds.y - bounds.height
				elseif side == "Left" then bounds.x
				else viewport.width - bounds.x - bounds.width
			assert(
				spansEdge and math.abs(gap) < 0.01 and math.abs(thickness - 0.14) <= 0.015,
				"urgency must use thin outer bands"
			)
			assert(item.Active == false and not item.Visible, "urgency edges must start hidden and pass clicks through")
			local gradient = query(item, "ClassName", "UIGradient")
			local fade = gradient.Transparency.Keypoints
			assert(
				gradient.Rotation == rotations[side] and fade[1].Value == 0 and fade[#fade].Value == 1,
				"edge must fade toward the center"
			)
			rotations[side] = nil
		end
	end
	assert(frameCount == 4, "urgency must have four edges")
	local new = environment.Instance.new
	environment.Instance.new = function()
		error("urgency animation creates instances")
	end

	local function step(dt: number)
		assert(render, "urgency must bind a frame callback")(dt)
	end
	local function carry(value: boolean)
		urgency.update(normalize({ carrying = value }))
	end
	local function near(actual: number, expected: number): boolean
		return math.abs(actual - expected) < 0.001
	end
	local bobaristaBonk = "An Angry Bobarista knocked your Boba loose!"
	local batBonk = "A straw bat knocked your Boba loose!"
	drop.Activated:Fire()
	urgency.onToast(bobaristaBonk, "warning")
	step(1)
	assert(requests == 0, "Drop must only fire while carrying")
	assert(not edge.Visible and camera.FieldOfView == 70 and camera.CFrame == pose, "urgency requires a carry")

	carry(true)
	assert(
		banner.Visible and not badge.Visible and drop.Visible,
		"RUN!! and Drop must show immediately on runway carry"
	)
	assert(edge.Visible and edge.BackgroundTransparency <= 0.55, "carry must immediately show a strong vignette")
	assert(camera.FieldOfView == 78, "runway carry must immediately add eight FOV")
	local farTransparency = edge.BackgroundTransparency
	now = 0.12
	step(0)
	assert(
		camera.CFrame ~= pose and edge.BackgroundTransparency ~= farTransparency,
		"runway carry must pulse and shake twice per heartbeat"
	)
	now = 0.23
	step(0)
	assert(camera.CFrame == pose, "the heartbeat must pause between beats")
	now = 0.33
	step(0)
	assert(camera.CFrame ~= pose, "the heartbeat must have a second beat")
	now = 0
	step(0)
	drop.Activated:Fire()
	drop.Activated:Fire()
	assert(requests == 1, "Drop must debounce double taps")

	local runtime = child("Folder", "Runtime", workspace)
	workspace.ChildAdded:Fire(runtime)
	local baristas = child("Folder", "ActiveBaristas", runtime)
	runtime.ChildAdded:Fire(baristas)
	local part = child("Part", "BaristaPart", baristas)
	part.Position = root.Position + vector(46, 0, 0)
	step(1)
	assert(not badge.Visible and camera.CFrame == pose, "46 studs must stay outside badge and micro-shake range")
	assert(
		camera.FieldOfView > 78 and edge.BackgroundTransparency < farTransparency,
		"urgency must grow within 50 studs"
	)
	part.Position = root.Position + vector(44.6, 0, 0)
	step(1)
	checkDisplayText(badge.Text)
	assert(
		badge.Visible and tostring(badge.Text) == "BOBARISTA CHASING! 45m",
		"chase badge must round the distance inside 45 studs"
	)
	local initialThickness = bannerStroke.Thickness
	now = 0.12
	step(0)
	checkChaseText(banner, 3, 4.8)
	checkChaseText(badge, 2.75, 3)
	assert(badge.Visible and bannerStroke.Thickness > initialThickness, "RUN!! text stroke must pulse")
	now = 0
	part.Position = root.Position + vector(39, 0, 0)
	step(1)
	assert(camera.CFrame ~= pose, "micro-shake must start inside 40 studs")
	local bannerBounds = rect(banner, viewport)
	local badgeBounds = rect(badge, bannerBounds)
	local dropBounds = rect(drop, device)
	local menu = query(hudGui, "Name", "MenuArea")
	local messages = query(hudGui, "Name", "Messages")
	local toast = query(messages, "Name", "Toast")
	local tutorialLabel = query(hudLayer, "Name", "TutorialBanner")
	local weatherReveal = query(messages, "Name", "EffectReveal")
	local landscape = phone and not portrait
	hud.showToast("Welcome")
	assert(
		tutorialLabel.Size.Y.Offset == (if phone then 24 else 35)
			and toast.Size.Y.Offset == (if phone then 29 else 38)
			and toast.Position.Y.Offset - tutorialLabel.Position.Y.Offset - tutorialLabel.Size.Y.Offset == (if portrait
				then 4
				else 7)
			and weatherReveal.Size.X.Offset <= math.min(500, (hudArea.width - 24) / 1.07),
		"chase messages must keep their assigned heights, gap and width limit"
	)
	assert(
		banner.AnchorPoint.X == 0.5
			and banner.AnchorPoint.Y == 0
			and banner.Position.X.Scale == 0.5
			and banner.Position.X.Offset == 0
			and banner.TextXAlignment == roblox.Enum.TextXAlignment.Center,
		"RUN!! must be centered"
	)
	local topGap = banner.Position.Y.Offset - insetY
	assert(banner.Position.Y.Scale == 0 and topGap >= 10 and topGap <= 14, "RUN!! must sit just below the topbar")
	assert(
		badge.AnchorPoint.X == 0.5
			and badge.AnchorPoint.Y == 0
			and badge.Position.X.Scale == 0.5
			and badge.Position.X.Offset == 0
			and badge.TextXAlignment == roblox.Enum.TextXAlignment.Center
			and badgeBounds.y > bannerBounds.y + bannerBounds.height,
		"chase badge must be centered below RUN!!"
	)
	local function checkMessages(parent: any)
		local tutorial = rect(query(parent, "Name", "TutorialBanner"), hudArea)
		local toastBounds = rect(toast, hudArea)
		assert(
			badgeBounds.y + badgeBounds.height < tutorial.y
				and tutorial.y + tutorial.height < toastBounds.y
				and toastBounds.y + toastBounds.height <= height,
			"tutorial and toast must clear the chase stack and fit on screen"
		)
		return tutorial
	end
	checkMessages(hudLayer)
	hud.update(normalize({ tutorialDone = true }))
	local toastOnly = rect(toast, hudArea)
	assert(
		badgeBounds.y + badgeBounds.height < toastOnly.y and toastOnly.y + toastOnly.height <= height,
		"toast alone must clear the chase stack and fit on screen"
	)
	hud.update(empty)
	hud.openModal("GearShop")
	syncModalGeometry(hudGui, hudArea)
	checkOpenModalToast(hudGui, hudArea, query(query(hudGui, "Name", "Modals"), "Name", "GEAR SHOPModal"))
	checkMessages(hudLayer)
	services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	local footer = query(hudLayer, "Name", "Footer")
	local footerBounds = rect(footer, hudArea)
	local statsNode = query(footer, "Name", "Stats")
	local row = query(statsNode, "Name", "SpeedRow")
	local plus = query(row, "Text", "+")
	local statsBounds = rect(statsNode, footerBounds)
	local rowBounds = rect(row, statsBounds)
	for _, layer in { hudLayer, menu, footer, messages, query(hudGui, "Name", "Modals") } do
		assert(layer.BackgroundTransparency == 1 and layer.Active == false, "HUD layers must let Drop receive taps")
	end
	local tutorial = rect(query(hudLayer, "Name", "TutorialBanner"), hudArea)
	local toastBounds = rect(toast, hudArea)
	local neighbors = menuGeometry(menu, hudArea)
	for _, bounds in neighbors do
		assert(
			separate(bounds, tutorial) and separate(bounds, toastBounds),
			"compact menu strip must clear the chase stack and tutorial"
		)
	end
	table.insert(neighbors, statsBounds)
	table.insert(neighbors, rowBounds)
	for _, bounds in { bannerBounds, badgeBounds, dropBounds, tutorial, toastBounds } do
		assert(contains(device, bounds), "urgency controls and messages must fit in the safe area")
		for _, hudBounds in neighbors do
			assert(separate(bounds, hudBounds), "gameplay menu and stats must clear the urgency controls")
		end
		if touch then
			checkNativeZones(bounds, device, "urgency")
		end
	end
	assert(separate(dropBounds, toastBounds) and separate(dropBounds, tutorial), "messages must clear Drop")
	local rush = query(messages, "Name", "RushHourBanner")
	local rushScale = query(rush, "ClassName", "UIScale")
	local function checkRushBounds(chasing: boolean)
		assert(rush.Visible, "Rush banner must show when its lane is clear")
		local bounds = rect(rush, hudArea)
		assert(contains(hudArea, bounds) and contains(device, bounds), "Rush pop must fit the HUD safe area")
		local center = bounds.x + bounds.width / 2
		local rightLaneCenter = (
			rect(menu, hudArea).x
			+ rect(menu, hudArea).width
			+ 17
			+ hudArea.x
			+ hudArea.width
			- 12
		) / 2
		local footerLaneCenter = (rowBounds.x + rowBounds.width + 4 + hudArea.x + hudArea.width - 12) / 2
		assert(
			near(center, hudArea.x + hudArea.width / 2)
				or (not phone and (math.abs(center - rightLaneCenter) <= 1 or math.abs(center - footerLaneCenter) <= 1)),
			"Rush pop must center within its lane"
		)
		if chasing then
			assert(
				separate(bounds, bannerBounds) and separate(bounds, badgeBounds),
				"Rush pop must clear RUN!! and the chase badge"
			)
		end
		assert(not drop.Visible or separate(bounds, dropBounds), "Rush pop must clear Drop")
		for _, neighbor in menuGeometry(menu, hudArea) do
			assert(separate(bounds, neighbor), "Rush pop must clear menu")
		end
		assert(separate(bounds, statsBounds), "Rush pop must clear stats")
		local tutorialNode = query(hudLayer, "Name", "TutorialBanner")
		local shiftedTutorial = rect(tutorialNode, hudArea)
		local shiftedToast = rect(toast, hudArea)
		assert(
			contains(hudArea, shiftedToast)
				and separate(bounds, shiftedToast)
				and (
					not tutorialNode.Visible
					or (
						contains(hudArea, shiftedTutorial)
						and separate(bounds, shiftedTutorial)
						and separate(shiftedTutorial, shiftedToast)
					)
				),
			"Rush pop must leave room for tutorial and toast"
		)
		if touch then
			checkNativeZones(bounds, device, "Rush pop")
			if tutorialNode.Visible then
				checkNativeZones(shiftedTutorial, device, "tutorial with Rush")
			end
			checkNativeZones(shiftedToast, device, "toast with Rush")
		end
	end
	hud.update(normalize({ isRushHour = true, carrying = true }))
	if landscape then
		assert(not rush.Visible, "Compact landscape Rush must wait for the chase lane to clear")
	else
		services.advance(0.17)
		checkRushBounds(true)
	end
	carry(false)
	hud.update(normalize({ isRushHour = true }))
	if landscape then
		services.advance(0.17)
	end
	checkRushBounds(false)
	carry(true)
	hud.update(normalize({ isRushHour = true, carrying = true }))
	if landscape then
		assert(not rush.Visible, "Compact landscape Rush must yield to a new chase")
	else
		checkRushBounds(true)
	end
	carry(false)
	hud.update(normalize({ isRushHour = true }))
	services.advance(4.2)
	assert(not rush.Visible, "Rush banner must hide when its animation finishes")
	hud.update(empty)
	carry(true)
	assert(
		rect(query(hudLayer, "Name", "TutorialBanner"), hudArea).y == tutorial.y
			and rect(toast, hudArea).y == toastBounds.y,
		"Rush banner must restore tutorial and toast placement"
	)
	hud.showToast("Welcome")
	hud.update(normalize({ activeEvent = "SodaShower", carrying = true }))
	if landscape then
		assert(not rush.Visible, "compact landscape weather must defer until carrying and chase end")
		hud.update(normalize({ carrying = true }))
		carry(false)
		hud.update(empty)
		assert(not rush.Visible and not services.eventCues, "ending queued weather during a chase must cancel it")
		carry(true)
		hud.update(normalize({ activeEvent = "SodaShower", carrying = true }))
	else
		services.advance(0.17)
		checkRushBounds(true)
	end
	hud.showEffectReveal("matcha_cream_boba", "Fizzy")
	assert(not weatherReveal.Visible, "effect reveal must wait during a chase with weather")
	carry(false)
	hud.update(normalize({ activeEvent = "SodaShower" }))
	services.advance(0.17)
	assert(rush.Name == "WeatherEventBanner", "weather must take the announcement slot when clear")
	checkRushBounds(false)
	local revealBounds = rect(weatherReveal, hudArea)
	assert(weatherReveal.Visible and contains(hudArea, revealBounds), "reveal must fit with the weather banner")
	for _, neighbor in { rush, toast, query(hudLayer, "Name", "TutorialBanner") } do
		assert(separate(revealBounds, rect(neighbor, hudArea)), "reveal must clear " .. neighbor.Name)
	end
	assert(not drop.Visible or separate(revealBounds, dropBounds), "reveal must clear Drop with weather")
	for _, neighbor in menuGeometry(menu, hudArea) do
		assert(separate(revealBounds, neighbor), "reveal must clear the menu with weather")
	end
	hud.openModal("GearShop")
	syncModalGeometry(hudGui, hudArea)
	assert(not rush.Visible, "weather announcement must clear an open modal")
	local weatherModal = query(query(hudGui, "Name", "Modals"), "Name", "GEAR SHOPModal")
	checkOpenModalToast(hudGui, hudArea, weatherModal)
	services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	services.advance(4.2)
	hud.update(empty)
	carry(true)
	hud.showToast("Welcome")
	local function checkTouchControls()
		local checkedDrop, checkedPlus = rect(drop, device), rect(plus, rowBounds)
		for _, target in { checkedDrop, checkedPlus } do
			assert(contains(device, target), "touch control must be inside safe area")
			checkTouchTarget(target)
			checkNativeZones(target, device, "touch control")
		end
		assert(separate(checkedDrop, checkedPlus), "Drop and Speed + must not overlap")
	end
	if touch then
		checkTouchControls()
	else
		assert(
			drop.Position.Y.Offset == -86 and dropBounds.width == 124,
			"desktop Drop must keep its original placement"
		)
	end
	if testTouchRegressions then
		assert(touch, "touch regression checks require a touch viewport")
		-- Move the real Drop into each reserved corner, then shrink the real Speed +.
		local savedPosition, savedSize = drop.Position, plus.Size
		for _, mutation in
			{
				{ roblox.UDim2.new(1, -53, 1, -8), nil, "jump-button" },
				{ roblox.UDim2.new(0, 53, 1, -8), nil, "thumbstick" },
				{ savedPosition, roblox.UDim2.fromOffset(43, 44), "44px" },
			}
		do
			drop.Position = mutation[1]
			plus.Size = mutation[2] or savedSize
			local ok, reason = pcall(checkTouchControls)
			assert(
				not ok and string.find(tostring(reason), mutation[3], 1, true),
				"touch checker accepted " .. mutation[3]
			)
			rejected += 1
		end
		drop.Position, plus.Size = savedPosition, savedSize
	end

	local model = child("Model", "BaristaModel", baristas)
	model.GetPivot = function()
		return roblox.CFrame.new(root.Position)
	end
	now = math.pi / 12
	step(2)
	assert(near(camera.FieldOfView, 86), "nearest barista must drive the FOV up to +16")
	assert(
		near(edge.BackgroundTransparency, 0.18) and badge.Text == "BOBARISTA CHASING! 1m",
		"close barista must intensify the vignette and clamp badge distance"
	)
	assert(near((camera.CFrame.Position - pose.Position).Magnitude, 0.18), "close barista micro-shake must reach 0.18")
	local shaken = camera.CFrame
	step(1)
	assert(camera.CFrame == shaken, "repeated frame offsets must not accumulate")
	urgency.setShakeEnabled(false)
	assert(camera.CFrame == pose, "disabling shake must clear the current offset immediately")
	step(1)
	assert(
		camera.CFrame == pose and banner.Visible and drop.Visible and edge.Visible and near(camera.FieldOfView, 86),
		"method OFF must disable proximity shake while keeping all other urgency effects"
	)
	urgency.onToast(bobaristaBonk, "warning")
	carry(false)
	assert(
		camera.CFrame == pose and edge.Visible and near(edge.BackgroundTransparency, 0.20),
		"method OFF must preserve the flash without bonk shake"
	)
	now += 0.34
	step(0.34)
	assert(
		edge.Visible and near(edge.BackgroundTransparency, 0.20) and camera.CFrame == pose,
		"bonk flash must last 0.35 seconds after a toast-first bonk"
	)
	now += 0.02
	step(0.02)
	assert(not edge.Visible and edge.BackgroundTransparency == 1, "bonk flash must hide after 0.35 seconds")

	carry(true)
	urgency.setShakeEnabled(true)
	step(2)
	assert(camera.CFrame ~= pose, "method ON must restore shake")
	player:SetAttribute("CameraShakeEnabled", false)
	step(1)
	assert(
		camera.CFrame == pose and banner.Visible and drop.Visible and edge.Visible and near(camera.FieldOfView, 86),
		"attribute OFF must disable proximity shake while keeping all other urgency effects"
	)
	carry(false)
	urgency.onToast(bobaristaBonk, "warning")
	assert(
		camera.CFrame == pose and edge.Visible and near(edge.BackgroundTransparency, 0.20),
		"attribute OFF must preserve the flash without bonk shake"
	)
	now += 0.4
	step(1)
	assert(
		not edge.Visible and not banner.Visible and not badge.Visible and not drop.Visible,
		"carry end must hide urgency and Drop after the flash"
	)
	assert(camera.FieldOfView == 70, "FOV must ease back to base after carry ends")
	camera.FieldOfView = 64
	step(1)
	assert(camera.FieldOfView == 64, "restored FOV must stop receiving writes")

	player:SetAttribute("CameraShakeEnabled", true)
	carry(true)
	step(1)
	assert(camera.CFrame ~= pose, "attribute ON must restore shake")
	carry(false)
	urgency.onToast("You dropped your Boba.", nil)
	assert(camera.CFrame == pose and not edge.Visible, "manual drop must not flash or shake")
	urgency.onToast("You dropped your Boba when you fell.", "warning")
	assert(camera.CFrame == pose and not edge.Visible, "death drop must not flash or shake")
	urgency.onToast("An Angry Barista knocked your Boba loose!", "warning")
	assert(camera.CFrame == pose and not edge.Visible, "legacy toast must not flash or shake")
	urgency.onToast(bobaristaBonk, "warning")
	assert(edge.Visible and near(edge.BackgroundTransparency, 0.20), "clear-before-toast bonk must still flash")
	assert(near((camera.CFrame.Position - pose.Position).Magnitude, 0.45), "bonk must start with a 0.45-stud punch")
	now += 0.2
	step(0.2)
	local punch = (camera.CFrame.Position - pose.Position).Magnitude
	assert(punch > 0 and punch < 0.45, "bonk shake must decay")
	now += 0.19
	step(1)
	assert(camera.CFrame == pose and not edge.Visible, "bonk shake must finish cleanly")

	carry(true)
	urgency.onToast(batBonk, "warning")
	carry(false)
	assert(camera.CFrame ~= pose and edge.Visible, "bat bonk must shake and flash if its toast arrives first")
	now += 1
	urgency.onToast(batBonk, "warning")
	step(1)
	assert(camera.CFrame == pose and not edge.Visible, "stale carry must not trigger a bonk effect")
	root.Position = vector(0, 0, 11)
	carry(true)
	step(1)
	root.Position = vector(0, 0, 10)
	step(0.05)
	assert(
		not banner.Visible
			and not badge.Visible
			and not edge.Visible
			and edge.BackgroundTransparency == 1
			and camera.CFrame == pose
			and drop.Visible,
		"SafeZoneZ must hide urgency at the boundary and keep Drop available"
	)
	assert(camera.FieldOfView > 64 and camera.FieldOfView < 80, "crossing the boundary must ease FOV back")
	drop.Activated:Fire()
	assert(requests == 2, "Drop must work in the safe zone")
	root.Position = vector(0, 0, 11)
	step(2)
	assert(near(camera.FieldOfView, 80), "reentering mid-restore must reuse the captured FOV")

	local replacementPose = roblox.CFrame.new(4, 5, 6)
	local replacement = { FieldOfView = 116, CFrame = replacementPose }
	workspace.CurrentCamera = replacement
	step(1)
	assert(camera.FieldOfView == 64 and camera.CFrame == pose, "replacing a camera must restore the old one")
	assert(replacement.FieldOfView == 120, "replacement camera must capture its own FOV and cap at 120")
	line:SetAttribute("SafeZoneZ", nil)
	root.Position = vector(0, 0, -4)
	step(1)
	assert(not edge.Visible, "line Position.Z must be the fallback boundary")
	line.Parent = nil
	root.Position = vector(0, 0, 0)
	step(1)
	assert(not edge.Visible, "missing line must default to boundary zero")
	root.Position = vector(0, 0, 1)
	step(1)
	assert(edge.Visible, "positive Z must activate at the default boundary")

	local reveal = query(messages, "Name", "EffectReveal")
	hud.update(normalize({ tutorialDone = true }))
	hud.showEffectReveal("classic_milk_tea", "Stormy")
	assert(banner.Visible and badge.Visible and not reveal.Visible, "effect reveal must wait for RUN!! and chase text")
	root.Position = vector(0, 0, 0)
	step(1)
	checkEffectLayout(hud, hudGui, services, hudArea, drop, device)
	root.Position = vector(0, 0, 1)
	step(1)
	assert(banner.Visible and badge.Visible and not reveal.Visible, "an active reveal must yield to chase text")
	root.Position = vector(0, 0, 0)
	step(1)
	services.advance(3.25)
	assert(reveal.Visible, "reveal interrupted by chase must get a full hold")
	services.advance(0.5)
	assert(not reveal.Visible, "interrupted reveal must finish after the chase")
	root.Position = vector(0, 0, 1)
	step(1)

	local function checkDash()
		local function expectBadge(expected: string?, reason: string)
			step(0)
			assert(badge.Visible == (expected ~= nil) and badge.Text == (expected or ""), reason)
		end
		local function modelAt(parent: any, distance: number, state: string?)
			local model = child("Model", "Bobarista", nil)
			model.GetPivot = function()
				return roblox.CFrame.new(root.Position + vector(distance, 0, 0))
			end
			model:SetAttribute("DashState", state)
			model:SetAttribute("DashTargetUserId", player.UserId)
			model.Parent = parent
			parent.ChildAdded:Fire(model)
			return model
		end

		baristas.Parent = nil
		runtime.ChildRemoved:Fire(baristas)
		local lateFolder = child("Folder", "ActiveBaristas", nil)
		local model = modelAt(lateFolder, 80, "windup")
		expectBadge(nil, "detached ActiveBaristas must not trigger a warning")
		lateFolder.Parent = runtime
		runtime.ChildAdded:Fire(lateFolder)
		expectBadge("DASH! MOVE SIDEWAYS", "late ActiveBaristas must show preloaded windup beyond 45 studs")
		local addedConnections = runtime.ChildAdded:connectCount()
		local removedConnections = runtime.ChildRemoved:connectCount()
		for _, name in { "Unrelated", "Runtime" } do
			local unrelated = child("Folder", name, workspace)
			workspace.ChildAdded:Fire(unrelated)
			unrelated.Parent = nil
			workspace.ChildRemoved:Fire(unrelated)
			assert(
				runtime.ChildAdded:count() == 1
					and runtime.ChildRemoved:count() == 1
					and runtime.ChildAdded:connectCount() == addedConnections
					and runtime.ChildRemoved:connectCount() == removedConnections,
				"unrelated Workspace children must not rebind Runtime listeners"
			)
		end
		runtime.Parent = nil
		workspace.ChildRemoved:Fire(runtime)
		expectBadge(nil, "removing Runtime must clear the dash")
		assert(
			runtime.ChildAdded:count() == 0 and runtime.ChildRemoved:count() == 0,
			"Runtime removal must disconnect listeners"
		)
		runtime.Parent = workspace
		workspace.ChildAdded:Fire(runtime)
		expectBadge("DASH! MOVE SIDEWAYS", "late Runtime must discover preloaded ActiveBaristas models")

		checkChaseText(badge, 2.75, 3)
		local bounds = rect(badge, rect(banner, viewport))
		assert(near(clearance, bounds.y + bounds.height - insetY + 6), "chase clearance must include the forced badge")
		assert(
			near(bounds.x + bounds.width / 2, width / 2)
				and badge.TextXAlignment == roblox.Enum.TextXAlignment.Center
				and contains(device, bounds),
			"forced dash badge must be centered inside the safe area"
		)
		-- The mock has no font metrics. Budget 0.65 em per capital on average,
		-- plus room for the outline at the maximum allowed text size.
		assert(
			#badge.Text * badgeTextSize * 0.65 + 6 <= bounds.width and badgeTextSize + 6 <= bounds.height,
			"dash text must fit the chase badge at its maximum text size"
		)
		for _, neighbor in neighbors do
			assert(separate(bounds, neighbor), "forced dash badge must clear the menu and stats")
		end
		assert(
			separate(bounds, dropBounds) and separate(bounds, rect(plus, rowBounds)),
			"dash badge must clear controls"
		)
		if touch then
			checkNativeZones(bounds, device, "dash badge")
		end
		hud.update(empty)
		hud.showToast("Welcome")
		checkMessages(hudLayer)
		hud.update(normalize({ isRushHour = true, carrying = true }))
		if landscape then
			assert(not rush.Visible, "Compact landscape Rush must wait for the chase lane to clear")
		else
			services.advance(0.17)
			checkRushBounds(true)
		end
		hud.update(empty)

		part.Position = root.Position + vector(20, 0, 0)
		part.Parent = lateFolder
		lateFolder.ChildAdded:Fire(part)
		local chase = "BOBARISTA CHASING! 20m"
		model:SetAttribute("DashTargetUserId", 99)
		expectBadge(chase, "another player must not see the dash warning")
		model:SetAttribute("DashTargetUserId", tostring(player.UserId))
		expectBadge(chase, "a string UserId must not trigger the dash warning")
		model:SetAttribute("DashTargetUserId", nil)
		expectBadge(chase, "a missing target must not trigger the dash warning")
		model:SetAttribute("DashState", nil)
		model:SetAttribute("DashState", "windup")
		expectBadge(chase, "a replicated state must wait for a target")
		model:SetAttribute("DashTargetUserId", player.UserId)
		expectBadge("DASH! MOVE SIDEWAYS", "state-first replication must show windup")
		model:SetAttribute("DashState", nil)
		expectBadge(chase, "nil DashState must restore the chase badge")
		model:SetAttribute("DashTargetUserId", nil)
		model:SetAttribute("DashTargetUserId", player.UserId)
		expectBadge(chase, "a replicated target must wait for a state")
		model:SetAttribute("DashState", "windup")
		expectBadge("DASH! MOVE SIDEWAYS", "target-first replication must show windup")
		part.Position = root.Position + vector(60, 0, 0)
		model:SetAttribute("DashState", "burst")
		expectBadge("DASH!", "burst must force the badge beyond 45 studs")
		model:SetAttribute("DashState", "stumble")
		expectBadge("DODGED!", "stumble must force the badge beyond 45 studs")
		model:SetAttribute("DashState", "recovery")
		expectBadge(nil, "recovery beyond 45 studs must hide the badge")
		part.Position = root.Position + vector(20, 0, 0)
		expectBadge(chase, "recovery must restore the chase badge")
		model:SetAttribute("DashState", "unknown")
		expectBadge(chase, "unknown DashState must restore the chase badge")

		model:SetAttribute("DashState", "stumble")
		local burst = modelAt(lateFolder, 90, "burst")
		expectBadge("DASH!", "burst must take priority over stumble")
		local windup = modelAt(lateFolder, 100, "windup")
		expectBadge("DASH! MOVE SIDEWAYS", "windup must take priority over burst")
		windup:Destroy()
		lateFolder.ChildRemoved:Fire(windup)
		expectBadge("DASH!", "removing a model must clear its dash warning")
		burst.Parent = nil
		lateFolder.ChildRemoved:Fire(burst)
		expectBadge("DODGED!", "removing burst must reveal the remaining stumble")
		for _, removed in { windup, burst } do
			assert(
				removed:GetAttributeChangedSignal("DashState"):count() == 0
					and removed:GetAttributeChangedSignal("DashTargetUserId"):count() == 0,
				"removed models must disconnect both attribute listeners"
			)
		end

		model:SetAttribute("DashState", "windup")
		expectBadge("DASH! MOVE SIDEWAYS", "windup must be visible before a drop")
		carry(false)
		expectBadge(nil, "dropping must clear the dash warning")
		carry(true)
		expectBadge("DASH! MOVE SIDEWAYS", "an active carry must show the current dash")
		root.Position = vector(0, 0, 0)
		expectBadge(nil, "entering the safe zone must clear the dash warning")
		root.Position = vector(0, 0, 1)
		expectBadge("DASH! MOVE SIDEWAYS", "leaving the safe zone must use the current dash")
		humanoid.Health = 0
		expectBadge(nil, "death must clear the dash warning")
		humanoid.Health = 100
		player.CharacterRemoving:Fire(character)
		expectBadge(chase, "CharacterRemoving must clear the dash warning")
		assert(banner.Visible and drop.Visible and edge.Visible, "CharacterRemoving must preserve the normal chase HUD")
		player.Character = nil
		expectBadge(nil, "the dash warning must stay hidden without a character")
		assert(drop.Visible, "the carry snapshot must keep Drop visible without a character")
		carry(true)
		local respawn = newInstance("Model")
		local respawnRoot = child("Part", "HumanoidRootPart", respawn)
		respawnRoot.Position = root.Position
		player.Character = respawn
		player.CharacterAdded:Fire(respawn)
		expectBadge(chase, "CharacterAdded must clear the dash warning")
		assert(banner.Visible and drop.Visible and edge.Visible, "CharacterAdded must preserve the normal chase HUD")
		carry(true)
		expectBadge("DASH! MOVE SIDEWAYS", "the next snapshot must lift dash suppression even when carry is unchanged")
		model:SetAttribute("DashTargetUserId", 99)
		expectBadge(chase, "changing targets must restore the normal chase badge")
		model:SetAttribute("DashTargetUserId", player.UserId)
		expectBadge("DASH! MOVE SIDEWAYS", "the current target must regain the warning")
		return lateFolder, model
	end
	local dashFolder, dashModel = checkDash()
	urgency.destroy()
	assert(clearance == 0, "destroy must clear the chase clearance")
	assert(
		render == nil and gui.Parent == nil and controls.Parent == nil,
		"destroy must unbind animation and remove the GUI"
	)
	assert(
		drop.Activated:count() == 0 and player:GetAttributeChangedSignal("CameraShakeEnabled"):count() == 0,
		"destroy must disconnect Drop and shake preference listeners"
	)
	assert(
		workspace.ChildAdded:count() == 0
			and workspace.ChildRemoved:count() == 0
			and runtime.ChildAdded:count() == 0
			and runtime.ChildRemoved:count() == 0
			and dashFolder.ChildAdded:count() == 0
			and dashFolder.ChildRemoved:count() == 0
			and dashModel:GetAttributeChangedSignal("DashState"):count() == 0
			and dashModel:GetAttributeChangedSignal("DashTargetUserId"):count() == 0
			and player.CharacterRemoving:count() == 0
			and player.CharacterAdded:count() == 0,
		"destroy must disconnect all dash and character listeners"
	)
	assert(replacement.FieldOfView == 116 and replacement.CFrame == replacementPose, "destroy must restore the camera")

	environment.Instance.new = new
	player:SetAttribute("CameraShakeEnabled", false)
	local restarted = urgencyModule.start(hud.setChaseClearance)
	restarted.update(normalize({ carrying = true }))
	step(1)
	assert(replacement.CFrame == replacementPose, "initial OFF attribute must prevent shake before it changes")
	restarted.destroy()
end

local function namedInstance(newInstance: (string) -> any, parent: any, class: string, name: string): any
	local object = newInstance(class)
	object.Name = name
	object.Parent = parent
	return object
end

local function checkCoinWalls(clientSources: Sources)
	local newInstance = mockInstances(roblox.Vector2.new(375, 667))
	local workspace = newInstance("Workspace")
	local player = newInstance("Player")
	local replicated = newInstance("ReplicatedStorage")
	local heartbeat = signal()
	local now, created = 0, 0
	local services: { [string]: any } = {
		Workspace = workspace,
		Players = { LocalPlayer = player },
		ReplicatedStorage = replicated,
		RunService = { Heartbeat = heartbeat },
	}
	local controller = luau.load(clientSources["CoinWallController.luau"], {
		environment = {
			game = {
				GetService = function(_, name)
					return assert(services[name], "unexpected coin wall service " .. name)
				end,
			},
			script = { Parent = { UITheme = "UITheme" } },
			require = function(name)
				assert(name == "UITheme", "coin walls must use UITheme")
				return theme
			end,
			Instance = {
				new = function(class)
					assert(class ~= "ScreenGui", "coin walls must use a world prompt")
					created += 1
					return newInstance(class)
				end,
			},
			os = {
				clock = function()
					return now
				end,
			},
			Vector3 = roblox.Vector3,
		},
	})()
	local handle = controller.start()
	local function reparent(child: any, parent: any)
		local descendants = child:GetDescendants()
		table.insert(descendants, 1, child)
		local previous = child.Parent
		local ancestor = previous
		while ancestor do
			for _, descendant in descendants do
				ancestor.DescendantRemoving:Fire(descendant)
			end
			ancestor = ancestor.Parent
		end
		child.Parent = parent
		if previous then
			previous.ChildRemoved:Fire(child)
		end
		if parent then
			parent.ChildAdded:Fire(child)
		end
		ancestor = parent
		while ancestor do
			for _, descendant in descendants do
				ancestor.DescendantAdded:Fire(descendant)
			end
			ancestor = ancestor.Parent
		end
	end
	local function add(parent: any, class: string, name: string): any
		local child = namedInstance(newInstance, nil, class, name)
		reparent(child, parent)
		return child
	end
	local function part(parent: any, name: string, transparency: number?, width: number?): any
		local child = namedInstance(newInstance, nil, "Part", name)
		child.Transparency = 1
		child.CanCollide = false
		child.CanTouch = false
		child.CanQuery = false
		child.Size = roblox.Vector3.new(width or 4, 26.7, 5.5)
		child.CFrame = roblox.CFrame.new(8, 13.35, 100) * roblox.CFrame.Angles(0, math.rad(35), 0)
		child:SetAttribute("ShownTransparency", transparency)
		reparent(child, parent)
		return child
	end
	local function surface(board: any): any
		local gui = newInstance("SurfaceGui")
		gui.Enabled = false
		local label = namedInstance(newInstance, gui, "TextLabel", "PriceLabel")
		label.Text = "$18.5K"
		reparent(gui, board)
		return gui
	end
	local function findPrompt(barrier: any): (any, any)
		local attachment = barrier:FindFirstChildWhichIsA("Attachment")
		return if attachment then attachment:FindFirstChildWhichIsA("ProximityPrompt") else nil, attachment
	end

	local map = add(workspace, "Folder", "Map")
	local runway = add(map, "Folder", "Runway")
	local secondZone = add(runway, "Folder", "Second")
	local fourthZone = add(runway, "Folder", "Fourth")
	local thirdZone = add(runway, "Model", "Third")
	local second = add(secondZone, "Model", "CoinWall")
	local third = add(thirdZone, "Model", "CoinWall")
	local secondBarrier = part(second, "Barrier", 1, 88)
	local thirdBarrier = part(third, "Barrier", 1, 96)
	local visual = add(second, "Model", "Visual")
	local panel = part(visual, "Panel", 0.35)
	local board = part(second, "PriceBoard", 0.2)
	local gui = surface(board)
	second:SetAttribute("ZoneIndex", 2)
	third:SetAttribute("ZoneIndex", 3)
	second:SetAttribute("UnlockCost", 18500)
	local function expectHidden(reason: string)
		assert(panel.Transparency == 1 and board.Transparency == 1 and not gui.Enabled, reason)
		assert(not secondBarrier.CanCollide and not thirdBarrier.CanCollide, reason)
		assert(not findPrompt(secondBarrier) and not findPrompt(thirdBarrier) and heartbeat:count() == 0, reason)
	end
	expectHidden("missing UnlockedZone must hide every wall and prompt")
	for _, invalid in { "1", 0, 6, 1.5 } do
		player:SetAttribute("UnlockedZone", invalid)
		expectHidden("invalid UnlockedZone must hide every wall and prompt")
	end
	second:SetAttribute("ZoneIndex", nil)
	second:SetAttribute("UnlockCost", nil)
	player:SetAttribute("UnlockedZone", 1)
	assert(
		panel.Transparency == 1 and not secondBarrier.CanCollide and not gui.Enabled,
		"missing ZoneIndex must hide the wall"
	)
	assert(thirdBarrier.CanCollide, "later locked walls must collide")
	for _, invalid in { "2", 1, 6, 2.5 } do
		second:SetAttribute("ZoneIndex", invalid)
		assert(
			panel.Transparency == 1 and not secondBarrier.CanCollide and not gui.Enabled,
			"invalid ZoneIndex must hide the wall"
		)
	end
	second:SetAttribute("ZoneIndex", 2)
	third:SetAttribute("UnlockCost", 80000)
	assert(secondBarrier.CanCollide and thirdBarrier.CanCollide, "locked barriers must collide")
	assert(secondBarrier.Transparency == 1 and not panel.CanCollide, "only the invisible barrier may collide")
	assert(
		panel.Transparency == 0.35 and board.Transparency == 0.2 and gui.Enabled,
		"locked wall art and signs must show"
	)
	assert(not findPrompt(secondBarrier) and not findPrompt(thirdBarrier), "the prompt must wait for the price")
	for _, invalid in { "18500", -1 } do
		second:SetAttribute("UnlockCost", invalid)
		assert(not findPrompt(secondBarrier) and not findPrompt(thirdBarrier), "a gate must wait for a valid price")
	end
	local latePanel = part(visual, "LatePanel", nil)
	assert(latePanel.Transparency == 1, "missing ShownTransparency must keep the part hidden")
	latePanel:SetAttribute("ShownTransparency", 0.55)
	assert(latePanel.Transparency == 0.55, "late ShownTransparency must show the part")
	local lateBoard = part(third, "PriceBoard", 0)
	local lateGui = surface(lateBoard)
	assert(lateBoard.Transparency == 0 and lateGui.Enabled, "late price boards must show on locked walls")

	second:SetAttribute("UnlockCost", 18500)
	local prompt, attachment = findPrompt(secondBarrier)
	assert(prompt and not findPrompt(thirdBarrier), "only the next wall may have a prompt")
	assert(
		prompt.ActionText == "Unlock" and prompt.ObjectText == theme.money(18500),
		"unlock prompt must use Theme.money for the price"
	)
	assert(
		prompt.RequiresLineOfSight == false and math.abs(prompt.HoldDuration - 0.5) < 0.05,
		"unlock prompt must allow a half-second hold without line of sight"
	)
	assert(heartbeat:count() == 1, "the prompt must start one tracking connection")
	assert(math.abs(attachment.Position.Z + secondBarrier.Size.Z / 2) < 0.001, "attachment must be on the front face")
	local height = attachment.Position.Y + secondBarrier.Size.Y / 2
	assert(height >= 2 and height <= 6, "attachment must be near chest height")
	player.Character = newInstance("Model")
	local root = namedInstance(newInstance, player.Character, "Part", "HumanoidRootPart")
	local beforeTracking = created
	for _, sample in { { 22, 22 }, { 70, 44 }, { -60, -44 } } do
		root.Position = secondBarrier.CFrame:PointToWorldSpace(roblox.Vector3.new(sample[1], -10, -8))
		heartbeat:Fire()
		assert(
			math.abs(attachment.Position.X - sample[2]) < 0.001,
			"attachment must follow local X and clamp to both edges"
		)
	end
	assert(created == beforeTracking, "prompt tracking must not create instances each frame")
	second:SetAttribute("UnlockCost", 0)
	assert(
		findPrompt(secondBarrier) == prompt and prompt.ObjectText == "$0",
		"price changes must update the existing prompt"
	)
	second:SetAttribute("UnlockCost", nil)
	assert(
		not findPrompt(secondBarrier) and not findPrompt(thirdBarrier) and heartbeat:count() == 0,
		"losing the price must remove the prompt"
	)
	second:SetAttribute("UnlockCost", 18500)
	prompt, attachment = findPrompt(secondBarrier)

	prompt.Triggered:Fire(player)
	local remotes = add(replicated, "Folder", "Remotes")
	prompt.Triggered:Fire(player)
	local wrongRemote = add(remotes, "Folder", "UnlockZone")
	prompt.Triggered:Fire(player)
	reparent(wrongRemote, nil)
	local unlockRemote = add(remotes, "RemoteEvent", "UnlockZone")
	local requests = 0
	local expectedZone = 2
	unlockRemote.FireServer = function(_, payload)
		requests += 1
		assert(payload.zoneIndex == expectedZone, "the request must send the next wall's ZoneIndex")
	end
	prompt.Triggered:Fire(player)
	prompt.Triggered:Fire(player)
	assert(requests == 1, "a remote that arrives late must receive one debounced request")
	assert(
		secondBarrier.CanCollide and panel.Transparency == 0.35 and gui.Enabled and findPrompt(secondBarrier) == prompt,
		"requests must wait for the server to unlock the wall"
	)
	now += 1
	prompt.Triggered:Fire(player)
	assert(requests == 2, "a player must be able to retry a purchase")

	local fourth = add(fourthZone, "Model", "CoinWall")
	local fourthBarrier = part(fourth, "Barrier", 1, 96)
	fourth:SetAttribute("ZoneIndex", 4)
	fourth:SetAttribute("UnlockCost", 200000)
	reparent(second, nil)
	local fallbackPrompt, fallbackAttachment = findPrompt(thirdBarrier)
	assert(
		fallbackPrompt and not findPrompt(fourthBarrier) and heartbeat:count() == 1,
		"the lowest existing locked gate must get the prompt when the next wall is missing"
	)
	assert(prompt.Triggered:count() == 0 and attachment.Parent == nil, "a removed wall must release its prompt")
	expectedZone = 3
	fallbackPrompt.Triggered:Fire(player)
	assert(requests == 3, "triggering the fallback prompt must request an unlock")
	assert(
		thirdBarrier.CanCollide and findPrompt(thirdBarrier) == fallbackPrompt,
		"a fallback request must wait for the server to unlock the wall"
	)
	reparent(second, secondZone)
	prompt, attachment = findPrompt(secondBarrier)
	assert(
		prompt and not findPrompt(thirdBarrier) and heartbeat:count() == 1,
		"a lower wall arriving later must take the only prompt"
	)
	assert(
		fallbackPrompt.Triggered:count() == 0 and fallbackAttachment.Parent == nil,
		"moving the prompt must clean up the fallback prompt"
	)
	reparent(secondBarrier, nil)
	assert(findPrompt(thirdBarrier) and heartbeat:count() == 1, "a wall without a Barrier must be skipped")
	reparent(secondBarrier, second)
	prompt, attachment = findPrompt(secondBarrier)
	assert(prompt and not findPrompt(thirdBarrier), "a lower Barrier arriving later must take the prompt")
	reparent(fourth, nil)

	player:SetAttribute("UnlockedZone", 2)
	assert(
		panel.Transparency == 1 and board.Transparency == 1 and not gui.Enabled and not secondBarrier.CanCollide,
		"unlocked walls must be hidden and passable"
	)
	assert(prompt.Triggered:count() == 0 and attachment.Parent == nil, "unlocking must destroy the old prompt")
	local thirdPrompt = findPrompt(thirdBarrier)
	assert(thirdPrompt and heartbeat:count() == 1, "the next wall must get the only active prompt")
	reparent(thirdBarrier, nil)
	assert(
		not thirdBarrier.CanCollide and thirdPrompt.Triggered:count() == 0 and heartbeat:count() == 0,
		"removed barriers must release prompt tracking and collision"
	)
	assert(
		thirdBarrier:GetAttributeChangedSignal("ShownTransparency"):count() == 0,
		"removed parts must release attribute listeners"
	)
	thirdBarrier = part(third, "Barrier", 1, 96)
	assert(thirdBarrier.CanCollide and findPrompt(thirdBarrier), "a replacement barrier must get the prompt")
	reparent(third, nil)
	assert(
		third.DescendantAdded:count() == 0
			and third.DescendantRemoving:count() == 0
			and third.ChildAdded:count() == 0
			and third.ChildRemoved:count() == 0
			and third:GetAttributeChangedSignal("ZoneIndex"):count() == 0
			and third:GetAttributeChangedSignal("UnlockCost"):count() == 0,
		"removed walls must release their listeners"
	)
	assert(
		not lateGui.Enabled and not thirdBarrier.CanCollide and heartbeat:count() == 0,
		"removed walls must release collision, visuals and tracking"
	)
	reparent(third, thirdZone)
	assert(
		thirdBarrier.CanCollide and findPrompt(thirdBarrier),
		"reinserted walls must be picked up with their existing children"
	)
	player:SetAttribute("UnlockedZone", nil)
	expectHidden("clearing UnlockedZone must hide every wall and prompt")
	player:SetAttribute("UnlockedZone", 1)
	reparent(map, nil)
	assert(
		runway.ChildAdded:count() == 0 and player:GetAttributeChangedSignal("UnlockedZone"):count() == 0,
		"map removal must release hierarchy and player listeners"
	)
	expectHidden("removing the map must clear wall state")
	reparent(map, workspace)
	assert(findPrompt(secondBarrier), "a streamed-in map must bind its existing walls")
	handle.destroy()
	expectHidden("destroy must clear wall state")
	assert(
		workspace.ChildAdded:count() == 0
			and workspace.ChildRemoved:count() == 0
			and runway.ChildAdded:count() == 0
			and player:GetAttributeChangedSignal("UnlockedZone"):count() == 0,
		"destroy must release all hierarchy and player listeners"
	)
	local restarted = controller.start()
	assert(findPrompt(secondBarrier) and thirdBarrier.CanCollide, "startup must find existing walls")
	restarted.destroy()
end

local function soundClones(playback: any)
	local clones = {}
	for _, child in playback:GetChildren() do
		if child:IsA("Sound") then
			table.insert(clones, child)
		end
	end
	return clones
end

local function checkSoundController(clientSources: Sources)
	local source = clientSources["SoundController.luau"]
	assert(not source:find("Heartbeat", 1, true), "sound routing must not use Heartbeat")
	for _, loop in { "%f[%w_]while%f[^%w_]", "%f[%w_]repeat%f[^%w_]", "task%.wait%s*%(" } do
		assert(not source:find(loop), "sound routing must not poll")
	end
	local hud, _, services, newInstance, environment = startHUD(clientSources, 375, 667)
	hud.destroy()
	local replicated = services.ReplicatedStorage
	local playback = services.SoundService
	local workspace = services.Workspace
	local controllerModule = luau.load(source, { environment = environment })()
	local grouped = newInstance("SoundGroup")
	local addedSounds = {}
	for _, container in { workspace, playback } do
		local folder = namedInstance(newInstance, container, "Folder", "Studio")
		local existing = namedInstance(newInstance, folder, "Sound", "Existing")
		local preset = namedInstance(newInstance, folder, "Sound", "Preset")
		preset.SoundGroup = grouped
		table.insert(addedSounds, { container, folder, existing, preset })
	end
	local controller = controllerModule.start()
	local group = query(playback, "Name", "GameSounds")
	assert(group:IsA("SoundGroup") and group.Volume == 1, "Sound must default to enabled")
	for _, entry in addedSounds do
		local container, folder, existing, preset = table.unpack(entry)
		assert(container.DescendantAdded:count() == 1, "each sound container must have one listener")
		assert(existing.SoundGroup == group, "existing place sounds must join GameSounds")
		assert(preset.SoundGroup == grouped, "sounds already in a group must keep that group")
		local late = namedInstance(newInstance, folder, "Sound", "Late")
		container.DescendantAdded:Fire(late)
		assert(late.SoundGroup == group, "later place sounds must join GameSounds")
		container.DescendantAdded:Fire(preset)
		assert(preset.SoundGroup == grouped, "later grouped sounds must keep their group")
	end
	local function expectCount(count: number, reason: string)
		assert(#soundClones(playback) == count, reason)
	end
	controller.play("Grab")
	expectCount(0, "missing Assets must be silent")
	local assets = namedInstance(newInstance, replicated, "Folder", "Assets")
	controller.play("Grab")
	expectCount(0, "missing Sounds folder must be silent")
	local sounds = namedInstance(newInstance, assets, "Folder", "Sounds")
	controller.play("Grab")
	expectCount(0, "missing Sound must be silent")
	local wrongClass = namedInstance(newInstance, sounds, "Folder", "Grab")
	controller.play("Grab")
	expectCount(0, "non-Sound template must be silent")
	wrongClass:Destroy()

	local template = namedInstance(newInstance, sounds, "Sound", "Grab")
	template.PlayOnRemove = true
	replicated.DescendantAdded:Fire(template)
	assert(template.SoundGroup == nil, "sound templates must stay outside GameSounds")
	controller.play("Grab")
	local grab = query(playback, "Name", "Grab")
	assert(
		grab ~= template and grab.Playing and not template.Playing and not grab.PlayOnRemove,
		"late Studio sounds must play from a local clone"
	)
	assert(grab.SoundGroup == group, "late sound clones must inherit GameSounds")
	controller.play("Grab")
	expectCount(1, "duplicate cue must be debounced")
	for _, cue in { "Place", "Bonk", "Collect", "Sell", "Click", "Upgrade" } do
		namedInstance(newInstance, sounds, "Sound", cue)
		controller.play(cue)
	end
	expectCount(6, "different cues must play independently up to the concurrency cap")
	assert(not playback:FindFirstChild("Upgrade"), "at the cap the new cue must be skipped")
	grab.Ended:Fire()
	assert(grab.Parent == nil and grab.Ended:count() == 0, "Ended must clean up the clone and its connection")
	expectCount(5, "Ended must release a playback slot")
	services.advance(0.13)
	controller.play("Grab")
	expectCount(6, "a cue must play again after its cooldown")
	local fallback = query(playback, "Name", "Grab")
	services.advance(16)
	expectCount(0, "fallback must clean up sounds that never end")
	assert(fallback.Ended:count() == 0, "fallback must disconnect Ended")
	controller.play("Upgrade")
	local upgrade = query(playback, "Name", "Upgrade")
	controller.setEnabled(false)
	assert(group.Volume == 0 and upgrade.Playing, "muting must only change the group volume")
	controller.play("Grab")
	assert(query(playback, "Name", "Grab").SoundGroup == group, "sounds created while muted must use GameSounds")
	controller.setEnabled(true)
	assert(group.Volume == 1 and upgrade.Playing, "unmuting must only restore the group volume")
	controller.destroy()
	controller.setEnabled(true)
	controller.play("Place")
	expectCount(0, "destroyed controller must stay silent and release all clones")
	assert(next(services.timers) == nil, "sound cleanup must release fallback timers")
	assert(group.Parent == nil, "teardown must remove the client-owned group")
	assert(
		workspace.DescendantAdded:count() == 0 and playback.DescendantAdded:count() == 0,
		"teardown must disconnect sound routing"
	)
	local studioGroup = namedInstance(newInstance, playback, "SoundGroup", "GameSounds")
	local reused = controllerModule.start()
	reused.play("Place")
	assert(query(playback, "Name", "Place").SoundGroup == studioGroup, "reuse the existing GameSounds group")
	reused.destroy()
	assert(studioGroup.Parent == playback, "teardown must preserve the existing group")
end

local function checkPressSquish(clientSources: Sources)
	for _, width in { 375, 1280 } do
		local hud, gui, services = startHUD(clientSources, width, 720, nil, true)
		local stats = query(query(query(gui, "Name", "HUD"), "Name", "Footer"), "Name", "Stats")
		local settings = query(query(gui, "Name", "MenuArea"), "Text", "Settings")
		local plus = query(query(stats, "Name", "SpeedRow"), "Text", "+")
		local touch = width == 375
		local input = {
			UserInputType = if touch then roblox.Enum.UserInputType.Touch else roblox.Enum.UserInputType.MouseButton1,
		}
		for index, button in { settings, plus } do
			local scale = query(button, "ClassName", "UIScale")
			local size = button.Size
			button.MouseEnter:Fire()
			services.advance(0.13)
			assert(scale.Scale == (if touch then 1 else 1.035), "hover must only scale on desktop")
			button.InputBegan:Fire(input)
			services.advance(0.13)
			assert(scale.Scale == 0.94 and button.Size == size, "touch and mouse presses must squish without resizing")
			button.InputEnded:Fire(input)
			button.MouseLeave:Fire()
			services.advance(0.13)
			assert(scale.Scale == 1, "button must return to resting scale after release")
			button.Activated:Fire()
			assert(services.buttonClicks == index, "HUD buttons must play the click sound")
		end
		hud.destroy()
	end
end

local function bindWelcomeGeometry(gui: any, area: any, device: any, screen: any)
	local playerGui = gui.Parent
	local controls = query(playerGui, "Name", "HeistControls")
	local urgency = query(playerGui, "Name", "HeistUrgency")
	local areas = { [gui] = area, [controls] = device, [urgency] = screen }
	local function bounds(node: any): any
		return areas[node] or rect(node, bounds(node.Parent))
	end
	for container in areas do
		for _, node in container:GetDescendants() do
			if node:IsA("GuiObject") and node.Name ~= "WelcomeBackPopup" then
				node.AbsoluteSize = nil
				setmetatable(node, {
					__index = function(_, key)
						if key == "AbsoluteSize" or key == "AbsolutePosition" then
							local box = bounds(node)
							return if key == "AbsoluteSize"
								then roblox.Vector2.new(box.width, box.height)
								else roblox.Vector2.new(box.x, box.y)
						end
						return nil
					end,
				})
			end
		end
	end
	return bounds
end

local function checkWelcomeNormalization(clientSources: Sources)
	local normalizeSnapshot = loadNormalizer(clientSources["init.client.luau"])
	assert(normalizeSnapshot({}).offlineEarnings == nil, "missing offline earnings must stay absent")
	for _, secondsAway in { 0, 45.75, 28800 } do
		local offline =
			normalizeSnapshot({ offlineEarnings = { secondsAway = secondsAway, amount = 12345.5 } }).offlineEarnings
		assert(
			offline and offline.secondsAway == secondsAway and offline.amount == 12345.5,
			"preserve exact offline earnings"
		)
	end
	for _, invalid in
		{
			true,
			"offline",
			4,
			{},
			{ secondsAway = 1 },
			{ amount = 1 },
			{ secondsAway = "1", amount = 1 },
			{ secondsAway = 1, amount = "1" },
			{ secondsAway = 1, amount = 0 },
			{ secondsAway = 1, amount = -1 },
			{ secondsAway = -1, amount = 1 },
			{ secondsAway = 28801, amount = 1 },
			{ secondsAway = 0 / 0, amount = 1 },
			{ secondsAway = 1, amount = 0 / 0 },
			{ secondsAway = math.huge, amount = 1 },
			{ secondsAway = 1, amount = math.huge },
			{ secondsAway = -math.huge, amount = 1 },
			{ secondsAway = 1, amount = -math.huge },
		}
	do
		assert(
			normalizeSnapshot({ offlineEarnings = invalid }).offlineEarnings == nil,
			"invalid offline earnings must be dropped"
		)
	end
end

local function checkWelcomePopup(
	clientSources: Sources,
	width: number,
	height: number,
	inset: number,
	seconds: number,
	away: string
)
	local hud, gui, services, newInstance, environment, _, _, modules = startHUD(clientSources, width, height, inset)
	local area, device, touch = screenAreas(width, height, inset)
	local screen = { x = 0, y = 0, width = width, height = height }
	local playerGui = gui.Parent
	local player = newInstance("Player")
	player.WaitForChild = function()
		return playerGui
	end
	services.Players = { LocalPlayer = player }
	services.RunService.BindToRenderStep = function() end
	services.RunService.UnbindFromRenderStep = function() end
	services.ReplicatedStorage.Shared.Remotes = "Remotes"
	modules.Remotes = {
		getRemote = function()
			error("welcome popup must never request a remote")
		end,
	}
	local urgencyModule = luau.load(clientSources["HeistUrgency.luau"], { environment = environment })()
	local urgency = urgencyModule.start(hud.setChaseClearance)
	local heist = query(playerGui, "Name", "HeistUrgency")
	heist.AbsoluteSize = roblox.Vector2.new(width, height)
	local controls = query(playerGui, "Name", "HeistControls")
	controls.AbsoluteSize = roblox.Vector2.new(device.width, device.height)
	controls:GetPropertyChangedSignal("AbsoluteSize"):Fire()
	local drop = query(controls, "Name", "DropBoba")
	local bounds = bindWelcomeGeometry(gui, area, device, screen)
	local guiChildren = #gui:GetChildren()
	local popup = luau.load(clientSources["WelcomeBackPopup.luau"], { environment = environment })().start(playerGui)
	local panel = query(gui, "Name", "WelcomeBackPopup")
	assert(panel.Active == true, "welcome panel must sink input")
	assert(
		panel.Parent == gui and #gui:GetChildren() == guiChildren + 1,
		"welcome panel must be the only new HUD layer"
	)
	local layer = query(gui, "Name", "HUD")
	local tutorial = query(layer, "Name", "TutorialBanner")
	local stats = query(query(layer, "Name", "Footer"), "Name", "Stats")
	local speed = query(stats, "Name", "SpeedRow")
	local modals = query(gui, "Name", "Modals")
	local menu = query(gui, "Name", "MenuArea")
	local messages = query(gui, "Name", "Messages")
	local collect = query(panel, "Text", "Collect!")
	local time = query(panel, "Name", "TimeAway")
	local earnings = query(panel, "Name", "Earnings")
	local header = query(panel, "Name", "Header")
	local heading = query(header, "Text", "WELCOME BACK!")
	local function checkValues()
		assert(time.Text == "You were away " .. away, "welcome time must format elapsed seconds")
		assert(earnings.Text == "Your Bobas earned $12.3K", "welcome amount must use Theme.money")
	end
	local function checkFit()
		assert(
			panel.Visible and contains(area, bounds(panel)),
			string.format("welcome popup must fit the safe area (%dx%d, inset %d)", width, height, inset)
		)
		assert(tutorial.Visible and separate(bounds(panel), bounds(tutorial)), "welcome popup must clear the tutorial")
		for _, neighbor in { menu, stats, speed, drop } do
			assert(
				not neighbor.Visible or separate(bounds(panel), bounds(neighbor)),
				"welcome popup overlaps " .. neighbor.Name
			)
		end
		for _, message in messages:GetChildren() do
			assert(
				not message.Visible or separate(bounds(panel), bounds(message)),
				"welcome popup overlaps " .. message.Name
			)
		end
		if touch then
			checkNativeZones(bounds(panel), device, "welcome popup")
		end
		if width == 375 then
			assert(#menuGeometry(menu, area) > 0, "portrait menu must stay usable while welcome is visible")
		end
		checkTouchTarget(bounds(collect))
		for _, label in { heading, time, earnings, collect } do
			checkReadable(label)
			local box = bounds(label)
			local limit = query(label, "ClassName", "UITextSizeConstraint")
			assert(
				contains(bounds(panel), box) and box.height >= limit.MinTextSize * 1.1,
				"welcome text must fit vertically"
			)
			assert(#label.Text * limit.MinTextSize * 0.57 <= box.width, "welcome text must fit horizontally")
		end
	end

	hud.update(empty)
	popup.update(empty)
	assert(not panel.Visible, "missing offline earnings must not show a popup")
	local modal = namedInstance(newInstance, modals, "Frame", "LateModal")
	local visible = modal:GetPropertyChangedSignal("Visible")
	modals.ChildAdded:Fire(modal)
	local initial = normalize({ offlineEarnings = { secondsAway = seconds, amount = 12345 } })
	local changed = normalize({ offlineEarnings = { secondsAway = 5, amount = 1 } })
	hud.update(initial)
	popup.update(initial)
	popup.update(initial)
	popup.update(changed)
	popup.update(empty)
	assert(not panel.Visible, "welcome popup must queue behind an open modal")
	modal.Visible = false
	visible:Fire()
	panel:GetPropertyChangedSignal("Visible"):Fire()
	checkValues()
	checkFit()
	local initialPanel = bounds(panel)

	if width >= 800 and height >= 528 then
		assert(
			initialPanel.width >= 440
				and initialPanel.width <= 480
				and initialPanel.height >= 230
				and initialPanel.height <= 260,
			"welcome desktop must use the large panel"
		)
		assert(bounds(header).height >= 52 and bounds(collect).height >= 52, "welcome desktop must use large controls")

		local edgeGap = area.x + area.width - initialPanel.x - initialPanel.width
		assert(edgeGap >= 14, "welcome desktop must leave breathing room at the right edge")
	elseif width == 375 then
		-- The tutorial and stats bound the full-width lane on the reference portrait phone.
		local portraitSpace = bounds(stats).y - bounds(tutorial).y - bounds(tutorial).height - 10
		-- The large variant has a minimum height of 190. The medium variant tops out at 148.
		local expectedHeight = if portraitSpace >= 190
			then math.min(204, portraitSpace)
			else math.min(148, portraitSpace)
		assert(
			initialPanel.width >= 336 and initialPanel.width <= 345 and initialPanel.height >= expectedHeight - 1,
			"welcome portrait must use the available space for a wide stacked panel"
		)
		assert(
			bounds(collect).width >= initialPanel.width - 32,
			"welcome portrait must use a full-width Collect button"
		)
	end
	popup.update(empty)
	popup.update(initial)
	popup.update(changed)
	assert(panel.Visible, "later snapshots must keep the welcome popup visible")
	checkValues()

	modal.Visible = true
	visible:Fire()
	panel:GetPropertyChangedSignal("Visible"):Fire()
	assert(not panel.Visible, "welcome popup must yield to a newly opened modal")
	popup.update(changed)
	modal.Parent = nil
	modals.ChildRemoved:Fire(modal)
	panel:GetPropertyChangedSignal("Visible"):Fire()
	assert(visible:count() == 0 and panel.Visible, "removing a modal must restore the welcome popup")
	checkValues()

	hud.showToast("Welcome!")
	query(messages, "Name", "Toast"):GetPropertyChangedSignal("Visible"):Fire()
	if panel.Visible then
		checkFit()
	end
	services.advance(3.1)
	query(messages, "Name", "Toast"):GetPropertyChangedSignal("Visible"):Fire()
	checkFit()
	hud.update(normalize({ isRushHour = true }))
	local rush = query(messages, "Name", "RushHourBanner")
	assert(rush.Visible, "test must exercise the Rush announcement")
	rush:GetPropertyChangedSignal("Visible"):Fire()
	if panel.Visible then
		checkFit()
	end
	services.advance(10)
	assert(not rush.Visible, "test must let the Rush announcement expire")
	rush:GetPropertyChangedSignal("Visible"):Fire()
	checkFit()

	-- Carrying in the safe zone keeps the tutorial and Drop visible together.
	services.inSafeZone = true
	local carrying = normalize({ carrying = true })
	hud.update(carrying)
	urgency.update(carrying)
	drop:GetPropertyChangedSignal("Visible"):Fire()
	assert(
		drop.Visible and tutorial.Text == "Place on an empty pedestal in YOUR CAFE!",
		"test must exercise Drop and the carry tutorial"
	)
	checkFit()

	local previous = panel.Position
	area.height += 160
	device.height += 160
	layer:GetPropertyChangedSignal("AbsoluteSize"):Fire()
	assert(panel.Visible and panel.Position ~= previous, "welcome popup must reflow on resize")
	if width == 375 then
		panel:GetPropertyChangedSignal("Size"):Fire()
		tutorial:GetPropertyChangedSignal("AbsolutePosition"):Fire()
		assert(menu.Size.X.Scale == 0, "welcome must keep the grid when there is room for touch targets")
		checkFit()
	end
	area.height -= 160
	device.height -= 160
	layer:GetPropertyChangedSignal("AbsoluteSize"):Fire()
	tutorial:GetPropertyChangedSignal("AbsolutePosition"):Fire()
	checkFit()

	local buttons = 0
	for _, child in panel:GetDescendants() do
		if child:IsA("TextButton") then
			buttons += 1
		end
	end
	assert(buttons == 1, "Collect must be the only close control")
	collect.Activated:Fire()
	panel:GetPropertyChangedSignal("Visible"):Fire()
	assert(not panel.Visible, "Collect must close the welcome popup")
	if width == 375 then
		assert(menu.Size.X.Scale == 0, "Collect must restore the portrait grid")
		assert(query(menu, "Text", "Shop").Size == roblox.UDim2.fromOffset(108, 52), "Collect must restore full size")
	end
	area.height += 160
	device.height += 160
	layer:GetPropertyChangedSignal("AbsoluteSize"):Fire()
	assert(not panel.Visible, "Collect must close the welcome popup after resize")
	popup.update(initial)
	popup.update(changed)
	assert(not panel.Visible, "welcome popup must only show once per session")
	popup.destroy()
	assert(
		panel.Parent == nil
			and collect.Activated:count() == 0
			and modals.ChildAdded:count() == 0
			and tutorial:GetPropertyChangedSignal("AbsolutePosition"):count() == 0,
		"welcome popup must disconnect on destroy"
	)
	urgency.destroy()
	hud.destroy()
end

local function checkCodeRedemption(hud: any, root: any, remote: any)
	local body = query(root, "Name", "Body")
	local content = query(body, "Name", "Content")
	local close = query(query(body, "Name", "Header"), "Text", "X")
	local input = query(content, "Name", "CodeInput")
	local redeem = query(content, "Text", "Redeem")
	local result = query(content, "Name", "CodeResult")
	local sent = {}
	remote.FireServer = function(_, ...)
		local payload = ...
		assert(
			select("#", ...) == 1 and type(payload) == "table" and type(payload.code) == "string",
			"RedeemCode must send one table with a code string"
		)
		for key in payload do
			assert(key == "code", "RedeemCode must send only code")
		end
		table.insert(sent, payload.code)
	end
	local function enter(text: string)
		input.Text = text
		input:GetPropertyChangedSignal("Text"):Fire()
	end

	assert(hud.openModal("Codes"), "Codes must open")
	enter("  ")
	redeem.Activated:Fire()
	assert(#sent == 0 and redeem.Interactable, "empty code must stay local")
	local maxCode = string.rep("a", 32)
	enter(maxCode .. "b")
	assert(input.Text == maxCode, "code input must cap at 32 bytes")
	enter(string.rep("a", 31) .. "\u{e9}")
	assert(input.Text == string.rep("a", 31), "code input must preserve UTF-8 at the byte limit")
	enter(maxCode)
	redeem.Activated:Fire()
	assert(not redeem.Interactable, "Redeem must lock until the reply")
	redeem.Activated:Fire()
	assert(#sent == 1 and sent[1] == maxCode, "in-flight Redeem must send exactly once")
	remote.OnClientEvent:Fire({ ok = true, message = "Code accepted by server." })
	assert(redeem.Interactable and result.Text == "Code accepted by server.", "success must show the server reply")
	local successColor = result.TextColor3
	enter("  MiXeD  ")
	redeem.Activated:Fire()
	assert(#sent == 2 and sent[2] == "MiXeD", "Redeem must trim input and preserve case")
	remote.OnClientEvent:Fire({ ok = false, reason = "rate_limited", message = "Try again shortly." })
	assert(
		redeem.Interactable and result.Text == "Try again shortly." and result.TextColor3 ~= successColor,
		"failure must show the server reply in a distinct color and unlock Redeem"
	)
	local failureColor = result.TextColor3
	for _, case in
		{
			{ "non-table", false },
			{ "missing boolean ok", { message = "Malformed." } },
			{ "missing string message", { ok = true } },
		}
	do
		redeem.Activated:Fire()
		assert(not redeem.Interactable, "Redeem must lock before malformed reply")
		remote.OnClientEvent:Fire(case[2])
		assert(
			redeem.Interactable
				and redeem.Text == "Redeem"
				and result.Text == "Something went wrong, try again."
				and result.TextColor3 == failureColor,
			"malformed reply (" .. case[1] .. ") must unlock Redeem and show the generic failure"
		)
	end

	redeem.Activated:Fire()
	close.Activated:Fire()
	assert(not root.Visible and redeem.Interactable and redeem.Text == "Redeem", "closing Codes must unlock Redeem")
	hud.openModal("Codes")
	redeem.Activated:Fire()
	remote.OnClientEvent:Fire({ ok = true, message = "Old result." })
	assert(not redeem.Interactable and result.Text == "", "stale reply must leave the newer request in flight")
	remote.OnClientEvent:Fire({ ok = true, message = "New result." })
	assert(redeem.Interactable and result.Text == "New result.", "newer reply must unlock and show its result")

	redeem.Activated:Fire()
	hud.openModal("Settings")
	assert(
		not root.Visible and redeem.Interactable and redeem.Text == "Redeem",
		"switching from Codes must unlock Redeem"
	)
	hud.openModal("Codes")
	remote.OnClientEvent:Fire({ ok = false, message = "Old result." })
	assert(redeem.Interactable and result.Text == "", "stale reply must leave a reopened Codes modal clear")
	close.Activated:Fire()
end

local function checkRemoteBinding(clientSources: Sources)
	local hud, gui, hudServices, newInstance, environment, _, _, modules = startHUD(clientSources, 375, 667)
	local playerGui = gui.Parent
	hud.destroy()
	local normalizeSnapshot, normalizeBoba = loadNormalizer(clientSources["init.client.luau"])
	assert(
		normalizeSnapshot(nil).isRushHour == false
			and normalizeSnapshot({ isRushHour = false }).isRushHour == false
			and normalizeSnapshot({ isRushHour = "true" }).isRushHour == false
			and normalizeSnapshot({ isRushHour = 1 }).isRushHour == false
			and normalizeSnapshot({ isRushHour = true }).isRushHour == true,
		"Rush state must normalize to a boolean"
	)
	for _, payload in
		{ {}, { settings = false }, { settings = { cameraShake = 0, gearVisible = "false", soundEnabled = 0 } } }
	do
		local settings = normalizeSnapshot(payload).settings
		assert(
			settings.cameraShake == true and settings.gearVisible == true and settings.soundEnabled == true,
			"missing or invalid settings default to ON"
		)
	end
	local partial = normalizeSnapshot({ settings = { cameraShake = false } }).settings
	assert(partial.cameraShake == false and partial.gearVisible == true, "settings default independently")
	local replicated = hudServices.ReplicatedStorage
	local sounds =
		namedInstance(newInstance, namedInstance(newInstance, replicated, "Folder", "Assets"), "Folder", "Sounds")
	for _, cue in
		{ "Grab", "Place", "Bonk", "Collect", "Sell", "ShakeSuccess", "ShakeFail", "RushHourStart", "Upgrade", "Click" }
	do
		namedInstance(newInstance, sounds, "Sound", cue)
	end
	local playback = hudServices.SoundService
	local group: any
	local function takeCue(cue: string)
		local clone = playback:FindFirstChild(cue)
		assert(clone and clone.Playing and #soundClones(playback) == 1, "expected only " .. cue .. " to play")
		clone.Ended:Fire()
	end
	local function expectSilence(reason: string)
		assert(#soundClones(playback) == 0, reason)
	end
	local folder = newInstance("Folder")
	folder.Name = "Remotes"
	local stateSync = newInstance("RemoteEvent")
	stateSync.Name = "StateSync"
	stateSync.Parent = folder
	local joinToast = newInstance("RemoteEvent")
	joinToast.Name = "Toast"
	joinToast.Parent = folder
	local joinRedeem = namedInstance(newInstance, folder, "RemoteEvent", "RedeemCode")
	local connect = joinRedeem.OnClientEvent.Connect
	joinRedeem.OnClientEvent.Connect = function(self, handler)
		local connection = connect(self, handler)
		handler({ ok = false, message = "Buffered code reply." })
		return connection
	end
	local stateUpdates, arrowUpdates, toasts = 0, 0, 0
	local boothStarts, boothStops = 0, 0
	local urgencyUpdates, urgencyStops = 0, 0
	local lastUrgencyToast, lastUrgencyKind = "", nil
	local function expectUrgencyToast(message: string, kind: string?)
		assert(
			lastUrgencyToast == message and lastUrgencyKind == kind,
			"toast must forward message and kind to urgency"
		)
	end
	local lastCash = 0
	local clientScript = newInstance("LocalScript")
	local player = newInstance("Player")
	player.WaitForChild = function(_, name)
		assert(name == "PlayerGui", "only PlayerGui may use a blocking lookup at startup")
		return playerGui
	end
	player:SetAttribute("CameraShakeEnabled", false)
	local workspace = newInstance("Workspace")
	local map = namedInstance(newInstance, workspace, "Folder", "Map")
	local safeZone = namedInstance(newInstance, map, "Folder", "SafeZone")
	local line = namedInstance(newInstance, safeZone, "Part", "SafeZoneLine")
	line:SetAttribute("SafeZoneZ", 10)
	local pose = roblox.CFrame.new(1, 2, 3)
	local camera = { FieldOfView = 70, CFrame = pose }
	workspace.CurrentCamera = camera
	hudServices.Workspace = workspace
	hudServices.Players = { LocalPlayer = player }
	hudServices.RunService.BindToRenderStep = function() end
	hudServices.RunService.UnbindFromRenderStep = function() end
	replicated.Shared.Remotes = "Remotes"
	modules.Remotes = { Definitions = definitions }
	local urgencyModule = luau.load(clientSources["HeistUrgency.luau"], { environment = environment })()
	local initialShake: boolean? = nil
	local lastHudShake: boolean? = nil
	local lastUrgencyShake: boolean? = nil
	local toggleShake: ((boolean) -> ())? = nil
	local requestUpgrade: (() -> ())? = nil
	local isInSafeZone: (() -> boolean)? = nil
	local payloadCallbacks: { [string]: ({ [string]: any }) -> () } = {}
	local function openModal()
		return true
	end
	local welcomeModule = luau.load(clientSources["WelcomeBackPopup.luau"], { environment = environment })()
	local lastHudSnapshot: any
	local source = clientSources["init.client.luau"]
	local bindingStart = assert(string.find(source, "local events:", 1, true))
	local wiring = luau.load(string.sub(source, bindingStart), {
		environment = {
			normalize = normalizeSnapshot,
			normalizeBoba = normalizeBoba,
			styleCollectSigns = function()
				return function() end
			end,
			Players = { LocalPlayer = player },
			ReplicatedStorage = replicated,
			Remotes = { Definitions = definitions },
			Theme = modules.UITheme,
			SoundController = luau.load(clientSources["SoundController.luau"], { environment = environment })(),
			WeatherController = luau.load(clientSources["WeatherController.luau"], { environment = environment })(),
			CoinWallController = luau.load(clientSources["CoinWallController.luau"], { environment = environment })(),
			WelcomeBackPopup = {
				start = function(target)
					local popup = welcomeModule.start(target)
					return {
						update = function(snapshot)
							assert(
								snapshot == lastHudSnapshot,
								"StateSync must update the HUD before forwarding welcome earnings"
							)
							popup.update(snapshot)
						end,
						destroy = popup.destroy,
					}
				end,
			},
			HUDController = {
				start = function(deps)
					initialShake = deps.initialShakeEnabled
					isInSafeZone = deps.isInSafeZone
					toggleShake = deps.setShakeEnabled
					requestUpgrade = deps.requestUpgrade
					payloadCallbacks.BuyGear = deps.requestBuyGear
					payloadCallbacks.EquipGear = deps.requestEquipGear
					payloadCallbacks.SellBoba = deps.requestSell
					payloadCallbacks.ShakeBobas = deps.requestShake
					for remote, callback in inventoryRequests do
						payloadCallbacks[remote] = deps[callback]
					end
					for remote, callback in cafeRequests do
						payloadCallbacks[remote] = deps[callback]
					end
					hud = modules.HUDController.start(deps)
					return {
						openModal = openModal,
						destroy = hud.destroy,
						pulseCash = hud.pulseCash,
						pulseIncome = hud.pulseIncome,
						pulseSpeed = hud.pulseSpeed,
						showEffectReveal = hud.showEffectReveal,
						showCodeResult = hud.showCodeResult,
						setShakeEnabled = function(value)
							lastHudShake = value
							hud.setShakeEnabled(value)
						end,
						update = function(snapshot)
							stateUpdates += 1
							lastCash = snapshot.cash
							lastHudSnapshot = snapshot
							hud.update(snapshot)
						end,
						showToast = function(message)
							hud.showToast(message)
							toasts += 1
						end,
					}
				end,
			},
			BoothPrompts = {
				start = function(deps)
					assert(
						deps.localPlayer == player and deps.openModal == openModal,
						"booths must receive the HUD opener"
					)
					boothStarts += 1
					return {
						destroy = function()
							boothStops += 1
						end,
					}
				end,
			},
			TutorialArrows = {
				start = function()
					return {
						update = function()
							arrowUpdates += 1
						end,
						destroy = function() end,
					}
				end,
			},
			HeistUrgency = {
				getSafeZoneZ = urgencyModule.getSafeZoneZ,
				start = function(setChaseClearance)
					local urgency = urgencyModule.start(setChaseClearance)
					return {
						setShakeEnabled = function(value)
							lastUrgencyShake = value
							urgency.setShakeEnabled(value)
						end,
						update = function(snapshot)
							urgency.update(snapshot)
							urgencyUpdates += 1
						end,
						onToast = function(message, kind)
							lastUrgencyToast, lastUrgencyKind = message, kind
							urgency.onToast(message, kind)
						end,
						destroy = function()
							urgencyStops += 1
							urgency.destroy()
						end,
					}
				end,
			},
			script = clientScript,
			print = function() end,
		},
	})
	wiring()
	group = query(playback, "Name", "GameSounds")
	assert(workspace.ChildAdded:count() == 2, "client must start coin walls even without UnlockZone or a runway")
	gui = query(playerGui, "Name", "BobaHUD")
	local core, device = screenAreas(375, 667)
	bindWelcomeGeometry(gui, core, device, { x = 0, y = 0, width = 375, height = 667 })
	local welcome = query(gui, "Name", "WelcomeBackPopup")
	local welcomeTutorial = query(query(gui, "Name", "HUD"), "Name", "TutorialBanner")
	local toastLabel = query(query(gui, "Name", "Messages"), "Name", "Toast")
	local rush = query(query(gui, "Name", "Messages"), "Name", "RushHourBanner")
	local settingsRoot = query(query(gui, "Name", "Modals"), "Name", "SettingsModal")
	local settingsContent = query(query(settingsRoot, "Name", "Body"), "Name", "Content")
	local shake = query(settingsContent, "Text", "Camera Shake: OFF")
	local gear = query(settingsContent, "Text", "Show Gear: ON")
	local soundToggle = query(settingsContent, "Text", "Sound: ON")
	local stats = query(query(query(gui, "Name", "HUD"), "Name", "Footer"), "Name", "Stats")
	local function statScale(text: string, parent: any)
		return query(query(parent, "Text", text), "ClassName", "UIScale")
	end
	local cashScale = statScale("$0", stats)
	local incomeScale = statScale("+$0/s", stats)
	local speedScale = statScale("Speed 16", query(stats, "Name", "SpeedRow"))
	assert(initialShake == false, "startup Settings must read the local attribute")
	local changeShake = assert(toggleShake, "Settings must receive the shake preference callback")
	changeShake(true)
	assert(
		player:GetAttribute("CameraShakeEnabled") == true and lastUrgencyShake == true and lastHudShake == true,
		"Settings must update urgency, the local attribute and its displayed state"
	)
	assert(boothStarts == 1, "client startup must bind booth prompts")
	local upgradeRemote = newInstance("RemoteEvent")
	upgradeRemote.Name = "UpgradeSpeed"
	upgradeRemote.Parent = folder
	local upgradeCalls = 0
	upgradeRemote.FireServer = function(_, ...)
		assert(select("#", ...) == 0, "UpgradeSpeed must have no arguments")
		upgradeCalls += 1
	end
	local upgrade = assert(requestUpgrade, "HUD must receive the upgrade request callback")
	upgrade()
	assert(upgradeCalls == 0, "requestUpgrade must tolerate an unavailable remote")
	folder.Parent = replicated
	replicated.ChildAdded:Fire(folder)
	joinToast.OnClientEvent:Fire("Rush Hour has started!")
	takeCue("RushHourStart")
	assert(toasts == 0 and not toastLabel.Visible and not rush.Visible, "Rush start toast must be suppressed on join")
	local pedestalToast = "Place your Boba on an empty pedestal at your cafe."
	joinToast.OnClientEvent:Fire(pedestalToast, "success")
	joinToast.OnClientEvent:Fire({ text = pedestalToast, kind = "success" })
	takeCue("Grab")
	assert(toasts == 0 and not toastLabel.Visible, "duplicate pedestal toast must be suppressed")
	expectUrgencyToast("", nil)
	local checkSafeZone = assert(isInSafeZone, "HUD must receive the safe zone position check")
	assert(not checkSafeZone(), "missing character must not count as safe")
	local character = newInstance("Model")
	local root = newInstance("Part")
	root.Name = "HumanoidRootPart"
	root.Parent = character
	player.Character = character
	root.Position = roblox.Vector3.new(0, 0, 11)
	assert(not checkSafeZone(), "a root above the shared boundary must be on the runway")
	root.Position = roblox.Vector3.new(0, 0, 10)
	assert(checkSafeZone(), "a root on the shared boundary must be safe")

	upgrade()
	assert(upgradeCalls == 1, "requestUpgrade must fire UpgradeSpeed")
	for _, request in
		{
			{ "SellBoba", { mode = "slot", slotIndex = 9 } },
			{ "ShakeBobas", { slotIndices = { 1, 4, 7 } } },
			{ "BuyGear", { gearId = "Sneakers" } },
			{ "EquipGear", { gearId = "Sneakers" } },
			{ "EquipGear", {} },
			{ "StoreBoba", {} },
			{ "StoreBoba", { uid = 10 } },
			{ "EquipBoba", { uid = 20 } },
			{ "SwapBoba", { uid = 20, slotIndex = 1 } },
			{ "EquipBest", {} },
			{ "UnlockSlot", { slotIndex = 5 } },
			{ "SellStoredBoba", { uid = 20 } },
			{ "BuySecondFloor", {} },
			{ "BuyDecoration", { decorationId = "tea_plant" } },
			{ "SetDecorationDisplayed", { decorationId = "tea_plant", displayed = false } },
		}
	do
		local name, payload = request[1], request[2]
		local callback = assert(payloadCallbacks[name], "HUD must receive the " .. name .. " request callback")
		callback(payload)
		local event = newInstance("RemoteEvent")
		event.Name = name
		event.Parent = folder
		local calls = 0
		event.FireServer = function(_, ...)
			assert(select("#", ...) == 1 and (...) == payload, name .. " must forward exactly one table payload")
			calls += 1
		end
		callback(payload)
		assert(calls == 0, name .. " must wait for a bound remote")
		folder.ChildAdded:Fire(event)
		callback(payload)
		assert(calls == 1, name .. " must send when bound")
		event.Parent = nil
		folder.ChildRemoved:Fire(event)
		callback(payload)
		assert(calls == 1, name .. " must stop sending when unbound")
	end
	folder.ChildAdded:Fire(stateSync)
	replicated.ChildAdded:Fire(folder)
	stateSync.OnClientEvent:Fire({
		cash = 123,
		tutorialDone = true,
		offlineEarnings = { secondsAway = 0, amount = 12345 },
		isRushHour = true,
		activeEvent = "SnowDay",
		settings = { cameraShake = false, gearVisible = false, soundEnabled = false },
	})
	assert(
		stateUpdates == 1 and arrowUpdates == 1 and urgencyUpdates == 1 and lastCash == 123,
		"late folder must listen once and normalize"
	)
	local codesRoot = query(query(gui, "Name", "Modals"), "Name", "CodesModal")
	local codesContent = query(query(codesRoot, "Name", "Body"), "Name", "Content")
	assert(
		query(codesContent, "Name", "CodeResult").Text == "",
		"buffered RedeemCode reply without a request must leave Codes clear"
	)
	assert(not rush.Visible, "initial true StateSync must skip the Rush banner")
	assert(workspace:FindFirstChild("ClientWeather"), "joining mid-event must apply weather without a banner")
	expectSilence("first snapshot must not play cues")
	assert(cashScale.Scale == 1, "first snapshot must not pop cash")
	assert(
		welcome.Visible and not welcomeTutorial.Visible,
		"StateSync must update the HUD before showing welcome earnings"
	)
	assert(
		query(welcome, "Name", "Earnings").Text == "Your Bobas earned $12.3K",
		"StateSync must forward offline earnings"
	)
	query(welcome, "Text", "Collect!").Activated:Fire()
	assert(
		not welcome.Visible and upgradeCalls == 1 and lastCash == 123,
		"Collect must close without a request or cash change"
	)
	takeCue("Click")
	assert(
		shake.Text == "Camera Shake: OFF"
			and gear.Text == "Show Gear: OFF"
			and player:GetAttribute("CameraShakeEnabled") == false
			and lastUrgencyShake == false,
		"joining StateSync must restore both settings and apply camera shake to urgency"
	)
	assert(soundToggle.Text == "Sound: OFF" and group.Volume == 0, "join must apply the saved Sound setting")

	local newStateSync = newInstance("RemoteEvent")
	newStateSync.Name = "StateSync"
	newStateSync.Parent = folder
	folder.ChildAdded:Fire(newStateSync)
	stateSync.Parent = nil
	folder.ChildRemoved:Fire(stateSync)
	stateSync.OnClientEvent:Fire({ Cash = 999 })
	newStateSync.OnClientEvent:Fire({
		Cash = 456,
		speedLevel = 5,
		pedestals = { { slot = 3, bobaId = "classic_milk_tea" } },
		isRushHour = false,
	})
	assert(
		stateUpdates == 2 and arrowUpdates == 2 and urgencyUpdates == 2 and lastCash == 456,
		"re-created StateSync must replace the listener"
	)
	assert(not rush.Visible, "falling StateSync must skip the Rush banner")
	expectSilence("post-load snapshot must not play cues")
	assert(
		cashScale.Scale == 1 and speedScale.Scale == 1 and incomeScale.Scale == 1,
		"post-load snapshot must not pulse HUD labels"
	)
	newStateSync.OnClientEvent:Fire({ Cash = 456, isRushHour = true })
	assert(rush.Visible, "rising StateSync must show the Rush banner")
	expectSilence("Rush Hour StateSync must not duplicate the toast cue")

	local newFolder = newInstance("Folder")
	newFolder.Name = "Remotes"
	newFolder.Parent = replicated
	local toast = newInstance("RemoteEvent")
	toast.Name = "Toast"
	toast.Parent = newFolder
	replicated.ChildAdded:Fire(newFolder)
	folder.Parent = nil
	replicated.ChildRemoved:Fire(folder)
	newStateSync.OnClientEvent:Fire({ cash = 999 })
	toast.OnClientEvent:Fire({ message = "Welcome" })
	expectUrgencyToast("Welcome", nil)
	toast.OnClientEvent:Fire("Bonk", "warning")
	expectUrgencyToast("Bonk", "warning")
	assert(stateUpdates == 3 and toasts == 2, "replacement folder must remove old listeners and receive events")
	local bonk = "An Angry Bobarista knocked your Boba loose!"
	toast.OnClientEvent:Fire(bonk, "warning")
	expectUrgencyToast(bonk, "warning")
	takeCue("Bonk")
	assert(toastLabel.Text == bonk, "bonk toast must display Bobarista")
	checkDisplayText(toastLabel.Text)
	toastLabel.Visible = false
	toast.OnClientEvent:Fire({ text = "Rush Hour has started!" })
	assert(not toastLabel.Visible and toasts == 3, "Rush start toast must be suppressed during play")
	expectUrgencyToast(bonk, "warning")
	toast.OnClientEvent:Fire("Rush Hour has ended.")
	assert(toastLabel.Visible and toastLabel.Text == "Rush Hour has ended.", "HUD must display the Rush end toast")
	hudServices.advance(0.13)
	local legacyToast = "An Angry Barista knocked your Boba loose!"
	toast.OnClientEvent:Fire(legacyToast, "warning")
	expectUrgencyToast(legacyToast, "warning")
	assert(toastLabel.Text == bonk, "legacy toast must display Bobarista")
	expectSilence("legacy toast must not play Bonk")

	local settingsSync = newInstance("RemoteEvent")
	settingsSync.Name = "StateSync"
	settingsSync.Parent = newFolder
	newFolder.ChildAdded:Fire(settingsSync)
	hud.openModal("Settings")
	shake.Activated:Fire()
	gear.Activated:Fire()
	settingsSync.OnClientEvent:Fire({})
	assert(
		shake.Text == "Camera Shake: OFF" and gear.Text == "Show Gear: OFF",
		"missing UpdateSetting must keep taps local through StateSync"
	)

	local updateSetting = newInstance("RemoteEvent")
	updateSetting.Name = "UpdateSetting"
	local sent = {}
	updateSetting.FireServer = function(_, ...)
		local payload = ...
		assert(select("#", ...) == 1 and type(payload) == "table", "UpdateSetting must send one table")
		local fields = 0
		for field in payload do
			assert(field == "key" or field == "value", "UpdateSetting must send exactly key and value")
			fields += 1
		end
		assert(fields == 2 and type(payload.value) == "boolean", "UpdateSetting must send exactly key and value")
		local previous = sent[#sent]
		local now = hudServices.now()
		assert(not previous or now - previous.time >= 0.249, "UpdateSetting sends must be spaced by 0.25s")
		table.insert(sent, { time = now, key = payload.key, value = payload.value })
	end
	updateSetting.Parent = newFolder
	newFolder.ChildAdded:Fire(updateSetting)
	local function sync(cameraShake: boolean, gearVisible: boolean)
		settingsSync.OnClientEvent:Fire({ settings = { cameraShake = cameraShake, gearVisible = gearVisible } })
	end
	local function expectSend(index: number, key: string, value: boolean)
		local request = sent[index]
		assert(
			#sent == index and request.key == key and request.value == value,
			"UpdateSetting must send the final value of " .. key
		)
	end

	sync(true, true)
	assert(shake.Text == "Camera Shake: ON" and gear.Text == "Show Gear: ON", "StateSync must update both toggles")
	assert(#sent == 0, "applying StateSync must not send UpdateSetting")
	gear.Activated:Fire()
	expectSend(1, "gearVisible", false)
	sync(true, true)
	assert(gear.Text == "Show Gear: OFF", "a stale StateSync must keep the tapped value")
	hudServices.advance(0.2)
	shake.Activated:Fire()
	gear.Activated:Fire()
	gear.Activated:Fire()
	sync(false, false)
	sync(true, true)
	assert(
		shake.Text == "Camera Shake: OFF" and gear.Text == "Show Gear: OFF",
		"StateSync must not clear pending settings while queued"
	)
	assert(#sent == 1, "pending toggles must wait for the send interval")
	hudServices.advance(0.06)
	expectSend(2, "cameraShake", false)
	hudServices.advance(0.25)
	expectSend(3, "gearVisible", false)
	sync(true, false)
	sync(true, true)
	assert(gear.Text == "Show Gear: ON", "a matching StateSync must clear pending settings")
	hudServices.advance(1.7)
	assert(shake.Text == "Camera Shake: OFF", "timeout must start after the queued setting is sent")
	hudServices.advance(0.05)
	assert(
		shake.Text == "Camera Shake: ON" and lastUrgencyShake == true,
		"a rejected setting must resync to the latest StateSync after timeout"
	)
	assert(#sent == 3, "applying StateSync must not send UpdateSetting")
	for _, clone in soundClones(playback) do
		clone.Ended:Fire()
	end

	local urgencyEdge = query(query(playerGui, "Name", "HeistUrgency"), "Name", "UrgencyEdgeTop")
	root.Position = roblox.Vector3.new(0, 0, 11)
	settingsSync.OnClientEvent:Fire({ carrying = true, settings = { cameraShake = false } })
	assert(urgencyEdge.Visible, "StateSync must start runway carry urgency")
	settingsSync.OnClientEvent:Fire({ carrying = false, settings = { cameraShake = false } })
	toast.OnClientEvent:Fire(bonk, "warning")
	expectUrgencyToast(bonk, "warning")
	takeCue("Bonk")
	assert(
		urgencyEdge.Visible and urgencyEdge.BackgroundTransparency == 0.20 and camera.CFrame == pose,
		"forwarded Bobarista toast must flash without shake when Camera Shake is off"
	)

	for _, success in
		{
			{ "Grab", { message = pedestalToast } },
			{ "RushHourStart", { text = "Rush Hour has started!" } },
			{ "Place", "Deposited Classic Milk Tea!" },
			{ "ShakeSuccess", { message = "Shaker Success! Upgraded to Gold Classic Milk Tea!" } },
			{ "ShakeFail", "Shaker fizzled — kept 1 Classic Milk Tea!" },
			{ "Bonk", "You knocked a Boba loose!" },
			{ "Bonk", "A straw bat knocked your Boba loose!" },
			{ "Upgrade", "Speed upgraded to level 2." },
		}
	do
		hudServices.advance(0.21)
		settingsSync.OnClientEvent:Fire({ cash = 90, settings = { cameraShake = false } })
		toast.OnClientEvent:Fire(success[2])
		takeCue(success[1])
		assert(lastUrgencyShake == false, "sound and pulses must respect the Camera Shake setting")
		assert(cashScale.Scale == 1, "only earnings must pop cash")
		assert((incomeScale.Scale > 1) == (success[1] == "Place"), "only a successful place must pop income")
		assert((speedScale.Scale > 1) == (success[1] == "Upgrade"), "only a successful upgrade must pop speed")
	end
	hudServices.advance(0.21)
	assert(speedScale.Scale == 1 and incomeScale.Scale == 1, "HUD label pulses must settle at scale 1")

	for _, payload in
		{
			"Your speed is already maxed out.",
			"You need 750 cash to upgrade speed.",
			"You dropped your Boba.",
			"You dropped your Boba when you fell.",
			"Rebirth complete! Your cafe is ready.",
			"Shoes purchased!",
			"Rush Hour has ended.",
			"Grab a Boba to sell first.",
			"That pedestal is empty.",
			"These Bobas can't upgrade further.",
			"Collected 25 pearls.",
			"Bonus: Deposited Classic Milk Tea!",
			{ message = false, text = "" },
			{ text = 123 },
		}
	do
		toast.OnClientEvent:Fire(payload)
		expectSilence("unrelated toast must not play a cue")
		assert(
			cashScale.Scale == 1 and speedScale.Scale == 1 and incomeScale.Scale == 1,
			"unrelated toast must not pulse"
		)
	end
	for pending = 1, 3 do
		hudServices.advance(1)
		settingsSync.OnClientEvent:Fire({ cash = 90, pendingCash = pending, carrying = pending == 1 })
		expectSilence("periodic syncs and carry changes must not play Collect or any other cue")
		assert(cashScale.Scale == 1, "pending income must not pop cash")
	end

	settingsSync.OnClientEvent:Fire({ cash = 115 })
	toast.OnClientEvent:Fire({ text = "Collected 25 cash.", kind = "success" })
	takeCue("Collect")
	assert(cashScale.Scale > 1 and cashScale.Parent.Text == "$115", "collect cash gain must pop the cash label")
	hudServices.advance(0.21)
	assert(cashScale.Scale == 1, "cash must return to scale 1")
	toast.OnClientEvent:Fire("Sold for $30!", "success")
	settingsSync.OnClientEvent:Fire({ cash = 145 })
	takeCue("Sell")
	assert(cashScale.Scale > 1 and cashScale.Parent.Text == "$145", "sell cash gain must pop the cash label")
	hudServices.advance(0.21)
	for _, cash in { 140, 130, 0 } do
		settingsSync.OnClientEvent:Fire({ cash = cash })
		assert(cashScale.Scale == 1, "cash decreases must not pop")
		expectSilence("cash decreases must not play a cue")
	end
	toast.OnClientEvent:Fire("Sold for $0!", "success")
	takeCue("Sell")
	assert(cashScale.Scale == 1, "a zero-value sale must not pop cash")

	local menu = query(gui, "Name", "MenuArea")
	query(menu, "Text", "Shop").Activated:Fire()
	takeCue("Click")
	local shop = query(query(gui, "Name", "Modals"), "Name", shopTitle .. "Modal")
	local shopBody = query(shop, "Name", "Body")
	query(query(shopBody, "Name", "Header"), "Text", "X").Activated:Fire()
	expectSilence("rapid UI clicks must share the Click cooldown")
	hudServices.advance(0.13)
	hud.openModal("Shop")
	query(query(shopBody, "Name", "Content"), "Text", "Close").Activated:Fire()
	takeCue("Click")
	hudServices.advance(0.13)
	query(menu, "Text", "Settings").Activated:Fire()
	local click = query(playback, "Name", "Click")
	soundToggle.Activated:Fire()
	expectSend(4, "soundEnabled", false)
	assert(soundToggle.Text == "Sound: OFF", "Sound must display the pending saved setting")
	settingsSync.OnClientEvent:Fire({ settings = { soundEnabled = false } })
	assert(group.Volume == 0 and click.Playing, "Sound OFF must mute the group without stopping clones")
	click.Ended:Fire()
	toast.OnClientEvent:Fire("Deposited Classic Milk Tea!")
	takeCue("Place")
	hudServices.advance(0.25)
	soundToggle.Activated:Fire()
	expectSend(5, "soundEnabled", true)
	settingsSync.OnClientEvent:Fire({ settings = { soundEnabled = true } })
	assert(soundToggle.Text == "Sound: ON" and group.Volume == 1, "Sound ON must restore group volume")
	local toggleSound = playback:FindFirstChild("Click")
	if toggleSound then
		toggleSound.Ended:Fire()
	end

	local reveal = query(query(gui, "Name", "Messages"), "Name", "EffectReveal")
	local effectRemote = namedInstance(newInstance, newFolder, "RemoteEvent", "EffectRevealed")
	newFolder.ChildAdded:Fire(effectRemote)
	assert(effectRemote.OnClientEvent:count() == 1, "late EffectRevealed must bind once")
	local function fireEffect(effect: string, mutation: any)
		effectRemote.OnClientEvent:Fire({ bobaId = "classic_milk_tea", effect = effect, mutation = mutation })
	end
	for _, invalid in
		{
			false,
			42,
			"Fizzy",
			{},
			{ bobaId = 1, effect = "Fizzy" },
			{ bobaId = "unknown", effect = "Fizzy" },
			{ bobaId = "classic_milk_tea" },
			{ bobaId = "classic_milk_tea", effect = "unknown" },
			{ bobaId = "classic_milk_tea", effect = 2 },
			{ bobaId = "classic_milk_tea", effect = {} },
		}
	do
		effectRemote.OnClientEvent:Fire(invalid)
		assert(not reveal.Visible, "malformed reveal payload must show nothing")
		expectSilence("malformed reveal payload must play no cue")
	end
	effectRemote.OnClientEvent:Fire(nil)
	assert(not reveal.Visible, "absent reveal payload must show nothing")
	local title, multiplier = query(reveal, "Name", "Title"), query(reveal, "Name", "Multiplier")
	local scale = query(reveal, "ClassName", "UIScale")
	assert(
		reveal.BackgroundTransparency == 1 and not reveal.Active and not reveal.Interactable,
		"reveal layer must be transparent and pass input through"
	)
	for _, line in { title, multiplier } do
		assert(
			line.Font == roblox.Enum.Font.FredokaOne
				and line.BackgroundTransparency == 1
				and line.BorderSizePixel == 0
				and not line.Interactable
				and query(line, "ClassName", "UIStroke").Color == theme.Palette.outline,
			"effect reveal must use transparent outlined FredokaOne text"
		)
	end
	local examples = {
		{ effect = "Fizzy", mutation = "Gold", multiplier = "1.25x cash" },
		{ effect = "Frosty", multiplier = "2x cash" },
		{ effect = "Spicy", mutation = "Unknown", multiplier = "3x cash" },
		{ effect = "Stormy", mutation = false, multiplier = "4.5x cash" },
	}
	local revealStarted = hudServices.now()
	for _, example in examples do
		fireEffect(example.effect, example.mutation)
	end
	local function checkRevealCopy(effectId: string, expectedMultiplier: string)
		assert(reveal.Visible, "queued reveal must display every effect")
		assert(
			string.gsub(title.Text, "<[^>]+>", "") == "Nice! Your Classic Milk Tea has the " .. effectId .. " effect!",
			"reveal copy must match the queued effect"
		)
		local color, name = string.match(title.Text, '<font color="#(%x+)">(%a+)</font>')
		assert(
			title.RichText
				and name == effectId
				and string.lower(color) == string.lower(catalog.getEffect(effectId).color:ToHex()),
			"reveal effect name must use its catalog color"
		)
		assert(multiplier.Text == expectedMultiplier, "reveal must format the cash multiplier cleanly")
	end
	for _, example in examples do
		checkRevealCopy(example.effect, example.multiplier)
		takeCue("ShakeSuccess")
		assert(
			scale.Scale < 1 and title.TextTransparency == 0 and multiplier.TextTransparency == 0,
			"each reveal must start small and opaque"
		)
		hudServices.advance(revealStarted + 0.17 - hudServices.now())
		assert(scale.Scale > 1, "reveal must pop above its resting scale")
		hudServices.advance(revealStarted + 0.31 - hudServices.now())
		assert(scale.Scale == 1, "reveal must settle to its resting scale")
		hudServices.advance(revealStarted + 3.29 - hudServices.now())
		checkRevealCopy(example.effect, example.multiplier)
		assert(
			title.TextTransparency == 0 and hudServices.tweenGoals[title] == nil,
			"reveal must hold opaque for three seconds after settling"
		)
		hudServices.advance(revealStarted + 3.35 - hudServices.now())
		local titleFade = hudServices.tweenGoals[title]
		local cashFade = hudServices.tweenGoals[multiplier]
		assert(
			titleFade and titleFade.TextTransparency == 1 and cashFade and cashFade.TextTransparency == 1,
			"both reveal lines must fade out before advancing the queue"
		)
		hudServices.advance(revealStarted + 3.66 - hudServices.now())
		revealStarted += 3.65
	end
	assert(not reveal.Visible, "reveal must hide after the queue drains")
	settingsSync.OnClientEvent:Fire({ settings = { soundEnabled = false } })
	fireEffect("Fizzy", nil)
	checkRevealCopy("Fizzy", "1.25x cash")
	assert(group.Volume == 0, "Sound OFF must mute the effect reveal cue")
	takeCue("ShakeSuccess")
	fireEffect("Stormy", nil)

	hudServices.advance(8)
	takeCue("ShakeSuccess")
	hud.openModal("Settings")
	settingsSync.OnClientEvent:Fire({ activeEvent = "HeatWave", settings = { soundEnabled = false } })
	assert(not rush.Visible, "weather announcement must wait for an open modal")
	expectSilence("waiting weather must not play a cue")
	hudServices.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	assert(rush.Visible and rush.Name == "WeatherEventBanner", "closing the modal must show queued weather")
	assert(group.Volume == 0, "Sound OFF must mute the weather cue")
	takeCue("RushHourStart")
	hud.openModal("Settings")
	settingsSync.OnClientEvent:Fire({ activeEvent = "HeatWave" })
	hudServices.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	local toggleClick = playback:FindFirstChild("Click")
	if toggleClick then
		toggleClick.Ended:Fire()
	end
	expectSilence("a resumed weather banner must not replay its cue")
	hudServices.advance(0.13)
	settingsSync.OnClientEvent:Fire({ activeEvent = "LuckyRainbow" })
	assert(rush.Visible and rush.Name == "WeatherEventBanner", "a new weather event must show during play")
	query(rush, "Text", "Lucky Rainbow")
	takeCue("RushHourStart")
	settingsSync.OnClientEvent:Fire({ activeEvent = "LuckyRainbow" })
	expectSilence("repeated weather syncs must not play a cue")
	hudServices.advance(1.3)
	local lighting = hudServices.Lighting
	local correction = assert(lighting:FindFirstChild("ClientWeatherTint"))
	local weatherTint = correction.TintColor
	local storm = "A storm zapped a Boba somewhere on the runway!"
	toast.OnClientEvent:Fire(storm .. "!")
	assert(not lighting:FindFirstChild("ClientStormFlash"), "nonmatching toast must not flash")
	toast.OnClientEvent:Fire({ text = storm })
	assert(toastLabel.Visible and toastLabel.Text == storm, "storm toast must still display")
	local flash = assert(lighting:FindFirstChild("ClientStormFlash"), "exact storm toast must flash")
	hudServices.advance(0.11)
	assert(flash.Brightness > 0.11 and flash.Brightness <= 0.17, "storm flash must be stronger and gentle")
	hudServices.advance(0.18)
	assert(flash.Brightness < -0.06 and flash.Brightness >= -0.1, "storm flash must darken gently afterward")
	toast.OnClientEvent:Fire(storm)
	assert(not flash.Parent, "repeated storm toasts must replace the pulse")
	hudServices.advance(0.65)
	assert(
		not lighting:FindFirstChild("ClientStormFlash")
			and correction.Parent == lighting
			and correction.TintColor == weatherTint
			and correction.Brightness == 0,
		"storm pulse must restore the active weather look"
	)

	settingsSync.OnClientEvent:Fire({})
	hudServices.advance(0.9)
	toast.OnClientEvent:Fire(storm)
	local fadingFlash = assert(lighting:FindFirstChild("ClientStormFlash"))
	hudServices.advance(0.4)
	assert(not correction.Parent and fadingFlash.Parent == lighting, "weather must finish fading during a storm")
	hudServices.advance(0.3)
	assert(#lighting:GetChildren() == 0, "the storm must leave baseline lighting after weather ends")

	settingsSync.OnClientEvent:Fire({ activeEvent = "HeatWave" })
	takeCue("RushHourStart")
	hudServices.advance(1.3)
	settingsSync.OnClientEvent:Fire({})
	toast.OnClientEvent:Fire(storm)
	hudServices.advance(0.11)
	settingsSync.OnClientEvent:Fire({ activeEvent = "LuckyRainbow" })
	takeCue("RushHourStart")
	hudServices.advance(1.3)
	local newTint = assert(lighting:FindFirstChild("ClientWeatherTint"))
	assert(
		newTint.TintColor == weatherTint and newTint.Brightness == 0 and #lighting:GetChildren() == 1,
		"switching weather during a storm must restore the new weather look"
	)
	toast.OnClientEvent:Fire(storm)
	hudServices.advance(0.11)
	fireEffect("Fizzy", nil)
	fireEffect("Stormy", nil)
	assert(joinRedeem.OnClientEvent:count() == 0, "replacing the folder must disconnect RedeemCode")
	local redeemRemote = namedInstance(newInstance, newFolder, "RemoteEvent", "RedeemCode")
	newFolder.ChildAdded:Fire(redeemRemote)
	assert(redeemRemote.OnClientEvent:count() == 1, "late RedeemCode must bind once")
	checkCodeRedemption(hud, codesRoot, redeemRemote)
	local beforeTeardown = toasts
	clientScript.Destroying:Fire()
	assert(
		welcomeTutorial:GetPropertyChangedSignal("AbsolutePosition"):count() == 0,
		"script teardown must destroy welcome popup"
	)
	assert(workspace.ChildAdded:count() == 0, "script teardown must destroy coin walls")
	assert(
		not workspace:FindFirstChild("ClientWeather") and #lighting:GetChildren() == 0,
		"teardown must clear weather and storm"
	)
	expectSilence("client teardown must stop playing sounds")
	assert(boothStops == 1 and urgencyStops == 1, "script teardown must destroy booths and urgency")
	assert(
		player:GetAttributeChangedSignal("CameraShakeEnabled"):count() == 0,
		"script teardown must disconnect Settings"
	)
	toast.OnClientEvent:Fire("Welcome")
	assert(toasts == beforeTeardown, "script teardown must disconnect remote listeners")
	assert(redeemRemote.OnClientEvent:count() == 0, "teardown must disconnect RedeemCode")
	assert(
		effectRemote.OnClientEvent:count() == 0 and not reveal.Visible,
		"teardown must disconnect the reveal and hide it"
	)
	assert(hudServices.tweenGoals[scale] == nil, "teardown must cancel the reveal animation")
	assert(next(hudServices.timers) == nil, "teardown must cancel reveal timers")
	hudServices.advance(10)
	assert(not reveal.Visible, "teardown must cancel queued reveals and timers")
end

checkArrows(sources)
local function checkRotation(clientSources: Sources)
	local hud, gui, services = startHUD(clientSources, 375, 667)
	local hudLayer = query(gui, "Name", "HUD")
	local menu = query(gui, "Name", "MenuArea")
	local modals = query(gui, "Name", "Modals")
	local index = query(modals, "Name", "IndexModal")
	local body = query(index, "Name", "Body")
	local content = query(body, "Name", "Content")
	local grid = query(content, "Name", "BobaGrid")
	assert(gui.ScreenInsets == roblox.Enum.ScreenInsets.CoreUISafeInsets, "HUD needs both topbar and hardware insets")
	hud.openModal("Index")
	hud.setChaseClearance(88)
	for _, resolution in { { 375, 667, 36 }, { 667, 375, 58 }, { 812, 375, 48 }, { 1280, 720, 36 } } do
		local area, _, touch = screenAreas(resolution[1], resolution[2], resolution[3])
		local phone = isPhone(area)
		services.UserInputService.TouchEnabled = touch
		hudLayer.AbsoluteSize = roblox.Vector2.new(area.width, area.height)
		hudLayer:GetPropertyChangedSignal("AbsoluteSize"):Fire()
		syncModalGeometry(gui, area)
		assert(
			index.Visible and grid.ScrollingEnabled == not phone,
			"rotation must keep the Index open and reflow its grid"
		)
		checkActiveModal(gui, area, index, 630, not phone)
		for _, root in modals:GetChildren() do
			local modalBody = query(root, "Name", "Body")
			local bounds = rect(modalBody, rect(root, rect(modals, area)))
			assert(contains(area, bounds), "rotation must fit the modal")
			checkModalGeometry(modalBody, bounds, touch, phone)
		end
	end
end

local function checkCollectSigns(clientSources: Sources)
	local newInstance = mockInstances(roblox.Vector2.zero)
	local workspace = newInstance("Workspace")
	local environment = table.clone(roblox)
	environment.Workspace = workspace
	environment.Instance = { new = newInstance }
	local source = clientSources["init.client.luau"]
	local first = assert(string.find(source, "local function styleCollectSigns", 1, true))
	local last = assert(string.find(source, "local events:", first, true))
	local themeEnvironment = table.clone(environment)
	themeEnvironment.game = {
		GetService = function()
			return {}
		end,
	}
	environment.Theme = luau.load(clientSources["UITheme.luau"], { environment = themeEnvironment })()
	local function child(class: string, name: string, parent: any): any
		local instance = newInstance(class)
		instance.Name, instance.Parent = name, parent
		return instance
	end
	local bases = child("Folder", "Bases", child("Folder", "Map", workspace))
	local function signLabel(number: number): any
		local base = child("Model", "Base_" .. number, bases)
		local zone = child("Part", "CollectZone", base)
		local sign = child("BillboardGui", "PendingCashSign", zone)
		local label = child("TextLabel", "TextLabel", sign)
		label.Text = "COLLECT $123"
		label.TextScaled = false
		sign.Enabled = false
		return label
	end
	local existing = signLabel(1)
	local stop =
		luau.load(string.sub(source, first, last - 1) .. "return styleCollectSigns()", { environment = environment })()
	checkReadable(existing)
	local streamed = signLabel(2)
	workspace.DescendantAdded:Fire(streamed)
	checkReadable(streamed)
	assert(
		streamed.Text == "COLLECT $123" and streamed.Parent.Enabled == false,
		"client styling must preserve server copy and visibility"
	)
	streamed.Text = "COLLECT $456"
	workspace.DescendantRemoving:Fire(streamed)
	assert(
		not streamed:FindFirstChildWhichIsA("UITextSizeConstraint") and not streamed.TextScaled,
		"stream-out must release local styling"
	)
	stop()
	assert(
		not existing:FindFirstChildWhichIsA("UITextSizeConstraint") and not existing.TextScaled,
		"client teardown must release existing signs"
	)
	workspace.DescendantAdded:Fire(streamed)
	assert(not streamed.TextScaled and streamed.Text == "COLLECT $456", "client teardown must disconnect sign watcher")
end

local function checkRebirthNormalization(clientSources: Sources)
	local normalizeSnapshot = loadNormalizer(clientSources["init.client.luau"])
	for _, level in { 0, 1, 2, 5 } do
		assert(normalizeSnapshot({ rebirthLevel = level }).rebirthTier == level, "server rebirth level must normalize")
	end
	for _, level in { 0, 1, 2, 5 } do
		assert(
			normalizeSnapshot({ rebirthLevel = level, rebirthTier = 8, rebirths = 9, RebirthTier = 10 }).rebirthTier
				== level,
			"server rebirth level must win over stale aliases"
		)
	end
	for _, alias in { "rebirthTier", "rebirths", "RebirthTier" } do
		assert(normalizeSnapshot({ [alias] = 3 }).rebirthTier == 3, "legacy rebirth aliases must normalize")
	end
	for _, invalid in { -1, math.huge, 0 / 0, "2", true } do
		assert(
			normalizeSnapshot({ rebirthLevel = invalid, rebirthTier = 2 }).rebirthTier == 2
				and normalizeSnapshot({ rebirthLevel = invalid }).rebirthTier == 0,
			"invalid rebirth level must fall through to an alias or zero"
		)
	end
end

local function rebirthBoba(uid: number)
	return { uid = uid, bobaId = "classic_milk_tea", mutation = "Gold", effect = "Fizzy", level = 4, income = 123 }
end

local function rebirthOffer()
	return {
		cost = 9876,
		nextTier = {
			tier = 1,
			cashMultiplier = 2.75,
			unlockedSpeedLevels = { 12, 15 },
			unlockedShoes = { "CometKicks" },
		},
		keptBobas = { rebirthBoba(12), rebirthBoba(7), rebirthBoba(9) },
		resets = { "cash", "pendingCash", "speedLevel", "otherBobas" },
	}
end

local function checkRebirthPreviewNormalization(clientSources: Sources)
	local normalizeSnapshot = loadNormalizer(clientSources["init.client.luau"])
	local function preview(raw: any)
		return normalizeSnapshot({ rebirthPreview = raw }).rebirthPreview
	end
	assert(preview(nil) == nil and preview(false) == nil and preview("max") == nil, "invalid preview container")
	local offer = rebirthOffer()
	local valid = preview(offer)
	assert(
		valid.cost == 9876
			and valid.nextTier.tier == 1
			and valid.nextTier.cashMultiplier == 2.75
			and not valid.unavailable,
		"valid offer data"
	)
	assert(valid.keptBobas[1].effect == "Fizzy", "valid kept effect")
	local max = preview({ keptBobas = offer.keptBobas, resets = offer.resets })
	assert(
		not max.unavailable and max.cost == nil and max.nextTier == nil and #max.keptBobas == 3 and #max.resets == 4,
		"valid max preview"
	)
	for _, bad in { -1, 0 / 0, math.huge, -math.huge, "1", false } do
		local badOffer = preview({ cost = bad })
		assert(badOffer.cost == nil and badOffer.unavailable, "bad cost must be unavailable")
		badOffer = preview({ cost = 0, nextTier = { tier = 1, cashMultiplier = bad } })
		assert(badOffer.nextTier == nil and badOffer.unavailable, "bad multiplier must be unavailable")
		badOffer = preview({ cost = 0, nextTier = { tier = bad, cashMultiplier = 2 } })
		assert(badOffer.nextTier == nil and badOffer.unavailable, "bad tier must be unavailable")
	end
	for _, badTier in
		{
			false,
			{},
			{ tier = 1.5, cashMultiplier = 2 },
			{ tier = 8, cashMultiplier = 2 },
			{ tier = 1, cashMultiplier = 0 },
		}
	do
		local badOffer = preview({ cost = 0, nextTier = badTier })
		assert(badOffer.nextTier == nil and badOffer.unavailable, "bad tier must be unavailable")
	end
	assert(
		preview({ cost = 0 }).unavailable and preview({ nextTier = offer.nextTier }).unavailable,
		"partial offer must be unavailable"
	)
	offer.nextTier.unlockedSpeedLevels = { 12, 0 / 0, math.huge, -math.huge, -1, 0, 2.5, "9", 15 }
	offer.nextTier.unlockedShoes = { "CometKicks", "TapiocaTrap", 9, "unknown", "Sneakers" }
	offer.resets = { "speedLevel", 4, false, "futureFlag" }
	local validBoba = rebirthBoba(44)
	validBoba.effect = "UnknownEffect"
	offer.keptBobas = { false, validBoba, rebirthBoba(44) }
	for key, badValues in
		{
			uid = { 0, -1, 1.5, 2 ^ 53, 0 / 0, math.huge, -math.huge, "9" },
			bobaId = { "unknown", 1 },
			mutation = { "unknown", false },
			level = { 0, 1.5, bobaLevels.MaxLevel + 1, 0 / 0, math.huge, -math.huge, "4" },
			income = { -1, 0 / 0, math.huge, -math.huge, "4" },
		}
	do
		for _, bad in badValues do
			local entry = rebirthBoba(100)
			entry[key] = bad
			table.insert(offer.keptBobas, entry)
		end
	end
	for _, uid in { 12, 5, 4 } do
		table.insert(offer.keptBobas, rebirthBoba(uid))
	end
	local filtered = preview(offer)
	local bobas = filtered.keptBobas
	assert(
		#bobas == 3 and bobas[1].uid == 44 and bobas[2].uid == 12 and bobas[3].uid == 5,
		"kept Bobas must filter in server order"
	)
	assert(
		bobas[1].effect == nil and bobas[1].level == 4 and bobas[1].income == 123,
		"kept details must filter invalid effects"
	)
	assert(table.concat(filtered.nextTier.unlockedSpeedLevels, ",") == "12,15", "filter speed unlocks")
	assert(table.concat(filtered.nextTier.unlockedShoes, ",") == "CometKicks,Sneakers", "filter shoe unlocks")
	assert(table.concat(filtered.resets, ",") == "speedLevel,futureFlag", "filter reset keys")
end

local function checkRebirthUI(clientSources: Sources, width: number?, height: number?)
	local w, h = width or 375, height or 667
	local hud, gui, services, _, _, _, requests = startHUD(clientSources, w, h)
	local area = screenAreas(w, h)
	local normalizeSnapshot = loadNormalizer(clientSources["init.client.luau"])
	local modals = query(gui, "Name", "Modals")
	local root = query(modals, "Name", "REBIRTHModal")
	local body = query(root, "Name", "Body")
	local content = query(body, "Name", "Content")
	local left = query(content, "Name", "RebirthPlan")
	local right = query(content, "Name", "RebirthOutcome")
	local cta = query(left, "Text", "Rebirth")
	local cards = {}
	for _, child in left:GetChildren() do
		if child.Name == "KeptBoba" then
			table.insert(cards, child)
		end
	end
	query(query(gui, "Name", "MenuArea"), "Text", "Rebirth").Activated:Fire()
	assert(root.Visible, "Rebirth menu must open")
	local function visibleText(parent: any, value: string): any
		local label = query(parent, "Text", value)
		assert(label.Visible, "must show " .. value)
		return label
	end
	local function checkLayout(hasOutcome: boolean)
		local modalArea = rect(modals, area)
		-- Snapshot updates can move the HUD's modal layer. Propagate the resulting size in the mock.
		if root.AbsoluteSize ~= roblox.Vector2.new(modalArea.width, modalArea.height) then
			syncModalGeometry(gui, area)
		end
		local bounds = rect(body, rect(root, modalArea))
		assert(
			contains(area, bounds),
			string.format(
				"Rebirth body must fit the safe area at %dx%d (body y=%g, height=%g, safe bottom=%g)",
				w,
				h,
				bounds.y,
				bounds.height,
				area.y + area.height
			)
		)
		checkModalGeometry(body, bounds, area.touch, isPhone(area))
		local viewport = rect(content, bounds)
		local padding = query(content, "ClassName", "UIPadding")
		local top, bottom = padding.PaddingTop.Offset, padding.PaddingBottom.Offset
		local landscape = w > h
		local canvasHeight = content.CanvasSize.Y.Offset
		assert(content.CanvasSize.Y.Scale == 0 and content.CanvasSize.X.Offset == 0, "Rebirth needs a vertical canvas")
		local canvas = {
			x = viewport.x + padding.PaddingLeft.Offset,
			y = viewport.y + top,
			width = viewport.width
				- padding.PaddingLeft.Offset
				- padding.PaddingRight.Offset
				- content.ScrollBarThickness,
			height = canvasHeight - top - bottom,
			factor = viewport.factor,
		}
		local plan, outcome = rect(left, canvas), rect(right, canvas)
		assert(right.Visible == hasOutcome, "Rebirth outcome must match the offer")
		if hasOutcome then
			if landscape then
				assert(
					outcome.y == plan.y and plan.x + plan.width < outcome.x,
					"Rebirth needs two side-by-side columns"
				)
			else
				assert(outcome.x == plan.x and outcome.y > plan.y + plan.height, "Rebirth portrait must stack columns")
			end
		end

		local function checkChildren(parent: any, parentBounds: any)
			local siblings = {}
			for _, child in parent:GetChildren() do
				if not child:IsA("GuiObject") or not child.Visible then
					continue
				end
				local row = rect(child, parentBounds)
				assert(contains(parentBounds, row), "Rebirth row must fit scrolling canvas and its container")
				if landscape then
					assert(contains(viewport, row), "Rebirth element must fit the visible scroll window")
				end
				if parent.Name ~= "Progress" then
					for _, sibling in siblings do
						assert(separate(sibling, row), "Rebirth elements must not overlap")
					end
				end
				table.insert(siblings, row)
				if child:IsA("TextLabel") or child:IsA("TextButton") then
					checkIndexTextFit(child, row)
				end
				if child == cta then
					checkTouchTarget(row)
					local maxScroll = math.max(0, canvasHeight - viewport.height)
					assert(
						row.y + row.height - maxScroll <= viewport.y + viewport.height,
						"Rebirth button must be reachable"
					)
				end
				checkChildren(child, row)
			end
		end
		if landscape then
			assert(
				canvasHeight <= viewport.height,
				string.format(
					"Rebirth landscape must not need scrolling at %dx%d (%.1f > %.1f)",
					w,
					h,
					canvasHeight,
					viewport.height
				)
			)
			assert(content.CanvasPosition.Y == 0, "Rebirth landscape must start at the top")
		end
		checkChildren(content, canvas)
	end

	local function unavailable(raw: any)
		hud.update(normalizeSnapshot({ cash = 100000, rebirthPreview = raw }))
		visibleText(left, "Rebirth preview unavailable.")
		assert(not cta.Interactable and not cta.Visible, "unavailable offer must disable rebirth")
		checkLayout(false)
		cta.Activated:Fire()
	end
	unavailable(nil)
	unavailable({ cost = 0 / 0, nextTier = false })
	unavailable({ cost = 0 })
	assert(requests.rebirths == 0, "unavailable offer must not request rebirth")

	local offer = rebirthOffer()
	offer.keptBobas[1].bobaId = "midnight_galaxy"
	offer.keptBobas[1].mutation = "Diamond"
	offer.keptBobas[1].level = bobaLevels.MaxLevel
	offer.keptBobas[1].income = 987654
	offer.keptBobas[2].bobaId = "matcha_cream_boba"
	local function update(cash: number, carrying: boolean?)
		hud.update(normalizeSnapshot({ cash = cash, carrying = carrying, rebirthPreview = offer }))
	end
	update(5000)
	visibleText(left, if w > h and h == 375 then "Rebirth 0 · 1x income" else "Current: Rebirth 0 · 1x income")
	visibleText(right, "Rebirth 1 unlocks 2.75x income")
	local speeds = visibleText(right, "Speed Lv 12, 15")
	local shoeUnlock = visibleText(right, "Shoes: Comet Kicks")
	local resets = visibleText(
		right,
		if w > h and h == 375
			then "Resets: Cash · Pending cash\nSpeed level (back to 1)\nAll other Bobas"
			else "Resets\nCash\nPending cash\nSpeed level (back to 1)\nAll other Bobas"
	)
	visibleText(left, "Bobas kept (level and XP)")
	visibleText(
		right,
		if w > h and h == 375
			then "You keep: shoes, gear, Index\nTrap charges, seats, coin walls\nSecond floor and decorations"
			else "You keep: shoes, gear, trap charges, Index, seats, coin walls, second floor and decorations."
	)
	visibleText(left, "Need $4.9K more")
	local progress = query(left, "Name", "Progress")
	local fill = query(progress, "Name", "Fill")
	visibleText(progress, "Cost: $5K / $9.9K")
	assert(math.abs(fill.Size.X.Scale - 5000 / 9876) < 1e-6, "cash progress must use preview cost")
	assert(cta.Visible and not cta.Interactable, "cash shortfall must disable rebirth")
	checkLayout(true)
	cta.Activated:Fire()
	update(9876, true)
	visibleText(left, "Place or drop the Boba first.")
	assert(not cta.Interactable, "carrying must disable rebirth")
	checkLayout(true)
	cta.Activated:Fire()
	assert(requests.rebirths == 0, "blocked Rebirth action must not request")
	update(9877)
	assert(cta.Interactable and fill.Size.X.Scale == 1, "affordable Rebirth must enable and clamp progress")
	checkLayout(true)
	cta.Activated:Fire()
	assert(requests.rebirths == 1, "Rebirth must request once per click")

	update(5000, true)
	visibleText(left, "Need $4.9K more\nPlace or drop the Boba first.")
	assert(not cta.Interactable, "both blockers must disable rebirth")
	assert(#cards == 3, "must show three kept Boba cards")
	for index, card in cards do
		assert(card.Visible, "all three kept Boba cards must be visible")
		visibleText(card, catalog.getBoba(offer.keptBobas[index].bobaId).name)
		visibleText(
			card,
			if index == 1
				then string.format("Diamond · Lv %d · $987.7K/s", offer.keptBobas[1].level)
				else "Gold · Lv 4 · $123/s"
		)
	end
	checkLayout(true)

	if w == 375 and h == 667 then
		content.CanvasPosition = roblox.Vector2.new(0, 24)
		local hudLayer = query(gui, "Name", "HUD")
		for _, size in { { 812, 375 }, { 375, 667 } } do
			w, h = size[1], size[2]
			area = screenAreas(w, h)
			services.UserInputService.TouchEnabled = area.touch
			hudLayer.AbsoluteSize = roblox.Vector2.new(area.width, area.height)
			hudLayer:GetPropertyChangedSignal("AbsoluteSize"):Fire()
			syncModalGeometry(gui, area)
			assert(root.Visible, "rotation must keep Rebirth open")
			checkLayout(true)
		end
	end

	offer.keptBobas = { rebirthBoba(12) }
	offer.nextTier.unlockedSpeedLevels = {}
	offer.nextTier.unlockedShoes = {}
	offer.cost = 0
	update(0)
	assert(cards[1].Visible and not cards[2].Visible and not cards[3].Visible, "must reuse one kept Boba card")
	assert(cta.Interactable and fill.Size.X.Scale == 1, "zero cost must fill progress")
	assert(not speeds.Visible and not shoeUnlock.Visible, "multiplier-only offer must hide item unlocks")
	checkLayout(true)
	visibleText(right, "Rebirth 1 unlocks 2.75x income")
	offer.keptBobas = {}
	update(0)
	visibleText(left, "Bobas kept: none")
	checkLayout(true)
	offer.cost = nil
	offer.nextTier = nil
	local maxTier = #catalog.RebirthTiers - 1
	hud.update(normalizeSnapshot({ rebirthLevel = maxTier, rebirthPreview = offer }))
	visibleText(
		left,
		string.format("Current: Rebirth %d · %gx income", maxTier, catalog.getRebirthTier(maxTier).cashMultiplier)
	)
	visibleText(left, "You reached max Rebirth!")
	assert(not resets.Visible, "max tier must hide the resets warning")
	assert(not cta.Visible and not cta.Interactable and not progress.Visible, "max tier must hide the offer")
	checkLayout(false)
end

local function checkRebirthLocks(clientSources: Sources)
	local hud, gui = startHUD(clientSources, 375, 667)
	local modals = query(gui, "Name", "Modals")
	local speed = query(
		query(query(query(modals, "Name", "SPEED SHOPModal"), "Name", "Body"), "Name", "Content"),
		"Name",
		"SpeedUpgrade"
	)
	local shoes = query(query(query(modals, "Name", "GEAR SHOPModal"), "Name", "Body"), "Name", "Content")
	local galaxy = query(shoes, "Name", "GalaxyKicks")
	local comet = query(shoes, "Name", "CometKicks")
	hud.update(normalize({ speedLevel = 8, ownedGear = { CometKicks = true } }))
	assert(hud.openModal("SpeedShop"), "speed shop must open")
	local speedButton = query(speed, "Text", "Rebirth 1")
	hud.update(normalize({ speedLevel = 8, rebirthLevel = 1 }))
	assert(speedButton.Text == "Upgrade $18K", "speed lock label must clear after rebirth")
	hud.update(normalize({ speedLevel = 8, ownedGear = { CometKicks = true } }))
	assert(hud.openModal("GearShop"), "gear shop must open")
	local galaxyButton = query(galaxy, "Text", "Rebirth 1")
	local cometButton = query(comet, "Text", "Equip")
	hud.update(normalize({ speedLevel = 8, ownedGear = { CometKicks = true }, equippedShoe = "CometKicks" }))
	assert(cometButton.Text == "Equipped", "equipped shoes must ignore Rebirth locks")
	hud.update(normalize({ speedLevel = 8, rebirthLevel = 1 }))
	assert(
		galaxyButton.Text == "Buy $60K" and cometButton.Text == "Rebirth 2",
		"shoe lock label must clear at its required tier"
	)
end

local function checkWeatherNormalization(clientSources: Sources)
	local normalizeWeather = loadNormalizer(clientSources["init.client.luau"])
	for _, event in eventCatalog.Events do
		local snapshot = normalizeWeather({ activeEvent = event.id, eventRemaining = 45.5 })
		assert(
			snapshot.activeEvent == event.id and snapshot.eventRemaining == 45.5,
			"valid weather must survive normalization"
		)
	end
	for _, value in { "unknown", 1, false, {} } do
		assert(normalizeWeather({ activeEvent = value }).activeEvent == nil, "invalid weather must normalize to nil")
	end
	for _, value in { "12", false, -1, math.huge, -math.huge, 0 / 0, {} } do
		assert(
			normalizeWeather({ eventRemaining = value }).eventRemaining == 0,
			"invalid weather time must default to zero"
		)
	end
	assert(normalizeWeather(nil).eventRemaining == 0, "absent weather time must default to zero")
end

local function checkEventBanner(clientSources: Sources, width: number?, height: number?)
	local w, h = width or 375, height or 667
	local hud, gui, services = startHUD(clientSources, w, h, 58)
	local area = screenAreas(w, h, 58)
	local menu = query(gui, "Name", "MenuArea")
	local messages = query(gui, "Name", "Messages")
	local slot = query(messages, "Name", "RushHourBanner")
	local function state(id: string?, rushHour: boolean?)
		hud.update(normalize({ activeEvent = id, isRushHour = rushHour, eventRemaining = 37.25 }))
	end
	state("SnowDay")
	assert(not slot.Visible and not services.eventCues, "first weather sync must skip the banner and cue")
	state("SnowDay")
	assert(not slot.Visible, "repeated initial weather sync must skip the banner")
	state(nil)
	assert(not slot.Visible, "weather end must not announce")

	for index, event in eventCatalog.Events do
		state(event.id)
		assert(slot.Visible and slot.Name == "WeatherEventBanner", "weather transition must show the banner")
		assert(services.eventCues == index, "weather transition must play its cue once")
		assert(
			slot.BackgroundTransparency == 1 and not slot.Interactable,
			"weather banner must be borderless and pass input"
		)
		local title = query(slot, "Text", event.name)
		local subtitle = query(slot, "Text", event.description)
		assert(title.TextSize > subtitle.TextSize and subtitle.TextWrapped, "weather subtitle must be smaller and wrap")
		for _, line in { title, subtitle } do
			local stroke = query(line, "ClassName", "UIStroke")
			assert(
				line.BackgroundTransparency == 1
					and line.BorderSizePixel == 0
					and stroke.Color == theme.Palette.outline
					and stroke.ApplyStrokeMode == roblox.Enum.ApplyStrokeMode.Contextual,
				"weather lines must be borderless with dark text outlines"
			)
			assert(line.TextColor3 == event.color, "weather must use the catalog color")
		end
		for _, item in gui:GetDescendants() do
			if item:IsA("TextLabel") or item:IsA("TextButton") then
				assert(not string.find(item.Text, "37", 1, true), "weather must not display a countdown")
			end
		end
		local scale = query(slot, "ClassName", "UIScale")
		assert(scale.Scale < 1, "weather banner must start small")
		services.advance(0.17)
		assert(scale.Scale > 1, "weather banner must pop")
		local bounds = rect(slot, area)
		assert(contains(area, bounds), "weather pop must fit the safe area")
		for _, button in menuGeometry(menu, area) do
			assert(separate(bounds, button), "weather pop must clear the menu")
		end
		services.advance(3.61)
		state(event.id)
		assert(scale.Scale == 1 and slot.Visible and title.TextTransparency == 0, "same weather must preserve the hold")
		services.advance(0.06)
		assert(services.tweenGoals[title].TextTransparency == 1, "weather banner must fade after the hold")
		services.advance(0.32)
		state(event.id)
		assert(not slot.Visible and services.eventCues == index, "weather banner must auto-hide without replay")
	end

	hud.openModal("Sell")
	state("SnowDay")
	assert(not slot.Visible and services.eventCues == 8, "weather must wait for a modal")
	hud.openModal("Shaker")
	assert(not slot.Visible and services.eventCues == 8, "switching modals must keep weather queued")
	state(nil)
	services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	assert(not slot.Visible, "weather ending while queued must cancel the banner")

	state(nil, true)
	state("SnowDay", true)
	state(nil, true)
	services.advance(4.16)
	assert(not slot.Visible and services.eventCues == 8, "weather ending behind Rush must cancel the queued banner")
	state(nil)

	state(nil, true)
	state("SnowDay", true)
	assert(slot.Visible and slot.Name == "RushHourBanner", "weather must wait for the visible Rush banner")
	services.advance(4.16)
	assert(slot.Visible and slot.Name == "WeatherEventBanner", "weather must use the slot after Rush")
	state("SnowDay")
	state("SnowDay", true)
	assert(slot.Name == "WeatherEventBanner", "Rush must wait for the visible weather banner")
	state("HeatWave", true)
	assert(slot.Visible and slot.Name == "RushHourBanner", "event change must let waiting Rush take the slot")
	services.advance(4.16)
	query(slot, "Text", "Heat Wave")
	state(nil)
	assert(not slot.Visible, "ending an event must hide its visible banner")
	state("FoggyMorning")
	hud.destroy()
	assert(next(services.timers) == nil, "HUD destroy must cancel the weather animation")
end

local function checkWeatherLooks(clientSources: Sources)
	local hud, _, services, newInstance, environment, _, _, modules = startHUD(clientSources, 1280, 720)
	hud.destroy()
	local lighting, workspace = services.Lighting, services.Workspace
	local atmosphere = namedInstance(newInstance, lighting, "Atmosphere", "OriginalAtmosphere")
	local correction = namedInstance(newInstance, lighting, "ColorCorrectionEffect", "OriginalCorrection")
	local sky = namedInstance(newInstance, lighting, "Sky", "OriginalSky")
	local bloom = namedInstance(newInstance, lighting, "BloomEffect", "OriginalBloom")
	atmosphere.Density, atmosphere.Haze = 0.288, 1.39
	correction.TintColor, correction.Brightness = roblox.Color3.fromRGB(244, 226, 211), 0.026
	bloom.Intensity = 0.32
	local clockTime, density, tint = lighting.ClockTime, atmosphere.Density, correction.TintColor
	local camera = namedInstance(newInstance, workspace, "Camera", "Camera")
	camera.CFrame = roblox.CFrame.new(2, 3, 4)
	workspace.CurrentCamera = camera
	local weather = modules.WeatherController.start()
	local frame = services.RunService.RenderStepped
	local function folder()
		return workspace:FindFirstChild("ClientWeather")
	end
	local function restored()
		assert(lighting.ClockTime == clockTime, "weather must restore the exact clock")
		assert(
			atmosphere.Parent == lighting and atmosphere.Density == density and atmosphere.Haze == 1.39,
			"weather must restore the original atmosphere"
		)
		assert(
			correction.Parent == lighting and correction.TintColor == tint and correction.Brightness == 0.026,
			"weather must restore the original correction"
		)
		assert(
			sky.Parent == lighting and bloom.Parent == lighting and bloom.Intensity == 0.32,
			"weather must preserve sky and bloom"
		)
	end
	local particleDirections = {
		SodaShower = roblox.Enum.NormalId.Bottom,
		SnowDay = roblox.Enum.NormalId.Bottom,
		WindyDay = roblox.Enum.NormalId.Right,
		SugarRush = roblox.Enum.NormalId.Top,
		MeteorShower = roblox.Enum.NormalId.Bottom,
	}
	local streaks = { WindyDay = true, MeteorShower = true }
	local particleColors = {
		SodaShower = roblox.Color3.fromRGB(194, 255, 117),
		SnowDay = roblox.Color3.fromRGB(255, 255, 255),
		WindyDay = roblox.Color3.fromRGB(199, 239, 228),
		SugarRush = roblox.Color3.fromRGB(255, 112, 177),
		MeteorShower = roblox.Color3.fromRGB(250, 244, 255),
	}
	local oldStyles = {
		SodaShower = { 26, 0.48, 1.5 },
		SnowDay = { 32, 0.36, 1.6 },
		WindyDay = { 18, 0.5, 1.1 },
		SugarRush = { 22, 0.55, 1.2 },
		MeteorShower = { 19, 0.85, 1.25 },
	}
	local tints = {
		SodaShower = roblox.Color3.fromRGB(204, 255, 169),
		SnowDay = roblox.Color3.fromRGB(192, 228, 255),
		WindyDay = roblox.Color3.fromRGB(188, 247, 228),
		SugarRush = roblox.Color3.fromRGB(255, 180, 219),
	}
	local map = namedInstance(newInstance, workspace, "Folder", "Map")
	local runway = namedInstance(newInstance, map, "Folder", "Runway")
	local finalZone = namedInstance(newInstance, runway, "Folder", catalog.Zones[#catalog.Zones].id)
	local floor = namedInstance(newInstance, finalZone, "Part", "Floor")
	floor.CFrame = roblox.CFrame.new(17, 4, 410)
	floor.Size = roblox.Vector3.new(42, 2, 60)
	local earlyZone = namedInstance(newInstance, runway, "Folder", catalog.Zones[1].id)
	local earlyFloor = namedInstance(newInstance, earlyZone, "Part", "Floor")
	earlyFloor.CFrame = roblox.CFrame.new(17, 4, 220)
	earlyFloor.Size = floor.Size
	for _, event in eventCatalog.Events do
		weather.update(event.id)
		local current = assert(folder(), "all weather looks must own a local folder")
		local anchor = current:FindFirstChild("CameraWeather")
		local direction = particleDirections[event.id]
		local emitter
		local fizz
		if direction then
			assert(
				anchor and anchor.Anchored and not anchor.CanCollide and anchor.Transparency == 1,
				"camera weather needs an invisible noncolliding anchor"
			)
			assert(frame:count() == 1, "weather must use one camera connection")
			assert(anchor.Size.X >= 64 and anchor.Size.Z >= 64, "particles must cover a wide camera volume")
			local offset = anchor.CFrame.Position - camera.CFrame.Position
			local fizzAnchor = current:FindFirstChild("SodaFizz")
			local fizzOffset
			if event.id == "SodaShower" then
				assert(fizzAnchor, "soda must include a separate fizz volume")
				fizz = query(fizzAnchor, "ClassName", "ParticleEmitter")
				fizzOffset = fizzAnchor.CFrame.Position - camera.CFrame.Position
				assert(
					fizz.EmissionDirection == roblox.Enum.NormalId.Top and fizzOffset.Y < offset.Y,
					"soda fizz must rise below the falling rain"
				)
				assert(fizz.Texture == nil and fizz.Rate == 0, "fizz must start at zero with the default texture")
			end
			local before = anchor.CFrame
			camera:Destroy()
			workspace.CurrentCamera = nil
			local replacement = namedInstance(newInstance, workspace, "Camera", "Camera")
			local position = before.Position + roblox.Vector3.new(20, 10, 30)
			local new = environment.Instance.new
			environment.Instance.new = function()
				error("weather must not create instances in the frame callback")
			end
			frame:Fire()
			workspace.CurrentCamera = replacement
			camera = replacement
			for _, pitch in { -70, 70 } do
				camera.CFrame = roblox.CFrame.new(position) * roblox.CFrame.fromOrientation(math.rad(pitch), 0.6, 0.35)
				frame:Fire()
				assert(
					folder() == current and anchor.Parent == current and anchor.CFrame.Position == position + offset,
					"weather anchor must follow camera replacement and movement"
				)
				assert(
					anchor.CFrame == roblox.CFrame.new(position + offset),
					"weather anchor must ignore camera rotation"
				)
				if fizzAnchor then
					assert(
						fizzAnchor.CFrame == roblox.CFrame.new(position + fizzOffset),
						"fizz must stay world-vertical"
					)
				end
			end
			environment.Instance.new = new

			emitter = query(anchor, "ClassName", "ParticleEmitter")
			assert(
				emitter.Texture == nil and emitter.Rate == 0,
				"particles must start at zero and use the default texture"
			)
			assert(
				emitter.EmissionDirection == direction and emitter.Color.Keypoints[1].Value == particleColors[event.id],
				"weather particle style must match " .. event.id
			)
			if streaks[event.id] then
				assert(
					emitter.Orientation == roblox.Enum.ParticleOrientation.VelocityParallel,
					"streaks must align to velocity"
				)
			end
			if event.id == "MeteorShower" then
				assert(offset.Y >= 36 and emitter.LightEmission >= 0.75, "meteors must be high and bright")
			end
		end

		weather.update(event.id)
		assert(
			folder() == current and (not emitter or emitter.Parent == anchor),
			"same-event sync must preserve weather"
		)
		services.advance(1.3)
		if emitter then
			local old = oldStyles[event.id]
			local rate = emitter.Rate + (if fizz then fizz.Rate else 0)
			local peak = 0
			for _, key in emitter.Size.Keypoints do
				peak = math.max(peak, key.Value)
			end
			assert(peak >= old[2] * 2 and peak <= old[2] * 3, "weather particles must be two to three times bigger")
			assert(emitter.Lifetime.Max > old[3], "weather particles must live longer")
			if event.id == "MeteorShower" then
				assert(rate > 0 and rate * emitter.Lifetime.Max < old[1] * old[3], "meteors must be sparse")
			else
				assert(rate >= old[1] * 3 and rate <= old[1] * 5, "weather rate must increase three to five times")
			end
			local live = emitter.Rate * emitter.Lifetime.Max
			if fizz then
				assert(fizz.Rate > 0, "soda fizz must emit")
				live += fizz.Rate * fizz.Lifetime.Max
			end
			assert(live <= 320, "weather must keep the particle budget phone-friendly")
		end
		if event.id == "HeatWave" then
			assert(correction.TintColor.B < tint.B and lighting.ClockTime == clockTime, "Heat Wave must warm the tint")
		elseif event.id == "FoggyMorning" then
			assert(atmosphere.Density >= density + 0.2 and atmosphere.Density <= 0.6, "fog must be stronger and capped")
		elseif event.id == "LuckyRainbow" then
			anchor = assert(current:FindFirstChild("RunwayRainbow"))
			local worldPose = roblox.CFrame.new(17, 5, 480)
			assert(anchor.CFrame == worldPose, "rainbow must be centered beyond the far runway edge")
			camera.CFrame = roblox.CFrame.new(-20, 90, 12) * roblox.CFrame.Angles(1, 2, 3)
			frame:Fire()
			assert(
				anchor.CFrame == worldPose and frame:count() == 0,
				"rainbow must stay fixed without a frame connection"
			)
			local bands = {}
			for _, child in anchor:GetChildren() do
				if child:IsA("Beam") then
					assert(
						child.Texture == nil
							and child.Width0 > 0
							and child.CurveSize0 > 0
							and child.CurveSize1 > 0
							and child.Attachment0.Parent == anchor
							and child.Attachment1.Parent == anchor,
						"rainbow needs curved, default-texture beams with paired attachments"
					)
					local left = anchor.CFrame * child.Attachment0.CFrame
					local right = anchor.CFrame * child.Attachment1.CFrame
					local handle0 = left.Position + left.RightVector * child.CurveSize0
					local handle1 = right.Position - right.RightVector * child.CurveSize1
					assert(
						left.UpVector.Y > 0
							and right.UpVector.Y > 0
							and handle0.Y > left.Position.Y + 80
							and handle1.Y > right.Position.Y + 80,
						"both rainbow handles must bend upward"
					)
					assert(
						right.Position.X - left.Position.X >= 240
							and left.Position.Y == 8
							and right.Position.Y == 8
							and left.Position.Z == 480
							and right.Position.Z == 480,
						"rainbow feet must span the runway near the ground"
					)
					bands[child.Color.Keypoints[1].Value:ToHex()] = true
				end
			end
			local count = 0
			for _ in bands do
				count += 1
			end
			assert(count >= 5 and correction.TintColor ~= tint, "rainbow must have colored bands and a soft tint")
		elseif event.id == "MeteorShower" then
			assert(
				lighting.ClockTime >= 20 and lighting.ClockTime <= 23 and correction.TintColor ~= tint,
				"meteors must shift Lighting to night"
			)
		elseif tints[event.id] then
			assert(
				correction.TintColor == tint:Lerp(tints[event.id], 0.24),
				"particles must have a matching light tint"
			)
		end
		weather.update("unknown")
		assert(folder() == current and next(services.tweenGoals) ~= nil, "weather must tween out before cleanup")
		if emitter then
			assert(services.tweenGoals[emitter].Rate == 0, "weather must tween particle rates toward zero on end")
		end
		if fizz then
			assert(services.tweenGoals[fizz].Rate == 0, "weather must tween fizz toward zero on end")
		end
		if event.id == "MeteorShower" then
			assert(services.tweenGoals[lighting].ClockTime == clockTime, "weather must tween toward the original clock")
		end
		weather.update(nil)
		services.advance(1.3)
		restored()
		assert(not folder() and frame:count() == 0, "weather end must clean up the folder and frame connection")
	end

	finalZone:Destroy()
	weather.update("LuckyRainbow")
	local fallback = assert(folder()):FindFirstChild("RunwayRainbow")
	assert(
		fallback.CFrame.Position == roblox.Vector3.new(0, 0, 520),
		"rainbow needs a fallback beyond the Studio runway"
	)
	weather.update("MeteorShower")
	services.advance(0.5)
	-- The mock commits goals on completion. Sample an intermediate engine value manually.
	lighting.ClockTime = 14.62
	correction.TintColor = tint:Lerp(services.tweenGoals[correction].TintColor, 0.4)
	weather.update(nil)
	services.advance(1.3)
	restored()

	weather.update("MeteorShower")
	services.advance(1.3)
	weather.update("FoggyMorning")
	assert(
		lighting.ClockTime == clockTime and correction.TintColor == tint,
		"event switch must restore originals first"
	)
	services.advance(1.3)
	weather.update(nil)
	weather.update("LuckyRainbow")
	assert(atmosphere.Density == density, "event switch during fade must restore the atmosphere first")
	assert(
		services.tweenGoals[correction].TintColor == tint:Lerp(roblox.Color3.fromRGB(255, 231, 198), 0.23),
		"new tint must use the original baseline"
	)
	weather.destroy()
	restored()
	assert(
		not folder() and frame:count() == 0 and next(services.timers) == nil,
		"destroy must clear all weather resources"
	)

	atmosphere:Destroy()
	correction:Destroy()
	local withoutEffects = modules.WeatherController.start()
	for _, id in { "FoggyMorning", "HeatWave" } do
		withoutEffects.update(id)
		assert(#lighting:GetChildren() == 3, "weather must create a missing lighting effect")
		withoutEffects.update(nil)
		services.advance(1.3)
		assert(#lighting:GetChildren() == 2, "weather must remove its own lighting effect")
	end
	withoutEffects.flashStorm()
	services.advance(0.11)
	withoutEffects.update("HeatWave")
	services.advance(1.3)
	assert(
		lighting:FindFirstChild("ClientWeatherTint") and not lighting:FindFirstChild("ClientStormFlash"),
		"weather starting during a storm must keep an independent tint"
	)
	withoutEffects.update(nil)
	services.advance(1.3)
	withoutEffects.flashStorm()
	services.advance(0.65)
	assert(
		#lighting:GetChildren() == 2 and lighting.ClockTime == clockTime,
		"standalone flash must restore original lighting"
	)
	withoutEffects.destroy()
end

local function checkWeatherModals(clientSources: Sources)
	local hud, gui, _, _, _, _, requests = startHUD(clientSources, 1280, 720)
	local modals = query(gui, "Name", "Modals")
	local function content(title: string)
		return query(query(query(modals, "Name", title .. "Modal"), "Name", "Body"), "Name", "Content")
	end
	local id = "classic_milk_tea"
	local pedestals = {
		{ slot = 1, bobaId = id, mutation = "Normal", effect = "Fizzy" },
		{ slot = 2, bobaId = id, mutation = "Normal" },
		{ slot = 3, bobaId = id, mutation = "Normal" },
		{ slot = 4, bobaId = id, mutation = "Normal" },
		{ slot = 5, bobaId = id, mutation = "Normal" },
		{ slot = 6, bobaId = id, mutation = "Normal" },
	}
	local function update(event: string?)
		hud.update(normalize({
			activeEvent = event,
			carrying = { bobaId = id, mutation = "Gold" },
			walkSpeed = if event == "WindyDay" then 16.6848 else 13.904,
			equippedShoe = "Sneakers",
			pedestals = pedestals,
		}))
	end
	local price = catalog.getSellPrice(id, "Normal", "Fizzy")
	local normalPrice = catalog.getSellPrice(id, "Normal")
	local heldPrice = catalog.getSellPrice(id, "Gold")
	update(nil)
	hud.openModal("Sell")
	local sell = content("SELL BOBAS")
	local list = query(sell, "Name", "PedestalList")
	local held = query(sell, "Name", "HeldBoba")
	local first = query(query(list, "LayoutOrder", 1), "Text", string.format("Sell $%.0f", price))
	local heldButton = query(held, "Text", string.format("Sell $%.0f", heldPrice))
	local baseTotal = price + (#pedestals - 1) * normalPrice
	local total = query(sell, "Text", string.format("Sell All Cafe Bobas ($%.0f)", baseTotal))
	local scroll = roblox.Vector2.new(0, 25)
	list.CanvasPosition = scroll
	update("LuckyRainbow")
	assert(first.Text == string.format("Sell $%.0f", price), "unrelated weather must leave Sell prices alone")
	update("SugarRush")
	assert(
		first.Text == string.format("Sell $%.0f", price * 2)
			and heldButton.Text == string.format("Sell $%.0f", heldPrice * 2),
		"Sugar Rush must double held and pedestal prices"
	)
	assert(
		total.Text == string.format("Sell All Cafe Bobas ($%.0f)", baseTotal * 2),
		"Sugar Rush must multiply the summed Sell All price"
	)
	assert(
		list.CanvasPosition == scroll and first:IsDescendantOf(list),
		"weather price refresh must preserve Sell rows and scroll"
	)
	update(nil)
	assert(first.Text == string.format("Sell $%.0f", price), "Sell prices must reset on weather end")

	hud.openModal("Shaker")
	local shaker = content("BOBA SHAKER")
	local choices = query(shaker, "Name", "ShakeChoices")
	local chips = {}
	for _, chip in choices:GetChildren() do
		if chip.Name == "PedestalChoice" then
			chips[chip.LayoutOrder] = chip
		end
	end
	for index = 1, 3 do
		chips[index].Activated:Fire()
	end
	local readout = query(shaker, "Text", "3 selected — 50% upgrade chance")
	update("SugarRush")
	assert(readout.Text == "3 selected — 50% upgrade chance", "unrelated weather must leave Shaker odds alone")
	update("LuckyRainbow")
	assert(
		readout.Text == "3 selected — 65% upgrade chance",
		"Lucky Rainbow must add to Shaker odds and preserve selection"
	)
	query(shaker, "Text", "SHAKE!").Activated:Fire()
	assert(#requests.shakes == 1 and #requests.shakes[1].slotIndices == 3, "event refresh must preserve Shaker slots")
	update(nil)
	assert(readout.Text == "3 selected — 50% upgrade chance", "Shaker odds must reset on weather end")
	for index = 4, 6 do
		assert(chips[index].Parent == choices, "weather must preserve Shaker chips")
		chips[index].Activated:Fire()
	end
	update("LuckyRainbow")
	assert(readout.Text == "6 selected — 100% upgrade chance", "Shaker bonus must cap the odds at 100 percent")

	hud.openModal("SpeedShop")
	local speed = query(content("SPEED SHOP"), "Name", "SpeedUpgrade")
	local preview = query(speed, "Text", "Speed 13.9 → 15.64")
	update("SugarRush")
	assert(preview.Text == "Speed 13.9 → 15.64", "unrelated weather must leave speed preview alone")
	update("WindyDay")
	assert(preview.Text == "Speed 16.68 → 18.77", "Windy Day must boost the next speed with shoes and carrying")
	update(nil)
	assert(preview.Text == "Speed 13.9 → 15.64", "speed preview must reset on weather end")
	hud.destroy()
end

local function inventoryBoba(uid: number, income: number, slot: number?, id: string?)
	return {
		uid = uid,
		slot = slot,
		bobaId = id or "classic_milk_tea",
		mutation = "Gold",
		level = 3,
		xp = 20,
		xpToNext = 70,
		incomePerSec = income,
		sellPrice = 120,
	}
end

local function checkInventoryNormalization(clientSources: Sources)
	local normalizeSnapshot = loadNormalizer(clientSources["init.client.luau"])
	local equipped = inventoryBoba(1, 15.25, 5)
	equipped.effect = "Fizzy"
	local stored = inventoryBoba(2 ^ 53 - 1, 30)
	local snapshot = normalizeSnapshot({
		pedestals = { equipped, { slot = 8, bobaId = "matcha_latte", mutation = "Normal" }, ["2"] = true },
		storage = { stored },
		storageCap = 42,
	})
	assert(snapshot.storageCap == 42 and #snapshot.storage == 1, "storage and its cap must survive normalization")
	assert(snapshot.pedestals[2] and snapshot.pedestals[5] and snapshot.pedestals[8], "occupancy must be preserved")
	assert(
		#snapshot.pedestalBobas == 2
			and snapshot.pedestalBobas[1].effect == "Fizzy"
			and snapshot.pedestalBobas[2].slot == 8,
		"legacy pedestal Boba data must be preserved"
	)
	assert(#snapshot.equippedBobas == 1, "inventory needs a valid uid for each equipped Boba")
	for index, owned in { snapshot.equippedBobas[1], snapshot.storage[1] } do
		local raw = if index == 1 then equipped else stored
		for _, key in
			{ "uid", "slot", "bobaId", "mutation", "effect", "level", "xp", "xpToNext", "incomePerSec", "sellPrice" }
		do
			assert(owned[key] == raw[key], "inventory normalization must preserve " .. key)
		end
	end
	for _, uid in { -1, 0, 2 ^ 53, 1.5, math.huge, 0 / 0, "5", false } do
		local badPlaced = inventoryBoba(uid, 2, 2)
		local badStored = inventoryBoba(uid, 2)
		local result = normalizeSnapshot({ pedestals = { badPlaced }, storage = { badStored } })
		assert(#result.equippedBobas == 0 and #result.storage == 0, "invalid inventory uids must be dropped")
	end
	local defaults = normalizeSnapshot({
		storage = {
			false,
			{ bobaId = "classic_milk_tea" },
			inventoryBoba(2, 4, nil, "Unknown"),
			{
				uid = 3,
				bobaId = "matcha_latte",
				effect = "Unknown",
				level = 26,
				xp = -1,
				xpToNext = math.huge,
				sellPrice = "300",
				incomePerSec = 0 / 0,
			},
			{ uid = 4, bobaId = "matcha_latte", level = 25, xp = 9, xpToNext = 2 },
		},
		pedestals = { inventoryBoba(5, 5, 21), inventoryBoba(6, 5, 4, "Unknown") },
		storageCap = 30.5,
	})
	assert(
		defaults.storageCap == 30 and #defaults.storage == 2 and #defaults.equippedBobas == 0,
		"invalid inventory entries or cap"
	)
	local safe = defaults.storage[1]
	assert(
		safe.uid == 3
			and safe.level == 1
			and safe.xp == 0
			and safe.xpToNext == 0
			and safe.sellPrice == 0
			and safe.incomePerSec == 0
			and safe.effect == nil
			and safe.mutation == "Normal",
		"malformed Boba fields must get safe defaults"
	)
	local maxed = defaults.storage[2]
	assert(maxed.level == 25 and maxed.xp == 0 and maxed.xpToNext == 0, "max level has no XP progress")
	local missing = normalizeSnapshot(nil)
	assert(missing.storageCap == 30 and #missing.storage == 0, "missing inventory must default to empty storage")
	assert(missing.unlockedSlots == 10, "missing seat count must preserve ten seats on older servers")
	for _, entry in
		{
			{ -1, 4 },
			{ 2, 4 },
			{ 4, 4 },
			{ 6, 6 },
			{ 11, 10 },
			{ 4.5, 10 },
			{ "4", 10 },
			{ false, 10 },
			{ math.huge, 10 },
			{ -math.huge, 10 },
			{ 0 / 0, 10 },
		}
	do
		assert(
			normalizeSnapshot({ unlockedSlots = entry[1] }).unlockedSlots == entry[2],
			"seat count must normalize to an integer from 4 to 10"
		)
	end
end

local function checkInventory(clientSources: Sources)
	local hud, gui, services, newInstance, _, _, requests = startHUD(clientSources, 1280, 720)
	local modals = query(gui, "Name", "Modals")
	local menu = query(gui, "Name", "MenuArea")
	local root = query(modals, "Name", inventoryTitle .. "Modal")
	local body = query(root, "Name", "Body")
	local content = query(body, "Name", "Content")
	local grid = query(content, "Name", "InventoryGrid")
	local details = query(content, "Name", "BobaDetails")
	local move = query(details, "Name", "Move")
	local sell = query(details, "Name", "Sell")
	local store = query(content, "Name", "StoreCarried")
	local equipBest = query(content, "Text", "Equip Best")
	local unlockSeat = query(content, "Name", "UnlockSeat")
	local fill = query(query(details, "Name", "Progress"), "Name", "Fill")
	local milkTea = catalog.getBoba("classic_milk_tea")
	local matcha = catalog.getBoba("matcha_latte")
	local pedestals = { inventoryBoba(30, 4, 8), inventoryBoba(40, 4, 2, matcha.id) }
	pedestals[2].effect = "Fizzy"
	local midnight = catalog.getBoba("midnight_galaxy")
	local stored =
		{ inventoryBoba(14, 2, nil, midnight.id), inventoryBoba(12, 1260, nil, matcha.id), inventoryBoba(11, 1260) }
	for uid = 50, 60 do
		table.insert(stored, inventoryBoba(uid, 1))
	end
	local raw = { pedestals = pedestals, storage = stored, storageCap = 42, tutorialDone = true }
	local function sync()
		hud.update(normalize(raw))
	end
	local function tile(uid: number)
		return query(grid, "Name", "Boba_" .. uid)
	end
	local function payloadIs(actual: any, expected: { [string]: any })
		assert(type(actual) == "table", "inventory requires a table payload")
		for key, value in actual do
			assert(expected[key] == value, "unexpected inventory payload key or value " .. key)
		end
		for key, value in expected do
			assert(actual[key] == value, "missing inventory payload key " .. key)
		end
	end
	local function sent(remote: string, expected: { [string]: any })
		local last = table.remove(requests.inventory)
		assert(
			last and last.remote == remote and #requests.inventory == 0,
			"expected one inventory request to " .. remote
		)
		payloadIs(last.payload, expected)
	end

	local assets = namedInstance(newInstance, services.ReplicatedStorage, "Folder", "Assets")
	local models = namedInstance(newInstance, assets, "Folder", "Bobas")
	local function addModel(boba: any)
		local model = namedInstance(newInstance, models, "Model", boba.assetName)
		namedInstance(newInstance, model, "Part", "Mesh")
		model.Clone = function()
			local clone = newInstance("Model")
			clone.GetBoundingBox = function()
				return roblox.CFrame.new(), roblox.Vector3.new(2, 3, 2)
			end
			return clone
		end
	end
	addModel(matcha)
	sync()
	query(menu, "Text", "Inventory").Activated:Fire()
	assert(root.Visible and not details.Visible, "inventory must open with its grid")
	assert(
		grid.ClassName == "ScrollingFrame" and grid.ScrollingDirection == roblox.Enum.ScrollingDirection.Y,
		"inventory grid must scroll vertically"
	)
	query(content, "Text", "Equipped 2/10")
	query(content, "Text", "Storage 14/42")
	for order, uid in { 40, 30, 11, 12, 14 } do
		assert(tile(uid).LayoutOrder == order, "inventory order must use slots, descending stored income, then uid")
	end
	local placed = tile(40)
	local preview = query(placed, "ClassName", "ViewportFrame")
	query(placed, "Text", matcha.name)
	query(placed, "Text", "Lv 3")
	assert(query(placed, "Text", "Equipped").Visible, "equipped tile needs a marker")
	local fallback = tile(11)
	query(fallback, "Text", milkTea.name)
	assert(
		fallback.BackgroundColor3 == milkTea.color and not fallback:FindFirstChildWhichIsA("ViewportFrame"),
		"missing model needs a rarity-colored name fallback"
	)
	assert(not query(fallback, "Text", "Equipped").Visible, "stored tile must hide equipped marker")

	equipBest.Activated:Fire()
	sent("EquipBest", {})
	assert(not store.Visible, "Store carried Boba must hide when hands are empty")
	store.Activated:Fire()
	assert(#requests.inventory == 0, "hidden Store button must not send")
	raw.carrying = { bobaId = milkTea.id, mutation = "Normal" }
	sync()
	assert(store.Visible and store.Text == "Store carried Boba", "carrying must show Store carried Boba")
	store.Activated:Fire()
	sent("StoreBoba", {})
	assert(store.Visible, "Store carried Boba must wait for StateSync")
	raw.carrying = nil
	sync()
	assert(not store.Visible, "dropping the carried Boba must hide Store carried Boba")
	assert(tile(40) == placed and preview.Parent == placed, "inventory must reuse tiles and previews across syncs")

	placed.Activated:Fire()
	assert(details.Visible, "selecting a tile must show details")
	local outline = query(placed, "ClassName", "UIStroke")
	assert(outline.Color ~= theme.Palette.outline, "selected tile must be highlighted")
	local effect = query(details, "Name", "Effect")
	assert(
		effect.Text == "Effect: Fizzy" and effect.TextColor3 == catalog.getEffect("Fizzy").color,
		"details must show the sent effect in its color"
	)
	query(details, "Text", matcha.rarity)
	query(details, "Text", "Gold")
	query(details, "Text", "Lv 3")
	query(details, "Text", "$4/s")
	query(details, "Text", "Value $120")
	assert(
		math.abs(fill.Size.X.Scale - 20 / 90) < 0.0001,
		"inventory XP must divide progress by progress plus remaining"
	)
	assert(move.Text == "Unequip", "equipped Boba must offer Unequip")
	move.Activated:Fire()
	sent("StoreBoba", { uid = 40 })
	assert(move.Text == "Unequip" and tile(40) == placed, "Unequip must await server state")
	sell.Activated:Fire()
	assert(sell.Text == "Confirm?" and #requests.sells == 0, "inventory sell must not fire on the first tap")
	sell.Activated:Fire()
	assert(#requests.sells == 1, "confirmed equipped sell must send once")
	payloadIs(requests.sells[1], { mode = "slot", slotIndex = 2 })

	local scroll = roblox.Vector2.new(0, 30)
	grid.CanvasPosition = scroll
	addModel(milkTea)
	pedestals[2].level = 25
	raw.activeEvent = "SugarRush"
	sync()
	assert(
		tile(40) == placed and placed:FindFirstChildWhichIsA("ViewportFrame") == preview and tile(11) == fallback,
		"inventory must reuse tiles and previews across syncs"
	)
	assert(
		grid.CanvasPosition == scroll and details.Visible and outline.Color ~= theme.Palette.outline,
		"inventory must keep scroll and selection across syncs"
	)
	query(fallback, "ClassName", "ViewportFrame")
	query(placed, "Text", "Lv 25")
	local progress = query(details, "Name", "Progress")
	query(progress, "Text", "MAX")
	assert(fill.Size.X.Scale == 1, "maxed Boba must show a full XP bar")
	assert(sell.Text == "Sell $240", "inventory sell price must use the event multiplier")
	query(details, "Text", "Value $240")
	raw.activeEvent = nil
	sync()
	assert(sell.Text == "Sell $120", "inventory sell price must refresh when the event ends")

	sell.Activated:Fire()
	local storedTile = tile(12)
	storedTile.Activated:Fire()
	assert(
		sell.Text == "Sell $120" and outline.Color == theme.Palette.outline,
		"changing selection must reset sell confirmation and highlight"
	)
	query(details, "Text", "Effect: None")
	query(details, "Text", "$1.3K/s")
	assert(move.Text == "Equip", "stored Boba must offer Equip when a slot is free")
	move.Activated:Fire()
	sent("EquipBoba", { uid = 12 })
	for slot = 1, 10 do
		if slot ~= 2 and slot ~= 8 then
			table.insert(pedestals, inventoryBoba(100 + slot, 6, slot))
		end
	end
	sync()
	query(content, "Text", "Equipped 10/10")
	assert(
		move.Text == "Swap: " .. milkTea.name,
		"Swap must name the lowest-income equipped Boba, breaking ties by uid"
	)
	move.Activated:Fire()
	sent("SwapBoba", { uid = 12, slotIndex = 8 })

	assert(not unlockSeat.Visible, "unlock button must hide at ten seats")
	unlockSeat.Activated:Fire()
	assert(#requests.inventory == 0, "hidden unlock button must send nothing")
	raw.unlockedSlots = 4
	local fullCafe = table.clone(pedestals)
	raw.pedestals = { pedestals[2], inventoryBoba(21, 4, 1), inventoryBoba(24, 8, 4) }
	sync()
	assert(
		query(content, "Name", "EquippedCount").Text == "Equipped 3/4",
		"equipped count must use the unlocked seat count"
	)
	assert(move.Text == "Equip", "stored Boba must offer Equip with an unlocked seat free")
	table.insert(raw.pedestals, inventoryBoba(23, 9, 3))
	sync()
	assert(move.Text == "Swap: " .. milkTea.name, "full unlocked seats must offer Swap while locked seats remain")
	-- A stale equipped entry in a locked slot must never become a swap target.
	table.insert(raw.pedestals, inventoryBoba(10, 1, 5, midnight.id))
	sync()
	assert(move.Text == "Swap: " .. milkTea.name, "Swap must ignore equipped entries in locked seats")
	move.Activated:Fire()
	sent("SwapBoba", { uid = 12, slotIndex = 1 })
	assert(
		unlockSeat.Visible and unlockSeat.Text == "Unlock seat $1K",
		"unlock button must show the next catalog price"
	)
	unlockSeat.Activated:Fire()
	sent("UnlockSlot", { slotIndex = 5 })
	assert(
		unlockSeat.Text == "Unlock seat $1K" and move.Text == "Swap: " .. milkTea.name,
		"seat unlock must wait for StateSync"
	)
	table.remove(raw.pedestals)
	raw.unlockedSlots = 5
	sync()
	assert(
		unlockSeat.Text == "Unlock seat $5K" and move.Text == "Equip",
		"StateSync must update the next seat price and equip action"
	)
	tile(14).Activated:Fire()
	assert(
		query(details, "Name", "Rarity").TextColor3 == midnight.color:Lerp(roblox.Color3.new(1, 1, 1), 0.45),
		"inventory must lighten Midnight Galaxy rarity text"
	)
	raw.unlockedSlots = 10
	raw.pedestals = fullCafe
	sync()
	storedTile.Activated:Fire()

	sell.Activated:Fire()
	assert(sell.Text == "Confirm?" and #requests.inventory == 0, "stored sell must not fire on the first tap")
	sell.Activated:Fire()
	sent("SellStoredBoba", { uid = 12 })
	assert(tile(12) == storedTile and details.Visible, "selling must await server state")

	local function reopenAfter(closeModal: () -> ())
		sell.Activated:Fire()
		assert(sell.Text == "Confirm?", "sell must be armed before closing")
		closeModal()
		assert(not root.Visible, "inventory must close")
		query(menu, "Text", "Inventory").Activated:Fire()
		assert(root.Visible and sell.Text == "Sell $120", "reopening inventory must have an unarmed sell action")
	end
	reopenAfter(function()
		query(query(body, "Name", "Header"), "Text", "X").Activated:Fire()
	end)
	reopenAfter(function()
		services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	end)
	reopenAfter(function()
		query(menu, "Text", "Index").Activated:Fire()
		assert(query(modals, "Name", "IndexModal").Visible, "Index must replace Inventory")
	end)
	assert(not query(modals, "Name", "IndexModal").Visible, "Inventory must replace Index")
	sell.Activated:Fire()
	table.remove(stored, 2)
	sync()
	assert(
		storedTile.Parent == nil and not details.Visible and tile(40) == placed,
		"selected Boba removal must close details and keep remaining tiles"
	)
	tile(11).Activated:Fire()
	assert(sell.Text == "Sell $120", "Boba removal must reset sell confirmation")

	query(menu, "Text", "Inventory").Activated:Fire()
	stored[2].incomePerSec = 1400
	raw.storageCap = 35
	sync()
	query(content, "Text", "Storage 13/42")
	query(menu, "Text", "Inventory").Activated:Fire()
	query(content, "Text", "Storage 13/35")
	query(details, "Text", "$1.4K/s")
end

local function checkInventoryGeometry(clientSources: Sources, width: number, height: number, inset: number?)
	local hud, gui = startHUD(clientSources, width, height, inset)
	local area = screenAreas(width, height, inset)
	local menu = query(gui, "Name", "MenuArea")
	local modals = query(gui, "Name", "Modals")
	local root = query(modals, "Name", inventoryTitle .. "Modal")
	local body = query(root, "Name", "Body")
	local content = query(body, "Name", "Content")
	local grid = query(content, "Name", "InventoryGrid")
	local details = query(content, "Name", "BobaDetails")
	hud.update(normalize({
		tutorialDone = true,
		carrying = true,
		unlockedSlots = 4,
		pedestals = { inventoryBoba(1, 9, 1) },
		storage = { inventoryBoba(2, 3) },
	}))
	assert(hud.openModal("Inventory"), "HUD must register Inventory")
	syncModalGeometry(gui, area)
	local bounds = rect(body, rect(root, rect(modals, area)))
	assert(contains(area, bounds) and root.BackgroundTransparency == 1, "inventory must fit without a backdrop")
	checkModalGeometry(body, bounds, true, isPhone(area))
	local viewport = rect(content, bounds)
	viewport.width -= content.ScrollBarThickness + 8
	local unlock = query(content, "Name", "UnlockSeat")
	local unlockBounds = rect(unlock, viewport)
	assert(unlock.Visible, "paid seats must have an unlock button at every inventory viewport")
	checkTouchTarget(unlockBounds)
	for _, name in { "EquippedCount", "StorageCount", "EquipBest", "StoreCarried" } do
		assert(
			separate(unlockBounds, rect(query(content, "Name", name), viewport)),
			"unlock must clear the inventory header"
		)
	end
	local cafeBounds = rect(query(content, "Name", "Cafe"), viewport)
	checkTouchTarget(cafeBounds)
	for _, name in { "EquippedCount", "StorageCount", "EquipBest", "UnlockSeat", "StoreCarried" } do
		assert(separate(cafeBounds, rect(query(content, "Name", name), viewport)), "Cafe must clear inventory actions")
	end
	local gridBounds = rect(grid, viewport)
	assert(separate(cafeBounds, gridBounds), "Cafe must clear the inventory grid")
	local gridLayout = query(grid, "ClassName", "UIGridLayout")
	local cellSize = gridLayout.CellSize
	checkTouchTarget({
		width = (gridBounds.width - grid.ScrollBarThickness - 8) * cellSize.X.Scale + cellSize.X.Offset,
		height = cellSize.Y.Offset,
	})
	query(grid, "Name", "Boba_2").Activated:Fire()
	assert(details.Visible, "inventory details must be accessible at every viewport")
	checkModalGeometry(body, bounds, true, isPhone(area))
	if width == 375 then
		assert(not grid.Visible, "narrow inventory details must have their own view")
	end
	local back = query(details, "Text", "Back to inventory")
	assert(back.Visible == not grid.Visible, "inventory Back must appear only in the details-only view")
	local name = query(details, "Name", "BobaName")
	if back.Visible then
		assert(
			name.Position.Y.Offset >= back.Position.Y.Offset + back.Size.Y.Offset,
			"narrow details must leave space for Back"
		)
		back.Activated:Fire()
		assert(grid.Visible and not details.Visible, "Back must restore the inventory grid")
	else
		assert(
			name.Position.Y.Offset == 6
				and query(details, "Name", "Rarity").Position.Y.Offset == 41
				and query(details, "Name", "Progress").Position.Y.Offset == 118
				and query(details, "Name", "Move").Position.Y.Offset == 158,
			"split inventory details must move up into the space left by Back"
		)
	end
	if width == 1280 then
		assert(grid.Visible and details.Visible, "wide inventory must keep the grid beside details")
	end

	query(query(body, "Name", "Header"), "Text", "X").Activated:Fire()
	assert(menu.Visible, "closing Inventory must restore the menu")
end

local function checkModalWidths(clientSources: Sources, width: number, height: number, sideGrid: boolean)
	local hud, gui = startHUD(clientSources, width, height)
	local area = screenAreas(width, height)
	local modals = query(gui, "Name", "Modals")
	local menu = query(gui, "Name", "MenuArea")
	for _, entry in modalWidths do
		assert(hud.openModal(entry[1]), "HUD must open " .. entry[1])
		syncModalGeometry(gui, area)
		local root = query(modals, "Name", entry[2] .. "Modal")
		checkActiveModal(gui, area, root, entry[3], sideGrid)
		if entry[1] == "Codes" then
			local body = query(root, "Name", "Body")
			local content = query(body, "Name", "Content")
			local bounds = rect(body, rect(root, rect(modals, area)))
			checkModalGeometry(body, bounds, width < 900, width < 550 or area.height < 480)
			local window = rect(content, bounds)
			local input = rect(query(content, "Name", "CodeInput"), window)
			local button = rect(query(content, "Text", "Redeem"), window)
			local result = rect(query(content, "Name", "CodeResult"), window)
			assert(
				content.ScrollingEnabled == false
					and contains(window, result)
					and separate(input, button)
					and separate(button, result),
				"Codes must fit its input, button and result without scrolling"
			)
		end
		query(query(query(root, "Name", "Body"), "Name", "Header"), "Text", "X").Activated:Fire()
		assert(menu.Visible and not root.Visible, "closing a modal must restore the menu")
	end
	hud.openModal("Inventory")
	hud.openModal("Codes")
	local codes = query(modals, "Name", "CodesModal")
	syncModalGeometry(gui, area)
	checkActiveModal(gui, area, codes, 340, sideGrid)
	hud.openModal("Inventory")
	local inventory = query(modals, "Name", inventoryTitle .. "Modal")
	query(query(query(inventory, "Name", "Body"), "Name", "Header"), "Text", "X").Activated:Fire()
	assert(menu.Visible and not inventory.Visible, "closing Inventory must restore the menu")
end

local function checkMessageWidths(clientSources: Sources, width: number, height: number, grid: boolean)
	local hud, gui, services = startHUD(clientSources, width, height)
	local area, device, touch = screenAreas(width, height)
	local hudLayer = query(gui, "Name", "HUD")
	local menu = query(gui, "Name", "MenuArea")
	local messages = query(gui, "Name", "Messages")
	local footer = query(hudLayer, "Name", "Footer")
	local stats = query(footer, "Name", "Stats")
	local statsBounds = rect(stats, rect(footer, area))
	local speedBounds = rect(query(stats, "Name", "SpeedRow"), statsBounds)
	hud.update(empty)
	hud.showToast("Boba stored!")
	hud.update(normalize({ isRushHour = true }))
	hud.showEffectReveal("classic_milk_tea", "Fizzy")
	services.advance(0.31)
	assert((rect(menu, area).height > 48) == grid, "viewport must use the expected grid or split row")
	local notices = {
		{ query(hudLayer, "Name", "TutorialBanner"), area.width * 0.86 },
		{ query(messages, "Name", "Toast"), math.min(440, area.width * 0.68) },
		{ query(messages, "Name", "RushHourBanner"), math.min(436, (area.width - 32) / 1.08) },
		{ query(messages, "Name", "EffectReveal"), math.min(500, (area.width - 24) / 1.07) },
	}
	local buttons = menuGeometry(menu, area)
	for _, entry in notices do
		local notice, normalWidth = entry[1], entry[2]
		assert(notice.Visible, "width check requires a visible " .. notice.Name)
		-- Lune has no GUI engine. Resolve the mock's rendered geometry into the absolute properties.
		local rendered = rect(notice, rect(notice.Parent, area))
		notice.AbsoluteSize = roblox.Vector2.new(rendered.width, rendered.height)
		notice.AbsolutePosition = roblox.Vector2.new(rendered.x, rendered.y)
		local bounds = {
			x = notice.AbsolutePosition.X,
			y = notice.AbsolutePosition.Y,
			width = notice.AbsoluteSize.X,
			height = notice.AbsoluteSize.Y,
		}
		assert(bounds.width >= math.min(300, normalWidth) - 0.01, notice.Name .. " must keep a readable width")
		assert(contains(area, bounds), notice.Name .. " must fit inside the HUD safe area")
		assert(separate(statsBounds, bounds) and separate(speedBounds, bounds), notice.Name .. " must clear the stats")
		if touch then
			checkNativeZones(bounds, device, notice.Name)
		end
		for _, button in buttons do
			assert(separate(button, bounds), notice.Name .. " must clear every menu button")
		end
	end
end

local function checkCafeNormalization(clientSources: Sources)
	local read = loadNormalizer(clientSources["init.client.luau"])
	for _, input in
		{
			{},
			{
				secondFloor = "true",
				secondFloorCost = math.huge,
				maxSlot = 19,
				decorationSlots = 4.5,
				decorationBonus = 0 / 0,
				ownedDecorations = { invented = true, tea_plant = 1 },
				displayedDecorations = { "invented", "tea_plant" },
			},
		}
	do
		local state = read(input)
		assert(
			state.secondFloor == false
				and state.secondFloorCost == 10000000
				and state.maxSlot == 10
				and state.decorationSlots == 4
				and state.decorationBonus == 0,
			"missing or bad cafe fields must fall back to safe defaults"
		)
		assert(next(state.ownedDecorations) == nil and #state.displayedDecorations == 0, "drop invalid ownership")
	end
	local state = read({
		secondFloor = true,
		secondFloorCost = 9000000,
		maxSlot = 20,
		unlockedSlots = 20,
		decorationSlots = 8,
		decorationBonus = 0.07,
		ownedDecorations = { tea_plant = true, menu_board = true, pearl_lamp = false, invented = true },
		displayedDecorations = {
			"menu_board",
			"tea_plant",
			"tea_plant",
			"invented",
			true,
			"pearl_lamp",
			wrong = "menu_board",
		},
		pedestals = { inventoryBoba(1, 1, 11), inventoryBoba(2, 1, 20), inventoryBoba(3, 1, 21) },
	})
	assert(
		state.secondFloor
			and state.secondFloorCost == 9000000
			and state.maxSlot == 20
			and state.unlockedSlots == 10
			and state.decorationSlots == 8
			and state.decorationBonus == 0.07,
		"preserve valid cafe fields and the ground seat limit"
	)
	assert(
		state.ownedDecorations.tea_plant and state.ownedDecorations.menu_board and not state.ownedDecorations.invented,
		"ownership must use known decoration ids"
	)
	assert(table.concat(state.displayedDecorations, ",") == "menu_board,tea_plant", "filter displayed decoration ids")
	assert(state.pedestals[11] and state.pedestals[20] and not state.pedestals[21], "keep upper-floor occupancy")
	assert(#state.pedestalBobas == 2 and state.pedestalBobas[2].slot == 20, "keep upper-floor Boba details")
	assert(#state.equippedBobas == 2 and state.equippedBobas[2].slot == 20, "keep upper-floor inventory")
	assert(read({ decorationBonus = 0.6 }).decorationBonus == 0.5, "respect the decoration bonus cap")
end

local function checkCafe(clientSources: Sources, width: number?, height: number?)
	local w, h = width or 1280, height or 720
	local hud, gui, _, _, _, _, requests = startHUD(clientSources, w, h)
	local area = screenAreas(w, h)
	local read = loadNormalizer(clientSources["init.client.luau"])
	local layer = query(gui, "Name", "Modals")
	local inventory = query(layer, "Name", "INVENTORYModal")
	local root = query(layer, "Name", "CAFE UPGRADESModal")
	local body = query(root, "Name", "Body")
	local content = query(body, "Name", "Content")
	local floor = query(content, "Name", "SecondFloor")
	local buy = query(floor, "Name", "BuySecondFloor")
	local status = query(floor, "Name", "FloorStatus")
	local summary = query(content, "Name", "DisplaySummary")
	local plant = query(content, "Name", "tea_plant")
	local menuBoard = query(content, "Name", "menu_board")
	local raw: { [string]: any } = { cash = 200000000, unlockedSlots = 9, secondFloorCost = 12000000 }
	local function sync()
		local state = read(raw)
		hud.update(state)
		return state
	end
	local function send(button: any, remote: string, expected: { [string]: any })
		button.Activated:Fire()
		local call = table.remove(requests.cafe)
		assert(call and call.remote == remote and #requests.cafe == 0, "expected exactly one " .. remote)
		for key, value in call.payload do
			assert(expected[key] == value, "unexpected Cafe payload key or value " .. key)
		end
		for key, value in expected do
			assert(call.payload[key] == value, "missing Cafe payload key or value " .. key)
		end
	end
	sync()
	assert(hud.openModal("Inventory"), "Cafe entry requires Inventory")
	query(query(query(inventory, "Name", "Body"), "Name", "Content"), "Name", "Cafe").Activated:Fire()
	assert(root.Visible and not inventory.Visible and root.BackgroundTransparency == 1, "Cafe must replace Inventory")
	syncModalGeometry(gui, area)
	local bounds = rect(body, rect(root, rect(layer, area)))
	assert(contains(area, bounds), "Cafe must fit within the safe area")
	local viewport = rect(content, bounds)
	local inner = {
		x = viewport.x + 4,
		y = viewport.y + 4,
		width = viewport.width - 8 - content.ScrollBarThickness,
		height = viewport.height - 8,
	}
	assert(content.ScrollingEnabled == (w < h), "only portrait Cafe may scroll")
	local boxes = { rect(floor, inner), rect(summary, inner) }
	for _, decoration in cafeCatalog.Decorations do
		local card = query(content, "Name", decoration.id)
		local cardBounds = rect(card, inner)
		assert(
			query(card, "Name", "DecorationName").Text == decoration.name
				and query(card, "Name", "PriceAndBonus").Text
					== string.format("%s  +%.0f%%", theme.money(decoration.price), decoration.bonus * 100),
			"every decoration must show its catalog name, price and bonus"
		)
		for _, box in boxes do
			assert(separate(box, cardBounds), "Cafe cards must not overlap")
		end
		table.insert(boxes, cardBounds)
	end
	for _, box in boxes do
		assert(box.x >= inner.x and box.x + box.width <= inner.x + inner.width + 0.01, "Cafe must fit horizontally")
		assert(
			w < h or contains(inner, box),
			"landscape Cafe must fit without scrolling "
				.. w
				.. "x"
				.. h
				.. " window "
				.. inner.height
				.. " bottom "
				.. (box.y + box.height - inner.y)
		)
	end
	checkModalGeometry(body, bounds, true, isPhone(area))
	assert(
		buy.Text == "Buy $12M"
			and not buy.Interactable
			and status.Text == "Unlock all " .. tostring(catalog.MaxSlots) .. " ground seats first.",
		"show the ground seat gate"
	)
	buy.Activated:Fire()
	assert(#requests.cafe == 0, "locked floor must never send")
	raw.unlockedSlots = 10
	raw.cash = 11000000
	sync()
	assert(not buy.Interactable and status.Text == "Need $1M more", "show the floor cash shortfall")
	raw.cash = 200000000
	local state = sync()
	assert(buy.Visible and buy.Interactable, "affordable floor must enable buying")
	send(buy, "BuySecondFloor", {})
	assert(state.cash == raw.cash and not state.secondFloor and buy.Visible, "floor purchase must await StateSync")
	raw.cash = 1
	sync()
	local shortfall = query(plant, "Name", "DecorationStatus")
	assert(
		not plant.Interactable
			and shortfall.Text == "Need " .. theme.money(cafeCatalog.Decorations[1].price - raw.cash) .. " more",
		"unaffordable decoration must show the catalog shortfall"
	)
	plant.Activated:Fire()
	assert(#requests.cafe == 0, "unaffordable decoration must never send")
	raw.cash = 200000000
	state = sync()
	send(plant, "BuyDecoration", { decorationId = "tea_plant" })
	assert(
		state.cash == raw.cash
			and next(state.ownedDecorations) == nil
			and query(plant, "Name", "DecorationStatus").Text == "Buy",
		"decoration purchase must await StateSync"
	)
	raw.secondFloor = true
	raw.maxSlot = 20
	raw.decorationSlots = 8
	raw.ownedDecorations = { tea_plant = true }
	state = sync()
	assert(not buy.Visible and not buy.Interactable and status.Text == "Owned", "show the owned floor state")
	buy.Activated:Fire()
	assert(#requests.cafe == 0, "owned floor must never send")
	send(plant, "SetDecorationDisplayed", { decorationId = "tea_plant", displayed = true })
	assert(
		#state.displayedDecorations == 0
			and summary.Text
				== string.format(
					"Displayed 0/8   +0%% income, max +%.0f%%",
					catalog.capDecorationBonus(math.huge) * 100
				),
		"display must await StateSync"
	)
	raw.secondFloor = false
	raw.maxSlot = 10
	raw.decorationSlots = 4
	raw.ownedDecorations =
		{ tea_plant = true, menu_board = true, pearl_lamp = true, matcha_fountain = true, taro_lantern = true }
	raw.displayedDecorations = { "tea_plant", "pearl_lamp", "matcha_fountain", "taro_lantern" }
	raw.decorationBonus = 0.21
	state = sync()
	assert(
		summary.Text
			== string.format("Displayed 4/4   +21%% income, max +%.0f%%", catalog.capDecorationBonus(math.huge) * 100),
		"show displayed count and income bonus"
	)
	assert(
		not menuBoard.Interactable and query(menuBoard, "Name", "DecorationStatus").Text == "Owned / Slots full",
		"show the full slot reason"
	)
	menuBoard.Activated:Fire()
	assert(#requests.cafe == 0 and plant.Interactable, "full slots must block Display and allow Hide")
	send(plant, "SetDecorationDisplayed", { decorationId = "tea_plant", displayed = false })
	assert(
		#state.displayedDecorations == 4 and query(plant, "Name", "DecorationStatus").Text == "Displayed / Hide",
		"hide must await StateSync"
	)
	query(query(body, "Name", "Header"), "Text", "X").Activated:Fire()
	assert(
		not root.Visible and query(gui, "Name", "MenuArea").Visible,
		"Cafe X must close the modal and restore the menu"
	)
	hud.destroy()
end

local function checkCafeCatalogCopy(clientSources: Sources)
	local hud, _, _, newInstance, environment, _, _, modules = startHUD(clientSources, 1280, 720)
	local catalogVariant = table.clone(catalog)
	catalogVariant.MaxSlots = 12
	catalogVariant.capDecorationBonus = function()
		return 0.75
	end
	local cafeCatalogVariant = table.clone(cafeCatalog)
	cafeCatalogVariant.MaxSlots = 27
	cafeCatalogVariant.getDisplayLimit = function(secondFloor: boolean)
		return if secondFloor then 9 else 3
	end
	local variantModules = table.clone(modules)
	variantModules.Catalog = catalogVariant
	variantModules.CafeCatalog = cafeCatalogVariant
	local variantEnvironment = table.clone(environment)
	variantEnvironment.require = function(name: string)
		return assert(variantModules[name], "missing mock module " .. name)
	end
	local modal = luau.load(clientSources["CafeModal.luau"], { environment = variantEnvironment })()
		.create(newInstance("Frame"), {})
	local content = query(query(modal.root, "Name", "Body"), "Name", "Content")
	local status = query(query(content, "Name", "SecondFloor"), "Name", "FloorStatus")
	local summary = query(content, "Name", "DisplaySummary")
	local read = loadNormalizer(clientSources["init.client.luau"], catalogVariant, cafeCatalogVariant)
	local raw = { cash = 200000000, unlockedSlots = 11 }
	modal.update(read(raw))
	assert(status.Text == "Unlock all 12 ground seats first.", "Cafe gate copy must use the catalog ground seat count")
	raw.unlockedSlots = 12
	modal.update(read(raw))
	assert(status.Text == "Adds 15 seats and 6 display slots", "Cafe upgrade copy must use the catalog capacity gains")
	assert(string.find(summary.Text, "max +75%", 1, true), "Cafe summary must use the catalog decoration bonus cap")
	hud.destroy()
end

local function checkMenuFit(
	clientSources: Sources,
	width: number,
	height: number,
	buttonWidth: number,
	buttonHeight: number,
	seventh: boolean?
)
	local hud, gui = startHUD(clientSources, width, height)
	local area = screenAreas(width, height)
	local menu = query(gui, "Name", "MenuArea")
	local footer = rect(query(query(gui, "Name", "HUD"), "Name", "Footer"), area)
	local topBar = { x = area.x, y = 0, width = area.width, height = area.y }
	assert((menu.Size.X.Scale == 0) == (buttonWidth ~= 62), "menu must use the expected grid or split row")
	assert(separate(rect(menu, area), topBar), "menu must clear the top bar")
	for _, bounds in menuGeometry(menu, area, seventh) do
		assert(bounds.width == buttonWidth and bounds.height == buttonHeight, "menu must use the expected button size")
		assert(separate(bounds, footer), "menu must clear the footer")
	end
	hud.destroy()
end

local settingsBinding = 'bindModal("Settings", 6, palette.settings, settings)'
local extraBinding = settingsBinding .. '\n\tbindModal("Extra", 7, palette.settings, settings)'
local function checkExtraMenuButton(clientSources: Sources)
	local changed = table.clone(clientSources)
	local source = changed["HUDController.luau"]
	local start, finish = string.find(source, settingsBinding, 1, true)
	assert(start and finish, "missing settings binding")
	changed["HUDController.luau"] = string.sub(source, 1, start - 1) .. extraBinding .. string.sub(source, finish + 1)
	checkMenuFit(changed, 1280, 720, 108, 45, true)
end

for _, size in
	{
		{ 1280, 720, 108, 45 },
		{ 667, 375, 62, 48 },
		{ 375, 667, 108, 52 },
		{ 812, 375, 62, 48 },
		{ 800, 600, 108, 52 },
		{ 800, 528, 108, 52 },
		{ 850, 495, 108, 52 },
		{ 375, 554, 105, 51 },
	}
do
	checkMenuFit(sources, size[1], size[2], size[3], size[4])
end
checkExtraMenuButton(sources)

checkCafeNormalization(sources)
for _, size in { { 1280, 720 }, { 800, 600 }, { 800, 528 }, { 667, 375 }, { 812, 375 }, { 375, 667 } } do
	checkCafe(sources, size[1], size[2])
end
checkCafeCatalogCopy(sources)

checkInventoryNormalization(sources)
checkInventory(sources)
for _, size in
	{
		{ 1280, 720 },
		{ 667, 375, 36 },
		{ 667, 375, 58 },
		{ 375, 667, 58 },
		{ 812, 375, 58 },
		{ 800, 600 },
		{ 800, 528 },
	}
do
	checkInventoryGeometry(sources, size[1], size[2], size[3])
end
for _, size in { { 800, 600 }, { 800, 528 }, { 850, 640 }, { 700, 560 }, { 812, 598 }, { 600, 528 } } do
	checkMessageWidths(sources, size[1], size[2], true)
	checkModalWidths(sources, size[1], size[2], true)
end
checkMessageWidths(sources, 580, 528, false)
checkModalWidths(sources, 580, 528, false)
checkModalWidths(sources, 1280, 720, true)
for _, size in { { 667, 375 }, { 375, 667 }, { 812, 375 } } do
	checkModalWidths(sources, size[1], size[2], false)
end

checkRebirthNormalization(sources)
checkRebirthPreviewNormalization(sources)
for _, size in { { 1280, 720 }, { 667, 375 }, { 375, 667 }, { 812, 375 }, { 800, 600 }, { 800, 528 } } do
	checkRebirthUI(sources, size[1], size[2])
end
checkRebirthLocks(sources)
checkWeatherNormalization(sources)
checkEventBanner(sources)
checkEventBanner(sources, 812, 375)
checkWeatherLooks(sources)
checkWeatherModals(sources)

checkRotation(sources)
checkCollectSigns(sources)
checkArrowTrail(sources)
checkRushAnimation(sources)
checkNotchedEffectLayout(sources)
checkUrgency(sources, 375, 667, 36, true)
checkUrgency(sources, 375, 667, 58)
checkUrgency(sources, 667, 375)
checkUrgency(sources, 667, 375, 58)
checkUrgency(sources, 812, 375, 48)
checkUrgency(sources, 1280, 720)
checkUrgency(sources, 800, 600)
checkUrgency(sources, 800, 528)
checkIndexNormalization(sources)
checkIndexSets(sources)
checkHUD(sources, 1280, 720)
checkHUD(sources, 667, 375, 36)
checkHUD(sources, 667, 375, 58)
checkHUD(sources, 375, 667)
checkHUD(sources, 375, 667, 58)
checkHUD(sources, 812, 375)
checkHUD(sources, 812, 375, 58)
checkHUD(sources, 800, 600)
checkHUD(sources, 800, 528)
checkBoothModals(sources, 1280, 720)
checkBoothModals(sources, 667, 375)
checkBoothModals(sources, 375, 667)
checkBoothModals(sources, 812, 375)
checkBooths(sources)
checkSoundController(sources)
checkCoinWalls(sources)
checkPressSquish(sources)
checkRemoteBinding(sources)

local function replace(source: string, before: string, after: string): string
	local lo, hi = string.find(source, before, 1, true)
	assert(lo and hi, "negative test input missing " .. before)
	return string.sub(source, 1, lo - 1) .. after .. string.sub(source, hi + 1)
end

local function reject(file: string, before: string, after: string, reason: string, behavior: ((Sources) -> ())?)
	local changed = table.clone(sources)
	changed[file] = replace(changed[file], before, after)
	local ok, failure = pcall(function()
		validate(changed)
		if behavior then
			behavior(changed)
		else
			checkHUD(changed, 375, 667)
		end
	end)
	assert(
		not ok and string.find(tostring(failure), reason, 1, true),
		"expected rejection for " .. reason .. ", got " .. tostring(failure)
	)
	rejected += 1
end

local function checkDefaultDesktopMenu(clientSources: Sources)
	checkMenuFit(clientSources, 1280, 720, 108, 45)
end

reject(
	"UITheme.luau",
	"Theme.MenuButtonWidth = 108",
	"Theme.MenuButtonWidth = 92",
	"grid button width must follow its height scale",
	checkDefaultDesktopMenu
)
reject("HUDController.luau", "math.ceil(#menuButtons / columns)", "3", "menu button height", checkExtraMenuButton)
reject(
	"HUDController.luau",
	"UDim2.fromOffset(if grid then Theme.MenuLeft else 10, menuTop)",
	"UDim2.fromOffset(if grid then Theme.MenuLeft else 10, -12)",
	"menu must clear the top bar",
	checkDefaultDesktopMenu
)
reject(
	"HUDController.luau",
	"UDim2.fromOffset(if grid then Theme.MenuLeft else 10, menuTop)",
	"UDim2.fromOffset(if grid then Theme.MenuLeft else 10, footerTop - 20)",
	"menu must clear the footer",
	checkDefaultDesktopMenu
)
reject(
	"HUDController.luau",
	"heightAt(gridTop)",
	"preferredHeight",
	"menu must use the expected button size",
	function(changed)
		checkMenuFit(changed, 375, 554, 105, 51)
	end
)
reject(
	"init.client.luau",
	"if not seen[id] then",
	"if true then",
	"filter displayed decoration ids",
	checkCafeNormalization
)
reject(
	"init.client.luau",
	"maxSlot == CafeCatalog.MaxSlots",
	"maxSlot ~= nil",
	"missing or bad cafe fields must fall back to safe defaults",
	checkCafeNormalization
)
reject(
	"CafeModal.luau",
	"tostring(Catalog.MaxSlots)",
	'"10"',
	"Cafe gate copy must use the catalog ground seat count",
	checkCafeCatalogCopy
)
reject(
	"CafeModal.luau",
	"CafeCatalog.MaxSlots - Catalog.MaxSlots",
	"10",
	"Cafe upgrade copy must use the catalog capacity gains",
	checkCafeCatalogCopy
)
reject(
	"CafeModal.luau",
	"CafeCatalog.getDisplayLimit(true) - CafeCatalog.getDisplayLimit(false)",
	"4",
	"Cafe upgrade copy must use the catalog capacity gains",
	checkCafeCatalogCopy
)
reject(
	"CafeModal.luau",
	"Catalog.capDecorationBonus(math.huge)",
	"0.5",
	"Cafe summary must use the catalog decoration bonus cap",
	checkCafeCatalogCopy
)
reject(
	"CafeModal.luau",
	'"Need " .. Theme.money(decoration.price - state.cash) .. " more"',
	'"Need more cash"',
	"unaffordable decoration must show the catalog shortfall",
	checkCafe
)
reject(
	"CafeModal.luau",
	"state.unlockedSlots >= Catalog.MaxSlots",
	"state.unlockedSlots >= Catalog.StartingSlots",
	"show the ground seat gate",
	checkCafe
)
reject(
	"CafeModal.luau",
	"displayed = table.find(state.displayedDecorations, decoration.id) == nil",
	"displayed = true",
	"unexpected Cafe payload key or value displayed",
	checkCafe
)
reject(
	"CafeModal.luau",
	'if full then "Owned / Slots full"',
	'if full then "Owned"',
	"show the full slot reason",
	checkCafe
)
reject(
	"CafeModal.luau",
	"requests.requestBuyDecoration({ decorationId = decoration.id })",
	"state.cash -= decoration.price\n\t\t\t\trequests.requestBuyDecoration({ decorationId = decoration.id })",
	"decoration purchase must await StateSync",
	checkCafe
)
reject(
	"CafeModal.luau",
	"local cardHeight = if compact then 46 else 72",
	"local cardHeight = 72",
	"landscape Cafe must fit without scrolling",
	function(changed)
		checkCafe(changed, 812, 375)
	end
)
reject(
	"InventoryModal.luau",
	"local top = if twoRows then",
	"cafe.Position = equipBest.Position\n\t\tlocal top = if twoRows then",
	"Cafe must clear inventory actions",
	function(changed)
		checkInventoryGeometry(changed, 375, 667)
	end
)

reject(
	"TutorialArrows.luau",
	"if snapshot.secondFloor then snapshot.maxSlot else snapshot.unlockedSlots",
	"snapshot.unlockedSlots",
	"second-floor arrows must find an empty upper seat",
	checkArrowTrail
)
reject(
	"RebirthModal.luau",
	"Second floor and decorations",
	"Second floor",
	"Second floor and decorations",
	function(changed)
		checkRebirthUI(changed, 667, 375)
	end
)

for _, regression in
	{
		{ "or seen[uid]\n", "\n", "kept Bobas must filter in server order" },
		{ "else cost == nil or nextTier == nil", "else false", "bad cost must be unavailable" },
	}
do
	reject("init.client.luau", regression[1], regression[2], regression[3], checkRebirthPreviewNormalization)
end
reject(
	"RebirthModal.luau",
	'"You reached max Rebirth!"',
	'"Rebirth preview unavailable."',
	"missing You reached max Rebirth!",
	checkRebirthUI
)
reject("RebirthModal.luau", '"Bobas kept: none"', '"No Bobas"', "missing Bobas kept: none", checkRebirthUI)
reject(
	"RebirthModal.luau",
	"nextTier.tier, nextTier.cashMultiplier",
	"nextTier.tier, 2",
	"missing Rebirth 1 unlocks 2.75x income",
	checkRebirthUI
)
reject(
	"RebirthModal.luau",
	"if snapshot.carrying then",
	"if false then",
	"missing Place or drop the Boba first.",
	checkRebirthUI
)
reject("RebirthModal.luau", "if snapshot.cash < cost then", "if false then", "missing Need $4.9K more", checkRebirthUI)
reject(
	"RebirthModal.luau",
	"content.CanvasSize = UDim2.fromOffset(0, canvasHeight)",
	"content.CanvasSize = UDim2.fromOffset(0, 0)",
	"Rebirth row must fit scrolling canvas",
	checkRebirthUI
)
reject(
	"RebirthModal.luau",
	"content.CanvasSize = UDim2.fromOffset(0, canvasHeight)",
	"content.CanvasSize = UDim2.fromOffset(0, canvasHeight + 100)",
	"Rebirth landscape must not need scrolling",
	function(changed)
		checkRebirthUI(changed, 812, 375)
	end
)
reject(
	"RebirthModal.luau",
	"card.details.Position = if compact then",
	"card.details.Position = if false then",
	"Rebirth row must fit scrolling canvas and its container",
	function(changed)
		checkRebirthUI(changed, 667, 375)
	end
)
reject("RebirthModal.luau", '"Cost: " .. ', '"" .. ', "missing Cost: $5K / $9.9K", checkRebirthUI)
reject("RebirthModal.luau", '"Shoes: " .. ', '"" .. ', "missing Shoes: Comet Kicks", checkRebirthUI)
reject("RebirthModal.luau", 'cash = "Cash"', 'cash = "cash"', "missing Resets", checkRebirthUI)
reject(
	"ShopModal.luau",
	"nextLevel.requiredRebirth > snapshot.rebirthTier",
	"false",
	"missing Rebirth 1",
	checkRebirthLocks
)
reject("GearModal.luau", "shoe.requiredRebirth > snapshot.rebirthTier", "false", "missing Rebirth 1", checkRebirthLocks)

checkWelcomeNormalization(sources)
for _, view in
	{
		{ 1280, 720, 45.9, "45s" },
		{ 667, 375, 900, "15m" },
		{ 375, 667, 8100, "2h 15m" },
		{ 812, 375, 28800, "8h" },
		{ 800, 600, 3600, "1h" },
		{ 800, 528, 0, "0s" },
	}
do
	for _, inset in { 36, 58 } do
		checkWelcomePopup(sources, view[1], view[2], inset, view[3], view[4])
	end
end

local function checkPhoneWelcome(clientSources: Sources)
	checkWelcomePopup(clientSources, 375, 667, 58, 8100, "2h 15m")
end

reject(
	"init.client.luau",
	"secondsAway > 28800",
	"secondsAway > 28801",
	"invalid offline earnings must be dropped",
	checkWelcomeNormalization
)
reject(
	"init.client.luau",
	"welcomeBack.update(snapshot)",
	"",
	"StateSync must update the HUD before showing welcome earnings",
	checkRemoteBinding
)
for _, mutation in
	{
		{ "if received or not offline then", "if not offline then", "welcome time must format elapsed seconds" },
		{ "math.floor(secondsAway)", "0", "welcome time must format elapsed seconds" },
		{ "Theme.money(offline.amount)", "tostring(offline.amount)", "welcome amount must use Theme.money" },
		{ "dismissed = true", "dismissed = false", "Collect must close the welcome popup" },
		{ "dismissed = true", "dismissed = true\n\t\t\tremote:FireServer()", "has an unsupported request receiver" },
		{ "modal.Parent == modals and modal.Visible", "false", "welcome popup must queue behind an open modal" },
		{
			":Connect(layout)\n\t\tend\n\tend\n\tfor _, child",
			":Connect(function() end)\n\t\tend\n\tend\n\tfor _, child",
			"welcome popup must fit the safe area",
		},
		{
			"math.floor((top + limit - height) / 2)",
			"tutorial.AbsolutePosition.Y - origin.Y",
			"welcome popup must clear the tutorial",
		},
		{
			"UDim2.fromOffset(if compact then 96 else textWidth, variant.button)",
			"UDim2.fromOffset(if compact then 96 else textWidth, 40)",
			"touch target must be at least 44px",
		},
		{ "textWidth, timeHeight", "textWidth, 10", "welcome text must fit vertically" },
		{ "panel.Active = true", "panel.Active = false", "welcome panel must sink input" },
		{
			"if portrait then 344 else 360",
			"if portrait then 332 else 360",
			"welcome portrait must use the available space",
		},
		{
			'watch(hud, { "AbsolutePosition", "AbsoluteSize" })',
			'watch(hud, { "AbsolutePosition" })',
			"welcome popup must reflow on resize",
		},
	}
do
	reject("WelcomeBackPopup.luau", mutation[1], mutation[2], mutation[3], checkPhoneWelcome)
end

reject(
	"WelcomeBackPopup.luau",
	"height = if portrait then 204 else 236",
	"height = if portrait then 204 else 224",
	"welcome desktop must use the large panel",
	function(changed)
		checkWelcomePopup(changed, 800, 600, 36, 3600, "1h")
	end
)
reject(
	"WelcomeBackPopup.luau",
	"(menuRight + rightmost) / 2",
	"rightmost",
	"welcome desktop must leave breathing room",
	function(changed)
		checkWelcomePopup(changed, 800, 600, 36, 3600, "1h")
	end
)

reject(
	"WelcomeBackPopup.luau",
	"math.floor((top + limit - height) / 2)",
	"size.Y - height - GAP",
	"welcome popup overlaps the native",
	checkPhoneWelcome
)
reject(
	"WelcomeBackPopup.luau",
	"math.floor((top + limit - height) / 2)",
	"if drop.Visible then drop.AbsolutePosition.Y - origin.Y else math.floor((top + limit - height) / 2)",
	"welcome popup overlaps DropBoba",
	function(changed)
		checkWelcomePopup(changed, 667, 375, 58, 900, "15m")
	end
)

for _, regression in
	{
		{ "markKey(key)", 'mark(key, "Normal")', "Index must normalize the server discovery dictionary" },
		{ "if value == true then", "if value then", "Index must ignore invalid dictionary entries" },
		{ "if value == true then", 'if type(value) == "boolean" then', "Index must ignore invalid dictionary entries" },
		{
			'type(value) == "string" then\n\t\t\ttable.insert(positions',
			"true then\n\t\t\ttable.insert(positions",
			"Index sets must keep strings in a dense ordered array",
		},
		{
			"table.sort(positions)",
			"table.sort(positions, function(a, b) return a > b end)",
			"Index sets must keep strings in a dense ordered array",
		},
		{ "then math.clamp(indexIncomeBonus, 0, 0.5)", "then indexIncomeBonus", "Index bonus must clamp safely" },
		{ " and indexIncomeBonus == indexIncomeBonus", "", "Index bonus must clamp safely" },
	}
do
	reject("init.client.luau", regression[1], regression[2], regression[3], checkIndexNormalization)
end

for _, regression in
	{
		{ '"Index bonus +0%"', '"Index bonus +10%"', "Index must show the starting bonus" },
		{ '"0/%d", #bobas', '"0/%d", 2', "Index denominator must follow the catalog" },
		{ "if completed[set.id] then", "if false then", "Index must show server-completed sets" },
		{ "snapshot.indexIncomeBonus * 100", "#snapshot.completedIndexSets * 10", "Index must show the server bonus" },
		{
			"for _, mutation in Catalog.Mutations do",
			"for _, mutation in { Catalog.Mutations[selected] } do",
			"Index must count any mutation",
		},
		{ "discovered += 1\n\t\t\t\t\t\t\tbreak", "discovered += 1", "Index must count distinct Bobas" },
		{
			"selected = index\n\t\t\tgrid.CanvasPosition",
			'selected = index\n\t\t\tzoneSets[1].status.Text = "0/2"\n\t\t\tgrid.CanvasPosition',
			"Index must count distinct Bobas",
		},
		{
			'search:GetPropertyChangedSignal("Text"):Connect(function()',
			'search:GetPropertyChangedSignal("Text"):Connect(function()\n\t\tzoneSets[1].status.Text = "0/2"',
			"Index must count distinct Bobas",
		},
		{
			"entry.viewport and entry.silhouette ~= silhouette",
			"entry.viewport",
			"Index must reuse unchanged previews",
		},
		{ '"No matches"', '"Cash reward"', "Index copy must only describe collection progress and bonuses" },
		{ "subtitle.Text = mutationId", 'subtitle.Text = "Normal"', "Index header must show the selected mutation" },
	}
do
	reject("IndexModal.luau", regression[1], regression[2], regression[3], checkIndexSets)
end

local function checkPortraitIndexLayout(clientSources: Sources)
	local hud, gui = startHUD(clientSources, 375, 667)
	local area, _, touch = screenAreas(375, 667)
	hud.openModal("Index")
	checkIndexLayout(gui, area, touch, true)
	checkCompletedIndexLayout(hud, gui, area, touch, true)
end

for _, regression in
	{
		{ "then 211 else 102", "then 170 else 102", "Index content must not overlap" },
		{ "zone.name, 15", "zone.name, 11", "Index set text must be at least 14 px" },
		{ "-statusWidth - 18, 1", "-statusWidth - 130, 1", "Index set text exceeds label width for Milk Tea" },
		{
			"if narrow then 124 else 168",
			"if narrow then 124 else 100",
			"Index set text exceeds label height for SET COMPLETE +10%",
		},
		{
			"if narrow then 44 else 26",
			"if narrow then 44 else 40",
			"Index portrait set section must stay within about 200 px",
		},
		{ "column / columns, 2", "column / columns, -10", "Index item must fit the scroll canvas" },
	}
do
	reject("IndexModal.luau", regression[1], regression[2], regression[3], checkPortraitIndexLayout)
end

reject(
	"IndexModal.luau",
	"set.status.Size = UDim2.new(1, -8, 0, 60)",
	"set.status.Size = UDim2.new(1, -8, 0, 36)",
	"Index set text exceeds label height for SET COMPLETE +10%",
	function(changed)
		local hud, gui = startHUD(changed, 1280, 720)
		local area, _, touch = screenAreas(1280, 720)
		hud.openModal("Index")
		checkCompletedIndexLayout(hud, gui, area, touch, false)
	end
)

for _, regression in
	{
		{
			"boba.xp / total",
			"boba.xp / boba.xpToNext",
			"inventory XP must divide progress by progress plus remaining",
		},
		{
			"Theme.money(boba.sellPrice * sellMultiplier)",
			"Theme.money(boba.sellPrice)",
			"inventory sell price must use the event multiplier",
		},
		{ "slotIndex = weakest.slot", "slotIndex = 2", "unexpected inventory payload key or value slotIndex" },
		{
			'string.format("Equipped %d/%d", occupiedUnlocked, seatCount)',
			'string.format("Equipped %d/%d", occupiedUnlocked, 10)',
			"equipped count must use the unlocked seat count",
		},
		{
			"hasFreeSlot = occupiedUnlocked < seatCount",
			"hasFreeSlot = occupiedUnlocked < 10",
			"full unlocked seats must offer Swap while locked seats remain",
		},
		{ "slotIndex = nextSeat", "slotIndex = nextSeat - 1", "unexpected inventory payload key or value slotIndex" },
		{
			"rarity.TextColor3 = info.color:Lerp(Color3.new(1, 1, 1), 0.45)",
			"rarity.TextColor3 = info.color",
			"inventory must lighten Midnight Galaxy rarity text",
		},
		{ "if not sellArmed then", "if false then", "inventory sell must not fire on the first tap" },
		{
			"local function upsert(boba: Theme.OwnedBoba, order: number)",
			"for uid, tile in tiles do tile.button:Destroy(); tiles[uid] = nil end\n\t\tlocal function upsert(boba: Theme.OwnedBoba, order: number)",
			"inventory must reuse tiles and previews across syncs",
		},
		{
			"requests.requestEquipBoba({ uid = uid })",
			"requests.requestEquipBoba({ uid = uid, slotIndex = 1 })",
			"unexpected inventory payload key or value slotIndex",
		},
	}
do
	reject("InventoryModal.luau", regression[1], regression[2], regression[3], checkInventory)
end
reject(
	"init.client.luau",
	"storage = stored,",
	"storage = {},",
	"storage and its cap must survive normalization",
	checkInventoryNormalization
)

for _, mutation in
	{
		{ "HUDController.luau", "else 52", "else 24", "stat box must fit its target text size" },
		{
			"HUDController.luau",
			"stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual\n\treturn label, Theme.fitText",
			"stroke:Destroy()\n\treturn label, Theme.fitText",
			"stat must have a dark contextual stroke",
		},
		{
			"UITheme.luau",
			'assert(button:FindFirstChildWhichIsA("UIGradient")):Destroy()',
			"do end",
			"HUD button must have flat fill without gloss",
		},
		{ "UITheme.luau", "Theme.round(face, 4)", "Theme.round(face, 11)", "HUD button must have 4px corners" },
	}
do
	reject(mutation[1], mutation[2], mutation[3], mutation[4], function(changed)
		checkHUD(changed, 1280, 720)
	end)
end
reject(
	"HUDController.luau",
	"speed.Size = UDim2.new(1, -plusSpace, 1, 0)",
	"speedRow.Size = UDim2.fromOffset(148, speedHeight)\n\tspeed.Size = UDim2.new(1, -((hitSize + 30) / 2 + 12), 1, 0)",
	"stat box must fit its target text size"
)
reject(
	"HUDController.luau",
	"local hitSize = if touch then Theme.MinTouchTarget else 30",
	"local hitSize = if touch then 43 else 30",
	"touch target must be at least 44px"
)

reject(
	"init.client.luau",
	"activeEvent = if event then event.id else nil",
	'activeEvent = rawget(data, "activeEvent")',
	"invalid weather must normalize to nil",
	checkWeatherNormalization
)
reject(
	"init.client.luau",
	'eventRemaining = numberField(data, "eventRemaining") or 0',
	'eventRemaining = rawget(data, "eventRemaining")',
	"invalid weather time must default to zero",
	checkWeatherNormalization
)
reject(
	"HUDController.luau",
	"receivedState and snapshot.activeEvent ~= state.activeEvent",
	"snapshot.activeEvent ~= state.activeEvent",
	"first weather sync must skip the banner and cue",
	checkEventBanner
)
reject(
	"HUDController.luau",
	"receivedState and snapshot.activeEvent ~= state.activeEvent",
	"receivedState",
	"repeated initial weather sync must skip the banner",
	checkEventBanner
)
reject(
	"HUDController.luau",
	"eventPending = EventCatalog.getEvent(state.activeEvent)",
	"eventPending = EventCatalog.getEvent(state.activeEvent) or eventPending",
	"weather ending while queued must cancel the banner",
	checkEventBanner
)
reject(
	"HUDController.luau",
	"rushTitle.TextColor3 = if event then event.color else RUSH_COLOR",
	"rushTitle.TextColor3 = RUSH_COLOR",
	"weather must use the catalog color",
	checkEventBanner
)
reject("HUDController.luau", "deps.playEventStart()", "", "weather transition must play its cue once", checkEventBanner)
reject(
	"HUDController.luau",
	"hideModal()\n\t\tactive = modal",
	"closeModal()\n\t\tactive = modal",
	"switching modals must keep weather queued",
	checkEventBanner
)
reject(
	"WeatherController.luau",
	"destroyed or nextId == activeId",
	"destroyed",
	"same-event sync must preserve weather",
	checkWeatherLooks
)
reject(
	"WeatherController.luau",
	"followCamera = RunService.RenderStepped:Connect(follow)",
	"followCamera = RunService.RenderStepped:Connect(function() end)",
	"weather anchor must follow camera replacement and movement",
	checkWeatherLooks
)
reject(
	"init.client.luau",
	'"rebirthLevel", "rebirthTier", "rebirths", "RebirthTier"',
	'"rebirthTier", "rebirths", "RebirthTier"',
	"server rebirth level must normalize",
	checkRebirthNormalization
)
reject(
	"init.client.luau",
	'"rebirthLevel", "rebirthTier", "rebirths", "RebirthTier"',
	'"rebirthTier", "rebirthLevel", "rebirths", "RebirthTier"',
	"server rebirth level must win over stale aliases",
	checkRebirthNormalization
)
reject(
	"WeatherController.luau",
	"anchor.CFrame = CFrame.new(position + offset)",
	"anchor.CFrame = CFrame.new(position + offset) * camera.CFrame.Rotation",
	"weather anchor must ignore camera rotation",
	checkWeatherLooks
)
reject(
	"WeatherController.luau",
	"rate = 82",
	"rate = 26",
	"weather rate must increase three to five times",
	checkWeatherLooks
)
reject(
	"WeatherController.luau",
	"size = NumberSequence.new(0.55, 1.05)",
	"size = NumberSequence.new(0.22, 0.48)",
	"weather particles must be two to three times bigger",
	checkWeatherLooks
)
reject(
	"WeatherController.luau",
	"direction = Enum.NormalId.Top,\n\tspeed = NumberRange.new(4, 9)",
	"direction = Enum.NormalId.Bottom,\n\tspeed = NumberRange.new(4, 9)",
	"soda fizz must rise below the falling rain",
	checkWeatherLooks
)
reject(
	"WeatherController.luau",
	"anchor.CFrame = CFrame.new(rainbowOrigin())",
	"anchor.CFrame = Workspace.CurrentCamera.CFrame",
	"rainbow must be centered beyond the far runway edge",
	checkWeatherLooks
)
reject(
	"WeatherController.luau",
	"CFrame.new(-span, 3, 0) * CFrame.Angles(0, 0, math.pi / 3)",
	"CFrame.new(-span, 3, 0) * CFrame.Angles(0, 0, -math.pi / 3)",
	"both rainbow handles must bend upward",
	checkWeatherLooks
)
reject(
	"WeatherController.luau",
	"ClockTime = 20.5",
	"ClockTime = 17.8",
	"meteors must shift Lighting to night",
	checkWeatherLooks
)
reject(
	"WeatherController.luau",
	"math.clamp(atmosphere.Density + 0.28, 0.44, 0.58)",
	"0.9",
	"fog must be stronger and capped",
	checkWeatherLooks
)
reject(
	"WeatherController.luau",
	"pulse(0.15,",
	"pulse(0.11,",
	"storm flash must be stronger and gentle",
	checkRemoteBinding
)
reject(
	"WeatherController.luau",
	"if entering then entry.goals else entry.original",
	"entry.goals",
	"weather must tween particle rates toward zero on end",
	checkWeatherLooks
)
reject(
	"WeatherController.luau",
	"if nextId then\n\t\t\t\tclearLook()",
	"if nextId then",
	"event switch must restore originals first",
	checkWeatherLooks
)
reject(
	"WeatherController.luau",
	"effect ~= flash and effect.Enabled",
	"effect.Enabled",
	"weather starting during a storm must keep an independent tint",
	checkWeatherLooks
)
reject(
	"SellModal.luau",
	"pedestalTotal * multiplier",
	"pedestalTotal",
	"Sugar Rush must multiply the summed Sell All price",
	checkWeatherModals
)
reject(
	"ShakerModal.luau",
	"math.min(1, Catalog.getShakeSuccessChance(count) + shakeBonus)",
	"(Catalog.getShakeSuccessChance(count) + shakeBonus)",
	"Shaker bonus must cap the odds at 100 percent",
	checkWeatherModals
)
reject(
	"ShopModal.luau",
	"* EventCatalog.getWalkSpeedMultiplier(snapshot.activeEvent)",
	"",
	"Windy Day must boost the next speed with shoes and carrying",
	checkWeatherModals
)
reject(
	"init.client.luau",
	'message == "A storm zapped a Boba somewhere on the runway!"',
	'string.find(message, "storm zapped", 1, true)',
	"nonmatching toast must not flash",
	checkRemoteBinding
)
reject(
	"init.client.luau",
	'sound.play("RushHourStart")',
	'sound.setEnabled(true)\n\t\tsound.play("RushHourStart")',
	"Sound OFF must mute the weather cue",
	checkRemoteBinding
)

reject("SoundController.luau", 'return "Grab"', "return nil", "expected only Grab to play", checkRemoteBinding)
reject(
	"SoundController.luau",
	'"An Angry Bobarista knocked your Boba loose!"',
	'"An Angry Barista knocked your Boba loose!"',
	"expected only Bonk to play",
	checkRemoteBinding
)
reject("SoundController.luau", 'return "Collect"', 'return "Sell"', "expected only Collect to play", checkRemoteBinding)
reject(
	"SoundController.luau",
	"local COOLDOWN = 0.12",
	"local COOLDOWN = 0",
	"duplicate cue must be debounced",
	checkSoundController
)
reject(
	"SoundController.luau",
	"local MAX_PLAYING = 6",
	"local MAX_PLAYING = 9",
	"up to the concurrency cap",
	checkSoundController
)
reject(
	"SoundController.luau",
	"local MAX_LIFETIME = 15",
	"local MAX_LIFETIME = math.huge",
	"fallback must clean up sounds that never end",
	checkSoundController
)
reject(
	"UITheme.luau",
	"elseif pressed then 0.94",
	"elseif pressed and not UserInputService.TouchEnabled then 0.94",
	"touch and mouse presses must squish",
	checkPressSquish
)
reject(
	"init.client.luau",
	"hud.update(snapshot)",
	"hud.update(snapshot)\n\t\t\thud.pulseCash()",
	"first snapshot must not pop cash",
	checkRemoteBinding
)
reject("init.client.luau", 'remote.Name == "RedeemCode"', 'remote.Name == "Toast"', "missing RedeemCode listener")
for _, regression in
	{
		{ "local CODE_MAX_BYTES = 32", "local CODE_MAX_BYTES = 33", "code input must cap at 32 bytes" },
		{ 'if not code or code == "" then', "if not code then", "empty code must stay local" },
		{ "redeem.Interactable = not waiting", "redeem.Interactable = true", "Redeem must lock until the reply" },
		{ "{ code = code }", "{ code = code, extra = true }", "RedeemCode must send only code" },
		{ "codesMessage.Text = message", 'codesMessage.Text = "Done"', "success must show the server reply" },
		{ "if ok then palette.cash else palette.warning", "palette.cash", "failure must show the server reply" },
		{
			'local reply = if type(payload) == "table" then payload :: { [string]: unknown } else nil',
			'if type(payload) ~= "table" then return end\n\t\t\tlocal reply = payload :: { [string]: unknown }',
			"malformed reply (non-table)",
		},
		{
			'if type(ok) == "boolean" and type(message) == "string" then',
			'if type(message) == "string" then',
			"malformed reply (missing boolean ok)",
		},
		{
			'if type(ok) == "boolean" and type(message) == "string" then',
			'if type(ok) == "boolean" then',
			"malformed reply (missing string message)",
		},
		{
			"elseif active == codes then\n\t\t\t\tsetRedeeming(nil)",
			"",
			"closing Codes must unlock Redeem",
		},
		{
			"hideModal()\n\t\tactive = modal",
			"if active == codes then codesRoot.Visible = false else hideModal() end\n\t\tactive = modal",
			"switching from Codes must unlock Redeem",
		},
		{
			"if generation ~= pendingCode then",
			"if false then",
			"stale reply must leave the newer request in flight",
		},
	}
do
	reject("HUDController.luau", regression[1], regression[2], regression[3], checkRemoteBinding)
end
reject(
	"SoundController.luau",
	"routeSound(sound)",
	"",
	"late sound clones must inherit GameSounds",
	checkSoundController
)
for _, regression in
	{
		{ "routeSound(descendant)", "", "existing place sounds must join GameSounds" },
		{
			"DescendantAdded:Connect(routeSound)",
			"DescendantAdded:Connect(function() end)",
			"later place sounds must join GameSounds",
		},
		{
			'instance:IsA("Sound") and not instance.SoundGroup',
			'instance:IsA("Sound")',
			"sounds already in a group must keep that group",
		},
		{ "local routing:", "while false do end\n\tlocal routing:", "sound routing must not poll" },
		{
			"local routing:",
			"game:GetService('RunService').Heartbeat:Connect(function() end)\n\tlocal routing:",
			"sound routing must not use Heartbeat",
		},
	}
do
	reject("SoundController.luau", regression[1], regression[2], regression[3], checkSoundController)
end
reject(
	"init.client.luau",
	"sound.setEnabled(snapshot.settings.soundEnabled)",
	"",
	"join must apply the saved Sound setting",
	checkRemoteBinding
)

for _, mutation in
	{
		{ "local rushPending = false", "local rushPending = true", "Rush banner must be hidden on join" },
		{
			"receivedState and not snapshot.isRushHour and state.isRushHour",
			"not snapshot.isRushHour and state.isRushHour",
			"Rush banner must skip initial true sync",
		},
		{
			"receivedState and not snapshot.isRushHour and state.isRushHour",
			"receivedState and state.isRushHour",
			"Rush banner must skip true-to-true sync",
		},
		{
			"receivedState and not snapshot.isRushHour and state.isRushHour",
			"receivedState and snapshot.isRushHour and not state.isRushHour",
			"Rush banner must skip true-to-false sync",
		},
		{
			"receivedState and not snapshot.isRushHour and state.isRushHour",
			"false",
			"Rush banner must show on false-to-true sync",
		},
		{ "Color3.fromRGB(255, 200, 40)", "Color3.fromRGB(255, 255, 255)", "Rush text must be gold" },
		{
			"rush.Interactable = false",
			"rush.BackgroundTransparency = 0",
			"Rush banner must pass input through with no box",
		},
		{
			"2X+ MUTATIONS • MORE RARE BOBAS",
			"2X MUTATIONS • MORE RARE BOBAS",
			"missing 2X+ MUTATIONS • MORE RARE BOBAS",
		},
		{ "popIn:Play()", "", "Rush pop must tween above normal scale" },
		{ "tween:Play()", "", "Rush banner must tween both text fades" },
		{ "task.delay(RUSH_FADE_TIME, function()", "task.delay(60, function()", "Rush banner must auto-hide" },
	}
do
	reject("HUDController.luau", mutation[1], mutation[2], mutation[3], checkRushAnimation)
end
reject(
	"HUDController.luau",
	"2X+ MUTATIONS • MORE RARE BOBAS",
	"2X+ MUTATIONS • MORE RARE BOBAS 3X",
	"Rush banner must not contain 3X",
	checkRushAnimation
)
reject(
	"HUDController.luau",
	"2X+ MUTATIONS • MORE RARE BOBAS",
	"3X MUTATIONS • RARE BOBAS 2.5X MORE OFTEN",
	"Rush banner must not contain 3X",
	checkRushAnimation
)
reject(
	"HUDController.luau",
	"2X+ MUTATIONS • MORE RARE BOBAS",
	"2X+ MUTATIONS • RARE BOBAS 2.5X MORE OFTEN",
	"Rush banner must not contain the old subtitle",
	checkRushAnimation
)
for _, mutation in
	{
		{
			"HUDController.luau",
			"local column = (index - 1) % columns",
			"local column = (columns - index) % columns",
			"grid menu geometry or reading order",
		},
		{
			"HUDController.luau",
			"column * (gridButtonWidth + Theme.MenuGap)",
			"column * (gridButtonWidth - Theme.MenuGap)",
			"menu buttons must not overlap",
		},
	}
do
	reject(mutation[1], mutation[2], mutation[3], mutation[4], function(changed)
		checkHUD(changed, 800, 528)
	end)
end
reject(
	"UITheme.luau",
	'local left = if type(gutter) == "number" then gutter else 8',
	"local left = 8",
	"modal body must not overlap a menu button",
	function(changed)
		checkModalWidths(changed, 800, 528, true)
	end
)
reject(
	"HUDController.luau",
	"return math.min(width, rightEdge - left), (left + rightEdge - size.X) / 2",
	"return centeredWidth, 0",
	"must keep a readable width",
	function(changed)
		checkMessageWidths(changed, 800, 600, true)
	end
)
reject("HUDController.luau", "messageTop + 5", "5", "Rush pop must clear RUN!! and the chase badge", checkUrgency)
reject(
	"HUDController.luau",
	"math.min(436, (rushWidth - 8) / RUSH_POP_SCALE)",
	"size.X",
	"Rush pop must fit the HUD safe area",
	function(changed)
		checkUrgency(changed, 812, 375, 48)
	end
)
reject(
	"HUDController.luau",
	"math.ceil(rushHeight * RUSH_POP_SCALE) + 8",
	"0",
	"Rush pop must leave room for tutorial and toast",
	checkUrgency
)
reject(
	"init.client.luau",
	'rawget(data, "isRushHour") == true',
	'not not rawget(data, "isRushHour")',
	"Rush state must normalize to a boolean",
	checkRemoteBinding
)
reject(
	"init.client.luau",
	'and message ~= "Rush Hour has started!"',
	"",
	"Rush start toast must be suppressed on join",
	checkRemoteBinding
)
reject(
	"init.client.luau",
	'message ~= "Rush Hour has started!"',
	'message ~= "Rush Hour has started!" and message ~= "Rush Hour has ended."',
	"HUD must display the Rush end toast",
	checkRemoteBinding
)

reject(
	"HUDController.luau",
	'local stats = layer(footer, "Stats", 1)',
	'local stats = layer(footer, "Stats", 1)\n\tTheme.label(footer, "Rush Hour in 4:00", 17)',
	"footer must not display Rush Hour"
)
reject(
	"HUDController.luau",
	'bindModal("Shop", 1, palette.shop, shop)',
	'bindModal("Shop", 1, palette.shop, speedShop)',
	"Shop button must open the Coming Soon modal"
)
reject(
	"HUDController.luau",
	"shopDismiss.Activated:Connect(closeModal)",
	'Theme.button(shopContent, "Buy", palette.shop, 22)\n\tshopDismiss.Activated:Connect(closeModal)',
	"Shop must only have Close and X buttons"
)
reject(
	"HUDController.luau",
	"shopDismiss.Activated:Connect(closeModal)",
	'Theme.label(shopContent, "R$50", 22)\n\tshopDismiss.Activated:Connect(closeModal)',
	"Shop must have no prices"
)
reject(
	"HUDController.luau",
	"shopDismiss.Activated:Connect(closeModal)",
	'game:GetService("MarketplaceService")\n\tshopDismiss.Activated:Connect(closeModal)',
	"banned text marketplaceservice"
)
reject("HUDController.luau", 'openModal("SpeedShop")', 'openModal("Shop")', "Speed + must open SpeedShop")
reject(
	"HUDController.luau",
	'openModal("SpeedShop")',
	'openModal("SpeedShop")\n\t\tdeps.requestUpgrade()',
	"Speed + must not request an upgrade"
)
reject(
	"BoothPrompts.luau",
	'TreadmillZone = "SpeedShop"',
	'TreadmillZone = "Shop"',
	"existing tagged TreadmillZone must open SpeedShop",
	checkBooths
)
reject(
	"BoothPrompts.luau",
	'GearBooth = "GearShop"',
	'GearBooth = "SpeedShop"',
	"GearBooth without BoothId must open GearShop",
	checkBooths
)
reject(
	"ShopModal.luau",
	"button.Activated:Connect(requestUpgrade)",
	"button.Activated:Connect(function() end)",
	"Upgrade must call requestUpgrade once"
)

reject("BoothPrompts.luau", 'SellBooth = "Sell"', 'SellBooth = "Rebirth"', "must switch SpeedShop to Sell", checkBooths)
reject(
	"BoothPrompts.luau",
	'BobaShakerBooth = "Shaker"',
	'BobaShakerBooth = "Index"',
	"BobaShakerBooth must open Shaker",
	checkBooths
)
reject(
	"HUDController.luau",
	'bindModal("Rebirth", 4, palette.rebirth, rebirth)',
	'bindModal("Rebirth", 4, palette.rebirth, sell)',
	"left-menu Rebirth must open Rebirth",
	checkBooths
)
reject(
	"HUDController.luau",
	'bindModal("Index", 3, palette.index, indexModal)',
	'bindModal("Index", 3, palette.index, shaker)',
	"left-menu Index must open Index",
	checkBooths
)
reject(
	"BoothPrompts.luau",
	"triggeringPlayer ~= deps.localPlayer",
	"false",
	"another player must not open a modal",
	checkBooths
)
reject(
	"BoothPrompts.luau",
	"CollectionService:GetTagged(TAG) do",
	"{} do",
	"existing tagged TreadmillZone must open SpeedShop",
	checkBooths
)
reject(
	"BoothPrompts.luau",
	"GetInstanceAddedSignal(TAG):Connect(bind)",
	"GetInstanceAddedSignal(TAG):Connect(function() end)",
	"must switch SpeedShop to Sell",
	checkBooths
)
reject(
	"BoothPrompts.luau",
	'not prompt:IsA("ProximityPrompt") or bound[prompt]',
	'not prompt:IsA("ProximityPrompt")',
	"tag and fallback must bind the prompt only once",
	checkBooths
)
reject(
	"HUDController.luau",
	"if active == modal then\n\t\t\treturn true",
	"if active == modal then\n\t\t\tcloseModal()\n\t\t\treturn true",
	"retrigger must keep SpeedShop open",
	checkBooths
)

reject("UITheme.luau", "return Theme", '-- "RbXaSsEtId://1"\nreturn Theme', "banned text rbxasset")
reject("UITheme.luau", "return Theme", '-- "rbxasset://textures/test"\nreturn Theme', "banned text rbxasset")
reject("UITheme.luau", "return Theme", '-- "MarketplaceService"\nreturn Theme', "banned text marketplaceservice")
reject("HUDController.luau", 'bindModal("Codes"', 'bindModal("Extras"', 'missing bindModal("Codes"')
reject(
	"HUDController.luau",
	'"Place on an empty pedestal in YOUR CAFE!"',
	'"Return now!"',
	"Place on an empty pedestal in YOUR CAFE!"
)
reject("HUDController.luau", "Enum.KeyCode.Escape", "Enum.KeyCode.Tab", "Enum.KeyCode.Escape")
reject("HUDController.luau", '"Codes"', '"Codes Egg"', "forbidden UI copy egg")
reject("HUDController.luau", '"Codes"', '"Codes \u{8336}"', "contains CJK")
reject("HUDController.luau", "frame.Name = name", 'frame.Name = "CupBody"', "decorative frame CupBody")
reject("TutorialArrows.luau", '"Zone1_MilkTea"', '"Zone1"', "Zone1_MilkTea")
reject("TutorialArrows.luau", "folder:Destroy()", "folder.Parent = nil", "folder:Destroy()")
reject(
	"init.client.luau",
	"events.UpgradeSpeed:FireServer()",
	"events.CreateMoney:FireServer()",
	"unknown remote CreateMoney"
)
reject(
	"init.client.luau",
	"events.UpgradeSpeed:FireServer()",
	"events.CollectCash:FireServer()",
	"disallowed request CollectCash"
)
reject(
	"init.client.luau",
	"events.Rebirth:FireServer()",
	"events.Rebirth:FireServer(1)",
	"unsupported request receiver or arguments"
)
for request in payloadRequests do
	local call = "events." .. request .. ":FireServer(payload)"
	for _, invalid in
		{
			"events." .. request .. ":FireServer(payload, {})",
			"events." .. request .. ":FireServer(1)",
			'events["' .. request .. '"]:FireServer(payload)',
			call .. "\n\t\t\t" .. call,
		}
	do
		reject("init.client.luau", call, invalid, "unsupported request receiver or arguments")
	end
	reject("init.client.luau", call, "events." .. request .. ":FireServer()", "disallowed request " .. request)
	reject("init.client.luau", call, "do end", "missing or duplicate request " .. request)
end

local function checkPortraitBoothModals(clientSources: Sources)
	checkBoothModals(clientSources, 375, 667)
end

for _, regression in
	{
		{
			"effect = if effect then effect.id else nil",
			"effect = nil",
			"normalization must keep valid carried effects",
		},
		{ ", effect = boba.effect", "", "normalization must keep valid pedestal effects" },
		{
			"effect = if effect then effect.id else nil",
			'effect = rawget(entry, "effect")',
			"normalization must drop invalid effects",
		},
	}
do
	reject("init.client.luau", regression[1], regression[2], regression[3], checkEffectNormalization)
end
reject(
	"UITheme.luau",
	"\n\t\t\tor old.effect ~= boba.effect",
	"",
	"pedestal effect changes must be detected",
	checkEffectNormalization
)
reject(
	"SellModal.luau",
	"\n\t\t\t\tor previousCarried.effect ~= carried.effect",
	"",
	"Sell must refresh the held price on an effect-only change",
	checkPortraitBoothModals
)
reject(
	"SellModal.luau",
	"pedestal.mutation, pedestal.effect)",
	"pedestal.mutation)",
	"missing Sell $75",
	checkPortraitBoothModals
)
reject(
	"SellModal.luau",
	"pedestalTotal += price",
	"pedestalTotal += Catalog.getSellPrice(pedestal.bobaId, pedestal.mutation)",
	"missing Sell All Cafe Bobas",
	checkPortraitBoothModals
)
reject(
	"SellModal.luau",
	"effectName.TextColor3 = effect.color",
	"effectName.TextColor3 = palette.tile",
	"Sell row effect must use its catalog color",
	checkPortraitBoothModals
)
reject(
	"ShakerModal.luau",
	"effectName.TextColor3 = effect.color",
	"effectName.TextColor3 = palette.tile",
	"Shaker chip effect must use its catalog color",
	checkPortraitBoothModals
)

for _, regression in
	{
		{ 'remote.Name == "EffectRevealed"', 'remote.Name == "Toast"', "missing EffectRevealed listener" },
		{
			"local boba = normalizeBoba(payload)",
			'local boba = normalizeBoba(payload) or { bobaId = "classic_milk_tea", effect = "Fizzy" }',
			"malformed reveal payload must show nothing",
		},
		{ 'sound.play("ShakeSuccess")', "", "expected only ShakeSuccess to play" },
		{
			'sound.play("ShakeSuccess")',
			'sound.setEnabled(true)\n\t\tsound.play("ShakeSuccess")',
			"Sound OFF must mute the effect reveal cue",
		},
	}
do
	reject("init.client.luau", regression[1], regression[2], regression[3], checkRemoteBinding)
end
for _, regression in
	{
		{ '"%gx cash"', '"%.2fx cash"', "reveal must format the cash multiplier cleanly" },
		{ "effect.color:ToHex()", '"FFFFFF"', "reveal effect name must use its catalog color" },
		{ "revealPop:Play()", "", "reveal must pop above its resting scale" },
		{
			"local REVEAL_HOLD_TIME = 3",
			"local REVEAL_HOLD_TIME = 2.8",
			"reveal must hold opaque for three seconds after settling",
		},
		{
			"TweenService:Create(revealCash, revealFadeInfo, { TextTransparency = 1 })",
			"TweenService:Create(revealCash, revealFadeInfo, { TextTransparency = 0 })",
			"both reveal lines must fade out before advancing the queue",
		},
		{
			"table.insert(revealQueue, { bobaName",
			"if reveal.Visible then return end\n\t\t\t\ttable.insert(revealQueue, { bobaName",
			"queued reveal must display every effect",
		},
		{ "task.cancel(revealTimer)", "", "teardown must cancel reveal timers" },
	}
do
	reject("HUDController.luau", regression[1], regression[2], regression[3], checkRemoteBinding)
end
for _, regression in
	{
		{
			"nextReveal and chaseClearance == 0 and not reveal.Visible",
			"nextReveal and not reveal.Visible",
			"effect reveal must defer during the chase",
		},
		{
			"revealTop += toastHeight + (if compactLandscape then 3 else Theme.MessageGap)",
			"revealTop += 0",
			"effect reveal must clear Toast",
		},
	}
do
	reject("HUDController.luau", regression[1], regression[2], regression[3], checkNotchedEffectLayout)
end

reject(
	"SellModal.luau",
	'requestSell({ mode = "slot", slotIndex = slot })',
	'requestSell({ mode = "slot", slotIndex = 1 })',
	"slot button must sell its pedestal",
	checkPortraitBoothModals
)
reject(
	"SellModal.luau",
	"local pedestalsChanged = not Theme.samePedestalBobas(previousPedestals, pedestals)",
	"local pedestalsChanged = true",
	"identical inventory sync must preserve Sell rows",
	checkPortraitBoothModals
)
reject(
	"ShakerModal.luau",
	"if Theme.samePedestalBobas(previousPedestals, pedestals) then",
	"if Theme.samePedestalBobas(previousPedestals, pedestals) then\n\t\t\tclearSelection()",
	"identical pedestal sync must preserve Shaker selection",
	checkPortraitBoothModals
)
reject(
	"ShakerModal.luau",
	"helper.Visible = not canFuse\n\t\tclearSelection()",
	"helper.Visible = not canFuse",
	"removing selected slots must clear Shaker selection",
	checkPortraitBoothModals
)
reject(
	"UITheme.luau",
	"\n\t\t\tor old.mutation ~= boba.mutation",
	"",
	"Shaker must drop a selected slot that becomes Galaxy",
	checkPortraitBoothModals
)
reject(
	"ShakerModal.luau",
	"if root.Visible and shake.Interactable then",
	"if root.Visible then",
	"disabled SHAKE! must send nothing",
	checkPortraitBoothModals
)
reject(
	"ShakerModal.luau",
	"if selectedBobaId ~= id then",
	"if selectedBobaId == nil then",
	"a different Boba must replace the selection",
	checkPortraitBoothModals
)
reject(
	"ShakerModal.luau",
	"if Catalog.getNextMutation(pedestal.mutation) then",
	"if Catalog.getMutation(pedestal.mutation) then",
	"Shaker must exclude the Galaxy pedestal",
	checkPortraitBoothModals
)
reject("init.client.luau", 'remote.Name == "StateSync"', 'remote.Name == "Toast"', "missing StateSync listener")
reject("ShopModal.luau", "--!strict", "--!nonstrict", "missing --!strict")
reject("IndexModal.luau", '"Diamond"', '"Silver"', 'missing "Diamond"')
reject("UITheme.luau", 'Instance.new("UIStroke")', 'Instance.new("UICorner")', "missing UIStroke")
reject("RebirthModal.luau", "Theme.modal(", "Theme.panel(", "Theme.modal(")
reject("init.client.luau", "initial = normalize(nil)", "initial = {}", "initial = normalize(nil)")
reject("TutorialArrows.luau", "glyph.Rotation = heading", "glyph.Rotation = 0", "glyph.Rotation = heading")
reject(
	"TutorialArrows.luau",
	"bases:FindFirstChild(baseId)",
	'bases:FindFirstChild("Base_1")',
	"assigned baseId must target its CollectZone",
	checkArrows
)
reject(
	"TutorialArrows.luau",
	"base = findOwnedBase(bases, player)",
	'base = findOwnedBase(bases, player) or bases:FindFirstChild("Base_1")',
	"open cafes must never be guessed",
	checkArrows
)
reject(
	"TutorialArrows.luau",
	'{ "CollectZone", "SpawnPoint" }',
	'{ "SpawnPoint", "CollectZone" }',
	"assigned baseId must target its CollectZone",
	checkArrows
)
for _, mutation in
	{
		{
			"if occupied[slot] then",
			"if false then",
			"return must target the nearest empty pedestal in the assigned cafe",
		},
		{
			"local distance = dx * dx + dz * dz",
			"local distance = -(dx * dx + dz * dz)",
			"return must target the nearest empty pedestal in the assigned cafe",
		},
		{
			'local promptPoint = anchor:FindFirstChild("PromptPoint")',
			"local promptPoint = nil",
			"pedestal trail must use the PromptPoint part position",
		},
		{
			"nearestEmptyPedestal(base, characterRoot.Position, occupied, lastSlot)",
			'nearestEmptyPedestal(base.Parent:FindFirstChild("Base_2") or base, characterRoot.Position, occupied, lastSlot)',
			"return must target the nearest empty pedestal in the assigned cafe",
		},
		{
			"or occupancyChanged(occupied, snapshot.pedestals, lastSlot)",
			"",
			"string-keyed occupancy changes must retarget the trail synchronously",
		},
		{
			"nearestEmptyPedestal(base, characterRoot.Position, occupied, lastSlot)",
			"nearestEmptyPedestal(base, characterRoot.Position, occupied, 10)",
			"return arrows must skip locked seats",
		},
		{ 'boba:GetAttribute("ZoneId") == FIRST_ZONE', "false", "grab must target the nearest Zone 1 boba" },
		{
			"inFirstZone == bestInFirstZone and distance < bestDistance",
			"inFirstZone and bestInFirstZone and distance < bestDistance",
			"without Zone 1, target the closest active boba overall",
		},
		{ "return pads, sum / count", "count = 0", "empty ActiveBobas must target the SpawnPads centroid" },
		{
			"baseId = snapshot.baseId\n\t\t\t\t\tresolve()\n\t\t\t\t\tdraw()",
			"baseId = snapshot.baseId\n\t\t\t\t\tif returning then resolve() draw() end",
			"return to grab must synchronously redraw",
		},
		{ "or pickedUp or", "or (pickedUp and anchor == nil) or", "reparented pickup must re-resolve" },
		{
			"pickupFolder = nil\n\t\tif not characterRoot",
			"pickupFolder = Workspace\n\t\tif not characterRoot",
			"valid SpawnPads fallback must not re-resolve every heartbeat",
		},
		{
			"math.min(ARROW_COUNT, math.floor(length / MIN_ARROW_SPACING))",
			"ARROW_COUNT",
			"a 12-stud trail must show two arrows",
		},
		{
			"(index - 0.5) / visibleCount",
			"0.25 + (index - 0.5) / (2 * visibleCount)",
			"visible arrows must be at least 4.5 studs apart",
		},
		{
			"math.floor(length / MIN_ARROW_SPACING)",
			"math.max(1, math.floor(length / MIN_ARROW_SPACING))",
			"a trail shorter than 4.5 studs must hide all arrows",
		},
	}
do
	reject("TutorialArrows.luau", mutation[1], mutation[2], mutation[3], checkArrowTrail)
end
reject(
	"HeistUrgency.luau",
	"position.Z > HeistUrgency.getSafeZoneZ()",
	"position.Z > 0",
	"SafeZoneZ must hide urgency at the boundary",
	checkUrgency
)
reject(
	"HeistUrgency.luau",
	"local function render(dt: number)\n\t\tlocal now",
	'local function render(dt: number)\n\t\tInstance.new("Frame")\n\t\tlocal now',
	"urgency animation creates instances"
)
reject("HeistUrgency.luau", "UDim2.fromScale(1, 0.14)", "UDim2.fromScale(1, 1)", "full-screen urgency backdrop")
reject("HeistUrgency.luau", "edge.Active = false", "edge.Active = true", "urgency edges must let clicks pass through")
for _, mutation in
	{
		{ "target == player.UserId", "target == target", "another player must not see the dash warning" },
		{ "target == player.UserId", 'typeof(target) == "number"', "another player must not see the dash warning" },
		{
			"target == player.UserId",
			"tostring(target) == tostring(player.UserId)",
			"a string UserId must not trigger",
		},
		{ "target == player.UserId", "target == nil or target == player.UserId", "a missing target must not trigger" },
		{ '"DASH! MOVE SIDEWAYS"', '"DASH!"', "late ActiveBaristas must show preloaded windup" },
		{
			'model:GetAttributeChangedSignal("DashTargetUserId"):Connect(refreshDashWarning)',
			'model:GetAttributeChangedSignal("DashTargetUserId"):Connect(function() if dashWarning then refreshDashWarning() end end)',
			"state-first replication must show windup",
		},
		{
			'model:GetAttributeChangedSignal("DashState"):Connect(refreshDashWarning)',
			'model:GetAttributeChangedSignal("DashState"):Connect(function() if dashWarning then refreshDashWarning() end end)',
			"target-first replication must show windup",
		},
		{ "models[model] = nil", "do end", "removing a model must clear its dash warning" },
		{ "priority = 3", "priority = 1", "windup must take priority over burst" },
		{ "not humanoid or humanoid.Health > 0", "true", "death must clear the dash warning" },
		{
			"player.CharacterAdded:Connect(suppressDashWarning)",
			"player.CharacterAdded:Connect(function() end)",
			"CharacterAdded must clear the dash warning",
		},
		{
			"nextClearance += badge.Position.Y.Offset + badge.Size.Y.Offset",
			"nextClearance += if warning then 0 else badge.Position.Y.Offset + badge.Size.Y.Offset",
			"chase clearance must include the forced badge",
		},
	}
do
	reject("HeistUrgency.luau", mutation[1], mutation[2], mutation[3], checkUrgency)
end
for _, mutation in
	{
		{ "UDim2.fromScale(1, 0.14)", "UDim2.fromScale(1, 0.24)", "urgency must use thin outer bands" },
		{ "0.45 - 0.06 * pulse", "0.75 - 0.06 * pulse", "carry must immediately show a strong vignette" },
		{ "0.21 * proximity else 1", "0 * proximity else 1", "urgency must grow within 50 studs" },
		{
			'banner.Name = "RunBanner"',
			'banner.Name = "RunBanner"\n\tbanner.BackgroundTransparency = 0',
			"RunBanner must have a transparent background",
		},
		{
			"bannerStroke.Thickness = (4 + 0.8 * pulse) * strokeScale",
			"banner.BackgroundTransparency = 0",
			"RunBanner must have a transparent background",
		},
		{
			"label.TextColor3 = CHASE_RED",
			"label.TextColor3 = Color3.new(1, 1, 1)",
			"RunBanner must use red text",
		},
		{ "stroke.Parent = label", "stroke.Parent = nil", "missing UIStroke under RunBanner" },
		{
			"bannerStroke.Thickness = (4 + 0.8 * pulse) * strokeScale",
			"bannerStroke.Thickness = 4 * strokeScale",
			"RUN!! text stroke must pulse",
		},
		{
			"badge.Text = string.format",
			"badge.BackgroundTransparency = 0\n\t\t\t\tbadge.Text = string.format",
			"BaristaWarning must have a transparent background",
		},
		{
			"banner.Visible = active",
			"banner.Visible = active and distance < 10",
			"RUN!! and Drop must show immediately",
		},
		{ "WARNING_RANGE = 45", "WARNING_RANGE = 35", "chase badge must round the distance inside 45 studs" },
		{ "1, -rise)", "1, -50)", "Drop must clear the native Backpack bar" },
		{ "drop.Visible = carrying", "drop.Visible = true", "carry end must hide urgency and Drop" },
		{ "now - lastDropAt < DROP_DEBOUNCE", "false", "Drop must debounce double taps" },
		{ "initialFov + 8", "initialFov + 6", "runway carry must immediately add eight FOV" },
		{ "base + 8 + 8 * proximity", "base + 8 + 4 * proximity", "nearest barista must drive the FOV up to +16" },
		{
			"bonkAge < BONK_FLASH_DURATION",
			"active and bonkAge < BONK_FLASH_DURATION",
			"method OFF must preserve the flash without bonk shake",
		},
		{ "BONK_FLASH_DURATION = 0.35", "BONK_FLASH_DURATION = 0.25", "bonk flash must last 0.35 seconds" },
		{ "BONK_FLASH_DURATION = 0.35", "BONK_FLASH_DURATION = 0.5", "bonk flash must hide after 0.35 seconds" },
		{ "shake = 0.45 *", "shake = 0.25 *", "bonk must start with a 0.45-stud punch" },
		{ "if not shakeEnabled then", "if false then", "method OFF must disable proximity shake" },
		{
			'setShakeEnabled(player:GetAttribute("CameraShakeEnabled") ~= false)',
			"setShakeEnabled(true)",
			"attribute OFF must disable proximity shake",
		},
		{
			'message == "An Angry Bobarista knocked your Boba loose!"',
			'message == "An Angry Barista knocked your Boba loose!"',
			"method OFF must preserve the flash without bonk shake",
		},
	}
do
	reject("HeistUrgency.luau", mutation[1], mutation[2], mutation[3], checkUrgency)
end
reject("HeistUrgency.luau", "dropRemote:FireServer()", "dropRemote:FireServer(1)", "DropBoba request with no arguments")
reject(
	"HeistUrgency.luau",
	"UDim2.new(0.5, 0, 0, inset.Y + top)",
	"UDim2.new(0.5, 20, 0, inset.Y + top)",
	"RUN!! must be centered",
	checkUrgency
)
reject(
	"HUDController.luau",
	"local step = buttonWidth + (if portrait then portraitGap else 8)",
	"local step = buttonWidth - 8",
	"menu buttons must not overlap",
	function(changed)
		checkHUD(changed, 667, 375)
	end
)
for _, mutation in
	{
		{ 'bindModal("Inventory", 2, palette.inventory, inventory)', "", "menu button count" },
		{
			'Theme.modal(modalLayer, "Settings", palette.settings, 340, 250)',
			'Theme.modal(modalLayer, "Settings", palette.settings, 340, 250)\n\tsettingsRoot.BackgroundTransparency = 0.4',
			"SettingsModal must be fully transparent",
		},
		{
			"hideModal()\n\t\tactive = modal",
			'if key ~= "Settings" then hideModal() end\n\t\tactive = modal',
			"Settings must replace the open Shop modal",
		},
		{
			"modal.close.Activated:Connect(closeModal)",
			'if label ~= "Settings" then modal.close.Activated:Connect(closeModal) end',
			"X must close Settings",
		},
		{ "if not gameProcessed and", "if active ~= settings and not gameProcessed and", "Escape must close Settings" },
		{
			"if active == modal then\n\t\t\t\tcloseModal()",
			"if active == modal and modal ~= settings then\n\t\t\t\tcloseModal()",
			"re-clicking Settings must close it",
		},
	}
do
	reject("HUDController.luau", mutation[1], mutation[2], mutation[3])
end
reject(
	"init.client.luau",
	"urgency.setShakeEnabled(enabled)",
	"urgency.setShakeEnabled(not enabled)",
	"Settings must update urgency, the local attribute and its displayed state",
	checkRemoteBinding
)
for _, mutation in
	{
		{
			'local settingKeys: { Theme.SettingKey } = { "cameraShake", "gearVisible", "soundEnabled" }',
			'local settingKeys: { Theme.SettingKey } = { "gearVisible", "cameraShake", "soundEnabled" }',
			"Show Gear must be below Camera Shake",
		},
		{ "toggle.Size = UDim2.new(1, 0, 0, 48)", "toggle.Size = UDim2.new(1, 0, 0, 40)", "same 48px button style" },
		{
			"palette.settings, 340, 250)",
			"palette.settings, 340, 156)",
			"all three Settings rows must fit in the scroll window",
		},
	}
do
	reject("HUDController.luau", mutation[1], mutation[2], mutation[3], function(changed)
		checkHUD(changed, 1280, 720)
	end)
end
for _, mutation in
	{
		{
			"deps.requestSetting({ key = key, value = change.value })",
			'deps.requestSetting({ key = key, value = change.value, source = "Settings" })',
			"UpdateSetting must send exactly key and value",
		},
		{
			"deps.requestSetting({ key = key, value = change.value })",
			"deps.requestSetting({ key = key, value = not change.value })",
			"UpdateSetting must send the final value of gearVisible",
		},
		{
			"syncSettings(state.settings)",
			"syncSettings(deps.initial.settings)",
			"joining StateSync must restore both settings",
		},
		{
			"not change.sent or change.value ~= state[key]",
			"not change.sent",
			"a stale StateSync must keep the tapped value",
		},
		{
			"not change.sent or change.value ~= state[key]",
			"change.value ~= state[key]",
			"StateSync must not clear pending settings while queued",
		},
		{
			"pending[key] = nil\n\t\t\tlocalOverrides[key] = nil",
			"localOverrides[key] = nil",
			"a matching StateSync must clear pending settings",
		},
		{
			"SETTING_ECHO_TIMEOUT = 2",
			"SETTING_ECHO_TIMEOUT = 1.9",
			"timeout must start after the queued setting is sent",
		},
		{
			"SETTING_ECHO_TIMEOUT = 2",
			"SETTING_ECHO_TIMEOUT = 3",
			"a rejected setting must resync to the latest StateSync after timeout",
		},
		{
			"SETTING_SEND_INTERVAL = 0.25",
			"SETTING_SEND_INTERVAL = 0.1",
			"UpdateSetting sends must be spaced by 0.25s",
		},
		{
			"pending[key] = { value = value, sent = false }",
			"if not previous or previous.sent then pending[key] = { value = value, sent = false } end",
			"UpdateSetting must send the final value of gearVisible",
		},
		{
			"localOverrides[key] and not deps.hasSettingsRemote()",
			"false",
			"missing UpdateSetting must keep taps local through StateSync",
		},
		{
			"applySetting(key, state[key])",
			'applySetting(key, state[key])\nif key == "gearVisible" and deps.hasSettingsRemote() then deps.requestSetting({ key = key, value = state[key] }) end',
			"applying StateSync must not send UpdateSetting",
		},
	}
do
	reject("HUDController.luau", mutation[1], mutation[2], mutation[3], checkRemoteBinding)
end
reject(
	"init.client.luau",
	"return events.UpdateSetting ~= nil",
	'return Remotes.getRemote("UpdateSetting") ~= nil',
	"UpdateSetting lookup must not yield"
)
reject(
	"init.client.luau",
	'rawget(settings, "gearVisible") ~= false',
	'rawget(settings, "gearVisible") == true',
	"missing or invalid settings default to ON",
	checkRemoteBinding
)
reject(
	"HUDController.luau",
	"UDim2.new(0.5, if phone and not sideGrid then 0 else toastShift, 0, messageTop + toastTop)",
	"UDim2.new(0.5, 0, 0, toastTop)",
	"menu must clear tutorial and toast"
)
reject(
	"IndexModal.luau",
	'string.format("%s collection to 75%%  (%d / %d)", mutationId, progress, milestoneTarget)',
	'mutationId .. " collection"',
	"Index milestone progress"
)
reject("init.client.luau", "events[name] == remote", "false", "Remote instance guard")
reject(
	"UITheme.luau",
	"root.BackgroundTransparency = 1",
	"root.BackgroundTransparency = 0.35",
	shopTitle .. "Modal must be fully transparent"
)
reject("UITheme.luau", "root.Active = false", "root.Active = true", shopTitle .. "Modal must let clicks pass through")
reject(
	"HUDController.luau",
	'local stats = layer(footer, "Stats", 1)',
	'layer(footer, "Hotbar", 1)\n\tlocal stats = layer(footer, "Stats", 1)',
	"contains custom hotbar construction"
)
reject(
	"HUDController.luau",
	'local stats = layer(footer, "Stats", 1)',
	'layer(footer, "Hot" .. "bar", 1)\n\tlocal stats = layer(footer, "Stats", 1)',
	"custom hotbar instance Hotbar"
)
reject(
	"UITheme.luau",
	"root.Parent = parent",
	'root.Parent = parent\n\tlocal scrim = Instance.new("Frame")\n\tscrim.Name = "Scrim"\n'
		.. "\tscrim.Size = UDim2.fromScale(1, 1)\n\tscrim.BackgroundTransparency = 0.35\n\tscrim.Parent = root",
	"full-screen backdrop Scrim"
)
for _, coreGui in { "Backpack", "All" } do
	reject(
		"init.client.luau",
		"local Players",
		'game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.' .. coreGui .. ", false)\nlocal Players",
		"disables CoreGui " .. coreGui
	)
end

reject(
	"ShopModal.luau",
	'local speed = Theme.panel(content, "SpeedUpgrade", palette.tile, 12, 3)',
	'Theme.label(content, "Gear", 24)\n\tlocal speed = Theme.panel(content, "SpeedUpgrade", palette.tile, 12, 3)',
	"SpeedShop must contain no gear content"
)
reject(
	"GearModal.luau",
	'section("Speed Gears", 178 + trapExtraHeight)',
	'Theme.panel(content, "SpeedUpgrade", palette.tile, 12, 3)\n\tsection("Speed Gears", 178 + trapExtraHeight)',
	"GearShop must contain no Speed Upgrade content"
)
reject(
	"GearModal.luau",
	'section("Speed Gears", 178 + trapExtraHeight)',
	'Theme.label(content, "Coming Soon!", 22)\n\tsection("Speed Gears", 178 + trapExtraHeight)',
	"GearShop must contain no Coming Soon"
)
reject(
	"GearModal.luau",
	'section("Speed Gears", 178 + trapExtraHeight)',
	'game:GetService("MarketplaceService")\n\tsection("Speed Gears", 178 + trapExtraHeight)',
	"banned text marketplaceservice"
)
reject(
	"GearModal.luau",
	"requestBuy({ gearId = id })",
	'button.Text = "Equip"\n\t\t\t\trequestBuy({ gearId = id })',
	"gear button must wait for StateSync"
)
reject(
	"GearModal.luau",
	"requestEquip({})",
	"requestEquip({ gearId = id })",
	"gear button must send the exact EquipGear payload"
)
reject(
	"GearModal.luau",
	"latest = snapshot",
	"latest = snapshot\n\t\tcontent.CanvasPosition = Vector2.zero",
	"GearShop sync must preserve scroll"
)
reject(
	"init.client.luau",
	"rawget(rawGear, id) == true",
	'gear.kind == "hit" and rawget(rawGear, id) == true',
	"shoe ownership must survive normalization",
	checkGearNormalization
)
reject(
	"init.client.luau",
	'shoe and shoe.kind == "speed"',
	"shoe",
	"invalid equipped shoe must be rejected",
	checkGearNormalization
)
reject("HUDController.luau", "Theme.formatSpeed(state.walkSpeed)", "tostring(state.walkSpeed)", "missing Speed 13.2")
reject(
	"GearModal.luau",
	"if not root.Visible or not snapshot then",
	"if not snapshot then",
	"hidden GearShop must ignore shoe clicks"
)
reject("GearModal.luau", "math.max(48, Theme.MinTouchTarget)", "40", "touch target must be at least 44px")
reject("ShopModal.luau", "* (if snapshot.carrying then 0.75 else 1)", "* 1", "missing Speed 13.2 → 14.85")
reject(
	"ShopModal.luau",
	"* GearCatalog.getSpeedMultiplier(snapshot.equippedShoe)",
	"* 1",
	"missing Speed 17.6 → 19.8"
)
for _, mutation in
	{
		{ "not snapshot.carrying or deps.isInSafeZone()", "true", "carrying on the runway must hide the tutorial" },
		{
			"and updateTutorial() then",
			"and false then",
			"crossing into the safe zone must show the pedestal tutorial",
		},
		{
			"and updateTutorial() then\n\t\t\tlayout()",
			"and updateTutorial() then",
			"tutorial visibility must update the toast layout",
		},
		{
			"not snapshot.tutorialDone and (not snapshot.carrying",
			"(not snapshot.carrying",
			"the completed tutorial must stay hidden",
		},
		{ 'else "Cross the line and grab a Boba!"', 'else "Grab a Boba!"', "tutorial must show the grab instructions" },
	}
do
	reject("HUDController.luau", mutation[1], mutation[2], mutation[3])
end
reject(
	"init.client.luau",
	'and message ~= "Place your Boba on an empty pedestal at your cafe."',
	"",
	"duplicate pedestal toast must be suppressed",
	checkRemoteBinding
)
reject(
	"init.client.luau",
	"root.Position.Z <= HeistUrgency.getSafeZoneZ()",
	"root.Position.Z < HeistUrgency.getSafeZoneZ()",
	"a root on the shared boundary must be safe",
	checkRemoteBinding
)
reject(
	"HeistUrgency.luau",
	"then 52 elseif phone then 48 else 64",
	"then 48 elseif phone then 48 else 64",
	"RunBanner must use larger text",
	checkUrgency
)
reject(
	"HeistUrgency.luau",
	"then 22 elseif phone then 21 else 24",
	"then 22 elseif phone then 21 else 16",
	"BaristaWarning must use larger text",
	function(changed)
		checkUrgency(changed, 1280, 720)
	end
)
reject(
	"HeistUrgency.luau",
	"then 290 elseif phone then 272 else 336",
	"then 204 elseif phone then 204 else 204",
	"BaristaWarning must use a larger box",
	function(changed)
		checkUrgency(changed, 667, 375)
	end
)
reject(
	"HeistUrgency.luau",
	"label.BorderSizePixel = 0",
	"label.BorderSizePixel = 1",
	"RunBanner must be borderless",
	checkUrgency
)
reject(
	"HeistUrgency.luau",
	"nextClearance += badge.Position.Y.Offset + badge.Size.Y.Offset",
	"nextClearance += 0",
	"tutorial and toast must clear the chase stack",
	function(changed)
		checkUrgency(changed, 667, 375)
	end
)

reject(
	"HeistUrgency.luau",
	"BOBARISTA CHASING! %dm",
	"BARISTA CHASING! %dm",
	"displayed text must use Bobarista",
	checkUrgency
)
reject("HeistUrgency.luau", "local top = 12", "local top = 56", "RUN!! must sit just below the topbar", checkUrgency)
reject(
	"HUDController.luau",
	"then menuTop + menuHeight + portraitMessageGap",
	"then 62",
	"tutorial and toast must clear the chase stack",
	checkUrgency
)
reject(
	"HUDController.luau",
	"UDim2.fromOffset(if grid then Theme.MenuLeft else 10, menuTop)",
	"UDim2.fromOffset(if grid then Theme.MenuLeft else 10, if portrait then 7 else menuTop)",
	"gameplay menu and stats must clear the urgency controls",
	checkUrgency
)
reject(
	"init.client.luau",
	"hud.showToast(displayMessage)",
	"hud.showToast(message)",
	"legacy toast must display Bobarista",
	checkRemoteBinding
)

for _, mutation in
	{
		{
			'local function updateWall()\n\t\tlocal unlocked = zoneIndex(player:GetAttribute("UnlockedZone"), 1)',
			'local function updateWall()\n\t\tlocal unlocked = zoneIndex(player:GetAttribute("UnlockedZone") or 1, 1)',
			"missing UnlockedZone must hide",
		},
		{
			'zoneIndex(wall:GetAttribute("ZoneIndex"), 2)\n\t\tlocked =',
			'zoneIndex(wall:GetAttribute("ZoneIndex") or 2, 2)\n\t\tlocked =',
			"missing ZoneIndex must hide",
		},
		{ "zone > unlocked", "zone < unlocked", "later locked walls must collide" },
		{
			"part.CanCollide = locked and part == barrier",
			"part.CanCollide = false",
			"later locked walls must collide",
		},
		{ "surface.Enabled = locked", "surface.Enabled = false", "locked wall art and signs must show" },
		{ "then transparency else 1", "then 1 else 1", "locked wall art and signs must show" },
		{
			'wall:GetAttributeChangedSignal("UnlockCost"):Connect(updatePrompt)',
			'wall:GetAttributeChangedSignal("UnlockCost"):Connect(function() end)',
			"only the next wall may have a prompt",
		},
		{
			"index > unlocked",
			"index == unlocked + 1",
			"the lowest existing locked gate must get the prompt when the next wall is missing",
		},
		{
			"local added = parent.ChildAdded:Connect(add)",
			"local added = parent.ChildAdded:Connect(function() end)",
			"later locked walls must collide",
		},
		{
			"wall.DescendantAdded:Connect(add)",
			"wall.DescendantAdded:Connect(function() end)",
			"later locked walls must collide",
		},
		{ "tracking:Disconnect()", "-- tracking:Disconnect()", "losing the price must remove the prompt" },
		{ "prompt.RequiresLineOfSight = false", "prompt.RequiresLineOfSight = true", "without line of sight" },
		{ "prompt.HoldDuration = 0.5", "prompt.HoldDuration = 0", "half-second hold" },
		{ "math.clamp(x, -halfSize.X, halfSize.X)", "x", "attachment must follow local X and clamp" },
		{ "-halfSize.Z", "halfSize.Z", "attachment must be on the front face" },
		{ "prompt.ObjectText = Theme.money(cost)", 'prompt.ObjectText = "$0"', "unlock prompt must use Theme.money" },
		{ "zoneIndex = zone", "zoneIndex = lastRequest", "the request must send the next wall's ZoneIndex" },
		{
			"unlockRemote:FireServer({ zoneIndex = zone })",
			"unlockRemote:FireServer({ zoneIndex = zone })\n\t\t\t\t\tclearPrompt()",
			"requests must wait for the server",
		},
		{
			'folder:FindFirstChild("UnlockZone")',
			'folder:WaitForChild("UnlockZone")',
			"UnlockZone lookup must not yield",
		},
	}
do
	reject("CoinWallController.luau", mutation[1], mutation[2], mutation[3], checkCoinWalls)
end

reject(
	"init.client.luau",
	"coinWalls.destroy()",
	"-- coinWalls.destroy()",
	"script teardown must destroy coin walls",
	checkRemoteBinding
)

print(
	string.format(
		"Verified %d client files, snapshot normalization, HUD and modal geometry at 1280x720, 667x375, 375x667, 812x375, 800x600 and 800x528, welcome-back, inventory, booth, arrow, urgency, coin wall and remote behavior, and %d negative cases",
		#files,
		rejected
	)
)
print("ui_check: OK")
