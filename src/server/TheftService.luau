--!strict
-- TheftService: кража пачек с чужой ленты, переноска, сдача в свой приёмник, метла (план 3B, блок B).
--
-- Кража: неподвижные подсказки Steal вдоль ленты (StealPoint каждые STEAL_POINT_STEP studs), по нажатию
-- снимаем ближайшую к вору пачку. На самих пачках подсказку не вешаем: пачки едут, ближайшая подсказка
-- меняется каждые 0.2–0.4 с, и удержание E (Theft.StealHold) сбрасывалось (найдено в тесте 2026-12-11).
-- Пачку с ленты удаляем, вместо неё вор несёт
-- над головой «ношу» (CarriedOre) с теми же Ore / Value / Stage. Пачку не переносим: пачку на ленте
-- через Tech.OreLifetime удаляет Debris, а нести можно до Theft.CarryTimeout.
-- Сдача: подсказка Deposit на каждом приёмнике; сервер платит только у своего. Вор получает не цену пачки
-- хозяина, а Config.StolenPackPayout — по своей цене руды и не больше нескольких секунд своего базового дохода.
-- Метла: хозяин бьёт того, кто несёт руду с его участка, — пачка падает на землю (DroppedOre),
-- поднять её может любой (Pick up), но вор после удара оглушён на Theft.StunAfterHit.
-- Срыв (смерть, выход, таймаут, пачка долго лежит) — цена пачки хозяину. Руда не теряется.
--
-- Атрибуты: на персонаже несущего CarryingFrom = UserId хозяина руды (клиент TheftFx рисует контур);
-- на игроке DepositValue + DepositSeq (всплывающее «+$»), на участке игрока не пишем ничего.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local BeltService = require(script.Parent.BeltService)
local Collision = require(script.Parent.Collision)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)

local T = Config.Theft

-- Руда, которую несут или которая лежит: всё, что нужно, чтобы её оплатить и нарисовать
type Loot = {
	OwnerUserId: number, -- чья руда (хозяин участка, с которого её сняли)
	Ore: number,
	Value: number,
	Stage: number,
	BaseSize: number,
}

type Carry = {
	Loot: Loot,
	Part: BasePart, -- ноша над головой
	Humanoid: Humanoid,
	BaseSpeed: number, -- WalkSpeed до кражи
	Conns: { RBXScriptConnection },
}

local TheftService = {}

local carrying: { [Player]: Carry } = {}
local stunnedUntil: { [Player]: number } = {}
local lastSwing: { [Player]: number } = {}
-- Для лога темпа: украдено (сдано чужой руды) и потеряно (свою руду сдали другие)
local stolen: { [Player]: number } = {}
local lost: { [Player]: number } = {}

-- Удар метлой, когда рядом нет несущего пачку: CarTheftService проверяет угонщиков машины
local swingHandlers: { (player: Player, root: BasePart) -> boolean } = {}

local carriedFolder: Folder
local droppedFolder: Folder

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function near(player: Player, pos: Vector3, dist: number): boolean
	local root = rootOf(player)
	return root ~= nil and (root.Position - pos).Magnitude <= dist
end

local function lootText(loot: Loot): string
	return Config.OreStageOf(loot.Stage).OreName .. " · $" .. Config.FormatMoney(loot.Value)
end

-- Цена пачки хозяину (срыв кражи); если хозяин вышел — руда пропадает
local function payOwner(loot: Loot)
	local owner = Players:GetPlayerByUserId(loot.OwnerUserId)
	if owner then
		PlayerData.AddMoney(owner, loot.Value)
	end
end

local function lootFromAttributes(inst: Instance, ownerUserId: number): Loot?
	local ore, value, stage, baseSize =
		inst:GetAttribute("Ore"), inst:GetAttribute("Value"), inst:GetAttribute("Stage"), inst:GetAttribute("BaseSize")
	if typeof(ore) ~= "number" or typeof(value) ~= "number" or typeof(stage) ~= "number" or typeof(baseSize) ~= "number" then
		return nil
	end
	return { OwnerUserId = ownerUserId, Ore = ore, Value = value, Stage = stage, BaseSize = baseSize }
end

local function writeAttributes(inst: Instance, loot: Loot)
	inst:SetAttribute("OwnerUserId", loot.OwnerUserId)
	inst:SetAttribute("Ore", loot.Ore)
	inst:SetAttribute("Value", loot.Value)
	inst:SetAttribute("Stage", loot.Stage)
	inst:SetAttribute("BaseSize", loot.BaseSize)
end

