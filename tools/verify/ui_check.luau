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
	"BoothPrompts.luau",
	"RebirthModal.luau",
	"IndexModal.luau",
	"ShopModal.luau",
	"TutorialArrows.luau",
	"HeistUrgency.luau",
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
		assert(definitions[name] == "RemoteEvent", "unknown remote " .. name)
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
			checkEvent(name)
		end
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
		for name in string.gmatch(source, "events%.([%w_]+)%s*:%s*FireServer%s*%(%s*%)") do
			assert(allowedRequests[name], "disallowed request " .. name)
			requests[name] = (requests[name] or 0) + 1
			found += 1
		end
		local _, fireCount = string.gsub(source, "%f[%w_]FireServer%f[^%w_]", "")
		assert(fireCount == found, file .. " has an unsupported request receiver or arguments")
	end
	for request in allowedRequests do
		assert(requests[request] == 1, "missing or duplicate request " .. request)
	end
	local init = sources["init.client.luau"]
	for _, name in { "StateSync", "Toast" } do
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
	for _, modal in { "RebirthModal.luau", "IndexModal.luau", "ShopModal.luau" } do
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
			'"Codes coming soon!"',
			'"Cross the line and grab a Boba!"',
			'"Run back to YOUR BASE!"',
			'"Rush Hour',
			'"Speed 16"',
			'"$0"',
			'"+$0/s"',
			"tutorialDone",
			"Enum.KeyCode.Escape",
			"not gameProcessed",
			"GetServerTimeNow",
			"closeModal()",
			"messageTop + 3",
			"messageTop + toastTop",
		}
	do
		expect(hud, fragment, "HUD")
	end

	local index = sources["IndexModal.luau"]
	for _, mutation in mutations do
		expect(index, '"' .. mutation .. '"', "Index mutation")
	end
	for _, fragment in { "UIGridLayout", "ScrollingFrame", "Collect 75%", "searchBox", "milestoneTarget", '"???"' } do
		expect(index, fragment, "Index")
	end
	expect(index, "math.ceil(0.75 * #Catalog.Bobas)", "Index milestone target")
	expect(index, 'string.format(" Bobas  (%d / %d)", progress, milestoneTarget)', "Index milestone progress")
	expect(theme, '"Search..."', "Search placeholder")

	local rebirth = sources["RebirthModal.luau"]
	for _, fragment in
		{
			'"REBIRTH"',
			"[WARNING]",
			"requiredCash",
			"rebirthRequiredBobas",
			"Theme.progress",
			"math.clamp",
			"canRebirth",
		}
	do
		expect(rebirth, fragment, "Rebirth")
	end
	local shop = sources["ShopModal.luau"]
	for _, fragment in { "Catalog.SpeedLevels", "Theme.Gear", '"Owned"', '"MAX"', "Activated:Connect(requestUpgrade)" } do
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
	local renderStart =
		assert(string.find(urgency, "RunService:BindToRenderStep", 1, true), "missing urgency animation")
	assert(not string.find(urgency, "Instance%.new", renderStart), "urgency animation creates instances")
	assert(not string.find(urgency, "UDim2%.fromScale%s*%(%s*1%s*,%s*1%s*%)"), "full-screen urgency backdrop")
	expect(urgency, "edge.Active = false", "urgency edges must let clicks pass through")

	local init = sources["init.client.luau"]
	expect(init, "Theme.Gear", "Gear normalization")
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
local catalog = luau.load(fs.readFile("src/shared/BobaCatalog.luau"), { environment = { Color3 = roblox.Color3 } })()
local init = sources["init.client.luau"]
local first = assert(string.find(init, "local function matchingField", 1, true), "missing normalizer boundary")
local last = assert(string.find(init, "local events:", first, true), "missing wiring boundary")
local normalize = luau.load(string.sub(init, first, last - 1) .. "\nreturn normalize", {
	environment = { Catalog = catalog, Theme = theme },
})()

