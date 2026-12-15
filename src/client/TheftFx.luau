--!strict
-- TheftFx: визуал кражи (только клиент; все проверки делает сервер, TheftService).
--  * Подсказки: Steal не видна на пачках своего участка и пока руки заняты; Pick up — пока руки заняты;
--    Deposit видна только у своего приёмника и только с рудой в руках. Сервер всё равно проверяет сам.
--  * Хозяин видит красный контур сквозь стены на том, кто несёт его руду (атрибут CarryingFrom
--    на персонаже), и надпись THIEF! вверху экрана.
--  * Сдал руду в свой приёмник — всплывает «+$…» (атрибуты DepositValue / DepositSeq).
--  * Угон машины (B8): у чужой машины подсказка F называется Steal car и видна, только пока в багажнике
--    есть руда; хозяин видит угнанную машину красным контуром сквозь стены (атрибут StolenBy) и надпись
--    CAR THIEF!; вор — куда ехать; довёз — «+N coal» (атрибуты CarLootOre / CarLootSeq).
--  * Надписи сервера (забор сломан, калитку взломали, лазеры): атрибуты игрока AlertText / AlertSeq.

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("EconomyConfig"))

local player = Players.LocalPlayer

local THIEF_COLOR = Color3.fromRGB(255, 50, 50)

local TheftFx = {}

-- Обычная таблица, не слабая: обёртка экземпляра, на которую не ссылается Lua, уходит в сборку мусора,
-- и запись слабой таблицы пропадает, хотя подсказка жива (тест 2026-12-11: Deposit не включалась).
-- Удалённые подсказки убираем по Destroying.
local prompts: { [ProximityPrompt]: boolean } = {}
local gui: ScreenGui
local banner: TextLabel
local bannerToken = 0

local function myPlot(): Instance?
	local plots = workspace:FindFirstChild("Plots")
	if not plots then
		return nil
	end
	for _, plot in plots:GetChildren() do
		if plot:GetAttribute("OwnerUserId") == player.UserId then
			return plot
		end
	end
	return nil
end

local function iAmCarrying(): boolean
	local character = player.Character
	return character ~= nil and character:GetAttribute("CarryingFrom") ~= nil
end

local function shouldShow(prompt: ProximityPrompt): boolean
	local carrying = iAmCarrying()
	local plot = myPlot()
	if prompt.Name == "StealPrompt" then
		return not carrying and not (plot ~= nil and prompt:IsDescendantOf(plot))
	elseif prompt.Name == "PickUpPrompt" then
		return not carrying
	elseif prompt.Name == "DepositPrompt" then
		return carrying and plot ~= nil and prompt:IsDescendantOf(plot)
	end
	return true
end

local function refreshPrompts()
	for prompt in prompts do
		if prompt.Parent then
			prompt.Enabled = shouldShow(prompt)
		end
	end
end

local SIT_DISTANCE = 10 -- как у SitPrompt на сервере

-- Подсказка F у чужой машины: Steal car, только у гружёной (сервер всё равно проверит сам).
-- Enabled меняет сервер (сиденье занято), поэтому прячем через дистанцию — её сервер не трогает.
local function trackSitPrompt(prompt: ProximityPrompt)
	local car = prompt.Parent and prompt.Parent.Parent
	if not (car and car:IsA("Model")) then
		return
	end
	local function update()
		if car:GetAttribute("OwnerUserId") == player.UserId then
			prompt.ActionText = "Drive"
			prompt.MaxActivationDistance = SIT_DISTANCE
		else
			prompt.ActionText = "Steal car"
			local cargo = car:GetAttribute("Cargo")
			prompt.MaxActivationDistance = if typeof(cargo) == "number" and cargo > 0 then SIT_DISTANCE else 0
		end
	end
	car:GetAttributeChangedSignal("Cargo"):Connect(update)
	car:GetAttributeChangedSignal("OwnerUserId"):Connect(update)
	update()
end

local function trackPrompt(inst: Instance)
	if inst:IsA("ProximityPrompt") and (inst.Name == "StealPrompt" or inst.Name == "PickUpPrompt" or inst.Name == "DepositPrompt") then
		if prompts[inst] then
			return
		end
		prompts[inst] = true
		inst.Destroying:Once(function()
			prompts[inst] = nil
		end)
		inst.Enabled = shouldShow(inst)
	elseif inst:IsA("ProximityPrompt") and inst.Name == "SitPrompt" then
		trackSitPrompt(inst)
	end
