--!strict
-- Shows how characters lift wood from the ground onto the backpack ("Gather") and
-- throw it from there into the tender of the train ("Store"), one log at a time and
-- with both hands. "Clear" is like "Gather", but throws a piece of rubble behind them,
-- -- also with both hands. The server says when a log starts (Server.TreeService and
-- Server.TrainService); the times are in GameConfig.Trees.
--
-- The hands follow points in front of the body (inverse kinematics), like in
-- WeaponMotions. Runs on every client, for all characters.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local FloorView = require(script.Parent.FloorView)
local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig")).Trees

local SHOULDER = 0.89 -- positions are for a body with shoulders this far out
local GRIP = 0.8 -- from the middle of a log to each hand
local ACROSS = CFrame.Angles(0, math.pi / 2, 0) -- a log lies across the body

-- Seen from the middle between the shoulders of a body that stands straight
local FRONT = Vector3.new(0, -0.45, -1.45)
local OVER = Vector3.new(0, 2.3, -0.7)
local BEHIND = Vector3.new(0, 1.1, 0.9) -- if there is no backpack to be seen
-- As far as arms reach
local LOWEST, BACKMOST, FARTHEST = -2.6, 0.25, -1.9

type Motion = {
	kind: string,
	start: number,
	length: number,
	humanoid: Humanoid,
	root: BasePart,
	middle: Vector3, -- between the shoulders, seen from the root
	scale: number,
	waist: any,
	neck: any,
	controls: { { control: IKControl, target: Attachment, side: number } },
	weight: number,
	lean: number,
	hands: Vector3, -- where they are now, and where they were at the start
	from: Vector3,
	ground: Vector3?, -- the wood on the ground
	box: BasePart?, -- where it is thrown
	log: BasePart?,
	look: { color: Color3, material: Enum.Material }?, -- of rubble, which is no log
}
local motions: { [Model]: Motion } = {}

local WoodMotions = {}

local function ramp(time: number, from: number, to: number): number
	local x = math.clamp((time - from) / (to - from), 0, 1)
	return x * x * (3 - 2 * x)
end

local function curve(from: Vector3, around: Vector3, to: Vector3, x: number): Vector3
	return from:Lerp(around, x):Lerp(around:Lerp(to, x), x)
end

local function dropLog(motion: Motion)
	if motion.log then
		motion.log:Destroy()
		motion.log = nil
	end
end

local function finish(character: Model)
	local motion = motions[character]
	if motion then
		motions[character] = nil
		dropLog(motion)
		for _, hand in motion.controls do
			hand.control:Destroy()
			hand.target:Destroy()
		end
	end
end

local function create(character: Model): Motion?
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	local chest = character:FindFirstChild("UpperTorso") :: BasePart?
	local shoulder = chest and chest:FindFirstChild("RightShoulderRigAttachment") :: Attachment?
	if not (humanoid and root and chest and shoulder) then
		return nil -- not an R15 body, or still loading
	end
	local controls = {}
	for name, side in { Left = -1, Right = 1 } do
		local arm = character:FindFirstChild(name .. "UpperArm")
		local hand = character:FindFirstChild(name .. "GripAttachment", true)
		if arm and hand then
			local target = Instance.new("Attachment")
			target.Name = `Wood{name}Target`
			target.Parent = root
			local control = Instance.new("IKControl")
			control.Name = `Wood{name}Hand`
			control.Type = Enum.IKControlType.Position
			control.ChainRoot = arm
			control.EndEffector = hand
			control.Target = target
			control.SmoothTime = 0
			control.Weight = 0
			control.Priority = 5
			control.Parent = humanoid
			table.insert(controls, { control = control, target = target, side = side })
		end
	end
	local head = character:FindFirstChild("Head")
	local scale = shoulder.Position.X / SHOULDER
	local height = root.CFrame:PointToObjectSpace(shoulder.WorldPosition).Y
	return {
		kind = "",
		start = 0,
		length = 1,
		humanoid = humanoid,
		root = root,
		middle = Vector3.new(0, height, 0),
		scale = scale,
		waist = chest:FindFirstChild("Waist"),
		neck = head and head:FindFirstChild("Neck"),
		controls = controls,
		weight = 0,
		lean = 0,
		hands = FRONT,
		from = FRONT,
		ground = nil,
		box = nil,
		log = nil,
		look = nil,
	}
end

local function toBody(motion: Motion, position: Vector3): Vector3
	return (motion.root.CFrame:PointToObjectSpace(position) - motion.middle) / motion.scale
end

local function toWorld(motion: Motion, point: Vector3): Vector3
	return motion.root.CFrame:PointToWorldSpace(motion.middle + point * motion.scale)
end

-- The top of the backpack
local function getBehind(character: Model, motion: Motion): Vector3
	local worn = character:FindFirstChild("WornBackpack")
	local body = worn and worn:FindFirstChild("Body")
	local top = body and body:FindFirstChild("Top") :: Attachment?
	return if top then toBody(motion, top.WorldPosition) + Vector3.new(0, 0.3, 0) else BEHIND
end

local function clampReach(point: Vector3): Vector3
	return Vector3.new(point.X, math.max(point.Y, LOWEST), math.clamp(point.Z, FARTHEST, BACKMOST))
end

