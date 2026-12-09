-- main.client.lua - Main Client Entry Point
-- Initializes and runs the ChatMind AI client

local Players = game:GetService("Players")
local TextChatService = game:GetService("TextChatService")
local UserInputService = game:GetService("UserInputService")

local Models = require(script.Parent.modules.models)
local Brain = require(script.Parent.modules.brain)
local Storage = require(script.Parent.modules.storage)
local Training = require(script.Parent.modules.training)

--------------------------------------------------------------------------------
-- CONFIGURATION
--------------------------------------------------------------------------------

local LocalPlayer = Players.LocalPlayer
local ActiveModelKey = "flash"
local ActiveModeKey = nil
local GlobalSettings = {
	systemPrompt = "",
	language = "english",
	alertKeywords = {},
	webEnabled = false,
	sidebarOpen = true,
}

--------------------------------------------------------------------------------
-- STATE
--------------------------------------------------------------------------------

local brain = nil
local storage = Storage.new()
local gui = {}

-- Forward declarations keep callbacks private to this entry point.
local seedBrain
local buildGUI
local setupListeners
local processIncomingMessage
local addChatMessage
local cycleModel
local clearChat

--------------------------------------------------------------------------------
-- INITIALIZATION
--------------------------------------------------------------------------------

local function initialize()
	-- Create brain instance
	brain = Brain.new(ActiveModelKey)
	if not storage:hasPersistentStorage() then
		print("[ChatMind] File APIs unavailable; saves will last for this session only")
	end
	ActiveModeKey = Models[ActiveModelKey].defaultMode

	-- Try to load saved data
	local savedData = storage:loadBrain(ActiveModelKey)
	if savedData then
		-- Restore markov chains
		if savedData.markov then
			for k, v in pairs(savedData.markov.unigram or {}) do
				brain.markov.unigram[k] = v
			end
			for k, v in pairs(savedData.markov.bigram or {}) do
				brain.markov.bigram[k] = v
			end
			for k, v in pairs(savedData.markov.trigram or {}) do
				brain.markov.trigram[k] = v
			end
		end

		-- Restore bayes classifier
		if savedData.bayes then
			brain.bayes.classCounts = savedData.bayes.classCounts or {}
			brain.bayes.wordCounts = savedData.bayes.wordCounts or {}
			brain.bayes.totalDocs = savedData.bayes.totalDocs or 0
			brain.bayes.vocab = savedData.bayes.vocab or {}
		end

		-- Restore sessions
		if savedData.sessions then
			brain.sessions = savedData.sessions
			brain.currentSessionId = savedData.currentSessionId
		end

		-- Restore settings
		if savedData.effectiveParams then
			brain:setEffectiveParams(savedData.effectiveParams)
		end
		if savedData.learningRate then
			brain:setLearningRate(savedData.learningRate)
		end

		print("[ChatMind] Data loaded successfully")
	else
		-- Seed with initial data
		seedBrain()
		brain:newSession()
		print("[ChatMind] Initialized with seed data")
	end

	-- Build GUI
	buildGUI()

	-- Start listening
	setupListeners()
end

--------------------------------------------------------------------------------
-- SEED DATA
--------------------------------------------------------------------------------

seedBrain = function()
	for _, item in ipairs(Training) do
		brain:learn(item.text, item.intent)
	end
end

--------------------------------------------------------------------------------
-- CHAT LISTENERS
--------------------------------------------------------------------------------

setupListeners = function()
	-- Prefer the current chat service event; fall back to per-player legacy chat.
	local messageReceived = TextChatService and TextChatService.MessageReceived
	if messageReceived then
		messageReceived:Connect(function(message)
			local source = message.TextSource
			if source and source.UserId ~= LocalPlayer.UserId then
				local speaker = Players:GetPlayerByUserId(source.UserId)
				processIncomingMessage(message.Text, speaker and speaker.Name or "Player")
			end
		end)
		return
	end

	local function listenToPlayer(player)
		if player == LocalPlayer then return end
		player.Chatted:Connect(function(message)
			processIncomingMessage(message, player.Name)
		end)
	end

	for _, player in ipairs(Players:GetPlayers()) do
		listenToPlayer(player)
	end
	Players.PlayerAdded:Connect(listenToPlayer)
