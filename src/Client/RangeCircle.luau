--!strict
-- A white circle on the ground around this player's character while it holds a
-- gun. Its radius is that gun's Range, the distance at which
-- Server.ShootingService starts shooting.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Weapons = require(ReplicatedStorage.Shared.GameConfig).Weapons

local LINE_WIDTH = 0.2 -- studs
local LIFT = 0.6 -- studs above the feet, so floors and rugs don't cover it
local ARCS = 12 -- curved beams that make up the circle

local player = Players.LocalPlayer

local RangeCircle = {}

-- The circle is drawn with beams around an invisible part, because round
-- adornments have visible corners at this size.
local center: Part
local attachments: { Attachment } = {}
local beams: { Beam } = {}
local shownRange: number? = nil

local function create()
	center = Instance.new("Part")
	center.Name = "RangeCircle"
	center.Size = Vector3.one
	center.Transparency = 1
	center.Anchored = true
	center.CanCollide = false
	center.CanQuery = false
	center.CanTouch = false
	center.CastShadow = false

	for i = 1, ARCS do
		local attachment = Instance.new("Attachment")
		attachment.Parent = center
		attachments[i] = attachment
	end
	for i = 1, ARCS do
		local beam = Instance.new("Beam")
		beam.Attachment0 = attachments[i]
		beam.Attachment1 = attachments[i % ARCS + 1]
		beam.Color = ColorSequence.new(Color3.new(1, 1, 1))
		beam.Transparency = NumberSequence.new(0)
		beam.LightInfluence = 0 -- as white in the shade as in the sun
		beam.Brightness = 2 -- at 1 it looks light gray
		beam.Width0 = LINE_WIDTH
		beam.Width1 = LINE_WIDTH
		beam.Segments = 12
		beam.FaceCamera = true
		beam.Enabled = false
		beam.Parent = center
		beams[i] = beam
	end
	-- Not in PlayerGui or the character: both are cleared at respawn.
	center.Parent = workspace
end

local function setRadius(radius: number)
	for i, attachment in attachments do
		local angle = i / ARCS * 2 * math.pi
		local outward = Vector3.new(math.cos(angle), 0, math.sin(angle))
		local along = Vector3.new(-outward.Z, 0, outward.X) -- beams leave along X
		attachment.CFrame = CFrame.fromMatrix(outward * radius, along, Vector3.yAxis)
	end
	-- The Bezier handle length that follows a circle.
	local curve = 4 / 3 * math.tan(math.pi / 2 / ARCS) * radius
	for _, beam in beams do
		beam.CurveSize0 = curve
		beam.CurveSize1 = curve
	end
end

-- The range of the gun in the hand, or nil without one. A knife has no circle.
local function getHeldRange(character: Model): number?
	local tool = character:FindFirstChildOfClass("Tool")
	local weapon = tool and Weapons[tool.Name]
	return if weapon and not weapon.Melee then weapon.Range else nil
end

local function update()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	local range = if character and root and humanoid and humanoid.Health > 0 then getHeldRange(character) else nil

	if range ~= shownRange then
		shownRange = range
		if range then
			setRadius(range)
		end
		for _, beam in beams do
			beam.Enabled = range ~= nil
		end
	end
	if range and humanoid and root then
		local feet = root.Position.Y - root.Size.Y / 2 - humanoid.HipHeight
		center.CFrame = CFrame.new(root.Position.X, feet + LIFT, root.Position.Z)
	end
end

function RangeCircle.start()
	create()
	RunService.PreRender:Connect(update)
end

return RangeCircle
