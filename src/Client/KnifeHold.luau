--!strict
-- Lets characters hold a knife ready in front of them and strike with it: a stab
-- and a slash, by turns. Works for every weapon with Melee in GameConfig.Weapons.
-- The right hand follows a point in front of the chest (inverse kinematics), so
-- the legs keep walking, also backwards. Runs on every client, for all
-- characters.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local WeaponMotions = require(script.Parent.WeaponMotions)
local Weapons = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig")).Weapons

local SHOULDER = 0.89 -- positions are for a body with shoulders this far out

-- One moment of a strike. The hand is seen from the right shoulder; the knife
-- points where the frame looks. Turn is how far the chest turns to the left and
-- lean how far it bends forward, to reach the zombie, in radians.
type Key = { time: number, hand: CFrame, turn: number, lean: number }

local function key(
	time: number,
	position: Vector3,
	yaw: number,
	pitch: number,
	roll: number,
	turn: number,
	lean: number
): Key
	return {
		time = time,
		hand = CFrame.new(position)
			* CFrame.Angles(0, math.rad(yaw), 0)
			* CFrame.Angles(math.rad(pitch), 0, 0)
			* CFrame.Angles(0, 0, math.rad(roll)),
		turn = math.rad(turn),
		lean = math.rad(lean),
	}
end

local REST = key(0, Vector3.new(-0.2, -0.65, -0.95), 18, 22, 0, 0, 0)
local function rest(time: number): Key
	return { time = time, hand = REST.hand, turn = REST.turn, lean = REST.lean }
end

local STRIKES: { { Key } } = {
	{ -- stab
		REST,
		key(0.1, Vector3.new(-0.3, 0.15, -2.15), 4, 0, 0, 42, 28),
		key(0.18, Vector3.new(-0.3, 0.15, -2.15), 4, 0, 0, 42, 28),
		rest(0.42),
	},
	{ -- slash, from the right to the left
		REST,
		key(0.07, Vector3.new(0.45, 0.25, -1.1), -50, 20, 60, -20, 0),
		key(0.15, Vector3.new(-0.3, 0.1, -2), 15, 0, 75, 30, 26),
		key(0.23, Vector3.new(-1.15, -0.35, -1.25), 75, -8, 75, 40, 16),
		rest(0.45),
	},
}
local TRAIL_TIME = 0.24 -- seconds the blade leaves a trail in a strike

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
	trail: Trail?,
	strike: number, -- which one of STRIKES
	strikeTime: number,
}
local holds: { [Model]: Hold } = {}

local KnifeHold = {}

-- Seconds from the start of a strike to the moment it hits.
KnifeHold.HIT_TIME = 0.1

local function release(character: Model)
	local hold = holds[character]
	if not hold then
		return
	end
	holds[character] = nil
	hold.control:Destroy()
	hold.target:Destroy()
	if hold.trail then
		hold.trail.Enabled = false
	end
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
		trail = tool:FindFirstChildWhichIsA("Trail", true),
		strike = #STRIKES, -- the first strike is a stab
		strikeTime = -math.huge,
	}
end

local function getPose(keys: { Key }, time: number): (CFrame, number, number)
	for i = 2, #keys do
		local from, to = keys[i - 1], keys[i]
		if time < to.time then
			local x = math.clamp((time - from.time) / (to.time - from.time), 0, 1)
			x = x * x * (3 - 2 * x)
			return from.hand:Lerp(to.hand, x), math.lerp(from.turn, to.turn, x), math.lerp(from.lean, to.lean, x)
		end
	end
	local last = keys[#keys]
	return last.hand, last.turn, last.lean
end

-- The amount is less than 1 while the knife comes out of the backpack or goes back.
local function pose(hold: Hold, amount: number)
	hold.control.Weight = amount
	local time = os.clock() - hold.strikeTime
	local hand, turn, lean = getPose(STRIKES[hold.strike], time)
	-- The knife goes where the body faces, however the animation turns the chest.
	local ahead = hold.chest.CFrame:ToObjectSpace(hold.root.CFrame).Rotation
	hold.target.CFrame = CFrame.new(hold.shoulder) * ahead * (hand.Rotation + hand.Position * hold.scale)
	if hold.waist then
		hold.waist.Transform = CFrame.Angles(-lean, 0, 0) * CFrame.Angles(0, turn, 0) * hold.waist.Transform
	end
	if hold.neck then
		hold.neck.Transform = CFrame.Angles(0, -turn, 0) * CFrame.Angles(lean, 0, 0) * hold.neck.Transform
	end
	if hold.trail then
		hold.trail.Enabled = time < TRAIL_TIME
	end
end

-- Call this every frame before the physics step, where joints can be posed.
function KnifeHold.update()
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
			pose(hold, WeaponMotions.getHoldAmount(character))
		end
	end
	for character in holds do
		if not character:IsDescendantOf(workspace) then
			release(character)
		end
	end
end

function KnifeHold.strike(character: Model)
	local hold = holds[character]
	if hold then
		hold.strike = hold.strike % #STRIKES + 1
		hold.strikeTime = os.clock()
	end
end

return KnifeHold
