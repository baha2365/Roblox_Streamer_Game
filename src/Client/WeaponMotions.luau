--!strict
-- Shows how characters take a weapon out of the backpack and put it back. The right
-- hand goes over the shoulder, or down to the knife below the backpack; the weapon
-- comes with it from its place and turns into the hand on the way. Server.Hands
-- says when, and puts the Tool in the hand or away at the right moment.
--
-- The hand follows a point (inverse kinematics), like in KnifeHold and TwoHandHold.
-- Those take over at the end; getHoldAmount tells them how much. Runs on every
-- client, for all characters.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local WornPlaces = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WornPlaces"))

local SHOULDER = 0.89 -- positions are for a body with shoulders this far out
local FADE_TIME = 0.15 -- for the arm to go back to the animation
local LONGEST_WAIT = 1.5 -- seconds for the Tool to arrive in the hand or to leave it

-- Where the hand goes, seen from the right shoulder, and what it goes around
type Way = { back: Vector3, around: Vector3, turn: number }
local OVER: Way = { back = Vector3.new(-0.25, 1, 1.1), around = Vector3.new(0.5, 1.5, -0.7), turn = math.rad(14) }
local UNDER: Way = { back = Vector3.new(0.1, -1.55, 0.85), around = Vector3.new(0.75, -1.1, -0.3), turn = math.rad(22) }
local WAYS: { [string]: Way } = { Bottom = UNDER }
local FRONT = Vector3.new(-0.2, -0.45, -1.1) -- about where weapons are held

type Motion = {
	kind: string, -- "Take", "Pull", "Put" or "Fade"
	start: number,
	length: number,
	pullTime: number,
	toolName: string,
	place: string,
	way: Way,
	from: Vector3, -- where the hand was, seen from the shoulder
	weight: number, -- of the hand's way against the animation
	turn: number, -- of the chest
	fadeFrom: number,
	humanoid: Humanoid,
	chest: BasePart,
	shoulder: Vector3,
	scale: number,
	hand: BasePart,
	grip: Attachment,
	waist: any,
	neck: any,
	control: IKControl,
	target: Attachment,
	weld: Weld?,
}
local motions: { [Model]: Motion } = {}
local turns: { [Model]: number } = {} -- see turnInHand

local WeaponMotions = {}

local function ramp(time: number, from: number, to: number): number
	local x = math.clamp((time - from) / (to - from), 0, 1)
	return x * x * (3 - 2 * x)
end

local function getProgress(motion: Motion): number
	return math.clamp((os.clock() - motion.start) / motion.length, 0, 1)
end

-- How far the usual way to hold a weapon is in charge of the arms, 0 to 1.
function WeaponMotions.getHoldAmount(character: Model): number
	local motion = motions[character]
	if not motion or motion.kind == "Fade" then
		return 1
	elseif motion.kind == "Pull" then
		return ramp(getProgress(motion), 0.5, 1)
	elseif motion.kind == "Put" then
		return 1 - ramp(getProgress(motion), 0, 0.35)
	end
	return 0
end

-- Turns the weapon in the right hand, so that it points up from the forearm by this
-- angle. The wrist alone can't bend that far.
function WeaponMotions.turnInHand(character: Model, angle: number?)
	turns[character] = angle
	local motion = motions[character]
	local hand = character:FindFirstChild("RightHand")
	local grip = hand and hand:FindFirstChild("RightGripAttachment") :: Attachment?
	local weld = hand and hand:FindFirstChild("RightGrip") :: Weld?
	if angle and grip and weld and not (motion and motion.weld) then
		weld.C0 = grip.CFrame * CFrame.Angles(angle, 0, 0)
	end
end

---------------------------------------------------------------- the parts

-- Where the weapon belongs in the hand
local function getRest(character: Model, motion: Motion): CFrame
	return motion.grip.CFrame * CFrame.Angles(turns[character] or 0, 0, 0)
end

