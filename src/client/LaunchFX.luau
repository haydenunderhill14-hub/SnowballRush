-- Client-side effects for the cannon: fuse, muzzle blast, recoil, impact. Every client plays them locally.
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)

local LaunchFX = {}

local SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local SPARK = "rbxasset://textures/particles/sparkles_main.dds"
local SNOW = Color3.fromRGB(240, 248, 255)

local restPivots: { [Model]: CFrame } = {}
local recoilConn: { [Model]: RBXScriptConnection } = {}

local function restPivot(cannon: Model): CFrame
	local pivot = restPivots[cannon]
	if not pivot then
		pivot = cannon:GetPivot()
		restPivots[cannon] = pivot
	end
	return pivot
end

-- Invisible client-only part to host emitters, lights and sounds at a point.
local function anchor(cf: CFrame, lifetime: number): Part
	local p = Instance.new("Part")
	p.Name = "FX"
	p.Size = Vector3.one * 0.2
	p.CFrame = cf
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Transparency = 1
	p.Parent = workspace
	Debris:AddItem(p, lifetime)
	return p
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Enabled = false
	for k, v in props do
		(e :: any)[k] = v
	end
	e.Parent = parent
	return e
end

local function sound(id: string, parent: Instance, volume: number, speed: number?): Sound
	local s = Instance.new("Sound")
	s.SoundId = id
	s.Volume = volume
	s.PlaybackSpeed = speed or 1
	s.RollOffMaxDistance = 400
	s.Parent = parent
	s:Play()
	return s
end

local function numberSeq(a: number, b: number): NumberSequence
	return NumberSequence.new(a, b)
end

-- Chunky snow cubes thrown from a point, shrinking away. No collision so they never touch a ball.
local function snowChunks(origin: Vector3, direction: Vector3, spread: number, count: number, speed: NumberRange)
	for _ = 1, count do
		local size = math.random(6, 16) / 10
		local cube = Instance.new("Part")
		cube.Name = "SnowChunk"
		cube.Size = Vector3.one * size
		cube.Color = SNOW
		cube.Material = Enum.Material.SmoothPlastic
		cube.CanCollide = false
		cube.CanQuery = false
		cube.CanTouch = false
		cube.CastShadow = false
		cube.CFrame = CFrame.new(origin) * CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6)
		local dir = (direction + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * spread).Unit
		cube.AssemblyLinearVelocity = dir * (speed.Min + math.random() * (speed.Max - speed.Min))
		cube.AssemblyAngularVelocity = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 20
		cube.Parent = workspace
		local life = 0.7 + math.random() * 0.4
		TweenService:Create(cube, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Size = Vector3.one * 0.05 }):Play()
		Debris:AddItem(cube, life)
	end
end

-- Sparks, smoke and a crackle at the fuse. Returns a function that puts it out.
function LaunchFX.fuse(cannon: Model): () -> ()
	restPivot(cannon)
	local barrel = cannon:FindFirstChild(Config.BarrelName)
	local fuse = barrel and barrel:FindFirstChild("Fuse") :: Attachment?
	if not fuse then
		return function() end
	end
	local sparks = emitter(fuse, {
		Texture = SPARK,
		Color = ColorSequence.new(Color3.fromRGB(255, 240, 150), Color3.fromRGB(255, 120, 40)),
		LightEmission = 1,
		Size = numberSeq(0.45, 0),
		Lifetime = NumberRange.new(0.25, 0.5),
		Rate = 70,
		Speed = NumberRange.new(5, 11),
		SpreadAngle = Vector2.new(70, 70),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, -25, 0),
		Enabled = true,
	})
	local smoke = emitter(fuse, {
		Texture = SMOKE,
		Color = ColorSequence.new(Color3.fromRGB(190, 190, 200)),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 1) }),
		Size = numberSeq(0.6, 2.4),
		Lifetime = NumberRange.new(0.9, 1.4),
		Rate = 14,
		Speed = NumberRange.new(2, 4),
		SpreadAngle = Vector2.new(20, 20),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, 3, 0),
		Enabled = true,
	})
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 170, 70)
	light.Range = 10
	light.Brightness = 2
	light.Parent = fuse
	local crackle = sound(Config.Sounds.Fuse, fuse, 0.7)
	crackle.Looped = true

	local flicker = RunService.RenderStepped:Connect(function()
		light.Brightness = 1.6 + math.random() * 1.4
	end)

	return function()
		flicker:Disconnect()
		sparks.Enabled = false
		smoke.Enabled = false
		light:Destroy()
		crackle:Destroy()
		Debris:AddItem(sparks, 1)
		Debris:AddItem(smoke, 1.5)
	end
