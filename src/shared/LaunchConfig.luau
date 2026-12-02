-- Every tuning number for the cannon launch and the snowball run.
-- Change values here; no other script needs editing to rebalance.

export type Tier = {
	Name: string,
	Label: string,
	Multiplier: number,
	Color: Color3,
}

local TIERS: { [string]: Tier } = {
	Perfect = { Name = "Perfect", Label = "PERFECT!", Multiplier = 2.0, Color = Color3.fromRGB(70, 220, 110) },
	Great = { Name = "Great", Label = "GREAT!", Multiplier = 1.5, Color = Color3.fromRGB(255, 215, 60) },
	Good = { Name = "Good", Label = "GOOD", Multiplier = 1.25, Color = Color3.fromRGB(255, 145, 50) },
	Ok = { Name = "Ok", Label = "OK", Multiplier = 1.0, Color = Color3.fromRGB(235, 70, 60) },
}

local LaunchConfig = {
	-- Cannon (Workspace model, not synced by Rojo)
	CannonName = "SnowballCannon",
	BarrelName = "SnowballCannon_Barrel",
	MuzzleName = "SnowballCannon_MuzzleSnow", -- child of the barrel, marks the bore end
	LaunchPitchDeg = 30, -- barrel elevation; launch direction follows it
	MuzzleForward = 2.5, -- ball spawns this far past the muzzle snow
	FuseBack = 8.3, -- fuse sits this far back along the barrel from the muzzle...
	FuseUp = 1.45, -- ...and this far above the barrel axis

	-- Trigger and loading
	TriggerRadius = 9, -- walk this close (horizontal) to start
	RetriggerCooldown = 3, -- seconds after a run before the cannon reacts to you again
	StandOffset = Vector3.new(6.5, 0, -4), -- beside the cannon, in cannon space (+X side, -Z behind)
	FuseLeadTime = 0.7, -- fuse burns this long before the ring appears

	-- Quick-time event
	NeedleSpeed = 330, -- degrees per second
	QTETimeout = 6, -- auto-fire with the lowest bonus after this
	-- Ring segments, clockwise from the top (degrees). Anything not listed is Ok.
	QTEZones = {
		{ From = 70, To = 110, Tier = "Good" },
		{ From = 110, To = 140, Tier = "Great" },
		{ From = 140, To = 190, Tier = "Perfect" },
		{ From = 190, To = 220, Tier = "Great" },
		{ From = 220, To = 260, Tier = "Good" },
	},
	Tiers = TIERS,

	-- Flight
	BaseLaunchSpeed = 105, -- studs/s before the QTE multiplier
	FlightGravityScale = 0.55, -- lower gravity in flight = longer, floatier arc
	LandingSpeedKeep = 0.85, -- share of the along-slope speed kept on impact
	MaxFlightTime = 8,

	-- Snowball
	BallStartSize = 6,
	BallColor = Color3.fromRGB(245, 250, 255),
	BallDensity = 0.7,
	BallFriction = 0.6,
	BallElasticity = 0.05,

	-- Rolling
	RollMaxSpeed = 140, -- caps physics speed so runs last long enough to steer
	SteerAcceleration = 110, -- studs/s^2 sideways
	StallSpeed = 3,
	StallTime = 2.5,
	KillY = -60,
	FinishOvershoot = 40, -- run ends this far past the finish arch
	MaxRunTime = 120,
	EndFadeTime = 1.2, -- seconds between the run ending and the respawn

	Sounds = {
		Fuse = "rbxassetid://1843583298",
		Fire = "rbxassetid://138726661215326",
		Impact = "rbxassetid://9119316414",
	},
}

-- Which tier a needle angle (degrees) lands in.
function LaunchConfig.tierForAngle(angle: number): Tier
	local a = angle % 360
	for _, zone in LaunchConfig.QTEZones do
		if a >= zone.From and a < zone.To then
			return TIERS[zone.Tier]
		end
	end
	return TIERS.Ok
end

return LaunchConfig
