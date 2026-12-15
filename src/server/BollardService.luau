--!strict
-- BollardService: антиугонные столбы (план 3B, шаг B9; покупка — апгрейд bollards, синяя кнопка).
--
-- Выезды со двора — любые BasePart в папке участка Exits (невидимые, без коллизий; ширина выезда —
-- размер по X детали, низ детали стоит на земле). Блок C кладёт туда же проломы забора
-- (появился/исчез пролом = добавилась/удалилась деталь) — ряд столбов строится и убирается сам.
-- Поперёк каждого выезда ряд столбов с шагом не больше Bollards.MaxStep: пешеход проходит, машина нет.
--
-- Столбы есть только у купивших. Опущены (торчит только верх), пока машиной управляет хозяин или никто;
-- подняты, пока машина участка угнана (CarTheftService вызывает Refresh). Столб, в котором стоит машина,
-- ждёт, пока она отъедет, — иначе он подбросит машину.
-- Модель столба — ServerStorage.Bollard (BasePart, высота по Y); если её нет — жёлто-чёрная заглушка.
-- ServerStorage.BollardBase — основание в земле, всегда на месте (необязательно).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local CarService = require(script.Parent.CarService)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)

local B = Config.Bollards

type Post = {
	Part: BasePart,
	Base: BasePart?, -- основание, не двигается
	Up: CFrame, -- поднят
	Down: CFrame, -- опущен (над землёй только верх)
	Raised: boolean,
}

local BollardService = {}

local postsOf: { [Model]: { [BasePart]: { Post } } } = {} -- участок → выезд → столбы
local folderOf: { [Model]: Folder } = {}
local wantRaised: { [Model]: boolean } = {}

