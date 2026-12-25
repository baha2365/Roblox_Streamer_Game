--!strict
-- The house a new player starts with. Furniture is read from the models in the
-- map's Items folder: their attributes say what they are, and their pivots say
-- where they stand.
local HousePlan = require(script.Parent.HousePlan)

local StarterHouse = {}

-- "origin" is the pivot of the map; furniture is measured from it.
function StarterHouse.create(itemsFolder: Instance, origin: CFrame): HousePlan.State
	local items: { [string]: HousePlan.Item } = {}
	for _, model in itemsFolder:GetChildren() do
		if model:IsA("Model") then
			local pivot = origin:ToObjectSpace(model:GetPivot())
			local position = pivot.Position
			local _, yaw = pivot:ToOrientation()
			local footprint = model:GetAttribute("Footprint") :: Vector2
			items[model.Name] = {
				name = model:GetAttribute("DisplayName") :: string,
				kind = model:GetAttribute("Kind") :: any,
				w = footprint.X,
				d = footprint.Y,
				top = model:GetAttribute("SurfaceHeight") :: number?,
				x = HousePlan.snap(position.X, HousePlan.ITEM_GRID),
				z = HousePlan.snap(position.Z, HousePlan.ITEM_GRID),
				rot = HousePlan.snap(math.deg(yaw), HousePlan.ROTATION_STEP) % 360,
				on = model:GetAttribute("StandsOn") :: string?,
			}
		end
	end

	return {
		walls = {
			Back = {
				axis = "X", pos = -14, from = "Left", to = "Right", outward = -1,
				openings = {
					{ kind = "window", at = -8.5, width = 6 },
					{ kind = "window", at = 10.5, width = 6 },
				},
			},
			Front = {
				axis = "X", pos = 14, from = "Left", to = "Right", outward = 1,
				openings = {
					{ kind = "window", at = -8.5, width = 6 },
					{ kind = "door", at = 8, width = 6 },
				},
			},
			Left = {
				axis = "Z", pos = -18, from = "Back", to = "Front", outward = -1,
				openings = { { kind = "window", at = 0, width = 6 } },
			},
			Right = {
				axis = "Z", pos = 18, from = "Back", to = "Front", outward = 1,
				openings = { { kind = "window", at = 0, width = 8 } },
			},
			Inner = {
				axis = "Z", pos = -2, from = "Back", to = "Front",
				openings = { { kind = "door", at = 6, width = 6 } },
			},
		},
		rooms = {
			Bedroom = {
				left = "Left", right = "Inner", back = "Back", front = "Front",
				color = Color3.fromRGB(176, 128, 86),
			},
			LivingRoom = {
				left = "Inner", right = "Right", back = "Back", front = "Front",
				color = Color3.fromRGB(206, 180, 146),
			},
		},
		items = items,
	}
end

return StarterHouse
