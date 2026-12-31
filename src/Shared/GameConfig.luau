--!strict
-- Every number you may want to tune while playtesting lives here.
export type Weapon = {
	Range: number,
	Damage: number,
	CloseRange: number?,
	CloseDamage: number?,
	FireInterval: number,
	Bullets: number,
	Kick: number,
	Melee: boolean?,
	AimRange: number?,
	Ammo: string?,
	Magazine: number?,
	ReloadTime: number?,
	OneByOne: boolean?,
}
export type ZombieType = {
	Share: number?,
	Speed: number,
	MaxHealth: number,
	HitDamage: number,
	HitInterval: number,
	MoveAnimation: string,
	MoveAnimationSpeed: number,
	IdleAnimation: string,
}
export type Area = {
	Label: string,
	Hint: string,
	MinX: number,
	MaxX: number,
	StationX: number,
	Zombies: { Asleep: number, MaxAlive: number, SpawnInterval: number },
}
export type Packed = {
	Label: string,
	Kind: string,
	Stack: number,
	Cells: number?,
	Place: string?,
	Hint: string,
}
export type Loot = {
	City: number,
	Way: number,
	Rural: number,
	Kinds: { [string]: number },
	Bullets: { number }?,
	Always: string?,
}
export type Item = {
	Label: string,
	Motion: string,
	UseTime: number,
	Fills: string?,
	Amount: number?,
	Health: number?,
	Energy: number?,
	HealthGrowth: number?,
	GrowthTime: number?,
}

