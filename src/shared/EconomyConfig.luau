--!strict
-- EconomyConfig: все числа экономики (Economy & Upgrades GDD v2.0).
-- Ребаланс после плейтеста = правка этого файла. В скриптах цены не хардкодим.

export type Upgrade = {
	Name: string, -- подпись на кнопке (на английском: весь UI игры на английском)
	BaseCost: number,
	Growth: number,
	MaxLevel: number,
	LevelNames: { string }?, -- имя того, что даёт каждый уровень (кнопка показывает следующий)
	Category: string?, -- цвет кнопки: "Farm" (по умолчанию) | "Defense" | "Decor", см. ButtonColors
	Prices: { number }?, -- фиксированные цены уровней при R = 0 (Хрущёвка); если есть — вместо BaseCost × Growth
}

-- Стадия руды на ленте: вид пачки после станции обогащения
export type OreStage = {
	Name: string, -- станция (для таблички и кнопки), у сырой руды пусто
	OreName: string,
	Look: string, -- модель вида в ServerStorage.OreLooks (самая длинная сторона = 1)
	Scale: number, -- самая длинная сторона модели относительно размера сырой пачки
}

-- Оружие (блок D)
export type Weapon = {
	ToolTip: string,
	Level: number, -- с какого уровня апгрейда weapon выдаётся (0 — у всех)
	Damage: number, -- hp за удар (у копящегося удара — самый слабый)
	DamageFull: number?, -- hp за полностью накопленный удар
	Lethal: boolean?, -- убивает сразу, Damage не важен
	Windup: number, -- секунд от клика до удара (у копящегося — не меньше)
	WindupFull: number?, -- держать клик столько секунд для самого сильного удара
	Range: number, -- studs
	Angle: number, -- ширина сектора удара перед собой, градусов
	Cooldown: number, -- секунд после удара
	Slow: number?, -- скорость бьющего во время замаха
	Stun: number?, -- секунд цель не может двигаться
	Knock: number?, -- скорость отброса, studs/s
	KnockFull: number?,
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
	-- 4 станции вместо 5 (решение от 2026-12-08): итог тот же, что в v2.0 — ×1.75 и ≈ $21 885 за все уровни
	wash = { Name = "Coal Processing", BaseCost = 1736, Growth = 1.85, MaxLevel = 4 },
	hopper = { Name = "Receiving Hopper", BaseCost = 1900, Growth = 1.95, MaxLevel = 4 },
	bunker = { Name = "Overflow Bunker", BaseCost = 300, Growth = 1.80, MaxLevel = 5 },
	car = { Name = "Transport", BaseCost = 700, Growth = 2.30, MaxLevel = 5 },
	engine = { Name = "Tuned Engine", BaseCost = 500, Growth = 1.85, MaxLevel = 5 },
	loader = { Name = "Yard Loader", BaseCost = 1900, Growth = 2.20, MaxLevel = 3 },
	-- Антиугонные столбы (B9, решение 2026-12-11): в экономике v2.0 их нет, цена добавлена сверх $51 950.
	-- $300 — между замком на воротах ($150) и металлическим забором ($510): дешевле, чем закрыть двор
	-- от машин металлом, и окупается одним сорванным угоном ВАЗа (40 руды ≈ $200 хозяину + бункер вору).
	bollards = { Name = "Anti-theft Bollards", BaseCost = 300, Growth = 1, MaxLevel = 1, Category = "Defense" },
} :: { [string]: Upgrade }

-- Цвет кнопки по категории апгрейда (красит код, решение 2026-12-10):
-- зелёные — влияют на фарм, синие — защита, красные — декор.
-- Все 14 апгрейдов производства — Farm; Забор, Охрана и столбы — Defense; Ремонт (Decor) — позже.
Config.ButtonColors = {
	Farm = Color3.fromRGB(60, 170, 80),
	Defense = Color3.fromRGB(50, 120, 230),
	Decor = Color3.fromRGB(210, 60, 60),
} :: { [string]: Color3 }

-- Уровни на старте круга. Лента построена сразу (Привод = 1),
-- кнопка продаёт уровни 2–8.
Config.StartLevels = {
	belt = 1,
} :: { [string]: number }

-- Станции обогащения на ленте (апгрейд wash, план 3B блоки A и A′): N-я станция стоит на N-м уровне.
-- Пачка проезжает их по порядку; каждая пройденная станция — +WashPerLevel к цене пачки.
-- Модели станций — ServerStorage.BeltStations.StationN, виды руды — ServerStorage.OreLooks.
Config.RawOre = {
	Name = "",
	OreName = "Raw Coal",
	Look = "Stage0", -- грязная глыба
	Scale = 1,
} :: OreStage

