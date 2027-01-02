--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BobaLevels = require(ReplicatedStorage.Shared.BobaLevels)
local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local CafeCatalog = require(ReplicatedStorage.Shared.CafeCatalog)
local GearCatalog = require(ReplicatedStorage.Shared.GearCatalog)

local PlayerStates = require(script.Parent.PlayerStateService)

type PlayerState = PlayerStates.PlayerState
type OfflineEarnings = PlayerStates.OfflineEarnings
type SavedBoba = PlayerStates.OwnedBoba
type SavedPedestal = SavedBoba & { slot: number }
type RawTable = { [any]: unknown }

export type SaveData = {
	version: number,
	cash: number,
	pendingCash: number,
	speedLevel: number,
	rebirthLevel: number,
	unlockedZone: number,
	unlockedSlots: number,
	secondFloor: boolean,
	ownedDecorations: { [string]: boolean },
	displayedDecorations: { string },
	pedestals: { SavedPedestal },
	storage: { SavedBoba },
	nextBobaUid: number,
	discovered: { [string]: boolean },
	tutorialDone: boolean,
	trapCharges: number,
	ownedGear: { [string]: boolean },
	equippedShoe: string?,
	settings: PlayerStates.Settings,
	redeemedCodes: { [string]: boolean },
	lockedBy: string?,
	lockedAt: number?,
	lastSeen: number?,
}

type Transform = (unknown) -> unknown
type Store = {
	GetAsync: (Store, string) -> unknown,
	UpdateAsync: (Store, string, Transform) -> unknown,
}

type Dependencies = {
	store: Store?,
	clock: (() -> number)?,
	sleep: ((number) -> ())?,
	jobId: string?,
	autoStart: boolean?,
	freezePlayer: ((Player) -> ())?,
	warn: ((string) -> ())?,
}

type WriteOutcome = "committed" | "lost" | "error"
type LoadWrite = {
	previous: RawTable,
	cash: unknown,
	earnings: OfflineEarnings?,
}

type Session = {
	key: string,
	state: PlayerState,
	loaded: boolean,
	saveDisabled: boolean,
	saving: boolean,
	lastSaved: SaveData?,
	lastLockAt: number?,
	finalProfile: SaveData?,
}

local STORE_NAME = "StealABoba_v1"
local LOCK_SECONDS = 1800
local LOCK_REFRESH_SECONDS = 300
local KEY_WAIT_SECONDS = 20
local AUTOSAVE_SECONDS = 60
local SHUTDOWN_SECONDS = 25
local OFFLINE_RATE = 0.25
local OFFLINE_CAP_SECONDS = 28800
local RETRY_DELAYS = { 1, 2, 4 }
local GEAR_IDS = GearCatalog.Gear

local DataService = {}
local loggedMemoryStore = false

local function asTable(value: unknown): RawTable
	return if type(value) == "table" then value :: RawTable else {}
end

local function nonnegative(value: unknown): number?
	return if type(value) == "number" and value >= 0 and value < math.huge then value else nil
end

local function integerInRange(value: unknown, min: number, max: number): number?
	return if type(value) == "number" and value >= min and value <= max and value % 1 == 0 then value else nil
end

local function validBoba(bobaId: unknown, mutation: unknown): boolean
	return type(bobaId) == "string"
		and Catalog.getBoba(bobaId) ~= nil
		and type(mutation) == "string"
		and Catalog.getMutation(mutation) ~= nil
end

local function getBobaZoneIndex(bobaId: string): number
	local boba = Catalog.getBoba(bobaId)
	local zone = boba and Catalog.getZone(boba.zoneId)
	return if zone then zone.index else 1
end

function DataService.migrate(raw: unknown): RawTable
	if type(raw) ~= "table" then
		return {}
	end
	local record = table.clone(asTable(raw))
	if record.version == nil then
		record.version = 1
	end
	return record
end

local function sanitizeBoba(entry: RawTable): SavedBoba?
	local bobaId, mutation = entry.bobaId, entry.mutation
	if not validBoba(bobaId, mutation) then
		return nil
	end
	local effect = Catalog.getEffect(entry.effect)
	local xp = nonnegative(entry.xp) or 0
	return {
		uid = PlayerStates.getBobaUid(entry.uid) or 0,
		bobaId = bobaId :: string,
		mutation = mutation :: string,
		effect = if effect then effect.id else nil,
		xp = math.min(math.floor(xp), BobaLevels.MaxTotalXp),
	}
