--!strict
-- MiningService: источники руды участка.
--  * клик по жиле (ClickDetector) с ритм-комбо — весь отсчёт такта на сервере;
--  * NPC-тикер раз в секунду: Бригада шахтёров (+ Отбойные) и Буровая установка.
-- Сервер сам проверяет хозяина, дистанцию и «один удар на такт».
--
-- Ритм. Такт отсчитывается от момента, когда сервер получил первый удар серии,
-- поэтому постоянный пинг сдвигает все удары одинаково и не мешает попадать.
-- Удар в зелёную зону: комбо +ComboStep (до капа). Мимо: комбо −MissPenalty.
-- Каждый такт без удара: комбо −IdleDecayPerBeat. Второй удар в тот же такт игнорируется.
-- Атрибуты игрока для клиента: Combo, HitSeq (растёт с каждым ударом), HitResult.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local BeltService = require(script.Parent.BeltService)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)

type Rhythm = {
	Anchor: number, -- время первого удара серии (os.clock сервера)
	LastSlot: number, -- номер такта последнего засчитанного удара
	LastHit: number, -- время последнего засчитанного удара
	Combo: number, -- комбо сразу после последнего удара
}

local MiningService = {}

local R = Config.Rhythm
local rhythm: { [Player]: Rhythm } = {}

-- Комбо с учётом тактов, пропущенных после последнего удара
local function effectiveCombo(r: Rhythm, now: number, window: number): number
	local missed = math.max(0, math.floor((now - r.LastHit - window) / R.BeatInterval))
	return math.max(1, r.Combo - R.IdleDecayPerBeat * missed)
end

local function publish(player: Player, combo: number, result: string?)
	player:SetAttribute("Combo", math.round(combo * 10) / 10)
	if result then
		player:SetAttribute("HitResult", result)
		player:SetAttribute("HitSeq", (player:GetAttribute("HitSeq") or 0) + 1)
	end
end

-- Обработать удар. Возвращает множитель комбо для руды или nil, если удар не засчитан.
local function registerHit(player: Player, now: number): number?
	local metro = PlayerData.GetLevel(player, "metro")
	local window = Config.BeatWindow(metro)
	local cap = Config.ComboCap(metro)
	local r = rhythm[player]

	-- Новая серия: первый удар задаёт такт, комбо не меняет
	if not r or now - r.LastHit > R.SeriesResetBeats * R.BeatInterval then
		local combo = if r then effectiveCombo(r, now, window) else 1
		rhythm[player] = { Anchor = now, LastSlot = 0, LastHit = now, Combo = combo }
		publish(player, combo, "start")
		return combo
	end

	local phase = (now - r.Anchor) / R.BeatInterval
	local slot = math.floor(phase + 0.5)
	if slot <= r.LastSlot then
		return nil -- в этот такт уже был удар: спам не засчитывается
	end

	local combo = effectiveCombo(r, now, window)
	local onBeat = math.abs(phase - slot) * R.BeatInterval <= window
	if onBeat then
		combo = math.min(cap, combo + R.ComboStep)
	else
		combo = math.max(1, combo - R.MissPenalty)
	end
	r.LastSlot = slot
	r.LastHit = now
	r.Combo = combo
	publish(player, combo, if onBeat then "beat" else "miss")
	return combo
end

local function onVeinClicked(plot: Model, vein: BasePart, player: Player)
	if PlotManager.GetOwner(plot) ~= player then
		return -- чужая жила
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (root and root:IsA("BasePart")) then
		return
	end
	-- Дистанция от игрока до поверхности жилы (примерно: до центра минус половина размера)
	local reach = Config.Tech.VeinMaxDistance + vein.Size.Magnitude / 2
	if (root.Position - vein.Position).Magnitude > reach then
		return
	end

	local combo = registerHit(player, os.clock())
	if combo then
		BeltService.AddOre(plot, Config.OrePerHit(PlayerData.GetLevel(player, "pick")) * combo)
	end
end

function MiningService.OnPlayerRemoving(player: Player)
	rhythm[player] = nil
end

function MiningService.Init()
	for _, plot in PlotManager.GetPlots() do
		local veins = plot:FindFirstChild("Veins")
		if not veins then
			warn("[MiningService] У участка " .. plot.Name .. " нет папки Veins")
			continue
		end
		for _, vein in veins:GetChildren() do
			if vein:IsA("BasePart") then
				local click = Instance.new("ClickDetector")
				click.MaxActivationDistance = Config.Tech.VeinMaxDistance + 10
				click.MouseClick:Connect(function(player)
					onVeinClicked(plot, vein, player)
				end)
				click.Parent = vein
			end
		end
	end

	-- NPC: Бригада (+ Отбойные молотки) и Буровая установка — руда раз в секунду
	task.spawn(function()
		while true do
			task.wait(1)
			for _, plot in PlotManager.GetPlots() do
				local owner = PlotManager.GetOwner(plot)
				if owner then
					local ore = Config.CrewOrePerSec(PlayerData.GetLevel(owner, "crew"), PlayerData.GetLevel(owner, "hammer"))
						+ Config.DrillOrePerSec(PlayerData.GetLevel(owner, "drill"))
					if ore > 0 then
						BeltService.AddOre(plot, ore)
					end
				end
			end
		end
	end)

	-- Плавное стекание комбо без ударов: обновляем атрибут Combo для клиента
	task.spawn(function()
		while true do
			task.wait(0.25)
			local now = os.clock()
			for _, player in Players:GetPlayers() do
				local r = rhythm[player]
				if r then
					local combo = effectiveCombo(r, now, Config.BeatWindow(PlayerData.GetLevel(player, "metro")))
					if math.round(combo * 10) / 10 ~= player:GetAttribute("Combo") then
						publish(player, combo, nil)
					end
				end
			end
		end
	end)
end

return MiningService
