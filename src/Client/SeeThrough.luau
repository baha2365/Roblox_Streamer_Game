--!strict
-- In a flat view, fades lamps, trees, cars and other things on the streets that
-- stand between the camera and what it looks at. FloorView does the same
-- for buildings.
local FADED = 0.85 -- how transparent they become
local SPEED = 10 -- higher fades faster
local WIDTH, HEIGHT = 3, 5.5 -- studs that are kept free around the line of sight
local NEAR = Vector3.new(11, 7, 9) -- and right in front of the camera, where even a pole looks big

local SeeThrough = {}

local shares: { [Instance]: number } = {} -- 1 is faded

local params = OverlapParams.new()
params.FilterType = Enum.RaycastFilterType.Include

-- The whole thing a part belongs to, or nil if it isn't one of those.
local function getThing(part: Instance): Instance?
	local city = workspace:FindFirstChild("City")
	local rural = workspace:FindFirstChild("Rural")
	local land = rural and rural:FindFirstChild("Land")
	local airport = workspace:FindFirstChild("Airport")
	if part.Name == "Guard" then
		return nil -- a fence, which is low
	end
	local thing: Instance? = part
	while thing and thing.Parent ~= city and thing.Parent ~= land and thing.Parent ~= airport do
		if thing:IsA("Model") and string.find(thing.Name, "Tree") then
			return thing -- in the garden
		end
		thing = thing.Parent
	end
	if thing and thing.Parent == airport and thing.Name ~= "Lamp" and thing.Name ~= "Mast" then
		return nil -- too big to fade as a whole
	end
	return if thing and thing:IsA("Model") then thing else nil
end

local function setFaded(thing: Instance, share: number)
	for _, part in thing:GetDescendants() do
		if part:IsA("BasePart") then
			part.LocalTransparencyModifier = share * FADED
		end
	end
end

-- Called every frame by CameraController.
function SeeThrough.update(focus: Vector3, eye: Vector3, isFlat: boolean, deltaTime: number)
	local inWay: { [Instance]: boolean } = {}
	if isFlat then
		local things: { Instance } = {}
		for name, child in { City = false, Airport = false, TestMap = "Items", Rural = "Land" } :: { [string]: any } do
			local folder = workspace:FindFirstChild(name)
			folder = if folder and child then folder:FindFirstChild(child) else folder
			if folder then
				table.insert(things, folder)
			end
		end
		params.FilterDescendantsInstances = things
		local length = (eye - focus).Magnitude
		local frame = CFrame.lookAt(eye, focus) * CFrame.new(0, -HEIGHT / 2 + WIDTH / 2, -length / 2)
		local parts = workspace:GetPartBoundsInBox(frame, Vector3.new(WIDTH, HEIGHT, length + 4), params)
		local near = CFrame.lookAt(eye, focus) * CFrame.new(0, 0, 1 - NEAR.Z / 2)
		table.move(workspace:GetPartBoundsInBox(near, NEAR, params), 1, 1000, #parts + 1, parts)
		for _, part in parts do
			local thing = getThing(part)
			if thing then
				inWay[thing] = true
				shares[thing] = shares[thing] or 0
			end
		end
	end
	local step = 1 - math.exp(-SPEED * deltaTime)
	for thing, share in shares do
		local goal = if inWay[thing] then 1 else 0
		local new = share + (goal - share) * step
		if goal == 0 and new < 0.01 then
			shares[thing] = nil
			setFaded(thing, 0)
		elseif math.abs(new - share) > 0.001 then
			shares[thing] = new
			setFaded(thing, new)
		end
	end
end

return SeeThrough
