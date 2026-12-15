--!strict
-- Клиент: только визуал и управление своей машиной. Клики по жиле и рычагу (ClickDetector)
-- и кнопки (ProximityPrompt) приходят на сервер сами, сервер всё проверяет.

local BeltFx = require(script.BeltFx)
local BuySound = require(script.BuySound)
local CarController = require(script.CarController)
local CombatFx = require(script.CombatFx)
local Dodge = require(script.Dodge)
local FenceFx = require(script.FenceFx)
local Hud = require(script.Hud)
local RhythmRing = require(script.RhythmRing)
local StationFx = require(script.StationFx)
local TheftFx = require(script.TheftFx)

RhythmRing.Start()
CarController.Start()
BuySound.Start()
task.spawn(StationFx.Start) -- ждёт Workspace.Plots, не держит остальной запуск
task.spawn(BeltFx.Start)
task.spawn(TheftFx.Start)
task.spawn(FenceFx.Start)
task.spawn(Hud.Start) -- ждёт Remotes от сервера
task.spawn(Dodge.Start)
CombatFx.Start()