return {
	Camera = {
		FieldOfView = 40,

		StartYaw = 25, -- degrees; 0 looks at the house from the road
		StartPitch = 50, -- degrees; 90 looks straight down
		MinPitch = 0, -- 0 looks level, at the horizon
		MaxPitch = 90,

		-- Below LowPitch the camera comes down behind the character, more and more
		-- the flatter it looks. These are for a level view.
		LowPitch = 25,
		LevelZoom = 0.45, -- share of the distance that is left
		LevelFieldOfView = 50,
		LevelLift = 2.5, -- studs the view is raised, to look over the shoulder

		StartDistance = 75, -- studs from the point the camera looks at
		MinDistance = 25,
		MaxDistance = 160,
		ZoomStep = 0.12, -- share of the distance covered by one wheel notch

		PanSpeed = 0.9, -- screens per second, so it feels the same at any zoom
		RotateSpeed = 110, -- degrees per second for Q and E
		MouseSensitivity = 0.3, -- degrees per pixel while holding right mouse
		Smoothing = 14, -- higher is snappier

		-- The camera's focus point can't leave this area (X and Z).
		BoundsMin = Vector2.new(-660, -132),
		BoundsMax = Vector2.new(242, 290), -- the railway is at Z = 160
	},

	-- The places along the railway after the city, under a name for the scripts.
	--   Label, Hint: what the message says when a player gets there
	--   MinX, MaxX: from where to where along the railway
	--   StationX: the middle of the platform
	--   Zombies: like the same names in Zombies below, which are for the city
	-- To make another one, see ServerStorage.RuralBuilder.
	-- How far Greenfield is from the city: 40 studs are one second by train. To move
	-- it, change its three X by the same number, then run TrainBuilder.buildCountry(),
	-- RuralBuilder.build() and SleepSpotBuilder.build("Rural") in Studio.
	Areas = {
		Rural = {
			Label = "Greenfield",
			Hint = "A quiet little village",
			MinX = 8680,
			MaxX = 9320,
			StationX = 8940,
			Zombies = { Asleep = 4, MaxAlive = 2, SpawnInterval = 12 },
		},
	} :: { [string]: Area },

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
		-- Used when there's no way with AgentRadius, such as between a sofa and
		-- its coffee table.
		TightRadius = 1,
	},

	Interactions = {
		MoveTime = 0.4, -- seconds to sit down, lie down or get up
		SlideTime = 0.35, -- seconds to pull a chair up to the desk
		MaxDistance = 12, -- studs from which you can start using an item
	},

	Health = {
		Max = 100, -- how it grows and falls by itself is in Needs
	},

	-- Hunger, thirst and energy go from 100 (full, rested) to 0 (starving). The
	-- times are real seconds for the whole way between 100 and 0.
	Needs = {
		HungerTime = 20 * 60, -- while walking or shooting, and always at 0 energy
		ThirstTime = 10 * 60,
		RestShare = 0.5, -- at rest hunger and thirst fall this much as fast; 1 is no difference
		EnergyWalkTime = 10 * 60, -- energy falls this way while walking
		EnergyStarveTime = 5 * 60, -- and this way at 0 hunger or thirst, even at rest
		EnergyRestTime = 5 * 60, -- from 0 back to 100 while standing, sitting or lying
		RestMinimum = 5, -- hunger and thirst must both be this high for energy to grow
		HealthTime = 10 * 60, -- health falls at 0 energy with 0 hunger or thirst
		HealthGrowTime = 10 * 60, -- from 0 to full health, so 10% takes a minute
		HealthGrowMinimum = 5, -- energy, hunger and thirst must all be above this for it
		TiredWalkSpeed = 8, -- studs per second at 0 energy; 14 is normal, zombies walk at 7
		TiredUntil = 5, -- energy at which the character walks normally again
	},

	-- One day and one night. The clock runs from 6:00 to 18:00 by day, and from
	-- 18:00 to 6:00 by night, so each may take as long as you like.
	DayNight = {
		DayTime = 5 * 60, -- seconds from sunrise to sunset; all zombies sleep
		NightTime = 4 * 60, -- seconds from sunset to sunrise; all zombies are awake
		StartHour = 8, -- what the clock shows when a server starts
		WarningTime = 30, -- seconds before the night when a message says so
	},

	Zombies = {
		-- By day they sleep, standing: this many around the players, and this part
		-- of them inside buildings. In the evening all of them wake up and attack.
		Asleep = 8,
		AsleepInside = 0.3,
		ShootAsleep = true, -- false: weapons leave sleeping zombies alone
		SleeperReturnTime = 30, -- seconds before one that was killed by day is replaced
		WakeTime = 15, -- seconds within which all of them wake up or fall asleep

		-- At night new ones keep coming:
		MaxAlive = 4, -- no new zombie comes while this many are around
		FirstSpawnDelay = 5, -- seconds before the first zombie
		SpawnInterval = 6, -- seconds between zombies
		-- They come from the parts in Workspace.ZombieSpawns, but never from one
		-- that is closer than this to a player.
		MinSpawnDistance = 40,
		-- And from one within this, if there is any, so they don't have to walk
		-- through the whole city first.
		MaxSpawnDistance = 110,
		StopDistance = 4, -- studs from the character where a zombie stops

		-- One entry per kind of zombie, under the name of its model in
		-- ServerStorage.Zombies.
		--   Share: the part of all zombies that are this kind: 0.3 is 1 of 4 on the
		--     map, and 3 of 10 new ones. The kind without a Share fills the rest
		--   Speed: studs per second; the character walks at 14
		--   MaxHealth: each weapon's Damage below is taken from this
		--   HitDamage: health the character loses with each hit
		--   HitInterval: seconds between two hits of the same zombie
		--   MoveAnimation, IdleAnimation: names in Animations below
		--   MoveAnimationSpeed: how fast the legs move; change it with Speed
		Types = {
			Zombie = {
				Speed = 7,
				MaxHealth = 50,
				HitDamage = 10,
				HitInterval = 1.5,
				MoveAnimation = "ZombieWalk",
				MoveAnimationSpeed = 0.55,
				IdleAnimation = "ZombieIdle",
			},
			Aggressive = {
				Share = 0.3,
				Speed = 24, -- runs twice as fast as the character
				MaxHealth = 100,
				HitDamage = 10,
				HitInterval = 1.5,
				MoveAnimation = "AggressiveRun",
				MoveAnimationSpeed = 1.1,
				IdleAnimation = "AggressiveIdle",
			},
		} :: { [string]: ZombieType },
	},

	-- The dog of every player. It walks where its owner walked, so it uses doors
	-- and stairs. It isn't solid: it never blocks the character or a zombie.
	Dog = {
		Breed = "GermanShepherd", -- the model in ServerStorage.Dogs
		WalkSpeed = 6, -- studs per second, for short ways
		RunSpeed = 18, -- the most it can run; the character walks at 14
		FollowDistance = 8, -- it starts to follow when the owner is this far away
		StopDistance = 5, -- and stops this far from the owner
		AsideDistance = 2.5, -- it steps aside when the owner walks this close to it
		SitTime = 8, -- seconds the owner stands still before the dog sits down
		LieTime = 25, -- and before it lies down
		AlertDistance = 30, -- with a zombie this close it stays on its feet
		LostDistance = 60, -- farther away than this, it appears beside the owner
		LostTime = 4, -- and also after this many seconds without a way to the owner
	},

	-- The train. All distances are studs, all speeds studs per second.
	Train = {
		FullSpeed = 40, -- the character walks at 14, the fast zombie runs at 24
		SlowSpeed = 15,
		BackSpeed = 15,
		Acceleration = 5, -- speed it wins each second
		Brake = 9, -- speed it loses each second when the driver stops it
		Coast = 4, -- and when the fire is out
		-- Fuel is counted in studs the train can still drive.
		FuelMax = 3600,
		StartFuel = 1500,
		CoalDistance = 1200, -- how far one load of coal takes the train
		WoodDistance = 600, -- and one load of wood
		LowFuel = 500, -- below this, a warning is shown
		-- How many loads of each the tender holds. One wood from the backpack is one
		-- load. The coal is filled up again whenever the train stands at the station in
		-- the city; more wood comes only from trees.
		Loads = 14,
		StartWood = 3, -- loads of wood that are there when a server starts
		DoorTime = 0.35, -- seconds a door takes to open or close
		HitSpeed = 12, -- a zombie on the track dies when the train is this fast
		-- With nobody alive on board or near for this many seconds, the train goes
		-- back to the station, so nobody has to walk after it.
		ReturnTime = 20,
		ReturnDistance = 200,
	},

	-- The beginning of the game: the player looks for other survivors, frees the
	-- mechanic, brings him to the train and waits until he has repaired it. The scripts
	-- are Server.StoryService and Client.Story.
	Story = {
		RepairTime = 10 * 60, -- seconds until the train can drive
		PieceTime = 0.9, -- seconds to clear away one piece of what blocks his door
		HearDistance = 130, -- studs from which the player hears him shout
		HintTime = 75, -- seconds after which he is heard from anywhere
		-- How he walks behind the nearest player until they are at the train.
		Speed = 15, -- studs per second; the character walks at 14
		FollowDistance = 9, -- he starts to walk when the player is this far away
		StopDistance = 6, -- and stops this close
		LostDistance = 60, -- he stays where he is when nobody is this near
		TrainDistance = 30, -- this close to the train he gets on by himself
		Mechanic = "Gus",
		CityEntrance = Vector3.new(-236, 0, 50), -- where the road from the airport ends

		-- What the player should do, at the top of the screen. {time} is what is left of
		-- the repair.
		Goals = {
			City = "Follow the road to the city",
			Search = "Look for other survivors",
			Follow = "Bring Gus to the train station",
			Repair = "Gus is repairing the train: {time}",
			Ready = "Drive the train to Greenfield",
		} :: { [string]: string },

		-- What they say: who, and the words. "You" is the player's own character.
		Talks = {
			Start = {
				{ "You", "It is morning. The airport is empty, and the pistol has no bullets left." },
				{ "You", "My wife and my daughter got away. I will find them, I promise." },
				{ "You", "I can't do this alone. The city is close, just down the road." },
			},
			City = {
				{ "You", "The whole city is full of them. But I can't be the only one left." },
				{ "You", "They sleep by day. I should look for other people while it is light." },
			},
			Hint = {
				{ "You", "Wait. Was that somebody shouting?" },
			},
			Shelter = {
				{ "You", "An old train. The doors still close, so I'd be safe in here at night." },
			},
			Found = {
				{ "Gus", "You're alive! A real person! Please, get me out of here!" },
				{ "Gus", "The ceiling came down in front of the door. I can't move it from this side." },
			},
			Saved = {
				{ "Gus", "Thank you, friend. You saved my life. I'm Gus." },
				{ "You", "We can't stay in this city, Gus. Every night there are more of them." },
				{ "Gus", "I'm a train mechanic. There is an old steam train at the station." },
				{ "Gus", "She is broken, but I can repair her. Then we ride out of here." },
				{ "You", "Where to?" },
				{ "Gus", "Greenfield, a little village far away from here. It must be safe there." },
				{ "You", "Then let's go. Stay close to me." },
			},
			Repair = {
				{ "Gus", "There she is! Give me ten minutes, and she will run again." },
				{ "Gus", "I'll lock myself in this wagon. They can't get in here, so come in if you need to." },
				{ "You", "Good. I'll look for food and wood for the trip." },
			},
			Half = {
				{ "Gus", "Halfway done! Put some wood in the wagon behind the engine if you find any." },
			},
			Ready = {
				{ "Gus", "She's running! Come to the engine and take us to Greenfield!" },
				{ "You", "No more zombies. I can't wait to see that village." },
			},
			Arrive = {
				{ "Gus", "Greenfield! We made it! I'll look after the train." },
				{ "You", "It is so quiet here. I'll look around." },
			},
			Discover = {
				{ "You", "Oh no. They are here too." },
			},
		} :: { [string]: { { string } } },
	},

	-- The weapons every character starts with. The first one is in the hand.
	-- Everything else has to be found, see Loot. To let the player keep the pistol of
	-- the opening cutscene, add "Pistol" here, and PistolBullets below.
	StartingWeapons = { "Knife" },

	-- How long the character needs to take a weapon out of the backpack and to put it
	-- back, in seconds. It can't shoot meanwhile. Switching is all three together.
	WeaponMotion = {
		ReachTime = 0.2, -- the hand goes to the weapon
		PullTime = 0.25, -- the weapon comes to the front
		PutTime = 0.25, -- the weapon goes to its place
	},

	-- The bullets every character starts with, such as { PistolBullets = 100 }
	StartingBullets = {} :: { [string]: number },

	-- Reloading a gun with OneByOne, in seconds: before the first bullet and after the
	-- last one. Each bullet takes the ReloadTime of the gun.
	Reloading = {
		OneByOneStart = 0.25,
		OneByOneEnd = 0.45, -- the pump
	},

	-- One entry per weapon, under the name of its Tool in ServerStorage.Weapons.
	--   Range: studs from which the character shoots; also the white circle
	--   Damage: health a zombie loses with each shot
	--   CloseRange, CloseDamage: from this many studs and closer, a shot takes
	--     CloseDamage instead; leave them out for the same damage everywhere
	--   FireInterval: seconds between shots; lower is faster
	--   Bullets: bullets you see in one shot (only for looks, not more damage)
	--   Kick: degrees the arm jumps up with a shot
	--   Melee: true for a weapon that hits by hand: no bullets, no white circle
	--   AimRange: a melee weapon turns to a zombie from this many studs, so the
	--     first hit comes as soon as the zombie is within Range
	--   Ammo: its bullets, under their name in Backpack.Items. Two guns can have the
	--     same ones
	--   Magazine: shots before it must be reloaded
	--   ReloadTime: seconds to reload it; with OneByOne, seconds for each bullet
	--   OneByOne: true for a gun that is loaded bullet by bullet, not by magazine
	Weapons = {
		Pistol = {
			Range = 24,
			Damage = 10,
			FireInterval = 0.6,
			Bullets = 1,
			Kick = 18,
			Ammo = "PistolBullets",
			Magazine = 12,
			ReloadTime = 1.4,
		},
		AK47 = {
			Range = 35,
			Damage = 5,
			FireInterval = 0.15,
			Bullets = 1,
			Kick = 5,
			Ammo = "RifleBullets",
			Magazine = 30,
			ReloadTime = 1.8,
		},
		Shotgun = {
			Range = 30,
			Damage = 10,
			CloseRange = 20,
			CloseDamage = 20,
			FireInterval = 1.1,
			Bullets = 3,
			Kick = 24,
			Ammo = "ShotgunShells",
			Magazine = 6,
			ReloadTime = 0.45,
			OneByOne = true,
		},
		Knife = {
			Range = 6,
			Damage = 5, -- 10 hits for a zombie with 50 health
			FireInterval = 0.5,
			Bullets = 0,
			Kick = 0,
			Melee = true,
			AimRange = 12,
		},
		Axe = { -- also cuts down trees, see Trees
			Range = 7,
			Damage = 15, -- 4 hits for a zombie with 50 health
			FireInterval = 1.2,
			Bullets = 0,
			Kick = 0,
			Melee = true,
			AimRange = 12,
		},
	} :: { [string]: Weapon },

	-- Trees can be cut down with the axe. Their wood goes on top of the backpack, and
	-- from there into the tender of the train.
	Trees = {
		ChopTime = 6, -- seconds for one tree, big or small
		Swings = 6, -- strokes of the axe in this time
		-- How many woods a tree gives: the first line whose height (studs) it reaches
		Woods = {
			{ Height = 15, Woods = 3 },
			{ Height = 12, Woods = 2 },
			{ Height = 0, Woods = 1 },
		},
		RegrowTime = 9 * 60, -- seconds until it stands there again; one day and one night
		GroundTime = 10 * 60, -- seconds until wood that nobody takes is gone
		GatherTime = 0.8, -- seconds to put one wood on the backpack
		StoreTime = 0.9, -- and to throw one from there into the tender
	},

	-- A character that stands still backs away from zombies that come too close,
	-- and walks back to its place when they are dead.
	BackAway = {
		Speed = 5, -- studs per second; keep it below the Speed of every zombie
		StartDistance = 12, -- a zombie this close makes the character back away
		GetUpDistance = 20, -- and this close, get up from furniture, which takes a moment
		GetUpTime = 1.3, -- or this many seconds before a fast zombie arrives, up to 40 studs
		SafeDistance = 15, -- and no zombie closer than this lets it stop
		ReturnDelay = 0.5, -- seconds without zombies before it walks back
	},

	Shooting = {
		AimTime = 0.4, -- seconds to turn to a new zombie before the first shot
	},

	-- The food, drinks and medicines every character starts with
	StartingItems = {} :: { string },
	-- How many of them, and of the StartingGear below. One of each that isn't here.
	StartingCounts = {} :: { [string]: number },

	-- Things that lie around in the whole map. Server.LootService hides them in
	-- different places in every game; ServerStorage.LootSpotBuilder found the places.
	Loot = {
		TakeTime = 1.1, -- seconds to take one thing and put it in the backpack
		PictureDistance = 9, -- studs from which the picture is on the screen
		OutlineDistance = 90, -- and from which the white outline is there
		Pictures = 5, -- at the same time
		-- Every morning, what was taken is replaced in other places, never this close
		-- (studs) to a player.
		RestockDistance = 60,
		PerPlayer = 0.25, -- for each player after the first, this share more of everything
		DropTime = 10 * 60, -- seconds the things of a dead character stay where it died

		-- City, Way (between the city and the village), Rural: how many there are for one
		--   player
		-- Kinds: in what sort of places, a higher number is more often. The sorts are
		--   Kitchen, Shop, Medical, Office, Home, Guard (police and bank), Storage, Farm,
		--   Camp (tents, ruins and empty houses on the way) and Outside
		-- Bullets: at least and at most this many together
		-- Always: one of the City ones is always in this building
		Items = {
			CannedFood = {
				City = 14,
				Way = 6,
				Rural = 10,
				Kinds = { Kitchen = 6, Shop = 6, Camp = 4, Home = 1, Storage = 1, Farm = 1 },
			},
			WaterBottle = {
				City = 16,
				Way = 7,
				Rural = 11,
				Kinds = { Kitchen = 6, Shop = 6, Camp = 4, Home = 1, Office = 1, Farm = 1, Outside = 1 },
			},
			Gauze = {
				City = 8,
				Way = 2,
				Rural = 4,
				Kinds = { Medical = 9, Home = 1, Shop = 1, Camp = 1, Guard = 1 },
			},
			Ethanol = { City = 6, Way = 1, Rural = 3, Kinds = { Medical = 9, Shop = 1, Home = 1, Camp = 1 } },
			Vitamins = { City = 6, Way = 1, Rural = 3, Kinds = { Medical = 6, Home = 2, Shop = 2, Camp = 1 } },
			Flashlight = {
				City = 4,
				Way = 1,
				Rural = 2,
				Kinds = { Storage = 4, Guard = 3, Home = 2, Camp = 2, Office = 1 },
			},
			Battery = {
				City = 8,
				Way = 2,
				Rural = 4,
				Kinds = { Storage = 3, Shop = 3, Office = 2, Home = 2, Guard = 1, Camp = 1 },
			},
			Pistol = {
				City = 5,
				Way = 1,
				Rural = 2,
				Kinds = { Guard = 7, Home = 2, Camp = 2, Office = 1 },
				Always = "Police",
			},
			AK47 = { City = 2, Way = 1, Rural = 1, Kinds = { Guard = 8, Camp = 2, Storage = 1 } },
			Shotgun = { City = 3, Way = 1, Rural = 2, Kinds = { Guard = 5, Farm = 4, Camp = 3, Home = 1 } },
			Axe = { City = 3, Way = 1, Rural = 3, Kinds = { Storage = 6, Farm = 5, Camp = 3 }, Always = "Warehouse" },
			PistolBullets = {
				City = 10,
				Way = 2,
				Rural = 4,
				Kinds = { Guard = 7, Home = 2, Camp = 2, Storage = 1, Office = 1 },
				Bullets = { 15, 40 },
				Always = "Police",
			},
			RifleBullets = {
				City = 6,
				Way = 2,
				Rural = 3,
				Kinds = { Guard = 8, Camp = 2, Storage = 2 },
				Bullets = { 30, 60 },
			},
			ShotgunShells = {
				City = 6,
				Way = 2,
				Rural = 4,
				Kinds = { Guard = 5, Farm = 4, Camp = 3, Storage = 1, Home = 1 },
				Bullets = { 6, 16 },
			},
		} :: { [string]: Loot },
	},

	-- The backpack that every character wears. It has Cells cells, named "Cell1",
	-- "Cell2" and so on, and these four spaces around them. The Quick cells, "Quick1"
	-- and so on, are at the bottom of the screen and belong to the keys 1 to 5. A cell
	-- holds anything except wood; a space holds only its own kind of things.
	Backpack = {
		Cells = 12,
		Columns = 3,
		Quick = 5,
		Spaces = {
			Top = { Label = "Wood", Kind = "Wood" },
			Left = { Label = "Long gun", Kind = "LongGun" },
			Right = { Label = "Long gun", Kind = "LongGun" },
			Bottom = { Label = "Axe or knife", Kind = "ColdWeapon" },
		} :: { [string]: { Label: string, Kind: string } },

		-- What can be in the backpack, under the name of its Tool.
		--   Stack: how many of them fit in one cell or space
		--   Cells: how many cells a big one covers in the backpack, in a row or a
		--     column; 1 without it. In a space or a quick cell it always covers one
		--   Place: where a new one goes if there is room; otherwise it goes to the
		--     first place that takes it
		--   Hint: what the backpack screen says about it
		Items = {
			Pistol = { Label = "Pistol", Kind = "Gun", Stack = 1, Cells = 2, Place = "Quick1", Hint = "Short range. Shoots by itself." },
			AK47 = { Label = "AK47", Kind = "LongGun", Stack = 1, Cells = 3, Place = "Quick2", Hint = "Long range and very fast." },
			Shotgun = { Label = "Shotgun", Kind = "LongGun", Stack = 1, Cells = 3, Place = "Quick3", Hint = "Slow, but strong up close." },
			Knife = { Label = "Knife", Kind = "ColdWeapon", Stack = 1, Cells = 2, Place = "Cell7", Hint = "For zombies that come very close." },
			Axe = { Label = "Axe", Kind = "ColdWeapon", Stack = 1, Cells = 3, Place = "Bottom", Hint = "Cuts down trees: click one. Also hits zombies." },
			Wood = { Label = "Wood", Kind = "Wood", Stack = 3, Place = "Top", Hint = "Good dry firewood." },
			CannedFood = { Label = "Canned food", Kind = "Food", Stack = 3, Place = "Quick4", Hint = "Takes away hunger." },
			WaterBottle = { Label = "Water", Kind = "Food", Stack = 3, Place = "Quick5", Hint = "Takes away thirst." },
			Gauze = { Label = "Gauze", Kind = "Medicine", Stack = 3, Place = "Cell1", Hint = "A bandage for wounds." },
			Ethanol = { Label = "Ethanol", Kind = "Medicine", Stack = 3, Place = "Cell2", Hint = "Cleans wounds." },
			Vitamins = {
				Label = "Vitamins",
				Kind = "Medicine",
				Stack = 3,
				Place = "Cell3",
				Hint = "Full energy, and health grows faster for a while.",
			},
			Flashlight = { Label = "Flashlight", Kind = "Gear", Stack = 1, Place = "Cell4", Hint = "Lights the way at night." },
			Battery = { Label = "Battery", Kind = "Gear", Stack = 3, Place = "Cell5", Hint = "Power for the flashlight." },
			-- All bullets in one cell are one Tool. Their number is in its "Count"
			-- attribute.
			PistolBullets = { Label = "Pistol bullets", Kind = "Bullets", Stack = 200, Place = "Cell10", Hint = "For the pistol." },
			RifleBullets = { Label = "AK47 bullets", Kind = "Bullets", Stack = 200, Place = "Cell11", Hint = "For the AK47." },
			ShotgunShells = { Label = "Shotgun shells", Kind = "Bullets", Stack = 200, Place = "Cell12", Hint = "For the shotgun." },
		} :: { [string]: Packed },
	},

	-- Above this much hunger or thirst the character refuses to eat or drink.
	FullEnough = 99,

	-- One entry per item, under the name of its Tool in ServerStorage.Items.
	--   Label: the name on the button
	--   Motion: how the character uses it: Eat or Drink (see Client.EatDrink), Wrap,
	--     Pour or Pills (see Client.MedicineMotions)
	--   UseTime: seconds it takes
	--   Fills: what it is good for, Hunger or Thirst
	--   Amount: how much of that a full one gives. The character takes only what
	--     it needs, the rest stays inside, and an empty one is gone
	-- Medicines have some of these instead. They are gone after one use:
	--   Health: how much health it adds, up to full health
	--   Energy: how much energy it adds, up to 100
	--   HealthGrowth, GrowthTime: health grows by itself this many times as fast
	--     (see Needs.HealthGrowTime) for this many seconds
	Items = {
		CannedFood = {
			Label = "Canned food",
			Motion = "Eat",
			UseTime = 5,
			Fills = "Hunger",
			Amount = 50,
		},
		WaterBottle = {
			Label = "Water",
			Motion = "Drink",
			UseTime = 5,
			Fills = "Thirst",
			Amount = 50,
		},
		Gauze = {
			Label = "Gauze",
			Motion = "Wrap",
			UseTime = 5,
			Health = 40,
		},
		Ethanol = {
			Label = "Ethanol",
			Motion = "Pour",
			UseTime = 4,
			Health = 30,
		},
		Vitamins = {
			Label = "Vitamins",
			Motion = "Pills",
			UseTime = 5,
			Energy = 100,
			HealthGrowth = 2,
			GrowthTime = 2 * 60,
		},
	} :: { [string]: Item },

	-- What every character also has from the start, under the names of the Tools in
	-- ServerStorage.Items.
	StartingGear = {} :: { string },

	-- The flashlight, which only uses its battery while it shines.
	Flashlight = {
		BatteryTime = 10 * 60, -- real seconds from 100% to 0%
		SwitchTime = 3, -- seconds to put another battery in
		LowCharge = 20, -- percent at which a warning is shown
		FlickerCharge = 4, -- and at which the light begins to flicker
		Range = 60, -- studs; Roblox allows no more than 60
		Angle = 60, -- degrees, how wide the light is
		Brightness = 6,
		Tilt = 12, -- degrees it points down, so the ground ahead is lit
		Color = Color3.fromRGB(255, 241, 214),
	},

	-- To use your own animation, publish it and put its id here. The originals
	-- are in ServerStorage.AnimationSources.
	Animations = {
		Sit = "rbxassetid://94613268776174",
		Lie = "rbxassetid://87108286177052",
		Type = "rbxassetid://118036719920657",
		SurvivorIdle = "rbxassetid://507766388", -- made by Roblox
		SurvivorRun = "rbxassetid://913376220", -- made by Roblox
		SurvivorWave = "rbxassetid://507770239", -- made by Roblox
		DogIdle = "rbxassetid://75703650160932",
		DogWalk = "rbxassetid://78757889105512", -- made for 6 studs per second
		DogRun = "rbxassetid://117113449717893", -- made for 16 studs per second
		DogSit = "rbxassetid://72620076015613",
		DogLie = "rbxassetid://110224100500775",
		ZombieWalk = "rbxassetid://616168032", -- made by Roblox
		ZombieIdle = "rbxassetid://616158929", -- made by Roblox
		ZombieHit = "rbxassetid://522635514", -- made by Roblox
		AggressiveRun = "rbxassetid://1083216690", -- made by Roblox
		AggressiveIdle = "rbxassetid://1083195517", -- made by Roblox
	},
}
