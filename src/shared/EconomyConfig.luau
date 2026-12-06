--!strict
-- EconomyConfig: все числа экономики (Economy & Upgrades GDD v2.0).
-- Ребаланс после плейтеста = правка этого файла. В скриптах цены не хардкодим.

export type Upgrade = {
	Name: string, -- подпись на кнопке (на английском: весь UI игры на английском)
	BaseCost: number,
	Growth: number,
	MaxLevel: number,
	LevelNames: { string }?, -- имя того, что даёт каждый уровень (кнопка показывает следующий)
}

-- Стадия руды на ленте: вид пачки после станции обогащения
export type OreStage = {
	Name: string, -- станция (для таблички и кнопки), у сырой руды пусто
	OreName: string,
	Color: Color3,
	Material: Enum.Material,
	Scale: number, -- размер пачки относительно сырой руды
}

local Config = {}

Config.OrePrice = 5 -- $ за 1 руду при R = 0
Config.RebirthMult = 10 -- и цены, и руда умножаются на это за каждое перерождение
Config.MaxPartsPerSecond = 4 -- не больше 4 новых деталей руды в секунду на участок

-- Раздел 6: апгрейды производства
Config.Upgrades = {
	belt = { Name = "Belt Drive", BaseCost = 30, Growth = 1.70, MaxLevel = 8 },
	pick = { Name = "Miner's Pickaxe", BaseCost = 10, Growth = 1.65, MaxLevel = 8 },
	metro = { Name = "Rhythm Metronome", BaseCost = 90, Growth = 1.80, MaxLevel = 5 },
	crew = { Name = "Mining Crew", BaseCost = 110, Growth = 1.55, MaxLevel = 10 },
	hammer = { Name = "Jackhammers", BaseCost = 700, Growth = 1.85, MaxLevel = 6 },
	drill = { Name = "Drilling Rig", BaseCost = 2250, Growth = 1.90, MaxLevel = 5 },
	flywheel = { Name = "Generator Flywheel", BaseCost = 200, Growth = 1.80, MaxLevel = 5 },
	width = { Name = "Wider Belt", BaseCost = 225, Growth = 1.75, MaxLevel = 6 },
	wash = { Name = "Coal Processing", BaseCost = 900, Growth = 1.85, MaxLevel = 5 },
	hopper = { Name = "Receiving Hopper", BaseCost = 1900, Growth = 1.95, MaxLevel = 4 },
	bunker = { Name = "Overflow Bunker", BaseCost = 300, Growth = 1.80, MaxLevel = 5 },
	car = { Name = "Transport", BaseCost = 700, Growth = 2.30, MaxLevel = 5 },
	engine = { Name = "Tuned Engine", BaseCost = 500, Growth = 1.85, MaxLevel = 5 },
	loader = { Name = "Yard Loader", BaseCost = 1900, Growth = 2.20, MaxLevel = 3 },
} :: { [string]: Upgrade }

-- Уровни на старте круга. Лента построена сразу (Привод = 1),
-- кнопка продаёт уровни 2–8.
Config.StartLevels = {
	belt = 1,
} :: { [string]: number }

-- Станции обогащения на ленте (апгрейд wash, план 3B блок A): N-я станция стоит на N-м уровне.
-- Пачка проезжает их по порядку; каждая пройденная станция — +WashPerLevel к цене пачки.
Config.RawOre = {
	Name = "",
	OreName = "Raw Coal",
	Color = Color3.fromRGB(105, 102, 98),
	Material = Enum.Material.Slate,
	Scale = 1,
} :: OreStage

Config.Stations = {
	{ Name = "Jaw Crusher", OreName = "Crushed Coal", Color = Color3.fromRGB(70, 68, 66), Material = Enum.Material.Slate, Scale = 0.85 },
	{ Name = "Vibrating Screen", OreName = "Sorted Coal", Color = Color3.fromRGB(45, 44, 44), Material = Enum.Material.Slate, Scale = 0.85 },
	{ Name = "Coal Washer", OreName = "Washed Coal", Color = Color3.fromRGB(25, 25, 28), Material = Enum.Material.Glass, Scale = 0.85 },
	{ Name = "Rotary Dryer", OreName = "Concentrate", Color = Color3.fromRGB(22, 22, 24), Material = Enum.Material.Basalt, Scale = 0.85 },
	{ Name = "Briquette Press", OreName = "Briquette", Color = Color3.fromRGB(18, 18, 20), Material = Enum.Material.SmoothPlastic, Scale = 0.8 },
} :: { OreStage }

