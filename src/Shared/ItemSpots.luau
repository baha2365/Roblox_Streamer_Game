--!strict
-- Knows where a character sits, lies or types, and where the body goes for it.
--
-- To make furniture usable, put an Attachment called "UseSpot" in one of its
-- parts and give it a text attribute "Action":
--   Sit:  on the front edge of the seat. Its front (-Z) is where you look.
--   Lie:  on the bed, under the head. Its front (-Z) points at the feet.
--   Type: on the middle of a keyboard. Its front (-Z) points at the screen.
-- One piece can have several spots (a sofa has three). A chair that may be
-- pulled up to a desk also has the attribute "DeskChair" on its model.
local CollectionService = game:GetService("CollectionService")

export type Body = {
	hip: number, -- height of the hip joints, from the middle of the root part
	thigh: number, -- hip to knee
	legDepth: number,
	torsoDepth: number,
	head: number, -- height of the head, from the middle of the root part
	arm: number, -- shoulder to fingertips
}

local CHAIR_RANGE = 6 -- studs from the keyboard
local TYPE_REACH = 0.69 -- share of the arm's length between body and keyboard
local FURNITURE_MARGIN = 1.05 -- how close to furniture you can stand

local ItemSpots = {}

---------------------------------------------------------------- spots

function ItemSpots.getSpots(model: Instance): { Attachment }
	local spots = {}
	for _, instance in model:GetDescendants() do
		if instance:IsA("Attachment") and instance.Name == "UseSpot" then
			table.insert(spots, instance)
		end
	end
	return spots
end

function ItemSpots.getModel(spot: Attachment): Model
	local instance: Instance? = spot
	while instance and not instance:HasTag("BuildItem") do
		instance = instance.Parent
	end
	return instance :: Model
end

function ItemSpots.isFree(spot: Attachment, userId: number): boolean
	local user = spot:GetAttribute("UserId")
	return user == nil or user == userId
end

-- The free spot of an item closest to a point, or nil. The second result says
-- whether the item has any spots at all.
function ItemSpots.pick(model: Instance, point: Vector3, userId: number): (Attachment?, boolean)
	local spots = ItemSpots.getSpots(model)
	local best: Attachment? = nil
	local bestDistance = math.huge
	for _, spot in spots do
		local distance = (spot.WorldPosition - point).Magnitude
		if distance < bestDistance and ItemSpots.isFree(spot, userId) then
			best, bestDistance = spot, distance
		end
	end
	return best, #spots > 0
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- True if no wall stands between two points, checked at the height of b + 2.
local function isSameRoom(a: Vector3, b: Vector3): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = CollectionService:GetTagged("CutawayWall")
	local origin = Vector3.new(a.X, b.Y + 2, a.Z)
	return workspace:Raycast(origin, b + Vector3.new(0, 2, 0) - origin, params) == nil
end

-- The spot the character sits or lies on: the spot itself, or for a keyboard
-- the closest free desk chair.
function ItemSpots.getSeat(spot: Attachment, userId: number): (Attachment?, string?)
	if spot:GetAttribute("Action") ~= "Type" then
		return spot, nil
	end
	local keyboard = spot.WorldPosition
	local best: Attachment? = nil
	local bestDistance = CHAIR_RANGE
	local reason = "Put a chair near the PC first"
	for _, model in CollectionService:GetTagged("BuildItem") do
		if not model:GetAttribute("DeskChair") or not model:IsDescendantOf(workspace) then
			continue
		end
		for _, seat in ItemSpots.getSpots(model) do
			local distance = flat(seat.WorldPosition - keyboard).Magnitude
			if distance < bestDistance and isSameRoom(keyboard, seat.WorldPosition) then
				if ItemSpots.isFree(seat, userId) then
					best, bestDistance = seat, distance
				else
					reason = "Somebody is sitting at the PC"
				end
			end
		end
	end
	return best, if best then nil else reason
end

---------------------------------------------------------------- body

