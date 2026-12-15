--!strict
-- Hud: интерфейс на экране игрока.
--  * слева — деньги, доход в секунду и кнопки Home / Car / Settings;
--  * снизу над инвентарём — Бункер излишков и запас разгона (только пока он есть);
--  * окно Settings — громкость и эффекты (модуль Settings).
-- Home и Car только просят сервер (Remotes.HudAction), решает HudService; его ответ показываем строкой.
-- Отсчёт на кнопках — по атрибутам игрока HomeReadyAt / CarReadyAt (время сервера).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("EconomyConfig"))
local Settings = require(script.Parent.Settings)

local player = Players.LocalPlayer

local PANEL = Color3.fromRGB(24, 24, 30)
local WHITE = Color3.fromRGB(255, 255, 255)
local MONEY = Color3.fromRGB(120, 255, 140)
local RED = Color3.fromRGB(255, 110, 110)
local GREEN_BUTTON = Color3.fromRGB(60, 170, 80)
local BLUE_BUTTON = Color3.fromRGB(50, 120, 230)
local GREY_BUTTON = Color3.fromRGB(90, 94, 108)
local RED_BUTTON = Color3.fromRGB(210, 60, 60)

local INCOME_WINDOW = 10 -- доход в секунду — среднее за столько секунд
local TOAST_TIME = 2.5
local SHORT_SCREEN = 500 -- экран ниже этого (пикселей) — телефон, повёрнутый боком

local Hud = {}

------------------------------------------------------------------------------------------
-- Детали интерфейса

local function round(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function makeLabel(parent: Instance, name: string, size: UDim2, textSize: number, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.Size = size
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = textSize
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.4
	label.Text = ""
	label.Parent = parent
	return label
end

local function makeButton(parent: Instance, name: string, size: UDim2, color: Color3, text: string): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.Size = size
	button.BackgroundColor3 = color
	button.Font = Enum.Font.GothamBold
	button.TextSize = 20
	button.TextColor3 = WHITE
	button.Text = text
	button.Parent = parent
	round(button, 10)
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = Color3.new(0, 0, 0)
	stroke.Transparency = 0.5
	stroke.Thickness = 2
	stroke.Parent = button
	return button
end

local function list(parent: Instance, direction: Enum.FillDirection, gap: number): UIListLayout
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = direction
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, gap)
	layout.Parent = parent
	return layout
end

-- Плашка с текстом, ширина по тексту
local function makePill(parent: Instance, name: string): TextLabel
	local label = makeLabel(parent, name, UDim2.fromOffset(0, 30), 17, WHITE)
	label.AutomaticSize = Enum.AutomaticSize.X
	label.BackgroundTransparency = 0.3
	label.BackgroundColor3 = PANEL
	round(label, 8)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 12)
	padding.PaddingRight = UDim.new(0, 12)
	padding.Parent = label
	return label
end

