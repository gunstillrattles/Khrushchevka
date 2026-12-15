--!strict
-- CombatService: оружие, удары, оглушение и уклонение (план 3B, блок D). Все числа — Config.Weapons и Config.Combat.
--
--  * Метла (у всех) — немного урона и оглушение на месте.
--  * Бита (апгрейд weapon, ур. 1) — чем дольше держишь клик, тем сильнее удар: 25–50 hp и далёкий отброс.
--  * Качерга (ур. 2) — убивает одним ударом, но замах долгий и виден всем: она раскаляется.
--
-- Удар считается не в момент клика, а в конце замаха: кто успел выйти из зоны перед бьющим, уйти за стену
-- или уклониться (Remotes.Dodge), урона не получает. Бить можно всех и везде, кроме защиты после появления.
-- Любой удар выбивает руду из рук; оглушённый пару секунд не может поднять её снова (TheftService.Stun).
--
-- Клиенту (CombatFx) — атрибуты персонажа: AttackWeapon, AttackStart, AttackHitAt (время сервера, нет — удар
-- ещё копится), DodgeSeq; CombatText, CombatKind, CombatSeq — что всплывает над головой. Игроку — StunnedUntil, DodgeReadyAt.

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local PlayerData = require(script.Parent.PlayerData)
local SpeedService = require(script.Parent.SpeedService)
local TheftService = require(script.Parent.TheftService)

type Weapon = Config.Weapon
type Attack = {
	Tool: Tool,
	Weapon: Weapon,
	Humanoid: Humanoid,
	Character: Model,
	StartedAt: number, -- os.clock()
	Charge: number, -- 0..1, насколько накопили удар
	Released: boolean, -- удар уже пошёл, остановить его может только оглушение
}

local C = Config.Combat

local CombatService = {}

local attacks: { [Player]: Attack } = {}
local nextAttackAt: { [Player]: number } = {}
local dodgeUntil: { [Player]: number } = {}
local dodgeReadyAt: { [Player]: number } = {}
local stunImmuneUntil: { [Player]: number } = {}

-- Удар, который не нашёл пешей цели: CarTheftService проверяет угонщика за рулём
local missHandlers: { (attacker: Player, root: BasePart, range: number) -> boolean } = {}

------------------------------------------------------------------------------------------
-- Мелочи

