--!strict
-- Trees that can be cut down with the axe, and the wood they leave behind. The
-- numbers are in GameConfig.Trees. Every model called Tree1 to Tree4 in CONTAINERS is
-- one, so new trees only have to be put there.
--
-- A tree has the tag "Tree" and these attributes:
--   Woods: what it gives   Hits: strokes so far, kept if the work is interrupted
--   Cut: only its stump is left, until it has grown again
-- Wood on the ground is a model with the tag "WoodPile" in Workspace.WoodPiles, with
-- the number of woods in "Woods".
--
-- Clients ask through Remotes.TreeAction, which answers when the work is over:
--   ("Chop", tree) -> "Done", name of the pile
--   ("Gather", pile) -> "Done", whether all of it is on the backpack
--   both -> "Stopped" if the character was moved away, so it may go on later,
--   or "No" and why, if that is worth telling
-- Remotes.TreeEvent tells all clients what to show (see Client.Chopping).
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local Inventory = require(ReplicatedStorage.Shared.Inventory)
local Story = require(ReplicatedStorage.Shared.Story)
local Work = require(ReplicatedStorage.Shared.Work)
local Hands = require(script.Parent.Hands)
local Storage = require(script.Parent.Storage)
local Config = GameConfig.Trees
local TreeEvent = ReplicatedStorage.Remotes.TreeEvent
local WoodMotion = ReplicatedStorage.Remotes.WoodMotion

local CONTAINERS = { workspace.City, workspace.Rural, workspace.Railway.Country, workspace.TestMap }

local REACH = 4.5 -- studs from the bark to the character
local GATHER_REACH = 7
local MOVED = 1.5 -- studs after which the character has left its work
local TURN_TIME = 0.4 -- to turn to the tree and lift the axe
local TAKE_TIME = 3 -- at most, until the axe is in the hand
local FIGHT_TIME = 30 -- at most, for zombies that come meanwhile
local FALL_TIME = 1.3 -- until the tree lies and its wood is there
local KEEP_AXE = 6 -- seconds the axe stays in the hand if nobody picks the wood up
local STUMP = 2.3 -- studs high
local PILE_AWAY = 5 -- studs from the tree
local CLEAR = 7 -- studs around a stump where nobody may be when it grows again
local INSIDE = Color3.fromRGB(222, 184, 130)

local swingTime = (Config.ChopTime - TURN_TIME) / Config.Swings

local choppers: { [Model]: Player } = {}
local busy: { [Player]: boolean } = {}
-- The weapon that was in the hand before the axe. It comes back at the end.
type Before = { axe: Tool, weapon: Tool?, usedAt: number }
local before: { [Player]: Before } = {}

