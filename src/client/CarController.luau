--!strict
-- CarController: управление своей машиной. Включается, когда игрок сел в DriverSeat
-- машины с OwnerUserId = свой. Газ/руль берём из VehicleSeat (W/S, A/D, стрелки, геймпад, тач).
-- Клиент водителя — владелец физики машины, поэтому моторы крутим здесь, без задержки сети.
-- Сервер не доверяет: проверяет скорость и время рейса.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer

local MAX_STEER = 30 -- градусов
local DRIVE_TORQUE = 3e4
local BRAKE_TORQUE = 1.5e4

local CarController = {}

local driveConn: RBXScriptConnection? = nil

local function stopDriving()
	if driveConn then
		driveConn:Disconnect()
		driveConn = nil
	end
end

local function drive(seat: VehicleSeat, car: Model)
	local chassis = car:WaitForChild("Chassis", 5)
	if not chassis then
		return
	end
	-- Шарниры ищем по классу: у аттачментов могут быть похожие имена
	local motors: { HingeConstraint } = {}
	local steers: { HingeConstraint } = {}
	for _, c in chassis:GetChildren() do
		if c:IsA("HingeConstraint") then
			if c.Name:sub(1, 5) == "Motor" then
				table.insert(motors, c)
			elseif c.Name:sub(1, 5) == "Steer" then
				table.insert(steers, c)
			end
		end
	end
	local radius = car:GetAttribute("WheelRadius") or 1.5

	stopDriving()
	driveConn = RunService.Heartbeat:Connect(function()
		local maxSpeed = car:GetAttribute("MaxSpeed") or 30
		local throttle = seat.ThrottleFloat
		local steer = seat.SteerFloat
		-- Перед машины смотрит в −Z; вращение колеса вокруг +X катит машину назад, отсюда минус
		local w = -throttle * maxSpeed / radius
		for _, m in motors do
			m.AngularVelocity = w
			m.MotorMaxTorque = if throttle ~= 0 then DRIVE_TORQUE else BRAKE_TORQUE
		end
		for _, s in steers do
			s.TargetAngle = -steer * MAX_STEER
		end
	end)
end

local function onCharacter(character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	humanoid.Seated:Connect(function(active, seatPart)
		stopDriving()
		if active and seatPart and seatPart:IsA("VehicleSeat") then
			local car = seatPart.Parent
			if car and car:IsA("Model") and car:GetAttribute("OwnerUserId") == player.UserId then
				drive(seatPart, car)
			end
		end
	end)
end

function CarController.Start()
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

return CarController
