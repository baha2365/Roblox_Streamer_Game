--!strict
-- What a character works on with both hands: the tree it cuts, the wood it picks up
-- or the tender it fills. It turns to that (see Client.Shooting). It is kept in the
-- WorkTarget value in the character, so the server and all clients know it.
local Weapons = require(script.Parent.GameConfig).Weapons

local NAME = "WorkTarget"

local Work = {}

function Work.getTarget(character: Instance): PVInstance?
	local value = character:FindFirstChild(NAME) :: ObjectValue?
	return if value then value.Value :: PVInstance? else nil
end

-- The zombie the character aims at, if that is a reason to stop working. One that
-- sleeps outside the reach of the weapon in the hand isn't.
function Work.getEnemy(character: Instance): Model?
	local aim = character:FindFirstChild("AimTarget") :: ObjectValue?
	local zombie = aim and aim.Value :: Model?
	local tool = character:FindFirstChildOfClass("Tool")
	local weapon = tool and Weapons[tool.Name]
	if zombie and weapon and zombie:GetAttribute("Asleep") then
		local offset = zombie:GetPivot().Position - (character :: Model):GetPivot().Position
		return if (offset * Vector3.new(1, 0, 1)).Magnitude <= weapon.Range then zombie else nil
	end
	return zombie
end

-- Server only.
function Work.setTarget(character: Instance, target: PVInstance?)
	local value = character:FindFirstChild(NAME) :: ObjectValue?
	if not value then
		local new = Instance.new("ObjectValue")
		new.Name = NAME
		new.Parent = character
		value = new
	end
	(value :: ObjectValue).Value = target
end

return Work
