--!strict
-- StationFx: анимация и звук станций обогащения на ленте (только визуал, сервер ничего не знает).
-- Детали в папке Spin крутятся вокруг своей длинной оси (атрибут SpinSpeed, рад/с) — вал дробилки.
-- Детали в папке Ram ходят вверх-вниз (атрибуты папки Stroke, Period) — сейчас не используется.
-- Пачка получила стадию N (атрибут Stage) → у станции N играет Sound «Hit» и вылетает клуб
-- ParticleEmitter «Puff» из её папки Fx (у пресса — удар металла и дым).
-- Вода у мойки, пар у печи и дым пресса — ParticleEmitter в самих моделях, код для них не нужен.
-- Со StreamingEnabled детали приходят не сразу, поэтому ловим DescendantAdded.

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Settings = require(script.Parent.Settings)

local ANIMATE_DISTANCE = 220 -- дальше этого от камеры станции не анимируем
local HIT_COOLDOWN = 0.35 -- не чаще одного удара за столько секунд на станцию
local PUFF_COUNT = 6

local lastHit: { [Instance]: number } = {}
local hitVolume: { [Sound]: number } = {} -- громкость из модели, до настройки Sound
-- Постоянные эффекты станций (вода, пар, дым), которые настройка Effects включает и выключает
local emitters: { [ParticleEmitter]: boolean } = {}

type Spinner = { Base: CFrame, Axis: Vector3, Speed: number }
type RamPart = { Base: CFrame, Folder: Instance }

local spinners: { [BasePart]: Spinner } = {}
local ramParts: { [BasePart]: RamPart } = {}

-- Самая длинная ось детали в её собственных координатах
local function longAxis(size: Vector3): Vector3
	if size.X >= size.Y and size.X >= size.Z then
		return Vector3.xAxis
	elseif size.Y >= size.Z then
		return Vector3.yAxis
	end
	return Vector3.zAxis
end

-- Высота поршня по фазе удара 0..1: медленно вверх, резко вниз, пауза внизу
local function ramLift(phase: number): number
	if phase < 0.65 then
		local t = phase / 0.65
		return t * t * (3 - 2 * t)
	elseif phase < 0.78 then
		return 1 - (phase - 0.65) / 0.13
	end
	return 0
end

local function track(part: BasePart)
	local parent = part.Parent
	if not parent then
		return
	end
	if parent.Name == "Spin" then
		local speed = part:GetAttribute("SpinSpeed")
		spinners[part] = {
			Base = part.CFrame,
			Axis = longAxis(part.Size),
			Speed = if typeof(speed) == "number" then speed else 3,
		}
	elseif parent.Name == "Ram" then
		ramParts[part] = { Base = part.CFrame, Folder = parent }
	else
		return
	end
	part.AncestryChanged:Connect(function(_, newParent)
		if not newParent then
			spinners[part] = nil
			ramParts[part] = nil
		end
	end)
end

-- Пачка прошла станцию: звук и клуб дыма у этой станции
local function onStage(pack: BasePart)
	local stage = pack:GetAttribute("Stage")
	local oreFolder = pack.Parent
	local plot = oreFolder and oreFolder.Parent
	local belt = plot and plot:FindFirstChild("Belt")
	local stations = belt and belt:FindFirstChild("Stations")
	local station = if stations and typeof(stage) == "number" then stations:FindFirstChild("Station" .. stage) else nil
	local fx = station and station:FindFirstChild("Fx")
	if not fx then
		return
	end
	local now = os.clock()
	if now - (lastHit[station] or 0) < HIT_COOLDOWN then
		return
	end
	lastHit[station] = now
	for _, d in fx:GetDescendants() do
		if d:IsA("Sound") and d.Name == "Hit" then
			local base = hitVolume[d]
			if not base then
				base = d.Volume
				hitVolume[d] = base
			end
			d.Volume = base * Settings.Volume
			d:Play()
		elseif d:IsA("ParticleEmitter") and d.Name == "Puff" and Settings.Effects then
			d:Emit(PUFF_COUNT)
		end
	end
end

local function watchPack(pack: BasePart)
	local conn = pack:GetAttributeChangedSignal("Stage"):Connect(function()
		onStage(pack)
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
		if d:IsA("ParticleEmitter") then
			if d.Enabled then -- Puff выключен в модели, его выпускает только onStage
				emitters[d] = true
				d.Enabled = Settings.Effects
				d.Destroying:Once(function()
					emitters[d] = nil
				end)
			end
			return
		elseif d:IsA("Sound") then
			d.Destroying:Once(function()
				hitVolume[d] = nil
			end)
			return
		end
		if d:IsA("BasePart") then
			if d.Name == "OrePack" then
				watchPack(d)
			else
				track(d)
			end
		elseif d:IsA("Model") and d.Name:match("^Station%d") then
			d.AncestryChanged:Connect(function(_, parent)
				if not parent then
					lastHit[d] = nil
				end
			end)
		end
	end
	plots.DescendantAdded:Connect(onAdded)
	Settings.OnChanged(function()
		for emitter in emitters do
			emitter.Enabled = Settings.Effects
		end
	end)
	for _, d in plots:GetDescendants() do
		onAdded(d)
	end

	RunService.RenderStepped:Connect(function()
		local camera = Workspace.CurrentCamera
		if not camera then
			return
		end
		local camPos = camera.CFrame.Position
		local now = os.clock()

		for part, s in spinners do
			if (part.Position - camPos).Magnitude < ANIMATE_DISTANCE then
				part.CFrame = s.Base * CFrame.fromAxisAngle(s.Axis, (now * s.Speed) % (2 * math.pi))
			end
		end

		for part, r in ramParts do
			if (r.Base.Position - camPos).Magnitude < ANIMATE_DISTANCE then
				local stroke = r.Folder:GetAttribute("Stroke")
				local period = r.Folder:GetAttribute("Period")
				local st = if typeof(stroke) == "number" then stroke else 0.9
				local pe = if typeof(period) == "number" and period > 0 then period else 1.2
				part.CFrame = r.Base + Vector3.yAxis * st * ramLift((now % pe) / pe)
			end
		end
	end)
end

return StationFx
