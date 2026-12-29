--!strict
-- The ways to another floor while the character is inside a building: a round
-- button on the stairs up and one on the stairs down, and a list of all floors
-- at the right of the screen with floor 1 at the bottom. Nothing else makes the
-- character take the stairs (see ClickToMove).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Floors = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Floors"))
local ClickToMove = require(script.Parent.ClickToMove)
local FloorView = require(script.Parent.FloorView)
local Toast = require(script.Parent.Toast)

local WHITE = Color3.new(1, 1, 1)
local COLOR = Color3.fromRGB(44, 46, 54)
local CURRENT_COLOR = Color3.fromRGB(62, 142, 92)
local UP_COLOR = Color3.fromRGB(110, 226, 146)
local DOWN_COLOR = Color3.fromRGB(255, 190, 84)

local BUTTON_SIZE = 62 -- pixels at the normal zoom
local SMALL_BUTTON_SIZE = 52 -- on a phone
local SMALL_SCREEN = 500 -- pixels high; phones are lower than this
local BUTTON_MIN, BUTTON_MAX = 44, 76
local NORMAL_DISTANCE = 75 -- studs from the camera at the normal zoom
local LIFT = 1 -- studs above the steps
-- Where along the stairs, from the bottom. The one down is near the top, because
-- the rest of those stairs can be hidden behind the stairs up.
local UP_PLACE, DOWN_PLACE = 0.62, 0.88

local SLOT_HEIGHT, SLOT_MIN = 52, 32
local SLOT_GAP, SMALL_SLOT_GAP = 6, 4
local LIST_TOP = 2 -- pixels kept free above the list
local LIST_BOTTOM = 122 -- and below it, for the Build and Find me buttons

-- The icons, in percent of the button. The arrow points to its last point.
local STEPS = { { 16, 44 }, { 31, 44 }, { 31, 57 }, { 46, 57 }, { 46, 70 }, { 61, 70 }, { 61, 83 }, { 73, 83 } }
local ARROW_TOP, ARROW_BOTTOM = { 44, 20 }, { 81, 57 }
local ARROW_HEAD = 18
local LINE = 7.5

type StairButton = { button: TextButton, change: number, along: number }

local player = Players.LocalPlayer

local FloorButtons = {}

local list: ScrollingFrame
local template: TextButton
local slots: { TextButton } = {}
local listedBuilding: Model? = nil
local listedFloor = 0
local stairButtons: { StairButton } = {}

local function goToFloor(floor: number)
	local feet = ClickToMove.getFeet()
	local goal = feet and ClickToMove.isEnabled() and Floors.getLanding(Floors.locate(feet), floor)
	if not goal then
		return -- already there
	end
	if not ClickToMove.walkTo(goal, nil, nil, true) then
		Toast.show("I can't get to that floor")
	end
end

---------------------------------------------------------------- icons

local function drawLine(parent: Instance, a: { number }, b: { number }, color: Color3)
	local from, to = Vector2.new(a[1], a[2]), Vector2.new(b[1], b[2])
	local middle, along = (from + to) / 2, to - from
	local line = Instance.new("Frame")
	line.Name = "Line"
	line.AnchorPoint = Vector2.new(0.5, 0.5)
	line.Position = UDim2.fromScale(middle.X / 100, middle.Y / 100)
	-- Longer by its own width, so the round ends of two lines meet in a corner.
	line.Size = UDim2.fromScale((along.Magnitude + LINE) / 100, LINE / 100)
	line.Rotation = math.deg(math.atan2(along.Y, along.X))
	line.BackgroundColor3 = color
	line.BorderSizePixel = 0
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = line
	line.Parent = parent
end

local function drawIcon(parent: Instance, goesUp: boolean)
	for i = 2, #STEPS do
		drawLine(parent, STEPS[i - 1], STEPS[i], WHITE)
	end
	local color = if goesUp then UP_COLOR else DOWN_COLOR
	local tip = if goesUp then ARROW_TOP else ARROW_BOTTOM
	local back = if goesUp then ARROW_HEAD else -ARROW_HEAD
	drawLine(parent, ARROW_TOP, ARROW_BOTTOM, color)
	drawLine(parent, tip, { tip[1] + back, tip[2] }, color)
	drawLine(parent, tip, { tip[1], tip[2] + back }, color)
end

local function createStairButton(gui: ScreenGui, goesUp: boolean)
	local button = Instance.new("TextButton")
	button.Name = if goesUp then "Up" else "Down"
	button.Text = ""
	button.AnchorPoint = Vector2.new(0.5, 0.5)
	button.BackgroundColor3 = COLOR
	button.BackgroundTransparency = 0.1
	button.BorderSizePixel = 0
	button.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = button
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = WHITE
	stroke.Thickness = 2.5
	stroke.Parent = button
	drawIcon(button, goesUp)
	button.Parent = gui

	local change = if goesUp then 1 else -1
	button.Activated:Connect(function()
		local feet = ClickToMove.getFeet()
		if feet then
			goToFloor(Floors.locate(feet).floor + change)
		end
	end)
	table.insert(stairButtons, {
		button = button,
		change = change,
		along = if goesUp then UP_PLACE else DOWN_PLACE,
	})
end

