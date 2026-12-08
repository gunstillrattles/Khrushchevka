--!strict
-- StationService: станции обогащения на ленте (апгрейд wash, план 3B блок A).
-- N-я станция стоит на участке, если у хозяина wash >= N. Место — слот Belt.Stations.SlotN.
-- Модель станции: ServerStorage.BeltStations.StationN (PrimaryPart = Root, внутри Trigger, Shade, Body;
-- у дробилки Spin — его крутит клиент StationFx; у пресса Fx/Hit и Fx/Puff — звук и дым на каждую пачку);
-- если модели нет — код ставит заглушку-арку.
-- Руда проезжает станцию насквозь (группа Station не сталкивается с Ore), внутри туннеля темно (Shade).
-- Пачка, проехав Trigger станции N со стадией N − 1, получает стадию N (BeltService.ApplyStage).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local BeltService = require(script.Parent.BeltService)
local Collision = require(script.Parent.Collision)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)

local StationService = {}

-- Цвет заглушки каждой станции (если модели в ServerStorage нет)
local STUB_COLORS = {
	Color3.fromRGB(60, 110, 160), -- мойка: синий
	Color3.fromRGB(176, 96, 52), -- дробилка: ржавый оранжевый
	Color3.fromRGB(140, 60, 50), -- печь: кирпичный
	Color3.fromRGB(120, 124, 130), -- пресс: сталь
}

local function stationsFolder(plot: Model): Folder?
	local belt = plot:FindFirstChild("Belt")
	local folder = belt and belt:FindFirstChild("Stations")
	return if folder and folder:IsA("Folder") then folder else nil
end

local function makePart(model: Model, name: string, size: Vector3, cf: CFrame, color: Color3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Anchored = true
	p.Color = color
	p.Material = Enum.Material.Metal
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = model
	return p
end

local function addSign(part: BasePart, face: Enum.NormalId, text: string)
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.CanvasSize = Vector2.new(400, 50)
	gui.LightInfluence = 0
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.TextScaled = true
	label.Font = Enum.Font.GothamBlack
	label.TextColor3 = Color3.fromRGB(255, 240, 200)
	label.Text = string.upper(text)
	label.Parent = gui
	gui.Parent = part
end

-- Заглушка: две стойки по бокам ленты и перекладина с табличкой.
-- Проём над лентой: ширина 7, высота 7 — пачка (до ~3.1) проезжает свободно.
local function makeStub(index: number, slotCF: CFrame): Model
	local model = Instance.new("Model")
	local color = STUB_COLORS[index] or Color3.fromRGB(120, 120, 120)

	local root = makePart(model, "Root", Vector3.one, slotCF, color)
	root.Transparency = 1
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	model.PrimaryPart = root

	makePart(model, "PillarL", Vector3.new(1, 7, 2), slotCF * CFrame.new(-4, 3.5, 0), color)
	makePart(model, "PillarR", Vector3.new(1, 7, 2), slotCF * CFrame.new(4, 3.5, 0), color)
	local lintel = makePart(model, "Lintel", Vector3.new(9.5, 1.4, 2.4), slotCF * CFrame.new(0, 7.7, 0), color)
	addSign(lintel, Enum.NormalId.Front, Config.Stations[index].Name)
	addSign(lintel, Enum.NormalId.Back, Config.Stations[index].Name)

	local trigger = makePart(model, "Trigger", Vector3.new(5, 4.5, 2), slotCF * CFrame.new(0, 2.3, 0), color)
	trigger.Transparency = 1
	trigger.CanCollide = false
	trigger.CanQuery = false
	return model
end

local function makeStation(index: number, slot: BasePart): Model
	local templates = ServerStorage:FindFirstChild("BeltStations")
	local template = templates and templates:FindFirstChild("Station" .. index)
	local model: Model
	if template and template:IsA("Model") and template.PrimaryPart then
		model = template:Clone()
		model:PivotTo(slot.CFrame)
	else
		if template then
			warn("[StationService] У " .. template:GetFullName() .. " нет PrimaryPart (Root), ставлю заглушку")
		end
		model = makeStub(index, slot.CFrame)
	end
	model.Name = "Station" .. index
	model:SetAttribute("StationIndex", index)
	Collision.SetStation(model)
	return model
end

-- Пачка коснулась станции index: обогатить, если она едет по ленте своего участка
-- и прошла все станции до этой
local function onTouched(plot: Model, index: number, hit: BasePart)
	if hit.Name ~= "OrePack" or hit.Parent ~= plot:FindFirstChild("Ore") then
		return
	end
	if hit:GetAttribute("Carried") then
		return -- пачку несут в руках (блок B), станция её не трогает
	end
	if hit:GetAttribute("Stage") ~= index - 1 then
		return -- станции строго по порядку, повторный проезд ничего не даёт
	end
	BeltService.ApplyStage(hit, index)
end

-- Поставить станции 1..уровень wash хозяина, лишние убрать
function StationService.Refresh(plot: Model)
	local folder = stationsFolder(plot)
	if not folder then
		return
	end
	local owner = PlotManager.GetOwner(plot)
	local level = if owner then PlayerData.GetLevel(owner, "wash") else 0

	for index = 1, #Config.Stations do
		local existing = folder:FindFirstChild("Station" .. index)
		if index > level then
			if existing then
				existing:Destroy() -- подписка Touched уходит вместе с моделью
			end
		elseif not existing then
			local slot = folder:FindFirstChild("Slot" .. index)
			if not (slot and slot:IsA("BasePart")) then
				warn("[StationService] У участка " .. plot.Name .. " нет слота Belt.Stations.Slot" .. index)
				continue
			end
			local model = makeStation(index, slot)
			local trigger = model:FindFirstChild("Trigger", true)
			if trigger and trigger:IsA("BasePart") then
				trigger.Touched:Connect(function(hit: BasePart)
					onTouched(plot, index, hit)
				end)
			else
				warn("[StationService] У станции " .. index .. " нет детали Trigger")
			end
			model.Parent = folder
		end
	end
end

function StationService.Init()
	for _, plot in PlotManager.GetPlots() do
		if stationsFolder(plot) then
			StationService.Refresh(plot)
		else
			warn("[StationService] У участка " .. plot.Name .. " нет папки Belt.Stations")
		end
	end
end

return StationService
