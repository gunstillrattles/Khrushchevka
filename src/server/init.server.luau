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
local TheftService = require(script.TheftService)
local BollardService = require(script.BollardService)
local CombatService = require(script.CombatService)
local CarTheftService = require(script.CarTheftService)
local FenceService = require(script.FenceService)
local TempoLog = require(script.TempoLog)
local GateService = require(script.GateService)
local HudService = require(script.HudService)

Collision.Setup()
HudService.Init() -- до CombatService: создаёт папку Remotes
BunkerService.Init()
OverdriveService.Init()
BeltService.Init()
StationService.Init()
MiningService.Init()
UpgradeService.Init()
CarService.Init()
HeapService.Init()
TheftService.Init()
CombatService.Init()
BollardService.Init()
CarTheftService.Init()
FenceService.Init()
TempoLog.Init()
GateService.Init()

-- Покупки, которые меняют не только формулы, но и объекты на участке
UpgradeService.OnPurchased(function(plot, player, id, _level)
	if id == "wash" then
		StationService.Refresh(plot)
	elseif id == "bunker" then
		BunkerService.Refresh(plot)
	elseif id == "car" or id == "engine" or id == "loader" then
		CarService.ApplyUpgrades(plot)
	elseif id == "weapon" then
		CombatService.GiveWeapons(player)
	elseif id == "bollards" then
		BollardService.Refresh(plot)
	elseif id == "fence" or id == "guard" then
		FenceService.Refresh(plot)
	end
end)

-- Очистить всё состояние участка (вход нового хозяина / выход старого)
local function resetPlot(plot: Model)
	BeltService.ResetPlot(plot)
	StationService.Refresh(plot)
	BunkerService.ResetPlot(plot)
	OverdriveService.ResetPlot(plot)
	CarService.Despawn(plot)
	BollardService.Refresh(plot) -- новый хозяин столбы ещё не купил
	FenceService.Refresh(plot) -- и забор тоже
end

local function onPlayerAdded(player: Player)
	PlayerData.OnPlayerAdded(player)
	Collision.WatchPlayer(player)
	TheftService.OnPlayerAdded(player)
	CombatService.OnPlayerAdded(player)
	FenceService.OnPlayerAdded(player)
	local plot = PlotManager.OnPlayerAdded(player)
	if plot then
		resetPlot(plot)
		UpgradeService.BindOwner(plot, player)
		CarService.Spawn(plot, player)
	end
end

local function onPlayerRemoving(player: Player)
	TheftService.OnPlayerRemoving(player) -- до PlayerData: вышел с чужой рудой — цена хозяину
	local plot = PlotManager.OnPlayerRemoving(player)
	if plot then
		resetPlot(plot)
		UpgradeService.UnbindOwner(plot)
	end
	MiningService.OnPlayerRemoving(player)
	CombatService.OnPlayerRemoving(player)
	FenceService.OnPlayerRemoving(player)
	OverdriveService.OnPlayerRemoving(player)
	TempoLog.OnPlayerRemoving(player)
	HudService.OnPlayerRemoving(player)
	PlayerData.OnPlayerRemoving(player)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
