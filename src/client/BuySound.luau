--!strict
-- BuySound: звук покупки апгрейда (только звук, покупку и серию считает сервер).
-- Сервер пишет игроку BuyStreak (номер покупки в серии) и увеличивает BuySeq.
-- Покупка в пределах BuySound.StreakWindow секунд после прошлой продолжает серию:
-- каждый следующий звук громче и выше, после паузы серия начинается заново.
-- Со второй покупки серии над нажатой кнопкой всплывает номер серии «×N».

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("EconomyConfig"))
local Settings = require(script.Parent.Settings)

local player = Players.LocalPlayer
local S = Config.BuySound

local BuySound = {}

local output: AudioDeviceOutput? = nil
local current: AudioPlayer? = nil
local lastButton: BasePart? = nil -- кнопка, у которой игрок последним нажал подсказку

-- Всплывающий номер серии над кнопкой: подпрыгивает, уходит вверх и гаснет
local function popStreak(button: BasePart, streak: number)
	local gui = Instance.new("BillboardGui")
	gui.Name = "BuyStreakPop"
	gui.Size = UDim2.fromScale(4, 2) -- в studs
	gui.StudsOffset = Vector3.new(0, 8, 0) -- над табличкой с ценой
	gui.LightInfluence = 0 -- как табличка с ценой: без AlwaysOnTop
	gui.MaxDistance = 80
	gui.Adornee = button

	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.Size = UDim2.fromScale(0.6, 0.6)
	label.BackgroundTransparency = 1
	label.TextScaled = true
	label.Font = Enum.Font.GothamBlack
	label.Text = "×" .. streak
	label.TextColor3 = Color3.fromRGB(255, 210, 80)
	label.TextStrokeTransparency = 0.2
	label.Parent = gui
	gui.Parent = button -- локальный объект клиента, сервер его не видит

	TweenService:Create(label, TweenInfo.new(0.15, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Size = UDim2.fromScale(1, 1),
	}):Play()
	local rise = TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 0.25)
	TweenService:Create(gui, rise, { StudsOffset = Vector3.new(0, 10, 0) }):Play()
	TweenService:Create(label, rise, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	task.delay(1.3, function()
		gui:Destroy()
	end)
end

local function play()
	local streak = player:GetAttribute("BuyStreak")
	local step = if typeof(streak) == "number" then math.max(streak - 1, 0) else 0

	local button = lastButton
	if typeof(streak) == "number" and streak >= 2 and button and button.Parent then
		popStreak(button, streak)
	end

	-- Новый звук обрывает прошлый: так слышно, что каждый следующий громче
	if current then
		current:Destroy()
	end

	local audio = Instance.new("AudioPlayer")
	audio.Name = "BuySound"
	audio.Asset = S.Asset
	audio.Volume = math.min(S.BaseVolume + S.VolumeStep * step, S.MaxVolume) * Settings.Volume
	audio.PlaybackSpeed = math.min(1 + S.SpeedStep * step, S.MaxSpeed)

	local wire = Instance.new("Wire")
	wire.SourceInstance = audio
	wire.TargetInstance = output :: AudioDeviceOutput -- создан в Start до подписки
	wire.Parent = audio

	audio.Parent = SoundService
	current = audio
	audio.Ended:Once(function()
		if current == audio then
			current = nil
		end
		audio:Destroy()
	end)
	audio:Play()
end

function BuySound.Start()
	-- Звук без позиции в мире: прямо в устройство вывода этого клиента
	local out = Instance.new("AudioDeviceOutput")
	out.Name = "BuySoundOutput"
	out.Parent = SoundService
	output = out

	-- Заранее загрузить звук, чтобы первая покупка не ждала загрузки
	local preload = Instance.new("AudioPlayer")
	preload.Name = "BuySoundPreload"
	preload.Asset = S.Asset
	preload.Parent = SoundService

	-- Покупку подтверждает сервер (BuySeq); здесь только запоминаем, у какой кнопки нажали
	ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt)
		local part = prompt.Parent
		if part and part:IsA("BasePart") and part:GetAttribute("UpgradeId") ~= nil then
			lastButton = part
		end
	end)

	player:GetAttributeChangedSignal("BuySeq"):Connect(play)
end

return BuySound
