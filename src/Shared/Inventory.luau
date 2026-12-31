--!strict
-- What is where in a player's backpack. Every thing a character has is a Tool in
-- its Backpack, or in the character while it is in the hand. The "Slot" attribute
-- of the Tool names its place: a cell ("Cell1"...), a space ("Top", "Left",
-- "Right", "Bottom") or a quick cell ("Quick1"...). It keeps that also while it is
-- in the hand, so its place stays free for it. Things in the same place are separate
-- Tools, so each keeps its own "Left" or "Charge".
--
-- A big thing covers several cells in a row, or in a column if its "Upright"
-- attribute is true. Its Slot is the first of them.
--
-- Only reads. Server.Storage puts things in and moves them.
local GameConfig = require(script.Parent.GameConfig)
local Config = GameConfig.Backpack

-- Where a thing can lie: its first slot and all the slots it covers
export type Place = { slot: string, isUpright: boolean, cells: { string } }
-- What happens when something is moved: it joins others of its kind in mergeInto, or
-- goes to place. Then what was there goes from other to back.
export type Plan = { mergeInto: string?, place: Place, other: string?, back: Place? }

local ROWS = math.ceil(Config.Cells / Config.Columns)

local Inventory = {}

-- All places, in the order in which a new thing looks for room.
Inventory.SLOTS = { "Left", "Right", "Bottom", "Top" }
for i = 1, Config.Cells do
	table.insert(Inventory.SLOTS, `Cell{i}`)
end
for i = 1, Config.Quick do
	table.insert(Inventory.SLOTS, `Quick{i}`)
end

function Inventory.isSlot(slot: any): boolean
	return type(slot) == "string" and table.find(Inventory.SLOTS, slot) ~= nil
end

---------------------------------------------------------------- the things

-- Whether this kind of thing may be in this place at all.
function Inventory.canHold(slot: string, name: string): boolean
	local item = Config.Items[name]
	if not item then
		return false
	end
	local space = Config.Spaces[slot]
	if space then
		return space.Kind == item.Kind
	end
	return item.Kind ~= "Wood"
end

function Inventory.getTools(player: Player): { Tool }
	local tools = {}
	for _, holder in { player:FindFirstChildOfClass("Backpack"), player.Character } :: { Instance } do
		for _, child in holder:GetChildren() do
			if child:IsA("Tool") then
				table.insert(tools, child)
			end
		end
	end
	return tools
end

-- How many things one Tool is: 1, except for bullets.
function Inventory.getCount(tool: Tool): number
	return (tool:GetAttribute("Count") or 1) :: number
end

function Inventory.getTotal(tools: { Tool }): number
	local total = 0
	for _, tool in tools do
		total += Inventory.getCount(tool)
	end
	return total
end

function Inventory.getSlot(player: Player, slot: string): { Tool }
	local tools = {}
	for _, tool in Inventory.getTools(player) do
		if tool:GetAttribute("Slot") == slot then
			table.insert(tools, tool)
		end
	end
	return tools
end

---------------------------------------------------------------- the places

-- The slots a thing covers if it lies there, or nil if it would stick out.
function Inventory.getCells(slot: string, name: string, isUpright: boolean): { string }?
	local index = tonumber(string.match(slot, "^Cell(%d+)$"))
	local item = Config.Items[name]
	local size = item and item.Cells or 1
	if not index or size == 1 then
		return { slot }
	end
	local column, row = (index - 1) % Config.Columns, (index - 1) // Config.Columns
	if isUpright and row + size > ROWS or not isUpright and column + size > Config.Columns then
		return nil
	end
	local cells = {}
	for i = 0, size - 1 do
		table.insert(cells, `Cell{index + i * (if isUpright then Config.Columns else 1)}`)
	end
	return cells
end

-- For every slot that is covered, the first slot of the thing that covers it.
function Inventory.getLayout(player: Player): { [string]: string }
	local layout = {}
	for _, tool in Inventory.getTools(player) do
		local slot = tool:GetAttribute("Slot") :: string?
		if slot then
			for _, cell in Inventory.getCells(slot, tool.Name, tool:GetAttribute("Upright") == true) or { slot } do
				layout[cell] = slot
			end
		end
	end
	return layout
end

-- All ways in which a thing can lie on this slot.
local function getWays(slot: string, name: string, isUprightFirst: boolean): { Place }
	local index = tonumber(string.match(slot, "^Cell(%d+)$"))
	local item = Config.Items[name]
	local size = item and item.Cells or 1
	if not index or size == 1 then
		return { { slot = slot, isUpright = false, cells = { slot } } }
	end
	local ways = {}
	for _, isUpright in { isUprightFirst, not isUprightFirst } do
		for i = 0, size - 1 do
			local first = index - i * (if isUpright then Config.Columns else 1)
			local cells = if first >= 1 then Inventory.getCells(`Cell{first}`, name, isUpright) else nil
			if cells and table.find(cells, slot) then
				table.insert(ways, { slot = `Cell{first}`, isUpright = isUpright, cells = cells })
			end
		end
	end
	return ways
