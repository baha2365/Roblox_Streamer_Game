--!strict
-- Hides the upper part of walls that stand between the camera and the rooms,
-- so you can always see inside. Only this player's view changes: the walls
-- stay solid for characters and pathfinding.
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local FloorView = require(script.Parent.FloorView)

local WALL_TAG = "CutawayWall"
local UPPER_TAG = "WallUpper"

local WallCutaway = {}
local isCut: { [Instance]: boolean } = {}
local hiddenParts: { [BasePart]: boolean } = {}
local transparencies: { [BasePart]: number } = {}

local function setCut(wall: Instance, cut: boolean)
	if isCut[wall] == cut then
		return
	end
	isCut[wall] = cut
	for _, part in wall:GetChildren() do
		if part:IsA("BasePart") and part:HasTag(UPPER_TAG) then
			-- Transparency rather than LocalTransparencyModifier, so highlights
			-- skip hidden parts too.
			local normal = transparencies[part] or part.Transparency
			transparencies[part] = normal
			part.Transparency = if cut then 1 else normal
			part.CastShadow = not cut and part.LocalTransparencyModifier < 1 -- see FloorView
			hiddenParts[part] = if cut then true else nil
		end
	end
end

local function update()
	FloorView.update()
	local cameraPosition = workspace.CurrentCamera.CFrame.Position
	for _, wall in CollectionService:GetTagged(WALL_TAG) do
		if wall:IsA("Model") then
			-- Outer walls know which way is outside. Inner walls have a room on
			-- both sides, so they are always cut.
			local outward = wall:GetAttribute("Outward") :: Vector3?
			local pivot = wall:GetPivot()
			local cut = outward == nil or outward:Dot(pivot:PointToObjectSpace(cameraPosition)) > 0
			setCut(wall, cut and not FloorView.keepsWalls(wall))
		end
	end
end

-- Walls and floors this player can't see right now. Raycasts should ignore them.
-- (CanQuery = false isn't enough: it has no effect while a part is solid.)
function WallCutaway.getHiddenParts(): { Instance }
	local parts = FloorView.getHiddenFolders()
	for part in hiddenParts do
		table.insert(parts, part)
	end
	return parts
end

function WallCutaway.start()
	CollectionService:GetInstanceRemovedSignal(WALL_TAG):Connect(function(wall)
		isCut[wall] = nil
		for part in hiddenParts do
			if not part:IsDescendantOf(workspace) then
				hiddenParts[part] = nil
				transparencies[part] = nil
			end
		end
	end)
	RunService:BindToRenderStep("WallCutaway", Enum.RenderPriority.Camera.Value + 2, update)
end

return WallCutaway
