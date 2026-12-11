--!strict
-- PlayerData: деньги (leaderstats.Money) и уровни апгрейдов игрока.
-- Уровни живут в таблице на сервере и дублируются атрибутами "Lvl_<id>" на Player
-- (для будущего UI). В неделю 4 сюда встанет DataStore.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)

type Data = {
	Money: IntValue,
	Levels: { [string]: number },
	Rebirths: number,
	Earned: number, -- заработано всего за сессию (для лога темпа)
	Remainder: number, -- дробный остаток дохода, ещё не зачисленный
	JoinedAt: number, -- os.clock() входа
}

local PlayerData = {}

local data: { [Player]: Data } = {}

function PlayerData.OnPlayerAdded(player: Player)
	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"

	local money = Instance.new("IntValue")
	money.Name = "Money"
	money.Value = 0
	money.Parent = leaderstats

	local levels: { [string]: number } = {}
	for id in Config.Upgrades do
		levels[id] = Config.StartLevels[id] or 0
		player:SetAttribute("Lvl_" .. id, levels[id])
	end

	data[player] = { Money = money, Levels = levels, Rebirths = 0, Earned = 0, Remainder = 0, JoinedAt = os.clock() }
	player:SetAttribute("Rebirths", 0) -- копия для клиента (подпись выплаты за кражу)
	leaderstats.Parent = player
end

function PlayerData.OnPlayerRemoving(player: Player)
	data[player] = nil
end

function PlayerData.GetLevel(player: Player, id: string): number
	local d = data[player]
	return if d then d.Levels[id] or 0 else 0
end

function PlayerData.SetLevel(player: Player, id: string, level: number)
	local d = data[player]
	if not d then
		return
	end
	d.Levels[id] = level
	player:SetAttribute("Lvl_" .. id, level)
end

function PlayerData.GetRebirths(player: Player): number
	local d = data[player]
	return if d then d.Rebirths else 0
end

function PlayerData.GetMoneyValue(player: Player): IntValue?
	local d = data[player]
	return if d then d.Money else nil
end

function PlayerData.GetMoney(player: Player): number
	local d = data[player]
	return if d then d.Money.Value else 0
end

function PlayerData.AddMoney(player: Player, amount: number)
	local d = data[player]
	if d and amount > 0 then
		-- Дробные центы (Мойка ×1.15) копим, на счёт идёт только целое
		local total = amount + d.Remainder
		local whole = math.floor(total)
		d.Remainder = total - whole
		d.Money.Value += whole
		d.Earned += whole
	end
end

-- Заработано всего и секунд в игре (для лога темпа)
function PlayerData.GetStats(player: Player): (number, number)
	local d = data[player]
	if not d then
		return 0, 0
	end
	return d.Earned, os.clock() - d.JoinedAt
end

-- Списать деньги, если хватает. true — списано.
function PlayerData.TrySpend(player: Player, amount: number): boolean
	local d = data[player]
	if not d or amount < 0 or d.Money.Value < amount then
		return false
	end
	d.Money.Value -= amount
	return true
end

return PlayerData
