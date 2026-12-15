--!strict
-- SpeedService: скорость и прыжок персонажа. На скорость одновременно влияют переноска руды, замах оружием
-- и оглушение. Каждая причина ставит свой множитель под своим ключом, итог — их произведение,
-- поэтому причины не затирают друг друга и могут кончаться в любом порядке.
-- WalkSpeed персонажей меняем только здесь.

local StarterPlayer = game:GetService("StarterPlayer")

local SpeedService = {}

local factors: { [Humanoid]: { [string]: number } } = {}

-- mult = nil — причина закончилась. При множителе 0 персонаж не может и прыгать.
function SpeedService.Set(humanoid: Humanoid, key: string, mult: number?)
	local list = factors[humanoid]
	if not list then
		if mult == nil then
			return
		end
		list = {}
		factors[humanoid] = list
		humanoid.Destroying:Once(function()
			factors[humanoid] = nil
		end)
	end
	list[key] = mult :: number

	local total = 1
	for _, m in list do
		total *= m
	end
	humanoid.WalkSpeed = StarterPlayer.CharacterWalkSpeed * total
	humanoid.JumpPower = if total > 0 then StarterPlayer.CharacterJumpPower else 0
	humanoid.JumpHeight = if total > 0 then StarterPlayer.CharacterJumpHeight else 0
end

return SpeedService
