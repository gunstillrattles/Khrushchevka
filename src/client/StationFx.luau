--!strict
-- StationFx: вспышка частиц, когда пачка руды проходит станцию обогащения (только визуал).
-- Сервер меняет атрибут Stage у пачки (StationService), клиент по нему рисует эффект станции.
-- Со StreamingEnabled пачки приходят не сразу, поэтому ловим DescendantAdded.

local Debris = game:GetService("Debris")
local Workspace = game:GetService("Workspace")

local SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local SPARK = "rbxasset://textures/particles/sparkles_main.dds"

type Fx = {
	Texture: string,
	Color: Color3,
	Count: number,
	Size: number,
	Speed: NumberRange,
	Lifetime: NumberRange,
	Acceleration: Vector3,
	LightEmission: number,
}

-- Эффект станции по номеру стадии, которую получила пачка
local FX: { Fx } = {
	-- 1 дробилка: серая каменная пыль
	{ Texture = SMOKE, Color = Color3.fromRGB(150, 145, 140), Count = 14, Size = 0.9,
		Speed = NumberRange.new(3, 7), Lifetime = NumberRange.new(0.5, 0.9), Acceleration = Vector3.new(0, -4, 0), LightEmission = 0 },
	-- 2 грохот: мелкая тёмная пыль, сыплется вниз
	{ Texture = SMOKE, Color = Color3.fromRGB(80, 78, 75), Count = 10, Size = 0.6,
		Speed = NumberRange.new(2, 5), Lifetime = NumberRange.new(0.4, 0.7), Acceleration = Vector3.new(0, -12, 0), LightEmission = 0 },
	-- 3 мойка: брызги воды
	{ Texture = SPARK, Color = Color3.fromRGB(140, 200, 255), Count = 18, Size = 0.35,
		Speed = NumberRange.new(5, 9), Lifetime = NumberRange.new(0.4, 0.7), Acceleration = Vector3.new(0, -35, 0), LightEmission = 0.3 },
	-- 4 сушилка: пар поднимается вверх
	{ Texture = SMOKE, Color = Color3.fromRGB(235, 235, 235), Count = 10, Size = 1.4,
		Speed = NumberRange.new(1, 3), Lifetime = NumberRange.new(1.0, 1.6), Acceleration = Vector3.new(0, 6, 0), LightEmission = 0 },
	-- 5 пресс: искры
	{ Texture = SPARK, Color = Color3.fromRGB(255, 170, 60), Count = 16, Size = 0.3,
		Speed = NumberRange.new(8, 14), Lifetime = NumberRange.new(0.3, 0.6), Acceleration = Vector3.new(0, -30, 0), LightEmission = 1 },
}

local function burst(position: Vector3, fx: Fx)
	-- Attachment в Terrain стоит в мировых координатах
	local att = Instance.new("Attachment")
	att.WorldPosition = position
	att.Parent = Workspace.Terrain

	local pe = Instance.new("ParticleEmitter")
	pe.Enabled = false
	pe.Texture = fx.Texture
	pe.Color = ColorSequence.new(fx.Color)
	pe.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, fx.Size),
		NumberSequenceKeypoint.new(1, fx.Size * 0.4),
	})
	pe.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(1, 1),
	})
	pe.Speed = fx.Speed
	pe.Lifetime = fx.Lifetime
	pe.SpreadAngle = Vector2.new(70, 70)
	pe.EmissionDirection = Enum.NormalId.Top
	pe.Acceleration = fx.Acceleration
	pe.LightEmission = fx.LightEmission
	pe.Parent = att
	pe:Emit(fx.Count)

	Debris:AddItem(att, fx.Lifetime.Max + 0.2)
end

local function watchPack(pack: BasePart)
	local conn = pack:GetAttributeChangedSignal("Stage"):Connect(function()
		local stage = pack:GetAttribute("Stage")
		local fx = if typeof(stage) == "number" then FX[stage] else nil
		if fx then
			burst(pack.Position, fx)
		end
	end)
	pack.AncestryChanged:Connect(function(_, parent)
		if not parent then
			conn:Disconnect()
		end
	end)
end

local StationFx = {}

function StationFx.Start()
	local plots = Workspace:WaitForChild("Plots")
	local function onAdded(d: Instance)
		if d.Name == "OrePack" and d:IsA("BasePart") then
			watchPack(d)
		end
	end
	plots.DescendantAdded:Connect(onAdded)
	for _, d in plots:GetDescendants() do
		onAdded(d)
	end
end

return StationFx
