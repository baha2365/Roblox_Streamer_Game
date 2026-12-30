--!strict
-- Keeps the sun out of rooms whose roof isn't drawn. A part that is invisible
-- casts no shadow, so FloorView and WallCutaway ask for stand-ins here: parts that
-- nobody sees, but that still throw the shadow of the ceiling, of the walls that
-- are cut away and of a whole building that is faded. The player's house has no
-- roof at all and gets one of these for good. Only this player's view changes.
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Floors = require(Shared:WaitForChild("Floors"))
local Train = require(Shared:WaitForChild("Train"))

-- The trick: a clear part of this material can hardly be seen, but has a full
-- shadow. Any part above a transparency of about 0.72 has none. Seen from the
-- side, black and white leave thin streaks; this dark gray hardly does.
local MATERIAL = Enum.Material.ForceField
local TRANSPARENCY = 0.7
local COLOR = Color3.fromRGB(50, 54, 66)
local SLIM = 0.1 -- studs a stand-in is smaller than the real part, so they don't blink
local LEAST_WIDTH = 3 -- narrower parts of a roof are left out: each one may leave a streak
local INSET = 0.3 -- the same for a whole floor, which is inside its walls

-- The house (see Shared.House.HouseRenderer)
local HOUSE_WALL_HEIGHT = 10
local HOUSE_ROOF = 1 -- studs thick

local UPPER_TAG = "WallUpper"

-- A stand-in of a building is there while the floor below it is drawn, while the
-- building is faded, or both. Inside there is no more than the ceiling, because
-- tall ones are seen as streaks from above.
type StandIn = { part: BasePart, ceilingOf: number?, whenFaded: boolean }

local SunBlocker = {}

local folder = Instance.new("Folder")
folder.Name = "SunBlockers"
folder.Parent = workspace

local buildings: { [Model]: { StandIn } } = {}
local walls: { [Instance]: { BasePart } } = {}
local riding: { [BasePart]: CFrame } = {} -- those on the train, and their place on it
local trainFrame: CFrame? = nil

local function dress(part: BasePart)
	part.Material = MATERIAL
	part.Color = COLOR
	part.Transparency = TRANSPARENCY
	part.LocalTransparencyModifier = 0
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = true
end

local function castsShadow(part: Instance): boolean
	return part:IsA("BasePart") and not part:HasTag("NoShadow")
end

-- The parts of a roof that cover the building, without edges, chimneys and so on.
local function isCover(part: Instance): boolean
	if not castsShadow(part) or part.Name == "Finish" or part.Name == "Gable" then
		return false
	end
	local size = (part :: BasePart).Size
	local least = math.min(size.X, size.Y, size.Z)
	local most = math.max(size.X, size.Y, size.Z)
	return size.X + size.Y + size.Z - least - most >= LEAST_WIDTH
end

local function ride(part: BasePart)
	local root = Train.getRoot()
	if root then
		riding[part] = root.CFrame:ToObjectSpace(part.CFrame)
	end
end

local function slim(size: Vector3): Vector3
	return (size - Vector3.one * SLIM):Max(size / 2)
end

local function copy(part: BasePart): BasePart
	local new = part:Clone()
	new:ClearAllChildren()
	for _, tag in new:GetTags() do
		new:RemoveTag(tag)
	end
	new.Size = slim(part.Size)
	dress(new)
	return new
end

-- One box for all walls around a floor.
local function boxFloor(building: Model, group: Instance): BasePart?
	local pivot = building:GetPivot()
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for _, wall in group:GetChildren() do
		if wall:GetAttribute("Outward") then
			for _, part in wall:GetChildren() do
				if castsShadow(part) then
					local at = pivot:PointToObjectSpace((part :: BasePart).Position)
					low = low:Min(at - (part :: BasePart).Size / 2)
					high = high:Max(at + (part :: BasePart).Size / 2)
				end
			end
		end
	end
	if low.X >= high.X then
		return nil -- no walls
	end
	local box = Instance.new("Part")
	box.Name = "Floor"
	box.Size = high - low - Vector3.new(INSET, INSET / 2, INSET) * 2
	box.CFrame = pivot * CFrame.new((low + high) / 2)
	dress(box)
	return box
end

-- One plate for a whole ceiling, also over the hole of the stairs.
local function coverSlab(building: Model, slab: Instance): BasePart?
	local pivot = building:GetPivot()
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for _, part in slab:GetChildren() do
		if part:IsA("BasePart") and part.Name == "Concrete" then
			local at = pivot:PointToObjectSpace(part.Position)
			low = low:Min(at - part.Size / 2)
			high = high:Max(at + part.Size / 2)
		end
	end
	if low.X >= high.X then
		return nil
	end
	local plate = Instance.new("Part")
	plate.Name = "Ceiling"
	plate.Size = high - low
	plate.CFrame = pivot * CFrame.new((low + high) / 2)
	dress(plate)
	return plate
end

