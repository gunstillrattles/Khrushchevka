--!strict
-- BeltService: очередь руды участка → пачки на ленте → приёмник начисляет деньги.
-- Правило пачек: не больше MaxPartsPerSecond деталей в секунду на участок,
-- одна деталь несёт до PackSize руды, цена пачки в атрибуте Value.
-- Руда сверх очереди уходит в Бункер излишков; разгон удваивает пропускную способность и скорость.
-- Пачка = невидимый физический OrePack (едет по ленте, хранит атрибуты) + приваренная модель вида Look
-- из ServerStorage.OreLooks. Станция меняет только Look, физика пачки не дёргается.

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local BunkerService = require(script.Parent.BunkerService)
local Collision = require(script.Parent.Collision)
local OverdriveService = require(script.Parent.OverdriveService)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)

type State = {
	Buffer: number, -- руда в очереди на ленту (может быть дробной)
	Credit: number, -- сколько руды лента «разрешает» выпустить прямо сейчас
	Overdrive: boolean, -- текущая скорость ленты выставлена с разгоном
}

local BeltService = {}

local state: { [Model]: State } = {}

-- Пропускная способность ленты участка, руды/с
local function beltCapOf(plot: Model, owner: Player): number
	return Config.BeltCap(
		PlayerData.GetLevel(owner, "belt"),
		PlayerData.GetLevel(owner, "width"),
		OverdriveService.IsActive(plot)
	)
end

-- Скорость всех сегментов ленты; каждый везёт по своей передней грани
local function setBeltSpeed(plot: Model, overdrive: boolean)
	local belt = plot:FindFirstChild("Belt")
	local segments = belt and belt:FindFirstChild("Segments")
	if not segments then
		return
	end
	local speed = Config.Tech.BeltSpeed * (if overdrive then Config.Formula.OverdriveMult else 1)
	for _, seg in segments:GetChildren() do
		if seg:IsA("BasePart") then
			seg.AssemblyLinearVelocity = seg.CFrame.LookVector * speed
		end
	end
end

-- Надеть на пачку вид стадии: модель из OreLooks, хитбокс по её размеру, низ остаётся на ленте.
-- Если модели нет — пачка остаётся видимым серым кубиком.
local function setLook(pack: BasePart, stage: Config.OreStage, baseSize: number)
	local old = pack:FindFirstChild("Look")
	if old then
		old:Destroy()
	end
	local oldHeight = pack.Size.Y

	local looks = ServerStorage:FindFirstChild("OreLooks")
	local template = looks and looks:FindFirstChild(stage.Look)
	if not (template and template:IsA("Model")) then
		pack.Transparency = 0
		pack.Size = Vector3.one * baseSize * stage.Scale
		return
	end

	local look = template:Clone()
	look.Name = "Look"
	look:ScaleTo(template:GetScale() * baseSize * stage.Scale)
	local _, size = look:GetBoundingBox()
	pack.Transparency = 1
	pack.Size = size
	if pack.Parent then
		-- пачка уже едет: опустить, чтобы низ остался на ленте
		pack.CFrame -= Vector3.yAxis * (oldHeight - size.Y) / 2
	end
	look:PivotTo(pack.CFrame)
	for _, d in look:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = false
			d.Massless = true
			d.CanCollide = false
			d.CanTouch = false
			d.CanQuery = false
			d.CollisionGroup = Collision.ORE
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = pack
			weld.Part1 = d
			weld.Parent = d
		end
	end
	look.Parent = pack
end

local function spawnPack(plot: Model, owner: Player, ore: number)
	local belt = plot:FindFirstChild("Belt")
	local spawnPart = belt and belt:FindFirstChild("OreSpawn")
	local oreFolder = plot:FindFirstChild("Ore")
	if not (spawnPart and spawnPart:IsA("BasePart") and oreFolder) then
		return
	end

	-- Сырая руда: надбавку за обогащение дают станции на ленте (StationService)
	local baseValue = ore * Config.OreValue(PlayerData.GetRebirths(owner))

	local p = Instance.new("Part")
	p.Name = "OrePack"
	-- Пачка побольше выглядит чуть крупнее, но влезает между бортиками
	local baseSize = 1.4 * math.min(1 + 0.12 * (ore - 1), 2.2)
	p.Size = Vector3.one * baseSize
	p.Color = Color3.fromRGB(96, 80, 62)
	p.Material = Enum.Material.Ground
	p.CollisionGroup = Collision.ORE
	p.CFrame = spawnPart.CFrame
	setLook(p, Config.RawOre, baseSize)
	p:SetAttribute("Ore", ore)
	p:SetAttribute("BaseValue", baseValue)
	p:SetAttribute("BaseSize", baseSize)
	p:SetAttribute("Stage", 0)
	p:SetAttribute("Value", baseValue)
	p:SetAttribute("PlotId", plot.Name)
	p.Parent = oreFolder
	p:SetNetworkOwner(nil)
	Debris:AddItem(p, Config.Tech.OreLifetime)
