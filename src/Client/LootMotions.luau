--!strict
-- Shows how characters take something that lies around: the right hand goes to it, on a
-- high shelf as well as on the ground, brings it to the front, and puts it over the
-- shoulder into the backpack. Long things are held with both hands. Server.LootService
-- says when; the time is in GameConfig.Loot.
--
-- The hands follow points (inverse kinematics), like in WoodMotions. Runs on every
-- client, for all characters.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local FloorView = require(script.Parent.FloorView)
local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig")).Loot

local SHOULDER = 0.89 -- positions are for a body with shoulders this far out
local LONG = 2 -- studs; longer things need both hands
local APART = 0.55 -- from the middle of a long thing to each hand

-- Shares of the time: the hand is there, leaves with it, has it in front, and it is in
-- the backpack. GRAB is the same as in Server.LootService.
local THERE, GRAB, FRONT_AT, LEAVE, INSIDE = 0.34, 0.4, 0.58, 0.64, 0.92

-- Seen from the middle between the shoulders of a body that stands straight
local FRONT = Vector3.new(0.25, -0.35, -1.45)
local OVER = Vector3.new(0.75, 1.9, -0.5)
local BEHIND = Vector3.new(0.35, 0.75, 0.85) -- if there is no backpack to be seen
local REST = Vector3.new(0.95, -1.7, -0.25) -- a hanging hand
-- As far as arms reach
local LOWEST, BACKMOST, LONGEST = -4, 0.25, 2.25
local DEEPEST = 1.35 -- studs the body goes down for things on the ground
local MOST_FIX = 0.9

type Hand = {
	control: IKControl,
	target: Attachment,
	side: number,
	grip: Attachment,
	fix: Vector3, -- the hand misses its target by this much, so it aims beside it
}
-- While the body goes down, the feet stay where they are and the knees bend.
type Foot = { control: IKControl, target: Attachment, rest: CFrame }
type Motion = {
	start: number,
	isStopped: boolean,
	humanoid: Humanoid,
	root: BasePart,
	middle: Vector3, -- between the shoulders, seen from the root
	scale: number,
	waist: any,
	neck: any,
	controls: { Hand },
	feet: { Foot },
	hip: any,
	crouch: number,
	weight: number,
	lean: number,
	hand: Vector3, -- where it is now, and where it was at the start
	from: Vector3,
	position: Vector3, -- of the thing in the world
	original: Model?,
	thing: Model?, -- the copy in the hand
	turn: CFrame, -- how the thing lay there
	isLong: boolean,
}
local motions: { [Model]: Motion } = {}

local LootMotions = {}

local function ramp(time: number, from: number, to: number): number
	local x = math.clamp((time - from) / (to - from), 0, 1)
	return x * x * (3 - 2 * x)
end

local function curve(from: Vector3, around: Vector3, to: Vector3, x: number): Vector3
	return from:Lerp(around, x):Lerp(around:Lerp(to, x), x)
end

local function dropThing(motion: Motion)
	if motion.thing then
		motion.thing:Destroy()
		motion.thing = nil
	end
end