Config.Stations = {
	{ Name = "Coal Washer", OreName = "Washed Coal", Look = "Stage1", Scale = 1 },
	{ Name = "Roll Crusher", OreName = "Crushed Coal", Look = "Stage2", Scale = 0.9 },
	{ Name = "Drying Furnace", OreName = "Dried Coal", Look = "Stage3", Scale = 1 },
	{ Name = "Briquette Press", OreName = "Briquette", Look = "Stage4", Scale = 1 },
} :: { OreStage }

assert(#Config.Stations == Config.Upgrades.wash.MaxLevel, "Станций должно быть столько же, сколько уровней wash")
Config.Upgrades.wash.LevelNames = {}
for i, st in Config.Stations do
	(Config.Upgrades.wash.LevelNames :: { string })[i] = st.Name
end

-- Раздел 3: Хрущёвка, фиксированные цены этапов при R = 0
Config.House = {
	-- 3.1 разделён на две линейки (решение от 2026-12-04), итого те же $51 950:
	-- Забор: дерево → металл (прутья режут ножницами) → бетон (только взлом калитки) → лазеры
	Fence = { 40, 510, 4750, 32000 }, -- итого $37 300
	-- Охрана: ворота с амбарным замком
	Guard = { 150 },
	-- Оружие вместо пса и бабки-консьержа (решение от 2026-12-15): бита → качерга, цены те же
	Weapon = { 1500, 13000 }, -- вместе с Guard $14 650
	Cosmetic = { 25, 120, 370, 1100, 3200, 8800, 23000, 42500 }, -- 3.2, итого $79 115
} :: { [string]: { number } }

-- Кнопки защиты двора (блок C): цены уровней — из Config.House, синие кнопки
Config.Upgrades.fence = {
	Name = "Yard Fence",
	BaseCost = Config.House.Fence[1],
	Growth = 1,
	MaxLevel = 4,
	Prices = Config.House.Fence,
	LevelNames = { "Wooden Fence", "Metal Fence", "Concrete Wall", "Laser Wall" },
	Category = "Defense",
}
-- Охрана: ворота на въезд
Config.Upgrades.guard = {
	Name = "Yard Guard",
	BaseCost = Config.House.Guard[1],
	Growth = 1,
	MaxLevel = 1,
	Prices = Config.House.Guard,
	LevelNames = { "Padlocked Gate" },
	Category = "Defense",
}
-- Оружие: метла есть у всех, бита и качерга покупаются (бита остаётся и после покупки качерги)
Config.Upgrades.weapon = {
	Name = "Weapons",
	BaseCost = Config.House.Weapon[1],
	Growth = 1,
	MaxLevel = 2,
	Prices = Config.House.Weapon,
	LevelNames = { "Wooden Bat", "Fire Poker" },
	Category = "Defense",
}

-- Забор двора (блок C): как его ломают и чинят. Цены уровней — Config.House.Fence.
--   1 дерево: вор выламывает секцию (держать E) или машина пробивает с разгона — пролом, машина проедет;
--   2 металл: вор режет дыру ножницами (стоять на месте) — пешком пролезть, машина не проедет;
--   3 бетон: не ломается, только взлом калитки;
--   4 лазеры: чужак во дворе (не через взломанную калитку) улетает на площадь у кучи; взлом дольше, хозяину тревога.
Config.Fence = {
	BreakHold = 2.5, -- секунд держать E, чтобы выломать деревянную секцию
	CutHold = 5, -- секунд резать металлическую секцию ножницами, не сходя с места
	CutRange = 6, -- studs от игрока до секции, чтобы начать резать
	CutMoveLimit = 2, -- сдвинулся дальше, чем на столько studs, — резка сорвалась
	PickHold = 8, -- секунд взлома калитки (уровни 1–3)
	LaserPickHold = 15, -- секунд взлома калитки у лазерного забора
	PickOpenTime = 10, -- секунд калитка стоит открытой после взлома
	CarBreakSpeed = 12, -- studs/s: машина быстрее этого пробивает деревянную секцию
	RepairTime = 60, -- через столько секунд пролом / дыра чинится сам
	RepairCostShare = 0.25, -- починить сразу: доля цены текущего уровня забора за секцию (× 10^R)
	GuardGateRange = 16, -- studs от машины хозяина (он за рулём) до ворот, чтобы ворота открылись
}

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
	WashPerLevel = 0.1875, -- Обогащение: +18.75% к цене пачки за каждую из 4 станций (итог ×1.75)
	HopperPerLevel = 0.05, -- Приёмный бункер: +5% шанс двойной оплаты куска за уровень
}

