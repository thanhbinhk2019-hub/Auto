local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CoreGui = game:GetService("CoreGui")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local gui = Instance.new("ScreenGui")
gui.Name = "RainbowBannerGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 999999

local ok = pcall(function()
	if typeof(gethui) == "function" then
		gui.Parent = gethui()
	else
		gui.Parent = CoreGui
	end
end)
if not ok or not gui.Parent then
	gui.Parent = playerGui
end

local frame = Instance.new("Frame")
frame.Size = UDim2.new(0.86, 0, 0, 86)
frame.Position = UDim2.new(0.5, 0, 0.22, 0)
frame.AnchorPoint = Vector2.new(0.5, 0.5)
frame.BackgroundColor3 = Color3.fromRGB(16, 17, 22)
frame.BackgroundTransparency = 0.15
frame.BorderSizePixel = 0
frame.Parent = gui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 14)
corner.Parent = frame

local stroke = Instance.new("UIStroke")
stroke.Thickness = 3
stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
stroke.Parent = frame

local strokeGrad = Instance.new("UIGradient")
strokeGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 0, 80)),
	ColorSequenceKeypoint.new(0.17, Color3.fromRGB(255, 140, 0)),
	ColorSequenceKeypoint.new(0.34, Color3.fromRGB(255, 235, 0)),
	ColorSequenceKeypoint.new(0.50, Color3.fromRGB(0, 255, 120)),
	ColorSequenceKeypoint.new(0.67, Color3.fromRGB(0, 195, 255)),
	ColorSequenceKeypoint.new(0.84, Color3.fromRGB(130, 80, 255)),
	ColorSequenceKeypoint.new(1.00, Color3.fromRGB(255, 0, 180)),
})
strokeGrad.Parent = stroke

local label = Instance.new("TextLabel")
label.Size = UDim2.new(1, -24, 1, -12)
label.Position = UDim2.new(0.5, 0, 0.5, 0)
label.AnchorPoint = Vector2.new(0.5, 0.5)
label.BackgroundTransparency = 1
label.Font = Enum.Font.GothamBlack
label.TextScaled = true
label.TextColor3 = Color3.new(1, 1, 1)
label.Text = "Con 🐕 ko rep tin nhắn ko đáng sài script này"
label.Parent = frame

local textStroke = Instance.new("UIStroke")
textStroke.Thickness = 2
textStroke.Color = Color3.fromRGB(10, 10, 14)
textStroke.Parent = label

local textGrad = Instance.new("UIGradient")
textGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 55, 95)),
	ColorSequenceKeypoint.new(0.17, Color3.fromRGB(255, 155, 35)),
	ColorSequenceKeypoint.new(0.34, Color3.fromRGB(255, 245, 55)),
	ColorSequenceKeypoint.new(0.50, Color3.fromRGB(55, 255, 145)),
	ColorSequenceKeypoint.new(0.67, Color3.fromRGB(55, 205, 255)),
	ColorSequenceKeypoint.new(0.84, Color3.fromRGB(165, 105, 255)),
	ColorSequenceKeypoint.new(1.00, Color3.fromRGB(255, 65, 195)),
})
textGrad.Parent = label

local t = 0
RunService.RenderStepped:Connect(function(dt)
	t += dt * 95
	textGrad.Rotation = t % 360
	strokeGrad.Rotation = (-t * 0.75) % 360
end)
