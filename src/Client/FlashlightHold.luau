--!strict
-- Shows the flashlights of all characters, their light, and how a battery is
-- switched. What is going on is decided in Server.FlashlightService.
--
-- The left hand holds the flashlight, so the right one is free for the pistol, the
-- knife or nothing. A long gun needs both hands: then the flashlight is on the
-- side of the gun. While the hands eat, heal, reload a pistol, work with wood or use furniture, it hangs on the
-- chest, and the light stays on. The arms follow points in front of the body
-- (inverse kinematics), like in KnifeHold and EatDrink.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local FloorView = require(script.Parent.FloorView)
local GameConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig"))
local Work = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Work"))
local Config = GameConfig.Flashlight

local SHOULDER = 0.89 -- positions are for a body with shoulders this far out
local TILT = CFrame.Angles(-math.rad(Config.Tilt), 0, 0)

local IN_HAND = Vector3.new(0.12, -0.62, -0.98) -- from the left shoulder
local ON_GUN = Vector3.new(-0.3, 0.1, -0.1) -- from where the left hand holds the gun
local ON_CHEST = Vector3.new(-0.45, 0.25, -0.12) -- from the front of the chest

-- The light that hangs in the air
local BEAM_LENGTH = 20
local BEAM_WIDTH = 0.42 -- of the lens
local BEAM_CLEAR = NumberSequence.new({ -- from the lens to the end
	NumberSequenceKeypoint.new(0, 0.84),
	NumberSequenceKeypoint.new(0.5, 0.94),
	NumberSequenceKeypoint.new(1, 1),
})
local BEAM_CHECK = 0.1 -- seconds between looking for a wall in front
-- A faint light around the character itself
local GLOW_RANGE, GLOW_BRIGHTNESS = 11, 0.7

local LENS_OFF = Color3.fromRGB(214, 226, 236)

-- Switching the battery, in the seconds of a switch that takes MOTION_TIME. The
-- places are seen from the chest.
local MOTION_TIME = 3
local WORK = Vector3.new(-0.2, -0.1, -1.15) -- the flashlight
local WORK_AHEAD = Vector3.new(-0.85, 0.2, -0.5) -- where it points meanwhile
local LEFT_ARM = Vector3.new(0.6, 0, -0.75) -- where the forearms point
local RIGHT_ARM = Vector3.new(-0.5, 0, -0.85)
local WAITING = Vector3.new(0.75, -0.3, -1) -- the new battery before it goes in
local CAP_OPEN = math.rad(125)
local CAP_HINGE = CFrame.new(0, 0.05, -0.15)

type Switch = {
	start: number,
	right: IKControl,
	rightTarget: Attachment,
	old: Model,
	oldWeld: Weld,
}

type Hold = {
	humanoid: Humanoid,
	root: BasePart,
	chest: BasePart,
	leftHand: BasePart,
	leftGrip: Attachment,
	shoulder: Vector3,
	scale: number,
	model: Model,
	handle: BasePart,
	lens: BasePart,
	grip: CFrame,
	cap: Weld,
	capRest: CFrame,
	weld: Weld,
	control: IKControl,
	target: Attachment,
	spot: SpotLight,
	glow: PointLight,
	beam: Beam,
	beamEnd: Attachment,
	beamChecked: number,
	switch: Switch?,
}
local holds: { [Model]: Hold } = {}

local player = Players.LocalPlayer

local FlashlightHold = {}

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
	control.Parent = humanoid
	return control
end

local function createTarget(name: string, chest: BasePart): Attachment
	local target = Instance.new("Attachment")
	target.Name = name
	target.Parent = chest
	return target
end

local function getParts(): Instance
	return ReplicatedStorage:WaitForChild("FlashlightParts")
end

---------------------------------------------------------------- the light

