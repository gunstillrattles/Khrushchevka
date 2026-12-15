--!strict
-- CarTheftService: угон гружёной машины (план 3B, шаг B8).
--
-- Чужой игрок может сесть за руль машины, у которой в багажнике есть руда (подсказка F, как у хозяина).
-- Пока он за рулём: атрибут машины StolenBy = UserId вора, скорость × Theft.StolenCarSpeedMult
-- (античит CarService считает по уменьшенной MaxSpeed), физикой управляет клиент вора.
-- Довёз до своей LoadingZone — руда в его Бункер излишков: не больше Config.StolenCarOreCap (от ленты вора)
-- и свободного места; остаток груза уезжает с машиной в гараж хозяина. Руда в бункере вора продаётся
-- по цене вора, поэтому перерождения хозяина машины на добычу не влияют. Общая куча угнанную машину не принимает (HeapService).
--
-- Контрплей хозяина:
--  * вызов в гараж (Call car) — для угнанной машины с задержкой Theft.RecallDelay, таймер на табличке;
--  * удар любым оружием по водителю — вор высажен и оглушён, машина стоит на месте;
--  * антиугонные столбы на выездах со двора (BollardService) поднимаются, пока машина угнана.
-- Срыв (вор вышел, умер, ушёл из игры, превысил скорость, не довёз за Theft.CarTheftTimeout) —
-- машина с грузом возвращается в гараж хозяина.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local BollardService = require(script.Parent.BollardService)
local BunkerService = require(script.Parent.BunkerService)
local CarService = require(script.Parent.CarService)
local CombatService = require(script.Parent.CombatService)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)
local TheftService = require(script.Parent.TheftService)

type CarState = CarService.CarState

local T = Config.Theft

local CarTheftService = {}

-- Можно ли игроку сесть за руль этой машины
local function canDrive(s: CarState, player: Player): boolean
	if player == s.Owner then
		return true
	end
	-- Угон: только гружёная машина, вор не оглушён и у него есть свой участок (куда везти груз)
	return s.Cargo > 0 and not TheftService.IsStunned(player) and PlotManager.GetPlot(player) ~= nil
end

local function setStatus(s: CarState, text: string?)
	if s.Status ~= text then
		s.Status = text
		CarService.Refresh(s)
	end
end

-- Закончить угон. reason: "delivered" | "broom" | "recall" | "failed"
local function endTheft(s: CarState, reason: string)
	local thief = s.Thief
	if not thief then
		return
	end
	s.Thief = nil
	s.RecallAt = nil
	s.Status = nil
	s.TripValid = true -- превышение вора не должно аннулировать следующий рейс хозяина
	s.Strikes = 0
	s.Model:SetAttribute("StolenBy", nil)
	s.Model:SetAttribute("RecallAt", nil)
	CarService.Eject(s) -- вор остаётся там, где был (если ещё за рулём)
	if reason ~= "broom" then
		CarService.ReturnToGarage(s.Plot) -- после удара машина стоит: хозяин садится и уезжает
	end
	CarService.Refresh(s)
	BollardService.Refresh(s.Plot)
	print(string.format("[CarTheft] %s → %s: угон закончен (%s)", thief.Name, s.Owner.Name, reason))
end

local function startTheft(s: CarState, thief: Player)
	s.Thief = thief
	s.StolenAt = os.clock()
	s.RecallAt = nil
	s.TripValid = true
	s.Strikes = 0
	s.Model:SetAttribute("StolenBy", thief.UserId)
	CarService.Refresh(s) -- MaxSpeed × StolenCarSpeedMult
	BollardService.Refresh(s.Plot)
	print(string.format("[CarTheft] %s угнал машину %s (груз %d)", thief.Name, s.Owner.Name, math.floor(s.Cargo)))
end

