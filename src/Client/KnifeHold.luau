--!strict
-- Lets characters hold a knife ready in front of them, or an axe low at their side,
-- and strike with it.
-- STYLES has the movements of every weapon with Melee in GameConfig.Weapons; one
-- without its own moves like the knife. A tree is cut with both hands.
-- The right hand follows a point in front of the chest (inverse kinematics), so
-- the legs keep walking, also backwards. The left one goes to the "SecondHand"
-- attachment of the Tool when it helps. Runs on every client, for all characters.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local WeaponMotions = require(script.Parent.WeaponMotions)
local Weapons = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig")).Weapons

local SHOULDER = 0.89 -- positions are for a body with shoulders this far out

-- One moment of a strike. The hand is seen from the right shoulder; the weapon
-- points where the frame looks. Turn is how far the chest turns to the left and
-- lean how far it bends forward, to reach the zombie, in radians. Tilt is how far the
-- weapon points up from the forearm, where it would be in line with it otherwise.
type Key = { time: number, hand: CFrame, turn: number, lean: number, tilt: number }

local function key(
	time: number,
	position: Vector3,
	yaw: number,
	pitch: number,
	roll: number,
	turn: number,
	lean: number,
	tilt: number?
): Key
	return {
		time = time,
		hand = CFrame.new(position)
			* CFrame.Angles(0, math.rad(yaw), 0)
			* CFrame.Angles(math.rad(pitch), 0, 0)
			* CFrame.Angles(0, 0, math.rad(roll)),
		turn = math.rad(turn),
		lean = math.rad(lean),
		tilt = math.rad(tilt or 0),
	}
end

-- A movement starts from wherever the hand is, so its keys begin with the first
-- place to go to.
type Style = {
	rest: Key,
	strikes: { { Key } }, -- by turns
	hitTime: number, -- seconds from the start of a strike to the moment it hits
	trailStart: number, -- the blade leaves a trail in a strike from here
	trailTime: number, -- to here, in seconds
	swing: number, -- how far the arm swings while walking, as a part of what the left one does
}

local KNIFE_REST = key(0, Vector3.new(-0.2, -0.65, -0.95), 18, 22, 0, 0, 0)
-- The arm hangs down and the head of the axe is low in front.
local AXE_REST = key(0, Vector3.new(0.24, -2.05, -0.22), -13, -32, 0, 0, 0, 48)

local LEFT_MIDDLE = math.rad(-5) -- the angle around which the left arm swings
local SWING_SPEED = 6 -- how fast the arm starts to swing again after a strike

local function restAt(rest: Key, time: number): Key
	return { time = time, hand = rest.hand, turn = rest.turn, lean = rest.lean, tilt = rest.tilt }
end

local STYLES: { [string]: Style } = {
	Knife = {
		rest = KNIFE_REST,
		hitTime = 0.1,
		trailStart = 0,
		trailTime = 0.24,
		swing = 0,
		strikes = {
			{ -- stab
				key(0.1, Vector3.new(-0.3, 0.15, -2.15), 4, 0, 0, 42, 28),
				key(0.18, Vector3.new(-0.3, 0.15, -2.15), 4, 0, 0, 42, 28),
				restAt(KNIFE_REST, 0.42),
			},
			{ -- slash, from the right to the left
				key(0.07, Vector3.new(0.45, 0.25, -1.1), -50, 20, 60, -20, 0),
				key(0.15, Vector3.new(-0.3, 0.1, -2), 15, 0, 75, 30, 26),
				key(0.23, Vector3.new(-1.15, -0.35, -1.25), 75, -8, 75, 40, 16),
				restAt(KNIFE_REST, 0.45),
			},
		},
	},
	Axe = {
		rest = AXE_REST,
		hitTime = 0.3,
		trailStart = 0.18,
		trailTime = 0.42,
		swing = 0.5,
		strikes = {
			{ -- from above
				key(0.2, Vector3.new(-0.1, 0.95, -0.25), 5, 115, 0, -12, -8),
				key(0.3, Vector3.new(-0.35, 0.1, -1.5), 8, 0, 0, 25, 24),
				key(0.42, Vector3.new(-0.4, -0.55, -1.35), 10, -28, 0, 28, 30),
				restAt(AXE_REST, 0.85),
			},
			{ -- from the right to the left
				key(0.2, Vector3.new(0.6, 0.35, -0.3), -85, 30, -60, -35, 0),
				key(0.3, Vector3.new(-0.2, 0.05, -1.5), 0, 0, -75, 20, 18),
				key(0.42, Vector3.new(-1.0, -0.35, -1.1), 70, -10, -75, 42, 14),
				restAt(AXE_REST, 0.85),
			},
		},
	},
}

