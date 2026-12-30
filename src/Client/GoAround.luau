--!strict
-- Leads the player's character around zombies that stand in the way of a walk.
-- ClickToMove knows only walls and furniture; this takes over while a zombie is
-- near the way, and gives the walk back afterwards. If a zombie fills a doorway
-- or the stairs, the character backs away until there is room (see BackAway).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BackSpeed = require(Shared:WaitForChild("GameConfig")).BackAway.Speed
local Floors = require(Shared:WaitForChild("Floors"))
local ClickToMove = require(script.Parent.ClickToMove)
local Surroundings = require(script.Parent.Surroundings)
local TrainRide = require(script.Parent.TrainRide)

local LOOK_AHEAD = 14 -- studs of the way that are checked for zombies
local CLEARANCE = 4.5 -- studs it keeps from a zombie; closer, it would be hit
local ZOMBIE_STEP = 2.5 -- studs a zombie may come closer meanwhile
local ASLEEP_BONUS = 1.5 -- studs closer it may pass one that sleeps
local TOUCH = 2.8 -- closer than this, the zombie itself is in the way
local CARE_RADIUS = 7 -- a way this close to a zombie counts as longer
local CARE = 6
local PLAN_TIME = 0.15 -- seconds between plans
local ON_WAY = 1.5 -- studs from the way that still count as on it
local ROOT_HEIGHT = 4 -- studs from the ground to the middle of a zombie
local SAME_HEIGHT = 5 -- a zombie farther above or below is not in the way
local LEVEL = 2 -- a way that rises or falls more than this is on the stairs
local MAX_GAP = 6 -- studs of the way that may stay out of reach behind a zombie
local STUCK_TIME = 0.5 -- seconds against something before it looks for a way out
local FREE_TIME = 0.7 -- and seconds it follows that
local REPATH_TIME = 1
-- Seconds a change must last before it counts, so the character doesn't turn
-- back and forth in front of a zombie.
local BLOCK_TIME = 0.3
local OPEN_TIME = 0.6

local player = Players.LocalPlayer

local GoAround = {}

local route: { Vector3 }? = nil -- the walk this belongs to
local isAway = false -- off the way of ClickToMove
local isBlocked = false
local aim: Vector3? = nil
local plannedAt, repathedAt = 0, 0
local agreedAt = 0 -- when the last plan found the same as isBlocked
local freeUntil = 0
local freedAt: Vector3? = nil -- where it was stuck last

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function getClosest(point: Vector3, a: Vector3, b: Vector3): Vector3
	local along = b - a
	local length = along:Dot(along)
	return if length < 0.01 then a else a + along * math.clamp((point - a):Dot(along) / length, 0, 1)
end

-- Studs from a point to the nearest zombie, now or a moment later.
local function getGap(point: Vector3, feet: Vector3, onlyOpen: boolean): number
	local at, here = flat(point), flat(feet)
	local gap = math.huge
	for _, zombie in Surroundings.getZombies() do
		local isLevel = math.abs(zombie.root.Position.Y - ROOT_HEIGHT - point.Y) < SAME_HEIGHT
		if isLevel and (zombie.isOpen or not onlyOpen) then
			local step = if zombie.isAsleep then 0 else math.clamp(zombie.distance - CLEARANCE, 0, ZOMBIE_STEP)
			local next = zombie.position:Lerp(here, step / math.max(zombie.distance, 0.1))
			local bonus = if zombie.isAsleep then ASLEEP_BONUS else 0
			gap = math.min(gap, (getClosest(at, zombie.position, next) - at).Magnitude + bonus)
		end
	end
	return gap
end

-- Points along the way from the character on, one every stud.
local function getWay(feet: Vector3, points: { Vector3 }, index: number, length: number): { Vector3 }
	local way = {}
	local from = feet
	if isAway and index > 1 then
		from = getClosest(feet, points[index - 1], points[index])
		table.insert(way, from)
	end
	for i = index, #points do
		local to = points[i]
		local offset = to - from
		local count = math.ceil(offset.Magnitude)
		for step = 1, count do
			table.insert(way, from + offset * (step / count))
			if #way >= length then
				return way
			end
		end
		from = to
	end
	return way
end

-- True if walking on would lead into a zombie. One that is just as close already
-- doesn't count, so the character can always walk away from it.
local function isInWay(feet: Vector3, way: { Vector3 }, onlyOpen: boolean): boolean
	local gapHere = getGap(feet, feet, onlyOpen)
	if gapHere > LOOK_AHEAD + CLEARANCE then
		return false
	end
	for _, point in way do
		local gap = getGap(point, feet, onlyOpen)
		if gap < CLEARANCE and gap < gapHere - 0.5 then
			return true
		end
	end
	return false
end