-- Деталь руды с видом стадии (невидимый хитбокс + модель Look)
local function makeOrePart(name: string, loot: Loot, cf: CFrame): Part
	local p = Instance.new("Part")
	p.Name = name
	p.CFrame = cf
	p.CollisionGroup = Collision.ORE
	BeltService.SetLook(p, loot.Stage, loot.BaseSize)
	writeAttributes(p, loot)
	return p
end

local function newPrompt(parent: Instance, name: string, action: string, object: string, hold: number, dist: number): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = name
	prompt.ActionText = action
	prompt.ObjectText = object
	prompt.HoldDuration = hold
	prompt.MaxActivationDistance = dist
	prompt.RequiresLineOfSight = false
	prompt.Parent = parent
	return prompt
end

------------------------------------------------------------------------------------------
-- Переноска

local startCarry: (player: Player, loot: Loot) -> boolean
local dropLoot: (loot: Loot, pos: Vector3) -> ()

-- Закончить переноску. Возвращает руду (или nil, если игрок ничего не нёс).
local function endCarry(player: Player): Loot?
	local c = carrying[player]
	if not c then
		return nil
	end
	carrying[player] = nil
	for _, conn in c.Conns do
		conn:Disconnect()
	end
	c.Part:Destroy()
	if c.Humanoid.Parent then
		c.Humanoid.WalkSpeed = c.BaseSpeed
	end
	local character = player.Character
	if character then
		character:SetAttribute("CarryingFrom", nil)
	end
	return c.Loot
end

-- Срыв кражи: смерть, выход, таймаут — цена хозяину
local function failCarry(player: Player)
	local loot = endCarry(player)
	if loot then
		payOwner(loot)
	end
end

-- Выронить ношу на землю рядом с игроком (удар метлой, сел в машину)
local function dropCarry(player: Player)
	local root = rootOf(player)
	local loot = endCarry(player)
	if loot then
		if root then
			dropLoot(loot, root.Position + root.CFrame.LookVector * 2)
		else
			payOwner(loot)
		end
	end
end

startCarry = function(player: Player, loot: Loot): boolean
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local head = character and character:FindFirstChild("Head")
	if not (character and humanoid and humanoid.Health > 0 and head and head:IsA("BasePart")) then
		return false
	end

	-- Над головой: центр ноши чуть выше макушки
	local lift = head.Size.Y / 2 + loot.BaseSize * Config.OreStageOf(loot.Stage).Scale / 2 + 0.3
	local part = makeOrePart("CarriedOre", loot, head.CFrame * CFrame.new(0, lift, 0))
	part.Anchored = false
	part.Massless = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = head
	weld.Part1 = part
	weld.Parent = part
	part:SetAttribute("CarrierUserId", player.UserId)
	part.Parent = carriedFolder

	local c: Carry = {
		Loot = loot,
		Part = part,
		Humanoid = humanoid,
		BaseSpeed = humanoid.WalkSpeed,
		Conns = {},
	}
	carrying[player] = c
	humanoid.WalkSpeed = c.BaseSpeed * T.CarrySpeedMult
	character:SetAttribute("CarryingFrom", loot.OwnerUserId)

	table.insert(c.Conns, humanoid.Died:Connect(function()
		failCarry(player)
	end))
	-- В машину с рудой нельзя: села — руда падает на землю
	table.insert(c.Conns, humanoid.Seated:Connect(function(active: boolean)
		if active then
			dropCarry(player)
		end
	end))
	task.delay(T.CarryTimeout, function()
		if carrying[player] == c then
			failCarry(player)
		end
	end)
	return true
end

-- Можно ли игроку сейчас взять руду в руки
local function canTake(player: Player): boolean
	return carrying[player] == nil and (stunnedUntil[player] or 0) <= os.clock()
end

------------------------------------------------------------------------------------------
-- Выбитая пачка на земле

dropLoot = function(loot: Loot, pos: Vector3)
	local part = makeOrePart("DroppedOre", loot, CFrame.new(pos + Vector3.yAxis))
	part.Anchored = false
	part.CanCollide = true -- лежит на земле; с игроками не сталкивается (группа Ore)
	part.Parent = droppedFolder
	part:SetNetworkOwner(nil)

	local prompt = newPrompt(part, "PickUpPrompt", "Pick up", lootText(loot), T.StealHold, T.StealDistance)
	prompt.Triggered:Connect(function(player: Player)
		if part.Parent ~= droppedFolder or not canTake(player) then
			return
		end
		if not near(player, part.Position, T.StealDistance + 4) then
			return
		end
		part:Destroy() -- сначала убрать, чтобы второй игрок в тот же кадр не поднял её же
		if not startCarry(player, loot) then
			payOwner(loot)
		end
	end)

	task.delay(T.DropLifetime, function()
		if part.Parent == droppedFolder then
			part:Destroy()
			payOwner(loot)
		end
	end)
end

