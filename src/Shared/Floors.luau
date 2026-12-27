--!strict
-- Which floor of which building something is on. The server uses it to decide
-- who can be shot, and the client to decide what is visible, so both agree.
-- Buildings are models tagged "FloorBuilding", made by
-- ServerStorage.BuildingBuilder. Everything outside them counts as floor 1.
local CollectionService = game:GetService("CollectionService")

local TAG = "FloorBuilding"
local ON_STAIRS = 1 -- studs above a floor from which you are on the stairs
local NEXT_FLOOR = 2 -- this close below the next floor, you see that one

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

-- The far end of stairs: up from the lower floor, down from the upper one.
local function getOtherEnd(building: Model, stairs: Instance, viewer: Place): Vector3?
	local index = tonumber(string.match(stairs.Name, "^Stairs(%d+)$"))
	if not index then
		return nil
	end
	local goesDown = viewer.building == building and viewer.floor > index
	local position = stairs:GetAttribute(if goesDown then "Bottom" else "Top") :: Vector3
	return building:GetPivot():PointToWorldSpace(position)
end

-- Where a click on an instance leads, if it is part of stairs.
function Floors.getOtherEndOf(instance: Instance, viewer: Place): Vector3?
	local building = Floors.getBuildingOf(instance)
	return if building and instance.Parent then getOtherEnd(building, instance.Parent, viewer) else nil
end

-- The same for a point halfway up some stairs.
function Floors.getOtherEndAt(point: Vector3, viewer: Place): Vector3?
	local place = Floors.locate(point)
	local building = place.building
	if not building or place.low == place.high then
		return nil
	end
	local stairs = building:FindFirstChild(`Stairs{place.low}`)
	return if stairs then getOtherEnd(building, stairs, viewer) else nil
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
