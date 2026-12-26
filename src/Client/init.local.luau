--!strict
-- Starts the client systems. Each one lives in its own module below this script.
local BuildMode = require(script.BuildMode)
local CameraController = require(script.CameraController)
local ClickToMove = require(script.ClickToMove)
local FurnitureMotion = require(script.FurnitureMotion)
local HealthBar = require(script.HealthBar)
local RangeCircle = require(script.RangeCircle)
local Shooting = require(script.Shooting)
local UseItems = require(script.UseItems)
local WallCutaway = require(script.WallCutaway)

CameraController.start()
WallCutaway.start()
ClickToMove.start()
UseItems.start()
Shooting.start()
RangeCircle.start()
HealthBar.start()
BuildMode.start()
FurnitureMotion.start() -- needs the house that BuildMode loads
