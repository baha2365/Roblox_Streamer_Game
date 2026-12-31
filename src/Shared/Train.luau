--!strict
-- Where the train is, for scripts that remember places. The train drives along
-- X and never turns, so everything on board is where it was at the station plus
-- one shift. ServerScriptService.Server.TrainService drives it.
--
-- Ways on board are looked for in the "plan": an invisible copy of the floors,
-- walls and furniture of the wagons that stands far beside the railway and never
-- moves. Around the train itself the ways would be old before they are found.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Floors = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Floors"))

local Train = {}

local model: Model? = nil
local root: BasePart? = nil

function Train.getModel(): Model?
	if not model or not model.Parent then
		local railway = workspace:FindFirstChild("Railway")
		model = railway and railway:FindFirstChild("Train") :: Model?
		root = nil
	end
	return model
end

function Train.getRoot(): BasePart?
	if not root or not root.Parent then
		local train = Train.getModel()
		root = train and train:FindFirstChild("Root") :: BasePart?
	end
	return root
end

-- How far the train is from its place at the station.
function Train.getShift(): Vector3
	local part = Train.getRoot()
	if not part then
		return Vector3.zero
	end
	return Vector3.new(part.Position.X - (part:GetAttribute("Home") :: Vector3).X, 0, 0)
end

-- Studs per second; below zero backwards.
function Train.getSpeed(): number
	local train = Train.getModel()
	return if train then (train:GetAttribute("Speed") or 0) :: number else 0
end

function Train.isMoving(): boolean
	return Train.getSpeed() ~= 0
end

function Train.isAboard(point: Vector3): boolean
	return Floors.isWagon(Floors.locate(point).building)
end

-- From a place on board to the same place in the plan, and back.
local function getPlanOffset(): Vector3
	local part = Train.getRoot()
	return if part then (part:GetAttribute("Plan") :: Vector3) - Train.getShift() else Vector3.zero
end

function Train.toPlan(point: Vector3): Vector3
	return point + getPlanOffset()
end

function Train.fromPlan(point: Vector3): Vector3
	return point - getPlanOffset()
end

-- The solid part of every door. It is only in the way while the door is closed;
-- its attribute "Open" says so, "Leaves" is the model that everybody sees.
function Train.getDoors(): { BasePart }
	local folder = workspace:FindFirstChild("TrainDoors")
	return if folder then folder:GetChildren() :: any else {}
end

function Train.isAnyDoorOpen(): boolean
	for _, door in Train.getDoors() do
		if door:GetAttribute("Open") then
			return true
		end
	end
	return false
end

-- True for a place in the wagon where a survivor works, which no zombie can enter.
-- Its name is in the attribute SafeCar of the train (see Server.StoryService).
function Train.isInSafeCar(point: Vector3): boolean
	local train = Train.getModel()
	local name = train and train:GetAttribute("SafeCar")
	local building = if name then Floors.locate(point).building else nil
	return building ~= nil and building.Name == name and Floors.isWagon(building)
end

-- A place in a wagon, measured from the middle of its floor.
function Train.getPlace(wagon: string, place: string): Vector3?
	local train = Train.getModel()
	local car = train and train:FindFirstChild(wagon) :: Model?
	local at = car and car:GetAttribute(place) :: Vector3?
	return if car and at then car:GetPivot() * at else nil
end

return Train
