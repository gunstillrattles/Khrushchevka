--!strict
-- UpgradeService: кнопки апгрейдов на участке.
-- Кнопка = любой BasePart в папке Buttons с атрибутом UpgradeId (ключ из EconomyConfig.Upgrades).
-- Код сам вешает ProximityPrompt и табличку с уровнем и ценой. Цены — только из EconomyConfig.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)

type Button = {
	Part: BasePart,
	Id: string,
	Label: TextLabel,
	Prompt: ProximityPrompt,
}

local UpgradeService = {}

local buttonsOf: { [Model]: { Button } } = {}
local moneyConn: { [Model]: RBXScriptConnection } = {}
local purchaseListeners: { (plot: Model, player: Player, id: string, level: number) -> () } = {}
-- Серия покупок для звука: время прошлой покупки и номер в серии (слабые ключи — вышедший игрок уйдёт сам)
local lastBuyAt: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any
local buyStreak: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any

-- Подписка на покупку: fn(plot, player, id, newLevel)
function UpgradeService.OnPurchased(fn: (plot: Model, player: Player, id: string, level: number) -> ())
	table.insert(purchaseListeners, fn)
end

local COLOR_OK = Color3.fromRGB(120, 255, 140)
local COLOR_NO_MONEY = Color3.fromRGB(150, 150, 155) -- серый: красный занят кнопками декора
local COLOR_MAX = Color3.fromRGB(255, 210, 80)
local COLOR_FREE = Color3.fromRGB(200, 200, 200)

-- 12345678 → "12,345,678"
local function formatMoney(n: number): string
	local s = tostring(math.floor(n))
	local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (formatted:gsub("^,", ""))
end

local function makeButton(part: BasePart, id: string): Button
	local upgrade = Config.Upgrades[id]

	-- Цвет по категории: зелёный — фарм, синий — защита, красный — декор
	local category = upgrade.Category or "Farm"
	local color = Config.ButtonColors[category]
	if color then
		part.Color = color
	else
		warn("[UpgradeService] Неизвестная категория '" .. category .. "' у апгрейда " .. id)
	end

	local gui = Instance.new("BillboardGui")
	gui.Name = "UpgradeLabel"
	-- в studs; у апгрейдов с именами уровней третья строка — что даст следующий уровень
	gui.Size = UDim2.fromScale(9, if upgrade.LevelNames then 3.6 else 2.6)
	gui.StudsOffset = Vector3.new(0, 4, 0)
	gui.MaxDistance = 80
	gui.LightInfluence = 0

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
	label.BackgroundTransparency = 0.25
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = COLOR_FREE
	label.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.15, 0)
	corner.Parent = label

	gui.Parent = part

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Buy"
	prompt.ObjectText = upgrade.Name
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = Config.Tech.ButtonDistance
	prompt.RequiresLineOfSight = false
	prompt.Parent = part

	return { Part = part, Id = id, Label = label, Prompt = prompt }
end

-- Обновить таблички всех кнопок участка
function UpgradeService.Refresh(plot: Model)
	local owner = PlotManager.GetOwner(plot)
	for _, b in buttonsOf[plot] or {} do
		local u = Config.Upgrades[b.Id]
		if not owner then
			b.Label.Text = u.Name .. "\nunclaimed plot"
			b.Label.TextColor3 = COLOR_FREE
			b.Prompt.Enabled = false
			continue
		end

		local level = PlayerData.GetLevel(owner, b.Id)
		if level >= u.MaxLevel then
			b.Label.Text = string.format("%s\nlvl %d/%d · MAX", u.Name, level, u.MaxLevel)
			b.Label.TextColor3 = COLOR_MAX
			b.Prompt.Enabled = false
		else
			local cost = Config.Cost(b.Id, level + 1, PlayerData.GetRebirths(owner))
			local nextName = u.LevelNames and u.LevelNames[level + 1]
			if nextName then
				b.Label.Text = string.format("%s\nnext: %s\nlvl %d/%d · $%s", u.Name, nextName, level, u.MaxLevel, formatMoney(cost))
				b.Prompt.ObjectText = u.Name .. ": " .. nextName
			else
				b.Label.Text = string.format("%s\nlvl %d/%d · $%s", u.Name, level, u.MaxLevel, formatMoney(cost))
			end
			b.Label.TextColor3 = if PlayerData.GetMoney(owner) >= cost then COLOR_OK else COLOR_NO_MONEY
			b.Prompt.Enabled = true
		end
	end
end

-- Сообщить клиенту о покупке: BuyStreak — номер покупки в серии, BuySeq — счётчик (меняется всегда).
-- Клиент BuySound по BuySeq играет звук, тем громче, чем длиннее серия.
local function publishBuy(player: Player)
	local now = os.clock()
	local continues = now - (lastBuyAt[player] or -math.huge) <= Config.BuySound.StreakWindow
	local streak = if continues then (buyStreak[player] or 0) + 1 else 1
	lastBuyAt[player] = now
	buyStreak[player] = streak
	player:SetAttribute("BuyStreak", streak)
	local seq = player:GetAttribute("BuySeq")
	player:SetAttribute("BuySeq", (if typeof(seq) == "number" then seq else 0) + 1)
end

local function tryBuy(plot: Model, b: Button, player: Player)
	if PlotManager.GetOwner(plot) ~= player then
		return -- покупать может только хозяин
	end
	local u = Config.Upgrades[b.Id]
	local level = PlayerData.GetLevel(player, b.Id)
	if level >= u.MaxLevel then
		return
	end
	local cost = Config.Cost(b.Id, level + 1, PlayerData.GetRebirths(player))
	if not PlayerData.TrySpend(player, cost) then
		return
	end
	PlayerData.SetLevel(player, b.Id, level + 1)
	publishBuy(player)
	UpgradeService.Refresh(plot)
	for _, fn in purchaseListeners do
		task.spawn(fn, plot, player, b.Id, level + 1)
	end
end

-- Хозяин занял участок: таблички следят за его деньгами
function UpgradeService.BindOwner(plot: Model, player: Player)
	UpgradeService.UnbindOwner(plot)
	local money = PlayerData.GetMoneyValue(player)
	if money then
		moneyConn[plot] = money.Changed:Connect(function()
			UpgradeService.Refresh(plot)
		end)
	end
	UpgradeService.Refresh(plot)
end

function UpgradeService.UnbindOwner(plot: Model)
	local conn = moneyConn[plot]
	if conn then
		conn:Disconnect()
		moneyConn[plot] = nil
	end
	UpgradeService.Refresh(plot)
end

function UpgradeService.Init()
	for _, plot in PlotManager.GetPlots() do
		local folder = plot:FindFirstChild("Buttons")
		if not folder then
			warn("[UpgradeService] У участка " .. plot.Name .. " нет папки Buttons")
			continue
		end
		local list: { Button } = {}
		for _, part in folder:GetChildren() do
			local id = part:GetAttribute("UpgradeId")
			if not part:IsA("BasePart") or typeof(id) ~= "string" then
				continue
			end
			if not Config.Upgrades[id] then
				warn("[UpgradeService] Неизвестный UpgradeId '" .. id .. "' у " .. part:GetFullName())
				continue
			end
			local b = makeButton(part, id)
			b.Prompt.Triggered:Connect(function(player)
				tryBuy(plot, b, player)
			end)
			table.insert(list, b)
		end
		buttonsOf[plot] = list
		UpgradeService.Refresh(plot)
	end
end

return UpgradeService
