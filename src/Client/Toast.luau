--!strict
-- A short message at the bottom of the screen, such as why something failed.
local Players = game:GetService("Players")

local SHOW_TIME = 2.5

local Toast = {}

local lastId = 0

function Toast.show(text: string)
	local gui = (Players.LocalPlayer :: any):WaitForChild("PlayerGui"):WaitForChild("BuildHud")
	local label = gui:WaitForChild("Toast") :: TextLabel
	lastId += 1
	local id = lastId
	label.Text = text
	label.Visible = true
	task.delay(SHOW_TIME, function()
		if id == lastId then
			label.Visible = false
		end
	end)
end

return Toast