local function bodyOf(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if character and humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return character, humanoid, root
	end
	return nil, nil, nil
end

-- Всплывающая надпись над персонажем и звук (рисует CombatFx). kind: "hit" | "dodge" | "block"
local function popText(character: Model, kind: string, text: string)
	character:SetAttribute("CombatKind", kind)
	character:SetAttribute("CombatText", text)
	local seq = character:GetAttribute("CombatSeq")
	character:SetAttribute("CombatSeq", (if typeof(seq) == "number" then seq else 0) + 1)
end

------------------------------------------------------------------------------------------
-- Замах

local function finishAttack(player: Player, cooldown: number)
	local a = attacks[player]
	if not a then
		return
	end
	attacks[player] = nil
	nextAttackAt[player] = os.clock() + cooldown
	if a.Humanoid.Parent then
		SpeedService.Set(a.Humanoid, "Attack", nil)
	end
	a.Character:SetAttribute("AttackWeapon", nil)
	a.Character:SetAttribute("AttackStart", nil)
	a.Character:SetAttribute("AttackHitAt", nil)
end

------------------------------------------------------------------------------------------
-- Последствия удара

-- Оглушить: стоит на месте, инструменты убраны, руду взять не может. lying — ещё и лежит (после биты).
local function stun(player: Player, seconds: number, lying: boolean)
	local _, humanoid = bodyOf(player)
	if not humanoid then
		return
	end
	TheftService.Stun(player)
	finishAttack(player, 0.3)
	humanoid:UnequipTools() -- заодно срывает резку забора ножницами
	local now = os.clock()
	if (stunImmuneUntil[player] or 0) > now then
		return -- недавно уже был оглушён: урон проходит, но держать в оглушении бесконечно нельзя
	end
	stunImmuneUntil[player] = now + seconds + C.StunImmunity
	player:SetAttribute("StunnedUntil", workspace:GetServerTimeNow() + seconds)
	SpeedService.Set(humanoid, "Stun", 0)
	if lying then
		humanoid.PlatformStand = true
	end
	task.delay(seconds, function()
		if humanoid.Parent then
			SpeedService.Set(humanoid, "Stun", nil)
			humanoid.PlatformStand = false
		end
	end)
end

-- Отбросить: скорость задаёт LinearVelocity, её исполняет клиент цели (он считает физику своего персонажа)
local function knock(root: BasePart, direction: Vector3, speed: number)
	local att = Instance.new("Attachment")
	att.Name = "KnockAtt"
	att.Parent = root
	local lv = Instance.new("LinearVelocity")
	lv.Name = "Knock"
	lv.Attachment0 = att
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	lv.MaxForce = math.huge
	lv.VectorVelocity = direction * speed + Vector3.yAxis * C.KnockUp
	lv.Parent = root
	Debris:AddItem(lv, C.KnockTime)
	Debris:AddItem(att, C.KnockTime)
end

local function applyHit(target: Player, w: Weapon, charge: number, direction: Vector3)
	local character, humanoid, root = bodyOf(target)
	if not (character and humanoid and root) then
		return
	end
	if character:FindFirstChildOfClass("ForceField") then
		popText(character, "block", "PROTECTED")
		return
	end
	if (dodgeUntil[target] or 0) > os.clock() then
		popText(character, "dodge", "DODGED!")
		return
	end

	local damage = w.Damage + ((w.DamageFull or w.Damage) - w.Damage) * charge
	if w.Lethal then
		damage = humanoid.MaxHealth
	end
	damage = math.round(damage)
	popText(character, "hit", if w.Lethal then "KO!" else "-" .. damage)
	humanoid:TakeDamage(damage)
	if humanoid.Health <= 0 then
		return -- руда из рук погибшего — деньгами хозяину (TheftService)
	end
	TheftService.Drop(target)
	if w.Stun then
		stun(target, w.Stun, w.Knock ~= nil)
	end
	if w.Knock then
		knock(root, direction, w.Knock + ((w.KnockFull or w.Knock) - w.Knock) * charge)
	end
end

------------------------------------------------------------------------------------------
-- Удар

local wallParams = RaycastParams.new()
wallParams.FilterType = Enum.RaycastFilterType.Exclude
wallParams.RespectCanCollide = true

-- Между бьющим и целью стена, забор или станция
local function wallBetween(from: BasePart, to: BasePart): boolean
	local ignore: { Instance } = {}
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	wallParams.FilterDescendantsInstances = ignore
	return workspace:Raycast(from.Position, to.Position - from.Position, wallParams) ~= nil
end

-- Ближайший пеший игрок в секторе перед бьющим
local function findTarget(attacker: Player, root: BasePart, w: Weapon): (Player?, Vector3)
	local look = (root.CFrame.LookVector * Vector3.new(1, 0, 1)).Unit
	local minDot = math.cos(math.rad(w.Angle / 2))
	local best = w.Range
	local target: Player? = nil
	local direction = look
	for _, other in Players:GetPlayers() do
		if other == attacker then
			continue
		end
		local _, humanoid, otherRoot = bodyOf(other)
		if not (humanoid and otherRoot) or humanoid.SeatPart then
			continue
		end
		local offset = otherRoot.Position - root.Position
		local flat = offset * Vector3.new(1, 0, 1)
		if offset.Magnitude > best or math.abs(offset.Y) > C.MaxHeight then
			continue
		end
		local dir = if flat.Magnitude > 0.1 then flat.Unit else look
		-- вплотную угол не важен: персонажи стоят друг в друге
		if flat.Magnitude > 2 and dir:Dot(look) < minDot then
			continue
		end
		if wallBetween(root, otherRoot) then
			continue
		end
		best = offset.Magnitude
		target = other
		direction = dir
	end
	return target, direction
end

local function resolve(player: Player, a: Attack)
	if attacks[player] ~= a then
		return -- замах сорвали
	end
	local w = a.Weapon
	finishAttack(player, w.Cooldown)
	local _, humanoid, root = bodyOf(player)
	if not (humanoid and root) then
		return
	end
	local target, direction = findTarget(player, root, w)
	if target then
		applyHit(target, w, a.Charge, direction)
		return
	end
	for _, fn in missHandlers do
		if fn(player, root, w.Range) then
			return
		end
	end
end

-- Назначить момент удара: он наступит через delaySeconds
local function commit(player: Player, a: Attack, delaySeconds: number)
	a.Released = true
	a.Character:SetAttribute("AttackHitAt", workspace:GetServerTimeNow() + delaySeconds)
	task.delay(delaySeconds, resolve, player, a)
end

-- Клик отпустили (или накопили до конца): копящийся удар пошёл
local function release(player: Player, a: Attack)
	if attacks[player] ~= a or a.Released then
		return
	end
	local w = a.Weapon
	local full = w.WindupFull or w.Windup
	local held = os.clock() - a.StartedAt
	a.Charge = if full > w.Windup then math.clamp((held - w.Windup) / (full - w.Windup), 0, 1) else 0
	commit(player, a, math.max(w.Windup - held, 0) + C.SwingTime)
end

local function beginAttack(player: Player, tool: Tool, w: Weapon)
	local character, humanoid = bodyOf(player)
	if not (character and humanoid) or tool.Parent ~= character or humanoid.SeatPart then
		return
	end
	if attacks[player] or (nextAttackAt[player] or 0) > os.clock() then
		return
	end
	if TheftService.IsStunned(player) or TheftService.IsCarrying(player) then
		return -- с рудой в руках не подерёшься
	end
	for _, child in character:GetChildren() do
		if child:IsA("ForceField") then
			child:Destroy() -- напал — защита после появления кончилась
		end
	end

	local a: Attack = {
		Tool = tool,
		Weapon = w,
		Humanoid = humanoid,
		Character = character,
		StartedAt = os.clock(),
		Charge = 0,
		Released = false,
	}
	attacks[player] = a
	if w.Slow then
		SpeedService.Set(humanoid, "Attack", w.Slow)
	end
	character:SetAttribute("AttackHitAt", nil)
	character:SetAttribute("AttackWeapon", tool.Name)
	character:SetAttribute("AttackStart", workspace:GetServerTimeNow())
	if w.WindupFull then
		task.delay(w.WindupFull + C.MaxChargeHold, release, player, a)
	else
		commit(player, a, w.Windup)
	end
end

------------------------------------------------------------------------------------------
-- Уклонение. Рывок делает клиент сам (он считает физику своего персонажа), сервер решает,
-- засчитать ли неуязвимость.

local function onDodge(player: Player)
	local character, humanoid = bodyOf(player)
	local now = os.clock()
	if not (character and humanoid) or humanoid.SeatPart or (dodgeReadyAt[player] or 0) > now then
		return
	end
	if attacks[player] or TheftService.IsStunned(player) then
		return
	end
	local cooldown = if TheftService.IsCarrying(player) then C.DodgeCooldownCarry else C.DodgeCooldown
	dodgeUntil[player] = now + C.DodgeTime
	dodgeReadyAt[player] = now + cooldown
	player:SetAttribute("DodgeReadyAt", workspace:GetServerTimeNow() + cooldown)
	local seq = character:GetAttribute("DodgeSeq")
	character:SetAttribute("DodgeSeq", (if typeof(seq) == "number" then seq else 0) + 1)
end

------------------------------------------------------------------------------------------
-- Выдача оружия

-- Заглушка, пока нет модели: палка вдоль −Z
local function makeStub(name: string): Tool
	local tool = Instance.new("Tool")
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.4, 0.4, 4)
	handle.Color = if name == "Poker" then Color3.fromRGB(60, 60, 60) else Color3.fromRGB(150, 110, 70)
	handle.CanCollide = false
	handle.Massless = true
	handle.Parent = tool
	tool.GripPos = Vector3.new(0, 0, 1.5)
	return tool
