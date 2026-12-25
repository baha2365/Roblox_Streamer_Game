--!strict
-- The visible side of the automatic shooting. Turns this player's character to
-- the zombie the server picked, and draws shots and hits, and fades out dead
-- zombies, for everyone. Who shoots what is decided in Server.ShootingService.
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local FLASH_COLOR = Color3.fromRGB(255, 214, 120)
local KICK_ANGLE = math.rad(18)
local KICK_TIME = 0.18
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
	local target = value and value.Value :: Model?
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

---------------------------------------------------------------- shots

local kicks: { [Model]: number } = {} -- when each character last fired

-- Raises the arm a little after a shot, on top of the animation.
local function kickArms()
	local now = os.clock()
	for character, start in kicks do
		local progress = (now - start) / KICK_TIME
		local arm = character:FindFirstChild("RightUpperArm")
		if progress >= 1 or not arm then
			kicks[character] = nil
			continue
		end
		local joint = (
			arm:FindFirstChildWhichIsA("AnimationConstraint") or arm:FindFirstChildWhichIsA("Motor6D")
		) :: any
		if joint then
			joint.Transform = CFrame.Angles(KICK_ANGLE * (1 - progress) ^ 2, 0, 0) * joint.Transform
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

local function onShot(character: Model?, zombie: Model?, position: Vector3)
	local pistol = character and character:FindFirstChild("Pistol")
	local muzzle = pistol and pistol:FindFirstChild("Muzzle", true) :: Attachment?
	if character and muzzle then
		kicks[character] = os.clock()
		local from = muzzle.WorldPosition

		local flash = createGlow("MuzzleFlash", Enum.PartType.Ball, Vector3.one * 0.7, CFrame.new(from))
		local light = Instance.new("PointLight")
		light.Color = FLASH_COLOR
		light.Brightness = 4
		light.Range = 10
		light.Parent = flash
		Debris:AddItem(flash, 0.07)

		local length = (position - from).Magnitude
		if length > 0.1 then
			local trace = createGlow(
				"BulletTrace",
				Enum.PartType.Block,
				Vector3.new(0.08, 0.08, length),
				CFrame.lookAt((from + position) / 2, position)
			)
			local fade = TweenService:Create(trace, TweenInfo.new(0.12), { Transparency = 1 })
			fade.Completed:Once(function()
				trace:Destroy()
			end)
			fade:Play()
		end
	end
	if zombie then
		local flash = Instance.new("Highlight")
		flash.Name = "HitFlash"
		flash.FillColor = Color3.new(1, 1, 1)
		flash.FillTransparency = 0.3
		flash.OutlineTransparency = 1
		flash.DepthMode = Enum.HighlightDepthMode.Occluded
		flash.Parent = zombie
		Debris:AddItem(flash, 0.1)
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
	RunService.PreSimulation:Connect(function()
		turn()
		kickArms()
	end)
	ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Shot").OnClientEvent:Connect(onShot)
	CollectionService:GetInstanceAddedSignal("DeadZombie"):Connect(fadeOut)
end

return Shooting
