-- Wind rings around the snowball in flight: swirl rings that peel off behind the ball, a clean pulse
-- ring now and then (plus a pair at the muzzle), and a see-through air cone hugging the ball's nose.
-- Everything runs on its own "effect clock" that the caller advances with the ball's real speed, so a
-- harder or longer launch plays the whole effect faster and a weak shot plays it slower, and it stays
-- locked to the ball for the whole arc (it slows through the top of the arc and speeds up coming down).
-- Client-only; parts are pooled per flight.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)

local WIND = Config.WindRings

export type Handle = {
	update: (position: Vector3, velocity: Vector3, dt: number) -> (),
	finish: () -> (),
}

type Ring = { Part: MeshPart, Template: MeshPart, Age: number, Life: number, Base: Vector3, From: number, To: number, Spin: number, Turn: number, Axis: CFrame }

local WindRings = {}

local folder: Folder? = nil
local function effectFolder(): Folder
	if folder and folder.Parent then return folder end
	local f = Instance.new("Folder")
	f.Name = "WindRingFX"
	f.Parent = workspace
	folder = f
	return f
end

local function template(name: string): MeshPart?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local vfx = assets and assets:FindFirstChild("VFX")
	local set = vfx and vfx:FindFirstChild("WindRing")
	local t = set and set:FindFirstChild(name)
	return if t and t:IsA("MeshPart") then t else nil
end

local function makePart(t: MeshPart): MeshPart
	local p = t:Clone()
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.Color = WIND.Color
	p.Material = Enum.Material.SmoothPlastic
	p.Transparency = 1
	p.Parent = effectFolder()
	return p
end

-- A frame whose Y axis points along `dir` (the rings and the cone are modelled lying flat, normal = +Y).
local function alongAxis(position: Vector3, dir: Vector3): CFrame
	local up = dir.Unit
	local side = up:Cross(Vector3.yAxis)
	if side.Magnitude < 0.01 then side = up:Cross(Vector3.xAxis) end
	return CFrame.fromMatrix(position, side.Unit, up)
end

local function easeOut(x: number): number
	return 1 - (1 - x) * (1 - x)
end

