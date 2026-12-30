--!strict
-- What is around the player's character: the zombies, and the places on a grid
-- where it can stand. BackAway and GoAround choose their ways with it.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Floors = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Floors"))
local Train = require(ReplicatedStorage.Shared:WaitForChild("Train"))
local ClickToMove = require(script.Parent.ClickToMove)

local LOOK_TIME = 0.1 -- seconds between looking for zombies
local NOTICE_DISTANCE = 40 -- zombies farther away don't matter
local CELL = 2 -- studs
local KEEP_TIME = 3 -- seconds to remember if a cell is free; up to twice that
local BODY = Vector3.new(2.4, 3.6, 2.4) -- the room it needs, above low steps
local STEP = 1
local DANGER_RADIUS = 7 -- a way this close to a zombie counts as longer
local DANGER = 6
local TOUCH = 2.8 -- closer than this, the zombie itself is in the way

export type Zombie = { root: BasePart, position: Vector3, distance: number, isOpen: boolean, isAsleep: boolean }
export type Cell = { x: number, z: number }

local Surroundings = {
	RADIUS = 7, -- cells from the character to the edge of the grid
	OPEN_RADIUS = 3, -- cells that countFree looks around each one
	BLOCKED = 1000, -- the price of a cell that a zombie stands on
	SQUEEZE = 20, -- and of one beside it, for a body that is even closer to it
}

local zombies: { Zombie } = {}
local nearest: Zombie? = nil
local lookedAt = 0

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

---------------------------------------------------------------- zombies

-- Like Floors.isSameFloor, but on the stairs both floors they join count.
local function canMeet(here: Floors.Place, other: Floors.Place): boolean
	if here.building and here.building == other.building then
		return here.low <= other.high and here.high >= other.low
	end
	return Floors.isSameFloor(here, other)
end

-- Looks where the zombies are, a few times per second.
function Surroundings.look(root: BasePart, feet: Vector3)
	if os.clock() - lookedAt < LOOK_TIME then
		return
	end
	lookedAt = os.clock()
	table.clear(zombies)
	nearest = nil
	local place = Floors.locate(feet)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	local walls = Floors.getSolids()
	local houseWalls = Floors.getHouseWalls()
	if houseWalls then
		table.insert(walls, houseWalls)
	end
	params.FilterDescendantsInstances = walls
	for _, model in CollectionService:GetTagged("Zombie") do
		local zombieRoot = model:FindFirstChild("HumanoidRootPart") :: BasePart?
		local zombieFeet = Floors.getFeet(model :: Model)
		if not zombieRoot or not zombieFeet or not model:IsDescendantOf(workspace) then
			continue
		end
		local offset = zombieRoot.Position - root.Position
		local distance = flat(offset).Magnitude
		if distance > NOTICE_DISTANCE or not canMeet(place, Floors.locate(zombieFeet)) then
			continue
		end
		local zombie = {
			root = zombieRoot,
			position = flat(zombieRoot.Position),
			distance = distance,
			isOpen = workspace:Raycast(root.Position, offset, params) == nil,
			isAsleep = model:GetAttribute("Asleep") == true,
		}
		table.insert(zombies, zombie)
		if zombie.isOpen and not zombie.isAsleep and (not nearest or distance < nearest.distance) then
			nearest = zombie
		end
	end
end

function Surroundings.getZombies(): { Zombie }
	return zombies
end

-- The nearest one that is awake, without a wall in between.
function Surroundings.getNearest(): Zombie?
	return nearest
end

-- Studs in a straight line from a point to the nearest zombie.
function Surroundings.getGap(point: Vector3): number
	local gap = math.huge
	local at = flat(point)
	for _, zombie in zombies do
		gap = math.min(gap, (zombie.position - at).Magnitude)
	end
	return gap
end

---------------------------------------------------------------- free space

local known: { [number]: { isFree: boolean, untilTime: number } } = {}
local knownHeight = 0
local isAboard = false -- on the train the cells move with it
local ownGap = math.huge -- studs from the character to the nearest zombie
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = true
local overlapParams = OverlapParams.new()
overlapParams.FilterType = Enum.RaycastFilterType.Exclude
overlapParams.RespectCanCollide = true
overlapParams.MaxParts = 1

