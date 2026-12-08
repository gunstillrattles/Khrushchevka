--!strict
-- BeltFx: лента «бежит» (только визуал). На верхней грани каждого сегмента — полосы
-- тёмный → светлый → тёмный, они едут со скоростью ленты; на разгоне (атрибут участка
-- OverdriveSeconds > 0) вдвое быстрее. Лента работает всегда, полосы не останавливаются.
-- Канва SurfaceGui на грани Top: ось X идёт вдоль сегмента от заднего торца к переднему (LookVector).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage.Shared.EconomyConfig)

local PERIOD = 4 -- studs на одну полосу (тёмная + светлая)
local PIXELS_PER_STUD = 12
local ANIMATE_DISTANCE = 260 -- дальше этого от камеры полосы не двигаем
local DARK = Color3.fromRGB(16, 16, 18)
local LIGHT = Color3.fromRGB(100, 100, 108)

type Belt = { Segment: BasePart, Plot: Instance?, Stripes: { Frame }, Offset: number }

local belts: { [BasePart]: Belt } = {}

local function makeStripes(seg: BasePart): { Frame }
	local gui = Instance.new("SurfaceGui")
	gui.Name = "BeltStripes"
	gui.Face = Enum.NormalId.Top
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = PIXELS_PER_STUD
	gui.LightInfluence = 1

	local clip = Instance.new("Frame")
	clip.Size = UDim2.fromScale(1, 1)
	clip.BackgroundColor3 = DARK
	clip.BorderSizePixel = 0
	clip.ClipsDescendants = true
	clip.Parent = gui

	local gradient = ColorSequence.new({
		ColorSequenceKeypoint.new(0, DARK),
		ColorSequenceKeypoint.new(0.5, LIGHT),
		ColorSequenceKeypoint.new(1, DARK),
	})
	local stripes = {}
	local count = math.ceil(seg.Size.Z / PERIOD) + 1
	for i = 1, count do
		local f = Instance.new("Frame")
		f.Size = UDim2.new(0, PERIOD * PIXELS_PER_STUD, 1, 0)
		f.BackgroundColor3 = Color3.new(1, 1, 1)
		f.BorderSizePixel = 0
		local g = Instance.new("UIGradient")
		g.Color = gradient
		g.Parent = f
		f.Parent = clip
		table.insert(stripes, f)
	end
	gui.Parent = seg
	return stripes
end

local function track(seg: BasePart)
	if belts[seg] then
		return
	end
	local belt = seg.Parent and seg.Parent.Parent
	belts[seg] = {
		Segment = seg,
		Plot = belt and belt.Parent,
		Stripes = makeStripes(seg),
		Offset = 0,
	}
	seg.AncestryChanged:Connect(function(_, parent)
		if not parent then
			belts[seg] = nil
		end
	end)
end

local BeltFx = {}

function BeltFx.Start()
	local plots = Workspace:WaitForChild("Plots")
	local function onAdded(d: Instance)
		-- сегмент ленты: BasePart в Plots.<участок>.Belt.Segments
		local parent = d.Parent
		if d:IsA("BasePart") and parent and parent.Name == "Segments" and parent.Parent and parent.Parent.Name == "Belt" then
			track(d)
		end
	end
	plots.DescendantAdded:Connect(onAdded)
	for _, d in plots:GetDescendants() do
		onAdded(d)
	end

	RunService.RenderStepped:Connect(function(dt: number)
		local camera = Workspace.CurrentCamera
		local camPos = if camera then camera.CFrame.Position else Vector3.zero
		for seg, b in belts do
			local overdrive = b.Plot ~= nil and ((b.Plot:GetAttribute("OverdriveSeconds") or 0) :: number) > 0
			local speed = Config.Tech.BeltSpeed * (if overdrive then Config.Formula.OverdriveMult else 1)
			b.Offset = (b.Offset + speed * dt) % PERIOD
			if (seg.Position - camPos).Magnitude - seg.Size.Z / 2 > ANIMATE_DISTANCE then
				continue
			end
			-- полосы сдвигаются к переднему торцу (рост X канвы)
			for i, f in b.Stripes do
				f.Position = UDim2.fromOffset(((i - 2) * PERIOD + b.Offset) * PIXELS_PER_STUD, 0)
			end
		end
	end)
end

return BeltFx
