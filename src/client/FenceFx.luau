--!strict
-- FenceFx: подсказки забора и калитки и полоса резки (только клиент; проверяет всё сервер, FenceService).
--  * Break boards / Pick the lock — только у чужого участка (Pick — снаружи двора, пока калитка закрыта);
--  * Repair и ворота на въезд — только хозяину;
--  * Open / Close у калитки участка — хозяину, тем, кто во дворе, и пока калитка открыта взломом.
-- Enabled подсказок меняет сервер (Repair включается только у пролома), поэтому прячем дистанцией 0,
-- а обычную дистанцию сервер пишет в атрибут подсказки ShowDistance.
-- Полоса резки ножницами — по атрибутам игрока CutEndsAt (время сервера) и CutTime.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer

local FenceFx = {}

local NAMES = { BreakPrompt = true, RepairPrompt = true, PickPrompt = true, GatePrompt = true, DrivewayPrompt = true }

local prompts: { [ProximityPrompt]: boolean } = {} -- обычная таблица (слабая теряет записи, см. TheftFx)
local watchedGates: { [Instance]: boolean } = {}

local function plotOf(inst: Instance): Instance?
	local plots = workspace:FindFirstChild("Plots")
	local node: Instance? = inst
	while node and node.Parent ~= plots do
		node = node.Parent
	end
	return node
end

local function shouldShow(prompt: ProximityPrompt): boolean
	local plot = plotOf(prompt)
	if not plot then
		return true -- калитка-образец вне участков
	end
	local mine = plot:GetAttribute("OwnerUserId") == player.UserId
	local inYard = player:GetAttribute("InYard") == plot.Name
	local gate = prompt:FindFirstAncestorWhichIsA("Model")
	local open = gate ~= nil and gate:GetAttribute("Open") == true
	local picked = gate ~= nil and typeof(gate:GetAttribute("PickedUntil")) == "number"
	local name = prompt.Name
	if name == "BreakPrompt" then
		return not mine
	elseif name == "RepairPrompt" or name == "DrivewayPrompt" then
		return mine
	elseif name == "PickPrompt" then
		return not mine and not inYard and not open
	elseif name == "GatePrompt" then
		return mine or inYard or picked
	end
	return true
end

local function apply(prompt: ProximityPrompt)
	local dist = prompt:GetAttribute("ShowDistance")
	prompt.MaxActivationDistance = if shouldShow(prompt) then (if typeof(dist) == "number" then dist else 8) else 0
end

local function refreshAll()
	for prompt in prompts do
		if prompt.Parent then
			apply(prompt)
		end
	end
end

local function watchGate(prompt: ProximityPrompt)
	local gate = prompt:FindFirstAncestorWhichIsA("Model")
	if not gate or watchedGates[gate] then
		return
	end
	watchedGates[gate] = true
	gate:GetAttributeChangedSignal("Open"):Connect(refreshAll)
	gate:GetAttributeChangedSignal("PickedUntil"):Connect(refreshAll)
	gate.Destroying:Once(function()
		watchedGates[gate] = nil
	end)
end

local function track(inst: Instance)
	if not (inst:IsA("ProximityPrompt") and NAMES[inst.Name]) or prompts[inst] then
		return
	end
	prompts[inst] = true
	inst.Destroying:Once(function()
		prompts[inst] = nil
	end)
	if inst.Name == "PickPrompt" or inst.Name == "GatePrompt" then
		watchGate(inst)
	end
	-- GateService пишет ShowDistance до того, как подсказка попадёт к клиенту; на всякий случай ждём атрибут
	inst:GetAttributeChangedSignal("ShowDistance"):Connect(function()
		apply(inst)
	end)
	apply(inst)
end

------------------------------------------------------------------------------------------
-- Полоса резки

local function makeCutBar(): (Frame, Frame)
	local gui = Instance.new("ScreenGui")
	gui.Name = "FenceGui"
	gui.ResetOnSpawn = false -- иначе пропадёт после респавна
	gui.Parent = player:WaitForChild("PlayerGui")

	local frame = Instance.new("Frame")
	frame.AnchorPoint = Vector2.new(0.5, 0)
	frame.Position = UDim2.fromScale(0.5, 0.62)
	frame.Size = UDim2.fromScale(0.25, 0.035)
	frame.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
	frame.BackgroundTransparency = 0.2
	frame.Visible = false
	frame.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.3, 0)
	corner.Parent = frame

	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = Color3.fromRGB(240, 190, 30)
	fill.Parent = frame
	local corner2 = corner:Clone()
	corner2.Parent = fill

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = Color3.fromRGB(255, 255, 255)
	label.TextStrokeTransparency = 0.4
	label.Text = "Cutting the fence... stand still"
	label.ZIndex = 2
	label.Parent = frame
	return frame, fill
end

function FenceFx.Start()
	local frame, fill = makeCutBar()
	RunService.RenderStepped:Connect(function()
		local endsAt = player:GetAttribute("CutEndsAt")
		local total = player:GetAttribute("CutTime")
		if typeof(endsAt) ~= "number" or typeof(total) ~= "number" or total <= 0 then
			frame.Visible = false
			return
		end
		local frac = math.clamp(1 - (endsAt - workspace:GetServerTimeNow()) / total, 0, 1)
		fill.Size = UDim2.fromScale(frac, 1)
		frame.Visible = true
	end)

	player:GetAttributeChangedSignal("InYard"):Connect(refreshAll)

	-- Подсказки приходят со стримингом в любой момент: ловим DescendantAdded
	for _, d in workspace:GetDescendants() do
		track(d)
	end
	workspace.DescendantAdded:Connect(track)

	local plots = workspace:WaitForChild("Plots")
	local function watchPlot(plot: Instance)
		plot:GetAttributeChangedSignal("OwnerUserId"):Connect(refreshAll)
	end
	for _, plot in plots:GetChildren() do
		watchPlot(plot)
	end
	plots.ChildAdded:Connect(watchPlot)
end

return FenceFx