local function createLight(front: Attachment, handle: BasePart): (SpotLight, PointLight, Beam, Attachment)
	local spot = Instance.new("SpotLight")
	spot.Color = Config.Color
	spot.Range = Config.Range
	spot.Angle = Config.Angle
	spot.Brightness = Config.Brightness
	spot.Face = Enum.NormalId.Front
	spot.Shadows = true
	spot.Enabled = false
	spot.Parent = front

	local glow = Instance.new("PointLight")
	glow.Color = Config.Color
	glow.Range = GLOW_RANGE
	glow.Brightness = GLOW_BRIGHTNESS
	glow.Shadows = true -- keeps it inside the walls
	glow.Enabled = false
	glow.Parent = front

	local beamEnd = Instance.new("Attachment")
	beamEnd.Name = "BeamEnd"
	beamEnd.Parent = handle
	local beam = Instance.new("Beam")
	beam.Attachment0 = front
	beam.Attachment1 = beamEnd
	beam.FaceCamera = true
	beam.Segments = 12 -- fewer don't fade out smoothly
	beam.Color = ColorSequence.new(Config.Color)
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Width0 = BEAM_WIDTH
	beam.Transparency = BEAM_CLEAR
	beam.Enabled = false
	beam.Parent = front
	return spot, glow, beam, beamEnd
end

-- The visible beam ends at the first wall.
local function updateBeam(hold: Hold)
	local now = os.clock()
	if now - hold.beamChecked < BEAM_CHECK then
		return
	end
	hold.beamChecked = now
	local front = hold.beam.Attachment0 :: Attachment
	local frame = front.WorldCFrame
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { hold.humanoid.Parent :: Instance }
	local hit = workspace:Raycast(frame.Position, frame.LookVector * BEAM_LENGTH, params)
	local length = if hit then math.max(hit.Distance, 0.5) else BEAM_LENGTH
	hold.beamEnd.CFrame = front.CFrame * CFrame.new(0, 0, -length)
	hold.beam.Width1 = BEAM_WIDTH + 2 * length * math.tan(math.rad(Config.Angle) / 2) * 0.55
end

local function updateLight(character: Model, hold: Hold)
	local isOn = character:GetAttribute("FlashlightOn") == true
	-- Nobody sees light from a floor that is hidden.
	local isLit = isOn and not FloorView.isBodyHidden(character)
	if isLit ~= hold.spot.Enabled then
		hold.spot.Enabled = isLit
		hold.glow.Enabled = isLit
		hold.beam.Enabled = isLit
		hold.lens.Material = if isOn then Enum.Material.Neon else Enum.Material.Glass
		hold.lens.Color = if isOn then Config.Color else LENS_OFF
	end
	if isLit then
		updateBeam(hold)
		-- Only the owner knows the charge; that is enough for a warning.
		local share = 1
		if character == player.Character then
			local backpack = player:FindFirstChildOfClass("Backpack")
			local tool = backpack and backpack:FindFirstChild("Flashlight")
			local charge = (tool and tool:GetAttribute("Charge") or 100) :: number
			if charge < Config.FlickerCharge and math.noise(os.clock() * 7, 0.5) > 0.12 then
				share = 0.3
			end
		end
		hold.spot.Brightness = Config.Brightness * share
	end
end

---------------------------------------------------------------- holding it

local function endSwitch(hold: Hold)
	local switch = hold.switch
	if switch then
		hold.switch = nil
		switch.right:Destroy()
		switch.rightTarget:Destroy()
		switch.old:Destroy()
		hold.cap.C0 = hold.capRest
	end
end

local function release(character: Model)
	local hold = holds[character]
	if hold then
		holds[character] = nil
		endSwitch(hold)
		hold.control:Destroy()
		hold.target:Destroy()
		hold.model:Destroy()
	end
end

