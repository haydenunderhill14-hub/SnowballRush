-- Circular timing ring: a needle sweeps a segmented ring until the player presses.
-- CannonQTE.run(timeout) yields and returns the needle angle (or nil on timeout) and the tier hit.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)

local CannonQTE = {}

local SEGMENTS = 36
local RING_RADIUS = 0.39 -- centre of the ring band, as a share of the widget
local RING_THICKNESS = 0.15
local FONT = Enum.Font.FredokaOne
local DARK = Color3.fromRGB(28, 32, 58)

local PRESS_KEYS = {
	[Enum.KeyCode.Space] = true,
	[Enum.KeyCode.Return] = true,
	[Enum.KeyCode.ButtonA] = true,
	[Enum.KeyCode.ButtonR2] = true,
}

local function new(className: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(className)
	for k, v in props do
		(inst :: any)[k] = v
	end
	inst.Parent = parent
	return inst
end

local function round(parent: Instance, radius: number?)
	new("UICorner", { CornerRadius = UDim.new(radius or 0.5, 0) }, parent)
end

local function label(parent: Instance, props: { [string]: any }, strokeColor: Color3, strokeThickness: number)
	local l = new("TextLabel", {
		BackgroundTransparency = 1,
		Font = FONT,
		TextScaled = true,
		TextColor3 = Color3.new(1, 1, 1),
	}, parent)
	for k, v in props do
		l[k] = v
	end
	new("UIStroke", { Color = strokeColor, Thickness = strokeThickness }, l)
	return l
end

local function bonusText(tier: Config.Tier): string
	return string.format("+%d%%", math.floor((tier.Multiplier - 1) * 100 + 0.5))
end

local function build()
	local gui = new("ScreenGui", {
		Name = "CannonQTE",
		IgnoreGuiInset = true,
		ResetOnSpawn = false,
		DisplayOrder = 5,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, nil)

	local root = new("Frame", {
		Name = "Ring",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.64, 0.44),
		Size = UDim2.fromScale(0.34, 0.34),
		BackgroundTransparency = 1,
	}, gui)
	new("UIAspectRatioConstraint", { AspectRatio = 1, DominantAxis = Enum.DominantAxis.Height }, root)
	new("UISizeConstraint", { MinSize = Vector2.new(170, 170), MaxSize = Vector2.new(330, 330) }, root)
	local pop = new("UIScale", { Scale = 0 }, root)

	local back = new("Frame", {
		Name = "Back",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.1,
	}, root)
	round(back)
	new("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 4 }, back)

	-- Chunky block segments around the ring, coloured by bonus tier.
	local segments = {}
	local arc = 2 * math.pi * RING_RADIUS / SEGMENTS
	for i = 1, SEGMENTS do
		local centerDeg = (i - 0.5) * 360 / SEGMENTS
		local a = math.rad(centerDeg)
		local tier = Config.tierForAngle(centerDeg)
		local seg = new("Frame", {
			Name = "Segment" .. i,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5 + RING_RADIUS * math.sin(a), 0.5 - RING_RADIUS * math.cos(a)),
			Size = UDim2.fromScale(arc * 0.84, RING_THICKNESS),
			Rotation = centerDeg,
			BackgroundColor3 = tier.Color,
			BorderSizePixel = 0,
		}, root)
		round(seg, 0.25)
		segments[i] = { Frame = seg, Color = tier.Color, BaseSize = seg.Size }
	end

	local hub = new("Frame", {
		Name = "Hub",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.5, 0.5),
		BackgroundColor3 = Color3.fromRGB(44, 50, 88),
	}, root)
	round(hub)
	new("UIStroke", { Color = DARK, Thickness = 3 }, hub)
	local bonus = label(hub, {
		Name = "Bonus",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.78, 0.42),
		Text = "+0%",
	}, DARK, 3)

	local needle = new("Frame", {
		Name = "Needle",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, root)
	local pointer = new("Frame", {
		Name = "Pointer",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5 - RING_RADIUS),
		Size = UDim2.fromScale(0.05, 0.26),
		BackgroundColor3 = Color3.new(1, 1, 1),
		ZIndex = 3,
	}, needle)
	round(pointer)
	new("UIStroke", { Color = DARK, Thickness = 3 }, pointer)

	local prompt = label(root, {
		Name = "Prompt",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 1.06),
		Size = UDim2.fromScale(1.5, 0.17),
		Text = "PRESS TO SHOOT!",
	}, DARK, 4)
	local promptScale = new("UIScale", {}, prompt)
	label(root, {
		Name = "Hint",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 1.24),
		Size = UDim2.fromScale(1, 0.1),
		Text = string.format("x%g POWER", Config.Tiers.Perfect.Multiplier),
		TextColor3 = Config.Tiers.Perfect.Color,
	}, DARK, 3)

	local result = label(root, {
		Name = "Result",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, -0.12),
		Size = UDim2.fromScale(1.3, 0.22),
		Text = "",
		Visible = false,
		ZIndex = 4,
	}, DARK, 5)
	local resultScale = new("UIScale", {}, result)

	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	return {
		Gui = gui,
		Root = root,
		Pop = pop,
		Segments = segments,
		Needle = needle,
		Bonus = bonus,
		PromptScale = promptScale,
		Result = result,
		ResultScale = resultScale,
	}
