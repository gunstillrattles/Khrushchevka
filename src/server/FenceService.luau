--!strict
-- FenceService: забор двора, калитка, ворота на въезд, лазеры (план 3B, блок C).
--
-- Сцена участка (маркеры, все невидимые и без коллизий):
--   FenceLines/    Part — линия забора: длина по локальной X, низ детали на земле
--   FenceGateSpot  Part — проём калитки (ширина по X, низ на земле)
--   DrivewaySpot   Part — въезд для машины (ширина по X, низ на земле; LookVector смотрит во двор)
--   YardZone/      Part — объём двора (любая точка внутри любой детали = «во дворе»)
-- Модели билдера — ServerStorage.Fences.LevelN.{Section, SectionB?, Hole?, Gate, DrivewayGate}; Fences.DrivewayGate — запасные ворота:
--   Section/Hole: PrimaryPart Root (низ на земле, длина по X, атрибут Length), детали Collider — твёрдые;
--   Gate: PrimaryPart Hinge (ось петель, низ на земле), створка Door уходит в −X (атрибут Width);
--   DrivewayGate: Root, оси HingeL/HingeR (заякорены), створки LeafL/LeafR приварены к осям.
--
-- Уровень забора = апгрейд fence хозяина (0 — забора нет). Секции режем по линиям с шагом ≈ Length,
-- растягивая модель по X, чтобы линия закрылась целиком. Покупка уровня — всё строится заново, проломы пропадают.
--   1 дерево: чужак выламывает секцию (BreakPrompt, держать E Fence.BreakHold) или машина пробивает с разгона;
--             подряд идущие проломы = деталь в папке Exits, на ней BollardService ставит столбы.
--   2 металл: чужак режет ножницами (Tool Cutters, Fence.CutHold с места) — секция меняется на Hole.
--   3 бетон: не ломается.
--   4 лазеры: бетон + чужака во дворе (не через взломанную калитку) телепортирует на площадь у кучи.
-- Пролом чинится сам через Fence.RepairTime или сразу у хозяина (RepairPrompt) за долю цены уровня.
-- Калитка: хозяин открывает всегда, кто во дворе — тоже, снаружи чужой только взламывает (PickPrompt):
-- после взлома калитка открыта Fence.PickOpenTime. У лазерного забора взлом дольше и хозяину сразу тревога.
-- Ворота на въезд (Охрана 1): открываются сами перед машиной хозяина, если за рулём хозяин; пешком — подсказкой.
--
-- Атрибуты: на игроке InYard = имя участка, во дворе которого он стоит (клиент FenceFx решает, какие
-- подсказки показать), CutEndsAt / CutTime (полоса резки), AlertText + AlertSeq (надпись TheftFx);
-- на калитке PickedUntil (время сервера, до которого калитка открыта взломом).
-- Подсказки получают атрибут ShowDistance: клиент прячет чужие/ненужные дистанцией 0 (Enabled меняет сервер).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local CarService = require(script.Parent.CarService)
local Collision = require(script.Parent.Collision)
local GateService = require(script.Parent.GateService)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)

local F = Config.Fence

local HOLD_SLACK = 0.4 -- запас на задержку сети при проверке времени удержания E
local CAR_HALF_LENGTH = 5.5 -- машина: от центра шасси до бампера, studs
local CAR_HALF_WIDTH = 4.5 -- машина с колёсами: половина ширины, studs
local LASER_COLOR = Color3.fromRGB(255, 40, 40)

type Section = {
	Line: BasePart,
	Index: number,
	Name: string, -- Section / SectionB (дерево чередует две модели)
	X: number, -- центр секции вдоль линии, в осях линии
	Length: number, -- длина после растяжки
	Scale: number, -- растяжка модели по X
	Base: CFrame, -- низ секции на земле, X — вдоль линии
	Model: Model?,
	Broken: boolean,
	BrokenAt: number,
	Att: Attachment,
	BreakPrompt: ProximityPrompt?,
	RepairPrompt: ProximityPrompt,
}

type PlotState = {
	Plot: Model,
	Level: number,
	Guard: number,
	Folder: Folder,
	Lines: { BasePart },
	Yard: { BasePart },
	GateSpot: BasePart?,
	DrivewaySpot: BasePart?,
	Sections: { Section },
	Breaches: { BasePart },
	Gate: Model?,
	PickedUntil: number, -- os.clock(); 0 — калитку не взламывали
	PickOpened: boolean, -- калитку открыл взлом: закрыть, когда время выйдет
	LastAlarm: number,
	Driveway: Model?,
	DrivewayPrompt: ProximityPrompt?,
	Hinges: { { Part: BasePart, Closed: CFrame, Angle: number } },
	DrivewayOpen: boolean,
	ManualOpen: boolean,
	CarSeenAt: number,
}

