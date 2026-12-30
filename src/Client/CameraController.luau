--!strict
-- Sims-style camera. It orbits a focus point on the ground: pan moves the
-- point, rotate and zoom move the camera around it. It follows the character
-- until the player pans, and follows again after CameraCenter (F).
-- It tilts from straight down to level. The flatter it looks, the closer it
-- comes, and it stays in front of buildings, so the horizon is in view.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.GameConfig).Camera
local Floors = require(ReplicatedStorage.Shared.Floors)
local FloorView = require(script.Parent.FloorView)
local SeeThrough = require(script.Parent.SeeThrough)
local TrainRide = require(script.Parent.TrainRide)
local context = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("GameplayContext")
local panAction = context:WaitForChild("CameraPan")
local rotateAction = context:WaitForChild("CameraRotate")
local zoomAction = context:WaitForChild("CameraZoom")
local orbitAction = context:WaitForChild("CameraOrbitHold")
local grabAction = context:WaitForChild("CameraGrabHold")
local centerAction = context:WaitForChild("CameraCenter")

local WALL_GAP = 1.5 -- studs the camera keeps from a building
local LEAST_ROOM = 8 -- with less room than this, the building opens instead (see FloorView)
local LEAST_SLOPE = 0.35 -- keeps dragging the ground slow in a flat view

local player = Players.LocalPlayer

local CameraController = {}

-- "target" is where input wants the camera; "current" eases toward it.
local target = {
	focus = Vector3.zero,
	yaw = math.rad(Config.StartYaw),
	pitch = math.rad(Config.StartPitch),
	distance = Config.StartDistance,
}
local current = table.clone(target)
local following = true
local hasFocus = false
local touchPanEnabled = true
local lastPointer = Vector2.zero
local room = 1 -- the share of the distance that no building takes away
local seenDistance = Config.StartDistance -- studs from the focus to the camera
local fieldOfView = Config.FieldOfView

local function getRoot(): BasePart?
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function zoomBy(notches: number)
	target.distance = math.clamp(
		target.distance * (1 - Config.ZoomStep) ^ notches,
		Config.MinDistance,
		Config.MaxDistance
	)
end

local function rotateBy(yawDegrees: number, pitchDegrees: number)
	target.yaw += math.rad(yawDegrees)
	target.pitch =
		math.clamp(target.pitch + math.rad(pitchDegrees), math.rad(Config.MinPitch), math.rad(Config.MaxPitch))
end

-- Moves the focus along the ground. right/forward are relative to the view.
local function panBy(right: number, forward: number)
	if right == 0 and forward == 0 then
		return
	end
	following = false
	local rotation = CFrame.Angles(0, current.yaw, 0)
	local moved = target.focus + rotation.RightVector * right + rotation.LookVector * forward
	-- Along the railway, the area around the character counts too.
	local root = getRoot()
	local here = if root then root.Position.X else 0
	target.focus = Vector3.new(
		math.clamp(moved.X, math.min(Config.BoundsMin.X, here + Config.BoundsMin.X), math.max(Config.BoundsMax.X, here + Config.BoundsMax.X)),
		moved.Y,
		math.clamp(moved.Z, Config.BoundsMin.Y, Config.BoundsMax.Y)
	)
end

-- Height of the visible area at the focus point, in studs.
local function viewHeight(): number
	return 2 * seenDistance * math.tan(math.rad(fieldOfView) / 2)
end

-- Drags the ground along with a pointer that moved by this many pixels.
local function dragBy(pixels: Vector2)
	local studsPerPixel = viewHeight() / workspace.CurrentCamera.ViewportSize.Y
	panBy(-pixels.X * studsPerPixel, pixels.Y * studsPerPixel / math.max(math.sin(current.pitch), LEAST_SLOPE))
end

local function readInput(dt: number)
	local pan: Vector2 = panAction:GetState()
	local speed = viewHeight() * Config.PanSpeed * dt
	panBy(pan.X * speed, pan.Y * speed)

	rotateBy(rotateAction:GetState() * Config.RotateSpeed * dt, 0)

	-- MouseWheel reports a velocity, so dt turns it into wheel notches.
	zoomBy(zoomAction:GetState() * dt)

	local position = UserInputService:GetMouseLocation()
	local pointer = position - lastPointer
	lastPointer = position
	if orbitAction:GetState() then
		rotateBy(-pointer.X * Config.MouseSensitivity, pointer.Y * Config.MouseSensitivity)
	elseif grabAction:GetState() then
		dragBy(pointer)
	end
end

-- 1 for a level view, 0 from LowPitch up.
local function getLowness(): number
	local share = math.clamp(math.deg(current.pitch) / Config.LowPitch, 0, 1)
	return 1 - share * share * (3 - 2 * share)
end

