--!strict
-- Puts things into a player's backpack and moves them there. Give a character
-- anything with Storage.give, so that it gets a place and the limits of
-- GameConfig.Backpack are kept. See Shared.Inventory for how it is stored.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Config = require(Shared.GameConfig).Backpack
local Inventory = require(Shared.Inventory)
local ToolShape = require(Shared.ToolShape)

local Storage = {}

-- Moves bullets from one Tool into another one. True if the first is empty now.
local function pour(from: Tool, into: Tool, amount: number): boolean
	local rest = Inventory.getCount(from) - amount
	into:SetAttribute("Count", Inventory.getCount(into) + amount)
	from:SetAttribute("Count", rest)
	return rest <= 0
end

local function putAt(tool: Tool, place: Inventory.Place)
	tool:SetAttribute("Upright", if place.isUpright then true else nil)
	tool:SetAttribute("Slot", place.slot)
end

-- Gives the player a Tool. Returns false if there is no room for all of it; then
-- the Tool stays where it was, with the bullets that didn't fit. With holder it
-- goes there, such as into the hand, instead of the Backpack.
function Storage.give(player: Player, tool: Tool, holder: Instance?): boolean
	local item = Config.Items[tool.Name]
	local backpack = player:FindFirstChildOfClass("Backpack")
	if not item or not backpack then
		return false
	end

	ToolShape.remember(tool)

	-- First to things of the same kind
	for _, slot in Inventory.SLOTS do
		local room = Inventory.getRoom(player, slot, tool.Name)
		local count = Inventory.getCount(tool)
		if room > 0 and tool:GetAttribute("Count") then
			if pour(tool, Inventory.getSlot(player, slot)[1], math.min(room, count)) then
				tool:Destroy()
				return true
			end
		elseif room >= count then
			putAt(tool, { slot = slot, isUpright = false, cells = { slot } })
			tool.Parent = holder or backpack
			return true
		end
	end

	-- then to its own place or any other
	while true do
		local place = Inventory.findFree(player, tool.Name, item.Place)
		if not place then
			return false
		elseif Inventory.getCount(tool) <= item.Stack then
			putAt(tool, place)
			tool.Parent = holder or backpack
			return true
		end
		local part = tool:Clone()
		part:SetAttribute("Count", 0)
		putAt(part, place)
		part.Parent = backpack
		pour(tool, part, item.Stack)
	end
end

-- Takes this many bullets out of the backpack, from the smallest pile first, so that
-- cells become free. Returns how many there were.
function Storage.takeBullets(player: Player, name: string, amount: number): number
	local piles: { Tool } = {}
	for _, tool in Inventory.getTools(player) do
		if tool.Name == name then
			table.insert(piles, tool)
		end
	end
	table.sort(piles, function(a, b)
		return Inventory.getCount(a) < Inventory.getCount(b)
	end)
	local taken = 0
	for _, tool in piles do
		local count = Inventory.getCount(tool)
		local part = math.min(count, amount - taken)
		taken += part
		if part >= count then
			tool:Destroy()
		else
			tool:SetAttribute("Count", count - part)
		end
	end
	return taken
end

-- Moves everything in one place to another. Onto the same kind of things it
-- fills up the stack, and with one other thing it changes places.
function Storage.move(player: Player, from: string, to: string): boolean
	local plan = Inventory.planMove(player, from, to)
	if not plan then
		return false
	end
	local moving = Inventory.getSlot(player, from)

	if plan.mergeInto then
		local there = Inventory.getSlot(player, plan.mergeInto)
		local room = Inventory.getRoom(player, plan.mergeInto, moving[1].Name)
		for _, tool in moving do
			local count = Inventory.getCount(tool)
			if tool:GetAttribute("Count") then
				if pour(tool, there[1], math.min(count, room)) then
					tool:Destroy()
				end
			elseif room >= count then
				tool:SetAttribute("Slot", plan.mergeInto)
			end
			room -= math.min(count, room)
		end
		return true
	end

	local others = if plan.other then Inventory.getSlot(player, plan.other) else {}
	for _, tool in moving do
		putAt(tool, plan.place)
	end
	for _, tool in others do
		putAt(tool, plan.back :: Inventory.Place)
	end
	return true
end

return Storage
