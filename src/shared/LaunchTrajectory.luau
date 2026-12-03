-- The snowball's flight arc. Pure maths so the server (landing) and every client (animation)
-- compute exactly the same curve from the same numbers.
local LaunchTrajectory = {}

function LaunchTrajectory.positionAt(origin: Vector3, velocity: Vector3, gravity: Vector3, t: number): Vector3
	return origin + velocity * t + gravity * (0.5 * t * t)
end

function LaunchTrajectory.velocityAt(velocity: Vector3, gravity: Vector3, t: number): Vector3
	return velocity + gravity * t
end

-- Steps along the arc and sphere-casts each step. Returns landing time, ball centre and surface normal.
function LaunchTrajectory.findLanding(
	origin: Vector3,
	velocity: Vector3,
	gravity: Vector3,
	radius: number,
	params: RaycastParams,
	maxTime: number,
	stepSize: number? -- seconds per sphere-cast; coarser is cheaper (the aim preview uses 1/15)
): (number, Vector3, Vector3)
	local step = stepSize or 1 / 60
	local t = 0
	local prev = origin
	while t < maxTime do
		local nextT = t + step
		local nextPos = LaunchTrajectory.positionAt(origin, velocity, gravity, nextT)
		local hit = workspace:Spherecast(prev, radius, nextPos - prev, params)
		if hit then
			local along = (hit.Position + hit.Normal * radius - prev).Magnitude / (nextPos - prev).Magnitude
			local hitT = t + step * math.clamp(along, 0, 1)
			return hitT, LaunchTrajectory.positionAt(origin, velocity, gravity, hitT), hit.Normal
		end
		prev, t = nextPos, nextT
	end
	return maxTime, LaunchTrajectory.positionAt(origin, velocity, gravity, maxTime), Vector3.yAxis
end

return LaunchTrajectory