local function restoreWeld(character: Model, motion: Motion)
	if motion.weld then
		motion.weld.C0 = getRest(character, motion)
		motion.weld = nil
	end
end

local function finish(character: Model)
	local motion = motions[character]
	if motion then
		motions[character] = nil
		restoreWeld(character, motion)
		motion.control:Destroy()
		motion.target:Destroy()
	end
end

local function create(character: Model): Motion?
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local chest = character:FindFirstChild("UpperTorso") :: BasePart?
	local shoulder = chest and chest:FindFirstChild("RightShoulderRigAttachment") :: Attachment?
	local arm = character:FindFirstChild("RightUpperArm")
	local hand = character:FindFirstChild("RightHand") :: BasePart?
	local grip = hand and hand:FindFirstChild("RightGripAttachment") :: Attachment?
	if not (humanoid and chest and shoulder and arm and hand and grip) then
		return nil -- not an R15 body, or still loading
	end
	local target = Instance.new("Attachment")
	target.Name = "WeaponMotionTarget"
	target.Parent = chest
	local control = Instance.new("IKControl")
	control.Name = "WeaponMotionHand"
	control.Type = Enum.IKControlType.Position
	control.ChainRoot = arm
	control.EndEffector = grip
	control.Target = target
	control.SmoothTime = 0
	control.Weight = 0
	control.Parent = humanoid
	local head = character:FindFirstChild("Head")
	return {
		kind = "Fade",
		start = 0,
		length = 1,
		pullTime = 0,
		toolName = "",
		place = "",
		way = OVER,
		from = Vector3.zero,
		weight = 0,
		turn = 0,
		fadeFrom = 0,
		humanoid = humanoid,
		chest = chest,
		shoulder = shoulder.Position,
		scale = shoulder.Position.X / SHOULDER,
		hand = hand,
		grip = grip,
		waist = chest:FindFirstChild("Waist"),
		neck = head and head:FindFirstChild("Neck"),
		control = control,
		target = target,
		weld = nil,
	}
end

local function begin(motion: Motion, kind: string, length: number)
	motion.kind = kind
	motion.start = os.clock()
	motion.length = math.max(length, 0.01)
	motion.fadeFrom = motion.weight
	motion.from = (motion.chest.CFrame:PointToObjectSpace(motion.grip.WorldPosition) - motion.shoulder) / motion.scale
end

local function getTool(character: Model, motion: Motion): Tool?
	local tool = character:FindFirstChildOfClass("Tool")
	return if tool and tool.Name == motion.toolName then tool else nil
end

-- Moves the weapon: at 0 it is in its place on the backpack, at 1 in the hand.
local function placeWeapon(character: Model, motion: Motion, tool: Tool, amount: number, turned: number)
	local weld = motion.weld
	if not weld or not weld.Parent then
		weld = motion.hand:FindFirstChild("RightGrip") :: Weld?
		if not weld or weld.Part1 == nil or not (weld.Part1 :: BasePart):IsDescendantOf(tool) then
			return
		end
		motion.weld = weld
	end
	local worn = character:FindFirstChild("WornBackpack")
	local body = worn and worn:FindFirstChild("Body") :: BasePart?
	local handle = body and WornPlaces.getHandle(body, motion.place, tool)
	if weld and body and handle then
		local rest = getRest(character, motion)
		local away = motion.hand.CFrame:ToObjectSpace(body.CFrame * handle) * weld.C1
		weld.C0 = away.Rotation:Lerp(rest.Rotation, turned) + away.Position:Lerp(rest.Position, amount)
	end
end

---------------------------------------------------------------- every frame

-- A point on the curve from one place of the hand to another. The way around is
-- shorter if the places are close together.
local function getPoint(motion: Motion, from: Vector3, to: Vector3, x: number): Vector3
	local middle = (from + to) / 2
	local around = middle:Lerp(motion.way.around, math.clamp((to - from).Magnitude / 1.5, 0, 1))
	return from:Lerp(around, x):Lerp(around:Lerp(to, x), x)
