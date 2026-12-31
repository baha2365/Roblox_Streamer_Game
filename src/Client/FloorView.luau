--!strict
-- Shows only the floor this player's character is on, together with the stairs
-- that lead up and down from it. Every other floor is invisible, and so are the
-- zombies, dogs and players there. The wagons of the train open together: on
-- board, the inside of the whole train is visible.
--
-- From outside, the whole building is visible. If it stands in front of the
-- character, it fades like the trees do (see SeeThrough): only its outer walls and
-- roof are left, almost clear, and nothing shows what is inside.
--
-- Only this player's view changes: hidden floors stay solid, so everybody can
-- be on a floor of their own. SunBlocker keeps the shadows of what is hidden.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Floors = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Floors"))
local SunBlocker = require(script.Parent.SunBlocker)

-- Shown instead of a floor number
local WHOLE = 0 -- everything is visible
local FADED = -1 -- only the outside, almost clear

local FADE = 0.85 -- how transparent a faded building is
local SPEED = 10 -- higher fades faster
local SIDE = 1.5 -- studs that are kept free on both sides of the character
local EYE_GAP = 2 -- a building this close to the camera fades too

local player = Players.LocalPlayer

local FloorView = {}

-- What is shown or hidden as one: a flight of stairs, a wall, the furniture of a
-- floor and so on. The shell is what can be seen from outside.
type Unit = { root: Instance, kind: string, index: number, isShell: boolean, hidden: boolean? }

local shown: { [Model]: number } = {} -- the visible floor of each building
local units: { [Model]: { Unit } } = {}
local watched: { [Model]: boolean } = {}
local shares: { [Model]: number } = {} -- 1 is faded
local shells: { [Model]: { Instance } } = {} -- the parts of those that are fading
local updatedAt = os.clock()
local hiddenBodies: { [Model]: boolean } = {}
local here: Floors.Place? = nil -- where this player's character is

local function getUnits(building: Model): { Unit }
	local known = units[building]
	if known then
		return known
	end
	local list: { Unit } = {}
	local isWagon = Floors.isWagon(building)
	for _, folder in building:GetChildren() do
		local kind, number = string.match(folder.Name, "^(%a+)(%d*)$")
		local index = tonumber(number) or 0
		local function add(root: Instance, isShell: boolean)
			table.insert(list, { root = root, kind = kind or "", index = index, isShell = isShell })
		end
		if folder:IsA("BasePart") then
			continue
		elseif kind ~= "Floor" then
			add(folder, kind == "Roof" or kind == "Facade")
			continue
		end
		for _, group in folder:GetChildren() do
			if group.Name == "Walls" then
				for _, wall in group:GetChildren() do
					add(wall, isWagon or wall:GetAttribute("Outward") ~= nil)
				end
			else
				add(group, if isWagon then group.Name ~= "Props" else group.Name == "Outside")
			end
		end
	end
	units[building] = list
	if not watched[building] then
		watched[building] = true
		building.DescendantAdded:Connect(function() -- parts that arrive late
			units[building] = nil
			shells[building] = nil
			shown[building] = nil
			SunBlocker.forgetBuilding(building)
		end)
	end
	return list
end

local function setPartHidden(instance: Instance, hidden: boolean)
	if instance:IsA("BasePart") then
		-- WallCutaway uses Transparency; the two add up.
		instance.LocalTransparencyModifier = if hidden then 1 else 0
		instance.CastShadow = not hidden and instance.Transparency < 1 and not instance:HasTag("NoShadow")
	elseif instance:IsA("Decal") then
		instance.LocalTransparencyModifier = if hidden then 1 else 0
	elseif instance:IsA("LayerCollector") then
		instance.Enabled = not hidden
	end
end

local function isVisible(kind: string, index: number, floor: number): boolean
	return floor == WHOLE
		or (kind == "Floor" and index == floor)
		or (kind == "Stairs" and (index == floor or index == floor - 1))
