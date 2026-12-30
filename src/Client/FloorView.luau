--!strict
-- Shows only the floor this player's character is on, together with the stairs
-- that lead up and down from it. Every other floor is invisible, and so are the
-- zombies, dogs and players there. From outside, the whole building is visible,
-- unless it stands in front of the character. The wagons of the train open
-- together: on board, the inside of the whole train is visible.
--
-- Only this player's view changes: hidden floors stay solid, so everybody can
-- be on a floor of their own.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Floors = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Floors"))

local WHOLE = 0 -- shown instead of a floor number: everything is visible

local player = Players.LocalPlayer

local FloorView = {}

local shown: { [Model]: number } = {} -- the visible floor of each building
local hiddenFolders: { [Instance]: boolean } = {}
local watched: { [Instance]: boolean } = {}
local hiddenBodies: { [Model]: boolean } = {}
local here: Floors.Place? = nil -- where this player's character is

local function setPartHidden(instance: Instance, hidden: boolean)
	if instance:IsA("BasePart") then
		-- WallCutaway uses Transparency; the two add up.
		instance.LocalTransparencyModifier = if hidden then 1 else 0
		instance.CastShadow = not hidden and instance.Transparency < 1 and not instance:HasTag("NoShadow")
	elseif instance:IsA("LayerCollector") then
		instance.Enabled = not hidden
	end
end

-- A floor, a flight of stairs or the roof.
local function setFolderHidden(folder: Instance, hidden: boolean)
	if (hiddenFolders[folder] or false) == hidden then
		return
	end
	hiddenFolders[folder] = if hidden then true else nil
	for _, descendant in folder:GetDescendants() do
		setPartHidden(descendant, hidden)
	end
	if not watched[folder] then
		watched[folder] = true
		folder.DescendantAdded:Connect(function(descendant) -- parts that arrive late
			if hiddenFolders[folder] then
				setPartHidden(descendant, true)
			end
		end)
	end
end

local function showFloor(building: Model, floor: number)
	shown[building] = floor
	for _, folder in building:GetChildren() do
		local kind, number = string.match(folder.Name, "^(%a+)(%d*)$")
		local index = tonumber(number) or 0
		local visible = floor == WHOLE
			or (kind == "Floor" and index == floor)
			or (kind == "Stairs" and (index == floor or index == floor - 1))
		setFolderHidden(folder, not visible)
	end
end

-- Where a line enters and leaves a building, as shares of the line, or nil if it
-- doesn't touch it or begins inside. Margin is added to the walls and the roof.
function FloorView.getCrossing(building: Model, start: Vector3, finish: Vector3, margin: number): (number?, number?)
	local pivot = building:GetPivot()
	local from = pivot:PointToObjectSpace(start)
	local to = pivot:PointToObjectSpace(finish)
	local half = (building:GetAttribute("HalfSize") :: Vector2) + Vector2.new(margin, margin)
	local top = building:GetAttribute("Height") :: number?
		or (building:GetAttribute("Floors") :: number) * (building:GetAttribute("FloorHeight") :: number) + 6
	top += margin
	local low, high = Vector3.new(-half.X, -1, -half.Y), Vector3.new(half.X, top, half.Y)
	if from:Max(low):Min(high) == from then
		return nil, nil
	end
	local enter, leave = 0, 1 -- the part of the line inside the box
	local direction = to - from
	for _, axis in { "X", "Y", "Z" } do
		local start, step = (from :: any)[axis], (direction :: any)[axis]
		local a, b = (low :: any)[axis], (high :: any)[axis]
		if math.abs(step) < 1e-4 then
			if start < a or start > b then
				return nil, nil
			end
		else
			local t0, t1 = (a - start) / step, (b - start) / step
			enter = math.max(enter, math.min(t0, t1))
			leave = math.min(leave, math.max(t0, t1))
		end
	end
	if enter < leave then
		return enter, leave
	end
	return nil, nil
end

-- True if the building stands between the camera and what it looks at.
local function isInTheWay(building: Model): boolean
	local camera = workspace.CurrentCamera
	return FloorView.getCrossing(building, camera.Focus.Position, camera.CFrame.Position, 0) ~= nil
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
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if character and humanoid and humanoid.Health > 0 then -- a falling body stays on its floor
		local feet = Floors.getFeet(character)
		here = if feet then Floors.locate(feet) else nil
	end
	for _, building in Floors.getBuildings() do
		local floor = WHOLE
		if here and here.building == building then
			floor = here.floor
		elseif here and Floors.isWagon(building) and Floors.isWagon(here.building) then
			floor = 1
		elseif isInTheWay(building) then
			floor = 1
		end
		if shown[building] ~= floor then
			showFloor(building, floor)
		end
	end

	local bodies: { Model } = {}
	for _, tag in { "Zombie", "DeadZombie", "Dog" } do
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
	return shown[building] == WHOLE
end

-- What clicks should go through.
function FloorView.getHiddenFolders(): { Instance }
	local folders: { Instance } = {}
	for folder in hiddenFolders do
		table.insert(folders, folder)
	end
	return folders
end

return FloorView
