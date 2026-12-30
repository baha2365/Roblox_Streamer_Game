--!strict
-- Build mode, like in The Sims: click a wall and drag a white arrow to move
-- it, or click furniture to pick it up, turn it and put it down.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Floors = require(ReplicatedStorage.Shared.Floors)
local HousePlan = require(ReplicatedStorage.Shared.House.HousePlan)
local CameraController = require(script.Parent.CameraController)
local ClickToMove = require(script.Parent.ClickToMove)
local HouseClient = require(script.Parent.HouseClient)
local Toast = require(script.Parent.Toast)
local UseItems = require(script.Parent.UseItems)
local WallArrows = require(script.Parent.WallArrows)
local WallCutaway = require(script.Parent.WallCutaway)

local inputs = ReplicatedStorage:WaitForChild("Inputs")
local buildContext = inputs:WaitForChild("BuildContext") :: InputContext
local toggleAction = inputs:WaitForChild("GameplayContext"):WaitForChild("ToggleBuild") :: InputAction

local RAY_LENGTH = 1000
local CLICK_PIXELS = 8 -- moving less than this is a click, not a drag
local NOT_YOURS = "You can only rebuild your own house"
local LIFT = 0.25 -- studs a carried item floats above the floor
local GOOD_COLOR = Color3.new(1, 1, 1)
local BAD_COLOR = Color3.fromRGB(235, 80, 80)

local HINTS = {
	live = "Click: walk or use furniture   |   WASD or middle drag: move camera   |   Q/E or right drag: rotate and tilt   |   Wheel: zoom   |   F: find me   |   B: build",
	idle = "Click a wall to show its arrows   |   Click furniture to pick it up   |   B: back to playing",
	arrows = "Drag a white arrow to move that wall   |   Click elsewhere to hide the arrows   |   B: back to playing",
	carry = "Click: put down   |   R or , . : turn   |   X: put back",
}

local BuildMode = {}

type WallDrag = {
	grab: WallArrows.Grab,
	start: number, -- wall position when the drag began
	pointerStart: number,
	target: number,
	base: HousePlan.State,
	preview: HousePlan.State,
	reason: string?,
}
type Carry = {
	id: string,
	model: Model,
	base: HousePlan.State,
	preview: HousePlan.State,
	offset: Vector3, -- from the pointer to the middle of the item
	planeY: number,
	x: number,
	z: number,
	rot: number,
	on: string?,
	reason: string?,
	justPicked: boolean, -- the press that picked it up is still held
	solids: { BasePart },
}

local active = false
local wallDrag: WallDrag? = nil
local carry: Carry? = nil

local pointer = Vector2.zero
local pressStart = Vector2.zero
local pressed = false
local activeTouch: InputObject? = nil

local gui: any
local highlight: Highlight

---------------------------------------------------------------- helpers

local function updateHud()
	local hint = gui.Parent.CameraHud.Hint
	hint.Text = if not active
		then HINTS.live
		elseif carry then HINTS.carry
		elseif WallArrows.isShown() then HINTS.arrows
		else HINTS.idle
	gui.BuildButton.Text = if active then "Done" else "Build"
	gui.CarryBar.Visible = carry ~= nil and UserInputService.PreferredInput == Enum.PreferredInput.Touch
end

local function getRay(): Ray
	return workspace.CurrentCamera:ScreenPointToRay(pointer.X, pointer.Y)
end

-- Where the pointer meets a horizontal plane, relative to the map's pivot like
-- every position in the house data.
local function pointOnPlane(y: number): Vector3?
	local ray = getRay()
	local map = (workspace :: any).TestMap:GetPivot()
	local from, direction = map:PointToObjectSpace(ray.Origin), map:VectorToObjectSpace(ray.Direction)
	if direction.Y > -0.01 then
		return nil
	end
	return from + direction * ((y - from.Y) / direction.Y)
end

local function raycast(): RaycastResult?
	local ignored = WallCutaway.getHiddenParts()
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignored, player.Character)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignored
	local ray = getRay()
	return workspace:Raycast(ray.Origin, ray.Direction * RAY_LENGTH, params)
end

local function findTagged(instance: Instance?, tag: string): Model?
	while instance and instance ~= workspace do
		if instance:HasTag(tag) then
			return instance :: Model
		end
		instance = instance.Parent
	end
	return nil
end

local function select(model: Model?)
	highlight.Adornee = model
	highlight.Enabled = model ~= nil
	highlight.OutlineColor = GOOD_COLOR
	highlight.FillTransparency = 1
end

---------------------------------------------------------------- walls

local function hideArrows()
	WallArrows.hide()
	select(nil)
end

local function getWallCoordinate(id: string): number?
	local point = pointOnPlane(WallArrows.getPlaneY())
	if not point then
		return nil
	end
	return if HouseClient.getState().walls[id].axis == "X" then point.Z else point.X
end

