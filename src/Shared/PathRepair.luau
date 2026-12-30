--!strict
-- PathfindingService cuts corners by a stud or two, at any agent radius, and
-- puts some points right on the edge of a wall. A body that follows such a way
-- runs into the end of a wall and stays there. This moves those points away
-- from walls and adds a point beside every corner that a way would hit. It also
-- leaves out points that a way only visits to turn back: with a new way every
-- second, a zombie would walk to and fro there.
local RADII = { 1.6, 1 } -- a body with some space around it, and a tight fit
local ABOVE = 2.6 -- studs; furniture is lower, and paths avoid that by themselves
local STEEP = 1.5 -- studs; steps between floors are left alone
local DISTANCES = { 1.5, 2.5, 4 } -- from a bad place to a new point
local DIRECTIONS = 12
local SPUR = 6 -- studs; how far a way goes at most before it turns back
local TURN = 0.25 -- cosine of the angle from which a corner is a turn back

type Body = { radius: number, up: Vector3, params: RaycastParams, overlap: OverlapParams }

local PathRepair = {}

local function getSolids(): { Instance }
	local solids = {}
	for _, name in { "Buildings", "City", "TestMap", "Railway", "Rural" } do
		local solid = workspace:FindFirstChild(name)
		if solid then
			table.insert(solids, solid)
		end
	end
	return solids
end

local function getBodies(): { Body }
	local solids = getSolids()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.RespectCanCollide = true
	params.FilterDescendantsInstances = solids
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Include
	overlap.RespectCanCollide = true
	overlap.MaxParts = 1
	overlap.FilterDescendantsInstances = solids
	local bodies = {}
	for _, radius in RADII do
		table.insert(bodies, {
			radius = radius,
			up = Vector3.new(0, ABOVE + radius, 0),
			params = params,
			overlap = overlap,
		})
	end
	return bodies
end

local function cast(from: Vector3, to: Vector3, body: Body): RaycastResult?
	if (to - from).Magnitude < 0.05 then
		return nil
	end
	return workspace:Spherecast(from + body.up, body.radius, to - from, body.params)
end

local function isFree(point: Vector3, body: Body): boolean
	return #workspace:GetPartBoundsInRadius(point + body.up, body.radius, body.overlap) == 0
end

-- Places around a point that can be walked to, the shortest way first.
local function getSpots(from: Vector3, around: Vector3, to: Vector3, body: Body): { Vector3 }
	local spots = {}
	for _, distance in DISTANCES do
		for i = 1, DIRECTIONS do
			local angle = i / DIRECTIONS * 2 * math.pi
			local spot = around + Vector3.new(math.cos(angle), 0, math.sin(angle)) * distance
			if isFree(spot, body) and not cast(from, spot, body) then
				table.insert(spots, { at = spot, length = (spot - from).Magnitude + (to - spot).Magnitude })
			end
		end
	end
	table.sort(spots, function(a, b)
		return a.length < b.length
	end)
	local places = {}
	for _, spot in spots do
		table.insert(places, spot.at)
	end
	return places
end

-- Points from one place to the next, without the first, or nil if every way
-- that was tried hits something.
local function connect(from: Vector3, to: Vector3, body: Body, tries: number): { Vector3 }?
	local hit = cast(from, to, body)
	if not hit then
		return { to }
	end
	local center = from + (to - from).Unit * hit.Distance
	local spots = getSpots(from, center, to, body)
	for _, spot in spots do
		if not cast(spot, to, body) then
			return { spot, to }
		end
	end
	if tries > 0 then
		for i = 1, math.min(6, #spots) do
			local rest = connect(spots[i], to, body, tries - 1)
			if rest then
				table.insert(rest, 1, spots[i])
				return rest
			end
		end
	end
	return nil
end

local function isLevel(a: Vector3, b: Vector3): boolean
	return math.abs(a.Y - b.Y) < STEEP
end

-- True if nothing lies on the ground between two points, not even furniture.
local function isGroundFree(from: Vector3, to: Vector3, body: Body): boolean
	local up = Vector3.new(0, 1.8, 0)
	return (to - from).Magnitude < 0.05 or workspace:Spherecast(from + up, 0.8, to - from, body.params) == nil
end

local function dropSpurs(points: { Vector3 }, body: Body): { Vector3 }
	local result = { points[1] }
	for i = 2, #points do
		local from, point, after = result[#result], points[i], points[i + 1]
		if after and isLevel(from, point) and isLevel(point, after) then
			local there = (point - from) * Vector3.new(1, 0, 1)
			local back = (after - point) * Vector3.new(1, 0, 1)
			if there.Magnitude < 0.05 then
				continue
			elseif there.Magnitude < SPUR and there:Dot(back) < TURN * there.Magnitude * back.Magnitude then
				local way = connect(from, after, body, 0)
				local last = from
				for _, new in way or {} do
					if not isGroundFree(last, new, body) then
						way = nil
						break
					end
					last = new
				end
				if way then
					continue
				end
			end
		end
		table.insert(result, point)
	end
	return result
end

-- A point that is too close to a wall, moved away from it.
local function moveAway(from: Vector3, point: Vector3, after: Vector3, bodies: { Body }): Vector3
	for i, body in bodies do
		if i < #bodies and not isFree(from, body) then
			continue
		end
		if isFree(point, body) then
			return point
		end
		-- Only good if the next point can be reached from there, too.
		for _, spot in getSpots(from, point, after, body) do
			if not cast(spot, after, body) then
				return spot
			end
		end
	end
	return getSpots(from, point, after, bodies[#bodies])[1] or point
end

-- The repaired way, and how many pieces of it still hit something.
local function repairWith(points: { Vector3 }, bodies: { Body }): ({ Vector3 }, number)
	local result = { points[1] }
	local bad = 0
	for i = 2, #points do
		local from, point, after = result[#result], points[i], points[i + 1]
		if not isLevel(from, point) then
			table.insert(result, point)
			continue
		end
		if after and isLevel(point, after) then
			point = moveAway(from, point, after, bodies)
		end
		local way = nil
		for j, body in bodies do
			-- A cast doesn't see the walls it starts in, so there must be space here.
			if j < #bodies and not isFree(from, body) then
				continue
			end
			way = connect(from, point, body, if #bodies == 1 then 2 else 1)
			if way then
				break
			end
		end
		if not way then
			bad += 1
		end
		for _, new in way or { point } do
			table.insert(result, new)
		end
	end
	return result, bad
end

function PathRepair.repair(points: { Vector3 }): { Vector3 }
	if #points < 2 then
		return points
	end
	local bodies = getBodies()
	points = dropSpurs(points, bodies[#bodies])
	local result, bad = repairWith(points, bodies)
	if bad > 0 then
		-- Keeping away from walls can lead past a narrow door.
		local tight, tightBad = repairWith(points, { bodies[#bodies] })
		if tightBad < bad then
			return tight
		end
	end
	return result
end

return PathRepair
