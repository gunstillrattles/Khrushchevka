--!strict
-- TempoLog: отладочный лог темпа для балансировки. Раз в TempoLogInterval секунд
-- печатает по каждому игроку: время в игре, заработано всего, $/мин за интервал,
-- деньги на руках, бункер, разгон и ненулевые уровни апгрейдов.
-- Выключается флагом Config.Tech.DebugTempo.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)
local BunkerService = require(script.Parent.BunkerService)
local PlayerData = require(script.Parent.PlayerData)
local PlotManager = require(script.Parent.PlotManager)
local TheftService = require(script.Parent.TheftService)

local TempoLog = {}

-- Порядок вывода уровней
local ORDER = { "pick", "metro", "crew", "hammer", "drill", "belt", "width", "flywheel", "wash", "hopper", "bunker", "car", "engine", "loader", "bollards", "fence", "guard" }

local lastEarned: { [Player]: number } = {}

local function line(player: Player): string
	local earned, alive = PlayerData.GetStats(player)
	local perMin = (earned - (lastEarned[player] or 0)) * 60 / Config.Tech.TempoLogInterval
	lastEarned[player] = earned

	local levels = {}
	for _, id in ORDER do
		local lvl = PlayerData.GetLevel(player, id)
		if lvl > 0 then
			table.insert(levels, id .. "=" .. lvl)
		end
	end

	local plot = PlotManager.GetPlot(player)
	local bunker = if plot then math.floor(BunkerService.Get(plot)) else 0
	local overdrive = if plot then plot:GetAttribute("OverdriveSeconds") or 0 else 0

	local stolen, lost = TheftService.GetStats(player)
	local theft = if stolen > 0 or lost > 0
		then string.format(" | украл $%d, украли $%d", stolen, lost)
		else ""

	local t = math.floor(alive)
	return string.format(
		"[Tempo] %s %d:%02d | заработано $%d (%d $/мин) | на руках $%d | бункер %d | разгон %ss%s | %s",
		player.Name,
		t // 60,
		t % 60,
		earned,
		perMin,
		PlayerData.GetMoney(player),
		bunker,
		tostring(overdrive),
		theft,
		table.concat(levels, " ")
	)
end

function TempoLog.OnPlayerRemoving(player: Player)
	lastEarned[player] = nil
end

function TempoLog.Init()
	if not Config.Tech.DebugTempo then
		return
	end
	task.spawn(function()
		while true do
			task.wait(Config.Tech.TempoLogInterval)
			for _, player in Players:GetPlayers() do
				print(line(player))
			end
		end
	end)
end

return TempoLog
