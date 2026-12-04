-- Every tuning number for the cannon launch and the snowball run.
-- Change values here; no other script needs editing to rebalance.

export type Tier = {
	Name: string,
	Label: string,
	Color: Color3,
}

local TIERS: { [string]: Tier } = {
	Perfect = { Name = "Perfect", Label = "PERFECT!", Color = Color3.fromRGB(70, 220, 110) },
	Great = { Name = "Great", Label = "GREAT!", Color = Color3.fromRGB(255, 215, 60) },
	Good = { Name = "Good", Label = "GOOD", Color = Color3.fromRGB(255, 145, 50) },
	Ok = { Name = "Ok", Label = "OK", Color = Color3.fromRGB(235, 70, 60) },
}

local LaunchConfig = {
	-- Cannon (Workspace model, not synced by Rojo). The first of these found in Workspace is used.
	-- Its parts are named "<CannonName>_Barrel", "_Axle", and "_MuzzleSnow" (a child of the barrel at the bore end).
	CannonNames = { "SnowballCannon", "GiantSnowballCannon" },
	-- Per-cannon overrides of any top-level number below (a bigger cannon needs a bigger trigger and stand-off).
	CannonProfiles = {
		GiantSnowballCannon = {
			TriggerRadius = 17,
			StandOffset = Vector3.new(15, 0, -6),
			RecoilKick = 3,
		},
	} :: { [string]: { [string]: any } },
	LaunchPitchDeg = 30, -- barrel elevation at rest; launch direction follows it
	MuzzleForward = 2.5, -- ball spawns this far past the muzzle snow
	FuseBack = 8.3, -- fuse sits this far back along the barrel from the muzzle...
	FuseUp = 1.45, -- ...and this far above the barrel axis

	-- Trigger and loading
	TriggerRadius = 9, -- walk this close (horizontal) to start
	RetriggerCooldown = 3, -- seconds after a run before the cannon reacts to you again
	StandOffset = Vector3.new(6.5, 0, -4), -- beside the cannon, in cannon space (+X side, -Z behind)
	FuseLeadTime = 0.7, -- fuse burns this long before the ring appears
	FuseRushTime = 0.15, -- on fire, the unburnt rest of a CannonFuse burns down this fast
	FuseRegrowDelay = 2.5, -- seconds after firing before the fuse regrows for the next shot
	RecoilKick = 2.2, -- studs the cannon slides back when it fires
	RecoilPitchDeg = 6, -- and how far the muzzle jumps up

	-- Aiming, before the fuse is lit. Offsets from the barrel's rest pose, in degrees.
	-- The server clamps whatever the client reports to these ranges.
	Aim = {
		-- Straight ahead at rest is always a good shot. Left/right turns; tilt (prototype) shortens or lengthens the shot.
		YawRange = 12, -- the most any cannon turns left or right when level; each cannon is also limited by the slope
		YawRangeTilted = 24, -- ...widening to this at full downward tilt (shorter shots can turn further, still fitted to the slope)
		EdgeMargin = 24, -- even a Perfect shot lands at least this far (plus the ball's radius) inside the walls
		SoftStop = 3, -- degrees before a turn limit where turning slows down, so the stop feels soft
		-- PROTOTYPE (2026-12-03): tilt back on, down only, so players can drop a shot short onto a nearer target.
		-- Set both to 0 for left/right-only aiming (the previous default).
		PitchMin = -14, -- lower the barrel this far...
		PitchMax = 0, -- ...or raise it this far (rest elevation is LaunchPitchDeg)
		-- Launch speed at full downward tilt (straight = 1). On this downhill slope the angle alone barely changes
		-- the distance (-14 deg only shortens a shot ~10 studs), so tilting down also eases off the power. At 0.6 a full
		-- tilt lands about half as far: the ring moves smoothly from the far landing to a near one.
		TiltPower = 0.6,
		YawSpeed = 16, -- degrees per second with a key held / stick fully over
		PitchSpeed = 12,
		DragSensitivity = 0.1, -- degrees per pixel when dragging with the mouse or a finger
		InputSmoothing = 10, -- higher = held keys reach full speed sooner (lower = finer taps)
		PoseSmoothing = 14, -- higher = the barrel catches up with the aim sooner
		Timeout = 10, -- seconds to aim before the fuse lights on its own (straight, if the player didn't turn)
		SendRate = 10, -- aim updates per second sent to the server, so others see your cannon turn
	},

	-- Quick-time event
	NeedleSpeed = 330, -- degrees per second
	QTETimeout = 6, -- auto-fire with the lowest bonus after this
	QTEMaxDriftDeg = 25, -- the server accepts the player's needle angle only this close to its own timing estimate
	-- Ring segments, clockwise from the top (degrees). Anything not listed is Ok. The tiers only name and colour
	-- the result (OK / GOOD / GREAT / PERFECT); the bonus itself is smooth, see QTEBonus.
	QTEZones = {
		{ From = 70, To = 110, Tier = "Good" },
		{ From = 110, To = 140, Tier = "Great" },
		{ From = 140, To = 190, Tier = "Perfect" },
		{ From = 190, To = 220, Tier = "Great" },
		{ From = 220, To = 260, Tier = "Good" },
	},
	-- The bonus grows the closer the needle stops to the centre of the green zone, in small steps:
	-- full bonus within FullWithin degrees of Center, falling evenly to none at ZeroAt degrees away.
	QTEBonus = {
		Center = 165, -- middle of the Perfect zone
		FullWithin = 6, -- x2 window. With rounding to the nearest 0.1, x2 shows within about 10 deg each side (was 14 -> 18 deg,
		-- which made x2 easier to hit than any other multiplier; 2026-12-04)
		ZeroAt = 95, -- the outer edges of the Good zones
		Steps = 10, -- 10 steps: x1.0 to x2.0 in 0.1 steps (was 20 steps of 1%)
		MaxMultiplier = 2, -- launch speed at the full bonus: x2 (was 1.2)
	},
	-- The needle slows down as it passes the green centre, so the +20% window is easier to react to. It runs at
	-- SpeedScale of NeedleSpeed within HalfWidth degrees of QTEBonus.Center, easing back to full speed over the
	-- next Ease degrees. Server and client both place the needle with LaunchConfig.needleAngle, so they agree.
	QTESlow = {
		HalfWidth = 20, -- 145 to 185 degrees
		Ease = 8,
		SpeedScale = 0.7, -- about 230 degrees per second (was 0.6)
	},
	Tiers = TIERS,
	-- How much the launch reacts to the multiplier, so a better press feels better.
	BonusFeel = {
		TickVolume = 0.25, -- soft tick each time the multiplier steps up; its pitch rises with the multiplier
		BlastAtMin = 0.75, -- camera shake, kick and FOV punch on fire: this much at x1...
		BlastAtMax = 1.35, -- ...and this much at x2
		PerfectFlash = 0.35, -- white screen flash on a x2 press (0 = off); fades in about 0.2 s
	},

	-- Flight
	BaseLaunchSpeed = 105, -- studs/s before the QTE multiplier
	FlightGravityScale = 0.55, -- lower gravity in flight = longer, floatier arc
	LandingSpeedKeep = 0.85, -- share of the along-slope speed kept on impact
	MaxFlightTime = 8,

	-- Snowball
	BallStartSize = 6,
	BallColor = Color3.fromRGB(245, 250, 255),
	-- Visual mesh welded onto the (then invisible) physics ball: a MeshPart template at ReplicatedStorage.Assets.<name>.
	-- If it's missing, the plain white ball shows instead.
	BallMeshName = "LeadSnowball",
	BallDensity = 0.7,
	BallFriction = 0.6,
	BallElasticity = 0.05,

	-- Faint black outline around the snowball (a Highlight, outline only) from the launch until the run ends,
	-- so the player can always pick out their ball without it pulling focus
	BallOutline = {
		Enabled = true,
		Color = Color3.fromRGB(0, 0, 0),
		Transparency = 0.6, -- 0 = solid black, 1 = gone
	},

	-- Smooth drawing of your own ball (client/SmoothBall.luau and the flight step in LaunchController)
	SmoothBall = {
		ClockPull = 8, -- the flight clock runs on frame time and leans toward server time at this rate (per second)
		Pull = 12, -- while rolling, how fast the drawn ball leans toward the physics ball (per second)
		SnapDistance = 12, -- further apart than this (a reset or teleport) and it jumps instead of gliding
		MaxLandingGap = 0.6, -- seconds it keeps rolling the ball on by itself while the server hands it to physics
	},

	-- Wind rings in flight (client/WindRings.luau; meshes in ReplicatedStorage.Assets.VFX.WindRing).
	-- The effect runs on its own clock: Rate x the ball's current speed share. Lives and gaps are in that clock.
	WindRings = {
		RateAtMin = 0.85, -- playback speed at a plain x1 shot...
		RateAtMax = 1.6, -- ...and at the strongest x2 shot
		MinSpeedShare = 0.55, -- never slower than this share of the launch rate (top of a high arc)
		Color = Color3.fromRGB(205, 230, 255),
		Opacity = 0.5, -- transparency of a ring at its most visible (it fades in and out)
		Carry = 0.75, -- share of the ball's velocity the rings keep, so they slide back off it gently
		SwirlEvery = 0.3, -- a swirl ring (WindCircle) this often (was 0.14: ~4 overlapped and read as a tunnel)
		SwirlLife = 0.55,
		SwirlFrom = 1.25, -- ring width in ball diameters: spawn...
		SwirlTo = 2.6, -- ...and at the end of its life
		SwirlSpin = 9, -- radians per effect second around the flight direction
		PulseEvery = 0.9, -- a clean pulse ring (WindRing2) this often (was 0.6)
		PulseLife = 0.4,
		PulseTo = 2.6,
		BurstSize = 3, -- the two muzzle rings
		-- Air cone (ChunkyWind) at the ball's nose: off since 2026-12-03, the user found it bulky and static
		ConeEnabled = false,
		ConeWidth = 1.5, -- air cone width in ball diameters
		ConeAhead = 0.55, -- how far in front of the ball's centre it sits, in diameters (narrow end forward)
		ConeSpin = 5,
		ConeOpacity = 0.72, -- transparency at full strength (kept faint so the ball always reads through it)
		FadeTime = 0.2, -- cone fade after landing (real seconds)
		-- Simple ribbon trail behind the ball in flight
		Trail = {
			Enabled = true,
			Width = 0.7, -- in ball diameters, tapering to nothing at the tail
			Lifetime = 0.35, -- seconds each bit of trail lasts (faster shots = longer trail)
			Transparency = 0.45, -- at the ball, fading to invisible at the tail
			LightEmission = 0.2,
			Color = Color3.fromRGB(255, 255, 255),
		},
	},

	-- Rolling
	Downhill = Vector3.new(0, 0, 1), -- the slope runs along +Z; the chase cam faces this way once the ball lands
	RollMaxSpeed = 140, -- caps physics speed so runs last long enough to steer
	-- On the ground the spin follows the movement direction (no spiralling when switching A/D).
	SpinMatchRate = 18, -- how fast the spin catches up (1/s); ~0.1 s to turn with a direction change
	SpinGroundCheck = 1.5, -- studs below the ball that still count as "on the ground"
	-- Steering sets a target sideways speed and eases the ball toward it, instead of pushing slowly against
	-- its momentum, so it answers quickly and stops drifting when you let go. Downhill speed and the ball's
	-- mass are untouched, so hits keep their weight.
	SteerSpeed = 34, -- sideways studs/s at full input on a slow ball...
	SteerSpeedPerForward = 0.25, -- ...plus this share of the downhill speed, so fast balls can still dodge
	SteerSpeedMax = 62,
	SteerResponse = 7, -- how fast sideways speed reaches the target (per second; higher = snappier)
	SteerReverseBoost = 1.6, -- extra response when steering against the current drift
	SteerRelease = 2.5, -- how fast sideways drift dies down with no input (0 = keeps sliding)
	StallSpeed = 3,
	StallTime = 2.5,
	KillY = -60,
	FinishOvershoot = 40, -- run ends this far past the finish arch
	MaxRunTime = 120,
	EndFadeTime = 1.2, -- seconds between the run ending and the respawn

	-- Camera feel. Shake works on "trauma" from 0 to 1: hits add trauma, it drains steadily, and the visible
	-- shake is trauma squared, so light hits stay subtle and stacked hits never pass the caps below.
	-- Landing markers on the ground: they grow with camera distance so they stay readable zoomed out, and shrink
	-- as the camera gets close so they never fill the screen. Diameter = distance * SizePerDistance, kept
	-- between MinSize and MaxSize (studs). An outline shows them through walls and objects.
	Markers = {
		SizePerDistance = 0.075,
		MinSize = 4.5, -- a bit under the ball (6), so a close ring is a precise aim point
		MaxSize = 60,
		-- PROTOTYPE (2026-12-03): a faint strip on the ground from the x1 landing to the x2 landing, so the whole
		-- reach shows while aiming. false = rings only.
		ReachBand = false, -- off 2026-12-04: Hayden wants the landing marker to stay put, without the moving strip
		-- The landing marker (while aiming, during the timing ring and in flight): two white rings centred on the spot.
		-- Sizes are shares of the outer ring, whose normal diameter is OuterScale ball diameters (or the
		-- distance-based marker size, if bigger).
		Landing = {
			OuterScale = 2, -- outer ring: twice the ball's width
			InnerShare = 0.5, -- inner ring: half the outer ring
			LineWidth = 0.1, -- outer ring line thickness, as a share of the outer radius
			InnerLineWidth = 0.05, -- the inner ring's line is thinner (same share of the outer radius)
			HighGrow = 0.35, -- this much bigger before the shot and while the ball is high; shrinks to normal as it lands
			Transparency = 0.1,
			VanishTime = 0.35, -- in flight, the rings shrink and fade to nothing over this many seconds before touchdown
			VanishTo = 0.4, -- ...ending at this share of their size
		},
	},

	Camera = {
		ShakeMaxOffset = 1.1, -- studs of sway at full trauma
		ShakeMaxAngle = 3.2, -- degrees of tilt at full trauma
		ShakeFrequency = 10, -- lower = slow rolling sway, higher = buzzy
		ShakeDecay = 1.3, -- trauma drained per second
		ShakeAttack = 30, -- how fast shake eases in, so a hit never jumps in a single frame
		FovSmoothing = 12, -- how fast the field of view eases toward a kick
		FovDecay = 3.5, -- how fast a kick wears off
		MaxFovKick = 12,
		FireTrauma = 0.65,
		FireFov = 9,
		LandTrauma = 0.8,
		LandFov = -5,
		OtherLandTrauma = 0.25, -- someone else's slam nearby
		-- Impact kick: one smooth push of the whole camera that springs back with a small bounce. It gives a hit
		-- its weight without the jitter of more shake. Offsets are in studs (camera space), pitch in degrees.
		KickFrequency = 7, -- how fast it springs back (Hz)
		KickDamping = 0.55, -- 1 = no bounce, lower = more bounce
		FireKick = { Back = 1.6, Up = 0.3, Pitch = 2.5 }, -- the camera jolts back and tips up with the blast
		LandKick = { Back = 0, Up = -1.8, Pitch = -3 }, -- it drops and nods down with the slam
		FuseRumble = 0.3, -- builds up to this while the timing ring is up
		CatchUpTime = 0.3, -- the ball eases out of the muzzle to hide network delay instead of jumping ahead
	},

	Sounds = {
		Fuse = "rbxassetid://1843583298",
		Fire = "rbxassetid://138726661215326",
		Impact = "rbxassetid://9119316414",
		Tick = "rbxasset://sounds/electronicpingshort.wav", -- built-in; plays as the multiplier ticks up
	},
}

-- The cannon model in Workspace, or nil if none is there (yet).
function LaunchConfig.findCannon(): Model?
	for _, name in LaunchConfig.CannonNames do
		local model = workspace:FindFirstChild(name)
		if model and model:IsA("Model") then
			return model
		end
	end
	return nil
end

-- Name of one of a cannon's parts, e.g. partName(cannon, "Barrel") -> "GiantSnowballCannon_Barrel".
function LaunchConfig.partName(cannon: Model, suffix: string): string
	return cannon.Name .. "_" .. suffix
end

-- A tuning value for this cannon: its profile's override if it has one, else the default above.
function LaunchConfig.cannonSetting(cannon: Model, key: string): any
	local profile = LaunchConfig.CannonProfiles[cannon.Name]
	local value = profile and profile[key]
	if value ~= nil then
		return value
	end
	return (LaunchConfig :: any)[key]
end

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

-- Diameter for a ground marker seen from `distance` studs away (see LaunchConfig.Markers).
function LaunchConfig.markerSize(distance: number): number
	local m = LaunchConfig.Markers
	return math.clamp(distance * m.SizePerDistance, m.MinSize, m.MaxSize)
end

-- The bonus (0..1, in steps of 1 / QTEBonus.Steps) for a needle angle in degrees.
function LaunchConfig.bonusForAngle(angle: number): number
	local q = LaunchConfig.QTEBonus
	local away = math.abs(((angle - q.Center + 180) % 360) - 180)
	local raw = math.clamp(1 - (away - q.FullWithin) / (q.ZeroAt - q.FullWithin), 0, 1)
	return math.floor(raw * q.Steps + 0.5) / q.Steps
end

-- Launch speed multiplier for a bonus (0..1): x1 at none, MaxMultiplier (x2) at full bonus.
function LaunchConfig.multiplierForBonus(bonus: number): number
	return 1 + math.clamp(bonus, 0, 1) * (LaunchConfig.QTEBonus.MaxMultiplier - 1)
end

-- The bonus as shown to the player, "x1.6". Derived from the multiplier the shot really uses, so the number
-- on screen is always the bonus that is applied.
function LaunchConfig.bonusText(bonus: number): string
	return string.format("x%.1f", LaunchConfig.multiplierForBonus(bonus))
end

-- Needle position on the timing ring. The needle runs at NeedleSpeed, slowed near the green centre (QTESlow).
-- A lap's timing is precomputed in small steps so the angle for any elapsed time is quick to look up.
local NEEDLE_STEP = 0.5 -- degrees per table entry
local lapTimes: { number } = {} -- lapTimes[i] = seconds to sweep from 0 to (i - 1) * NEEDLE_STEP degrees

local function needleSpeedAt(angle: number): number
	local slow = LaunchConfig.QTESlow
	local away = math.abs(((angle - LaunchConfig.QTEBonus.Center + 180) % 360) - 180)
	local k = 1
	if away <= slow.HalfWidth then
		k = slow.SpeedScale
	elseif away < slow.HalfWidth + slow.Ease then
		local t = (away - slow.HalfWidth) / slow.Ease
		t = t * t * (3 - 2 * t)
		k = slow.SpeedScale + (1 - slow.SpeedScale) * t
	end
	return LaunchConfig.NeedleSpeed * k
end

do
	local t = 0
	lapTimes[1] = 0
	for i = 1, math.floor(360 / NEEDLE_STEP + 0.5) do
		t += NEEDLE_STEP / needleSpeedAt((i - 0.5) * NEEDLE_STEP)
		lapTimes[i + 1] = t
	end
end
local LAP_TIME = lapTimes[#lapTimes]

local function timeAtAngle(angle: number): number
	local x = (angle % 360) / NEEDLE_STEP
	local i = math.clamp(math.floor(x), 0, #lapTimes - 2)
	return lapTimes[i + 1] + (lapTimes[i + 2] - lapTimes[i + 1]) * (x - i)
end

-- Where the needle is `elapsed` seconds after the ring appears, starting at `startAngle` (degrees, 0..360).
function LaunchConfig.needleAngle(startAngle: number, elapsed: number): number
	local t = (timeAtAngle(startAngle) + math.max(elapsed, 0)) % LAP_TIME
	local lo, hi = 1, #lapTimes
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if lapTimes[mid] <= t then
			lo = mid
		else
			hi = mid
		end
	end
	local span = lapTimes[lo + 1] - lapTimes[lo]
	local f = if span > 0 then (t - lapTimes[lo]) / span else 0
	return ((lo - 1 + f) * NEEDLE_STEP) % 360
end

return LaunchConfig
