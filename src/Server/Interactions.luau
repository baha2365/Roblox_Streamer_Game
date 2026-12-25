--!strict
-- Puts characters on furniture and takes them off again. The client asks; this
-- checks that the spot is free and close, then holds the body with a weld.
-- What a character is doing is in its "Action" attribute (Sit, Lie or Type),
-- and each client plays its own animation from that.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Config = require(Shared.GameConfig).Interactions
local HousePlan = require(Shared.House.HousePlan)
local ItemSpots = require(Shared.ItemSpots)
local Remotes = ReplicatedStorage.Remotes

local BODY_RADIUS = 1.2
local MAX_LAG_DISTANCE = 6 -- studs a character may be ahead of what the server sees

type Use = {
	character: Model,
	humanoid: Humanoid,
	root: BasePart,
	spot: Attachment, -- what was clicked
	seat: Attachment, -- what holds the body; the chair when typing
	weld: Weld,
	entry: Vector3, -- where the character stood before
	houseChanged: boolean, -- if so, something may stand there now
}

local Interactions = {}

local map: Model
local getState: () -> HousePlan.State
local uses: { [Player]: Use } = {}
local busy: { [Player]: boolean } = {}
local leaving: { [Player]: boolean } = {} -- being put aside by moving furniture
local slides: { [Model]: number } = {} -- counts slides, so a new one stops the old one

---------------------------------------------------------------- helpers

local function getBody(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 or not humanoid.RootPart then
		return nil, nil, nil
	end
	return character, humanoid, humanoid.RootPart
end

local function createWeld(part: BasePart, root: BasePart, start: CFrame): Weld
	local weld = Instance.new("Weld")
	weld.Name = "FurnitureWeld"
	weld.Part0 = part
	weld.Part1 = root
	weld.C0 = part.CFrame:ToObjectSpace(start)
	weld:AddTag("FurnitureWeld")
	return weld
end

-- Clients draw this movement themselves (see FurnitureMotion), because positions
-- sent by the server arrive too rarely to look smooth. Here it ends at once.
local function moveBody(use: Use, goal: CFrame)
	local offset = (use.seat.Parent :: BasePart).CFrame:ToObjectSpace(goal)
	use.weld:SetAttribute("Goal", offset)
	task.wait(Config.MoveTime)
	use.weld.C0 = offset
end

-- Slides a chair away from its place in the house, or back with identity. The
-- house data doesn't change; HouseRenderer adds the Slide attribute to it.
local function slideChair(chair: Model, slide: CFrame)
	local before = chair:GetAttribute("Slide") or CFrame.identity
	if slide == before then
		return
	end
	local id = (slides[chair] or 0) + 1
	slides[chair] = id
	local goal = chair:GetPivot() * before:Inverse() * slide
	chair:SetAttribute("Slide", if slide == CFrame.identity then nil else slide)
	task.wait(Config.SlideTime)
	if slides[chair] == id then
		chair:PivotTo(goal)
	end
end

-- True if a chair pulled up to the desk would stand in a wall or in something
-- other than the desk.
local function isDeskBlocked(keyboard: Attachment, chair: Model, pivot: CFrame): boolean
	local computer = ItemSpots.getModel(keyboard)
	local item = getState().items[computer.Name]
	local ignored: { Instance } = { chair, computer }
	local desk = item and item.on and map.Items:FindFirstChild(item.on)
	if desk then
		table.insert(ignored, desk)
	end
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignored, player.Character)
		end
	end
	local params = OverlapParams.new()
	params.FilterDescendantsInstances = ignored
	params.FilterType = Enum.RaycastFilterType.Exclude
	-- From just above the floor to the shoulders, a bit slimmer than the chair.
	local box = Vector3.new(1.6, 3, 1.6)
	for _, part in workspace:GetPartBoundsInBox(pivot * CFrame.new(0, 2.1, 0), box, params) do
		if part.CanCollide then
			return true
		end
	end
	return false
end

local function setUsers(use: Use, userId: number?)
	use.spot:SetAttribute("UserId", userId)
	use.seat:SetAttribute("UserId", userId)
end

-- Lets go of the body at once, without any movement.
local function release(player: Player, use: Use)
	if uses[player] ~= use then
		return
	end
	uses[player] = nil
	setUsers(use, nil)
	use.weld:Destroy()
	use.character:SetAttribute("Action", nil)
	use.humanoid.Sit = false
end

local function getExit(use: Use): CFrame
	local seat = use.seat.WorldPosition
	local position = use.entry
	if use.houseChanged then
		local origin = map:GetPivot()
		local around = origin:PointToObjectSpace(use.entry)
		local x, z = HousePlan.findFreeSpot(getState(), around.X, around.Z, BODY_RADIUS)
		position = origin:PointToWorldSpace(Vector3.new(x, around.Y, z))
	end
	local away = Vector3.new(position.X - seat.X, 0, position.Z - seat.Z)
	return CFrame.lookAlong(position, if away.Magnitude > 0.1 then away else Vector3.zAxis)
end

-- The furniture is moving away: carry the body to a free spot while it is held
-- by the ground instead.
local function putAside(player: Player, use: Use)
	local exit = getExit(use)
	local hold = createWeld(workspace.Terrain, use.root, use.root.CFrame)
	release(player, use)
	use.humanoid.Sit = true -- until upright, or the character stumbles
	hold.Parent = use.root
	leaving[player] = true
	hold:SetAttribute("Goal", workspace.Terrain.CFrame:ToObjectSpace(exit))
	task.delay(Config.MoveTime, function()
		hold:Destroy()
		use.humanoid.Sit = false
		use.root.CFrame = exit
		leaving[player] = nil
	end)
end

---------------------------------------------------------------- requests

