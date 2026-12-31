--!strict

local UserInputService = game:GetService("UserInputService")
local Theme = require(script.Parent.UITheme)

type Popup = {
	update: (Theme.Snapshot) -> (),
	destroy: () -> (),
}

local WelcomeBackPopup = {}
local GAP = 5

local function formatTime(secondsAway: number): string
	local seconds = math.floor(secondsAway)
	local hours = math.floor(seconds / 3600)
	local minutes = math.floor(seconds / 60) % 60
	if hours > 0 then
		return if minutes > 0 then string.format("%dh %dm", hours, minutes) else string.format("%dh", hours)
	elseif minutes > 0 then
		return string.format("%dm", minutes)
	end
	return string.format("%ds", seconds)
end

function WelcomeBackPopup.start(playerGui: PlayerGui): Popup
	local gui = playerGui:FindFirstChild("BobaHUD") :: ScreenGui
	local hud = gui:FindFirstChild("HUD") :: Frame
	local modals = gui:FindFirstChild("Modals") :: Frame
	local messages = gui:FindFirstChild("Messages") :: Frame
	local menu = gui:FindFirstChild("MenuArea") :: Frame
	local tutorial = hud:FindFirstChild("TutorialBanner") :: TextLabel
	local footer = hud:FindFirstChild("Footer") :: Frame
	local stats = footer:FindFirstChild("Stats") :: Frame
	local speed = stats:FindFirstChild("SpeedRow") :: Frame
	local heistControls = playerGui:FindFirstChild("HeistControls") :: ScreenGui
	local drop = heistControls:FindFirstChild("DropBoba") :: TextButton
	local urgency = playerGui:FindFirstChild("HeistUrgency") :: ScreenGui
	local run = urgency:FindFirstChild("RunBanner") :: TextLabel
	local chase = run:FindFirstChild("BaristaWarning") :: TextLabel

	local panel = Theme.panel(gui, "WelcomeBackPopup", Theme.Palette.body, 14, 4)
	panel.ZIndex = 2
	panel.Active = true
	panel.Visible = false
	local header = Theme.panel(panel, "Header", Theme.Palette.index, 12, 4)
	local sheen = Instance.new("UIGradient")
	sheen.Rotation = 26
	sheen.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(198, 214, 255)),
		ColorSequenceKeypoint.new(0.45, Color3.fromRGB(224, 235, 255)),
		ColorSequenceKeypoint.new(0.5, Color3.new(1, 1, 1)),
		ColorSequenceKeypoint.new(0.55, Color3.fromRGB(225, 238, 255)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(161, 183, 224)),
	})
	sheen.Parent = header
	local title = Theme.label(header, "WELCOME BACK!", 24)
	title.Position = UDim2.fromOffset(8, 0)
	title.Size = UDim2.new(1, -16, 1, 0)
	local titleLimit = Theme.fitText(title, 38)
	titleLimit.MinTextSize = 16
	local time = Theme.label(panel, "", 18)
	time.Name = "TimeAway"
	local timeLimit = Theme.fitText(time, 24)
	timeLimit.MinTextSize = 15
	local earnings = Theme.label(panel, "", 18)
	earnings.Name = "Earnings"
	earnings.TextColor3 = Theme.Palette.cash
	earnings.TextWrapped = true
	local earningsLimit = Theme.fitText(earnings, 26)
	earningsLimit.MinTextSize = 14
	local collect = Theme.button(panel, "Collect!", Theme.Palette.shop, 22)
	local collectLimit = Theme.fitText(collect, 28)

	local received = false
	local dismissed = false
	local connections: { RBXScriptConnection } = {}
	local modalConnections: { [GuiObject]: RBXScriptConnection } = {}

	local lowerControls: { GuiObject } = { stats, speed, drop }
	local watchedControls: { GuiObject } = { tutorial, menu, stats, speed, drop, run, chase }

	local function layout()
		if not received or dismissed then
			panel.Visible = false
			return
		end
		for modal in modalConnections do
			if modal.Parent == modals and modal.Visible then
				panel.Visible = false
				return
			end
		end

		local size = hud.AbsoluteSize
		local origin = hud.AbsolutePosition

		local top = GAP
		for _, message in { tutorial, run, chase } do
			if message.Visible then
				top = math.max(top, message.AbsolutePosition.Y + message.AbsoluteSize.Y - origin.Y + GAP)
			end
		end
		for _, message in messages:GetChildren() do
			if message:IsA("GuiObject") and message.Visible then
				-- Reserve the Rush and reveal pop without observing their animated UIScales.
				local y = message.Position.Y
				local h = message.Size.Y
				top = math.max(top, size.Y * (y.Scale + h.Scale) + y.Offset + h.Offset + 12)
			end
		end

		local bottom = size.Y - GAP
		local obstacles: { { left: number, right: number, top: number } } = {}
		local function reserve(left: number, width: number, y: number)
			table.insert(obstacles, { left = left - GAP, right = left + width + GAP, top = y - GAP })
		end
		for _, control in lowerControls do
			if control.Visible then
				reserve(
					control.AbsolutePosition.X - origin.X,
					control.AbsoluteSize.X,
					control.AbsolutePosition.Y - origin.Y
				)
			end
		end
		if UserInputService.TouchEnabled then
			local thumb = Theme.ThumbstickZone
			local jump = Theme.JumpZone
			local backpack = Theme.BackpackZone
			reserve(0, size.X * thumb.widthFraction, size.Y - Theme.thumbstickHeight(size))
			reserve(size.X - jump.width, jump.width, size.Y - jump.height)
			reserve(
				size.X * (1 - backpack.widthFraction) / 2,
				size.X * backpack.widthFraction,
				size.Y - backpack.height
			)
		end

		local menuLeft = menu.AbsolutePosition.X - origin.X - GAP
		local menuRight = menuLeft + menu.AbsoluteSize.X + 2 * GAP
		local menuTop = menu.AbsolutePosition.Y - origin.Y - GAP
		local menuBottom = menuTop + menu.AbsoluteSize.Y + 2 * GAP
		local portrait = size.X < Theme.PhoneWidth
		-- Try the largest layout at every viable position before reducing its size.
		for _, variant in
			{
				{
					width = if portrait then 344 else 460,
					height = if portrait then 204 else 236,
					header = 56,
					button = 54,
				},
				{ width = if portrait then 344 else 360, height = 148, header = 40, button = 46 },
				{ width = if portrait then 344 else 336, height = 116, header = 30, button = Theme.MinTouchTarget },
				{ width = 308, height = 78, header = 28, button = Theme.MinTouchTarget },
			}
		do
			local width = math.min(variant.width, size.X - 2 * GAP)
			if width < 245 then
				break
			end
			local center = (size.X - width) / 2
			local rightmost = size.X - GAP - width
			local candidates = { center }
			if menu.Visible and menuRight <= rightmost then
				table.insert(candidates, (menuRight + rightmost) / 2)
			end

			-- A change in horizontal clearance can open space above the controls.
			-- Try the nearest of those positions first when neither centered lane fits.
			local edges: { number } = { GAP, rightmost }
			local function addEdge(left: number)
				if left >= GAP and left <= rightmost then
					table.insert(edges, left)
				end
			end
			for _, obstacle in obstacles do
				addEdge(obstacle.left - width)
				addEdge(obstacle.right)
			end
			table.sort(edges, function(a, b)
				return math.abs(a - center) < math.abs(b - center)
			end)
			for _, left in edges do
				table.insert(candidates, left)
			end

			for _, left in candidates do
				local function crosses(startX: number, endX: number): boolean
					return left < endX and left + width > startX
				end
				local limit = bottom
				for _, obstacle in obstacles do
					if crosses(obstacle.left, obstacle.right) then
						limit = math.min(limit, obstacle.top)
					end
				end
				local compact = variant.header == 28
				local large = variant.header == 56
				local minHeight = if portrait and large
					then 190
					elseif portrait and not compact then 116
					else variant.height
				local height = math.min(variant.height, math.floor(limit - top))
				if height < minHeight then
					continue
				end
				local y = math.floor((top + limit - height) / 2)
				if menu.Visible and crosses(menuLeft, menuRight) and y < menuBottom and y + height > menuTop then
					local above = menuTop - height
					if above >= top and (menuBottom + height > limit or y - above <= menuBottom - y) then
						y = above
					elseif menuBottom + height <= limit then
						y = menuBottom
					else
						continue
					end
				end

				local padding = if large then 16 else 8
				local textWidth = if compact then width - 114 else width - 2 * padding
				local headerHeight = if height < variant.height and not large
					then math.min(variant.header, height - 88)
					else variant.header
				local timeTop = headerHeight
					+ (if large then 10 + math.max(0, height - 204) / 4 elseif compact then 0 else 2)
				local timeHeight = if large then 32 elseif height >= 148 then 24 else 18
				local earningsTop = timeTop + timeHeight
				local buttonTop = if compact
					then 31
					else height - variant.button - (if height < 148 then 4 else padding)
				panel.Position = UDim2.fromOffset(left, y)
				panel.Size = UDim2.fromOffset(width, height)
				header.Size = UDim2.new(1, 0, 0, headerHeight)
				titleLimit.MaxTextSize = if large then 38 elseif compact then 24 else 30
				timeLimit.MaxTextSize = if large then 24 else 18
				earningsLimit.MaxTextSize = if large then 26 else 18
				collectLimit.MaxTextSize = if large then 28 else 22
				time.Position = UDim2.fromOffset(padding, timeTop)
				time.Size = UDim2.fromOffset(textWidth, timeHeight)
				earnings.Position = UDim2.fromOffset(padding, earningsTop)
				earnings.Size = UDim2.fromOffset(textWidth, if compact then 32 else buttonTop - earningsTop - 2)
				collect.Position = if compact
					then UDim2.new(1, -102, 0, buttonTop)
					else UDim2.fromOffset(padding, buttonTop)
				collect.Size = UDim2.fromOffset(if compact then 96 else textWidth, variant.button)
				panel.Visible = true
				return
			end
		end
		panel.Visible = false
	end

	local function watch(guiObject: GuiObject, properties: { string })
		for _, property in properties do
			table.insert(connections, guiObject:GetPropertyChangedSignal(property):Connect(layout))
		end
	end
	watch(hud, { "AbsolutePosition", "AbsoluteSize" })
	for _, object in watchedControls do
		watch(object, { "Visible", "AbsolutePosition", "AbsoluteSize" })
	end
	for _, message in messages:GetChildren() do
		if message:IsA("GuiObject") then
			watch(message, { "Visible", "Position", "Size" })
		end
	end
	table.insert(connections, UserInputService:GetPropertyChangedSignal("TouchEnabled"):Connect(layout))

	local function trackModal(child: Instance)
		if child:IsA("GuiObject") and child.Parent == modals and not modalConnections[child] then
			modalConnections[child] = child:GetPropertyChangedSignal("Visible"):Connect(layout)
		end
	end
	for _, child in modals:GetChildren() do
		trackModal(child)
	end
	table.insert(
		connections,
		modals.ChildAdded:Connect(function(child)
			trackModal(child)
			layout()
		end)
	)
	table.insert(
		connections,
		modals.ChildRemoved:Connect(function(child)
			if child:IsA("GuiObject") and child.Parent ~= modals then
				local connection = modalConnections[child]
				if connection then
					connection:Disconnect()
					modalConnections[child] = nil
				end
			end
			layout()
		end)
	)
	table.insert(
		connections,
		collect.Activated:Connect(function()
			if panel.Visible then
				dismissed = true
				layout()
			end
		end)
	)

	return {
		update = function(snapshot)
			local offline = snapshot.offlineEarnings
			if received or not offline then
				return
			end
			received = true
			time.Text = "You were away " .. formatTime(offline.secondsAway)
			earnings.Text = "Your Bobas earned " .. Theme.money(offline.amount)
			layout()
		end,
		destroy = function()
			for _, connection in connections do
				connection:Disconnect()
			end
			for _, connection in modalConnections do
				connection:Disconnect()
			end
			panel:Destroy()
		end,
	}
end

return WelcomeBackPopup
