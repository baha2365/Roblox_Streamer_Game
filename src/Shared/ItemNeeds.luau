--!strict
-- Says whether an item would do a character any good right now. The server asks
-- before it lets the character use one, and the buttons ask to explain why not.
local GameConfig = require(script.Parent.GameConfig)

local ItemNeeds = {}

-- Returns nil if the item helps, or what the character would say instead.
function ItemNeeds.whyNot(character: Model, item: GameConfig.Item): string?
	local function isFull(need: string): boolean
		return (character:GetAttribute(need) or 0) :: number > GameConfig.FullEnough
	end
	if item.Fills then
		if not isFull(item.Fills) then
			return nil
		end
		return if item.Fills == "Hunger" then "I'm not hungry" else "I'm not thirsty"
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return "Not now"
	end
	if humanoid.Health < humanoid.MaxHealth and (item.Health or item.HealthGrowth) then
		return nil
	end
	if item.Energy then
		return if isFull("Energy") then "My health and energy are full" else nil
	end
	return "My health is full"
end

return ItemNeeds