local function grab(character: Model, humanoid: Humanoid)
	local root = humanoid.RootPart
	local chest = character:FindFirstChild("UpperTorso") :: BasePart?
	local shoulder = chest and chest:FindFirstChild("LeftShoulderRigAttachment") :: Attachment?
	local arm = character:FindFirstChild("LeftUpperArm")
	local leftGrip = character:FindFirstChild("LeftGripAttachment", true) :: Attachment?
	if not (root and chest and shoulder and arm and leftGrip) then
		return -- not an R15 body, or still loading
	end

	local model = getParts():WaitForChild("Flashlight"):Clone() :: Model
	model.Name = "FlashlightModel"
	local handle = model:WaitForChild("Handle") :: BasePart
	local spot, glow, beam, beamEnd = createLight(handle:WaitForChild("Beam") :: Attachment, handle)
	local cap = handle:WaitForChild("TailCapWeld") :: Weld
	local grip = (handle:WaitForChild("Hold") :: Attachment).CFrame
	local weld = Instance.new("Weld")
	weld.Name = "HoldWeld"
	weld.Part0 = leftGrip.Parent :: BasePart
	weld.Part1 = handle
	weld.C0 = leftGrip.CFrame
	weld.C1 = grip
	weld.Parent = handle
	model:PivotTo((leftGrip.Parent :: BasePart).CFrame)
	model.Parent = character

	local target = createTarget("FlashlightHandTarget", chest)
	holds[character] = {
		humanoid = humanoid,
		root = root,
		chest = chest,
		leftHand = leftGrip.Parent :: BasePart,
		leftGrip = leftGrip,
		shoulder = shoulder.Position,
		scale = math.abs(shoulder.Position.X) / SHOULDER,
		model = model,
		handle = handle,
		lens = model:WaitForChild("Lens") :: BasePart,
		grip = grip,
		cap = cap,
		capRest = cap.C0,
		weld = weld,
		control = createControl("FlashlightHandHold", humanoid, arm, leftGrip, target),
		target = target,
		spot = spot,
		glow = glow,
		beam = beam,
		beamEnd = beamEnd,
		beamChecked = 0,
	}
end

local function setWeld(hold: Hold, part: BasePart, place: CFrame)
	if hold.weld.Part0 ~= part then
		hold.weld.Part0 = part
	end
	if hold.weld.C0 ~= place then
		hold.weld.C0 = place
	end
end

-- In the hand, on the gun or on the chest.
local function carry(character: Model, hold: Hold)
	local tool = character:FindFirstChildOfClass("Tool")
	local leftGrip = tool and tool:FindFirstChild("LeftGrip", true) :: Attachment?
	local isBusy = character:GetAttribute("Action") ~= nil
		or Work.getTarget(character) ~= nil
		or tool ~= nil and GameConfig.Items[tool.Name] ~= nil
		or not leftGrip and character:GetAttribute("Reloading") ~= nil
	hold.control.Enabled = not isBusy and not leftGrip
	if isBusy then
		local front = Vector3.new(ON_CHEST.X * hold.scale, ON_CHEST.Y, ON_CHEST.Z - hold.chest.Size.Z / 2)
		setWeld(hold, hold.chest, CFrame.new(front) * TILT)
	elseif leftGrip then
		setWeld(hold, leftGrip.Parent :: BasePart, CFrame.new(leftGrip.Position + ON_GUN) * TILT)
	else
		setWeld(hold, hold.leftHand, hold.leftGrip.CFrame)
		-- It shines where the body faces, however the animation turns the chest.
		local ahead = hold.chest.CFrame:ToObjectSpace(hold.root.CFrame).Rotation
		hold.target.CFrame = CFrame.new(hold.shoulder) * ahead * CFrame.new(IN_HAND * hold.scale) * TILT
	end
end

---------------------------------------------------------------- the battery

local function beginSwitch(character: Model, hold: Hold)
	local arm = character:FindFirstChild("RightUpperArm")
	local grip = character:FindFirstChild("RightGripAttachment", true)
	if not arm or not grip then
		return
	end
	local old = getParts():WaitForChild("Battery"):Clone() :: Model
	old.Name = "OldBattery"
	local oldHandle = old:WaitForChild("Handle") :: BasePart
	local oldWeld = Instance.new("Weld")
	oldWeld.Part0 = hold.handle
	oldWeld.Part1 = oldHandle
	oldWeld.Parent = oldHandle
	old:PivotTo(hold.handle.CFrame)
	old.Parent = hold.model
	local target = createTarget("BatteryHandTarget", hold.chest)
	hold.switch = {
		start = os.clock(),
		right = createControl("BatteryHandHold", hold.humanoid, arm, grip, target),
		rightTarget = target,
		old = old,
		oldWeld = oldWeld,
	}
end

local function getPlace(hold: Hold, name: string): CFrame
	local attachment = hold.handle:FindFirstChild(name) :: Attachment?
	return if attachment then attachment.CFrame else CFrame.identity
end

