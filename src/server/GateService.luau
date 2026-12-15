--!strict
-- GateService: калитки, которые открываются по подсказке E.
-- Калитка — Model с тегом «Gate»:
--   Hinge  Part (заякорен, невидим) — ось петель, PrimaryPart; поворачивается вокруг своей оси Y
--   Door   створка, приварена WeldConstraint к Hinge
--   (остальные детали, например петли Hinges, тоже приварены к Hinge)
-- Подсказка висит у свободного края створки. Сервер крутит Hinge твином, створка едет за ним.
-- Открывается от игрока (как толкнуть дверь).
-- Атрибут модели Open = true/false.
-- Кто может открыть, решает правило SetAccessCheck (по умолчанию все; FenceService пускает к калитке
-- участка только хозяина, тех, кто во дворе, и взломавшего). Open / Close — открыть и закрыть из кода.

local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")

local GateService = {}

local OPEN_ANGLE = math.rad(95)
local SWING_TIME = 0.45
local COOLDOWN = 0.3

type GateState = {
	Hinge: BasePart,
	Closed: CFrame,
	EdgeLocal: Vector3, -- свободный край створки в закрытом состоянии, в системе оси
	Prompt: ProximityPrompt,
	Tween: Tween?,
	LastAt: number,
}

local gates: { [Model]: GateState } = {}
local canUse: (gate: Model, player: Player) -> boolean = function()
	return true
end

-- В какую сторону открыть: свободный край должен уйти от игрока
local function swingSign(state: GateState, playerPos: Vector3): number
	local l = state.EdgeLocal
	local p = state.Closed:PointToObjectSpace(playerPos)
	-- куда сдвигается край при малом повороте на +угол вокруг Y
	local dx, dz = l.Z, -l.X
	return if dx * p.X + dz * p.Z > 0 then -1 else 1
end

local function setOpen(gate: Model, state: GateState, open: boolean, sign: number)
	if state.Tween then
		state.Tween:Cancel()
	end
	local target = if open then state.Closed * CFrame.Angles(0, sign * OPEN_ANGLE, 0) else state.Closed
	local tween = TweenService:Create(
		state.Hinge,
		TweenInfo.new(SWING_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ CFrame = target }
	)
	state.Tween = tween
	tween:Play()
	gate:SetAttribute("Open", open)
	state.Prompt.ActionText = if open then "Close" else "Open"
end

local function setupGate(gate: Instance)
	if not gate:IsA("Model") or gates[gate] then
		return
	end
	local hinge = gate:FindFirstChild("Hinge")
	if not (hinge and hinge:IsA("BasePart")) then
		warn("[Gate] нет детали Hinge:", gate:GetFullName())
		return
	end
	local door = gate:FindFirstChild("Door")
	if not (door and door:IsA("BasePart")) then
		warn("[Gate] нет детали Door:", gate:GetFullName())
		return
	end

	-- свободный край: от оси через центр створки, почти до её конца (центр — половина ширины)
	local toCenter = hinge.CFrame:PointToObjectSpace(door.Position)
	local edgeLocal = Vector3.new(toCenter.X * 1.8, toCenter.Y, toCenter.Z * 1.8)
	local att = Instance.new("Attachment")
	att.Name = "GatePromptAtt"
	att.Parent = door
	att.WorldPosition = hinge.CFrame:PointToWorldSpace(edgeLocal)

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "GatePrompt"
	prompt.ObjectText = "Gate"
	prompt.ActionText = "Open"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 8
	prompt.RequiresLineOfSight = false
	prompt:SetAttribute("ShowDistance", prompt.MaxActivationDistance) -- клиент прячет подсказку дистанцией 0
	prompt.Parent = att

	local state: GateState = {
		Hinge = hinge,
		Closed = hinge.CFrame,
		EdgeLocal = edgeLocal,
		Prompt = prompt,
		Tween = nil,
		LastAt = 0,
	}
	gates[gate] = state
	gate:SetAttribute("Open", false)

	prompt.Triggered:Connect(function(player: Player)
		local now = os.clock()
		if now - state.LastAt < COOLDOWN then
			return
		end
		state.LastAt = now
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		if not (root and root:IsA("BasePart")) or not canUse(gate, player) then
			return
		end
		local open = not gate:GetAttribute("Open")
		setOpen(gate, state, open, swingSign(state, root.Position))
	end)

	gate.Destroying:Connect(function()
		gates[gate] = nil
	end)
end

-- Правило доступа: fn(калитка, игрок) → можно ли открыть / закрыть
function GateService.SetAccessCheck(fn: (gate: Model, player: Player) -> boolean)
	canUse = fn
end

-- Открыть калитку от точки fromPos (створка уходит от неё)
function GateService.Open(gate: Model, fromPos: Vector3)
	local state = gates[gate]
	if state and not gate:GetAttribute("Open") then
		setOpen(gate, state, true, swingSign(state, fromPos))
	end
end

function GateService.Close(gate: Model)
	local state = gates[gate]
	if state and gate:GetAttribute("Open") then
		setOpen(gate, state, false, 1)
	end
end

function GateService.Init()
	for _, gate in CollectionService:GetTagged("Gate") do
		setupGate(gate)
	end
	-- калитки, которые появятся позже (клоны участков)
	CollectionService:GetInstanceAddedSignal("Gate"):Connect(setupGate)
end

return GateService