type Cut = {
	State: PlotState,
	Section: Section,
	From: Vector3,
	EndsAt: number,
	Tool: Tool,
}

local FenceService = {}

local plots: { [Model]: PlotState } = {}
local gateToPlot: { [Model]: PlotState } = {}
local holdBegan: { [Player]: { Prompt: ProximityPrompt, At: number } } = {}
-- Прошёл через взломанную калитку: лазеры его не трогают, пока не выйдет со двора
local allowed: { [Player]: { Plot: Model, Until: number, Entered: boolean } } = {}
local cutting: { [Player]: Cut } = {}

------------------------------------------------------------------------------------------
-- Мелочи

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

-- Надпись вверху экрана игрока (показывает клиент TheftFx)
local function alert(player: Player?, text: string)
	if not player then
		return
	end
	player:SetAttribute("AlertText", text)
	local seq = player:GetAttribute("AlertSeq")
	player:SetAttribute("AlertSeq", (if typeof(seq) == "number" then seq else 0) + 1)
end

local function newPrompt(parent: Instance, name: string, action: string, object: string, hold: number, dist: number): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = name
	prompt.ActionText = action
	prompt.ObjectText = object
	prompt.HoldDuration = hold
	prompt.MaxActivationDistance = dist
	prompt.RequiresLineOfSight = false
	prompt:SetAttribute("ShowDistance", dist)
	prompt.Parent = parent
	return prompt
end

-- Удержание E проверяем на сервере: от начала удержания до срабатывания не меньше HoldDuration
local function trackHold(prompt: ProximityPrompt)
	prompt.PromptButtonHoldBegan:Connect(function(player: Player)
		holdBegan[player] = { Prompt = prompt, At = os.clock() }
	end)
end

local function heldLongEnough(prompt: ProximityPrompt, player: Player): boolean
	local h = holdBegan[player]
	holdBegan[player] = nil
	return h ~= nil and h.Prompt == prompt and os.clock() - h.At >= prompt.HoldDuration - HOLD_SLACK
end

local function inBox(part: BasePart, pos: Vector3): boolean
	local p = part.CFrame:PointToObjectSpace(pos)
	local s = part.Size / 2
	return math.abs(p.X) <= s.X and math.abs(p.Y) <= s.Y and math.abs(p.Z) <= s.Z
end

local function inYard(st: PlotState, pos: Vector3): boolean
	for _, zone in st.Yard do
		if inBox(zone, pos) then
			return true
		end
	end
	return false
end

local function template(level: number, name: string): Model?
	local fences = ServerStorage:FindFirstChild("Fences")
	local folder = if level > 0 then fences and fences:FindFirstChild("Level" .. level) else fences
	local m = folder and folder:FindFirstChild(name)
	return if m and m:IsA("Model") and m.PrimaryPart then m else nil
end

-- Растянуть модель вдоль X её PrimaryPart в k раз (размеры деталей и их смещения)
local function stretchX(model: Model, k: number)
	local rootCF = (model.PrimaryPart :: BasePart).CFrame
	for _, d in model:GetDescendants() do
		if not d:IsA("BasePart") then
			continue
		end
		local rel = rootCF:ToObjectSpace(d.CFrame)
		local axis = rel:VectorToObjectSpace(Vector3.xAxis) -- ось X корня в осях детали
		local size = d.Size
		if math.abs(axis.X) > 0.9 then
			size = Vector3.new(size.X * k, size.Y, size.Z)
		elseif math.abs(axis.Y) > 0.9 then
			size = Vector3.new(size.X, size.Y * k, size.Z)
		elseif math.abs(axis.Z) > 0.9 then
			size = Vector3.new(size.X, size.Y, size.Z * k)
		end
		d.Size = size
		d.CFrame = rootCF * (CFrame.new(rel.X * k, rel.Y, rel.Z) * rel.Rotation)
	end
end

------------------------------------------------------------------------------------------
-- Секции

local function placeSection(st: PlotState, s: Section, name: string): Model?
	local t = template(st.Level, name)
	if not t then
		return nil
	end
	local m = t:Clone()
	local root = m.PrimaryPart :: BasePart
	if math.abs(s.Scale - 1) > 0.01 then
		stretchX(m, s.Scale)
	end
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
		end
	end
	m:PivotTo(s.Base * CFrame.new(0, root.Size.Y / 2, 0))
	m.Name = string.format("%s_%d", s.Line.Name, s.Index)
	m.Parent = st.Folder
	return m
