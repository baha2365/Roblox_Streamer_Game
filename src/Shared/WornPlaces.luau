--!strict
-- Where a Tool hangs on the backpack that a character wears. The places are
-- attachments in the Body of the model: "Left", "Right", "Bottom" and "Top" on the
-- outside, and "Inside" (weapons with a long blade: "InsideBlade") under the lid.
local WornPlaces = {}

-- The middle of all parts of a Tool, seen from its Handle
function WornPlaces.getMiddle(tool: Instance): Vector3
	local handle = tool:FindFirstChild("Handle") :: BasePart?
	if not handle then
		return Vector3.zero
	end
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for _, part in tool:GetDescendants() do
		if part:IsA("BasePart") then
			local offset = handle.CFrame:ToObjectSpace(part.CFrame)
			local half = part.Size / 2
			local reach = offset.XVector:Abs() * half.X + offset.YVector:Abs() * half.Y + offset.ZVector:Abs() * half.Z
			low = low:Min(offset.Position - reach)
			high = high:Max(offset.Position + reach)
		end
	end
	return (low + high) / 2
end

-- Where the Handle is then, seen from the Body
function WornPlaces.getHandle(body: BasePart, place: string, tool: Instance): CFrame?
	local attachment = body:FindFirstChild(place) :: Attachment?
	return attachment and attachment.CFrame * CFrame.new(-WornPlaces.getMiddle(tool))
end

return WornPlaces
