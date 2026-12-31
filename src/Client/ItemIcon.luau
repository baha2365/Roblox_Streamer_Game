--!strict
-- Draws a thing from the backpack in a ViewportFrame. Long things, such as guns,
-- stand upright in a tall frame, lie in a wide one and go across a square one.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ToolShape = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ToolShape"))

local FIELD_OF_VIEW = 25
local LONG = 1.7 -- longer than this times its width counts as a long thing
local MARGIN = 1.08

export type Icon = {
	frame: ViewportFrame,
	camera: Camera,
	middle: Vector3,
	corners: { Vector3 },
	look: Vector3,
	up: Vector3,
}

local ItemIcon = {}

local function getBox(parts: { BasePart }): (Vector3, Vector3)
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for _, part in parts do
		local frame = part.CFrame
		local half = part.Size / 2
		local reach = frame.XVector:Abs() * half.X + frame.YVector:Abs() * half.Y + frame.ZVector:Abs() * half.Z
		low = low:Min(frame.Position - reach)
		high = high:Max(frame.Position + reach)
	end
	return low, high
end

-- Points the camera at the thing, turned by this angle around it.
function ItemIcon.turn(icon: Icon, angle: number)
	local turn = CFrame.fromAxisAngle(icon.up, angle)
	local look = turn * icon.look
	local rotation = CFrame.lookAlong(Vector3.zero, look, icon.up)
	local size = icon.frame.AbsoluteSize
	local aspect = if size.Y > 0 then size.X / size.Y else 1
	local slope = math.tan(math.rad(FIELD_OF_VIEW / 2))
	local distance = 0
	for _, corner in icon.corners do
		local seen = rotation:VectorToObjectSpace(corner)
		local needed = math.max(math.abs(seen.Y), math.abs(seen.X) / aspect) * MARGIN / slope
		distance = math.max(distance, needed + seen.Z)
	end
	icon.camera.CFrame = rotation + icon.middle - look * distance
end

function ItemIcon.clear(frame: ViewportFrame)
	for _, child in frame:GetChildren() do
		if child:IsA("Model") or child:IsA("Camera") then
			child:Destroy()
		end
	end
end

function ItemIcon.draw(frame: ViewportFrame, tool: Tool): Icon?
	ItemIcon.clear(frame)
	local model = Instance.new("Model")
	local parts: { BasePart } = {}
	local can = tool:FindFirstChild("Can") :: BasePart? -- without its spoon, which lies elsewhere
	local origin = if can then ToolShape.getOffset(tool, can) else CFrame.identity
	for _, part in tool:GetDescendants() do
		if not part:IsA("BasePart") or part.Transparency >= 1 then
			continue
		elseif can and (part.Name == "Handle" or part.Name == "SpoonBowl" or part.Name == "Bite") then
			continue
		end
		local clone = part:Clone()
		for _, child in clone:GetChildren() do
			if not child:IsA("SurfaceAppearance") and not child:IsA("DataModelMesh") then
				child:Destroy()
			end
		end
		clone.CFrame = origin:ToObjectSpace(ToolShape.getOffset(tool, part))
		clone.Anchored = true
		clone.Parent = model
		table.insert(parts, clone)
	end
	if #parts == 0 then
		return nil
	end
	model.Parent = frame

	local low, high = getBox(parts)
	local half = (high - low) / 2
	local corners = {}
	for _, x in { -1, 1 } do
		for _, y in { -1, 1 } do
			for _, z in { -1, 1 } do
				table.insert(corners, half * Vector3.new(x, y, z))
			end
		end
	end

	local look = Vector3.new(-0.35, -0.45, 1).Unit
	local up = Vector3.yAxis
	local isAlongZ = half.Z > half.Y * LONG or (half.Z > half.Y and tool:FindFirstChild("Muzzle", true) ~= nil)
	local isAlongY = half.Y > math.max(half.X, half.Z) * LONG
	if isAlongZ or isAlongY then
		local long = if isAlongZ then -Vector3.zAxis else Vector3.yAxis
		look = if isAlongZ or half.X < half.Z then -Vector3.xAxis else -Vector3.zAxis
		local size = frame.AbsoluteSize
		local aside = long:Cross(look)
		if size.Y > size.X * 1.5 then
			up = long
		elseif size.X > size.Y * 1.5 then
			up = aside
		else
			up = (long + aside).Unit
		end
	end

	local camera = Instance.new("Camera")
	camera.FieldOfView = FIELD_OF_VIEW
	camera.Parent = frame
	frame.CurrentCamera = camera
	local icon: Icon = {
		frame = frame,
		camera = camera,
		middle = (low + high) / 2,
		corners = corners,
		look = look,
		up = up,
	}
	ItemIcon.turn(icon, 0)
	return icon
end

return ItemIcon
