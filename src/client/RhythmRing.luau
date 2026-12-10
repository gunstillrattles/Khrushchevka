--!strict
-- RhythmRing: кольцо такта над жилой своего участка (только визуал, всё решает сервер).
-- Внешний круг сжимается к внутреннему и совпадает с ним в момент такта.
-- Внутренний круг зеленеет, пока идёт зелёная зона. Ниже — текущее комбо.
--
-- Такт клиент отсчитывает от своего первого клика серии — тем же RhythmClock, что сервер:
-- такты ускоряются, промах откатывает темп. Когда сервер сообщает HitResult = "start",
-- клиент переякоривается на свой последний клик; после каждого удара берёт темп сервера (BeatDrift).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local RhythmClock = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("RhythmClock"))

local player = Players.LocalPlayer
local INNER = 0.42 -- размер внутреннего круга (доля области кольца)

local COLOR_IDLE = Color3.fromRGB(200, 200, 200)
local COLOR_ZONE = Color3.fromRGB(110, 255, 130)
local COLOR_BEAT = Color3.fromRGB(110, 255, 130)
local COLOR_MISS = Color3.fromRGB(255, 160, 60)

type Ring = {
	Outer: Frame,
	InnerStroke: UIStroke,
	ComboLabel: TextLabel,
}

local RhythmRing = {}

local rings: { Ring } = {}
local attachedVeins: { [Instance]: boolean } = {}
local clock: RhythmClock.Clock? = nil -- расписание тактов текущей серии (nil — серии нет)
local lastClick = -math.huge

local function metroLevel(): number
	local metro = player:GetAttribute("Lvl_metro")
	return if typeof(metro) == "number" then metro else 0
end

local function circle(parent: Instance, size: number, color: Color3, thickness: number): (Frame, UIStroke)
	local f = Instance.new("Frame")
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = UDim2.fromScale(size, size)
	f.BackgroundTransparency = 1
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = f
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Parent = f
	f.Parent = parent
	return f, stroke
end

local function onLocalClick()
	local now = os.clock()
	local c = clock
	if c == nil or RhythmClock.IsDead(c, now, metroLevel()) then
		clock = RhythmClock.New(now)
	else
		RhythmClock.Hit(c, now, metroLevel()) -- тот же расчёт, что на сервере: промах замедлит темп
	end
	lastClick = now
end

local function attachToVein(vein: BasePart)
	if attachedVeins[vein] then
		return
	end
	attachedVeins[vein] = true

	local gui = Instance.new("BillboardGui")
	gui.Name = "RhythmRing"
	gui.Size = UDim2.fromScale(6, 7.5) -- в studs
	gui.AlwaysOnTop = true
	gui.MaxDistance = 45
	gui.LightInfluence = 0
	gui.ResetOnSpawn = false -- иначе после смерти/респавна кольцо удаляется из PlayerGui
	gui.Adornee = vein

	local area = Instance.new("Frame")
	area.Size = UDim2.fromScale(1, 0.8)
	area.BackgroundTransparency = 1
	area.Parent = gui
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = area

	local _, innerStroke = circle(area, INNER, COLOR_IDLE, 4)
	local outer = circle(area, 1, Color3.fromRGB(255, 255, 255), 2)

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 0.2)
	label.Position = UDim2.fromScale(0, 0.8)
	label.BackgroundTransparency = 1
	label.TextScaled = true
	label.Font = Enum.Font.GothamBlack
	label.TextColor3 = Color3.fromRGB(255, 255, 255)
	label.TextStrokeTransparency = 0.3
	label.Text = "Hit the beat!"
	label.Parent = gui

	gui.Parent = player:WaitForChild("PlayerGui")
	table.insert(rings, { Outer = outer, InnerStroke = innerStroke, ComboLabel = label })

	-- Клик по жиле приходит и на клиент: по нему запускаем визуальный такт
	local click = vein:WaitForChild("ClickDetector", 10)
	if click and click:IsA("ClickDetector") then
		click.MouseClick:Connect(onLocalClick)
	end
end