local piles = Instance.new("Folder")
piles.Name = "WoodPiles"
piles.Parent = workspace
local pileCount = 0

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function getBody(player: Player): (Model?, BasePart?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 or not character:IsDescendantOf(workspace) then
		return nil, nil
	end
	return character, humanoid.RootPart
end

local function getTrunk(tree: Model): BasePart
	return tree:FindFirstChild("Trunk") :: BasePart
end

---------------------------------------------------------------- the trees

local function addTree(tree: Instance)
	if not tree:IsA("Model") or not string.find(tree.Name, "^Tree%d$") or not tree:FindFirstChild("Trunk") then
		return
	end
	local height = tree:GetExtentsSize().Y
	for _, line in Config.Woods do
		if height >= line.Height then
			tree:SetAttribute("Woods", line.Woods)
			break
		end
	end
	tree:AddTag("Tree")
end

-- What a tree is made of, without the stump and the notch
local function setShown(tree: Model, shown: boolean)
	for _, part in tree:GetChildren() do
		if part:IsA("BasePart") and not part:GetAttribute("Added") then
			part.Transparency = if shown then 0 else 1
			part.CanQuery = shown
			if part.Name == "Trunk" then
				part.CanCollide = shown
			end
		end
	end
end

local function removeAdded(tree: Model)
	for _, part in tree:GetChildren() do
		if part:GetAttribute("Added") then
			part:Destroy()
		end
	end
end

-- A piece as thick as the trunk, this high above its foot
local function addPiece(tree: Model, name: string, height: number, middle: number, wide: number): BasePart
	local trunk = getTrunk(tree)
	local piece = trunk:Clone()
	piece:ClearAllChildren()
	piece.Name = name
	piece.Size = Vector3.new(height, trunk.Size.Y * wide, trunk.Size.Z * wide)
	piece.CFrame = trunk.CFrame * CFrame.new(middle - trunk.Size.X / 2, 0, 0)
	piece.Transparency = 0
	piece:SetAttribute("Added", true)
	return piece
end

-- The cut in the bark, on the side of the character. It gets bigger with every hit.
local function showNotch(tree: Model, towards: Vector3)
	local old = tree:FindFirstChild("Notch")
	if old then
		old:Destroy()
	end
	local share = ((tree:GetAttribute("Hits") or 0) :: number) / Config.Swings
	local notch = addPiece(tree, "Notch", 0.2 + 0.6 * share, STUMP, 1)
	notch.CFrame += towards * 0.07
	notch.Color = INSIDE
	notch.CanCollide = false
	notch.CanQuery = false
	notch.Parent = tree
end

local function growAgain(tree: Model)
	task.wait(Config.RegrowTime)
	local foot = tree:GetPivot().Position
	while tree.Parent do
		local isFree = true
		for _, tag in { "Zombie", "Dog", "Survivor" } do
			for _, body in CollectionService:GetTagged(tag) do
				if body:IsA("Model") and flat(body:GetPivot().Position - foot).Magnitude < CLEAR then
					isFree = false
				end
			end
		end
		for _, player in Players:GetPlayers() do
			local _, root = getBody(player)
			if root and flat(root.Position - foot).Magnitude < CLEAR then
				isFree = false
			end
		end
		if isFree then
			break
		end
		task.wait(5)
	end
	TreeEvent:FireAllClients("Grow", tree)
	removeAdded(tree)
	tree:SetAttribute("Hits", nil)
	tree:SetAttribute("Cut", nil)
	setShown(tree, true)
end

---------------------------------------------------------------- the wood on the ground

local PLACES = {
	CFrame.new(-0.34, 0.3, 0),
	CFrame.new(0.34, 0.3, 0.12) * CFrame.Angles(0, 0.12, 0),
	CFrame.new(0, 0.84, 0) * CFrame.Angles(0, -0.2, 0),
}

local function setWoods(pile: Model, woods: number)
	pile:SetAttribute("Woods", woods)
	for i = woods + 1, #PLACES do
		local log = pile:FindFirstChild(`Log{i}`)
		if log then
			log:Destroy()
		end
	end
	if woods <= 0 then
		pile:Destroy()
	end
end

local function createPile(position: Vector3, woods: number, group: string): Model
	local pile = Instance.new("Model")
	pileCount += 1
	pile.Name = `WoodPile{pileCount}`
	local frame = CFrame.new(position) * CFrame.Angles(0, math.random() * math.pi, 0)
	local box = Instance.new("Part") -- easier to click than the logs
	box.Name = "Box"
	box.Size = Vector3.new(2.6, 1.4, 3.2)
	box.CFrame = frame * CFrame.new(0, 0.7, 0)
	box.Transparency = 1
	box.Parent = pile
	pile.PrimaryPart = box
	for i = 1, math.min(woods, #PLACES) do
		local log = (ServerStorage.Items.Wood :: any).Handle:Clone() :: BasePart
		log:ClearAllChildren()
		log.Name = `Log{i}`
		log.CFrame = frame * PLACES[i]
		log.Parent = pile
	end
	for _, part in pile:GetChildren() do
		local piece = part :: BasePart
		piece.Anchored = true
		piece.CanCollide = false
		piece.CanTouch = false
		piece.CanQuery = piece == box
		piece.CollisionGroup = group
	end
	pile:SetAttribute("Woods", woods)
	pile:AddTag("WoodPile")
	pile.Parent = piles
	task.delay(Config.GroundTime, function()
		pile:Destroy()
	end)
	return pile
end

---------------------------------------------------------------- cutting down

-- Away from the character, or to the side if something stands there.
local function chooseFall(tree: Model, away: Vector3): (Vector3, boolean)
	local params = RaycastParams.new()
	local ignored: { Instance } = { tree, piles }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignored, player.Character)
		end
	end
	params.FilterDescendantsInstances = ignored
	local foot = tree:GetPivot().Position
	local height = tree:GetExtentsSize().Y
	local best, bestLength = away, 0
	for _, angle in { 0, 30, -30, 60, -60, 90, -90 } do
		local direction = CFrame.Angles(0, math.rad(angle), 0):VectorToWorldSpace(away)
		local hit = workspace:Raycast(foot + Vector3.new(0, 2.5, 0), direction * height, params)
		local length = if hit then hit.Distance else height
		if length > bestLength + 0.5 then
			best, bestLength = direction, length
		end
	end
	return best, bestLength > PILE_AWAY + 1.5
end

local function getGround(position: Vector3, tree: Model): Vector3
	local params = RaycastParams.new()
	local ignored: { Instance } = { tree, piles, workspace.Zombies }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignored, player.Character)
		end
	end
	params.FilterDescendantsInstances = ignored
	local hit = workspace:Raycast(position + Vector3.new(0, 2, 0), Vector3.new(0, -8, 0), params)
	return if hit then hit.Position else position
