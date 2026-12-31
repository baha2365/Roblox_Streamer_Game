--!strict
-- The visible side of the automatic shooting. Turns this player's character to
-- the zombie the server picked, or to the tree it cuts, and draws shots and hits, and fades out dead
-- zombies, for everyone. Who shoots what is decided in Server.ShootingService.
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local BackAway = require(script.Parent.BackAway)
local FloorView = require(script.Parent.FloorView)
local KnifeHold = require(script.Parent.KnifeHold)
local TwoHandHold = require(script.Parent.TwoHandHold)
local Weapons = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig")).Weapons
local Work = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Work"))

local FLASH_COLOR = Color3.fromRGB(255, 214, 120)
local KICK_TIME = 0.18
local PELLET_ANGLE = math.rad(4) -- between two bullets of the same shot
local FADE_DELAY = 1.8
local FADE_TIME = 0.8

local player = Players.LocalPlayer

local Shooting = {}

---------------------------------------------------------------- turning

local align: AlignOrientation? = nil
local turning: Humanoid? = nil

local function stopTurning()
	if turning then
		turning.AutoRotate = true
		turning = nil
	end
	if align then
		local attachment = align.Attachment0
		align:Destroy()
		align = nil
		if attachment then
			attachment:Destroy()
		end
	end
end

local function turn()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	local value = character and character:FindFirstChild("AimTarget") :: ObjectValue?
	local zombie = value and value.Value :: Model?
	local work = character and Work.getTarget(character)
	if character and work then
		zombie = Work.getEnemy(character)
	end
	local target: PVInstance? = zombie or BackAway.getThreat() or work
	if
		not character
		or not humanoid
		or not root
		or not target
		or humanoid.Health <= 0
		or character:GetAttribute("Action") -- held by furniture
	then
		stopTurning()
		return
	end
	local offset = (target:GetPivot().Position - root.Position) * Vector3.new(1, 0, 1)
	if offset.Magnitude < 0.5 then
		return
	end
	if turning ~= humanoid or not align then
		stopTurning()
		local attachment = Instance.new("Attachment")
		attachment.Name = "AimAttachment"
		attachment.Parent = root
		local new = Instance.new("AlignOrientation")
		new.Name = "AimAlign"
		new.Mode = Enum.OrientationAlignmentMode.OneAttachment
		new.Attachment0 = attachment
		new.MaxTorque = math.huge
		new.Responsiveness = 25
		new.CFrame = root.CFrame.Rotation
		new.Parent = root
		align = new
		turning = humanoid
		humanoid.AutoRotate = false
	end
	(align :: AlignOrientation).CFrame = CFrame.lookAlong(Vector3.zero, offset)
end

-- Plays the walking animation backwards while the character walks away from what
-- it faces.
local function updateLegs()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
	if not humanoid or not root or not animator then
		return
	end
	local isBackwards = turning == humanoid and humanoid.MoveDirection:Dot(root.CFrame.LookVector) < -0.1
	for _, track in animator:GetPlayingAnimationTracks() do
		if (track.Name == "WalkAnim" or track.Name == "RunAnim") and (track.Speed < 0) ~= isBackwards then
			track:AdjustSpeed(-track.Speed)
		end
	end
end

---------------------------------------------------------------- shots

local kicks: { [Model]: { start: number, angle: number } } = {} -- each character's last shot

-- Raises the arm a little after a shot, on top of the animation.
local function kickArms()
	local now = os.clock()
	for character, kick in kicks do
		local progress = (now - kick.start) / KICK_TIME
		local arm = character:FindFirstChild("RightUpperArm")
		if progress >= 1 or not arm then
			kicks[character] = nil
			continue
		end
		local joint = (
			arm:FindFirstChildWhichIsA("AnimationConstraint") or arm:FindFirstChildWhichIsA("Motor6D")
		) :: any
		if joint then
			joint.Transform = CFrame.Angles(kick.angle * (1 - progress) ^ 2, 0, 0) * joint.Transform
		end
	end
end

local function createGlow(name: string, shape: Enum.PartType, size: Vector3, frame: CFrame): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = shape
	part.Size = size
	part.CFrame = frame
	part.Color = FLASH_COLOR
	part.Material = Enum.Material.Neon
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Parent = workspace
	return part
end

local function drawTrace(from: Vector3, to: Vector3)
	local length = (to - from).Magnitude
	if length < 0.1 then
		return
	end
	local trace = createGlow(
		"BulletTrace",
		Enum.PartType.Block,
		Vector3.new(0.08, 0.08, length),
		CFrame.lookAt((from + to) / 2, to)
	)
	local fade = TweenService:Create(trace, TweenInfo.new(0.12), { Transparency = 1 })
	fade.Completed:Once(function()
		trace:Destroy()
	end)
	fade:Play()
end

local function flashBody(zombie: Model)
	local flash = Instance.new("Highlight")
	flash.Name = "HitFlash"
	flash.FillColor = Color3.new(1, 1, 1)
	flash.FillTransparency = 0.3
	flash.OutlineTransparency = 1
	flash.DepthMode = Enum.HighlightDepthMode.Occluded
	flash.Parent = zombie
	Debris:AddItem(flash, 0.1)
end

local function onShot(character: Model?, zombie: Model?, position: Vector3)
	if character and FloorView.isBodyHidden(character) or zombie and FloorView.isBodyHidden(zombie) then
		return -- on a floor this player can't see
	end
	local tool = character and character:FindFirstChildOfClass("Tool")
	local weapon = tool and Weapons[tool.Name]
	if character and weapon and weapon.Melee then
		local hitTime = KnifeHold.strike(character)
		if zombie then
			task.delay(hitTime, flashBody, zombie)
		end
		return
	end
	local muzzle = tool and tool:FindFirstChild("Muzzle", true) :: Attachment?
	if character and weapon and muzzle then
		local angle = math.rad(weapon.Kick)
		if not TwoHandHold.shoot(character, angle) then
			kicks[character] = { start = os.clock(), angle = angle }
		end
		local from = muzzle.WorldPosition

		local flash = createGlow("MuzzleFlash", Enum.PartType.Ball, Vector3.one * 0.7, CFrame.new(from))
		local light = Instance.new("PointLight")
		light.Color = FLASH_COLOR
		light.Brightness = 4
		light.Range = 10
		light.Parent = flash
		Debris:AddItem(flash, 0.07)

		-- The bullets of a shotgun fan out sideways. Only the look: the server
		-- counts the shot as one hit.
		for i = 1, weapon.Bullets do
			local side = (i - (weapon.Bullets + 1) / 2) * PELLET_ANGLE
			drawTrace(from, from + CFrame.Angles(0, side, 0):VectorToWorldSpace(position - from))
		end
	end
	if zombie then
		flashBody(zombie)
	end
end

---------------------------------------------------------------- dead zombies

-- They fall by themselves; this makes the body disappear softly afterwards.
local function fadeOut(zombie: Instance)
	task.wait(FADE_DELAY)
	for _, part in zombie:GetDescendants() do
		if part:IsA("BasePart") and part.Transparency < 1 then
			TweenService:Create(part, TweenInfo.new(FADE_TIME), { Transparency = 1 }):Play()
		end
	end
end

function Shooting.start()
	RunService.PreSimulation:Connect(function(deltaTime)
		turn()
		updateLegs()
		kickArms()
		TwoHandHold.update()
		KnifeHold.update(deltaTime)
	end)
	ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Shot").OnClientEvent:Connect(onShot)
	CollectionService:GetInstanceAddedSignal("DeadZombie"):Connect(fadeOut)
end

return Shooting
