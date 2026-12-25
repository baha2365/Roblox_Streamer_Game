--!strict
-- The white arrows beside each wall in build mode. They keep the same size on
-- screen at any zoom, and show through furniture.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HousePlan = require(ReplicatedStorage.Shared.House.HousePlan)

local WHITE = Color3.new(1, 1, 1)
local OUTLINE = Color3.fromRGB(40, 44, 54)
local HEIGHT = 1.8 -- studs above the floor
local GAP = 0.9 -- from the middle of the wall to the tail of the arrow
local SIZE = 0.045 -- arrow length as a share of camera distance
local GRAB_PIXELS = 24
local HOVER_SCALE = 1.25

type Arrow = {
	wall: string,
	side: number,
	shaft: BasePart,
	headLeft: BasePart, -- two wedges make a flat triangle
	headRight: BasePart,
	tail: Vector3,
	tip: Vector3,
}
export type Grab = { wall: string, side: number }

local WallArrows = {}
local arrows: { Arrow } = {}
local model: Model? = nil

local function createPart(className: string, parent: Instance): BasePart
	local part = Instance.new(className :: any) :: BasePart
	part.Color = WHITE
	part.Material = Enum.Material.SmoothPlastic
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Parent = parent
	return part
end

function WallArrows.show(state: HousePlan.State)
	WallArrows.hide()
	local parent = Instance.new("Model")
	parent.Name = "WallArrows"
	-- The highlight is what draws the arrows on top of everything else.
	local highlight = Instance.new("Highlight")
	highlight.FillColor = WHITE
	highlight.FillTransparency = 0
	highlight.OutlineColor = OUTLINE
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Parent = parent
	for id in state.walls do
		for _, side in { -1, 1 } do
			table.insert(arrows, {
				wall = id,
				side = side,
				shaft = createPart("Part", parent),
				headLeft = createPart("WedgePart", parent),
				headRight = createPart("WedgePart", parent),
				tail = Vector3.zero,
				tip = Vector3.zero,
			})
		end
	end
	model = parent
	WallArrows.update(state, nil)
	parent.Parent = workspace
end

function WallArrows.hide()
	if model then
		model:Destroy()
		model = nil
	end
	table.clear(arrows)
end

function WallArrows.isShown(): boolean
	return model ~= nil
end

function WallArrows.update(state: HousePlan.State, hovered: Grab?)
	local cameraPosition = workspace.CurrentCamera.CFrame.Position
	local origin = (workspace:FindFirstChild("TestMap") :: Model):GetPivot()
	for _, arrow in arrows do
		local wall = state.walls[arrow.wall]
		local s, e = HousePlan.getSpan(state, arrow.wall)
		local mid, y = (s + e) / 2, HousePlan.FLOOR_Y + HEIGHT
		local isX = wall.axis == "X"
		local center = origin * (if isX then Vector3.new(mid, y, wall.pos) else Vector3.new(wall.pos, y, mid))
		local direction = origin:VectorToWorldSpace(
			if isX then Vector3.new(0, 0, arrow.side) else Vector3.new(arrow.side, 0, 0)
		)
		local right = direction:Cross(Vector3.yAxis)

		local length = (cameraPosition - center).Magnitude * SIZE
		if hovered and hovered.wall == arrow.wall and hovered.side == arrow.side then
			length *= HOVER_SCALE
		end
		local headLength, headHalf = length * 0.5, length * 0.36
		local shaftLength, thickness = length - headLength, length * 0.1
		arrow.tail = center + direction * GAP
		arrow.tip = arrow.tail + direction * length
		local headBase = arrow.tail + direction * shaftLength

		arrow.shaft.Size = Vector3.new(length * 0.28, thickness, shaftLength)
		arrow.shaft.CFrame = CFrame.lookAlong(arrow.tail + direction * shaftLength / 2, direction)
		for _, half in { { arrow.headRight, 1 }, { arrow.headLeft, -1 } } do
			local wedge, sign = half[1] :: BasePart, half[2] :: number
			wedge.Size = Vector3.new(thickness, headHalf, headLength)
			wedge.CFrame = CFrame.lookAlong(
				headBase + direction * headLength / 2 + right * sign * headHalf / 2,
				direction,
				right * sign
			)
		end
	end
end

-- The arrow under a screen position, if any.
function WallArrows.hitTest(position: Vector2): Grab?
	local camera = workspace.CurrentCamera
	local best: Arrow? = nil
	local bestDistance = GRAB_PIXELS
	for _, arrow in arrows do
		local a, aVisible = camera:WorldToScreenPoint(arrow.tail)
		local b, bVisible = camera:WorldToScreenPoint(arrow.tip)
		if aVisible or bVisible then
			local from, to = Vector2.new(a.X, a.Y), Vector2.new(b.X, b.Y)
			local line = to - from
			local along = math.clamp((position - from):Dot(line) / math.max(line:Dot(line), 1), 0, 1)
			local distance = (position - from - line * along).Magnitude
			if distance < bestDistance then
				best, bestDistance = arrow, distance
			end
		end
	end
	return if best then { wall = best.wall, side = best.side } else nil
end

-- Height of the horizontal plane the arrows slide on.
function WallArrows.getPlaneY(): number
	return HousePlan.FLOOR_Y + HEIGHT
end

return WallArrows