end

-- Никого в проёме секции (иначе починенная секция встанет на игрока или машину)
local overlapParams = OverlapParams.new()
overlapParams.FilterType = Enum.RaycastFilterType.Include

local function gapBlocked(s: Section): boolean
	local list: { Instance } = {}
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(list, player.Character)
		end
	end
	local cars = workspace:FindFirstChild("Cars")
	if cars then
		table.insert(list, cars)
	end
	overlapParams.FilterDescendantsInstances = list
	local box = s.Base * CFrame.new(0, 4.5, 0)
	return #workspace:GetPartBoundsInBox(box, Vector3.new(s.Length, 9, 3), overlapParams) > 0
end

local function repairCost(st: PlotState, owner: Player): number
	return math.floor(Config.HouseCost("Fence", st.Level, PlayerData.GetRebirths(owner)) * F.RepairCostShare)
end

-- Подряд идущие деревянные проломы на одной линии — выезды (Exits) для столбов
local function updateBreaches(st: PlotState)
	for _, b in st.Breaches do
		b:Destroy()
	end
	st.Breaches = {}
	local exits = st.Plot:FindFirstChild("Exits")
	if st.Level ~= 1 or not exits then
		return
	end
	local list = st.Sections
	local i = 1
	while i <= #list do
		local first = list[i]
		if not first.Broken then
			i += 1
			continue
		end
		local j = i
		while j + 1 <= #list and list[j + 1].Line == first.Line and list[j + 1].Broken do
			j += 1
		end
		local last = list[j]
		local x0, x1 = first.X - first.Length / 2, last.X + last.Length / 2
		local line = first.Line
		local part = Instance.new("Part")
		part.Name = string.format("Breach_%s_%d", line.Name, first.Index)
		part.Size = Vector3.new(x1 - x0, 6, 2)
		part.CFrame = line.CFrame * CFrame.new((x0 + x1) / 2, -line.Size.Y / 2 + 3, 0)
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Transparency = 1
		part.Parent = exits
		table.insert(st.Breaches, part)
		i = j + 1
	end
end

-- Деревянная секция разлетается: доски падают и тают (с игроками не сталкиваются — группа Ore)
local function shatter(model: Model, from: Vector3?)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.Name == "Collider" then
			d:Destroy()
		end
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 1 then
			d.CanCollide = true
			d.CanQuery = false
			d.CanTouch = false
			d.CollisionGroup = Collision.ORE
			d.Anchored = false
			local away = if from then (d.Position - from) * Vector3.new(1, 0, 1) else Vector3.zero
			if away.Magnitude > 0.01 then
				away = away.Unit
			end
			d.AssemblyLinearVelocity = away * 18 + Vector3.new(0, 10, 0)
			d.AssemblyAngularVelocity = Vector3.new(math.random() * 6 - 3, math.random() * 6 - 3, math.random() * 6 - 3)
			TweenService:Create(d, TweenInfo.new(2.5), { Transparency = 1 }):Play()
		end
	end
	task.delay(2.6, function()
		model:Destroy()
	end)
end

local function breakSection(st: PlotState, s: Section, from: Vector3?)
	if s.Broken or (st.Level ~= 1 and st.Level ~= 2) then
		return
	end
	local owner = PlotManager.GetOwner(st.Plot)
	if not owner then
		return
	end
	s.Broken = true
	s.BrokenAt = os.clock()
	local old = s.Model
	s.Model = nil
	if st.Level == 2 then
		s.Model = placeSection(st, s, "Hole")
		if old then
			old:Destroy()
		end
	elseif old then
		shatter(old, from)
	end
	if s.BreakPrompt then
		s.BreakPrompt.Enabled = false
	end
	s.RepairPrompt.ObjectText = "$" .. Config.FormatMoney(repairCost(st, owner))
	s.RepairPrompt.Enabled = true
	updateBreaches(st)
	alert(owner, "Fence broken!")
end

local function repairSection(st: PlotState, s: Section): boolean
	if not s.Broken then
		return true
	end
	if gapBlocked(s) then
		return false
	end
	if s.Model then
		s.Model:Destroy()
	end
	s.Broken = false
	s.Model = placeSection(st, s, s.Name)
	s.RepairPrompt.Enabled = false
	if s.BreakPrompt then
		s.BreakPrompt.Enabled = true
	end
	updateBreaches(st)
	return true
end