end

local function cutDown(tree: Model, root: BasePart): Model
	local foot = tree:GetPivot().Position
	local away = flat(foot - root.Position).Unit
	local direction, isFree = chooseFall(tree, away)
	tree:SetAttribute("Cut", true)
	TreeEvent:FireAllClients("Fall", tree, direction)

	removeAdded(tree)
	local stump = addPiece(tree, "Stump", STUMP, STUMP / 2, 1)
	stump.CanCollide = true
	stump.CanQuery = true
	local top = addPiece(tree, "StumpTop", 0.06, STUMP, 0.86)
	top.Color = INSIDE
	top.CanCollide = false
	top.CanQuery = false
	setShown(tree, false)
	stump.Parent = tree
	top.Parent = tree
	task.spawn(growAgain, tree)

	task.wait(FALL_TIME)
	-- With no room behind the tree, the wood lies next to the character.
	local place = foot + direction * PILE_AWAY
	if not isFree then
		place = root.Position + away:Cross(Vector3.yAxis) * 1.8
		place = Vector3.new(place.X, foot.Y, place.Z)
	end
	return createPile(getGround(place, tree), tree:GetAttribute("Woods") :: number, getTrunk(tree).CollisionGroup)
end

local function getAxe(player: Player): Tool?
	for _, tool in Inventory.getTools(player) do
		if tool.Name == "Axe" then
			return tool
		end
	end
	return nil
end

-- Gives the hand back what it had before the axe, unless the player chose something.
local function restore(player: Player)
	local last = before[player]
	before[player] = nil
	if last and Hands.getWanted(player) == last.axe then
		Hands.want(player, last.weapon)
	end
end

local function chop(player: Player, tree: any): (string, string?)
	local character, root = getBody(player)
	if not character or not root or typeof(tree) ~= "Instance" or not tree:HasTag("Tree") then
		return "No", nil
	elseif character:GetAttribute("Action") then
		return "No", "Get up first"
	elseif character:GetAttribute("Carrying") then
		return "No", "My hands are full"
	elseif tree:GetAttribute("Cut") then
		return "No", "This tree is cut down already"
	elseif choppers[tree] then
		return "No", "Somebody is cutting this tree already"
	end
	local axe = getAxe(player)
	if not axe then
		return "No", "I need an axe for that"
	end
	local foot = tree:GetPivot().Position
	local start = root.Position
	local reach = getTrunk(tree).Size.Y / 2 + REACH
	if flat(foot - start).Magnitude > reach or math.abs(foot.Y - start.Y) > 8 then
		return "No", "That tree is too far away"
	end

	local function isStill(): boolean
		local now, body = getBody(player)
		return now == character and body ~= nil and flat(body.Position - start).Magnitude < MOVED and not character:GetAttribute("Action")
	end
	local function isFighting(): boolean
		return Work.getEnemy(character) ~= nil
	end

	choppers[tree] = player
	Work.setTarget(character, tree)
	if Hands.getWanted(player) ~= axe then
		if not before[player] then
			before[player] = { axe = axe, weapon = Hands.getWanted(player), usedAt = 0 }
		end
		Hands.want(player, axe)
	end

	local deadline = os.clock() + TAKE_TIME
	while axe.Parent ~= character or character:GetAttribute("WeaponMotion") do
		if not isStill() then
			return "Stopped", nil
		elseif Hands.getWanted(player) ~= axe or os.clock() > deadline then
			return "No", nil
		end
		task.wait()
	end

	local towards = flat(start - foot).Unit
	local nextSwing = os.clock() + TURN_TIME
	while ((tree:GetAttribute("Hits") or 0) :: number) < Config.Swings do
		local fightEnd = os.clock() + FIGHT_TIME
		while os.clock() < nextSwing or isFighting() do
			if not isStill() then
				return "Stopped", nil
			elseif Hands.getWanted(player) ~= axe or os.clock() > fightEnd then
				return "No", nil
			end
			task.wait()
		end
		if axe.Parent ~= character then
			return "No", nil
		end
		local hits = (tree:GetAttribute("Hits") or 0) :: number
		TreeEvent:FireAllClients("Swing", tree, character, swingTime, hits)
		-- Counted from when this one was due, so that a tree takes the exact time.
		nextSwing = math.max(nextSwing, os.clock() - 0.1) + swingTime
		local hitAt = nextSwing
		while os.clock() < hitAt do
			if not isStill() then
				return "Stopped", nil
			end
			task.wait()
		end
		tree:SetAttribute("Hits", hits + 1)
		showNotch(tree, towards)
	end
	return "Done", cutDown(tree, root).Name
