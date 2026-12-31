--!strict
-- Hides the upper part of walls that stand between the camera and the rooms,
-- so you can always see inside. Only this player's view changes: the walls
-- stay solid for characters and pathfinding, and keep the sun out.
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Floors = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Floors"))
local Cutscene = require(script.Parent.Cutscene)
local FloorView = require(script.Parent.FloorView)
local SunBlocker = require(script.Parent.SunBlocker)

local WALL_TAG = "CutawayWall"
local UPPER_TAG = "WallUpper"

local WallCutaway = {}
local isCut: { [Instance]: boolean } = {}
local hiddenParts: { [BasePart]: boolean } = {}
local transparencies: { [BasePart]: number } = {}
-- Walls of buildings never move. Remembering them matters: there are hundreds,
-- and they are checked every frame. Those of the train move with their wagon, so
-- their pivot is kept as it is in the wagon.
type Fixed = { building: Model, floor: number, outward: Vector3?, pivot: CFrame, isWagon: boolean }
local fixedWalls: { [Instance]: Fixed | false } = {}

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
			part.CastShadow = not cut and part.LocalTransparencyModifier < 1 and not part:HasTag("NoShadow") -- see FloorView
			hiddenParts[part] = if cut then true else nil
		end
	end
	if wall:GetAttribute("Outward") then
		SunBlocker.setWall(wall, cut)
	end
end

local function getFixed(wall: Model): Fixed | false
	local fixed = fixedWalls[wall]
	if fixed == nil then
		local building = Floors.getBuildingOf(wall)
		local folder = building and wall:FindFirstAncestorWhichIsA("Folder")
		local floor = folder and folder.Parent and tonumber(string.match(folder.Parent.Name, "^Floor(%d+)$"))
		fixed = if building and floor
			then {
				building = building,
				floor = floor,
				outward = wall:GetAttribute("Outward") :: Vector3?,
				pivot = wall:GetAttribute("Local") or wall:GetPivot(),
				isWagon = Floors.isWagon(building),
			}
			else false
		fixedWalls[wall] = fixed :: any
	end
	return fixed :: any
end

local function update()
	if Cutscene.isPlaying then
		return
	end
	FloorView.update()
	local cameraPosition = workspace.CurrentCamera.CFrame.Position
	for _, wall in CollectionService:GetTagged(WALL_TAG) do
		if wall:IsA("Model") then
			local fixed = getFixed(wall)
			if fixed and FloorView.isWhole(fixed.building) then
				setCut(wall, false)
				continue
			elseif fixed and not FloorView.isShown(fixed.building, fixed.floor) then
				continue -- the whole floor is invisible
			end
			-- Outer walls know which way is outside. Inner walls have a room on
			-- both sides, so they are always cut.
			local outward = if fixed then fixed.outward else wall:GetAttribute("Outward") :: Vector3?
			local pivot = if fixed then fixed.pivot else wall:GetPivot()
			if fixed and fixed.isWagon then
				pivot = fixed.building:GetPivot() * pivot
			end
			setCut(wall, outward == nil or outward:Dot(pivot:PointToObjectSpace(cameraPosition)) > 0)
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
		fixedWalls[wall] = nil
		SunBlocker.forgetWall(wall)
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
