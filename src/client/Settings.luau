--!strict
-- Settings: настройки этого клиента (окно рисует Hud). Живут до выхода из игры: DataStore ещё нет.
--   Volume  0..1 — общая громкость звуков игры (BuySound, удары станций)
--   Effects true/false — вода, пар и дым станций (StationFx)

local Settings = {
	Volume = 1,
	Effects = true,
}

local listeners: { () -> () } = {}

function Settings.OnChanged(fn: () -> ())
	table.insert(listeners, fn)
end

local function changed()
	for _, fn in listeners do
		fn()
	end
end

function Settings.SetVolume(volume: number)
	-- Шаг 0.1 копит ошибку дробей, поэтому округляем до десятых
	Settings.Volume = math.clamp(math.round(volume * 10) / 10, 0, 1)
	changed()
end

function Settings.SetEffects(on: boolean)
	Settings.Effects = on
	changed()
end

return Settings