-- Ритм-кликер: такт, зелёная зона, комбо
Config.Rhythm = {
	BeatInterval = 1.0, -- секунд между тактами в начале серии (экономика считала 1 удар/с)
	Accel = 0.965, -- каждый следующий такт серии короче на 3.5 % …
	MinInterval = 0.5, -- … но не короче 0.5 с (≈ 20-й такт)
	MissSlowSteps = 5, -- удар мимо: темп откатывается на 5 тактов ускорения назад
	-- Руда за удар × (интервал / BeatInterval): на быстром темпе доход в секунду тот же.
	BaseWindow = 0.15, -- зелёная зона: ± секунд от такта (на быстром темпе сужается пропорционально такту)
	WindowPerMetro = 0.03, -- Метроном расширяет зону: ±0.15 → ±0.30 на 5-м уровне
	ComboStep = 0.5, -- удар в такт: комбо +0.5
	CapBase = 3, -- кап комбо ×3 …
	CapPerMetro = 0.6, -- … +0.6 за уровень Метронома (до ×6)
	MissPenalty = 1.0, -- удар мимо такта: комбо −1.0 (плавно, не сброс)
	IdleDecayPerBeat = 0.5, -- каждый такт без удара: комбо −0.5
	SeriesResetBeats = 3, -- столько тактов без удара — серия начинается заново (с медленного темпа)
}

-- Разгон ленты (рычаг)
Config.Overdrive = {
	MaxSeconds = 600, -- максимальный запас разгона: 10 минут
	FullChargeTime = 60, -- секунд кликов для полного заряда (без Маховика)
	MaxClicksPerSecond = 5, -- сервер принимает не больше 5 кликов/с по рычагу
	FlywheelPerLevel = 0.1, -- Маховик: +10% заряда за клик за уровень (60 с → 40 с)
	LeverMaxDistance = 12, -- с какого расстояния можно крутить рычаг, studs
}

-- Кража с ленты и переноска (план 3B, блок B)
Config.Theft = {
	StealHold = 0.6, -- секунд держать E, чтобы снять пачку (и поднять упавшую)
	StealDistance = 10, -- studs до пачки
	CarrySpeedMult = 0.6, -- вор с пачкой идёт медленнее
	CarryTimeout = 60, -- не донёс за столько секунд — деньги хозяину
	DepositDistance = 12, -- studs до своего приёмника
	StunAfterHit = 2, -- секунд после удара нельзя брать руду
	DropLifetime = 30, -- столько лежит выбитая пачка, потом деньги хозяину
	-- Доход от кражи считается от базового дохода вора, а не от цены пачки хозяина (решение 2026-12-11):
	-- иначе друг с перерождениями (цена руды ×10 за каждое) мог «дать украсть» себе огромную сумму.
	-- См. Config.BaseIncome, Config.StolenPackPayout, Config.StolenCarOreCap.
	PackLootCapSeconds = 5, -- одна краденая пачка — не больше 5 с базового дохода вора
	CarLootCapSeconds = 30, -- угнанная машина — не больше 30 с пропускной способности ленты вора (руда)
	-- Угон гружёной машины (B8)
	StolenCarSpeedMult = 0.5, -- угнанная машина едет медленнее (и античит считает по этой скорости)
	RecallDelay = 10, -- секунд от вызова в гараж до возврата угнанной машины
	CarTheftTimeout = 90, -- не довёз до своей LoadingZone за столько секунд — машина возвращается хозяину
}

-- Оружие (блок D, решение от 2026-12-15). Ключ — имя инструмента и модели в ServerStorage.Tools.
Config.Weapons = {
	Broom = {
		ToolTip = "Broom: light damage, stuns",
		Level = 0,
		Damage = 15,
		Windup = 0.25,
		Range = 7,
		Angle = 120,
		Cooldown = 0.8,
		Stun = 1.5,
	},
	Bat = {
		ToolTip = "Bat: hold to charge, sends them flying",
		Level = 1,
		Damage = 25,
		DamageFull = 50,
		Windup = 0.35,
		WindupFull = 1.1,
		Range = 7.5,
		Angle = 110,
		Cooldown = 1.4,
		Slow = 0.8,
		Stun = 1.1, -- столько цель летит и лежит
		Knock = 40,
		KnockFull = 70,
	},
	Poker = {
		ToolTip = "Fire Poker: one hit, slow swing",
		Level = 2,
		Damage = 100,
		Lethal = true,
		Windup = 1.3,
		Range = 8,
		Angle = 70,
		Cooldown = 2.5,
		Slow = 0.5,
	},
} :: { [string]: Weapon }
Config.WeaponOrder = { "Broom", "Bat", "Poker" } -- порядок в инвентаре

