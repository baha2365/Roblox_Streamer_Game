--!strict
-- The body of a survivor: it stands, walks to places, rides on the train and plays
-- its animations. What a survivor wants is decided elsewhere (Server.StoryService).
-- The models are in ServerStorage.Survivors. Zombies don't care about survivors, and
-- neither they nor players can push one around.
--
-- Call step about ten times a second while it walks. If it gets stuck, it is put a
-- piece further along its way.
local PathfindingService = game:GetService("PathfindingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local PathRepair = require(ReplicatedStorage.Shared.PathRepair)
local Train = require(ReplicatedStorage.Shared.Train)
local Movement = GameConfig.Movement

local REPATH_TIME = 1 -- seconds; doors and furniture can change
local REPATH_DISTANCE = 3 -- studs the goal may move before a new way
local STUCK_TIME = 3 -- seconds without getting anywhere
local RUN_ANIMATION_SPEED = 16 -- studs per second for which it is made

local Companion = {}
Companion.__index = Companion

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function createPath(radius: number): Path
	return PathfindingService:CreatePath({
		AgentRadius = radius,
		AgentHeight = Movement.AgentHeight,
		AgentCanJump = false,
		Costs = { Furniture = math.huge, TrainDoor = math.huge }, -- closed doors
		WaypointSpacing = math.huge, -- only corners
	})
end

local PATHS = { createPath(Movement.AgentRadius), createPath(Movement.TightRadius) }

-- The way to a place, or nil.
local function findWay(from: Vector3, to: Vector3): { Vector3 }?
	-- On board, ways are looked for in the plan of the train (see Shared.Train).
	local isPlanned = Train.isAboard(from) and Train.isAboard(to)
	if isPlanned then
		from, to = Train.toPlan(from), Train.toPlan(to)
	end
	for _, path in PATHS do
		local ok = pcall(function()
			path:ComputeAsync(from, to)
		end)
		if ok and path.Status == Enum.PathStatus.Success then
			local points = {}
			for _, waypoint in path:GetWaypoints() do
				table.insert(points, waypoint.Position)
			end
			points = PathRepair.repair(points)
			if isPlanned then
				for i, point in points do
					points[i] = Train.fromPlan(point)
				end
			end
			return points
		end
	end
	return nil
end

export type Companion = typeof(setmetatable(
	{} :: {
		model: Model,
		humanoid: Humanoid,
		root: BasePart,
		height: number, -- from the feet to the middle of the root
		tracks: { [string]: AnimationTrack },
		playing: string,
		points: { Vector3 }?,
		index: number,
		goal: Vector3,
		pathTime: number,
		computing: boolean,
		walkId: number, -- a way found for an older walk is dropped
		progressPosition: Vector3,
		progressTime: number,
	},
	Companion
))

-- Puts a survivor somewhere. The frame is where its feet are and where it looks.
function Companion.create(kind: string, name: string, frame: CFrame): Companion
	local model = (ServerStorage.Survivors:FindFirstChild(kind) :: Model):Clone()
	model.Name = name
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent -- the marker needs it
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	humanoid.DisplayName = name
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.WalkSpeed = GameConfig.Story.Speed
	humanoid.BreakJointsOnDeath = false
	humanoid.RequiresNeck = false
	for _, state in
		{
			Enum.HumanoidStateType.Climbing,
			Enum.HumanoidStateType.Jumping,
			Enum.HumanoidStateType.FallingDown,
			Enum.HumanoidStateType.Ragdoll,
			Enum.HumanoidStateType.Seated,
			Enum.HumanoidStateType.Dead,
		}
	do
		humanoid:SetStateEnabled(state, false)
	end
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CollisionGroup = "Survivor"
			part.CanQuery = false -- clicks and shots go through
			part.CanTouch = false
		end
	end
	local height = root.Size.Y / 2 + humanoid.HipHeight
	model:PivotTo(frame * CFrame.new(0, height + 0.1, 0) * root.CFrame:ToObjectSpace(model:GetPivot()))
	model.Parent = workspace:FindFirstChild("Survivors") or workspace
	model:AddTag("Survivor")
	root:SetNetworkOwner(nil) -- the server walks it, whoever is near

	local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", humanoid)
	local tracks: { [string]: AnimationTrack } = {}
	for _, move in { "Idle", "Run", "Wave" } do
		local animation = Instance.new("Animation")
		animation.AnimationId = (GameConfig.Animations :: any)["Survivor" .. move]
		local track = animator:LoadAnimation(animation)
		track.Looped = true
		track.Priority = if move == "Idle" then Enum.AnimationPriority.Idle else Enum.AnimationPriority.Movement
		tracks[move] = track
	end

	local self = setmetatable({
		model = model,
		humanoid = humanoid,
		root = root,
		height = height,
		tracks = tracks,
		playing = "",
		points = nil :: { Vector3 }?,
		index = 1,
		goal = Vector3.zero,
		pathTime = -math.huge,
		computing = false,
		walkId = 0,
		progressPosition = root.Position,
		progressTime = os.clock(),
	}, Companion)
	self:play("Idle")
	return self
end

function Companion.play(self: Companion, name: string)
	if self.playing == name then
		return
	end
	self.playing = name
	for other, track in self.tracks do
		if other == name then
			track:Play(0.2)
		else
			track:Stop(0.2)
		end
	end
end

function Companion.getFeet(self: Companion): Vector3
	return self.root.Position - Vector3.new(0, self.height - 0.2, 0)
end

-- Looks at a place without walking.
function Companion.face(self: Companion, place: Vector3)
	local offset = flat(place - self.root.Position)
	if offset.Magnitude > 0.5 then
		self.humanoid:Move(offset.Unit * 0.001)
	end
end

function Companion.stop(self: Companion)
	self.walkId += 1
	self.points = nil
	self.pathTime = -math.huge
	self.computing = false
	self.progressPosition = self.root.Position
	self.progressTime = os.clock()
	self.humanoid:Move(Vector3.zero)
	self:play("Idle")
end

-- Puts its feet somewhere at once.
function Companion.putAt(self: Companion, feet: Vector3)
	self.root.AssemblyLinearVelocity = Vector3.zero
	self.model:PivotTo(self.model:GetPivot() + (feet - self:getFeet()) + Vector3.new(0, 0.1, 0))
	self:stop()
end

-- One more moment of walking to a place on the ground. Returns whether it is there.
function Companion.step(self: Companion, goal: Vector3, stopDistance: number): boolean
	local now = os.clock()
	local feet = self:getFeet()
	if flat(goal - feet).Magnitude < stopDistance and math.abs(goal.Y - feet.Y) < 3 then
		self:stop()
		return true
	end

	local age = now - self.pathTime
	local moved = (goal - self.goal).Magnitude > REPATH_DISTANCE
	if not self.computing and (age > REPATH_TIME or (moved and age > 0.3)) then
		self.computing = true
		self.pathTime = now
		self.goal = goal
		local id = self.walkId
		task.spawn(function()
			local points = findWay(feet, goal)
			if id ~= self.walkId then
				return
			end
			self.computing = false
			if points then
				self.points = points
				self.index = math.min(2, #points) -- the first point is where it stands
			else
				self.pathTime = os.clock() + 1 -- searching everywhere is slow
			end
		end)
	end

	local direction = Vector3.zero
	local points = self.points
	while points and self.index <= #points do
		local offset = flat(points[self.index] - self.root.Position)
		if offset.Magnitude > Movement.CornerDistance then
			direction = offset.Unit
			break
		end
		self.index += 1
	end
	self.humanoid:Move(direction)
	if direction.Magnitude > 0.1 then
		self:play("Run")
		local speed = flat(self.root.AssemblyLinearVelocity).Magnitude
		self.tracks.Run:AdjustSpeed(math.clamp(speed / RUN_ANIMATION_SPEED, 0.5, 1.2))
	else
		self:play("Idle")
	end

	if (self.root.Position - self.progressPosition).Magnitude > 2 then
		self.progressPosition = self.root.Position
		self.progressTime = now
	elseif now - self.progressTime > STUCK_TIME then
		self:putAt(if points and points[self.index] then points[self.index] else goal)
	end
	return false
end

-- Walks to a place and waits until it is there. After so many seconds it is put there.
function Companion.walkTo(self: Companion, goal: Vector3, seconds: number)
	local finish = os.clock() + seconds
	while not self:step(goal, Movement.CornerDistance + 0.3) do
		if os.clock() > finish then
			self:putAt(goal)
			break
		end
		task.wait(0.1)
	end
	self:stop()
end

-- Walks straight from place to place, for where no way is looked for, such as steps.
function Companion.walkLine(self: Companion, places: { Vector3 }, seconds: number)
	self:stop()
	local finish = os.clock() + seconds
	self:play("Run")
	for _, place in places do
		while true do
			local offset = flat(place - self.root.Position)
			if offset.Magnitude < 0.8 then
				break
			elseif os.clock() > finish then
				self:putAt(places[#places])
				return
			end
			self.humanoid:Move(offset.Unit * 0.7)
			task.wait(0.03)
		end
	end
	self:stop()
end

-- Fixes it to the train for good. The frame is where its feet are and where it looks.
function Companion.ride(self: Companion, frame: CFrame)
	self:stop()
	local train = Train.getRoot() :: BasePart
	self.humanoid.EvaluateStateMachine = false
	for _, part in self.model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanCollide = false
			part.Massless = true
		end
	end
	self.root.CFrame = frame * CFrame.new(0, self.height, 0)
	local weld = Instance.new("WeldConstraint")
	weld.Name = "Ride"
	weld.Part0 = train
	weld.Part1 = self.root
	weld.Parent = self.root
end

return Companion
