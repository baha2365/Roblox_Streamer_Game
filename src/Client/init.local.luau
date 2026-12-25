--!strict
-- Starts the client systems. Each one lives in its own module below this script.
local BuildMode = require(script.BuildMode)
local CameraController = require(script.CameraController)
local ClickToMove = require(script.ClickToMove)
local WallCutaway = require(script.WallCutaway)

CameraController.start()
WallCutaway.start()
ClickToMove.start()
BuildMode.start()
