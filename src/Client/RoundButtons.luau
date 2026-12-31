--!strict
-- Round buttons that hang on things in the world, such as the coal of the train or
-- a tree, with a simple picture made of shapes.
local rgb = Color3.fromRGB
local WHITE = Color3.new(1, 1, 1)
local WOOD_COLOR, WOOD_INSIDE = rgb(150, 102, 62), rgb(216, 176, 122)

local BUTTON_SIZE, SMALL_BUTTON_SIZE = 56, 46 -- pixels at the normal zoom, and on a phone
local BUTTON_MIN, BUTTON_MAX = 40, 68
local SMALL_SCREEN = 500 -- pixels high; phones are lower than this
local NORMAL_DISTANCE = 75

local RoundButtons = {}

RoundButtons.COLOR = rgb(44, 46, 54)

-- A ScreenGui for such buttons, below all others.
function RoundButtons.createGui(name: string): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.None -- the same area the camera draws on
	gui.DisplayOrder = -1
	return gui
end

-- Sizes and places in percent of the button
function RoundButtons.shape(
	parent: Instance,
	x: number,
	y: number,
	width: number,
	height: number,
	color: Color3,
	round: number,
	rotation: number?
): Frame
	local frame = Instance.new("Frame")
	frame.Name = "Shape"
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.fromScale(x / 100, y / 100)
	frame.Size = UDim2.fromScale(width / 100, height / 100)
	frame.Rotation = rotation or 0
	frame.BackgroundColor3 = color
	frame.BorderSizePixel = 0
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(round, 0)
	corner.Parent = frame
	frame.Parent = parent
	return frame
end

function RoundButtons.outline(frame: Frame, color: Color3, thickness: number)
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Parent = frame
end

function RoundButtons.create(gui: Instance, name: string): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.Text = ""
	button.AnchorPoint = Vector2.new(0.5, 0.5)
	button.BackgroundColor3 = RoundButtons.COLOR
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
	button.Parent = gui
	return button
end

-- How many of something there are, at the lower right edge of a button
function RoundButtons.countLabel(button: Instance): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = "Count"
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.86, 0.86)
	label.Size = UDim2.fromScale(0.44, 0.4)
	label.BackgroundColor3 = WHITE
	label.TextColor3 = RoundButtons.COLOR
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.BorderSizePixel = 0
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = label
	label.Parent = button
	return label
end

-- Three logs
function RoundButtons.drawWood(button: Instance)
	for _, at in { { 33, 62 }, { 67, 62 }, { 50, 34 } } do
		RoundButtons.outline(RoundButtons.shape(button, at[1], at[2], 30, 30, WOOD_INSIDE, 0.5), WOOD_COLOR, 3)
		RoundButtons.shape(button, at[1], at[2], 10, 10, WOOD_COLOR, 0.5)
	end
end

function RoundButtons.drawAxe(button: Instance)
	local axe = RoundButtons.shape(button, 50, 50, 100, 100, WHITE, 0, 32)
	axe.BackgroundTransparency = 1
	local steel, edge = rgb(176, 184, 194), rgb(238, 242, 246)
	RoundButtons.shape(axe, 58, 52, 9, 74, WOOD_INSIDE, 0.4)
	RoundButtons.shape(axe, 57, 29, 20, 17, steel, 0.2)
	-- The blade gets taller towards its edge.
	RoundButtons.shape(axe, 45, 30, 12, 22, steel, 0)
	RoundButtons.shape(axe, 38, 31, 10, 31, steel, 0.2)
	RoundButtons.shape(axe, 32, 32, 10, 42, edge, 0.5)
end

-- Puts a button on a point in the world, or hides it.
function RoundButtons.place(button: GuiObject, position: Vector3?)
	if not position then
		button.Visible = false
		return
	end
	local camera = workspace.CurrentCamera
	local screen, visible = camera:WorldToViewportPoint(position)
	button.Visible = visible
	if visible then
		local normal = if camera.ViewportSize.Y < SMALL_SCREEN then SMALL_BUTTON_SIZE else BUTTON_SIZE
		local size = math.clamp(normal * NORMAL_DISTANCE / screen.Z, BUTTON_MIN, BUTTON_MAX)
		button.Size = UDim2.fromOffset(size, size)
		button.Position = UDim2.fromOffset(screen.X, screen.Y)
	end
end

return RoundButtons