end

processIncomingMessage = function(text, speaker)
	-- Check for alert keywords
	for _, keyword in ipairs(GlobalSettings.alertKeywords) do
		if string.find(string.lower(text), string.lower(keyword)) then
			-- Could trigger notification here
			print("[Alert] Keyword detected:", keyword)
		end
	end

	-- Learn from conversation (passive learning)
	brain:learn(text, "general")
end

--------------------------------------------------------------------------------
-- RESPONSE GENERATION
--------------------------------------------------------------------------------

local function generateResponse(input)
	input = input or ""

	-- Get current mode
	local mode = Models[ActiveModelKey].modes[ActiveModeKey]

	-- Generate response
	local response = brain:respond(input, mode)

	-- Add to session
	brain:addToSession(input, "user")
	brain:addToSession(response, "bot")

	return response
end

--------------------------------------------------------------------------------
-- GUI (Simplified Version)
--------------------------------------------------------------------------------

buildGUI = function()
	-- Create ScreenGui
	local screen = Instance.new("ScreenGui")
	screen.Name = "ChatMind"
	screen.ResetOnSpawn = false
	screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screen.Parent = LocalPlayer:WaitForChild("PlayerGui")

	-- Main frame
	local main = Instance.new("Frame", screen)
	main.Name = "Main"
	main.Size = UDim2.new(0, 400, 0, 300)
	main.Position = UDim2.new(0.5, -200, 0.5, -150)
	main.BackgroundColor3 = Color3.fromRGB(31, 31, 31)
	main.BorderSizePixel = 0
	main.Active = true
	main.Visible = false  -- Start hidden, toggle with hotkey

	local corner = Instance.new("UICorner", main)
	corner.CornerRadius = UDim.new(0, 10)

	local stroke = Instance.new("UIStroke", main)
	stroke.Color = Color3.fromRGB(55, 55, 55)
	stroke.Thickness = 1

	-- Title bar
	local titleBar = Instance.new("Frame", main)
	titleBar.Size = UDim2.new(1, 0, 0, 40)
	titleBar.BackgroundTransparency = 1
	titleBar.BorderSizePixel = 0

	local titleLabel = Instance.new("TextLabel", titleBar)
	titleLabel.Size = UDim2.new(1, -126, 1, 0)
	titleLabel.BackgroundTransparency = 1
	titleLabel.Text = "ChatMind - " .. Models[ActiveModelKey].name
	titleLabel.TextColor3 = Color3.fromRGB(236, 236, 241)
	titleLabel.Font = Enum.Font.GothamBold
	titleLabel.TextSize = 14
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left

	local engineStatus = Instance.new("TextLabel", main)
	engineStatus.Name = "EngineStatus"
	engineStatus.Size = UDim2.new(1, -20, 0, 16)
	engineStatus.Position = UDim2.new(0, 10, 0, 38)
	engineStatus.BackgroundTransparency = 1
	engineStatus.Text = brain.neural and brain.neural.trained and "Distilled neural student active" or "Neural student: awaiting first validated checkpoint"
	engineStatus.TextColor3 = brain.neural and brain.neural.trained and Color3.fromRGB(120, 220, 170) or Color3.fromRGB(230, 180, 90)
	engineStatus.Font = Enum.Font.Gotham
	engineStatus.TextSize = 10
	engineStatus.TextXAlignment = Enum.TextXAlignment.Left

	-- Model selector
	local modelBtn = Instance.new("TextButton", titleBar)
	modelBtn.Size = UDim2.new(0, 50, 0, 30)
	modelBtn.Position = UDim2.new(1, -55, 0.5, -15)
	modelBtn.BackgroundColor3 = Color3.fromRGB(38, 38, 38)
	modelBtn.Text = Models[ActiveModelKey].tag
	modelBtn.TextColor3 = Color3.fromRGB(236, 236, 241)
	modelBtn.Font = Enum.Font.GothamBold
	modelBtn.TextSize = 11

	local btnCorner = Instance.new("UICorner", modelBtn)
	btnCorner.CornerRadius = UDim.new(0, 5)

	local clearBtn = Instance.new("TextButton", titleBar)
	clearBtn.Name = "ClearChat"
	clearBtn.Size = UDim2.new(0, 48, 0, 30)
	clearBtn.Position = UDim2.new(1, -108, 0.5, -15)
	clearBtn.BackgroundColor3 = Color3.fromRGB(55, 55, 62)
	clearBtn.Text = "Clear"
	clearBtn.TextColor3 = Color3.fromRGB(220, 220, 230)
	clearBtn.Font = Enum.Font.GothamMedium
	clearBtn.TextSize = 11
	local clearCorner = Instance.new("UICorner", clearBtn)
	clearCorner.CornerRadius = UDim.new(0, 5)

	-- Chat area
	local chatScroll = Instance.new("ScrollingFrame", main)
	chatScroll.Size = UDim2.new(1, -16, 1, -108)
	chatScroll.Position = UDim2.new(0, 8, 0, 60)
	chatScroll.BackgroundTransparency = 1
	chatScroll.BorderSizePixel = 0
	chatScroll.ScrollBarThickness = 4
	chatScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	chatScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y

	local listLayout = Instance.new("UIListLayout", chatScroll)
	listLayout.Padding = UDim.new(0, 8)
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder

	-- Input area
	local inputFrame = Instance.new("Frame", main)
	inputFrame.Size = UDim2.new(1, -16, 0, 40)
	inputFrame.Position = UDim2.new(0, 8, 1, -48)
	inputFrame.BackgroundColor3 = Color3.fromRGB(38, 38, 38)

	local inputCorner = Instance.new("UICorner", inputFrame)
	inputCorner.CornerRadius = UDim.new(0, 6)

	local textBox = Instance.new("TextBox", inputFrame)
	textBox.Size = UDim2.new(1, -50, 1, 0)
	textBox.BackgroundTransparency = 1
	textBox.Text = ""
	textBox.PlaceholderText = "Type a message..."
	textBox.TextColor3 = Color3.fromRGB(236, 236, 241)
	textBox.Font = Enum.Font.Gotham
	textBox.TextSize = 13
	textBox.ClearTextOnFocus = false

	local sendBtn = Instance.new("TextButton", inputFrame)
	sendBtn.Size = UDim2.new(0, 40, 1, -8)
	sendBtn.Position = UDim2.new(1, -44, 0.5, -16)
	sendBtn.BackgroundColor3 = Color3.fromRGB(25, 195, 125)
	sendBtn.Text = "➤"
	sendBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	sendBtn.Font = Enum.Font.GothamBold
	sendBtn.TextSize = 16

	local sendCorner = Instance.new("UICorner", sendBtn)
	sendCorner.CornerRadius = UDim.new(0, 5)

	-- Store references
	gui.screen = screen
	gui.main = main
	gui.chatScroll = chatScroll
	gui.textBox = textBox
	gui.modelBtn = modelBtn
	gui.engineStatus = engineStatus
	gui.clearBtn = clearBtn

	-- Both the button and Enter key use the same submit path.
	local function submitMessage()
		local text = textBox.Text
		if #text == 0 then return end

		addChatMessage(text, "user")
		local response = generateResponse(text)
		addChatMessage(response, "bot")
		textBox.Text = ""
	end

	sendBtn.MouseButton1Click:Connect(submitMessage)
	clearBtn.MouseButton1Click:Connect(function()
		clearChat()
	end)
	textBox.FocusLost:Connect(function(enterPressed)
		if enterPressed then submitMessage() end
	end)

	modelBtn.MouseButton1Click:Connect(function()
		cycleModel()
	end)

	-- Hotkey to toggle visibility
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then return end
		if input.KeyCode == Enum.KeyCode.RightControl then
			main.Visible = not main.Visible
		end
	end)
