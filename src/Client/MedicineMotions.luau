--!strict
-- The movements of the medicines: wrapping gauze around the left forearm, pouring
-- ethanol over the left hand, and taking vitamins out of their bottle. Client.EatDrink
-- calls these every frame. Each returns where the right and the left hand go,
-- seen from the body (X right, Y up, -Z forward), and how far the head leans
-- back in degrees. The strips, drops and pills are only on this client.
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local parts = ReplicatedStorage:WaitForChild("MedicineParts")

export type Use = {
	tool: Tool,
	handle: BasePart,
	scale: number,
	body: CFrame, -- the frame the positions are seen from
	rightHand: BasePart,
	leftHand: BasePart,
	leftGrip: Attachment,
	props: { [string]: BasePart }, -- made here, destroyed at the end
	restore: { [string]: () -> () }, -- undoes changes to the Tool at the end
	[any]: any,
}

local PALM = 0.2 -- studs from the middle of a bottle to the hand
local GAUZE_COLOR = Color3.fromRGB(247, 243, 232)
local ETHANOL_COLOR = Color3.fromRGB(150, 205, 240)

local function ramp(time: number, from: number, to: number): number
	local x = math.clamp((time - from) / (to - from), 0, 1)
	return x * x * (3 - 2 * x)
end

-- Where a hand is, from the way its fingers and its palm point.
local function handFrame(position: Vector3, fingers: Vector3, palm: Vector3, isLeft: boolean): CFrame
	local back = -fingers.Unit
	local side = if isLeft then palm else -palm
	side = (side - back * side:Dot(back)).Unit
	return CFrame.fromMatrix(position, side, back:Cross(side), back)
end

-- Keeps the thing in the right hand at a place, however the hand holds it.
local function setHeld(use: Use, held: CFrame, right: CFrame)
	local weld = use.rightHand:FindFirstChild("RightGrip") :: Weld?
	if weld then
		weld.C1 = held:ToObjectSpace(right)
	end
end

local function getProp(use: Use, name: string, create: () -> BasePart): BasePart
	local prop = use.props[name]
	if not prop then
		prop = create()
		prop.Name = name
		prop.CanCollide = false
		prop.CanTouch = false
		prop.CanQuery = false
		prop.Massless = true
		use.props[name] = prop
		prop.Parent = use.tool.Parent
	end
	return prop
end

local function newPart(shape: Enum.PartType, size: Vector3, color: Color3, transparency: number): () -> BasePart
	return function()
		local part = Instance.new("Part")
		part.Shape = shape
		part.Size = size
		part.Color = color
		part.Transparency = transparency
		part.Material = Enum.Material.SmoothPlastic
		part.CastShadow = false
		part.Anchored = true
		return part
	end
end

local function remove(use: Use, name: string)
	local prop = use.props[name]
	if prop then
		prop:Destroy()
		use.props[name] = nil :: any
	end
end

local MedicineMotions = {}

-- Gauze -----------------------------------------------------------------------

local WRAP_START, WRAP_END = 0.5, 4.4
local TURNS = 5
local ARM_HAND = Vector3.new(0.2, 0, -1.5) -- the left hand, held in front of the chest
local ARM_FINGERS = Vector3.new(0.82, 0.12, -0.55).Unit
local ARM_UP = (Vector3.yAxis - ARM_FINGERS * ARM_FINGERS.Y).Unit
local ARM_FRONT = ARM_UP:Cross(ARM_FINGERS).Unit * -1
local ARM_MIDDLE = 0.585 -- from the hand back to the middle of the forearm, in forearm lengths
-- The turns, from the middle of the forearm: the first one is near the wrist.
local FIRST_TURN, NEXT_TURN = -0.36, 0.11
local TURN_WIDTH, TURN_SIZE = 0.2, 1.32 -- in forearm lengths, and in arm widths (jackets are wide)
local ROLL_SIZE = 1.25 -- the roll is a bit bigger in the hand, to be seen better

