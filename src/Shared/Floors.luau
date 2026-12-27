--!strict
-- Which floor of which building something is on. The server uses it to decide
-- who can be shot, and the client to decide what is visible, so both agree.
-- Buildings are models tagged "FloorBuilding", made by
-- ServerStorage.BuildingBuilder. Everything outside them counts as floor 1.
local CollectionService = game:GetService("CollectionService")

local TAG = "FloorBuilding"
local ON_STAIRS = 1 -- studs above a floor from which you are on the stairs
local NEXT_FLOOR = 2 -- this close below the next floor, you see that one
local STEP = 2.5 -- points of a way may be this far above or below their floor

export type Place = {
	building: Model?,
	floor: number, -- the floor whoever stands here sees
	low: number, -- the floors this place can be seen from: two on the stairs
	high: number,
}

local Floors = {}

function Floors.getBuildings(): { Model }
	return CollectionService:GetTagged(TAG) :: any
end

-- The building an instance is part of.
function Floors.getBuildingOf(instance: Instance?): Model?
	while instance and instance ~= workspace do
		if instance:HasTag(TAG) then
			return instance :: Model
		end
		instance = instance.Parent
	end
	return nil
end

-- Where a character or zombie touches the ground.
function Floors.getFeet(model: Model): Vector3?
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or not root then
		return nil
	end
	return root.Position - Vector3.new(0, root.Size.Y / 2 + humanoid.HipHeight, 0)
end

local function getShape(building: Model): (number, number, Vector2)
	return building:GetAttribute("Floors") :: any,
		building:GetAttribute("FloorHeight") :: any,
		building:GetAttribute("HalfSize") :: any
end

function Floors.locate(feet: Vector3): Place
	for _, building in Floors.getBuildings() do
		local count, height, half = getShape(building)
		local at = building:GetPivot():PointToObjectSpace(feet)
		if math.abs(at.X) < half.X and math.abs(at.Z) < half.Y and at.Y > -3 and at.Y < count * height then
			-- Half a stud of tolerance, because feet are never exactly on the floor.
			local floor = math.clamp(math.floor((at.Y + 0.5) / height) + 1, 1, count)
			local above = at.Y - (floor - 1) * height
			if floor == count or above < ON_STAIRS then
				return { building = building, floor = floor, low = floor, high = floor }
			end
			return {
				building = building,
				floor = if above > height - NEXT_FLOOR then floor + 1 else floor,
				low = floor,
				high = floor + 1,
			}
		end
	end
	return { floor = 1, low = 1, high = 1 }
end

-- True if somebody at one place and something at the other are on the same
-- floor. The stairs belong to both floors they join. From a higher floor, the
-- ground outside is another floor.
function Floors.isSameFloor(viewer: Place, other: Place): boolean
	if viewer.building ~= other.building then
		return viewer.floor == 1 and other.low == 1
	end
	return viewer.floor >= other.low and viewer.floor <= other.high
end

-- The height of the floor somebody at this place walks on.
function Floors.getFloorY(place: Place): number?
	local building = place.building
	if not building then
		return nil
	end
	local _, height = getShape(building)
	return building:GetPivot().Y + (place.floor - 1) * height
end

-- Where somebody inside a building arrives when it takes the stairs to a floor,
-- or nil if it is already there.
function Floors.getLanding(place: Place, floor: number): Vector3?
	local building = place.building
	if not building or (place.low == floor and place.high == floor) then
		return nil
	end
	local goesUp = floor > place.low
	local stairs = building:FindFirstChild(`Stairs{if goesUp then floor - 1 else floor}`)
	local position = stairs and stairs:GetAttribute(if goesUp then "Top" else "Bottom") :: Vector3?
	return if position then building:GetPivot():PointToWorldSpace(position) else nil
end

-- True if a way leads to another floor than the one it starts on. On the stairs,
-- both of their floors are fine.
function Floors.changesFloor(from: Place, points: { Vector3 }): boolean
	local building = from.building
	for _, point in points do
		if building then
			local _, height = getShape(building)
			local y = point.Y - building:GetPivot().Y
			if y < (from.low - 1) * height - STEP or y > (from.high - 1) * height + STEP then
				return true
			end
		else
			local other = Floors.locate(point).building
			if other and point.Y > other:GetPivot().Y + STEP then
				return true
			end
		end
	end
	return false
end

-- True for the steps between two floors.
function Floors.isStairs(instance: Instance): boolean
	return Floors.getBuildingOf(instance) ~= nil
		and instance.Parent ~= nil
		and string.match(instance.Parent.Name, "^Stairs%d+$") ~= nil
end

-- The walls and floors of every building, for checking if something stands
-- between two points.
function Floors.getSolids(): { Instance }
	local solids: { Instance } = {}
	for _, building in Floors.getBuildings() do
		for _, folder in building:GetChildren() do
			for _, name in { "Walls", "Slab" } do
				local solid = folder:FindFirstChild(name)
				if solid then
					table.insert(solids, solid)
				end
			end
		end
	end
	return solids
end

return Floors