assert(#Config.Stations == Config.Upgrades.wash.MaxLevel, "Станций должно быть столько же, сколько уровней wash")
Config.Upgrades.wash.LevelNames = {}
for i, st in Config.Stations do
	(Config.Upgrades.wash.LevelNames :: { string })[i] = st.Name
end

-- Раздел 3: Хрущёвка, фиксированные цены этапов при R = 0 (пока не используется)
Config.House = {
	-- 3.1 разделён на две линейки (решение от 2026-12-04), итого те же $51 950:
	-- Забор: дерево → металл (прутья режут ножницами) → бетон (только взлом калитки) → лазеры
	Fence = { 40, 510, 4750, 32000 }, -- итого $37 300
	-- Охрана: ворота с амбарным замком → сторожевой пёс → бабка-консьерж
	Guard = { 150, 1500, 13000 }, -- итого $14 650
	Cosmetic = { 25, 120, 370, 1100, 3200, 8800, 23000, 42500 }, -- 3.2, итого $79 115
} :: { [string]: { number } }

-- Раздел 2.3: вместимость Бункера излишков по уровню 0..5 (руда, счётчик)
Config.BunkerCapacityByLevel = { 30, 60, 120, 200, 350, 600 }

-- Раздел 2.3: машины по уровню «Транспорт» 0..5
Config.CarTiers = {
	{ Name = "ZAZ", Capacity = 20, Color = Color3.fromRGB(170, 60, 50) },
	{ Name = "VAZ-2104", Capacity = 40, Color = Color3.fromRGB(220, 215, 200) },
	{ Name = "GAZelle", Capacity = 80, Color = Color3.fromRGB(240, 240, 240) },
	{ Name = "ZIL", Capacity = 150, Color = Color3.fromRGB(70, 110, 60) },
	{ Name = "KAMAZ", Capacity = 300, Color = Color3.fromRGB(230, 140, 30) },
	{ Name = "BelAZ", Capacity = 600, Color = Color3.fromRGB(240, 200, 40) },
}

-- Раздел 2.3: время погрузки из бункера в багажник по уровню «Автопогрузчик» 0..3, секунд
Config.LoadTimeByLevel = { 5, 3.4, 1.8, 0.2 }

-- Рейсы в Общую кучу
Config.Car = {
	BaseSpeed = 30, -- максимальная скорость машины без Движка, studs/s
	EnginePerLevel = 0.08, -- Движок: −8% времени рейса за уровень (скорость ×1/(1−0.08×ур.))
	HeapMult = 1.25, -- Общая куча платит на 25% больше цены руды
	MinTripFactor = 1.3, -- мин. время рейса = прямое расстояние / (макс. скорость × 1.3)
	SpeedCheckFactor = 1.5, -- скорость выше макс. ×1.5 два замера подряд — рейс аннулируется
	TeleportFactor = 3, -- скорость выше макс. ×1.5×3 за один замер — телепорт, рейс аннулируется сразу
	LoadZoneMargin = 4, -- запас вокруг LoadingZone при проверке, studs
}

-- Коэффициенты формул из раздела 1.2 и таблиц раздела 2
Config.Formula = {
	PickPerLevel = 0.5, -- Кирка: +0.5 руды за удар за уровень
	CrewPerLevel = 1, -- Бригада: +1 руда/с за уровень
	HammerPerLevel = 0.25, -- Отбойные: +25% к NPC за уровень
	DrillPerLevel = 0.5, -- Буровая: +0.5 глыбы/с за уровень
	DrillChunkOre = 3, -- глыба = 3 руды
	BeltBaseCap = 3, -- лента 1-го уровня: 3 руды/с
	BeltPerLevel = 0.3, -- Привод: +30% за уровень после первого
	WidthPerLevel = 0.25, -- Борта: +25% за уровень
	OverdriveMult = 2, -- разгон удваивает пропускную способность и скорость ленты
	WashPerLevel = 0.15, -- Обогащение: +15% к цене пачки за каждую пройденную станцию
	HopperPerLevel = 0.05, -- Приёмный бункер: +5% шанс двойной оплаты куска за уровень
}

-- Ритм-кликер: такт, зелёная зона, комбо
Config.Rhythm = {
	BeatInterval = 1.0, -- секунд между тактами (экономика считала 1 удар/с)
	BaseWindow = 0.15, -- зелёная зона: ± секунд от такта
	WindowPerMetro = 0.03, -- Метроном расширяет зону: ±0.15 → ±0.30 на 5-м уровне
	ComboStep = 0.5, -- удар в такт: комбо +0.5
	CapBase = 3, -- кап комбо ×3 …
	CapPerMetro = 0.6, -- … +0.6 за уровень Метронома (до ×6)
	MissPenalty = 1.0, -- удар мимо такта: комбо −1.0 (плавно, не сброс)
	IdleDecayPerBeat = 0.5, -- каждый такт без удара: комбо −0.5
	SeriesResetBeats = 3, -- столько тактов без удара — серия начинается заново
}

-- Разгон ленты (рычаг)
Config.Overdrive = {
	MaxSeconds = 600, -- максимальный запас разгона: 10 минут
	FullChargeTime = 60, -- секунд кликов для полного заряда (без Маховика)
	MaxClicksPerSecond = 5, -- сервер принимает не больше 5 кликов/с по рычагу
	FlywheelPerLevel = 0.1, -- Маховик: +10% заряда за клик за уровень (60 с → 40 с)
	LeverMaxDistance = 12, -- с какого расстояния можно крутить рычаг, studs
}

-- Технические константы (тюнинг ощущений, не цены)
Config.Tech = {
	VeinMaxDistance = 16, -- с какого расстояния можно бить по жиле, studs
	BeltSpeed = 8, -- скорость ленты без разгона, studs/s
	BufferSeconds = 2, -- очередь ленты в секундах; сверх неё руда идёт в Бункер излишков
	OreLifetime = 30, -- через сколько секунд удалить застрявшую пачку
	ButtonDistance = 8, -- дистанция ProximityPrompt у кнопок
	DebugTempo = true, -- печатать в Output лог темпа (деньги и уровни игроков)
	TempoLogInterval = 60, -- раз в сколько секунд печатать лог темпа
}

-- Цена следующего уровня: math.floor(BaseCost * Growth ^ (Level - 1)) * 10 ^ Rebirths
function Config.Cost(id: string, nextLevel: number, rebirths: number): number
	local u = Config.Upgrades[id]
	assert(u, "Неизвестный апгрейд: " .. id)
	return math.floor(u.BaseCost * u.Growth ^ (nextLevel - 1)) * Config.RebirthMult ^ rebirths
end

-- Цена этапа Хрущёвки (kind = "Fence" | "Guard" | "Cosmetic")
function Config.HouseCost(kind: string, level: number, rebirths: number): number
	return Config.House[kind][level] * Config.RebirthMult ^ rebirths
end

-- Стоимость 1 руды в $ с учётом перерождений
function Config.OreValue(rebirths: number): number
	return Config.OrePrice * Config.RebirthMult ^ rebirths
end

-- Цена пачки на ленте после stage пройденных станций обогащения
function Config.PackValue(baseValue: number, stage: number): number
	return baseValue * (1 + Config.Formula.WashPerLevel * stage)
end

-- Шанс двойной оплаты одного куска в приёмнике
function Config.HopperChance(hopperLevel: number): number
	return Config.Formula.HopperPerLevel * hopperLevel
end

-- Руды за один удар по жиле без комбо
function Config.OrePerHit(pickLevel: number): number
	return 1 + Config.Formula.PickPerLevel * pickLevel
end

-- Кап комбо: 3 + 0.6 × Метроном
function Config.ComboCap(metroLevel: number): number
	return Config.Rhythm.CapBase + Config.Rhythm.CapPerMetro * metroLevel
end

-- Полуширина зелёной зоны такта, секунд
function Config.BeatWindow(metroLevel: number): number
	return Config.Rhythm.BaseWindow + Config.Rhythm.WindowPerMetro * metroLevel
end

-- Руды в секунду от NPC-бригады
function Config.CrewOrePerSec(crewLevel: number, hammerLevel: number): number
	return Config.Formula.CrewPerLevel * crewLevel * (1 + Config.Formula.HammerPerLevel * hammerLevel)
end

-- Руды в секунду от Буровой установки
function Config.DrillOrePerSec(drillLevel: number): number
	return drillLevel * Config.Formula.DrillPerLevel * Config.Formula.DrillChunkOre
end

-- Пропускная способность ленты, руды в секунду (0, если лента не построена)
function Config.BeltCap(beltLevel: number, widthLevel: number, overdrive: boolean): number
	if beltLevel < 1 then
		return 0
	end
	local f = Config.Formula
	local cap = f.BeltBaseCap * (1 + f.BeltPerLevel * (beltLevel - 1)) * (1 + f.WidthPerLevel * widthLevel)
	if overdrive then
		cap *= f.OverdriveMult
	end
	return cap
end

-- Сколько руды несёт одна деталь на ленте
function Config.PackSize(beltCap: number): number
	return math.max(1, math.ceil(beltCap / Config.MaxPartsPerSecond))
end

-- Вместимость Бункера излишков, руда
function Config.BunkerCapacity(bunkerLevel: number): number
	local list = Config.BunkerCapacityByLevel
	return list[math.clamp(bunkerLevel + 1, 1, #list)]
end

-- Машина по уровню «Транспорт»: { Name, Capacity, Color }
function Config.CarTier(carLevel: number)
	local list = Config.CarTiers
	return list[math.clamp(carLevel + 1, 1, #list)]
end

-- Максимальная скорость машины по уровню «Форсированный движок», studs/s
function Config.CarMaxSpeed(engineLevel: number): number
	return Config.Car.BaseSpeed / (1 - Config.Car.EnginePerLevel * engineLevel)
end

-- Время погрузки бункер → багажник, секунд
function Config.LoadTime(loaderLevel: number): number
	local list = Config.LoadTimeByLevel
	return list[math.clamp(loaderLevel + 1, 1, #list)]
end

-- Выплата за рейс в Общую кучу
function Config.TripValue(ore: number, rebirths: number): number
	return ore * Config.OreValue(rebirths) * Config.Car.HeapMult
end

-- Секунд разгона за один клик по рычагу
function Config.OverdriveChargePerClick(flywheelLevel: number): number
	local o = Config.Overdrive
	local base = o.MaxSeconds / (o.FullChargeTime * o.MaxClicksPerSecond)
	return base * (1 + o.FlywheelPerLevel * flywheelLevel)
end

return Config
