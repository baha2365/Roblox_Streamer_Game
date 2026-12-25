--!strict
-- The rules of the house, as plain data and pure functions. The server uses
-- them to decide what is allowed, and the client uses the same ones to preview
-- a change while you drag.
--
-- A wall is one number: its position across its own direction. Its two ends
-- are the walls it touches, so moving a wall stretches or shrinks its
-- neighbours by itself.
--
-- All positions are relative to the pivot of the map, so the house works
-- wherever the map stands.

export type Opening = { kind: "door" | "window", at: number, width: number }
export type Wall = {
	axis: "X" | "Z", -- the direction the wall runs in
	pos: number, -- Z of a wall that runs along X, and the other way round
	from: string, -- the wall at its low end
	to: string, -- the wall at its high end
	outward: number?, -- which side is outside (-1 or 1); nil for inner walls
	openings: { Opening }, -- sorted by "at", a world coordinate along the wall
}
export type Room = { left: string, right: string, back: string, front: string, color: Color3 }
export type Item = {
	name: string,
	kind: "floor" | "rug" | "surface", -- surface items stand on tables
	w: number, -- footprint along X and Z before rotation
	d: number,
	top: number?, -- height of the tabletop, if things can stand on it
	x: number,
	z: number,
	rot: number, -- degrees
	on: string?, -- the item this one stands on
}
export type State = {
	walls: { [string]: Wall },
	rooms: { [string]: Room },
	items: { [string]: Item },
}
type Rect = { x: number, z: number, hx: number, hz: number, rot: number }

local HousePlan = {}

HousePlan.PLOT_MIN = Vector2.new(-38.5, -28.5)
HousePlan.PLOT_MAX = Vector2.new(38.5, 32.5)
HousePlan.FLOOR_Y = 0.4
HousePlan.LAWN_Y = 0.2
HousePlan.WALL_GRID = 1
HousePlan.ITEM_GRID = 0.25
HousePlan.ROTATION_STEP = 45

local HALF_WALL = 0.5
local MIN_WALL_GAP = 6 -- closest two parallel walls may get
local OPENING_MARGIN = 1 -- wall kept on each side of a door or window
local EPSILON = 0.05 -- touching is not overlapping

function HousePlan.snap(value: number, grid: number): number
	return math.floor(value / grid + 0.5) * grid
end

function HousePlan.clone(state: State): State
	local walls = {}
	for id, wall in state.walls do
		local copy = table.clone(wall)
		copy.openings = {}
		for i, opening in wall.openings do
			copy.openings[i] = table.clone(opening)
		end
		walls[id] = copy
	end
	local items = {}
	for id, item in state.items do
		items[id] = table.clone(item)
	end
	return { walls = walls, rooms = state.rooms, items = items }
end

---------------------------------------------------------------- shapes

local function rotate(x: number, z: number, degrees: number): (number, number)
	local a = math.rad(degrees)
	local cos, sin = math.cos(a), math.sin(a)
	return x * cos + z * sin, -x * sin + z * cos
end

local function corners(r: Rect): { Vector2 }
	local list = {}
	for _, s in { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } } do
		local dx, dz = rotate(s[1] * r.hx, s[2] * r.hz, r.rot)
		table.insert(list, Vector2.new(r.x + dx, r.z + dz))
	end
	return list
end

-- Separating axis test for two rotated rectangles.
local function overlaps(a: Rect, b: Rect): boolean
	local ca, cb = corners(a), corners(b)
	for _, degrees in { a.rot, a.rot + 90, b.rot, b.rot + 90 } do
		local ax, az = rotate(1, 0, degrees)
		local axis = Vector2.new(ax, az)
		local minA, maxA, minB, maxB = math.huge, -math.huge, math.huge, -math.huge
		for i = 1, 4 do
			local pa, pb = ca[i]:Dot(axis), cb[i]:Dot(axis)
			minA, maxA = math.min(minA, pa), math.max(maxA, pa)
			minB, maxB = math.min(minB, pb), math.max(maxB, pb)
		end
		if maxA <= minB + EPSILON or maxB <= minA + EPSILON then
			return false
		end
	end
	return true
end

local function itemRect(item: Item): Rect
	return { x = item.x, z = item.z, hx = item.w / 2, hz = item.d / 2, rot = item.rot }
end

local function contains(r: Rect, point: Vector2, margin: number): boolean
	local dx, dz = rotate(point.X - r.x, point.Y - r.z, -r.rot)
	return math.abs(dx) <= r.hx + margin and math.abs(dz) <= r.hz + margin
