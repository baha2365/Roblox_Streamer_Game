--!strict
-- Lets characters hold long guns with both hands. A gun is a long one if its
-- Handle has a "LeftGrip" attachment, the place for the left hand. The arms
-- follow two points in front of the chest (inverse kinematics), so no gun needs
-- animations of its own. If the gun has a "PumpWeld", the left hand pumps after
-- every shot. While a character reloads, both arms go where Client.ReloadMotions says,
-- also with a pistol. Runs on every client, for all characters.
local Players = game:GetService("Players")

local ReloadMotions = require(script.Parent.ReloadMotions)
local WeaponMotions = require(script.Parent.WeaponMotions)

-- The chest turns a bit to the right, so the left hand reaches the front.
local TWIST = math.rad(30)
-- The right hand from the right shoulder, on a body whose shoulders are 0.89
-- studs from the middle.
local HAND_OFFSET = Vector3.new(-0.27, -0.43, -0.85)
local SHOULDER = 0.89

local KICK_TIME = 0.18
local KICK_BACK = 0.2 -- studs the gun jumps back
local PUMP_DELAY = 0.3 -- seconds after the shot
local PUMP_TIME = 0.4
local PUMP_LENGTH = 0.26 -- studs

type Hold = {
	tool: Tool,
	right: IKControl,
	left: IKControl,
	rightTarget: Attachment,
	leftTarget: Attachment,
	root: BasePart,
	chest: BasePart,
	rest: Vector3, -- the right hand, seen from the chest
	reach: CFrame?, -- the left hand, seen from the right one; nil for a pistol
	scale: number,
	waist: any,
	neck: any,
	pump: Weld?,
	pumpRest: CFrame,
	shotTime: number,
	kick: number,
}
local holds: { [Model]: Hold } = {}

local TwoHandHold = {}

local function release(character: Model)
	local hold = holds[character]
	if not hold then
		return
	end
	holds[character] = nil
	for _, instance in { hold.right, hold.left, hold.rightTarget, hold.leftTarget } :: { Instance } do
		instance:Destroy()
	end
	if hold.pump then
		hold.pump.C0 = hold.pumpRest
	end
end

local function createControl(name: string, humanoid: Humanoid, root: Instance, hand: Instance, target: Attachment): IKControl
	local control = Instance.new("IKControl")
	control.Name = name
	control.Type = Enum.IKControlType.Transform
	control.ChainRoot = root
	control.EndEffector = hand
	control.Target = target
	control.SmoothTime = 0
	control.Parent = humanoid
	return control
end

local function grab(character: Model, humanoid: Humanoid, tool: Tool, grip: Attachment?)
	local root = humanoid.RootPart
	local chest = character:FindFirstChild("UpperTorso") :: BasePart?
	local shoulder = chest and chest:FindFirstChild("RightShoulderRigAttachment") :: Attachment?
	local rightArm = character:FindFirstChild("RightUpperArm")
	local leftArm = character:FindFirstChild("LeftUpperArm")
	local rightHand = character:FindFirstChild("RightGripAttachment", true)
	local leftHand = character:FindFirstChild("LeftGripAttachment", true)
	if not (root and chest and shoulder and rightArm and leftArm and rightHand and leftHand) then
		return -- not an R15 body, or still loading
	end

	local rightTarget = Instance.new("Attachment")
	rightTarget.Name = "RightHandTarget"
	rightTarget.Parent = chest
	local leftTarget = Instance.new("Attachment")
	leftTarget.Name = "LeftHandTarget"
	leftTarget.Parent = chest

	local scale = shoulder.Position.X / SHOULDER
	local head = character:FindFirstChild("Head")
	local pump = tool:FindFirstChild("PumpWeld", true) :: Weld?
	holds[character] = {
		tool = tool,
		right = createControl("RightHandHold", humanoid, rightArm, rightHand, rightTarget),
		left = createControl("LeftHandHold", humanoid, leftArm, leftHand, leftTarget),
		rightTarget = rightTarget,
		leftTarget = leftTarget,
		root = root,
		chest = chest,
		rest = shoulder.Position + HAND_OFFSET * scale,
		reach = if grip then tool.Grip:Inverse() * grip.CFrame else nil,
		scale = scale,
		waist = chest:FindFirstChild("Waist"),
		neck = head and head:FindFirstChild("Neck"),
		pump = pump,
		pumpRest = if pump then pump.C0 else CFrame.identity,
		shotTime = -math.huge,
		kick = 0,
	}
end

-- The amount is less than 1 while the gun comes out of the backpack or goes back.
local function pose(character: Model, hold: Hold, amount: number)
	hold.right.Weight = amount
	hold.left.Weight = amount
	local since = os.clock() - hold.shotTime
	local kick = math.clamp(1 - since / KICK_TIME, 0, 1) ^ 2
	-- The gun points where the body faces, however the animation turns the chest.
	local ahead = hold.chest.CFrame:ToObjectSpace(hold.root.CFrame).Rotation
	local hand = CFrame.new(hold.rest) * ahead * CFrame.new(0, 0, KICK_BACK * kick) * CFrame.Angles(hold.kick * kick, 0, 0)

	local slide = CFrame.identity
	if hold.pump then
		local progress = math.clamp((since - PUMP_DELAY) / PUMP_TIME, 0, 1)
		local back = math.max(math.sin(math.pi * progress), ReloadMotions.getPump(character))
		slide = CFrame.new(0, 0, PUMP_LENGTH * back)
		hold.pump.C0 = slide * hold.pumpRest
	end
	local reach = if hold.reach then slide * hold.reach else nil
	hold.rightTarget.CFrame, hold.leftTarget.CFrame = ReloadMotions.pose(character, hand, reach, ahead, hold.scale)

	if hold.waist then
		hold.waist.Transform = CFrame.Angles(0, -TWIST * amount, 0) * hold.waist.Transform
	end
	if hold.neck then
		hold.neck.Transform = CFrame.Angles(0, TWIST * amount, 0) * hold.neck.Transform
	end
end

-- Call this every frame before the physics step, where joints can be posed.
function TwoHandHold.update()
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not character or not humanoid then
			continue
		end
		local tool = if humanoid.Health > 0 then character:FindFirstChildOfClass("Tool") else nil
		local grip = tool and tool:FindFirstChild("LeftGrip", true) :: Attachment?
		local hold = holds[character]
		if hold and hold.tool ~= tool then
			release(character)
			hold = nil :: any
		end
		local isReloading = ReloadMotions.update(character, tool)
		if hold and not hold.reach and not isReloading then
			release(character)
			hold = nil :: any
		end
		if tool and (grip or isReloading) and not hold then
			grab(character, humanoid, tool, grip)
			hold = holds[character]
		end
		if hold then
			local share = if hold.reach then 1 else ReloadMotions.getWeight(character)
			pose(character, hold, WeaponMotions.getHoldAmount(character) * share)
		end
	end
	for character in holds do
		if not character:IsDescendantOf(workspace) then
			ReloadMotions.update(character, nil)
			release(character)
		end
	end
end

-- Plays a shot. False if the character doesn't hold a long gun.
function TwoHandHold.shoot(character: Model, kick: number): boolean
	local hold = holds[character]
	if hold then
		hold.shotTime = os.clock()
		hold.kick = kick
	end
	return hold ~= nil
end

return TwoHandHold