local empty = normalize(nil)
assert(
	empty.cash == 0 and empty.cashPerSecond == 0 and empty.speedLevel == 1 and empty.walkSpeed == 16,
	"incorrect default cash or speed"
)
assert(
	empty.rebirthTier == 0 and not empty.tutorialDone and not empty.carrying and empty.tutorialStep == "grab",
	"incorrect tutorial defaults"
)
assert(
	next(empty.index) == nil and empty.baseId == nil and empty.baseIndex == nil and empty.rushHourEndsAt == nil,
	"incorrect optional state defaults"
)
assert(
	empty.ownedGear.BobaStrawBat and empty.ownedGear.TapiocaTrap and empty.rebirthRequiredBobas == nil,
	"incorrect default gear or rebirth requirements"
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
	baseName = "Base_7",
	RushHourEndsAt = 1700000100,
	gear = { "TapiocaTrap", "UnknownGear" },
	rebirthRequiredBobas = { "classic_milk_tea", 1, "unknown", "classic_milk_tea" },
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
assert(
	aliases.baseIndex == 7 and aliases.rushHourEndsAt == 1700000100,
	"base name or absolute rush timer did not resolve"
)
assert(
	aliases.ownedGear.TapiocaTrap and not aliases.ownedGear.BobaStrawBat and aliases.ownedGear.UnknownGear == nil,
	"gear array did not normalize"
)
assert(
	#aliases.rebirthRequiredBobas == 1 and aliases.rebirthRequiredBobas[1] == "classic_milk_tea",
	"required Bobas did not filter and deduplicate"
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
	rushHourRemaining = 45,
	ownedGear = { BobaStrawBat = true, TapiocaTrap = false },
	Index = { "matcha_latte", "taro_pearl:Diamond", "taro_pearl:unknown", "x:y:z", false },
})
assert(
	mixed.cashPerSecond == 20 and mixed.walkSpeed == 22 and mixed.rebirthTier == 1,
	"uppercase numeric aliases did not resolve"
)
assert(
	mixed.baseIndex == 3 and mixed.rushHourRemaining == 45 and mixed.rushHourEndsAt == nil,
	"base fallback or relative rush timer did not resolve"
)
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
assert(
	theme.money(999970) == "$1M" and theme.time(65) == "1:05" and theme.time(-1) == "0:00",
	"rounded cash or countdown formatting was incorrect"
)

local assigned = normalize({ baseId = "Base_2" })
assert(assigned.baseId == "Base_2" and assigned.baseIndex == 2, "baseId must survive normalization")
assert(normalize({ baseId = false, BaseId = "Base_8" }).baseId == "Base_8", "BaseId alias must resolve")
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
	return {
		Connect = function(_, handler)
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
	}
end

local function mockInstances(viewport: Vector2)
	local instances: { any } = {}
	return function(class: string)
		local signals: { [string]: any } = {}
		local attributes: { [string]: any } = {}
		local object: any = {
			ClassName = class,
			Name = class,
			AnchorPoint = roblox.Vector2.zero,
			Position = roblox.UDim2.fromOffset(0, 0),
			Size = roblox.UDim2.fromOffset(0, 0),
			AbsoluteSize = viewport,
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
			SetAttribute = function(_, name, value)
				attributes[name] = value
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
			end,
			FindFirstChild = function(self, name)
				for _, child in self:GetChildren() do
					if child.Name == name then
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
				"Triggered",
				"ChildAdded",
				"ChildRemoved",
				"OnClientEvent",
			}
		do
			object[event] = signal()
		end
		table.insert(instances, object)
		return object
	end
end

local function query(node: any, property: string, value: string): any
	for _, child in node:GetChildren() do
		if child[property] == value then
			return child
		end
	end
	error("missing " .. value .. " under " .. node.Name)
end

local function rect(node: any, parent: any)
	local size = node.Size
	local width, height = parent.width * size.X.Scale + size.X.Offset, parent.height * size.Y.Scale + size.Y.Offset
	for _, child in node:GetChildren() do
		if child.ClassName == "UISizeConstraint" then
			width = math.min(width, child.MaxSize.X)
			height = math.min(height, child.MaxSize.Y)
		end
	end
	return {
		x = parent.x + parent.width * node.Position.X.Scale + node.Position.X.Offset - width * node.AnchorPoint.X,
		y = parent.y + parent.height * node.Position.Y.Scale + node.Position.Y.Offset - height * node.AnchorPoint.Y,
		width = width,
		height = height,
	}