-- What the server sees of a walking character is a moment old. Starting from
-- there would pull it back a step, so the client says where it stands.
local function getStart(root: BasePart, claimed: any): CFrame
	if typeof(claimed) == "CFrame" and (claimed.Position - root.Position).Magnitude < MAX_LAG_DISTANCE then
		return CFrame.new(claimed.Position) * root.CFrame.Rotation
	end
	return root.CFrame
end

local function startUsing(player: Player, spot: any, claimed: any): (boolean, string?)
	local character, humanoid, root = getBody(player)
	if not character or not humanoid or not root then
		return false, nil
	end
	if
		typeof(spot) ~= "Instance"
		or not spot:IsA("Attachment")
		or spot.Name ~= "UseSpot"
		or not spot:IsDescendantOf(map.Items)
	then
		return false, "You can't use that"
	end
	local action = spot:GetAttribute("Action")
	local seat, reason = ItemSpots.getSeat(spot, player.UserId)
	if not seat then
		return false, reason
	end
	if not ItemSpots.isFree(spot, player.UserId) or not ItemSpots.isFree(seat, player.UserId) then
		return false, "Somebody is already using that"
	end

	local body = ItemSpots.measure(character)
	local chair = ItemSpots.getModel(seat)
	local slide = CFrame.identity
	if action == "Type" then
		local pivot = ItemSpots.getDeskPivot(body, spot, seat)
		if isDeskBlocked(spot, chair, pivot) then
			return false, "There's no room for the chair at the PC"
		end
		local rest = chair:GetPivot() * (chair:GetAttribute("Slide") or CFrame.identity):Inverse()
		slide = rest:ToObjectSpace(pivot)
	end

	local use = uses[player]
	if use then
		-- From sitting on the desk chair to typing on it, or back.
		if use.seat ~= seat then
			return false, "Get up first"
		end
		setUsers(use, nil)
		use.spot = spot
		setUsers(use, player.UserId)
		character:SetAttribute("Action", action)
	else
		if (root.Position - seat.WorldPosition).Magnitude > Config.MaxDistance then
			return false, "That's too far away"
		end
		local start = getStart(root, claimed)
		local weld = createWeld(seat.Parent :: BasePart, root, start)
		local new: Use = {
			character = character,
			humanoid = humanoid,
			root = root,
			spot = spot,
			seat = seat,
			weld = weld,
			entry = start.Position,
			houseChanged = false,
		}
		uses[player] = new
		use = new
		setUsers(new, player.UserId)
		weld.Parent = root
		humanoid.Sit = true
		character:SetAttribute("Action", action)
		moveBody(new, ItemSpots.getRootCFrame(body, seat))
	end
	if uses[player] == use then
		slideChair(chair, slide)
	end
	return uses[player] == use, nil
end

local function stopUsing(player: Player)
	local use = uses[player]
	if not use then
		return
	end
	slideChair(ItemSpots.getModel(use.seat), CFrame.identity)
	if uses[player] ~= use then
		return
	end
	use.character:SetAttribute("Action", nil)
	local exit = getExit(use)
	moveBody(use, exit)
	if uses[player] == use then
		release(player, use)
		use.root.CFrame = exit
	end
end

-- One request at a time for each player.
local function runAlone(player: Player, request: (...any) -> ...any, ...: any): ...any
	while busy[player] or leaving[player] do
		task.wait()
	end
	if not player.Parent then
		return false, nil
	end
	busy[player] = true
	local results = table.pack(pcall(request, player, ...))
	busy[player] = nil
	if not results[1] then
		warn(results[2])
		return false, "That didn't work"
	end
	return table.unpack(results, 2, results.n)
end

-- The character is gone: free the furniture.
local function abandon(player: Player)
	local use = uses[player]
	if use then
		release(player, use)
		slideChair(ItemSpots.getModel(use.seat), CFrame.identity)
	end
end

---------------------------------------------------------------- house

function Interactions.isUsing(player: Player): boolean
	return uses[player] ~= nil or leaving[player] == true
end

-- Call this before the new house is drawn. Whoever is on something that moves
-- gets off; everyone else stays where they are.
function Interactions.houseChanged(before: HousePlan.State, after: HousePlan.State)
	local function hasMoved(spot: Attachment): boolean
		local id = ItemSpots.getModel(spot).Name
		local old, new = before.items[id], after.items[id]
		return not old or not new or old.x ~= new.x or old.z ~= new.z or old.rot ~= new.rot
	end
	for player, use in table.clone(uses) do
		use.houseChanged = true
		if hasMoved(use.spot) or hasMoved(use.seat) then
			local chair = ItemSpots.getModel(use.seat)
			slides[chair] = (slides[chair] or 0) + 1
			chair:SetAttribute("Slide", nil)
			putAside(player, use)
		end
	end
end

function Interactions.start(theMap: Model, stateGetter: () -> HousePlan.State)
	map = theMap
	getState = stateGetter

	Remotes.UseItem.OnServerInvoke = function(player, spot: any, start: any)
		return runAlone(player, startUsing, spot, start)
	end
	Remotes.StopUsing.OnServerInvoke = function(player)
		runAlone(player, stopUsing)
		return true
	end

	local function onPlayer(player: Player)
		player.CharacterAdded:Connect(function(character)
			local humanoid = character:WaitForChild("Humanoid") :: Humanoid
			humanoid.Died:Connect(function()
				abandon(player)
			end)
		end)
		player.CharacterRemoving:Connect(function()
			abandon(player)
		end)
	end
	Players.PlayerAdded:Connect(onPlayer)
	for _, player in Players:GetPlayers() do
		onPlayer(player)
	end
	Players.PlayerRemoving:Connect(abandon)
end

return Interactions