local function beginWallDrag(grab: WallArrows.Grab)
	local coordinate = getWallCoordinate(grab.wall)
	if not coordinate then
		return
	end
	local state = HouseClient.getState()
	local position = state.walls[grab.wall].pos
	wallDrag = {
		grab = grab,
		start = position,
		pointerStart = coordinate,
		target = position,
		base = state,
		preview = state,
	}
	select(workspace.TestMap.House.Walls:FindFirstChild(grab.wall))
	CameraController.setTouchPanEnabled(false)
end

local function updateWallDrag(drag: WallDrag)
	local coordinate = getWallCoordinate(drag.grab.wall)
	if not coordinate then
		return
	end
	local target = HousePlan.snap(drag.start + coordinate - drag.pointerStart, HousePlan.WALL_GRID)
	target = math.clamp(target, -100, 100)
	if target == drag.target then
		return
	end
	drag.target = target
	local reason
	drag.preview, reason = HousePlan.moveWall(drag.base, drag.grab.wall, target)
	if reason and reason ~= drag.reason then
		Toast.show(reason)
	end
	drag.reason = reason
	HouseClient.preview(drag.preview)
end

local function endWallDrag(drag: WallDrag)
	wallDrag = nil
	CameraController.setTouchPanEnabled(true)
	local position = drag.preview.walls[drag.grab.wall].pos
	if position == drag.start then
		HouseClient.cancelPreview()
		return
	end
	local ok, reason = HouseClient.commit(drag.preview, "moveWall", drag.grab.wall, position)
	if not ok then
		Toast.show(reason or "That didn't work")
	end
end

---------------------------------------------------------------- furniture

local function pickUp(model: Model)
	local state = HouseClient.getState()
	local id = model.Name
	local item = state.items[id]
	if not item then
		return
	end
	local planeY = HousePlan.getItemY(state, item)
	local point = pointOnPlane(planeY)
	if not point then
		return
	end
	-- Carried furniture shouldn't shove your character around.
	local solids = {}
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part.CanCollide then
			part.CanCollide = false
			table.insert(solids, part)
		end
	end
	hideArrows()
	carry = {
		id = id,
		model = model,
		base = state,
		preview = state,
		offset = Vector3.new(item.x - point.X, 0, item.z - point.Z),
		planeY = planeY,
		x = item.x,
		z = item.z,
		rot = item.rot,
		on = item.on,
		justPicked = true,
		solids = solids,
	}
	select(model)
	CameraController.setTouchPanEnabled(false)
	updateHud()
end

local function letGo(item: Carry)
	carry = nil
	for _, part in item.solids do
		part.CanCollide = true
	end
	select(nil)
	CameraController.setTouchPanEnabled(true)
	updateHud()
end

-- The table under the pointer, and where on it the item would stand.
local function findSurface(item: Carry): (string?, number, number)
	local base = item.base
	local bestId: string? = nil
	local bestTop = -math.huge
	local x, z = item.x, item.z
	for id, support in base.items do
		if support.top and id ~= item.id then
			local top = HousePlan.getItemY(base, support) + support.top
			local point = pointOnPlane(top)
			if point and top > bestTop then
				local px, pz = point.X + item.offset.X, point.Z + item.offset.Z
				if HousePlan.isOverItem(base, id, px, pz) then
					bestId, bestTop = id, top
					x = HousePlan.snap(px, HousePlan.ITEM_GRID)
					z = HousePlan.snap(pz, HousePlan.ITEM_GRID)
					x, z = HousePlan.fitOnSurface(base, item.id, id, x, z, item.rot)
				end
			end
		end
	end
	return bestId, x, z
end

local function updateCarry(item: Carry, force: boolean?)
	local on: string? = nil
	local x, z = item.x, item.z
	if item.base.items[item.id].kind == "surface" then
		on, x, z = findSurface(item)
	end
	if not on then
		local point = pointOnPlane(item.planeY)
		if not point then
			return
		end
		x = HousePlan.snap(point.X + item.offset.X, HousePlan.ITEM_GRID)
		z = HousePlan.snap(point.Z + item.offset.Z, HousePlan.ITEM_GRID)
	end
	if not force and x == item.x and z == item.z and on == item.on then
		return
	end
	item.x, item.z, item.on = x, z, on
	item.preview = HousePlan.withItem(item.base, item.id, x, z, item.rot, on)
	item.reason = HousePlan.checkItem(item.preview, item.id)
	HouseClient.preview(item.preview)

	-- Float it, together with anything standing on it.
	for id, other in item.preview.items do
		if id == item.id or other.on == item.id then
			local model = workspace.TestMap.Items:FindFirstChild(id)
			if model then
				model:PivotTo(model:GetPivot() + Vector3.new(0, LIFT, 0))
			end
		end
	end
	highlight.OutlineColor = if item.reason then BAD_COLOR else GOOD_COLOR
	highlight.FillColor = BAD_COLOR
	highlight.FillTransparency = if item.reason then 0.55 else 1
end