local function onBreak(st: PlotState, s: Section, prompt: ProximityPrompt, player: Player)
	local owner = PlotManager.GetOwner(st.Plot)
	if not owner or owner == player or st.Level ~= 1 or s.Broken then
		return
	end
	if not heldLongEnough(prompt, player) then
		return
	end
	local root = rootOf(player)
	if not root or (root.Position - s.Att.WorldPosition).Magnitude > prompt.MaxActivationDistance + 4 then
		return
	end
	breakSection(st, s, root.Position)
end

local function onRepair(st: PlotState, s: Section, player: Player)
	if PlotManager.GetOwner(st.Plot) ~= player or not s.Broken then
		return
	end
	if gapBlocked(s) then
		alert(player, "Clear the gap first")
		return
	end
	if not PlayerData.TrySpend(player, repairCost(st, player)) then
		return
	end
	repairSection(st, s)
end

local function buildLine(st: PlotState, line: BasePart)
	local t = template(st.Level, "Section")
	if not t then
		warn("[FenceService] Нет модели ServerStorage.Fences.Level" .. st.Level .. ".Section")
		return
	end
	local length = t:GetAttribute("Length")
	local L = if typeof(length) == "number" then length else (t.PrimaryPart :: BasePart).Size.X
	local hasB = template(st.Level, "SectionB") ~= nil
	local len = line.Size.X
	local n = math.max(1, math.round(len / L))
	local step = len / n
	for i = 1, n do
		local x = -len / 2 + step * (i - 0.5)
		local base = line.CFrame * CFrame.new(x, -line.Size.Y / 2, 0)
		local att = Instance.new("Attachment")
		att.Name = "FenceSection"
		att.Position = Vector3.new(x, -line.Size.Y / 2 + 3, 0)
		att.Parent = line
		local s: Section = {
			Line = line,
			Index = i,
			Name = if hasB and i % 2 == 0 then "SectionB" else "Section",
			X = x,
			Length = step,
			Scale = step / L,
			Base = base,
			Model = nil,
			Broken = false,
			BrokenAt = 0,
			Att = att,
			BreakPrompt = nil,
			RepairPrompt = newPrompt(att, "RepairPrompt", "Repair", "$0", 0.5, 8),
		}
		s.RepairPrompt.Enabled = false
		s.RepairPrompt.Triggered:Connect(function(player: Player)
			onRepair(st, s, player)
		end)
		if st.Level == 1 then
			local prompt = newPrompt(att, "BreakPrompt", "Break boards", "Wooden Fence", F.BreakHold, 7)
			trackHold(prompt)
			prompt.Triggered:Connect(function(player: Player)
				onBreak(st, s, prompt, player)
			end)
			s.BreakPrompt = prompt
		end
		s.Model = placeSection(st, s, s.Name)
		table.insert(st.Sections, s)
	end
end

------------------------------------------------------------------------------------------
-- Калитка

local function onPick(st: PlotState, gate: Model, prompt: ProximityPrompt, player: Player)
	local owner = PlotManager.GetOwner(st.Plot)
	if not owner or owner == player or st.Gate ~= gate or gate:GetAttribute("Open") then
		return
	end
	if not heldLongEnough(prompt, player) then
		return
	end
	local root = rootOf(player)
	local hinge = gate.PrimaryPart
	if not (root and hinge) or (root.Position - hinge.Position).Magnitude > prompt.MaxActivationDistance + 5 then
		return
	end
	st.PickedUntil = os.clock() + F.PickOpenTime
	st.PickOpened = true
	gate:SetAttribute("PickedUntil", workspace:GetServerTimeNow() + F.PickOpenTime)
	GateService.Open(gate, root.Position)
	allowed[player] = { Plot = st.Plot, Until = os.clock() + F.PickOpenTime + 3, Entered = false }
	alert(owner, "Gate picked! " .. player.DisplayName .. " is in your yard")
end