end

---------------------------------------------------------------- picking up

local function gather(player: Player, pile: any): (string, any)
	local character, root = getBody(player)
	if not character or not root or typeof(pile) ~= "Instance" or not pile:HasTag("WoodPile") then
		return "No", nil
	elseif character:GetAttribute("Action") then
		return "No", "Get up first"
	elseif character:GetAttribute("Carrying") then
		return "No", "My hands are full"
	end
	local stack = GameConfig.Backpack.Items.Wood.Stack
	local function hasRoom(): boolean
		return Inventory.getTotal(Inventory.getSlot(player, "Top")) < stack
	end
	local start = root.Position
	if flat(pile:GetPivot().Position - start).Magnitude > GATHER_REACH then
		return "No", "That wood is too far away"
	elseif not hasRoom() then
		return "No", if Story.hasReached("Repair") then "There is no room for more wood. The train can store it" else "There is no room for more wood"
	end

	Work.setTarget(character, pile)
	local token = Hands.free(player)
	if not token then
		return "No", nil
	end
	local result = "Done"
	while pile.Parent and hasRoom() do
		local now, body = getBody(player)
		if now ~= character or not body or not Hands.has(player, token) then
			result = "No"
			break
		elseif flat(body.Position - start).Magnitude > MOVED then
			result = "Stopped"
			break
		end
		WoodMotion:FireAllClients(character, "Gather", pile, pile:GetPivot().Position)
		task.wait(Config.GatherTime * 0.35)
		if not pile.Parent then
			break -- somebody else was faster
		end
		setWoods(pile, (pile:GetAttribute("Woods") :: number) - 1)
		task.wait(Config.GatherTime * 0.6)
		if player.Parent and getBody(player) == character then
			local wood = ServerStorage.Items.Wood:Clone()
			if not Storage.give(player, wood) then
				wood:Destroy()
			end
		end
		task.wait(Config.GatherTime * 0.05)
	end
	local last = before[player]
	if last then
		-- The weapon from before comes back, without the axe in between.
		before[player] = nil
		if Hands.has(player, token) then
			Hands.want(player, last.weapon)
		end
	else
		Hands.done(player, token)
	end
	return result, if result == "Done" then pile.Parent == nil else nil
end

----------------------------------------------------------------

local ACTIONS: { [any]: (Player, any) -> (string, any) } = { Chop = chop, Gather = gather }

-- A character that has just arrived still moves a little here.
local function waitForStop(player: Player)
	local _, root = getBody(player)
	local deadline = os.clock() + 0.6
	local last = Vector3.zero
	while root and (root.Position - last).Magnitude > 0.08 and os.clock() < deadline do
		last = root.Position
		task.wait(0.08)
	end
end

local function onAction(player: Player, action: any, target: any): (string, any)
	local run = ACTIONS[action]
	if not run or busy[player] then
		return "No", nil
	end
	busy[player] = true
	local character = player.Character
	waitForStop(player)
	local called, result, info = pcall(run, player, target)
	busy[player] = nil
	for tree, chopper in choppers do
		if chopper == player then
			choppers[tree] = nil
		end
	end
	if character then
		Work.setTarget(character, nil)
	end
	if not called then
		warn(result)
		result, info = "No", nil
	end

	local last = before[player]
	if last then
		-- Kept for a moment: the wood is picked up next, or the work goes on.
		local usedAt = os.clock()
		last.usedAt = usedAt
		task.delay(if result == "No" then 0 else KEEP_AXE, function()
			-- Later work takes care of it itself.
			if before[player] == last and last.usedAt == usedAt and not busy[player] then
				restore(player)
			end
		end)
	end
	return result, info
end

for _, container in CONTAINERS do
	for _, thing in container:GetDescendants() do
		addTree(thing)
	end
end
Players.PlayerRemoving:Connect(function(player)
	before[player] = nil
end)
ReplicatedStorage.Remotes.TreeAction.OnServerInvoke = onAction
