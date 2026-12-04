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
	-- How far this cannon may turn each way when level (degrees, YawMin <= 0 <= YawMax), and at each tilt (YawTable,
	-- highest tilt first). Set by the server with CannonAim.fitYawToSlope; nil = the full range.
	YawMin: number?,
	YawMax: number?,
	YawTable: { { Pitch: number, Min: number, Max: number } }?,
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

-- The turn range for a cannon at a tilt (degrees): interpolated from its fitted YawTable when it has one (a lower
-- barrel may turn further), else its level YawMin / YawMax, else the full range for that tilt.
function CannonAim.yawLimits(rig: Rig?, pitch: number?): (number, number)
	local p = pitch or 0
	local range = CannonAim.yawRangeAt(p)
	local lo, hi = -range, range
	local rows = rig and rig.YawTable
	if rows and #rows > 0 then
		-- rows run from the highest tilt down; find the pair around p
		local a, b = rows[1], rows[#rows]
		if p >= a.Pitch then
			lo, hi = a.Min, a.Max
		elseif p <= b.Pitch then
			lo, hi = b.Min, b.Max
		else
			for i = 1, #rows - 1 do
				local r1, r2 = rows[i], rows[i + 1]
				if p <= r1.Pitch and p >= r2.Pitch then
					local t = (r1.Pitch - p) / math.max(r1.Pitch - r2.Pitch, 1e-6)
					lo = r1.Min + (r2.Min - r1.Min) * t
					hi = r1.Max + (r2.Max - r1.Max) * t
					break
				end
			end
		end
	elseif rig then
		lo = rig.YawMin or lo
		hi = rig.YawMax or hi
	end
	return math.max(lo, -range), math.min(hi, range)
end

-- Keeps an aim inside the allowed ranges. The server runs every reported aim through this, with the rig.
-- The pitch is clamped first, since how far the cannon may turn depends on it.
function CannonAim.clamp(yaw: number, pitch: number, rig: Rig?): (number, number)
	local aim = Config.Aim
	pitch = math.clamp(pitch, aim.PitchMin, aim.PitchMax)
	local lo, hi = CannonAim.yawLimits(rig, pitch)
	return math.clamp(yaw, lo, hi), pitch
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

-- The most a cannon may turn either way at a tilt: Aim.YawRange level, widening to Aim.YawRangeTilted at full
-- downward tilt (a lower barrel lands shorter, so it can turn further before a shot gets near the walls).
function CannonAim.yawRangeAt(pitch: number): number
	local aim = Config.Aim
	local wide = aim.YawRangeTilted or aim.YawRange
	if aim.PitchMin >= 0 or pitch >= 0 then
		return aim.YawRange
	end
	local t = math.clamp(pitch / aim.PitchMin, 0, 1)
	return aim.YawRange + (wide - aim.YawRange) * t
end

-- Works out how far a cannon may turn each way, at each tilt, so that even the strongest shot (full bonus) lands
-- where `isSafe` says it's fine, e.g. inside the slope with room to spare. Fills in rig.YawTable (one row per
-- FIT_PITCH_STEP degrees of tilt, highest tilt first) and rig.YawMin / rig.YawMax (the level limits).
-- Each side steps outward from the last safe yaw and stops at the first unsafe landing, so the straight shot is
-- always allowed. Lower tilts start from the limit found one row up, which keeps the fit cheap.
local FIT_PITCH_STEP = 1
local FIT_YAW_STEP = 0.5
function CannonAim.fitYawToSlope(rig: Rig, params: RaycastParams, isSafe: (Vector3) -> boolean)
	local LaunchTrajectory = require(script.Parent.LaunchTrajectory)
	local speed = Config.BaseLaunchSpeed * Config.multiplierForBonus(1) -- the strongest possible shot (before tilt)
	local gravity = Vector3.new(0, -workspace.Gravity * Config.FlightGravityScale, 0)
	local radius = Config.BallStartSize / 2
	local aim = Config.Aim

	local function safeAt(yaw: number, pitch: number): boolean
		local origin, direction = CannonAim.launch(rig, yaw, pitch)
		local _, landing = LaunchTrajectory.findLanding(
			origin, direction * speed * CannonAim.power(pitch), gravity, radius, params, Config.MaxFlightTime, 1 / 30)
		return isSafe(landing)
	end

	-- the furthest safe turn to one side at this tilt, searching from `from` (a guess, e.g. the row above's limit)
	local function reach(side: number, pitch: number, from: number): number
		local cap = CannonAim.yawRangeAt(pitch)
		local yaw = math.min(from, cap)
		-- the guess may be unsafe at this tilt: step back in until it isn't (0 is always allowed)
		while yaw > 0 and not safeAt(side * yaw, pitch) do
			yaw = math.max(yaw - FIT_YAW_STEP, 0)
		end
		while yaw + FIT_YAW_STEP <= cap + 1e-6 and safeAt(side * (yaw + FIT_YAW_STEP), pitch) do
			yaw += FIT_YAW_STEP
		end
		return yaw
	end

	local rows = {}
	local right, left = 0, 0
	local pitch = aim.PitchMax
	while true do
		right = reach(1, pitch, right)
		left = reach(-1, pitch, left)
		table.insert(rows, { Pitch = pitch, Min = -left, Max = right })
		if pitch <= aim.PitchMin + 1e-6 then break end
		pitch = math.max(pitch - FIT_PITCH_STEP, aim.PitchMin)
	end
	rig.YawTable = rows
	rig.YawMax = rows[1].Max
	rig.YawMin = rows[1].Min
end

return CannonAim
