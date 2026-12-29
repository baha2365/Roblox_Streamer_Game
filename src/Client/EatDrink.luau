--!strict
-- Moves the arms and head of characters that eat, drink or use a medicine (those
-- movements are in Client.MedicineMotions). Whoever has an item
-- of GameConfig.Items in the hand is using it, so that is all this looks at. The
-- hands follow points in front of the body (inverse kinematics) and find the
-- mouth of any avatar; the legs keep walking. Runs on every client, for all
-- characters.
local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local GameConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig"))
local MedicineMotions = require(script.Parent.MedicineMotions)

-- The times below are for a motion of this many seconds. Another UseTime makes
-- all of it faster or slower.
local MOTION_TIME = 5
local BLEND_TIME = 0.35 -- to raise the arms, and to lower them at the end
local SHOULDER = 0.89 -- positions are for a body with shoulders this far out

-- Eating: the spoon goes to the can and to the mouth, once for each bite.
local CAN = Vector3.new(-0.3, -0.25, -1.05)
local CAN_TURN = math.rad(255) -- the open lid points to the left, away from the spoon
local FIRST_BITE = 0.35
local BITE_TIME = 1.4
local BITES = 3
local SPOON_IN_CAN = Vector3.new(-0.6, -0.72, 0.25)
local SPOON_IN_MOUTH = Vector3.new(-0.8, 0.05, 0.6)

-- Drinking: the left hand takes the cap off, and puts it back at the end.
local BOTTLE = Vector3.new(0.1, -0.1, -1.1)
local DRINKING_ARM = Vector3.new(-0.6, 0.6, -0.53) -- where the forearm points then
local PALM = 0.2 -- studs from the middle of the bottle to the hand
local CAP_OFF = 0.95
local CAP_ON = 4.35
local FREE_HAND = CFrame.new(-0.75, -0.6, -0.75) * CFrame.Angles(0, math.rad(-20), 0)

type Use = {
	tool: Tool,
	handle: BasePart,
	motion: string,
	duration: number,
	start: number,
	scale: number,
	root: BasePart,
	chest: BasePart,
	head: BasePart,
	neck: any,
	rightHand: BasePart,
	leftHand: BasePart,
	leftGrip: Attachment,
	right: IKControl,
	left: IKControl,
	rightTarget: Attachment,
	leftTarget: Attachment,
	cap: Weld?,
	capRest: CFrame,
	capInHand: CFrame?,
	body: CFrame,
	props: { [string]: BasePart },
	restore: { [string]: () -> () },
	[any]: any,
}
local uses: { [Model]: Use } = {}

local player = Players.LocalPlayer

local EatDrink = {}

-- Goes from 0 to 1 between two times, softly.
local function ramp(time: number, from: number, to: number): number
	local x = math.clamp((time - from) / (to - from), 0, 1)
	return x * x * (3 - 2 * x)
end

local function createControl(name: string, humanoid: Humanoid, root: Instance, hand: Instance, target: Attachment): IKControl
	local control = Instance.new("IKControl")
	control.Name = name
	control.Type = Enum.IKControlType.Transform
	control.ChainRoot = root
	control.EndEffector = hand
	control.Target = target
	control.SmoothTime = 0
	control.Weight = 0
	control.Parent = humanoid
	return control
end

local function begin(character: Model, humanoid: Humanoid, tool: Tool)
	local root = humanoid.RootPart
	local chest = character:FindFirstChild("UpperTorso") :: BasePart?
	local head = character:FindFirstChild("Head") :: BasePart?
	local shoulder = chest and chest:FindFirstChild("RightShoulderRigAttachment") :: Attachment?
	local rightArm = character:FindFirstChild("RightUpperArm")
	local leftArm = character:FindFirstChild("LeftUpperArm")
	local rightGrip = character:FindFirstChild("RightGripAttachment", true)
	local leftGrip = character:FindFirstChild("LeftGripAttachment", true) :: Attachment?
	local handle = tool:FindFirstChild("Handle") :: BasePart?
	if not (root and chest and head and shoulder and rightArm and leftArm and rightGrip and leftGrip and handle) then
		return -- not an R15 body, or still loading
	end

	local rightTarget = Instance.new("Attachment")
	rightTarget.Name = "RightHandTarget"
	rightTarget.Parent = chest
	local leftTarget = Instance.new("Attachment")
	leftTarget.Name = "LeftHandTarget"
	leftTarget.Parent = chest

	local item = GameConfig.Items[tool.Name]
	local cap = tool:FindFirstChild("CapWeld", true) :: Weld?
	uses[character] = {
		tool = tool,
		handle = handle,
		motion = item.Motion,
		duration = item.UseTime,
		start = os.clock(),
		scale = shoulder.Position.X / SHOULDER,
		root = root,
		chest = chest,
		head = head,
		neck = head:FindFirstChild("Neck"),
		rightHand = rightGrip.Parent :: BasePart,
		leftHand = leftGrip.Parent :: BasePart,
		leftGrip = leftGrip,
		right = createControl("RightHandHold", humanoid, rightArm, rightGrip, rightTarget),
		left = createControl("LeftHandHold", humanoid, leftArm, leftGrip, leftTarget),
		rightTarget = rightTarget,
		leftTarget = leftTarget,
		cap = cap,
		capRest = if cap then cap.C0 else CFrame.identity,
		capInHand = nil,
		body = chest.CFrame,
		props = {},
		restore = {},
	}
