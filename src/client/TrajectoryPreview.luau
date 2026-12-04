-- Shot preview while aiming: a dotted arc for the strongest shot, and the landing marker (two white rings, drawn
-- by LandingMarker.newRings) on the ground where the shot would land.
-- While aiming the rings sit on the x2 (full bonus) landing. During the timing ring they slide with the needle to
-- wherever the current multiplier would land (setBonus), with the live multiplier above them.
-- They're drawn a little bigger than normal (Markers.Landing.HighGrow): that's the size the in-flight marker starts
-- at, so on fire the rings carry on and shrink to normal as the ball comes down.
-- Client-only and approximate (coarser sphere-casts than the server); the server's arc is the real one.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)
local CannonAim = require(ReplicatedStorage.Shared.CannonAim)
local LaunchTrajectory = require(ReplicatedStorage.Shared.LaunchTrajectory)
local LandingMarker = require(script.Parent.LandingMarker)

local TrajectoryPreview = {}
TrajectoryPreview.__index = TrajectoryPreview

local DOTS = 26
local CAST_STEP = 1 / 15
local RECOMPUTE_INTERVAL = 1 / 15
local FOLLOW_SHARPNESS = 18 -- dots and rings glide to new spots instead of jumping
local SLIDE_SHARPNESS = 14 -- how closely the rings follow the needle
local DARK = Color3.fromRGB(28, 32, 58)
local WHITE = Color3.new(1, 1, 1)
local DOT_FADE = 0.3
-- PROTOTYPE reach band (Config.Markers.ReachBand)
local BAND_COLOR = Color3.fromRGB(225, 240, 255)
local BAND_FADE = 0.78 -- faint, so it shows the range without competing with the rings
local BAND_WIDTH = 0.35 -- share of the marker size at that distance
local BAND_THICKNESS = 0.1

export type Preview = typeof(setmetatable(
	{} :: {
		Rig: CannonAim.Rig,
		Cannon: Model,
		Folder: Folder,
		Dots: { BasePart },
		DotTargets: { Vector3 },
		Rings: LandingMarker.Rings,
		Label: TextLabel,
		Landings: { [string]: Vector3 },
		StartTarget: CFrame?,
		EndTarget: CFrame?,
		StepTargets: { CFrame }?, -- landing spot for each bonus step, 0 .. Steps (computed when the ring starts)
		Shown: { [string]: CFrame }, -- where the band ends and the rings are drawn (eased toward their targets)
		Bonus: number, -- bonus the rings show (0..1)
		ShownBonus: number, -- where the rings are along the steps (eased)
		Active: boolean, -- the timing ring is running, so the rings follow the needle
		Yaw: number,
		Pitch: number,
		Dirty: boolean,
		LastCompute: number,
		Placed: boolean,
		Conn: RBXScriptConnection?,
		Band: BasePart?,
	},
	TrajectoryPreview
))

