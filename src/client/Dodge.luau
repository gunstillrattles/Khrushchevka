--!strict
-- Dodge: уклонение (Q, B на геймпаде, кнопка на экране). Рывок в сторону движения, а если стоишь — назад.
-- Рывок делает клиент: он считает физику своего персонажа, поэтому отклик мгновенный.
-- Неуязвимость на время рывка засчитывает сервер (CombatService), он же ведёт перезарядку (DodgeReadyAt).
--
-- Здесь же — подъём после биты. Сервер на время полёта включает PlatformStand; если просто выключить его, когда
-- персонаж лежит, Humanoid выстреливает его из земли вверх и тот падает ещё на 3 секунды.

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("EconomyConfig"))

local player = Players.LocalPlayer
local C = Config.Combat

local Dodge = {}

local readyAt = 0 -- время сервера; пока ответ не пришёл, считаем сами

local function secondsLeft(): number
	local fromServer = player:GetAttribute("DodgeReadyAt")
	local at = math.max(readyAt, if typeof(fromServer) == "number" then fromServer else 0)
	return math.max(0, at - workspace:GetServerTimeNow())
end

local function dash(root: BasePart, direction: Vector3)
	local att = Instance.new("Attachment")
	att.Parent = root
	local lv = Instance.new("LinearVelocity")
	lv.Attachment0 = att
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	-- Толкаем только по горизонтали: падать и стоять на земле персонаж продолжает сам
	lv.ForceLimitMode = Enum.ForceLimitMode.PerAxis
	lv.MaxAxesForce = Vector3.new(1e6, 0, 1e6)
	lv.VectorVelocity = direction * C.DodgeSpeed
	lv.Parent = root
	Debris:AddItem(lv, C.DodgeDash)
	Debris:AddItem(att, C.DodgeDash)
end

local function tryDodge(remote: RemoteEvent)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (character and humanoid and humanoid.Health > 0 and root and root:IsA("BasePart")) then
		return
	end
	local stunnedUntil = player:GetAttribute("StunnedUntil")
	if
		secondsLeft() > 0
		or humanoid.SeatPart
		or character:GetAttribute("AttackStart") ~= nil
		or (typeof(stunnedUntil) == "number" and stunnedUntil > workspace:GetServerTimeNow())
	then
		return
	end
	local carrying = character:GetAttribute("CarryingFrom") ~= nil
	readyAt = workspace:GetServerTimeNow() + (if carrying then C.DodgeCooldownCarry else C.DodgeCooldown)
	remote:FireServer()

	local direction = humanoid.MoveDirection * Vector3.new(1, 0, 1)
	if direction.Magnitude < 0.1 then
		direction = -root.CFrame.LookVector * Vector3.new(1, 0, 1)
	end
	dash(root, direction.Unit)
end

-- Поставить лежащего на ноги там, где он лежит
local function standUp(character: Model, humanoid: Humanoid, root: BasePart)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.RespectCanCollide = true
	local height = humanoid.HipHeight + root.Size.Y / 2
	local ground = workspace:Raycast(root.Position + Vector3.yAxis * 2, Vector3.yAxis * -(height + 3), params)
	local position = root.Position
	if ground then
		position = Vector3.new(position.X, ground.Position.Y + height, position.Z)
	end
	local look = root.CFrame.LookVector * Vector3.new(1, 0, 1)
	if look.Magnitude < 0.1 then
		look = root.CFrame.UpVector * Vector3.new(1, 0, 1) -- лежит на спине или на животе
	end
	root.CFrame = CFrame.lookAlong(position, if look.Magnitude > 0.1 then look.Unit else -Vector3.zAxis)
	root.AssemblyAngularVelocity = Vector3.zero
	if ground then
		root.AssemblyLinearVelocity = Vector3.zero
	end
	humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
end

local function watchCharacter(character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if not (humanoid and humanoid:IsA("Humanoid") and root and root:IsA("BasePart")) then
		return
	end
	-- Падаем только от биты: сам Humanoid после удара о землю валялся бы ещё 3 секунды
	humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
	humanoid:GetPropertyChangedSignal("PlatformStand"):Connect(function()
		if not humanoid.PlatformStand and humanoid.Health > 0 then
			standUp(character, humanoid, root)
		end
	end)
end

function Dodge.Start()
	player.CharacterAdded:Connect(watchCharacter)
	if player.Character then
		task.spawn(watchCharacter, player.Character)
	end
	local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Dodge") :: RemoteEvent

	local gui = Instance.new("ScreenGui")
	gui.Name = "DodgeGui"
	gui.ResetOnSpawn = false -- иначе пропадёт после респавна
	local button = Instance.new("TextButton")
	button.Name = "Dodge"
	button.AnchorPoint = Vector2.new(1, 1)
	button.BackgroundColor3 = Color3.fromRGB(24, 24, 30)
	button.BackgroundTransparency = 0.3
	button.Font = Enum.Font.GothamBold
	button.TextColor3 = Color3.fromRGB(255, 255, 255)
	button.TextSize = 16
	button.Parent = gui
	local corner = Instance.new("UICorner")
	corner.Parent = button
	gui.Parent = player:WaitForChild("PlayerGui")

	local function layout()
		if UserInputService.PreferredInput == Enum.PreferredInput.Touch then
			-- Слева от кнопки прыжка; у неё два размера, для телефона и планшета
			local small = math.min(gui.AbsoluteSize.X, gui.AbsoluteSize.Y) <= 500
			button.Size = UDim2.fromOffset(70, 70)
			button.Position = if small then UDim2.new(1, -105, 1, -20) else UDim2.new(1, -185, 1, -90)
			corner.CornerRadius = UDim.new(1, 0)
		else
			button.Size = UDim2.fromOffset(110, 36)
			button.Position = UDim2.new(1, -12, 1, -12)
			corner.CornerRadius = UDim.new(0, 8)
		end
	end
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(layout)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	layout()

	-- Управление: одно действие, по привязке на каждое устройство
	local context = Instance.new("InputContext")
	context.Name = "CombatContext"
	local action = Instance.new("InputAction")
	action.Name = "Dodge"
	action.Type = Enum.InputActionType.Bool
	action.Parent = context
	local keyboard = Instance.new("InputBinding")
	keyboard.Name = "KeyboardBinding"
	keyboard.KeyCode = Enum.KeyCode.Q
	keyboard.Parent = action
	local gamepad = Instance.new("InputBinding")
	gamepad.Name = "GamepadBinding"
	gamepad.KeyCode = Enum.KeyCode.ButtonB
	gamepad.Parent = action
	local touch = Instance.new("InputBinding")
	touch.Name = "TouchBinding"
	touch.UIButton = button
	touch.Parent = action
	context.Parent = ReplicatedStorage
	action.Pressed:Connect(function()
		tryDodge(remote)
	end)

	task.spawn(function()
		while true do
			local left = secondsLeft()
			if left > 0 then
				button.Text = string.format("%.1f", left)
			elseif UserInputService.PreferredInput == Enum.PreferredInput.Touch then
				button.Text = "Dodge"
			else
				local key = if UserInputService.PreferredInput == Enum.PreferredInput.Gamepad then Enum.KeyCode.ButtonB else Enum.KeyCode.Q
				button.Text = "Dodge [" .. UserInputService:GetStringForKeyCode(key) .. "]"
			end
			button.TextTransparency = if left > 0 then 0.5 else 0
			task.wait(0.1)
		end
	end)
end

return Dodge
