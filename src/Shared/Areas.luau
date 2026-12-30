--!strict
-- Tells which area of the map a place is in. The areas are in GameConfig.Areas;
-- everything else, the city and the way between two areas, is "City".
local GameConfig = require(script.Parent.GameConfig)

local Areas = {}

function Areas.get(position: Vector3): string
	for name, area in GameConfig.Areas do
		if position.X > area.MinX and position.X < area.MaxX then
			return name
		end
	end
	return "City"
end

return Areas