end

local function makeTool(name: string, w: Weapon): Tool
	local tools = ServerStorage:FindFirstChild("Tools")
	local template = tools and tools:FindFirstChild(name)
	local tool = if template and template:IsA("Tool") then template:Clone() else makeStub(name)
	tool.Name = name
	tool.ToolTip = w.ToolTip
	tool.CanBeDropped = false
	return tool
end

-- Выдать всё купленное оружие, которого ещё нет (при появлении и сразу после покупки)
function CombatService.GiveWeapons(player: Player)
	local backpack = player:WaitForChild("Backpack", 10)
	if not backpack then
		return
	end
	local level = PlayerData.GetLevel(player, "weapon")
	for _, name in Config.WeaponOrder do
		local w = Config.Weapons[name]
		local character = player.Character
		if w.Level > level or backpack:FindFirstChild(name) or (character and character:FindFirstChild(name)) then
			continue
		end
		local tool = makeTool(name, w)
		tool.Activated:Connect(function()
			beginAttack(player, tool, w)
		end)
		tool.Deactivated:Connect(function()
			local a = attacks[player]
			if a and a.Tool == tool then
				release(player, a)
			end
		end)
		tool.Unequipped:Connect(function()
			local a = attacks[player]
			if a and a.Tool == tool then
				finishAttack(player, 0.5) -- убрал оружие в замахе — удара нет
			end
		end)
		tool.Parent = backpack
	end
end

------------------------------------------------------------------------------------------

-- Оглушить без урона (метла или бита по водителю угнанной машины)
function CombatService.Stun(player: Player, seconds: number)
	stun(player, seconds, false)
end

-- Удар мимо пеших: fn(бьющий, его HumanoidRootPart, дальность оружия) → true, если удар попал
function CombatService.OnMiss(fn: (attacker: Player, root: BasePart, range: number) -> boolean)
	table.insert(missHandlers, fn)
end

local function onCharacter(player: Player, character: Model)
	attacks[player] = nil
	stunImmuneUntil[player] = nil
	dodgeUntil[player] = nil
	player:SetAttribute("StunnedUntil", nil)
	local shield = Instance.new("ForceField")
	shield.Parent = character
	Debris:AddItem(shield, C.SpawnProtection)
	CombatService.GiveWeapons(player)
end

function CombatService.OnPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function(character)
		onCharacter(player, character)
	end)
	if player.Character then
		task.spawn(onCharacter, player, player.Character)
	end
end

function CombatService.OnPlayerRemoving(player: Player)
	attacks[player] = nil
	nextAttackAt[player] = nil
	dodgeUntil[player] = nil
	dodgeReadyAt[player] = nil
	stunImmuneUntil[player] = nil
end

function CombatService.Init()
	-- Папку Remotes создаёт HudService (запускается раньше)
	local remote = Instance.new("RemoteEvent")
	remote.Name = "Dodge"
	remote.Parent = ReplicatedStorage:WaitForChild("Remotes")
	remote.OnServerEvent:Connect(onDodge)
end

return CombatService