local function onDriverChanged(s: CarState, driver: Player?, previous: Player?)
	if driver and driver ~= s.Owner and not s.Thief then
		startTheft(s, driver)
	elseif previous and previous == s.Thief then
		endTheft(s, "failed") -- вор вышел сам, умер или ушёл из игры
	end
end

-- Вызов в гараж: для угнанной машины — с задержкой
local function onRecall(s: CarState): boolean
	if not s.Thief then
		return false
	end
	if not s.RecallAt then
		s.RecallAt = os.clock() + T.RecallDelay
		s.Model:SetAttribute("RecallAt", workspace:GetServerTimeNow() + T.RecallDelay)
	end
	return true
end

-- Удар оружием по водителю угнанной машины
local function onMiss(player: Player, root: BasePart, range: number): boolean
	for _, s in CarService.GetAll() do
		local thief = s.Thief
		if not thief or s.Owner ~= player then
			continue
		end
		local character = thief.Character
		local thiefRoot = character and character:FindFirstChild("HumanoidRootPart")
		if thiefRoot and thiefRoot:IsA("BasePart") and (thiefRoot.Position - root.Position).Magnitude <= range then
			endTheft(s, "broom") -- сначала высадить, потом оглушить
			CombatService.Stun(thief, Config.Theft.StunAfterHit)
			return true
		end
	end
	return false
end

-- Довёз до своей LoadingZone: груз в свой бункер
local function tryDeliver(s: CarState, thief: Player): boolean
	local thiefPlot = PlotManager.GetPlot(thief)
	local zone = thiefPlot and thiefPlot:FindFirstChild("LoadingZone")
	if not (thiefPlot and zone and zone:IsA("BasePart")) then
		return false
	end
	if not CarService.IsInZone(s.Model:GetPivot().Position, zone, Config.Car.LoadZoneMargin) then
		return false
	end
	-- Вор берёт не больше потолка от своей ленты (Config.StolenCarOreCap) и свободного места в бункере;
	-- остаток остаётся в багажнике и уезжает с машиной к хозяину
	local cap = Config.StolenCarOreCap(PlayerData.GetLevel(thief, "belt"), PlayerData.GetLevel(thief, "width"))
	local accepted = BunkerService.Add(thiefPlot, math.min(math.floor(s.Cargo), cap))
	CarService.RemoveCargo(s.Plot, accepted)
	TheftService.RecordTheft(
		thief,
		s.Owner.UserId,
		accepted * Config.OreValue(PlayerData.GetRebirths(thief)),
		accepted * Config.OreValue(PlayerData.GetRebirths(s.Owner))
	)
	thief:SetAttribute("CarLootOre", math.floor(accepted))
	thief:SetAttribute("CarLootSeq", (thief:GetAttribute("CarLootSeq") or 0) + 1)
	endTheft(s, "delivered")
	return true
end

local function tick()
	local now = os.clock()
	for _, s in CarService.GetAll() do
		local thief = s.Thief
		if not thief then
			continue
		end
		if thief.Parent ~= Players or s.Driver ~= thief then
			endTheft(s, "failed") -- на случай, если выход из машины не дошёл сигналом
		elseif not s.TripValid then
			endTheft(s, "failed") -- античит: превышение скорости или телепорт
		elseif s.RecallAt and now >= s.RecallAt then
			endTheft(s, "recall")
		elseif now - s.StolenAt >= T.CarTheftTimeout then
			endTheft(s, "failed")
		elseif not tryDeliver(s, thief) then
			if s.RecallAt then
				local left = math.ceil(s.RecallAt - now)
				setStatus(s, string.format("RECALL %d:%02d", left // 60, left % 60))
			end
		end
	end
end

function CarTheftService.Init()
	CarService.SetDrivePolicy(canDrive)
	CarService.OnDriverChanged(onDriverChanged)
	CarService.SetRecallHandler(onRecall)
	CombatService.OnMiss(onMiss)
	task.spawn(function()
		while true do
			task.wait(0.25)
			tick()
		end
	end)
end

return CarTheftService