end

-- Сколько я получу за эту руду: свою — её цену, чужую — по формуле от моего базового дохода
-- (как считает сервер, Config.StolenPackPayout)
local function myPayout(part: Instance, ore: number, stage: number, value: number): number
	if part:GetAttribute("OwnerUserId") == player.UserId then
		return value
	end
	local function lvl(id: string): number
		local v = player:GetAttribute("Lvl_" .. id)
		return if typeof(v) == "number" then v else 0
	end
	local rebirths = player:GetAttribute("Rebirths")
	return Config.StolenPackPayout(ore, stage, lvl("belt"), lvl("width"), if typeof(rebirths) == "number" then rebirths else 0)
end

local function lootLabel(part: Instance): string?
	local ore, stage, value = part:GetAttribute("Ore"), part:GetAttribute("Stage"), part:GetAttribute("Value")
	if typeof(ore) ~= "number" or typeof(stage) ~= "number" or typeof(value) ~= "number" then
		return nil
	end
	return Config.OreStageOf(stage).OreName .. " · $" .. Config.FormatMoney(myPayout(part, ore, stage, value))
end

-- Подсказка Steal стоит неподвижно у ленты; пока она видна, подписываем пачку, которую снимет сервер
-- (ближайшая к игроку пачка этого участка) и сколько за неё получу я
local function labelStealPrompt(prompt: ProximityPrompt)
	local plot: Instance? = prompt:FindFirstAncestorWhichIsA("Model")
	while plot and plot.Parent ~= workspace:FindFirstChild("Plots") do
		plot = plot.Parent
	end
	local ore = plot and plot:FindFirstChild("Ore")
	local shown = true
	local conn = prompt.PromptHidden:Once(function()
		shown = false
	end)
	while shown and prompt.Parent and ore do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local text = "Coal"
		if root and root:IsA("BasePart") then
			local best = Config.Theft.StealDistance + 4
			for _, p in ore:GetChildren() do
				if p:IsA("BasePart") then
					local d = (p.Position - root.Position).Magnitude
					local label = if d <= best then lootLabel(p) else nil
					if label then
						best = d
						text = label
					end
				end
			end
		end
		prompt.ObjectText = text
		task.wait(0.2)
	end
	conn:Disconnect()
end

------------------------------------------------------------------------------------------
-- Надписи

local function showBanner(text: string)
	bannerToken += 1
	local token = bannerToken
	banner.Text = text
	banner.Visible = true
	task.delay(3, function()
		if bannerToken == token then
			banner.Visible = false
		end
	end)
end