local function turn(direction: number)
	local item = carry
	if item then
		item.rot = (item.rot + direction * HousePlan.ROTATION_STEP) % 360
		updateCarry(item, true)
	end
end

local function putBack()
	local item = carry
	if item then
		letGo(item)
		HouseClient.cancelPreview()
	end
end

local function putDown(item: Carry)
	if item.reason then
		Toast.show(item.reason)
		return -- keep holding it
	end
	letGo(item)
	HouseClient.preview(item.preview) -- drops it from the floating height
	local ok, reason =
		HouseClient.commit(item.preview, "moveItem", item.id, item.x, item.z, item.rot, item.on)
	if not ok then
		Toast.show(reason or "That didn't work")
	end
end

---------------------------------------------------------------- pointer

local function onPress()
	pressed = true
	pressStart = pointer
	if carry then
		return -- the release puts it down
	end
	local grab = WallArrows.hitTest(pointer)
	if grab then
		beginWallDrag(grab)
		return
	end
	local hit = raycast()
	if hit and Floors.getBuildingOf(hit.Instance) then
		hideArrows()
		updateHud()
		Toast.show(NOT_YOURS)
		return
	end
	local item = hit and findTagged(hit.Instance, "BuildItem")
	local wall = hit and findTagged(hit.Instance, "CutawayWall")
	if item then
		pickUp(item)
	elseif wall then
		WallArrows.show(HouseClient.getState())
		select(wall)
	else
		hideArrows()
	end
	updateHud()
end

local function onRelease()
	if not pressed then
		return
	end
	pressed = false
	local drag, item = wallDrag, carry
	if drag then
		endWallDrag(drag)
	elseif item then
		local wasClick = (pointer - pressStart).Magnitude < CLICK_PIXELS
		if item.justPicked and wasClick then
			item.justPicked = false -- now it follows the pointer until the next click
		else
			item.justPicked = false
			updateCarry(item)
			putDown(item)
		end
	end
end

local function connectPointer()
	local function isPointer(input: InputObject): boolean
		return input.UserInputType == Enum.UserInputType.MouseButton1 or input == activeTouch
	end
	local function read(input: InputObject)
		pointer = Vector2.new(input.Position.X, input.Position.Y)
	end
	UserInputService.InputBegan:Connect(function(input, processed)
		if not active or processed then
			return
		end
		if input.UserInputType == Enum.UserInputType.Touch then
			if activeTouch then
				return -- extra fingers belong to the camera
			end
			activeTouch = input
		end
		if isPointer(input) then
			read(input)
			onPress()
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement or input == activeTouch then
			read(input)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if isPointer(input) then
			read(input)
			activeTouch = nil
			onRelease()
		end
	end)
end

local function update()
	if not active then
		return
	end
	local drag, item = wallDrag, carry
	if drag then
		updateWallDrag(drag)
	elseif item then
		updateCarry(item)
	end
	if WallArrows.isShown() then
		local hovered = if drag then drag.grab else WallArrows.hitTest(pointer)
		WallArrows.update(if drag then drag.preview else HouseClient.getState(), hovered)
	end
end

---------------------------------------------------------------- mode

function BuildMode.setActive(value: boolean)
	if active == value then
		return
	end
	if value and not HouseClient.isOwner() then
		Toast.show(NOT_YOURS)
		return
	end
	putBack()
	if wallDrag then
		wallDrag = nil
		CameraController.setTouchPanEnabled(true)
		HouseClient.cancelPreview()
	end
	hideArrows()
	pressed = false
	activeTouch = nil
	active = value
	buildContext.Enabled = value
	ClickToMove.setEnabled(not value)
	if value then
		task.spawn(UseItems.cancel) -- get off the furniture before moving it
	end
	updateHud()
end

function BuildMode.start()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	gui = playerGui:WaitForChild("BuildHud")
	playerGui:WaitForChild("CameraHud"):WaitForChild("Hint")

	highlight = Instance.new("Highlight")
	highlight.Name = "BuildHighlight"
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Enabled = false
	highlight.Parent = workspace -- PlayerGui is cleared when the character restarts

	HouseClient.start()

	local function toggle()
		BuildMode.setActive(not active)
	end
	toggleAction.Pressed:Connect(toggle)
	gui.BuildButton.Activated:Connect(toggle)
	gui.CarryBar.TurnButton.Activated:Connect(function()
		turn(-1)
	end)
	gui.CarryBar.BackButton.Activated:Connect(putBack)
	buildContext:WaitForChild("RotateRight").Pressed:Connect(function()
		turn(-1)
	end)
	buildContext:WaitForChild("RotateLeft").Pressed:Connect(function()
		turn(1)
	end)
	buildContext:WaitForChild("PutBack").Pressed:Connect(putBack)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateHud)

	connectPointer()
	updateHud()
	-- After the camera, so arrows and carried items match the final view.
	RunService:BindToRenderStep("BuildMode", Enum.RenderPriority.Camera.Value + 3, update)
end

return BuildMode