local tweenInfo = TweenInfo.new(B.RiseTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local function owned(plot: Model): boolean
	local owner = PlotManager.GetOwner(plot)
	return owner ~= nil and PlayerData.GetLevel(owner, "bollards") >= 1
end

-- Столб: модель билдера или заглушка; возвращает деталь и поворот (высота столба — вдоль мировой Y)
local function makePart(): (BasePart, CFrame)
	local template = ServerStorage:FindFirstChild("Bollard")
	if template and template:IsA("BasePart") then
		local p = template:Clone()
		p.Size = Vector3.new(p.Size.X, B.Height, p.Size.Z)
		return p, CFrame.identity
	end
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Cylinder -- ось цилиндра — X, поэтому поворачиваем на 90° вокруг Z
	p.Size = Vector3.new(B.Height, B.Diameter, B.Diameter)
	p.Color = Color3.fromRGB(240, 190, 30)
	p.Material = Enum.Material.Metal
	local band = Instance.new("Part")
	band.Name = "Band"
	band.Shape = Enum.PartType.Cylinder
	band.Size = Vector3.new(0.5, B.Diameter + 0.05, B.Diameter + 0.05)
	band.Color = Color3.fromRGB(25, 25, 25)
	band.Material = Enum.Material.Metal
	band.CanCollide = false
	band.CanQuery = false
	band.Massless = true
	band.Anchored = false
	-- Weld с явным C0, не WeldConstraint: тот запоминает смещение при входе в workspace,
	-- а столб к тому времени уже переставлен — полоса осталась бы в начале координат
	local weld = Instance.new("Weld")
	weld.Part0 = p
	weld.Part1 = band
	weld.C0 = CFrame.new(B.Height / 2 - 0.6, 0, 0) -- чёрная полоса под верхом
	weld.Parent = band
	band.Parent = p
	return p, CFrame.Angles(0, 0, math.pi / 2)
end

local function clearExit(plot: Model, exit: BasePart)
	local rows = postsOf[plot]
	local posts = rows and rows[exit]
	if not (rows and posts) then
		return
	end
	for _, post in posts do
		post.Part:Destroy()
		if post.Base then
			post.Base:Destroy()
		end
	end
	rows[exit] = nil
end

local function buildExit(plot: Model, exit: BasePart)
	clearExit(plot, exit)
	local folder = folderOf[plot]
	if not folder then
		return
	end
	local width = exit.Size.X
	local count = math.max(2, math.ceil(width / B.MaxStep) + 1)
	local step = width / (count - 1)
	local ground = -exit.Size.Y / 2 -- низ детали выезда, в её осях
	local flat = CFrame.lookAlong(exit.Position, Vector3.new(exit.CFrame.LookVector.X, 0, exit.CFrame.LookVector.Z))
	local posts: { Post } = {}
	for i = 0, count - 1 do
		local x = -width / 2 + step * i
		local base = exit.CFrame:PointToWorldSpace(Vector3.new(x, ground, 0))
		local part, turn = makePart()
		local at = flat - flat.Position + base
		local up = at * CFrame.new(0, B.Height / 2, 0) * turn
		local down = at * CFrame.new(0, -B.Height / 2 + 0.2, 0) * turn
		part.Name = string.format("%s_%d", exit.Name, i + 1)
		part.Anchored = true
		part.CanCollide = false
		part.CFrame = down
		for _, d in part:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = false
			end
		end
		part.Parent = folder
		local baseTemplate = ServerStorage:FindFirstChild("BollardBase")
		local basePart: BasePart? = nil
		if baseTemplate and baseTemplate:IsA("BasePart") then
			local b = baseTemplate:Clone()
			b.Anchored = true
			b.CanCollide = false
			b.CFrame = at * CFrame.new(0, b.Size.Y / 2, 0)
			b.Parent = folder
			basePart = b
		end
		table.insert(posts, { Part = part, Base = basePart, Up = up, Down = down, Raised = false })
	end
	postsOf[plot] = postsOf[plot] or {}
	;(postsOf[plot] :: { [BasePart]: { Post } })[exit] = posts
end

local function exitsOf(plot: Model): { BasePart }
	local list: { BasePart } = {}
	local exits = plot:FindFirstChild("Exits")
	if exits then
		for _, e in exits:GetChildren() do
			if e:IsA("BasePart") then
				table.insert(list, e)
			end
		end
	end
	return list
end

-- Машина в объёме поднятого столба: поднимать нельзя
local overlapParams = OverlapParams.new()
overlapParams.FilterType = Enum.RaycastFilterType.Include

local function blocked(post: Post): boolean
	local cars = workspace:FindFirstChild("Cars")
	if not cars then
		return false
	end
	overlapParams.FilterDescendantsInstances = { cars }
	local size = Vector3.new(B.Diameter + 0.4, B.Height, B.Diameter + 0.4)
	return #workspace:GetPartBoundsInBox(CFrame.new(post.Up.Position), size, overlapParams) > 0
end

local function apply(plot: Model)
	local raise = wantRaised[plot] == true
	for _, posts in postsOf[plot] or {} do
		for _, post in posts do
			if post.Raised == raise or (raise and blocked(post)) then
				continue
			end
			post.Raised = raise
			post.Part.CanCollide = raise
			TweenService:Create(post.Part, tweenInfo, { CFrame = if raise then post.Up else post.Down }):Play()
		end
	end
end

-- Пересчитать столбы участка: куплены ли, угнана ли машина
function BollardService.Refresh(plot: Model)
	if not folderOf[plot] then
		return
	end
	if not owned(plot) then
		for _, exit in exitsOf(plot) do
			clearExit(plot, exit)
		end
		wantRaised[plot] = false
		return
	end
	for _, exit in exitsOf(plot) do
		if not (postsOf[plot] and (postsOf[plot] :: { [BasePart]: { Post } })[exit]) then
			buildExit(plot, exit)
		end
	end
	local s = CarService.GetState(plot)
	wantRaised[plot] = s ~= nil and s.Thief ~= nil
	apply(plot)
end

function BollardService.Init()
	for _, plot in PlotManager.GetPlots() do
		local exits = plot:FindFirstChild("Exits")
		if not exits then
			warn("[BollardService] У участка " .. plot.Name .. " нет папки Exits — столбы ставить некуда")
			continue
		end
		local folder = Instance.new("Folder")
		folder.Name = "Bollards"
		folder.Parent = plot
		folderOf[plot] = folder
		postsOf[plot] = {}
		-- Новый выезд (пролом забора в блоке C) — ряд столбов; выезд исчез (пролом починили) — убрать
		exits.ChildAdded:Connect(function(e)
			if e:IsA("BasePart") then
				BollardService.Refresh(plot)
			end
		end)
		exits.ChildRemoved:Connect(function(e)
			if e:IsA("BasePart") then
				clearExit(plot, e)
			end
		end)
	end
	-- Столб, которому мешала машина, поднимется, когда она отъедет
	task.spawn(function()
		while true do
			task.wait(0.5)
			for plot, raise in wantRaised do
				if raise then
					apply(plot)
				end
			end
		end
	end)
end

return BollardService