end

clearChat = function()
	if not gui.chatScroll then return end
	for _, child in ipairs(gui.chatScroll:GetChildren()) do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	gui.chatScroll.CanvasPosition = Vector2.new(0, 0)
end

addChatMessage = function(text, role)
	if not gui.chatScroll then return end

	local msgFrame = Instance.new("Frame")
	msgFrame.Size = UDim2.new(1, -8, 0, 0)
	msgFrame.AutomaticSize = Enum.AutomaticSize.Y
	msgFrame.BackgroundTransparency = 1

	local bgColor = role == "bot" and
		Color3.fromRGB(38, 38, 38) or
		Color3.fromRGB(25, 195, 125)

	local textColor = role == "bot" and
		Color3.fromRGB(200, 220, 255) or
		Color3.fromRGB(255, 255, 255)

	local bgFrame = Instance.new("Frame", msgFrame)
	bgFrame.BackgroundColor3 = bgColor
	bgFrame.BorderSizePixel = 0
	bgFrame.Size = UDim2.new(role == "bot" and 0.85 or 0.85, 0, 1, 0)
	bgFrame.Position = UDim2.new(role == "bot" and 0 or 0.15, 0, 0, 0)

	local corner = Instance.new("UICorner", bgFrame)
	corner.CornerRadius = UDim.new(0, 8)

	local label = Instance.new("TextLabel", bgFrame)
	label.Size = UDim2.new(1, -12, 1, -8)
	label.Position = UDim2.new(0, 6, 0, 4)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = textColor
	label.Font = Enum.Font.Gotham
	label.TextSize = 13
	label.TextWrapped = true
	label.TextXAlignment = role == "bot" and Enum.TextXAlignment.Left or Enum.TextXAlignment.Right

	msgFrame.Parent = gui.chatScroll
	local listLayout = gui.chatScroll:FindFirstChildOfClass("UIListLayout")
	if listLayout then
		gui.chatScroll.CanvasSize = UDim2.new(0, 0, 0, listLayout.AbsoluteContentSize.Y + 16)
		gui.chatScroll.CanvasPosition = Vector2.new(0, math.max(0, listLayout.AbsoluteContentSize.Y))
	end
end

cycleModel = function()
	local modelKeys = {"flash", "deepthink", "pro"}
	local currentIndex = 1
	for i, key in ipairs(modelKeys) do
		if key == ActiveModelKey then
			currentIndex = i
			break
		end
	end

	local nextIndex = (currentIndex % #modelKeys) + 1
	ActiveModelKey = modelKeys[nextIndex]
	ActiveModeKey = Models[ActiveModelKey].defaultMode

	-- Update brain
	brain = Brain.new(ActiveModelKey)

	-- Update button
	gui.modelBtn.Text = Models[ActiveModelKey].tag
	if gui.engineStatus then
		gui.engineStatus.Text = brain.neural and brain.neural.trained and "Distilled neural student active" or "Neural student: awaiting first validated checkpoint"
		gui.engineStatus.TextColor3 = brain.neural and brain.neural.trained and Color3.fromRGB(120, 220, 170) or Color3.fromRGB(230, 180, 90)
	end

	-- Save data
	storage:saveBrain(brain, ActiveModelKey)
end

--------------------------------------------------------------------------------
-- AUTO-EXECUTE
--------------------------------------------------------------------------------

initialize()

print("[ChatMind] Client initialized successfully!")
print("Press RightCtrl to toggle chat window")
