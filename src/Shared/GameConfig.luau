--!strict
-- Every number you may want to tune while playtesting lives here.
return {
	Camera = {
		FieldOfView = 40,

		StartYaw = 25, -- degrees; 0 looks at the house from the road
		StartPitch = 50, -- degrees; 90 looks straight down
		MinPitch = 25,
		MaxPitch = 80,

		StartDistance = 75, -- studs from the point the camera looks at
		MinDistance = 25,
		MaxDistance = 160,
		ZoomStep = 0.12, -- share of the distance covered by one wheel notch

		PanSpeed = 0.9, -- screens per second, so it feels the same at any zoom
		RotateSpeed = 110, -- degrees per second for Q and E
		MouseSensitivity = 0.3, -- degrees per pixel while holding right mouse
		Smoothing = 14, -- higher is snappier

		-- The camera's focus point can't leave this area (X and Z).
		BoundsMin = Vector2.new(-60, -45),
		BoundsMax = Vector2.new(60, 60),
	},

	Movement = {
		AgentRadius = 2,
		AgentHeight = 5,
		ArriveDistance = 0.6, -- studs from the final point
		CornerDistance = 1.2, -- studs from a corner before turning to the next one
		StuckTime = 1, -- seconds without progress before finding a new path
		MaxRetries = 2,
		-- When you click something you can't stand on (a sofa, a wall), these
		-- rings around the click are searched for a reachable spot.
		SearchRadii = { 2, 4, 6 },
		SearchDirections = 8,
	},
}