-- One stroke at a tree. The times are parts of the whole stroke, which ends with
-- the hit: the axe comes out of the wood, goes back over the shoulder and swings.
local CHOP: { Key } = {
	key(0.12, Vector3.new(-0.05, -1.85, -0.8), 0, -12, -80, 26, 28),
	key(0.36, Vector3.new(0.45, -0.9, -0.5), -65, 5, -70, -10, 10),
	key(0.62, Vector3.new(0.4, 0.3, -0.25), -120, 32, -40, -42, -4),
	key(0.74, Vector3.new(0.4, 0.35, -0.2), -128, 34, -40, -46, -4),
	key(0.88, Vector3.new(0.5, -0.9, -0.5), -60, 4, -75, -8, 14),
	key(1, Vector3.new(-0.05, -1.85, -0.8), 0, -12, -80, 26, 28),
	key(1.25, Vector3.new(-0.05, -1.85, -0.8), 0, -12, -80, 26, 28),
	restAt(AXE_REST, 1.75),
}
local CHOP_TRAIL = 0.78 -- the blade leaves a trail from here to the hit

type Hold = {
	tool: Tool,
	control: IKControl,
	target: Attachment,
	root: BasePart,
	chest: BasePart,
	shoulder: Vector3,
	scale: number,
	waist: any,
	neck: any,
	leftShoulder: any, -- the joint of the left arm
	calm: number, -- 1 while the weapon is just carried, 0 in a strike
	trail: Trail?,
	style: Style,
	left: IKControl?,
	leftTarget: Attachment?,
	leftAmount: number, -- how far the left hand helps, 0 to 1
	strike: number, -- which one of its strikes
	keys: { Key }, -- of the movement now, or the last one
	start: number,
	length: number, -- seconds for a time of 1 in the keys
	isChopping: boolean,
	from: Key, -- where the hand was at the start
	last: Key, -- and where it is now
}
local holds: { [Model]: Hold } = {}

local KnifeHold = {}

local function release(character: Model)
	local hold = holds[character]
	if not hold then
		return
	end
	holds[character] = nil
	WeaponMotions.turnInHand(character, nil)
	hold.control:Destroy()
	hold.target:Destroy()
	if hold.left and hold.leftTarget then
		hold.left:Destroy()
		hold.leftTarget:Destroy()
	end
	if hold.trail then
		hold.trail.Enabled = false
	end
end

-- For the left hand, if the Tool has a place for it
local function reachLeft(character: Model, humanoid: Humanoid, chest: BasePart, tool: Tool): (IKControl?, Attachment?)
	local arm = character:FindFirstChild("LeftUpperArm")
	local hand = character:FindFirstChild("LeftGripAttachment", true)
	if not arm or not hand or not tool:FindFirstChild("SecondHand", true) then
		return nil, nil
	end
	local target = Instance.new("Attachment")
	target.Name = "SecondHandTarget"
	target.Parent = chest
	local control = Instance.new("IKControl")
	control.Name = "SecondHandHold"
	control.Type = Enum.IKControlType.Position
	control.ChainRoot = arm
	control.EndEffector = hand
	control.Target = target
	control.SmoothTime = 0
	control.Weight = 0
	control.Parent = humanoid
	return control, target
end

local function grab(character: Model, humanoid: Humanoid, tool: Tool)
	local root = humanoid.RootPart
	local chest = character:FindFirstChild("UpperTorso") :: BasePart?
	local shoulder = chest and chest:FindFirstChild("RightShoulderRigAttachment") :: Attachment?
	local arm = character:FindFirstChild("RightUpperArm")
	local hand = character:FindFirstChild("RightGripAttachment", true)
	if not (root and chest and shoulder and arm and hand) then
		return -- not an R15 body, or still loading
	end

	local target = Instance.new("Attachment")
	target.Name = "KnifeHandTarget"
	target.Parent = chest
	local control = Instance.new("IKControl")
	control.Name = "KnifeHandHold"
	control.Type = Enum.IKControlType.Transform
	control.ChainRoot = arm
	control.EndEffector = hand
	control.Target = target
	control.SmoothTime = 0
	control.Parent = humanoid

	local head = character:FindFirstChild("Head")
	local leftArm = character:FindFirstChild("LeftUpperArm")
	local style = STYLES[tool.Name] or STYLES.Knife
	local left, leftTarget = reachLeft(character, humanoid, chest, tool)
	holds[character] = {
		tool = tool,
		control = control,
		target = target,
		root = root,
		chest = chest,
		shoulder = shoulder.Position,
		scale = shoulder.Position.X / SHOULDER,
		waist = chest:FindFirstChild("Waist"),
		neck = head and head:FindFirstChild("Neck"),
		leftShoulder = leftArm and leftArm:FindFirstChild("LeftShoulder"),
		calm = 0,
		trail = tool:FindFirstChildWhichIsA("Trail", true),
		style = style,
		left = left,
		leftTarget = leftTarget,
		leftAmount = 0,
		strike = 0,
		keys = { style.rest },
		start = 0,
		length = 1,
		isChopping = false,
		from = style.rest,
		last = style.rest,
	}
