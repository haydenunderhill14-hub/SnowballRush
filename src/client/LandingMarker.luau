-- Marks where your snowball will come down while it flies: two clean white rings (a smaller inner ring and a
-- larger outer ring) centred on the landing spot. They're bigger while the ball is high and shrink smoothly to
-- their normal size as it comes down. A small "LANDING" pointer appears only when the spot is off screen.
-- The spot is the server's own landing point from the Fire event, so it's exact.
-- The rings are CylinderHandleAdornments (a cylinder with an InnerRadius is a flat ring), drawn on top of
-- everything so they show through walls and objects.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)

local LandingMarker = {}

local FONT = Enum.Font.FredokaOne
local DARK = Color3.fromRGB(28, 32, 58)
local WHITE = Color3.new(1, 1, 1)
local EDGE_MARGIN = 60 -- pixels from the screen edge for the pinned label

export type Handle = { stop: () -> () }

local function smoothstep(x: number): number
	local t = math.clamp(x, 0, 1)
	return t * t * (3 - 2 * t)
end

local function newRing(anchor: BasePart): CylinderHandleAdornment
	local ring = Instance.new("CylinderHandleAdornment")
	ring.Adornee = anchor
	ring.Color3 = WHITE
	ring.Transparency = Config.Markers.Landing.Transparency
	ring.Height = 0.15
	ring.AlwaysOnTop = true
	ring.ZIndex = 1
	ring.Parent = anchor
	return ring
end

-- position: ball centre at landing; normal: surface normal; radius: ball radius;
-- getBall (optional): the ball's current position in flight, so the rings can shrink as it comes down.
function LandingMarker.show(position: Vector3, normal: Vector3, radius: number, getBall: (() -> Vector3?)?): Handle
	local style = Config.Markers.Landing
	local ground = position - normal * (radius - 0.2)
	-- an invisible anchor at the spot; the rings are drawn around it, flat on the ground
	local anchor = Instance.new("Part")
	anchor.Name = "LandingMarker"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.Transparency = 1
	anchor.Size = Vector3.one * 0.2
	anchor.CFrame = CFrame.lookAt(ground, ground + normal) -- a ring's height runs along Z, i.e. the normal
	anchor.Parent = workspace
	local inner = newRing(anchor)
	local outer = newRing(anchor)

	local gui = Instance.new("ScreenGui")
	gui.Name = "LandingMarker"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 4
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Size = UDim2.fromOffset(96, 22)
	label.BackgroundTransparency = 1
	label.Font = FONT
	label.TextScaled = true
	label.TextColor3 = WHITE
	label.Text = "LANDING"
	label.Visible = false
	label.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = DARK
	stroke.Thickness = 1.5
	stroke.Parent = label
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	local highest = 0 -- highest the ball has been above the spot so far
	local conn = RunService.RenderStepped:Connect(function()
		local camera = workspace.CurrentCamera
		-- normal size: a bit wider than the ball, and never too small to read from where the camera is
		local outerD = math.max(radius * 2 * style.OuterScale, Config.markerSize((ground - camera.CFrame.Position).Magnitude))
		-- bigger while the ball is high, easing down to normal as it reaches the ground
		local ball = getBall and getBall()
		local height = if ball then math.max((ball - ground):Dot(normal), 0) else 0
		highest = math.max(highest, height)
		local high = if highest > 0 then smoothstep(height / highest) else 0
		local scale = 1 + style.HighGrow * high
		local outerR = outerD / 2 * scale
		local innerR = outerR * style.InnerShare
		local line = math.max(outerR * style.LineWidth, 0.15)
		outer.Radius, outer.InnerRadius = outerR, outerR - line
		inner.Radius, inner.InnerRadius = innerR, innerR - line

		-- off screen: pin a small pointer to the nearest edge; on screen the rings speak for themselves
		local viewport = camera.ViewportSize
		local screen, onScreen = camera:WorldToViewportPoint(ground)
		label.Visible = not onScreen
		if not onScreen then
			local p = Vector2.new(screen.X, screen.Y)
			if screen.Z < 0 then
				p = Vector2.new(viewport.X - p.X, viewport.Y) -- behind the camera: mirror and drop to the bottom edge
			end
			p = Vector2.new(
				math.clamp(p.X, EDGE_MARGIN, viewport.X - EDGE_MARGIN),
				math.clamp(p.Y, EDGE_MARGIN, viewport.Y - EDGE_MARGIN)
			)
			label.Position = UDim2.fromOffset(p.X, p.Y)
		end
	end)

	local stopped = false
	return {
		stop = function()
			if stopped then return end
			stopped = true
			conn:Disconnect()
			gui:Destroy()
			local info = TweenInfo.new(0.3)
			TweenService:Create(inner, info, { Transparency = 1 }):Play()
			TweenService:Create(outer, info, { Transparency = 1 }):Play()
			task.delay(0.35, function()
				anchor:Destroy()
			end)
		end,
	}
end

return LandingMarker
