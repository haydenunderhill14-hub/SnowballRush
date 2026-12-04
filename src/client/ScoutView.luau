-- Drives the camera while a player is at the cannon (aiming and during the timing ring).
-- Normally it frames the cannon along the aim; while the player holds "look" it glides up over the landing
-- rings, so they can see where each bonus lands however far down the slope that is, then glides back.
-- Look: hold Q or the right mouse button, gamepad Y or L2, or the on-screen LOOK button on touch.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local CameraRig = require(script.Parent.CameraRig)

local ScoutView = {}

local FONT = Enum.Font.FredokaOne
local DARK = Color3.fromRGB(28, 32, 58)
local AIM_SHARPNESS = 6
local SCOUT_SHARPNESS = 3.5 -- slower glide for the long trip to the landing area
local bindCount = 0

local LOOK_KEYS = {
	[Enum.KeyCode.Q] = true,
	[Enum.KeyCode.ButtonY] = true,
	[Enum.KeyCode.ButtonL2] = true,
}

type Preview = { scoutShot: (any) -> CFrame? }

export type Handle = { stop: () -> () }

local function isLookInput(io: InputObject): boolean
	return LOOK_KEYS[io.KeyCode] == true or io.UserInputType == Enum.UserInputType.MouseButton2
end

-- On-screen hold button for touch players.
local function buildTouchButton(onDown: () -> (), onUp: () -> ()): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = "ScoutButton"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 6
	local button = Instance.new("TextButton")
	button.Name = "Look"
	button.AnchorPoint = Vector2.new(1, 1)
	button.Position = UDim2.new(1, -24, 1, -150)
	button.Size = UDim2.fromOffset(72, 72)
	button.BackgroundColor3 = DARK
	button.BackgroundTransparency = 0.35
	button.Font = FONT
	button.TextScaled = true
	button.Text = "LOOK"
	button.TextColor3 = Color3.new(1, 1, 1)
	button.AutoButtonColor = true
	button.Parent = gui
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0.15, 0)
	pad.PaddingRight = UDim.new(0.15, 0)
	pad.Parent = button
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = button
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.new(1, 1, 1)
	stroke.Thickness = 2
	stroke.Transparency = 0.4
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = button
	button.InputBegan:Connect(function(io)
		if io.UserInputType == Enum.UserInputType.Touch or io.UserInputType == Enum.UserInputType.MouseButton1 then
			onDown()
		end
	end)
	button.InputEnded:Connect(function(io)
		if io.UserInputType == Enum.UserInputType.Touch or io.UserInputType == Enum.UserInputType.MouseButton1 then
			onUp()
		end
	end)
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	return gui
end

-- aimShot: the normal framing, asked for every frame. preview: where the landing rings are.
function ScoutView.start(aimShot: () -> CFrame, preview: Preview): Handle
	local held = 0 -- inputs currently holding "look" (keys, mouse, touch button)
	local connections: { RBXScriptConnection } = {}

	local function press() held += 1 end
	local function release() held = math.max(0, held - 1) end

	table.insert(connections, UserInputService.InputBegan:Connect(function(io, processed)
		if processed and io.UserInputType ~= Enum.UserInputType.MouseButton2 then return end
		if isLookInput(io) then press() end
	end))
	table.insert(connections, UserInputService.InputEnded:Connect(function(io)
		if isLookInput(io) then release() end
	end))
	-- losing focus while holding would otherwise leave the camera stuck up there
	table.insert(connections, UserInputService.WindowFocusReleased:Connect(function()
		held = 0
	end))

	local touchGui: ScreenGui? = nil
	if UserInputService.TouchEnabled then
		touchGui = buildTouchButton(press, release)
	end

	-- after the aim (Camera - 10) and the preview (Camera - 9), before the camera (Camera + 1): same-frame aim
	bindCount += 1
	local bindName = "ScoutView" .. bindCount
	RunService:BindToRenderStep(bindName, Enum.RenderPriority.Camera.Value - 8, function()
		local scout = if held > 0 then preview:scoutShot() else nil
		if scout then
			CameraRig.shot(scout, SCOUT_SHARPNESS)
		else
			CameraRig.shot(aimShot(), AIM_SHARPNESS)
		end
	end)

	local stopped = false
	return {
		stop = function()
			if stopped then return end
			stopped = true
			RunService:UnbindFromRenderStep(bindName)
			for _, c in connections do
				c:Disconnect()
			end
			if touchGui then touchGui:Destroy() end
		end,
	}
end

return ScoutView