local function newPart(name: string, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Parent = parent
	return p
end

function TrajectoryPreview.new(cannon: Model, rig: CannonAim.Rig): Preview
	local folder = Instance.new("Folder")
	folder.Name = "ShotPreview"
	local rings = LandingMarker.newRings(folder)

	-- the live multiplier, shown above the rings during the timing ring
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(70, 30)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 5, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Enabled = false
	gui.Parent = rings.Anchor
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextColor3 = WHITE
	label.Text = Config.bonusText(1)
	label.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = DARK
	stroke.Thickness = 1.5
	stroke.Parent = label

	local self = setmetatable({
		Rig = rig,
		Cannon = cannon,
		Folder = folder,
		Dots = {},
		DotTargets = {},
		Rings = rings,
		Label = label,
		Landings = {},
		StartTarget = nil,
		EndTarget = nil,
		StepTargets = nil,
		Shown = {},
		Bonus = 1,
		ShownBonus = 1,
		Active = false,
		Yaw = 0,
		Pitch = 0,
		Dirty = true,
		LastCompute = -math.huge,
		Placed = false,
		Conn = nil,
	}, TrajectoryPreview)

	for i = 1, DOTS do
		local dot = newPart("Dot", folder)
		dot.Shape = Enum.PartType.Ball
		dot.Color = Color3.fromRGB(240, 246, 255)
		dot.Transparency = 1
		dot.Size = Vector3.one
		self.Dots[i] = dot
	end
	if Config.Markers.ReachBand then
		-- PROTOTYPE: a faint strip from the x1 landing to the x2 landing, so the whole reach shows while aiming
		local band = newPart("ReachBand", folder)
		band.Color = BAND_COLOR
		band.Transparency = 1
		band.Size = Vector3.new(1, BAND_THICKNESS, 1)
		self.Band = band
	end
	folder.Parent = workspace

	self.Conn = RunService.RenderStepped:Connect(function(dt)
		self:_step(dt)
	end)
	return self
end

-- Aim to preview, in degrees from rest. Cheap to call every frame; the arc is recomputed a few times a second.
function TrajectoryPreview.update(self: Preview, yaw: number, pitch: number)
	if math.abs(yaw - self.Yaw) > 0.02 or math.abs(pitch - self.Pitch) > 0.02 then
		self.Yaw, self.Pitch = yaw, pitch
		self.Dirty = true
		self.StepTargets = nil
	end
end

-- Slide the rings to where this bonus (0..1) lands. The tier colour is accepted for the caller's sake but the
-- rings stay white.
function TrajectoryPreview.setBonus(self: Preview, bonus: number, _color: Color3?)
	self.Bonus = math.clamp(bonus, 0, 1)
	if not self.Active then
		self.Active = true
		self.ShownBonus = self.Bonus
	end
end

-- Where the x1 ("Start") or full-bonus ("End") shot lands for the current aim, if computed yet.
function TrajectoryPreview.landing(self: Preview, name: string): Vector3?
	return self.Landings[name]
end

-- A camera framing that looks down on the landing range from above and behind, however far away it is.
function TrajectoryPreview.scoutShot(self: Preview): CFrame?
	local near, far = self.Landings.Start, self.Landings.End
	if not near or not far then return nil end
	local center = (near + far) / 2
	local along = (far - near) * Vector3.new(1, 0, 1)
	local forward = if along.Magnitude > 1 then along.Unit else -self.Rig.Pivot.LookVector
	-- far enough back and high enough that the whole range fits on screen
	local span = math.max((far - near).Magnitude, 60)
	local camPos = center - forward * span * 0.95 + Vector3.yAxis * span * 0.6
	return CFrame.lookAt(camPos, center - forward * span * 0.08)
end

local function castParams(self: Preview): RaycastParams
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { self.Cannon, self.Folder }
	params.RespectCanCollide = true
	local balls = workspace:FindFirstChild("Snowballs")
	if balls then params:AddToFilter(balls) end
	for _, p in Players:GetPlayers() do
		if p.Character then params:AddToFilter(p.Character) end
	end
	return params
end

-- A spot on the ground: position just under the ball's landing point, LookVector along the surface normal.
local function groundCFrame(pos: Vector3, normal: Vector3): CFrame
	local ground = pos - normal * (Config.BallStartSize / 2 - 0.2)
	return CFrame.lookAt(ground, ground + normal)
end

local function cast(self: Preview, params: RaycastParams, bonus: number): (number, Vector3, Vector3, Vector3, Vector3)
	local origin, direction = CannonAim.launch(self.Rig, self.Yaw, self.Pitch)
	local gravity = Vector3.new(0, -workspace.Gravity * Config.FlightGravityScale, 0)
	local velocity = direction * Config.BaseLaunchSpeed * Config.multiplierForBonus(bonus) * CannonAim.power(self.Pitch)
	local t, pos, normal =
		LaunchTrajectory.findLanding(origin, velocity, gravity, Config.BallStartSize / 2, params, Config.MaxFlightTime, CAST_STEP)
	return t, pos, normal, origin, velocity
end

-- Start and end of the range plus the dotted arc; cheap enough to redo while the aim moves.
function TrajectoryPreview._compute(self: Preview)
	local params = castParams(self)
	local _, startPos, startNormal = cast(self, params, 0)
	self.Landings.Start = startPos
	local t, endPos, endNormal, origin, velocity = cast(self, params, 1)
	self.Landings.End = endPos
	local gravity = Vector3.new(0, -workspace.Gravity * Config.FlightGravityScale, 0)
	for i = 1, DOTS do
		self.DotTargets[i] = LaunchTrajectory.positionAt(origin, velocity, gravity, t * i / (DOTS + 1))
	end
	self.StartTarget = groundCFrame(startPos, startNormal)
	self.EndTarget = groundCFrame(endPos, endNormal)
end

-- Every bonus step's landing, for the rings to follow the needle. Only needed once the aim is locked.
function TrajectoryPreview._computeSteps(self: Preview)
	local params = castParams(self)
	local steps = Config.QTEBonus.Steps
	local targets = {}
	for i = 0, steps do
		local _, pos, normal = cast(self, params, i / steps)
		targets[i + 1] = groundCFrame(pos, normal)
	end
	self.StepTargets = targets
end

-- Where the rings go for a bonus, between the computed steps.
function TrajectoryPreview._liveTarget(self: Preview, bonus: number): CFrame?
	local targets = self.StepTargets
	if not targets then
		-- not computed yet: use the end of the range
		return self.EndTarget
	end
	local x = bonus * (#targets - 1) + 1
	local i = math.clamp(math.floor(x), 1, #targets)
	local j = math.min(i + 1, #targets)
	return targets[i]:Lerp(targets[j], x - i)
end

function TrajectoryPreview._step(self: Preview, dt: number)
	local now = os.clock()
	if self.Dirty and now - self.LastCompute >= RECOMPUTE_INTERVAL then
		self.Dirty = false
		self.LastCompute = now
		self:_compute()
	end
	if not self.DotTargets[1] then return end
	-- the timing ring is running: make sure every step is known (the aim is locked by now)
	if self.Active and not self.StepTargets then
		self:_computeSteps()
	end

	-- first placement snaps; after that everything glides
	local k = if self.Placed then 1 - math.exp(-FOLLOW_SHARPNESS * dt) else 1
	local camPos = workspace.CurrentCamera.CFrame.Position
	for i, dot in self.Dots do
		local pos = dot.Position:Lerp(self.DotTargets[i], k)
		-- grow with distance so far dots stay readable
		local size = math.clamp((pos - camPos).Magnitude * 0.01, 0.5, 2.4)
		dot.Size = Vector3.one * size
		dot.CFrame = CFrame.new(pos)
		if not self.Placed then dot.Transparency = DOT_FADE end
	end

	local shown = self.Shown
	local function glide(name: string, target: CFrame?)
		if not target then return end
		local current = shown[name]
		shown[name] = if current then current:Lerp(target, k) else target
	end
	self.ShownBonus += (self.Bonus - self.ShownBonus) * (1 - math.exp(-SLIDE_SHARPNESS * dt))
	glide("Start", self.StartTarget)
	glide("End", self.EndTarget)
	-- the rings: on the x2 landing while aiming, then following the needle during the timing ring
	glide("Rings", if self.Active then self:_liveTarget(self.ShownBonus) else self.EndTarget)

	local spot = shown.Rings
	if spot then
		local ground = spot.Position
		local radius = LandingMarker.normalRadius(Config.BallStartSize / 2, (ground - camPos).Magnitude)
		-- drawn a little bigger than normal: the in-flight marker starts at this size and shrinks as the ball lands
		self.Rings.place(ground, spot.LookVector, radius * (1 + Config.Markers.Landing.HighGrow))
		self.Rings.setVisible(true)
	end
	local gui = self.Label.Parent :: BillboardGui
	gui.Enabled = self.Active
	self.Label.Text = Config.bonusText(self.Bonus)

	local band = self.Band
	local a, b = shown.Start, shown.End
	if band and a and b then
		-- lies along the ground between the x1 and x2 landings (as they glide), under the rings
		local along = b.Position - a.Position
		if along.Magnitude > 0.5 then
			local mid = (a.Position + b.Position) / 2
			local width = Config.markerSize((mid - camPos).Magnitude) * BAND_WIDTH
			band.CFrame = CFrame.lookAt(mid, mid + along, a.LookVector)
			band.Size = Vector3.new(width, BAND_THICKNESS, along.Magnitude)
			band.Transparency = BAND_FADE
		else
			band.Transparency = 1
		end
	end
	self.Placed = true
end

-- Clean up. The rings go at once (on fire the in-flight marker takes over at the same spot and size); the arc and
-- band fade out.
function TrajectoryPreview.destroy(self: Preview)
	if self.Conn then
		self.Conn:Disconnect()
		self.Conn = nil
	end
	self.Rings.destroy()
	local info = TweenInfo.new(0.25, Enum.EasingStyle.Quad)
	for _, d in self.Folder:GetDescendants() do
		if d:IsA("BasePart") then
			TweenService:Create(d, info, { Transparency = 1 }):Play()
		end
	end
	local folder = self.Folder
	task.delay(0.3, function()
		folder:Destroy()
	end)
end

return TrajectoryPreview
