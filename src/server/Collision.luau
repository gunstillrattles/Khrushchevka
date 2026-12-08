--!strict
-- Collision: группы столкновений.
-- Руда не сталкивается ни с рудой, ни с игроками, ни со станциями на ленте (проезжает их насквозь).
-- Станции твёрдые для игроков.

local PhysicsService = game:GetService("PhysicsService")

local Collision = {}

Collision.ORE = "Ore"
Collision.PLAYERS = "Players"
Collision.STATION = "Station"

function Collision.Setup()
	PhysicsService:RegisterCollisionGroup(Collision.ORE)
	PhysicsService:RegisterCollisionGroup(Collision.PLAYERS)
	PhysicsService:RegisterCollisionGroup(Collision.STATION)
	PhysicsService:CollisionGroupSetCollidable(Collision.ORE, Collision.ORE, false)
	PhysicsService:CollisionGroupSetCollidable(Collision.ORE, Collision.PLAYERS, false)
	PhysicsService:CollisionGroupSetCollidable(Collision.ORE, Collision.STATION, false)
end

-- Все детали станции — в группу Station. Кроме Trigger: Touched срабатывает только
-- между группами, которые сталкиваются, поэтому Trigger остаётся в Default.
function Collision.SetStation(model: Instance)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.Name ~= "Trigger" then
			d.CollisionGroup = Collision.STATION
		end
	end
end

local function setGroup(inst: Instance)
	if inst:IsA("BasePart") then
		inst.CollisionGroup = Collision.PLAYERS
	end
end

-- Все детали персонажа игрока (в т.ч. появившиеся позже) — в группу Players
function Collision.WatchPlayer(player: Player)
	local function onCharacter(character: Model)
		for _, d in character:GetDescendants() do
			setGroup(d)
		end
		character.DescendantAdded:Connect(setGroup)
	end
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		onCharacter(player.Character)
	end
end

return Collision