local function buildGate(st: PlotState)
	local spot = st.GateSpot
	local t = template(st.Level, "Gate")
	if not (spot and t) then
		return
	end
	local gate = t:Clone()
	local hinge = gate.PrimaryPart :: BasePart
	gate:PivotTo(spot.CFrame * CFrame.new(spot.Size.X / 2 - 0.1, -spot.Size.Y / 2 + hinge.Size.Y / 2, 0))
	gate.Name = "Gate"
	gate.Parent = st.Folder

	-- Подсказка взлома — с наружной стороны створки (двор — по ту сторону, где YardZone)
	local width = gate:GetAttribute("Width")
	local w = if typeof(width) == "number" then width else 4
	local inward = 1
	local zone = st.Yard[1]
	if zone and spot.CFrame:PointToObjectSpace(zone.Position).Z < 0 then
		inward = -1
	end
	local att = Instance.new("Attachment")
	att.Name = "PickAtt"
	att.Position = Vector3.new(-w / 2, 0, -inward * 1.2)
	att.Parent = hinge
	local hold = if st.Level >= 4 then F.LaserPickHold else F.PickHold
	local prompt = newPrompt(att, "PickPrompt", "Pick the lock", "Gate", hold, 7)
	trackHold(prompt)
	prompt.PromptButtonHoldBegan:Connect(function(player: Player)
		local owner = PlotManager.GetOwner(st.Plot)
		-- лазерный забор: хозяину тревога сразу, как только начали взлом (не чаще раза в 3 с)
		if st.Level >= 4 and owner and owner ~= player and os.clock() - st.LastAlarm > 3 then
			st.LastAlarm = os.clock()
			alert(owner, "ALARM! " .. player.DisplayName .. " is picking your gate!")
		end
	end)
	prompt.Triggered:Connect(function(player: Player)
		onPick(st, gate, prompt, player)
	end)

	st.Gate = gate
	gateToPlot[gate] = st
	gate.Destroying:Connect(function()
		gateToPlot[gate] = nil
	end)
	CollectionService:AddTag(gate, "Gate") -- GateService повесит подсказку Open / Close
end

local function canUseGate(gate: Model, player: Player): boolean
	local st = gateToPlot[gate]
	if not st then
		return true -- калитка не на участке (образцы билдера)
	end
	if PlotManager.GetOwner(st.Plot) == player or st.PickedUntil > os.clock() then
		return true
	end
	local root = rootOf(player)
	return root ~= nil and inYard(st, root.Position)
end

------------------------------------------------------------------------------------------
-- Ворота на въезд (Охрана 1) и лазеры

local function setDriveway(st: PlotState, open: boolean)
	if st.DrivewayOpen == open or not st.Driveway then
		return
	end
	st.DrivewayOpen = open
	for _, h in st.Hinges do
		local target = if open then h.Closed * CFrame.Angles(0, h.Angle, 0) else h.Closed
		TweenService:Create(h.Part, TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { CFrame = target }):Play()
	end
	if st.DrivewayPrompt then
		st.DrivewayPrompt.ActionText = if open then "Close" else "Open"
	end
end

-- Машина в проёме ворот: закрывать нельзя
local function carInDriveway(st: PlotState): boolean
	local spot = st.DrivewaySpot
	local cars = workspace:FindFirstChild("Cars")
	if not (spot and cars) then
		return false
	end
	overlapParams.FilterDescendantsInstances = { cars }
	local w = spot.Size.X
	return #workspace:GetPartBoundsInBox(spot.CFrame, Vector3.new(w, 12, w), overlapParams) > 0
end

local function buildDriveway(st: PlotState)
	local spot = st.DrivewaySpot
	-- Ворота того же вида, что забор; забора ещё нет — деревянные
	local t = template(math.max(st.Level, 1), "DrivewayGate") or template(0, "DrivewayGate")
	if st.Guard < 1 or not (spot and t) then
		return
	end
	local m = t:Clone()
	local root = m.PrimaryPart :: BasePart
	m:PivotTo(spot.CFrame * CFrame.new(0, -spot.Size.Y / 2 + root.Size.Y / 2, 0))
	m.Name = "DrivewayGate"
	m.Parent = st.Folder
	st.Driveway = m

	-- Створки открываются во двор: знак поворота такой, чтобы середина створки ушла к YardZone
	local zone = st.Yard[1]
	local inward = if zone and spot.CFrame:PointToObjectSpace(zone.Position).Z < 0 then -1 else 1
	st.Hinges = {}
	for _, name in { "HingeL", "HingeR" } do
		local hinge = m:FindFirstChild(name)
		if hinge and hinge:IsA("BasePart") then
			local side = if root.CFrame:PointToObjectSpace(hinge.Position).X < 0 then -1 else 1
			table.insert(st.Hinges, { Part = hinge, Closed = hinge.CFrame, Angle = side * inward * math.rad(90) })
		end
	end

	local att = Instance.new("Attachment")
	att.Name = "DrivewayAtt"
	att.Position = Vector3.new(0, -root.Size.Y / 2 + 3, 0)
	att.Parent = root
	local prompt = newPrompt(att, "DrivewayPrompt", "Open", "Padlocked Gate", 0, 10)
	prompt.Triggered:Connect(function(player: Player)
		if PlotManager.GetOwner(st.Plot) ~= player then
			return -- ворота открывает только хозяин
		end
		if st.DrivewayOpen then
			if carInDriveway(st) then
				return
			end
			st.ManualOpen = false
			setDriveway(st, false)
		else
			st.ManualOpen = true
			setDriveway(st, true)
		end
	end)
	st.DrivewayPrompt = prompt