end

local function pose(character: Model, motion: Motion)
	local x = getProgress(motion)
	local since = os.clock() - motion.start
	local back = motion.way.back
	local tool = getTool(character, motion)
	local at = back
	local turn = 0

	if motion.kind == "Take" then
		at = getPoint(motion, motion.from, back, ramp(x, 0, 1))
		motion.weight = math.max(motion.fadeFrom, ramp(x, 0, 0.4))
		turn = ramp(x, 0.2, 1)
		if tool then
			begin(motion, "Pull", motion.pullTime)
			motion.from = back
			placeWeapon(character, motion, tool, 0, 0)
		elseif since > motion.length + LONGEST_WAIT then
			begin(motion, "Fade", FADE_TIME)
		end
	elseif motion.kind == "Pull" then
		at = getPoint(motion, motion.from, FRONT, ramp(x, 0.1, 0.9))
		motion.weight = 1 - ramp(x, 0.55, 1)
		turn = 1 - ramp(x, 0.1, 0.7)
		if tool then
			placeWeapon(character, motion, tool, ramp(x, 0, 0.35), ramp(x, 0.1, 0.75))
		end
		if x >= 1 or not tool then
			begin(motion, "Fade", if tool then 0.01 else FADE_TIME)
		end
	elseif motion.kind == "Put" then
		at = getPoint(motion, motion.from, back, ramp(x, 0.05, 0.75))
		motion.weight = ramp(x, 0, 0.35)
		turn = ramp(x, 0.2, 0.7)
		if tool then
			placeWeapon(character, motion, tool, 1 - ramp(x, 0.6, 0.97), 1 - ramp(x, 0.2, 0.9))
		end
		if not tool or since > motion.length + LONGEST_WAIT then
			begin(motion, "Fade", FADE_TIME)
			motion.from = back
		end
	else
		at = getPoint(motion, motion.from, FRONT, ramp(x, 0, 1))
		motion.weight = motion.fadeFrom * (1 - ramp(x, 0, 1))
		turn = 0
	end
	if motion.kind == "Fade" then
		restoreWeld(character, motion)
	end

	motion.target.Position = motion.shoulder + at * motion.scale
	motion.control.Weight = motion.weight
	-- Smoothly, also from one motion to the next
	motion.turn += (turn * motion.way.turn - motion.turn) * 0.4
	if motion.waist then
		motion.waist.Transform = CFrame.Angles(0, -motion.turn, 0) * motion.waist.Transform
	end
	if motion.neck then
		motion.neck.Transform = CFrame.Angles(0, motion.turn, 0) * motion.neck.Transform
	end
end

local function update()
	for character, motion in motions do
		local isOver = motion.kind == "Fade" and getProgress(motion) >= 1 and motion.turn < 0.01
		if isOver or motion.humanoid.Health <= 0 or not character:IsDescendantOf(workspace) or character:GetAttribute("Action") then
			finish(character)
		else
			pose(character, motion)
		end
	end
end

local function onMotion(character: Model?, kind: string, toolName: string?, place: string?, first: number?, second: number?)
	if not character or character:GetAttribute("Action") then
		return
	end
	local motion = motions[character]
	if kind == "Stop" then
		if motion and motion.kind == "Take" then
			begin(motion, "Fade", FADE_TIME)
		end
		return
	end
	if not motion then
		motion = create(character) :: any
		if not motion then
			return
		end
		motions[character] = motion
	end
	restoreWeld(character, motion)
	motion.toolName = toolName or ""
	motion.place = place or "Inside"
	motion.way = WAYS[motion.place] or OVER
	motion.pullTime = second or 0
	begin(motion, kind, first or 0)
end

function WeaponMotions.start()
	local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("WeaponMotion") :: RemoteEvent
	remote.OnClientEvent:Connect(onMotion)
	-- Joints can be posed right before the physics step.
	RunService.PreSimulation:Connect(update)
end

return WeaponMotions