-- Avatars come in many sizes, so everything is measured from the joints.
function ItemSpots.measure(character: Instance): Body
	local function part(name: string): Vector3?
		local found = character:FindFirstChild(name)
		return if found and found:IsA("BasePart") then found.Size else nil
	end
	local function joint(partName: string, name: string): number
		local owner = character:FindFirstChild(partName)
		local attachment = owner and owner:FindFirstChild(name .. "RigAttachment")
		return if attachment and attachment:IsA("Attachment") then attachment.Position.Y else 0
	end
	local leg, torso, hand = part("LeftUpperLeg"), part("UpperTorso"), part("LeftHand")
	if not leg or not torso or not hand then
		-- Not an R15 body: numbers of the default avatar.
		return { hip = -1, thigh = 1.4, legDepth = 0.8, torsoDepth = 1.1, head = 2, arm = 2.5 }
	end
	local lowerTorso = joint("HumanoidRootPart", "Root") - joint("LowerTorso", "Root")
	return {
		hip = lowerTorso + joint("LowerTorso", "LeftHip"),
		thigh = joint("LeftUpperLeg", "LeftHip") - joint("LeftUpperLeg", "LeftKnee"),
		legDepth = leg.Z,
		torsoDepth = torso.Z,
		head = lowerTorso
			+ joint("LowerTorso", "Waist")
			- joint("UpperTorso", "Waist")
			+ joint("UpperTorso", "Neck")
			- joint("Head", "Neck"),
		arm = joint("LeftUpperArm", "LeftShoulder")
			- joint("LeftUpperArm", "LeftElbow")
			+ joint("LeftLowerArm", "LeftElbow")
			- joint("LeftLowerArm", "LeftWrist")
			+ joint("LeftHand", "LeftWrist")
			+ hand.Y / 2,
	}
end

-- How far behind the front edge of a seat the hips go, so the knees bend over
-- the edge.
local function getHipSetback(body: Body): number
	return body.thigh - body.legDepth / 2
end

-- Where the character's root part goes on a seat or bed.
function ItemSpots.getRootCFrame(body: Body, seat: Attachment): CFrame
	local frame = seat.WorldCFrame
	if seat:GetAttribute("Action") == "Lie" then
		-- Face up, with the head over the spot.
		local onBack = CFrame.fromMatrix(Vector3.zero, Vector3.xAxis, Vector3.zAxis, -Vector3.yAxis)
		return frame * CFrame.new(0, body.torsoDepth / 2, -body.head) * onBack
	end
	return frame * CFrame.new(0, body.legDepth / 2 - body.hip, getHipSetback(body))
end

-- Where a chair goes so that the hands of the person on it reach a keyboard.
function ItemSpots.getDeskPivot(body: Body, keyboard: Attachment, seat: Attachment): CFrame
	local pivot = ItemSpots.getModel(seat):GetPivot()
	local look = flat(keyboard.WorldCFrame.LookVector).Unit
	local edge = keyboard.WorldPosition - look * (TYPE_REACH * body.arm - getHipSetback(body))
	local seatFrame = CFrame.lookAlong(Vector3.new(edge.X, seat.WorldPosition.Y, edge.Z), look)
	return seatFrame * seat.WorldCFrame:ToObjectSpace(pivot)
end

---------------------------------------------------------------- walking there

local function isNearFurniture(point: Vector3): boolean
	for _, blocker in CollectionService:GetTagged("NavBlocker") do
		if blocker:IsA("BasePart") and blocker:IsDescendantOf(workspace) then
			local offset = blocker.CFrame:PointToObjectSpace(point)
			local half = blocker.Size / 2 + Vector3.one * FURNITURE_MARGIN
			if math.abs(offset.X) < half.X and math.abs(offset.Z) < half.Z then
				return true
			end
		end
	end
	return false
end

-- Places to stand before sitting or lying down, best first.
function ItemSpots.getApproaches(seat: Attachment, feet: Vector3): { Vector3 }
	local frame = seat.WorldCFrame
	local look, right = flat(frame.LookVector).Unit, flat(frame.RightVector).Unit
	local isBed = seat:GetAttribute("Action") == "Lie"
	-- Measure from the middle of the body, not from the pillow or the edge.
	local middle = Vector3.new(frame.Position.X, feet.Y, frame.Position.Z) + look * (if isBed then 2.5 else -1)
	-- Seats are nicest from the front. Climbing over the back is a last resort.
	local sides = if isBed
		then { { look, 0 }, { right, 0 }, { -right, 0 } }
		else { { look, -4 }, { right, 0 }, { -right, 0 }, { -look, 20 } }
	local found: { { point: Vector3, cost: number } } = {}
	for _, side in sides do
		local direction, extraCost = side[1] :: Vector3, side[2] :: number
		for distance = 1, if isBed then 7 else 4.5, 0.25 do
			local point = middle + direction * distance
			if not isNearFurniture(point) then
				if isSameRoom(middle, point) then
					table.insert(found, { point = point, cost = (point - feet).Magnitude + extraCost })
				end
				break
			end
		end
	end
	table.sort(found, function(a, b)
		return a.cost < b.cost
	end)
	local points = {}
	for _, entry in found do
		table.insert(points, entry.point)
	end
	return points
end

return ItemSpots