-- Keeps a button on its stairs while the camera moves.
local function placeStairButton(data: StairButton, place: Floors.Place?)
	local button = data.button
	local building = place and place.building
	if not place or not building or not FloorView.isShown(building, place.floor) then
		button.Visible = false
		return
	end
	local stairs = building:FindFirstChild(`Stairs{math.min(place.floor, place.floor + data.change)}`)
	if not stairs then
		button.Visible = false -- the top or the bottom floor
		return
	end
	local bottom = stairs:GetAttribute("Bottom") :: Vector3
	local top = stairs:GetAttribute("Top") :: Vector3
	local position = building:GetPivot() * (bottom:Lerp(top, data.along) + Vector3.new(0, LIFT, 0))
	local screen, visible = workspace.CurrentCamera:WorldToViewportPoint(position)
	button.Visible = visible
	if visible then
		local isSmall = workspace.CurrentCamera.ViewportSize.Y < SMALL_SCREEN
		local normal = if isSmall then SMALL_BUTTON_SIZE else BUTTON_SIZE
		local size = math.clamp(normal * NORMAL_DISTANCE / screen.Z, BUTTON_MIN, BUTTON_MAX)
		button.Size = UDim2.fromOffset(size, size)
		button.Position = UDim2.fromOffset(screen.X, screen.Y)
	end
end

---------------------------------------------------------------- list of floors

-- With more floors than fit on the screen, scrolls to the current one.
local function showCurrent()
	local slot = slots[listedFloor]
	if slot then
		local middle = slot.AbsolutePosition.Y - list.AbsolutePosition.Y + list.CanvasPosition.Y + slot.AbsoluteSize.Y / 2
		list.CanvasPosition = Vector2.new(0, math.max(middle - list.AbsoluteWindowSize.Y / 2, 0))
	end
end

local function layOutList()
	local count = #slots
	if count == 0 then
		return
	end
	-- Smaller boxes on a phone; with very many floors the list scrolls.
	local space = (list.Parent :: ScreenGui).AbsoluteSize.Y - LIST_TOP - LIST_BOTTOM
	local gap = if space < count * (SLOT_HEIGHT + SLOT_GAP) then SMALL_SLOT_GAP else SLOT_GAP
	local height = math.clamp(math.floor((space - 4 + gap) / count) - gap, SLOT_MIN, SLOT_HEIGHT)
	;(list:FindFirstChildOfClass("UIListLayout") :: UIListLayout).Padding = UDim.new(0, gap)
	for _, slot in slots do
		slot.Size = UDim2.new(1, 0, 0, height)
		slot.TextSize = if height < 44 then 20 else 24
	end
	list.Size = UDim2.fromOffset(list.Size.X.Offset, math.min(count * (height + gap) - gap + 4, space))
	list.Position = UDim2.new(1, -20, 0, LIST_TOP + space / 2)
	task.defer(showCurrent) -- once the new sizes are in
end

local function updateList(place: Floors.Place?)
	local building = place and place.building
	if building and building:GetAttribute("Floors") == 1 then
		building = nil -- a wagon of the train: nothing to choose
	end
	if building ~= listedBuilding then
		listedBuilding = building
		listedFloor = 0
		for _, slot in slots do
			slot:Destroy()
		end
		table.clear(slots)
		if building then
			local count = building:GetAttribute("Floors") :: number
			for floor = 1, count do
				local slot = template:Clone()
				slot.Name = `Floor{floor}`
				slot.Text = tostring(floor)
				slot.LayoutOrder = count - floor -- floor 1 at the bottom
				slot.Visible = true
				slot.Parent = list
				slot.Activated:Connect(function()
					goToFloor(floor)
				end)
				slots[floor] = slot
			end
			layOutList()
		end
		list.Visible = building ~= nil
	end
	local current = if place then place.floor else 0
	if building and current ~= listedFloor then
		listedFloor = current
		for floor, slot in slots do
			slot.BackgroundColor3 = if floor == current then CURRENT_COLOR else COLOR
			;(slot:FindFirstChildOfClass("UIStroke") :: UIStroke).Transparency = if floor == current then 0 else 0.5
		end
		task.defer(showCurrent)
	end
end

----------------------------------------------------------------

local function update()
	-- Nothing while dead or in build mode, when the character can't walk.
	local feet = if ClickToMove.isEnabled() then ClickToMove.getFeet() else nil
	local place = if feet then Floors.locate(feet) else nil
	updateList(place)
	for _, data in stairButtons do
		placeStairButton(data, place)
	end
end

function FloorButtons.start()
	local playerGui = player:WaitForChild("PlayerGui")
	local hud = playerGui:WaitForChild("FloorHud") :: ScreenGui
	list = hud:WaitForChild("Floors") :: ScrollingFrame
	template = hud:WaitForChild("Slot") :: TextButton
	hud:GetPropertyChangedSignal("AbsoluteSize"):Connect(layOutList)

	local gui = Instance.new("ScreenGui")
	gui.Name = "StairButtons"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.None -- the same area the camera draws on
	gui.DisplayOrder = -1 -- below the other buttons
	createStairButton(gui, true)
	createStairButton(gui, false)
	gui.Parent = playerGui

	-- After the camera and FloorView.
	RunService:BindToRenderStep("FloorButtons", Enum.RenderPriority.Camera.Value + 4, update)
end

return FloorButtons