------------------------------------------------------------------------------------------
-- Кража с ленты

local STEAL_POINT_STEP = 8 -- studs между подсказками Steal вдоль ленты

local function onSteal(plot: Model, player: Player)
	local oreFolder = plot:FindFirstChild("Ore")
	if not oreFolder or not canTake(player) then
		return -- руки заняты или вор оглушён
	end
	local owner = PlotManager.GetOwner(plot)
	if not owner or owner == player then
		return -- свою пачку не крадут: она и так доедет до приёмника
	end
	local root = rootOf(player)
	if not root then
		return
	end
	-- Ближайшая к вору пачка на ленте (небольшой запас к дистанции подсказки: пачки едут)
	local pack: BasePart? = nil
	local best = T.StealDistance + 4
	for _, p in oreFolder:GetChildren() do
		if p.Name == "OrePack" and p:IsA("BasePart") then
			local d = (p.Position - root.Position).Magnitude
			if d <= best then
				best = d
				pack = p
			end
		end
	end
	if not pack then
		return
	end
	local loot = lootFromAttributes(pack, owner.UserId)
	if not loot then
		return
	end
	pack:Destroy()
	if not startCarry(player, loot) then
		payOwner(loot)
	end
end

-- Неподвижные точки кражи на верхней грани каждого сегмента ленты (длина сегмента — по Z)
local function makeStealPoints(plot: Model)
	local belt = plot:FindFirstChild("Belt")
	local segments = belt and belt:FindFirstChild("Segments")
	if not segments then
		return
	end
	for _, seg in segments:GetChildren() do
		if not seg:IsA("BasePart") then
			continue
		end
		local length = seg.Size.Z
		local count = math.max(1, math.floor(length / STEAL_POINT_STEP))
		local step = length / count
		for i = 1, count do
			local att = Instance.new("Attachment")
			att.Name = "StealPoint"
			att.Position = Vector3.new(0, seg.Size.Y / 2 + 0.5, -length / 2 + step * (i - 0.5))
			att.Parent = seg
			-- ObjectText (какая пачка) клиент TheftFx пишет сам по ближайшей пачке
			local prompt = newPrompt(att, "StealPrompt", "Steal", "Coal", T.StealHold, T.StealDistance)
			prompt.Triggered:Connect(function(player: Player)
				onSteal(plot, player)
			end)
		end
	end
end

------------------------------------------------------------------------------------------
-- Сдача в свой приёмник

local function onDeposit(plot: Model, collector: BasePart, player: Player)
	if PlotManager.GetPlot(player) ~= plot or not carrying[player] then
		return -- сдавать можно только в свой приёмник
	end
	if not near(player, collector.Position, T.DepositDistance + 4) then
		return
	end
	local loot = endCarry(player)
	if not loot then
		return
	end
	-- Своя руда (хозяин поднял выбитую пачку) — её цена; чужая — по формуле от базового дохода вора
	local paid = loot.Value
	if loot.OwnerUserId ~= player.UserId then
		paid = Config.StolenPackPayout(
			loot.Ore,
			loot.Stage,
			PlayerData.GetLevel(player, "belt"),
			PlayerData.GetLevel(player, "width"),
			PlayerData.GetRebirths(player)
		)
		TheftService.RecordTheft(player, loot.OwnerUserId, paid, loot.Value)
	end
	PlayerData.AddMoney(player, paid)
	player:SetAttribute("DepositValue", math.floor(paid))
	player:SetAttribute("DepositSeq", (player:GetAttribute("DepositSeq") or 0) + 1)
end

------------------------------------------------------------------------------------------
-- Метла

local function makeStubBroom(): Tool
	local tool = Instance.new("Tool")
	tool.Name = "Broom"

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.3, 0.3, 5) -- черенок вдоль Z, как у классических инструментов
	handle.Color = Color3.fromRGB(150, 110, 70)
	handle.Material = Enum.Material.Wood
	handle.CanCollide = false
	handle.Massless = true
	handle.Parent = tool

	local bristles = Instance.new("Part")
	bristles.Name = "Bristles"
	bristles.Size = Vector3.new(1.4, 0.4, 1.2)
	bristles.Color = Color3.fromRGB(200, 170, 90)
	bristles.Material = Enum.Material.Fabric
	bristles.CanCollide = false
	bristles.Massless = true
	bristles.CFrame = handle.CFrame * CFrame.new(0, 0, -3)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = handle
	weld.Part1 = bristles
	weld.Parent = bristles
	bristles.Parent = tool

	tool.GripPos = Vector3.new(0, 0, 1.5)
	return tool
end