local function finish(character: Model)
	local motion = motions[character]
	if motion then
		motions[character] = nil
		dropThing(motion)
		for _, hand in motion.controls do
			hand.control:Destroy()
			hand.target:Destroy()
		end
		for _, foot in motion.feet do
			foot.control:Destroy()
			foot.target:Destroy()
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
			target.Name = `Loot{name}Target`
			target.Parent = root
			local control = Instance.new("IKControl")
			control.Name = `Loot{name}Hand`
			control.Type = Enum.IKControlType.Position
			control.ChainRoot = arm
			control.EndEffector = hand
			control.Target = target
			control.SmoothTime = 0
			control.Weight = 0
			control.Priority = 5
			control.Parent = humanoid
			local entry: Hand =
				{ control = control, target = target, side = side, grip = hand :: Attachment, fix = Vector3.zero }
			table.insert(controls, entry)
		end
	end
	local feet: { Foot } = {}
	for _, name in { "Left", "Right" } do
		local leg = character:FindFirstChild(name .. "UpperLeg")
		local foot = character:FindFirstChild(name .. "Foot") :: BasePart?
		if leg and foot then
			local target = Instance.new("Attachment")
			target.Name = `Loot{name}FootTarget`
			target.Parent = root
			local control = Instance.new("IKControl")
			control.Name = `Loot{name}Foot`
			control.Type = Enum.IKControlType.Transform
			control.ChainRoot = leg
			control.EndEffector = foot
			control.Target = target
			control.SmoothTime = 0
			control.Weight = 0
			control.Parent = humanoid
			table.insert(feet, { control = control, target = target, rest = root.CFrame:ToObjectSpace(foot.CFrame) })
		end
	end
	local hips = character:FindFirstChild("LowerTorso")
	local head = character:FindFirstChild("Head")
	local height = root.CFrame:PointToObjectSpace(shoulder.WorldPosition).Y
	return {
		start = 0,
		isStopped = false,
		humanoid = humanoid,
		root = root,
		middle = Vector3.new(0, height, 0),
		scale = shoulder.Position.X / SHOULDER,
		waist = chest:FindFirstChild("Waist"),
		neck = head and head:FindFirstChild("Neck"),
		controls = controls,
		feet = feet,
		hip = hips and hips:FindFirstChild("Root"),
		crouch = 0,
		weight = 0,
		lean = 0,
		hand = REST,
		from = REST,
		position = Vector3.zero,
		original = nil,
		thing = nil,
		turn = CFrame.identity,
		isLong = false,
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
	return if top then toBody(motion, top.WorldPosition) + Vector3.new(0.2, -0.1, 0) else BEHIND
end

-- Bends the body down to low things and forward to those further away.
local function getLean(low: Vector3): number
	local down = math.clamp((-0.9 - low.Y) / 2.2, 0, 1) * 58
	local far = math.clamp((-low.Z - 1.7) / 1.6, 0, 1) * 26
	return math.min(58, math.max(down, far))
end

-- Where the shoulders are when the body bends: further in front and lower
local function clampReach(point: Vector3, lean: number, crouch: number): Vector3
	local angle = math.rad(lean)
	local shoulders = Vector3.new(0, 1.5 * (math.cos(angle) - 1) - crouch, -1.5 * math.sin(angle))
	local offset = point - shoulders
	if offset.Magnitude > LONGEST then
		offset = offset.Unit * LONGEST
	end
	local at = shoulders + offset
	return Vector3.new(at.X, math.max(at.Y, LOWEST), math.min(at.Z, BACKMOST))
end

local function placeThing(character: Model, motion: Motion, position: Vector3, x: number)
	local thing = motion.thing
	if not thing then
		local original = motion.original
		if not original or FloorView.isBodyHidden(character) then
			return
		end
		thing = original
		motion.original = nil
		motion.thing = thing
		;(thing :: Model).Parent = workspace
	end
	-- It turns upright in the hand, a long one across the chest and then along the back.
	local body = motion.root.CFrame.Rotation
	local held = if motion.isLong
		then CFrame.Angles(0, math.rad(75), 0):Lerp(CFrame.Angles(math.rad(80), 0, 0), ramp(x, LEAVE, INSIDE))
		else CFrame.identity
	local turn = motion.turn:Lerp(body * held, ramp(x, GRAB, FRONT_AT))
	;(thing :: Model):PivotTo(CFrame.new(position) * turn.Rotation)
end

-- Where the thing is while it is held: in the right hand, or between both
local function getHeld(motion: Motion, x: number): Vector3
	local right, left = motion.position, nil :: Vector3?
	for _, hand in motion.controls do
		if hand.side > 0 then
			right = hand.grip.WorldPosition
		elseif hand.control.Weight > 0.05 then
			left = hand.grip.WorldPosition
		end
	end
	return if left then right:Lerp(left, 0.5 * (1 - ramp(x, LEAVE, LEAVE + 0.12))) else right
end

local function pose(character: Model, motion: Motion, deltaTime: number)
	local x = (os.clock() - motion.start) / Config.TakeTime
	if motion.isStopped then
		x = 1
	end
	local goal = toBody(motion, motion.position)
	local deep = getLean(goal)
	local down = math.clamp((-1.9 - goal.Y) / 1.1, 0, 1) * DEEPEST
	local bent = ramp(x, 0, THERE) * (1 - ramp(x, GRAB, FRONT_AT + 0.06))
	local lean = deep * bent - 5 * ramp(x, LEAVE, INSIDE) * (1 - ramp(x, INSIDE, 1))
	local there = clampReach(goal, deep, down)
	local at
	if x < GRAB then
		at = motion.from:Lerp(there, ramp(x, 0, THERE))
	elseif x < LEAVE then
		at = there:Lerp(FRONT, ramp(x, GRAB, FRONT_AT))
	else
		at = curve(FRONT, OVER * Vector3.new(1, 1.3, 1), getBehind(character, motion), ramp(x, LEAVE, INSIDE))
	end

	if x >= THERE and x < INSIDE and not motion.isStopped then
		if x >= GRAB then
			placeThing(character, motion, motion.position:Lerp(getHeld(motion, x), ramp(x, GRAB, GRAB + 0.07)), x)
		end
	else
		if x >= INSIDE then
			dropThing(motion)
		end
	end
	if x >= 1 then
		at = motion.hand:Lerp(REST, math.min(1, deltaTime * 12))
	end
	motion.hand = at
	motion.weight += ((if x < 1 then 1 else 0) - motion.weight) * math.min(1, deltaTime * 18)
	motion.lean += (math.rad(lean) - motion.lean) * math.min(1, deltaTime * 22)

	motion.crouch += (down * bent - motion.crouch) * math.min(1, deltaTime * 22)
	local raised = Vector3.new(0, motion.crouch * motion.scale, 0)
	if motion.hip then
		motion.hip.Transform = CFrame.new(-raised) * motion.hip.Transform
		for _, foot in motion.feet do
			foot.target.CFrame = foot.rest + raised -- because the hips go down with the feet
			foot.control.Weight = math.clamp(motion.crouch / 0.2, 0, 1)
		end
	end

	local hasBoth = motion.isLong and not character:GetAttribute("Flashlight")
	local reach = clampReach(at, math.deg(motion.lean), motion.crouch)
	for _, hand in motion.controls do
		local point = reach
		local weight = motion.weight
		if hasBoth then
			point += Vector3.new(hand.side * APART, 0, 0)
			if hand.side < 0 then
				weight *= 1 - ramp(x, LEAVE, LEAVE + 0.12) -- only one hand goes over the shoulder
			end
		elseif hand.side < 0 then
			weight = 0
		end
		if weight > 0.6 and x < 1 then
			local miss = point - toBody(motion, hand.grip.WorldPosition)
			local fix = hand.fix + miss * math.min(1, deltaTime * 22)
			hand.fix = if fix.Magnitude > MOST_FIX then fix.Unit * MOST_FIX else fix
		end
		hand.target.Position = motion.middle + (point + hand.fix) * motion.scale + raised
		hand.control.Weight = weight
	end
	if motion.waist then
		motion.waist.Transform = CFrame.Angles(-motion.lean, 0, 0) * motion.waist.Transform
	end
	if motion.neck then
		motion.neck.Transform = CFrame.Angles(motion.lean * 0.4, 0, 0) * motion.neck.Transform
	end
end

local function update(deltaTime: number)
	for character, motion in motions do
		local isOver = motion.isStopped or os.clock() - motion.start > Config.TakeTime
		if
			(isOver and motion.weight < 0.02)
			or motion.humanoid.Health <= 0
			or not character:IsDescendantOf(workspace)
			or character:GetAttribute("Action")
		then
			finish(character)
		else
			pose(character, motion, deltaTime)
		end
	end
end

local function onMotion(character: Model?, kind: string, model: Model?, position: Vector3?)
	if not character then
		return
	end
	local motion = motions[character]
	if kind == "Stop" then
		if motion then
			motion.isStopped = true
			dropThing(motion)
		end
		return
	elseif not position then
		return
	end
	if not motion then
		motion = create(character) :: any
		if not motion then
			return
		end
		motions[character] = motion
	end
	dropThing(motion)
	motion.start = os.clock()
	motion.isStopped = false
	motion.from = motion.hand
	motion.position = position
	motion.original = nil
	if model then
		-- The one in the world is gone in a moment.
		local copy = model:Clone()
		for _, tag in copy:GetTags() do
			copy:RemoveTag(tag)
		end
		motion.original = copy
		motion.turn = model:GetPivot().Rotation
		local size = model:GetExtentsSize()
		motion.isLong = math.max(size.X, size.Y, size.Z) > LONG
	end
end

function LootMotions.start()
	local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("LootMotion") :: RemoteEvent
	remote.OnClientEvent:Connect(onMotion)
	-- Joints can be posed right before the physics step.
	RunService.PreSimulation:Connect(update)
end

return LootMotions
