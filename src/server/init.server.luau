--!strict
-- Точка входа сервера: настройка и порядок запуска сервисов.
-- Модули лежат рядом с этим файлом (Rojo делает их детьми скрипта Server).

local Players = game:GetService("Players")

local Collision = require(script.Collision)
local PlayerData = require(script.PlayerData)
local PlotManager = require(script.PlotManager)
local BunkerService = require(script.BunkerService)
local OverdriveService = require(script.OverdriveService)
local BeltService = require(script.BeltService)
local StationService = require(script.StationService)
local MiningService = require(script.MiningService)
local UpgradeService = require(script.UpgradeService)
local CarService = require(script.CarService)
local HeapService = require(script.HeapService)
local TempoLog = require(script.TempoLog)
local GateService = require(script.GateService)

Collision.Setup()
BunkerService.Init()
OverdriveService.Init()
BeltService.Init()
StationService.Init()
MiningService.Init()
UpgradeService.Init()
CarService.Init()
HeapService.Init()
TempoLog.Init()
GateService.Init()

-- Покупки, которые меняют не только формулы, но и объекты на участке
UpgradeService.OnPurchased(function(plot, _player, id, _level)
	if id == "wash" then
		StationService.Refresh(plot)
	elseif id == "bunker" then
		BunkerService.Refresh(plot)
	elseif id == "car" or id == "engine" or id == "loader" then
		CarService.ApplyUpgrades(plot)
	end
end)

-- Очистить всё состояние участка (вход нового хозяина / выход старого)
local function resetPlot(plot: Model)
	BeltService.ResetPlot(plot)
	StationService.Refresh(plot)
	BunkerService.ResetPlot(plot)
	OverdriveService.ResetPlot(plot)
	CarService.Despawn(plot)
end

local function onPlayerAdded(player: Player)
	PlayerData.OnPlayerAdded(player)
	Collision.WatchPlayer(player)
	local plot = PlotManager.OnPlayerAdded(player)
	if plot then
		resetPlot(plot)
		UpgradeService.BindOwner(plot, player)
		CarService.Spawn(plot, player)
	end
end

local function onPlayerRemoving(player: Player)
	local plot = PlotManager.OnPlayerRemoving(player)
	if plot then
		resetPlot(plot)
		UpgradeService.UnbindOwner(plot)
	end
	MiningService.OnPlayerRemoving(player)
	OverdriveService.OnPlayerRemoving(player)
	TempoLog.OnPlayerRemoving(player)
	PlayerData.OnPlayerRemoving(player)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
