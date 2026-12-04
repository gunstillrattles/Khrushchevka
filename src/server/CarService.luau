--!strict
-- CarService: машина хозяина участка.
--  * спавн из ServerStorage.CarTemplate на Garage.CarSpawn, одна машина на участок;
--  * за руль — по подсказке F на DriverSeat (сиденье под крышей, на него не запрыгнуть),
--    только хозяин (чужого высаживаем); вышедшего ставим сбоку от машины;
--  * подсказка у бункера пишет, почему погрузка невозможна (нет машины на площадке, пусто, полно);
--  * вместимость багажника — уровень «Транспорт», скорость — «Форсированный движок»;
--  * погрузка: подсказка на Bunker, удержание = время Автопогрузчика, машина должна стоять в LoadingZone;
--  * машиной управляет клиент водителя (он владелец физики), поэтому сервер раз в 0.5 с
--    сверяет скорость: сильно выше максимума два замера подряд — рейс аннулируется.
-- Разгрузку в Общую кучу проверяет и оплачивает HeapService.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local BunkerService = require(script.Parent.BunkerService)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)

export type CarState = {
	Model: Model,
	Plot: Model,
	Owner: Player,
	Cargo: number, -- руда в багажнике
	LoadedAt: number, -- os.clock() последней погрузки
	TripValid: boolean, -- false — замечено превышение скорости или телепорт
	Strikes: number,
	LastPos: Vector3?,
	LastAt: number,
	Label: TextLabel,
}

local CarService = {}

local cars: { [Model]: CarState } = {} -- участок → машина
local loadPrompts: { [Model]: ProximityPrompt } = {}
local carsFolder: Folder

-- Детали кузова, которые красим в цвет модели машины
local BODY = { Hood = true, Roof = true, CabinBack = true, TrunkSide = true, TrunkTail = true }

local function refresh(s: CarState)
	local tier = Config.CarTier(PlayerData.GetLevel(s.Owner, "car"))
	local m = s.Model
	m:SetAttribute("Capacity", tier.Capacity)
	m:SetAttribute("Cargo", math.floor(s.Cargo))
	m:SetAttribute("MaxSpeed", Config.CarMaxSpeed(PlayerData.GetLevel(s.Owner, "engine")))
	m:SetAttribute("TierName", tier.Name)
	for _, part in m:GetChildren() do
		if part:IsA("BasePart") and BODY[part.Name] then
			part.Color = tier.Color
		end
	end
	local pile = m:FindFirstChild("CargoPile")
	if pile and pile:IsA("BasePart") then
		pile.Transparency = if s.Cargo > 0 then 0 else 1
	end
	s.Label.Text = string.format("%s\nбагажник %d / %d", tier.Name, math.floor(s.Cargo), tier.Capacity)
	s.Label.TextColor3 = if s.Cargo >= tier.Capacity then Color3.fromRGB(255, 200, 80) else Color3.fromRGB(255, 255, 255)
end

-- Точка внутри зоны (по осям зоны) с запасом margin
function CarService.IsInZone(position: Vector3, zone: BasePart, margin: number): boolean
	local p = zone.CFrame:PointToObjectSpace(position)
	return math.abs(p.X) <= zone.Size.X / 2 + margin
		and math.abs(p.Z) <= zone.Size.Z / 2 + margin
		and math.abs(p.Y) <= zone.Size.Y / 2 + 10
end

local function makeLabel(car: Model): TextLabel
	local trunk = car:FindFirstChild("Trunk") or car.PrimaryPart
	local gui = Instance.new("BillboardGui")
	gui.Name = "CarLabel"
	gui.Size = UDim2.fromScale(7, 2.2)
	gui.StudsOffset = Vector3.new(0, 5, 0)
	gui.MaxDistance = 120
	gui.LightInfluence = 0
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
	label.BackgroundTransparency = 0.3
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = Color3.fromRGB(255, 255, 255)
	label.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.15, 0)
	corner.Parent = label
	gui.Parent = trunk
	return label
end

local function carSpawnOf(plot: Model): BasePart?
	local garage = plot:FindFirstChild("Garage")
	local spawn = garage and garage:FindFirstChild("CarSpawn")
	return if spawn and spawn:IsA("BasePart") then spawn else nil
end

-- Поставить машину в гараж (сброс скорости, проверка рейса начинается заново)
local function placeAtGarage(s: CarState)
	local spawn = carSpawnOf(s.Plot)
	if not spawn then
		return
	end
	s.Model:PivotTo(spawn.CFrame + Vector3.new(0, 2.6, 0))
	for _, part in s.Model:GetDescendants() do
		if part:IsA("BasePart") then
			part.AssemblyLinearVelocity = Vector3.zero
			part.AssemblyAngularVelocity = Vector3.zero
		end
	end
	s.LastPos = nil
	s.LoadedAt = os.clock()
end

function CarService.Despawn(plot: Model)
	local s = cars[plot]
	if s then
		cars[plot] = nil
		s.Model:Destroy()
	end
end

