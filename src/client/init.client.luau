--!strict
-- Клиент: только визуал и управление своей машиной. Клики по жиле и рычагу (ClickDetector)
-- и кнопки (ProximityPrompt) приходят на сервер сами, сервер всё проверяет.

local CarController = require(script.CarController)
local RhythmRing = require(script.RhythmRing)

RhythmRing.Start()
CarController.Start()