function MedicineMotions.Wrap(use: Use, time: number, _mouth: Vector3): ...any
	local scale = use.scale
	local arm = (use.tool.Parent :: Instance):FindFirstChild("LeftLowerArm") :: BasePart?
	if not arm then
		return nil
	end
	local length = arm.Size.Y
	local width = math.max(arm.Size.X, arm.Size.Z)
	local progress = math.clamp((time - WRAP_START) / (WRAP_END - WRAP_START), 0, 1)
	local angle = progress * TURNS * 2 * math.pi

	local left = handFrame(ARM_HAND * scale, ARM_FINGERS, Vector3.new(0.5, 0, 0.86), true)
	-- The roll goes over the arm, down in front of it and back up behind it, where
	-- there is less room.
	local turnPlace = FIRST_TURN + NEXT_TURN * (progress * TURNS - 0.5)
	local front = math.sin(angle)
	local reach = width * 0.6 + 0.2
	local radial = ARM_UP * math.cos(angle) + ARM_FRONT * front * (if front > 0 then 1 else 0.6)
	local roll = ARM_HAND * scale - ARM_FINGERS * length * (ARM_MIDDLE + turnPlace) + radial * reach
	local offset = (radial.Unit * 0.5 + Vector3.new(0.75, 0.3, -0.2)).Unit * 0.26
	local right = handFrame(roll + offset, Vector3.new(-0.6, 0.05, -0.8), Vector3.new(-0.8, -0.2, 0.5) - offset, false)
	local axis = CFrame.fromMatrix(roll, ARM_FRONT, ARM_FINGERS, ARM_FRONT:Cross(ARM_FINGERS))
	setHeld(use, axis * CFrame.Angles(0, angle, 0), right)

	-- The roll gets smaller while the arm gets its bandage.
	local handle = use.handle
	if not use.restore.Roll then
		local size = handle.Size
		use.rollSize = size
		use.restore.Roll = function()
			handle.Size = size
		end
	end
	local thickness = ROLL_SIZE * (1 - 0.5 * progress)
	handle.Size = use.rollSize * Vector3.new(thickness, 1, thickness)

	local turn = math.floor(progress * TURNS) -- turns that are done
	for i = 1, TURNS do
		if progress <= 0 or i > turn + 1 then
			break
		end
		local ring = getProp(use, `GauzeTurn{i}`, function()
			local part = parts.GauzeTurn:Clone()
			local size = width * (TURN_SIZE + 0.02 * (i % 2))
			part.Size = Vector3.new(size, length * TURN_WIDTH, size)
			local height = length * (FIRST_TURN + NEXT_TURN * (i - 1))
			local weld = Instance.new("Weld")
			weld.Part0 = arm
			weld.Part1 = part
			weld.C0 = CFrame.new(0, height, 0) * CFrame.Angles(0, i * 2, math.rad(if i % 2 == 0 then 9 else -7))
			weld.Parent = part
			return part
		end)
		-- It appears while the roll goes around for the first time.
		ring.Transparency = 1 - math.clamp((progress * TURNS - (i - 1)) * 2, 0, 1)
	end

	-- The loose piece between the arm and the roll.
	if progress > 0 and progress < 1 then
		local strip = getProp(use, "GauzeStrip", newPart(Enum.PartType.Block, Vector3.one * 0.1, GAUZE_COLOR, 0))
		local middle = arm.CFrame * Vector3.new(0, length * turnPlace, 0)
		local away = handle.Position - middle
		local axisWorld = arm.CFrame.UpVector
		away -= axisWorld * away:Dot(axisWorld)
		if away.Magnitude > 0.05 then
			local from = middle + axisWorld:Cross(away.Unit) * width * TURN_SIZE / 2
			local to = handle.Position + axisWorld:Cross(away.Unit) * handle.Size.X * 0.45
			local line = to - from
			strip.Size = Vector3.new(length * TURN_WIDTH, 0.02, line.Magnitude)
			local back = -line.Unit
			local side = (axisWorld - back * axisWorld:Dot(back)).Unit
			strip.CFrame = CFrame.fromMatrix((from + to) / 2, side, back:Cross(side), back)
		end
	else
		remove(use, "GauzeStrip")
	end
	return right, left, -14
end

-- Bottles ---------------------------------------------------------------------

-- The right hand holds the bottle upright, and from above while it is tipped
-- over. tipped goes from 0 to 1.
local function holdBottle(use: Use, rest: CFrame, over: CFrame, tipped: number, arm: Vector3): CFrame
	local bottle = rest:Lerp(over, tipped)
	local side = arm:Cross(over.UpVector).Unit
	local holding = CFrame.fromMatrix(over.Position + side * PALM, side, side:Cross(arm), -arm)
	local right = (rest * use.tool.Grip):Lerp(holding, tipped)
	setHeld(use, bottle, right)
	return right
end

-- A bottle that lies above the open left hand, with its opening at a point.
local function tipOver(opening: Vector3, degrees: number, height: number): CFrame
	return CFrame.new(opening) * CFrame.Angles(0, 0, math.rad(degrees)) * CFrame.new(0, -height, 0)