-- Characters and zombies move, so they don't make a cell taken.
local function ignoreBodies()
	local ignored: { Instance } = {}
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(ignored, other.Character)
		end
	end
	local folder = workspace:FindFirstChild("Zombies")
	if folder then
		table.insert(ignored, folder)
	end
	rayParams.FilterDescendantsInstances = ignored
	overlapParams.FilterDescendantsInstances = ignored
end

function Surroundings.getKey(x: number, z: number): number
	return x * 65536 + z
end

local function getOrigin(): Vector3
	return if isAboard then Train.getShift() else Vector3.zero
end

function Surroundings.toCell(point: Vector3): Cell
	point -= getOrigin()
	return { x = math.round(point.X / CELL), z = math.round(point.Z / CELL) }
end

function Surroundings.toPoint(x: number, z: number): Vector3
	return Vector3.new(x * CELL, knownHeight, z * CELL) + getOrigin()
end

-- True if the character can stand there: ground at its height that is not
-- stairs, and no wall, furniture or tree.
local function checkCell(x: number, z: number): boolean
	local point = Surroundings.toPoint(x, z)
	local ground = workspace:Raycast(point + Vector3.new(0, 2, 0), Vector3.new(0, -2 - STEP, 0), rayParams)
	if not ground or ground.Position.Y > knownHeight + STEP or Floors.isStairs(ground.Instance) then
		return false
	end
	if ClickToMove.isOnFurniture(point) then
		return false
	end
	local middle = Vector3.new(point.X, ground.Position.Y + STEP + BODY.Y / 2, point.Z)
	return #workspace:GetPartBoundsInBox(CFrame.new(middle), BODY, overlapParams) == 0
end

local function isFree(x: number, z: number): boolean
	local key = Surroundings.getKey(x, z)
	local cell = known[key]
	local now = os.clock()
	if not cell or now > cell.untilTime then
		-- Not all at the same moment, which would be felt on a phone.
		cell = { isFree = checkCell(x, z), untilTime = now + KEEP_TIME * (1 + math.random()) }
		known[key] = cell
	end
	return cell.isFree
end

-- The free cell a body is on, or else the nearest one.
local function findCell(point: Vector3): Cell?
	local middle = Surroundings.toCell(point)
	local best, bestDistance = nil :: Cell?, math.huge
	for x = middle.x - 2, middle.x + 2 do
		for z = middle.z - 2, middle.z + 2 do
			local distance = flat(Surroundings.toPoint(x, z) - point).Magnitude
			if distance < bestDistance and isFree(x, z) then
				best, bestDistance = { x = x, z = z }, distance
			end
		end
	end
	return best
end

-- The shortest ways from some points to all cells around the middle one.
function Surroundings.flood(
	points: { Vector3 },
	middle: Cell,
	priceOf: ((Vector3) -> number)?
): ({ [number]: number }, { [number]: Cell }, { [number]: Cell })
	local costs: { [number]: number } = {}
	local cells: { [number]: Cell } = {}
	local previous: { [number]: Cell } = {}
	local open: { [number]: boolean } = {}
	local prices: { [number]: number } = {}
	for _, point in points do
		local cell = findCell(point)
		if cell then
			local key = Surroundings.getKey(cell.x, cell.z)
			costs[key] = math.min(costs[key] or math.huge, flat(Surroundings.toPoint(cell.x, cell.z) - point).Magnitude)
			cells[key] = cell
			open[key] = true
		end
	end
	while true do
		local key, cost = nil :: number?, math.huge
		for other in open do
			if costs[other] < cost then
				key, cost = other, costs[other]
			end
		end
		if not key then
			return costs, cells, previous
		end
		open[key] = nil
		local cell = cells[key]
		for dx = -1, 1 do
			for dz = -1, 1 do
				local x, z = cell.x + dx, cell.z + dz
				if costs[Surroundings.getKey(x, z)] and not open[Surroundings.getKey(x, z)] then
					continue -- done, or the cell itself
				elseif math.max(math.abs(x - middle.x), math.abs(z - middle.z)) > Surroundings.RADIUS then
					continue
				end
				-- Not diagonally around the corner of something.
				if not isFree(x, z) or not isFree(cell.x + dx, cell.z) or not isFree(cell.x, cell.z + dz) then
					continue
				end
				local nextKey = Surroundings.getKey(x, z)
				local price = prices[nextKey]
				if not price then
					price = if priceOf then priceOf(Surroundings.toPoint(x, z)) else 1
					prices[nextKey] = price
				end
				local new = cost + price * (if dx == 0 or dz == 0 then CELL else CELL * math.sqrt(2))
				if new < (costs[nextKey] or math.huge) then
					costs[nextKey] = new
					cells[nextKey] = { x = x, z = z }
					previous[nextKey] = cell
					open[nextKey] = true
				end
			end
		end
	end