end

local function startHUD(clientSources: Sources, width: number, height: number)
	local viewport = roblox.Vector2.new(width, height)
	local newInstance = mockInstances(viewport)
	local replicated = newInstance("ReplicatedStorage")
	replicated.Shared = { BobaCatalog = "Catalog" }
	local services: { [string]: any } = {
		ReplicatedStorage = replicated,
		TweenService = {
			Create = function()
				return {}
			end,
		},
		UserInputService = { InputBegan = signal() },
		RunService = { Heartbeat = signal() },
	}
	local modules = { Catalog = catalog }
	local environment = table.clone(roblox)
	for key, value in
		{
			game = {
				GetService = function(_, name)
					return services[name]
				end,
			},
			Instance = { new = newInstance },
			require = function(name)
				return assert(modules[name], "missing mock module " .. name)
			end,
			script = {
				Parent = {
					UITheme = "UITheme",
					IndexModal = "IndexModal",
					RebirthModal = "RebirthModal",
					ShopModal = "ShopModal",
				},
			},
			task = { delay = function() end },
			TweenInfo = { new = function() end },
		}
	do
		environment[key] = value
	end
	for _, name in { "UITheme", "IndexModal", "RebirthModal", "ShopModal", "HUDController" } do
		modules[name] = luau.load(clientSources[name .. ".luau"], { environment = environment })()
	end
	local playerGui = newInstance("PlayerGui")
	local hud = modules.HUDController.start({
		playerGui = playerGui,
		initial = empty,
		requestUpgrade = function() end,
		requestRebirth = function() end,
	})
	local gui = query(playerGui, "Name", "BobaHUD")
	return hud, gui, services, newInstance, environment
end