function CarService.Spawn(plot: Model, owner: Player)
	CarService.Despawn(plot)
	local template = ServerStorage:FindFirstChild("CarTemplate")
	if not (template and template:IsA("Model")) then
		warn("[CarService] Нет ServerStorage.CarTemplate")
		return
	end
	if not carSpawnOf(plot) then
		warn("[CarService] У участка " .. plot.Name .. " нет Garage.CarSpawn")
		return
	end

	local car = template:Clone()
	car.Name = "Car_" .. plot.Name
	car:SetAttribute("OwnerUserId", owner.UserId)
	car:SetAttribute("PlotId", plot.Name)

	local s: CarState = {
		Model = car,
		Plot = plot,
		Owner = owner,
		Cargo = 0,
		LoadedAt = os.clock(),
		TripValid = true,
		Strikes = 0,
		LastPos = nil,
		LastAt = os.clock(),
		Label = makeLabel(car),
	}
	cars[plot] = s
	placeAtGarage(s)
	car.Parent = carsFolder
	if car.PrimaryPart then
		car.PrimaryPart:SetNetworkOwner(owner)
	end

	local seat = car:FindFirstChild("DriverSeat")
	if seat and seat:IsA("VehicleSeat") then
		-- Сиденье закрыто крышей и кабиной, «налететь» на него нельзя: садимся по подсказке
		local sitPrompt = Instance.new("ProximityPrompt")
		sitPrompt.Name = "SitPrompt"
		sitPrompt.ActionText = "Сесть за руль"
		sitPrompt.ObjectText = "Машина " .. owner.Name
		sitPrompt.KeyboardKeyCode = Enum.KeyCode.F -- не путать с E у бункера
		sitPrompt.MaxActivationDistance = 10
		sitPrompt.RequiresLineOfSight = false
		sitPrompt.Triggered:Connect(function(player)
			if player ~= owner or seat.Occupant then
				return
			end
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if not (humanoid and humanoid.Health > 0 and root and root:IsA("BasePart")) then
				return
			end
			if (root.Position - seat.Position).Magnitude > sitPrompt.MaxActivationDistance + 4 then
				return
			end
			seat:Sit(humanoid)
		end)
		sitPrompt.Parent = seat

		-- За руль — только хозяин; вышедшего ставим сбоку, чтобы не застрял под крышей
		local lastOccupant: Humanoid? = nil
		seat:GetPropertyChangedSignal("Occupant"):Connect(function()
			local humanoid = seat.Occupant
			sitPrompt.Enabled = humanoid == nil
			if humanoid then
				lastOccupant = humanoid
				if Players:GetPlayerFromCharacter(humanoid.Parent) ~= owner then
					local weld = seat:FindFirstChild("SeatWeld")
					if weld then
						weld:Destroy()
					end
					humanoid.Jump = true
				end
				return
			end
			local left = lastOccupant
			lastOccupant = nil
			local character = left and left.Parent
			if character and character:IsA("Model") and left and left.Health > 0 then
				local side = seat.CFrame * CFrame.new(-5.5, 1.5, 0)
				character:PivotTo(CFrame.lookAt(side.Position, side.Position + seat.CFrame.LookVector))
			end
		end)
	end

	CarService.ApplyUpgrades(plot)
end

-- После покупки Транспорта / Движка / Автопогрузчика
function CarService.ApplyUpgrades(plot: Model)
	local s = cars[plot]
	if s then
		refresh(s)
	end
	local prompt = loadPrompts[plot]
	local owner = PlotManager.GetOwner(plot)
	if prompt and owner then
		prompt.HoldDuration = Config.LoadTime(PlayerData.GetLevel(owner, "loader"))
	end
end

function CarService.GetState(plot: Model): CarState?
	return cars[plot]
end

function CarService.GetAll(): { [Model]: CarState }
	return cars
end

-- Выгрузить весь багажник (для HeapService). Возвращает руду, валидность рейса и время погрузки.
function CarService.TakeCargo(plot: Model): (number, boolean, number)
	local s = cars[plot]
	if not s then
		return 0, false, 0
	end
	local cargo, valid, loadedAt = s.Cargo, s.TripValid, s.LoadedAt
	s.Cargo = 0
	s.TripValid = true
	s.Strikes = 0
	refresh(s)
	return cargo, valid, loadedAt
end

-- Замер скорости по позициям, которые видит сервер (физику считает клиент водителя)
local function sampleSpeed(s: CarState)
	local now = os.clock()
	local pos = s.Model:GetPivot().Position
	if s.LastPos and now - s.LastAt > 0.02 then
		local flat = Vector3.new(pos.X - s.LastPos.X, 0, pos.Z - s.LastPos.Z)
		local speed = flat.Magnitude / (now - s.LastAt)
		local limit = (s.Model:GetAttribute("MaxSpeed") or Config.Car.BaseSpeed) * Config.Car.SpeedCheckFactor
		if speed > limit then
			s.Strikes += 1
			-- Явный телепорт (×TeleportFactor) — сразу; умеренное превышение — два замера подряд
			local teleport = speed > limit * Config.Car.TeleportFactor
			if (teleport or s.Strikes >= 2) and s.Cargo > 0 and s.TripValid then
				s.TripValid = false
				warn(string.format("[CarService] %s: скорость %.0f > %.0f, рейс аннулирован", s.Owner.Name, speed, limit))
			end
		else
			s.Strikes = 0
		end
	end
	s.LastPos = pos
	s.LastAt = now
