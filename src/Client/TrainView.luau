--!strict
-- Turns the moving parts of the train on this player's screen: the doors, the
-- wheels with their rods, the driver's lever and the door of the fire. Hides the
-- steps at the doors while it drives. The
-- server only says what is open and how fast it goes.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("GameConfig")).Train
local Train = require(Shared:WaitForChild("Train"))

local turnedAt = math.huge
local SEE_DISTANCE = 400 -- wheels farther away stand still
local LEVER_ANGLE = math.rad(17) -- for each step of the lever
local FIRE_ANGLE = math.rad(105)
local FIRE_TIME = 0.9 -- seconds the fire door stays open
local STEPS_TIME = 0.35 -- seconds in which the steps come and go

type Joint = { motor: Motor6D, rest: CFrame, part: BasePart }

local TrainView = {}

local function getJoint(part: Instance): Joint
	local motor = part:WaitForChild("Joint") :: Motor6D
	return { motor = motor, rest = motor.C0, part = part :: BasePart }
end

local function swing(joint: Joint, goal: CFrame, time: number)
	TweenService:Create(joint.motor, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { C0 = goal }):Play()
end

local function startDoor(door: BasePart)
	local leaves = (door:WaitForChild("Leaves") :: ObjectValue).Value
	local hinges: { Joint } = {}
	for _, part in leaves and leaves:GetChildren() or {} do
		if part.Name == "Hinge" then
			table.insert(hinges, getJoint(part))
		end
	end
	local function update()
		local open = door:GetAttribute("Open") == true
		for _, joint in hinges do
			local angle = if open then joint.part:GetAttribute("Swing") :: number else 0
			swing(joint, joint.rest * CFrame.Angles(0, angle, 0), Config.DoorTime)
		end
	end
	door:GetAttributeChangedSignal("Open"):Connect(update)
	update()
end

local function startSteps(train: Instance)
	local function update()
		local out = train:GetAttribute("StepsOut") ~= false
		for _, part in CollectionService:GetTagged("TrainStep") do
			if part.Name == "Step" or part.Name == "Stringer" then
				TweenService:Create(part, TweenInfo.new(STEPS_TIME), { Transparency = if out then 0 else 1 }):Play()
			end
		end
	end
	train:GetAttributeChangedSignal("StepsOut"):Connect(update)
	update()
end

-- The wheels turn all the time. Turning them as a part of the train is slow,
-- because everything on it is one body, so this player gets loose copies.
type Turning = { kind: string, rest: CFrame, part: BasePart, first: number, offsets: { CFrame } }
local turnings: { Turning } = {}
local loose: { BasePart } = {}
local frames: { CFrame } = {}
local folder: Folder

local function loosen(part: BasePart, engine: Instance)
	local turning: Turning = {
		kind = part.Name,
		rest = (part:WaitForChild("Joint") :: Motor6D).C0,
		part = part,
		first = #loose,
		offsets = {},
	}
	for _, weld in engine:GetDescendants() do
		if weld:IsA("WeldConstraint") and weld.Part0 == part and weld.Part1 then
			local original = weld.Part1 :: BasePart
			local copy = original:Clone()
			copy:ClearAllChildren()
			copy.Anchored = true
			copy.Parent = folder
			table.insert(loose, copy)
			table.insert(turning.offsets, part.CFrame:ToObjectSpace(original.CFrame))
			original:Destroy()
		end
	end
	table.insert(turnings, turning)
end

local function getFrame(turning: Turning, x: number): CFrame
	local function get(name: string): number
		return turning.part:GetAttribute(name) :: number
	end
	if turning.kind == "DriveWheel" then
		return turning.rest * CFrame.Angles(0, 0, -x / get("Radius"))
	end
	-- The rods hang on a pin beside the middle of a wheel.
	local angle, crank = -x / get("Radius"), get("Crank")
	local moved = Vector3.new(math.sin(angle), 1 - math.cos(angle), 0) * crank
	if turning.kind == "SideRod" then
		return turning.rest + moved
	end
	-- One end goes around with the wheel, the other slides to and fro.
	local rise = get("Drop") + math.cos(angle) * crank
	return CFrame.new(turning.rest.Position + moved) * CFrame.Angles(0, 0, math.asin(rise / get("Length")))
end

local function turnWheels()
	local root = Train.getRoot()
	local x = Train.getShift().X
	if not root or x == turnedAt or #turnings == 0 then
		return
	elseif (workspace.CurrentCamera.CFrame.Position - root.Position).Magnitude > SEE_DISTANCE then
		return
	end
	turnedAt = x
	for _, turning in turnings do
		local frame = root.CFrame * getFrame(turning, x)
		for i, offset in turning.offsets do
			frames[turning.first + i] = frame * offset
		end
	end
	workspace:BulkMoveTo(loose, frames, Enum.BulkMoveMode.FireCFrameChanged)
end

function TrainView.start()
	task.spawn(function()
		local train = workspace:WaitForChild("Railway"):WaitForChild("Train")
		train:WaitForChild("Root")
		startSteps(train)
		folder = Instance.new("Folder")
		folder.Name = "TrainWheels"
		folder.Parent = workspace
		local engine = train:WaitForChild("Engine")
		for _, door in workspace:WaitForChild("TrainDoors"):GetChildren() do
			task.spawn(startDoor, door :: BasePart)
		end
		for _, part in engine:GetDescendants() do
			if part:HasTag("TrainJoint") then
				if part.Name == "DriveWheel" or part.Name == "SideRod" or part.Name == "MainRod" then
					loosen(part :: BasePart, engine)
				elseif part.Name == "Throttle" then
					local lever = getJoint(part)
					local function update()
						local step = (train:GetAttribute("Throttle") or 0) :: number
						swing(lever, lever.rest * CFrame.Angles(0, 0, -step * LEVER_ANGLE), 0.3)
					end
					train:GetAttributeChangedSignal("Throttle"):Connect(update)
					update()
				elseif part.Name == "FireDoor" then
					local fire = getJoint(part)
					local count = 0
					train:GetAttributeChangedSignal("Fed"):Connect(function()
						count += 1
						local id = count
						swing(fire, fire.rest * CFrame.Angles(0, -FIRE_ANGLE, 0), 0.2)
						task.wait(FIRE_TIME)
						if id == count then
							swing(fire, fire.rest, 0.3)
						end
					end)
				end
			end
		end
	end)
	RunService:BindToRenderStep("TrainView", Enum.RenderPriority.Camera.Value + 5, turnWheels)
end

return TrainView