local function checkHUD(clientSources: Sources, width: number, height: number)
	local hud, gui, services = startHUD(clientSources, width, height)
	local area = { x = 0, y = 0, width = width, height = height }
	local menu = query(gui, "Name", "MenuArea")
	local modals = query(gui, "Name", "Modals")
	local messages = query(gui, "Name", "Messages")
	local toast = query(messages, "Name", "Toast")
	local modalBodies: { [any]: boolean } = {}
	for _, title in { "Shop", "Index", "REBIRTH", "Codes" } do
		local root = query(modals, "Name", title .. "Modal")
		assert(root.BackgroundTransparency == 1, root.Name .. " must be fully transparent")
		assert(root.Active ~= true, root.Name .. " must let clicks pass through")
		modalBodies[query(root, "Name", "Body")] = true
	end
	local function checkLayers(parent: any, parentRect: any)
		for _, child in parent:GetChildren() do
			local name = child.Name
			assert(name ~= "Hotbar" and name ~= "Slot1" and name ~= "Slot2", "custom hotbar instance " .. name)
			local childRect = nil
			if parentRect and not modalBodies[child] then
				childRect = rect(child, parentRect)
				local coversScreen = childRect.x <= 0
					and childRect.y <= 0
					and childRect.x + childRect.width >= width
					and childRect.y + childRect.height >= height
				assert(not coversScreen or child.BackgroundTransparency == 1, "full-screen backdrop " .. name)
			end
			checkLayers(child, childRect)
		end
	end
	checkLayers(gui, area)

	local footerNode = query(query(gui, "Name", "HUD"), "Name", "Footer")
	local footer = rect(footerNode, area)
	local statsNode = query(footerNode, "Name", "Stats")
	local stats = rect(statsNode, footer)
	local speedRow = query(statsNode, "Name", "SpeedRow")
	local speedButton = rect(query(speedRow, "Text", "+"), rect(speedRow, stats))
	local rush = rect(query(footerNode, "Text", "Rush Hour --:--"), footer)
	local bandLeft, bandRight = width * 0.3, width * 0.7
	local statsRight = stats.x + stats.width
	assert(stats.x >= 0 and statsRight <= bandLeft, "stats intrude into Backpack band at width " .. width)
	assert(
		speedButton.x >= 0 and speedButton.x + speedButton.width <= bandLeft,
		"speed button intrudes into Backpack band at width " .. width
	)
	assert(
		rush.x >= bandRight and rush.x + rush.width <= width,
		"Rush Hour intrudes into Backpack band at width " .. width
	)
	assert(statsRight <= rush.x, "stats overlap Rush Hour at width " .. width)

	local shopButton = query(menu, "Text", "Shop")
	local shopRoot = query(modals, "Name", "ShopModal")
	local shopHeader = query(query(shopRoot, "Name", "Body"), "Name", "Header")
	shopButton.Activated:Fire()
	assert(shopRoot.Visible, "Shop button must open its modal")
	shopButton.Activated:Fire()
	assert(not shopRoot.Visible, "Shop button must close its open modal")
	shopButton.Activated:Fire()
	query(shopHeader, "Text", "X").Activated:Fire()
	assert(not shopRoot.Visible, "X must close the modal")
	shopButton.Activated:Fire()
	services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	assert(not shopRoot.Visible, "Escape must close the modal")

	query(menu, "Text", "Index").Activated:Fire()
	hud.showToast("Welcome")
	if width < theme.CompactWidth then
		local banner = query(messages, "Name", "TutorialBanner")
		local row = rect(menu, area)
		local bannerRect = rect(banner, area)
		assert(row.y + row.height < bannerRect.y, "compact menu overlaps the tutorial banner")
		assert(bannerRect.y + bannerRect.height < rect(toast, area).y, "compact banner overlaps toast")
		hud.update(normalize({ tutorialDone = true }))
		assert(not banner.Visible and row.y + row.height < rect(toast, area).y, "compact menu overlaps toast")
	end

	local indexBody = query(query(modals, "Name", "IndexModal"), "Name", "Body")
	local indexContent = query(indexBody, "Name", "Content")
	local contentRect = rect(indexContent, rect(indexBody, area))
	local track = query(indexContent, "Name", "Progress")
	local trackRect = rect(track, contentRect)
	local tabBottom = contentRect.y
	for _, mutation in mutations do
		local tab = rect(query(indexContent, "Text", mutation), contentRect)
		assert(
			tab.y >= tabBottom and tab.y + tab.height <= contentRect.y + contentRect.height,
			"Index tabs overlap or overflow"
		)
		assert(tab.x + tab.width < trackRect.x, "Index tabs overlap the milestone bar")
		tabBottom = tab.y + tab.height
	end
	hud.update(normalize({ index = { Gold = { classic_milk_tea = true, matcha_latte = true, taro_pearl = true } } }))
	query(indexContent, "Text", "Gold").Activated:Fire()
	local target = math.ceil(0.75 * #catalog.Bobas)
	query(track, "Text", string.format("Collect 75%% Gold Bobas  (3 / %d)", target))
	local fill = query(track, "Name", "Fill")
	assert(math.abs(fill.Size.X.Scale - 3 / target) < 0.0001, "Index milestone fill disagrees with the count")
	local complete = {}
	for _, boba in catalog.Bobas do
		complete[boba.id] = true
	end
	hud.update(normalize({ index = { Gold = complete } }))
	query(track, "Text", string.format("Collect 75%% Gold Bobas  (%d / %d)", target, target))
	assert(fill.Size.X.Scale == 1, "Index milestone should stay full after completion")

	hud.update(empty)
	query(menu, "Text", "Rebirth").Activated:Fire()
	local body = query(query(modals, "Name", "REBIRTHModal"), "Name", "Body")
	local content = query(body, "Name", "Content")
	local available = rect(content, rect(body, area))
	local cta = query(content, "Text", "Rebirth")
	local progress = rect(query(content, "Name", "Progress"), available)
	local gap = rect(cta, available).y - (progress.y + progress.height)
	local row = query(content, "Name", "RequiredBobas")
	assert(not row.Visible and gap > 0 and gap <= 12, "Rebirth cash-only spacing")
	assert(not cta.Interactable, "Rebirth must start disabled with zero cash")
	local requiredCash = catalog.getRebirthTier(1).requiredCash
	hud.update(normalize({ cash = requiredCash }))
	assert(cta.Interactable, "Rebirth should enable once the cash requirement is met")
	hud.update(normalize({ cash = requiredCash, rebirthRequiredBobas = { "classic_milk_tea" } }))
	available = rect(content, rect(body, area))
	local rowRect = rect(row, available)
	assert(row.Visible and rowRect.y + rowRect.height < rect(cta, available).y, "Rebirth row overlaps the CTA")
	assert(not cta.Interactable, "Rebirth must stay disabled while required Bobas are missing")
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
	expectModal("ShopModal", "existing tagged TreadmillZone must open Shop")
	treadmill.Triggered:Fire(player)
	expectModal("ShopModal", "retrigger must keep Shop open")
	assert(hud.openModal("Unknown") == false, "unknown modal key must return false")
	expectModal("ShopModal", "unknown modal key must preserve the active modal")
	assert(
		query(menu, "ClassName", "UIListLayout").FillDirection == roblox.Enum.FillDirection.Horizontal,
		"booth opening must use the compact layout"
	)

	local sell = named("ProximityPrompt", "BoothPrompt", workspace)
	sell:SetAttribute("BoothId", "SellBooth")
	tags[sell] = true
	added:Fire(sell)
	sell.Triggered:Fire(player)
	expectModal("REBIRTHModal", "streamed tagged SellBooth must switch Shop to Rebirth")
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
	expectModal("IndexModal", "late untagged BobaShakerBooth must fall back to its model name")
	assert(not badge.Visible, "booth opening must clear the Index badge")

	local gearAnchor = named("Part", "PromptAnchor", named("Model", "GearBooth", booths))
	local gear = named("ProximityPrompt", "BoothPrompt", nil)
	tags[gear] = true
	stream(gear, gearAnchor)
	added:Fire(gear)
	local before = opened
	gear.Triggered:Fire(player)
	expectModal("ShopModal", "GearBooth without BoothId must open Shop")
	assert(opened == before + 1, "tag and fallback must bind the prompt only once")
	tags[gear] = nil
	removed:Fire(gear)
	assert(gear.Triggered:count() == 1, "tag removal must keep one valid fallback binding")
	closeModal()
	gear.Triggered:Fire(player)
	expectModal("ShopModal", "prompt must still open through fallback after tag removal")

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
	expectModal("IndexModal", "existing untagged booth prompt must be scanned at boot")
	listener.destroy()
end

local function checkUrgency(clientSources: Sources)
	local _, hudGui, services, newInstance, environment = startHUD(clientSources, 375, 667)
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
	local line = child("BasePart", "SafeZoneLine", safeZone)
	local vector = roblox.Vector3.new
	line.Position = vector(0, 0, -4)
	line:SetAttribute("SafeZoneZ", 10)
	local character = newInstance("Model")
	local root = child("BasePart", "HumanoidRootPart", character)
	root.Position = vector(0, 0, 11)
	local pose = roblox.CFrame.new(1, 2, 3)
	local camera = { FieldOfView = 70, CFrame = pose }
	workspace.CurrentCamera = camera
	services.Workspace = workspace
	services.Players = {
		LocalPlayer = {
			Character = character,
			WaitForChild = function()
				return playerGui
			end,
		},
	}
	services.GuiService = {
		GetGuiInset = function()
			return roblox.Vector2.new(0, 36)
		end,
	}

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
	local urgency = urgencyModule.start()
	local gui = query(playerGui, "Name", "HeistUrgency")
	gui.Destroy = function(self)
		self.Parent = nil
	end
	local warning = query(gui, "Name", "BaristaWarning")
	local edge = query(gui, "Name", "UrgencyEdgeTop")
	assert(not gui.ResetOnSpawn and not warning.Visible, "urgency must persist across respawns and start hidden")
	assert(warning.Text == "BARISTA INCOMING! RUN!", "incorrect warning copy")
	assert(query(warning, "ClassName", "UIStroke").Thickness >= 3, "warning needs a thick outline")

	local frameCount = 0
	local viewport = { x = 0, y = 0, width = 375, height = 667 }
	for _, item in gui:GetChildren() do
		if item.ClassName == "Frame" then
			frameCount += 1
			local bounds = rect(item, viewport)
			local horizontal = bounds.width == viewport.width
				and bounds.height >= 0.08 * viewport.height
				and bounds.height <= 0.12 * viewport.height
				and (bounds.y == 0 or math.abs(bounds.y + bounds.height - viewport.height) < 0.01)
			local vertical = bounds.height == viewport.height
				and bounds.width >= 0.08 * viewport.width
				and bounds.width <= 0.12 * viewport.width
				and (bounds.x == 0 or math.abs(bounds.x + bounds.width - viewport.width) < 0.01)
			assert(horizontal or vertical, "urgency frame must be an outer band")
			assert(item.Active == false and not item.Visible, "urgency edges must start hidden and pass clicks through")
			local fade = query(item, "ClassName", "UIGradient").Transparency.Keypoints
			assert(fade[1].Value == 0 and fade[#fade].Value == 1, "edge must fade to full transparency")
		end
	end
	assert(frameCount == 4, "urgency must have four edges")

	local function step(dt: number)
		assert(render, "urgency must bind a frame callback")(dt)
	end
	local function carry(value: boolean)
		urgency.update(normalize({ carrying = value }))
	end
	local baristaBonk = "An Angry Barista knocked your Boba loose!"
	local batBonk = "A straw bat knocked your Boba loose!"
	urgency.onToast(baristaBonk, "warning")
	step(1)
	assert(not edge.Visible and camera.FieldOfView == 70 and camera.CFrame == pose, "urgency requires a carry")

	carry(true)
	step(1)
	assert(edge.Visible and math.abs(camera.FieldOfView - 76) < 0.01, "runway carry must ramp FOV by six")
	assert(not warning.Visible and camera.CFrame == pose, "missing baristas must not warn or shake")
	local farTransparency = edge.BackgroundTransparency

	local runtime = child("Folder", "Runtime", workspace)
	local baristas = child("Folder", "ActiveBaristas", runtime)
	local part = child("BasePart", "BaristaPart", baristas)
	part.Position = root.Position + vector(44, 0, 0)
	step(1)
	assert(camera.FieldOfView > 76 and edge.BackgroundTransparency < farTransparency, "urgency grows inside 45 studs")
	assert(not warning.Visible and camera.CFrame == pose, "44 studs must not warn or shake")
	part.Position = root.Position + vector(36, 0, 0)
	step(1)
	assert(not warning.Visible and camera.CFrame == pose, "warning must stay hidden outside 35 studs")
	part.Position = root.Position + vector(26, 0, 0)
	step(1)
	assert(
		warning.Visible and camera.CFrame == pose,
		"warning must show inside 35 studs and shake stays off outside 25"
	)
	part.Position = root.Position + vector(24, 0, 0)
	step(1)
	assert(camera.CFrame ~= pose, "micro-shake starts inside 25 studs")
	local warningBounds = rect(warning, viewport)
	assert(
		warningBounds.x >= theme.MenuGutter and warningBounds.y > 36 + theme.CompactMenuHeight + theme.BannerHeight,
		"warning must clear the tutorial banner and menu"
	)

	local model = child("Model", "BaristaModel", baristas)
	model.GetPivot = function()
		return roblox.CFrame.new(root.Position + vector(5, 0, 0))
	end
	now = 0.03
	step(1)
	assert(
		camera.CFrame ~= pose and camera.FieldOfView > 81 and camera.FieldOfView <= 82,
		"nearest barista must drive shake and FOV"
	)
	local shaken = camera.CFrame
	step(1)
	assert(camera.CFrame == shaken, "repeated frame offsets must not accumulate")

	root.Position = vector(0, 0, 10)
	step(0.05)
	assert(
		not warning.Visible and not edge.Visible and edge.BackgroundTransparency == 1 and camera.CFrame == pose,
		"SafeZoneZ must hide urgency at the boundary"
	)
	assert(camera.FieldOfView > 70 and camera.FieldOfView < 81, "crossing the boundary must ease FOV back")
	root.Position = vector(0, 0, 11)
	step(1)
	assert(camera.FieldOfView <= 82, "reentering mid-restore must reuse the captured FOV")

	local replacementPose = roblox.CFrame.new(4, 5, 6)
	local replacement = { FieldOfView = 60, CFrame = replacementPose }
	workspace.CurrentCamera = replacement
	step(1)
	assert(camera.FieldOfView == 70 and camera.CFrame == pose, "replacing a camera must restore the old one")
	assert(
		replacement.FieldOfView > 71 and replacement.FieldOfView <= 72,
		"replacement camera must capture its own FOV"
	)

	carry(false)
	urgency.onToast("You dropped your Boba.", nil)
	urgency.onToast("You dropped your Boba when you fell.", "warning")
	step(0.05)
	assert(
		not warning.Visible and not edge.Visible and replacement.CFrame == replacementPose,
		"cleared carry must hide urgency and drop or death must not shake"
	)
	assert(replacement.FieldOfView > 60 and replacement.FieldOfView < 71, "cleared carry must ease FOV back")
	urgency.onToast(baristaBonk, "warning")
	step(0.05)
	assert(replacement.CFrame ~= replacementPose and not edge.Visible, "bonk must punch after carrying clears")
	now += 0.41
	step(1)
	assert(replacement.CFrame == replacementPose and replacement.FieldOfView == 60, "bonk and FOV must settle")
	replacement.FieldOfView = 65
	step(1)
	assert(replacement.FieldOfView == 65, "restored FOV must stop receiving writes")

	carry(true)
	urgency.onToast(batBonk, "warning")
	carry(false)
	step(0.05)
	assert(replacement.CFrame ~= replacementPose, "bat bonk must punch if its toast arrives first")
	now += 1
	urgency.onToast(batBonk, "warning")
	step(1)
	assert(replacement.CFrame == replacementPose, "stale carry must not trigger a punch")

	carry(true)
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
	assert(edge.Visible, "positive Z must activate when the boundary defaults to zero")
	urgency.destroy()
	assert(render == nil and gui.Parent == nil, "destroy must unbind animation and remove the GUI")
	assert(replacement.FieldOfView == 65 and replacement.CFrame == replacementPose, "destroy must restore the camera")
end

local function checkRemoteBinding()
	local newInstance = mockInstances(roblox.Vector2.zero)
	local replicated = newInstance("ReplicatedStorage")
	local folder = newInstance("Folder")
	folder.Name = "Remotes"
	local stateSync = newInstance("RemoteEvent")
	stateSync.Name = "StateSync"
	stateSync.Parent = folder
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
	local player = { WaitForChild = function() end }
	local function openModal()
		return true
	end
	local wiring = luau.load(string.sub(init, last), {
		environment = {
			normalize = normalize,
			Players = { LocalPlayer = player },
			ReplicatedStorage = replicated,
			Remotes = { Definitions = definitions },
			HUDController = {
				start = function()
					return {
						openModal = openModal,
						update = function(snapshot)
							stateUpdates += 1
							lastCash = snapshot.cash
						end,
						showToast = function()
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
				start = function()
					return {
						update = function()
							urgencyUpdates += 1
						end,
						onToast = function(message, kind)
							lastUrgencyToast, lastUrgencyKind = message, kind
						end,
						destroy = function()
							urgencyStops += 1
						end,
					}
				end,
			},
			script = clientScript,
			print = function() end,
		},
	})
	wiring()
	assert(boothStarts == 1, "client startup must bind booth prompts")
	folder.Parent = replicated
	replicated.ChildAdded:Fire(folder)
	folder.ChildAdded:Fire(stateSync)
	replicated.ChildAdded:Fire(folder)
	stateSync.OnClientEvent:Fire({ cash = 123 })
	assert(
		stateUpdates == 1 and arrowUpdates == 1 and urgencyUpdates == 1 and lastCash == 123,
		"late folder must listen once and normalize"
	)

	local newStateSync = newInstance("RemoteEvent")
	newStateSync.Name = "StateSync"
	newStateSync.Parent = folder
	folder.ChildAdded:Fire(newStateSync)
	stateSync.Parent = nil
	folder.ChildRemoved:Fire(stateSync)
	stateSync.OnClientEvent:Fire({ Cash = 999 })
	newStateSync.OnClientEvent:Fire({ Cash = 456 })
	assert(
		stateUpdates == 2 and arrowUpdates == 2 and urgencyUpdates == 2 and lastCash == 456,
		"re-created StateSync must replace the listener"
	)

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
	assert(stateUpdates == 2 and toasts == 2, "replacement folder must remove old listeners and receive events")
	clientScript.Destroying:Fire()
	assert(boothStops == 1 and urgencyStops == 1, "script teardown must destroy booths and urgency")
	toast.OnClientEvent:Fire("Welcome")
	assert(toasts == 2, "script teardown must disconnect remote listeners")
end

checkArrows(sources)
checkUrgency(sources)
checkHUD(sources, 1280, 720)
checkHUD(sources, 667, 375)
checkHUD(sources, 375, 667)
checkBooths(sources)
checkRemoteBinding()

local function replace(source: string, before: string, after: string): string
	local lo, hi = string.find(source, before, 1, true)
	assert(lo and hi, "negative test input missing " .. before)
	return string.sub(source, 1, lo - 1) .. after .. string.sub(source, hi + 1)
end

local rejected = 0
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

reject("BoothPrompts.luau", 'SellBooth = "Rebirth"', 'SellBooth = "Shop"', "must switch Shop to Rebirth", checkBooths)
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
	"existing tagged TreadmillZone must open Shop",
	checkBooths
)
reject(
	"BoothPrompts.luau",
	"GetInstanceAddedSignal(TAG):Connect(bind)",
	"GetInstanceAddedSignal(TAG):Connect(function() end)",
	"must switch Shop to Rebirth",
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
	"retrigger must keep Shop open",
	checkBooths
)

reject("UITheme.luau", "return Theme", '-- "RbXaSsEtId://1"\nreturn Theme', "banned text rbxasset")
reject("UITheme.luau", "return Theme", '-- "rbxasset://textures/test"\nreturn Theme', "banned text rbxasset")
reject("UITheme.luau", "return Theme", '-- "MarketplaceService"\nreturn Theme', "banned text marketplaceservice")
reject("HUDController.luau", 'bindModal("Codes"', 'bindModal("Extras"', 'missing bindModal("Codes"')
reject("HUDController.luau", '"Run back to YOUR BASE!"', '"Return now!"', "Run back to YOUR BASE!")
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
reject("init.client.luau", 'remote.Name == "StateSync"', 'remote.Name == "Toast"', "missing StateSync listener")
reject("ShopModal.luau", "--!strict", "--!nonstrict", "missing --!strict")
reject("IndexModal.luau", '"Collect 75% "', '"Collect 50% "', "Collect 75%")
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
reject(
	"HeistUrgency.luau",
	"position.Z > getSafeZoneZ()",
	"position.Z > 0",
	"SafeZoneZ must hide urgency at the boundary",
	checkUrgency
)
reject(
	"HeistUrgency.luau",
	"function(dt)\n\t\tlocal now",
	'function(dt)\n\t\tInstance.new("Frame")\n\t\tlocal now',
	"urgency animation creates instances"
)
reject("HeistUrgency.luau", "UDim2.fromScale(1, 0.1)", "UDim2.fromScale(1, 1)", "full-screen urgency backdrop")
reject(
	"HeistUrgency.luau",
	'message == "An Angry Barista knocked your Boba loose!"',
	'message == "You dropped your Boba."',
	"drop or death must not shake",
	checkUrgency
)
reject("HUDController.luau", "messageTop + toastTop", "toastTop", "messageTop + toastTop")
reject(
	"IndexModal.luau",
	'string.format(" Bobas  (%d / %d)", progress, milestoneTarget)',
	'" Bobas"',
	"Index milestone progress"
)
reject("init.client.luau", "events[name] == remote", "false", "Remote instance guard")
reject(
	"UITheme.luau",
	"root.BackgroundTransparency = 1",
	"root.BackgroundTransparency = 0.35",
	"ShopModal must be fully transparent"
)
reject("UITheme.luau", "root.Active = false", "root.Active = true", "ShopModal must let clicks pass through")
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

print(
	string.format(
		"Verified %d client files, snapshot normalization, HUD and modal geometry at 1280x720, 667x375 and 375x667, booth, arrow, urgency and remote behavior, and %d negative cases",
		#files,
		rejected
	)
)
print("ui_check: OK")
