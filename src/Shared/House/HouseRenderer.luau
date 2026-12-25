--!strict
-- Turns house data into parts. Parts are found by name and resized, never
-- rebuilt, so the client can preview a change on the same parts the server
-- owns.
local HousePlan = require(script.Parent.HousePlan)

local WALL_HEIGHT = 10
local BASE_HEIGHT = 1.2 -- what stays visible when a wall is cut away
local DOOR_HEIGHT = 8
local WINDOW_BOTTOM = 3.5
local WINDOW_TOP = 8
local THICKNESS = 1
local PATH_WIDTH = 6
local GATE_X = 8 -- middle of the gap in the fence
local GATE_Z = 34

local OUTER_COLOR = Color3.fromRGB(238, 230, 214)
local INNER_COLOR = Color3.fromRGB(224, 214, 226)
local GLASS_COLOR = Color3.fromRGB(170, 214, 235)
local PATH_COLOR = Color3.fromRGB(196, 190, 178)

local HouseRenderer = {}

local origin = CFrame.identity -- pivot of the map being rendered

local function getChild(parent: Instance, className: string, name: string): any
	local child = parent:FindFirstChild(name)
	if not child then
		child = Instance.new(className :: any)
		child.Name = name
		child.Parent = parent
	end
	return child
end

local function setBox(parent: Instance, name: string, size: Vector3, position: Vector3, setup: ((Part) -> ())?)
	local frame = origin * CFrame.new(position)
	local part = parent:FindFirstChild(name) :: Part?
	if not part then
		local created = Instance.new("Part")
		created.Name = name
		created.Anchored = true
		created.Locked = true -- can't be dragged by accident in Studio
		created.TopSurface = Enum.SurfaceType.Smooth
		created.BottomSurface = Enum.SurfaceType.Smooth
		if setup then
			setup(created)
		end
		created.Size = size
		created.CFrame = frame
		created.Parent = parent
		return
	end
	if part.Size ~= size then
		part.Size = size
	end
	if not part.CFrame:FuzzyEq(frame, 0.0001) then
		part.CFrame = frame
	end
end

local function renderWall(folder: Instance, state: HousePlan.State, id: string)
	local wall = state.walls[id]
	local model = getChild(folder, "Model", id)
	local isX = wall.axis == "X"
	local s, e = HousePlan.getSpan(state, id)
	-- X walls own the corners; Z walls fit between them.
	local first = if isX then s - THICKNESS / 2 else s + THICKNESS / 2
	local last = if isX then e + THICKNESS / 2 else e - THICKNESS / 2
	local color = if wall.outward then OUTER_COLOR else INNER_COLOR

	local count = 0
	local function piece(from: number, to: number, bottom: number, top: number, look: "base" | "upper" | "glass")
		count += 1
		local depth = if look == "glass" then 0.3 else THICKNESS
		local length = math.max(to - from, 0.05)
		local mid, y = (from + to) / 2, HousePlan.FLOOR_Y + (bottom + top) / 2
		setBox(
			model,
			`Piece{count}`,
			if isX then Vector3.new(length, top - bottom, depth) else Vector3.new(depth, top - bottom, length),
			if isX then Vector3.new(mid, y, wall.pos) else Vector3.new(wall.pos, y, mid),
			function(part)
				part.Color = if look == "glass" then GLASS_COLOR else color
				-- Not Material.Glass: highlights outline it even when it's invisible.
				part.Material = Enum.Material.SmoothPlastic
				part.Transparency = if look == "glass" then 0.6 else 0
				if look ~= "base" then
					part:AddTag("WallUpper")
				end
			end
		)
	end
	local function solid(from: number, to: number)
		piece(from, to, 0, BASE_HEIGHT, "base")
		piece(from, to, BASE_HEIGHT, WALL_HEIGHT, "upper")
	end

	local cursor = first
	for _, opening in wall.openings do
		local from, to = opening.at - opening.width / 2, opening.at + opening.width / 2
		solid(cursor, from)
		if opening.kind == "door" then
			piece(from, to, DOOR_HEIGHT, WALL_HEIGHT, "upper")
		else
			piece(from, to, 0, BASE_HEIGHT, "base")
			piece(from, to, BASE_HEIGHT, WINDOW_BOTTOM, "upper")
			piece(from, to, WINDOW_BOTTOM, WINDOW_TOP, "glass")
			piece(from, to, WINDOW_TOP, WALL_HEIGHT, "upper")
		end
		cursor = to
	end
	solid(cursor, last)

	local mid = (s + e) / 2
	model.WorldPivot = origin * CFrame.new(if isX then mid else wall.pos, HousePlan.FLOOR_Y, if isX then wall.pos else mid)
	if not model:HasTag("CutawayWall") then
		if wall.outward then
			model:SetAttribute(
				"Outward",
				if isX then Vector3.new(0, 0, wall.outward) else Vector3.new(wall.outward, 0, 0)
			)
		end
		model:AddTag("CutawayWall")
	end
