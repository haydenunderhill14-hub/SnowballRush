-- Aim maths shared by the server (where the shot really goes) and clients (posing the cannon, the arc preview),
-- so both get exactly the same muzzle position and direction from the same yaw and pitch.
-- Yaw turns the whole cannon about its pivot's up axis; pitch tilts the barrel about the trunnion (axle).
-- Both are offsets in degrees from the cannon's rest pose: positive yaw = right, positive pitch = up.
local Config = require(script.Parent.LaunchConfig)

export type Rig = {
	Pivot: CFrame, -- the cannon's rest pivot; its muzzle points along the pivot's +Z
	Trunnion: Vector3, -- the point the barrel tilts around
	Muzzle: Vector3, -- rest launch origin, just past the bore
	Direction: Vector3, -- rest launch direction (unit)
	-- How far this cannon may turn each way (degrees, YawMin <= 0 <= YawMax). Set by the server with
	-- CannonAim.fitYawToSlope so even the longest shot lands inside the slope; nil = the full Aim.YawRange.
	YawMin: number?,
	YawMax: number?,
}

local CannonAim = {}

-- Reads the rest pose off the cannon model. Call it before anything has moved the cannon.
function CannonAim.buildRig(cannon: Model): Rig?
	local barrel = cannon:FindFirstChild(Config.partName(cannon, "Barrel")) :: BasePart?
	local muzzleSnow = barrel and barrel:FindFirstChild(Config.partName(cannon, "MuzzleSnow")) :: BasePart?
	if not barrel or not muzzleSnow then
		return nil
	end
	local pivot = cannon:GetPivot()
	local elevation = math.rad(Config.LaunchPitchDeg)
	-- The cannon mesh's muzzle points along the pivot's +Z (opposite Roblox's LookVector).
	local forward = -pivot.LookVector
	local direction = (forward * math.cos(elevation) + pivot.UpVector * math.sin(elevation)).Unit
	local axle = cannon:FindFirstChild(Config.partName(cannon, "Axle")) :: BasePart?
	return {
		Pivot = pivot,
		Trunnion = if axle then axle.Position else barrel.Position,
		Muzzle = muzzleSnow.Position + direction * Config.MuzzleForward,
		Direction = direction,
	}
end

-- The turn range for a cannon: its own fitted limits if it has them, else the full Aim.YawRange.
function CannonAim.yawLimits(rig: Rig?): (number, number)
	local range = Config.Aim.YawRange
	local lo = if rig and rig.YawMin then rig.YawMin else -range
	local hi = if rig and rig.YawMax then rig.YawMax else range
	return math.max(lo, -range), math.min(hi, range)
end

-- Keeps an aim inside the allowed ranges. The server runs every reported aim through this, with the rig.
function CannonAim.clamp(yaw: number, pitch: number, rig: Rig?): (number, number)
	local aim = Config.Aim
	local lo, hi = CannonAim.yawLimits(rig)
	return math.clamp(yaw, lo, hi), math.clamp(pitch, aim.PitchMin, aim.PitchMax)
end

local function rotateAbout(point: Vector3, axis: Vector3, angle: number): CFrame
	return CFrame.new(point) * CFrame.fromAxisAngle(axis, angle) * CFrame.new(-point)
end

-- World-space transforms for a pose. Barrel parts go through yawT * pitchT, the rest of the cannon yawT only.
function CannonAim.transforms(rig: Rig, yaw: number, pitch: number): (CFrame, CFrame)
	local forward = -rig.Pivot.LookVector
	local up = rig.Pivot.UpVector
	-- rotating about `up` swings forward to the left, so right-positive yaw turns by -yaw
	local yawT = rotateAbout(rig.Pivot.Position, up, -math.rad(yaw))
	-- rotating about forward x up (the cannon's right) lifts forward toward up
	local pitchT = rotateAbout(rig.Trunnion, forward:Cross(up), math.rad(pitch))
	return yawT, pitchT
end

-- Where the ball leaves the muzzle, and in which direction, for an aim.
function CannonAim.launch(rig: Rig, yaw: number, pitch: number): (Vector3, Vector3)
	local yawT, pitchT = CannonAim.transforms(rig, yaw, pitch)
	local t = yawT * pitchT
	return t * rig.Muzzle, t:VectorToWorldSpace(rig.Direction)
end

-- Launch speed factor for a tilt: 1 at rest, easing down to Aim.TiltPower at full downward tilt (PitchMin).
-- Upward tilt keeps full power. Used by the server's shot, the preview and the turn-limit fit alike.
function CannonAim.power(pitch: number): number
	local aim = Config.Aim
	if pitch >= 0 or aim.PitchMin >= 0 then
		return 1
	end
	local t = math.clamp(pitch / aim.PitchMin, 0, 1)
	return 1 + (aim.TiltPower - 1) * t
end

-- Works out how far a cannon may turn each way so that even the strongest shot (full bonus, any allowed
-- tilt) lands where `isSafe` says it's fine, e.g. inside the slope with room to spare. Fills in
-- rig.YawMin / rig.YawMax. Steps outward from straight and stops at the first unsafe landing, so the
-- straight shot is always allowed.
function CannonAim.fitYawToSlope(rig: Rig, params: RaycastParams, isSafe: (Vector3) -> boolean)
	local LaunchTrajectory = require(script.Parent.LaunchTrajectory)
	local speed = Config.BaseLaunchSpeed * Config.multiplierForBonus(1) -- the strongest possible shot (before tilt)
	local gravity = Vector3.new(0, -workspace.Gravity * Config.FlightGravityScale, 0)
	local radius = Config.BallStartSize / 2
	local pitches = { Config.Aim.PitchMin, Config.Aim.PitchMax }
	local STEP = 0.5

	local function safeAt(yaw: number): boolean
		for _, pitch in pitches do
			local origin, direction = CannonAim.launch(rig, yaw, pitch)
			local _, landing = LaunchTrajectory.findLanding(
				origin, direction * speed * CannonAim.power(pitch), gravity, radius, params, Config.MaxFlightTime, 1 / 30)
			if not isSafe(landing) then
				return false
			end
		end
		return true
	end

	local function reach(side: number): number
		local limit = 0
		local yaw = STEP
		while yaw <= Config.Aim.YawRange + 1e-6 do
			if not safeAt(side * yaw) then break end
			limit = yaw
			yaw += STEP
		end
		return limit
	end

	rig.YawMax = reach(1)
	rig.YawMin = -reach(-1)
end

return CannonAim
