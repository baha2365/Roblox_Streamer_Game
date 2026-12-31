--!strict
-- Moves the sun and the moon, changes the light with them, and shows how long the
-- day or the night still lasts. By day it looks as set up in Lighting. The city
-- has no electricity, so at night there is only the moon.
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("GameConfig")).DayNight
local DayCycle = require(Shared:WaitForChild("DayCycle"))
local Cutscene = require(script.Parent.Cutscene)
local Toast = require(script.Parent.Toast)

local rgb = Color3.fromRGB

-- Dark, but bright enough to see a zombie come.
local NIGHT = {
	Ambient = rgb(62, 72, 104),
	OutdoorAmbient = rgb(84, 98, 142),
	Brightness = 1.6,
	ColorShift_Top = rgb(70, 95, 160),
}
local NIGHT_AIR = { Color = rgb(70, 84, 120), Decay = rgb(24, 30, 52), Density = 0.34, Haze = 1.2, Glare = 0 }
-- While the sun is at the horizon.
local DUSK_AIR = { Color = rgb(236, 160, 116), Decay = rgb(150, 84, 78), Density = 0.36, Haze = 1.8, Glare = 0.3 }

-- Hours between which the light changes.
local MORNING_FROM, MORNING_TO = 5.4, 7.2
local EVENING_FROM, EVENING_TO = 16.8, 18.6
local DUSK_LENGTH = 1.3 -- hours before and after sunrise and sunset with a red sky

local SUN_COLOR, MOON_COLOR = rgb(255, 200, 84), rgb(208, 220, 246)
local BAR_COLOR = rgb(44, 46, 54)

local DayNight = {}

local function smooth(value: number, from: number, to: number): number
	local share = math.clamp((value - from) / (to - from), 0, 1)
	return share * share * (3 - 2 * share)
end

local function mix(a: any, b: any, share: number): any
	return if typeof(a) == "Color3" then a:Lerp(b, share) else a + (b - a) * share
end

local function connectLight()
	local day: { [string]: any } = {}
	for name in NIGHT do
		day[name] = (Lighting :: any)[name]
	end
	local air = Lighting:FindFirstChildOfClass("Atmosphere")
	local dayAir: { [string]: any } = {}
	if air then
		for name in NIGHT_AIR do
			dayAir[name] = (air :: any)[name]
		end
	end

	RunService.PreRender:Connect(function()
		local clock = Cutscene.clock or DayCycle.getClock()
		local darkness = if clock < 12
			then 1 - smooth(clock, MORNING_FROM, MORNING_TO)
			else smooth(clock, EVENING_FROM, EVENING_TO)
		local fromHorizon = math.min(math.abs(clock - 6), math.abs(clock - 18))
		local redness = 1 - smooth(fromHorizon, 0, DUSK_LENGTH)
		Lighting.ClockTime = clock
		for name, value in day do
			(Lighting :: any)[name] = mix(value, (NIGHT :: any)[name], darkness)
		end
		if air then
			for name, value in dayAir do
				local plain = mix(value, (NIGHT_AIR :: any)[name], darkness);
				(air :: any)[name] = mix(plain, (DUSK_AIR :: any)[name], redness)
			end
		end
	end)
end

local function connectHud()
	local gui = (Players.LocalPlayer :: any):WaitForChild("PlayerGui"):WaitForChild("DayHud")
	local bar = gui:WaitForChild("Bar") :: Frame
	local label = bar:WaitForChild("Label") :: TextLabel
	local icon = bar:WaitForChild("Icon") :: Frame
	local shade = icon:WaitForChild("Shade") :: Frame -- cuts the moon to a crescent

	local wasNight = DayCycle.isNight()
	local warned = false
	while true do
		local isNight = DayCycle.isNight()
		local left = math.ceil(DayCycle.getTimeLeft())
		label.Text = string.format("%s in %d:%02d", if isNight then "Sunrise" else "Night", left // 60, left % 60)
		icon.BackgroundColor3 = if isNight then MOON_COLOR else SUN_COLOR
		shade.Visible = isNight
		local isSoon = not isNight and left <= Config.WarningTime
		bar.BackgroundColor3 = if isSoon and left % 2 == 0 then rgb(150, 52, 48) else BAR_COLOR
		if isNight ~= wasNight then
			wasNight = isNight
			Toast.show(if isNight then "Night has come. The zombies are awake!" else "The sun is up. The zombies fall asleep")
		elseif isSoon and not warned then
			Toast.show("It is getting dark. The zombies wake up soon")
		end
		warned = isSoon
		task.wait(0.25)
	end
end

function DayNight.start()
	connectLight()
	task.spawn(connectHud)
end

return DayNight