end

local function renderFloor(folder: Instance, state: HousePlan.State, id: string)
	local room = state.rooms[id]
	local function edge(wallId: string): number
		local wall = state.walls[wallId]
		return wall.pos + (wall.outward or 0) * THICKNESS / 2
	end
	local left, right, back, front = edge(room.left), edge(room.right), edge(room.back), edge(room.front)
	setBox(
		folder,
		id,
		Vector3.new(right - left, HousePlan.FLOOR_Y, front - back),
		Vector3.new((left + right) / 2, HousePlan.FLOOR_Y / 2, (back + front) / 2),
		function(part)
			part.Color = room.color
			part.Material = Enum.Material.WoodPlanks
		end
	)
end

-- The garden path runs from the front door to the gap in the fence.
local function renderPath(folder: Instance, state: HousePlan.State)
	local front = state.walls.Front
	local doorX = GATE_X
	for _, opening in front.openings do
		if opening.kind == "door" then
			doorX = opening.at
		end
	end
	local function look(part: Part)
		part.Color = PATH_COLOR
		part.Material = Enum.Material.Concrete
	end
	local function strip(name: string, x0: number, x1: number, z0: number, z1: number, y: number)
		setBox(folder, name, Vector3.new(x1 - x0, 0.1, z1 - z0), Vector3.new((x0 + x1) / 2, y, (z0 + z1) / 2), look)
	end
	local half = PATH_WIDTH / 2
	local turnZ = GATE_Z - PATH_WIDTH
	strip("PathDoor", doorX - half, doorX + half, math.min(front.pos, turnZ - 0.1), turnZ, 0.25)
	strip("PathTurn", math.min(doorX, GATE_X) - half, math.max(doorX, GATE_X) + half, turnZ, GATE_Z, 0.25)
end

-- Where an item's model belongs, or nil if the house has no such item.
function HouseRenderer.getItemPivot(mapPivot: CFrame, state: HousePlan.State, model: Model): CFrame?
	local item = state.items[model.Name]
	if not item then
		return nil
	end
	return mapPivot
		* CFrame.new(item.x, HousePlan.getItemY(state, item), item.z)
		* CFrame.Angles(0, math.rad(item.rot), 0)
		-- A chair in use may be pulled up to the desk (see Server.Interactions).
		* (model:GetAttribute("Slide") or CFrame.identity)
end

local function renderItem(folder: Instance, state: HousePlan.State, id: string)
	local model = folder:FindFirstChild(id) :: Model?
	local pivot = model and HouseRenderer.getItemPivot(origin, state, model)
	if not model or not pivot then
		return
	end
	if not model:GetPivot():FuzzyEq(pivot, 0.001) then
		model:PivotTo(pivot)
	end
end

function HouseRenderer.render(map: Model, state: HousePlan.State)
	origin = map:GetPivot()
	local house = getChild(map, "Folder", "House")
	local walls = getChild(house, "Folder", "Walls")
	local floors = getChild(house, "Folder", "Floors")
	local path = getChild(house, "Folder", "Path")
	for id in state.walls do
		renderWall(walls, state, id)
	end
	for id in state.rooms do
		renderFloor(floors, state, id)
	end
	renderPath(path, state)
	local items = getChild(map, "Folder", "Items")
	for id in state.items do
		renderItem(items, state, id)
	end
end

return HouseRenderer
