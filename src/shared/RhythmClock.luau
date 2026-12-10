--!strict
-- RhythmClock: расписание тактов ритм-кликера с ускорением. Общий код сервера (MiningService)
-- и клиента (RhythmRing): обе стороны считают такты одинаково, каждая по своим часам.
--
-- Серия начинается с удара — это такт 0. Каждый следующий такт короче предыдущего:
--   интервал = max(MinInterval, BeatInterval × Accel ^ Level),
-- Level (ступень ускорения) растёт на 1 с каждым наступившим тактом.
-- Удар мимо зелёной зоны откатывает Level на MissSlowSteps назад — темп медленнее.
-- SeriesResetBeats тактов без удара — серия мертва, следующий удар начнёт её заново с медленного темпа.
--
-- Level − BeatIndex («дрейф») не меняется, пока такты просто идут, и меняется только на промахе.
-- Сервер шлёт его клиенту (атрибут BeatDrift), клиент по нему поправляет свой темп.

local Config = require(script.Parent:WaitForChild("EconomyConfig")) -- на клиенте может прийти позже

local R = Config.Rhythm

export type Clock = {
	BeatTime: number, -- время последнего наступившего такта
	BeatIndex: number, -- его номер в серии (0 — первый удар)
	Level: number, -- ступень ускорения: до следующего такта Interval(Level) секунд
	LastSlot: number, -- номер такта последнего засчитанного удара
}

local RhythmClock = {}

-- Ступень, на которой интервал упирается в MinInterval: выше неё промах откатывает от потолка
local LEVEL_CAP = math.ceil(math.log(R.MinInterval / R.BeatInterval) / math.log(R.Accel))

function RhythmClock.Interval(level: number): number
	return math.max(R.MinInterval, R.BeatInterval * R.Accel ^ level)
end

-- Полуширина зелёной зоны при данном интервале: та же доля такта, что на медленном темпе
function RhythmClock.Window(metroLevel: number, interval: number): number
	return Config.BeatWindow(metroLevel) * interval / R.BeatInterval
end

function RhythmClock.New(now: number): Clock
	return { BeatTime = now, BeatIndex = 0, Level = 0, LastSlot = 0 }
end

-- Довести расписание до момента now. У мёртвой серии не считаем дальше (иначе цикл крутился бы часами).
local function advance(c: Clock, now: number)
	while c.BeatIndex - c.LastSlot <= R.SeriesResetBeats do
		local nextBeat = c.BeatTime + RhythmClock.Interval(c.Level)
		if now < nextBeat then
			break
		end
		c.BeatTime = nextBeat
		c.BeatIndex += 1
		c.Level += 1
	end
end

-- Сколько тактов прошло без удара после последнего засчитанного.
-- Такт считается пропущенным, когда прошла его зелёная зона.
function RhythmClock.Missed(c: Clock, now: number, metroLevel: number): number
	advance(c, now)
	local missed = c.BeatIndex - c.LastSlot
	local window = RhythmClock.Window(metroLevel, RhythmClock.Interval(c.Level))
	if now - c.BeatTime <= window then
		missed -= 1 -- зелёная зона последнего такта ещё идёт
	end
	return math.max(0, missed)
end

function RhythmClock.IsDead(c: Clock, now: number, metroLevel: number): boolean
	return RhythmClock.Missed(c, now, metroLevel) >= R.SeriesResetBeats
end

-- Удар в момент now. Возвращает "beat" / "miss" и интервал такта, на который он пришёлся;
-- nil, если в этот такт уже был удар (спам не засчитывается).
function RhythmClock.Hit(c: Clock, now: number, metroLevel: number): (string?, number)
	advance(c, now)
	local interval = RhythmClock.Interval(c.Level)
	local nextBeat = c.BeatTime + interval
	local slot, offset
	if now - c.BeatTime <= nextBeat - now then
		slot, offset = c.BeatIndex, now - c.BeatTime
	else
		slot, offset = c.BeatIndex + 1, nextBeat - now
	end
	if slot <= c.LastSlot then
		return nil, interval
	end
	c.LastSlot = slot

	if offset <= RhythmClock.Window(metroLevel, interval) then
		return "beat", interval
	end
	c.Level = math.max(0, math.min(c.Level, LEVEL_CAP) - R.MissSlowSteps)
	return "miss", interval
end

-- Доля пройденного текущего такта (0 — такт только что был, 1 — сейчас будет следующий) и его интервал
function RhythmClock.Frac(c: Clock, now: number): (number, number)
	advance(c, now)
	local interval = RhythmClock.Interval(c.Level)
	return math.clamp((now - c.BeatTime) / interval, 0, 1), interval
end

function RhythmClock.Drift(c: Clock): number
	return c.Level - c.BeatIndex
end

-- Поправить темп по дрейфу, который прислал сервер
function RhythmClock.ApplyDrift(c: Clock, drift: number)
	c.Level = math.max(0, c.BeatIndex + drift)
end

return RhythmClock