-- The share of the way from the focus to the camera before the first building.
local function findRoom(focus: Vector3, position: Vector3): number
	local here = Floors.locate(focus).building
	local least = LEAST_ROOM / math.max((position - focus).Magnitude, 0.1)
	local nearest = 1
	for _, building in Floors.getBuildings() do
		-- On board, the whole train is open.
		local isOpen = building == here or (Floors.isWagon(here) and Floors.isWagon(building))
		local enter = if isOpen then nil else FloorView.getCrossing(building, focus, position, WALL_GAP)
		if enter and enter > least then
			nearest = math.min(nearest, enter)
		end
	end
	return nearest
end

local function update(dt: number)
	local camera = workspace.CurrentCamera
	camera.CameraType = Enum.CameraType.Scriptable

	readInput(dt)

	local root = getRoot()
	if root and following then
		target.focus = root.Position
		if not hasFocus then
			current.focus = target.focus
			hasFocus = true
		end
	elseif root then
		-- Stay on the character's floor while it takes the stairs.
		target.focus = Vector3.new(target.focus.X, root.Position.Y, target.focus.Z)
	end

	-- Frame-rate independent easing.
	local alpha = 1 - math.exp(-Config.Smoothing * dt)
	current.focus = current.focus:Lerp(target.focus, alpha)
	current.yaw += (target.yaw - current.yaw) * alpha
	current.pitch += (target.pitch - current.pitch) * alpha
	current.distance += (target.distance - current.distance) * alpha

	local lowness = getLowness()
	local center = current.focus + Vector3.new(0, Config.LevelLift * lowness, 0)
	local view = CFrame.new(center) * CFrame.Angles(0, current.yaw, 0) * CFrame.Angles(-current.pitch, 0, 0)
	local distance = current.distance * (1 + (Config.LevelZoom - 1) * lowness)
	local newRoom = 1
	if lowness > 0 then
		newRoom = 1 + (findRoom(center, view * Vector3.new(0, 0, distance)) - 1) * math.min(lowness * 3, 1)
	end
	-- Closer at once, or it would be inside the building, but back smoothly.
	room = if newRoom < room then newRoom else room + (newRoom - room) * alpha * 0.5
	seenDistance = distance * room
	fieldOfView = Config.FieldOfView + (Config.LevelFieldOfView - Config.FieldOfView) * lowness

	camera.FieldOfView = fieldOfView
	camera.CFrame = view * CFrame.new(0, 0, seenDistance)
	camera.Focus = CFrame.new(current.focus)
	SeeThrough.update(center, camera.CFrame.Position, lowness > 0.3, dt)
end

local function connectTouch()
	local lastPan = Vector2.zero
	UserInputService.TouchPan:Connect(function(touches, translation, _velocity, state, processed)
		if state == Enum.UserInputState.Begin then
			lastPan = translation
		end
		local step = translation - lastPan
		lastPan = translation
		-- Two fingers tilt here, and zoom and rotate below.
		if not processed and touchPanEnabled and #touches == 1 then
			dragBy(step)
		elseif not processed and #touches == 2 then
			rotateBy(0, step.Y * Config.MouseSensitivity)
		end
	end)

	local lastScale = 1
	UserInputService.TouchPinch:Connect(function(_touches, scale, _velocity, state, processed)
		if state == Enum.UserInputState.Begin then
			lastScale = 1
		end
		if not processed and scale > 0 then
			target.distance =
				math.clamp(target.distance * lastScale / scale, Config.MinDistance, Config.MaxDistance)
			lastScale = scale
		end
	end)

	local lastRotation = 0
	UserInputService.TouchRotate:Connect(function(_touches, rotation, _velocity, state, processed)
		if state == Enum.UserInputState.Begin then
			lastRotation = 0
		end
		if not processed then
			rotateBy(rotation - lastRotation, 0)
			lastRotation = rotation
		end
	end)
end

-- Returns to the character and follows it again.
function CameraController.center()
	following = true
end

-- Build mode turns this off while a finger drags a wall or furniture.
function CameraController.setTouchPanEnabled(enabled: boolean)
	touchPanEnabled = enabled
end

function CameraController.isFollowing(): boolean
	return following
end

function CameraController.start()
	TrainRide.onMoved(function(moved)
		target.focus += moved
		current.focus += moved
	end)
	centerAction.Pressed:Connect(CameraController.center)
	connectTouch()

	local gui = player:WaitForChild("PlayerGui"):WaitForChild("CameraHud")
	local button = gui:WaitForChild("CenterButton") :: TextButton
	button.Activated:Connect(CameraController.center)
	local hint = gui:WaitForChild("Hint") :: TextLabel
	local function updateHint()
		hint.Visible = UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
	end
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateHint)
	updateHint()

	RunService:BindToRenderStep("SimsCamera", Enum.RenderPriority.Camera.Value + 1, update)
end

return CameraController