end

-- Ethanol ---------------------------------------------------------------------

local POUR_FROM, POUR_TO = 1.35, 3.1
local POUR_REST = Vector3.new(0.35, -0.05, -1.1)
local POUR_HAND = Vector3.new(-0.25, -0.35, -1.2)
local POUR_ARM = Vector3.new(-0.6, -0.1, -0.8).Unit -- the right forearm meanwhile
local HINGE = CFrame.new(0.12, -0.05, 0) -- of the lid, away from the left hand
local DROPS = 7

function MedicineMotions.Pour(use: Use, time: number, _mouth: Vector3): ...any
	local scale = use.scale
	local opening = use.handle:FindFirstChild("Opening") :: Attachment?
	local lid = use.handle:FindFirstChild("LidWeld") :: Weld?
	local liquid = use.tool:FindFirstChild("Liquid") :: BasePart?
	local liquidWeld = use.handle:FindFirstChild("LiquidWeld") :: Weld?
	if not opening or not lid or not liquid or not liquidWeld then
		return nil
	end
	if not use.restore.Bottle then
		local lidRest, liquidRest, size = lid.C0, liquidWeld.C0, liquid.Size
		use.lidRest, use.liquidRest, use.liquidSize = lidRest, liquidRest, size
		use.restore.Bottle = function()
			lid.C0 = lidRest
			liquidWeld.C0 = liquidRest
			liquid.Size = size
		end
	end

	local tipped = ramp(time, 0.85, POUR_FROM) * (1 - ramp(time, POUR_TO, 3.6))
	local open = ramp(time, 0.45, 0.75) * (1 - ramp(time, 3.7, 4))
	lid.C0 = use.lidRest * HINGE * CFrame.Angles(0, 0, math.rad(-140) * open) * HINGE:Inverse()

	local sway = Vector3.new(0.05 * math.sin(time * 5), 0, 0.07 * math.sin(time * 3.4)) * tipped
	local over = tipOver(POUR_HAND * scale + Vector3.new(0.05, 0.85, 0) + sway, 122, opening.Position.Y)
	local right = holdBottle(use, CFrame.new(POUR_REST * scale), over, tipped, POUR_ARM)

	-- The left hand lies open below it and turns a little, then shakes it off.
	local shake = ramp(time, 3.45, 3.6) * (1 - ramp(time, 4.3, 4.6))
	local turn = 0.35 * math.sin(time * 3) * tipped + 0.45 * math.sin(time * 22) * shake
	local left = handFrame(
		POUR_HAND * scale + Vector3.new(0, 0.08 * math.sin(time * 22 + 1) * shake, 0),
		Vector3.new(0.45, 0.05, -0.9),
		Vector3.new(turn, 1, 0.15),
		true
	)

	local poured = math.clamp((time - POUR_FROM) / (POUR_TO - POUR_FROM), 0, 1)
	local full = use.liquidSize.X
	local height = full * (1 - 0.85 * poured)
	liquid.Size = Vector3.new(height, use.liquidSize.Y, use.liquidSize.Z)
	liquidWeld.C0 = use.liquidRest * CFrame.new(-(full - height) / 2, 0, 0) -- X points up in it

	if time > POUR_FROM - 0.1 and time < POUR_TO + 0.1 then
		local from = opening.WorldPosition
		local palm = use.leftHand.CFrame * use.leftGrip.CFrame * Vector3.new(0.08, 0, 0)
		local stream = getProp(use, "Stream", newPart(Enum.PartType.Cylinder, Vector3.one * 0.06, ETHANOL_COLOR, 0.25))
		local line = palm - from
		local width = 0.07 + 0.012 * math.sin(time * 40)
		stream.Size = Vector3.new(line.Magnitude, width, width)
		stream.CFrame = CFrame.lookAlong((from + palm) / 2, line) * CFrame.Angles(0, math.pi / 2, 0)
		for i = 1, DROPS do
			local drop = getProp(use, `Drop{i}`, newPart(Enum.PartType.Ball, Vector3.one * 0.055, ETHANOL_COLOR, 0.2))
			local age = (time * 2.2 + i / DROPS) % 1
			local way = i * 2.4
			drop.Position = palm
				+ Vector3.new(math.cos(way) * 0.45 * age, 0.5 * age - 1.9 * age * age, math.sin(way) * 0.45 * age)
		end
	else
		remove(use, "Stream")
		for i = 1, DROPS do
			remove(use, `Drop{i}`)
		end
	end
	return right, left, -16
