-- Marks where your snowball will come down while it flies: a pulsing ring on the ground in the shot's tier
-- colour, and a small "LANDING" pointer that stays on screen (pinned to the edge when the spot is off screen).
-- The spot is the server's own landing point from the Fire event, so it's exact.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)

local LandingMarker = {}

local FONT = Enum.Font.FredokaOne
local DARK = Color3.fromRGB(28, 32, 58)
local EDGE_MARGIN = 60 -- pixels from the screen edge for the pinned label

export type Handle = { stop: () -> () }

-- position: ball centre at landing; normal: surface normal; radius: ball radius; distance: studs from the cannon (not shown).
function LandingMarker.show(position: Vector3, normal: Vector3, radius: number, color: Color3, distance: number): Handle
	local ground = position - normal * (radius - 0.25)
	local ring = Instance.new("Part")
	ring.Name = "LandingMarker"
	ring.Shape = Enum.PartType.Cylinder
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.CastShadow = false
	ring.Material = Enum.Material.Neon
	ring.Color = color
	ring.Transparency = 0.25
	ring.CFrame = CFrame.lookAt(ground, ground + normal) * CFrame.Angles(0, math.rad(90), 0)
	-- outline and light fill drawn over everything, so the spot shows through walls and objects
	local outline = Instance.new("Highlight")
	outline.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	outline.FillColor = color
	outline.OutlineColor = color
	outline.FillTransparency = 0.82
	outline.OutlineTransparency = 0.1
	outline.Parent = ring
	ring.Parent = workspace

	local gui = Instance.new("ScreenGui")
	gui.Name = "LandingMarker"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 4
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 1)
	label.Size = UDim2.fromOffset(96, 22)
	label.BackgroundTransparency = 1
	label.Font = FONT
	label.TextScaled = true
	label.TextColor3 = color:Lerp(Color3.new(1, 1, 1), 0.25)
	label.Text = "LANDING" -- no distance readout: the label only points the way
	label.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = DARK
	stroke.Thickness = 1.5
	stroke.Parent = label
	local arrow = Instance.new("TextLabel")
	arrow.AnchorPoint = Vector2.new(0.5, 0)
	arrow.Position = UDim2.fromScale(0.5, 1)
	arrow.Size = UDim2.fromOffset(20, 14)
	arrow.BackgroundTransparency = 1
	arrow.Font = FONT
	arrow.TextScaled = true
	arrow.TextColor3 = color
	arrow.Text = "V"
	arrow.Parent = label
	local arrowStroke = stroke:Clone()
	arrowStroke.Parent = arrow
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	local t0 = os.clock()
	local conn = RunService.RenderStepped:Connect(function()
		local camera = workspace.CurrentCamera
		local t = os.clock() - t0
		-- ring: grows with distance so it is easy to spot from far away, shrinks as the camera closes in, and breathes gently
		local distanceToCamera = (ground - camera.CFrame.Position).Magnitude
		local d = Config.markerSize(distanceToCamera) * 1.1 * (1 + 0.06 * math.sin(t * 3.5))
		ring.Size = Vector3.new(0.4, d, d)

		-- label: above the spot on screen, or pinned to the nearest edge when it's off screen / behind
		local viewport = camera.ViewportSize
		local screen, onScreen = camera:WorldToViewportPoint(ground + Vector3.yAxis * radius * 2)
		local p = Vector2.new(screen.X, screen.Y)
		if screen.Z < 0 then
			p = Vector2.new(viewport.X - p.X, viewport.Y) -- behind the camera: mirror and drop to the bottom edge
		end
		local pinned = not onScreen
		p = Vector2.new(
			math.clamp(p.X, EDGE_MARGIN, viewport.X - EDGE_MARGIN),
			math.clamp(p.Y, EDGE_MARGIN + 52, viewport.Y - EDGE_MARGIN)
		)
		label.Position = UDim2.fromOffset(p.X, p.Y)
		arrow.Visible = not pinned
	end)

	local stopped = false
	return {
		stop = function()
			if stopped then return end
			stopped = true
			conn:Disconnect()
			gui:Destroy()
			TweenService:Create(ring, TweenInfo.new(0.3), { Transparency = 1 }):Play()
			TweenService:Create(outline, TweenInfo.new(0.3), { OutlineTransparency = 1, FillTransparency = 1 }):Play()
			task.delay(0.35, function()
				ring:Destroy()
			end)
		end,
	}
end

return LandingMarker
