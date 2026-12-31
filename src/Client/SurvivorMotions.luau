--!strict
-- What survivors do with their hands while they work. The attribute "Motion" of the
-- model says what: "Repair" is hammering on the workbench (see Server.StoryService).
-- The right hand follows a point in front of the body (inverse kinematics), and
-- every hit makes a few sparks.
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local FloorView = require(script.Parent.FloorView)

local HIT_TIME = 0.75 -- seconds from one hit to the next
local HITS = 7 -- then a short break to look at the work
local BREAK = 1.6
-- Where the hand is, seen from the root part of a body of normal size
local UP, DOWN = Vector3.new(0.75, 1.5, -1.2), Vector3.new(0.45, 0.35, -1.75)
local REST = Vector3.new(0.7, 0.4, -1.35)
local LEFT = Vector3.new(-0.7, 0.2, -1.6)

type Motion = {
	root: BasePart,
	controls: { { control: IKControl, target: Attachment } }, -- right, left
	sparks: ParticleEmitter,
	began: number,
	hits: number,
	waist: any,
}
local motions: { [Model]: Motion } = {}

local SurvivorMotions = {}

local function create(model: Model): Motion?
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or not root then
		return nil
	end
	local controls = {}
	for _, side in { "Right", "Left" } do
		local arm, hand = model:FindFirstChild(side .. "UpperArm"), model:FindFirstChild(side .. "Hand")
		if not arm or not hand then
			return nil
		end
		local target = Instance.new("Attachment")
		target.Name = "Work" .. side
		target.Parent = root
		local control = Instance.new("IKControl")
		control.Name = "Work" .. side
		control.Type = Enum.IKControlType.Position
		control.ChainRoot = arm
		control.EndEffector = hand
		control.Target = target
		control.SmoothTime = 0.03
		control.Parent = humanoid
		table.insert(controls, { control = control, target = target })
	end
	local place = Instance.new("Attachment")
	place.Name = "Sparks"
	place.Position = Vector3.new(0.3, 0.1, -2.5)
	place.Parent = root
	local sparks = Instance.new("ParticleEmitter")
	sparks.Enabled = false
	sparks.Color = ColorSequence.new(Color3.fromRGB(255, 214, 130), Color3.fromRGB(255, 130, 40))
	sparks.LightEmission = 0.8
	sparks.Size = NumberSequence.new(0.12, 0)
	sparks.Lifetime = NumberRange.new(0.2, 0.45)
	sparks.Speed = NumberRange.new(5, 10)
	sparks.SpreadAngle = Vector2.new(60, 60)
	sparks.Acceleration = Vector3.new(0, -30, 0)
	sparks.Parent = place
	local chest = model:FindFirstChild("UpperTorso")
	return {
		root = root,
		controls = controls,
		sparks = sparks,
		began = os.clock(),
		hits = 0,
		waist = chest and chest:FindFirstChild("Waist"),
	}
end

local function finish(model: Model)
	local motion = motions[model]
	motions[model] = nil
	for _, hand in motion.controls do
		hand.control:Destroy()
		hand.target:Destroy()
	end
	(motion.sparks.Parent :: Instance):Destroy()
end

local function pose(model: Model, motion: Motion)
	local round = HITS * HIT_TIME + BREAK
	local time = (os.clock() - motion.began) % round
	local at = REST
	local lean = 14
	if time < HITS * HIT_TIME then
		local x = (time % HIT_TIME) / HIT_TIME
		-- Slowly up, a moment there, and fast down
		local share = if x < 0.6 then math.sin(x / 0.6 * math.pi / 2) else 1 - ((x - 0.6) / 0.15) ^ 2
		share = if x > 0.75 then 0 else share
		at = DOWN:Lerp(UP, share)
		lean = 14 - 6 * share
		local hits = math.floor((os.clock() - motion.began) / round) * HITS + math.floor(time / HIT_TIME) + (if x > 0.75 then 1 else 0)
		if hits > motion.hits then
			motion.hits = hits
			if not FloorView.isBodyHidden(model) then
				motion.sparks:Emit(7)
			end
		end
	end
	local scale = motion.root.Size.Y / 2
	motion.controls[1].target.Position = at * scale
	motion.controls[2].target.Position = LEFT * scale
	if motion.waist then
		motion.waist.Transform = CFrame.Angles(-math.rad(lean), 0, 0) * motion.waist.Transform
	end
end

function SurvivorMotions.start()
	-- Joints can be posed right before the physics step.
	RunService.PreSimulation:Connect(function()
		for _, model in CollectionService:GetTagged("Survivor") do
			if model:IsA("Model") and model:GetAttribute("Motion") == "Repair" and not motions[model] then
				local motion = create(model)
				if motion then
					motions[model] = motion
				end
			end
		end
		for model, motion in motions do
			if not model.Parent or model:GetAttribute("Motion") ~= "Repair" then
				finish(model)
			else
				pose(model, motion)
			end
		end
	end)
end

return SurvivorMotions
