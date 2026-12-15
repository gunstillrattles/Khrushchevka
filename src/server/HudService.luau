--!strict
-- HudService: кнопки на экране игрока (клиент — Hud). Единственный RemoteEvent проекта:
-- ReplicatedStorage.Remotes.HudAction. Клиент присылает только имя кнопки ("Home" | "Car"),
-- все проверки здесь; обратно по тому же событию уходит короткий текст для игрока (отказ или пояснение).
--
-- Home — телепорт на свой участок. Нельзя с рудой в руках, в машине, под оглушением и в чужом дворе:
--   иначе кнопка спасала бы вора от метлы и довозила краденое без риска.
-- Car — вызов машины в гараж из любого места. Угнанная возвращается с задержкой Theft.RecallDelay
--   (CarTheftService), перезарядка кнопки этому вызову не мешает.
-- Перезарядка: атрибуты игрока HomeReadyAt / CarReadyAt (время сервера), клиент рисует по ним отсчёт.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local CarService = require(script.Parent.CarService)
local PlotManager = require(script.Parent.PlotManager)
local TheftService = require(script.Parent.TheftService)

local MIN_GAP = 0.2 -- секунд между запросами одного игрока, чаще — молча отбрасываем

local HudService = {}

local lastRequest: { [Player]: number } = {}

-- Сколько секунд осталось до готовности кнопки (0 — готова)
local function cooldownLeft(player: Player, attribute: string): number
	local readyAt = player:GetAttribute(attribute)
	return if typeof(readyAt) == "number" then math.max(0, readyAt - workspace:GetServerTimeNow()) else 0
end

local function startCooldown(player: Player, attribute: string, seconds: number)
	player:SetAttribute(attribute, workspace:GetServerTimeNow() + seconds)
end

-- Стоит ли игрок во дворе другого игрока (InYard пишет FenceService)
local function inForeignYard(player: Player): boolean
	local yard = player:GetAttribute("InYard")
	if typeof(yard) ~= "string" then
		return false
	end
	for _, plot in PlotManager.GetPlots() do
		if plot.Name == yard then
			local owner = PlotManager.GetOwner(plot)
			return owner ~= nil and owner ~= player
		end
	end
	return false
end

-- Обработчики возвращают текст для игрока или nil, если сказать нечего

local function goHome(player: Player): string?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (humanoid and humanoid.Health > 0) then
		return nil
	end
	if not PlotManager.GetPlot(player) then
		return "You don't have a plot yet"
	end
	if TheftService.IsCarrying(player) then
		return "You can't teleport with coal in your hands"
	end
	if TheftService.IsStunned(player) then
		return "You are stunned!"
	end
	if humanoid.SeatPart then
		return "Get out of the car first" -- иначе вместе с игроком телепортируется и машина с грузом
	end
	if inForeignYard(player) then
		return "Leave this yard first"
	end
	local left = cooldownLeft(player, "HomeReadyAt")
	if left > 0 then
		return string.format("Home is ready in %d s", math.ceil(left))
	end
	startCooldown(player, "HomeReadyAt", Config.Hud.HomeCooldown)
	PlotManager.TeleportHome(player)
	return nil
end

local function callCar(player: Player): string?
	local plot = PlotManager.GetPlot(player)
	local s = plot and CarService.GetState(plot)
	if not (plot and s) then
		return "You don't have a car yet"
	end
	if s.Driver == player then
		return "You are already driving it"
	end
	if s.Thief then
		if s.RecallAt then
			return "Your car is already on its way back"
		end
		CarService.Recall(plot, player)
		startCooldown(player, "CarReadyAt", Config.Theft.RecallDelay)
		return string.format("Car stolen! It will be back in %d s", Config.Theft.RecallDelay)
	end
	local left = cooldownLeft(player, "CarReadyAt")
	if left > 0 then
		return string.format("Car is ready in %d s", math.ceil(left))
	end
	startCooldown(player, "CarReadyAt", Config.Hud.CarCooldown)
	CarService.Recall(plot, player)
	return "Your car is in the garage"
end

local actions: { [string]: (player: Player) -> string? } = {
	Home = goHome,
	Car = callCar,
}

function HudService.OnPlayerRemoving(player: Player)
	lastRequest[player] = nil
end

function HudService.Init()
	local folder = Instance.new("Folder")
	folder.Name = "Remotes"
	local remote = Instance.new("RemoteEvent")
	remote.Name = "HudAction"
	remote.Parent = folder
	folder.Parent = ReplicatedStorage

	remote.OnServerEvent:Connect(function(player: Player, name: unknown)
		local action = if typeof(name) == "string" then actions[name] else nil
		if not action then
			return
		end
		local now = os.clock()
		if now - (lastRequest[player] or -math.huge) < MIN_GAP then
			return
		end
		lastRequest[player] = now
		local text = action(player)
		if text then
			remote:FireClient(player, text)
		end
	end)
end

return HudService
