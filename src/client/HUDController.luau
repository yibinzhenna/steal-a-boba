--!strict

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Catalog = require(ReplicatedStorage.Shared.BobaCatalog)
local EventCatalog = require(ReplicatedStorage.Shared.EventCatalog)
local Theme = require(script.Parent.UITheme)
local CafeModal = require(script.Parent.CafeModal)
local GearModal = require(script.Parent.GearModal)
local IndexModal = require(script.Parent.IndexModal)
local InventoryModal = require(script.Parent.InventoryModal)
local RebirthModal = require(script.Parent.RebirthModal)
local SellModal = require(script.Parent.SellModal)
local ShakerModal = require(script.Parent.ShakerModal)
local ShopModal = require(script.Parent.ShopModal)
local palette = Theme.Palette

type RedeemPayload = { code: string }
type Deps = InventoryModal.Requests & CafeModal.Requests & {
	playerGui: PlayerGui,
	initial: Theme.Snapshot,
	isInSafeZone: () -> boolean,
	requestUpgrade: () -> (),
	requestRebirth: () -> (),
	requestBuyGear: (GearModal.Payload) -> (),
	requestEquipGear: (GearModal.Payload) -> (),
	requestShake: (ShakerModal.Payload) -> (),
	initialShakeEnabled: boolean,
	setShakeEnabled: (boolean) -> (),
	requestRedeemCode: (RedeemPayload, number) -> boolean,
	playEffectReveal: () -> (),
	playEventStart: () -> (),
	hasSettingsRemote: () -> boolean,
	requestSetting: (Theme.SettingPayload) -> (),
}
type Modal = { root: Frame, close: TextButton, update: (Theme.Snapshot) -> () }
type PendingSetting = { value: boolean, sent: boolean }
type EffectReveal = { bobaName: string, effect: Catalog.Effect, playedCue: boolean }

local HUDController = {}
local RUSH_TITLE = "RUSH HOUR!"
local RUSH_SUBTITLE = "2X+ MUTATIONS • MORE RARE BOBAS"
local RUSH_COLOR = Color3.fromRGB(255, 200, 40)
local RUSH_POP_SCALE = 1.08
local RUSH_HEIGHT = 62
local RUSH_POP_TIME = 0.16
local RUSH_SETTLE_TIME = 0.14
local RUSH_HOLD_TIME = 3.5
local RUSH_FADE_TIME = 0.35
local REVEAL_POP_SCALE = 1.07
local REVEAL_POP_TIME = 0.16
local REVEAL_SETTLE_TIME = 0.14
local REVEAL_HOLD_TIME = 3
local REVEAL_FADE_TIME = 0.35
local MIN_MESSAGE_WIDTH = 300
local MESSAGE_MARGIN = 12
local SPEED_PLUS_FACE = 30
local SPEED_PLUS_GAP = 7
local SETTING_SEND_INTERVAL = 0.25
local SETTING_ECHO_TIMEOUT = 2
local CODE_MAX_BYTES = 32