end

local function setCap(use: Use, inHand: CFrame?)
	local cap = use.cap
	if not cap or (inHand ~= nil) == (use.capInHand ~= nil) then
		return
	end
	use.capInHand = inHand
	cap.Part0 = if inHand then use.leftHand else use.handle
	cap.C0 = if inHand then use.leftGrip.CFrame * inHand else use.capRest
end

local function setBite(use: Use, visible: boolean)
	local bite = use.tool:FindFirstChild("Bite") :: BasePart?
	if bite then
		bite.Transparency = if visible then 0 else 1
	end
end

local function finish(character: Model)
	local use = uses[character]
	if not use then
		return
	end
	uses[character] = nil
	setCap(use, nil)
	setBite(use, false)
	MedicineMotions.finish(use :: any)
	for _, instance in { use.right, use.left, use.rightTarget, use.leftTarget } :: { Instance } do
		instance:Destroy()
	end
end

-- These return where the right and the left hand go, seen from the body, and how
-- far the head leans back in degrees.

local function eat(use: Use, time: number, mouth: Vector3): ...any
	local can = use.tool:FindFirstChild("Can")
	local canWeld = can and can:FindFirstChild("LeftHandWeld") :: Weld?
	local food = can and can:FindFirstChild("Food") :: Attachment?
	local tip = use.handle:FindFirstChild("Tip") :: Attachment?
	if not canWeld or not food or not tip then
		return nil
	end

	local center = CAN * use.scale
	local left = CFrame.new(center) * CFrame.Angles(0, CAN_TURN, 0) * canWeld.C1

	local bite = math.clamp(math.floor((time - FIRST_BITE) / BITE_TIME), 0, BITES - 1)
	local since = time - FIRST_BITE - bite * BITE_TIME
	local up = ramp(since, 0.4, 0.8) -- 0 in the can, 1 in the mouth
	if since > 1.05 then
		up = 1 - ramp(since, 1.05, 1.4)
	end
	local stir = 0.06 * math.sin(math.clamp(since / 0.4, 0, 1) * 2 * math.pi)

	local function spoon(position: Vector3, direction: Vector3): CFrame
		return CFrame.lookAlong(position, direction) * CFrame.new(-tip.Position)
	end
	local inCan = spoon(center + food.Position + Vector3.new(stir, 0, 0), SPOON_IN_CAN)
	local inMouth = spoon(mouth, SPOON_IN_MOUTH)
	local lift = Vector3.new(0, 0.15 * math.sin(math.pi * up), 0)
	local right = (inCan:Lerp(inMouth, up) + lift) * use.tool.Grip

	setBite(use, since > 0.3 and since < 1)
	local chew = if since > 1 or bite > 0 and since < 0.4 then 3 * math.sin(time * 16) else 0
	return right, left, -14 + 14 * up + chew
end