end

-- Лазерный забор: красные лучи поперёк въезда (только вид; ловит чужаков YardZone)
local function buildLasers(st: PlotState)
	local spot = st.DrivewaySpot
	if st.Level < 4 or not spot then
		return
	end
	for i, y in { 1.5, 3.5, 5.5, 7.5 } do
		local beam = Instance.new("Part")
		beam.Name = "Laser" .. i
		beam.Size = Vector3.new(spot.Size.X, 0.12, 0.12)
		beam.CFrame = spot.CFrame * CFrame.new(0, -spot.Size.Y / 2 + y, 0.6)
		beam.Color = LASER_COLOR
		beam.Material = Enum.Material.Neon
		beam.Transparency = 0.25
		beam.Anchored = true
		beam.CanCollide = false
		beam.CanQuery = false
		beam.CanTouch = false
		beam.CastShadow = false
		beam.Parent = st.Folder
	end
end

-- Чужак попал под лазер: высадить из машины и отправить на площадь у кучи
local function zap(player: Player, st: PlotState)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (character and humanoid) then
		return
	end
	local seat = humanoid.SeatPart
	if seat then
		for _, s in CarService.GetAll() do
			if seat:IsDescendantOf(s.Model) then
				CarService.Eject(s)
			end
		end
		local weld = seat:FindFirstChild("SeatWeld")
		if weld then
			weld:Destroy()
		end
	end
	local map = workspace:FindFirstChild("Map")
	local square = map and map:FindFirstChild("HeapSquare")
	local target = if square and square:IsA("BasePart")
		then square.Position + Vector3.new(math.random(-8, 8), square.Size.Y / 2 + 4, math.random(-8, 8))
		else Vector3.new(0, 10, 160)
	character:PivotTo(CFrame.new(target))
	alert(player, "Laser fence! You were thrown out")
	alert(PlotManager.GetOwner(st.Plot), "Laser fence stopped " .. player.DisplayName)
end

------------------------------------------------------------------------------------------
-- Ножницы (металлический забор)

local function cancelCut(player: Player)
	if cutting[player] then
		cutting[player] = nil
		player:SetAttribute("CutEndsAt", nil)
		player:SetAttribute("CutTime", nil)
	end
end

local function onCut(player: Player, tool: Tool)
	if cutting[player] then
		return
	end
	local root = rootOf(player)
	if not root then
		return
	end
	-- Ближайшая целая металлическая секция чужого участка перед игроком
	local bestState: PlotState? = nil
	local bestSection: Section? = nil
	local best = F.CutRange
	for _, st in plots do
		local owner = PlotManager.GetOwner(st.Plot)
		if st.Level ~= 2 or not owner or owner == player then
			continue
		end
		for _, s in st.Sections do
			if s.Broken then
				continue
			end
			local p = s.Base:PointToObjectSpace(root.Position)
			if math.abs(p.X) <= s.Length / 2 + 0.5 and math.abs(p.Z) <= best then
				best = math.abs(p.Z)
				bestState = st
				bestSection = s
			end
		end
	end
	if not (bestState and bestSection) then
		return
	end
	cutting[player] = { State = bestState, Section = bestSection, From = root.Position, EndsAt = os.clock() + F.CutHold, Tool = tool }
	player:SetAttribute("CutTime", F.CutHold)
	player:SetAttribute("CutEndsAt", workspace:GetServerTimeNow() + F.CutHold)
	local anim = Instance.new("StringValue")
	anim.Name = "toolanim"
	anim.Value = "Slash"
	anim.Parent = tool
end

local function makeStubCutters(): Tool
	local tool = Instance.new("Tool")
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.35, 0.35, 2.2) -- рукояти вдоль Z
	handle.Color = Color3.fromRGB(180, 30, 30)
	handle.Material = Enum.Material.Plastic
	handle.CanCollide = false
	handle.Massless = true
	handle.Parent = tool
	for i, x in { -0.12, 0.12 } do
		local blade = Instance.new("Part")
		blade.Name = "Blade" .. i
		blade.Size = Vector3.new(0.15, 0.25, 1.2)
		blade.Color = Color3.fromRGB(70, 70, 75)
		blade.Material = Enum.Material.Metal
		blade.CanCollide = false
		blade.Massless = true
		blade.CFrame = handle.CFrame * CFrame.new(x, 0, -1.6) * CFrame.Angles(0, -x * 1.5, 0)
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = handle
		weld.Part1 = blade
		weld.Parent = blade
		blade.Parent = tool
	end
	tool.GripPos = Vector3.new(0, 0, 0.6)
	return tool
