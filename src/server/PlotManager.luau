--!strict
-- PlotManager: выдаёт игроку свободный участок (Workspace.Plots.*), пишет атрибут
-- OwnerUserId в модель участка и телепортирует хозяина на Spawn при каждом спавне.
-- Весь остальной код работает от модели участка, а не от фиксированных путей.

local Players = game:GetService("Players")

local PlotManager = {}

local plotsFolder = workspace:WaitForChild("Plots")
local plotOf: { [Player]: Model } = {}

-- Все участки, отсортированные по имени (Plot1, Plot2, ...)
function PlotManager.GetPlots(): { Model }
	local list: { Model } = {}
	for _, child in plotsFolder:GetChildren() do
		if child:IsA("Model") then
			table.insert(list, child)
		end
	end
	table.sort(list, function(a, b)
		return a.Name < b.Name
	end)
	return list
end

function PlotManager.GetPlot(player: Player): Model?
	return plotOf[player]
end

-- Хозяин участка (или nil, если участок свободен / хозяин вышел)
function PlotManager.GetOwner(plot: Model): Player?
	local userId = plot:GetAttribute("OwnerUserId")
	if typeof(userId) ~= "number" or userId == 0 then
		return nil
	end
	return Players:GetPlayerByUserId(userId)
end

local function teleportToPlot(player: Player, character: Model)
	local plot = plotOf[player]
	local spawn = plot and plot:FindFirstChild("Spawn")
	if not (spawn and spawn:IsA("BasePart")) then
		return
	end
	character:WaitForChild("HumanoidRootPart", 5)
	task.wait() -- даём движку закончить стандартный спавн, иначе он перезапишет позицию
	if character.Parent and plotOf[player] == plot then
		character:PivotTo(spawn.CFrame + Vector3.new(0, 4, 0))
	end
end

-- Телепорт хозяина на Spawn своего участка (кнопка Home; можно ли — проверяет HudService)
function PlotManager.TeleportHome(player: Player)
	local character = player.Character
	if character then
		teleportToPlot(player, character)
	end
end

-- Выдать участок. Возвращает участок или nil, если свободных нет.
function PlotManager.OnPlayerAdded(player: Player): Model?
	local free: Model? = nil
	for _, plot in PlotManager.GetPlots() do
		if (plot:GetAttribute("OwnerUserId") or 0) == 0 then
			free = plot
			break
		end
	end
	if not free then
		warn("[PlotManager] Нет свободного участка для " .. player.Name)
		return nil
	end

	free:SetAttribute("OwnerUserId", player.UserId)
	plotOf[player] = free
	-- Свой участок всегда загружен у хозяина (StreamingEnabled; у модели ModelStreamingMode = PersistentPerPlayer)
	free:AddPersistentPlayer(player)

	player.CharacterAdded:Connect(function(character)
		teleportToPlot(player, character)
	end)
	if player.Character then
		task.spawn(teleportToPlot, player, player.Character)
	end
	return free
end

-- Освободить участок. Возвращает освобождённый участок (для очистки).
function PlotManager.OnPlayerRemoving(player: Player): Model?
	local plot = plotOf[player]
	if not plot then
		return nil
	end
	plotOf[player] = nil
	plot:SetAttribute("OwnerUserId", 0)
	-- При выходе игрок часто уже удалён из игры, и RemovePersistentPlayer бросает ошибку
	-- («player isn't in datamodel»). Она не должна обрывать очистку участка.
	pcall(plot.RemovePersistentPlayer, plot, player)
	return plot
end

return PlotManager