end

-- How many more of these fit onto the ones that are already in a place.
function Inventory.getRoom(player: Player, slot: string, name: string): number
	local inside = Inventory.getSlot(player, slot)
	if #inside == 0 or inside[1].Name ~= name then
		return 0
	end
	return Config.Items[name].Stack - Inventory.getTotal(inside)
end

-- A free place for a new thing, first the wanted one, then lying before upright.
function Inventory.findFree(player: Player, name: string, wanted: string?): Place?
	local layout = Inventory.getLayout(player)
	local function get(slot: string, isUpright: boolean): Place?
		local cells = Inventory.canHold(slot, name) and Inventory.getCells(slot, name, isUpright)
		if not cells then
			return nil
		end
		for _, cell in cells do
			if layout[cell] then
				return nil
			end
		end
		return { slot = slot, isUpright = isUpright and #cells > 1, cells = cells }
	end
	local first = wanted and get(wanted, false)
	if first then
		return first
	end
	for _, isUpright in { false, true } do
		for _, slot in Inventory.SLOTS do
			local place = get(slot, isUpright)
			if place then
				return place
			end
		end
	end
	return nil
end

-- What happens if everything in one place is moved onto another slot, or nil if it
-- isn't possible. A thing that is in the way goes back to where the first came from.
function Inventory.planMove(player: Player, from: string, to: string): Plan?
	local moving = Inventory.getSlot(player, from)
	if #moving == 0 or not Inventory.canHold(to, moving[1].Name) then
		return nil
	end
	local name = moving[1].Name
	local isUpright = moving[1]:GetAttribute("Upright") == true
	local layout = Inventory.getLayout(player)
	local owner = layout[to]
	if owner and owner ~= from then
		local there = Inventory.getSlot(player, owner)[1]
		if there.Name == name then
			if Inventory.getRoom(player, owner, name) <= 0 then
				return nil
			end
			return { mergeInto = owner, place = { slot = owner, isUpright = false, cells = { owner } } }
		end
	end

	local old = Inventory.getCells(from, name, isUpright) or { from }
	local swap: Plan? = nil -- only if there is no way to lie there without it
	for _, place in getWays(to, name, isUpright) do
		if place.slot == from and place.isUpright == isUpright then
			continue
		end
		local others: { string } = {}
		for _, cell in place.cells do
			local inTheWay = layout[cell]
			if inTheWay and inTheWay ~= from and not table.find(others, inTheWay) then
				table.insert(others, inTheWay)
			end
		end
		if #others == 0 then
			return { place = place }
		elseif #others > 1 or swap then
			continue
		end
		local other = Inventory.getSlot(player, others[1])[1]
		if not Inventory.canHold(from, other.Name) then
			continue
		end
		for _, cell in old do
			for _, back in getWays(cell, other.Name, other:GetAttribute("Upright") == true) do
				local isFree = true
				for _, covered in back.cells do
					local by = layout[covered]
					if table.find(place.cells, covered) or by and by ~= from and by ~= others[1] then
						isFree = false
						break
					end
				end
				if isFree and not swap then
					swap = { place = place, other = others[1], back = back }
				end
			end
		end
	end
	return swap
end

---------------------------------------------------------------- using them

-- The one to use next out of several: opened food before full food, and the
-- battery with the most power. Looks only at what is not in the hand, in the
-- whole backpack or in one slot.
function Inventory.pick(player: Player, name: string, slot: string?): Tool?
	local backpack = player:FindFirstChildOfClass("Backpack")
	local best, bestValue = nil :: Tool?, math.huge
	for _, tool in if backpack then backpack:GetChildren() else {} do
		if tool:IsA("Tool") and tool.Name == name and (not slot or tool:GetAttribute("Slot") == slot) then
			local left = (tool:GetAttribute("Left") or 0) :: number
			local charge = (tool:GetAttribute("Charge") or 0) :: number
			local value = left - charge
			if value < bestValue then
				best, bestValue = tool, value
			end
		end
	end
	return best
end

-- Where on the backpack model each thing can be seen: "Left", "Right", "Bottom" or
-- "Top". What is in a quick cell hangs there too, if the space isn't used. The rest
-- is inside.
function Inventory.getWornPlaces(player: Player): { [string]: Tool }
	local worn: { [string]: Tool } = {}
	local quick: { Tool } = {}
	for _, tool in Inventory.getTools(player) do
		local slot = tool:GetAttribute("Slot") :: string?
		if slot and Config.Spaces[slot] then
			worn[slot] = worn[slot] or tool
		elseif slot and string.find(slot, "^Quick") then
			table.insert(quick, tool)
		end
	end
	table.sort(quick, function(a, b)
		return (a:GetAttribute("Slot") :: string) < (b:GetAttribute("Slot") :: string)
	end)
	for _, tool in quick do
		for _, slot in { "Left", "Right", "Bottom" } do
			if not worn[slot] and Inventory.canHold(slot, tool.Name) then
				worn[slot] = tool
				break
			end
		end
	end
	return worn
end

return Inventory