local function popDeposit()
	local value = player:GetAttribute("DepositValue")
	if typeof(value) ~= "number" then
		return
	end
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.42)
	label.Size = UDim2.fromScale(0.3, 0.07)
	label.BackgroundTransparency = 1
	label.TextScaled = true
	label.Font = Enum.Font.GothamBlack
	label.Text = "+$" .. Config.FormatMoney(value)
	label.TextColor3 = Color3.fromRGB(120, 255, 140)
	label.TextStrokeTransparency = 0.3
	label.Parent = gui
	local info = TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(label, info, { Position = UDim2.fromScale(0.5, 0.34), TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	task.delay(1.3, function()
		label:Destroy()
	end)
end

local function popCarLoot()
	local ore = player:GetAttribute("CarLootOre")
	if typeof(ore) == "number" then
		showBanner(string.format("+%d coal to your Overflow Bunker", ore))
	end
end

------------------------------------------------------------------------------------------
-- Угнанная машина

local function nameOf(userId: any): string
	local other = if typeof(userId) == "number" then Players:GetPlayerByUserId(userId) else nil
	return if other then other.DisplayName else "Someone"
end

local function watchCar(car: Instance)
	if not car:IsA("Model") then
		return
	end
	local function update()
		local thiefId = car:GetAttribute("StolenBy")
		local mine = car:GetAttribute("OwnerUserId") == player.UserId
		local hl = car:FindFirstChild("ThiefHighlight")
		local show = mine and thiefId ~= nil
		if show and not hl then
			local h = Instance.new("Highlight")
			h.Name = "ThiefHighlight"
			h.FillColor = THIEF_COLOR
			h.FillTransparency = 0.6
			h.OutlineColor = THIEF_COLOR
			h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			h.Parent = car -- локальный объект: видит только хозяин
			showBanner("CAR THIEF! " .. nameOf(thiefId) .. " stole your car")
		elseif not show and hl then
			hl:Destroy()
		end
		if thiefId == player.UserId then
			showBanner("Drive it to your yellow loading pad!")
		end
	end
	car:GetAttributeChangedSignal("StolenBy"):Connect(update)
	update()
end

------------------------------------------------------------------------------------------
-- Контур вора

local function watchCharacter(other: Player, character: Model)
	local function update()
		local from = character:GetAttribute("CarryingFrom")
		local isThief = other ~= player and from == player.UserId
		local hl = character:FindFirstChild("ThiefHighlight")
		if isThief and not hl then
			local h = Instance.new("Highlight")
			h.Name = "ThiefHighlight"
			h.FillColor = THIEF_COLOR
			h.FillTransparency = 0.6
			h.OutlineColor = THIEF_COLOR
			h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			h.Parent = character -- локальный объект: видит только хозяин руды
			showBanner("THIEF! " .. other.DisplayName .. " is stealing your coal")
		elseif not isThief and hl then
			hl:Destroy()
		end
		if other == player then
			refreshPrompts() -- у меня руки заняты / освободились
		end
	end
	character:GetAttributeChangedSignal("CarryingFrom"):Connect(update)
	update()
end

local function watchPlayer(other: Player)
	other.CharacterAdded:Connect(function(character)
		watchCharacter(other, character)
	end)
	if other.Character then
		watchCharacter(other, other.Character)
	end
end

------------------------------------------------------------------------------------------

function TheftFx.Start()
	gui = Instance.new("ScreenGui")
	gui.Name = "TheftGui"
	gui.ResetOnSpawn = false -- иначе пропадёт после респавна
	gui.Parent = player:WaitForChild("PlayerGui")

	banner = Instance.new("TextLabel")
	banner.Name = "Banner"
	banner.AnchorPoint = Vector2.new(0.5, 0)
	banner.Position = UDim2.fromScale(0.5, 0.08)
	banner.Size = UDim2.fromScale(0.5, 0.06)
	banner.BackgroundColor3 = Color3.fromRGB(40, 10, 10)
	banner.BackgroundTransparency = 0.25
	banner.TextScaled = true
	banner.Font = Enum.Font.GothamBlack
	banner.TextColor3 = THIEF_COLOR
	banner.Visible = false
	banner.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.2, 0)
	corner.Parent = banner

	player:GetAttributeChangedSignal("DepositSeq"):Connect(popDeposit)
	player:GetAttributeChangedSignal("CarLootSeq"):Connect(popCarLoot)
	player:GetAttributeChangedSignal("AlertSeq"):Connect(function()
		local text = player:GetAttribute("AlertText")
		if typeof(text) == "string" then
			showBanner(text)
		end
	end)
	ProximityPromptService.PromptShown:Connect(function(prompt)
		if prompt.Name == "StealPrompt" then
			task.spawn(labelStealPrompt, prompt)
		elseif prompt.Name == "PickUpPrompt" and prompt.Parent then
			-- Сервер подписал цену для хозяина; чужому показываем его выплату
			prompt.ObjectText = lootLabel(prompt.Parent) or prompt.ObjectText
		end
	end)

	task.spawn(function()
		local cars = workspace:WaitForChild("Cars")
		for _, car in cars:GetChildren() do
			watchCar(car)
		end
		cars.ChildAdded:Connect(watchCar)
	end)

	-- Подсказки приходят со стримингом в любой момент: ловим DescendantAdded
	for _, d in workspace:GetDescendants() do
		trackPrompt(d)
	end
	workspace.DescendantAdded:Connect(trackPrompt)

	-- Участок выдаётся сервером позже: пересчитать подсказки, когда сменится хозяин
	local plots = workspace:WaitForChild("Plots")
	local function watchPlot(plot: Instance)
		plot:GetAttributeChangedSignal("OwnerUserId"):Connect(refreshPrompts)
	end
	for _, plot in plots:GetChildren() do
		watchPlot(plot)
	end
	plots.ChildAdded:Connect(watchPlot)

	for _, other in Players:GetPlayers() do
		watchPlayer(other)
	end
	Players.PlayerAdded:Connect(watchPlayer)
end

return TheftFx