end

-- Вид руды стадии stage на любой детали (ноша вора, выбитая пачка — TheftService).
-- Деталь становится невидимым хитбоксом размером с модель, модель приварена к ней.
function BeltService.SetLook(part: BasePart, stage: number, baseSize: number)
	setLook(part, Config.OreStageOf(stage), baseSize)
end

-- Пачка прошла станцию обогащения: новая стадия, цена и вид.
-- Проверки (чья пачка, по порядку ли станция) делает StationService.
function BeltService.ApplyStage(pack: BasePart, stage: number)
	local st = Config.Stations[stage]
	local baseValue = pack:GetAttribute("BaseValue")
	local baseSize = pack:GetAttribute("BaseSize")
	if not st or typeof(baseValue) ~= "number" or typeof(baseSize) ~= "number" then
		return
	end
	pack:SetAttribute("Stage", stage)
	pack:SetAttribute("Value", Config.PackValue(baseValue, stage))
	setLook(pack, st, baseSize)
end

-- Добавить руду в очередь участка. Всё, что не помещается в очередь
-- (BufferSeconds ленты), уходит в Бункер излишков.
function BeltService.AddOre(plot: Model, amount: number)
	local s = state[plot]
	local owner = PlotManager.GetOwner(plot)
	if not (s and owner) or amount <= 0 then
		return
	end
	local cap = beltCapOf(plot, owner)
	if cap <= 0 then
		BunkerService.Add(plot, amount)
		return
	end
	local maxBuffer = math.max(cap * Config.Tech.BufferSeconds, Config.PackSize(cap))
	local total = s.Buffer + amount
	if total > maxBuffer then
		BunkerService.Add(plot, total - maxBuffer)
		total = maxBuffer
	end
	s.Buffer = total
end

-- Очистить ленту и очередь (при смене хозяина)
function BeltService.ResetPlot(plot: Model)
	state[plot] = { Buffer = 0, Credit = 0, Overdrive = false }
	setBeltSpeed(plot, false)
	local oreFolder = plot:FindFirstChild("Ore")
	if oreFolder then
		oreFolder:ClearAllChildren()
	end
end

-- Сколько заплатить за пачку: каждый кусок с шансом Приёмного бункера оплачивается дважды
local function payoutOf(pack: BasePart, owner: Player): number
	local value = pack:GetAttribute("Value")
	local ore = pack:GetAttribute("Ore")
	if typeof(value) ~= "number" or typeof(ore) ~= "number" or ore <= 0 then
		return 0
	end
	local chance = Config.HopperChance(PlayerData.GetLevel(owner, "hopper"))
	if chance <= 0 then
		return value
	end
	local doubled = 0
	for _ = 1, ore do
		if math.random() < chance then
			doubled += 1
		end
	end
	return value + value / ore * doubled
end

local function setupPlot(plot: Model)
	local belt = plot:FindFirstChild("Belt")
	local segments = belt and belt:FindFirstChild("Segments")
	local collector = plot:FindFirstChild("Collector")
	local oreFolder = plot:FindFirstChild("Ore")
	if not (segments and collector and collector:IsA("BasePart") and oreFolder) then
		warn("[BeltService] У участка " .. plot.Name .. " нет Belt.Segments / Collector / Ore")
		return
	end

	state[plot] = { Buffer = 0, Credit = 0, Overdrive = false }
	setBeltSpeed(plot, false)

	-- Приёмник: платит только за пачки своего участка
	collector.Touched:Connect(function(hit: BasePart)
		if hit.Name ~= "OrePack" or hit.Parent ~= oreFolder then
			return
		end
		local owner = PlotManager.GetOwner(plot)
		local payout = if owner then payoutOf(hit, owner) else 0
		hit:Destroy()
		if owner then
			PlayerData.AddMoney(owner, payout)
		end
	end)
end

function BeltService.Init()
	for _, plot in PlotManager.GetPlots() do
		setupPlot(plot)
	end

	-- Не больше одной пачки за тик на участок → не больше MaxPartsPerSecond деталей/с
	task.spawn(function()
		local interval = 1 / Config.MaxPartsPerSecond
		while true do
			local dt = task.wait(interval)
			for plot, s in state do
				-- Скорость ленты следует за разгоном
				local overdrive = OverdriveService.IsActive(plot)
				if overdrive ~= s.Overdrive then
					s.Overdrive = overdrive
					setBeltSpeed(plot, overdrive)
				end

				local owner = PlotManager.GetOwner(plot)
				if owner then
					local cap = beltCapOf(plot, owner)
					local pack = Config.PackSize(cap)
					s.Credit = math.min(s.Credit + cap * dt, pack * 2)
					local take = math.min(math.floor(s.Buffer), math.floor(s.Credit), pack)
					if take >= 1 then
						s.Buffer -= take
						s.Credit -= take
						spawnPack(plot, owner, take)
					end
				end
			end
		end
	end)
end

return BeltService
