--!strict
-- BunkerService: Бункер излишков участка. Руда, которая не влезла на ленту,
-- копится здесь числом (не деталями) до вместимости по уровню «Бункер излишков».
-- Сверх вместимости руда теряется. Выгрузку в машину (Take) использует неделя 3.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)

local BunkerService = {}

local stored: { [Model]: number } = {}
local labels: { [Model]: TextLabel } = {}

local function capacityOf(plot: Model): number
	local owner = PlotManager.GetOwner(plot)
	return if owner then Config.BunkerCapacity(PlayerData.GetLevel(owner, "bunker")) else 0
end

local function refresh(plot: Model)
	local amount = math.floor(stored[plot] or 0)
	local cap = capacityOf(plot)
	plot:SetAttribute("BunkerOre", amount)
	local label = labels[plot]
	if label then
		label.Text = string.format("Бункер излишков\n%d / %d", amount, cap)
		label.TextColor3 = if cap > 0 and amount >= cap then Color3.fromRGB(255, 110, 110) else Color3.fromRGB(255, 255, 255)
	end
end

-- Положить руду. Возвращает, сколько поместилось (остальное теряется).
function BunkerService.Add(plot: Model, ore: number): number
	if ore <= 0 or stored[plot] == nil then
		return 0
	end
	local free = math.max(0, capacityOf(plot) - stored[plot])
	local accepted = math.min(ore, free)
	if accepted > 0 then
		stored[plot] += accepted
		refresh(plot)
	end
	return accepted
end

-- Забрать до max руды (для машины в неделю 3). Возвращает, сколько забрали.
function BunkerService.Take(plot: Model, max: number): number
	local have = stored[plot] or 0
	local taken = math.min(have, max)
	stored[plot] = have - taken
	refresh(plot)
	return taken
end

function BunkerService.Get(plot: Model): number
	return stored[plot] or 0
end

function BunkerService.ResetPlot(plot: Model)
	if stored[plot] ~= nil then
		stored[plot] = 0
		refresh(plot)
	end
end

-- Обновить табличку (например, после покупки уровня бункера)
function BunkerService.Refresh(plot: Model)
	refresh(plot)
end

function BunkerService.Init()
	for _, plot in PlotManager.GetPlots() do
		local part = plot:FindFirstChild("Bunker")
		if not (part and part:IsA("BasePart")) then
			warn("[BunkerService] У участка " .. plot.Name .. " нет детали Bunker")
			continue
		end
		stored[plot] = 0

		local gui = Instance.new("BillboardGui")
		gui.Name = "BunkerLabel"
		gui.Size = UDim2.fromScale(8, 2.4)
		gui.StudsOffset = Vector3.new(0, part.Size.Y / 2 + 2, 0)
		gui.MaxDistance = 100
		gui.LightInfluence = 0

		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
		label.BackgroundTransparency = 0.25
		label.TextScaled = true
		label.Font = Enum.Font.GothamBold
		label.TextColor3 = Color3.fromRGB(255, 255, 255)
		label.Parent = gui
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.15, 0)
		corner.Parent = label

		gui.Parent = part
		labels[plot] = label
		refresh(plot)
	end
end

return BunkerService