local function formatTime(seconds: number): string
	local total = math.ceil(seconds)
	return string.format("%d:%02d", total // 60, total % 60)
end

local function numberAttribute(inst: Instance, name: string): number
	local value = inst:GetAttribute(name)
	return if typeof(value) == "number" then value else 0
end

local function myPlot(): Instance?
	local plots = workspace:FindFirstChild("Plots")
	if plots then
		for _, plot in plots:GetChildren() do
			if plot:GetAttribute("OwnerUserId") == player.UserId then
				return plot
			end
		end
	end
	return nil
end

------------------------------------------------------------------------------------------
-- Окно настроек

local function makeSettings(gui: ScreenGui): Frame
	local panel = Instance.new("Frame")
	panel.Name = "SettingsPanel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(340, 190)
	panel.BackgroundColor3 = PANEL
	panel.BackgroundTransparency = 0.1
	panel.Active = true -- клик по окну не уходит в мир (жила, рычаг)
	panel.Visible = false
	panel.Parent = gui
	round(panel, 14)

	local title = makeLabel(panel, "Title", UDim2.new(1, -80, 0, 48), 22, WHITE)
	title.Position = UDim2.fromOffset(20, 4)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = "Settings"

	local close = makeButton(panel, "Close", UDim2.fromOffset(44, 44), RED_BUTTON, "X")
	close.AnchorPoint = Vector2.new(1, 0)
	close.Position = UDim2.new(1, -8, 0, 8)
	close.Activated:Connect(function()
		panel.Visible = false
	end)

	local function rowLabel(text: string, y: number)
		local label = makeLabel(panel, text .. "Label", UDim2.fromOffset(110, 48), 18, WHITE)
		label.Position = UDim2.fromOffset(20, y)
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.Text = text
	end

	rowLabel("Sound", 66)
	local minus = makeButton(panel, "VolumeDown", UDim2.fromOffset(48, 48), GREY_BUTTON, "-")
	minus.Position = UDim2.fromOffset(140, 66)
	local volume = makeLabel(panel, "Volume", UDim2.fromOffset(80, 48), 18, WHITE)
	volume.Position = UDim2.fromOffset(190, 66)
	local plus = makeButton(panel, "VolumeUp", UDim2.fromOffset(48, 48), GREY_BUTTON, "+")
	plus.Position = UDim2.fromOffset(272, 66)

	rowLabel("Effects", 126)
	local effects = makeButton(panel, "Effects", UDim2.fromOffset(180, 48), GREEN_BUTTON, "ON")
	effects.Position = UDim2.fromOffset(140, 126)

	local function refresh()
		volume.Text = string.format("%d%%", math.round(Settings.Volume * 100))
		effects.Text = if Settings.Effects then "ON" else "OFF"
		effects.BackgroundColor3 = if Settings.Effects then GREEN_BUTTON else GREY_BUTTON
	end
	minus.Activated:Connect(function()
		Settings.SetVolume(Settings.Volume - 0.1)
	end)
	plus.Activated:Connect(function()
		Settings.SetVolume(Settings.Volume + 0.1)
	end)
	effects.Activated:Connect(function()
		Settings.SetEffects(not Settings.Effects)
	end)
	Settings.OnChanged(refresh)
	refresh()
	return panel
end

------------------------------------------------------------------------------------------
-- Деньги и доход в секунду

local function watchMoney(moneyLabel: TextLabel, incomeLabel: TextLabel)
	local leaderstats = player:WaitForChild("leaderstats")
	local money = leaderstats:WaitForChild("Money") :: IntValue

	local gains: { { At: number, Amount: number } } = {}
	local last = money.Value
	local function show()
		moneyLabel.Text = "$" .. Config.FormatMoney(money.Value)
	end
	money.Changed:Connect(function(value: number)
		-- Покупки (минус) в доход не идут
		if value > last then
			table.insert(gains, { At = os.clock(), Amount = value - last })
		end
		last = value
		show()
	end)
	show()

	while true do
		local now = os.clock()
		while gains[1] and now - gains[1].At > INCOME_WINDOW do
			table.remove(gains, 1)
		end
		local sum = 0
		for _, gain in gains do
			sum += gain.Amount
		end
		incomeLabel.Text = "+$" .. Config.FormatMoney(sum / INCOME_WINDOW) .. "/s"
		task.wait(0.5)
	end
end

------------------------------------------------------------------------------------------

function Hud.Start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "HudGui"
	gui.ResetOnSpawn = false -- иначе пропадёт после респавна
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	-- Левый столбик
	local column = Instance.new("Frame")
	column.Name = "Column"
	column.AnchorPoint = Vector2.new(0, 0.5)
	column.Position = UDim2.new(0, 12, 0.5, 0)
	column.Size = UDim2.fromOffset(160, 0)
	column.AutomaticSize = Enum.AutomaticSize.Y
	column.BackgroundTransparency = 1
	column.Parent = gui
	list(column, Enum.FillDirection.Vertical, 8)

	local moneyLabel = makeLabel(column, "Money", UDim2.new(1, 0, 0, 30), 28, MONEY)
	moneyLabel.Font = Enum.Font.GothamBlack
	moneyLabel.TextXAlignment = Enum.TextXAlignment.Left
	moneyLabel.LayoutOrder = 1
	local incomeLabel = makeLabel(column, "Income", UDim2.new(1, 0, 0, 18), 16, WHITE)
	incomeLabel.TextXAlignment = Enum.TextXAlignment.Left
	incomeLabel.LayoutOrder = 2

	local buttonSize = UDim2.new(1, 0, 0, 48)
	local home = makeButton(column, "Home", buttonSize, GREEN_BUTTON, "Home")
	home.LayoutOrder = 3
	local car = makeButton(column, "Car", buttonSize, BLUE_BUTTON, "Car")
	car.LayoutOrder = 4
	local settings = makeButton(column, "Settings", buttonSize, GREY_BUTTON, "Settings")
	settings.LayoutOrder = 5

	-- Нижняя строка: над инвентарём (оружие)
	local status = Instance.new("Frame")
	status.Name = "Status"
	status.AnchorPoint = Vector2.new(0.5, 1)
	status.Position = UDim2.new(0.5, 0, 1, -78)
	status.AutomaticSize = Enum.AutomaticSize.XY
	status.BackgroundTransparency = 1
	status.Parent = gui
	list(status, Enum.FillDirection.Horizontal, 8)
	local bunkerPill = makePill(status, "Bunker")
	bunkerPill.LayoutOrder = 1
	local boostPill = makePill(status, "Boost")
	boostPill.LayoutOrder = 2
	boostPill.TextColor3 = MONEY

	-- Ответ сервера
	local toast = makePill(gui, "Toast")
	toast.AnchorPoint = Vector2.new(0.5, 0)
	toast.Position = UDim2.fromScale(0.5, 0.68)
	toast.Visible = false

	local panel = makeSettings(gui)
	settings.Activated:Connect(function()
		panel.Visible = not panel.Visible
	end)

	-- Размер под экран; на сенсорном кнопки не меньше 44 пикселей
	local scales: { UIScale } = {}
	for _, target in { column, status, toast, panel } :: { GuiObject } do
		local scale = Instance.new("UIScale")
		scale.Parent = target
		table.insert(scales, scale)
	end
	local function resize()
		local touch = UserInputService.PreferredInput == Enum.PreferredInput.Touch
		local factor = math.clamp(gui.AbsoluteSize.Y / 800, if touch then 0.92 else 0.75, 1.4)
		for _, scale in scales do
			scale.Scale = factor
		end
		-- На телефоне боком по центру слева джойстик: столбик прижимаем к верху
		local top = touch and gui.AbsoluteSize.Y < SHORT_SCREEN
		column.AnchorPoint = Vector2.new(0, if top then 0 else 0.5)
		column.Position = if top then UDim2.fromOffset(12, 2) else UDim2.new(0, 12, 0.5, 0)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(resize)
	gui.Parent = player:WaitForChild("PlayerGui")
	resize()

	task.spawn(watchMoney, moneyLabel, incomeLabel)

	-- Перезарядка на кнопках, бункер, разгон
	local function cooldownText(title: string, attribute: string): string
		local left = numberAttribute(player, attribute) - workspace:GetServerTimeNow()
		return if left > 0 then string.format("%s %ds", title, math.ceil(left)) else title
	end
	local function refresh()
		home.Text = cooldownText("Home", "HomeReadyAt")
		home.BackgroundTransparency = if home.Text == "Home" then 0 else 0.5
		car.Text = cooldownText("Car", "CarReadyAt")
		car.BackgroundTransparency = if car.Text == "Car" then 0 else 0.5

		local plot = myPlot()
		status.Visible = plot ~= nil
		if plot then
			local ore = numberAttribute(plot, "BunkerOre")
			local capacity = Config.BunkerCapacity(numberAttribute(player, "Lvl_bunker"))
			bunkerPill.Text = string.format("Bunker %d/%d", ore, capacity)
			bunkerPill.TextColor3 = if ore >= capacity then RED else WHITE
			local boost = numberAttribute(plot, "OverdriveSeconds")
			boostPill.Visible = boost > 0
			boostPill.Text = "Boost " .. formatTime(boost)
		end
	end
	task.spawn(function()
		while true do
			refresh()
			task.wait(0.25)
		end
	end)

	-- Связь с сервером
	local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("HudAction") :: RemoteEvent
	home.Activated:Connect(function()
		remote:FireServer("Home")
	end)
	car.Activated:Connect(function()
		remote:FireServer("Car")
	end)

	local toastToken = 0
	remote.OnClientEvent:Connect(function(text: string)
		toastToken += 1
		local token = toastToken
		toast.Text = text
		toast.TextTransparency = 0
		toast.BackgroundTransparency = 0.3
		toast.TextStrokeTransparency = 0.4
		toast.Visible = true
		task.wait(TOAST_TIME)
		if token ~= toastToken then
			return
		end
		local fade = TweenService:Create(toast, TweenInfo.new(0.3), {
			TextTransparency = 1,
			BackgroundTransparency = 1,
			TextStrokeTransparency = 1,
		})
		fade:Play()
		fade.Completed:Wait()
		if token == toastToken then
			toast.Visible = false
		end
	end)
end

return Hud