end

local function getPose(first: Key, keys: { Key }, time: number): Key
	local from = first
	for _, to in keys do
		if time < to.time then
			local x = math.clamp((time - from.time) / (to.time - from.time), 0, 1)
			x = x * x * (3 - 2 * x)
			return {
				time = 0,
				hand = from.hand:Lerp(to.hand, x),
				turn = math.lerp(from.turn, to.turn, x),
				lean = math.lerp(from.lean, to.lean, x),
				tilt = math.lerp(from.tilt, to.tilt, x),
			}
		end
		from = to
	end
	return restAt(from, 0)
end

-- The amount is less than 1 while the weapon comes out of the backpack or goes back.
local function pose(character: Model, hold: Hold, amount: number, deltaTime: number)
	hold.control.Weight = amount
	local time = (os.clock() - hold.start) / hold.length
	local now = getPose(hold.from, hold.keys, time)
	hold.last = now
	local hand, turn, lean = now.hand, now.turn, now.lean
	if time < hold.keys[#hold.keys].time then
		hold.calm = 0
	else
		hold.calm += (1 - hold.calm) * math.min(1, deltaTime * SWING_SPEED)
	end
	if hold.leftShoulder and hold.style.swing > 0 then
		-- Against the left arm, as people walk, but less far: the weapon is heavy.
		local left = hold.leftShoulder.Transform:ToEulerAnglesXYZ() - LEFT_MIDDLE
		local angle = math.clamp(-left * hold.style.swing, -0.4, 0.4) * hold.calm
		hand = CFrame.Angles(angle, 0, 0) * hand
		hold.last = { time = 0, hand = hand, turn = turn, lean = lean, tilt = now.tilt }
	end
	-- The weapon goes where the body faces, however the animation turns the chest.
	local ahead = hold.chest.CFrame:ToObjectSpace(hold.root.CFrame).Rotation
	local weapon = CFrame.new(hold.shoulder) * ahead * (hand.Rotation + hand.Position * hold.scale)
	hold.target.CFrame = weapon * CFrame.Angles(-now.tilt, 0, 0)
	WeaponMotions.turnInHand(character, now.tilt)

	local second = hold.tool:FindFirstChild("SecondHand", true) :: Attachment?
	if hold.left and hold.leftTarget and second then
		local isHelping = hold.isChopping and time < hold.keys[#hold.keys].time
		local wanted = if isHelping then 1 else 0
		hold.leftAmount += (wanted - hold.leftAmount) * math.min(1, deltaTime * 12)
		hold.leftTarget.CFrame = weapon * hold.tool.Grip:ToObjectSpace(second.CFrame)
		hold.left.Weight = hold.leftAmount * amount
	end

	if hold.waist then
		hold.waist.Transform = CFrame.Angles(-lean, 0, 0) * CFrame.Angles(0, turn, 0) * hold.waist.Transform
	end
	if hold.neck then
		hold.neck.Transform = CFrame.Angles(0, -turn, 0) * CFrame.Angles(lean, 0, 0) * hold.neck.Transform
	end
	if hold.trail then
		hold.trail.Enabled = if hold.isChopping
			then time > CHOP_TRAIL and time < 1
			else hold.strike > 0 and time >= hold.style.trailStart and time < hold.style.trailTime
	end
end

-- Call this every frame before the physics step, where joints can be posed.
function KnifeHold.update(deltaTime: number)
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not character or not humanoid then
			continue
		end
		local tool = if humanoid.Health > 0 then character:FindFirstChildOfClass("Tool") else nil
		local weapon = tool and Weapons[tool.Name]
		local hold = holds[character]
		if hold and hold.tool ~= tool then
			release(character)
			hold = nil :: any
		end
		if tool and weapon and weapon.Melee and not hold then
			grab(character, humanoid, tool)
			hold = holds[character]
		end
		if hold then
			pose(character, hold, WeaponMotions.getHoldAmount(character), deltaTime)
		end
	end
	for character in holds do
		if not character:IsDescendantOf(workspace) then
			release(character)
		end
	end
end

local function begin(hold: Hold, keys: { Key }, length: number, isChopping: boolean)
	hold.from = hold.last
	hold.keys = keys
	hold.start = os.clock()
	hold.length = length
	hold.isChopping = isChopping
end

-- Returns the seconds until it hits.
function KnifeHold.strike(character: Model): number
	local hold = holds[character]
	if not hold then
		return 0
	end
	hold.strike = hold.strike % #hold.style.strikes + 1
	begin(hold, hold.style.strikes[hold.strike], 1, false)
	return hold.style.hitTime
end

-- One stroke at a tree, which hits after this many seconds.
function KnifeHold.chop(character: Model, length: number)
	local hold = holds[character]
	if hold then
		begin(hold, CHOP, length, true)
	end
end

return KnifeHold
