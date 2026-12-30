--!strict
-- Which floor of which building something is on. The server uses it to decide
-- who can be shot, and the client to decide what is visible, so both agree.
-- Buildings are models tagged "FloorBuilding", made by
-- ServerStorage.BuildingBuilder. Everything outside them counts as floor 1. The
-- wagons of the train (ServerStorage.TrainBuilder) are buildings with one floor
-- that is higher than the ground.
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

-- Buildings never move, so what is known about them is kept. Only the wagons of
-- the train do; mover is the part that says where one is now. entry is how far
-- below floor 1 the way in may begin.
type Shape = {
	building: Model,
	count: number,
	height: number,
	half: Vector2,
	pivot: CFrame,
	mover: BasePart?,
	entry: number,
}
local shapes: { [Model]: Shape }? = nil
local solids: { Instance }? = nil
local solidsAt = 0
local SOLIDS_TIME = 2 -- seconds; on a client, parts may arrive late

local function forget()
	shapes = nil
	solids = nil
end
CollectionService:GetInstanceAddedSignal(TAG):Connect(forget)
CollectionService:GetInstanceRemovedSignal(TAG):Connect(forget)

local function getShapes(): { [Model]: Shape }
	local known = shapes
	if not known then
		known = {} :: { [Model]: Shape }
		for _, building in CollectionService:GetTagged(TAG) do
			local count = building:GetAttribute("Floors")
			if count and building:IsDescendantOf(workspace) then
				known[building] = {
					building = building,
					count = count,
					height = building:GetAttribute("FloorHeight"),
					half = building:GetAttribute("HalfSize"),
					pivot = building:GetPivot(),
					mover = if building:GetAttribute("Wagon") then building.PrimaryPart else nil,
					entry = building:GetAttribute("EntryDrop") or STEP,
				}
			end
		end
		shapes = known
	end
	return known :: { [Model]: Shape }
end

local function getPivot(shape: Shape): CFrame
	return if shape.mover then shape.mover.CFrame else shape.pivot
end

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

function Floors.locate(feet: Vector3): Place
	for building, shape in getShapes() do
		local count, height, half = shape.count, shape.height, shape.half
		local at = getPivot(shape):PointToObjectSpace(feet)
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
	local shape = place.building and getShapes()[place.building]
	return if shape then getPivot(shape).Y + (place.floor - 1) * shape.height else nil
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
	local shape = from.building and getShapes()[from.building]
	for _, point in points do
		if shape then
			local height = shape.height
			local y = point.Y - getPivot(shape).Y
			if y < (from.low - 1) * height - (if from.low == 1 then shape.entry else STEP) or y > (from.high - 1) * height + STEP then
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

-- True for a wagon of the train.
function Floors.isWagon(building: Model?): boolean
	return building ~= nil and building:GetAttribute("Wagon") == true
end

-- Where somebody outside gets on after a click on a part of the train: the place
-- in the middle of that wagon that is nearest to the click. Nil for everything
-- else, and for the floors and steps, which can be walked to as they are.
function Floors.getBoarding(feet: Vector3, clicked: Instance, point: Vector3): Vector3?
	local wagon = Floors.getBuildingOf(clicked)
	if not wagon or not Floors.isWagon(wagon) or Floors.isWagon(Floors.locate(feet).building) then
		return nil
	elseif clicked.Name == "Ramp" or (clicked.Parent and clicked.Parent.Name == "Slab") then
		return nil
	end
	local from = wagon:GetAttribute("AisleFrom") :: Vector3
	local to = wagon:GetAttribute("AisleTo") :: Vector3
	local x = wagon:GetPivot():PointToObjectSpace(point).X
	return wagon:GetPivot() * from:Lerp(to, math.clamp((x - from.X) / (to.X - from.X), 0, 1))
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
	local known = solids
	if not known or os.clock() - solidsAt > SOLIDS_TIME then
		known = {} :: { Instance }
		for _, building in Floors.getBuildings() do
			for _, folder in building:GetChildren() do
				for _, name in { "Walls", "Slab" } do
					local solid = folder:FindFirstChild(name)
					if solid then
						table.insert(known :: { Instance }, solid)
					end
				end
			end
		end
		-- The doors of the train, and the copy of its walls (see Shared.Train)
		local railway = workspace:FindFirstChild("Railway")
		for _, solid in { workspace:FindFirstChild("TrainDoors"), railway and railway:FindFirstChild("Plan") } :: { any } do
			table.insert(known :: { Instance }, solid)
		end
		solids = known
		solidsAt = os.clock()
	end
	return table.clone(known :: { Instance }) -- others add to it
end

-- The walls of the player's house, which is not one of the buildings.
function Floors.getHouseWalls(): Instance?
	local map = workspace:FindFirstChild("TestMap")
	local house = map and map:FindFirstChild("House")
	return house and house:FindFirstChild("Walls")
end

return Floors