end

local function giveCutters(player: Player)
	local backpack = player:WaitForChild("Backpack", 10)
	if not backpack or backpack:FindFirstChild("Cutters") then
		return
	end
	local tools = ServerStorage:FindFirstChild("Tools")
	local t = tools and tools:FindFirstChild("Cutters")
	local tool = if t and t:IsA("Tool") then t:Clone() else makeStubCutters()
	tool.Name = "Cutters"
	tool.ToolTip = "Bolt cutters: cut a hole in a metal fence (stand still)"
	tool.CanBeDropped = false
	tool.Activated:Connect(function()
		onCut(player, tool)
	end)
	tool.Unequipped:Connect(function()
		cancelCut(player)
	end)
	tool.Parent = backpack
end

------------------------------------------------------------------------------------------
-- Сборка участка

local function clear(st: PlotState)
	st.Folder:ClearAllChildren()
	for _, line in st.Lines do
		for _, d in line:GetChildren() do
			if d.Name == "FenceSection" then
				d:Destroy()
			end
		end
	end
	for _, b in st.Breaches do
		b:Destroy()
	end
	st.Breaches = {}
	st.Sections = {}
	st.Gate = nil
	st.PickedUntil = 0
	st.PickOpened = false
	st.Driveway = nil
	st.DrivewayPrompt = nil
	st.Hinges = {}
	st.DrivewayOpen = false
	st.ManualOpen = false
	for player, c in cutting do
		if c.State == st then
			cancelCut(player)
		end
	end
	for player, a in allowed do
		if a.Plot == st.Plot then
			allowed[player] = nil
		end
	end
end

-- Построить забор по уровню хозяина (вызывать после покупки fence / guard и при смене хозяина)
function FenceService.Refresh(plot: Model)
	local st = plots[plot]
	if not st then
		return
	end
	clear(st)
	local owner = PlotManager.GetOwner(plot)
	st.Level = if owner then PlayerData.GetLevel(owner, "fence") else 0
	st.Guard = if owner then PlayerData.GetLevel(owner, "guard") else 0
	plot:SetAttribute("FenceLevel", st.Level)
	if st.Level > 0 then
		for _, line in st.Lines do
			buildLine(st, line)
		end
		buildGate(st)
		buildLasers(st)
	end
	buildDriveway(st)
end

------------------------------------------------------------------------------------------
-- Циклы

-- Машина на скорости пробивает деревянную секцию. Ломаем заранее, по сближению: физику машины
-- считает клиент водителя, и без запаса машина успела бы упереться в забор до решения сервера.
local function carImpacts()
	for _, car in CarService.GetAll() do
		local chassis = car.Model.PrimaryPart
		if not chassis then
			continue
		end
		local v = chassis.AssemblyLinearVelocity * Vector3.new(1, 0, 1)
		if v.Magnitude < F.CarBreakSpeed then
			continue
		end
		for _, st in plots do
			if st.Level ~= 1 then
				continue
			end
			for _, s in st.Sections do
				if s.Broken then
					continue
				end
				local p = s.Base:PointToObjectSpace(chassis.Position)
				if math.abs(p.X) > s.Length / 2 + CAR_HALF_WIDTH then
					continue
				end
				local vz = s.Base:VectorToObjectSpace(v).Z
				-- едет к забору и достаточно быстро поперёк него
				if p.Z * vz >= 0 or math.abs(vz) < F.CarBreakSpeed * 0.5 then
					continue
				end
				if math.abs(p.Z) <= CAR_HALF_LENGTH + 2 + math.abs(vz) * 0.25 then
					breakSection(st, s, chassis.Position)
				end
			end
		end
	end
end

local function tickPlayers()
	local now = os.clock()
	for _, player in Players:GetPlayers() do
		local root = rootOf(player)
		local inside: PlotState? = nil
		if root then
			for _, st in plots do
				if inYard(st, root.Position) then
					inside = st
					break
				end
			end
		end
		player:SetAttribute("InYard", if inside then inside.Plot.Name else nil)

		local a = allowed[player]
		if a then
			if inside and inside.Plot == a.Plot then
				a.Entered = true
			elseif a.Entered or now > a.Until then
				allowed[player] = nil
			end
		end
		if inside and inside.Level >= 4 then
			local owner = PlotManager.GetOwner(inside.Plot)
			local pass = allowed[player]
			if owner and owner ~= player and not (pass and pass.Plot == inside.Plot) then
				zap(player, inside)
			end
		end
	end

	-- Резка ножницами: стоять на месте, держать ножницы в руках
	for player, c in cutting do
		local root = rootOf(player)
		local moved = if root then ((root.Position - c.From) * Vector3.new(1, 0, 1)).Magnitude else math.huge
		if moved > F.CutMoveLimit or c.Tool.Parent ~= player.Character or c.Section.Broken or c.State.Level ~= 2 then
			cancelCut(player)
		elseif now >= c.EndsAt then
			cancelCut(player)
			breakSection(c.State, c.Section, if root then root.Position else nil)
		end
	end