end

function HousePlan.getSpan(state: State, id: string): (number, number)
	local wall = state.walls[id]
	return state.walls[wall.from].pos, state.walls[wall.to].pos
end

local function wallRect(state: State, id: string): Rect
	local wall = state.walls[id]
	local s, e = HousePlan.getSpan(state, id)
	local mid, half = (s + e) / 2, (e - s) / 2 + HALF_WALL
	if wall.axis == "X" then
		return { x = mid, z = wall.pos, hx = half, hz = HALF_WALL, rot = 0 }
	end
	return { x = wall.pos, z = mid, hx = HALF_WALL, hz = half, rot = 0 }
end

function HousePlan.isInside(state: State, x: number, z: number): boolean
	for _, room in state.rooms do
		if
			x >= state.walls[room.left].pos
			and x <= state.walls[room.right].pos
			and z >= state.walls[room.back].pos
			and z <= state.walls[room.front].pos
		then
			return true
		end
	end
	return false
end

-- Height of the bottom of an item.
function HousePlan.getItemY(state: State, item: Item): number
	local support = item.on and state.items[item.on]
	if support then
		return HousePlan.getItemY(state, support) + (support.top or 0)
	end
	return if HousePlan.isInside(state, item.x, item.z) then HousePlan.FLOOR_Y else HousePlan.LAWN_Y
end

---------------------------------------------------------------- furniture

-- Rugs lie under furniture, so they only collide with other rugs.
local function sameLayer(a: Item, b: Item): boolean
	return a.kind == b.kind and a.on == b.on
end

-- Returns why an item can't be where it is, or nil if it is fine.
function HousePlan.checkItem(state: State, id: string): string?
	local item = state.items[id]
	local rect = itemRect(item)

	if item.kind == "surface" then
		local support = item.on and state.items[item.on]
		if not support or not support.top then
			return "Put this on a desk, table or counter"
		end
		for _, corner in corners(rect) do
			if not contains(itemRect(support), corner, EPSILON) then
				return `It doesn't fit on the {support.name}`
			end
		end
	else
		for _, c in corners(rect) do
			if
				c.X < HousePlan.PLOT_MIN.X - EPSILON
				or c.X > HousePlan.PLOT_MAX.X + EPSILON
				or c.Y < HousePlan.PLOT_MIN.Y - EPSILON
				or c.Y > HousePlan.PLOT_MAX.Y + EPSILON
			then
				return "That's outside your lot"
			end
		end
		for wallId in state.walls do
			if overlaps(rect, wallRect(state, wallId)) then
				return "A wall is in the way"
			end
		end
	end

	for otherId, other in state.items do
		if otherId ~= id and sameLayer(item, other) and overlaps(rect, itemRect(other)) then
			return `The {other.name} is in the way`
		end
	end
	return nil
end

-- A copy of the house with one item moved, along with anything standing on it.
-- This doesn't check that the new place is allowed.
function HousePlan.withItem(state: State, id: string, x: number, z: number, rot: number, on: string?): State
	local result = HousePlan.clone(state)
	local item = result.items[id]
	for _, child in result.items do
		if child.on == id then
			local dx, dz = rotate(child.x - item.x, child.z - item.z, rot - item.rot)
			child.x, child.z = x + dx, z + dz
			child.rot = (child.rot + rot - item.rot) % 360
		end
	end
	item.x, item.z, item.rot, item.on = x, z, rot % 360, on
	return result
end

-- Finds the tabletop at a point, and keeps the item inside its edges.
function HousePlan.fitOnSurface(state: State, id: string, supportId: string, x: number, z: number, rot: number): (number, number)
	local item, support = state.items[id], state.items[supportId]
	local relative = rot - support.rot
	if relative % 90 ~= 0 then
		return x, z
	end
	local turned = relative % 180 ~= 0
	local hw, hd = (if turned then item.d else item.w) / 2, (if turned then item.w else item.d) / 2
	local limitX, limitZ = support.w / 2 - hw, support.d / 2 - hd
	if limitX < 0 or limitZ < 0 then
		return x, z
	end
	local dx, dz = rotate(x - support.x, z - support.z, -support.rot)
	dx, dz = rotate(math.clamp(dx, -limitX, limitX), math.clamp(dz, -limitZ, limitZ), support.rot)
	return support.x + dx, support.z + dz
end

