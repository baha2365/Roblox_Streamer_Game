--!strict
-- Starts the clock of the day and night cycle (see Shared.DayCycle). From then on
-- the server and all clients count by themselves: Client.DayNight moves the sun,
-- ZombieService lets the zombies sleep and wake up.
-- To jump to another hour while testing, run on the server:
--   require(game.ReplicatedStorage.Shared.DayCycle).setClock(17.5)
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DayCycle = require(ReplicatedStorage.Shared.DayCycle)
local GameConfig = require(ReplicatedStorage.Shared.GameConfig)

DayCycle.setClock(GameConfig.DayNight.StartHour)
