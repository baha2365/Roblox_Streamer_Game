--!strict
-- How a sleeping zombie looks: it stands with its head on its chest and its arms
-- hanging down, sways a little and breathes slowly. ZombieService says which ones
-- sleep, with the attribute Asleep. Only a matter of looks, so every client does
-- it for itself, on top of the animation that plays.
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local TAG = "Zombie"
local FALL_TIME, WAKE_TIME = 1.6, 0.7 -- seconds
local SEEN_DISTANCE = 260 -- studs from the camera; farther away nobody sees it move
local TWITCH_EVERY = 9 -- seconds, more or less

type Sleeper = {
	joints: { [string]: AnimationConstraint },
	weight: number, -- 0 awake, 1 asleep
	phase: number,
	side: number, -- where the head hangs
}
local sleepers: { [Instance]: Sleeper } = {}

local ZombieSleep = {}

local angles = CFrame.Angles

local function add(zombie: Instance)
	local joints = {}
	for _, joint in zombie:GetDescendants() do
		if joint:IsA("AnimationConstraint") then
			joints[joint.Name] = joint
		end
	end
	sleepers[zombie] = {
		joints = joints,
		weight = if zombie:GetAttribute("Asleep") then 1 else 0,
		phase = math.random() * 100,
		side = if math.random() < 0.5 then 1 else -1,
	}
end

local function getPose(sleeper: Sleeper, now: number): { [string]: CFrame }
	local t = now + sleeper.phase
	local side = sleeper.side
	local breath = math.sin(t * 1.5)
	local sway = math.sin(t * 0.55)
	-- Now and then the head jerks.
	local twitch = math.max(0, 1 - (t % TWITCH_EVERY) * 2.5)
	twitch *= math.sin(t * 34) * 0.1
	local lean = 0.2 + breath * 0.025
	return {
		Root = CFrame.new(0, -0.05, 0) * angles(-0.05, 0, 0),
		Waist = angles(-lean, side * 0.06, sway * 0.045),
		Neck = angles(-0.78 - breath * 0.03 + twitch, side * 0.12, side * 0.2 - sway * 0.05 + twitch),
		LeftShoulder = angles(lean + 0.1 + sway * 0.03, 0, 0.45),
		RightShoulder = angles(lean + 0.1 - sway * 0.03, 0, -0.45),
		LeftElbow = angles(0.12, 0, 0),
		RightElbow = angles(0.12, 0, 0),
		LeftWrist = angles(0.15, 0, 0),
		RightWrist = angles(0.15, 0, 0),
		LeftHip = angles(0.2, 0, -0.03),
		RightHip = angles(0.2, 0, 0.03),
		LeftKnee = angles(-0.3, 0, 0),
		RightKnee = angles(-0.3, 0, 0),
		LeftAnkle = angles(0.15, 0, 0),
		RightAnkle = angles(0.15, 0, 0),
	}
end

local function update(_time: number, deltaTime: number)
	local eye = workspace.CurrentCamera.CFrame.Position
	local now = os.clock()
	for zombie, sleeper in sleepers do
		if zombie:GetAttribute("Asleep") then
			sleeper.weight = math.min(sleeper.weight + deltaTime / FALL_TIME, 1)
		else
			sleeper.weight = math.max(sleeper.weight - deltaTime / WAKE_TIME, 0)
		end
		local root = zombie:FindFirstChild("HumanoidRootPart") :: BasePart?
		if sleeper.weight == 0 or not root or (root.Position - eye).Magnitude > SEEN_DISTANCE then
			continue
		end
		if not sleeper.joints.Neck then
			local weight = sleeper.weight -- its parts arrived late
			add(zombie)
			sleeper = sleepers[zombie]
			sleeper.weight = weight
		end
		local share = sleeper.weight * sleeper.weight * (3 - 2 * sleeper.weight)
		for name, pose in getPose(sleeper, now) do
			local joint = sleeper.joints[name]
			if joint then
				joint.Transform = joint.Transform:Lerp(pose, share)
			end
		end
	end
end

function ZombieSleep.start()
	CollectionService:GetInstanceAddedSignal(TAG):Connect(add)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(zombie)
		sleepers[zombie] = nil
	end)
	for _, zombie in CollectionService:GetTagged(TAG) do
		add(zombie)
	end
	-- After the animations of this frame.
	RunService.Stepped:Connect(update)
end

return ZombieSleep