function HousePlan.isOverItem(state: State, id: string, x: number, z: number): boolean
	return contains(itemRect(state.items[id]), Vector2.new(x, z), 0.75)
end

-- Moves every misplaced item to the nearest spot where it fits. Returns the
-- new house and the names of the items that moved.
function HousePlan.repair(state: State): (State, { string })
	local current = state
	local repaired: { string } = {}

	local function try(id: string, x: number, z: number, on: string?): boolean
		local candidate = HousePlan.withItem(current, id, x, z, current.items[id].rot, on)
		if HousePlan.checkItem(candidate, id) then
			return false
		end
		current = candidate
		table.insert(repaired, current.items[id].name)
		return true
	end

	local function repairFloorItem(id: string)
		local item = current.items[id]
		local inside = HousePlan.isInside(current, item.x, item.z)
		-- First look on the same side of the walls, then anywhere.
		for _, anywhere in { false, true } do
			for distance = 0.5, 80, 0.5 do
				for i = 1, 16 do
					local angle = i / 16 * 2 * math.pi
					local x = HousePlan.snap(item.x + math.cos(angle) * distance, HousePlan.ITEM_GRID)
					local z = HousePlan.snap(item.z + math.sin(angle) * distance, HousePlan.ITEM_GRID)
					if (anywhere or HousePlan.isInside(current, x, z) == inside) and try(id, x, z, nil) then
						return
					end
				end
			end
		end
	end

	local function repairSurfaceItem(id: string)
		local item = current.items[id]
		local supports: { string } = {}
		for supportId, support in current.items do
			if support.top then
				table.insert(supports, supportId)
			end
		end
		table.sort(supports, function(a, b)
			if (a == item.on) ~= (b == item.on) then
				return a == item.on
			end
			return a < b
		end)
		for _, supportId in supports do
			local support = current.items[supportId]
			local x, z = HousePlan.fitOnSurface(current, id, supportId, support.x, support.z, item.rot)
			if try(id, x, z, supportId) then
				return
			end
		end
	end

	-- Tables first, so the things on them have somewhere to stand.
	for _, surfaces in { false, true } do
		for id, item in state.items do
			if (item.kind == "surface") == surfaces and HousePlan.checkItem(current, id) then
				if surfaces then
					repairSurfaceItem(id)
				else
					repairFloorItem(id)
				end
			end
		end
	end
	return current, repaired
end

---------------------------------------------------------------- walls

-- Corners and T-junctions along a wall, in order.
local function getJunctions(state: State, id: string): { number }
	local s, e = HousePlan.getSpan(state, id)
	local list = { s, e }
	for otherId, other in state.walls do
		if (other.from == id or other.to == id) and other.pos > s and other.pos < e then
			table.insert(list, other.pos)
		end
	end
	table.sort(list)
	return list
end

-- Slides doors and windows along when their piece of wall gets too short.
local function fitOpenings(before: State, after: State): string?
	for id, wall in after.walls do
		local oldJunctions, newJunctions = getJunctions(before, id), getJunctions(after, id)
		if #oldJunctions ~= #newJunctions then
			return "Those walls are too close"
		end
		for k = 1, #oldJunctions - 1 do
			local group: { Opening } = {}
			for _, opening in wall.openings do
				if opening.at > oldJunctions[k] and opening.at < oldJunctions[k + 1] then
					table.insert(group, opening)
				end
			end
			local low = newJunctions[k] + OPENING_MARGIN
			local high = newJunctions[k + 1] - OPENING_MARGIN
			local cursor = low
			for _, opening in group do
				opening.at = math.max(opening.at, cursor + opening.width / 2)
				cursor = opening.at + opening.width / 2 + OPENING_MARGIN
			end
			cursor = high
			for i = #group, 1, -1 do
				local opening = group[i]
				opening.at = math.min(opening.at, cursor - opening.width / 2)
				cursor = opening.at - opening.width / 2 - OPENING_MARGIN
			end
			local first = group[1]
			if first and first.at - first.width / 2 < low - EPSILON then
				return `The {first.kind} doesn't fit in a shorter wall`
			end
		end
	end
	return nil
end

