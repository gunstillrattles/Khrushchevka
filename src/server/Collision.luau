--!strict
-- Collision: группы столкновений. Руда не сталкивается ни с рудой, ни с игроками.

local PhysicsService = game:GetService("PhysicsService")

local Collision = {}

Collision.ORE = "Ore"
Collision.PLAYERS = "Players"

function Collision.Setup()
	PhysicsService:RegisterCollisionGroup(Collision.ORE)
	PhysicsService:RegisterCollisionGroup(Collision.PLAYERS)
	PhysicsService:CollisionGroupSetCollidable(Collision.ORE, Collision.ORE, false)
	PhysicsService:CollisionGroupSetCollidable(Collision.ORE, Collision.PLAYERS, false)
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