end

local function tickPlots()
	local now = os.clock()
	for _, st in plots do
		-- проломы чинятся сами
		for _, s in st.Sections do
			if s.Broken and now - s.BrokenAt >= F.RepairTime then
				repairSection(st, s)
			end
		end
		-- взломанная калитка закрывается
		local gate = st.Gate
		if gate and st.PickOpened and now > st.PickedUntil then
			st.PickOpened = false
			gate:SetAttribute("PickedUntil", nil)
			GateService.Close(gate)
		end
		-- ворота перед машиной хозяина (он за рулём, машина не угнана)
		if st.Driveway and st.DrivewaySpot then
			local owner = PlotManager.GetOwner(st.Plot)
			local car = CarService.GetState(st.Plot)
			local chassis = car and car.Model.PrimaryPart
			local near = owner ~= nil
				and car ~= nil
				and car.Driver == owner
				and car.Thief == nil
				and chassis ~= nil
				and (chassis.Position - st.DrivewaySpot.Position).Magnitude <= F.GuardGateRange
			if near then
				st.CarSeenAt = now
				setDriveway(st, true)
			elseif st.DrivewayOpen and not st.ManualOpen and now - st.CarSeenAt > 1.5 and not carInDriveway(st) then
				setDriveway(st, false)
			end
		end
	end
end

------------------------------------------------------------------------------------------

function FenceService.OnPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function()
		cancelCut(player)
		giveCutters(player)
	end)
	if player.Character then
		task.spawn(giveCutters, player)
	end
end

function FenceService.OnPlayerRemoving(player: Player)
	cutting[player] = nil
	allowed[player] = nil
	holdBegan[player] = nil
end

function FenceService.Init()
	for _, plot in PlotManager.GetPlots() do
		local linesFolder = plot:FindFirstChild("FenceLines")
		local yardFolder = plot:FindFirstChild("YardZone")
		if not (linesFolder and yardFolder) then
			warn("[FenceService] У участка " .. plot.Name .. " нет FenceLines / YardZone — забора не будет")
			continue
		end
		local lines: { BasePart } = {}
		for _, l in linesFolder:GetChildren() do
			if l:IsA("BasePart") then
				table.insert(lines, l)
			end
		end
		table.sort(lines, function(a, b)
			return a.Name < b.Name
		end)
		local yard: { BasePart } = {}
		for _, z in yardFolder:GetChildren() do
			if z:IsA("BasePart") then
				table.insert(yard, z)
			end
		end
		-- основная зона (самая большая) — первой: по ней определяем, где двор
		table.sort(yard, function(a, b)
			return a.Size.Magnitude > b.Size.Magnitude
		end)
		local gateSpot = plot:FindFirstChild("FenceGateSpot")
		local drivewaySpot = plot:FindFirstChild("DrivewaySpot")
		local folder = Instance.new("Folder")
		folder.Name = "Fence"
		folder.Parent = plot
		plots[plot] = {
			Plot = plot,
			Level = 0,
			Guard = 0,
			Folder = folder,
			Lines = lines,
			Yard = yard,
			GateSpot = if gateSpot and gateSpot:IsA("BasePart") then gateSpot else nil,
			DrivewaySpot = if drivewaySpot and drivewaySpot:IsA("BasePart") then drivewaySpot else nil,
			Sections = {},
			Breaches = {},
			Gate = nil,
			PickedUntil = 0,
			PickOpened = false,
			LastAlarm = 0,
			Driveway = nil,
			DrivewayPrompt = nil,
			Hinges = {},
			DrivewayOpen = false,
			ManualOpen = false,
			CarSeenAt = 0,
		}
	end
	GateService.SetAccessCheck(canUseGate)

	task.spawn(function()
		while true do
			task.wait(0.05)
			carImpacts()
		end
	end)
	task.spawn(function()
		while true do
			task.wait(0.2)
			tickPlayers()
		end
	end)
	task.spawn(function()
		while true do
			task.wait(0.25)
			tickPlots()
		end
	end)
end

return FenceService