end

function CannonQTE.run(timeout: number): (number?, Config.Tier)
	local ui = build()
	local thread = coroutine.running()
	local t0 = os.clock()
	local startAngle = math.random(0, 40)
	local done = false
	local highlighted = 0

	local function angleAt(t: number): number
		return (startAngle + Config.NeedleSpeed * (t - t0)) % 360
	end

	TweenService:Create(ui.Pop, TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()

	local function highlight(index: number)
		if index == highlighted then return end
		local old = ui.Segments[highlighted]
		if old then
			old.Frame.Size = old.BaseSize
			old.Frame.BackgroundColor3 = old.Color
		end
		local seg = ui.Segments[index]
		seg.Frame.Size = UDim2.fromScale(seg.BaseSize.X.Scale * 1.15, seg.BaseSize.Y.Scale * 1.35)
		seg.Frame.BackgroundColor3 = seg.Color:Lerp(Color3.new(1, 1, 1), 0.35)
		highlighted = index
	end

	local renderConn = RunService.RenderStepped:Connect(function()
		if done then return end
		local now = os.clock()
		local angle = angleAt(now)
		ui.Needle.Rotation = angle
		highlight(math.floor(angle / (360 / SEGMENTS)) + 1)
		local tier = Config.tierForAngle(angle)
		ui.Bonus.Text = bonusText(tier)
		ui.Bonus.TextColor3 = tier.Color
		ui.PromptScale.Scale = 1 + 0.06 * math.sin((now - t0) * 9)
	end)

	local inputConn: RBXScriptConnection
	local function finish(angle: number?)
		if done then return end
		done = true
		renderConn:Disconnect()
		inputConn:Disconnect()
		local tier = angle and Config.tierForAngle(angle) or Config.Tiers.Ok
		if angle then
			ui.Needle.Rotation = angle
		end
		ui.Bonus.Text = bonusText(tier)
		ui.Bonus.TextColor3 = tier.Color
		ui.Result.Text = angle and tier.Label or "TOO SLOW!"
		ui.Result.TextColor3 = tier.Color
		ui.Result.Visible = true
		ui.ResultScale.Scale = 1.8
		TweenService:Create(ui.ResultScale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		task.delay(0.55, function()
			TweenService:Create(ui.Pop, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = 0 }):Play()
			task.delay(0.25, function()
				ui.Gui:Destroy()
			end)
		end)
		task.spawn(thread, angle, tier)
	end

	inputConn = UserInputService.InputBegan:Connect(function(input, processed)
		local t = os.clock() -- read the time first so the frame doesn't add lag
		local isPointer = input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		if isPointer or (PRESS_KEYS[input.KeyCode] and not processed) then
			finish(angleAt(t))
		end
	end)

	task.delay(timeout, function()
		finish(nil)
	end)

	return coroutine.yield()
end

return CannonQTE
