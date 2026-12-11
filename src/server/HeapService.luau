--!strict
-- HeapService: Общая угольная куча (Workspace.Map.Heap).
-- Машина с грузом въехала в UnloadZone → сервер проверяет рейс и платит
-- руда × цена руды × 1.25. Рейс не засчитывается, если машина была быстрее,
-- чем позволяет Движок (флаг от CarService) или доехала быстрее минимального времени дороги.
-- Куча растёт от всей руды, сданной на сервере. Угнанную машину (B8) куча не принимает.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local CarService = require(script.Parent.CarService)
local PlayerData = require(script.Parent.PlayerData)

local HeapService = {}

local totalOre = 0

local function growPile(pile: BasePart, baseSize: Vector3, basePos: Vector3)
	-- Плавный рост: ×1 → ×2.5 по мере сдачи руды на сервере
	local scale = math.min(2.5, 1 + math.log10(1 + totalOre / 50) * 0.5)
	pile.Size = baseSize * scale
	pile.Position = basePos + Vector3.new(0, (scale - 1) * baseSize.Y * 0.3, 0)
end

function HeapService.Init()
	local map = workspace:FindFirstChild("Map")
	local heap = map and map:FindFirstChild("Heap")
	local zone = heap and heap:FindFirstChild("UnloadZone")
	local pile = heap and heap:FindFirstChild("Pile")
	if not (zone and zone:IsA("BasePart")) then
		warn("[HeapService] Нет Workspace.Map.Heap.UnloadZone")
		return
	end
	local baseSize = if pile and pile:IsA("BasePart") then pile.Size else Vector3.zero
	local basePos = if pile and pile:IsA("BasePart") then pile.Position else Vector3.zero

	task.spawn(function()
		while true do
			task.wait(0.25)
			local now = os.clock()
			for plot, s in CarService.GetAll() do
				if s.Cargo <= 0 or s.Thief or not CarService.IsInZone(s.Model:GetPivot().Position, zone, 0) then
					continue -- угнанную машину на кучу не сдать: груз вор везёт в свой бункер
				end
				-- Минимальное время дороги: прямое расстояние от зоны погрузки до кучи на макс. скорости
				local loadZone = plot:FindFirstChild("LoadingZone")
				local maxSpeed = s.Model:GetAttribute("MaxSpeed") or Config.Car.BaseSpeed
				local distance = if loadZone and loadZone:IsA("BasePart")
					then (Vector3.new(loadZone.Position.X, 0, loadZone.Position.Z) - Vector3.new(zone.Position.X, 0, zone.Position.Z)).Magnitude
					else 0
				local minTrip = distance / (maxSpeed * Config.Car.MinTripFactor)

				CarService.Sample(plot) -- свежий замер скорости: ловит телепорт в зону кучи
				local cargo, valid, loadedAt = CarService.TakeCargo(plot)
				if valid and now - loadedAt >= minTrip then
					PlayerData.AddMoney(s.Owner, Config.TripValue(cargo, PlayerData.GetRebirths(s.Owner)))
					totalOre += cargo
					if pile and pile:IsA("BasePart") then
						growPile(pile, baseSize, basePos)
					end
				else
					warn(string.format("[HeapService] %s: рейс не засчитан (valid=%s, %.1f с < %.1f с)", s.Owner.Name, tostring(valid), now - loadedAt, minTrip))
				end
			end
		end
	end)
end

return HeapService