end

-- Counts the free cells around any cell near the middle one, quickly.
function Surroundings.countFree(middle: Cell): (Cell) -> number
	local reach = Surroundings.RADIUS + Surroundings.OPEN_RADIUS
	local width = 2 * reach + 2
	local x0, z0 = middle.x - reach - 1, middle.z - reach - 1
	-- sums[i * width + j + 1]: free cells in the first i columns and j rows.
	local sums = table.create(width * width, 0)
	for i = 1, width - 1 do
		local column = 0
		for j = 1, width - 1 do
			if isFree(x0 + i, z0 + j) then
				column += 1
			end
			sums[i * width + j + 1] = sums[(i - 1) * width + j + 1] + column
		end
	end
	return function(cell)
		local i, j = cell.x - x0, cell.z - z0
		local i1, i2 = i - Surroundings.OPEN_RADIUS - 1, i + Surroundings.OPEN_RADIUS
		local j1, j2 = j - Surroundings.OPEN_RADIUS, j + Surroundings.OPEN_RADIUS + 1
		return sums[i2 * width + j2] - sums[i1 * width + j2] - sums[i2 * width + j1] + sums[i1 * width + j1]
	end
end

---------------------------------------------------------------- ways

-- The height of the ground around the character. Not its own feet, because it
-- can be pushed onto a desk.
local function getGroundHeight(feet: Vector3): number
	local floorHeight = Floors.getFloorY(Floors.locate(feet))
	if floorHeight then
		return floorHeight
	end
	local height = feet.Y
	for _, zombie in zombies do
		local model = zombie.root.Parent
		local zombieFeet = if model and zombie.distance < 10 then Floors.getFeet(model :: Model) else nil
		if zombieFeet then
			height = math.min(height, zombieFeet.Y)
		end
	end
	return height
end

-- Call this before the functions below and above that look at cells.
function Surroundings.prepare(feet: Vector3)
	local height = getGroundHeight(feet)
	local nowAboard = Train.isAboard(feet)
	if math.abs(height - knownHeight) > 0.7 or nowAboard ~= isAboard then
		table.clear(known)
		knownHeight = height
		isAboard = nowAboard
	end
	ownGap = Surroundings.getGap(feet)
	ignoreBodies()
end

-- How much longer a way counts at a point, because of the zombies there.
function Surroundings.getPrice(point: Vector3): number
	local gap = Surroundings.getGap(point)
	if gap < TOUCH then
		return if gap > ownGap then Surroundings.SQUEEZE else Surroundings.BLOCKED
	end
	return 1 + DANGER * math.max(0, 1 - gap / DANGER_RADIUS)
end

-- True if it can walk straight to a point without touching anything or coming
-- closer to a zombie.
function Surroundings.isStraight(from: Vector3, to: Vector3): boolean
	local offset = flat(to - from)
	local limit = math.min(Surroundings.getGap(from) - 0.5, DANGER_RADIUS)
	local count = math.ceil(offset.Magnitude)
	for i = 1, count do
		local point = from + offset * (i / count)
		local cell = Surroundings.toCell(point)
		if not isFree(cell.x, cell.z) or Surroundings.getGap(point) < limit then
			return false
		end
	end
	return true
end

-- The point to walk straight to on the way to a cell, from what flood returned.
function Surroundings.getFirstPoint(
	feet: Vector3,
	key: number,
	cells: { [number]: Cell },
	previous: { [number]: Cell }
): Vector3
	local cell = cells[key]
	while true do
		local point = Surroundings.toPoint(cell.x, cell.z)
		local before = previous[Surroundings.getKey(cell.x, cell.z)]
		if not before or not previous[Surroundings.getKey(before.x, before.z)] then
			return point
		elseif Surroundings.isStraight(feet, point) then
			return point
		end
		cell = before
	end
end

return Surroundings