-- launchVelocity: the shot's starting velocity; diameter: the ball's size.
function WindRings.start(launchVelocity: Vector3, diameter: number): Handle?
	local swirlT, pulseT = template("WindCircle"), template("WindRing2")
	local coneT = if WIND.ConeEnabled then template("ChunkyWind") else nil
	if not (swirlT or pulseT or coneT) then
		return nil
	end

	-- 0 at a plain x1 shot, 1 at the strongest (x2) shot
	local launchSpeed = launchVelocity.Magnitude
	local maxSpeed = Config.BaseLaunchSpeed * Config.multiplierForBonus(1)
	local power = math.clamp((launchSpeed - Config.BaseLaunchSpeed) / math.max(maxSpeed - Config.BaseLaunchSpeed, 1), 0, 1)
	local baseRate = WIND.RateAtMin + (WIND.RateAtMax - WIND.RateAtMin) * power

	local rings: { Ring } = {}
	local free: { [MeshPart]: { MeshPart } } = {}
	local clock = 0 -- effect time: advances faster on harder shots and while the ball moves faster
	local nextSwirl, nextPulse = 0, 0
	local finishing, fadeOut = false, 1
	local cone = coneT and makePart(coneT)
	local coneBase = coneT and coneT.Size or Vector3.one
	local lastPos, lastDir = Vector3.zero, launchVelocity.Unit

	-- A soft ribbon trail behind the ball. It hangs off an invisible anchor that follows the ball without
	-- spinning (the ball itself rolls, which would twist the ribbon). FaceCamera keeps it readable from the
	-- chase cam; a faster shot naturally draws a longer trail over the same lifetime.
	local TRAIL = WIND.Trail
	local trailAnchor: Part? = nil
	local trail: Trail? = nil
	if TRAIL.Enabled then
		local anchor = Instance.new("Part")
		anchor.Name = "TrailAnchor"
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanTouch = false
		anchor.CanQuery = false
		anchor.CastShadow = false
		anchor.Transparency = 1
		anchor.Size = Vector3.one * 0.2
		local half = TRAIL.Width * diameter / 2
		local a0 = Instance.new("Attachment")
		a0.Position = Vector3.new(-half, 0, 0)
		a0.Parent = anchor
		local a1 = Instance.new("Attachment")
		a1.Position = Vector3.new(half, 0, 0)
		a1.Parent = anchor
		local t = Instance.new("Trail")
		t.Attachment0 = a0
		t.Attachment1 = a1
		t.FaceCamera = true
		t.Lifetime = TRAIL.Lifetime
		t.MinLength = 0.1
		t.Color = ColorSequence.new(TRAIL.Color, WIND.Color)
		t.Transparency = NumberSequence.new(TRAIL.Transparency, 1)
		t.WidthScale = NumberSequence.new(1, 0)
		t.LightEmission = TRAIL.LightEmission
		t.Enabled = false -- switched on once the anchor is on the ball (no streak from the origin)
		t.Parent = anchor
		anchor.Parent = effectFolder()
		trailAnchor, trail = anchor, t
	end

	local function take(t: MeshPart): MeshPart
		local list = free[t]
		if list and #list > 0 then
			return table.remove(list) :: MeshPart
		end
		return makePart(t)
	end

	local function spawnRing(t: MeshPart?, position: Vector3, dir: Vector3, life: number, from: number, to: number, spin: number)
		if not t then return end
		local part = take(t)
		local turn = math.random() * math.pi * 2
		table.insert(rings, {
			Part = part, Template = t, Age = 0, Life = life, Base = t.Size,
			From = from, To = to, Spin = spin, Turn = turn, Axis = alongAxis(position, dir),
		} :: any)
	end

	local handle = {} :: Handle

	-- the muzzle burst (two pulse rings) goes out on the first update, where the ball's position is known
	local burstPending = true

	function handle.update(position: Vector3, velocity: Vector3, dt: number)
		local speed = velocity.Magnitude
		local dir = if speed > 0.5 then velocity / speed else lastDir
		lastPos, lastDir = position, dir
		-- follow the ball's speed along the arc so the rings never drift out of step with it
		local rate = baseRate * math.clamp(speed / math.max(launchSpeed, 1), WIND.MinSpeedShare, 1.5)
		local step = dt * rate
		clock += step

		if trailAnchor and trail then
			trailAnchor.CFrame = alongAxis(position, dir)
			if not finishing and not trail.Enabled then
				trail.Enabled = true
			end
		end

		if burstPending then
			burstPending = false
			spawnRing(pulseT, position, dir, WIND.PulseLife, 0.9 * diameter, WIND.BurstSize * diameter, 0)
			spawnRing(pulseT, position - dir * diameter * 0.6, dir, WIND.PulseLife * 1.3, 0.7 * diameter, WIND.BurstSize * 1.35 * diameter, 0)
			nextPulse = clock + WIND.PulseEvery
		end
		if not finishing then
			if clock >= nextSwirl then
				nextSwirl = clock + WIND.SwirlEvery
				spawnRing(swirlT, position - dir * diameter * 0.35, dir, WIND.SwirlLife, WIND.SwirlFrom * diameter, WIND.SwirlTo * diameter, WIND.SwirlSpin)
			end
			if clock >= nextPulse then
				nextPulse = clock + WIND.PulseEvery
				spawnRing(pulseT, position - dir * diameter * 0.2, dir, WIND.PulseLife, 0.9 * diameter, WIND.PulseTo * diameter, 0)
			end
		end

		-- rings are carried along at part of the ball's speed, so they slide back off it slowly (like the
		-- reference) instead of being left behind at full speed and sweeping across the chase cam;
		-- they grow, turn, fade in quickly and fade out
		local carry = velocity * WIND.Carry * dt
		for i = #rings, 1, -1 do
			local r: any = rings[i]
			r.Age += step
			r.Axis = r.Axis + carry
			local k = r.Age / r.Life
			if k >= 1 then
				r.Part.Transparency = 1
				free[r.Template] = free[r.Template] or {}
				table.insert(free[r.Template], r.Part)
				table.remove(rings, i)
			else
				local width = r.From + (r.To - r.From) * easeOut(k)
				local s = width / r.Base.X
				r.Part.Size = r.Base * s
				r.Turn += r.Spin * step
				r.Part.CFrame = r.Axis * CFrame.Angles(0, r.Turn, 0)
				-- fully see-through at both ends of its life, most visible a quarter of the way in
				local peak = if k < 0.25 then k / 0.25 else 1 - (k - 0.25) / 0.75
				r.Part.Transparency = 1 - (1 - WIND.Opacity) * easeOut(math.clamp(peak, 0, 1))
			end
		end

		-- the cone hugs the ball's nose: wide end trailing, spinning, stronger on harder shots
		if cone then
			if finishing then
				fadeOut = math.max(0, fadeOut - dt / WIND.FadeTime)
			end
			local width = WIND.ConeWidth * diameter
			local s = width / coneBase.X
			cone.Size = coneBase * s
			cone.CFrame = alongAxis(position + dir * diameter * WIND.ConeAhead, -dir) * CFrame.Angles(0, clock * WIND.ConeSpin, 0)
			local strength = (0.55 + 0.45 * power) * fadeOut
			cone.Transparency = 1 - (1 - WIND.ConeOpacity) * strength
		end
	end

	-- Stop spawning (the ball landed); the rings already out finish their life, then everything is cleaned up.
	function handle.finish()
		if finishing then return end
		finishing = true
		if trail and trailAnchor then
			-- stop drawing at the landing; the ribbon already out shrinks away over its lifetime
			trail.Enabled = false
			local anchor = trailAnchor
			task.delay(TRAIL.Lifetime + 0.1, function()
				anchor:Destroy()
			end)
			trailAnchor = nil
		end
		task.spawn(function()
			local last = os.clock()
			-- (only wait on the cone fade if there is a cone: with it switched off this never reached 0)
			while #rings > 0 or (cone ~= nil and fadeOut > 0) do
				task.wait()
				local now = os.clock()
				-- the ball has landed: rings stop travelling and play out at the slowest rate
				handle.update(lastPos, lastDir * 0.01, now - last)
				last = now
			end
			for _, r in rings do (r :: any).Part:Destroy() end
			for _, list in free do
				for _, p in list do p:Destroy() end
			end
			if cone then cone:Destroy() end
		end)
	end

	return handle
end

return WindRings