local function makeBroom(): Tool
	local tools = ServerStorage:FindFirstChild("Tools")
	local template = tools and tools:FindFirstChild("Broom")
	local tool = if template and template:IsA("Tool") then template:Clone() else makeStubBroom()
	tool.Name = "Broom"
	tool.ToolTip = "Broom: knock stolen coal out of a thief's hands"
	tool.CanBeDropped = false
	return tool
end

local function onSwing(player: Player, tool: Tool)
	local now = os.clock()
	if now - (lastSwing[player] or -math.huge) < T.BroomCooldown then
		return
	end
	lastSwing[player] = now

	-- Взмах: стандартный Animate играет анимацию удара по toolanim = "Slash"
	local anim = Instance.new("StringValue")
	anim.Name = "toolanim"
	anim.Value = "Slash"
	anim.Parent = tool

	local root = rootOf(player)
	if not root then
		return
	end
	-- Ближайший, кто несёт руду с участка этого игрока
	local target: Player? = nil
	local best = T.BroomRange
	for thief, c in carrying do
		if thief ~= player and c.Loot.OwnerUserId == player.UserId then
			local thiefRoot = rootOf(thief)
			if thiefRoot then
				local d = (thiefRoot.Position - root.Position).Magnitude
				if d <= best then
					best = d
					target = thief
				end
			end
		end
	end
	if target then
		stunnedUntil[target] = now + T.StunAfterHit
		dropCarry(target)
		return
	end
	for _, fn in swingHandlers do
		if fn(player, root) then
			return
		end
	end
end

local function giveBroom(player: Player)
	local backpack = player:WaitForChild("Backpack", 10)
	if not backpack or backpack:FindFirstChild("Broom") then
		return
	end
	local tool = makeBroom()
	tool.Activated:Connect(function()
		onSwing(player, tool)
	end)
	tool.Parent = backpack
end

------------------------------------------------------------------------------------------

function TheftService.OnPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function()
		giveBroom(player)
	end)
	-- Персонаж ушёл без смерти (LoadCharacter и т. п.) — ноша не должна висеть в воздухе
	player.CharacterRemoving:Connect(function()
		failCarry(player)
	end)
	if player.Character then
		task.spawn(giveBroom, player)
	end
end

function TheftService.OnPlayerRemoving(player: Player)
	failCarry(player) -- вышел с чужой рудой — цена хозяину
	stunnedUntil[player] = nil
	lastSwing[player] = nil
	stolen[player] = nil
	lost[player] = nil
end

-- Несёт руду в руках (краденую или свою поднятую)
function TheftService.IsCarrying(player: Player): boolean
	return carrying[player] ~= nil
end

-- Оглушён метлой: не может брать руду и садиться в чужую машину
function TheftService.IsStunned(player: Player): boolean
	return (stunnedUntil[player] or 0) > os.clock()
end

function TheftService.Stun(player: Player)
	stunnedUntil[player] = os.clock() + T.StunAfterHit
end

-- Удар метлой мимо воров с пачками: fn(бьющий, его HumanoidRootPart) → true, если удар попал
function TheftService.OnSwing(fn: (player: Player, root: BasePart) -> boolean)
	table.insert(swingHandlers, fn)
end

-- Учесть кражу в логе темпа: вор получил gained $ (по своей экономике),
-- хозяин victimUserId потерял lostValue $ (по своей: цены у них разные из-за перерождений)
function TheftService.RecordTheft(thief: Player, victimUserId: number, gained: number, lostValue: number)
	stolen[thief] = (stolen[thief] or 0) + gained
	local victim = Players:GetPlayerByUserId(victimUserId)
	if victim then
		lost[victim] = (lost[victim] or 0) + lostValue
	end
end

-- Для лога темпа: украдено игроком и потеряно им из-за краж, $
function TheftService.GetStats(player: Player): (number, number)
	return stolen[player] or 0, lost[player] or 0
end

function TheftService.Init()
	carriedFolder = Instance.new("Folder")
	carriedFolder.Name = "CarriedOre"
	carriedFolder.Parent = workspace
	droppedFolder = Instance.new("Folder")
	droppedFolder.Name = "DroppedOre"
	droppedFolder.Parent = workspace

	for _, plot in PlotManager.GetPlots() do
		local oreFolder = plot:FindFirstChild("Ore")
		local collector = plot:FindFirstChild("Collector")
		if not (oreFolder and collector and collector:IsA("BasePart")) then
			warn("[TheftService] У участка " .. plot.Name .. " нет Ore / Collector")
			continue
		end
		makeStealPoints(plot)
		local prompt = newPrompt(collector, "DepositPrompt", "Deposit", "Collector", 0, T.DepositDistance)
		prompt.Triggered:Connect(function(player: Player)
			onDeposit(plot, collector, player)
		end)
	end
end

return TheftService