local function poseSwitch(character: Model, hold: Hold, switch: Switch)
	local time = (os.clock() - switch.start) / Config.SwitchTime * MOTION_TIME
	local weight = ramp(time, 0, 0.35) * (1 - ramp(time, MOTION_TIME - 0.35, MOTION_TIME))
	local body = CFrame.new(hold.chest.Position) * hold.root.CFrame.Rotation

	-- The left hand holds the flashlight in front of the chest, its end to the right.
	local light = CFrame.lookAlong(WORK * hold.scale, WORK_AHEAD) -- where its grip is
	local handle = light * hold.grip:Inverse()
	local left = CFrame.lookAlong(light.Position - Vector3.new(0, 0.12, 0), LEFT_ARM)
	hold.control.Enabled = true
	-- Wrists don't bend far enough for all of this, so things are held in their exact
	-- places from wherever the hands really are.
	local held = hold.leftHand.CFrame:ToObjectSpace(body * light)
	setWeld(hold, hold.leftHand, hold.leftGrip.CFrame:Lerp(held, weight))

	-- The end opens, and closes again under the right hand.
	local open = ramp(time, 0.35, 0.65) * (1 - ramp(time, 1.85, 2.15))
	hold.cap.C0 = hold.capRest * CAP_HINGE * CFrame.Angles(CAP_OPEN * open, 0, 0) * CAP_HINGE:Inverse()

	-- The old battery slides out and is gone.
	local inside, outside = getPlace(hold, "BatteryIn"), getPlace(hold, "BatteryOut")
	local out = ramp(time, 0.65, 1.05)
	switch.oldWeld.C0 = inside:Lerp(outside, out)
	local gone = ramp(time, 0.95, 1.15)
	for _, part in switch.old:GetChildren() do
		if part:IsA("BasePart") then
			part.Transparency = gone
		end
	end

	-- The new one goes in.
	local waiting = CFrame.new(WAITING * hold.scale) * handle.Rotation
	local battery = waiting:Lerp(handle * outside, ramp(time, 0.9, 1.3)):Lerp(handle * inside, ramp(time, 1.35, 1.75))
	local behind = battery.Position - battery.UpVector * 0.2
	local atCap = (handle * hold.capRest).Position - handle.UpVector * 0.15
	local palm = behind:Lerp(atCap, ramp(time, 1.7, 1.9))
	local right = CFrame.lookAlong(palm, RIGHT_ARM)
	local tool = character:FindFirstChildOfClass("Tool")
	local rightHand = character:FindFirstChild("RightHand")
	local weld = rightHand and rightHand:FindFirstChild("RightGrip") :: Weld?
	if tool and tool.Name == "Battery" and weld then
		local hand = (rightHand :: BasePart).CFrame * weld.C0
		weld.C1 = tool.Grip:Lerp((body * battery):ToObjectSpace(hand), weight)
	end

	-- Seen from the body, however the animation turns the chest
	local toChest = hold.chest.CFrame:ToObjectSpace(body)
	hold.target.CFrame = toChest * left
	switch.rightTarget.CFrame = toChest * right
	switch.right.Weight = weight
end

local function update()
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not character or not humanoid then
			continue
		end
		local isSwitching = character:GetAttribute("SwitchingBattery") == true
		-- Also shown while a battery is put in and it wasn't taken.
		local isShown = humanoid.Health > 0 and (isSwitching or character:GetAttribute("Flashlight") == true)
		local hold = holds[character]
		if not isShown then
			release(character)
			continue
		end
		if not hold then
			grab(character, humanoid)
			hold = holds[character]
		end
		if not hold then
			continue
		end
		if isSwitching and not hold.switch then
			beginSwitch(character, hold)
		elseif not isSwitching then
			endSwitch(hold)
		end
		if hold.switch then
			poseSwitch(character, hold, hold.switch)
		else
			carry(character, hold)
		end
		updateLight(character, hold)
	end
	for character in holds do
		if not character:IsDescendantOf(workspace) then
			release(character)
		end
	end
end

function FlashlightHold.start()
	-- Loads the looks early, or they are invisible at first.
	task.spawn(function()
		game:GetService("ContentProvider"):PreloadAsync({ getParts() })
	end)
	-- Joints can be posed right before the physics step.
	RunService.PreSimulation:Connect(update)
end

return FlashlightHold
