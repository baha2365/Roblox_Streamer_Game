--!strict
-- Where the parts of a Tool are, seen from its Handle. On clients the parts of a Tool
-- that was in the hand and went back to the Backpack are no longer together: only its
-- Handle is moved there. So the server writes their places down ("Offset" attribute)
-- before it gives the Tool away, and whoever draws the Tool asks here.
local ToolShape = {}

-- Server only, while all parts are in their places.
function ToolShape.remember(tool: Instance)
	local handle = tool:FindFirstChild("Handle") :: BasePart?
	if not handle then
		return
	end
	for _, part in tool:GetDescendants() do
		if part:IsA("BasePart") and not part:GetAttribute("Offset") then
			part:SetAttribute("Offset", handle.CFrame:ToObjectSpace(part.CFrame))
		end
	end
end

function ToolShape.getOffset(tool: Instance, part: BasePart): CFrame
	local offset = part:GetAttribute("Offset") :: CFrame?
	if offset then
		return offset
	end
	local handle = tool:FindFirstChild("Handle") :: BasePart?
	return if handle then handle.CFrame:ToObjectSpace(part.CFrame) else part.CFrame
end

return ToolShape