end

local function loadCar(plot: Model, player: Player)
	if PlotManager.GetOwner(plot) ~= player then
		return
	end
	local s = cars[plot]
	local zone = plot:FindFirstChild("LoadingZone")
	if not (s and zone and zone:IsA("BasePart")) then
		return
	end
	if not CarService.IsInZone(s.Model:GetPivot().Position, zone, Config.Car.LoadZoneMargin) then
		return -- машина не у бункера
	end
	local capacity = Config.CarTier(PlayerData.GetLevel(player, "car")).Capacity
	local take = math.floor(math.min(capacity - s.Cargo, BunkerService.Get(plot)))
	if take <= 0 then
		return
	end
	BunkerService.Take(plot, take)
	s.Cargo += take
	s.LoadedAt = os.clock()
	s.TripValid = true
	s.Strikes = 0
	refresh(s)
end

-- Подсказка у бункера говорит, почему погрузка сейчас невозможна
local function updateLoadPrompt(plot: Model, s: CarState)
	local prompt = loadPrompts[plot]
	local zone = plot:FindFirstChild("LoadingZone")
	if not (prompt and zone and zone:IsA("BasePart")) then
		return
	end
	local capacity = Config.CarTier(PlayerData.GetLevel(s.Owner, "car")).Capacity
	local text
	if not CarService.IsInZone(s.Model:GetPivot().Position, zone, Config.Car.LoadZoneMargin) then
		text = "Подгони машину на жёлтую площадку"
	elseif BunkerService.Get(plot) < 1 then
		text = "Бункер пуст"
	elseif s.Cargo >= capacity then
		text = "Багажник полон — вези на кучу"
	else
		text = "Загрузить в машину"
	end
	if prompt.ActionText ~= text then
		prompt.ActionText = text
	end
end

local function recallCar(plot: Model, player: Player)
	if PlotManager.GetOwner(plot) ~= player then
		return
	end
	local s = cars[plot]
	if not s then
		return
	end
	-- Водителя сначала высаживаем, иначе он телепортируется вместе с машиной
	local seat = s.Model:FindFirstChild("DriverSeat")
	if seat and seat:IsA("VehicleSeat") and seat.Occupant then
		local weld = seat:FindFirstChild("SeatWeld")
		if weld then
			weld:Destroy()
		end
	end
	placeAtGarage(s)
end

function CarService.Init()
	local folder = Instance.new("Folder")
	folder.Name = "Cars"
	folder.Parent = workspace
	carsFolder = folder

	for _, plot in PlotManager.GetPlots() do
		-- Погрузка: подсказка на бункере
		local bunker = plot:FindFirstChild("Bunker")
		if bunker and bunker:IsA("BasePart") then
			local prompt = Instance.new("ProximityPrompt")
			prompt.Name = "LoadPrompt"
			prompt.ActionText = "Загрузить в машину"
			prompt.ObjectText = "Бункер излишков"
			prompt.HoldDuration = Config.LoadTime(0)
			prompt.MaxActivationDistance = 14
			prompt.RequiresLineOfSight = false
			prompt.Triggered:Connect(function(player)
				loadCar(plot, player)
			end)
			prompt.Parent = bunker
			loadPrompts[plot] = prompt
		end
		-- Вызов машины в гараж (если застряла или перевернулась)
		local spawn = carSpawnOf(plot)
		if spawn then
			local prompt = Instance.new("ProximityPrompt")
			prompt.Name = "RecallPrompt"
			prompt.ActionText = "Вызвать машину"
			prompt.ObjectText = "Гараж"
			prompt.HoldDuration = 1
			prompt.MaxActivationDistance = 10
			prompt.RequiresLineOfSight = false
			prompt.Triggered:Connect(function(player)
				recallCar(plot, player)
			end)
			prompt.Parent = spawn
		end
	end

	-- Проверка скорости и падения с карты, текст подсказки погрузки
	task.spawn(function()
		while true do
			task.wait(0.5)
			for plot, s in cars do
				local pos = s.Model:GetPivot().Position
				if pos.Y < workspace.FallenPartsDestroyHeight + 50 then
					placeAtGarage(s)
					continue
				end
				sampleSpeed(s)
				updateLoadPrompt(plot, s)
			end
		end
	end)
end

-- Сделать замер скорости прямо сейчас (HeapService вызывает перед оплатой,
-- чтобы телепорт в зону кучи не проскочил между плановыми замерами)
function CarService.Sample(plot: Model)
	local s = cars[plot]
	if s then
		sampleSpeed(s)
	end
end

return CarService
