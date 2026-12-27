--!strict
-- Owns the house. Clients ask for changes; this checks them with the same
-- rules the client previews with, applies them and tells everyone.
--
-- Only the owner may change a house. There is one test house for now: it belongs
-- to the first player, and to the next one when that player leaves. Its map
-- carries the owner in the OwnerId attribute. Other buildings, such as
-- Workspace.Buildings, are not in the house data, so nobody can change them.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local House = ReplicatedStorage.Shared.House
local HousePlan = require(House.HousePlan)
local HouseRenderer = require(House.HouseRenderer)
local StarterHouse = require(House.StarterHouse)
local Interactions = require(script.Parent.Interactions)
local Remotes = ReplicatedStorage.Remotes

local BODY_RADIUS = 1.2

local map = workspace:WaitForChild("TestMap") :: Model
local state, repaired = HousePlan.repair(StarterHouse.create(map.Items, map:GetPivot()))
for _, name in repaired do
	warn(`The {name} didn't fit where it was in the map, so it was moved to the nearest free spot.`)
end
HouseRenderer.render(map, state)

local function isNumber(value: any): boolean
	return type(value) == "number" and value == value and math.abs(value) < 10000
end

-- Nobody should end up inside a wall or a wardrobe.
local function freeCharacters()
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if character and root and not Interactions.isUsing(player) then
			local origin = map:GetPivot()
			local position = origin:PointToObjectSpace(root.Position)
			local x, z = HousePlan.findFreeSpot(state, position.X, position.Z, BODY_RADIUS)
			if math.abs(x - position.X) > 0.01 or math.abs(z - position.Z) > 0.01 then
				local offset = Vector3.new(x - position.X, 0.3, z - position.Z)
				character:PivotTo(character:GetPivot() + origin:VectorToWorldSpace(offset))
			end
		end
	end
end

local function commit(newState: HousePlan.State)
	local before = state
	state = newState
	Interactions.houseChanged(before, state)
	HouseRenderer.render(map, state)
	freeCharacters()
	Remotes.HouseChanged:FireAllClients(state)
end

local edits: { [string]: (...any) -> (boolean, string?) } = {}

function edits.moveWall(id: any, position: any): (boolean, string?)
	if type(id) ~= "string" or not state.walls[id] or not isNumber(position) then
		return false, "Unknown wall"
	end
	-- The wall goes as far as it can, exactly like the preview.
	local result = HousePlan.moveWall(state, id, position)
	commit(result)
	return true
end

function edits.moveItem(id: any, x: any, z: any, rotation: any, on: any): (boolean, string?)
	if
		type(id) ~= "string"
		or not state.items[id]
		or not (isNumber(x) and isNumber(z) and isNumber(rotation))
		or (on ~= nil and (type(on) ~= "string" or not state.items[on]))
	then
		return false, "Unknown item"
	end
	if state.items[id].kind ~= "surface" then
		on = nil
		x = HousePlan.snap(x, HousePlan.ITEM_GRID)
		z = HousePlan.snap(z, HousePlan.ITEM_GRID)
	end
	local result = HousePlan.withItem(state, id, x, z, HousePlan.snap(rotation, HousePlan.ROTATION_STEP), on)
	local reason = HousePlan.checkItem(result, id)
	if reason then
		return false, reason
	end
	commit(result)
	return true
end

Interactions.start(map, function()
	return state
end)

Remotes.GetHouse.OnServerInvoke = function()
	return state
end

local function giveToNextPlayer(leaving: Player?)
	local owner: Player? = nil
	for _, player in Players:GetPlayers() do
		if player ~= leaving then
			owner = player
			break
		end
	end
	map:SetAttribute("OwnerId", if owner then owner.UserId else nil)
end
Players.PlayerAdded:Connect(function(player)
	if not map:GetAttribute("OwnerId") then
		map:SetAttribute("OwnerId", player.UserId)
	end
end)
Players.PlayerRemoving:Connect(function(player)
	if map:GetAttribute("OwnerId") == player.UserId then
		giveToNextPlayer(player)
	end
end)
giveToNextPlayer(nil)

Remotes.EditHouse.OnServerInvoke = function(player, action: any, ...)
	if map:GetAttribute("OwnerId") ~= player.UserId then
		return false, "You can only rebuild your own house"
	end
	local edit = if type(action) == "string" then edits[action] else nil
	if not edit then
		return false, "Unknown edit"
	end
	return edit(...)
end
 