end

-- Vitamins --------------------------------------------------------------------

local PILLS_REST = Vector3.new(0.1, -0.1, -1.1)
local PILLS_HAND = Vector3.new(-0.2, -0.3, -1.15)
local PILLS_ARM = Vector3.new(-0.6, -0.1, -0.8).Unit
local CAP_OFF = 0.95
local SWALLOW = 3.15
local FALLS = { 1.82, 1.98, 2.12 } -- when each pill falls out of the bottle
local FALL_TIME = 0.16

-- The cap flies away, because the bottle is empty afterwards.
local function throwCap(use: Use)
	local cap = use.tool:FindFirstChild("Cap") :: BasePart?
	if use.restore.Cap or not cap then
		return
	end
	use.restore.Cap = function()
		cap.LocalTransparencyModifier = 0
	end
	local thrown = cap:Clone()
	thrown.CanCollide = false
	thrown.Parent = workspace
	thrown.AssemblyLinearVelocity = use.body:VectorToWorldSpace(Vector3.new(-7, 9, -5))
	thrown.AssemblyAngularVelocity = Vector3.new(9, 4, 12)
	Debris:AddItem(thrown, 0.7)
	cap.LocalTransparencyModifier = 1
end

function MedicineMotions.Pills(use: Use, time: number, mouth: Vector3): ...any
	local scale = use.scale
	local opening = use.handle:FindFirstChild("Opening") :: Attachment?
	local cap = use.handle:FindFirstChild("CapWeld") :: Weld?
	if not opening or not cap then
		return nil
	end

	local rest = CFrame.new(PILLS_REST * scale)
	local tipped = ramp(time, 1.25, 1.75) * (1 - ramp(time, 2.3, 2.75))
	local rattle = 0.06 * math.sin(time * 26) * ramp(time, 1.7, 1.8) * (1 - ramp(time, 2.2, 2.3))
	local over = tipOver(PILLS_HAND * scale + Vector3.new(0.05, 0.62 + rattle, 0), 118, opening.Position.Y)
	local right = holdBottle(use, rest, over, tipped, PILLS_ARM)

	-- The left hand turns the cap, lies open below the bottle and goes to the mouth.
	local turn = 50 * ramp(time, 0.35, CAP_OFF)
	local atCap = rest * cap.C0 * CFrame.Angles(0, math.rad(-60 + turn), 0) * CFrame.new(-0.16, 0.02, 0.05)
	local open = handFrame(PILLS_HAND * scale, Vector3.new(0.45, 0.05, -0.9), Vector3.new(0.1, 1, 0.1), true)
	local atMouth = handFrame(mouth + Vector3.new(-0.06, -0.06, -0.16), Vector3.new(0.75, 0.6, -0.1), Vector3.new(0.1, 0.15, 1), true)
	local left = atCap:Lerp(open, ramp(time, CAP_OFF, 1.45))
	left = left:Lerp(atMouth, ramp(time, 2.35, SWALLOW - 0.2))
	left = left:Lerp(open, ramp(time, SWALLOW + 0.35, 4.3))
	if time > CAP_OFF then
		throwCap(use)
	end

	for i, fall in FALLS do
		local name = `Pill{i}`
		if time < fall or time > SWALLOW then
			remove(use, name)
			continue
		end
		local pill = getProp(use, name, function()
			local part = parts.Pill:Clone()
			part.Size *= 1.2 -- a bit easier to see
			part.Anchored = true
			return part
		end)
		local side = i - 2
		local inHand = use.leftHand.CFrame
			* use.leftGrip.CFrame
			* CFrame.new(0.1, 0.08 * side, 0.04 * (i % 2))
			* CFrame.Angles(0, 0.6 * side, math.pi / 2)
		local fallen = math.clamp((time - fall) / FALL_TIME, 0, 1)
		pill.CFrame = CFrame.new(opening.WorldPosition):Lerp(inHand, fallen * fallen)
	end

	local back = ramp(time, SWALLOW - 0.25, SWALLOW + 0.15) * (1 - ramp(time, 3.8, 4.3))
	return right, left, -10 * (1 - ramp(time, 2.35, 2.9)) + 24 * back
end

-- Called when the character is done, or stops earlier.
function MedicineMotions.finish(use: Use)
	for _, prop in use.props do
		prop:Destroy()
	end
	table.clear(use.props)
	for _, undo in use.restore do
		undo()
	end
	table.clear(use.restore)
end

return MedicineMotions
