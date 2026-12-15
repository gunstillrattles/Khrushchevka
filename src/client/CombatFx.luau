--!strict
-- CombatFx: визуал боя для всех персонажей (только клиент; удары считает CombatService).
--  * Замах: рука поднимается, пока идёт замах, и резко падает в момент удара. По атрибутам персонажа
--    AttackWeapon, AttackStart, AttackHitAt — все игроки видят замах одинаково и успевают уклониться.
--  * Качерга на замахе раскаляется (детали инструмента с атрибутом Heat).
--  * Уклонение (DodgeSeq) — кувырок.
--  * CombatText / CombatKind / CombatSeq — надпись над головой и звук удара.
-- Позу пишем в Transform сустава в PreSimulation, после стандартной анимации. Сустав ищем по имени:
-- у новых аватаров это AnimationConstraint, у старых Motor6D, Transform есть у обоих.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("EconomyConfig"))
local Settings = require(script.Parent.Settings)

local C = Config.Combat
local S = Config.CombatSound

local REST = math.rad(90) -- рука с инструментом вытянута вперёд
local RAISED = math.rad(205) -- занесена за голову
local DOWN = math.rad(35) -- после удара
local RECOVER = 0.25 -- секунд держим позу после удара
local ROLL_TIME = 0.35
local HEAT_COLOR = Color3.fromRGB(255, 110, 20)

local TEXT_COLORS = {
	hit = Color3.fromRGB(255, 70, 60),
	dodge = Color3.fromRGB(120, 220, 255),
	block = Color3.fromRGB(230, 230, 230),
}

type Heated = { Part: BasePart, Color: Color3, Material: Enum.Material }
type Swing = { Start: number, HitAt: number?, Weapon: string, Whoosh: boolean, Heated: { Heated } }
type Rig = { Character: Model, Swing: Swing?, RollAt: number }

local rigs: { [Model]: Rig } = {}

local CombatFx = {}

local function joint(character: Model, name: string): any
	local j = character:FindFirstChild(name, true)
	return if j and (j:IsA("AnimationConstraint") or j:IsA("Motor6D")) then j else nil
end

-- Звук у персонажа (3D): плеер → излучатель на HumanoidRootPart. Слушает камера: в плейсе стоит
-- SoundService.DefaultListenerLocation = Camera (из скрипта это свойство не прочитать).
local function playAt(character: Model, asset: string, speed: number)
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root or Settings.Volume <= 0 then
		return
	end
	local emitter = Instance.new("AudioEmitter")
	emitter.Name = "CombatEmitter"
	local audio = Instance.new("AudioPlayer")
	audio.Asset = asset
	audio.Volume = S.Volume * Settings.Volume
	audio.PlaybackSpeed = speed
	local wire = Instance.new("Wire")
	wire.SourceInstance = audio
	wire.TargetInstance = emitter
	wire.Parent = audio
	audio.Parent = emitter
	emitter.Parent = root
	audio:Play()
	task.delay(3, function()
		emitter:Destroy()
	end)
end