end

local function showFloor(building: Model, floor: number)
	shown[building] = floor
	for _, unit in getUnits(building) do
		local hidden = if floor == FADED then not unit.isShell else not isVisible(unit.kind, unit.index, floor)
		if unit.hidden ~= hidden then
			unit.hidden = hidden
			setPartHidden(unit.root, hidden)
			for _, descendant in unit.root:GetDescendants() do
				setPartHidden(descendant, hidden)
			end
		end
	end
	SunBlocker.setBuilding(building, if floor > WHOLE then floor else nil, floor == FADED)
end

local function setFade(building: Model, share: number)
	local parts = shells[building]
	if not parts then
		parts = {}
		for _, unit in getUnits(building) do
			if unit.isShell then
				table.insert(parts, unit.root)
				table.move(unit.root:GetDescendants(), 1, 1e5, #parts + 1, parts)
			end
		end
		local wheels = workspace:FindFirstChild("TrainWheels") -- see TrainView
		if wheels and building.Name == "Engine" then
			table.move(wheels:GetChildren(), 1, 1000, #parts + 1, parts)
		end
		shells[building] = parts
	end
	for _, part in parts do
		if part:IsA("BasePart") or part:IsA("Decal") then
			part.LocalTransparencyModifier = share * FADE
		elseif part:IsA("LayerCollector") then
			part.Enabled = share < 0.3
		end
	end
	if share == 0 then
		shells[building] = nil
	end
end

-- A point as the building sees it, and the corners of the space it takes up with
-- a margin around it.
local function getBox(building: Model, point: Vector3, margin: number): (Vector3, Vector3, Vector3)
	local half = (building:GetAttribute("HalfSize") :: Vector2) + Vector2.new(margin, margin)
	local top = building:GetAttribute("Height") :: number?
		or (building:GetAttribute("Floors") :: number) * (building:GetAttribute("FloorHeight") :: number) + 6
	return building:GetPivot():PointToObjectSpace(point),
		Vector3.new(-half.X, -1, -half.Y),
		Vector3.new(half.X, top + margin, half.Y)
end

local function isInside(building: Model, point: Vector3, margin: number): boolean
	local at, low, high = getBox(building, point, margin)
	return at:Max(low):Min(high) == at
end

-- True if a line that begins outside a building touches it.
local function isCrossed(building: Model, start: Vector3, finish: Vector3): boolean
	local from, low, high = getBox(building, start, 0)
	local to = building:GetPivot():PointToObjectSpace(finish)
	if from:Max(low):Min(high) == from then
		return false
	end
	local enter, leave = 0, 1 -- the part of the line inside the box
	local direction = to - from
	for _, axis in { "X", "Y", "Z" } do
		local start, step = (from :: any)[axis], (direction :: any)[axis]
		local a, b = (low :: any)[axis], (high :: any)[axis]
		if math.abs(step) < 1e-4 then
			if start < a or start > b then
				return false
			end
		else
			local t0, t1 = (a - start) / step, (b - start) / step
			enter = math.max(enter, math.min(t0, t1))
			leave = math.min(leave, math.max(t0, t1))
		end
	end
	return enter < leave
end

-- True if the building stands between the camera and the character, or whatever
-- else the camera looks at.
local function isInTheWay(building: Model): boolean
	local camera = workspace.CurrentCamera
	local focus, eye = camera.Focus.Position, camera.CFrame.Position
	local side = camera.CFrame.RightVector * SIDE
	for _, shift in { Vector3.zero, side, -side } do
		if isCrossed(building, focus + shift, eye + shift) then
			return true
		end
	end
	return isInside(building, eye, EYE_GAP)
end

local function setBodyHidden(body: Model, hidden: boolean)
	if not hidden and not hiddenBodies[body] then
		return
	end
	hiddenBodies[body] = if hidden then true else nil
	for _, descendant in body:GetDescendants() do
		if descendant:IsA("BasePart") or descendant:IsA("Decal") then
			descendant.LocalTransparencyModifier = if hidden then 1 else 0
		elseif descendant:IsA("BillboardGui") then
			descendant.Enabled = not hidden
		elseif descendant:IsA("Humanoid") then
			descendant.NameDisplayDistance = if hidden then 0 else 100
		end
	end
end

-- Called every frame by WallCutaway, after the camera has moved.
function FloorView.update()
	local now = os.clock()
	local step = 1 - math.exp(-SPEED * (now - updatedAt))
	updatedAt = now
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if character and humanoid and humanoid.Health > 0 then -- a falling body stays on its floor
		local feet = Floors.getFeet(character)
		here = if feet then Floors.locate(feet) else nil
	end
	for _, building in Floors.getBuildings() do
		local before = shown[building]
		local share = shares[building] or 0
		local floor = WHOLE
		if here and here.building == building then
			floor = here.floor
			share = 0
		elseif here and Floors.isWagon(building) and Floors.isWagon(here.building) then
			floor = 1
			share = 0
		else
			local goal = if isInTheWay(building) then 1 else 0
			if goal == 1 and before and before > WHOLE then
				share = 1 -- just left it: its walls don't come back first
			else
				share += (goal - share) * step
				if math.abs(goal - share) < 0.01 then
					share = goal
				end
			end
			floor = if share > 0 then FADED else WHOLE
		end
		if before == FADED and floor ~= FADED then
			setFade(building, 0)
		end
		if before ~= floor then
			showFloor(building, floor)
		end
		if floor == FADED and (before ~= FADED or share ~= shares[building]) then
			setFade(building, share)
		end
		shares[building] = if share > 0 then share else nil
	end

	local bodies: { Model } = {}
	for _, tag in { "Zombie", "DeadZombie", "Dog", "Survivor" } do
		for _, body in CollectionService:GetTagged(tag) do
			table.insert(bodies, body :: Model)
		end
	end
	for _, other in Players:GetPlayers() do
		if other ~= player and other.Character then
			table.insert(bodies, other.Character)
		end
	end
	for body in hiddenBodies do
		if not body.Parent then
			hiddenBodies[body] = nil
		end
	end
	for _, body in bodies do
		local bodyFeet = Floors.getFeet(body)
		if bodyFeet then
			local place = Floors.locate(bodyFeet)
			local floor = if place.building then shown[place.building] or WHOLE else WHOLE
			-- In a faded building, no floor is shown.
			setBodyHidden(body, floor ~= WHOLE and (floor < place.low or floor > place.high))
		end
	end
end

-- True if this player sees that floor of a building right now.
function FloorView.isShown(building: Model, floor: number): boolean
	return shown[building] == floor
end

-- True for a zombie or another player on a floor this player can't see.
function FloorView.isBodyHidden(body: Model): boolean
	return hiddenBodies[body] == true
end

-- True for a building that is seen from outside. Its walls are never cut away.
function FloorView.isWhole(building: Model): boolean
	return shown[building] == WHOLE or shown[building] == FADED
end

-- What clicks should go through. The ground floor of a faded building still gets
-- them, so a click where it stands leads inside.
function FloorView.getHiddenFolders(): { Instance }
	local folders: { Instance } = {}
	for building, floor in shown do
		if floor == WHOLE then
			continue
		end
		for _, folder in building:GetChildren() do
			local kind, number = string.match(folder.Name, "^(%a+)(%d*)$")
			if floor == FADED and folder.Name == "Floor1" then
				for _, group in folder:GetChildren() do
					if group.Name ~= "Slab" then
						table.insert(folders, group)
					end
				end
			elseif floor == FADED or not isVisible(kind or "", tonumber(number) or 0, floor) then
				table.insert(folders, folder)
			end
		end
	end
	return folders
end

return FloorView
