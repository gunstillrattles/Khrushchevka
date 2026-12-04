--!strict
-- OverdriveService: накопительный разгон ленты.
-- Клик по рычагу (ClickDetector) добавляет секунды разгона; пока запас > 0,
-- лента пропускает и едет ×2. Запас хранится в атрибуте участка OverdriveSeconds.
-- Сервер сам ограничивает частоту кликов, дистанцию и проверяет хозяина.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)

local OverdriveService = {}

local seconds: { [Model]: number } = {}
local boards: { [Model]: TextLabel } = {}
-- «Ведро» кликов: копится MaxClicksPerSecond токенов в секунду, не больше BURST.
-- В среднем ровно 5 кликов/с, а сетевое дрожание не срезает честные клики.
local BURST = 2
local buckets: { [Player]: { Tokens: number, At: number } } = {}

local function refresh(plot: Model)
	local s = seconds[plot] or 0
	plot:SetAttribute("OverdriveSeconds", math.ceil(s))
	local label = boards[plot]
	if not label then
		return
	end
	if s > 0 then
		local total = math.ceil(s)
		label.Text = string.format("OVERDRIVE ×%d\n%d:%02d", Config.Formula.OverdriveMult, total // 60, total % 60)
		label.TextColor3 = Color3.fromRGB(120, 255, 140)
	else
		label.Text = "OVERDRIVE\ncrank the lever!"
		label.TextColor3 = Color3.fromRGB(255, 200, 80)
	end
end

function OverdriveService.IsActive(plot: Model): boolean
	return (seconds[plot] or 0) > 0
end

function OverdriveService.ResetPlot(plot: Model)
	if seconds[plot] ~= nil then
		seconds[plot] = 0
		refresh(plot)
	end
end

function OverdriveService.OnPlayerRemoving(player: Player)
	buckets[player] = nil
end

-- true — клик укладывается в лимит частоты
local function takeClickToken(player: Player): boolean
	local now = os.clock()
	local b = buckets[player]
	if not b then
		b = { Tokens = BURST, At = now }
		buckets[player] = b
	end
	b.Tokens = math.min(BURST, b.Tokens + (now - b.At) * Config.Overdrive.MaxClicksPerSecond)
	b.At = now
	if b.Tokens < 1 then
		return false
	end
	b.Tokens -= 1
	return true
end

local function onLeverClicked(plot: Model, lever: BasePart, player: Player)
	if PlotManager.GetOwner(plot) ~= player then
		return
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (root and root:IsA("BasePart")) then
		return
	end
	if (root.Position - lever.Position).Magnitude > Config.Overdrive.LeverMaxDistance + lever.Size.Magnitude / 2 then
		return
	end
	if not takeClickToken(player) then
		return
	end

	local charge = Config.OverdriveChargePerClick(PlayerData.GetLevel(player, "flywheel"))
	seconds[plot] = math.min(Config.Overdrive.MaxSeconds, (seconds[plot] or 0) + charge)
	refresh(plot)
end

local function makeBoard(part: BasePart): TextLabel
	-- Табло показывает текст на передней грани детали (Front)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "OverdriveGui"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundColor3 = Color3.fromRGB(15, 15, 18)
	label.BackgroundTransparency = 0
	label.TextScaled = true
	label.Font = Enum.Font.Arcade
	label.Parent = gui

	gui.Parent = part
	return label
end

function OverdriveService.Init()
	for _, plot in PlotManager.GetPlots() do
		local lever = plot:FindFirstChild("Lever")
		local board = plot:FindFirstChild("OverdriveBoard")
		if not (lever and lever:IsA("BasePart")) then
			warn("[OverdriveService] У участка " .. plot.Name .. " нет детали Lever")
			continue
		end
		seconds[plot] = 0

		local click = Instance.new("ClickDetector")
		click.MaxActivationDistance = Config.Overdrive.LeverMaxDistance + 10
		click.MouseClick:Connect(function(player)
			onLeverClicked(plot, lever, player)
		end)
		click.Parent = lever

		if board and board:IsA("BasePart") then
			boards[plot] = makeBoard(board)
		else
			warn("[OverdriveService] У участка " .. plot.Name .. " нет детали OverdriveBoard")
		end
		refresh(plot)
	end

	-- Запас разгона убывает в реальном времени
	task.spawn(function()
		while true do
			local dt = task.wait(1)
			for plot, s in seconds do
				if s > 0 then
					seconds[plot] = math.max(0, s - dt)
					refresh(plot)
				end
			end
		end
	end)
end

return OverdriveService