local function drink(use: Use, time: number, mouth: Vector3): ...any
	local opening = use.handle:FindFirstChild("Opening") :: Attachment?
	if not opening then
		return nil
	end
	local up = ramp(time, 1.1, 1.7) * (1 - ramp(time, 3.3, 3.9))
	local gulp = if time > 1.7 and time < 3.3 then math.sin((time - 1.7) * 2 * math.pi / 0.53) else 0

	local rest = CFrame.new(BOTTLE * use.scale)
	-- The bottle tips over further while it gets emptier.
	local tilt = math.rad(94 + 14 * ramp(time, 1.7, 3.2) + 2 * gulp)
	local atMouth = CFrame.new(mouth) * CFrame.Angles(tilt, 0, 0) * CFrame.new(-opening.Position)
	local bottle = CFrame.new(rest.Position:Lerp(atMouth.Position, up)) * CFrame.Angles(tilt * up, 0, 0)
	-- At the mouth the hand reaches around the bottle from the side, because the
	-- wrist can't bend that far.
	local arm = DRINKING_ARM.Unit
	local side = arm:Cross(atMouth.UpVector).Unit
	local holding = CFrame.fromMatrix(atMouth.Position + side * PALM, side, side:Cross(arm), -arm)
	local right = (rest * use.tool.Grip):Lerp(holding, up)
	local weld = use.rightHand:FindFirstChild("RightGrip") :: Weld?
	if weld then
		weld.C1 = bottle:ToObjectSpace(right)
	end

	-- Around the cap, turning it: open one way, close the other.
	local turn = 50 * (ramp(time, 0.35, CAP_OFF) - ramp(time, CAP_ON - 0.3, CAP_ON + 0.3))
	local capFrame = rest * use.capRest
	local atCap = capFrame * CFrame.Angles(0, math.rad(-60 + turn), 0) * CFrame.new(-0.12, 0.02, 0.05)
	local pull = ramp(time, CAP_OFF, CAP_OFF + 0.2) * (1 - ramp(time, CAP_ON - 0.2, CAP_ON))
	local away = ramp(time, CAP_OFF + 0.1, 1.6) * (1 - ramp(time, 3.7, CAP_ON - 0.1))
	local free = CFrame.new(FREE_HAND.Position * use.scale) * FREE_HAND.Rotation
	local left = (atCap + Vector3.new(0, 0.2 * pull, 0)):Lerp(free, away)

	if time > CAP_OFF and time < CAP_ON then
		if not use.capInHand then
			setCap(use, atCap:ToObjectSpace(capFrame))
		end
	else
		setCap(use, nil)
	end
	return right, left, -8 * (1 - up) + 22 * up + 2 * gulp
end

local motions: { [string]: (Use, number, Vector3) -> ...any } = {
	Eat = eat,
	Drink = drink,
	Wrap = MedicineMotions.Wrap :: any,
	Pour = MedicineMotions.Pour :: any,
	Pills = MedicineMotions.Pills :: any,
}

local function pose(use: Use)
	local time = (os.clock() - use.start) / use.duration * MOTION_TIME
	local weight = ramp(time, 0, BLEND_TIME) * (1 - ramp(time, MOTION_TIME - BLEND_TIME, MOTION_TIME))

	-- The arms work in front of the body, however the animation turns the chest.
	local body = CFrame.new(use.chest.Position) * use.root.CFrame.Rotation
	use.body = body
	local size = use.head.Size
	local mouth = body:PointToObjectSpace(use.head.CFrame * Vector3.new(0, -0.22 * size.Y, -0.52 * size.Z))

	local motion = motions[use.motion]
	if not motion then
		return
	end
	local right, left, lean = motion(use, time, mouth)
	if not right then
		return
	end
	local toChest = use.chest.CFrame:ToObjectSpace(body)
	use.rightTarget.CFrame = toChest * right
	use.leftTarget.CFrame = toChest * left
	use.right.Weight = weight
	use.left.Weight = weight
	if use.neck then
		use.neck.Transform = CFrame.Angles(math.rad(lean) * weight, 0, 0) * use.neck.Transform
	end
end

-- Loads the looks of the items early, or they are invisible at first.
local function preload(character: Model)
	local backpack = player:WaitForChild("Backpack")
	for _, name in GameConfig.StartingItems do
		local tool = backpack:WaitForChild(name, 10)
		if tool and character.Parent then
			ContentProvider:PreloadAsync({ tool })
		end
	end
end

local function update()
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not character or not humanoid then
			continue
		end
		local tool = if humanoid.Health > 0 then character:FindFirstChildOfClass("Tool") else nil
		local use = uses[character]
		if use and use.tool ~= tool then
			finish(character)
			use = nil :: any
		end
		if tool and not use and GameConfig.Items[tool.Name] then
			begin(character, humanoid, tool)
			use = uses[character]
		end
		if use then
			pose(use)
		end
	end
	for character in uses do
		if not character:IsDescendantOf(workspace) then
			finish(character)
		end
	end
end

function EatDrink.start()
	player.CharacterAdded:Connect(preload)
	if player.Character then
		task.spawn(preload, player.Character)
	end
	-- Joints can be posed right before the physics step.
	RunService.PreSimulation:Connect(update)
end

return EatDrink