Config.Combat = {
	SpawnProtection = 5, -- секунд защиты после появления (напал сам — кончилась)
	StunImmunity = 3, -- секунд после оглушения нельзя оглушить снова (урон проходит)
	SwingTime = 0.12, -- секунд от отпущенного клика до удара (сам взмах)
	MaxChargeHold = 1.5, -- столько можно держать накопленный удар, потом бьёт сам
	MaxHeight = 6, -- studs по высоте, дальше не достать
	KnockUp = 35, -- скорость отброса вверх, studs/s
	KnockTime = 0.15, -- секунд разгоняем цель, дальше летит сама
	-- Уклонение: рывок, во время которого удар не попадает
	DodgeTime = 0.4, -- секунд неуязвимости
	DodgeDash = 0.22, -- секунд рывка
	DodgeSpeed = 60, -- studs/s в рывке (≈ 13 studs)
	DodgeCooldown = 2,
	DodgeCooldownCarry = 5, -- с рудой реже: иначе рывками краденое носят быстрее, чем пешком
}

Config.CombatSound = {
	Swing = "rbxassetid://9120972321", -- Wood Whoosh (Pro Sound Effects)
	Hit = "rbxassetid://9113500863", -- Body Hit (Pro Sound Effects)
	PokerHit = "rbxassetid://9113500744",
	Volume = 0.8,
}

-- Антиугонные столбы (B9): ряд столбов поперёк каждого выезда со двора (детали в папке участка Exits,
-- проломы забора блок C тоже кладёт туда). Подняты, пока машиной хозяина управляет угонщик.
Config.Bollards = {
	MaxStep = 6, -- studs между центрами соседних столбов, не больше (машина ≈ 9 в ширину не пролезет)
	Diameter = 1.2,
	Height = 4, -- над землёй в поднятом виде
	RiseTime = 0.6, -- секунд на подъём / опускание
}

-- Кнопки на экране игрока (HudService)
Config.Hud = {
	HomeCooldown = 60, -- секунд между телепортами домой: иначе Home + Car отменяют обратную дорогу от кучи
	CarCooldown = 20, -- секунд между вызовами машины с экрана (угнанную можно вызвать сразу)
}

-- Звук покупки апгрейда. Покупка в пределах StreakWindow секунд после прошлой продолжает серию:
-- каждый следующий звук громче и выше, после паузы серия начинается заново.
Config.BuySound = {
	Asset = "rbxassetid://90531793028786", -- «Cash Register (Kaching)», Creator Store
	StreakWindow = 3, -- секунд от прошлой покупки, чтобы серия продолжилась
	BaseVolume = 0.7, -- громкость первой покупки серии
	VolumeStep = 0.3, -- +громкость за каждую следующую покупку серии
	MaxVolume = 2.2, -- потолок громкости (AudioPlayer.Volume до 3)
	SpeedStep = 0.07, -- +скорость (и высота) звука за каждую следующую покупку
	MaxSpeed = 1.4, -- потолок скорости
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
	if u.Prices then
		return u.Prices[nextLevel] * Config.RebirthMult ^ rebirths
	end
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

-- Вид руды на стадии stage (0 — сырая, N — после N-й станции)
function Config.OreStageOf(stage: number): OreStage
	return Config.Stations[stage] or Config.RawOre
end

-- Деньги для UI: 12345.6 → "12,345" (как на табличках)
function Config.FormatMoney(n: number): string
	local s = tostring(math.floor(n))
	local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (formatted:gsub("^,", ""):gsub("^%-,", "-"))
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

-- Базовый доход игрока, $/с: пропускная способность его ленты без разгона × его цена руды.
-- Зависит только от купленных уровней и перерождений, поэтому его нельзя «накрутить» на время кражи.
function Config.BaseIncome(beltLevel: number, widthLevel: number, rebirths: number): number
	return Config.BeltCap(beltLevel, widthLevel, false) * Config.OreValue(rebirths)
end

-- Сколько получает вор за сданную чужую пачку: руда пачки по цене руды ВОРА со стадией обогащения,
-- но не больше Theft.PackLootCapSeconds секунд его базового дохода.
-- ore и stage — с пачки (число руды от перерождений не зависит), уровни и перерождения — вора.
function Config.StolenPackPayout(ore: number, stage: number, beltLevel: number, widthLevel: number, rebirths: number): number
	local worth = Config.PackValue(ore * Config.OreValue(rebirths), stage)
	local cap = Config.BaseIncome(beltLevel, widthLevel, rebirths) * Config.Theft.PackLootCapSeconds
	return math.min(worth, cap)
end

-- Сколько руды из угнанной машины может забрать вор (ещё ограничено свободным местом в его бункере).
-- Руда в бункере вора продаётся по его цене, поэтому перерождения хозяина машины не влияют.
function Config.StolenCarOreCap(beltLevel: number, widthLevel: number): number
	return math.floor(Config.BeltCap(beltLevel, widthLevel, false) * Config.Theft.CarLootCapSeconds)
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