local function placeLog(character: Model, motion: Motion, position: Vector3, turn: CFrame)
	local log = motion.log
	if not log then
		if FloorView.isBodyHidden(character) then
			return
		end
		if motion.look then
			local piece = Instance.new("Part")
			piece.Size = Vector3.new(0.9, 0.8, 1.9)
			piece.Color = motion.look.color
			piece.Material = motion.look.material
			piece.Anchored = true
			piece.CanCollide = false
			piece.CanQuery = false
			piece.CanTouch = false
			log = piece
		else
			log = ReplicatedStorage:WaitForChild("WoodLog"):Clone() :: BasePart
		end
		motion.log = log
		;(log :: BasePart).Parent = workspace
	end
	(log :: BasePart).CFrame = CFrame.new(position) * motion.root.CFrame.Rotation * turn * ACROSS
end

-- Returns where the hands should be and how far the body bends forward.
local function poseGather(character: Model, motion: Motion, x: number): (Vector3, number)
	local low = clampReach(if motion.ground then toBody(motion, motion.ground) else Vector3.new(0, LOWEST, -1.5))
	low = Vector3.new(math.clamp(low.X, -0.5, 0.5), low.Y, low.Z)
	local behind = getBehind(character, motion)
	local lean = 58 * ramp(x, 0, 0.3) * (1 - ramp(x, 0.38, 0.62)) - 6 * ramp(x, 0.6, 0.8)
	local at
	if x < 0.35 then
		at = motion.from:Lerp(low, ramp(x, 0, 0.32))
		return at, lean
	elseif x < 0.6 then
		at = low:Lerp(FRONT, ramp(x, 0.36, 0.6))
	else
		at = curve(FRONT, OVER * Vector3.new(1, 1.25, 1), behind, ramp(x, 0.6, 0.95))
	end
	if x < 1 then
		placeLog(character, motion, toWorld(motion, at), CFrame.identity)
	end
	return at, lean
end

local function poseStore(character: Model, motion: Motion, x: number): (Vector3, number)
	local behind = getBehind(character, motion)
	local lean = -8 * ramp(x, 0.05, 0.3) * (1 - ramp(x, 0.35, 0.5)) + 24 * ramp(x, 0.4, 0.62) * (1 - ramp(x, 0.75, 1))
	local release = FRONT + Vector3.new(0, 0.7, -0.35)
	if x < 0.3 then
		return curve(motion.from, OVER, behind, ramp(x, 0, 0.3)), lean
	elseif x < 0.6 then
		local at = curve(behind, OVER * Vector3.new(1, 1.25, 1), release, ramp(x, 0.3, 0.62))
		placeLog(character, motion, toWorld(motion, at), CFrame.identity)
		return at, lean
	end
	if x < 0.9 and motion.box then
		local from, to = toWorld(motion, release), motion.box.Position + Vector3.new(0, motion.box.Size.Y / 2, 0)
		local y = (x - 0.6) / 0.3
		local up = Vector3.new(0, 1.2 * 4 * y * (1 - y), 0)
		placeLog(character, motion, from:Lerp(to, y) + up, CFrame.Angles(-1.4 * y, 0, 0))
	else
		dropLog(motion)
	end
	return release:Lerp(FRONT, ramp(x, 0.75, 1)), lean
end

local function pose(character: Model, motion: Motion, deltaTime: number)
	local x = (os.clock() - motion.start) / motion.length
	local at, lean
	if motion.kind ~= "Store" then
		at, lean = poseGather(character, motion, x)
	else
		at, lean = poseStore(character, motion, x)
	end
	if x >= 1 then
		dropLog(motion)
		lean = 0
		at = motion.hands:Lerp(FRONT, math.min(1, deltaTime * 10))
	end
	motion.hands = at
	local smooth = math.min(1, deltaTime * 14)
	motion.weight += ((if x < 1.05 then 1 else 0) - motion.weight) * smooth
	motion.lean += (math.rad(lean) - motion.lean) * math.min(1, deltaTime * 20)

	local reach = clampReach(at)
	for _, hand in motion.controls do
		hand.target.Position = motion.middle + (reach + Vector3.new(hand.side * GRIP, 0, 0)) * motion.scale
		hand.control.Weight = motion.weight
	end
	if motion.waist then
		motion.waist.Transform = CFrame.Angles(-motion.lean, 0, 0) * motion.waist.Transform
	end
	if motion.neck then
		motion.neck.Transform = CFrame.Angles(motion.lean * 0.5, 0, 0) * motion.neck.Transform
	end
end

local function update(deltaTime: number)
	for character, motion in motions do
		local isOver = os.clock() - motion.start > motion.length and motion.weight < 0.02
		if isOver or motion.humanoid.Health <= 0 or not character:IsDescendantOf(workspace) or character:GetAttribute("Action") then
			finish(character)
		else
			pose(character, motion, deltaTime)
		end
	end
end

local function onMotion(character: Model?, kind: string, target: Instance?, ground: Vector3?)
	if not character then
		return
	end
	local motion = motions[character]
	if not motion then
		motion = create(character) :: any
		if not motion then
			return
		end
		motions[character] = motion
	end
	dropLog(motion)
	motion.kind = kind
	motion.start = os.clock()
	motion.length = if kind == "Store" then Config.StoreTime else Config.GatherTime
	motion.look = if kind == "Clear" and target and target:IsA("BasePart") then { color = target.Color, material = target.Material } else nil
	motion.from = motion.hands
	motion.ground = ground
	motion.box = if target and target:IsA("BasePart") then target else nil
end

function WoodMotions.start()
	-- Loads the look of a log early, or the first one is grey.
	task.spawn(function()
		game:GetService("ContentProvider"):PreloadAsync({ ReplicatedStorage:WaitForChild("WoodLog") })
	end)
	local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("WoodMotion") :: RemoteEvent
	remote.OnClientEvent:Connect(onMotion)
	-- Joints can be posed right before the physics step.
	RunService.PreSimulation:Connect(update)
end

return WoodMotions
