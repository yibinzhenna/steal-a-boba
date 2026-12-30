--!strict

local EventCatalog = require(game:GetService("ReplicatedStorage").Shared.EventCatalog)

type Event = EventCatalog.Event
type Rng = () -> number
type CycleProvider = () -> (number, number, boolean)
type Hooks = { onStart: (() -> ())?, onEnd: (() -> ())? }

local Tuning = table.freeze({
	startSeconds = 90,
	durationSeconds = 60,
	fizzyChance = 0.25,
	frostyChance = 0.35,
	spicyChaseSeconds = 15,
	spicyChance = 0.15,
	stormChance = 0.35,
})

local function chooseEvent(events: { Event }, previousId: string?, rng: Rng): Event?
	local total = 0
	for _, event in events do
		if #events == 1 or event.id ~= previousId then
			total += event.weight
		end
	end
	if total <= 0 then
		return nil
	end
	local roll = rng() * total
	local last: Event?
	for _, event in events do
		if event.weight > 0 and (#events == 1 or event.id ~= previousId) then
			last = event
			roll -= event.weight
			if roll < 0 then
				return event
			end
		end
	end
	return last
end

local function new(getCycle: CycleProvider, onChanged: () -> (), rng: Rng?, eventList: { Event }?)
	local random: Rng = rng or math.random
	local events = eventList or EventCatalog.Events
	local hooks: { [string]: Hooks } = {}
	local previousId: string?
	local activeId: string?
	local startedCycle: number?
	local endSeconds = Tuning.startSeconds + Tuning.durationSeconds
	local service = {}

	local function inWindow(phase: number, isRushHour: boolean): boolean
		return not isRushHour and phase >= Tuning.startSeconds and phase < endSeconds
	end

	function service.registerHooks(id: string, handlers: Hooks)
		hooks[id] = handlers
	end

	function service.getState(): (string?, number)
		local cycle, phase, isRushHour = getCycle()
		if activeId and startedCycle == cycle and inWindow(phase, isRushHour) then
			return activeId, math.ceil(endSeconds - phase)
		end
		return nil, 0
	end

	function service.update()
		local cycle, phase, isRushHour = getCycle()
		local activeWindow = inWindow(phase, isRushHour)
		local changed = false
		if activeId and (startedCycle ~= cycle or not activeWindow) then
			local handlers = hooks[activeId]
			activeId = nil
			if handlers and handlers.onEnd then
				handlers.onEnd()
			end
			changed = true
		end
		if activeWindow and startedCycle ~= cycle then
			startedCycle = cycle
			local event = chooseEvent(events, previousId, random)
			if event then
				activeId = event.id
				previousId = event.id
				local handlers = hooks[event.id]
				if handlers and handlers.onStart then
					handlers.onStart()
				end
				changed = true
			end
		end
		if changed then
			onChanged()
		end
	end

	function service.rollFizzy(): boolean
		return service.getState() == "SodaShower" and random() < Tuning.fizzyChance
	end

	function service.rollFrosty(): boolean
		return random() < Tuning.frostyChance
	end

	function service.rollSpicy(): boolean
		return random() < Tuning.spicyChance
	end

	function service.rollStorm(): boolean
		return random() < Tuning.stormChance
	end

	function service.pickIndex(count: number): number
		return math.min(count, math.floor(random() * count) + 1)
	end

	return service
end

return table.freeze({ Tuning = Tuning, new = new })