local function popText(character: Model, text: string, color: Color3)
	local head = character:FindFirstChild("Head")
	if not (head and head:IsA("BasePart")) then
		return
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "CombatPop"
	gui.Size = UDim2.fromScale(6, 1.6)
	gui.StudsOffset = Vector3.new(0, 2.5, 0)
	gui.LightInfluence = 0
	gui.MaxDistance = 120
	gui.Adornee = head
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.Text = text
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.2
	label.Parent = gui
	gui.Parent = head
	local info = TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	TweenService:Create(gui, info, { StudsOffset = Vector3.new(0, 5, 0) }):Play()
	TweenService:Create(label, info, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	task.delay(1, function()
		gui:Destroy()
	end)
end

------------------------------------------------------------------------------------------
-- Замах

local function cool(swing: Swing)
	for _, h in swing.Heated do
		h.Part.Color = h.Color
		h.Part.Material = h.Material
	end
end

local function onAttackChanged(rig: Rig)
	local character = rig.Character
	local start, hitAt, weapon =
		character:GetAttribute("AttackStart"), character:GetAttribute("AttackHitAt"), character:GetAttribute("AttackWeapon")
	if typeof(start) == "number" and typeof(weapon) == "string" then
		local swing = rig.Swing
		if not swing or swing.Start ~= start then
			if swing then
				cool(swing)
			end
			local heated: { Heated } = {}
			local tool = character:FindFirstChild(weapon)
			for _, d in if tool then tool:GetDescendants() else {} do
				if d:IsA("BasePart") and d:GetAttribute("Heat") then
					table.insert(heated, { Part = d, Color = d.Color, Material = d.Material })
				end
			end
			swing = { Start = start, HitAt = nil, Weapon = weapon, Whoosh = false, Heated = heated }
			rig.Swing = swing
		end
		if swing and typeof(hitAt) == "number" then
			swing.HitAt = hitAt
		end
	elseif rig.Swing and (rig.Swing.HitAt or 0) > workspace:GetServerTimeNow() + 0.15 or (rig.Swing and not rig.Swing.HitAt) then
		-- Атрибуты убрали раньше удара: замах сорван. Если удар состоялся, позу доигрывает animate.
		cool(rig.Swing :: Swing)
		rig.Swing = nil
	end
end

local function animate(rig: Rig, now: number)
	local swing = rig.Swing
	if swing then
		local w = Config.Weapons[swing.Weapon]
		local hitAt = swing.HitAt
		local swingStart = if hitAt then hitAt - C.SwingTime else math.huge
		local angle: number
		if hitAt and now > hitAt + RECOVER then
			cool(swing)
			rig.Swing = nil
			return
		elseif now >= swingStart then
			if not swing.Whoosh then
				swing.Whoosh = true
				playAt(rig.Character, S.Swing, if w.Lethal then 0.8 else 1)
			end
			local t = math.clamp((now - swingStart) / C.SwingTime, 0, 1)
			angle = RAISED + (DOWN - RAISED) * t
		else
			local full = w.WindupFull or (w.Windup - C.SwingTime)
			local t = math.clamp((now - swing.Start) / math.max(full, 0.05), 0, 1)
			angle = REST + (RAISED - REST) * (1 - (1 - t) ^ 2)
			for _, h in swing.Heated do
				h.Part.Color = h.Color:Lerp(HEAT_COLOR, t)
				if t > 0.5 then
					h.Part.Material = Enum.Material.Neon
				end
			end
		end
		local shoulder = joint(rig.Character, "RightShoulder")
		if shoulder then
			shoulder.Transform = CFrame.Angles(angle, 0, 0)
		end
	end

	local rolled = now - rig.RollAt
	if rolled >= 0 and rolled < ROLL_TIME then
		local hips = joint(rig.Character, "Root")
		if hips then
			hips.Transform = CFrame.new(0, -1, 0) * CFrame.Angles(-2 * math.pi * rolled / ROLL_TIME, 0, 0)
		end
	end
end

------------------------------------------------------------------------------------------

local function watchCharacter(character: Model)
	local rig: Rig = { Character = character, Swing = nil, RollAt = -math.huge }
	rigs[character] = rig
	character.Destroying:Once(function()
		rigs[character] = nil
	end)
	for _, name in { "AttackStart", "AttackHitAt" } do
		character:GetAttributeChangedSignal(name):Connect(function()
			onAttackChanged(rig)
		end)
	end
	character:GetAttributeChangedSignal("DodgeSeq"):Connect(function()
		rig.RollAt = workspace:GetServerTimeNow()
		playAt(character, S.Swing, 1.4)
	end)
	character:GetAttributeChangedSignal("CombatSeq"):Connect(function()
		local kind, text = character:GetAttribute("CombatKind"), character:GetAttribute("CombatText")
		if typeof(kind) ~= "string" or typeof(text) ~= "string" then
			return
		end
		popText(character, text, TEXT_COLORS[kind] or TEXT_COLORS.block)
		if kind == "hit" then
			playAt(character, if text == "KO!" then S.PokerHit else S.Hit, 1)
		end
	end)
end

local function watchPlayer(player: Player)
	player.CharacterAdded:Connect(watchCharacter)
	if player.Character then
		watchCharacter(player.Character)
	end
end

function CombatFx.Start()
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	Players.PlayerAdded:Connect(watchPlayer)

	RunService.PreSimulation:Connect(function()
		local now = workspace:GetServerTimeNow()
		for _, rig in rigs do
			animate(rig, now)
		end
	end)
end

return CombatFx