-- Looks for a way around the zombies back to the way of the walk.
local function plan(feet: Vector3, way: { Vector3 })
	Surroundings.prepare(feet)
	local middle = Surroundings.toCell(feet)
	local ownGap = getGap(feet, feet, false)
	local costs, cells, previous = Surroundings.flood({ feet }, middle, function(point)
		local gap = getGap(point, feet, false)
		if gap < TOUCH then
			return if gap > ownGap then Surroundings.SQUEEZE else Surroundings.BLOCKED
		end
		return 1 + CARE * math.max(0, 1 - gap / CARE_RADIUS)
	end)

	-- As far along the way as possible.
	local farthest, reached, best = 0, 0, nil :: number?
	local areStairsFree = true
	for i, point in way do
		if math.abs(point.Y - feet.Y) > LEVEL then
			-- The stairs: only one body fits, so it waits until they are free.
			areStairsFree = areStairsFree and getGap(point, feet, false) >= CLEARANCE
			continue
		end
		local cell = Surroundings.toCell(point)
		if math.max(math.abs(cell.x - middle.x), math.abs(cell.z - middle.z)) <= Surroundings.RADIUS then
			farthest = i
			local key = Surroundings.getKey(cell.x, cell.z)
			if costs[key] and costs[key] < Surroundings.BLOCKED then
				reached, best = i, key
			end
		end
	end
	local hasWay = best ~= nil and farthest - reached <= MAX_GAP and areStairsFree
	if best and hasWay then
		aim = Surroundings.getFirstPoint(feet, best, cells, previous)
	end
	local now = os.clock()
	if hasWay ~= isBlocked then
		agreedAt = now
	elseif now - agreedAt > (if isBlocked then OPEN_TIME else BLOCK_TIME) then
		isBlocked = not hasWay
		agreedAt = now
	end
end

-- The corner that comes next for a body on the way, or nil if it is off it.
local function findNext(feet: Vector3, points: { Vector3 }, index: number): number?
	local here = flat(feet)
	for i = #points, math.max(index, 2), -1 do
		local closest = getClosest(feet, points[i - 1], points[i])
		if math.abs(closest.Y - feet.Y) < LEVEL and (flat(closest) - here).Magnitude < ON_WAY then
			return i
		end
	end
	return nil
end

-- Gives the walk back to ClickToMove once nothing is in the way.
local function rejoin(feet: Vector3, points: { Vector3 }, index: number)
	local next = findNext(feet, points, index)
	if next then
		ClickToMove.hold(next)
		isAway = false
		return
	end
	local now = os.clock()
	if now - repathedAt > REPATH_TIME and not ClickToMove.isSearching() then
		repathedAt = now
		ClickToMove.repath() -- a new route, so step starts anew
	end
end

local function step()
	local points, index = ClickToMove.getRoute()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	local feet = ClickToMove.getFeet()
	if points ~= route then
		route = points
		isAway = false
		freeUntil = 0
	end
	if not isAway then
		isBlocked = false
		aim = nil
	end
	if not points or not humanoid or not root or not feet or ClickToMove.getWalk() ~= "Order" then
		if not ClickToMove.isSearching() then
			freedAt = nil
		end
		return
	end

	local now = os.clock()
	Surroundings.look(root, feet)
	if isAway then
		-- It may have passed some corners meanwhile.
		index = findNext(feet, points, index) or index
	end
	local place = Floors.locate(feet)
	local isOnStairs = place.low ~= place.high
	-- On the stairs, one that the floor above still hides matters too.
	local inWay = isInWay(feet, getWay(feet, points, index, LOOK_AHEAD), not isOnStairs)
	if isOnStairs then
		-- The stairs are too narrow to pass, so back to where they begin.
		isAway = false
		isBlocked = false
		if inWay then
			ClickToMove.hold()
			local back = if index > 1 then flat(points[index - 1] - root.Position) else Vector3.zero
			local speed = math.min(1, BackSpeed / math.max(humanoid.WalkSpeed, 0.1))
			humanoid:Move(if back.Magnitude > 1 then back.Unit * speed else Vector3.zero)
		end
		return
	end

	-- Once for each place. Still stuck there, ClickToMove looks for another way
	-- and gives up in the end.
	if ClickToMove.getStuckTime() > STUCK_TIME and not (freedAt and flat(feet - freedAt).Magnitude < 2) then
		freeUntil = now + FREE_TIME
		freedAt = feet
	end
	if not isAway then
		if not inWay and now > freeUntil then
			return
		end
		isAway = true
		plannedAt = 0
		agreedAt = 0 -- so the first plan counts right away
	elseif not inWay and now > freeUntil then
		rejoin(feet, points, index)
		if not isAway then
			return
		end
	end

	ClickToMove.hold(index)
	if now - plannedAt >= PLAN_TIME then
		plannedAt = now
		plan(feet, getWay(feet, points, index, 2 * LOOK_AHEAD))
	end
	local offset = if aim and not isBlocked then flat(aim - root.Position) else Vector3.zero
	humanoid:Move(if offset.Magnitude > 0.5 then offset.Unit else Vector3.zero)
end

-- True while no way leads past a zombie.
function GoAround.isBlocked(): boolean
	return isBlocked
end

-- Characters climb whatever stands in front of them, zombies too. There is
-- nothing else to climb in this game.
local function stopClimbing(character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
end

function GoAround.start()
	TrainRide.onMoved(function(moved)
		aim = if aim then aim + moved else nil
		freedAt = if freedAt then freedAt + moved else nil
	end)
	player.CharacterAdded:Connect(stopClimbing)
	if player.Character then
		task.spawn(stopClimbing, player.Character)
	end
	-- After ClickToMove and before BackAway.
	RunService:BindToRenderStep("GoAround", Enum.RenderPriority.Character.Value + 2, step)
end

return GoAround
