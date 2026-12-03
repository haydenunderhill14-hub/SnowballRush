--!strict
-- A curly fuse that burns away segment by segment, from the tip down to the touch-hole vent.
-- build(): makes the fuse parts inside a cannon model (run once in Studio; the parts are saved with the place).
-- burn(): client-side visual only. Each client chars and crumbles its own copy, then restore() regrows it.
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local CannonFuse = {}

CannonFuse.ModelName = "CannonFuse"

local STYLE = {
	Thickness = 0.7,
	KnotRatio = 1.3, -- knot cube at each joint, a bit bigger than the rope so it covers the bend
	RopeA = Color3.fromRGB(214, 160, 92), -- two alternating shades read as twisted rope
	RopeB = Color3.fromRGB(160, 104, 52),
	Ember = Color3.fromRGB(255, 140, 40),
	Char = Color3.fromRGB(45, 40, 38),
	Vent = Color3.fromRGB(245, 184, 58), -- cannon gold
}

-- Fuse shape in "fuse space": origin on the barrel axis at the trunnion, +Y = up off the barrel's top face,
-- +Z = back toward the breech, X = sideways. Units are studs.
local SHAPE = {
	VentBack = 5.2, -- vent sits this far behind the trunnion along the barrel
	BarrelTop = 5.48, -- barrel top surface at the vent
	CoilCentreUp = 7.85,
	CoilRadius = 1.1,
	CoilTurns = 2.25,
	CoilSideTravel = 3.0, -- the coil drifts sideways like a loose spring
	TailScale = 1.3,
	SegmentsPerTurn = 12,
}

