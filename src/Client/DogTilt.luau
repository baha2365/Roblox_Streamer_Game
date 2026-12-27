--!strict
-- Tilts dogs on the stairs, so all four paws stay on the steps. Only a matter of
-- looks, so every client does it for itself.
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local REACH = 0.95 -- studs from the middle of the dog to its front and hind paws
local MAX_TILT = math.rad(42)
local PAWS = 1.6 -- studs from the middle of the body down to the paws
local SPEED = 10 -- higher tilts faster

local DogTilt = {}

local tilts: { [Motor6D]: number } = {}
local params = RaycastParams.new()
params.RespectCanCollide = true
params.FilterType = Enum.RaycastFilterType.Exclude

local function getGround(position: Vector3): number?
	local hit = workspace:Raycast(position + Vector3.new(0, 0.6, 0), Vector3.new(0, -4, 0), params)
	return if hit then hit.Position.Y else nil
end

local function update(dog: Model, deltaTime: number)
	local root = dog:FindFirstChild("HumanoidRootPart") :: BasePart?
	local joint = root and root:FindFirstChild("Body") :: Motor6D?
	if not root or not joint then
		return
	end
	local goal = 0
	local ahead = root.CFrame.LookVector * Vector3.new(1, 0, 1)
	if ahead.Magnitude > 0.1 then
		local step = ahead.Unit * REACH
		local front, back = getGround(root.Position + step), getGround(root.Position - step)
		if front and back and math.abs(front - back) < 2.5 * REACH then
			goal = math.clamp(math.atan2(front - back, 2 * REACH), -MAX_TILT, MAX_TILT)
		end
	end
	local tilt = tilts[joint] or 0
	tilt += (goal - tilt) * (1 - math.exp(-SPEED * deltaTime))
	if math.abs(tilt) < 0.005 and goal == 0 then
		tilt = 0
	end
	if tilt ~= tilts[joint] then
		tilts[joint] = tilt
		-- Around the paws, not around the middle of the body.
		local down = Vector3.new(0, -PAWS, 0)
		joint.C0 = CFrame.new(down) * CFrame.Angles(tilt, 0, 0) * CFrame.new(-down)
	end
end

function DogTilt.start()
	RunService.PreRender:Connect(function(deltaTime)
		local ignored: { Instance } = CollectionService:GetTagged("Zombie")
		for _, player in game:GetService("Players"):GetPlayers() do
			if player.Character then
				table.insert(ignored, player.Character)
			end
		end
		params.FilterDescendantsInstances = ignored
		for joint in tilts do
			if not joint:IsDescendantOf(workspace) then
				tilts[joint] = nil
			end
		end
		for _, dog in CollectionService:GetTagged("Dog") do
			update(dog :: Model, deltaTime)
		end
	end)
end

return DogTilt