local function layer(parent: Instance, name: string, depth: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundTransparency = 1
	frame.Active = false
	frame.ZIndex = depth
	frame.Parent = parent
	return frame
end

local function messageLine(
	parent: Frame,
	copy: string,
	size: number,
	top: number,
	height: number
): (TextLabel, UIStroke)
	local label = Theme.label(parent, copy, size)
	label.Position = UDim2.fromOffset(0, top)
	label.Size = UDim2.new(1, 0, 0, height)
	label.Active = false
	label.Interactable = false
	label.BorderSizePixel = 0
	label.TextStrokeTransparency = 1
	label.TextWrapped = true
	Theme.fitText(label, size)

	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Color = palette.outline
	stroke.Thickness = 2.5
	stroke.Parent = label
	return label, stroke
end

local function statLabel(parent: Frame, text: string, size: number, color: Color3): (TextLabel, UITextSizeConstraint)
	local label = Theme.label(parent, text, size)
	label.TextColor3 = color
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextStrokeTransparency = 1
	local stroke = Theme.outline(label, 3)
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	return label, Theme.fitText(label, size)
end

local function labelPulse(label: TextLabel, peak: number): () -> ()
	local scale = Instance.new("UIScale")
	scale.Scale = 1
	scale.Parent = label
	local settle = TweenService:Create(scale, TweenInfo.new(0.2, Enum.EasingStyle.Quad), { Scale = 1 })
	label.Destroying:Connect(function()
		settle:Destroy()
	end)
	return function()
		settle:Cancel()
		scale.Scale = peak
		settle:Play()
	end
end

function HUDController.start(deps: Deps)
	local gui = Instance.new("ScreenGui")
	gui.Name = "BobaHUD"
	gui.ResetOnSpawn = false
	-- Core UI insets combine the hardware safe area and the Roblox topbar.
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = deps.playerGui

	local hud = layer(gui, "HUD", 1)
	local modalLayer = layer(gui, "Modals", 2)
	local messages = layer(gui, "Messages", 4)

	local menuArea = layer(gui, "MenuArea", 3)

	local footer = layer(hud, "Footer", 1)
	footer.AnchorPoint = Vector2.new(0, 1)
	footer.Position = UDim2.new(0, 12, 1, -10)

	local stats = layer(footer, "Stats", 1)
	local speedRow = layer(stats, "SpeedRow", 1)
	local speed, speedLimit = statLabel(speedRow, "Speed 16", 32, palette.speed)
	local plus = Theme.menuButton(speedRow, "+", palette.shop, 23, SPEED_PLUS_FACE)
	plus.AnchorPoint = Vector2.new(0, 0.5)
	local function positionPlus()
		-- Center the face within the hit target while keeping its edge next to the rendered text.
		local hitWidth = plus.Size.X.Offset
		local hitPadding = (hitWidth - SPEED_PLUS_FACE) / 2
		local textEdge = math.ceil(speed.TextBounds.X) + SPEED_PLUS_GAP - hitPadding
		local rightmost = math.max(0, speedRow.Size.X.Offset - hitWidth)
		plus.Position = UDim2.new(0, math.min(textEdge, rightmost), 0.5, 0)
	end
	speed:GetPropertyChangedSignal("TextBounds"):Connect(positionPlus)

	local cash, cashLimit = statLabel(stats, "$0", 42, palette.cash)
	local income, incomeLimit = statLabel(stats, "+$0/s", 24, palette.cash)
	local pulseCash = labelPulse(cash, 1.07)
	local pulseIncome = labelPulse(income, 1.05)
	local pulseSpeed = labelPulse(speed, 1.04)

	local banner = Theme.label(hud, "Cross the line and grab a Boba!", 30)
	banner.Name = "TutorialBanner"
	banner.AnchorPoint = Vector2.new(0.5, 0)
	banner.Size = UDim2.new(0.86, 0, 0, Theme.BannerHeight)
	banner.TextColor3 = palette.rebirth
	Theme.fitText(banner, 30)

	local toast = Theme.label(messages, "", 20)
	toast.Name = "Toast"
	toast.Active = false
	toast.Interactable = false
	toast.AnchorPoint = Vector2.new(0.5, 0)
	toast.Size = UDim2.new(0.68, 0, 0, Theme.ToastHeight)
	toast.BackgroundColor3 = palette.body
	toast.BackgroundTransparency = 0.06
	toast.TextWrapped = true
	Theme.fitText(toast, 20)
	toast.Visible = false
	Theme.round(toast, 10)
	Theme.outline(toast, 3)
	local toastLimit = Instance.new("UISizeConstraint")
	toastLimit.MaxSize = Vector2.new(440, Theme.ToastHeight)
	toastLimit.Parent = toast
	local toastTimer: thread? = nil

	local rush = layer(messages, "RushHourBanner", 1)
	rush.AnchorPoint = Vector2.new(0.5, 0)
	rush.Interactable = false
	rush.Visible = false
	local rushScale = Instance.new("UIScale")
	rushScale.Scale = 1
	rushScale.Parent = rush
	local rushTitle, titleStroke = messageLine(rush, "", 34, 0, 34)
	local rushSubtitle, subtitleStroke = messageLine(rush, "", 18, 34, 28)
	local popIn = TweenService:Create(rushScale, TweenInfo.new(RUSH_POP_TIME), { Scale = RUSH_POP_SCALE })
	local settle = TweenService:Create(rushScale, TweenInfo.new(RUSH_SETTLE_TIME), { Scale = 1 })
	local fadeInfo = TweenInfo.new(RUSH_FADE_TIME)
	local fades = {
		TweenService:Create(rushTitle, fadeInfo, { TextTransparency = 1 }),
		TweenService:Create(rushSubtitle, fadeInfo, { TextTransparency = 1 }),
		TweenService:Create(titleStroke, fadeInfo, { Transparency = 1 }),
		TweenService:Create(subtitleStroke, fadeInfo, { Transparency = 1 }),
	}
	local rushTimer: thread? = nil
	local rushPending = false
	local eventPending: EventCatalog.Event? = nil
	local showingEvent = false
	local eventAnnounced = false
	local function hideAnnouncement()
		rush.Visible = false
		rush.Name = "RushHourBanner"
		showingEvent = false
	end

	local function stopRush()
		if rushTimer then
			task.cancel(rushTimer)
			rushTimer = nil
		end
		popIn:Cancel()
		settle:Cancel()
		for _, tween in fades do
			tween:Cancel()
		end
		hideAnnouncement()
	end

	local function playRush(onFinished: () -> (), event: EventCatalog.Event?)
		showingEvent = event ~= nil
		rush.Name = if event then "WeatherEventBanner" else "RushHourBanner"
		rushTitle.Text = if event then event.name else RUSH_TITLE
		rushSubtitle.Text = if event then event.description else RUSH_SUBTITLE
		rushTitle.TextColor3 = if event then event.color else RUSH_COLOR
		rushSubtitle.TextColor3 = rushTitle.TextColor3
		rushScale.Scale = 0.78
		rushTitle.TextTransparency = 0
		rushSubtitle.TextTransparency = 0
		titleStroke.Transparency = 0
		subtitleStroke.Transparency = 0
		rush.Visible = true
		if event and not eventAnnounced then
			eventAnnounced = true
			deps.playEventStart()
		end
		popIn:Play()
		rushTimer = task.delay(RUSH_POP_TIME, function()
			settle:Play()
			rushTimer = task.delay(RUSH_SETTLE_TIME + RUSH_HOLD_TIME, function()
				for _, tween in fades do
					tween:Play()
				end
				rushTimer = task.delay(RUSH_FADE_TIME, function()
					rushTimer = nil
					if showingEvent then
						eventPending = nil
					else
						rushPending = false
					end
					hideAnnouncement()
					onFinished()
				end)
			end)
		end)
	end

	local reveal = layer(messages, "EffectReveal", 1)
	reveal.AnchorPoint = Vector2.new(0.5, 0)
	reveal.Interactable = false
	reveal.Visible = false
	local revealScale = Instance.new("UIScale")
	revealScale.Parent = reveal
	local revealTitle, revealTitleStroke = messageLine(reveal, "", 27, 0, 36)
	revealTitle.Name = "Title"
	revealTitle.RichText = true
	local revealCash, revealCashStroke = messageLine(reveal, "", 19, 36, 20)
	revealCash.Name = "Multiplier"
	local revealPop = TweenService:Create(revealScale, TweenInfo.new(REVEAL_POP_TIME), { Scale = REVEAL_POP_SCALE })
	local revealSettle = TweenService:Create(revealScale, TweenInfo.new(REVEAL_SETTLE_TIME), { Scale = 1 })
	local revealFadeInfo = TweenInfo.new(REVEAL_FADE_TIME)
	local revealFades = {
		TweenService:Create(revealTitle, revealFadeInfo, { TextTransparency = 1 }),
		TweenService:Create(revealCash, revealFadeInfo, { TextTransparency = 1 }),
		TweenService:Create(revealTitleStroke, revealFadeInfo, { Transparency = 1 }),
		TweenService:Create(revealCashStroke, revealFadeInfo, { Transparency = 1 }),
	}
	local revealQueue: { EffectReveal } = {}
	local revealTimer: thread? = nil
	local function stopReveal()
		if revealTimer then
			task.cancel(revealTimer)
			revealTimer = nil
		end
		revealPop:Cancel()
		revealSettle:Cancel()
		for _, tween in revealFades do
			tween:Cancel()
		end
		reveal.Visible = false
	end

	local gearShop = GearModal.create(modalLayer, deps.requestBuyGear, deps.requestEquipGear)
	local speedShop = ShopModal.create(modalLayer, deps.requestUpgrade)
	local sell = SellModal.create(modalLayer, deps.requestSell)
	local shaker = ShakerModal.create(modalLayer, deps.requestShake)
	local shopRoot, _, shopContent, shopClose = Theme.modal(modalLayer, "ROBU\u{58} SHOP", palette.shop, 400, 244)
	local shopHeading = Theme.label(shopContent, "COMING SOON!", 30)
	shopHeading.Size = UDim2.new(1, 0, 0, 38)
	local shopMessage =
		Theme.label(shopContent, "Special Robu\u{78} items, boosts & perks are brewing! Come back soon.", 22)
	shopMessage.Position = UDim2.fromOffset(0, 42)
	shopMessage.Size = UDim2.new(1, 0, 0, 54)
	shopMessage.TextWrapped = true
	Theme.fitText(shopMessage, 22)
	local shopDismiss = Theme.button(shopContent, "Close", palette.shop, 22)
	shopDismiss.AnchorPoint = Vector2.new(0.5, 0)
	shopDismiss.Position = UDim2.new(0.5, 0, 0, 106)
	shopDismiss.Size = UDim2.fromOffset(144, Theme.MinTouchTarget)
	local shop: Modal = { root = shopRoot, close = shopClose, update = function() end }
	local indexModal = IndexModal.create(modalLayer)
	local inventory = InventoryModal.create(modalLayer, deps)
	local cafe = CafeModal.create(modalLayer, deps)
	local rebirth = RebirthModal.create(modalLayer, deps.requestRebirth)
	local codesRoot, _, codesContent, codesClose = Theme.modal(modalLayer, "Codes", palette.codes, 340, 232)
	codesContent.ScrollingEnabled = false
	local codeBox = Theme.searchBox(codesContent)
	codeBox.Name = "CodeInput"
	codeBox.PlaceholderText = "Enter a code"
	codeBox.Size = UDim2.new(1, 0, 0, Theme.MinTouchTarget)
	Theme.fitText(codeBox, 22)

	local redeem = Theme.button(codesContent, "Redeem", palette.index, 24)
	redeem.Position = UDim2.fromOffset(0, Theme.MinTouchTarget + 8)
	redeem.Size = UDim2.new(1, 0, 0, Theme.MinTouchTarget)
	local codesMessage = Theme.label(codesContent, "", 20)
	codesMessage.Name = "CodeResult"
	codesMessage.Position = UDim2.fromOffset(0, 2 * (Theme.MinTouchTarget + 8))
	codesMessage.Size = UDim2.new(1, 0, 0, 40)
	codesMessage.TextWrapped = true
	Theme.fitText(codesMessage, 20)

	local function limitCode(text: string): string
		if #text <= CODE_MAX_BYTES then
			return text
		end
		-- The server counts bytes. Keep the prefix valid when a paste crosses the limit.
		local nextCharacter = utf8.offset(text, 0, CODE_MAX_BYTES + 1) or CODE_MAX_BYTES + 1
		return string.sub(text, 1, nextCharacter - 1)
	end
	codeBox:GetPropertyChangedSignal("Text"):Connect(function()
		local text = limitCode(codeBox.Text)
		if text ~= codeBox.Text then
			codeBox.Text = text
		end
	end)
	local codeGeneration = 0
	local pendingCode: number? = nil
	local function setRedeeming(generation: number?)
		pendingCode = generation
		local waiting = generation ~= nil
		redeem.Interactable = not waiting
		redeem.Text = if waiting then "Redeeming..." else "Redeem"
	end
	redeem.Activated:Connect(function()
		if not codesRoot.Visible or not redeem.Interactable then
			return
		end
		local code = string.match(limitCode(codeBox.Text), "^%s*(.-)%s*$")
		if not code or code == "" then
			return
		end
		codesMessage.Text = ""
		codeGeneration += 1
		setRedeeming(codeGeneration)
		if not deps.requestRedeemCode({ code = code }, codeGeneration) then
			setRedeeming(nil)
		end
	end)
	local codes: Modal = { root = codesRoot, close = codesClose, update = function() end }
	local settingsRoot, _, settingsContent, settingsClose =
		Theme.modal(modalLayer, "Settings", palette.settings, 340, 250)
	local toggleRows = Instance.new("UIListLayout")
	toggleRows.SortOrder = Enum.SortOrder.LayoutOrder
	toggleRows.Padding = UDim.new(0, 8)
	toggleRows.Parent = settingsContent
	local settingKeys: { Theme.SettingKey } = { "cameraShake", "gearVisible", "soundEnabled" }
	local titles = { cameraShake = "Camera Shake", gearVisible = "Show Gear", soundEnabled = "Sound" }
	local toggles: { [Theme.SettingKey]: TextButton } = {}
	local values = table.clone(deps.initial.settings)
	values.cameraShake = deps.initialShakeEnabled
	local savedSettings: Theme.Settings? = nil
	local pending: { [Theme.SettingKey]: PendingSetting } = {}
	local localOverrides: { [Theme.SettingKey]: boolean } = {}
	local queued: { Theme.SettingKey } = {}
	local coolingDown = false

	local function displaySetting(key: Theme.SettingKey, value: boolean)
		values[key] = value
		toggles[key].Text = titles[key] .. (if value then ": ON" else ": OFF")
	end

	local function applySetting(key: Theme.SettingKey, value: boolean)
		local changed = values[key] ~= value
		displaySetting(key, value)
		if key == "cameraShake" and changed then
			deps.setShakeEnabled(value)
		end
	end

	local function sendNextSetting()
		while not coolingDown and #queued > 0 do
			local key: Theme.SettingKey = table.remove(queued, 1) :: Theme.SettingKey
			local change = pending[key]
			if not deps.hasSettingsRemote() then
				pending[key] = nil
				localOverrides[key] = true
				continue
			end
			coolingDown = true
			change.sent = true
			deps.requestSetting({ key = key, value = change.value })
			task.delay(SETTING_SEND_INTERVAL, function()
				coolingDown = false
				sendNextSetting()
			end)
			task.delay(SETTING_ECHO_TIMEOUT, function()
				-- An echo or a newer tap may already have replaced this request.
				if pending[key] == change then
					pending[key] = nil
					if savedSettings then
						applySetting(key, savedSettings[key])
					end
				end
			end)
		end
	end

	for order, settingKey in settingKeys do
		local key: Theme.SettingKey = settingKey :: Theme.SettingKey
		local toggle = Theme.button(settingsContent, "", palette.settings, 24)
		toggle.Size = UDim2.new(1, 0, 0, 48)
		toggle.LayoutOrder = order
		Theme.fitText(toggle, 24)
		toggles[key] = toggle
		displaySetting(key, values[key])
		toggle.Activated:Connect(function()
			local value = not values[key]
			applySetting(key, value)
			local previous = pending[key]
			if not previous or previous.sent then
				table.insert(queued, key)
			end
			localOverrides[key] = nil
			pending[key] = { value = value, sent = false }
			sendNextSetting()
		end)
	end

	local function syncSettings(state: Theme.Settings)
		savedSettings = state
		for _, settingKey in settingKeys do
			local key: Theme.SettingKey = settingKey :: Theme.SettingKey
			local change = pending[key]
			if change and (not change.sent or change.value ~= state[key]) then
				continue
			end
			if localOverrides[key] and not deps.hasSettingsRemote() then
				continue
			end
			pending[key] = nil
			localOverrides[key] = nil
			applySetting(key, state[key])
		end
	end

	local settings: Modal = { root = settingsRoot, close = settingsClose, update = function() end }
	local active: Modal? = nil
	local snapshot = deps.initial
	local known: Theme.Discoveries = {}
	local receivedState = false
	local unread = 0
	local badge: TextLabel? = nil
	local menuButtons: { TextButton } = {}

	local chaseClearance = 0
	local welcomeReceived = false
	local welcomePanel: GuiObject? = nil
	local welcomeAwaitingFit = false
	local welcomeShowing = false
	local function layout()
		local size = hud.AbsoluteSize
		local phone = Theme.isPhone(size)
		local portrait = phone and size.X < Theme.PhoneWidth
		local compactLandscape = phone and not portrait
		local touch = UserInputService.TouchEnabled
		local controlBottom = if touch
			then math.max(Theme.thumbstickHeight(size), Theme.JumpZone.height, Theme.BackpackZone.height) + 8
			else 10
		footer.Position = UDim2.new(0, 12, 1, -controlBottom)
		local compactStats = touch and not phone and size.Y - controlBottom < 400
		local speedHeight = if phone or compactStats then 44 else 46
		local cashHeight = if phone then 34 elseif compactStats then 47 else 52
		local incomeHeight = if phone then 22 elseif compactStats then 27 else 30
		local footerHeight = speedHeight + cashHeight + incomeHeight + 4
		local hitSize = if touch then Theme.MinTouchTarget else 30
		footer.Size = UDim2.new(1, -24, 0, footerHeight)
		-- Leave room for the stat pulses and their outlines before the Backpack lane.
		stats.Size = if phone
			then UDim2.fromOffset(if portrait then 114 else 136, footerHeight)
			else UDim2.new(0.28, -12, 1, 0)
		-- The speed row sits above the native touch controls and can extend past the cash lines.
		-- On mouse layouts the row can share Drop's height, so stop short of its left edge.
		local rowWidth = if portrait
			then math.min(224, size.X - 24)
			elseif compactLandscape then math.min(228, size.X * 0.4 - 12)
			elseif touch then size.X * 0.4 - 12
			else math.min(size.X * 0.4 - 12, size.X * 0.5 - 78)
		if compactLandscape and chaseClearance > 0 then
			-- The chase badge is centered on the screen, including any asymmetric hardware insets.
			local topLeft, bottomRight = GuiService:GetGuiInset()
			local centerShift = (bottomRight.X - topLeft.X) / 2
			local badgeLeft = size.X * 0.5 + centerShift - 136
			rowWidth = math.min(rowWidth, size.X * 0.5 - 156, badgeLeft - 16)
		end
		speedRow.Size = UDim2.fromOffset(math.max(0, math.floor(rowWidth)), speedHeight)
		local plusSpace = (hitSize + SPEED_PLUS_FACE) / 2 + SPEED_PLUS_GAP
		speed.Size = UDim2.new(1, -plusSpace, 1, 0)
		speedLimit.MaxTextSize = if portrait then 23 elseif phone then 25 else 32
		plus.Size = UDim2.fromOffset(hitSize, hitSize)
		positionPlus()
		cash.Position = UDim2.fromOffset(0, speedHeight + 2)
		cash.Size = UDim2.new(1, 0, 0, cashHeight)
		cashLimit.MaxTextSize = if portrait then 27 elseif phone then 30 else 42
		income.Position = UDim2.fromOffset(0, speedHeight + cashHeight + 4)
		income.Size = UDim2.new(1, 0, 0, incomeHeight)
		incomeLimit.MaxTextSize = if portrait then 19 elseif phone then 20 else 24
		local messageWidth = if phone and not portrait then math.min(410, size.X - 304) else size.X - 24
		local columns = Theme.MenuColumns
		local rows = math.ceil(#menuButtons / columns)
		local rowGaps = (rows - 1) * Theme.MenuGap
		local preferredHeight = if phone or touch then Theme.MenuTouchButtonHeight else Theme.MenuButtonHeight
		local footerTop = size.Y - controlBottom - footerHeight
		local portraitChase = portrait and chaseClearance > 0
		local bannerHeight = if compactLandscape or portraitChase then 24 else Theme.BannerHeight
		local toastHeight = if compactLandscape or portraitChase then 29 else Theme.ToastHeight
		-- Portrait messages stack above the footer while the chase text occupies the top lane.
		local gridBottom = footerTop - 8 - (if portraitChase then bannerHeight + toastHeight + 9 else 0)
		local revealTitleHeight = if compactLandscape then 23 else 36
		local revealCashHeight = if compactLandscape then 14 else 20
		local revealHeight = revealTitleHeight + revealCashHeight
		if portrait and reveal.Visible then
			local dropTop = size.Y
				- (if touch then controlBottom + Theme.MinTouchTarget else Theme.BackpackZone.height + 46)
			local rushSpace = if rush.Visible then math.ceil(RUSH_HEIGHT * RUSH_POP_SCALE) + 8 else 0
			local messageStack = rushSpace
				+ bannerHeight
				+ toastHeight
				+ 2 * Theme.MessageGap
				+ 10
				+ math.ceil(revealHeight * REVEAL_POP_SCALE)
			gridBottom = math.min(gridBottom, dropTop - messageStack - 2)
		end
		local topLeft, bottomRight = GuiService:GetGuiInset()
		local centeredChaseWidth = 336 + math.abs(topLeft.X - bottomRight.X)
		local columnGaps = (columns - 1) * Theme.MenuGap
		local gridTop = if portrait then chaseClearance + (if chaseClearance > 0 then 1 else 7) else 7
		local portraitMessageGap = if portraitChase then 3 else 7
		local bannerGap = if portraitChase then 2 else 3
		if portrait and not active then
			if welcomePanel and welcomeShowing then
				local tutorialSpace = if banner.Visible then portraitMessageGap + bannerGap + bannerHeight else 0
				gridBottom = math.min(
					gridBottom,
					footerTop - tutorialSpace - welcomePanel.Size.Y.Offset - 2 * Theme.WelcomePopupGap
				)
			elseif welcomeAwaitingFit then
				-- Allow the popup to fit before its rendered height is available.
				gridBottom = gridTop
			end
		end
		local function heightAt(top: number): number
			return math.floor((gridBottom - top - rowGaps) / rows)
		end
		local gridButtonHeight = math.min(preferredHeight, heightAt(gridTop))
		if not phone and chaseClearance > 0 then
			local belowTop = math.max(gridTop, chaseClearance - 3)
			local belowHeight = math.min(preferredHeight, heightAt(belowTop))
			local sideWidth = ((size.X - centeredChaseWidth) / 2 - Theme.MenuLeft - columnGaps - 4) / columns
			local sideHeight = math.floor(sideWidth * preferredHeight / Theme.MenuButtonWidth)
			gridButtonHeight = math.min(gridButtonHeight, sideHeight)
			if belowHeight > gridButtonHeight then
				gridTop = belowTop
				gridButtonHeight = belowHeight
			end
		end
		gridButtonHeight = math.max(1, gridButtonHeight)
		local gridButtonWidth = math.floor(Theme.MenuButtonWidth * gridButtonHeight / preferredHeight)
		local gridWidth = columns * gridButtonWidth + columnGaps
		local gridHeight = rows * gridButtonHeight + rowGaps
		local menuEdge = Theme.MenuLeft + gridWidth + Theme.MenuSideGap
		-- Keep the split row on landscape phones when the grid would crowd the footer or center controls.
		local touchGridFits = gridButtonHeight >= Theme.MinTouchTarget and gridButtonWidth >= Theme.MinTouchTarget
		local grid = (not phone and (not touch or touchGridFits))
			or (portrait and touchGridFits and size.X >= menuEdge)
			or (
				compactLandscape
				and gridButtonHeight == preferredHeight
				and size.X >= 2 * menuEdge + centeredChaseWidth
			)
		local menuTop = if grid
			then (if portrait then gridTop else math.max(gridTop, (12 + gridBottom - gridHeight) / 2))
			else (if portrait then gridTop else 7)
		local belowGrid = false
		local rightEdge = size.X - MESSAGE_MARGIN
		-- Reserve room for the Rush pop when deciding whether the stack can sit beside the grid.
		if grid and not phone and rightEdge - menuEdge < MIN_MESSAGE_WIDTH * RUSH_POP_SCALE + 8 then
			local stackHeight = math.ceil(RUSH_HEIGHT * RUSH_POP_SCALE)
				+ Theme.BannerHeight
				+ Theme.ToastHeight
				+ math.ceil(56 * REVEAL_POP_SCALE)
				+ 24
			belowGrid = math.max(chaseClearance, menuTop + gridHeight + 4) + stackHeight <= footerTop
			grid = belowGrid
			if not grid then
				menuTop = chaseClearance + 7
			end
		end
		local sideGrid = grid and not portrait
		local preferredWidth = if active then active.root:GetAttribute("PreferredWidth") else nil
		menuArea.Visible = not sideGrid or type(preferredWidth) ~= "number" or size.X - menuEdge - 8 >= preferredWidth
		modalLayer:SetAttribute("MenuGutter", if sideGrid and menuArea.Visible then menuEdge else nil)

		local compactMessages = compactLandscape or portraitChase or (not phone and not grid)
		if not phone and not grid then
			bannerHeight, toastHeight = 24, 29
		end
		local menuHeight = if grid then gridHeight else math.max(Theme.MenuRowHeight, Theme.MinTouchTarget)
		menuArea.Position = UDim2.fromOffset(if grid then Theme.MenuLeft else 10, menuTop)
		menuArea.Size = if grid then UDim2.fromOffset(gridWidth, menuHeight) else UDim2.new(1, -20, 0, menuHeight)
		if grid then
			for index, button in menuButtons do
				local column = (index - 1) % columns
				local row = math.floor((index - 1) / columns)
				button.Position = UDim2.fromOffset(
					column * (gridButtonWidth + Theme.MenuGap),
					row * (gridButtonHeight + Theme.MenuGap)
				)
				button.Size = UDim2.fromOffset(gridButtonWidth, gridButtonHeight)
			end
		else
			local buttonCount = #menuButtons
			local menuGaps = math.max(1, buttonCount - 1)
			local leftGroupCount = math.ceil(buttonCount / 2)
			local portraitGap =
				math.clamp(math.floor((size.X - 20 - buttonCount * Theme.MinTouchTarget) / menuGaps), 0, 8)
			local buttonWidth = if portrait
				then math.max(Theme.MinTouchTarget, math.floor((size.X - 20 - menuGaps * portraitGap) / buttonCount))
				else 62
			local step = buttonWidth + (if portrait then portraitGap else 8)
			menuEdge = 10 + (leftGroupCount - 1) * step + buttonWidth
			for index, button in menuButtons do
				-- Preserve the existing phone row order.
				local slot = if index == 2 then 3 elseif index == 3 then 2 else index
				local x = if portrait or slot <= leftGroupCount
					then (slot - 1) * step
					else size.X - 20 - buttonWidth - (buttonCount - slot) * step
				button.Position = UDim2.fromOffset(x, 0)
				button.Size = UDim2.fromOffset(buttonWidth, menuHeight)
			end
		end
		local messageTop = if portrait
			then menuTop + menuHeight + portraitMessageGap
			elseif phone then math.max(chaseClearance, 56)
			elseif menuArea.Visible and (belowGrid or not grid) then math.max(
				chaseClearance,
				menuTop + menuHeight + 7
			)
			else chaseClearance
		local function messageLane(top: number, height: number, width: number, minimum: number): (number, number)
			local left = MESSAGE_MARGIN
			if sideGrid and menuArea.Visible and top < menuTop + menuHeight + 4 and top + height > menuTop - 9 then
				left = menuEdge
			end
			if (not phone or sideGrid) and top < footerTop + footerHeight and top + height > footerTop then
				left = math.max(left, 12 + speedRow.Size.X.Offset + 4)
			end
			local centeredWidth = math.min(width, size.X - 2 * left)
			if centeredWidth >= math.min(width, minimum) then
				return centeredWidth, 0
			end
			-- Both edges are in the HUD's inset-safe coordinates.
			return math.min(width, rightEdge - left), (left + rightEdge - size.X) / 2
		end
		-- Compact landscape needs the center lane for Drop while carrying.
		local slotClear = active == nil and not (compactLandscape and (snapshot.carrying or chaseClearance > 0))
		if not slotClear and rush.Visible then
			if not showingEvent then
				rushPending = snapshot.isRushHour
			end
			stopRush()
		elseif slotClear and not rush.Visible then
			if rushPending then
				playRush(layout, nil)
			elseif eventPending then
				playRush(layout, eventPending)
			end
		end
		local rushWidth = messageWidth
		local rushHeight = RUSH_HEIGHT
		local titleHeight = 34
		if compactLandscape then
			rushWidth = size.X - 2 * menuEdge
		end
		if compactMessages then
			rushHeight = 46
			titleHeight = 20
		end
		local rushTop = if compactLandscape then 5 else messageTop + 5
		local rushShift
		rushWidth, rushShift =
			messageLane(rushTop, rushHeight * RUSH_POP_SCALE, rushWidth, MIN_MESSAGE_WIDTH * RUSH_POP_SCALE + 8)
		rushTitle.Size = UDim2.new(1, 0, 0, titleHeight)
		rushSubtitle.Position = UDim2.fromOffset(0, titleHeight)
		rushSubtitle.Size = UDim2.new(1, 0, 0, rushHeight - titleHeight)
		rush.Size = UDim2.fromOffset(math.min(436, (rushWidth - 8) / RUSH_POP_SCALE), rushHeight)
		rush.Position = UDim2.new(0.5, rushShift, 0, rushTop)
		if rush.Visible and not compactLandscape then
			messageTop += math.ceil(rushHeight * RUSH_POP_SCALE) + 8
		end
		local messageGap = if portrait and compactMessages then 4 else Theme.MessageGap
		local bannerTop = messageTop + bannerGap
		local speedLaneWidth = size.X - 2 * (12 + speedRow.Size.X.Offset + 4)
		local function landscapeMessageWidth(top: number, height: number): number
			if compactLandscape and top < footerTop + speedHeight and top + height > footerTop then
				return math.min(messageWidth, speedLaneWidth)
			end
			return messageWidth
		end
		local bannerWidth, bannerShift = messageLane(bannerTop, bannerHeight, size.X * 0.86, MIN_MESSAGE_WIDTH)
		banner.Size = if phone and not sideGrid
			then UDim2.fromOffset(landscapeMessageWidth(bannerTop, bannerHeight), bannerHeight)
			else UDim2.new(bannerWidth / size.X, 0, 0, bannerHeight)
		banner.Position = UDim2.new(0.5, if phone and not sideGrid then 0 else bannerShift, 0, bannerTop)
		local toastTop = if banner.Visible then bannerGap + bannerHeight + messageGap else messageGap
		local toastAtBottom = compactLandscape and active ~= nil
		local toastWidth, toastShift = messageLane(messageTop + toastTop, toastHeight, size.X * 0.68, MIN_MESSAGE_WIDTH)
		toast.Size = if phone and not sideGrid
			then UDim2.fromOffset(landscapeMessageWidth(toastTop + messageTop, toastHeight), toastHeight)
			else UDim2.new(toastWidth / size.X, 0, 0, toastHeight)
		toast.Position = if toastAtBottom
			then UDim2.new(0.5, 0, 1, -toastHeight - 8)
			else UDim2.new(0.5, if phone and not sideGrid then 0 else toastShift, 0, messageTop + toastTop)
		local revealTop = messageTop + toastTop
		if toast.Visible and not toastAtBottom then
			revealTop += toastHeight + (if compactLandscape then 3 else Theme.MessageGap)
		end
		-- Keep the two lines above Drop on short landscape screens.
		revealTitle.Size = UDim2.new(1, 0, 0, revealTitleHeight)
		revealTitle.TextWrapped = not compactLandscape
		revealCash.Position = UDim2.fromOffset(0, revealTitleHeight)
		revealCash.Size = UDim2.new(1, 0, 0, revealCashHeight)
		local revealWidth, revealShift =
			messageLane(revealTop, revealHeight * REVEAL_POP_SCALE, size.X - 24, MIN_MESSAGE_WIDTH * REVEAL_POP_SCALE)
		reveal.Position = UDim2.new(0.5, revealShift, 0, revealTop)
		reveal.Size = UDim2.fromOffset(math.min(500, revealWidth / REVEAL_POP_SCALE), revealHeight)
		local modalTop = if portrait or (not phone and chaseClearance > 0)
			then messageTop + toastTop + toastHeight + 2
			elseif phone or not grid then 56
			else 0
		if reveal.Visible then
			modalTop = math.max(modalTop, revealTop + math.ceil(revealHeight * REVEAL_POP_SCALE) + 4)
		end
		modalLayer.Position = UDim2.fromOffset(0, modalTop)
		modalLayer.Size = UDim2.new(1, 0, 1, -modalTop)
	end

	local function playNextReveal()
		local nextReveal = revealQueue[1]
		if nextReveal and chaseClearance == 0 and not reveal.Visible then
			local effect = nextReveal.effect
			revealTitle.Text = string.format(
				'Nice! Your %s has the <font color="#%s">%s</font> effect!',
				nextReveal.bobaName,
				effect.color:ToHex(),
				effect.id
			)
			revealCash.Text = string.format("%gx cash", effect.incomeMultiplier)
			revealScale.Scale = 0.78
			revealTitle.TextTransparency = 0
			revealCash.TextTransparency = 0
			revealTitleStroke.Transparency = 0
			revealCashStroke.Transparency = 0
			reveal.Visible = true
			if not nextReveal.playedCue then
				nextReveal.playedCue = true
				deps.playEffectReveal()
			end
			revealPop:Play()
			revealTimer = task.delay(REVEAL_POP_TIME, function()
				revealSettle:Play()
				revealTimer = task.delay(REVEAL_SETTLE_TIME + REVEAL_HOLD_TIME, function()
					for _, tween in revealFades do
						tween:Play()
					end
					revealTimer = task.delay(REVEAL_FADE_TIME, function()
						revealTimer = nil
						stopReveal()
						table.remove(revealQueue, 1)
						playNextReveal()
					end)
				end)
			end)
		end
		layout()
	end
	hud:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	local insetChanged = GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(layout)

	local function updateBadge()
		if badge then
			badge.Visible = unread > 0
			badge.Text = tostring(unread)
		end
	end

	local function hideModal()
		if active then
			active.root.Visible = false
			if active == shaker then
				shaker.clearSelection()
			elseif active == inventory then
				inventory.resetSell()
			elseif active == codes then
				setRedeeming(nil)
			end
			active = nil
		end
	end

	local function closeModal()
		if active then
			hideModal()
			layout()
		end
	end

	local modals: { [string]: Modal } = {}
	local function openModal(key: string): boolean
		local modal = modals[key]
		if not modal then
			return false
		end
		if active == modal then
			return true
		end
		hideModal()
		active = modal
		layout()
		if modal == indexModal then
			unread = 0
			updateBadge()
		end
		modal.update(snapshot)
		modal.root.Visible = true
		return true
	end

	local function bindModal(label: string, order: number, color: Color3, modal: Modal): TextButton
		modals[label] = modal
		local button = Theme.menuButton(menuArea, label, color, 18)
		Theme.fitText(button, 18)
		button.LayoutOrder = order
		table.insert(menuButtons, button)
		button.Activated:Connect(function()
			if active == modal then
				closeModal()
			else
				openModal(label)
			end
		end)
		modal.close.Activated:Connect(closeModal)
		return button
	end

	bindModal("Shop", 1, palette.shop, shop)
	bindModal("Inventory", 2, palette.inventory, inventory)
	local indexBadge = Theme.badge(bindModal("Index", 3, palette.index, indexModal))
	indexBadge.Size = UDim2.fromOffset(20, 20)
	indexBadge.Position = UDim2.new(1, 5, 0, -5)
	badge = indexBadge
	bindModal("Rebirth", 4, palette.rebirth, rebirth)
	bindModal("Codes", 5, palette.codes, codes)
	bindModal("Settings", 6, palette.settings, settings)
	shopDismiss.Activated:Connect(closeModal)
	modals.Cafe = cafe
	cafe.close.Activated:Connect(closeModal)
	inventory.cafe.Activated:Connect(function()
		if active == inventory then
			openModal("Cafe")
		end
	end)
	modals.GearShop = gearShop
	gearShop.close.Activated:Connect(closeModal)
	modals.SpeedShop = speedShop
	speedShop.close.Activated:Connect(closeModal)
	modals.Sell = sell
	sell.close.Activated:Connect(closeModal)
	modals.Shaker = shaker
	shaker.close.Activated:Connect(closeModal)
	plus.Activated:Connect(function()
		openModal("SpeedShop")
	end)

	local escape = UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not gameProcessed and input.KeyCode == Enum.KeyCode.Escape then
			closeModal()
		end
	end)
	local function updateTutorial(): boolean
		local visible = not snapshot.tutorialDone and (not snapshot.carrying or deps.isInSafeZone())
		local changed = banner.Visible ~= visible
		banner.Visible = visible
		return changed
	end
	local tutorialPosition = RunService.Heartbeat:Connect(function()
		if snapshot.carrying and not snapshot.tutorialDone and updateTutorial() then
			layout()
		end
	end)
	gui.Destroying:Connect(function()
		escape:Disconnect()
		tutorialPosition:Disconnect()
		insetChanged:Disconnect()
		if toastTimer then
			task.cancel(toastTimer)
		end
		stopReveal()
		table.clear(revealQueue)
		revealPop:Destroy()
		revealSettle:Destroy()
		for _, tween in revealFades do
			tween:Destroy()
		end
		stopRush()
		popIn:Destroy()
		settle:Destroy()
		for _, tween in fades do
			tween:Destroy()
		end
	end)

	local function render(state: Theme.Snapshot)
		speed.Text = "Speed " .. Theme.formatSpeed(state.walkSpeed)
		cash.Text = Theme.money(state.cash)
		income.Text = "+" .. Theme.money(state.cashPerSecond) .. "/s"
		banner.Text = if state.carrying
			then "Place on an empty pedestal in YOUR CAFE!"
			else "Cross the line and grab a Boba!"
		updateTutorial()
		layout()
	end
	render(snapshot)

	return {
		pulseCash = pulseCash,
		pulseIncome = pulseIncome,
		pulseSpeed = pulseSpeed,
		destroy = function()
			table.clear(queued)
			table.clear(pending)
			gui:Destroy()
		end,
		openModal = openModal,
		showCodeResult = function(generation: number, payload: unknown)
			if generation ~= pendingCode then
				return
			end
			setRedeeming(nil)
			local reply = if type(payload) == "table" then payload :: { [string]: unknown } else nil
			local ok = if reply then reply.ok else nil
			local message = if reply then reply.message else nil
			if type(ok) == "boolean" and type(message) == "string" then
				codesMessage.Text = message
				codesMessage.TextColor3 = if ok then palette.cash else palette.warning
			else
				codesMessage.Text = "Something went wrong, try again."
				codesMessage.TextColor3 = palette.warning
			end
		end,
		setChaseClearance = function(pixels: number)
			chaseClearance = pixels
			if pixels > 0 and reveal.Visible then
				stopReveal()
			end
			playNextReveal()
		end,
		setShakeEnabled = function(enabled: boolean)
			displaySetting("cameraShake", enabled)
		end,
		update = function(state: Theme.Snapshot)
			if not welcomeReceived and state.offlineEarnings then
				welcomeReceived = true
				local panel = gui:FindFirstChild("WelcomeBackPopup")
				if panel and panel:IsA("GuiObject") then
					welcomePanel = panel
					welcomeAwaitingFit = true
					panel:GetPropertyChangedSignal("Visible"):Connect(function()
						welcomeShowing = panel.Visible
						welcomeAwaitingFit = false
						if not welcomeShowing then
							-- Keep a queued popup able to fit when the modal closes.
							for _, modal in modalLayer:GetChildren() do
								if modal:IsA("GuiObject") and modal.Visible then
									welcomeAwaitingFit = true
									break
								end
							end
						end
						layout()
					end)
					panel:GetPropertyChangedSignal("Size"):Connect(function()
						if panel.Visible then
							layout()
						end
					end)
				end
			end
			if receivedState and not snapshot.isRushHour and state.isRushHour then
				rushPending = true
				if not showingEvent then
					stopRush()
				end
			elseif not state.isRushHour and (not rush.Visible or showingEvent) then
				rushPending = false
			end
			if receivedState and snapshot.activeEvent ~= state.activeEvent then
				eventPending = EventCatalog.getEvent(state.activeEvent)
				eventAnnounced = false
				if showingEvent then
					stopRush()
				end
			end
			snapshot = state
			syncSettings(state.settings)
			for mutation, group in state.index do
				local seen = known[mutation] or {}
				known[mutation] = seen
				for id in group do
					if not seen[id] then
						seen[id] = true
						if receivedState and active ~= indexModal then
							unread += 1
						end
					end
				end
			end
			receivedState = true
			updateBadge()
			render(state)
			if active then
				active.update(state)
			end
		end,
		showEffectReveal = function(bobaId: string, effectId: string)
			local boba = Catalog.getBoba(bobaId)
			local effect = Catalog.getEffect(effectId)
			if boba and effect then
				table.insert(revealQueue, { bobaName = boba.name, effect = effect, playedCue = false })
				playNextReveal()
			end
		end,
		showToast = function(message: string)
			if toastTimer then
				task.cancel(toastTimer)
			end
			toast.Text = message
			toast.Visible = true
			layout()
			toastTimer = task.delay(3, function()
				toastTimer = nil
				toast.Visible = false
				layout()
			end)
		end,
	}
end

return HUDController
