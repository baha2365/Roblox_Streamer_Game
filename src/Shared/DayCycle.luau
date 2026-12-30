--!strict
-- What time it is in the game. The server and every client count from the same
-- moment, the attribute SunriseAt of Workspace, so all of them agree. The numbers
-- are in GameConfig.DayNight.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig")).DayNight

local ATTRIBUTE = "SunriseAt" -- in the time of workspace:GetServerTimeNow()
local SUNRISE, SUNSET = 6, 18 -- hours
local LENGTH = Config.DayTime + Config.NightTime

local DayCycle = {}

-- Makes it this hour now. Only for the server.
function DayCycle.setClock(hour: number)
	local since = (hour - SUNRISE) % 24
	local elapsed = if since < SUNSET - SUNRISE
		then since / (SUNSET - SUNRISE) * Config.DayTime
		else Config.DayTime + (since - (SUNSET - SUNRISE)) / (24 - (SUNSET - SUNRISE)) * Config.NightTime
	workspace:SetAttribute(ATTRIBUTE, workspace:GetServerTimeNow() - elapsed)
end

-- Seconds since the last sunrise.
local function getElapsed(): number
	local sunrise = workspace:GetAttribute(ATTRIBUTE) :: number?
	if not sunrise then
		return (Config.StartHour - SUNRISE) / (SUNSET - SUNRISE) * Config.DayTime -- the server is about to say it
	end
	return (workspace:GetServerTimeNow() - sunrise) % LENGTH
end

-- The hour, from 0 to 24.
function DayCycle.getClock(): number
	local elapsed = getElapsed()
	if elapsed < Config.DayTime then
		return SUNRISE + elapsed / Config.DayTime * (SUNSET - SUNRISE)
	end
	return (SUNSET + (elapsed - Config.DayTime) / Config.NightTime * (24 - (SUNSET - SUNRISE))) % 24
end

function DayCycle.isNight(): boolean
	return getElapsed() >= Config.DayTime
end

-- Seconds until the day or the night is over.
function DayCycle.getTimeLeft(): number
	local elapsed = getElapsed()
	return if elapsed < Config.DayTime then Config.DayTime - elapsed else LENGTH - elapsed
end

return DayCycle
