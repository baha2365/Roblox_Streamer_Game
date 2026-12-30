--!strict
-- Sims-style camera. It orbits a focus point on the ground: pan moves the
-- point, rotate and zoom move the camera around it. It follows the character
-- until the player pans, and follows again after CameraCenter (F).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.GameConfig).Camera
local TrainRide = require(script.Parent.TrainRide)
local context = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("GameplayContext")
local panAction = context:WaitForChild("CameraPan")
local rotateAction = context:WaitForChild("CameraRotate")
local zoomAction = context:WaitForChild("CameraZoom")
local orbitAction = context:WaitForChild("CameraOrbitHold")
local grabAction = context:WaitForChild("CameraGrabHold")
local centerAction = context:WaitForChild("CameraCenter")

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
	return 2 * current.distance * math.tan(math.rad(Config.FieldOfView) / 2)
end

-- Drags the ground along with a pointer that moved by this many pixels.
local function dragBy(pixels: Vector2)
	local studsPerPixel = viewHeight() / workspace.CurrentCamera.ViewportSize.Y
	panBy(-pixels.X * studsPerPixel, pixels.Y * studsPerPixel / math.sin(current.pitch))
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

local function update(dt: number)
	local camera = workspace.CurrentCamera
	camera.CameraType = Enum.CameraType.Scriptable
	camera.FieldOfView = Config.FieldOfView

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

	camera.CFrame = CFrame.new(current.focus)
		* CFrame.Angles(0, current.yaw, 0)
		* CFrame.Angles(-current.pitch, 0, 0)
		* CFrame.new(0, 0, current.distance)
	camera.Focus = CFrame.new(current.focus)
end

local function connectTouch()
	local lastPan = Vector2.zero
	UserInputService.TouchPan:Connect(function(touches, translation, _velocity, state, processed)
		if state == Enum.UserInputState.Begin then
			lastPan = translation
		end
		local step = translation - lastPan
		lastPan = translation
		-- Two fingers are for zoom and rotate, handled below.
		if not processed and touchPanEnabled and #touches == 1 then
			dragBy(step)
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
