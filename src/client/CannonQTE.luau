-- Circular timing ring: a needle sweeps a segmented ring until the player presses.
-- CannonQTE.run(timeout) yields and returns the needle angle (or nil on timeout) and the tier hit.
-- The hub shows the live bonus (+0% to +20% in 1% steps, Config.bonusForAngle); the coloured bands are a guide.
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
-- Kept compact and soft so it doesn't compete with the cannon and slope behind it: a small, see-through
-- ring low in the middle of the screen, tier colours muted until the needle passes over them.
local MUTE = 0.3 -- how far tier colours are pulled toward the panel colour
local SEGMENT_FADE = 0.2 -- segment transparency when the needle isn't on it

local function muted(c: Color3): Color3
	return c:Lerp(DARK, MUTE)
end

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
		Position = UDim2.fromScale(0.7, 0.7),
		Size = UDim2.fromScale(0.2, 0.2),
		BackgroundTransparency = 1,
	}, gui)
	new("UIAspectRatioConstraint", { AspectRatio = 1, DominantAxis = Enum.DominantAxis.Height }, root)
	new("UISizeConstraint", { MinSize = Vector2.new(120, 120), MaxSize = Vector2.new(190, 190) }, root)
	local pop = new("UIScale", { Scale = 0 }, root)

	local back = new("Frame", {
		Name = "Back",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.45,
	}, root)
	round(back)
	new("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 1.5, Transparency = 0.6 }, back)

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
			BackgroundColor3 = muted(tier.Color),
			BackgroundTransparency = SEGMENT_FADE,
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
		BackgroundTransparency = 0.35,
	}, root)
	round(hub)
	local bonus = label(hub, {
		Name = "Bonus",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.7, 0.34),
		Text = "+0%",
	}, DARK, 1.5)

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
		Size = UDim2.fromScale(0.05, 0.24),
		BackgroundColor3 = Color3.new(1, 1, 1),
		ZIndex = 3,
	}, needle)
	round(pointer)
	new("UIStroke", { Color = DARK, Thickness = 1.5 }, pointer)

	-- one short line under the ring; the green segments already show where the best bonus is
	local prompt = label(root, {
		Name = "Prompt",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 1.04),
		Size = UDim2.fromScale(1.1, 0.13),
		Text = "PRESS TO SHOOT!",
		TextTransparency = 0.1,
	}, DARK, 2)
	local promptScale = new("UIScale", {}, prompt)

	local result = label(root, {
		Name = "Result",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, -0.12),
		Size = UDim2.fromScale(1.1, 0.18),
		Text = "",
		Visible = false,
		ZIndex = 4,
	}, DARK, 2.5)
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


-- A quick white flash over the whole screen for a perfect press.
local function flash(gui: ScreenGui)
	local amount = Config.BonusFeel.PerfectFlash
	if amount <= 0 then return end
	local f = Instance.new("Frame")
	f.Name = "PerfectFlash"
	f.Size = UDim2.fromScale(1, 1)
	f.BackgroundColor3 = Color3.new(1, 1, 1)
	f.BackgroundTransparency = 1 - amount
	f.BorderSizePixel = 0
	f.ZIndex = 10
	f.Parent = gui
	TweenService:Create(f, TweenInfo.new(0.2, Enum.EasingStyle.Quad), { BackgroundTransparency = 1 }):Play()
end

-- onNeedle (optional) is called every frame with the bonus and tier under the needle, and once more with the
-- final result, e.g. to slide the landing ring.
function CannonQTE.run(timeout: number, startAngle: number, onNeedle: ((number, Config.Tier) -> ())?): (number?, Config.Tier)
	local ui = build()
	local thread = coroutine.running()
	local t0 = os.clock()
	local done = false
	local highlighted = 0
	local lastBonus = math.huge -- no tick on the first frame
	local ticker = Instance.new("Sound")
	ticker.SoundId = Config.Sounds.Tick
	ticker.Volume = Config.BonusFeel.TickVolume
	ticker.Parent = ui.Gui

	local function angleAt(t: number): number
		return Config.needleAngle(startAngle, t - t0)
	end

	TweenService:Create(ui.Pop, TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()

	local function highlight(index: number)
		if index == highlighted then return end
		local old = ui.Segments[highlighted]
		if old then
			old.Frame.Size = old.BaseSize
			old.Frame.BackgroundColor3 = muted(old.Color)
			old.Frame.BackgroundTransparency = SEGMENT_FADE
		end
		-- only the segment under the needle shows its full colour
		local seg = ui.Segments[index]
		seg.Frame.Size = UDim2.fromScale(seg.BaseSize.X.Scale * 1.1, seg.BaseSize.Y.Scale * 1.25)
		seg.Frame.BackgroundColor3 = seg.Color:Lerp(Color3.new(1, 1, 1), 0.2)
		seg.Frame.BackgroundTransparency = 0
		highlighted = index
	end

	local renderConn = RunService.RenderStepped:Connect(function()
		if done then return end
		local now = os.clock()
		local angle = angleAt(now)
		ui.Needle.Rotation = angle
		highlight(math.floor(angle / (360 / SEGMENTS)) + 1)
		local tier = Config.tierForAngle(angle)
		local bonus = Config.bonusForAngle(angle)
		ui.Bonus.Text = Config.bonusText(bonus)
		if bonus > lastBonus then
			-- soft tick as the multiplier steps up, higher pitched the bigger it gets
			ticker.PlaybackSpeed = 0.8 + 0.7 * bonus
			ticker:Play()
		end
		lastBonus = bonus
		if onNeedle then onNeedle(bonus, tier) end
		ui.Bonus.TextColor3 = tier.Color
		ui.PromptScale.Scale = 1 + 0.025 * math.sin((now - t0) * 6)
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
		local bonus = if angle then Config.bonusForAngle(angle) else 0
		ui.Bonus.Text = Config.bonusText(bonus)
		if onNeedle then onNeedle(bonus, tier) end
		ui.Bonus.TextColor3 = tier.Color
		ui.Result.Text = if not angle then "TOO SLOW!" elseif bonus >= 1 then string.format("%s x%g", tier.Label, Config.multiplierForBonus(bonus)) else tier.Label
		ui.Result.TextColor3 = tier.Color
		ui.Result.Visible = true
		local perfect = angle ~= nil and bonus >= 1
		ui.ResultScale.Scale = if perfect then 1.9 else 1.4
		if perfect then
			flash(ui.Gui)
		end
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