local function build(building: Model): { StandIn }
	local made: { StandIn } = {}
	local isWagon = Floors.isWagon(building)
	local count = building:GetAttribute("Floors") :: number
	local function add(part: BasePart?, ceilingOf: number?, whenFaded: boolean)
		if part then
			table.insert(made, { part = part, ceilingOf = ceilingOf, whenFaded = whenFaded })
			if isWagon then
				ride(part)
			end
		end
	end
	for _, child in building:GetChildren() do
		local floor = tonumber(string.match(child.Name, "^Floor(%d+)$"))
		if floor then
			local group, slab = child:FindFirstChild("Walls"), child:FindFirstChild("Slab")
			if group then
				add(boxFloor(building, group), nil, true)
			end
			if slab and floor > 1 then
				add(coverSlab(building, slab), floor - 1, false)
			end
		elseif child.Name == "Roof" then
			for _, part in child:GetChildren() do
				if isCover(part) then
					-- Under a pitched roof there is a flat one, which is enough inside.
					add(copy(part :: BasePart), if isWagon or part.Name == "Concrete" then count else nil, true)
				end
			end
		end
	end
	return made
end

-- Tells which floor of a building is drawn, or that it is faded. With neither,
-- all of it is drawn and throws its own shadow.
function SunBlocker.setBuilding(building: Model, drawn: number?, isFaded: boolean)
	local made = buildings[building]
	if not made then
		if not drawn and not isFaded then
			return
		end
		made = build(building)
		buildings[building] = made
	end
	for _, standIn in made do
		local isNeeded = if isFaded then standIn.whenFaded else drawn ~= nil and standIn.ceilingOf == drawn
		standIn.part.Parent = if isNeeded then folder else nil
	end
	trainFrame = nil
end

-- After parts of a building came or went.
function SunBlocker.forgetBuilding(building: Model)
	for _, standIn in buildings[building] or {} do
		riding[standIn.part] = nil
		standIn.part:Destroy()
	end
	buildings[building] = nil
end

-- Keeps a stand-in where the real part is, for the walls of the house, which can
-- be moved.
local function follow(new: BasePart, part: BasePart, place: () -> ())
	place()
	local connections = {
		part:GetPropertyChangedSignal("Size"):Connect(place),
		part:GetPropertyChangedSignal("CFrame"):Connect(place),
	}
	new.Destroying:Once(function()
		for _, connection in connections do
			connection:Disconnect()
		end
	end)
end

-- The upper part of an outer wall, while it is cut away.
function SunBlocker.setWall(wall: Instance, isCut: boolean)
	local made = walls[wall]
	if not made then
		if not isCut then
			return
		end
		made = {}
		local building = Floors.getBuildingOf(wall)
		for _, part in wall:GetChildren() do
			if castsShadow(part) and part:HasTag(UPPER_TAG) then
				local real = part :: BasePart
				local new = copy(real)
				table.insert(made, new)
				if Floors.isWagon(building) then
					ride(new)
				elseif not building then
					follow(new, real, function()
						new.Size = slim(real.Size)
						new.CFrame = real.CFrame
					end)
				end
			end
		end
		walls[wall] = made
	end
	for _, part in made do
		part.Parent = if isCut then folder else nil
	end
	trainFrame = nil
end

function SunBlocker.forgetWall(wall: Instance)
	for _, part in walls[wall] or {} do
		riding[part] = nil
		part:Destroy()
	end
	walls[wall] = nil
end

-- The train carries its stand-ins along.
local function moveRiding()
	local root = Train.getRoot()
	if not root or root.CFrame == trainFrame then
		return
	end
	trainFrame = root.CFrame
	local parts: { BasePart }, frames: { CFrame } = {}, {}
	for part, place in riding do
		if part.Parent then
			table.insert(parts, part)
			table.insert(frames, root.CFrame * place)
		end
	end
	if #parts > 0 then
		workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

-- A roof over every room of the house.
local function coverHouse()
	local floors = workspace:WaitForChild("TestMap"):WaitForChild("House"):WaitForChild("Floors")
	local roofs: { [Instance]: BasePart } = {}
	local function cover(floor: Instance)
		if not floor:IsA("BasePart") or roofs[floor] then
			return
		end
		local roof = Instance.new("Part")
		roof.Name = "HouseRoof"
		dress(roof)
		follow(roof, floor, function()
			roof.Size = Vector3.new(floor.Size.X, HOUSE_ROOF, floor.Size.Z)
			roof.CFrame = floor.CFrame * CFrame.new(0, (floor.Size.Y + HOUSE_ROOF) / 2 + HOUSE_WALL_HEIGHT + 0.05, 0)
		end)
		roof.Parent = folder
		roofs[floor] = roof
	end
	floors.ChildAdded:Connect(cover)
	floors.ChildRemoved:Connect(function(floor)
		if roofs[floor] then
			roofs[floor]:Destroy()
			roofs[floor] = nil
		end
	end)
	for _, floor in floors:GetChildren() do
		cover(floor)
	end
end

function SunBlocker.start()
	task.spawn(coverHouse)
	-- With the wheels (see TrainView)
	RunService:BindToRenderStep("SunBlocker", Enum.RenderPriority.Camera.Value + 5, moveRiding)
end

return SunBlocker