local function pathPoints(): { Vector3 }
	local s = SHAPE
	local pts = {
		Vector3.new(0, s.BarrelTop + 0.6, s.VentBack), -- out of the vent collar
		Vector3.new(0, s.CoilCentreUp - s.CoilRadius, s.VentBack - 0.1),
	}
	-- pigtail coil: loops in the up/back plane while drifting sideways
	local steps = math.floor(s.CoilTurns * s.SegmentsPerTurn)
	local base = pts[2]
	for i = 1, steps do
		local th = (i / steps) * s.CoilTurns * 2 * math.pi
		table.insert(pts, Vector3.new(
			s.CoilSideTravel * i / steps,
			s.CoilCentreUp - s.CoilRadius * math.cos(th),
			base.Z + s.CoilRadius * math.sin(th)
		))
	end
	-- tail flops out and down over the breech, ending in the tip that gets lit
	local e = pts[#pts]
	for _, d in { Vector3.new(0.5, -0.35, 0.55), Vector3.new(0.9, -1.2, 1.05), Vector3.new(1.1, -2.25, 1.35), Vector3.new(1.2, -3.1, 1.45) } do
		table.insert(pts, e + d * s.TailScale)
	end
	return pts
end

local function part(name: string, size: Vector3, cf: CFrame, color: Color3, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Parent = parent
	return p
end

-- Builds (or rebuilds) the fuse. `frame` = fuse space in world: CFrame.fromMatrix(trunnion, right, barrelUp, -barrelForward).
function CannonFuse.build(cannon: Model, frame: CFrame): Model
	local old = cannon:FindFirstChild(CannonFuse.ModelName)
	if old then old:Destroy() end
	local model = Instance.new("Model")
	model.Name = CannonFuse.ModelName

	local s, t = SHAPE, STYLE.Thickness
	-- touch-hole vent: gold block with a stepped collar so it doesn't end in a flat chop
	part("Vent", Vector3.new(1.7, 0.45, 1.7), frame * CFrame.new(0, s.BarrelTop + 0.17, s.VentBack), STYLE.Vent, model)
	part("VentCollar", Vector3.new(1.15, 0.32, 1.15), frame * CFrame.new(0, s.BarrelTop + 0.53, s.VentBack), STYLE.Vent, model)

	local pts = pathPoints()
	local total = 0
	for i = 1, #pts - 1 do
		local a, b = frame * pts[i], frame * pts[i + 1]
		local len = (b - a).Magnitude
		-- segments meet end to end; a slightly bigger knot at each joint hides the corners of the bend
		local seg = part(string.format("Seg%02d", i), Vector3.new(t, t, len), CFrame.lookAt((a + b) / 2, b), STYLE.RopeA, model)
		if i < #pts - 1 then
			local c = frame * pts[i + 2]
			local dirIn, dirOut = (b - a).Unit, (c - b).Unit
			local bisect = (dirIn + dirOut).Magnitude > 1e-3 and (dirIn + dirOut).Unit or dirIn
			local knot = part(string.format("Knot%02d", i), Vector3.one * t * STYLE.KnotRatio,
				CFrame.lookAt(b, b + bisect, seg.CFrame.UpVector), STYLE.RopeB, model)
			knot:SetAttribute("Joint", i) -- sits between segment i and i + 1
			knot:SetAttribute("BaseSize", knot.Size)
			knot:SetAttribute("BaseColor", knot.Color)
			knot.CastShadow = false
		end
		seg.CastShadow = false
		seg:SetAttribute("Order", i)
		seg:SetAttribute("Length", len)
		seg:SetAttribute("BaseSize", seg.Size)
		seg:SetAttribute("BaseColor", seg.Color)
		total += len
	end
	model:SetAttribute("Length", total)
	model:SetAttribute("Segments", #pts - 1)
	model.Parent = cannon
	return model
end

local function segments(fuse: Model): { BasePart }
	local list = {}
	for _, c in fuse:GetChildren() do
		if c:IsA("BasePart") and c:GetAttribute("Order") then table.insert(list, c) end
	end
	table.sort(list, function(a, b) return (a:GetAttribute("Order") :: number) < (b:GetAttribute("Order") :: number) end)
	return list
end

-- World position of the vent end (where the burn finishes).
function CannonFuse.ventPosition(fuse: Model): Vector3
	local vent = fuse:FindFirstChild("VentCollar") :: BasePart
	return vent.Position
end

-- World position of the lit tip (where the burn starts).
function CannonFuse.tipPosition(fuse: Model): Vector3
	local list = segments(fuse)
	local tip = list[#list]
	return tip.CFrame * Vector3.new(0, 0, -(tip:GetAttribute("Length") :: number) / 2)
end

export type Burn = {
	Attachment: Attachment, -- follows the burning point; hang sparks, light and sound on it
	rush: (self: Burn, seconds: number) -> (), -- burn whatever is left in `seconds`
	stop: (self: Burn) -> (),
	Done: BindableEvent,
}

-- Burns from the tip to the vent over `duration` seconds. Client-only visual.
function CannonFuse.burn(fuse: Model, duration: number): Burn
	local list = segments(fuse)
	local total = fuse:GetAttribute("Length") :: number
	local starts: { number } = {}
	local acc = 0
	for i, seg in list do
		starts[i] = acc
		acc += seg:GetAttribute("Length") :: number
	end

	local host = Instance.new("Attachment")
	host.Name = "Burn"
	host.Parent = fuse:FindFirstChild("VentCollar")
	local done = Instance.new("BindableEvent")

	local remaining = total -- distance from the vent to the burning point
	local rate = total / math.max(duration, 0.1)
	local burnedFrom = #list + 1 -- segments with index >= this are burned away
	local conn: RBXScriptConnection

	local function char(seg: BasePart)
		-- the knot below this segment has been passed too
		local order = seg:GetAttribute("Order")
		local knot = order and fuse:FindFirstChild(string.format("Knot%02d", (order :: number) - 1)) :: BasePart?
		if knot then char(knot) end
		seg.Color = STYLE.Char
		seg.Material = Enum.Material.SmoothPlastic
		local base = seg:GetAttribute("BaseSize") :: Vector3
		TweenService:Create(seg, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Size = Vector3.new(base.X * 0.3, base.Y * 0.3, base.Z * 0.5),
			Transparency = 1,
		}):Play()
	end

	local burn = {} :: Burn
	burn.Attachment = host
	burn.Done = done

	conn = RunService.RenderStepped:Connect(function(dt)
		remaining = math.max(0, remaining - rate * dt)
		-- find the segment holding the burning point
		local idx = 1
		for i = #list, 1, -1 do
			if remaining >= starts[i] then idx = i break end
		end
		while burnedFrom > idx + 1 do
			burnedFrom -= 1
			char(list[burnedFrom])
		end
		local seg = list[idx]
		if seg.Material ~= Enum.Material.Neon then
			seg.Color = STYLE.Ember
			seg.Material = Enum.Material.Neon
		end
		local len = seg:GetAttribute("Length") :: number
		local f = math.clamp((remaining - starts[idx]) / len, 0, 1)
		host.WorldPosition = seg.CFrame * Vector3.new(0, 0, len / 2 - f * len) -- -Z points to the tip end
		if remaining <= 0 then
			char(seg)
			conn:Disconnect()
			done:Fire()
		end
	end)

	function burn.rush(_self: Burn, seconds: number)
		rate = math.max(rate, remaining / math.max(seconds, 0.03))
	end
	function burn.stop(_self: Burn)
		if conn.Connected then conn:Disconnect() end
		task.delay(2, function()
			host:Destroy()
			done:Destroy()
		end)
	end
	return burn
end

-- Regrow the fuse after a shot, from the vent out to the tip.
function CannonFuse.restore(fuse: Model, stagger: number?)
	for _, seg in fuse:GetChildren() do
		if not (seg:IsA("BasePart") and seg:GetAttribute("BaseSize")) then continue end
		local i = (seg:GetAttribute("Order") or seg:GetAttribute("Joint") or 0) :: number
		task.delay((stagger or 0.03) * i, function()
			if not seg.Parent then return end
			local base = seg:GetAttribute("BaseSize") :: Vector3
			seg.Color = seg:GetAttribute("BaseColor") :: Color3
			seg.Material = Enum.Material.SmoothPlastic
			seg.Transparency = 0
			seg.Size = base * 0.2
			TweenService:Create(seg, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Size = base }):Play()
		end)
	end
end

return CannonFuse