-- Жила ли это нашего участка (часть Veins/*)
local function isVein(inst: Instance): boolean
	return inst:IsA("BasePart") and inst.Parent ~= nil and inst.Parent.Name == "Veins"
end

local watchedPlots: { [Instance]: boolean } = {}

-- Включён StreamingEnabled: детали участка могут прийти позже скрипта,
-- поэтому берём уже пришедшие жилы и ловим новые через DescendantAdded.
local function tryAttach()
	local plots = workspace:FindFirstChild("Plots")
	if not plots then
		return
	end
	for _, plot in plots:GetChildren() do
		if plot:GetAttribute("OwnerUserId") == player.UserId and not watchedPlots[plot] then
			watchedPlots[plot] = true
			for _, d in plot:GetDescendants() do
				if isVein(d) then
					task.spawn(attachToVein, d :: BasePart)
				end
			end
			plot.DescendantAdded:Connect(function(d)
				if isVein(d) then
					task.spawn(attachToVein, d :: BasePart)
				end
			end)
		end
	end
end

local function comboText(): string
	local combo = player:GetAttribute("Combo")
	if typeof(combo) ~= "number" or combo <= 1 then
		return if clock then "×1" else "Hit the beat!"
	end
	return string.format("×%.1f", combo)
end

-- Вспышка надписи после ответа сервера
local function onHitResult()
	local result = player:GetAttribute("HitResult")
	if result == "start" then
		clock = RhythmClock.New(lastClick) -- сервер начал серию с этого удара: синхронизируемся
	else
		local drift = player:GetAttribute("BeatDrift")
		local c = clock
		if c and typeof(drift) == "number" then
			RhythmClock.ApplyDrift(c, drift) -- темп как у сервера, если промах засчитан иначе
		end
	end
	local color = if result == "beat" then COLOR_BEAT elseif result == "miss" then COLOR_MISS else Color3.fromRGB(255, 255, 255)
	for _, ring in rings do
		ring.ComboLabel.TextColor3 = color
		TweenService:Create(ring.ComboLabel, TweenInfo.new(0.4), { TextColor3 = Color3.fromRGB(255, 255, 255) }):Play()
	end
end

local function render()
	local now = os.clock()
	local metro = metroLevel()
	local c = clock
	if c and RhythmClock.IsDead(c, now, metro) then
		clock = nil
		c = nil
	end
	local text = comboText()

	-- Доля текущего такта и его длина: с каждым тактом длина меньше — круг сжимается быстрее
	local frac, interval = 0, 1
	if c then
		frac, interval = RhythmClock.Frac(c, now)
	end

	for _, ring in rings do
		ring.ComboLabel.Text = text
		if c == nil then
			ring.Outer.Visible = false
			ring.InnerStroke.Color = COLOR_IDLE
			ring.InnerStroke.Thickness = 4
		else
			-- Внешний круг сжимается от 1 до INNER и встречает внутренний ровно в такт
			local size = INNER + (1 - INNER) * (1 - frac)
			ring.Outer.Visible = true
			ring.Outer.Size = UDim2.fromScale(size, size)
			local offset = math.min(frac, 1 - frac) * interval
			local inZone = offset <= RhythmClock.Window(metro, interval)
			ring.InnerStroke.Color = if inZone then COLOR_ZONE else COLOR_IDLE
			ring.InnerStroke.Thickness = if inZone then 7 else 4
		end
	end
end

function RhythmRing.Start()
	player:GetAttributeChangedSignal("HitSeq"):Connect(onHitResult)

	-- Участок выдаётся сервером; ждём, пока OwnerUserId станет нашим
	local plots = workspace:WaitForChild("Plots")
	local function watch(plot: Instance)
		plot:GetAttributeChangedSignal("OwnerUserId"):Connect(tryAttach)
		tryAttach()
	end
	for _, plot in plots:GetChildren() do
		watch(plot)
	end
	plots.ChildAdded:Connect(watch) -- модели участков тоже могут прийти позже (streaming)

	RunService.RenderStepped:Connect(render)
end

return RhythmRing