local function checkWall(state: State, id: string): string?
	local wall = state.walls[id]
	local isX = wall.axis == "X"
	local low = if isX then HousePlan.PLOT_MIN.Y else HousePlan.PLOT_MIN.X
	local high = if isX then HousePlan.PLOT_MAX.Y else HousePlan.PLOT_MAX.X
	if wall.pos - HALF_WALL < low or wall.pos + HALF_WALL > high then
		return "That's the edge of your lot"
	end
	local s, e = HousePlan.getSpan(state, id)
	for otherId, other in state.walls do
		if otherId ~= id and other.axis == wall.axis and math.abs(other.pos - wall.pos) < MIN_WALL_GAP then
			local os, oe = HousePlan.getSpan(state, otherId)
			if os < e and oe > s then
				return "A room can't get smaller than this"
			end
		end
	end
	return nil
end

-- The wall shoves furniture ahead of it, and that furniture shoves more.
local function pushItems(before: State, state: State, wallId: string, dx: number, dz: number): string?
	local moved: { [string]: boolean } = {}
	local queue: { string } = {}
	local function push(id: string)
		moved[id] = true
		table.insert(queue, id)
		local item = state.items[id]
		item.x += dx
		item.z += dz
		for _, child in state.items do
			if child.on == id then
				child.x += dx
				child.z += dz
			end
		end
	end

	local rect = wallRect(state, wallId)
	for id, item in state.items do
		if item.kind ~= "surface" and overlaps(rect, itemRect(item)) then
			push(id)
		end
	end
	while #queue > 0 do
		local pusher = state.items[table.remove(queue) :: string]
		for id, item in state.items do
			if not moved[id] and item.kind ~= "surface" and sameLayer(pusher, item) then
				if overlaps(itemRect(pusher), itemRect(item)) then
					push(id)
				end
			end
		end
	end
	for id, item in state.items do
		-- An item that was already misplaced must not jam every wall.
		if item.kind ~= "surface" and HousePlan.checkItem(state, id) and not HousePlan.checkItem(before, id) then
			return `There's no room to push the {item.name}`
		end
	end
	return nil
end

-- Moves a wall toward a position, one grid step at a time, and stops at the
-- first thing that blocks it. Returns the new house and what stopped it.
function HousePlan.moveWall(state: State, id: string, target: number): (State, string?)
	local isX = state.walls[id].axis == "X"
	target = HousePlan.snap(target, HousePlan.WALL_GRID)
	local current = state
	while math.abs(target - current.walls[id].pos) > 0.01 do
		local direction = math.sign(target - current.walls[id].pos) * HousePlan.WALL_GRID
		local nextState = HousePlan.clone(current)
		nextState.walls[id].pos += direction
		local reason = checkWall(nextState, id)
			or fitOpenings(current, nextState)
			or pushItems(current, nextState, id, if isX then 0 else direction, if isX then direction else 0)
		if reason then
			return current, reason
		end
		current = nextState
	end
	return current, nil
end

---------------------------------------------------------------- people

-- Nearest spot where a character isn't inside a wall or furniture.
function HousePlan.findFreeSpot(state: State, x: number, z: number, radius: number): (number, number)
	local solids: { Rect } = {}
	for id, wall in state.walls do
		local rect = wallRect(state, id)
		local isX = wall.axis == "X"
		local cursor = (if isX then rect.x - rect.hx else rect.z - rect.hz)
		local finish = (if isX then rect.x + rect.hx else rect.z + rect.hz)
		local function add(s: number, e: number)
			local mid, half = (s + e) / 2, (e - s) / 2
			table.insert(
				solids,
				if isX
					then { x = mid, z = wall.pos, hx = half, hz = HALF_WALL, rot = 0 }
					else { x = wall.pos, z = mid, hx = HALF_WALL, hz = half, rot = 0 }
			)
		end
		for _, opening in wall.openings do
			if opening.kind == "door" then
				add(cursor, opening.at - opening.width / 2)
				cursor = opening.at + opening.width / 2
			end
		end
		add(cursor, finish)
	end
	for _, item in state.items do
		if item.kind == "floor" then
			table.insert(solids, itemRect(item))
		end
	end
	local function isFree(px: number, pz: number): boolean
		local body = { x = px, z = pz, hx = radius, hz = radius, rot = 0 }
		for _, solid in solids do
			if overlaps(body, solid) then
				return false
			end
		end
		return true
	end
	for distance = 0, 40 do
		local steps = if distance == 0 then 1 else 16
		for i = 1, steps do
			local angle = i / steps * 2 * math.pi
			local px, pz = x + math.cos(angle) * distance, z + math.sin(angle) * distance
			if isFree(px, pz) then
				return px, pz
			end
		end
	end
	return x, z
end

return HousePlan