end

local function repairBobaUids(bobas: { SavedBoba }, savedCounter: unknown): number
	local maxUid = PlayerStates.MaxBobaUid
	local nextUid = integerInRange(savedCounter, 1, maxUid + 1) or 1
	local used: { [number]: boolean } = {}
	for _, boba in bobas do
		local uid = boba.uid
		if uid == 0 or used[uid] then
			boba.uid = 0
		else
			used[uid] = true
			nextUid = math.max(nextUid, uid + 1)
		end
	end
	local unused = 1
	for _, boba in bobas do
		if boba.uid == 0 then
			if nextUid <= maxUid then
				boba.uid = nextUid
				nextUid += 1
			else
				-- A corrupted profile can already have exhausted the exact integer range.
				while used[unused] do
					unused += 1
				end
				boba.uid = unused
				unused += 1
			end
			used[boba.uid] = true
		end
	end
	return nextUid
end

function DataService.sanitize(raw: unknown): SaveData
	local record = DataService.migrate(raw)
	local inferUnlock = record.unlockedZone == nil
	local unlockedZone = integerInRange(record.unlockedZone, 1, #Catalog.Zones) or 1
	local pedestals: { SavedPedestal } = {}
	local bobas: { SavedBoba } = {}
	local occupied: { [number]: boolean } = {}
	for _, value in asTable(record.pedestals) do
		local entry = asTable(value)
		local slot = integerInRange(entry.slot, 1, CafeCatalog.MaxSlots)
		if not slot or occupied[slot] then
			continue
		end
		local boba = sanitizeBoba(entry)
		if boba then
			occupied[slot] = true
			local pedestal = boba :: SavedPedestal
			pedestal.slot = slot
			table.insert(pedestals, pedestal)
		end
	end
	table.sort(pedestals, function(a, b)
		return a.slot < b.slot
	end)
	for _, pedestal in pedestals do
		table.insert(bobas, pedestal)
	end

	local storage: { SavedBoba } = {}
	for _, value in asTable(record.storage) do
		local boba = sanitizeBoba(asTable(value))
		if boba then
			table.insert(storage, boba)
			table.insert(bobas, boba)
			if #storage == PlayerStates.StorageCap then
				break
			end
		end
	end
	local nextBobaUid = repairBobaUids(bobas, record.nextBobaUid)
	if inferUnlock then
		for _, boba in bobas do
			unlockedZone = math.max(unlockedZone, getBobaZoneIndex(boba.bobaId))
		end
	end

	local discovered: { [string]: boolean } = {}
	for key, value in asTable(record.discovered) do
		if type(key) == "string" and value == true then
			local bobaId, mutation = string.match(key, "^([^:]+):([^:]+)$")
			if validBoba(bobaId, mutation) then
				discovered[key] = true
				if inferUnlock and bobaId then
					unlockedZone = math.max(unlockedZone, getBobaZoneIndex(bobaId))
				end
			end
		end
	end
	local ownedGear: { [string]: boolean } = {}
	local hasPurchasedGear = false
	local gear = asTable(record.ownedGear)
	for id, entry in GEAR_IDS do
		local owned = gear[id]
		ownedGear[id] = if type(owned) == "boolean" then owned else entry.ownedByDefault
		hasPurchasedGear = hasPurchasedGear or (owned == true and not entry.ownedByDefault)
	end
	local equippedShoe: string?
	local equipped = record.equippedShoe
	local equippedGear = if type(equipped) == "string" then GearCatalog.getGear(equipped) else nil
	if type(equipped) == "string" and equippedGear and equippedGear.kind == "speed" and ownedGear[equipped] then
		equippedShoe = equipped
	end
	local cash = nonnegative(record.cash) or 0
	local pendingCash = nonnegative(record.pendingCash) or 0
	local speedLevel = integerInRange(record.speedLevel, 1, #Catalog.SpeedLevels) or 1
	local savedRebirth = integerInRange(record.rebirthLevel, 0, math.huge) or 0
	local rebirthLevel = math.min(savedRebirth, #Catalog.RebirthTiers - 1)
	local tutorialDone = record.tutorialDone == true
	local unlockedSlots = Catalog.StartingSlots
	if record.unlockedSlots == nil then
		if
			cash > 0
			or pendingCash > 0
			or speedLevel > 1
			or rebirthLevel > 0
			or unlockedZone > 1
			or tutorialDone
			or #pedestals > 0
			or #storage > 0
			or next(discovered) ~= nil
			or (equippedGear and equippedGear.kind == "speed")
			or hasPurchasedGear
		then
			unlockedSlots = Catalog.MaxSlots
		end
	else
		local savedSlots = integerInRange(record.unlockedSlots, -math.huge, math.huge)
		if savedSlots then
			unlockedSlots = math.clamp(savedSlots, Catalog.StartingSlots, Catalog.MaxSlots)
		end
	end
	local lastPedestal = pedestals[#pedestals]
	-- Preserve valid upper-floor Bobas in their seats even if an older save lacks the flag.
	local secondFloor = record.secondFloor == true or (lastPedestal ~= nil and lastPedestal.slot > Catalog.MaxSlots)
	if secondFloor then
		unlockedSlots = Catalog.MaxSlots
	elseif lastPedestal then
		unlockedSlots = math.max(unlockedSlots, lastPedestal.slot)
	end
	local ownedDecorations: { [string]: boolean } = {}
	local savedOwned = asTable(record.ownedDecorations)
	for _, decoration in CafeCatalog.Decorations do
		if savedOwned[decoration.id] == true then
			ownedDecorations[decoration.id] = true
		end
	end
	local displayedDecorations: { string } = {}
	local savedDisplayed = asTable(record.displayedDecorations)
	local displayIndices: { number } = {}
	for key in savedDisplayed do
		local index = integerInRange(key, 1, PlayerStates.MaxBobaUid)
		if index then
			table.insert(displayIndices, index)
		end
	end
	table.sort(displayIndices)
	local displayLimit = CafeCatalog.getDisplayLimit(secondFloor)
	for _, index in displayIndices do
		local id = savedDisplayed[index]
		if type(id) == "string" and ownedDecorations[id] and not table.find(displayedDecorations, id) then
			table.insert(displayedDecorations, id)
			if #displayedDecorations == displayLimit then
				break
			end
		end
	end
	local settings = asTable(record.settings)
	local cameraShake, gearVisible, soundEnabled = settings.cameraShake, settings.gearVisible, settings.soundEnabled
	local redeemedCodes: { [string]: boolean } = {}
	for code, redeemed in asTable(record.redeemedCodes) do
		if type(code) == "string" and redeemed == true then
			redeemedCodes[code] = true
		end
	end
	local lockedBy, lockedAt = record.lockedBy, nonnegative(record.lockedAt)
	local validLock = type(lockedBy) == "string" and lockedBy ~= "" and lockedAt ~= nil

	return {
		version = 1,
		cash = cash,
		pendingCash = pendingCash,
		speedLevel = speedLevel,
		rebirthLevel = rebirthLevel,
		unlockedZone = unlockedZone,
		unlockedSlots = unlockedSlots,
		secondFloor = secondFloor,
		ownedDecorations = ownedDecorations,
		displayedDecorations = displayedDecorations,
		pedestals = pedestals,
		storage = storage,
		nextBobaUid = nextBobaUid,
		discovered = discovered,
		tutorialDone = tutorialDone,
		trapCharges = if record.trapCharges == nil
			then GearCatalog.StartingTrapCharges
			else math.min(integerInRange(record.trapCharges, 0, math.huge) or 0, GearCatalog.TrapChargeCap),
		ownedGear = ownedGear,
		equippedShoe = equippedShoe,
		settings = {
			cameraShake = if type(cameraShake) == "boolean" then cameraShake else true,
			gearVisible = if type(gearVisible) == "boolean" then gearVisible else true,
			soundEnabled = if type(soundEnabled) == "boolean" then soundEnabled else true,
		},
		redeemedCodes = redeemedCodes,
		lockedBy = if validLock then lockedBy :: string else nil,
		lockedAt = if validLock then lockedAt else nil,
		lastSeen = nonnegative(record.lastSeen),
	}
end

function DataService.serialize(state: PlayerState): SaveData
	local profile = DataService.sanitize(state)
	profile.lastSeen = nil
	return profile
end

local function applyProfile(state: PlayerState, profile: SaveData)
	state.cash = profile.cash
	state.pendingCash = profile.pendingCash
	state.speedLevel = profile.speedLevel
	state.rebirthLevel = profile.rebirthLevel
	state.unlockedZone = profile.unlockedZone
	state.unlockedSlots = profile.unlockedSlots
	state.secondFloor = profile.secondFloor
	state.ownedDecorations = table.clone(profile.ownedDecorations)
	state.displayedDecorations = table.clone(profile.displayedDecorations)
	state.tutorialDone = profile.tutorialDone
	state.discovered = table.clone(profile.discovered)
	state.trapCharges = profile.trapCharges
	state.ownedGear = table.clone(profile.ownedGear)
	state.equippedShoe = profile.equippedShoe
	state.settings = table.clone(profile.settings)
	state.redeemedCodes = table.clone(profile.redeemedCodes)
	state.pedestals = {}
	for _, entry in profile.pedestals do
		table.insert(state.pedestals, PlayerStates.makePedestal(entry, entry.slot))
	end
	state.storage = {}
	for _, boba in profile.storage do
		table.insert(state.storage, PlayerStates.makeStoredBoba(state, boba))
	end
	state.nextBobaUid = profile.nextBobaUid
end

local function equal(a: unknown, b: unknown): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	local left, right = asTable(a), asTable(b)
	for key, value in left do
		if not equal(value, right[key]) then
			return false
		end
	end
	for key in right do
		if left[key] == nil then
			return false
		end
	end
	return true
end

local function memoryStore(): Store
	if not loggedMemoryStore then
		loggedMemoryStore = true
		print("[Steal a Boba] DataStore unavailable; using in-memory save for this session")
	end
	local records: { [string]: unknown } = {}
	return {
		GetAsync = function(_, key)
			return records[key]
		end,
		UpdateAsync = function(_, key, transform)
			local result = transform(records[key])
			if result ~= nil then
				records[key] = result
			end
			return result
		end,
	}
end

local function robloxStore(): Store?
	local ok, store = pcall(function()
		if game.GameId == 0 then
			return nil
		end
		return game:GetService("DataStoreService"):GetDataStore(STORE_NAME)
	end)
	if not ok or not store then
		return nil
	end
	return {
		GetAsync = function(_, key)
			local value = store:GetAsync(key)
			return value
		end,
		UpdateAsync = function(_, key, transform)
			local value = store:UpdateAsync(key, transform)
			return value
		end,
	}
end

local function serverJobId(): string
	local ok, id = pcall(function()
		if game.JobId and game.JobId ~= "" then
			return game.JobId
		end
		return game:GetService("HttpService"):GenerateGUID(false)
	end)
	return if ok and id then id else "local"
end

local function apiUnavailable(message: unknown): boolean
	local lower = string.lower(tostring(message))
	return string.find(lower, "studio access to api", 1, true) ~= nil
		or string.find(lower, "api access is not enabled", 1, true) ~= nil
		or string.find(lower, "must publish this place", 1, true) ~= nil
		or string.find(lower, "datastore can't be accessed from client", 1, true) ~= nil
		or string.find(lower, "datastore can't be accessed from the client", 1, true) ~= nil
end

function DataService.new(dependencies: Dependencies?)
	local deps: Dependencies = dependencies or {}
	local engineStore = if deps.store then nil else robloxStore()
	local store = deps.store or engineStore or memoryStore()
	local firstEngineRequest = engineStore ~= nil
	local confirmed = false
	local clock = deps.clock or function()
		return os.time()
	end
	local sleep = deps.sleep or function(seconds: number)
		task.wait(seconds)
	end
	local jobId = deps.jobId or serverJobId()
	local freezePlayer: (Player) -> () = deps.freezePlayer or function(_player: Player) end
	local logWarning: (string) -> () = deps.warn or warn
	local sessions: { [Player]: Session } = {}
	-- Keep a key reserved while a departed session finishes writing or releases its load lock.
	local activeKeys: { [string]: Session } = {}
	local shutdownDeadline: number?
	local service = {}

	local function update(key: string, transform: Transform): (boolean, unknown)
		local canFallback = firstEngineRequest
		firstEngineRequest = false
		local ok, result = pcall(store.UpdateAsync, store, key, transform)
		if ok then
			confirmed = true
		elseif canFallback and not confirmed and apiUnavailable(result) then
			store = memoryStore()
			return pcall(store.UpdateAsync, store, key, transform)
		end
		return ok, result
	end

	local function writeProfile(
		key: string,
		profile: SaveData?,
		final: boolean,
		allowEmptyLock: boolean?
	): (WriteOutcome, unknown)
		local lastOutcome: WriteOutcome?
		local ok, result = update(key, function(raw)
			lastOutcome = nil
			local current = asTable(raw)
			-- Once ownership is lost, this session must never overwrite the newer profile.
			if current.lockedBy ~= jobId then
				-- An earlier attempt of this final save may have cleared the lock before erroring.
				if final and allowEmptyLock and (current.lockedBy == nil or current.lockedBy == "") then
					lastOutcome = "committed"
				else
					lastOutcome = "lost"
				end
				return nil
			end
			local record = table.clone(if profile then asTable(profile) else current)
			local now = clock()
			record.lastSeen = now
			if not final then
				record.lockedBy = jobId
				record.lockedAt = now
			end
			lastOutcome = "committed"
			return record
		end)
		if not ok then
			return "error", result
		elseif lastOutcome == "lost" then
			return "lost", nil
		elseif lastOutcome == "committed" and (result ~= nil or (final and allowEmptyLock)) then
			return "committed", result
		end
		return "error", result
	end

	local function retryWrite(write: () -> boolean)
		for attempt = 1, #RETRY_DELAYS + 1 do
			if shutdownDeadline and clock() >= shutdownDeadline then
				break
			end
			local ok = write()
			local delay = RETRY_DELAYS[attempt]
			if ok or not delay then
				break
			end
			sleep(delay)
		end
	end

	local function finish(session: Session)
		local profile = session.finalProfile
		if not profile or session.saving then
			return
		end
		session.finalProfile = nil
		task.spawn(function()
			local hadPriorError = false
			local outcome: WriteOutcome = "error"
			for attempt = 1, #RETRY_DELAYS + 1 do
				if shutdownDeadline and clock() >= shutdownDeadline then
					break
				end
				outcome = writeProfile(session.key, profile, true, hadPriorError)
				local delay = RETRY_DELAYS[attempt]
				if outcome ~= "error" or not delay then
					break
				end
				hadPriorError = true
				if shutdownDeadline then
					delay = math.min(delay, shutdownDeadline - clock())
					if delay <= 0 then
						break
					end
				end
				sleep(delay)
			end
			if outcome == "lost" then
				logWarning("[Steal a Boba] Final save lost ownership for " .. session.key)
			elseif outcome == "error" then
				logWarning("[Steal a Boba] Final save failed for " .. session.key)
			end
			activeKeys[session.key] = nil
		end)
	end

	function service.getSession(player: Player): { loaded: boolean, saveDisabled: boolean }?
		return sessions[player]
	end

	function service.isShuttingDown(): boolean
		return shutdownDeadline ~= nil
	end

	function service.loadPlayer(player: Player, state: PlayerState): boolean
		if shutdownDeadline then
			freezePlayer(player)
			return false
		end
		if sessions[player] then
			return false
		end
		local key = "player_" .. player.UserId
		local session: Session = { key = key, state = state, loaded = false, saveDisabled = false, saving = false }
		sessions[player] = session
		local function canLoad(): boolean
			return sessions[player] == session and not shutdownDeadline and not PlayerStates.isFrozen(player)
		end

		-- A request error can arrive after the store has already committed the load.
		local unconfirmed: { [number]: LoadWrite } = {}
		local function findLoadWrite(record: RawTable): LoadWrite?
			local lockedAt = nonnegative(record.lockedAt)
			if record.lockedBy == jobId and lockedAt and record.lastSeen == lockedAt then
				local write = unconfirmed[lockedAt]
				if write and record.cash == write.cash then
					return write
				end
			end
			return nil
		end

		local function cancelLoad()
			retryWrite(function()
				local released = update(key, function(raw)
					local current = asTable(raw)
					local write = findLoadWrite(current)
					if not write then
						return nil
					end
					local record = table.clone(current)
					record.cash, record.lastSeen = write.previous.cash, write.previous.lastSeen
					record.lockedBy, record.lockedAt = nil, nil
					return record
				end)
				return released
			end)
		end

		local reservationDeadline: number?
		for attempt = 1, #RETRY_DELAYS + 1 do
			while activeKeys[key] and canLoad() do
				local now = clock()
				local deadline = reservationDeadline or now + KEY_WAIT_SECONDS
				reservationDeadline = deadline
				if now >= deadline then
					break
				end
				sleep(math.min(0.5, deadline - now))
			end
			if not canLoad() or activeKeys[key] then
				break
			end
			activeKeys[key] = session
			local loadWrite: LoadWrite?
			local loadTime: number?
			local ok, result = update(key, function(raw)
				loadWrite, loadTime = nil, nil
				if not canLoad() then
					return nil
				end
				local now = clock()
				local current = asTable(raw)
				local record = table.clone(current)
				local committed = findLoadWrite(current)
				if committed then
					loadWrite, loadTime = committed, now
					record.lockedAt, record.lastSeen = now, now
					return record
				end

				local owner, lockedAt = record.lockedBy, nonnegative(record.lockedAt)
				if
					type(owner) == "string"
					and owner ~= ""
					and owner ~= jobId
					and lockedAt
					and now - lockedAt <= LOCK_SECONDS
				then
					return nil
				end
				local lastSeen = nonnegative(record.lastSeen)
				local earnings: OfflineEarnings?
				if lastSeen and now > lastSeen then
					local secondsAway = math.min(now - lastSeen, OFFLINE_CAP_SECONDS)
					local saved = DataService.sanitize(record)
					local income = PlayerStates.getPedestalIncome(
						saved.pedestals,
						saved.rebirthLevel,
						saved.discovered,
						saved.displayedDecorations
					)
					local amount = math.floor(income * OFFLINE_RATE * secondsAway)
					if amount > 0 then
						earnings = { secondsAway = secondsAway, amount = amount }
						record.cash = saved.cash + amount
					end
				end
				loadWrite, loadTime = { previous = current, cash = record.cash, earnings = earnings }, now
				record.lastSeen = now
				record.lockedBy, record.lockedAt = jobId, now
				return record
			end)
			if loadWrite and loadTime and (not ok or result ~= nil) then
				unconfirmed[loadTime] = loadWrite
			end
			if ok and result ~= nil then
				if not canLoad() then
					cancelLoad()
					activeKeys[key] = nil
					return false
				end
				local profile = DataService.sanitize(result)
				session.lastLockAt = profile.lockedAt
				profile.lockedBy, profile.lockedAt, profile.lastSeen = nil, nil, nil
				applyProfile(state, profile)
				local earnings = if loadWrite then loadWrite.earnings else nil
				if earnings and PlayerStates.getState(player) == state then
					PlayerStates.setOfflineEarnings(player, earnings)
				end
				session.lastSaved = profile
				session.loaded = true
				return true
			end
			local delay = RETRY_DELAYS[attempt]
			if delay and canLoad() then
				sleep(delay)
			end
			if (not delay or not canLoad()) and next(unconfirmed) then
				cancelLoad()
			end
			activeKeys[key] = nil
		end
		session.saveDisabled = true
		return false
	end

	function service.onPlayerRemoving(player: Player)
		local session = sessions[player]
		sessions[player] = nil
		if session and session.loaded and not session.saveDisabled then
			session.finalProfile = DataService.serialize(session.state)
			finish(session)
		end
	end

	function service.autosave()
		for player, session in table.clone(sessions) do
			if shutdownDeadline then
				break
			end
			if sessions[player] ~= session or not session.loaded or session.saveDisabled or session.saving then
				continue
			end
			local profile = DataService.serialize(session.state)
			local dirty = not equal(profile, session.lastSaved)
			local refreshLock = clock() - (session.lastLockAt or 0) >= LOCK_REFRESH_SECONDS
			if dirty or refreshLock then
				session.saving = true
				local outcome, result = writeProfile(session.key, if dirty then profile else nil, false)
				if outcome == "committed" then
					session.lastSaved = profile
					session.lastLockAt = nonnegative(asTable(result).lockedAt)
				elseif
					outcome == "lost"
					and sessions[player] == session
					and shutdownDeadline == nil
					and session.finalProfile == nil
				then
					session.saveDisabled = true
					if activeKeys[session.key] == session then
						activeKeys[session.key] = nil
					end
					freezePlayer(player)
					logWarning("[Steal a Boba] Autosave lost ownership for " .. session.key)
					pcall(function()
						player:Kick("Your save was opened on another server. Please rejoin.")
					end)
				end
				session.saving = false
				finish(session)
			end
		end
	end

	function service.onBindToClose()
		if shutdownDeadline then
			return
		end
		local deadline = clock() + SHUTDOWN_SECONDS
		shutdownDeadline = deadline
		for player in sessions do
			freezePlayer(player)
		end
		for player in table.clone(sessions) do
			service.onPlayerRemoving(player)
		end
		while next(activeKeys) and clock() < deadline do
			sleep(0.1)
		end
	end

	if deps.autoStart ~= false then
		task.spawn(function()
			while not shutdownDeadline do
				sleep(AUTOSAVE_SECONDS)
				service.autosave()
			end
		end)
	end
	return service
end

return DataService