end

-- Kick the cannon back and let it settle with a small wobble.
local function recoil(cannon: Model)
	local rest = restPivot(cannon)
	if recoilConn[cannon] then
		recoilConn[cannon]:Disconnect()
	end
	local t0 = os.clock()
	local KICK, PITCH, DURATION = 2.2, math.rad(7), 0.9
	recoilConn[cannon] = RunService.RenderStepped:Connect(function()
		local t = os.clock() - t0
		if t >= DURATION then
			recoilConn[cannon]:Disconnect()
			recoilConn[cannon] = nil
			cannon:PivotTo(rest)
			return
		end
		-- fast snap back (0.05 s), then a damped spring home
		local k = t < 0.05 and t / 0.05 or math.exp(-7 * (t - 0.05)) * math.cos(16 * (t - 0.05))
		local jitter = t < 0.25 and (1 - t / 0.25) * 0.15 or 0
		cannon:PivotTo(rest
			* CFrame.new((math.random() - 0.5) * jitter, (math.random() - 0.5) * jitter, -KICK * k)
			* CFrame.Angles(-PITCH * k, 0, 0))
	end)
end

-- Muzzle blast: flash, smoke cloud, snow spray, snow chunks, boom, recoil.
function LaunchFX.fire(cannon: Model)
	local barrel = cannon:FindFirstChild(Config.BarrelName)
	local muzzle = barrel and barrel:FindFirstChild("Muzzle") :: Attachment?
	if not muzzle then return end
	local cf = muzzle.WorldCFrame
	local host = anchor(cf, 4)

	emitter(host, {
		Texture = SMOKE,
		Color = ColorSequence.new(Color3.fromRGB(235, 238, 245), Color3.fromRGB(170, 175, 190)),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) }),
		Size = numberSeq(3, 10),
		Lifetime = NumberRange.new(1, 1.8),
		Speed = NumberRange.new(10, 34),
		Drag = 4,
		SpreadAngle = Vector2.new(30, 30),
		EmissionDirection = Enum.NormalId.Front,
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-60, 60),
	}):Emit(28)
	emitter(host, {
		Texture = SPARK,
		Color = ColorSequence.new(SNOW),
		LightEmission = 0.6,
		Size = numberSeq(0.7, 0),
		Lifetime = NumberRange.new(0.5, 0.9),
		Speed = NumberRange.new(35, 70),
		Drag = 3,
		SpreadAngle = Vector2.new(22, 22),
		EmissionDirection = Enum.NormalId.Front,
		Acceleration = Vector3.new(0, -40, 0),
	}):Emit(45)

	local flash = Instance.new("PointLight")
	flash.Color = Color3.fromRGB(255, 230, 190)
	flash.Range = 32
	flash.Brightness = 8
	flash.Parent = host
	TweenService:Create(flash, TweenInfo.new(0.25), { Brightness = 0 }):Play()

	snowChunks(cf.Position, cf.LookVector, 0.7, 10, NumberRange.new(35, 70))
	sound(Config.Sounds.Fire, host, 1.4, 0.95 + math.random() * 0.1)
	recoil(cannon)
end

-- Ground slam: snow burst along the surface normal, a ring of puffs, chunks and a thud.
function LaunchFX.impact(position: Vector3, normal: Vector3, size: number)
	local host = anchor(CFrame.lookAt(position, position + normal), 4)
	local scale = math.max(size / 6, 0.6)

	emitter(host, {
		Texture = SMOKE,
		Color = ColorSequence.new(SNOW),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.05), NumberSequenceKeypoint.new(1, 1) }),
		Size = numberSeq(4 * scale, 14 * scale),
		Lifetime = NumberRange.new(0.9, 1.5),
		Speed = NumberRange.new(18, 40),
		Drag = 5,
		SpreadAngle = Vector2.new(80, 80),
		EmissionDirection = Enum.NormalId.Front,
		Rotation = NumberRange.new(0, 360),
	}):Emit(36)
	emitter(host, {
		Texture = SPARK,
		Color = ColorSequence.new(SNOW),
		LightEmission = 0.4,
		Size = numberSeq(0.8, 0),
		Lifetime = NumberRange.new(0.6, 1),
		Speed = NumberRange.new(30, 60),
		SpreadAngle = Vector2.new(60, 60),
		EmissionDirection = Enum.NormalId.Front,
		Acceleration = Vector3.new(0, -60, 0),
	}):Emit(40)

	snowChunks(position, normal, 1.6, 16, NumberRange.new(30, 65))
	sound(Config.Sounds.Impact, host, 1.3, 0.9)
end

return LaunchFX
